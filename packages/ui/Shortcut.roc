import Seam
import Widget

## Tells when a person pressed a shortcut, such as Cmd+S or Ctrl+S. Keep one
## Shortcut in your Model for your own shortcuts and call `update` once per
## step. A text field reads its own.
Shortcut :: { held : List(U16) }.{

	## What the person holds with the key.
	##
	## - `OfSystem(system)`: Cmd on `MacOS` and Ctrl on the others. Give it
	##   `Config.system`.
	## - `CmdOrCtrl`: either one on each system.
	Command : [OfSystem(Widget.System), CmdOrCtrl]

	## No modifier is down yet.
	idle : Shortcut
	idle = { held: [] }

	## Gives the codes of `keys` that were pressed in this step while the
	## command key was down. A modifier counts as down if it was down at any
	## time in the step, so a quick Cmd+S works when Cmd goes up first. While
	## Alt is down, the codes are in `fired_with_alt` and not in `fired`. AltGr is
	## Ctrl and Alt on Windows, so do not use them while the person types a text.
	## `is_shifted` says if Shift was down too, by the same rule.
	update : Shortcut, { input : { held : List(U16), pressed : List(U16), ..input }, keys : List(U16), command : Command } -> { shortcut : Shortcut, fired : List(U16), fired_with_alt : List(U16), is_shifted : Bool }
	update = |{ held }, { input, keys, command }| {
		# A key that went up in this step was still held at the end of the last one.
		is_down = |modifiers| Seam.is_down(input, modifiers) or modifiers.any(|key| held.contains(Seam.key_code(key)))
		is_command = match command {
			OfSystem(MacOS) => is_down(cmd)
			OfSystem(_) => is_down(ctrl)
			CmdOrCtrl => is_down(cmd) or is_down(ctrl)
		}
		commanded = if (is_command) input.pressed.keep_if(|code| keys.contains(code)) else []
		is_alted = is_down(alt)
		modifiers = List.join([cmd, ctrl, alt, shift]).map(Seam.key_code)
		{ shortcut: { held: input.held.keep_if(|code| modifiers.contains(code)) }, fired: if (is_alted) [] else commanded, fired_with_alt: if (is_alted) commanded else [], is_shifted: is_down(shift) }
	}

	## Two Shortcuts are equal when their states are equal.
	is_eq : _
}

cmd : List(Seam.Key)
cmd = [LeftSuper, RightSuper]

ctrl : List(Seam.Key)
ctrl = [LeftControl, RightControl]

alt : List(Seam.Key)
alt = [LeftAlt, RightAlt]

shift : List(Seam.Key)
shift = [LeftShift, RightShift]

# The step that presses S after a step that held `before`.
press_s : Shortcut.Command, { before : List(Seam.Key), held : List(Seam.Key), pressed : List(Seam.Key) } -> List(U16)
press_s = |command, { before, held, pressed }| {
	step = |shortcut, keys| shortcut.update({ input: { ..Seam.input, held: keys.held.map(Seam.key_code), pressed: keys.pressed.map(Seam.key_code).append(83) }, keys: [83], command })
	step(step(Shortcut.idle, { held: before, pressed: [] }).shortcut, { held, pressed }).fired
}

## The command key counts when it is held, when it went up in the step of the key, and when it went down and up in it.
expect {
	cases = [{ before: [], held: [LeftSuper], pressed: [] }, { before: [RightSuper], held: [], pressed: [] }, { before: [], held: [], pressed: [LeftSuper] }, { before: [], held: [], pressed: [] }]
	cases.map(|each| press_s(CmdOrCtrl, each)) == [[83], [83], [83], []]
}

## Each system has its own command key. AltGr fires nothing, also when it goes up in the step of the key.
expect {
	down = |key| { before: [], held: [key], pressed: [] }
	fired = |system| [LeftSuper, LeftControl].map(|key| !press_s(OfSystem(system), down(key)).is_empty())
	altgr = [LeftControl, RightAlt]
	([MacOS, Windows, Other].map(fired), press_s(CmdOrCtrl, { before: altgr, held: [], pressed: [] }), press_s(CmdOrCtrl, { before: [], held: altgr, pressed: [] })) == ([[True, False], [False, True], [False, True]], [], [])
}

## Shift follows the same rule, so a quick Shift+Cmd+Z is not a Cmd+Z when Shift goes up first.
expect {
	quiet = { ..Seam.input, held: [], pressed: [] }
	press = |{ before, held, pressed }| {
		codes = |keys| keys.map(Seam.key_code)
		first = Shortcut.idle.update({ input: { ..quiet, held: codes(before) }, keys: [90], command: CmdOrCtrl }).shortcut
		{ fired, is_shifted, .. } = first.update({ input: { ..quiet, held: codes(held), pressed: codes(pressed).append(90) }, keys: [90], command: CmdOrCtrl })
		(fired, is_shifted)
	}
	cases = [{ before: [LeftSuper, RightShift], held: [LeftSuper], pressed: [] }, { before: [], held: [LeftSuper, LeftShift], pressed: [] }, { before: [], held: [LeftSuper], pressed: [LeftShift] }, { before: [], held: [LeftSuper], pressed: [] }]
	cases.map(press) == [([90], True), ([90], True), ([90], True), ([90], False)]
}

## A key with the command key and Alt is apart from `fired`, by the same rule for a modifier that goes up first.
expect {
	codes = |keys| keys.map(Seam.key_code)
	press = |held| {
		{ fired, fired_with_alt, .. } = Shortcut.idle.update({ input: { ..Seam.input, held: codes(held), pressed: [80] }, keys: [80], command: CmdOrCtrl })
		(fired, fired_with_alt)
	}
	[[LeftSuper, LeftAlt], [LeftControl, RightAlt], [LeftSuper], [LeftAlt]].map(press) == [([], [80]), ([], [80]), ([80], []), ([], [])]
}
