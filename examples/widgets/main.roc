app [init, launch, loaded, step, view] { pf: platform "../../platform/main.roc", roc: "0.1.0", ui: "../../packages/ui/main.roc" }

# A game for the Bridge check: every widget of packages/ui, a level that a held
# arrow key moves and Image Panels from a sprite sheet. It Tells each click on
# the port widgets. draw_sheet.py draws assets/images/sheet.png.

import ui.Ui
import ui.Accordion
import ui.Button
import ui.Card
import ui.Checkbox
import ui.Dropdown
import ui.Focus
import ui.KeyRepeat
import ui.MenuBar
import ui.NumberField
import ui.Scroll
import ui.Slider
import ui.Split
import ui.Tabs
import ui.TextField
import ui.TreeView
import ui.ValueField
import ui.Widget
import pf.Vocabulary exposing [Command, Element, Manifest]
import pf.Config
import pf.Image
import pf.Input
import pf.Key
import pf.Launch
import pf.MouseButton
import pf.Port
import pf.QueryResults
import pf.Scene

Model : {
	buttons : Button,
	focus : Focus,
	filter : Dropdown,
	details : Accordion,
	log : Scroll,
	lines : List(Str),
	repeat : KeyRepeat,
	level : I64,
	sheet : U32,
	menu : MenuBar,
	pictures : [Shown, Hidden],
	tabs : Tabs,
	tree : TreeView,
	number : NumberField,
	position : List(NumberField.Field),
	text : TextField,
	name : Str,
	search : Str,
	post : U64,
	selected : [NoSelection, Selected(U64)],
	tool : U64,
	lit : Checkbox,
	brightness : Slider,
	panes : Split,
	rows : Split,
}

# The Bridge check points at these ids, at the 960 by 540 window of
# Launch.default.
add_id : U64
add_id = 1

filter_id : U64
filter_id = 2

menu_id : U64
menu_id = 3

details_id : U64
details_id = 4

log_id : U64
log_id = 5

thumb_id : U64
thumb_id = 6

icon_id : U64
icon_id = 7

edit_menu_id : U64
edit_menu_id = 20

view_menu_id : U64
view_menu_id = 21

add_item_id : U64
add_item_id = 22

clear_item_id : U64
clear_item_id = 23

pictures_item_id : U64
pictures_item_id = 24

tree_tab_id : U64
tree_tab_id = 30

values_tab_id : U64
values_tab_id = 31

find_tab_id : U64
find_tab_id = 32

# The id and the frame of each tool. One of them is always on.
tools : List({ id : U64, image : U32 })
tools = [{ id: 35, image: 0 }, { id: 36, image: 1 }, { id: 37, image: 2 }]

tree_id : U64
tree_id = 40

# The x, the y and the z of the Values tab.
start_position : List(NumberField.Field)
start_position = {
	axis = |{ id, value, str, color }| { id, value, limit: NoLimit, label: { str, color }, width: 124.0 }
	[axis({ id: 50, value: 4.0, str: "x", color: theme.error }), axis({ id: 51, value: 0.5, str: "y", color: theme.success }), axis({ id: 52, value: -2.0, str: "z", color: theme.accent })]
}

name_id : U64
name_id = 53

search_id : U64
search_id = 54

posts_id : U64
posts_id = 80

lit_id : U64
lit_id = 70

brightness_ids : { track : U64, fill : U64, thumb : U64 }
brightness_ids = { track: 71, fill: 72, thumb: 73 }

# The handle between the settings and the lamp, and the one under the lamp.
panes_id : U64
panes_id = 74

rows_id : U64
rows_id = 75

# Eight lamps of five rows each. The ids start at 100, and a Light takes no
# click.
lamps : List(TreeView.Row)
lamps = List.repeat({}, 8).map_with_index(
	|_, index| {
		id = 100 + index * 5
		part = |offset, label| { id: id + offset, label, depth: 1, mark: Ui.srgb(0x4da3ff), detail: "Draw" }
		[
			{ id, label: "Lamp ${(index + 1).to_str()}", depth: 0, mark: theme.accent, detail: "Group" },
			part(1, "Pole"),
			part(2, "Shade"),
			part(3, "Bulb"),
			{ id: 0, label: "Glow", depth: 1, mark: theme.success, detail: "Light" },
		]
	},
).join()

