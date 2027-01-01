package engine

import "core:slice"
import "core:strings"
import "core:time"
import "system"

Game_Calls :: struct {
	launch:     proc(config: Config) -> Launch,
	init:       proc(config: Config) -> Init_Result,
	step:       proc(model: rawptr, input: Input, results: Query_Results, dt: f32) -> Step_Result,
	loaded:     proc(model: rawptr, pack: Roc_Str, manifest: Roc_List(Manifest_Entry)) -> rawptr,
	view:       proc(model: rawptr) -> Scene,
	drop_model: proc(model: rawptr),
}

// Runs Quit. The Seam runs Load, Unload and SavePrefab itself, because they
// change the Packs that the upload pass reads. It also runs Copy, SaveValue,
// RemoveValue, Restart, CheckFolder, ChooseFolder, MakeProject and the
// Commands of a Link, because a later step gets the result of each. A Restart that can start gives the runner a Quit.
Command_Runner :: #type proc(command: Command)

Clipboard_Put :: #type proc(text: string) -> bool

Seam :: struct {
	calls:       Game_Calls,
	run_command: Command_Runner,
	packs:       ^Packs,
	audio:       ^Audio,
	particles:   ^Particles,
	model:       rawptr,
	// prev is the Scene before curr. The host interpolates between them.
	prev:     Scene,
	curr:     Scene,
	has_prev: bool,
	// The nodes of prev and curr with each placed Prefab expanded. The
	// walkers read these; the Bridge reads the game's Scenes. Each lives in
	// the buffers of its slot until its Scene is dropped.
	prev_nodes:     Roc_List(Node),
	curr_nodes:     Roc_List(Node),
	prefabs:        Prefab_Cache,
	expand_buffers: [2]Prefab_Buffers,
	expand_slot:    int,
	// The kinds of typed id with bit 63 that a debug build has logged.
	reserved_logged: Id_Kinds,
	// The next step takes these. They answer curr's queries.
	results: Query_Results,
	search:  Query_Search,
	// The next step takes these, one for each SavePrefab of the last step.
	saves:   Roc_List(Prefab_Save),
	// The next step takes these, one for each Copy of the last step.
	copies:  Roc_List(Copy_Result),
	// The next step takes these, one for each SaveValue and RemoveValue of the
	// last step.
	values:  Roc_List(Value_Entry),
	// The next step takes these, one for each Restart of the last step that
	// cannot start.
	restarts: Roc_List(Restart_Failure),
	// nil in a test of the Seam alone, which then has no Store.
	store:   ^Store,
	restart: ^Restart,
	folders: Folder_Checks,
	dialog:  Folder_Dialog,
	link:    Link,
	// The next step takes these, one for each MakeProject of the last step.
	projects: Roc_List(Project_Entry),
	// The app's own assets folder, which holds its Template.
	assets_dir: string,
	// nil when the run has no clipboard, as during init.
	put_clipboard: Clipboard_Put,
}

// The first Game call. ADR 0007 puts launch before init, so the host holds
// the Launch before init's Commands run. It binds the Game calls that
// seam_init then uses.
seam_launch :: proc(s: ^Seam, calls: Game_Calls, config: Config) -> Launch {
	s.calls = calls
	return s.calls.launch(config)
}

// Owns the one reference to the Model, the last two Scenes and the QueryResults.
// See the call protocol in docs/DESIGN.md section 5: Roc consumes every
// argument it gets.
seam_init :: proc(s: ^Seam, run_command: Command_Runner, config: Config, packs: ^Packs, audio: ^Audio) {
	assert(s.calls.init != nil, "seam_launch binds the Game calls and runs first")
	s.run_command = run_command
	s.packs = packs
	s.audio = audio
	query_search_init(&s.search, context.allocator)
	prefab_cache_init(&s.prefabs, context.allocator)
	for &buffers in s.expand_buffers {
		prefab_buffers_init(&buffers, context.allocator)
	}
	started := s.calls.init(config)
	s.model = started.model
	_, plays := seam_run_commands(s, started.commands)
	s.curr = seam_view(s)
	seam_expand(s)
	seam_sound(s, plays)
	particles_step(s.particles, seam_nodes(s), seam_meshes(s), 0)
}

