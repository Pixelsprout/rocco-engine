import Unsaved
import editor.Branch
import editor.Editor
import editor.Edits
import linalg.Quat
import linalg.Vec3
import pf.Vocabulary exposing [Command]

## The nodes as the open Prefab's file holds them, and the state of the last
## save. An edit is a difference from the file, so a failed save loses nothing.
##
## - `written`: what the last save that worked asked for, until the new file comes.
##   The host skips a value that the node in the file has no place for, so only that
##   file says if an edit is lost.
## - `lost`: each node whose edit ended because the file has no such node, or
##   because the node there has another kind or lost the property.
## - `no_undo`: each one whose undo ended for that reason.
## - `at_top`: each new or moved node that went to the top level, because the file
##   has no parent for it.
Saves :: {
	file : List(Editor.Node),
	last : [Idle, Sent(List(Unsaved.Change)), Done, Failed(Str)],
	written : List(Unsaved.Change),
	lost : List(Str),
	no_undo : List(Str),
	at_top : List(Str),
}.{
	View : { is_unsaved : Bool, result : [NoResult, Saved, NotSaved(Str)], lost : List(Str), no_undo : List(Str), at_top : List(Str) }

	start : List(Editor.Node) -> Saves
	start = |nodes| { file: nodes, last: Idle, written: [], lost: [], no_undo: [], at_top: [] }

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
	## `homeless` has each new or moved node whose parent the file lost. Move them to the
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
				# The new file can come before this result.
				written = if (Unsaved.is_in(sent, saves.file)) [] else sent
				{ ..still, saves: { ..saves, file: Unsaved.onto(saves.file, sent), last: if (sent.is_empty()) Idle else Done, written } }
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

	## The new and the moved nodes whose parent is not in the new `file`. Move them to the top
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
		changed = changes.keep_oks(
			|change| match change {
				Fields({ id, .. }) => Ok(id)
				Moved({ path, .. }) => path.last()
				_ => Err(ListWasEmpty)
			},
		)
		sent = match saves.last {
			Sent(waiting) => waiting
			_ => []
		}
		unfit = List.join([saves.written, sent, changes]).keep_oks(
			|change| match change {
				Fields(edit) => if (Unsaved.find(file, edit.id).map_ok(|node| Unsaved.has_place_for(edit, node)) ?? True) Err(Fits) else Ok(edit.id)
				_ => Err(Fits)
			},
		)
		# A moved node can have another change too.
		lost = changed.keep_if(|id| Unsaved.find(file, id).is_err()).concat(unfit).fold([], |ids, id| if (ids.contains(id)) ids else ids.append(id)).map(|id| name_of(open, id)).drop_if(|name| saves.lost.contains(name))
		{ saves: { ..saves, file, written: [], lost: saves.lost.concat(lost) }, nodes: Unsaved.onto(file, changes) }
	}

	## Keep the names of the nodes that Undo can no longer change, until the
	## next save.
	without_undo : Saves, List(Str) -> Saves
	without_undo = |saves, names| { ..saves, no_undo: saves.no_undo.concat(names) }

	## The nodes that the host has now. It does a save at once, but its result and
	## the new file come one step later or more. A failed save shows for that long as
	## if it had worked.
	in_host : Saves -> List(Editor.Node)
	in_host = |saves| match saves.last {
		Sent(changes) => Unsaved.onto(saves.file, changes)
		_ => saves.file
	}

	## Keep the names of the nodes that moved to the top level, until the next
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
	Moved({ path, .. }) => path.last() == Ok(id)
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
		[SavePrefab({ prefab: "prefab/yard", edits: [SetFields({ id: 9, name: Keep, pos: Set(moved.pos), rot: Keep, scale: Keep, fields: [], properties: [] })] })],
		[SavePrefab({ prefab: "prefab/yard", edits: [SetFields({ id: 9, name: Keep, pos: Keep, rot: Set(turned.rot), scale: Set(turned.scale), fields: [], properties: [] })] })],
		[SavePrefab({ prefab: "prefab/yard", edits: [SetFields({ id: 9, name: Set("Inn"), pos: Keep, rot: Keep, scale: Keep, fields: [], properties: [] })] })],
		[],
	]
	sent == expected
}

lamp : Editor.Node
lamp = { ..house, path: [3], name: "Lamp", properties: [{ name: "group", value: I64(10) }, { name: "on", value: Bool(True) }], kind: Light(Point({ pos: Vec3.zero, color: { r: 1.0, g: 1.0, b: 1.0 }, range: 6.0 })) }

