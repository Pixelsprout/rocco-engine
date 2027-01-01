#+test
package engine

import "core:encoding/json"
import "core:net"
import "core:testing"
import "core:time"

// Polls as frame_cb does, with no Frame, until the run ends. A closed socket can
// take a moment to show.
@(private = "file")
poll_until_end :: proc(r: ^Step_Run) -> (ended: bool) {
	for _ in 0 ..< 1000 {
		bridge_poll(&r.s, wait = false)
		if r.s.bridge.quit {
			return true
		}
		time.sleep(time.Millisecond)
	}
	return false
}

// Closes the Driver's connection. The next Driver has already dialled, and
// step_run_close closes that one.
@(private = "file")
driver_leaves :: proc(t: ^testing.T, r: ^Step_Run) {
	left := r.driver
	r.driver = driver_dial(t, bridge_transport_port(&r.s.bridge.transport))
	net.close(left)
}

@(private = "file")
expect_ends_with_driver :: proc(t: ^testing.T, hello: json.Object, want: bool, loc := #caller_location) {
	got, is_bool := hello["ends_with_driver"].(json.Boolean)
	testing.expectf(t, is_bool, "hello has no ends_with_driver: %v", hello, loc = loc)
	testing.expect_value(t, got, want, loc)
}

@(test)
test_a_run_ends_when_the_driver_that_asked_for_it_leaves :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	// A run that waits in Lockstep, one that plays and one that pauses.
	for clock in ([]string{"", `{"op":"play"}`, `{"op":"pause"}`}) {
		r: Step_Run
		step_run_open(t, &r)
		defer step_run_close(&r)
		expect_ends_with_driver(t, step_run_request(t, &r, `{"op":"hello","ends_with_driver":true}`), true)
		if clock != "" {
			step_run_request(t, &r, `{"op":"play"}`)
			step_run_request(t, &r, clock)
		}
		steps := r.s.steps
		bridge_poll(&r.s, wait = false)
		testing.expect(t, !r.s.bridge.quit)

		driver_leaves(t, &r)
		testing.expectf(t, poll_until_end(&r), "the run goes on after %q", clock)

		// frame_cb runs one more Frame after the end.
		frame_run(&r.s, fake_platform(r.s.clock.fixed_dt * 3))
		testing.expect_value(t, r.s.steps, steps)
	}
}

// The host must see the close before the last step, or a long request would keep
// the game open for as long as its steps take.
@(test)
test_a_run_ends_in_the_middle_of_a_step_request :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","ends_with_driver":true}`)
	step_run_send(t, &r, `{"op":"step","n":1000000}`)
	step_run_frame(&r)

	driver_leaves(t, &r)
	testing.expect(t, poll_until_end(&r))
	step_run_frame(&r)
	testing.expect_value(t, r.s.steps, 1)
}

// The host reads the socket during the steps, and must keep what it finds there.
@(test)
test_a_request_sent_during_the_steps_gets_its_reply_after_them :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","ends_with_driver":true}`)
	step_run_send(t, &r, `{"op":"step","n":3}`)
	driver_send(t, r.driver, "{\"op\":\"pause\"}\n{\"op\":\"quit\"}\n")
	for r.s.bridge.transport.holding {
		bridge_poll(&r.s, wait = false)
		testing.expect(t, !r.s.bridge.quit)
		step_run_frame(&r)
	}
	testing.expect_value(t, driver_read_reply(t, r.driver)["steps"].(json.Integer), 3)

	testing.expect(t, poll_until_end(&r))
	testing.expect_value(t, driver_read_lines(t, r.driver, 2), "{\"ok\":true,\"steps\":3}\n{\"ok\":true}\n")
}

@(test)
test_an_observer_cannot_end_the_run_with_its_connection :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	observer := observer_dial(t, &r, "editor")

	expect_error(t, observer_request(t, &r, observer, `{"op":"hello","ends_with_driver":true}`), "an Observer cannot end the run when it leaves")
	expect_ends_with_driver(t, observer_request(t, &r, observer, `{"op":"hello"}`), false)
	// The reply to an Observer shows the setting of the Driver.
	step_run_request(t, &r, `{"op":"hello","ends_with_driver":true}`)
	expect_ends_with_driver(t, observer_request(t, &r, observer, `{"op":"hello"}`), true)

	net.close(observer)
	for len(r.s.bridge.transport.connections) > 1 {
		bridge_poll(&r.s, wait = false)
	}
	testing.expect(t, !r.s.bridge.quit)
}

