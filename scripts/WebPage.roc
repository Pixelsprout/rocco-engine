import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.System
import pf.Tcp
import io.BridgeIo
import lib.Checks
import lib.Driver
import lib.Text

## Runs a web build in Chrome with its Bridge open, through a Relay and a static
## server. The screenshot and the web part of the Bridge check use it.
WebPage := [].{
	Deadline : [NoDeadline, Deadline(U64)]

	## A browser keeps a page's storage for its profile and its address, port
	## included. `NewOrigin` starts with none. Two runs with one `Origin` share it,
	## and the caller deletes the profile.
	Origin : [NewOrigin, Origin({ profile : Path, http_port : U16 })]

	## Opens the page of `game` with `args` as its Config.args, gives its Bridge to
	## `drive!` and closes Chrome.
	## `drive!` must quit the game before it returns. Chrome's output goes to
	## chrome.log in `folder`, and a failed run prints its console lines. A
	## `Headless` run fails after 180 s.
	##
	## The children end when their last reference goes, so an early return stops
	## them too. manage_tree also stops the app that roc runs as its own child.
	run! : { game : Str, port : U16, folder : Path, window : [Windowed, Headless], origin : Origin, args : List(Str), drive! : Driver.Bridge(Tcp.Connection) => Try(answer, [Failed(Str)]) } => Try(answer, [NotBuilt(Str), Failed(Str)])
	run! = |{ game, port, folder, window, origin, args, drive! }| {
		headless = window == Headless
		page = page_dir(game)
		if !WebPage.is_file!(path_of("${page}/index.wasm")) {
			return Err(NotBuilt("${page}/index.wasm is missing. Run roc scripts/build.roc web ${game} first."))
		}
		chrome = chrome_program!()
		if headless {
			Cmd.new(OsStr.from_str(chrome)).arg("--version").call!() ? |_| Failed("cannot run ${chrome} --version")
		}
		deadline = if (headless) Deadline(now_millis!() + headless_limit_millis) else NoDeadline
		relay = tool!(["bridge", "relay", "--port", port.to_str()]).spawn!() ? |problem| Failed("cannot start the Relay: ${Str.inspect(problem)}")
		server = tool!(["serve", "--port", origin_port(origin), page]).stdout(Pipe).spawn!() ? |problem| Failed("cannot start the server: ${Str.inspect(problem)}")
		http_port = read_serve_port!(server, deadline)?
		profile = match origin {
			NewOrigin => Env.create_temp_dir!() ? |problem| Failed("cannot create a Chrome profile: ${Str.inspect(problem)}")
			Origin(kept) => kept.profile
		}
		log = folder.join("chrome.log")
		size = env_or!("CHROME_WINDOW", if (headless) "960,683" else "960,540")
		switches = chrome_args({
			profile: profile.display(),
			headless,
			window: size,
			extra: env_or!("CHROME_FLAGS", ""),
			url: page_url({ http_port, bridge_port: port, args }),
		})
		browser = Cmd.new(OsStr.from_str(chrome))
			.args(switches.map(OsStr.from_str))
			.stdout(File(log, Truncate, {}))
			.stderr(MergeWithStdout)
			.manage_tree(Bool.True)
			.spawn!() ? |problem| Failed("cannot start ${chrome}: ${Str.inspect(problem)}")
		keep_trying! = || match relay.poll!() {
			Ok(Running) => KeepTrying
			_ => GiveUp("the Relay exited before it opened")
		}
		connected = WebPage.connect!({ port, deadline, keep_trying! })
		finished = match connected {
			Ok(bridge) =>
				match drive!(bridge) {
					# The Relay exits after it forwards the quit reply.
					Ok(answer) => Ok((answer, relay.wait!()))
					Err(Failed(why)) => Err(why)
				}
			Err(Failed(why)) => Err(why)
		}
		_ = browser.close!()
		_ = server.close!()
		_ = relay.close!()
		# Chrome's helper processes can still write to the profile after the main
		# one exits, so a failed removal does not fail the run.
		if origin == NewOrigin {
			_ = Path.delete_all!(profile)
		}
		match finished {
			Ok((answer, Ok(_))) => Ok(answer)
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

	## Dials the Bridge until it answers, `keep_trying!` gives up or the
	## deadline passes.
	connect! : { port : U16, deadline : Deadline, keep_trying! : () => [KeepTrying, GiveUp(Str)] } => Try(Driver.Bridge(Tcp.Connection), [Failed(Str)])
	connect! = |{ port, deadline, keep_trying! }| {
		dial_keep_trying! = || match deadline {
			Deadline(end) if now_millis!() >= end => GiveUp(time_limit_text)
			_ => keep_trying!()
		}
		match Driver.connect!(io_for(deadline), { port, wait_millis: 60_000, keep_trying!: dial_keep_trying! }) {
			Ok(connected) => Ok(connected)
			Err(ConnectFailed(why)) | Err(GaveUp(why)) => Err(Failed("cannot talk to the Bridge on 127.0.0.1:${port.to_str()}: ${why}"))
		}
	}

	is_file! : Path => Bool
	is_file! = |path| match Path.is_file!(path) {
		Ok(answer) => answer
		Err(_) => Bool.False
	}
}

origin_port : WebPage.Origin -> Str
origin_port = |origin| match origin {
	NewOrigin => "0"
	Origin({ http_port, .. }) => http_port.to_str()
}

headless_limit_millis : U64
headless_limit_millis = 180_000

time_limit_text : Str
time_limit_text = "the run took more than ${(headless_limit_millis // 1000).to_str()} s"

# Each read waits only until the deadline, so a page that never answers fails
# the run instead of hanging it.
io_for : WebPage.Deadline -> Driver.Io(Tcp.Connection)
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

read_serve_port! : Cmd.Child, WebPage.Deadline => Try(U16, [Failed(Str)])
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

now_millis! : () => U64
now_millis! = || (BridgeIo.io.now_millis!)()

path_of : Str -> Path
path_of = |text| Path.from_os_str(OsStr.from_str(text))

serve_port : Str -> Try(U16, [NoAddress])
serve_port = |text| {
	{ after, .. } = text.split_first("http://127.0.0.1:") ? |_| NoAddress
	{ before, .. } = after.split_first("/") ? |_| NoAddress
	U16.from_str(before).map_err(|_| NoAddress)
}

## The serve line gives the page's port, and a Windows line end is fine.
expect [serve_port("Serving build/web/pong on http://127.0.0.1:51234/\r\n"), serve_port("Serving x\n")] == [Ok(51234), Err(NoAddress)]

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

## The page's URL holds the game's args, and an & in one does not split it.
expect page_url({ http_port: 9, bridge_port: 7, args: ["--no-shadows", "a=1&b +%"] }) == "http://127.0.0.1:9/index.html?bridge=7&--no-shadows&a=1%26b%20%2B%25"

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
		Checks.prefix_words(extra),
		[url],
	])

