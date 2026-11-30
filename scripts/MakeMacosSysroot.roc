import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.Text
import LinkStubs

MakeMacosSysroot := [].{
	usage =
		\\usage: roc scripts/tools.roc make-macos-sysroot [--check | --audit [<archive>...]]
		\\
		\\Writes platform/targets/macos-sysroot from scripts/macos-sysroot/interfaces.json.
		\\It reads no SDK file. scripts/macos-sysroot/PROVENANCE.md says how to change
		\\the catalog.
		\\
		\\  --check   fail if a committed file differs from the catalog
		\\  --audit   list the references in the archives in platform/targets/arm64mac,
		\\            and in each <archive>, that the catalog lacks
		\\
		\\The audit needs the macOS nm.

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
			Stderr.line!("make-macos-sysroot: ${Str.inspect(other)}") ?? {}
			Err(Exit(1))
		}
	}
}

# A library, from the catalog after validate.
Stub : { path : Str, install_name : Str, symbols : List(Str) }

# The optional fields let validate name the missing one.
Source : { url ?: Str, response_sha256 ?: Str, evidence_kind ?: Str }

# The catalog as Json.parse reads it.
Catalog : {
	schema_version : U64,
	target : Str,
	libraries : List({ name : Str, path : Str, install_name : Str, path_sources : List(Str), symbols : List({ name : Str, sources : List(Source) }) }),
}

catalog_path = "scripts/macos-sysroot/interfaces.json"

output = "platform/targets/macos-sysroot"

archives = "platform/targets/arm64mac"

audited = ["libhost.a", "sokol_app.a", "sokol_gfx.a", "sokol_glue.a", "sokol_log.a", "clay.a", "miniaudio.a"]

# The link takes only the compiler-rt members it needs, so most of its
# references never reach the binary. The audit reads only what it defines.
compiler_rt = "libclang_rt.osx.a"

# The Roc app defines _roc names, and the linker makes the selector stubs.
audit_skips = ["_roc", "_objc_msgSend$"]

target = "arm64-macos"

libsystem_path = "usr/lib/libSystem.tbd"

frameworks = "System/Library/Frameworks/"

evidence_kinds = [
	"exact_C_identifier",
	"exact_function_name_in_manpage_synopsis",
	"public_open_source_identifier",
	"public_open_source_ABI_suffix",
]

key_rules = [
	{ shape: "", keys: ["schema_version", "target", "libraries"] },
	{ shape: "libraries[]", keys: ["name", "path", "install_name", "path_sources", "symbols"] },
	{ shape: "libraries[].symbols[]", keys: ["name", "sources"] },
]

# Two rules come from Roc's link. Roc does not pass -syslibroot to ld64.lld,
# so a re-export would resolve against the real disk: a stub has no
# re-exports, and each library the engine uses gets its own stub. Roc adds
# -framework X for each X.framework/X.tbd and -lSystem, never another -l, so
# libobjc is objc.framework with the libobjc install name.
validate : Str -> Try(List(Stub), [Invalid(Str)])
validate = |json| {
	catalog : Catalog
	catalog = Json.parse(json) ? |_| Invalid("the catalog needs schema_version, target and libraries, each library a name, path, install_name, path_sources and symbols")
	LinkStubs.check_keys(json, key_rules)?
	if catalog.schema_version != 1 or catalog.target != target {
		return Err(Invalid("the catalog must be schema_version 1 for ${target}"))
	}
	var $paths = []
	var $names = []
	var $stubs = []
	for library in catalog.libraries {
		path = library.path
		if path != libsystem_path and !is_framework_path(path) {
			return Err(Invalid("${path}: Roc finds only ${libsystem_path} and X.framework/X.tbd"))
		}
		if $paths.contains(path) {
			return Err(Invalid("${path}: listed twice"))
		}
		$paths = $paths.append(path)
		if !is_install_name(library.install_name) {
			return Err(Invalid("${library.install_name}: not a system install name"))
		}
		if library.path_sources.is_empty() or !library.path_sources.all(|url| url.starts_with("https://")) {
			return Err(Invalid("${path}: the install name needs https evidence"))
		}
		for symbol in library.symbols {
			check_symbol(symbol)?
			if $names.contains(symbol.name) {
				return Err(Invalid("${symbol.name}: listed twice"))
			}
			$names = $names.append(symbol.name)
		}
		$stubs = $stubs.append({ path, install_name: library.install_name, symbols: library.symbols.map(|symbol| symbol.name) })
	}
	if !$paths.contains(libsystem_path) {
		return Err(Invalid("the catalog needs ${libsystem_path}, because Roc always passes -lSystem"))
	}
	Ok($stubs)
}

