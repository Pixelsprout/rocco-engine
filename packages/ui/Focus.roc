import Seam
import Ui
import Widget

## Which tagged Panel the keys act on. The engine has no focus, and this is not
## the window's focus. Keep one Focus in your Model, and give `update` the ids
## that take the focus, in Tab order.
Focus :: [Focused(U64), Unfocused].{

	## No Panel has the focus.
	none : Focus
	none = Unfocused

	## The Panel with `id` has the focus.
	on : U64 -> Focus
	on = |id| Focused(id)

	## Moves the focus and gives the clicks of the keys. Enter or Space gives
	## `Clicked` for the focused id, if `order` holds it. Then Tab moves the
	## focus forward one id in `order`, and Shift-Tab moves it back one. Both
	## ends wrap. A Tab from no focus, or from an id that left `order`, goes to
	## the first id, and a Shift-Tab goes to the last. An empty `order` clears
	## the focus.
	update : Focus, { input : Widget.Input(_, _), order : List(U64) } -> { focus : Focus, events : List(Widget.Event) }
	update = |focus, { input, order }| {
		is_activated = Seam.is_key_pressed(input, Enter) or Seam.is_key_pressed(input, Space)
		events = match focus {
			Focused(id) => if (is_activated and order.contains(id)) [Clicked(id)] else []
			Unfocused => []
		}
		next =
			if order.is_empty() {
				Unfocused
			} else if Seam.is_key_pressed(input, Tab) {
				is_back = Seam.is_key_held(input, LeftShift) or Seam.is_key_held(input, RightShift)
				focus.move({ order, way: if (is_back) Back else Forward })
			} else {
				focus
			}
		{ focus: next, events }
	}

	## Moves the focus one id along `order`. Both ends wrap. From no focus, or
	## from an id that is not in `order`, `Forward` goes to the first id and
	## `Back` to the last. An empty `order` clears the focus.
	move : Focus, { order : List(U64), way : [Forward, Back] } -> Focus
	move = |focus, { order, way }| {
		found = match focus {
			Focused(id) => order.find_first_index(|each| each == id)
			Unfocused => Err(NotFound)
		}
		neighbour = match (found, way) {
			(Ok(at), Forward) => order.get(at + 1)
			(Ok(at), Back) if at > 0 => order.get(at - 1)
			_ => Err(OutOfBounds)
		}
		end = if (way == Forward) order.first() else order.last()
		match (neighbour, end) {
			(Ok(id), _) => Focused(id)
			(Err(_), Ok(id)) => Focused(id)
			(Err(_), Err(_)) => Unfocused
		}
	}

	## True when the Panel with `id` has the focus.
	is_on : Focus, U64 -> Bool
	is_on = |focus, id| match focus {
		Focused(focused) => focused == id
		Unfocused => Bool.False
	}

	## Two Focus values are equal when they name the same Panel.
	is_eq : _
}

order = [1, 2, 4, 5]

keys : { held : List(Seam.Key), pressed : List(Seam.Key) } -> Seam.TestInput
keys = |{ held, pressed }| { ..Seam.input, held: held.map(Seam.key_code), pressed: pressed.map(Seam.key_code) }

## Tab from no focus goes to the first id.
expect Focus.none.update({ input: keys({ held: [], pressed: [Tab] }), order }).focus == Focus.on(1)

## Shift-Tab from no focus goes to the last id.
expect Focus.none.update({ input: keys({ held: [LeftShift], pressed: [Tab] }), order }).focus == Focus.on(5)

## Tab wraps from the last id to the first.
expect Focus.on(5).update({ input: keys({ held: [], pressed: [Tab] }), order }).focus == Focus.on(1)

## Shift-Tab moves back one, and Right Shift works as Left Shift.
expect Focus.on(4).update({ input: keys({ held: [RightShift], pressed: [Tab] }), order }).focus == Focus.on(2)

## A Tab from an id that left the order goes to the first id.
expect Focus.on(12).update({ input: keys({ held: [], pressed: [Tab] }), order }).focus == Focus.on(1)

## An empty order clears the focus.
expect Focus.on(4).update({ input: keys({ held: [], pressed: [Tab] }), order: [] }) == { focus: Focus.none, events: [] }

## Enter and Space click the focused id.
expect [Enter, Space].map(|key| Focus.on(4).update({ input: keys({ held: [], pressed: [key] }), order }).events) == [[Clicked(4)], [Clicked(4)]]

## Enter with no focus clicks nothing.
expect Focus.none.update({ input: keys({ held: [], pressed: [Enter] }), order }).events == []

## Enter and Tab in one step click the old focus and then move.
expect Focus.on(2).update({ input: keys({ held: [], pressed: [Enter, Tab] }), order }) == { focus: Focus.on(4), events: [Clicked(2)] }

## move goes one id along the order and wraps at both ends. An empty order clears the focus.
expect {
	moved = |from, way| Focus.on(from).move({ order, way })
	[moved(2, Forward), moved(5, Forward), moved(2, Back), moved(1, Back), moved(9, Back), Focus.on(2).move({ order: [], way: Back })] == [Focus.on(4), Focus.on(1), Focus.on(1), Focus.on(5), Focus.on(5), Focus.none]
}

## is_on names the focused id only.
expect (Focus.on(4).is_on(4), Focus.on(4).is_on(5), Focus.none.is_on(4)) == (Bool.True, Bool.False, Bool.False)
