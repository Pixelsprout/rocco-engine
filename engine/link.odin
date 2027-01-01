package engine

import "core:container/queue"
import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:strings"
import "core:time"
import "system"

RUNNER_ENV :: "ROCCO_RUNNER"
RUNNER_TOKEN_ENV :: "ROCCO_RUNNER_TOKEN"
// The most bytes that wait in each direction. Each message counts as at least
// its own record, so empty ones cannot fill memory.
LINK_WAITING_MAX :: 16 * mem.Megabyte
// The most bytes that one Frame reads, so a Runner that always writes cannot
// hold it up.
LINK_FRAME_READ :: 1 * mem.Megabyte
LINK_READ_SIZE :: 64 * mem.Kilobyte
// The Runner takes connections between its other work, which can wait this long
// for a client that reads nothing.
LINK_PATIENCE :: 15 * time.Second

// Where the Runner listens, and what it wants to hear first. Empty for an app
// that no Runner started.
Runner_Place :: struct {
	address: string,
	token:   string,
}

Link_State :: enum {
	Closed,
	// A step asked, and the next Frame with a step connects. So a Driver can
	// still say that it plays the Runner.
	Asked,
	Connecting,
	// The Runner has the token and did not answer yet.
	Greeting,
	Open,
	// The Driver plays the Runner, so no socket opens.
	Driven,
}

Link_Event_Kind :: enum {
	Opened,
	Closed,
	Lost,
	Already_Open,
	No_Runner,
	Not_Supported,
	Not_Reached,
	Refused,
}

Link_Event :: struct {
	kind:           Link_Event_Kind,
	// The reason of Not_Reached and Refused.
	why:            string,
	// The counts of Lost.
	sent, received: u64,
}

Link_Message_Kind :: enum {
	Text,
	Bytes,
}

Link_Message :: struct {
	kind: Link_Message_Kind,
	port: string,
	data: string,
}

// What the next step gets from the Link.
Link_Delivery :: struct {
	events:   []Link_Event,
	messages: []Link_Message,
}

// The one connection of a run to its Runner. Every socket call is on the Frame
// thread and returns at once.
Link :: struct {
	state:         Link_State,
	runner:        Runner_Place,
	// The name that the app gave the port. Empty while Closed.
	port:          string,
	socket:        Link_Socket,
	// When the host began to connect, and then when it sent the hello.
	since:         time.Tick,
	patience:      time.Duration,
	input:         Link_Reader,
	// The messages for the Runner as it reads them, and how much of them the socket took.
	out:           [dynamic]u8,
	sent:          int,
	// The size of each message in out that the socket did not take whole, and how much
	// it took of the first one.
	out_sizes:     queue.Queue(int),
	head_sent:     int,
	// The next step takes these.
	events:        [dynamic]Link_Event,
	waiting:       queue.Queue(Link_Message),
	waiting_bytes: int,
	// What the last link_take gave.
	taken:         [dynamic]Link_Message,
	lost_sent:     u64,
	lost_received: u64,
	read_buf:      []u8,
	allocator:     mem.Allocator,
}

link_init :: proc(l: ^Link, runner: Runner_Place, allocator: mem.Allocator) {
	l.allocator = allocator
	l.runner = {address = strings.clone(runner.address, allocator), token = strings.clone(runner.token, allocator)}
	l.patience = LINK_PATIENCE
	l.out = make([dynamic]u8, allocator)
	l.events = make([dynamic]Link_Event, allocator)
	l.taken = make([dynamic]Link_Message, allocator)
	queue.init(&l.out_sizes, allocator = allocator)
	queue.init(&l.waiting, allocator = allocator)
	link_reader_init(&l.input, allocator)
}

// The Runner gets what its socket can still take.
link_destroy :: proc(l: ^Link) {
	if l.allocator.procedure == nil { return }
	link_flush(l)
	link_end(l)
	for queue.len(l.waiting) > 0 { link_drop_oldest(l) }
	link_forget_taken(l)
	for event in l.events { delete(event.why, l.allocator) }
	delete(l.events)
	delete(l.taken)
	delete(l.out)
	delete(l.read_buf, l.allocator)
	delete(l.runner.address, l.allocator)
	delete(l.runner.token, l.allocator)
	queue.destroy(&l.out_sizes)
	queue.destroy(&l.waiting)
	link_reader_destroy(&l.input)
	l^ = {}
}

// Runs the OpenLink Command.
link_ask :: proc(l: ^Link, port: string) {
	#partial switch l.state {
	case .Closed:
		l.state = .Asked
		l.port = strings.clone(port, l.allocator)
	case .Driven:
	case:
		append(&l.events, Link_Event{kind = .Already_Open})
	}
}

// A Tell or a TellBytes on the Link's port waits for the Runner. On any other
// port it does nothing.
link_tell :: proc(l: ^Link, port, text: string) {
	if link_carries(l, port) {
		link_queue(l, {kind = .Text, data = text})
	}
}

