import lib.Driver
import lib.JsonValue
import GameBuild
import RocVersion
import RunnerLog

## What the Runner does for each thing that happens, with no effects.
##
## Runner.run! tells it each Event and does the Actions that it gives, in
## order, before it reads anything else. So an Event never comes from a game
## or a build that an Action before it ended.
RunnerState :: State.{
	OutputStream : [Out, Err]

	## Problem is an end that the system gave no status for.
	Status : [Exited(I32), Signaled(I32), Problem(Str)]

	## The answer to Plan: the commands of a build and the two versions of Roc.
	Plan : { needs : RocVersion.Needed, installed : RocVersion.Installed, steps : List(GameBuild.Step) }

	Event : [
		Accepted(U64),
		Said({ id : U64, line : Str }),
		SaidBytes({ id : U64, bytes : List(U8) }),
		Left(U64),
		Opened(Try(Str, Str)),
		Planned(Try(Plan, Str)),
		Started(U32),
		NotStarted(Str),
		Printed({ stream : OutputStream, bytes : List(U8) }),
		Ended(Status),
		DriverOpened,
		DriverSaid(Str),
		DriverLeft,
		ObserverOpened,
		ObserverSaid(Str),
		ObserverLeft,
		TurnBegan,
		EditorEnded,
	]

	## Open answers with Opened, and Plan with Planned. Build and StartGame
	## start the one child, and Kill ends it with its Bridge connections.
	Action : [
		Send({ id : U64, lines : List(Str) }),
		SendBytes({ id : U64, bytes : List(U8) }),
		Close(U64),
		Open(Str),
		Plan(Str),
		Build(GameBuild.Step),
		StartGame(Str),
		Kill,
		DialDriver,
		DialObserver,
		TellDriver(List(Str)),
		TellObserver(List(Str)),
		Finish,
	]

	## With WithEditor, the Runner ends after EditorEnded. With WithClient,
	## it ends when its client leaves.
	start : { token : Str, ends : [WithEditor, WithClient] } -> RunnerState
	start = |{ token, ends }| RunnerState.(
		{
			token,
			ends,
			greeting: [],
			client: NoClient,
			project: NoProject,
			program: NotBuilt,
			work: Idle,
			shown: state_line("idle", []),
			log: new_log,
			partial: no_partial,
		},
	)

	update : RunnerState, Event -> { state : RunnerState, actions : List(Action) }
	update = |RunnerState.(state), event| {
		out = on_event(state, event)
		{ state: RunnerState.(out.state), actions: out.actions }
	}
}

State : {
	token : Str,
	ends : [WithEditor, WithClient],
	greeting : List(U64),
	client : [NoClient, Client(U64)],
	project : [NoProject, Project(Str)],
	program : Program,
	work : Work,
	shown : Str,
	log : RunnerLog,
	partial : Partial,
}

# The version of the requests and lines in docs/guides/runner.md.
protocol : I64
protocol = 1

# Connections that have not given the token yet. One more closes the oldest, so
# a program that connects and says nothing cannot keep the Editor out.
greeting_limit : U64
greeting_limit = 4

log_limit : U64
log_limit = 1024 * 1024

# A longer line goes out in parts.
line_limit : U64
line_limit = 64 * 1024

new_log : RunnerLog
new_log = RunnerLog.empty({ limit: log_limit })

# Ran is a program that has had a run since its build.
Program : [NotBuilt, Built, Ran]

Work : [Idle, Building({ ok_codes : List(I32), left : List(GameBuild.Step) }), Running(Run)]

Run : { want : [Play, Pause], bridge : [Dialling, Talking(Talk)], joins : U64 }

# A run is Joining until the Observer hears, so the log has the Commands of the
# first step.
Talk : { owed : List([Hello, Play, Pause, Step]), observer : [NoObserver, Asking(U64), Hears], phase : [Joining, Joined] }

# The bytes of each stream after its last line end.
Partial : { out : List(U8), err : List(U8) }

no_partial : Partial
no_partial = { out: [], err: [] }

Out : { state : State, actions : List(RunnerState.Action) }

quiet : State -> Out
quiet = |state| { state, actions: [] }

then : Out, (State -> Out) -> Out
then = |out, next| {
	after = next(out.state)
	{ state: after.state, actions: out.actions.concat(after.actions) }
}

