#+test
package engine

import "core:encoding/json"
import "core:fmt"
import "core:net"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:thread"
import "core:time"

LINK_TEST_TOKEN :: "12-34"
LINK_TEST_HELLO :: `{"op":"hello","token":"12-34"}`
LINK_TEST_READY :: `{"ok":true,"protocol":1,"project":null}`

// The test plays the Runner on a real socket of this machine.
Link_Run :: struct {
	s:        State,
	listener: net.TCP_Socket,
	runner:   net.TCP_Socket,
	// The step Inputs so far.
	links:    [dynamic]string,
	texts:    [dynamic]string,
	bytes:    [dynamic]string,
}

// The far end of a socket on its own thread, because a large write or read waits
// for the host.
Link_Peer :: struct {
	thread: ^thread.Thread,
	socket: net.TCP_Socket,
	lines:  []string,
	data:   []u8,
}

link_run_open :: proc(t: ^testing.T, r: ^Link_Run, token := LINK_TEST_TOKEN, mode := Run_Mode.Lockstep) {
	err: net.Network_Error
	r.listener, err = net.listen_tcp({net.IP4_Loopback, 0})
	testing.expect_value(t, err, nil)
	endpoint, _ := net.bound_endpoint(r.listener)
	link_run_init(r, {address = fmt.tprintf("127.0.0.1:%v", endpoint.port), token = token}, mode)
}

link_run_init :: proc(r: ^Link_Run, runner: Runner_Place, mode := Run_Mode.Lockstep) {
	queries := make([]Query, 1, context.temp_allocator)
	queries[0] = {tag = .Listen, payload = {listen = roc_str_from_slice("runner")}}
	fake_host_init(&r.s, mode = mode, queries = queries, runner = runner)
	r.links = make([dynamic]string, context.temp_allocator)
	r.texts = make([dynamic]string, context.temp_allocator)
	r.bytes = make([dynamic]string, context.temp_allocator)
}

link_run_close :: proc(r: ^Link_Run) {
	queries := g_fake.queries
	fake_host_destroy(&r.s)
	for query in queries { roc_decref(query) }
	if r.runner != 0 { net.close(r.runner) }
	if r.listener != 0 { net.close(r.listener) }
}

// Runs one Frame, and keeps what its step got.
link_run_step :: proc(r: ^Link_Run, commands: ..Command) {
	g_fake.next_commands = commands
	steps := g_fake.steps
	frame_run(&r.s, fake_platform(r.s.clock.fixed_dt))
	if g_fake.steps == steps { return }
	append(&r.links, ..g_fake.links)
	append(&r.texts, ..g_fake.port_texts)
	append(&r.bytes, ..g_fake.port_bytes)
}

// Runs Frames until list has count rows. A socket needs some time.
link_run_until :: proc(t: ^testing.T, r: ^Link_Run, list: ^[dynamic]string, count: int, loc := #caller_location) {
	start := time.tick_now()
	for len(list) < count && time.tick_since(start) < 5 * time.Second {
		link_run_step(r)
		time.sleep(time.Millisecond)
	}
	testing.expectf(t, len(list) >= count, "got %v of %v rows in 5 s", len(list), count, loc = loc)
}

// Takes the connection of the host and reads its hello.
link_run_accept :: proc(t: ^testing.T, r: ^Link_Run) -> string {
	for _ in 0 ..< 3 { link_run_step(r) }
	err: net.Network_Error
	r.runner, _, err = net.accept_tcp(r.listener)
	testing.expect_value(t, err, nil)
	for _ in 0 ..< 3 { link_run_step(r) }
	return link_runner_read(t, r, 1)
}

link_runner_read :: proc(t: ^testing.T, r: ^Link_Run, lines: int) -> string {
	return strings.trim_suffix(driver_read_lines(t, r.runner, lines), "\n")
}

link_run_join :: proc(t: ^testing.T, r: ^Link_Run) {
	link_run_step(r, fake_open_link("runner"))
	link_run_accept(t, r)
	driver_send(t, r.runner, LINK_TEST_READY + "\n")
	link_run_until(t, r, &r.links, 1)
	expect_strings(t, r.links[:], `"Opened"`)
	clear(&r.links)
	clear(&r.texts)
}

fake_open_link :: proc(port: string) -> Command {
	return {tag = .OpenLink, payload = {open_link = roc_str_from_slice(port)}}
}

