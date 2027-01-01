import editor.Branch
import editor.Editor
import editor.Fields
import linalg.Quat
import linalg.Vec3
import pf.Vocabulary

## What the open Prefab has and its file does not have yet. The host knows a node
## by its local id, which is the last id of a Path and which one file uses once.
Unsaved := [].{

	## The fields of one node that the person changed, as `SavePrefab` takes
	## them. `Keep` leaves what the file holds, and so does a field or a property
	## that is not in the lists.
	Edit : { id : U64, name : [Keep, Set(Str)], pos : [Keep, Set(Vec3.Vec3)], rot : [Keep, Set(Quat.Quat)], scale : [Keep, Set(Vec3.Vec3)], fields : List(Editor.Field), properties : List(Editor.NamedProperty) }

	## - `Fields`: a node of the file with other values.
	## - `New`: a Branch that the file does not have. Its parent is in the file, or
	##   it is in a change before this one. A node of the file that moved into the
	##   Branch is not in it.
	## - `Moved`: a node of the file with another parent or another place in its
	##   parent. `path` is the one in the open Prefab.
	## - `Gone`: a node of the file that the person deleted, with all that is still
	##   under it.
	Change : [Fields(Edit), New(Editor.Branch), Moved({ path : Editor.Path, place : Editor.Place }), Gone(U64)]

	## The changes that make `open` out of `file`. The new and the moved nodes come
	## in the order of the open Prefab, so the parent of each and the node before it
	## are already there. The deletes come last, so nothing is lost with an old
	## parent.
	of : { file : List(Editor.Node), open : List(Editor.Node) } -> List(Change)
	of = |{ file, open }| match edits_in_place(open, file) {
		Ok(edits) => edits.map(|edit| Fields(edit))
		Err(OtherNodes) => {
			mine = compare(open, file)
			structure = mine.changed.keep_oks(
				|{ path, what }| {
					{ nodes, place } = Branch.of({ name: "", nodes: open }, path)?
					others = mine.shared_in_only.keep_if(|shared| shared.starts_with(path))
					Ok(
						match what {
							Only => New({ nodes: if (others.is_empty()) nodes else nodes.drop_if(|node| others.any(|shared| node.path.starts_with(shared))), place })
							OtherPlace => Moved({ path, place })
						},
					)
				},
			)
			gone = compare(file, open).changed.keep_if(|{ what, .. }| what == Only)
			List.join([
				mine.edits.map(|edit| Fields(edit)),
				structure,
				gone.map(|{ path, .. }| Gone(local_id(path))),
			])
		}
	}

	## The nodes of a newer `file` with the changes in it. A change that the file
	## has already, or that it has no place for, does nothing.
	onto : List(Editor.Node), List(Change) -> List(Editor.Node)
	onto = |file, changes| {
		edits = changes.keep_oks(
			|change| match change {
				Fields(edit) => Ok(edit)
				_ => Err(Other)
			},
		)
		changes.fold(
			with_edits(file, edits),
			|nodes, change| match change {
				Fields(_) => nodes
				New(branch) => with_branch(nodes, branch)
				Moved(move) => with_move(nodes, move)
				Gone(id) => match find(nodes, id) {
					Ok({ path, .. }) => Branch.remove({ name: "", nodes }, path).nodes
					Err(NotFound) => nodes
				}
			},
		)
	}

	## True if `file` has the new values, the new nodes and the moved ones in their
	## parents, and not the deleted ones, so it is the one that a save of these
	## changes wrote. The file of the save before can come first.
	is_in : List(Change), List(Editor.Node) -> Bool
	is_in = |changes, file| changes.all(
		|change| match change {
			Fields(edit) => find(file, edit.id).map_ok(|node| with_edits([node], [edit]) == [node]) ?? False
			New({ nodes, .. }) => nodes.first().map_ok(|{ path, .. }| find(file, local_id(path)).is_ok()) ?? True
			Moved({ path, .. }) => find(file, local_id(path)).map_ok(|node| parent_id(node.path) == parent_id(path)) ?? False
			Gone(id) => find(file, id).is_err()
		},
	)

	## True if the kind of the node has each field of the edit, and the node has
	## each property.
	has_place_for : Edit, Editor.Node -> Bool
	has_place_for = |{ fields, properties, .. }, node| fields.all(|field| Fields.current(node.kind, field).is_ok()) and properties.all(|property| Fields.property(node.properties, property).is_ok())

	## The new and the moved nodes whose parent fits `is_lost`. A parent that is new
	## itself is not lost, and a moved node that is lost itself needs no parent.
	homeless : List(Change), (U64 -> Bool) -> List(Editor.Path)
	homeless = |changes, is_lost| {
		new = changes.join_map(
			|change| match change {
				New({ nodes, .. }) => nodes.map(|node| local_id(node.path))
				_ => []
			},
		)
		has_no_parent = |path| match parent_id(path) {
			Ok(parent) => is_lost(parent) and !new.contains(parent)
			Err(_) => False
		}
		changes.keep_oks(
			|change| match change {
				New({ nodes: [{ path, .. }, ..], .. }) if has_no_parent(path) => Ok(path)
				Moved({ path, .. }) if has_no_parent(path) and !is_lost(local_id(path)) => Ok(path)
				_ => Err(AtHome)
			},
		)
	}

	## The edits of the save, in the order of the changes.
	to_edits : List(Change) -> List(Vocabulary.PrefabEdit)
	to_edits = |changes| changes.join_map(
		|change| match change {
			Fields(edit) => [SetFields(edit)]
			New({ nodes, place }) => nodes.map_with_index(
				|node, index| AddNode({
					node: {
						id: local_id(node.path),
						name: node.name,
						tags: node.tags,
						properties: node.properties,
						pos: node.pos,
						rot: node.rot,
						scale: node.scale,
						kind: node.kind,
					},
					parent: parent_of(node.path),
					place: if (index > 0) Last else host_place(place),
				}),
			)
			Moved({ path, place }) => [MoveNode({ id: local_id(path), parent: parent_of(path), place: host_place(place) })]
			Gone(id) => [DeleteNode(id)]
		},
	)

	find : List(Editor.Node), U64 -> Try(Editor.Node, [NotFound])
	find = |nodes, id| nodes.find_first(|node| local_id(node.path) == id)
}