on_event : State, RunnerState.Event -> Out
on_event = |state, event| match event {
	Accepted(id) => accept(state, id)
	Said({ id, line }) =>
		if state.client == Client(id) {
			answer(state, line)
		} else if state.greeting.contains(id) {
			greet(state, { id, line })
		} else {
			quiet(state)
		}
	SaidBytes({ id, .. }) =>
		if state.client == Client(id) {
			refuse(state, "no request of the Runner takes bytes")
		} else if state.greeting.contains(id) {
			turn_away(state, { id, why: no_hello })
		} else {
			quiet(state)
		}
	Left(id) =>
		if state.client == Client(id) {
			stopped = stop({ ..state, client: NoClient })
			if (state.ends == WithClient) then(stopped, finish) else stopped
		} else {
			quiet(without_greeting(state, id))
		}
	EditorEnded => then(stop(state), finish)
	Opened(Ok(folder)) => open(state, folder)
	Opened(Err(why)) => refuse(state, why)
	Planned(Ok(plan)) => build(state, plan)
	Planned(Err(why)) => fail(state, Problem(why))
	Started(pid) => show(state, state_line("starting", [member("pid", Int(pid.to_i64()))]))
	NotStarted(why) => fail(state, Problem(why))
	Printed({ stream, bytes }) => print(state, { stream, bytes })
	Ended(status) => then(print_rest(state), |after| end(after, status))
	TurnBegan =>
		match state.work {
			Running({ bridge: Dialling, .. }) => { state, actions: [DialDriver] }
			Running({ bridge: Talking({ owed, observer: NoObserver, .. }), .. }) if !owed.contains(Hello) => { state, actions: [DialObserver] }
			_ => quiet(state)
		}
	DriverOpened => with_run(
		state,
		|run| {
			state: talking(state, { run, talk: { owed: [Hello], observer: NoObserver, phase: Joining } }),
			actions: [TellDriver([driver_hello])],
		},
	)
	DriverSaid(line) => with_talk(state, |run, talk| hear_driver(state, { run, talk, line }))
	# The game ends or restarts. Until its exit tells which, the Runner dials again.
	DriverLeft => with_run(state, |run| quiet({ ..state, work: Running({ ..run, bridge: Dialling }) }))
	ObserverOpened => with_talk(
		state,
		|run, talk| {
			state: talking(state, { run, talk: { ..talk, observer: Asking(observer_requests.len()) } }),
			actions: [TellObserver(observer_requests)],
		},
	)
	ObserverSaid(line) => hear_observer(state, line)
	ObserverLeft => with_talk(state, |run, talk| quiet(talking(state, { run, talk: { ..talk, observer: NoObserver } })))
}

with_run : State, (Run -> Out) -> Out
with_run = |state, next| match state.work {
	Running(run) => next(run)
	_ => quiet(state)
}

with_talk : State, (Run, Talk -> Out) -> Out
with_talk = |state, next| match state.work {
	Running(run) =>
		match run.bridge {
			Talking(talk) => next(run, talk)
			Dialling => quiet(state)
		}
	_ => quiet(state)
}

talking : State, { run : Run, talk : Talk } -> State
talking = |state, { run, talk }| { ..state, work: Running({ ..run, bridge: Talking(talk) }) }

finish : State -> Out
finish = |state| { state, actions: [Finish] }

Member : { key : Str, value : JsonValue }

member : Str, JsonValue -> Member
member = |key, value| { key, value }

line_of : List(Member) -> Str
line_of = |members| JsonValue.Object(members).to_compact_str()

ok_line : List(Member) -> Str
ok_line = |members| line_of([member("ok", Bool(Bool.True))].concat(members))

error_line : Str -> Str
error_line = |why| line_of([member("ok", Bool(Bool.False)), member("error", String(why))])

state_line : Str, List(Member) -> Str
state_line = |name, members| line_of([member("event", String("state")), member("state", String(name))].concat(members))

log_line : { from : Str, text : Str } -> Str
log_line = |{ from, text }| line_of([member("event", String("log")), member("from", String(from)), member("text", String(text))])

to_client : State, List(Str) -> Out
to_client = |state, lines| match state.client {
	Client(id) if !lines.is_empty() => { state, actions: [Send({ id, lines })] }
	_ => quiet(state)
}

refuse : State, Str -> Out
refuse = |state, why| to_client(state, [error_line(why)])

show : State, Str -> Out
show = |state, line| to_client({ ..state, shown: line }, [line])

keep : State, List(Str) -> Out
keep = |state, lines| to_client({ ..state, log: lines.fold(state.log, RunnerLog.append) }, lines)

say : State, Str -> Out
say = |state, text| keep(state, [log_line({ from: "runner", text })])

accept : State, U64 -> Out
accept = |state, id| match state.greeting {
	[oldest, .. as rest] if state.greeting.len() == greeting_limit => { state: { ..state, greeting: rest.append(id) }, actions: [Close(oldest)] }
	_ => quiet({ ..state, greeting: state.greeting.append(id) })
}

greet : State, { id : U64, line : Str } -> Out
greet = |state, { id, line }| {
	request = JsonValue.parse(line) ?? JsonValue.Null
	has_token = text_of(request, "op") == "hello" and text_of(request, "token") == state.token
	match state.client {
		_ if !has_token => turn_away(state, { id, why: no_hello })
		Client(_) => turn_away(state, { id, why: "another client has this Runner" })
		NoClient => {
			project = match state.project {
				Project(folder) => JsonValue.String(folder)
				NoProject => JsonValue.Null
			}
			{ state: { ..without_greeting(state, id), client: Client(id) }, actions: [Send({ id, lines: [ok_line([member("protocol", Int(protocol)), member("project", project)]), state.shown] })] }
		}
	}
}

no_hello : Str
no_hello = "the first line must be a hello with the token of this Runner"

turn_away : State, { id : U64, why : Str } -> Out
turn_away = |state, { id, why }| { state: without_greeting(state, id), actions: [Send({ id, lines: [error_line(why)] }), Close(id)] }

without_greeting : State, U64 -> State
without_greeting = |state, id| { ..state, greeting: state.greeting.drop_if(|waiting| waiting == id) }

text_of : JsonValue, Str -> Str
text_of = |value, key| value.get(key).map_ok(|found| found.text() ?? "") ?? ""

Request : [OpenProject(Str), StartBuild, StartRun, Stop, Want([Play, Pause]), StepRun(U64), ReadLog, Echo(Str)]

