#+test
package engine

import sg "../sokol-odin/sokol/gfx"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import "system"

// What one start of a game did with the texture of mesh/a.
Import_Start :: struct {
	counts: Import_Counts,
	format: sg.Pixel_Format,
	hash:   u64,
}

import_test_png :: proc(shade: byte = 0) -> []byte {
	rgba := bc7_test_pixels(16, 16)
	for i := 0; i < len(rgba); i += 4 {
		rgba[i] += shade
	}
	return png_make(16, 16, PNG_RGBA, rgba)
}

import_test_glb :: proc(png: []byte) -> []byte {
	return textured_glb(png, texture = `{"source":0,"sampler":0}`, samplers = `"samplers":[` + LINEAR_MIPS + `],`)
}

import_test_assets :: proc(t: ^testing.T, glb: []byte) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = glb
	return temp_assets_dir(t, files)
}

// The end of a start waits until its copies are in the folder.
import_test_start :: proc(t: ^testing.T, assets, cache: string, workers := 0, version: u32 = IMPORT_VERSION, limit: i64 = IMPORT_CACHE_LIMIT, page := false) -> (start: Import_Start) {
	f: Upload_Fixture
	upload_fixture_init(&f, assets, workers = workers)
	defer upload_fixture_destroy(&f)
	f.meshes.texture_cache.gpu_bc7 = true
	import_cache_init(&f.packs.uploads.imports, {dir = cache, page = page}, context.allocator)
	f.packs.uploads.imports.version, f.packs.uploads.imports.limit = version, limit

	pack_request(&f.packs, "room", {"mesh/a"})
	finished, _ := pack_upload_pass(&f.packs, context.temp_allocator)
	testing.expect_value(t, len(finished), 1)
	testing.expect_value(t, len(f.gpu.image_hashes), 1)
	start.counts = f.packs.uploads.imports.counts
	for id, hash in f.gpu.image_hashes {
		start.format, start.hash = f.gpu.image_formats[id], hash
	}
	return
}

import_test_files :: proc(cache: string) -> []string {
	files, _ := os.read_all_directory_by_path(cache, context.temp_allocator)
	names := make([]string, len(files), context.temp_allocator)
	for file, i in files {
		names[i] = file.name
	}
	slice.sort(names)
	return names
}

import_test_age :: proc(t: ^testing.T, cache, name: string, age: time.Duration) {
	then := time.time_add(time.now(), -age)
	testing.expect_value(t, os.change_times(fmt.tprintf("%v/%v", cache, name), then, then), nil)
}

@(test)
test_a_second_start_reads_the_copy_of_the_first_and_uploads_the_same_bytes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for workers in ([]int{0, 2}) {
		assets := import_test_assets(t, import_test_glb(import_test_png()))
		defer os.remove_all(assets)
		cache := test_temp_dir(t, "rocco-imports")
		defer os.remove_all(cache)

		first := import_test_start(t, assets, cache, workers)
		testing.expect_value(t, first.counts, Import_Counts{made = 1})
		testing.expect_value(t, first.format, sg.Pixel_Format.BC7_SRGBA)
		second := import_test_start(t, assets, cache, workers)
		testing.expect_value(t, second.counts, Import_Counts{read = 1})
		testing.expect_value(t, second.format, first.format)
		testing.expect_value(t, second.hash, first.hash)
	}
}

@(test)
test_an_edited_png_and_a_new_converter_version_do_not_read_the_old_copy :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	before := import_test_assets(t, import_test_glb(import_test_png()))
	defer os.remove_all(before)
	after := import_test_assets(t, import_test_glb(import_test_png(shade = 40)))
	defer os.remove_all(after)
	cache := test_temp_dir(t, "rocco-imports")
	defer os.remove_all(cache)

	old := import_test_start(t, before, cache)
	edited := import_test_start(t, after, cache)
	testing.expect_value(t, edited.counts, Import_Counts{made = 1})
	testing.expect(t, edited.hash != old.hash)
	testing.expect_value(t, import_test_start(t, before, cache, version = IMPORT_VERSION + 1).counts, Import_Counts{made = 1})
	testing.expect_value(t, len(import_test_files(cache)), 3)
	testing.expect_value(t, import_test_start(t, before, cache), Import_Start{{read = 1}, old.format, old.hash})
}

@(test)
test_each_choice_that_changes_the_blocks_has_its_own_copy :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c: Import_Cache
	import_cache_init(&c, {dir = "/imports"}, context.allocator)
	defer import_cache_destroy(&c)
	png := import_test_png()
	seen := make(map[string]struct {}, context.temp_allocator)
	for role in ([]Texture_Role{.Linear, .Srgb}) {
		for mipmaps in ([]bool{false, true}) {
			for cutoff in ([]f32{0, 0.5, 0.6}) {
				if cutoff > 0 && !mipmaps { continue }
				seen[import_copy_of(&c, texture_key(png, role, mipmaps, cutoff), context.temp_allocator).path] = {}
			}
		}
	}
	testing.expect_value(t, len(seen), 8)
	testing.expect_value(t, import_copy_of(&c, texture_key(png, .Srgb, true, nearest = true), context.temp_allocator).path, "")
}