fake_tell :: proc(port, msg: string) -> Command {
	return {tag = .Tell, payload = {tell = {port = roc_str_from_slice(port), msg = roc_str_from_slice(msg)}}}
}

fake_tell_bytes :: proc(port: string, bytes: []u8) -> Command {
	return {tag = .TellBytes, payload = {tell_bytes = {port = roc_str_from_slice(port), bytes = roc_list_from_slice(bytes)}}}
}

expect_strings :: proc(t: ^testing.T, got: []string, want: ..string, loc := #caller_location) {
	same := len(got) == len(want)
	for text, i in want { same = same && got[i] == text }
	testing.expectf(t, same, "got %q, want %q", got, want, loc = loc)
}

@(test)
test_an_app_with_no_runner_gets_an_error_for_a_link :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_init(&r, {})
	defer link_run_close(&r)

	link_run_step(&r, fake_open_link("runner"), fake_tell("runner", "hi"))
	testing.expect_value(t, len(r.links), 0)
	link_run_step(&r)
	expect_strings(t, r.links[:], `{"Lost":{"sent":1,"received":0}}`, `{"Failed":"NoRunner"}`)
	link_run_step(&r)
	testing.expect_value(t, len(r.links), 2)
}

@(test)
test_a_link_opens_with_the_token_and_carries_text_both_ways :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)

	link_run_step(&r, fake_open_link("runner"), fake_tell("runner", `{"op":"log"}`), fake_tell("other", "not for the Runner"))
	testing.expect_value(t, link_run_accept(t, &r), LINK_TEST_HELLO)
	testing.expect_value(t, len(r.links), 0)

	driver_send(t, r.runner, LINK_TEST_READY + "\n")
	link_run_until(t, &r, &r.links, 1)
	expect_strings(t, r.links[:], `"Opened"`)
	expect_strings(t, r.texts[:], "runner " + LINK_TEST_READY)
	link_run_step(&r)
	testing.expect_value(t, link_runner_read(t, &r, 1), `{"op":"log"}`)

	clear(&r.texts)
	driver_send(t, r.runner, "{\"a\":1}\n{\"é")
	driver_send(t, r.runner, "\":2}\n")
	link_run_until(t, &r, &r.texts, 2)
	expect_strings(t, r.texts[:], `runner {"a":1}`, `runner {"é":2}`)
	link_run_step(&r, fake_tell("runner", "one"), fake_tell("runner", "two"))
	link_run_step(&r)
	testing.expect_value(t, link_runner_read(t, &r, 2), "one\ntwo")
	testing.expect_value(t, len(r.links), 1)
}

@(test)
test_a_wrong_token_gives_the_reason_of_the_runner :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r, token = "a \"b\"")
	defer link_run_close(&r)

	link_run_step(&r, fake_open_link("runner"), fake_tell("runner", "never sent"))
	testing.expect_value(t, link_run_accept(t, &r), `{"op":"hello","token":"a \"b\""}`)
	driver_send(t, r.runner, `{"ok":false,"error":"the token is wrong"}` + "\n")
	link_run_until(t, &r, &r.links, 2)
	expect_strings(t, r.links[:], `{"Lost":{"sent":1,"received":0}}`, `{"Failed":{"Refused":"the token is wrong"}}`)
	testing.expect_value(t, len(r.texts), 0)
	expect_runner_left(t, &r)
}

// The host closed its end, and sent nothing that the test did not read.
expect_runner_left :: proc(t: ^testing.T, r: ^Link_Run, loc := #caller_location) {
	buf: [64]u8
	n, _ := net.recv_tcp(r.runner, buf[:])
	testing.expect_value(t, n, 0, loc = loc)
}

@(test)
test_a_runner_that_does_not_speak_its_protocol_is_refused :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	for answer in ([]string{"HTTP/1.1 400 Bad Request\r\n", "#2\n{}", "[]\n", "{\"event\":\"log\"}\n"}) {
		r: Link_Run
		link_run_open(t, &r)
		defer link_run_close(&r)
		link_run_step(&r, fake_open_link("runner"))
		link_run_accept(t, &r)
		driver_send(t, r.runner, answer)
		link_run_until(t, &r, &r.links, 1)
		expect_strings(t, r.links[:], `{"Failed":{"Refused":"the answer is not one of a Runner"}}`)
	}
}

