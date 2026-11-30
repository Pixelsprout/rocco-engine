import pf.Path

# roc test follows imports, so an entry file also tests each module it
# imports. A * in a pattern stands for one name in one folder.
TestFiles := [].{
	roc_entry_files = ["scripts/tools.roc", "scripts/build.roc", "examples/*/main.roc", "examples/tutorial/*/main.roc", "examples/*/checks/*.roc"]

	# packages/ui/main.roc does not expose TextCorpus.roc, so roc test on the
	# package skips its expects.
	package_entry_files = ["packages/*/main.roc", "packages/ui/TextCorpus.roc", "scripts/lib/main.roc"]

	# Gives the files that the patterns name, in pattern order, each pattern's
	# files sorted by name.
	expand! : List(Str) => Try(List(Str), _)
	expand! = |patterns| {
		var $files = []
		for pattern in patterns {
			var $paths = [""]
			for segment in pattern.split_on("/") {
				if segment.contains("*") {
					var $found = []
					for folder in $paths {
						for name in list_names!(folder)? {
							if is_match({ pattern: segment, name }) {
								$found = $found.append(join(folder, name))
							}
						}
					}
					$paths = $found
				} else {
					$paths = $paths.map(|folder| join(folder, segment))
				}
			}
			for path in $paths {
				if Path.utf8(path).is_file!() ?? False {
					$files = $files.append(path)
				}
			}
		}
		Ok($files)
	}
}

# The empty folder is the current one.
join : Str, Str -> Str
join = |folder, name| if (folder == "") name else "${folder}/${name}"

# A name that is not a folder has no names in it, as in the shell.
list_names! : Str => Try(List(Str), _)
list_names! = |folder| {
	path = Path.utf8(if (folder == "") "." else folder)
	if !(path.is_dir!() ?? False) {
		return Ok([])
	}
	var $names = []
	for entry in path.list!()? {
		match entry.filename() {
			Ok(name) => {
				$names = $names.append(name.display())
			}
			Err(_) => {}
		}
	}
	Ok($names.sort_with(compare_names))
}

# Str has no ordering, so this compares the UTF-8 bytes.
compare_names : Str, Str -> [Before, Same, After]
compare_names = |left, right| compare_bytes(left.to_utf8(), right.to_utf8())

compare_bytes : List(U8), List(U8) -> [Before, Same, After]
compare_bytes = |left, right| match left {
	[] => if (right.is_empty()) Same else Before
	[left_first, .. as left_rest] => match right {
		[] => After
		[right_first, .. as right_rest] => if (left_first < right_first) Before else if (left_first > right_first) After else compare_bytes(left_rest, right_rest)
	}
}

# A pattern holds at most one *.
is_match : { pattern : Str, name : Str } -> Bool
is_match = |{ pattern, name }| match pattern.split_on("*") {
	[prefix, suffix] => !name.starts_with(".") and name.to_utf8().len() >= prefix.to_utf8().len() + suffix.to_utf8().len() and name.starts_with(prefix) and name.ends_with(suffix)
	_ => name == pattern
}

## Names sort by their bytes, so a shorter name sorts before a longer one that starts with it.
expect ["pong", "post", "camera", "cards", "card"].sort_with(compare_names) == ["camera", "card", "cards", "pong", "post"]

## A * matches any name except a hidden one, as in the shell.
expect {
	actual =
		\\pong: ${Str.inspect(is_match({ pattern: "*", name: "pong" }))}
		\\.DS_Store: ${Str.inspect(is_match({ pattern: "*", name: ".DS_Store" }))}
	expected =
		\\pong: True
		\\.DS_Store: False
	actual == expected
}

## The text around a * must match too.
expect {
	actual =
		\\canopy.roc: ${Str.inspect(is_match({ pattern: "*.roc", name: "canopy.roc" }))}
		\\canopy.py: ${Str.inspect(is_match({ pattern: "*.roc", name: "canopy.py" }))}
		\\check_canopy.roc: ${Str.inspect(is_match({ pattern: "check_*.roc", name: "check_canopy.roc" }))}
		\\check.roc: ${Str.inspect(is_match({ pattern: "check_*.roc", name: "check.roc" }))}
	expected =
		\\canopy.roc: True
		\\canopy.py: False
		\\check_canopy.roc: True
		\\check.roc: False
	actual == expected
}
