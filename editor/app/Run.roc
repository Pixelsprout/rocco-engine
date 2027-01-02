import pf.Port
import pf.Vocabulary exposing [Command]

## The run of the game that the Editor asks its Runner for.
Run :: { folder : Str, link : [Opening, Open, Off({ words : Str, why : Str, tone : Run.Tone })], owed : List(Op), stage : Stage, wants : [Goes, Holds], log : Log }.{

	## What the person asks for. Step is one step of a game that waits.
	Ask : [Play, Stop, Pause, Resume, Step]

	## `can` has what works now. Without a Runner, it has nothing.
	View : { can : List(Ask), status : Status, log : { lines : List(LogLine), lost : U64, why_empty : Str } }

	Status : [Silent, Says({ words : Str, tone : Tone })]

	Tone : [Busy, Live, Calm, Bad]

	LogLine : { from : Source, text : Str }

	Source : [Build, Game, Runner, PortMessage, Command]

	## Opens the Link for the project in `folder`.
	start : Str -> { run : Run, commands : List(Command) }
	start = |folder| { run: { folder, link: Opening, owed: [], stage: Ready, wants: Goes, log: no_log }, commands: [Port.open_link(Run.port)] }

	## Reads what came over the Link, and then does what the person asks for. `save` is
	## the state of the last save of the open Prefab, which a Play waits for.
	## `has_failed` is true in the step that brings a failed build, a crash or a lost
	## Runner. The log then has the reason.
	update : Run, { links : List(Vocabulary.LinkEvent), lines : List(Str), asks : List(Ask), save : [Waiting, Failed, Done] } -> Out
	update = |run, { links, lines, asks, save }| {
		linked = links.fold(still(run), |out, event| then(out, |after| on_link(after, event)))
		heard = lines.fold(linked, |out, line| then(out, |after| on_line(after, line)))
		asked = asks.fold(heard, |out, ask| then(out, |after| on_ask(after, ask)))
		then(asked, |after| on_save(after, save))
	}

	view : Run -> View
	view = |run| {
		{ status, why_empty } = match run.link {
			Off({ words, why, tone }) => { status: Says({ words, tone }), why_empty: why }
			_ => { status: status_of(run.stage), why_empty: "Play builds and starts the game. Its log shows here." }
		}
		{ can: can_ask(run), status, log: { lines: run.log.lines, lost: run.log.lost, why_empty } }
	}

	## The port of the Link.
	port : Str
	port = "runner"

	## The Query that the Link needs in each view.
	query : Vocabulary.Query
	query = Port.listen(Run.port)
}

Stage : [Ready, Saving, Building, Starting, Playing, Paused(I64), Stopping, Ended, Crashed(Reason), BuildFailed]

# How the process of a game ended. Windows can give neither.
Reason : [ExitCode(I64), Signal(I64), NoReason]

# A request that the Runner has not answered yet.
Op : [Hello, Open, Build, Start, Ask([Stop, Pause, Resume, Step])]

can_ask : Run -> List(Run.Ask)
can_ask = |run| {
	hold = if (run.wants == Goes) Pause else Resume
	match run.stage {
		_ if run.link != Open => []
		Ready | Ended | Crashed(_) | BuildFailed => [Play]
		Saving | Building => [Stop]
		Starting | Playing => [Stop, hold]
		Paused(_) => if (run.wants == Goes) [Stop, hold] else [Stop, hold, Step]
		Stopping => []
	}
}

status_of : Stage -> Run.Status
status_of = |stage| {
	says = |tone, words| Says({ words, tone })
	match stage {
		Ready => Silent
		Saving => says(Busy, "Saving")
		Building => says(Busy, "Building")
		Starting => says(Busy, "Starting")
		Playing => says(Live, "Running")
		Paused(steps) => says(Calm, "Paused, step ${steps.to_str()}")
		Stopping => says(Busy, "Stopping")
		Ended => says(Calm, "Ended")
		Crashed(ExitCode(code)) => says(Bad, "Crashed, exit code ${code.to_str()}")
		Crashed(Signal(number)) => says(Bad, "Crashed, signal ${number.to_str()}")
		Crashed(NoReason) => says(Bad, "Crashed")
		BuildFailed => says(Bad, "Build failed")
	}
}

