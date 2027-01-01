package engine

import sapp "../sokol-odin/sokol/app"
import "core:fmt"
import "core:mem"
import "core:strconv"
import "core:strings"
import "core:time"
import "system"

// A Bridge run has vsync off, so a paused window waits this long each Frame
// instead of drawing as fast as it can.
BRIDGE_PAUSE_WAIT :: 16 * time.Millisecond
// The least time from Frame to Frame while the run plays, for the same reason.
// On macOS the display link paces the Frames, and a wait would miss some.
BRIDGE_PLAY_WAIT :: 0 when ODIN_OS == .Darwin else 8 * time.Millisecond

// What moves a Bridge run on. Each run starts in Lockstep.
Bridge_Clock :: enum {
	// A Frame takes one fixed step while the Driver is owed steps, and none
	// otherwise.
	Lockstep,
	// The run follows the wall clock, as a run with no Bridge does.
	Playing,
	// Lockstep after play. What the real devices do between the requests is lost.
	Stopped,
}

Bridge :: struct {
	on:           bool,
	transport:    Bridge_Transport,
	owed_steps:   int,
	// Set by play and pause. Read it with bridge_clock, because Playing ends
	// with the Driver that asked for it.
	clock:        Bridge_Clock,
	clock_driver: u64,
	// When the last Frame of a playing run began.
	played_at:    time.Tick,
	// Set by the quit op, a Quit from the game, the Frame limit or a Driver
	// that ends the run when it leaves. The host ends the run after the Frame.
	quit:         bool,
	// Set by hello. The real devices reach the step only while the Driver
	// that set it is still connected. See bridge_devices_on.
	devices:      bool,
	devices_driver: u64,
	// The step op's Input. held is for every step. tap and mouse are for the
	// first step only.
	held:         #sparse[sapp.Keycode]bool,
	tap:          #sparse[sapp.Keycode]bool,
	mouse:        [2]f32,
	// The step op's text and paste, for the first step only.
	text:         Text_Latch,
	// The held keys that the step before gave, from either source. Pressed is
	// held minus these.
	prev_held:    #sparse[sapp.Keycode]bool,
	// The step op's pads by slot, with the same rules as the keys. A pad
	// replaces the real pad in its slot.
	gamepads:     [GAMEPAD_SLOTS]Bridge_Gamepad,
	// The held buttons that the step before gave, by slot, from either source.
	prev_buttons: [GAMEPAD_SLOTS]Gamepad_Buttons,
	// The step op's pointer, with the same rules as the keys. It replaces the
	// real pointer, and its buttons merge with the real ones.
	pointer:      Bridge_Pointer,
	// The held mouse buttons that the step before gave, from either source.
	prev_pointer_held: Mouse_Buttons,
	// The step op's Commands so far, as JSON array elements. They must
	// outlive the Frame arena, because the reply waits for the last step.
	commands:     strings.Builder,
	// Where each Command of the last step starts in commands. Empty while no
	// Observer hears.
	command_starts: [dynamic]int,
	// The pack of each loaded call since the last step reply, as JSON array
	// elements.
	loaded:       strings.Builder,
	// What the Link gave each step since the last step reply, as JSON array
	// elements.
	link:         strings.Builder,
	// The alloc line fields of the last step, for the step op's reply.
	alloc:        Alloc_Report,
	// The tell op's messages for the next step.
	ports:        Bridge_Ports,
	session:      Bridge_Session,
	// The path of a screenshot whose reply waits for the read-back.
	shot_path:    strings.Builder,
}

// One pad of a step op. A slot that the request does not name has no pad.
// The axes are for every step, and skip the dead zones.
Bridge_Gamepad :: struct {
	connected: bool,
	held:      Gamepad_Buttons,
	tap:       Gamepad_Buttons,
	axes:      Gamepad_Axes,
}

// The pointer of a step op, in logical pixels. A request with no pointer
// gives one that is not inside, at (0, 0), with no button held, or the real
// pointer with devices on. pos, inside
// and held are for every step. tap and wheel are for the first step only.
Bridge_Pointer :: struct {
	given:  bool,
	pos:    [2]f32,
	inside: bool,
	held:   Mouse_Buttons,
	tap:    Mouse_Buttons,
	wheel:  [2]f32,
}

// Returns 0 when the Bridge is off. Exits the process on a bad value, so a
// typo cannot produce a normal run.
bridge_port_from_env :: proc() -> int {
	value, name := bridge_port_text()
	port, ok := bridge_port_parse(value)
	if !ok {
		system.eprintfln("%v must be a port from 1 to 65535, got %q", name, value)
		system.exit(1)
	}
	return port
}

// A hosted page must not connect to a port on the player's machine, so only
// a page served from this machine reads ?bridge.
bridge_web_port_text :: proc(hostname, value: string) -> string {
	if hostname != "localhost" && hostname != "127.0.0.1" {
		return ""
	}
	return value
}

