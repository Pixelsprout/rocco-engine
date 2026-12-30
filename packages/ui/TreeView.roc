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
TreeView :: { id : U64, scroll : Scroll, repeat : KeyRepeat, pull : Pull }.{

	## One line of the tree.
	##
	## - `id`: tags the row. Give each row its own. A row with the id 0 takes no
	##   click, and its label has the colour `theme.quiet_text`.
	## - `depth`: how far the row is indented. A row at the root has 0.
	## - `mark`: the colour of the square before the label.
	## - `detail`: a short text at the right edge, such as a kind.
	Row : { id : U64, label : Str, depth : U64, mark : Ui.Rgba, detail : Str }

	## Where a row goes that the person drags: onto another row, or below the rows.
	Onto : [Row(U64), Below]

	## `id` tags the list and takes the focus. `thumb` tags the scrollbar thumb.
	new : { id : U64, thumb : U64 } -> TreeView
	new = |{ id, thumb }| { id, scroll: Scroll.new({ id, thumb, line: pitch, stick: NoStick }), repeat: KeyRepeat.idle, pull: NoPull }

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
				# The release that ends a drag is no click.
				Clicked(id) if !tree.is_dragging() and rows.any(|row| row.id == id) => Selected(id)
				_ => acc
			},
		)
		focus = if (clicked != Unchanged or events.contains(Clicked(tree.id))) Focus.on(tree.id) else before
		scroll = tree.scroll.update({ input, results, focus: if (tree.is_dragging()) Focus.on(tree.id) else focus })
		keys = if (focus.is_on(tree.id) and !tree.is_dragging()) [Seam.key_code(Up), Seam.key_code(Down)] else []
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

	## Lets the person drag a row onto another one. Call it after `update` in each
	## step. A tree without this call has no drags.
	##
	## A drag starts when the pointer goes 5 pixels from the press on a row. `Dropped`
	## comes when the left button goes up on a place that `can_drop` allows, and your
	## Model then changes the rows. `Refused` comes on another row or on a place that
	## it does not allow, so you can say why. Escape, a release elsewhere and a lost
	## focus end the drag with neither. A drag picks no row.
	##
	## During a drag, the list has a place below its rows with the text
	## `below.label`, for a drop at the root. `below.id` tags it. The first and the last
	## row that show scroll the list, faster with time. The wheel, Page Up, Page Down,
	## Home and End scroll it too.
	drag : TreeView, { rows : List(Row), input : Widget.Input(_, _), results : Widget.Results(_, _), below : { id : U64, label : Str }, can_drop : ({ row : U64, onto : Onto } -> Bool), dt : F32 } -> { tree : TreeView, dropped : [NoDrop, Dropped({ row : U64, onto : Onto }), Refused({ row : U64, onto : Onto })] }
	drag = |tree, { rows, input, results, below, can_drop, dt }| {
		{ x, y, .. } = input.pointer
		still = |pull| { tree: { ..tree, pull }, dropped: NoDrop }
		hit = Widget.hit(results)
		if Seam.is_button_pressed(input, Left) {
			return still(
				match hit {
					Over(id) if Seam.is_button_held(input, Left) and rows.any(|row| is_pickable(row) and row.id == id) => Pressed({ row: id, x, y })
					_ => NoPull
				},
			)
		}
		is_end = Seam.is_button_released(input, Left)
		if !is_end and !Seam.is_button_held(input, Left) {
			return still(NoPull)
		}
		before = match tree.pull {
			Pressed({ row, x: from_x, y: from_y }) if (x - from_x).abs().max((y - from_y).abs()) >= least_drag => Pulled({ row, over: NoTarget, below, edge: 0.0 })
			other => other
		}
		match before {
			Pulled({ row, over: last, edge, .. }) => {
				if Seam.is_key_pressed(input, Escape) {
					return still(if (is_end) NoPull else Spent)
				}
				place = |onto| On({ onto, is_allowed: can_drop({ row, onto }) })
				over = match hit {
					Over(id) if id == below.id => place(Below)
					# The gap between two rows.
					Over(id) if id == tree.id => last
					Over(id) if rows.any(|each| is_pickable(each) and each.id == id) => place(Row(id))
					_ => NoTarget
				}
				if is_end {
					return {
						tree: { ..tree, pull: NoPull },
						dropped: match over {
							On({ onto, is_allowed }) => if (is_allowed) Dropped({ row, onto }) else Refused({ row, onto })
							NoTarget => NoDrop
						},
					}
				}
				way = edge_under(tree.scroll, { rows, hit, below: below.id })
				time = if (way == 0.0) 0.0 else edge + dt
				speed = (360.0 * (1.0 + 2.0 * time) * (1.0 + 2.0 * time)).min(20000.0)
				{ tree: { ..tree, scroll: tree.scroll.moved_by(way * speed * dt), pull: Pulled({ row, over, below, edge: time }) }, dropped: NoDrop }
			}
			_ => still(if (is_end) NoPull else before)
		}
	}

	## True from the start of a drag to the step after its release, also after
	## Escape. That release is no click.
	is_dragging : TreeView -> Bool
	is_dragging = |tree| match tree.pull {
		Pulled(_) | Spent => True
		NoPull | Pressed(_) => False
	}

	## The row that the person drags, and the place under the pointer if it would take
	## the row.
	dragged : TreeView -> [NoDrag, Drag({ row : U64, onto : [NoTarget, On(Onto)] })]
	dragged = |tree| match tree.pull {
		Pulled({ row, over: On({ onto, is_allowed: True }), .. }) => Drag({ row, onto: On(onto) })
		Pulled({ row, .. }) => Drag({ row, onto: NoTarget })
		_ => NoDrag
	}

	## Scrolls just far enough to show the row `id`, for a row that something else
	## than the tree picked. A row that shows already, or that is not in `rows`,
	## moves nothing.
	reveal : TreeView, { rows : List(Row), id : U64 } -> TreeView
	reveal = |tree, { rows, id }| match rows.find_first_index(|row| row.id == id) {
		Ok(index) => { ..tree, scroll: at_row(tree.scroll.with_content(rows.len().to_f32() * pitch - gap), index) }
		Err(NotFound) => tree
	}

	## The list fills its parent on both axes, so put it in a Panel with a size.
	## The selected row has `theme.accent`. Each row takes 36 pixels: 34 and a
	## gap of 2. The Up and Down keys need no scrollbar. To show one, put
	## `scrollbar` beside the list in a `Row`.
	##
	## The row that a drag would go onto has a border, and so has the place below the
	## rows. The label of the row that goes there has the colour `theme.quiet_text`.
	view : TreeView, { rows : List(Row), selected : [NoSelection, Selected(U64)], buttons : Button, theme : Ui.Theme } -> Ui.Node
	view = |tree, { rows, selected, buttons, theme }| {
		{ width, height } = tree.scroll.view_size()
		count = rows.len()
		{ pulled, target } = match tree.dragged() {
			Drag({ row, onto }) => { pulled: Ok(row), target: onto }
			NoDrag => { pulled: Err(NoDrag), target: NoTarget }
		}
		places = match tree.pull {
			Pulled({ below, .. }) => [below_view(below, { theme, is_target: target == On(Below) })]
			_ => []
		}
		# No size has arrived before the first layout, so guess a tall window.
		seen = if (height > 0.0) height else 2160.0
		# The rows can be fewer than in the frame that the offset comes from.
		offset = tree.scroll.offset().min((count + places.len()).to_f32() * pitch - gap - height).max(0.0)
		first = (offset / pitch).to_u64_wrap()
		# A window that grows shows one more row before its size arrives.
		len = (seen / pitch).to_u64_wrap() + 3
		last = (first + len).min(count)
		flat = Button.themed(theme, Flat)
		active = Button.themed(theme, Active)
		drawn = rows.sublist({ start: first, len }).map(
			|row| {
				is_target = target == On(Row(row.id))
				# The border has the accent, so it would not show on the selected row.
				is_selected = is_pickable(row) and selected == Selected(row.id) and !is_target
				row_view(
					row,
					{
						buttons,
						width,
						theme: if (is_selected) active else flat,
						state: if (is_selected) Active else Idle,
						pull: if (is_target) Target else if (pulled == Ok(row.id)) Pulled else NoPull,
					},
				)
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
			List.join([space(first), drawn, space(count - last), places]),
		)
	}

	## The track and the thumb of the list, 8 pixels wide. The person can drag
	## the thumb.
	scrollbar : TreeView, Ui.Theme -> Ui.Node
	scrollbar = |tree, theme| tree.scroll.track(theme)

	## Two TreeViews are equal when their states are equal.
	is_eq : _
}

