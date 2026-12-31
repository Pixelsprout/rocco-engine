import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Utc

# A stamp is a text that names every input of one host build. A host is current
# only if the files as they are now give the same text again. An error counts as
# a change, because a stale host hides an edit.
HostStamp := [].{

	## One host build. command holds each command with its flags, extra_files
	## the files that those commands read and odin does not report, and library
	## the file that they write. stamp and reads are files of this module.
	Build : { command : Str, extra_files : List(Str), library : Str, stamp : Str, reads : Str }

	## The odin flags that make it write the files that it read to reads.
	report_flags : Build -> List(Str)
	report_flags = |build| ["-export-dependencies:json", "-export-dependencies-file:${build.reads}"]

	## Whether the library is the one that record! saw, from the same inputs.
	is_current! : Build => Bool
	is_current! = |build| match Path.utf8(build.stamp).read_utf8!() {
		Ok(saved) => match describe!(build, stamped_files(saved)) {
			Ok(now) => now == saved
			Err(_) => Bool.False
		}
		Err(_) => Bool.False
	}

	## Call it before a build, so a build that stops halfway leaves no stamp.
	forget! : Build => Try({}, _)
	forget! = |build| {
		for name in [build.stamp, build.reads] {
			match Path.utf8(name).delete!() {
				Ok({}) => {}
				Err(PathErr(NotFound, _)) => {}
				Err(err) => return Err(err)
			}
		}
		Ok({})
	}

	## Call it after a build that began at started. An input that changed since
	## then can be newer than the library, so the build gets no stamp.
	record! : Build, Utc => Try({}, [NoStamp(Str)])
	record! = |build, started| {
		report = Path.utf8(build.reads).read_utf8!() ? |_| NoStamp("odin wrote no ${build.reads}")
		files = files_read(report) ? |_| NoStamp("${build.reads} has an unknown form")
		text = describe!(build, files) ? |problem| NoStamp(Str.inspect(problem))
		for name in stamped_files(text) {
			modified = Path.utf8(name).time_modified!() ? |problem| NoStamp(Str.inspect(problem))
			if modified.is_gte(started) {
				return Err(NoStamp("${name} changed during the build"))
			}
		}
		Path.utf8(build.stamp).write_utf8!(text) ? |problem| NoStamp(Str.inspect(problem))
		Ok({})
	}
}

# Reads the list that odin's -export-dependencies:json writes. It is not valid
# JSON: a comma is missing between the two lists and between the load files.
files_read : Str -> Try(List(Str), [UnknownForm])
files_read = |report| {
	quoted = report.split_on("\n").map(|line| line.trim().drop_suffix(",")).keep_if(|line| line.starts_with("\"") and line.ends_with("\""))
	files = quoted.map(|line| line.drop_prefix("\"").drop_suffix("\""))
	has_lists = report.contains("\"source_files\": [") and report.contains("\"load_files\": [")
	has_engine = files.any(|name| name.ends_with("main.odin") and folder_of(name).ends_with("engine"))
	if (has_lists and has_engine) Ok(files) else Err(UnknownForm)
}

# odin gives absolute paths, with either separator on Windows.
folder_of : Str -> Str
folder_of = |name| {
	bytes = name.to_utf8()
	match bytes.find_last_index(|byte| byte == '/' or byte == '\\') {
		Ok(at) => Str.from_utf8_lossy(bytes.take_first(at))
		Err(NotFound) => "."
	}
}

# odin compiles each .odin file of a folder that fits the target. It reads a
# _test.odin file only for odin test. It assembles .asm and .S files, but its
# report leaves them out.
is_source : Str -> Bool
is_source = |name| (name.ends_with(".odin") and !name.ends_with("_test.odin")) or name.ends_with(".asm") or name.ends_with(".S")

# The stamp of the build with these files. A folder of a source counts whole,
# so a new file and a file that its build tag left out are inputs too.
describe! : HostStamp.Build, List(Str) => Try(Str, _)
describe! = |build, files| {
	var $names = unique(files.keep_if(|name| !is_source(name)).concat(build.extra_files))
	for folder in unique(files.keep_if(is_source).map(folder_of)) {
		for entry in Path.utf8(folder).list!()? {
			name = entry.filename()?.display()
			if is_source(name) {
				$names = $names.append("${folder}/${name}")
			}
		}
	}
	var $lines = []
	for name in $names {
		$lines = $lines.append(file_line(sha256!(name)?, name))
	}
	compiler = compiler!()?
	Ok(stamp_text({ command: build.command, compiler, library: sha256!(build.library)?, file_lines: $lines }))
}

