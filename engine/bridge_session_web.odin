#+build freestanding
package engine

// A page writes no files.
Bridge_Session :: struct {}

bridge_session_open :: proc(s: ^State, folder: string, port: int) {}

bridge_session_sync :: proc(b: ^Bridge) {}

bridge_session_close :: proc(b: ^Bridge) {}
