#+test
package engine

import sg "../sokol-odin/sokol/gfx"
import "core:fmt"
import "core:os"
import "core:testing"

// Packs over tables that upload through fakes, so a pass makes images and
// buffers with no graphics device.
Upload_Fixture :: struct {
	meshes:  Mesh_Table,
	skies:   Sky_Table,
	images:  Image_Table,
	audio:   Audio,
	gpu:     Texture_Fake_GPU,
	packs:   Packs,
	buffers: int,
	live_buffers: int,
}

upload_fixture_init :: proc(f: ^Upload_Fixture, dir: string, meshes := 16, workers := 0) {
	mesh_table_init(&f.meshes, meshes, context.allocator, context.allocator)
	texture_fake_init(&f.meshes.texture_cache, &f.gpu)
	f.meshes.gpu = {ctx = f, create_buffer = upload_fake_buffer, destroy_buffer = upload_fake_buffer_destroy}
	f.meshes.uploaded = true
	sky_table_init(&f.skies, 4, context.allocator, context.allocator)
	image_table_init(&f.images, 4, context.allocator, context.allocator)
	f.skies.textures, f.images.textures = &f.meshes.texture_cache, &f.meshes.texture_cache
	f.skies.uploaded, f.images.uploaded = true, true
	audio_init(&f.audio, device = false)
	audio_tables_init(&f.audio, 4, 4, context.allocator, context.allocator)
	packs_init(&f.packs, dir, context.allocator)
	load_pool_start(&f.packs.uploads.pool, workers, context.allocator)
	packs_attach(&f.packs, &f.meshes, &f.skies, &f.images, &f.audio, context.allocator)
}

upload_fixture_destroy :: proc(f: ^Upload_Fixture) {
	packs_destroy(&f.packs)
	sky_table_destroy(&f.skies)
	image_table_destroy(&f.images)
	mesh_table_destroy(&f.meshes)
	audio_shutdown(&f.audio)
	texture_fake_destroy(&f.gpu)
}

upload_fake_buffer :: proc(ctx: rawptr, _: sg.Buffer_Desc) -> sg.Buffer {
	f := (^Upload_Fixture)(ctx)
	f.buffers += 1
	f.live_buffers += 1
	return {id = u32(f.buffers)}
}

upload_fake_buffer_destroy :: proc(ctx: rawptr, _: sg.Buffer) {
	f := (^Upload_Fixture)(ctx)
	f.live_buffers -= 1
}

// A real-clock pass with no time left: one job and one upload unit.
upload_pass_tight :: proc(f: ^Upload_Fixture) -> ([]Finished_Load, Upload_Pass_Stats) {
	return pack_upload_pass(&f.packs, context.temp_allocator, block = false, budget = 0)
}

upload_png :: proc(value: byte) -> []byte {
	return png_make(2, 2, PNG_RGBA, {value, 2, 3, 255, value, 2, 3, 255, value, 2, 3, 255, value, 2, 3, 255})
}

@(test)
test_a_tight_pass_runs_one_job_and_one_upload_unit_until_the_load_completes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = textured_glb(upload_png(1))
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	testing.expect(t, pack_request(&f.packs, "room", {"mesh/a"}))
	// The read job, then the decode job and the image, then the mesh's buffers.
	finished, stats := upload_pass_tight(&f)
	testing.expect_value(t, len(finished), 0)
	testing.expect_value(t, stats.jobs, 1)
	testing.expect_value(t, stats.units, 0)

	finished, stats = upload_pass_tight(&f)
	testing.expect_value(t, len(finished), 0)
	testing.expect_value(t, stats.jobs, 1)
	testing.expect_value(t, stats.units, 1)
	testing.expect_value(t, len(f.gpu.live_images), 1)

	// One buffer per pass. The mesh goes into its table with the last one.
	for buffer in 1 ..= len(Mesh_Buffer) {
		finished, stats = upload_pass_tight(&f)
		testing.expect_value(t, stats.jobs, 0)
		testing.expect_value(t, stats.units, 1)
		testing.expect_value(t, f.buffers, buffer)
		testing.expect_value(t, upload_has_mesh(&f, "mesh/a"), buffer == len(Mesh_Buffer))
	}
	testing.expect_value(t, len(finished), 1)
	if len(finished) == 0 { return }
	testing.expect_value(t, finished[0].pack, "room")
	mesh, ok := pack_line_mesh(&f.packs, finished[0].lines[0])
	testing.expect(t, ok)
	testing.expect(t, mesh.parts[0].texture.image.id != 0)
}

