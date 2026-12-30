import editor.Editor
import linalg.Quat
import linalg.Vec3
import pf.Prefab
import pf.Vocabulary exposing [Manifest]

## What the app reads from the nodes of the open Prefab and from the Prefabs
## that they place.
Nodes := [].{

	## A Prefab that a node of the open one places. `path` is the first such node.
	Source : { path : Editor.Path, name : Str }

	## What a node holds, itself included, in the node's own space. A move or a turn
	## of the node changes none of it. A scale can change `center`, because the host
	## gives each Draw a scale along its own axes and never a shear.
	##
	## - `center`: the middle of what the node draws. A node that draws nothing has
	##   the middle of its first Box Collider, or else its own place.
	## - `reach`: how far what it draws goes from there.
	## - `box`: the full sizes of its first Box Collider.
	Facts : {
		path : Editor.Path,
		source : [NoSource, Source(Str)],
		draws : U64,
		box : [NoBox, Box(Vec3.Vec3)],
		center : Vec3.Vec3,
		reach : F32,
	}

	## Every node with its edits, through each nested Prefab, in the space of the
	## open Prefab.
	placed : Manifest, Editor.Prefab -> List(Prefab.Placed)
	placed = |manifest, { name, nodes }| {
		document = manifest.map(|entry| if (entry.name == name) { ..entry, content: Prefab(nodes) } else entry)
		Prefab.world(document, { name, at: Prefab.identity })
	}

	facts : Manifest, { prefab : Editor.Prefab, node : Editor.Node } -> Facts
	facts = |manifest, { prefab, node: { path, kind, .. } }| {
		pose = world(prefab, path)
		inside = placed(manifest, prefab).keep_if(|each| each.path.starts_with(path))
		draws = inside.keep_oks(
			|each| match each.node.kind {
				Draw({ mesh, .. }) => Ok(span_in(pose, { placed: each, bounds: bounds_of(manifest, mesh) }))
				_ => Err(Other)
			},
		)
		boxes = inside.keep_oks(
			|each| match each.node.kind {
				Collider(Box(half)) => Ok({ span: span_in(pose, { placed: each, bounds: { min: Vec3.neg(half), max: half } }), size: Vec3.scale(Vec3.mul(half, each.scale), 2.0) })
				_ => Err(Other)
			},
		)
		shown = if (draws.is_empty()) boxes.take_first(1).map(|{ span, .. }| span) else draws
		{ middle, reach } = match shown {
			[] => { middle: Vec3.zero, reach: least_reach }
			[first, .. as others] => {
				{ min, max } = others.fold(first, |a, b| { min: each_axis((a.min, b.min), F32.min), max: each_axis((a.max, b.max), F32.max) })
				{ middle: Vec3.scale(Vec3.add(min, max), 0.5), reach: Vec3.length(Vec3.sub(max, min)) / 2.0 }
			}
		}
		children = prefab.nodes.keep_if(|node| node.path.len() == path.len() + 1 and node.path.starts_with(path))
		{
			path,
			source: match [kind].concat(children.map(|node| node.kind)).keep_oks(prefab_name) {
				[name, ..] => Source(name)
				[] => NoSource
			},
			draws: draws.len(),
			box: match boxes {
				[{ size, .. }] => Box(divide(size, pose.scale))
				_ => NoBox
			},
			center: divide(middle, pose.scale),
			reach: reach / largest(pose.scale),
		}
	}

	## The Prefabs that the open one places, each one once.
	sources : Editor.Prefab -> List(Source)
	sources = |prefab| prefab.nodes.fold(
		[],
		|found, { path, kind, .. }| match prefab_name(kind) {
			Ok(name) if !found.any(|source| source.name == name) => found.append({ path, name })
			_ => found
		},
	)

	## The Pose of a node in the open Prefab's space, through its parents.
	world : Editor.Prefab, Editor.Path -> Editor.Pose
	world = |prefab, path| {
		var $pose = Prefab.identity
		for depth in (1.U64).to(path.len()) {
			match Editor.resolve(prefab, path.sublist({ start: 0, len: depth })) {
				Ok({ node, .. }) => {
					$pose = within($pose, { pos: node.pos, rot: node.rot, scale: node.scale })
				}
				Err(NotFound) => {}
			}
		}
		$pose
	}

	## The Pose of a node with the local Pose `inner` in a parent with the Pose
	## `outer`. Keep in step with `compose` in platform/Prefab.roc.
	within : Editor.Pose, Editor.Pose -> Editor.Pose
	within = |outer, inner| {
		{ pos: out(outer, inner.pos), rot: Quat.mul(outer.rot, inner.rot), scale: Vec3.mul(inner.scale, lengths(stretched(outer.scale, inner.rot))) }
	}

	## The local Pose that puts a node at `world` in a parent with the Pose `outer`,
	## so `within` gives `world` back. `old` is the local Pose of the node now. A
	## number that is as good as the old one or as a round one becomes that one, so a
	## move adds no noise to the file.
	##
	## A node `Slants` if the parent stretches it along other axes than its own. No
	## scale can say that. The host then draws it with a scale along its own axes,
	## which is only near, and each later turn of the node changes its shape. A parent
	## with a scale of 0 is `Flat` and has no place for the node.
	under : Editor.Pose, { world : Editor.Pose, old : Editor.Pose } -> Try({ pose : Editor.Pose, shape : [Straight, Slants] }, [Flat])
	under = |outer, { world: there, old }| {
		if [outer.scale.x, outer.scale.y, outer.scale.z].any(|part| part.abs() < 0.000001) {
			return Err(Flat)
		}
		rot = Quat.mul(Quat.conjugate(outer.rot), there.rot)
		sides = stretched(outer.scale, rot)
		pos = Nodes.into(outer, there.pos)
		scale = divide(there.scale, lengths(sides))
		slant = |a, b| (Vec3.dot(a, b) / (Vec3.length(a) * Vec3.length(b))).abs()
		tidy = |new, kept| each_axis((new, kept), tidied)
		Ok({
			pose: {
				pos: tidy(pos, old.pos),
				rot: { x: tidied(rot.x, old.rot.x), y: tidied(rot.y, old.rot.y), z: tidied(rot.z, old.rot.z), w: tidied(rot.w, old.rot.w) },
				scale: tidy(scale, old.scale),
			},
			shape: if ([slant(sides.x, sides.y), slant(sides.y, sides.z), slant(sides.z, sides.x)].any(|part| part > 0.001)) Slants else Straight,
		})
	}

	## The sphere around what a node draws, in the open Prefab's space.
	sphere : Editor.Pose, Facts -> { center : Vec3.Vec3, reach : F32 }
	sphere = |pose, { center, reach, .. }| { center: Nodes.out(pose, center), reach: reach * largest(pose.scale) }

	## A point of the space around `pose` to the space of it.
	into : Editor.Pose, Vec3.Vec3 -> Vec3.Vec3
	into = |pose, point| divide(Quat.rotate(Vec3.sub(point, pose.pos), Quat.conjugate(pose.rot)), pose.scale)

	## A point in the space of `pose` to the space around it.
	out : Editor.Pose, Vec3.Vec3 -> Vec3.Vec3
	out = |pose, point| Vec3.add(pose.pos, Quat.rotate(Vec3.mul(point, pose.scale), pose.rot))
}