# A press on a row, a drag of it, and the rest of a press after Escape. `edge` is how
# long the pointer is over a row that scrolls the list.
Pull : [NoPull, Pressed({ row : U64, x : F32, y : F32 }), Pulled({ row : U64, over : [NoTarget, On({ onto : TreeView.Onto, is_allowed : Bool })], below : { id : U64, label : Str }, edge : F32 }), Spent]

# Pixels.
least_drag : F32
least_drag = 5.0

row_height : F32
row_height = 34.0

gap : F32
gap = 2.0

pitch : F32
pitch = 36.0

at_row : Scroll, U64 -> Scroll
at_row = |scroll, index| scroll.reveal({ top: index.to_f32() * pitch, height: row_height })

# 1 over the last row that shows and -1 over the first one. The place of the list in the
# window is not known, but the row under the pointer says where in the list it is.
edge_under : Scroll, { rows : List(TreeView.Row), hit : Widget.Target, below : U64 } -> F32
edge_under = |scroll, { rows, hit, below }| {
	index = match hit {
		Over(id) if id == below => Ok(rows.len())
		Over(id) => rows.find_first_index(|row| row.id == id)
		Nowhere => Err(NotFound)
	}
	match index {
		Ok(at) => {
			top = at.to_f32() * pitch - scroll.offset()
			if (top < pitch / 2.0) -1.0 else if (top + pitch * 1.5 > scroll.view_size().height) 1.0 else 0.0
		}
		Err(NotFound) => 0.0
	}
}