// The upload pass runs at the top of a Frame, before its steps, so loaded
// never reaches the game before the view of the step that sent the Load.
// With loaded_json, it appends each pack name there, as a JSON string.
// With block, the pass runs until every pending Load is complete, as
// Lockstep and Headless need. Otherwise it stops after the Packs' budget.
// fetching is true when a Load waits for a file on its way from the page,
// which arrives only between Frames.
seam_upload_pass :: proc(s: ^Seam, loaded_json: ^strings.Builder = nil, spans: ^Span_Sink = nil, block := true) -> (fetching: bool) {
	span := span_open()
	finished, stats := pack_upload_pass(s.packs, context.temp_allocator, block, s.packs.uploads.budget)
	span_close(spans, .Upload, span)
	span_upload_peak(spans, stats.peak_bytes)
	span_load_jobs(spans, stats.job_time)
	for load in finished {
		seam_loaded(s, load)
		if loaded_json != nil {
			if strings.builder_len(loaded_json^) > 0 {
				strings.write_byte(loaded_json, ',')
			}
			json_write_string(loaded_json, load.pack)
		}
	}
	return stats.fetching
}

// The Spans split the work finer than step_time and view_time, which the
// alloc report keeps. With commands_json, it appends the step's Commands
// there, because the host frees them after it runs them. With hide_private,
// private text there gives its size only. command_starts gets where each
// Command starts in commands_json. quit is true when the game returned
// Quit, or a Restart that can start.
seam_step :: proc(s: ^Seam, step_input: Step_Input, dt: f32, spans: ^Span_Sink = nil, commands_json: ^strings.Builder = nil, hide_private := false, command_starts: ^[dynamic]int = nil) -> (step_time, view_time: time.Duration, quit: bool) {
	start := time.tick_now()
	span := span_open()

	input := Input {
		saves    = s.saves,
		copies   = s.copies,
		values   = s.values,
		restarts = s.restarts,
		folders  = seam_folder_entries(folder_checks_take(&s.folders)),
		projects = s.projects,
		choices  = seam_choices(folder_dialog_take(&s.dialog)),
		text     = roc_str_from_slice(step_input.text),
		pastes   = seam_pastes(step_input.pastes),
		held     = roc_list_from_slice(step_input.held),
		pressed  = roc_list_from_slice(step_input.pressed),
		mouse    = {dx = step_input.mouse.x, dy = step_input.mouse.y},
		gamepads = seam_gamepads(step_input.gamepads),
		window   = {width = step_input.window.x, height = step_input.window.y},
		close_asked = step_input.close_asked,
		links    = seam_links(step_input.links),
		pointer  = {
			x = step_input.pointer.pos.x,
			y = step_input.pointer.pos.y,
			inside = step_input.pointer.inside,
			held = roc_list_from_slice(step_input.pointer.held),
			pressed = roc_list_from_slice(step_input.pointer.pressed),
			released = roc_list_from_slice(step_input.pointer.released),
			wheel = {dx = step_input.pointer.wheel.x, dy = step_input.pointer.wheel.y},
		},
	}
	span = span_close(spans, .Input, span)
	// step frees the old box and consumes the results. Never touch either again.
	result := s.calls.step(s.model, input, s.results, dt)
	s.model = result.model
	s.results = {}
	s.saves = {}
	s.copies = {}
	s.values = {}
	s.restarts = {}
	s.projects = {}
	span = span_close(spans, .Step, span)
	stepped := time.tick_now()
	if commands_json != nil {
		json_write_commands(commands_json, result.commands, hide_private, command_starts)
	}
	plays: []Play_Command
	quit, plays = seam_run_commands(s, result.commands)
	span = span_close(spans, .Commands, span)
	if s.has_prev {
		roc_decref(s.prev)
	}
	s.prev = s.curr
	s.prev_nodes = s.curr_nodes
	s.has_prev = true
	s.curr = seam_view(s)
	// The View Span leaves out the expansion, which has its own.
	expand_span := span_open()
	seam_expand(s)
	span_close(spans, .Prefab_Expand, expand_span)
	span = span_skip(span, expand_span)
	seam_sound(s, plays)
	particles_step(s.particles, seam_nodes(s), seam_meshes(s), dt)
	span = span_close(spans, .View, span)
	viewed := time.tick_now()
	answers := seam_query_search(s)
	span = span_close(spans, .Queries, span)
	s.results = {
		contacts  = roc_list_from_slice(answers.contacts),
		rays      = roc_list_from_slice(answers.rays),
		overlaps  = roc_list_from_slice(answers.overlaps),
		draw_rays = roc_list_from_slice(answers.draw_rays),
	}
	span_close(spans, .Query_Results, span)

	return time.tick_diff(start, stepped), time.tick_diff(stepped, viewed), quit
}