Log : { lines : List(Run.LogLine), lost : U64 }

no_log : Log
no_log = { lines: [], lost: 0 }

# A view goes through all the lines, so this also limits its time.
log_limit : U64
log_limit = 6000

# The most bytes of one line.
line_limit : U64
line_limit = 4000

Out : { run : Run, commands : List(Command), has_failed : Bool }

still : Run -> Out
still = |run| { run, commands: [], has_failed: False }

then : Out, (Run -> Out) -> Out
then = |out, next| {
	after = next(out.run)
	{ run: after.run, commands: out.commands.concat(after.commands), has_failed: out.has_failed or after.has_failed }
}

ask_runner : Run, Op -> Out
ask_runner = |run, op| {
	request = match op {
		Open => Json.to_str({ op: "open", project: run.folder })
		Build => Json.to_str({ op: "build" })
		Start => Json.to_str({ op: "start" })
		Ask(Stop) => Json.to_str({ op: "stop" })
		Ask(Pause) => Json.to_str({ op: "pause" })
		Ask(Resume) => Json.to_str({ op: "play" })
		Ask(Step) => Json.to_str({ op: "step" })
		Hello => crash "Run.ask_runner: the host sends the hello"
	}
	{ run: { ..run, owed: run.owed.append(op) }, commands: [Port.tell(Run.port, request)], has_failed: False }
}

on_link : Run, Vocabulary.LinkEvent -> Out
on_link = |run, event| match event {
	# The host sent the hello, and its answer comes first.
	Opened => ask_runner({ ..run, link: Open, owed: [Hello] }, Open)
	# The Runner ended the run when the Link closed. It can still be there, because it
	# drops a client that reads too slowly.
	Closed => {
		told = note({ ..run, link: Opening, owed: [], stage: Ready }, "The Link to the Runner closed.")
		{ ..still(told), commands: [Port.open_link(Run.port)] }
	}
	Failed(NoRunner) => still({ ..run, link: Off({ words: "No Runner", why: "This Editor has no Runner, so it cannot play the game. Start both with: roc scripts/tools.roc runner <project>", tone: Calm }) })
	Failed(NotSupported) => still({ ..run, link: Off({ words: "No Runner", why: "A web page cannot start a game.", tone: Calm }) })
	Failed(NotReached(why)) | Failed(Refused(why)) => shut(run, { words: "The Runner is gone", why: "The Editor cannot reach its Runner (${why}), so it cannot play the game. Start the Editor and its Runner again." })
	Failed(AlreadyOpen) => still(run)
	Lost({ sent, received }) => still(note(run, "The Link lost ${sent.to_str()} requests and ${received.to_str()} lines, because there were too many."))
}

# Turns Play off for good, with the reason in the log.
shut : Run, { words : Str, why : Str } -> Out
shut = |run, { words, why }| { ..still(note({ ..run, link: Off({ words, why, tone: Bad }) }, why)), has_failed: True }

# The fields of each line that docs/guides/runner.md gives. Json.parse skips the
# others.
Line : { ok : Try(Bool, [Missing]), error : Try(Str, [Missing]), event : Try(Str, [Missing]), state : Try(Str, [Missing]), steps : Try(I64, [Missing]), code : Try(I64, [Missing]), signal : Try(I64, [Missing]), from : Try(Str, [Missing]), text : Try(Str, [Missing]) }

