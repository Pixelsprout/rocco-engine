#+build !freestanding
package engine

import "arenas"
import "core:mem"
import "core:net"
import "core:strings"
import "system"

Bridge_Open_Error :: net.Network_Error

BRIDGE_BACKLOG :: 64

// One connection. A request that must wait for the Driver to leave stays in
// lines, and waiting is set.
Bridge_Connection :: struct {
	using peer: Bridge_Peer,
	socket:     net.TCP_Socket,
	lines:      Json_Lines,
	waiting:    bool,
	// The bytes for an Observer, and how many of them the socket took. The
	// host reads its next request only when the socket has them all.
	out:        [dynamic]u8,
	sent:       int,
	// False when the socket has nothing to read.
	readable:   bool,
	// The index in Bridge_Transport.polled, or 0 if the last wait left it out.
	polled:     int,
	gone:       bool,
}

// One listening socket, at most one Driver and any number of Observers. Each
// socket is non-blocking, except while a long reply goes to the Driver.
Bridge_Transport :: struct {
	listener:    net.TCP_Socket,
	connections: [dynamic]^Bridge_Connection,
	driver:      ^Bridge_Connection,
	// The count of Drivers so far, so a setting can belong to one Driver.
	drivers:     u64,
	// The Driver's reply waits for its steps. Only Observers get answers.
	holding:     bool,
	// A Driver with ends_run has left. No process gets an answer after that.
	ended:       bool,
	heard:       Bridge_Heard,
	// Called with the ctx of the poll before each wait, or nil. The poll can
	// block for long after a Driver leaves.
	before_wait: proc(ctx: rawptr),
	polled:      [dynamic]Bridge_Poll_Fd,
	read_buf:    []u8,
	reply:       strings.Builder,
	scratch:     arenas.Arena,
	allocator:   mem.Allocator,
}

// The port's text and where it came from, for the error message.
bridge_port_text :: proc() -> (value, name: string) {
	return system.get_env(BRIDGE_ENV, context.temp_allocator), BRIDGE_ENV
}

// Port 0 asks the OS for a free port. Only tests use it.
bridge_transport_open :: proc(t: ^Bridge_Transport, port: int, allocator: mem.Allocator) -> net.Network_Error {
	t.listener = net.listen_tcp({net.IP4_Loopback, port}, BRIDGE_BACKLOG) or_return
	if err := net.set_blocking(t.listener, false); err != nil {
		net.close(t.listener)
		return err
	}
	t.allocator = allocator
	t.connections = make([dynamic]^Bridge_Connection, allocator)
	t.polled = make([dynamic]Bridge_Poll_Fd, allocator)
	t.read_buf = make([]u8, BRIDGE_READ_SIZE, allocator)
	t.reply = strings.builder_make(allocator)
	bridge_heard_init(&t.heard, allocator)
	return nil
}

// An Observer that keeps up gets the last lines of the run.
bridge_transport_close :: proc(t: ^Bridge_Transport) {
	bridge_transport_send_heard(t)
	for c in t.connections {
		bridge_transport_drop(t, c)
	}
	bridge_transport_sweep(t)
	net.close(t.listener)
	delete(t.connections)
	delete(t.polled)
	delete(t.read_buf, t.allocator)
	strings.builder_destroy(&t.reply)
	bridge_heard_destroy(&t.heard, t.allocator)
	arenas.destroy(&t.scratch)
}

// Only tests use it. A game would need getsockname in the link stubs.
bridge_transport_port :: proc(t: ^Bridge_Transport) -> int {
	endpoint, err := net.bound_endpoint(t.listener)
	return endpoint.port if err == nil else 0
}

// The process that drives, or nil.
bridge_transport_driver :: proc(t: ^Bridge_Transport) -> ^Bridge_Peer {
	return t.driver
}

// True after a Driver with ends_run has left.
bridge_transport_ended :: proc(t: ^Bridge_Transport) -> bool {
	return t.ended
}

// Makes peer the Driver. False while another process drives.
bridge_transport_claim :: proc(t: ^Bridge_Transport, peer: ^Bridge_Peer) -> bool {
	if t.driver != nil {
		return false
	}
	peer.role = .Driver
	t.driver = container_of(peer, Bridge_Connection, "peer")
	t.drivers += 1
	return true
}

// Answers the requests that the sockets hold, then returns. With wait, it
// first blocks until it has answered one, and it waits for the next process
// when one leaves. .Stop ends the poll. After .Hold, the Driver gets no answer
// until bridge_transport_send_held, but Observers do.
bridge_transport_poll :: proc(t: ^Bridge_Transport, wait: bool, handle: Bridge_Handler, ctx: rawptr) {
	for !t.ended {
		block := wait && !t.holding
		for c in t.connections {
			block &&= !bridge_transport_has_request(t, c)
		}
		if t.before_wait != nil {
			context.temp_allocator = arenas.allocator(&t.scratch)
			defer arenas.free_all(&t.scratch)
			t.before_wait(ctx)
		}
		bridge_transport_wait(t, block)
		answered, next := bridge_transport_serve_all(t, handle, ctx)
		bridge_transport_sweep(t)
		if !wait || answered > 0 || next == .Stop || t.holding {
			return
		}
	}
}