local_id : Editor.Path -> U64
local_id = |path| path.last() ?? crash "Unsaved.local_id: a node has an empty Path"

parent_id : Editor.Path -> Try(U64, [ListWasEmpty])
parent_id = |path| path.drop_last(1).last()

parent_of : Editor.Path -> [TopLevel, Under(U64)]
parent_of = |path| match parent_id(path) {
	Ok(id) => Under(id)
	Err(_) => TopLevel
}

host_place : Editor.Place -> [First, Last, After(U64)]
host_place = |place| match place {
	First => First
	Last => Last
	After(sibling) => After(local_id(sibling))
}

# The edits, if the two lists have the same Paths in the same order. The Editor asks
# in each step, and mostly a person changed no more than values.
edits_in_place : List(Editor.Node), List(Editor.Node) -> Try(List(Unsaved.Edit), [OtherNodes])
edits_in_place = |nodes, there| {
	if nodes.len() != there.len() {
		return Err(OtherNodes)
	}
	var $edits = []
	var $index = 0
	for node in nodes {
		other = there.get($index) ?? crash "edits_in_place: the lists have one length"
		if other.path != node.path {
			return Err(OtherNodes)
		}
		match edit_of(node, other) {
			Ok(edit) => {
				$edits = $edits.append(edit)
			}
			Err(NoEdit) => {}
		}
		$index = $index + 1
	}
	Ok($edits)
}

# How `nodes` differ from `there`, which has the same nodes under the same ids.
#
# - `edits`: make `there` into `nodes`, for each node that both have.
# - `changed`: in the order of `nodes`. `Only` is the outermost node of a Branch that
#   `there` does not have, and `OtherPlace` a node with another parent there, or that
#   comes after a node that it was before.
# - `shared_in_only`: the outermost nodes in such a Branch that `there` has.
Compared : { edits : List(Unsaved.Edit), changed : List({ path : Editor.Path, what : [Only, OtherPlace] }), shared_in_only : List(Editor.Path) }

compare : List(Editor.Node), List(Editor.Node) -> Compared
compare = |nodes, there| {
	places = there.fold_with_index(Dict.empty(), |found, node, index| found.insert(local_id(node.path), index))
	walked = nodes.fold(
		{ edits: [], changed: [], shared_in_only: [], around: [], ends: [] },
		|walk, { path, .. } as node| {
			above = path.len() - 1
			around = around_of(walk.around, path)
			in_only = around.last().map_ok(|{ is_shared, .. }| !is_shared) ?? False
			# For each parent of this node and for the node: where the last node before it with the same parent is in `there`.
			end = walk.ends.get(above) ?? 0
			ends_with = |place| walk.ends.take_first(above).append(place)
			match places.get(local_id(path)) {
				Ok(index) => {
					other = there.get(index) ?? crash "Unsaved.compare: the index is in the list"
					is_in_place = parent_id(path) == parent_id(other.path) and index >= end
					{
						edits: edit_of(node, other).map_ok(|edit| walk.edits.append(edit)) ?? walk.edits,
						changed: if (is_in_place) walk.changed else walk.changed.append({ path, what: OtherPlace }),
						shared_in_only: if (in_only) walk.shared_in_only.append(path) else walk.shared_in_only,
						around: if (in_only) around.append({ path, is_shared: True }) else around,
						ends: ends_with(if (is_in_place) index else end),
					}
				}
				Err(_) if in_only => { ..walk, around, ends: ends_with(end) }
				Err(_) => {
					..walk,
					changed: walk.changed.append({ path, what: Only }),
					around: around.append({ path, is_shared: False }),
					ends: ends_with(end),
				}
			}
		},
	)
	{ edits: walked.edits, changed: walked.changed, shared_in_only: walked.shared_in_only }
}

