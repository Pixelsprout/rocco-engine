import editor.Editor
import linalg.Quat
import pf.Vocabulary exposing [Command]

## The Groups as the open Prefab's file holds them, and the state of the last
## save. An edit is a difference from the file, so a failed save loses nothing.
Saves :: {
	file : List(Editor.Group),
	last : [Idle, Sent(List(Editor.Group)), Done, Failed(Str)],
}.{
	View : { is_unsaved : Bool, result : [NoResult, Saved, NotSaved(Str)] }

	start : List(Editor.Group) -> Saves
	start = |groups| { file: groups, last: Idle }

	## A new edit makes the last result old. A save that waits for its result
	## goes on.
	edited : Saves -> Saves
	edited = |saves| match saves.last {
		Sent(_) => saves
		_ => { ..saves, last: Idle }
	}

	## Read the result of the save that waits, if this step has it.
	receive : Saves, { prefab : Str, results : List({ prefab : Str, result : [Saved, Failed(Vocabulary.SaveError)] }) } -> Saves
	receive = |saves, { prefab, results }| {
		sent = match saves.last {
			Sent(groups) => groups
			_ => return saves
		}
		match results.find_first(|each| each.prefab == prefab) {
			Err(NotFound) => saves
			Ok({ result: Saved, .. }) => { file: saves.file.map(|group| find(sent, group.path) ?? group), last: Done }
			Ok({ result: Failed(error), .. }) => { ..saves, last: Failed(reason(error, sent)) }
		}
	}

	## Save the Groups of `prefab` that differ from the file.
	send : Saves, Editor.Prefab -> { saves : Saves, commands : List(Command) }
	send = |saves, prefab| {
		groups = unsaved(saves, prefab.groups)
		if groups.is_empty() {
			return { saves, commands: [] }
		}
		command = SavePrefab({
			prefab: prefab.name,
			groups: groups.map(
				|group| {
					id: local_id(group.path),
					pos: group.pos,
					rot: group.rot,
					scale: group.scale,
				},
			),
		})
		{ saves: { ..saves, last: Sent(groups) }, commands: [command] }
	}

	## The file changed. Take each value from it that the person has not
	## edited since the last known file.
	reload : Saves, { file : List(Editor.Group), open : List(Editor.Group) } -> { saves : Saves, groups : List(Editor.Group) }
	reload = |saves, { file, open }| {
		groups = file.map(
			|new| match (find(open, new.path), find(saves.file, new.path)) {
				(Ok(mine), Ok(old)) => {
					..new,
					pos: if (mine.pos == old.pos) new.pos else mine.pos,
					rot: if (mine.rot == old.rot) new.rot else mine.rot,
					scale: if (mine.scale == old.scale) new.scale else mine.scale,
				}
				_ => new
			},
		)
		{ saves: { ..saves, file }, groups }
	}

	view : Saves, List(Editor.Group) -> View
	view = |saves, groups| {
		is_unsaved = !unsaved(saves, groups).is_empty()
		{
			is_unsaved,
			result: match saves.last {
				Done if !is_unsaved => Saved
				Failed(text) => NotSaved(text)
				_ => NoResult
			},
		}
	}
}

unsaved : Saves, List(Editor.Group) -> List(Editor.Group)
unsaved = |saves, groups| groups.keep_if(
	|group| match find(saves.file, group.path) {
		Ok(old) => group.pos != old.pos or group.rot != old.rot or group.scale != old.scale
		Err(NotFound) => False
	},
)

find : List(Editor.Group), Editor.Path -> Try(Editor.Group, [NotFound])
find = |groups, path| groups.find_first(|group| group.path == path)

local_id : Editor.Path -> U64
local_id = |path| path.last() ?? 0

# The host names the whole path of the file. The bar has room for its name.
reason : Vocabulary.SaveError, List(Editor.Group) -> Str
reason = |error, sent| {
	name = |id| sent.find_first(|group| local_id(group.path) == id).map_ok(|group| group.name) ?? "Group ${id.to_str()}"
	short = |text| text.split_first("assets/prefabs/").map_ok(|{ after, .. }| after) ?? text
	match error {
		BadPrefab(text) => short(text)
		NotFinite(id) => "${name(id)} has a number that is not finite"
		NotLoaded => "The Prefab is not loaded"
		NotSupported(text) => text
		UnknownGroup(id) => "The file has no Group ${name(id)}"
		WriteFailed(text) => short(text)
	}
}

## One edited value stays while the file brings the others.
expect {
	old = {
		path: [1],
		name: "House",
		pos: { x: 0.0, y: 0.0, z: 0.0 },
		rot: Quat.identity,
		scale: { x: 1.0, y: 1.0, z: 1.0 },
	}
	mine = { ..old, pos: { x: 5.0, y: 0.0, z: 0.0 } }
	theirs = { ..old, scale: { x: 2.0, y: 2.0, z: 2.0 } }
	Saves.start([old]).reload({ file: [theirs], open: [mine] }).groups == [{ ..theirs, pos: mine.pos }]
}

## Each error names what to correct.
expect {
	house = {
		path: [7, 9],
		name: "HouseA",
		pos: { x: 0.0, y: 0.0, z: 0.0 },
		rot: Quat.identity,
		scale: { x: 1.0, y: 1.0, z: 1.0 },
	}
	[
		BadPrefab("examples/prefabs/assets/prefabs/yard.json: bad JSON"),
		NotFinite(9),
		NotSupported("prefab/village is a World"),
		UnknownGroup(9),
		WriteFailed("disk full"),
	].map(|error| reason(error, [house])) == [
		"yard.json: bad JSON",
		"HouseA has a number that is not finite",
		"prefab/village is a World",
		"The file has no Group HouseA",
		"disk full",
	]
}