on_line : Run, Str -> Out
on_line = |run, line| {
	unread = still(note(run, "The Editor cannot read this line of the Runner: ${line}"))
	parsed : Try(Line, [InvalidJson(Str)])
	parsed = Json.parse(line)
	match parsed {
		Ok({ event: Ok("log"), from: Ok(from), text, .. }) => still({ ..run, log: keep(run.log, log_line_of({ from, text: text ?? "", line })) })
		Ok({ event: Ok("state"), state: Ok(name), steps, code, signal, .. }) => {
			reason = match (code, signal) {
				(Ok(number), _) => ExitCode(number)
				(_, Ok(number)) => Signal(number)
				_ => NoReason
			}
			match state_of(name, { steps, reason }) {
				Ok(state) => on_state(run, state)
				Err(Unknown) => unread
			}
		}
		Ok({ ok: Ok(True), .. }) => still({ ..run, owed: run.owed.drop_first(1) })
		Ok({ ok: Ok(False), error, .. }) => on_refusal(run, error ?? line)
		_ => unread
	}
}

on_refusal : Run, Str -> Out
on_refusal = |run, why| {
	next = { ..run, owed: run.owed.drop_first(1) }
	match run.owed.first() {
		Ok(Open) => shut(next, { words: "Play is off", why: "The Runner did not open this project: ${why}" })
		Ok(Build) | Ok(Start) => { ..still(note({ ..next, stage: BuildFailed }, why)), has_failed: True }
		# The build or the game ended before the Stop came.
		Ok(Ask(Stop)) if run.stage == Stopping => still({ ..next, stage: Ready })
		# The game ended before the request came.
		_ => still(next)
	}
}

# A state of docs/guides/runner.md.
State : [Idle, Building, Built, BuildFailed, Starting, Playing, Paused(I64), Ended, Crashed(Reason), Stopped]

state_of : Str, { steps : Try(I64, [Missing]), reason : Reason } -> Try(State, [Unknown])
state_of = |name, { steps, reason }| match (name, steps) {
	("idle", _) => Ok(Idle)
	("building", _) => Ok(Building)
	("built", _) => Ok(Built)
	("build_failed", _) => Ok(BuildFailed)
	("starting", _) => Ok(Starting)
	("playing", _) => Ok(Playing)
	("paused", Ok(number)) => Ok(Paused(number))
	("ended", _) => Ok(Ended)
	("crashed", _) => Ok(Crashed(reason))
	("stopped", _) => Ok(Stopped)
	_ => Err(Unknown)
}

on_state : Run, State -> Out
on_state = |run, state| {
	to = |stage| still({ ..run, stage })
	match (state, run.stage) {
		# The first state after a hello can be of a run that this Editor did not start.
		(_, Ready) | (_, Saving) => still(run)
		(Stopped, _) => to(Ready)
		(Ended, _) => to(Ended)
		(Crashed(reason), _) => { ..to(Crashed(reason)), has_failed: True }
		(BuildFailed, _) => { ..to(BuildFailed), has_failed: True }
		# The lines that the Runner sent before it read the Stop are old.
		(_, Stopping) => still(run)
		(Building, _) => still({ ..run, log: no_log })
		(Built, Building) => ask_runner({ ..run, stage: Starting, wants: Goes }, Start)
		(Playing, _) => to(Playing)
		(Paused(steps), _) => to(Paused(steps))
		(Idle, _) | (Built, _) | (Starting, _) => still(run)
	}
}

# The JSON of a Command is the last member of its line.
log_line_of : { from : Str, text : Str, line : Str } -> Run.LogLine
log_line_of = |{ from, text, line }| match from {
	"build" => { from: Build, text }
	"game" => { from: Game, text }
	"command" => {
		command = line.split_first("\"command\":").map_ok(|{ after, .. }| after) ?? line
		{ from: if (command.starts_with("{\"Tell")) PortMessage else Command, text: command.drop_suffix("}") }
	}
	_ => { from: Runner, text }
}

note : Run, Str -> Run
note = |run, text| { ..run, log: keep(run.log, { from: Runner, text }) }

