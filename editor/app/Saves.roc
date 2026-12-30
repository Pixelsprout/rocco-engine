import editor.Editor
import linalg.Quat
import linalg.Vec3
import pf.Vocabulary exposing [Command]

## The nodes as the open Prefab's file holds them, and the state of the last
## save. An edit is a difference from the file, so a failed save loses nothing.
## `lost` names each node whose edit ended because the file has no such node,
## and `no_undo` each one whose undo ended for that reason.
Saves :: {
	file : List(Editor.Node),
	last : [Idle, Sent(List(Edit)), Done, Failed(Str)],
	lost : List(Str),
	no_undo : List(Str),
}.{

	## The fields of one node that the person changed, as `SavePrefab` takes
	## them. `Keep` leaves what the file holds.
	Edit : { id : U64, name : [Keep, Set(Str)], pos : [Keep, Set(Vec3.Vec3)], rot : [Keep, Set(Quat.Quat)], scale : [Keep, Set(Vec3.Vec3)] }

	View : { is_unsaved : Bool, result : [NoResult, Saved, NotSaved(Str)], lost : List(Str), no_undo : List(Str) }

	start : List(Editor.Node) -> Saves
	start = |nodes| { file: nodes, last: Idle, lost: [], no_undo: [] }

	## A new edit makes the last result old. A save that waits for its result
	## goes on.
	edited : Saves -> Saves
	edited = |saves| match saves.last {
		Sent(_) => saves
		_ => { ..saves, last: Idle }
	}

	## Read the result of the save that waits, if this step has it. One node
	## that the file lost would stop every save, so the others go again alone.
	## That second save makes the host read the file, also with no node left,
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
			Ok({ result: Failed(UnknownNode(id)), .. }) if sent.any(|edit| edit.id == id) => request(saves, { prefab, edits: sent.drop_if(|edit| edit.id == id) })
			Ok({ result: Failed(error), .. }) => { saves: { ..saves, last: Failed(reason(error, saves.file)) }, commands: [] }
		}
	}

	## Save the fields of `prefab` that differ from the file.
	send : Saves, Editor.Prefab -> { saves : Saves, commands : List(Command) }
	send = |saves, prefab| {
		edits = unsaved(saves, prefab.nodes)
		if (edits.is_empty()) { saves, commands: [] } else request({ ..saves, lost: [], no_undo: [] }, { prefab: prefab.name, edits })
	}

	## True while a save waits for its result.
	is_waiting : Saves -> Bool
	is_waiting = |saves| match saves.last {
		Sent(_) => True
		_ => False
	}

	## The file changed. Take each value from it that the person has not
	## edited since the last known file. An edit never moves to another node.
	reload : Saves, { file : List(Editor.Node), open : List(Editor.Node) } -> { saves : Saves, nodes : List(Editor.Node) }
	reload = |saves, { file, open }| {
		edits = unsaved(saves, open)
		lost = edits.keep_if(|edit| find(file, edit.id).is_err()).map(|edit| name_of(open, edit.id))
		{ saves: { ..saves, file, lost: saves.lost.concat(lost) }, nodes: with_edits(file, edits) }
	}

	## Keep the names of the nodes that Undo can no longer change, until the
	## next save.
	without_undo : Saves, List(Str) -> Saves
	without_undo = |saves, names| { ..saves, no_undo: saves.no_undo.concat(names) }

	view : Saves, List(Editor.Node) -> View
	view = |saves, nodes| {
		is_unsaved = !unsaved(saves, nodes).is_empty()
		{
			is_unsaved,
			result: match saves.last {
				Done if !is_unsaved => Saved
				Failed(text) => NotSaved(text)
				_ => NoResult
			},
			lost: saves.lost,
			# A lost edit says already that its node is gone.
			no_undo: saves.no_undo.drop_if(|name| saves.lost.contains(name)),
		}
	}
}

