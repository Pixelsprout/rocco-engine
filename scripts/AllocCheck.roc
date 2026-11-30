import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout

AllocCheck := [].{
	usage =
		\\usage: roc scripts/tools.roc alloc-check
		\\
		\\Rebuilds the host with `host --release --track-alloc` and leaves it in
		\\place. Then it builds cards, entity-game, pong and tutorial chapter 10
		\\under --opt=dev and --opt=speed, and runs each one for 240 frames with no
		\\input. Every fixed step after the first 10 must make the game's expected
		\\allocs, as many deallocs and its expected reallocs, with a constant live
		\\block count. A LEAK or BAD Free line in the host report fails the game.
		\\
		\\Run `roc scripts/build.roc inputs` first. Each game opens a window: do
		\\not type into it, because a key press allocates the Input lists.
		\\RUN_PREFIX wraps each run, for example "xvfb-run -a" in the Linux image.
		\\
		\\Exit status: 0 when every game passed, 1 otherwise.

	run! : () => Try({}, [Exit(I32)])
	run! = || match check!() {
		Ok(Passed) => Ok({})
		Ok(Failed) => Err(Exit(1))
		Err(Stopped(message)) => {
			Stderr.line!(message) ?? {}
			Err(Exit(1))
		}
		Err(other) => {
			Stderr.line!("alloc-check: ${Str.inspect(other)}") ?? {}
			Err(Exit(1))
		}
	}
}

# Each count records what the game makes today. None is a target: a change
# that moves a count updates it here, and its commit says why.
#
# cards: the box shell and the cards list. Prepending the Lights grows that
# list without a separate Lights allocation, so it reallocs once.
# entity-game: view makes one list for the leaves of each entity, and
# List.keep_if one list for each root it keeps. Under --opt=dev, List.map
# copies the entity list in each of the 9 stages that map it. With no input
# the player carries no drops, so it is no Group.
# pong: the box shell, the nodes list, the ui list, the scoreboard's children
# and its two cells' children. The realloc is the concat that joins the
# scoreboard, the banner and the hints.
# tutorial/10-animation: its view builds the Nodes, the pickup Draws and
# Colliders, the HUD with its count text, the door Group's children and the
# door's Speakers, and each concat grows a list. Under --opt=dev, Roc
# 0.1.0-RC2 makes one more alloc.
expectations : List({ game : Str, dev_allocs : U64, speed_allocs : U64, reallocs : U64 })
expectations = [
	{ game: "cards", dev_allocs: 2, speed_allocs: 2, reallocs: 1 },
	{ game: "entity-game", dev_allocs: 42, speed_allocs: 33, reallocs: 0 },
	{ game: "pong", dev_allocs: 6, speed_allocs: 6, reallocs: 1 },
	{ game: "tutorial/10-animation", dev_allocs: 11, speed_allocs: 10, reallocs: 4 },
]

# A bare numeric literal would be a Dec, which prints as "240.0".
frames : U64
frames = 240

# A connected gamepad allocates the Input lists.
game_env : List((Str, Str))
game_env = [("ROCCO_EXIT_AFTER_FRAMES", frames.to_str()), ("ROCCO_ALLOC_REPORT", "1"), ("ROCCO_NO_GAMEPADS", "1")]

## Each game stops after 240 frames, prints its alloc lines and ignores gamepads.
expect game_env == [("ROCCO_EXIT_AFTER_FRAMES", "240"), ("ROCCO_ALLOC_REPORT", "1"), ("ROCCO_NO_GAMEPADS", "1")]

# One alloc line of ROCCO_ALLOC_REPORT=1. The times are in tenths of a
# microsecond, because the engine prints them with one decimal.
StepReport : { step : U64, allocs : U64, deallocs : U64, reallocs : U64, live : U64, step_tenths : U64, view_tenths : U64 }

Want : { allocs : U64, reallocs : U64 }

GameRun : { game : Str, opt : [Dev, Speed], want : Want, binary : Str, label : Str }

# Note goes to standard output and Problem to standard error.
Line : [Note(Str), Problem(Str)]

Judgement : { verdict : [Passed, Failed], lines : List(Line) }

