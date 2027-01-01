#+test
package engine

import "core:encoding/json"
import "core:net"
import "core:testing"

// A Frame that lasts this many fixed steps of wall-clock time.
@(private = "file")
play_frame :: proc(r: ^Step_Run, steps: f64) {
	frame_run(&r.s, fake_platform(r.s.clock.fixed_dt * steps))
}

@(private = "file")
play_open :: proc(t: ^testing.T, r: ^Step_Run) {
	step_run_open(t, r)
	step_run_request(t, r, `{"op":"hello","name":"runner","devices":true}`)
	expect_ok(t, step_run_request(t, r, `{"op":"play"}`))
}

@(private = "file")
expect_ok :: proc(t: ^testing.T, reply: json.Object, loc := #caller_location) {
	testing.expectf(t, reply["ok"].(json.Boolean), "the host refused: %v", reply, loc = loc)
}

@(private = "file")
expect_playing :: proc(t: ^testing.T, hello: json.Object, playing: bool, loc := #caller_location) {
	got, is_bool := hello["playing"].(json.Boolean)
	testing.expect(t, is_bool, "hello has no playing", loc = loc)
	testing.expect_value(t, got, playing, loc)
}

@(test)
test_play_follows_the_wall_clock_and_pause_stops_it :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)

	play_frame(&r, 3)
	testing.expect_value(t, r.s.steps, 0)
	expect_playing(t, step_run_request(t, &r, `{"op":"hello"}`), false)

	play := step_run_request(t, &r, `{"op":"play"}`)
	expect_ok(t, play)
	testing.expect_value(t, play["steps"].(json.Integer), 0)
	play_frame(&r, 3.5)
	testing.expect_value(t, r.s.steps, 3)
	play_frame(&r, 0.25)
	testing.expect_value(t, r.s.steps, 3)
	play_frame(&r, 0.5)
	testing.expect_value(t, r.s.steps, 4)
	// A step that no request asked for sends no reply of its own.
	expect_playing(t, step_run_request(t, &r, `{"op":"hello"}`), true)

	pause := step_run_request(t, &r, `{"op":"pause"}`)
	expect_ok(t, pause)
	testing.expect_value(t, pause["steps"].(json.Integer), 4)
	play_frame(&r, 3)
	testing.expect_value(t, r.s.steps, 4)
	expect_playing(t, step_run_request(t, &r, `{"op":"hello"}`), false)
}

// play leaves a part of a step on the clock, which must not add a step here.
@(test)
test_step_works_in_a_pause_and_not_while_the_run_plays :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)

	play_frame(&r, 1.999)
	testing.expect_value(t, r.s.steps, 1)
	expect_error(t, step_run_request(t, &r, `{"op":"step"}`), "the run plays, so pause it before a step")
	testing.expect_value(t, r.s.steps, 1)

	expect_ok(t, step_run_request(t, &r, `{"op":"pause"}`))
	testing.expect_value(t, step_run_request(t, &r, `{"op":"step"}`)["steps"].(json.Integer), 2)
	testing.expect_value(t, step_run_request(t, &r, `{"op":"step","n":5}`)["steps"].(json.Integer), 7)
	play_frame(&r, 3)
	testing.expect_value(t, r.s.steps, 7)

	expect_ok(t, step_run_request(t, &r, `{"op":"play"}`))
	play_frame(&r, 1.5)
	testing.expect_value(t, r.s.steps, 8)
}

@(test)
test_real_devices_reach_a_playing_run :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","devices":true}`)
	// The Input of a step request ends with its steps.
	step_run_request(t, &r, `{"op":"step","held":["A"],"gamepads":[{"held":["South"]}]}`)
	step_run_request(t, &r, `{"op":"play"}`)

	key_down(&r.s.input, .W)
	mouse_move(&r.s.input, 4, 5)
	play_frame(&r, 1.5)
	expect_keys(t, g_fake.held[:g_fake.held_len], {KEY_W})
	expect_keys(t, g_fake.pressed[:g_fake.pressed_len], {KEY_W})
	testing.expect_value(t, g_fake.mouse, [2]f32{4, 5})
	testing.expect_value(t, g_fake.gamepads_len, 0)

	play_frame(&r, 1)
	expect_keys(t, g_fake.held[:g_fake.held_len], {KEY_W})
	expect_keys(t, g_fake.pressed[:g_fake.pressed_len], {})
	testing.expect_value(t, g_fake.mouse, [2]f32{})
}

