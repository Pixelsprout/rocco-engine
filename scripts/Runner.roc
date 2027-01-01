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

bridge_variable : Str
bridge_variable = "ROCCO_BRIDGE"

# basic-cli has no wait on several sockets, and a zero timeout never returns
# bytes that are waiting.
poll_wait : Duration
poll_wait = Duration.millis(1)

# Nothing builds or runs, so a slower answer saves work.
idle_wait : Duration
idle_wait = Duration.millis(20)

# A client that reads nothing for this long is gone.
client_timeout : Duration
client_timeout = Duration.seconds(10)

# The most bytes of one message of a client, as the host of the Editor has it.
message_limit : U64
message_limit = 4 * 1024 * 1024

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

Session : {
	state : RunnerState,
	target : Target,
	listener : Tcp.Listener,
	clients : Dict(U64, Client),
	next_id : U64,
	child : [NoChild, Child(Cmd.Child)],
	bridge : { driver : Socket, observer : Socket, port : U16 },
	editor : [NoEditor, Editor(Cmd.Child)],
	phase : [Serving, Finished(Cmd.ExitStatus)],
}

Socket : [Closed, Open(Tcp.Connection)]

# next is what the client sends now: a line, or the bytes that a line with #
# and their count said.
Client : { socket : Tcp.Connection, next : [Line, Bytes(U64)] }

