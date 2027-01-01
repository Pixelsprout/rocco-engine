import Branch
import Editor
import Edits
import Fields
import linalg.Quat
import linalg.Vec3

## The edits of the open Prefab that a person can take back and make again.
## An edit costs one Path and one old value for each field that it changed, and
## the nodes of each Branch that it deleted.
## `open` is the edit of a gesture that can go on. `future` stays until that gesture
## ends, because one that ends at its first values keeps the redo.
History :: { past : List(Edit), open : Edit, future : List(Edit) }.{

	## What one Command changed: a field and the value that goes back into it, a
	## Branch that it added, one that it deleted, or the move that takes a node back
	## to its old parent.
	##
	## Each Path is the one from just before or just after its own edit. An undo comes
	## to an edit only when the later ones are back, so a move renames nothing here.
	Old : [Field(OldField), Added(Editor.Path), Deleted(Editor.Branch), Moved(Editor.Move)]
	OldField : { path : Editor.Path, value : [Name(Str), Position(Vec3.Vec3), Rotation(Quat.Quat), Scale(Vec3.Vec3), OfKind(Editor.Field), Property(Editor.NamedProperty)] }

	## What one undo takes back, in the order in which it changed.
	Edit : List(Old)

	none : History
	none = { past: [], open: [], future: [] }

	## What `command` is about to replace in `prefab`. It is empty for a
	## Command that changes nothing there, or no field of a node.
	replaced_by : Editor.Command, Editor.Prefab -> List(Old)
	replaced_by = |command, prefab| match old_of(command, prefab) {
		Ok(old) if to_command(old) != command => [old]
		_ => []
	}

	## Two writes to one field are one change, from the first old value. That is
	## also right around an add or a delete, because the first one goes back last.
	merge : Edit, Edit -> Edit
	merge = |edit, later| edit.concat(later.drop_if(|old| edit.any(|first| is_same_field(first, old))))

	## The Commands that take an edit back, the last change first.
	commands : Edit -> List(Editor.Command)
	commands = |edit| edit.rev().map(to_command)

	## Adds to the open edit.
	record : History, Edit -> History
	record = |history, edit| if (edit.is_empty()) history else { ..history, open: merge(history.open, edit) }

	## Ends the open edit, and nothing is left to redo after it. But if `prefab`
	## still has all its old values, such as after a drag that came back, there is
	## nothing to undo and the redo stays.
	close : History, Editor.Prefab -> History
	close = |{ past, open, future }, prefab| {
		changed = if open.all(is_field) {
			open.drop_if(|old| replaced_by(to_command(old), prefab).is_empty())
		} else if commands(open).fold(prefab, Edits.apply) == prefab {
			[]
		} else {
			open
		}
		if (changed.is_empty()) { past, open: [], future } else { past: past.append(changed), open: [], future: [] }
	}

	## The edit to write back. Close the open one first. Give `put` what that
	## write replaced.
	take : History, [Undo, Redo] -> { edit : Edit, history : History }
	take = |history, way| match way {
		Undo => { edit: history.past.last() ?? [], history: { ..history, past: history.past.drop_last(1) } }
		Redo => { edit: history.future.last() ?? [], history: { ..history, future: history.future.drop_last(1) } }
	}

	put : History, { way : [Undo, Redo], edit : Edit } -> History
	put = |history, { way, edit }| if edit.is_empty() {
		history
	} else {
		match way {
			Undo => { ..history, future: history.future.append(edit) }
			Redo => { ..history, past: history.past.append(edit) }
		}
	}

	## Keeps what has a place in `after`, a newer copy of `before`. `dropped` has
	## the names of the nodes of the rest, once each. An add or a delete changes
	## which edits before it have a place, so this goes through the edits in the
	## order in which the undos and the redos would.
	reload : History, { before : Editor.Prefab, after : Editor.Prefab } -> { history : History, dropped : List(Str) }
	reload = |{ past, open, future }, { before, after }| {
		undos = in_order(past.append(open).rev(), after)
		# The redos start from the values before the open edit.
		redos = in_order(future.rev(), commands(open).fold(after, Edits.apply))
		all = List.join([past, [open], future]).join()
		name_of = |path| match Editor.resolve(before, path) {
			Ok({ node, .. }) => Ok(node.name)
			Err(NotFound) => match first_ok(
				all,
				|old| match old {
					Deleted({ nodes, .. }) => nodes.find_first(|node| node.path == path).map_ok(|node| node.name)
					_ => Err(NotFound)
				},
			) {
				Ok(found) => Ok(found)
				# A later move can have given the node another Path since.
				Err(NotFound) => before.nodes.find_first(|node| node.path.last() == path.last()).map_ok(|node| node.name)
			}
		}
		kept = undos.kept.rev()
		{
			history: {
				past: kept.drop_last(1).drop_if(|edit| edit.is_empty()),
				open: kept.last() ?? [],
				future: redos.kept.rev().drop_if(|edit| edit.is_empty()),
			},
			# A move gives one node two Paths.
			dropped: paths_of(undos.gone.concat(redos.gone)).keep_oks(name_of).fold([], |names, each| if (names.contains(each)) names else names.append(each)),
		}
	}

	## The same edits after the node `from` left its parent for the top level.
	## `out` gives a node of the old parent the same place there.
	to_top : History, { from : Editor.Node, out : Editor.Node -> Editor.Node } -> History
	to_top = |{ past, open, future }, { from, out }| {
		way = { from: from.path, to: from.path.take_last(1) }
		moved = |old| match old {
			Field({ path, value }) if path == from.path => Field({
				path: way.to,
				value: match value {
					Name(_) | OfKind(_) | Property(_) => value
					Position(pos) => Position(out({ ..from, pos }).pos)
					Rotation(rot) => Rotation(out({ ..from, rot }).rot)
					Scale(scale) => Scale(out({ ..from, scale }).scale)
				},
			})
			Field({ path, value }) => Field({ path: Branch.renamed(path, way), value })
			Added(path) => Added(Branch.renamed(path, way))
			Deleted({ nodes, place }) => Deleted({
				nodes: nodes.map(|node| if (node.path == from.path) { ..out(node), path: way.to } else { ..node, path: Branch.renamed(node.path, way) }),
				place: place_after(place, way),
			})
			Moved({ path, to, place, pose }) => Moved({ path: Branch.renamed(path, way), to: Branch.renamed(to, way), place: place_after(place, way), pose })
		}
		all = |edits| edits.map(|edit| edit.map(moved))
		{ past: all(past), open: open.map(moved), future: all(future) }
	}

	## The first node of each Branch that an edit added.
	added : Edit -> List(Editor.Path)
	added = |edit| edit.keep_oks(
		|old| match old {
			Added(path) => Ok(path)
			_ => Err(NotAdded)
		},
	)

	## What the person did, such as "Move HouseA". It is the same for the undo of
	## an edit and for its redo.
	name : Edit, { prefab : Editor.Prefab, way : [Undo, Redo] } -> [Nothing, Edit(Str)]
	name = |edit, { prefab, way }| {
		act = |old| match old {
			Field({ value, .. }) => match value {
				Name(_) => "Rename"
				Position(_) => "Move"
				Rotation(_) => "Rotate"
				Scale(_) => "Scale"
				OfKind(_) | Property(_) => "Edit"
			}
			Added(_) => if (way == Undo) "Add" else "Delete"
			Deleted(_) => if (way == Undo) "Delete" else "Add"
			Moved(_) => "Reparent"
		}
		is_move = |old| match old {
			Field({ value: Position(_), .. }) => True
			_ => False
		}
		is_turn_or_scale = |old| match old {
			Field({ value: Rotation(_), .. }) | Field({ value: Scale(_), .. }) => True
			_ => False
		}
		branches = edit.drop_if(is_field).map(path_of)
		own = edit.drop_if(|old| is_field(old) and branches.any(|path| path_of(old).starts_with(path)))
		match own {
			[] => Nothing
			[first, ..] => {
				# A turn or a scale around another point than the place of the node moves it too.
				is_part = |old| is_move(old) and own.any(|other| path_of(other) == path_of(old) and is_turn_or_scale(other))
				acts = match own.drop_if(is_part).map(act) {
					[one, .. as rest] if rest.all(|each| each == one) => one
					_ => "Edit"
				}
				paths = paths_of(own)
				nodes = if paths.len() == 1 {
					match first {
						Deleted({ nodes: [node, ..], .. }) => node.name
						_ => Editor.resolve(prefab, path_of(first)).map_ok(|{ node, .. }| node.name) ?? "1 node"
					}
				} else {
					"${paths.len().to_str()} nodes"
				}
				Edit("${acts} ${nodes}")
			}
		}
	}
}