check_symbol : { name : Str, sources : List(Source) } -> Try({}, [Invalid(Str)])
check_symbol = |{ name, sources }| {
	if name.starts_with("_objc_msgSend$") {
		return Err(Invalid("${name}: the linker makes selector stubs from _objc_msgSend"))
	}
	if !is_symbol_name(name) {
		return Err(Invalid("${name}: not a symbol name"))
	}
	if sources.is_empty() {
		return Err(Invalid("${name}: no evidence"))
	}
	for source in sources {
		if !(source.?url ?? "").starts_with("https://") {
			return Err(Invalid("${name}: evidence needs an https url"))
		}
		if !is_sha256(source.?response_sha256 ?? "") {
			return Err(Invalid("${name}: evidence needs the sha256 of the response"))
		}
		if !evidence_kinds.contains(source.?evidence_kind ?? "") {
			return Err(Invalid("${name}: evidence_kind must be one of ${Str.join_with(evidence_kinds, ", ")}"))
		}
	}
	Ok({})
}

# System/Library/Frameworks/X.framework/X.tbd, where X has letters, digits and _.
is_framework_path : Str -> Bool
is_framework_path = |path| match path.drop_prefix(frameworks).split_first(".framework/") {
	Ok({ before, after }) if path.starts_with(frameworks) => {
		folder = before.to_utf8()
		!folder.is_empty() and folder.all(is_word_byte) and after == "${before}.tbd"
	}
	_ => False
}

is_install_name : Str -> Bool
is_install_name = |name| {
	rest =
		if name.starts_with("/usr/lib/") {
			name.drop_prefix("/usr/lib/")
		} else if name.starts_with("/${frameworks}") {
			name.drop_prefix("/${frameworks}")
		} else {
			""
		}
	bytes = rest.to_utf8()
	!bytes.is_empty() and bytes.all(|byte| is_word_byte(byte) or byte == '.' or byte == '/' or byte == '+' or byte == '-')
}

# An Objective-C class symbol, or a C name with an optional ABI variant
# suffix such as $NOCANCEL or $INODE64.
is_symbol_name : Str -> Bool
is_symbol_name = |name| {
	class_prefix = ["_OBJC_CLASS_$_", "_OBJC_METACLASS_$_"].find_first(|prefix| name.starts_with(prefix))
	match class_prefix {
		Ok(prefix) => {
			class = name.drop_prefix(prefix).to_utf8()
			!class.is_empty() and class.all(is_word_byte)
		}
		Err(_) =>
			match name.split_first("$") {
				Ok({ before, after }) => LinkStubs.is_c_identifier(before) and is_abi_suffix(after)
				Err(_) => LinkStubs.is_c_identifier(name)
			}
	}
}

is_abi_suffix : Str -> Bool
is_abi_suffix = |suffix| match suffix.to_utf8() {
	[first, .. as rest] => is_upper(first) and rest.all(|byte| is_upper(byte) or LinkStubs.is_digit(byte) or byte == '_')
	[] => False
}

is_upper : U8 -> Bool
is_upper = |byte| byte >= 'A' and byte <= 'Z'

is_word_byte : U8 -> Bool
is_word_byte = |byte| LinkStubs.is_letter(byte) or LinkStubs.is_digit(byte) or byte == '_'

