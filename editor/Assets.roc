import Editor
import ui.Button
import ui.Card
import ui.Focus
import ui.KeyRepeat
import ui.Scroll
import ui.Shortcut
import ui.TextField
import ui.Ui
import ui.Widget

## Lists the files of the Project by kind, with a filter, and asks the app to
## open a Prefab. It draws only the rows that show, and it loads nothing.
Assets :: {
	ids : Assets.Ids,
	query : Str,
	chosen : [Default, Named(Str)],
	filter : TextField,
	scroll : Scroll,
	repeat : KeyRepeat,
	shortcut : Shortcut,
	tap : [NoTap, Tap({ name : Str, wait : F32 })],
}.{

	## The Panel ids of the Mod, each one of its own. The asset at index `n` of the
	## list has the id `first + n`.
	Ids : { filter : U64, clear : U64, open : U64, grid : U64, thumb : U64, first : U64 }

	## What the Mod shows: the assets and the size of its place in pixels.
	Shown : { assets : List(Editor.Asset), room : { width : F32, height : F32 } }

	## The fields of `Vocabulary.Input` and `Vocabulary.QueryResults` that the
	## Mod reads.
	Input(input, pointer) : { text : Str, pastes : List([Pasted(Str), TooLarge]), copies : List([Copied, Refused, TooLarge]), held : List(U16), pressed : List(U16), pointer : { x : F32, y : F32, held : List(U8), pressed : List(U8), released : List(U8), wheel : { dx : F32, dy : F32 }, ..pointer }, ..input }
	Results(results, ui) : { ui : { over : List(U64), corner : { x : F32, y : F32 }, scroll : List({ id : U64, view : { width : F32, height : F32 }, content : { width : F32, height : F32 } }), ..ui }, ..results }

	Step : Editor.Output(Assets, { focus : Focus, copies : List(Str) })

	init : { system : Widget.System, ids : Ids } -> Editor.Output(Assets, {})
	init = |{ system, ids }| {
		model: {
			ids,
			query: "",
			chosen: Default,
			filter: TextField.new(system),
			scroll: Scroll.new({ id: ids.grid, thumb: ids.thumb, line: cell_height + gap, stick: NoStick }),
			repeat: KeyRepeat.idle,
			shortcut: Shortcut.idle,
			tap: NoTap,
		},
		commands: [],
	}

	## `events` and `focus` are the ones of `Button.update` and `Focus.update`,
	## with `focus_order` in the order. Send a `Copy` for each text in `copies`.
	##
	## Command+F puts the focus in the filter from everywhere, and a slash does it
	## from the grid. In the grid the arrows, Page Up, Page Down, Home and End
	## move the choice. Enter or a double click opens the chosen Prefab.
	step : Assets, { context : Editor.Context, shown : Shown, input : Input(_, _), results : Results(_, _), events : List(Widget.Event), focus : Focus, dt : F32 } -> Step
	step = |model, { context, shown, input, results, events, focus, dt }| {
		clicked = click(model, { shown, events, focus, dt })
		{ shortcut, fired } = find_keys(model.shortcut, input)
		found = if (fired) { ..clicked, focus: Focus.on(model.ids.filter) } else clicked
		keyed = if (found.focus.is_on(model.ids.filter)) filter_keys(found, { shown, input }) else grid_keys(found, { shown, input, dt })
		written = write(keyed, { context, shown, input, results, events, dt })
		scroll = written.model.scroll.update({ input, results, focus: Focus.none })
		moved = { ..written.model, shortcut, scroll }
		is_moved = moved.query != model.query or moved.chosen != model.chosen
		{
			model: if (is_moved) reveal(moved, shown) else moved,
			commands: if (keyed.is_opening) open_chosen(moved, shown.assets) else [],
			focus: written.focus,
			copies: written.copies,
		}
	}

	## True while the filter has the edit. The keys of an undo should wait then.
	is_editing : Assets -> Bool
	is_editing = |model| model.filter.is_editing()

	## The ids that take the focus, from left to right and then down.
	focus_order : Assets, List(Editor.Asset) -> List(U64)
	focus_order = |{ ids, query, .. } as model, assets| List.join([
		if (open_chosen(model, assets).is_empty()) [] else [ids.open],
		[ids.filter],
		if (query == "") [] else [ids.clear],
		[ids.grid],
	])

	## The assets of one kind that the filter lets through, and the chosen one.
	View : { sections : List({ title : Str, assets : List(Editor.Asset) }), chosen : [NoAsset, Chosen(Editor.Asset)] }

	view : Assets, List(Editor.Asset) -> View
	view = |model, assets| {
		sections = sections_of(model.query, assets)
		{
			sections: sections.map(|{ title, cells }| { title, assets: cells.map(|cell| cell.asset) }),
			chosen: match chosen_of(model, sections) {
				Ok({ asset, .. }) => Chosen(asset)
				Err(NoAsset) => NoAsset
			},
		}
	}

	## The Mod drawn in the whole of `shown.room`: a row with the chosen asset and
	## the filter, and the grid under it.
	pane : Assets, { shown : Shown, theme : Editor.Theme, buttons : Button, focus : Focus } -> Ui.Node
	pane = |model, { shown, theme, buttons, focus }| {
		sections = sections_of(model.query, shown.assets)
		chosen = chosen_of(model, sections)
		style = { theme, buttons, focus }
		Panel(
			{ ..Ui.default_panel, direction: Col, width: Ui.grow, height: Ui.grow, gap: gap * 2.0 },
			[head(model, { chosen, shown, style }), grid(model, { sections, chosen, shown, style })],
		)
	}

	## Two Assets are equal when their states are equal.
	is_eq : _
}

