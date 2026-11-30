import pf.Cmd
import pf.Duration
import pf.Env
import pf.Http
import pf.OsStr
import pf.Path
import pf.Random
import pf.Sleep
import pf.Stderr
import pf.Stdout
import pf.Tcp
import pf.Url
import pf.Utc
import lib.JsonValue
import lib.Serve
import ServeIo
import ws.Base64
import ws.Client

PageShot := [].{
	usage =
		\\usage: roc scripts/tools.roc page-shot <page dir> <out.png> [seconds]
		\\
		\\Serves a web build, opens it in a Chrome window and saves a screenshot.
		\\It starts the game when the page loads, past any Click to play button.
		\\It prints the page's console, presses a key once and prints the state
		\\of miniaudio's AudioContext before and after the key press. The key
		\\press is a user gesture, so it must start the audio.
		\\
		\\  seconds   how long the page runs before the key press (default 8)
		\\
		\\Build the page first with roc scripts/build.roc web <game>. Headless
		\\Chrome on macOS stops requestAnimationFrame after one frame, so this
		\\opens a window. CHROME overrides the Chrome program. CHROME_FLAGS adds
		\\Chrome switches, such as --disable-gpu to see the message a browser
		\\with no WebGPU adapter shows.
		\\
		\\Exit status: 1 when the page threw an exception, the screenshot failed
		\\or Chrome could not be driven, 2 for a usage error.

	Options : { page : Str, out : Str, seconds : U64 }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		[page, out] if !page.starts_with("-") => Ok({ page, out, seconds: 8 })
		[page, out, seconds] if !page.starts_with("-") => Ok({ page, out, seconds: U64.from_str(seconds) ? |_| Usage })
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match shoot!(options) {
		Ok(Passed) => Ok({})
		Ok(PageFailed) => Err(Exit(1))
		Err(Failed(why)) => {
			Stderr.line!("page-shot: ${why}") ?? {}
			Err(Exit(1))
		}
	}
}

default_chrome : Str
default_chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

# A covered Chrome window stops requestAnimationFrame and timers without the
# last three switches, and the page then never draws.
chrome_switches : List(Str)
chrome_switches = [
	"--remote-debugging-port=0",
	"--no-first-run",
	"--no-default-browser-check",
	"--force-color-profile=srgb",
	"--window-size=1400,900",
	"--disable-background-timer-throttling",
	"--disable-renderer-backgrounding",
	"--disable-backgrounding-occluded-windows",
]

# basic-cli has no wait on several sockets, and a zero timeout never returns
# bytes that are waiting, so each read of the DevTools socket waits 1 ms.
poll_wait : Duration
poll_wait = Duration.millis(1)

reply_wait_millis : U64
reply_wait_millis = 30_000

port_wait_millis : U64
port_wait_millis = 10_000

key_press_wait_millis : U64
key_press_wait_millis = 1_000

viewport_width : I64
viewport_width = 1280

viewport_height : I64
viewport_height = 720

# Prints every WebGPU validation error, whatever callback the page installs.
webgpu_errors_script : Str
webgpu_errors_script =
	\\if (window.GPUAdapter) {
	\\	const request = GPUAdapter.prototype.requestDevice;
	\\	GPUAdapter.prototype.requestDevice = async function (...args) {
	\\		const device = await request.apply(this, args);
	\\		device.addEventListener("uncapturederror", (e) => console.error("webgpu: " + e.error.message));
	\\		return device;
	\\	};
	\\}

# A start call is no user gesture, so the AudioContext stays suspended until
# the key press.
start_script : Str
start_script = "window.addEventListener(\"load\", () => { if (window.rocco_start) rocco_start(); });"

audio_state_expression : Str
audio_state_expression = "window.miniaudio ? miniaudio.devices.filter((d) => d && d.webaudio).map((d) => d.webaudio.state).join(',') : 'no miniaudio'"

