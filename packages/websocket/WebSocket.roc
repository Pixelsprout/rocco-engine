import ws.Base64

## One WebSocket connection, as a pure value that your game keeps in its
## Model. The `websocket` extension owns the socket. This module makes the
## Tells for it and reads its messages, so a game tests its networking with
## `expect` and no server.
##
## 1. Put `"websocket"` in `Launch.extensions`.
## 2. Send `Port.listen(WebSocket.port)` in `Scene.queries` every step.
## 3. Each step, give `results.ports` to `update` and act on its events.
## 4. Return the Tells of `connect`, `send` and `close` as Commands.
WebSocket :: { id : U64, attempt : U64, status : [Idle, Connecting, Open, Closing, Closed] }.{

	## Two connections are equal when their id, attempt and status are.
	is_eq : _

	## The port of the extension.
	port : Str
	port = "websocket"

	## The Command that carries one request to the extension.
	Tell : [Tell({ port : Str, msg : Str })]

	## A text message, or a binary one. The extension takes a message of at
	## most 1 MiB from the server. A larger one closes the connection with
	## code 1009.
	Message : [Text(Str), Binary(List(U8))]

	## - `Idle`: `connect` never ran.
	## - `Connecting`: no answer from the server yet.
	## - `Open`: `send` works.
	## - `Closing`: `close` ran, and the last messages may still arrive.
	## - `Closed`: the connection ended or failed. `connect` starts a new one.
	Status : [Idle, Connecting, Open, Closing, Closed]

	## How a connection that opened, or that your game closed, ended.
	##
	## - `code`, `reason`: from the server's close frame when `clean`. 1005
	##   means that it had no code. When not `clean`, 1006 means that the
	##   connection broke, and another code is why this side ended it.
	## - `clean`: the server sent a close frame.
	Closure : { code : U16, reason : Str, clean : Bool }

	## Why a connection did not open. `detail` is a sentence for a log.
	##
	## - `BadUrl`: the URL or a protocol name is not valid.
	## - `Unsupported`: the URL is `wss://`. The extension has no TLS.
	## - `Unreachable`: no such host, or nothing listens on the port.
	## - `Rejected`: the server did not accept a WebSocket.
	## - `Timeout`: no answer in 30 seconds.
	Failure : { why : [BadUrl, Unsupported, Unreachable, Rejected, Timeout], detail : Str }

	## `Opened` comes first and has the protocol that the server chose, or "".
	## `Closed` or `Failed` comes last, once for each `connect`.
	Event : [Opened({ protocol : Str }), Received(Message), Closed(Closure), Failed(Failure)]

	## A connection that is `Idle`. Give each connection of your game its own
	## `id`.
	new : U64 -> WebSocket
	new = |id| { id, attempt: 0, status: Idle }

	## Where the connection is now.
	status : WebSocket -> Status
	status = |socket| socket.status

	## Starts a connection to a `ws://` URL. `protocols` lists the
	## subprotocols you accept, best first, or is empty. A connection that is
	## still up is dropped, and none of its messages reach `update` again.
	connect : WebSocket, { url : Str, protocols : List(Str) } -> { socket : WebSocket, tells : List(Tell) }
	connect = |socket, { url, protocols }| {
		drop = match socket.status {
			Idle | Closed => []
			Connecting | Open | Closing => [tell("drop ${key(socket)}")]
		}
		next = { ..socket, attempt: socket.attempt + 1, status: Connecting }
		names = if (protocols.is_empty()) ":" else Str.join_with(protocols, ",")
		{ socket: next, tells: drop.append(tell("connect ${key(next)} ${names} ${url}")) }
	}

	## The Tell that sends a message. Messages arrive in the order of their
	## Commands. When more than 4 MiB wait for a slow server, the extension
	## ends the connection.
	send : WebSocket, Message -> Try(Tell, [NotOpen])
	send = |socket, message| match socket.status {
		Open =>
			match message {
				Text(text) => Ok(tell("text ${key(socket)} ${text}"))
				Binary(bytes) => Ok(tell("binary ${key(socket)} ${Base64.encode(bytes)}"))
			}
		Idle | Connecting | Closing | Closed => Err(NotOpen)
	}

	## Asks the server to close the connection. The `Closed` event comes when
	## it answers, or after 5 seconds. `code` is 1000 for a normal end, or a
	## code of your own from 3000 to 4999. Any other code is a bug and
	## crashes. `reason` is cut to 123 bytes. With no connection up, it does
	## nothing.
	close : WebSocket, { code : U16, reason : Str } -> { socket : WebSocket, tells : List(Tell) }
	close = |socket, { code, reason }| {
		if code != 1000 and (code < 3000 or code > 4999) {
			crash "WebSocket.close: the code must be 1000, or from 3000 to 4999"
		}
		match socket.status {
			Connecting | Open => { socket: { ..socket, status: Closing }, tells: [tell("close ${key(socket)} ${code.to_str()} ${reason}")] }
			Idle | Closing | Closed => { socket, tells: [] }
		}
	}

	## Reads `results.ports` and gives the events of this connection, in
	## order. It skips the messages of other ports and other connections.
	update : WebSocket, List({ port : Str, msg : Str }) -> { socket : WebSocket, events : List(Event) }
	update = |socket, ports| {
		var $socket = socket
		var $events = []
		for row in ports {
			if row.port == WebSocket.port {
				match read(row.msg) {
					Ok(line) =>
						if line.key == key(socket) {
							match transition($socket.status, line) {
								Ok({ status: next, event }) => {
									$socket = { ..$socket, status: next }
									$events = $events.append(event)
								}
								Err(_) => {}
							}
						}
					Err(NotFound) => {}
				}
			}
		}
		{ socket: $socket, events: $events }
	}
}