Style : { theme : Editor.Theme, buttons : Button, focus : Focus }

# `id` follows the place in the whole list, so a filter moves no id.
Cell : { id : U64, asset : Editor.Asset }

Section : { title : Str, cells : List(Cell) }

# One line of the grid: a caption, or a row of cells of one height.
Line : { top : F32, height : F32, content : [Caption(Str), Cells(List(Cell))] }

Columns : { count : U64, width : F32 }

double_click_seconds : F32
double_click_seconds = 0.4

gap : F32
gap = 4.0

head_height : F32
head_height = 32.0

caption_height : F32
caption_height = 24.0

cell_height : F32
cell_height = 32.0

min_cell_width : F32
min_cell_width = 220.0

track_width : F32
track_width = 12.0

# The key codes of GLFW, as `Vocabulary.Input` gives them.
key = {
	slash: 47.U16,
	f: 70.U16,
	escape: 256.U16,
	enter: 257.U16,
	right: 262.U16,
	left: 263.U16,
	down: 264.U16,
	up: 265.U16,
	page_up: 266.U16,
	page_down: 267.U16,
	home: 268.U16,
	end: 269.U16,
	kp_enter: 335.U16,
}

ways : List({ code : U16, way : Way })
ways = [
	{ code: key.right, way: Right },
	{ code: key.left, way: Left },
	{ code: key.down, way: Down },
	{ code: key.up, way: Up },
	{ code: key.page_up, way: PageBack },
	{ code: key.page_down, way: PageForward },
	{ code: key.home, way: First },
	{ code: key.end, way: Last },
]

Way : [Left, Right, Up, Down, PageBack, PageForward, First, Last]

kinds : List({ prefix : Str, title : Str })
kinds = [
	{ prefix: "prefab/", title: "Prefabs" },
	{ prefix: "mesh/", title: "Meshes" },
	{ prefix: "image/", title: "Images" },
	{ prefix: "sound/", title: "Sounds" },
]

is_prefab : Str -> Bool
is_prefab = |name| name.starts_with("prefab/")

# The missing names come first, because they need the person. A kind without a
# section of its own is under Other, with its whole name.
sections_of : Str, List(Editor.Asset) -> List(Section)
sections_of = |query, assets| {
	words = query.with_ascii_lowercased().split_on(" ").drop_if(Str.is_empty)
	placed = assets.map_with_index(|asset, index| { id: index, asset })
	matched = if words.is_empty() {
		placed
	} else {
		placed.keep_if(
			|{ asset, .. }| {
				name = asset.name.with_ascii_lowercased()
				words.all(|word| name.contains(word))
			},
		)
	}
	is_missing = |{ asset, .. }| asset.state == Missing
	present = matched.drop_if(is_missing)
	List.join([
		[{ title: "Missing", cells: matched.keep_if(is_missing) }],
		kinds.map(|{ prefix, title }| { title, cells: present.keep_if(|{ asset, .. }| asset.name.starts_with(prefix)) }),
		[{ title: "Other", cells: present.drop_if(|{ asset, .. }| kinds.any(|{ prefix, .. }| asset.name.starts_with(prefix))) }],
	]).drop_if(|{ cells, .. }| cells.is_empty())
}