// Taps, clicks, text and mouse movement in the pause, before and after a Frame.
@(private = "file")
use_devices_in_the_pause :: proc(r: ^Step_Run) {
	for i in 0 ..< 2 {
		key_down(&r.s.input, .SPACE)
		key_up(&r.s.input, .SPACE)
		mouse_move(&r.s.input, 40, 50)
		real_pointer(r, .MOUSE_DOWN)
		real_pointer(r, .MOUSE_UP)
		text_on_char(&r.s.input.text, 'x', 0)
		if i == 0 {
			play_frame(r, 1)
		}
	}
}

@(private = "file")
expect_no_edges :: proc(t: ^testing.T, loc := #caller_location) {
	expect_keys(t, g_fake.pressed[:g_fake.pressed_len], {}, loc)
	testing.expect_value(t, g_fake.mouse, [2]f32{}, loc)
	testing.expect_value(t, g_fake.pointer.pressed_len, 0, loc)
	testing.expect_value(t, g_fake.pointer.released_len, 0, loc)
	testing.expect_value(t, g_fake.pointer.held_len, 0, loc)
}

@(test)
test_a_pause_after_play_drops_the_presses_of_the_real_devices :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)
	play_frame(&r, 1.5)

	step_run_request(t, &r, `{"op":"pause"}`)
	use_devices_in_the_pause(&r)
	step_run_request(t, &r, `{"op":"step"}`)
	testing.expect_value(t, g_fake.steps, 2)
	expect_no_edges(t)

	use_devices_in_the_pause(&r)
	step_run_request(t, &r, `{"op":"play"}`)
	play_frame(&r, 1.5)
	testing.expect_value(t, g_fake.steps, 3)
	expect_no_edges(t)
}

@(test)
test_a_key_that_went_down_in_a_pause_is_held_and_not_pressed :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)
	play_frame(&r, 1.5)

	step_run_request(t, &r, `{"op":"pause"}`)
	key_down(&r.s.input, .W)
	real_pointer(&r, .MOUSE_DOWN)
	step_run_request(t, &r, `{"op":"step","tap":["Space"]}`)
	expect_keys(t, g_fake.held[:g_fake.held_len], {KEY_W})
	expect_keys(t, g_fake.pressed[:g_fake.pressed_len], {KEY_SPACE})
	testing.expect_value(t, g_fake.pointer.held_len, 1)
	testing.expect_value(t, g_fake.pointer.pressed_len, 0)

	key_down(&r.s.input, .A)
	step_run_request(t, &r, `{"op":"play"}`)
	play_frame(&r, 1.5)
	expect_keys(t, g_fake.held[:g_fake.held_len], {KEY_A, KEY_W})
	expect_keys(t, g_fake.pressed[:g_fake.pressed_len], {})
}

// Both edges come between two steps, as in a slow Frame.
@(test)
test_a_playing_run_gets_a_key_and_a_button_that_go_up_and_down_again :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)
	key_down(&r.s.input, .W)
	real_pointer(&r, .MOUSE_DOWN)
	play_frame(&r, 1.5)

	key_up(&r.s.input, .W)
	key_down(&r.s.input, .W)
	real_pointer(&r, .MOUSE_UP)
	real_pointer(&r, .MOUSE_DOWN)
	play_frame(&r, 1)
	expect_keys(t, g_fake.held[:g_fake.held_len], {KEY_W})
	expect_keys(t, g_fake.pressed[:g_fake.pressed_len], {KEY_W})
	testing.expect_value(t, g_fake.pointer.held_len, 1)
	testing.expect_value(t, g_fake.pointer.pressed_len, 1)
	testing.expect_value(t, g_fake.pointer.released_len, 1)
}

