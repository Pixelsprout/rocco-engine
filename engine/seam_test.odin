#+test
package engine

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

FAKE_KEYS_MAX :: 8
FAKE_CONTACTS_MAX :: 4
FAKE_RAYS_MAX :: 4
FAKE_OVERLAPS_MAX :: 4
FAKE_COMMANDS_MAX :: 4
FAKE_PORTS_MAX :: 8
FAKE_OVER_MAX :: 8
FAKE_SCROLL_MAX :: 4
FAKE_STEPS_MAX :: 8
NO_ASSETS_DIR :: "no/such/rocco/dir"

FAKE_GAME :: Game_Calls {
	launch     = fake_launch,
	init       = fake_init,
	step       = fake_step,
	loaded     = fake_loaded,
	view       = fake_view,
	drop_model = fake_drop_model,
}

// One pad of the last step's Input.
Fake_Pointer :: struct {
	pos:          [2]f32,
	inside:       bool,
	held:         [3]u8,
	pressed:      [3]u8,
	released:     [3]u8,
	held_len:     int,
	pressed_len:  int,
	released_len: int,
	wheel:        [2]f32,
}

Fake_Gamepad :: struct {
	slot:        u8,
	held:        [len(Gamepad_Button)]u8,
	held_len:    int,
	pressed:     [len(Gamepad_Button)]u8,
	pressed_len: int,
	axes:        Gamepad_Axes,
}

// One row of the last step's QueryResults.ports, copied out of Roc.
Fake_Port :: struct {
	port: string,
	msg:  string,
}

// When the fake runner ran a command, counted in steps and views.
Fake_Command_Run :: struct {
	steps: int,
	views: int,
}

// One Clip of a Manifest entry, with the name of its mesh.
Fake_Clip :: struct {
	mesh:     string,
	name:     string,
	id:       u32,
	duration: f32,
}

// One node of a Prefab entry, copied out of Roc. kind_value and each value
// keep their Roc_Str fields cleared, because the strings die with the
// Manifest; asset and each text hold copies of them.
Fake_Prefab_Node :: struct {
	path:       []u64,
	name:       string,
	tags:       []string,
	properties: []string,
	values:     []Fake_Prefab_Value,
	kind:       Prefab_Kind_Tag,
	kind_value: Prefab_Kind,
	asset:      string,
	pos:        Vec3,
	rot:        Quat,
	scale:      Vec3,
}

Fake_Prefab_Value :: struct {
	value: Roc_Loaded_Arg2_Content_Prefab_Properties_Value,
	text:  string,
}

// A Heightfield entry's grid, with the values copied out of Roc.
Fake_Heightfield :: struct {
	columns: u64,
	rows:    u64,
	cell:    f32,
	scale:   f32,
	origin:  Vec3,
	values:  []u16,
}

// A World entry's nodes and grid, copied out of Roc.
Fake_World :: struct {
	nodes:   []Fake_Prefab_Node,
	size:    f32,
	squares: []World_Grid_Square,
}

Fake_Game :: struct {
	launches:         int,
	// inits when launch ran, so 0 means launch came first.
	launch_inits:     int,
	launch_seed:      u64,
	launch_assets:    []string,
	launch_args:      []string,
	launch_saved:     []Saved_Value,
	launch_out:       Launch,
	// The host owns it after launch returns it.
	launch_in:        Maybe(Launch),
	inits:            int,
	seed:             u64,
	assets:           []string,
	args:             []string,
	saved:            []Saved_Value,
	init_box:         rawptr,
	init_commands:    []Command,
	steps:            int,
	step_in:          rawptr,
	step_in_rc:       int,
	step_out:         rawptr,
	step_dt:          f32,
	held:             [FAKE_KEYS_MAX]u16,
	held_len:         int,
	pressed:          [FAKE_KEYS_MAX]u16,
	pressed_len:      int,
	mouse:            [2]f32,
	window:           [2]f32,
	close_asked:      bool,
	gamepads:         [GAMEPAD_SLOTS]Fake_Gamepad,
	gamepads_len:     int,
	pointer:          Fake_Pointer,
	contacts:         [FAKE_CONTACTS_MAX]Contact,
	contacts_len:     int,
	rays:             [FAKE_RAYS_MAX]Ray_Hit,
	rays_len:         int,
	draw_rays:        [FAKE_RAYS_MAX]Ray_Hit,
	draw_rays_len:    int,
	overlaps:         [FAKE_OVERLAPS_MAX]Overlap_Hit,
	overlaps_len:     int,
	ports:            [FAKE_PORTS_MAX]Fake_Port,
	ports_len:        int,
	over:             [FAKE_OVER_MAX]u64,
	over_len:         int,
	// over_len for each of the first steps.
	step_over_lens:   [FAKE_STEPS_MAX]int,
	scroll:           [FAKE_SCROLL_MAX]Scroll_Size,
	scroll_len:       int,
	views:            int,
	// The voices in use when view ran.
	view_voices:      int,
	view_box:         rawptr,
	view_rc:          int,
	drops:            int,
	drop_box:         rawptr,
	drop_rc:          int,
	colliders:        []Collider,
	queries:          []Query,
	ui_texts:         []string,
	// Root Elements with no Roc_Str. Each view copies their children lists
	// into Roc lists. ui_texts stays separate because each view must make its
	// strings fresh.
	ui:               []Element,
	// view returns these. With no draws, it returns one Draw whose id is the
	// view count. The root Nodes follow the Draws, the Colliders, the Lights
	// and the Speakers. Each view copies their children lists into Roc lists.
	camera:           Scene_Camera,
	draws:            []Draw,
	nodes:            []Node,
	lights:           []Light,
	speakers:         []Speaker,
	cursor:           Cursor,
	holds_close:      bool,
	environment:      Environment,
	commands_out:     int,
	next_commands:    []Command,
	runs:             [FAKE_COMMANDS_MAX]Fake_Command_Run,
	runs_len:         int,
	loadeds:          int,
	loaded_at:        Fake_Command_Run,
	loaded_pack:      string,
	loaded_manifest:  []Manifest_Line,
	loaded_durations: []f32,
	loaded_sizes:     []Manifest_Size,
	loaded_bounds:    []Manifest_Bounds,
	loaded_contents:  []Manifest_Content_Tag,
	// The nodes of each Prefab entry; nil for every other entry.
	loaded_prefabs:   [][]Fake_Prefab_Node,
	// The grid of each Heightfield entry; values is nil for every other entry.
	loaded_heightfields: []Fake_Heightfield,
	// The nodes and grid of each World entry; nodes is nil for every other entry.
	loaded_worlds:    []Fake_World,
	loaded_clips:     []Fake_Clip,
	// The pack of each loaded call, in call order.
	loaded_order:     [FAKE_STEPS_MAX]string,
	loaded_order_len: int,
	loaded_out:       rawptr,
	saves:            []Fake_Save,
	text:             string,
	pastes:           []Paste,
	copies:           []Copy_Result,
	values:           []Fake_Value_Result,
	restarts:         []Restart_Failure_Tag,
	folders:          []Fake_Folder_Answer,
	projects:         []Fake_Project_Answer,
	choices:          []Fake_Choice,
	// Each Link event as JSON, and each port message as its port and its text.
	links:            []string,
	port_texts:       []string,
	port_bytes:       []string,
	meshes:           Mesh_Table,
	skies:            Sky_Table,
	images:           Image_Table,
	audio:            Audio,
	packs:            Packs,
}

// failed is nil for a save that worked.
Fake_Save :: struct {
	prefab: string,
	failed: Maybe(Prefab_Save_Failure_Tag),
	node:   u64,
	parent: u64,
	reason: string,
}

// Guarded by the Roc heap test lock. Call fake_seam_init after roc_heap_test_begin.
g_fake: Fake_Game

fake_refcount :: proc(box: rawptr) -> ^int {
	return (^int)(uintptr(box) - size_of(int))
}

// A Roc box: an 8 byte refcount header in front of the payload.
fake_box_new :: proc() -> rawptr {
	base := roc_alloc(size_of(int) + size_of(u64), align_of(int))
	box := rawptr(uintptr(base) + size_of(int))
	fake_refcount(box)^ = 1
	return box
}

fake_box_free :: proc(box: rawptr) {
	roc_dealloc(rawptr(uintptr(box) - size_of(int)), align_of(int))
}

// The list a game returns owns the strings, so build each Load after roc_heap_test_begin.
fake_load :: proc(pack: string, assets: ..string) -> Command {
	names := make([]Roc_Str, len(assets), context.temp_allocator)
	for name, i in assets {
		names[i] = roc_str_from_slice(name)
	}
	command := Command {
		tag = .Load,
	}
	command.payload.load = {pack = roc_str_from_slice(pack), assets = roc_list_from_slice(names)}
	return command
}

fake_unload :: proc(pack: string) -> Command {
	command := Command {
		tag = .Unload,
	}
	command.payload.unload = roc_str_from_slice(pack)
	return command
}

fake_log :: proc(msg: string) -> Command {
	return {tag = .Log, payload = {log = roc_str_from_slice(msg)}}
}

fake_copy :: proc(text: string) -> Command {
	return {tag = .Copy, payload = {copy = roc_str_from_slice(text)}}
}

fake_play :: proc(sound: u32, gain, pitch: f32, at: Place) -> Command {
	command := Command {
		tag = .Play,
	}
	command.payload.play = {sound = sound, gain = gain, pitch = pitch, at = at}
	return command
}

