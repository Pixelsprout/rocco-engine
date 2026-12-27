import linalg.Quat
import linalg.Vec3

## Facts shared by the Editor Mods and the Commands the Shell understands.
Editor := [].{
	Path : List(U64)
	Selection : [NoSelection, Selected(Path)]

	## The editable Groups of the open Prefab, in authored order.
	Group : { path : Path, name : Str, pos : Vec3.Vec3, rot : Quat.Quat, scale : Vec3.Vec3 }
	Prefab : { name : Str, groups : List(Group) }
	Context : { prefab : Prefab, selection : Selection }

	Command : [Select(Path), SetPosition(Path, Vec3.Vec3)]

	## Report the selection each Mod saw alongside its Commands. This lasts
	## one step. The Context remains the only source of selection for view.
	Output(model) : { model : model, observed : Selection, commands : List(Command) }

	selected_group : Context -> [NoSelection, Group(Group)]
	selected_group = |context| match context.selection {
		NoSelection => NoSelection
		Selected(path) => match context.prefab.groups.find_first(|group| group.path == path) {
			Ok(group) => Group(group)
			Err(_) => NoSelection
		}
	}
}