keep : Log, Run.LogLine -> Log
keep = |{ lines, lost }, { from, text }| {
	all = lines.append({ from, text: cut(in_font(text)) })
	if all.len() <= log_limit {
		return { lines: all, lost }
	}
	# A game can send many Commands in each step, and the reason of a crash must stay. A
	# cut removes a quarter, so a full log does not copy its lines for each new one.
	surplus = all.len() - log_limit * 3 // 4
	without_talk = all.fold(
		{ left: surplus, lines: [] },
		|cut_so_far, line| if cut_so_far.left > 0 and (line.from == Command or line.from == PortMessage) {
			{ ..cut_so_far, left: cut_so_far.left - 1 }
		} else {
			{ ..cut_so_far, lines: cut_so_far.lines.append(line) }
		},
	)
	kept = without_talk.lines.drop_first(without_talk.left)
	{ lines: kept, lost: lost + all.len() - kept.len() }
}

# The code font has no glyph for these. An error of the Roc compiler has the last three.
in_font : Str -> Str
in_font = |text| [("\t", "    "), ("─", "-"), ("✗", "x"), ("●", "*")].fold(text, |so_far, (from, to)| so_far.replace_each(from, to))

cut : Str -> Str
cut = |text| if text.count_utf8_bytes() <= line_limit {
	text
} else {
	bytes = text.to_utf8().take_first(line_limit)
	# A cut in the middle of a character would leave a part of it.
	whole = bytes.find_last_index(|byte| byte < 0x80 or byte >= 0xC0) ?? 0
	"${Str.from_utf8(bytes) ?? Str.from_utf8_lossy(bytes.take_first(whole))}..."
}

on_ask : Run, Run.Ask -> Out
on_ask = |run, ask| match ask {
	# The view that the person saw can be one step old.
	_ if !can_ask(run).contains(ask) => still(run)
	Play => still({ ..run, stage: Saving })
	Stop if run.stage == Saving => still({ ..run, stage: Ready })
	Stop => ask_runner({ ..run, stage: Stopping }, Ask(Stop))
	Pause => ask_runner({ ..run, wants: Holds }, Ask(Pause))
	Resume => ask_runner({ ..run, wants: Goes }, Ask(Resume))
	Step => ask_runner(run, Ask(Step))
}

on_save : Run, [Waiting, Failed, Done] -> Out
on_save = |run, save| match (run.stage, save) {
	(Saving, Failed) => still({ ..run, stage: Ready })
	(Saving, Done) => ask_runner({ ..run, stage: Building }, Build)
	_ => still(run)
}

# What the Runner says after a hello.
greeting : List(Str)
greeting = ["{\"ok\":true,\"protocol\":1,\"project\":null}", "{\"event\":\"state\",\"state\":\"idle\"}"]

Happening : { links : List(Vocabulary.LinkEvent), lines : List(Str), asks : List(Run.Ask), save : [Waiting, Failed, Done] }

nothing : Happening
nothing = { links: [], lines: [], asks: [], save: Done }

hears : List(Str) -> Happening
hears = |lines| { ..nothing, lines }

state : Str -> Happening
state = |name| hears(["{\"event\":\"state\",\"state\":\"${name}\"}"])

# The requests that each step sends to the Runner.
sent : List(Happening) -> List(List(Str))
sent = |happenings| happenings.fold(
	{ run: Run.start("games/inn").run, requests: [] },
	|so_far, happening| {
		{ run, commands, .. } = so_far.run.update(happening)
		requests = commands.keep_oks(
			|command| match command {
				Tell({ port: "runner", msg }) => Ok(msg)
				_ => Err(Other)
			},
		)
		{ run, requests: so_far.requests.append(requests) }
	},
).requests

## Play saves, builds and starts the game, each one after the last one worked.
expect sent([
	{ ..hears(greeting), links: [Opened] },
	{ ..nothing, asks: [Play], save: Waiting },
	{ ..nothing, save: Waiting },
	nothing,
	hears(["{\"ok\":true}", "{\"event\":\"state\",\"state\":\"building\"}"]),
	state("built"),
	state("starting"),
]) == [["{\"op\":\"open\",\"project\":\"games/inn\"}"], [], [], ["{\"op\":\"build\"}"], [], ["{\"op\":\"start\"}"], []]