// Copies the Config out and consumes it, as the Roc game does.
fake_config_read :: proc(config: Config) -> (seed: u64, assets, args: []string, saved: []Saved_Value) {
	seed = config.seed
	assets = fake_strings_clone(config.assets)
	args = fake_strings_clone(config.args)
	saved = make([]Saved_Value, config.saved.length, context.temp_allocator)
	for &entry, i in config.saved.elements[:config.saved.length] {
		saved[i] = {strings.clone(roc_str_string(&entry.key), context.temp_allocator), strings.clone(roc_str_string(&entry.value), context.temp_allocator)}
	}
	roc_decref(config)
	return
}

fake_strings_clone :: proc(list: Roc_List(Roc_Str)) -> []string {
	out := make([]string, list.length, context.temp_allocator)
	for &str, i in list.elements[:list.length] {
		out[i] = strings.clone(roc_str_string(&str), context.temp_allocator)
	}
	return out
}

fake_launch :: proc(config: Config) -> Launch {
	g_fake.launches += 1
	g_fake.launch_inits = g_fake.inits
	g_fake.launch_seed, g_fake.launch_assets, g_fake.launch_args, g_fake.launch_saved = fake_config_read(config)
	return g_fake.launch_in.? or_else launch_default()
}

fake_init :: proc(config: Config) -> Init_Result {
	g_fake.inits += 1
	g_fake.seed, g_fake.assets, g_fake.args, g_fake.saved = fake_config_read(config)
	g_fake.init_box = fake_box_new()
	return {model = g_fake.init_box, commands = roc_list_from_slice(g_fake.init_commands)}
}

fake_link_event :: proc(entry: ^Link_Entry) -> (event: Link_Event) {
	switch entry.tag {
	case .Opened:
		event.kind = .Opened
	case .Closed:
		event.kind = .Closed
	case .Lost:
		event = {kind = .Lost, sent = entry.payload.lost.sent, received = entry.payload.lost.received}
	case .Failed:
		failed := &entry.payload.failed
		switch failed.tag {
		case .AlreadyOpen:
			event.kind = .Already_Open
		case .NoRunner:
			event.kind = .No_Runner
		case .NotSupported:
			event.kind = .Not_Supported
		case .NotReached:
			event = {kind = .Not_Reached, why = roc_str_string(&failed.payload.not_reached)}
		case .Refused:
			event = {kind = .Refused, why = roc_str_string(&failed.payload.refused)}
		}
	}
	return
}

fake_step :: proc(model: rawptr, input: Input, results: Query_Results, dt: f32) -> Step_Result {
	g_fake.steps += 1
	g_fake.step_in = model
	g_fake.step_in_rc = fake_refcount(model)^
	g_fake.step_dt = dt
	fake_box_free(model)

	g_fake.held_len = copy(g_fake.held[:], input.held.elements[:input.held.length])
	g_fake.pressed_len = copy(g_fake.pressed[:], input.pressed.elements[:input.pressed.length])
	g_fake.mouse = {input.mouse.dx, input.mouse.dy}
	g_fake.window = {input.window.width, input.window.height}
	g_fake.close_asked = input.close_asked
	g_fake.gamepads_len = int(input.gamepads.length)
	for pad, i in input.gamepads.elements[:input.gamepads.length] {
		fake := &g_fake.gamepads[i]
		fake.slot = pad.slot
		fake.held_len = copy(fake.held[:], pad.held.elements[:pad.held.length])
		fake.pressed_len = copy(fake.pressed[:], pad.pressed.elements[:pad.pressed.length])
		fake.axes = {
			left_stick    = {pad.left_stick.x, pad.left_stick.y},
			right_stick   = {pad.right_stick.x, pad.right_stick.y},
			left_trigger  = pad.left_trigger,
			right_trigger = pad.right_trigger,
		}
	}
	ptr := input.pointer
	fake_ptr := &g_fake.pointer
	fake_ptr.pos = {ptr.x, ptr.y}
	fake_ptr.inside = ptr.inside
	fake_ptr.held_len = copy(fake_ptr.held[:], ptr.held.elements[:ptr.held.length])
	fake_ptr.pressed_len = copy(fake_ptr.pressed[:], ptr.pressed.elements[:ptr.pressed.length])
	fake_ptr.released_len = copy(fake_ptr.released[:], ptr.released.elements[:ptr.released.length])
	fake_ptr.wheel = {ptr.wheel.dx, ptr.wheel.dy}
	typed := input.text
	g_fake.text = strings.clone(roc_str_string(&typed), context.temp_allocator)
	g_fake.pastes = make([]Paste, input.pastes.length, context.temp_allocator)
	for &paste, i in input.pastes.elements[:input.pastes.length] {
		g_fake.pastes[i] = Paste_Too_Large{}
		if paste.tag == .Pasted {
			g_fake.pastes[i] = strings.clone(roc_str_string(&paste.payload.pasted), context.temp_allocator)
		}
	}
	g_fake.copies = slice.clone(input.copies.elements[:input.copies.length], context.temp_allocator)
	g_fake.values = make([]Fake_Value_Result, input.values.length, context.temp_allocator)
	for &value, i in input.values.elements[:input.values.length] {
		fake := &g_fake.values[i]
		fake.key = strings.clone(roc_str_string(&value.key), context.temp_allocator)
		fake.tag = value.result.tag
		if fake.tag != .Failed { continue }
		failed := &value.result.payload.failed
		fake.failed = failed.tag
		if failed.tag == .WriteFailed {
			fake.reason = strings.clone(roc_str_string(&failed.payload.write_failed), context.temp_allocator)
		}
	}
	g_fake.restarts = make([]Restart_Failure_Tag, input.restarts.length, context.temp_allocator)
	for failure, i in input.restarts.elements[:input.restarts.length] {
		g_fake.restarts[i] = failure.tag
	}
	g_fake.folders = make([]Fake_Folder_Answer, input.folders.length, context.temp_allocator)
	for &entry, i in input.folders.elements[:input.folders.length] {
		fake := &g_fake.folders[i]
		fake.path = strings.clone(roc_str_string(&entry.path), context.temp_allocator)
		fake.tag = entry.result.tag
		if fake.tag == .Found {
			found := &entry.result.payload.found
			fake.real, fake.holds = strings.clone(roc_str_string(&found.real), context.temp_allocator), found.holds
		}
		if fake.tag != .Failed { continue }
		failed := &entry.result.payload.failed
		fake.failed = failed.tag
		if failed.tag == .Unreadable {
			fake.reason = strings.clone(roc_str_string(&failed.payload.unreadable), context.temp_allocator)
		}
	}
	g_fake.projects = make([]Fake_Project_Answer, input.projects.length, context.temp_allocator)
	for &entry, i in input.projects.elements[:input.projects.length] {
		fake := &g_fake.projects[i]
		fake.folder = strings.clone(roc_str_string(&entry.folder), context.temp_allocator)
		fake.tag = entry.result.tag
		if fake.tag != .Failed { continue }
		failed := &entry.result.payload.failed
		fake.failed = failed.tag
		if failed.tag == .WriteFailed {
			fake.why = strings.clone(roc_str_string(&failed.payload.write_failed.why), context.temp_allocator)
			if failed.payload.write_failed.left.tag == .Part {
				fake.left = strings.clone(roc_str_string(&failed.payload.write_failed.left.payload.part), context.temp_allocator)
			}
		}
	}
	g_fake.links = make([]string, input.links.length, context.temp_allocator)
	for &event, i in input.links.elements[:input.links.length] {
		b := strings.builder_make(context.temp_allocator)
		json_write_link_event(&b, fake_link_event(&event))
		g_fake.links[i] = strings.to_string(b)
	}
	results := results
	g_fake.port_texts = make([]string, results.ports.length, context.temp_allocator)
	for &row, i in results.ports.elements[:results.ports.length] {
		g_fake.port_texts[i] = strings.concatenate({roc_str_string(&row.port), " ", roc_str_string(&row.msg)}, context.temp_allocator)
	}
	g_fake.port_bytes = make([]string, results.port_bytes.length, context.temp_allocator)
	for &row, i in results.port_bytes.elements[:results.port_bytes.length] {
		g_fake.port_bytes[i] = strings.concatenate({roc_str_string(&row.port), " ", string(row.bytes.elements[:row.bytes.length])}, context.temp_allocator)
	}
	g_fake.choices = make([]Fake_Choice, input.choices.length, context.temp_allocator)
	for &entry, i in input.choices.elements[:input.choices.length] {
		fake := &g_fake.choices[i]
		fake.tag = entry.tag
		#partial switch entry.tag {
		case .Chosen:
			fake.text = strings.clone(roc_str_string(&entry.payload.chosen), context.temp_allocator)
		case .Failed:
			fake.failed = entry.payload.failed.tag
			if fake.failed == .NotAvailable {
				fake.text = strings.clone(roc_str_string(&entry.payload.failed.payload.not_available), context.temp_allocator)
			}
		}
	}
	g_fake.saves = make([]Fake_Save, input.saves.length, context.temp_allocator)
	for &save, i in input.saves.elements[:input.saves.length] {
		failed := &save.result.payload.failed
		fake := &g_fake.saves[i]
		fake.prefab = strings.clone(roc_str_string(&save.prefab), context.temp_allocator)
		if save.result.tag == .Saved { continue }
		fake.failed = failed.tag
		#partial switch failed.tag {
		case .UnknownNode: fake.node = failed.payload.unknown_node
		case .NotFinite: fake.node = failed.payload.not_finite
		case .DuplicateId: fake.node = failed.payload.duplicate_id
		case .UnknownParent: fake.node, fake.parent = failed.payload.unknown_parent.id, failed.payload.unknown_parent.parent
		case .NotGroup: fake.node, fake.parent = failed.payload.not_group.id, failed.payload.not_group.parent
		case .IntoItself: fake.node, fake.parent = failed.payload.into_itself.id, failed.payload.into_itself.parent
		case .ContainsItself:
			fake.node = failed.payload.contains_itself.id
			fake.reason = strings.clone(roc_str_string(&failed.payload.contains_itself.prefab), context.temp_allocator)
		case .BadPrefab: fake.reason = strings.clone(roc_str_string(&failed.payload.bad_prefab), context.temp_allocator)
		case .NotSupported: fake.reason = strings.clone(roc_str_string(&failed.payload.not_supported), context.temp_allocator)
		case .WriteFailed: fake.reason = strings.clone(roc_str_string(&failed.payload.write_failed), context.temp_allocator)
		}
	}
	roc_decref(input)
	g_fake.contacts_len = copy(g_fake.contacts[:], results.contacts.elements[:results.contacts.length])
	g_fake.rays_len = copy(g_fake.rays[:], results.rays.elements[:results.rays.length])
	g_fake.draw_rays_len = copy(g_fake.draw_rays[:], results.draw_rays.elements[:results.draw_rays.length])
	g_fake.overlaps_len = copy(g_fake.overlaps[:], results.overlaps.elements[:results.overlaps.length])
	g_fake.ports_len = min(int(results.ports.length), FAKE_PORTS_MAX)
	for &row, i in results.ports.elements[:g_fake.ports_len] {
		g_fake.ports[i] = {
			port = strings.clone(roc_str_string(&row.port), context.temp_allocator),
			msg  = strings.clone(roc_str_string(&row.msg), context.temp_allocator),
		}
	}
	g_fake.over_len = copy(g_fake.over[:], results.ui.over.elements[:results.ui.over.length])
	if g_fake.steps <= FAKE_STEPS_MAX {
		g_fake.step_over_lens[g_fake.steps - 1] = g_fake.over_len
	}
	g_fake.scroll_len = copy(g_fake.scroll[:], results.ui.scroll.elements[:results.ui.scroll.length])
	roc_decref(results)

	g_fake.step_out = fake_box_new()
	commands := make([dynamic]Command, context.temp_allocator)
	for _ in 0 ..< g_fake.commands_out {
		append(&commands, Command{tag = .Quit})
	}
	append(&commands, ..g_fake.next_commands)
	g_fake.next_commands = nil
	return {model = g_fake.step_out, commands = roc_list_from_slice(commands[:])}
}