request : Saves, { prefab : Str, edits : List(Saves.Edit) } -> { saves : Saves, commands : List(Command) }
request = |saves, { prefab, edits }| {
	saves: { ..saves, last: Sent(edits) },
	commands: [SavePrefab({ prefab, edits: edits.map(|edit| SetFields(edit)) })],
}

unsaved : Saves, List(Editor.Node) -> List(Saves.Edit)
unsaved = |saves, nodes| nodes.fold_with_index(
	[],
	|edits, mine, index| match edit_of({ file: saves.file, mine, index }) {
		Ok(edit) => edits.append(edit)
		Err(NoEdit) => edits
	},
)

# The file has the same order as the open Prefab. A search for each node of a
# large Prefab would take too long, so it is only for a node out of place.
edit_of : { file : List(Editor.Node), mine : Editor.Node, index : U64 } -> Try(Saves.Edit, [NoEdit])
edit_of = |{ file, mine, index }| {
	id = local_id(mine.path)
	there = match file.get(index) {
		Ok(node) if node.path == mine.path => Ok(node)
		_ => find(file, id)
	}
	match there {
		Err(NotFound) => Err(NoEdit)
		Ok(old) => {
			edit = {
				id,
				name: if (mine.name == old.name) Keep else Set(mine.name),
				pos: if (mine.pos == old.pos) Keep else Set(mine.pos),
				rot: if (mine.rot == old.rot) Keep else Set(mine.rot),
				scale: if (mine.scale == old.scale) Keep else Set(mine.scale),
			}
			if (edit == { id, name: Keep, pos: Keep, rot: Keep, scale: Keep }) Err(NoEdit) else Ok(edit)
		}
	}
}

with_edits : List(Editor.Node), List(Saves.Edit) -> List(Editor.Node)
with_edits = |nodes, edits| nodes.map(
	|node| match edits.find_first(|edit| edit.id == local_id(node.path)) {
		Ok(edit) => {
			..node,
			name: value(edit.name, node.name),
			pos: value(edit.pos, node.pos),
			rot: value(edit.rot, node.rot),
			scale: value(edit.scale, node.scale),
		}
		Err(NotFound) => node
	},
)

value : [Keep, Set(a)], a -> a
value = |field, kept| match field {
	Keep => kept
	Set(new) => new
}

# The host knows a node by its local id, which one Prefab file uses once.
find : List(Editor.Node), U64 -> Try(Editor.Node, [NotFound])
find = |nodes, id| nodes.find_first(|node| local_id(node.path) == id)

local_id : Editor.Path -> U64
local_id = |path| path.last() ?? crash "Saves.local_id: a node has an empty Path"

name_of : List(Editor.Node), U64 -> Str
name_of = |nodes, id| find(nodes, id).map_ok(|node| node.name) ?? "Node ${id.to_str()}"

# The host names the whole path of the file. The bar has room for its name.
reason : Vocabulary.SaveError, List(Editor.Node) -> Str
reason = |error, nodes| {
	short = |text| text.split_first("assets/prefabs/").map_ok(|{ after, .. }| after) ?? text
	match error {
		BadPrefab(text) => short(text)
		ContainsItself({ id, prefab }) => "${name_of(nodes, id)} cannot place ${prefab}, which contains this Prefab"
		DuplicateId(id) => "The file has a node with the id of ${name_of(nodes, id)}"
		IntoItself({ id, .. }) => "${name_of(nodes, id)} cannot go into itself"
		NotGroup({ id, parent }) => "${name_of(nodes, id)} cannot go into ${name_of(nodes, parent)}, which is no Group"
		NotFinite(id) => "${name_of(nodes, id)} has a number that is not finite"
		NotLoaded => "The Prefab is not loaded"
		NotSupported(text) => text
		UnknownNode(id) => "The file has no node ${name_of(nodes, id)}"
		UnknownParent({ id, parent }) => "The file has no Group ${name_of(nodes, parent)} for ${name_of(nodes, id)}"
		WriteFailed(text) => short(text)
	}
}

