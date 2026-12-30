#+build linux
package engine

import "core:c"
import "core:fmt"
import "core:strings"
import "core:sys/posix"
import sapp "../sokol-odin/sokol/app"

DBUS_LIBRARY :: "libdbus-1.so.3"
DBUS_BUS_SESSION :: 0
DBUS_TIMEOUT_DEFAULT :: -1
DBUS_WAIT_MS :: 200

PORTAL_NAME :: "org.freedesktop.portal.Desktop"
PORTAL_PATH :: "/org/freedesktop/portal/desktop"
PORTAL_CHOOSER :: "org.freedesktop.portal.FileChooser"
PORTAL_REQUEST :: "org.freedesktop.portal.Request"
// The first version with the directory option. An older one asks for a file.
PORTAL_CHOOSER_VERSION :: 3

// libdbus keeps this layout, which its header gives.
Dbus_Error :: struct {
	name:    cstring,
	message: cstring,
	bits:    u32,
	padding: rawptr,
}

// The header's DBusMessageIter has 72 bytes on a 64-bit machine.
Dbus_Iter :: struct {
	words: [16]u64,
}

Dbus_Message :: distinct rawptr
Dbus_Connection :: distinct rawptr

// libdbus comes with every desktop that has a portal. The host loads it at run
// time, so a machine without it still starts the game.
Dbus_Api :: struct {
	threads_init_default:    proc "c" () -> b32,
	error_init:              proc "c" (error: ^Dbus_Error),
	error_free:              proc "c" (error: ^Dbus_Error),
	bus_get_private:         proc "c" (type: c.int, error: ^Dbus_Error) -> Dbus_Connection,
	bus_add_match:           proc "c" (connection: Dbus_Connection, rule: cstring, error: ^Dbus_Error),
	set_exit_on_disconnect:  proc "c" (connection: Dbus_Connection, exit: b32),
	connection_close:        proc "c" (connection: Dbus_Connection),
	connection_unref:        proc "c" (connection: Dbus_Connection),
	connection_read_write:   proc "c" (connection: Dbus_Connection, timeout_ms: c.int) -> b32,
	connection_pop_message:  proc "c" (connection: Dbus_Connection) -> Dbus_Message,
	send_with_reply:         proc "c" (connection: Dbus_Connection, message: Dbus_Message, timeout_ms: c.int, error: ^Dbus_Error) -> Dbus_Message,
	message_new_method_call: proc "c" (name, path, interface, method: cstring) -> Dbus_Message,
	message_unref:           proc "c" (message: Dbus_Message),
	message_is_signal:       proc "c" (message: Dbus_Message, interface, member: cstring) -> b32,
	message_has_path:        proc "c" (message: Dbus_Message, path: cstring) -> b32,
	iter_init:               proc "c" (message: Dbus_Message, iter: ^Dbus_Iter) -> b32,
	iter_init_append:        proc "c" (message: Dbus_Message, iter: ^Dbus_Iter),
	iter_append_basic:       proc "c" (iter: ^Dbus_Iter, type: c.int, value: rawptr) -> b32,
	iter_open_container:     proc "c" (iter: ^Dbus_Iter, type: c.int, signature: cstring, inner: ^Dbus_Iter) -> b32,
	iter_close_container:    proc "c" (iter: ^Dbus_Iter, inner: ^Dbus_Iter) -> b32,
	iter_get_arg_type:       proc "c" (iter: ^Dbus_Iter) -> c.int,
	iter_get_basic:          proc "c" (iter: ^Dbus_Iter, value: rawptr),
	iter_recurse:            proc "c" (iter: ^Dbus_Iter, inner: ^Dbus_Iter),
	iter_next:               proc "c" (iter: ^Dbus_Iter) -> b32,
}

platform_dialog_window :: proc() -> uintptr {
	return uintptr(sapp.x11_get_window())
}