@(test)
test_hello_refuses_a_bad_ends_with_driver_and_keeps_the_setting :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","ends_with_driver":true}`)

	expect_error(t, step_run_request(t, &r, `{"op":"hello","ends_with_driver":1}`), `"ends_with_driver" must be true or false`)
	driver_leaves(t, &r)
	testing.expect(t, poll_until_end(&r))
}

// headless_run blocks on the sockets, so a Driver that leaves must wake it.
@(test)
test_a_headless_run_ends_with_its_driver :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	testing.set_fail_timeout(t, 30 * time.Second)
	for request in ([]string{`{"op":"scene"}`, `{"op":"step","n":1000000000}`}) {
		r: Step_Run
		step_run_open(t, &r)
		defer step_run_close(&r)
		r.s.mode = .Headless
		step_run_request(t, &r, `{"op":"hello","ends_with_driver":true}`)
		step_run_send(t, &r, request)

		driver_leaves(t, &r)
		headless_run(&r.s)
		testing.expect(t, r.s.bridge.quit)
	}
}

@(test)
test_a_run_goes_on_after_a_driver_that_did_not_ask_for_the_end :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	// The second list turns the setting off again.
	for hellos in ([][]string{{`{"op":"hello"}`}, {`{"op":"hello","ends_with_driver":true}`, `{"op":"hello"}`}}) {
		r: Step_Run
		step_run_open(t, &r)
		defer step_run_close(&r)
		for hello in hellos {
			step_run_request(t, &r, hello)
		}
		step_run_send(t, &r, `{"op":"step","n":3}`)

		driver_leaves(t, &r)
		for r.s.bridge.transport.holding || bridge_transport_driver(&r.s.bridge.transport) != nil {
			bridge_poll(&r.s, wait = false)
			step_run_frame(&r)
		}
		testing.expect(t, !r.s.bridge.quit)
		testing.expect_value(t, r.s.steps, 3)
	}
}

@(test)
test_the_next_driver_sets_its_own_end :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello"}`)
	driver_leaves(t, &r)

	expect_ends_with_driver(t, step_run_request(t, &r, `{"op":"hello"}`), false)
	expect_ends_with_driver(t, step_run_request(t, &r, `{"op":"hello","ends_with_driver":true}`), true)
	driver_leaves(t, &r)
	testing.expect(t, poll_until_end(&r))
}

// Its hello has no flag, so an answer to it would keep the game open.
@(test)
test_a_driver_that_waits_does_not_take_over_a_run_that_ends :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","ends_with_driver":true}`)
	first := r.driver
	r.driver = driver_dial(t, bridge_transport_port(&r.s.bridge.transport))
	driver_send(t, r.driver, "{\"op\":\"hello\"}\n")
	for len(r.s.bridge.transport.connections) < 2 {
		bridge_poll(&r.s, wait = false)
	}

	net.close(first)
	testing.expect(t, poll_until_end(&r))
	testing.expect(t, bridge_transport_driver(&r.s.bridge.transport) == nil)
}

@(test)
test_a_held_close_does_not_keep_a_run_whose_driver_left :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","devices":true,"ends_with_driver":true}`)
	g_fake.holds_close = true
	step_run_request(t, &r, `{"op":"step"}`)
	testing.expect(t, host_can_hold_close(&r.s))

	driver_leaves(t, &r)
	testing.expect(t, poll_until_end(&r))
	// sokol sends the end of the run here as a close of the window.
	testing.expect(t, !host_close(&r.s))
}

// A script can pipe its requests to nc, which closes its side before the replies.
@(test)
test_a_driver_that_closes_its_side_still_gets_its_replies :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_send(t, &r, "{\"op\":\"step\",\"n\":3}\n{\"op\":\"pause\"}")
	testing.expect_value(t, net.shutdown(r.driver, .Send), nil)

	for r.s.bridge.transport.holding {
		bridge_poll(&r.s, wait = false)
		step_run_frame(&r)
	}
	testing.expect_value(t, driver_read_reply(t, r.driver)["steps"].(json.Integer), 3)
	bridge_poll(&r.s, wait = false)
	testing.expect_value(t, driver_read_lines(t, r.driver, 1), "{\"ok\":true,\"steps\":3}\n")
}
