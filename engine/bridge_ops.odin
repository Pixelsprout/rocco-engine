package engine

import sapp "../sokol-odin/sokol/app"
import "core:encoding/base64"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "system"

// A Driver reads this from hello. Raise it when a reply changes shape.
// 2: results gained ports, for the tell op.
// 4: step takes a pointer, results gained ui, and Box configs gained id and overflow.
// 5: the scene reply gained clear.
// 6: each Draw in scene gained glow.
// 7: hello takes and echoes devices, and the inject op feeds the real devices.
// 8: the scene reply names the UI rectangle Panel, not Box.
// 9: each Panel config in scene gained image.
// 10: the scene reply moved sky and clear into environment.
// 11: hello gained web.
// 12: the scene reply gained the Prefab Node, as the game sent it.
// 13: the step reply gained loaded.
// 14: step takes text and paste, inject takes them as events, and commands
// gained Copy.
// 15: the ui in the scene reply gained corner, and SavePrefab gained name.
// 16: commands gained SaveValue, RemoveValue, Restart and CheckFolder.
// 17: commands gained MakeProject.
// 18: the scene reply gained small_scenes, the image SmallScene and drawn.
// 19: step takes choice, and commands gained ChooseFolder.
// 20: the close op, and the scene reply gained holds_close.
// 21: the results in the scene reply gained draw_rays.
// 22: SavePrefab has edits, and each one names a node of any kind.
// 23: SavePrefab gained AddNode, DeleteNode and MoveNode.
// 24: no request or reply changed. The Manifest that loaded gets gained bounds.
// 25: the stats reply gained imports.
// 26: hello takes a name and a role, and its reply gained name, role, driver,
// pid and capabilities. Observers, and the hear op.
// 27: the SetFields of SavePrefab gained fields and properties.
// 28: the play and pause ops, and hello gained playing.
// 29: hello takes and echoes ends_with_driver.
// 30: step takes link, and its reply has link when something came over the Link.
// Commands gained OpenLink and TellBytes, and the results port_bytes.
BRIDGE_PROTOCOL :: 30
BRIDGE_NOT_YET :: "not yet"
// WebGPU maps the read-back buffer after the Frame, so the web holds the
// screenshot reply and the Relay writes the file.
BRIDGE_SCREENSHOT_LATER :: ODIN_OS == .Freestanding

// ask and listen are kept for Ports (ADR 0009).
@(rodata)
BRIDGE_OPS := [?]Bridge_Op_Entry {
	{"hello", bridge_op_hello, .Reads},
	{"quit", bridge_op_quit, .Drives},
	{"step", bridge_op_step, .Drives},
	{"play", bridge_op_play, .Drives},
	{"pause", bridge_op_pause, .Drives},
	{"scene", bridge_op_scene, .Reads},
	{"stats", bridge_op_stats, .Reads},
	{"hear", bridge_op_hear, .Reads},
	{"screenshot", bridge_op_screenshot, .Reads},
	{"tell", bridge_op_tell, .Drives},
	{"inject", bridge_op_inject, .Drives},
	{"close", bridge_op_close, .Drives},
	{"ask", bridge_op_not_yet, .Drives},
	{"listen", bridge_op_not_yet, .Drives},
}

// One event of the inject op. sokol has no event that holds a whole text, and
// its paste event does not hold the pasted text.
Bridge_Event :: union {
	sapp.Event,
	Bridge_Typed,
	Bridge_Pasted,
}

Bridge_Typed :: distinct string
Bridge_Pasted :: distinct string

// The fields that a process sends in hello.
Bridge_Hello :: struct {
	name:             string,
	role:             Bridge_Role,
	devices:          bool,
	ends_with_driver: bool,
}

// Writes its reply fields with bridge_reply_field, or returns an error.
// bridge_reply_op writes the ok and closes the object.
Bridge_Op :: #type proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string)

// An Observer can send only the ops that read the run.
Bridge_Op_Kind :: enum {
	Drives,
	Reads,
}

Bridge_Op_Entry :: struct {
	name: string,
	op:   Bridge_Op,
	kind: Bridge_Op_Kind,
}

