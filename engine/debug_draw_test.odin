#+test
package engine

import "core:math"
import "core:math/linalg"
import "core:testing"

DEBUG_TEST_EYE_Z :: f32(10)
DEBUG_TEST_WHITE :: Rgba{r = 1, g = 1, b = 1, a = 1}

// The eye is on +z with a 90 degree view, so a world point (x, y, z) has the
// clip position x, y and w = DEBUG_TEST_EYE_Z - z.
debug_test_view :: proc() -> Frame_View {
	camera := Camera_Pose{eye = {0, 0, DEBUG_TEST_EYE_Z}, up = UP, fov_y = math.PI / 2}
	return {view_proj = scene_view_proj(camera, 1), camera = camera, aspect = 1}
}

debug_test_world :: proc(clip: [4]f32) -> [3]f32 {
	return {clip.x, clip.y, DEBUG_TEST_EYE_Z - clip.w}
}

debug_test_draw :: proc(f: ^Frame_Fixture, scene: Scene) {
	scene := scene
	scene.environment = ENVIRONMENT_DEFAULT
	scene.shadow = shadow_default()
	clear(&f.rec.passes)
	clear(&f.rec.ui_quads)
	clear(&f.rec.debug_lines)
	f.rec.debug_calls = 0
	f.rec.ui_calls = 0
	frame_render_draw(&f.fr, scene, scene, 0, debug_test_view(), &f.meshes, &f.skies, nil, f.ui, f.window)
}

debug_test_colliders :: proc(f: ^Frame_Fixture, nodes: []Node) -> []Debug_Line_Instance {
	debug_test_draw(f, {nodes = roc_list_view(nodes), debug = {colliders = true}})
	return f.rec.debug_lines[:]
}

@(test)
test_debug_lines_draw_in_the_main_pass_with_the_tested_ones_first :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	lines := []Debug_Line {
		{from = {1, 2, 0}, to = {3, 4, 5}, color = {r = 4, g = 0.5, b = 0.25, a = 0.5}, depth = .OnTop},
		{from = {-1, 0, 0}, to = {0, 0, 0}, color = DEBUG_TEST_WHITE, depth = .Tested},
	}
	debug_test_draw(&f, {debug = {lines = roc_list_view(lines)}})

	got := f.rec.debug_lines[:]
	testing.expect_value(t, len(got), 2)
	testing.expect_value(t, f.rec.debug_tested, 1)
	testing.expect_value(t, f.rec.debug_pass, Pass.Main)
	testing.expect_value(t, debug_test_world(got[0].from), [3]f32{-1, 0, 0})
	testing.expect_value(t, debug_test_world(got[1].from), [3]f32{1, 2, 0})
	testing.expect_value(t, debug_test_world(got[1].to), [3]f32{3, 4, 5})
	testing.expect_value(t, got[1].color, [4]f32{4, 0.5, 0.25, 0.5})
}

// A line on a surface has the depth of the surface, so it draws a little nearer.
@(test)
test_debug_line_depth_is_nearer_than_its_points :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	debug_test_draw(&f, {debug = {lines = roc_list_view([]Debug_Line{{to = {1, 0, 0}, color = DEBUG_TEST_WHITE, depth = .Tested}})}})
	surface := debug_test_view().view_proj * [4]f32{0, 0, 0, 1}
	line := f.rec.debug_lines[0].from
	testing.expect(t, line.z / line.w > surface.z / surface.w)
	testing.expect(t, line.z / line.w < 1.01 * surface.z / surface.w)
}

@(test)
test_debug_line_that_passes_the_camera_stops_in_front_of_it :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	lines := []Debug_Line{{from = {1, 0, 0}, to = {1, 0, 20}, color = DEBUG_TEST_WHITE}, {from = {1, 0, 20}, to = {1, 0, 0}, color = DEBUG_TEST_WHITE}}
	debug_test_draw(&f, {debug = {lines = roc_list_view(lines)}})
	got := f.rec.debug_lines[:]
	testing.expect_value(t, len(got), 2)
	for end in ([2][4]f32{got[0].to, got[1].from}) {
		testing.expect(t, abs(end.x - 1) < EPS && abs(end.w - SCENE_NEAR) < 1e-3)
		testing.expect(t, end.z <= end.w)
	}
	testing.expect_value(t, debug_test_world(got[0].from), [3]f32{1, 0, 0})
	testing.expect_value(t, debug_test_world(got[1].to), [3]f32{1, 0, 0})
}

