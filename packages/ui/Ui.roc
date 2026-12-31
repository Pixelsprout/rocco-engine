import Font
import Pen

# These types copy pf.Vocabulary. Keep them identical, or a PanelConfig or a
# Text from here stops unifying with the one in an Element.
## Defaults and small helpers for the UI tree in `Scene.ui`. A game writes the
## Element tags itself, `Panel(config, children)` and `Text(text)`, and takes the
## config and the Text from here. The types have the same shapes as the UI
## types in `Vocabulary`. Sizes are in logical pixels.
##
## For example, `Panel(Ui.float_at(LeftTop, { x: 16.0, y: 16.0 }), [Text(Ui.label("Score"))])`
## puts one line of text in the top-left corner of the window.
Ui := [].{

	## The space between a Panel's edges and its children.
	Padding : { left : F32, right : F32, top : F32, bottom : F32 }

	## A distance from an AttachPoint.
	Offset : { x : F32, y : F32 }

	## A colour with linear channels from 0 to 1. Alpha is not premultiplied.
	Rgba : { r : F32, g : F32, b : F32, a : F32 }

	## How a Panel sizes along one axis. See `Vocabulary.Sizing`.
	Sizing : [Fit({ min : F32, max : F32 }), Grow({ min : F32, max : F32 }), Fixed(F32), Percent(F32)]

	## Where a Panel puts its children along one axis.
	Align : [Start, Center, End]

	## A point of a Panel, of its parent or of the window.
	AttachPoint : [LeftTop, LeftCenter, LeftBottom, CenterTop, CenterCenter, CenterBottom, RightTop, RightCenter, RightBottom]

	## An Image from a Pack and the part of it to show. Start from
	## `Image.default` in the platform. See `Vocabulary.Image`.
	Image : { id : U32, region : [Whole, Px({ x : U32, y : U32, w : U32, h : U32 })], tint : Rgba, filter : [Linear, Nearest] }

	## A line inside a Panel's edges that follows its `radius`. The host rounds
	## `width` to whole pixels, after the DPI scale. It takes no room in the
	## layout, so give the Panel a `pad` of at least the width. A `width` of 0
	## draws none.
	Border : { width : F32, color : Rgba }

	## The font of a Text. Each has the ASCII characters 32 to 126.
	##
	## - `AtkinsonHyperlegible`: the default.
	## - `JetBrainsMono`: every character has the same width.
	## - `SpaceGrotesk`: a medium weight, for the UI of a tool.
	TextFont : [AtkinsonHyperlegible, JetBrainsMono, SpaceGrotesk]

	## The layout and look of a Panel. Start from `default_panel`. See
	## `Vocabulary.PanelConfig`.
	PanelConfig : { id : U64, width : Sizing, height : Sizing, pad : Padding, gap : F32, direction : [Row, Col], child_align : { x : Align, y : Align }, background : Rgba, radius : F32, border : Border, overflow : [Visible, Clip, Scroll(Offset)], floating : [NoFloat, Float({ to : [Window, Parent], attach : AttachPoint, on : AttachPoint, offset : Offset })], image : [NoImage, Show(Image, [Stretch, Fit]), SmallScene(U64)] }

	## One string at a size and a colour. Start from `label` or `text_in`.
	## `size` is the height of a line in every font. See `Vocabulary.Text`.
	Text : { str : Str, size : F32, color : Rgba, wrap : [Words, None], font : TextFont }

	## One font of a UI theme, with the height in pixels of a line of each kind
	## of text. A font has its own heights, because two faces can look unequal
	## at the same height.
	ThemeFont : { face : TextFont, small : F32, body : F32, title : F32 }

	## A UI theme: the colours, sizes and fonts of an interface, each named by
	## its role. Every widget takes one. Start from `dark` or `light` and
	## change what you need, such as `{ ..Ui.dark, accent: Ui.srgb(0x4da3ff) }`.
	##
	## - `window`: the window behind every Panel.
	## - `surface`: a bar, a card, a menu, the body of an Accordion and a Scroll
	##   Panel.
	## - `field`: the box of a value inside a card.
	## - `button`: a button at rest. `hover` is a button under the pointer or
	##   one that is open, `pressed` one that is held down and `focus` one that
	##   the keys act on.
	## - `text`: every label. `quiet_text` is the text of a row that takes no
	##   click. `detail_text` is a caption or a secondary value.
	## - `accent`: the fill of the active item. `on_accent` is the text on it,
	##   and `detail_on_accent` the detail text on it.
	## - `error` and `success`: what went wrong and what went well.
	## - `border`: the line around a card and a field, and the colour of a
	##   scrollbar's thumb.
	## - `radius` and `pad`: the corners of a card, a button and a field, and
	##   the space inside them.
	## - `gap`: the space between the `items` of a list, and between the
	##   `parts` of one thing, such as a caption and its field.
	## - `fonts`: `text` for labels, and `code` for numbers, paths and ids.
	Theme : {
		window : Rgba,
		surface : Rgba,
		field : Rgba,
		button : Rgba,
		hover : Rgba,
		pressed : Rgba,
		focus : Rgba,
		text : Rgba,
		quiet_text : Rgba,
		detail_text : Rgba,
		accent : Rgba,
		on_accent : Rgba,
		detail_on_accent : Rgba,
		error : Rgba,
		success : Rgba,
		border : Border,
		radius : { card : F32, button : F32, field : F32 },
		pad : { card : Padding, button : Padding, field : Padding },
		gap : { items : F32, parts : F32 },
		fonts : { text : ThemeFont, code : ThemeFont },
	}

	## The stock dark UI theme: light text on near-black surfaces and an amber
	## accent.
	dark : Theme
	dark = {
		window: srgb(0x07080a),
		surface: srgb(0x16181d),
		field: srgb(0x101114),
		button: srgb(0x20232a),
		hover: srgb(0x2a2d35),
		pressed: srgb(0x383c47),
		focus: srgb(0x4a3510),
		text: srgb(0xeceef2),
		quiet_text: srgb(0xc9cdd6),
		detail_text: srgb(0xa3a9b6),
		accent: srgb(0xf5a524),
		on_accent: srgb(0x17130a),
		detail_on_accent: srgb(0x3d2c06),
		error: srgb(0xff7a6b),
		success: srgb(0xb6e36a),
		border: { width: 1.0, color: srgb(0x383c47) },
		radius: { card: 14.0, button: 10.0, field: 8.0 },
		pad: {
			card: pad_all(16.0),
			button: { left: 12.0, right: 12.0, top: 7.0, bottom: 8.0 },
			field: { left: 8.0, right: 8.0, top: 6.0, bottom: 6.0 },
		},
		gap: { items: 2.0, parts: 6.0 },
		fonts: {
			text: { face: SpaceGrotesk, small: 14.0, body: 17.0, title: 26.0 },
			code: { face: JetBrainsMono, small: 15.0, body: 17.0, title: 26.0 },
		},
	}

	## The stock light UI theme: dark text on white surfaces and a blue accent.
	## Only its colours differ from `dark`.
	light : Theme
	light = {
		..dark,
		window: srgb(0xd5d9e0),
		surface: srgb(0xffffff),
		field: srgb(0xf0f2f5),
		button: srgb(0xe9ecf1),
		hover: srgb(0xdde1e9),
		pressed: srgb(0xc9cfda),
		focus: srgb(0xf6dfb2),
		text: srgb(0x1a1d23),
		quiet_text: srgb(0x3b414c),
		detail_text: srgb(0x525966),
		accent: srgb(0x1f3fd0),
		on_accent: srgb(0xffffff),
		detail_on_accent: srgb(0xe3e8ff),
		error: srgb(0xb3261e),
		success: srgb(0x2f6b12),
		border: { ..dark.border, color: srgb(0xbcc3ce) },
	}

	## The colour of a design's sRGB hex value, such as `Ui.srgb(0xf5a524)`.
	## It is opaque. The channels of an `Rgba` are linear, so `0xbc` gives
	## about 0.5.
	srgb : U32 -> Rgba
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

	## The WCAG contrast of two opaque colours, from 1 to 21. Text needs 4.5 on
	## its background, and a mark needs 3. Test your own UI theme with it.
	contrast : Rgba, Rgba -> F32
	contrast = |a, b| {
		luminance = |{ r, g, b: blue, .. }| 0.2126 * r + 0.7152 * g + 0.0722 * blue + 0.05
		F32.max(luminance(a), luminance(b)) / F32.min(luminance(a), luminance(b))
	}

	## A UI tree that a package can build. It has the shape of the
	## Vocabulary's `Element`, which only the platform and the game can name.
	## The widget modules return a Node. Turn it into an Element in your game
	## with `build`, once, where the Node goes into `Scene.ui`.
	Node := [Panel(PanelConfig, List(Node)), Text(Text)].{

		## Two Nodes are equal when their tags, configs, Texts and children are
		## equal. A nominal type gets no `==` of its own.
		is_eq : Node, Node -> Bool
		is_eq = |a, b|
			match (a, b) {
				(Panel(config_a, children_a), Panel(config_b, children_b)) => config_a == config_b and children_a == children_b
				(Text(text_a), Text(text_b)) => text_a == text_b
				_ => Bool.False
			}

		## Rebuilds the tree with your own constructors, children first. Give
		## it the Element tags to get an Element:
		## `node.build({ panel: |config, children| Panel(config, children), text: |text| Text(text) })`.
		build : Node, { panel : PanelConfig, List(el) -> el, text : Text -> el } -> el
		build = |node, { panel: make_panel, text: make_text }|
			match node {
				Panel(config, children) => make_panel(config, children.map(|child| child.build({ panel: make_panel, text: make_text })))
				Text(str) => make_text(str)
			}
	}

	## Fills the free space of the parent, with no limits.
	grow : Sizing
	grow = Grow({ min: 0.0, max: 0.0 })

	## One line of `str` in a font of the UI theme, that does not wrap, such as
	## `Ui.text_in(theme.fonts.code, { str: "0.5", size: Small, color: theme.detail_text })`.
	text_in : ThemeFont, { str : Str, size : [Small, Body, Title], color : Rgba } -> Text
	text_in = |font, { str, size, color }| {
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

	## Clay's defaults: not tagged, fits its children, no padding, no gap, a
	## `Row`, children at the start, no background, square corners, no border,
	## children drawn past the edges, not floating and no Image.
	default_panel : PanelConfig
	default_panel = {
		id: 0,
		width: Fit({ min: 0.0, max: 0.0 }),
		height: Fit({ min: 0.0, max: 0.0 }),
		pad: { left: 0.0, right: 0.0, top: 0.0, bottom: 0.0 },
		gap: 0.0,
		direction: Row,
		child_align: { x: Start, y: Start },
		background: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 },
		radius: 0.0,
		border: { width: 0.0, color: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 } },
		overflow: Visible,
		floating: NoFloat,
		image: NoImage,
	}

	## A Text that shows `str` in Atkinson Hyperlegible, 24 pixels high, opaque
	## white, and breaks lines between words.
	label : Str -> Text
	label = |str| { str, size: 24.0, color: { r: 1.0, g: 1.0, b: 1.0, a: 1.0 }, wrap: Words, font: AtkinsonHyperlegible }

	## A `default_panel` that floats to the window. It puts its own `attach` point
	## on the window's, then moves by `offset`. It ignores its parent's layout.
	float_at : AttachPoint, Offset -> PanelConfig
	float_at = |attach, offset| { ..default_panel, floating: Float({ to: Window, attach, on: attach, offset }) }

	## A `float_at` Panel for a HUD: 8 pixels of padding, a black background at
	## half alpha and corners with a radius of 8.
	panel : AttachPoint, Offset -> PanelConfig
	panel = |attach, offset| { ..float_at(attach, offset), pad: pad_all(8.0), background: { r: 0.0, g: 0.0, b: 0.0, a: 0.5 }, radius: 8.0 }

	## The same padding on all four sides.
	pad_all : F32 -> Padding
	pad_all = |n| { left: n, right: n, top: n, bottom: n }

	## The size of one line of `text` at `size` in the default font, in logical
	## pixels, as the host measures it. `measure_text` takes any font. A newline measures as `?`, so use `wrap` for more than one
	## line. The host rounds `size` times the DPI scale to whole pixels, so a
	## fractional size, or a whole size at a fractional DPI scale, can drift
	## from the drawn text by a fraction of a pixel per character. Use
	## whole-pixel sizes.
	measure : Str, F32 -> { width : F32, height : F32 }
	measure = |text, size| measure_text({ ..label(text), size })

	## `measure` for the `str`, the `size` and the `font` of a Text.
	measure_text : Text -> { width : F32, height : F32 }
	measure_text = |{ str, size, font, .. }| {
		face = Font.face(font)
		scale = size / Font.bake_size
		{ width: Pen.width(face, str.to_utf8()) * scale, height: face.line_height * scale }
	}

	## Cuts one line of `text` to `width` at `size` in the default font and ends
	## it with `...`. `fit_text` takes any font. A
	## string that fits comes back unchanged. The cut never leaves a space
	## before the `...`. With no room for `...`, it gives `""`. Use a
	## whole-pixel `size` and leave a few pixels of margin in `width`, because
	## the host rounds `size` times the DPI scale.
	##
	## For example, a HUD line in a 420 pixel Panel:
	## `Text({ ..Ui.label(Ui.fit(line, { size: 18.0, width: 416.0 })), size: 18.0, wrap: None })`
	fit : Str, { size : F32, width : F32 } -> Str
	fit = |text, { size, width }| fit_text({ ..label(text), size }, width).str

	## `fit` for a Text of any font. It cuts the `str` and keeps the rest.
	##
	## For example, `Text(Ui.fit_text({ ..Ui.label(path), font: JetBrainsMono, size: 16.0, wrap: None }, 240.0))`
	fit_text : Text, F32 -> Text
	fit_text = |text, width| { ..text, str: fit_str(text, width) }

	## `fit_text`, but it cuts the start of the `str` and puts the `...` there.
	## Use it for a path, whose end says the most:
	## `Text(Ui.fit_text_start(Ui.text_in(theme.fonts.code, { str: path, size: Small, color: theme.detail_text }), 240.0))`
	fit_text_start : Text, F32 -> Text
	fit_text_start = |text, width| { ..text, str: fit_str_start(text, width) }

	## The lines that the host draws for a `Words` Text of `text` at `size` in
	## the default font, in a Panel whose room for the text is `width`: the
	## Panel width minus its padding. The host breaks lines at spaces and
	## newlines with Clay's rule. A word wider than `width` takes a line of its
	## own, and the other lines then wrap at that word's width. A line can end
	## with a space, as Clay draws it. `wrap_text` takes any font.
	wrap : Str, { size : F32, width : F32 } -> List(Str)
	wrap = |text, { size, width }| wrap_text({ ..label(text), size }, width)

	## `wrap` for a Text of any font. It reads the Text as `Words`.
	wrap_text : Text, F32 -> List(Str)
	wrap_text = |text, width| wrap_lines(text, width)
}

