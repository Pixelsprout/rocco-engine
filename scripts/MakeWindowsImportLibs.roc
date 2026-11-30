import pf.Cmd
import pf.Env
import pf.Path
import pf.Stderr
import pf.Stdout
import LinkStubs

MakeWindowsImportLibs := [].{
	usage =
		\\usage: roc scripts/tools.roc make-windows-import-libs [--check]
		\\
		\\Writes one x64win import library in platform/targets/x64win for each .def
		\\file in scripts/windows-import-libs/. scripts/windows-import-libs/README.md
		\\says what a .def file holds and how to change one.
		\\
		\\  --check   rebuild in a temporary folder and fail if a committed library differs
		\\
		\\Both need the pinned Zig.

	Mode : [Write, Check]

	parse : List(Str) -> Try(Mode, [Usage])
	parse = |args| match args {
		[] => Ok(Write)
		["--check"] => Ok(Check)
		_ => Err(Usage)
	}

	run! : Mode => Try({}, [Exit(I32)])
	run! = |mode| match run_mode!(mode) {
		Ok({}) => Ok({})
		Err(Failed(message)) => {
			Stderr.line!(message) ?? {}
			Err(Exit(1))
		}
		Err(other) => {
			Stderr.line!("make-windows-import-libs: ${Str.inspect(other)}") ?? {}
			Err(Exit(1))
		}
	}
}

Definition : { library : Str, exports : List(Str) }

# A .def file by its name without the extension.
Named : { stem : Str, definition : Definition }

sources = "scripts/windows-import-libs"

output = "platform/targets/x64win"

run_mode! : MakeWindowsImportLibs.Mode => Try({}, _)
run_mode! = |mode| {
	definitions = load!()?
	LinkStubs.check_zig!()?
	match mode {
		Write => {
			build!(definitions, Env.cwd!()?.join(output))?
			count = definitions.map(|named| named.definition.exports.len()).sum()
			Stdout.line!("${output}: ${definitions.len().to_str()} import libraries, ${count.to_str()} names")?
			Ok({})
		}
		Check => {
			folder = Env.create_temp_dir!()?
			built = rebuild!(definitions, folder)
			Path.delete_all!(folder)?
			committed = LinkStubs.read_outputs!(Path.utf8(output), |name| name.ends_with(".lib"))?
			differences = stale(definitions.map(|named| named.stem), { built: built?, committed })
			for difference in differences {
				match difference {
					Differs(name) => Stdout.line!("${output}/${name} differs from its .def file")?
					Missing(name) | Unexpected(name) => Stdout.line!("${output}/${name} is missing")?
				}
			}
			if !differences.is_empty() {
				return Err(Failed("Run roc scripts/tools.roc make-windows-import-libs and commit the result."))
			}
			Stdout.line!("${output}: ${definitions.len().to_str()} import libraries match")?
			Ok({})
		}
	}
}

# Reads and checks each .def file, sorted by name.
load! : () => Try(List(Named), _)
load! = || {
	var $names = []
	for entry in Path.utf8(sources).list!()? {
		name = (entry.filename() ? |_| Failed("${entry.display()}: no file name")).display()
		if name.ends_with(".def") {
			$names = $names.append(name)
		}
	}
	var $definitions = []
	for name in LinkStubs.sort_strs($names) {
		path = "${sources}/${name}"
		stem = name.drop_suffix(".def")
		match read_def(stem, Path.utf8(path).read_utf8!()?) {
			Ok(definition) => {
				$definitions = $definitions.append({ stem, definition })
			}
			Err(Invalid(message)) => return Err(Failed("${path}: ${message}"))
		}
	}
	Ok($definitions)
}

rebuild! : List(Named), Path => Try(List(LinkStubs.Output), _)
rebuild! = |definitions, folder| {
	build!(definitions, folder)?
	LinkStubs.read_outputs!(folder, |name| name.ends_with(".lib"))
}

# Zig runs in a temporary folder on bare file names, so no path reaches the
# outputs. out must be absolute.
build! : List(Named), Path => Try({}, _)
build! = |definitions, out| {
	out.create_all!()?
	folder = Env.create_temp_dir!()?
	written = write_libs!(definitions, { folder, out })
	Path.delete_all!(folder)?
	written
}