fake_loaded :: proc(model: rawptr, pack: Roc_Str, manifest: Roc_List(Manifest_Entry)) -> rawptr {
	g_fake.loadeds += 1
	g_fake.loaded_at = {steps = g_fake.steps, views = g_fake.views}
	fake_box_free(model)

	name := pack
	g_fake.loaded_pack = strings.clone(roc_str_string(&name), context.temp_allocator)
	if g_fake.loaded_order_len < FAKE_STEPS_MAX {
		g_fake.loaded_order[g_fake.loaded_order_len] = g_fake.loaded_pack
		g_fake.loaded_order_len += 1
	}
	roc_decref(pack)
	g_fake.loaded_manifest = make([]Manifest_Line, manifest.length, context.temp_allocator)
	g_fake.loaded_durations = make([]f32, manifest.length, context.temp_allocator)
	g_fake.loaded_sizes = make([]Manifest_Size, manifest.length, context.temp_allocator)
	g_fake.loaded_bounds = make([]Manifest_Bounds, manifest.length, context.temp_allocator)
	g_fake.loaded_contents = make([]Manifest_Content_Tag, manifest.length, context.temp_allocator)
	g_fake.loaded_prefabs = make([][]Fake_Prefab_Node, manifest.length, context.temp_allocator)
	g_fake.loaded_heightfields = make([]Fake_Heightfield, manifest.length, context.temp_allocator)
	g_fake.loaded_worlds = make([]Fake_World, manifest.length, context.temp_allocator)
	clips := make([dynamic]Fake_Clip, context.temp_allocator)
	for &entry, i in manifest.elements[:manifest.length] {
		mesh := strings.clone(roc_str_string(&entry.name), context.temp_allocator)
		g_fake.loaded_manifest[i] = {mesh, entry.id}
		g_fake.loaded_durations[i] = entry.duration
		g_fake.loaded_sizes[i] = entry.size
		g_fake.loaded_bounds[i] = entry.bounds
		g_fake.loaded_contents[i] = entry.content.tag
		if entry.content.tag == .Prefab {
			g_fake.loaded_prefabs[i] = fake_prefab_nodes(entry.content.payload.prefab)
		}
		if entry.content.tag == .World {
			world := entry.content.payload.world
			g_fake.loaded_worlds[i] = {
				nodes   = fake_prefab_nodes(world.nodes),
				size    = world.grid.size,
				squares = slice.clone(world.grid.squares.elements[:world.grid.squares.length], context.temp_allocator),
			}
		}
		if entry.content.tag == .Heightfield {
			grid := entry.content.payload.heightfield
			g_fake.loaded_heightfields[i] = {
				columns = grid.columns,
				rows    = grid.rows,
				cell    = grid.cell,
				scale   = grid.scale,
				origin  = grid.origin,
				values  = slice.clone(grid.values.elements[:grid.values.length], context.temp_allocator),
			}
		}
		for &clip in entry.clips.elements[:entry.clips.length] {
			name := strings.clone(roc_str_string(&clip.name), context.temp_allocator)
			append(&clips, Fake_Clip{mesh, name, clip.id, clip.duration})
		}
	}
	g_fake.loaded_clips = clips[:]
	roc_list_decref(manifest)

	g_fake.loaded_out = fake_box_new()
	return g_fake.loaded_out
}

fake_prefab_nodes :: proc(list: Roc_List(Prefab_Node_Entry)) -> []Fake_Prefab_Node {
	nodes := make([]Fake_Prefab_Node, list.length, context.temp_allocator)
	for &node, i in list.elements[:list.length] {
		properties := make([]string, node.properties.length, context.temp_allocator)
		values := make([]Fake_Prefab_Value, node.properties.length, context.temp_allocator)
		for &property, p in node.properties.elements[:node.properties.length] {
			properties[p] = strings.clone(roc_str_string(&property.name), context.temp_allocator)
			values[p].value = property.value
			#partial switch property.value.tag {
			case .Str:
				values[p].text = strings.clone(roc_str_string(&property.value.payload.str), context.temp_allocator)
				values[p].value.payload.str = {}
			case .Asset:
				values[p].text = strings.clone(roc_str_string(&property.value.payload.asset), context.temp_allocator)
				values[p].value.payload.asset = {}
			}
		}
		nodes[i] = {
			path       = slice.clone(node.path.elements[:node.path.length], context.temp_allocator),
			name       = strings.clone(roc_str_string(&node.name), context.temp_allocator),
			tags       = fake_strings_clone(node.tags),
			properties = properties,
			values     = values,
			kind       = node.kind.tag,
			kind_value = node.kind,
			pos        = node.pos,
			rot        = node.rot,
			scale      = node.scale,
		}
		kind := &nodes[i].kind_value
		#partial switch node.kind.tag {
		case .Draw:
			nodes[i].asset = strings.clone(roc_str_string(&node.kind.payload.draw.mesh), context.temp_allocator)
			kind.payload.draw.mesh = {}
		case .Speaker:
			nodes[i].asset = strings.clone(roc_str_string(&node.kind.payload.speaker.sound), context.temp_allocator)
			kind.payload.speaker.sound = {}
		case .Prefab:
			nodes[i].asset = strings.clone(roc_str_string(&node.kind.payload.prefab), context.temp_allocator)
			kind.payload.prefab = {}
		}
	}
	return nodes
}

fake_view :: proc(model: rawptr) -> Scene {
	g_fake.views += 1
	g_fake.view_voices = len(g_fake.audio.voices.voices) - g_fake.audio.voices.free_count
	g_fake.view_box = model
	g_fake.view_rc = fake_refcount(model)^
	fake_refcount(model)^ -= 1
	ui := make([dynamic]Element, context.temp_allocator)
	for str in g_fake.ui_texts {
		text := Element {
			tag = .Text,
			payload = {text = {str = roc_str_from_slice(str)}},
		}
		append(&ui, Element{tag = .Panel, payload = {panel = {_1 = roc_list_from_slice([]Element{text})}}})
	}
	for e in g_fake.ui {
		append(&ui, fake_element_refcounted(e))
	}
	draws := g_fake.draws if g_fake.draws != nil else []Draw{{id = u64(g_fake.views)}}
	nodes := make([dynamic]Node, context.temp_allocator)
	for d in draws {
		append(&nodes, node_draw(d))
	}
	for c in g_fake.colliders {
		append(&nodes, node_collider(c))
	}
	for l in g_fake.lights {
		append(&nodes, node_light(l))
	}
	for speaker in g_fake.speakers {
		append(&nodes, node_speaker(speaker))
	}
	for n in g_fake.nodes {
		append(&nodes, fake_node_refcounted(n))
	}
	return {
		camera = g_fake.camera,
		nodes = roc_list_from_slice(nodes[:]),
		cursor = g_fake.cursor,
		holds_close = g_fake.holds_close,
		environment = g_fake.environment,
		queries = roc_list_from_slice(g_fake.queries),
		ui = roc_list_from_slice(ui[:]),
	}
}

