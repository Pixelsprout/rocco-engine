import editor.Editor
import pf.Prefab

## Makes the ids of new nodes. A file keeps an id for good, and two people can add
## nodes to one file on their own. So an id is a random number, and no counter.
LocalIds :: { seed : U64, count : U64 }.{
	start : { seed : U64, unix_seconds : I64 } -> LocalIds
	start = |{ seed, unix_seconds }| { seed: Prefab.node_id(seed, [unix_seconds.to_u64_wrap()]), count: 0 }

	## An id that `nodes` does not have. It never gives one twice, so a node that
	## an undo can give back keeps its id for itself.
	fresh : LocalIds, List(Editor.Node) -> { ids : LocalIds, id : U64 }
	fresh = |{ seed, count }, nodes| {
		id = Prefab.node_id(seed, [count])
		next = { seed, count: count + 1 }
		if (nodes.any(|node| node.path.last() == Ok(id))) LocalIds.fresh(next, nodes) else { ids: next, id }
	}

	is_eq : _
}

## Two starts of the Editor give other ids, and an id that the Prefab has does not come again.
expect {
	start = LocalIds.start({ seed: 1, unix_seconds: 900 })
	first = start.fresh([])
	node = { path: [4, first.id], name: "", tags: [], properties: [], kind: Marker, pos: Prefab.identity.pos, rot: Prefab.identity.rot, scale: Prefab.identity.scale }
	others = [first.ids.fresh([]), start.fresh([node]), LocalIds.start({ seed: 1, unix_seconds: 901 }).fresh([]), LocalIds.start({ seed: 2, unix_seconds: 900 }).fresh([])]
	others.map(|{ id, .. }| id == first.id) == [False, False, False, False]
}