// The Bridge_Handler for the transport. ctx is the ^State.
bridge_handle :: proc(ctx: rawptr, peer: ^Bridge_Peer, line: string, reply: ^strings.Builder) -> Bridge_Next {
	s := (^State)(ctx)
	request, name, problem := bridge_read_request(line)
	// A process that names no role drives, so a Driver from before Observers
	// works unchanged. It waits for the Driver before it to leave.
	names_role := name == "hello" && "role" in request
	if peer.role == .Undecided && !names_role && !bridge_transport_claim(&s.bridge.transport, peer) {
		return .Wait
	}
	if problem != "" {
		bridge_reply_error(reply, problem)
		return .Read
	}
	for entry in BRIDGE_OPS {
		if entry.name != name {
			continue
		}
		if peer.role == .Observer && entry.kind == .Drives {
			bridge_reply_error(reply, fmt.tprintf("an Observer cannot send %q", name))
			return .Read
		}
		return bridge_reply_op(s, peer, request, reply, entry.op)
	}
	bridge_reply_error(reply, fmt.tprintf("unknown op %q", name))
	return .Read
}

@(private = "file")
bridge_read_request :: proc(line: string) -> (request: json.Object, op, problem: string) {
	value, parse_err := json.parse_string(line, spec = .JSON, parse_integers = true, allocator = context.temp_allocator)
	if parse_err != nil {
		return nil, "", fmt.tprintf("the request is not JSON: %v", parse_err)
	}
	is_object, has_op: bool
	request, is_object = value.(json.Object)
	if !is_object {
		return nil, "", "the request is not a JSON object"
	}
	op, has_op = request["op"].(json.String)
	if !has_op {
		return request, "", `the request has no "op" string`
	}
	return request, op, ""
}

// Every op's reply is ok and its fields, or the error that it returns.
bridge_reply_op :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder, op: Bridge_Op) -> Bridge_Next {
	strings.write_string(reply, `{"ok":true`)
	next, error := op(s, peer, request, reply)
	if error != "" {
		bridge_reply_error(reply, error)
	} else {
		strings.write_byte(reply, '}')
	}
	return next
}

// Each field is for the process that sends it. An absent role keeps the one it
// has, and any other absent field sets the default again.
bridge_op_hello :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	t := &s.bridge.transport
	hello: Bridge_Hello
	hello, error = bridge_read_hello(request, peer.role)
	if error == "" {
		error = bridge_take_role(t, peer, hello.role)
	}
	if error != "" {
		return .Read, error
	}
	bridge_name_set(&peer.name, hello.name)
	bridge_session_sync(&s.bridge)
	if peer.role == .Driver {
		s.bridge.devices = hello.devices
		s.bridge.devices_driver = t.drivers
		peer.ends_run = hello.ends_with_driver
	}
	bridge_reply_field(reply, "protocol", BRIDGE_PROTOCOL)
	bridge_reply_field(reply, "step_hz", s.launch.step_hz)
	bridge_reply_field(reply, "steps", s.steps)
	bridge_reply_field(reply, "playing", bridge_playing(&s.bridge))
	bridge_reply_field(reply, "headless", s.mode == .Headless)
	bridge_reply_field(reply, "devices", hello.devices if peer.role == .Driver else bridge_devices_on(&s.bridge))
	driver := bridge_transport_driver(t)
	bridge_reply_field(reply, "ends_with_driver", driver != nil && driver.ends_run)
	bridge_reply_field(reply, "web", ODIN_OS == .Freestanding)
	bridge_reply_field(reply, "name", bridge_name_string(&peer.name))
	bridge_reply_field(reply, "role", "observer" if peer.role == .Observer else "driver")
	bridge_write_driver(reply, t)
	bridge_reply_field(reply, "pid", system.process_id())
	bridge_reply_field(reply, "capabilities", bridge_capabilities(s.mode))
	return .Read, ""
}

