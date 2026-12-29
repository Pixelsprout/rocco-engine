## The projects that the person opened, the newest first, and the saved values
## that keep them between two runs.
##
## Each project has a value of its own, so two open Editors do not undo each
## other's writes. The key is `project-` and a hash of the path. The value has a
## line for its format and version, then one JSON object:
##
## ```
## rocco-project 1
## {"opened":1798639200,"path":"/home/pip/village","prefab":"prefab/village"}
## ```
##
## `opened` is in seconds from 1970 in UTC, and an empty `prefab` is none. A
## person or another program can change a value, so any text must read. The
## Editor never writes over a value that it does not read. A change that an old
## Editor would lose, such as a new field, needs a new version.
Recents :: List({ key : Str, value : [Known(Project), Newer, Unread] }).{

	Project : { path : Str, last : [NoPrefab, Prefab(Str)], opened : I64 }

	Saved : { key : Str, value : Str }

	none : Recents
	none = Recents.([])

	## Reads the values of the Store and leaves out the ones of other keys.
	read : List(Saved) -> Recents
	read = |saved| Recents.(
		saved.keep_if(|{ key, .. }| key.starts_with(prefix)).map(|{ key, value }| { key, value: read_value(value) }),
	)

	## A project that has two values shows once, with the newer one.
	projects : Recents -> List(Project)
	projects = |recents| known(recents).map(|{ project, .. }| project).sort_with(newest_first).fold(
		[],
		|all, project| if (all.any(|each| each.path == project.path)) all else all.append(project),
	)

	## How many values a newer Editor wrote, and how many do not read.
	problems : Recents -> { newer : U64, unread : U64 }
	problems = |Recents.(entries)| {
		newer: entries.keep_if(|{ value, .. }| value == Newer).len(),
		unread: entries.keep_if(|{ value, .. }| value == Unread).len(),
	}

	## Remembers a project, and gives the value to save. It takes the place of the
	## value with the same path.
	open : Recents, Project -> { recents : Recents, saved : Saved }
	open = |recents, project| {
		Recents.(entries) = recents
		key = keys(recents, project.path).first() ?? free_key(entries.map(|entry| entry.key), project.path)
		{
			recents: Recents.(entries.drop_if(|entry| entry.key == key).append({ key, value: Known(project) })),
			saved: { key, value: write_value(project) },
		}
	}

	## The keys to remove so that a project is gone.
	keys : Recents, Str -> List(Str)
	keys = |recents, path| known(recents).keep_if(|{ project, .. }| project.path == path).map(|{ key, .. }| key)

	## The list after the Store removed a key.
	without : Recents, Str -> Recents
	without = |Recents.(entries), key| Recents.(entries.drop_if(|entry| entry.key == key))

	is_eq : _
}

prefix = "project-"

known : Recents -> List({ key : Str, project : Recents.Project })
known = |Recents.(entries)| entries.keep_oks(
	|{ key, value }| match value {
		Known(project) => Ok({ key, project })
		_ => Err(NotKnown)
	},
)

Line : { path : Str, prefab : Str, opened : I64 }

# A key has at most 64 bytes. One that another value holds gets a number, so the
# Editor keeps that value.
free_key : List(Str), Str -> Str
free_key = |taken, path| {
	first = "${prefix}${Str.from_utf8_lossy(Crypto.SHA256.hash(path.to_utf8()).to_hex().to_utf8().take_first(32))}"
	List.from_iter((2.U64).to(taken.len() + 1)).fold(first, |key, number| if (taken.contains(key)) "${first}-${number.to_str()}" else key)
}

newest_first : Recents.Project, Recents.Project -> [Before, Same, After]
newest_first = |a, b| if (a.opened > b.opened) Before else if (a.opened < b.opened) After else Same

read_value : Str -> [Known(Recents.Project), Newer, Unread]
read_value = |text| match text.split_on("\n").keep_if(|line| line.trim() != "") {
	[first, .. as rest] => match (version_of(first), rest) {
		(Ok(1), [line]) => project_of(line).map_ok(|project| Known(project)) ?? Unread
		(Ok(1), _) => Unread
		(Ok(_), _) => Newer
		(Err(_), _) => Unread
	}
	[] => Unread
}

write_value : Recents.Project -> Str
write_value = |{ path, last, opened }| {
	prefab = match last {
		NoPrefab => ""
		Prefab(name) => name
	}
	"rocco-project 1\n${Json.to_str({ path, prefab, opened })}"
}

