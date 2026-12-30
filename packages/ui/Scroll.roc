import Drag
import Focus
import Seam
import Ui
import Widget

## A Panel that scrolls its rows up and down, with a scrollbar thumb. The wheel
## scrolls the innermost Scroll Panel under the pointer, by `line` pixels per
## wheel step. Page Up, Page Down, Home and End act when the Panel has the
## focus. With `StickToBottom`, the view stays at the bottom as content grows,
## until the person scrolls up. Keep one Scroll in your Model for each
## scrolling Panel.
Scroll :: { id : U64, thumb : U64, line : F32, offset : F32, width : F32, seen : F32, content : F32, stick : [NoStick, Stuck, Loose], drag : Drag }.{

	## A Scroll at the top, with no sizes yet. `id` tags the Scroll Panel and
	## `thumb` tags the scrollbar thumb. `line` is the pixels per wheel step:
	## give the height of one row. In every font, a Text's line
	## height is its size. `StickToBottom` starts at the bottom.
	new : { id : U64, thumb : U64, line : F32, stick : [StickToBottom, NoStick] } -> Scroll
	new = |{ id, thumb, line, stick }| {
		id,
		thumb,
		line,
		offset: 0.0,
		width: 0.0,
		seen: 0.0,
		content: 0.0,
		stick: match stick {
			StickToBottom => Stuck
			NoStick => NoStick
		},
		drag: Drag.idle,
	}

	## Reads the sizes of the Scroll Panel from `results.ui.scroll`, then the
	## thumb drag, the wheel and, with the focus, the keys. The offset stays
	## inside the content. The sizes come from the frame before, so the view
	## follows new content one step after the content's size arrives.
	update : Scroll, { input : Widget.Input(_, _), results : Widget.Results(_, _), focus : Focus } -> Scroll
	update = |scroll, { input, results, focus }| {
		sized = match results.ui.scroll.find_first(|row| row.id == scroll.id) {
			Ok(row) => { ..scroll, width: row.view.width, seen: row.view.height, content: row.content.height }
			Err(_) => scroll
		}
		{ max, travel, .. } = bar(sized)
		stuck = match sized.stick {
			Stuck => max
			NoStick => sized.offset
			Loose => sized.offset
		}
		at = input.pointer.y
		dragged = match sized.drag.moved({ input, at }) {
			Moved({ start, by }) if travel > 0.0 => start + by * max / travel
			_ => stuck
		}
		is_grabbed = Seam.is_button_pressed(input, Left) and Widget.hit(results) == Over(sized.thumb)
		drag = sized.drag.next({ input, at, start: dragged, is_grabbed })
		under = results.ui.over.find_first(|id| results.ui.scroll.any(|row| row.id == id))
		wheeled = if (under == Ok(sized.id)) dragged - input.pointer.wheel.dy * sized.line else dragged
		keyed =
			if !focus.is_on(sized.id) {
				wheeled
			} else if Seam.is_key_pressed(input, Home) {
				0.0
			} else if Seam.is_key_pressed(input, End) {
				max
			} else if Seam.is_key_pressed(input, PageUp) {
				wheeled - sized.seen
			} else if Seam.is_key_pressed(input, PageDown) {
				wheeled + sized.seen
			} else {
				wheeled
			}
		clamped = keyed.max(0.0).min(max)
		stick = match sized.stick {
			NoStick => NoStick
			Stuck => if (clamped >= max) Stuck else Loose
			Loose => if (clamped >= max) Stuck else Loose
		}
		{ ..sized, offset: clamped, drag, stick }
	}

	## The pixels scrolled down from the top.
	offset : Scroll -> F32
	offset = |scroll| scroll.offset

	## The size of the Scroll Panel in the frame before, in pixels. It is 0
	## until the first one arrives.
	view_size : Scroll -> { width : F32, height : F32 }
	view_size = |scroll| { width: scroll.width, height: scroll.seen }

	## True when the content is higher than the Panel. Before that, a Panel that
	## seldom scrolls can leave out its `track`.
	is_long : Scroll -> Bool
	is_long = |scroll| scroll.content > scroll.seen

	## The height of the content that the next view draws. Give it before a `reveal`
	## of a part that no view had yet. It changes nothing before the first size arrives.
	with_content : Scroll, F32 -> Scroll
	with_content = |scroll, content| if (scroll.seen == 0.0) scroll else { ..scroll, content }

	## Scrolls just far enough to show the part of the content from `top` to
	## `top + height`. A part that shows already moves nothing.
	reveal : Scroll, { top : F32, height : F32 } -> Scroll
	reveal = |scroll, { top, height }| {
		{ max, .. } = bar(scroll)
		{ ..scroll, offset: scroll.offset.max(top + height - scroll.seen).min(top).max(0.0).min(max) }
	}

	## Scrolls down by `pixels`, or up for a number below 0, and stops at the ends
	## of the content.
	moved_by : Scroll, F32 -> Scroll
	moved_by = |scroll, pixels| { ..scroll, offset: (scroll.offset + pixels).max(0.0).min(bar(scroll).max) }

	## True while the view sticks to the bottom.
	is_stuck : Scroll -> Bool
	is_stuck = |scroll| scroll.stick == Stuck

	## A Row of `width` and `height`: the Scroll Panel that holds `rows`, then
	## the `track`.
	view : Scroll, { rows : List(Ui.Node), width : Ui.Sizing, height : Ui.Sizing, theme : Ui.Theme } -> Ui.Node
	view = |scroll, { rows, width, height, theme }| {
		rows_panel = Panel({ ..Ui.default_panel, id: scroll.id, width: Ui.grow, height: Ui.grow, direction: Col, background: theme.surface, overflow: Scroll({ x: 0.0, y: -scroll.offset }) }, rows)
		Panel({ ..Ui.default_panel, width, height }, [rows_panel, scroll.track(theme)])
	}

	## A track 8 pixels wide that holds the scrollbar thumb, for a Scroll Panel
	## that you build yourself. Put it beside the Panel. The thumb is
	## `theme.detail_text` while dragged, else the colour of `theme.border`, and
	## never less than 16 pixels high.
	track : Scroll, Ui.Theme -> Ui.Node
	track = |scroll, theme| {
		{ top, height, .. } = bar(scroll)
		thumb_color = if (scroll.drag.is_dragging()) theme.detail_text else theme.border.color
		thumb = Panel({ ..Ui.default_panel, id: scroll.thumb, width: Fixed(8.0), height: Fixed(height), radius: 4.0, background: thumb_color }, [])
		Panel({ ..Ui.default_panel, width: Fixed(8.0), height: Ui.grow, direction: Col, pad: { left: 0.0, right: 0.0, top, bottom: 0.0 }, background: theme.surface }, [thumb])
	}

	## Two Scrolls are equal when their states are equal.
	is_eq : _
}

