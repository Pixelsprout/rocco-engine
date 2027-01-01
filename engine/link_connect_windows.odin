package engine

import "core:net"
import win32 "core:sys/windows"

// core:net can only dial a socket that blocks. True when the connection is made or
// on its way.
platform_link_connect :: proc(socket: net.TCP_Socket, port: int) -> bool {
	storage: win32.SOCKADDR_STORAGE_LH
	address := (^win32.sockaddr_in)(&storage)
	address^ = {sin_family = win32.ADDRESS_FAMILY(win32.AF_INET), sin_port = u16be(port), sin_addr = transmute(win32.in_addr)net.IP4_Loopback}
	return win32.connect(win32.SOCKET(socket), &storage, size_of(win32.sockaddr_in)) == 0 || win32.WSAGetLastError() == i32(win32.WSAEWOULDBLOCK)
}
