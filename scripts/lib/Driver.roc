import JsonValue
import png.Png
import crc32.Crc32
import "../../engine/testdata/png_encode_4x3.png" as png_fixture : List(U8)

## A Bridge Driver: one connection to a game's Bridge, with one call per op.
## guide/bridge.md gives the requests and replies.
##
## A package cannot import the platform, so the app hands its effects over in
## an Io. scripts/BridgeIo.roc builds the one that tools.roc uses.
Driver := [].{

	## The effects a Driver needs. connect! makes one try on 127.0.0.1, and
	## write! sends the text as it is. Each error carries the platform's own
	## words, since a package cannot name the platform's error types.
	Io(conn) : {
		connect! : U16 => Try(conn, [ConnectFailed(Str)]),
		write! : conn, Str => Try({}, [WriteFailed(Str)]),
		read_line! : conn => Try(Str, [HostClosed, ReadFailed(Str)]),
		sleep_millis! : U64 => {},
		now_millis! : () => U64,
	}

	## One connection to a host.
	Bridge(conn) := { io : Io(conn), conn : conn }

	## How connect! dials. The host opens its listener before the window, but
	## a Driver that starts with the game can still dial first, so connect!
	## tries again every 100 ms until wait_millis ends. keep_trying! runs
	## after each failed try. GiveUp stops early, such as when the game
	## exited.
	Dial := {
		port : U16,
		wait_millis : U64 ?? 0,
		keep_trying! : (() => [KeepTrying, GiveUp(Str)]) ?? || KeepTrying,
	}

	## A reply: the line as the host sent it, and its value.
	Reply : { line : Str, value : JsonValue }

	## With devices on, the person's real keyboard, mouse, pointer and pads
	## reach the game with each step's Input while this connection lasts.
	Hello := { devices : [DevicesOff, DevicesOn] ?? DevicesOff }.{
		is_eq : _
	}

	## The Input for count steps. An empty field is left out of the request.
	## Each gamepad and the pointer are objects as guide/bridge.md gives
	## them. With no gamepads, no pad is connected. OutsideWindow sends no
	## pointer, so the pointer is outside the window.
	Step := {
		count : U64 ?? 1,
		held : List(Str) ?? [],
		tap : List(Str) ?? [],
		mouse : [Still, Moved({ dx : Dec, dy : Dec })] ?? Still,
		gamepads : List(JsonValue) ?? [],
		pointer : [OutsideWindow, Pointer(JsonValue)] ?? OutsideWindow,
	}.{
		is_eq : _
	}

	## One request. Screenshot holds the path the host writes the PNG to.
	## The host writes it from the game's folder, so the path must be
	## absolute. Inject is a test op: it feeds events to the real devices, as
	## the window does, and needs devices on in hello.
	Op : [
		Hello(Hello),
		Step(Step),
		Scene,
		Tell({ port : Str, message : Str }),
		Screenshot(Str),
		Quit,
		Inject(List(JsonValue)),
	]

	## An 8-bit RGBA image, four bytes to a pixel, row by row from the top.
	Image : { width : U64, height : U64, pixels : List(U8) }

	connect! : Io(conn), Dial => Try(Bridge(conn), [ConnectFailed(Str), GaveUp(Str)])
	connect! = |io, dial| {
		deadline = (io.now_millis!)() + dial.wait_millis
		while Bool.True {
			match (io.connect!)(dial.port) {
				Ok(conn) => {
					return Ok({ io, conn })
				}
				Err(ConnectFailed(detail)) => {
					match (dial.keep_trying!)() {
						GiveUp(why) => {
							return Err(GaveUp(why))
						}
						KeepTrying => {}
					}
					if (io.now_millis!)() >= deadline {
						return Err(ConnectFailed(detail))
					}
					(io.sleep_millis!)(100)
				}
			}
		}
	}

	## Sends one op and reads its reply. A reply without "ok": true is
	## Refused, with the whole reply.
	send! : Bridge(conn), Op => Try(Reply, [Refused(Reply), PathNotAbsolute(Str), HostClosed, WriteFailed(Str), ReadFailed(Str), BadReply(Str)])
	send! = |bridge, op| {
		match op {
			Screenshot(path) if !is_absolute(path) => {
				return Err(PathNotAbsolute(path))
			}
			_ => {}
		}
		(bridge.io.write!)(bridge.conn, "${Driver.request_of(op).to_compact_str()}\n")?
		line = (bridge.io.read_line!)(bridge.conn)?
		value = JsonValue.parse(line) ? |_| BadReply(line)
		reply = { line, value }
		if (value.get("ok").map_ok(|ok| ok.flag() == Ok(Bool.True)) == Ok(Bool.True)) Ok(reply) else Err(Refused(reply))
	}

	## The request line of an op, before its newline.
	request_of : Op -> JsonValue
	request_of = |op| {
		member = |key, value| { key, value }
		strings = |list| JsonValue.Array(list.map(|text| JsonValue.String(text)))
		JsonValue.Object(
			match op {
				Hello(hello) =>
					List.join([
						[member("op", JsonValue.String("hello"))],
						match hello.devices {
							DevicesOn => [member("devices", JsonValue.Bool(Bool.True))]
							DevicesOff => []
						},
					])

				Step(step) =>
					List.join([
						[member("op", JsonValue.String("step")), member("n", JsonValue.Int(step.count.to_i64_wrap()))],
						if (step.held.is_empty()) [] else [member("held", strings(step.held))],
						if (step.tap.is_empty()) [] else [member("tap", strings(step.tap))],
						match step.mouse {
							Moved({ dx, dy }) => [member("mouse", JsonValue.Array([JsonValue.Float(dx.to_f64()), JsonValue.Float(dy.to_f64())]))]
							Still => []
						},
						if (step.gamepads.is_empty()) [] else [member("gamepads", JsonValue.Array(step.gamepads))],
						match step.pointer {
							Pointer(pointer) => [member("pointer", pointer)]
							OutsideWindow => []
						},
					])

				Scene => [member("op", JsonValue.String("scene"))]
				Tell({ port, message }) => [member("op", JsonValue.String("tell")), member("port", JsonValue.String(port)), member("msg", JsonValue.String(message))]
				Screenshot(path) => [member("op", JsonValue.String("screenshot")), member("path", JsonValue.String(path))]
				Quit => [member("op", JsonValue.String("quit"))]
				Inject(events) => [member("op", JsonValue.String("inject")), member("events", JsonValue.Array(events))]
			},
		)
	}

	hello! : Bridge(conn), Hello => Try(Reply, _)
	hello! = |bridge, hello| send!(bridge, Hello(hello))

	step! : Bridge(conn), Step => Try(Reply, _)
	step! = |bridge, step| send!(bridge, Step(step))

	scene! : Bridge(conn) => Try(Reply, _)
	scene! = |bridge| send!(bridge, Scene)

	tell! : Bridge(conn), { port : Str, message : Str } => Try(Reply, _)
	tell! = |bridge, tell| send!(bridge, Tell(tell))

	screenshot! : Bridge(conn), Str => Try(Reply, _)
	screenshot! = |bridge, path| send!(bridge, Screenshot(path))

	quit! : Bridge(conn) => Try(Reply, _)
	quit! = |bridge| send!(bridge, Quit)

	inject! : Bridge(conn), List(JsonValue) => Try(Reply, _)
	inject! = |bridge, events| send!(bridge, Inject(events))

	## The Emitters of a scene reply's Node tree, depth first.
	scene_emitters : List(JsonValue) -> List(JsonValue)
	scene_emitters = |nodes|
		nodes.fold(
			[],
			|found, node| {
				own = match node.get("Emitter") {
					Ok(emitter) => [emitter]
					Err(_) => []
				}
				nested = ["Group", "Attach"].fold(
					[],
					|inner, parent| {
						inner.concat(Driver.scene_emitters(children_of(node, parent)))
					},
				)
				List.join([found, own, nested])
			},
		)

	## The width and height from the IHDR chunk of a PNG. Only the first 24
	## bytes are read.
	png_size : List(U8) -> Try({ width : U64, height : U64 }, [NotPng])
	png_size = |bytes|
		if bytes.take_first(8) == png_signature and bytes.sublist({ start: 12, len: 4 }) == "IHDR".to_utf8() and bytes.len() >= 24 {
			Ok({ width: u32_be(bytes, 16), height: u32_be(bytes, 20) })
		} else {
			Err(NotPng)
		}

	## The pixels of a PNG as 8-bit RGBA. It checks each chunk's CRC and the
	## image data's Adler-32, and reads every filter type, so it does not
	## lean on the host's choice of filter 0.
	png_rgba : List(U8) -> Try(Image, Png.Error)
	png_rgba = |bytes| Png.decode(bytes)

	## The count of pixels that differ between two PNGs of one size.
	png_changed_pixels : List(U8), List(U8) -> Try(U64, _)
	png_changed_pixels = |first_bytes, second_bytes| {
		first = Png.decode(first_bytes)?
		second = Png.decode(second_bytes)?
		if first.width != second.width or first.height != second.height {
			return Err(SizesDiffer({ first: { width: first.width, height: first.height }, second: { width: second.width, height: second.height } }))
		}
		var $changed = 0.U64
		var $index = 0
		while $index < first.pixels.len() {
			if first.pixels.sublist({ start: $index, len: 4 }) != second.pixels.sublist({ start: $index, len: 4 }) {
				$changed = $changed + 1
			}
			$index = $index + 4
		}
		Ok($changed)
	}
}

