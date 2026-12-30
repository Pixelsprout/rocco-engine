import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import lib.Text

RocLint := [].{
	usage =
		\\usage: roc scripts/tools.roc roc-lint [<folder>]
		\\
		\\Checks the .roc files that git lists for five rules that a reviewer
		\\would otherwise find by eye. It prints each finding as
		\\<path>:<line>: <rule>: <text>.
		\\
		\\  path-text-split       a split of path.display(), because Windows writes a
		\\                        path with backslashes. Use filename or parent
		\\  positional-arguments  a top-level annotation with 3 or more positional
		\\                        arguments (roc-style.md, Name what travels together)
		\\  static-str-call       a call such as Str.trim(line) on a value
		\\                        (AGENTS.md, Call a method on its receiver)
		\\  ticket-in-comment     a ticket or PR reference in a # comment
		\\  unused-member         a function or value in a module type block that no
		\\                        other file names (roc-style.md, The type block is
		\\                        the public surface)
		\\
		\\A line "<path>: <rule>: <subject>" in scripts/roc-lint-allow.txt allows
		\\a finding, such as "scripts/build.roc: positional-arguments: game_run".
		\\The subject * allows every finding of the rule in that file. An allow
		\\line that matches no finding is itself a finding (stale-allow).
		\\
		\\With a folder, it checks only the files under that folder. Without one, it
		\\checks every file except the fixture in scripts/roc-lint-fixture/.
		\\
		\\Exit status: 0 when it finds nothing, 1 when it finds something, 2 when
		\\git or a file read failed.

	Options : { scope : [Repository, Folder(Str)] }

	parse : List(Str) -> Try(Options, [Usage])
	parse = |args| match args {
		[] => Ok({ scope: Repository })
		[folder] if !folder.starts_with("-") => Ok({ scope: Folder(folder.drop_suffix("/")) })
		_ => Err(Usage)
	}

	run! : Options => Try({}, [Exit(I32)])
	run! = |{ scope }| match read_sources!(scope) {
		Ok({ sources, allowed }) => {
			findings = allow(lint(sources), { allowed, scope })
			for finding in findings {
				Stdout.line!(finding_line(finding)) ?? {}
			}
			if (findings.is_empty()) Ok({}) else Err(Exit(1))
		}
		Err(problem) => {
			Stderr.line!("roc-lint: ${Str.inspect(problem)}") ?? {}
			Err(Exit(2))
		}
	}
}

Source : { path : Str, text : Str }

Rule : [PathTextSplit, PositionalArguments, StaticStrCall, TicketInComment, UnusedMember, StaleAllow]

# subject is what an allow line names: a function, a Str call such as
# "Str.trim", a reference or a member.
Finding : { path : Str, line : U64, rule : Rule, subject : Str, text : Str }

fixture_folder = "scripts/roc-lint-fixture"

allow_file = "scripts/roc-lint-allow.txt"

read_sources! : [Repository, Folder(Str)] => Try({ sources : List(Source), allowed : Str }, _)
read_sources! = |scope| {
	pathspec = match scope {
		Repository => ["*.roc", ":(exclude)${fixture_folder}"]
		Folder(folder) => ["${folder}/*.roc"]
	}
	listed = Cmd.new("git").args(List.join([["ls-files", "--"], pathspec]).map(OsStr.from_str)).capture!()?
	var $sources = []
	for path in Text.lines(listed).keep_if(|line| !line.is_empty()) {
		text = Path.read_utf8!(Path.utf8(path))?
		$sources = $sources.append({ path, text })
	}
	allowed = Path.read_utf8!(Path.utf8(allow_file))?
	Ok({ sources: $sources, allowed })
}

finding_line : Finding -> Str
finding_line = |{ path, line, rule, text, .. }| "${path}:${line.to_str()}: ${rule_name(rule)}: ${text}"

rule_name : Rule -> Str
rule_name = |rule| match rule {
	PathTextSplit => "path-text-split"
	PositionalArguments => "positional-arguments"
	StaticStrCall => "static-str-call"
	TicketInComment => "ticket-in-comment"
	UnusedMember => "unused-member"
	StaleAllow => "stale-allow"
}