# Each attempt has its own key, so an event of a dropped connection that was
# already in the queue does not reach the new one.
key : WebSocket -> Str
key = |socket| "${socket.id.to_str()}.${socket.attempt.to_str()}"

tell : Str -> WebSocket.Tell
tell = |msg| Tell({ port: WebSocket.port, msg })

Line : { verb : Str, key : Str, rest : Str }

# extensions/websocket/client.odin lists the lines.
read : Str -> Try(Line, [NotFound])
read = |msg| {
	first = msg.split_first(" ")?
	second = first.after.split_first(" ")?
	Ok({ verb: first.before, key: second.before, rest: second.after })
}

transition : WebSocket.Status, Line -> Try({ status : WebSocket.Status, event : WebSocket.Event }, _)
transition = |status, { verb, rest, .. }| match status {
	Connecting =>
		match verb {
			"open" => Ok({ status: Open, event: Opened({ protocol: rest }) })
			"failed" => Ok({ status: Closed, event: Failed(failure(rest)?) })
			"closed" => Ok({ status: Closed, event: Closed(closure(rest)?) })
			_ => Err(Unknown)
		}
	Open | Closing =>
		match verb {
			"text" => Ok({ status, event: Received(Text(rest)) })
			"binary" => Ok({ status, event: Received(Binary(Base64.decode(rest)?)) })
			"closed" => Ok({ status: Closed, event: Closed(closure(rest)?) })
			# A close can cross the server's answer to the connect.
			"open" if status == Closing => Ok({ status, event: Opened({ protocol: rest }) })
			"failed" if status == Closing => Ok({ status: Closed, event: Failed(failure(rest)?) })
			_ => Err(Unknown)
		}
	Idle | Closed => Err(Unknown)
}

failure : Str -> Try(WebSocket.Failure, _)
failure = |text| {
	{ before, after } = text.split_first(" ")?
	why = match before {
		"bad-url" => BadUrl
		"unsupported" => Unsupported
		"unreachable" => Unreachable
		"rejected" => Rejected
		"timeout" => Timeout
		_ => return Err(Unknown)
	}
	Ok({ why, detail: after })
}

closure : Str -> Try(WebSocket.Closure, _)
closure = |text| {
	ending = text.split_first(" ")?
	{ before, after } = ending.after.split_first(" ")?
	Ok({ code: U16.from_str(before)?, reason: after, clean: ending.before == "clean" })
}