dim : Editor.Node
dim = { ..lamp, properties: [{ name: "group", value: I64(10) }, { name: "on", value: Bool(False) }], kind: Light(Point({ pos: Vec3.zero, color: { r: 1.0, g: 1.0, b: 1.0 }, range: 2.0 })) }

## A save sends the changed field of a kind and the changed property alone. What an agent wrote in the others stays.
expect {
	red = { r: 1.0, g: 0.0, b: 0.0 }
	theirs = { ..lamp, properties: [{ name: "on", value: Bool(True) }, { name: "group", value: I64(20) }], kind: Light(Point({ pos: Vec3.zero, color: red, range: 9.0 })) }
	merged = Saves.start([lamp]).reload({ file: [theirs], open: [dim] })
	(Saves.start([lamp]).send({ name: "prefab/yard", nodes: [dim] }).commands, merged.nodes, merged.saves.view(merged.nodes)) == (
		[SavePrefab({ prefab: "prefab/yard", edits: [SetFields({ id: 3, name: Keep, pos: Keep, rot: Keep, scale: Keep, fields: [Range(2.0)], properties: [{ name: "on", value: Bool(False) }] })] })],
		[{ ..lamp, properties: [{ name: "on", value: Bool(False) }, { name: "group", value: I64(20) }], kind: Light(Point({ pos: Vec3.zero, color: red, range: 2.0 })) }],
		{ is_unsaved: True, result: NoResult, lost: [], no_undo: [], at_top: [] },
	)
}

## If an agent gave the node another kind or took the property away, the edit is lost and the bar names the node. It is the same after a save, with the new file before or after the result.
expect {
	only = |change| { ..lamp, kind: if (change == Kind) dim.kind else lamp.kind, properties: if (change == Kind) lamp.properties else dim.properties }
	theirs = |change| if (change == Kind) { ..lamp, kind: Marker } else { ..lamp, properties: [] }
	seen = |change| {
		open = [only(change)]
		file = [theirs(change)]
		unsaved = Saves.start([lamp]).reload({ file, open })
		sent = Saves.start([lamp]).send({ name: "prefab/yard", nodes: open }).saves
		first = sent.reload({ file, open })
		late = answer(sent, { nodes: open, result: Saved }).saves.reload({ file, open })
		[unsaved, first, late].map(|{ saves, nodes }| (nodes == file, saves.view(nodes).is_unsaved, saves.view(nodes).lost))
	}
	(seen(Kind), seen(Property)) == (List.repeat((True, False, ["Lamp"]), 3), List.repeat((True, False, ["Lamp"]), 3))
}

## A difference that no save can send is not unsaved work.
expect {
	white = { r: 1.0, g: 1.0, b: 1.0 }
	crate = |mesh| { ..house, path: [9], kind: Draw({ mesh, tint: white, glow: white, casts_shadow: True }) }
	saves = Saves.start([crate("mesh/old"), lamp])
	[[crate("mesh/new"), lamp], [lamp, crate("mesh/new")]].map(|open| saves.send({ name: "prefab/yard", nodes: open }).saves.last) == [
		Idle,
		Sent([Moved({ path: [9], place: After([3]) })]),
	]
}

## Of two properties with one name, a save sends the first one alone, and only after a change of it.
expect {
	twice = |first| { ..lamp, properties: [{ name: "group", value: I64(first) }, { name: "group", value: I64(2) }] }
	sent = |node| Saves.start([twice(1)]).send({ name: "prefab/yard", nodes: [node] }).saves.last
	edit = { id: 3, name: Keep, pos: Keep, rot: Keep, scale: Keep, fields: [], properties: [] }
	[sent({ ..twice(1), name: "Glow" }), sent(twice(5))] == [
		Sent([Fields({ ..edit, name: Set("Glow") })]),
		Sent([Fields({ ..edit, properties: [{ name: "group", value: I64(5) }] })]),
	]
}