version_of : Str -> Try(U64, [NotOurs])
version_of = |line| match line.trim().split_on(" ") {
	["rocco-project", number] => match U64.from_str(number) {
		Ok(version) if version > 0 => Ok(version)
		_ => Err(NotOurs)
	}
	_ => Err(NotOurs)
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

village_value : Recents.Saved
village_value = {
	key: "project-by-hand",
	value: \\rocco-project 1
		\\{"opened":1798639200,"path":"/home/pip/village","prefab":"prefab/village"}
}

# Opens each project in turn, and gives the values of the Store after that.
store_of : List(Recents.Project) -> List(Recents.Saved)
store_of = |projects| projects.fold(
	{ recents: Recents.none, store: [] },
	|{ recents, store }, project| {
		next = recents.open(project)
		{ recents: next.recents, store: store.drop_if(|{ key, .. }| key == next.saved.key).append(next.saved) }
	},
).store

## A value reads and writes back the same, also with the line ends of Windows.
expect {
	recents = Recents.read([village_value, { key: "theme", value: "light" }])
	windows = Recents.read([{ ..village_value, value: village_value.value.replace_each("\n", "\r\n") }])
	(recents.projects(), recents.problems(), recents.open(village).saved, windows == recents) == ([village], { newer: 0, unread: 0 }, village_value, True)
}

## A path keeps its spaces, quotes, backslashes, line breaks and characters outside ASCII. Its key fits in 64 bytes.
expect {
	paths = ["/a b/\"c\"", "C:\\games\\new", "/a\nb\tc\rd", "/h\u(e9)llo/\u(1f600)", "/long".repeat(200)]
	store = store_of(paths.map(|path| { ..moss, path }))
	read = Recents.read(store).projects().map(|project| project.path)
	(paths.all(|path| read.contains(path)), read.len(), store.all(|{ key, .. }| key.count_utf8_bytes() <= 64)) == (True, 5, True)
}

## The newest project is first. A second open puts a project first once, with its new Prefab and time and in the same value.
expect {
	recents = Recents.read(store_of([moss, village]))
	again = { ..moss, last: Prefab("prefab/moss"), opened: 1798639300 }
	(recents.projects(), recents.open(again).recents.projects(), store_of([moss, village, again]).len()) == ([village, moss], [again, village], 2)
}

## Two Editors that start with one list keep each other's projects.
expect {
	start = Recents.read(store_of([moss]))
	ours = start.open(village).saved
	theirs = start.open({ ..moss, path: "/home/pip/reef", opened: 5 }).saved
	Recents.read(store_of([moss]).concat([ours, theirs])).projects().map(|project| project.path) == [village.path, moss.path, "/home/pip/reef"]
}

## A project with two values, such as a copied file, shows once with the newer one. All its keys go with it.
expect {
	old = { ..village, opened: 1, last: NoPrefab }
	recents = Recents.read([{ ..Recents.none.open(old).saved, key: "project-copy" }, village_value])
	both = recents.keys(village.path)
	(recents.projects(), both, both.fold(recents, Recents.without) == Recents.none, recents.keys("/nowhere")) == ([village], ["project-copy", "project-by-hand"], True, [])
}

## Any broken value reads as a problem and hides no other project.
expect {
	bodies = ["{}", "[1,2]", "null", "{\"path\":5}", "{\"opened\":1,\"path\":\"\",\"prefab\":\"\"}", "{\"opened\":\"x\",\"path\":\"/a\",\"prefab\":\"\"}", "{\"path\":\"/home/pi", "\u(0)\u(1)", ""].map(|line| "rocco-project 1\n${line}")
	broken = bodies.concat(["", "rocco-project", "rocco-project 0\n{}", "rocco-project x\n{}", "${village_value.value}\nmore"])
	recents = Recents.read(broken.map(|value| { key: "project-${value}", value }).append(village_value))
	(recents.projects(), recents.problems()) == ([village], { newer: 0, unread: 14 })
}

## A project whose own value is broken or from a newer Editor gets another key, so the old value stays.
expect {
	{ key, .. } = Recents.none.open(village).saved
	lost = [{ key, value: "rocco-project 2\nx" }, { key: "${key}-2", value: "broken" }]
	recents = Recents.read(lost)
	next = recents.open(village)
	(recents.problems(), next.saved.key == "${key}-3", next.recents.problems(), next.recents.projects()) == ({ newer: 1, unread: 1 }, True, { newer: 1, unread: 1 }, [village])
}
