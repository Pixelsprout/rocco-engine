package engine

import "../extensions/abi"
import "base:builtin"
import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:strings"
import "core:unicode/utf8"
import "system"

EXTENSIONS_ENV :: "ROCCO_EXTENSIONS"

// One loaded extension. It has its own allocation, because the extension
// keeps a pointer to api.
Extension :: struct {
	name:  string,
	api:   abi.Api,
	hooks: ^abi.Extension,
	queue: ^Port_Queue,
	// The "c" procs that the extension calls run in it.
	ctx:   runtime.Context,
}

// The extensions of Launch.extensions, in its order.
Extensions :: struct {
	loaded:    [dynamic]^Extension,
	allocator: mem.Allocator,
}

// Runs before init, so a Tell from init reaches its extension. dir holds the
// libraries. queue takes what they deliver, and must not move. A failure
// shuts down the extensions already loaded, and rule finishes the sentence
// that starts with "Launch.extensions". It is in the temp allocator.
extensions_load :: proc(e: ^Extensions, names: Roc_List(Roc_Str), dir: string, queue: ^Port_Queue, allocator: mem.Allocator) -> (rule: string, ok: bool) {
	e.allocator = allocator
	e.loaded = make([dynamic]^Extension, allocator)
	defer if !ok {
		extensions_shutdown(e)
	}
	for &name, i in names.elements[:names.length] {
		text := roc_str_string(&name)
		if !extension_name_valid(text) {
			return fmt.tprintf("names %q, but a name has only a-z, 0-9, _ and -", text), false
		}
		for &earlier in names.elements[:i] {
			if roc_str_string(&earlier) == text {
				return fmt.tprintf("names %q twice", text), false
			}
		}
		path := extension_path(dir, text)
		library, problem := system.library_open(path)
		if library == nil {
			return fmt.tprintf("names %q, but %v did not load: %v", text, path, problem), false
		}
		init := abi.Init(system.library_symbol(library, abi.INIT_NAME))
		if init == nil {
			return fmt.tprintf("names %q, but %v has no %v", text, path, abi.INIT_NAME), false
		}
		if problem = extension_add(e, text, init, queue); problem != "" {
			return fmt.tprintf("names %q, but %v %v", text, path, problem), false
		}
	}
	return "", true
}

// Calls init and keeps the extension that it returns. problem is in the temp
// allocator.
extension_add :: proc(e: ^Extensions, name: string, init: abi.Init, queue: ^Port_Queue) -> (problem: string) {
	ext := new(Extension, e.allocator)
	ext.name = strings.clone(name, e.allocator)
	ext.queue = queue
	ext.ctx = context
	ext.api = {
		version = abi.VERSION,
		host    = ext,
		log     = extension_log,
		deliver = extension_deliver,
	}
	hooks := init(&ext.api)
	switch {
	case hooks == nil:
		problem = "did not start"
	case hooks.version != abi.VERSION:
		problem = fmt.tprintf("has extension ABI version %v, and this host needs %v", hooks.version, abi.VERSION)
	case hooks.ports == nil || hooks.on_tell == nil || hooks.poll == nil || hooks.shutdown == nil:
		problem = "leaves out its ports or a hook"
	}
	if problem != "" {
		extension_free(e, ext)
		return problem
	}
	ext.hooks = hooks
	for i := 0; hooks.ports[i] != nil; i += 1 {
		if owner, _ := extensions_owner(e, string(hooks.ports[i])); owner != nil {
			problem = fmt.tprintf("owns the port %q, which %q owns", hooks.ports[i], owner.name)
			hooks.shutdown()
			extension_free(e, ext)
			return problem
		}
	}
	append(&e.loaded, ext)
	return ""
}

// Hands a Tell to the extension that owns port. With no owner it does
// nothing, because a Driver reads each Tell from the step reply.
extensions_tell :: proc(e: ^Extensions, port, msg: string) {
	if owner, owned := extensions_owner(e, port); owner != nil {
		owner.hooks.on_tell(owned, raw_data(msg), uint(len(msg)))
	}
}

extensions_poll :: proc(e: ^Extensions) {
	for ext in e.loaded {
		ext.hooks.poll()
	}
}

// The libraries stay loaded. A thread that an extension could not stop may
// still run its code, and the process ends soon.
extensions_shutdown :: proc(e: ^Extensions) {
	#reverse for ext in e.loaded {
		ext.hooks.shutdown()
		extension_free(e, ext)
	}
	delete(e.loaded)
	e^ = {}
}

// ROCCO_EXTENSIONS wins; otherwise the folder extensions/ beside the program.
extensions_dir_from_env :: proc() -> string {
	command_line := platform_command_line(context.temp_allocator)
	program := command_line[0] if len(command_line) > 0 else ""
	return extensions_dir_from(system.get_env(EXTENSIONS_ENV, context.temp_allocator), program)
}

// A path with no slash would make the system search its own library folders,
// so a program with no folder gives ./extensions. dir is in the temp allocator.
extensions_dir_from :: proc(extensions, program: string) -> (dir: string) {
	if extensions != "" {
		return extensions
	}
	folder, _ := system.split_path(program)
	return fmt.tprintf("%v/extensions", "." if folder == "" else folder)
}

@(private = "file")
extension_path :: proc(dir, name: string) -> string {
	return fmt.tprintf("%v/%v%v", dir, name, system.LIBRARY_SUFFIX)
}

// The name becomes a file name, so it must not leave the folder.
@(private = "file")
extension_name_valid :: proc(name: string) -> bool {
	for c in transmute([]byte)name {
		switch c {
		case 'a' ..= 'z', '0' ..= '9', '_', '-':
		case:
			return false
		}
	}
	return name != ""
}

// owned is the extension's own pointer for port.
@(private = "file")
extensions_owner :: proc(e: ^Extensions, port: string) -> (owner: ^Extension, owned: cstring) {
	for ext in e.loaded {
		if owned = extension_port(ext, port); owned != nil {
			return ext, owned
		}
	}
	return nil, nil
}

@(private = "file")
extension_port :: proc(ext: ^Extension, port: string) -> cstring {
	for i := 0; ext.hooks.ports[i] != nil; i += 1 {
		if string(ext.hooks.ports[i]) == port {
			return ext.hooks.ports[i]
		}
	}
	return nil
}

@(private = "file")
extension_free :: proc(e: ^Extensions, ext: ^Extension) {
	delete(ext.name, e.allocator)
	free(ext, e.allocator)
}

@(private = "file")
extension_log :: proc "c" (host: rawptr, msg: [^]u8, len: uint) {
	ext := (^Extension)(host)
	context = ext.ctx
	system.eprintfln("extension %v: %v", ext.name, string(msg[:len]))
}

// init has not returned the ports yet, so a deliver from it is refused.
@(private = "file")
extension_deliver :: proc "c" (host: rawptr, port: cstring, msg: [^]u8, len: uint) -> abi.Deliver_Result {
	ext := (^Extension)(host)
	context = ext.ctx
	text := string(msg[:len])
	if ext.hooks == nil || port == nil || extension_port(ext, string(port)) == nil || !utf8.valid_string(text) {
		return .Refused
	}
	if len + uint(builtin.len(string(port))) > PORT_QUEUE_MAX_BYTES {
		return .Refused
	}
	if _, full := port_queue_push(ext.queue, string(port), text); full != "" {
		return .Full
	}
	return .Queued
}