link_tell_bytes :: proc(l: ^Link, port: string, bytes: []u8) {
	if link_carries(l, port) {
		link_queue(l, {kind = .Bytes, data = string(bytes)})
	}
}

@(private = "file")
link_carries :: proc(l: ^Link, port: string) -> bool {
	return l.state != .Closed && l.state != .Driven && l.port == port
}

@(private = "file")
link_queue :: proc(l: ^Link, m: Link_Message) {
	start := len(l.out)
	cost := start - l.sent + len(m.data) + (queue.len(l.out_sizes) + 1) * LINK_HEADER_COST
	if !link_message_fits(m) || cost > LINK_WAITING_MAX {
		l.lost_sent += 1
		return
	}
	link_message_write(&l.out, m)
	queue.push_back(&l.out_sizes, len(l.out) - start)
}

// Makes the Driver the Runner of this run, and gives the next step its messages and
// events. False while a real Runner has the Link, because its lines would mix
// with the ones of the Driver.
link_drive :: proc(l: ^Link, given: Link_Delivery) -> (ok: bool) {
	#partial switch l.state {
	case .Connecting, .Greeting, .Open:
		return false
	case .Asked:
		link_end(l)
		clear(&l.events)
	}
	l.state = .Driven
	for event in given.events {
		append(&l.events, event)
		l.events[len(l.events) - 1].why = strings.clone(event.why, l.allocator)
	}
	for m in given.messages { link_keep(l, m) }
	return true
}

// Moves the Link on by what its socket can do now. steps is false in a Frame
// that runs no step.
link_run :: proc(l: ^Link, steps: bool) {
	#partial switch l.state {
	case .Asked:
		if steps { link_connect(l) }
	case .Connecting:
		if link_socket_writable(l.socket) { link_greet(l) }
	case .Greeting:
		link_receive(l)
	case .Open:
		link_flush(l)
		link_receive(l)
	}
	if (l.state == .Connecting || l.state == .Greeting) && time.tick_since(l.since) > l.patience {
		link_fail(l, .Not_Reached, "the Runner gave no answer in time")
	}
}

@(private = "file")
link_connect :: proc(l: ^Link) {
	when !LINK_SUPPORTED {
		link_fail(l, .Not_Supported)
	} else {
		if l.runner.address == "" {
			link_fail(l, .No_Runner)
			return
		}
		why: string
		l.socket, why = link_socket_dial(l.runner.address)
		if why != "" {
			link_fail(l, .Not_Reached, why)
			return
		}
		if l.read_buf == nil { l.read_buf = make([]u8, LINK_READ_SIZE, l.allocator) }
		link_reader_reset(&l.input)
		l.since = time.tick_now()
		l.state = .Connecting
	}
}

// A socket that could not connect fails here. A new one takes this line whole.
@(private = "file")
link_greet :: proc(l: ^Link) {
	hello := strings.builder_make(context.temp_allocator)
	strings.write_string(&hello, `{"op":"hello"`)
	bridge_reply_field(&hello, "token", l.runner.token)
	strings.write_string(&hello, "}\n")
	if n, closed := link_socket_send(l.socket, hello.buf[:]); closed || n < len(hello.buf) {
		link_fail(l, .Not_Reached, fmt.tprintf("nothing answers at %v", l.runner.address))
		return
	}
	l.state = .Greeting
	// The time to answer starts with the question, also after a long Frame.
	l.since = time.tick_now()
}

// Gives the socket what it can take now.
link_flush :: proc(l: ^Link) {
	if l.state != .Open || len(l.out) == 0 { return }
	// A closed socket says so in the next read, after the last lines.
	n, _ := link_socket_send(l.socket, l.out[l.sent:])
	l.sent += n
	l.head_sent += n
	for queue.len(l.out_sizes) > 0 && queue.front(&l.out_sizes) <= l.head_sent {
		l.head_sent -= queue.pop_front(&l.out_sizes)
	}
	if l.sent == len(l.out) || l.sent > LINK_FRAME_READ {
		remove_range(&l.out, 0, l.sent)
		l.sent = 0
	}
}

@(private = "file")
link_receive :: proc(l: ^Link) {
	for taken := 0; taken < LINK_FRAME_READ; {
		n, closed := link_socket_receive(l.socket, l.read_buf)
		if closed {
			if l.state == .Greeting {
				link_fail(l, .Not_Reached, "the Runner closed the connection and gave no answer")
			} else {
				link_close(l)
			}
			return
		}
		if n == 0 { return }
		taken += n
		link_reader_push(&l.input, l.read_buf[:n])
		for l.state == .Greeting || l.state == .Open {
			message, status := link_reader_next(&l.input)
			if status == .None { break }
			link_hear(l, message, status)
		}
		if l.state == .Closed { return }
	}
}

