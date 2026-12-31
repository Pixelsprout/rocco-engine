import Editor

## A node with all the nodes under it, and its place in a Prefab. An add, a
## delete, a move and their undo all go through here, so they keep the order of the
## list.
Branch := [].{

	## The Branch at `path`, with the place that puts it back where it is.
	of : Editor.Prefab, Editor.Path -> Try(Editor.Branch, [NotFound])
	of = |prefab, path| {
		{ index, .. } = Editor.resolve(prefab, path)?
		before = prefab.nodes.take_first(index)
		place = match before.last() {
			Ok(node) if node.path.len() >= path.len() => After(node.path.take_first(path.len()))
			_ => First
		}
		Ok({ nodes: prefab.nodes.sublist({ start: index, len: length(prefab.nodes, index) }), place })
	}

	## Err if a node already has the Path of the first one, or if its parent is
	## no Group of the Prefab. A place after a node that is gone is the last one.
	add : Editor.Prefab, Editor.Branch -> Try(Editor.Prefab, [NoPlace])
	add = |prefab, { nodes, place }| match nodes {
		[root, .. as rest] if Editor.resolve(prefab, root.path).is_err() and rest.all(|node| is_under(node.path, root.path)) => {
			children = children_of(prefab, root.path.drop_last(1))?
			index = match place {
				First => children.start
				Last => children.end
				After(sibling) => match Editor.resolve(prefab, sibling) {
					Ok(found) if sibling.drop_last(1) == root.path.drop_last(1) => found.index + length(prefab.nodes, found.index)
					_ => children.end
				}
			}
			Ok({ ..prefab, nodes: List.join([prefab.nodes.take_first(index), nodes, prefab.nodes.drop_first(index)]) })
		}
		_ => Err(NoPlace)
	}

	remove : Editor.Prefab, Editor.Path -> Editor.Prefab
	remove = |prefab, path| { ..prefab, nodes: prefab.nodes.drop_if(|node| node.path.starts_with(path)) }

	## Takes a node with all that is in it to another parent. Err if the node is
	## gone, or if the parent is no Group of the Prefab, the node itself or in the
	## node.
	move : Editor.Prefab, Editor.Move -> Try(Editor.Prefab, [NoPlace])
	move = |prefab, { path, to, place, pose }| match Branch.of(prefab, path) {
		Ok({ nodes: [root, .. as rest], .. }) if !to.starts_with(path) => {
			way = { from: path, to: moved_path({ path, to }) }
			there = { ..root, path: way.to, pos: pose.pos, rot: pose.rot, scale: if (Editor.has_scale(root.kind)) pose.scale else root.scale }
			nodes = [there].concat(rest.map(|node| { ..node, path: Branch.renamed(node.path, way) }))
			Branch.add(Branch.remove(prefab, path), { nodes, place })
		}
		_ => Err(NoPlace)
	}

	## The Path of a node after the move.
	moved_path : { path : Editor.Path, to : Editor.Path, ..move } -> Editor.Path
	moved_path = |{ path, to, .. }| to.concat(path.take_last(1))

	## The node that `path` names after the node at `from` moved to `to`.
	renamed : Editor.Path, { from : Editor.Path, to : Editor.Path } -> Editor.Path
	renamed = |path, { from, to }| if (path.starts_with(from)) to.concat(path.drop_first(from.len())) else path
}

# True for a node inside the one at `path`, at any depth.
is_under : Editor.Path, Editor.Path -> Bool
is_under = |inner, path| inner.len() > path.len() and inner.starts_with(path)

# The count of the node at `index` and all under it.
length : List(Editor.Node), U64 -> U64
length = |nodes, index| {
	path = nodes.get(index).map_ok(|node| node.path) ?? []
	after = nodes.drop_first(index + 1)
	1 + (after.find_first_index(|node| !is_under(node.path, path)) ?? after.len())
}

# The part of the list that has what is in a Group, or the whole list for the
# top level.
children_of : Editor.Prefab, Editor.Path -> Try({ start : U64, end : U64 }, [NoPlace])
children_of = |prefab, parent| if parent.is_empty() {
	Ok({ start: 0, end: prefab.nodes.len() })
} else {
	match Editor.resolve(prefab, parent) {
		Ok({ node, index }) if node.kind == Group => Ok({ start: index + 1, end: index + length(prefab.nodes, index) })
		_ => Err(NoPlace)
	}
}
