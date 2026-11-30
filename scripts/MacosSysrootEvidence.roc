import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import pf.Utc
import lib.JsonValue

MacosSysrootEvidence := [].{
	usage =
		\\usage: roc scripts/tools.roc macos-sysroot-evidence <library> <symbol> <url>
		\\
		\\Fetches public evidence for one symbol and adds it to
		\\${catalog_path}. The url is one of:
		\\
		\\- An Apple documentation page, ${docs_prefix}...
		\\  Its JSON must name the symbol as its C identifier or ObjC class.
		\\- An Apple man page, ${man_prefix}.../man3/x.3.html
		\\  The page must show the function name followed by "(".
		\\- A pinned Apple open-source file,
		\\  ${apple_oss_prefix}<repo>/<40-hex sha>/<path>
		\\  or a pinned LLVM file, ${llvm_prefix}llvmorg-<version>/<path>.
		\\  The file must hold the identifier.
		\\
		\\It stops if the evidence does not name the symbol. A reviewer still
		\\checks that the url belongs to the owning library. Run from the
		\\repository root.

	Options : { library : Str, symbol : Str, url : Str }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		[library, symbol, url] => Ok({ library, symbol, url })
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |options| match add_evidence!(options) {
		Ok({}) => Ok({})
		Err(problem) => {
			Stderr.line!(describe(problem)) ?? {}
			Err(Exit(1))
		}
	}
}

catalog_path = "scripts/macos-sysroot/interfaces.json"

docs_prefix = "https://developer.apple.com/documentation/"

docs_data_prefix = "https://developer.apple.com/tutorials/data/documentation/"

man_prefix = "https://developer.apple.com/library/archive/"

apple_oss_prefix = "https://raw.githubusercontent.com/apple-oss-distributions/"

llvm_prefix = "https://raw.githubusercontent.com/llvm/llvm-project/"

redirect_limit : U64
redirect_limit = 10

# Documentation is fetched as the JSON behind the page. A source file is
# pinned to a revision, which the record keeps.
Kind : [Documentation({ data_url : Str }), ManPage, SourceFile({ revision : Str })]

Member : { key : Str, value : JsonValue }

add_evidence! : MacosSysrootEvidence.Options => Try({}, _)
add_evidence! = |{ library, symbol, url }| {
	catalog = JsonValue.parse(Path.utf8(catalog_path).read_utf8!()?) ? |_| BadCatalog
	_ = library_index(catalog, library)?
	kind = url_kind(url)?
	fetch_url = match kind {
		Documentation({ data_url }) => data_url
		ManPage | SourceFile(_) => url
	}
	body = fetch!(fetch_url)?
	retrieved_at = python_utc(Utc.now!().to_iso_8601())
	source = source_record({ kind, symbol, url, body, retrieved_at })?
	updated = add_source(catalog, { library, symbol, source })?
	Path.utf8(catalog_path).write_utf8!("${updated.to_pretty_str()}\n")?
	Stdout.line!("${library} ${symbol}: ${url}")
}

# curl, not Http: basic-cli trusts only its bundled WebPKI roots, so it fails
# behind a proxy that re-signs TLS with a root from the OS trust store.
fetch! : Str => Try(List(U8), [FetchFailed({ url : Str, detail : Str })])
fetch! = |url| {
	args = ["--fail", "--silent", "--show-error", "--location", "--max-redirs", redirect_limit.to_str(), "--user-agent", "rocco-engine evidence", url]
	output = Cmd.new("curl").args(args.map(OsStr.from_str)).run!() ? |problem| FetchFailed({ url, detail: Str.inspect(problem) })
	match output.status {
		Exited(0) => Ok(output.stdout_bytes)
		_ => Err(FetchFailed({ url, detail: output.stderr_utf8_lossy().trim() }))
	}
}

