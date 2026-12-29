import Button
import Focus
import Seam
import TextLine
import Ui
import Widget

## A box with one line of text that the person can change. Keep one TextField
## in your Model for all the text fields of one UI, because at most one of them
## has the edit. The text stays in your Model: `update` says which field got a
## new one.
##
## The keys are the ones of the person's system: the arrows with Shift, Home,
## End, Backspace and Delete, whole words, select all, copy, cut and paste. An
## IME does not work yet.
TextField :: { line : TextLine }.{

	## One text. You give the `width` of the box in pixels, because the host
	## gives a game no Panel sizes. The box shows `placeholder` while the text is
	## empty, such as `"Search by name"`. Use `""` for none.
	Field : { id : U64, text : Str, placeholder : Str, width : F32 }

	## No field has the edit. Give it `Config.system`, so the field uses the
	## person's own keys: Cmd and Option on macOS, Ctrl on the other systems.
	new : Widget.System -> TextField
	new = |system| { line: TextLine.new(system) }

	## True while a field has the edit. Your own keys should wait then.
	is_editing : TextField -> Bool
	is_editing = |text| text.line.is_editing()

	## True while a field has an edit in which the person typed, pasted or
	## removed something.
	is_changed : TextField -> Bool
	is_changed = |text| text.line.is_changed()

	## The text in the box now: the one of its edit, or else `field.text`. Read it
	## after `update` to follow each key, as a search does. Keep it in your Model
	## as the text of the field, so the text stays when the edit ends.
	current : TextField, Field -> Str
	current = |{ line }, { id, text, .. }| line.current(id) ?? text

	## Ends the edit and applies nothing, as Escape does. Use it before `update`
	## for a reason of your own, such as the keys of an undo.
	cancel : TextField -> TextField
	cancel = |text| { line: text.line.cancel() }

	## Give it the events of `Button.update` and `Focus.update`, the focus of
	## `Focus.update`, and the fields that the last `view` drew. The focus order
	## holds the id of each field.
	##
	## A press on a field starts an edit with the caret at the pointer. A drag
	## selects, and a double click selects a word. Enter on the focused field and
	## a Tab onto one start an edit with all the text selected. Enter applies
	## the text and Escape drops it. Tab applies it and goes on. A press
	## elsewhere applies it too, and so does a focus that moved away. Set
	## `is_finished` to apply it for a reason of your own, such as the keys of a
	## save.
	##
	## `applied` holds the new text, which can be empty. It is `Unchanged` if
	## the person typed no other text. An edit ends when its field leaves
	## `fields`.
	##
	## Send a `Copy` Command for each text in `copies`. A cut removes its text
	## when `Input.copies` says that the clipboard has it.
	update : TextField, { input : TextLine.Input(_, _), results : TextLine.Results(_, _), events : List(Widget.Event), focus : Focus, fields : List(Field), is_finished : Bool, theme : Ui.Theme, dt : F32 } -> { text : TextField, focus : Focus, applied : [Applied({ id : U64, text : Str }), Unchanged], copies : List(Str) }
	update = |{ line }, { input, results, events, focus, fields, is_finished, theme, dt }| {
		next = line.update({ input, results, events, focus, fields: fields.map(|field| line_of(field, theme)), accepts: |_, _| True, is_finished, theme, dt })
		applied = match next.applied {
			Applied({ id, text, first }) if text != first => Applied({ id, text })
			_ => Unchanged
		}
		{ text: { line: next.line }, focus: next.focus, applied, copies: next.copies }
	}

	## The box of one field. The field with the edit has a border and a
	## selection in `theme.accent`. It shows the part of a long text that is
	## around the caret. A character that the font lacks draws as a small box,
	## and the text keeps it.
	view : TextField, { field : Field, buttons : Button, focus : Focus, theme : Ui.Theme } -> Ui.Node
	view = |{ line }, { field, buttons, focus, theme }| line.view({ field: line_of(field, theme), is_bad: |_| False, buttons, focus, theme })

	## Two TextFields are equal when their states are equal.
	is_eq : _
}

line_of : TextField.Field, Ui.Theme -> TextLine.Field
line_of = |{ id, text, placeholder, width }, theme| { id, text, placeholder, width, label: [], font: theme.fonts.text, press: PlacesCaret }