check! : () => Try([Passed, Failed], _)
check! = || {
	target_lines = Cmd.new("roc").args(["scripts/build.roc", "target"]).capture!() ? |_| Stopped("FAIL: roc scripts/build.roc target failed")
	target = parse_target(target_lines) ? |_| Stopped("FAIL: roc scripts/build.roc target printed no target line")
	Cmd.new("roc").args(["scripts/build.roc", "host", "--release", "--track-alloc"]).call!() ? |_| Stopped("FAIL: roc scripts/build.roc host --release --track-alloc failed")
	root = (Env.cwd!() ? |_| Stopped("FAIL: the working directory is unavailable")).display()
	run_prefix = match Env.var_str!("RUN_PREFIX") {
		Ok(words) => words
		Err(VarNotFound(_)) => ""
		Err(other) => return Err(Stopped("FAIL: RUN_PREFIX is unreadable: ${Str.inspect(other)}"))
	}
	var $verdict = Passed
	for game_run in plan(target.suffix) {
		dir = "examples/${game_run.game}"
		opt = opt_name(game_run.opt)
		build =
			Cmd.new("roc")
				.args(["build", "--target=${target.roc_target}", "--opt=${opt}", "--output=./${game_run.binary}", "main.roc"])
				.cwd(Path.utf8(dir))
				.stderr(MergeWithStdout)
				.run!()?
		match build.status {
			# Exit 2 is warnings only, such as the dbg in examples/entity-game.
			Exited(0) | Exited(2) => {}
			_ => {
				Stderr.write!(build.stdout_utf8_lossy())?
				return Err(Stopped("FAIL: roc build for ${game_run.label} ended with ${Str.inspect(build.status)}"))
			}
		}
		command = prefixed({ run_prefix, binary: "${root}/${dir}/${game_run.binary}" })
		output =
			Cmd.new(OsStr.from_str(command.program))
				.args(command.args.map(OsStr.from_str))
				.cwd(Path.utf8(dir))
				.envs(game_env.map(|(name, value)| (OsStr.from_str(name), OsStr.from_str(value))))
				.stderr(MergeWithStdout)
				.run!()?
		judged = judge({ label: game_run.label, want: game_run.want, status: output.status, log: output.stdout_utf8_lossy() })
		for line in judged.lines {
			match line {
				Note(text) => Stdout.line!(text)?
				Problem(text) => Stderr.line!(text)?
			}
		}
		if judged.verdict == Failed {
			$verdict = Failed
		}
	}
	Ok($verdict)
}

plan : Str -> List(GameRun)
plan = |suffix| {
	name = |game, opt| {
		folder = game.split_on("/").last() ?? game
		"${folder}_alloc_${opt_name(opt)}${suffix}"
	}
	expectations
		.map(
			|{ game, dev_allocs, speed_allocs, reallocs }| [
				{ game, opt: Dev, want: { allocs: dev_allocs, reallocs }, binary: name(game, Dev), label: "${game} --opt=dev" },
				{ game, opt: Speed, want: { allocs: speed_allocs, reallocs }, binary: name(game, Speed), label: "${game} --opt=speed" },
			],
		)
		.join()
}

opt_name : [Dev, Speed] -> Str
opt_name = |opt| match opt {
	Dev => "dev"
	Speed => "speed"
}

parse_target : Str -> Try({ roc_target : Str, suffix : Str }, [NoTarget(Str)])
parse_target = |text| {
	value = |key| text.split_on("\n").find_first(|line| line.starts_with("${key}=")).map_ok(|line| line.drop_prefix("${key}="))
	match (value("target"), value("suffix")) {
		(Ok(roc_target), Ok(suffix)) if !roc_target.is_empty() => Ok({ roc_target, suffix })
		_ => Err(NoTarget(text))
	}
}

# RUN_PREFIX splits on spaces, as the shell split it.
prefixed : { run_prefix : Str, binary : Str } -> { program : Str, args : List(Str) }
prefixed = |{ run_prefix, binary }| match run_prefix.split_on(" ").keep_if(|word| !word.is_empty()) {
	[program, .. as args] => { program, args: args.append(binary) }
	[] => { program: binary, args: [] }
}

