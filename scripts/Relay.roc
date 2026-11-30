import pf.Duration
import pf.OsStr
import pf.Path
import pf.Tcp
import lib.JsonValue
import ws.Base64
import ws.Frame
import ws.Handshake

## Joins one web page's WebSocket and the Drivers' JSON Lines on one port.
##
## The first bytes name the side: "GET " is the page, anything else is a
## Driver. Each Driver line goes to the page as one text message, and each
## page message goes back as one reply line. A new page replaces the old one.
## A request waits until a page connects. Drivers that connect while another
## is served wait their turn. The Relay ends after it forwards the reply to
## quit. See docs/adr/0037-the-web-bridge-connects-out-to-a-relay.md.
Relay := [].{

	## Serves on 127.0.0.1:port until the quit reply.
	run! : U16 => Try({}, [ListenFailed(Str), AcceptFailed(Str)])
	run! = |port| {
		listener = Tcp.listen!("127.0.0.1", port, Duration.seconds(5)) ? |problem| ListenFailed(Str.inspect(problem))
		var $state = start
		var $sockets = Dict.empty()
		var $next_id = 0
		while $state.progress == Serving {
			var $events = []
			# basic-cli has no wait on several sockets, so the Relay polls each
			# one. A zero timeout never returns bytes that are waiting, so each
			# poll waits up to 1 ms.
			match listener.accept!({ accept_timeout: After(poll_wait), io_timeout: Duration.seconds(30) }) {
				Ok(socket) => {
					$sockets = $sockets.insert($next_id, socket)
					$events = $events.append(Accepted($next_id))
					$next_id = $next_id + 1
				}
				Err(TcpErr(TimedOut)) => {}
				Err(problem) => {
					return Err(AcceptFailed(Str.inspect(problem)))
				}
			}
			for id in reading($state) {
				match $sockets.get(id) {
					Ok(socket) =>
						match socket.with_timeout(poll_wait).read_up_to!(65536) {
							Ok(bytes) => {
								$events = $events.append(Received({ id, bytes }))
							}
							Err(TcpErr(TimedOut)) => {}
							Err(_) => {
								$events = $events.append(Closed(id))
							}
						}

					Err(KeyNotFound) => {}
				}
			}
			while $state.progress == Serving and !$events.is_empty() {
				event = $events.first() ?? crash "Relay.run!: the event list is not empty"
				$events = $events.drop_first(1)
				out = update($state, event)
				$state = out.state
				var $actions = out.actions
				while !$actions.is_empty() {
					action = $actions.first() ?? crash "Relay.run!: the action list is not empty"
					$actions = $actions.drop_first(1)
					match action {
						Send({ id, bytes }) =>
							match $sockets.get(id) {
								Ok(socket) =>
									match socket.write_bytes!(bytes) {
										Ok({}) => {}
										Err(_) => {
											$events = $events.append(Closed(id))
										}
									}

								Err(KeyNotFound) => {}
							}

						Close(id) => {
							$sockets = $sockets.remove(id)
						}
						SavePng(save) => {
							written = Path.write_bytes!(Path.from_os_str(OsStr.from_str(save.path)), save.png)
							$actions = List.join([after_save(save, written.map_err(Str.inspect)), $actions])
						}
					}
				}
			}
		}
		Ok({})
	}
}

poll_wait : Duration
poll_wait = Duration.millis(1)

# Tells a replaced page to stop dialling, so two tabs do not take the Relay
# from each other. engine/bridge_transport_web.odin reads it.
replaced_code : U64
replaced_code = 4000

page_dropped : Str
page_dropped = "the page closed before it replied"

# A page on any other host could reach the Relay from the player's browser.
origin_hosts : List(Str)
origin_hosts = ["localhost", "127.0.0.1"]

Side : [Unknown, Page, Driver]

# message holds a page's message so far, while its frames are split.
Conn : { side : Side, buffer : List(U8), message : List(U8) }

Recipient : [Sender(U64), SenderGone]

