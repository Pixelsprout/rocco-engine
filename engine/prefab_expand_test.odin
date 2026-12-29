#+test
package engine

import "core:mem"
import "core:os"
import "core:slice"
import "core:testing"

// The two-level numbers are shared with the expects in platform/Prefab.roc.
// prefab/outer places prefab/inner with a quarter turn about +y, and
// prefab/inner turns its Draw a quarter about +x.
EXPAND_OUTER :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "G", "pos": [0, 1, 0], "group": {}, "children": [
    {"id": "0000000000000002", "name": "Inner", "pos": [1, 0, 0], "rot": [0, 0.70710677, 0, 0.70710677], "scale": [2, 1, 1], "prefab": "prefab/inner"},
    {"id": "0000000000000003", "name": "Spot", "pos": [0, 0, 1], "marker": {}}
  ]}
]}`

EXPAND_INNER :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000007", "name": "box", "pos": [1, 1, 0], "rot": [0.70710677, 0, 0, 0.70710677], "scale": [1, 1, 2], "draw": {"mesh": "mesh/x"}}
]}`

// Five leaves in order: Roof, Wall, Door, Lamp and Hum. Walls and Spot emit
// nothing.
EXPAND_SHED :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "Roof", "pos": [0, 2, 0], "draw": {"mesh": "mesh/x", "tint": [1, 0, 0]}},
  {"id": "0000000000000002", "name": "Walls", "pos": [0, 0, 1], "group": {}, "children": [
    {"id": "0000000000000003", "name": "Wall", "pos": [1, 0, 0], "collider": {"box": [1, 2, 0.5]}},
    {"id": "0000000000000004", "name": "Door", "pos": [0, 1, 0], "draw": {"mesh": "mesh/z"}}
  ]},
  {"id": "0000000000000005", "name": "Lamp", "pos": [0, 3, 0], "light": {"point": {"color": [1, 1, 1], "range": 6}}},
  {"id": "0000000000000006", "name": "Hum", "pos": [2, 0, 0], "speaker": {"sound": "sound/y", "gain": 1, "pitch": 1, "range": 8, "repeat": "loop"}},
  {"id": "0000000000000008", "name": "Spot", "marker": {}}
]}`

EXPAND_CYCLE_A :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "X", "draw": {"mesh": "mesh/x"}},
  {"id": "0000000000000002", "name": "B", "prefab": "prefab/b"}
]}`