request_in : Str -> Try(Request, Str)
request_in = |line| {
	request = JsonValue.parse(line) ? |_| "the line is not JSON"
	match text_of(request, "op") {
		"open" =>
			match text_of(request, "project") {
				"" => Err("open needs the folder of a Project in \"project\"")
				folder => Ok(OpenProject(folder))
			}
		"build" => Ok(StartBuild)
		"start" => Ok(StartRun)
		"stop" => Ok(Stop)
		"play" => Ok(Want(Play))
		"pause" => Ok(Want(Pause))
		"step" =>
			match request.get("n") {
				Err(Missing) => Ok(StepRun(1))
				Ok(Int(count)) if count > 0 => Ok(StepRun(count.to_u64_wrap()))
				Ok(_) => Err("\"n\" must be a whole number over 0")
			}
		"log" => Ok(ReadLog)
		"echo" =>
			match request.get("text") {
				Ok(String(text)) => Ok(Echo(text))
				_ => Err("echo needs a string in \"text\"")
			}
		"" => Err("the request has no \"op\"")
		other => Err("the Runner has no op \"${other}\"")
	}
}

answer : State, Str -> Out
answer = |state, line| match (request_in(line), state.project) {
	(Err(why), _) => refuse(state, why)
	(Ok(OpenProject(folder)), _) => { state, actions: [Open(folder)] }
	(Ok(ReadLog), _) => {
		{ lines, lost } = state.log.read()
		to_client(state, [ok_line([member("count", Int(lines.len().to_i64_wrap())), member("lost", Int(lost.to_i64_wrap()))])].concat(lines))
	}
	(Ok(Echo(text)), _) => {
		replied = to_client(state, [ok_line([])])
		match state.client {
			Client(id) => then(replied, |after| { state: after, actions: [SendBytes({ id, bytes: text.to_utf8() })] })
			NoClient => replied
		}
	}
	(Ok(_), NoProject) => refuse(state, "open a Project first")
	(Ok(StartBuild), Project(folder)) =>
		match state.work {
			Idle => {
				fresh = { ..state, program: NotBuilt, log: new_log, work: Building({ ok_codes: [], left: [] }) }
				then(then(to_client(fresh, [ok_line([])]), |after| show(after, state_line("building", []))), |after| { state: after, actions: [Plan(folder)] })
			}
			Building(_) => refuse(state, "a build runs already")
			Running(_) => refuse(state, "the game runs, so stop it before a build")
		}
	(Ok(StartRun), Project(folder)) =>
		match (state.work, state.program) {
			(Building(_), _) => refuse(state, "the build is not done")
			(Running(_), _) => refuse(state, "the game runs already")
			(Idle, NotBuilt) => refuse(state, "build the Project first")
			(Idle, program) => {
				# The log of a run starts with its build, and a second run has none.
				log = if (program == Ran) new_log else state.log
				ready = { ..state, program: Ran, log, work: Running({ want: Play, bridge: Dialling, joins: 0 }) }
				then(to_client(ready, [ok_line([])]), |after| { state: after, actions: [StartGame(folder)] })
			}
		}
	(Ok(Stop), _) if state.work == Idle => refuse(state, "nothing runs")
	(Ok(Stop), _) => then(to_client(state, [ok_line([])]), stop)
	(Ok(Want(want)), _) => with_game(
		state,
		|run| {
			wanting = { ..state, work: Running({ ..run, want }) }
			replied = to_client(wanting, [ok_line([])])
			match run.bridge {
				Talking({ phase: Joined, .. }) => then(replied, |after| ask(after, if (want == Play) Play else Pause))
				_ => replied
			}
		},
	)
	(Ok(StepRun(count)), _) => with_game(
		state,
		|run| match (run.want, run.bridge) {
			(Play, _) => refuse(state, "the game plays, so pause it before a step")
			(Pause, Talking({ phase: Joined, .. })) => then(to_client(state, [ok_line([])]), |after| ask(after, Step(count)))
			_ => refuse(state, "the game is not ready for a step")
		},
	)
}

with_game : State, (Run -> Out) -> Out
with_game = |state, next| match state.work {
	Running(run) => next(run)
	_ => refuse(state, "no game runs")
}

open : State, Str -> Out
open = |state, folder| {
	reply = |after| to_client(after, [ok_line([member("project", String(folder))])])
	if state.project == Project(folder) {
		reply(state)
	} else {
		cleared = |after| reply({ ..after, project: Project(folder), program: NotBuilt, log: new_log })
		then(then(stop(state), cleared), |after| show(after, state_line("idle", [])))
	}
}

stop : State -> Out
stop = |state| match state.work {
	Idle => quiet(state)
	_ => then(then(print_rest(state), |after| { state: { ..after, work: Idle }, actions: [Kill] }), |after| show(after, state_line("stopped", [])))
}

build : State, RunnerState.Plan -> Out
build = |state, { needs, installed, steps }| {
	warned = match (needs, installed) {
		(_, NotOnPath) => {
			return fail(
				state,
				Problem(
					match needs {
						Needs(version) => "roc is not on PATH. The Project needs Roc ${version}."
						NoPin => "roc is not on PATH."
					},
				),
			)
		}
		(Needs(version), Found(found)) if version != found => say(state, "The Project needs Roc ${version}, but the roc on PATH is ${found}.")
		(Needs(version), NoAnswer) => say(state, "The Project needs Roc ${version}, but roc version gave no version.")
		_ => quiet(state)
	}
	then(warned, |after| build_next(after, steps))
}