State : {
	conns : Dict(U64, Conn),
	page : [NoPage, Page(U64)],
	driver : [NoDriver, Driver(U64)],
	waiting : List(U64),
	owed : [NothingOwed, Owed({ request : JsonValue, to : Recipient })],
	progress : [Serving, Finished],
}

Event : [Accepted(U64), Received({ id : U64, bytes : List(U8) }), Closed(U64)]

# The host has no file system, so a screenshot reply carries the PNG. SavePng
# writes it to the request's path, and after_save gives the Driver the native
# reply.
Save : { path : Str, png : List(U8), reply : JsonValue, to : Recipient }

Action : [Send({ id : U64, bytes : List(U8) }), Close(U64), SavePng(Save)]

Out : { state : State, actions : List(Action) }

start : State
start = { conns: Dict.empty(), page: NoPage, driver: NoDriver, waiting: [], owed: NothingOwed, progress: Serving }

# The sockets to read: new ones, the page and the Driver being served. A
# waiting Driver's lines stay in its socket until its turn.
reading : State -> List(U64)
reading = |state|
	state.conns.keys().keep_if(
		|id| match state.conns.get(id) {
			Ok({ side: Driver, .. }) => state.driver == Driver(id)
			Ok(_) => Bool.True
			Err(KeyNotFound) => Bool.False
		},
	)

update : State, Event -> Out
update = |state, event| match event {
	Accepted(id) => { state: { ..state, conns: state.conns.insert(id, { side: Unknown, buffer: [], message: [] }) }, actions: [] }
	Closed(id) => drop(state, id)
	Received({ id, bytes }) =>
		match state.conns.get(id) {
			Ok(conn) => {
				fed = { ..state, conns: state.conns.insert(id, { ..conn, buffer: conn.buffer.concat(bytes) }) }
				match conn.side {
					Unknown => classify(fed, id)
					Page => read_page(fed, id)
					Driver => if (fed.driver == Driver(id)) forward(fed) else { state: fed, actions: [] }
				}
			}

			Err(KeyNotFound) => { state, actions: [] }
		}
}

then : Out, (State -> Out) -> Out
then = |out, next| {
	after = next(out.state)
	{ state: after.state, actions: out.actions.concat(after.actions) }
}

send : U64, List(U8) -> Action
send = |id, bytes| Send({ id, bytes })

drop : State, U64 -> Out
drop = |state, id| {
	gone = { ..state, conns: state.conns.remove(id) }
	closed = { state: gone, actions: [Close(id)] }
	if state.page == Page(id) {
		match state.owed {
			Owed({ to: Sender(driver), .. }) => {
				state: { ..gone, page: NoPage, owed: NothingOwed },
				actions: [Close(id), send(driver, error_line(page_dropped))],
			}

			_ => { state: { ..gone, page: NoPage, owed: NothingOwed }, actions: [Close(id)] }
		}
	} else if state.driver == Driver(id) {
		# The page still owes the reply, and it goes nowhere.
		owed = match state.owed {
			Owed({ request, .. }) => Owed({ request, to: SenderGone })
			NothingOwed => NothingOwed
		}
		then({ state: { ..gone, driver: NoDriver, owed }, actions: [Close(id)] }, next_driver)
	} else {
		{ ..closed, state: { ..gone, waiting: state.waiting.drop_if(|waiting| waiting == id) } }
	}
}

classify : State, U64 -> Out
classify = |state, id| {
	conn = state.conns.get(id) ?? crash "Relay.classify: the connection is open"
	get = "GET ".to_utf8()
	if conn.buffer.starts_with(get) {
		match find_bytes(conn.buffer, "\r\n\r\n".to_utf8()) {
			Ok(end) => open_page(state, { id, head: Str.from_utf8_lossy(conn.buffer.take_first(end)), rest: conn.buffer.drop_first(end + 4) })
			Err(NotFound) => { state, actions: [] }
		}
	} else if conn.buffer.len() < 4 and !conn.buffer.contains('\n') and get.starts_with(conn.buffer) {
		{ state, actions: [] }
	} else {
		conns = state.conns.insert(id, { ..conn, side: Driver })
		if state.driver == NoDriver {
			forward({ ..state, conns, driver: Driver(id) })
		} else {
			{ state: { ..state, conns, waiting: state.waiting.append(id) }, actions: [] }
		}
	}
}

