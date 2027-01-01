import Branch
import Editor
import Fields

## What a Command does to the nodes of a Prefab.
Edits := [].{

	## The same Prefab for a Command that has no target there, or that changes no
	## node.
	apply : Editor.Prefab, Editor.Command -> Editor.Prefab
	apply = |prefab, command| {
		edit = |path, update| match Editor.resolve(prefab, path) {
			Ok({ node, index }) => {
				nodes = prefab.nodes.set(index, update(node)) ?? crash "Edits.apply: invalid node index"
				{ ..prefab, nodes }
			}
			Err(NotFound) => prefab
		}
		match command {
			SetName(path, name) => edit(path, |node| { ..node, name })
			SetPosition(path, pos) => edit(path, |node| { ..node, pos })
			SetRotation(path, rot) => edit(path, |node| { ..node, rot })
			SetScale(path, scale) => edit(path, |node| if (Editor.has_scale(node.kind)) { ..node, scale } else node)
			SetField(path, field) => edit(path, |node| { ..node, kind: Fields.set(node.kind, field) })
			SetProperty(path, property) => edit(path, |node| { ..node, properties: Fields.set_property(node.properties, property) })
			AddNodes(branch) => Branch.add(prefab, branch) ?? prefab
			DeleteNode(path) => Branch.remove(prefab, path)
			MoveNode(move) => Branch.move(prefab, move) ?? prefab
			Select(_) | SetTheme(_) | OpenPrefab(_) | PlaceAsset(_) => prefab
		}
	}
}
