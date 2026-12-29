package engine

import "core:math/linalg"
import "core:mem"
import "core:slice"
import "core:strings"
import "system"

PREFAB_SCALE_ONE :: [3]f32{1, 1, 1}

// A saved Prefab keeps its id, and a name in a Prefab can find its asset only
// after a later Load, so assets holds the prefab revision. A World's entry
// also keys on the world revision.
Prefab_Cache_Key :: struct {
	placed:   u64,
	prefab:   u32,
	scale:    [3]f32,
	revision: u64,
	assets:   u64,
}

// leaves hold the Poses relative to the placed Group and never change after
// the build, so a Group can share them across steps. tree holds every
// authored node in pre-order, so a Change can find its subtree. index maps a
// node id to its place in tree, built on the first Change.
Prefab_Cache_Entry :: struct {
	leaves: []Node,
	tree:   []Prefab_Tree_Node,
	index:  map[u64]i32,
	used:   u64,
}

// The leaves of a node's subtree are leaves[leaf_first:leaf_end], and its
// subtree in tree ends before tree_end.
Prefab_Tree_Node :: struct {
	id:         u64,
	leaf_first: i32,
	leaf_end:   i32,
	tree_end:   i32,
}

// An entry stays until no expansion used it in two steps, because the
// expansion of the step before still points at its leaves. names maps each
// asset name to its id for one step.
Prefab_Cache :: struct {
	entries:         map[Prefab_Cache_Key]^Prefab_Cache_Entry,
	step:            u64,
	used:            int,
	names:           map[string]u32,
	logged_stale:    map[u32]struct {},
	logged_paths:    map[u64]struct {},
	logged_unplaced: bool,
	allocator:       mem.Allocator,
}

// The copies of one Scene's expansion. take hands the lists out in order
// and the next expansion reuses their memory, so a steady Scene allocates
// nothing.
Prefab_Buffers :: struct {
	lists:     [dynamic][dynamic]Node,
	taken:     int,
	allocator: mem.Allocator,
}

Prefab_Space :: struct {
	pos:   [3]f32,
	rot:   quaternion128,
	scale: [3]f32,
}

// hidden is true while the build is inside a World node whose Chunk is not
// loaded: the node keeps its place in tree but adds no leaves.
Prefab_Build :: struct {
	cache:  ^Prefab_Cache,
	packs:  ^Packs,
	leaves: [dynamic]Node,
	tree:   [dynamic]Prefab_Tree_Node,
	chain:  [dynamic]string,
	hidden: bool,
}

Prefab_Cut :: struct {
	tree:   i32,
	change: ^Prefab_Change,
}

Prefab_Open :: struct {
	node: i32,
	tree: i32,
}

prefab_cache_init :: proc(c: ^Prefab_Cache, allocator: mem.Allocator) {
	c^ = {allocator = allocator}
	c.entries.allocator = allocator
	c.names.allocator = allocator
	c.logged_stale.allocator = allocator
	c.logged_paths.allocator = allocator
}

prefab_cache_destroy :: proc(c: ^Prefab_Cache) {
	for _, entry in c.entries {
		prefab_entry_destroy(c, entry)
	}
	delete(c.entries)
	delete(c.names)
	delete(c.logged_stale)
	delete(c.logged_paths)
}

prefab_buffers_init :: proc(b: ^Prefab_Buffers, allocator: mem.Allocator) {
	b^ = {allocator = allocator}
	b.lists.allocator = allocator
}

prefab_buffers_destroy :: proc(b: ^Prefab_Buffers) {
	for list in b.lists {
		delete(list)
	}
	delete(b.lists)
}

// A copy of nodes where each Prefab Node is a Group at the placed pos and rot
// whose children are the Prefab's leaves. With no Prefab anywhere, nodes
// itself comes back. The copies live in buffers, which this call reuses, so
// buffers must not hold the expansion that is still prev.
prefab_expand :: proc(nodes: Roc_List(Node), packs: ^Packs, cache: ^Prefab_Cache, buffers: ^Prefab_Buffers) -> Roc_List(Node) {
	far_ground_place(nodes, packs)
	return prefab_expand_nodes(nodes, packs, cache, buffers)
}