# The files that the Find tab searches.
posts : List({ id : U64, path : Str })
posts = [
	{ id: 81, path: "lamps/street/oak-avenue/tall-post" },
	{ id: 82, path: "lamps/street/harbour/short-post" },
	{ id: 83, path: "lamps/garden/behind-the-old-mill/stone-lantern" },
	{ id: 84, path: "lamps/indoor/reading-lamp" },
]

# The sheet is four 16 by 16 frames in a row: a plus, a heart, a star and a gem.
frame : U32 -> [Whole, Px({ x : U32, y : U32, w : U32, h : U32 })]
frame = |index| Px({ x: index * 16, y: 0, w: 16, h: 16 })

jobs : List({ id : U64, label : Str })
jobs = [{ id: 10, label: "All jobs" }, { id: 11, label: "Ready" }, { id: 12, label: "Claimed" }, { id: 13, label: "Merged" }]

# region: widgets-theme
# The stock dark UI theme in the example's own colours and font.
theme : Ui.Theme
theme = {
	..Ui.dark,
	surface: { r: 0.08, g: 0.09, b: 0.12, a: 0.95 },
	button: { r: 0.22, g: 0.24, b: 0.3, a: 1.0 },
	hover: { r: 0.25, g: 0.45, b: 0.75, a: 1.0 },
	pressed: { r: 0.1, g: 0.2, b: 0.4, a: 1.0 },
	focus: { r: 0.55, g: 0.4, b: 0.15, a: 1.0 },
	text: { r: 0.95, g: 0.95, b: 0.95, a: 1.0 },
	border: { ..Ui.dark.border, color: { r: 0.22, g: 0.24, b: 0.3, a: 1.0 } },
	radius: { ..Ui.dark.radius, button: 4.0 },
	pad: { ..Ui.dark.pad, button: Ui.pad_all(7.0) },
	fonts: { ..Ui.dark.fonts, text: { ..Ui.dark.fonts.text, face: AtkinsonHyperlegible, body: 18.0 } },
}

# endregion

body_text : Str
body_text = "Tab moves the focus. Enter clicks."

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Widgets" } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |config| {
	model = {
		buttons: Button.idle,
		focus: Focus.none,
		filter: Dropdown.new({ button: filter_id, menu: menu_id, items: jobs, selected: 0 }),
		details: Accordion.new({ header: details_id, shown: Closed }),
		log: Scroll.new({ id: log_id, thumb: thumb_id, line: 18.0, stick: StickToBottom }),
		lines: ["Line 1", "Line 2", "Line 3", "Line 4", "Line 5", "Line 6", "Line 7", "Line 8", "Line 9", "Line 10", "Line 11", "Line 12"],
		repeat: KeyRepeat.idle,
		level: 0,
		sheet: 0,
		menu: MenuBar.closed,
		pictures: Shown,
		tabs: Tabs.new({ tabs: [{ id: tree_tab_id, label: "Tree" }, { id: values_tab_id, label: "Values" }, { id: find_tab_id, label: "Find" }], selected: tree_tab_id }),
		tree: TreeView.new({ id: tree_id, thumb: tree_id + 1 }),
		number: NumberField.new(config.system),
		position: start_position,
		text: TextField.new(config.system),
		name: "Lamp post",
		search: "",
		post: 81,
		selected: NoSelection,
		tool: 35,
		lit: Checkbox.new({ id: lit_id, mark: Checked }),
		brightness: Slider.new({ ids: brightness_ids, min: 0.0, max: 100.0, step: 5.0, value: 50.0 }),
		panes: Split.new({ handle: panes_id, axis: Row, ratio: 0.5, min: { first: 160.0, second: 80.0 } }),
		rows: Split.new({ handle: rows_id, axis: Col, ratio: 0.7, min: { first: 40.0, second: 44.0 } }),
	}
	{ model, commands: [Load({ pack: "widgets", assets: ["image/sheet"] })] }
}

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, manifest| { ..model, sheet: Image.resolve(manifest, "image/sheet") }

# An open menu uses the arrows, so Tab does not start an edit under it.
field_ids : Model -> List(U64)
field_ids = |model| if model.menu.is_open() {
	[]
} else if model.tabs.selected() == values_tab_id {
	model.position.map(|field| field.id).append(name_id)
} else if model.tabs.selected() == find_tab_id {
	[search_id, posts_id]
} else {
	[]
}