// The pause ends when the steps start, so a person can play along with them.
@(test)
test_a_press_during_the_steps_of_a_request_reaches_the_game_after_a_pause :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"pause"}`)
	key_down(&r.s.input, .W)
	play_frame(&r, 1)

	step_run_send(t, &r, `{"op":"step","n":3}`)
	step_run_frame(&r)
	expect_keys(t, g_fake.held[:g_fake.held_len], {KEY_W})
	expect_keys(t, g_fake.pressed[:g_fake.pressed_len], {})
	key_down(&r.s.input, .SPACE)
	key_up(&r.s.input, .SPACE)
	step_run_frame(&r)
	expect_keys(t, g_fake.pressed[:g_fake.pressed_len], {KEY_SPACE})
	step_run_until_reply(&r)
	driver_read_reply(t, r.driver)
}

@(test)
test_a_pad_button_that_went_down_in_a_pause_is_held_and_not_pressed :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)
	gamepad_latch_poll(&r.s.input.gamepads, {{id = 1}})
	play_frame(&r, 1.5)

	step_run_request(t, &r, `{"op":"pause"}`)
	gamepad_latch_poll(&r.s.input.gamepads, {{id = 1, buttons = {.South}}})
	step_run_request(t, &r, `{"op":"step"}`)
	if testing.expect_value(t, g_fake.gamepads_len, 1) {
		expect_pad_buttons(t, &g_fake.gamepads[0], {.South}, {})
	}
}

// guide/bridge.md promises this to each Driver that only steps.
@(test)
test_a_pause_with_no_play_before_it_keeps_the_presses :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","devices":true}`)
	expect_ok(t, step_run_request(t, &r, `{"op":"pause"}`))

	key_down(&r.s.input, .SPACE)
	key_up(&r.s.input, .SPACE)
	play_frame(&r, 1)
	step_run_request(t, &r, `{"op":"step"}`)
	expect_keys(t, g_fake.pressed[:g_fake.pressed_len], {KEY_SPACE})
}

@(test)
test_an_observer_sees_that_the_run_plays_and_cannot_pause_it :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)
	observer := observer_dial(t, &r, "editor")
	defer net.close(observer)

	expect_error(t, observer_request(t, &r, observer, `{"op":"pause"}`), `an Observer cannot send "pause"`)
	expect_playing(t, observer_request(t, &r, observer, `{"op":"hello"}`), true)
	step_run_request(t, &r, `{"op":"pause"}`)
	expect_error(t, observer_request(t, &r, observer, `{"op":"play"}`), `an Observer cannot send "play"`)
	expect_playing(t, observer_request(t, &r, observer, `{"op":"hello"}`), false)
}

@(test)
test_an_observer_hears_a_playing_run_and_the_step_reply_has_only_its_steps :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)
	observer := observer_dial(t, &r, "log")
	defer net.close(observer)
	observer_request(t, &r, observer, `{"op":"hear"}`)

	g_fake.next_commands = {fake_log("one"), fake_log("two")}
	play_frame(&r, 1.5)
	testing.expect_value(t, driver_read_lines(t, observer, 2), `{"event":"command","steps":1,"command":{"Log":"one"}}` + "\n" + `{"event":"command","steps":1,"command":{"Log":"two"}}` + "\n")

	step_run_request(t, &r, `{"op":"pause"}`)
	g_fake.next_commands = {fake_log("three")}
	commands := step_run_request(t, &r, `{"op":"step"}`)["commands"].(json.Array)
	if testing.expect_value(t, len(commands), 1) {
		testing.expect_value(t, commands[0].(json.Object)["Log"].(json.String), "three")
	}
}

@(test)
test_a_playing_run_pauses_when_its_driver_leaves :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)
	play_frame(&r, 1.5)
	observer := observer_dial(t, &r, "editor")
	defer net.close(observer)

	net.close(r.driver)
	for bridge_transport_driver(&r.s.bridge.transport) != nil {
		bridge_poll(&r.s, wait = false)
	}
	play_frame(&r, 3)
	testing.expect_value(t, r.s.steps, 1)
	expect_playing(t, observer_request(t, &r, observer, `{"op":"hello"}`), false)

	r.driver = driver_dial(t, bridge_transport_port(&r.s.bridge.transport))
	expect_playing(t, step_run_request(t, &r, `{"op":"hello"}`), false)
	testing.expect_value(t, step_run_request(t, &r, `{"op":"step"}`)["steps"].(json.Integer), 2)
}

@(test)
test_a_quit_from_the_game_ends_a_playing_run :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	play_open(t, &r)
	defer step_run_close(&r)

	g_fake.next_commands = {{tag = .Quit}}
	play_frame(&r, 1.5)
	testing.expect(t, r.s.bridge.quit)
}

// A Headless Frame has no display to wait for, so it cannot follow the wall clock.
@(test)
test_a_headless_run_cannot_play :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	r.s.mode = .Headless

	expect_error(t, step_run_request(t, &r, `{"op":"play"}`), "a Headless run has no Real clock")
	testing.expect_value(t, step_run_request(t, &r, `{"op":"step"}`)["steps"].(json.Integer), 1)
}
