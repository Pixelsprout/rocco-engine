import linalg.Quat
import linalg.Vec3

## Facts shared by the Editor Mods and the Commands the Shell understands.
Editor := [].{
	Path : List(U64)
	Selection : [NoSelection, Selected(Path)]

	## The editable Groups of the open Prefab, in authored order.
	Group : {
		path : Path,
		name : Str,
		pos : Vec3.Vec3,
		rot : Quat.Quat,
		scale : Vec3.Vec3,
	}
	Prefab : { name : Str, groups : List(Group) }
	Context : { prefab : Prefab, selection : Selection }

	Command : [Select(Path), SetPosition(Path, Vec3.Vec3), SetRotation(Path, Quat.Quat), SetScale(Path, Vec3.Vec3)]
	Output(model, extra) : {
		model : model,
		commands : List(Command),
		..extra,
	}

	## Resolve the whole Path against this snapshot. The index is only
	## valid in this Prefab and never travels in a Command.
	resolve : Prefab, Path -> Try({ group : Group, index : U64 }, [NotFound])
	resolve = |prefab, path| {
		index = prefab.groups.find_first_index(|group| group.path == path)?
		group = prefab.groups.get(index) ?? crash "Editor.resolve: invalid Group index"
		Ok({ group, index })
	}

	## A stale selection has no local transform to display.
	selected_group : Context -> [NoSelection, Group(Group)]
	selected_group = |context| match context.selection {
		NoSelection => NoSelection
		Selected(path) => match resolve(context.prefab, path) {
			Ok(found) => Group(found.group)
			Err(NotFound) => NoSelection
		}
	}
}
