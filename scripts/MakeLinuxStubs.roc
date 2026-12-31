import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.Text
import LinkStubs

MakeLinuxStubs := [].{
	usage =
		\\usage: roc scripts/tools.roc make-linux-stubs [--check | --audit [<archive>...]]
		\\
		\\Writes the x64glibc CRT objects and link stubs in platform/targets/x64glibc
		\\from scripts/linux-stubs/. scripts/linux-stubs/README.md says what a stub
		\\holds and how to change the catalog, scripts/linux-stubs/stubs.json.
		\\
		\\  --check   rebuild in a temporary folder and fail if a committed file differs
		\\  --audit   list the references in the archives in platform/targets/x64glibc,
		\\            and in each <archive>, that the catalog lacks
		\\
		\\Writing and --check need the pinned Zig. The audit needs only nm.

	Mode : [Write, Check, Audit(List(Str))]

	parse : List(Str) -> Try(Mode, [Usage])
	parse = |args| match args {
		[] => Ok(Write)
		["--check"] => Ok(Check)
		["--audit", .. as archives] if !archives.any(|archive| archive.starts_with("--")) => Ok(Audit(archives))
		_ => Err(Usage)
	}

	run! : Mode => Try({}, [Exit(I32)])
	run! = |mode| match run_mode!(mode) {
		Ok(Passed) => Ok({})
		Ok(Found) => Err(Exit(1))
		Err(Failed(message)) => {
			Stderr.line!(message) ?? {}
			Err(Exit(1))
		}
		Err(other) => {
			Stderr.line!("make-linux-stubs: ${Str.inspect(other)}") ?? {}
			Err(Exit(1))
		}
	}
}

# A stub, from the catalog after validate.
Stub : { soname : Str, functions : List(Str), objects : List({ name : Str, size : U64 }) }

# The catalog as Json.parse reads it.
Catalog : {
	schema_version : U64,
	target : Str,
	libraries : List({ soname : Str, functions : List(Str), objects ?: List({ name : Str, size : U64 }) }),
}

sources = "scripts/linux-stubs"

catalog_path = "${sources}/stubs.json"

output = "platform/targets/x64glibc"

crt_objects = ["Scrt1", "crti", "crtn"]

audited = ["libhost.a", "sokol_app.a", "sokol_gfx.a", "sokol_glue.a", "sokol_log.a", "clay.a", "miniaudio.a", "bc7.a"]

target = "x86_64-linux-gnu"

zig_flags = ["-target", target, "-g0"]

# The Roc app defines roc_ names. lld relaxes the host's TLS calls to
# __tls_get_addr away, so no stub needs it.
audit_skips = ["roc_", "__tls_get_addr"]

key_rules = [
	{ shape: "", keys: ["schema_version", "target", "libraries"] },
	{ shape: "libraries[]", keys: ["soname", "functions", "objects"] },
	{ shape: "libraries[].objects[]", keys: ["name", "size"] },
]

validate : Str -> Try(List(Stub), [Invalid(Str)])
validate = |json| {
	catalog : Catalog
	catalog = Json.parse(json) ? |_| Invalid("the catalog needs schema_version, target and libraries, each library a soname, functions and optional objects")
	LinkStubs.check_keys(json, key_rules)?
	if catalog.schema_version != 1 or catalog.target != target {
		return Err(Invalid("the catalog must be schema_version 1 for ${target}"))
	}
	var $sonames = []
	var $names = []
	var $stubs = []
	for library in catalog.libraries {
		stub = { soname: library.soname, functions: library.functions, objects: library.?objects ?? [] }
		if !is_soname(stub.soname) {
			return Err(Invalid("${stub.soname}: a soname is lib<name>.so.<version>"))
		}
		if $sonames.contains(stub.soname) {
			return Err(Invalid("${stub.soname}: listed twice"))
		}
		$sonames = $sonames.append(stub.soname)
		match stub.objects.find_first(|record| record.size == 0) {
			Ok(record) => return Err(Invalid("${record.name}: the size must be a positive number of bytes"))
			Err(_) => {}
		}
		for name in names_of(stub) {
			if !LinkStubs.is_c_identifier(name) {
				return Err(Invalid("${name}: not a C identifier"))
			}
			if $names.contains(name) {
				return Err(Invalid("${name}: listed twice"))
			}
			$names = $names.append(name)
		}
		$stubs = $stubs.append(stub)
	}
	Ok($stubs)
}

