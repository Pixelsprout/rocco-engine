import Focus
import Seam
import Ui
import Widget

## The hover and the press of the left button, for every button of one UI.
## Keep one Button in your Model and call `update` once per step. A button
## clicks when the left button goes up over the Panel it went down on. This is
## a UI button, not a button of a gamepad.
Button :: { hover : Widget.Target, press : [Up, Down(Widget.Target)] }.{

	## The place of a button in the UI, for `themed`.
	##
	## - `Flat`: no fill until the pointer or the focus is on it, for a button
	##   of a bar or a row of a list.
	## - `Raised`: filled with `theme.hover`, for a button on a card, the title
	##   of an open menu and the chosen tab.
	## - `Active`: filled with `theme.accent`, for the one that is on. It keeps
	##   the accent under the pointer.
	Look : [Flat, Raised, Active]

	## `theme` with buttons that have the corners of a field, for a tab, a menu
	## title or a button beside fields.
	field_corners : Ui.Theme -> Ui.Theme
	field_corners = |theme| { ..theme, radius: { ..theme.radius, button: theme.radius.field } }

	## No Panel under the pointer and the left button up.
	idle : Button
	idle = { hover: Nowhere, press: Up }

	## Reads the left button and the hit, and gives at most one `Pressed` and
	## one `Clicked`. The events name the innermost tagged Panel only, so one
	## click reaches one widget. A press over nothing, or a release over
	## another Panel, clicks nothing.
	update : Button, { input : Widget.Input(_, _), results : Widget.Results(_, _) } -> { buttons : Button, events : List(Widget.Event) }
	update = |buttons, { input, results }| {
		hit = Widget.hit(results)
		is_pressed = Seam.is_button_pressed(input, Left)
		press = if (is_pressed) Down(hit) else buttons.press
		pressed = if (is_pressed) [Pressed(hit)] else []
		if Seam.is_button_released(input, Left) {
			clicked = match (press, hit) {
				(Down(Over(down)), Over(up)) => if (down == up) [Clicked(up)] else []
				_ => []
			}
			{ buttons: { hover: hit, press: Up }, events: List.join([pressed, clicked]) }
		} else {
			{ buttons: { hover: hit, press }, events: pressed }
		}
	}

	## The Panel of the button `id`, padded by `theme.pad.button` with its
	## child centred on the y axis. The height fits the label. The background
	## is `theme.pressed` while the left button is held over it, `theme.hover`
	## while the pointer is over it, `theme.focus` while it has the focus, and
	## `theme.button` else. If `theme.focus` is the same colour as
	## `theme.button`, a border in `theme.text` shows the focus.
	panel : Button, { id : U64, width : Ui.Sizing, theme : Ui.Theme, focus : Focus } -> Ui.PanelConfig
	panel = |buttons, { id, width, theme, focus }| {
		is_hovered = buttons.hover == Over(id)
		background =
			if is_hovered and buttons.press == Down(Over(id)) {
				theme.pressed
			} else if is_hovered {
				theme.hover
			} else if focus.is_on(id) {
				theme.focus
			} else {
				theme.button
			}
		{
			..Ui.default_panel,
			id,
			width,
			pad: theme.pad.button,
			child_align: { x: Start, y: Center },
			radius: theme.radius.button,
			border: if (theme.focus == theme.button and focus.is_on(id)) { width: 2.0, color: theme.text } else Ui.default_panel.border,
			background,
		}
	}

	## The Panel of one thing in a list or a grid that has one chosen, such as a
	## card or a row. Tag the list with an id of its own and give that id the
	## focus, so the arrows can move the choice.
	##
	## - `Idle`: `panel` with no focus.
	## - `Chosen`: a border of 2 pixels in `theme.accent`, also under the pointer.
	## - `Focused`: `Chosen` while the list has the focus. `theme.focus` fills it.
	choice : Button, { id : U64, width : Ui.Sizing, theme : Ui.Theme, state : [Idle, Chosen, Focused] } -> Ui.PanelConfig
	choice = |buttons, { id, width, theme, state }| {
		config = buttons.panel({ id, width, theme, focus: Focus.none })
		border = { width: 2.0, color: theme.accent }
		match state {
			Idle => config
			Chosen => { ..config, border }
			Focused => { ..config, border, background: theme.focus }
		}
	}

	## The UI theme that draws a button with a `Look`. Give it to `panel` or
	## `view`: `buttons.view({ id, label, width, focus, theme: Button.themed(theme, Raised) })`.
	themed : Ui.Theme, Look -> Ui.Theme
	themed = |theme, look| match look {
		Flat => { ..theme, button: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 } }
		Raised => { ..theme, button: theme.hover }
		Active => { ..theme, button: theme.accent, hover: theme.accent, pressed: theme.accent, focus: theme.accent, text: theme.on_accent }
	}

	## A button of a bar: one label, 32 pixels high and as wide as the label
	## with the sides of `theme.pad.button`.
	tool : Button, { id : U64, label : Str, look : Look, theme : Ui.Theme, focus : Focus } -> Ui.Node
	tool = |buttons, { id, label, look, theme, focus }| {
		colors = themed(theme, look)
		config = buttons.panel({ id, width: Ui.default_panel.width, theme: colors, focus })
		Panel({ ..config, height: Fixed(32.0), pad: { ..config.pad, top: 0.0, bottom: 0.0 } }, [Widget.label(colors, label)])
	}

	## A small button on the right end of a field, such as `Clear`. Put it after
	## the field in one Panel, and give the field a `theme.pad.field.right` that
	## keeps its text away from the button.
	in_field : Button, { id : U64, label : Str, theme : Ui.Theme, focus : Focus } -> Ui.Node
	in_field = |buttons, { id, label, theme, focus }| {
		colors = themed(theme, Raised)
		Panel(
			{
				..buttons.panel({ id, width: Ui.default_panel.width, theme: colors, focus }),
				height: Fixed(22.0),
				radius: 5.0,
				pad: { left: 8.0, right: 8.0, top: 0.0, bottom: 0.0 },
				floating: Float({ to: Parent, attach: RightCenter, on: RightCenter, offset: { x: -4.0, y: 0.0 } }),
			},
			[Widget.label(colors, label)],
		)
	}

	## A square button of 32 pixels with an icon of 18. The icon takes the
	## colour of a label, so draw it in white. While its `id` is 0, before the
	## Pack has loaded, the button shows no icon.
	icon : Button, { id : U64, image : Ui.Image, look : Look, theme : Ui.Theme, focus : Focus } -> Ui.Node
	icon = |buttons, { id, image, look, theme, focus }| {
		colors = themed(theme, look)
		config = buttons.panel({ id, width: Fixed(32.0), theme: colors, focus })
		shown = if (image.id == 0) NoImage else Show({ ..image, tint: colors.text }, Stretch)
		Panel(
			{ ..config, height: Fixed(32.0), pad: Ui.default_panel.pad, child_align: { x: Center, y: Center } },
			[Panel({ ..Ui.default_panel, width: Fixed(18.0), height: Fixed(18.0), image: shown }, [])],
		)
	}

	## A button Panel that holds one label.
	view : Button, { id : U64, label : Str, width : Ui.Sizing, theme : Ui.Theme, focus : Focus } -> Ui.Node
	view = |buttons, { id, label, width, theme, focus }| Panel(buttons.panel({ id, width, theme, focus }), [Widget.label(theme, label)])

	## Two Buttons are equal when their states are equal.
	is_eq : _
}