fit_str : Ui.Text, F32 -> Str
fit_str = |{ str: text, size, font, .. }, width| {
	face = Font.face(font)
	scale = size / Font.bake_size
	bytes = text.to_utf8()
	if Pen.width(face, bytes) * scale <= width {
		return text
	}
	# The pen before byte i has walked the whole prefix of i bytes, so three
	# dots from it sum the same floats as measure("${prefix}...", size).
	var $pen = Pen.start(face)
	var $kept = NoRoom
	var $index = 0
	var $prefix_end = Empty
	for byte in bytes {
		if !Pen.is_inside(byte) and $prefix_end != Space {
			dotted = $pen.byte('.').byte('.').byte('.')
			if dotted.x() * scale <= width {
				$kept = Prefix($index)
			}
		}
		$pen = $pen.byte(byte)
		$index = $index + 1
		$prefix_end = if (byte == ' ') Space else Other
	}
	match $kept {
		NoRoom => ""
		Prefix(len) =>
			match Str.from_utf8(bytes.sublist({ start: 0, len })) {
				Ok(prefix) => "${prefix}..."
				Err(_) => crash "Ui.fit: a cut at a character start is valid UTF-8"
			}
	}
}

# The rest of the line after byte i is the whole line less the pen before it, so
# one walk finds the cut.
fit_str_start : Ui.Text, F32 -> Str
fit_str_start = |{ str: text, size, font, .. }, width| {
	face = Font.face(font)
	room = width / (size / Font.bake_size)
	bytes = text.to_utf8()
	full = Pen.width(face, bytes)
	if full <= room {
		return text
	}
	dots = ['.', '.', '.'].fold(Pen.start(face), Pen.byte)
	if dots.x() > room {
		return ""
	}
	{ kept, .. } = bytes.fold_with_index_until(
		{ pen: Pen.start(face), kept: bytes.len() },
		|{ pen, kept: last }, byte, index| {
			rest = dots.kerned(byte).x() + full - pen.kerned(byte).x()
			if !Pen.is_inside(byte) and byte != ' ' and rest <= room {
				Break({ pen, kept: index })
			} else {
				Continue({ pen: pen.byte(byte), kept: last })
			}
		},
	)
	match Str.from_utf8(bytes.drop_first(kept)) {
		Ok(end) => "...${end}"
		Err(_) => crash "Ui.fit_text_start: a cut at a character start is valid UTF-8"
	}
}

