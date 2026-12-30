#+test
package engine

import "core:slice"
import "core:testing"

Picture_Call_Kind :: enum {
	Fit,
	Begin,
	Picture,
	Drop,
}

Picture_Call :: struct {
	kind:   Picture_Call_Kind,
	slot:   int,
	size:   [2]i32,
	params: Tone_Map_Params,
}

Picture_Recorder :: struct {
	using base: Recorder,
	calls:      [dynamic]Picture_Call,
}

Small_Scene_Fixture :: struct {
	using frame: Frame_Fixture,
	pictures:    Picture_Recorder,
	small:       Small_Scenes,
}

small_fixture_init :: proc(f: ^Small_Scene_Fixture, draws := SMALL_DRAWS) {
	frame_fixture_init(f, draws)
	frame_fixture_init_ui(f)
	f.pictures.submits = make([dynamic]Submitted, context.allocator)
	f.pictures.passes = make([dynamic]Pass_Begun, context.allocator)
	f.fr.submits = recorder_submits(&f.pictures)
	f.fr.submits.ctx = &f.pictures
	f.fr.submits.fit_small_scenes = proc(ctx: rawptr, size: [2]i32) {
		append(&(^Picture_Recorder)(ctx).calls, Picture_Call{kind = .Fit, size = size})
	}
	f.fr.submits.begin_small_scene = proc(ctx: rawptr, slot: int, size: [2]i32) {
		append(&(^Picture_Recorder)(ctx).calls, Picture_Call{kind = .Begin, slot = slot, size = size})
	}
	f.fr.submits.submit_picture = proc(ctx: rawptr, slot: int, params: Tone_Map_Params) {
		append(&(^Picture_Recorder)(ctx).calls, Picture_Call{kind = .Picture, slot = slot, params = params})
	}
	f.fr.submits.drop_picture = proc(ctx: rawptr, slot: int) {
		append(&(^Picture_Recorder)(ctx).calls, Picture_Call{kind = .Drop, slot = slot})
	}
	small_scenes_init(&f.small, context.allocator)
	f.fr.small_scenes = &f.small
}

small_fixture_destroy :: proc(f: ^Small_Scene_Fixture) {
	small_scenes_destroy(&f.small)
	delete(f.pictures.calls)
	recorder_destroy(&f.pictures)
	frame_fixture_destroy_ui(f)
	frame_fixture_destroy(f)
}

// Draws a Frame of scene and returns the calls about pictures.
small_fixture_draw :: proc(f: ^Small_Scene_Fixture, scene: Scene) -> []Picture_Call {
	clear(&f.pictures.calls)
	clear(&f.pictures.passes)
	clear(&f.pictures.submits)
	clear(&f.pictures.ui_quads)
	frame_render_draw(&f.fr, scene, scene, 0, frame_fixture_view({}), &f.meshes, &f.skies, nil, f.ui, f.window)
	return f.pictures.calls[:]
}

small_scene_cube :: proc(id: u64, x: f32 = 0, update := Small_Scene_Update.OnChange) -> Small_Scene {
	draw := Draw{mesh = u32(Primitive.Cube), pos = {x = x}, scale = {1, 1, 1}, rot = IDENTITY, scale_rot = IDENTITY}
	return {
		id = id,
		camera = {eye = {0, 0, 5}, up = {0, 1, 0}, fov_y = 1},
		nodes = roc_list_view(draw_nodes(slice.clone([]Draw{draw}, context.temp_allocator))),
		environment = ENVIRONMENT_DEFAULT,
		update = update,
	}
}

small_scene_panel :: proc(id: u64, width: f32 = 100, height: f32 = 50) -> Element {
	config := ui_rect(width, height)
	config.image = {tag = .SmallScene, payload = {small_scene = id}}
	return ui_panel_of(config)
}

small_scene_scene :: proc(small: []Small_Scene, ui: []Element) -> Scene {
	return {small_scenes = roc_list_view(small), ui = roc_list_view(ui), environment = ENVIRONMENT_DEFAULT, shadow = shadow_default()}
}

