import Button
import Drag
import Focus
import KeyRepeat
import Scroll
import Seam
import Ui
import Widget

## A scrolling list of indented rows with one selected. You build the rows and
## keep the selected id in your Model, so the tree can show anything that
## nests. Keep one TreeView in your Model for each tree. It draws only the rows
## that show, so a list of thousands costs little more than a short one.
TreeView :: { id : U64, scroll : Scroll, repeat : KeyRepeat }.{

	## One line of the tree.
	##
	## - `id`: tags the row. Give each row its own. A row with the id 0 takes no
	##   click, and its label has the colour `theme.quiet_text`.
	## - `depth`: how far the row is indented. A row at the root has 0.
	## - `mark`: the colour of the square before the label.
	## - `detail`: a short text at the right edge, such as a kind.
	Row : { id : U64, label : Str, depth : U64, mark : Ui.Rgba, detail : Str }

	## `id` tags the list and takes the focus. `thumb` tags the scrollbar thumb.
	new : { id : U64, thumb : U64 } -> TreeView
	new = |{ id, thumb }| { id, scroll: Scroll.new({ id, thumb, line: pitch, stick: NoStick }), repeat: KeyRepeat.idle }

	## Give it what `step` gets, the events of `Button.update` and
	## `Focus.update`, and the rows and the selected id that the last `view`
	## drew. `selection` is the row that the person picked. A click on a row
	## picks it and gives the tree the focus. With the focus, Up and Down pick
	## the row above or below, repeat while held and scroll to it, and Page Up,
	## Page Down, Home and End scroll.
	update : TreeView, { rows : List(Row), selected : [NoSelection, Selected(U64)], input : Widget.Input(_, _), results : Widget.Results(_, _), events : List(Widget.Event), focus : Focus, dt : F32 } -> { tree : TreeView, focus : Focus, selection : [Selected(U64), Unchanged] }
	update = |tree, { rows, selected, input, results, events, focus: before, dt }| {
		clicked = events.fold(
			Unchanged,
			|acc, event| match event {
				Clicked(id) if rows.any(|row| row.id == id) => Selected(id)
				_ => acc
			},
		)
		focus = if (clicked != Unchanged or events.contains(Clicked(tree.id))) Focus.on(tree.id) else before
		scroll = tree.scroll.update({ input, results, focus })
		keys = if (focus.is_on(tree.id)) [Seam.key_code(Up), Seam.key_code(Down)] else []
		{ repeat, fired } = tree.repeat.update({ input, keys, dt })
		still = { tree: { ..tree, scroll, repeat }, focus, selection: clicked }
		if fired.is_empty() {
			return still
		}
		start = match (clicked, selected) {
			(Selected(id), _) | (Unchanged, Selected(id)) => rows.find_first_index(|row| is_pickable(row) and row.id == id)
			(Unchanged, NoSelection) => Err(NotFound)
		}
		picked = fired.fold(start, |at, code| beside(rows, { at, way: if (code == Seam.key_code(Down)) Below else Above }))
		match picked {
			Ok(index) => {
				id = rows.get(index).map_ok(|row| row.id) ?? crash "TreeView.update: the picked row is in the rows"
				shown = at_row(scroll, index)
				{ ..still, tree: { ..tree, scroll: shown, repeat }, selection: if (picked == start) clicked else Selected(id) }
			}
			Err(NotFound) => still
		}
	}

	## Scrolls just far enough to show the row `id`, for a row that something else
	## than the tree picked. A row that shows already, or that is not in `rows`,
	## moves nothing.
	reveal : TreeView, { rows : List(Row), id : U64 } -> TreeView
	reveal = |tree, { rows, id }| match rows.find_first_index(|row| row.id == id) {
		Ok(index) => { ..tree, scroll: at_row(tree.scroll, index) }
		Err(NotFound) => tree
	}

	## The list fills its parent on both axes, so put it in a Panel with a size.
	## The selected row has `theme.accent`. Each row takes 36 pixels: 34 and a
	## gap of 2. The Up and Down keys need no scrollbar. To show one, put
	## `scrollbar` beside the list in a `Row`.
	view : TreeView, { rows : List(Row), selected : [NoSelection, Selected(U64)], buttons : Button, theme : Ui.Theme } -> Ui.Node
	view = |tree, { rows, selected, buttons, theme }| {
		{ width, height } = tree.scroll.view_size()
		count = rows.len()
		# No size has arrived before the first layout, so guess a tall window.
		seen = if (height > 0.0) height else 2160.0
		# The rows can be fewer than in the frame that the offset comes from.
		offset = tree.scroll.offset().min(count.to_f32() * pitch - gap - height).max(0.0)
		first = (offset / pitch).to_u64_wrap()
		# A window that grows shows one more row before its size arrives.
		len = (seen / pitch).to_u64_wrap() + 3
		last = (first + len).min(count)
		flat = Button.themed(theme, Flat)
		active = Button.themed(theme, Active)
		drawn = rows.sublist({ start: first, len }).map(
			|row| {
				is_selected = is_pickable(row) and selected == Selected(row.id)
				row_view(row, { buttons, width, theme: if (is_selected) active else flat, state: if (is_selected) Active else Idle })
			},
		)
		Panel(
			{
				..Ui.default_panel,
				id: tree.id,
				direction: Col,
				gap,
				width: Ui.grow,
				height: Ui.grow,
				overflow: Scroll({ x: 0.0, y: -offset }),
			},
			List.join([space(first), drawn, space(count - last)]),
		)
	}

	## The track and the thumb of the list, 8 pixels wide. The person can drag
	## the thumb.
	scrollbar : TreeView, Ui.Theme -> Ui.Node
	scrollbar = |tree, theme| tree.scroll.track(theme)

	## Two TreeViews are equal when their states are equal.
	is_eq : _
}

