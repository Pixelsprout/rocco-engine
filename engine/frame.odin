package engine

import "core:strings"
import "core:time"

// What one Frame reads from the window and asks of it. Tests pass fakes, so a
// Frame runs without sokol.
Frame_Platform :: struct {
	frame_duration: f64,
	capture_start: i64,
	window:         Ui_Window,
	mouse_locked:   bool,
	lock_mouse:     proc(locked: bool),
	commit:         proc(),
	// Called once, after the first commit. A Page waits for it on the web.
	first_frame:    proc(),
	request_quit:   proc(),
	// Puts text on the system clipboard. False when the system did not take
	// it. nil when the run has no clipboard.
	put_clipboard:  Clipboard_Put,
	// Zero when the run opens no folder dialog.
	folder_dialog:  Folder_Dialog_System,
}

// Runs one Frame: the fixed steps through the Seam's Game calls, their
// Commands and Queries, then the render.
frame_run :: proc(s: ^State, platform: Frame_Platform) {
	s.window = platform.window
	// The win32 loop runs one more frame after request_quit, before it reads
	// WM_CLOSE. Skip it, so Frame Count matches the limit on every OS.
	if exit_after_frames_reached(s.exit_after_frames, s.frame_count) {
		return
	}

	// One fixed interval leaves the accumulator at zero after the step, so
	// Lockstep runs exactly one fixed step per Frame.
	if s.capture.on { capture_frame_begin(&s.capture, s.frame_count+1, s.steps, platform.frame_duration, platform.window, platform.capture_start) }
	s.input.pointer.locked = platform.mouse_locked
	playing := bridge_playing(&s.bridge)
	real_clock := s.mode == .Real_Clock || playing
	frame_time := platform.frame_duration if real_clock else s.clock.fixed_dt
	s.small_scenes.limited = real_clock
	s.seam.folders.wait = !real_clock
	// A paused Bridge Frame runs no step, so it runs no upload pass either:
	// the Model changes only in the steps that a Driver asks for.
	// A blocking pass cannot wait for a fetch on the web, so the Frame runs no
	// step, and each loaded still fires before the step after its Load.
	fetching := false
	if !bridge_paused(&s.bridge) {
		block := !real_clock
		fetching = seam_upload_pass(&s.seam, &s.bridge.loaded if s.bridge.on && !playing else nil, &s.spans, block) && block
	}
	if !s.bridge.on {
		folder_dialog_run(&s.seam.dialog, platform.folder_dialog if s.mode == .Real_Clock else {}, &s.input)
	}
	// Before the clock, which takes the owed step that says if this Frame is paused.
	link_run(&s.seam.link, steps = !bridge_paused(&s.bridge))
	if !fetching {
		clock_add_frame(&s.clock, bridge_clock_time(&s.bridge, frame_time))
	}
	steps := 0
	for dt in clock_next_step(&s.clock) {
		// seam_step consumes the results. Every step of a Frame gets the ui
		// of the last hit test.
		// The Scene of the step before has no pictures yet.
		if steps > 0 {
			clear(&s.ui.drawn)
			seam_set_ui(&s.seam, ui_results(&s.ui))
		}
		before := roc_heap_counters()
		// Under the Bridge, the real devices reach step only after the Driver
		// turns devices on in hello. The debug camera always reads the latch.
		step_input: Step_Input
		commands_json: ^strings.Builder
		command_starts: ^[dynamic]int
		if s.bridge.on {
			step_input = bridge_input_take(&s.bridge, &s.input, &s.input_buffers, platform.window)
			commands_json = &s.bridge.commands
			command_starts = bridge_command_starts(&s.bridge)
		} else {
			// input_take drops the pointer's presses, so the pointer goes first.
			pointer := pointer_take(&s.input.pointer, &s.input_buffers.pointer, platform.window)
			step_input = input_take(&s.input, &s.input_buffers)
			step_input.pointer = pointer
		}
		if s.capture.on { commands_json = &s.capture.builder }
		step_input.window = ui_window_logical(platform.window)
		from_link := frame_take_ports(s)
		step_input.links = from_link.events
		if s.bridge.on && !playing { bridge_link_record(&s.bridge.link, s.steps + 1, from_link) }
		step_input.close_asked, s.close_asked = s.close_asked, false
		step_input.pointer.inside &&= pointer_in_window(step_input.pointer.pos, step_input.window)
		s.pointer = {pos = step_input.pointer.pos, inside = step_input.pointer.inside}
		s.seam.put_clipboard = frame_clipboard(&s.bridge, platform.put_clipboard)
		step_time, view_time, quit := seam_step(&s.seam, step_input, dt, &s.spans, commands_json, hide_private = s.capture.on, command_starts = command_starts)
		audio_advance(&s.audio, dt)
		steps += 1
		s.steps += 1
		if s.capture.on { capture_step_end(&s.capture, s.steps) }
		alloc := roc_heap_report(s.steps, before, time.duration_microseconds(step_time), time.duration_microseconds(view_time))
		if s.alloc_report {
			alloc_report_print(alloc)
		}
		if s.bridge.on {
			bridge_step_taken(s, alloc, quit)
		}
	}

	alpha := clock_alpha(&s.clock)
	prev, curr := seam_scenes(&s.seam)
	// Lockstep's Alpha is 0, which draws prev.
	if bridge_paused(&s.bridge) {
		prev = curr
	}
	aspect := platform.window.size.x / platform.window.size.y
	view: Frame_View
	if s.use_debug_camera {
		camera_look(&s.debug_camera, &s.input)
		camera_fly(&s.debug_camera, &s.input, f32(min(frame_time, MAX_FRAME_TIME)))
		c := &s.debug_camera
		view = {
			view_proj = camera_proj(c, aspect) * camera_view(c),
			camera = {eye = c.eye, target = camera_target(c), up = c.up, fov_y = c.fovy},
			aspect = aspect,
		}
	} else {
		view = frame_render_camera(&s.frame_render, prev, curr, alpha, aspect)
	}
	cursor := Cursor.Locked if s.use_debug_camera else curr.cursor
	// The person needs the pointer in the dialog.
	if s.seam.dialog.state == .Open { cursor = .Free }
	if (cursor == .Locked) != platform.mouse_locked {
		platform.lock_mouse(cursor == .Locked)
	}

	// Headless submits nothing, so its render Spans stay at zero.
	renders := s.mode != .Headless
	s.frame_render.particles_paused = bridge_paused(&s.bridge)
	s.frame_render.render_time = f32(f64(s.steps) / f64(s.launch.step_hz))
	frame_render_draw(&s.frame_render, prev, curr, alpha, view, &s.renderer.meshes, &s.renderer.skies, &s.renderer.images, &s.ui, platform.window, &s.spans, renders)
	// The scene op replies the results that the next step gets, so they take
	// the hit test of the layout that the window shows.
	ui_hit_test(&s.ui, s.pointer, platform.window)
	seam_set_ui(&s.seam, ui_results(&s.ui))
	if renders {
		span := span_open()
		if s.capture.on { s.capture.row.commit_start = capture_tick() }
		platform.commit()
		if s.capture.on { s.capture.row.commit_end = capture_tick() }
		span_close(&s.spans, .Commit, span)
		if s.frame_count == 0 {
			platform.first_frame()
		}
	}
	if s.capture.on { capture_frame_end(&s.capture, s.steps, steps, alpha, view.camera, s.seam.has_prev) }
	s.frame_count += 1
	span_frame_end(&s.spans, s.frame_count, steps, s.frame_render.stats)

	if exit_after_frames_reached(s.exit_after_frames, s.frame_count) {
		bridge_frame_limit_reached(s)
		platform.request_quit()
	}

	frame_end(&s.mem)
	// Under the Bridge with devices off, no step takes the real latch, so it
	// drops what a step would take. With devices on, the latch keeps its edges
	// for the next step, so a tap while the run pauses still reaches it. After
	// play, the person sees a pause, and a tap in it does nothing.
	if s.bridge.on && (!bridge_devices_on(&s.bridge) || (bridge_paused(&s.bridge) && bridge_clock(&s.bridge) == .Stopped)) {
		input_drop(&s.input)
	}
	input_end_frame(&s.input)
}