// prefab_expand without the far ground of the Worlds, which only the main
// Scene places.
prefab_expand_nodes :: proc(nodes: Roc_List(Node), packs: ^Packs, cache: ^Prefab_Cache, buffers: ^Prefab_Buffers) -> Roc_List(Node) {
	buffers.taken = 0
	cache.step += 1
	cache.used = 0
	if len(cache.names) > 0 {
		clear(&cache.names)
	}
	out, _ := prefab_expand_list(nodes, packs, cache, buffers)
	prefab_cache_sweep(cache)
	return out
}

// Copies the list only from the first Node that changes. Only the tag of a
// leaf is read until then, because a Node is 384 bytes and a flat Scene has
// thousands.
@(private = "file")
prefab_expand_list :: proc(nodes: Roc_List(Node), packs: ^Packs, cache: ^Prefab_Cache, buffers: ^Prefab_Buffers) -> (out: Roc_List(Node), changed: bool) {
	list := nodes.elements[:nodes.length]
	copied: []Node
	count := 0
	for &node, i in list {
		#partial switch node.tag {
		case .Prefab, .Group, .Attach:
		case:
			if copied != nil {
				copied[count] = node
				count += 1
			}
			continue
		}
		expanded, keep, node_changed := prefab_expand_node(&node, packs, cache, buffers)
		if node_changed && copied == nil {
			copied = prefab_buffers_take(buffers, len(list))
			copy(copied, list[:i])
			count = i
		}
		if copied != nil && keep {
			copied[count] = expanded
			count += 1
		}
	}
	if copied == nil {
		return nodes, false
	}
	return prefab_list_view(copied[:count]), true
}

// keep is false when the Node expands to nothing.
@(private = "file")
prefab_expand_node :: proc(node: ^Node, packs: ^Packs, cache: ^Prefab_Cache, buffers: ^Prefab_Buffers) -> (out: Node, keep, changed: bool) {
	#partial switch node.tag {
	case .Prefab:
		group, live := prefab_expand_placed(&node.payload.prefab, packs, cache, buffers)
		return group, live, true
	case .Group:
		children, children_changed := prefab_expand_list(node.payload.group._1, packs, cache, buffers)
		if children_changed {
			out = node^
			out.payload.group._1 = children
			return out, true, true
		}
	case .Attach:
		children, children_changed := prefab_expand_list(node.payload.attach._1, packs, cache, buffers)
		if children_changed {
			out = node^
			out.payload.attach._1 = children
			return out, true, true
		}
	}
	return node^, true, false
}

@(private = "file")
prefab_expand_placed :: proc(p: ^Prefab_Node, packs: ^Packs, cache: ^Prefab_Cache, buffers: ^Prefab_Buffers) -> (group: Node, live: bool) {
	asset: ^Prefab_Asset
	if packs != nil {
		asset, live = prefab_lookup(&packs.prefabs, p.prefab)
	}
	if !live {
		if p.prefab not_in cache.logged_stale {
			cache.logged_stale[p.prefab] = {}
			system.eprintfln("a Prefab Node names Prefab id %v, which is not loaded; it draws nothing", p.prefab)
		}
		return {}, false
	}
	if p.id == 0 && !cache.logged_unplaced {
		cache.logged_unplaced = true
		system.eprintfln("a Prefab Node of %q has id 0, so its node ids match every other placement with id 0", asset.name)
	}
	world, is_world := world_lookup(packs, p.prefab)
	key := Prefab_Cache_Key{p.id, p.prefab, vec3_array(p.scale), packs.world_revision if is_world else 0, packs.prefab_revision}
	entry, found := cache.entries[key]
	if !found {
		entry = prefab_build(cache, packs, asset, key, world)
		cache.entries[key] = entry
	}
	if entry.used != cache.step {
		entry.used = cache.step
		cache.used += 1
	}
	children := prefab_list_view(entry.leaves)
	if p.changes.length > 0 {
		children = prefab_apply_changes(entry, p, packs, cache, buffers)
	}
	return {tag = .Group, payload = {group = {_0 = {id = prefab_node_id(p.id, nil), pos = p.pos, rot = p.rot}, _1 = children}}}, true
}

