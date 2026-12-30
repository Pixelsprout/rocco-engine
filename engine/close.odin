package engine

// The person closes the window. If held, the window stays and the next step
// gets the report. sokol also sends the close of a Quit and of a Restart here,
// and those never wait. See ADR 0080.
host_close :: proc(s: ^State) -> (held: bool) {
	// With devices off, no step gets what the person does at the window.
	unseen := s.bridge.on && !bridge_devices_on(&s.bridge)
	if unseen || !host_can_hold_close(s) {
		s.closing = true
		return false
	}
	s.close_asked = true
	return true
}

host_can_hold_close :: proc(s: ^State) -> bool {
	return s.seam.curr.holds_close && !s.closing && !s.quit && !s.bridge.quit
}