# The peak sample that miniaudio's output node wrote over half a second.
audio_peak_expression : Str
audio_peak_expression =
	\\new Promise((resolve) => {
	\\	const device = window.miniaudio && miniaudio.devices.find((d) => d && d.webaudio && d.scriptNode);
	\\	if (!device) { resolve("no output node"); return; }
	\\	const analyser = device.webaudio.createAnalyser();
	\\	device.scriptNode.connect(analyser);
	\\	const samples = new Float32Array(analyser.fftSize);
	\\	let peak = 0;
	\\	const timer = setInterval(() => {
	\\		analyser.getFloatTimeDomainData(samples);
	\\		for (const s of samples) peak = Math.max(peak, Math.abs(s));
	\\	}, 20);
	\\	setTimeout(() => { clearInterval(timer); resolve(peak.toFixed(4)); }, 500);
	\\})

# A DevTools message: the reply to a command, a line to print, or an
# exception, which also fails the run.
Event : [Reply({ id : U64, reply : JsonValue }), Print(Str), Exception(Str), Skip]

Link : { tcp : Tcp.Connection, seed : U64 }

Session : { conn : Client.Conn(Link, [LinkFailed(Str)]), server : Serve.Server(Tcp.Listener, Tcp.Connection), next_id : U64, failed : Bool }

Stepped : { session : Session, reply : [Got({ id : U64, reply : JsonValue }), Nothing] }

transport : Client.Transport(Link, [LinkFailed(Str)])
transport = {
	write_bytes!: |link, bytes| match link.tcp.write_bytes!(bytes) {
		Ok({}) => Ok(link)
		Err(problem) => Err(LinkFailed(Str.inspect(problem)))
	},
	read_up_to!: |link, size| match link.tcp.read_up_to!(size) {
		Ok(bytes) => Ok((link, Data(bytes)))
		Err(EndOfInput) => Ok((link, End))
		Err(TcpErr(TimedOut)) | Err(Interrupted) => Ok((link, TimedOut))
		Err(problem) => Err(LinkFailed(Str.inspect(problem)))
	},
	random_bytes!: |link, count| {
		drawn = random_bytes({ seed: link.seed, count })
		Ok(({ ..link, seed: drawn.seed }, drawn.bytes))
	},
}

# The masks only need to differ between frames, so a xorshift on one OS seed
# is enough.
random_bytes : { seed : U64, count : U64 } -> { seed : U64, bytes : List(U8) }
random_bytes = |{ seed, count }| {
	var $state = if (seed == 0) 0x9E3779B97F4A7C15 else seed
	var $bytes = []
	while $bytes.len() < count {
		$state = $state.bitwise_xor($state.shl_wrap(13))
		$state = $state.bitwise_xor($state.shr_zf_wrap(7))
		$state = $state.bitwise_xor($state.shl_wrap(17))
		$bytes = $bytes.append($state.shr_zf_wrap(24).to_u8_wrap())
	}
	{ seed: $state, bytes: $bytes }
}

now_millis! : () => U64
now_millis! = || Utc.now!().to_millis_since_epoch().to_u64_wrap()

shoot! : PageShot.Options => Try([Passed, PageFailed], [Failed(Str)])
shoot! = |options| {
	match Path.utf8(options.page).is_dir!() {
		Ok(Bool.True) => {}
		_ => return Err(Failed("${options.page} is not a folder"))
	}
	out = absolute!(options.out)?
	server = Serve.start!(ServeIo.io, { dir: options.page, port: 0 }) ? |ListenFailed(why)| Failed("cannot serve ${options.page}: ${why}")
	profile = Env.create_temp_dir_with_prefix!("page-shot-") ? |problem| Failed("cannot make a Chrome profile folder: ${Str.inspect(problem)}")
	program = Env.var_str!("CHROME") ?? default_chrome
	flags = (Env.var_str!("CHROME_FLAGS") ?? "").split_on(" ").drop_if(Str.is_empty)
	args = List.join([["--user-data-dir=${profile.display()}"], chrome_switches, flags, ["about:blank"]])
	chrome = match Cmd.new(OsStr.from_str(program)).args(args.map(OsStr.from_str)).stdin(Null).stdout(Null).stderr(Null).spawn!() {
		Ok(child) => child
		Err(problem) => {
			profile.delete_all!() ?? {}
			return Err(Failed("cannot start ${program}: ${Str.inspect(problem)}"))
		}
	}
	page_url = "http://127.0.0.1:${Serve.port(server).to_str()}/index.html"
	result = drive!({ chrome, profile, server, page_url, out, seconds: options.seconds })
	chrome.close!() ?? {}
	profile.delete_all!() ?? {}
	result
}

