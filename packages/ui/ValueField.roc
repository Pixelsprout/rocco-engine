import Ui

## A box that shows one value of a Card, such as a number or a path. It fills
## the width that its parent gives it, cuts a longer value at its edge and
## takes no input.
ValueField := [].{

	## The box with `value` in the code font. A `Label` stands before the value
	## in its own colour, such as the letter of an axis.
	view : Ui.Theme, { label : [NoLabel, Label({ str : Str, color : Ui.Rgba })], value : Str } -> Ui.Node
	view = |theme, { label, value }| {
		text = |str, color| Text(Ui.text_in(theme.fonts.code, { str, size: Body, color }))
		config = {
			..Ui.default_panel,
			width: Ui.grow,
			pad: theme.pad.field,
			gap: 7.0,
			background: theme.field,
			radius: theme.radius.field,
			border: theme.border,
			overflow: Clip,
		}
		match label {
			NoLabel => Panel(config, [text(value, theme.text)])
			Label({ str, color }) => Panel(config, [text(str, color), text(value, theme.text)])
		}
	}
}

## The value has the text colour, and the label has its own.
expect {
	red = Ui.srgb(0xff0000)
	texts = |label|
		match ValueField.view(Ui.dark, { label, value: "4.0" }) {
			Panel(config, children) if config.background == Ui.dark.field => children.keep_oks(
				|child| match child {
					Text(text) => Ok((text.str, text.color))
					Panel(_, _) => Err(NotText)
				},
			)
			_ => []
		}
	[texts(NoLabel), texts(Label({ str: "x", color: red }))] == [[("4.0", Ui.dark.text)], [("x", red), ("4.0", Ui.dark.text)]]
}