// A Pack Image has two GPU copies and a sky four: one per pass, then the
// asset goes into its table.
@(test)
test_a_tight_pass_uploads_one_image_of_a_pack_image_or_a_sky :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	files["images/coin.png"] = upload_png(3)
	face := png_make(2, 2, PNG_RGBA, make([]byte, 2 * 2 * 4, context.temp_allocator))
	for name in SKY_FACES {
		files[fmt.tprintf("sky/clear/%v.png", name)] = face
	}
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	Case :: struct {
		name:   string,
		copies: int,
	}
	for c in ([]Case{{"image/coin", 2}, {"sky/clear", TEXTURE_COPIES_MAX}}) {
		before := len(f.gpu.live_images)
		pack_request(&f.packs, c.name, {c.name})
		upload_pass_tight(&f) // read
		// The first of these passes also runs the decode.
		for copies in 1 ..= c.copies {
			_, stats := upload_pass_tight(&f)
			testing.expect_value(t, stats.units, 1)
			testing.expect_value(t, len(f.gpu.live_images) - before, copies)
		}
		finished, stats := upload_pass_tight(&f)
		testing.expect_value(t, stats.units, 1)
		testing.expect_value(t, len(finished), 1)
		testing.expect_value(t, len(f.gpu.live_images) - before, c.copies)
		if len(finished) == 1 {
			testing.expectf(t, finished[0].lines[0].id != 0, "%v has id 0", c.name)
		}
	}
}

// The mesh has two of its buffers when its Pack unloads.
@(test)
test_an_unload_of_a_loading_pack_destroys_the_buffers_of_its_mesh :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/plain.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	live := f.live_buffers

	pack_request(&f.packs, "room", {"mesh/plain"})
	upload_pass_tight(&f) // read, a buffer
	upload_pass_tight(&f) // a buffer
	testing.expect_value(t, f.live_buffers - live, 2)
	testing.expect(t, !upload_has_mesh(&f, "mesh/plain"))

	testing.expect(t, pack_unload(&f.packs, "room"))
	testing.expect_value(t, f.live_buffers, live)
}

// Two meshes whose glb files differ but whose PNG is the same.
upload_shared_texture_dir :: proc(t: ^testing.T) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = textured_glb(upload_png(1))
	files["meshes/b.glb"] = textured_glb(upload_png(1), material = `{"name":"other","pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}`)
	return temp_assets_dir(t, files)
}

upload_has_mesh :: proc(f: ^Upload_Fixture, name: string) -> bool {
	_, found := mesh_table_find(&f.meshes, name)
	return found
}

@(test)
test_two_loads_that_need_one_texture_key_decode_it_once :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_shared_texture_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "A", {"mesh/a"})
	pack_request(&f.packs, "B", {"mesh/b"})
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)

	testing.expect_value(t, len(finished), 2)
	// Two read jobs and one decode job.
	testing.expect_value(t, stats.jobs, 3)
	testing.expect_value(t, f.gpu.images_created, 1)
	a, _ := pack_line_mesh(&f.packs, finished[0].lines[0])
	b, _ := pack_line_mesh(&f.packs, finished[1].lines[0])
	testing.expect(t, a.parts[0].texture.image.id != 0)
	testing.expect_value(t, b.parts[0].texture.image, a.parts[0].texture.image)
}