absolute! : Str => Try(Str, [Failed(Str)])
absolute! = |path|
	if path.starts_with("/") {
		Ok(path)
	} else {
		cwd = Env.cwd!() ? |_| Failed("cannot read the working folder")
		Ok("${cwd.display()}/${path}")
	}

drive! : { chrome : Cmd.Child, profile : Path, server : Serve.Server(Tcp.Listener, Tcp.Connection), page_url : Str, out : Str, seconds : U64 } => Try([Passed, PageFailed], [Failed(Str)])
drive! = |{ chrome, profile, server, page_url, out, seconds }| {
	port = wait_for_port!(chrome, profile)?
	url = Url.parse("http://127.0.0.1:${port.to_str()}/json") ? |problem| Failed("bad DevTools url: ${Str.inspect(problem)}")
	target_list = Http.get_utf8!(url, {}) ? |problem| Failed("cannot list Chrome's targets: ${Str.inspect(problem)}")
	socket_url = page_socket_url(target_list) ? |NoPage| Failed("Chrome has no page target")
	tcp = Tcp.connect!("127.0.0.1", port, { connect_timeout: Duration.seconds(5), io_timeout: Duration.seconds(5) }) ? |problem| Failed("cannot reach the DevTools port: ${Str.inspect(problem)}")
	seed = Random.seed_u64!() ? |_| Failed("the OS gave no random seed")
	opened = Client.open!(transport, { tcp, seed }, { url: socket_url }) ? |problem| Failed("the DevTools socket refused the upgrade: ${Str.inspect(problem)}")
	conn = opened.conn.map_link(|link| { ..link, tcp: link.tcp.with_timeout(poll_wait) })
	var $session = { conn, server, next_id: 0, failed: Bool.False }
	for method in ["Runtime.enable", "Log.enable", "Page.enable"] {
		$session = call!($session, { method, params: object([]) })?.session
	}
	metrics = object([("width", JsonValue.Int(viewport_width)), ("height", JsonValue.Int(viewport_height)), ("deviceScaleFactor", JsonValue.Int(1)), ("mobile", JsonValue.Bool(Bool.False))])
	$session = call!($session, { method: "Emulation.setDeviceMetricsOverride", params: metrics })?.session
	for source in [webgpu_errors_script, start_script] {
		$session = call!($session, { method: "Page.addScriptToEvaluateOnNewDocument", params: object([("source", JsonValue.String(source))]) })?.session
	}
	$session = call!($session, { method: "Page.navigate", params: object([("url", JsonValue.String(page_url))]) })?.session
	$session = wait!($session, seconds * 1000)?
	title = evaluate!($session, "document.title")?
	Stdout.line!("title: ${title.text}") ?? {}
	before = evaluate!(title.session, audio_state_expression)?
	Stdout.line!("audio before the key press: ${before.text}") ?? {}
	$session = before.session
	for type in ["keyDown", "keyUp"] {
		key = object([("type", JsonValue.String(type)), ("key", JsonValue.String("x")), ("code", JsonValue.String("KeyX")), ("windowsVirtualKeyCode", JsonValue.Int(88))])
		$session = call!($session, { method: "Input.dispatchKeyEvent", params: key })?.session
	}
	$session = wait!($session, key_press_wait_millis)?
	after = evaluate!($session, audio_state_expression)?
	Stdout.line!("audio after the key press: ${after.text}") ?? {}
	peak = evaluate!(after.session, audio_peak_expression)?
	Stdout.line!("audio peak: ${peak.text}") ?? {}
	clip = object([("x", JsonValue.Int(0)), ("y", JsonValue.Int(0)), ("width", JsonValue.Int(viewport_width)), ("height", JsonValue.Int(viewport_height)), ("scale", JsonValue.Int(1))])
	shot = call!(peak.session, { method: "Page.captureScreenshot", params: object([("format", JsonValue.String("png")), ("clip", clip)]) })?
	saved = match screenshot_png(shot.reply) {
		Ok(png) =>
			match Path.utf8(out).write_bytes!(png) {
				Ok({}) => {
					Stdout.line!("saved ${out}") ?? {}
					Bool.True
				}

				Err(problem) => {
					Stdout.line!("screenshot failed: cannot write ${out}: ${Str.inspect(problem)}") ?? {}
					Bool.False
				}
			}

		Err(NoData(error)) => {
			Stdout.line!("screenshot failed: ${error}") ?? {}
			Bool.False
		}
	}
	_ = shot.session.conn.close!(1000, "")
	if (saved and !shot.session.failed) Ok(Passed) else Ok(PageFailed)
}