// role is the one that the connection has, for a hello that names none.
@(private = "file")
bridge_read_hello :: proc(request: json.Object, role: Bridge_Role) -> (hello: Bridge_Hello, error: string) {
	hello = {name = BRIDGE_UNNAMED, role = role}
	hello.devices, error = bridge_read_flag(request, "devices")
	if error == "" {
		hello.ends_with_driver, error = bridge_read_flag(request, "ends_with_driver")
	}
	if error != "" {
		return
	}
	if value, has_name := request["name"]; has_name {
		name, is_string := value.(json.String)
		if !is_string || name == "" || len(name) > BRIDGE_NAME_MAX {
			return hello, fmt.tprintf(`"name" must be a string of 1 to %v bytes`, BRIDGE_NAME_MAX)
		}
		hello.name = name
	}
	if value, has_role := request["role"]; has_role {
		hello.role, error = bridge_read_role(value)
	}
	if error == "" && hello.role == .Observer && hello.devices {
		error = "an Observer cannot turn devices on"
	}
	if error == "" && hello.role == .Observer && hello.ends_with_driver {
		error = "an Observer cannot end the run when it leaves"
	}
	when ODIN_OS == .Freestanding {
		if error == "" && hello.ends_with_driver {
			error = "a web run cannot see its Driver leave"
		}
	}
	return
}

// False when the request leaves the field out.
@(private = "file")
bridge_read_flag :: proc(request: json.Object, key: string) -> (on: bool, error: string) {
	value, has_value := request[key]
	if !has_value {
		return false, ""
	}
	is_bool: bool
	on, is_bool = value.(json.Boolean)
	if !is_bool {
		return false, fmt.tprintf(`"%v" must be true or false`, key)
	}
	return on, ""
}

@(private = "file")
bridge_take_role :: proc(t: ^Bridge_Transport, peer: ^Bridge_Peer, role: Bridge_Role) -> (error: string) {
	if role == peer.role {
		return ""
	}
	if peer.role != .Undecided {
		return "a connection keeps its first role"
	}
	if role == .Driver {
		if !bridge_transport_claim(t, peer) {
			return fmt.tprintf("%q drives this run", bridge_name_string(&bridge_transport_driver(t).name))
		}
		return ""
	}
	when ODIN_OS == .Freestanding {
		return "a web run has no Observers"
	} else {
		peer.role = role
		return ""
	}
}

@(private = "file")
bridge_read_role :: proc(value: json.Value) -> (role: Bridge_Role, error: string) {
	text, _ := value.(json.String)
	switch text {
	case "driver": return .Driver, ""
	case "observer": return .Observer, ""
	}
	return .Undecided, `"role" must be "driver" or "observer"`
}

// Writes ,"driver": and the Driver's name, or null while no process drives.
bridge_write_driver :: proc(reply: ^strings.Builder, t: ^Bridge_Transport) {
	if driver := bridge_transport_driver(t); driver != nil {
		bridge_reply_field(reply, "driver", bridge_name_string(&driver.name))
	} else {
		strings.write_string(reply, `,"driver":null`)
	}
}

// What a run can do beyond the ops that every run has. A Headless run draws
// nothing to screenshot and has no Real clock. A page takes one Driver, from its
// Relay, and has no window to close.
@(private = "file")
bridge_capabilities :: proc(mode: Run_Mode) -> []string {
	names := make([dynamic]string, context.temp_allocator)
	when ODIN_OS != .Freestanding {
		append(&names, "observers", "hear", "close")
	}
	if mode != .Headless {
		append(&names, "screenshot")
		when ODIN_OS != .Freestanding {
			append(&names, "play")
		}
	}
	return names[:]
}

// The host ends the run after the reply, as Quit does. Lines after quit are
// not answered.
bridge_op_quit :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	s.bridge.quit = true
	return .Stop, ""
}