@(test)
test_a_load_of_a_texture_key_the_cache_holds_runs_no_decode :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_shared_texture_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "A", {"mesh/a"})
	pack_upload_pass(&f.packs, context.temp_allocator)
	pack_request(&f.packs, "B", {"mesh/b"})
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)

	testing.expect_value(t, len(finished), 1)
	testing.expect_value(t, stats.jobs, 1)
	testing.expect_value(t, f.gpu.images_created, 1)
}

// Two skies whose six faces are the same PNG files.
upload_equal_skies_dir :: proc(t: ^testing.T) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	face := png_make(4, 4, PNG_RGBA, make([]byte, 4 * 4 * 4, context.temp_allocator))
	for name in SKY_FACES {
		files[fmt.tprintf("sky/one/%v.png", name)] = face
		files[fmt.tprintf("sky/two/%v.png", name)] = face
	}
	return temp_assets_dir(t, files)
}

@(test)
test_two_loads_of_equal_skies_decode_them_once :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_equal_skies_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "A", {"sky/one"})
	pack_request(&f.packs, "B", {"sky/two"})
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)

	testing.expect_value(t, len(finished), 2)
	// Two read jobs and one decode job.
	testing.expect_value(t, stats.jobs, 3)
	testing.expect_value(t, f.gpu.images_created, TEXTURE_COPIES_MAX)
	one, one_ok := sky_resolve(&f.skies, finished[0].lines[0].id)
	two, two_ok := sky_resolve(&f.skies, finished[1].lines[0].id)
	testing.expect(t, one_ok && two_ok)
	testing.expect(t, one.shared != nil && one.shared == two.shared)
}

// The second sky's key is in the cache, so it needs no decode and gets the
// first sky's images and lighting levels.
@(test)
test_a_load_of_a_sky_the_cache_holds_runs_no_decode :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_equal_skies_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "A", {"sky/one"})
	first, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	pack_request(&f.packs, "B", {"sky/two"})
	second, stats := pack_upload_pass(&f.packs, context.temp_allocator)

	testing.expect_value(t, stats.jobs, 1)
	one, _ := sky_resolve(&f.skies, first[0].lines[0].id)
	two, two_ok := sky_resolve(&f.skies, second[0].lines[0].id)
	testing.expect(t, two_ok)
	testing.expect(t, two.shared == one.shared)
	testing.expect_value(t, two.specular.image, one.specular.image)
	testing.expect_value(t, two.specular_max_lod, one.specular_max_lod)
	testing.expect(t, one.specular_max_lod > 0)
}

// Both meshes wait for one texture, so both are ready when it uploads. The
// older Load's mesh goes first.
@(test)
test_upload_units_come_from_the_oldest_load_first :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_shared_texture_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "A", {"mesh/a"})
	pack_request(&f.packs, "B", {"mesh/b"})
	upload_pass_tight(&f) // read a
	upload_pass_tight(&f) // read b
	_, stats := upload_pass_tight(&f) // decode, then the texture image
	testing.expect_value(t, stats.units, 1)
	testing.expect(t, !upload_has_mesh(&f, "mesh/a") && !upload_has_mesh(&f, "mesh/b"))

	finished: []Finished_Load
	for _ in Mesh_Buffer {
		finished, _ = upload_pass_tight(&f)
	}
	testing.expect(t, upload_has_mesh(&f, "mesh/a"))
	testing.expect(t, !upload_has_mesh(&f, "mesh/b"))
	testing.expect_value(t, len(finished), 1)
	if len(finished) == 1 {
		testing.expect_value(t, finished[0].pack, "A")
	}

	for _ in Mesh_Buffer {
		finished, _ = upload_pass_tight(&f)
	}
	testing.expect_value(t, len(finished), 1)
	if len(finished) == 1 {
		testing.expect_value(t, finished[0].pack, "B")
	}
}

// A complete Load waits for an older one that is not.
@(test)
test_a_complete_load_waits_for_the_older_loads :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_shared_texture_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "A", {"mesh/a"})
	pack_request(&f.packs, "B", {"primitive/cube"})
	finished, _ := upload_pass_tight(&f)
	testing.expect_value(t, len(finished), 0)

	finished, _ = pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 2)
	testing.expect_value(t, finished[0].pack, "A")
	testing.expect_value(t, finished[1].pack, "B")
}