is_sha256 : Str -> Bool
is_sha256 = |text| {
	bytes = text.to_utf8()
	bytes.len() == 64 and bytes.all(|byte| LinkStubs.is_digit(byte) or (byte >= 'a' and byte <= 'f'))
}

render : List(Stub) -> List(LinkStubs.Output)
render = |stubs| stubs.map(
	|stub| {
		names = Text.sort(stub.symbols)
		exports = if (names.is_empty()) [] else List.join([["exports:", "  - targets: [ ${target} ]", "    symbols:"], names.map(|name| "      - '${name}'")])
		lines = List.join([
			["--- !tapi-tbd", "tbd-version: 4", "targets: [ ${target} ]", "install-name: '${stub.install_name}'"],
			exports,
			["...", ""],
		])
		{ name: stub.path, bytes: Str.join_with(lines, "\n").to_utf8() }
	},
)

# Reads `nm -g -j`: one name a line, with an archive(member.o): line before
# each member.
nm_names : Str -> List(Str)
nm_names = |text| text.split_on("\n").keep_if(|line| !line.is_empty() and !line.ends_with(":"))

nm_names! : Str, Str => Try(List(Str), _)
nm_names! = |archive, flag| Ok(nm_names(Cmd.new("nm").args(["-g", "-j", OsStr.from_str(flag), OsStr.from_str(archive)]).capture!()?))

uncovered : List(Stub), { undefined : List(Str), defined : List(Str) } -> List(Str)
uncovered = |stubs, { undefined, defined }| LinkStubs.uncovered({ undefined, defined, known: stubs.join_map(|stub| stub.symbols), skip_prefixes: audit_skips })

run_mode! : MakeMacosSysroot.Mode => Try([Passed, Found], _)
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
			for archive in audited.map(|name| "${archives}/${name}").concat(extra) {
				$undefined = $undefined.concat(nm_names!(archive, "-u")?)
				$defined = $defined.concat(nm_names!(archive, "-U")?)
			}
			$defined = $defined.concat(nm_names!("${archives}/${compiler_rt}", "-U")?)
			missing = uncovered(stubs, { undefined: $undefined, defined: $defined })
			for name in missing {
				Stdout.line!(name)?
			}
			Ok(if (missing.is_empty()) Passed else Found)
		}
		Write => {
			write!(render(stubs), Path.utf8(output))?
			symbols = stubs.join_map(|stub| stub.symbols).len()
			Stdout.line!("${output}: ${stubs.len().to_str()} libraries, ${symbols.to_str()} symbols")?
			Ok(Passed)
		}
		Check => {
			committed = read_tree!(Path.utf8(output), "")?
			differences = LinkStubs.differences({ built: render(stubs), committed })
			for difference in differences {
				match difference {
					Differs(name) => Stdout.line!("${output}/${name} differs from the catalog")?
					Missing(name) => Stdout.line!("${output}/${name} is missing")?
					Unexpected(name) => Stdout.line!("${output}/${name} is not in the catalog")?
				}
			}
			if !differences.is_empty() {
				return Err(Failed("Run roc scripts/tools.roc make-macos-sysroot and commit the result."))
			}
			Stdout.line!("${output}: ${stubs.len().to_str()} libraries match")?
			Ok(Passed)
		}
	}
}

# Replaces the whole tree, so a library that left the catalog leaves the sysroot.
write! : List(LinkStubs.Output), Path => Try({}, _)
write! = |files, out| {
	if out.is_dir!() ?? False {
		Path.delete_all!(out)?
	}
	for file in files {
		path = out.join(file.name)
		(path.parent() ? |_| Failed("${path.display()}: no parent")).create_all!()?
		path.write_bytes!(file.bytes)?
	}
	Ok({})
}