# Without a choice of the person it is the open Prefab, or the first Prefab.
chosen_of : Assets, List(Section) -> Try(Cell, [NoAsset])
chosen_of = |{ chosen, .. }, sections| {
	cells = sections.join_map(|section| section.cells)
	named = match chosen {
		Named(name) => cells.find_first(|cell| cell.asset.name == name)
		Default => Err(NotFound)
	}
	searches = [
		|cell| cell.asset.state == Open,
		|cell| is_prefab(cell.asset.name) and cell.asset.state == Present,
		|_| True,
	]
	searches.fold(
		named,
		|found, is_wanted| match found {
			Ok(_) => found
			Err(_) => cells.find_first(is_wanted)
		},
	).map_err(|_| NoAsset)
}

open_chosen : Assets, List(Editor.Asset) -> List(Editor.Command)
open_chosen = |model, assets| match chosen_of(model, sections_of(model.query, assets)) {
	Ok({ asset: { name, state: Present, .. }, .. }) if is_prefab(name) => [OpenPrefab(name)]
	_ => []
}

columns_of : F32 -> Columns
columns_of = |width| {
	room = (width - track_width).max(1.0)
	count = ((room + gap) / (min_cell_width + gap)).to_u64_wrap().max(1)
	{ count, width: ((room + gap) / count.to_f32() - gap).to_i64_wrap().to_f32() }
}

lines_of : List(Section), U64 -> List(Line)
lines_of = |sections, columns| {
	contents = sections.join_map(|{ title, cells }| [Caption(title)].concat(cells.chunks_of(columns).map(|row| Cells(row))))
	contents.fold(
		{ top: 0.0, lines: [] },
		|{ top, lines }, content| {
			height = match content {
				Caption(_) => caption_height
				Cells(_) => cell_height
			}
			{ top: top + height + gap, lines: lines.append({ top, height, content }) }
		},
	).lines
}

# --- Step ---

Acting : { model : Assets, focus : Focus, is_opening : Bool }

# The pointer. The first click on a cell chooses it, and a second one opens it.
click : Assets, { shown : Assets.Shown, events : List(Widget.Event), focus : Focus, dt : F32 } -> Acting
click = |{ ids, .. } as model, { shown: { assets, .. }, events, focus, dt }| {
	tap = match model.tap {
		Tap({ name, wait }) if wait > dt => Tap({ name, wait: wait - dt })
		_ => NoTap
	}
	events.fold(
		{ model: { ..model, tap }, focus, is_opening: False },
		|acting, event| match event {
			Clicked(id) if id == ids.clear => { ..acting, model: search(acting.model, ""), focus: Focus.on(ids.filter) }
			# The button is gone after it opened a Prefab, so the grid takes its focus.
			Clicked(id) if id == ids.open => { ..acting, focus: Focus.on(ids.grid), is_opening: True }
			Clicked(id) if id == ids.grid => { ..acting, focus: Focus.on(ids.grid) }
			Clicked(id) if id >= ids.first => match assets.get(id - ids.first) {
				Ok({ name, .. }) => {
					is_second = match acting.model.tap {
						Tap(first) => first.name == name
						NoTap => False
					}
					next = if (is_second) NoTap else Tap({ name, wait: double_click_seconds })
					{ model: { ..acting.model, chosen: Named(name), tap: next }, focus: Focus.on(ids.grid), is_opening: is_second }
				}
				Err(_) => acting
			}
			_ => acting
		},
	)
}

search : Assets, Str -> Assets
search = |model, query| { ..model, query, filter: model.filter.cancel() }

find_keys : Shortcut, Assets.Input(_, _) -> { shortcut : Shortcut, fired : Bool }
find_keys = |shortcut, input| {
	next = shortcut.update({ input, keys: [key.f], command: CmdOrCtrl })
	{ shortcut: next.shortcut, fired: !next.fired.is_empty() }
}

is_pressed : Assets.Input(_, _), List(U16) -> Bool
is_pressed = |input, codes| input.pressed.any(|code| codes.contains(code))

filter_keys : Acting, { shown : Assets.Shown, input : Assets.Input(_, _) } -> Acting
filter_keys = |{ model, .. } as acting, { shown, input }| {
	in_grid = { ..acting, focus: Focus.on(model.ids.grid) }
	if is_pressed(input, [key.escape]) {
		if (model.query == "") in_grid else { ..acting, model: search(model, "") }
	} else if is_pressed(input, [key.down]) and chosen_of(model, sections_of(model.query, shown.assets)).is_ok() {
		in_grid
	} else if is_pressed(input, [key.enter, key.kp_enter]) and !open_chosen(model, shown.assets).is_empty() {
		{ ..in_grid, is_opening: True }
	} else {
		acting
	}
}