describe : _ -> Str
describe = |problem| match problem {
	UnknownLibrary(name) => "${name}: not a library in ${catalog_path}"
	NotEvidenceUrl(url) => "${url}: not an Apple documentation page, man page, or pinned source file"
	DocumentsOther({ data_url, title, external_id, name }) => "${data_url} documents ${title} (${external_id}), not ${name}"
	NotDocumentation(data_url) => "${data_url}: not Apple documentation JSON"
	NotShown({ url, name }) => "${url} does not show ${name}("
	NotHeld({ url, identifier }) => "${url} does not hold ${identifier}"
	FetchFailed({ url, detail }) => "${url}: ${detail}"
	BadCatalog => "${catalog_path}: not a catalog this tool can read"
	other => "macos-sysroot-evidence: ${Str.inspect(other)}"
}

# The symbol without its Mach-O underscore or ObjC class prefix.
bare : Str -> Str
bare = |symbol| {
	prefix = ["_OBJC_CLASS_$_", "_OBJC_METACLASS_$_", "_"].find_first(|candidate| symbol.starts_with(candidate)) ?? ""
	symbol.drop_prefix(prefix)
}

url_kind : Str -> Try(Kind, [NotEvidenceUrl(Str)])
url_kind = |url|
	if url.starts_with(docs_prefix) {
		Ok(Documentation({ data_url: "${docs_data_prefix}${url.drop_prefix(docs_prefix)}.json" }))
	} else if url.starts_with(man_prefix) {
		Ok(ManPage)
	} else {
		match pinned_revision(url) {
			Ok(revision) => Ok(SourceFile({ revision: revision }))
			Err(NotPinned) => Err(NotEvidenceUrl(url))
		}
	}

# An Apple open-source url pins a 40-hex commit. An LLVM url pins a release tag.
pinned_revision : Str -> Try(Str, [NotPinned])
pinned_revision = |url| {
	if url.contains("\n") {
		return Err(NotPinned)
	}
	if url.starts_with(apple_oss_prefix) {
		rest = url.drop_prefix(apple_oss_prefix)
		match rest.split_on("/") {
			[repo, revision, _, ..] if !repo.is_empty() and is_commit(revision) and rest.count_utf8_bytes() > repo.count_utf8_bytes() + 42 => Ok(revision)
			_ => Err(NotPinned)
		}
	} else if url.starts_with(llvm_prefix) {
		rest = url.drop_prefix(llvm_prefix)
		match rest.split_on("/") {
			[tag, _, ..] if is_llvm_tag(tag) and rest.count_utf8_bytes() > tag.count_utf8_bytes() + 1 => Ok(tag)
			_ => Err(NotPinned)
		}
	} else {
		Err(NotPinned)
	}
}

is_commit : Str -> Bool
is_commit = |text| {
	bytes = text.to_utf8()
	bytes.len() == 40 and bytes.all(|byte| is_digit(byte) or (byte >= 'a' and byte <= 'f'))
}

is_llvm_tag : Str -> Bool
is_llvm_tag = |tag| {
	version = tag.drop_prefix("llvmorg-").to_utf8()
	tag.starts_with("llvmorg-") and !version.is_empty() and version.all(|byte| is_digit(byte) or byte == '.')
}

