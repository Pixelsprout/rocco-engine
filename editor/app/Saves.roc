import Unsaved
import editor.Editor
import linalg.Quat
import linalg.Vec3
import pf.Vocabulary exposing [Command]

## The nodes as the open Prefab's file holds them, and the state of the last
## save. An edit is a difference from the file, so a failed save loses nothing.
##
## - `lost`: each node whose edit ended because the file has no such node.
## - `no_undo`: each one whose undo ended for that reason.
## - `at_top`: each new node that went to the top level, because the file has no
##   parent for it.
Saves :: {
	file : List(Editor.Node),
	last : [Idle, Sent(List(Unsaved.Change)), Done, Failed(Str)],
	lost : List(Str),
	no_undo : List(Str),
	at_top : List(Str),
}.{
	View : { is_unsaved : Bool, result : [NoResult, Saved, NotSaved(Str)], lost : List(Str), no_undo : List(Str), at_top : List(Str) }

	start : List(Editor.Node) -> Saves
	start = |nodes| { file: nodes, last: Idle, lost: [], no_undo: [], at_top: [] }

	## A new edit makes the last result old. A save that waits for its result
	## goes on.
	edited : Saves -> Saves
	edited = |saves| match saves.last {
		Sent(_) => saves
		_ => { ..saves, last: Idle }
	}

	## Read the result of the save that waits, if this step has it. `prefab` is
	## the open one.
	##
	## One edited node that the file lost would stop every save, so the others go
	## again alone. That second save makes the host read the file, also with no
	## node left, and `reload` then names the lost one.
	##
	## `homeless` has each new node whose parent the file lost. Move them to the
	## top level and call `send` again.
	receive : Saves, { prefab : Editor.Prefab, results : List({ prefab : Str, result : [Saved, Failed(Vocabulary.SaveError)] }) } -> { saves : Saves, commands : List(Command), homeless : List(Editor.Path) }
	receive = |saves, { prefab: { name, nodes }, results }| {
		still = { saves, commands: [], homeless: [] }
		sent = match saves.last {
			Sent(changes) => changes
			_ => return still
		}
		failed = |error| { ..still, saves: { ..saves, last: Failed(reason(error, nodes.concat(saves.file))) } }
		match results.keep_if(|each| each.prefab == name).last() {
			Err(_) => still
			Ok({ result: Saved, .. }) => {
				last = if (sent.is_empty()) Idle else Done
				{ ..still, saves: { ..saves, file: Unsaved.onto(saves.file, sent), last } }
			}
			Ok({ result: Failed(UnknownNode(id)), .. }) if sent.any(|change| is_edit_of(change, id)) => {
				{ saves: next, commands } = request(saves, { prefab: name, changes: sent.drop_if(|change| is_edit_of(change, id)) })
				{ saves: next, commands, homeless: [] }
			}
			Ok({ result: Failed(UnknownParent({ parent, .. }) as error), .. }) => match Unsaved.homeless(changes_in(saves, nodes), |id| id == parent) {
				[] => failed(error)
				# It waits for no result now, and `send` can have nothing left to ask for.
				paths => { ..still, saves: { ..saves, last: Idle }, homeless: paths }
			}
			Ok({ result: Failed(error), .. }) => failed(error)
		}
	}

	## Save what `prefab` has and the file does not have.
	send : Saves, Editor.Prefab -> { saves : Saves, commands : List(Command) }
	send = |saves, prefab| {
		changes = changes_in(saves, prefab.nodes)
		if (changes.is_empty()) { saves, commands: [] } else request({ ..saves, lost: [], no_undo: [], at_top: [] }, { prefab: prefab.name, changes })
	}

	## True while a save waits for its result.
	is_waiting : Saves -> Bool
	is_waiting = |saves| match saves.last {
		Sent(_) => True
		_ => False
	}

	## The new nodes whose parent is not in the new `file`. Move them to the top
	## level before `reload`.
	homeless : Saves, { file : List(Editor.Node), open : List(Editor.Node) } -> List(Editor.Path)
	homeless = |saves, { file, open }| Unsaved.homeless(changes_in(saves, open), |id| Unsaved.find(file, id).is_err())

	## The file changed. Take each value from it that the person has not
	## edited since the last known file. An edit never moves to another node.
	reload : Saves, { file : List(Editor.Node), open : List(Editor.Node) } -> { saves : Saves, nodes : List(Editor.Node) }
	reload = |saves, { file, open }| {
		# The new file can come before the result of the save that wrote it.
		known = match saves.last {
			Sent(changes) if Unsaved.is_in(changes, file) => { ..saves, file: Unsaved.onto(saves.file, changes) }
			_ => saves
		}
		changes = changes_in(known, open)
		lost = changes.keep_oks(
			|change| match change {
				Fields({ id, .. }) if Unsaved.find(file, id).is_err() => Ok(name_of(open, id))
				_ => Err(InFile)
			},
		)
		{ saves: { ..saves, file, lost: saves.lost.concat(lost) }, nodes: Unsaved.onto(file, changes) }
	}

	## Keep the names of the nodes that Undo can no longer change, until the
	## next save.
	without_undo : Saves, List(Str) -> Saves
	without_undo = |saves, names| { ..saves, no_undo: saves.no_undo.concat(names) }

	## Keep the names of the new nodes that moved to the top level, until the next
	## save.
	moved_to_top : Saves, List(Str) -> Saves
	moved_to_top = |saves, names| { ..saves, at_top: saves.at_top.concat(names) }

	view : Saves, List(Editor.Node) -> View
	view = |saves, nodes| {
		is_unsaved = !changes_in(saves, nodes).is_empty()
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
			at_top: saves.at_top,
		}
	}
}

