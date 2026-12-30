---
title: The UI
summary: Why the host lays out the UI, how a game writes it as a tree of Panels and Text, the ui package's defaults and helpers, Images in Panels, and the layout rules.
order: 9
---

# The UI

A score, a pause banner or a list of controls needs layout: text that
centres, panels that stick to a corner, sizes that follow the window.

The host does that layout. Your game describes the UI in the `ui` field
of the [Scene], and the host lays it out and draws it flat over the 3D
view. When your game needs to choose what to show, such as how much of a
long line fits in a Panel, it can measure a string first with
[`Ui.measure`][Ui.measure]. Like the rest of the Scene, the UI is a Description: your game builds
it again at each step from the Model. A game with no UI keeps the empty
list of `Scene.empty`, which costs nothing.

A UI is nested by nature. A scoreboard is a panel; inside the panel sits a
row of cells; inside each cell sits a number. So your game writes the UI as
a tree, and the host gets that same tree.

## Panels and Text

The tree is made of two kinds of [Element]:

```roc
Element := [Panel(PanelConfig, List(Element)), Text(Text)]
```

- A `Panel` is a rectangle. Its [PanelConfig] says how it sizes and looks, and
  its list holds its children, laid out in order inside it.
- A `Text` draws one string. It has no children.

`Scene.ui` is a list of the root Elements. You write the tags yourself,
just as you would write any other value:

```roc
ui: [Panel(Ui.panel(LeftTop, { x: 16.0, y: 16.0 }), [Text(Ui.label("Score: 3"))])]
```

That is one Panel in the top-left corner of the window, holding one line of
text.

