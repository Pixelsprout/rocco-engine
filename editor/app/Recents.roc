import ProjectPath

## The projects that the person opened, the newest first, and the saved values
## that keep them between two runs.
##
## Each project has a value of its own, so two open Editors do not undo each
## other's writes. The key is `project-` and a hash of the path. An Editor writes
## it only when it opens the project. The value has a line for its format and
## version, then one JSON object:
##
## ```
## rocco-project 1
## {"opened":1798639200,"path":"/home/pip/village","prefab":"prefab/village"}
## ```
##
## `opened` is in seconds from 1970 in UTC, and an empty `prefab` is none. The
## last Prefab can change while the project is open, and then it goes in another
## value: the key has `prefab-` in place of `project-`, and the value is the name
## alone. That one counts before `prefab`. It is no project by itself, so an open
## Editor cannot put back a project that another one removed.
##
## A person or another program can change a value, so any text must read. The
## Editor never writes over a value that it does not read. A change that an old
## Editor would lose, such as a new field, needs a new version.
Recents :: List({ key : Str, value : [Known(Project), Newer, Unread] }).{

	Project : { path : ProjectPath, last : Last, opened : I64 }

	Last : [NoPrefab, Prefab(Str)]

	Saved : { key : Str, value : Str }

	none : Recents
	none = Recents.([])

	## Reads the values of the Store and leaves out the ones of other keys.
	read : List(Saved) -> Recents
	read = |saved| Recents.(
		saved.keep_if(|{ key, .. }| key.starts_with(prefix)).map(
			|{ key, value }| {
				lasts = saved.keep_if(|each| each.key == last_key(key)).keep_oks(|each| read_last(each.value))
				match (read_value(value), lasts) {
					(Known(project), [last, ..]) => { key, value: Known({ ..project, last }) }
					(other, _) => { key, value: other }
				}
			},
		),
	)

	## The first value of a project in a Store without it.
	new_value : Project -> Saved
	new_value = |project| { key: free_key([], project.path), value: write_value(project) }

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

	## Remembers that a project is open, and gives the value to save. It takes the
	## place of the value with the same path and keeps the last Prefab.
	open : Recents, { path : ProjectPath, opened : I64 } -> { recents : Recents, saved : Saved }
	open = |recents, { path, opened }| {
		Recents.(entries) = recents
		key = newest_key(recents, path) ?? free_key(entries.map(|entry| entry.key), path)
		project = { path, last: recents.last_of(path), opened }
		{
			recents: Recents.(entries.drop_if(|entry| entry.key == key).append({ key, value: Known(project) })),
			saved: { key, value: write_value(project) },
		}
	}

	last_of : Recents, ProjectPath -> Last
	last_of = |recents, path| recents.projects().find_first(|project| project.path == path).map_ok(|project| project.last) ?? NoPrefab

	## Remembers the last Prefab of a project, and gives the value to save.
	keep_last : Recents, { path : ProjectPath, last : Last } -> Try({ recents : Recents, saved : Saved }, [NoProject])
	keep_last = |recents, { path, last }| {
		Recents.(entries) = recents
		key = newest_key(recents, path) ? |_| NoProject
		changed = entries.map(
			|entry| match entry.value {
				Known(project) if entry.key == key => { key, value: Known({ ..project, last }) }
				_ => entry
			},
		)
		Ok({ recents: Recents.(changed), saved: { key: last_key(key), value: name_of(last) } })
	}

	## The list after the host said that the folder at `path` is the one at `real`.
	## The newest value of that folder stays. `gone` are the keys of the others,
	## to remove from the Store.
	at_real : Recents, { path : ProjectPath, real : ProjectPath } -> { recents : Recents, gone : List(Str) }
	at_real = |recents, { path, real }| if path == real {
		{ recents, gone: [] }
	} else {
		Recents.(entries) = recents
		moved = Recents.(
			entries.map(
				|entry| match entry.value {
					Known(project) if project.path == path => { ..entry, value: Known({ ..project, path: real }) }
					_ => entry
				},
			),
		)
		kept = newest_key(moved, real)
		older = known(moved).keep_if(|{ key, project }| project.path == real and Ok(key) != kept).map(|{ key, .. }| key)
		{ recents: older.fold(moved, Recents.without), gone: older.join_map(with_last) }
	}

	## The keys to remove so that a project is gone.
	keys : Recents, ProjectPath -> List(Str)
	keys = |recents, path| known(recents).keep_if(|{ project, .. }| project.path == path).join_map(|{ key, .. }| with_last(key))

	## The list after the Store removed a key.
	without : Recents, Str -> Recents
	without = |Recents.(entries), key| Recents.(entries.drop_if(|entry| entry.key == key))

	is_eq : _
}