State : { text : TextField, focus : Focus, applied : List(Str), copies : List(Str), shown : Str }

Frame : { input : Seam.TestInput, events : List(Widget.Event), is_finished : Bool, dt : F32 }

quiet : Frame
quiet = { input: Seam.input, events: [], is_finished: False, dt: 0.01 }

# Field 1 starts at x 100 and its text at x 110, with the padding and the caret.
corner : { x : F32, y : F32 }
corner = { x: 100.0, y: 50.0 }

# The first field has `shown`, as the Model of a game keeps it.
fields_of : Str -> List(TextField.Field)
fields_of = |shown| [{ id: 1, text: shown, placeholder: "Name", width: 120.0 }, { id: 2, text: "Yard", placeholder: "", width: 120.0 }]

begin : Widget.System, Str -> State
begin = |system, shown| { text: TextField.new(system), focus: Focus.none, applied: [], copies: [], shown }

send : State, Frame -> State
send = |state, { input, events, is_finished, dt }| {
	keys = state.focus.update({ input, order: [1, 2, 9] })
	next = state.text.update({ input, results: { ui: { corner } }, events: events.concat(keys.events), focus: keys.focus, fields: fields_of(state.shown), is_finished, theme: Ui.dark, dt })
	(applied, shown) = match next.applied {
		Applied({ id: 1, text }) => (state.applied.append(text), text)
		Applied({ text, .. }) => (state.applied.append(text), state.shown)
		Unchanged => (state.applied, state.shown)
	}
	{ text: next.text, focus: next.focus, applied, copies: next.copies, shown }
}

# Tab onto the first field: all its text is selected.
open : Widget.System, Str -> State
open = |system, shown| press(begin(system, shown), [Tab])

type_text : State, Str -> State
type_text = |state, text| send(state, { ..quiet, input: { ..Seam.input, text } })

paste : State, List([Pasted(Str), TooLarge]) -> State
paste = |state, pastes| send(state, { ..quiet, input: { ..Seam.input, pastes } })

answer : State, List([Copied, Refused, TooLarge]) -> State
answer = |state, copies| send(state, { ..quiet, input: { ..Seam.input, copies } })

# One step for each key.
press : State, List(Seam.Key) -> State
press = |state, keys| press_with(state, { held: [], keys })

press_with : State, { held : List(Seam.Key), keys : List(Seam.Key) } -> State
press_with = |state, { held, keys }| keys.fold(
	state,
	|before, key| send(before, { ..quiet, input: { ..Seam.input, held: held.map(Seam.key_code), pressed: [Seam.key_code(key)] } }),
)

Mouse : { x : F32, held : List(U8), pressed : List(U8), released : List(U8) }

point : State, Mouse -> State
point = |state, { x, held, pressed, released }| {
	events = if (pressed.is_empty()) [] else [Pressed(Over(1))]
	send(state, { ..quiet, events, input: { ..Seam.input, pointer: { ..Seam.input.pointer, x, held, pressed, released } } })
}

down : State, F32 -> State
down = |state, x| point(state, { x, held: [0], pressed: [0], released: [] })

drag : State, F32 -> State
drag = |state, x| point(state, { x, held: [0], pressed: [], released: [] })

up : State, F32 -> State
up = |state, x| point(state, { x, held: [], pressed: [], released: [0] })

tap : State, F32 -> State
tap = |state, x| up(down(state, x), x)

wait : State, F32 -> State
wait = |state, dt| send(state, { ..quiet, dt })

look : State -> Str
look = |state| state.text.line.inspect()

# Where the text of the first field reaches after `str`.
end_of : Str -> F32
end_of = |str| 110.0 + Ui.measure_text(Ui.text_in(Ui.dark.fonts.text, { str, size: Body, color: Ui.dark.text })).width

## A Tab onto a field selects all its text, and the typed text takes its place. Enter applies it once and keeps the focus.
expect {
	opened = open(MacOS, "HouseA")
	done = press(type_text(opened, "Inn"), [Enter])
	(look(opened), look(type_text(opened, "Inn")), done.applied, look(done), done.focus) == ("1: [HouseA|", "1: Inn|", ["Inn"], "no edit", Focus.on(1))
}

