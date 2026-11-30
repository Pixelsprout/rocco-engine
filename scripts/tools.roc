app [main!] {
	lib: "lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	roc: "0.1.0-RC2",
}

import pf.OsStr
import pf.Stderr
import AllocCheck
import CiWait
import GpuTimingSummary
import HostCheck
import MakeLinuxStubs
import MakeMacosSysroot
import PrePush
import RocPatches
import RunGames
import Sdk
import TestAll
import Worktree

Tool : [
	AllocCheck,
	CiWait(CiWait.Options),
	GpuTimingSummary(GpuTimingSummary.Options),
	HostCheck,
	MakeLinuxStubs(MakeLinuxStubs.Mode),
	MakeMacosSysroot(MakeMacosSysroot.Mode),
	PrePush(PrePush.Options),
	RocPatches(RocPatches.Options),
	RunGames(RunGames.Options),
	Sdk(Sdk.Command),
	Test(TestAll.Options),
	Worktree(Worktree.Options),
]

usage =
	\\usage: roc scripts/tools.roc <tool> [<args>]
	\\
	\\Tools:
	\\  alloc-check          Check the allocations per fixed step of four games.
	\\  ci-wait              Wait for CI and print the output of each failed step.
	\\  gpu-timing-summary   Summarise a D3D11 GPU timing CSV as JSON.
	\\  host-check           Check that linking the games does not rebuild the host library.
	\\  make-linux-stubs     Write or check the x64glibc CRT objects and link stubs.
	\\  make-macos-sysroot   Write, check or audit the macOS link stubs.
	\\  pre-push             Run the checks that catch CI failures before a push.
	\\  roc-patches          Apply the Tour's Roc patches to a copy of the pinned Roc.
	\\  run-games            Run each game for some frames and check its frame count.
	\\  sdk                  Bundle the platform and packages, or a CI candidate SDK.
	\\  test                 Run roc check and roc test on each entry file, and the Odin tests.
	\\  worktree             Add a git worktree, or set one up to build and test, on macOS.
	\\
	\\Run from the repository root.

parse : List(Str) -> Try(Tool, [Usage(Str)])
parse = |args| match args {
	["alloc-check"] => Ok(AllocCheck)
	["alloc-check", ..] => Err(Usage(AllocCheck.usage))
	["ci-wait", .. as rest] => match CiWait.parse(rest) {
		Ok(options) => Ok(CiWait(options))
		Err(Usage) => Err(Usage(CiWait.usage))
	}
	["gpu-timing-summary", .. as rest] => match GpuTimingSummary.parse(rest) {
		Ok(options) => Ok(GpuTimingSummary(options))
		Err(Usage) => Err(Usage(GpuTimingSummary.usage))
	}
	["host-check", .. as rest] => match HostCheck.parse(rest) {
		Ok({}) => Ok(HostCheck)
		Err(Usage) => Err(Usage(HostCheck.usage))
	}
	["make-linux-stubs", .. as rest] => match MakeLinuxStubs.parse(rest) {
		Ok(mode) => Ok(MakeLinuxStubs(mode))
		Err(Usage) => Err(Usage(MakeLinuxStubs.usage))
	}
	["make-macos-sysroot", .. as rest] => match MakeMacosSysroot.parse(rest) {
		Ok(mode) => Ok(MakeMacosSysroot(mode))
		Err(Usage) => Err(Usage(MakeMacosSysroot.usage))
	}
	["pre-push", .. as rest] => match PrePush.parse(rest) {
		Ok(options) => Ok(PrePush(options))
		Err(Usage) => Err(Usage(PrePush.usage))
	}
	["roc-patches", .. as rest] => match RocPatches.parse(rest) {
		Ok(options) => Ok(RocPatches(options))
		Err(Usage) => Err(Usage(RocPatches.usage))
	}
	["run-games", .. as rest] => match RunGames.parse(rest) {
		Ok(options) => Ok(RunGames(options))
		Err(Usage) => Err(Usage(RunGames.usage))
	}
	["sdk", .. as rest] => match Sdk.parse(rest) {
		Ok(command) => Ok(Sdk(command))
		Err(Usage) => Err(Usage(Sdk.usage))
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
	Ok(AllocCheck) => AllocCheck.run!()
	Ok(CiWait(options)) => CiWait.run!(options)
	Ok(GpuTimingSummary(options)) => GpuTimingSummary.run!(options)
	Ok(HostCheck) => HostCheck.run!({})
	Ok(MakeLinuxStubs(mode)) => MakeLinuxStubs.run!(mode)
	Ok(MakeMacosSysroot(mode)) => MakeMacosSysroot.run!(mode)
	Ok(PrePush(options)) => PrePush.run!(options)
	Ok(RocPatches(options)) => RocPatches.run!(options)
	Ok(RunGames(options)) => RunGames.run!(options)
	Ok(Sdk(command)) => Sdk.run!(command)
	Ok(Test(options)) => TestAll.run!(options)
	Ok(Worktree(options)) => Worktree.run!(options)
	Err(Usage(text)) => {
		Stderr.line!(text) ?? {}
		Err(Exit(2))
	}
}

## A tool name with bad arguments gives that tool's usage.
expect parse(["ci-wait", "--verbose"]) == Err(Usage(CiWait.usage))

## host-check takes no arguments.
expect parse(["host-check"]) == Ok(HostCheck)

## alloc-check takes no arguments.
expect parse(["alloc-check", "cards"]) == Err(Usage(AllocCheck.usage))

## roc-patches without apply or check gives its usage.
expect parse(["roc-patches"]) == Err(Usage(RocPatches.usage))

## sdk passes its command on.
expect parse(["sdk", "candidate", "out"]) == Ok(Sdk(Candidate("out")))

## test passes its slices on.
expect parse(["test", "--roc"]) == Ok(Test({ slices: [Roc] }))

## run-games passes its frame count and games on.
expect parse(["run-games", "1", "pong"]) == Ok(RunGames({ frames: 1, games: ["pong"] }))

## An unknown tool gives the list of tools.
expect parse(["deploy"]) == Err(Usage(usage))