// With no pad the list is empty, and it allocates nothing.
@(private = "file")
seam_gamepads :: proc(step_pads: []Step_Gamepad) -> Roc_List(Gamepad) {
	pads: [GAMEPAD_SLOTS]Gamepad
	for pad, i in step_pads {
		pads[i] = {
			slot          = pad.slot,
			held          = roc_list_from_slice(pad.held),
			pressed       = roc_list_from_slice(pad.pressed),
			left_stick    = {x = pad.axes.left_stick.x, y = pad.axes.left_stick.y},
			right_stick   = {x = pad.axes.right_stick.x, y = pad.axes.right_stick.y},
			left_trigger  = pad.axes.left_trigger,
			right_trigger = pad.axes.right_trigger,
		}
	}
	return roc_list_from_slice(pads[:len(step_pads)])
}

@(private = "file")
seam_pastes :: proc(pastes: []Paste) -> Roc_List(Paste_Entry) {
	entries := make([]Paste_Entry, len(pastes), context.temp_allocator)
	for paste, i in pastes {
		switch p in paste {
		case string:
			entries[i] = {tag = .Pasted, payload = {pasted = roc_str_from_slice(p)}}
		case Paste_Too_Large:
			entries[i] = {tag = .TooLarge}
		}
	}
	return roc_list_from_slice(entries)
}

// Before the first step there is one Scene, and it pairs with itself. Each
// holds its expanded nodes.
seam_scenes :: proc(s: ^Seam) -> (prev, curr: Scene) {
	curr = s.curr
	curr.nodes = s.curr_nodes
	if !s.has_prev {
		return curr, curr
	}
	prev = s.prev
	prev.nodes = s.prev_nodes
	return prev, curr
}

// The expanded nodes of curr.
seam_nodes :: proc(s: ^Seam) -> []Node {
	return s.curr_nodes.elements[:s.curr_nodes.length]
}

// The next step takes ports with the other QueryResults.
seam_set_ui :: proc(s: ^Seam, ui: Ui_Results) {
	if s.results.ui.over.length > 0 {
		roc_list_decref(s.results.ui.over)
	}
	if s.results.ui.scroll.length > 0 {
		roc_list_decref(s.results.ui.scroll)
	}
	if s.results.ui.drawn.length > 0 {
		roc_list_decref(s.results.ui.drawn)
	}
	s.results.ui = ui
}

seam_set_ports :: proc(s: ^Seam, ports: Roc_List(Port_Message), port_bytes: Roc_List(Port_Bytes) = {}) {
	if s.results.ports.length > 0 {
		roc_list_decref(s.results.ports)
	}
	if s.results.port_bytes.length > 0 {
		roc_list_decref(s.results.port_bytes)
	}
	s.results.ports, s.results.port_bytes = ports, port_bytes
}

// The answers and the world-space Colliders live in the Frame allocator
// until the copy into Roc.
@(private = "file")
seam_query_search :: proc(s: ^Seam) -> Query_Answers {
	queries := s.curr.queries.elements[:s.curr.queries.length]
	if len(queries) == 0 {
		return {}
	}
	colliders := scene_colliders(seam_nodes(s), seam_meshes(s), context.temp_allocator)
	answers := queries_answer(&s.search, colliders, queries, context.temp_allocator)
	answers.draw_rays = draw_rays_find(&s.search, s.packs, seam_nodes(s), s.curr.camera, queries)
	return answers
}