wrap_lines : Ui.Text, F32 -> List(Str)
wrap_lines = |{ str: text, size, font, .. }, width| {
	bytes = text.to_utf8()
	{ pieces, min_width, preferred } = split_pieces({ face: Font.face(font), bytes, scale: size / Font.bake_size })
	# Clay shrinks a Text in a narrow parent, but not below its widest word,
	# and not at all when the overflow is within its epsilon of 0.01.
	overflow = width - preferred
	box = if (overflow < -0.01) F32.max(min_width, preferred + overflow) else preferred
	if preferred <= box and !text.contains("\n") {
		return [text]
	}
	var $lines = []
	var $line_width = 0.0
	var $line_len = 0
	var $line_start = 0
	for piece in pieces {
		match piece {
			Break({ start }) => {
				$lines = $lines.append(line_text(bytes, { start: $line_start, len: $line_len }, Trimmed))
				$line_width = 0.0
				$line_len = 0
				$line_start = start
			}
			Word(word) => {
				if $line_len > 0 and $line_width + word.width > box {
					$lines = $lines.append(line_text(bytes, { start: $line_start, len: $line_len }, Trimmed))
					$line_width = 0.0
					$line_len = 0
					$line_start = word.start
				}
				if $line_len == 0 and word.width > box {
					$lines = $lines.append(line_text(bytes, { start: word.start, len: word.len }, Whole))
					$line_start = word.start + word.len
				} else {
					$line_width = $line_width + word.width
					$line_len = $line_len + word.len
				}
			}
		}
	}
	if $line_len > 0 {
		$lines = $lines.append(line_text(bytes, { start: $line_start, len: $line_len }, Whole))
	}
	$lines
}