name_field : Model -> TextField.Field
name_field = |model| { id: name_id, text: model.name, placeholder: "", width: 180.0 }

search_field : Model -> TextField.Field
search_field = |model| { id: search_id, text: model.search, placeholder: "Search the lamps", width: 260.0 }

# An edit ends when its field leaves this list, so it follows the tab.
text_fields : Model -> List(TextField.Field)
text_fields = |model| if (model.tabs.selected() == find_tab_id) [search_field(model)] else [name_field(model)]

focus_order : Model -> List(U64)
focus_order = |model| List.join([
	[add_id],
	model.filter.focus_order(),
	[details_id, log_id, icon_id],
	model.menu.focus_order(menus(model)),
	tools.map(|tool| tool.id),
	model.tabs.focus_order(),
	[tree_id],
	field_ids(model),
	[lit_id, brightness_ids.track],
])

# region: widgets-step
step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| {
	pointer = model.buttons.update({ input, results })
	keys = model.focus.update({ input, order: focus_order(model) })
	events = List.join([pointer.events, keys.events])
	is_clicked = |id| events.contains(Clicked(id))
	picked = model.filter.update(events)
	number = model.number.update({ input, results, events, focus: keys.focus, fields: model.position, is_finished: False, theme, dt })
	text = model.text.update({ input, results, events, focus: number.focus, fields: text_fields(model), is_finished: False, theme, dt })
	post = posts.find_first(|each| is_clicked(each.id))
	focus = if (post.is_ok()) Focus.on(posts_id) else text.focus
	menu = model.menu.update({ input, events, focus, menus: menus(model) })
	tree = model.tree.update({ rows: lamps, selected: model.selected, input, results, events, focus: menu.focus, dt })
	panes = model.panes.update({ input, results, size: lamp_size.width })
	brightness = model.brightness.update({ input, results, focus: tree.focus, dt, width: slider_width(panes) })
	# An open menu, the edit of a field and a focused Slider use the arrows.
	is_taken = model.menu.is_open() or model.number.is_editing() or model.text.is_editing() or brightness.focus.is_on(brightness_ids.track)
	arrows = model.repeat.update({ input, keys: if (is_taken) [] else [Key.code(Left), Key.code(Right)], dt })
	next = {
		buttons: pointer.buttons,
		focus: brightness.focus,
		filter: picked.dropdown,
		details: model.details.update(events),
		log: model.log.update({ input, results, focus: tree.focus }),
		lines: if is_clicked(clear_item_id) {
			[]
		} else if is_clicked(add_id) or is_clicked(add_item_id) {
			model.lines.append("Line ${(model.lines.len() + 1).to_str()}")
		} else {
			model.lines
		},
		repeat: arrows.repeat,
		level: arrows.fired.fold(model.level, |level, code| if (code == Key.code(Right)) level + 1 else level - 1),
		sheet: model.sheet,
		menu: menu.bar,
		pictures: if (is_clicked(pictures_item_id)) (if (model.pictures == Shown) Hidden else Shown) else model.pictures,
		tabs: model.tabs.update(events),
		tree: tree.tree,
		number: number.number,
		position: match number.applied {
			Applied({ id, value }) => model.position.map(|field| if (field.id == id) { ..field, value } else field)
			Unchanged => model.position
		},
		text: text.text,
		name: match text.applied {
			Applied({ id, text: name }) if id == name_id => name
			_ => model.name
		},
		# The text now and not the applied one, so the list follows each key.
		search: text.text.current(search_field(model)),
		post: post.map_ok(|each| each.id) ?? model.post,
		selected: match tree.selection {
			Selected(id) => Selected(id)
			Unchanged => model.selected
		},
		tool: tools.find_first(|tool| is_clicked(tool.id)).map_ok(|tool| tool.id) ?? model.tool,
		lit: model.lit.update(events),
		brightness: brightness.slider,
		panes,
		rows: model.rows.update({ input, results, size: lamp_size.height }),
	}
	copies = number.copies.concat(text.copies).map(|str| Copy(str))
	{ model: next, commands: tells(events, picked.selection).concat(copies) }
}

# endregion