row_height : F32
row_height = 34.0

gap : F32
gap = 2.0

pitch : F32
pitch = 36.0

at_row : Scroll, U64 -> Scroll
at_row = |scroll, index| scroll.reveal({ top: index.to_f32() * pitch, height: row_height })

is_pickable : TreeView.Row -> Bool
is_pickable = |row| row.id != 0

# The next row that takes a click. At the end of the rows it stays.
beside : List(TreeView.Row), { at : Try(U64, [NotFound]), way : [Above, Below] } -> Try(U64, [NotFound])
beside = |rows, { at, way }| {
	found = match (at, way) {
		(Ok(index), Below) => rows.drop_first(index + 1).find_first_index(is_pickable).map_ok(|offset| index + 1 + offset)
		(Ok(index), Above) => rows.take_first(index).find_last_index(is_pickable)
		(Err(NotFound), Below) => rows.find_first_index(is_pickable)
		(Err(NotFound), Above) => rows.find_last_index(is_pickable)
	}
	match found {
		Ok(index) => Ok(index)
		Err(NotFound) => at
	}
}

# Stands in for `count` rows that do not show. The list adds the last gap.
space : U64 -> List(Ui.Node)
space = |count| if (count == 0) [] else [Panel({ ..Ui.default_panel, height: Fixed(count.to_f32() * pitch - gap) }, [])]

# A `width` of 0 is not known yet, and leaves the label whole.
row_view : TreeView.Row, { buttons : Button, width : F32, theme : Ui.Theme, state : [Active, Idle] } -> Ui.Node
row_view = |{ id, label, depth, mark, detail }, { buttons, width, theme, state }| {
	(square, detail_color) = if (state == Active) (theme.on_accent, theme.detail_on_accent) else (mark, theme.detail_text)
	color = if (id == 0) theme.quiet_text else theme.text
	indent = 10.0 + 18.0 * depth.to_f32()
	name = Ui.text_in(theme.fonts.text, { str: label, size: Body, color })
	tail = Ui.text_in(theme.fonts.code, { str: detail, size: Small, color: detail_color })
	# The square, two gaps, the right pad and 2 pixels for the host's rounding.
	room = width - indent - 8.0 - 20.0 - 10.0 - 2.0 - Ui.measure_text(tail).width
	Panel(
		{
			..buttons.panel({ id, width: Ui.grow, theme, focus: Focus.none }),
			height: Fixed(row_height),
			gap: 10.0,
			pad: { left: indent, right: 10.0, top: 0.0, bottom: 0.0 },
		},
		[
			Widget.block({ size: 8.0, radius: 2.0, color: square }),
			Panel({ ..Ui.default_panel, width: Ui.grow }, [Text(if (width > 0.0) Ui.fit_text(name, room) else name)]),
			Text(tail),
		],
	)
}

tree = TreeView.new({ id: 40, thumb: 41 })

blue = Ui.srgb(0x4da3ff)