below_view : { id : U64, label : Str }, { theme : Ui.Theme, is_target : Bool } -> Ui.Node
below_view = |{ id, label }, { theme, is_target }| Panel(
	{
		..Ui.default_panel,
		id,
		width: Ui.grow,
		height: Grow({ min: row_height, max: 0.0 }),
		pad: { left: 10.0, right: 10.0, top: 10.0, bottom: 0.0 },
		radius: theme.radius.button,
		border: if (is_target) { width: 2.0, color: theme.accent } else Ui.default_panel.border,
	},
	[Text(Ui.text_in(theme.fonts.text, { str: label, size: Body, color: theme.detail_text }))],
)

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
row_view : TreeView.Row, { buttons : Button, width : F32, theme : Ui.Theme, state : [Active, Idle], pull : [NoPull, Pulled, Target] } -> Ui.Node
row_view = |{ id, label, depth, mark, detail }, { buttons, width, theme, state, pull }| {
	(square, detail_color) = if (state == Active) (theme.on_accent, theme.detail_on_accent) else (mark, theme.detail_text)
	color = if (id == 0 or pull == Pulled and state == Idle) theme.quiet_text else theme.text
	indent = 10.0 + 18.0 * depth.to_f32()
	name = Ui.text_in(theme.fonts.text, { str: label, size: Body, color })
	tail = Ui.text_in(theme.fonts.code, { str: detail, size: Small, color: detail_color })
	# The square, two gaps, the right pad and 2 pixels for the host's rounding.
	room = width - indent - 8.0 - 20.0 - 10.0 - 2.0 - Ui.measure_text(tail).width
	config = buttons.panel({ id, width: Ui.grow, theme, focus: Focus.none })
	Panel(
		{
			..config,
			border: if (pull == Target) { width: 2.0, color: theme.accent } else config.border,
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
		match row_view(given, { buttons: Button.idle, width: 248.0, theme: Button.themed(Ui.dark, if (selected == Active) Active else Flat), state: selected, pull: NoPull }) {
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

## reveal shows a row that is new at the end of the list, before the first view with it.
expect {
	at_top = send(start, { rows: long, input: Seam.input, events: [] })
	more = long.append({ ..row(1), id: 9001, label: "New" })
	drawn({ ..at_top, tree: at_top.tree.reveal({ rows: more, id: 9001 }) }, more).labels.last() == Ok("New") and at_top.tree.reveal({ rows: more, id: 9001 }).scroll.offset() == 5001.0 * 36.0 - 2.0 - 360.0
}

# Row 1 has the id 1001, so no row has the id of the list or of the space below it.
far : List(TreeView.Row)
far = long.map(|each| { ..each, id: each.id + 1000 })

# A tree of 5000 rows with a drag. Each row at an even place takes a drop, and so
# does the space below.
Dragged : { tree : TreeView, dropped : List([Takes(TreeView.Onto), Refuses(TreeView.Onto)]), picked : List(U64) }

drag_step : Dragged, { x : F32, y : F32, left : [Press, Hold, Release, Tap, LostFocus], over : List(U64), keys : List(Seam.Key), dt : F32 } -> Dragged
drag_step = |before, { x, y, left, over, keys, dt }| {
	input = { ..Drag.input_at({ x, y }, left), pressed: keys.map(Seam.key_code) }
	results = { ..sized(long), ui: { ..sized(long).ui, over } }
	clicks = if (left == Release) over.take_first(1).map(|id| Clicked(id)) else []
	updated = before.tree.update({ rows: far, selected: NoSelection, input, results, events: clicks, focus: Focus.none, dt })
	{ tree: after, dropped } = updated.tree.drag({
		rows: far,
		input,
		results,
		dt,
		below: { id: 49, label: "Top level" },
		can_drop: |{ row: from, onto }| match onto {
			Row(id) => id.rem_by(2) == 0 and id != from
			Below => True
		},
	})
	{
		tree: after,
		dropped: match dropped {
			Dropped({ row: 1003, onto }) => before.dropped.append(Takes(onto))
			Refused({ row: 1003, onto }) => before.dropped.append(Refuses(onto))
			_ => before.dropped
		},
		picked: match updated.selection {
			Selected(id) => before.picked.append(id)
			Unchanged => before.picked
		},
	}
}

# Row 3 taken at (20, 80) and pulled over another Panel.
pull : List(U64) -> Dragged
pull = |over| {
	pressed = drag_step({ tree, dropped: [], picked: [] }, { x: 20.0, y: 80.0, left: Press, over: [1003, 40], keys: [], dt: 0.0 })
	drag_step(pressed, { x: 20.0, y: 120.0, left: Hold, over, keys: [], dt: 0.0 })
}

let_go : Dragged, List(U64) -> Dragged
let_go = |state, over| drag_step(state, { x: 20.0, y: 120.0, left: Release, over, keys: [], dt: 0.0 })

## A row that the person drags goes onto the row under the pointer or below the rows, and `can_drop` says if it may. Elsewhere it goes nowhere. The drag picks no row, also not over its own row.
expect {
	ends = [[1004, 40], [49, 40], [1005, 40], [1003, 40], [99], []].map(|over| let_go(pull(over), over))
	(ends.map(|end| end.dropped), ends.join_map(|end| end.picked), ends.any(|end| end.tree.is_dragging())) == ([[Takes(Row(1004))], [Takes(Below)], [Refuses(Row(1005))], [Refuses(Row(1003))], [], []], [], False)
}

## A press that moves less than 5 pixels is a click and no drag. The release of one press ends the drag, also when it comes in the step that starts it.
expect {
	pressed = drag_step({ tree, dropped: [], picked: [] }, { x: 20.0, y: 80.0, left: Press, over: [1003, 40], keys: [], dt: 0.0 })
	near = drag_step(pressed, { x: 23.0, y: 83.0, left: Release, over: [1003, 40], keys: [], dt: 0.0 })
	fast = let_go(pressed, [1004, 40])
	after = drag_step(fast, { x: 90.0, y: 200.0, left: Hold, over: [1006, 40], keys: [], dt: 0.0 })
	(near.dropped, near.picked, fast.dropped, after.tree.is_dragging()) == ([], [1003], [Takes(Row(1004))], False)
}

## Escape and a lost focus end the drag with no drop. The rest of that press does nothing.
expect {
	escaped = drag_step(pull([1004, 40]), { x: 20.0, y: 120.0, left: Hold, over: [1004, 40], keys: [Escape], dt: 0.0 })
	after = let_go(drag_step(escaped, { x: 20.0, y: 160.0, left: Hold, over: [1006, 40], keys: [], dt: 0.0 }), [1006, 40])
	lost = let_go(drag_step(pull([1004, 40]), { x: 20.0, y: 120.0, left: LostFocus, over: [1004, 40], keys: [], dt: 0.0 }), [1004, 40])
	(escaped.tree.dragged(), after.dropped, after.picked, lost.dropped) == (NoDrag, [], [], [])
}

## A press on nothing, on a row that takes no click or on another Panel drags nothing.
expect [[], [40], [9999], [0, 40]].map(
	|over| {
		pressed = drag_step({ tree, dropped: [], picked: [] }, { x: 20.0, y: 80.0, left: Press, over, keys: [], dt: 0.0 })
		drag_step(pressed, { x: 20.0, y: 120.0, left: Hold, over: [1004, 40], keys: [], dt: 0.0 }).tree.dragged()
	},
) == List.repeat(NoDrag, 4)

## Over the gap between two rows the target stays, so it does not blink.
expect {
	gap_after = |over| drag_step(pull(over), { x: 20.0, y: 121.0, left: Hold, over: [40], keys: [], dt: 0.0 }).tree.dragged()
	[gap_after([1004, 40]), gap_after([49, 40]), gap_after([1005, 40])] == [Drag({ row: 1003, onto: On(Row(1004)) }), Drag({ row: 1003, onto: On(Below) }), Drag({ row: 1003, onto: NoTarget })]
}

## A drag over the last row that shows scrolls down, faster with time, and it stops at the space below the rows. Over the first one it scrolls up. In between it does not scroll. End goes to the end.
expect {
	hold = |state, { over, dt }| drag_step(state, { x: 20.0, y: 120.0, left: Hold, over, keys: [], dt })
	top = |state| state.tree.scroll.offset()
	middle = hold(pull([1005, 40]), { over: [1005, 40], dt: 0.5 })
	down = hold(pull([1010, 40]), { over: [1010, 40], dt: 0.1 })
	one = top(hold(down, { over: [1012, 40], dt: 0.1 })) - top(down)
	slow = List.repeat({}, 6).fold(down, |state, _| hold(state, { over: [(top(state) / 36.0).to_u64_wrap() + 1011, 40], dt: 0.1 }))
	late = top(hold(slow, { over: [(top(slow) / 36.0).to_u64_wrap() + 1011, 40], dt: 0.1 })) - top(slow)
	up = hold(slow, { over: [(top(slow) / 36.0).to_u64_wrap() + 1001, 40], dt: 0.1 })
	last = drag_step(pull([1005, 40]), { x: 20.0, y: 120.0, left: Hold, over: [1005, 40], keys: [End], dt: 0.0 })
	(top(middle), one > 0.0, late > one, top(up) < top(slow), top(last)) == (0.0, True, True, True, 5000.0 * 36.0 - 2.0 - 360.0)
}

## The row that takes the drop has a border, and so has the space below the rows, which says where the row goes. Only a drag draws that space.
expect {
	borders = |state| match state.tree.view({ rows: far.take_first(4), selected: Selected(1002), buttons: Button.idle, theme: Ui.dark }) {
		Panel(_, children) => children.keep_oks(
			|child| match child {
				Panel({ id, border, background, .. }, _) if border.width > 0.0 and border.color == Ui.dark.accent and background != Ui.dark.accent => Ok(id)
				_ => Err(NoBorder)
			},
		)
		Text(_) => []
	}
	has_below = |state| match state.tree.view({ rows: far.take_first(4), selected: NoSelection, buttons: Button.idle, theme: Ui.dark }) {
		Panel(_, children) => children.any(
			|child| match child {
				Panel({ id: 49, .. }, [Text(label)]) => label.str == "Top level"
				_ => False
			},
		)
		Text(_) => False
	}
	(borders(pull([1002, 40])), borders(pull([49, 40])), borders(pull([1003, 40])), has_below(pull([1003, 40])), has_below(let_go(pull([49, 40]), [49, 40]))) == ([1002], [49], [], True, False)
}