// Owes the steps and holds the reply. bridge_step_taken sends it after the
// last step. A bad field fails the request before any step runs.
bridge_op_step :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	if bridge_playing(&s.bridge) {
		return .Read, "the run plays, so pause it before a step"
	}
	n := i64(1)
	if value, has_n := request["n"]; has_n {
		count, is_integer := value.(json.Integer)
		if !is_integer || count < 1 {
			return .Read, `"n" must be a whole number of 1 or more`
		}
		n = count
	}
	held, tap: #sparse[sapp.Keycode]bool
	mouse: [2]f32
	gamepads: [GAMEPAD_SLOTS]Bridge_Gamepad
	pointer: Bridge_Pointer
	text, paste: string
	held, error = bridge_read_keys(request, "held")
	if error == "" {
		tap, error = bridge_read_keys(request, "tap")
	}
	if error == "" {
		mouse, error = bridge_read_mouse(request)
	}
	if error == "" {
		gamepads, error = bridge_read_gamepads(request)
	}
	if error == "" {
		pointer, error = bridge_read_pointer(request)
	}
	if error == "" && "text" in request {
		text, error = bridge_read_typed(request)
	}
	if error == "" && "paste" in request {
		paste, error = bridge_read_text(request, "paste")
	}
	choice: Folder_Choice
	has_choice := "choice" in request
	if error == "" && has_choice {
		choice, error = bridge_read_choice(request)
		if error == "" && s.seam.dialog.state != .Asked {
			error = "no folder dialog is open"
		}
	}
	from_link: Link_Delivery
	link_field, has_link := request["link"]
	if error == "" && has_link {
		ok: bool
		from_link, ok = bridge_link_read(link_field)
		if !ok { error = BRIDGE_LINK_SHAPE }
	}
	// Last, because it changes the Link.
	if error == "" && has_link && !link_drive(&s.seam.link, from_link) {
		error = "the Link of this run has a Runner already"
	}
	if error != "" {
		return .Read, error
	}

	if bridge_clock(&s.bridge) == .Stopped {
		bridge_drop_pause(&s.bridge, &s.input)
	}
	if has_choice {
		folder_dialog_settle(&s.seam.dialog, choice)
	}
	s.bridge.held = held
	s.bridge.tap = tap
	s.bridge.mouse = mouse
	s.bridge.gamepads = gamepads
	s.bridge.pointer = pointer
	text_drop(&s.bridge.text)
	bridge_type(&s.bridge.text, text)
	text_on_paste(&s.bridge.text, paste)
	s.bridge.owed_steps = int(n)
	// A playing run leaves a part of a step there.
	s.clock.accumulator = 0
	return .Hold, ""
}

// Puts the run on the Real clock, with the real devices as its only Input.
bridge_op_play :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	when ODIN_OS == .Freestanding {
		return .Read, "a web run cannot play on the Real clock"
	} else {
		if s.mode == .Headless {
			return .Read, "a Headless run has no Real clock"
		}
		b := &s.bridge
		if !bridge_playing(b) {
			if bridge_clock(b) == .Stopped {
				bridge_drop_pause(b, &s.input)
			}
			bridge_drop_step(b)
			b.clock = .Playing
			b.clock_driver = b.transport.drivers
			s.clock.accumulator = 0
		}
		bridge_reply_field(reply, "steps", s.steps)
		return .Read, ""
	}
}

// A run that never got play stays in Lockstep, and keeps its rule for the real
// devices.
bridge_op_pause :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	if bridge_playing(&s.bridge) {
		s.bridge.clock = .Stopped
	}
	bridge_reply_field(reply, "steps", s.steps)
	return .Read, ""
}

// Ends the Input of the last step op, and forgets what its steps gave.
@(private = "file")
bridge_drop_step :: proc(b: ^Bridge) {
	b.held, b.tap, b.mouse = {}, {}, {}
	b.gamepads = {}
	b.pointer = {}
	text_drop(&b.text)
	strings.builder_reset(&b.commands)
	strings.builder_reset(&b.link)
	strings.builder_reset(&b.loaded)
}

// The step op's held reply, which bridge_step_taken sends after the last
// step. alloc has the fields of the last step's alloc line.
bridge_step_reply :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	bridge_reply_field(reply, "steps", s.steps)
	strings.write_string(reply, `,"commands":[`)
	strings.write_string(reply, strings.to_string(s.bridge.commands))
	strings.write_string(reply, `],"loaded":[`)
	strings.write_string(reply, strings.to_string(s.bridge.loaded))
	strings.write_byte(reply, ']')
	if strings.builder_len(s.bridge.link) > 0 {
		strings.write_string(reply, `,"link":[`)
		strings.write_string(reply, strings.to_string(s.bridge.link))
		strings.write_byte(reply, ']')
	}
	strings.write_string(reply, `,"alloc":{`)
	alloc_report_write(reply, s.bridge.alloc, `"%v":%v`, ",")
	strings.write_byte(reply, '}')
	return .Read, ""
}

// The Scene that a paused window shows, and the QueryResults that the next
// step gets.
bridge_op_scene :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	bridge_reply_field(reply, "steps", s.steps)
	strings.write_string(reply, `,"scene":`)
	json_write_scene(reply, &s.seam.curr)
	strings.write_string(reply, `,"results":`)
	json_write_query_results(reply, &s.seam.results)
	return .Read, ""
}