source_record : { kind : Kind, symbol : Str, url : Str, body : List(U8), retrieved_at : Str } -> Try(JsonValue, _)
source_record = |{ kind, symbol, url, body, retrieved_at }| {
	name = bare(symbol)
	sha = Crypto.SHA256.hash(body).to_hex()
	match kind {
		Documentation({ data_url }) => {
			document = JsonValue.parse(Str.from_utf8(body) ? |_| NotDocumentation(data_url)) ? |_| NotDocumentation(data_url)
			metadata = document.get("metadata") ? |_| NotDocumentation(data_url)
			external_id = metadata.get("externalID") ?? JsonValue.String("")
			title = metadata.get("title") ?? JsonValue.Null
			named = ["c:@F@${name}", "c:@${name}", "c:objc(cs)${name}"].map(|text| JsonValue.String(text)).contains(external_id) or title == JsonValue.String(name)
			if !named {
				return Err(DocumentsOther({ data_url, title: python_repr(title), external_id: python_repr(external_id), name }))
			}
			modules = items(metadata.get("modules") ?? JsonValue.Array([])) ? |_| NotDocumentation(data_url)
			module_names = modules.map_try(|entry| entry.get("name")) ? |_| NotDocumentation(data_url)
			Ok(
				JsonValue.Object([
					{ key: "url", value: JsonValue.String(url) },
					{ key: "data_url", value: JsonValue.String(data_url) },
					{ key: "external_id", value: external_id },
					{ key: "title", value: title },
					{ key: "documented_modules", value: JsonValue.Array(module_names) },
					{ key: "evidence_kind", value: JsonValue.String("exact_C_identifier") },
					{ key: "retrieved_at", value: JsonValue.String(retrieved_at) },
					{ key: "response_sha256", value: JsonValue.String(sha) },
				]),
			)
		}
		ManPage => {
			text = unescape_html(strip_tags(Str.from_utf8_lossy(body))).to_utf8()
			shown = word_starts(text, name.to_utf8()).any(|start| next_after_spaces(text, start + name.count_utf8_bytes()) == Ok('('))
			if !shown {
				return Err(NotShown({ url, name }))
			}
			Ok(
				JsonValue.Object([
					{ key: "url", value: JsonValue.String(url) },
					{ key: "documented_modules", value: JsonValue.Array([]) },
					{ key: "evidence_kind", value: JsonValue.String("exact_function_name_in_manpage_synopsis") },
					{ key: "retrieved_at", value: JsonValue.String(retrieved_at) },
					{ key: "response_sha256", value: JsonValue.String(sha) },
				]),
			)
		}
		SourceFile({ revision }) => {
			text = Str.from_utf8_lossy(body).to_utf8()
			held = word_starts(text, name.to_utf8()).find_first(|start| !is_word_at(text, start + name.count_utf8_bytes()))
			match held {
				Ok(start) => {
					line = text.take_first(start).count_if(|byte| byte == '\n') + 1
					Ok(
						JsonValue.Object([
							{ key: "url", value: JsonValue.String(url) },
							{ key: "evidence_kind", value: JsonValue.String("public_open_source_identifier") },
							{ key: "identifier", value: JsonValue.String(name) },
							{ key: "line", value: JsonValue.Int(line.to_i64_wrap()) },
							{ key: "revision", value: JsonValue.String(revision) },
							{ key: "retrieved_at", value: JsonValue.String(retrieved_at) },
							{ key: "response_sha256", value: JsonValue.String(sha) },
						]),
					)
				}
				Err(_) => Err(NotHeld({ url, identifier: name }))
			}
		}
	}
}

# Quotes a title or id in an error message as Python's repr does.
python_repr : JsonValue -> Str
python_repr = |value| match value {
	JsonValue.String(text) => "'${text}'"
	JsonValue.Null => "None"
	_ => value.to_pretty_str()
}

# Utc gives "2026-10-15T03:49:45Z". The catalog writes "+00:00".
python_utc : Str -> Str
python_utc = |iso| "${iso.drop_suffix("Z")}+00:00"

library_index : JsonValue, Str -> Try(U64, [UnknownLibrary(Str)])
library_index = |catalog, library| {
	libraries = catalog.get("libraries").map_ok(|list| items(list) ?? []) ?? []
	libraries.find_first_index(|entry| entry.get("name") == Ok(JsonValue.String(library))).map_err(|_| UnknownLibrary(library))
}

