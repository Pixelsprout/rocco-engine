#+test
package rocco_websocket

import "core:fmt"
import "core:net"
import "core:strings"
import "core:testing"
import "core:time"

// Each wait ends here, so a broken client fails and cannot hang.
TEST_LIMIT :: 5 * time.Second

// One client and one scripted server on a real loopback socket.
Peer :: struct {
	client:   Client,
	listener: net.TCP_Socket,
	socket:   net.TCP_Socket,
	url:      string,
}

peer_listen :: proc(t: ^testing.T, p: ^Peer) {
	err: net.Network_Error
	p.listener, err = net.listen_tcp({net.IP4_Loopback, 0})
	testing.expect_value(t, err, nil)
	endpoint, _ := net.bound_endpoint(p.listener)
	p.url = fmt.tprintf("ws://127.0.0.1:%v/game", endpoint.port)
}

peer_destroy :: proc(p: ^Peer) {
	client_destroy(&p.client)
	if p.socket != 0 {
		net.close(p.socket)
	}
	net.close(p.listener)
	free_all(context.temp_allocator)
}

// Connects as "a" and answers the handshake. extra follows it in one send.
peer_open :: proc(t: ^testing.T, p: ^Peer, extra := "") {
	peer_listen(t, p)
	testing.expect_value(t, client_tell(&p.client, fmt.tprintf("connect a chat %v", p.url)), "")
	err: net.Accept_Error
	p.socket, _, err = net.accept_tcp(p.listener)
	testing.expect_value(t, err, nil)
	net.set_blocking(p.socket, false)
	request := peer_receive(t, p, "\r\n\r\n")
	i := strings.index(request, "Sec-WebSocket-Key: ")
	key := request[i + 19:][:24]
	peer_send(p, fmt.tprintf("HTTP/1.1 101 OK\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %v\r\nSec-WebSocket-Protocol: chat\r\n\r\n%v", accept_of(key), extra))
	expect_event(t, p, "open a chat")
}

peer_send :: proc(p: ^Peer, text: string) {
	net.send_tcp(p.socket, transmute([]byte)text)
}

// Polls the client until the server got bytes that end in suffix.
peer_receive :: proc(t: ^testing.T, p: ^Peer, suffix: string, loc := #caller_location) -> string {
	got := make([dynamic]byte, context.temp_allocator)
	buffer: [4096]byte
	start := time.tick_now()
	for time.tick_since(start) < TEST_LIMIT {
		client_poll(&p.client, read = true)
		n, _ := net.recv_tcp(p.socket, buffer[:])
		append(&got, ..buffer[:n])
		if n > 0 && strings.has_suffix(string(got[:]), suffix) {
			return string(got[:])
		}
		time.sleep(time.Millisecond)
	}
	testing.fail_now(t, fmt.tprintf("the server got %q", string(got[:])), loc)
}

// Reads one short masked frame.
peer_frame :: proc(t: ^testing.T, p: ^Peer, loc := #caller_location) -> (opcode: Opcode, payload: string) {
	bytes := transmute([]byte)peer_receive(t, p, "", loc)
	testing.expect_value(t, bytes[1] & 0x80, 0x80, loc = loc)
	size := int(bytes[1] & 0x7f)
	testing.expect_value(t, len(bytes), 6 + size, loc = loc)
	for &b, i in bytes[6:] {
		b ~= bytes[2 + i % 4]
	}
	return Opcode(bytes[0] & 0x0f), string(bytes[6:])
}

expect_event :: proc(t: ^testing.T, p: ^Peer, want: string, loc := #caller_location) {
	start := time.tick_now()
	for len(p.client.events) == 0 {
		if time.tick_since(start) > TEST_LIMIT {
			testing.fail_now(t, fmt.tprintf("no event came, expected %q", want), loc)
		}
		client_poll(&p.client, read = true)
		time.sleep(time.Millisecond)
	}
	event := p.client.events[0]
	ordered_remove(&p.client.events, 0)
	testing.expect_value(t, event, want, loc = loc)
	delete(event)
}

@(test)
test_client_carries_text_and_binary_both_ways :: proc(t: ^testing.T) {
	p: Peer
	defer peer_destroy(&p)
	// The server may send a frame in the same packet as its answer.
	peer_open(t, &p, "\x81\x02hi")
	expect_event(t, &p, "text a hi")

	client_tell(&p.client, "text a hello  world\n")
	opcode, payload := peer_frame(t, &p)
	testing.expect_value(t, opcode, Opcode.Text)
	testing.expect_value(t, payload, "hello  world\n")

	client_tell(&p.client, "binary a AP+A")
	opcode, payload = peer_frame(t, &p)
	testing.expect_value(t, opcode, Opcode.Binary)
	testing.expect_value(t, payload, "\x00\xff\x80")

	peer_send(&p, "\x82\x03\x00\xff\x80\x81\x00")
	expect_event(t, &p, "binary a AP+A")
	expect_event(t, &p, "text a ")
}

// A ping may come between the frames of one message.
@(test)
test_client_joins_frames_and_answers_a_ping :: proc(t: ^testing.T) {
	p: Peer
	defer peer_destroy(&p)
	peer_open(t, &p)
	peer_send(&p, "\x01\x02ab\x89\x01!\x80\x01c")
	opcode, payload := peer_frame(t, &p)
	testing.expect_value(t, opcode, Opcode.Pong)
	testing.expect_value(t, payload, "!")
	expect_event(t, &p, "text a abc")
}

