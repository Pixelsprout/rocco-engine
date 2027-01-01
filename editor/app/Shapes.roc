import linalg.Quat
import linalg.Vec3
import editor.Editor
import pf.Collider
import pf.Vocabulary exposing [DebugLine, Rgba]

## The lines of a node that has a size and draws nothing: a Collider, and the
## range of a Point Light or a Speaker.
Shapes := [].{

	Shape : [Box(Vec3.Vec3), Sphere(F32), Capsule({ radius : F32, half_height : F32 })]

	## What the host makes of an authored Collider at a world Pose. Keep in step with
	## prefab_build_asset in engine/prefab_expand.odin.
	collider : Shape, Editor.Pose -> Vocabulary.Collider
	collider = |shape, { pos, rot, scale }| match shape {
		Box(half) => Collider.box(0, pos, rot, Vec3.mul(half, scale))
		Sphere(radius) => { id: 0, pos, rot, shape: Sphere(radius * scale.x.max(scale.y).max(scale.z)) }
		Capsule({ radius, half_height }) => Collider.capsule(0, pos, rot, radius * scale.x.max(scale.z), half_height * scale.y)
	}

	## No lines for a kind without a size. A scale does not change a range.
	lines : Editor.Kind, { pose : Editor.Pose, color : Rgba } -> List(DebugLine)
	lines = |kind, { pose, color }| {
		found = match kind {
			Collider(shape) => edges(collider(shape, pose))
			Light(Point({ range, .. })) => sphere({ center: pose.pos, rot: Quat.identity, radius: range })
			Speaker({ range, .. }) => sphere({ center: pose.pos, rot: Quat.identity, radius: range })
			_ => []
		}
		found.map(|{ from, to }| { from, to, color, depth: OnTop })
	}
}

Edge : { from : Vec3.Vec3, to : Vec3.Vec3 }

# The same lines as debug_collider_push in engine/debug_draw.odin.
edges : Vocabulary.Collider -> List(Edge)
edges = |{ pos, rot, shape, .. }| {
	along = |dir| Quat.rotate(dir, rot)
	match shape {
		Box(half) => {
			{ x, y, z } = { x: along({ ..Vec3.zero, x: half.x }), y: along({ ..Vec3.zero, y: half.y }), z: along({ ..Vec3.zero, z: half.z }) }
			[(x, y, z), (y, z, x), (z, x, y)].join_map(
				|(axis, u, v)| [(-1.0, -1.0), (-1.0, 1.0), (1.0, -1.0), (1.0, 1.0)].map(
					|(a, b)| {
						middle = Vec3.add(pos, Vec3.add(Vec3.scale(u, a), Vec3.scale(v, b)))
						{ from: Vec3.sub(middle, axis), to: Vec3.add(middle, axis) }
					},
				),
			)
		}
		Sphere(radius) => sphere({ center: pos, rot, radius })
		Capsule({ radius, half_height }) => {
			{ x, y, z } = { x: along({ ..Vec3.zero, x: radius }), y: along({ ..Vec3.zero, y: radius }), z: along({ ..Vec3.zero, z: radius }) }
			half = along({ ..Vec3.zero, y: half_height })
			ends = [-1.0, 1.0].join_map(
				|side| {
					center = Vec3.add(pos, Vec3.scale(half, side))
					top = Vec3.scale(y, side)
					List.join([
						arc({ center, u: x, v: z, count: circle }),
						arc({ center, u: x, v: top, count: circle // 2 }),
						arc({ center, u: z, v: top, count: circle // 2 }),
					])
				},
			)
			sides = [x, Vec3.scale(x, -1.0), z, Vec3.scale(z, -1.0)].map(
				|out| {
					middle = Vec3.add(pos, out)
					{ from: Vec3.sub(middle, half), to: Vec3.add(middle, half) }
				},
			)
			ends.concat(sides)
		}
	}
}

sphere : { center : Vec3.Vec3, rot : Quat.Quat, radius : F32 } -> List(Edge)
sphere = |{ center, rot, radius }| {
	x = Quat.rotate({ ..Vec3.zero, x: radius }, rot)
	y = Quat.rotate({ ..Vec3.zero, y: radius }, rot)
	z = Quat.rotate({ ..Vec3.zero, z: radius }, rot)
	[(x, y), (y, z), (z, x)].join_map(|(u, v)| arc({ center, u, v, count: circle }))
}

# The lines of a whole circle.
circle : U64
circle = 24

# Starts at center + u and turns through v.
arc : { center : Vec3.Vec3, u : Vec3.Vec3, v : Vec3.Vec3, count : U64 } -> List(Edge)
arc = |{ center, u, v, count }| {
	point = |index| {
		turn = index.to_f32() * 2.0 * 3.1415927 / circle.to_f32()
		Vec3.add(center, Vec3.add(Vec3.scale(u, turn.cos()), Vec3.scale(v, turn.sin())))
	}
	List.from_iter((0.U64).to(count - 1)).map(|index| { from: point(index), to: point(index + 1) })
}

white : Rgba
white = { r: 1.0, g: 1.0, b: 1.0, a: 1.0 }

quarter : Quat.Quat
quarter = Quat.from_yaw(3.1415927 / 2.0)

pose : Editor.Pose
pose = { pos: { x: 1.0, y: 2.0, z: 3.0 }, rot: quarter, scale: { x: 2.0, y: 1.0, z: 1.0 } }

is_near : F32, F32 -> Bool
is_near = |a, b| (a - b).abs() < 0.001

## A box has 12 lines. It takes the scale and then the turn, so its long side is along Z.
expect {
	found = Shapes.lines(Collider(Box({ x: 1.0, y: 0.5, z: 0.25 })), { pose, color: white })
	corners = found.join_map(|{ from, to, .. }| [from, to]).map(|point| Vec3.sub(point, pose.pos))
	(found.len(), corners.all(|{ x, y, z }| is_near(x.abs(), 0.25) and is_near(y.abs(), 0.5) and is_near(z.abs(), 2.0))) == (12, True)
}

## Each point of a sphere is at its radius, with the largest part of the scale. A range takes no scale.
expect {
	far = |kind| Shapes.lines(kind, { pose, color: white }).join_map(|{ from, to, .. }| [from, to]).map(|point| Vec3.length(Vec3.sub(point, pose.pos)))
	light = Light(Point({ pos: Vec3.zero, color: { r: 1.0, g: 1.0, b: 1.0 }, range: 6.0 }))
	speaker = Speaker({ sound: "sound/creak", gain: 1.0, pitch: 1.0, range: 8.0, repeat: Loop })
	[(Collider(Sphere(0.5)), 1.0), (light, 6.0), (speaker, 8.0)].map(|(kind, radius)| (far(kind).len(), far(kind).all(|each| is_near(each, radius)))) == List.repeat((144, True), 3)
}

## Each point of a capsule is at its radius from the line between its two middles.
expect {
	found = Shapes.lines(Collider(Capsule({ radius: 0.5, half_height: 1.5 })), { pose, color: white })
	off = found.join_map(|{ from, to, .. }| [from, to]).map(
		|point| {
			{ x, y, z } = Vec3.sub(point, pose.pos)
			Vec3.length({ x, y: y - y.min(1.5).max(-1.5), z })
		},
	)
	(found.len(), off.all(|each| is_near(each, 1.0))) == (100, True)
}

## The other kinds have no lines.
expect [Group, Marker, Light(Ambient({ r: 1.0, g: 1.0, b: 1.0 }))].map(|kind| Shapes.lines(kind, { pose, color: white })) == [[], [], []]