// The host owns the commands list and frees it after running it, so every
// string a command holds is only borrowed until then. The Plays come back in
// the Frame allocator, because they start after view.
@(private = "file")
seam_run_commands :: proc(s: ^Seam, commands: Roc_List(Command)) -> (quit: bool, plays: []Play_Command) {
	pending := make([dynamic]Play_Command, context.temp_allocator)
	saves := make([dynamic]Prefab_Save, context.temp_allocator)
	copies := make([dynamic]Copy_Result, context.temp_allocator)
	values := make([dynamic]Value_Entry, context.temp_allocator)
	restarts := make([dynamic]Restart_Failure, context.temp_allocator)
	projects := make([dynamic]Project_Entry, context.temp_allocator)
	for &command in commands.elements[:commands.length] {
		switch command.tag {
		case .Load:
			seam_request(s, &command.payload.load)
		case .Unload:
			pack_unload(s.packs, roc_str_string(&command.payload.unload))
		case .SavePrefab:
			append(&saves, seam_save_prefab(s, &command.payload.save_prefab))
		case .Copy:
			append(&copies, seam_copy(s, roc_str_string(&command.payload.copy)))
		case .SaveValue:
			save := &command.payload.save_value
			key := roc_str_string(&save.key)
			problem, why := store_save(s.store, key, roc_str_string(&save.value))
			append(&values, seam_value_entry(key, .Saved, problem, why))
		case .RemoveValue:
			key := roc_str_string(&command.payload.remove_value)
			problem, why := store_remove(s.store, key)
			append(&values, seam_value_entry(key, .Removed, problem, why))
		case .Restart:
			if failure, failed := seam_restart(s, command.payload.restart); failed {
				append(&restarts, failure)
			} else {
				quit = true
				s.run_command({tag = .Quit})
			}
		case .CheckFolder:
			folder_checks_send(&s.folders, roc_str_string(&command.payload.check_folder))
		case .ChooseFolder:
			choose := &command.payload.choose_folder
			folder_dialog_send(&s.dialog, roc_str_string(&choose.title), roc_str_string(&choose.start))
		case .MakeProject:
			append(&projects, seam_make_project(s, &command.payload.make_project))
		case .Quit:
			quit = true
			if s.restart != nil { restart_drop(s.restart) }
			s.run_command(command)
		case .Play:
			append(&pending, command.payload.play)
		case .Burst:
			particles_burst(s.particles, command.payload.burst)
		case .Tell:
			// A Driver reads each Tell and Log from the step reply.
			link_tell(&s.link, roc_str_string(&command.payload.tell.port), roc_str_string(&command.payload.tell.msg))
		case .TellBytes:
			tell := &command.payload.tell_bytes
			link_tell_bytes(&s.link, roc_str_string(&tell.port), tell.bytes.elements[:tell.bytes.length])
		case .OpenLink:
			link_ask(&s.link, roc_str_string(&command.payload.open_link))
		case .Log:
		}
	}
	for line in game_log_lines(commands.elements[:commands.length]) {
		system.eprintln(line)
	}
	roc_list_decref(commands)
	s.saves = roc_list_from_slice(saves[:])
	s.copies = roc_list_from_slice(copies[:])
	s.values = roc_list_from_slice(values[:])
	s.restarts = roc_list_from_slice(restarts[:])
	s.projects = roc_list_from_slice(projects[:])
	return quit, pending[:]
}

// The system's strings end at a zero byte, so text that holds one would be cut.
@(private = "file")
seam_copy :: proc(s: ^Seam, text: string) -> Copy_Result {
	if len(text) > CLIPBOARD_LIMIT {
		return .TooLarge
	}
	if s.put_clipboard == nil || strings.contains_rune(text, 0) || !s.put_clipboard(text) {
		return .Refused
	}
	return .Copied
}

@(private = "file")
seam_value_entry :: proc(key: string, done: Value_Result_Tag, problem: Store_Problem, why: string) -> Value_Entry {
	entry := Value_Entry{key = roc_str_from_slice(key), result = {tag = .Failed}}
	failed := &entry.result.payload.failed
	switch problem {
	case .None:
		entry.result.tag = done
	case .Bad_Key:
		failed.tag = .BadKey
	case .No_Store:
		failed.tag = .NoStore
	case .Too_Large:
		failed.tag = .TooLarge
	case .Write_Failed:
		failed^ = {tag = .WriteFailed, payload = {write_failed = roc_str_from_slice(why)}}
	}
	return entry
}

