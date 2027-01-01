import PanelId
import ui.Button
import ui.Card
import ui.Focus
import ui.Scroll
import ui.Ui

## The Card at the right edge of the Scene pane. It scrolls when the Pane is
## lower than its children.
SideCard := [].{

	## The room for its children, inside the padding.
	inner_width : Ui.Theme -> F32
	inner_width = |ui| width - ui.pad.card.left - ui.pad.card.right

	new : {} -> Scroll
	new = |_| Scroll.new({ id: PanelId.side_card, thumb: PanelId.side_card_thumb, line: 36.0, stick: NoStick })

	## `room` is the most pixels that the Card is high.
	view : List(Ui.Node), { ui : Ui.Theme, scroll : Scroll, room : F32 } -> Ui.Node
	view = |children, { ui, scroll, room }| {
		card = Card.panel(ui)
		{ right, .. } = card.pad
		track_width = 8.0
		list = Panel(
			{
				..Ui.default_panel,
				id: PanelId.side_card,
				direction: Col,
				gap: card.gap,
				width: Fixed(inner_width(ui)),
				height: Fit({ min: 0.0, max: list_height(ui, room) }),
				overflow: Scroll({ x: 0.0, y: -scroll.offset() }),
			},
			children,
		)
		# The track is in the padding, so the fields keep their width.
		Panel(
			{
				..card,
				id: PanelId.over_scene.side,
				direction: Row,
				pad: { ..card.pad, right: 0.0 },
				gap: (right - track_width) / 2.0,
				width: Fixed(width),
				floating: Float({ to: Parent, attach: RightTop, on: RightTop, offset: { x: -16.0, y: 16.0 } }),
			},
			if (scroll.is_long()) [list, scroll.track(ui)] else [list],
		)
	}

	## The height of a field with a number or a text.
	field_height : Ui.Theme -> F32
	field_height = |ui| ui.pad.field.top + ui.pad.field.bottom + ui.fonts.code.body

	button_height : F32
	button_height = 28.0

	## A button that fills its row.
	button : Button, { ui : Ui.Theme, id : U64, title : Ui.Text } -> Ui.Node
	button = |buttons, { ui, id, title }| {
		theme = Button.themed(Button.field_corners(ui), Raised)
		Panel(
			{
				..buttons.panel({ id, width: Ui.grow, theme, focus: Focus.none }),
				height: Fixed(button_height),
				pad: Ui.default_panel.pad,
				child_align: { x: Center, y: Center },
			},
			[Text(title)],
		)
	}
}

width : F32
width = 300.0

# The most height of the children in a Card of `room` pixels.
list_height : Ui.Theme, F32 -> F32
list_height = |ui, room| (room - ui.pad.card.top - ui.pad.card.bottom).max(1.0)