# A new symbol keeps the list sorted by name. A known symbol replaces its
# source with the same url and keeps the others.
add_source : JsonValue, { library : Str, symbol : Str, source : JsonValue } -> Try(JsonValue, [UnknownLibrary(Str), BadCatalog])
add_source = |catalog, { library, symbol, source }| {
	index = library_index(catalog, library)?
	libraries = items(catalog.get("libraries") ? |_| BadCatalog) ? |_| BadCatalog
	entry = libraries.get(index) ? |_| BadCatalog
	symbols = items(entry.get("symbols") ? |_| BadCatalog) ? |_| BadCatalog
	url = source.get("url") ? |_| BadCatalog
	updated_symbols = match symbols.find_first_index(|record| record.get("name") == Ok(JsonValue.String(symbol))) {
		Ok(at) => {
			record = symbols.get(at) ? |_| BadCatalog
			sources = items(record.get("sources") ? |_| BadCatalog) ? |_| BadCatalog
			kept = sources.drop_if(|old| old.get("url") == Ok(url)).append(source)
			symbols.set(at, with_member(record, { key: "sources", value: JsonValue.Array(kept) })) ? |_| BadCatalog
		}
		Err(_) => {
			added : JsonValue
			added = JsonValue.Object([{ key: "name", value: JsonValue.String(symbol) }, { key: "sources", value: JsonValue.Array([source]) }])
			symbols.append(added).sort_with(by_name)
		}
	}
	updated_entry = with_member(entry, { key: "symbols", value: JsonValue.Array(updated_symbols) })
	Ok(with_member(catalog, { key: "libraries", value: JsonValue.Array(libraries.set(index, updated_entry) ? |_| BadCatalog) }))
}

items : JsonValue -> Try(List(JsonValue), [NotAnArray])
items = |value| match value {
	JsonValue.Array(list) => Ok(list)
	_ => Err(NotAnArray)
}

# The object with the value of one member replaced in place.
with_member : JsonValue, Member -> JsonValue
with_member = |object, { key, value }| match object {
	JsonValue.Object(members) => JsonValue.Object(members.map(|member| if (member.key == key) { key, value } else member))
	_ => object
}

by_name : JsonValue, JsonValue -> [Before, Same, After]
by_name = |left, right| {
	name_bytes = |record| match record.get("name") {
		Ok(JsonValue.String(name)) => name.to_utf8()
		_ => []
	}
	compare_bytes(name_bytes(left), name_bytes(right))
}

# Byte order of UTF-8 is code point order, which Python sorts by.
compare_bytes : List(U8), List(U8) -> [Before, Same, After]
compare_bytes = |left, right| match (left, right) {
	([], []) => Same
	([], _) => Before
	(_, []) => After
	([l, .. as left_rest], [r, .. as right_rest]) => if (l < r) Before else if (l > r) After else compare_bytes(left_rest, right_rest)
}

# Drops each tag, as the regex <[^>]+> does: a "<" closed by a later ">"
# with at least one byte between.
strip_tags : Str -> Str
strip_tags = |html| {
	bytes = html.to_utf8()
	var $out = []
	var $index = 0
	while $index < bytes.len() {
		byte = match bytes.get($index) {
			Ok(found) => found
			Err(_) => crash "strip_tags: index past the end"
		}
		opens_tag = byte == '<' and bytes.get($index + 1).is_ok() and bytes.get($index + 1) != Ok('>')
		close = if (opens_tag) bytes.drop_first($index + 1).find_first_index(|b| b == '>') else Err(NotFound)
		match close {
			Ok(offset) => {
				$index = $index + 1 + offset + 1
			}
			Err(_) => {
				$out = $out.append(byte)
				$index = $index + 1
			}
		}
	}
	Str.from_utf8_lossy($out)
}

# Decodes numeric character references and the named ones that can sit
# around a function name in a man page synopsis.
unescape_html : Str -> Str
unescape_html = |text| {
	bytes = text.to_utf8()
	var $out = []
	var $index = 0
	while $index < bytes.len() {
		match reference_at(bytes, $index) {
			Ok({ decoded, length }) => {
				$out = $out.concat(decoded)
				$index = $index + length
			}
			Err(NoReference) => {
				$out = $out.concat(bytes.sublist({ start: $index, len: 1 }))
				$index = $index + 1
			}
		}
	}
	Str.from_utf8_lossy($out)
}

# nbsp decodes to a plain space. The synopsis check treats both as whitespace.
named_references = [
	{ name: "amp", decoded: "&" },
	{ name: "lt", decoded: "<" },
	{ name: "gt", decoded: ">" },
	{ name: "quot", decoded: "\"" },
	{ name: "apos", decoded: "'" },
	{ name: "lpar", decoded: "(" },
	{ name: "rpar", decoded: ")" },
	{ name: "nbsp", decoded: " " },
]

