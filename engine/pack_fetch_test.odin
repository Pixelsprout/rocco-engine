#+test
package engine

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "system"

// The page's file system as a set of paths. A test calls fetch_fake_arrive
// where the browser would call back.
Fetch_Fake :: struct {
	held:    map[string]struct {},
	started: [dynamic]string,
	removed: [dynamic]string,
}

// files and held name paths below dir. Every file is listed, and only the
// held ones are in the page's file system.
fetch_fake_attach :: proc(p: ^Packs, fake: ^Fetch_Fake, dir: string, files: []string, held: ..string) {
	fake.held = make(map[string]struct {}, context.temp_allocator)
	fake.started = make([dynamic]string, context.temp_allocator)
	fake.removed = make([dynamic]string, context.temp_allocator)
	listed := make([]string, len(files), context.temp_allocator)
	for file, i in files {
		listed[i] = fmt.tprintf("%v/%v", dir, file)
	}
	for file in held {
		fake.held[fmt.tprintf("%v/%v", dir, file)] = {}
	}
	p.uploads.fetcher = {
		ctx = fake,
		files = listed,
		held = proc(ctx: rawptr, path: string) -> bool {
			return path in (^Fetch_Fake)(ctx).held
		},
		start = proc(ctx: rawptr, path: string) {
			append(&(^Fetch_Fake)(ctx).started, strings.clone(path, context.temp_allocator))
		},
		remove = proc(ctx: rawptr, path: string) {
			fake := (^Fetch_Fake)(ctx)
			append(&fake.removed, strings.clone(path, context.temp_allocator))
			delete_key(&fake.held, path)
		},
	}
}

fetch_fake_arrive :: proc(p: ^Packs, fake: ^Fetch_Fake, path: string, ok: bool) {
	if ok {
		fake.held[strings.clone(path, context.temp_allocator)] = {}
	}
	pack_fetch_arrived(p, path, ok)
}

fetch_mesh_dir :: proc(t: ^testing.T) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/b.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	return temp_assets_dir(t, files)
}

@(test)
test_a_load_fetches_a_file_the_page_does_not_hold_and_removes_it_after_its_read :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := fetch_mesh_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"meshes/a.glb"})
	path := fmt.tprintf("%v/meshes/a.glb", dir)

	pack_request(&f.packs, "room", {"mesh/a"})
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 0)
	testing.expect_value(t, stats.jobs, 0)
	testing.expect(t, stats.fetching)
	testing.expect(t, slice.equal(fake.started[:], []string{path}))

	finished, stats = pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 0)
	testing.expect_value(t, len(fake.started), 1)

	fetch_fake_arrive(&f.packs, &fake, path, true)
	finished, stats = pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	testing.expect(t, !stats.fetching)
	testing.expect(t, finished[0].lines[0].id != 0)
	testing.expect(t, slice.equal(fake.removed[:], []string{path}))
	testing.expect_value(t, len(f.packs.uploads.fetches), 0)
}

@(test)
test_a_file_the_page_holds_loads_with_no_fetch_and_stays :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := fetch_mesh_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"meshes/a.glb"}, "meshes/a.glb")

	pack_request(&f.packs, "room", {"mesh/a"})
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	testing.expect(t, finished[0].lines[0].id != 0)
	testing.expect_value(t, len(fake.started), 0)
	testing.expect_value(t, len(fake.removed), 0)
}

