#+test
package engine

import "core:os"
import "core:slice"
import "core:testing"

// Shed's Roof lies in another square but goes with Shed. Row is a Group, so
// its children go to their own squares.
WORLD_TEST :: `{"rocco_prefab": 1, "chunks": {"size": 10}, "nodes": [
  {"id": "0000000000000001", "name": "Home", "pos": [5, 0, 5], "draw": {"mesh": "mesh/x"}},
  {"id": "0000000000000002", "name": "West", "pos": [-3, 0, 12], "draw": {"mesh": "mesh/z"}},
  {"id": "0000000000000003", "name": "Row", "pos": [10, 0, 0], "group": {}, "children": [
    {"id": "0000000000000004", "name": "Lamp", "pos": [5, 1, 5], "light": {"point": {"color": [1, 1, 1], "range": 4}}},
    {"id": "0000000000000005", "name": "Wall", "pos": [-5, 0, -5], "collider": {"box": [1, 1, 1]}}
  ]},
  {"id": "0000000000000006", "name": "Shed", "pos": [9, 0, 5], "prefab": "prefab/shed"},
  {"id": "0000000000000007", "name": "Far", "pos": [25, 0, 25], "marker": {}},
  {"id": "0000000000000008", "name": "Hum", "pos": [5, 0, 15], "speaker": {"sound": "sound/y", "gain": 1, "pitch": 1, "range": 8, "repeat": "loop"}}
]}`

WORLD_TEST_SHED :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000011", "name": "Roof", "pos": [3, 0, 0], "draw": {"mesh": "mesh/z"}}
]}`

WORLD_TEST_HOLDER :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000021", "name": "Inside", "prefab": "prefab/world"}
]}`

world_test_dir :: proc(t: ^testing.T) -> string {
	prefabs := make(map[string]string, context.temp_allocator)
	prefabs["prefabs/world.json"] = WORLD_TEST
	prefabs["prefabs/shed.json"] = WORLD_TEST_SHED
	prefabs["prefabs/holder.json"] = WORLD_TEST_HOLDER
	return prefab_test_dir(t, prefabs)
}

world_test_square :: proc(column, row: i32) -> World_Grid_Square {
	return {column = column, row = row, tile = .NoTile}
}

// The meshes of the Draws among nodes, by name.
world_test_meshes :: proc(nodes: []Node) -> []string {
	names := make([dynamic]string, context.temp_allocator)
	for node in nodes {
		if node.tag == .Draw {
			append(&names, fake_mesh_name(node.payload.draw.mesh))
		}
	}
	return names[:]
}

@(test)
test_world_load_gives_the_tree_and_the_grid_and_loads_no_assets :: proc(t: ^testing.T) {
	dir := world_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("world", "prefab/world"))

	testing.expect(t, slice.equal(prefab_test_names(lines), []string{"prefab/world"}))
	testing.expect_value(t, g_fake.loaded_contents[0], Manifest_Content_Tag.World)
	world := g_fake.loaded_worlds[0]
	testing.expect_value(t, len(world.nodes), 8)
	testing.expect_value(t, world.size, 10)
	want := []World_Grid_Square{world_test_square(0, -1), world_test_square(0, 0), world_test_square(1, 0), world_test_square(-1, 1), world_test_square(0, 1), world_test_square(2, 2)}
	testing.expectf(t, slice.equal(world.squares, want), "squares %v", world.squares)
	_, has_x := mesh_table_find(&g_fake.meshes, "mesh/x")
	_, has_shed := prefab_table_find(&g_fake.packs.prefabs, "prefab/shed")
	testing.expect(t, !has_x && !has_shed)
}

