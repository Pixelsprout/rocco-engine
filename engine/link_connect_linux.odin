package engine

import "core:net"
import "core:sys/linux"

// core:net can only dial a socket that blocks. True when the connection is made or
// on its way.
platform_link_connect :: proc(socket: net.TCP_Socket, port: int) -> bool {
	address := linux.Sock_Addr_In{sin_family = .INET, sin_port = u16be(port), sin_addr = transmute([4]u8)net.IP4_Loopback}
	err := linux.connect(linux.Fd(socket), &address)
	return err == .NONE || err == .EINPROGRESS
}
