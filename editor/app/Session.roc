import Host
import ProjectPath
import Recents
import Start
import pf.Config
import pf.Input
import pf.Vocabulary exposing [Command]

## The open project as the list of recent projects keeps it. The Editor
## remembers a folder by its real path, which the host gives, so two paths of one
## folder are one project.
Session :: {
	recents : Recents,
	opened : I64,
	prefabs : List(Str),
	project : [NotKept, Asked(ProjectPath), Kept(ProjectPath)],
	failures : List(Str),
}.{

	## `folder` is the project folder of the start arguments, and `prefabs` are
	## the ones in it.
	start : Vocabulary.Config, { folder : Str, prefabs : List(Str) } -> { session : Session, commands : List(Command) }
	start = |config, { folder, prefabs }| {
		from = Start.started_in(config)
		{ project, commands, failures } = match ProjectPath.whole(folder, { from, system: config.system }) {
			Ok(path) => { project: Asked(path), commands: [CheckFolder(path.to_str())], failures: [] }
			# A run that keeps nothing has no start folder, so there is nothing to say.
			Err(NotFull) if from == NoFolder => { project: NotKept, commands: [], failures: [] }
			Err(Empty) => { project: NotKept, commands: [], failures: [] }
			Err(NoHome) | Err(NotFull) => { project: NotKept, commands: [], failures: [not_kept("Start the Editor with the whole path of the project.")] }
		}
		{ session: { recents: Recents.read(config.saved), opened: config.started.unix_seconds, prefabs, project, failures }, commands }
	}

	## Remembers the project once the host says that it is one, and its Prefab
	## when `root` changes. With no Prefab open, the last one stays while the
	## project still has it.
	update : Session, { input : Vocabulary.Input, root : Recents.Last } -> { session : Session, commands : List(Command) }
	update = |session, { input, root }| {
		failures = Host.value_failures(input).map(not_kept).concat(Host.restart_failures(input).map(|reason| "The launcher did not open. ${reason}"))
		heard = if (failures.is_empty()) session else { ..session, failures }
		opened = match session.project {
			Asked(path) => match input.folders.find_first(|folder| folder.path == path.to_str()) {
				Ok({ result: Found({ real, holds: Assets }), .. }) => open(heard, { path, real: ProjectPath.trusted(real) })
				Ok({ result: Failed(error), .. }) => { session: { ..heard, project: NotKept, failures: [not_kept(Host.folder_failure(error))] }, commands: [] }
				Ok(_) => { session: { ..heard, project: NotKept }, commands: [] }
				Err(_) => { session: heard, commands: [] }
			}
			_ => { session: heard, commands: [] }
		}
		followed = follow(opened.session, root)
		{ session: followed.session, commands: opened.commands.concat(followed.commands) }
	}

	## Drops the failures, before a new try.
	calm : Session -> Session
	calm = |session| { ..session, failures: [] }

	problems : Session -> List(Str)
	problems = |session| session.failures
}

not_kept : Str -> Str
not_kept = |reason| "Not remembered. ${reason}"

open : Session, { path : ProjectPath, real : ProjectPath } -> { session : Session, commands : List(Command) }
open = |session, { path, real }| {
	merged = session.recents.at_real({ path, real })
	{ recents, saved } = merged.recents.open({ path: real, opened: session.opened })
	{ session: { ..session, recents, project: Kept(real) }, commands: [SaveValue(saved)].concat(merged.gone.map(|key| RemoveValue(key))) }
}

follow : Session, Recents.Last -> { session : Session, commands : List(Command) }
follow = |session, root| match session.project {
	Kept(path) => {
		old = session.recents.last_of(path)
		last = match (root, old) {
			(Prefab(_), _) => root
			(NoPrefab, Prefab(name)) if session.prefabs.contains(name) => old
			_ => NoPrefab
		}
		match session.recents.keep_last({ path, last }) {
			Ok({ recents, saved }) if last != old => { session: { ..session, recents }, commands: [SaveValue(saved)] }
			_ => { session, commands: [] }
		}
	}
	_ => { session, commands: [] }
}

village = "/home/pip/village"

begin : { folder : Str, last : Recents.Last } -> { session : Session, commands : List(Command) }
begin = |{ folder, last }| Session.start(
	{ ..Config.empty, system: MacOS, saved: [Recents.new_value({ path: ProjectPath.trusted(village), last, opened: 5 })], started: { unix_seconds: 900, utc_offset_minutes: 0 } },
	{ folder, prefabs: ["prefab/inn", "prefab/yard"] },
)

