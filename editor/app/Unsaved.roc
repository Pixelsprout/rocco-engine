import editor.Branch
import editor.Editor
import linalg.Quat
import linalg.Vec3
import pf.Vocabulary

## What the open Prefab has and its file does not have yet. The host knows a node
## by its local id, which is the last id of a Path and which one file uses once.
Unsaved := [].{

	## The fields of one node that the person changed, as `SavePrefab` takes
	## them. `Keep` leaves what the file holds.
	Edit : { id : U64, name : [Keep, Set(Str)], pos : [Keep, Set(Vec3.Vec3)], rot : [Keep, Set(Quat.Quat)], scale : [Keep, Set(Vec3.Vec3)] }

	## - `Fields`: a node of the file with other values.
	## - `New`: a Branch that the file does not have. Its parent is in the file.
	## - `Gone`: a node of the file that the person deleted, with all under it.
	Change : [Fields(Edit), New(Editor.Branch), Gone(U64)]

	## The changes that make `open` out of `file`. The deletes come last, so a
	## place after a deleted node is still there for the save.
	of : { file : List(Editor.Node), open : List(Editor.Node) } -> List(Change)
	of = |{ file, open }| {
		mine = compare(open, file)
		# Without a new node, lists of one length have the same nodes.
		gone = if (mine.only.is_empty() and open.len() == file.len()) [] else compare(file, open).only
		List.join([
			mine.edits.map(|edit| Fields(edit)),
			mine.only.keep_oks(|path| Branch.of({ name: "", nodes: open }, path)).map(|branch| New(branch)),
			gone.map(|path| Gone(local_id(path))),
		])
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
				Gone(id) => match find(nodes, id) {
					Ok({ path, .. }) => Branch.remove({ name: "", nodes }, path).nodes
					Err(NotFound) => nodes
				}
			},
		)
	}

	## True if `file` has the new nodes and not the deleted ones, so it is the one
	## that a save of these changes wrote.
	is_in : List(Change), List(Editor.Node) -> Bool
	is_in = |changes, file| changes.all(
		|change| match change {
			Fields(_) => True
			New({ nodes, .. }) => nodes.first().map_ok(|{ path, .. }| find(file, local_id(path)).is_ok()) ?? True
			Gone(id) => find(file, id).is_err()
		},
	)

	## The new nodes whose parent fits `is_lost`.
	homeless : List(Change), (U64 -> Bool) -> List(Editor.Path)
	homeless = |changes, is_lost| changes.keep_oks(
		|change| match change {
			New({ nodes: [{ path: [.. as parents, _] as path, .. }, ..], .. }) => match parents.last() {
				Ok(parent) if is_lost(parent) => Ok(path)
				_ => Err(AtHome)
			}
			_ => Err(AtHome)
		},
	)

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
					parent: match node.path.drop_last(1).last() {
						Ok(id) => Under(id)
						Err(_) => TopLevel
					},
					place: match place {
						_ if index > 0 => Last
						First => First
						Last => Last
						After(sibling) => After(local_id(sibling))
					},
				}),
			)
			Gone(id) => [DeleteNode(id)]
		},
	)

	find : List(Editor.Node), U64 -> Try(Editor.Node, [NotFound])
	find = |nodes, id| nodes.find_first(|node| local_id(node.path) == id)
}

local_id : Editor.Path -> U64
local_id = |path| path.last() ?? crash "Unsaved.local_id: a node has an empty Path"

# `edits` make `there` into `nodes`. `only` has the outermost nodes that `there`
# does not have. The two lists have mostly the same order, and a search for each
# node of a large Prefab would take too long, so it is only for a node out of place.
compare : List(Editor.Node), List(Editor.Node) -> { edits : List(Unsaved.Edit), only : List(Editor.Path) }
compare = |nodes, there| {
	walked = nodes.fold(
		{ at: 0, edits: [], only: [] },
		|{ at, edits, only }, node| {
			found = match there.get(at) {
				Ok(other) if other.path == node.path => Ok(at)
				_ if only.last().map_ok(|root| node.path.starts_with(root)) ?? False => Err(NotFound)
				_ => there.find_first_index(|other| other.path == node.path)
			}
			match found {
				Ok(index) => {
					other = there.get(index) ?? crash "Unsaved.compare: the index is in the list"
					{ at: index + 1, edits: if (has_same_fields(node, other)) edits else edits.append(edit_of(node, other)), only }
				}
				Err(NotFound) => { at, edits, only: if (only.last().map_ok(|root| node.path.starts_with(root)) ?? False) only else only.append(node.path) }
			}
		},
	)
	{ edits: walked.edits, only: walked.only }
}

has_same_fields : Editor.Node, Editor.Node -> Bool
has_same_fields = |mine, old| mine.pos == old.pos and mine.rot == old.rot and mine.scale == old.scale and mine.name == old.name

edit_of : Editor.Node, Editor.Node -> Unsaved.Edit
edit_of = |mine, old| {
	id: local_id(mine.path),
	name: if (mine.name == old.name) Keep else Set(mine.name),
	pos: if (mine.pos == old.pos) Keep else Set(mine.pos),
	rot: if (mine.rot == old.rot) Keep else Set(mine.rot),
	scale: if (mine.scale == old.scale) Keep else Set(mine.scale),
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
		there = |path| match path.last() {
			Ok(id) => Unsaved.find(file, id).map_ok(|node| node.path) ?? path
			Err(_) => []
		}
		way = { from: root.path.drop_last(1), to: there(root.path.drop_last(1)) }
		branch = {
			nodes: nodes.map(|node| { ..node, path: Branch.renamed(node.path, way) }),
			place: match place {
				After(sibling) => After(there(sibling))
				_ => place
			},
		}
		Branch.add({ name: "", nodes: file }, branch).map_ok(|prefab| prefab.nodes) ?? file
	}
	_ => file
}