// The event lines start with the next step. The Driver reads its Commands in
// the step reply, and lines between its replies would break it.
bridge_op_hear :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	if peer.role != .Observer {
		return .Read, "only an Observer can hear a run"
	}
	bridge_transport_start_hearing(&s.bridge.transport, peer)
	return .Read, ""
}

// Saves the target that the last Frame drew. A bad path fails the request,
// and the run goes on.
bridge_op_screenshot :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	path, has_path := request["path"].(json.String)
	if !has_path || path == "" {
		return .Read, `"path" must be a file path`
	}
	if s.mode == .Headless {
		return .Read, "a Headless run draws no image to screenshot"
	}
	when BRIDGE_SCREENSHOT_LATER {
		if error = platform_read_target_later(s.renderer.target.color.image, s.renderer.target.size, bridge_screenshot_on_read, s); error != "" {
			return .Read, error
		}
		return bridge_screenshot_hold(s, path), ""
	} else {
		size: [2]i32
		size, error = screenshot_save(&s.renderer, path)
		if error != "" {
			return .Read, error
		}
		bridge_screenshot_fields(reply, path, size, sapp.dpi_scale())
		return .Read, ""
	}
}

bridge_screenshot_fields :: proc(reply: ^strings.Builder, path: string, size: [2]i32, dpi: f32) {
	bridge_reply_field(reply, "path", path)
	bridge_reply_field(reply, "physical", size)
	bridge_reply_field(reply, "logical", screenshot_logical_size(size, dpi))
}

// Keeps the path for bridge_screenshot_read, which sends the reply.
bridge_screenshot_hold :: proc(s: ^State, path: string) -> Bridge_Next {
	strings.builder_reset(&s.bridge.shot_path)
	strings.write_string(&s.bridge.shot_path, path)
	return .Hold
}

// Sends the held screenshot reply. The page cannot write a file, so the PNG
// goes in base64 and the Relay writes it to path.
bridge_screenshot_read :: proc(s: ^State, rgba: []byte, size: [2]i32, error: string) {
	reply := strings.builder_make(context.temp_allocator)
	if error != "" {
		bridge_reply_error(&reply, error)
	} else {
		png := screenshot_png(size, rgba)
		strings.write_string(&reply, `{"ok":true`)
		bridge_screenshot_fields(&reply, strings.to_string(s.bridge.shot_path), size, s.window.dpi)
		strings.write_string(&reply, `,"png":"`)
		base64.encode_into(strings.to_writer(&reply), png)
		strings.write_string(&reply, `"}`)
	}
	bridge_transport_send_held(&s.bridge.transport, strings.to_string(reply))
}

// The read-back's callback, from the browser's event loop. user is the ^State.
bridge_screenshot_on_read :: proc "c" (user: rawptr, rgba: [^]u8, width, height: i32, error: cstring) {
	s := (^State)(user)
	context = s.ctx
	pixels: []byte
	if rgba != nil {
		pixels = rgba[:int(width) * int(height) * 4]
	}
	bridge_screenshot_read(s, pixels, {width, height}, string(error))
}

// Queues msg for the next step whose Scene Listens on port. queued is the
// count on that port.
bridge_op_tell :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	port, has_port := request["port"].(json.String)
	if !has_port || port == "" {
		return .Read, `"port" must be a non-empty string`
	}
	msg, has_msg := request["msg"].(json.String)
	if !has_msg {
		return .Read, `"msg" must be a string`
	}
	queued: int
	queued, error = bridge_ports_push(&s.bridge.ports, port, msg)
	if error != "" {
		return .Read, error
	}
	bridge_reply_field(reply, "queued", queued)
	return .Read, ""
}

// Feeds events to the real devices, as the window does. Tests use it, so a
// check needs no OS input. A bad event fails the request before any is fed.
bridge_op_inject :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	if !bridge_devices_on(&s.bridge) {
		return .Read, "inject needs devices on in hello"
	}
	list, is_array := request["events"].(json.Array)
	if !is_array {
		return .Read, `"events" must be a list of objects`
	}
	events := make([]Bridge_Event, len(list), context.temp_allocator)
	for item, i in list {
		events[i], error = bridge_read_event(item, s.window.dpi)
		if error != "" {
			return .Read, error
		}
	}
	for &event in events {
		switch &e in event {
		case sapp.Event:
			input_on_event(&s.input, &e)
		case Bridge_Typed:
			bridge_type(&s.input.text, string(e))
		case Bridge_Pasted:
			input_on_paste(&s.input, string(e))
		}
	}
	bridge_reply_field(reply, "events", len(events))
	return .Read, ""
}

