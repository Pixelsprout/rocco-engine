package rocco_websocket

import "core:crypto"
import "core:encoding/base64"
import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"
import "core:time"
import "core:unicode/utf8"

// From the connect Tell to the server's answer.
CONNECT_TIMEOUT :: 30 * time.Second
// How long to wait for the peer's close frame, and then for the end of TCP.
CLOSE_TIMEOUT :: 5 * time.Second
// Bytes that wait for the socket. A send past it ends the connection.
SEND_LIMIT :: 4 * 1024 * 1024
READ_SIZE :: 16 * 1024
// A connection takes at most READ_SIZE times this in one poll.
READS_PER_POLL :: 64

State :: enum {
	Dialing,
	Handshaking,
	Open,
	// This side sent its close frame first.
	Closing,
	// The game has its last event. The socket sends what is left, and waits
	// for the peer to end TCP.
	Ending,
	Dead,
}

Connection :: struct {
	key:       string,
	state:     State,
	deadline:  time.Tick,
	dial:      ^Dial,
	socket:    net.TCP_Socket,
	has_socket: bool,
	nonce:     string,
	protocols: string,
	inbox:     [dynamic]byte,
	outbox:    [dynamic]byte,
	// The peer takes no more bytes. A read then tells how the connection ended.
	send_dead: bool,
	// The data message whose last frame has not come yet.
	message:   [dynamic]byte,
	opcode:    Opcode,
	in_message: bool,
}

// Every connection of the run. It never touches the ABI, so tests drive it.
Client :: struct {
	connections: [dynamic]^Connection,
	// The messages for the game, oldest first. main.odin delivers them.
	events:      [dynamic]string,
}

client_destroy :: proc(c: ^Client) {
	for conn in c.connections {
		if conn.state == .Open {
			connection_send_close(conn, CLOSE_GOING_AWAY, "")
			connection_flush(conn)
		}
		connection_free(conn)
	}
	delete(c.connections)
	for event in c.events {
		delete(event)
	}
	delete(c.events)
	c^ = {}
}

// Runs one Tell. problem is for the log: only a message that
// packages/websocket cannot make has one.
//
//	connect <key> <protocols with commas, or :> <url>
//	text <key> <text>
//	binary <key> <base64>
//	close <key> <code> <reason>
//	drop <key>
client_tell :: proc(c: ^Client, msg: string) -> (problem: string) {
	rest := msg
	verb := word(&rest)
	key := word(&rest)
	if key == "" {
		return "a Tell has no connection key"
	}
	conn := client_find(c, key)
	switch verb {
	case "connect":
		if conn != nil {
			return "a connect reuses the key of a live connection"
		}
		protocols := word(&rest)
		client_connect(c, key, "" if protocols == ":" else protocols, rest)
	case "text":
		client_send(c, conn, .Text, transmute([]byte)rest)
	case "binary":
		bytes, err := base64.decode(rest, allocator = context.temp_allocator)
		if err != nil {
			return "a binary Tell is not base64"
		}
		client_send(c, conn, .Binary, bytes)
	case "close":
		code, ok := strconv.parse_uint(word(&rest), 10)
		if !ok || code > 65535 || !close_code_sendable(u16(code)) {
			return "a close Tell has a code that no endpoint may send"
		}
		client_close(c, conn, u16(code), rest)
	case "drop":
		if conn != nil {
			conn.state = .Dead
		}
	case:
		return "a Tell has an unknown verb"
	}
	return ""
}

// Moves every connection on. With read false, no socket is read, so a full
// port queue holds the server back.
client_poll :: proc(c: ^Client, read: bool) {
	for conn in c.connections {
		connection_poll(c, conn, read)
	}
	for i := 0; i < len(c.connections); {
		if c.connections[i].state == .Dead {
			connection_free(c.connections[i])
			ordered_remove(&c.connections, i)
		} else {
			i += 1
		}
	}
}

// Takes the text up to the next space, and drops the space.
@(private = "file")
word :: proc(rest: ^string) -> string {
	text := rest^
	if i := strings.index_byte(text, ' '); i >= 0 {
		rest^ = text[i + 1:]
		return text[:i]
	}
	rest^ = ""
	return text
}

// A connection with no more events is not found, so a late Tell does nothing.
@(private = "file")
client_find :: proc(c: ^Client, key: string) -> ^Connection {
	for conn in c.connections {
		if conn.key == key && conn.state < .Ending {
			return conn
		}
	}
	return nil
}