request : Saves, { prefab : Str, changes : List(Unsaved.Change) } -> { saves : Saves, commands : List(Command) }
request = |saves, { prefab, changes }| {
	saves: { ..saves, last: Sent(changes) },
	commands: [SavePrefab({ prefab, edits: Unsaved.to_edits(changes) })],
}

changes_in : Saves, List(Editor.Node) -> List(Unsaved.Change)
changes_in = |saves, open| Unsaved.of({ file: saves.file, open })

is_edit_of : Unsaved.Change, U64 -> Bool
is_edit_of = |change, id| match change {
	Fields(edit) => edit.id == id
	_ => False
}

name_of : List(Editor.Node), U64 -> Str
name_of = |nodes, id| Unsaved.find(nodes, id).map_ok(|node| node.name) ?? "Node ${id.to_str()}"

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

# A Group with a crate in it, between two top-level nodes.
yard : List(Editor.Node)
yard = [
	{ ..house, path: [1], name: "Well" },
	{ ..house, path: [2], name: "Shed" },
	{ ..house, path: [2, 3], name: "Crate", kind: Marker },
	{ ..house, path: [4], name: "Gate" },
]

# A new Group after the Shed with one node in it, and a node in the Shed.
grown : List(Editor.Node)
grown = List.join([
	yard.take_first(2),
	[{ ..house, path: [2, 8], name: "Barrel", kind: Marker }],
	yard.sublist({ start: 2, len: 1 }),
	[{ ..house, path: [5], name: "Shed 2" }, { ..house, path: [5, 6], name: "Crate", kind: Marker }],
	yard.take_last(1),
])

without : List(Editor.Node), Editor.Path -> List(Editor.Node)
without = |nodes, path| nodes.drop_if(|node| node.path.starts_with(path))

in_yard : List(Editor.Node) -> Editor.Prefab
in_yard = |nodes| { name: "prefab/yard", nodes }

answer : Saves, { nodes : List(Editor.Node), result : [Saved, Failed(Vocabulary.SaveError)] } -> { saves : Saves, commands : List(Command), homeless : List(Editor.Path) }
answer = |saves, { nodes, result }| saves.receive({ prefab: in_yard(nodes), results: [{ prefab: "prefab/yard", result }] })

