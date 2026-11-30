app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst", roc: "0.1.0-RC2" }

import pf.OsStr
import pf.Stderr
import CiWait
import TestAll
import Worktree

Tool : [CiWait(CiWait.Options), Test(TestAll.Options), Worktree(Worktree.Options)]

usage =
	\\usage: roc scripts/tools.roc <tool> [<args>]
	\\
	\\Tools:
	\\  ci-wait   Wait for CI and print the output of each failed step.
	\\  test      Run roc check and roc test on each entry file, and the Odin tests.
	\\  worktree  Add a git worktree, or set one up to build and test, on macOS.
	\\
	\\Run from the repository root.

parse : List(Str) -> Try(Tool, [Usage(Str)])
parse = |args| match args {
	["ci-wait", .. as rest] => match CiWait.parse(rest) {
		Ok(options) => Ok(CiWait(options))
		Err(Usage) => Err(Usage(CiWait.usage))
	}
	["test", .. as rest] => match TestAll.parse(rest) {
		Ok(options) => Ok(Test(options))
		Err(Usage) => Err(Usage(TestAll.usage))
	}
	["worktree", .. as rest] => match Worktree.parse(rest) {
		Ok(options) => Ok(Worktree(options))
		Err(Usage) => Err(Usage(Worktree.usage))
	}
	_ => Err(Usage(usage))
}

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match parse(args.map(OsStr.display)) {
	Ok(CiWait(options)) => CiWait.run!(options)
	Ok(Test(options)) => TestAll.run!(options)
	Ok(Worktree(options)) => Worktree.run!(options)
	Err(Usage(text)) => {
		Stderr.line!(text) ?? {}
		Err(Exit(2))
	}
}

## A tool name with bad arguments gives that tool's usage.
expect parse(["ci-wait", "--verbose"]) == Err(Usage(CiWait.usage))

## test passes its slices on.
expect parse(["test", "--roc"]) == Ok(Test({ slices: [Roc] }))

## An unknown tool gives the list of tools.
expect parse(["deploy"]) == Err(Usage(usage))