// The Driver goes first. If it has left, the next one can drive now, unless the
// run ends with it.
@(private = "file")
bridge_transport_serve_all :: proc(t: ^Bridge_Transport, handle: Bridge_Handler, ctx: rawptr) -> (answered: int, next: Bridge_Next) {
	first := t.driver
	if first != nil {
		answered, next = bridge_transport_serve(t, first, handle, ctx)
	}
	for c in t.connections {
		if next == .Stop || t.ended {
			return
		}
		if c == first {
			continue
		}
		bridge_transport_flush(t, c)
		count: int
		count, next = bridge_transport_serve(t, c, handle, ctx)
		answered += count
	}
	return
}

// Sends the reply that a .Hold kept back, and lets the poll read the Driver
// again. A Driver that has gone gets nothing.
bridge_transport_send_held :: proc(t: ^Bridge_Transport, reply: string) {
	t.holding = false
	if t.driver == nil {
		return
	}
	strings.builder_reset(&t.reply)
	strings.write_string(&t.reply, reply)
	bridge_transport_send(t, t.driver)
}

// Gives an Observer the event lines from now on.
bridge_transport_start_hearing :: proc(t: ^Bridge_Transport, peer: ^Bridge_Peer) {
	if !peer.hears {
		peer.hears = true
		peer.next_heard = bridge_heard_end(&t.heard)
	}
}

// False while no Observer hears, so a run with none spends nothing on events.
bridge_transport_hears :: proc(t: ^Bridge_Transport) -> bool {
	for c in t.connections {
		if c.hears && !c.gone {
			return true
		}
	}
	return false
}

bridge_transport_hear :: proc(t: ^Bridge_Transport, line: string) {
	bridge_heard_push(&t.heard, line, t.allocator)
}

// Gives each Observer what its socket can take now.
bridge_transport_send_heard :: proc(t: ^Bridge_Transport) {
	for c in t.connections {
		bridge_transport_flush(t, c)
	}
}

// Fills polled and waits. A socket that the host will not read or write now
// is left out, or its waiting bytes would end each wait at once.
@(private = "file")
bridge_transport_wait :: proc(t: ^Bridge_Transport, block: bool) {
	clear(&t.polled)
	append(&t.polled, bridge_poll_fd(t.listener, read = true, write = false))
	for c in t.connections {
		c.polled = 0
		read := bridge_transport_can_answer(t, c) || bridge_transport_can_keep(t, c)
		write := c.sent < len(c.out)
		if read || write {
			c.polled = len(t.polled)
			append(&t.polled, bridge_poll_fd(c.socket, read, write))
		}
	}
	bridge_poll_wait(t.polled[:], block)
	for c in t.connections {
		c.readable = c.polled > 0 && bridge_poll_ready(t.polled[c.polled])
	}
	if bridge_poll_ready(t.polled[0]) {
		bridge_transport_accept(t)
	}
	// A Driver can leave after the wait and before the accept. The host must
	// see that before the process that comes next asks to drive.
	if t.driver != nil {
		t.driver.readable = true
	}
}

@(private = "file")
bridge_transport_accept :: proc(t: ^Bridge_Transport) {
	for {
		socket, _, err := net.accept_tcp(t.listener)
		if err != nil {
			return
		}
		// Linux does not pass the listener's mode to the accepted socket.
		if net.set_blocking(socket, false) != nil {
			net.close(socket)
			continue
		}
		c := new(Bridge_Connection, t.allocator)
		c.socket = socket
		c.readable = true
		c.out = make([dynamic]u8, t.allocator)
		json_lines_init(&c.lines, t.allocator)
		bridge_name_set(&c.name, BRIDGE_UNNAMED)
		append(&t.connections, c)
	}
}

@(private = "file")
bridge_transport_can_answer :: proc(t: ^Bridge_Transport, c: ^Bridge_Connection) -> bool {
	if c.gone {
		return false
	}
	switch c.role {
	case .Driver:
		return !t.holding
	case .Observer:
		return c.sent == len(c.out)
	case .Undecided:
		return !c.waiting || t.driver == nil
	}
	return false
}

// A process that waits to drive gets no answer, and neither does a Driver during
// its steps. The host still reads their bytes, because that is how it learns that
// the process has left. Only a Driver with ends_run is read during its steps: any
// other one can send its requests, close its side and read the replies.
@(private = "file")
bridge_transport_can_keep :: proc(t: ^Bridge_Transport, c: ^Bridge_Connection) -> bool {
	waits := c.waiting && t.driver != nil
	steps := c == t.driver && t.holding && c.ends_run
	return !c.gone && (waits || steps) && len(c.lines.buf) - c.lines.start <= BRIDGE_MAX_LINE
}