reference_at : List(U8), U64 -> Try({ decoded : List(U8), length : U64 }, [NoReference])
reference_at = |bytes, start| {
	if bytes.get(start) != Ok('&') {
		return Err(NoReference)
	}
	rest = bytes.drop_first(start + 1).take_first(12)
	match rest {
		['#', 'x', .. as digits] | ['#', 'X', .. as digits] => numeric_reference(digits, { base: 16, skipped: 3 })
		['#', .. as digits] => numeric_reference(digits, { base: 10, skipped: 2 })
		_ => {
			name_length = rest.find_first_index(|byte| !is_letter(byte)) ?? rest.len()
			name = Str.from_utf8_lossy(rest.take_first(name_length))
			match (named_references.find_first(|reference| reference.name == name), rest.get(name_length)) {
				(Ok(reference), Ok(';')) => Ok({ decoded: reference.decoded.to_utf8(), length: name_length + 2 })
				_ => Err(NoReference)
			}
		}
	}
}

numeric_reference : List(U8), { base : U32, skipped : U64 } -> Try({ decoded : List(U8), length : U64 }, [NoReference])
numeric_reference = |digits, { base, skipped }| {
	count = digits.find_first_index(|byte| digit_value(byte, base).is_err()) ?? digits.len()
	if count == 0 {
		return Err(NoReference)
	}
	code = digits.take_first(count).fold(0, |sum, byte| if (sum > 0x10FFFF) sum else sum * base + (digit_value(byte, base) ?? 0))
	semicolon = if (digits.get(count) == Ok(';')) 1 else 0
	Ok({ decoded: utf8_of(code), length: skipped + count + semicolon })
}

digit_value : U8, U32 -> Try(U32, [NotADigit])
digit_value = |byte, base|
	if is_digit(byte) {
		Ok((byte - '0').to_u32())
	} else if base == 16 and byte >= 'a' and byte <= 'f' {
		Ok((byte - 'a').to_u32() + 10)
	} else if base == 16 and byte >= 'A' and byte <= 'F' {
		Ok((byte - 'A').to_u32() + 10)
	} else {
		Err(NotADigit)
	}