bridge_port_parse :: proc(value: string) -> (port: int, ok: bool) {
	if value == "" {
		return 0, true
	}
	n := strconv.parse_int(value, 10) or_return
	if n < 1 || n > 65535 || value != fmt.tprint(n) {
		return 0, false
	}
	return n, true
}

bridge_open :: proc(b: ^Bridge, port: int, allocator: mem.Allocator) -> Bridge_Open_Error {
	bridge_transport_open(&b.transport, port, allocator) or_return
	b.commands = strings.builder_make(allocator)
	b.command_starts = make([dynamic]int, allocator)
	b.loaded = strings.builder_make(allocator)
	b.link = strings.builder_make(allocator)
	b.shot_path = strings.builder_make(allocator)
	bridge_ports_init(&b.ports, allocator)
	b.on = true
	return nil
}

// A port in use must not start a normal run, so it exits the process.
bridge_open_or_exit :: proc(b: ^Bridge, port: int, allocator: mem.Allocator) {
	if err := bridge_open(b, port, allocator); err != nil {
		when ODIN_OS == .Freestanding {
			system.eprintfln("?bridge=%v: this browser cannot open a WebSocket", port)
		} else {
			system.eprintfln("%v=%v: the host cannot listen on 127.0.0.1:%v: %v", BRIDGE_ENV, port, port, err)
		}
		system.exit(1)
	}
}

bridge_close :: proc(b: ^Bridge) {
	if !b.on {
		return
	}
	// A process that sees its connection close must find no file.
	bridge_session_close(b)
	bridge_transport_close(&b.transport)
	strings.builder_destroy(&b.commands)
	delete(b.command_starts)
	strings.builder_destroy(&b.loaded)
	strings.builder_destroy(&b.link)
	strings.builder_destroy(&b.shot_path)
	bridge_ports_destroy(&b.ports)
	text_destroy(&b.text)
	b.on = false
}

// Answers the requests of the Driver and the Observers. With wait, it blocks
// until it has answered one.
bridge_poll :: proc(s: ^State, wait: bool) {
	b := &s.bridge
	if !b.on || b.quit {
		return
	}
	bridge_transport_poll(&b.transport, wait, bridge_handle, s)
	if bridge_transport_ended(&b.transport) {
		b.owed_steps = 0
		b.quit = true
	}
}

// Headless has no Frames to pace it, so it blocks on the sockets until the
// Driver is owed a step or asks to quit.
bridge_wait_for_steps :: proc(s: ^State) {
	if s.bridge.owed_steps > 0 {
		bridge_poll(s, wait = false)
	}
	for s.bridge.on && s.bridge.owed_steps == 0 && !s.bridge.quit {
		bridge_poll(s, wait = true)
	}
}

// A playing run stops when its Driver leaves, so it does not play on with nobody
// to stop it.
bridge_clock :: proc(b: ^Bridge) -> Bridge_Clock {
	if b.clock == .Playing && !bridge_driver_stays(b, b.clock_driver) {
		return .Stopped
	}
	return b.clock
}

bridge_playing :: proc(b: ^Bridge) -> bool {
	return b.on && bridge_clock(b) == .Playing
}

// The time the clock gets this Frame. Under the Bridge, a Frame with no
// owed step adds no time unless the run plays, so it runs zero fixed steps.
bridge_clock_time :: proc(b: ^Bridge, frame_time: f64) -> f64 {
	if !b.on || bridge_playing(b) {
		return frame_time
	}
	if b.owed_steps == 0 {
		return 0
	}
	b.owed_steps -= 1
	return frame_time
}

// The browser paces requestAnimationFrame, and a sleep would block its event
// loop, which delivers the Bridge's messages.
bridge_frame_wait :: proc(b: ^Bridge) {
	when ODIN_OS != .Freestanding {
		if bridge_paused(b) {
			time.sleep(BRIDGE_PAUSE_WAIT)
		} else if bridge_playing(b) {
			if left := BRIDGE_PLAY_WAIT - time.tick_since(b.played_at); left > 0 {
				time.sleep(left)
			}
			b.played_at = time.tick_now()
		}
	}
}

// A paused Frame runs no step, and draws the Scene that the scene op returns.
bridge_paused :: proc(b: ^Bridge) -> bool {
	return b.on && b.owed_steps == 0 && !bridge_playing(b)
}

// Drops what the real devices did in a pause. A key or a button that is still
// down counts as held before the next step, so that step does not press it.
// Called when the pause ends, so a press during the steps of a request counts.
bridge_drop_pause :: proc(b: ^Bridge, real: ^Input_Latch) {
	input_drop(real)
	if !bridge_devices_on(b) {
		return
	}
	for k in sapp.Keycode {
		b.prev_held[k] ||= real.held[k]
	}
	b.prev_pointer_held += real.pointer.held
}

