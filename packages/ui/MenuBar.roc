import Button
import Card
import Focus
import Seam
import Ui
import Widget

## A row of titles that each open a menu. At most one menu is open, and a bar
## with one title is a menu button. Keep one MenuBar in your Model.
##
## The host draws the floating Panels in tree order, the last one on top, and
## the top one takes the pointer. So write the Panel that holds the bar after
## every other floating Panel. To show the bar above the content of a column,
## leave a gap of its height there and float the bar over the gap.
MenuBar :: [Closed, Open(U64)].{

	## One line of a menu. A click on it gives `Clicked` with its `id`. A
	## `Marked` item has a dot, for a choice that is on.
	Item : { id : U64, label : Str, mark : [Marked, NoMark] }

	## A title and its items. You build the menus from your Model in each step,
	## so an item that cannot work now can stay out. The bar leaves out a menu
	## with no items.
	Menu : { id : U64, label : Str, items : List(Item) }

	## No menu is open.
	closed : MenuBar
	closed = Closed

	## True while a menu shows.
	is_open : MenuBar -> Bool
	is_open = |bar| bar != Closed

	## Give it the events of `Button.update` and `Focus.update`, the focus of
	## `Focus.update` and the menus that the last `view` drew. A click on a
	## title opens its menu or closes it. A click on an item, a press outside
	## the menu and Escape close it.
	##
	## With the focus on a title, Left and Right move along the titles and Down
	## opens the menu. In an open menu, Down and Up move along the items, and
	## Left and Right open the menu beside it. Enter clicks the focused item.
	## The focus goes back to the title when the menu closes.
	update : MenuBar, { input : Widget.Input(_, _), events : List(Widget.Event), focus : Focus, menus : List(Menu) } -> { bar : MenuBar, focus : Focus }
	update = |bar, { input, events, focus, menus }| {
		shown = with_items(menus)
		clicked = events.fold(bar, |acc, event| act(acc, { event, shown }))
		focused = match bar {
			Open(id) if clicked != bar => leave(focus, { shown, id })
			_ => focus
		}
		press_key({ bar: clicked, focus: focused }, { input, shown })
	}

	## The ids that take the focus, in Tab order: the titles, with the items of
	## the open menu after its title.
	focus_order : MenuBar, List(Menu) -> List(U64)
	focus_order = |bar, menus| with_items(menus).join_map(|menu| if (bar == Open(menu.id)) List.join([[menu.id], item_ids(menu)]) else [menu.id])

	## The titles side by side, and the open menu 10 pixels under its title. A
	## menu is at least 220 pixels wide.
	view : MenuBar, { menus : List(Menu), buttons : Button, focus : Focus, theme : Ui.Theme } -> Ui.Node
	view = |bar, { menus, buttons, focus, theme }| {
		rounded = { ..theme, radius: { ..theme.radius, button: theme.radius.field } }
		titles = with_items(menus).map(
			|{ id, label, items }| {
				title = |look| buttons.tool({ id, label, look, theme: rounded, focus })
				children = if (bar == Open(id)) [title(Raised), menu_panel(items, { buttons, focus, theme: rounded })] else [title(Flat)]
				Panel(Ui.default_panel, children)
			},
		)
		Panel({ ..Ui.default_panel, gap: theme.gap.items }, titles)
	}

	## Two MenuBars are equal when the same menu is open, or none.
	is_eq : _
}

with_items : List(MenuBar.Menu) -> List(MenuBar.Menu)
with_items = |menus| menus.keep_if(|menu| !menu.items.is_empty())

item_ids : MenuBar.Menu -> List(U64)
item_ids = |menu| menu.items.map(|item| item.id)

items_of : List(MenuBar.Menu), U64 -> List(U64)
items_of = |shown, id| shown.find_first(|menu| menu.id == id).map_ok(item_ids) ?? []

is_title : List(MenuBar.Menu), U64 -> Bool
is_title = |shown, id| shown.any(|menu| menu.id == id)

