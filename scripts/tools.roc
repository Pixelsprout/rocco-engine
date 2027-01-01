app [main!] {
	io: "io/main.roc",
	lib: "lib/main.roc",
	parser: "https://github.com/lukewilliamboswell/roc-parser/releases/download/7.0.0/AQYo9jyEyvvZDqbburZzjF2v1H2Ei1PSsipXYeQypWyh.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	project: "../editor/project/main.roc",
	roc: "0.1.0",
	ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.7/EBNZjRmQ5PZiJAE5UMUFePtQFdb1FnsQX1qagVuiCwM9.tar.zst",
}

import pf.OsStr
import pf.Stderr
import AllocCheck
import BasisuCheck
import Bridge
import BridgeCheck
import CiWait
import ForestAssets
import GpuTimingCheck
import GpuTimingSummary
import HostCheck
import MacosSysrootEvidence
import MakeLinuxStubs
import MakeMacosSysroot
import MakeWindowsImportLibs
import PageShot
import PrePush
import Project
import Release
import RocLint
import RocPatches
import RunGames
import Runner
import RunnerCheck
import Screenshot
import Sdk
import ServeFolder
import TestAll
import Tour
import TourContent
import WebPixelCheck
import Worktree

Tool : [
	AllocCheck,
	BasisuCheck,
	Bridge(Bridge.Options),
	BridgeCheck(BridgeCheck.Options),
	CiWait(CiWait.Options),
	ForestAssets,
	GpuTimingCheck(GpuTimingCheck.Options),
	GpuTimingSummary(GpuTimingSummary.Options),
	HostCheck,
	MacosSysrootEvidence(MacosSysrootEvidence.Options),
	MakeLinuxStubs(MakeLinuxStubs.Mode),
	MakeMacosSysroot(MakeMacosSysroot.Mode),
	MakeWindowsImportLibs(MakeWindowsImportLibs.Mode),
	PageShot(PageShot.Options),
	PrePush(PrePush.Options),
	Project(Project.Options),
	Release(Release.Options),
	RocLint(RocLint.Options),
	RocPatches(RocPatches.Options),
	RunGames(RunGames.Options),
	Runner(Runner.Options),
	RunnerCheck,
	Screenshot(Screenshot.Options),
	Sdk(Sdk.Command),
	Serve(ServeFolder.Options),
	Test(TestAll.Options),
	Tour(Tour.Options),
	TourContent,
	WebPixelCheck(WebPixelCheck.Options),
	Worktree(Worktree.Options),
]

usage =
	\\usage: roc scripts/tools.roc <tool> [<args>]
	\\
	\\Tools:
	\\  alloc-check          Check the allocations per fixed step of four games.
	\\  basisu-check         Compare the files in basis_universal/ with upstream.
	\\  bridge               Send one request to a game's Bridge, or run a Relay for a web page.
	\\  bridge-check         Drive twelve games over the Bridge and check the replies and screenshots.
	\\  ci-wait              Wait for CI and print the output of each failed step.
	\\  forest-assets        Fetch verified tree assets and generate the forest terrain.
	\\  gpu-timing-check     Run the D3D11 GPU timestamp fixture on Windows and check its CSV.
	\\  gpu-timing-summary   Summarise a D3D11 GPU timing CSV as JSON.
	\\  host-check           Check that linking the games does not rebuild the host library.
	\\  macos-sysroot-evidence
	\\                       Fetch the evidence for one macOS symbol and add it to the catalog.
	\\  make-linux-stubs     Write or check the x64glibc CRT objects and link stubs.
	\\  make-macos-sysroot   Write, check or audit the macOS link stubs.
	\\  make-windows-import-libs
	\\                       Write or check the x64win import libraries.
	\\  page-shot            Open a web build in Chrome, print its console and save a screenshot.
	\\  pre-push             Run the checks that catch CI failures before a push.
	\\  project              Make a new game from the Editor's Template, or check the Template.
	\\  release              Point an app at the bundle URLs, write the notes, pack and check the docs.
	\\  roc-lint             Check the .roc files for the mechanical Roc style rules.
	\\  roc-patches          Apply the Tour's Roc patches to a copy of the pinned Roc.
	\\  run-games            Run each game for some frames and check its frame count.
	\\  runner               Start the Editor with a Runner, which builds and plays its game.
	\\  runner-check         Build and play a small game through the Runner and check it.
	\\  screenshot           Run a game or its web page with the Bridge and save one frame to a PNG.
	\\  sdk                  Bundle the platform and packages, or a CI candidate SDK.
	\\  serve                Serve a folder, such as a web build, on 127.0.0.1.
	\\  test                 Run roc check and roc test on each entry file, and the Odin tests.
	\\  tour                 Build, pack or check the Tour artifacts.
	\\  tour-content         Check the Tour markers in the Tutorial pages and the Tour step sources.
	\\  web-pixel-check      Compare a native and a web screenshot of one frame.
	\\  worktree             Add a git worktree, or set one up to build and test, on macOS.
	\\
	\\Run from the repository root.