tells : List(Widget.Event), [Selected(U64), Unchanged] -> List(Command)
tells = |events, selection| {
	clicks = events.fold(
		[],
		|commands, event| match event {
			Clicked(id) => commands.append(Port.tell("widgets", "clicked ${id.to_str()}"))
			Pressed(_) => commands
		},
	)
	match selection {
		Selected(index) => clicks.append(Port.tell("widgets", "selected ${index.to_str()}"))
		Unchanged => clicks
	}
}

# region: widgets-element
element : Ui.Node -> Element
element = |node| node.build({ panel: |config, children| Panel(config, children), text: |text| Text(text) })

# endregion

# region: widgets-view
view : Model -> Vocabulary.Scene
view = |model| {
	{ buttons, focus, .. } = model
	add = buttons.view({ id: add_id, label: "Add line", width: Fixed(160.0), theme, focus })
	filter = model.filter.view({ buttons, focus, width: Fixed(160.0), theme })
	details = model.details.view({ buttons, focus, label: "Details", width: Fixed(420.0), theme, body: [Widget.label(theme, body_text)] })
	rows = model.lines.map(|line| Widget.label(theme, Ui.fit(line, { size: 18.0, width: 404.0 })))
	log = model.log.view({ rows, width: Fixed(420.0), height: Fixed(108.0), theme })
	level = Widget.label(theme, "Level ${model.level.to_str()}")
	panel = Panel({ ..Ui.float_at(LeftTop, { x: 16.0, y: 16.0 }), direction: Col, gap: 8.0 }, [Panel({ ..Ui.default_panel, gap: 8.0 }, [add, filter]), details, log, level])
	pictures = if (model.sheet == 0 or model.pictures == Hidden) [] else [images(model)]
	# The menu bar is last, so its open menu is on top.
	{ ..Scene.empty, ui: List.join([[element(panel)], pictures, [element(lamp_panes(model)), element(lamp_card(model)), element(menu_bar(model))]]) }
}

# endregion

# region: widgets-menu
# The menus follow the Model: there is nothing to clear in an empty log.
menus : Model -> List(MenuBar.Menu)
menus = |model| {
	add = { id: add_item_id, label: "Add line", mark: NoMark }
	clear = { id: clear_item_id, label: "Clear the log", mark: NoMark }
	pictures = { id: pictures_item_id, label: "Pictures", mark: if (model.pictures == Shown) Marked else NoMark }
	[
		{ id: edit_menu_id, label: "Edit", items: if (model.lines.is_empty()) [add] else [add, clear] },
		{ id: view_menu_id, label: "View", items: [pictures] },
	]
}

menu_bar : Model -> Ui.Node
menu_bar = |model| {
	titles = model.menu.view({ menus: menus(model), buttons: model.buttons, focus: model.focus, theme })
	Panel({ ..Ui.float_at(LeftTop, { x: 524.0, y: 16.0 }), pad: Ui.pad_all(6.0), background: theme.surface, radius: theme.radius.card }, [titles])
}

# endregion

# region: widgets-card
# A Card with a heading, three icon tools, and a tab for the tree and one for
# the values of the selected row.
lamp_card : Model -> Ui.Node
lamp_card = |model| {
	{ buttons, focus, .. } = model
	row = match model.selected {
		Selected(id) => lamps.find_first(|lamp| lamp.id == id)
		NoSelection => Err(NotFound)
	}
	heading = match row {
		Ok({ id, label, detail, .. }) => { title: label, details: [detail, "id ${id.to_str()}"] }
		Err(NotFound) => { title: "Lamps", details: ["${lamps.len().to_str()} rows"] }
	}
	icons = tools.map(
		|{ id, image }| buttons.icon({
			id,
			image: { ..Image.default, id: model.sheet, region: frame(image), filter: Nearest },
			look: if (id == model.tool) Active else Flat,
			theme,
			focus,
		}),
	)
	page = if model.tabs.selected() == find_tab_id {
		find_page(model)
	} else if model.tabs.selected() == tree_tab_id {
		list = model.tree.view({ rows: lamps, selected: model.selected, buttons, theme })
		Panel({ ..Ui.default_panel, width: Ui.grow, height: Ui.grow }, [list, model.tree.scrollbar(theme)])
	} else {
		position = model.position.map(|field| model.number.view({ field, buttons, focus, theme }))
		name = model.text.view({ field: name_field(model), buttons, focus, theme })
		Widget.column(
			12.0,
			[
				Card.section({ theme, title: "Position", gap: 6.0 }, [Widget.row(6.0, position)]),
				Card.section({ theme, title: "Name", gap: 6.0 }, [name]),
				Card.divided(theme, Card.section({ theme, title: "Mesh", gap: 6.0 }, [ValueField.view(theme, { label: NoLabel, value: "mesh/lamp" })])),
			],
		)
	}
	Panel(
		{ ..Card.panel(theme), width: Fixed(420.0), height: Fixed(428.0), floating: Ui.float_at(RightTop, { x: -16.0, y: 96.0 }).floating },
		[
			Card.heading(theme, heading),
			Widget.row(16.0, [model.tabs.view({ buttons, focus, theme }), Panel({ ..Ui.default_panel, gap: theme.gap.items }, icons)]),
			page,
		],
	)
}

