#+test
package engine

import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

HEIGHTFIELD_TEST_SIDECAR :: `{"cell": 0.5, "scale": 0.002, "origin": [-1, 2, 3]}`
// The samples of heightfield_test_png.
HEIGHTFIELD_TEST_VALUES :: [6]u16{0, 1, 65535, 0x1234, 0x8000, 2}

// Two rows of three big-endian 16-bit samples.
heightfield_test_png :: proc() -> []byte {
	pixels := []byte{0x00, 0x00, 0x00, 0x01, 0xff, 0xff, 0x12, 0x34, 0x80, 0x00, 0x00, 0x02}
	return png_make(3, 2, PNG_GRAY, pixels, depth = 16)
}

heightfield_test_live :: proc(id: u32) -> bool {
	_, ok := heightfield_lookup(&g_fake.packs.heightfields, id)
	return ok
}

heightfield_test_names :: proc(lines: []Manifest_Line) -> []string {
	names := make([]string, len(lines), context.temp_allocator)
	for line, i in lines {
		names[i] = line.name
	}
	return names
}

@(test)
test_heightfield_loads_grid_and_sidecar :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["heightfields/world.png"] = heightfield_test_png()
	files["heightfields/world.json"] = transmute([]byte)string(HEIGHTFIELD_TEST_SIDECAR)
	files["heightfields/lonely.json"] = transmute([]byte)string(HEIGHTFIELD_TEST_SIDECAR)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	testing.expect(t, slice.contains(g_fake.assets, "heightfield/world"))
	testing.expect(t, !slice.contains(g_fake.assets, "heightfield/lonely"))

	lines := fake_step_with(&s, fake_load("land", "heightfield/world"))
	if !testing.expect_value(t, len(lines), 1) {
		return
	}
	testing.expect(t, lines[0].id != 0)
	testing.expect(t, slice.equal(g_fake.loaded_contents, []Manifest_Content_Tag{.Heightfield}))
	testing.expect_value(t, g_fake.loaded_sizes[0], Manifest_Size{w = 3, h = 2})
	grid := g_fake.loaded_heightfields[0]
	testing.expect_value(t, grid.columns, 3)
	testing.expect_value(t, grid.rows, 2)
	testing.expect_value(t, grid.cell, 0.5)
	testing.expect_value(t, grid.scale, 0.002)
	testing.expect_value(t, grid.origin, Vec3{-1, 2, 3})
	want := HEIGHTFIELD_TEST_VALUES
	testing.expect(t, slice.equal(grid.values, want[:]))

	field, found := heightfield_lookup(&g_fake.packs.heightfields, lines[0].id)
	if !testing.expect(t, found) {
		return
	}
	testing.expect_value(t, field.name, "heightfield/world")
	testing.expect(t, slice.equal(field.values, want[:]))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 0)
}

@(test)
test_heightfield_without_sidecar_gets_id_0 :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["heightfields/world.png"] = heightfield_test_png()
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	testing.expect(t, slice.contains(g_fake.assets, "heightfield/world"))

	lines := fake_step_with(&s, fake_load("land", "heightfield/world"))
	testing.expect(t, slice.equal(lines, []Manifest_Line{{"heightfield/world", 0}}))
	testing.expect(t, slice.equal(g_fake.loaded_contents, []Manifest_Content_Tag{.Plain}))
	testing.expect_value(t, g_fake.loaded_sizes[0], Manifest_Size{})
	testing.expect_value(t, len(g_fake.packs.logged_assets), 1)

	fake_step_with(&s, fake_load("hill", "heightfield/world"))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 1)
}

@(test)
test_heightfield_sidecar_missing_a_field_gets_id_0 :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	sidecars := [][2]string {
		{"no_cell", `{"scale": 0.002, "origin": [0, 0, 0]}`},
		{"no_scale", `{"cell": 1, "origin": [0, 0, 0]}`},
		{"no_origin", `{"cell": 1, "scale": 0.002}`},
		{"short", `{"cell": 1, "scale": 0.002, "origin": [0, 0]}`},
		{"zero_cell", `{"cell": 0, "scale": 0.002, "origin": [0, 0, 0]}`},
		{"extra", `{"cell": 1, "scale": 0.002, "origin": [0, 0, 0], "size": 4}`},
		{"not_json", `cell = 1`},
	}
	for sidecar in sidecars {
		files[strings.concatenate({"heightfields/", sidecar[0], ".png"}, context.temp_allocator)] = heightfield_test_png()
		files[strings.concatenate({"heightfields/", sidecar[0], ".json"}, context.temp_allocator)] = transmute([]byte)sidecar[1]
	}
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	names := []string{"heightfield/no_cell", "heightfield/no_scale", "heightfield/no_origin", "heightfield/short", "heightfield/zero_cell", "heightfield/extra", "heightfield/not_json"}
	lines := fake_step_with(&s, fake_load("land", ..names))
	testing.expect(t, slice.equal(heightfield_test_names(lines), names))
	for line, i in lines {
		testing.expectf(t, line.id == 0, "%v has id %v", line.name, line.id)
		testing.expectf(t, g_fake.loaded_contents[i] == .Plain, "%v has content %v", line.name, g_fake.loaded_contents[i])
	}
	testing.expect_value(t, len(g_fake.packs.logged_assets), len(names))
}