// The host frees each Scene, so every children list it gets must be a Roc allocation.
fake_element_refcounted :: proc(e: Element) -> Element {
	if e.tag != .Panel {
		return e
	}
	panel := e.payload.panel
	old_children := panel._1
	children := make([]Element, old_children.length, context.temp_allocator)
	for child, i in old_children.elements[:old_children.length] {
		children[i] = fake_element_refcounted(child)
	}
	panel._1 = roc_list_from_slice(children)
	return {tag = .Panel, payload = {panel = panel}}
}

// The host frees each Scene, so every Group's children list it gets must be a Roc allocation.
fake_node_refcounted :: proc(n: Node) -> Node {
	if n.tag != .Group {
		return n
	}
	group := n.payload.group
	old_children := group._1
	children := make([]Node, old_children.length, context.temp_allocator)
	for child, i in old_children.elements[:old_children.length] {
		children[i] = fake_node_refcounted(child)
	}
	group._1 = roc_list_from_slice(children)
	return {tag = .Group, payload = {group = group}}
}

fake_drop_model :: proc(model: rawptr) {
	g_fake.drops += 1
	g_fake.drop_box = model
	g_fake.drop_rc = fake_refcount(model)^
	fake_box_free(model)
}

fake_run_command :: proc(command: Command) {
	g_fake.runs[g_fake.runs_len] = {steps = g_fake.steps, views = g_fake.views}
	g_fake.runs_len += 1
}

fake_seam_init :: proc(s: ^Seam, seed: u64 = 0, colliders: []Collider = nil, queries: []Query = nil, assets_dir := NO_ASSETS_DIR, init_commands: []Command = nil, args: []string = nil, ui: []Element = nil, workers := 0) {
	g_fake = {colliders = colliders, queries = queries, init_commands = init_commands, ui = ui, environment = ENVIRONMENT_DEFAULT}
	packs_init(&g_fake.packs, assets_dir, context.allocator)
	load_pool_start(&g_fake.packs.uploads.pool, workers, context.allocator)
	g_fake.launch_out = seam_launch(s, FAKE_GAME, config_make(seed, g_fake.packs.on_disk, args))
	audio_init(&g_fake.audio, device = false)
	small := Capacity {
		meshes = SMALL_MESHES,
		skies  = SMALL_SKIES,
		images = SMALL_IMAGES,
		sounds = SMALL_SOUNDS,
		voices = SMALL_VOICES,
	}
	asset_tables_init(&g_fake.packs, &g_fake.meshes, &g_fake.skies, &g_fake.images, &g_fake.audio, small, context.allocator, context.allocator)
	seam_init(s, fake_run_command, config_make(seed, g_fake.packs.on_disk, args), &g_fake.packs, &g_fake.audio)
	// The first Frame's upload pass, so init's Loads have fired.
	seam_upload_pass(s)
}

fake_seam_shutdown :: proc(s: ^Seam) {
	seam_shutdown(s)
	roc_decref(g_fake.launch_out)
	packs_destroy(&g_fake.packs)
	asset_tables_destroy(&g_fake.meshes, &g_fake.skies, &g_fake.images)
	audio_shutdown(&g_fake.audio)
}

// Meshes a and b load; broken is on disk but fails. Sky clear loads; torn
// has no nz face. Sound blip loads and sound broken fails. Image coin is 3
// by 2 and loads; image broken fails.
fake_assets_dir :: proc(t: ^testing.T) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/b.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/broken.glb"] = transmute([]byte)string("not a glb")
	face := png_make(2, 2, PNG_RGBA, make([]byte, 2 * 2 * 4, context.temp_allocator))
	for name in SKY_FACES {
		files[fmt.tprintf("sky/clear/%v.png", name)] = face
		if name != "nz" {
			files[fmt.tprintf("sky/torn/%v.png", name)] = face
		}
	}
	files["sound/blip.wav"] = wav_make(1, {0, 8192, 16384})
	files["sound/broken.wav"] = transmute([]byte)string("not a wav")
	files["images/coin.png"] = png_make(3, 2, PNG_RGBA, make([]byte, 3 * 2 * 4, context.temp_allocator))
	files["images/broken.png"] = transmute([]byte)string("not a png")
	return temp_assets_dir(t, files)
}

// Steps once with commands, runs the next Frame's upload pass and returns
// the Manifest of the last loaded.
fake_step_with :: proc(s: ^Seam, commands: ..Command) -> []Manifest_Line {
	g_fake.next_commands = slice.clone(commands, context.temp_allocator)
	seam_step(s, {}, 1.0 / 60)
	seam_upload_pass(s)
	return g_fake.loaded_manifest
}

fake_draws_fallback :: proc(id: u32) -> bool {
	_, fallback := mesh_resolve(&g_fake.meshes, id, 1)
	return fallback
}

fake_mesh_name :: proc(id: u32) -> string {
	mesh, _ := mesh_resolve(&g_fake.meshes, id, 1)
	return mesh.name
}

// "" when the id draws no sky.
fake_sky_name :: proc(id: u32) -> string {
	sky, ok := sky_resolve(&g_fake.skies, id)
	return sky.name if ok else ""
}

// "" when the id finds no Image.
fake_image_name :: proc(id: u32) -> string {
	image, ok := image_lookup(&g_fake.images, id)
	return image.name if ok else ""
}

// "" when the id plays nothing.
fake_sound_name :: proc(id: u32) -> string {
	sound, ok := sound_resolve(&g_fake.audio.sounds, id)
	return sound.name if ok else ""
}

@(test)
test_seam_init_pairs_the_first_scene_with_itself :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, 42)
	defer fake_seam_shutdown(&s)

	prev, curr := seam_scenes(&s)
	testing.expect_value(t, prev.nodes.elements, curr.nodes.elements)
	testing.expect_value(t, g_fake.inits, 1)
	testing.expect_value(t, g_fake.seed, 42)
	testing.expect_value(t, g_fake.views, 1)
	testing.expect_value(t, g_fake.view_box, g_fake.init_box)
}

@(test)
test_seam_step_rotates_the_scenes_and_hands_the_new_box_to_view :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)
	_, first := seam_scenes(&s)

	seam_step(&s, {}, 1.0 / 60)

	prev, curr := seam_scenes(&s)
	testing.expect_value(t, prev.nodes.elements, first.nodes.elements)
	testing.expect(t, curr.nodes.elements != first.nodes.elements)
	testing.expect_value(t, curr.nodes.elements[0].payload.draw.id, 2)
	testing.expect_value(t, g_fake.step_in, g_fake.init_box)
	testing.expect_value(t, g_fake.step_in_rc, 1)
	testing.expect_value(t, g_fake.view_box, g_fake.step_out)
	testing.expect_value(t, g_fake.view_rc, 2)
	testing.expect_value(t, fake_refcount(g_fake.step_out)^, 1)
}

@(test)
test_seam_step_never_passes_a_consumed_box :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)

	last := g_fake.init_box
	for i in 0 ..< 5 {
		seam_step(&s, {}, 1.0 / 60)
		testing.expectf(t, g_fake.step_in == last, "step %v got %v, the game last returned %v", i, g_fake.step_in, last)
		testing.expect_value(t, g_fake.step_in_rc, 1)
		testing.expect_value(t, fake_refcount(g_fake.step_out)^, 1)
		last = g_fake.step_out
	}
}

// roc scripts/tools.roc alloc-check checks the same rule on the real games.
@(test)
test_seam_step_with_empty_input_makes_two_allocs_and_two_frees :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)

	live: uint
	for i in 0 ..< 5 {
		before := roc_heap_counters()
		seam_step(&s, {}, 1.0 / 60)
		after := roc_heap_counters()

		// The first step has no previous Scene to drop.
		want_frees: uint = 1 if i == 0 else 2
		testing.expect_value(t, after.allocs - before.allocs, 2)
		testing.expect_value(t, after.deallocs - before.deallocs, want_frees)
		testing.expect_value(t, after.reallocs - before.reallocs, 0)
		if i == 1 {
			live = after.live
		} else if i > 1 {
			testing.expect_value(t, after.live, live)
		}
	}
}

@(test)
test_seam_step_frees_the_text_strings_of_the_last_scene :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	g_fake.ui_texts = {"a string longer than twenty-three bytes", "Keys"}
	seam_step(&s, {}, 1.0 / 60)
	seam_step(&s, {}, 1.0 / 60)

	_, curr := seam_scenes(&s)
	testing.expect_value(t, curr.ui.length, 2)
	children := curr.ui.elements[0].payload.panel._1
	testing.expect_value(t, children.length, 1)
	testing.expect_value(t, children.elements[0].tag, Element_Tag.Text)
	testing.expect_value(t, roc_str_string(&children.elements[0].payload.text.str), "a string longer than twenty-three bytes")

	// Each step frees the box, the nodes list, the ui list, two children lists and one long string.
	before := roc_heap_counters()
	seam_step(&s, {}, 1.0 / 60)
	after := roc_heap_counters()
	testing.expect_value(t, after.allocs - before.allocs, 6)
	testing.expect_value(t, after.deallocs - before.deallocs, 6)
	testing.expect_value(t, after.reallocs - before.reallocs, 0)
	testing.expect_value(t, after.live, before.live)

	fake_seam_shutdown(&s)
	testing.expect_value(t, roc_heap_counters().live, 0)
}

@(test)
test_seam_step_delivers_the_held_and_pressed_keys :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)
	seam_step(&s, {}, 1.0 / 60)

	held := []u16{3, 4}
	pressed := []u16{5}
	before := roc_heap_counters()
	seam_step(&s, {held = held, pressed = pressed}, 1.0 / 60)
	after := roc_heap_counters()

	testing.expect(t, slice.equal(g_fake.held[:g_fake.held_len], held))
	testing.expect(t, slice.equal(g_fake.pressed[:g_fake.pressed_len], pressed))
	testing.expect_value(t, after.allocs - before.allocs, 4)
	testing.expect_value(t, after.deallocs - before.deallocs, 4)
}