# What is left of each edit when they go back one after the other from `prefab`,
# and what had no place.
in_order : List(History.Edit), Editor.Prefab -> { kept : List(History.Edit), gone : History.Edit }
in_order = |edits, prefab| {
	walked = edits.fold(
		{ prefab, kept: [], gone: [] },
		|walk, edit| {
			done = edit.rev().fold(
				{ prefab: walk.prefab, kept: [], gone: walk.gone },
				|now, old| if has_place(old, now.prefab) {
					{ ..now, prefab: Edits.apply(now.prefab, to_command(old)), kept: now.kept.append(old) }
				} else {
					{ ..now, gone: now.gone.append(old) }
				},
			)
			{ prefab: done.prefab, kept: walk.kept.append(done.kept.rev()), gone: done.gone }
		},
	)
	{ kept: walked.kept, gone: walked.gone }
}

has_place : History.Old, Editor.Prefab -> Bool
has_place = |old, prefab| match old {
	Deleted(branch) => Branch.add(prefab, branch).is_ok()
	Moved(move) => Branch.move(prefab, move).is_ok()
	Field({ path, value }) => match Editor.resolve(prefab, path) {
		Ok({ node, .. }) => match value {
			OfKind(field) => Fields.current(node.kind, field).is_ok()
			Property(property) => Fields.property(node.properties, property).is_ok()
			_ => True
		}
		Err(NotFound) => False
	}
	_ => Editor.resolve(prefab, path_of(old)).is_ok()
}