bar : Scroll -> { height : F32, top : F32, travel : F32, max : F32 }
bar = |scroll| {
	max = (scroll.content - scroll.seen).max(0.0)
	height = if (scroll.content > scroll.seen) (scroll.seen * scroll.seen / scroll.content).max(16.0) else scroll.seen
	travel = scroll.seen - height
	top = if (max > 0.0) scroll.offset / max * travel else 0.0
	{ height, top, travel, max }
}

thumb_height : Scroll -> Ui.Sizing
thumb_height = |scroll|
	match scroll.view({ rows: [], width: Fixed(420.0), height: Fixed(108.0), theme: Ui.dark }) {
		Panel(_, [_, Panel(_, [Panel(thumb, [])])]) => thumb.height
		_ => crash "thumb_height: the view has no thumb"
	}

log = Scroll.new({ id: 5, thumb: 6, line: 18.0, stick: StickToBottom })

sized : F32, List(U64) -> Seam.TestResults
sized = |content, over| { ..Seam.results, ui: { over, scroll: [{ id: 5, view: { width: 412.0, height: 108.0 }, content: { width: 412.0, height: content } }] } }

wheel : F32 -> Seam.TestInput
wheel = |dy| { ..Seam.input, pointer: { ..Seam.input.pointer, wheel: { dx: 0.0, dy } } }

key : Seam.Key -> Seam.TestInput
key = |pressed| { ..Seam.input, pressed: [Seam.key_code(pressed)] }

settle : Scroll, Seam.TestInput, Seam.TestResults -> Scroll
settle = |scroll, input, results| scroll.update({ input, results, focus: Focus.none })

bottom = settle(log, Seam.input, sized(216.0, []))

## A stuck log starts at the bottom when the first sizes arrive.
expect (bottom.offset(), bottom.is_stuck()) == (108.0, Bool.True)

## A stuck log follows the bottom when the content grows.
expect settle(bottom, Seam.input, sized(234.0, [])).offset() == 126.0

## The wheel moves by one line per step of dy, and scrolling up unsticks.
expect {
	up = settle(bottom, wheel(1.0), sized(216.0, [5]))
	(up.offset(), up.is_stuck()) == (90.0, Bool.False)
}

## A loose log keeps its offset when the content grows, and the bottom sticks again.
expect {
	up = settle(bottom, wheel(1.0), sized(216.0, [5]))
	(settle(up, Seam.input, sized(252.0, [])).offset(), settle(up, wheel(-1.0), sized(216.0, [5])).is_stuck()) == (90.0, Bool.True)
}