# Drops each finding that a line of the allow file names, and adds a finding
# for each allow line in scope that names none.
allow : List(Finding), { allowed : Str, scope : [Repository, Folder(Str)] } -> List(Finding)
allow = |findings, { allowed, scope }| {
	entries =
		allowed
			.split_on("\n")
			.map_with_index(|text, index| { text: text.trim(), line: index + 1 })
			.keep_if(|entry| !entry.text.is_empty() and !entry.text.starts_with("#"))
	is_allowed = |entry, finding| {
		prefix = "${finding.path}: ${rule_name(finding.rule)}: "
		entry.text == "${prefix}${finding.subject}" or entry.text == "${prefix}*"
	}
	is_in_scope = |entry| match scope {
		Repository => True
		Folder(folder) => entry.text.starts_with("${folder}/")
	}
	stale =
		entries
			.keep_if(|entry| is_in_scope(entry) and !findings.any(|finding| is_allowed(entry, finding)))
			.map(|entry| { path: allow_file, line: entry.line, rule: StaleAllow, subject: entry.text, text: "${entry.text} matches no finding. Remove the line." })
	findings.keep_if(|finding| !entries.any(|entry| is_allowed(entry, finding))).concat(stale)
}

lint : List(Source) -> List(Finding)
lint = |sources| {
	files = sources.map(|source| { path: source.path, lines: scan(source.text) })
	usage = names_used(files)
	files.join_map(
		|file|
			List.join([
				path_text_splits(file),
				positional_arguments(file),
				static_str_calls(file),
				ticket_references(file),
				unused_members(file, usage),
			]).sort_by(|finding| finding.line),
	)
}

# One line of a file after the scan. code keeps the code with the text of each
# string blanked, and place says where the line starts.
Line : { number : U64, code : Str, comment : [Plain(Str), Doc, NoComment], place : Place }

# Outer is the top level of the file. Block is directly inside a type block,
# such as `RocLint := [].{`, or inside a type block nested in one.
Place : [Outer, Block(U64), Inner]

ScannedFile : { path : Str, lines : List(Line) }

Opener : [TypeBlock, Bracket]

scan : Str -> List(Line)
scan = |text| {
	var $openers = []
	var $lines = []
	var $number = 1
	for raw in Text.lines(text) {
		{ code, comment } = split_comment(raw.to_utf8())
		place =
			if $openers.is_empty() {
				Outer
			} else if $openers.all(|opener| opener == TypeBlock) {
				Block($openers.len())
			} else {
				Inner
			}
		$lines = $lines.append({ number: $number, code: Str.from_utf8_lossy(code), comment, place })
		$openers = track_openers($openers, code)
		$number = $number + 1
	}
	$lines
}

track_openers : List(Opener), List(U8) -> List(Opener)
track_openers = |openers, code| {
	var $openers = openers
	var $previous = ' '
	for byte in code {
		if byte == '{' and $previous == '.' {
			$openers = $openers.append(TypeBlock)
		} else if byte == '{' or byte == '(' or byte == '[' {
			$openers = $openers.append(Bracket)
		} else if byte == '}' or byte == ')' or byte == ']' {
			$openers = $openers.drop_last(1)
		}
		$previous = byte
	}
	$openers
}

# A string ends at the end of its line, so each line starts in code.
Frame : [InString, InMultiline, Interpolation(U64)]

# Splits one line into its code and its comment. The code keeps each quote
# but blanks the text between, apart from the code in each ${...}.
split_comment : List(U8) -> { code : List(U8), comment : [Plain(Str), Doc, NoComment] }
split_comment = |bytes| {
	var $code = []
	var $frames = []
	var $index = 0
	while $index < bytes.len() {
		byte = bytes.get($index) ?? ' '
		next = bytes.get($index + 1) ?? ' '
		in_code = match $frames.last() {
			Ok(InString) | Ok(InMultiline) => False
			Ok(Interpolation(_)) | Err(ListWasEmpty) => True
		}
		if in_code {
			if byte == '#' {
				rest = bytes.drop_first($index + 1)
				comment = if (next == '#') Doc else Plain(Str.from_utf8_lossy(rest))
				return { code: $code, comment }
			} else if byte == '"' {
				$frames = $frames.append(InString)
				$code = $code.append(byte)
			} else if byte == '\\' and next == '\\' {
				$frames = $frames.append(InMultiline)
				$code = $code.concat(['\\', '\\'])
				$index = $index + 1
			} else if byte == '\'' {
				close = bytes.drop_first($index + 1).find_first_index(|candidate| candidate == '\'') ?? 0
				skip = if (next == '\\') close + 1 else close
				$code = $code.concat(['\'', '\''])
				$index = $index + skip + 1
			} else if byte == '}' and $frames.last() == Ok(Interpolation(0)) {
				$frames = $frames.drop_last(1)
				$code = $code.append(' ')
			} else {
				$frames = match $frames.last() {
					Ok(Interpolation(depth)) if byte == '{' => $frames.drop_last(1).append(Interpolation(depth + 1))
					Ok(Interpolation(depth)) if byte == '}' => $frames.drop_last(1).append(Interpolation(depth - 1))
					_ => $frames
				}
				$code = $code.append(byte)
			}
		} else if byte == '$' and next == '{' {
			$frames = $frames.append(Interpolation(0))
			$code = $code.concat([' ', ' '])
			$index = $index + 1
		} else if byte == '"' and $frames.last() == Ok(InString) {
			$frames = $frames.drop_last(1)
			$code = $code.append(byte)
		} else if byte == '\\' and $frames.last() == Ok(InString) {
			$code = $code.concat([' ', ' '])
			$index = $index + 1
		} else {
			$code = $code.append(' ')
		}
		$index = $index + 1
	}
	{ code: $code, comment: NoComment }
}