# Each .tbd file under folder, named by its path from folder with / between
# parts. The filter keeps a stray .DS_Store out of the check.
read_tree! : Path, Str => Try(List(LinkStubs.Output), _)
read_tree! = |folder, prefix| {
	entries = if (folder.is_dir!() ?? False) folder.list!()? else []
	var $outputs = []
	for entry in entries {
		name = (entry.filename() ? |_| Failed("${entry.display()}: no file name")).display()
		relative = if (prefix == "") name else "${prefix}/${name}"
		if entry.is_dir!()? {
			$outputs = $outputs.concat(read_tree!(entry, relative)?)
		} else if name.ends_with(".tbd") {
			$outputs = $outputs.append({ name: relative, bytes: entry.read_bytes!()? })
		}
	}
	Ok($outputs)
}

sample_catalog =
	\\{
	\\  "schema_version": 1,
	\\  "target": "arm64-macos",
	\\  "libraries": [
	\\    {"name": "AppKit", "path": "System/Library/Frameworks/AppKit.framework/AppKit.tbd",
	\\     "install_name": "/System/Library/Frameworks/AppKit.framework/AppKit",
	\\     "path_sources": ["https://developer.apple.com/library/archive/"],
	\\     "symbols": [
	\\       {"name": "_OBJC_CLASS_$_NSView", "sources": [{"url": "https://developer.apple.com/documentation/appkit/nsview", "title": "NSView", "evidence_kind": "exact_C_identifier", "response_sha256": "0000000000000000000000000000000000000000000000000000000000000000"}]},
	\\       {"name": "_NSApp", "sources": [{"url": "https://developer.apple.com/documentation/appkit/nsapp", "evidence_kind": "exact_C_identifier", "response_sha256": "1111111111111111111111111111111111111111111111111111111111111111"}]}
	\\     ]},
	\\    {"name": "Cocoa", "path": "System/Library/Frameworks/Cocoa.framework/Cocoa.tbd",
	\\     "install_name": "/System/Library/Frameworks/Cocoa.framework/Cocoa",
	\\     "path_sources": ["https://developer.apple.com/library/archive/"], "symbols": []},
	\\    {"name": "libobjc", "path": "System/Library/Frameworks/objc.framework/objc.tbd",
	\\     "install_name": "/usr/lib/libobjc.A.dylib",
	\\     "path_sources": ["https://developer.apple.com/library/archive/"],
	\\     "symbols": [{"name": "_objc_msgSend", "sources": [{"url": "https://github.com/apple-oss-distributions/objc4", "evidence_kind": "public_open_source_identifier", "response_sha256": "2222222222222222222222222222222222222222222222222222222222222222"}]}]},
	\\    {"name": "libSystem", "path": "usr/lib/libSystem.tbd",
	\\     "install_name": "/usr/lib/libSystem.B.dylib",
	\\     "path_sources": ["https://developer.apple.com/library/archive/"],
	\\     "symbols": [{"name": "_malloc", "sources": [{"url": "https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man3/malloc.3.html", "evidence_kind": "exact_function_name_in_manpage_synopsis", "response_sha256": "3333333333333333333333333333333333333333333333333333333333333333"}]}]}
	\\  ]
	\\}

rejects : Str, Str -> Try({}, [Invalid(Str)])
rejects = |old, new| validate(sample_catalog.replace_first(old, new)).map_ok(|_| {})

rendered : Str, Str -> Str
rendered = |catalog, path| match validate(catalog) {
	Ok(stubs) =>
		match render(stubs).find_first(|file| file.name == path) {
			Ok(file) => Str.from_utf8_lossy(file.bytes)
			Err(_) => "no ${path}"
		}
	Err(_) => "invalid"
}

## Each library gets one tbd file with its symbols sorted.
expect {
	expected =
		\\--- !tapi-tbd
		\\tbd-version: 4
		\\targets: [ arm64-macos ]
		\\install-name: '/System/Library/Frameworks/AppKit.framework/AppKit'
		\\exports:
		\\  - targets: [ arm64-macos ]
		\\    symbols:
		\\      - '_NSApp'
		\\      - '_OBJC_CLASS_$_NSView'
		\\...
		\\
	rendered(sample_catalog, "System/Library/Frameworks/AppKit.framework/AppKit.tbd") == expected
}