act : MenuBar, { event : Widget.Event, shown : List(MenuBar.Menu) } -> MenuBar
act = |bar, { event, shown }| match (event, bar) {
	(Clicked(id), _) if is_title(shown, id) => if (bar == Open(id)) Closed else Open(id)
	(Clicked(id), Open(open)) => if (items_of(shown, open).contains(id)) Closed else bar
	(Pressed(Over(id)), Open(open)) => if (is_title(shown, id) or items_of(shown, open).contains(id)) bar else Closed
	(Pressed(Nowhere), Open(_)) => Closed
	(_, Closed) => Closed
}

# An item loses its Panel when its menu closes, so its title takes the focus.
leave : Focus, { shown : List(MenuBar.Menu), id : U64 } -> Focus
leave = |focus, { shown, id }| if (items_of(shown, id).any(|item| focus.is_on(item))) Focus.on(id) else focus

press_key : { bar : MenuBar, focus : Focus }, { input : Widget.Input(_, _), shown : List(MenuBar.Menu) } -> { bar : MenuBar, focus : Focus }
press_key = |{ bar, focus }, { input, shown }| {
	is_pressed = |key| Seam.is_key_pressed(input, key)
	titles = shown.map(|menu| menu.id)
	first_item = |id| Focus.none.move({ order: items_of(shown, id), way: Forward })
	beside = |id, way| {
		moved = Focus.on(id).move({ order: titles, way })
		titles.find_first(|title| moved.is_on(title)) ?? id
	}
	match bar {
		Open(id) =>
			if is_pressed(Escape) {
				{ bar: Closed, focus: leave(focus, { shown, id }) }
			} else if is_pressed(Down) {
				{ bar, focus: focus.move({ order: items_of(shown, id), way: Forward }) }
			} else if is_pressed(Up) {
				{ bar, focus: focus.move({ order: items_of(shown, id), way: Back }) }
			} else if is_pressed(Right) {
				next = beside(id, Forward)
				{ bar: Open(next), focus: first_item(next) }
			} else if is_pressed(Left) {
				next = beside(id, Back)
				{ bar: Open(next), focus: first_item(next) }
			} else {
				{ bar, focus }
			}
		Closed =>
			match titles.find_first(|title| focus.is_on(title)) {
				Ok(id) =>
					if is_pressed(Down) {
						{ bar: Open(id), focus: first_item(id) }
					} else if is_pressed(Right) {
						{ bar, focus: Focus.on(beside(id, Forward)) }
					} else if is_pressed(Left) {
						{ bar, focus: Focus.on(beside(id, Back)) }
					} else {
						{ bar, focus }
					}
				Err(NotFound) => { bar, focus }
			}
	}
}

menu_panel : List(MenuBar.Item), { buttons : Button, focus : Focus, theme : Ui.Theme } -> Ui.Node
menu_panel = |items, { buttons, focus, theme }| {
	flat = Button.themed(theme, Flat)
	row = |{ id, label, mark }| {
		config = buttons.panel({ id, width: Ui.grow, theme: flat, focus })
		dot = Widget.block({ size: 8.0, radius: 4.0, color: if (mark == Marked) theme.accent else Ui.default_panel.background })
		Panel(
			{ ..config, height: Fixed(32.0), pad: { ..config.pad, top: 0.0, bottom: 0.0 } },
			[Widget.label(theme, label), Panel({ ..Ui.default_panel, width: Ui.grow }, []), dot],
		)
	}
	Panel(
		{
			..Card.panel(theme),
			width: Fit({ min: 220.0, max: 0.0 }),
			pad: Ui.pad_all(6.0),
			gap: theme.gap.items,
			background: { ..theme.surface, a: 1.0 },
			floating: Float({ to: Parent, attach: LeftTop, on: LeftBottom, offset: { x: 0.0, y: 10.0 } }),
		},
		items.map(row),
	)
}

menus : List(MenuBar.Menu)
menus = [
	{ id: 20, label: "Edit", items: [{ id: 22, label: "Add line", mark: NoMark }, { id: 23, label: "Clear", mark: NoMark }] },
	{ id: 21, label: "View", items: [{ id: 24, label: "Pictures", mark: Marked }] },
	{ id: 25, label: "Empty", items: [] },
]

send : MenuBar, List(Widget.Event) -> MenuBar
send = |bar, events| bar.update({ input: Seam.input, events, focus: Focus.none, menus }).bar

