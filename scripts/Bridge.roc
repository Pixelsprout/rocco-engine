import pf.Duration
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import pf.Tcp
import io.BridgeIo
import lib.Driver
import lib.JsonValue
import Relay

Bridge := [].{
	usage =
		\\usage: roc scripts/tools.roc bridge [--port <port>] [--wait <seconds>] [--devices] <op> [<args>]
		\\
		\\Connects to a game's Bridge, sends one request, prints the reply and
		\\disconnects. guide/bridge.md gives the requests and replies.
		\\
		\\Ops:
		\\  hello
		\\  step [<n>] [--held <key>]... [--tap <key>]... [--mouse <dx,dy>]
		\\       [--slot <s>] [--held-button <b>]... [--tap-button <b>]...
		\\       [--left-stick <x,y>] [--right-stick <x,y>]
		\\       [--left-trigger <v>] [--right-trigger <v>]
		\\       [--gamepads <json>]
		\\       [--pointer <x,y> [--held-mouse <b>]... [--tap-mouse <b>]... [--wheel <dx,dy>] [--outside]]
		\\       [--text <text>] [--paste <text>]
		\\       [--chosen <path> | --cancelled | --not-available <reason>]
		\\  scene
		\\  stats
		\\  tell <port> <message>
		\\  tell <port> --file <path>
		\\  screenshot <path>
		\\  close                close the window as the person does
		\\  quit
		\\  free-port            print a free localhost port for ROCCO_BRIDGE
		\\  relay [--port <port>]
		\\                       join a web page's WebSocket and the Drivers on one
		\\                       port, until the quit reply
		\\
		\\  --port      the host's port (default: $ROCCO_BRIDGE)
		\\  --wait      seconds to keep trying to connect (default: 0)
		\\  --devices   say hello with devices on first, so the real devices reach
		\\              the game during the op
		\\
		\\Each pad flag connects one pad for the steps. --gamepads gives the whole
		\\list as JSON, such as '[{"slot":1,"held":["Start"]}]', in place of the pad
		\\flags. The pointer is in logical window pixels. Without --pointer it is
		\\outside the window, and the other pointer flags need --pointer.
		\\--chosen, --cancelled and --not-available answer the folder dialog that the
		\\game asked for with ChooseFolder.
		\\
		\\Exit status: 0 on an "ok": true reply, 1 on an "ok": false reply, 2
		\\when it cannot talk to the host.

	Options : { port : [PortFlag(U16), PortFromEnv], wait_millis : U64, devices : [DevicesOff, DevicesOn], action : Action }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |raw_args| {
		args = split_equals(raw_args)
		var $options = { port: PortFromEnv, wait_millis: 0, devices: DevicesOff }
		var $rest = args
		while Bool.True {
			match $rest {
				["--port", value, .. as more] => {
					$options = { ..$options, port: PortFlag(U16.from_str(value) ? |_| Usage) }
					$rest = more
				}
				["--wait", value, .. as more] => {
					seconds = F64.from_str(value) ? |_| Usage
					if seconds < 0 {
						return Err(Usage)
					}
					$options = { ..$options, wait_millis: (seconds * 1000 + 0.5).to_u64_wrap() }
					$rest = more
				}
				["--devices", .. as more] => {
					$options = { ..$options, devices: DevicesOn }
					$rest = more
				}
				_ => break
			}
		}
		action = match $rest {
			["hello"] => Hello
			["step", .. as flags] => Step(parse_step(flags)?)
			["scene"] => Scene
			["stats"] => Stats
			["tell", port, "--file", path] => Tell({ port, text: File(path) })
			["tell", port, message] if !message.starts_with("--") => Tell({ port, text: Message(message) })
			["screenshot", path] => Screenshot(path)
			["close"] => Close
			["quit"] => Quit
			["free-port"] => FreePort
			["relay"] => Relay
			["relay", "--port", value] => {
				$options = { ..$options, port: PortFlag(U16.from_str(value) ? |_| Usage) }
				Relay
			}
			_ => return Err(Usage)
		}
		Ok({ port: $options.port, wait_millis: $options.wait_millis, devices: $options.devices, action })
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| {
		if options.action == FreePort {
			return print_free_port!()
		}
		port = match options.port {
			PortFlag(number) => number
			PortFromEnv =>
				match Env.var_str!("ROCCO_BRIDGE").map_ok(U16.from_str) {
					Ok(Ok(number)) => number
					_ => return fail!("give --port or set ROCCO_BRIDGE")
				}
		}
		match options.action {
			Relay =>
				match Relay.run!(port) {
					Ok({}) => Ok({})
					Err(ListenFailed(why)) => fail!("the Relay cannot listen on 127.0.0.1:${port.to_str()}: ${why}")
					Err(AcceptFailed(why)) => fail!("the Relay cannot accept a connection: ${why}")
				}

			_ =>
				match ops!(options) {
					Ok(ops) => send_ops!({ port, wait_millis: options.wait_millis, ops })
					Err(CannotRead(why)) => fail!(why)
				}
		}
	}
}

Action : [Hello, Step(Driver.Step), Scene, Stats, Tell({ port : Str, text : [Message(Str), File(Str)] }), Screenshot(Str), Close, Quit, FreePort, Relay]

# --name=value is the same as --name value, as argparse reads it.
split_equals : List(Str) -> List(Str)
split_equals = |args|
	List.join(
		args.map(
			|arg|
				if arg.starts_with("--") {
					match arg.split_first("=") {
						Ok({ before, after }) => [before, after]
						Err(NotFound) => [arg]
					}
				} else {
					[arg]
				},
		),
	)

parse_step : List(Str) -> Try(Driver.Step, [Usage])
parse_step = |flags| {
	var $count = Unset
	var $held = []
	var $tap = []
	var $mouse = Still
	var $pad = []
	var $gamepads = PadFlags
	var $pointer = NoPointer
	var $pointer_extra = []
	var $text = ""
	var $paste = NoPaste
	var $choice = NoChoice
	var $rest = flags
	while !$rest.is_empty() {
		match $rest {
			["--held", key, .. as more] => {
				$held = $held.append(key)
				$rest = more
			}
			["--tap", key, .. as more] => {
				$tap = $tap.append(key)
				$rest = more
			}
			["--mouse", value, .. as more] => {
				(dx, dy) = pair(value, F64.from_str)?
				$mouse = Moved({ dx, dy })
				$rest = more
			}
			["--slot", value, .. as more] => {
				slot = I64.from_str(value) ? |_| Usage
				$pad = $pad.append({ key: "slot", value: JsonValue.Int(slot) })
				$rest = more
			}
			["--held-button", button, .. as more] => {
				$pad = add_to_list($pad, { key: "held", item: button })
				$rest = more
			}
			["--tap-button", button, .. as more] => {
				$pad = add_to_list($pad, { key: "tap", item: button })
				$rest = more
			}
			["--left-stick", value, .. as more] => {
				$pad = $pad.append({ key: "left_stick", value: number_pair(value)? })
				$rest = more
			}
			["--right-stick", value, .. as more] => {
				$pad = $pad.append({ key: "right_stick", value: number_pair(value)? })
				$rest = more
			}
			["--left-trigger", value, .. as more] => {
				$pad = $pad.append({ key: "left_trigger", value: number_value(value)? })
				$rest = more
			}
			["--right-trigger", value, .. as more] => {
				$pad = $pad.append({ key: "right_trigger", value: number_value(value)? })
				$rest = more
			}
			["--gamepads", value, .. as more] => {
				pads = JsonValue.parse(value) ? |_| Usage
				$gamepads = Gamepads(pads.items() ? |_| Usage)
				$rest = more
			}
			["--pointer", value, .. as more] => {
				(x, y) = pair(value, F64.from_str)?
				$pointer = At([{ key: "x", value: JsonValue.Float(x) }, { key: "y", value: JsonValue.Float(y) }])
				$rest = more
			}
			["--outside", .. as more] => {
				$pointer_extra = $pointer_extra.append({ key: "inside", value: JsonValue.Bool(Bool.False) })
				$rest = more
			}
			["--held-mouse", button, .. as more] => {
				$pointer_extra = add_to_list($pointer_extra, { key: "held", item: button })
				$rest = more
			}
			["--tap-mouse", button, .. as more] => {
				$pointer_extra = add_to_list($pointer_extra, { key: "tap", item: button })
				$rest = more
			}
			["--wheel", value, .. as more] => {
				(dx, dy) = pair(value, F64.from_str)?
				$pointer_extra = $pointer_extra.append({ key: "wheel", value: JsonValue.Array([JsonValue.Float(dx), JsonValue.Float(dy)]) })
				$rest = more
			}
			["--text", value, .. as more] => {
				$text = value
				$rest = more
			}
			["--paste", value, .. as more] => {
				$paste = Paste(value)
				$rest = more
			}
			["--chosen", path, .. as more] if $choice == NoChoice => {
				$choice = Chosen(path)
				$rest = more
			}
			["--cancelled", .. as more] if $choice == NoChoice => {
				$choice = Cancelled
				$rest = more
			}
			["--not-available", why, .. as more] if $choice == NoChoice => {
				$choice = NotAvailable(why)
				$rest = more
			}
			[word, .. as more] if $count == Unset and !word.starts_with("-") => {
				$count = Count(U64.from_str(word) ? |_| Usage)
				$rest = more
			}
			_ => return Err(Usage)
		}
	}
	pointer = match $pointer {
		At(position) => Pointer(JsonValue.Object(List.join([position, in_pointer_order($pointer_extra)])))
		NoPointer => if ($pointer_extra.is_empty()) OutsideWindow else return Err(Usage)
	}
	gamepads = match $gamepads {
		Gamepads(pads) => pads
		PadFlags => if ($pad.is_empty()) [] else [JsonValue.Object(in_pad_order($pad))]
	}
	count = match $count {
		Count(number) => number
		Unset => 1
	}
	Ok({ count, held: $held, tap: $tap, mouse: $mouse, gamepads, pointer, text: $text, paste: $paste, choice: $choice })
}

Member : { key : Str, value : JsonValue }

# A repeated button flag adds to one list member.
add_to_list : List(Member), { key : Str, item : Str } -> List(Member)
add_to_list = |members, { key, item }| match members.find_first_index(|member| member.key == key) {
	Ok(index) => members.update(index, |member| { key, value: JsonValue.Array((member.value.items() ?? []).append(JsonValue.String(item))) }) ?? members
	Err(NotFound) => members.append({ key, value: JsonValue.Array([JsonValue.String(item)]) })
}

# The fields go in the order guide/bridge.md lists them, whatever the order of
# the flags. A repeated flag keeps its last value.
in_order : List(Member), List(Str) -> List(Member)
in_order = |members, keys| List.join(keys.map(|key| members.find_last(|member| member.key == key).map_ok(|member| [member]) ?? []))

in_pad_order : List(Member) -> List(Member)
in_pad_order = |members| in_order(members, ["slot", "held", "tap", "left_stick", "right_stick", "left_trigger", "right_trigger"])

in_pointer_order : List(Member) -> List(Member)
in_pointer_order = |members| in_order(members, ["inside", "held", "tap", "wheel"])

pair : Str, (Str -> Try(a, _)) -> Try((a, a), [Usage])
pair = |text, read| match text.split_on(",") {
	[first, second] => Ok((read(first.trim()) ? |_| Usage, read(second.trim()) ? |_| Usage))
	_ => Err(Usage)
}

# A whole number stays an Int, and any other number is a Float.
number_value : Str -> Try(JsonValue, [Usage])
number_value = |text| {
	trimmed = text.trim()
	match I64.from_str(trimmed) {
		Ok(whole) => Ok(JsonValue.Int(whole))
		Err(_) => Ok(JsonValue.Float(F64.from_str(trimmed) ? |_| Usage))
	}
}

number_pair : Str -> Try(JsonValue, [Usage])
number_pair = |text| {
	(first, second) = pair(text, number_value)?
	Ok(JsonValue.Array([first, second]))
}

ops! : Bridge.Options => Try(List(Driver.Op), [CannotRead(Str)])
ops! = |options| {
	op : Driver.Op
	op = match options.action {
		Hello => Hello({ devices: options.devices })
		Step(step) => Step(step)
		Scene => Scene
		Stats => Stats
		Close => Close
		Quit => Quit
		Tell({ port, text: Message(message) }) => Tell({ port, message })
		Tell({ port, text: File(path) }) => {
			bytes = Path.read_bytes!(path_of(path)) ? |_| CannotRead("cannot read ${path}")
			Tell({ port, message: Str.from_utf8(bytes) ? |_| CannotRead("${path} is not UTF-8") })
		}
		# The host writes the file from the game's folder, so the path is made
		# absolute against the Driver's working directory.
		Screenshot(path) => {
			absolute = Path.absolute!(path_of(path)) ? |_| CannotRead("cannot make ${path} absolute")
			Screenshot(absolute.to_str() ? |_| CannotRead("${path} is not text"))
		}
		FreePort | Relay => crash "Bridge.ops!: run! serves free-port and relay itself"
	}
	Ok(with_hello(options.devices, op))
}

# With --devices the hello goes first on the same connection, since devices
# last only while the Driver stays connected.
with_hello : [DevicesOff, DevicesOn], Driver.Op -> List(Driver.Op)
with_hello = |devices, op| match (devices, op) {
	(DevicesOn, Hello(_)) | (DevicesOff, _) => [op]
	(DevicesOn, _) => [Hello({ devices: DevicesOn }), op]
}

send_ops! : { port : U16, wait_millis : U64, ops : List(Driver.Op) } => Try({}, [Exit(I32)])
send_ops! = |{ port, wait_millis, ops }| {
	cannot_talk! = |why| fail!("cannot talk to the host on 127.0.0.1:${port.to_str()}: ${why}")
	bridge = match Driver.connect!(BridgeIo.io, { port, wait_millis }) {
		Ok(connected) => connected
		Err(ConnectFailed(why)) => return cannot_talk!(why)
		Err(GaveUp(why)) => return cannot_talk!(why)
	}
	var $last = ""
	for op in ops {
		match Driver.send!(bridge, op) {
			Ok(reply) => {
				$last = reply.line
			}
			Err(Refused(reply)) => {
				Stdout.line!(reply.line) ?? {}
				return Err(Exit(1))
			}
			Err(HostClosed) => {
				return cannot_talk!("the host closed the connection before it replied")
			}
			Err(problem) => {
				return cannot_talk!(Str.inspect(problem))
			}
		}
	}
	Stdout.line!($last) ?? {}
	Ok({})
}

# Another process can take the port before the game opens it. That is rare
# enough for scripts and CI.
print_free_port! : () => Try({}, [Exit(I32)])
print_free_port! = || {
	match Tcp.listen!("127.0.0.1", 0, Duration.seconds(5)) {
		Ok(listener) =>
			match listener.local_port!() {
				Ok(port) => {
					Stdout.line!(port.to_str()) ?? {}
					Ok({})
				}
				Err(problem) => fail!("cannot read the free port: ${Str.inspect(problem)}")
			}

		Err(problem) => fail!("cannot find a free port: ${Str.inspect(problem)}")
	}
}

fail! : Str => Try({}, [Exit(I32)])
fail! = |why| {
	Stderr.line!("bridge: ${why}") ?? {}
	Err(Exit(2))
}

path_of : Str -> Path
path_of = |text| Path.from_os_str(OsStr.from_str(text))

# The request lines that parse gives for args, or Usage. A tell from a file
# and a screenshot need effects, so they show as their action.
requests : List(Str) -> Try(List(Str), [Usage])
requests = |args| {
	options = Bridge.parse(args)?
	op : Driver.Op
	op = match options.action {
		Hello => Hello({ devices: options.devices })
		Step(step) => Step(step)
		Scene => Scene
		Stats => Stats
		Close => Close
		Quit => Quit
		Tell({ port, text: Message(message) }) => Tell({ port, message })
		other => return Ok([Str.inspect(other)])
	}
	Ok(with_hello(options.devices, op).map(|each| Driver.request_of(each).to_compact_str()))
}

## A step sends each held and tapped key and the mouse movement.
expect requests(["--port", "7878", "step", "30", "--held", "W", "--held", "A", "--tap", "Space", "--mouse", "4,0.5"]) == Ok(["{\"op\":\"step\",\"n\":30,\"held\":[\"W\",\"A\"],\"tap\":[\"Space\"],\"mouse\":[4.0,0.5]}"])

## The pad flags build one pad, in the order the guide lists its fields.
expect {
	args = ["step", "2", "--right-trigger", "1", "--slot", "2", "--held-button", "South", "--held-button", "DpadUp", "--tap-button", "Start", "--left-stick", "0.5,-0.25", "--right-stick", "0,1", "--left-trigger", "0.75"]
	pad = "{\"slot\":2,\"held\":[\"South\",\"DpadUp\"],\"tap\":[\"Start\"],\"left_stick\":[0.5,-0.25],\"right_stick\":[0,1],\"left_trigger\":0.75,\"right_trigger\":1}"
	requests(args) == Ok(["{\"op\":\"step\",\"n\":2,\"gamepads\":[${pad}]}"])
}

## --gamepads sends the whole list as it is, in place of the pad flags.
expect requests(["step", "--gamepads", "[{\"held\":[\"East\"]},{\"slot\":3}]", "--slot", "1"]) == Ok(["{\"op\":\"step\",\"n\":1,\"gamepads\":[{\"held\":[\"East\"]},{\"slot\":3}]}"])

## One flag answers the folder dialog.
expect requests(["step", "--chosen", "/a b"]) == Ok(["{\"op\":\"step\",\"n\":1,\"choice\":{\"Chosen\":\"/a b\"}}"])
expect requests(["step", "--cancelled"]) == Ok(["{\"op\":\"step\",\"n\":1,\"choice\":\"Cancelled\"}"])
expect requests(["step", "--not-available", "no portal"]) == Ok(["{\"op\":\"step\",\"n\":1,\"choice\":{\"NotAvailable\":\"no portal\"}}"])
expect requests(["step", "--cancelled", "--chosen", "/a"]) == Err(Usage)

## --text and --paste take any text, spaces included.
expect requests(["step", "--text", "a b", "--paste=c=d"]) == Ok(["{\"op\":\"step\",\"n\":1,\"text\":\"a b\",\"paste\":\"c=d\"}"])

## A step with no pad flag sends no gamepads.
expect requests(["step", "--held", "W"]) == Ok(["{\"op\":\"step\",\"n\":1,\"held\":[\"W\"]}"])

## The pointer flags build one pointer, and --outside sends inside false.
expect {
	actual = [
		requests(["step", "--pointer", "884,36", "--tap-mouse", "Left", "--wheel", "0,-1"]),
		requests(["step", "--pointer=1,2", "--outside", "--held-mouse", "Right"]),
	]
	actual == [Ok(["{\"op\":\"step\",\"n\":1,\"pointer\":{\"x\":884.0,\"y\":36.0,\"tap\":[\"Left\"],\"wheel\":[0.0,-1.0]}}"]), Ok(["{\"op\":\"step\",\"n\":1,\"pointer\":{\"x\":1.0,\"y\":2.0,\"inside\":false,\"held\":[\"Right\"]}}"])]
}

## The other pointer flags need --pointer.
expect [["step", "--tap-mouse", "Left"], ["step", "--outside"], ["step", "--wheel", "0,1"]].map(requests) == [Err(Usage), Err(Usage), Err(Usage)]

## --devices says hello first, and only once on hello.
expect [requests(["--devices", "step", "5"]), requests(["--devices", "hello"])] == [Ok(["{\"op\":\"hello\",\"devices\":true}", "{\"op\":\"step\",\"n\":5}"]), Ok(["{\"op\":\"hello\",\"devices\":true}"])]

## tell sends the message, or names the file to read.
expect [requests(["tell", "town", "hi"]), requests(["tell", "town", "--file", "msg.txt"])] == [Ok(["{\"op\":\"tell\",\"port\":\"town\",\"msg\":\"hi\"}"]), Ok(["Tell({ port: \"town\", text: File(\"msg.txt\") })"])]

## tell needs a message or a file, and not both.
expect [["tell", "town"], ["tell", "town", "hi", "--file", "msg.txt"]].map(requests) == [Err(Usage), Err(Usage)]

## The port, the wait and the relay port parse, and a bad one is Usage.
expect {
	actual = [["--port", "7878", "--wait", "1.5", "quit"], ["relay", "--port", "9000"], ["--port", "70000", "quit"], ["--wait", "-1", "quit"], ["hello", "--port", "1"], ["jump"]].map(
		|args| Bridge.parse(args).map_ok(|options| { port: options.port, wait_millis: options.wait_millis, action: options.action }),
	)
	actual == [Ok({ port: PortFlag(7878), wait_millis: 1500, action: Quit }), Ok({ port: PortFlag(9000), wait_millis: 0, action: Relay }), Err(Usage), Err(Usage), Err(Usage), Err(Usage)]
}

expect requests(["stats"]) == Ok(["{\"op\":\"stats\"}"])

## `close` asks the window to close, as its button does.
expect requests(["close"]) == Ok(["{\"op\":\"close\"}"])
