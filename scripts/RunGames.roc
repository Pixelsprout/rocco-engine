import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout

RunGames := [].{
	usage =
		\\usage: roc scripts/tools.roc run-games <frames> <game>...
		\\
		\\Runs each game in examples/ for <frames> frames. A game passes when it
		\\exits with 0 and prints exactly one "Frame Count: <frames>" line on
		\\stdout. It stops at the first game that fails. Each game must already
		\\be linked for this machine. A game in a subfolder, such as
		\\tutorial/01-window, runs 01-window.bin.
		\\
		\\RUN_PREFIX wraps each run, for example "xvfb-run -a" in the Linux image.
		\\It splits on spaces and tabs, as an unquoted shell value does.
		\\
		\\Exit status: 0 when every game passed, 1 when a game failed, 2 when the
		\\target could not be read.

	Options : { frames : U64, games : List(Str) }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		[frames, game, .. as rest] => Ok({ frames: U64.from_str(frames) ? |_| Usage, games: List.join([[game], rest]) })
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match run_games!(options) {
		Ok({}) => Ok({})
		Err(GameFailed) => Err(Exit(1))
		Err(other) => {
			Stderr.line!("run-games: ${Str.inspect(other)}") ?? {}
			Err(Exit(2))
		}
	}

	## The binary suffix, such as "_linux.bin", from the lines of
	## roc scripts/build.roc target.
	binary_suffix : Str -> Try(Str, [NoSuffix])
	binary_suffix = |target_lines| {
		for line in target_lines.split_on("\n") {
			if line.starts_with("suffix=") {
				return Ok(line.drop_prefix("suffix=").drop_suffix("\r"))
			}
		}
		Err(NoSuffix)
	}
}

run_games! : RunGames.Options => Try({}, _)
run_games! = |{ frames, games }| {
	target_lines = Cmd.new("roc").args(["scripts/build.roc", "target"]).capture!()?
	suffix = RunGames.binary_suffix(target_lines)?
	prefix = match Env.var_str!("RUN_PREFIX") {
		Ok(text) => prefix_words(text)
		Err(VarNotFound(_)) => []
		Err(other) => return Err(other)
	}
	# Cmd resolves a relative program against a cwd that differs by OS.
	root = Env.cwd!()?
	for game in games {
		Stdout.line!("== run ${game} for ${frames.to_str()} frames")?
		segments = game.split_on("/")
		dir = segments.fold(root.join("examples"), |path, segment| path.join(segment))
		name = segments.last() ?? game
		binary = dir.join("${name}${suffix}").to_os_str()
		command = match prefix {
			[first, .. as rest] => Cmd.new(OsStr.from_str(first)).args(List.join([rest.map(OsStr.from_str), [binary]]))
			[] => Cmd.new(binary)
		}
		result = command
			.cwd(dir)
			.env("ROCCO_EXIT_AFTER_FRAMES", "${frames.to_str()}")
			.output_limit(NoLimit)
			.run!()
		run = match result {
			Ok(finished) => finished
			Err(CmdErr(err)) => {
				Stderr.line!("FAIL: ${game} did not start: ${err.to_str()}")?
				return Err(GameFailed)
			}
			Err(Interrupted) => return Err(Interrupted)
		}
		stdout = run.stdout_utf8_lossy()
		match verdict({ frames, status: run.status, stdout }) {
			Passed => Stdout.line!("PASS: ${game} exit=0, Frame Count: ${frames.to_str()}")?
			Failed(detail) => {
				for text in [run.stderr_utf8_lossy(), stdout] {
					if !text.is_empty() {
						Stderr.line!(last_lines(text, 40))?
					}
				}
				Stderr.line!("FAIL: ${game} ${detail}")?
				return Err(GameFailed)
			}
		}
	}
	Ok({})
}

prefix_words : Str -> List(Str)
prefix_words = |prefix|
	prefix
		.split_on("\t")
		.join_map(|part| part.split_on(" "))
		.keep_if(|word| !word.is_empty())