judge : { label : Str, want : Want, status : [Exited(I32), Signaled(I32)], log : Str } -> Judgement
judge = |{ label, want, status, log }| {
	lines = log_lines(log)
	failed = |printed| { verdict: Failed, lines: printed.map(|text| Problem(text)) }
	match status {
		Exited(0) => {}
		Exited(code) => return failed(lines.take_last(crash_tail).append("FAIL: ${label} exited with ${code.to_str()}"))
		Signaled(signal) => return failed(lines.take_last(crash_tail).append("FAIL: ${label} stopped on signal ${signal.to_str()}"))
	}
	leaks = lines.keep_if(|line| line.starts_with("LEAK") or line.starts_with("BAD Free"))
	if !leaks.is_empty() {
		return failed(leaks.append("FAIL: ${label} has a host leak or bad free"))
	}
	var $reports = []
	for line in lines {
		match parse_report(line) {
			Ok(report) if report.step > warmup_steps => {
				$reports = $reports.append(report)
			}
			Ok(_) | Err(NotAReport) => {}
			Err(BadReport(bad)) => return failed(["FAIL: ${label} printed a bad alloc line: ${bad}"])
		}
	}
	match $reports.first() {
		Err(ListWasEmpty) => failed(["no steps after the first ${warmup_steps.to_str()}", "FAIL: ${label} has no steps to check"])
		Ok(first) => {
			live = first.live
			drifted = $reports.keep_if(|report| report.allocs != want.allocs or report.deallocs != want.allocs or report.reallocs != want.reallocs or report.live != live)
			expected = "expected ${want.allocs.to_str()} ${want.allocs.to_str()} ${want.reallocs.to_str()} ${live.to_str()}"
			drift_lines = drifted.take_first(5).map(|report| Problem("step ${report.step.to_str()}: allocs=${report.allocs.to_str()} deallocs=${report.deallocs.to_str()} reallocs=${report.reallocs.to_str()} live=${report.live.to_str()}, ${expected}"))
			checked = $reports.len()
			step_tenths = $reports.map(|report| report.step_tenths).sum()
			view_tenths = $reports.map(|report| report.view_tenths).sum()
			summary = Note("${checked.to_str()} steps, live=${live.to_str()}, mean step ${mean_text({ total_tenths: step_tenths, count: checked })} us, mean view ${mean_text({ total_tenths: view_tenths, count: checked })} us")
			if drifted.is_empty() {
				{ verdict: Passed, lines: [summary, Note("PASS: ${label}")] }
			} else {
				{ verdict: Failed, lines: List.join([drift_lines, [summary, Problem("FAIL: ${label}. ${hands_off}")]]) }
			}
		}
	}
}

# The lines of a captured log, without the empty line after its last newline.
log_lines : Str -> List(Str)
log_lines = |log| {
	lines = log.split_on("\n").map(|line| line.drop_suffix("\r"))
	if (lines.last() == Ok("")) lines.drop_last(1) else lines
}

crash_tail = 20

hands_off = "Each extra alloc and dealloc pair is usually a held or pressed key: keep your hands off the game window."

# The steps before the first checked step, while the game starts.
warmup_steps = 10

# The mean of a total in tenths over count, rounded to one decimal.
mean_text : { total_tenths : U64, count : U64 } -> Str
mean_text = |{ total_tenths, count }| {
	tenths = (total_tenths * 2 + count) // (count * 2)
	"${(tenths // 10).to_str()}.${(tenths % 10).to_str()}"
}

parse_report : Str -> Try(StepReport, [NotAReport, BadReport(Str)])
parse_report = |line| {
	bad = |_| BadReport(line)
	match line.trim().split_on(" ") {
		["alloc", step, allocs, deallocs, reallocs, live, step_us, view_us] =>
			Ok({
				step: count_field(step, { key: "step" }) ? bad,
				allocs: count_field(allocs, { key: "allocs" }) ? bad,
				deallocs: count_field(deallocs, { key: "deallocs" }) ? bad,
				reallocs: count_field(reallocs, { key: "reallocs" }) ? bad,
				live: count_field(live, { key: "live" }) ? bad,
				step_tenths: tenths_field(step_us, { key: "step_us" }) ? bad,
				view_tenths: tenths_field(view_us, { key: "view_us" }) ? bad,
			})
		["alloc", ..] => Err(BadReport(line))
		_ => Err(NotAReport)
	}
}

count_field : Str, { key : Str } -> Try(U64, [BadField])
count_field = |field, { key }| if (field.starts_with("${key}=")) Ok(U64.from_str(field.drop_prefix("${key}=")) ? |_| BadField) else Err(BadField)

# Reads a time with one decimal, such as "12.5", as 125.
tenths_field : Str, { key : Str } -> Try(U64, [BadField])
tenths_field = |field, named| match field.split_on(".") {
	[whole, decimal] if decimal.count_utf8_bytes() == 1 => {
		micros = count_field(whole, named)?
		tenth = U64.from_str(decimal) ? |_| BadField
		Ok(micros * 10 + tenth)
	}
	_ => Err(BadField)
}

