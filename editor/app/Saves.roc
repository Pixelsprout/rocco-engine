import editor.Editor
import linalg.Quat
import linalg.Vec3
import pf.Vocabulary exposing [Command]

## The Groups as the open Prefab's file holds them, and the state of the last
## save. An edit is a difference from the file, so a failed save loses nothing.
## `lost` names each Group whose edit ended because the file has no such Group,
## and `no_undo` each one whose undo ended for that reason.
Saves :: {
	file : List(Editor.Group),
	last : [Idle, Sent(List(Edit)), Done, Failed(Str)],
	lost : List(Str),
	no_undo : List(Str),
}.{

	## The fields of one Group that the person changed, as `SavePrefab` takes
	## them. `Keep` leaves what the file holds.
	Edit : { id : U64, name : [Keep, Set(Str)], pos : [Keep, Set(Vec3.Vec3)], rot : [Keep, Set(Quat.Quat)], scale : [Keep, Set(Vec3.Vec3)] }

	View : { is_unsaved : Bool, result : [NoResult, Saved, NotSaved(Str)], lost : List(Str), no_undo : List(Str) }

	start : List(Editor.Group) -> Saves
	start = |groups| { file: groups, last: Idle, lost: [], no_undo: [] }

	## A new edit makes the last result old. A save that waits for its result
	## goes on.
	edited : Saves -> Saves
	edited = |saves| match saves.last {
		Sent(_) => saves
		_ => { ..saves, last: Idle }
	}

	## Read the result of the save that waits, if this step has it. One Group
	## that the file lost would stop every save, so the others go again alone.
	## That second save makes the host read the file, also with no Group left,
	## and `reload` then names the lost one.
	receive : Saves, { prefab : Str, results : List({ prefab : Str, result : [Saved, Failed(Vocabulary.SaveError)] }) } -> { saves : Saves, commands : List(Command) }
	receive = |saves, { prefab, results }| {
		sent = match saves.last {
			Sent(edits) => edits
			_ => return { saves, commands: [] }
		}
		match results.keep_if(|each| each.prefab == prefab).last() {
			Err(_) => { saves, commands: [] }
			Ok({ result: Saved, .. }) => {
				last = if (sent.is_empty()) Idle else Done
				{ saves: { ..saves, file: with_edits(saves.file, sent), last }, commands: [] }
			}
			Ok({ result: Failed(UnknownGroup(id)), .. }) if sent.any(|edit| edit.id == id) => request(saves, { prefab, edits: sent.drop_if(|edit| edit.id == id) })
			Ok({ result: Failed(error), .. }) => { saves: { ..saves, last: Failed(reason(error, saves.file)) }, commands: [] }
		}
	}

	## Save the fields of `prefab` that differ from the file.
	send : Saves, Editor.Prefab -> { saves : Saves, commands : List(Command) }
	send = |saves, prefab| {
		edits = unsaved(saves, prefab.groups)
		if (edits.is_empty()) { saves, commands: [] } else request({ ..saves, lost: [], no_undo: [] }, { prefab: prefab.name, edits })
	}

	## True while a save waits for its result.
	is_waiting : Saves -> Bool
	is_waiting = |saves| match saves.last {
		Sent(_) => True
		_ => False
	}

	## The file changed. Take each value from it that the person has not
	## edited since the last known file. An edit never moves to another Group.
	reload : Saves, { file : List(Editor.Group), open : List(Editor.Group) } -> { saves : Saves, groups : List(Editor.Group) }
	reload = |saves, { file, open }| {
		edits = unsaved(saves, open)
		lost = edits.keep_if(|edit| find(file, edit.id).is_err()).map(|edit| name_of(open, edit.id))
		{ saves: { ..saves, file, lost: saves.lost.concat(lost) }, groups: with_edits(file, edits) }
	}

	## Keep the names of the Groups that Undo can no longer change, until the
	## next save.
	without_undo : Saves, List(Str) -> Saves
	without_undo = |saves, names| { ..saves, no_undo: saves.no_undo.concat(names) }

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
			lost: saves.lost,
			# A lost edit says already that its Group is gone.
			no_undo: saves.no_undo.drop_if(|name| saves.lost.contains(name)),
		}
	}
}

request : Saves, { prefab : Str, edits : List(Saves.Edit) } -> { saves : Saves, commands : List(Command) }
request = |saves, { prefab, edits }| {
	saves: { ..saves, last: Sent(edits) },
	commands: [SavePrefab({ prefab, groups: edits })],
}

unsaved : Saves, List(Editor.Group) -> List(Saves.Edit)
unsaved = |saves, groups| groups.keep_oks(
	|mine| {
		id = local_id(mine.path)
		old = find(saves.file, id)?
		edit = {
			id,
			name: if (mine.name == old.name) Keep else Set(mine.name),
			pos: if (mine.pos == old.pos) Keep else Set(mine.pos),
			rot: if (mine.rot == old.rot) Keep else Set(mine.rot),
			scale: if (mine.scale == old.scale) Keep else Set(mine.scale),
		}
		if (edit == { id, name: Keep, pos: Keep, rot: Keep, scale: Keep }) Err(NotFound) else Ok(edit)
	},
)