last_lines : Str, U64 -> Str
last_lines = |text, count| Str.join_with(text.drop_suffix("\n").split_on("\n").take_last(count), "\n")

# Reads stdout only: sokol can end a long stderr line with no newline, which
# would hide the frame count line.
verdict : { frames : U64, status : [Exited(I32), Signaled(I32)], stdout : Str } -> [Passed, Failed(Str)]
verdict = |{ frames, status, stdout }| {
	expected = "Frame Count: ${frames.to_str()}"
	lines = stdout.split_on("\n").map(|line| line.drop_suffix("\r"))
	count = lines.keep_if(|line| line.starts_with("Frame Count: ")).len()
	status_text = match status {
		Exited(code) => "exit=${code.to_str()}"
		Signaled(signal) => "signal=${signal.to_str()}"
	}
	if status == Exited(0) and count == 1 and lines.contains(expected) {
		Passed
	} else {
		Failed("${status_text}, frame count lines=${count.to_str()}, expected '${expected}'")
	}
}

## The frame count comes first, then one or more games.
expect RunGames.parse(["1", "pong", "tutorial/01-window"]) == Ok({ frames: 1, games: ["pong", "tutorial/01-window"] })

## A frame count with no game is a usage error.
expect RunGames.parse(["1"]) == Err(Usage)

## A frame count that is not a number is a usage error.
expect RunGames.parse(["many", "pong"]) == Err(Usage)

## One exact frame count line and exit 0 pass.
expect verdict({ frames: 30, status: Exited(0), stdout: "start\nFrame Count: 30\n" }) == Passed

## A non-zero exit fails, even with the right line.
expect verdict({ frames: 30, status: Exited(3), stdout: "Frame Count: 30\n" }) == Failed("exit=3, frame count lines=1, expected 'Frame Count: 30'")

## Two frame count lines fail.
expect verdict({ frames: 1, status: Exited(0), stdout: "Frame Count: 1\nFrame Count: 1\n" }) == Failed("exit=0, frame count lines=2, expected 'Frame Count: 1'")

## A frame count other than the one asked for fails.
expect verdict({ frames: 1, status: Exited(0), stdout: "Frame Count: 2\n" }) == Failed("exit=0, frame count lines=1, expected 'Frame Count: 1'")

## A frame count line must start the line.
expect verdict({ frames: 1, status: Exited(0), stdout: "log: Frame Count: 1" }) == Failed("exit=0, frame count lines=0, expected 'Frame Count: 1'")

## A last line with no newline counts.
expect verdict({ frames: 1, status: Exited(0), stdout: "Frame Count: 1" }) == Passed

## A Windows line end counts.
expect verdict({ frames: 1, status: Exited(0), stdout: "a\r\nFrame Count: 1\r\n" }) == Passed

## A game killed by a signal fails.
expect verdict({ frames: 1, status: Signaled(9), stdout: "" }) == Failed("signal=9, frame count lines=0, expected 'Frame Count: 1'")

## The suffix comes from the target lines of build.roc.
expect RunGames.binary_suffix("target=x64glibc\nsuffix=_linux.bin\nhost_lib=platform/targets/x64glibc/libhost.a\nodin_linker=\n") == Ok("_linux.bin")

## Target lines with no suffix line are an error.
expect RunGames.binary_suffix("target=x64glibc\n") == Err(NoSuffix)

## RUN_PREFIX splits into words as the shell splits an unquoted value.
expect prefix_words("  timeout 600  xvfb-run -a\tenv A=1 ") == ["timeout", "600", "xvfb-run", "-a", "env", "A=1"]

## An empty RUN_PREFIX adds no words.
expect prefix_words("") == []

## The tail keeps the last lines and ignores the final newline.
expect last_lines("a\nb\nc\n", 2) == "b\nc"

## The tail of short text is all of it.
expect last_lines("a\nb", 40) == "a\nb"
