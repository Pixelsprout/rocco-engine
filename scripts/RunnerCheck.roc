import pf.Cmd
import pf.Duration
import pf.Env
import pf.Monotonic
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stderr
import pf.Stdout
import pf.System
import pf.Tcp
import io.BridgeIo
import lib.Checks
import lib.Driver
import lib.JsonValue

RunnerCheck := [].{
	usage =
		\\usage: roc scripts/tools.roc runner-check
		\\
		\\Drives the Runner as the Editor will. It builds and plays the small game in
		\\scripts/runner-game/, pauses, steps and stops it, and reads its log. It
		\\checks a compiler error, a crash, an end and a Restart of the game. It
		\\checks that a wrong token gets only an error, and that no game stays when
		\\the client leaves or the Runner is killed. Last it starts the Runner with
		\\the Editor and closes the Editor.
		\\
		\\Build the host and the Editor first. It works in build/runner-check/ and
		\\build/runner-game/.
		\\
		\\Exit status: 0 when the check passed, 1 when it failed.

	parse : List(Str) -> Try({}, [Usage])
	parse = |args| if (args.is_empty()) Ok({}) else Err(Usage)

	run! : {} => Try({}, [Exit(I32)])
	run! = |{}| match check!() {
		Ok({}) => {
			Stdout.line!("runner-check: passed") ?? {}
			Ok({})
		}
		Err(problem) => {
			Stderr.line!("FAIL: ${Checks.failure_text(problem)}") ?? {}
			Err(Exit(1))
		}
	}
}

pass! : Bool, Str => Try({}, [CheckFailed(Str)])
pass! = |ok, message| Checks.checker(|line| Stdout.line!(line) ?? {})(ok, message)

# roc runs a script in a child process, so a kill of roc would not reach the
# Runner. The name suits Windows, which runs only an .exe.
tools_binary : Str
tools_binary = "build/runner-check/tools.exe"

game_dir : Str
game_dir = "build/runner-game"

# A cold build on a CI machine takes the longest.
wait_limit : Duration
wait_limit = Duration.seconds(120)

check! : () => Try({}, _)
check! = || {
	for folder in ["build/runner-check", game_dir] {
		Path.utf8(folder).create_all!()?
	}
	Cmd.new("roc").args(["build", "--opt=dev", "--output=./${tools_binary}", "scripts/tools.roc"]).call!()?
	check_token!()?
	check_jobs!()?
	check_kill!()?
	check_editor!()
}

check_token! : () => Try({}, _)
check_token! = || {
	runner = start_runner!()?
	for first_line in ["{\"op\":\"hello\",\"token\":\"1-2\"}", "{\"op\":\"build\"}"] {
		stranger = connect!(runner.port)?
		stranger.write_utf8!("${first_line}\n{\"op\":\"log\"}\n")?
		reply = JsonValue.parse(stranger.read_line!()?)?
		rest = stranger.read_line!()
		pass!(reply.get("ok") == Ok(Bool(False)) and rest.is_err(), "a client that starts with ${first_line} gets one error and no more")?
	}
	# Later checks end a Runner in other ways.
	runner.child.close!()?
	Ok({})
}

check_jobs! : () => Try({}, _)
check_jobs! = || {
	runner = start_runner!()?
	# The connection closes when its last use is over.
	pid = use_client!(join!(runner)?)?
	pass!(runner.child.wait!()?.status == Exited(0), "the Runner ends with its client")?
	expect_gone!(pid, "no game stays when the client leaves")
}