with_edits : List(Editor.Group), List(Saves.Edit) -> List(Editor.Group)
with_edits = |groups, edits| groups.map(
	|group| match edits.find_first(|edit| edit.id == local_id(group.path)) {
		Ok(edit) => {
			..group,
			name: value(edit.name, group.name),
			pos: value(edit.pos, group.pos),
			rot: value(edit.rot, group.rot),
			scale: value(edit.scale, group.scale),
		}
		Err(NotFound) => group
	},
)

value : [Keep, Set(a)], a -> a
value = |field, kept| match field {
	Keep => kept
	Set(new) => new
}

# The host knows a Group by its local id, which one Prefab file uses once.
find : List(Editor.Group), U64 -> Try(Editor.Group, [NotFound])
find = |groups, id| groups.find_first(|group| local_id(group.path) == id)

local_id : Editor.Path -> U64
local_id = |path| path.last() ?? crash "Saves.local_id: a Group has an empty Path"

name_of : List(Editor.Group), U64 -> Str
name_of = |groups, id| find(groups, id).map_ok(|group| group.name) ?? "Group ${id.to_str()}"

# The host names the whole path of the file. The bar has room for its name.
reason : Vocabulary.SaveError, List(Editor.Group) -> Str
reason = |error, groups| {
	short = |text| text.split_first("assets/prefabs/").map_ok(|{ after, .. }| after) ?? text
	match error {
		BadPrefab(text) => short(text)
		NotFinite(id) => "${name_of(groups, id)} has a number that is not finite"
		NotLoaded => "The Prefab is not loaded"
		NotSupported(text) => text
		UnknownGroup(id) => "The file has no Group ${name_of(groups, id)}"
		WriteFailed(text) => short(text)
	}
}

house : Editor.Group
house = {
	path: [7, 9],
	name: "HouseA",
	pos: { x: 0.0, y: 0.0, z: 0.0 },
	rot: Quat.identity,
	scale: { x: 1.0, y: 1.0, z: 1.0 },
}

moved : Editor.Group
moved = { ..house, pos: { x: 5.0, y: 0.0, z: 0.0 } }

turned : Editor.Group
turned = { ..house, rot: Quat.from_yaw(1.0), scale: { x: 2.0, y: 2.0, z: 2.0 } }

## A save sends the edited field alone, so the host keeps what an agent wrote in the others.
expect {
	yard = |group| { name: "prefab/yard", groups: [group] }
	saves = Saves.start([house])
	sent = [moved, turned, { ..house, name: "Inn" }, house].map(|group| saves.send(yard(group)).commands)
	expected = [
		[SavePrefab({ prefab: "prefab/yard", groups: [{ id: 9, name: Keep, pos: Set(moved.pos), rot: Keep, scale: Keep }] })],
		[SavePrefab({ prefab: "prefab/yard", groups: [{ id: 9, name: Keep, pos: Keep, rot: Set(turned.rot), scale: Set(turned.scale) }] })],
		[SavePrefab({ prefab: "prefab/yard", groups: [{ id: 9, name: Set("Inn"), pos: Keep, rot: Keep, scale: Keep }] })],
		[],
	]
	sent == expected
}

## The person's value wins for a field that both changed. The file gives the others.
expect {
	theirs = { ..turned, pos: { x: 0.0, y: 0.0, z: 3.0 } }
	merged = Saves.start([house]).reload({ file: [theirs], open: [moved] })
	{ groups: merged.groups, is_unsaved: merged.saves.view(merged.groups).is_unsaved } == { groups: [{ ..turned, pos: moved.pos }], is_unsaved: True }
}

## A rename keeps a placement that an agent wrote, and a move keeps an agent's name.
expect {
	named = { ..house, name: "Inn" }
	merge = |{ file, open }| Saves.start([house]).reload({ file: [file], open: [open] }).groups
	[merge({ file: moved, open: named }), merge({ file: named, open: moved })] == [[{ ..moved, name: "Inn" }], [{ ..moved, name: "Inn" }]]
}

## Each error names what to correct.
expect [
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

## Only an edited Group is a loss. A Group that comes back under its id under another parent keeps its edit.
expect {
	other = { ..house, path: [4], name: "HouseB" }
	saves = Saves.start([house, other])
	gone = saves.reload({ file: [], open: [moved, other] })
	child = { ..house, path: [4, 9] }
	placed = saves.reload({ file: [other, child], open: [moved, other] })
	{ lost: gone.saves.view([]).lost, groups: placed.groups, kept: placed.saves.view(placed.groups).lost } == { lost: ["HouseA"], groups: [other, { ..child, pos: moved.pos }], kept: [] }
}