is_field : History.Old -> Bool
is_field = |old| match old {
	Field(_) => True
	_ => False
}

place_after : Editor.Place, { from : Editor.Path, to : Editor.Path } -> Editor.Place
place_after = |place, way| match place {
	After(path) => After(Branch.renamed(path, way))
	_ => place
}

first_ok : List(a), (a -> Try(b, e)) -> Try(b, [NotFound])
first_ok = |items, read| items.keep_oks(read).first().map_err(|_| NotFound)

# Each Path once, in the order of the edits.
paths_of : History.Edit -> List(Editor.Path)
paths_of = |edit| edit.fold([], |found, old| if (found.contains(path_of(old))) found else found.append(path_of(old)))

path_of : History.Old -> Editor.Path
path_of = |old| match old {
	Field({ path, .. }) | Added(path) | Moved({ path, .. }) => path
	Deleted({ nodes, .. }) => nodes.first().map_ok(|node| node.path) ?? []
}

is_same_field : History.Old, History.Old -> Bool
is_same_field = |a, b| match (a, b) {
	(Field(first), Field(second)) => first.path == second.path and match (first.value, second.value) {
		(Name(_), Name(_)) | (Position(_), Position(_)) | (Rotation(_), Rotation(_)) | (Scale(_), Scale(_)) => True
		(OfKind(one), OfKind(other)) => Fields.is_same(one, other)
		(Property(one), Property(other)) => one.name == other.name
		_ => False
	}
	_ => False
}

to_command : History.Old -> Editor.Command
to_command = |old| match old {
	Field({ path, value }) => match value {
		Name(name) => SetName(path, name)
		Position(pos) => SetPosition(path, pos)
		Rotation(rot) => SetRotation(path, rot)
		Scale(scale) => SetScale(path, scale)
		OfKind(field) => SetField(path, field)
		Property(property) => SetProperty(path, property)
	}
	Added(path) => DeleteNode(path)
	Deleted(branch) => AddNodes(branch)
	Moved(move) => MoveNode(move)
}

# The value now in the field that a Command sets, the Branch that it adds or
# deletes, or the way back of a move. The other Commands change no part of the Prefab, so they have no undo,
# and neither has the scale of a kind without one, nor a field or a property that
# the node does not have.
old_of : Editor.Command, Editor.Prefab -> Try(History.Old, [NoUndo, NotFound])
old_of = |command, prefab| {
	old = |path, read| Editor.resolve(prefab, path).map_ok(|{ node, .. }| Field({ path, value: read(node) }))
	match command {
		SetName(path, _) => old(path, |node| Name(node.name))
		SetPosition(path, _) => old(path, |node| Position(node.pos))
		SetRotation(path, _) => old(path, |node| Rotation(node.rot))
		SetScale(path, _) => match Editor.resolve(prefab, path) {
			Ok({ node, .. }) if Editor.has_scale(node.kind) => Ok(Field({ path, value: Scale(node.scale) }))
			_ => Err(NoUndo)
		}
		SetField(path, field) => {
			{ node, .. } = Editor.resolve(prefab, path)?
			Ok(Field({ path, value: OfKind(Fields.current(node.kind, field)?) }))
		}
		SetProperty(path, property) => {
			{ node, .. } = Editor.resolve(prefab, path)?
			Ok(Field({ path, value: Property(Fields.property(node.properties, property)?) }))
		}
		AddNodes(branch) => match branch.nodes {
			[root, ..] if Branch.add(prefab, branch).is_ok() => Ok(Added(root.path))
			_ => Err(NoUndo)
		}
		DeleteNode(path) => Branch.of(prefab, path).map_ok(|branch| Deleted(branch))
		MoveNode(move) => match Branch.of(prefab, move.path) {
			Ok({ nodes: [{ pos, rot, scale, .. }, ..], place }) if Branch.move(prefab, move).is_ok() => Ok(Moved({ path: Branch.moved_path(move), to: move.path.drop_last(1), place, pose: { pos, rot, scale } }))
			_ => Err(NoUndo)
		}
		Select(_) | SetTheme(_) | OpenPrefab(_) | PlaceAsset(_) => Err(NoUndo)
	}
}