path_text_splits : ScannedFile -> List(Finding)
path_text_splits = |file|
	file
		.lines
		.keep_if(|line| line.code.contains(".display().split_"))
		.map(
			|line| {
				text = "The text of a path has backslashes on Windows. Use Path.filename or Path.parent."
				{ path: file.path, line: line.number, rule: PathTextSplit, subject: "display", text }
			},
		)

positional_arguments : ScannedFile -> List(Finding)
positional_arguments = |file| {
	# The platform fixes the shape of each function that a header names.
	fixed = header_names(file.lines)
	var $findings = []
	for line in file.lines {
		is_top_level = match line.place {
			Outer | Block(_) => True
			Inner => False
		}
		match line.code.trim().split_first(" : ") {
			Ok({ before: name, after: annotation }) if is_top_level and is_value_name(name) and !well_known_methods.contains(name) and !fixed.contains(name) =>
				match count_arguments(annotation.to_utf8()) {
					Arguments(count) if count >= 3 => {
						text = "${name} takes ${count.to_str()} positional arguments. Take a record (roc-style.md, Name what travels together)."
						$findings = $findings.append({ path: file.path, line: line.number, rule: PositionalArguments, subject: name, text })
					}
					_ => {}
				}
			_ => {}
		}
	}
	$findings
}

static_str_calls : ScannedFile -> List(Finding)
static_str_calls = |file| {
	var $findings = []
	for line in file.lines {
		pieces = line.code.split_on("Str.")
		for index in 1..<pieces.len() {
			before = pieces.get(index - 1) ?? ""
			after = (pieces.get(index) ?? "").to_utf8()
			name_length = after.find_first_index(|byte| !is_name_byte(byte)) ?? after.len()
			name = Str.from_utf8_lossy(after.take_first(name_length))
			arguments = after.drop_first(name_length)
			is_call_on_value = match arguments {
				['(', .. as rest] => rest.find_first(|byte| byte != ' ') != Ok(')')
				_ => False
			}
			is_qualified = match before.to_utf8().last() {
				Ok(byte) => is_name_byte(byte) or byte == '.'
				Err(ListWasEmpty) => False
			}
			if is_call_on_value and !is_qualified and !allowed_str_calls.contains(name) and !name.starts_with("from_") {
				text = "Str.${name}(...) is a static call on a value. Call ${name} on its receiver (AGENTS.md, Call a method on its receiver)."
				$findings = $findings.append({ path: file.path, line: line.number, rule: StaticStrCall, subject: "Str.${name}", text })
			}
		}
	}
	$findings
}

allowed_str_calls = ["join_with", "inspect"]

ticket_references : ScannedFile -> List(Finding)
ticket_references = |file| {
	var $findings = []
	for line in file.lines {
		match line.comment {
			Plain(comment) =>
				for reference in references_in(comment) {
					text = "The comment names ${reference}. Keep the lasting reason and drop the reference."
					$findings = $findings.append({ path: file.path, line: line.number, rule: TicketInComment, subject: reference, text })
				}
			Doc | NoComment => {}
		}
	}
	$findings
}