grid_keys : Acting, { shown : Assets.Shown, input : Assets.Input(_, _), dt : F32 } -> Acting
grid_keys = |{ model, focus, .. } as acting, { shown, input, dt }| {
	is_here = focus.is_on(model.ids.grid)
	{ repeat, fired } = model.repeat.update({ input, keys: if (is_here) ways.map(|each| each.code) else [], dt })
	still = { ..acting, model: { ..model, repeat } }
	if !is_here {
		still
	} else if is_pressed(input, [key.slash]) {
		{ ..still, focus: Focus.on(model.ids.filter) }
	} else if is_pressed(input, [key.enter, key.kp_enter]) {
		{ ..still, is_opening: True }
	} else {
		gone = ways.keep_if(|each| fired.contains(each.code))
		{ ..still, model: gone.fold(still.model, |at, { way, .. }| move(at, { shown, way })) }
	}
}

move : Assets, { shown : Assets.Shown, way : Way } -> Assets
move = |model, { shown: { assets, room }, way }| {
	sections = sections_of(model.query, assets)
	columns = columns_of(room.width).count
	rows = lines_of(sections, columns).keep_oks(
		|{ content, .. }| match content {
			Cells(row) => Ok(row)
			Caption(_) => Err(NoCells)
		},
	)
	cells = rows.join()
	at = match chosen_of(model, sections) {
		Ok(cell) => cell.id
		Err(NoAsset) => return model
	}
	index = cells.find_first_index(|cell| cell.id == at) ?? 0
	row = rows.find_first_index(|each| each.any(|cell| cell.id == at)) ?? 0
	column = (rows.get(row) ?? []).find_first_index(|cell| cell.id == at) ?? 0
	page = (grid_height(room) / (cell_height + gap)).to_u64_wrap().max(1)
	in_row = |to| {
		cells_there = rows.get(to.min(rows.len() - 1)) ?? []
		cells_there.get(column.min(cells_there.len() - 1))
	}
	to = match way {
		Left => cells.get(if (index == 0) 0 else index - 1)
		Right => cells.get((index + 1).min(cells.len() - 1))
		Up => in_row(if (row == 0) 0 else row - 1)
		Down => in_row(row + 1)
		PageBack => in_row(if (row < page) 0 else row - page)
		PageForward => in_row(row + page)
		First => cells.first()
		Last => cells.last()
	}
	match to {
		Ok({ asset, .. }) => { ..model, chosen: Named(asset.name) }
		Err(_) => model
	}
}

# The filter with the focus always has its edit open. So `filter_keys` has the
# keys that would end the edit.
write : Acting, { context : Editor.Context, shown : Assets.Shown, input : Assets.Input(_, _), results : Assets.Results(_, _), events : List(Widget.Event), dt : F32 } -> { model : Assets, focus : Focus, copies : List(Str) }
write = |{ model, focus, .. }, { context, shown, input, results, events, dt }| {
	ends = [key.enter, key.kp_enter, key.escape]
	begun = if (focus.is_on(model.ids.filter) and !model.filter.is_editing()) [Clicked(model.ids.filter)] else []
	field = field_of(model, shown.room.width)
	written = model.filter.update({
		input: { ..input, pressed: input.pressed.drop_if(|code| ends.contains(code)) },
		results,
		events: events.concat(begun),
		focus,
		fields: [field],
		is_finished: False,
		theme: context.theme.ui,
		dt,
	})
	query = match written.applied {
		Applied({ text, .. }) => text
		Unchanged => written.text.current(field)
	}
	chosen = if (query == model.query) model.chosen else Default
	{ model: { ..model, filter: written.text, query, chosen }, focus: written.focus, copies: written.copies }
}

# The first row shows its caption too.
reveal : Assets, Assets.Shown -> Assets
reveal = |model, { assets, room }| {
	sections = sections_of(model.query, assets)
	lines = lines_of(sections, columns_of(room.width).count)
	chosen = chosen_of(model, sections)
	has_chosen = |line| match (line.content, chosen) {
		(Cells(row), Ok(cell)) => row.contains(cell)
		_ => False
	}
	match lines.find_first_index(has_chosen) {
		Ok(index) => {
			{ top, height, .. } = lines.get(index) ?? crash "Assets.reveal: the index is in the lines"
			above = if (index == 0) 0.0 else match lines.get(index - 1) {
				Ok({ content: Caption(_), top: caption, .. }) => caption
				_ => top
			}
			{ ..model, scroll: model.scroll.reveal({ top: above, height: top + height - above }) }
		}
		Err(_) => model
	}
}

grid_height : { width : F32, height : F32 } -> F32
grid_height = |room| (room.height - head_height - gap * 2.0).max(0.0)

# --- View ---

filter_width : F32 -> F32
filter_width = |width| if (width < 700.0) 180.0 else 260.0