## An alloc line gives its counts and its times in tenths of a microsecond.
expect parse_report("alloc step=11 allocs=2 deallocs=2 reallocs=1 live=3 step_us=12.5 view_us=3.0") == Ok({ step: 11, allocs: 2, deallocs: 2, reallocs: 1, live: 3, step_tenths: 125, view_tenths: 30 })

## Other lines are not reports, and an alloc line that does not parse is a bad report.
expect {
	actual =
		\\other: ${Str.inspect(parse_report("Frame Count 240"))}
		\\missing field: ${Str.inspect(parse_report("alloc step=11 allocs=2"))}
		\\bad number: ${Str.inspect(parse_report("alloc step=11 allocs=two deallocs=2 reallocs=1 live=3 step_us=12.5 view_us=3.0"))}
		\\two decimals: ${Str.inspect(parse_report("alloc step=11 allocs=2 deallocs=2 reallocs=1 live=3 step_us=12.55 view_us=3.0"))}
	expected =
		\\other: Err(NotAReport)
		\\missing field: Err(BadReport("alloc step=11 allocs=2"))
		\\bad number: Err(BadReport("alloc step=11 allocs=two deallocs=2 reallocs=1 live=3 step_us=12.5 view_us=3.0"))
		\\two decimals: Err(BadReport("alloc step=11 allocs=2 deallocs=2 reallocs=1 live=3 step_us=12.55 view_us=3.0"))
	actual == expected
}

report_line : { step : U64, allocs : U64, reallocs : U64, live : U64 } -> Str
report_line = |{ step, allocs, reallocs, live }| "alloc step=${step.to_str()} allocs=${allocs.to_str()} deallocs=${allocs.to_str()} reallocs=${reallocs.to_str()} live=${live.to_str()} step_us=4.0 view_us=12.5"

# Steps 1 to 10 allocate more while the game starts. Steps 11 to 13 are steady.
steady_log =
	\\Frame Count 0
	\\${report_line({ step: 1, allocs: 30, reallocs: 9, live: 1 })}
	\\${report_line({ step: 10, allocs: 3, reallocs: 1, live: 2 })}
	\\${report_line({ step: 11, allocs: 2, reallocs: 1, live: 3 })}
	\\${report_line({ step: 12, allocs: 2, reallocs: 1, live: 3 })}
	\\alloc step=13 allocs=2 deallocs=2 reallocs=1 live=3 step_us=5.1 view_us=12.6

judge_cards : [Exited(I32), Signaled(I32)], Str -> Judgement
judge_cards = |status, log| judge({ label: "cards --opt=dev", want: { allocs: 2, reallocs: 1 }, status, log })

## A steady game passes and prints its step count, live blocks and mean times.
expect {
	judged = judge_cards(Exited(0), steady_log)
	judged == { verdict: Passed, lines: [Note("3 steps, live=3, mean step 4.4 us, mean view 12.5 us"), Note("PASS: cards --opt=dev")] }
}

## A step with another alloc count, realloc count or live count fails, and the first five such steps are printed.
expect {
	drifted = [
		report_line({ step: 11, allocs: 2, reallocs: 1, live: 3 }),
		report_line({ step: 12, allocs: 3, reallocs: 1, live: 3 }),
		report_line({ step: 13, allocs: 2, reallocs: 2, live: 3 }),
		report_line({ step: 14, allocs: 2, reallocs: 1, live: 4 }),
		report_line({ step: 15, allocs: 4, reallocs: 1, live: 3 }),
		report_line({ step: 16, allocs: 4, reallocs: 1, live: 3 }),
		report_line({ step: 17, allocs: 4, reallocs: 1, live: 3 }),
	]
	actual = judge_cards(Exited(0), Str.join_with(drifted, "\n"))
	expected = {
		verdict: Failed,
		lines: [
			Problem("step 12: allocs=3 deallocs=3 reallocs=1 live=3, expected 2 2 1 3"),
			Problem("step 13: allocs=2 deallocs=2 reallocs=2 live=3, expected 2 2 1 3"),
			Problem("step 14: allocs=2 deallocs=2 reallocs=1 live=4, expected 2 2 1 3"),
			Problem("step 15: allocs=4 deallocs=4 reallocs=1 live=3, expected 2 2 1 3"),
			Problem("step 16: allocs=4 deallocs=4 reallocs=1 live=3, expected 2 2 1 3"),
			Note("7 steps, live=3, mean step 4.0 us, mean view 12.5 us"),
			Problem("FAIL: cards --opt=dev. Each extra alloc and dealloc pair is usually a held or pressed key: keep your hands off the game window."),
		],
	}
	actual == expected
}