# The marks of the nodes that still hold the one at `path`.
around_of : List({ path : Editor.Path, is_shared : Bool }), Editor.Path -> List({ path : Editor.Path, is_shared : Bool })
around_of = |marks, path| match marks.last() {
	Ok(mark) if !path.starts_with(mark.path) => around_of(marks.drop_last(1), path)
	_ => marks
}

has_same_fields : Editor.Node, Editor.Node -> Bool
has_same_fields = |mine, old| mine.pos == old.pos and mine.rot == old.rot and mine.scale == old.scale and mine.name == old.name and mine.kind == old.kind and mine.properties == old.properties

# A save cannot send each difference, such as another mesh.
edit_of : Editor.Node, Editor.Node -> Try(Unsaved.Edit, [NoEdit])
edit_of = |mine, old| {
	if has_same_fields(mine, old) {
		return Err(NoEdit)
	}
	id = local_id(mine.path)
	edit = {
		id,
		name: if (mine.name == old.name) Keep else Set(mine.name),
		pos: if (mine.pos == old.pos) Keep else Set(mine.pos),
		rot: if (mine.rot == old.rot) Keep else Set(mine.rot),
		scale: if (mine.scale == old.scale) Keep else Set(mine.scale),
		fields: Fields.of(mine.kind).keep_if(|field| is_changed(field, Fields.current(old.kind, field))),
		properties: Fields.in_use(mine.properties).keep_if(|property| is_changed(property, Fields.property(old.properties, property))),
	}
	if (edit == { id, name: Keep, pos: Keep, rot: Keep, scale: Keep, fields: [], properties: [] }) Err(NoEdit) else Ok(edit)
}

# False for something that the node of the file does not have.
is_changed : a, Try(a, [NotFound]) -> Bool
	where [a.is_eq : a, a -> Bool]
is_changed = |mine, theirs| match theirs {
	Ok(old) => mine != old
	Err(NotFound) => False
}

with_edits : List(Editor.Node), List(Unsaved.Edit) -> List(Editor.Node)
with_edits = |nodes, edits| if edits.is_empty() {
	nodes
} else {
	nodes.map(
		|node| match edits.find_first(|edit| edit.id == local_id(node.path)) {
			Ok(edit) => {
				..node,
				name: value(edit.name, node.name),
				pos: value(edit.pos, node.pos),
				rot: value(edit.rot, node.rot),
				scale: value(edit.scale, node.scale),
				kind: edit.fields.fold(node.kind, Fields.set),
				properties: edit.properties.fold(node.properties, Fields.set_property),
			}
			Err(NotFound) => node
		},
	)
}

value : [Keep, Set(a)], a -> a
value = |field, kept| match field {
	Keep => kept
	Set(new) => new
}

# The parent and the node before it can have another Path in this file.
with_branch : List(Editor.Node), Editor.Branch -> List(Editor.Node)
with_branch = |file, { nodes, place }| match nodes {
	[root, ..] if Unsaved.find(file, local_id(root.path)).is_err() => {
		above = root.path.drop_last(1)
		way = { from: above, to: path_in(file, above) }
		branch = { nodes: nodes.map(|node| { ..node, path: Branch.renamed(node.path, way) }), place: place_in(file, place) }
		Branch.add({ name: "", nodes: file }, branch).map_ok(|prefab| prefab.nodes) ?? file
	}
	_ => file
}

with_move : List(Editor.Node), { path : Editor.Path, place : Editor.Place } -> List(Editor.Node)
with_move = |file, { path, place }| match Unsaved.find(file, local_id(path)) {
	Ok({ path: now, pos, rot, scale, .. }) => {
		move = { path: now, to: path_in(file, path.drop_last(1)), place: place_in(file, place), pose: { pos, rot, scale } }
		Branch.move({ name: "", nodes: file }, move).map_ok(|prefab| prefab.nodes) ?? file
	}
	Err(NotFound) => file
}

# The Path that the node of `path` has in `file`. A node that is gone keeps the old one.
path_in : List(Editor.Node), Editor.Path -> Editor.Path
path_in = |file, path| match path.last() {
	Ok(id) => Unsaved.find(file, id).map_ok(|node| node.path) ?? path
	Err(_) => []
}

place_in : List(Editor.Node), Editor.Place -> Editor.Place
place_in = |file, place| match place {
	After(sibling) => After(path_in(file, sibling))
	_ => place
}
