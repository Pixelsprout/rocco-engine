import ui.Button
import ui.Focus
import ui.TextField
import ui.Ui
import ui.Widget

## The field above a long list that shortens it. The Mod keeps the text, and the
## list follows each key.
Filter :: { field : TextField }.{

	## The Panel ids of the field and of the button that clears it.
	Ids : { field : U64, clear : U64 }

	## The fields of `Vocabulary.Input` and `Vocabulary.QueryResults` that the
	## field reads.
	Input(input, pointer) : { text : Str, pastes : List([Pasted(Str), TooLarge]), copies : List([Copied, Refused, TooLarge]), held : List(U16), pressed : List(U16), pointer : { x : F32, held : List(U8), released : List(U8), ..pointer }, ..input }
	Results(results, ui) : { ui : { corner : { x : F32, y : F32 }, ..ui }, ..results }

	new : Widget.System -> Filter
	new = |system| { field: TextField.new(system) }

	## The words of a filter. The case of a letter does not count.
	words : Str -> List(Str)
	words = |query| query.with_ascii_lowercased().split_on(" ").drop_if(Str.is_empty)

	## True if each word is somewhere in `text`.
	is_match : List(Str), Str -> Bool
	is_match = |wanted, text| {
		lower = text.with_ascii_lowercased()
		wanted.all(|word| lower.contains(word))
	}

	## True while the field has the edit. The keys of an undo should wait then.
	is_editing : Filter -> Bool
	is_editing = |{ field }| field.is_editing()

	## Ends the edit, before the Mod gives the field another text.
	cancel : Filter -> Filter
	cancel = |{ field }| { field: field.cancel() }

	## Gives the text after the keys of this step. The field with the focus
	## always has its edit open, so the Mod itself reads Enter and Escape. Send a
	## `Copy` for each text in `copies`.
	update : Filter, { ids : Ids, query : Str, width : F32, input : Input(_, _), results : Results(_, _), events : List(Widget.Event), focus : Focus, theme : Ui.Theme, dt : F32 } -> { filter : Filter, query : Str, focus : Focus, copies : List(Str) }
	update = |{ field }, { ids, query, width, input, results, events, focus, theme, dt }| {
		begun = if (focus.is_on(ids.field) and !field.is_editing()) [Clicked(ids.field)] else []
		box = box_of({ ids, query, width })
		written = field.update({
			input: { ..input, pressed: input.pressed.drop_if(|code| ends.contains(code)) },
			results,
			events: events.concat(begun),
			focus,
			fields: [box],
			is_finished: False,
			theme,
			dt,
		})
		text = match written.applied {
			Applied(applied) => applied.text
			Unchanged => written.text.current(box)
		}
		{ filter: { field: written.text }, query: text, focus: written.focus, copies: written.copies }
	}

	## The field, `width` pixels wide, with the button in it while it has a text.
	view : Filter, { ids : Ids, query : Str, width : F32, theme : Ui.Theme, buttons : Button, focus : Focus } -> Ui.Node
	view = |{ field }, { ids, query, width, theme, buttons, focus }| {
		box = box_of({ ids, query, width })
		{ left, right, .. } = theme.pad.field
		shown = if (field.is_editing()) box else { ..box, text: Ui.fit_text(Ui.text_in(theme.fonts.text, { str: query, size: Body, color: theme.text }), width - clear_width - left - right).str }
		input = field.view({ field: shown, buttons, focus, theme })
		clear = buttons.in_field({ id: ids.clear, label: "Clear", theme, focus })
		Panel(Ui.default_panel, if (query == "") [input] else [input, clear])
	}

	## Two Filters are equal when their states are equal.
	is_eq : _
}

box_of : { ids : Filter.Ids, query : Str, width : F32 } -> TextField.Field
box_of = |{ ids, query, width }| { id: ids.field, text: query, placeholder: "Filter", width }

# Enter, the Enter of the number pad and Escape, in the key codes of GLFW.
ends : List(U16)
ends = [257, 335, 256]

clear_width : F32
clear_width = 56.0

## Each word must be in the text, in any order and in any case.
expect {
	found = |query| Filter.is_match(Filter.words(query), "Props/Barrel_Apples Draw")
	["", "  ", "barrel", "DRAW apple", "barrel light", "barreldraw"].map(found) == [True, True, True, True, False, False]
}
