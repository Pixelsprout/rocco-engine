import Ui

# The box around the value of a TextLine and of a ValueField.
FieldBox := [].{

	# Between the label and the value.
	gap : F32
	gap = 7.0

	# It cuts a longer value at its edge. The widget sets the width.
	config : Ui.Theme -> Ui.PanelConfig
	config = |theme| {
		..Ui.default_panel,
		pad: theme.pad.field,
		gap,
		child_align: { x: Start, y: Center },
		background: theme.field,
		radius: theme.radius.field,
		border: theme.border,
		overflow: Clip,
	}
}