new_node : { id : U64, name : Str, kind : Editor.Kind } -> Vocabulary.NewNode
new_node = |{ id, name, kind }| { id, name, kind, tags: [], properties: [], pos: house.pos, rot: house.rot, scale: house.scale }

## An added and a deleted node are unsaved until the save worked, so a close asks about them.
expect {
	saves = Saves.start(yard)
	seen = |after| [yard, grown, without(yard, [2]), without(grown, [2, 3])].map(|nodes| after.view(nodes).is_unsaved)
	saved = answer(saves.send(in_yard(grown)).saves, { nodes: grown, result: Saved }).saves
	failed = answer(saves.send(in_yard(grown)).saves, { nodes: grown, result: Failed(WriteFailed("disk full")) }).saves
	(seen(saves), seen(saved), seen(failed), saved.view(grown).result) == ([False, True, True, True], [True, False, True, True], [False, True, True, True], Saved)
}

## A save adds each new node after the one before it, a parent before its children, and deletes last. A field of an old node goes in the same save.
expect {
	{ commands, .. } = Saves.start(yard).send(in_yard(without(grown, [1]).map(|node| if (node.path == [4]) { ..node, pos: moved.pos } else node)))
	commands == [
		SavePrefab({
			prefab: "prefab/yard",
			edits: [
				SetFields({ id: 4, name: Keep, pos: Set(moved.pos), rot: Keep, scale: Keep }),
				AddNode({ node: new_node({ id: 8, name: "Barrel", kind: Marker }), parent: Under(2), place: First }),
				AddNode({ node: new_node({ id: 5, name: "Shed 2", kind: Group }), parent: TopLevel, place: After(2) }),
				AddNode({ node: new_node({ id: 6, name: "Crate", kind: Marker }), parent: Under(5), place: Last }),
				DeleteNode(1),
			],
		}),
	]
}

## A new copy of the file keeps the adds and the deletes, also when an agent moved the Group and wrote another node. What the save wrote already is in the file once.
expect {
	theirs = [{ ..house, path: [7], name: "Lane" }, { ..yard.get(1)?, path: [7, 2], pos: moved.pos }, { ..yard.get(2)?, path: [7, 2, 3] }, { ..yard.get(0)?, name: "Old well" }]
	names = |nodes| nodes.map(|node| (node.path, node.name))
	merge = |saves, { file, open }| {
		{ saves: after, nodes } = saves.reload({ file, open })
		(names(nodes), after.view(nodes).is_unsaved)
	}
	start = Saves.start(yard)
	sent = start.send(in_yard(grown)).saves
	on_top = merge(start, { file: theirs, open: without(grown, [1]) })
	early = merge(sent, { file: grown, open: without(grown, [5, 6]) })
	early_saved = {
		reloaded = sent.reload({ file: grown, open: grown })
		answer(reloaded.saves, { nodes: grown, result: Saved }).saves.view(grown)
	}
	(on_top, early, early_saved.is_unsaved, early_saved.result) == (
		([([7], "Lane"), ([7, 2], "Shed"), ([7, 2, 8], "Barrel"), ([7, 2, 3], "Crate"), ([5], "Shed 2"), ([5, 6], "Crate")], True),
		(names(without(grown, [5, 6])), True),
		False,
		Saved,
	)
}

## The save says which new nodes have a parent that the file lost. Any other failure keeps every edit and gives its reason, with the name of the new node.
expect {
	sent = Saves.start(yard).send(in_yard(grown)).saves
	lost = answer(sent, { nodes: grown, result: Failed(UnknownParent({ id: 8, parent: 2 })) })
	other = answer(sent, { nodes: grown, result: Failed(ContainsItself({ id: 5, prefab: "prefab/street" })) }).saves.view(grown)
	(lost.homeless, lost.commands, sent.homeless({ file: without(yard, [2]), open: grown }), other.is_unsaved, other.result) == (
		[[2, 8]],
		[],
		[[2, 8]],
		True,
		NotSaved("Shed 2 cannot place prefab/street, which contains this Prefab"),
	)
}