An Element has no id. Its place in the tree is its identity, and the host
keeps nothing from one step to the next. The 3D part of the Scene is a
tree too, in `Scene.nodes`, but there a Group pairs by its Group id. See
[Groups](scene.md#groups).

## A first UI

Add `ui: "{{ui_url}}"` to the header of your app, then write
`import ui.Ui`. On GitHub, get the URL as
[Shipping a game](shipping.md#the-header) explains. Expose `Element` from
`pf.Vocabulary` so that you can write it in your types.

Pong shows its score at the top, a banner when it is paused or won, and
its keys in the bottom corners:

<!-- region: examples/pong/main.roc#ui -->
```roc
centred : Ui.PanelConfig
centred = { ..Ui.default_panel, child_align: { x: Center, y: Center } }

score_color : GameState, U64, U64 -> Rgba
score_color = |state, own, other| {
	if state == EndGame {
		if own > other {
			green_text
		} else {
			red_text
		}
	} else {
		white_text
	}
}

# Fixed cells keep the colon still when a score gains a digit.
scoreboard : GameState, Score -> Element
scoreboard = |state, score| {
	cell = |own, other| Panel({ ..centred, width: Fixed(48.0) }, [Text({ ..Ui.label(own.to_str()), color: score_color(state, own, other) })])
	Panel(
		{ ..Ui.panel(CenterTop, { x: 0.0, y: 16.0 }), gap: 8.0, child_align: { x: Center, y: Center } },
		[cell(score.left, score.right), Text(Ui.label(":")), cell(score.right, score.left)],
	)
}

banner : GameState, Score -> List(Element)
banner = |state, score| match state {
	Running => []
	Paused => [banner_panel("Paused", white_text, "Space to resume")]
	EndGame => {
		winner = if (score.left > score.right) "Left" else "Right"
		[banner_panel("${winner} wins", green_text, "Space to play again")]
	}
}

# Percent sizes the banner against the window. Grow stretches each row across
# the banner, so the text centres and the hint wraps inside it.
banner_panel : Str, Rgba, Str -> Element
banner_panel = |title, color, hint| {
	row = |child| Panel({ ..centred, width: Grow({ min: 0.0, max: 0.0 }) }, [child])
	Panel(
		{ ..Ui.panel(CenterCenter, { x: 0.0, y: 0.0 }), width: Percent(0.3), direction: Col, gap: 8.0, pad: Ui.pad_all(16.0) },
		[row(Text({ ..Ui.label(title), size: 40.0, color })), row(Text(Ui.label(hint)))],
	)
}

# The engine adds the offset at the same corner of the window and the Panel, so
# a bottom or right corner needs a negative offset.
hints : List(Element)
hints = [
	Panel(Ui.panel(LeftBottom, { x: 16.0, y: -16.0 }), [Text(Ui.label("W / S"))]),
	Panel(Ui.panel(RightBottom, { x: -16.0, y: -16.0 }), [Text(Ui.label("Up / Down"))]),
]

hud : Model -> List(Element)
hud = |m| [scoreboard(m.state, m.score)].concat(banner(m.state, m.score)).concat(hints)
```
<!-- endregion -->

Each function returns a value with the shape that it draws. `scoreboard`
gives one Panel that holds a cell, a colon and a cell. `banner`
gives a list, empty while the game runs, so `hud` can join the roots with
`concat`. Each Panel's list of children is built once, and nothing
flattens the tree.

## Testing a UI

Because the UI is a plain value, a test can match its shape with a
pattern. This test from pong reads the scoreboard without the host:

<!-- region: examples/pong/main.roc#ui-test -->
```roc
# The scoreboard is a panel of a cell, a colon and a cell, and each cell holds
# one Text.
expect
	match scoreboard(Running, { left: 3, right: 0 }) {
		Panel(_, [Panel(_, [Text(left)]), Text(colon), Panel(_, [Text(right)])]) => left.str == "3" and colon.str == ":" and right.str == "0"
		_ => Bool.False
	}
```
<!-- endregion -->

If the scoreboard ever gains a fourth child, or a cell holds something
other than one Text, the pattern stops matching and the test fails.

## The ui package

You write the tags yourself, so the [ui package][Ui] gives only the
starting values and a few small helpers:

- [`Ui.default_panel`][Ui.default_panel] is the PanelConfig to start from. It
  holds Clay's defaults: it fits its children, with no padding, no gap, no
  background, no border and no Image, and lays them out in a `Row`.
- [`Ui.label(str)`][Ui.label] is the Text to start from. It shows `str` in
  the default font, 24 pixels high, opaque white, and wraps between words.
  Change the rest with a record update, such as
  `Text({ ..Ui.label("Paused"), size: 40.0 })`.
- [`Ui.float_at(attach, offset)`][Ui.float_at] gives a PanelConfig that
  floats over the window at one of its points.
- [`Ui.panel(attach, offset)`][Ui.panel] is a `float_at` Panel for a HUD,
  with padding, a see-through black background and round corners.
- [`Ui.grow`][Ui.grow] is a `Grow` size with no limits, and
  [`Ui.text_in`][Ui.text_in] gives a line of text in a font of a UI theme.
- [`Ui.pad_all(n)`][Ui.pad_all] gives the same padding on all four sides.
- [`Ui.measure`][Ui.measure], [`Ui.fit`][Ui.fit] and [`Ui.wrap`][Ui.wrap]
  measure, cut and wrap text with the host's numbers, and each has a
  `_text` form for the other fonts. See "Measure, fit
  and wrap" below.
- [`Ui.Node`][Ui.Node] is a UI tree that the widget modules build. See
  "Widgets" below.

## Widgets

The ui package also gives widgets, one module each. Import them as
`import ui.Button` and so on.

| Module | What it draws |
|---|---|
| [`Button`][Button] | A button with a label, a tool of a bar, or an icon. |
| [`Dropdown`][Dropdown] | A button that opens a list to choose one item from. |
| [`Accordion`][Accordion] | A header that shows or hides a body. |
| [`Scroll`][Scroll] | A Panel that scrolls its rows, with a scrollbar. |
| [`MenuBar`][MenuBar] | A row of titles that each open a menu. |
| [`Tabs`][Tabs] | A row of tabs with one chosen. |
| [`TreeView`][TreeView] | A scrolling list of indented rows with one selected. |
| [`Card`][Card] | A bordered Panel, with headings and sections to put in it. |
| [`ValueField`][ValueField] | A box that shows one value. |
| [`TextField`][TextField] | A box with one line of text that the person can change. |
| [`NumberField`][NumberField] | A box that shows a number and lets the person type another. |
| [`Checkbox`][Checkbox] | A box with a label that turns on and off. |
| [`Slider`][Slider] | A track with a thumb that picks a number. |
| [`Split`][Split] | Two Panes with a handle between them to drag. |

Five more modules draw nothing. [`Focus`][Focus] moves the keys from widget
to widget, [`KeyRepeat`][KeyRepeat] repeats a held key, and
[`Shortcut`][Shortcut] reads a key with Cmd or Ctrl. For a list or a grid of
your own, [`GridKeys`][GridKeys] turns the arrow keys into ways to move, and
[`DoubleClick`][DoubleClick] finds the second click on one item.
[`Widget`][Widget] holds the types that the widgets share, and small Nodes
such as a `label`, a `row` and a `column`.

Most widgets are a state that you keep in your Model, an `update` that you
call in `step`, and a `view` that builds a part of the UI. `Card` and
`ValueField` have only the view. The engine has no widget and no focus: the
modules are plain Roc, and you give every id.

`Button` keeps the hover and the press of the left button for every button
of one UI, so keep one in your Model. Its `update` reads the pointer and
`results.ui.over`, and gives `Pressed` and `Clicked` events. A button
clicks when the left button goes up over the Panel it went down on.
`Button.view` draws one button with the `button`, `hover`, `pressed` or
`focus` colour of the UI theme. It is a UI button, not the button of a gamepad.

`Focus` is the Panel that the keys act on. Give its `update` the ids that
take the focus, in Tab order. Tab and Shift-Tab move it, and Enter or
Space gives a `Clicked` event for the focused id, the same event as a
click.

A button has a [`Look`][Button]. `Button.themed(theme, Raised)` gives the UI
theme that draws it, and `tool` and `icon` take the Look directly. `Flat` has no fill until
the pointer is on it, `Raised` stands out on a card, and `Active` has the
accent colour of the one that is on. `buttons.tool` draws a button of a bar,
and `buttons.icon` a square button whose icon takes the colour of a label.

`Dropdown` is a button that opens a menu of items. The menu floats under
the button. A click on an item selects it and closes the menu, and a press
outside the menu closes it. `Accordion` is a header button that shows or
hides a body. Both read only the events of `Button` and `Focus`.

`Scroll` is a Panel that scrolls its rows, with a scrollbar thumb that the
person can drag. The wheel scrolls it by `line` pixels per step, and Page
Up, Page Down, Home and End move it while it has the focus. It reads its
sizes from `results.ui.scroll`.

Give each `update` the Input and the QueryResults that `step` gets. The
widgets read only the fields they need, so the package does not copy
those types.

The widgets example runs every widget. Its `step` passes the events of the
buttons and the keys to each widget:

<!-- region: examples/widgets/main.roc#widgets-step -->
```roc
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
```
<!-- endregion -->

A package cannot name the platform's `Element`, so each `view` returns a
[`Ui.Node`][Ui.Node], a tree of the same shape. Your game turns a Node
into an Element once, where it goes into `Scene.ui`, with
[`Node.build`][Ui.Node] and the Element tags:

<!-- region: examples/widgets/main.roc#widgets-element -->
```roc
element : Ui.Node -> Element
element = |node| node.build({ panel: |config, children| Panel(config, children), text: |text| Text(text) })
```
<!-- endregion -->

Build the whole widget panel as a Node, then call `element` on it:

<!-- region: examples/widgets/main.roc#widgets-view -->
```roc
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
```
<!-- endregion -->

One click reaches one widget. A press and a click belong to the innermost
tagged Panel under the pointer, and each widget acts only on the events
that name its own ids. An open menu floats, so it hides the Panels under
it, and a click on an item does not also reach the header under it.

Agent Town's log is a `Scroll` with `StickToBottom` and a `line` of 18,
for text of size 18. A Text's line height is its size, in every font. The log stays at the bottom as lines arrive, one step after
their size arrives. When the person scrolls up, it keeps its place, and it
sticks again when they scroll back to the bottom.

### Menus

A `MenuBar` keeps which menu is open. You build the menus from your Model in
each step and give the same list to `update`, `focus_order` and `view`, so an
item that cannot work now can stay out of its menu. A click on an item is a
`Clicked` event with the item's id, like a click on any button.

<!-- region: examples/widgets/main.roc#widgets-menu -->
```roc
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
```
<!-- endregion -->

The host draws floating Panels in the order of the tree, with the last one on
top, and the top one takes the pointer. An open menu floats. So the rule is:
**write the Panel that holds the menu bar after every other floating Panel**.
The example puts it last in `Scene.ui`. A bar over a column of content works
in the same way: leave a gap of its height at the top of the column, and
float the bar over the gap as the column's last child. The rule holds for a
`Dropdown` too.

With the focus on a title, Left and Right move along the titles and Down
opens the menu. In an open menu, Up and Down move along the items, Left and
Right open the menu beside it, Enter clicks and Escape closes. `update` gives
back the focus, because these keys move it.

### Trees, cards and value fields

A `TreeView` knows nothing about what it shows. You give it rows with an id, a
label, a depth, the colour of a mark and a detail, and you keep the selected
id. `update` says which row the person picked, with a click or with Up and
Down. A row with the id 0 takes no click. The tree draws only the rows that
show, so a tree of thousands of rows is as fast to draw as a short one. Build the
rows once and keep them in your Model if they rarely change. If something else
than the tree picks a row, such as a click in the Scene, call `reveal` to scroll to
it.

To let the person drag a row onto another one, call `drag` after `update` in each
step. You give it `can_drop`, which says if a row can go onto another row or below
all of them. During a drag, the row that would take the drop has a border, and the
list has a place below its rows with your label. `Dropped` says which row goes where,
and you change the rows. `Refused` comes for a place that `can_drop` does not allow, so
you can say why. The first and the last row that show scroll the list. Escape ends the
drag, and a drag picks no row.

The list fills the Panel that you put it in. Put `scrollbar` beside it if you
want one. The example's card holds a tree, icon tools, tabs and value fields:

<!-- region: examples/widgets/main.roc#widgets-card -->
```roc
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
```
<!-- endregion -->

`Card.panel` is a PanelConfig, so you change its size and place as for any
Panel. `Card.section` puts a caption over its children, and `Card.divided`
draws a line above a section. A `ValueField` only shows its value. An axis or
another mark has its own colour, which no role of the UI theme names, so you
pass that colour in the label.

### Text fields

A `TextField` lets the person change one line of text. Keep one in your Model
for all the text fields of a UI, because at most one of them has the edit, and
keep the texts themselves in your Model too. You give `update` a list of
fields, each with an id, its text now and its width, and it says when one of
them has a new text. The Values tab of the example has one for a name.

A press puts the caret at the pointer, a drag selects, and a double click
selects a word. The characters come from [typed text](input.md#typed-text) and
from [pastes](input.md#paste), so they follow the keyboard layout. A line break
in a paste becomes a space. A long text scrolls to keep the caret in the box.

The editing keys are the ones of the person's system. Make the field with
`TextField.new(config.system)`, with the [Config][Config] that `init` gets:

| | macOS | Windows and Linux |
|---|---|---|
| A word to the left or right | Option and an arrow | Ctrl and an arrow |
| The start or the end | Cmd and an arrow, Up, Down, Home, End | Home, End |
| Remove a word | Option and Backspace or Delete | Ctrl and Backspace or Delete |
| Remove to the start | Cmd and Backspace | |
| Select all, copy, cut | Cmd and A, C, X | Ctrl and A, C, X |

Shift with a key that moves the caret selects. The arrows, Backspace and Delete
repeat while they are held. On Windows, AltGr arrives as Ctrl and Alt, so a
shortcut never fires while Alt is down. A key of `Input` is a place on the
keyboard and not a letter, so on a French layout select all is the key marked
Q.

Send a `Copy` Command for each text in the `copies` that `update` gives. A cut
keeps its text until the next step says that the clipboard has it.

Enter applies the text and Escape goes back to the old one. A press elsewhere
applies it. Tab applies it and starts an edit of the next field with all its
text selected, if the ids of the fields are in the focus order. For a key of
your own that should apply the text first, such as a save, set `is_finished` in
the step of that key. The keys belong to the field during an edit: check
`is_editing` before you read them for something else, as the example does for
its level.

For an undo of your own, `is_changed` says if the person typed something in the
edit, and `cancel` ends the edit and drops it. The Editor uses both: its first
Cmd+Z in a field drops the typed text, and the next one is an undo. Before your game
drops an edit, such as at a close of the window, ask `has_new_text` of a NumberField.
It is false for the same number in another way. For a TextField, compare `current` with
the text in your Model.

For a shortcut of your own, such as a save, keep a `Shortcut` in your Model. It
gives the keys that the person pressed with Cmd or Ctrl. A quick press counts
too, and AltGr does not. `is_shifted` tells Shift+Cmd+Z from Cmd+Z.

The `placeholder` of a field shows in the box while the text is empty, such as
"Search by name". Use `""` for none. `current` gives the text of a field after
each key, before Enter applies it. A search that filters a list with each key
reads it. The Find tab of the example does that:

<!-- region: examples/widgets/main.roc#widgets-find -->
```roc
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
```
<!-- endregion -->

Each row there is a [`Button.choice`][Button], for a list or a grid with one
thing chosen. The chosen one has a border in the accent colour, and it gets the
focus colour too while the list has the focus. Give the list one id and put
that id in the focus order. The rows need none there, because the arrows can
move the choice.

The caret moves by whole characters and never stops inside one. If the font
lacks a character, a small box stands in its place and the text keeps the
character. A letter with a separate accent mark is two characters here. The
field takes no input method, so nobody can write Japanese or Chinese in it yet
except with a paste.

The host gives a game the corner of the Panel under the pointer, in
`results.ui.corner`. The field works out the caret from it, so do not put
another tagged Panel inside the field.

### Number fields

A `NumberField` is a text field for a number. It has the same keys, copies and
pastes, and one of them in your Model serves all the number fields of a UI. Each
field in the list has its number, a limit and a label, such as the letter of an
axis. The Values tab of the example has three.

A click on a field selects the whole number, so the person can type another
one at once. A second click puts the caret at the pointer. The person can type
digits, a minus, a period and a comma, on every keyboard layout, and the field
ignores other typed characters. The decimal mark is the period, so `1,5` is not a
number: the field shows it as an error instead of reading it as 15. A paste goes
in as it is.

While the text is not a finite number, the field has the error colour and
nothing applies. Enter and Tab then keep the edit open, and a press elsewhere
drops it. A field with the limit `AboveZero` refuses zero and less too.

The box shows a number to a thousandth. If the person changes nothing, `update`
gives no new number, so the digits that do not show are safe.

If a UI has both kinds, update the `NumberField` first and give its focus to the
`TextField`. A bad number keeps the focus at a Tab, and the text field must see
that.

### Checkboxes, sliders and split Panes

A `Checkbox` changes with a click on its box or its label, and with Enter or
Space while it has the focus. `is_checked` reads it.

A `Slider` picks a number between `min` and `max`. A drag of the thumb moves
it, and a press on the track moves it a tenth of the way toward the pointer.
Either one gives it the focus. The arrows then move it one `step` and repeat
while held, and Home and End go to the ends. If your game also uses the arrows,
leave them alone while the Slider has the focus, as the example's `step` does.
The Slider has three ids: one for the whole track, which goes in the focus
order, one for the part before the thumb, and one for the thumb.

A `Split` puts two Panes side by side in a `Row`, or one above the other in a
`Col`, with a handle between them. It keeps a ratio, so both Panes grow with
the window, and each has a minimum size that a drag cannot pass. In a window
too small for both minimums, the Panes share the room in the proportion of
their minimums. That does not change the ratio, so a larger window brings the
old sizes back. The handle works with the pointer only and takes no focus.

The host does not tell your game how wide a Panel came out. So a `Split` and a
`Slider` take their size from you, and it must be the same one in `update` and
in `view`. For a `Split` over the whole window, give the width or the height of
`input.window`. `sizes` then says how many pixels each Pane has, which is also
what a `Split` or a `Slider` inside that Pane needs:

<!-- region: examples/widgets/main.roc#widgets-split -->
```roc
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
```
<!-- endregion -->

The nested `Split` works on the other axis with its own handle id. A `Split`
fills the Panel that you put it in. A Pane does not cut what is too large for
it, so give it a minimum that its content fits in.

If something else in your game depends on a Pane, such as a camera that aims
at the middle of one, read the same `sizes`. The Editor does this for the
Scene pane beside its Tree.

### Held keys

`KeyRepeat` is not a widget and draws nothing. It repeats a key
while a person holds it, and the example's level follows the Left and Right
arrows with it. See [Repeat a held key](input.md#repeat-a-held-key).

Up and Down also repeat in a tree. The arrows do not move along tabs or
through a `Dropdown`: use Tab there. Nothing draws the focus of a tree or a
`Scroll`. The widgets have no field for more than one line of text, and no
kinetic scrolling.

## UI themes

A UI theme is a record that names each colour, size and font of an interface
by its role, such as `surface`, `text`, `accent` or `error`. Every widget
takes one as `theme`. The ui package has two, [`Ui.dark`][Ui.dark] and
[`Ui.light`][Ui.light], and [`Ui.Theme`][Ui.Theme] says what each role is for.

To make your own, update a stock one and change only the roles that you
need. The rest keep their stock values, also when a later version of the
package adds a role. The widgets example has its own colours, a smaller
button radius and the default font:

<!-- region: examples/widgets/main.roc#widgets-theme -->
```roc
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
```
<!-- endregion -->

- [`Ui.srgb`][Ui.srgb] turns the hex value of a design into an `Rgba`, whose
  channels are linear: `accent: Ui.srgb(0xf5a524)`.
- `pad`, `radius`, `gap` and `fonts` are records inside the record, so
  update each one from the stock theme too, as the example does.
- [`Ui.contrast`][Ui.contrast] gives the contrast of two colours. Text needs
  at least 4.5 on its background, so a test can check your theme:
  `expect Ui.contrast(theme.text, theme.surface) >= 4.5`.

A theme is a plain value. A game with one theme can keep it as a constant.
To let the player switch, keep the theme in your Model, change it in `step`
and pass it to each `view`. Your own Panels can read the same roles:

```roc
card : Ui.Theme -> Ui.PanelConfig
card = |theme| { ..Ui.default_panel, background: theme.surface, pad: theme.pad.card, radius: theme.radius.card, border: theme.border }
```

## The layout rules

The host lays out the UI with Clay, so the field names and the defaults
are Clay's.

- All sizes are logical pixels. The host multiplies each size by the DPI
  scale of the display.
- A Panel lays out its children in a `Row`, from left to right, or in a
  `Col`, from top to bottom.
- `pad` is the space between the edges of a Panel and its children. `gap` is
  the space between two children.
- `child_align` puts the children at the `Start`, the `Center` or the `End`
  of the Panel, on each axis.
- A `Fit` size fits the children. A `Grow` size fills the free space in the
  parent. A `Fixed` size is the number that you give. A `Percent` size is a
  fraction of the parent, from 0 to 1.
- A Panel with a `Float` ignores the layout of its parent. With `to: Window`
  it floats on the window, and with `to: Parent` it floats on its parent
  Panel. A root Panel with `to: Parent` floats on the window.
- A floating Panel puts its `attach` point on the `on` point of the window or
  of its parent, then moves by `offset`. +x is to the right and +y is down,
  so a Panel at a right or a bottom point needs a negative offset to move
  into the window. `Ui.float_at` uses the same point for both.
- A Text with `wrap` set to `Words` breaks its lines between words, inside
  the width of its parent. [`Ui.wrap`][Ui.wrap] gives the same lines.

Use `Grow` and `Percent` to fit the UI to the window. The only layout
results that come back to your game are the Panels under the pointer and
the sizes of the Scroll Panels. See below.

## The pointer and tagged Panels

Give a Panel a non-zero `id` to tag it. After each layout, the host finds the
tagged Panels under the pointer and gives them to the next step in
`results.ui.over`, innermost first. A button is a tagged Panel, and a click
on it is a `MouseButton.released` while its id is in `over`:

```roc
clicks : Vocabulary.Input, Vocabulary.QueryResults -> List(Command)
clicks = |input, results| if MouseButton.released(input, Left) and List.contains(results.ui.over, button_id) {
	[Port.tell("click", button_id.to_str())]
} else {
	[]
}
```

Give each tagged Panel its own id. If two Panels share an id, the host logs
once and only the first Panel is ever in `over`.

`results.ui.corner` is the top-left corner of the first Panel in `over`. Take
it from `input.pointer` to know where in the Panel the pointer is, such as
which character of a text a press lands on.

A floating Panel hides the Panels under it when it, or any Panel inside it, has
an id. So an open menu over a button gives only the menu's ids, and a click
on a menu item does not also reach the button. A floating Panel with no
tagged Panel inside it, such as a label, lets the pointer through to the
Panels under it.

A menu that drops down under its button floats on its parent:
`floating: Float({ to: Parent, attach: LeftTop, on: LeftBottom, offset: { x: 0.0, y: 4.0 } })`
puts the menu's top left corner 4 pixels under the button's bottom left
corner.

## Clip and scroll

`overflow` says what a Panel does with children that reach past its edges:

- `Visible`, the default, draws them.
- `Clip` cuts them at the edges of the Panel.
- `Scroll({ x, y })` cuts them and moves them by the offset. A negative `y`
  moves them up, so later content shows.

Your game owns the scroll offset. Keep it in the Model, change it on
`input.pointer.wheel` while the Panel is in `over`, and keep it in range with
the sizes in `results.ui.scroll`. Each row there has the `id` of a tagged
Scroll Panel, its `view` size and its `content` size, in logical pixels. The
furthest that `y` goes is `view.height - content.height`. A Scroll Panel
needs an `id`. Without one, the host logs once, still scrolls the Panel, but
lists no sizes for it.

## Borders

A Panel's `border` is a line inside its edges, with a `width` and a
`color`. It follows the Panel's `radius`. A `width` of 0, the default,
draws none:

```roc
card : Ui.PanelConfig
card = { ..Ui.panel(RightTop, { x: -16.0, y: 16.0 }), radius: 14.0, border: { width: 1.0, color: { r: 0.04, g: 0.05, b: 0.06, a: 1.0 } } }
```

The host draws the border over the Panel's background, its Image and its
children. The border takes no room in the layout, as in Clay, so give the
Panel a `pad` of at least the border's width. The host rounds the width to
whole pixels, after the DPI scale.

## Images

A Panel can show an Image from a Pack. Set its `image` to `Show(image, fit)`.
The `image` is an `Image` value: the Image's id, the part of it to show, a
tint and a filter. Start from `Image.default`, as
[Images](assets.md#images) explains. `NoImage`, the default, shows none.

- `Stretch` fills the Panel with the region.
- `Fit` keeps the region's shape, scales it to fit inside the Panel, and
  centres it.

The Image does not size the Panel, so give the Panel a size, such as
`Fixed`. The host draws the Panel's background first, then the Image, then
the children. The Panel's `radius` rounds the corners of the Image too. The
tint multiplies each pixel, so a white icon takes the colour of its tint,
and an alpha below 1 fades the Image.

With `SmallScene(id)`, the Panel shows a live 3D picture instead, such as an
item in an inventory. [Small Scenes](scene.md#small-scenes) explains it.

A tagged Panel with an Image is hit tested like any other, so an icon
button is a `Button.panel` with an `image`. The widgets example shows an
icon button, a tinted icon, a whole sprite sheet in a `Fit` Panel and one
frame of the sheet:

<!-- region: examples/widgets/main.roc#widgets-images -->
```roc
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
```
<!-- endregion -->

The example shows the Images only after `loaded` gives the sheet's id.
Until then the id is 0, and an id of 0, or an id whose Pack has unloaded,
draws a magenta and black checker. A `Px` region that runs past the edges
of the Image is cut to them.

Panels that show the same Image with the same filter draw together. Each
change of Image or of filter starts a new draw, as each clip does, so one
sprite sheet for many icons draws fastest.

## Text

A Text has a `font`:

- `AtkinsonHyperlegible`, the default, suits a game's HUD and menus.
- `SpaceGrotesk` is a medium weight for the labels and titles of a tool.
- `JetBrainsMono` is a medium weight too, and gives every character the same
  width, so numbers, paths and ids line up.

```roc
Text({ ..Ui.label("0x9057650765bacd2f"), font: JetBrainsMono, size: 15.0 })
```

Each font has the ASCII characters 32 to 126, and the host draws `?` for any
other character. There is one weight for each font, so set a title apart
with its size and its colour.

`size` is the height of a line, from the font's ascent to its descent, and
not the em size that CSS uses. Texts of the same size share a line height
in every font, and their baselines are less than one pixel apart at the
sizes of a UI. To match a CSS `font-size`, multiply it by 1.28 for
`SpaceGrotesk` or by 1.32 for `JetBrainsMono` and round: 13 pixels in CSS is
a `size` of 17 in both. The host rounds the size of a Text to a whole number
of pixels, after the DPI scale.

### Measure, fit and wrap

The ui package carries a copy of the host's font tables, so your game can
measure text in pure Roc and get the host's numbers.

[`Ui.measure(text, size)`][Ui.measure] gives the width and the height of
one line of text, in logical pixels. A newline measures as `?`, so use
`Ui.wrap` for more than one line.

[`Ui.fit(text, { size, width })`][Ui.fit] cuts a line to a width and ends
it with `...`. A string that fits comes back unchanged. A HUD feed in a 420
pixel Panel keeps each line on one row like this:

```roc
Text({ ..Ui.label(Ui.fit(line, { size: 18.0, width: 416.0 })), size: 18.0, wrap: None })
```

In Agent Town this replaces the feed's cut at 48 characters.

[`Ui.wrap(text, { size, width })`][Ui.wrap] gives the lines that the host
draws for a `Words` Text, where `width` is the room for the text: the Panel
width minus its padding. A word wider than `width` takes a line of its
own, and the other lines then wrap at that word's width.

These three functions use the default font. For any font, give the whole
Text to [`Ui.measure_text(text)`][Ui.measure_text],
[`Ui.fit_text(text, width)`][Ui.fit_text] or
[`Ui.wrap_text(text, width)`][Ui.wrap_text]. They read its `str`, `size` and
`font`, so you measure the same Text that you draw. `fit_text` gives the
Text back with its `str` cut:

```roc
Text(Ui.fit_text({ ..Ui.label(path), font: JetBrainsMono, size: 16.0, wrap: None }, 240.0))
```

[`Ui.fit_text_start(text, width)`][Ui.fit_text_start] cuts the start of the
`str` and not its end. Use it for a path, where the last parts say the most:
`...prototypes/third-round`.

The numbers match the host for whole-pixel sizes at a whole DPI scale. At
a fractional DPI scale the host rounds the size, so the drawn text can
drift from `Ui.measure` by a fraction of a pixel. Use whole-pixel sizes,
and leave a few pixels of margin in a `fit` width.

## Draw order and time

The host draws the UI after the meshes and the sky. The UI has no depth
test, so it is always in front of the meshes.

The UI does not interpolate. Like the Lights, it changes once in each fixed
step.

## Errors

A mistake in the UI does not stop the game. The host logs each of these
errors once, and keeps drawing:

- a character that the font does not have: the host draws `?`.
- more quads than `capacity.ui_quads` of the [Launch]: the host drops the
  rest.
- two Panels with the same `id`: the host hit tests only the first.
- a Scroll Panel with id 0: the host lists no sizes for it.
- an Image id that names no loaded Image: the host draws a checker. It
  logs each such id once.
- an empty `Px` region: the host draws no Image for that Panel.
- a `SmallScene` id that `Scene.small_scenes` does not have: the host draws no
  picture for that Panel.

The host also logs each kind of Clay error once, such as a `Percent` above
1, and draws what fits.

[Scene]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Scene
[Launch]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Launch
[Element]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Element
[PanelConfig]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.PanelConfig
[Ui]: https://pixelsprout.dev/projects/rocco/api/ui/
[Ui.default_panel]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.default_panel
[Ui.label]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.label
[Ui.float_at]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.float_at
[Ui.panel]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.panel
[Ui.grow]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.grow
[Ui.text_in]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.text_in
[Ui.pad_all]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.pad_all
[Ui.Theme]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.Theme
[Ui.dark]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.dark
[Ui.light]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.light
[Ui.srgb]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.srgb
[Ui.contrast]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.contrast
[Ui.measure]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.measure
[Ui.fit]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.fit
[Ui.wrap]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.wrap
[Ui.measure_text]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.measure_text
[Ui.fit_text]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.fit_text
[Ui.fit_text_start]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.fit_text_start
[Ui.wrap_text]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.wrap_text
[Ui.Node]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.Node
[Widget]: https://pixelsprout.dev/projects/rocco/api/ui/Widget/
[Button]: https://pixelsprout.dev/projects/rocco/api/ui/Button/
[KeyRepeat]: https://pixelsprout.dev/projects/rocco/api/ui/KeyRepeat/
[Shortcut]: https://pixelsprout.dev/projects/rocco/api/ui/Shortcut/
[GridKeys]: https://pixelsprout.dev/projects/rocco/api/ui/GridKeys/
[DoubleClick]: https://pixelsprout.dev/projects/rocco/api/ui/DoubleClick/
[Focus]: https://pixelsprout.dev/projects/rocco/api/ui/Focus/
[Dropdown]: https://pixelsprout.dev/projects/rocco/api/ui/Dropdown/
[MenuBar]: https://pixelsprout.dev/projects/rocco/api/ui/MenuBar/
[Tabs]: https://pixelsprout.dev/projects/rocco/api/ui/Tabs/
[TreeView]: https://pixelsprout.dev/projects/rocco/api/ui/TreeView/
[Card]: https://pixelsprout.dev/projects/rocco/api/ui/Card/
[ValueField]: https://pixelsprout.dev/projects/rocco/api/ui/ValueField/
[TextField]: https://pixelsprout.dev/projects/rocco/api/ui/TextField/
[Config]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Config
[NumberField]: https://pixelsprout.dev/projects/rocco/api/ui/NumberField/
[Checkbox]: https://pixelsprout.dev/projects/rocco/api/ui/Checkbox/
[Slider]: https://pixelsprout.dev/projects/rocco/api/ui/Slider/
[Split]: https://pixelsprout.dev/projects/rocco/api/ui/Split/
[Accordion]: https://pixelsprout.dev/projects/rocco/api/ui/Accordion/
[Scroll]: https://pixelsprout.dev/projects/rocco/api/ui/Scroll/