left : { held : List(Seam.MouseButton), pressed : List(Seam.MouseButton), released : List(Seam.MouseButton) } -> Seam.TestInput
left = |{ held, pressed, released }| { ..Seam.input, pointer: { ..Seam.input.pointer, held: held.map(Seam.button_code), pressed: pressed.map(Seam.button_code), released: released.map(Seam.button_code) } }

over : List(U64) -> Seam.TestResults
over = |ids| { ..Seam.results, ui: { over: ids, scroll: [] } }

press = left({ held: [Left], pressed: [Left], released: [] })

release = left({ held: [], pressed: [], released: [Left] })

tap = left({ held: [], pressed: [Left], released: [Left] })

## A tap in one step over a Panel presses and clicks it.
expect Button.idle.update({ input: tap, results: over([7]) }).events == [Pressed(Over(7)), Clicked(7)]

## A press and a release over the same Panel click on the release.
expect {
	down = Button.idle.update({ input: press, results: over([7]) })
	up = down.buttons.update({ input: release, results: over([7]) })
	(down.events, up.events) == ([Pressed(Over(7))], [Clicked(7)])
}

## A release over another Panel clicks nothing.
expect Button.idle.update({ input: press, results: over([7]) }).buttons.update({ input: release, results: over([8]) }).events == []

## A press over nothing and a release over a Panel click nothing.
expect {
	down = Button.idle.update({ input: press, results: over([]) })
	(down.events, down.buttons.update({ input: release, results: over([7]) }).events) == ([Pressed(Nowhere)], [])
}

## Only the innermost tagged Panel gets the click.
expect Button.idle.update({ input: tap, results: over([11, 3]) }).events == [Pressed(Over(11)), Clicked(11)]