@(test)
test_a_damaged_or_cut_off_copy_is_made_again :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	assets := import_test_assets(t, import_test_glb(import_test_png()))
	defer os.remove_all(assets)
	cache := test_temp_dir(t, "rocco-imports")
	defer os.remove_all(cache)
	want := import_test_start(t, assets, cache)
	files := import_test_files(cache)
	if !testing.expect_value(t, len(files), 1) { return }
	path := fmt.tprintf("%v/%v", cache, files[0])
	good, _ := os.read_entire_file(path, context.temp_allocator)

	flip :: proc(good: []byte, at: int) -> []byte {
		bytes := slice.clone(good, context.temp_allocator)
		bytes[at] ~= 1
		return bytes
	}
	longer := make([]byte, len(good) + 16, context.temp_allocator)
	copy(longer, good)
	cases := [][]byte{{}, good[:20], good[:IMPORT_HEADER_BYTES], good[:len(good) - 1], longer, flip(good, 0), flip(good, 12), flip(good, IMPORT_HEADER_BYTES), flip(good, len(good) - 1)}
	for bytes, i in cases {
		testing.expect_value(t, os.write_entire_file(path, bytes), nil)
		again := import_test_start(t, assets, cache)
		testing.expectf(t, again == Import_Start{{made = 1}, want.format, want.hash}, "case %v: %v", i, again)
		now, _ := os.read_entire_file(path, context.temp_allocator)
		testing.expectf(t, string(now) == string(good), "case %v did not repair the copy", i)
	}
}

// A file has the name of the folder, which no system lets a program write into.
@(test)
test_a_game_loads_when_the_host_cannot_write_the_folder :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	assets := import_test_assets(t, import_test_glb(import_test_png()))
	defer os.remove_all(assets)
	dir := test_temp_dir(t, "rocco-imports")
	defer os.remove_all(dir)
	blocked := fmt.tprintf("%v/file", dir)
	testing.expect_value(t, os.write_entire_file(blocked, transmute([]byte)string("mine")), nil)

	for _ in 0 ..< 2 {
		start := import_test_start(t, assets, blocked)
		testing.expect_value(t, start.counts, Import_Counts{made = 1})
		testing.expect_value(t, start.format, sg.Pixel_Format.BC7_SRGBA)
	}
	bytes, _ := os.read_entire_file(blocked, context.temp_allocator)
	testing.expect_value(t, string(bytes), "mine")
}

@(test)
test_a_cache_over_its_limit_loses_the_copies_with_the_oldest_last_use :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cache := test_temp_dir(t, "rocco-imports")
	defer os.remove_all(cache)
	assets: [3]string
	copies: [3]string
	defer for dir in assets { os.remove_all(dir) }
	size: i64
	for &dir, i in assets {
		dir = import_test_assets(t, import_test_glb(import_test_png(shade = byte(i * 20))))
	}
	for i in 0 ..< 2 {
		before := import_test_files(cache)
		import_test_start(t, assets[i], cache)
		for name in import_test_files(cache) {
			if !slice.contains(before, name) { copies[i] = name }
		}
	}
	info, _ := os.stat(fmt.tprintf("%v/%v", cache, copies[0]), context.temp_allocator)
	size = info.size
	import_test_age(t, cache, copies[0], 3 * time.Hour)
	import_test_age(t, cache, copies[1], 2 * time.Hour)

	// The read makes the oldest copy the newest.
	testing.expect_value(t, import_test_start(t, assets[0], cache).counts, Import_Counts{read = 1})
	import_test_start(t, assets[2], cache, limit = 2 * size)
	testing.expect_value(t, len(import_test_files(cache)), 2)
	testing.expect_value(t, import_test_start(t, assets[0], cache).counts, Import_Counts{read = 1})
	testing.expect_value(t, import_test_start(t, assets[2], cache).counts, Import_Counts{read = 1})
	testing.expect_value(t, import_test_start(t, assets[1], cache).counts, Import_Counts{made = 1})
}

// An earlier run can end before it checks the limit.
@(test)
test_a_start_that_only_reads_copies_checks_the_limit :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	assets := import_test_assets(t, import_test_glb(import_test_png()))
	defer os.remove_all(assets)
	cache := test_temp_dir(t, "rocco-imports")
	defer os.remove_all(cache)
	import_test_start(t, assets, cache)
	testing.expect_value(t, len(import_test_files(cache)), 1)
	testing.expect_value(t, import_test_start(t, assets, cache, limit = 0).counts, Import_Counts{read = 1})
	testing.expect_value(t, len(import_test_files(cache)), 0)
}

