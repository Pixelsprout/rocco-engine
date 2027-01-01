package engine

import sapp "../sokol-odin/sokol/app"
import sg "../sokol-odin/sokol/gfx"
import sglue "../sokol-odin/sokol/glue"
import slog "../sokol-odin/sokol/log"
import "core:fmt"
import "core:mem"
import "core:strings"
import "system"

import "base:runtime"

State :: struct {
	mem:               Memory,
	ctx:               runtime.Context,
	frame_count:       int,
	clock:             Clock,
	input:             Input_Latch,
	input_buffers:     Input_Buffers,
	gamepad_reader:    Gamepad_Reader,
	read_gamepads:     bool,
	renderer:          Renderer,
	debug_camera:      Debug_Camera,
	use_debug_camera:  bool,
	seam:              Seam,
	// The game's Launch. The host owns it from before init until shutdown.
	launch:            Launch,
	packs:             Packs,
	alloc_report:      bool,
	steps:             u64,
	frame_render:      Frame_Render,
	small_scenes:      Small_Scenes,
	ui:                Ui,
	particles:         Particles,
	exit_after_frames: int, // 0 runs forever
	mode:              Run_Mode,
	// Set by Quit. It ends a Headless run. A windowed run asks sokol to quit.
	quit:              bool,
	// A close that the game holds. The next step takes it.
	close_asked:       bool,
	// A close that the game did not hold. A later Scene cannot stop it.
	closing:           bool,
	spans:             Span_Sink,
	capture:           Capture_Sink,
	bridge:            Bridge,
	page_gate:         Page_Gate,
	store:             Store,
	// Set by Restart. The host runs it after it has destroyed the rest.
	restart:           Restart,
	audio:             Audio,
	// The pointer of the last step taken, for the hit test after the layout.
	pointer:           Ui_Pointer,
	// The window of the last Frame. The inject op reads its dpi.
	window:            Ui_Window,
}

// State is global because the sokol callbacks are "c" procs with no user data.
g_state: State

app_run :: proc(calls: Game_Calls) -> (err: mem.Allocator_Error) {
	// The Bridge opens a socket, so this comes first.
	platform_restart_begin()
	memory_init(&g_state.mem) or_return

	g_state.ctx = context
	g_state.ctx.temp_allocator = g_state.mem.frame_allocator
	context = g_state.ctx

	bridge_port := bridge_port_from_env()
	options := host_options_from_env(bridge = bridge_port > 0)
	if bridge_port > 0 {
		bridge_open_or_exit(&g_state.bridge, bridge_port, context.allocator)
	}
	roc_heap_init(context.allocator)
	// A bad Launch ends the run, so a typo cannot change the run silently.
	if field, rule, ok := host_build(&g_state, options, calls, app_run_command); !ok {
		system.eprintfln("Launch.%v %v, so the run ends", field, rule)
		system.exit(1)
	}

	if g_state.mode == .Headless {
		host_open_headless(&g_state, FRAME_RENDER_SUBMITS_NONE) or_return
		app_session_open()
		headless_run(&g_state)
		app_shutdown()
		restart_run(&g_state.restart)
		return
	}

	when ODIN_OS == .Darwin { platform_watch_app_quit() }
	sapp.run(app_desc(g_state.launch, g_state.mode, g_state.mem.perm_allocator))
	// Windows and Linux come back here once sokol has destroyed the window.
	when ODIN_OS != .Freestanding {
		restart_run(&g_state.restart)
	}

	return
}

host_options_from_env :: proc(bridge: bool) -> Host_Options {
	exit_after_frames := exit_after_frames_from_env()
	mode := run_mode_from_env(exit_after_frames, bridge)
	capture_csv := system.get_env(CAPTURE_ENV, context.temp_allocator)
	debug_camera := debug_camera_from_env()
	debug_diagnostic, valid := run_switch_parse(system.get_env(CAPTURE_DEBUG_CAMERA_ENV, context.temp_allocator))
	if !valid { system.eprintfln("%v must be 0 or 1", CAPTURE_DEBUG_CAMERA_ENV); system.exit(1) }
	if problem := capture_problem(capture_csv, exit_after_frames, mode, bridge, debug_camera, debug_diagnostic); problem != "" {
		system.eprintln(problem)
		system.exit(1)
	}
	return {
		capture_csv = capture_csv,
		mode = mode,
		exit_after_frames = exit_after_frames,
		assets_dir = assets_dir_from_env(),
		seed = seed_from_env(),
		args = args_from_env(),
		store = store_place_from_env(mode),
		imports = import_place_from_env(mode, exit_after_frames),
		started = start_time_from_env(mode),
		folder = start_folder_from_env(mode),
		spans_csv = spans_csv_from_env(exit_after_frames),
		debug_camera = debug_camera,
		alloc_report = alloc_report_from_env(),
		read_gamepads = !no_gamepads_from_env(),
		audio_device = mode != .Headless,
		load_workers = load_workers_from_env(),
		runner = {address = system.get_env(RUNNER_ENV, context.temp_allocator), token = system.get_env(RUNNER_TOKEN_ENV, context.temp_allocator)},
	}
}

