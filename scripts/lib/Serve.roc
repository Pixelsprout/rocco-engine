## A static file server for one folder on 127.0.0.1, for a web build.
##
## The server answers GET and HEAD with the file the path names, and closes
## each connection after its answer. poll! makes one round over the
## listener and each open connection, so the caller's loop can poll other
## sockets between rounds, such as a Relay's.
##
## A package cannot import the platform, so the app hands its effects over in
## an Io. scripts/ServeIo.roc builds the one that tools.roc uses.
Serve := [].{

	## The effects a server needs. listen! opens a listener on 127.0.0.1,
	## where port 0 picks a free port. accept! and read! each wait at most a
	## moment, so a round never blocks on an idle socket. Each error carries
	## the platform's own words.
	Io(listener, conn) : {
		listen! : U16 => Try(listener, [ListenFailed(Str)]),
		local_port! : listener => Try(U16, [ListenFailed(Str)]),
		accept! : listener => Try([Accepted(conn), NoClient], [AcceptFailed(Str)]),
		read! : conn => [Bytes(List(U8)), NoBytes, Ended],
		write! : conn, List(U8) => Try({}, [WriteFailed(Str)]),
		read_file! : Str => Try(List(U8), [ReadFailed(Str)]),
	}

	## A listener and the connections that wait for their answer.
	Server(listener, conn) := { io : Io(listener, conn), listener : listener, dir : Str, port : U16, conns : List({ conn : conn, buffer : List(U8) }) }

	## Opens the listener for dir.
	start! : Io(listener, conn), { dir : Str, port : U16 } => Try(Server(listener, conn), [ListenFailed(Str)])
	start! = |io, options| {
		listener = (io.listen!)(options.port)?
		bound = (io.local_port!)(listener)?
		Ok({ io, listener, dir: options.dir, port: bound, conns: [] })
	}

	## The port the listener has, which start! picked for port 0.
	port : Server(listener, conn) -> U16
	port = |server| server.port

	## Accepts each waiting client, reads each connection once and answers
	## each whole request.
	poll! : Server(listener, conn) => Try(Server(listener, conn), [AcceptFailed(Str)])
	poll! = |server| {
		var $conns = server.conns
		while Bool.True {
			match (server.io.accept!)(server.listener)? {
				Accepted(conn) => {
					$conns = $conns.append({ conn, buffer: [] })
				}
				NoClient => break
			}
		}
		var $open = []
		for pending in $conns {
			match (server.io.read!)(pending.conn) {
				Ended => {}
				NoBytes => {
					$open = $open.append(pending)
				}
				Bytes(bytes) => {
					buffer = pending.buffer.concat(bytes)
					match read_request(buffer) {
						Incomplete => {
							$open = $open.append({ ..pending, buffer })
						}
						Refused(status) => {
							_ = (server.io.write!)(pending.conn, answer({ status, file: NoFile }))
						}
						Request(request) => {
							_ = (server.io.write!)(pending.conn, answer_file!(server, request))
						}
					}
				}
			}
		}
		Ok({ ..server, conns: $open })
	}
}

Request : [Get(Str), Head(Str)]

Status : [Found, BadRequest, Forbidden, NotFound, MethodNotAllowed, HeadTooLarge]

# A browser's request head is a few hundred bytes.
head_limit : U64
head_limit = 16384

answer_file! : Server(listener, conn), Request => List(U8)
answer_file! = |server, request| {
	(path, body) = match request {
		Get(file) => (file, WithBody)
		Head(file) => (file, NoBody)
	}
	match (server.io.read_file!)("${server.dir}/${path}") {
		Ok(bytes) => answer({ status: Found, file: File({ type: content_type(path), bytes, body }) })
		Err(ReadFailed(_)) => answer({ status: NotFound, file: NoFile })
	}
}

# Reads the request line once the head is whole. The rest of the head and any
# body do not change the answer.
read_request : List(U8) -> [Incomplete, Request(Request), Refused(Status)]
read_request = |buffer| match find_bytes(buffer, "\r\n\r\n".to_utf8()) {
	Err(NotFound) => if (buffer.len() > head_limit) Refused(HeadTooLarge) else Incomplete
	Ok(end) => {
		line = buffer.take_first(end).split_first('\r').map_ok(|{ before, .. }| before) ?? buffer.take_first(end)
		match Str.from_utf8(line).map_ok(|text| text.split_on(" ")) {
			Ok([method, target, version]) if version.starts_with("HTTP/1.") =>
				match file_of(target) {
					Ok(file) =>
						match method {
							"GET" => Request(Get(file))
							"HEAD" => Request(Head(file))
							_ => Refused(MethodNotAllowed)
						}

					Err(status) => Refused(status)
				}

			_ => Refused(BadRequest)
		}
	}
}

# The file a target names, relative to the folder. A path that ends in /
# names its index.html.
file_of : Str -> Try(Str, [BadRequest, Forbidden])
file_of = |target| {
	path = target.split_first("?").map_ok(|{ before, .. }| before) ?? target
	if !path.starts_with("/") {
		return Err(BadRequest)
	}
	decoded = percent_decoded(path.drop_prefix("/"))?
	segments = decoded.split_on("/")
	if segments.any(|segment| segment == ".." or segment.contains("\\") or segment.contains(":") or segment.contains("\u(0)")) {
		return Err(Forbidden)
	}
	if (decoded.is_empty() or decoded.ends_with("/")) Ok("${decoded}index.html") else Ok(decoded)
}

