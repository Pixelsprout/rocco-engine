import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import pf.Path
import pf.Random
import pf.Signal
import pf.Stderr
import pf.Stdout
import pf.System
import pf.Tcp
import io.BridgeIo
import lib.JsonValue
import GameBuild
import RocVersion
import RunnerState
import Target

Runner := [].{
	usage =
		\\usage: roc scripts/tools.roc runner [<project> [<prefab>]]
		\\       roc scripts/tools.roc runner --no-editor
		\\
		\\Starts the Runner and the Editor. The Runner builds, starts and stops the
		\\game of the Editor's Project, and ends with the Editor. The Editor gets
		\\<project> and <prefab>. Build it first with roc scripts/build.roc editor.
		\\
		\\  --no-editor  Start no Editor. Print {"port":...,"token":...}, and end
		\\               when the first client that gave the token leaves.
		\\
		\\docs/guides/runner.md gives the requests. Ctrl+C ends the Editor and the game too.
		\\
		\\Exit status: 0 when the Editor or the client left, 1 when the Editor
		\\failed, 2 on a usage error or when the Runner could not start.

	Options : [WithEditor(List(Str)), NoEditor]

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		["--no-editor"] => Ok(NoEditor)
		[] | [_] | [_, _] if !args.any(|arg| arg.starts_with("-")) => Ok(WithEditor(args))
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match serve!(options) {
		Ok({}) => Ok({})
		Err(EditorFailed(why)) => {
			Stderr.line!("runner: the Editor failed: ${why}") ?? {}
			Err(Exit(1))
		}
		Err(Refused(why)) => {
			Stderr.line!("runner: ${why}") ?? {}
			Err(Exit(2))
		}
		Err(other) => {
			Stderr.line!("runner: ${Str.inspect(other)}") ?? {}
			Err(Exit(2))
		}
	}
}

# The Editor's host reads these two. The game must not get them, because it
# could then build and start programs.
address_variable : Str
address_variable = "ROCCO_RUNNER"

token_variable : Str
token_variable = "ROCCO_RUNNER_TOKEN"

# basic-cli has no wait on several sockets, and a zero timeout never returns
# bytes that are waiting.
poll_wait : Duration
poll_wait = Duration.millis(1)

# The wait for a client while nothing builds or runs.
idle_wait : Duration
idle_wait = Duration.millis(20)

# A client that reads nothing for this long is gone.
client_timeout : Duration
client_timeout = Duration.seconds(10)

# The most lines of one socket and chunks of the child in one turn, so a game
# that prints all the time does not hold up a request. A chunk is often one line.
turn_limit : U64
turn_limit = 256

# basic-cli kills a child that is this far ahead of its reader.
pending_limit : U64
pending_limit = 256 * 1024 * 1024

# A step reply can hold many Commands.
bridge_line_limit : U64
bridge_line_limit = 256 * 1024 * 1024

Host : {
	state : RunnerState,
	target : Target,
	listener : Tcp.Listener,
	clients : Dict(U64, Tcp.Connection),
	next_id : U64,
	child : [NoChild, Child(Cmd.Child)],
	bridge : { driver : Socket, observer : Socket, port : U16 },
	editor : [NoEditor, Editor(Cmd.Child)],
	phase : [Serving, Finished(Cmd.ExitStatus)],
}

Socket : [Closed, Open(Tcp.Connection)]