## Typed text goes in at the caret, also outside ASCII. The arrows, Backspace and Delete act on a whole character.
expect {
	typed = type_text(open(Other, "x"), "a\u(e9)\u(4e2d)\u(1f600)b")
	seen = [typed, press(typed, [Left, Left]), press(typed, [Left, Backspace]), press(typed, [Left, Left, Left, Delete]), press(typed, [Left, Left, Left, Left, Right])]
	seen.map(look) == ["1: aé中😀b|", "1: aé中|😀b", "1: aé中|b", "1: aé|😀b", "1: aé|中😀b"]
}

## Left and Right without Shift go to the ends of a selection. Shift selects from the anchor.
expect {
	opened = open(Other, "Mill")
	selected = press_with(press(opened, [Left, Right]), { held: [LeftShift], keys: [Right, Right] })
	seen = [press(opened, [Left]), press(opened, [Right]), selected, press(selected, [Left]), press_with(selected, { held: [RightShift], keys: [Left, Left, Left] })]
	seen.map(look) == ["1: |Mill", "1: Mill|", "1: M[il|l", "1: M|ill", "1: |M[ill"]
}

## Home and End go to the ends, and Shift selects to them.
expect {
	middle = press(open(Other, "Mill"), [Left, Right, Right])
	[press(middle, [Home]), press(middle, [End]), press_with(middle, { held: [LeftShift], keys: [Home] }), press_with(middle, { held: [LeftShift], keys: [End] })].map(look) == ["1: |Mill", "1: Mill|", "1: |Mi[ll", "1: Mi[ll|"]
}

## Backspace and Delete remove a selection and nothing more.
expect {
	selected = press_with(press(open(Other, "Mill"), [Home]), { held: [LeftShift], keys: [Right, Right] })
	[press(selected, [Backspace]), press(selected, [Delete])].map(look) == ["1: |ll", "1: |ll"]
}

## Each system moves by words in its own way. Windows stops at the start of the next word, the others at the end of one.
expect {
	moves = |system, { held, keys }| {
		home = press(open(system, "The old, red inn"), [Home])
		look(press_with(home, { held: held, keys: keys }))
	}
	seen = [
		moves(MacOS, { held: [LeftAlt], keys: [Right, Right] }),
		moves(Other, { held: [LeftControl], keys: [Right, Right] }),
		moves(Windows, { held: [LeftControl], keys: [Right, Right] }),
		moves(Windows, { held: [RightControl], keys: [Right, Right, Left] }),
		moves(MacOS, { held: [LeftAlt, LeftShift], keys: [Right] }),
		moves(MacOS, { held: [LeftSuper], keys: [Right] }),
		moves(MacOS, { held: [LeftSuper, LeftShift], keys: [Right, Left, Right] }),
		moves(MacOS, { held: [LeftSuper], keys: [Right, Left] }),
	]
	seen == [
		"1: The old|, red inn",
		"1: The old|, red inn",
		"1: The old|, red inn",
		"1: The |old, red inn",
		"1: [The| old, red inn",
		"1: The old, red inn|",
		"1: [The old, red inn|",
		"1: |The old, red inn",
	]
}

## Word keys with Backspace and Delete remove a word. Cmd with Backspace removes to the start.
expect {
	at_end = |system| press(open(system, "The old inn"), [End])
	seen = [
		press_with(at_end(MacOS), { held: [LeftAlt], keys: [Backspace] }),
		press_with(at_end(Windows), { held: [LeftControl], keys: [Backspace, Backspace] }),
		press_with(at_end(MacOS), { held: [LeftSuper], keys: [Backspace] }),
		press_with(press(at_end(Other), [Home]), { held: [LeftControl], keys: [Delete] }),
	]
	seen.map(look) == ["1: The old |", "1: The |", "1: |", "1: | old inn"]
}

## Select all and copy need the keys of the person's own system.
expect {
	at_end = |system| press(open(system, "Mill"), [End])
	selected = |system, held| look(press_with(at_end(system), { held: held, keys: [A] }))
	copied = |system, held| press_with(open(system, "Mill"), { held: held, keys: [C] }).copies
	seen = [selected(MacOS, [LeftSuper]), selected(MacOS, [LeftControl]), selected(Windows, [LeftControl]), selected(Other, [RightControl]), selected(Other, [LeftSuper])]
	copies = [copied(MacOS, [RightSuper]), copied(MacOS, [LeftControl]), copied(Windows, [LeftControl])]
	(seen, copies) == (["1: [Mill|", "1: Mill|", "1: [Mill|", "1: [Mill|", "1: Mill|"], [["Mill"], [], ["Mill"]])
}