@(test)
test_debug_lines_behind_the_camera_or_not_finite_draw_nothing :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	lines := []Debug_Line {
		{from = {0, 0, 11}, to = {1, 0, 20}, color = DEBUG_TEST_WHITE},
		{from = {math.nan_f32(), 0, 0}, to = {1, 0, 0}, color = DEBUG_TEST_WHITE},
		{from = {0, 0, 0}, to = {1, math.inf_f32(1), 0}, color = DEBUG_TEST_WHITE},
		{from = {0, 0, 0}, to = {1, 0, 0}, color = {r = math.nan_f32(), a = 1}},
	}
	debug_test_draw(&f, {debug = {lines = roc_list_view(lines)}})
	testing.expect_value(t, len(f.rec.debug_lines), 0)
	testing.expect_value(t, f.rec.debug_calls, 0)
}

@(test)
test_debug_lines_past_the_limit_drop_after_the_lines_of_the_scene :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	lines := make([]Debug_Line, DEBUG_LINE_LIMIT - 1, context.temp_allocator)
	for &line in lines { line = {to = {1, 0, 0}, color = DEBUG_TEST_WHITE} }
	nodes := []Node{{tag = .Collider, payload = {collider = {id = 1, rot = IDENTITY, shape = {tag = .Box, payload = {box = {1, 1, 1}}}}}}}

	debug_test_draw(&f, {debug = {lines = roc_list_view(lines), colliders = true}})
	testing.expect_value(t, len(f.rec.debug_lines), DEBUG_LINE_LIMIT - 1)
	testing.expect(t, !f.fr.debug_logged)

	debug_test_draw(&f, {nodes = roc_list_view(nodes), debug = {lines = roc_list_view(lines), colliders = true}})
	testing.expect_value(t, len(f.rec.debug_lines), DEBUG_LINE_LIMIT)
	testing.expect(t, f.fr.debug_logged)
}

@(test)
test_debug_off_submits_nothing :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	nodes := []Node{{tag = .Collider, payload = {collider = {id = 1, rot = IDENTITY, shape = {tag = .Sphere, payload = {sphere = 1}}}}}}
	debug_test_draw(&f, {nodes = roc_list_view(nodes)})
	testing.expect_value(t, f.rec.debug_calls, 0)
	testing.expect_value(t, f.rec.ui_calls, 0)
}

@(test)
test_debug_colliders_draw_a_box_at_its_world_pose_on_top :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	// The Group turns a quarter about y, so the box's x and z extents swap.
	box := []Node{{tag = .Collider, payload = {collider = {id = 1, pos = {0, 1, 0}, rot = IDENTITY, shape = {tag = .Box, payload = {box = {1, 2, 3}}}}}}}
	nodes := []Node{{tag = .Group, payload = {group = {_0 = {id = 7, pos = {5, 0, 0}, rot = quat_yaw(math.PI / 2)}, _1 = roc_list_view(box)}}}}
	got := debug_test_colliders(&f, nodes)

	testing.expect_value(t, len(got), 12)
	testing.expect_value(t, f.rec.debug_tested, 0)
	corners: [2][2][2]int
	for line in got {
		a, b := debug_test_world(line.from), debug_test_world(line.to)
		for p in ([2][3]f32{a, b}) {
			testing.expectf(t, abs(abs(p.x - 5) - 3) < 1e-3 && abs(abs(p.y - 1) - 2) < 1e-3 && abs(abs(p.z) - 1) < 1e-3, "%v is no corner", p)
			corners[int(p.x > 5)][int(p.y > 1)][int(p.z > 0)] += 1
		}
		length := v3_length(b - a)
		testing.expectf(t, abs(length - 2) < 1e-3 || abs(length - 4) < 1e-3 || abs(length - 6) < 1e-3, "%v is no edge", length)
	}
	testing.expect_value(t, corners, [2][2][2]int{{{3, 3}, {3, 3}}, {{3, 3}, {3, 3}}})
}

@(test)
test_debug_colliders_draw_a_sphere_and_a_capsule :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	sphere := []Node{{tag = .Collider, payload = {collider = {id = 1, pos = {1, 2, 3}, rot = IDENTITY, shape = {tag = .Sphere, payload = {sphere = 0.5}}}}}}
	got := debug_test_colliders(&f, sphere)
	testing.expect_value(t, len(got), 72)
	for line in got {
		testing.expect(t, abs(v3_length(debug_test_world(line.from) - {1, 2, 3}) - 0.5) < 1e-3)
		testing.expect(t, abs(v3_length(debug_test_world(line.to) - {1, 2, 3}) - 0.5) < 1e-3)
	}

	// The turn puts the capsule's own y along the world's x.
	turn := to_quat(quat_from_axis_angle({0, 0, 1}, math.PI / 2))
	capsule := []Node{{tag = .Collider, payload = {collider = {id = 1, rot = turn, shape = {tag = .Capsule, payload = {capsule = {radius = 0.5, half_height = 2}}}}}}}
	got = debug_test_colliders(&f, capsule)
	testing.expect_value(t, len(got), 100)
	low, high: [3]f32
	for line in got {
		for p in ([2][3]f32{debug_test_world(line.from), debug_test_world(line.to)}) {
			on_segment := [3]f32{clamp(p.x, -2, 2), 0, 0}
			testing.expectf(t, abs(v3_length(p - on_segment) - 0.5) < 1e-3, "%v is off the capsule", p)
			low, high = linalg.min(low, p), linalg.max(high, p)
		}
	}
	testing.expect(t, v3_length(low - {-2.5, -0.5, -0.5}) < 1e-3)
	testing.expect(t, v3_length(high - {2.5, 0.5, 0.5}) < 1e-3)
}