@(private = "file")
seam_folder_entries :: proc(answers: []Folder_Answer) -> Roc_List(Folder_Entry) {
	entries := make([]Folder_Entry, len(answers), context.temp_allocator)
	for answer, i in answers {
		entry := &entries[i]
		entry.path = roc_str_from_slice(answer.path)
		entry.result.tag = .Failed
		failed := &entry.result.payload.failed
		switch answer.problem {
		case .None:
			if answer.look.holds == .Missing {
				entry.result.tag = .Missing
				continue
			}
			entry.result = {tag = .Found, payload = {found = {real = roc_str_from_slice(answer.look.real)}}}
			found := &entry.result.payload.found
			#partial switch answer.look.holds {
			case .Nothing:
				found.holds = .Nothing
			case .Assets:
				found.holds = .Assets
			case .Files:
				found.holds = .Files
			}
		case .Bad_Path:
			failed.tag = .BadPath
		case .Not_Supported:
			failed.tag = .NotSupported
		case .Unreadable:
			failed^ = {tag = .Unreadable, payload = {unreadable = roc_str_from_slice(answer.why)}}
		}
	}
	return roc_list_from_slice(entries)
}

@(private = "file")
seam_choices :: proc(choices: []Folder_Choice) -> Roc_List(Choice_Entry) {
	entries := make([]Choice_Entry, len(choices), context.temp_allocator)
	for choice, i in choices {
		entry := &entries[i]
		entry.tag = .Failed
		failed := &entry.payload.failed
		switch choice.kind {
		case .Chosen:
			entry^ = {tag = .Chosen, payload = {chosen = roc_str_from_slice(choice.text)}}
		case .Cancelled:
			entry.tag = .Cancelled
		case .Already_Open:
			failed.tag = .AlreadyOpen
		case .Bad_Start:
			failed.tag = .BadStart
		case .Bad_Title:
			failed.tag = .BadTitle
		case .Not_Available:
			failed^ = {tag = .NotAvailable, payload = {not_available = roc_str_from_slice(choice.text)}}
		case .Not_Utf8:
			failed.tag = .NotUtf8
		}
	}
	return roc_list_from_slice(entries)
}

@(private = "file")
seam_links :: proc(events: []Link_Event) -> Roc_List(Link_Entry) {
	entries := make([]Link_Entry, len(events), context.temp_allocator)
	for event, i in events {
		entries[i] = seam_link_entry(event)
	}
	return roc_list_from_slice(entries)
}

seam_link_entry :: proc(event: Link_Event) -> (entry: Link_Entry) {
	entry.tag = .Failed
	failed := &entry.payload.failed
	switch event.kind {
	case .Opened:
		entry.tag = .Opened
	case .Closed:
		entry.tag = .Closed
	case .Lost:
		entry = {tag = .Lost, payload = {lost = {sent = event.sent, received = event.received}}}
	case .Already_Open:
		failed.tag = .AlreadyOpen
	case .No_Runner:
		failed.tag = .NoRunner
	case .Not_Supported:
		failed.tag = .NotSupported
	case .Not_Reached:
		failed^ = {tag = .NotReached, payload = {not_reached = roc_str_from_slice(event.why)}}
	case .Refused:
		failed^ = {tag = .Refused, payload = {refused = roc_str_from_slice(event.why)}}
	}
	return
}