stamp_text : { command : Str, compiler : Str, library : Str, file_lines : List(Str) } -> Str
stamp_text = |{ command, compiler, library, file_lines }|
	Str.join_with(List.join([["command ${command}", "compiler ${compiler}", "library ${library}"], file_lines]), "\n")

file_prefix : Str
file_prefix = "file "

file_line : Str, Str -> Str
file_line = |hash, name| "${file_prefix}${hash} ${name}"

stamped_files : Str -> List(Str)
stamped_files = |text| text.split_on("\n").keep_oks(
	|line| {
		if line.starts_with(file_prefix) {
			line.drop_prefix(file_prefix).split_first(" ").map_ok(|{ after, .. }| after)
		} else {
			Err(NotFound)
		}
	},
)

# Two builds of one compiler commit can print the same version, so the size
# and the time of the program count too. ODIN_ROOT can move the core library.
compiler! : () => Try(Str, _)
compiler! = || {
	version = Cmd.new("odin").args(["version"]).capture!()?.trim()
	root = Cmd.new("odin").args(["root"]).capture!()?.trim()
	program = Path.utf8(odin_program!()?)
	size = program.size_in_bytes!()?
	modified = program.time_modified!()?.to_nanos_since_epoch()
	Ok("${version} in ${root}, ${program.display()} ${size.to_str()} ${modified.to_str()}")
}

odin_program! : () => Try(Str, _)
odin_program! = || {
	path = Env.var_str!("PATH")?
	folders = List.join([path.split_on(":").map(|folder| "${folder}/odin"), path.split_on(";").map(|folder| "${folder}/odin.exe")])
	for name in folders {
		if Path.utf8(name).is_file!() ?? Bool.False {
			return Ok(name)
		}
	}
	Err(NoOdinOnPath)
}

sha256! : Str => Try(Str, _)
sha256! = |name| Ok(Crypto.SHA256.hash(Path.utf8(name).read_bytes!()?).to_hex())

unique : List(Str) -> List(Str)
unique = |names| names.fold([], |kept, name| if (kept.contains(name)) kept else kept.append(name))

# What odin dev-2026-11 wrote, with most of the files left out.
sample_report : Str
sample_report =
	\\{
	\\	"source_files": [
	\\		"/repo/clay/bindings/odin/clay-odin/clay.odin",
	\\		"/repo/engine/app.odin",
	\\		"/repo/engine/main.odin"
	\\	]
	\\
	\\	"load_files": [
	\\		"/repo/engine/shaders/impostor-default.shaderpack"
	\\
	\\		"/repo/platform/shader-tools/wrappers.py"
	\\	]
	\\}
	\\

## Both lists of the report count: the sources and the #load files.
expect files_read(sample_report) == Ok(["/repo/clay/bindings/odin/clay-odin/clay.odin", "/repo/engine/app.odin", "/repo/engine/main.odin", "/repo/engine/shaders/impostor-default.shaderpack", "/repo/platform/shader-tools/wrappers.py"])

## A report that lost a list or the engine gives no stamp.
expect files_read("") == Err(UnknownForm)
expect files_read(Str.join_with(sample_report.split_on("load_files"), "loads")) == Err(UnknownForm)
expect files_read(Str.join_with(sample_report.split_on("main.odin"), "other.odin")) == Err(UnknownForm)

expect folder_of("/repo/engine/app.odin") == "/repo/engine"
expect folder_of("C:\\repo\\engine\\app.odin") == "C:\\repo\\engine"

expect is_source("app.odin")
expect is_source("procs_windows_amd64.asm")
expect !is_source("app_test.odin")
expect !is_source("wrappers.py")

expect unique(["b", "a", "b"]) == ["b", "a"]

sample_stamp = { command: "odin build engine -debug", compiler: "dev-2026-11 /odin 5 9", library: "aa", file_lines: [file_line("bb", "/repo/engine/app.odin"), file_line("cc", "/my repo/wrappers.py")] }

## The stamp gives back its files, also with a space in the path.
expect stamped_files(stamp_text(sample_stamp)) == ["/repo/engine/app.odin", "/my repo/wrappers.py"]

## Each input changes the stamp.
expect stamp_text(sample_stamp) != stamp_text({ ..sample_stamp, command: "odin build engine -debug -o:speed" })
expect stamp_text(sample_stamp) != stamp_text({ ..sample_stamp, compiler: "dev-2026-11 /odin 5 10" })
expect stamp_text(sample_stamp) != stamp_text({ ..sample_stamp, library: "ab" })
expect stamp_text(sample_stamp) != stamp_text({ ..sample_stamp, file_lines: [file_line("bd", "/repo/engine/app.odin"), file_line("cc", "/my repo/wrappers.py")] })
