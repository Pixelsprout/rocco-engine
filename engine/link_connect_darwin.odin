package engine

import "core:net"
import "core:sys/posix"

// core:net can only dial a socket that blocks. True when the connection is made or
// on its way.
platform_link_connect :: proc(socket: net.TCP_Socket, port: int) -> bool {
	address := posix.sockaddr_in {
		sin_len    = size_of(posix.sockaddr_in),
		sin_family = .INET,
		sin_port   = u16be(port),
		sin_addr   = {s_addr = transmute(u32be)net.IP4_Loopback},
	}
	return posix.connect(posix.FD(socket), (^posix.sockaddr)(&address), size_of(address)) == .OK || posix.errno() == .EINPROGRESS
}