# A Word holds its trailing space, if it has one. A Break is a newline, and
# start is the byte after it.
Piece : [Word({ start : U64, len : U64, width : F32 }), Break({ start : U64 })]

# Splits the text into Clay's measured words (clay.h, Clay__MeasureTextCached).
# Each word is measured alone, then the space is added, in Clay's float order.
split_pieces : { face : Font.Face, bytes : List(U8), scale : F32 } -> { pieces : List(Piece), min_width : F32, preferred : F32 }
split_pieces = |{ face, bytes, scale }| {
	space = Pen.width(face, [' ']) * scale
	var $pieces = []
	var $start = 0
	var $index = 0
	var $line = 0.0
	var $preferred = 0.0
	var $min_width = 0.0
	for byte in bytes {
		if byte == ' ' or byte == '\n' {
			len = $index - $start
			width = if (len > 0) Pen.width(face, bytes.sublist({ start: $start, len })) * scale else 0.0
			$min_width = F32.max(width, $min_width)
			if byte == ' ' {
				$pieces = $pieces.append(Word({ start: $start, len: len + 1, width: width + space }))
				$line = $line + (width + space)
			} else {
				if len > 0 {
					$pieces = $pieces.append(Word({ start: $start, len, width }))
				}
				$pieces = $pieces.append(Break({ start: $index + 1 }))
				$line = $line + width
				$preferred = F32.max($line, $preferred)
				$line = 0.0
			}
			$start = $index + 1
		}
		$index = $index + 1
	}
	len = $index - $start
	if len > 0 {
		width = Pen.width(face, bytes.sublist({ start: $start, len })) * scale
		$pieces = $pieces.append(Word({ start: $start, len, width }))
		$line = $line + width
		$min_width = F32.max(width, $min_width)
	}
	{ pieces: $pieces, min_width: $min_width, preferred: F32.max($line, $preferred) }
}