# Each step of a run that plays, from the click on Play.
playing : List(Happening)
playing = [
	{ ..hears(greeting), links: [Opened] },
	{ ..nothing, asks: [Play] },
	state("building"),
	state("built"),
	state("starting"),
	hears(["{\"event\":\"state\",\"state\":\"playing\",\"steps\":0}"]),
]

paused_at : U64 -> Happening
paused_at = |steps| hears(["{\"event\":\"state\",\"state\":\"paused\",\"steps\":${steps.to_str()}}"])

asks : Run.Ask -> Happening
asks = |ask| { ..nothing, asks: [ask] }

run_after : List(Happening) -> Run
run_after = |happenings| happenings.fold(Run.start("games/inn").run, |run, happening| run.update(happening).run)

# What the person can do after each step, and the status.
shown : List(Happening) -> Str
shown = |happenings| {
	{ can, status, .. } = run_after(happenings).view()
	"${Str.inspect(can)} ${Str.inspect(status)}"
}

## Pause holds the game, Step moves it one step at a time, and a second Pause lets it go on.
expect sent(playing.concat([asks(Pause), paused_at(40), asks(Step), paused_at(41), asks(Resume)])).drop_first(playing.len()) == [["{\"op\":\"pause\"}"], [], ["{\"op\":\"step\"}"], [], ["{\"op\":\"play\"}"]]

## The controls and the status follow the run.
expect {
	actual =
		\\${shown([])}
		\\${shown(playing.take_first(1))}
		\\${shown([{ ..hears(greeting), links: [Opened] }, { ..nothing, asks: [Play], save: Waiting }])}
		\\${shown(playing.take_first(3))}
		\\${shown(playing.take_first(5))}
		\\${shown(playing)}
		\\${shown(playing.append(asks(Pause)))}
		\\${shown(playing.concat([asks(Pause), paused_at(40)]))}
		\\${shown(playing.append(asks(Stop)))}
		\\${shown(playing.concat([asks(Stop), state("stopped")]))}
	actual ==
		\\[] Silent
		\\[Play] Silent
		\\[Stop] Says({ tone: Busy, words: "Saving" })
		\\[Stop] Says({ tone: Busy, words: "Building" })
		\\[Stop, Pause] Says({ tone: Busy, words: "Starting" })
		\\[Stop, Pause] Says({ tone: Live, words: "Running" })
		\\[Stop, Resume] Says({ tone: Live, words: "Running" })
		\\[Stop, Resume, Step] Says({ tone: Calm, words: "Paused, step 40" })
		\\[] Says({ tone: Busy, words: "Stopping" })
		\\[Play] Silent
}

## Stop ends a build or a game. Before the save is done, the Runner has nothing to stop.
expect {
	saving = [{ ..hears(greeting), links: [Opened] }, { ..nothing, asks: [Play], save: Waiting }, asks(Stop), nothing]
	stops = |so_far| sent(so_far.append(asks(Stop))).last()
	(sent(saving).drop_first(1), stops(playing.take_first(3)), stops(playing)) == ([[], [], []], Ok(["{\"op\":\"stop\"}"]), Ok(["{\"op\":\"stop\"}"]))
}

## A build that ends just before the Stop starts no game. The Runner then has nothing to stop, and Play works again.
expect {
	late = playing.take_first(3).concat([asks(Stop), state("built"), hears(["{\"ok\":true}", "{\"ok\":true}", "{\"ok\":false,\"error\":\"nothing runs\"}"])])
	(sent(late).drop_first(4), shown(late)) == ([[], []], "[Play] Silent")
}

log_line : { from : Str, text : Str } -> Str
log_line = |{ from, text }| "{\"event\":\"log\",\"from\":\"${from}\",\"text\":\"${text}\"}"