build_next : State, List(GameBuild.Step) -> Out
build_next = |state, steps| match steps {
	[next, .. as left] => {
		command = Str.join_with([next.run.program].concat(next.run.args), " ")
		said = keep({ ..state, work: Building({ ok_codes: next.ok_codes, left }) }, [log_line({ from: "build", text: "== ${command}" })])
		then(said, |after| { state: after, actions: [Build(next)] })
	}
	[] => show({ ..state, work: Idle, program: Built }, state_line("built", []))
}

end : State, RunnerState.Status -> Out
end = |state, status| match (state.work, status) {
	(Building({ ok_codes, left }), Exited(code)) if ok_codes.contains(code) => build_next(state, left)
	(Running(_), Exited(0)) => then(say(state, "The game ended with exit code 0."), |after| show({ ..after, work: Idle }, state_line("ended", [member("code", Int(0))])))
	(Idle, _) => quiet(state)
	_ => fail(state, status)
}

fail : State, RunnerState.Status -> Out
fail = |state, problem| {
	(what, name) = match state.work {
		Running(_) => ("The game crashed", "crashed")
		_ => ("The build failed", "build_failed")
	}
	(why, members) = match problem {
		Exited(code) => ("${what} with exit code ${code_text(code)}.", [member("code", Int(code.to_i64()))])
		Signaled(signal) => ("${what} on signal ${signal.to_str()}.", [member("signal", Int(signal.to_i64()))])
		Problem(text) => ("${what}: ${text}", [member("error", String(text))])
	}
	then(say({ ..state, work: Idle, partial: no_partial }, why), |after| show(after, state_line(name, members)))
}

# Windows gives a crash as an NTSTATUS, which people look up in hex.
code_text : I32 -> Str
code_text = |code| if (code >= 0) code.to_str() else "${code.to_str()} (0x${hex(code.to_u32_wrap())})"

