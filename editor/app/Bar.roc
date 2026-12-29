import editor.Editor
import pf.Image
import ui.Card
import ui.Ui

## The bar at the top of the window, with the logo at the left. It floats, so an
## open menu covers the Panels under it. Leave a gap of `height` above them, and
## write the bar after every other floating Panel.
Bar := [].{

	height : F32
	height = 44.0

	view : { theme : Editor.Theme, icons : U32 }, { center : List(Ui.Node), children : List(Ui.Node) } -> Ui.Node
	view = |{ theme, icons }, { center, children }| {
		ui = theme.ui
		at = |place| Float({ to: Parent, attach: place, on: place, offset: { x: 0.0, y: 0.0 } })
		middle = center.map(|node| Panel({ ..Ui.default_panel, floating: at(CenterCenter) }, [node]))
		Panel(
			{
				..Ui.default_panel,
				direction: Col,
				width: Ui.grow,
				height: Fixed(height),
				background: ui.surface,
				floating: at(LeftTop),
			},
			[
				Panel(
					{
						..Ui.default_panel,
						width: Ui.grow,
						height: Ui.grow,
						gap: ui.gap.items,
						pad: { left: 12.0, right: 12.0, top: 0.0, bottom: 0.0 },
						child_align: { x: Start, y: Center },
					},
					List.join([middle, [wordmark(icons, theme.logo)], children]),
				),
				Card.rule(ui),
			],
		)
	}
}

wordmark : U32, Ui.Rgba -> Ui.Node
wordmark = |icons, tint| Panel(
	{ ..Ui.default_panel, width: Fixed(82.0) },
	[
		Panel(
			{
				..Ui.default_panel,
				width: Fixed(68.0),
				height: Fixed(30.0),
				image: if (icons == 0) NoImage else Show({ ..Image.default, id: icons, region: Px({ x: 0, y: 44, w: 136, h: 60 }), tint }, Stretch),
			},
			[],
		),
	],
)