drawn_slots :: proc(calls: []Picture_Call) -> []int {
	slots := make([dynamic]int, context.temp_allocator)
	for call in calls {
		if call.kind == .Picture {
			append(&slots, call.slot)
		}
	}
	return slots[:]
}

@(test)
test_small_scene_draws_before_the_main_pass_and_gives_the_panel_its_picture :: proc(t: ^testing.T) {
	f: Small_Scene_Fixture
	small_fixture_init(&f)
	defer small_fixture_destroy(&f)
	small := small_scene_cube(8)
	small.environment.exposure = 2
	small.environment.clear = {r = 0.5}
	scene := small_scene_scene({small}, {small_scene_panel(8)})

	calls := small_fixture_draw(&f, scene)

	if !testing.expect_value(t, len(calls), 3) {
		return
	}
	testing.expect_value(t, calls[0], Picture_Call{kind = .Fit, size = {100, 50}})
	testing.expect_value(t, calls[1], Picture_Call{kind = .Begin, size = {100, 50}})
	testing.expect_value(t, calls[2].params.exposure, 2)
	testing.expect_value(t, f.pictures.passes[0], Pass_Begun{pass = .Small_Scene})
	testing.expect_value(t, f.pictures.passes[1].pass, Pass.Main)
	testing.expect_value(t, len(f.pictures.submits), 1)
	testing.expect_value(t, f.pictures.ui_quads[1].kind, Ui_Quad_Kind.Small_Scene)
	testing.expect_value(t, f.pictures.ui_quads[1].image, 0)
	testing.expect_value(t, len(f.ui.drawn), 1)
	testing.expect_value(t, f.ui.drawn[0], 8)
}

@(test)
test_small_scene_draws_again_only_after_a_change :: proc(t: ^testing.T) {
	f: Small_Scene_Fixture
	small_fixture_init(&f)
	defer small_fixture_destroy(&f)
	ui := []Element{small_scene_panel(8)}
	base := small_scene_cube(8)
	small_fixture_draw(&f, small_scene_scene({base}, ui))
	collider := small_scene_cube(8)
	collider.nodes = roc_list_view(slice.concatenate([][]Node{base.nodes.elements[:1], {{tag = .Collider}}}, context.temp_allocator))
	camera := small_scene_cube(8)
	camera.camera.eye.x = 1
	light := small_scene_cube(8)
	light.nodes = roc_list_view(slice.concatenate([][]Node{base.nodes.elements[:1], light_nodes({light_ambient({r = 1})})}, context.temp_allocator))
	fog := small_scene_cube(8)
	fog.environment.fog.amount = 0.5
	textured := small_scene_cube(8)
	textured.nodes.elements[0].payload.draw.material.properties = roc_list_view(slice.clone([]Roc_VocabularyNode_Draw_Material_Properties{{tag = .Roughness, payload = {roughness = 0.5}}}, context.temp_allocator))
	Case :: struct {
		name:  string,
		small: Small_Scene,
		draws: bool,
	}
	cases := []Case {
		{"the same values", small_scene_cube(8), false},
		{"a moved camera", camera, true},
		{"the first values again", base, true},
		{"a moved Draw", small_scene_cube(8, 0.5), true},
		{"a Light", light, true},
		{"fog", fog, true},
		{"a material property", textured, true},
		{"back", base, true},
	}
	for c in cases {
		calls := small_fixture_draw(&f, small_scene_scene({c.small}, ui))
		testing.expectf(t, (len(calls) > 0) == c.draws, "%v: %v calls", c.name, len(calls))
		testing.expect_value(t, len(f.ui.drawn), 1)
	}
	testing.expect_value(t, len(small_fixture_draw(&f, small_scene_scene({base}, {small_scene_panel(8, 120)}))), 3)
	// The added node counts, and a Collider that then moves does not.
	small_fixture_draw(&f, small_scene_scene({collider}, ui))
	collider.nodes.elements[1].payload.collider.pos.x = 4
	testing.expect_value(t, len(small_fixture_draw(&f, small_scene_scene({collider}, ui))), 0)
}

