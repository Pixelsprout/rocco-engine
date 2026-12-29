import pf.Vocabulary exposing [Element]
import ui.Button
import ui.Focus
import ui.Ui

## Small pieces of the Editor's UI. Each one takes the UI theme that it draws
## with and holds no colour of its own.
Parts := [].{
	grow : Ui.Sizing
	grow = Grow({ min: 0.0, max: 0.0 })

	centered : { x : Ui.Align, y : Ui.Align }
	centered = { x: Center, y: Center }

	clear : Ui.Rgba
	clear = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 }

	Size : [Small, Body, Title]

	plain : Str, { ui : Ui.Theme, size : Size, color : Ui.Rgba } -> Ui.Text
	plain = |str, { ui, size, color }| text_in(ui.fonts.text, { str, size, color })

	mono : Str, { ui : Ui.Theme, size : Size, color : Ui.Rgba } -> Ui.Text
	mono = |str, { ui, size, color }| text_in(ui.fonts.code, { str, size, color })

	section : Ui.Theme, Str -> Element
	section = |ui, str| Text(plain(str.with_ascii_uppercased(), { ui, size: Small, color: ui.detail_text }))

	column : F32, List(Element) -> Element
	column = |gap, children| Panel({ ..Ui.default_panel, direction: Col, width: grow, gap }, children)

	row : F32, List(Element) -> Element
	row = |gap, children| Panel({ ..Ui.default_panel, width: grow, gap, child_align: { x: Start, y: Center } }, children)

	rule : Ui.Theme -> Element
	rule = |{ border, .. }| Panel({ ..Ui.default_panel, width: grow, height: Fixed(border.width), background: border.color }, [])

	## A filled shape with no children, such as a separator dot.
	block : { size : F32, radius : F32, color : Ui.Rgba } -> Element
	block = |{ size, radius, color }| Panel(
		{
			..Ui.default_panel,
			width: Fixed(size),
			height: Fixed(size),
			radius,
			background: color,
		},
		[],
	)

	## The bordered Panel of the Tree, the menus and the cards. The Scene shows
	## through it a little.
	surface : Ui.Theme -> Ui.PanelConfig
	surface = |ui| {
		..Ui.default_panel,
		direction: Col,
		background: { ..ui.surface, a: 0.94 },
		radius: ui.radius.card,
		border: ui.border,
	}

	field : Ui.Theme -> Ui.PanelConfig
	field = |ui| {
		..Ui.default_panel,
		width: grow,
		pad: ui.pad.field,
		background: ui.field,
		radius: ui.radius.field,
		border: ui.border,
	}

	## A Panel that reacts to the pointer. An `Active` one keeps the accent.
	clickable : Button, { ui : Ui.Theme, id : U64, state : [Active, Tab, Idle] } -> Ui.PanelConfig
	clickable = |buttons, { ui, id, state }| {
		colors = match state {
			Active => { ..ui, button: ui.accent, hover: ui.accent, pressed: ui.accent }
			Tab => { ..ui, button: ui.hover }
			Idle => { ..ui, button: clear }
		}
		config = buttons.panel({ id, width: Fit({ min: 0.0, max: 0.0 }), focus: Focus.none, theme: colors })
		{ ..config, pad: Ui.default_panel.pad }
	}

	## A 32 pixel high button with one label.
	tab : Button, { ui : Ui.Theme, id : U64, title : Str, state : [Active, Tab, Idle], radius : F32 } -> Element
	tab = |buttons, { ui, id, title, state, radius }| Panel(
		{
			..clickable(buttons, { ui, id, state }),
			height: Fixed(32.0),
			radius,
			pad: beside_label(ui),
		},
		[Text(plain(title, { ui, size: Body, color: if (state == Active) ui.on_accent else ui.text }))],
	)

	## The sides of a button's pad, for a button with a fixed height.
	beside_label : Ui.Theme -> Ui.Padding
	beside_label = |{ pad, .. }| { ..pad.button, top: 0.0, bottom: 0.0 }
}

text_in : Ui.ThemeFont, { str : Str, size : Parts.Size, color : Ui.Rgba } -> Ui.Text
text_in = |font, { str, size, color }| {
	..Ui.default_text,
	str,
	size: match size {
		Small => font.small
		Body => font.body
		Title => font.title
	},
	color,
	wrap: None,
	font: font.face,
}