serve! : Runner.Options => Try({}, _)
serve! = |options| {
	target = Target.find!() ? |UnsupportedMachine| Refused("This machine has no rocco target.")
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
	var $session = {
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
	while $session.phase == Serving and Signal.poll!().is_empty() {
		$session = take_turn!($session)
	}
	_ended = end_child!($session)
	match ($session.editor, $session.phase) {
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
		WindowsImportLibs => command.stdout(Pipe).stderr(Pipe).pending_limit(pending_limit).spawn!()
		_ => command.spawn!()
	}
}

take_turn! : Session => Session
take_turn! = |session| {
	var $session = session
	for id in session.clients.keys() {
		$session = read_client!($session, id)
	}
	$session = read_bridge!($session)
	$session = read_child!($session)
	$session = watch_editor!($session)
	$session = accept_client!($session)
	tell!($session, TurnBegan)
}

# Gives the state one Event, and does its Actions before the next one.
tell! : Session, RunnerState.Event => Session
tell! = |session, event| {
	{ state, actions } = session.state.update(event)
	var $session = { ..session, state }
	for action in actions {
		$session = act!($session, action)
	}
	$session
}

act! : Session, RunnerState.Action => Session
act! = |session, action| match action {
	Send({ id, lines }) => send!(session, { id, bytes: "${Str.join_with(lines, "\n")}\n".to_utf8() })
	SendBytes({ id, bytes }) => send!(session, { id, bytes: "#${bytes.len().to_str()}\n".to_utf8().concat(bytes) })
	Close(id) => { ..session, clients: session.clients.remove(id) }
	Open(folder) => tell!(session, Opened(find_project!(folder)))
	Plan(folder) => tell!(session, Planned(plan!(session.target, folder)))
	Build({ run, .. }) => {
		command = Cmd.new(OsStr.from_str(run.program)).args(run.args.map(OsStr.from_str)).cwd(Path.utf8(run.cwd))
		match spawn!(command, []) {
			Ok(child) => { ..session, child: Child(child) }
			Err(why) => tell!(session, NotStarted(why))
		}
	}
	StartGame(folder) =>
		match start_game!(session.target, folder) {
			Ok({ child, port }) => tell!({ ..session, child: Child(child), bridge: { ..no_bridge, port } }, Started(child.pid()))
			Err(why) => tell!(session, NotStarted(why))
		}
	Kill => end_child!(session)
	# After a Restart, the Observer of the old game first gives its last lines.
	DialDriver if has_observer(session) => session
	DialDriver =>
		match dial!(session.bridge.port) {
			Open(socket) => tell!({ ..session, bridge: { ..session.bridge, driver: Open(socket), observer: Closed } }, DriverOpened)
			Closed => session
		}
	DialObserver =>
		match dial!(session.bridge.port) {
			Open(socket) => tell!({ ..session, bridge: { ..session.bridge, observer: Open(socket) } }, ObserverOpened)
			Closed => session
		}
	# The next read of a closed socket reports it.
	TellDriver(lines) => {
		write_lines!(session.bridge.driver, lines)
		session
	}
	TellObserver(lines) => {
		write_lines!(session.bridge.observer, lines)
		session
	}
	Finish => { ..session, phase: Finished(Exited(0)) }
}

send! : Session, { id : U64, bytes : List(U8) } => Session
send! = |session, { id, bytes }| match session.clients.get(id) {
	Ok({ socket, .. }) =>
		match socket.write_bytes!(bytes) {
			Ok({}) => session
			Err(_) => leave!(session, id)
		}
	Err(KeyNotFound) => session
}

no_bridge : { driver : Socket, observer : Socket, port : U16 }
no_bridge = { driver: Closed, observer: Closed, port: 0 }

# close! kills the processes that the child started too, and waits for it.
end_child! : Session => Session
end_child! = |session| {
	match session.child {
		Child(child) => child.close!() ?? {}
		NoChild => {}
	}
	{ ..session, child: NoChild, bridge: no_bridge }
}

leave! : Session, U64 => Session
leave! = |session, id| tell!({ ..session, clients: session.clients.remove(id) }, Left(id))

accept_client! : Session => Session
accept_client! = |session| {
	wait = match session.child {
		NoChild => idle_wait
		Child(_) => poll_wait
	}
	match session.listener.accept!({ accept_timeout: After(wait), io_timeout: client_timeout }) {
		Ok(client) => {
			id = session.next_id
			# One more byte for the line end.
			socket = client.with_line_limit(message_limit + 1)
			tell!({ ..session, clients: session.clients.insert(id, { socket, next: Line }), next_id: id + 1 }, Accepted(id))
		}
		Err(_) => session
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

read_client! : Session, U64 => Session
read_client! = |session, id| match session.clients.get(id) {
	Ok(client) => {
		{ events, next, far_end } = read_messages!(id, client)
		after = tell_each!({ ..session, clients: session.clients.insert(id, { ..client, next }) }, events)
		if (far_end == Gone and after.clients.contains(id)) leave!(after, id) else after
	}
	Err(KeyNotFound) => session
}

# A read that runs out of time takes no bytes, so the next turn goes on with next.
read_messages! : U64, Client => { events : List(RunnerState.Event), next : [Line, Bytes(U64)], far_end : [Here, Gone] }
read_messages! = |id, client| {
	socket = client.socket.with_timeout(poll_wait)
	var $events = []
	var $next = client.next
	while $events.len() < turn_limit {
		heard = match $next {
			Bytes(count) => socket.read_exactly!(count).map_ok(|bytes| Message(SaidBytes({ id, bytes })))
			Line => socket.read_line!().map_ok(|line| line_event(id, line))
		}
		match heard {
			Ok(Message(event)) => {
				$events = $events.append(event)
				$next = Line
			}
			Ok(BytesFollow(count)) => {
				$next = Bytes(count)
			}
			Err(TcpErr(TimedOut)) | Err(Interrupted) => break
			Ok(Garbled) | Err(_) => {
				return { events: $events, next: Line, far_end: Gone }
			}
		}
	}
	{ events: $events, next: $next, far_end: Here }
}

# Garbled is a # line with no count that fits, after which no byte has a known
# meaning.
line_event : U64, Str -> [Message(RunnerState.Event), BytesFollow(U64), Garbled]
line_event = |id, line| if line.starts_with("#") {
	match U64.from_str(line.drop_prefix("#")) {
		Ok(count) if count <= message_limit => BytesFollow(count)
		_ => Garbled
	}
} else {
	Message(Said({ id, line }))
}

read_bridge! : Session => Session
read_bridge! = |session| {
	after = match session.bridge.observer {
		Open(socket) => {
			{ lines, far_end } = read_lines!(socket)
			told = tell_each!(session, lines.map(|line| ObserverSaid(line)))
			if (far_end == Gone) tell!({ ..told, bridge: { ..told.bridge, observer: Closed } }, ObserverLeft) else told
		}
		Closed => session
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

tell_each! : Session, List(RunnerState.Event) => Session
tell_each! = |session, events| {
	var $session = session
	for event in events {
		$session = tell!($session, event)
	}
	$session
}

read_child! : Session => Session
read_child! = |session| match session.child {
	NoChild => session
	Child(child) => {
		var $session = session
		for _chunk in (0.U64).until(turn_limit) {
			match child.read!(Duration.zero) {
				Ok(Stdout(bytes)) => {
					$session = tell!($session, Printed({ stream: Out, bytes }))
				}
				Ok(Stderr(bytes)) => {
					$session = tell!($session, Printed({ stream: Err, bytes }))
				}
				Err(EndOfInput) => {
					return match child.poll!() {
						Ok(Running) => $session
						Ok(Finished({ status, .. })) => end_run!($session, status_of(status))
						Err(problem) => end_run!($session, Problem(Str.inspect(problem)))
					}
				}
				Err(_) => break
			}
		}
		$session
	}
}

# The last Commands can still wait in the Observer's socket.
end_run! : Session, RunnerState.Status => Session
end_run! = |session, status| {
	var $session = session
	for _read in (0.U64).until(turn_limit) {
		if !has_observer($session) {
			break
		}
		$session = read_bridge!($session)
	}
	tell!({ ..$session, child: NoChild, bridge: no_bridge }, Ended(status))
}

has_observer : Session -> Bool
has_observer = |session| match session.bridge.observer {
	Open(_) => True
	Closed => False
}

status_of : Cmd.ExitStatus -> RunnerState.Status
status_of = |status| match status {
	Exited(code) => Exited(code)
	Signaled(signal) => Signaled(signal)
}

watch_editor! : Session => Session
watch_editor! = |session| match session.editor {
	NoEditor => session
	Editor(child) => {
		pass_on!(child)
		match child.poll!() {
			Ok(Running) => session
			Ok(Finished({ status, .. })) => { ..tell!(session, EditorEnded), phase: Finished(status) }
			Err(_) => { ..tell!(session, EditorEnded), phase: Finished(Exited(1)) }
		}
	}
}

# Only the Editor on Windows has pipes.
pass_on! : Cmd.Child => {}
pass_on! = |child| {
	for _chunk in (0.U64).until(turn_limit) {
		match child.read!(Duration.zero) {
			Ok(Stdout(bytes)) => Stdout.write_bytes!(bytes) ?? {}
			Ok(Stderr(bytes)) => Stderr.write_bytes!(bytes) ?? {}
			Err(_) => break
		}
	}
}

find_project! : Str => Try(Str, Str)
find_project! = |folder| match Path.absolute!(Path.utf8(folder)) {
	Ok(path) if path.is_dir!() ?? Bool.False => Ok(path.display())
	_ => Err("there is no folder at ${folder}")
}

plan! : Target, Str => Try(RunnerState.Plan, Str)
plan! = |target, folder| {
	steps = GameBuild.plan!(target, game_in(target, folder)) ? |Failed(why)| why
	source = Path.utf8(folder).join("main.roc").read_utf8!() ? |problem| "main.roc cannot be read: ${Str.inspect(problem)}"
	Ok({ needs: RocVersion.needed(source), installed: RocVersion.ask!(), steps })
}

game_in : Target, Str -> GameBuild.Game
game_in = |target, folder| {
	# Path splits a path from a Str only on "/".
	path = match target.extra_inputs {
		WindowsImportLibs => folder.replace_each("\\", "/")
		_ => folder
	}
	{ dir: folder, name: path.split_on("/").drop_if(Str.is_empty).last() ?? "game" }
}

start_game! : Target, Str => Try({ child : Cmd.Child, port : U16 }, Str)
start_game! = |target, folder| {
	port = (BridgeIo.checks.free_port!)() ? |NoFreePort(why)| why
	path = Path.utf8(folder)
	command = Cmd.new(path.join("${game_in(target, folder).name}${target.exe}").to_os_str()).cwd(path)
	child = spawn!(command, [(OsStr.from_str(bridge_variable), OsStr.from_str(port.to_str()))])?
	Ok({ child, port })
}

# The last value of a variable wins, so variables come after the ones of the
# Runner.
spawn! : Cmd.Command, List((OsStr, OsStr)) => Try(Cmd.Child, Str)
spawn! = |command, variables|
	command
		.clear_envs()
		.envs(without_runner(Env.dict!()).concat(variables))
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
without_runner = |variables| variables.drop_if(|(name, _)| [address_variable, token_variable, bridge_variable].contains(name.display()))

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

## A line with # says how many bytes follow. A count over the limit ends the connection.
expect ["{}", "#0", "#4194304", "#4194305", "#", "#x"].map(|line| line_event(1, line)) == [Message(Said({ id: 1, line: "{}" })), BytesFollow(0), BytesFollow(4194304), Garbled, Garbled, Garbled]

## Only Windows separates folders with a backslash too.
expect {
	names = [(MacOS, Arm64, "/g/pong"), (MacOS, Arm64, "/g/pong/"), (Linux, X64, "/g/a\\b"), (Windows, X64, "D:\\g\\pong"), (Windows, X64, "D:\\g/pong\\")].map(|(os, arch, folder)| Target.for_machine({ arch, os }).map_ok(|target| game_in(target, folder).name))
	names == [Ok("pong"), Ok("pong"), Ok("a\\b"), Ok("pong"), Ok("pong")]
}

## A game cannot reach the Runner that started it, and does not take the Bridge
## port of an Editor that someone drives.
expect {
	variables = [("PATH", "/bin"), ("ROCCO_RUNNER", "127.0.0.1:1"), ("ROCCO_RUNNER_TOKEN", "1-2"), ("ROCCO_BRIDGE", "7878"), ("ROCCO_STORE", "s")].map(|(name, value)| (OsStr.from_str(name), OsStr.from_str(value)))
	without_runner(variables).map(|(name, _)| name.display()) == ["PATH", "ROCCO_STORE"]
}
