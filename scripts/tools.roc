app [main!] {
	lib: "lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	roc: "0.1.0-RC2",
}

import pf.OsStr
import pf.Stderr
import CiWait
import GpuTimingSummary
import MakeLinuxStubs
import MakeWindowsImportLibs
import RocPatches
import RunGames
import TestAll

Tool : [
	CiWait(CiWait.Options),
	GpuTimingSummary(GpuTimingSummary.Options),
	MakeLinuxStubs(MakeLinuxStubs.Mode),
	MakeWindowsImportLibs(MakeWindowsImportLibs.Mode),
	RocPatches(RocPatches.Options),
	RunGames(RunGames.Options),
	Test(TestAll.Options),
]

usage =
	\\usage: roc scripts/tools.roc <tool> [<args>]
	\\
	\\Tools:
	\\  ci-wait              Wait for CI and print the output of each failed step.
	\\  gpu-timing-summary   Summarise a D3D11 GPU timing CSV as JSON.
	\\  make-linux-stubs     Write or check the x64glibc CRT objects and link stubs.
	\\  make-windows-import-libs
	\\                       Write or check the x64win import libraries.
	\\  roc-patches          Apply the Tour's Roc patches to a copy of the pinned Roc.
	\\  run-games            Run each game for some frames and check its frame count.
	\\  test                 Run roc check and roc test on each entry file, and the Odin tests.
	\\
	\\Run from the repository root.

parse : List(Str) -> Try(Tool, [Usage(Str)])
parse = |args| match args {
	["ci-wait", .. as rest] => match CiWait.parse(rest) {
		Ok(options) => Ok(CiWait(options))
		Err(Usage) => Err(Usage(CiWait.usage))
	}
	["gpu-timing-summary", .. as rest] => match GpuTimingSummary.parse(rest) {
		Ok(options) => Ok(GpuTimingSummary(options))
		Err(Usage) => Err(Usage(GpuTimingSummary.usage))
	}
	["make-linux-stubs", .. as rest] => match MakeLinuxStubs.parse(rest) {
		Ok(mode) => Ok(MakeLinuxStubs(mode))
		Err(Usage) => Err(Usage(MakeLinuxStubs.usage))
	}
	["make-windows-import-libs", .. as rest] => match MakeWindowsImportLibs.parse(rest) {
		Ok(mode) => Ok(MakeWindowsImportLibs(mode))
		Err(Usage) => Err(Usage(MakeWindowsImportLibs.usage))
	}
	["roc-patches", .. as rest] => match RocPatches.parse(rest) {
		Ok(options) => Ok(RocPatches(options))
		Err(Usage) => Err(Usage(RocPatches.usage))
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
	Ok(GpuTimingSummary(options)) => GpuTimingSummary.run!(options)
	Ok(MakeLinuxStubs(mode)) => MakeLinuxStubs.run!(mode)
	Ok(MakeWindowsImportLibs(mode)) => MakeWindowsImportLibs.run!(mode)
	Ok(RocPatches(options)) => RocPatches.run!(options)
	Ok(RunGames(options)) => RunGames.run!(options)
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

## test passes its slices on.
expect parse(["test", "--roc"]) == Ok(Test({ slices: [Roc] }))

## run-games passes its frame count and games on.
expect parse(["run-games", "1", "pong"]) == Ok(RunGames({ frames: 1, games: ["pong"] }))

## An unknown tool gives the list of tools.
expect parse(["deploy"]) == Err(Usage(usage))