// Closes the window as the person does, also in a Headless run. held is false
// when the game does not hold the close, and the run then ends as after quit.
bridge_op_close :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	when ODIN_OS == .Freestanding {
		return .Read, "a web page has no window to close"
	} else {
		held := host_can_hold_close(s)
		bridge_reply_field(reply, "held", held)
		if held {
			s.close_asked = true
			return .Read, ""
		}
		s.bridge.quit = true
		return .Stop, ""
	}
}

bridge_op_not_yet :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	return .Read, BRIDGE_NOT_YET
}

// x and y are in logical pixels, and the window gives physical ones. A move
// adds no mouse delta.
@(private = "file")
bridge_read_event :: proc(value: json.Value, dpi: f32) -> (event: Bridge_Event, error: string) {
	fields, is_object := value.(json.Object)
	if !is_object {
		return nil, `"events" must be a list of objects`
	}
	type, _ := fields["type"].(json.String)
	switch type {
	case "text":
		text: string
		text, error = bridge_read_typed(fields)
		return Bridge_Typed(text), error
	case "paste":
		text: string
		text, error = bridge_read_text(fields, "text")
		return Bridge_Pasted(text), error
	}
	return bridge_read_device_event(fields, type, dpi)
}

@(private = "file")
bridge_type :: proc(latch: ^Text_Latch, text: string) {
	for char in text {
		text_on_char(latch, u32(char), 0)
	}
}

@(private = "file")
bridge_read_text :: proc(fields: json.Object, field: string) -> (text, error: string) {
	value, is_string := fields[field].(json.String)
	if !is_string {
		return "", fmt.tprintf("%q must be a string", field)
	}
	return value, ""
}

// The answer of the person to a ChooseFolder, as the game gets it.
@(private = "file")
bridge_read_choice :: proc(fields: json.Object) -> (choice: Folder_Choice, error: string) {
	#partial switch value in fields["choice"] {
	case json.String:
		switch value {
		case "Cancelled": return {kind = .Cancelled}, ""
		case "NotUtf8": return {kind = .Not_Utf8}, ""
		}
	case json.Object:
		if len(value) != 1 { break }
		if path, ok := value["Chosen"].(json.String); ok {
			if !folder_path_ok(path, person_system()) {
				return {}, `"Chosen" must be an absolute path`
			}
			return {kind = .Chosen, text = path}, ""
		}
		if why, ok := value["NotAvailable"].(json.String); ok {
			return {kind = .Not_Available, text = why}, ""
		}
	}
	return {}, `"choice" must be {"Chosen":path}, "Cancelled", "NotUtf8" or {"NotAvailable":reason}`
}

// A keyboard gives no control character as text, so a Driver cannot either.
@(private = "file")
bridge_read_typed :: proc(fields: json.Object) -> (text, error: string) {
	text, error = bridge_read_text(fields, "text")
	for char in text {
		if text_is_control(char) {
			return "", `"text" must have no control characters`
		}
	}
	return
}

@(private = "file")
bridge_read_device_event :: proc(fields: json.Object, type: string, dpi: f32) -> (e: sapp.Event, error: string) {
	switch type {
	case "key_down", "key_up":
		name, is_string := fields["key"].(json.String)
		if !is_string {
			return e, `"key" must be a Key name`
		}
		key, known := key_from_tag(name)
		if !known {
			return e, fmt.tprintf(`unknown Key %q in "key"`, name)
		}
		e.type = .KEY_DOWN if type == "key_down" else .KEY_UP
		e.key_code = key
	case "mouse_move":
		x, has_x := bridge_number(fields["x"])
		y, has_y := bridge_number(fields["y"])
		if !has_x || !has_y {
			return e, `"x" and "y" must be numbers`
		}
		e.type = .MOUSE_MOVE
		e.mouse_x, e.mouse_y = x * dpi, y * dpi
	case "mouse_down", "mouse_up":
		name, is_string := fields["button"].(json.String)
		if !is_string {
			return e, `"button" must be a MouseButton name`
		}
		button, known := mouse_button_from_tag(name)
		if !known {
			return e, fmt.tprintf(`unknown MouseButton %q in "button"`, name)
		}
		e.type = .MOUSE_DOWN if type == "mouse_down" else .MOUSE_UP
		// Mouse_Button takes sokol's codes.
		e.mouse_button = sapp.Mousebutton(button)
	case:
		return e, fmt.tprintf("unknown event type %q", type)
	}
	return
}