# The axes of a node with the turn `rot`, after a parent stretched them.
stretched : Vec3.Vec3, Quat.Quat -> { x : Vec3.Vec3, y : Vec3.Vec3, z : Vec3.Vec3 }
stretched = |scale, rot| {
	side = |axis| Vec3.mul(scale, Quat.rotate(axis, rot))
	{ x: side({ x: 1.0, y: 0.0, z: 0.0 }), y: side({ x: 0.0, y: 1.0, z: 0.0 }), z: side({ x: 0.0, y: 0.0, z: 1.0 }) }
}

lengths : { x : Vec3.Vec3, y : Vec3.Vec3, z : Vec3.Vec3 } -> Vec3.Vec3
lengths = |{ x, y, z }| { x: Vec3.length(x), y: Vec3.length(y), z: Vec3.length(z) }

# The old value or a value with four decimals, if one of them is within the rounding
# of an F32.
tidied : F32, F32 -> F32
tidied = |value, old| {
	round = (value * 10000.0 + 0.5).div_floor_by(1.0) / 10000.0
	is_same = |other| (value - other).abs() <= 0.000001 * value.abs().max(1.0)
	if (is_same(old)) old else if (is_same(round)) round else value
}

Span : { min : Vec3.Vec3, max : Vec3.Vec3 }

