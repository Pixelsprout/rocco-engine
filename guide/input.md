---
title: Input
summary: Held keys for things that last and pressed keys for things that happen once, key repeat, typed text, copy and paste, the mouse movement, the mouse lock, the window size, and how to test input.
order: 6
---

# Input

A game asks two different questions about a key. "Is W down right now?"
makes the player walk for as long as the key is down. "Did Space just go
down?" makes the player jump once. If you answer the second question with
the first, the player jumps at every step while Space is down.

So the host gives `step` an [Input] at each fixed step with both answers:
the keys that are held, the keys that were pressed, the mouse movement, the
gamepads and the window size. The host never decides what a key means, and
it removes no key from the Input. What each key does is up to your game.

This page covers the keyboard and the mouse. [Gamepads](gamepad.md) covers
the pads.

## Read the keys

Use the [Key] module to read the Input:

- [`Key.held`][Key.held] tells if a key is down, such as `W` or `Space`.
- [`Key.pressed`][Key.pressed] tells if a key went down since the last
  step.
- [`Key.axis`][Key.axis] turns two held keys into -1, 0 or 1.

The entity game binds W, A, S and D to a direction, and Escape to `Quit`:

<!-- region: examples/entity-game/main.roc#keys -->
```roc
# The game, not the engine, decides what each key means.
move_dir : Vocabulary.Input -> Vec3
move_dir = |input| { x: Key.axis(input, A, D), y: 0.0, z: Key.axis(input, W, S) }

# Reads the raw input, so ESC quits during the celebration too.
quit_on_escape : Vocabulary.Input -> List(Command)
quit_on_escape = |input|
	if Key.pressed(input, Escape) {
		[Quit]
	} else {
		[]
	}
```
<!-- endregion -->

The host binds no key to `Quit`, so a game that should quit on Escape has
to do it like this.

Space makes the player jump once for each press, not once for each step
while it is held:

<!-- region: examples/entity-game/main.roc#jump -->
```roc
jump : Model, Vocabulary.Input -> Model
jump = |m, input|
	if Key.pressed(input, Space) {
		map_entities(
			m,
			|e| match e.kind {
				Player(p) if p.grounded => { ..e, kind: Player({ grounded: Bool.False }), vel: { ..e.vel, y: jump_speed } }
				_ => e
			},
		)
	} else {
		m
	}
```
<!-- endregion -->

## Held and pressed

A key is held while it is down. A key is pressed only in the first step
after it went down. In other words:

- Held is a state. If you ask in two steps while the key stays down, you
  get the same answer.
- Pressed is an edge. It is true in exactly one step for each key press.
- A key that the player taps between two steps is pressed but not held.
- A key that repeats while the player holds it is not pressed again.

The host keeps a press until a step takes it. The first step of a frame
gets the presses since the last step, and the later steps of that frame get
none. If a frame runs no step, the next step gets the presses.

When the window loses focus, the host releases each held key.

## Repeat a held key

