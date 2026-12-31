package engine

// Only a browser calls frame_cb while the GPU is behind. A native swapchain
// blocks instead.
PAGE_GATE :: ODIN_OS == .Freestanding
// The browser says that a Frame finished a little late, so a page that keeps
// up can have this many Frames in flight.
PAGE_FRAMES_IN_FLIGHT :: 3
// A Driver waits for the GPU at a screenshot, so a Bridge run queues no Frame
// behind another.
PAGE_BRIDGE_FRAMES_IN_FLIGHT :: 1

// Decides which of the browser's animation frames draw a Frame.
Page_Gate :: struct {
	// The Frames whose GPU work has not finished.
	in_flight: int,
	// The time of the animation frames that drew nothing since the last Frame.
	held_time: f64,
}

// Returns the time that the Frame covers, and false when the page must draw
// nothing now. A Frame can block the page's thread for seconds, and the browser
// sends a large reply only between them, so a paused run draws none until the
// reply has left. reply_leaving is bridge_transport_leaving.
page_gate_take :: proc(g: ^Page_Gate, b: ^Bridge, reply_leaving: bool, frame_duration: f64) -> (duration: f64, draws: bool) {
	g.held_time += frame_duration
	limit := PAGE_BRIDGE_FRAMES_IN_FLIGHT if b.on else PAGE_FRAMES_IN_FLIGHT
	if g.in_flight >= limit || (bridge_paused(b) && (b.transport.holding || reply_leaving)) {
		return 0, false
	}
	duration = g.held_time
	g.held_time = 0
	return duration, true
}

page_gate_submitted :: proc(g: ^Page_Gate) {
	g.in_flight += 1
}

page_gate_finished :: proc(g: ^Page_Gate) {
	g.in_flight -= 1
}