# Trimmed drops one last space, as Clay does when a line ends at a wrap or a
# newline. An empty line stays empty where Clay would give a length of -1.
line_text : List(U8), { start : U64, len : U64 }, [Trimmed, Whole] -> Str
line_text = |bytes, { start, len }, trim| {
	kept = match trim {
		Trimmed if len > 0 and bytes.get(start + len - 1) == Ok(' ') => len - 1
		_ => len
	}
	match Str.from_utf8(bytes.sublist({ start, len: kept })) {
		Ok(line) => line
		Err(_) => crash "Ui.wrap: a cut at a space or a newline is valid UTF-8"
	}
}

expect Ui.label("Keys") == { str: "Keys", size: 24.0, color: { r: 1.0, g: 1.0, b: 1.0, a: 1.0 }, wrap: Words, font: AtkinsonHyperlegible }

expect Ui.default_panel.id == 0 and Ui.default_panel.overflow == Visible and Ui.default_panel.image == NoImage

expect Ui.float_at(RightBottom, { x: 16.0, y: 8.0 }) == { ..Ui.default_panel, floating: Float({ to: Window, attach: RightBottom, on: RightBottom, offset: { x: 16.0, y: 8.0 } }) }

expect Ui.panel(LeftTop, { x: 16.0, y: 16.0 }) == {
	id: 0,
	width: Fit({ min: 0.0, max: 0.0 }),
	height: Fit({ min: 0.0, max: 0.0 }),
	pad: { left: 8.0, right: 8.0, top: 8.0, bottom: 8.0 },
	gap: 0.0,
	direction: Row,
	child_align: { x: Start, y: Start },
	background: { r: 0.0, g: 0.0, b: 0.0, a: 0.5 },
	radius: 8.0,
	border: { width: 0.0, color: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 } },
	overflow: Visible,
	floating: Float({ to: Window, attach: LeftTop, on: LeftTop, offset: { x: 16.0, y: 16.0 } }),
	image: NoImage,
}