// An absent field means no key.
@(private = "file")
bridge_read_keys :: proc(request: json.Object, field: string) -> (keys: #sparse[sapp.Keycode]bool, error: string) {
	value, has_field := request[field]
	if !has_field {
		return
	}
	names, is_array := value.(json.Array)
	if !is_array {
		return keys, fmt.tprintf("%q must be a list of Key names", field)
	}
	for item in names {
		name, is_string := item.(json.String)
		if !is_string {
			return keys, fmt.tprintf("%q must be a list of Key names", field)
		}
		key, known := key_from_tag(name)
		if !known {
			return keys, fmt.tprintf("unknown Key %q in %q", name, field)
		}
		keys[key] = true
	}
	return
}

// An absent mouse means no movement.
@(private = "file")
bridge_read_mouse :: proc(request: json.Object) -> (mouse: [2]f32, error: string) {
	value, has_mouse := request["mouse"]
	if !has_mouse {
		return
	}
	return bridge_read_pair(value, `"mouse" must be [dx, dy]`)
}

// x and y are required. inside defaults to true.
@(private = "file")
bridge_read_pointer :: proc(request: json.Object) -> (pointer: Bridge_Pointer, error: string) {
	value, has_pointer := request["pointer"]
	if !has_pointer {
		return
	}
	fields, is_object := value.(json.Object)
	if !is_object {
		return pointer, `"pointer" must be an object`
	}
	x, has_x := bridge_number(fields["x"])
	y, has_y := bridge_number(fields["y"])
	if !has_x || !has_y {
		return pointer, `"pointer" needs "x" and "y" as numbers`
	}
	pointer = {given = true, pos = {x, y}, inside = true}
	if inside_value, has_inside := fields["inside"]; has_inside {
		inside, is_bool := inside_value.(json.Boolean)
		if !is_bool {
			return pointer, `"inside" must be true or false`
		}
		pointer.inside = inside
	}
	pointer.held, error = bridge_read_mouse_buttons(fields, "held")
	if error == "" {
		pointer.tap, error = bridge_read_mouse_buttons(fields, "tap")
	}
	if error == "" {
		if wheel_value, has_wheel := fields["wheel"]; has_wheel {
			pointer.wheel, error = bridge_read_pair(wheel_value, `"wheel" must be [dx, dy]`)
		}
	}
	return
}

@(private = "file")
bridge_read_mouse_buttons :: proc(fields: json.Object, field: string) -> (buttons: Mouse_Buttons, error: string) {
	value, has_field := fields[field]
	if !has_field {
		return
	}
	names, is_array := value.(json.Array)
	if !is_array {
		return buttons, fmt.tprintf("%q must be a list of MouseButton names", field)
	}
	for item in names {
		name, is_string := item.(json.String)
		if !is_string {
			return buttons, fmt.tprintf("%q must be a list of MouseButton names", field)
		}
		button, known := mouse_button_from_tag(name)
		if !known {
			return buttons, fmt.tprintf("unknown MouseButton %q in %q", name, field)
		}
		buttons += {button}
	}
	return
}

@(private = "file")
bridge_read_pair :: proc(value: json.Value, message: string) -> (pair: [2]f32, error: string) {
	items, is_array := value.(json.Array)
	if !is_array || len(items) != 2 {
		return pair, message
	}
	for item, i in items {
		number, is_number := bridge_number(item)
		if !is_number {
			return {}, message
		}
		pair[i] = number
	}
	return
}