// The window the Launch asks for. Lockstep turns vsync off whatever the
// Launch says, so frame pacing does not wait inside the render Spans. sokol
// turns a swap_interval of 0 into 1, so it needs the flags. On Metal,
// CADisplayLink still calls frame_cb once per display refresh. The title is
// a fresh cstring from allocator; sokol copies it when the run starts.
app_desc :: proc(launch: Launch, mode: Run_Mode, allocator: mem.Allocator) -> sapp.Desc {
	window := launch.window
	// A browser presents only on its own refresh, and rejects any other
	// WebGPU present mode.
	vsync_off := ODIN_OS != .Freestanding && (mode == .Lockstep || !window.vsync)
	return {
		init_cb = init_cb,
		frame_cb = frame_cb,
		cleanup_cb = cleanup_cb,
		width = i32(window.width),
		height = i32(window.height),
		// The MSAA is in the render target, which the swapchain only copies.
		sample_count = 1,
		high_dpi = window.high_dpi,
		fullscreen = window.fullscreen,
		window_title = strings.clone_to_cstring(roc_str_string(&window.title), allocator),
		logger = {func = app_log},
		event_cb = event_cb,
		enable_clipboard = true,
		clipboard_size = CLIPBOARD_BUFFER,
		disable_vsync = vsync_off,
		metal = {disable_display_sync = vsync_off},
		html5 = {update_document_title = true},
	}
}

// The sokol sizes the capacities need. The caller sets the environment,
// because only a running sokol app has one.
app_gfx_desc :: proc(capacity: Capacity, cascades: int) -> sg.Desc {
	textures := texture_pool_size(capacity)
	return {
		logger = {func = slog.func},
		buffer_pool_size = 3 * i32(capacity.meshes) + 3 * FAR_GROUND_PIECE_LIMIT + 3 * SCATTER_PLACEMENT_LIMIT + 4 + 2 + 1 + i32(instance_slot_count(cascades)) + SMALL_SCENE_BUFFERS,
		shader_pool_size = (SHADER_ASSET_LIMIT+1) * len(SHADER_PROGRAM_NAMES) + 32 + 1 + 3 + 5 + 1 + 1,
		pipeline_pool_size = (SHADER_ASSET_LIMIT+1) * SHADER_PIPELINE_LIMIT + 64 + 2 + 7 + 9 + 2 + 1,
		image_pool_size = textures,
		sampler_pool_size = textures,
		view_pool_size = view_pool_size(capacity),
		uniform_buffer_size = uniform_buffer_size(capacity, cascades),
	}
}

init_cb :: proc "c" () {
	context = g_state.ctx

	gfx := app_gfx_desc(g_state.launch.capacity, int(g_state.launch.shadow_cascades))
	gfx.environment = sglue.environment()
	when ODIN_OS == .Darwin { g_render_diagnostics_enabled = rocco_render_diagnostics_open() }
	sg.setup(gfx)

	// The linked sokol archive picks the backend, so check it matches the build.
	backend := sg.query_backend()
	fmt.assertf(backend == EXPECTED_BACKEND, "sokol backend is %v, expected %v", backend, EXPECTED_BACKEND)

	limits := sg.query_limits()
	if field, rule, ok := launch_device_check(g_state.launch, limits.max_image_size_array, limits.max_image_array_layers); !ok {
		system.eprintfln("Launch.%v %v, so the run ends", field, rule)
		system.exit(1)
	}
	when EXPECTED_BACKEND == .GLCORE {
		if !launch_gl_check(limits.gl_max_vertex_uniform_components) {
			system.eprintfln("The GL context holds %v vec4 of vertex uniforms, but %v needs %v, so the run ends", limits.gl_max_vertex_uniform_components / 4, LAUNCH_GL_NEED_SHADER, PACKAGE_SKINNED_VERTEX_UNIFORM_VEC4)
			system.exit(1)
		}
	}

	when ODIN_OS == .Darwin {
		if g_state.capture.on { g_state.capture.label_passes = system.get_env(CAPTURE_LABELS_ENV, context.temp_allocator) == "1" }
	}
	gpu_timing_app_init()

	platform_clipboard_open()
	err := host_open_window(&g_state, {f32(sapp.width()), f32(sapp.height())})
	fmt.assertf(err == nil, "the UI did not allocate: %v", err)
	fmt.assertf(g_state.ui.ctx != nil, "Clay did not initialise")
	app_session_open()
}

// Comes last in the start, because an exit before app_shutdown would leave
// the file behind.
app_session_open :: proc() {
	if g_state.bridge.on {
		bridge_session_open(&g_state, game_folder_from_env(), bridge_port_from_env())
	}
}

