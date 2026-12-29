import pf.Vocabulary exposing [Element]
import ui.Button
import ui.Focus
import ui.Ui

## The colours, fonts and small parts of the Editor's Stage look.
Theme := [].{
	bar : Ui.Rgba
	bar = srgb(0x16181d)

	window : Ui.Rgba
	window = srgb(0x07080a)

	stage : Ui.Rgba
	stage = srgb(0x0d0e11)

	ground : Ui.Rgba
	ground = srgb(0x17191e)

	ground_line : Ui.Rgba
	ground_line = srgb(0x24272e)

	hover : Ui.Rgba
	hover = srgb(0x2a2d35)

	text : Ui.Rgba
	text = srgb(0xeceef2)

	row_text : Ui.Rgba
	row_text = srgb(0xc9cdd6)

	dim : Ui.Rgba
	dim = srgb(0xa3a9b6)

	accent : Ui.Rgba
	accent = srgb(0xf5a524)

	on_accent : Ui.Rgba
	on_accent = srgb(0x17130a)

	dim_on_accent : Ui.Rgba
	dim_on_accent = srgb(0x3d2c06)

	white : Ui.Rgba
	white = srgb(0xffffff)

	x : Ui.Rgba
	x = srgb(0xff7a6b)

	y : Ui.Rgba
	y = srgb(0xb6e36a)

	z : Ui.Rgba
	z = srgb(0x4da3ff)

	clear : Ui.Rgba
	clear = { ..bar, a: 0.0 }

	grow : Ui.Sizing
	grow = Grow({ min: 0.0, max: 0.0 })

	centered : { x : Ui.Align, y : Ui.Align }
	centered = { x: Center, y: Center }

	## A design size in pixels to a line height in each font.
	Size : [Small, Body, Title]

	plain : Str, { size : Size, color : Ui.Rgba } -> Ui.Text
	plain = |str, { size, color }| {
		..Ui.default_text,
		str,
		size: match size {
			Small => 14.0
			Body => 17.0
			Title => 26.0
		},
		color,
		wrap: None,
		font: SpaceGrotesk,
	}

	mono : Str, { size : Size, color : Ui.Rgba } -> Ui.Text
	mono = |str, { size, color }| {
		..Ui.default_text,
		str,
		size: match size {
			Small => 15.0
			Body => 17.0
			Title => 26.0
		},
		color,
		wrap: None,
		font: JetBrainsMono,
	}

	section : Str -> Element
	section = |str| Text(plain(str.with_ascii_uppercased(), { size: Small, color: dim }))

	column : F32, List(Element) -> Element
	column = |gap, children| Panel({ ..Ui.default_panel, direction: Col, width: grow, gap }, children)

	row : F32, List(Element) -> Element
	row = |gap, children| Panel({ ..Ui.default_panel, width: grow, gap, child_align: { x: Start, y: Center } }, children)

	rule : Element
	rule = Panel({ ..Ui.default_panel, width: grow, height: Fixed(1.0), background: border }, [])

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

	## The bordered Panel that floats over the Stage or fills a dock.
	surface : Ui.PanelConfig
	surface = {
		..Ui.default_panel,
		direction: Col,
		background: card,
		radius: 14.0,
		border: { width: 1.0, color: border },
	}

	field : Ui.PanelConfig
	field = {
		..Ui.default_panel,
		width: grow,
		pad: {
			left: 8.0,
			right: 8.0,
			top: 6.0,
			bottom: 6.0,
		},
		background: inset,
		radius: 8.0,
		border: { width: 1.0, color: border },
	}

	## A Panel that reacts to the pointer. An `Active` one keeps the accent.
	clickable : Button, { id : U64, state : [Active, Tab, Idle] } -> Ui.PanelConfig
	clickable = |buttons, { id, state }| {
		idle = match state {
			Active => accent
			Tab => hover
			Idle => clear
		}
		config = buttons.panel({
			id,
			width: Fit({ min: 0.0, max: 0.0 }),
			focus: Focus.none,
			look: {
				idle,
				hover: if (state == Active) accent else hover,
				down: if (state == Active) accent else border,
				focus: idle,
				panel: card,
				text,
				size: 17.0,
				pad: 0.0,
			},
		})
		{ ..config, radius: 10.0 }
	}

	## A 32 pixel high button with one label.
	tab : Button, { id : U64, title : Str, state : [Active, Tab, Idle], radius : F32 } -> Element
	tab = |buttons, { id, title, state, radius }| Panel(
		{
			..clickable(buttons, { id, state }),
			height: Fixed(32.0),
			radius,
			pad: {
				left: 12.0,
				right: 12.0,
				top: 0.0,
				bottom: 0.0,
			},
		},
		[Text(plain(title, { size: Body, color: if (state == Active) on_accent else text }))],
	)

	## The colour to give the 3D view so that the Neutral tone map shows
	## `color`. That curve darkens a colour by up to 0.04 at its low end.
	in_scene : Ui.Rgba -> Ui.Rgba
	in_scene = |color| {
		low = color.r.min(color.g).min(color.b)
		lift = if (low < 0.04) 0.4 * low.sqrt() - low else 0.04
		{
			..color,
			r: color.r + lift,
			g: color.g + lift,
			b: color.b + lift,
		}
	}

	rgb : Ui.Rgba -> Vocabulary.Rgb
	rgb = |{ r, g, b, .. }| { r, g, b }
}

card : Ui.Rgba
card = { ..Theme.bar, a: 0.94 }

inset : Ui.Rgba
inset = srgb(0x101114)

border : Ui.Rgba
border = srgb(0x383c47)

# UI and light colours are linear. The design gives sRGB bytes.
srgb : U32 -> Ui.Rgba
srgb = |hex| {
	linear = |byte| {
		value = byte.to_f32() / 255.0
		if (value <= 0.04045) value / 12.92 else ((value + 0.055) / 1.055).pow(2.4)
	}
	{
		r: linear(hex // 0x10000),
		g: linear(hex // 0x100 % 0x100),
		b: linear(hex % 0x100),
		a: 1.0,
	}
}

## Mid grey 0xbc is half as bright as white. Black and white keep their ends.
expect {
	grey = srgb(0xbc00ff)
	(grey.r - 0.5).abs() < 0.005 and grey.g == 0.0 and grey.b == 1.0
}