parse : List(Str) -> Try(Tool, [Usage(Str)])
parse = |args| match args {
	["alloc-check"] => Ok(AllocCheck)
	["alloc-check", ..] => Err(Usage(AllocCheck.usage))
	["basisu-check", .. as rest] => match BasisuCheck.parse(rest) {
		Ok({}) => Ok(BasisuCheck)
		Err(Usage) => Err(Usage(BasisuCheck.usage))
	}
	["bridge", .. as rest] => match Bridge.parse(rest) {
		Ok(options) => Ok(Bridge(options))
		Err(Usage) => Err(Usage(Bridge.usage))
	}
	["bridge-check", .. as rest] => match BridgeCheck.parse(rest) {
		Ok(options) => Ok(BridgeCheck(options))
		Err(Usage) => Err(Usage(BridgeCheck.usage))
	}
	["ci-wait", .. as rest] => match CiWait.parse(rest) {
		Ok(options) => Ok(CiWait(options))
		Err(Usage) => Err(Usage(CiWait.usage))
	}
	["gpu-timing-check", .. as rest] => match GpuTimingCheck.parse(rest) {
		Ok(options) => Ok(GpuTimingCheck(options))
		Err(Usage) => Err(Usage(GpuTimingCheck.usage))
	}
	["gpu-timing-summary", .. as rest] => match GpuTimingSummary.parse(rest) {
		Ok(options) => Ok(GpuTimingSummary(options))
		Err(Usage) => Err(Usage(GpuTimingSummary.usage))
	}
	["forest-assets"] => Ok(ForestAssets)
	["host-check", .. as rest] => match HostCheck.parse(rest) {
		Ok({}) => Ok(HostCheck)
		Err(Usage) => Err(Usage(HostCheck.usage))
	}
	["macos-sysroot-evidence", .. as rest] => match MacosSysrootEvidence.parse(rest) {
		Ok(options) => Ok(MacosSysrootEvidence(options))
		Err(Usage) => Err(Usage(MacosSysrootEvidence.usage))
	}
	["make-linux-stubs", .. as rest] => match MakeLinuxStubs.parse(rest) {
		Ok(mode) => Ok(MakeLinuxStubs(mode))
		Err(Usage) => Err(Usage(MakeLinuxStubs.usage))
	}
	["make-macos-sysroot", .. as rest] => match MakeMacosSysroot.parse(rest) {
		Ok(mode) => Ok(MakeMacosSysroot(mode))
		Err(Usage) => Err(Usage(MakeMacosSysroot.usage))
	}
	["make-windows-import-libs", .. as rest] => match MakeWindowsImportLibs.parse(rest) {
		Ok(mode) => Ok(MakeWindowsImportLibs(mode))
		Err(Usage) => Err(Usage(MakeWindowsImportLibs.usage))
	}
	["page-shot", .. as rest] => match PageShot.parse(rest) {
		Ok(options) => Ok(PageShot(options))
		Err(Usage) => Err(Usage(PageShot.usage))
	}
	["pre-push", .. as rest] => match PrePush.parse(rest) {
		Ok(options) => Ok(PrePush(options))
		Err(Usage) => Err(Usage(PrePush.usage))
	}
	["project", .. as rest] => match Project.parse(rest) {
		Ok(options) => Ok(Project(options))
		Err(Usage) => Err(Usage(Project.usage))
	}
	["release", .. as rest] => match Release.parse(rest) {
		Ok(options) => Ok(Release(options))
		Err(Usage) => Err(Usage(Release.usage))
	}
	["roc-lint", .. as rest] => match RocLint.parse(rest) {
		Ok(options) => Ok(RocLint(options))
		Err(Usage) => Err(Usage(RocLint.usage))
	}
	["roc-patches", .. as rest] => match RocPatches.parse(rest) {
		Ok(options) => Ok(RocPatches(options))
		Err(Usage) => Err(Usage(RocPatches.usage))
	}
	["run-games", .. as rest] => match RunGames.parse(rest) {
		Ok(options) => Ok(RunGames(options))
		Err(Usage) => Err(Usage(RunGames.usage))
	}
	["runner", .. as rest] => match Runner.parse(rest) {
		Ok(options) => Ok(Runner(options))
		Err(Usage) => Err(Usage(Runner.usage))
	}
	["runner-check", .. as rest] => match RunnerCheck.parse(rest) {
		Ok({}) => Ok(RunnerCheck)
		Err(Usage) => Err(Usage(RunnerCheck.usage))
	}
	["screenshot", .. as rest] => match Screenshot.parse(rest) {
		Ok(options) => Ok(Screenshot(options))
		Err(Usage) => Err(Usage(Screenshot.usage))
	}
	["sdk", .. as rest] => match Sdk.parse(rest) {
		Ok(command) => Ok(Sdk(command))
		Err(Usage) => Err(Usage(Sdk.usage))
	}
	["serve", .. as rest] => match ServeFolder.parse(rest) {
		Ok(options) => Ok(Serve(options))
		Err(Usage) => Err(Usage(ServeFolder.usage))
	}
	["test", .. as rest] => match TestAll.parse(rest) {
		Ok(options) => Ok(Test(options))
		Err(Usage) => Err(Usage(TestAll.usage))
	}
	["tour", .. as rest] => match Tour.parse(rest) {
		Ok(options) => Ok(Tour(options))
		Err(Usage) => Err(Usage(Tour.usage))
	}
	["tour-content", .. as rest] => match TourContent.parse(rest) {
		Ok({}) => Ok(TourContent)
		Err(Usage) => Err(Usage(TourContent.usage))
	}
	["web-pixel-check", .. as rest] => match WebPixelCheck.parse(rest) {
		Ok(options) => Ok(WebPixelCheck(options))
		Err(Usage) => Err(Usage(WebPixelCheck.usage))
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
	Ok(BasisuCheck) => BasisuCheck.run!({})
	Ok(Bridge(options)) => Bridge.run!(options)
	Ok(BridgeCheck(options)) => BridgeCheck.run!(options)
	Ok(CiWait(options)) => CiWait.run!(options)
	Ok(GpuTimingCheck(options)) => GpuTimingCheck.run!(options)
	Ok(GpuTimingSummary(options)) => GpuTimingSummary.run!(options)
	Ok(ForestAssets) => ForestAssets.run!()
	Ok(HostCheck) => HostCheck.run!({})
	Ok(MacosSysrootEvidence(options)) => MacosSysrootEvidence.run!(options)
	Ok(MakeLinuxStubs(mode)) => MakeLinuxStubs.run!(mode)
	Ok(MakeMacosSysroot(mode)) => MakeMacosSysroot.run!(mode)
	Ok(MakeWindowsImportLibs(mode)) => MakeWindowsImportLibs.run!(mode)
	Ok(PageShot(options)) => PageShot.run!(options)
	Ok(PrePush(options)) => PrePush.run!(options)
	Ok(Project(options)) => Project.run!(options)
	Ok(Release(options)) => Release.run!(options)
	Ok(RocLint(options)) => RocLint.run!(options)
	Ok(RocPatches(options)) => RocPatches.run!(options)
	Ok(RunGames(options)) => RunGames.run!(options)
	Ok(Runner(options)) => Runner.run!(options)
	Ok(RunnerCheck) => RunnerCheck.run!({})
	Ok(Screenshot(options)) => Screenshot.run!(options)
	Ok(Sdk(command)) => Sdk.run!(command)
	Ok(Serve(options)) => ServeFolder.run!(options)
	Ok(Test(options)) => TestAll.run!(options)
	Ok(Tour(options)) => Tour.run!(options)
	Ok(TourContent) => TourContent.run!({})
	Ok(WebPixelCheck(options)) => WebPixelCheck.run!(options)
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

## macos-sysroot-evidence passes its library, symbol and url on.
expect parse(["macos-sysroot-evidence", "AppKit", "_NSApp", "u"]) == Ok(MacosSysrootEvidence({ library: "AppKit", symbol: "_NSApp", url: "u" }))

## alloc-check takes no arguments.
expect parse(["alloc-check", "cards"]) == Err(Usage(AllocCheck.usage))

## roc-patches without apply or check gives its usage.
expect parse(["roc-patches"]) == Err(Usage(RocPatches.usage))

## release check-docs without an asset gives its usage.
expect parse(["release", "check-docs", "docs.tar.gz", "https://r"]) == Err(Usage(Release.usage))

## sdk passes its command on.
expect parse(["sdk", "candidate", "out"]) == Ok(Sdk(Candidate("out")))

## tour passes its command on.
expect parse(["tour", "check", "tour.tar.gz", "--tag", "v1"]) == Ok(Tour(Check({ tar_file: "tour.tar.gz", tag: "v1" })))

## serve passes its folder and port on.
expect parse(["serve", "--port", "0", "build/web"]) == Ok(Serve({ dir: "build/web", port: 0 }))

## page-shot passes its page, image and seconds on.
expect parse(["page-shot", "build/web/08-sound", "out.png", "3"]) == Ok(PageShot({ page: "build/web/08-sound", out: "out.png", seconds: 3 }))

## test passes its slices on.
expect parse(["test", "--roc"]) == Ok(Test({ slices: [Roc] }))

## run-games passes its frame count and games on.
expect parse(["run-games", "1", "pong"]) == Ok(RunGames({ frames: 1, games: ["pong"] }))

## runner passes the Project and the Prefab on.
expect parse(["runner", "examples/prefabs", "prefab/yard"]) == Ok(Runner(WithEditor(["examples/prefabs", "prefab/yard"])))

## screenshot passes its page, game, PNG and steps on.
expect parse(["screenshot", "--web", "pong", "o.png", "60"]) == Ok(Screenshot({ page: Web, game: "pong", out: "o.png", steps: Steps(60), args: [] }))

## tour-content takes only check.
expect parse(["tour-content", "check"]) == Ok(TourContent) and parse(["tour-content"]) == Err(Usage(TourContent.usage))

## bridge-check passes its screenshot path on.
expect parse(["bridge-check", "build/bridge-check/bridge-check.png"]) == Ok(BridgeCheck({ games: Native, out: OutFile("build/bridge-check/bridge-check.png") }))

## web-pixel-check passes its two images on, and one image gives its usage.
expect {
	actual = [parse(["web-pixel-check", "n.png", "w.png"]), parse(["web-pixel-check", "n.png"])]
	actual == [Ok(WebPixelCheck({ native: "n.png", web: "w.png", tolerance: 16, limit: 600 })), Err(Usage(WebPixelCheck.usage))]
}

## gpu-timing-check passes its out folder on.
expect parse(["gpu-timing-check", "--out", "o"]) == Ok(GpuTimingCheck({ out: "o" }))

## An unknown tool gives the list of tools.
expect parse(["deploy"]) == Err(Usage(usage))
