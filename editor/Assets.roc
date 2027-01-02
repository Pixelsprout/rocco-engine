import Editor
import Filter
import ui.Button
import ui.Card
import ui.DoubleClick
import ui.Focus
import ui.GridKeys
import ui.KeyRepeat
import ui.Scroll
import ui.Shortcut
import ui.Tabs
import ui.Ui
import ui.Widget

## Lists the files of the Project by kind, with a filter, and asks the app to
## open a Prefab. It draws only the rows that show, and it loads nothing. The app
## gives it a Small Scene for the picture of each Prefab that `wanted` names.
Assets :: {
	ids : Assets.Ids,
	query : Str,
	chosen : [Default, Named(Str)],
	filter : Filter,
	scroll : Scroll,
	repeat : KeyRepeat,
	shortcut : Shortcut,
	clicks : DoubleClick,
	turn : Assets.Turn,
	drag : [NoDrag, Drag({ x : F32, y : F32, from : Assets.Turn })],
}.{

	## The Panel ids of the Mod, each one of its own. The asset at index `n` of the
	## list has the id `first + n`. The Small Scene of its picture has the same
	## id, and the one of the large preview has the id `preview`.
	Ids : { filter : U64, clear : U64, open : U64, place : U64, grid : U64, thumb : U64, preview : U64, first : U64 }

	## The angles of the preview in radians, on top of those of a picture.
	Turn : { yaw : F32, pitch : F32 }

	## The Small Scenes that the app has, and the ids of the Prefabs that did not
	## load.
	Pictures : { ready : List(U64), broken : List(U64) }

	## What the Mod shows: the assets and the size of its place in pixels. `target`
	## says if the person has a Prefab open that can take an asset.
	Shown : { assets : List(Editor.Asset), room : { width : F32, height : F32 }, target : Target }

	Target : [PrefabOpen, NoTarget]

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
			filter: Filter.new(system),
			scroll: Scroll.new({ id: ids.grid, thumb: ids.thumb, line: cell_height + gap, stick: NoStick }),
			repeat: KeyRepeat.idle,
			shortcut: Shortcut.idle,
			clicks: DoubleClick.idle,
			turn: { yaw: 0.0, pitch: 0.0 },
			drag: NoDrag,
		},
		commands: [],
	}

	## `events` and `focus` are the ones of `Button.update` and `Focus.update`,
	## with `focus_order` in the order. Send a `Copy` for each text in `copies`.
	##
	## Command+F puts the focus in the filter from everywhere, and a slash does it
	## from the grid. In the grid the arrows, Page Up, Page Down, Home and End
	## move the choice. Enter or a double click opens the chosen Prefab, and a
	## button asks the app to place the chosen mesh or Prefab. A drag on the preview
	## turns it.
	step : Assets, { context : Editor.Context, shown : Shown, input : Input(_, _), results : Results(_, _), events : List(Widget.Event), focus : Focus, dt : F32 } -> Step
	step = |model, { context, shown, input, results, events, focus, dt }| {
		clicked = click(model, { shown, events, focus, dt })
		{ shortcut, fired } = find_keys(model.shortcut, input)
		found = if (fired) { ..clicked, focus: Focus.on(model.ids.filter) } else clicked
		keyed = if (found.focus.is_on(model.ids.filter)) filter_keys(found, { shown, input }) else grid_keys(found, { shown, input, dt })
		written = write({ ..keyed, model: turn(keyed.model, { input, results }) }, { context, shown, input, results, events, dt })
		scroll = written.model.scroll.update({ input, results, focus: Focus.none })
		moved = { ..written.model, shortcut, scroll }
		is_moved = moved.query != model.query or moved.chosen != model.chosen
		{
			model: if (is_moved) reveal({ ..moved, turn: { yaw: 0.0, pitch: 0.0 }, drag: NoDrag }, shown) else moved,
			commands: match keyed.asks {
				Open => open_chosen(moved, shown.assets)
				Place => match moved.placeable(shown) {
					Asset(name) => [PlaceAsset(name)]
					Nothing => []
				}
				Nothing => []
			},
			focus: written.focus,
			copies: written.copies,
		}
	}

	## True while the filter has the edit. The keys of an undo should wait then.
	is_editing : Assets -> Bool
	is_editing = |model| model.filter.is_editing()

	## The ids that take the focus, from left to right and then down.
	focus_order : Assets, { assets : List(Editor.Asset), target : Target, ..shown } -> List(U64)
	focus_order = |{ ids, query, .. } as model, { assets, .. } as shown| List.join([
		if (open_chosen(model, assets).is_empty()) [] else [ids.open],
		if (model.placeable(shown) == Nothing) [] else [ids.place],
		[ids.filter],
		if (query == "") [] else [ids.clear],
		[ids.grid],
	])

	## The chosen asset, if it can go into the open Prefab.
	placeable : Assets, { assets : List(Editor.Asset), target : Target, ..shown } -> [Nothing, Asset(Str)]
	placeable = |model, { assets, target, .. }| match chosen_of(model, sections_of(model.query, assets)) {
		Ok({ asset: { name, state: Present, .. }, .. }) if target == PrefabOpen and (is_prefab(name) or name.starts_with("mesh/")) => Asset(name)
		_ => Nothing
	}

	## The assets of one kind that the filter lets through, and the chosen one.
	View : { sections : List({ title : Str, assets : List(Editor.Asset) }), chosen : [NoAsset, Chosen(Editor.Asset)] }

	view : Assets, List(Editor.Asset) -> View
	view = |model, assets| {
		sections = sections_of(model.query, assets)
		{
			sections: sections.map(|{ title, cells, .. }| { title, assets: cells.map(|cell| cell.asset) }),
			chosen: match chosen_of(model, sections) {
				Ok({ asset, .. }) => Chosen(asset)
				Err(NoAsset) => NoAsset
			},
		}
	}

	## The Prefabs that need a picture: the chosen one, which has the preview,
	## and those in the rows that show.
	wanted : Assets, { assets : List(Editor.Asset), room : { width : F32, height : F32 }, ..shown } -> { chosen : List({ id : U64, name : Str }), list : List({ id : U64, name : Str }), turn : Turn }
	wanted = |model, { assets, room, .. }| {
		sections = sections_of(model.query, assets)
		lines = lines_of(sections, grid_room(room).width)
		want = |{ id, asset }| { id: model.ids.first + id, name: asset.name }
		has_picture = |{ asset, .. }| is_prefab(asset.name) and asset.state != Missing
		# The host draws no picture outside the view, and the app waits for each one
		# that it loads. So a row that shows only its names must not count.
		offset = offset_of(model, { lines, room })
		shows_pictures = |{ top, .. }| top + picture_pad + picture.height > offset + 1.0 and top + picture_pad < offset + grid_room(room).height - 1.0
		cells = lines.keep_if(shows_pictures).join_map(
			|{ content, .. }| match content {
				Cells(row) => row.keep_if(has_picture)
				Caption(_) => []
			},
		)
		{
			chosen: match chosen_of(model, sections) {
				Ok(cell) if has_picture(cell) => [want(cell)]
				_ => []
			},
			list: cells.map(want),
			turn: model.turn,
		}
	}

	## The Mod drawn in the whole of `shown.room`: a row with the chosen asset and
	## the filter, and under it the grid with the preview beside it. The row starts with
	## `tabs`, which are the app's own.
	pane : Assets, { shown : Shown, tabs : Tabs, pictures : Pictures, theme : Editor.Theme, buttons : Button, focus : Focus } -> Ui.Node
	pane = |model, { shown, tabs, pictures, theme, buttons, focus }| {
		sections = sections_of(model.query, shown.assets)
		chosen = chosen_of(model, sections)
		style = { theme, buttons, focus }
		Panel(
			{ ..Ui.default_panel, direction: Col, width: Ui.grow, height: Ui.grow, gap: gap * 2.0 },
			[
				head(model, { chosen, shown, tabs, style }),
				Panel(
					{ ..Ui.default_panel, width: Ui.grow, height: Ui.grow, gap: gap * 2.0 },
					[grid(model, { sections, chosen, shown, pictures, style })].concat(preview(model, { chosen, shown, pictures, style })),
				),
			],
		)
	}

	## Two Assets are equal when their states are equal.
	is_eq : _
}

