import editor.Editor
import linalg.Quat
import linalg.Vec3
import pf.Prefab
import pf.Vocabulary exposing [Manifest, PrefabNode]

## Facts about the authored Groups that no edit changes. The app reads them
## once when it opens a Prefab, so a step never walks the whole village.
Groups := [].{
	Kind : [Group, Draw, Collider, Prefab, Other(Str)]

	Leaf : { name : Str, kind : Kind }

	## `center` and `box` are in the Group's own space. `box` holds full sizes.
	Facts : {
		path : Editor.Path,
		leaves : List(Leaf),
		source : [NoSource, Source(Str)],
		draws : U64,
		box : [NoBox, Box(Vec3.Vec3)],
		center : Vec3.Vec3,
	}

	Pose : { pos : Vec3.Vec3, rot : Quat.Quat, scale : Vec3.Vec3 }

	read : Manifest, Editor.Prefab -> List(Facts)
	read = |manifest, prefab| {
		nodes = Prefab.nodes(manifest, prefab.name)
		placed = Prefab.world(manifest, { name: prefab.name, at: Prefab.identity })
		prefab.groups.map(
			|group| {
				pose = world(prefab, group.path)
				inside = placed.keep_if(|each| each.path.starts_with(group.path))
				draws = inside.keep_oks(
					|each| match each.node.kind {
						Draw(_) => Ok(each.pos)
						_ => Err(Other)
					},
				)
				boxes = inside.keep_oks(
					|each| match each.node.kind {
						Collider(Box(half)) => Ok({ pos: each.pos, size: Vec3.scale(Vec3.mul(half, each.scale), 2.0) })
						_ => Err(Other)
					},
				)
				children = nodes.keep_if(|node| node.path.len() == group.path.len() + 1 and node.path.starts_with(group.path))
				{
					path: group.path,
					leaves: children.map(leaf).keep_if(|each| each.kind != Group),
					source: match children.keep_oks(
						|node| match node.kind {
							Prefab(name) => Ok(name)
							_ => Err(Other)
						},
					) {
						[name, ..] => Source(name)
						[] => NoSource
					},
					draws: draws.len(),
					box: match boxes {
						[{ size, .. }] => Box(divide(size, pose.scale))
						_ => NoBox
					},
					center: match boxes {
						[{ pos, .. }, ..] => into(pose, pos)
						[] => if (draws.is_empty()) Vec3.zero else into(pose, Vec3.scale(draws.fold(Vec3.zero, Vec3.add), 1.0 / draws.len().to_f32()))
					},
				}
			},
		)
	}

	## The nodes at the root of a source Prefab, which has no editable Groups.
	roots : Manifest, Str -> List(Leaf)
	roots = |manifest, name| Prefab.nodes(manifest, name).keep_if(|node| node.path.len() == 1).map(leaf)

	## The pose of a Group in the open Prefab's space, through its parents.
	world : Editor.Prefab, Editor.Path -> Pose
	world = |prefab, path| {
		var $pose = Prefab.identity
		for depth in (1.U64).to(path.len()) {
			match Editor.resolve(prefab, path.sublist({ start: 0, len: depth })) {
				Ok({ group, .. }) => {
					$pose = {
						pos: out($pose, group.pos),
						rot: Quat.mul($pose.rot, group.rot),
						scale: Vec3.mul($pose.scale, group.scale),
					}
				}
				Err(NotFound) => {}
			}
		}
		$pose
	}

	## A point in the space of `pose` to the space around it.
	out : Pose, Vec3.Vec3 -> Vec3.Vec3
	out = |pose, point| Vec3.add(pose.pos, Quat.rotate(Vec3.mul(point, pose.scale), pose.rot))
}

into : Groups.Pose, Vec3.Vec3 -> Vec3.Vec3
into = |pose, point| divide(Quat.rotate(Vec3.sub(point, pose.pos), Quat.conjugate(pose.rot)), pose.scale)

divide : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
divide = |a, b| { x: a.x / b.x, y: a.y / b.y, z: a.z / b.z }

# A generated Draw is named "HouseA/Window_Thin_Round12". The row already sits
# under its owner, so it shows the last part. A nested Prefab keeps its asset name.
leaf : PrefabNode -> Groups.Leaf
leaf = |node| {
	short = node.name.split_last("/").map_ok(|{ after, .. }| after) ?? node.name
	match node.kind {
		Prefab(name) => { name, kind: Prefab }
		Group => { name: short, kind: Group }
		Draw(_) => { name: short, kind: Draw }
		Collider(_) => { name: short, kind: Collider }
		Light(_) => { name: short, kind: Other("Light") }
		Speaker(_) => { name: short, kind: Other("Speaker") }
		Scatter(_) => { name: short, kind: Other("Scatter") }
		Marker => { name: short, kind: Other("Marker") }
	}
}

## A child Group in a parent scaled by 2 lands beside its parent.
expect {
	parent = {
		path: [1],
		name: "Yard",
		pos: { x: 10.0, y: 0.0, z: 0.0 },
		rot: Quat.identity,
		scale: Vec3.scale(Vec3.one, 2.0),
	}
	child = { ..parent, path: [1, 2], pos: { x: 1.0, y: 0.0, z: 0.0 } }
	pose = Groups.world({ name: "prefab/yard", groups: [parent, child] }, [1, 2])
	{ pos: pose.pos, scale: pose.scale } == { pos: { x: 12.0, y: 0.0, z: 0.0 }, scale: Vec3.scale(Vec3.one, 4.0) }
}