## The bar names a lost edit also after another edit that came before the new file. It names none that an earlier file already had.
expect {
	file = [{ ..lamp, properties: [] }]
	sent = Saves.start([lamp]).send({ name: "prefab/yard", nodes: [dim] }).saves
	saved = |saves| answer(saves, { nodes: [dim], result: Saved }).saves
	edited_first = saved(sent).edited().reload({ file, open: [{ ..dim, name: "Glow" }] }).saves
	was_there = saved(sent.reload({ file: [dim], open: [dim] }).saves).reload({ file, open: [dim] }).saves
	(edited_first.lost, was_there.lost) == (["Glow"], [])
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
				SetFields({ id: 4, name: Keep, pos: Set(moved.pos), rot: Keep, scale: Keep, fields: [], properties: [] }),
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

## The file of the save before can come while the next save waits. The later values stay, also if that save then fails. The file of the save that waits counts as saved.
expect {
	at = |x| { ..house, pos: { ..house.pos, x } }
	second = {
		first = Saves.start([house]).send(in_yard([at(1.0)])).saves
		answer(first, { nodes: [at(1.0)], result: Saved }).saves.send(in_yard([at(2.0)])).saves
	}
	late = second.reload({ file: [at(1.0)], open: [at(2.0)] })
	after = |result| answer(late.saves, { nodes: late.nodes, result }).saves.view(late.nodes)
	# The person undid the edit after the save.
	undone = second.reload({ file: [at(2.0)], open: [at(1.0)] })
	(late.nodes, after(Saved), after(Failed(WriteFailed("disk full"))), undone.nodes, undone.saves.view(undone.nodes).is_unsaved) == (
		[at(2.0)],
		{ is_unsaved: False, result: Saved, lost: [], no_undo: [], at_top: [] },
		{ is_unsaved: True, result: NotSaved("disk full"), lost: [], no_undo: [], at_top: [] },
		[at(1.0)],
		True,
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

at_home : Editor.Pose
at_home = { pos: house.pos, rot: house.rot, scale: house.scale }

# The Prefab after the Commands.
after_all : List(Editor.Node), List(Editor.Command) -> List(Editor.Node)
after_all = |nodes, commands| commands.fold(in_yard(nodes), Edits.apply).nodes

# A crate goes from the Shed into a new Group, and the Shed goes away.
crated : List(Editor.Node)
crated = after_all(
	yard,
	[
		AddNodes({ nodes: [{ ..house, path: [5], name: "Stack" }], place: Last }),
		MoveNode({ path: [2, 3], to: [5], place: Last, pose: { ..at_home, pos: moved.pos } }),
		DeleteNode([2]),
	],
)

## A save moves a node after it added the new Group, and before it deletes the old one. The new Pose goes along.
expect {
	{ commands, .. } = Saves.start(yard).send(in_yard(crated))
	commands == [
		SavePrefab({
			prefab: "prefab/yard",
			edits: [
				SetFields({ id: 3, name: Keep, pos: Set(moved.pos), rot: Keep, scale: Keep, fields: [], properties: [] }),
				AddNode({ node: new_node({ id: 5, name: "Stack", kind: Group }), parent: TopLevel, place: After(4) }),
				MoveNode({ id: 3, parent: Under(5), place: First }),
				DeleteNode(2),
			],
		}),
	]
}

## A node that went out and came back is the last one now, and that is an edit too. The way back is none.
expect {
	{ pos, rot, scale, .. } = house
	out = after_all(yard, [MoveNode({ path: [1], to: [2], place: Last, pose: { pos, rot, scale } })])
	back = after_all(out, [MoveNode({ path: [2, 1], to: [], place: Last, pose: { pos, rot, scale } })])
	home = after_all(out, [MoveNode({ path: [2, 1], to: [], place: First, pose: { pos, rot, scale } })])
	edits = [back, home].map(|nodes| Saves.start(yard).send(in_yard(nodes)).commands)
	edits == [[SavePrefab({ prefab: "prefab/yard", edits: [MoveNode({ id: 1, parent: TopLevel, place: After(4) })] })], []]
}

# Commands from a small random generator. The nodes with an id over 20 are new.
random_commands : U64 -> List(Editor.Command)
random_commands = |seed| {
	next = |state| (state * 48271).rem_by(2147483647)
	var $state = next(seed + 1)
	var $nodes = wide_yard
	var $commands = []
	for step in (0.U64).until(8) {
		$state = next($state)
		pick = |shift| ($nodes.get(($state // shift).rem_by($nodes.len().max(1))) ?? house).path
		path = pick(1)
		to = if ($state.rem_by(3) == 0) [] else pick(97)
		place = [First, Last, After(pick(389))].get(($state // 11).rem_by(3)) ?? Last
		command = match $state.rem_by(7) {
			0 => DeleteNode(path)
			1 | 2 => AddNodes({ nodes: [{ ..house, path: to.append(20 + step * 2), name: "New" }, { ..house, path: to.concat([20 + step * 2, 21 + step * 2]), name: "In new" }], place })
			3 => SetPosition(path, moved.pos)
			_ => MoveNode({ path, to, place, pose: at_home })
		}
		$commands = $commands.append(command)
		$nodes = Edits.apply(in_yard($nodes), command).nodes
	}
	$commands
}

wide_yard : List(Editor.Node)
wide_yard = [[1], [2], [2, 3], [2, 3, 4], [2, 5], [6], [6, 7], [6, 8], [6, 8, 9], [10]].map(|path| { ..house, path })

# What the host does with the edits of a save. It fails as the host does.
host_after : List(Editor.Node), List(Vocabulary.PrefabEdit) -> Try(List(Editor.Node), [BadEdit(U64)])
host_after = |file, edits| {
	path_of = |nodes, id| Unsaved.find(nodes, id).map_ok(|node| node.path).map_err(|_| BadEdit(id))
	spot = |nodes, { parent, place }| {
		to = match parent {
			TopLevel => []
			Under(id) => path_of(nodes, id)?
		}
		Ok({
			to,
			place: match place {
				First => First
				Last => Last
				# The host has a rule for a place after a node that is not there. These edits must not need it.
				After(id) => if (path_of(nodes, id)? == to.append(id)) After(to.append(id)) else return Err(BadEdit(id))
			},
		})
	}
	var $prefab = in_yard(file)
	for edit in edits {
		$prefab = match edit {
			SetFields({ id, pos, .. }) => {
				path = path_of($prefab.nodes, id)?
				match pos {
					Set(value) => Edits.apply($prefab, SetPosition(path, value))
					Keep => $prefab
				}
			}
			AddNode({ node, parent, place }) => {
				at = spot($prefab.nodes, { parent, place })?
				Branch.add($prefab, { nodes: [{ ..house, path: at.to.append(node.id), name: node.name, pos: node.pos }], place: at.place }) ? |_| BadEdit(node.id)
			}
			MoveNode({ id, parent, place }) => {
				at = spot($prefab.nodes, { parent, place })?
				{ pos, rot, scale, .. } = Unsaved.find($prefab.nodes, id) ? |_| BadEdit(id)
				Branch.move($prefab, { path: path_of($prefab.nodes, id)?, to: at.to, place: at.place, pose: { pos, rot, scale } }) ? |_| BadEdit(id)
			}
			DeleteNode(id) => Branch.remove($prefab, path_of($prefab.nodes, id)?)
		}
	}
	Ok($prefab.nodes)
}

## The edits of a save always make the open Prefab out of the file, in the same order of nodes, whatever the person added, moved and deleted. The same changes on the new file change nothing more.
expect {
	broken = List.from_iter((0.U64).until(400)).keep_if(
		|seed| {
			open = after_all(wide_yard, random_commands(seed))
			changes = Unsaved.of({ file: wide_yard, open })
			host_after(wide_yard, Unsaved.to_edits(changes)) != Ok(open) or Unsaved.onto(wide_yard, changes) != open or Unsaved.onto(open, changes) != open or !Unsaved.is_in(changes, open)
		},
	)
	broken == []
}

## A new copy of the file keeps a move, also when an agent moved the new parent. If the file lost the moved node, the move ends and the bar names the node once.
expect {
	open = after_all(yard, [MoveNode({ path: [2, 3], to: [4], place: Last, pose: { ..at_home, pos: moved.pos } })])
	saves = Saves.start(yard)
	theirs = [{ ..house, path: [7], name: "Lane" }, { ..house, path: [7, 4], name: "Gate" }].concat(yard.sublist({ start: 1, len: 2 }))
	merged = saves.reload({ file: theirs, open })
	gone = saves.reload({ file: without(yard, [2]), open })
	names = |nodes| nodes.map(|node| (node.path, node.name, node.pos.x))
	(names(merged.nodes), merged.saves.view(merged.nodes).is_unsaved, names(gone.nodes), gone.saves.view(gone.nodes)) == (
		[([7], "Lane", 0.0), ([7, 4], "Gate", 0.0), ([7, 4, 3], "Crate", 5.0), ([2], "Shed", 0.0)],
		True,
		[([1], "Well", 0.0), ([4], "Gate", 0.0)],
		{ is_unsaved: False, result: NoResult, lost: ["Crate"], no_undo: [], at_top: [] },
	)
}

## A moved node whose new parent the file lost needs another place, in a save and in a new copy of the file. One in a new Group does not. If the file lost the moved node too, there is nothing to place.
expect {
	open = after_all(yard, [MoveNode({ path: [2, 3], to: [4], place: Last, pose: at_home })])
	saves = Saves.start(yard)
	sent = saves.send(in_yard(open)).saves
	lost = answer(sent, { nodes: open, result: Failed(UnknownParent({ id: 3, parent: 4 })) })
	dropped = answer(sent, { nodes: open, result: Failed(UnknownNode(3)) })
	of = |file, nodes| saves.homeless({ file, open: nodes })
	(lost.homeless, dropped.commands, of(without(yard, [4]), open), of(without(yard, [1]), crated), of(without(without(yard, [4]), [2]), open)) == ([[4, 3]], [SavePrefab({ prefab: "prefab/yard", edits: [] })], [[4, 3]], [], [])
}