prefix = "project-"

last_key : Str -> Str
last_key = |key| "prefab-${key.drop_prefix(prefix)}"

with_last : Str -> List(Str)
with_last = |key| [key, last_key(key)]

newest_key : Recents, ProjectPath -> Try(Str, [NotFound])
newest_key = |recents, path| known(recents).keep_if(|{ project, .. }| project.path == path).sort_with(|a, b| newest_first(a.project, b.project)).first().map_ok(|{ key, .. }| key).map_err(|_| NotFound)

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
free_key : List(Str), ProjectPath -> Str
free_key = |taken, path| {
	first = "${prefix}${Str.from_utf8_lossy(Crypto.SHA256.hash(path.to_str().to_utf8()).to_hex().to_utf8().take_first(32))}"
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
write_value = |{ path, last, opened }| "rocco-project 1\n${Json.to_str({ path: path.to_str(), prefab: name_of(last), opened })}"

name_of : Recents.Last -> Str
name_of = |last| match last {
	NoPrefab => ""
	Prefab(name) => name
}

read_last : Str -> Try(Recents.Last, [NotOurs])
read_last = |text| match text.trim() {
	"" => Ok(NoPrefab)
	name if name.starts_with("prefab/") and !name.contains("\n") => Ok(Prefab(name))
	_ => Err(NotOurs)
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
		Ok({ path, prefab, opened }) if path != "" => Ok({ path: ProjectPath.trusted(path), last: if (prefab == "") NoPrefab else Prefab(prefab), opened })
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

# The Store after a write.
put : List(Recents.Saved), Recents.Saved -> List(Recents.Saved)
put = |store, saved| store.drop_if(|{ key, .. }| key == saved.key).append(saved)

# The Store after an Editor opened a project with a Prefab.
opens : List(Recents.Saved), Recents.Project -> List(Recents.Saved)
opens = |store, { path, last, opened }| {
	open = Recents.read(store).open({ path, opened })
	match open.recents.keep_last({ path, last }) {
		Ok({ saved, .. }) => put(put(store, open.saved), saved)
		Err(NoProject) => []
	}
}

store_of : List(Recents.Project) -> List(Recents.Saved)
store_of = |projects| projects.fold([], opens)

## A value reads and writes back the same, also with the line ends of Windows.
expect {
	recents = Recents.read([village_value, { key: "theme", value: "light" }])
	windows = Recents.read([{ ..village_value, value: village_value.value.replace_each("\n", "\r\n") }])
	(recents.projects(), recents.problems(), recents.open({ path: village.path, opened: village.opened }).saved, windows == recents) == ([village], { newer: 0, unread: 0 }, village_value, True)
}

## A path keeps its spaces, quotes, backslashes, line breaks and characters outside ASCII. Its key fits in 64 bytes.
expect {
	paths = List.map(["/a b/\"c\"", "C:\\games\\new", "/a\nb\tc\rd", "/h\u(e9)llo/\u(1f600)", "/long".repeat(200)], ProjectPath.trusted)
	store = store_of(paths.map(|path| { ..moss, path }))
	read = Recents.read(store).projects().map(|project| project.path)
	(paths.all(|path| read.contains(path)), read.len(), store.all(|{ key, .. }| key.count_utf8_bytes() <= 64)) == (True, 5, True)
}

## The newest project is first. A second open puts a project first once, with its new Prefab and time and in the same values.
expect {
	again = { ..moss, last: Prefab("prefab/moss"), opened: 1798639300 }
	(Recents.read(store_of([moss, village])).projects(), Recents.read(store_of([moss, village, again])).projects(), store_of([moss, village, again]).len()) == ([village, moss], [again, village], 4)
}

## Two Editors that start with one list keep each other's projects.
expect {
	start = Recents.read(store_of([moss]))
	ours = start.open({ path: village.path, opened: village.opened }).saved
	theirs = start.open({ path: "/home/pip/reef", opened: 5 }).saved
	Recents.read(store_of([moss]).concat([ours, theirs])).projects().map(|project| project.path) == [village.path, moss.path, "/home/pip/reef"]
}

## An Editor that is open for a while changes only the last Prefab. The newer time of another Editor stays, and so does the removal of the project.
expect {
	last = { path: village.path, last: Prefab("prefab/inn") }
	store = store_of([village])
	old = Recents.read(store)
	saved = old.keep_last(last)?.saved
	later = put(opens(store, { ..village, opened: village.opened + 60 }), saved)
	removed = old.keys(village.path).fold(store, |all, key| all.drop_if(|value| value.key == key))
	(Recents.read(later).projects(), removed, Recents.read(put(removed, saved)) == Recents.none) == ([{ ..village, last: last.last, opened: village.opened + 60 }], [], True)
}

## A value of the last Prefab that does not read leaves the one of the project. An empty one is none.
expect {
	last_with = |text| Recents.read([village_value, { key: "prefab-by-hand", value: text }]).last_of(village.path)
	["prefab/inn\n", "", "mesh/lantern", "prefab/a\nprefab/b"].map(last_with) == [Prefab("prefab/inn"), NoPrefab, village.last, village.last]
}

## Two values whose folders are one folder become one project with the newer value, and the key of the other one goes. The next open writes the real path there.
expect {
	link = { ..village, path: "/home/pip/link", last: Prefab("prefab/inn"), opened: village.opened + 60 }
	recents = Recents.read(store_of([village, link, moss]))
	key_of = |path| Recents.new_value({ ..village, path }).key
	merged = recents.at_real({ path: link.path, real: village.path })
	turned = Recents.read(store_of([link, { ..village, opened: link.opened + 60 }])).at_real({ path: link.path, real: village.path })
	actual =
		\\Projects: ${Str.inspect(merged.recents.projects() == [{ ..link, path: village.path }, moss])}
		\\Old value goes: ${Str.inspect(merged.gone == with_last(key_of(village.path)))}
		\\Next open: ${Str.inspect(merged.recents.open({ path: village.path, opened: 1 }).saved.key == key_of(link.path))}
		\\Old link goes: ${Str.inspect((turned.gone == with_last(key_of(link.path)), turned.recents.projects().map(|project| project.path.to_str())))}
		\\One path: ${Str.inspect(recents.at_real({ path: village.path, real: village.path }) == { recents, gone: [] })}
	actual ==
		\\Projects: True
		\\Old value goes: True
		\\Next open: True
		\\Old link goes: (True, ["/home/pip/village"])
		\\One path: True
}

## A project with two values, such as a copied file, shows once with the newer one. All its keys go with it.
expect {
	old = { ..village, opened: 1, last: NoPrefab }
	recents = Recents.read([{ ..Recents.new_value(old), key: "project-copy" }, village_value])
	both = recents.keys(village.path)
	(recents.projects(), both, both.fold(recents, Recents.without) == Recents.none, recents.keys("/nowhere")) == ([village], ["project-copy", "prefab-copy", "project-by-hand", "prefab-by-hand"], True, [])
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
	{ key, .. } = Recents.new_value(village)
	lost = [{ key, value: "rocco-project 2\nx" }, { key: "${key}-2", value: "broken" }]
	recents = Recents.read(lost)
	next = recents.open({ path: village.path, opened: 5 })
	(recents.problems(), next.saved.key == "${key}-3", next.recents.problems(), next.recents.projects()) == ({ newer: 1, unread: 1 }, True, { newer: 1, unread: 1 }, [{ ..village, last: NoPrefab, opened: 5 }])
}
