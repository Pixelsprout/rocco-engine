import Ui
import Widget

## A bordered Panel that lies over the Scene or a window, and the parts that
## go inside it. A Card keeps no state.
Card := [].{

	## The config of a Card: a column with `theme.pad.card`, a gap of 12, the
	## corners and the border of the UI theme, and a surface that the Scene
	## shows through a little. Change what you need, such as
	## `Panel({ ..Card.panel(theme), width: Fixed(300.0) }, children)`.
	panel : Ui.Theme -> Ui.PanelConfig
	panel = |theme| {
		..Ui.default_panel,
		direction: Col,
		pad: theme.pad.card,
		gap: 12.0,
		background: { ..theme.surface, a: 0.94 },
		radius: theme.radius.card,
		border: theme.border,
	}

	## A title with one line of details under it, and a dot between two details.
	heading : Ui.Theme, { title : Str, details : List(Str) } -> Ui.Node
	heading = |theme, { title, details: strs }| Widget.column(
		4.0,
		[Text(Ui.text_in(theme.fonts.text, { str: title, size: Title, color: theme.text })), details(theme, strs)],
	)

	## The line of details on its own, such as under a TextField that takes the
	## place of the title.
	details : Ui.Theme, List(Str) -> Ui.Node
	details = |theme, strs| {
		dot = Widget.block({ size: 3.0, radius: 1.5, color: theme.detail_text })
		parts = strs.map_with_index(
			|detail, index| {
				text = Text(Ui.text_in(theme.fonts.code, { str: detail, size: Small, color: theme.detail_text }))
				if (index == 0) [text] else [dot, text]
			},
		)
		Widget.row(6.0, parts.join())
	}

	## A caption in upper case with `children` under it, `gap` apart.
	section : { theme : Ui.Theme, title : Str, gap : F32 }, List(Ui.Node) -> Ui.Node
	section = |{ theme, title, gap }, children| Widget.column(gap, List.join([[caption(theme, title)], children]))

	## The caption of a section on its own.
	caption : Ui.Theme, Str -> Ui.Node
	caption = |theme, title| Text(Ui.text_in(theme.fonts.text, { str: title.with_ascii_uppercased(), size: Small, color: theme.detail_text }))

	## `node` with a line above it, to set a section apart from the one before.
	divided : Ui.Theme, Ui.Node -> Ui.Node
	divided = |theme, node| Widget.column(10.0, [rule(theme), node])

	## A line as wide as its parent, with the width and the colour of
	## `theme.border`.
	rule : Ui.Theme -> Ui.Node
	rule = |{ border, .. }| Panel({ ..Ui.default_panel, width: Ui.grow, height: Fixed(border.width), background: border.color }, [])
}

# The strings of a tree in order, with a dash for each Panel that has no children.
strings : Ui.Node -> List(Str)
strings = |node| node.build({ panel: |_, children| if (children.is_empty()) ["-"] else children.join(), text: |text| [text.str] })

## A Card takes its look from the UI theme and lets the Scene show through a little.
expect {
	config = Card.panel(Ui.light)
	(config.pad, config.radius, config.border, config.background) == (Ui.light.pad.card, 14.0, Ui.light.border, { ..Ui.light.surface, a: 0.94 })
}

## A heading puts a dot between two details and none before the first.
expect [["Group"], ["Group", "4 parts"]].map(|details| strings(Card.heading(Ui.dark, { title: "Lamp", details }))) == [["Lamp", "Group"], ["Lamp", "Group", "-", "4 parts"]]

## A divided section is a line, an upper case caption and the children.
expect strings(Card.divided(Ui.dark, Card.section({ theme: Ui.dark, title: "World Pose", gap: 4.0 }, [Widget.label(Ui.dark, "pos")]))) == ["-", "WORLD POSE", "pos"]
