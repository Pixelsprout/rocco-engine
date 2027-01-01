#+build !freestanding
package engine

import "core:fmt"
import "core:net"

LINK_SUPPORTED :: true

Link_Socket :: net.TCP_Socket

// Starts to connect and does not wait. why is in the temp allocator. A Link stays
// on this machine, whatever the environment says.
link_socket_dial :: proc(address: string) -> (socket: Link_Socket, why: string) {
	endpoint, ok := net.parse_endpoint(address)
	if !ok || endpoint.address != net.IP4_Loopback || endpoint.port == 0 {
		return {}, fmt.tprintf("%v must be a port of 127.0.0.1, such as 127.0.0.1:50123", RUNNER_ENV)
	}
	any_socket, err := net.create_socket(.IP4, .TCP)
	if err != nil { return {}, fmt.tprintf("the host cannot open a socket: %v", err) }
	socket = any_socket.(net.TCP_Socket)
	if net.set_blocking(socket, false) != nil || !platform_link_connect(socket, endpoint.port) {
		net.close(socket)
		return {}, fmt.tprintf("nothing answers at %v", address)
	}
	// A request is one small packet, and it must not wait for the next one.
	_ = net.set_option(socket, .TCP_Nodelay, true)
	return socket, ""
}

// True when the socket is connected or could not connect. The first send says which.
link_socket_writable :: proc(socket: Link_Socket) -> bool {
	fds := [1]Bridge_Poll_Fd{bridge_poll_fd(socket, read = false, write = true)}
	bridge_poll_wait(fds[:], block = false)
	return bridge_poll_ready(fds[0])
}

// n can be less than all of data.
link_socket_send :: proc(socket: Link_Socket, data: []u8) -> (n: int, closed: bool) {
	err: net.TCP_Send_Error
	for {
		sent: int
		sent, err = net.send_tcp(socket, data[n:])
		n += sent
		if err != .Interrupted { break }
	}
	return n, err != nil && err != .Would_Block
}

// n is 0 for an empty socket and for a closed one.
link_socket_receive :: proc(socket: Link_Socket, buf: []u8) -> (n: int, closed: bool) {
	err: net.TCP_Recv_Error
	for {
		n, err = net.recv_tcp(socket, buf)
		if err != .Interrupted { break }
	}
	if err == .Would_Block { return 0, false }
	return n, err != nil || n == 0
}

link_socket_close :: proc(socket: Link_Socket) {
	net.close(socket)
}