Hold Backspace in a text editor and it deletes one character, waits, then
deletes many. `pressed` does not hold these repeats, because only your game
knows which keys should repeat and how fast. When you want them, use
[`KeyRepeat`][KeyRepeat] from the [ui package](ui.md#a-first-ui). It fits
the editing keys of a field, a slider that moves in small steps, or a list
that the arrow keys walk through.

Keep one `KeyRepeat` in your Model, starting from `KeyRepeat.idle`. In each
step, give its `update` the Input, the codes of the keys that may repeat, and
`dt`. It gives back the next `KeyRepeat` and the codes that fired:

```roc
arrows = model.repeat.update({ input, keys: [Key.code(Left), Key.code(Right)], dt })
level = if (arrows.fired.contains(Key.code(Right))) model.level + 1 else model.level
{ model: { ..model, repeat: arrows.repeat, level }, commands: [] }
```

A key fires on the step that it is pressed, again after 0.4 seconds, and then
each 0.04 seconds until it goes up. For other times, start from
`KeyRepeat.new({ delay: 0.3, interval: 0.1 })`.

`fired` already holds the press, so do not also read `Key.pressed` for the
same key. When a person holds two of the keys, only the newest one repeats.
To stop the repeats, such as when a field closes, leave the key out of `keys`.
A slow step fires a key once and drops the repeats that it missed.

The other two answers still fit most of a game. Use `Key.held` for something
that moves smoothly while the key is down, such as a walk. Use `Key.pressed`
for something that should happen once, such as a jump or a menu that opens.
The times are the same for everyone: `KeyRepeat` does not read the repeat
speed in the person's system settings.

## Typed text

To let the player type a name, use a [text field](ui.md#text-fields) from the
ui package. It reads `Input.text`, and so can you. It holds the characters
typed since the last step, in order, as one `Str`:

```roc
name = m.name.concat(input.text)
```

The system turns the keys into characters. So the text follows the player's
keyboard layout, Shift and dead keys, and a key that the player holds repeats
at the speed set in the system. `Input.text` holds no control characters.
Enter, Backspace, Tab and the arrows stay keys, so read those with
[`Key.pressed`][Key.pressed]. A character typed with Cmd or Ctrl is a shortcut
and is left out, but the characters that AltGr gives are there.

`held` and `pressed` still get every key. While a text field has the focus,
your game should not also read W as "walk".

As with presses, the first step of a frame gets the text. If a frame runs no
step, the next step gets it. The Text element of the UI draws only the ASCII
characters 32 to 126 and draws `?` for the others, but `Input.text` can hold
any character.

The host has no support for an input method, the window that a system opens to
write Japanese or Chinese. On Linux a dead key does not combine with the next
letter: an acute accent and then E give `´e`, not `é`.

## Paste

When the player pastes, with Cmd+V on macOS or Ctrl+V elsewhere, the next step
gets the text in `Input.pastes`:

```roc
pasted = input.pastes.map(|paste| match paste {
	Pasted(text) => text
	TooLarge => ""
})
```

There is one entry for each paste, in order. `TooLarge` stands for text of
more than 65,536 bytes of UTF-8. The host never cuts a paste, so tell the
player that it did not fit.

The text arrives as the clipboard has it, with its line breaks and tabs. A
field with one line has to replace them. A clipboard that holds no text, such
as an image, gives no entry.

A paste is the only way to get clipboard text. The game cannot ask for it,
because the clipboard can hold something private. For the same reason, do not
write a paste to a Log.

## Copy and cut

To copy, return the `Copy` Command from `step` with the text. The host binds no
key to it, so the game decides when to copy:

```roc
commands = if copy_pressed { [Copy(selected)] } else { [] }
```

Cmd is `LeftSuper` or `RightSuper` in [Key], and Ctrl is `LeftControl` or
`RightControl`. `Config.system` says which one the player expects: `MacOS`,
`Windows` or `Other`, which is Linux. A web page asks the browser for the
player's own system. Keep it in your Model if you need it in `step`, and use it
for keys only. On Windows, AltGr gives Ctrl and Alt together, so ignore a
shortcut while Alt is down.

The next step gets one entry in `Input.copies` for each `Copy`, in order:

- `Copied`: the text is on the clipboard.
- `Refused`: the system did not take the text. A Headless run refuses unless
  a [Bridge](bridge.md) drives it. So does a `Copy` from `init`, or text with a
  zero byte.
- `TooLarge`: the text has more than 65,536 bytes of UTF-8.

To cut, send the `Copy` first and delete the text when `Copied` arrives. If the
copy fails, the player loses nothing.

On the web, a browser lets a page copy only for a short time after a key press
or a click: about a second in Safari and a few seconds in Chrome and Firefox.
A `Copy` from the step that sees the key works. A `Copy` after a long wait
gives `Refused`. See [Web builds](web.md#differences) for paste in
Safari. On Linux the copied text goes away when the game exits.

## The mouse

`Input.mouse` holds `dx` and `dy`: how far the mouse moved since the last
step. +`dx` is to the right and +`dy` is down. The unit changes with the OS
and with the mouse lock, so tune your game's mouse speed on each OS. As
with presses, the first step of a frame gets the movement, and the later
steps of that frame get zero.

`Input.mouse` is for mouse look. To point at things, read `Input.pointer`.

## The pointer

`Input.pointer` holds where the pointer is, its buttons and its wheel.

- `x` and `y` are the position in logical window pixels, the unit of the UI
  and of `Input.window`, with the origin at the top left.
- `inside` is false when the pointer is outside the window. A drag past the
  edge of the window can give a position that is negative or past the
  window size, with `inside` false.
- `held`, `pressed` and `released` hold button codes, with the rules of the
  keys. A button clicked between two steps is pressed and released in the
  same step, but not held. When the window loses focus, the host releases
  each held button. Name the buttons with [MouseButton]:
  `MouseButton.released(input, Left)` is true in the step after a left
  click ends.
- `wheel` holds `dx` and `dy`, the scroll since the last step, in the units
  that the OS gives. Scale it in your game.

While the Cursor is `Locked`, `inside` is false and the position keeps its
last value. The buttons and the wheel still arrive, so a game with mouse
look can still shoot on a click.

To know which Panel of the UI is under the pointer, tag the Panel with an `id`
and read `results.ui.over`. See [The UI](ui.md).

## The window size

`Input.window` holds the `width` and `height` of the window in logical
pixels, the unit of the UI. The host reads it once per frame, so it
follows a resize. A Headless run gets the Launch width and height. Pass it
to `Camera.project` to put a label over a point in the world.

## Picking

To find what the player clicked in the world, turn the pointer into a ray
and ask the Colliders. `Camera.unproject` takes the camera's View, the
window size and the pointer position, and gives a ray from the eye through
that point. Send it as a Raycast in the next Scene, and read the hit in the
step after:

```roc
aim = match Camera.unproject(camera, input.window, { x: input.pointer.x, y: input.pointer.y }) {
	Ok(ray) => [Query.ray(pick_owner, ray.origin, ray.dir, 100.0)]
	Err(SeesNothing) => []
}
```

The hit names the Collider's id, so give each thing you want to pick a
Collider. The answer comes one step after the click, like every Query. Skip
the pick when `results.ui.over` is not empty, so a click on a Panel does not
also pick what is behind it. `examples/bridge-echo` picks its cube this way.
See [Collisions](collisions.md) for Raycasts. To pick a mesh that has no Collider,
send a [DrawRay](collisions.md#rays-against-the-draws) instead.

## The mouse lock

The [Cursor] field of the Scene locks or frees the mouse:

- `Free` shows the pointer. This is the value in `Scene.empty`.
- `Locked` hides the pointer and keeps it in the window. The mouse still
  gives `dx` and `dy`.

The Cursor is a field of the [Scene], not a [Command], because it is a
state that should stay true at each step. Once in each frame, the host
compares the Cursor of the current Scene with the mouse lock, and locks or
frees the mouse if they differ.

With `ROCCO_DEBUG_CAMERA=1`, the host locks the mouse and ignores the
Cursor. See [Running and debugging](running.md).

## Hold a close

The player can close the window at any time, and the game then ends at once.
If the player would lose something, such as an unsaved drawing, set
`holds_close` in the [Scene]. While it is true, the window stays open and the
next `step` gets `Input.close_asked`. Ask the player what to do, and return
`Quit` to close:

```roc
view = |model| { ..Scene.empty, holds_close: model.is_unsaved, ui: question(model) }

step = |model, input, _, _|
	if input.close_asked {
		{ model: { ..model, is_asking: True }, commands: [] }
	} else if model.is_asking and Key.pressed(input, Enter) {
		{ model, commands: [Quit] }
	} else {
		{ model, commands: [] }
	}
```

- Set `holds_close` only while there is something to lose. With false, the
  value in `Scene.empty`, the window closes at once.
- Each close gives one report. A second close does not close the window either,
  so a game that never returns `Quit` closes only with the Force Quit of the
  system.
- It covers the close button on macOS, Windows and Linux, and Quit in the Dock
  of macOS. `Quit` and `Restart` do not wait for it.
- On the web, the browser asks its own "Leave site?" question, and the game gets
  no report. Most browsers ask only after the player has used the page.
- Force Quit, a crash and a power cut still end the game at once. Save often.

## Test the input

The Input holds key codes, not key names, so in a test you make the codes
with [`Key.code`][Key.code]. This pong test holds W for one long step and
checks the paddles:

<!-- region: examples/pong/main.roc#input-test -->
```roc
# Holding W for a long step drives the left paddle to its limit, the right stays put.
expect {
	stepped = step(init(Config.empty).model, { ..Input.empty, held: [Key.code(W)] }, QueryResults.empty, 10.0)
	m = stepped.model
	stepped.commands == [] and m.left == -paddle_limit and m.right == 0.0
}
```
<!-- endregion -->

[Input]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Input
[Scene]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Scene
[Command]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Command
[Cursor]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Cursor
[Key]: https://pixelsprout.dev/projects/rocco/api/platform/Key/
[Key.held]: https://pixelsprout.dev/projects/rocco/api/platform/Key/#Key.held
[Key.pressed]: https://pixelsprout.dev/projects/rocco/api/platform/Key/#Key.pressed
[Key.axis]: https://pixelsprout.dev/projects/rocco/api/platform/Key/#Key.axis
[Key.code]: https://pixelsprout.dev/projects/rocco/api/platform/Key/#Key.code
[KeyRepeat]: https://pixelsprout.dev/projects/rocco/api/ui/KeyRepeat/
[MouseButton]: https://pixelsprout.dev/projects/rocco/api/platform/MouseButton/
