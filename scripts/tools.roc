app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst", roc: "0.1.0-RC2" }

import pf.OsStr
import pf.Stderr
import CiWait
import HostCheck
import MakeLinuxStubs
import RocPatches
import TestAll

Tool : [CiWait(CiWait.Options), HostCheck, MakeLinuxStubs(MakeLinuxStubs.Mode), RocPatches(RocPatches.Options), Test(TestAll.Options)]

usage =
	\\usage: roc scripts/tools.roc <tool> [<args>]
	\\
	\\Tools:
	\\  ci-wait            Wait for CI and print the output of each failed step.
	\\  host-check         Check that linking the games does not rebuild the host library.
	\\  make-linux-stubs   Write or check the x64glibc CRT objects and link stubs.
	\\  roc-patches        Apply the Tour's Roc patches to a copy of the pinned Roc.
	\\  test               Run roc check and roc test on each entry file, and the Odin tests.
	\\
	\\Run from the repository root.

parse : List(Str) -> Try(Tool, [Usage(Str)])
parse = |args| match args {
	["ci-wait", .. as rest] => match CiWait.parse(rest) {
		Ok(options) => Ok(CiWait(options))
		Err(Usage) => Err(Usage(CiWait.usage))
	}
	["host-check", .. as rest] => match HostCheck.parse(rest) {
		Ok({}) => Ok(HostCheck)
		Err(Usage) => Err(Usage(HostCheck.usage))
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
	Ok(CiWait(options)) => CiWait.run!(options)
	Ok(HostCheck) => HostCheck.run!({})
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

## host-check takes no arguments.
expect parse(["host-check"]) == Ok(HostCheck)

## roc-patches without apply or check gives its usage.
expect parse(["roc-patches"]) == Err(Usage(RocPatches.usage))

## test passes its slices on.
expect parse(["test", "--roc"]) == Ok(Test({ slices: [Roc] }))

## An unknown tool gives the list of tools.
expect parse(["deploy"]) == Err(Usage(usage))
