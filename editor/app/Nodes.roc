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

	## What a node holds, itself included. A move, a turn or a scale of the node
	## changes none of it, so the app reads it once for each selection.
	## `center`, `reach` and `box` are in the node's own space. `reach` is how far
	## the node goes from its center, and `box` holds full sizes.
	Facts : {
		path : Editor.Path,
		source : [NoSource, Source(Str)],
		draws : U64,
		box : [NoBox, Box(Vec3.Vec3)],
		center : Vec3.Vec3,
		reach : F32,
	}

	Pose : { pos : Vec3.Vec3, rot : Quat.Quat, scale : Vec3.Vec3 }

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
				Draw(_) => Ok({ pos: each.pos, scale: each.scale })
				_ => Err(Other)
			},
		)
		boxes = inside.keep_oks(
			|each| match each.node.kind {
				Collider(Box(half)) => Ok({ pos: each.pos, size: Vec3.scale(Vec3.mul(half, each.scale), 2.0) })
				_ => Err(Other)
			},
		)
		center = match boxes {
			[{ pos, .. }, ..] => pos
			[] => if (draws.is_empty()) pose.pos else Vec3.scale(draws.fold(Vec3.zero, |sum, { pos, .. }| Vec3.add(sum, pos)), 1.0 / draws.len().to_f32())
		}
		reaches = List.join([
			draws.map(|draw| Vec3.length(Vec3.sub(draw.pos, center)) + mesh_reach * largest(draw.scale)),
			boxes.map(|box| Vec3.length(Vec3.sub(box.pos, center)) + Vec3.length(box.size) / 2.0),
		])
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
			center: into(pose, center),
			reach: reaches.fold(least_reach, F32.max) / largest(pose.scale),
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
	world : Editor.Prefab, Editor.Path -> Pose
	world = |prefab, path| {
		var $pose = Prefab.identity
		for depth in (1.U64).to(path.len()) {
			match Editor.resolve(prefab, path.sublist({ start: 0, len: depth })) {
				Ok({ node, .. }) => {
					$pose = {
						pos: out($pose, node.pos),
						rot: Quat.mul($pose.rot, node.rot),
						scale: Vec3.mul($pose.scale, node.scale),
					}
				}
				Err(NotFound) => {}
			}
		}
		$pose
	}

	## The sphere around what a node draws, in the open Prefab's space.
	sphere : Pose, Facts -> { center : Vec3.Vec3, reach : F32 }
	sphere = |pose, { center, reach, .. }| { center: Nodes.out(pose, center), reach: reach * largest(pose.scale) }

	## A point in the space of `pose` to the space around it.
	out : Pose, Vec3.Vec3 -> Vec3.Vec3
	out = |pose, point| Vec3.add(pose.pos, Quat.rotate(Vec3.mul(point, pose.scale), pose.rot))
}

# The Manifest has no size of a mesh, so each Draw counts as a ball of this radius
# around its place.
mesh_reach : F32
mesh_reach = 2.0

# For a node that draws nothing, such as a Light.
least_reach : F32
least_reach = 1.5

largest : Vec3.Vec3 -> F32
largest = |{ x, y, z }| x.max(y).max(z)

prefab_name : Editor.Kind -> Try(Str, [NotPrefab])
prefab_name = |kind| match kind {
	Prefab(name) => Ok(name)
	_ => Err(NotPrefab)
}

into : Nodes.Pose, Vec3.Vec3 -> Vec3.Vec3
into = |pose, point| divide(Quat.rotate(Vec3.sub(point, pose.pos), Quat.conjugate(pose.rot)), pose.scale)

divide : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
divide = |a, b| { x: a.x / b.x, y: a.y / b.y, z: a.z / b.z }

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