serve! : Runner.Options => Try({}, _)
serve! = |options| {
	target = Target.native!() ? |UnsupportedMachine| Refused("This machine has no rocco target.")
	if !(Path.utf8("platform/main.roc").is_file!() ?? Bool.False) {
		return Err(Refused("Run from the repository root."))
	}
	requests : List(Signal.Request)
	requests = match System.target!().os() {
		Linux(linux) => [Interrupt, Terminate(linux.unix())]
		MacOS(macos) => [Interrupt, Terminate(macos.unix())]
		Windows(_) => [Interrupt]
	}
	Signal.catch!(requests)?
	token = "${Random.seed_u64!()?.to_str()}-${Random.seed_u64!()?.to_str()}"
	listener = Tcp.listen!("127.0.0.1", 0, Duration.seconds(5))?
	port = listener.local_port!()?
	editor = match options {
		WithEditor(args) => Editor(start_editor!(target, { args, port, token })?)
		NoEditor => {
			Stdout.line!(JsonValue.Object([{ key: "port", value: Int(port.to_i64()) }, { key: "token", value: String(token) }]).to_compact_str())?
			NoEditor
		}
	}
	var $host = {
		state: RunnerState.start({ token, ends: if (options == NoEditor) WithClient else WithEditor }),
		target,
		listener,
		clients: Dict.empty(),
		next_id: 0,
		child: NoChild,
		bridge: no_bridge,
		editor,
		phase: Serving,
	}
	while $host.phase == Serving and Signal.poll!().is_empty() {
		$host = take_turn!($host)
	}
	_ended = end_child!($host)
	match ($host.editor, $host.phase) {
		(Editor(child), Serving) => {
			child.close!() ?? {}
			Ok({})
		}
		(_, Finished(Exited(0))) | (NoEditor, _) => Ok({})
		(_, Finished(status)) => Err(EditorFailed(Str.inspect(status)))
	}
}

start_editor! : Target, { args : List(Str), port : U16, token : Str } => Try(Cmd.Child, _)
start_editor! = |target, { args, port, token }| {
	# Cmd resolves a relative program against a cwd that differs by OS.
	program = Env.cwd!()?.join("editor").join("app").join("editor${target.exe}")
	if !(program.is_file!() ?? Bool.False) {
		return Err(Refused("${program.display()} does not exist. Run roc scripts/build.roc editor first."))
	}
	command = Cmd.new(program.to_os_str())
		.args(args.map(OsStr.from_str))
		.env(OsStr.from_str(address_variable), OsStr.from_str("127.0.0.1:${port.to_str()}"))
		.env(OsStr.from_str(token_variable), OsStr.from_str(token))
	# On Windows, a Restart of the Editor goes on in a new process. Only the
	# pipes that it inherits tell the Runner that it still runs.
	match target.extra_inputs {
		WindowsImportLibs => command.stdout(Pipe).stderr(Pipe).spawn!()
		_ => command.spawn!()
	}
}

take_turn! : Host => Host
take_turn! = |host| {
	var $host = host
	for id in host.clients.keys() {
		$host = read_client!($host, id)
	}
	$host = read_bridge!($host)
	$host = read_child!($host)
	$host = watch_editor!($host)
	$host = accept_client!($host)
	tell!($host, TurnBegan)
}

# Gives the state one Event, and does its Actions before the next one.
tell! : Host, RunnerState.Event => Host
tell! = |host, event| {
	{ state, actions } = host.state.update(event)
	var $host = { ..host, state }
	for action in actions {
		$host = act!($host, action)
	}
	$host
}

act! : Host, RunnerState.Action => Host
act! = |host, action| match action {
	Send({ id, lines }) =>
		match host.clients.get(id) {
			Ok(client) =>
				match client.write_utf8!("${Str.join_with(lines, "\n")}\n") {
					Ok({}) => host
					Err(_) => leave!(host, id)
				}
			Err(KeyNotFound) => host
		}
	Close(id) => { ..host, clients: host.clients.remove(id) }
	Open(folder) => tell!(host, Opened(find_project!(folder)))
	Plan(folder) => tell!(host, Planned(plan!(host.target, folder)))
	Build({ run, .. }) => {
		command = Cmd.new(OsStr.from_str(run.program)).args(run.args.map(OsStr.from_str)).cwd(Path.utf8(run.cwd))
		match spawn!(command) {
			Ok(child) => { ..host, child: Child(child) }
			Err(why) => tell!(host, NotStarted(why))
		}
	}
	StartGame(folder) =>
		match start_game!(host.target, folder) {
			Ok({ child, port }) => tell!({ ..host, child: Child(child), bridge: { ..no_bridge, port } }, Started(child.pid()))
			Err(why) => tell!(host, NotStarted(why))
		}
	Kill => end_child!(host)
	DialDriver =>
		match dial!(host.bridge.port) {
			Open(socket) => tell!({ ..host, bridge: { ..host.bridge, driver: Open(socket), observer: Closed } }, DriverOpened)
			Closed => host
		}
	DialObserver =>
		match dial!(host.bridge.port) {
			Open(socket) => tell!({ ..host, bridge: { ..host.bridge, observer: Open(socket) } }, ObserverOpened)
			Closed => host
		}
	# The next read of a closed socket reports it.
	TellDriver(lines) => {
		write_lines!(host.bridge.driver, lines)
		host
	}
	TellObserver(lines) => {
		write_lines!(host.bridge.observer, lines)
		host
	}
	Finish => { ..host, phase: Finished(Exited(0)) }
}

