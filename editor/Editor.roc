import linalg.Quat
import linalg.Vec3
import ui.Ui

## Facts shared by the Editor Mods and the Commands the Shell understands.
Editor := [].{
	Path : List(U64)

	## The selected nodes, each one once. The person selects one at a time, but a
	## Mod must not count on that. An empty list is no selection.
	Selection : List(Path)

	## One node of the open Prefab. It has the shape of
	## `Vocabulary.PrefabNode`, so an app gives the nodes of a Manifest as they
	## are. `pos`, `rot` and `scale` are local to the parent node.
	Node : {
		path : Path,
		name : Str,
		tags : List(Str),
		properties : List(NamedProperty),
		pos : Vec3.Vec3,
		rot : Quat.Quat,
		scale : Vec3.Vec3,
		kind : Kind,
	}
	Property : [Bool(Bool), I64(I64), F32(F32), Str(Str), Vec3(Vec3.Vec3), Rgba(Rgba), Asset(Str)]
	NamedProperty : { name : Str, value : Property }
	Kind : [
		Scatter({ scatter : Str, tint : Rgb, glow : Rgb, casts_shadow : Bool }),
		Group,
		Draw({ mesh : Str, tint : Rgb, glow : Rgb, casts_shadow : Bool }),
		Light([Ambient(Rgb), Directional({ dir : Vec3.Vec3, color : Rgb, shadow : Bool }), Point({ pos : Vec3.Vec3, color : Rgb, range : F32 })]),
		Collider([Box(Vec3.Vec3), Sphere(F32), Capsule({ radius : F32, half_height : F32 })]),
		Speaker({ sound : Str, gain : F32, pitch : F32, range : F32, repeat : [Loop, Once] }),
		Prefab(Str),
		Marker,
	]
	Rgb : { r : F32, g : F32, b : F32 }

	## One field of a kind with a value, as `Vocabulary.PrefabField`. The module
	## `Fields` says which kind has which.
	Field : [CastsShadow(Bool), Color(Rgb), Gain(F32), HalfHeight(F32), HalfSize(Vec3.Vec3), Radius(F32), Range(F32), Sound(Str), Tint(Rgb)]
	Rgba : { r : F32, g : F32, b : F32, a : F32 }

	## Every node of the open Prefab, depth-first and in authored order, so a
	## parent comes before its children. What is inside a nested Prefab is not
	## in the list.
	Prefab : { name : Str, nodes : List(Node) }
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
	## - `outline`: the line around the selected node in the Scene pane.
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

	## A node with all the nodes under it, depth-first, so the node itself is the
	## first. `place` is its place among the nodes with the same parent, and the
	## Path of the first node gives the parent.
	Branch : { nodes : List(Node), place : Place }
	Place : [First, Last, After(Path)]

	Pose : { pos : Vec3.Vec3, rot : Quat.Quat, scale : Vec3.Vec3 }

	## A node that goes to another parent with all that is in it. `to` is that
	## parent, and an empty Path is the top level. `place` is among the nodes
	## there, and `pose` is the Pose of the node there.
	Move : { path : Path, to : Path, place : Place, pose : Pose }

	## Each of these but the last two changes the Context.
	##
	## - `Select`: these nodes and no others. An empty list selects nothing. If
	##   one of the Paths is gone, the selection stays as it is.
	## - `SetName`, `SetPosition`, `SetRotation`: one value of a node of any kind.
	## - `SetScale`: only for a kind that `has_scale`. The others have no scale, so
	##   it changes nothing there.
	## - `SetField`: one field of the kind. It changes nothing in a kind without it.
	## - `SetProperty`: the value of a game property. It changes nothing if the node
	##   has no property with this name and this type.
	## - `SetTheme`: the whole UI theme, so every Mod draws with it from the next
	##   view on.
	## - `AddNodes`: a Branch with new ids. It changes nothing if a node has the
	##   Path of the first one already, or if the parent is no Group.
	## - `DeleteNode`: the node with all that is in it.
	## - `MoveNode`: gives the node, and all that is in it, a new Path. A selected
	##   one stays selected. It changes nothing if the new parent is no Group, or if
	##   it is the node itself or in the node.
	## - `OpenPrefab`: changes nothing in the Shell. It asks the app to open
	##   another Prefab of the Project, which takes a Load.
	## - `PlaceAsset`: changes nothing in the Shell. It asks the app to add a mesh
	##   or a Prefab in the middle of the view, which can take a Load too.
	Command : [Select(Selection), SetName(Path, Str), SetPosition(Path, Vec3.Vec3), SetRotation(Path, Quat.Quat), SetScale(Path, Vec3.Vec3), SetField(Path, Field), SetProperty(Path, NamedProperty), SetTheme(Theme), AddNodes(Branch), DeleteNode(Path), MoveNode(Move), OpenPrefab(Str), PlaceAsset(Str)]
	Output(model, extra) : {
		model : model,
		commands : List(Command),
		..extra,
	}

	## Resolve the whole Path against this snapshot. The index is only
	## valid in this Prefab and never travels in a Command.
	resolve : Prefab, Path -> Try({ node : Node, index : U64 }, [NotFound])
	resolve = |prefab, path| {
		index = prefab.nodes.find_first_index(|node| node.path == path)?
		node = prefab.nodes.get(index) ?? crash "Editor.resolve: invalid node index"
		Ok({ node, index })
	}

	## The selected node, for a Mod that shows or edits one at a time. It is
	## `NotOne` with no selection, with more than one and with a stale one.
	selected_node : Context -> Try(Node, [NotOne])
	selected_node = |context| match context.selection {
		[path] => match resolve(context.prefab, path) {
			Ok({ node, .. }) => Ok(node)
			Err(NotFound) => Err(NotOne)
		}
		_ => Err(NotOne)
	}

	## True for a kind that uses its scale. A scale of any other kind has no
	## place in the file.
	has_scale : Kind -> Bool
	has_scale = |kind| match kind {
		Draw(_) | Group | Prefab(_) => True
		_ => False
	}

	## The word for a kind, as the interface shows it.
	kind_name : Kind -> Str
	kind_name = |kind| match kind {
		Scatter(_) => "Scatter"
		Group => "Group"
		Draw(_) => "Draw"
		Light(_) => "Light"
		Collider(_) => "Collider"
		Speaker(_) => "Speaker"
		Prefab(_) => "Prefab"
		Marker => "Marker"
	}
}