percent_decoded : Str -> Try(Str, [BadRequest])
percent_decoded = |text| {
	bytes = text.to_utf8()
	var $out = []
	var $index = 0
	while $index < bytes.len() {
		byte = bytes.get($index) ?? 0
		if byte == '%' {
			high = hex_digit(bytes.get($index + 1) ?? 0)?
			low = hex_digit(bytes.get($index + 2) ?? 0)?
			$out = $out.append(high * 16 + low)
			$index = $index + 3
		} else {
			$out = $out.append(byte)
			$index = $index + 1
		}
	}
	Str.from_utf8($out).map_err(|_| BadRequest)
}

hex_digit : U8 -> Try(U8, [BadRequest])
hex_digit = |byte|
	if byte >= '0' and byte <= '9' {
		Ok(byte - '0')
	} else if byte >= 'a' and byte <= 'f' {
		Ok(byte - 'a' + 10)
	} else if byte >= 'A' and byte <= 'F' {
		Ok(byte - 'A' + 10)
	} else {
		Err(BadRequest)
	}

# Chrome compiles a .wasm file as it arrives only with application/wasm.
content_type : Str -> Str
content_type = |path| {
	extension = path.split_last(".").map_ok(|{ after, .. }| after.with_ascii_lowercased()) ?? ""
	match extension {
		"html" => "text/html; charset=utf-8"
		"js" => "text/javascript; charset=utf-8"
		"wasm" => "application/wasm"
		_ => "application/octet-stream"
	}
}

# A rebuilt page must not come from Chrome's cache, so no answer is stored.
answer : { status : Status, file : [File({ type : Str, bytes : List(U8), body : [WithBody, NoBody] }), NoFile] } -> List(U8)
answer = |{ status, file }| {
	(code, reason) = match status {
		Found => ("200", "OK")
		BadRequest => ("400", "Bad Request")
		Forbidden => ("403", "Forbidden")
		NotFound => ("404", "Not Found")
		MethodNotAllowed => ("405", "Method Not Allowed")
		HeadTooLarge => ("431", "Request Header Fields Too Large")
	}
	(type, bytes, body) = match file {
		File(found) => (found.type, found.bytes, found.body)
		NoFile => ("text/plain; charset=utf-8", "${code} ${reason}\n".to_utf8(), WithBody)
	}
	head = "HTTP/1.1 ${code} ${reason}\r\nContent-Type: ${type}\r\nContent-Length: ${bytes.len().to_str()}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".to_utf8()
	match body {
		WithBody => head.concat(bytes)
		NoBody => head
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

request : Str -> List(U8)
request = |line| "${line}\r\nHost: 127.0.0.1:8000\r\nAccept: */*\r\n\r\n".to_utf8()

## A request names a file below the folder, and / names index.html.
expect read_request(request("GET /index.wasm HTTP/1.1")) == Request(Get("index.wasm"))

expect read_request(request("GET / HTTP/1.1")) == Request(Get("index.html"))

expect read_request(request("GET /sub/ HTTP/1.0")) == Request(Get("sub/index.html"))

## The query string does not change the file: the page reads ?bridge itself.
expect read_request(request("GET /index.html?bridge=7878 HTTP/1.1")) == Request(Get("index.html"))

## A percent escape names its byte.
expect read_request(request("GET /my%20game.data HTTP/1.1")) == Request(Get("my game.data"))

expect read_request(request("GET /a%zz HTTP/1.1")) == Refused(BadRequest)

## HEAD names the file too, and any other method is refused.
expect read_request(request("HEAD /index.js HTTP/1.1")) == Request(Head("index.js"))

expect read_request(request("POST /index.js HTTP/1.1")) == Refused(MethodNotAllowed)

## A path cannot leave the folder.
expect read_request(request("GET /../secret HTTP/1.1")) == Refused(Forbidden)

expect read_request(request("GET /a/%2e%2e/%2e%2e/secret HTTP/1.1")) == Refused(Forbidden)

expect read_request(request("GET /C:/secret HTTP/1.1")) == Refused(Forbidden)

expect read_request(request("GET /..%5csecret HTTP/1.1")) == Refused(Forbidden)

## A request waits for its whole head, which can arrive in pieces.
expect {
	whole = request("GET /index.data HTTP/1.1")
	cuts : List(U64)
	cuts = (0.U64).until(whole.len()).collect()
	cuts.all(|cut| read_request(whole.take_first(cut)) == Incomplete) and read_request(whole) == Request(Get("index.data"))
}

## A head that never ends is refused once it passes the limit.
expect read_request(List.repeat('a', head_limit + 1)) == Refused(HeadTooLarge)

## A line that is not a request is refused.
expect read_request("hello\r\n\r\n".to_utf8()) == Refused(BadRequest)

expect read_request(request("GET index.html HTTP/1.1")) == Refused(BadRequest)

## The content type a web build needs comes from the extension.
expect content_type("index.html") == "text/html; charset=utf-8"

expect content_type("index.js") == "text/javascript; charset=utf-8"

expect content_type("index.wasm") == "application/wasm"

expect content_type("index.data") == "application/octet-stream"

expect content_type("sub/README") == "application/octet-stream"

expect content_type("INDEX.HTML") == "text/html; charset=utf-8"

## A found file has its length, and HEAD leaves out the body.
expect {
	file = |body| File({ type: "application/wasm", bytes: [0, 'a', 's', 'm'], body })
	head = "HTTP/1.1 200 OK\r\nContent-Type: application/wasm\r\nContent-Length: 4\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".to_utf8()
	answer({ status: Found, file: file(WithBody) }) == head.concat([0, 'a', 's', 'm']) and answer({ status: Found, file: file(NoBody) }) == head
}

## A refused request gets its status as text.
expect answer({ status: NotFound, file: NoFile }) == "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: 14\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n404 Not Found\n".to_utf8()
