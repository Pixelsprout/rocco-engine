import Seam
import Ui

## The types and the small Nodes that the widget modules share. A widget keeps
## its state in your Model, updates it from Input and QueryResults in `step`,
## and builds a `Ui.Node` in `view`. The engine has no widget.
Widget := [].{

	## The fields of `Vocabulary.Input` that the widgets read. Give `update`
	## the Input that `step` gets.
	Input(input, pointer) : { held : List(U16), pressed : List(U16), pointer : { x : F32, y : F32, held : List(U8), pressed : List(U8), released : List(U8), wheel : { dx : F32, dy : F32 }, ..pointer }, ..input }

	## The fields of `Vocabulary.QueryResults` that the widgets read. Give
	## `update` the QueryResults that `step` gets.
	Results(results, ui) : { ui : { over : List(U64), scroll : List({ id : U64, view : { width : F32, height : F32 }, content : { width : F32, height : F32 } }), ..ui }, ..results }

	## The person's system, as `Config.system` names it. It decides which keys a
	## text field and a `Shortcut` listen to.
	System : [MacOS, Windows, Other]

	## What a press lands on: the tagged Panel with that id, or no tagged Panel.
	Target : [Over(U64), Nowhere]

	## What the buttons and the keys did in one step. `Pressed` comes on the
	## step that the left button went down, with the hit. `Clicked` comes when
	## the left button goes up over the Panel it went down on, or when Enter or
	## Space acts on the focused id.
	Event : [Pressed(Target), Clicked(U64)]

	## The innermost tagged Panel under the pointer, the first id of
	## `ui.over`, or `Nowhere`.
	hit : Widget.Results(_, _) -> Target
	hit = |results| match results.ui.over {
		[id, ..] => Over(id)
		[] => Nowhere
	}

	## One line of `str` in the body size and the text colour of the UI theme.
	## It does not wrap.
	label : Ui.Theme, Str -> Ui.Node
	label = |theme, str| Text(Ui.text_in(theme.fonts.text, { str, size: Body, color: theme.text }))

	## A Panel that is as wide as its parent and puts its children side by
	## side, `gap` apart and centred on the y axis.
	row : F32, List(Ui.Node) -> Ui.Node
	row = |gap, children| Panel({ ..Ui.default_panel, width: Ui.grow, gap, child_align: { x: Start, y: Center } }, children)

	## A Panel that is as wide as its parent and puts its children under each
	## other, `gap` apart.
	column : F32, List(Ui.Node) -> Ui.Node
	column = |gap, children| Panel({ ..Ui.default_panel, direction: Col, width: Ui.grow, gap }, children)

	## A small filled square, such as the mark of a row. A `radius` of half the
	## `size` makes it a dot.
	block : { size : F32, radius : F32, color : Ui.Rgba } -> Ui.Node
	block = |{ size, radius, color }| Panel({ ..Ui.default_panel, width: Fixed(size), height: Fixed(size), radius, background: color }, [])
}

## The hit is the innermost tagged Panel under the pointer, the first id of over.
expect Widget.hit({ ..Seam.results, ui: { over: [11, 3], scroll: [] } }) == Over(11)

## No tagged Panel under the pointer is no hit.
expect Widget.hit(Seam.results) == Nowhere

## A label takes its font, its size and its colour from the UI theme.
expect {
	theme = { ..Ui.dark, text: Ui.srgb(0x102030), fonts: { ..Ui.dark.fonts, text: { ..Ui.dark.fonts.text, face: JetBrainsMono, body: 20.0 } } }
	Widget.label(theme, "Go") == Text({ str: "Go", size: 20.0, color: Ui.srgb(0x102030), wrap: None, font: JetBrainsMono })
}