@(test)
test_a_runner_that_does_not_answer_gives_not_reached :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)

	r.s.seam.link.patience = 30 * time.Millisecond
	link_run_step(&r, fake_open_link("runner"))
	link_run_accept(t, &r)
	link_run_until(t, &r, &r.links, 1)
	expect_strings(t, r.links[:], `{"Failed":{"NotReached":"the Runner gave no answer in time"}}`)

	clear(&r.links)
	net.close(r.runner)
	r.s.seam.link.patience = LINK_PATIENCE
	link_run_step(&r, fake_open_link("runner"))
	link_run_accept(t, &r)
	net.close(r.runner)
	r.runner = 0
	link_run_until(t, &r, &r.links, 1)
	expect_strings(t, r.links[:], `{"Failed":{"NotReached":"the Runner closed the connection and gave no answer"}}`)
}

@(test)
test_a_runner_gets_its_time_to_answer_after_a_long_frame :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)

	r.s.seam.link.patience = 200 * time.Millisecond
	link_run_step(&r, fake_open_link("runner"))
	link_run_step(&r)
	time.sleep(250 * time.Millisecond)
	link_run_step(&r)
	testing.expect_value(t, link_run_accept(t, &r), LINK_TEST_HELLO)
	driver_send(t, r.runner, LINK_TEST_READY + "\n")
	link_run_until(t, &r, &r.links, 1)
	expect_strings(t, r.links[:], `"Opened"`)
}

@(test)
test_a_link_reaches_only_a_port_of_this_machine :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	// A port that had a listener a moment ago has none now.
	listener, _ := net.listen_tcp({net.IP4_Loopback, 0})
	endpoint, _ := net.bound_endpoint(listener)
	net.close(listener)
	empty := fmt.tprintf("127.0.0.1:%v", endpoint.port)
	bad_address := `{"Failed":{"NotReached":"ROCCO_RUNNER must be a port of 127.0.0.1, such as 127.0.0.1:50123"}}`
	cases := [?][2]string {
		{empty, fmt.tprintf(`{{"Failed":{{"NotReached":"nothing answers at %v"}}}}`, empty)},
		{"10.0.0.1:80", bad_address},
		{"example.com:80", bad_address},
		{"127.0.0.1", bad_address},
		{"50123", bad_address},
	}
	for c in cases {
		r: Link_Run
		link_run_init(&r, {address = c[0], token = LINK_TEST_TOKEN})
		defer link_run_close(&r)
		link_run_step(&r, fake_open_link("runner"))
		link_run_until(t, &r, &r.links, 1)
		expect_strings(t, r.links[:], c[1])
	}
}

@(test)
test_a_lost_runner_gives_its_last_lines_and_then_closed :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)
	link_run_join(t, &r)

	driver_send(t, r.runner, "last\nhalf a li")
	net.close(r.runner)
	r.runner = 0
	link_run_until(t, &r, &r.links, 1)
	expect_strings(t, r.links[:], `"Closed"`)
	expect_strings(t, r.texts[:], "runner last")

	// The port is an ordinary one now, and a later OpenLink makes a new Link.
	clear(&r.links)
	link_run_step(&r, fake_tell("runner", "nobody"))
	link_run_step(&r)
	testing.expect_value(t, len(r.links), 0)
	link_run_join(t, &r)
	driver_send(t, r.runner, "again\n")
	link_run_until(t, &r, &r.texts, 1)
	expect_strings(t, r.texts[:], "runner again")
}

@(test)
test_a_run_has_one_link_at_a_time :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)

	link_run_step(&r, fake_open_link("runner"), fake_open_link("second"))
	link_run_step(&r)
	expect_strings(t, r.links[:], `{"Failed":"AlreadyOpen"}`)
	clear(&r.links)
	link_run_accept(t, &r)
	driver_send(t, r.runner, LINK_TEST_READY + "\n")
	link_run_until(t, &r, &r.links, 1)
	link_run_step(&r, fake_open_link("runner"), fake_tell("second", "no"), fake_tell("runner", "yes"))
	link_run_step(&r)
	expect_strings(t, r.links[:], `"Opened"`, `{"Failed":"AlreadyOpen"}`)
	testing.expect_value(t, link_runner_read(t, &r, 1), "yes")
}