// Drops each entry that neither this step nor the step before used.
@(private = "file")
prefab_cache_sweep :: proc(cache: ^Prefab_Cache) {
	if cache.used == len(cache.entries) {
		return
	}
	stale := make([dynamic]Prefab_Cache_Key, 0, len(cache.entries) - cache.used, context.temp_allocator)
	for key, entry in cache.entries {
		if entry.used + 1 < cache.step {
			append(&stale, key)
		}
	}
	for key in stale {
		_, entry := delete_key(&cache.entries, key)
		prefab_entry_destroy(cache, entry)
	}
}

@(private = "file")
prefab_entry_destroy :: proc(cache: ^Prefab_Cache, entry: ^Prefab_Cache_Entry) {
	delete(entry.leaves, cache.allocator)
	delete(entry.tree, cache.allocator)
	delete(entry.index)
	free(entry, cache.allocator)
}

@(private = "file")
prefab_build :: proc(cache: ^Prefab_Cache, packs: ^Packs, asset: ^Prefab_Asset, key: Prefab_Cache_Key, world: ^World) -> ^Prefab_Cache_Entry {
	b := Prefab_Build {
		cache  = cache,
		packs  = packs,
		leaves = make([dynamic]Node, 0, len(asset.nodes), cache.allocator),
		tree   = make([dynamic]Prefab_Tree_Node, 0, len(asset.nodes), cache.allocator),
		chain  = make([dynamic]string, 0, 4, context.temp_allocator),
	}
	prefab_build_asset(&b, asset, {rot = 1, scale = key.scale}, prefab_hash_start(key.placed), world)
	entry := new(Prefab_Cache_Entry, cache.allocator)
	entry.leaves = b.leaves[:]
	entry.tree = b.tree[:]
	entry.index.allocator = cache.allocator
	return entry
}

// The nodes come in pre-order, so a node's parent is open when it arrives,
// and a subtree closes when a node with an earlier parent arrives. A nested
// Prefab builds in place, inside its node's subtree. With a World, each node
// of a square whose Chunk is not loaded adds no leaves.
@(private = "file")
prefab_build_asset :: proc(b: ^Prefab_Build, asset: ^Prefab_Asset, outer: Prefab_Space, outer_hash: u64, world: ^World = nil) {
	append(&b.chain, asset.name)
	defer pop(&b.chain)
	spaces := make([]Prefab_Space, len(asset.nodes), context.temp_allocator)
	hashes := make([]u64, len(asset.nodes), context.temp_allocator)
	open := make([dynamic]Prefab_Open, 0, 8, context.temp_allocator)
	resident: []bool
	if world != nil {
		resident = world_resident(b.packs, world)
	}
	defer if world != nil {
		b.hidden = false
	}
	for &node, i in asset.nodes {
		if world != nil {
			square := world.square_of[i]
			b.hidden = square >= 0 && !resident[square]
		}
		for len(open) > 0 && open[len(open) - 1].node != node.parent {
			prefab_close(b, pop(&open).tree)
		}
		parent, parent_hash := outer, outer_hash
		if node.parent >= 0 {
			parent, parent_hash = spaces[node.parent], hashes[node.parent]
		}
		local := Prefab_Space{node.pos, quaternion(w = node.rot[3], x = node.rot[0], y = node.rot[1], z = node.rot[2]), node.scale}
		space := prefab_compose(parent, local)
		hash := prefab_hash_step(parent_hash, node.id)
		spaces[i], hashes[i] = space, hash
		id := prefab_hash_end(hash)
		append(&open, Prefab_Open{node = i32(i), tree = i32(len(b.tree))})
		append(&b.tree, Prefab_Tree_Node{id = id, leaf_first = i32(len(b.leaves))})
		switch k in node.kind {
		case Prefab_File_Scatter:
   if world!=nil { b.packs.scatter_cells[id]=world.size }
   append(&b.leaves,Node{tag=.Scatter,payload={scatter={id=id,scatter=prefab_name_id(b,k.scatter),pos=to_vec3(space.pos),rot=to_quat(space.rot),tint=prefab_rgb(k.tint),glow=prefab_rgb(k.glow),casts_shadow=k.casts_shadow}}})
		case Prefab_File_Group, Prefab_File_Marker:
		case Prefab_File_Draw:
			draw := Draw {
				id           = id,
				mesh         = prefab_name_id(b, k.mesh),
				pos          = to_vec3(space.pos),
				rot          = to_quat(space.rot),
				scale        = to_vec3(space.scale),
				scale_rot    = {w = 1},
				tint         = prefab_rgb(k.tint),
				glow         = prefab_rgb(k.glow),
				casts_shadow = k.casts_shadow,
			}
			prefab_leaf(b, {tag = .Draw, payload = {draw = draw}})
		case Prefab_File_Light:
			prefab_leaf(b, {tag = .Light, payload = {light = prefab_light(k, space)}})
		case Prefab_File_Collider:
			collider := Collider {
				id    = id,
				pos   = to_vec3(space.pos),
				rot   = to_quat(space.rot),
				shape = prefab_shape(k, space.scale),
			}
			prefab_leaf(b, {tag = .Collider, payload = {collider = collider}})
		case Prefab_File_Speaker:
			speaker := Speaker {
				id     = id,
				sound  = prefab_name_id(b, k.sound),
				gain   = k.gain,
				pitch  = k.pitch,
				at     = {tag = .At, payload = {at = {pos = to_vec3(space.pos), range = k.range}}},
				repeat = .Loop if k.repeat == .Loop else .Once,
			}
			prefab_leaf(b, {tag = .Speaker, payload = {speaker = speaker}})
		case Prefab_File_Instance:
			prefab_build_nested(b, k.prefab, space, hash)
		}
	}
	for len(open) > 0 {
		prefab_close(b, pop(&open).tree)
	}
}