row : U64 -> TreeView.Row
row = |id| { id, label: "Row ${id.to_str()}", depth: 0, mark: blue, detail: "Draw" }

short = [row(1), { ..row(0), depth: 1 }, row(2), row(3)]

long : List(TreeView.Row)
long = List.repeat({}, 5000).map_with_index(|_, index| row(index + 1))

# A list 360 pixels high shows ten rows.
sized : List(TreeView.Row) -> Seam.TestResults
sized = |rows| {
	content = rows.len().to_f32() * 36.0 - 2.0
	{ ..Seam.results, ui: { over: [40], scroll: [{ id: 40, view: { width: 248.0, height: 360.0 }, content: { width: 248.0, height: content } }] } }
}

State : { tree : TreeView, focus : Focus, selected : [NoSelection, Selected(U64)] }

start : State
start = { tree, focus: Focus.none, selected: NoSelection }

send : State, { rows : List(TreeView.Row), input : Seam.TestInput, events : List(Widget.Event) } -> State
send = |{ tree: before, focus, selected }, { rows, input, events }| {
	after = before.update({ rows, selected, input, results: sized(rows), events, focus, dt: 0.0 })
	{
		tree: after.tree,
		focus: after.focus,
		selected: match after.selection {
			Selected(id) => Selected(id)
			Unchanged => selected
		},
	}
}

click : State, { rows : List(TreeView.Row), id : U64 } -> State
click = |state, { rows, id }| send(state, { rows, input: Seam.input, events: [Clicked(id)] })

press : State, { rows : List(TreeView.Row), key : Seam.Key } -> State
press = |state, { rows, key }| send(state, { rows, input: { ..Seam.input, pressed: [Seam.key_code(key)] }, events: [] })

# What the list holds: the height of the space above, the labels and the height
# of the space below.
drawn : State, List(TreeView.Row) -> { above : F32, labels : List(Str), below : F32 }
drawn = |state, rows|
	match state.tree.view({ rows, selected: state.selected, buttons: Button.idle, theme: Ui.dark }) {
		Panel(_, children) => children.fold(
			{ above: 0.0, labels: [], below: 0.0 },
			|acc, child| match child {
				Panel(_, [_, Panel(_, [Text(label)]), _]) => { ..acc, labels: acc.labels.append(label.str) }
				Panel({ height: Fixed(height), .. }, _) => if (acc.labels.is_empty()) { ..acc, above: height } else { ..acc, below: height }
				_ => acc
			},
		)
		Text(_) => crash "the view is a list"
	}

## A click on a row picks it and gives the tree the focus. Another click does neither.
expect {
	picked = click(start, { rows: short, id: 2 })
	other = click(start, { rows: short, id: 9 })
	(picked.selected, picked.focus, other.selected, other.focus) == (Selected(2), Focus.on(40), NoSelection, Focus.none)
}

## Down and Up skip a row that takes no click and stop at both ends.
expect {
	first = click(start, { rows: short, id: 1 })
	walk = |keys| keys.fold(first, |state, key| press(state, { rows: short, key })).selected
	[walk([Down]), walk([Down, Down]), walk([Down, Down, Down]), walk([Down, Up]), walk([Up])] == [Selected(2), Selected(3), Selected(3), Selected(1), Selected(1)]
}

## With no selection, Down picks the first row and Up the last.
expect {
	focused = { ..start, focus: Focus.on(40) }
	[Down, Up].map(|key| press(focused, { rows: short, key }).selected) == [Selected(1), Selected(3)]
}

## The arrows do nothing without the focus or with no rows.
expect [press(start, { rows: short, key: Down }), press({ ..start, focus: Focus.on(40) }, { rows: [], key: Down })].map(|state| state.selected) == [NoSelection, NoSelection]

## A held Down picks one row, waits and then repeats.
expect {
	held = { ..Seam.input, held: [Seam.key_code(Down)] }
	step = |before, { input, dt }| before.update({ rows: short, selected: NoSelection, input, results: sized(short), events: [], focus: Focus.on(40), dt })
	pressed = step(tree, { input: { ..held, pressed: held.held }, dt: 0.1 })
	waiting = step(pressed.tree, { input: held, dt: 0.1 })
	repeated = step(waiting.tree, { input: held, dt: 0.4 })
	[pressed.selection, waiting.selection, repeated.selection] == [Selected(1), Unchanged, Selected(1)]
}