## The wheel goes to the innermost Scroll Panel under the pointer only.
expect {
	outer = Scroll.new({ id: 7, thumb: 8, line: 18.0, stick: NoStick })
	rows = [{ id: 5, view: { width: 412.0, height: 108.0 }, content: { width: 412.0, height: 216.0 } }, { id: 7, view: { width: 500.0, height: 300.0 }, content: { width: 500.0, height: 900.0 } }]
	results = { ..Seam.results, ui: { over: [99, 5, 7], scroll: rows } }
	(settle(bottom, wheel(1.0), results).offset(), settle(outer, wheel(-1.0), results).offset()) == (90.0, 0.0)
}

## The offset stays inside the content.
expect (settle(bottom, wheel(100.0), sized(216.0, [5])).offset(), settle(bottom, wheel(-100.0), sized(216.0, [5])).offset()) == (0.0, 108.0)

## The keys act only on the focused log.
expect {
	focused = |scroll, pressed| scroll.update({ input: key(pressed), results: sized(216.0, []), focus: Focus.on(5) })
	top = focused(bottom, Home)
	actual = [top.offset(), focused(top, PageDown).offset(), focused(bottom, PageUp).offset(), focused(top, End).offset(), settle(bottom, key(Home), sized(216.0, [])).offset()]
	actual == [0.0, 108.0, 0.0, 108.0, 108.0]
}

# A step with the pointer at `y` and the Panels under it.
thumb_step : Scroll, { y : F32, left : [Press, Hold, Release, Tap, LostFocus], over : List(U64) } -> Scroll
thumb_step = |scroll, { y, left, over }| settle(scroll, Drag.input_at({ x: 0.0, y }, left), sized(216.0, over))

## The thumb drag moves the offset by max / travel per pixel, also in the step of the release, and then stops.
expect {
	grabbed = thumb_step(bottom, { y: 177.0, left: Press, over: [6] })
	moved = thumb_step(grabbed, { y: 150.0, left: Hold, over: [] })
	let_go = thumb_step(grabbed, { y: 150.0, left: Release, over: [] })
	[moved, let_go, thumb_step(let_go, { y: 100.0, left: LostFocus, over: [] })].map(|scroll| scroll.offset()) == [54.0, 54.0, 54.0]
}

## A tap on the thumb drags nothing, also when the next step presses elsewhere.
expect {
	tapped = thumb_step(bottom, { y: 177.0, left: Tap, over: [6] })
	pressed = thumb_step(tapped, { y: 100.0, left: Press, over: [5] })
	[tapped, pressed, thumb_step(pressed, { y: 50.0, left: Hold, over: [] })].map(|scroll| scroll.offset()) == [108.0, 108.0, 108.0]
}

## Only content that is higher than the Panel is long. Before the first sizes it is not.
expect [log, settle(log, Seam.input, sized(108.0, [])), settle(log, Seam.input, sized(109.0, []))].map(|scroll| scroll.is_long()) == [False, False, True]

## Content shorter than the view: no scroll, a full thumb, and still stuck.
expect {
	short = settle(log, wheel(-3.0), sized(54.0, [5]))
	(short.offset(), thumb_height(short), short.is_stuck()) == (0.0, Fixed(108.0), Bool.True)
}

## A very long log keeps a thumb of 16 pixels.
expect thumb_height(settle(log, Seam.input, sized(2160.0, []))) == Fixed(16.0)

## A missing row keeps the last sizes.
expect settle(bottom, Seam.input, Seam.results).offset() == 108.0

## The view: the Scroll offset, the track padding and the tagged thumb.
expect {
	half = settle(bottom, wheel(3.0), sized(216.0, [5]))
	match half.view({ rows: [], width: Fixed(420.0), height: Fixed(108.0), theme: Ui.dark }) {
		Panel(_, [Panel(rows_panel, []), Panel(track, [Panel(thumb, [])])]) => (rows_panel.id, rows_panel.overflow, track.pad.top, thumb.id) == (5, Scroll({ x: 0.0, y: -54.0 }), 27.0, 6)
		_ => Bool.False
	}
}

## reveal scrolls the least that shows the part, and stays inside the content.
expect {
	at = |scroll, top| scroll.reveal({ top, height: 18.0 }).offset()
	top = settle(bottom, wheel(100.0), sized(216.0, [5]))
	[at(top, 90.0), at(top, 108.0), at(bottom, 36.0), at(bottom, 150.0), at(top, 900.0)] == [0.0, 18.0, 36.0, 108.0, 108.0]
}

## view_size is 0 until the first size arrives.
expect (log.view_size(), bottom.view_size()) == ({ width: 0.0, height: 0.0 }, { width: 412.0, height: 108.0 })