# endregion

# region: widgets-find
# A search field that filters with each key, and the choices that match. The
# list has the focus and not a choice.
find_page : Model -> Ui.Node
find_page = |model| {
	{ buttons, focus, .. } = model
	matches = posts.keep_if(|post| post.path.contains(model.search.trim().with_ascii_lowercased()))
	choices = matches.map(
		|{ id, path }| {
			state = if (id != model.post) Idle else if (focus.is_on(posts_id)) Focused else Chosen
			end = Ui.fit_text_start(Ui.text_in(theme.fonts.code, { str: path, size: Small, color: theme.text }), 240.0)
			Panel(buttons.choice({ id, width: Fixed(260.0), theme, state }), [Text(end)])
		},
	)
	list = Panel({ ..Ui.default_panel, id: posts_id, direction: Col, gap: theme.gap.parts }, choices)
	Widget.column(12.0, [model.text.view({ field: search_field(model), buttons, focus, theme }), list])
}

# endregion

# region: widgets-split
# The whole Split in pixels. Its Panes follow from it.
lamp_size : { width : F32, height : F32 }
lamp_size = { width: 420.0, height: 236.0 }

# The first Pane has 12 pixels of padding on each side of the Slider.
slider_width : Split -> F32
slider_width = |panes| panes.sizes(lamp_size.width).first - 24.0

# The settings of a lamp beside a second Split, with the lamp above its size.
lamp_panes : Model -> Ui.Node
lamp_panes = |model| {
	{ buttons, focus, lit, brightness, panes, rows, .. } = model
	pane = { ..Ui.default_panel, width: Ui.grow, height: Ui.grow, direction: Col, pad: Ui.pad_all(12.0), gap: 12.0, background: theme.surface }
	settings = Panel(
		pane,
		[
			lit.view({ label: "Lamp on", buttons, focus, theme }),
			Widget.label(theme, "Brightness ${brightness.value().to_str()}"),
			brightness.view({ width: slider_width(panes), focus, theme }),
		],
	)
	light = if (lit.is_checked()) brightness.value() / 100.0 else 0.0
	lamp = Panel({ ..pane, background: { ..theme.accent, a: light } }, [])
	{ second: width, .. } = panes.sizes(lamp_size.width)
	{ first: height, .. } = rows.sizes(lamp_size.height)
	caption = Panel(pane, [Widget.label(theme, "${width.to_str()} x ${height.to_str()}")])
	right = rows.view({ first: lamp, second: caption, size: lamp_size.height, buttons, theme })
	Panel(
		{ ..Ui.float_at(LeftBottom, { x: 16.0, y: -16.0 }), width: Fixed(lamp_size.width), height: Fixed(lamp_size.height), background: theme.window },
		[panes.view({ first: settings, second: right, size: lamp_size.width, buttons, theme })],
	)
}

# endregion

# region: widgets-images
# An icon Button, a tinted icon, the whole sheet fit into a square, and one
# frame of the sheet.
images : Model -> Element
images = |model| {
	sheet = { ..Image.default, id: model.sheet, filter: Nearest }
	square = { ..Ui.default_panel, width: Fixed(48.0), height: Fixed(48.0), radius: 6.0 }
	icon_button = { ..model.buttons.panel({ id: icon_id, width: Fixed(48.0), theme, focus: model.focus }), height: Fixed(48.0), image: Show({ ..sheet, region: frame(0) }, Fit) }
	heart = { ..square, image: Show({ ..sheet, region: frame(1), tint: { r: 0.9, g: 0.2, b: 0.3, a: 1.0 } }, Stretch) }
	whole = { ..square, background: theme.button, image: Show(sheet, Fit) }
	star = { ..square, image: Show({ ..sheet, region: frame(2) }, Stretch) }
	row = { ..Ui.panel(RightTop, { x: -16.0, y: 16.0 }), gap: 8.0, background: theme.surface }
	Panel(row, [Panel(icon_button, []), Panel(heart, []), Panel(whole, []), Panel(star, [])])
}

