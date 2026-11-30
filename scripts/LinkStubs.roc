import pf.Cmd
import pf.Path

# Code that the three link stub generators share: make-linux-stubs,
# make-macos-sysroot and make-windows-import-libs.
LinkStubs := [].{

	check_zig! : () => Try({}, [Failed(Str)])
	check_zig! = || match Cmd.new("zig").args(["version"]).capture!() {
		Ok(found) =>
			if (found.trim() == zig_version)
				Ok({})
			else
				Err(Failed("zig is ${found.trim()}. Use Zig ${zig_version}, so the outputs match the committed files."))
		Err(CmdErr(StartFailed(NotFound, _))) => Err(Failed("zig is not on PATH. Install Zig ${zig_version}."))
		Err(other) => Err(Failed("zig version failed: ${Str.inspect(other)}"))
	}

	is_c_identifier : Str -> Bool
	is_c_identifier = |name| match name.to_utf8() {
		[first, .. as rest] => (is_letter(first) or first == '_') and rest.all(|byte| is_letter(byte) or is_digit(byte) or byte == '_')
		[] => False
	}

	is_digit : U8 -> Bool
	is_digit = |byte| byte >= '0' and byte <= '9'

	is_letter : U8 -> Bool
	is_letter = |byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z')

	## A generated file, by its name in the output folder.
	Output : { name : Str, bytes : List(U8) }

	Difference : [Missing(Str), Differs(Str), Unexpected(Str)]

	## Compares a fresh build with the committed files, sorted by name.
	## Unexpected is a committed file that the build no longer writes.
	differences : { built : List(Output), committed : List(Output) } -> List(Difference)
	differences = |{ built, committed }| {
		committed_names = committed.map(|output| output.name)
		changed = built.keep_oks(
			|output| match committed.find_first(|old| old.name == output.name) {
				Ok(old) if old.bytes == output.bytes => Err(Same)
				Ok(_) => Ok(Differs(output.name))
				Err(_) => Ok(Missing(output.name))
			},
		)
		built_names = built.map(|output| output.name)
		unexpected = committed_names.keep_if(|name| !built_names.contains(name)).map(|name| Unexpected(name))
		changed.concat(unexpected).sort_with(|left, right| compare_strs(difference_name(left), difference_name(right)))
	}

	## Reads each file in folder whose name passes keep. A missing folder has no files.
	read_outputs! : Path, (Str -> Bool) => Try(List(Output), _)
	read_outputs! = |folder, keep| {
		entries = if (folder.is_dir!() ?? False) folder.list!()? else []
		var $outputs = []
		for entry in entries {
			name = (entry.filename() ? |_| Failed("${entry.display()}: no file name")).display()
			if keep(name) {
				$outputs = $outputs.append({ name, bytes: entry.read_bytes!()? })
			}
		}
		Ok($outputs)
	}

	## The names that the archives reference and that neither the catalog nor
	## another archive defines, sorted. Odin names package symbols
	## package::name, so no system library defines one.
	uncovered : { undefined : List(Str), defined : List(Str), known : List(Str), skip_prefixes : List(Str) } -> List(Str)
	uncovered = |{ undefined, defined, known, skip_prefixes }| {
		skip = Set.from_list(known.concat(defined))
		missing = undefined.keep_if(|name| !skip.contains(name) and !skip_prefixes.any(|prefix| name.starts_with(prefix)) and !name.contains("::"))
		sort_strs(Set.from_list(missing).to_list())
	}

	## Sorts by bytes, as Python's sorted() does for ASCII names. Str has no
	## order of its own, so List.sort does not take a List(Str).
	sort_strs : List(Str) -> List(Str)
	sort_strs = |strs| strs.sort_with(compare_strs)

	compare_strs : Str, Str -> [Before, Same, After]
	compare_strs = |left, right| compare_bytes(left.to_utf8(), right.to_utf8())

	## Fails on the first JSON object that has a key its rule does not list.
	## Json.parse skips unknown keys, so a misspelled optional key would
	## otherwise drop its value without a word. A shape names the place of an
	## object: "" for the top level, "libraries[]" for each item of the
	## top-level libraries. An object whose shape has no rule is not checked.
	check_keys : Str, List({ shape : Str, keys : List(Str) }) -> Try({}, [Invalid(Str)])
	check_keys = |json, rules| {
		objects = object_keys(json) ? |_| Invalid("not valid JSON")
		for object in objects {
			match rules.find_first(|rule| rule.shape == object.shape) {
				Ok(rule) =>
					match object.keys.find_first(|key| !rule.keys.contains(key)) {
						Ok(key) => {
							place = if (object.at == "") "the top level" else object.at
							return Err(Invalid("${place}: ${key} is not a known key"))
						}
						Err(_) => {}
					}
				Err(_) => {}
			}
		}
		Ok({})
	}
}