# A task id counts only in parentheses or after "dex", "task" or "ticket", so
# a target name such as x64glibc is not one.
references_in : Str -> List(Str)
references_in = |comment| {
	words = comment_words(comment)
	var $references = []
	for index in 0..<words.len() {
		word = words.get(index) ?? ""
		previous = if (index == 0) "" else words.get(index - 1) ?? ""
		next = words.get(index + 1) ?? ""
		if is_issue_number(word) {
			$references = $references.append(word)
		} else if word == "PR" and (is_digits(next.to_utf8()) or is_issue_number(next)) {
			$references = $references.append("PR ${next}")
		} else if is_task_id(word) and ((previous == "(" and next == ")") or ["dex", "task", "ticket"].contains(previous.with_ascii_lowercased())) {
			$references = $references.append(word)
		}
	}
	$references
}

# Splits a comment into runs of letters, digits, _ and #, with each
# parenthesis as a word of its own.
comment_words : Str -> List(Str)
comment_words = |comment| {
	var $words = []
	var $word = []
	for byte in comment.to_utf8() {
		if is_name_byte(byte) or byte == '#' {
			$word = $word.append(byte)
		} else {
			if !$word.is_empty() {
				$words = $words.append(Str.from_utf8_lossy($word))
				$word = []
			}
			if byte == '(' or byte == ')' {
				$words = $words.append(Str.from_utf8_lossy([byte]))
			}
		}
	}
	if ($word.is_empty()) $words else $words.append(Str.from_utf8_lossy($word))
}

is_issue_number : Str -> Bool
is_issue_number = |word| match word.to_utf8() {
	['#', .. as digits] => is_digits(digits)
	_ => False
}

is_digits : List(U8) -> Bool
is_digits = |bytes| !bytes.is_empty() and bytes.all(is_digit)

# A dex task id is 8 lower-case letters and digits with at least one of each.
is_task_id : Str -> Bool
is_task_id = |word| {
	bytes = word.to_utf8()
	is_lower = |byte| byte >= 'a' and byte <= 'z'
	bytes.len() == 8 and bytes.all(|byte| is_lower(byte) or is_digit(byte)) and bytes.any(is_digit) and bytes.any(is_lower)
}

is_digit : U8 -> Bool
is_digit = |byte| byte >= '0' and byte <= '9'

# A name through a package import is "Module.member". Through an import from
# the same folder it is "dir/Module.member", so two folders' Foliage.roc stay apart.
Usage : { named : Set(Str), methods : List({ path : Str, names : Set(Str) }) }

Import : { key : Str, local : Str, exposed : List(Str) }

names_used : List(ScannedFile) -> Usage
names_used = |files| {
	var $named = Set.empty()
	var $methods = []
	for file in files {
		lines = file.lines.map(|line| { place: line.place, words: code_words(line.code) })
		imported = lines.keep_oks(|line| if (line.place == Outer) parse_import(line.words, dir_of(file.path)) else Err(NotAnImport))
		var $calls = Set.empty()
		for found in imported {
			for name in found.exposed {
				$named = $named.insert("${found.key}.${name}")
			}
		}
		for line in lines {
			words = line.words
			for index in 0..<words.len() {
				word = words.get(index) ?? ""
				if words.get(index + 1) == Ok(".") {
					member = words.get(index + 2) ?? ""
					match imported.find_first(|found| found.local == word) {
						Ok(found) if is_name(member) => {
							$named = $named.insert("${found.key}.${member}")
						}
						_ => {}
					}
				} else if word == "." and words.get(index + 2) == Ok("(") {
					$calls = $calls.insert(words.get(index + 1) ?? "")
				}
			}
		}
		$methods = $methods.append({ path: file.path, names: $calls })
	}
	{ named: $named, methods: $methods }
}

# Reads `import pf.Stdout`, `import linalg.Vec3 as V` and
# `import Vocabulary exposing [Command]`.
parse_import : List(Str), Str -> Try(Import, [NotAnImport])
parse_import = |words, dir| match words {
	["import", first, .. as rest] if is_name(first) => {
		var $path = [first]
		var $rest = rest
		while $rest.first() == Ok(".") {
			$path = $path.append($rest.get(1) ?? "")
			$rest = $rest.drop_first(2)
		}
		module_name = $path.last() ?? first
		key = if ($path.len() == 1) "${dir}/${module_name}" else module_name
		match $rest {
			["as", local, ..] => Ok({ key, local, exposed: [] })
			["exposing", "[", .. as names] => Ok({ key, local: module_name, exposed: names.keep_if(is_name) })
			_ => Ok({ key, local: module_name, exposed: [] })
		}
	}
	_ => Err(NotAnImport)
}

