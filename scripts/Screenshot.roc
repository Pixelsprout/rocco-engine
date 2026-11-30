import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import pf.System
import pf.Tcp
import lib.Driver
import lib.JsonValue
import BridgeIo
import RunGames

Screenshot := [].{
	usage =
		\\usage: roc scripts/tools.roc screenshot [--web [--headless]] <game> <out.png> [steps]
		\\
		\\Runs a built game from examples/ with the Bridge, runs [steps] fixed
		\\steps with no Input (default: one second of steps), saves the frame to
		\\out.png and quits the game. ROCCO_* variables pass through to the
		\\game, and ROCCO_BRIDGE picks the Bridge port (default: a free one).
		\\
		\\  --web        run the page from roc scripts/build.roc web <game> in
		\\               Chrome, through a Relay and a static server. Chrome's
		\\               output goes to chrome.log beside out.png.
		\\  --headless   run Chrome headless with WebGPU on Vulkan, as the CI web
		\\               job does, in a 960,683 window that gives a 960x540
		\\               page. The run fails after 180 s.
		\\
		\\CHROME names the Chrome program, CHROME_WINDOW the window size
		\\(default: 960,540) and CHROME_FLAGS adds switches. On macOS, headless
		\\Chrome stops requestAnimationFrame, so leave out --headless there. A
		\\failed --web run prints the console lines of chrome.log.
		\\
		\\Exit status: 0 when the PNG is saved, 1 when the run fails, 2 when the
		\\game or the page is not built.

	Options : { page : [Native, Web, Headless], game : Str, out : Str, steps : [StepHz, Steps(U64)] }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| {
		var $page = Native
		var $rest = args
		while Bool.True {
			match $rest {
				["--web", .. as more] if $page == Native => {
					$page = Web
					$rest = more
				}
				["--headless", .. as more] if $page == Web => {
					$page = Headless
					$rest = more
				}
				_ => break
			}
		}
		match $rest {
			[game, out] if !game.starts_with("-") => Ok({ page: $page, game, out, steps: StepHz })
			[game, out, steps] if !game.starts_with("-") => Ok({ page: $page, game, out, steps: Steps(U64.from_str(steps) ? |_| Usage) })
			_ => Err(Usage)
		}
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match shoot!(options) {
		Ok(reply) => {
			Stdout.line!(reply) ?? {}
			Ok({})
		}
		Err(NotBuilt(why)) => {
			Stderr.line!("screenshot: ${why}") ?? {}
			Err(Exit(2))
		}
		Err(Failed(why)) => {
			Stderr.line!("screenshot: ${why}") ?? {}
			Err(Exit(1))
		}
	}
}

Shot : { port : U16, out : Str, folder : Path, steps : [StepHz, Steps(U64)] }

Deadline : [NoDeadline, Deadline(U64)]

headless_limit_millis : U64
headless_limit_millis = 180_000

# Gives the screenshot reply line.
shoot! : Screenshot.Options => Try(Str, [NotBuilt(Str), Failed(Str)])
shoot! = |options| {
	# The host writes the PNG from the game's folder, and the Relay from its own.
	out_path = Path.absolute!(path_of(options.out)) ? |_| Failed("cannot make ${options.out} absolute")
	out = out_path.to_str() ? |_| Failed("${options.out} is not text")
	folder = out_path.parent() ? |_| Failed("${options.out} has no folder")
	Path.create_all!(folder) ? |_| Failed("cannot create the folder of ${options.out}")
	shot = { port: bridge_port!()?, out, folder, steps: options.steps }
	match options.page {
		Native => native!(options.game, shot)
		Web => web!(options.game, { shot, headless: Bool.False })
		Headless => web!(options.game, { shot, headless: Bool.True })
	}
}

native! : Str, Shot => Try(Str, [NotBuilt(Str), Failed(Str)])
native! = |game, shot| {
	target_lines = Cmd.new("roc").args(["scripts/build.roc", "target"]).capture!() ? |_| Failed("roc scripts/build.roc target failed")
	suffix = RunGames.binary_suffix(target_lines) ? |_| Failed("roc scripts/build.roc target gave no suffix")
	# Cmd resolves a relative program against a cwd that differs by OS.
	root = Env.cwd!() ? |_| Failed("cannot read the working directory")
	segments = game.split_on("/")
	dir = segments.fold(root.join("examples"), |path, segment| path.join(segment))
	name = "${segments.last() ?? game}${suffix}"
	binary = dir.join(name)
	if !is_file!(binary) {
		return Err(NotBuilt("examples/${game}/${name} is missing. Run roc scripts/build.roc game ${game} first."))
	}
	# The game runs from its own folder, as roc run does, so it finds assets/.
	child = Cmd.new(binary.to_os_str()).cwd(dir).env("ROCCO_BRIDGE", OsStr.from_str(shot.port.to_str())).spawn!() ? |problem| Failed("cannot start ${name}: ${Str.inspect(problem)}")
	keep_trying! = || match child.poll!() {
		Ok(Running) => KeepTrying
		_ => GiveUp("${name} exited before its Bridge opened")
	}
	reply = drive!(shot, { deadline: NoDeadline, keep_trying! })?
	match child.wait!() {
		Ok(output) if output.status == Exited(0) => Ok(reply)
		Ok(output) => Err(Failed("${name} ended with ${Str.inspect(output.status)}"))
		Err(problem) => Err(Failed("cannot wait for ${name}: ${Str.inspect(problem)}"))
	}
}

# The children end when their last reference goes, so an early return stops
# them too. manage_tree also stops the app that roc runs as its own child.
web! : Str, { shot : Shot, headless : Bool } => Try(Str, [NotBuilt(Str), Failed(Str)])
web! = |game, { shot, headless }| {
	page = page_dir(game)
	if !is_file!(path_of("${page}/index.wasm")) {
		return Err(NotBuilt("${page}/index.wasm is missing. Run roc scripts/build.roc web ${game} first."))
	}
	chrome = chrome_program!()
	if headless {
		Cmd.new(OsStr.from_str(chrome)).arg("--version").call!() ? |_| Failed("cannot run ${chrome} --version")
	}
	deadline = if (headless) Deadline(now_millis!() + headless_limit_millis) else NoDeadline
	relay = tool!(["bridge", "relay", "--port", shot.port.to_str()]).spawn!() ? |problem| Failed("cannot start the Relay: ${Str.inspect(problem)}")
	server = tool!(["serve", "--port", "0", page]).stdout(Pipe).spawn!() ? |problem| Failed("cannot start the server: ${Str.inspect(problem)}")
	http_port = read_serve_port!(server, deadline)?
	profile = Env.create_temp_dir!() ? |problem| Failed("cannot create a Chrome profile: ${Str.inspect(problem)}")
	log = shot.folder.join("chrome.log")
	window = env_or!("CHROME_WINDOW", if (headless) "960,683" else "960,540")
	args = chrome_args({
		profile: profile.display(),
		headless,
		window,
		extra: env_or!("CHROME_FLAGS", ""),
		url: "http://127.0.0.1:${http_port.to_str()}/index.html?bridge=${shot.port.to_str()}",
	})
	browser = Cmd.new(OsStr.from_str(chrome))
		.args(args.map(OsStr.from_str))
		.stdout(File(log, Truncate, {}))
		.stderr(MergeWithStdout)
		.manage_tree(Bool.True)
		.spawn!() ? |problem| Failed("cannot start ${chrome}: ${Str.inspect(problem)}")
	keep_trying! = || match relay.poll!() {
		Ok(Running) => KeepTrying
		_ => GiveUp("the Relay exited before it opened")
	}
	finished = match drive!(shot, { deadline, keep_trying! }) {
		# The Relay exits after it forwards the quit reply.
		Ok(reply) => Ok((reply, relay.wait!()))
		Err(Failed(why)) => Err(why)
	}
	_ = browser.close!()
	_ = server.close!()
	_ = relay.close!()
	# Chrome's helper processes can still write to the profile after the main
	# one exits, so a failed removal does not fail the screenshot.
	_ = Path.delete_all!(profile)
	match finished {
		Ok((reply, Ok(_))) => Ok(reply)
		Ok((_, Err(problem))) => Err(Failed("cannot wait for the Relay: ${Str.inspect(problem)}"))
		Err(why) => {
			text = Str.from_utf8_lossy(Path.read_bytes!(log) ?? [])
			for line in console_lines(text, 60) {
				Stderr.line!(line) ?? {}
			}
			Err(Failed(why))
		}
	}
}

drive! : Shot, { deadline : Deadline, keep_trying! : () => [KeepTrying, GiveUp(Str)] } => Try(Str, [Failed(Str)])
drive! = |shot, { deadline, keep_trying! }| {
	dial_keep_trying! = || match deadline {
		Deadline(end) if now_millis!() >= end => GiveUp(time_limit_text)
		_ => keep_trying!()
	}
	bridge = match Driver.connect!(io_for(deadline), { port: shot.port, wait_millis: 60_000, keep_trying!: dial_keep_trying! }) {
		Ok(connected) => connected
		Err(ConnectFailed(why)) | Err(GaveUp(why)) => return Err(Failed("cannot talk to the Bridge on 127.0.0.1:${shot.port.to_str()}: ${why}"))
	}
	hello = send!(bridge, Hello({}))?
	count = match shot.steps {
		Steps(number) => number
		StepHz => step_hz(hello.line) ? |_| Failed("the hello reply gave no step_hz: ${hello.line}")
	}
	_ = send!(bridge, Step({ count: count }))?
	shot_reply = send!(bridge, Screenshot(shot.out))?
	_ = send!(bridge, Quit)?
	Ok(shot_reply.line)
}

send! : Driver.Bridge(Tcp.Connection), Driver.Op => Try(Driver.Reply, [Failed(Str)])
send! = |bridge, op| Driver.send!(bridge, op).map_err(
	|problem| match problem {
		Refused(reply) => Failed("the host refused: ${reply.line}")
		HostClosed => Failed("the host closed the connection before it replied")
		ReadFailed(why) | WriteFailed(why) => Failed(why)
		BadReply(line) => Failed("the host sent a line that is not JSON: ${line}")
		PathNotAbsolute(path) => Failed("${path} is not absolute")
	},
)

time_limit_text : Str
time_limit_text = "the run took more than ${(headless_limit_millis // 1000).to_str()} s"

# Each read waits only until the deadline, so a page that never answers fails
# the run instead of hanging it.
io_for : Deadline -> Driver.Io(Tcp.Connection)
io_for = |deadline| match deadline {
	NoDeadline => BridgeIo.io
	Deadline(end) => {
		..BridgeIo.io,
		read_line!: |conn| {
			now = now_millis!()
			if now >= end {
				return Err(ReadFailed(time_limit_text))
			}
			match conn.with_timeout(Duration.millis(end - now)).read_line!() {
				Ok(line) => Ok(line)
				Err(EndOfInput) => Err(HostClosed)
				Err(problem) => Err(ReadFailed(if (now_millis!() >= end) time_limit_text else Str.inspect(problem)))
			}
		},
	}
}

read_serve_port! : Cmd.Child, Deadline => Try(U16, [Failed(Str)])
read_serve_port! = |server, deadline| {
	limit = match deadline {
		Deadline(end) => end
		NoDeadline => now_millis!() + 60_000
	}
	var $text = ""
	while now_millis!() < limit {
		match server.read!(Duration.millis(200)) {
			Ok(Stdout(bytes)) => {
				$text = "${$text}${Str.from_utf8_lossy(bytes)}"
				if $text.contains("\n") {
					return serve_port($text).map_err(|_| Failed("the server printed no address: ${$text}"))
				}
			}
			Err(EndOfInput) => {
				return Err(Failed("the server exited before it printed its address"))
			}
			_ => {}
		}
	}
	Err(Failed("the server printed no address in time"))
}

# A subcommand of this app, as its own process.
tool! : List(Str) => Cmd.Command
tool! = |args| Cmd.new("roc").args(List.join([["scripts/tools.roc"], args]).map(OsStr.from_str)).manage_tree(Bool.True)

bridge_port! : () => Try(U16, [Failed(Str)])
bridge_port! = || match Env.var_str!("ROCCO_BRIDGE") {
	Ok(text) => U16.from_str(text).map_err(|_| Failed("ROCCO_BRIDGE=${text} is not a port"))
	Err(_) => free_port!()
}

# Another process can take the port before the game opens it. That is rare
# enough for scripts and CI.
free_port! : () => Try(U16, [Failed(Str)])
free_port! = || {
	listener = Tcp.listen!("127.0.0.1", 0, Duration.seconds(5)) ? |problem| Failed("cannot find a free port: ${Str.inspect(problem)}")
	listener.local_port!().map_err(|problem| Failed("cannot read the free port: ${Str.inspect(problem)}"))
}

chrome_program! : () => Str
chrome_program! = || match Env.var_str!("CHROME") {
	Ok(program) if !program.is_empty() => program
	_ =>
		match System.target!().os() {
			MacOS(_) => "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
			_ => "google-chrome"
		}
}

env_or! : Str, Str => Str
env_or! = |name, fallback| match Env.var_str!(OsStr.from_str(name)) {
	Ok(value) if !value.is_empty() => value
	_ => fallback
}

is_file! : Path => Bool
is_file! = |path| match Path.is_file!(path) {
	Ok(answer) => answer
	Err(_) => Bool.False
}

now_millis! : () => U64
now_millis! = || (BridgeIo.io.now_millis!)()

path_of : Str -> Path
path_of = |text| Path.from_os_str(OsStr.from_str(text))

## A game and a PNG take one second of steps, natively.
expect Screenshot.parse(["pong", "out.png"]) == Ok({ page: Native, game: "pong", out: "out.png", steps: StepHz })

## --web and --headless pick the page, and a step count follows the PNG.
expect {
	actual = [["--web", "pong", "o.png", "60"], ["--web", "--headless", "tutorial/08-sound", "o.png"]].map(Screenshot.parse)
	actual == [Ok({ page: Web, game: "pong", out: "o.png", steps: Steps(60) }), Ok({ page: Headless, game: "tutorial/08-sound", out: "o.png", steps: StepHz })]
}

## --headless needs --web first, and the step count must be a number.
expect [["--headless", "pong", "o.png"], ["--web", "--web", "pong", "o.png"], ["pong", "o.png", "many"], ["pong"]].map(Screenshot.parse) == [Err(Usage), Err(Usage), Err(Usage), Err(Usage)]

## The hello reply gives the step count for one second.
expect [step_hz("{\"ok\":true,\"step_hz\":60,\"game\":\"pong\"}"), step_hz("{\"ok\":true}"), step_hz("{\"ok\":true,\"step_hz\":\"60\"}")] == [Ok(60), Err(NoStepHz), Err(NoStepHz)]

## The serve line gives the page's port, and a Windows line end is fine.
expect [serve_port("Serving build/web/pong on http://127.0.0.1:51234/\r\n"), serve_port("Serving x\n")] == [Ok(51234), Err(NoAddress)]

step_hz : Str -> Try(U64, [NoStepHz])
step_hz = |line| match JsonValue.parse(line).map_ok(|value| value.get("step_hz")) {
	Ok(Ok(Int(hz))) if hz > 0 => Ok(hz.to_u64_wrap())
	_ => Err(NoStepHz)
}

serve_port : Str -> Try(U16, [NoAddress])
serve_port = |text| {
	{ after, .. } = text.split_first("http://127.0.0.1:") ? |_| NoAddress
	{ before, .. } = after.split_first("/") ? |_| NoAddress
	U16.from_str(before).map_err(|_| NoAddress)
}

## A windowed page gets the common switches, the window size, CHROME_FLAGS and the URL last.
expect {
	actual = chrome_args({ profile: "/tmp/p", headless: Bool.False, window: "800,600", extra: " --a  --b\t", url: "http://127.0.0.1:9/index.html?bridge=7" })
	actual == ["--user-data-dir=/tmp/p", "--no-first-run", "--no-default-browser-check", "--force-color-profile=srgb", "--force-device-scale-factor=1", "--window-size=800,600", "--disable-background-timer-throttling", "--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows", "--enable-logging=stderr", "--v=0", "--a", "--b", "http://127.0.0.1:9/index.html?bridge=7"]
}

## A headless page adds the WebGPU on Vulkan switches before CHROME_FLAGS.
expect {
	actual = chrome_args({ profile: "p", headless: Bool.True, window: "960,683", extra: "", url: "u" }).drop_first(11)
	actual == ["--headless=new", "--no-sandbox", "--enable-unsafe-webgpu", "--enable-features=Vulkan", "--use-angle=vulkan", "--disable-vulkan-surface", "u"]
}

## A failed run shows the last console, error, WebGPU and Vulkan lines of chrome.log.
expect console_lines("a\r\n[1:2:INFO:CONSOLE(3)] \"hi\"\r\nnoise\nWebGPU off\nVulkan: none\nx ERROR y\n", 3) == ["WebGPU off", "Vulkan: none", "x ERROR y"]

## tutorial/08-sound builds its page in build/web/08-sound.
expect [page_dir("tutorial/08-sound"), page_dir("pong")] == ["build/web/08-sound", "build/web/pong"]

chrome_args : { profile : Str, headless : Bool, window : Str, extra : Str, url : Str } -> List(Str)
chrome_args = |{ profile, headless, window, extra, url }|
	List.join([
		# A scale factor of 1 gives the native size on a high-dpi screen.
		["--user-data-dir=${profile}", "--no-first-run", "--no-default-browser-check", "--force-color-profile=srgb", "--force-device-scale-factor=1", "--window-size=${window}"],
		# A covered or hidden window stops requestAnimationFrame, and the game
		# with it, without these.
		["--disable-background-timer-throttling", "--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows"],
		# chrome.log then holds the page's console.
		["--enable-logging=stderr", "--v=0"],
		# Ubuntu 24.04 blocks the user namespaces that Chrome's sandbox needs.
		if (headless) ["--headless=new", "--no-sandbox", "--enable-unsafe-webgpu", "--enable-features=Vulkan", "--use-angle=vulkan", "--disable-vulkan-surface"] else [],
		words(extra),
		[url],
	])

words : Str -> List(Str)
words = |text| text.split_on("\t").join_map(|part| part.split_on(" ")).keep_if(|word| !word.is_empty())

console_lines : Str, U64 -> List(Str)
console_lines = |log, count|
	log
		.split_on("\n")
		.map(|line| line.drop_suffix("\r"))
		.keep_if(|line| ["CONSOLE", "ERROR", "WebGPU", "Vulkan"].any(|word| line.contains(word)))
		.take_last(count)

page_dir : Str -> Str
page_dir = |game| "build/web/${game.split_on("/").last() ?? game}"