// The Input for one step under the Bridge. It derives Pressed from the held
// keys of the step before, as the real latch does from key-down events. With
// devices on, it merges the real devices in and takes their edges.
bridge_input_take :: proc(b: ^Bridge, real: ^Input_Latch, buf: ^Input_Buffers, window: Ui_Window) -> Step_Input {
	on := bridge_devices_on(b)
	// A playing run has no request to merge with, so each real press counts, as
	// it does with no Bridge.
	playing := bridge_playing(b)
	latch := Input_Latch {
		mouse = b.mouse,
	}
	for k in sapp.Keycode {
		latch.held[k] = b.held[k] || (on && real.held[k])
		// A real tap between two steps has no held key left to show it.
		latch.pressed[k] = (latch.held[k] && !b.prev_held[k]) || b.tap[k] || (on && real.pressed[k] && (playing || !b.prev_held[k]))
	}
	if on {
		latch.mouse += real.mouse
	}
	for &pad, i in b.gamepads {
		slot := &latch.gamepads.slots[i]
		real_slot := &real.gamepads.slots[i]
		if pad.connected {
			slot^ = {
				connected = true,
				held      = pad.held,
				pressed   = (pad.held - b.prev_buttons[i]) + pad.tap,
				axes      = pad.axes,
			}
		} else if on && real_slot.connected {
			slot^ = {
				connected = true,
				held      = real_slot.held,
				pressed   = real_slot.pressed,
				axes      = real_slot.axes,
			}
		}
		b.prev_buttons[i] = slot.held
		pad.tap = {}
	}
	b.prev_held = latch.held
	b.tap = {}
	b.mouse = {}
	step_input := input_take(&latch, buf)

	p := &b.pointer
	// A request pointer replaces the real one, but not its buttons.
	pointer: Step_Pointer
	if p.given {
		pointer.pos, pointer.inside, pointer.wheel = p.pos, p.inside, p.wheel
	} else if on {
		pointer.pos, pointer.inside = pointer_logical(&real.pointer, window)
		pointer.wheel = real.pointer.wheel
	}
	real_buttons: Pointer_Latch
	if on {
		real_buttons = real.pointer
	}
	held, pressed, released := bridge_merge_buttons(p.held, p.tap, real_buttons.held, real_buttons.pressed, real_buttons.released, b.prev_pointer_held)
	if playing {
		pressed += real_buttons.pressed
		released += real_buttons.released
	}
	pointer.held = pointer_buttons(held, &buf.pointer.held)
	pointer.pressed = pointer_buttons(pressed, &buf.pointer.pressed)
	pointer.released = pointer_buttons(released, &buf.pointer.released)
	step_input.pointer = pointer
	b.prev_pointer_held = held
	// The request's text comes before the real text, which has no order with it.
	if on {
		text_append(&b.text, &real.text)
	}
	text_take(&b.text, &step_input)
	p.tap = {}
	p.wheel = {}
	if on {
		input_drop(real)
	}
	return step_input
}

// Where the next step writes the starts of its Commands, or nil while no
// Observer hears.
bridge_command_starts :: proc(b: ^Bridge) -> ^[dynamic]int {
	clear(&b.command_starts)
	return &b.command_starts if bridge_transport_hears(&b.transport) else nil
}

// Gives the Observers each Command of the step just taken, on its own line.
@(private = "file")
bridge_hear_commands :: proc(s: ^State) {
	b := &s.bridge
	if len(b.command_starts) == 0 {
		return
	}
	json := strings.to_string(b.commands)
	for start, i in b.command_starts {
		// A comma comes before each start but the first.
		end := b.command_starts[i + 1] - 1 if i + 1 < len(b.command_starts) else len(json)
		line := fmt.tprintf(`{{"event":"command","steps":%v,"command":%v}}`, s.steps, json[start:end])
		bridge_transport_hear(&b.transport, line)
	}
	bridge_transport_send_heard(&b.transport)
}

// Called after each step under the Bridge. After the step op's last step, or
// a Quit from the game, it sends the step op's reply. No request waits for the
// steps of a playing run.
bridge_step_taken :: proc(s: ^State, alloc: Alloc_Report, quit: bool) {
	b := &s.bridge
	b.alloc = alloc
	bridge_hear_commands(s)
	if quit {
		b.owed_steps = 0
		b.quit = true
	}
	if bridge_playing(b) {
		strings.builder_reset(&b.commands)
	} else if b.owed_steps == 0 {
		bridge_send_step_reply(s)
	}
}

// The Frame limit ends the run. A step op that it cuts short still gets its
// reply, with the steps run so far.
bridge_frame_limit_reached :: proc(s: ^State) {
	b := &s.bridge
	if !b.on {
		return
	}
	if b.transport.holding {
		b.owed_steps = 0
		bridge_send_step_reply(s)
	}
	b.quit = true
}

@(private = "file")
bridge_send_step_reply :: proc(s: ^State) {
	reply := strings.builder_make(context.temp_allocator)
	bridge_reply_op(s, nil, nil, &reply, bridge_step_reply)
	strings.builder_reset(&s.bridge.commands)
	strings.builder_reset(&s.bridge.loaded)
	strings.builder_reset(&s.bridge.link)
	bridge_transport_send_held(&s.bridge.transport, strings.to_string(reply))
}