// Asks the FileChooser portal, which runs the dialog of the person's desktop
// in another process.
platform_dialog_run :: proc(job: ^Dialog_Job) -> Folder_Choice {
	api, loaded := dbus_load()
	if !loaded { return {kind = .Not_Available, text = DBUS_LIBRARY + " did not load"} }
	api.threads_init_default()
	error: Dbus_Error
	api.error_init(&error)
	defer api.error_free(&error)
	bus := api.bus_get_private(DBUS_BUS_SESSION, &error)
	if bus == nil { return dbus_failure("there is no session bus", &error) }
	defer {
		api.connection_close(bus)
		api.connection_unref(bus)
	}
	// libdbus would else end the process when the bus goes away.
	api.set_exit_on_disconnect(bus, false)

	version := portal_chooser_version(&api, bus, &error)
	if version == 0 { return dbus_failure("no desktop portal answers", &error) }
	if version < PORTAL_CHOOSER_VERSION { return {kind = .Not_Available, text = "the desktop portal is too old to choose a folder"} }

	// The answer can come before the reply to the call names its path.
	api.bus_add_match(bus, "type='signal',interface='" + PORTAL_REQUEST + "',member='Response'", &error)
	// A portal that ends takes its dialog with it and sends no answer.
	api.bus_add_match(bus, "type='signal',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='" + PORTAL_NAME + "'", &error)
	if error.name != nil { return dbus_failure("the session bus refused a match", &error) }
	call := api.message_new_method_call(PORTAL_NAME, PORTAL_PATH, PORTAL_CHOOSER, "OpenFile")
	portal_write_order(&api, call, job)
	reply := api.send_with_reply(bus, call, DBUS_TIMEOUT_DEFAULT, &error)
	api.message_unref(call)
	if reply == nil { return dbus_failure("the desktop portal opened no dialog", &error) }
	defer api.message_unref(reply)
	iter: Dbus_Iter
	request: cstring
	if !api.iter_init(reply, &iter) || api.iter_get_arg_type(&iter) != 'o' { return {kind = .Not_Available, text = "the desktop portal gave no request"} }
	api.iter_get_basic(&iter, &request)

	for {
		connected := api.connection_read_write(bus, DBUS_WAIT_MS)
		for {
			message := api.connection_pop_message(bus)
			if message == nil { break }
			defer api.message_unref(message)
			if api.message_is_signal(message, PORTAL_REQUEST, "Response") && api.message_has_path(message, request) {
				return portal_read_response(&api, message)
			}
			if api.message_is_signal(message, "org.freedesktop.DBus", "NameOwnerChanged") {
				return {kind = .Not_Available, text = "the desktop portal went away"}
			}
		}
		if !connected { return {kind = .Not_Available, text = "the session bus went away"} }
	}
}

// 0 when no portal has a FileChooser.
@(private = "file")
portal_chooser_version :: proc(api: ^Dbus_Api, bus: Dbus_Connection, error: ^Dbus_Error) -> (version: u32) {
	call := api.message_new_method_call(PORTAL_NAME, PORTAL_PATH, "org.freedesktop.DBus.Properties", "Get")
	defer api.message_unref(call)
	iter, inner: Dbus_Iter
	api.iter_init_append(call, &iter)
	dbus_append_string(api, &iter, PORTAL_CHOOSER)
	dbus_append_string(api, &iter, "version")
	reply := api.send_with_reply(bus, call, DBUS_TIMEOUT_DEFAULT, error)
	if reply == nil { return 0 }
	defer api.message_unref(reply)
	if !api.iter_init(reply, &iter) || api.iter_get_arg_type(&iter) != 'v' { return 0 }
	api.iter_recurse(&iter, &inner)
	if api.iter_get_arg_type(&inner) != 'u' { return 0 }
	api.iter_get_basic(&inner, &version)
	return version
}

// OpenFile(parent_window: s, title: s, options: a{sv}).
@(private = "file")
portal_write_order :: proc(api: ^Dbus_Api, call: Dbus_Message, job: ^Dialog_Job) {
	iter, options: Dbus_Iter
	api.iter_init_append(call, &iter)
	dbus_append_string(api, &iter, fmt.ctprintf("x11:%x", job.window) if job.window != 0 else "")
	dbus_append_string(api, &iter, strings.clone_to_cstring(job.title, context.temp_allocator))
	api.iter_open_container(&iter, 'a', "{sv}", &options)
	yes := b32(true)
	portal_append_option(api, &options, "directory", "b", &yes)
	portal_append_option(api, &options, "modal", "b", &yes)
	if job.start != "" {
		start := strings.clone_to_cstring(job.start, context.temp_allocator)
		portal_append_option(api, &options, "current_folder", "ay", &start)
	}
	api.iter_close_container(&iter, &options)
}

// value points to a b32 for "b", and to a cstring for "ay", which takes the
// zero byte at the end too.
@(private = "file")
portal_append_option :: proc(api: ^Dbus_Api, options: ^Dbus_Iter, name, signature: cstring, value: rawptr) {
	entry, variant, bytes: Dbus_Iter
	api.iter_open_container(options, 'e', nil, &entry)
	dbus_append_string(api, &entry, name)
	api.iter_open_container(&entry, 'v', signature, &variant)
	if signature == "ay" {
		text := (^cstring)(value)^
		api.iter_open_container(&variant, 'a', "y", &bytes)
		for i in 0 ..= len(text) { api.iter_append_basic(&bytes, 'y', &([^]u8)(text)[i]) }
		api.iter_close_container(&variant, &bytes)
	} else {
		api.iter_append_basic(&variant, 'b', value)
	}
	api.iter_close_container(&entry, &variant)
	api.iter_close_container(options, &entry)
}

