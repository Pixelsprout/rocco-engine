package engine

import "core:net"
import win32 "core:sys/windows"

Bridge_Poll_Fd :: win32.WSA_POLLFD

bridge_poll_fd :: proc(socket: net.TCP_Socket, read, write: bool) -> Bridge_Poll_Fd {
	events: i16
	if read { events |= win32.POLLIN }
	if write { events |= win32.POLLOUT }
	return {fd = win32.SOCKET(socket), events = events}
}

bridge_poll_ready :: proc(fd: Bridge_Poll_Fd) -> bool {
	return fd.revents != 0
}

bridge_poll_wait :: proc(fds: []Bridge_Poll_Fd, block: bool) {
	win32.WSAPoll(raw_data(fds), win32.c_ulong(len(fds)), -1 if block else 0)
}