@(private = "file")
client_connect :: proc(c: ^Client, key, protocols, address: string) {
	url, failure, problem := url_parse(address)
	if problem == "" && !protocols_valid(protocols) {
		failure, problem = .Bad_Url, "a protocol name is not an HTTP token"
	}
	if problem != "" {
		client_event(c, "failed", key, fmt.tprintf("%v %v", FAILURE_WORDS[failure], problem))
		return
	}
	conn := new(Connection)
	conn.key = strings.clone(key)
	conn.protocols = strings.clone(protocols)
	conn.deadline = time.tick_add(time.tick_now(), CONNECT_TIMEOUT)
	nonce: [16]byte
	crypto.rand_bytes(nonce[:])
	conn.nonce = base64.encode(nonce[:])
	handshake_request(&conn.outbox, url, protocols, conn.nonce)
	append(&c.connections, conn)
	conn.dial = dial_start(url.host, url.port)
	if conn.dial == nil {
		connection_failed(c, conn, .Unreachable, "the system started no thread")
	}
}

@(private = "file")
client_send :: proc(c: ^Client, conn: ^Connection, opcode: Opcode, payload: []byte) {
	if conn == nil || conn.state != .Open {
		return
	}
	if len(conn.outbox) + len(payload) > SEND_LIMIT {
		connection_closed(c, conn, false, CLOSE_ABNORMAL, "more than 4 MiB wait to be sent")
		conn.state = .Dead
		return
	}
	frame_write(&conn.outbox, opcode, payload, mask_make())
	connection_flush(conn)
}

@(private = "file")
client_close :: proc(c: ^Client, conn: ^Connection, code: u16, reason: string) {
	if conn == nil {
		return
	}
	#partial switch conn.state {
	case .Dialing, .Handshaking:
		connection_closed(c, conn, false, CLOSE_ABNORMAL, "closed before it opened")
		conn.state = .Dead
	case .Open:
		connection_send_close(conn, code, reason)
		connection_flush(conn)
		conn.state = .Closing
		conn.deadline = time.tick_add(time.tick_now(), CLOSE_TIMEOUT)
	}
}

// Each event is one line of words, and its last part may hold anything:
//
//	open <key> <protocol, or empty>
//	failed <key> <failure word> <detail>
//	text <key> <text>
//	binary <key> <base64>
//	closed <key> <clean or unclean> <code> <reason>
@(private = "file")
client_event :: proc(c: ^Client, verb, key, rest: string) {
	append(&c.events, strings.concatenate({verb, " ", key, " ", rest}))
}

@(private = "file")
connection_poll :: proc(c: ^Client, conn: ^Connection, read: bool) {
	if conn.state == .Dialing {
		if socket, err, done := dial_poll(conn.dial); done {
			conn.dial = nil
			if err != nil {
				connection_failed(c, conn, .Unreachable, fmt.tprintf("%v", err))
				return
			}
			conn.socket, conn.has_socket = socket, true
			conn.state = .Handshaking
		}
	}
	if conn.has_socket && conn.state != .Dead {
		connection_flush(conn)
		if read {
			connection_read(c, conn)
		}
		// Pongs and the close answer that the read made.
		connection_flush(conn)
	}
	if conn.state == .Open || conn.state == .Dead || time.tick_diff(time.tick_now(), conn.deadline) > 0 {
		return
	}
	#partial switch conn.state {
	case .Dialing, .Handshaking:
		connection_failed(c, conn, .Timeout, "the server did not answer in 30 seconds")
	case .Closing:
		connection_closed(c, conn, false, CLOSE_ABNORMAL, "the server did not answer the close")
		conn.state = .Dead
	case .Ending:
		conn.state = .Dead
	}
}

@(private = "file")
connection_read :: proc(c: ^Client, conn: ^Connection) {
	buffer: [READ_SIZE]byte
	for _ in 0 ..< READS_PER_POLL {
		n, err := net.recv_tcp(conn.socket, buffer[:])
		if err == .Would_Block || err == .Timeout {
			return
		}
		if err == .Interrupted {
			continue
		}
		if n == 0 || err != nil {
			connection_ended(c, conn)
			return
		}
		if conn.state == .Ending {
			continue
		}
		append(&conn.inbox, ..buffer[:n])
		connection_take(c, conn)
		if conn.state == .Dead {
			return
		}
	}
}

// TCP ended.
@(private = "file")
connection_ended :: proc(c: ^Client, conn: ^Connection) {
	#partial switch conn.state {
	case .Handshaking:
		connection_failed(c, conn, .Rejected, "the server ended the connection during the handshake")
	case .Open, .Closing:
		connection_closed(c, conn, false, CLOSE_ABNORMAL, "the connection ended with no close frame")
	}
	conn.state = .Dead
}

// Takes each complete part off the front of the inbox.
@(private = "file")
connection_take :: proc(c: ^Client, conn: ^Connection) {
	used := 0
	defer remove_range(&conn.inbox, 0, used)
	if conn.state == .Handshaking {
		text := string(conn.inbox[:])
		end := strings.index(text, "\r\n\r\n")
		if end < 0 {
			if len(text) > HANDSHAKE_LIMIT {
				connection_failed(c, conn, .Rejected, "the server's answer is too long")
			}
			return
		}
		protocol, problem := handshake_check(text[:end], conn.nonce, conn.protocols)
		if problem != "" {
			connection_failed(c, conn, .Rejected, problem)
			return
		}
		used = end + 4
		conn.state = .Open
		client_event(c, "open", conn.key, protocol)
	}
	for conn.state == .Open || conn.state == .Closing {
		frame, size, bad := frame_read(conn.inbox[used:])
		if violation, is_bad := bad.?; is_bad {
			connection_violated(c, conn, violation)
			return
		}
		if size == 0 {
			return
		}
		used += size
		connection_frame(c, conn, frame)
	}
}

