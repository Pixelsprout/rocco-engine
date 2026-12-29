import Seam
import Ui

## The types that the widget modules share: `Button`, `Focus`, `Dropdown`,
## `Accordion` and `Scroll`. A widget keeps its state in your Model, updates it
## from Input and QueryResults in `step`, and builds a `Ui.Node` in `view`.
## The engine has no widget.
Widget := [].{

	## The fields of `Vocabulary.Input` that the widgets read. Give `update`
	## the Input that `step` gets.
	Input(input, pointer) : { held : List(U16), pressed : List(U16), pointer : { x : F32, y : F32, held : List(U8), pressed : List(U8), released : List(U8), wheel : { dx : F32, dy : F32 }, ..pointer }, ..input }

	## The fields of `Vocabulary.QueryResults` that the widgets read. Give
	## `update` the QueryResults that `step` gets.
	Results(results, ui) : { ui : { over : List(U64), scroll : List({ id : U64, view : { width : F32, height : F32 }, content : { width : F32, height : F32 } }), ..ui }, ..results }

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
	label = |theme, str| Text({
		str,
		size: theme.fonts.text.body,
		color: theme.text,
		wrap: None,
		font: theme.fonts.text.face,
	})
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