field_of : Assets, F32 -> TextField.Field
field_of = |{ ids, query, .. }, width| { id: ids.filter, text: query, placeholder: "Filter", width: filter_width(width) }

head : Assets, { chosen : Try(Cell, [NoAsset]), shown : Assets.Shown, style : Style } -> Ui.Node
head = |model, { chosen, shown, style }| {
	{ theme: { ui, .. }, buttons, focus } = style
	title = Button.themed(Button.field_corners(ui), Raised)
	tab = Panel(
		{ ..Ui.default_panel, height: Fixed(head_height), pad: { ..title.pad.button, top: 0.0, bottom: 0.0 }, child_align: { x: Center, y: Center }, radius: title.radius.button, background: title.button },
		[Widget.label(ui, "Assets")],
	)
	can_open = !open_chosen(model, shown.assets).is_empty()
	open_width = if (can_open) 64.0 else 0.0
	room = shown.room.width - filter_width(shown.room.width) - open_width - 110.0
	about = match chosen {
		Ok({ asset, .. }) => about_asset(asset, { ui, room })
		Err(NoAsset) => []
	}
	open = if (can_open) [buttons.tool({ id: model.ids.open, label: "Open", look: Raised, theme: Button.field_corners(ui), focus })] else []
	parts = List.join([
		[tab, Panel({ ..Ui.default_panel, width: Ui.grow, gap: 10.0, child_align: { x: Start, y: Center } }, about)],
		open,
		[filter_box(model, { width: shown.room.width, style })],
	])
	Panel({ ..Ui.default_panel, width: Ui.grow, height: Fixed(head_height), gap: gap * 2.0, child_align: { x: Start, y: Center } }, parts)
}

# The whole name of the chosen asset, because a cell can cut it.
about_asset : Editor.Asset, { ui : Ui.Theme, room : F32 } -> List(Ui.Node)
about_asset = |{ name, state, users }, { ui, room }| {
	names = Str.join_with(users.map(|user| user.drop_prefix("prefab/")), ", ")
	is_missing = state == Missing
	words = if is_missing {
		"Not in the project, but ${names} ${if (users.len() == 1) "uses" else "use"} it"
	} else if names == "" {
		""
	} else {
		"Used by ${names}"
	}
	color = if (is_missing) ui.error else ui.detail_text
	label = Ui.fit_text(Ui.text_in(ui.fonts.code, { str: name, size: Small, color: ui.text }), room.max(0.0))
	left = room - Ui.measure_text(label).width - 10.0
	detail = Ui.fit_text(Ui.text_in(ui.fonts.text, { str: words, size: Small, color }), left.max(0.0))
	[Text(label)].concat(if (words == "" or left < 40.0) [] else [Text(detail)])
}

filter_box : Assets, { width : F32, style : Style } -> Ui.Node
filter_box = |model, { width, style: { theme: { ui, .. }, buttons, focus } }| {
	field = field_of(model, width)
	{ left, right, .. } = ui.pad.field
	shown = if (model.filter.is_editing()) field else { ..field, text: Ui.fit_text(Ui.text_in(ui.fonts.text, { str: field.text, size: Body, color: ui.text }), field.width - clear_width - left - right).str }
	input = model.filter.view({ field: shown, buttons, focus, theme: ui })
	colors = Button.themed(ui, Raised)
	clear = Panel(
		{
			..buttons.panel({ id: model.ids.clear, width: Ui.default_panel.width, theme: colors, focus }),
			height: Fixed(22.0),
			radius: 5.0,
			pad: { left: 8.0, right: 8.0, top: 0.0, bottom: 0.0 },
			floating: Float({ to: Parent, attach: RightCenter, on: RightCenter, offset: { x: -4.0, y: 0.0 } }),
		},
		[Widget.label(colors, "Clear")],
	)
	Panel(Ui.default_panel, if (model.query == "") [input] else [input, clear])
}

clear_width : F32
clear_width = 56.0

