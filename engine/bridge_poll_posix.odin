#+build !windows
#+build !freestanding
package engine

import "core:c"
import "core:net"
import "core:sys/posix"

Bridge_Poll_Fd :: posix.pollfd

bridge_poll_fd :: proc(socket: net.TCP_Socket, read, write: bool) -> Bridge_Poll_Fd {
	events: posix.Poll_Event
	if read { events += {.IN} }
	if write { events += {.OUT} }
	return {fd = posix.FD(socket), events = events}
}

// A closed or broken socket is ready too. The next read or write says so.
bridge_poll_ready :: proc(fd: Bridge_Poll_Fd) -> bool {
	return fd.revents != {}
}

// With block, it waits until one socket is ready or a signal arrives.
bridge_poll_wait :: proc(fds: []Bridge_Poll_Fd, block: bool) {
	posix.poll(raw_data(fds), posix.nfds_t(len(fds)), c.int(-1 if block else 0))
}