@(private = "file")
prefab_leaf :: proc(b: ^Prefab_Build, node: Node) {
	if !b.hidden {
		append(&b.leaves, node)
	}
}

@(private = "file")
prefab_close :: proc(b: ^Prefab_Build, tree: i32) {
	b.tree[tree].leaf_end = i32(len(b.leaves))
	b.tree[tree].tree_end = i32(len(b.tree))
}

// A Prefab already on the nesting chain stops there. The Load logs the
// cycle first, and logged_cycles keeps it to one line in all.
@(private = "file")
prefab_build_nested :: proc(b: ^Prefab_Build, name: string, space: Prefab_Space, hash: u64) {
	if slice.contains(b.chain[:], name) {
		if key := prefab_cycle_key(b.chain[:], name, context.temp_allocator); key not_in b.packs.logged_cycles {
			b.packs.logged_cycles[strings.clone(key, b.packs.allocator)] = {}
			system.eprintfln("Prefab %q places %q, which places it again; it expands only to the first repeat", b.chain[len(b.chain) - 1], name)
		}
		return
	}
	id, found := prefab_table_find(&b.packs.prefabs, name)
	if !found {
		return
	}
	if nested, live := prefab_lookup(&b.packs.prefabs, id); live {
		prefab_build_asset(b, nested, space, hash)
	}
}

// A name with no loaded asset gives 0. The Load logged it.
@(private = "file")
prefab_name_id :: proc(b: ^Prefab_Build, name: string) -> u32 {
	if id, found := b.cache.names[name]; found {
		return id
	}
	id: u32
	#partial switch pack_kind(name) {
 case .Scatter: id,_=scatter_find(b.packs,name)
	case .Mesh, .Lod:
		if b.packs.meshes != nil {
			id, _ = mesh_table_find(b.packs.meshes, name)
		}
	case .Sound:
		if b.packs.audio != nil {
			id, _ = sound_table_find(&b.packs.audio.sounds, name)
		}
	}
	b.cache.names[name] = id
	return id
}

// A Point Light sits at its node. A Directional turns with it.
@(private = "file")
prefab_light :: proc(light: Prefab_File_Light, space: Prefab_Space) -> (out: Light) {
	switch l in light {
	case Prefab_File_Ambient:
		out = {tag = .Ambient, payload = {ambient = prefab_rgb(l.color)}}
	case Prefab_File_Directional:
		dir := linalg.quaternion128_mul_vector3(space.rot, l.dir)
		out = {tag = .Directional, payload = {directional = {dir = to_vec3(dir), color = prefab_rgb(l.color), shadow = l.shadow}}}
	case Prefab_File_Point:
		out = {tag = .Point, payload = {point = {color = prefab_rgb(l.color), pos = to_vec3(space.pos), range = l.range}}}
	}
	return
}

