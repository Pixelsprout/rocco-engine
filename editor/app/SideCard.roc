import ui.Button
import ui.Card
import ui.Focus
import ui.Ui

## The Card at the right edge of the Scene pane.
SideCard := [].{

	## The room for its children, inside the padding.
	inner_width : Ui.Theme -> F32
	inner_width = |ui| width - ui.pad.card.left - ui.pad.card.right

	view : Ui.Theme, List(Ui.Node) -> Ui.Node
	view = |ui, children| Panel(
		{
			..Card.panel(ui),
			width: Fixed(width),
			floating: Float({ to: Parent, attach: RightTop, on: RightTop, offset: { x: -16.0, y: 16.0 } }),
		},
		children,
	)

	## A button that fills its row.
	button : Button, { ui : Ui.Theme, id : U64, title : Ui.Text } -> Ui.Node
	button = |buttons, { ui, id, title }| {
		theme = Button.themed(Button.field_corners(ui), Raised)
		Panel(
			{
				..buttons.panel({ id, width: Ui.grow, theme, focus: Focus.none }),
				height: Fixed(28.0),
				pad: Ui.default_panel.pad,
				child_align: { x: Center, y: Center },
			},
			[Text(title)],
		)
	}
}

width : F32
width = 300.0