unused_members : ScannedFile, Usage -> List(Finding)
unused_members = |file, usage| {
	dir = dir_of(file.path)
	module_name = file.path.drop_prefix("${dir}/").drop_suffix(".roc")
	var $findings = []
	var $members = []
	var $state = BeforeBlock
	for line in file.lines {
		code = line.code.trim()
		match $state {
			BeforeBlock if line.place == Outer and code.ends_with(".{") and (code.starts_with("${module_name} := ") or code.starts_with("${module_name} :: ")) => {
				$state = InBlock(if (code.ends_with("[].{")) Namespace else ValueType)
			}
			InBlock(_) if line.place == Outer => {
				$state = AfterBlock
			}
			InBlock(kind) if line.place == Block(1) and line.code.starts_with("\t") and !line.code.starts_with("\t\t") =>
				match code_words(code) {
					[name, ":", ..] | [name, "=", ..] if is_value_name(name) and !$members.contains(name) and !well_known_methods.contains(name) => {
						$members = $members.append(name)
						is_named = usage.named.contains("${dir}/${module_name}.${name}") or usage.named.contains("${module_name}.${name}")
						is_called = kind == ValueType and usage.methods.any(|other| other.path != file.path and other.names.contains(name))
						if !is_named and !is_called {
							text = "No other file names ${module_name}.${name}. Move it below the type block (roc-style.md, The type block is the public surface)."
							$findings = $findings.append({ path: file.path, line: line.number, rule: UnusedMember, subject: name, text })
						}
					}
					_ => {}
				}
			_ => {}
		}
	}
	$findings
}

# The names in an app or platform header. The header ends at the first import
# or definition.
header_names : List(Line) -> List(Str)
header_names = |lines| {
	var $names = []
	for line in lines {
		words = code_words(line.code)
		is_body = match words {
			["import", ..] => True
			[_, ":", ..] | [_, "=", ..] => line.place == Outer
			_ => False
		}
		if is_body {
			return $names
		}
		$names = $names.concat(words.keep_if(is_name))
	}
	$names
}

# Splits code into names, with each other character but a space or tab as a
# word of its own. A ! that ends a name stays with it.
code_words : Str -> List(Str)
code_words = |code| {
	var $words = []
	var $word = []
	for byte in code.to_utf8() {
		if is_name_byte(byte) or (byte == '!' and !$word.is_empty()) {
			$word = $word.append(byte)
		} else {
			if !$word.is_empty() {
				$words = $words.append(Str.from_utf8_lossy($word))
				$word = []
			}
			if byte != ' ' and byte != '\t' {
				$words = $words.append(Str.from_utf8_lossy([byte]))
			}
		}
	}
	if ($word.is_empty()) $words else $words.append(Str.from_utf8_lossy($word))
}

dir_of : Str -> Str
dir_of = |path| match path.split_last("/") {
	Ok({ before, .. }) => before
	Err(NotFound) => "."
}

is_name : Str -> Bool
is_name = |word| match word.to_utf8() {
	[first, ..] => is_name_byte(first) and !is_digit(first)
	[] => False
}

# The arguments before the first -> or => outside brackets. NotAFunction when
# the annotation has no arrow outside brackets.
count_arguments : List(U8) -> [Arguments(U64), NotAFunction]
count_arguments = |bytes| {
	var $depth = 0
	var $commas = 0
	var $previous = ' '
	for byte in bytes {
		if byte == '(' or byte == '[' or byte == '{' {
			$depth = $depth + 1
		} else if byte == ')' or byte == ']' or byte == '}' {
			$depth = $depth - 1
		} else if $depth == 0 and byte == ',' {
			$commas = $commas + 1
		} else if $depth == 0 and byte == '>' and ($previous == '-' or $previous == '=') {
			return Arguments($commas + 1)
		}
		$previous = byte
	}
	NotAFunction
}

is_value_name : Str -> Bool
is_value_name = |name| match name.to_utf8() {
	[first, .. as rest] if first >= 'a' and first <= 'z' => rest.all(|byte| is_name_byte(byte) or byte == '!')
	_ => False
}

is_name_byte : U8 -> Bool
is_name_byte = |byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') or byte == '_'