@(private = "file")
seam_make_project :: proc(s: ^Seam, make_project: ^Make_Project_Command) -> Project_Entry {
	order := Project_Order {
		folder = roc_str_string(&make_project.folder),
		name   = roc_str_string(&make_project.name),
	}
	if make_project.engine.tag == .Local {
		order.engine = roc_str_string(&make_project.engine.payload.local)
	}
	entry := Project_Entry{folder = roc_str_from_slice(order.folder), result = {tag = .Failed}}
	failed := &entry.result.payload.failed
	answer := project_make(s.assets_dir, order)
	switch answer.problem {
	case .None:
		entry.result.tag = .Made
	case .Bad_Folder:
		failed.tag = .BadFolder
	case .Bad_Name:
		failed.tag = .BadName
	case .No_Engine:
		failed.tag = .NoEngine
	case .No_Parent:
		failed.tag = .NoParent
	case .No_Path:
		failed.tag = .NoPath
	case .No_Template:
		failed.tag = .NoTemplate
	case .Not_Empty:
		failed.tag = .NotEmpty
	case .Not_Supported:
		failed.tag = .NotSupported
	case .Write_Failed:
		failed^ = {tag = .WriteFailed, payload = {write_failed = {why = roc_str_from_slice(answer.why), left = {tag = .Nothing}}}}
		if answer.left != "" {
			failed.payload.write_failed.left = {tag = .Part, payload = {part = roc_str_from_slice(answer.left)}}
		}
	}
	return entry
}

@(private = "file")
seam_restart :: proc(s: ^Seam, words: Roc_List(Roc_Str)) -> (failure: Restart_Failure, failed: bool) {
	args := make([]string, words.length, context.temp_allocator)
	for &word, i in words.elements[:words.length] {
		args[i] = roc_str_string(&word)
	}
	if s.restart == nil {
		return {tag = .NotSupported}, true
	}
	problem, why := restart_request(s.restart, args)
	switch problem {
	case .None:
		return {}, false
	case .Bad_Args:
		return {tag = .BadArgs}, true
	case .Not_Supported:
		return {tag = .NotSupported}, true
	case .Start_Failed:
		return {tag = .StartFailed, payload = {start_failed = roc_str_from_slice(why)}}, true
	}
	return {}, false
}

// A device mixes a voice as soon as it starts, so the Listener moves to the
// new Camera before the Plays start.
@(private = "file")
seam_sound :: proc(s: ^Seam, plays: []Play_Command) {
	audio_listen(s.audio, s.curr.camera)
	for play in plays {
		audio_play(s.audio, play)
	}
	audio_speakers(s.audio, seam_nodes(s), seam_meshes(s))
}

@(private = "file")
seam_request :: proc(s: ^Seam, load: ^Load_Command) {
	assets := make([]string, load.assets.length, context.temp_allocator)
	for &name, i in load.assets.elements[:load.assets.length] {
		assets[i] = roc_str_string(&name)
	}
	pack_request(s.packs, roc_str_string(&load.pack), assets)
}

// loaded consumes the box, the pack name and the manifest, as step does.
@(private = "file")
seam_loaded :: proc(s: ^Seam, load: Finished_Load) {
	pack, lines := load.pack, load.lines
	entries := make([]Manifest_Entry, len(lines), context.temp_allocator)
	for line, i in lines {
		w, h := pack_line_size(s.packs, line)
		box := pack_line_bounds(s.packs, line)
		entries[i] = {scatters = seam_chunk_scatters(s.packs, line), name = roc_str_from_slice(line.name), id = line.id, duration = pack_line_duration(s.packs, line), size = {w = w, h = h}, bounds = {min = seam_vec3(box.min), max = seam_vec3(box.max)}, content = {tag = .Plain}}
		if prefab, is_prefab := pack_line_prefab(s.packs, line); is_prefab {
			entries[i].content = {tag = .Prefab, payload = {prefab = seam_prefab_nodes(prefab)}}
			if world, is_world := pack_line_world(s.packs, line); is_world {
				entries[i].content = {tag = .World, payload = {world = {nodes = entries[i].content.payload.prefab, grid = seam_world_grid(world)}}}
			}
		}
		if field, is_field := pack_line_heightfield(s.packs, line); is_field {
			entries[i].content = {tag = .Heightfield, payload = {heightfield = seam_heightfield_grid(field)}}
		}
		if tile, is_tile := world_line_tile(s.packs, line); is_tile {
			entries[i].content = {tag = .Heightfield, payload = {heightfield = seam_heightfield_grid(&tile)}}
		}
		mesh := pack_line_mesh(s.packs, line) or_continue
		clips := make([]Manifest_Clip, len(mesh.skin.clips), context.temp_allocator)
		for clip, c in mesh.skin.clips {
			clips[c] = {name = roc_str_from_slice(clip.name), id = mesh.first_clip + u32(c), duration = clip.duration}
		}
		entries[i].clips = roc_list_from_slice(clips)
	}
	s.model = s.calls.loaded(s.model, roc_str_from_slice(pack), roc_list_from_slice(entries))
}