# Like Python, a code point that is not a scalar value becomes U+FFFD.
utf8_of : U32 -> List(U8)
utf8_of = |code| {
	continuation = |shift| (0x80 + ((code // shift) % 64)).to_u8_wrap()
	if code == 0 or code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) {
		utf8_of(0xFFFD)
	} else if code < 0x80 {
		[code.to_u8_wrap()]
	} else if code < 0x800 {
		[(0xC0 + code // 64).to_u8_wrap(), continuation(1)]
	} else if code < 0x10000 {
		[(0xE0 + code // 4096).to_u8_wrap(), continuation(64), continuation(1)]
	} else {
		[(0xF0 + code // 262144).to_u8_wrap(), continuation(4096), continuation(64), continuation(1)]
	}
}

# Each offset where name starts with no word byte before it, as the regex
# \bname does.
word_starts : List(U8), List(U8) -> List(U64)
word_starts = |text, name| {
	var $starts = []
	first = match name {
		[byte, ..] => byte
		[] => return $starts
	}
	var $index = 0
	while $index + name.len() <= text.len() {
		if text.get($index) == Ok(first) and text.sublist({ start: $index, len: name.len() }) == name and ($index == 0 or !is_word_at(text, $index - 1)) {
			$starts = $starts.append($index)
		}
		$index = $index + 1
	}
	$starts
}

next_after_spaces : List(U8), U64 -> Try(U8, [End])
next_after_spaces = |text, start| {
	offset = text.drop_first(start).find_first_index(|byte| !is_space(byte)) ? |_| End
	text.get(start + offset).map_err(|_| End)
}

is_word_at : List(U8), U64 -> Bool
is_word_at = |text, index| match text.get(index) {
	Ok(byte) => is_digit(byte) or is_letter(byte) or byte == '_'
	Err(_) => False
}

is_space : U8 -> Bool
is_space = |byte| byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r' or byte == 0x0B or byte == 0x0C

is_digit : U8 -> Bool
is_digit = |byte| byte >= '0' and byte <= '9'

is_letter : U8 -> Bool
is_letter = |byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z')

## Three arguments name the library, the symbol and the url.
expect MacosSysrootEvidence.parse(["AppKit", "_NSApp", "https://developer.apple.com/documentation/appkit/nsapp"]) == Ok({ library: "AppKit", symbol: "_NSApp", url: "https://developer.apple.com/documentation/appkit/nsapp" })

## Fewer or more than three arguments are a usage error.
expect {
	actual =
		\\none: ${Str.inspect(MacosSysrootEvidence.parse([]))}
		\\two: ${Str.inspect(MacosSysrootEvidence.parse(["AppKit", "_NSApp"]))}
		\\four: ${Str.inspect(MacosSysrootEvidence.parse(["AppKit", "_NSApp", "u", "extra"]))}
	expected =
		\\none: Err(Usage)
		\\two: Err(Usage)
		\\four: Err(Usage)
	actual == expected
}

retrieved_at = "2026-11-30T01:02:03+00:00"

## A documentation url fetches the JSON behind the page.
expect url_kind("https://developer.apple.com/documentation/appkit/nsapp") == Ok(Documentation({ data_url: "https://developer.apple.com/tutorials/data/documentation/appkit/nsapp.json" }))

## Man pages, pinned Apple sources and pinned LLVM sources are evidence. Other urls are not.
expect {
	commit = "0123456789abcdef0123456789abcdef01234567"
	actual =
		\\man: ${Str.inspect(url_kind("https://developer.apple.com/library/archive/x/man3/strdup.3.html"))}
		\\apple: ${Str.inspect(url_kind("https://raw.githubusercontent.com/apple-oss-distributions/Libc/${commit}/string/strdup.c"))}
		\\llvm: ${Str.inspect(url_kind("https://raw.githubusercontent.com/llvm/llvm-project/llvmorg-19.1.0/x.c"))}
		\\branch: ${Str.inspect(url_kind("https://raw.githubusercontent.com/apple-oss-distributions/Libc/main/string/strdup.c"))}
		\\no path: ${Str.inspect(url_kind("https://raw.githubusercontent.com/apple-oss-distributions/Libc/${commit}/"))}
		\\no repo: ${Str.inspect(url_kind("https://raw.githubusercontent.com/apple-oss-distributions//${commit}/x.c"))}
		\\llvm main: ${Str.inspect(url_kind("https://raw.githubusercontent.com/llvm/llvm-project/main/x.c"))}
		\\other: ${Str.inspect(url_kind("https://example.com/x"))}
	expected =
		\\man: Ok(ManPage)
		\\apple: Ok(SourceFile({ revision: "${commit}" }))
		\\llvm: Ok(SourceFile({ revision: "llvmorg-19.1.0" }))
		\\branch: Err(NotEvidenceUrl("https://raw.githubusercontent.com/apple-oss-distributions/Libc/main/string/strdup.c"))
		\\no path: Err(NotEvidenceUrl("https://raw.githubusercontent.com/apple-oss-distributions/Libc/${commit}/"))
		\\no repo: Err(NotEvidenceUrl("https://raw.githubusercontent.com/apple-oss-distributions//${commit}/x.c"))
		\\llvm main: Err(NotEvidenceUrl("https://raw.githubusercontent.com/llvm/llvm-project/main/x.c"))
		\\other: Err(NotEvidenceUrl("https://example.com/x"))
	actual == expected
}

## A symbol loses its underscore or its ObjC class prefix.
expect ["_strdup", "_OBJC_CLASS_$_NSView", "_OBJC_METACLASS_$_NSView", "__udivti3", "plain"].map(bare) == ["strdup", "NSView", "NSView", "_udivti3", "plain"]

doc_json =
	\\{"metadata":{"externalID":"c:@F@CGMainDisplayID","title":"CGMainDisplayID()","modules":[{"name":"Core Graphics"}]},"x":1}

doc_kind = Documentation({ data_url: "https://developer.apple.com/tutorials/data/documentation/coregraphics/cgmaindisplayid.json" })

## A documentation page that names the C identifier gives this record in the interfaces.json format.
expect {
	source = source_record({ kind: doc_kind, symbol: "_CGMainDisplayID", url: "https://developer.apple.com/documentation/coregraphics/cgmaindisplayid", body: doc_json.to_utf8(), retrieved_at })?
	expected =
		\\{"url":"https://developer.apple.com/documentation/coregraphics/cgmaindisplayid","data_url":"https://developer.apple.com/tutorials/data/documentation/coregraphics/cgmaindisplayid.json","external_id":"c:@F@CGMainDisplayID","title":"CGMainDisplayID()","documented_modules":["Core Graphics"],"evidence_kind":"exact_C_identifier","retrieved_at":"2026-11-30T01:02:03+00:00","response_sha256":"28eddba1e41304773e4550f0e127c99319e38a6487bc5982a837180443313589"}
	Ok(source) == JsonValue.parse(expected)
}

## A documentation page for another symbol is refused with its title and external id.
expect {
	result = source_record({ kind: doc_kind, symbol: "_CGOther", url: "u", body: doc_json.to_utf8(), retrieved_at })
	result == Err(DocumentsOther({ data_url: "https://developer.apple.com/tutorials/data/documentation/coregraphics/cgmaindisplayid.json", title: "'CGMainDisplayID()'", external_id: "'c:@F@CGMainDisplayID'", name: "CGOther" }))
}

## A title equal to the symbol is enough, and a missing title is null.
expect {
	by_title =
		\\{"metadata":{"title":"NSApp","modules":[]}}
	no_title =
		\\{"metadata":{"externalID":"c:objc(cs)NSView"}}
	titled = source_record({ kind: doc_kind, symbol: "_NSApp", url: "u", body: by_title.to_utf8(), retrieved_at })?
	untitled = source_record({ kind: doc_kind, symbol: "_OBJC_CLASS_$_NSView", url: "u", body: no_title.to_utf8(), retrieved_at })?
	actual =
		\\titled: ${Str.inspect(titled.get("external_id"))} ${Str.inspect(titled.get("documented_modules"))}
		\\untitled: ${Str.inspect(untitled.get("title"))} ${Str.inspect(untitled.get("documented_modules"))}
	expected =
		\\titled: Ok(String("")) Ok(Array([]))
		\\untitled: Ok(Null) Ok(Array([]))
	actual == expected
}

## A body that is not documentation JSON is refused.
expect source_record({ kind: doc_kind, symbol: "_x", url: "u", body: "<html>".to_utf8(), retrieved_at }).is_err()

man_html =
	\\<p><b>char *</b>
	\\<b>strdup</b>&nbsp;(<i>const char *s1</i>);</p> &amp;lt; &#x28;

## A man page that shows the function before "(" gives this record in the interfaces.json format.
expect {
	source = source_record({ kind: ManPage, symbol: "_strdup", url: "https://developer.apple.com/library/archive/x/man3/strdup.3.html", body: man_html.to_utf8(), retrieved_at })?
	expected =
		\\{"url":"https://developer.apple.com/library/archive/x/man3/strdup.3.html","documented_modules":[],"evidence_kind":"exact_function_name_in_manpage_synopsis","retrieved_at":"2026-11-30T01:02:03+00:00","response_sha256":"ba3eb15eeaeef7376628428e8a07e8c541f00bee583623b7c1b99b7c104b12a9"}
	Ok(source) == JsonValue.parse(expected)
}

## A man page must show the whole name, followed by "(".
expect {
	shows = |html| source_record({ kind: ManPage, symbol: "_strdup", url: "u", body: html.to_utf8(), retrieved_at }).is_ok()
	actual =
		\\tagged: ${Str.inspect(shows("<b>strdup</b> <i>(</i>"))}
		\\entity: ${Str.inspect(shows("strdup&#40;"))}
		\\longer name: ${Str.inspect(shows("mystrdup("))}
		\\no call: ${Str.inspect(shows("strdup is a function"))}
	expected =
		\\tagged: True
		\\entity: True
		\\longer name: False
		\\no call: False
	actual == expected
}

## A pinned source records the first line that holds the identifier as a whole word.
expect {
	commit = "0123456789abcdef0123456789abcdef01234567"
	url = "https://raw.githubusercontent.com/apple-oss-distributions/libc/${commit}/string/strdup.c"
	body =
		\\// mystrdup is not it
		\\#include <x>
		\\char *strdup(const char *);
		\\strdup again
		\\
	source = source_record({ kind: SourceFile({ revision: commit }), symbol: "_strdup", url, body: body.to_utf8(), retrieved_at })?
	expected =
		\\{"url":"https://raw.githubusercontent.com/apple-oss-distributions/libc/0123456789abcdef0123456789abcdef01234567/string/strdup.c","evidence_kind":"public_open_source_identifier","identifier":"strdup","line":3,"revision":"0123456789abcdef0123456789abcdef01234567","retrieved_at":"2026-11-30T01:02:03+00:00","response_sha256":"5160655fe830564db133203c84adf2e8e112470db3daefa31044d7a92e566837"}
	Ok(source) == JsonValue.parse(expected)
}

## A source that holds the identifier only inside longer words is refused.
expect source_record({ kind: SourceFile({ revision: "r" }), symbol: "_strdup", url: "u", body: "mystrdup strdup_r".to_utf8(), retrieved_at }) == Err(NotHeld({ url: "u", identifier: "strdup" }))

## Tags go as the regex <[^>]+> removes them, and references decode.
expect {
	actual =
		\\tags: ${strip_tags("a<>b<c<d>e<f")}
		\\references: ${unescape_html("&amp;lt; &#40;x&#x29; &#0; &#65 &bogus; &nbsp;|")}
	expected =
		\\tags: a<>be<f
		\\references: &lt; (x) ${"\u(fffd)"} A &bogus;  |
	actual == expected
}

## The time is written as Python's isoformat writes UTC.
expect python_utc("2026-10-15T03:49:45Z") == "2026-10-15T03:49:45+00:00"

small_catalog =
	\\{"schema_version":1,"libraries":[{"name":"libSystem","path":"p","symbols":[{"name":"_b","sources":[{"url":"u1"},{"url":"u2"}]},{"name":"_d","sources":[]}]}]}

## A new symbol is added with its source and the symbols stay sorted by name.
expect {
	catalog = JsonValue.parse(small_catalog)?
	source = JsonValue.parse("{\"url\":\"u3\"}")?
	updated = add_source(catalog, { library: "libSystem", symbol: "_c", source })?
	expected =
		\\{"schema_version":1,"libraries":[{"name":"libSystem","path":"p","symbols":[{"name":"_b","sources":[{"url":"u1"},{"url":"u2"}]},{"name":"_c","sources":[{"url":"u3"}]},{"name":"_d","sources":[]}]}]}
	Ok(updated) == JsonValue.parse(expected)
}

## A known symbol replaces its source with the same url, which moves to the end.
expect {
	catalog = JsonValue.parse(small_catalog)?
	source = JsonValue.parse("{\"url\":\"u1\",\"line\":7}")?
	updated = add_source(catalog, { library: "libSystem", symbol: "_b", source })?
	expected =
		\\{"schema_version":1,"libraries":[{"name":"libSystem","path":"p","symbols":[{"name":"_b","sources":[{"url":"u2"},{"url":"u1","line":7}]},{"name":"_d","sources":[]}]}]}
	Ok(updated) == JsonValue.parse(expected)
}

## A library that the catalog does not list is refused.
expect {
	catalog = JsonValue.parse(small_catalog)?
	add_source(catalog, { library: "AppKit", symbol: "_b", source: JsonValue.Null }) == Err(UnknownLibrary("AppKit"))
}