@(test)
test_chunk_load_gives_the_ids_of_its_assets :: proc(t: ^testing.T) {
	dir := world_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	fake_step_with(&s, fake_load("world", "prefab/world"))

	lines := fake_step_with(&s, fake_load("home", "chunk/world/0_0"))

	testing.expect(t, slice.equal(prefab_test_names(lines), []string{"chunk/world/0_0", "mesh/x", "prefab/shed", "mesh/z"}))
	for line in lines {
		testing.expectf(t, line.id != 0, "%q has id 0", line.name)
	}
	testing.expect_value(t, fake_mesh_name(expand_test_id(t, lines, "mesh/x")), "mesh/x")
	testing.expect_value(t, g_fake.loaded_contents[0], Manifest_Content_Tag.Plain)
	testing.expect_value(t, len(g_fake.packs.logged_chunks), 0)

	west := fake_step_with(&s, fake_load("west", "chunk/world/-1_1"))
	testing.expect(t, slice.equal(prefab_test_names(west), []string{"chunk/world/-1_1", "mesh/z"}))
	testing.expect(t, west[0].id != 0 && west[0].id != lines[0].id)
}

@(test)
test_chunk_of_an_empty_square_or_an_unloaded_world_gets_id_0_and_one_log_line :: proc(t: ^testing.T) {
	dir := world_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	early := fake_step_with(&s, fake_load("early", "chunk/world/0_0"))
	testing.expect_value(t, early[0].id, 0)
	testing.expect_value(t, len(g_fake.packs.logged_chunks), 1)
	fake_step_with(&s, fake_load("early again", "chunk/world/0_0"))
	testing.expect_value(t, len(g_fake.packs.logged_chunks), 1)

	fake_step_with(&s, fake_load("world", "prefab/world"))
	empty := fake_step_with(&s, fake_load("empty", "chunk/world/5_5"))
	testing.expect(t, slice.equal(prefab_test_names(empty), []string{"chunk/world/5_5"}))
	testing.expect_value(t, empty[0].id, 0)
	testing.expect_value(t, len(g_fake.packs.logged_chunks), 2)

	// A name that failed before the World loaded loads now.
	late := fake_step_with(&s, fake_load("late", "chunk/world/0_0"))
	testing.expect(t, late[0].id != 0)
	testing.expect_value(t, len(g_fake.packs.logged_chunks), 2)

	bad := fake_step_with(&s, fake_load("bad", "chunk/world/zero"))
	testing.expect_value(t, bad[0].id, 0)
	testing.expect_value(t, len(g_fake.packs.logged_chunks), 3)
}

@(test)
test_nested_world_expands_as_a_plain_prefab_with_one_log_line :: proc(t: ^testing.T) {
	dir := world_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("holder", "prefab/holder"))
	testing.expect(t, slice.equal(prefab_test_names(lines), []string{"prefab/holder", "prefab/world", "mesh/x", "mesh/z", "prefab/shed", "sound/y"}))
	testing.expect_value(t, g_fake.loaded_contents[1], Manifest_Content_Tag.Prefab)
	testing.expect_value(t, len(g_fake.packs.logged_worlds), 1)
	fake_step_with(&s, fake_unload("holder"), fake_load("holder again", "prefab/holder"))
	testing.expect_value(t, len(g_fake.packs.logged_worlds), 1)

	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	holder := expand_test_id(t, g_fake.loaded_manifest, "prefab/holder")
	leaves := expand_leaves(t, &cache, expand_placed(40, holder))
	testing.expect(t, slice.equal(world_test_meshes(leaves), []string{"mesh/x", "mesh/z", "mesh/z"}))
}

// Holder places the World, so the walk reaches it nested before its own line.
@(test)
test_a_world_named_directly_stays_a_world_when_another_named_prefab_places_it :: proc(t: ^testing.T) {
	dir := world_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("both", "prefab/holder", "prefab/world"))

	testing.expect(t, slice.equal(prefab_test_names(lines), []string{"prefab/holder", "prefab/world"}))
	testing.expect_value(t, g_fake.loaded_contents[1], Manifest_Content_Tag.World)
	_, is_world := world_lookup(&g_fake.packs, lines[1].id)
	testing.expect(t, is_world)
	_, has_x := mesh_table_find(&g_fake.meshes, "mesh/x")
	_, has_shed := prefab_table_find(&g_fake.packs.prefabs, "prefab/shed")
	testing.expect(t, !has_x && !has_shed)
	testing.expect_value(t, len(g_fake.packs.logged_worlds), 0)
}

