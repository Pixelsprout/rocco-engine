#+test
package engine

import "core:testing"

// A page frame that draws, whose GPU work has not finished.
@(private = "file")
draw_page_frame :: proc(t: ^testing.T, g: ^Page_Gate, b: ^Bridge) {
	_, draws := page_gate_take(g, b, false, 0.016)
	testing.expect(t, draws)
	page_gate_submitted(g)
}

@(test)
test_page_gate_holds_a_frame_until_the_gpu_finishes_one :: proc(t: ^testing.T) {
	g: Page_Gate
	b: Bridge
	for _ in 0 ..< PAGE_FRAMES_IN_FLIGHT {
		draw_page_frame(t, &g, &b)
	}
	_, draws := page_gate_take(&g, &b, false, 0.016)
	testing.expect(t, !draws)

	page_gate_finished(&g)
	_, draws = page_gate_take(&g, &b, false, 0.016)
	testing.expect(t, draws)
}

@(test)
test_page_gate_gives_the_time_of_the_held_frames_to_the_next_one :: proc(t: ^testing.T) {
	g: Page_Gate
	b: Bridge
	for _ in 0 ..< PAGE_FRAMES_IN_FLIGHT {
		draw_page_frame(t, &g, &b)
	}
	page_gate_take(&g, &b, false, 0.25)
	page_gate_take(&g, &b, false, 0.5)
	page_gate_finished(&g)

	duration, _ := page_gate_take(&g, &b, false, 0.25)
	testing.expect_value(t, duration, 1)
	duration, _ = page_gate_take(&g, &b, false, 0.25)
	testing.expect_value(t, duration, 0.25)
}

@(test)
test_page_gate_under_the_bridge_draws_one_frame_at_a_time :: proc(t: ^testing.T) {
	g: Page_Gate
	b := Bridge{on = true, owed_steps = 5}
	draw_page_frame(t, &g, &b)
	_, draws := page_gate_take(&g, &b, false, 0.016)
	testing.expect(t, !draws)

	page_gate_finished(&g)
	draw_page_frame(t, &g, &b)
}

@(test)
test_page_gate_draws_nothing_while_a_screenshot_reply_waits_or_leaves :: proc(t: ^testing.T) {
	g: Page_Gate
	b := Bridge{on = true}
	b.transport.holding = true
	_, draws := page_gate_take(&g, &b, false, 0.016)
	testing.expect(t, !draws)

	b.transport.holding = false
	_, draws = page_gate_take(&g, &b, true, 0.016)
	testing.expect(t, !draws)

	_, draws = page_gate_take(&g, &b, false, 0.016)
	testing.expect(t, draws)
}

// A step op holds its reply until its last step, so its Frames must go on.
@(test)
test_page_gate_draws_the_steps_of_a_held_step_reply :: proc(t: ^testing.T) {
	g: Page_Gate
	b := Bridge{on = true, owed_steps = 2}
	b.transport.holding = true
	_, draws := page_gate_take(&g, &b, true, 0.016)
	testing.expect(t, draws)
}