Style : { theme : Editor.Theme, buttons : Button, focus : Focus }

# `id` follows the place in the whole list, so a filter moves no id.
Cell : { id : U64, asset : Editor.Asset }

Section : { title : Str, cells : List(Cell), look : [Pictures, Names] }

# One line of the grid: a caption, or a row of cells of one height.
Line : { top : F32, height : F32, columns : Columns, content : [Caption(Str), Cells(List(Cell))] }

Columns : { count : U64, width : F32 }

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

# The size of a picture does not follow the Pane, so a picture whose meshes are
# gone stays sharp. A cell has a line for the name and one for the users.
picture : { width : F32, height : F32 }
picture = { width: 132.0, height: 84.0 }

picture_pad : F32
picture_pad = 6.0

picture_cell : { width : F32, height : F32 }
picture_cell = { width: picture.width + picture_pad * 2.0, height: picture.height + 52.0 }

# A Pane narrower than this has no preview.
min_preview_room : F32
min_preview_room = 600.0

max_preview_width : F32
max_preview_width = 360.0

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
	words = Filter.words(query)
	placed = assets.map_with_index(|asset, index| { id: index, asset })
	matched = if words.is_empty() {
		placed
	} else {
		placed.keep_if(|{ asset, .. }| Filter.is_match(words, asset.name))
	}
	is_missing = |{ asset, .. }| asset.state == Missing
	present = matched.drop_if(is_missing)
	List.join([
		[{ title: "Missing", look: Names, cells: matched.keep_if(is_missing) }],
		kinds.map(|{ prefix, title }| { title, look: if (is_prefab(prefix)) Pictures else Names, cells: present.keep_if(|{ asset, .. }| asset.name.starts_with(prefix)) }),
		[{ title: "Other", look: Names, cells: present.drop_if(|{ asset, .. }| kinds.any(|{ prefix, .. }| asset.name.starts_with(prefix))) }],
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

columns_of : { width : F32, least : F32 } -> Columns
columns_of = |{ width, least }| {
	room = (width - track_width).max(1.0)
	count = ((room + gap) / (least + gap)).to_u64_wrap().max(1)
	{ count, width: ((room + gap) / count.to_f32() - gap).to_i64_wrap().to_f32() }
}

# The rows under a caption all have one height.
lines_of : List(Section), F32 -> List(Line)
lines_of = |sections, width| {
	contents = sections.join_map(
		|{ title, cells, look }| {
			{ columns, height } = match look {
				Pictures => { columns: columns_of({ width, least: picture_cell.width }), height: picture_cell.height }
				Names => { columns: columns_of({ width, least: min_cell_width }), height: cell_height }
			}
			rows = cells.chunks_of(columns.count).map(|row| { content: Cells(row), columns, height })
			[{ content: Caption(title), columns, height: caption_height }].concat(rows)
		},
	)
	contents.fold(
		{ top: 0.0, lines: [] },
		|{ top, lines }, { content, columns, height }| { top: top + height + gap, lines: lines.append({ top, height, columns, content }) },
	).lines
}

# The lines in the view and up to `spare` pixels past it. The lines can be fewer
# than in the Frame that the offset comes from.
seen_lines : Assets, { lines : List(Line), room : { width : F32, height : F32 }, spare : F32 } -> List(Line)
seen_lines = |model, { lines, room, spare }| {
	offset = offset_of(model, { lines, room })
	lines.keep_if(|{ top, height, .. }| top + height > offset - spare and top < offset + grid_room(room).height + spare)
}

offset_of : Assets, { lines : List(Line), room : { width : F32, height : F32 } } -> F32
offset_of = |model, { lines, room }| model.scroll.offset().min(end_of(lines) - grid_room(room).height).max(0.0)

end_of : List(Line) -> F32
end_of = |lines| lines.last().map_ok(|{ top, height, .. }| top + height) ?? 0.0

preview_width : { width : F32, height : F32 } -> F32
preview_width = |{ width, height }| if (width < min_preview_room) 0.0 else ((height - head_height - gap * 2.0) * 4.0 / 3.0).max(160.0).min(max_preview_width).to_i64_wrap().to_f32()

# What the grid gets beside the preview and under the row with the filter.
grid_room : { width : F32, height : F32 } -> { width : F32, height : F32 }
grid_room = |room| {
	side = preview_width(room)
	{
		width: if (side == 0.0) room.width else room.width - side - gap * 2.0,
		height: (room.height - head_height - gap * 2.0).max(0.0),
	}
}

# --- Step ---

Acting : { model : Assets, focus : Focus, asks : [Nothing, Open, Place] }

# The pointer. The first click on a cell chooses it, and a second one opens it.
click : Assets, { shown : Assets.Shown, events : List(Widget.Event), focus : Focus, dt : F32 } -> Acting
click = |{ ids, .. } as model, { shown: { assets, .. }, events, focus, dt }| {
	events.fold(
		{ model: { ..model, clicks: model.clicks.wait(dt) }, focus, asks: Nothing },
		|acting, event| match event {
			Clicked(id) if id == ids.clear => { ..acting, model: search(acting.model, ""), focus: Focus.on(ids.filter) }
			# The button is gone after it opened a Prefab, so the grid takes its focus.
			Clicked(id) if id == ids.open => { ..acting, focus: Focus.on(ids.grid), asks: Open }
			# The next keys are for the new node, so Enter must not place another one.
			Clicked(id) if id == ids.place => { ..acting, focus: Focus.on(ids.grid), asks: Place }
			Clicked(id) if id == ids.grid => { ..acting, focus: Focus.on(ids.grid) }
			Clicked(id) if id >= ids.first => match assets.get(id - ids.first) {
				Ok({ name, .. }) => {
					{ clicks, is_second } = acting.model.clicks.click(name)
					{ model: { ..acting.model, chosen: Named(name), clicks }, focus: Focus.on(ids.grid), asks: if (is_second) Open else Nothing }
				}
				Err(_) => acting
			}
			_ => acting
		},
	)
}

# The drag starts on the preview and goes on outside it.
turn : Assets, { input : Assets.Input(_, _), results : Assets.Results(_, _) } -> Assets
turn = |model, { input: { pointer: { x, y, held, pressed, .. }, .. }, results }| {
	left = 0
	if !held.contains(left) {
		{ ..model, drag: NoDrag }
	} else if pressed.contains(left) {
		{ ..model, drag: if (results.ui.over.first() == Ok(model.ids.preview)) Drag({ x, y, from: model.turn }) else NoDrag }
	} else match model.drag {
		Drag({ x: start_x, y: start_y, from }) => {
			yaw = from.yaw - (x - start_x) * radians_per_pixel
			pitch = from.pitch + (y - start_y) * radians_per_pixel
			{ ..model, turn: { yaw, pitch: pitch.max(pitch_limits.low).min(pitch_limits.high) } }
		}
		NoDrag => model
	}
}

# The picture looks down by 0.45 radians, so the Camera stays between a little
# under the floor and almost straight above.
pitch_limits : { low : F32, high : F32 }
pitch_limits = { low: -0.75, high: 1.05 }

radians_per_pixel : F32
radians_per_pixel = 0.01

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
		{ ..in_grid, asks: Open }
	} else {
		acting
	}
}