no_bridge : { driver : Socket, observer : Socket, port : U16 }
no_bridge = { driver: Closed, observer: Closed, port: 0 }

# close! kills the processes that the child started too, and waits for it.
end_child! : Host => Host
end_child! = |host| {
	match host.child {
		Child(child) => child.close!() ?? {}
		NoChild => {}
	}
	{ ..host, child: NoChild, bridge: no_bridge }
}

leave! : Host, U64 => Host
leave! = |host, id| tell!({ ..host, clients: host.clients.remove(id) }, Left(id))

accept_client! : Host => Host
accept_client! = |host| {
	wait = match host.child {
		NoChild => idle_wait
		Child(_) => poll_wait
	}
	match host.listener.accept!({ accept_timeout: After(wait), io_timeout: client_timeout }) {
		Ok(client) => {
			id = host.next_id
			tell!({ ..host, clients: host.clients.insert(id, client), next_id: id + 1 }, Accepted(id))
		}
		Err(_) => host
	}
}

# The lines that wait, and if the far end left after them.
Heard : { lines : List(Str), far_end : [Here, Gone] }

read_lines! : Tcp.Connection => Heard
read_lines! = |socket| {
	var $lines = []
	while $lines.len() < turn_limit {
		match socket.with_timeout(poll_wait).read_line!() {
			Ok(line) => {
				$lines = $lines.append(line)
			}
			Err(TcpErr(TimedOut)) | Err(Interrupted) => break
			Err(_) => {
				return { lines: $lines, far_end: Gone }
			}
		}
	}
	{ lines: $lines, far_end: Here }
}

read_client! : Host, U64 => Host
read_client! = |host, id| match host.clients.get(id) {
	Ok(client) => {
		{ lines, far_end } = read_lines!(client)
		after = tell_each!(host, lines.map(|line| Said({ id, line })))
		if (far_end == Gone and after.clients.contains(id)) leave!(after, id) else after
	}
	Err(KeyNotFound) => host
}

read_bridge! : Host => Host
read_bridge! = |host| {
	after = match host.bridge.observer {
		Open(socket) => {
			{ lines, far_end } = read_lines!(socket)
			told = tell_each!(host, lines.map(|line| ObserverSaid(line)))
			if (far_end == Gone) tell!({ ..told, bridge: { ..told.bridge, observer: Closed } }, ObserverLeft) else told
		}
		Closed => host
	}
	match after.bridge.driver {
		Open(socket) => {
			{ lines, far_end } = read_lines!(socket)
			told = tell_each!(after, lines.map(|line| DriverSaid(line)))
			if (far_end == Gone) tell!({ ..told, bridge: { ..told.bridge, driver: Closed } }, DriverLeft) else told
		}
		Closed => after
	}
}

tell_each! : Host, List(RunnerState.Event) => Host
tell_each! = |host, events| {
	var $host = host
	for event in events {
		$host = tell!($host, event)
	}
	$host
}

read_child! : Host => Host
read_child! = |host| match host.child {
	NoChild => host
	Child(child) => {
		var $host = host
		for _chunk in (0.U64).until(turn_limit) {
			match child.read!(Duration.zero) {
				Ok(Stdout(bytes)) => {
					$host = tell!($host, Printed({ stream: Out, bytes }))
				}
				Ok(Stderr(bytes)) => {
					$host = tell!($host, Printed({ stream: Err, bytes }))
				}
				Err(EndOfInput) => {
					return match child.poll!() {
						Ok(Running) => $host
						Ok(Finished({ status, .. })) => tell!({ ..$host, child: NoChild, bridge: no_bridge }, Ended(status_of(status)))
						Err(problem) => tell!({ ..$host, child: NoChild, bridge: no_bridge }, Ended(Problem(Str.inspect(problem))))
					}
				}
				Err(_) => break
			}
		}
		$host
	}
}

status_of : Cmd.ExitStatus -> RunnerState.Status
status_of = |status| match status {
	Exited(code) => Exited(code)
	Signaled(signal) => Signaled(signal)
}