# Does each job once, and leaves a game that plays. Gives its process id.
use_client! : Tcp.Connection => Try(I64, _)
use_client! = |client| {
	write_game!("plan = Play\nbroken = (")?
	client.write_utf8!("{\"op\":\"build\"}\n")?
	broken = read_until!(client, "build_failed")?
	pass!(has_log(broken, "main.roc:"), "a broken main.roc gives the error of the compiler")?

	build!(client, "plan = Play")?
	first = play!(client)?
	ticked = read_lines_until!(client, |line| has_log([line], "tick"))?
	pass!(has_log(first.concat(ticked), "the game runs"), "the log has the lines and the Commands of a playing game")?
	paused_at = ask_steps!(client, { request: "{\"op\":\"pause\"}", state: "paused" })?
	Sleep.millis!(300)?
	stepped_to = ask_steps!(client, { request: "{\"op\":\"step\",\"n\":5}", state: "paused" })?
	pass!(stepped_to == paused_at + 5, "a pause holds the game, and a step of 5 moves it from ${paused_at.to_str()} to ${stepped_to.to_str()}")?
	_played = ask_steps!(client, { request: "{\"op\":\"play\"}", state: "playing" })?
	client.write_utf8!("{\"op\":\"stop\"}\n")?
	_stopped = read_until!(client, "stopped")?
	expect_gone!(pid_in(first)?, "stop ends the game")?

	build!(client, "plan = End")?
	_ending = play!(client)?
	_ended = read_until!(client, "ended")?
	pass!(Bool.True, "a game that quits has ended")?

	build!(client, "plan = Crash")?
	_crashing = play!(client)?
	crashed = read_until!(client, "crashed")?
	pass!(has_log(crashed, "the plan is to crash"), "a crash gives its state and its message")?

	build!(client, "plan = RestartOnce")?
	_restarting = play!(client)?
	restarted = read_until!(client, "playing")?
	pass!(has_log(restarted, "The game restarted."), "the Runner drives a game again after its Restart")?
	client.write_utf8!("{\"op\":\"stop\"}\n")?
	_stopped_again = read_until!(client, "stopped")?
	# Windows cannot replace a program that runs, so this build also shows that
	# the process of the Restart is gone.
	build!(client, "plan = Play")?

	pid_in(play!(client)?)
}

check_kill! : () => Try({}, _)
check_kill! = || {
	runner = start_runner!()?
	client = join!(runner)?
	build!(client, "plan = Play")?
	playing = play!(client)?
	runner.child.kill!()?
	_killed = runner.child.wait!()?
	expect_gone!(pid_in(playing)?, "no game stays when the Runner gets kill -9")
}

check_editor! : () => Try({}, _)
check_editor! = || {
	port = (BridgeIo.checks.free_port!)()?
	child = Cmd.new(find_tools!()?).args(["runner", "examples/prefabs", "prefab/yard"]).env("ROCCO_BRIDGE", OsStr.from_str(port.to_str())).spawn!()?
	editor = Driver.connect!(BridgeIo.io, { port, wait_millis: 60000 })?
	_hello = Driver.send!(editor, Hello({}))?
	_quit = Driver.send!(editor, Quit)?
	pass!(child.wait!()?.status == Exited(0), "the Runner ends with the Editor")
}

Started : { child : Cmd.Child, port : U16, token : Str }

find_tools! : () => Try(OsStr, _)
find_tools! = || Ok(tools_binary.split_on("/").fold(Env.cwd!()?, |path, part| path.join(part)).to_os_str())

start_runner! : () => Try(Started, _)
start_runner! = || {
	# A driven Editor has a ROCCO_BRIDGE of its own, which no game must take.
	child = Cmd.new(find_tools!()?).args(["runner", "--no-editor"]).env("ROCCO_BRIDGE", "1").stdout(Pipe).spawn!()?
	var $printed = []
	while !$printed.contains('\n') {
		match child.read!(Duration.seconds(30))? {
			Stdout(bytes) | Stderr(bytes) => {
				$printed = $printed.concat(bytes)
			}
		}
	}
	ready = JsonValue.parse(Str.from_utf8_lossy($printed))?
	Ok({ child, port: whole_in(ready, "port")?.to_u16_wrap(), token: ready.get("token")?.text()? })
}

connect! : U16 => Try(Tcp.Connection, _)
connect! = |port| Tcp.connect!("127.0.0.1", port, { connect_timeout: Duration.seconds(5), io_timeout: Duration.seconds(10) })

join! : Started => Try(Tcp.Connection, _)
join! = |{ port, token, .. }| {
	client = connect!(port)?
	client.write_utf8!("{\"op\":\"hello\",\"token\":\"${token}\"}\n{\"op\":\"open\",\"project\":\"${game_dir}\"}\n")?
	_idle = read_lines_until!(client, |line| line.get("project").map_ok(|project| project.text().is_ok()) ?? False)?
	_opened = read_until!(client, "idle")?
	Ok(client)
}

write_game! : Str => Try({}, _)
write_game! = |plan| {
	source = Path.utf8("scripts/runner-game/main.roc").read_utf8!()?.replace_each("\r\n", "\n")
	if !source.contains("\nplan = Play\n") {
		return Err(CheckFailed("scripts/runner-game/main.roc has no line plan = Play"))
	}
	Path.utf8("${game_dir}/main.roc").write_utf8!(source.replace_first("\nplan = Play\n", "\n${plan}\n"))
}

