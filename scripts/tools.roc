app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst", roc: "0.1.0-RC2" }

import pf.OsStr
import pf.Stderr
import CiWait
import Release
import RocPatches
import TestAll

Tool : [CiWait(CiWait.Options), Release(Release.Options), RocPatches(RocPatches.Options), Test(TestAll.Options)]

usage =
	\\usage: roc scripts/tools.roc <tool> [<args>]
	\\
	\\Tools:
	\\  ci-wait       Wait for CI and print the output of each failed step.
	\\  release       Point an app at the bundle URLs, write the notes, pack and check the docs.
	\\  roc-patches   Apply the Tour's Roc patches to a copy of the pinned Roc.
	\\  test          Run roc check and roc test on each entry file, and the Odin tests.
	\\
	\\Run from the repository root.

parse : List(Str) -> Try(Tool, [Usage(Str)])
parse = |args| match args {
	["ci-wait", .. as rest] => match CiWait.parse(rest) {
		Ok(options) => Ok(CiWait(options))
		Err(Usage) => Err(Usage(CiWait.usage))
	}
	["release", .. as rest] => match Release.parse(rest) {
		Ok(options) => Ok(Release(options))
		Err(Usage) => Err(Usage(Release.usage))
	}
	["roc-patches", .. as rest] => match RocPatches.parse(rest) {
		Ok(options) => Ok(RocPatches(options))
		Err(Usage) => Err(Usage(RocPatches.usage))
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
	Ok(Release(options)) => Release.run!(options)
	Ok(RocPatches(options)) => RocPatches.run!(options)
	Ok(Test(options)) => TestAll.run!(options)
	Err(Usage(text)) => {
		Stderr.line!(text) ?? {}
		Err(Exit(2))
	}
}

## A tool name with bad arguments gives that tool's usage.
expect parse(["ci-wait", "--verbose"]) == Err(Usage(CiWait.usage))

## roc-patches without apply or check gives its usage.
expect parse(["roc-patches"]) == Err(Usage(RocPatches.usage))

## release check-docs without an asset gives its usage.
expect parse(["release", "check-docs", "docs.tar.gz", "https://r"]) == Err(Usage(Release.usage))

## test passes its slices on.
expect parse(["test", "--roc"]) == Ok(Test({ slices: [Roc] }))

## An unknown tool gives the list of tools.
expect parse(["deploy"]) == Err(Usage(usage))