## AltGr is Ctrl and Alt on Windows, so it types its character and starts no shortcut.
expect {
	altgr = [LeftControl, RightAlt]
	selected = press_with(open(Windows, "Mill"), { held: altgr, keys: [C, X] })
	typed = send(selected, { ..quiet, input: { ..Seam.input, text: "\u(105)", held: altgr.map(Seam.key_code), pressed: [Seam.key_code(A)] } })
	(selected.copies, look(answer(selected, [Copied])), look(typed)) == ([], "1: [Mill|", "1: ą|")
}

## A copy works when its modifier goes up in the step of the C. One step later it does not.
expect {
	held = send(open(MacOS, "Mill"), { ..quiet, input: { ..Seam.input, held: [Seam.key_code(LeftSuper)] } })
	[press(held, [C]), press(wait(held, 0.01), [C])].map(|state| state.copies) == [["Mill"], []]
}

## A copy with no selection sends nothing.
expect press_with(press(open(MacOS, "Mill"), [End]), { held: [LeftSuper], keys: [C, X] }).copies == []

## A cut keeps its text until the clipboard has it, so a refused cut loses nothing.
expect {
	cut = press_with(open(Windows, "Mill"), { held: [LeftControl], keys: [X] })
	seen = [cut, answer(cut, [Copied]), answer(cut, [Refused]), answer(cut, [TooLarge]), answer(answer(cut, [Refused]), [Copied])]
	(cut.copies, seen.map(look)) == (["Mill"], ["1: [Mill|", "1: |", "1: [Mill|", "1: [Mill|", "1: [Mill|"])
}

## Text typed in the step of the answer goes in after the cut.
expect {
	cut = press_with(open(Windows, "Mill"), { held: [LeftControl], keys: [X] })
	look(send(cut, { ..quiet, input: { ..Seam.input, text: "I", copies: [Copied] } })) == "1: I|"
}

## The result of a plain copy removes nothing.
expect look(answer(press_with(open(Windows, "Mill"), { held: [LeftControl], keys: [C] }), [Copied])) == "1: [Mill|"

## A paste takes the place of the selection. Its line breaks and tabs become spaces, and other control characters go.
expect {
	opened = open(MacOS, "Mill")
	pasted = |text| look(paste(opened, [Pasted(text)]))
	seen = [pasted("Old\nInn"), pasted("a\r\nb\rc\td\u(2028)e\u(85)f"), pasted("a\u(1b)b\u(7f)c"), pasted("")]
	(seen, look(paste(opened, [Pasted("a"), TooLarge, Pasted("b")]))) == (["1: Old Inn|", "1: a b c d e f|", "1: abc|", "1: [Mill|"], "1: ab|")
}

## A press puts the caret at the nearest character, and typing goes in there.
expect {
	near = |x| look(tap(begin(Other, "HouseA"), x))
	placed = type_text(tap(begin(Other, "HouseA"), end_of("House")), " ")
	([near(0.0), near(end_of("Ho") - 1.0), near(end_of("Ho") + 1.0), near(219.0)], look(placed)) == (["1: |HouseA", "1: Ho|useA", "1: Ho|useA", "1: HouseA|"], "1: House |A")
}

## A drag selects from the press to the pointer, both ways. The selection stays after the release, also when the pointer moves on.
expect {
	held = down(begin(Other, "HouseA"), end_of("Hou"))
	right = drag(held, end_of("House"))
	left = drag(held, end_of("H"))
	moved = point(up(right, end_of("House")), { x: end_of("H"), held: [], pressed: [], released: [] })
	[held, right, left, moved].map(look) == ["1: Hou|seA", "1: Hou[se|A", "1: H|ou[seA", "1: Hou[se|A"]
}