hex : U32 -> Str
hex = |number| {
	digits = "0123456789ABCDEF".to_utf8()
	places : List(U32)
	places = [0x10000000, 0x1000000, 0x100000, 0x10000, 0x1000, 0x100, 0x10, 0x1]
	Str.from_utf8_lossy(places.map(|place| digits.get((number // place % 16).to_u64()) ?? '?'))
}

print : State, { stream : RunnerState.OutputStream, bytes : List(U8) } -> Out
print = |state, { stream, bytes }| {
	before = match stream {
		Out => state.partial.out
		Err => state.partial.err
	}
	{ lines, rest } = whole_lines(before.concat(bytes))
	partial = match stream {
		Out => { ..state.partial, out: rest }
		Err => { ..state.partial, err: rest }
	}
	print_lines({ ..state, partial }, lines)
}

print_rest : State -> Out
print_rest = |state| {
	left = [state.partial.out, state.partial.err].drop_if(List.is_empty).map(Str.from_utf8_lossy)
	print_lines({ ..state, partial: no_partial }, left)
}

print_lines : State, List(Str) -> Out
print_lines = |state, lines| {
	from = match state.work {
		Running(_) => "game"
		_ => "build"
	}
	keep(state, lines.map(|text| log_line({ from, text })))
}

# A chunk can end in the middle of a line, or of a character.
whole_lines : List(U8) -> { lines : List(Str), rest : List(U8) }
whole_lines = |bytes| {
	var $lines = []
	var $rest = bytes
	while Bool.True {
		match $rest.split_first('\n') {
			Ok({ before, after }) => {
				$lines = $lines.append(Str.from_utf8_lossy(before).drop_suffix("\r"))
				$rest = after
			}
			Err(NotFound) => break
		}
	}
	if $rest.len() > line_limit {
		{ lines: $lines.append(Str.from_utf8_lossy($rest)), rest: [] }
	} else {
		{ lines: $lines, rest: $rest }
	}
}

driver_hello : Str
driver_hello = Driver.request_of(Hello({ name: Named("runner"), devices: DevicesOn, on_leave: RunEnds })).to_compact_str()

observer_requests : List(Str)
observer_requests = [
	line_of([member("op", String("hello")), member("role", String("observer")), member("name", String("runner log"))]),
	line_of([member("op", String("hear"))]),
]

ask : State, [Play, Pause, Step(U64)] -> Out
ask = |state, op| with_talk(
	state,
	|run, talk| {
		(owed, request) = match op {
			Play => (Play, Driver.request_of(Play))
			Pause => (Pause, Driver.request_of(Pause))
			Step(steps) => (Step, Driver.request_of(Step({ count: steps })))
		}
		{
			state: talking(state, { run, talk: { ..talk, owed: talk.owed.append(owed) } }),
			actions: [TellDriver([request.to_compact_str()])],
		}
	},
)

hear_driver : State, { run : Run, talk : Talk, line : Str } -> Out
hear_driver = |state, { run, talk, line }| {
	reply = JsonValue.parse(line) ?? JsonValue.Null
	is_ok = has_flag(reply, "ok")
	after = talking(state, { run, talk: { ..talk, owed: talk.owed.drop_first(1) } })
	# A reply that is no JSON shows whole.
	why = match text_of(reply, "error") {
		"" => line
		text => text
	}
	give_up = |problem| then({ state: after, actions: [Kill] }, |killed| fail(killed, Problem(problem)))
	match talk.owed.first() {
		Ok(Hello) if !is_ok => give_up("the game refused the Runner: ${why}")
		# An older engine ignores the flag, and its game would outlive the Runner.
		Ok(Hello) if !has_flag(reply, "ends_with_driver") or !can_play(reply) => give_up("the engine of this Project is too old for the Runner. Use a newer release of it.")
		Ok(Hello) => if (run.joins > 0) say(after, "The game restarted.") else quiet(after)
		Ok(Play) if is_ok => show(after, state_line("playing", steps_of(reply)))
		Ok(_) if is_ok => show(after, state_line("paused", steps_of(reply)))
		# The client waits for a state after a step, so it gets the old one.
		Ok(_) => then(say(after, "The game refused a request: ${why}"), |said| to_client(said, [said.shown]))
		Err(ListWasEmpty) => quiet(state)
	}
}

has_flag : JsonValue, Str -> Bool
has_flag = |value, key| value.get(key).map_ok(|found| found.flag() ?? Bool.False) ?? Bool.False

can_play : JsonValue -> Bool
can_play = |hello| (hello.get("capabilities").map_ok(|found| found.items() ?? []) ?? []).any(|item| item.text() == Ok("play"))

steps_of : JsonValue -> List(Member)
steps_of = |reply| match reply.get("steps") {
	Ok(steps) => [member("steps", steps)]
	Err(Missing) => []
}

hear_observer : State, Str -> Out
hear_observer = |state, line| {
	heard = JsonValue.parse(line) ?? JsonValue.Null
	match text_of(heard, "event") {
		# The host prints the text of a Log, so the log has it as a line of the game.
		"command" if is_log(heard) => quiet(state)
		"command" => keep(state, [line_of([member("event", String("log")), member("from", String("command"))].concat(["steps", "command"].keep_oks(|key| heard.get(key).map_ok(|value| member(key, value)))))])
		"lost" => say(state, "The log lost Commands of the game, because there were too many: ${line}")
		_ => with_talk(
			state,
			|run, talk| match talk.observer {
				Asking(1) => join(state, { run, talk })
				Asking(left) => quiet(talking(state, { run, talk: { ..talk, observer: Asking(left - 1) } }))
				_ => quiet(state)
			},
		)
	}
}

is_log : JsonValue -> Bool
is_log = |heard| heard.get("command").map_ok(|command| command.get("Log").is_ok()) ?? Bool.False

# The Observer hears, so the run can move.
join : State, { run : Run, talk : Talk } -> Out
join = |state, { run, talk }| {
	joined = talking(state, { run: { ..run, joins: run.joins + 1 }, talk: { ..talk, observer: Hears, phase: Joined } })
	match (talk.phase, run.want) {
		(Joined, _) => quiet(joined)
		(Joining, Play) => ask(joined, Play)
		(Joining, Pause) => show(joined, state_line("paused", [member("steps", Int(0))]))
	}
}

# Each Event in order from a new Runner, and each Action as one line of text.
replay : List(RunnerState.Event) -> List(Str)
replay = |events| replay_from({ token: "secret", ends: WithEditor }, events)

replay_from : { token : Str, ends : [WithEditor, WithClient] }, List(RunnerState.Event) -> List(Str)
replay_from = |options, events| events.fold(
	{ state: RunnerState.start(options), lines: [] },
	|so_far, event| {
		{ state, actions } = so_far.state.update(event)
		{ state, lines: so_far.lines.concat(actions.join_map(describe)) }
	},
).lines

describe : RunnerState.Action -> List(Str)
describe = |action| match action {
	Send({ id, lines }) => lines.map(|line| "${id.to_str()} ${line}")
	SendBytes({ id, bytes }) => ["${id.to_str()} bytes ${Str.inspect(bytes)}"]
	Close(id) => ["close ${id.to_str()}"]
	Open(folder) => ["open ${folder}"]
	Plan(folder) => ["plan ${folder}"]
	Build({ run, .. }) => ["run ${run.program}"]
	StartGame(folder) => ["start ${folder}"]
	Kill => ["kill"]
	DialDriver => ["dial driver"]
	DialObserver => ["dial observer"]
	TellDriver(lines) => lines.map(|line| "driver ${line}")
	TellObserver(lines) => lines.map(|line| "observer ${line}")
	Finish => ["finish"]
}

# The lines of the last events only, after the ones that lead up to them.
after_events : List(RunnerState.Event), List(RunnerState.Event) -> List(Str)
after_events = |before, events| replay(before.concat(events)).drop_first(replay(before).len())

ask_runner : Str -> RunnerState.Event
ask_runner = |line| Said({ id: 1, line })

joined_client : List(RunnerState.Event)
joined_client = [Accepted(1), ask_runner("{\"op\":\"hello\",\"token\":\"secret\"}")]

opened_project : List(RunnerState.Event)
opened_project = joined_client.concat([ask_runner("{\"op\":\"open\",\"project\":\"pong\"}"), Opened(Ok("/pong"))])

build_plan : RunnerState.Plan
build_plan = {
	needs: Needs("0.1.0"),
	installed: Found("0.1.0"),
	steps: [{ run: { program: "python3", args: ["build.py"], cwd: "/pong" }, ok_codes: [0] }, { run: { program: "roc", args: ["build"], cwd: "/pong" }, ok_codes: [0, 2] }],
}

built_project : List(RunnerState.Event)
built_project = opened_project.concat([ask_runner("{\"op\":\"build\"}"), Planned(Ok(build_plan)), Ended(Exited(0)), Ended(Exited(2))])

started_game : List(RunnerState.Event)
started_game = built_project.concat([ask_runner("{\"op\":\"start\"}"), Started(77)])

hello_reply : RunnerState.Event
hello_reply = DriverSaid("{\"ok\":true,\"steps\":0,\"ends_with_driver\":true,\"capabilities\":[\"hear\",\"play\"]}")

joining_bridge : List(RunnerState.Event)
joining_bridge = [TurnBegan, DriverOpened, hello_reply, TurnBegan, ObserverOpened, ObserverSaid("{\"ok\":true}"), ObserverSaid("{\"ok\":true}")]

playing_game : List(RunnerState.Event)
playing_game = List.join([started_game, joining_bridge, [DriverSaid("{\"ok\":true,\"steps\":0}")]])

paused_game : List(RunnerState.Event)
paused_game = playing_game.concat([ask_runner("{\"op\":\"pause\"}"), DriverSaid("{\"ok\":true,\"steps\":40}")])

## A client that does not start with the token gets an error and no more.
expect {
	first_lines = ["", "{\"op\":\"hello\"}", "{\"op\":\"hello\",\"token\":\"Secret\"}", "{\"op\":\"build\",\"token\":\"secret\"}", "GET / HTTP/1.1"]
	refused = ["1 {\"ok\":false,\"error\":\"the first line must be a hello with the token of this Runner\"}", "close 1"]
	first_lines.all(|line| replay([Accepted(1), ask_runner(line), ask_runner("{\"op\":\"build\"}")]) == refused)
}

## Bytes are no hello.
expect replay([Accepted(1), SaidBytes({ id: 1, bytes: [0] })]) == ["1 {\"ok\":false,\"error\":\"the first line must be a hello with the token of this Runner\"}", "close 1"]

## An echo with no text is a mistake of the client.
expect after_events(joined_client, [ask_runner("{\"op\":\"echo\"}")]) == ["1 {\"ok\":false,\"error\":\"echo needs a string in \\\"text\\\"\"}"]

## echo gives the text back as one byte message. No request takes bytes yet.
expect after_events(joined_client, [ask_runner("{\"op\":\"echo\",\"text\":\"h\\n\"}"), SaidBytes({ id: 1, bytes: [0, 255] })]) == ["1 {\"ok\":true}", "1 bytes [104, 10]", "1 {\"ok\":false,\"error\":\"no request of the Runner takes bytes\"}"]

## The hello reply gives the Project and the state.
expect {
	first = replay(joined_client)
	again = after_events(opened_project, [Left(1), Accepted(2), Said({ id: 2, line: "{\"op\":\"hello\",\"token\":\"secret\"}" })])
	first == ["1 {\"ok\":true,\"protocol\":1,\"project\":null}", "1 {\"event\":\"state\",\"state\":\"idle\"}"] and again == ["2 {\"ok\":true,\"protocol\":1,\"project\":\"/pong\"}", "2 {\"event\":\"state\",\"state\":\"idle\"}"]
}

## One client has the Runner at a time.
expect after_events(joined_client, [Accepted(2), Said({ id: 2, line: "{\"op\":\"hello\",\"token\":\"secret\"}" })]) == ["2 {\"ok\":false,\"error\":\"another client has this Runner\"}", "close 2"]

## Silent connections cannot keep the Editor out.
expect replay([Accepted(1), Accepted(2), Accepted(3), Accepted(4), Accepted(5)]) == ["close 1"]

## Each request that cannot run now gets the reason, and changes nothing.
expect {
	error_after = |before, op| after_events(before, [ask_runner("{\"op\":\"${op}\"}")])
	building = opened_project.concat([ask_runner("{\"op\":\"build\"}")])
	errors = [
		error_after(joined_client, "build"),
		error_after(opened_project, "start"),
		error_after(opened_project, "stop"),
		error_after(opened_project, "pause"),
		error_after(building, "build"),
		error_after(building, "start"),
		error_after(started_game, "build"),
		error_after(started_game, "start"),
		error_after(playing_game, "step"),
		error_after(started_game.concat([ask_runner("{\"op\":\"pause\"}")]), "step"),
		error_after(opened_project, "shell"),
		after_events(paused_game, [ask_runner("{\"op\":\"step\",\"n\":0}")]),
		after_events(opened_project, [ask_runner("build")]),
	]
	expected = [
		"open a Project first",
		"build the Project first",
		"nothing runs",
		"no game runs",
		"a build runs already",
		"the build is not done",
		"the game runs, so stop it before a build",
		"the game runs already",
		"the game plays, so pause it before a step",
		"the game is not ready for a step",
		"the Runner has no op \"shell\"",
		"\"n\" must be a whole number over 0",
		"the line is not JSON",
	]
	errors == expected.map(|why| ["1 ${error_line(why)}"])
}

## A build runs its commands in order. A warning of roc does not fail it.
expect {
	first = after_events(opened_project, [ask_runner("{\"op\":\"build\"}"), Planned(Ok(build_plan))])
	rest = after_events(opened_project.concat([ask_runner("{\"op\":\"build\"}"), Planned(Ok(build_plan))]), [Ended(Exited(0)), Printed({ stream: Err, bytes: "1 warning\n".to_utf8() }), Ended(Exited(2))])
	expected_first = [
		"1 {\"ok\":true}",
		"1 {\"event\":\"state\",\"state\":\"building\"}",
		"plan /pong",
		"1 {\"event\":\"log\",\"from\":\"build\",\"text\":\"== python3 build.py\"}",
		"run python3",
	]
	expected_rest = [
		"1 {\"event\":\"log\",\"from\":\"build\",\"text\":\"== roc build\"}",
		"run roc",
		"1 {\"event\":\"log\",\"from\":\"build\",\"text\":\"1 warning\"}",
		"1 {\"event\":\"state\",\"state\":\"built\"}",
	]
	first == expected_first and rest == expected_rest
}

## A failed build runs no more commands, and its old program does not start.
expect {
	building = opened_project.concat([ask_runner("{\"op\":\"build\"}"), Planned(Ok(build_plan))])
	lines = after_events(building, [Ended(Exited(1)), ask_runner("{\"op\":\"start\"}")])
	lines == [
		"1 {\"event\":\"log\",\"from\":\"runner\",\"text\":\"The build failed with exit code 1.\"}",
		"1 {\"event\":\"state\",\"state\":\"build_failed\",\"code\":1}",
		"1 {\"ok\":false,\"error\":\"build the Project first\"}",
	]
}

## The build says if roc is missing, and goes on with another version.
expect {
	building = opened_project.concat([ask_runner("{\"op\":\"build\"}")])
	missing = after_events(building, [Planned(Ok({ ..build_plan, installed: NotOnPath }))])
	other = after_events(building, [Planned(Ok({ ..build_plan, installed: Found("0.2.0") }))])
	unknown = after_events(building, [Planned(Ok({ ..build_plan, installed: NoAnswer }))])
	unknown.first() == Ok("1 {\"event\":\"log\",\"from\":\"runner\",\"text\":\"The Project needs Roc 0.1.0, but roc version gave no version.\"}") and unknown.last() == Ok("run python3") and missing == [
		"1 {\"event\":\"log\",\"from\":\"runner\",\"text\":\"The build failed: roc is not on PATH. The Project needs Roc 0.1.0.\"}",
		"1 {\"event\":\"state\",\"state\":\"build_failed\",\"error\":\"roc is not on PATH. The Project needs Roc 0.1.0.\"}",
	] and other.first() == Ok("1 {\"event\":\"log\",\"from\":\"runner\",\"text\":\"The Project needs Roc 0.1.0, but the roc on PATH is 0.2.0.\"}") and other.last() == Ok("run python3")
}

## The run plays only after the Observer hears, so the log misses no Command.
expect after_events(built_project, List.join([[ask_runner("{\"op\":\"start\"}"), Started(77)], joining_bridge, [DriverSaid("{\"ok\":true,\"steps\":0}")]])) == [
	"1 {\"ok\":true}",
	"start /pong",
	"1 {\"event\":\"state\",\"state\":\"starting\",\"pid\":77}",
	"dial driver",
	"driver {\"op\":\"hello\",\"name\":\"runner\",\"devices\":true,\"ends_with_driver\":true}",
	"dial observer",
	"observer {\"op\":\"hello\",\"role\":\"observer\",\"name\":\"runner log\"}",
	"observer {\"op\":\"hear\"}",
	"driver {\"op\":\"play\"}",
	"1 {\"event\":\"state\",\"state\":\"playing\",\"steps\":0}",
]

## A pause before the game is ready holds it at its first step.
expect {
	lines = after_events(started_game, [ask_runner("{\"op\":\"pause\"}")].concat(joining_bridge))
	lines.last() == Ok("1 {\"event\":\"state\",\"state\":\"paused\",\"steps\":0}") and !lines.contains("driver {\"op\":\"play\"}")
}

## Pause, step and play go to the game, and its replies give the state.
expect after_events(playing_game, [ask_runner("{\"op\":\"pause\"}"), DriverSaid("{\"ok\":true,\"steps\":40}"), ask_runner("{\"op\":\"step\",\"n\":3}"), DriverSaid("{\"ok\":true,\"steps\":43}"), ask_runner("{\"op\":\"play\"}"), DriverSaid("{\"ok\":true,\"steps\":43}")]) == [
	"1 {\"ok\":true}",
	"driver {\"op\":\"pause\"}",
	"1 {\"event\":\"state\",\"state\":\"paused\",\"steps\":40}",
	"1 {\"ok\":true}",
	"driver {\"op\":\"step\",\"n\":3}",
	"1 {\"event\":\"state\",\"state\":\"paused\",\"steps\":43}",
	"1 {\"ok\":true}",
	"driver {\"op\":\"play\"}",
	"1 {\"event\":\"state\",\"state\":\"playing\",\"steps\":43}",
]

## A step that the game refuses gives the reason and the old state.
expect after_events(paused_game, [ask_runner("{\"op\":\"step\",\"n\":9}"), DriverSaid("{\"ok\":false,\"error\":\"too many\"}")]).drop_first(2) == [
	"1 {\"event\":\"log\",\"from\":\"runner\",\"text\":\"The game refused a request: too many\"}",
	"1 {\"event\":\"state\",\"state\":\"paused\",\"steps\":40}",
]

## An engine that cannot end with its Driver would outlive the Runner.
expect {
	dialled = started_game.concat([TurnBegan, DriverOpened])
	old = after_events(dialled, [DriverSaid("{\"ok\":true,\"capabilities\":[\"play\"]}")])
	refused = after_events(dialled, [DriverSaid("{\"ok\":false,\"error\":\"no\"}")])
	old.first() == Ok("kill") and refused.first() == Ok("kill") and refused.last() == Ok("1 {\"event\":\"state\",\"state\":\"crashed\",\"error\":\"the game refused the Runner: no\"}")
}

## The Runner ends a game once, also when the game exits at the same moment.
expect after_events(started_game, [TurnBegan, DriverOpened, DriverSaid("{\"ok\":false,\"error\":\"no\"}"), Ended(Exited(1))]).keep_if(|line| line.contains("\"state\":")) == ["1 {\"event\":\"state\",\"state\":\"crashed\",\"error\":\"the game refused the Runner: no\"}"]

## The log has the lines of both streams, whole, and the Commands. The host
## prints a Log, so that one comes as a line.
expect after_events(
	playing_game,
	[
		Printed({ stream: Out, bytes: "one\r\ntw".to_utf8() }),
		Printed({ stream: Err, bytes: "oops\n".to_utf8() }),
		Printed({ stream: Out, bytes: "o\n".to_utf8() }),
		ObserverSaid("{\"event\":\"command\",\"steps\":30,\"command\":{\"Log\":\"one\"}}"),
		ObserverSaid("{\"event\":\"command\",\"steps\":31,\"command\":{\"Tell\":{\"port\":\"door\",\"msg\":\"open\"}}}"),
	],
) == [
	"1 {\"event\":\"log\",\"from\":\"game\",\"text\":\"one\"}",
	"1 {\"event\":\"log\",\"from\":\"game\",\"text\":\"oops\"}",
	"1 {\"event\":\"log\",\"from\":\"game\",\"text\":\"two\"}",
	"1 {\"event\":\"log\",\"from\":\"command\",\"steps\":31,\"command\":{\"Tell\":{\"port\":\"door\",\"msg\":\"open\"}}}",
]

## The last Commands can arrive after the Driver's connection closed.
expect after_events(playing_game, [DriverLeft, ObserverSaid("{\"event\":\"command\",\"steps\":9,\"command\":\"Quit\"}")]) == ["1 {\"event\":\"log\",\"from\":\"command\",\"steps\":9,\"command\":\"Quit\"}"]

## A stop keeps the text that has no line end yet.
expect after_events(playing_game, [Printed({ stream: Out, bytes: "half".to_utf8() }), ask_runner("{\"op\":\"stop\"}")]).contains("1 {\"event\":\"log\",\"from\":\"game\",\"text\":\"half\"}")

## Exit code 0 is an end. Any other exit is a crash, and a stop is neither.
expect {
	last_state = |event| after_events(playing_game, [event]).last() ?? ""
	states = [Ended(Exited(0)), Ended(Exited(1)), Ended(Signaled(11)), Ended(Problem("it printed too much")), ask_runner("{\"op\":\"stop\"}")].map(last_state)
	states == [
		"1 {\"event\":\"state\",\"state\":\"ended\",\"code\":0}",
		"1 {\"event\":\"state\",\"state\":\"crashed\",\"code\":1}",
		"1 {\"event\":\"state\",\"state\":\"crashed\",\"signal\":11}",
		"1 {\"event\":\"state\",\"state\":\"crashed\",\"error\":\"it printed too much\"}",
		"1 {\"event\":\"state\",\"state\":\"stopped\"}",
	]
}

## The last line of a crash can have no line end. Windows crash codes show in hex.
expect after_events(playing_game, [Printed({ stream: Err, bytes: "bad".to_utf8() }), Ended(Exited(-1073741819))]).take_first(2) == [
	"1 {\"event\":\"log\",\"from\":\"game\",\"text\":\"bad\"}",
	"1 {\"event\":\"log\",\"from\":\"runner\",\"text\":\"The game crashed with exit code -1073741819 (0xC0000005).\"}",
]

## After a Restart, the Runner says hello again with the flag, and the run
## plays or stays paused as before.
expect {
	restarted = |before| after_events(before, [DriverLeft, ObserverLeft].concat(joining_bridge))
	playing = restarted(playing_game)
	paused = restarted(paused_game)
	playing.contains("driver ${driver_hello}") and playing.contains("1 ${log_line({ from: "runner", text: "The game restarted." })}") and playing.last() == Ok("driver {\"op\":\"play\"}") and paused.last() == Ok("1 {\"event\":\"state\",\"state\":\"paused\",\"steps\":0}")
}

## The game stops when the client leaves, when the Editor ends and when the
## Editor opens another Project. The same Project changes nothing.
expect {
	opens = |folder| after_events(playing_game, [ask_runner("{\"op\":\"open\",\"project\":\"x\"}"), Opened(Ok(folder))])
	left = after_events(playing_game, [Left(1)])
	ended = after_events(playing_game, [EditorEnded])
	left == ["kill"] and ended.first() == Ok("kill") and ended.last() == Ok("finish") and opens("/cards").take_first(2) == ["open x", "kill"] and opens("/pong") == ["open x", "1 {\"ok\":true,\"project\":\"/pong\"}"]
}

## Without an Editor, the Runner ends with its client.
expect replay_from({ token: "secret", ends: WithClient }, joined_client.concat([Left(1)])).last() == Ok("finish")

## log gives the build and the run again. A second run starts a new log.
expect {
	log_of = |events| after_events(events, [ask_runner("{\"op\":\"log\"}")])
	first = log_of(playing_game.concat([Printed({ stream: Out, bytes: "hi\n".to_utf8() })]))
	second = log_of(playing_game.concat([Ended(Exited(0)), ask_runner("{\"op\":\"start\"}")]))
	first.first() == Ok("1 {\"ok\":true,\"count\":3,\"lost\":0}") and first.last() == Ok("1 {\"event\":\"log\",\"from\":\"game\",\"text\":\"hi\"}") and first.len() == 4 and second == ["1 {\"ok\":true,\"count\":0,\"lost\":0}"]
}