grid_keys : Acting, { shown : Assets.Shown, input : Assets.Input(_, _), dt : F32 } -> Acting
grid_keys = |{ model, focus, .. } as acting, { shown, input, dt }| {
	is_here = focus.is_on(model.ids.grid)
	{ repeat, fired } = model.repeat.update({ input, keys: if (is_here) GridKeys.codes else [], dt })
	still = { ..acting, model: { ..model, repeat } }
	if !is_here {
		still
	} else if is_pressed(input, [key.slash]) {
		{ ..still, focus: Focus.on(model.ids.filter) }
	} else if is_pressed(input, [key.enter, key.kp_enter]) {
		{ ..still, asks: Open }
	} else {
		{ ..still, model: GridKeys.ways(fired).fold(still.model, |at, way| move(at, { shown, way })) }
	}
}

move : Assets, { shown : Assets.Shown, way : GridKeys.Way } -> Assets
move = |model, { shown: { assets, room, .. }, way }| {
	sections = sections_of(model.query, assets)
	placed = lines_of(sections, grid_room(room).width).keep_oks(
		|{ content, top, .. }| match content {
			Cells(row) => Ok({ row, top })
			Caption(_) => Err(NoCells)
		},
	)
	rows = placed.map(|line| line.row)
	cells = rows.join()
	at = match chosen_of(model, sections) {
		Ok(cell) => cell.id
		Err(NoAsset) => return model
	}
	index = cells.find_first_index(|cell| cell.id == at) ?? crash "Assets.move: the chosen cell is in the cells"
	row = rows.find_first_index(|each| each.any(|cell| cell.id == at)) ?? crash "Assets.move: the chosen cell is in a row"
	{ row: chosen_row, top } = placed.get(row) ?? crash "Assets.move: the row is in the lines"
	column = chosen_row.find_first_index(|cell| cell.id == at) ?? crash "Assets.move: the chosen cell is in its row"
	page = grid_room(room).height
	in_row = |to| {
		cells_there = rows.get(to.min(rows.len() - 1)) ?? crash "Assets.move: there is a row"
		cells_there.get(column.min(cells_there.len() - 1))
	}
	to = match way {
		Left => cells.get(if (index == 0) 0 else index - 1)
		Right => cells.get((index + 1).min(cells.len() - 1))
		Up => in_row(if (row == 0) 0 else row - 1)
		Down => in_row(row + 1)
		PageBack => in_row((placed.find_first_index(|line| line.top > top - page) ?? crash "Assets.move: the row itself is below the start of the page").min(if (row == 0) 0 else row - 1))
		PageForward => in_row(placed.count_if(|line| line.top < top + page).max(row + 2) - 1)
		First => cells.first()
		Last => cells.last()
	}
	{ asset, .. } = to ?? crash "Assets.move: each way goes to a cell"
	{ ..model, chosen: Named(asset.name) }
}