png_signature : List(U8)
png_signature = [0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n']

u32_be : List(U8), U64 -> U64
u32_be = |bytes, start| bytes.sublist({ start, len: 4 }).fold(0, |total, byte| total * 256 + byte.to_u64())

# A Windows path starts with a drive letter or with two backslashes.
is_absolute : Str -> Bool
is_absolute = |path| match path.to_utf8() {
	['/', ..] => Bool.True
	['\\', '\\', ..] => Bool.True
	[letter, ':', separator, ..] => ((letter >= 'A' and letter <= 'Z') or (letter >= 'a' and letter <= 'z')) and (separator == '\\' or separator == '/')
	_ => Bool.False
}

# The children of a Group or an Attach node, or none for another kind.
children_of : JsonValue, Str -> List(JsonValue)
children_of = |node, parent| {
	children = |group| group.get("children").map_ok(|list| list.items() ?? []) ?? []
	node.get(parent).map_ok(children) ?? []
}

request_text : Driver.Op -> Str
request_text = |op| Driver.request_of(op).to_compact_str()

## Each op sends its request, as the host's protocol names the fields.
expect {
	ops : List(Driver.Op)
	ops = [
		Hello({}),
		Step({ count: 30, held: ["W"], tap: ["Space"], mouse: Moved({ dx: 4, dy: -2 }) }),
		Scene,
		Screenshot("/tmp/out.png"),
		Tell({ port: "town", message: "hi" }),
		Quit,
	]
	expected = [
		"{\"op\":\"hello\"}",
		"{\"op\":\"step\",\"n\":30,\"held\":[\"W\"],\"tap\":[\"Space\"],\"mouse\":[4.0,-2.0]}",
		"{\"op\":\"scene\"}",
		"{\"op\":\"screenshot\",\"path\":\"/tmp/out.png\"}",
		"{\"op\":\"tell\",\"port\":\"town\",\"msg\":\"hi\"}",
		"{\"op\":\"quit\"}",
	]
	ops.map(request_text) == expected
}

## A step with no Input sends only the count, so the host sees no pad and no pointer.
expect request_text(Step({})) == "{\"op\":\"step\",\"n\":1}"

## A step sends the gamepads and the pointer as they are.
expect {
	pad = JsonValue.parse("{\"slot\":1,\"held\":[\"South\"],\"left_stick\":[0,1]}") ?? JsonValue.Null
	pointer = JsonValue.parse("{\"x\":5,\"y\":6,\"tap\":[\"Left\"]}") ?? JsonValue.Null
	actual = [request_text(Step({ gamepads: [pad] })), request_text(Step({ pointer: Pointer(pointer) }))]
	actual == ["{\"op\":\"step\",\"n\":1,\"gamepads\":[{\"slot\":1,\"held\":[\"South\"],\"left_stick\":[0,1]}]}", "{\"op\":\"step\",\"n\":1,\"pointer\":{\"x\":5,\"y\":6,\"tap\":[\"Left\"]}}"]
}

## hello sends devices only when they are on.
expect {
	ops : List(Driver.Op)
	ops = [Hello({}), Hello({ devices: DevicesOn })]
	ops.map(request_text) == ["{\"op\":\"hello\"}", "{\"op\":\"hello\",\"devices\":true}"]
}

## inject sends the events, and tell keeps the message's tabs and newlines.
expect {
	event = JsonValue.parse("{\"type\":\"mouse_down\",\"button\":\"Left\"}") ?? JsonValue.Null
	actual = [Inject([event]), Tell({ port: "town", message: "a\tb\n" })].map(request_text)
	actual == ["{\"op\":\"inject\",\"events\":[{\"type\":\"mouse_down\",\"button\":\"Left\"}]}", "{\"op\":\"tell\",\"port\":\"town\",\"msg\":\"a\\tb\\n\"}"]
}

## A screenshot path must be absolute on Unix or on Windows.
expect ["/a.png", "C:\\a.png", "c:/a.png", "\\\\host\\a.png", "a.png", "./a.png", "C:a.png"].map(is_absolute) == [Bool.True, Bool.True, Bool.True, Bool.True, Bool.False, Bool.False, Bool.False]

## scene_emitters finds the Emitters inside Groups and Attaches, depth first.
expect {
	text =
		\\[{"Emitter":{"id":1}},{"Group":{"children":[{"Draw":{}},{"Attach":{"children":[{"Emitter":{"id":2}}]}}]}},{"Emitter":{"id":3}}]
	nodes = JsonValue.parse(text).map_ok(|value| value.items() ?? []) ?? []
	Driver.scene_emitters(nodes).map(JsonValue.to_compact_str) == ["{\"id\":1}", "{\"id\":2}", "{\"id\":3}"]
}

## The PNG reader agrees with engine/png_encode.odin, which wrote the fixture.
## Keep the pixels in step with png_fixture_pixels in engine/png_encode_test.odin.
expect {
	image = Driver.png_rgba(png_fixture) ?? { width: 0, height: 0, pixels: [] }
	pixel = |x, y| [(x * 64) % 256, (y * 100) % 256, (200 - x * 30 - y * 10) % 256, (255 - x * 20 - y * 5) % 256].map(|value| value.to_u8_wrap())
	expected = List.join([0, 1, 2].map(|y| List.join([0, 1, 2, 3].map(|x| pixel(x, y)))))
	image.width == 4 and image.height == 3 and image.pixels == expected
}

## The PNG reader refuses a fixture with one bit of its image data flipped.
expect {
	index = png_fixture.len() - 20
	broken = png_fixture.set(index, (png_fixture.get(index) ?? 0).bitwise_xor(1)) ?? []
	Driver.png_rgba(broken).is_err()
}

## png_size reads the header, and anything else is not a PNG.
expect [Driver.png_size(png_fixture), Driver.png_size("not a png at all, not at all".to_utf8())] == [Ok({ width: 4, height: 3 }), Err(NotPng)]

## png_changed_pixels counts the pixels that differ and refuses two sizes.
expect {
	first = png_of({ width: 4, height: 3, lit: [(0, 0)] })
	second = png_of({ width: 4, height: 3, lit: [(1, 2), (3, 1)] })
	actual = [
		Driver.png_changed_pixels(first, first),
		Driver.png_changed_pixels(first, second),
		Driver.png_changed_pixels(first, png_of({ width: 3, height: 4, lit: [] })),
	]
	actual == [Ok(0), Ok(3), Err(SizesDiffer({ first: { width: 4, height: 3 }, second: { width: 3, height: 4 } }))]
}

# An 8-bit RGBA PNG for the tests, with each pixel in lit white and the rest
# zero. The image data is one stored deflate block, so it needs no compressor.
png_of : { width : U64, height : U64, lit : List((U64, U64)) } -> List(U8)
png_of = |{ width, height, lit }| {
	be32 = |value| [value // 0x1000000, (value // 0x10000) % 256, (value // 0x100) % 256, value % 256].map(|byte| byte.to_u8_wrap())
	chunk = |kind, body| {
		typed = List.join([kind.to_utf8(), body])
		List.join([be32(body.len()), typed, be32(Crc32.checksum(typed).to_u64())])
	}
	pixel = |x, y| if (lit.contains((x, y))) [255, 255, 255, 255] else [0, 0, 0, 0]
	rows = List.join((0.U64).until(height).map(|y| List.join([[0], List.join((0.U64).until(width).map(|x| pixel(x, y)).collect())])).collect())
	size = rows.len()
	(low, high) = rows.fold((1.U64, 0.U64), |(a, b), byte| ((a + byte.to_u64()) % 65521, (b + (a + byte.to_u64()) % 65521) % 65521))
	stored = List.join([[0x78, 0x01, 0x01, (size % 256).to_u8_wrap(), (size // 256).to_u8_wrap(), (255 - size % 256).to_u8_wrap(), (255 - size // 256).to_u8_wrap()], rows, be32(high * 65536 + low)])
	header = List.join([be32(width), be32(height), [8, 6, 0, 0, 0]])
	List.join([png_signature, chunk("IHDR", header), chunk("IDAT", stored), chunk("IEND", [])])
}