EXPAND_CYCLE_B :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000003", "name": "Z", "draw": {"mesh": "mesh/z"}},
  {"id": "0000000000000004", "name": "A", "prefab": "prefab/a"}
]}`

EXPAND_QUARTER :: 0.70710677

expand_test_dir :: proc(t: ^testing.T) -> string {
	prefabs := make(map[string]string, context.temp_allocator)
	prefabs["prefabs/outer.json"] = EXPAND_OUTER
	prefabs["prefabs/inner.json"] = EXPAND_INNER
	prefabs["prefabs/shed.json"] = EXPAND_SHED
	prefabs["prefabs/a.json"] = EXPAND_CYCLE_A
	prefabs["prefabs/b.json"] = EXPAND_CYCLE_B
	return prefab_test_dir(t, prefabs)
}

// The id of name in the Manifest of the last Load.
expand_test_id :: proc(t: ^testing.T, lines: []Manifest_Line, name: string, loc := #caller_location) -> u32 {
	for line in lines {
		if line.name == name {
			return line.id
		}
	}
	testing.expectf(t, false, "%q is not in the Manifest", name, loc = loc)
	return 0
}

expand_placed :: proc(placed: u64, prefab: u32, pos := Vec3{}, rot := IDENTITY, scale := Vec3{1, 1, 1}, changes: []Prefab_Change = nil) -> Node {
	return node_prefab({id = placed, prefab = prefab, pos = pos, rot = rot, scale = scale, changes = roc_list_view(changes)})
}

expand_hide :: proc(path: []u64) -> Prefab_Change {
	return {tag = .Hide, payload = {hide = roc_list_view(path)}}
}

expand_replace :: proc(path: []u64, node: Node) -> Prefab_Change {
	return {tag = .Replace, payload = {replace = {_0 = roc_list_view(path), _1 = node}}}
}

// Fresh buffers in the temp allocator, so a test can keep each result.
expand_test_buffers :: proc() -> ^Prefab_Buffers {
	buffers := new(Prefab_Buffers, context.temp_allocator)
	prefab_buffers_init(buffers, context.temp_allocator)
	return buffers
}

expand_run :: proc(cache: ^Prefab_Cache, nodes: ..Node) -> []Node {
	list := slice.clone(nodes, context.temp_allocator)
	out := prefab_expand(roc_list_view(list), &g_fake.packs, cache, expand_test_buffers())
	return out.elements[:out.length]
}

expand_children :: proc(t: ^testing.T, node: Node, loc := #caller_location) -> []Node {
	if !testing.expect_value(t, node.tag, Node_Tag.Group, loc = loc) {
		return nil
	}
	children := node.payload.group._1
	return children.elements[:children.length]
}

// The leaves of the one Group that the expansion of nodes gives.
expand_leaves :: proc(t: ^testing.T, cache: ^Prefab_Cache, nodes: ..Node, loc := #caller_location) -> []Node {
	out := expand_run(cache, ..nodes)
	if !testing.expect_value(t, len(out), 1, loc = loc) {
		return nil
	}
	return expand_children(t, out[0], loc)
}

expand_tags :: proc(nodes: []Node) -> []Node_Tag {
	tags := make([]Node_Tag, len(nodes), context.temp_allocator)
	for node, i in nodes {
		tags[i] = node.tag
	}
	return tags
}

@(test)
test_expand_places_leaves_under_a_group :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	lines := fake_step_with(&s, fake_load("room", "prefab/shed"))
	shed := expand_test_id(t, lines, "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	turn := Quat{y = EXPAND_QUARTER, w = EXPAND_QUARTER}
	before := node_draw({id = 1, mesh = 1, rot = IDENTITY, scale = {1, 1, 1}})

	out := expand_run(&cache, before, expand_placed(40, shed, pos = {5, 0, 0}, rot = turn))

	if !testing.expect_value(t, len(out), 2) {
		return
	}
	testing.expect_value(t, out[0].payload.draw.id, 1)
	group := out[1].payload.group._0
	testing.expect_value(t, group.id, prefab_node_id(40, nil))
	testing.expect_value(t, group.pos, Vec3{5, 0, 0})
	testing.expect_value(t, group.rot, turn)
	leaves := expand_children(t, out[1])
	if !testing.expect(t, slice.equal(expand_tags(leaves), []Node_Tag{.Draw, .Collider, .Draw, .Light, .Speaker})) {
		return
	}
	roof := leaves[0].payload.draw
	testing.expect_value(t, roof.id, prefab_node_id(40, {1}))
	testing.expect_value(t, fake_mesh_name(roof.mesh), "mesh/x")
	testing.expect_value(t, roof.pos, Vec3{0, 2, 0})
	testing.expect_value(t, roof.rot, IDENTITY)
	testing.expect_value(t, roof.scale, Vec3{1, 1, 1})
	testing.expect_value(t, roof.scale_rot, IDENTITY)
	testing.expect_value(t, roof.tint, Rgb{r = 1})
	testing.expect(t, roof.casts_shadow)
	wall := leaves[1].payload.collider
	testing.expect_value(t, wall.id, prefab_node_id(40, {2, 3}))
	testing.expect_value(t, wall.pos, Vec3{1, 0, 1})
	testing.expect(t, wall.shape.tag == .Box)
	testing.expect_value(t, wall.shape.payload.box, Vec3{1, 2, 0.5})
	door := leaves[2].payload.draw
	testing.expect_value(t, door.id, prefab_node_id(40, {2, 4}))
	testing.expect_value(t, fake_mesh_name(door.mesh), "mesh/z")
	testing.expect_value(t, door.pos, Vec3{0, 1, 1})
	lamp := leaves[3].payload.light
	testing.expect(t, lamp.tag == .Point)
	testing.expect_value(t, lamp.payload.point.pos, Vec3{0, 3, 0})
	testing.expect_value(t, lamp.payload.point.range, 6)
	hum := leaves[4].payload.speaker
	testing.expect_value(t, hum.id, prefab_node_id(40, {6}))
	testing.expect_value(t, fake_sound_name(hum.sound), "sound/y")
	testing.expect(t, hum.at.tag == .At)
	testing.expect_value(t, hum.at.payload.at.pos, Vec3{2, 0, 0})
	testing.expect_value(t, hum.at.payload.at.range, 8)
	testing.expect(t, hum.repeat == .Loop)
}

@(test)
test_expand_composes_nested_prefabs_and_scale :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	lines := fake_step_with(&s, fake_load("room", "prefab/outer"))
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)

	out := expand_run(&cache, expand_placed(9, expand_test_id(t, lines, "prefab/outer"), pos = {10, 0, 0}, scale = {1, 2, 3}))

	if !testing.expect_value(t, len(out), 1) {
		return
	}
	testing.expect_value(t, out[0].payload.group._0.pos, Vec3{10, 0, 0})
	testing.expect_value(t, out[0].payload.group._0.rot, IDENTITY)
	leaves := expand_children(t, out[0])
	if !testing.expect_value(t, len(leaves), 1) {
		return
	}
	box := leaves[0].payload.draw
	testing.expect_value(t, box.id, prefab_node_id(9, {1, 2, 7}))
	testing.expect_value(t, fake_mesh_name(box.mesh), "mesh/x")
	expect_v3_near(t, vec3_array(box.pos), {1, 4, -6})
	expect_quat_near(t, quat_of(box.rot), quaternion(w = 0.5, x = 0.5, y = 0.5, z = -0.5))
	expect_v3_near(t, vec3_array(box.scale), {6, 1, 4})
	testing.expect_value(t, box.scale_rot, IDENTITY)
}

@(test)
test_expand_ids_differ_between_two_placements :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)

	out := expand_run(&cache, expand_placed(1, shed), expand_placed(2, shed, pos = {4, 0, 0}))

	if !testing.expect_value(t, len(out), 2) {
		return
	}
	testing.expect(t, out[0].payload.group._0.id != out[1].payload.group._0.id)
	a, b := expand_children(t, out[0]), expand_children(t, out[1])
	testing.expect_value(t, len(a), len(b))
	ids := make(map[u64]struct {}, context.temp_allocator)
	for leaves in ([][]Node{a, b}) {
		for leaf in leaves {
			#partial switch leaf.tag {
			case .Draw:
				ids[leaf.payload.draw.id] = {}
			case .Collider:
				ids[leaf.payload.collider.id] = {}
			case .Speaker:
				ids[leaf.payload.speaker.id] = {}
			}
		}
	}
	testing.expect_value(t, len(ids), 8)
}

@(test)
test_expand_hide_drops_a_subtree :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	changes := []Prefab_Change{expand_hide({2}), expand_hide({5})}

	leaves := expand_leaves(t, &cache, expand_placed(3, shed, changes = changes))

	if !testing.expect(t, slice.equal(expand_tags(leaves), []Node_Tag{.Draw, .Speaker})) {
		return
	}
	testing.expect_value(t, leaves[0].payload.draw.id, prefab_node_id(3, {1}))
	testing.expect_value(t, leaves[1].payload.speaker.id, prefab_node_id(3, {6}))

	// The Change holds for the step that sends it.
	again := expand_leaves(t, &cache, expand_placed(3, shed))
	testing.expect_value(t, len(again), 5)
}

@(test)
test_expand_replace_keeps_the_hash_id :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	glowing := node_draw({mesh = 2, pos = {0, 1, 1}, rot = IDENTITY, scale = {1, 1, 1}, glow = {r = 1, g = 1}})
	named := node_draw({id = 77, mesh = 2, rot = IDENTITY, scale = {1, 1, 1}})
	changes := []Prefab_Change{expand_replace({2, 4}, glowing), expand_replace({1}, named)}

	leaves := expand_leaves(t, &cache, expand_placed(3, shed, scale = {2, 2, 2}, changes = changes))

	if !testing.expect(t, slice.equal(expand_tags(leaves), []Node_Tag{.Draw, .Collider, .Draw, .Light, .Speaker})) {
		return
	}
	testing.expect_value(t, leaves[0].payload.draw.id, 77)
	door := leaves[2].payload.draw
	testing.expect_value(t, door.id, prefab_node_id(3, {2, 4}))
	testing.expect_value(t, door.glow, Rgb{r = 1, g = 1})
	// The replacement's Pose is in the Prefab's own space, so the placed
	// scale applies to it.
	testing.expect_value(t, door.pos, Vec3{0, 2, 2})
	testing.expect_value(t, door.scale, Vec3{2, 2, 2})
}

@(test)
test_expand_change_through_a_nested_path :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	lines := fake_step_with(&s, fake_load("room", "prefab/outer"))
	outer := expand_test_id(t, lines, "prefab/outer")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	collider := node_collider({rot = IDENTITY, shape = {tag = .Sphere, payload = {sphere = 0.5}}})

	hidden := expand_leaves(t, &cache, expand_placed(9, outer, changes = {expand_hide({1, 2, 7})}))
	replaced := expand_leaves(t, &cache, expand_placed(9, outer, changes = {expand_replace({1, 2, 7}, collider)}))

	testing.expect_value(t, len(hidden), 0)
	if !testing.expect(t, slice.equal(expand_tags(replaced), []Node_Tag{.Collider})) {
		return
	}
	testing.expect_value(t, replaced[0].payload.collider.id, prefab_node_id(9, {1, 2, 7}))
}

@(test)
test_expand_cycle_stops_and_logs_once :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	a := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/a")), "prefab/a")
	testing.expect_value(t, len(g_fake.packs.logged_cycles), 1)
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)

	out := expand_run(&cache, expand_placed(1, a), expand_placed(2, a))
	expand_run(&cache, expand_placed(1, a), expand_placed(2, a))

	testing.expect_value(t, len(g_fake.packs.logged_cycles), 1)
	leaves := expand_children(t, out[0])
	if !testing.expect_value(t, len(leaves), 2) {
		return
	}
	testing.expect_value(t, leaves[0].payload.draw.id, prefab_node_id(1, {1}))
	testing.expect_value(t, leaves[1].payload.draw.id, prefab_node_id(1, {2, 3}))

	// With the load's line gone, the expansion logs the cycle itself, once.
	for name in g_fake.packs.logged_cycles {
		delete(name, g_fake.packs.allocator)
	}
	clear(&g_fake.packs.logged_cycles)
	expand_run(&cache, expand_placed(3, a), expand_placed(4, a))
	expand_run(&cache, expand_placed(5, a))
	testing.expect_value(t, len(g_fake.packs.logged_cycles), 1)
}

@(test)
test_expand_stale_prefab_draws_nothing_and_logs_once :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	kept := expand_leaves(t, &cache, expand_placed(3, shed))
	if !testing.expect_value(t, len(kept), 5) {
		return
	}

	fake_step_with(&s, fake_unload("room"))
	first := expand_run(&cache, expand_placed(3, shed))
	// The previous expansion stays readable for one step after the Unload.
	testing.expect_value(t, kept[0].payload.draw.id, prefab_node_id(3, {1}))
	second := expand_run(&cache, expand_placed(3, shed), expand_placed(4, 0xFFFF))

	testing.expect_value(t, len(first), 0)
	testing.expect_value(t, len(second), 0)
	testing.expect_value(t, len(cache.logged_stale), 2)
}

@(test)
test_expand_without_changes_reuses_the_cached_list :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)

	first := expand_leaves(t, &cache, expand_placed(3, shed))
	second := expand_leaves(t, &cache, expand_placed(3, shed))

	testing.expect_value(t, raw_data(second), raw_data(first))
	testing.expect_value(t, len(cache.entries), 1)

	// An entry no step used for two steps goes, and a new scale is a new entry.
	expand_run(&cache, expand_placed(3, shed, scale = {2, 2, 2}))
	testing.expect_value(t, len(cache.entries), 2)
	expand_run(&cache, expand_placed(3, shed, scale = {2, 2, 2}))
	testing.expect_value(t, len(cache.entries), 1)
}

@(test)
test_expand_leaves_a_scene_without_prefabs_as_it_is :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	children := []Node{node_draw({id = 2, rot = IDENTITY})}
	nodes := []Node{node_draw({id = 1, rot = IDENTITY}), node_group(5, {}, IDENTITY, children)}

	out := prefab_expand(roc_list_view(nodes), &g_fake.packs, &cache, expand_test_buffers())

	testing.expect_value(t, out.elements, raw_data(nodes))
	testing.expect_value(t, out.length, 2)
}

@(test)
test_expand_reaches_a_prefab_inside_a_game_group :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	children := []Node{node_draw({id = 2, rot = IDENTITY}), expand_placed(3, shed)}

	out := expand_run(&cache, node_group(5, {1, 0, 0}, IDENTITY, children))

	inside := expand_children(t, out[0])
	if !testing.expect(t, slice.equal(expand_tags(inside), []Node_Tag{.Draw, .Group})) {
		return
	}
	testing.expect_value(t, len(expand_children(t, inside[1])), 5)
	testing.expect_value(t, raw_data(children)[1].tag, Node_Tag.Prefab)
}

@(test)
test_seam_walks_the_expanded_scene_and_keeps_the_game_scene :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	g_fake.draws = make([]Draw, 1, context.temp_allocator)
	g_fake.draws[0] = {id = 1, rot = IDENTITY}
	g_fake.nodes = make([]Node, 1, context.temp_allocator)
	g_fake.nodes[0] = expand_placed(3, shed, pos = {0, 0, 4})

	fake_step_with(&s)
	_, first := seam_scenes(&s)
	fake_step_with(&s)
	prev, curr := seam_scenes(&s)

	testing.expect_value(t, s.curr.nodes.elements[1].tag, Node_Tag.Prefab)
	if !testing.expect_value(t, curr.nodes.elements[1].tag, Node_Tag.Group) {
		return
	}
	testing.expect_value(t, prev.nodes.elements, first.nodes.elements)
	leaves := expand_children(t, curr.nodes.elements[1])
	testing.expect_value(t, raw_data(leaves), raw_data(expand_children(t, prev.nodes.elements[1])))
	colliders := scene_colliders(curr.nodes.elements[:curr.nodes.length], &g_fake.meshes, context.temp_allocator)
	if !testing.expect_value(t, len(colliders), 1) {
		return
	}
	testing.expect_value(t, colliders[0].id, prefab_node_id(3, {2, 3}))
	testing.expect_value(t, colliders[0].pos, Vec3{1, 0, 5})
}

@(test)
test_expand_steady_scene_allocates_nothing_after_the_first_steps :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	cache: Prefab_Cache
	prefab_cache_init(&cache, mem.tracking_allocator(&track))
	defer prefab_cache_destroy(&cache)
	slots: [2]Prefab_Buffers
	for &buffers in slots {
		prefab_buffers_init(&buffers, mem.tracking_allocator(&track))
	}
	defer for &buffers in slots {
		prefab_buffers_destroy(&buffers)
	}
	changes := []Prefab_Change{expand_hide({2})}
	nodes := []Node{node_draw({id = 1, rot = IDENTITY}), expand_placed(3, shed), expand_placed(4, shed, changes = changes)}

	allocations: [6]i64
	for step in 0 ..< 6 {
		out := prefab_expand(roc_list_view(nodes), &g_fake.packs, &cache, &slots[step % 2])
		testing.expect_value(t, out.length, 3)
		allocations[step] = track.total_allocation_count
	}

	for step in 2 ..< 6 {
		testing.expect_value(t, allocations[step], allocations[1])
	}
}

@(test)
test_expand_replace_group_scales_its_children :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	turn := Quat{y = EXPAND_QUARTER, w = EXPAND_QUARTER}
	inside := []Node{node_draw({id = 8, pos = {1, 0, 0}, rot = IDENTITY, scale = {1, 1, 1}})}
	changes := []Prefab_Change{expand_replace({1}, node_group(0, {0, 1, 0}, turn, inside))}

	leaves := expand_leaves(t, &cache, expand_placed(3, shed, scale = {2, 3, 4}, changes = changes))

	if !testing.expect_value(t, len(leaves), 5) {
		return
	}
	group := leaves[0].payload.group
	testing.expect_value(t, group._0.pos, Vec3{0, 3, 0})
	children := expand_children(t, leaves[0])
	if !testing.expect_value(t, len(children), 1) {
		return
	}
	// The Group's turn puts its x axis on the placed -z, so its children take
	// the placed scale 4 along x and 2 along z.
	draw := children[0].payload.draw
	expect_v3_near(t, vec3_array(draw.pos), {4, 0, 0})
	expect_v3_near(t, vec3_array(draw.scale), {4, 3, 2})
	testing.expect_value(t, inside[0].payload.draw.pos, Vec3{1, 0, 0})
}

@(test)
test_prefab_cycle_logs_once_from_either_entry_point :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	a := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/b")), "prefab/a")
	testing.expect_value(t, len(g_fake.packs.logged_cycles), 1)
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)

	expand_run(&cache, expand_placed(1, a))

	testing.expect_value(t, len(g_fake.packs.logged_cycles), 1)
}

@(test)
test_expand_placed_id_0_logs_once_and_expands :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	testing.expect(t, !cache.logged_unplaced)

	out := expand_run(&cache, expand_placed(0, shed), expand_placed(0, shed, pos = {3, 0, 0}))

	testing.expect(t, cache.logged_unplaced)
	if !testing.expect_value(t, len(out), 2) {
		return
	}
	testing.expect_value(t, len(expand_children(t, out[0])), 5)
	testing.expect_value(t, len(expand_children(t, out[1])), 5)
	testing.expect_value(t, out[0].payload.group._0.id, prefab_node_id(0, nil))
}

@(test)
test_expand_finds_a_mesh_that_loads_after_its_table_was_full :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	g_fake.meshes.count = SMALL_MESHES - 1
	fake_step_with(&s, fake_load("filler", "mesh/z"))
	outer := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/outer")), "prefab/outer")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)

	testing.expect_value(t, expand_leaves(t, &cache, expand_placed(9, outer))[0].payload.draw.mesh, 0)

	// A save loads the room again, and the table is still full.
	fake_step_with(&s, fake_save("prefab/outer"))
	testing.expect_value(t, expand_leaves(t, &cache, expand_placed(9, outer))[0].payload.draw.mesh, 0)

	fake_step_with(&s, fake_unload("filler"))
	x := fake_step_with(&s, fake_load("late", "mesh/x"))[0].id
	testing.expect(t, x != 0)
	testing.expect_value(t, expand_leaves(t, &cache, expand_placed(9, outer))[0].payload.draw.mesh, x)

	// The room never held the mesh, so its id goes with the late Pack.
	fake_step_with(&s, fake_unload("late"))
	testing.expect_value(t, expand_leaves(t, &cache, expand_placed(9, outer))[0].payload.draw.mesh, 0)
}

@(test)
test_expand_cache_stays_bounded_when_the_scale_changes_each_step :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)

	for step in 1 ..= 20 {
		size := f32(step)
		leaves := expand_leaves(t, &cache, expand_placed(3, shed, scale = {size, size, size}))
		testing.expect_value(t, leaves[0].payload.draw.pos, Vec3{0, 2 * size, 0})
		// This step's entry and the one that the Scene before points at.
		testing.expect(t, len(cache.entries) <= 2)
	}
}

@(test)
test_expand_negative_scale_mirrors_only_the_positions_directly_under_it :: proc(t: ^testing.T) {
	dir := expand_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	shed := expand_test_id(t, fake_step_with(&s, fake_load("room", "prefab/shed")), "prefab/shed")
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)

	leaves := expand_leaves(t, &cache, expand_placed(3, shed, scale = {-2, 1, 1}))

	testing.expect_value(t, leaves[4].payload.speaker.at.payload.at.pos, Vec3{-4, 0, 0})
	// The Wall is under a Group, so its own offset does not mirror.
	testing.expect_value(t, leaves[1].payload.collider.pos, Vec3{2, 0, 1})
	testing.expect_value(t, leaves[1].payload.collider.shape.payload.box, Vec3{2, 2, 0.5})
	testing.expect_value(t, leaves[2].payload.draw.scale, Vec3{2, 1, 1})
}