# The host draws a cube for a mesh that did not load.
bounds_of : Manifest, Str -> Span
bounds_of = |manifest, mesh| match manifest.find_first(|entry| entry.name == mesh and entry.id != 0) {
	Ok({ bounds, .. }) => bounds
	Err(NotFound) => { min: Vec3.scale(Vec3.one, -0.5), max: Vec3.scale(Vec3.one, 0.5) }
}

# The box around a mesh or a Collider, from the place of `pose` and along its axes.
# It has the sizes that the Scene shows.
span_in : Editor.Pose, { placed : Prefab.Placed, bounds : Span } -> Span
span_in = |pose, { placed: { pos, rot, scale, .. }, bounds: { min, max } }| {
	back = Quat.conjugate(pose.rot)
	turn = Quat.mul(back, rot)
	middle = Vec3.add(
		Quat.rotate(Vec3.sub(pos, pose.pos), back),
		Quat.rotate(Vec3.mul(Vec3.scale(Vec3.add(min, max), 0.5), scale), turn),
	)
	half = Vec3.mul(Vec3.scale(Vec3.sub(max, min), 0.5), scale)
	sides = [{ ..Vec3.zero, x: half.x }, { ..Vec3.zero, y: half.y }, { ..Vec3.zero, z: half.z }]
	around = sides.map(|side| absolute(Quat.rotate(side, turn))).fold(Vec3.zero, Vec3.add)
	{ min: Vec3.sub(middle, around), max: Vec3.add(middle, around) }
}

absolute : Vec3.Vec3 -> Vec3.Vec3
absolute = |{ x, y, z }| { x: x.abs(), y: y.abs(), z: z.abs() }

each_axis : (Vec3.Vec3, Vec3.Vec3), (F32, F32 -> F32) -> Vec3.Vec3
each_axis = |(a, b), pick| { x: pick(a.x, b.x), y: pick(a.y, b.y), z: pick(a.z, b.z) }

# For a node that draws nothing, such as a Light.
least_reach : F32
least_reach = 1.5

largest : Vec3.Vec3 -> F32
largest = |{ x, y, z }| x.abs().max(y.abs()).max(z.abs())

prefab_name : Editor.Kind -> Try(Str, [NotPrefab])
prefab_name = |kind| match kind {
	Prefab(name) => Ok(name)
	_ => Err(NotPrefab)
}

# A file can have a scale of 0, and no point of the node is anywhere else on that axis.
divide : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
divide = |a, b| {
	part = |x, y| if (y == 0.0) 0.0 else x / y
	{ x: part(a.x, b.x), y: part(a.y, b.y), z: part(a.z, b.z) }
}

## A child Group in a parent scaled by 2 lands beside its parent.
expect {
	parent = {
		path: [1],
		name: "Yard",
		tags: [],
		properties: [],
		kind: Group,
		pos: { x: 10.0, y: 0.0, z: 0.0 },
		rot: Quat.identity,
		scale: Vec3.scale(Vec3.one, 2.0),
	}
	child = { ..parent, path: [1, 2], pos: { x: 1.0, y: 0.0, z: 0.0 } }
	pose = Nodes.world({ name: "prefab/yard", nodes: [parent, child] }, [1, 2])
	{ pos: pose.pos, scale: pose.scale } == { pos: { x: 12.0, y: 0.0, z: 0.0 }, scale: Vec3.scale(Vec3.one, 4.0) }
}

quarter : Quat.Quat
quarter = Quat.from_yaw(3.1415927 / 2.0)

group_node : Editor.Node
group_node = { path: [1], name: "Yard", tags: [], properties: [], kind: Group, pos: { x: 10.0, y: 2.0, z: 0.0 }, rot: quarter, scale: { x: 2.0, y: 1.0, z: 1.0 } }

# A plank that goes from x 0 to x 4 of its mesh.
plank : Manifest
plank = [{ name: "mesh/plank", id: 9, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: Vec3.zero, max: { x: 4.0, y: 1.0, z: 1.0 } }, clips: [], scatters: [], content: Plain }]