# One step for each key, from the bar and the focus that the step before left.
type_keys : { bar : MenuBar, focus : Focus }, List(Seam.Key) -> { bar : MenuBar, focus : Focus }
type_keys = |start, keys| keys.fold(
	start,
	|{ bar, focus }, key| {
		input = { ..Seam.input, pressed: [Seam.key_code(key)] }
		moved = focus.update({ input, order: bar.focus_order(menus) })
		bar.update({ input, events: moved.events, focus: moved.focus, menus })
	},
)

edit = send(MenuBar.closed, [Pressed(Over(20)), Clicked(20)])

on_title = { bar: MenuBar.closed, focus: Focus.on(20) }

## A click on a title opens its menu, a second click closes it, and a click on another title switches.
expect [edit, send(edit, [Pressed(Over(20)), Clicked(20)]), send(edit, [Pressed(Over(21)), Clicked(21)])] == [Open(20), Closed, Open(21)]

## A click on an item and a press anywhere else close the menu. A press on an item keeps it for the click.
expect [[Clicked(22)], [Pressed(Nowhere)], [Pressed(Over(9))], [Pressed(Over(24))], [Pressed(Over(22))]].map(|events| send(edit, events).is_open()) == [False, False, False, False, True]

## An event for an item does nothing while the bar is closed.
expect send(MenuBar.closed, [Clicked(22)]) == MenuBar.closed

## Escape closes the menu and gives the focus of an item back to its title. Another focus stays.
expect {
	inside = type_keys({ bar: edit, focus: Focus.on(23) }, [Escape])
	outside = type_keys({ bar: edit, focus: Focus.on(9) }, [Escape])
	(inside, outside) == ({ bar: Closed, focus: Focus.on(20) }, { bar: Closed, focus: Focus.on(9) })
}

## Down opens the menu of the focused title on its first item. Down and Up move and wrap.
expect [[Down], [Down, Down], [Down, Down, Down], [Down, Up]].map(|keys| type_keys(on_title, keys)) == [22, 23, 22, 23].map(|id| { bar: Open(20), focus: Focus.on(id) })

## Enter clicks the focused item, which closes the menu and gives the focus back to the title.
expect type_keys(on_title, [Down, Enter]) == on_title

## Right and Left move along the titles, and take an open menu with them. They skip a menu with no items.
expect {
	actual = [type_keys(on_title, [Right]), type_keys(on_title, [Left]), type_keys(on_title, [Down, Right]), type_keys(on_title, [Down, Right, Right])]
	actual == [{ bar: Closed, focus: Focus.on(21) }, { bar: Closed, focus: Focus.on(21) }, { bar: Open(21), focus: Focus.on(24) }, { bar: Open(20), focus: Focus.on(22) }]
}

## The arrows work in a menu that the pointer opened, and do nothing with no menu and no focused title.
expect (type_keys({ bar: edit, focus: Focus.none }, [Down]).focus, type_keys({ bar: Closed, focus: Focus.on(9) }, [Down])) == (Focus.on(22), { bar: Closed, focus: Focus.on(9) })

## The focus order holds the items of the open menu only.
expect (MenuBar.closed.focus_order(menus), edit.focus_order(menus)) == ([20, 21], [20, 22, 23, 21])

## The open menu floats under its title, and only a Marked item has a dot.
expect {
	dots = |bar|
		match bar.view({ menus, buttons: Button.idle, focus: Focus.none, theme: Ui.dark }) {
			Panel(_, titles) => titles.join_map(
				|title| match title {
					Panel(_, [_, Panel({ floating: Float({ to: Parent, on: LeftBottom, .. }), .. }, rows)]) => rows.map(
						|row| match row {
							Panel({ id, .. }, [Text(_), _, Panel(dot, _)]) => (id, dot.background == Ui.dark.accent)
							_ => (0, False)
						},
					)
					_ => []
				},
			)
			Text(_) => []
		}
	[dots(MenuBar.closed), dots(edit), dots(send(edit, [Clicked(21)]))] == [[], [(22, False), (23, False)], [(24, True)]]
}