house : Editor.Node
house = {
	path: [7, 9],
	name: "HouseA",
	tags: [],
	properties: [],
	kind: Group,
	pos: { x: 0.0, y: 0.0, z: 0.0 },
	rot: Quat.identity,
	scale: { x: 1.0, y: 1.0, z: 1.0 },
}

moved : Editor.Node
moved = { ..house, pos: { x: 5.0, y: 0.0, z: 0.0 } }

turned : Editor.Node
turned = { ..house, rot: Quat.from_yaw(1.0), scale: { x: 2.0, y: 2.0, z: 2.0 } }

## A save sends the edited field alone, so the host keeps what an agent wrote in the others.
expect {
	yard = |node| { name: "prefab/yard", nodes: [node] }
	saves = Saves.start([house])
	sent = [moved, turned, { ..house, name: "Inn" }, house].map(|node| saves.send(yard(node)).commands)
	expected = [
		[SavePrefab({ prefab: "prefab/yard", edits: [SetFields({ id: 9, name: Keep, pos: Set(moved.pos), rot: Keep, scale: Keep })] })],
		[SavePrefab({ prefab: "prefab/yard", edits: [SetFields({ id: 9, name: Keep, pos: Keep, rot: Set(turned.rot), scale: Set(turned.scale) })] })],
		[SavePrefab({ prefab: "prefab/yard", edits: [SetFields({ id: 9, name: Set("Inn"), pos: Keep, rot: Keep, scale: Keep })] })],
		[],
	]
	sent == expected
}

## The person's value wins for a field that both changed. The file gives the others.
expect {
	theirs = { ..turned, pos: { x: 0.0, y: 0.0, z: 3.0 } }
	merged = Saves.start([house]).reload({ file: [theirs], open: [moved] })
	{ nodes: merged.nodes, is_unsaved: merged.saves.view(merged.nodes).is_unsaved } == { nodes: [{ ..turned, pos: moved.pos }], is_unsaved: True }
}

## A rename keeps a placement that an agent wrote, and a move keeps an agent's name.
expect {
	named = { ..house, name: "Inn" }
	merge = |{ file, open }| Saves.start([house]).reload({ file: [file], open: [open] }).nodes
	[merge({ file: moved, open: named }), merge({ file: named, open: moved })] == [[{ ..moved, name: "Inn" }], [{ ..moved, name: "Inn" }]]
}

## Each error names what to correct.
expect [
	BadPrefab("examples/prefabs/assets/prefabs/yard.json: bad JSON"),
	ContainsItself({ id: 9, prefab: "prefab/street" }),
	DuplicateId(9),
	IntoItself({ id: 9, parent: 9 }),
	NotGroup({ id: 4, parent: 9 }),
	NotFinite(9),
	NotSupported("prefab/village is a World"),
	UnknownNode(9),
	UnknownParent({ id: 9, parent: 4 }),
	WriteFailed("disk full"),
].map(|error| reason(error, [house])) == [
	"yard.json: bad JSON",
	"HouseA cannot place prefab/street, which contains this Prefab",
	"The file has a node with the id of HouseA",
	"HouseA cannot go into itself",
	"Node 4 cannot go into HouseA, which is no Group",
	"HouseA has a number that is not finite",
	"prefab/village is a World",
	"The file has no node HouseA",
	"The file has no Group Node 4 for HouseA",
	"disk full",
]

## Only an edited node is a loss. A node that comes back under its id under another parent keeps its edit.
expect {
	other = { ..house, path: [4], name: "HouseB" }
	saves = Saves.start([house, other])
	gone = saves.reload({ file: [], open: [moved, other] })
	child = { ..house, path: [4, 9] }
	placed = saves.reload({ file: [other, child], open: [moved, other] })
	{ lost: gone.saves.view([]).lost, nodes: placed.nodes, kept: placed.saves.view(placed.nodes).lost } == { lost: ["HouseA"], nodes: [other, { ..child, pos: moved.pos }], kept: [] }
}
