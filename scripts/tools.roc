app [main!] {
	lib: "lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	roc: "0.1.0-RC2",
	ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.7/EBNZjRmQ5PZiJAE5UMUFePtQFdb1FnsQX1qagVuiCwM9.tar.zst",
}

import pf.OsStr
import pf.Stderr
import Bridge
import CiWait
import GpuTimingSummary
import MakeLinuxStubs
import RocPatches
import TestAll

Tool : [
	Bridge(Bridge.Options),
	CiWait(CiWait.Options),
	GpuTimingSummary(GpuTimingSummary.Options),
	MakeLinuxStubs(MakeLinuxStubs.Mode),
	RocPatches(RocPatches.Options),
	Test(TestAll.Options),
]

usage =
	\\usage: roc scripts/tools.roc <tool> [<args>]
	\\
	\\Tools:
	\\  bridge               Send one request to a game's Bridge, or run a Relay for a web page.
	\\  ci-wait              Wait for CI and print the output of each failed step.
	\\  gpu-timing-summary   Summarise a D3D11 GPU timing CSV as JSON.
	\\  make-linux-stubs     Write or check the x64glibc CRT objects and link stubs.
	\\  roc-patches          Apply the Tour's Roc patches to a copy of the pinned Roc.
	\\  test                 Run roc check and roc test on each entry file, and the Odin tests.
	\\
	\\Run from the repository root.

parse : List(Str) -> Try(Tool, [Usage(Str)])
parse = |args| match args {
	["bridge", .. as rest] => match Bridge.parse(rest) {
		Ok(options) => Ok(Bridge(options))
		Err(Usage) => Err(Usage(Bridge.usage))
	}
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
	Ok(Bridge(options)) => Bridge.run!(options)
	Ok(CiWait(options)) => CiWait.run!(options)
	Ok(GpuTimingSummary(options)) => GpuTimingSummary.run!(options)
	Ok(MakeLinuxStubs(mode)) => MakeLinuxStubs.run!(mode)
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

## test passes its slices on.
expect parse(["test", "--roc"]) == Ok(Test({ slices: [Roc] }))

## An unknown tool gives the list of tools.
expect parse(["deploy"]) == Err(Usage(usage))