## A press and a release in one step are a tap. The next step drags nothing, also when a new press is held elsewhere.
expect {
	tapped = point(begin(Other, "HouseA"), { x: end_of("H"), held: [], pressed: [0], released: [0] })
	[tapped, drag(tapped, end_of("House")), up(tapped, end_of("House"))].map(look) == ["1: H|ouseA", "1: H|ouseA", "1: H|ouseA"]
}

## Shift with a press selects from the anchor.
expect {
	first = wait(tap(begin(Other, "HouseA"), end_of("H")), 1.0)
	shifted = send(first, { ..quiet, events: [Pressed(Over(1))], input: { ..Seam.input, held: [Seam.key_code(LeftShift)], pointer: { ..Seam.input.pointer, x: end_of("Hous"), pressed: [0], held: [0] } } })
	look(shifted) == "1: H[ous|eA"
}

## A double click selects a word. Two slow clicks, or two far ones, do not.
expect {
	first = tap(begin(Other, "The old-inn"), end_of("The ol"))
	word = tap(first, end_of("The ol") + 1.0)
	slow = tap(wait(first, 0.5), end_of("The ol"))
	far = tap(first, end_of("The") - 1.0)
	mark = |at| look(tap(tap(begin(Other, "The old-inn"), at), at))
	([word, slow, far].map(look), mark(end_of("The old") + 2.0), mark(end_of("The old-in"))) == (["1: The [old|-inn", "1: The ol|d-inn", "1: The| old-inn"], "1: The old[-|inn", "1: The old-[inn|")
}

## Escape drops the text. Tab applies it and opens the next field. A press elsewhere applies it.
expect {
	typed = type_text(open(Other, "HouseA"), "Inn")
	dropped = press(typed, [Escape])
	next = press(typed, [Tab])
	away = send(typed, { ..quiet, events: [Pressed(Nowhere)] })
	seen = [dropped, next, away].map(|state| (state.applied, look(state)))
	seen == [([], "no edit"), (["Inn"], "2: [Yard|"), (["Inn"], "no edit")]
}

## The app can finish an edit. The characters and the paste of the same step count.
expect {
	saved = send(open(Other, "HouseA"), { ..quiet, is_finished: True, input: { ..Seam.input, text: "The ", pastes: [Pasted("Inn")] } })
	(saved.applied, look(saved)) == (["The Inn"], "no edit")
}

## An edit that ends before the clipboard answers keeps the text of its cut.
expect {
	cut = press_with(open(Windows, "Mill"), { held: [LeftControl], keys: [X] })
	done = answer(press(cut, [Enter]), [Copied])
	(done.applied, done.shown) == ([], "Mill")
}

## An empty text applies. The same text does not.
expect {
	opened = open(Other, "Mill")
	(press(opened, [Backspace, Enter]).applied, press(type_text(opened, "Mill"), [Enter]).applied) == ([""], [])
}

## A Space goes into the text and does not end the edit.
expect look(send(press(open(Other, "Mill"), [End]), { ..quiet, input: { ..Seam.input, text: " ", pressed: [Seam.key_code(Space)] } })) == "1: Mill |"

# The strings of the first field. The caret is a bar, a selection has square
# brackets, and a character that the font lacks is a star.
Drawn : { text : Str, width : F32, border : Ui.Rgba }

drawn : State, Ui.Theme -> Drawn
drawn = |state, theme| {
	field = fields_of(state.shown).first() ?? crash "drawn: there is a field"
	match state.text.view({ field, buttons: Button.idle, focus: state.focus, theme }) {
		Panel(config, [Panel(_, parts)]) => {
			strings = parts.map(
				|part| match part {
					Panel({ background, .. }, []) => if (background == theme.text) "|" else ""
					Panel({ background, .. }, [Text({ str, .. })]) => if (background == theme.accent) "[${str}]" else str
					Panel(_, [Panel(_, [])]) => "*"
					_ => crash "drawn: a part has at most one child"
				},
			)
			width = parts.fold(
				0.0,
				|sum, part| match part {
					Panel({ width: Fixed(size), .. }, _) => sum + size
					_ => crash "drawn: a part has a width"
				},
			)
			{ text: Str.join_with(strings, ""), width, border: config.border.color }
		}
		_ => crash "drawn: a field is a Panel with one Panel in it"
	}
}

