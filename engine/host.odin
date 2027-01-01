package engine

import "core:mem"
import "core:strings"

// What a run reads from its environment before the build.
Host_Options :: struct {
	mode:              Run_Mode,
	exit_after_frames: int, // 0 runs forever
	assets_dir:        string,
	seed:              u64,
	args:              []string,
	store:             Store_Place,
	imports:           Import_Place,
	started:           Start_Time,
	folder:            string,
	spans_csv:         string,
	capture_csv:       string,
	debug_camera:      bool,
	alloc_report:      bool,
	read_gamepads:     bool,
	audio_device:      bool,
	// The Load workers start here, not from the Launch (ADR 0053).
	load_workers:      int,
	runner:            Runner_Place,
}

// Runs before the window opens, so init's Loads wait in the tables for the
// upload. The caller sets up s.mem, the Roc heap and the context first. A bad
// Launch leaves nothing to destroy.
host_build :: proc(s: ^State, options: Host_Options, calls: Game_Calls, run_command: Command_Runner) -> (field, rule: string, ok: bool) {
	s.mode = options.mode
	s.exit_after_frames = options.exit_after_frames
	s.use_debug_camera = options.debug_camera
	s.alloc_report = options.alloc_report
	s.read_gamepads = options.read_gamepads
	when ODIN_OS == .Freestanding {
		fetcher := web_fetcher(&s.packs)
	}
	packs_init(&s.packs, options.assets_dir, context.allocator)
	load_pool_start(&s.packs.uploads.pool, options.load_workers, context.allocator)
	import_cache_init(&s.packs.uploads.imports, options.imports, context.allocator)
	when ODIN_OS == .Freestanding {
		s.packs.uploads.fetcher = fetcher
	}
	s.launch = seam_launch(&s.seam, calls, host_config(s, options, nil))
	field, rule, ok = launch_check(s.launch)
	if !ok {
		roc_decref(s.launch)
		packs_destroy(&s.packs)
		return
	}
	if assets := roc_str_string(&s.launch.assets); assets != "" {
		packs_add_folder(&s.packs, assets)
	}
	s.store = store_open(options.store, roc_str_string(&s.launch.store), context.allocator)
	s.seam.store, s.seam.restart = &s.store, &s.restart
	when EXPECTED_BACKEND == .WGPU {
		s.launch.window.samples = msaa_webgpu(s.launch.window.samples)
	}

	perm := s.mem.perm_allocator
	// The options live in the temp allocator.
	s.seam.assets_dir = strings.clone(options.assets_dir, perm)
	capacity := s.launch.capacity
	span_sink_init(&s.spans, options.spans_csv, options.exit_after_frames, context.allocator)
	capture_sink_init(&s.capture, options.capture_csv, options.exit_after_frames, context.allocator)
	if s.capture.on { s.capture.seed = options.seed }
	audio_init(&s.audio, device = options.audio_device)
	camera_init(&s.debug_camera)
	asset_tables_init(&s.packs, &s.renderer.meshes, &s.renderer.skies, &s.renderer.images, &s.audio, capacity, perm, context.allocator)
	frame_render_init(&s.frame_render, int(capacity.draws), int(capacity.groups), s.launch.shadow_map, int(s.launch.shadow_cascades), perm)
	particles_init(&s.particles, perm)
	s.seam.particles = &s.particles
	s.frame_render.particles = &s.particles
	s.renderer.shaders = &s.packs.shaders
 s.renderer.packs=&s.packs
	s.frame_render.packs = &s.packs
	small_scenes_init(&s.small_scenes, context.allocator)
	s.frame_render.small_scenes = &s.small_scenes
	clock_init(&s.clock, s.launch.step_hz)
	link_init(&s.seam.link, options.runner, context.allocator)
	saved := store_read(&s.store, context.allocator)
	defer store_values_destroy(saved, context.allocator)
	seam_init(&s.seam, run_command, host_config(s, options, saved), &s.packs, &s.audio)
	return
}

// Runs once sokol has set up gfx. renderer_init uploads what init loaded.
host_open_window :: proc(s: ^State, size: [2]f32) -> mem.Allocator_Error {
	renderer_init(&s.renderer, s.launch)
	perm := s.mem.perm_allocator
	ui_quads := int(s.launch.capacity.ui_quads)
	ui_init(&s.ui, size, ui_quads, perm) or_return
	ui_gpu_init(&s.renderer.ui, ui_quads, msaa_sample_count(s.launch.window.samples), perm) or_return
	s.frame_render.submits = renderer_submits(&s.renderer)
	if s.read_gamepads {
		gamepad_reader_init(&s.gamepad_reader)
	}
	return nil
}

// With no window, the UI takes the size of the Launch window.
host_open_headless :: proc(s: ^State, submits: Frame_Render_Submits) -> mem.Allocator_Error {
	s.window = headless_window(s.launch)
	s.frame_render.submits = submits
	return ui_init(&s.ui, s.window.size, int(s.launch.capacity.ui_quads), s.mem.perm_allocator)
}

// The Seam drops the Model and its Scenes before the tables that their ids name.
host_destroy :: proc(s: ^State) {
 shader_table_destroy(&s.renderer.impostor_defaults)
	seam_shutdown(&s.seam)
	roc_decref(s.launch)
	packs_destroy(&s.packs)
	asset_tables_destroy(&s.renderer.meshes, &s.renderer.skies, &s.renderer.images)
	audio_shutdown(&s.audio)
	particles_destroy(&s.particles)
	frame_render_destroy(&s.frame_render)
	small_scenes_destroy(&s.small_scenes)
	ui_destroy(&s.ui)
	input_destroy(&s.input)
	span_sink_destroy(&s.spans)
	capture_sink_destroy(&s.capture)
	store_close(&s.store)
}

// The audio tables need the sample rate, so audio_init runs first.
asset_tables_init :: proc(packs: ^Packs, meshes: ^Mesh_Table, skies: ^Sky_Table, images: ^Image_Table, audio: ^Audio, capacity: Capacity, perm, allocator: mem.Allocator) {
	mesh_table_init(meshes, int(capacity.meshes), perm, allocator)
	sky_table_init(skies, int(capacity.skies), perm, allocator)
	image_table_init(images, int(capacity.images), perm, allocator)
	skies.textures, images.textures = &meshes.texture_cache, &meshes.texture_cache
	audio_tables_init(audio, int(capacity.sounds), int(capacity.voices), perm, allocator)
	packs_attach(packs, meshes, skies, images, audio, perm)
}

// The skies and Images release their texture copies before the mesh table
// destroys the texture cache. audio_shutdown frees the Sounds.
asset_tables_destroy :: proc(meshes: ^Mesh_Table, skies: ^Sky_Table, images: ^Image_Table) {
	texture_cache_report(&meshes.texture_cache)
	sky_table_destroy(skies)
	image_table_destroy(images)
	mesh_table_destroy(meshes)
}

// Each call consumes its own Config. Only init has saved values, because launch
// names the Store.
@(private = "file")
host_config :: proc(s: ^State, options: Host_Options, saved: []Saved_Value) -> Config {
	return config_make(options.seed, s.packs.on_disk, options.args, person_system(), saved, options.started, options.folder)
}
