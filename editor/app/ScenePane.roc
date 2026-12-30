import Nodes
import editor.Editor
import linalg.Quat
import linalg.Vec3
import mesh.Mesh
import pf.Draw
import pf.Light
import pf.Material
import pf.Prefab
import pf.Scene
import pf.Vocabulary exposing [Camera, DebugLine, Manifest, Node]
import ui.Ui

## The Pane between the Tree, the Assets Pane and the right edge. The Scene
## fills the whole window behind the Panes.
ScenePane := [].{
	Window : { width : F32, height : F32 }

	## A place of the pointer, in the pixels of the window.
	At : { x : F32, y : F32 }

	Axes : [Local, World]

	margin : F32
	margin = 20.0

	## The Root from above. A Prefab that is smaller than the wide view gets a
	## nearer camera on the middle of its Draws.
	overview : Manifest, Str -> Camera
	overview = |manifest, name| {
		draws = Prefab.world(manifest, { name, at: Prefab.identity }).keep_oks(
			|placed| match placed.node.kind {
				Draw(_) => Ok(placed.pos)
				_ => Err(Other)
			},
		)
		wide = { target: { x: 0.0, y: 1.0, z: -5.0 }, arm: { x: 6.0, y: 23.0, z: 31.0 } }
		{ target, arm } = match draws {
			[] => wide
			[first, ..] => {
				low = draws.fold(first, |a, b| { x: F32.min(a.x, b.x), y: F32.min(a.y, b.y), z: F32.min(a.z, b.z) })
				high = draws.fold(first, |a, b| { x: F32.max(a.x, b.x), y: F32.max(a.y, b.y), z: F32.max(a.z, b.z) })
				reach = F32.max(high.x - low.x, high.z - low.z) / 2.0
				if reach > 15.0 {
					wide
				} else {
					{ target: Vec3.scale(Vec3.add(low, high), 0.5), arm: Vec3.scale(wide.arm, 0.5 + reach / 30.0) }
				}
			}
		}
		{ ..Scene.empty.camera, target, eye: Vec3.add(target, arm) }
	}

	## A source can keep the coordinates of the Prefab that places it, so aim at
	## its authored box and not at its origin.
	source_view : List(Vocabulary.PrefabNode) -> Camera
	source_view = |nodes| {
		center = nodes.find_first(
			|node| match node.kind {
				Collider(Box(_)) => True
				_ => False
			},
		).map_ok(|node| node.pos) ?? Prefab.identity.pos
		target = { ..center, y: center.y + 1.0 }
		{ ..Scene.empty.camera, target, eye: Vec3.add(target, { x: 10.0, y: 6.0, z: 13.0 }) }
	}

	## Three lines from the node's pivot. `Local` lines turn with the node.
	## They are also the directions of the Move steps.
	axis_lines : Editor.Pose, { theme : Editor.Theme, space : Axes } -> List(DebugLine)
	axis_lines = |pose, { theme, space }| {
		{ axes, .. } = theme
		rot = if (space == Local) pose.rot else Quat.identity
		axis = |dir, color| {
			from: pose.pos,
			to: Vec3.add(pose.pos, Quat.rotate(Vec3.scale(dir, axis_length), rot)),
			color: in_scene(color),
			depth: OnTop,
		}
		[
			axis({ x: 1.0, y: 0.0, z: 0.0 }, axes.x),
			axis({ x: 0.0, y: 1.0, z: 0.0 }, axes.y),
			axis({ x: 0.0, y: 0.0, z: 1.0 }, axes.z),
		]
	}

	## The floor and its lines, one every 4 units. The lines are Draws,
	## since a debug line would cross the see-through leaves above it.
	ground : Editor.Theme -> List(Node)
	ground = |theme| {
		edge = ground_size / 2.0
		floor = Draw({
			..flat(theme.ground),
			id: 1,
			mesh: Mesh.primitive(Plane),
			pos: { x: 0.0, y: -0.04, z: 0.0 },
			scale: { x: ground_size, y: 1.0, z: ground_size },
		})
		(0.U64).to(25).fold(
			[floor],
			|nodes, index| {
				at = index.to_f32() * 4.0 - edge
				line = flat(theme.grid)
				nodes
					.append(Draw({ ..line, id: 100 + index * 2, pos: { x: at, y: -0.03, z: 0.0 }, scale: { x: 0.06, y: 0.01, z: ground_size } }))
					.append(Draw({ ..line, id: 101 + index * 2, pos: { x: 0.0, y: -0.03, z: at }, scale: { x: ground_size, y: 0.01, z: 0.06 } }))
			},
		)
	}

	## The Lights of the Editor, also in the pictures of the Assets Pane.
	lights : List(Node)
	lights = [
		Light(Light.ambient({ r: 0.55, g: 0.60, b: 0.72 })),
		Light(Light.sun({ x: -0.45, y: -0.85, z: -0.35 }, { r: 3.0, g: 2.8, b: 2.5 })),
	]

	## A Draw that shows one colour in any light.
	flat : Ui.Rgba -> Vocabulary.Draw
	flat = |color| {
		..Draw.default,
		mesh: Mesh.primitive(Cube),
		tint: { r: 0.0, g: 0.0, b: 0.0 },
		glow: rgb(in_scene(color)),
		material: { ..Material.default, properties: [Unlit(True)] },
		casts_shadow: False,
	}

	## The colour to give the 3D view so that the Neutral tone map shows
	## `color`. That curve darkens a colour by up to 0.04 at its low end.
	in_scene : Ui.Rgba -> Ui.Rgba
	in_scene = |color| {
		low = color.r.min(color.g).min(color.b)
		lift = if (low < 0.04) 0.4 * low.sqrt() - low else 0.04
		{
			..color,
			r: color.r + lift,
			g: color.g + lift,
			b: color.b + lift,
		}
	}

	rgb : Ui.Rgba -> Vocabulary.Rgb
	rgb = |{ r, g, b, .. }| { r, g, b }
}

axis_length : F32
axis_length = 3.5

ground_size : F32
ground_size = 100.0
