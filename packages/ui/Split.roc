import Button
import Focus
import Seam
import Ui
import Widget

## Two Panes with a handle between them that the person drags. Keep one Split
## in your Model for each handle. A Pane can hold another Split, on the same
## axis or on the other one.
##
## The host gives a game no Panel sizes, so you give `size`: the pixels that
## the Split has along its axis. For a Split of the whole window it is the
## width or the height of `Input.window`. For a nested one, take it from the
## `sizes` of the outer Split.
Split :: { handle : U64, axis : [Row, Col], ratio : F32, min : { first : F32, second : F32 }, drag : [Idle, Dragging({ from : F32, first : F32 })] }.{

	## `handle` tags the handle. A `Row` puts the Panes side by side, and a
	## `Col` puts the first one above the second. `ratio` is the part of the
	## room, without the 6 pixels of the handle, that the first Pane gets, from 0 to 1. `min`
	## has the fewest pixels of each Pane.
	new : { handle : U64, axis : [Row, Col], ratio : F32, min : { first : F32, second : F32 } } -> Split
	new = |{ handle, axis, ratio, min }| { handle, axis, ratio, min, drag: Idle }

	## Moves the handle with the pointer while the left button is held. The
	## drag goes on when the pointer leaves the handle or the window, and each
	## Pane keeps its minimum. Only a drag changes the ratio, so a window that
	## shrinks and grows again gets its old Panes back.
	update : Split, { input : Widget.Input(_, _), results : Widget.Results(_, _), size : F32 } -> Split
	update = |split, { input, results, size }| {
		pointer = if (split.axis == Row) input.pointer.x else input.pointer.y
		is_held = Seam.is_button_held(input, Left)
		moved = match split.drag {
			Dragging({ from, first }) if is_held or Seam.is_button_released(input, Left) => place(split, { size, first: first + pointer - from })
			_ => split
		}
		drag =
			if !is_held {
				Idle
			} else if Seam.is_button_pressed(input, Left) {
				if (Widget.hit(results) == Over(split.handle)) Dragging({ from: pointer, first: moved.sizes(size).first }) else Idle
			} else {
				split.drag
			}
		{ ..moved, drag }
	}

	## The pixels of each Pane along the axis, for a Split of `size` pixels.
	## If both minimums do not fit, each Pane gets a part of the room in the
	## proportion of its minimum.
	sizes : Split, F32 -> { first : F32, second : F32 }
	sizes = |{ ratio, min, .. }, size| {
		room = (size - handle_size).max(0.0)
		least = min.first + min.second
		first =
			if room <= least {
				if (least > 0.0) room * min.first / least else 0.0
			} else {
				# Whole pixels keep the text of the second Pane sharp.
				(room * ratio + 0.5).div_floor_by(1.0).max(min.first).min(room - min.second)
			}
		{ first, second: room - first }
	}

	## The two Panes with the handle between them. It fills its parent on both
	## axes, so put it in a Panel with a size. A Pane squeezes its child as any
	## Panel does, and does not cut what is too large.
	## The handle has `theme.window`, with a grip in the colour of
	## `theme.border`, in `theme.detail_text` under the pointer and in
	## `theme.accent` while dragged.
	view : Split, { first : Ui.Node, second : Ui.Node, size : F32, buttons : Button, theme : Ui.Theme } -> Ui.Node
	view = |split, { first, second, size, buttons, theme }| {
		along = |pixels, config| if (split.axis == Row) { ..config, width: Fixed(pixels) } else { ..config, height: Fixed(pixels) }
		across = |pixels, config| if (split.axis == Row) { ..config, height: Fixed(pixels) } else { ..config, width: Fixed(pixels) }
		fill = { ..Ui.default_panel, width: Ui.grow, height: Ui.grow }
		colors = { ..theme, button: theme.border.color, hover: theme.detail_text, pressed: theme.accent }
		at_rest = buttons.panel({ id: split.handle, width: Ui.grow, theme: colors, focus: Focus.none }).background
		grip = { ..Ui.default_panel, radius: 1.0, background: if (split.drag == Idle) at_rest else theme.accent }
		handle = { ..fill, id: split.handle, background: theme.window, child_align: { x: Center, y: Center } }
		Panel(
			{ ..fill, direction: split.axis },
			[
				# Clay reads a Fixed size of 0 as no limit. It never squeezes the
				# children of a Clip Panel, so a Pane must not clip.
				Panel(along(split.sizes(size).first.max(1.0), fill), [first]),
				Panel(along(handle_size, handle), [Panel(along(2.0, across(32.0, grip)), [])]),
				Panel(fill, [second]),
			],
		)
	}

	## Two Splits are equal when their states are equal.
	is_eq : _
}

