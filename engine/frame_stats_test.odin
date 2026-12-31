#+test
package engine

import "core:encoding/json"
import "core:strings"
import "core:testing"

@(test)
test_bridge_stats_reports_last_frame_counts_without_timings :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	s: State
	s.frame_count = 9
	s.frame_render.stats.counts[.Draws_Visible] = 3
	s.frame_render.stats.counts[.Draws_Culled_Frustum] = 2
	s.packs.uploads.imports.counts = {read = 5, made = 4}
	reply, next := driver_answer(t, &s, `{"op":"stats"}`)
	testing.expect_value(t, next, Bridge_Next.Read)
	ok, _ := reply["ok"].(json.Boolean)
	testing.expect(t, ok)
	frame, _ := reply["frame"].(json.Integer)
	testing.expect_value(t, frame, 9)
	stats, _ := reply["stats"].(json.Object)
	visible, _ := stats["draws_visible"].(json.Integer)
	culled, _ := stats["draws_culled_frustum"].(json.Integer)
	testing.expect_value(t, visible, 3)
	testing.expect_value(t, culled, 2)
	testing.expect_value(t, len(stats), len(FRAME_COUNT_NAMES))
	testing.expect(t, !("timings" in reply))
	imports, _ := reply["imports"].(json.Object)
	read, _ := imports["read"].(json.Integer)
	made, _ := imports["made"].(json.Integer)
	testing.expect_value(t, read, 5)
	testing.expect_value(t, made, 4)
}

@(test)
test_span_csv_keeps_frame_counts_with_their_frame :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	rows := []Span_Row{{frame = 1}, {frame = 2}}
	rows[0].stats.counts[.Draws_Visible] = 3
	rows[1].stats.counts[.Draws_Culled_Frustum] = 7
	csv := span_csv(rows, 0, context.temp_allocator)
	lines := strings.split_lines(csv, context.temp_allocator)
	header := strings.split(lines[0], ",", context.temp_allocator)
 first := strings.split(lines[1], ",", context.temp_allocator)
 second := strings.split(lines[2], ",", context.temp_allocator)
 for name, i in header {
  if name == "draws_visible" { testing.expect_value(t, first[i], "3"); testing.expect_value(t, second[i], "0") }
  if name == "draws_culled_frustum" { testing.expect_value(t, first[i], "0"); testing.expect_value(t, second[i], "7") }
 }
}

@(test)
test_frame_counts_visibility_once_and_resets_between_frames :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	scene := scene_lit({
		{id = 1, mesh = 1, scale = {1, 1, 1}, rot = IDENTITY},
		{id = 2, mesh = 1, pos = {10000000, 0, 0}, scale = {1, 1, 1}, rot = IDENTITY},
	}, nil)
	for _ in 0 ..< 2 {
		frame_fixture_draw(&f, scene, scene, 0)
		testing.expect_value(t, f.fr.stats.counts[.Draws_Visible], 1)
		testing.expect_value(t, f.fr.stats.counts[.Draws_Culled_Frustum], 1)
	}
}