expect Ui.pad_all(4.0) == { left: 4.0, right: 4.0, top: 4.0, bottom: 4.0 }

## text_in takes the face and the size of the line from the font of the UI theme.
expect {
	{ code, .. } = Ui.dark.fonts
	sizes = [Small, Body, Title].map(|size| Ui.text_in(code, { str: "0.5", size, color: Ui.dark.accent }).size)
	(sizes, Ui.text_in(code, { str: "0.5", size: Body, color: Ui.dark.accent })) == ([15.0, 17.0, 26.0], { str: "0.5", size: 17.0, color: Ui.dark.accent, wrap: None, font: JetBrainsMono })
}

## Mid grey 0xbc is half as bright as white. Black and white keep their ends.
expect {
	grey = Ui.srgb(0xbc00ff)
	(grey.r - 0.5).abs() < 0.005 and grey.g == 0.0 and grey.b == 1.0
}

## Black on white has the highest contrast, and the order does not matter.
expect {
	(black, white) = (Ui.srgb(0), Ui.srgb(0xffffff))
	Ui.contrast(black, white) == Ui.contrast(white, black) and (Ui.contrast(black, white) - 21.0).abs() < 0.01
}

## Text reads on every surface that it can lie on, in both stock UI themes.
expect {
	[Ui.dark, Ui.light].all(
		|theme| {
			surfaces = [theme.surface, theme.field, theme.button, theme.hover]
			texts = [theme.text, theme.quiet_text, theme.detail_text, theme.error, theme.success]
			texts.all(|text| surfaces.all(|surface| Ui.contrast(text, surface) >= 4.5))
				and [theme.pressed, theme.focus].all(|surface| Ui.contrast(theme.text, surface) >= 4.5)
				and [theme.on_accent, theme.detail_on_accent].all(|text| Ui.contrast(text, theme.accent) >= 4.5)
				and Ui.contrast(theme.accent, theme.surface) >= 3.0
		},
	)
}

