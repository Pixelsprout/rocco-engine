import Nodes
import Shapes
import Unsaved
import editor.Editor
import editor.Fields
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

	## How the open Prefab differs from the one that the host has.
	##
	## - `changes`: the edited nodes and the Draws of the selection, each with its
	##   Pose in the open Prefab, and the nodes that were deleted or moved away. The
	##   host still expands every other leaf.
	## - `added`: what the new nodes show, and the moved ones at their new Paths. The
	##   host's Prefab has no place for them, so they are nodes of the Scene.
	## - `missing`: the assets that the new nodes and the Speakers with another sound
	##   need and `manifest` does not have. What needs them does not show yet.
	Shown : { changes : List(Change), added : List(Node), missing : List(Str) }

	## `file` has the nodes that the host has now. After a save the host is a step or
	## more ahead of `manifest`.
	of : Manifest, { file : List(Editor.Node), context : Editor.Context } -> Shown
	of = |manifest, { file, context: { prefab, selection, .. } }| {
		unsaved = Unsaved.of({ file, open: prefab.nodes })
		if unsaved.is_empty() and selection.is_empty() {
			return { changes: [], added: [], missing: [] }
		}
		path_in = |nodes, id| Unsaved.find(nodes, id).map_ok(|node| node.path)
		edited = unsaved.keep_oks(
			|change| match change {
				Fields({ id, .. }) => path_in(prefab.nodes, id)
				_ => Err(NotFound)
			},
		)
		ways = unsaved.map(
			|change| match change {
				New({ nodes: [root, ..], .. }) => { from: Err(NotFound), to: Ok(root.path) }
				Gone(id) => { from: path_in(file, id), to: Err(NotFound) }
				Moved({ path, .. }) => { from: path_in(file, path.last() ?? 0), to: Ok(path) }
				_ => { from: Err(NotFound), to: Err(NotFound) }
			},
		).drop_if(|{ from, to }| from == to)
		retuned = unsaved.keep_oks(
			|change| match change {
				Fields({ id, fields, .. }) if fields.any(|field| Fields.is_same(field, Sound(""))) => path_in(prefab.nodes, id)
				_ => Err(NotFound)
			},
		)
		new = ways.keep_oks(|{ to, .. }| to)
		gone = ways.keep_oks(|{ from, .. }| from)
		holds = |paths, path| paths.any(|each| path.starts_with(each))
		is_missing = |node| match asset_of(node.kind) {
			Ok(name) => !name.starts_with("primitive/") and !manifest.any(|entry| entry.name == name)
			Err(NoAsset) => False
		}
		seen = Nodes.placed(manifest, prefab).keep_oks(
			|placed| {
				is_selected = holds(selection, placed.path)
				is_new = holds(new, placed.path)
				if is_new and is_missing(placed.node) {
					return Err(NoLeaf)
				}
				node = match placed.node.kind {
					# Only a Group can join the selection that the outline reads.
					Draw(_) if is_selected => outlined(with_id(leaf(manifest, placed)?, placed.path))
					_ if is_new => with_id(leaf(manifest, placed)?, placed.path)
					_ if holds(edited, placed.path) => leaf(manifest, placed)?
					_ => return Err(NoLeaf)
				}
				Ok({ path: placed.path, node, is_new })
			},
		)
		{
			changes: gone.map(|path| Hide(path)).concat(seen.drop_if(|each| each.is_new).map(|{ path, node, .. }| Replace(path, node))),
			added: seen.keep_if(|each| each.is_new).map(|{ node, .. }| node),
			missing: if (new.is_empty() and retuned.is_empty()) [] else prefab.nodes.keep_if(|node| (holds(new, node.path) or retuned.contains(node.path)) and is_missing(node)).keep_oks(|node| asset_of(node.kind)),
		}
	}

	## The Path of the node with this id in the Scene, through the nested Prefabs.
	## The host gives its own leaves the same id with bit 63, which a node that
	## the Editor writes must not set.
	path_of : Manifest, { prefab : Editor.Prefab, id : U64 } -> Try(Editor.Path, [NotFound])
	path_of = |manifest, { prefab, id }| {
		wanted = id.bitwise_and(own_bits)
		Nodes.placed(manifest, prefab).find_first(|{ path, .. }| scene_id(path) == wanted).map_ok(|{ path, .. }| path)
	}
}

asset_of : Editor.Kind -> Try(Str, [NoAsset])
asset_of = |kind| match kind {
	Draw({ mesh, .. }) => Ok(mesh)
	Scatter({ scatter, .. }) => Ok(scatter)
	Speaker({ sound, .. }) => Ok(sound)
	Prefab(name) => Ok(name)
	Group | Light(_) | Collider(_) | Marker => Err(NoAsset)
}

own_bits : U64
own_bits = 0x7FFFFFFFFFFFFFFF

scene_id : Editor.Path -> U64
scene_id = |path| Prefab.node_id(Preview.placed_id, path).bitwise_and(own_bits)

# What the host makes of a node. Keep in step with prefab_build_asset in
# engine/prefab_expand.odin. The host gives the leaf of a Replace with an id of 0
# the id of its place.
leaf : Manifest, Prefab.Placed -> Try(Node, [NoLeaf])
leaf = |manifest, { node, pos, rot, scale, .. }| match node.kind {
	Draw({ mesh, tint, glow, casts_shadow }) => Ok(Draw({ ..Draw.default, mesh: Mesh.resolve(manifest, mesh), pos, rot, scale, tint, glow, casts_shadow }))
	Scatter({ scatter, tint, glow, casts_shadow }) => Ok(Scatter({ ..Scatter.default, scatter: Mesh.resolve(manifest, scatter), pos, rot, tint, glow, casts_shadow }))
	Light(Ambient(color)) => Ok(Light(Ambient(color)))
	Light(Directional({ dir, color, shadow })) => Ok(Light(Directional({ dir: Quat.rotate(dir, rot), color, shadow })))
	Light(Point({ color, range, .. })) => Ok(Light(Point({ pos, color, range })))
	Collider(shape) => Ok(Collider(Shapes.collider(shape, { pos, rot, scale })))
	Speaker({ sound, gain, pitch, range, repeat }) => Ok(Speaker({ ..Speaker.default, sound: Mesh.resolve(manifest, sound), gain, pitch, at: At({ pos, range }), repeat }))
	Group | Prefab(_) | Marker => Err(NoLeaf)
}

# A ray that hits a Draw without an id would not say which node it is.
with_id : Node, Editor.Path -> Node
with_id = |node, path| {
	id = scene_id(path)
	match node {
		Draw(draw) => Draw({ ..draw, id })
		Scatter(scatter) => Scatter({ ..scatter, id })
		Collider(collider) => Collider({ ..collider, id })
		Speaker(speaker) => Speaker({ ..speaker, id })
		_ => node
	}
}

outlined : Node -> Node
outlined = |node| Group({ id: 0, pos: Prefab.identity.pos, rot: Prefab.identity.rot, selected: True }, [node])