# True for each step that brought a failure.
alarms : List(Happening) -> List(Bool)
alarms = |happenings| happenings.fold(
	{ run: Run.start("games/inn").run, found: [] },
	|so_far, happening| {
		{ run, has_failed, .. } = so_far.run.update(happening)
		{ run, found: so_far.found.append(has_failed) }
	},
).found

## Each end has its own words, and Play works after it. Only a failure brings an alarm, once.
expect {
	building = playing.take_first(3)
	ending = |steps, line| {
		happenings = steps.concat([hears([line]), nothing])
		"${shown(happenings)} ${Str.inspect(alarms(happenings).drop_first(steps.len()))}"
	}
	actual =
		\\${ending(playing, "{\"event\":\"state\",\"state\":\"ended\",\"code\":0}")}
		\\${ending(playing, "{\"event\":\"state\",\"state\":\"crashed\",\"code\":134}")}
		\\${ending(playing, "{\"event\":\"state\",\"state\":\"crashed\",\"signal\":11}")}
		\\${ending(playing, "{\"event\":\"state\",\"state\":\"crashed\",\"error\":\"the engine is too old\"}")}
		\\${ending(building, "{\"event\":\"state\",\"state\":\"build_failed\",\"code\":1}")}
	actual ==
		\\[Play] Says({ tone: Calm, words: "Ended" }) [False, False]
		\\[Play] Says({ tone: Bad, words: "Crashed, exit code 134" }) [True, False]
		\\[Play] Says({ tone: Bad, words: "Crashed, signal 11" }) [True, False]
		\\[Play] Says({ tone: Bad, words: "Crashed" }) [True, False]
		\\[Play] Says({ tone: Bad, words: "Build failed" }) [True, False]
}

## A save that fails builds nothing.
expect {
	happenings = [{ ..hears(greeting), links: [Opened] }, { ..nothing, asks: [Play], save: Waiting }, { ..nothing, save: Failed }, nothing]
	(sent(happenings).drop_first(1), shown(happenings)) == ([[], [], []], "[Play] Silent")
}

## A state from before this Editor opened its Link changes nothing.
expect shown([{ ..hears([greeting.first() ?? "", "{\"event\":\"state\",\"state\":\"crashed\",\"code\":1}"]), links: [Opened] }]) == "[Play] Silent"

## The log has the build, the game and the Runner in order. A Command keeps its JSON, and a Tell is a Port message. The next build starts a new log.
expect {
	lines = [
		log_line({ from: "build", text: "== roc build" }),
		log_line({ from: "game", text: "a \\\"b\\\"" }),
		"{\"event\":\"log\",\"from\":\"command\",\"steps\":60,\"command\":{\"Tell\":{\"port\":\"clock\",\"msg\":\"tick\"}}}",
		"{\"event\":\"log\",\"from\":\"command\",\"steps\":61,\"command\":\"Quit\"}",
		log_line({ from: "runner", text: "The game ended with exit code 0." }),
	]
	run = run_after(playing.append(hears(lines)))
	again = run_after(playing.concat([hears(lines), state("ended"), asks(Play), state("building")]))
	(run.view().log.lines, again.view().log.lines) == (
		[
			{ from: Build, text: "== roc build" },
			{ from: Game, text: "a \"b\"" },
			{ from: PortMessage, text: "{\"Tell\":{\"port\":\"clock\",\"msg\":\"tick\"}}" },
			{ from: Command, text: "\"Quit\"" },
			{ from: Runner, text: "The game ended with exit code 0." },
		],
		[],
	)
}

