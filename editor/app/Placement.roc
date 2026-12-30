import Nodes
import PanelId
import ScenePane
import editor.Editor
import linalg.Vec3
import mesh.Mesh
import pf.Vocabulary exposing [DebugLine, Node]
import ui.Widget

Placement :: { spacing : F32 }.{

	## The id of the ball that shows where Snap puts the node.
	ball : U64
	ball = 3

	init : {} -> Editor.Output(Placement, {})
	init = |_| { model: { spacing: 1.0 }, commands: [] }

	step : Placement, { context : Editor.Context, input : List(Widget.Event) } -> Editor.Output(Placement, {})
	step = |model, { context, input }| {
		next = grids.fold(model, |current, each| if (input.contains(Clicked(each.id))) { spacing: each.size } else current)
		commands = match Editor.selected_node(context) {
			Ok(node) if input.contains(Clicked(PanelId.snap)) => [SetPosition(node.path, target(node.pos, next.spacing))]
			_ => []
		}
		{ model: next, commands }
	}

	## The grid of the guide, of Snap and of a snapped Handle.
	grid : Placement -> F32
	grid = |{ spacing }| spacing

	Control : { id : U64, title : Str, state : [Highlighted, Normal] }
	View : { grids : List(Control), snap : [NoSnap, Snap(Control)], nodes : List(Node), lines : List(DebugLine) }

	view : Placement, Editor.Context -> View
	view = |model, context| {
		spacing = model.spacing
		options = grids.map(
			|each| {
				id: each.id,
				title: "Grid ${each.size.to_str()}",
				state: if (each.size == spacing) Highlighted else Normal,
			},
		)
		match Editor.selected_node(context) {
			Err(NotOne) => { grids: options, snap: NoSnap, nodes: [], lines: [] }
			Ok(node) => {
				# The grid is the one of the parent, which can have its own Pose.
				parent = Nodes.world(context.prefab, node.path.drop_last(1))
				center = target(node.pos, spacing)
				# Keep the marker and the grid above paving at ground level. Only they use
				# this height. SetPosition preserves the authored Y.
				at = |point| {
					there = Nodes.out(parent, point)
					{ ..there, y: there.y + F32.max(0.25 - Nodes.out(parent, center).y, 0.0) }
				}
				{
					grids: options,
					snap: Snap({ id: PanelId.snap, title: "Snap ${spacing.to_str()}", state: Normal }),
					nodes: [marker(context.theme, at(center))],
					lines: grid_lines(context.theme, { center, spacing, at }),
				}
			}
		}
	}
}

grids : List({ id : U64, size : F32 })
grids = [
	{ id: PanelId.grids.half, size: 0.5 },
	{ id: PanelId.grids.one, size: 1.0 },
	{ id: PanelId.grids.two, size: 2.0 },
]

target : Vec3.Vec3, F32 -> Vec3.Vec3
target = |pos, spacing| {
	nearest = |value| (value + spacing * 0.5).div_floor_by(spacing) * spacing
	{ ..pos, x: nearest(pos.x), z: nearest(pos.z) }
}

marker : Editor.Theme, Vec3.Vec3 -> Node
marker = |theme, pos| Draw({
	..ScenePane.flat(theme.ui.accent),
	id: Placement.ball,
	pos,
	mesh: Mesh.primitive(Sphere),
	scale: Vec3.scale(Vec3.one, 0.42),
})

# `at` takes a point of the parent's space to the place where the guide draws it.
grid_lines : Editor.Theme, { center : Vec3.Vec3, spacing : F32, at : Vec3.Vec3 -> Vec3.Vec3 } -> List(DebugLine)
grid_lines = |theme, { center, spacing, at }| {
	reach = spacing * 2.0
	line = |from, to| { from: at(from), to: at(to), color: ScenePane.in_scene(theme.guide), depth: Tested }
	[
		-2.0,
		-1.0,
		0.0,
		1.0,
		2.0,
	].join_map(
		|offset| {
			x = center.x + offset * spacing
			z = center.z + offset * spacing
			[
				line({ ..center, x, z: center.z - reach }, { ..center, x, z: center.z + reach }),
				line({ ..center, z, x: center.x - reach }, { ..center, z, x: center.x + reach }),
			]
		},
	)
}

## Missing and stale selections contribute neither edits nor a guide.
expect {
	model = Placement.init({}).model
	prefab = { name: "prefab/village", nodes: [] }
	ignored = |selection| {
		context = { prefab, selection, theme: Editor.dark }
		model.step({ context, input: [Clicked(PanelId.snap)] }).commands.is_empty() and model.view(context).nodes.is_empty()
	}
	ignored([]) and ignored([[11]])
}