## A library with no symbols has no exports.
expect {
	expected =
		\\--- !tapi-tbd
		\\tbd-version: 4
		\\targets: [ arm64-macos ]
		\\install-name: '/System/Library/Frameworks/Cocoa.framework/Cocoa'
		\\...
		\\
	rendered(sample_catalog, "System/Library/Frameworks/Cocoa.framework/Cocoa.tbd") == expected
}

## libobjc is a framework with the dylib install name.
expect rendered(sample_catalog, "System/Library/Frameworks/objc.framework/objc.tbd").contains("install-name: '/usr/lib/libobjc.A.dylib'\n")

## The sample catalog is valid, and a source may carry more keys than the
## three that validate reads.
expect validate(sample_catalog).is_ok()

## An ABI variant suffix is part of a symbol name.
expect rejects("\"_malloc\"", "\"_close$NOCANCEL\"") == Ok({})

## Each rule of the catalog has its own message.
expect {
	actual =
		\\target: ${Str.inspect(rejects("arm64-macos", "x86_64-macos"))}
		\\re-exports: ${Str.inspect(rejects("\"symbols\": []", "\"symbols\": [], \"reexports\": [\"/usr/lib/libobjc.A.dylib\"]"))}
		\\usr/lib path: ${Str.inspect(rejects("System/Library/Frameworks/objc.framework/objc.tbd", "usr/lib/libobjc.A.tbd"))}
		\\framework folder: ${Str.inspect(rejects("AppKit.framework/AppKit.tbd", "AppKit.framework/Foo.tbd"))}
		\\path twice: ${Str.inspect(rejects("Cocoa.framework/Cocoa.tbd", "AppKit.framework/AppKit.tbd"))}
		\\install name: ${Str.inspect(rejects("/usr/lib/libobjc.A.dylib", "/opt/lib/libobjc.A.dylib"))}
		\\install name evidence: ${Str.inspect(rejects("\"path_sources\": [\"https://developer.apple.com/library/archive/\"], \"symbols\": []", "\"path_sources\": [], \"symbols\": []"))}
		\\no libSystem: ${Str.inspect(rejects("\"path\": \"usr/lib/libSystem.tbd\"", "\"path\": \"System/Library/Frameworks/System.framework/System.tbd\""))}
		\\symbol twice: ${Str.inspect(rejects("\"_objc_msgSend\"", "\"_NSApp\""))}
		\\symbol key: ${Str.inspect(rejects("{\"name\": \"_NSApp\",", "{\"name\": \"_NSApp\", \"library\": \"AppKit\","))}
		\\no sources: ${Str.inspect(rejects("\"_NSApp\", \"sources\": [{\"url\": \"https://developer.apple.com/documentation/appkit/nsapp\", \"evidence_kind\": \"exact_C_identifier\", \"response_sha256\": \"1111111111111111111111111111111111111111111111111111111111111111\"}]", "\"_NSApp\", \"sources\": []"))}
		\\no hash: ${Str.inspect(rejects(", \"response_sha256\": \"1111111111111111111111111111111111111111111111111111111111111111\"", ""))}
		\\short hash: ${Str.inspect(rejects("1111111111111111111111111111111111111111111111111111111111111111", "1111"))}
		\\not https: ${Str.inspect(rejects("https://developer.apple.com/documentation/appkit/nsapp", "http://example.com"))}
		\\evidence kind: ${Str.inspect(rejects("\"exact_function_name_in_manpage_synopsis\"", "\"linker_error\""))}
		\\selector stub: ${Str.inspect(rejects("\"_objc_msgSend\"", "\"_objc_msgSend$init\""))}
		\\upper case selector stub: ${Str.inspect(rejects("\"_objc_msgSend\"", "\"_objc_msgSend$UTF8String\""))}
		\\lower case suffix: ${Str.inspect(rejects("\"_malloc\"", "\"_close$nocancel\""))}
		\\empty class: ${Str.inspect(rejects("_OBJC_CLASS_$_NSView", "_OBJC_CLASS_$_"))}
	expected =
		\\target: Err(Invalid("the catalog must be schema_version 1 for arm64-macos"))
		\\re-exports: Err(Invalid("libraries[1]: reexports is not a known key"))
		\\usr/lib path: Err(Invalid("usr/lib/libobjc.A.tbd: Roc finds only usr/lib/libSystem.tbd and X.framework/X.tbd"))
		\\framework folder: Err(Invalid("System/Library/Frameworks/AppKit.framework/Foo.tbd: Roc finds only usr/lib/libSystem.tbd and X.framework/X.tbd"))
		\\path twice: Err(Invalid("System/Library/Frameworks/AppKit.framework/AppKit.tbd: listed twice"))
		\\install name: Err(Invalid("/opt/lib/libobjc.A.dylib: not a system install name"))
		\\install name evidence: Err(Invalid("System/Library/Frameworks/Cocoa.framework/Cocoa.tbd: the install name needs https evidence"))
		\\no libSystem: Err(Invalid("the catalog needs usr/lib/libSystem.tbd, because Roc always passes -lSystem"))
		\\symbol twice: Err(Invalid("_NSApp: listed twice"))
		\\symbol key: Err(Invalid("libraries[0].symbols[1]: library is not a known key"))
		\\no sources: Err(Invalid("_NSApp: no evidence"))
		\\no hash: Err(Invalid("_NSApp: evidence needs the sha256 of the response"))
		\\short hash: Err(Invalid("_NSApp: evidence needs the sha256 of the response"))
		\\not https: Err(Invalid("_NSApp: evidence needs an https url"))
		\\evidence kind: Err(Invalid("_malloc: evidence_kind must be one of exact_C_identifier, exact_function_name_in_manpage_synopsis, public_open_source_identifier, public_open_source_ABI_suffix"))
		\\selector stub: Err(Invalid("_objc_msgSend$init: the linker makes selector stubs from _objc_msgSend"))
		\\upper case selector stub: Err(Invalid("_objc_msgSend$UTF8String: the linker makes selector stubs from _objc_msgSend"))
		\\lower case suffix: Err(Invalid("_close$nocancel: not a symbol name"))
		\\empty class: Err(Invalid("_OBJC_CLASS_$_: not a symbol name"))
	actual == expected
}