// The read of a is done and the decode waits. b still needs the decode.
@(test)
test_an_unload_of_a_loading_pack_frees_its_results_and_a_decode_goes_to_the_live_load :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_shared_texture_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "A", {"mesh/a"})
	pack_request(&f.packs, "B", {"mesh/b"})
	upload_pass_tight(&f)
	upload_pass_tight(&f)
	testing.expect(t, pack_unload(&f.packs, "A"))

	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	testing.expect_value(t, finished[0].pack, "B")
	testing.expect_value(t, stats.jobs, 1)
	testing.expect(t, !upload_has_mesh(&f, "mesh/a"))
	b, _ := pack_line_mesh(&f.packs, finished[0].lines[0])
	testing.expect(t, b.parts[0].texture.image.id != 0)
	testing.expect(t, pack_unload(&f.packs, "B"))
	testing.expect_value(t, len(f.gpu.live_images), 0)
}

@(test)
test_an_unload_of_a_loading_pack_releases_each_asset_it_uploaded :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/plain.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/textured.glb"] = textured_glb(upload_png(5))
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "room", {"mesh/plain", "mesh/textured"})
	upload_pass_tight(&f) // read plain
	upload_pass_tight(&f) // a buffer of plain, read textured
	upload_pass_tight(&f) // a buffer of plain, decode
	upload_pass_tight(&f) // the last buffer of plain
	upload_pass_tight(&f) // the texture image
	testing.expect(t, upload_has_mesh(&f, "mesh/plain"))
	testing.expect_value(t, len(f.gpu.live_images), 1)

	testing.expect(t, pack_unload(&f.packs, "room"))
	testing.expect(t, !upload_has_mesh(&f, "mesh/plain"))
	testing.expect_value(t, len(f.gpu.live_images), 0)
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 0)
	testing.expect_value(t, stats, Upload_Pass_Stats{})
}

// A pack that holds the mesh unloads while a Load waits for it, so the Load
// keeps it.
@(test)
test_a_loading_pack_keeps_an_asset_another_pack_unloads :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/plain.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/textured.glb"] = textured_glb(upload_png(5))
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "first", {"mesh/plain"})
	first, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	pack_request(&f.packs, "second", {"mesh/plain", "mesh/textured"})
	upload_pass_tight(&f)
	testing.expect(t, pack_unload(&f.packs, "first"))
	second, _ := pack_upload_pass(&f.packs, context.temp_allocator)

	testing.expect_value(t, second[0].lines[0].id, first[0].lines[0].id)
	testing.expect(t, upload_has_mesh(&f, "mesh/plain"))
}

@(test)
test_the_pass_records_the_peak_bytes_that_wait_for_upload :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_shared_texture_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	_, idle := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, idle.peak_bytes, 0)
	pack_request(&f.packs, "A", {"mesh/a"})
	_, read := upload_pass_tight(&f)
	testing.expect(t, read.peak_bytes > 0)
	_, rest := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect(t, rest.peak_bytes >= read.peak_bytes)
	_, after := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, after.peak_bytes, 0)
}

// The pass sums the Span ticks of each job result it takes.
@(test)
test_the_pass_records_how_long_the_jobs_it_takes_ran :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_shared_texture_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	_, idle := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, idle.job_time, 0)
	pack_request(&f.packs, "A", {"mesh/a"})
	_, read := upload_pass_tight(&f)
	testing.expect_value(t, read.jobs, 1)
	testing.expect(t, read.job_time > 0)
	_, after := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect(t, after.job_time > 0)
	_, done := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, done.job_time, 0)
}

