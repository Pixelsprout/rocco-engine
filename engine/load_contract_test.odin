#+test
package engine

import "core:encoding/json"
import "core:os"
import "core:testing"

expect_loaded_order :: proc(t: ^testing.T, want: []string, loc := #caller_location) {
	got := g_fake.loaded_order[:g_fake.loaded_order_len]
	testing.expectf(t, len(got) == len(want), "loaded fired for %v, want %v", got, want, loc = loc)
	for name, i in want {
		if i < len(got) {
			testing.expectf(t, got[i] == name, "loaded fired for %v, want %v", got, want, loc = loc)
		}
	}
}

@(test)
test_loaded_fires_at_the_top_of_the_next_frame_after_the_view_of_its_step :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	for mode in ([]Run_Mode{.Lockstep, .Headless}) {
		s: State
		fake_host_init(&s, mode = mode)
		platform := fake_platform(s.clock.fixed_dt)

		g_fake.next_commands = {fake_load("room", "mesh/a")}
		frame_run(&s, platform)
		testing.expect_value(t, g_fake.steps, 1)
		testing.expect_value(t, g_fake.loadeds, 0)

		frame_run(&s, platform)
		testing.expect_value(t, g_fake.loadeds, 1)
		testing.expect_value(t, g_fake.loaded_at, Fake_Command_Run{steps = 1, views = 2})
		testing.expect_value(t, g_fake.step_in, g_fake.loaded_out)
		fake_host_destroy(&s)
	}
}

// The catch-up loop runs the later steps of the Frame without the Load.
@(test)
test_a_load_waits_for_the_next_frame_even_when_its_frame_runs_more_steps :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)

	g_fake.next_commands = {fake_load("room", "mesh/a")}
	frame_run(&s, fake_platform(3 * s.clock.fixed_dt))
	testing.expect_value(t, g_fake.steps, 3)
	testing.expect_value(t, g_fake.loadeds, 0)

	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, g_fake.loaded_at, Fake_Command_Run{steps = 3, views = 4})
}

@(test)
test_loaded_calls_fire_in_load_order :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s, mode = .Lockstep, init_commands = {fake_load("first")})
	defer fake_host_destroy(&s)
	platform := fake_platform(s.clock.fixed_dt)

	g_fake.next_commands = {fake_load("c", "mesh/a"), fake_load("a"), fake_load("b", "primitive/cube")}
	frame_run(&s, platform)
	frame_run(&s, platform)

	expect_loaded_order(t, {"first", "c", "a", "b"})
}

@(test)
test_a_load_of_a_loading_pack_is_ignored_and_logged_once :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)

	g_fake.next_commands = {fake_load("room", "mesh/a"), fake_load("room", "primitive/cube"), fake_load("room")}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, g_fake.loadeds, 0)
	testing.expect_value(t, len(s.packs.logged_loading), 1)
	testing.expect_value(t, len(s.packs.logged_packs), 0)

	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, g_fake.loadeds, 1)
	testing.expect_value(t, len(g_fake.loaded_manifest), 1)
	testing.expect_value(t, g_fake.loaded_manifest[0].name, "mesh/a")
	expect_loaded_order(t, {"room"})
}

@(test)
test_an_unload_of_a_loading_pack_cancels_it_and_a_later_load_starts_again :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s, mode = .Lockstep, init_commands = {fake_load("start", "primitive/cube")})
	defer fake_host_destroy(&s)
	platform := fake_platform(s.clock.fixed_dt)

	g_fake.next_commands = {fake_load("room", "primitive/sphere"), fake_load("hall"), fake_unload("room")}
	frame_run(&s, platform)
	frame_run(&s, platform)
	frame_run(&s, platform)
	expect_loaded_order(t, {"start", "hall"})
	testing.expect_value(t, len(s.packs.logged_unloads), 0)

	g_fake.next_commands = {fake_load("room", "primitive/sphere")}
	frame_run(&s, platform)
	frame_run(&s, platform)
	expect_loaded_order(t, {"start", "hall", "room"})
	testing.expect_value(t, len(s.packs.logged_loading), 0)
}

@(test)
test_a_load_from_init_fires_loaded_in_the_first_frame_after_the_first_view :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s, mode = .Lockstep, init_commands = {fake_load("start", "primitive/cube")})
	defer fake_host_destroy(&s)

	testing.expect_value(t, g_fake.loadeds, 0)
	testing.expect_value(t, g_fake.views, 1)
	testing.expect_value(t, g_fake.view_box, g_fake.init_box)

	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, g_fake.loaded_at, Fake_Command_Run{steps = 0, views = 1})
	testing.expect_value(t, g_fake.steps, 1)
}

