import ui.Widget

## The text of a project's folder path. A path that starts with "/" has only that
## separator, because a macOS or Linux name can hold a backslash.
ProjectPath := [].{

	## The path in a text that a person typed or pasted. Quotes around it,
	## `file://` before it, a backslash before a space and a separator after it do
	## not matter. `~` is `NoHome`, because no one tells the Editor the home folder.
	read : Str, Widget.System -> Try(Str, [Empty, NoHome, NotFull])
	read = |text, system| {
		path = clean(text)
		if path.is_empty() {
			Err(Empty)
		} else if path.starts_with("~") {
			Err(NoHome)
		} else if if (system == Windows) has_drive(path) or path.starts_with("\\\\") else path.starts_with("/") {
			Ok(path)
		} else {
			Err(NotFull)
		}
	}

	## The whole path of one that starts at the folder `from`, such as the start
	## argument `examples/village`. A `..` after a name is `NotFull`, because the
	## name can be a link to another place.
	whole : Str, { from : Str, system : Widget.System } -> Try(Str, [Empty, NoHome, NotFull])
	whole = |text, { from, system }| match read(text, system) {
		Err(NotFull) => {
			path = clean(text)
			is_windows = system == Windows
			# Windows reads \a and C:a from the current drive.
			is_drive = is_windows and (path.starts_with("\\") or path.starts_with("/") or path.contains(":"))
			names = (if (is_windows) parts(path) else path.split_on("/")).drop_if(|part| part == "" or part == ".")
			ups = names.take_first(names.find_first_index(|part| part != "..") ?? names.len())
			rest = names.drop_first(ups.len())
			if from == "" or is_drive or rest.contains("..") {
				Err(NotFull)
			} else {
				top = ups.fold(from, |folder, _| parent(folder))
				Ok(rest.fold(drop_end(top), |folder, part| inside(folder, { name: part, system })))
			}
		}
		done => done
	}

	## The path of a file or a folder in a folder.
	inside : Str, { name : Str, system : Widget.System } -> Str
	inside = |folder, { name: part, system }| {
		separator = if (system == Windows) "\\" else "/"
		if (folder.ends_with(separator)) "${folder}${part}" else "${folder}${separator}${part}"
	}

	## Why `read` refused a text.
	advice : [NoHome, NotFull], Widget.System -> Str
	advice = |wrong, system| {
		example = match system {
			MacOS => "/Users/pip/games/village"
			Windows => "C:\\games\\village"
			Other => "/home/pip/games/village"
		}
		match wrong {
			NoHome => "Type the whole path, such as ${example}. The Editor does not know the folder that ~ stands for."
			NotFull => "Type the whole path, such as ${example}."
		}
	}

	## True for a text that a person means as a path and not as words to search
	## for, on any system.
	is_like : Str -> Bool
	is_like = |text| {
		path = unquoted(text.trim())
		["/", "~", "\\\\", "file:"].any(|start| path.starts_with(start)) or has_drive(path)
	}

	## The name of the project: the last part of its path.
	name : Str -> Str
	name = |path| match parts(path).keep_if(|part| part != "").last() {
		Ok(part) => part
		Err(_) => path
	}

	## The folder that holds the project.
	parent : Str -> Str
	parent = |path| {
		rest = path.drop_suffix(name(path))
		if (rest.is_empty()) path else drop_end(rest)
	}

	## Two letters for a project with no picture: the first ones of two words of
	## the name, or of its one word. A font has only ASCII characters.
	letters : Str -> Str
	letters = |path| {
		is_letter = |byte| {
			lower = byte.bitwise_or(0x20)
			(lower >= 'a' and lower <= 'z') or (byte >= '0' and byte <= '9')
		}
		spaced = name(path).to_utf8().map(|byte| if (byte == '-' or byte == '_') ' ' else byte).keep_if(|byte| byte == ' ' or is_letter(byte))
		words = Str.from_utf8_lossy(spaced).split_on(" ").map(Str.to_utf8).keep_if(|word| !word.is_empty())
		found = match words {
			[] => ['?']
			[word] => word.take_first(2)
			[first, second, ..] => first.take_first(1).concat(second.take_first(1))
		}
		Str.from_utf8_lossy(found).with_ascii_uppercased()
	}
}

parts : Str -> List(Str)
parts = |path| if (path.starts_with("/")) path.split_on("/") else Str.join_with(path.split_on("\\"), "/").split_on("/")

has_drive : Str -> Bool
has_drive = |path| match path.to_utf8() {
	[letter, ':', '/', ..] | [letter, ':', '\\', ..] => letter.bitwise_or(0x20) >= 'a' and letter.bitwise_or(0x20) <= 'z'
	_ => False
}

unquoted : Str -> Str
unquoted = |text| {
	quote = ["\"", "'"].find_first(|mark| text.starts_with(mark)) ?? ""
	text.drop_prefix(quote).drop_suffix(quote)
}

clean : Str -> Str
clean = |text| {
	bare = unquoted(text.trim())
	path = if bare.starts_with("file://") {
		found = from_url(bare.drop_prefix("file://"))
		if (has_drive(found.drop_prefix("/"))) found.drop_prefix("/") else found
	} else {
		bare.replace_each("\\ ", " ")
	}
	drop_end(path)
}