from_port : List(Str) -> List({ port : Str, msg : Str })
from_port = |msgs| msgs.map(|msg| { port: "websocket", msg })

connecting : WebSocket
connecting = WebSocket.new(7).connect({ url: "ws://localhost:9001/", protocols: [] }).socket

opened : WebSocket
opened = connecting.update(from_port(["open 7.1 "])).socket

expect WebSocket.new(7).status() == Idle

expect WebSocket.new(7).connect({ url: "ws://a/ b", protocols: ["chat", "v2"] }).tells == [Tell({ port: "websocket", msg: "connect 7.1 chat,v2 ws://a/ b" })]

expect WebSocket.new(7).connect({ url: "ws://a", protocols: [] }).tells == [Tell({ port: "websocket", msg: "connect 7.1 : ws://a" })]

expect connecting.update(from_port(["open 7.1 chat"])).events == [Opened({ protocol: "chat" })]

## A send needs an open connection.
expect [WebSocket.new(7), connecting].all(|socket| socket.send(Text("hi")) == Err(NotOpen))

expect opened.send(Text("two  words\n")) == Ok(Tell({ port: "websocket", msg: "text 7.1 two  words\n" }))

expect opened.send(Binary([0, 255, 128])) == Ok(Tell({ port: "websocket", msg: "binary 7.1 AP+A" }))

## One update takes every event of a step, in order.
expect {
	result = connecting.update(from_port(["open 7.1 ", "text 7.1 a b", "text 7.1 ", "binary 7.1 AP+A", "closed 7.1 clean 1000 all done"]))
	result.socket.status() == Closed and result.events == [
		Opened({ protocol: "" }),
		Received(Text("a b")),
		Received(Text("")),
		Received(Binary([0, 255, 128])),
		Closed({ code: 1000, reason: "all done", clean: Bool.True }),
	]
}

expect opened.update(from_port(["closed 7.1 unclean 1006 "])).events == [Closed({ code: 1006, reason: "", clean: Bool.False })]

expect {
	result = connecting.update(from_port(["failed 7.1 unsupported wss needs TLS"]))
	result.socket.status() == Closed and result.events == [Failed({ why: Unsupported, detail: "wss needs TLS" })]
}

## Other ports, other connections and unknown lines change nothing.
expect {
	rows = from_port(["text 8.1 x", "text 7.2 x", "text", "", "text 7.1", "jump 7.1 x", "binary 7.1 !", "closed 7.1 clean x y", "open 7.1 "]).append({ port: "town", msg: "text 7.1 x" })
	opened.update(rows) == { socket: opened, events: [] }
}

## A close waits for the server, and messages still arrive until then.
expect {
	closing = opened.close({ code: 1000, reason: "bye now" })
	late = closing.socket.update(from_port(["text 7.1 x"]))
	closing.tells == [Tell({ port: "websocket", msg: "close 7.1 1000 bye now" })]
		and late.events == [Received(Text("x"))]
		and late.socket.status() == Closing
		and late.socket.send(Text("hi")) == Err(NotOpen)
		and late.socket.close({ code: 1000, reason: "" }).tells == []
}

## A new connect drops the old connection, and its late events do not count.
expect {
	again = opened.connect({ url: "ws://b", protocols: [] })
	again.tells == [Tell({ port: "websocket", msg: "drop 7.1" }), Tell({ port: "websocket", msg: "connect 7.2 : ws://b" })]
		and again.socket.update(from_port(["closed 7.1 unclean 1006 "])) == { socket: again.socket, events: [] }
}

## The answer to a connect can cross a close in the queue. The connection still ends once.
expect {
	closing = connecting.close({ code: 1000, reason: "" }).socket
	failed = closing.update(from_port(["failed 7.1 rejected no", "closed 7.1 unclean 1006 x"]))
	crossed = closing.update(from_port(["open 7.1 ", "closed 7.1 clean 1000 "]))
	failed.events == [Failed({ why: Rejected, detail: "no" })]
		and crossed.events == [Opened({ protocol: "" }), Closed({ code: 1000, reason: "", clean: Bool.True })]
}