## The right button does nothing.
expect Button.idle.update({ input: left({ held: [Right], pressed: [Right], released: [] }), results: over([7]) }).events == []

## The background: pressed, then hover, then focus, then idle.
expect {
	held = Button.idle.update({ input: press, results: over([7]) }).buttons
	hovered = Button.idle.update({ input: Seam.input, results: over([7]) }).buttons
	backgrounds = [
		held.panel({ id: 7, width: Fixed(160.0), theme: Ui.dark, focus: Focus.none }),
		hovered.panel({ id: 7, width: Fixed(160.0), theme: Ui.dark, focus: Focus.on(7) }),
		Button.idle.panel({ id: 7, width: Fixed(160.0), theme: Ui.dark, focus: Focus.on(7) }),
		Button.idle.panel({ id: 7, width: Fixed(160.0), theme: Ui.dark, focus: Focus.none }),
	].map(|config| config.background)
	backgrounds == [Ui.dark.pressed, Ui.dark.hover, Ui.dark.focus, Ui.dark.button]
}

## The view is a tagged Panel that holds one label.
expect
	match Button.idle.view({ id: 7, label: "Add line", width: Fixed(160.0), theme: Ui.dark, focus: Focus.none }) {
		Panel(config, [Text(text)]) => (config.id, config.width, text.str) == (7, Fixed(160.0), "Add line")
		_ => Bool.False
	}

## Flat has no fill, Raised has the hover colour, and both react to the pointer. Active keeps the accent.
expect {
	held = Button.idle.update({ input: press, results: over([7]) }).buttons
	backgrounds = |look| [Button.idle, held].map(|buttons| buttons.panel({ id: 7, width: Ui.grow, theme: Button.themed(Ui.dark, look), focus: Focus.none }).background)
	{ accent, hover, pressed, .. } = Ui.dark
	[Flat, Raised, Active].map(backgrounds) == [[Ui.default_panel.background, pressed], [hover, pressed], [accent, accent]]
}

## The focus shows on every Look: as its colour, or as a border on the accent.
expect {
	focused = |look| {
		config = Button.idle.panel({ id: 7, width: Ui.grow, theme: Button.themed(Ui.dark, look), focus: Focus.on(7) })
		(config.background, config.border)
	}
	{ accent, focus, on_accent, .. } = Ui.dark
	plain = Ui.default_panel.border
	[Flat, Raised, Active].map(focused) == [(focus, plain), (focus, plain), (accent, { width: 2.0, color: on_accent })]
}

## A choice shows three states that differ also under the pointer, and the accent border reads on both fills.
expect {
	hovered = Button.idle.update({ input: Seam.input, results: over([7]) }).buttons
	looks = |theme| [Button.idle, hovered].map(
		|buttons| [Idle, Chosen, Focused].map(
			|state| {
				config = buttons.choice({ id: 7, width: Ui.grow, theme, state })
				(config.background, config.border.color)
			},
		),
	)
	{ accent, button, focus, hover, .. } = Ui.dark
	none = Ui.default_panel.border.color
	reads = [Ui.dark, Ui.light].all(|theme| Ui.contrast(theme.accent, theme.focus) >= 3.0 and Ui.contrast(theme.detail_text, theme.focus) >= 4.5)
	(looks(Ui.dark), reads) == ([[(button, none), (button, accent), (focus, accent)], [(hover, none), (hover, accent), (focus, accent)]], True)
}

## A tool is as wide as its label. The label of an active one is readable on the accent.
expect
	match Button.idle.tool({ id: 7, label: "Local", look: Active, theme: Ui.dark, focus: Focus.none }) {
		Panel(config, [Text(text)]) => (config.id, config.height, config.width, text.str, text.color) == (7, Fixed(32.0), Fit({ min: 0.0, max: 0.0 }), "Local", Ui.dark.on_accent)
		_ => Bool.False
	}

## The icon takes the colour of a label. It shows only once its Image has loaded.
expect {
	image : Ui.Image
	image = { id: 5, region: Whole, tint: Ui.dark.error, filter: Linear }
	shown = |id, look|
		match Button.idle.icon({ id: 7, image: { ..image, id }, look, theme: Ui.dark, focus: Focus.none }) {
			Panel(_, [Panel(child, [])]) => child.image
			_ => crash "the icon button has one child"
		}
	[shown(5, Flat), shown(5, Active), shown(0, Flat)] == [Show({ ..image, tint: Ui.dark.text }, Stretch), Show({ ..image, tint: Ui.dark.on_accent }, Stretch), NoImage]
}