@(test)
test_seam_step_hands_the_pending_results_to_step_once :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)

	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.contacts_len, 0)

	s.results.contacts = roc_list_from_slice([]Contact{{a = 1, b = 2, depth = 0.25}})
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.contacts_len, 1)
	testing.expect_value(t, g_fake.contacts[0].b, 2)

	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.contacts_len, 0)
}

@(test)
test_seam_step_hands_step_the_contacts_of_the_last_scene :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	touching := []Collider{test_sphere(7, {0, 0, 0}, 1), test_sphere(3, {1, 0, 0}, 1)}
	s: Seam
	fake_seam_init(&s, colliders = touching, queries = []Query{test_contacts_of(7)})
	defer fake_seam_shutdown(&s)

	// The Scene from init touches, but the first step still gets no contacts.
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.contacts_len, 0)

	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.contacts_len, 1)
	testing.expect_value(t, [2]u64{g_fake.contacts[0].a, g_fake.contacts[0].b}, [2]u64{3, 7})

	g_fake.colliders = nil
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.contacts_len, 1)
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.contacts_len, 0)
}

@(test)
test_seam_step_hands_step_the_ray_hits_of_the_last_scene :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	colliders := []Collider{test_box(7, {0, 0.5, 0}, IDENTITY, {0.3, 0.5, 0.3}), test_box(2, {0, -2, 0}, IDENTITY, {1, 1, 1})}
	fake_seam_init(&s, colliders = colliders, queries = []Query{test_ray(7, 0, {0, 0.5, 0}, {0, -1, 0}, 10)})
	defer fake_seam_shutdown(&s)

	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.rays_len, 0)

	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.rays_len, 1)
	testing.expect_value(t, g_fake.rays[0].id, 2)
	testing.expect_value(t, g_fake.rays[0].distance, 1.5)
}

@(test)
test_seam_step_hands_step_the_overlaps_of_the_last_scene :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	colliders := []Collider{test_box(7, {0, 0.5, 0}, IDENTITY, {0.3, 0.5, 0.3}), test_sphere(2, {1, 0.5, 0}, 0.4)}
	fake_seam_init(&s, colliders = colliders, queries = []Query{test_overlap_sphere(7, 0, {0, 0.5, 0}, 1)})
	defer fake_seam_shutdown(&s)

	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.overlaps_len, 0)

	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.overlaps_len, 1)
	testing.expect_value(t, g_fake.overlaps[0], Overlap_Hit{owner = 7, slot = 0, id = 2})
}

// The Group turns the box at local (0, 0, 2) to (2, 0, 0), where it touches
// the box at the root.
@(test)
test_seam_step_answers_the_queries_against_the_world_poses_of_grouped_colliders :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	inner := []Node{node_collider(test_box(7, {0, 0, 2}, IDENTITY, {0.5, 0.5, 0.5}))}
	s: Seam
	fake_seam_init(&s, colliders = []Collider{test_box(3, {2.5, 0, 0}, IDENTITY, {0.5, 0.5, 0.5})}, queries = []Query{test_contacts_of(7)})
	g_fake.nodes = {node_group(1, {}, quat_yaw(math.PI / 2), inner)}

	seam_step(&s, {}, 1.0 / 60)
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.contacts_len, 1)
	testing.expect_value(t, [2]u64{g_fake.contacts[0].a, g_fake.contacts[0].b}, [2]u64{3, 7})

	// The Group's children list is one more allocation, and the host frees it.
	before := roc_heap_counters()
	seam_step(&s, {}, 1.0 / 60)
	after := roc_heap_counters()
	testing.expect_value(t, after.allocs - before.allocs, after.deallocs - before.deallocs)
	testing.expect_value(t, after.live, before.live)
	fake_seam_shutdown(&s)
	testing.expect_value(t, roc_heap_counters().live, 0)
}

@(test)
test_seam_step_without_a_contacts_of_query_hands_step_no_contacts :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	touching := []Collider{test_sphere(7, {0, 0, 0}, 1), test_sphere(3, {1, 0, 0}, 1)}
	s: Seam
	fake_seam_init(&s, colliders = touching)
	defer fake_seam_shutdown(&s)

	seam_step(&s, {}, 1.0 / 60)
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.contacts_len, 0)
}

@(test)
test_seam_shutdown_releases_results_no_step_took :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	s.results.contacts = roc_list_from_slice([]Contact{{a = 1, b = 2}})
	fake_seam_shutdown(&s)

	testing.expect_value(t, roc_heap_counters().live, 0)
}

@(test)
test_seam_shutdown_drops_the_model_once_and_leaves_no_live_block :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	seam_step(&s, {}, 1.0 / 60)
	seam_step(&s, {}, 1.0 / 60)
	fake_seam_shutdown(&s)

	testing.expect_value(t, g_fake.drops, 1)
	testing.expect_value(t, g_fake.drop_box, g_fake.step_out)
	testing.expect_value(t, g_fake.drop_rc, 1)
	testing.expect_value(t, roc_heap_counters().live, 0)
}

@(test)
test_seam_step_runs_each_command_after_step_and_before_view :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)

	g_fake.commands_out = 3
	seam_step(&s, {}, 1.0 / 60)

	testing.expect_value(t, g_fake.runs_len, 3)
	for run in g_fake.runs[:g_fake.runs_len] {
		testing.expect_value(t, run, Fake_Command_Run{steps = 1, views = 1})
	}

	g_fake.commands_out = 0
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.runs_len, 3)
}

@(test)
test_seam_step_logs_a_play_of_an_unknown_sound_id_and_does_not_quit :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)

	g_fake.next_commands = {fake_play(1, 1, 1, {tag = .Here})}
	_, _, quit := seam_step(&s, {}, 1.0 / 60)

	testing.expect(t, !quit)
	testing.expect_value(t, g_fake.runs_len, 0)
	testing.expect(t, 1 in g_fake.audio.sounds.logged)
	testing.expect_value(t, g_fake.audio.voices.free_count, SMALL_VOICES)
}

@(test)
test_seam_step_releases_the_commands_list :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)
	seam_step(&s, {}, 1.0 / 60)

	g_fake.commands_out = 2
	before := roc_heap_counters()
	seam_step(&s, {}, 1.0 / 60)
	after := roc_heap_counters()

	testing.expect_value(t, after.allocs - before.allocs, 3)
	testing.expect_value(t, after.deallocs - before.deallocs, 3)
	testing.expect_value(t, after.live, before.live)
}

@(test)
test_seam_step_returns_non_negative_durations :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)

	step_time, view_time, _ := seam_step(&s, {}, 1.0 / 60)
	testing.expect(t, step_time >= 0)
	testing.expect(t, view_time >= 0)
}

@(test)
test_seam_init_queues_its_load_for_the_first_upload_pass_after_the_first_view :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("start", "mesh/a")})
	defer fake_seam_shutdown(&s)

	testing.expect_value(t, g_fake.loadeds, 1)
	testing.expect_value(t, g_fake.loaded_at, Fake_Command_Run{steps = 0, views = 1})
	testing.expect_value(t, g_fake.loaded_pack, "start")
	testing.expect(t, slice.equal(g_fake.loaded_manifest, []Manifest_Line{{"mesh/a", len(Primitive)}}))
	testing.expect_value(t, g_fake.view_box, g_fake.init_box)
}

@(test)
test_init_gets_the_asset_names_on_disk_and_only_the_primitives_are_loaded :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, 42, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	testing.expect_value(t, g_fake.seed, 42)
	testing.expect(t, slice.equal(g_fake.assets, []string{"mesh/a", "mesh/b", "mesh/broken", "sky/clear", "sky/torn", "sound/blip", "sound/broken", "image/broken", "image/coin"}))
	testing.expect_value(t, g_fake.meshes.count, len(Primitive))
	testing.expect_value(t, g_fake.skies.count, 1)
	testing.expect_value(t, g_fake.audio.sounds.count, 1)
	testing.expect_value(t, g_fake.images.count, 1)
	testing.expect_value(t, g_fake.loadeds, 0)
}

@(test)
test_launch_runs_once_before_init_with_the_config_init_gets :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, 42, assets_dir = dir, args = {"--fullscreen", "an arg longer than twenty-three bytes"})
	defer fake_seam_shutdown(&s)

	testing.expect_value(t, g_fake.launches, 1)
	testing.expect_value(t, g_fake.launch_inits, 0)
	testing.expect_value(t, g_fake.inits, 1)
	testing.expect_value(t, g_fake.launch_seed, 42)
	testing.expect_value(t, g_fake.launch_seed, g_fake.seed)
	testing.expect(t, slice.equal(g_fake.launch_assets, g_fake.assets))
	testing.expect(t, slice.equal(g_fake.launch_args, g_fake.args))
}

@(test)
test_init_gets_the_args_in_the_order_typed :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, args = {"--draws", "4096", "an arg longer than twenty-three bytes"})
	defer fake_seam_shutdown(&s)

	testing.expect(t, slice.equal(g_fake.args, []string{"--draws", "4096", "an arg longer than twenty-three bytes"}))
}

@(test)
test_init_gets_no_args_as_an_empty_list :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s)
	defer fake_seam_shutdown(&s)

	testing.expect_value(t, len(g_fake.args), 0)
}

