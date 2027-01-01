import Button
import Focus
import Seam
import Ui
import Widget

## A box with a label that a person turns on and off. Keep one Checkbox in
## your Model, and give `update` the events of `Button.update` and
## `Focus.update`. A click on the box or on the label changes it, and so does
## Enter or Space while it has the focus.
Checkbox :: { id : U64, mark : [Checked, Unchecked] }.{

	## `id` tags the Panel of the box and its label, and takes the focus.
	new : { id : U64, mark : [Checked, Unchecked] } -> Checkbox
	new = |{ id, mark }| { id, mark }

	## Each click on the id changes the mark.
	update : Checkbox, List(Widget.Event) -> Checkbox
	update = |checkbox, events| {
		clicks = events.count_if(|event| event == Clicked(checkbox.id))
		if (clicks % 2 == 0) checkbox else { ..checkbox, mark: if (checkbox.mark == Checked) Unchecked else Checked }
	}

	## True while the box has its mark.
	is_checked : Checkbox -> Bool
	is_checked = |checkbox| checkbox.mark == Checked

	## The height of a `view` with a label of one line.
	height : Ui.Theme -> F32
	height = |theme| theme.pad.button.top + theme.pad.button.bottom + theme.fonts.text.body.max(box_size)

	## A box of 18 pixels and `label` beside it. The checked box has
	## `theme.accent` with a mark in `theme.on_accent`. The row is as wide as
	## its label, and shows the pointer and the focus as a `Flat` button does.
	view : Checkbox, { label : Str, buttons : Button, focus : Focus, theme : Ui.Theme } -> Ui.Node
	view = |checkbox, { label, buttons, focus, theme }| {
		config = buttons.panel({ id: checkbox.id, width: Ui.default_panel.width, theme: Button.themed(theme, Flat), focus })
		square = {
			..Ui.default_panel,
			width: Fixed(box_size),
			height: Fixed(box_size),
			radius: 4.0,
			child_align: { x: Center, y: Center },
		}
		box = match checkbox.mark {
			Checked => Panel({ ..square, background: theme.accent }, [Widget.block({ size: 8.0, radius: 2.0, color: theme.on_accent })])
			Unchecked => Panel({ ..square, background: theme.field, border: { width: theme.border.width.max(1.0), color: theme.detail_text } }, [])
		}
		Panel({ ..config, gap: 10.0 }, [box, Widget.label(theme, label)])
	}

	## Two Checkboxes are equal when their ids and their marks are equal.
	is_eq : _
}

box_size : F32
box_size = 18.0

snap = Checkbox.new({ id: 7, mark: Unchecked })

## A click checks the box, and a second one clears it.
expect [[Clicked(7)], [Clicked(7), Clicked(7)]].map(|events| snap.update(events).is_checked()) == [True, False]

## A press, or a click on another id, changes nothing.
expect snap.update([Pressed(Over(7)), Clicked(8)]) == snap

## Space changes the box only while it has the focus.
expect {
	space = { ..Seam.input, pressed: [Seam.key_code(Space)] }
	[Focus.on(7), Focus.on(8), Focus.none].map(|focus| snap.update(focus.update({ input: space, order: [7, 8] }).events).is_checked()) == [True, False, False]
}

## The box and its label share one id. Only a checked box holds a mark.
expect {
	seen = |checkbox|
		match checkbox.view({ label: "Snap", buttons: Button.idle, focus: Focus.none, theme: Ui.light }) {
			Panel({ id, .. }, [Panel(box, marks), Text(label)]) => { id, background: box.background, marks: marks.len(), label: label.str }
			_ => crash "the view is a box and a label"
		}
	checked = { id: 7, background: Ui.light.accent, marks: 1, label: "Snap" }
	[seen(snap.update([Clicked(7)])), seen(snap)] == [checked, { ..checked, background: Ui.light.field, marks: 0 }]
}