wait_for_port! : Cmd.Child, Path => Try(U16, [Failed(Str)])
wait_for_port! = |chrome, profile| {
	file = Path.utf8("${profile.display()}/DevToolsActivePort")
	deadline = now_millis!() + port_wait_millis
	while now_millis!() < deadline {
		match file.read_utf8!() {
			Ok(text) =>
				match active_port(text) {
					Ok(port) => return Ok(port)
					Err(NotReady) => {}
				}

			Err(_) => {}
		}
		match chrome.poll!() {
			Ok(Running) => {}
			_ => return Err(Failed("Chrome exited before it opened its DevTools port"))
		}
		Sleep.millis!(100) ?? {}
	}
	Err(Failed("Chrome did not open its DevTools port in ${(port_wait_millis // 1000).to_str()} s"))
}

# One round: serve the page, then read one DevTools message, if one came.
step! : Session => Try(Stepped, [Failed(Str)])
step! = |session| {
	server = Serve.poll!(session.server) ? |AcceptFailed(why)| Failed("the page server stopped: ${why}")
	(conn, got) = session.conn.poll!() ? |problem| Failed("the DevTools socket ended: ${Str.inspect(problem)}")
	moved = { ..session, server, conn }
	event = match got {
		Message(Text(text)) => read_message(text)
		Message(Binary(_)) | TimedOut => Skip
	}
	match event {
		Reply(reply) => Ok({ session: moved, reply: Got(reply) })
		Print(line) => {
			Stdout.line!(line) ?? {}
			Ok({ session: moved, reply: Nothing })
		}

		Exception(line) => {
			Stdout.line!(line) ?? {}
			Ok({ session: { ..moved, failed: Bool.True }, reply: Nothing })
		}

		Skip => Ok({ session: moved, reply: Nothing })
	}
}

call! : Session, { method : Str, params : JsonValue } => Try({ session : Session, reply : JsonValue }, [Failed(Str)])
call! = |session, { method, params }| {
	id = session.next_id
	conn = session.conn.send!(Text(request_text({ id, method, params }))) ? |problem| Failed("cannot send ${method}: ${Str.inspect(problem)}")
	var $session = { ..session, conn, next_id: id + 1 }
	deadline = now_millis!() + reply_wait_millis
	while now_millis!() < deadline {
		stepped = step!($session)?
		$session = stepped.session
		match stepped.reply {
			Got(got) if got.id == id => return Ok({ session: $session, reply: got.reply })
			_ => {}
		}
	}
	Err(Failed("Chrome did not answer ${method} in ${(reply_wait_millis // 1000).to_str()} s"))
}

wait! : Session, U64 => Try(Session, [Failed(Str)])
wait! = |session, millis| {
	deadline = now_millis!() + millis
	var $session = session
	while now_millis!() < deadline {
		$session = step!($session)?.session
	}
	Ok($session)
}

# A promise is awaited; any other value comes back as it is.
evaluate! : Session, Str => Try({ session : Session, text : Str }, [Failed(Str)])
evaluate! = |session, expression| {
	params = object([("expression", JsonValue.String(expression)), ("awaitPromise", JsonValue.Bool(Bool.True)), ("returnByValue", JsonValue.Bool(Bool.True))])
	called = call!(session, { method: "Runtime.evaluate", params })?
	Ok({ session: called.session, text: evaluated_text(called.reply) })
}

object : List((Str, JsonValue)) -> JsonValue
object = |pairs| JsonValue.Object(pairs.map(|(key, value)| { key, value }))

request_text : { id : U64, method : Str, params : JsonValue } -> Str
request_text = |{ id, method, params }| object([("id", JsonValue.Int(id.to_i64_wrap())), ("method", JsonValue.String(method)), ("params", params)]).to_compact_str()

