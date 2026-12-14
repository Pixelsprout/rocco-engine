#+test
package engine

import "core:os"
import "core:slice"
import "core:testing"

// Squares of 2 m over a heightfield of 6 by 3 samples at 1 m from x = -2.
// Squares (-1, 0) and (0, 0) lie inside it. Square (1, 0) needs a seventh
// column, and Shed's square (2, 0) lies outside it.
WORLD_TILE_TEST :: `{"rocco_prefab": 1, "chunks": {"size": 2, "heightfield": "heightfield/land"}, "nodes": [
  {"id": "0000000000000001", "name": "Home", "pos": [1, 0, 1], "draw": {"mesh": "mesh/x"}},
  {"id": "0000000000000002", "name": "Post", "pos": [3, 0, 1], "draw": {"mesh": "mesh/x"}},
  {"id": "0000000000000003", "name": "Shed", "pos": [5, 0, 1], "draw": {"mesh": "mesh/x"}}
]}`

WORLD_TILE_TEST_SIDECAR :: `{"cell": 1, "scale": 0.5, "origin": [-2, 3, 0]}`

// Each sample's value is 10 * row + column.
world_tile_test_png :: proc() -> []byte {
	pixels := make([dynamic]byte, context.temp_allocator)
	for row in 0 ..< 3 {
		for column in 0 ..< 6 {
			append(&pixels, 0, byte(10 * row + column))
		}
	}
	return png_make(6, 3, PNG_GRAY, pixels[:], depth = 16)
}

world_tile_test_dir :: proc(t: ^testing.T, sidecar := WORLD_TILE_TEST_SIDECAR) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	files["prefabs/land.json"] = transmute([]byte)string(WORLD_TILE_TEST)
	files["heightfields/land.png"] = world_tile_test_png()
	files["heightfields/land.json"] = transmute([]byte)sidecar
	return temp_assets_dir(t, files)
}

@(test)
test_world_grid_marks_the_squares_with_a_heightfield_tile :: proc(t: ^testing.T) {
	dir := world_tile_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	lines := fake_step_with(&s, fake_load("land", "prefab/land"))

	testing.expect(t, slice.equal(prefab_test_names(lines), []string{"prefab/land"}))
	want := []World_Grid_Square{{column = -1, row = 0, tile = .Tile}, {column = 0, row = 0, tile = .Tile}, {column = 1, row = 0, tile = .NoTile}, {column = 2, row = 0, tile = .NoTile}}
	squares := g_fake.loaded_worlds[0].squares
	testing.expectf(t, slice.equal(squares, want), "squares %v", squares)
	testing.expect_value(t, len(g_fake.packs.logged_tiles), 0)
}

@(test)
test_chunk_manifest_gives_its_tile_and_neighbours_share_their_edge :: proc(t: ^testing.T) {
	dir := world_tile_test_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	fake_step_with(&s, fake_load("land", "prefab/land"))

	west := fake_step_with(&s, fake_load("west", "chunk/land/-1_0"))
	testing.expect(t, slice.equal(prefab_test_names(west), []string{"chunk/land/-1_0"}))
	testing.expect(t, west[0].id != 0)
	testing.expect_value(t, g_fake.loaded_contents[0], Manifest_Content_Tag.Heightfield)
	west_tile := g_fake.loaded_heightfields[0]
	testing.expect_value(t, west_tile.columns, 3)
	testing.expect_value(t, west_tile.rows, 3)
	testing.expect_value(t, west_tile.cell, 1)
	testing.expect_value(t, west_tile.scale, 0.5)
	testing.expect_value(t, west_tile.origin, Vec3{-2, 3, 0})
	testing.expect(t, slice.equal(west_tile.values, []u16{0, 1, 2, 10, 11, 12, 20, 21, 22}))

	home := fake_step_with(&s, fake_load("home", "chunk/land/0_0"))
	testing.expect(t, slice.equal(prefab_test_names(home), []string{"chunk/land/0_0", "mesh/x"}))
	testing.expect_value(t, g_fake.loaded_contents[0], Manifest_Content_Tag.Heightfield)
	home_tile := g_fake.loaded_heightfields[0]
	testing.expect_value(t, home_tile.origin, Vec3{0, 3, 0})
	testing.expect(t, slice.equal(home_tile.values, []u16{2, 3, 4, 12, 13, 14, 22, 23, 24}))

	for square in ([]string{"chunk/land/1_0", "chunk/land/2_0"}) {
		fake_step_with(&s, fake_load(square, square))
		testing.expectf(t, g_fake.loaded_contents[0] == .Plain, "%v gives %v", square, g_fake.loaded_contents[0])
	}
}

