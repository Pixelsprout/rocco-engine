#+test
package engine

import "base:intrinsics"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

// An empty directory that no other test of this run has. Each test starts with
// the same random seed, so the random part alone gives two tests one name. On
// Windows, a directory that one test removes then refuses the other test.
// Remove it with os.remove_all.
test_temp_dir :: proc(t: ^testing.T, name: string, loc := #caller_location) -> string {
	@(static) count: int
	pattern := fmt.tprintf("%v-%v-*", name, intrinsics.atomic_add(&count, 1))
	dir, err := os.make_directory_temp("", pattern, context.temp_allocator)
	if err != nil {
		testing.fail_now(t, fmt.tprintf("the temp directory %v: %v", pattern, err), loc)
	}
	return dir
}

// Each file path is relative to the new directory. Remove it with os.remove_all.
temp_assets_dir :: proc(t: ^testing.T, files: map[string][]byte, loc := #caller_location) -> string {
	dir := test_temp_dir(t, "rocco-assets", loc)
	for path, bytes in files {
		parts := strings.split(path, "/", context.temp_allocator)
		// Not make_directory_all: it starts at the root, and some sandboxes
		// refuse a mkdir of an existing folder above the ones they allow.
		folder := dir
		for part in parts[:len(parts) - 1] {
			folder, _ = os.join_path({folder, part}, context.temp_allocator)
			if os.exists(folder) {
				continue
			}
			if mkdir_err := os.make_directory(folder); mkdir_err != nil {
				_ = os.remove_all(dir)
				testing.fail_now(t, fmt.tprintf("temp_assets_dir: %v: %v", folder, mkdir_err), loc)
			}
		}
		full, _ := os.join_path({dir, path}, context.temp_allocator)
		if write_err := os.write_entire_file(full, bytes); write_err != nil {
			_ = os.remove_all(dir)
			testing.fail_now(t, fmt.tprintf("temp_assets_dir: %v: %v", full, write_err), loc)
		}
	}
	return dir
}

@(test)
test_mesh_names_on_disk_are_each_glb_stem_in_sorted_order :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["b.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["notes.txt"] = transmute([]byte)string("not a mesh")
	files["sub/c.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["sub/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["sub/deep/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["folder.glb/notes.txt"] = nil
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)

	names := mesh_names_on_disk(dir, context.temp_allocator)
	testing.expect(t, slice.equal(names, []string{"mesh/a", "mesh/b", "mesh/sub/a", "mesh/sub/c", "mesh/sub/deep/a"}))
}

@(test)
test_mesh_names_on_disk_have_the_mesh_prefix :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)

	names := mesh_names_on_disk(dir, context.temp_allocator)
	testing.expect(t, slice.equal(names, []string{"mesh/a"}))
}

@(test)
test_pack_kind_reads_the_mesh_prefix :: proc(t: ^testing.T) {
	testing.expect_value(t, pack_kind("mesh/a"), Asset_Kind.Mesh)
	testing.expect_value(t, pack_kind("primitive/cube"), Asset_Kind.Mesh)
	testing.expect_value(t, pack_kind("a"), Asset_Kind.Unknown)
	testing.expect_value(t, pack_kind("sky/day"), Asset_Kind.Sky)
}

@(test)
test_load_of_a_bare_mesh_name_gives_id_0 :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)

	table: Mesh_Table
	mesh_table_init(&table, SMALL_MESHES, context.allocator, context.allocator)
	defer mesh_table_destroy(&table)
	p: Packs
	packs_init(&p, dir, context.allocator)
	defer packs_destroy(&p)
	skies: Sky_Table
	images: Image_Table
	audio: Audio
	packs_attach(&p, &table, &skies, &images, &audio, context.allocator)

	lines, ok := pack_load(&p, "A", {"a", "mesh/a", "a"}, context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, lines[0].id, u32(0))
	testing.expect(t, lines[1].id != 0)
	testing.expect_value(t, lines[2].id, u32(0))
	testing.expect_value(t, len(p.logged_assets), 1)
	testing.expect_value(t, table.count, len(Primitive) + 1)
}