# The text that a JavaScript template literal gives for a value.
value_text : JsonValue -> Str
value_text = |value| match value {
	String(text) => text
	Bool(Bool.True) => "true"
	Bool(Bool.False) => "false"
	other => other.to_compact_str()
}

# What `${reply.result?.result?.value}` gives in JavaScript.
evaluated_text : JsonValue -> Str
evaluated_text = |reply| match at(reply, ["result", "result", "value"]) {
	Ok(value) => value_text(value)
	Err(Missing) => "undefined"
}

screenshot_png : JsonValue -> Try(List(U8), [NoData(Str)])
screenshot_png = |reply| {
	error = match reply.get("error") {
		Ok(value) => value.to_compact_str()
		Err(Missing) => "undefined"
	}
	data = at(reply, ["result", "data"]) ? |Missing| NoData(error)
	text = data.text() ? |NotString| NoData(error)
	Base64.decode(text).map_err(|InvalidBase64| NoData("the screenshot is not base64"))
}

at : JsonValue, List(Str) -> Try(JsonValue, [Missing])
at = |value, path| {
	var $value = value
	for key in path {
		$value = $value.get(key)?
	}
	Ok($value)
}

text_at : JsonValue, List(Str) -> Try(Str, [Missing])
text_at = |value, path| {
	found = at(value, path)?
	found.text().map_err(|NotString| Missing)
}

# An argument's value, or its description when the value is missing or null.
console_arg_text : JsonValue -> Str
console_arg_text = |arg| match arg.get("value") {
	Ok(Null) | Err(Missing) => (arg.get("description") ?? JsonValue.String("")).text() ?? ""
	Ok(value) => value_text(value)
}

read_message : Str -> Event
read_message = |text| {
	message = JsonValue.parse(text) ?? JsonValue.Null
	match message.get("id") {
		Ok(Int(id)) => return Reply({ id: id.to_u64_wrap(), reply: message })
		_ => {}
	}
	params = message.get("params") ?? JsonValue.Null
	match text_at(message, ["method"]) {
		Ok("Runtime.consoleAPICalled") => {
			args = (params.get("args") ?? JsonValue.Array([])).items() ?? []
			kind = text_at(params, ["type"]) ?? ""
			Print("console ${kind}: ${Str.join_with(args.map(console_arg_text), " ")}")
		}

		# Chrome reports WebGPU validation errors here, not on the console.
		Ok("Log.entryAdded") => Print("log ${text_at(params, ["entry", "level"]) ?? ""}: ${text_at(params, ["entry", "text"]) ?? ""}")
		Ok("Runtime.exceptionThrown") => {
			details = params.get("exceptionDetails") ?? JsonValue.Null
			Exception("exception: ${text_at(details, ["exception", "description"]) ?? (text_at(details, ["text"]) ?? "")}")
		}

		_ => Skip
	}
}

# Chrome writes DevToolsActivePort as the port, a newline and the browser's
# socket path.
active_port : Str -> Try(U16, [NotReady])
active_port = |text| match text.split_on("\n") {
	[first, _, ..] => U16.from_str(first.trim()).map_err(|_| NotReady)
	_ => Err(NotReady)
}

page_socket_url : Str -> Try(Str, [NoPage])
page_socket_url = |text| {
	target_list = (JsonValue.parse(text) ?? JsonValue.Null).items() ?? []
	page = target_list.find_first(|target| target.get("type") == Ok(JsonValue.String("page"))) ? |_| NoPage
	text_at(page, ["webSocketDebuggerUrl"]).map_err(|Missing| NoPage)
}

## The seconds default to 8.
expect PageShot.parse(["build/web/08-sound", "out.png"]) == Ok({ page: "build/web/08-sound", out: "out.png", seconds: 8 })

expect PageShot.parse(["build/web/08-sound", "out.png", "3"]) == Ok({ page: "build/web/08-sound", out: "out.png", seconds: 3 })

expect PageShot.parse(["build/web/08-sound", "out.png", "soon"]) == Err(Usage)

expect PageShot.parse(["build/web/08-sound"]) == Err(Usage)