@(test)
test_heightfield_that_cannot_cut_gives_the_whole_grid_and_logs_once :: proc(t: ^testing.T) {
	sidecars := []string{
		`{"cell": 0.75, "scale": 0.5, "origin": [-2, 3, 0]}`,
		`{"cell": 1, "scale": 0.5, "origin": [-1.5, 3, 0]}`,
	}
	for sidecar in sidecars {
		dir := world_tile_test_dir(t, sidecar)
		defer os.remove_all(dir)
		roc_heap_test_begin()
		defer roc_heap_test_end()
		s: Seam
		fake_seam_init(&s, assets_dir = dir)
		defer fake_seam_shutdown(&s)

		lines := fake_step_with(&s, fake_load("land", "prefab/land"))

		testing.expectf(t, slice.equal(prefab_test_names(lines), []string{"prefab/land", "heightfield/land"}), "%v: lines %v", sidecar, lines)
		testing.expect_value(t, len(g_fake.packs.logged_tiles), 1)
		if len(lines) == 2 {
			testing.expect(t, lines[1].id != 0)
			testing.expect_value(t, g_fake.loaded_contents[1], Manifest_Content_Tag.Heightfield)
			whole := g_fake.loaded_heightfields[1]
			testing.expect_value(t, whole.columns, 6)
			testing.expect_value(t, whole.rows, 3)
		}
		want := []World_Grid_Square{{column = 0, row = 0, tile = .NoTile}, {column = 1, row = 0, tile = .NoTile}, {column = 2, row = 0, tile = .NoTile}}
		squares := g_fake.loaded_worlds[0].squares
		testing.expectf(t, slice.equal(squares, want), "%v: squares %v", sidecar, squares)
		fake_step_with(&s, fake_load("home", "chunk/land/0_0"))
		testing.expect_value(t, g_fake.loaded_contents[0], Manifest_Content_Tag.Plain)

		fake_step_with(&s, fake_unload("land"))
		_, held := heightfield_table_find(&g_fake.packs.heightfields, "heightfield/land")
		testing.expect(t, !held)
		fake_step_with(&s, fake_load("land", "prefab/land"))
		testing.expect_value(t, len(g_fake.packs.logged_tiles), 1)
	}
}

@(test)
test_world_tile_cut_says_why_a_heightfield_does_not_cut :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	field := Heightfield{columns = 257, rows = 129, cell = 1, origin = {-128, 0, 256}}
	step, corner, reason := world_tile_cut(128, &field)
	testing.expect_value(t, reason, "")
	testing.expect_value(t, step, 128)
	testing.expect_value(t, corner, [2]i32{-1, 2})

	field.cell = 3
	_, _, reason = world_tile_cut(128, &field)
	testing.expect_value(t, reason, "chunks.size 128 m is not a whole number of cells of 3 m")

	field.cell = 1
	field.origin = {-128, 0, 200}
	_, _, reason = world_tile_cut(128, &field)
	testing.expect_value(t, reason, "its origin (-128, 200) does not lie on a corner of the 128 m squares")
}

// The World's heightfield reads and decodes in a Load job, as any asset does.
@(test)
test_a_world_load_reads_its_heightfield_in_a_load_job :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := world_tile_test_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "land", {"prefab/land"})
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)

	testing.expect_value(t, len(finished), 1)
	// The Prefab's read job and the heightfield's.
	testing.expect_value(t, stats.jobs, 2)
	_, held := heightfield_table_find(&f.packs.heightfields, "heightfield/land")
	testing.expect(t, held)
}

// The job's failure is the one the World logs. No read runs again.
@(test)
test_a_world_logs_the_failure_of_its_heightfield_job :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	files["prefabs/land.json"] = transmute([]byte)string(WORLD_TILE_TEST)
	files["heightfields/land.png"] = transmute([]byte)string("not a png")
	files["heightfields/land.json"] = transmute([]byte)string(WORLD_TILE_TEST_SIDECAR)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "land", {"prefab/land"})
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)

	testing.expect_value(t, len(finished), 1)
	testing.expect(t, "heightfield/land" in f.packs.logged_assets)
	testing.expect_value(t, len(f.packs.uploads.failed), 0)
}

World_Tile_Run :: struct {
	lines:   [][]Manifest_Line,
	squares: []World_Grid_Square,
	tiles:   []Fake_Heightfield,
}

// Loads the World, then each Chunk, through the Seam.
world_tile_test_run :: proc(dir: string, workers: int) -> (run: World_Tile_Run) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: Seam
	fake_seam_init(&s, assets_dir = dir, workers = workers)
	defer fake_seam_shutdown(&s)
	lines := make([dynamic][]Manifest_Line, context.temp_allocator)
	tiles := make([dynamic]Fake_Heightfield, context.temp_allocator)

	append(&lines, slice.clone(fake_step_with(&s, fake_load("land", "prefab/land")), context.temp_allocator))
	run.squares = g_fake.loaded_worlds[0].squares
	for square in ([]string{"chunk/land/-1_0", "chunk/land/0_0", "chunk/land/1_0"}) {
		append(&lines, slice.clone(fake_step_with(&s, fake_load(square, square)), context.temp_allocator))
		append(&tiles, g_fake.loaded_heightfields[0])
	}
	run.lines, run.tiles = lines[:], tiles[:]
	return
}

@(test)
test_a_world_with_a_heightfield_gives_equal_manifests_and_tiles_with_0_and_n_workers :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := world_tile_test_dir(t)
	defer os.remove_all(dir)

	want := world_tile_test_run(dir, workers = 0)
	got := world_tile_test_run(dir, workers = LOAD_POOL_TEST_WORKERS)

	testing.expect_value(t, len(want.lines), 4)
	testing.expect_value(t, len(got.lines), len(want.lines))
	for lines, i in want.lines {
		if i >= len(got.lines) { break }
		testing.expectf(t, slice.equal(got.lines[i], lines), "Load %v gives %v, want %v", i, got.lines[i], lines)
	}
	testing.expectf(t, slice.equal(got.squares, want.squares), "squares %v, want %v", got.squares, want.squares)
	testing.expect_value(t, len(got.tiles), len(want.tiles))
	for tile, i in want.tiles {
		if i >= len(got.tiles) { break }
		testing.expect_value(t, got.tiles[i].columns, tile.columns)
		testing.expect_value(t, got.tiles[i].origin, tile.origin)
		testing.expectf(t, slice.equal(got.tiles[i].values, tile.values), "tile %v gives %v, want %v", i, got.tiles[i].values, tile.values)
	}
	testing.expect_value(t, want.tiles[0].columns, 3)
}