// The Path of each node is its parent's Path and its own id. The parent
// comes first in pre-order, so its Path is ready.
@(private = "file")
seam_prefab_nodes :: proc(asset: ^Prefab_Asset) -> Roc_List(Prefab_Node_Entry) {
	paths := make([][]u64, len(asset.nodes), context.temp_allocator)
	entries := make([]Prefab_Node_Entry, len(asset.nodes), context.temp_allocator)
	for node, i in asset.nodes {
		parent_path := paths[node.parent] if node.parent >= 0 else nil
		paths[i] = slice.concatenate([][]u64{parent_path, {node.id}}, context.temp_allocator)
		tags := make([]Roc_Str, len(node.tags), context.temp_allocator)
		for tag, t in node.tags {
			tags[t] = roc_str_from_slice(tag)
		}
		properties := make([]Prefab_Property_Entry, len(node.properties), context.temp_allocator)
		for property, p in node.properties {
			properties[p] = {name = roc_str_from_slice(property.name), value = seam_prefab_property(property.value)}
		}
		entries[i] = {
			path       = roc_list_from_slice(paths[i]),
			name       = roc_str_from_slice(node.name),
			tags       = roc_list_from_slice(tags),
			properties = roc_list_from_slice(properties),
			pos        = seam_vec3(node.pos),
			rot        = {x = node.rot[0], y = node.rot[1], z = node.rot[2], w = node.rot[3]},
			scale      = seam_vec3(node.scale),
			kind       = seam_prefab_kind(node.kind),
		}
	}
	return roc_list_from_slice(entries)
}

// Only the squares with content, by row and then column. A square whose
// Chunk gives a Heightfield tile is marked Tile.
@(private = "file")
seam_world_grid :: proc(world: ^World) -> Roc_Loaded_Arg2_Content_World_Grid {
	squares := make([]World_Grid_Square, len(world.squares), context.temp_allocator)
	for square, i in world.squares {
		squares[i] = {column = square.column, row = square.row, tile = .Tile if square.tile else .NoTile}
	}
	return {size = world.size, squares = roc_list_from_slice(squares)}
}

// Each loaded gets its own copy of the values, because Roc owns the list.
@(private = "file")
seam_heightfield_grid :: proc(field: ^Heightfield) -> Heightfield_Grid {
	return {
		columns = u64(field.columns),
		rows    = u64(field.rows),
		cell    = field.cell,
		scale   = field.scale,
		origin  = seam_vec3(field.origin),
		values  = roc_list_from_slice(field.values),
	}
}

@(private = "file")
seam_prefab_property :: proc(value: Prefab_Property_Value) -> (out: Prefab_Property_Entry_Value) {
	switch v in value {
	case bool:
		out = {tag = .Bool, payload = {bool = v}}
	case i64:
		out = {tag = .I64, payload = {i64 = v}}
	case f32:
		out = {tag = .F32, payload = {f32 = v}}
	case string:
		out = {tag = .Str, payload = {str = roc_str_from_slice(v)}}
	case [3]f32:
		out = {tag = .Vec3, payload = {vec3 = seam_vec3(v)}}
	case [4]f32:
		out = {tag = .Rgba, payload = {rgba = {r = v[0], g = v[1], b = v[2], a = v[3]}}}
	case Prefab_Asset_Name:
		out = {tag = .Asset, payload = {asset = roc_str_from_slice(string(v))}}
	}
	return
}