// Response(response: u, results: a{sv}), with the folder in "uris".
@(private = "file")
portal_read_response :: proc(api: ^Dbus_Api, message: Dbus_Message) -> Folder_Choice {
	none := Folder_Choice{kind = .Not_Available, text = "the desktop portal gave no folder"}
	iter, options, entry, variant, uris: Dbus_Iter
	if !api.iter_init(message, &iter) || api.iter_get_arg_type(&iter) != 'u' { return none }
	response: u32
	api.iter_get_basic(&iter, &response)
	// 1 is Cancel. The GTK portal gives 2 when the person closes the window.
	if response != 0 { return {kind = .Cancelled} }
	if !api.iter_next(&iter) || api.iter_get_arg_type(&iter) != 'a' { return none }
	api.iter_recurse(&iter, &options)
	for more := b32(true); more && api.iter_get_arg_type(&options) == 'e'; more = api.iter_next(&options) {
		name, uri: cstring
		api.iter_recurse(&options, &entry)
		api.iter_get_basic(&entry, &name)
		if name != "uris" || !api.iter_next(&entry) { continue }
		api.iter_recurse(&entry, &variant)
		if api.iter_get_arg_type(&variant) != 'a' { continue }
		api.iter_recurse(&variant, &uris)
		if api.iter_get_arg_type(&uris) != 's' { continue }
		api.iter_get_basic(&uris, &uri)
		if choice, ok := folder_choice_of_uri(string(uri)); ok { return choice }
	}
	return none
}

@(private = "file")
dbus_append_string :: proc(api: ^Dbus_Api, iter: ^Dbus_Iter, text: cstring) {
	value := text
	api.iter_append_basic(iter, 's', &value)
}

@(private = "file")
dbus_failure :: proc(what: string, error: ^Dbus_Error) -> Folder_Choice {
	text := fmt.tprintf("%v: %v", what, error.message) if error.message != nil else what
	return {kind = .Not_Available, text = text}
}

@(private = "file")
dbus_load :: proc() -> (api: Dbus_Api, ok: bool) {
	lib := posix.dlopen(DBUS_LIBRARY, posix.RTLD_LOCAL + {.NOW})
	if lib == nil { return }
	ok = true
	ok &= dbus_symbol(lib, "dbus_threads_init_default", &api.threads_init_default)
	ok &= dbus_symbol(lib, "dbus_error_init", &api.error_init)
	ok &= dbus_symbol(lib, "dbus_error_free", &api.error_free)
	ok &= dbus_symbol(lib, "dbus_bus_get_private", &api.bus_get_private)
	ok &= dbus_symbol(lib, "dbus_bus_add_match", &api.bus_add_match)
	ok &= dbus_symbol(lib, "dbus_connection_set_exit_on_disconnect", &api.set_exit_on_disconnect)
	ok &= dbus_symbol(lib, "dbus_connection_close", &api.connection_close)
	ok &= dbus_symbol(lib, "dbus_connection_unref", &api.connection_unref)
	ok &= dbus_symbol(lib, "dbus_connection_read_write", &api.connection_read_write)
	ok &= dbus_symbol(lib, "dbus_connection_pop_message", &api.connection_pop_message)
	ok &= dbus_symbol(lib, "dbus_connection_send_with_reply_and_block", &api.send_with_reply)
	ok &= dbus_symbol(lib, "dbus_message_new_method_call", &api.message_new_method_call)
	ok &= dbus_symbol(lib, "dbus_message_unref", &api.message_unref)
	ok &= dbus_symbol(lib, "dbus_message_is_signal", &api.message_is_signal)
	ok &= dbus_symbol(lib, "dbus_message_has_path", &api.message_has_path)
	ok &= dbus_symbol(lib, "dbus_message_iter_init", &api.iter_init)
	ok &= dbus_symbol(lib, "dbus_message_iter_init_append", &api.iter_init_append)
	ok &= dbus_symbol(lib, "dbus_message_iter_append_basic", &api.iter_append_basic)
	ok &= dbus_symbol(lib, "dbus_message_iter_open_container", &api.iter_open_container)
	ok &= dbus_symbol(lib, "dbus_message_iter_close_container", &api.iter_close_container)
	ok &= dbus_symbol(lib, "dbus_message_iter_get_arg_type", &api.iter_get_arg_type)
	ok &= dbus_symbol(lib, "dbus_message_iter_get_basic", &api.iter_get_basic)
	ok &= dbus_symbol(lib, "dbus_message_iter_recurse", &api.iter_recurse)
	ok &= dbus_symbol(lib, "dbus_message_iter_next", &api.iter_next)
	return
}

@(private = "file")
dbus_symbol :: proc(lib: posix.Symbol_Table, name: cstring, out: ^$T) -> bool {
	symbol := posix.dlsym(lib, name)
	(^rawptr)(out)^ = symbol
	return symbol != nil
}
