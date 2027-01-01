app [main!] {
	lib: "../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	roc: "0.1.0",
}

# PROTOTYPE. Can one basic-cli script serve the Editor, read a
# build as it prints, and talk to a running game? Delete it with the answer.
#
# usage: runner <poll_ms> <game dir> <build words> -- <game words>
# It prints "READY <port> <token>". A client sends the token as its first line,
# then one word a line: ping build start pause play stop crash bye.

import pf.Cmd
import pf.Duration
import pf.Env
import pf.Monotonic
import pf.OsStr
import pf.Path
import pf.Random
import pf.Signal
import pf.Stdout
import pf.System
import pf.Tcp
import lib.JsonValue

# Game is the child, its Bridge port, the Bridge and if steps go out.
Bridge : [NoBridge, Dialling, Open(Tcp.Connection)]

State : {
	client : [NoClient, Greeting(Tcp.Connection), Client(Tcp.Connection)],
	build : [NoBuild, Build(Cmd.Child)],
	game : [NoGame, Game({ child : Cmd.Child, port : U16, bridge : Bridge, playing : Bool, owed : Bool, steps : U64, stopping : Bool })],
	longest : Duration,
	done : Bool,
}

main! : List(OsStr) => Try({}, _)
main! = |raw| {
	words = raw.map(OsStr.display)
	(poll_ms, dir, rest) = match words {
		[poll, folder, .. as more] => (U64.from_str(poll)?, folder, more)
		_ => {
			return Err(Usage)
		}
	}
	cut = rest.find_first_index(|word| word == "--") ?? rest.len()
	jobs = { build: rest.take_first(cut), game: rest.drop_first(cut + 1), dir }
	requests : List(Signal.Request)
	requests = match System.target!().os() {
		Linux(linux) => [Interrupt, Terminate(linux.unix())]
		MacOS(macos) => [Interrupt, Terminate(macos.unix())]
		Windows(_) => [Interrupt]
	}
	Signal.catch!(requests)?
	wait = Duration.millis(poll_ms)
	token = "${Random.seed_u64!()?.to_str()}-${Random.seed_u64!()?.to_str()}"
	listener = Tcp.listen!("127.0.0.1", 0, Duration.seconds(5))?
	Stdout.line!("READY ${listener.local_port!()?.to_str()} ${token}")?
	var $state = { client: NoClient, build: NoBuild, game: NoGame, longest: Duration.zero, done: Bool.False }
	while !$state.done {
		turn = Monotonic.now!()
		if !Signal.poll!().is_empty() {
			break
		}
		$state = serve_client!($state, { listener, token, jobs, wait })
		$state = read_build!($state)
		$state = read_game!($state)
		$state = drive_bridge!($state, wait)
		took = turn.elapsed!()
		if took.to_nanos() > $state.longest.to_nanos() {
			$state = { ..$state, longest: took }
		}
	}
	# close! kills the tree and reaps it, so the script ends after the game.
	match $state.build {
		Build(child) => child.close!() ?? {}
		NoBuild => {}
	}
	match $state.game {
		Game({ child, .. }) => child.close!() ?? {}
		NoGame => {}
	}
	Stdout.line!("BYE")?
	Ok({})
}

serve_client! : State, { listener : Tcp.Listener, token : Str, jobs : Jobs, wait : Duration } => State
serve_client! = |state, { listener, token, jobs, wait }| match state.client {
	NoClient =>
		match listener.accept!({ accept_timeout: After(wait), io_timeout: Duration.seconds(5) }) {
			Ok(conn) => { ..state, client: Greeting(conn) }
			Err(_) => state
		}
	Greeting(conn) =>
		match conn.with_timeout(wait).read_line!() {
			Ok(line) if line == token => {
				tell!(conn, [("event", String("welcome"))])
				{ ..state, client: Client(conn) }
			}
			Ok(_) => {
				tell!(conn, [("event", String("refused"))])
				{ ..state, client: NoClient }
			}
			Err(TcpErr(TimedOut)) => state
			Err(_) => { ..state, client: NoClient }
		}
	Client(conn) =>
		match conn.with_timeout(wait).read_line!() {
			Ok(word) => answer!(state, { conn, word, jobs })
			Err(TcpErr(TimedOut)) | Err(Interrupted) => state
			# The Runner ends with the Editor.
			Err(_) => { ..state, done: Bool.True }
		}
}

Jobs : { build : List(Str), game : List(Str), dir : Str }

