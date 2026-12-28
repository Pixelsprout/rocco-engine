// The C ABI between the rocco host and an extension: a shared library that
// Launch.extensions names. An extension in Odin imports this package. One in
// another language declares the same structs. See ADR 0065.
package extension_abi

// The host and an extension must agree on it. A change to a struct, or to
// what a proc promises, raises it.
VERSION :: 1

// The name of the exported Init proc.
INIT_NAME :: "rocco_ext_init"

Deliver_Result :: enum i32 {
	// The next step that runs gets the message, if its Scene Listens on the port.
	Queued = 0,
	// The queue has no room now. Keep the message and deliver it in a later poll.
	Full = 1,
	// The message can never be queued: the extension does not own the port,
	// the text is not UTF-8, or it is larger than the whole queue.
	Refused = 2,
}

// What the host gives an extension. It stays valid until the process ends.
// Call each proc only on the main thread, inside init or a hook. An extension
// with its own thread keeps what the thread made and delivers it in poll.
// Pass host back as the first argument. The host copies each string before
// the proc returns. A msg has no NUL at its end.
Api :: struct {
	version: u32,
	host:    rawptr,
	log:     proc "c" (host: rawptr, msg: [^]u8, len: uint),
	deliver: proc "c" (host: rawptr, port: cstring, msg: [^]u8, len: uint) -> Deliver_Result,
}

// What an extension gives the host. It must stay valid until the process
// ends. The host calls each hook on the main thread, and never unloads the
// library.
Extension :: struct {
	version:  u32,
	// The ports it owns, and a nil at the end. No two extensions own one port.
	ports:    [^]cstring,
	// A Tell on one of its ports. port is the pointer from ports. msg is
	// borrowed until the hook returns.
	on_tell:  proc "c" (port: cstring, msg: [^]u8, len: uint),
	// Once a Frame, before its steps. A paused Bridge run calls it too.
	poll:     proc "c" (),
	// Once, when the run ends. No hook runs after it.
	shutdown: proc "c" (),
}

// Returns nil when the extension cannot run. Log the reason first.
Init :: #type proc "c" (api: ^Api) -> ^Extension