@(test)
test_small_scene_with_keep_never_draws :: proc(t: ^testing.T) {
	f: Small_Scene_Fixture
	small_fixture_init(&f)
	defer small_fixture_destroy(&f)
	ui := []Element{small_scene_panel(8)}

	testing.expect_value(t, len(small_fixture_draw(&f, small_scene_scene({small_scene_cube(8, update = .Keep)}, ui))), 0)
	testing.expect_value(t, len(f.ui.drawn), 0)
	testing.expect_value(t, f.pictures.ui_quads[1].color, [4]f32{})

	small_fixture_draw(&f, small_scene_scene({small_scene_cube(8)}, ui))
	testing.expect_value(t, len(small_fixture_draw(&f, small_scene_scene({small_scene_cube(8, 3, .Keep)}, ui))), 0)
	testing.expect_value(t, len(f.ui.drawn), 1)
	testing.expect_value(t, f.pictures.ui_quads[1].kind, Ui_Quad_Kind.Small_Scene)
}

// Two pictures per Frame on the real clock. The turning one waits behind the
// ones that waited longer.
@(test)
test_small_scenes_on_the_real_clock_draw_two_per_frame_longest_wait_first :: proc(t: ^testing.T) {
	f: Small_Scene_Fixture
	small_fixture_init(&f)
	defer small_fixture_destroy(&f)
	f.small.limited = true
	ui := []Element{small_scene_panel(1), small_scene_panel(2), small_scene_panel(3), small_scene_panel(4)}
	want := [][]int{{0, 1}, {2, 3}, {0}, {0}}
	drawn := []int{2, 3, 4, 4}
	for slots, i in want {
		small := []Small_Scene{small_scene_cube(1, f32(i)), small_scene_cube(2), small_scene_cube(3), small_scene_cube(4)}
		got := drawn_slots(small_fixture_draw(&f, small_scene_scene(small, ui)))
		testing.expectf(t, slice.equal(got, slots), "Frame %v drew %v, want %v", i, got, slots)
		testing.expect_value(t, len(f.ui.drawn), drawn[i])
	}

	f.small.limited = false
	all := []Small_Scene{small_scene_cube(1, 9), small_scene_cube(2, 9), small_scene_cube(3, 9), small_scene_cube(4, 9)}
	testing.expect_value(t, len(drawn_slots(small_fixture_draw(&f, small_scene_scene(all, ui)))), 4)
}

@(test)
test_small_scene_picture_goes_with_its_id_and_stays_out_of_sight :: proc(t: ^testing.T) {
	f: Small_Scene_Fixture
	small_fixture_init(&f)
	defer small_fixture_destroy(&f)
	small_fixture_draw(&f, small_scene_scene({small_scene_cube(1), small_scene_cube(2)}, {small_scene_panel(1), small_scene_panel(2)}))

	testing.expect_value(t, len(small_fixture_draw(&f, small_scene_scene({small_scene_cube(1, 5), small_scene_cube(2)}, {}))), 0)
	testing.expect_value(t, len(f.ui.drawn), 0)

	calls := small_fixture_draw(&f, small_scene_scene({small_scene_cube(2)}, {small_scene_panel(2)}))
	if testing.expect_value(t, len(calls), 1) {
		testing.expect_value(t, calls[0], Picture_Call{kind = .Drop, slot = 0})
	}
	testing.expect_value(t, f.pictures.ui_quads[1].image, 1)

	testing.expect_value(t, small_fixture_draw(&f, small_scene_scene({}, {small_scene_panel(2)}))[0], Picture_Call{kind = .Drop, slot = 1})
	testing.expect_value(t, f.pictures.ui_quads[1].color, [4]f32{})
}