build! : Tcp.Connection, Str => Try({}, _)
build! = |client, plan| {
	write_game!(plan)?
	client.write_utf8!("{\"op\":\"build\"}\n")?
	_built = read_until!(client, "built")?
	Ok({})
}

play! : Tcp.Connection => Try(List(JsonValue), _)
play! = |client| {
	client.write_utf8!("{\"op\":\"start\"}\n")?
	read_until!(client, "playing")
}

ask_steps! : Tcp.Connection, { request : Str, state : Str } => Try(I64, _)
ask_steps! = |client, { request, state }| {
	client.write_utf8!("${request}\n")?
	lines = read_until!(client, state)?
	whole_in(lines.last()?, "steps")
}

read_until! : Tcp.Connection, Str => Try(List(JsonValue), _)
read_until! = |client, state| {
	lines = read_lines_until!(client, |line| [state, "crashed", "build_failed"].any(|name| line.get("state") == Ok(String(name))))?
	if (lines.last()?.get("state") == Ok(String(state))) Ok(lines) else Err(CheckFailed("the state ${state} did not come. The Runner gave:\n${Str.join_with(lines.map(JsonValue.to_compact_str), "\n")}"))
}

# The lines up to the first one that is_last takes. A refused request ends it.
read_lines_until! : Tcp.Connection, (JsonValue -> Bool) => Try(List(JsonValue), _)
read_lines_until! = |client, is_last| {
	started = Monotonic.now!()
	var $lines = []
	while started.elapsed!() < wait_limit {
		match client.with_timeout(Duration.seconds(1)).read_line!() {
			Ok(text) => {
				line = JsonValue.parse(text)?
				$lines = $lines.append(line)
				if line.get("ok") == Ok(Bool(False)) {
					return Err(CheckFailed("the Runner refused a request: ${text}"))
				}
				if is_last(line) {
					return Ok($lines)
				}
			}
			Err(TcpErr(TimedOut)) => {}
			Err(problem) => {
				return Err(CheckFailed("the Runner left: ${Str.inspect(problem)}"))
			}
		}
	}
	Err(CheckFailed("the Runner did not give the line in time. It gave:\n${Str.join_with($lines.map(JsonValue.to_compact_str), "\n")}"))
}

has_log : List(JsonValue), Str -> Bool
has_log = |lines, text| lines.any(|line| line.get("event") == Ok(String("log")) and line.to_compact_str().contains(text))

whole_in : JsonValue, Str -> Try(I64, [CheckFailed(Str)])
whole_in = |line, key| match line.get(key) {
	Ok(Int(number)) => Ok(number)
	_ => Err(CheckFailed("${line.to_compact_str()} has no whole number ${key}"))
}

pid_in : List(JsonValue) -> Try(I64, [CheckFailed(Str)])
pid_in = |lines| match lines.find_first(|line| line.get("state") == Ok(String("starting"))) {
	Ok(line) => whole_in(line, "pid")
	Err(NotFound) => Err(CheckFailed("the Runner gave no starting state"))
}

expect_gone! : I64, Str => Try({}, _)
expect_gone! = |pid, message| {
	started = Monotonic.now!()
	while is_running!(pid)? {
		if started.elapsed!() > Duration.seconds(10) {
			return Err(CheckFailed("${message}: process ${pid.to_str()} still runs after 10 s"))
		}
		Sleep.millis!(100)?
	}
	pass!(Bool.True, message)
}

# A zombie is gone. In a container, nothing may collect it.
is_running! : I64 => Try(Bool, _)
is_running! = |pid| match System.target!().os() {
	Linux(_) =>
		match Path.utf8("/proc/${pid.to_str()}/stat").read_utf8!() {
			Ok(stat) => Ok(!(stat.split_last(") ").map_ok(|{ after, .. }| after.starts_with("Z")) ?? False))
			Err(_) => Ok(False)
		}
	MacOS(_) => {
		state = Cmd.new("ps").args(["-o", "stat=", "-p", OsStr.from_str(pid.to_str())]).run!()?.stdout_utf8_lossy().trim()
		Ok(state != "" and !state.starts_with("Z"))
	}
	Windows(_) => Ok(Cmd.new("tasklist").args(["/NH", "/FO", "CSV", "/FI", OsStr.from_str("PID eq ${pid.to_str()}")]).run!()?.stdout_utf8_lossy().contains("\"${pid.to_str()}\""))
}