write : Acting, { context : Editor.Context, shown : Assets.Shown, input : Assets.Input(_, _), results : Assets.Results(_, _), events : List(Widget.Event), dt : F32 } -> { model : Assets, focus : Focus, copies : List(Str) }
write = |{ model, focus, .. }, { context, shown, input, results, events, dt }| {
	{ filter, query, focus: next, copies } = model.filter.update({ ids: filter_ids(model), query: model.query, width: filter_width(shown.room.width), input, results, events, focus, theme: context.theme.ui, dt })
	chosen = if (query == model.query) model.chosen else Default
	{ model: { ..model, filter, query, chosen }, focus: next, copies }
}

# The first row shows its caption too.
reveal : Assets, Assets.Shown -> Assets
reveal = |model, { assets, room, .. }| {
	sections = sections_of(model.query, assets)
	lines = lines_of(sections, grid_room(room).width)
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

# --- View ---

filter_width : F32 -> F32
filter_width = |width| if (width < 700.0) 180.0 else 260.0

filter_ids : Assets -> Filter.Ids
filter_ids = |{ ids, .. }| { field: ids.filter, clear: ids.clear }

head : Assets, { chosen : Try(Cell, [NoAsset]), shown : Assets.Shown, tabs : Tabs, style : Style } -> Ui.Node
head = |model, { chosen, shown, tabs, style }| {
	{ theme: { ui, .. }, buttons, focus } = style
	button = |id, label| buttons.tool({ id, label, look: Raised, theme: Button.field_corners(ui), focus })
	# Place comes last, so it is at one place with Open and without it. A second
	# click there never opens a Prefab.
	actions = List.join([
		if (open_chosen(model, shown.assets).is_empty()) [] else [button(model.ids.open, "Open")],
		if (model.placeable(shown) == Nothing) [] else [button(model.ids.place, "Place")],
	])
	room = shown.room.width - filter_width(shown.room.width) - 64.0 * actions.len().to_f32() - tabs.width(ui) - 50.0
	about = match chosen {
		Ok({ asset, .. }) => about_asset(asset, { ui, room })
		Err(NoAsset) => []
	}
	parts = List.join([
		[tabs.view({ buttons, focus, theme: ui }), Panel({ ..Ui.default_panel, width: Ui.grow, gap: 10.0, child_align: { x: Start, y: Center } }, about)],
		actions,
		[model.filter.view({ ids: filter_ids(model), query: model.query, width: filter_width(shown.room.width), theme: ui, buttons, focus })],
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

grid : Assets, { sections : List(Section), chosen : Try(Cell, [NoAsset]), shown : Assets.Shown, pictures : Assets.Pictures, style : Style } -> Ui.Node
grid = |model, { sections, chosen, shown: { assets, room, .. }, pictures, style }| {
	{ ui, .. } = style.theme
	fill = { ..Ui.default_panel, width: Ui.grow, height: Ui.grow }
	if sections.is_empty() {
		query = Ui.fit_text(Ui.text_in(ui.fonts.text, { str: model.query.trim(), size: Body, color: ui.text }), grid_room(room).width - 180.0).str
		words = if (assets.is_empty()) "This project has no assets." else "No asset matches \"${query}\"."
		return Panel(
			{ ..fill, id: model.ids.grid, child_align: { x: Center, y: Center } },
			[Text(Ui.text_in(ui.fonts.text, { str: words, size: Body, color: ui.detail_text }))],
		)
	}
	lines = lines_of(sections, grid_room(room).width)
	end = end_of(lines)
	offset = offset_of(model, { lines, room })
	drawn = seen_lines(model, { lines, room, spare: cell_height })
	first = drawn.first().map_ok(|{ top, .. }| top) ?? 0.0
	last = drawn.last().map_ok(|{ top, height, .. }| top + height) ?? 0.0
	space = |height| if (height > 0.0) [Panel({ ..Ui.default_panel, height: Fixed(height) }, [])] else []
	rows = drawn.map(
		|{ height, columns, content, .. }| match content {
			Caption(title) => Panel({ ..Ui.default_panel, height: Fixed(height), pad: { left: 4.0, right: 0.0, top: 0.0, bottom: 4.0 }, child_align: { x: Start, y: End } }, [Card.caption(ui, title)])
			Cells(cells) => Panel({ ..Ui.default_panel, height: Fixed(height), gap }, cells.map(|cell| cell_view(cell, { ids: model.ids, columns, height, is_chosen: chosen == Ok(cell), pictures, style })))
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

cell_view : Cell, { ids : Assets.Ids, columns : Columns, height : F32, is_chosen : Bool, pictures : Assets.Pictures, style : Style } -> Ui.Node
cell_view = |{ id, asset }, { ids, columns, height, is_chosen, pictures, style: { theme, buttons, focus } }| {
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
	has_picture = is_prefab(name) and state != Missing
	inner = if (has_picture) picture.width - 16.0 else columns.width - pad * 2.0 - 16.0
	# A missing name and an Other one keep the kind, which no caption gives.
	short = if (state == Missing) name else kinds.fold(name, |left, { prefix, .. }| left.drop_prefix(prefix))
	end = Ui.fit_text(Ui.text_in(ui.fonts.text, { str: detail, size: Small, color: if (state == Missing) ui.error else ui.detail_text }), if (has_picture) inner else inner * 0.5)
	end_width = if (detail == "" or has_picture) 0.0 else Ui.measure_text(end).width + 8.0
	label = Ui.fit_text(Ui.text_in(ui.fonts.text, { str: short, size: Body, color: ui.quiet_text }), inner - end_width)
	state_of_choice = if (!is_chosen) Idle else if (focus.is_on(ids.grid)) Focused else Chosen
	colors = { ..Button.themed(Button.field_corners(ui), Flat), radius: { ..ui.radius, button: ui.radius.field } }
	choice = { ..buttons.choice({ id: ids.first + id, width: Fixed(columns.width), theme: colors, state: state_of_choice }), height: Fixed(height) }
	if has_picture {
		line = |config, children| Panel({ ..config, width: Fixed(picture.width), gap: 8.0, child_align: { x: Start, y: Center } }, children)
		return Panel(
			{ ..choice, direction: Col, gap: 2.0, pad: Ui.pad_all(picture_pad), child_align: { x: Center, y: Start } },
			[
				Panel({ ..picture_panel(ids.first + id, { pictures, ui }), width: Fixed(picture.width), height: Fixed(picture.height) }, []),
				line({ ..Ui.default_panel, height: Fixed(20.0) }, [Widget.block({ size: 8.0, radius: 2.0, color: mark }), Text(label)]),
				line({ ..Ui.default_panel, height: Fixed(14.0), pad: { left: 16.0, right: 0.0, top: 0.0, bottom: 0.0 } }, if (detail == "") [] else [Text(end)]),
			],
		)
	}
	Panel(
		{
			..choice,
			pad: { left: pad, right: pad, top: 0.0, bottom: 0.0 },
			gap: 8.0,
		},
		[
			Widget.block({ size: 8.0, radius: 2.0, color: mark }),
			Panel({ ..Ui.default_panel, width: Ui.grow }, [Text(label)]),
		].concat(if (detail == "") [] else [Text(end)]),
	)
}

# The background shows until the picture is there.
picture_panel : U64, { pictures : Assets.Pictures, ui : Ui.Theme } -> Ui.PanelConfig
picture_panel = |id, { pictures, ui }| {
	..Ui.default_panel,
	radius: ui.radius.field,
	background: ui.window,
	image: if (pictures.ready.contains(id)) SmallScene(id) else NoImage,
}

preview : Assets, { chosen : Try(Cell, [NoAsset]), shown : Assets.Shown, pictures : Assets.Pictures, style : Style } -> List(Ui.Node)
preview = |{ ids, .. }, { chosen, shown: { room, .. }, pictures, style: { theme: { ui, .. }, .. } }| {
	width = preview_width(room)
	if width == 0.0 {
		return []
	}
	words = match chosen {
		_ if pictures.ready.contains(ids.preview) => ""
		Ok({ id, .. }) if pictures.broken.contains(ids.first + id) => "This Prefab did not load."
		Ok({ asset: { name, state, .. }, .. }) if is_prefab(name) and state != Missing => "Loading ..."
		_ => "Choose a Prefab to see it here."
	}
	text = Text({ ..Ui.text_in(ui.fonts.text, { str: words, size: Small, color: ui.detail_text }), wrap: Words })
	[
		Panel(
			{ ..picture_panel(ids.preview, { pictures, ui }), id: ids.preview, width: Fixed(width), height: Ui.grow, pad: Ui.pad_all(12.0), child_align: { x: Center, y: Center } },
			if (words == "") [] else [text],
		),
	]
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
ids = { filter: 1, clear: 2, open: 3, grid: 4, thumb: 5, preview: 6, place: 7, first: 100 }

shown : Assets.Shown
shown = { assets: yard, room: { width: 1060.0, height: 300.0 }, target: NoTarget }

one_tab : Tabs
one_tab = Tabs.new({ tabs: [{ id: 999, label: "Assets" }], selected: 999 })

no_pictures : Assets.Pictures
no_pictures = { ready: [], broken: [] }

context : Editor.Context
context = { prefab: { name: "", nodes: [] }, selection: [], theme: Editor.dark }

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
	model.pane({ shown: { ..shown, assets }, tabs: one_tab, pictures: no_pictures, theme: Editor.dark, buttons: Button.idle, focus }).build({ panel: |_, children| children.join(), text: |text| [text.str] })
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

## The arrows go through the grid over the captions. Three names fit in a row beside the preview.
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
	[key.page_down, key.page_down],
	[key.end, key.page_up],
].map(|codes| chosen_name(codes.map(|code| Keys([code])))) == ["prefab/yard", "mesh/Barrel", "mesh/Lamp", "mesh/lantern", "mesh/lantern", "mesh/lantern", "heightfield/mound", "mesh/lantern", "image/Bark", "heightfield/mound", "mesh/Barrel"]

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
	order = |assets| play(assets, []).model.focus_order({ ..shown, assets })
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
expect (strings([Keys([key.slash]), Type("inn")], yard).contains("No asset matches \"inn\"."), strings([], []).contains("This project has no assets.")) == (True, True)

## A long list draws only the rows that show, and a key that leaves them scrolls.
expect {
	many = List.repeat({}, 900).map_with_index(|_, index| present("mesh/part-${(index + 1000).to_str()}"))
	tall = { ..results, ui: { ..results.ui, scroll: [{ id: 4, view: { width: 688.0, height: 260.0 }, content: { width: 688.0, height: 10828.0 } }] } }
	start = Assets.init({ system: Other, ids }).model
	last = start.step({ context, shown: { ..shown, assets: many }, input: { ..still, pressed: [key.end] }, results: tall, events: [], focus: Focus.on(ids.grid), dt: 0.01 }).model
	drawn = |model| model.pane({ shown: { ..shown, assets: many }, tabs: one_tab, pictures: no_pictures, theme: Editor.dark, buttons: Button.idle, focus: Focus.none }).build({ panel: |_, children| children.join(), text: |text| [text.str] })
	(drawn(start).len() < 40, drawn(start).contains("part-1000"), drawn(last).len() < 40, drawn(last).contains("part-1899")) == (True, True, True, True)
}

## The chosen Prefab and those in the rows that show need a picture. A missing one and a mesh have none.
expect {
	many = List.repeat({}, 100).map_with_index(|_, index| present("prefab/house-${(index + 100).to_str()}"))
	model = |acts, assets| play(assets, acts).model.wanted({ ..shown, assets })
	gone = model([], [{ name: "prefab/inn", state: Missing, users: [] }])
	mesh = model([Click(102)], yard)
	first = model([], many)
	(gone.chosen, gone.list, mesh.chosen, mesh.list.map(|each| each.id), first.chosen.map(|each| each.name), first.list.len()) == ([], [], [], [105, 106], ["prefab/house-100"], 8)
}

# The Small Scenes that the Pane shows.
small_scenes : List(Act), { ready : List(U64), room : { width : F32, height : F32 } } -> List(U64)
small_scenes = |acts, { ready, room }| {
	{ model, focus, .. } = play(yard, acts)
	model.pane({ shown: { ..shown, room }, tabs: one_tab, pictures: { ready, broken: [] }, theme: Editor.dark, buttons: Button.idle, focus }).build({
		panel: |panel, children| {
			own = match panel.image {
				SmallScene(id) => [id]
				_ => []
			}
			own.concat(children.join())
		},
		text: |_| [],
	})
}

## Each Prefab shows the picture that the app has, and the chosen one also has the preview. A narrow Pane has no place for the preview.
expect {
	narrow = { width: 500.0, height: 300.0 }
	(small_scenes([], { ready: [105, 6], room: shown.room }), small_scenes([], { ready: [105, 106, 6], room: narrow })) == ([105, 6], [105, 106])
}

## The preview says why it is empty.
expect {
	says = |acts, broken| {
		{ model, focus, .. } = play(yard, acts)
		model.pane({ shown, tabs: one_tab, pictures: { ready: [], broken }, theme: Editor.dark, buttons: Button.idle, focus }).build({ panel: |_, children| children.join(), text: |text| [text.str] }).last()
	}
	(says([], []), says([], [105]), says([Click(102)], [])) == (Ok("Loading ..."), Ok("This Prefab did not load."), Ok("Choose a Prefab to see it here."))
}

## A drag that starts on the preview turns it, also outside it. Another choice starts at rest again.
expect {
	send = |model, { x, y, pressed, held, over, events }| model.step({
		context,
		shown,
		input: { ..still, pointer: { ..still.pointer, x, y, pressed, held } },
		results: { ..results, ui: { ..results.ui, over } },
		events,
		focus: Focus.on(ids.grid),
		dt: 0.01,
	}).model
	start = play(yard, []).model
	drag = |over| {
		pressed = send(start, { x: 10.0, y: 10.0, pressed: [0], held: [0], over, events: [] })
		send(pressed, { x: -90.0, y: 60.0, pressed: [], held: [0], over: [], events: [] })
	}
	turned = drag([ids.preview])
	other = send(turned, { x: 0.0, y: 0.0, pressed: [], held: [], over: [], events: [Clicked(106)] })
	[turned, drag([ids.grid]), other].map(|model| model.wanted(shown).turn) == [{ yaw: 1.0, pitch: 0.5 }, { yaw: 0.0, pitch: 0.0 }, { yaw: 0.0, pitch: 0.0 }]
}

## A row that shows only its names needs no picture. The first row ends 164 pixels down, and its pictures end at 118.
expect {
	many = List.repeat({}, 100).map_with_index(|_, index| present("prefab/house-${(index + 100).to_str()}"))
	first_at = |y| {
		start = play(many, []).model
		scrolled = {
			..start,
			scroll: start.scroll.update({
				input: { ..still, pointer: { ..still.pointer, wheel: { dx: 0.0, dy: -y / 36.0 } } },
				results: { ..results, ui: { ..results.ui, over: [ids.grid], scroll: [{ id: ids.grid, view: { width: 688.0, height: 260.0 }, content: { width: 688.0, height: 3500.0 } }] } },
				focus: Focus.none,
			}),
		}
		scrolled.wanted({ ..shown, assets: many }).list.first().map_ok(|each| each.name)
	}
	(first_at(110.0), first_at(125.0)) == (Ok("prefab/house-100"), Ok("prefab/house-104"))
}

## The button places the chosen mesh or Prefab while the app has a place for it. The open Prefab, a missing name and a sound have no button. Enter and a double click still open. Place is at the end, so it stays at one place with Open and without it.
expect {
	open = yard.map(|asset| if (asset.name == "prefab/yard") { ..asset, state: Open } else asset)
	with_target = { ..shown, assets: open, target: PrefabOpen }
	after = |acts, target| {
		{ model, focus, .. } = play(open, acts)
		placed = { ..with_target, target }
		{ commands, .. } = model.step({ context, shown: placed, input: still, results, events: [Clicked(ids.place)], focus, dt: 0.01 })
		(model.placeable(placed), commands, model.focus_order(placed).keep_if(|id| [ids.open, ids.place].contains(id)))
	}
	cases = [
		after([Click(105)], PrefabOpen),
		after([Click(102)], PrefabOpen),
		after([Click(106)], PrefabOpen),
		after([Click(103)], PrefabOpen),
		after([Click(107)], PrefabOpen),
		after([Click(102)], NoTarget),
	]
	nothing = (Nothing, [], [])
	cases == [(Asset("prefab/tree"), [PlaceAsset("prefab/tree")], [ids.open, ids.place]), (Asset("mesh/Barrel"), [PlaceAsset("mesh/Barrel")], [ids.place]), nothing, nothing, nothing, nothing]
}
