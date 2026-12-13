#+test
package engine

import "core:os"
import "core:slice"
import "core:testing"

// Prefab a draws mesh/x and places Prefab b; b plays sound/y.
PREFAB_TEST_A :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "X", "draw": {"mesh": "mesh/x"}},
  {"id": "0000000000000002", "name": "B", "prefab": "prefab/b"}
]}`

PREFAB_TEST_B :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000003", "name": "Y", "speaker": {"sound": "sound/y", "gain": 1, "pitch": 1, "range": 4, "repeat": "loop"}}
]}`

PREFAB_TEST_MISSING :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "Nope", "draw": {"mesh": "mesh/nope"}},
  {"id": "0000000000000002", "name": "Blank", "draw": {"mesh": ""}},
  {"id": "0000000000000003", "name": "X", "draw": {"mesh": "mesh/x"}}
]}`

PREFAB_TEST_CYCLE_A :: `{"rocco_prefab": 1, "nodes": [{"id": "0000000000000001", "name": "B", "prefab": "prefab/b"}]}`
PREFAB_TEST_CYCLE_B :: `{"rocco_prefab": 1, "nodes": [{"id": "0000000000000002", "name": "A", "prefab": "prefab/a"}]}`

PREFAB_TEST_SHED :: `{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "X", "draw": {"mesh": "mesh/x"}},
  {"id": "0000000000000002", "name": "Z", "draw": {"mesh": "mesh/z"}},
  {"id": "0000000000000003", "name": "Box", "draw": {"mesh": "primitive/cube"}}
]}`

prefab_test_dir :: proc(t: ^testing.T, prefabs: map[string]string) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/x.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/z.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["sound/y.wav"] = wav_make(1, {0, 8192, 16384})
	for name, text in prefabs {
		files[name] = transmute([]byte)text
	}
	return temp_assets_dir(t, files)
}

prefab_test_names :: proc(lines: []Manifest_Line) -> []string {
	names := make([]string, len(lines), context.temp_allocator)
	for line, i in lines {
		names[i] = line.name
	}
	return names
}

prefab_test_live :: proc(id: u32) -> bool {
	_, ok := prefab_lookup(&g_fake.packs.prefabs, id)
	return ok
}

@(test)
test_prefab_lookup_finds_a_live_id_and_not_a_stale_one :: proc(t: ^testing.T) {
	table: Prefab_Table
	prefab_table_init(&table, context.allocator)
	defer prefab_table_destroy(&table)

	first, err := prefab_file_parse(PREFAB_TEST_B)
	testing.expect_value(t, err, "")
	old := prefab_table_add(&table, "prefab/b", first)
	asset, ok := prefab_lookup(&table, old)
	testing.expect(t, ok)
	testing.expect_value(t, asset.name, "prefab/b")
	found, _ := prefab_table_find(&table, "prefab/b")
	testing.expect_value(t, found, old)

	prefab_table_remove(&table, prefab_slot(old))
	_, ok = prefab_lookup(&table, old)
	testing.expect(t, !ok)

	second, _ := prefab_file_parse(PREFAB_TEST_B)
	fresh := prefab_table_add(&table, "prefab/b", second)
	testing.expect_value(t, prefab_slot(fresh), prefab_slot(old))
	testing.expect(t, fresh != old)
	_, ok = prefab_lookup(&table, old)
	testing.expect(t, !ok)
	_, ok = prefab_lookup(&table, fresh)
	testing.expect(t, ok)
	_, ok = prefab_lookup(&table, 0)
	testing.expect(t, !ok)
}

@(test)
test_load_of_a_prefab_loads_its_closure :: proc(t: ^testing.T) {
	prefabs := make(map[string]string, context.temp_allocator)
	prefabs["prefabs/a.json"] = PREFAB_TEST_A
	prefabs["prefabs/b.json"] = PREFAB_TEST_B
	dir := prefab_test_dir(t, prefabs)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	testing.expect(t, slice.contains(g_fake.assets, "prefab/a"))

	lines := fake_step_with(&s, fake_load("room", "prefab/a"))
	testing.expect(t, slice.equal(prefab_test_names(lines), []string{"prefab/a", "mesh/x", "prefab/b", "sound/y"}))
	for line in lines {
		testing.expectf(t, line.id != 0, "%v has id 0", line.name)
	}
	testing.expect(t, slice.equal(g_fake.loaded_contents, []Manifest_Content_Tag{.Prefab, .Plain, .Prefab, .Plain}))
	testing.expect_value(t, fake_mesh_name(lines[1].id), "mesh/x")
	testing.expect_value(t, fake_sound_name(lines[3].id), "sound/y")
	testing.expect(t, prefab_test_live(lines[0].id))
	testing.expect(t, prefab_test_live(lines[2].id))

	again := fake_step_with(&s, fake_load("hall", "prefab/a", "mesh/x"))
	testing.expect(t, slice.equal(prefab_test_names(again), []string{"prefab/a", "mesh/x", "prefab/b", "sound/y"}))
	testing.expect(t, slice.equal(again, lines))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 0)
}

@(test)
test_prefab_missing_name_gets_id_0_and_logs_once :: proc(t: ^testing.T) {
	prefabs := make(map[string]string, context.temp_allocator)
	prefabs["prefabs/a.json"] = PREFAB_TEST_MISSING
	dir := prefab_test_dir(t, prefabs)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("room", "prefab/a"))
	testing.expect(t, slice.equal(prefab_test_names(lines), []string{"prefab/a", "mesh/nope", "", "mesh/x"}))
	testing.expect(t, lines[0].id != 0)
	testing.expect_value(t, lines[1].id, 0)
	testing.expect_value(t, lines[2].id, 0)
	testing.expect_value(t, fake_mesh_name(lines[3].id), "mesh/x")
	testing.expect_value(t, len(g_fake.packs.logged_assets), 2)

	fake_step_with(&s, fake_load("hall", "prefab/a"))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 2)
}

@(test)
test_prefab_cycle_loads_each_prefab_once_and_logs_once :: proc(t: ^testing.T) {
	prefabs := make(map[string]string, context.temp_allocator)
	prefabs["prefabs/a.json"] = PREFAB_TEST_CYCLE_A
	prefabs["prefabs/b.json"] = PREFAB_TEST_CYCLE_B
	dir := prefab_test_dir(t, prefabs)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("room", "prefab/a"))
	testing.expect(t, slice.equal(prefab_test_names(lines), []string{"prefab/a", "prefab/b"}))
	testing.expect(t, prefab_test_live(lines[0].id))
	testing.expect(t, prefab_test_live(lines[1].id))
	testing.expect_value(t, len(g_fake.packs.logged_cycles), 1)

	fake_step_with(&s, fake_load("hall", "prefab/a"))
	testing.expect_value(t, len(g_fake.packs.logged_cycles), 1)
	testing.expect_value(t, len(g_fake.packs.logged_assets), 0)
}

@(test)
test_bad_prefab_file_gets_id_0 :: proc(t: ^testing.T) {
	prefabs := make(map[string]string, context.temp_allocator)
	prefabs["prefabs/bad.json"] = "not json"
	prefabs["prefabs/far.json"] = `{"rocco_prefab": 1, "nodes": [{"id": "0000000000000001", "name": "Far", "pos": [1e300, 0, 0], "marker": {}}]}`
	dir := prefab_test_dir(t, prefabs)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("room", "prefab/bad", "prefab/far", "prefab/nope"))
	testing.expect(t, slice.equal(lines, []Manifest_Line{{"prefab/bad", 0}, {"prefab/far", 0}, {"prefab/nope", 0}}))
	testing.expect(t, slice.equal(g_fake.loaded_contents, []Manifest_Content_Tag{.Plain, .Plain, .Plain}))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 3)

	fake_step_with(&s, fake_load("hall", "prefab/bad"))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 3)
}

@(test)
test_unload_frees_prefab_and_closure :: proc(t: ^testing.T) {
	prefabs := make(map[string]string, context.temp_allocator)
	prefabs["prefabs/shed.json"] = PREFAB_TEST_SHED
	dir := prefab_test_dir(t, prefabs)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("A", "prefab/shed"))
	testing.expect(t, slice.equal(prefab_test_names(lines), []string{"prefab/shed", "mesh/x", "mesh/z", "primitive/cube"}))
	shed, x, z := lines[0].id, lines[1].id, lines[2].id
	testing.expect_value(t, lines[3].id, u32(Primitive.Cube))
	fake_step_with(&s, fake_load("B", "mesh/x"))

	fake_step_with(&s, fake_unload("A"))
	testing.expect(t, !prefab_test_live(shed))
	testing.expect_value(t, fake_mesh_name(x), "mesh/x")
	testing.expect(t, fake_draws_fallback(z))
	testing.expect(t, !fake_draws_fallback(u32(Primitive.Cube)))

	fresh := fake_step_with(&s, fake_load("C", "prefab/shed"))[0].id
	testing.expect_value(t, prefab_slot(fresh), prefab_slot(shed))
	testing.expect(t, fresh != shed)
	testing.expect(t, prefab_test_live(fresh))

	fake_step_with(&s, fake_unload("B"))
	fake_step_with(&s, fake_unload("C"))
	testing.expect(t, fake_draws_fallback(x))
	testing.expect(t, !prefab_test_live(fresh))
}

@(test)
test_a_prefab_in_two_packs_stays_until_its_last_pack_unloads :: proc(t: ^testing.T) {
	prefabs := make(map[string]string, context.temp_allocator)
	prefabs["prefabs/shed.json"] = PREFAB_TEST_SHED
	dir := prefab_test_dir(t, prefabs)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("A", "prefab/shed"))
	shed, x, z := lines[0].id, lines[1].id, lines[2].id
	again := fake_step_with(&s, fake_load("B", "prefab/shed"))
	testing.expect(t, slice.equal(again, lines))

	fake_step_with(&s, fake_unload("A"))
	testing.expect(t, prefab_test_live(shed))
	testing.expect_value(t, fake_mesh_name(x), "mesh/x")
	testing.expect_value(t, fake_mesh_name(z), "mesh/z")

	fake_step_with(&s, fake_unload("B"))
	testing.expect(t, !prefab_test_live(shed))
	testing.expect(t, fake_draws_fallback(x))
	testing.expect(t, fake_draws_fallback(z))
	testing.expect(t, !fake_draws_fallback(u32(Primitive.Cube)))
}