## One glyph at the bake size measures its advance and one line height.
expect Ui.measure("A", 32.0) == { width: 16.154839, height: 32.0 }

## The width and the height scale with the size.
expect Ui.measure("A", 16.0) == { width: 16.154839 / 2.0, height: 16.0 }

## A kern pair moves the next glyph. A pair with no kern adds nothing.
expect {
	a : F32
	a = 16.154839
	av_kern : F32
	av_kern = -1.7290323
	Ui.measure("AV", 32.0).width == a + av_kern + 15.2 and Ui.measure("AB", 32.0).width == a + 15.974194
}

## A monospaced font gives every character one width: 600 of the 1320 units in a line.
expect {
	mono = |str| Ui.measure_text({ ..Ui.label(str), font: JetBrainsMono, size: 32.0 })
	mono("iiii") == mono("AVWA") and mono("i") == { width: 14.545454, height: 32.0 }
}

## fit_text cuts with the widths of its font and keeps the other fields.
expect {
	text = { ..Ui.label("Hello world"), font: JetBrainsMono, size: 16.0, wrap: None }
	Ui.fit_text(text, Ui.measure_text({ ..text, str: "Hello..." }).width) == { ..text, str: "Hello..." }
}

## An empty string is zero wide and one line high.
expect Ui.measure("", 32.0) == { width: 0.0, height: 32.0 }

## A character outside the font measures as a question mark.
expect {
	question = Ui.measure("?", 32.0)
	[Ui.measure("é", 32.0), Ui.measure("\t", 32.0), Ui.measure("\u(7f)", 32.0)] == [question, question, question]
		and Ui.measure("A€", 32.0) == Ui.measure("A?", 32.0)
}

## A string that fits comes back unchanged.
expect Ui.fit("Hello", { size: 18.0, width: 1000.0 }) == "Hello"

## A cut drops the space before the dots.
expect Ui.fit("Hello world", { size: 18.0, width: Ui.measure("Hello ...", 18.0).width }) == "Hello..."

## A width with room for the dots only gives the dots.
expect Ui.fit("Hello", { size: 18.0, width: Ui.measure("...", 18.0).width }) == "..."

## A width with no room for the dots gives an empty string.
expect Ui.fit("Hello", { size: 18.0, width: 1.0 }) == ""

## A cut keeps a character outside ASCII whole.
expect Ui.fit("héllo wörld", { size: 18.0, width: Ui.measure("h?llo...", 18.0).width }) == "héllo..."