@(test)
test_client_closes_cleanly_from_either_side :: proc(t: ^testing.T) {
	{
		p: Peer
		defer peer_destroy(&p)
		peer_open(t, &p)
		peer_send(&p, "\x88\x05\x03\xe9bye")
		expect_event(t, &p, "closed a clean 1001 bye")
		opcode, payload := peer_frame(t, &p)
		testing.expect_value(t, opcode, Opcode.Close)
		testing.expect_value(t, payload, "\x03\xe9")
	}
	{
		p: Peer
		defer peer_destroy(&p)
		peer_open(t, &p)
		client_tell(&p.client, "close a 1000 all done")
		opcode, payload := peer_frame(t, &p)
		testing.expect_value(t, opcode, Opcode.Close)
		testing.expect_value(t, payload, "\x03\xe8all done")
		// The server may still send before its own close frame.
		peer_send(&p, "\x81\x01x\x88\x02\x03\xe8")
		expect_event(t, &p, "text a x")
		expect_event(t, &p, "closed a clean 1000 ")
	}
}

@(test)
test_client_reports_an_unclean_end :: proc(t: ^testing.T) {
	cases := []struct {
		sent, event: string,
	} {
		{"\x81\x01\xff", "closed a unclean 1007 a text message is not UTF-8"},
		{"\x80\x00", "closed a unclean 1002 a continuation has no message"},
		{"\x01\x00\x81\x00", "closed a unclean 1002 a message starts inside another"},
		{"\x82\x7f\x00\x00\x00\x00\x00\x10\x00\x01", "closed a unclean 1009 a message is over 1 MiB"},
	}
	for c in cases {
		p: Peer
		defer peer_destroy(&p)
		peer_open(t, &p)
		peer_send(&p, c.sent)
		expect_event(t, &p, c.event)
		opcode, _ := peer_frame(t, &p)
		testing.expect_value(t, opcode, Opcode.Close)
	}
	p: Peer
	defer peer_destroy(&p)
	peer_open(t, &p)
	net.close(p.socket)
	p.socket = 0
	expect_event(t, &p, "closed a unclean 1006 the connection ended with no close frame")
	client_poll(&p.client, read = true)
	testing.expect_value(t, len(p.client.connections), 0)
}

@(test)
test_client_reports_a_failed_connect :: proc(t: ^testing.T) {
	p: Peer
	defer peer_destroy(&p)
	client_tell(&p.client, "connect a : wss://example.com")
	expect_event(t, &p, "failed a unsupported wss needs TLS, which this extension does not have")
	client_tell(&p.client, "connect a : nonsense")
	expect_event(t, &p, "failed a bad-url the URL has no scheme")

	peer_listen(t, &p)
	client_tell(&p.client, fmt.tprintf("connect a : %v", p.url))
	p.socket, _, _ = net.accept_tcp(p.listener)
	peer_send(&p, "HTTP/1.1 404 Not Found\r\n\r\n")
	expect_event(t, &p, `failed a rejected the server answered "HTTP/1.1 404 Not Found"`)
}

@(test)
test_client_reports_a_closed_port :: proc(t: ^testing.T) {
	p: Peer
	peer_listen(t, &p)
	defer free_all(context.temp_allocator)
	defer client_destroy(&p.client)
	net.close(p.listener)
	client_tell(&p.client, fmt.tprintf("connect a : %v", p.url))
	expect_event(t, &p, "failed a unreachable Refused")
}

// With read false the message stays in the socket, which holds the server back.
@(test)
test_client_reads_nothing_while_the_queue_is_full :: proc(t: ^testing.T) {
	p: Peer
	defer peer_destroy(&p)
	peer_open(t, &p)
	peer_send(&p, "\x81\x01x")
	for _ in 0 ..< 20 {
		client_poll(&p.client, read = false)
		time.sleep(time.Millisecond)
	}
	testing.expect_value(t, len(p.client.events), 0)
	expect_event(t, &p, "text a x")
}

@(test)
test_client_ends_a_connection_whose_server_does_not_read :: proc(t: ^testing.T) {
	p: Peer
	defer peer_destroy(&p)
	peer_open(t, &p)
	tell := strings.concatenate({"text a ", strings.repeat("x", MESSAGE_LIMIT, context.temp_allocator)}, context.temp_allocator)
	// The system's socket buffers take a few MiB before the outbox fills.
	for _ in 0 ..< 64 {
		client_tell(&p.client, tell)
	}
	expect_event(t, &p, "closed a unclean 1006 more than 4 MiB wait to be sent")
}

@(test)
test_client_drops_and_refuses_tells :: proc(t: ^testing.T) {
	p: Peer
	defer peer_destroy(&p)
	peer_open(t, &p)
	testing.expect_value(t, client_tell(&p.client, fmt.tprintf("connect a : %v", p.url)), "a connect reuses the key of a live connection")
	testing.expect_value(t, client_tell(&p.client, "binary a !!!!"), "a binary Tell is not base64")
	testing.expect_value(t, client_tell(&p.client, "close a 1005 "), "a close Tell has a code that no endpoint may send")
	testing.expect_value(t, client_tell(&p.client, "jump a"), "a Tell has an unknown verb")
	testing.expect_value(t, client_tell(&p.client, "text"), "a Tell has no connection key")
	testing.expect_value(t, client_tell(&p.client, "text gone hi"), "")
	client_tell(&p.client, "drop a")
	client_poll(&p.client, read = true)
	testing.expect_value(t, len(p.client.connections), 0)
	testing.expect_value(t, len(p.client.events), 0)
}
