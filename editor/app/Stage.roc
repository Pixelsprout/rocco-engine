import Groups
import Theme
import linalg.Quat
import linalg.Vec3
import mesh.Mesh
import pf.Draw
import pf.Material
import pf.Vocabulary exposing [Camera, DebugLine, Node]

## The part of the window between the docked Tree and the right edge. The
## Scene fills the whole window, so the camera aims past the Tree's column.
Stage := [].{
	Window : { width : F32, height : F32 }

	Axes : [Local, World]

	margin : F32
	margin = 20.0

	left : F32
	left = 304.0

	bar_height : F32
	bar_height = 44.0

	## Move a camera made for a whole 16:9 window so that its target sits at
	## the centre of the Stage and the same view fits inside it.
	frame : Camera, Window -> Camera
	frame = |camera, window| {
		width = F32.max(window.width - left - margin, 1.0)
		height = F32.max(window.height - bar_height - margin * 2.0, 1.0)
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
			Vec3.scale(up, bar_height / 2.0 * unit),
		)
		target = Vec3.add(camera.target, shift)
		{ ..camera, target, eye: Vec3.add(target, eye_arm) }
	}

	## Three lines from the Group's pivot. `Local` lines turn with the Group.
	## They are also the directions of the Move steps.
	axis_lines : Groups.Pose, Axes -> List(DebugLine)
	axis_lines = |pose, space| {
		rot = if (space == Local) pose.rot else Quat.identity
		axis = |dir, color| {
			from: pose.pos,
			to: Vec3.add(pose.pos, Quat.rotate(Vec3.scale(dir, axis_length), rot)),
			color: Theme.in_scene(color),
			depth: OnTop,
		}
		[
			axis({ x: 1.0, y: 0.0, z: 0.0 }, Theme.x),
			axis({ x: 0.0, y: 1.0, z: 0.0 }, Theme.y),
			axis({ x: 0.0, y: 0.0, z: 1.0 }, Theme.z),
		]
	}

	## The dark floor and its lines, one every 4 units. The lines are Draws,
	## since a debug line would cross the see-through leaves above it.
	ground : List(Node)
	ground = {
		edge = ground_size / 2.0
		floor = Draw({
			..flat(Theme.ground),
			id: 1,
			mesh: Mesh.primitive(Plane),
			pos: { x: 0.0, y: -0.04, z: 0.0 },
			scale: { x: ground_size, y: 1.0, z: ground_size },
		})
		(0.U64).to(25).fold(
			[floor],
			|nodes, index| {
				at = index.to_f32() * 4.0 - edge
				line = flat(Theme.ground_line)
				nodes
					.append(Draw({ ..line, id: 100 + index * 2, pos: { x: at, y: -0.03, z: 0.0 }, scale: { x: 0.06, y: 0.01, z: ground_size } }))
					.append(Draw({ ..line, id: 101 + index * 2, pos: { x: 0.0, y: -0.03, z: at }, scale: { x: ground_size, y: 0.01, z: 0.06 } }))
			},
		)
	}

	## A Draw that shows one colour in any light.
	flat : { r : F32, g : F32, b : F32, a : F32 } -> Vocabulary.Draw
	flat = |color| {
		..Draw.default,
		mesh: Mesh.primitive(Cube),
		tint: { r: 0.0, g: 0.0, b: 0.0 },
		glow: Theme.rgb(Theme.in_scene(color)),
		material: { ..Material.default, properties: [Unlit(True)] },
		casts_shadow: False,
	}
}

axis_length : F32
axis_length = 3.5

ground_size : F32
ground_size = 100.0

# Where a world point lands, in pixels from the top left of the window.
project : { camera : Camera, window : Stage.Window }, Vec3.Vec3 -> { x : F32, y : F32 }
project = |{ camera, window }, point| {
	forward = Vec3.normalize(Vec3.sub(camera.target, camera.eye))
	right = Vec3.normalize(Vec3.cross(forward, camera.up))
	up = Vec3.cross(right, forward)
	ray = Vec3.sub(point, camera.eye)
	focal = window.height / 2.0 / (camera.fov_y / 2.0).tan() / Vec3.dot(ray, forward)
	{ x: window.width / 2.0 + Vec3.dot(ray, right) * focal, y: window.height / 2.0 - Vec3.dot(ray, up) * focal }
}

## The target lands at the centre of the Stage of board D, (862, 472), and a
## point at the old left edge of the window stays right of the Tree.
expect {
	camera = {
		eye: { x: 0.0, y: 0.0, z: 10.0 },
		target: Vec3.zero,
		up: { x: 0.0, y: 1.0, z: 0.0 },
		fov_y: 1.0,
	}
	window = { width: 1440.0, height: 900.0 }
	framed = Stage.frame(camera, window)
	center = project({ camera: framed, window }, Vec3.zero)
	edge = project({ camera: framed, window }, { x: -9.7, y: 0.0, z: 0.0 })
	(center.x - 862.0).abs() < 0.1 and (center.y - 472.0).abs() < 0.1 and edge.x > 304.0
}