# endregion

left = MouseButton.code(Left)

click = { ..Input.empty, pointer: { ..Input.empty.pointer, pressed: [left], released: [left] } }

over : List(U64) -> Vocabulary.QueryResults
over = |ids| { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over: ids } }

start = init(Config.empty).model

## A click on Add appends a line and Tells it.
expect {
	after = step(start, click, over([add_id]), 0.0)
	(after.model.lines.len(), after.commands) == (13, [Port.tell("widgets", "clicked 1")])
}

## Shift-Tab and Enter click the focused id.
expect {
	back = step({ ..start, focus: Focus.on(log_id) }, { ..Input.empty, held: [Key.code(LeftShift)], pressed: [Key.code(Tab)] }, QueryResults.empty, 0.0).model
	step(back, { ..Input.empty, pressed: [Key.code(Enter)] }, QueryResults.empty, 0.0).commands == [Port.tell("widgets", "clicked 4")]
}

## A click on an item Tells the click and then the selection.
expect {
	opened = step(start, click, over([filter_id]), 0.0).model
	step(opened, click, over([11, menu_id]), 0.0).commands == [Port.tell("widgets", "clicked 11"), Port.tell("widgets", "selected 1")]
}

# The two menu titles, the tools, the tabs, the tree, the Checkbox and the
# Slider.
card_order : List(U64)
card_order = [20, 21, 35, 36, 37, 30, 31, 32, 40, 70, 71]

## The focus order holds the items only while the menu is open.
expect (focus_order(start), focus_order(step(start, click, over([filter_id]), 0.0).model)) == ([1, 2, 4, 5, 7].concat(card_order), [1, 2, 10, 11, 12, 13, 4, 5, 7].concat(card_order))

## A click on the icon Button Tells it.
expect step(start, click, over([icon_id]), 0.0).commands == [Port.tell("widgets", "clicked 7")]

