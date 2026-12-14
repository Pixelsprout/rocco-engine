#+test
package engine

import "core:os"
import "core:strings"
import "core:testing"

// Slot 0 and two skies.
SMALL_SKIES :: 3

@(test)
test_sky_table_holds_its_capacity_and_refuses_the_next_sky :: proc(t: ^testing.T) {
	table: Sky_Table
	sky_table_init(&table, SMALL_SKIES, context.allocator, context.allocator)
	defer sky_table_destroy(&table)

	for name in ([]string{"sky/a", "sky/b"}) {
		_, ok := sky_table_add(&table, strings.clone(name), 1, nil)
		testing.expectf(t, ok, "expected %v to fit", name)
	}
	testing.expect(t, sky_table_full(&table))
	_, ok := sky_table_add(&table, "sky/c", 1, nil)
	testing.expect(t, !ok)
	_, reason, loaded := sky_load_dir(&table, NO_ASSETS_DIR, "sky/c")
	testing.expect(t, !loaded)
	testing.expect_value(t, reason, "the sky table is full at 2 skies")
	testing.expect_value(t, table.count, SMALL_SKIES)

	sky_table_remove(&table, SMALL_SKIES - 1)
	slot, refilled := sky_table_add(&table, strings.clone("sky/d"), 1, nil)
	testing.expect(t, refilled)
	testing.expect_value(t, slot, SMALL_SKIES - 1)
}

@(test)
test_sky_table_draws_no_sky_for_an_id_past_its_capacity :: proc(t: ^testing.T) {
	table: Sky_Table
	sky_table_init(&table, SMALL_SKIES, context.allocator, context.allocator)
	defer sky_table_destroy(&table)

	_, ok := sky_resolve(&table, SMALL_SKIES)
	testing.expect(t, !ok)
	testing.expect_value(t, len(table.logged), 1)
}

sky_view_fixture :: proc(table: ^Sky_Table) -> (a, b: u32) {
	sky_table_init(table, SMALL_SKIES, context.allocator, context.allocator)
	slot_a, _ := sky_table_add(table, strings.clone("sky/a"), 1, nil)
	slot_b, _ := sky_table_add(table, strings.clone("sky/b"), 1, nil)
	return sky_id(table, slot_a), sky_id(table, slot_b)
}

@(test)
test_sky_view_draws_the_sky_alone_with_no_blend :: proc(t: ^testing.T) {
	table: Sky_Table
	a, b := sky_view_fixture(&table)
	defer sky_table_destroy(&table)
	sky_a, _ := sky_resolve(&table, a)

	for blend in ([]Sky_Blend{{}, {to = b, amount = 0}, {to = 0, amount = 0.5}}) {
		view, has_sky := sky_view(&table, a, blend)
		testing.expect(t, has_sky)
		testing.expect_value(t, view, Sky_View{from = sky_a})
	}
}

@(test)
test_sky_view_blends_toward_the_second_sky_and_draws_it_alone_at_1 :: proc(t: ^testing.T) {
	table: Sky_Table
	a, b := sky_view_fixture(&table)
	defer sky_table_destroy(&table)
	sky_a, _ := sky_resolve(&table, a)
	sky_b, _ := sky_resolve(&table, b)

	view, _ := sky_view(&table, a, {to = b, amount = 0.25})
	testing.expect_value(t, view, Sky_View{from = sky_a, to = sky_b, amount = 0.25})
	view, _ = sky_view(&table, a, {to = b, amount = 1})
	testing.expect_value(t, view, Sky_View{from = sky_b})
}

@(test)
test_sky_view_blends_from_no_sky_and_drops_an_unknown_second_sky :: proc(t: ^testing.T) {
	table: Sky_Table
	a, b := sky_view_fixture(&table)
	defer sky_table_destroy(&table)
	sky_b, _ := sky_resolve(&table, b)

	view, has_sky := sky_view(&table, 0, {to = b, amount = 0.5})
	testing.expect(t, has_sky)
	testing.expect_value(t, view, Sky_View{to = sky_b, amount = 0.5})

	_, has_sky = sky_view(&table, 0, {})
	testing.expect(t, !has_sky)
	view, has_sky = sky_view(&table, a, {to = SMALL_SKIES, amount = 0.5})
	testing.expect(t, has_sky)
	testing.expect(t, view.to == nil)
}

@(test)
test_sky_load_dir_keys_the_sky_by_its_six_png_files :: proc(t: ^testing.T) {
	a := png_make(1, 1, PNG_RGBA, {1, 2, 3, 255})
	b := png_make(1, 1, PNG_RGBA, {1, 2, 4, 255})
	files := make(map[string][]byte, context.temp_allocator)
	for face, i in SKY_FACES {
		files[strings.concatenate({"sky/one/", face, ".png"}, context.temp_allocator)] = a
		files[strings.concatenate({"sky/two/", face, ".png"}, context.temp_allocator)] = b if i == 5 else a
	}
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	table: Sky_Table
	sky_table_init(&table, SMALL_SKIES, context.allocator, context.allocator)
	defer sky_table_destroy(&table)
	sky_dir := strings.concatenate({dir, "/sky"}, context.temp_allocator)
	one, _, one_ok := sky_load_dir(&table, sky_dir, "sky/one")
	two, _, two_ok := sky_load_dir(&table, sky_dir, "sky/two")
	testing.expect(t, one_ok && two_ok)
	first, _ := sky_resolve(&table, one)
	second, _ := sky_resolve(&table, two)
	testing.expect_value(t, first.key, texture_key_cube({a, a, a, a, a, a}, .Srgb_And_Linear))
	testing.expect_value(t, second.key, texture_key_cube({a, a, a, a, a, b}, .Srgb_And_Linear))
}