open_page : State, { id : U64, head : Str, rest : List(U8) } -> Out
open_page = |state, { id, head, rest }| {
	key = header(head, "sec-websocket-key")
	if !is_origin_allowed(head) or key.is_empty() {
		forbidden = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_utf8()
		return then({ state, actions: [send(id, forbidden)] }, |after| drop(after, id))
	}
	accepted = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${Handshake.accept_key(key)}\r\n\r\n".to_utf8()
	replaced =
		match state.page {
			Page(old) => {
				close : Frame
				close = { fin: Bool.True, opcode: Close, payload: List.join([[(replaced_code // 256).to_u8_wrap(), (replaced_code % 256).to_u8_wrap()], "replaced".to_utf8()]) }
				then({ state, actions: [send(id, accepted), send(old, encode(close))] }, |after| drop(after, old))
			}

			NoPage => { state, actions: [send(id, accepted)] }
		}
	opened = then(replaced, |after| read_page({ ..after, page: Page(id), conns: after.conns.insert(id, { side: Page, buffer: rest, message: [] }) }, id))
	then(opened, forward)
}

# Reads each whole frame of the page's buffer, while that page stays.
read_page : State, U64 -> Out
read_page = |state, id| {
	var $out = { state, actions: [] }
	while $out.state.page == Page(id) {
		conn = $out.state.conns.get(id) ?? crash "Relay.read_page: the page's connection is open"
		match Frame.decode(conn.buffer, ExpectMasked) {
			Err(Incomplete(_)) => {
				return $out
			}
			Err(Invalid(_)) => {
				$out = then($out, |now| drop(now, id))
			}
			Ok({ frame, rest }) => {
				kept = { ..$out.state, conns: $out.state.conns.insert(id, { ..conn, buffer: rest }) }
				$out = { ..$out, state: kept }
				match frame.opcode {
					Ping => {
						$out = { ..$out, actions: $out.actions.append(send(id, encode(Frame.pong(frame.payload)))) }
					}
					Close => {
						$out = then($out, |now| drop(now, id))
					}
					Pong => {}
					Text | Binary | Continuation => {
						message = conn.message.concat(frame.payload)
						if frame.fin {
							cleared = { ..kept, conns: kept.conns.insert(id, { ..conn, buffer: rest, message: [] }) }
							$out = then({ ..$out, state: cleared }, |now| page_reply(now, message))
						} else {
							$out = { ..$out, state: { ..kept, conns: kept.conns.insert(id, { ..conn, buffer: rest, message }) } }
						}
					}
				}
			}
		}
	}
	$out
}

page_reply : State, List(U8) -> Out
page_reply = |state, message| match state.owed {
	NothingOwed => { state, actions: [] }
	Owed({ request, to }) => {
		cleared = { ..state, owed: NothingOwed }
		parsed = Str.from_utf8(message).map_ok(JsonValue.parse) ?? Err(BadJson(0))
		png = parsed.map_ok(|reply| reply.get("png").map_ok(|text| text.text() ?? "")) ?? Err(KeyMissing("png"))
		# A Driver that left before the reply gets nothing, but its quit still
		# ends the run.
		reply_actions = match (parsed, png) {
			(Ok(reply), Ok(encoded)) => save_png({ request, reply, encoded, to })
			_ =>
				match to {
					Sender(driver) => [send(driver, message.append('\n'))]
					SenderGone => []
				}
		}
		is_quit = request.get("op").map_ok(|op| op.text() == Ok("quit")) == Ok(Bool.True)
		is_ok = parsed.map_ok(|reply| reply.get("ok").map_ok(|ok| ok.flag() == Ok(Bool.True)) == Ok(Bool.True)) == Ok(Bool.True)
		if is_quit and is_ok {
			{ state: { ..cleared, progress: Finished }, actions: reply_actions }
		} else {
			then({ state: cleared, actions: reply_actions }, forward)
		}
	}
}

save_png : { request : JsonValue, reply : JsonValue, encoded : Str, to : Recipient } -> List(Action)
save_png = |{ request, reply, encoded, to }| {
	native = match reply {
		Object(members) => JsonValue.Object(members.drop_if(|member| member.key == "png"))
		other => other
	}
	refuse = |why| match to {
		Sender(driver) => [send(driver, error_line(why))]
		SenderGone => []
	}
	match (request.get("path").map_ok(|path| path.text()), Base64.decode(encoded)) {
		(Ok(Ok(path)), Ok(png)) => [SavePng({ path, png, reply: native, to })]
		(Ok(Ok(path)), Err(_)) => refuse("the Relay cannot decode the PNG for '${path}'")
		_ => refuse("the Relay cannot write the PNG: the request has no path")
	}
}

after_save : Save, Try({}, Str) -> List(Action)
after_save = |save, written| match save.to {
	SenderGone => []
	Sender(driver) =>
		match written {
			Ok({}) => [send(driver, "${save.reply.to_compact_str()}\n".to_utf8())]
			Err(why) => [send(driver, error_line("the Relay cannot write '${save.path}': ${why}"))]
		}
}

error_line : Str -> List(U8)
error_line = |why| "${JsonValue.Object([{ key: "ok", value: JsonValue.Bool(Bool.False) }, { key: "error", value: JsonValue.String(why) }]).to_compact_str()}\n".to_utf8()

# Sends the Driver's next line when the page owes nothing.
forward : State -> Out
forward = |state| {
	var $state = state
	var $actions = []
	while $state.owed == NothingOwed {
		(driver, page) = match ($state.driver, $state.page) {
			(Driver(d), Page(p)) => (d, p)
			_ => return { state: $state, actions: $actions }
		}
		conn = $state.conns.get(driver) ?? crash "Relay.forward: the Driver's connection is open"
		match conn.buffer.split_first('\n') {
			Err(NotFound) => {
				return { state: $state, actions: $actions }
			}
			Ok({ before, after }) => {
				line = if (before.last() == Ok('\r')) before.drop_last(1) else before
				$state = { ..$state, conns: $state.conns.insert(driver, { ..conn, buffer: after }) }
				if !Str.from_utf8_lossy(line).trim().is_empty() {
					request = match Str.from_utf8(line).map_ok(JsonValue.parse) {
						Ok(Ok(Object(members))) => JsonValue.Object(members)
						_ => JsonValue.Object([])
					}
					text : Frame
					text = { fin: Bool.True, opcode: Text, payload: line }
					$state = { ..$state, owed: Owed({ request, to: Sender(driver) }) }
					$actions = $actions.append(send(page, encode(text)))
				}
			}
		}
	}
	{ state: $state, actions: $actions }
}

next_driver : State -> Out
next_driver = |state| match (state.driver, state.waiting) {
	(NoDriver, [first, .. as rest]) => forward({ ..state, driver: Driver(first), waiting: rest })
	_ => { state, actions: [] }
}

# The Relay's frames carry no mask, and none is a control frame over 125 bytes.
encode : Frame -> List(U8)
encode = |frame| Frame.encode(frame, Unmasked) ?? crash "Relay.encode: the Relay sends only frames that encode"

# A browser always sends Origin. A page from another host is refused.
is_origin_allowed : Str -> Bool
is_origin_allowed = |head| {
	origin = header(head, "origin")
	host_part = match origin.split_first("://") {
		Ok({ after, .. }) => after
		Err(NotFound) => origin
	}
	authority = match host_part.split_first("/") {
		Ok({ before, .. }) => before
		Err(NotFound) => host_part
	}
	host = match authority.split_last(":") {
		Ok({ before, .. }) => before
		Err(NotFound) => authority
	}
	origin.is_empty() or origin_hosts.contains(host.with_ascii_lowercased())
}

header : Str, Str -> Str
header = |head, wanted| {
	lines = head.split_on("\r\n").drop_first(1)
	match lines.find_first(|line| line.split_first(":").map_ok(|{ before, .. }| before.trim().with_ascii_lowercased() == wanted) == Ok(Bool.True)) {
		Ok(line) => line.split_first(":").map_ok(|{ after, .. }| after.trim()) ?? ""
		Err(NotFound) => ""
	}
}

find_bytes : List(U8), List(U8) -> Try(U64, [NotFound])
find_bytes = |bytes, pattern| {
	var $index = 0
	while $index + pattern.len() <= bytes.len() {
		if bytes.sublist({ start: $index, len: pattern.len() }) == pattern {
			return Ok($index)
		}
		$index = $index + 1
	}
	Err(NotFound)
}

# Each event in order, from a new Relay, with every action it takes.
replay : List(Event) -> Out
replay = |events| events.fold({ state: start, actions: [] }, |out, event| then(out, |state| update(state, event)))

# The upgrade request a browser sends. The key is the example of RFC 6455.
upgrade : Str -> List(U8)
upgrade = |origin| "GET / HTTP/1.1\r\nHost: 127.0.0.1:7878\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\nOrigin: ${origin}\r\n\r\n".to_utf8()

page_hello : U64 -> List(Event)
page_hello = |id| [Accepted(id), Received({ id, bytes: upgrade("http://127.0.0.1:8000") })]

# A page masks each frame it sends.
from_page : U64, Frame -> Event
from_page = |id, frame| Received({ id, bytes: Frame.encode(frame, Masked([1, 2, 3, 4])) ?? [] })

page_text : U64, Str -> Event
page_text = |id, text| from_page(id, Frame.text(text))

from_driver : U64, Str -> Event
from_driver = |id, text| Received({ id, bytes: text.to_utf8() })

# An action as one line of text. A whole unmasked frame shows its opcode and
# payload.
describe : Action -> Str
describe = |action| match action {
	Send({ id, bytes }) =>
		match Frame.decode(bytes, ExpectUnmasked) {
			Ok({ frame, rest: [] }) => "frame ${id.to_str()} ${Str.inspect(frame.opcode)} ${quoted(frame.payload)}"
			_ => "send ${id.to_str()} ${quoted(bytes)}"
		}

	Close(id) => "close ${id.to_str()}"
	SavePng(save) => "save ${save.path} ${save.png.len().to_str()} bytes for ${Str.inspect(save.to)}: ${save.reply.to_compact_str()}"
}

quoted : List(U8) -> Str
quoted = |bytes| JsonValue.String(Str.from_utf8_lossy(bytes)).to_compact_str()

described : List(Event) -> List(Str)
described = |events| replay(events).actions.map(describe)

accepted_reply : Str
accepted_reply = "send 0 \"HTTP/1.1 101 Switching Protocols\\r\\nUpgrade: websocket\\r\\nConnection: Upgrade\\r\\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\\r\\n\\r\\n\""

## The Relay answers the handshake with the accept key of RFC 6455.
expect described(page_hello(0)) == [accepted_reply]

## A page from another origin gets 403 and its socket closes.
expect described([Accepted(0), Received({ id: 0, bytes: upgrade("https://example.itch.io") })]) == ["send 0 \"HTTP/1.1 403 Forbidden\\r\\nContent-Length: 0\\r\\nConnection: close\\r\\n\\r\\n\"", "close 0"]

## The handshake can arrive in pieces.
expect {
	whole = upgrade("http://localhost:8000")
	events = [Accepted(0), Received({ id: 0, bytes: whole.take_first(2) }), Received({ id: 0, bytes: whole.drop_first(2) })]
	described(events) == [accepted_reply]
}

## Each Driver line is one message, and each message one reply line.
expect {
	events = List.join([
		page_hello(0),
		[Accepted(1), from_driver(1, "{\"op\":\"hello\"}\n{\"op\":\"scene\"}\n")],
		[page_text(0, "{\"ok\":true,\"echo\":\"hello\"}"), page_text(0, "{\"ok\":true,\"echo\":\"scene\"}")],
	])
	expected = [
		accepted_reply,
		"frame 0 Text \"{\\\"op\\\":\\\"hello\\\"}\"",
		"send 1 \"{\\\"ok\\\":true,\\\"echo\\\":\\\"hello\\\"}\\n\"",
		"frame 0 Text \"{\\\"op\\\":\\\"scene\\\"}\"",
		"send 1 \"{\\\"ok\\\":true,\\\"echo\\\":\\\"scene\\\"}\\n\"",
	]
	described(events) == expected
}

## A message split over frames is one reply.
expect {
	events = List.join([
		page_hello(0),
		[Accepted(1), from_driver(1, "{\"op\":\"step\",\"n\":3}\n")],
		[from_page(0, { fin: Bool.False, opcode: Text, payload: "{\"ok\":true,".to_utf8() }), from_page(0, { fin: Bool.True, opcode: Continuation, payload: "\"steps\":3}".to_utf8() })],
	])
	described(events).last() == Ok("send 1 \"{\\\"ok\\\":true,\\\"steps\\\":3}\\n\"")
}

## A ping gets a pong with the same payload.
expect described(List.join([page_hello(0), [from_page(0, Frame.ping("beat".to_utf8()))]])) == [accepted_reply, "frame 0 Pong \"beat\""]

## A request waits until a page connects.
expect {
	waiting = described([Accepted(1), from_driver(1, "{\"op\":\"hello\"}\n")])
	served = described(List.join([[Accepted(1), from_driver(1, "{\"op\":\"hello\"}\n")], page_hello(0)]))
	waiting == [] and served == [accepted_reply, "frame 0 Text \"{\\\"op\\\":\\\"hello\\\"}\""]
}

## A new page replaces the old one, which gets close code 4000 and goes.
expect {
	events = List.join([page_hello(0), page_hello(2), [Accepted(1), from_driver(1, "{\"op\":\"hello\"}\n")]])
	actions = described(events)
	expected = [
		"send 2 \"HTTP/1.1 101 Switching Protocols\\r\\nUpgrade: websocket\\r\\nConnection: Upgrade\\r\\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\\r\\n\\r\\n\"",
		"close 0",
		"frame 2 Text \"{\\\"op\\\":\\\"hello\\\"}\"",
	]
	close_frame = Frame.decode(
		match replay(events).actions.get(2) {
			Ok(Send({ bytes, .. })) => bytes
			_ => []
		},
		ExpectUnmasked,
	)
	code = close_frame.map_ok(|{ frame, .. }| frame.payload.take_first(2)) ?? []
	actions.first() == Ok(accepted_reply) and [actions.get(1), actions.get(3), actions.get(4)] == expected.map(|line| Ok(line)) and code == [0x0f, 0xa0]
}

## A page that drops during a request gives the Driver an error reply.
expect {
	events = List.join([page_hello(0), [Accepted(1), from_driver(1, "{\"op\":\"step\",\"n\":5}\n"), Closed(0)]])
	described(events).drop_first(2) == ["close 0", "send 1 \"{\\\"ok\\\":false,\\\"error\\\":\\\"the page closed before it replied\\\"}\\n\""]
}

## A reply owed to a Driver that left goes nowhere, and the next Driver's
## request goes after it.
expect {
	events = List.join([
		page_hello(0),
		[Accepted(1), from_driver(1, "{\"op\":\"step\",\"n\":9}\n"), Closed(1)],
		[Accepted(2), from_driver(2, "{\"op\":\"scene\"}\n")],
		[page_text(0, "{\"ok\":true,\"steps\":9}"), page_text(0, "{\"ok\":true,\"scene\":{}}")],
	])
	expected = [
		accepted_reply,
		"frame 0 Text \"{\\\"op\\\":\\\"step\\\",\\\"n\\\":9}\"",
		"close 1",
		"frame 0 Text \"{\\\"op\\\":\\\"scene\\\"}\"",
		"send 2 \"{\\\"ok\\\":true,\\\"scene\\\":{}}\\n\"",
	]
	described(events) == expected
}

## A Driver that connects while another is served waits its turn.
expect {
	events = List.join([
		page_hello(0),
		[Accepted(1), from_driver(1, "{\"op\":\"hello\"}\n"), Accepted(2), from_driver(2, "{\"op\":\"quit\"}\n")],
		[page_text(0, "{\"ok\":true}"), Closed(1)],
	])
	out = replay(events)
	reading(out.state).len() == 2 and out.actions.map(describe).last() == Ok("frame 0 Text \"{\\\"op\\\":\\\"quit\\\"}\"")
}

## A screenshot reply with PNG bytes becomes a file and the native reply.
expect {
	png = [0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 'f', 'a', 'k', 'e']
	reply = "{\"ok\":true,\"path\":\"/tmp/out.png\",\"physical\":[4,2],\"logical\":[4,2],\"png\":\"${Base64.encode(png)}\"}"
	events = List.join([page_hello(0), [Accepted(1), from_driver(1, "{\"op\":\"screenshot\",\"path\":\"/tmp/out.png\"}\n"), page_text(0, reply)]])
	save = match replay(events).actions.last() {
		Ok(SavePng(found)) => found
		_ => { path: "", png: [], reply: JsonValue.Null, to: SenderGone }
	}
	saved = after_save(save, Ok({})).map(describe)
	refused = after_save(save, Err("denied")).map(describe)
	native = "{\\\"ok\\\":true,\\\"path\\\":\\\"/tmp/out.png\\\",\\\"physical\\\":[4,2],\\\"logical\\\":[4,2]}"
	save.png == png and saved == ["send 1 \"${native}\\n\""] and refused == ["send 1 \"{\\\"ok\\\":false,\\\"error\\\":\\\"the Relay cannot write '/tmp/out.png': denied\\\"}\\n\""]
}

## The Relay finishes after it forwards the reply to quit.
expect {
	events = List.join([page_hello(0), [Accepted(1), from_driver(1, "{\"op\":\"quit\"}\n"), page_text(0, "{\"ok\":true}")]])
	out = replay(events)
	out.state.progress == Finished and out.actions.map(describe).last() == Ok("send 1 \"{\\\"ok\\\":true}\\n\"")
}

## A quit from a Driver that left still ends the Relay.
expect {
	events = List.join([page_hello(0), [Accepted(1), from_driver(1, "{\"op\":\"quit\"}\n"), Closed(1), page_text(0, "{\"ok\":true}")]])
	replay(events).state.progress == Finished
}

## A refused quit does not end the Relay.
expect {
	events = List.join([page_hello(0), [Accepted(1), from_driver(1, "{\"op\":\"quit\"}\n"), page_text(0, "{\"ok\":false,\"error\":\"no\"}")]])
	replay(events).state.progress == Serving
}

## A frame reads back at each length form, masked or not.
expect {
	sizes = [0, 125, 126, 65535, 65536]
	sizes.all(
		|size| {
			payload = (0.U64).until(size).map(|index| (index % 256).to_u8_wrap()).collect()
			frame : Frame
			frame = { fin: Bool.True, opcode: Text, payload }
			next = "next".to_utf8()
			unmasked = Frame.decode(encode(frame).concat(next), ExpectUnmasked)
			masked = Frame.decode((Frame.encode(frame, Masked([1, 2, 3, 4])) ?? []).concat(next), ExpectMasked)
			unmasked == Ok({ frame, rest: next }) and masked == Ok({ frame, rest: next })
		},
	)
}

## A partial frame waits for more bytes.
expect {
	whole = Frame.encode(Frame.text("hello"), Masked("abcd".to_utf8())) ?? []
	cuts : List(U64)
	cuts = (0.U64).until(whole.len()).collect()
	cuts.all(|cut| Frame.decode(whole.take_first(cut), ExpectMasked).is_err())
}