// A Point Light sits at its node, so its pos is 0 in the node's space.
@(private = "file")
seam_prefab_kind :: proc(kind: Prefab_File_Kind) -> (out: Prefab_Kind) {
	switch k in kind {
 case Prefab_File_Scatter: out={tag=.Scatter,payload={scatter={scatter=roc_str_from_slice(k.scatter),tint=seam_rgb(k.tint),glow=seam_rgb(k.glow),casts_shadow=k.casts_shadow}}}
	case Prefab_File_Group:
		out.tag = .Group
	case Prefab_File_Marker:
		out.tag = .Marker
	case Prefab_File_Draw:
		out = {tag = .Draw, payload = {draw = {mesh = roc_str_from_slice(k.mesh), tint = seam_rgb(k.tint), glow = seam_rgb(k.glow), casts_shadow = k.casts_shadow}}}
	case Prefab_File_Light:
		out.tag = .Light
		switch l in k {
		case Prefab_File_Ambient:
			out.payload.light = {tag = .Ambient, payload = {ambient = seam_rgb(l.color)}}
		case Prefab_File_Directional:
			out.payload.light = {tag = .Directional, payload = {directional = {dir = seam_vec3(l.dir), color = seam_rgb(l.color), shadow = l.shadow}}}
		case Prefab_File_Point:
			out.payload.light = {tag = .Point, payload = {point = {color = seam_rgb(l.color), range = l.range}}}
		}
	case Prefab_File_Collider:
		out.tag = .Collider
		switch c in k {
		case Prefab_File_Box:
			out.payload.collider = {tag = .Box, payload = {box = seam_vec3(c.half)}}
		case Prefab_File_Sphere:
			out.payload.collider = {tag = .Sphere, payload = {sphere = c.radius}}
		case Prefab_File_Capsule:
			out.payload.collider = {tag = .Capsule, payload = {capsule = {radius = c.radius, half_height = c.half_height}}}
		}
	case Prefab_File_Speaker:
		repeat: Prefab_Speaker_Repeat = .Loop if k.repeat == .Loop else .Once
		out = {tag = .Speaker, payload = {speaker = {sound = roc_str_from_slice(k.sound), gain = k.gain, pitch = k.pitch, range = k.range, repeat = repeat}}}
	case Prefab_File_Instance:
		out = {tag = .Prefab, payload = {prefab = roc_str_from_slice(k.prefab)}}
	}
	return
}

@(private = "file")
seam_vec3 :: proc(v: [3]f32) -> Vec3 {
	return {x = v[0], y = v[1], z = v[2]}
}

@(private = "file")
seam_rgb :: proc(v: [3]f32) -> Rgb {
	return {r = v[0], g = v[1], b = v[2]}
}

// The slot that held the dropped Scene's expansion takes curr's, so prev's
// stays valid.
@(private = "file")
seam_expand :: proc(s: ^Seam) {
	s.expand_slot = 1 - s.expand_slot
	s.curr_nodes = prefab_expand(s.curr.nodes, s.packs, &s.prefabs, &s.expand_buffers[s.expand_slot])
}

// view consumes one reference, so give it one and keep ours.
@(private = "file")
seam_view :: proc(s: ^Seam) -> Scene {
	roc_incref_box(s.model)
	scene := s.calls.view(s.model)
	when ODIN_DEBUG {
		reserved_ids_check(&s.reserved_logged, scene.nodes.elements[:scene.nodes.length], scene.ui.elements[:scene.ui.length])
	}
	return scene
}

seam_shutdown :: proc(s: ^Seam) {
	if s.has_prev {
		roc_decref(s.prev)
	}
	roc_decref(s.curr)
	roc_decref(s.results)
	roc_list_decref(s.saves)
	roc_list_decref(s.copies)
	roc_list_decref(s.values)
	roc_list_decref(s.restarts)
	roc_list_decref(s.projects)
	folder_checks_close(&s.folders)
	folder_dialog_destroy(&s.dialog)
	link_destroy(&s.link)
	s.calls.drop_model(s.model)
	query_search_destroy(&s.search)
	prefab_cache_destroy(&s.prefabs)
	for &buffers in s.expand_buffers {
		prefab_buffers_destroy(&buffers)
	}
}

// A Seam in a test may have no Packs.
@(private = "file")
seam_meshes :: proc(s: ^Seam) -> ^Mesh_Table {
	return s.packs.meshes if s.packs != nil else nil
}