// A paused Frame runs no upload pass, so loaded fires before the first step
// of the next step op and its reply names it.
@(test)
test_the_step_reply_names_the_packs_whose_loaded_fired_in_its_steps :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)

	step_run_send(t, &r, `{"op":"step","n":2}`)
	g_fake.next_commands = {fake_load("b", "primitive/cube"), fake_load("a")}
	step_run_until_reply(&r)
	reply := driver_read_reply(t, r.driver)
	expect_reply_loaded(t, reply, {"b", "a"})

	step_run_send(t, &r, `{"op":"step"}`)
	g_fake.next_commands = {fake_load("c")}
	step_run_until_reply(&r)
	expect_reply_loaded(t, driver_read_reply(t, r.driver), {})
	step_run_frame(&r)
	step_run_frame(&r)
	testing.expect_value(t, g_fake.loadeds, 2)

	reply = step_run_request(t, &r, `{"op":"step"}`)
	expect_reply_loaded(t, reply, {"c"})
	testing.expect_value(t, g_fake.loaded_at, Fake_Command_Run{steps = 3, views = 4})
}

expect_reply_loaded :: proc(t: ^testing.T, reply: json.Object, want: []string, loc := #caller_location) {
	loaded, is_array := reply["loaded"].(json.Array)
	if !is_array {
		testing.fail_now(t, "the step reply has no loaded array", loc = loc)
	}
	testing.expectf(t, len(loaded) == len(want), "loaded is %v, want %v", loaded, want, loc = loc)
	for name, i in want {
		if i < len(loaded) {
			testing.expectf(t, loaded[i].(json.String) == name, "loaded is %v, want %v", loaded, want, loc = loc)
		}
	}
}

// With no time left, a real-clock Frame runs one job and one upload unit, so
// the Load takes several Frames. Lockstep and Headless wait for it.
@(test)
test_lockstep_waits_at_the_upload_pass_and_real_clock_spreads_the_load :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = textured_glb(png_make(1, 1, PNG_RGB, {1, 2, 3}))
	files["meshes/b.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	for mode in Run_Mode {
		s: State
		fake_host_init(&s, mode = mode, assets_dir = dir)
		s.packs.uploads.budget = 0
		platform := fake_platform(s.clock.fixed_dt)

		g_fake.next_commands = {fake_load("room", "mesh/a", "mesh/b")}
		frame_run(&s, platform)
		frame_run(&s, platform)
		frames := 2
		for g_fake.loadeds == 0 && frames < 10 {
			frame_run(&s, platform)
			frames += 1
		}
		testing.expect_value(t, g_fake.loadeds, 1)
		if mode == .Real_Clock {
			testing.expectf(t, frames > 2, "a real-clock Load of %v jobs ended in one Frame", 3)
		} else {
			testing.expect_value(t, frames, 2)
			testing.expect_value(t, g_fake.loaded_at, Fake_Command_Run{steps = 1, views = 2})
		}
		testing.expect_value(t, len(g_fake.loaded_manifest), 2)
		for line in g_fake.loaded_manifest {
			testing.expect(t, line.id >= u32(len(Primitive)))
		}
		when SPANS {
			rows := span_rows(&s.spans)
			testing.expect_value(t, rows[0].upload_peak_bytes, 0)
			testing.expect(t, rows[1].upload_peak_bytes > 0)
			testing.expect(t, rows[1].load_jobs_us > 0)
			testing.expect_value(t, rows[1].closes[.Upload], 1)
		}
		fake_host_destroy(&s)
	}
}

// The page calls back between Frames, so a Lockstep Frame cannot wait for a
// fetch. It runs no step, and loaded still fires before the next step.
@(test)
test_in_lockstep_a_frame_with_a_load_still_fetching_runs_no_step :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	dir := fetch_mesh_dir(t)
	defer os.remove_all(dir)
	s: State
	fake_host_init(&s, mode = .Lockstep, assets_dir = dir)
	defer fake_host_destroy(&s)
	fake: Fetch_Fake
	fetch_fake_attach(&s.packs, &fake, dir, {"meshes/a.glb"})
	platform := fake_platform(s.clock.fixed_dt)

	g_fake.next_commands = {fake_load("room", "mesh/a")}
	frame_run(&s, platform)
	frame_run(&s, platform)
	frame_run(&s, platform)
	testing.expect_value(t, g_fake.steps, 1)
	testing.expect_value(t, g_fake.loadeds, 0)

	fetch_fake_arrive(&s.packs, &fake, fake.started[0], true)
	frame_run(&s, platform)
	testing.expect_value(t, g_fake.steps, 2)
	testing.expect_value(t, g_fake.loaded_at, Fake_Command_Run{steps = 1, views = 2})
}