@(test)
test_a_link_carries_bytes_both_ways :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)
	link_run_join(t, &r)

	driver_send(t, r.runner, "#4\na\n\x00\xFFtext\n#0\n#2\n#")
	link_run_until(t, &r, &r.bytes, 2)
	driver_send(t, r.runner, "9")
	link_run_until(t, &r, &r.bytes, 3)
	expect_strings(t, r.bytes[:], "runner a\n\x00\xFF", "runner ", "runner #9")
	expect_strings(t, r.texts[:], "runner text")

	link_run_step(&r, fake_tell_bytes("runner", {'x', '\n', 0, 255}), fake_tell("runner", "after"), fake_tell_bytes("other", {1}))
	link_run_step(&r)
	testing.expect_value(t, link_runner_read(t, &r, 3), "#4\nx\n\x00\xFFafter")
	testing.expect_value(t, len(r.links), 0)
}

@(test)
test_a_message_that_the_link_cannot_carry_is_lost_and_counted :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)
	link_run_join(t, &r)
	long := strings.repeat("x", LINK_MESSAGE_MAX + 1, context.temp_allocator)

	link_run_step(&r, fake_tell("runner", "two\nlines"), fake_tell("runner", "#1"), fake_tell("runner", long), fake_tell_bytes("runner", transmute([]u8)long), fake_tell("runner", "good"))
	link_run_step(&r)
	expect_strings(t, r.links[:], `{"Lost":{"sent":4,"received":0}}`)
	testing.expect_value(t, link_runner_read(t, &r, 1), "good")

	clear(&r.links)
	sender := link_send_apart(r.runner, {long, "\n", "bad \xFF\n", fmt.tprintf("#%v\n", len(long)), long, "fine\n"})
	link_run_until(t, &r, &r.texts, 1)
	thread_end(sender)
	link_run_step(&r)
	expect_strings(t, r.texts[:], "runner fine")
	testing.expect_value(t, link_lost_received(t, r.links[:]), 3)
}

@(test)
test_a_frame_that_the_host_cannot_read_closes_the_link :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	for header in ([]string{"#\n", "#-1\n", "#1_0\n", "#9999999999999\n", "#4 \n"}) {
		r: Link_Run
		link_run_open(t, &r)
		defer link_run_close(&r)
		link_run_join(t, &r)
		driver_send(t, r.runner, header)
		link_run_until(t, &r, &r.links, 1)
		expect_strings(t, r.links[:], `"Closed"`)
	}
}

// A slow app takes no step while the Runner writes far more than the limit. No
// Frame waits, the Runner is never held up, and the app gets the newest lines.
@(test)
test_a_slow_app_gets_the_newest_lines_and_the_count_of_the_lost_ones :: proc(t: ^testing.T) {
	LINES :: 3 * LINK_WAITING_MAX / (64 * 1024)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)
	link_run_join(t, &r)

	pad := strings.repeat("x", 64 * 1024 - 8, context.temp_allocator)
	lines := make([]string, LINES, context.temp_allocator)
	for &line, i in lines { line = fmt.tprintf("%06d%v\n", i, pad) }
	sender := link_send_apart(r.runner, lines)
	link := &r.s.seam.link
	// No time passes on the Real clock, so these Frames run no step.
	r.s.mode = .Real_Clock
	steps := r.s.steps
	start := time.tick_now()
	for after := 0; after < 10 && time.tick_since(start) < 20 * time.Second; {
		if thread_ended(sender) { after += 1 }
		frame_start := time.tick_now()
		frame_run(&r.s, fake_platform(0))
		testing.expect(t, time.tick_since(frame_start) < time.Second)
		testing.expect(t, link.waiting_bytes <= LINK_WAITING_MAX)
	}
	thread_end(sender)
	testing.expect_value(t, r.s.steps, steps)
	r.s.mode = .Lockstep

	link_run_step(&r)
	count := len(r.texts)
	testing.expect(t, count > 100 && count < LINES)
	testing.expect_value(t, r.texts[count - 1][:len("runner ") + 6], fmt.tprintf("runner %06d", LINES - 1))
	testing.expect_value(t, link_lost_received(t, r.links[:]), LINES - count)
	clear(&r.links)
	link_run_step(&r)
	testing.expect_value(t, len(r.links), 0)
}