// A Sphere takes the largest scale factor. A Capsule stands along y, so its
// radius takes the larger of x and z.
@(private = "file")
prefab_shape :: proc(collider: Prefab_File_Collider, scale: [3]f32) -> (out: Collider_Shape) {
	switch c in collider {
	case Prefab_File_Box:
		out = {tag = .Box, payload = {box = to_vec3(c.half * scale)}}
	case Prefab_File_Sphere:
		out = {tag = .Sphere, payload = {sphere = c.radius * max(scale.x, scale.y, scale.z)}}
	case Prefab_File_Capsule:
		out = {tag = .Capsule, payload = {capsule = {radius = c.radius * max(scale.x, scale.z), half_height = c.half_height * scale.y}}}
	}
	return
}

@(private = "file")
prefab_scale_shape :: proc(shape: Collider_Shape, scale: [3]f32) -> Collider_Shape {
	out := shape
	switch shape.tag {
	case .Box:
		out.payload.box = to_vec3(vec3_array(shape.payload.box) * scale)
	case .Sphere:
		out.payload.sphere = shape.payload.sphere * max(scale.x, scale.y, scale.z)
	case .Capsule:
		out.payload.capsule = {radius = shape.payload.capsule.radius * max(scale.x, scale.z), half_height = shape.payload.capsule.half_height * scale.y}
	}
	return out
}

// Keep in step with compose in platform/Prefab.roc. The scale is exact when
// the child's turn maps axes onto axes.
prefab_compose :: proc(parent, child: Prefab_Space) -> Prefab_Space {
	return {
		pos = parent.pos + linalg.quaternion128_mul_vector3(parent.rot, parent.scale * child.pos),
		rot = parent.rot * child.rot,
		scale = child.scale * prefab_stretch(parent.scale, child.rot),
	}
}

// The length of scale along each axis of rot.
@(private = "file")
prefab_stretch :: proc(scale: [3]f32, rot: quaternion128) -> [3]f32 {
	return {
		linalg.length(scale * linalg.quaternion128_mul_vector3(rot, [3]f32{1, 0, 0})),
		linalg.length(scale * linalg.quaternion128_mul_vector3(rot, [3]f32{0, 1, 0})),
		linalg.length(scale * linalg.quaternion128_mul_vector3(rot, [3]f32{0, 0, 1})),
	}
}

// Copies the cached leaves without each hidden or replaced
// subtree, and puts each replacement where its subtree began. A Change
// inside a subtree that an earlier Change already took does nothing.
@(private = "file")
prefab_apply_changes :: proc(entry: ^Prefab_Cache_Entry, p: ^Prefab_Node, packs: ^Packs, cache: ^Prefab_Cache, buffers: ^Prefab_Buffers) -> Roc_List(Node) {
	if len(entry.index) == 0 {
		map_reserve_unfilled(&entry.index, len(entry.tree))
		for node, i in entry.tree {
			entry.index[node.id] = i32(i)
		}
	}
	changes := p.changes.elements[:p.changes.length]
	cuts := make([dynamic]Prefab_Cut, 0, len(changes), context.temp_allocator)
	for &change in changes {
		path := change.payload.hide if change.tag == .Hide else change.payload.replace._0
		id := prefab_node_id(p.id, path.elements[:path.length])
		tree, found := entry.index[id]
		if !found {
			if id not_in cache.logged_paths {
				cache.logged_paths[id] = {}
				system.eprintfln("a Change names a Path that Prefab id %v does not have: %v", p.prefab, path.elements[:path.length])
			}
			continue
		}
		append(&cuts, Prefab_Cut{tree = tree, change = &change})
	}
	slice.stable_sort_by(cuts[:], proc(a, b: Prefab_Cut) -> bool { return a.tree < b.tree })
	out := prefab_buffers_take(buffers, len(entry.leaves) + len(cuts))
	count := 0
	leaf_cursor, tree_cursor: i32
	for cut in cuts {
		if cut.tree < tree_cursor {
			continue
		}
		node := entry.tree[cut.tree]
		count += copy(out[count:], entry.leaves[leaf_cursor:node.leaf_first])
		if cut.change.tag == .Replace {
			replacement := prefab_replacement(cut.change.payload.replace._1, node.id, vec3_array(p.scale), buffers)
			if expanded, keep, _ := prefab_expand_node(&replacement, packs, cache, buffers); keep {
				out[count] = expanded
				count += 1
			}
		}
		leaf_cursor, tree_cursor = node.leaf_end, node.tree_end
	}
	count += copy(out[count:], entry.leaves[leaf_cursor:])
	return prefab_list_view(out[:count])
}