debug_test_text :: proc(str: string, pos: Vec3) -> Debug_Text {
	return {str = roc_str_from_slice(str), pos = pos, size = 20, color = DEBUG_TEST_WHITE}
}

debug_test_bounds :: proc(quads: []Ui_Quad) -> (low, high: [2]f32) {
	low, high = max(f32), min(f32)
	for q in quads {
		low, high = linalg.min(low, q.rect.xy), linalg.max(high, q.rect.xy + q.rect.zw)
	}
	return
}

@(test)
test_debug_text_centres_on_its_projected_point_at_any_distance :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	frame_fixture_init_ui(&f)
	defer frame_fixture_destroy_ui(&f)
	// The view takes an aspect of 1 whatever the window, so x and y both run
	// from -10 to 10 at z 0.
	debug_test_draw(&f, {debug = {texts = roc_list_view([]Debug_Text{debug_test_text("HH", {5, 5, 0})})}})
	testing.expect_value(t, len(f.rec.ui_quads), 2)
	testing.expect_value(t, f.rec.ui_pass, Pass.Post)
	low, high := debug_test_bounds(f.rec.ui_quads[:])
	middle := (low + high) / 2
	testing.expectf(t, abs(middle.x - 720) <= 2 && abs(middle.y - 135) <= 4, "centred on %v", middle)
	size := high - low

	debug_test_draw(&f, {debug = {texts = roc_list_view([]Debug_Text{debug_test_text("HH", {0, 0, -90})})}})
	low, high = debug_test_bounds(f.rec.ui_quads[:])
	testing.expect_value(t, high - low, size)

	f.window.dpi = 2
	debug_test_draw(&f, {debug = {texts = roc_list_view([]Debug_Text{debug_test_text("HH", {0, 0, -90})})}})
	low, high = debug_test_bounds(f.rec.ui_quads[:])
	testing.expect(t, v2_near(high - low, size * 2))
}

v2_near :: proc(a, b: [2]f32) -> bool {
	return abs(a.x - b.x) < 1e-2 && abs(a.y - b.y) < 1e-2
}

@(test)
test_debug_text_behind_the_camera_or_off_the_window_draws_nothing :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	frame_fixture_init_ui(&f)
	defer frame_fixture_destroy_ui(&f)
	texts := []Debug_Text {
		debug_test_text("behind", {0, 0, 20}),
		debug_test_text("at the eye", {0, 0, DEBUG_TEST_EYE_Z}),
		debug_test_text("far left", {-50, 0, 0}),
		debug_test_text("nan", {math.nan_f32(), 0, 0}),
		{str = roc_str_from_slice("no size"), size = 0, color = DEBUG_TEST_WHITE},
		{str = roc_str_from_slice("nan size"), size = math.nan_f32(), color = DEBUG_TEST_WHITE},
	}
	debug_test_draw(&f, {debug = {texts = roc_list_view(texts)}})
	testing.expect_value(t, len(f.rec.ui_quads), 0)
	testing.expect_value(t, f.rec.ui_calls, 0)
}

// The UI keeps its quads at the quad capacity, and the text gives up its own.
@(test)
test_debug_text_draws_under_the_ui_and_takes_the_quads_left_over :: proc(t: ^testing.T) {
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	frame_fixture_init_ui(&f)
	defer frame_fixture_destroy_ui(&f)
	ui := []Element{ui_text("ui", 32)}
	scene := Scene{ui = roc_list_view(ui), debug = {texts = roc_list_view([]Debug_Text{debug_test_text("HHH", {})})}}
	debug_test_draw(&f, scene)
	got := f.rec.ui_quads[:]
	testing.expect_value(t, len(got), 5)
	for q, i in got { testing.expect_value(t, q.color.g, f32(1) if i < 3 else 0) }
	testing.expect_value(t, f.rec.ui_calls, 1)

	quads := f.ui.quads
	defer f.ui.quads = quads
	f.ui.quads = quads[:4]
	debug_test_draw(&f, scene)
	got = f.rec.ui_quads[:]
	testing.expect_value(t, len(got), 4)
	for q, i in got { testing.expect_value(t, q.color.g, f32(1) if i < 2 else 0) }
	testing.expect_value(t, f.ui.repairs_logged, bit_set[Ui_Repair]{.Quad_Cap})
}
