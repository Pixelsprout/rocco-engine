#+build freestanding
package engine

// A page has no Runner beside it, so link_connect fails before any other proc here
// runs.
LINK_SUPPORTED :: false

Link_Socket :: struct {}

link_socket_writable :: proc(socket: Link_Socket) -> bool {
	return false
}

link_socket_send :: proc(socket: Link_Socket, data: []u8) -> (n: int, closed: bool) {
	return 0, true
}

link_socket_receive :: proc(socket: Link_Socket, buf: []u8) -> (n: int, closed: bool) {
	return 0, true
}

link_socket_close :: proc(socket: Link_Socket) {}