## A reply carries its command's id.
expect read_message("{\"id\":4,\"result\":{}}") == Reply({ id: 4, reply: JsonValue.Object([{ key: "id", value: JsonValue.Int(4) }, { key: "result", value: JsonValue.Object([]) }]) })

## A console call prints each argument's value, or its description when it has no value.
expect {
	message = "{\"method\":\"Runtime.consoleAPICalled\",\"params\":{\"type\":\"log\",\"args\":[{\"type\":\"string\",\"value\":\"frame\"},{\"type\":\"number\",\"value\":3},{\"type\":\"object\",\"description\":\"Array(2)\"},{\"type\":\"undefined\"}]}}"
	read_message(message) == Print("console log: frame 3 Array(2) ")
}

## Chrome reports WebGPU validation errors as log entries.
expect read_message("{\"method\":\"Log.entryAdded\",\"params\":{\"entry\":{\"level\":\"warning\",\"text\":\"Invalid Buffer\"}}}") == Print("log warning: Invalid Buffer")

## An exception prints the exception's description, or the details' text.
expect {
	described = "{\"method\":\"Runtime.exceptionThrown\",\"params\":{\"exceptionDetails\":{\"text\":\"Uncaught\",\"exception\":{\"description\":\"TypeError: x is null\"}}}}"
	bare = "{\"method\":\"Runtime.exceptionThrown\",\"params\":{\"exceptionDetails\":{\"text\":\"Uncaught\"}}}"
	[read_message(described), read_message(bare)] == [Exception("exception: TypeError: x is null"), Exception("exception: Uncaught")]
}

expect read_message("{\"method\":\"Page.loadEventFired\",\"params\":{}}") == Skip

## Chrome writes the port on the first line of DevToolsActivePort.
expect active_port("53117\n/devtools/browser/0b1c\n") == Ok(53117)

## A file that Chrome is still writing has no whole first line.
expect [active_port(""), active_port("531")] == [Err(NotReady), Err(NotReady)]

## The DevTools socket of the first page target.
expect {
	target_list = "[{\"type\":\"service_worker\",\"webSocketDebuggerUrl\":\"ws://127.0.0.1:9/devtools/page/A\"},{\"type\":\"page\",\"webSocketDebuggerUrl\":\"ws://127.0.0.1:9/devtools/page/B\"}]"
	page_socket_url(target_list) == Ok("ws://127.0.0.1:9/devtools/page/B")
}

expect page_socket_url("[]") == Err(NoPage)

## A command is one compact JSON object.
expect request_text({ id: 2, method: "Page.navigate", params: object([("url", JsonValue.String("http://127.0.0.1:8000/index.html"))]) }) == "{\"id\":2,\"method\":\"Page.navigate\",\"params\":{\"url\":\"http://127.0.0.1:8000/index.html\"}}"

## An evaluated value prints as JavaScript prints it, and a missing one as undefined.
expect {
	reply = |value| "{\"id\":1,\"result\":{\"result\":{\"type\":\"string\",\"value\":${value}}}}"
	texts = ["\"running\"", "true", "0.5"].map(|value| evaluated_text(JsonValue.parse(reply(value)) ?? JsonValue.Null))
	missing = evaluated_text(JsonValue.parse("{\"id\":1,\"result\":{\"result\":{\"type\":\"undefined\"}}}") ?? JsonValue.Null)
	texts.append(missing) == ["running", "true", "0.5", "undefined"]
}

## A screenshot reply carries the PNG as base64, and a failed one its error.
expect {
	saved = screenshot_png(JsonValue.parse("{\"id\":9,\"result\":{\"data\":\"iVBORw==\"}}") ?? JsonValue.Null)
	refused = screenshot_png(JsonValue.parse("{\"id\":9,\"error\":{\"code\":-32000,\"message\":\"Not attached\"}}") ?? JsonValue.Null)
	saved == Ok([137, 80, 78, 71]) and refused == Err(NoData("{\"code\":-32000,\"message\":\"Not attached\"}"))
}

## Each draw of mask bytes moves the seed on.
expect {
	first = random_bytes({ seed: 1, count: 4 })
	second = random_bytes({ seed: first.seed, count: 4 })
	first.bytes.len() == 4 and first.bytes != second.bytes
}
