import editor.Editor
import linalg.Vec3
import mesh.Mesh
import pf.Draw
import pf.Vocabulary exposing [Node]
import ui.Widget

Placement :: { spacing : F32 }.{
	init : {} -> Editor.Output(Placement, {})
	init = |_| { model: { spacing: 1.0 }, commands: [] }

	step : Placement, { context : Editor.Context, input : List(Widget.Event) } -> Editor.Output(Placement, {})
	step = |model, { context, input }| {
		next = grids.fold(model, |current, grid| if (input.contains(Clicked(grid.id))) { spacing: grid.size } else current)
		commands = match Editor.selected_group(context) {
			Group(group) if input.contains(Clicked(snap_id)) => [SetPosition(group.path, target(group.pos, next.spacing))]
			_ => []
		}
		{ model: next, commands }
	}

	Control : { id : U64, title : Str, state : [Highlighted, Normal] }
	View : { controls : List(Control), nodes : List(Node) }

	view : Placement, Editor.Context -> View
	view = |model, context| {
		spacing = model.spacing
		options = grids.map(
			|grid| {
				id: grid.id,
				title: "Grid ${grid.size.to_str()}",
				state: if (grid.size == spacing) Highlighted else Normal,
			},
		)
		match Editor.selected_group(context) {
			NoSelection => { controls: options, nodes: [] }
			Group(group) => {
				controls: options.append({ id: snap_id, title: "Snap", state: Normal }),
				nodes: guide(target(group.pos, spacing), spacing),
			}
		}
	}
}

grids : List({ id : U64, size : F32 })
grids = [
	{ id: 2, size: 0.5 },
	{ id: 3, size: 1.0 },
	{ id: 4, size: 2.0 },
]

snap_id : U64
snap_id = 5

target : Vec3.Vec3, F32 -> Vec3.Vec3
target = |pos, spacing| {
	nearest = |value| (value + spacing * 0.5).div_floor_by(spacing) * spacing
	{ ..pos, x: nearest(pos.x), z: nearest(pos.z) }
}

# Village Groups are at the root, so their local axes coincide with world axes.
guide : Vec3.Vec3, F32 -> List(Node)
guide = |intersection, spacing| {
	# Keep the XZ guide above the village paving even at ground level.
	# Only the Draws use this height. SetPosition preserves the authored Y.
	center = if (intersection.y < 0.25) { ..intersection, y: 0.25 } else intersection
	base = { ..Draw.default, mesh: Mesh.primitive(Cube), casts_shadow: False }
	line = { ..base, glow: { r: 0.0, g: 1.1, b: 1.5 }, tint: { r: 0.0, g: 0.2, b: 0.3 } }
	length = spacing * 4.0
	var $nodes = [
		Draw({
			..base,
			id: 3,
			pos: center,
			mesh: Mesh.primitive(Sphere),
			tint: {
				r: 1.0,
				g: 0.25,
				b: 0.0,
			},
			scale: Vec3.scale(Vec3.one, 0.42),
			glow: {
				r: 3.0,
				g: 0.55,
				b: 0.0,
			},
		}),
	]
	for offset in [
		-2.0,
		-1.0,
		0.0,
		1.0,
		2.0,
	] {
		delta = offset * spacing
		id = 3 + $nodes.len()
		$nodes = $nodes.append(
			Draw({
				..line,
				id,
				pos: { ..center, x: center.x + delta },
				scale: {
					x: 0.085,
					y: 0.03,
					z: length,
				},
			}),
		)
		$nodes = $nodes.append(
			Draw({
				..line,
				id: id + 1,
				pos: { ..center, z: center.z + delta },
				scale: {
					x: length,
					y: 0.03,
					z: 0.085,
				},
			}),
		)
	}
	$nodes
}

## Missing and stale selections contribute neither edits nor a guide.
expect {
	model = Placement.init({}).model
	prefab = { name: "prefab/village", groups: [] }
	ignored = |selection| {
		context = { prefab, selection }
		model.step({ context, input: [Clicked(snap_id)] }).commands.is_empty() and model.view(context).nodes.is_empty()
	}
	ignored(NoSelection) and ignored(Selected([11]))
}
