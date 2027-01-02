import PanelId
import editor.Editor
import pf.Image
import ui.Card
import ui.MenuBar
import ui.Ui

## The bar at the top of the window, with the logo at the left. It floats, so an
## open menu covers the Panels under it. Leave a gap of `height` above them, and
## write the bar after every other floating Panel.
Bar := [].{

	height : F32
	height = 44.0

	## The menu of an open project.
	project_menu : MenuBar.Menu
	project_menu = { id: PanelId.menus.project, label: "Project", items: [{ id: PanelId.leave.item, label: "Back to the launcher", mark: NoMark }] }

	## The item of the View menu that turns the light UI theme on and off.
	theme_item : Editor.Theme -> MenuBar.Item
	theme_item = |theme| { id: PanelId.theme, label: "Light theme", mark: if (theme == Editor.light) Marked else NoMark }

	## The other one of the two UI themes.
	other_theme : Editor.Theme -> Editor.Theme
	other_theme = |theme| if (theme == Editor.light) Editor.dark else Editor.light

	## The end of a project's path, for the place after the menus. It tells two
	## projects apart, and a full path has no room.
	project_label : Ui.Theme, Str -> Ui.Text
	project_label = |ui, folder| Ui.text_in(ui.fonts.code, { str: end_of(folder), size: Small, color: ui.detail_text })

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

end_of : Str -> Str
end_of = |folder| {
	parts = Str.join_with(folder.split_on("\\"), "/").split_on("/").keep_if(|part| part != "")
	Str.join_with(parts.take_last(2), "/")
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

## A project shows the last two parts of its path, with either separator.
expect ["examples/village", "/home/pip/games/village/", "C:\\games\\village", "village"].map(end_of) == ["examples/village", "games/village", "games/village", "village"]