## fit_text_start keeps as much of the end as the width holds, in the font of the text. No space follows the dots, and a character outside ASCII stays whole.
expect {
	code = |str| Ui.text_in(Ui.dark.fonts.code, { str, size: Small, color: Ui.dark.text })
	cut = |{ str, room }| Ui.fit_text_start(code(str), Ui.measure_text(code(room)).width + 0.1).str
	cases = [
		{ str: "/home/pip/games", room: "/home/pip/games" },
		{ str: "/home/pip/games", room: "...pip/games" },
		{ str: "/home/pip games", room: "... games" },
		{ str: "/home/h\u(e9)llo", room: "...h?llo" },
		{ str: "/home/h\u(e9)llo", room: "...?llo" },
		{ str: "/home/pip", room: "..." },
		{ str: "/home/pip", room: ".." },
	]
	cases.map(cut) == ["/home/pip/games", "...pip/games", "...games", "...héllo", "...éllo", "...", ""]
}

## A cut at the start fits its width in a font with kerns, and one more character would not.
expect {
	text = Ui.text_in(Ui.dark.fonts.text, { str: "/home/pip/games/AVATAR/To the Tower", size: Body, color: Ui.dark.text })
	width = |str| Ui.measure_text({ ..text, str }).width
	[60.0, 90.0, 120.0, 180.0].all(
		|room| {
			cut = Ui.fit_text_start(text, room).str
			kept = cut.drop_prefix("...")
			more = text.str.drop_suffix(kept).to_utf8().take_last(1)
			text.str.ends_with(kept) and width(cut) <= room + 0.01 and (more == [' '] or width("...${Str.from_utf8_lossy(more)}${kept}") > room)
		},
	)
}

## The Agent Town feed line fits the width it is cut to.
expect {
	summary = "04:41 owner.report owner-P2 if the reviewer finds a problem in the diff, fix it on branch phase3-hud-cut in a new commit"
	cut = Ui.fit(summary, { size: 18.0, width: 420.0 })
	cut.ends_with("...") and Ui.measure(cut, 18.0).width <= 420.0
}

## build rebuilds every Panel and Text of the tree, in order.
expect {
	tree : Ui.Node
	tree = Panel(Ui.default_panel, [Text(Ui.label("a")), Panel({ ..Ui.default_panel, id: 3 }, [Text(Ui.label("b"))])])
	tree.build({ panel: |config, children| "panel ${config.id.to_str()} [${Str.join_with(children, ", ")}]", text: |text| text.str }) == "panel 0 [a, panel 3 [b]]"
}

## An empty string is one empty line.
expect Ui.wrap("", { size: 20.0, width: 100.0 }) == [""]

## A string that fits is one line, trailing space included.
expect Ui.wrap("one two ", { size: 20.0, width: 1000.0 }) == ["one two "]

## A newline breaks the line, two newlines give an empty line, and a last newline adds none.
expect [Ui.wrap("a\n\nb", { size: 20.0, width: 1000.0 }), Ui.wrap("ab\n", { size: 20.0, width: 1000.0 })] == [["a", "", "b"], ["ab"]]

## A word wider than the box takes a line of its own, with its space, and the box widens to it.
expect Ui.wrap("aaa aaa", { size: 20.0, width: 1.0 }) == ["aaa ", "aaa"]

## A word in the middle of a line needs room for its trailing space.
expect Ui.wrap("aa aa aa", { size: 20.0, width: Ui.measure("aa aa", 20.0).width + 1.0 }) == ["aa", "aa aa"]

## A wide word before a newline gives an empty line where Clay gives length -1.
expect Ui.wrap("Wide \nx", { size: 20.0, width: 1.0 }) == ["Wide ", "", "x"]

## A second space between two words becomes a line that is empty after its space drops.
expect Ui.wrap("aa  aa", { size: 20.0, width: Ui.measure("aa", 20.0).width + 1.0 }) == ["aa ", "", "aa"]

## A text wider than the box by less than Clay's epsilon of 0.01 stays on one line.
expect {
	width = Ui.measure("one two", 20.0).width
	Ui.wrap("one two", { size: 20.0, width: width - 0.005 }) == ["one two"] and Ui.wrap("one two", { size: 20.0, width: width - 0.02 }) == ["one", "two"]
}