// An absent gamepads means no pad is connected. A missing field of a pad is
// zero, so a pad with no slot is in slot 0.
@(private = "file")
bridge_read_gamepads :: proc(request: json.Object) -> (pads: [GAMEPAD_SLOTS]Bridge_Gamepad, error: string) {
	value, has_field := request["gamepads"]
	if !has_field {
		return
	}
	list, is_array := value.(json.Array)
	if !is_array {
		return pads, `"gamepads" must be a list of objects`
	}
	for item in list {
		fields, is_object := item.(json.Object)
		if !is_object {
			return pads, `"gamepads" must be a list of objects`
		}
		slot := i64(0)
		if slot_value, has_slot := fields["slot"]; has_slot {
			number, is_integer := slot_value.(json.Integer)
			if !is_integer || number < 0 || number >= GAMEPAD_SLOTS {
				return pads, fmt.tprintf(`"slot" must be a whole number from 0 to %v`, GAMEPAD_SLOTS - 1)
			}
			slot = number
		}
		pad := &pads[slot]
		if pad.connected {
			return pads, fmt.tprintf(`two gamepads have slot %v`, slot)
		}
		pad.connected = true
		if error = bridge_read_gamepad(fields, pad); error != "" {
			return
		}
	}
	return
}

@(private = "file")
bridge_read_gamepad :: proc(fields: json.Object, pad: ^Bridge_Gamepad) -> (error: string) {
	pad.held, error = bridge_read_buttons(fields, "held")
	if error == "" {
		pad.tap, error = bridge_read_buttons(fields, "tap")
	}
	if error == "" {
		pad.axes.left_stick, error = bridge_read_stick(fields, "left_stick")
	}
	if error == "" {
		pad.axes.right_stick, error = bridge_read_stick(fields, "right_stick")
	}
	if error == "" {
		pad.axes.left_trigger, error = bridge_read_trigger(fields, "left_trigger")
	}
	if error == "" {
		pad.axes.right_trigger, error = bridge_read_trigger(fields, "right_trigger")
	}
	return
}

@(private = "file")
bridge_read_buttons :: proc(fields: json.Object, field: string) -> (buttons: Gamepad_Buttons, error: string) {
	value, has_field := fields[field]
	if !has_field {
		return
	}
	names, is_array := value.(json.Array)
	if !is_array {
		return buttons, fmt.tprintf("%q must be a list of GamepadButton names", field)
	}
	for item in names {
		name, is_string := item.(json.String)
		if !is_string {
			return buttons, fmt.tprintf("%q must be a list of GamepadButton names", field)
		}
		button, known := button_from_tag(name)
		if !known {
			return buttons, fmt.tprintf("unknown GamepadButton %q in %q", name, field)
		}
		buttons += {button}
	}
	return
}

// The Bridge gives the stick as step gets it, so it must be inside the unit
// disc.
@(private = "file")
bridge_read_stick :: proc(fields: json.Object, field: string) -> (stick: [2]f32, error: string) {
	value, has_field := fields[field]
	if !has_field {
		return
	}
	message := fmt.tprintf("%q must be [x, y] inside the unit disc", field)
	pair, is_array := value.(json.Array)
	if !is_array || len(pair) != 2 {
		return stick, message
	}
	for item, i in pair {
		number, is_number := bridge_number(item)
		if !is_number {
			return stick, message
		}
		stick[i] = number
	}
	if stick.x * stick.x + stick.y * stick.y > 1 + 1e-6 {
		return {}, message
	}
	return
}

@(private = "file")
bridge_read_trigger :: proc(fields: json.Object, field: string) -> (trigger: f32, error: string) {
	value, has_field := fields[field]
	if !has_field {
		return
	}
	number, is_number := bridge_number(value)
	if !is_number || !(number >= 0 && number <= 1) {
		return 0, fmt.tprintf("%q must be a number from 0 to 1", field)
	}
	return number, ""
}

@(private = "file")
bridge_number :: proc(value: json.Value) -> (number: f32, ok: bool) {
	#partial switch n in value {
	case json.Integer:
		return f32(n), true
	case json.Float:
		return f32(n), true
	}
	return 0, false
}

bridge_op_stats :: proc(s: ^State, peer: ^Bridge_Peer, request: json.Object, reply: ^strings.Builder) -> (next: Bridge_Next, error: string) {
	bridge_reply_field(reply, "frame", s.frame_count)
	strings.write_string(reply, `,"stats":`)
	frame_stats_json(reply, s.frame_render.stats)
	imports := s.packs.uploads.imports.counts
	fmt.sbprintf(reply, `,"imports":{{"read":%v,"made":%v}}`, imports.read, imports.made)
	return .Read, ""
}