# A place that shows no change keeps the ratio, so a press alone never
# writes the size that a small window forced.
place : Split, { size : F32, first : F32 } -> Split
place = |split, { size, first }| {
	{ min, .. } = split
	room = size - handle_size
	wanted = first.max(min.first).min(room - min.second)
	if (room <= min.first + min.second or wanted == split.sizes(size).first) split else { ..split, ratio: wanted / room }
}

# The width in pixels of the handle, which lies between the two Panes.
handle_size : F32
handle_size = 6.0

# 400 pixels of room, half for each Pane.
halves = Split.new({ handle: 7, axis: Row, ratio: 0.5, min: { first: 100.0, second: 50.0 } })

size : F32
size = 406.0

at : { x : F32, y : F32 }, [Press, Hold, Release, Tap, LostFocus] -> Seam.TestInput
at = |{ x, y }, left| {
	button = [Seam.button_code(Left)]
	pointer = { ..Seam.input.pointer, x, y }
	{
		..Seam.input,
		pointer: match left {
			Press => { ..pointer, held: button, pressed: button }
			Hold => { ..pointer, held: button }
			Release => { ..pointer, released: button }
			Tap => { ..pointer, pressed: button, released: button }
			LostFocus => pointer
		},
	}
}

over : List(U64) -> Seam.TestResults
over = |ids| { ..Seam.results, ui: { over: ids, scroll: [] } }

send : Split, { input : Seam.TestInput, over : List(U64), size : F32 } -> Split
send = |split, { input, over: ids, size: pixels }| split.update({ input, results: over(ids), size: pixels })

grabbed : Split
grabbed = send(halves, { input: at({ x: 203.0, y: 10.0 }, Press), over: [7], size })

# Where the first Pane ends after a held move to `x`, away from the handle.
dragged_to : F32 -> F32
dragged_to = |x| send(grabbed, { input: at({ x, y: 900.0 }, Hold), over: [], size }).sizes(size).first

## The ratio divides the room that the handle leaves.
expect (halves.sizes(size), halves.sizes(1006.0)) == ({ first: 200.0, second: 200.0 }, { first: 500.0, second: 500.0 })

## A drag moves the handle by as much as the pointer, also away from the handle.
expect [203.0, 233.0, 163.0].map(dragged_to) == [200.0, 230.0, 160.0]

## A drag past a minimum or out of the window stops there, and follows the pointer again on the way back.
expect {
	out = [-500.0, 5000.0].map(|x| send(grabbed, { input: at({ x, y: 0.0 }, Hold), over: [], size }))
	back = out.map(|split| send(split, { input: at({ x: 213.0, y: 0.0 }, Hold), over: [], size }))
	[out, back].map(|splits| splits.map(|split| split.sizes(size).first)) == [[100.0, 350.0], [210.0, 210.0]]
}

## The release keeps its last move and ends the drag. A lost focus ends it where it was.
expect {
	ends = [Release, LostFocus].map(|left| send(grabbed, { input: at({ x: 233.0, y: 0.0 }, left), over: [], size }))
	later = ends.map(|split| send(split, { input: at({ x: 300.0, y: 0.0 }, Hold), over: [7], size }))
	(ends.map(|split| split.drag != Idle), later.map(|split| split.sizes(size).first)) == ([False, False], [230.0, 200.0])
}