// The replacement's Pose is in the Prefab's own space, so the placed scale
// applies as it does to an authored node, down through a replacement Group.
// A Draw, Collider or Speaker with id 0 takes id; its children pass id 0.
@(private = "file")
prefab_replacement :: proc(node: Node, id: u64, scale: [3]f32, buffers: ^Prefab_Buffers) -> Node {
	out := node
	prefab_take_id(&out, id)
	if scale == PREFAB_SCALE_ONE {
		return out
	}
	root := Prefab_Space{rot = 1, scale = scale}
	switch out.tag {
 case .Scatter: out.payload.scatter.pos=to_vec3(vec3_array(out.payload.scatter.pos)*scale)
	case .Draw:
		d := &out.payload.draw
		space := prefab_compose(root, {vec3_array(d.pos), quat_of(d.rot), vec3_array(d.scale)})
		d.pos, d.scale = to_vec3(space.pos), to_vec3(space.scale)
	case .Collider:
		c := &out.payload.collider
		space := prefab_compose(root, {vec3_array(c.pos), quat_of(c.rot), PREFAB_SCALE_ONE})
		c.pos, c.shape = to_vec3(space.pos), prefab_scale_shape(c.shape, space.scale)
	case .Speaker:
		speaker := &out.payload.speaker
		if speaker.at.tag == .At {
			speaker.at.payload.at.pos = to_vec3(vec3_array(speaker.at.payload.at.pos) * scale)
		}
	case .Light:
		if out.payload.light.tag == .Point {
			out.payload.light.payload.point.pos = to_vec3(vec3_array(out.payload.light.payload.point.pos) * scale)
		}
	case .Group:
		g := &out.payload.group
		g._0.pos = to_vec3(vec3_array(g._0.pos) * scale)
		inner := prefab_stretch(scale, quat_of(g._0.rot))
		if inner != PREFAB_SCALE_ONE && g._1.length > 0 {
			children := prefab_buffers_take(buffers, int(g._1.length))
			for child, i in g._1.elements[:g._1.length] {
				children[i] = prefab_replacement(child, 0, inner, buffers)
			}
			g._1 = prefab_list_view(children)
		}
	case .Prefab:
		p := &out.payload.prefab
		space := prefab_compose(root, {vec3_array(p.pos), quat_of(p.rot), vec3_array(p.scale)})
		p.pos, p.scale = to_vec3(space.pos), to_vec3(space.scale)
	case .Emitter:
		out.payload.emitter.pos = to_vec3(vec3_array(out.payload.emitter.pos) * scale)
	case .Attach:
	}
	return out
}

@(private = "file")
prefab_take_id :: proc(node: ^Node, id: u64) {
	#partial switch node.tag {
 case .Scatter: if node.payload.scatter.id==0 { node.payload.scatter.id=id }
	case .Draw:
		if node.payload.draw.id == 0 {
			node.payload.draw.id = id
		}
	case .Collider:
		if node.payload.collider.id == 0 {
			node.payload.collider.id = id
		}
	case .Speaker:
		if node.payload.speaker.id == 0 {
			node.payload.speaker.id = id
		}
	}
}

// The next list, n Nodes long. Its memory stays for the next expansion.
@(private = "file")
prefab_buffers_take :: proc(b: ^Prefab_Buffers, n: int) -> []Node {
	if b.taken == len(b.lists) {
		append(&b.lists, make([dynamic]Node, 0, n, b.allocator))
	}
	list := &b.lists[b.taken]
	b.taken += 1
	clear(list)
	non_zero_resize(list, n)
	return list[:]
}

// A view of host memory. Nothing decrefs it.
@(private = "file")
prefab_list_view :: proc(nodes: []Node) -> Roc_List(Node) {
	return {elements = raw_data(nodes), length = uint(len(nodes))}
}

@(private = "file")
prefab_rgb :: proc(v: [3]f32) -> Rgb {
	return {r = v[0], g = v[1], b = v[2]}
}