@(private = "file")
connection_frame :: proc(c: ^Client, conn: ^Connection, frame: Frame) {
	switch frame.opcode {
	case .Ping:
		// After this side's close frame, it may send nothing more. A server
		// that pings and does not read must not grow the outbox.
		if conn.state == .Open && len(conn.outbox) < SEND_LIMIT {
			frame_write(&conn.outbox, .Pong, frame.payload, mask_make())
		}
	case .Pong:
	case .Close:
		code, reason, bad := close_read(frame.payload)
		if violation, is_bad := bad.?; is_bad {
			connection_violated(c, conn, violation)
			return
		}
		if conn.state == .Open {
			if code == CLOSE_NO_CODE {
				frame_write(&conn.outbox, .Close, nil, mask_make())
			} else {
				connection_send_close(conn, code, "")
			}
		}
		connection_closed(c, conn, true, code, reason)
	case .Text, .Binary:
		if conn.in_message {
			connection_violated(c, conn, {CLOSE_PROTOCOL_ERROR, "a message starts inside another"})
			return
		}
		conn.in_message, conn.opcode = true, frame.opcode
		connection_data(c, conn, frame)
	case .Continuation:
		if !conn.in_message {
			connection_violated(c, conn, {CLOSE_PROTOCOL_ERROR, "a continuation has no message"})
			return
		}
		connection_data(c, conn, frame)
	}
}

@(private = "file")
connection_data :: proc(c: ^Client, conn: ^Connection, frame: Frame) {
	if len(conn.message) + len(frame.payload) > MESSAGE_LIMIT {
		connection_violated(c, conn, {CLOSE_TOO_BIG, "a message is over 1 MiB"})
		return
	}
	append(&conn.message, ..frame.payload)
	if !frame.fin {
		return
	}
	if conn.opcode == .Text {
		text := string(conn.message[:])
		if !utf8.valid_string(text) {
			connection_violated(c, conn, {CLOSE_BAD_TEXT, "a text message is not UTF-8"})
			return
		}
		client_event(c, "text", conn.key, text)
	} else {
		client_event(c, "binary", conn.key, base64.encode(conn.message[:], allocator = context.temp_allocator))
	}
	clear(&conn.message)
	conn.in_message = false
}

// The server broke the protocol, so this side ends the connection.
@(private = "file")
connection_violated :: proc(c: ^Client, conn: ^Connection, violation: Violation) {
	if conn.state == .Open {
		connection_send_close(conn, violation.code, violation.reason)
	}
	connection_closed(c, conn, false, violation.code, violation.reason)
}

@(private = "file")
connection_failed :: proc(c: ^Client, conn: ^Connection, failure: Failure, detail: string) {
	client_event(c, "failed", conn.key, fmt.tprintf("%v %v", FAILURE_WORDS[failure], detail))
	conn.state = .Dead
}

// The last event of a connection that opened, or that the game closed.
@(private = "file")
connection_closed :: proc(c: ^Client, conn: ^Connection, clean: bool, code: u16, reason: string) {
	client_event(c, "closed", conn.key, fmt.tprintf("%v %v %v", "clean" if clean else "unclean", code, reason))
	conn.state = .Ending
	conn.deadline = time.tick_add(time.tick_now(), CLOSE_TIMEOUT)
}

@(private = "file")
connection_send_close :: proc(conn: ^Connection, code: u16, reason: string) {
	buffer: [CONTROL_LIMIT]byte
	frame_write(&conn.outbox, .Close, close_payload(&buffer, code, reason), mask_make())
}

// Sends what the socket takes now.
@(private = "file")
connection_flush :: proc(conn: ^Connection) {
	if !conn.has_socket || len(conn.outbox) == 0 {
		return
	}
	if conn.send_dead {
		clear(&conn.outbox)
		return
	}
	sent, err := net.send_tcp(conn.socket, conn.outbox[:])
	remove_range(&conn.outbox, 0, sent)
	conn.send_dead = err != nil && err != .Would_Block && err != .Timeout && err != .Interrupted
}

@(private = "file")
connection_free :: proc(conn: ^Connection) {
	if conn.dial != nil {
		dial_abandon(conn.dial)
	}
	if conn.has_socket {
		net.close(conn.socket)
	}
	delete(conn.key)
	delete(conn.nonce)
	delete(conn.protocols)
	delete(conn.inbox)
	delete(conn.outbox)
	delete(conn.message)
	free(conn)
}

@(private = "file")
mask_make :: proc() -> (mask: [4]byte) {
	crypto.rand_bytes(mask[:])
	return
}