// Gives the next step the messages of the Driver, then the ones of the Runner.
// curr is the Scene the window shows, whose QueryResults this step gets, so a
// tell followed by a step is delivered in it.
@(private = "file")
frame_take_ports :: proc(s: ^State) -> (from_link: Link_Delivery) {
	queries := s.seam.curr.queries.elements[:s.seam.curr.queries.length]
	texts := make([dynamic]Port_Message, context.temp_allocator)
	bytes := make([dynamic]Port_Bytes, context.temp_allocator)
	if s.bridge.on {
		bridge_ports_take(&s.bridge.ports, queries, &texts)
	}
	from_link = link_take(&s.seam.link, queries)
	for m in from_link.messages {
		switch m.kind {
		case .Text:
			append(&texts, Port_Message{port = roc_str_from_slice(m.port), msg = roc_str_from_slice(m.data)})
		case .Bytes:
			append(&bytes, Port_Bytes{port = roc_str_from_slice(m.port), bytes = roc_list_from_slice(transmute([]u8)m.data)})
		}
	}
	seam_set_ports(&s.seam, roc_list_from_slice(texts[:]), roc_list_from_slice(bytes[:]))
	return
}

// A Driver's run must not change the clipboard of the person at the machine.
// The Driver reads the text in the step reply. With devices on, the person is
// at the devices, so a Copy is theirs.
frame_clipboard :: proc(b: ^Bridge, system_put: Clipboard_Put) -> Clipboard_Put {
	if b.on && (system_put == nil || !bridge_devices_on(b)) {
		return proc(text: string) -> bool {return true}
	}
	return system_put
}

// With no display the dpi is 1, and the rest of the Launch's window has no reader.
headless_window :: proc(launch: Launch) -> Ui_Window {
	return {size = {f32(launch.window.width), f32(launch.window.height)}, dpi = 1}
}

// Holds no sokol call, so a Headless run needs no window and no GPU.
headless_platform :: proc(s: ^State) -> Frame_Platform {
	return {frame_duration = s.clock.fixed_dt, window = headless_window(s.launch), lock_mouse = headless_lock_mouse, request_quit = headless_request_quit}
}

// Runs Frames until the Frame limit or a Quit, then returns.
headless_run :: proc(s: ^State) {
	platform := headless_platform(s)
	for !s.quit && !exit_after_frames_reached(s.exit_after_frames, s.frame_count) {
		bridge_wait_for_steps(s)
		if s.bridge.quit {
			return
		}
		frame_run(s, platform)
	}
}

@(private = "file")
headless_lock_mouse :: proc(locked: bool) {}

// headless_run stops at the Frame limit itself.
@(private = "file")
headless_request_quit :: proc() {}