## Another Zig can write other bytes, and --check fails on any diff.
zig_version = "0.16.0"

# One JSON object: at names it with indices, such as "libraries[1]", and
# shape names it without them, such as "libraries[]".
JsonObject : { at : Str, shape : Str, keys : List(Str) }

Place : { at : Str, shape : Str }

Walked : { next : U64, objects : List(JsonObject) }

# Lists the keys of every object in a JSON text. Json.parse checks the text
# first, so this walker reads only as much syntax as it needs to find keys.
object_keys : Str -> Try(List(JsonObject), [InvalidJson])
object_keys = |json| {
	bytes = json.to_utf8()
	walked = walk_value(bytes, { start: skip_space(bytes, 0), place: { at: "", shape: "" } })?
	Ok(walked.objects)
}

walk_value : List(U8), { start : U64, place : Place } -> Try(Walked, [InvalidJson])
walk_value = |bytes, { start, place }| match bytes.get(start) {
	Ok('{') => walk_object(bytes, { start: start + 1, place })
	Ok('[') => walk_array(bytes, { start: start + 1, place })
	Ok('"') => Ok({ next: string_end(bytes, start + 1)?, objects: [] })
	Ok(_) => {
		length = bytes.drop_first(start).find_first_index(|byte| byte == ',' or byte == ']' or byte == '}' or is_space(byte)) ?? (bytes.len() - start)
		Ok({ next: start + length, objects: [] })
	}
	Err(_) => Err(InvalidJson)
}

walk_object : List(U8), { start : U64, place : Place } -> Try(Walked, [InvalidJson])
walk_object = |bytes, { start, place }| {
	var $index = skip_space(bytes, start)
	var $keys = []
	var $objects = []
	if bytes.get($index) == Ok('}') {
		return Ok({ next: $index + 1, objects: [{ at: place.at, shape: place.shape, keys: [] }] })
	}
	while $index < bytes.len() {
		if bytes.get($index) != Ok('"') {
			return Err(InvalidJson)
		}
		key_end = string_end(bytes, $index + 1)?
		key = Str.from_utf8_lossy(bytes.drop_first($index + 1).take_first(key_end - $index - 2))
		$keys = $keys.append(key)
		colon = skip_space(bytes, key_end)
		if bytes.get(colon) != Ok(':') {
			return Err(InvalidJson)
		}
		child = if (place.at == "") { at: key, shape: key } else { at: "${place.at}.${key}", shape: "${place.shape}.${key}" }
		value = walk_value(bytes, { start: skip_space(bytes, colon + 1), place: child })?
		$objects = $objects.concat(value.objects)
		after = skip_space(bytes, value.next)
		match bytes.get(after) {
			Ok(',') => {
				$index = skip_space(bytes, after + 1)
			}
			Ok('}') => return Ok({ next: after + 1, objects: $objects.prepend({ at: place.at, shape: place.shape, keys: $keys }) })
			_ => return Err(InvalidJson)
		}
	}
	Err(InvalidJson)
}

walk_array : List(U8), { start : U64, place : Place } -> Try(Walked, [InvalidJson])
walk_array = |bytes, { start, place }| {
	var $index = skip_space(bytes, start)
	var $objects = []
	var $count = 0
	if bytes.get($index) == Ok(']') {
		return Ok({ next: $index + 1, objects: [] })
	}
	while $index < bytes.len() {
		item = { at: "${place.at}[${U64.to_str($count)}]", shape: "${place.shape}[]" }
		value = walk_value(bytes, { start: $index, place: item })?
		$objects = $objects.concat(value.objects)
		$count = $count + 1
		after = skip_space(bytes, value.next)
		match bytes.get(after) {
			Ok(',') => {
				$index = skip_space(bytes, after + 1)
			}
			Ok(']') => return Ok({ next: after + 1, objects: $objects })
			_ => return Err(InvalidJson)
		}
	}
	Err(InvalidJson)
}

# The index after the closing quote of a string whose body starts at start.
string_end : List(U8), U64 -> Try(U64, [InvalidJson])
string_end = |bytes, start| {
	var $index = start
	while $index < bytes.len() {
		match bytes.get($index) {
			Ok('\\') => {
				$index = $index + 2
			}
			Ok('"') => return Ok($index + 1)
			_ => {
				$index = $index + 1
			}
		}
	}
	Err(InvalidJson)
}

