package engine

import sapp "../sokol-odin/sokol/app"

// Holds pressed keys, the mouse delta and the pads' presses until a fixed
// step takes them. Events and polls arrive between frames, so the first step
// of a frame takes them, and a frame with no step leaves them for the next
// step. See DESIGN section 3.
Input_Latch :: struct {
	held:        #sparse[sapp.Keycode]bool,
	pressed:     #sparse[sapp.Keycode]bool,
	mouse:       [2]f32,
	// The debug camera reads the mouse per frame, not per step.
	frame_mouse: [2]f32,
	gamepads:    Gamepad_Latch,
	pointer:     Pointer_Latch,
	text:        Text_Latch,
}

Input_Buffers :: struct {
	held:     [len(sapp.Keycode)]u16,
	pressed:  [len(sapp.Keycode)]u16,
	gamepads: Gamepad_Buffers,
	pointer:  Pointer_Buffers,
}

// The Input for one fixed step. The slices point into the Input_Buffers
// passed to input_take. frame_run sets close_asked, and window and pointer in
// logical pixels.
Step_Input :: struct {
	held:     []u16,
	pressed:  []u16,
	mouse:    [2]f32,
	gamepads: []Step_Gamepad,
	window:   [2]f32,
	close_asked: bool,
	links:    []Link_Event,
	pointer:  Step_Pointer,
	// In the Frame allocator.
	text:     string,
	pastes:   []Paste,
}

input_on_event :: proc(latch: ^Input_Latch, e: ^sapp.Event) {
	pointer_on_event(&latch.pointer, e)
	#partial switch e.type {
	case .KEY_DOWN:
		if e.key_code == .INVALID {
			return
		}
		latch.held[e.key_code] = true
		if !e.key_repeat {
			latch.pressed[e.key_code] = true
		}
	case .KEY_UP:
		latch.held[e.key_code] = false
	case .CHAR:
		text_on_char(&latch.text, e.char_code, e.modifiers)
	case .UNFOCUSED:
		latch.text.half = 0
		// The key-up events of held keys go to the window that took focus.
		input_release(latch)
		gamepad_latch_focus(&latch.gamepads, false)
	case .FOCUSED:
		gamepad_latch_focus(&latch.gamepads, true)
	case .MOUSE_MOVE:
		latch.mouse += {e.mouse_dx, e.mouse_dy}
		latch.frame_mouse += {e.mouse_dx, e.mouse_dy}
	}
}

// The app reads the clipboard only for sokol's paste event, so the text comes
// here and not through input_on_event.
input_on_paste :: proc(latch: ^Input_Latch, text: string) {
	text_on_paste(&latch.text, text)
}

input_on_paste_too_large :: proc(latch: ^Input_Latch) {
	append(&latch.text.pastes, Paste_Too_Large{})
}

input_take :: proc(latch: ^Input_Latch, buf: ^Input_Buffers) -> Step_Input {
	n_held, n_pressed := 0, 0
	for k in sapp.Keycode {
		if latch.held[k] {
			buf.held[n_held] = u16(k)
			n_held += 1
		}
		if latch.pressed[k] {
			buf.pressed[n_pressed] = u16(k)
			n_pressed += 1
		}
	}
	step_input := Step_Input {
		held    = buf.held[:n_held],
		pressed = buf.pressed[:n_pressed],
		mouse   = latch.mouse,
	}
	step_input.gamepads = gamepad_latch_take(&latch.gamepads, &buf.gamepads)
	text_take(&latch.text, &step_input)
	input_drop(latch)
	return step_input
}

// Lets go of each held key and button.
input_release :: proc(latch: ^Input_Latch) {
	latch.held = {}
	pointer_release(&latch.pointer)
}

// Drops the pressed keys and buttons, the mouse delta, the wheel, the text and
// the pastes. The held keys and buttons stay.
input_drop :: proc(latch: ^Input_Latch) {
	latch.pressed = {}
	latch.mouse = {}
	gamepad_latch_drop(&latch.gamepads)
	pointer_drop(&latch.pointer)
	text_drop(&latch.text)
}

input_destroy :: proc(latch: ^Input_Latch) {
	text_destroy(&latch.text)
}

input_end_frame :: proc(latch: ^Input_Latch) {
	latch.frame_mouse = {}
}