is_project : Vocabulary.Input
is_project = { ..Input.empty, folders: [{ path: village, result: Found({ real: village, holds: Assets }) }] }

# The value of the village after it opened, and the one of its last Prefab.
open_value : Recents.Last -> Command
open_value = |last| SaveValue(Recents.new_value({ path: ProjectPath.trusted(village), last, opened: 900 }))

last_value : Str -> Command
last_value = |name| SaveValue({ key: Recents.new_value({ path: ProjectPath.trusted(village), last: NoPrefab, opened: 0 }).key.replace_first("project-", "prefab-"), value: name })

## The Editor remembers the project once, with the time of the start, and its Prefab each time that another one opens.
expect {
	begun = begin({ folder: "${village}/", last: NoPrefab })
	kept = begun.session.update({ input: is_project, root: Prefab("prefab/yard") })
	still = kept.session.update({ input: Input.empty, root: Prefab("prefab/yard") })
	other = still.session.update({ input: Input.empty, root: Prefab("prefab/inn") })
	[begun.commands, kept.commands, still.commands, other.commands] == [[CheckFolder(village)], [open_value(NoPrefab), last_value("prefab/yard")], [], [last_value("prefab/inn")]]
}

## With no Prefab open, the last one stays while the project has it.
expect {
	keeps = |last| begin({ folder: village, last }).session.update({ input: is_project, root: NoPrefab }).commands
	[Prefab("prefab/yard"), Prefab("prefab/gone"), NoPrefab].map(keeps) == [[open_value(Prefab("prefab/yard"))], [open_value(Prefab("prefab/gone")), last_value("")], [open_value(NoPrefab)]]
}

## A project is remembered under its real path, also from a relative one or a link. The value of the other path goes.
expect {
	at = |path| { ..Input.empty, folders: [{ path, result: Found({ real: village, holds: Assets }) }] }
	config = { ..Config.empty, system: MacOS, folder: "/home/pip/games", started: { unix_seconds: 900, utc_offset_minutes: 0 } }
	relative = Session.start(config, { folder: "../x/../village", prefabs: [] })
	old = [{ path: ProjectPath.trusted(village), last: Prefab("prefab/inn"), opened: 5 }, { path: "/home/pip/link", last: Prefab("prefab/yard"), opened: 3 }].map(Recents.new_value)
	link = Session.start({ ..config, saved: old }, { folder: "/home/pip/link", prefabs: ["prefab/inn"] })
	gone = Recents.read(old).keys("/home/pip/link").map(|key| RemoveValue(key))
	actual =
		\\Relative: ${Str.inspect((relative.commands, relative.session.update({ input: at("/home/pip/games/../x/../village"), root: NoPrefab }).commands == [open_value(NoPrefab)]))}
		\\Link: ${Str.inspect(link.session.update({ input: at("/home/pip/link"), root: NoPrefab }).commands == [open_value(Prefab("prefab/inn"))].concat(gone))}
	actual ==
		\\Relative: ([CheckFolder("/home/pip/games/../x/../village")], True)
		\\Link: True
}

## The Editor says why it does not remember a project. A folder that is no project, and a run with no start folder, need no words.
expect {
	config = { ..Config.empty, system: Windows, folder: "C:\\work" }
	starts = [("D:village", config), ("~/village", config), ("village", { ..config, folder: "" })].map(|(folder, from)| Session.start(from, { folder, prefabs: [] }))
	answered = |result| begin({ folder: village, last: NoPrefab }).session.update({ input: { ..Input.empty, folders: [{ path: village, result }] }, root: NoPrefab })
	missing = answered(Missing)
	locked = answered(Failed(Unreadable("Access denied.")))
	later = missing.session.update({ input: is_project, root: Prefab("prefab/inn") })
	hint = "Not remembered. Start the Editor with the whole path of the project."
	(starts.map(|{ session, commands }| (session.problems(), commands)), missing.commands, missing.session.problems(), locked.commands, locked.session.problems(), later.commands) == ([([hint], []), ([hint], []), ([], [])], [], [], [], ["Not remembered. Access denied."], [])
}

## A failed write and a failed restart say why until the next try.
expect {
	{ session, .. } = begin({ folder: village, last: NoPrefab })
	failed = session.update({ input: { ..Input.empty, values: [{ key: "k", result: Failed(WriteFailed("Disk full.")) }], restarts: [NotSupported] }, root: NoPrefab }).session
	later = failed.update({ input: Input.empty, root: NoPrefab }).session
	(later.problems(), later.calm().problems()) == (["Not remembered. Disk full.", "The launcher did not open. This system cannot start the Editor again."], [])
}