@(test)
test_a_load_from_a_step_waits_for_the_next_upload_pass :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	g_fake.next_commands = {fake_load("room", "mesh/b")}
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.loadeds, 0)

	seam_upload_pass(&s)
	testing.expect_value(t, g_fake.loadeds, 1)
	testing.expect_value(t, g_fake.loaded_at, Fake_Command_Run{steps = 1, views = 2})
	seam_step(&s, {}, 1.0 / 60)
	testing.expect_value(t, g_fake.step_in, g_fake.loaded_out)
}

@(test)
test_loaded_lists_the_clips_of_each_skinned_mesh_with_ids_unique_across_the_pack :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/pip.glb"] = PIP_GLB
	files["meshes/strip.glb"] = SKINNED_GLB
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	fake_step_with(&s, fake_load("room", "mesh/pip", "primitive/cube", "mesh/strip"))
	want := []Fake_Clip{{"mesh/pip", "Idle", 1, 2}, {"mesh/pip", "Walk", 2, 1}, {"mesh/strip", "Bend", 3, 1}}
	testing.expectf(t, slice.equal(g_fake.loaded_clips, want), "the Clips are %v", g_fake.loaded_clips)

	fake_step_with(&s, fake_load("hall", "mesh/strip"))
	testing.expect(t, slice.equal(g_fake.loaded_clips, want[2:]))
}

@(test)
test_loaded_gives_the_box_of_each_mesh_and_of_the_nearest_mesh_of_a_lod_set :: proc(t: ^testing.T) {
	dir := draw_ray_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	fake_step_with(&s, fake_load("room", "mesh/triangle", "primitive/plane", "lod/triangle", "mesh/nope", "image/nope"))
	triangle := Manifest_Bounds{min = {0, 0, 0}, max = {1, 1, 0}}
	want := []Manifest_Bounds{triangle, {min = {-0.5, 0, -0.5}, max = {0.5, 0, 0.5}}, triangle, {}, {}}
	testing.expectf(t, len(g_fake.loaded_bounds) >= len(want) && slice.equal(g_fake.loaded_bounds[:len(want)], want), "the bounds are %v", g_fake.loaded_bounds)
}

@(test)
test_loaded_gets_every_asked_for_name_and_a_missing_or_broken_one_has_id_0 :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)

	fake_step_with(&s, fake_load("room", "mesh/b", "mesh/nope", "primitive/cube", "mesh/broken", "mesh/a"))

	want := []Manifest_Line{{"mesh/b", len(Primitive)}, {"mesh/nope", 0}, {"primitive/cube", 1}, {"mesh/broken", 0}, {"mesh/a", len(Primitive) + 1}}
	testing.expect_value(t, g_fake.loaded_pack, "room")
	testing.expect(t, slice.equal(g_fake.loaded_manifest, want))
	testing.expect(t, slice.equal(g_fake.loaded_contents, []Manifest_Content_Tag{.Plain, .Plain, .Plain, .Plain, .Plain}))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 2)

	fake_step_with(&s, fake_load("hall", "mesh/nope", "mesh/broken", "mesh/b"))
	testing.expect(t, slice.equal(g_fake.loaded_manifest, []Manifest_Line{{"mesh/nope", 0}, {"mesh/broken", 0}, {"mesh/b", len(Primitive)}}))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 2)
	testing.expect_value(t, g_fake.meshes.count, len(Primitive) + 2)
}

@(test)
test_a_load_of_a_loading_or_loaded_pack_logs_once_and_does_not_call_loaded_again :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("start", "mesh/a")})
	defer fake_seam_shutdown(&s)

	fake_step_with(&s, fake_load("room", "mesh/b"), fake_load("room", "mesh/b"))
	testing.expect_value(t, g_fake.loadeds, 2)
	testing.expect_value(t, len(g_fake.packs.logged_loading), 1)
	testing.expect_value(t, len(g_fake.packs.logged_packs), 0)

	fake_step_with(&s, fake_load("start", "mesh/a"), fake_load("room"), fake_load("start"))
	testing.expect_value(t, g_fake.loadeds, 2)
	testing.expect_value(t, len(g_fake.packs.logged_packs), 2)
	testing.expect_value(t, g_fake.loaded_pack, "room")
}

@(test)
test_loads_release_every_roc_block_by_shutdown :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	long_name := "a pack name longer than twenty-three bytes"
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load(long_name, "mesh/a", "mesh/a_mesh_name_longer_than_twenty_three_bytes")})
	g_fake.next_commands = {fake_load(long_name, "mesh/b"), fake_load("room", "mesh/b")}
	seam_step(&s, {}, 1.0 / 60)
	fake_seam_shutdown(&s)

	testing.expect_value(t, roc_heap_counters().live, 0)
}

@(test)
test_a_swap_draws_the_fallback_for_the_old_pack_and_the_new_pack_meshes :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "mesh/a")})
	defer fake_seam_shutdown(&s)
	a := g_fake.loaded_manifest[0].id

	b := fake_step_with(&s, fake_load("B", "mesh/b"))[0].id
	fake_step_with(&s, fake_unload("A"))

	testing.expect(t, fake_draws_fallback(a))
	testing.expect(t, !fake_draws_fallback(b))
	testing.expect_value(t, fake_mesh_name(b), "mesh/b")
}

@(test)
test_an_asset_in_two_packs_keeps_one_id_until_its_last_pack_unloads :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "mesh/a")})
	defer fake_seam_shutdown(&s)
	in_a := g_fake.loaded_manifest[0].id

	in_b := fake_step_with(&s, fake_load("B", "mesh/b", "mesh/a"))[1].id
	testing.expect_value(t, in_b, in_a)

	fake_step_with(&s, fake_unload("A"))
	testing.expect(t, !fake_draws_fallback(in_a))
	testing.expect_value(t, fake_mesh_name(in_a), "mesh/a")

	fake_step_with(&s, fake_unload("B"))
	testing.expect(t, fake_draws_fallback(in_a))
}

@(test)
test_a_freed_slot_is_reused_and_the_old_id_stays_stale :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "mesh/a")})
	defer fake_seam_shutdown(&s)
	old := g_fake.loaded_manifest[0].id

	fake_step_with(&s, fake_unload("A"))
	fresh := fake_step_with(&s, fake_load("C", "mesh/b"))[0].id

	testing.expect_value(t, mesh_slot(fresh), mesh_slot(old))
	testing.expect(t, fresh != old)
	testing.expect(t, fake_draws_fallback(old))
	testing.expect_value(t, fake_mesh_name(fresh), "mesh/b")
}

@(test)
test_an_unload_of_an_unknown_pack_logs_once_and_does_nothing :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "mesh/a")})
	defer fake_seam_shutdown(&s)
	a := g_fake.loaded_manifest[0].id

	fake_step_with(&s, fake_unload("nope"), fake_unload("nope"))
	fake_step_with(&s, fake_unload("nope"))
	testing.expect_value(t, len(g_fake.packs.logged_unloads), 1)
	testing.expect_value(t, fake_mesh_name(a), "mesh/a")

	fake_step_with(&s, fake_unload("A"), fake_unload("A"))
	testing.expect_value(t, len(g_fake.packs.logged_unloads), 2)
	testing.expect_value(t, g_fake.loadeds, 1)
}

@(test)
test_unloading_every_pack_keeps_the_primitive_ids :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "mesh/a", "primitive/cube")})
	defer fake_seam_shutdown(&s)
	fake_step_with(&s, fake_load("B", "primitive/sphere", "mesh/b", "primitive/fallback"))
	fake_step_with(&s, fake_unload("B"), fake_unload("A"))

	for name, want in ([]string{"primitive/fallback", "primitive/cube", "primitive/sphere", "primitive/plane"}) {
		id, found := mesh_table_find(&g_fake.meshes, name)
		testing.expectf(t, found, "expected %v in the mesh table", name)
		testing.expect_value(t, id, u32(want))
		testing.expect_value(t, fake_mesh_name(id), name)
	}
	again := fake_step_with(&s, fake_load("C", "mesh/a", "mesh/b"))
	for line in again {
		testing.expectf(t, mesh_slot(line.id) >= len(Primitive), "%v took a primitive slot", line)
	}
}

@(test)
test_unloads_release_every_roc_block_by_shutdown :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	long_name := "a pack name longer than twenty-three bytes"
	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load(long_name, "mesh/a")})
	fake_step_with(&s, fake_unload(long_name), fake_unload(long_name))
	fake_seam_shutdown(&s)

	testing.expect_value(t, roc_heap_counters().live, 0)
}

@(test)
test_a_name_that_found_the_table_full_loads_after_an_unload_frees_a_slot :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	g_fake.meshes.count = SMALL_MESHES - 1

	a := fake_step_with(&s, fake_load("A", "mesh/a"))[0].id
	testing.expect_value(t, mesh_slot(a), SMALL_MESHES - 1)
	testing.expect_value(t, fake_step_with(&s, fake_load("B", "mesh/b"))[0].id, 0)
	testing.expect_value(t, fake_step_with(&s, fake_load("C", "mesh/b"))[0].id, 0)
	testing.expect_value(t, len(g_fake.packs.logged_full), 1)

	fake_step_with(&s, fake_unload("A"))
	b := fake_step_with(&s, fake_load("D", "mesh/b"))[0].id
	testing.expect_value(t, mesh_slot(b), SMALL_MESHES - 1)
	testing.expect_value(t, fake_mesh_name(b), "mesh/b")
}

@(test)
test_a_sky_name_in_a_load_gets_a_sky_id :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "sky/clear", "mesh/a")})
	defer fake_seam_shutdown(&s)

	sky := g_fake.loaded_manifest[0].id
	testing.expect(t, sky != 0)
	testing.expect_value(t, fake_sky_name(sky), "sky/clear")
	testing.expect_value(t, g_fake.loaded_manifest[1].id, len(Primitive))
}