answer! : State, { conn : Tcp.Connection, word : Str, jobs : Jobs } => State
answer! = |state, { conn, word, jobs }| {
	before = Monotonic.now!()
	reply! = |value| tell!(conn, [("reply", String(word)), ("value", value), ("took_us", micros(before.elapsed!()))])
	match (word, state.build, state.game) {
		("ping", _, _) => {
			reply!(micros(state.longest))
			{ ..state, longest: Duration.zero }
		}
		("build", NoBuild, _) =>
			match command(jobs.build).spawn!() {
				Ok(child) => {
					reply!(String("pid ${child.pid().to_str()}"))
					{ ..state, build: Build(child) }
				}
				Err(problem) => {
					reply!(String(Str.inspect(problem)))
					state
				}
			}
		("start", _, NoGame) => {
			port = free_port!()
			cmd = command(jobs.game).cwd(Path.from_os_str(OsStr.from_str(jobs.dir))).env("ROCCO_BRIDGE", OsStr.from_str(port.to_str()))
			match cmd.spawn!() {
				Ok(child) => {
					reply!(String("pid ${child.pid().to_str()}"))
					{ ..state, game: Game({ child, port, bridge: Dialling, playing: Bool.True, owed: Bool.False, steps: 0, stopping: Bool.False }) }
				}
				Err(problem) => {
					reply!(String(Str.inspect(problem)))
					state
				}
			}
		}
		("pause", _, Game(game)) => {
			reply!(Int(game.steps.to_i64_wrap()))
			{ ..state, game: Game({ ..game, playing: Bool.False }) }
		}
		("play", _, Game(game)) => {
			reply!(Int(game.steps.to_i64_wrap()))
			{ ..state, game: Game({ ..game, playing: Bool.True }) }
		}
		("stop", _, Game(game)) => {
			# read_game! reports the end.
			game.child.kill!() ?? {}
			reply!(String("killed"))
			{ ..state, game: Game({ ..game, stopping: Bool.True }) }
		}
		("crash", _, _) => crash "the client asked for a crash"
		("bye", _, _) => {
			reply!(String("bye"))
			{ ..state, done: Bool.True }
		}
		_ => {
			reply!(String("not now"))
			state
		}
	}
}

command : List(Str) -> Cmd.Command
command = |words| match words {
	[program, .. as args] => Cmd.new(OsStr.from_str(program)).args(args.map(OsStr.from_str)).stdin(Pipe).stdout(Pipe).stderr(Pipe).manage_tree(Bool.True).pending_limit(256 * 1024 * 1024)
	[] => crash "no command"
}

read_build! : State => State
read_build! = |state| match state.build {
	NoBuild => state
	Build(child) =>
		match drain!(state, { child, from: "build", stopping: Bool.False }) {
			Going => state
			Ended => { ..state, build: NoBuild }
		}
}

read_game! : State => State
read_game! = |state| match state.game {
	NoGame => state
	Game({ child, stopping, .. }) =>
		match drain!(state, { child, from: "game", stopping }) {
			Going => state
			Ended => { ..state, game: NoGame }
		}
}

# Sends each chunk that waits, and the end with its exit status.
drain! : State, { child : Cmd.Child, from : Str, stopping : Bool } => [Going, Ended]
drain! = |state, { child, from, stopping }| {
	# A bound on the chunks of one turn keeps a chatty child from holding up a request.
	var $chunks = 0
	while Bool.True {
		if $chunks == 8 {
			return Going
		}
		$chunks = $chunks + 1
		match child.read!(Duration.zero) {
			Ok(Stdout(bytes)) => to_client!(state, [("event", String("output")), ("from", String(from)), ("stream", String("out")), ("text", String(Str.from_utf8_lossy(bytes)))])
			Ok(Stderr(bytes)) => to_client!(state, [("event", String("output")), ("from", String(from)), ("stream", String("err")), ("text", String(Str.from_utf8_lossy(bytes)))])
			Err(EndOfInput) => break
			Err(_) => {
				return Going
			}
		}
	}
	match child.poll!() {
		Ok(Running) => Going
		Ok(Finished({ status, .. })) => {
			how = if (stopping) "stopped" else if (status == Exited(0)) "ended" else "crashed"
			to_client!(state, [("event", String("end")), ("from", String(from)), ("how", String(how)), ("status", String(Str.inspect(status)))])
			Ended
		}
		Err(problem) => {
			to_client!(state, [("event", String("end")), ("from", String(from)), ("how", String("lost")), ("status", String(Str.inspect(problem)))])
			Ended
		}
	}
}

# One step at a time in Lockstep stands in for the play op, which is not built.
drive_bridge! : State, Duration => State
drive_bridge! = |state, wait| match state.game {
	Game(game) =>
		match game.bridge {
			Dialling =>
				match Tcp.connect!("127.0.0.1", game.port, { connect_timeout: Duration.millis(20), io_timeout: Duration.seconds(5) }) {
					Ok(conn) => {
						conn.write_utf8!("{\"op\":\"hello\"}\n") ?? {}
						to_client!(state, [("event", String("bridge open"))])
						{ ..state, game: Game({ ..game, bridge: Open(conn), owed: Bool.True }) }
					}
					Err(_) => state
				}
			Open(conn) if game.owed =>
				match conn.with_timeout(wait).read_line!() {
					Ok(_) => { ..state, game: Game({ ..game, owed: Bool.False, steps: game.steps + 1 }) }
					Err(TcpErr(TimedOut)) | Err(Interrupted) => state
					Err(_) => { ..state, game: Game({ ..game, bridge: NoBridge }) }
				}
			Open(conn) if game.playing => {
				conn.write_utf8!("{\"op\":\"step\",\"n\":1}\n") ?? {}
				{ ..state, game: Game({ ..game, owed: Bool.True }) }
			}
			_ => state
		}
	NoGame => state
}

to_client! : State, List((Str, JsonValue)) => {}
to_client! = |state, members| match state.client {
	Client(conn) => tell!(conn, members)
	_ => {}
}

tell! : Tcp.Connection, List((Str, JsonValue)) => {}
tell! = |conn, members| {
	line = JsonValue.Object(members.map(|(key, value)| { key, value })).to_compact_str()
	conn.write_utf8!("${line}\n") ?? {}
}

micros : Duration -> JsonValue
micros = |duration| Int((duration.to_nanos() // 1000).to_i64_wrap())

free_port! : () => U16
free_port! = || {
	listener = Tcp.listen!("127.0.0.1", 0, Duration.seconds(5)) ?? crash "no free port"
	listener.local_port!() ?? crash "no free port"
}