## nm -g -j output gives one name a line, without the member headers.
expect {
	text =
		\\
		\\libhost.a(engine.o):
		\\_malloc
		\\_os::is_tty
		\\
		\\libhost.a(audio.o):
		\\_free
		\\
	nm_names(text) == ["_malloc", "_os::is_tty", "_free"]
}

## The audit lists a reference that no archive defines and the catalog lacks.
## It skips the _roc names and the selector stubs.
expect {
	match validate(sample_catalog) {
		Ok(stubs) => uncovered(stubs, { undefined: ["_malloc", "_free", "_objc_msgSend$init", "_roc__main", "_clay_layout", "_NSApp", "_os::is_tty"], defined: ["_clay_layout"] }) == ["_free"]
		Err(_) => False
	}
}

## With no arguments it writes; --check and --audit pick the other modes.
expect {
	actual =
		\\none: ${Str.inspect(MakeMacosSysroot.parse([]))}
		\\check: ${Str.inspect(MakeMacosSysroot.parse(["--check"]))}
		\\audit: ${Str.inspect(MakeMacosSysroot.parse(["--audit"]))}
		\\audit archives: ${Str.inspect(MakeMacosSysroot.parse(["--audit", "a.a", "b.a"]))}
		\\check and audit: ${Str.inspect(MakeMacosSysroot.parse(["--audit", "--check"]))}
		\\unknown: ${Str.inspect(MakeMacosSysroot.parse(["--write"]))}
	expected =
		\\none: Ok(Write)
		\\check: Ok(Check)
		\\audit: Ok(Audit([]))
		\\audit archives: Ok(Audit(["a.a", "b.a"]))
		\\check and audit: Err(Usage)
		\\unknown: Err(Usage)
	actual == expected
}
