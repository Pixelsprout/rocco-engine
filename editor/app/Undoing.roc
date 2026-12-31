import Panes
import editor.Shell
import pf.Input
import pf.Key
import pf.Vocabulary
import ui.Widget

## What the input of a step means for the undo history.
Undoing := [].{

	## Typed text is the last thing that the person did, so the undo keys drop it
	## first and a redo waits for it. An edit without any gives way, because its field
	## would keep the number from before the undo.
	of_keys : { fired : List(U16), is_shifted : Bool, system : Widget.System, history : Panes.History, widgets : Panes.Widgets } -> { way : [Stay, Undo, Redo], widgets : Panes.Widgets }
	of_keys = |{ fired, is_shifted, system, history, widgets }| {
		# A filter has no undo of its own, and its keys must not change the Prefab.
		if widgets.assets.is_editing() or widgets.tree_filter.is_editing() {
			return { way: Stay, widgets }
		}
		is_typed = widgets.name.is_changed() or widgets.number.is_changed()
		ended = { ..widgets, name: widgets.name.cancel(), number: widgets.number.cancel() }
		is_z = fired.contains(Key.code(Z))
		# Y with the command key is no redo on macOS.
		is_redo = if (is_z) is_shifted else !fired.is_empty() and system != MacOS
		if is_redo {
			if (is_typed or history.redo == Nothing) { way: Stay, widgets } else { way: Redo, widgets: ended }
		} else if is_z and is_typed {
			{ way: Stay, widgets: ended }
		} else if is_z and history.undo != Nothing {
			{ way: Undo, widgets: ended }
		} else {
			{ way: Stay, widgets }
		}
	}

	## A step goes on with a gesture while the button or the key of the step before is
	## still down, and in the step in which the button goes up. A press starts a new one.
	gesture : Vocabulary.Input -> Shell.Gesture
	gesture = |{ held, pressed, pointer, .. }| {
		modifiers = [LeftShift, RightShift, LeftControl, RightControl, LeftAlt, RightAlt, LeftSuper, RightSuper].map(Key.code)
		keys = |codes| codes.drop_if(|code| modifiers.contains(code))
		is_dragging = !pointer.held.is_empty() or !pointer.released.is_empty()
		is_new = if (is_dragging) !pointer.pressed.is_empty() else keys(held).is_empty() or !keys(pressed).is_empty()
		if (is_new) New else Same
	}
}

## A held button or key goes on with its gesture until it goes up. A new press starts another one, and a modifier alone is no gesture.
expect {
	point = |{ held, pressed, released }| { ..Input.empty, pointer: { ..Input.empty.pointer, held, pressed, released } }
	keys = |{ held, pressed }| { ..Input.empty, held: held.map(Key.code), pressed: pressed.map(Key.code) }
	new = [
		Input.empty,
		point({ held: [0], pressed: [0], released: [] }),
		point({ held: [], pressed: [0], released: [0] }),
		keys({ held: [Right], pressed: [Right] }),
		keys({ held: [LeftSuper, LeftShift], pressed: [] }),
	]
	same = [
		point({ held: [0], pressed: [], released: [] }),
		point({ held: [], pressed: [], released: [0] }),
		{ ..point({ held: [0], pressed: [], released: [] }), pressed: [Key.code(LeftShift)] },
		keys({ held: [Right], pressed: [] }),
		keys({ held: [Right, LeftShift], pressed: [LeftShift] }),
	]
	(new.map(Undoing.gesture), same.map(Undoing.gesture)) == (new.map(|_| New), same.map(|_| Same))
}
