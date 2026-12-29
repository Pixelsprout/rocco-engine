## The projects that the person opened, the newest first, and the text that keeps
## them between two runs.
##
## The text has one line for its format and version, then one JSON object for each
## project:
##
## ```
## rocco-projects 1
## {"opened":1798639200,"path":"/home/pip/village","prefab":"prefab/village"}
## ```
##
## `opened` is in seconds from 1970 in UTC, and an empty `prefab` is none. A
## person or another program can change the text, so any text must read. A line
## that does not read stays in the text as it is. A change that an old Editor
## would lose, such as a new field, needs a new version.
Recents :: { projects : List(Project), kept : List(Str), version : [Known, Newer] }.{

	Project : { path : Str, last : [NoPrefab, Prefab(Str)], opened : I64 }

	## The key of the text in the settings store.
	key : Str
	key = "projects"

	none : Recents
	none = { projects: [], kept: [], version: Known }

	read : Str -> Recents
	read = |text| {
		lines = text.split_on("\n").keep_if(|line| line.trim() != "")
		{ version, rows } = match lines {
			[first, .. as rest] => match version_of(first) {
				Ok(1) => { version: Known, rows: rest }
				Ok(_) => { version: Newer, rows: [] }
				Err(_) => { version: Known, rows: lines }
			}
			[] => { version: Known, rows: [] }
		}
		rows.fold(
			{ ..none, version },
			|recents, line| match project_of(line) {
				Ok({ path, .. }) if recents.projects.any(|project| project.path == path) => recents
				Ok(project) => { ..recents, projects: recents.projects.append(project) }
				Err(_) => { ..recents, kept: recents.kept.append(line) }
			},
		)
	}

	## The text to save. A `Newer` one must stay as it is, so there is none.
	write : Recents -> Try(Str, [Newer])
	write = |recents| match recents.version {
		Newer => Err(Newer)
		Known => Ok(Str.join_with(List.join([["rocco-projects 1"], recents.projects.map(line_of), recents.kept]), "\n"))
	}

	## What the person must know about the text: a newer Editor wrote it, or some
	## lines do not read.
	problem : Recents -> [NoProblem, Newer, Unread(U64)]
	problem = |{ kept, version, .. }| if version == Newer {
		Newer
	} else if kept.is_empty() {
		NoProblem
	} else {
		Unread(kept.len())
	}

	projects : Recents -> List(Project)
	projects = |recents| recents.projects

	## Puts a project first. It takes the place of the one with the same path.
	open : Recents, Project -> Recents
	open = |recents, project| { ..recents, projects: [project].concat(remove(recents, project.path).projects) }

	remove : Recents, Str -> Recents
	remove = |recents, path| { ..recents, projects: recents.projects.drop_if(|project| project.path == path) }

	is_eq : _
}

Line : { path : Str, prefab : Str, opened : I64 }

version_of : Str -> Try(U64, [NotOurs])
version_of = |line| match line.trim().split_on(" ") {
	["rocco-projects", number] => match U64.from_str(number) {
		Ok(version) if version > 0 => Ok(version)
		_ => Err(NotOurs)
	}
	_ => Err(NotOurs)
}

line_of : Recents.Project -> Str
line_of = |{ path, last, opened }| {
	prefab = match last {
		NoPrefab => ""
		Prefab(name) => name
	}
	Json.to_str({ path, prefab, opened })
}

project_of : Str -> Try(Recents.Project, [NotOurs])
project_of = |line| {
	parsed : Try(Line, [InvalidJson(Str)])
	parsed = Json.parse(line)
	match parsed {
		Ok({ path, prefab, opened }) if path != "" => Ok({ path, last: if (prefab == "") NoPrefab else Prefab(prefab), opened })
		_ => Err(NotOurs)
	}
}

village : Recents.Project
village = { path: "/home/pip/village", last: Prefab("prefab/village"), opened: 1798639200 }

moss : Recents.Project
moss = { path: "/home/pip/moss", last: NoPrefab, opened: 1798000000 }

two =
	\\rocco-projects 1
	\\{"opened":1798639200,"path":"/home/pip/village","prefab":"prefab/village"}
	\\{"opened":1798000000,"path":"/home/pip/moss","prefab":""}

## The text of two projects reads and writes back the same, also with the line ends of Windows.
expect {
	recents = Recents.read(two)
	(recents.projects(), recents.problem(), recents.write(), Recents.read(two.replace_each("\n", "\r\n")) == recents) == ([village, moss], NoProblem, Ok(two), True)
}

## A path keeps its spaces, quotes, backslashes, line breaks and characters outside ASCII.
expect {
	paths = ["/a b/\"c\"", "C:\\games\\new", "/a\nb\tc\rd", "/h\u(e9)llo/\u(1f600)"]
	recents = paths.fold(Recents.none, |all, path| all.open({ ..moss, path }))
	Ok(Recents.read(recents.write()?)) == Ok(recents)
}

## No text is an empty list.
expect (Recents.read(""), Recents.read("rocco-projects 1\n")) == (Recents.none, Recents.none)

## A line that does not read stays in the text, and the other projects still show. So does a text with no first line, or with one that is not ours.
expect {
	cut = Recents.read("${two}\n{\"path\":\"/home/pi")
	rows = two.drop_prefix("rocco-projects 1\n")
	bare = ["${rows}", "what is this\n${rows}", "rocco-projects x\n${rows}"].map(Recents.read)
	next = cut.remove(village.path).open({ ..village, opened: 5 }).write()?
	actual =
		\\Shown: ${Str.inspect(cut.projects() == [village, moss])}
		\\Problems: ${Str.inspect([cut].concat(bare).map(Recents.problem))}
		\\Bare: ${Str.inspect(bare.all(|recents| recents.projects() == [village, moss]))}
		\\Kept: ${Str.inspect(next.ends_with("\n{\"path\":\"/home/pi") and Recents.read(next).problem() == Unread(1))}
	actual ==
		\\Shown: True
		\\Problems: [Unread(1), NoProblem, Unread(1), Unread(1)]
		\\Bare: True
		\\Kept: True
}

## Any broken text reads, and each line of it is in the next text.
expect {
	broken = ["{}", "[1,2]", "null", "{\"path\":5}", "{\"path\":\"\",\"prefab\":\"\",\"opened\":1}", "{\"path\":\"/a\",\"prefab\":\"\",\"opened\":\"x\"}", "\u(0)\u(1)", "rocco-projects", "rocco-projects 0", "rocco-projects -1"]
	next = Recents.read(Str.join_with(broken, "\n")).open(moss).write()?
	broken.all(|line| next.split_on("\n").contains(line)) and Recents.read(next).projects() == [moss]
}

## The text of a newer Editor shows no project and is never written, also after a change.
expect {
	newer = Recents.read(two.replace_first("rocco-projects 1", "rocco-projects 2"))
	(newer.projects(), newer.problem(), newer.write(), newer.open(moss).remove(moss.path).write()) == ([], Newer, Err(Newer), Err(Newer))
}

## Opening a project puts it first once, with its new Prefab and time. Removing takes it out, and a path that is not there changes nothing.
expect {
	recents = Recents.read(two)
	again = { ..moss, last: Prefab("prefab/moss"), opened: 1798639300 }
	(recents.open(again).projects(), recents.remove(village.path).projects(), recents.remove("/nowhere") == recents) == ([again, village], [moss], True)
}