frame_cb :: proc "c" () {
	context = g_state.ctx
	capture_start: i64
	if g_state.capture.on { capture_start = capture_tick() }

	bridge_frame_wait(&g_state.bridge)
	// The first Frame draws before any request is read, so a screenshot
	// always has a Frame to read.
	if g_state.frame_count > 0 {
		bridge_poll(&g_state, wait = false)
	}
	// sokol forgets a request from before its loop, such as a Quit from init.
	if g_state.bridge.quit || g_state.quit {
		app_request_quit()
	}
	if g_state.read_gamepads {
		gamepads_poll(&g_state.input.gamepads, &g_state.gamepad_reader)
	}
	frame_duration := sapp.frame_duration()
	when PAGE_GATE {
		draws: bool
		frame_duration, draws = page_gate_take(&g_state.page_gate, &g_state.bridge, bridge_transport_leaving(&g_state.bridge.transport), frame_duration)
		if !draws {
			return
		}
	}
	gpu_timing_app_frame()
	frame_run(
		&g_state,
		{
			frame_duration = frame_duration,
			capture_start = capture_start,
			window = {size = {f32(sapp.width()), f32(sapp.height())}, dpi = sapp.dpi_scale()},
			mouse_locked = sapp.mouse_locked(),
			lock_mouse = app_lock_mouse,
			commit = app_commit,
			first_frame = platform_first_frame,
			request_quit = app_request_quit,
			folder_dialog = {open = platform_folder_dialog_open, take = platform_folder_dialog_take, close = platform_folder_dialog_close},
			put_clipboard = clipboard_put,
		},
	)
	when PAGE_GATE {
		platform_frame_submitted(&g_state.page_gate)
	}
	// Only a browser reads this. It must know before the close whether to ask.
	sapp.html5_ask_leave_site(g_state.seam.curr.holds_close)
}

// On the web, sokol calls this when the run quits and then stops the frame
// loop.
cleanup_cb :: proc "c" () {
	context = g_state.ctx

	app_shutdown()
	when ODIN_OS == .Freestanding {
		platform_run_ended()
	} else when ODIN_OS == .Darwin {
		// sapp.run does not return on macOS.
		restart_run(&g_state.restart)
	}
}

// A Headless run never set up sokol, so it must not shut it down. A bench run
// with no Spans CSV must fail, so a failed write exits with 1 at the end.
app_shutdown :: proc() {
	capture_err := capture_sink_write(&g_state.capture, &g_state)
	capture_failed := g_state.capture.failed != ""
	if capture_err != nil || capture_failed { system.eprintfln("capture failed: %v %v", capture_err, g_state.capture.failed) }
	spans_err := span_sink_write(&g_state.spans)
	if spans_err != nil {
		system.eprintfln("the Spans CSV did not write: %v", spans_err)
	}
	gpu_timing_app_shutdown()
	bridge_close(&g_state.bridge)
	host_destroy(&g_state)
	roc_heap_shutdown()

	if g_state.mode != .Headless {
		if g_state.read_gamepads {
			gamepad_reader_shutdown(&g_state.gamepad_reader)
		}
		sg.shutdown()
		when ODIN_OS == .Darwin { if g_render_diagnostics_enabled { rocco_render_diagnostics_close() } }
	}
	memory_shutdown(&g_state.mem)

	system.printfln("Frame Count: %v", g_state.frame_count)

	when TRACK_ALLOC {
		for _, entry in g_track.allocation_map {
			system.eprintfln("LEAK %v bytes at %v", entry.size, entry.location)
		}
		for bad in g_track.bad_free_array {
			system.eprintfln("BAD Free at %v", bad.location)
		}
		mem.tracking_allocator_destroy(&g_track)
	}
	if spans_err != nil || capture_err != nil || capture_failed {
		system.exit(1)
	}
}

event_cb :: proc "c" (event: ^sapp.Event) {
	context = g_state.ctx

	if g_state.capture.on && event.type == .ICONIFIED { g_state.capture.failed = "window minimized" }
	// sokol calls this inside the browser's own event, and only there does a
	// new AudioContext start without waiting for the next input.
	when AUDIO_DEVICE_LATER {
		#partial switch event.type {
		case .MOUSE_DOWN, .KEY_DOWN, .TOUCHES_BEGAN:
			audio_open_device(&g_state.audio)
		}
	}
	if event.type == .CLIPBOARD_PASTED {
		// With devices off, no step gets the paste, so the clipboard stays unread.
		if !g_state.bridge.on || bridge_devices_on(&g_state.bridge) {
			clipboard_read(&g_state.input)
		}
		return
	}
	if event.type == .QUIT_REQUESTED {
		if host_close(&g_state) { sapp.cancel_quit() }
		return
	}
	input_on_event(&g_state.input, event)
}

// Quit lets the current frame finish.
app_run_command :: proc(command: Command) {
	if command.tag != .Quit {
		return
	}
	g_state.quit = true
	if g_state.mode != .Headless {
		app_request_quit()
	}
}

app_lock_mouse :: proc(locked: bool) {
	sapp.lock_mouse(locked)
}

app_commit :: proc() {
	gpu_timing_app_commit()
	sg.commit()
	renderer_end_frame(&g_state.renderer)
}

// On macOS, a window with an open sheet does not close. quit makes frame_cb ask
// again until the sheet is gone.
app_request_quit :: proc() {
	g_state.quit = true
	if folder_dialog_end(&g_state.seam.dialog) {
		sapp.request_quit()
	}
}