names_of : Stub -> List(Str)
names_of = |stub| stub.functions.concat(stub.objects.map(|record| record.name))

# lib<name>.so.<version>, where the name has letters, digits, _, + and -.
is_soname : Str -> Bool
is_soname = |soname| match soname.drop_prefix("lib").split_first(".so.") {
	Ok({ before, after }) if soname.starts_with("lib") => {
		name = before.to_utf8()
		version = after.to_utf8()
		!name.is_empty() and name.all(|byte| LinkStubs.is_letter(byte) or LinkStubs.is_digit(byte) or byte == '_' or byte == '+' or byte == '-') and !version.is_empty() and version.all(LinkStubs.is_digit)
	}
	_ => False
}

render : List(Stub) -> List({ soname : Str, text : Str })
render = |stubs| stubs.map(
	|stub| {
		functions = Text.sort(stub.functions).join_map(|name| [".globl ${name}", ".type ${name}, @function", "${name}:", "\tret", ""])
		# The executable copies an object into its own .bss, so the size must match the library's.
		objects = stub.objects.sort_with(|left, right| Text.compare(left.name, right.name)).join_map(
			|{ name, size }| [".globl ${name}", ".type ${name}, @object", ".size ${name}, ${size.to_str()}", "${name}:", "\t.zero ${size.to_str()}", ""],
		)
		data = if (objects.is_empty()) [] else [".data", ""]
		lines = List.join([
			["# Generated by scripts/tools.roc make-linux-stubs. The linker reads it, the program never runs it.", ".text", ""],
			functions,
			data,
			objects,
			[".section .note.GNU-stack,\"\",@progbits"],
		])
		{ soname: stub.soname, text: "${Str.join_with(lines, "\n")}\n" }
	},
)

# Reads `nm -g -P`, which GNU nm and llvm-nm print alike. Weak undefined
# names (w, v) may stay unresolved, so they are not references.
parse_nm : Str -> { undefined : List(Str), defined : List(Str) }
parse_nm = |text| {
	var $undefined = []
	var $defined = []
	for line in text.split_on("\n") {
		match line.trim().split_on(" ").keep_if(|field| !field.is_empty()) {
			[name, kind, ..] if !line.trim().ends_with(":") =>
				if kind == "U" {
					$undefined = $undefined.append(name)
				} else if kind != "w" and kind != "v" {
					$defined = $defined.append(name)
				}
			_ => {}
		}
	}
	{ undefined: $undefined, defined: $defined }
}

uncovered : List(Stub), { undefined : List(Str), defined : List(Str) } -> List(Str)
uncovered = |stubs, { undefined, defined }| LinkStubs.uncovered({ undefined, defined, known: stubs.join_map(names_of), skip_prefixes: audit_skips })

# A file in the output folder that this tool writes.
is_output : Str -> Bool
is_output = |name| name.contains(".so.") or crt_objects.any(|object| name == "${object}.o")

run_mode! : MakeLinuxStubs.Mode => Try([Passed, Found], _)
run_mode! = |mode| {
	json = Path.utf8(catalog_path).read_utf8!()?
	stubs = match validate(json) {
		Ok(valid) => valid
		Err(Invalid(message)) => return Err(Failed("${catalog_path}: ${message}"))
	}
	match mode {
		Audit(extra) => {
			var $undefined = []
			var $defined = []
			for archive in audited.map(|name| "${output}/${name}").concat(extra) {
				listed = parse_nm(Cmd.new("nm").args(["-g", "-P", OsStr.from_str(archive)]).capture!()?)
				$undefined = $undefined.concat(listed.undefined)
				$defined = $defined.concat(listed.defined)
			}
			missing = uncovered(stubs, { undefined: $undefined, defined: $defined })
			for name in missing {
				Stdout.line!(name)?
			}
			Ok(if (missing.is_empty()) Passed else Found)
		}
		Write => {
			LinkStubs.check_zig!()?
			build!(render(stubs), Env.cwd!()?.join(output))?
			symbols = stubs.join_map(names_of).len()
			Stdout.line!("${output}: ${crt_objects.len().to_str()} CRT objects, ${stubs.len().to_str()} stubs, ${symbols.to_str()} symbols")?
			Ok(Passed)
		}
		Check => {
			LinkStubs.check_zig!()?
			folder = Env.create_temp_dir!()?
			built = rebuild!(stubs, folder)
			Path.delete_all!(folder)?
			committed = LinkStubs.read_outputs!(Path.utf8(output), is_output)?
			differences = LinkStubs.differences({ built: built?, committed })
			for difference in differences {
				match difference {
					Differs(name) => Stdout.line!("${output}/${name} differs from its source")?
					Missing(name) => Stdout.line!("${output}/${name} is missing")?
					Unexpected(name) => Stdout.line!("${output}/${name} is not in the catalog")?
				}
			}
			if !differences.is_empty() {
				return Err(Failed("Run roc scripts/tools.roc make-linux-stubs and commit the result."))
			}
			Stdout.line!("${output}: ${crt_objects.len().to_str()} CRT objects and ${stubs.len().to_str()} stubs match")?
			Ok(Passed)
		}
	}
}

