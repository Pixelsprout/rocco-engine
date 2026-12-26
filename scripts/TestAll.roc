import pf.Cmd
import pf.OsStr
import pf.Stderr
import pf.Stdout
import TestFiles

TestAll := [].{
	usage =
		\\usage: roc scripts/tools.roc test [--packages] [--roc] [--odin]
		\\
		\\Runs the tests. With no slice, it runs every slice. It stops at the
		\\first command that fails.
		\\
		\\  --packages   roc check and roc test on each package
		\\  --roc        roc check and roc test on the tools, the build script,
		\\               each example and each check app
		\\  --odin       the Odin tests that run the same on every OS
		\\
		\\The engine tests link the debug sokol archives for this machine, so
		\\run roc scripts/tools.roc worktree setup first.
		\\
		\\Exit status: 0 when every test passed, 1 when a command failed, 2 when
		\\a command could not start or a slice found no entry file.

	Slice : [Packages, Roc, Odin]

	Options : { slices : List(Slice) }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| {
		var $named = []
		for arg in args {
			slice = match arg {
				"--packages" => Packages
				"--roc" => Roc
				"--odin" => Odin
				_ => return Err(Usage)
			}
			$named = $named.append(slice)
		}
		Ok({ slices: if ($named.is_empty()) every_slice else every_slice.keep_if(|slice| $named.contains(slice)) })
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match run_slices!(options.slices) {
		Ok({}) => Ok({})
		Err(CommandFailed(text)) => {
			Stderr.line!("test: ${text} failed") ?? {}
			Err(Exit(1))
		}
		Err(CmdErr(err)) => {
			Stderr.line!("test: ${err.to_str()}") ?? {}
			Err(Exit(2))
		}
		Err(NoEntryFiles(patterns)) => {
			Stderr.line!("test: no file matches ${Str.join_with(patterns, " ")}. Run from the repository root.") ?? {}
			Err(Exit(2))
		}
		Err(other) => {
			Stderr.line!("test: ${Str.inspect(other)}") ?? {}
			Err(Exit(2))
		}
	}
}

Command : { program : Str, args : List(Str) }

# The packages go first, so a broken package fails before the apps that import it.
every_slice : List(TestAll.Slice)
every_slice = [Packages, Roc, Odin]

# The per-OS variants, such as -linker:msvc on Windows, stay in ci.yml.
odin_tests : List(Command)
odin_tests = [
	{ program: "odin", args: ["test", "engine", "-debug"] },
	# A Spans build compiles other code, so its tests run in a build of their own.
	{ program: "odin", args: ["test", "engine", "-debug", "-define:ROCCO_SPANS=true"] },
	{ program: "odin", args: ["test", "engine/arenas", "-debug", "-vet", "-strict-style"] },
	# wasm32 builds use the heap arenas, so a native run tests them too.
	{ program: "odin", args: ["test", "engine/arenas", "-debug", "-vet", "-strict-style", "-define:ROCCO_ARENAS_HEAP=true"] },
	{ program: "odin", args: ["test", "extensions/websocket", "-debug", "-vet", "-strict-style"] },
]

# roc test still prints that its tests passed when roc check fails, so each
# file gets both.
roc_checks : List(Str) -> List(Command)
roc_checks = |files| files.join_map(|file| [{ program: "roc", args: ["check", file] }, { program: "roc", args: ["test", file] }])

run_slices! : List(TestAll.Slice) => Try({}, _)
run_slices! = |slices| {
	for slice in slices {
		commands = match slice {
			Packages => roc_checks(entry_files!(TestFiles.package_entry_files)?)
			Roc => roc_checks(entry_files!(TestFiles.roc_entry_files)?)
			Odin => odin_tests
		}
		for command in commands {
			text = Str.join_with(List.join([[command.program], command.args]), " ")
			Stdout.line!("== ${text}")?
			match Cmd.new(OsStr.from_str(command.program)).args(command.args.map(OsStr.from_str)).call!() {
				Ok({}) => {}
				Err(BadExitStatus(_)) => return Err(CommandFailed(text))
				Err(other) => return Err(other)
			}
		}
	}
	Ok({})
}

entry_files! : List(Str) => Try(List(Str), _)
entry_files! = |patterns| {
	files = TestFiles.expand!(patterns)?
	if (files.is_empty()) Err(NoEntryFiles(patterns)) else Ok(files)
}

## With no slice, every slice runs.
expect TestAll.parse([]) == Ok({ slices: [Packages, Roc, Odin] })

## Named slices run in the fixed order, once each.
expect TestAll.parse(["--odin", "--packages", "--odin"]) == Ok({ slices: [Packages, Odin] })

## An unknown option is a usage error.
expect TestAll.parse(["--all"]) == Err(Usage)

## Each file gets roc check, then roc test, before the next file.
expect {
	expected = [
		{ program: "roc", args: ["check", "scripts/tools.roc"] },
		{ program: "roc", args: ["test", "scripts/tools.roc"] },
		{ program: "roc", args: ["check", "examples/pong/main.roc"] },
		{ program: "roc", args: ["test", "examples/pong/main.roc"] },
	]
	roc_checks(["scripts/tools.roc", "examples/pong/main.roc"]) == expected
}