## The caret, the selection and a missing character show in the text, and none of them moves a character.
expect {
	theme = Ui.light
	idle = begin(Other, "AVa\u(4e2d)To")
	opened = press(idle, [Tab])
	caret = press(opened, [Home, Right])
	selected = press_with(caret, { held: [LeftShift], keys: [Right, Right] })
	seen = [idle, opened, caret, selected].map(|state| drawn(state, theme))
	same = seen.all(|{ width, .. }| (width - (seen.first() ?? crash "seen: there are four").width).abs() < 0.01)
	(seen.map(|{ text, .. }| text), same) == (["AVa*To", "[AVa]*[To]", "A|Va*To", "A[Va]*To"], True)
}

## A long text shows the part around the caret and fills the box from its end.
expect {
	long = open(Other, "The house on the far side of the mill")
	at_start = drawn(press(long, [Home]), Ui.dark)
	at_end = drawn(press(long, [End]), Ui.dark)
	(at_start.text.starts_with("|The house"), at_end.text.ends_with("of the mill|"), at_end.width <= 104.0, drawn(long, Ui.dark).text.starts_with("[The house")) == (True, True, True, True)
}

## A drag past the end of the box scrolls the text one character at a time.
expect {
	held = down(begin(Other, "The house on the far side of the mill"), end_of("The"))
	seen = List.repeat({}, 150).fold(held, |state, _| drag(state, 400.0))
	(look(seen).ends_with("|"), look(seen).starts_with("1: The[ house")) == (True, True)
}

## A paste over a selection that starts past the left edge leaves no caret inside a character, wherever the next press lands.
expect {
	long = press(open(Other, "The house on the far side of the mill, beside the old inn and its yard"), [Home, Right])
	selected = press_with(long, { held: [LeftShift], keys: List.repeat(Right, 40) })
	typed = |lead| look(type_text(tap(paste(selected, [Pasted("${lead}${"\u(4e2d)".repeat(12)}")]), 110.0), "Z"))
	["", "a", "ab"].map(typed).map(|text| (text.contains("Z|"), text.contains("\u(fffd)"))) == List.repeat((True, False), 3)
}

## A cancel ends the edit and applies nothing. is_changed is true from the first typed character until the edit ends.
expect {
	opened = open(Other, "Inn")
	typed = type_text(opened, "Mill")
	cancelled = press({ ..typed, text: typed.text.cancel() }, [End])
	([opened, typed, cancelled].map(|state| state.text.is_changed()), cancelled.text.is_editing(), cancelled.applied) == ([False, True, False], False, [])
}

## current follows each key and paste of the edit. The other fields, and a field with no edit, give their own text.
expect {
	now = |state| fields_of(state.shown).map(|field| state.text.current(field))
	idle = begin(Other, "Mill")
	typed = type_text(open(Other, "Mill"), "In")
	pasted = paste(typed, [Pasted("n")])
	[idle, typed, pasted, press(pasted, [Backspace]), press(pasted, [Escape])].map(now) == ["Mill", "In", "Inn", "In", "Mill"].map(|text| [text, "Yard"])
}

# The placeholder that the first field shows.
hint : State, Ui.Theme -> List(Ui.Text)
hint = |state, theme| {
	field = fields_of(state.shown).first() ?? crash "hint: there is a field"
	match state.text.view({ field, buttons: Button.idle, focus: state.focus, theme }) {
		Panel(_, [Panel(_, [_, Text(text)])]) => [text]
		_ => []
	}
}

## The placeholder shows in the detail colour while the text is empty, also behind the caret. It is cut to the box.
expect {
	theme = Ui.light
	field = { id: 1, text: "", placeholder: "A long placeholder", width: 80.0 }
	cut = match TextField.new(Other).view({ field, buttons: Button.idle, focus: Focus.none, theme }) {
		Panel(_, [Panel(_, [_, Text(text)])]) => text.str
		_ => ""
	}
	empty = open(Other, "")
	(
		[begin(Other, ""), empty, type_text(empty, "I"), begin(Other, "Mill")].map(|state| hint(state, theme).map(|text| (text.str, text.color == theme.detail_text))),
		cut.starts_with("A l") and cut.ends_with("..."),
	) == ([[("Name", True)], [("Name", True)], [], []], True)
}
