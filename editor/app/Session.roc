import Host
import ProjectPath
import Recents
import pf.Config
import pf.Input
import pf.Vocabulary exposing [Command]

## The open project as the list of recent projects keeps it. The Editor
## remembers a folder by its whole path, because a relative one names another
## folder from another place.
Session :: {
	recents : Recents,
	opened : I64,
	prefabs : List(Str),
	project : [NotKept, Asked(Str), Kept({ path : Str, last : Last })],
	failures : List(Str),
}.{

	Last : [NoPrefab, Prefab(Str)]

	## `folder` is the project folder of the start arguments, and `prefabs` are
	## the ones in it.
	start : Vocabulary.Config, { folder : Str, prefabs : List(Str) } -> { session : Session, commands : List(Command) }
	start = |config, { folder, prefabs }| {
		{ project, commands } = match ProjectPath.whole(folder, { from: config.folder, system: config.system }) {
			Ok(path) => { project: Asked(path), commands: [CheckFolder(path)] }
			Err(_) => { project: NotKept, commands: [] }
		}
		{ session: { recents: Recents.read(config.saved), opened: config.started.unix_seconds, prefabs, project, failures: [] }, commands }
	}

	## Remembers the project once the host says that it is one, and again when
	## `root` changes. With no Prefab open, the last one stays while the project
	## still has it.
	update : Session, { input : Vocabulary.Input, root : Last } -> { session : Session, commands : List(Command) }
	update = |session, { input, root }| {
		failures = Host.value_failures(input).map(|reason| "Not remembered. ${reason}").concat(Host.restart_failures(input).map(|reason| "The launcher did not open. ${reason}"))
		heard = if (failures.is_empty()) session else { ..session, failures }
		last = |path| match root {
			Prefab(_) => root
			NoPrefab => match session.recents.projects().find_first(|project| project.path == path) {
				Ok({ last: Prefab(name), .. }) if session.prefabs.contains(name) => Prefab(name)
				_ => NoPrefab
			}
		}
		match session.project {
			Asked(path) => match input.folders.find_first(|folder| folder.path == path) {
				Ok({ result: HasAssets, .. }) => keep(heard, { path, last: last(path) })
				Ok(_) => { session: { ..heard, project: NotKept }, commands: [] }
				Err(_) => { session: heard, commands: [] }
			}
			Kept(kept) if last(kept.path) != kept.last => keep(heard, { ..kept, last: last(kept.path) })
			_ => { session: heard, commands: [] }
		}
	}

	## Drops the failures, before a new try.
	calm : Session -> Session
	calm = |session| { ..session, failures: [] }

	problems : Session -> List(Str)
	problems = |session| session.failures
}

keep : Session, { path : Str, last : Session.Last } -> { session : Session, commands : List(Command) }
keep = |session, { path, last }| {
	{ recents, saved } = session.recents.open({ path, last, opened: session.opened })
	{ session: { ..session, recents, project: Kept({ path, last }) }, commands: [SaveValue(saved)] }
}

village = "/home/pip/village"

begin : { folder : Str, last : Session.Last } -> { session : Session, commands : List(Command) }
begin = |{ folder, last }| Session.start(
	{ ..Config.empty, system: MacOS, saved: [Recents.none.open({ path: village, last, opened: 5 }).saved], started: { unix_seconds: 900, utc_offset_minutes: 0 } },
	{ folder, prefabs: ["prefab/inn", "prefab/yard"] },
)

is_project : Vocabulary.Input
is_project = { ..Input.empty, folders: [{ path: village, result: HasAssets }] }

value : Session.Last -> List(Command)
value = |last| [SaveValue(Recents.none.open({ path: village, last, opened: 900 }).saved)]

## The Editor remembers the project and its Prefab once, with the time of the start, and again after another Prefab.
expect {
	begun = begin({ folder: "${village}/", last: NoPrefab })
	kept = begun.session.update({ input: is_project, root: Prefab("prefab/yard") })
	still = kept.session.update({ input: Input.empty, root: Prefab("prefab/yard") })
	other = still.session.update({ input: Input.empty, root: Prefab("prefab/inn") })
	[begun.commands, kept.commands, still.commands, other.commands] == [[CheckFolder(village)], value(Prefab("prefab/yard")), [], value(Prefab("prefab/inn"))]
}

## A folder alone keeps the last Prefab while the project has it.
expect [Prefab("prefab/yard"), Prefab("prefab/gone"), NoPrefab].map(
	|last| begin({ folder: village, last }).session.update({ input: is_project, root: NoPrefab }).commands,
) == [value(Prefab("prefab/yard")), value(NoPrefab), value(NoPrefab)]

## A relative path is remembered as the whole one, from the folder of the start.
expect {
	start = Session.start({ ..Config.empty, system: MacOS, folder: "/home/pip/games", started: { unix_seconds: 900, utc_offset_minutes: 0 } }, { folder: "../village", prefabs: ["prefab/yard"] })
	kept = start.session.update({ input: is_project, root: Prefab("prefab/yard") })
	(start.commands, kept.commands) == ([CheckFolder(village)], value(Prefab("prefab/yard")))
}

## A relative path from a folder that no one knows and a folder that is no project are not remembered.
expect {
	relative = begin({ folder: "examples/village", last: NoPrefab })
	missing = begin({ folder: village, last: NoPrefab }).session.update({ input: { ..Input.empty, folders: [{ path: village, result: Missing }] }, root: NoPrefab })
	later = missing.session.update({ input: is_project, root: Prefab("prefab/inn") })
	(relative.commands, missing.commands, later.commands) == ([], [], [])
}

## A failed write and a failed restart say why until the next try.
expect {
	{ session, .. } = begin({ folder: village, last: NoPrefab })
	failed = session.update({ input: { ..Input.empty, values: [{ key: "k", result: Failed(WriteFailed("Disk full.")) }], restarts: [NotSupported] }, root: NoPrefab }).session
	later = failed.update({ input: Input.empty, root: NoPrefab }).session
	(later.problems(), later.calm().problems()) == (["Not remembered. Disk full.", "The launcher did not open. This system cannot start the Editor again."], [])
}