## A log with no step after the warmup fails.
expect {
	warmup_only = Str.join_with([report_line({ step: 9, allocs: 2, reallocs: 1, live: 3 }), report_line({ step: 10, allocs: 2, reallocs: 1, live: 3 })], "\n")
	judge_cards(Exited(0), warmup_only) == { verdict: Failed, lines: [Problem("no steps after the first 10"), Problem("FAIL: cards --opt=dev has no steps to check")] }
}

## A game that exits with an error or a signal fails and prints the end of its output.
expect {
	crashed = Str.join_with(List.join([[steady_log], ["panic: out of memory"]]), "\n")
	tail = |judged| Str.inspect(judged.lines.take_last(3))
	actual =
		\\exit 1: ${Str.inspect(judge_cards(Exited(1), crashed).verdict)} ${tail(judge_cards(Exited(1), crashed))}
		\\signal 11: ${tail(judge_cards(Signaled(11), crashed))}
		\\printed: ${judge_cards(Exited(1), crashed).lines.len().to_str()}
	expected =
		\\exit 1: Failed [Problem("alloc step=13 allocs=2 deallocs=2 reallocs=1 live=3 step_us=5.1 view_us=12.6"), Problem("panic: out of memory"), Problem("FAIL: cards --opt=dev exited with 1")]
		\\signal 11: [Problem("alloc step=13 allocs=2 deallocs=2 reallocs=1 live=3 step_us=5.1 view_us=12.6"), Problem("panic: out of memory"), Problem("FAIL: cards --opt=dev stopped on signal 11")]
		\\printed: 8
	actual == expected
}

## A long crash log prints only its last 20 lines.
expect {
	long_log = Str.join_with(List.repeat("frame", 30), "\n")
	judge_cards(Exited(1), long_log).lines.len() == 21
}

## A host leak or bad free fails, even when every step is steady.
expect {
	leaky = Str.join_with([steady_log, "LEAK 64 bytes at engine/app.odin(10:2)", "BAD Free at engine/app.odin(12:4)"], "\n")
	expected = [
		Problem("LEAK 64 bytes at engine/app.odin(10:2)"),
		Problem("BAD Free at engine/app.odin(12:4)"),
		Problem("FAIL: cards --opt=dev has a host leak or bad free"),
	]
	judge_cards(Exited(0), leaky) == { verdict: Failed, lines: expected }
}

## Each game runs under --opt=dev and --opt=speed, into a binary named for the last folder of the game.
expect {
	runs = plan(".bin")
	actual =
		\\runs: ${runs.len().to_str()}
		\\first: ${Str.inspect(runs.first())}
		\\last: ${Str.inspect(runs.last())}
	expected =
		\\runs: 8
		\\first: Ok({ binary: "cards_alloc_dev.bin", game: "cards", label: "cards --opt=dev", opt: Dev, want: { allocs: 2, reallocs: 1 } })
		\\last: Ok({ binary: "10-animation_alloc_speed.bin", game: "tutorial/10-animation", label: "tutorial/10-animation --opt=speed", opt: Speed, want: { allocs: 10, reallocs: 4 } })
	actual == expected
}

## The target lines of build.roc give the Roc target and the binary suffix.
expect {
	lines =
		\\target=x64win
		\\suffix=.exe
		\\host_lib=platform/targets/x64win/host.lib
		\\odin_linker=msvc
	parse_target(lines) == Ok({ roc_target: "x64win", suffix: ".exe" })
}

## Target lines with no target are refused.
expect parse_target("suffix=.bin\n") == Err(NoTarget("suffix=.bin\n"))

## RUN_PREFIX words go before the game binary.
expect {
	actual =
		\\none: ${Str.inspect(prefixed({ run_prefix: "", binary: "/repo/cards.bin" }))}
		\\xvfb: ${Str.inspect(prefixed({ run_prefix: " timeout 600  xvfb-run -a ", binary: "/repo/cards.bin" }))}
	expected =
		\\none: { args: [], program: "/repo/cards.bin" }
		\\xvfb: { args: ["600", "xvfb-run", "-a", "/repo/cards.bin"], program: "timeout" }
	actual == expected
}

## An alloc line that does not parse fails.
expect {
	garbled = Str.join_with([steady_log, "alloc step=14 allocs=2"], "\n")
	judge_cards(Exited(0), garbled) == { verdict: Failed, lines: [Problem("FAIL: cards --opt=dev printed a bad alloc line: alloc step=14 allocs=2")] }
}