## A press beside the handle drags nothing. Neither does a tap, or a press elsewhere after it.
expect {
	beside = send(halves, { input: at({ x: 100.0, y: 0.0 }, Press), over: [9], size })
	tapped = send(halves, { input: at({ x: 203.0, y: 0.0 }, Tap), over: [7], size })
	pressed = send(tapped, { input: at({ x: 100.0, y: 0.0 }, Press), over: [9], size })
	[beside, tapped, pressed].map(|split| send(split, { input: at({ x: 300.0, y: 0.0 }, Hold), over: [], size })) == [halves, halves, halves]
}

## A Col follows the y of the pointer.
expect {
	col = Split.new({ handle: 7, axis: Col, ratio: 0.5, min: { first: 100.0, second: 50.0 } })
	held = send(col, { input: at({ x: 10.0, y: 203.0 }, Press), over: [7], size })
	send(held, { input: at({ x: 300.0, y: 243.0 }, Hold), over: [], size }).sizes(size).first == 240.0
}

## A size too small for both minimums divides them 2 to 1, and never gives a negative one.
expect [96.0, 6.0, 0.0].map(|small| halves.sizes(small)) == [{ first: 60.0, second: 30.0 }, { first: 0.0, second: 0.0 }, { first: 0.0, second: 0.0 }]

## A window that shrinks and grows again gets its old Panes back, also when the person pressed the handle or dragged it in a window too small to move it.
expect {
	small = |pixels| {
		held = send(halves, { input: at({ x: 100.0, y: 0.0 }, Press), over: [7], size: pixels })
		still = send(held, { input: at({ x: 100.0, y: 0.0 }, Hold), over: [7], size: pixels })
		if (pixels == 96.0) send(still, { input: at({ x: 80.0, y: 0.0 }, Hold), over: [], size: pixels }) else still
	}
	[96.0, 166.0].map(|pixels| small(pixels).sizes(size).first) == [200.0, 200.0]
}

## A window that changes its size during a drag keeps the first Pane under the pointer.
expect send(grabbed, { input: at({ x: 213.0, y: 0.0 }, Hold), over: [], size: 606.0 }).sizes(606.0).first == 210.0

## A drag of an inner handle leaves the outer Split alone, and an outer drag gives the inner one its new size.
expect {
	inner = Split.new({ handle: 8, axis: Row, ratio: 0.5, min: { first: 20.0, second: 20.0 } })
	step = |{ outer, inner: before }, { input, ids }| {
		next = send(outer, { input, over: ids, size })
		{ outer: next, inner: send(before, { input, over: ids, size: next.sizes(size).second }) }
	}
	start = { outer: halves, inner }
	inside = step(step(start, { input: at({ x: 306.0, y: 0.0 }, Press), ids: [8] }), { input: at({ x: 326.0, y: 0.0 }, Hold), ids: [8] })
	outside = step(step(start, { input: at({ x: 203.0, y: 0.0 }, Press), ids: [7] }), { input: at({ x: 253.0, y: 0.0 }, Hold), ids: [] })
	seen = |{ outer, inner: split }| {
		room = outer.sizes(size)
		[room.first, room.second, split.sizes(room.second).first]
	}
	[seen(inside), seen(outside)] == [[200.0, 200.0, 117.0], [250.0, 150.0, 72.0]]
}

## The view gives the first Pane its pixels, and the handle its id and the accent while dragged. The Panes do not clip, so a list inside one can get narrower.
expect {
	node = Ui.Node.Text(Ui.label("Pane"))
	seen = |split|
		match split.view({ first: node, second: node, size, buttons: Button.idle, theme: Ui.dark }) {
			Panel({ direction, .. }, [Panel(first, _), Panel(handle, [Panel(grip, _)]), Panel(second, _)]) if first.overflow == Visible and second.overflow == Visible => (direction, [first.width, handle.width, second.width], handle.id, grip.background)
			_ => crash "the view is two Panes that do not clip, and a handle"
		}
	pixels = [Fixed(200.0), Fixed(6.0), Ui.grow]
	(seen(halves), seen(grabbed)) == ((Row, pixels, 7, Ui.dark.border.color), (Row, pixels, 7, Ui.dark.accent))
}