@(test)
test_pack_loads_nested_meshes_with_distinct_relative_names :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/ground/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/ground/deep/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)

	table: Mesh_Table
	mesh_table_init(&table, SMALL_MESHES + 3, context.allocator, context.allocator)
	defer mesh_table_destroy(&table)
	p: Packs
	packs_init(&p, dir, context.allocator)
	defer packs_destroy(&p)
	skies: Sky_Table
	images: Image_Table
	audio: Audio
	packs_attach(&p, &table, &skies, &images, &audio, context.allocator)

	names := []string{"mesh/a", "mesh/ground/a", "mesh/ground/deep/a"}
	lines, ok := pack_load(&p, "nested", names, context.temp_allocator)

	testing.expect(t, ok)
	testing.expect_value(t, len(lines), 3)
	for line, i in lines {
		testing.expect(t, line.id != 0)
		testing.expect_value(t, table.meshes[mesh_slot(line.id)].name, names[i])
	}
	testing.expect(t, lines[0].id != lines[1].id && lines[1].id != lines[2].id && lines[0].id != lines[2].id)
	testing.expect_value(t, len(p.logged_assets), 0)
}

when ODIN_OS != .Windows {
	@(test)
	test_mesh_discovery_does_not_follow_directory_link_cycles :: proc(t: ^testing.T) {
		files := make(map[string][]byte, context.temp_allocator)
		files["sub/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
		dir := temp_assets_dir(t, files)
		defer os.remove_all(dir)
		link, _ := os.join_path({dir, "sub", "loop"}, context.temp_allocator)
		err := os.symlink(dir, link)
		testing.expect_value(t, err, nil)
		if err != nil { return }

		names := mesh_names_on_disk(dir, context.temp_allocator)

		testing.expect(t, slice.equal(names, []string{"mesh/sub/a"}))
	}
}

@(test)
test_mesh_names_on_disk_of_a_missing_dir_are_empty :: proc(t: ^testing.T) {
	testing.expect_value(t, len(mesh_names_on_disk("no/such/rocco/dir", context.temp_allocator)), 0)
}

@(test)
test_mesh_load_file_adds_the_mesh_after_the_primitives :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)

	table: Mesh_Table
	mesh_table_init(&table, SMALL_MESHES, context.allocator, context.allocator)
	defer mesh_table_destroy(&table)
	id, _, ok := mesh_load_file(&table, dir, "mesh/a")

	testing.expect(t, ok)
	testing.expect_value(t, id, len(Primitive))
	testing.expect_value(t, table.meshes[len(Primitive)].name, "mesh/a")
	testing.expect_value(t, len(table.meshes[len(Primitive)].data.vertices), 3)
	testing.expect_value(t, len(table.meshes[len(Primitive)].data.indices), 3)
}

@(test)
test_mesh_load_file_that_fails_adds_nothing_and_gives_the_reason :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["bad.glb"] = transmute([]byte)string("not a glb")
	files["flat.glb"] = triangle_glb(`[{"attributes":{"POSITION":0},"indices":2}]`)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)

	table: Mesh_Table
	mesh_table_init(&table, SMALL_MESHES, context.allocator, context.allocator)
	defer mesh_table_destroy(&table)

	for name in ([]string{"mesh/bad", "mesh/flat", "mesh/gone"}) {
		_, reason, ok := mesh_load_file(&table, dir, name)
		testing.expectf(t, !ok, "expected %v to fail", name)
		testing.expect(t, reason != "")
	}
	testing.expect_value(t, table.count, len(Primitive))
}

@(test)
test_mesh_load_file_stops_at_mesh_capacity :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["b.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)

	table: Mesh_Table
	mesh_table_init(&table, SMALL_MESHES, context.allocator, context.allocator)
	defer mesh_table_destroy(&table)
	table.count = SMALL_MESHES - 1
	_, _, a_ok := mesh_load_file(&table, dir, "mesh/a")
	_, reason, b_ok := mesh_load_file(&table, dir, "mesh/b")

	testing.expect(t, a_ok)
	testing.expect(t, !b_ok)
	testing.expect_value(t, reason, fmt.tprintf("the mesh table is full at %v meshes", SMALL_MESHES))
	testing.expect_value(t, table.count, SMALL_MESHES)
	testing.expect_value(t, table.meshes[SMALL_MESHES - 1].name, "mesh/a")
}

@(test)
test_a_reloaded_mesh_gets_a_new_id_and_the_old_id_draws_the_fallback :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)

	table: Mesh_Table
	mesh_table_init(&table, SMALL_MESHES, context.allocator, context.allocator)
	defer mesh_table_destroy(&table)
	old, _, _ := mesh_load_file(&table, dir, "mesh/a")
	mesh_table_remove(&table, mesh_slot(old))
	fresh, _, _ := mesh_load_file(&table, dir, "mesh/a")

	testing.expect(t, fresh != old)
	_, fallback := mesh_resolve(&table, old, 4)
	testing.expect(t, fallback)
}
