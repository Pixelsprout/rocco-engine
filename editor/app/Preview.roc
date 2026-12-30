import editor.Editor
import linalg.Vec3
import mesh.Mesh
import pf.Collider
import pf.Draw
import pf.Prefab
import pf.Vocabulary exposing [Manifest, Node]

# Keep the translation from authored Groups to host Changes here so
# navigation and input routing never have to handle individual leaves.
Preview := [].{
	Change : [Replace(Editor.Path, Node), Hide(Editor.Path)]

	## Compose the open document with its original dependencies. The host
	## still expands every leaf outside the edited and highlighted Groups.
	changes : Manifest, Editor.Context -> List(Change)
	changes = |manifest, context| {
		prefab = context.prefab
		var $edited = []
		var $nodes = []
		for node in Prefab.nodes(manifest, prefab.name) {
			local = match Editor.resolve(prefab, node.path) {
				Ok({ group, index: _ }) => {
					..node,
					pos: group.pos,
					rot: group.rot,
					scale: group.scale,
				}
				Err(NotFound) => node
			}
			if local != node {
				$edited = $edited.append(node.path)
			}
			$nodes = $nodes.append(local)
		}
		if $edited.is_empty() and context.selection == NoSelection {
			return []
		}
		edited = $edited
		nodes = $nodes
		document = manifest.map(
			|entry| if (entry.name == prefab.name) { ..entry, content: Prefab(nodes) } else entry,
		)
		Prefab.world(document, { name: prefab.name, at: Prefab.identity }).keep_oks(
			|placed| {
				selected = match context.selection {
					NoSelection => False
					Selected(path) => placed.path.starts_with(path)
				}
				changed = edited.any(|path| placed.path.starts_with(path))
				match placed.node.kind {
					Draw(d) if selected or changed => {
						draw = Draw({
							..Draw.default,
							mesh: Mesh.resolve(manifest, d.mesh),
							pos: placed.pos,
							rot: placed.rot,
							scale: placed.scale,
							tint: d.tint,
							casts_shadow: d.casts_shadow,
							glow: d.glow,
						})
						# Only a Group can join the selection that the outline reads.
						Ok(Replace(placed.path, if (selected) outlined(draw) else draw))
					}
					Collider(Box(half)) if changed => {
						# The host bakes composed scale into each box's half extents.
						size = Vec3.mul(half, placed.scale)
						Ok(Replace(placed.path, Collider(Collider.box(0, placed.pos, placed.rot, size))))
					}
					# As the host does, a move keeps the range.
					Light(Point(point)) if changed => Ok(Replace(placed.path, Light(Point({ ..point, pos: placed.pos }))))
					_ => Err(Other)
				}
			},
		)
	}
}

outlined : Node -> Node
outlined = |draw| Group(
	{
		id: 0,
		pos: Prefab.identity.pos,
		rot: Prefab.identity.rot,
		selected: True,
	},
	[draw],
)
