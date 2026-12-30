import linalg.Quat
import linalg.Vec3
import ui.Ui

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
	Context : { prefab : Prefab, selection : Selection, theme : Theme }

	## A file of the Project, such as `mesh/Barrel`, or a name that a Prefab uses
	## and the Project does not have. `users` are the loaded Prefabs that use it.
	Asset : { name : Str, state : [Present, Open, Missing], users : List(Str) }

	## The UI theme of the Editor. `ui` holds the roles that every interface
	## has. The other roles are only for an Editor:
	##
	## - `logo`: the tint of the logo in the menu bar.
	## - `scene`: the background of the Scene pane. `ground` is its floor and
	##   `grid` the lines on the floor.
	## - `outline`: the line around the selected Group in the Scene pane.
	## - `guide`: the lines that a Mod draws in the Scene pane to help an edit.
	## - `axes`: the x, y and z of a value and of the axis lines.
	## - `nodes`: the mark of each kind of Prefab node in the Tree.
	Theme : {
		ui : Ui.Theme,
		logo : Ui.Rgba,
		scene : Ui.Rgba,
		ground : Ui.Rgba,
		grid : Ui.Rgba,
		outline : Ui.Rgba,
		guide : Ui.Rgba,
		axes : { x : Ui.Rgba, y : Ui.Rgba, z : Ui.Rgba },
		nodes : { group : Ui.Rgba, prefab : Ui.Rgba, draw : Ui.Rgba, collider : Ui.Rgba, other : Ui.Rgba },
	}

	## The stock dark UI theme.
	dark : Theme
	dark = {
		ui: Ui.dark,
		logo: Ui.srgb(0xffffff),
		scene: Ui.srgb(0x0d0e11),
		ground: Ui.srgb(0x17191e),
		grid: Ui.srgb(0x24272e),
		outline: Ui.srgb(0xf5a524),
		guide: Ui.srgb(0xa3a9b6),
		axes: { x: Ui.srgb(0xff7a6b), y: Ui.srgb(0xb6e36a), z: Ui.srgb(0x4da3ff) },
		nodes: {
			group: Ui.srgb(0xf5a524),
			prefab: Ui.srgb(0xf5a524),
			draw: Ui.srgb(0x4da3ff),
			collider: Ui.srgb(0xb6e36a),
			other: Ui.srgb(0xa3a9b6),
		},
	}

	## The stock light UI theme.
	light : Theme
	light = {
		ui: Ui.light,
		logo: Ui.srgb(0x707070),
		scene: Ui.srgb(0xc3cad4),
		ground: Ui.srgb(0xb4bcc8),
		grid: Ui.srgb(0x9fa8b6),
		outline: Ui.srgb(0x1f3fd0),
		guide: Ui.srgb(0x3b414c),
		axes: { x: Ui.srgb(0xb3261e), y: Ui.srgb(0x3a6c0c), z: Ui.srgb(0x1559b0) },
		nodes: {
			group: Ui.srgb(0xb86e00),
			prefab: Ui.srgb(0xb86e00),
			draw: Ui.srgb(0x1559b0),
			collider: Ui.srgb(0x3a6c0c),
			other: Ui.srgb(0x525966),
		},
	}

	## Each of these but `OpenPrefab` sets one value of the Context. `SetTheme`
	## carries the whole UI theme, so every Mod draws with it from the next view
	## on. `OpenPrefab` changes nothing in the Shell: it asks the app to open
	## another Prefab of the Project, which takes a Load.
	Command : [Select(Path), SetName(Path, Str), SetPosition(Path, Vec3.Vec3), SetRotation(Path, Quat.Quat), SetScale(Path, Vec3.Vec3), SetTheme(Theme), OpenPrefab(Str)]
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
