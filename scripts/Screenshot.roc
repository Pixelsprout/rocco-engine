import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import pf.Tcp
import io.BridgeIo
import lib.Checks
import lib.Driver
import lib.JsonValue
import WebPage

Screenshot := [].{
	usage =
		\\usage: roc scripts/tools.roc screenshot [--web [--headless]] <game> <out.png> [steps] [-- <arg>...]
		\\
		\\Runs a built game from examples/ with the Bridge, runs [steps] fixed
		\\steps with no Input (default: one second of steps), saves the frame to
		\\out.png and quits the game. ROCCO_* variables pass through to the
		\\game, and ROCCO_BRIDGE picks the Bridge port (default: a free one).
		\\The game gets each <arg> in Config.args.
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

	Options : { page : [Native, Web, Headless], game : Str, out : Str, steps : [StepHz, Steps(U64)], args : List(Str) }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |words| {
		end = words.find_first_index(|word| word == "--") ?? words.len()
		args = words.drop_first(end + 1)
		var $page = Native
		var $rest = words.take_first(end)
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
			[game, out] if !game.starts_with("-") => Ok({ page: $page, game, out, steps: StepHz, args })
			[game, out, steps] if !game.starts_with("-") => Ok({ page: $page, game, out, steps: Steps(U64.from_str(steps) ? |_| Usage), args })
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

Shot : { port : U16, out : Str, folder : Path, steps : [StepHz, Steps(U64)], args : List(Str) }

# Gives the screenshot reply line.
shoot! : Screenshot.Options => Try(Str, [NotBuilt(Str), Failed(Str)])
shoot! = |options| {
	# The host writes the PNG from the game's folder, and the Relay from its own.
	out_path = Path.absolute!(path_of(options.out)) ? |_| Failed("cannot make ${options.out} absolute")
	out = out_path.to_str() ? |_| Failed("${options.out} is not text")
	folder = out_path.parent() ? |_| Failed("${options.out} has no folder")
	Path.create_all!(folder) ? |_| Failed("cannot create the folder of ${options.out}")
	shot = { port: bridge_port!()?, out, folder, steps: options.steps, args: options.args }
	match options.page {
		Native => native!(options.game, shot)
		Web => web!(options.game, { shot, window: Windowed })
		Headless => web!(options.game, { shot, window: Headless })
	}
}

native! : Str, Shot => Try(Str, [NotBuilt(Str), Failed(Str)])
native! = |game, shot| {
	suffix = Checks.binary_suffix!(BridgeIo.checks) ? |TargetFailed(why)| Failed(why)
	# Cmd resolves a relative program against a cwd that differs by OS.
	root = Env.cwd!() ? |_| Failed("cannot read the working directory")
	segments = game.split_on("/")
	dir = segments.fold(root.join("examples"), |path, segment| path.join(segment))
	name = "${segments.last() ?? game}${suffix}"
	binary = dir.join(name)
	if !WebPage.is_file!(binary) {
		return Err(NotBuilt("examples/${game}/${name} is missing. Run roc scripts/build.roc game ${game} first."))
	}
	# The game runs from its own folder, as roc run does, so it finds assets/.
	child = Cmd.new(binary.to_os_str()).args(shot.args.map(OsStr.from_str)).cwd(dir).env("ROCCO_BRIDGE", OsStr.from_str(shot.port.to_str())).spawn!() ? |problem| Failed("cannot start ${name}: ${Str.inspect(problem)}")
	keep_trying! = || match child.poll!() {
		Ok(Running) => KeepTrying
		_ => GiveUp("${name} exited before its Bridge opened")
	}
	reply = take!(WebPage.connect!({ port: shot.port, deadline: NoDeadline, keep_trying! })?, shot)?
	match child.wait!() {
		Ok(output) if output.status == Exited(0) => Ok(reply)
		Ok(output) => Err(Failed("${name} ended with ${Str.inspect(output.status)}"))
		Err(problem) => Err(Failed("cannot wait for ${name}: ${Str.inspect(problem)}"))
	}
}

web! : Str, { shot : Shot, window : [Windowed, Headless] } => Try(Str, [NotBuilt(Str), Failed(Str)])
web! = |game, { shot, window }| WebPage.run!({ game, port: shot.port, folder: shot.folder, window, origin: NewOrigin, args: shot.args, drive!: |bridge| take!(bridge, shot) })

# Runs the steps, saves the frame, quits the game and gives the screenshot
# reply line.
take! : Driver.Bridge(Tcp.Connection), Shot => Try(Str, [Failed(Str)])
take! = |bridge, shot| {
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

bridge_port! : () => Try(U16, [Failed(Str)])
bridge_port! = || match Env.var_str!("ROCCO_BRIDGE") {
	Ok(text) => U16.from_str(text).map_err(|_| Failed("ROCCO_BRIDGE=${text} is not a port"))
	Err(_) => (BridgeIo.checks.free_port!)().map_err(|NoFreePort(why)| Failed("cannot find a free port: ${why}"))
}

path_of : Str -> Path
path_of = |text| Path.from_os_str(OsStr.from_str(text))

## A game and a PNG take one second of steps, natively.
expect Screenshot.parse(["pong", "out.png"]) == Ok({ page: Native, game: "pong", out: "out.png", steps: StepHz, args: [] })

## The words after -- go to the game, whatever they look like.
expect {
	actual = [["forest", "o.png", "2", "--", "--no-shadows", "--"], ["--web", "forest", "o.png", "--", "7"]].map(Screenshot.parse)
	actual == [Ok({ page: Native, game: "forest", out: "o.png", steps: Steps(2), args: ["--no-shadows", "--"] }), Ok({ page: Web, game: "forest", out: "o.png", steps: StepHz, args: ["7"] })]
}

## --web and --headless pick the page, and a step count follows the PNG.
expect {
	actual = [["--web", "pong", "o.png", "60"], ["--web", "--headless", "tutorial/08-sound", "o.png"]].map(Screenshot.parse)
	actual == [Ok({ page: Web, game: "pong", out: "o.png", steps: Steps(60), args: [] }), Ok({ page: Headless, game: "tutorial/08-sound", out: "o.png", steps: StepHz, args: [] })]
}

## --headless needs --web first, and the step count must be a number.
expect [["--headless", "pong", "o.png"], ["--web", "--web", "pong", "o.png"], ["pong", "o.png", "many"], ["pong"]].map(Screenshot.parse) == [Err(Usage), Err(Usage), Err(Usage), Err(Usage)]

## The hello reply gives the step count for one second.
expect [step_hz("{\"ok\":true,\"step_hz\":60,\"game\":\"pong\"}"), step_hz("{\"ok\":true}"), step_hz("{\"ok\":true,\"step_hz\":\"60\"}")] == [Ok(60), Err(NoStepHz), Err(NoStepHz)]

step_hz : Str -> Try(U64, [NoStepHz])
step_hz = |line| match JsonValue.parse(line).map_ok(|value| value.get("step_hz")) {
	Ok(Ok(Int(hz))) if hz > 0 => Ok(hz.to_u64_wrap())
	_ => Err(NoStepHz)
}