draw_of : Str -> Editor.Kind
draw_of = |mesh| Draw({ mesh, tint: { r: 1.0, g: 1.0, b: 1.0 }, glow: { r: 0.0, g: 0.0, b: 0.0 }, casts_shadow: True })

is_near : Vec3.Vec3, Vec3.Vec3 -> Bool
is_near = |a, b| Vec3.length(Vec3.sub(a, b)) < 0.001

## The center is the middle of the meshes, and not of their places. The plank goes from x 1 to x 5 in the Group, which doubles that and turns +x to -z.
expect {
	nodes = [group_node, { ..group_node, path: [1, 2], kind: draw_of("mesh/plank"), pos: { x: 1.0, y: 0.0, z: 0.0 }, rot: Quat.identity, scale: Vec3.one }]
	prefab = { name: "prefab/yard", nodes }
	facts = Nodes.facts([{ ..plank.first()?, name: "prefab/yard", content: Prefab([]) }].concat(plank), { prefab, node: group_node })
	{ center, reach } = Nodes.sphere(Nodes.world(prefab, [1]), facts)
	is_near(center, { x: 10.5, y: 2.5, z: -6.0 }) and (reach - 4.0620192).abs() < 0.001
}

## A turned Draw in a turned Group gets the box that is around it as it is. A mesh that did not load draws a cube.
expect {
	turned = { ..group_node, path: [1, 2], kind: draw_of("mesh/plank"), pos: Vec3.zero, rot: quarter, scale: Vec3.one }
	lost = { ..turned, path: [1, 3], kind: draw_of("mesh/lost"), pos: { x: 0.0, y: 5.0, z: 0.0 } }
	prefab = { name: "prefab/yard", nodes: [group_node, turned, lost] }
	facts = Nodes.facts([{ ..plank.first()?, name: "prefab/yard", content: Prefab([]) }].concat(plank), { prefab, node: group_node })
	# In the Group's directions, the plank goes to x 2 and z -4, and the cube to x -1, y 5.5 and z 0.5.
	is_near(Vec3.mul(facts.center, group_node.scale), { x: 0.5, y: 2.75, z: -1.75 })
}

## A node that draws nothing has its center at its own place, and one with a Collider alone in the middle of its box.
expect {
	lamp = { ..group_node, kind: Light(Point({ pos: Vec3.zero, color: { r: 1.0, g: 1.0, b: 1.0 }, range: 4.0 })) }
	wall = { ..group_node, path: [1, 2], kind: Collider(Box(Vec3.one)), pos: { x: 3.0, y: 0.0, z: 0.0 }, rot: Quat.identity, scale: Vec3.one }
	center = |nodes| match nodes {
		[node, ..] => Nodes.facts([{ ..plank.first() ?? crash "no plank", name: "prefab/yard", content: Prefab([]) }], { prefab: { name: "prefab/yard", nodes }, node }).center
		[] => crash "no node"
	}
	(center([lamp]), is_near(center([group_node, wall]), { x: 3.0, y: 0.0, z: 0.0 })) == (Vec3.zero, True)
}

## A turned node in a Group with an uneven scale has the Pose that the platform gives it.
expect {
	yard = { ..group_node, scale: { x: 3.0, y: 1.0, z: 0.5 } }
	shed = { ..group_node, path: [1, 2], rot: Quat.from_axis_angle({ x: 0.2, y: 1.0, z: -0.4 }, 0.7), scale: { x: 1.5, y: 2.0, z: 1.0 } }
	step = { ..shed, path: [1, 2, 3], pos: { x: 1.0, y: -2.0, z: 3.0 } }
	prefab = { name: "prefab/yard", nodes: [yard, shed, step] }
	empty : Manifest
	empty = [{ name: "prefab/yard", id: 1, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: Vec3.zero, max: Vec3.zero }, clips: [], scatters: [], content: Prefab([]) }]
	Nodes.placed(empty, prefab).map(|{ path, .. }| path).len() == 3 and Nodes.placed(empty, prefab).all(
		|{ path, pos, rot, scale, .. }| {
			pose = Nodes.world(prefab, path)
			is_near(pose.pos, pos) and is_near(pose.scale, scale) and is_near(Quat.rotate(Vec3.one, pose.rot), Quat.rotate(Vec3.one, rot))
		},
	)
}
