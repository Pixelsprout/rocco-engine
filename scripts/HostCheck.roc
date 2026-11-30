import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout

HostCheck := [].{
	usage =
		\\usage: roc scripts/tools.roc host-check
		\\
		\\Checks that the games do not rebuild the host library. It records the
		\\host library and the generated glue and Key files, regenerates the glue
		\\and the Key files, runs the tests in platform/Key.roc and links cards,
		\\entity-game and pong, then compares. A Model change in any game must
		\\pass, because the platform never names the game.
		\\
		\\Exit status: 0 when nothing changed, 1 when a file changed or a step
		\\failed, 2 when the host library is missing or a step could not start.

	parse : List(Str) -> Try({}, [Usage])
	parse = |args| if (args.is_empty()) Ok({}) else Err(Usage)

	run! : {} => Try({}, [Exit(I32)])
	run! = |{}| match check!() {
		Ok({ lib, changes }) =>
			if changes.is_empty() {
				Stdout.line!("PASS: ${lib}, the glue and the Key files did not change while the games built") ?? {}
				Ok({})
			} else {
				for change in changes {
					Stderr.line!("FAIL: ${change}") ?? {}
				}
				Err(Exit(1))
			}
		Err(StepFailed(text)) => {
			Stderr.line!("host-check: ${text} failed") ?? {}
			Err(Exit(1))
		}
		Err(MissingHostLib(lib)) => {
			Stderr.line!("host-check: ${lib} is missing. Run roc scripts/build.roc host first.") ?? {}
			Err(Exit(2))
		}
		Err(NoHostLib) => {
			Stderr.line!("host-check: roc scripts/build.roc target printed no host_lib= line") ?? {}
			Err(Exit(2))
		}
		Err(CmdErr(err)) => {
			Stderr.line!("host-check: ${err.to_str()}") ?? {}
			Err(Exit(2))
		}
		Err(other) => {
			Stderr.line!("host-check: ${Str.inspect(other)}") ?? {}
			Err(Exit(2))
		}
	}
}

# The host library's bytes and mtime, and the bytes of the generated files.
Snapshot : { lib : List(U8), lib_time : I128, glue : List(U8), key : List(U8), key_table : List(U8) }

Step : { program : Str, args : List(Str) }

glue_file = "engine/roc_platform_abi.odin"

key_file = "platform/Key.roc"

key_table_file = "engine/key_tags.odin"

# The glue and the Key files regenerate before the games link, so a stale
# generated file shows up as a change.
steps : List(Step)
steps = [
	{ program: "roc", args: ["scripts/build.roc", "glue"] },
	{ program: "roc", args: ["scripts/build.roc", "keys"] },
	{ program: "roc", args: ["test", key_file] },
	{ program: "roc", args: ["scripts/build.roc", "game", "cards"] },
	{ program: "roc", args: ["scripts/build.roc", "game", "entity-game"] },
	{ program: "roc", args: ["scripts/build.roc", "game", "pong"] },
]

host_lib_from : Str -> Try(Str, [NoHostLib])
host_lib_from = |target_text| match target_text.split_on("\n").map(Str.trim).keep_if(|line| line.starts_with("host_lib=")).first() {
	Ok(line) => Ok(line.drop_prefix("host_lib="))
	Err(_) => Err(NoHostLib)
}

changes_between : Str, { before : Snapshot, after : Snapshot } -> List(Str)
changes_between = |lib, { before, after }| List.join([
	if (after.glue == before.glue) [] else ["the glue changed. The platform header is not the one the host was built from."],
	if (after.key == before.key) [] else ["${key_file} was stale. Commit the file that roc scripts/build.roc keys wrote."],
	if (after.key_table == before.key_table) [] else ["${key_table_file} was stale. Commit the file that roc scripts/build.roc keys wrote."],
	if (after.lib == before.lib and after.lib_time == before.lib_time) [] else ["${lib} changed while the games built."],
])

check! : () => Try({ lib : Str, changes : List(Str) }, _)
check! = || {
	target_text = Cmd.new("roc").args(["scripts/build.roc", "target"]).capture!()?
	lib = host_lib_from(target_text)?
	if !(Path.utf8(lib).is_file!() ?? Bool.False) {
		return Err(MissingHostLib(lib))
	}
	before = snapshot!(lib)?
	for step in steps {
		text = Str.join_with(List.join([[step.program], step.args]), " ")
		match Cmd.new(OsStr.from_str(step.program)).args(step.args.map(OsStr.from_str)).stdout(Null).call!() {
			Ok({}) => {}
			Err(BadExitStatus(_)) => return Err(StepFailed(text))
			Err(other) => return Err(other)
		}
	}
	after = snapshot!(lib)?
	Ok({ lib, changes: changes_between(lib, { before, after }) })
}

snapshot! : Str => Try(Snapshot, [PathErr(_, _)])
snapshot! = |lib| {
	lib_path = Path.utf8(lib)
	Ok({
		lib: lib_path.read_bytes!()?,
		lib_time: lib_path.time_modified!()?.to_nanos_since_epoch(),
		glue: Path.utf8(glue_file).read_bytes!()?,
		key: Path.utf8(key_file).read_bytes!()?,
		key_table: Path.utf8(key_table_file).read_bytes!()?,
	})
}

## host-check takes no arguments.
expect HostCheck.parse([]) == Ok({})

## Any argument is a usage error.
expect HostCheck.parse(["--fast"]) == Err(Usage)

## The host library path comes from the host_lib= line of build.roc target.
expect host_lib_from("target=arm64mac\nsuffix=.bin\nhost_lib=platform/targets/arm64mac/libhost.a\nodin_linker=\n") == Ok("platform/targets/arm64mac/libhost.a")

## Windows line ends do not reach the path.
expect host_lib_from("target=x64win\r\nhost_lib=platform/targets/x64win/host.lib\r\n") == Ok("platform/targets/x64win/host.lib")

## Output without a host_lib= line is an error.
expect host_lib_from("target=arm64mac\n") == Err(NoHostLib)

## When nothing changed, there is nothing to report.
expect {
	same = { lib: [1, 2], lib_time: 10, glue: [3], key: [4], key_table: [5] }
	changes_between("libhost.a", { before: same, after: same }) == []
}

## A host library rewritten with the same bytes still counts as rebuilt.
expect {
	before = { lib: [1, 2], lib_time: 10, glue: [3], key: [4], key_table: [5] }
	changes_between("libhost.a", { before, after: { ..before, lib_time: 11 } }) == ["libhost.a changed while the games built."]
}

## Each changed file gives its own message, in a fixed order.
expect {
	before = { lib: [1, 2], lib_time: 10, glue: [3], key: [4], key_table: [5] }
	after = { lib: [9], lib_time: 10, glue: [8], key: [7], key_table: [6] }
	expected = [
		"the glue changed. The platform header is not the one the host was built from.",
		"platform/Key.roc was stale. Commit the file that roc scripts/build.roc keys wrote.",
		"engine/key_tags.odin was stale. Commit the file that roc scripts/build.roc keys wrote.",
		"libhost.a changed while the games built.",
	]
	changes_between("libhost.a", { before, after }) == expected
}