## A long list draws the rows that show and keeps the height of the others.
expect {
	at_top = drawn(send(start, { rows: long, input: Seam.input, events: [] }), long)
	# Each space has a gap between it and the rows.
	total = |{ above, labels, below }| [above, below].keep_if(|height| height > 0.0).fold(labels.len().to_f32() * 36.0 - 2.0, |sum, height| sum + height + 2.0)
	bottom = drawn(press({ ..start, focus: Focus.on(40) }, { rows: long, key: End }), long)
	actual =
		\\top: ${Str.inspect((at_top.above, at_top.labels.first(), at_top.labels.len()))}
		\\bottom: ${Str.inspect((bottom.below, bottom.labels.last()))}
		\\heights: ${Str.inspect((total(at_top), total(bottom)))}
	actual ==
		\\top: (0, Ok("Row 1"), 13)
		\\bottom: (0, Ok("Row 5000"))
		\\heights: (179998, 179998)
}

## An arrow scrolls to the row that it picks.
expect {
	focused = { ..start, focus: Focus.on(40) }
	last = press(focused, { rows: long, key: Up })
	back = press(press(last, { rows: long, key: Home }), { rows: long, key: Up })
	(last.selected, drawn(last, long).labels.last(), back.selected, drawn(back, long).labels.contains("Row 4999")) == (Selected(5000), Ok("Row 5000"), Selected(4999), True)
}

## A list that gets shorter shows its last rows at once.
expect {
	bottom = press({ ..start, focus: Focus.on(40) }, { rows: long, key: End })
	drawn(bottom, short).labels == ["Row 1", "Row 0", "Row 2", "Row 3"]
}

## A drag of the thumb scrolls the list.
expect {
	results = { ..sized(long), ui: { ..sized(long).ui, over: [41] } }
	drag = |before, input| before.update({ rows: long, selected: NoSelection, input, results, events: [], focus: Focus.none, dt: 0.0 }).tree
	dragged = drag(drag(tree, Drag.input_at({ x: 0.0, y: 0.0 }, Press)), Drag.input_at({ x: 0.0, y: 400.0 }, Hold))
	drawn({ ..start, tree: dragged }, long).labels.last() == Ok("Row 5000")
}

## A row takes its colours from its kind: picked, clickable or quiet.
expect {
	colors = |given, selected|
		match row_view(given, { buttons: Button.idle, width: 248.0, theme: Button.themed(Ui.dark, if (selected == Active) Active else Flat), state: selected }) {
			Panel(config, [Panel(square, _), Panel(_, [Text(label)]), Text(detail)]) => [config.background, square.background, label.color, detail.color]
			_ => []
		}
	{ accent, on_accent, detail_on_accent, text, quiet_text, detail_text, .. } = Ui.dark
	clear = Ui.default_panel.background
	[colors(row(1), Active), colors(row(1), Idle), colors(row(0), Idle)] == [[accent, on_accent, on_accent, detail_on_accent], [clear, blue, text, detail_text], [clear, blue, quiet_text, detail_text]]
}

## A long label is cut before the detail once the width is known.
expect {
	label = "A very long name for one row of the tree"
	rows = [{ ..row(1), label, depth: 2 }]
	cut = drawn(send(start, { rows, input: Seam.input, events: [] }), rows).labels.first()?
	width = |font, { str, size }| Ui.measure_text(Ui.text_in(font, { str, size, color: blue })).width
	{ text, code } = Ui.dark.fonts
	# A row 248 wide with an indent of 46, a square of 8, two gaps of 10 and a pad of 10.
	room = 164.0 - width(code, { str: "Draw", size: Small })
	drawn(start, rows).labels == [label] and cut.ends_with("...") and width(text, { str: cut, size: Body }) <= room and width(text, { str: cut, size: Body }) > room - 20.0
}

## reveal scrolls the least that shows a row. It moves nothing for a row that shows, or that the list does not have.
expect {
	at_top = send(start, { rows: long, input: Seam.input, events: [] })
	labels = |state, id| drawn({ ..state, tree: state.tree.reveal({ rows: long, id }) }, long).labels
	far = labels(at_top, 100)
	(far.first(), far.contains("Row 100")) == (Ok("Row 90"), True) and [5, 9999].map(|id| labels(at_top, id)) == [labels(at_top, 1), labels(at_top, 1)]
}