// The Web Workers of a page save the copies, so the host must not.
@(test)
test_a_page_counts_its_textures_and_writes_no_file :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	assets := import_test_assets(t, import_test_glb(import_test_png()))
	defer os.remove_all(assets)
	cache := test_temp_dir(t, "rocco-imports")
	defer os.remove_all(cache)
	testing.expect_value(t, import_test_start(t, assets, cache, limit = 0, page = true).counts, Import_Counts{made = 1})
	testing.expect_value(t, len(import_test_files(cache)), 0)
}

// Two games can check the limit of one cache at the same time.
@(test)
test_a_copy_that_another_game_deleted_counts_as_deleted :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cache := test_temp_dir(t, "rocco-imports")
	defer os.remove_all(cache)
	testing.expect_value(t, system.delete_file(fmt.tprintf("%v/gone", cache)), nil)
}

// A person can name any folder in ROCCO_IMPORT_CACHE.
@(test)
test_the_limit_deletes_only_the_files_of_the_host :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cache := test_temp_dir(t, "rocco-imports")
	defer os.remove_all(cache)
	name := strings.concatenate({strings.repeat("0a", 32, context.temp_allocator), IMPORT_SUFFIX}, context.temp_allocator)
	stale, fresh := fmt.tprintf("%v.1.tmp", name), fmt.tprintf("%v.2.tmp", name)
	kept := []string{"notes.txt", "photo.bc7", "a.tmp", fmt.tprintf("%v.old", name), fresh}
	for file in kept {
		testing.expect_value(t, os.write_entire_file(fmt.tprintf("%v/%v", cache, file), transmute([]byte)string("1234")), nil)
	}
	for file in ([]string{name, stale}) {
		testing.expect_value(t, os.write_entire_file(fmt.tprintf("%v/%v", cache, file), transmute([]byte)string("1234")), nil)
	}
	for file in ([]string{"notes.txt", "photo.bc7", "a.tmp", stale}) {
		import_test_age(t, cache, file, 2 * IMPORT_TEMP_AGE)
	}

	import_cache_prune(cache, 0)
	slice.sort(kept)
	testing.expect(t, slice.equal(import_test_files(cache), kept))
}

@(test)
test_the_import_cache_is_in_the_cache_folder_of_the_person :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	home := proc(name: string) -> string {return "/home/ana" if name == "HOME" else ""}
	xdg := proc(name: string) -> string {return "/caches" if name == "XDG_CACHE_HOME" else "/home/ana"}
	xdg_relative := proc(name: string) -> string {return "caches" if name == "XDG_CACHE_HOME" else "/home/ana"}
	windows := proc(name: string) -> string {return `C:\Users\ana\AppData\Local` if name == "LOCALAPPDATA" else `C:\no`}
	none := proc(name: string) -> string {return ""}
	cases := []struct {
		folder: string,
		mode:   Run_Mode,
		frames: int,
		system: Person_System,
		get:    proc(name: string) -> string,
		want:   Import_Place,
	} {
		{"", .Real_Clock, 0, .MacOS, home, {dir = "/home/ana/Library/Caches/rocco/imports"}},
		{"", .Real_Clock, 0, .Other, home, {dir = "/home/ana/.cache/rocco/imports"}},
		{"", .Real_Clock, 0, .Other, xdg, {dir = "/caches/rocco/imports"}},
		{"", .Real_Clock, 0, .Other, xdg_relative, {dir = "/home/ana/.cache/rocco/imports"}},
		{"", .Real_Clock, 0, .Windows, windows, {dir = `C:\Users\ana\AppData\Local/rocco/imports`}},
		{"", .Real_Clock, 0, .MacOS, none, {problem = "HOME is not set"}},
		{"", .Real_Clock, 0, .Windows, none, {problem = "LOCALAPPDATA is not set"}},
		{"/tmp/i", .Real_Clock, 0, .MacOS, home, {dir = "/tmp/i"}},
		{"/tmp/i", .Lockstep, 0, .MacOS, home, {dir = "/tmp/i"}},
		{"", .Real_Clock, 60, .MacOS, home, {}},
		{"/tmp/i", .Real_Clock, 60, .MacOS, home, {dir = "/tmp/i"}},
		{"", .Lockstep, 0, .MacOS, home, {}},
		{"", .Headless, 0, .MacOS, home, {}},
	}
	for c in cases {
		testing.expect_value(t, import_place(c.folder, c.mode, c.frames, c.system, c.get), c.want)
	}
}