@(test)
test_two_loads_that_need_one_file_make_one_fetch :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := fetch_mesh_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"meshes/a.glb"})
	path := fmt.tprintf("%v/meshes/a.glb", dir)

	pack_request(&f.packs, "A", {"mesh/a"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	pack_request(&f.packs, "B", {"mesh/a"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(fake.started), 1)

	fetch_fake_arrive(&f.packs, &fake, path, true)
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 2)
	testing.expect_value(t, stats.jobs, 1)
	testing.expect_value(t, finished[1].lines[0].id, finished[0].lines[0].id)
	testing.expect_value(t, len(fake.removed), 1)
}

@(test)
test_a_failed_fetch_retries_once_then_the_asset_gets_id_0_and_loaded_fires :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := fetch_mesh_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"meshes/a.glb", "meshes/b.glb"}, "meshes/b.glb")
	path := fmt.tprintf("%v/meshes/a.glb", dir)

	pack_request(&f.packs, "room", {"mesh/a", "mesh/b"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	fetch_fake_arrive(&f.packs, &fake, path, false)
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 0)
	testing.expect(t, stats.fetching)
	testing.expect(t, slice.equal(fake.started[:], []string{path, path}))

	fetch_fake_arrive(&f.packs, &fake, path, false)
	finished, stats = pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(fake.started), 2)
	testing.expect_value(t, len(finished), 1)
	testing.expect(t, !stats.fetching)
	testing.expect_value(t, finished[0].lines[0].id, 0)
	testing.expect(t, finished[0].lines[1].id != 0)
	testing.expect(t, "mesh/a" in f.packs.logged_assets)
	testing.expect_value(t, len(fake.removed), 0)
	testing.expect_value(t, len(f.packs.uploads.fetches), 0)
}

@(test)
test_a_fetch_that_fails_once_and_then_arrives_loads :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := fetch_mesh_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"meshes/a.glb"})
	path := fmt.tprintf("%v/meshes/a.glb", dir)

	pack_request(&f.packs, "room", {"mesh/a"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	fetch_fake_arrive(&f.packs, &fake, path, false)
	pack_upload_pass(&f.packs, context.temp_allocator)
	fetch_fake_arrive(&f.packs, &fake, path, true)
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	testing.expect(t, finished[0].lines[0].id != 0)
}

// An Unload cannot stop a fetch. The file goes when it arrives.
@(test)
test_an_unload_of_a_fetching_load_removes_the_file_when_it_arrives :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := fetch_mesh_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"meshes/a.glb"})
	path := fmt.tprintf("%v/meshes/a.glb", dir)

	pack_request(&f.packs, "room", {"mesh/a"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect(t, pack_unload(&f.packs, "room"))
	_, stats := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect(t, !stats.fetching)

	fetch_fake_arrive(&f.packs, &fake, path, true)
	finished, after := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 0)
	testing.expect_value(t, after.jobs, 0)
	testing.expect(t, slice.equal(fake.removed[:], []string{path}))
	testing.expect_value(t, len(f.packs.uploads.fetches), 0)
	testing.expect(t, !upload_has_mesh(&f, "mesh/a"))
}

@(test)
test_a_load_after_an_unload_takes_over_the_fetch_in_flight :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := fetch_mesh_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"meshes/a.glb"})
	path := fmt.tprintf("%v/meshes/a.glb", dir)

	pack_request(&f.packs, "A", {"mesh/a"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	pack_unload(&f.packs, "A")
	pack_request(&f.packs, "B", {"mesh/a"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(fake.started), 1)

	fetch_fake_arrive(&f.packs, &fake, path, true)
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	testing.expect_value(t, finished[0].pack, "B")
	testing.expect(t, finished[0].lines[0].id != 0)
	testing.expect_value(t, len(fake.removed), 1)
}

// A blocking pass keeps the job order of a native run, so a held file waits
// behind a fetch. A real-clock pass reads it at once.
@(test)
test_only_a_real_clock_pass_reads_a_held_file_behind_a_fetch :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := fetch_mesh_dir(t)
	defer os.remove_all(dir)
	for block in ([]bool{true, false}) {
		f: Upload_Fixture
		upload_fixture_init(&f, dir)
		fake: Fetch_Fake
		fetch_fake_attach(&f.packs, &fake, dir, {"meshes/a.glb", "meshes/b.glb"}, "meshes/b.glb")

		pack_request(&f.packs, "room", {"mesh/a", "mesh/b"})
		_, stats := pack_upload_pass(&f.packs, context.temp_allocator, block = block)
		testing.expect_value(t, stats.jobs, 0 if block else 1)
		upload_fixture_destroy(&f)
	}
}

@(test)
test_a_sound_waits_for_its_fetch_and_loads_with_the_manifest :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	files["sound/blip.wav"] = wav_make(1, {0, 8192, 16384})
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"sound/blip.wav"})
	path := fmt.tprintf("%v/sound/blip.wav", dir)

	pack_request(&f.packs, "room", {"sound/blip"})
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 0)
	testing.expect(t, stats.fetching)
	testing.expect(t, slice.equal(fake.started[:], []string{path}))

	fetch_fake_arrive(&f.packs, &fake, path, true)
	finished, _ = pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	testing.expect(t, finished[0].lines[0].id != 0)
	testing.expect(t, slice.equal(fake.removed[:], []string{path}))
}