# The separators at the end, but not the one that makes "/" or "C:\" a folder.
drop_end : Str -> Str
drop_end = |path| {
	is_windows = !path.starts_with("/")
	var $short = path
	while $short.count_utf8_bytes() > 1 and !(is_windows and $short.count_utf8_bytes() == 3) and ($short.ends_with("/") or (is_windows and $short.ends_with("\\"))) {
		$short = $short.drop_suffix(if ($short.ends_with("/")) "/" else "\\")
	}
	$short
}

# A URL writes a space as %20.
from_url : Str -> Str
from_url = |url| {
	digit = |byte| {
		lower = byte.bitwise_or(0x20)
		if byte >= '0' and byte <= '9' {
			Ok(byte - '0')
		} else if lower >= 'a' and lower <= 'f' {
			Ok(lower - 'a' + 10)
		} else {
			Err(NoDigit)
		}
	}
	var $rest = url.to_utf8()
	var $found = []
	while !$rest.is_empty() {
		{ byte, len } = match $rest {
			['%', high, low, ..] => match (digit(high), digit(low)) {
				(Ok(a), Ok(b)) => { byte: a * 16 + b, len: 3 }
				_ => { byte: '%', len: 1 }
			}
			[first, ..] => { byte: first, len: 1 }
			[] => crash "from_url: the loop has a byte"
		}
		$found = $found.append(byte)
		$rest = $rest.drop_first(len)
	}
	Str.from_utf8($found) ?? url
}

## A paste of a path works with quotes, as a file URL, with the escapes of a terminal and with a separator at its end.
expect {
	texts = ["/home/pip/village", " '/home/pip/village/' ", "\"/home/pip/village\"\n", "file:///home/pip/village//"]
	spaced = ["/home/pip/My\\ Game", "file:///home/pip/My%20Game", "'/home/pip/My Game'"]
	(texts.map(|text| ProjectPath.read(text, Other)), spaced.map(|text| ProjectPath.read(text, MacOS)), ProjectPath.read("/", MacOS)) == (List.repeat(Ok("/home/pip/village"), 4), List.repeat(Ok("/home/pip/My Game"), 3), Ok("/"))
}

## Windows has drives and network folders, and its separator can be either one.
expect {
	texts = ["C:\\games\\village\\", "c:/games/village", "\\\\server\\games\\village", "file:///C:/games/village", "C:\\"]
	texts.map(|text| ProjectPath.read(text, Windows)) == [Ok("C:\\games\\village"), Ok("c:/games/village"), Ok("\\\\server\\games\\village"), Ok("C:/games/village"), Ok("C:\\")]
}

## A path that is not whole has a reason. A path of another system is not whole either.
expect {
	seen = ["", " \"\" ", "~/village", "games/village", "C:\\games"].map(|text| ProjectPath.read(text, MacOS))
	(seen, ProjectPath.read("/home/pip", Windows)) == ([Err(Empty), Err(Empty), Err(NoHome), Err(NotFull), Err(NotFull)], Err(NotFull))
}

## A relative path starts at the folder of the start. A full one stays as it is.
expect {
	from = |folder, system| |text| ProjectPath.whole(text, { from: folder, system })
	texts = ["examples/village", "./examples//village/", ".", "..", "../../other", "../../../../..", "/games/orchard"]
	texts.map(from("/home/pip/rocco", MacOS)) == [Ok("/home/pip/rocco/examples/village"), Ok("/home/pip/rocco/examples/village"), Ok("/home/pip/rocco"), Ok("/home/pip"), Ok("/home/other"), Ok("/"), Ok("/games/orchard")]
		and ["games", "../games"].map(from("/", Other)) == [Ok("/games"), Ok("/games")]
		and ["examples/village", "..\\orchard", "a\\b", "D:\\games"].map(from("C:\\rocco", Windows)) == [Ok("C:\\rocco\\examples\\village"), Ok("C:\\orchard"), Ok("C:\\rocco\\a\\b"), Ok("D:\\games")]
}

## A path stays without a whole one when no folder is known, after a link, or on another drive of Windows.
expect {
	windows = ["\\games", "/games", "D:games"].map(|text| ProjectPath.whole(text, { from: "C:\\rocco", system: Windows }))
	others = [("games", ""), ("a/../b", "/home/pip")].map(|(text, from)| ProjectPath.whole(text, { from, system: MacOS }))
	List.join([windows, others]) == List.repeat(Err(NotFull), 5) and ProjectPath.whole("~/games", { from: "/home/pip", system: MacOS }) == Err(NoHome)
}

## A search text is a path only by its start.
expect ["/home", "'/home/pip'", "~/games", "file:///home", "C:\\games", "\\\\server", "village", "games/village", "a:b", ""].map(ProjectPath.is_like) == [True, True, True, True, True, True, False, False, False, False]

## The name is the last part and the parent the rest. A backslash belongs to a name on macOS and Linux.
expect {
	seen = ["/home/pip/village", "/village", "/", "C:\\games\\village", "C:\\village", "/home/a\\b"].map(|path| (ProjectPath.name(path), ProjectPath.parent(path)))
	seen == [("village", "/home/pip"), ("village", "/"), ("/", "/"), ("village", "C:\\games"), ("village", "C:\\"), ("a\\b", "/home")]
}

## The letters come from two words, or from one. A name with no ASCII letter has a question mark.
expect ["/g/night-shift", "/g/village", "/g/the_old mill", "/g/x", "/g/\u(4e2d)", "/g/2-fast"].map(ProjectPath.letters) == ["NS", "VI", "TO", "X", "?", "2F"]