rebuild! : List(Stub), Path => Try(List(LinkStubs.Output), _)
rebuild! = |stubs, folder| {
	build!(render(stubs), folder)?
	LinkStubs.read_outputs!(folder, is_output)
}

# Zig runs in a temporary folder on bare file names, so no path reaches the
# outputs. A stub that left the catalog is deleted, so the committed files
# follow the catalog. out must be absolute.
build! : List({ soname : Str, text : Str }), Path => Try({}, _)
build! = |assembly, out| {
	out.create_all!()?
	sonames = assembly.map(|stub| stub.soname)
	for old in out.list!()? {
		name = (old.filename() ? |_| Failed("${old.display()}: no file name")).display()
		if name.contains(".so.") and !sonames.contains(name) {
			old.delete!()?
		}
	}
	folder = Env.create_temp_dir!()?
	compiled = compile!(assembly, { folder, out })
	Path.delete_all!(folder)?
	compiled
}

compile! : List({ soname : Str, text : Str }), { folder : Path, out : Path } => Try({}, _)
compile! = |assembly, { folder, out }| {
	for name in crt_objects {
		source = "${name}.s"
		Path.utf8("${sources}/${source}").copy!(folder.join(source))?
		zig!(["-c", source, "-o", out.join("${name}.o").display()], folder)?
	}
	for stub in assembly {
		source = "${stub.soname}.s"
		folder.join(source).write_utf8!(stub.text)?
		zig!(["-shared", "-nostdlib", "-s", "-Wl,-soname,${stub.soname}", source, "-o", out.join(stub.soname).display()], folder)?
	}
	Ok({})
}

zig! : List(Str), Path => Try({}, _)
zig! = |args, folder| Cmd.new("zig").args(List.join([["cc"], zig_flags, args]).map(OsStr.from_str)).cwd(folder).call!()

sample_catalog =
	\\{
	\\  "schema_version": 1,
	\\  "target": "x86_64-linux-gnu",
	\\  "libraries": [
	\\    {"soname": "libc.so.6", "functions": ["malloc", "free"], "objects": [{"name": "stderr", "size": 8}]},
	\\    {"soname": "libX11.so.6", "functions": ["XOpenDisplay"]}
	\\  ]
	\\}

rejects : Str, Str -> Try({}, [Invalid(Str)])
rejects = |old, new| validate(sample_catalog.replace_first(old, new)).map_ok(|_| {})

## Each soname gets one assembly stub with its names sorted.
expect {
	expected =
		\\# Generated by scripts/tools.roc make-linux-stubs. The linker reads it, the program never runs it.
		\\.text
		\\
		\\.globl free
		\\.type free, @function
		\\free:
		\\	ret
		\\
		\\.globl malloc
		\\.type malloc, @function
		\\malloc:
		\\	ret
		\\
		\\.data
		\\
		\\.globl stderr
		\\.type stderr, @object
		\\.size stderr, 8
		\\stderr:
		\\	.zero 8
		\\
		\\.section .note.GNU-stack,"",@progbits
		\\
	match validate(sample_catalog) {
		Ok(stubs) => render(stubs).map(|stub| stub.soname) == ["libc.so.6", "libX11.so.6"] and render(stubs).first() == Ok({ soname: "libc.so.6", text: expected })
		Err(_) => False
	}
}

## A library with no objects has no data section.
expect {
	match validate(sample_catalog) {
		Ok(stubs) => render(stubs).keep_if(|stub| stub.soname == "libX11.so.6").all(|stub| !stub.text.contains(".data"))
		Err(_) => False
	}
}