@(test)
test_small_scenes_past_the_limit_draw_nothing :: proc(t: ^testing.T) {
	f: Small_Scene_Fixture
	small_fixture_init(&f, draws = 2 * (SMALL_SCENE_LIMIT + 1))
	defer small_fixture_destroy(&f)
	small: [SMALL_SCENE_LIMIT + 1]Small_Scene
	ui: [SMALL_SCENE_LIMIT + 1]Element
	for i in 0 ..< len(small) {
		small[i] = small_scene_cube(u64(i + 1))
		ui[i] = small_scene_panel(u64(i + 1), 4, 4)
	}
	testing.expect_value(t, len(drawn_slots(small_fixture_draw(&f, small_scene_scene(small[:], ui[:])))), SMALL_SCENE_LIMIT)
	testing.expect_value(t, len(f.ui.drawn), SMALL_SCENE_LIMIT)
}

@(test)
test_small_scene_size_keeps_the_shape_past_the_limit :: proc(t: ^testing.T) {
	testing.expect_value(t, small_scene_size({100.4, 50.6}), [2]i32{100, 51})
	testing.expect_value(t, small_scene_size({4096, 1024}), [2]i32{2048, 512})
	testing.expect_value(t, small_scene_size({0.2, 0}), [2]i32{1, 1})
}

// A Small Scene takes the draws that the main Scene left. One that does not
// fit beside another waits for a Frame of its own.
@(test)
test_small_scenes_share_the_draws_that_the_main_scene_left :: proc(t: ^testing.T) {
	f: Small_Scene_Fixture
	small_fixture_init(&f, draws = 4)
	defer small_fixture_destroy(&f)
	ui := []Element{small_scene_panel(1), small_scene_panel(2)}
	small := []Small_Scene{small_scene_cube(1), small_scene_cube(2)}
	scene := small_scene_scene(small, ui)
	scene.nodes = scene_of({{id = 1, mesh = 1, scale = {1, 1, 1}, rot = IDENTITY}}).nodes

	testing.expect(t, slice.equal(drawn_slots(small_fixture_draw(&f, scene)), []int{0}))
	testing.expect(t, slice.equal(drawn_slots(small_fixture_draw(&f, scene)), []int{1}))
	testing.expect_value(t, len(small_fixture_draw(&f, scene)), 0)
}

@(test)
test_small_scene_takes_its_own_lights_without_a_shadow :: proc(t: ^testing.T) {
	f: Small_Scene_Fixture
	small_fixture_init(&f)
	defer small_fixture_destroy(&f)
	small := small_scene_cube(8)
	small.nodes = scene_lit({{mesh = u32(Primitive.Cube), scale = {1, 1, 1}, rot = IDENTITY, scale_rot = IDENTITY}}, {light_sun({y = -1}, {r = 1})}).nodes
	main := small_scene_scene({small}, {small_scene_panel(8)})
	main.nodes = scene_of({{id = 1, mesh = 1, scale = {1, 1, 1}, rot = IDENTITY}}).nodes

	small_fixture_draw(&f, main)

	if !testing.expect_value(t, len(f.pictures.submits), 2) {
		return
	}
	testing.expect_value(t, f.pictures.submits[0].light_color[0].r, 1)
	testing.expect_value(t, f.pictures.submits[1].light_color[0].r, 0)
	for pass in f.pictures.passes {
		testing.expect(t, pass.pass != .Shadow)
	}
}

@(test)
test_headless_lists_each_small_scene_in_a_panel_as_drawn :: proc(t: ^testing.T) {
	f: Small_Scene_Fixture
	small_fixture_init(&f)
	defer small_fixture_destroy(&f)
	scene := small_scene_scene({small_scene_cube(1), small_scene_cube(2)}, {small_scene_panel(2), small_scene_panel(2), small_scene_panel(3)})

	frame_render_draw(&f.fr, scene, scene, 0, frame_fixture_view({}), &f.meshes, &f.skies, nil, f.ui, f.window, submit = false)

	testing.expect_value(t, len(f.pictures.calls), 0)
	if testing.expect_value(t, len(f.ui.drawn), 1) {
		testing.expect_value(t, f.ui.drawn[0], 2)
	}
}
