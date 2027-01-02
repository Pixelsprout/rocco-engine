import Button
import Focus
import Ui
import Widget

## A row of tabs with one chosen. Keep one Tabs in your Model, give `update`
## the events of `Button.update` and `Focus.update`, and show the page of
## `selected` under it.
Tabs :: { tabs : List({ id : U64, label : Str }), selected : U64 }.{

	## Each tab's `id` tags its button, and `selected` is the id of the chosen
	## one. It crashes when no tab has that id.
	new : { tabs : List({ id : U64, label : Str }), selected : U64 } -> Tabs
	new = |{ tabs, selected: chosen }| if (tabs.any(|tab| tab.id == chosen)) { tabs, selected: chosen } else crash "Tabs.new: no tab has the selected id"

	## A click on a tab chooses it.
	update : Tabs, List(Widget.Event) -> Tabs
	update = |tabs, events| events.fold(
		tabs,
		|acc, event| match event {
			Clicked(id) if acc.tabs.any(|tab| tab.id == id) => { ..acc, selected: id }
			_ => acc
		},
	)

	## The id of the chosen tab.
	selected : Tabs -> U64
	selected = |tabs| tabs.selected

	## The ids that take the focus, in Tab order.
	focus_order : Tabs -> List(U64)
	focus_order = |tabs| tabs.tabs.map(|tab| tab.id)

	## The tabs side by side. The chosen one is filled with `theme.hover` and
	## does not change under the pointer.
	view : Tabs, { buttons : Button, focus : Focus, theme : Ui.Theme } -> Ui.Node
	view = |tabs, { buttons, focus, theme }| {
		plain = Button.field_corners(theme)
		chosen = { ..plain, pressed: theme.hover }
		Panel(
			{ ..Ui.default_panel, gap: theme.gap.items },
			tabs.tabs.map(
				|{ id, label }| if id == tabs.selected {
					buttons.tool({ id, label, look: Raised, theme: chosen, focus })
				} else {
					buttons.tool({ id, label, look: Flat, theme: plain, focus })
				},
			),
		)
	}

	## The width of `view`, for a row that has more in it.
	width : Tabs, Ui.Theme -> F32
	width = |tabs, theme| {
		sides = theme.pad.button.left + theme.pad.button.right
		gaps = theme.gap.items * (tabs.tabs.len() - 1).to_f32()
		tabs.tabs.fold(gaps, |sum, { label, .. }| sum + sides + Ui.measure_text(Ui.text_in(theme.fonts.text, { str: label, size: Body, color: theme.text })).width)
	}

	## Two Tabs are equal when their tabs and their chosen ids are equal.
	is_eq : _
}

pages = Tabs.new({ tabs: [{ id: 30, label: "Tree" }, { id: 31, label: "Values" }], selected: 30 })

## A click on a tab chooses it. Any other click or press changes nothing.
expect [[Clicked(31)], [Clicked(31), Clicked(30)], [Clicked(9)], [Pressed(Over(31))]].map(|events| pages.update(events).selected()) == [31, 30, 30, 30]

## Only the chosen tab has a fill.
expect
	match pages.update([Clicked(31)]).view({ buttons: Button.idle, focus: Focus.none, theme: Ui.dark }) {
		Panel(_, [Panel(tree, [Text(_)]), Panel(values, [Text(label)])]) => (tree.background, values.background, label.str) == (Ui.default_panel.background, Ui.dark.hover, "Values")
		_ => Bool.False
	}

## Each tab adds its label and its sides to the width, and a gap comes before each one but the first.
expect {
	width = |labels| Tabs.new({ tabs: labels.map(|label| { id: 30, label }), selected: 30 }).width(Ui.dark)
	(width(["Tree", "Values"]) - width(["Tree"]) - width(["Values"]) - Ui.dark.gap.items).abs() < 0.001
}
