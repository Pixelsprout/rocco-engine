#+build !freestanding
package engine

import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:strings"
import "system"

BRIDGE_SESSION_FOLDER :: ".rocco"
BRIDGE_SESSION_FILE :: "session.json"

// The file in the game's folder that names this run, so another process can
// find it. A crash leaves a stale file. A reader can tell, because hello
// gives the pid of the process that owns the port.
Bridge_Session :: struct {
	// Empty while the run writes no file.
	folder:    string,
	path:      string,
	port:      int,
	// The Driver that the file names. An empty name means that no process drives.
	driver:    Bridge_Name,
	allocator: mem.Allocator,
}

// folder is the game's folder, or "" for the working directory. The newest
// run in a folder has the file. A folder that takes no file does not stop the run.
bridge_session_open :: proc(s: ^State, folder: string, port: int) {
	b := &s.bridge
	session := &b.session
	session.allocator = context.allocator
	session.port = port
	inside := fmt.tprintf("%v/%v", folder, BRIDGE_SESSION_FOLDER) if folder != "" else BRIDGE_SESSION_FOLDER
	session.folder = strings.clone(inside, session.allocator)
	session.path = fmt.aprintf("%v/%v", inside, BRIDGE_SESSION_FILE, allocator = session.allocator)
	if err := bridge_session_write(b); err != nil {
		system.eprintfln("the host cannot write %v: %v", session.path, system.error_string(err))
		bridge_session_free(session)
		return
	}
	b.transport.before_wait = proc(ctx: rawptr) {
		bridge_session_sync(&(^State)(ctx).bridge)
	}
}

// Writes the file again if another process drives now. After a failed write,
// such as while a reader on Windows has the file open, the next call tries again.
bridge_session_sync :: proc(b: ^Bridge) {
	session := &b.session
	driver := bridge_session_driver(b)
	if session.path == "" || driver == bridge_name_string(&session.driver) {
		return
	}
	if bridge_session_owner(session) == .Another_Run {
		// The next change of Driver looks again.
		bridge_name_set(&session.driver, driver)
		return
	}
	_ = bridge_session_write(b)
}

bridge_session_close :: proc(b: ^Bridge) {
	session := &b.session
	if session.path == "" {
		return
	}
	if bridge_session_owner(session) == .This_Run {
		_ = system.delete_file(session.path)
	}
	bridge_session_free(session)
}

// A newer run in the same folder takes the file, and an older one must not
// take it back.
@(private = "file")
bridge_session_owner :: proc(session: ^Bridge_Session) -> enum {
		None,
		This_Run,
		Another_Run,
	} {
	data, err := system.read_entire_file(session.path, context.temp_allocator)
	if err != nil {
		return .None
	}
	value, _ := json.parse(data, parse_integers = true, allocator = context.temp_allocator)
	fields, _ := value.(json.Object)
	pid, has_pid := fields["pid"].(json.Integer)
	if !has_pid {
		return .None
	}
	return .This_Run if int(pid) == system.process_id() else .Another_Run
}

@(private = "file")
bridge_session_driver :: proc(b: ^Bridge) -> string {
	driver := bridge_transport_driver(&b.transport)
	return bridge_name_string(&driver.name) if driver != nil else ""
}

@(private = "file")
bridge_session_write :: proc(b: ^Bridge) -> system.Error {
	session := &b.session
	text := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&text, `{{"port":%v,"pid":%v`, session.port, system.process_id())
	bridge_write_driver(&text, &b.transport)
	strings.write_string(&text, "}\n")
	system.make_folders(session.folder) or_return
	system.write_cache_file(session.path, {text.buf[:]}) or_return
	bridge_name_set(&session.driver, bridge_session_driver(b))
	return nil
}

@(private = "file")
bridge_session_free :: proc(session: ^Bridge_Session) {
	delete(session.folder, session.allocator)
	delete(session.path, session.allocator)
	session^ = {}
}
