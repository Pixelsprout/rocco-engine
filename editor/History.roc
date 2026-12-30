import Editor
import linalg.Quat
import linalg.Vec3

## The edits of the open Prefab that a person can take back and make again.
## An edit costs one Path and one old value for each field that it changed.
## `open` is the edit of a gesture that can go on.
History :: { past : List(Edit), open : Edit, future : List(Edit) }.{

	## One field of one node and the value that goes back into it.
	Old : { path : Editor.Path, value : [Name(Str), Position(Vec3.Vec3), Rotation(Quat.Quat), Scale(Vec3.Vec3)] }

	## What one undo takes back.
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

	## Two writes to one field are one change, from the first old value.
	merge : Edit, Edit -> Edit
	merge = |edit, later| edit.concat(later.drop_if(|old| edit.any(|first| is_same_field(first, old))))

	## The Commands that put the values of an edit back.
	commands : Edit -> List(Editor.Command)
	commands = |edit| edit.map(to_command)

	## Adds to the open edit. Nothing is left to redo after it.
	record : History, Edit -> History
	record = |history, edit| if (edit.is_empty()) history else { ..history, open: merge(history.open, edit), future: [] }

	## Ends the open edit. It leaves nothing to undo if `prefab` still has all
	## its old values, such as after a drag that came back.
	close : History, Editor.Prefab -> History
	close = |{ past, open, future }, prefab| {
		changed = open.drop_if(|old| replaced_by(to_command(old), prefab).is_empty())
		{ past: if (changed.is_empty()) past else past.append(changed), open: [], future }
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

	## Drops what the nodes that `prefab` does not have would get back.
	reload : History, Editor.Prefab -> { history : History, gone : List(Editor.Path) }
	reload = |{ past, open, future }, prefab| {
		is_gone = |{ path, .. }| Editor.resolve(prefab, path).is_err()
		keep = |edit| edit.drop_if(is_gone)
		keep_all = |edits| edits.map(keep).drop_if(|edit| edit.is_empty())
		{
			history: { past: keep_all(past), open: keep(open), future: keep_all(future) },
			gone: paths_of(List.join([past.join(), open, future.join()]).keep_if(is_gone)),
		}
	}

	## What the person did, such as "Move HouseA".
	name : Edit, Editor.Prefab -> [Nothing, Edit(Str)]
	name = |edit, prefab| {
		act = |{ value, .. }| match value {
			Name(_) => "Rename"
			Position(_) => "Move"
			Rotation(_) => "Rotate"
			Scale(_) => "Scale"
		}
		match edit {
			[] => Nothing
			[first, ..] => {
				# A turn or a scale around another point than the place of the node moves it too.
				is_part = |old| act(old) == "Move" and edit.any(|other| other.path == old.path and ["Rotate", "Scale"].contains(act(other)))
				acts = match edit.drop_if(is_part).map(act) {
					[one, .. as rest] if rest.all(|each| each == one) => one
					_ => "Edit"
				}
				paths = paths_of(edit)
				nodes = match Editor.resolve(prefab, first.path) {
					Ok({ node, .. }) if paths.len() == 1 => node.name
					_ => "${paths.len().to_str()} nodes"
				}
				Edit("${acts} ${nodes}")
			}
		}
	}
}

# Each Path once, in the order of the edits.
paths_of : History.Edit -> List(Editor.Path)
paths_of = |edit| edit.fold([], |found, { path, .. }| if (found.contains(path)) found else found.append(path))

is_same_field : History.Old, History.Old -> Bool
is_same_field = |a, b| a.path == b.path and match (a.value, b.value) {
	(Name(_), Name(_)) | (Position(_), Position(_)) | (Rotation(_), Rotation(_)) | (Scale(_), Scale(_)) => True
	_ => False
}

to_command : History.Old -> Editor.Command
to_command = |{ path, value }| match value {
	Name(name) => SetName(path, name)
	Position(pos) => SetPosition(path, pos)
	Rotation(rot) => SetRotation(path, rot)
	Scale(scale) => SetScale(path, scale)
}

# The value now in the field that a Command sets. The other Commands change no
# part of the Prefab, so they have no undo, and neither has the scale of a kind
# without one.
old_of : Editor.Command, Editor.Prefab -> Try(History.Old, [NoUndo, NotFound])
old_of = |command, prefab| {
	old = |path, read| Editor.resolve(prefab, path).map_ok(|{ node, .. }| { path, value: read(node) })
	match command {
		SetName(path, _) => old(path, |node| Name(node.name))
		SetPosition(path, _) => old(path, |node| Position(node.pos))
		SetRotation(path, _) => old(path, |node| Rotation(node.rot))
		SetScale(path, _) => match Editor.resolve(prefab, path) {
			Ok({ node, .. }) if Editor.has_scale(node.kind) => Ok({ path, value: Scale(node.scale) })
			_ => Err(NoUndo)
		}
		Select(_) | SetTheme(_) | OpenPrefab(_) => Err(NoUndo)
	}
}