@(private = "file")
link_hear :: proc(l: ^Link, message: Link_Message, status: Link_Read_Status) {
	if l.state == .Greeting {
		why, refused := link_refusal(message, status)
		if refused {
			link_fail(l, .Refused, why)
			return
		}
		l.state = .Open
		append(&l.events, Link_Event{kind = .Opened})
	}
	switch status {
	case .None:
	case .Dropped:
		l.lost_received += 1
	case .Broken:
		system.eprintln("the Runner sent a byte count that the host cannot read, so the Link closes")
		link_close(l)
	case .Message:
		link_keep(l, {kind = message.kind, port = l.port, data = message.data})
	}
}

// The answer to the hello is an object with "ok", as on the Bridge.
@(private = "file")
link_refusal :: proc(message: Link_Message, status: Link_Read_Status) -> (why: string, refused: bool) {
	value: json.Value
	if status == .Message && message.kind == .Text {
		value, _ = json.parse_string(message.data, allocator = context.temp_allocator)
	}
	answer, _ := value.(json.Object)
	if ok, _ := answer["ok"].(json.Boolean); ok { return "", false }
	text, has_text := answer["error"].(json.String)
	return text if has_text else "the answer is not one of a Runner", true
}

// The oldest messages go first when too much waits, so the app gets the last
// state of the Runner.
@(private = "file")
link_keep :: proc(l: ^Link, m: Link_Message) {
	queue.push_back(&l.waiting, Link_Message{kind = m.kind, port = strings.clone(m.port, l.allocator), data = strings.clone(m.data, l.allocator)})
	l.waiting_bytes += link_message_cost(m)
	for l.waiting_bytes > LINK_WAITING_MAX {
		link_drop_oldest(l)
		l.lost_received += 1
	}
}

@(private = "file")
link_message_cost :: proc(m: Link_Message) -> int {
	return size_of(Link_Message) + len(m.port) + len(m.data)
}

@(private = "file")
link_drop_oldest :: proc(l: ^Link) {
	m := queue.pop_front(&l.waiting)
	l.waiting_bytes -= link_message_cost(m)
	delete(m.port, l.allocator)
	delete(m.data, l.allocator)
}

@(private = "file")
link_forget_taken :: proc(l: ^Link) {
	for m in l.taken {
		delete(m.port, l.allocator)
		delete(m.data, l.allocator)
	}
	clear(&l.taken)
}

@(private = "file")
link_fail :: proc(l: ^Link, kind: Link_Event_Kind, why := "") {
	link_end(l)
	append(&l.events, Link_Event{kind = kind, why = strings.clone(why, l.allocator)})
}

@(private = "file")
link_close :: proc(l: ^Link) {
	link_end(l)
	append(&l.events, Link_Event{kind = .Closed})
}

// What the socket did not take is lost, and a Lost says so before the end.
@(private = "file")
link_end :: proc(l: ^Link) {
	#partial switch l.state {
	case .Connecting, .Greeting, .Open:
		link_socket_close(l.socket)
	}
	l.socket = {}
	l.lost_sent += u64(queue.len(l.out_sizes))
	queue.clear(&l.out_sizes)
	clear(&l.out)
	l.sent, l.head_sent = 0, 0
	delete(l.port, l.allocator)
	l.port = ""
	l.state = .Closed
	link_note_lost(l)
}

@(private = "file")
link_note_lost :: proc(l: ^Link) {
	if l.lost_sent + l.lost_received == 0 { return }
	append(&l.events, Link_Event{kind = .Lost, sent = l.lost_sent, received = l.lost_received})
	l.lost_sent, l.lost_received = 0, 0
}

// Empties the Link for the next step. A message that no Query in queries
// Listens for is lost. The messages live until the next call, and the events in
// the temp allocator.
link_take :: proc(l: ^Link, queries: []Query) -> (delivery: Link_Delivery) {
	link_forget_taken(l)
	for queue.len(l.waiting) > 0 {
		if ports_listened(queries, queue.front(&l.waiting).port) {
			append(&l.taken, queue.pop_front(&l.waiting))
		} else {
			link_drop_oldest(l)
			l.lost_received += 1
		}
	}
	l.waiting_bytes = 0
	// The Driver says itself what its Link lost.
	if l.state == .Driven { l.lost_received = 0 }
	// Closed is the last word on a Link.
	closed := len(l.events) > 0 && l.events[len(l.events) - 1].kind == .Closed
	if closed { pop(&l.events) }
	link_note_lost(l)
	if closed { append(&l.events, Link_Event{kind = .Closed}) }
	delivery.messages = l.taken[:]
	if len(l.events) > 0 {
		delivery.events = make([]Link_Event, len(l.events), context.temp_allocator)
		for event, i in l.events {
			delivery.events[i] = event
			delivery.events[i].why = strings.clone(event.why, context.temp_allocator)
			delete(event.why, l.allocator)
		}
		clear(&l.events)
	}
	return
}
