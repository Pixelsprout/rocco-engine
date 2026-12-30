import Nodes
import editor.Editor
import linalg.Quat
import linalg.Vec3
import mesh.Mesh
import pf.Collider
import pf.Draw
import pf.Prefab
import pf.Scatter
import pf.Speaker
import pf.Vocabulary exposing [Manifest, Node]

# Keep the translation from authored nodes to host Changes here so
# navigation and input routing never have to handle individual leaves.
Preview := [].{

	## The id of the open Prefab in the Scene.
	placed_id : U64
	placed_id = 2

	Change : [Replace(Editor.Path, Node), Hide(Editor.Path)]

	## The nodes that differ from the ones in the host, each with its Pose in the
	## open Prefab. These are the edited ones and the Draws of the selection. The
	## host still expands every other leaf.
	changes : Manifest, Editor.Context -> List(Change)
	changes = |manifest, { prefab, selection, .. }| {
		edited = edited_paths(manifest, prefab)
		if edited.is_empty() and selection.is_empty() {
			return []
		}
		holds = |paths, path| paths.any(|each| path.starts_with(each))
		Nodes.placed(manifest, prefab).keep_oks(
			|placed| {
				is_selected = holds(selection, placed.path)
				is_edited = holds(edited, placed.path)
				match placed.node.kind {
					# Only a Group can join the selection that the outline reads.
					Draw(_) if is_selected => leaf(manifest, placed).map_ok(|node| Replace(placed.path, outlined(node, placed.path)))
					_ if is_edited => leaf(manifest, placed).map_ok(|node| Replace(placed.path, node))
					_ => Err(NoLeaf)
				}
			},
		)
	}
}

# The file has the same order as the open Prefab, so the search is only for a
# node out of place.
edited_paths : Manifest, Editor.Prefab -> List(Editor.Path)
edited_paths = |manifest, { name, nodes }| {
	file = Prefab.nodes(manifest, name)
	nodes.fold_with_index(
		[],
		|paths, node, index| {
			there = match file.get(index) {
				Ok(old) if old.path == node.path => Ok(old)
				_ => file.find_first(|old| old.path == node.path)
			}
			match there {
				Ok(old) if old != node => paths.append(node.path)
				_ => paths
			}
		},
	)
}

# What the host makes of a node. Keep in step with prefab_build_asset in
# engine/prefab_expand.odin. The host gives each leaf with an id of 0 the id of
# its place.
leaf : Manifest, Prefab.Placed -> Try(Node, [NoLeaf])
leaf = |manifest, { node, pos, rot, scale, .. }| match node.kind {
	Draw({ mesh, tint, glow, casts_shadow }) => Ok(Draw({ ..Draw.default, mesh: Mesh.resolve(manifest, mesh), pos, rot, scale, tint, glow, casts_shadow }))
	Scatter({ scatter, tint, glow, casts_shadow }) => Ok(Scatter({ ..Scatter.default, scatter: Mesh.resolve(manifest, scatter), pos, rot, tint, glow, casts_shadow }))
	Light(Ambient(color)) => Ok(Light(Ambient(color)))
	Light(Directional({ dir, color, shadow })) => Ok(Light(Directional({ dir: Quat.rotate(dir, rot), color, shadow })))
	Light(Point({ color, range, .. })) => Ok(Light(Point({ pos, color, range })))
	Collider(Box(half)) => Ok(Collider(Collider.box(0, pos, rot, Vec3.mul(half, scale))))
	Collider(Sphere(radius)) => Ok(Collider({ id: 0, pos, rot, shape: Sphere(radius * scale.x.max(scale.y).max(scale.z)) }))
	Collider(Capsule({ radius, half_height })) => Ok(Collider(Collider.capsule(0, pos, rot, radius * scale.x.max(scale.z), half_height * scale.y)))
	Speaker({ sound, gain, pitch, range, repeat }) => Ok(Speaker({ ..Speaker.default, sound: Mesh.resolve(manifest, sound), gain, pitch, at: At({ pos, range }), repeat }))
	Group | Prefab(_) | Marker => Err(NoLeaf)
}

# The host gives an id to the root of a Replace only, so without one here a ray that
# hits the Draw would not say which node it is.
outlined : Node, Editor.Path -> Node
outlined = |node, path| Group(
	{
		id: 0,
		pos: Prefab.identity.pos,
		rot: Prefab.identity.rot,
		selected: True,
	},
	[
		match node {
			Draw(draw) => Draw({ ..draw, id: Prefab.node_id(Preview.placed_id, path) })
			_ => node
		},
	],
)
