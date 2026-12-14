#+test
package engine

import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

// Slot 0 and two Images.
SMALL_IMAGES :: 3

@(test)
test_image_table_holds_its_capacity_and_refuses_the_next_image :: proc(t: ^testing.T) {
	table: Image_Table
	image_table_init(&table, SMALL_IMAGES, context.allocator, context.allocator)
	defer image_table_destroy(&table)

	for name in ([]string{"image/a", "image/b"}) {
		_, ok := image_table_add(&table, strings.clone(name), 1, 1, nil)
		testing.expectf(t, ok, "expected %v to fit", name)
	}
	testing.expect(t, image_table_full(&table))
	_, ok := image_table_add(&table, "image/c", 1, 1, nil)
	testing.expect(t, !ok)
	_, reason, loaded := image_load_file(&table, NO_ASSETS_DIR, "image/c")
	testing.expect(t, !loaded)
	testing.expect_value(t, reason, "the Image table is full at 2 Images")

	old := image_id(&table, SMALL_IMAGES - 1)
	image_table_remove(&table, SMALL_IMAGES - 1)
	_, found := image_lookup(&table, old)
	testing.expect(t, !found)
	slot, refilled := image_table_add(&table, strings.clone("image/d"), 1, 1, nil)
	testing.expect(t, refilled)
	testing.expect_value(t, slot, SMALL_IMAGES - 1)
	testing.expect(t, image_id(&table, slot) != old)
}

@(test)
test_image_lookup_finds_nothing_for_id_0_or_an_id_past_the_table :: proc(t: ^testing.T) {
	table: Image_Table
	image_table_init(&table, SMALL_IMAGES, context.allocator, context.allocator)
	defer image_table_destroy(&table)

	_, zero := image_lookup(&table, 0)
	testing.expect(t, !zero)
	_, past := image_lookup(&table, SMALL_IMAGES)
	testing.expect(t, !past)
}

@(test)
test_image_names_on_disk_are_each_png_stem_with_the_image_prefix_in_sorted_order :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["b.png"] = png_make(1, 1, PNG_RGBA, {0, 0, 0, 255})
	files["a.png"] = png_make(1, 1, PNG_RGBA, {0, 0, 0, 255})
	files["notes.txt"] = transmute([]byte)string("not an image")
	files["sub/c.png"] = png_make(1, 1, PNG_RGBA, {0, 0, 0, 255})
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)

	names := image_names_on_disk(dir, context.temp_allocator)
	testing.expect(t, slice.equal(names, []string{"image/a", "image/b"}))
}

@(test)
test_image_load_file_keeps_the_size_and_bleeds_the_pixels :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["edge.png"] = png_make(2, 1, PNG_RGBA, {0, 0, 0, 0, 90, 60, 30, 255})
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	table: Image_Table
	image_table_init(&table, SMALL_IMAGES, context.allocator, context.allocator)
	defer image_table_destroy(&table)

	id, reason, ok := image_load_file(&table, dir, "image/edge")
	testing.expectf(t, ok, "expected image/edge to load: %v", reason)
	image, found := image_lookup(&table, id)
	testing.expect(t, found)
	testing.expect_value(t, image.width, 2)
	testing.expect_value(t, image.height, 1)
	testing.expect(t, slice.equal(image.pixels, []byte{90, 60, 30, 0, 90, 60, 30, 255}))
}

@(test)
test_image_load_file_keys_the_image_by_its_png_bytes :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["a.png"] = png_make(1, 1, PNG_RGBA, {1, 2, 3, 255})
	files["b.png"] = files["a.png"]
	files["c.png"] = png_make(1, 1, PNG_RGBA, {1, 2, 4, 255})
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	table: Image_Table
	image_table_init(&table, 4, context.allocator, context.allocator)
	defer image_table_destroy(&table)
	keys: [3]Texture_Key
	for name, i in ([]string{"image/a", "image/b", "image/c"}) {
		id, _, ok := image_load_file(&table, dir, name)
		testing.expect(t, ok)
		image, _ := image_lookup(&table, id)
		keys[i] = image.key
	}
	testing.expect_value(t, keys[0], texture_key(files["a.png"], .Srgb_And_Linear, mipmaps = false))
	testing.expect_value(t, keys[1], keys[0])
	testing.expect(t, keys[2] != keys[0])
}

@(test)
test_image_resolve_logs_id_0_a_stale_id_and_an_unknown_id_once_each :: proc(t: ^testing.T) {
	table: Image_Table
	image_table_init(&table, SMALL_IMAGES, context.allocator, context.allocator)
	defer image_table_destroy(&table)
	slot, _ := image_table_add(&table, strings.clone("image/a"), 1, 1, nil)
	live := image_id(&table, slot)
	stale := live
	image_table_remove(&table, slot)
	slot, _ = image_table_add(&table, strings.clone("image/b"), 2, 3, nil)
	live = image_id(&table, slot)

	image, ok := image_resolve(&table, live)
	testing.expect(t, ok)
	testing.expect_value(t, image.width, 2)
	for _ in 0 ..< 2 {
		for id in ([]u32{0, stale, 1 << MESH_SLOT_BITS | 2}) {
			_, found := image_resolve(&table, id)
			testing.expect(t, !found)
		}
	}
	testing.expect_value(t, len(table.logged), 3)
}