grid : Assets, { sections : List(Section), chosen : Try(Cell, [NoAsset]), shown : Assets.Shown, style : Style } -> Ui.Node
grid = |model, { sections, chosen, shown: { assets, room }, style }| {
	{ ui, .. } = style.theme
	fill = { ..Ui.default_panel, width: Ui.grow, height: Ui.grow }
	if sections.is_empty() {
		query = Ui.fit_text(Ui.text_in(ui.fonts.text, { str: model.query.trim(), size: Body, color: ui.text }), room.width - 180.0).str
		words = if (assets.is_empty()) "This project has no assets." else "No asset matches \"${query}\"."
		return Panel(
			{ ..fill, id: model.ids.grid, child_align: { x: Center, y: Center } },
			[Text(Ui.text_in(ui.fonts.text, { str: words, size: Body, color: ui.detail_text }))],
		)
	}
	columns = columns_of(room.width)
	lines = lines_of(sections, columns.count)
	end = lines.last().map_ok(|{ top, height, .. }| top + height) ?? 0.0
	seen = grid_height(room)
	# The lines can be fewer than in the frame that the offset comes from.
	offset = model.scroll.offset().min(end - seen).max(0.0)
	drawn = lines.keep_if(|{ top, height, .. }| top + height > offset - cell_height and top < offset + seen + cell_height)
	first = drawn.first().map_ok(|{ top, .. }| top) ?? 0.0
	last = drawn.last().map_ok(|{ top, height, .. }| top + height) ?? 0.0
	space = |height| if (height > 0.0) [Panel({ ..Ui.default_panel, height: Fixed(height) }, [])] else []
	rows = drawn.map(
		|{ height, content, .. }| match content {
			Caption(title) => Panel({ ..Ui.default_panel, height: Fixed(height), pad: { left: 4.0, right: 0.0, top: 0.0, bottom: 4.0 }, child_align: { x: Start, y: End } }, [Card.caption(ui, title)])
			Cells(cells) => Panel({ ..Ui.default_panel, height: Fixed(height), gap }, cells.map(|cell| cell_view(cell, { ids: model.ids, columns, height, is_chosen: chosen == Ok(cell), style })))
		},
	)
	list = Panel(
		{ ..fill, id: model.ids.grid, direction: Col, gap, overflow: Scroll({ x: 0.0, y: -offset }) },
		List.join([space(first - gap), rows, space(end - last - gap)]),
	)
	# The cells keep their width when the track goes.
	side = if (model.scroll.is_long()) model.scroll.track(ui) else Panel({ ..Ui.default_panel, width: Fixed(8.0) }, [])
	Panel({ ..fill, gap: track_width - 8.0 }, [list, side])
}

cell_view : Cell, { ids : Assets.Ids, columns : Columns, height : F32, is_chosen : Bool, style : Style } -> Ui.Node
cell_view = |{ id, asset }, { ids, columns, height, is_chosen, style: { theme, buttons, focus } }| {
	{ ui, nodes, .. } = theme
	{ name, state, users } = asset
	pad = 10.0
	detail = if state == Missing {
		"Missing"
	} else if state == Open {
		"Open"
	} else if is_prefab(name) {
		match users {
			[] => ""
			[user] => "In ${user.drop_prefix("prefab/")}"
			_ => "In ${users.len().to_str()} Prefabs"
		}
	} else {
		""
	}
	mark = if state == Missing {
		ui.error
	} else if is_prefab(name) {
		nodes.prefab
	} else if name.starts_with("mesh/") {
		nodes.draw
	} else {
		nodes.other
	}
	inner = columns.width - pad * 2.0 - 16.0
	# A missing name and an Other one keep the kind, which no caption gives.
	short = if (state == Missing) name else kinds.fold(name, |left, { prefix, .. }| left.drop_prefix(prefix))
	end = Ui.fit_text(Ui.text_in(ui.fonts.text, { str: detail, size: Small, color: if (state == Missing) ui.error else ui.detail_text }), inner * 0.5)
	end_width = if (detail == "") 0.0 else Ui.measure_text(end).width + 8.0
	label = Ui.fit_text(Ui.text_in(ui.fonts.text, { str: short, size: Body, color: ui.quiet_text }), inner - end_width)
	state_of_choice = if (!is_chosen) Idle else if (focus.is_on(ids.grid)) Focused else Chosen
	colors = { ..Button.themed(Button.field_corners(ui), Flat), radius: { ..ui.radius, button: ui.radius.field } }
	Panel(
		{
			..buttons.choice({ id: ids.first + id, width: Fixed(columns.width), theme: colors, state: state_of_choice }),
			height: Fixed(height),
			pad: { left: pad, right: pad, top: 0.0, bottom: 0.0 },
			gap: 8.0,
		},
		[
			Widget.block({ size: 8.0, radius: 2.0, color: mark }),
			Panel({ ..Ui.default_panel, width: Ui.grow }, [Text(label)]),
		].concat(if (detail == "") [] else [Text(end)]),
	)
}

# --- Tests ---

present : Str -> Editor.Asset
present = |name| { name, state: Present, users: [] }