@(private = "file")
bridge_transport_has_request :: proc(t: ^Bridge_Transport, c: ^Bridge_Connection) -> bool {
	return bridge_transport_can_answer(t, c) && json_lines_has_next(&c.lines)
}

// Answers the Driver until its socket is empty. Any other process gets one
// answer and a limited read in each poll, so it cannot hold up a Frame.
@(private = "file")
bridge_transport_serve :: proc(t: ^Bridge_Transport, c: ^Bridge_Connection, handle: Bridge_Handler, ctx: rawptr) -> (answered: int, next: Bridge_Next) {
	taken := 0
	for c.role == .Driver || (answered == 0 && taken < BRIDGE_MAX_LINE) {
		if !bridge_transport_can_answer(t, c) {
			if !bridge_transport_can_keep(t, c) || !c.readable {
				return
			}
			taken += bridge_transport_receive(t, c)
			continue
		}
		start := c.lines.start
		line, status := json_lines_next(&c.lines)
		if status == .None {
			if !c.readable {
				return
			}
			taken += bridge_transport_receive(t, c)
			continue
		}
		next = bridge_transport_answer(t, c, line, status, handle, ctx)
		c.waiting = next == .Wait
		if c.waiting {
			json_lines_unread(&c.lines, start)
			continue
		}
		answered += 1
		if next != .Read {
			return
		}
	}
	return
}

// Reads once. An empty socket clears readable, and a closed one drops c.
@(private = "file")
bridge_transport_receive :: proc(t: ^Bridge_Transport, c: ^Bridge_Connection) -> int {
	n, err := net.recv_tcp(c.socket, t.read_buf)
	if err == .Interrupted {
		return 0
	}
	if err == .Would_Block {
		c.readable = false
		return 0
	}
	if err != nil || n == 0 {
		c.readable = false
		bridge_transport_drop(t, c)
		return 0
	}
	json_lines_push(&c.lines, t.read_buf[:n])
	return n
}

@(private = "file")
bridge_transport_answer :: proc(t: ^Bridge_Transport, c: ^Bridge_Connection, line: string, status: Json_Line_Status, handle: Bridge_Handler, ctx: rawptr) -> (next: Bridge_Next) {
	strings.builder_reset(&t.reply)
	{
		context.temp_allocator = arenas.allocator(&t.scratch)
		defer arenas.free_all(&t.scratch)
		if status == .Too_Long {
			bridge_reply_error(&t.reply, "the request is longer than 1 MiB")
		} else {
			next = handle(ctx, c, line, &t.reply)
		}
	}
	switch next {
	case .Hold:
		t.holding = true
	case .Wait:
	case .Read, .Stop:
		bridge_transport_send(t, c)
	}
	return
}

// Sends the reply builder with a newline. The Driver waits for its reply, so
// the host blocks until the socket takes all of it. An Observer must not
// delay a Frame, so its reply can go out over many polls.
@(private = "file")
bridge_transport_send :: proc(t: ^Bridge_Transport, c: ^Bridge_Connection) {
	strings.write_byte(&t.reply, '\n')
	if c.role != .Driver {
		append(&c.out, ..t.reply.buf[:])
		bridge_transport_flush(t, c)
		return
	}
	sent, err := net.send_tcp(c.socket, t.reply.buf[:])
	if err == .Would_Block {
		if net.set_blocking(c.socket, true) != nil {
			bridge_transport_drop(t, c)
			return
		}
		_, err = net.send_tcp(c.socket, t.reply.buf[sent:])
		if err == nil && net.set_blocking(c.socket, false) != nil {
			bridge_transport_drop(t, c)
		}
	}
	if err != nil {
		bridge_transport_drop(t, c)
	}
}

// Gives the socket what it can take now: the rest of out, then event lines.
@(private = "file")
bridge_transport_flush :: proc(t: ^Bridge_Transport, c: ^Bridge_Connection) {
	for !c.gone {
		if c.sent == len(c.out) {
			clear(&c.out)
			c.sent = 0
			if c.hears {
				bridge_heard_take(&t.heard, &c.next_heard, &c.out)
			}
			if len(c.out) == 0 {
				return
			}
		}
		n, err := net.send_tcp(c.socket, c.out[c.sent:])
		c.sent += n
		if err == .Would_Block {
			return
		}
		if err != nil && err != .Interrupted {
			bridge_transport_drop(t, c)
		}
	}
}

// The next sweep frees c, because a caller can still hold it.
@(private = "file")
bridge_transport_drop :: proc(t: ^Bridge_Transport, c: ^Bridge_Connection) {
	if c.gone {
		return
	}
	net.close(c.socket)
	c.gone = true
	if t.driver == c {
		t.driver = nil
		t.ended = c.ends_run
	}
}

@(private = "file")
bridge_transport_sweep :: proc(t: ^Bridge_Transport) {
	#reverse for c, i in t.connections {
		if c.gone {
			json_lines_destroy(&c.lines)
			delete(c.out)
			free(c, t.allocator)
			ordered_remove(&t.connections, i)
		}
	}
}