# The methods that Roc syntax or a builtin calls by name. Their shape is fixed.
well_known_methods = [
	"to_inspect",
	"to_str",
	"is_eq",
	"to_hash",
	"is_lt",
	"is_lte",
	"is_gt",
	"is_gte",
	"plus",
	"minus",
	"times",
	"div_by",
	"div_trunc_by",
	"rem_by",
	"negate",
	"not",
	"range_exclusive_to",
	"range_inclusive_to",
	"range_iter",
	"from_numeral",
	"from_quote",
	"from_interpolation",
	"iter",
	"next",
	"parser_for",
	"encoder_for",
	"encode",
	"decode",
	"map",
	"map!",
	"map2",
]

## A three-argument top-level function is a finding.
expect {
	text =
		\\between : Str, Str, Str -> Try(Str, [NotFound])
		\\between = |text, start, end| Err(NotFound)
	lint([{ path: "A.roc", text }]) == [{ path: "A.roc", line: 1, rule: PositionalArguments, subject: "between", text: "between takes 3 positional arguments. Take a record (roc-style.md, Name what travels together)." }]
}

## A subject and a record, a callback's own arguments, a local annotation and a function the platform requires are no finding.
expect {
	text =
		\\app [step] { pf: platform "../platform/main.roc" }
		\\step : Model, Input, F32 -> Model
		\\count_while : List(U8), { keep : U8 -> Bool, start : U64 } -> U64
		\\fold : List(a), (a, a, a -> a) -> a
		\\main = {
		\\	local : Str, Str, Str -> Str
		\\	local = |a, b, c| a
		\\}
	lint([{ path: "A.roc", text }]) == []
}

## A static Str call on a value is a finding, also inside an interpolation.
expect {
	text = Str.join_with(["lines = Str.split_on(log, \"\\n\")", "label = \"\${Str.trim(name)}\""], "\n")
	actual = lint([{ path: "A.roc", text }]).map(|finding| "${finding.line.to_str()}: ${finding.text}")
	actual == ["1: Str.split_on(...) is a static call on a value. Call split_on on its receiver (AGENTS.md, Call a method on its receiver).", "2: Str.trim(...) is a static call on a value. Call trim on its receiver (AGENTS.md, Call a method on its receiver)."]
}

## The allowed Str calls, a Str function passed as a value, OsStr and text in a string are no finding.
expect {
	text =
		\\joined = Str.join_with(parts, ", ")
		\\shown = Str.inspect(value)
		\\decoded = Str.from_utf8(bytes)
		\\names = args.map(OsStr.display)
		\\trimmed = lines.map(Str.trim)
		\\hint = "write Str.trim(line) as line.trim()"
	lint([{ path: "A.roc", text }]) == []
}

## A PR number, an issue number or a dex task id in a # comment is a finding.
expect {
	text =
		\\# The fix from PR 47.
		\\x = 1 # See #47.
		\\# Moved here by the lint ticket (6g49vi3x).
		\\	# Kept until dex task a824w1zm closes.
	actual = lint([{ path: "A.roc", text }]).map(|finding| "${finding.line.to_str()}: ${finding.text}")
	expected = [
		"1: The comment names PR 47. Keep the lasting reason and drop the reference.",
		"2: The comment names #47. Keep the lasting reason and drop the reference.",
		"3: The comment names 6g49vi3x. Keep the lasting reason and drop the reference.",
		"4: The comment names a824w1zm. Keep the lasting reason and drop the reference.",
	]
	actual == expected
}

## A doc comment, a target name, a word in parentheses and a # in a string are no finding.
expect {
	text =
		\\## Fixes PR 47.
		\\# Roc links x64glibc with the stub libraries (optional).
		\\# PR review asked for a record.
		\\colour = "#47"
	lint([{ path: "A.roc", text }]) == []
}

sample_module =
	\\Sample := [].{
	\\	Options : { verbose : Bool }
	\\
	\\	parse : Str -> Options
	\\	parse = |text| { verbose: text == "-v" }
	\\
	\\	helper : Str -> Str
	\\	helper = |text| text
	\\}

## A function or value in a type block that no other file names is a finding. A type is not.
expect {
	tool =
		\\app [main!] { pf: platform "cli.roc" }
		\\import Sample
		\\main! = |args| Sample.parse(args)
	lint([{ path: "tool/Sample.roc", text: sample_module }, { path: "tool/main.roc", text: tool }])
		== [
			{ path: "tool/Sample.roc", line: 7, rule: UnusedMember, subject: "helper", text: "No other file names Sample.helper. Move it below the type block (roc-style.md, The type block is the public surface)." },
		]
}