yard : List(Editor.Asset)
yard = [
	present("heightfield/mound"),
	present("image/Bark"),
	present("mesh/Barrel"),
	{ name: "mesh/lantern", state: Missing, users: ["prefab/yard", "prefab/tree"] },
	{ ..present("mesh/Lamp"), users: ["prefab/yard"] },
	{ ..present("prefab/tree"), users: ["prefab/yard"] },
	present("prefab/yard"),
	present("sound/wind"),
]

ids : Assets.Ids
ids = { filter: 1, clear: 2, open: 3, grid: 4, thumb: 5, first: 100 }

shown : Assets.Shown
shown = { assets: yard, room: { width: 700.0, height: 300.0 } }

context : Editor.Context
context = { prefab: { name: "", groups: [] }, selection: NoSelection, theme: Editor.dark }

still = {
	text: "",
	pastes: [],
	copies: [],
	held: [],
	pressed: [],
	pointer: { x: 0.0, y: 0.0, held: [], pressed: [], released: [], wheel: { dx: 0.0, dy: 0.0 } },
}

results = { ui: { over: [], corner: { x: 0.0, y: 0.0 }, scroll: [{ id: 4, view: { width: 688.0, height: 260.0 }, content: { width: 688.0, height: 400.0 } }] } }

Act : [Keys(List(U16)), Command(U16), Type(Str), Click(U64), Wait(F32)]

Play : { model : Assets, focus : Focus, commands : List(Editor.Command) }

# Plays the person's acts, one in each step, as the app would.
play : List(Editor.Asset), List(Act) -> Play
play = |assets, acts| acts.fold(
	{ model: Assets.init({ system: Other, ids }).model, focus: Focus.on(ids.grid), commands: [] },
	|{ model, focus, commands }, act| {
		{ input, events, dt } = match act {
			Keys(pressed) => { input: { ..still, pressed }, events: [], dt: 0.01 }
			Command(code) => { input: { ..still, held: [341], pressed: [341, code] }, events: [], dt: 0.01 }
			Type(text) => { input: { ..still, text }, events: [], dt: 0.01 }
			Click(id) => { input: still, events: [Pressed(Over(id)), Clicked(id)], dt: 0.01 }
			Wait(seconds) => { input: still, events: [], dt: seconds }
		}
		next = model.step({ context, shown: { ..shown, assets }, input, results, events, focus, dt })
		{ model: next.model, focus: next.focus, commands: commands.concat(next.commands) }
	},
)

names : Assets, List(Editor.Asset) -> List({ title : Str, names : List(Str) })
names = |model, assets| model.view(assets).sections.map(|section| { title: section.title, names: section.assets.map(|asset| asset.name) })

chosen_name : List(Act) -> Str
chosen_name = |acts| match play(yard, acts).model.view(yard).chosen {
	Chosen(asset) => asset.name
	NoAsset => ""
}

# The strings that show, in order.
strings : List(Act), List(Editor.Asset) -> List(Str)
strings = |acts, assets| {
	{ model, focus, .. } = play(assets, acts)
	model.pane({ shown: { ..shown, assets }, theme: Editor.dark, buttons: Button.idle, focus }).build({ panel: |_, children| children.join(), text: |text| [text.str] })
}

## The missing names come first, then each kind has a section, and the rest is under Other.
expect names(play(yard, []).model, yard) == [
	{ title: "Missing", names: ["mesh/lantern"] },
	{ title: "Prefabs", names: ["prefab/tree", "prefab/yard"] },
	{ title: "Meshes", names: ["mesh/Barrel", "mesh/Lamp"] },
	{ title: "Images", names: ["image/Bark"] },
	{ title: "Sounds", names: ["sound/wind"] },
	{ title: "Other", names: ["heightfield/mound"] },
]

## Each word that the person types must be in a name, and the case of a letter does not count.
expect names(play(yard, [Keys([key.slash]), Type("MESH la")]).model, yard) == [
	{ title: "Missing", names: ["mesh/lantern"] },
	{ title: "Meshes", names: ["mesh/Lamp"] },
]

## Escape clears the filter and keeps the focus in it. A second Escape goes back to the grid.
expect {
	typed = [Keys([key.slash]), Type("lamp")]
	first = play(yard, typed.append(Keys([key.escape])))
	second = play(yard, typed.concat([Keys([key.escape]), Keys([key.escape])]))
	cleared = play(yard, typed.append(Click(ids.clear)))
	(first.model.view(yard) == play(yard, []).model.view(yard), first.focus, first.model.is_editing(), second.focus, cleared == first) == (True, Focus.on(ids.filter), True, Focus.on(ids.grid), True)
}