@(test)
test_heightfield_rgb_gets_id_0 :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["heightfields/world.png"] = png_make(2, 2, PNG_RGB, make([]byte, 2 * 2 * 3, context.temp_allocator))
	files["heightfields/world.json"] = transmute([]byte)string(HEIGHTFIELD_TEST_SIDECAR)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("land", "heightfield/world"))
	testing.expect(t, slice.equal(lines, []Manifest_Line{{"heightfield/world", 0}}))
	testing.expect(t, slice.equal(g_fake.loaded_contents, []Manifest_Content_Tag{.Plain}))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 1)
}

@(test)
test_heightfield_1_by_n_gets_id_0 :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["heightfields/column.png"] = png_make(1, 4, PNG_GRAY, {1, 2, 3, 4})
	files["heightfields/column.json"] = transmute([]byte)string(HEIGHTFIELD_TEST_SIDECAR)
	files["heightfields/row.png"] = png_make(4, 1, PNG_GRAY, {1, 2, 3, 4})
	files["heightfields/row.json"] = transmute([]byte)string(HEIGHTFIELD_TEST_SIDECAR)
	files["heightfields/square.png"] = png_make(2, 2, PNG_GRAY, {0, 1, 2, 255})
	files["heightfields/square.json"] = transmute([]byte)string(HEIGHTFIELD_TEST_SIDECAR)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("land", "heightfield/column", "heightfield/row", "heightfield/square"))
	if !testing.expect_value(t, len(lines), 3) {
		return
	}
	testing.expect_value(t, lines[0].id, 0)
	testing.expect_value(t, lines[1].id, 0)
	testing.expect(t, lines[2].id != 0)
	testing.expect(t, slice.equal(g_fake.loaded_contents, []Manifest_Content_Tag{.Plain, .Plain, .Heightfield}))
	testing.expect(t, slice.equal(g_fake.loaded_heightfields[2].values, []u16{0, 257, 514, 65535}))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 2)
}

@(test)
test_prefab_property_loads_a_heightfield :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["heightfields/world.png"] = heightfield_test_png()
	files["heightfields/world.json"] = transmute([]byte)string(HEIGHTFIELD_TEST_SIDECAR)
	files["prefabs/yard.json"] = transmute([]byte)string(`{"rocco_prefab": 1, "nodes": [
	  {"id": "0000000000000001", "name": "Ground", "properties": [{"name": "land", "asset": "heightfield/world"}], "marker": {}}
	]}`)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("yard", "prefab/yard"))
	testing.expect(t, slice.equal(heightfield_test_names(lines), []string{"prefab/yard", "heightfield/world"}))
	for line in lines {
		testing.expectf(t, line.id != 0, "%v has id 0", line.name)
	}
	testing.expect(t, slice.equal(g_fake.loaded_contents, []Manifest_Content_Tag{.Prefab, .Heightfield}))
	want := HEIGHTFIELD_TEST_VALUES
	testing.expect(t, slice.equal(g_fake.loaded_heightfields[1].values, want[:]))
	testing.expect(t, heightfield_test_live(lines[1].id))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 0)

	fake_step_with(&s, fake_unload("yard"))
	testing.expect(t, !heightfield_test_live(lines[1].id))
}

@(test)
test_two_packs_share_one_heightfield :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["heightfields/world.png"] = heightfield_test_png()
	files["heightfields/world.json"] = transmute([]byte)string(HEIGHTFIELD_TEST_SIDECAR)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	want := HEIGHTFIELD_TEST_VALUES
	first := fake_step_with(&s, fake_load("A", "heightfield/world"))[0].id
	testing.expect(t, first != 0)
	again := fake_step_with(&s, fake_load("B", "heightfield/world"))[0].id
	testing.expect_value(t, again, first)
	testing.expect(t, slice.equal(g_fake.loaded_heightfields[0].values, want[:]))

	fake_step_with(&s, fake_unload("A"))
	testing.expect(t, heightfield_test_live(first))

	fake_step_with(&s, fake_unload("B"))
	testing.expect(t, !heightfield_test_live(first))

	fresh := fake_step_with(&s, fake_load("C", "heightfield/world"))[0].id
	testing.expect_value(t, heightfield_slot(fresh), heightfield_slot(first))
	testing.expect(t, fresh != first)
	testing.expect(t, heightfield_test_live(fresh))
	testing.expect(t, slice.equal(g_fake.loaded_heightfields[0].values, want[:]))
}