## A member named through an alias, an exposing list or a method call, a well-known method and an app's own block are no finding.
expect {
	counter =
		\\Counter :: U64.{
		\\	start : Counter
		\\	start = Counter.(0)
		\\
		\\	bump : Counter -> Counter
		\\	bump = |Counter.(count)| Counter.(count + 1)
		\\
		\\	to_str : Counter -> Str
		\\	to_str = |Counter.(count)| count.to_str()
		\\}
	tool =
		\\app [main!] { pf: platform "cli.roc", counter: "../counter/main.roc" }
		\\import counter.Counter as C
		\\import Sample exposing [Options, helper]
		\\Local := [].{
		\\	unused : Str
		\\	unused = ""
		\\}
		\\main! = |args| Sample.parse(args).bump(C.start)
	sources = [
		{ path: "tool/Sample.roc", text: sample_module },
		{ path: "counter/Counter.roc", text: counter },
		{ path: "tool/main.roc", text: tool },
	]
	lint(sources) == []
}

## A split of a path's text is a finding. A split of other text and a path's file name are not.
expect {
	text =
		\\a = path.display().split_on("/").last()
		\\b = path.filename().map_ok(Path.display)
		\\c = name.split_on("/")
	lint([{ path: "A.roc", text }]).map(|finding| "${finding.line.to_str()}: ${rule_name(finding.rule)}") == ["1: path-text-split"]
}

## A member that only a same-named module in another folder names is a finding.
expect {
	tool =
		\\app [main!] { pf: platform "cli.roc" }
		\\import Sample
		\\main! = |args| Sample.helper(Sample.parse(args))
	sources = [
		{ path: "tool/Sample.roc", text: sample_module },
		{ path: "other/Sample.roc", text: sample_module },
		{ path: "tool/main.roc", text: tool },
	]
	lint(sources).map(|finding| "${finding.path}:${finding.line.to_str()}") == ["other/Sample.roc:4", "other/Sample.roc:7"]
}

## An allow line hides each finding it names, and an allow line that names no finding is a finding.
expect {
	findings = lint([{ path: "A.roc", text: "x = Str.trim(a)\ny = Str.trim(b)\nz = Str.to_utf8(c)" }])
	allowed =
		\\# The style debt that roc-lint allows.
		\\A.roc: static-str-call: Str.trim
		\\B.roc: unused-member: helper
	actual = allow(findings, { allowed, scope: Repository }).map(|finding| "${finding.path}:${finding.line.to_str()}: ${rule_name(finding.rule)}: ${finding.subject}")
	actual == ["A.roc:3: static-str-call: Str.to_utf8", "scripts/roc-lint-allow.txt:3: stale-allow: B.roc: unused-member: helper"]
}

## A star allows every subject, and in a folder only the allow lines under it can be stale.
expect {
	findings = lint([{ path: "a/A.roc", text: "x = Str.trim(a)\ny = Str.to_utf8(b)" }])
	allowed = "a/A.roc: static-str-call: *\nb/B.roc: unused-member: helper"
	allow(findings, { allowed, scope: Folder("a") }) == []
}

## A string with an interpolation, a nested string and a brace does not end the type block.
expect {
	text = Str.join_with(
		[
			"Sample := [].{",
			"\tlabel = |name| \"\${name.drop_prefix(\"_\")} {\"",
			"\thelper = |text| text",
			"}",
		],
		"\n",
	)
	lint([{ path: "tool/Sample.roc", text }]).map(|finding| finding.subject) == ["label", "helper"]
}

## With no arguments it checks the repository, and with one it checks that folder.
expect {
	actual =
		\\none: ${Str.inspect(RocLint.parse([]))}
		\\folder: ${Str.inspect(RocLint.parse(["scripts/roc-lint-fixture/"]))}
		\\option: ${Str.inspect(RocLint.parse(["--fix"]))}
		\\two folders: ${Str.inspect(RocLint.parse(["scripts", "examples"]))}
	expected =
		\\none: Ok({ scope: Repository })
		\\folder: Ok({ scope: Folder("scripts/roc-lint-fixture") })
		\\option: Err(Usage)
		\\two folders: Err(Usage)
	actual == expected
}