## Command+F goes to the filter from another place, and the text of the filter stays when the focus leaves.
expect {
	model = Assets.init({ system: Other, ids }).model
	args = { context, shown, results, events: [], focus: Focus.on(77), dt: 0.01 }
	found = model.step({ context: args.context, shown: args.shown, input: { ..still, held: [341], pressed: [341, key.f] }, results: args.results, events: [], focus: args.focus, dt: 0.01 })
	left = play(yard, [Keys([key.slash]), Type("lamp"), Click(77), Wait(0.1)])
	(found.focus, found.model.is_editing(), names(left.model, yard).map(|section| section.title)) == (Focus.on(ids.filter), True, ["Meshes"])
}

## The first Prefab is chosen at the start, and the open one if there is one.
expect {
	open = yard.map(|asset| if (asset.name == "prefab/yard") { ..asset, state: Open } else asset)
	first = Assets.init({ system: Other, ids }).model
	(chosen_name([]), first.view(open).chosen) == ("prefab/tree", Chosen({ name: "prefab/yard", state: Open, users: [] }))
}

## The arrows go through the grid over the captions. Three cells of 220 pixels fit in 700.
expect [
	[key.right],
	[key.right, key.right],
	[key.right, key.down],
	[key.left],
	[key.up],
	[key.up, key.up],
	[key.end],
	[key.home],
	[key.page_down],
].map(|codes| chosen_name(codes.map(|code| Keys([code])))) == ["prefab/yard", "mesh/Barrel", "mesh/Lamp", "mesh/lantern", "mesh/lantern", "mesh/lantern", "heightfield/mound", "mesh/lantern", "heightfield/mound"]

## Enter, a double click and the button open the chosen Prefab. So does Enter in the filter.
expect {
	opens = |acts| play(yard, acts).commands
	(opens([Keys([key.enter])]), opens([Click(106), Click(106)]), opens([Click(106), Click(ids.open)]), opens([Keys([key.slash]), Type("yard"), Keys([key.enter])])) == (
		[OpenPrefab("prefab/tree")],
		[OpenPrefab("prefab/yard")],
		[OpenPrefab("prefab/yard")],
		[OpenPrefab("prefab/yard")],
	)
}

## Two slow clicks, a mesh and a missing name open nothing.
expect {
	opens = |acts| play(yard, acts).commands
	[
		[Click(106), Wait(0.5), Click(106)],
		[Click(106), Click(105)],
		[Click(102), Click(102)],
		[Click(103), Keys([key.enter])],
	].map(opens) == [[], [], [], []]
}

## The open Prefab and a Prefab of a project without a file have no button to open them.
expect {
	open = |state| [{ name: "prefab/yard", state, users: [] }]
	order = |assets| play(assets, []).model.focus_order(assets)
	(order(open(Present)), order(open(Open)), order(open(Missing))) == ([3, 1, 4], [1, 4], [1, 4])
}

## The Pane names who uses the chosen asset and says which names the project lacks.
expect {
	missing = strings([Click(103)], yard)
	tree = strings([], yard)
	mesh = strings([Click(104)], yard)
	(missing.sublist({ start: 0, len: 7 }), tree.sublist({ start: 1, len: 3 }), tree.contains("In yard"), mesh.sublist({ start: 1, len: 3 })) == (
		["Assets", "mesh/lantern", "Not in the project, but yard, tree use it", "Filter", "MISSING", "mesh/lantern", "Missing"],
		["prefab/tree", "Used by yard", "Open"],
		True,
		["mesh/Lamp", "Used by yard", "Filter"],
	)
}

## An empty grid says why it is empty.
expect (strings([Keys([key.slash]), Type("inn")], yard).last(), strings([], []).last()) == (Ok("No asset matches \"inn\"."), Ok("This project has no assets."))

## A long list draws only the rows that show, and a key that leaves them scrolls.
expect {
	many = List.repeat({}, 900).map_with_index(|_, index| present("mesh/part-${(index + 1000).to_str()}"))
	tall = { ..results, ui: { ..results.ui, scroll: [{ id: 4, view: { width: 688.0, height: 260.0 }, content: { width: 688.0, height: 10828.0 } }] } }
	start = Assets.init({ system: Other, ids }).model
	last = start.step({ context, shown: { ..shown, assets: many }, input: { ..still, pressed: [key.end] }, results: tall, events: [], focus: Focus.on(ids.grid), dt: 0.01 }).model
	drawn = |model| model.pane({ shown: { ..shown, assets: many }, theme: Editor.dark, buttons: Button.idle, focus: Focus.none }).build({ panel: |_, children| children.join(), text: |text| [text.str] })
	(drawn(start).len() < 40, drawn(start).contains("part-1000"), drawn(last).len() < 40, drawn(last).contains("part-1899")) == (True, True, True, True)
}