watch_editor! : Host => Host
watch_editor! = |host| match host.editor {
	NoEditor => host
	Editor(child) => {
		pass_on!(child)
		match child.poll!() {
			Ok(Running) => host
			Ok(Finished({ status, .. })) => { ..tell!(host, EditorEnded), phase: Finished(status) }
			Err(_) => { ..tell!(host, EditorEnded), phase: Finished(Exited(1)) }
		}
	}
}

# Only the Editor on Windows has pipes.
pass_on! : Cmd.Child => {}
pass_on! = |child| match child.read!(Duration.zero) {
	Ok(Stdout(bytes)) => Stdout.write_bytes!(bytes) ?? {}
	Ok(Stderr(bytes)) => Stderr.write_bytes!(bytes) ?? {}
	Err(_) => {}
}

find_project! : Str => Try(Str, Str)
find_project! = |folder| match Path.absolute!(Path.utf8(folder)) {
	Ok(path) if path.is_dir!() ?? Bool.False => Ok(path.display())
	_ => Err("there is no folder at ${folder}")
}

plan! : Target, Str => Try(RunnerState.Plan, Str)
plan! = |target, folder| {
	steps = GameBuild.steps!(target, game_in(folder)) ? |Failed(why)| why
	source = Path.utf8(folder).join("main.roc").read_utf8!() ? |problem| "main.roc cannot be read: ${Str.inspect(problem)}"
	Ok({ needs: RocVersion.needed(source), installed: RocVersion.installed!(), steps })
}

game_in : Str -> GameBuild.Game
game_in = |folder| { dir: folder, name: Path.utf8(folder).filename().map_ok(Path.display) ?? "game" }

start_game! : Target, Str => Try({ child : Cmd.Child, port : U16 }, Str)
start_game! = |target, folder| {
	port = (BridgeIo.checks.free_port!)() ? |NoFreePort(why)| why
	path = Path.utf8(folder)
	command = Cmd.new(path.join("${game_in(folder).name}${target.exe}").to_os_str()).cwd(path)
	child = spawn!(command.env("ROCCO_BRIDGE", OsStr.from_str(port.to_str())))?
	Ok({ child, port })
}

spawn! : Cmd.Command => Try(Cmd.Child, Str)
spawn! = |command|
	command
		.clear_envs()
		.envs(without_runner(Env.dict!()))
		.stdin(Null)
		.stdout(Pipe)
		.stderr(Pipe)
		.pending_limit(pending_limit)
		.manage_tree(Bool.True)
		.spawn!()
		.map_err(
			|problem| match problem {
				CmdErr(why) => why.to_str()
				Interrupted => "a signal stopped it"
			},
		)

without_runner : List((OsStr, OsStr)) -> List((OsStr, OsStr))
without_runner = |variables| variables.drop_if(|(name, _)| [address_variable, token_variable].contains(name.display()))

dial! : U16 => Socket
dial! = |port| match Tcp.connect!("127.0.0.1", port, { connect_timeout: Duration.millis(20), io_timeout: Duration.seconds(5) }) {
	Ok(socket) => Open(socket.with_line_limit(bridge_line_limit))
	Err(_) => Closed
}

write_lines! : Socket, List(Str) => {}
write_lines! = |socket, lines| match socket {
	Open(connection) => connection.write_utf8!("${Str.join_with(lines, "\n")}\n") ?? {}
	Closed => {}
}

## The Runner takes a Project and a Prefab for the Editor, or no Editor.
expect [[], ["examples/village"], ["examples/village", "prefab/village"], ["--no-editor"], ["--headless"], ["a", "b", "c"]].map(Runner.parse) == [Ok(WithEditor([])), Ok(WithEditor(["examples/village"])), Ok(WithEditor(["examples/village", "prefab/village"])), Ok(NoEditor), Err(Usage), Err(Usage)]

## A game cannot reach the Runner that started it.
expect {
	variables = [("PATH", "/bin"), ("ROCCO_RUNNER", "127.0.0.1:1"), ("ROCCO_RUNNER_TOKEN", "1-2"), ("ROCCO_STORE", "s")].map(|(name, value)| (OsStr.from_str(name), OsStr.from_str(value)))
	without_runner(variables).map(|(name, _)| name.display()) == ["PATH", "ROCCO_STORE"]
}
