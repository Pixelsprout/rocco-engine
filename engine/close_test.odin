#+test
package engine

import "core:encoding/json"
import "core:testing"

// A run whose first step returned a Scene with holds_close.
@(private = "file")
close_run_init :: proc(s: ^State, holds_close: bool) {
	fake_host_init(s)
	g_fake.holds_close = holds_close
	frame_run(s, fake_platform(s.clock.fixed_dt))
}

@(private = "file")
expect_close :: proc(t: ^testing.T, reply: json.Object, held: bool, loc := #caller_location) {
	testing.expect_value(t, reply["ok"].(json.Boolean) or_else false, true, loc)
	testing.expect_value(t, reply["held"].(json.Boolean) or_else !held, held, loc)
}

@(test)
test_a_close_is_not_held_with_the_field_off :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: State
	close_run_init(&s, holds_close = false)
	defer fake_host_destroy(&s)

	testing.expect(t, !host_close(&s))

	// The window is going, so a later Scene cannot keep the run alive.
	g_fake.holds_close = true
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect(t, !g_fake.close_asked)
	testing.expect(t, !host_close(&s))
}

@(test)
test_a_held_close_reaches_the_next_step_once :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: State
	close_run_init(&s, holds_close = true)
	defer fake_host_destroy(&s)
	testing.expect(t, !g_fake.close_asked)

	testing.expect(t, host_close(&s))
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect(t, g_fake.close_asked)

	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect(t, !g_fake.close_asked)
}

// A Frame can run no step, and the report waits for the next one.
@(test)
test_a_held_close_waits_for_a_frame_with_a_step :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: State
	close_run_init(&s, holds_close = true)
	defer fake_host_destroy(&s)

	testing.expect(t, host_close(&s))
	frame_run(&s, fake_platform(0))
	testing.expect_value(t, g_fake.steps, 1)
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect(t, g_fake.close_asked)
}

@(test)
test_a_second_close_is_one_more_report :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: State
	close_run_init(&s, holds_close = true)
	defer fake_host_destroy(&s)

	for _ in 0 ..< 2 {
		testing.expect(t, host_close(&s))
		frame_run(&s, fake_platform(s.clock.fixed_dt))
		testing.expect(t, g_fake.close_asked)
	}
}

// sokol sends the close of a Quit through the same event as the button.
@(test)
test_a_quit_answers_a_held_close :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	s: State
	close_run_init(&s, holds_close = true)
	defer fake_host_destroy(&s)

	testing.expect(t, host_close(&s))
	// As app_run_command does for the Quit of the game.
	s.quit = true
	testing.expect(t, !host_close(&s))
}

@(test)
test_bridge_close_is_held_then_reported_then_answered_with_a_quit :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	g_fake.holds_close = true
	step_run_request(t, &r, `{"op":"step"}`)

	for _ in 0 ..< 2 {
		expect_close(t, step_run_request(t, &r, `{"op":"close"}`), held = true)
		step_run_request(t, &r, `{"op":"step"}`)
		testing.expect(t, g_fake.close_asked)
		testing.expect(t, !r.s.bridge.quit)
	}

	g_fake.commands_out = 1
	step_run_request(t, &r, `{"op":"step"}`)
	g_fake.commands_out = 0
	testing.expect(t, !g_fake.close_asked)
	testing.expect(t, r.s.bridge.quit)
	testing.expect(t, !host_close(&r.s))
}

@(test)
test_bridge_close_with_the_field_off_ends_the_run :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)

	expect_close(t, step_run_request(t, &r, `{"op":"close"}`), held = false)
	testing.expect(t, r.s.bridge.quit)
}

// With devices off, no step gets the real devices, so the game would never see
// the close and the person could not end the run.
@(test)
test_the_close_button_of_a_driven_window_is_held_only_with_devices_on :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	for devices in ([]bool{true, false}) {
		r: Step_Run
		step_run_open(t, &r)
		defer step_run_close(&r)
		g_fake.holds_close = true
		step_run_request(t, &r, `{"op":"hello","devices":true}` if devices else `{"op":"hello"}`)
		step_run_request(t, &r, `{"op":"step"}`)

		testing.expect_value(t, host_close(&r.s), devices)
	}
}
