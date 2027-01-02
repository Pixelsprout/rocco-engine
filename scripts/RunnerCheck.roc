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
import Target

RunnerCheck := [].{
	usage =
		\\usage: roc scripts/tools.roc runner-check
		\\
		\\Drives the Runner as the Editor will. It builds and plays the small game in
		\\scripts/runner-game/, pauses, steps and stops it, and reads its log. It
		\\checks a compiler error, a crash, an end and a Restart of the game. It
		\\checks that a wrong token gets only an error, and that no game stays when
		\\the client leaves or the Runner is killed. It opens a Link from
		\\examples/bridge-echo to the Runner, and replays what came over it in a run
		\\with no Runner. Last it starts the Runner with the Editor and plays the game
		\\from there. After a crash of the game, it moves a node, plays again, pauses
		\\and steps. Then it closes the window of the Editor while the game runs, and no
		\\game stays.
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
	check_link!()?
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

check_link! : () => Try({}, _)
check_link! = || {
	Cmd.new("roc").args(["scripts/build.roc", "game", "bridge-echo"]).call!()?
	runner = start_runner!()?
	address = "127.0.0.1:${runner.port.to_str()}"

	stranger = start_echo!([("ROCCO_RUNNER", address), ("ROCCO_RUNNER_TOKEN", "1-2")])?
	refused = run_echo!(stranger.bridge, { tell: { port: "link", message: "" }, want: 1, link: NoLink })?
	pass!(refused.tells == ["link Failed(Refused(\"the first line must be a hello with the token of this Runner\"))"], "the Runner refuses the Link of an app with a wrong token: ${Str.inspect(refused.tells)}")?
	quit_echo!(stranger)?

	player = start_echo!([("ROCCO_RUNNER", address), ("ROCCO_RUNNER_TOKEN", runner.token)])?
	opened = run_echo!(player.bridge, { tell: { port: "link", message: "" }, want: 3, link: NoLink })?
	pass!(opened.tells == ["link Opened", "heard {\"ok\":true,\"protocol\":1,\"project\":null}", "heard {\"event\":\"state\",\"state\":\"idle\"}"], "an app that the Runner started opens a Link: ${Str.inspect(opened.tells)}")?
	echoed = run_echo!(player.bridge, { tell: { port: "ask", message: "{\"op\":\"echo\",\"text\":\"a\\nb\"}" }, want: 2, link: NoLink })?
	pass!(echoed.tells == ["heard {\"ok\":true}", "heard_bytes [97, 10, 98]"], "a request and its bytes cross the Link: ${Str.inspect(echoed.tells)}")?
	bytes = run_echo!(player.bridge, { tell: { port: "ask_bytes", message: "a\nb" }, want: 1, link: NoLink })?
	pass!(bytes.tells == ["heard {\"ok\":false,\"error\":\"no request of the Runner takes bytes\"}"], "the Runner reads the bytes of the app: ${Str.inspect(bytes.tells)}")?
	runner.child.kill!()?
	_killed = runner.child.wait!()?
	closed = run_echo!(player.bridge, { tell: { port: "echo", message: "bye" }, want: 1, link: NoLink })?
	pass!(closed.tells == ["link Closed"], "the Link closes when the Runner dies: ${Str.inspect(closed.tells)}")?
	quit_echo!(player)?

	runs = [opened, echoed, bytes, closed]
	replay = start_echo!([])?
	_asked = run_echo!(replay.bridge, { tell: { port: "link", message: "" }, want: 0, link: FromRunner(JsonValue.Object([])) })?
	var $tells = []
	for entry in runs.join_map(|run| run.record) {
		$tells = $tells.concat(run_echo!(replay.bridge, { tell: { port: "echo", message: "" }, want: 0, link: FromRunner(entry) })?.tells)
	}
	pass!($tells == runs.join_map(|run| run.tells), "a run with no Runner replays the record of the Link: ${Str.inspect($tells)}")?
	quit_echo!(replay)?

	alone = start_echo!([])?
	no_runner = run_echo!(alone.bridge, { tell: { port: "link", message: "" }, want: 1, link: NoLink })?
	pass!(no_runner.tells == ["link Failed(NoRunner)"], "an app that no Runner started has no Link: ${Str.inspect(no_runner.tells)}")?
	quit_echo!(alone)
}

Echo : { child : Cmd.Child, bridge : Driver.Bridge(Tcp.Connection) }

start_echo! : List((Str, Str)) => Try(Echo, _)
start_echo! = |variables| {
	port = (BridgeIo.checks.free_port!)()?
	target = Target.find!() ? |UnsupportedMachine| CheckFailed("This machine has no rocco target.")
	dir = Env.cwd!()?.join("examples").join("bridge-echo")
	env = [("ROCCO_HEADLESS", "1"), ("ROCCO_BRIDGE", port.to_str())].concat(variables).map(|(name, value)| (OsStr.from_str(name), OsStr.from_str(value)))
	child = Cmd.new(dir.join("bridge-echo${target.exe}").to_os_str()).cwd(dir).envs(env).spawn!()?
	bridge = Driver.connect!(BridgeIo.io, { port, wait_millis: 60000 })?
	_hello = Driver.send!(bridge, Hello({ on_leave: RunEnds }))?
	Ok({ child, bridge })
}

quit_echo! : Echo => Try({}, _)
quit_echo! = |{ child, bridge }| {
	_quit = Driver.send!(bridge, Quit)?
	_ended = child.wait!()?
	Ok({})
}

# Sends one tell, and steps the game until it Told want lines about its Link.
# record has what came over the Link, as the step replies give it. With want at 0,
# it runs the step that gets the tell and link.
run_echo! : Driver.Bridge(Tcp.Connection), { tell : { port : Str, message : Str }, want : U64, link : [NoLink, FromRunner(JsonValue)] } => Try({ tells : List(Str), record : List(JsonValue) }, _)
run_echo! = |bridge, { tell, want, link }| {
	_told = Driver.send!(bridge, Tell(tell))?
	started = Monotonic.now!()
	first = Driver.send!(bridge, Step({ count: 1, link }))?.value
	var $tells = link_tells(first)
	var $record = items_of(first, "link")
	while $tells.len() < want {
		if started.elapsed!() > Duration.seconds(20) {
			return Err(CheckFailed("bridge-echo Told only ${Str.inspect($tells)} in 20 s"))
		}
		Sleep.millis!(2)?
		reply = Driver.send!(bridge, Step({}))?.value
		$tells = $tells.concat(link_tells(reply))
		$record = $record.concat(items_of(reply, "link"))
	}
	Ok({ tells: $tells, record: $record })
}

items_of : JsonValue, Str -> List(JsonValue)
items_of = |value, key| value.get(key).map_ok(|found| found.items() ?? []) ?? []

link_tells : JsonValue -> List(Str)
link_tells = |reply| items_of(reply, "commands").join_map(
	|command| match command.get("Tell") {
		Ok(tell) => {
			text = |key| tell.get(key).map_ok(|found| found.text() ?? "") ?? ""
			if (["link", "heard", "heard_bytes"].contains(text("port"))) ["${text("port")} ${text("msg")}"] else []
		}
		Err(Missing) => []
	},
)

check_editor! : () => Try({}, _)
check_editor! = || {
	prefabs = Path.utf8("${game_dir}/assets/prefabs")
	prefabs.create_all!()?
	room = prefabs.join("room.json")
	room.write_utf8!("{\"rocco_prefab\": 1, \"nodes\": [\n  {\"id\": \"0000000000000011\", \"name\": \"Crate\", \"draw\": {\"mesh\": \"primitive/cube\"}}\n]}\n")?
	write_game!("plan = Crash")?
	port = (BridgeIo.checks.free_port!)()?
	store = Env.cwd!()?.join("build").join("runner-check").join("store").to_os_str()
	child = Cmd.new(find_tools!()?).args(["runner", OsStr.from_str(game_dir), "prefab/room"]).env("ROCCO_BRIDGE", OsStr.from_str(port.to_str())).env("ROCCO_STORE", store).spawn!()?
	editor = Driver.connect!(BridgeIo.io, { port, wait_millis: 60000 })?
	match play_in_editor!(editor, room) {
		Ok({}) => {}
		Err(problem) => {
			_quit = Driver.send!(editor, Quit)
			return Err(problem)
		}
	}
	_close = Driver.send!(editor, Close)?
	pass!(child.wait!()?.status == Exited(0), "the Runner ends with the Editor")?
	started = Monotonic.now!()
	while has_game!()? {
		if started.elapsed!() > Duration.seconds(10) {
			return Err(CheckFailed("the game still runs 10 s after the Editor closed"))
		}
		Sleep.millis!(100)?
	}
	pass!(Bool.True, "no game stays when the window of the Editor closes")
}

# Leaves the game running.
play_in_editor! : Driver.Bridge(Tcp.Connection), Path => Try({}, _)
play_in_editor! = |editor, room| {
	_hello = Driver.send!(editor, Hello({}))?
	_open = wait_text!(editor, "Crate")?
	_linked = wait_ui!(editor, { what: "a Play button that is on", is_there: |ui| has_id(ui, play_button) })?

	press!(editor, ["P"])?
	crashed = wait_text!(editor, "Crashed")?
	pass!(crashed.any(|text| text.contains("the plan is to crash")), "a crash shows in the Editor with the last lines of the log")?

	# The place of the first row of the Tree, and of the first +0.5 in the card.
	click!(editor, { x: 100, y: 188 })?
	_moving = Driver.send!(editor, Step({ tap: ["W"] }))?
	click!(editor, { x: 1183, y: 228 })?
	_edited = wait_text!(editor, "Unsaved")?
	write_game!("plan = Play")?
	press!(editor, ["P"])?
	_running = wait_text!(editor, "Running")?
	saved = room.read_utf8!()?
	pass!(saved.contains("\"pos\": [0.5, 0, 0]"), "after the crash, the Editor moves a node, and Play saves it and runs the game again: ${saved}")?

	press!(editor, ["LeftShift", "P"])?
	before = paused_step(wait_text!(editor, "Paused, step ")?)?
	press!(editor, ["LeftAlt", "P"])?
	_stepped = wait_text!(editor, "Paused, step ${(before + 1).to_str()}")?
	pass!(Bool.True, "Pause and Step of the Editor move the game from ${before.to_str()} by one")?
	press!(editor, ["LeftShift", "P"])?
	_again = wait_text!(editor, "Running")?

	pass!(has_game!()?, "the game runs while the Editor is open")
}

# The id of the Play button in editor/app/PanelId.roc. A button that is off has none.
play_button = 110

has_id : JsonValue, I64 -> Bool
has_id = |value, id| match value {
	Array(items) => items.any(|item| has_id(item, id))
	Object(members) => members.any(|member| (member.key == "id" and member.value == Int(id)) or has_id(member.value, id))
	_ => False
}

# Steps the Editor until one of its texts has this text, and gives all of them.
wait_text! : Driver.Bridge(Tcp.Connection), Str => Try(List(Str), _)
wait_text! = |editor, wanted| Ok(strings(wait_ui!(editor, { what: "\"${wanted}\"", is_there: |ui| strings(ui).any(|text| text.contains(wanted)) })?))

wait_ui! : Driver.Bridge(Tcp.Connection), { what : Str, is_there : JsonValue -> Bool } => Try(JsonValue, _)
wait_ui! = |editor, { what, is_there }| {
	started = Monotonic.now!()
	while Bool.True {
		_stepped = Driver.send!(editor, Step({}))?
		ui = Driver.send!(editor, Scene)?.value.get("scene")?.get("ui")?
		if is_there(ui) {
			return Ok(ui)
		}
		if started.elapsed!() > wait_limit {
			return Err(CheckFailed("the Editor did not show ${what}. It shows: ${Str.join_with(strings(ui), " | ")}"))
		}
		Sleep.millis!(20)?
	}
}

strings : JsonValue -> List(Str)
strings = |value| match value {
	Array(items) => items.join_map(strings)
	Object(members) => members.join_map(
		|member| match member {
			{ key: "str", value: String(text) } => [text]
			_ => strings(member.value)
		},
	)
	_ => []
}

paused_step : List(Str) -> Try(I64, _)
paused_step = |texts| Ok(I64.from_str(texts.keep_oks(|text| text.split_first("Paused, step ")).first()?.after)?)

# Ctrl and these keys. The Editor takes Ctrl on macOS too.
press! : Driver.Bridge(Tcp.Connection), List(Str) => Try({}, _)
press! = |editor, keys| {
	_down = Driver.send!(editor, Step({ held: ["LeftControl"].concat(keys.drop_last(1)), tap: keys.take_last(1) }))?
	_up = Driver.send!(editor, Step({}))?
	Ok({})
}

# An app sees the Panels under the pointer one step after it moves there.
click! : Driver.Bridge(Tcp.Connection), { x : I64, y : I64 } => Try({}, _)
click! = |editor, { x, y }| {
	at = |tap| Pointer(JsonValue.Object([{ key: "x", value: Int(x) }, { key: "y", value: Int(y) }, { key: "tap", value: Array(tap.map(|name| JsonValue.String(name))) }]))
	for tap in [[], ["Left"], []] {
		_step = Driver.send!(editor, Step({ pointer: at(tap) }))?
	}
	Ok({})
}

# The Editor does not show the process id of its game.
has_game! : () => Try(Bool, _)
has_game! = || match System.target!().os() {
	Windows(_) => Ok(Cmd.new("tasklist").args(["/NH", "/FO", "CSV", "/FI", "IMAGENAME eq runner-game.exe"]).run!()?.stdout_utf8_lossy().contains("runner-game.exe"))
	_ => {
		# A zombie is gone.
		lines = Cmd.new("ps").args(["-A", "-o", "stat=,args="]).run!()?.stdout_utf8_lossy().split_on("\n")
		Ok(lines.any(|line| line.contains("/${game_dir}/runner-game") and !line.trim().starts_with("Z")))
	}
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