skip_space : List(U8), U64 -> U64
skip_space = |bytes, start| start + (bytes.drop_first(start).find_first_index(|byte| !is_space(byte)) ?? (bytes.len() - start))

is_space : U8 -> Bool
is_space = |byte| byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r'

difference_name : LinkStubs.Difference -> Str
difference_name = |difference| match difference {
	Missing(name) | Differs(name) | Unexpected(name) => name
}

compare_bytes : List(U8), List(U8) -> [Before, Same, After]
compare_bytes = |left, right| match (left, right) {
	([], []) => Same
	([], _) => Before
	(_, []) => After
	([a, .. as left_rest], [b, .. as right_rest]) =>
		if (a < b) Before else if (a > b) After else compare_bytes(left_rest, right_rest)
}

## A reference is uncovered only when no archive and no catalog entry defines it.
expect {
	actual = LinkStubs.uncovered({
		undefined: ["malloc", "stderr", "calloc", "XOpenDisplay", "clay_layout", "roc_alloc", "__tls_get_addr", "calloc"],
		defined: ["clay_layout"],
		known: ["malloc", "free", "stderr", "XOpenDisplay"],
		skip_prefixes: ["roc_", "__tls_get_addr"],
	})
	actual == ["calloc"]
}

## Odin package symbols are never uncovered.
expect {
	actual = LinkStubs.uncovered({
		undefined: ["os::is_tty", "log::[file_console_logger.odin]::global_subtract_stderr_options", "calloc"],
		defined: [],
		known: [],
		skip_prefixes: [],
	})
	actual == ["calloc"]
}

## A fresh build matches when each file has the committed bytes and no
## committed file is left over.
expect {
	built = [{ name: "b.o", bytes: [1] }, { name: "a.so.1", bytes: [2] }, { name: "c.so.1", bytes: [3] }]
	actual =
		\\same: ${Str.inspect(LinkStubs.differences({ built, committed: built }))}
		\\changed: ${Str.inspect(LinkStubs.differences({ built, committed: [{ name: "a.so.1", bytes: [9] }, { name: "b.o", bytes: [1] }, { name: "z.so.1", bytes: [] }] }))}
	expected =
		\\same: []
		\\changed: [Differs("a.so.1"), Missing("c.so.1"), Unexpected("z.so.1")]
	actual == expected
}

## Only a letter or an underscore starts a C identifier.
expect {
	actual = ["malloc", "_start", "x11", "XOpenDisplay", "1st", "memcpy@GLIBC_2.14", "a::b", ""].keep_if(LinkStubs.is_c_identifier)
	actual == ["malloc", "_start", "x11", "XOpenDisplay"]
}

## Names sort by bytes: a prefix comes first, and capitals before lower case.
expect LinkStubs.sort_strs(["libc.so.6", "libX11.so.6", "libGL.so.1", "lib", "libc"]) == ["lib", "libGL.so.1", "libX11.so.6", "libc", "libc.so.6"]

## An escaped quote does not end a string, so the key after it is still read.
expect object_keys("{\"a\": \"x\\\"}\", \"b\": [{}]}") == Ok([{ at: "", shape: "", keys: ["a", "b"] }, { at: "b[0]", shape: "b[]", keys: [] }])

sample_key_rules = [
	{ shape: "", keys: ["schema_version", "target", "libraries"] },
	{ shape: "libraries[]", keys: ["soname", "functions", "objects"] },
	{ shape: "libraries[].objects[]", keys: ["name", "size"] },
]

## The key check accepts objects that use only their allowed keys.
expect {
	json =
		\\{ "schema_version": 1, "target": "t",
		\\  "libraries": [{ "soname": "a{]", "functions": ["x", "y"], "objects": [{ "name": "n", "size": 8 }] }, { "soname": "b", "functions": [] }] }
	LinkStubs.check_keys(json, sample_key_rules) == Ok({})
}

## The key check names the object and the key it does not allow.
expect {
	json =
		\\{"schema_version":1,"target":"t","libraries":[{"soname":"a","functions":[]},{"soname":"b","functions":[],"objects":[{"name":"n","size":8,"align":4}]}]}
	LinkStubs.check_keys(json, sample_key_rules) == Err(Invalid("libraries[1].objects[0]: align is not a known key"))
}

## The key check reads the top level too.
expect LinkStubs.check_keys("{\"schema_version\":1,\"extra\":null}", sample_key_rules) == Err(Invalid("the top level: extra is not a known key"))