@(test)
test_a_stale_sky_id_draws_no_sky :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "sky/clear")})
	defer fake_seam_shutdown(&s)
	old := g_fake.loaded_manifest[0].id

	fake_step_with(&s, fake_unload("A"))
	fresh := fake_step_with(&s, fake_load("B", "sky/clear"))[0].id

	testing.expect_value(t, sky_slot(fresh), sky_slot(old))
	testing.expect(t, fresh != old)
	testing.expect_value(t, fake_sky_name(old), "")
	testing.expect_value(t, fake_sky_name(fresh), "sky/clear")
	testing.expect_value(t, len(g_fake.skies.logged), 1)
}

@(test)
test_a_sky_with_a_missing_face_logs_and_gets_id_0 :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "sky/torn", "sky/nope")})
	defer fake_seam_shutdown(&s)

	testing.expect(t, slice.equal(g_fake.loaded_manifest, []Manifest_Line{{"sky/torn", 0}, {"sky/nope", 0}}))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 2)
	testing.expect_value(t, g_fake.skies.count, 1)
}

@(test)
test_a_sky_in_two_packs_keeps_one_id_until_its_last_pack_unloads :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "sky/clear")})
	defer fake_seam_shutdown(&s)
	in_a := g_fake.loaded_manifest[0].id

	testing.expect_value(t, fake_step_with(&s, fake_load("B", "sky/clear", "sky/clear"))[1].id, in_a)
	fake_step_with(&s, fake_unload("A"))
	testing.expect_value(t, fake_sky_name(in_a), "sky/clear")

	fake_step_with(&s, fake_unload("B"))
	testing.expect_value(t, fake_sky_name(in_a), "")
}

@(test)
test_a_sky_that_found_the_table_full_gets_id_0_and_logs_once :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	g_fake.skies.count = SMALL_SKIES

	testing.expect_value(t, fake_step_with(&s, fake_load("A", "sky/clear"))[0].id, 0)
	testing.expect_value(t, fake_step_with(&s, fake_load("B", "sky/clear"))[0].id, 0)
	testing.expect_value(t, len(g_fake.packs.logged_full), 1)
}

@(test)
test_an_image_name_in_a_load_gets_an_image_id_and_its_size :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "image/coin", "mesh/a", "sky/clear")})
	defer fake_seam_shutdown(&s)

	id := g_fake.loaded_manifest[0].id
	testing.expect(t, id != 0)
	testing.expect_value(t, fake_image_name(id), "image/coin")
	testing.expect_value(t, g_fake.loaded_sizes[0], Manifest_Size{w = 3, h = 2})
	testing.expect_value(t, g_fake.loaded_sizes[1], Manifest_Size{})
	testing.expect_value(t, g_fake.loaded_sizes[2], Manifest_Size{})
}

@(test)
test_an_unload_frees_the_image_slot_and_a_stale_id_finds_no_image :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "image/coin")})
	defer fake_seam_shutdown(&s)
	old := g_fake.loaded_manifest[0].id

	fake_step_with(&s, fake_unload("A"))
	testing.expect_value(t, g_fake.images.free_count, 1)
	testing.expect_value(t, fake_image_name(old), "")

	fresh := fake_step_with(&s, fake_load("B", "image/coin"))[0].id
	testing.expect_value(t, image_slot(fresh), image_slot(old))
	testing.expect(t, fresh != old)
	testing.expect_value(t, fake_image_name(fresh), "image/coin")
	testing.expect_value(t, g_fake.loaded_sizes[0], Manifest_Size{w = 3, h = 2})
}

@(test)
test_an_image_that_does_not_load_logs_and_gets_id_0_and_size_0 :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "image/broken", "image/nope")})
	defer fake_seam_shutdown(&s)

	testing.expect(t, slice.equal(g_fake.loaded_manifest, []Manifest_Line{{"image/broken", 0}, {"image/nope", 0}}))
	testing.expect(t, slice.equal(g_fake.loaded_sizes, []Manifest_Size{{}, {}}))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 2)
	testing.expect_value(t, g_fake.images.count, 1)
}

@(test)
test_an_image_that_found_the_table_full_gets_id_0_and_logs_once :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	g_fake.images.count = SMALL_IMAGES

	testing.expect_value(t, fake_step_with(&s, fake_load("A", "image/coin"))[0].id, 0)
	testing.expect_value(t, fake_step_with(&s, fake_load("B", "image/coin"))[0].id, 0)
	testing.expect_value(t, len(g_fake.packs.logged_full), 1)
}

@(test)
test_a_sound_name_in_a_load_gets_a_sound_id :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "sound/blip", "mesh/a")})
	defer fake_seam_shutdown(&s)

	id := g_fake.loaded_manifest[0].id
	testing.expect(t, id != 0)
	testing.expect_value(t, fake_sound_name(id), "sound/blip")
	sound, _ := sound_resolve(&g_fake.audio.sounds, id)
	testing.expect_value(t, sound.channels, 1)
	testing.expect_value(t, sound.frames, 3)
	testing.expect_value(t, g_fake.loaded_manifest[1].id, len(Primitive))
}

@(test)
test_a_missing_or_broken_sound_gets_id_0_and_logs_once :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "sound/nope", "sound/broken")})
	defer fake_seam_shutdown(&s)

	testing.expect(t, slice.equal(g_fake.loaded_manifest, []Manifest_Line{{"sound/nope", 0}, {"sound/broken", 0}}))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 2)

	again := fake_step_with(&s, fake_load("B", "sound/broken", "sound/nope"))
	testing.expect(t, slice.equal(again, []Manifest_Line{{"sound/broken", 0}, {"sound/nope", 0}}))
	testing.expect_value(t, len(g_fake.packs.logged_assets), 2)
	testing.expect_value(t, g_fake.audio.sounds.count, 1)
}

// The decoder reads a file by its bytes, so a stereo wav named hum.ogg shows
// which of the two files loaded.
@(test)
test_a_shared_sound_stem_loads_the_first_file_in_sorted_order_and_logs_once :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["sound/hum.wav"] = wav_make(1, {0, 0})
	files["sound/hum.ogg"] = wav_make(2, {0, 0, 0, 0})
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "sound/hum")})
	defer fake_seam_shutdown(&s)

	testing.expect(t, slice.equal(g_fake.assets, []string{"sound/hum"}))
	testing.expect_value(t, len(g_fake.packs.logged_stems), 1)
	sound, ok := sound_resolve(&g_fake.audio.sounds, g_fake.loaded_manifest[0].id)
	testing.expect(t, ok)
	testing.expect_value(t, sound.channels, 2)
}

@(test)
test_a_sound_in_two_packs_keeps_one_id_until_its_last_pack_unloads :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "sound/blip")})
	defer fake_seam_shutdown(&s)
	in_a := g_fake.loaded_manifest[0].id

	testing.expect_value(t, fake_step_with(&s, fake_load("B", "sound/blip", "sound/blip"))[1].id, in_a)
	fake_step_with(&s, fake_unload("A"))
	testing.expect_value(t, fake_sound_name(in_a), "sound/blip")

	fake_step_with(&s, fake_unload("B"))
	testing.expect_value(t, fake_sound_name(in_a), "")
	testing.expect_value(t, g_fake.audio.sounds.free_count, 1)
}

@(test)
test_a_stale_sound_id_resolves_to_nothing_and_logs_once :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("A", "sound/blip")})
	defer fake_seam_shutdown(&s)
	old := g_fake.loaded_manifest[0].id

	fake_step_with(&s, fake_unload("A"))
	fresh := fake_step_with(&s, fake_load("B", "sound/blip"))[0].id

	testing.expect_value(t, sound_slot(fresh), sound_slot(old))
	testing.expect(t, fresh != old)
	testing.expect_value(t, fake_sound_name(old), "")
	testing.expect_value(t, fake_sound_name(old), "")
	testing.expect_value(t, fake_sound_name(fresh), "sound/blip")
	testing.expect_value(t, len(g_fake.audio.sounds.logged), 1)
}

@(test)
test_a_sound_that_found_the_table_full_gets_id_0_and_logs_once :: proc(t: ^testing.T) {
	dir := fake_assets_dir(t)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir)
	defer fake_seam_shutdown(&s)
	g_fake.audio.sounds.count = SMALL_SOUNDS

	testing.expect_value(t, fake_step_with(&s, fake_load("A", "sound/blip"))[0].id, 0)
	testing.expect_value(t, fake_step_with(&s, fake_load("B", "sound/blip"))[0].id, 0)
	testing.expect_value(t, len(g_fake.packs.logged_full), 1)
}