// The Runner reads nothing, so the host keeps what fits and drops the rest.
@(test)
test_a_slow_runner_gets_the_oldest_messages_and_holds_up_no_frame :: proc(t: ^testing.T) {
	TELLS :: 12
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)
	link_run_join(t, &r)

	big := strings.repeat("x", LINK_MESSAGE_MAX - 1, context.temp_allocator)
	lost := 0
	for i in 0 ..< TELLS {
		start := time.tick_now()
		link_run_step(&r, fake_tell("runner", fmt.tprintf("%c%v", 'a' + rune(i), big)))
		testing.expect(t, time.tick_since(start) < time.Second)
	}
	link_run_step(&r)
	lost = link_lost_sent(t, r.links[:])
	testing.expect(t, lost >= TELLS - 6 && lost < TELLS)

	// The ones that the host kept arrive whole and in order.
	got := link_read_apart(r.runner, (TELLS - lost) * (LINK_MESSAGE_MAX + 1))
	start := time.tick_now()
	for !thread_ended(got) && time.tick_since(start) < 20 * time.Second { link_run_step(&r) }
	thread_end(got)
	text := string(got.data[:])
	for i in 0 ..< TELLS - lost {
		testing.expect_value(t, text[i * (LINK_MESSAGE_MAX + 1)], 'a' + u8(i))
		testing.expect_value(t, text[(i + 1) * (LINK_MESSAGE_MAX + 1) - 1], '\n')
	}
}

link_send_apart :: proc(socket: net.TCP_Socket, lines: []string) -> ^Link_Peer {
	peer := new(Link_Peer, context.temp_allocator)
	peer.socket, peer.lines = socket, slice.clone(lines, context.temp_allocator)
	peer.thread = thread.create_and_start_with_poly_data(peer, proc(peer: ^Link_Peer) {
		for line in peer.lines { net.send_tcp(peer.socket, transmute([]u8)line) }
	})
	return peer
}

link_read_apart :: proc(socket: net.TCP_Socket, count: int) -> ^Link_Peer {
	peer := new(Link_Peer, context.temp_allocator)
	peer.socket, peer.data = socket, make([]u8, count, context.temp_allocator)
	peer.thread = thread.create_and_start_with_poly_data(peer, proc(peer: ^Link_Peer) {
		for got := 0; got < len(peer.data); {
			n, err := net.recv_tcp(peer.socket, peer.data[got:])
			if err != nil || n == 0 { return }
			got += n
		}
	})
	return peer
}

thread_ended :: proc(peer: ^Link_Peer) -> bool {
	return thread.is_done(peer.thread)
}

thread_end :: proc(peer: ^Link_Peer) {
	thread.destroy(peer.thread)
}

link_lost_received :: proc(t: ^testing.T, links: []string) -> int {
	return link_lost(t, links, "received")
}

link_lost_sent :: proc(t: ^testing.T, links: []string) -> int {
	return link_lost(t, links, "sent")
}

// The sum of one count over each Lost. A test can get more than one.
link_lost :: proc(t: ^testing.T, links: []string, key: string) -> (sum: int) {
	for link in links {
		lost, _ := driver_parse(t, link)["Lost"].(json.Object)
		count, _ := lost[key].(json.Integer)
		sum += int(count)
	}
	return
}

@(test)
test_a_message_that_the_app_does_not_listen_for_is_lost :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	defer link_run_close(&r)

	link_run_step(&r, fake_open_link("unheard"))
	link_run_accept(t, &r)
	driver_send(t, r.runner, LINK_TEST_READY + "\none\n#1\nx")
	start := time.tick_now()
	for link_lost_received(t, r.links[:]) < 3 && time.tick_since(start) < 5 * time.Second { link_run_step(&r) }
	testing.expect_value(t, link_lost_received(t, r.links[:]), 3)
	testing.expect_value(t, len(r.texts) + len(r.bytes), 0)

	clear(&r.links)
	driver_send(t, r.runner, "last\n")
	net.close(r.runner)
	r.runner = 0
	for _ in 0 ..< 200 {
		link_run(&r.s.seam.link, steps = false)
		if r.s.seam.link.state == .Closed { break }
		time.sleep(time.Millisecond)
	}
	link_run_step(&r)
	expect_strings(t, r.links[:], `{"Lost":{"sent":0,"received":1}}`, `"Closed"`)
}

// The app quits right after it asks the Runner for something.
@(test)
test_the_end_of_the_run_sends_what_the_socket_takes :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	link_run_open(t, &r)
	link_run_join(t, &r)
	runner := r.runner
	r.runner = 0
	link_run_step(&r, fake_tell("runner", `{"op":"stop"}`), {tag = .Quit})
	link_run_close(&r)
	defer net.close(runner)
	testing.expect_value(t, driver_read_lines(t, runner, 1), `{"op":"stop"}` + "\n")
}
