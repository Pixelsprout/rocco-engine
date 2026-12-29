# The key and mouse button codes that the widgets read, and an empty Input and
# QueryResults for their tests. A package cannot import the platform, so the
# codes copy pf.Key and pf.MouseButton, which carry sokol's codes. The
# expects in examples/widgets drive Focus with pf.Key codes.
Seam := [].{

	Key : [Space, Escape, Enter, KpEnter, Tab, Backspace, Delete, Right, Left, Down, Up, PageUp, PageDown, Home, End, LeftShift, RightShift, LeftControl, RightControl, LeftAlt, RightAlt, LeftSuper, RightSuper, A, C, X]

	MouseButton : [Left, Right, Middle]

	key_code : Key -> U16
	key_code = |key| match key {
		Space => 32
		Escape => 256
		Enter => 257
		KpEnter => 335
		Tab => 258
		Backspace => 259
		Delete => 261
		Right => 262
		Left => 263
		Down => 264
		Up => 265
		PageUp => 266
		PageDown => 267
		Home => 268
		End => 269
		LeftShift => 340
		RightShift => 344
		LeftControl => 341
		RightControl => 345
		LeftAlt => 342
		RightAlt => 346
		LeftSuper => 343
		RightSuper => 347
		A => 65
		C => 67
		X => 88
	}

	button_code : MouseButton -> U8
	button_code = |button| match button {
		Left => 0
		Right => 1
		Middle => 2
	}

	is_key_held : { held : List(U16), ..input }, Key -> Bool
	is_key_held = |frame, key| frame.held.contains(key_code(key))

	is_key_pressed : { pressed : List(U16), ..input }, Key -> Bool
	is_key_pressed = |frame, key| frame.pressed.contains(key_code(key))

	# True for a key that went down and up in one step too.
	is_down : { held : List(U16), pressed : List(U16), ..input }, List(Key) -> Bool
	is_down = |frame, keys| keys.any(|key| is_key_held(frame, key) or is_key_pressed(frame, key))

	is_button_held : { pointer : { held : List(U8), ..pointer }, ..input }, MouseButton -> Bool
	is_button_held = |frame, button| frame.pointer.held.contains(button_code(button))

	is_button_pressed : { pointer : { pressed : List(U8), ..pointer }, ..input }, MouseButton -> Bool
	is_button_pressed = |frame, button| frame.pointer.pressed.contains(button_code(button))

	is_button_released : { pointer : { released : List(U8), ..pointer }, ..input }, MouseButton -> Bool
	is_button_released = |frame, button| frame.pointer.released.contains(button_code(button))

	TestInput : { text : Str, pastes : List([Pasted(Str), TooLarge]), copies : List([Copied, Refused, TooLarge]), held : List(U16), pressed : List(U16), pointer : { x : F32, y : F32, held : List(U8), pressed : List(U8), released : List(U8), wheel : { dx : F32, dy : F32 } } }

	TestResults : { ui : { over : List(U64), scroll : List({ id : U64, view : { width : F32, height : F32 }, content : { width : F32, height : F32 } }) } }

	input : TestInput
	input = { text: "", pastes: [], copies: [], held: [], pressed: [], pointer: { x: 0.0, y: 0.0, held: [], pressed: [], released: [], wheel: { dx: 0.0, dy: 0.0 } } }

	results : TestResults
	results = { ui: { over: [], scroll: [] } }
}
