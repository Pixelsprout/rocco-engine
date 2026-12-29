app [init, launch, loaded, step, view] { pf: platform "../../platform/main.roc", roc: "0.1.0", ui: "../../packages/ui/main.roc" }

# A game for the Bridge check: a button, a dropdown, an accordion, focus, a
# scrolling log and a level that a held arrow key moves, all from the modules
# of packages/ui, and Image Panels from a sprite sheet. It Tells each click on
# the port widgets. draw_sheet.py draws assets/images/sheet.png.

import ui.Ui
import ui.Accordion
import ui.Button
import ui.Dropdown
import ui.Focus
import ui.KeyRepeat
import ui.Scroll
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

Model : { buttons : Button, focus : Focus, filter : Dropdown, details : Accordion, log : Scroll, lines : List(Str), repeat : KeyRepeat, level : I64, sheet : U32 }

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
init = |_config| {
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
	}
	{ model, commands: [Load({ pack: "widgets", assets: ["image/sheet"] })] }
}

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, manifest| { ..model, sheet: Image.resolve(manifest, "image/sheet") }

focus_order : Model -> List(U64)
focus_order = |model| List.join([[add_id], model.filter.focus_order(), [details_id, log_id, icon_id]])

# region: widgets-step
step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| {
	pointer = model.buttons.update({ input, results })
	keys = model.focus.update({ input, order: focus_order(model) })
	events = List.join([pointer.events, keys.events])
	picked = model.filter.update(events)
	arrows = model.repeat.update({ input, keys: [Key.code(Left), Key.code(Right)], dt })
	next = {
		..model,
		buttons: pointer.buttons,
		focus: keys.focus,
		filter: picked.dropdown,
		details: model.details.update(events),
		log: model.log.update({ input, results, focus: keys.focus }),
		lines: if (events.contains(Clicked(add_id))) model.lines.append("Line ${(model.lines.len() + 1).to_str()}") else model.lines,
		repeat: arrows.repeat,
		level: arrows.fired.fold(model.level, |level, code| if (code == Key.code(Right)) level + 1 else level - 1),
	}
	{ model: next, commands: tells(events, picked.selection) }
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
	ui = if (model.sheet == 0) [element(panel)] else [element(panel), images(model)]
	{ ..Scene.empty, ui }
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
over = |ids| { ..QueryResults.empty, ui: { over: ids, scroll: [] } }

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

## The focus order holds the items only while the menu is open.
expect (focus_order(start), focus_order(step(start, click, over([filter_id]), 0.0).model)) == ([1, 2, 4, 5, 7], [1, 2, 10, 11, 12, 13, 4, 5, 7])

## A click on the icon Button Tells it.
expect step(start, click, over([icon_id]), 0.0).commands == [Port.tell("widgets", "clicked 7")]

## The Images show once the sheet has loaded.
expect {
	sheet = Image.resolve([{ name: "image/sheet", id: 65537, duration: 0.0, size: { w: 64, h: 16 }, clips: [], scatters: [], content: Plain }], "image/sheet")
	match view(loaded(start, "widgets", [{ name: "image/sheet", id: sheet, duration: 0.0, size: { w: 64, h: 16 }, clips: [], scatters: [], content: Plain }])).ui {
		[_, Panel(_, [Panel(icon, []), _, _, _])] => icon.id == icon_id and icon.image == Show({ ..Image.default, id: 65537, region: Px({ x: 0, y: 0, w: 16, h: 16 }), filter: Nearest }, Fit)
		_ => Bool.False
	}
}

## No Image shows before the sheet loads.
expect view(start).ui.len() == 1

## The view tags the two buttons of the first row.
expect
	match view(start).ui {
		[Panel(_, [Panel(_, [Panel(add, _), Panel(filter, _)]), _, _, _])] => (add.id, filter.id) == (add_id, filter_id)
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