console_lines : Str, U64 -> List(Str)
console_lines = |log, count|
	Text.lines(log)
		.keep_if(|line| ["CONSOLE", "ERROR", "WebGPU", "Vulkan"].any(|word| line.contains(word)))
		.take_last(count)

# The page splits its query at each & into the game's args, and rocco_web.c
# skips the bridge word.
page_url : { http_port : U16, bridge_port : U16, args : List(Str) } -> Str
page_url = |{ http_port, bridge_port, args }| {
	query = List.join([["bridge=${bridge_port.to_str()}"], args.map(percent_encoded)])
	"http://127.0.0.1:${http_port.to_str()}/index.html?${Str.join_with(query, "&")}"
}

percent_encoded : Str -> Str
percent_encoded = |text| {
	digits = "0123456789ABCDEF".to_utf8()
	digit = |nibble| digits.get(nibble.to_u64()) ?? '0'
	Str.from_utf8_lossy(
		text.to_utf8().join_map(
			|byte| if ("-._~=".to_utf8().contains(byte) or is_alphanumeric(byte)) [byte] else ['%', digit(byte // 16), digit(byte % 16)],
		),
	)
}

is_alphanumeric : U8 -> Bool
is_alphanumeric = |byte| (byte >= '0' and byte <= '9') or (byte >= 'A' and byte <= 'Z') or (byte >= 'a' and byte <= 'z')

page_dir : Str -> Str
page_dir = |game| "build/web/${game.split_on("/").last() ?? game}"