@(test)
test_world_node_draws_only_its_resident_chunks :: proc(t: ^testing.T) {
	dir := world_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	world := expand_test_id(t, fake_step_with(&s, fake_load("world", "prefab/world")), "prefab/world")

	testing.expect_value(t, len(expand_leaves(t, &cache, expand_placed(40, world))), 0)

	fake_step_with(&s, fake_load("home", "chunk/world/0_0"))
	home := expand_leaves(t, &cache, expand_placed(40, world))
	testing.expect(t, slice.equal(world_test_meshes(home), []string{"mesh/x", "mesh/z"}))
	testing.expect(t, slice.equal(expand_tags(home), []Node_Tag{.Draw, .Draw}))

	fake_step_with(&s, fake_load("east", "chunk/world/1_0"))
	both := expand_leaves(t, &cache, expand_placed(40, world))
	testing.expect(t, slice.equal(expand_tags(both), []Node_Tag{.Draw, .Light, .Draw}))

	// Wall's square is not loaded, but a Change still finds it by its Path.
	stone := node_draw({id = 0, mesh = 1, rot = IDENTITY, scale = {1, 1, 1}})
	changes := []Prefab_Change{expand_hide([]u64{1}), expand_replace([]u64{3, 5}, stone)}
	changed := expand_leaves(t, &cache, expand_placed(40, world, changes = changes))
	testing.expect(t, slice.equal(expand_tags(changed), []Node_Tag{.Light, .Draw, .Draw}))
	testing.expect_value(t, len(cache.logged_paths), 0)

	fake_step_with(&s, fake_unload("home"))
	east := expand_leaves(t, &cache, expand_placed(40, world))
	testing.expect(t, slice.equal(expand_tags(east), []Node_Tag{.Light}))
}

@(test)
test_world_unload_drops_its_node_list_and_logs_once_while_a_chunk_pack_stays :: proc(t: ^testing.T) {
	dir := world_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	cache: Prefab_Cache
	prefab_cache_init(&cache, context.allocator)
	defer prefab_cache_destroy(&cache)
	world := expand_test_id(t, fake_step_with(&s, fake_load("world", "prefab/world")), "prefab/world")
	home := fake_step_with(&s, fake_load("home", "chunk/world/0_0"))
	x := expand_test_id(t, home, "mesh/x")

	fake_step_with(&s, fake_unload("world"))

	testing.expect_value(t, len(g_fake.packs.logged_world_unloads), 1)
	testing.expect(t, "home" in g_fake.packs.loaded)
	testing.expect(t, !prefab_test_live(world))
	testing.expect(t, !fake_draws_fallback(x))
	testing.expect_value(t, len(expand_run(&cache, expand_placed(40, world))), 0)
	fake_step_with(&s, fake_load("world", "prefab/world"))
	fake_step_with(&s, fake_unload("world"))
	testing.expect_value(t, len(g_fake.packs.logged_world_unloads), 1)

	// With no Chunk Pack left, an Unload logs nothing.
	fake_step_with(&s, fake_unload("home"), fake_load("world", "prefab/world"))
	fake_step_with(&s, fake_unload("world"))
	testing.expect_value(t, len(g_fake.packs.logged_world_unloads), 1)
	testing.expect(t, fake_draws_fallback(x))
}

// The Chunk's Load starts before the World's Manifest, so its square's
// names join the Load once the World loads. One pass gives both Loads with any
// number of workers, or a Lockstep run would depend on it.
@(test)
test_a_chunk_load_in_the_step_of_its_world_load_gives_the_ids_of_its_assets :: proc(t: ^testing.T) {
	dir := world_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	for workers in ([]int{0, 2}) {
		s: Seam
		fake_seam_init(&s, assets_dir = dir, workers = workers)
		defer fake_seam_shutdown(&s)

		lines := fake_step_with(&s, fake_load("world", "prefab/world"), fake_load("home", "chunk/world/0_0"))

		testing.expectf(t, slice.equal(prefab_test_names(lines), []string{"chunk/world/0_0", "mesh/x", "prefab/shed", "mesh/z"}), "%v workers: %v", workers, prefab_test_names(lines))
		for line in lines {
			testing.expectf(t, line.id != 0, "%q has id 0", line.name)
		}
		testing.expect_value(t, len(g_fake.packs.logged_full), 0)
	}
}