## Without a Runner, Play is off and the run says why. A Link that closes opens again once, and a Runner that is gone turns Play off.
expect {
	why = |happenings| {
		{ log, .. } = run_after(happenings).view()
		"${shown(happenings)} ${log.why_empty}"
	}
	closed = playing.append({ ..nothing, links: [Closed] })
	gone = closed.append({ ..nothing, links: [Failed(NotReached("refused"))] })
	opens = run_after(playing).update({ ..nothing, links: [Closed] }).commands == [OpenLink("runner")]
	actual =
		\\${why([{ ..nothing, links: [Failed(NoRunner)] }])}
		\\${shown(closed)} ${Str.inspect(opens)}
		\\${shown(gone)} ${Str.inspect(alarms(gone).last())} ${Str.inspect(run_after(gone).view().log.lines.last().map_ok(|line| line.text))}
		\\${shown(closed.append({ ..hears(greeting), links: [Opened] }))}
	actual ==
		\\[] Says({ tone: Calm, words: "No Runner" }) This Editor has no Runner, so it cannot play the game. Start both with: roc scripts/tools.roc runner <project>
		\\[] Silent True
		\\[] Says({ tone: Bad, words: "The Runner is gone" }) Ok(True) Ok("The Editor cannot reach its Runner (refused), so it cannot play the game. Start the Editor and its Runner again.")
		\\[Play] Silent
}

## A build or a start that the Runner refuses is a failure, and the log has the reason.
expect {
	refused = playing.take_first(2).append(hears(["{\"ok\":true}", "{\"ok\":false,\"error\":\"a build runs already\"}"]))
	(shown(refused), alarms(refused).last(), run_after(refused).view().log.lines) == ("[Play] Says({ tone: Bad, words: \"Build failed\" })", Ok(True), [{ from: Runner, text: "a build runs already" }])
}

## A Runner that cannot open the project turns Play off, and the log has the reason.
expect {
	happenings = [{ ..hears(greeting.append("{\"ok\":false,\"error\":\"there is no folder at games/inn\"}")), links: [Opened] }]
	(shown(happenings), alarms(happenings), run_after(happenings).view().log.lines) == ("[] Says({ tone: Bad, words: \"Play is off\" })", [True], [{ from: Runner, text: "The Runner did not open this project: there is no folder at games/inn" }])
}

## A long log drops the Commands and the Port messages first, and then the oldest lines. It counts what is gone.
expect {
	tells = List.repeat("{\"event\":\"log\",\"from\":\"command\",\"steps\":1,\"command\":{\"Tell\":{\"port\":\"a\",\"msg\":\"b\"}}}", 7000)
	talks = List.repeat(log_line({ from: "game", text: "walks" }), 12000)
	kept = |lines| {
		{ log, .. } = run_after(playing.append(hears([log_line({ from: "build", text: "first" })].concat(lines)))).view()
		(log.lines.len() + log.lost, log.lines.len() <= 6000, log.lines.first().map_ok(|line| line.text))
	}
	(kept(tells), kept(talks)) == ((7001, True, Ok("first")), (12001, True, Ok("walks")))
}

## The lines of the game stay while newer Commands can go.
expect {
	talks = List.repeat(log_line({ from: "game", text: "walks" }), 3000)
	quits = List.repeat("{\"event\":\"log\",\"from\":\"command\",\"steps\":1,\"command\":\"Quit\"}", 3001)
	{ log, .. } = run_after(playing.append(hears(talks.concat(quits)))).view()
	(log.lines.count_if(|line| line.from == Game), log.lines.len() + log.lost) == (3000, 6001)
}

## One very long line is cut, so it cannot fill the log.
expect {
	{ log, .. } = run_after(playing.append(hears([log_line({ from: "game", text: "é".repeat(5000) })]))).view()
	log.lines.map(|{ text, .. }| (text.count_utf8_bytes() <= 4003, text.ends_with("é..."))) == [(True, True)]
}

## The code font has no tab and no signs of the compiler, so a line has others in their place.
expect run_after(playing.append(hears([log_line({ from: "game", text: "a\\tb" }), log_line({ from: "build", text: "── ✗ type mismatch ──" }), log_line({ from: "build", text: "── ● unused ─" })]))).view().log.lines.map(|line| line.text) == ["a    b", "-- x type mismatch --", "-- * unused -"]