## The Images show once the sheet has loaded.
expect {
	sheet = Image.resolve([{ name: "image/sheet", id: 65537, duration: 0.0, size: { w: 64, h: 16 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain }], "image/sheet")
	match view(loaded(start, "widgets", [{ name: "image/sheet", id: sheet, duration: 0.0, size: { w: 64, h: 16 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain }])).ui {
		[_, Panel(_, [Panel(icon, []), _, _, _]), _, _, _] => icon.id == icon_id and icon.image == Show({ ..Image.default, id: 65537, region: Px({ x: 0, y: 0, w: 16, h: 16 }), filter: Nearest }, Fit)
		_ => Bool.False
	}
}

## No Image row shows before the sheet loads.
expect view(start).ui.len() == 4

## The view tags the two buttons of the first row.
expect
	match view(start).ui {
		[Panel(_, [Panel(_, [Panel(add, _), Panel(filter, _)]), _, _, _]), ..] => (add.id, filter.id) == (add_id, filter_id)
		_ => Bool.False
	}

## A held Right arrow raises the level at the press and after the delay.
expect {
	right = { ..Input.empty, held: [Key.code(Right)] }
	pressed = step(start, { ..right, pressed: [Key.code(Right)] }, QueryResults.empty, 0.125).model
	waiting = step(pressed, right, QueryResults.empty, 0.125).model
	repeated = step(waiting, right, QueryResults.empty, 0.3).model
	(pressed.level, waiting.level, repeated.level) == (1, 1, 2)
}

## The Left arrow lowers the level.
expect step(start, { ..Input.empty, held: [Key.code(Left)], pressed: [Key.code(Left)] }, QueryResults.empty, 0.0).model.level == -1

press_keys : Model, List(Key) -> Model
press_keys = |model, keys| keys.fold(model, |before, key| step(before, { ..Input.empty, pressed: [Key.code(key)] }, QueryResults.empty, 0.0).model)

## The Edit menu adds a line, clears the log and then offers only what still works.
expect {
	open = step(start, click, over([edit_menu_id]), 0.0).model
	added = step(open, click, over([add_item_id]), 0.0).model
	cleared = step(step(added, click, over([edit_menu_id]), 0.0).model, click, over([clear_item_id]), 0.0).model
	items = |model| menus(model).map(|menu| menu.items.len())
	(added.lines.len(), added.menu.is_open(), cleared.lines, items(added), items(cleared)) == (13, False, [], [2, 1], [1, 1])
}

## The keys open the View menu and turn the pictures off. Right does not raise the level in an open menu.
expect {
	hidden = press_keys({ ..start, focus: Focus.on(edit_menu_id) }, [Down, Right, Enter])
	(hidden.pictures, hidden.level, hidden.focus) == (Hidden, 0, Focus.on(view_menu_id))
}

## A click on a row selects it, and Down then goes past the Light, which takes no click.
expect {
	bulb = step(start, click, over([103, tree_id]), 0.0).model
	(bulb.selected, press_keys(bulb, [Down]).selected) == (Selected(103), Selected(105))
}

## A click on a tool turns it on, and a click on a tab shows its page.
expect {
	after = step(step(start, click, over([36]), 0.0).model, click, over([values_tab_id]), 0.0).model
	(after.tool, after.tabs.selected()) == (36, values_tab_id)
}

## Space turns the lamp off. With the focus on the Slider, Right raises the brightness and not the level.
expect {
	off = press_keys({ ..start, focus: Focus.on(lit_id) }, [Space])
	brighter = press_keys(off, [Tab, Right])
	(off.lit.is_checked(), brighter.brightness.value(), brighter.level) == (False, 55.0, 0)
}

## The Slider is as wide as its Pane allows after a drag of the handle.
expect {
	at = |x, pressed| { ..Input.empty, pointer: { ..Input.empty.pointer, x, held: [left], pressed } }
	held = step(start, at(226.0, [left]), over([panes_id]), 0.0).model
	wide = step(held, at(276.0, []), over([]), 0.0).model
	[start, wide].map(|model| slider_width(model.panes)) == [183.0, 233.0]
}

## Click a field, type and press Tab: the number applies and the edit goes on in the next field. The arrows move the caret and not the level.
expect {
	values = step(start, click, over([values_tab_id]), 0.0).model
	typed = step(step(values, click, over([50]), 0.0).model, { ..Input.empty, text: "4.05" }, QueryResults.empty, 0.0).model
	next = press_keys(press_keys(typed, [Left, Backspace, Tab]), [Enter])
	(next.position.map(|field| field.value), next.focus, next.number.is_editing(), next.level) == ([4.5, 0.5, -2.0], Focus.on(51), False, 0)
}

## Tab goes from z to the name. Typed text and a paste take its place, and a copy sends it to the clipboard.
expect {
	values = step(start, click, over([values_tab_id]), 0.0).model
	opened = press_keys({ ..values, focus: Focus.on(52) }, [Tab])
	typed = step(opened, { ..Input.empty, text: "Old ", pastes: [Pasted("lamp\n")] }, QueryResults.empty, 0.0).model
	keys = |key| { ..Input.empty, held: [Key.code(LeftControl)], pressed: [Key.code(key)] }
	copied = step(step(typed, keys(A), QueryResults.empty, 0.0).model, keys(C), QueryResults.empty, 0.0).commands
	(opened.text.is_editing(), press_keys(typed, [Enter]).name, copied) == (True, "Old lamp ", [Copy("Old lamp ")])
}

## The Find tab filters its lamps with each key. A click on a lamp chooses it and gives the list the focus.
expect {
	page = step(start, click, over([find_tab_id]), 0.0).model
	typed = ["g", "ard"].fold(press_keys({ ..page, focus: Focus.on(find_tab_id) }, [Tab, Tab]), |model, text| step(model, { ..Input.empty, text }, QueryResults.empty, 0.0).model)
	on_search = step(page, click, over([search_id]), 0.0).model
	searched = ["g", "ard"].map(|text| step(on_search, { ..Input.empty, text }, QueryResults.empty, 0.0).model.search)
	picked = step(typed, click, over([83, posts_id]), 0.0).model
	(searched, picked.post, picked.focus) == (["g", "ard"], 83, Focus.on(posts_id))
}