@(test)
test_manifest_content_carries_prefab_nodes :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["prefabs/yard.json"] = transmute([]byte)string(`{"rocco_prefab": 1, "nodes": [
	  {"id": "000000000000000a", "name": "a", "pos": [1, 2, 3], "group": {}, "children": [
	    {"id": "000000000000000b", "name": "b", "tags": ["lit"], "properties": [{"name": "glow", "f32": 2}],
	     "rot": [0, 0.6, 0, 0.8], "scale": [2, 2, 2], "draw": {"mesh": "primitive/cube"}}
	  ]}
	]}`)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("start", "prefab/yard")})
	defer fake_seam_shutdown(&s)

	testing.expect(t, slice.equal(g_fake.loaded_contents, []Manifest_Content_Tag{.Prefab, .Plain}))
	nodes := g_fake.loaded_prefabs[0]
	if !testing.expect_value(t, len(nodes), 2) {
		return
	}
	a, b := nodes[0], nodes[1]
	testing.expect(t, slice.equal(a.path, []u64{0xa}))
	testing.expect_value(t, a.name, "a")
	testing.expect_value(t, a.kind, Prefab_Kind_Tag.Group)
	testing.expect_value(t, a.pos, Vec3{1, 2, 3})
	testing.expect_value(t, a.rot, Quat{x = 0, y = 0, z = 0, w = 1})
	testing.expect_value(t, a.scale, Vec3{1, 1, 1})
	testing.expect(t, slice.equal(b.path, []u64{0xa, 0xb}))
	testing.expect_value(t, b.name, "b")
	testing.expect_value(t, b.kind, Prefab_Kind_Tag.Draw)
	testing.expect_value(t, b.asset, "primitive/cube")
	testing.expect(t, slice.equal(b.tags, []string{"lit"}))
	testing.expect(t, slice.equal(b.properties, []string{"glow"}))
	testing.expect_value(t, b.rot, Quat{x = 0, y = 0.6, z = 0, w = 0.8})
	testing.expect_value(t, b.scale, Vec3{2, 2, 2})
	testing.expect(t, g_fake.loaded_prefabs[1] == nil)
}

@(test)
test_manifest_content_carries_every_prefab_kind_and_property :: proc(t: ^testing.T) {
	files := make(map[string][]byte, context.temp_allocator)
	files["prefabs/each.json"] = transmute([]byte)string(`{"rocco_prefab": 1, "nodes": [
	  {"id": "0000000000000001", "name": "Well", "properties": [
	    {"name": "open", "bool": true}, {"name": "count", "i64": -9007199254740993}, {"name": "depth", "f32": 2.5},
	    {"name": "label", "str": "a label longer than twenty-three bytes"}, {"name": "offset", "vec3": [1, 2, 3]},
	    {"name": "paint", "rgba": [0.1, 0.2, 0.3, 0.4]}, {"name": "ground", "asset": "heightfield/world"}],
	   "draw": {"mesh": "primitive/cube", "tint": [0.5, 0.6, 0.7], "glow": [0.1, 0, 0.2], "casts_shadow": false}},
	  {"id": "0000000000000002", "name": "Sky", "light": {"ambient": [0.2, 0.3, 0.4]}},
	  {"id": "0000000000000003", "name": "Sun", "light": {"directional": {"dir": [0, -1, 0], "color": [3, 2, 1], "shadow": true}}},
	  {"id": "0000000000000004", "name": "Lamp", "pos": [4, 5, 6], "light": {"point": {"color": [2, 1, 0.5], "range": 6}}},
	  {"id": "0000000000000005", "name": "Wall", "collider": {"box": [1, 2, 0.25]}},
	  {"id": "0000000000000006", "name": "Ball", "collider": {"sphere": 0.75}},
	  {"id": "0000000000000007", "name": "Post", "collider": {"capsule": {"radius": 0.5, "half_height": 1.5}}},
	  {"id": "0000000000000008", "name": "Hum", "speaker": {"sound": "sound/hum", "gain": 0.5, "pitch": 1.25, "range": 8, "repeat": "loop"}},
	  {"id": "0000000000000009", "name": "Chime", "speaker": {"sound": "sound/chime", "gain": 1, "pitch": 1, "range": 4, "repeat": "once"}},
	  {"id": "000000000000000a", "name": "Tree", "prefab": "prefab/tree", "scale": [1, 1.4, 1]},
	  {"id": "000000000000000b", "name": "Jar spot", "marker": {}}
	]}`)
	dir := temp_assets_dir(t, files)
	defer os.remove_all(dir)
	roc_heap_test_begin()
	defer roc_heap_test_end()

	s: Seam
	fake_seam_init(&s, assets_dir = dir, init_commands = {fake_load("start", "prefab/each")})
	nodes := g_fake.loaded_prefabs[0]
	fake_seam_shutdown(&s)
	testing.expect_value(t, roc_heap_counters().live, 0)
	if !testing.expect_value(t, len(nodes), 11) {
		return
	}

	well := nodes[0]
	testing.expect_value(t, well.kind, Prefab_Kind_Tag.Draw)
	testing.expect_value(t, well.asset, "primitive/cube")
	draw := well.kind_value.payload.draw
	testing.expect_value(t, draw.tint, Rgb{r = 0.5, g = 0.6, b = 0.7})
	testing.expect_value(t, draw.glow, Rgb{r = 0.1, g = 0, b = 0.2})
	testing.expect_value(t, draw.casts_shadow, false)
	testing.expect(t, slice.equal(well.properties, []string{"open", "count", "depth", "label", "offset", "paint", "ground"}))
	if testing.expect_value(t, len(well.values), 7) {
		v := well.values
		testing.expect_value(t, v[0].value.tag, Prefab_Property_Entry_Tag.Bool)
		testing.expect_value(t, v[0].value.payload.bool, true)
		testing.expect_value(t, v[1].value.tag, Prefab_Property_Entry_Tag.I64)
		testing.expect_value(t, v[1].value.payload.i64, -9007199254740993)
		testing.expect_value(t, v[2].value.tag, Prefab_Property_Entry_Tag.F32)
		testing.expect_value(t, v[2].value.payload.f32, 2.5)
		testing.expect_value(t, v[3].value.tag, Prefab_Property_Entry_Tag.Str)
		testing.expect_value(t, v[3].text, "a label longer than twenty-three bytes")
		testing.expect_value(t, v[4].value.tag, Prefab_Property_Entry_Tag.Vec3)
		testing.expect_value(t, v[4].value.payload.vec3, Vec3{1, 2, 3})
		testing.expect_value(t, v[5].value.tag, Prefab_Property_Entry_Tag.Rgba)
		testing.expect_value(t, v[5].value.payload.rgba, Rgba{r = 0.1, g = 0.2, b = 0.3, a = 0.4})
		testing.expect_value(t, v[6].value.tag, Prefab_Property_Entry_Tag.Asset)
		testing.expect_value(t, v[6].text, "heightfield/world")
	}

	sky := nodes[1].kind_value
	testing.expect_value(t, sky.tag, Prefab_Kind_Tag.Light)
	testing.expect_value(t, sky.payload.light.tag, Prefab_Light_Tag.Ambient)
	testing.expect_value(t, sky.payload.light.payload.ambient, Rgb{r = 0.2, g = 0.3, b = 0.4})

	sun := nodes[2].kind_value.payload.light
	testing.expect_value(t, sun.tag, Prefab_Light_Tag.Directional)
	testing.expect_value(t, sun.payload.directional.dir, Vec3{0, -1, 0})
	testing.expect_value(t, sun.payload.directional.color, Rgb{r = 3, g = 2, b = 1})
	testing.expect_value(t, sun.payload.directional.shadow, true)

	lamp := nodes[3]
	point := lamp.kind_value.payload.light
	testing.expect_value(t, point.tag, Prefab_Light_Tag.Point)
	testing.expect_value(t, point.payload.point.color, Rgb{r = 2, g = 1, b = 0.5})
	testing.expect_value(t, point.payload.point.range, 6)
	testing.expect_value(t, point.payload.point.pos, Vec3{})
	testing.expect_value(t, lamp.pos, Vec3{4, 5, 6})

	wall := nodes[4].kind_value
	testing.expect_value(t, wall.tag, Prefab_Kind_Tag.Collider)
	testing.expect_value(t, wall.payload.collider.tag, Collider_Shape_Tag.Box)
	testing.expect_value(t, wall.payload.collider.payload.box, Vec3{1, 2, 0.25})
	ball := nodes[5].kind_value.payload.collider
	testing.expect_value(t, ball.tag, Collider_Shape_Tag.Sphere)
	testing.expect_value(t, ball.payload.sphere, 0.75)
	post := nodes[6].kind_value.payload.collider
	testing.expect_value(t, post.tag, Collider_Shape_Tag.Capsule)
	testing.expect_value(t, post.payload.capsule.radius, 0.5)
	testing.expect_value(t, post.payload.capsule.half_height, 1.5)

	hum := nodes[7]
	testing.expect_value(t, hum.kind, Prefab_Kind_Tag.Speaker)
	testing.expect_value(t, hum.asset, "sound/hum")
	testing.expect_value(t, hum.kind_value.payload.speaker.gain, 0.5)
	testing.expect_value(t, hum.kind_value.payload.speaker.pitch, 1.25)
	testing.expect_value(t, hum.kind_value.payload.speaker.range, 8)
	testing.expect_value(t, hum.kind_value.payload.speaker.repeat, Roc_Loaded_Arg2_Content_Prefab_Kind_Speaker_Repeat.Loop)
	chime := nodes[8]
	testing.expect_value(t, chime.asset, "sound/chime")
	testing.expect_value(t, chime.kind_value.payload.speaker.gain, 1)
	testing.expect_value(t, chime.kind_value.payload.speaker.pitch, 1)
	testing.expect_value(t, chime.kind_value.payload.speaker.range, 4)
	testing.expect_value(t, chime.kind_value.payload.speaker.repeat, Roc_Loaded_Arg2_Content_Prefab_Kind_Speaker_Repeat.Once)

	tree := nodes[9]
	testing.expect_value(t, tree.kind, Prefab_Kind_Tag.Prefab)
	testing.expect_value(t, tree.asset, "prefab/tree")
	testing.expect_value(t, tree.scale, Vec3{1, 1.4, 1})

	testing.expect_value(t, nodes[10].kind, Prefab_Kind_Tag.Marker)
	testing.expect_value(t, nodes[10].name, "Jar spot")
}