write_libs! : List(Named), { folder : Path, out : Path } => Try({}, _)
write_libs! = |definitions, { folder, out }| {
	for { stem, definition } in definitions {
		folder.join("${stem}.def").write_utf8!(render(definition))?
		Cmd.new("zig").args(["dlltool", "-m", "i386:x86-64", "-d", "${stem}.def", "-l", "${stem}.lib"]).cwd(folder).call!()?
		folder.join("${stem}.lib").copy!(out.join("${stem}.lib"))?
	}
	Ok({})
}

# Reads the subset of the .def format these files use: one LIBRARY line, then
# EXPORTS, then one name per line. A ; starts a comment.
parse_def : Str -> Try(Definition, [Invalid(Str)])
parse_def = |text| {
	var $library = ""
	var $exports = []
	var $in_exports = False
	for raw in text.split_on("\n") {
		line = match raw.split_first(";") {
			Ok(parts) => parts.before.trim()
			Err(_) => raw.trim()
		}
		if line.is_empty() {
			{}
		} else {
			match library_name(line) {
				Ok(name) =>
					if !$library.is_empty() {
						return Err(Invalid("a .def file has one LIBRARY line"))
					} else {
						$library = name
					}
				Err(_) =>
					if line == "EXPORTS" {
						$in_exports = True
					} else if $in_exports {
						$exports = $exports.append(line)
					} else {
						return Err(Invalid("${line}: names come after EXPORTS"))
					}
			}
		}
	}
	if $library.is_empty() {
		Err(Invalid("a .def file starts with LIBRARY \"<name>.dll\""))
	} else {
		Ok({ library: $library, exports: $exports })
	}
}

read_def : Str, Str -> Try(Definition, [Invalid(Str)])
read_def = |stem, text| validate(stem, parse_def(text)?)

validate : Str, Definition -> Try(Definition, [Invalid(Str)])
validate = |stem, definition| {
	if !definition.library.caseless_ascii_equals("${stem}.dll") {
		return Err(Invalid("the library must be ${stem}.dll, got ${definition.library}"))
	}
	if definition.exports.is_empty() {
		return Err(Invalid("no exports"))
	}
	match definition.exports.find_first(|name| !LinkStubs.is_c_identifier(name)) {
		Ok(name) => return Err(Invalid("${name} is not a C identifier"))
		Err(_) => {}
	}
	if definition.exports != LinkStubs.sort_strs(Set.from_list(definition.exports).to_list()) {
		return Err(Invalid("list each name once, in sorted order"))
	}
	Ok(definition)
}

render : Definition -> Str
render = |definition| {
	lines = List.join([["LIBRARY \"${definition.library}\"", "EXPORTS"], definition.exports])
	"${Str.join_with(lines, "\n")}\n"
}

stale : List(Str), { built : List(LinkStubs.Output), committed : List(LinkStubs.Output) } -> List(LinkStubs.Difference)
stale = |stems, { built, committed }| {
	names = stems.map(|stem| "${stem}.lib")
	LinkStubs.differences({ built, committed: committed.keep_if(|file| names.contains(file.name)) })
}

# LIBRARY, white space, then a quoted name with no quote in it.
library_name : Str -> Try(Str, [NotLibrary])
library_name = |line| {
	rest = line.drop_prefix("LIBRARY")
	quoted = rest.trim_start()
	inner = quoted.drop_prefix("\"").drop_suffix("\"")
	if line.starts_with("LIBRARY") and quoted != rest and quoted.starts_with("\"") and quoted.ends_with("\"") and !inner.is_empty() and !inner.contains("\"") and quoted.count_utf8_bytes() >= 2 {
		Ok(inner)
	} else {
		Err(NotLibrary)
	}
}

ucrtbase =
	\\; The C runtime names the host calls.
	\\LIBRARY "ucrtbase.dll"
	\\EXPORTS
	\\
	\\free
	\\malloc ; sokol
	\\

## The reader keeps the library and the exports and drops comments and blank lines.
expect parse_def(ucrtbase) == Ok({ library: "ucrtbase.dll", exports: ["free", "malloc"] })

## A file checked out with CRLF line ends reads the same.
expect parse_def(ucrtbase.replace_each("\n", "\r\n")) == parse_def(ucrtbase)

