app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst", roc: "0.1.0-RC2" }

import pf.OsStr
import pf.Stderr
import CiWait
import RunGames
import TestAll

Tool : [CiWait(CiWait.Options), RunGames(RunGames.Options), Test(TestAll.Options)]

usage =
	\\usage: roc scripts/tools.roc <tool> [<args>]
	\\
	\\Tools:
	\\  ci-wait     Wait for CI and print the output of each failed step.
	\\  run-games   Run each game for some frames and check its frame count.
	\\  test        Run roc check and roc test on each entry file, and the Odin tests.
	\\
	\\Run from the repository root.

parse : List(Str) -> Try(Tool, [Usage(Str)])
parse = |args| match args {
	["ci-wait", .. as rest] => match CiWait.parse(rest) {
		Ok(options) => Ok(CiWait(options))
		Err(Usage) => Err(Usage(CiWait.usage))
	}
	["run-games", .. as rest] => match RunGames.parse(rest) {
		Ok(options) => Ok(RunGames(options))
		Err(Usage) => Err(Usage(RunGames.usage))
	}
	["test", .. as rest] => match TestAll.parse(rest) {
		Ok(options) => Ok(Test(options))
		Err(Usage) => Err(Usage(TestAll.usage))
	}
	_ => Err(Usage(usage))
}

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match parse(args.map(OsStr.display)) {
	Ok(CiWait(options)) => CiWait.run!(options)
	Ok(RunGames(options)) => RunGames.run!(options)
	Ok(Test(options)) => TestAll.run!(options)
	Err(Usage(text)) => {
		Stderr.line!(text) ?? {}
		Err(Exit(2))
	}
}

## A tool name with bad arguments gives that tool's usage.
expect parse(["ci-wait", "--verbose"]) == Err(Usage(CiWait.usage))

## test passes its slices on.
expect parse(["test", "--roc"]) == Ok(Test({ slices: [Roc] }))

## run-games passes its frame count and games on.
expect parse(["run-games", "1", "pong"]) == Ok(RunGames({ frames: 1, games: ["pong"] }))

## An unknown tool gives the list of tools.
expect parse(["deploy"]) == Err(Usage(usage))
