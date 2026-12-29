import Bar
import Groups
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
## fills the whole window, so the camera aims past the other two, whose sizes
## the person can change.
ScenePane := [].{
	Window : { width : F32, height : F32 }

	Axes : [Local, World]

	margin : F32
	margin = 20.0

	## Move a camera made for a whole 16:9 window so that its target sits at
	## the centre of the Scene pane and the same view fits inside it. `left` is
	## the pane's left edge in the window, and `bottom` is its bottom edge.
	frame : Camera, { window : Window, left : F32, bottom : F32 } -> Camera
	frame = |camera, { window, left, bottom }| {
		top = Bar.height + margin
		width = F32.max(window.width - left - margin, 1.0)
		height = F32.max(bottom - top, 1.0)
		arm = Vec3.sub(camera.eye, camera.target)
		grow = F32.max(window.height / height, window.height * 16.0 / 9.0 / width)
		eye_arm = Vec3.scale(arm, grow)
		forward = Vec3.normalize(Vec3.neg(arm))
		right = Vec3.normalize(Vec3.cross(forward, camera.up))
		up = Vec3.cross(right, forward)
		# World units under one pixel at the target.
		unit = 2.0 * Vec3.length(eye_arm) * (camera.fov_y / 2.0).tan() / F32.max(window.height, 1.0)
		shift = Vec3.add(
			Vec3.scale(right, (margin - left) / 2.0 * unit),
			Vec3.scale(up, (top + bottom - window.height) / 2.0 * unit),
		)
		target = Vec3.add(camera.target, shift)
		{ ..camera, target, eye: Vec3.add(target, eye_arm) }
	}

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
	source_view = |nodes| close_up(
		nodes.find_first(
			|node| match node.kind {
				Collider(Box(_)) => True
				_ => False
			},
		).map_ok(|node| node.pos) ?? Prefab.identity.pos,
	)

	## A camera beside a Group, a little above its centre.
	close_up : Vec3.Vec3 -> Camera
	close_up = |center| {
		target = { ..center, y: center.y + 1.0 }
		{
			..Scene.empty.camera,
			target,
			eye: Vec3.add(
				target,
				{
					x: 10.0,
					y: 6.0,
					z: 13.0,
				},
			),
		}
	}

	## Three lines from the Group's pivot. `Local` lines turn with the Group.
	## They are also the directions of the Move steps.
	axis_lines : Groups.Pose, { theme : Editor.Theme, space : Axes } -> List(DebugLine)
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

# Where a world point lands, in pixels from the top left of the window.
project : { camera : Camera, window : ScenePane.Window }, Vec3.Vec3 -> { x : F32, y : F32 }
project = |{ camera, window }, point| {
	forward = Vec3.normalize(Vec3.sub(camera.target, camera.eye))
	right = Vec3.normalize(Vec3.cross(forward, camera.up))
	up = Vec3.cross(right, forward)
	ray = Vec3.sub(point, camera.eye)
	focal = window.height / 2.0 / (camera.fov_y / 2.0).tan() / Vec3.dot(ray, forward)
	{ x: window.width / 2.0 + Vec3.dot(ray, right) * focal, y: window.height / 2.0 - Vec3.dot(ray, up) * focal }
}

## The target lands at the centre of the Scene pane, and a point at the old left
## edge of the window stays right of the Tree, for a narrow and a wide Tree and a
## high and a low Assets Pane.
expect {
	camera = {
		eye: { x: 0.0, y: 0.0, z: 10.0 },
		target: Vec3.zero,
		up: { x: 0.0, y: 1.0, z: 0.0 },
		fov_y: 1.0,
	}
	window = { width: 1440.0, height: 900.0 }
	fits = |{ left, bottom }, { x, y }| {
		framed = ScenePane.frame(camera, { window, left, bottom })
		center = project({ camera: framed, window }, Vec3.zero)
		edge = project({ camera: framed, window }, { x: -9.7, y: 0.0, z: 0.0 })
		(center.x - x).abs() < 0.1 and (center.y - y).abs() < 0.1 and edge.x > left
	}
	fits({ left: 304.0, bottom: 880.0 }, { x: 862.0, y: 472.0 }) and fits({ left: 704.0, bottom: 624.0 }, { x: 1062.0, y: 344.0 })
}