@(test)
test_a_sky_fetches_each_of_its_faces :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	face := png_make(2, 2, PNG_RGBA, make([]byte, 2 * 2 * 4, context.temp_allocator))
	listed := make([dynamic]string, context.temp_allocator)
	for name in SKY_FACES {
		file := fmt.tprintf("sky/clear/%v.png", name)
		files[file] = face
		append(&listed, file)
	}
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, listed[:])

	pack_request(&f.packs, "room", {"sky/clear"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(fake.started), len(SKY_FACES))
	for path in slice.clone(fake.started[:], context.temp_allocator) {
		fetch_fake_arrive(&f.packs, &fake, path, true)
	}
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	testing.expect(t, finished[0].lines[0].id != 0)
	testing.expect_value(t, len(fake.removed), len(SKY_FACES))
}

@(test)
test_a_listed_folder_gives_its_files_and_subfolders_once_each :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := []string{"assets/meshes/tree.glb", "assets/sky/clear/px.png", "assets/sky/clear/nx.png", "assets/sky/dusk/px.png", "assets/skyline.txt"}

	sky, err := system.listed_dir(files, "assets/sky", context.temp_allocator)
	testing.expect_value(t, err, nil)
	testing.expect_value(t, len(sky), 2)
	want := [2]string{"clear", "dusk"}
	for entry, i in sky {
		testing.expect_value(t, entry.name, want[i])
		testing.expect_value(t, entry.type, system.File_Type.Directory)
	}
	clear, _ := system.listed_dir(files, "assets/sky/clear", context.temp_allocator)
	testing.expect_value(t, len(clear), 2)
	testing.expect_value(t, clear[0].type, system.File_Type.Regular)

	_, missing := system.listed_dir(files, "assets/sound", context.temp_allocator)
	testing.expect(t, missing != nil)
}

// A World reads its heightfield when its Load finishes, so the Load fetches
// the heightfield's files first.
@(test)
test_a_world_load_fetches_the_heightfield_of_the_world :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := world_tile_test_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"prefabs/land.json", "heightfields/land.png", "heightfields/land.json"}, "prefabs/land.json")

	pack_request(&f.packs, "land", {"prefab/land"})
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 0)
	testing.expect_value(t, len(fake.started), 2)
	for path in slice.clone(fake.started[:], context.temp_allocator) {
		fetch_fake_arrive(&f.packs, &fake, path, true)
	}
	finished, _ = pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	world, ok := pack_line_world(&f.packs, finished[0].lines[0])
	testing.expect(t, ok)
	testing.expect(t, ok && world.heightfield != 0)
	testing.expect_value(t, len(fake.removed), 2)
}

@(test)
test_a_world_whose_heightfield_fetch_fails_loads_with_no_heightfield :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := world_tile_test_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	fake: Fetch_Fake
	fetch_fake_attach(&f.packs, &fake, dir, {"prefabs/land.json", "heightfields/land.png", "heightfields/land.json"}, "prefabs/land.json", "heightfields/land.json")
	path := fmt.tprintf("%v/heightfields/land.png", dir)

	pack_request(&f.packs, "land", {"prefab/land"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	fetch_fake_arrive(&f.packs, &fake, path, false)
	pack_upload_pass(&f.packs, context.temp_allocator)
	fetch_fake_arrive(&f.packs, &fake, path, false)
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	world, ok := pack_line_world(&f.packs, finished[0].lines[0])
	testing.expect(t, ok && world.heightfield == 0)
	testing.expect(t, "heightfield/land" in f.packs.logged_assets)
	testing.expect_value(t, len(f.packs.uploads.failed), 0)
}