// Prefabs, Images, skies and heightfields, and a Prefab's names, all come
// through jobs, with the Manifest of the synchronous Load.
@(test)
test_every_kind_but_sounds_loads_through_jobs_with_the_synchronous_manifest :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = textured_glb(upload_png(1))
	files["meshes/broken.glb"] = transmute([]byte)string("not a glb")
	// The PNG's size reads, but its pixels do not decode.
	bad_png := upload_png(9)
	bad_png[len(bad_png) - 20] ~= 0xff
	files["meshes/smudged.glb"] = textured_glb(bad_png)
	files["images/coin.png"] = png_make(3, 2, PNG_RGBA, make([]byte, 3 * 2 * 4, context.temp_allocator))
	files["images/broken.png"] = transmute([]byte)string("not a png")
	face := png_make(2, 2, PNG_RGBA, make([]byte, 2 * 2 * 4, context.temp_allocator))
	for name in SKY_FACES {
		files[fmt.tprintf("sky/clear/%v.png", name)] = face
	}
	files["heightfields/hill.png"] = png_make(2, 2, PNG_GRAY, {0, 1, 2, 3})
	files["heightfields/hill.json"] = transmute([]byte)string(`{"cell":1,"scale":1,"origin":[0,0,0]}`)
	files["sound/blip.wav"] = wav_make(1, {0, 8192, 16384})
	files["prefabs/house.json"] = transmute([]byte)string(`{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "A", "draw": {"mesh": "mesh/a"}},
  {"id": "0000000000000002", "name": "Porch", "prefab": "prefab/porch"}]}`)
	files["prefabs/porch.json"] = transmute([]byte)string(`{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000003", "name": "Broken", "draw": {"mesh": "mesh/broken"}},
  {"id": "0000000000000004", "name": "Gone", "draw": {"mesh": "mesh/gone"}},
  {"id": "0000000000000005", "name": "Blip", "speaker": {"sound": "sound/blip", "gain": 1, "pitch": 1, "range": 4, "repeat": "loop"}},
  {"id": "0000000000000006", "name": "Back", "prefab": "prefab/house"}]}`)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	names := []string{"prefab/house", "mesh/smudged", "image/coin", "image/broken", "sky/clear", "heightfield/hill", "mystery/x"}

	sync: Upload_Fixture
	upload_fixture_init(&sync, dir)
	defer upload_fixture_destroy(&sync)
	want, _ := pack_load(&sync.packs, "room", names, context.temp_allocator)

	jobs: Upload_Fixture
	upload_fixture_init(&jobs, dir)
	defer upload_fixture_destroy(&jobs)
	pack_request(&jobs.packs, "room", names)
	finished, stats := pack_upload_pass(&jobs.packs, context.temp_allocator)

	testing.expect_value(t, len(finished), 1)
	got := finished[0].lines
	testing.expect_value(t, len(got), len(want))
	for line, i in want {
		if i >= len(got) { break }
		testing.expect_value(t, got[i].name, line.name)
		testing.expect_value(t, got[i].id != 0, line.id != 0)
	}
	// Reads of house, porch, a, broken, smudged, coin, the broken Image,
	// clear and hill, and decodes of the textures of a and smudged, coin, the
	// broken Image and clear.
	testing.expect_value(t, stats.jobs, 14)
	for name in sync.packs.logged_assets {
		testing.expectf(t, name in jobs.packs.logged_assets, "%v is not logged", name)
	}
	testing.expect_value(t, len(jobs.packs.logged_assets), len(sync.packs.logged_assets))
	for line in got {
		if line.name == "image/coin" {
			w, h := pack_line_size(&jobs.packs, line)
			testing.expect_value(t, [2]u32{w, h}, [2]u32{3, 2})
		}
	}
}

// The fixture's destroy checks that no image and no memory is left.
@(test)
test_packs_destroy_frees_the_jobs_and_images_of_a_loading_pack :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := upload_shared_texture_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)

	pack_request(&f.packs, "A", {"mesh/a"})
	pack_request(&f.packs, "B", {"mesh/b"})
	upload_pass_tight(&f)
	upload_pass_tight(&f)
	upload_pass_tight(&f)
	testing.expect_value(t, len(f.gpu.live_images), 1)
}