## The sample catalog is valid.
expect validate(sample_catalog).is_ok()

## Each rule of the catalog has its own message.
expect {
	actual =
		\\target: ${Str.inspect(rejects("x86_64-linux-gnu", "aarch64-linux-gnu"))}
		\\unknown key: ${Str.inspect(rejects("[\"XOpenDisplay\"]", "[\"XOpenDisplay\"], \"versions\": [\"GLIBC_2.2.5\"]"))}
		\\no version: ${Str.inspect(rejects("libc.so.6", "libc.so"))}
		\\a path: ${Str.inspect(rejects("libc.so.6", "../libc.so.6"))}
		\\soname twice: ${Str.inspect(rejects("libX11.so.6", "libc.so.6"))}
		\\function twice: ${Str.inspect(rejects("[\"XOpenDisplay\"]", "[\"XOpenDisplay\", \"malloc\"]"))}
		\\no size: ${Str.inspect(rejects("\"size\": 8", "\"size\": 0"))}
		\\object named like a function: ${Str.inspect(rejects("[\"XOpenDisplay\"]", "[\"XOpenDisplay\"], \"objects\": [{\"name\": \"malloc\", \"size\": 8}]"))}
		\\not a C identifier: ${Str.inspect(rejects("[\"malloc\", \"free\"]", "[\"malloc\", \"free\", \"memcpy@GLIBC_2.14\"]"))}
	expected =
		\\target: Err(Invalid("the catalog must be schema_version 1 for x86_64-linux-gnu"))
		\\unknown key: Err(Invalid("libraries[1]: versions is not a known key"))
		\\no version: Err(Invalid("libc.so: a soname is lib<name>.so.<version>"))
		\\a path: Err(Invalid("../libc.so.6: a soname is lib<name>.so.<version>"))
		\\soname twice: Err(Invalid("libc.so.6: listed twice"))
		\\function twice: Err(Invalid("malloc: listed twice"))
		\\no size: Err(Invalid("stderr: the size must be a positive number of bytes"))
		\\object named like a function: Err(Invalid("malloc: listed twice"))
		\\not a C identifier: Err(Invalid("memcpy@GLIBC_2.14: not a C identifier"))
	actual == expected
}

## nm -g -P output gives the undefined and the defined names. Weak undefined
## names may stay unresolved, so they are neither.
expect {
	text =
		\\libhost.a[engine.o]:
		\\malloc U
		\\__gmon_start__ w
		\\engine_step T 0000000000000010 0000000000000020
		\\g_state B 0000000000000000 0000000000000008
		\\roc__main_for_host_1_exposed U
	parse_nm(text) == { undefined: ["malloc", "roc__main_for_host_1_exposed"], defined: ["engine_step", "g_state"] }
}

## The audit skips the roc_ names and __tls_get_addr.
expect {
	match validate(sample_catalog) {
		Ok(stubs) => uncovered(stubs, { undefined: ["malloc", "stderr", "calloc", "XOpenDisplay", "clay_layout", "roc_alloc", "__tls_get_addr"], defined: ["clay_layout"] }) == ["calloc"]
		Err(_) => False
	}
}

## With no arguments it writes; --check and --audit pick the other modes.
expect {
	actual =
		\\none: ${Str.inspect(MakeLinuxStubs.parse([]))}
		\\check: ${Str.inspect(MakeLinuxStubs.parse(["--check"]))}
		\\audit: ${Str.inspect(MakeLinuxStubs.parse(["--audit"]))}
		\\audit archives: ${Str.inspect(MakeLinuxStubs.parse(["--audit", "a.a", "b.a"]))}
		\\check twice: ${Str.inspect(MakeLinuxStubs.parse(["--check", "--check"]))}
		\\check and audit: ${Str.inspect(MakeLinuxStubs.parse(["--audit", "--check"]))}
		\\unknown: ${Str.inspect(MakeLinuxStubs.parse(["--write"]))}
	expected =
		\\none: Ok(Write)
		\\check: Ok(Check)
		\\audit: Ok(Audit([]))
		\\audit archives: Ok(Audit(["a.a", "b.a"]))
		\\check twice: Err(Usage)
		\\check and audit: Err(Usage)
		\\unknown: Err(Usage)
	actual == expected
}