## Each rule of the reader has its own message.
expect {
	actual =
		\\export before EXPORTS: ${Str.inspect(parse_def("LIBRARY \"ucrtbase.dll\"\nfree\nEXPORTS\nmalloc\n"))}
		\\second LIBRARY line: ${Str.inspect(parse_def("LIBRARY \"a.dll\"\nLIBRARY \"b.dll\"\nEXPORTS\nfree\n"))}
	expected =
		\\export before EXPORTS: Err(Invalid("free: names come after EXPORTS"))
		\\second LIBRARY line: Err(Invalid("a .def file has one LIBRARY line"))
	actual == expected and parse_def("EXPORTS\nfree\n") == Err(Invalid("a .def file starts with LIBRARY \"<name>.dll\""))
}

## A file is valid when it names its own DLL in any case and lists sorted C identifiers.
expect {
	actual =
		\\ucrtbase: ${Str.inspect(read_def("ucrtbase", ucrtbase).map_ok(|_| {}))}
		\\other case: ${Str.inspect(validate("kernel32", { library: "KERNEL32.dll", exports: ["ExitProcess"] }).map_ok(|_| {}))}
	expected =
		\\ucrtbase: Ok({})
		\\other case: Ok({})
	actual == expected
}

## Zig gets only the library and the exports, so comments never change the bytes.
expect parse_def(ucrtbase).map_ok(render) == Ok("LIBRARY \"ucrtbase.dll\"\nEXPORTS\nfree\nmalloc\n")

## With no arguments it writes; --check compares.
expect {
	actual =
		\\none: ${Str.inspect(MakeWindowsImportLibs.parse([]))}
		\\check: ${Str.inspect(MakeWindowsImportLibs.parse(["--check"]))}
		\\check twice: ${Str.inspect(MakeWindowsImportLibs.parse(["--check", "--check"]))}
		\\unknown: ${Str.inspect(MakeWindowsImportLibs.parse(["--audit"]))}
	expected =
		\\none: Ok(Write)
		\\check: Ok(Check)
		\\check twice: Err(Usage)
		\\unknown: Err(Usage)
	actual == expected
}

## --check finds a library with other bytes and a library that is not
## committed. It skips host.lib and the other built libraries in the folder.
expect {
	built = [{ name: "gdi32.lib", bytes: [1] }, { name: "user32.lib", bytes: [1] }]
	actual =
		\\same: ${Str.inspect(stale(["gdi32", "user32"], { built, committed: built.append({ name: "host.lib", bytes: [7] }) }))}
		\\other bytes: ${Str.inspect(stale(["gdi32", "user32"], { built, committed: [{ name: "gdi32.lib", bytes: [1] }, { name: "user32.lib", bytes: [2] }] }))}
		\\not committed: ${Str.inspect(stale(["gdi32", "user32"], { built, committed: [{ name: "gdi32.lib", bytes: [1] }, { name: "sokol_gfx.lib", bytes: [] }] }))}
	expected =
		\\same: []
		\\other bytes: [Differs("user32.lib")]
		\\not committed: [Missing("user32.lib")]
	actual == expected
}

## Each rule of validate has its own message.
expect {
	rejects = |library, exports| Str.inspect(validate("ucrtbase", { library, exports }).map_ok(|_| {}))
	actual =
		\\other DLL: ${rejects("msvcrt.dll", ["free"])}
		\\not a DLL: ${rejects("ucrtbase", ["free"])}
		\\no exports: ${rejects("ucrtbase.dll", [])}
		\\unsorted: ${rejects("ucrtbase.dll", ["malloc", "free"])}
		\\twice: ${rejects("ucrtbase.dll", ["free", "free"])}
		\\not a C identifier: ${rejects("ucrtbase.dll", ["free", "malloc@8"])}
		\\data export: ${rejects("ucrtbase.dll", ["_environ DATA"])}
	expected =
		\\other DLL: Err(Invalid("the library must be ucrtbase.dll, got msvcrt.dll"))
		\\not a DLL: Err(Invalid("the library must be ucrtbase.dll, got ucrtbase"))
		\\no exports: Err(Invalid("no exports"))
		\\unsorted: Err(Invalid("list each name once, in sorted order"))
		\\twice: Err(Invalid("list each name once, in sorted order"))
		\\not a C identifier: Err(Invalid("malloc@8 is not a C identifier"))
		\\data export: Err(Invalid("_environ DATA is not a C identifier"))
	actual == expected
}
