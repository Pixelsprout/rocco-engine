import Button
import Focus
import Seam
import TextLine
import Ui
import Widget

## A box that shows a number and lets the person type another one. Keep one
## NumberField in your Model for all the number fields of one UI, because at
## most one of them has the edit. The number stays in your Model: `update`
## says which field got a new one.
##
## It takes the editing keys, the copies and the pastes of a TextField. The
## person can type digits, a minus, a period and a comma, and paste any text. A
## comma is not part of a number here, so it shows as an error.
NumberField :: { line : TextLine }.{

	## One number. `limit` is what the field accepts: any finite number, or
	## only one above zero, such as for a size. The `label` stands before the
	## number in its own colour, such as the letter of an axis. `width` is the
	## width of the box in pixels.
	Field : { id : U64, value : F32, limit : [NoLimit, AboveZero], label : { str : Str, color : Ui.Rgba }, width : F32 }

	## No field has the edit. Give it `Config.system`, so the field uses the
	## person's own keys.
	new : Widget.System -> NumberField
	new = |system| { line: TextLine.new(system) }

	## True while a field has the edit. Your own keys should wait then.
	is_editing : NumberField -> Bool
	is_editing = |number| number.line.is_editing()

	## True while a field has an edit in which the person typed, pasted or
	## removed something.
	is_changed : NumberField -> Bool
	is_changed = |number| number.line.is_changed()

	## True while the edit has text that would apply another number, or that is no
	## number in the limit. Give it the fields of the last `view`. Use it to ask
	## before your game drops the edit, such as at a close of the window. An empty
	## text is nothing to lose.
	has_new_text : NumberField, List(Field) -> Bool
	has_new_text = |{ line }, fields| line.is_changed() and fields.any(
		|field| match line.current(field.id) {
			Ok(text) => text.trim() != "" and new_value(text, field) != Err(SameValue)
			Err(NoEdit) => False
		},
	)

	## Ends the edit and applies nothing, as Escape does. Use it before `update`
	## for a reason of your own, such as the keys of an undo.
	cancel : NumberField -> NumberField
	cancel = |number| { line: number.line.cancel() }

	## Give it the events of `Button.update` and `Focus.update`, the focus of
	## `Focus.update`, and the fields that the last `view` drew. The focus order
	## holds the id of each field.
	##
	## A press on a field, Enter on the focused one and a Tab onto one start an
	## edit with the whole number selected, so the typed number takes its place.
	## The next press puts the caret at the pointer. Enter applies the number
	## and Escape drops it. Tab applies it and goes on. A press elsewhere applies
	## it too, and so does a focus that moved away. Set `is_finished` to apply it
	## for a reason of your own, such as the keys of a save.
	##
	## `applied` holds the new number. It is `Unchanged` if the person typed
	## nothing, or typed the number that the field has. The box rounds a number,
	## so 4 is a new one for a field with 4.0004. Text that is not a number in the limit never applies: the
	## edit stays open, and a press elsewhere drops it. An edit ends when its
	## field leaves `fields`.
	##
	## Send a `Copy` Command for each text in `copies`. A cut removes its text
	## when `Input.copies` says that the clipboard has it.
	update : NumberField, { input : TextLine.Input(_, _), results : TextLine.Results(_, _), events : List(Widget.Event), focus : Focus, fields : List(Field), is_finished : Bool, theme : Ui.Theme, dt : F32 } -> { number : NumberField, focus : Focus, applied : [Applied({ id : U64, value : F32 }), Unchanged], copies : List(Str) }
	update = |{ line }, { input, results, events, focus, fields, is_finished, theme, dt }| {
		typed = Str.from_utf8_lossy(input.text.to_utf8().keep_if(|byte| (byte >= '0' and byte <= '9') or ['-', '.', ','].contains(byte)))
		pastes = input.pastes.map(
			|paste| match paste {
				Pasted(text) => Pasted(text.trim())
				TooLarge => TooLarge
			},
		)
		field_of = |id| fields.find_first(|field| field.id == id)
		next = line.update({
			input: { ..input, text: typed, pastes },
			results,
			events,
			focus,
			fields: fields.map(|field| line_of(field, theme)),
			accepts: |id, text| field_of(id).map_ok(|{ limit, .. }| parse(text, limit).is_ok()) ?? False,
			is_finished,
			theme,
			dt,
		})
		applied = match next.applied {
			Applied({ id, text, .. }) => match field_of(id) {
				Ok(field) => new_value(text, field).map_ok(|value| Applied({ id, value })) ?? Unchanged
				Err(NotFound) => Unchanged
			}
			Unchanged => Unchanged
		}
		{ number: { line: next.line }, focus: next.focus, applied, copies: next.copies }
	}

	## The box of one field. The field with the edit has a border and a
	## selection in `theme.accent`. Its border and its text have `theme.error`
	## when the text cannot apply. It shows the part of a long text that is
	## around the caret.
	view : NumberField, { field : Field, buttons : Button, focus : Focus, theme : Ui.Theme } -> Ui.Node
	view = |{ line }, { field, buttons, focus, theme }| line.view({ field: line_of(field, theme), is_bad: |text| parse(text, field.limit).is_err(), buttons, focus, theme })

	## The text of a number in a field: to a thousandth, with at least one
	## decimal place.
	show : F32 -> Str
	show = |value| {
		# An F32 has too few digits to round a number above a few thousand.
		str = ((value.to_f64() * 1000.0 + 0.5).div_floor_by(1.0) / 1000.0).to_str()
		if (str.contains(".")) str else "${str}.0"
	}

	## Two NumberFields are equal when their states are equal.
	is_eq : _
}

line_of : NumberField.Field, Ui.Theme -> TextLine.Field
line_of = |{ id, value, label, width, .. }, theme| {
	font = theme.fonts.code
	{ id, text: NumberField.show(value), placeholder: "", width, label: [Ui.text_in(font, { str: label.str, size: Body, color: label.color })], font, press: SelectsAll }
}

# The box rounds the number, so this compares with the real one.
new_value : Str, NumberField.Field -> Try(F32, [NotInLimit, SameValue])
new_value = |text, { limit, value, .. }| {
	typed_value = parse(text, limit)?
	if (typed_value == value) Err(SameValue) else Ok(typed_value)
}

parse : Str, [NoLimit, AboveZero] -> Try(F32, [NotInLimit])
parse = |text, limit| match F32.from_str(text) {
	# The sum turns a negative zero into zero.
	Ok(value) if value.abs() <= largest and (limit == NoLimit or value > 0.0) => Ok(value + 0.0)
	_ => Err(NotInLimit)
}

largest : F32
largest = 3.4028235e38

fields : List(NumberField.Field)
fields = [(1, 4.0, NoLimit), (2, 0.5, AboveZero), (3, -2.0, NoLimit)].map(
	|(id, value, limit)| { id, value, limit, label: { str: "x", color: Ui.dark.success }, width: 86.0 },
)

State : { number : NumberField, focus : Focus, applied : List({ id : U64, value : F32 }) }

begin : State
begin = { number: NumberField.new(Other), focus: Focus.none, applied: [] }

send : State, { input : Seam.TestInput, events : List(Widget.Event), is_finished : Bool, dt : F32 } -> State
send = |state, { input, events, is_finished, dt }| {
	keys = state.focus.update({ input, order: [1, 2, 3, 9] })
	next = state.number.update({ input, results: { ui: { corner: { x: 0.0, y: 0.0 } } }, events: events.concat(keys.events), focus: keys.focus, fields, is_finished, theme: Ui.dark, dt })
	applied = match next.applied {
		Applied(new) => state.applied.append(new)
		Unchanged => state.applied
	}
	{ number: next.number, focus: next.focus, applied }
}

click : State, U64 -> State
click = |state, id| send(state, { input: Seam.input, events: [Pressed(Over(id)), Clicked(id)], is_finished: False, dt: 0.01 })

type_text : State, Str -> State
type_text = |state, text| send(state, { input: { ..Seam.input, text }, events: [], is_finished: False, dt: 0.01 })

# One step for each key.
press : State, List(Seam.Key) -> State
press = |state, keys| keys.fold(state, |before, key| send(before, { input: { ..Seam.input, pressed: [Seam.key_code(key)] }, events: [], is_finished: False, dt: 0.01 }))

# The text of the field with the edit: `[` is the anchor and `|` the caret.
shown : State -> Str
shown = |state| state.number.line.inspect()

# A click, then the caret after the number.
edit : State, U64 -> State
edit = |state, id| press(click(state, id), [End])

## A click, Enter and a Tab select the whole number, so the typed one takes its place.
expect {
	opened = [click(begin, 1), press(begin, [Tab]), press({ ..begin, focus: Focus.on(1) }, [Enter])]
	(opened.map(shown), opened.map(|state| press(type_text(state, "7.5"), [Enter]).applied)) == (List.repeat("1: [4.0|", 3), List.repeat([{ id: 1, value: 7.5 }], 3))
}

## A paste goes in as a whole. One that is no number shows as an error and does not apply.
expect {
	paste = |text| send(click(begin, 1), { input: { ..Seam.input, pastes: [Pasted(text)] }, events: [], is_finished: False, dt: 0.01 })
	bad = press(paste("3 m"), [Enter])
	(press(paste(" 12.5\n"), [Enter]).applied, shown(bad), bad.applied) == ([{ id: 1, value: 12.5 }], "1: 3 m|", [])
}

## A copy gives the text of the number.
expect {
	held = [Seam.key_code(LeftControl)]
	field = fields.first() ?? crash "fields: there are three"
	NumberField.new(Windows).update({ input: Seam.input, results: { ui: { corner: { x: 0.0, y: 0.0 } } }, events: [Clicked(1)], focus: Focus.on(1), fields: [field], is_finished: False, theme: Ui.dark, dt: 0.01 }).number.update({ input: { ..Seam.input, held, pressed: [Seam.key_code(C)] }, results: { ui: { corner: { x: 0.0, y: 0.0 } } }, events: [], focus: Focus.on(1), fields: [field], is_finished: False, theme: Ui.dark, dt: 0.01 }).copies == ["4.0"]
}

## The arrows, Backspace and Delete move and remove around the caret.
expect {
	first = edit(begin, 1)
	seen = [first, press(first, [Left]), press(first, [Left, Backspace]), press(first, [Left, Left, Delete]), press(first, [Right, Left, Left, Left, Left, Right])]
	seen.map(shown) == ["1: 4.0|", "1: 4.|0", "1: 4|0", "1: 4|0", "1: 4|.0"]
}

## Typed characters go in at the caret. Only digits, a minus, a period and a comma do.
expect shown(type_text(press(type_text(press(edit(begin, 1), [Backspace]), "2a 5"), [Left, Left, Left, Left]), "-")) == "1: -|4.25"

## A comma stays in the text, which is then no number, so it never applies as another one.
expect {
	typed = type_text(click(begin, 1), "1,5")
	done = press(typed, [Enter])
	(shown(typed), drawn(typed, 1).border, shown(done), done.applied) == ("1: 1,5|", Ui.dark.error, "1: 1,5|", [])
}

## Enter applies the number once, ends the edit and keeps the focus. Enter again starts the next edit.
expect {
	done = press(type_text(edit(begin, 1), "5"), [Enter])
	again = press(done, [Enter])
	(done.applied, shown(done), done.focus, shown(again), again.applied.len()) == ([{ id: 1, value: 4.05 }], "no edit", Focus.on(1), "1: [4.0|", 1)
}

## The Enter key of the number pad applies too.
expect press(type_text(edit(begin, 1), "5"), [KpEnter]).applied == [{ id: 1, value: 4.05 }]

## Escape ends the edit and applies nothing.
expect {
	done = press(type_text(edit(begin, 1), "5"), [Escape])
	(done.applied, shown(done)) == ([], "no edit")
}

## Tab applies and starts an edit of the next field. Shift-Tab goes back.
expect {
	next = press(type_text(edit(begin, 1), "5"), [Tab])
	back = send(next, { input: { ..Seam.input, held: [Seam.key_code(LeftShift)], pressed: [Seam.key_code(Tab)] }, events: [], is_finished: False, dt: 0.01 })
	(next.applied, shown(next), shown(back), shown(press(next, [Tab, Tab]))) == ([{ id: 1, value: 4.05 }], "2: [0.5|", "1: [4.0|", "no edit")
}

## A press elsewhere applies and lets the focus go. A click on another field moves the edit there.
expect {
	typed = type_text(edit(begin, 1), "5")
	away = send(typed, { input: Seam.input, events: [Pressed(Nowhere)], is_finished: False, dt: 0.01 })
	other = click(typed, 3)
	new = [{ id: 1, value: 4.05 }]
	(away.applied, shown(away), away.focus, other.applied, shown(other)) == (new, "no edit", Focus.none, new, "3: [-2.0|")
}

## Space and a click on the field with the edit keep the edit. The click puts the caret at the pointer, and a double click selects the number.
expect {
	typed = send(type_text(edit(begin, 1), "5"), { input: Seam.input, events: [], is_finished: False, dt: 1.0 })
	[press(typed, [Space]), click(typed, 1), click(click(typed, 1), 1)].map(shown) == ["1: 4.05|", "1: |4.05", "1: [4.05|"]
}

## A focus that another widget took applies the number and stays there.
expect {
	typed = type_text(edit(begin, 1), "5")
	taken = send({ ..typed, focus: Focus.on(9) }, { input: Seam.input, events: [], is_finished: False, dt: 0.01 })
	(taken.applied, shown(taken), taken.focus) == ([{ id: 1, value: 4.05 }], "no edit", Focus.on(9))
}

## The app can finish an edit. The characters of the same step count.
expect {
	saved = send(edit(begin, 1), { input: { ..Seam.input, text: "5" }, events: [], is_finished: True, dt: 0.01 })
	(saved.applied, shown(saved)) == ([{ id: 1, value: 4.05 }], "no edit")
}

## An edit that changes nothing, or writes the same number in another way, applies nothing.
expect [press(edit(begin, 1), [Enter]), press(type_text(edit(begin, 1), "0"), [Tab]), click(press(type_text(edit(begin, 1), "5"), [Backspace]), 9)].map(|state| state.applied) == [[], [], []]

## An edit has new text while Enter would apply another number, and while its text is no number. The same number in another way is not new, and neither is an empty text or an edit with nothing typed.
expect {
	cleared = press(click(begin, 1), [Backspace])
	states = [type_text(click(begin, 1), "7"), type_text(click(begin, 1), "7-"), type_text(click(begin, 2), "0"), type_text(click(begin, 1), "4.00"), cleared, click(begin, 1), press(type_text(click(begin, 1), "7"), [Escape])]
	states.map(|state| state.number.has_new_text(fields)) == [True, True, True, False, False, False, False]
}

## Text that is not a finite number in the limit never applies. Enter and Tab keep the edit, and a press elsewhere drops it.
expect {
	empty = |id| press(edit(begin, id), [Backspace, Backspace, Backspace, Backspace])
	bad = List.join([
		["", "-", "1.2.3", "1-2", "9999999999999999999999999999999999999999"].map(|text| type_text(empty(1), text)),
		["0", "-1"].map(|text| type_text(empty(2), text)),
	])
	bad.all(
		|state| {
			kept = [press(state, [Enter]), press(state, [Tab])]
			left = click(state, 9)
			kept.all(|each| each.applied.is_empty() and shown(each) == shown(state) and each.focus == state.focus) and left.applied.is_empty() and shown(left) == "no edit"
		},
	)
}

## A period can come first or last, and a typed negative zero is zero.
expect {
	typed = |text| press(type_text(press(edit(begin, 1), [Backspace, Backspace, Backspace]), text), [Enter]).applied.map(|{ value, .. }| value.to_str())
	[typed(".5"), typed("7."), typed("-0")] == [["0.5"], ["7"], ["0"]]
}

## An edit ends with its field.
expect {
	typed = type_text(edit(begin, 1), "5")
	gone = typed.number.update({ input: Seam.input, results: { ui: { corner: { x: 0.0, y: 0.0 } } }, events: [Pressed(Nowhere)], focus: typed.focus, fields: fields.drop_first(1), is_finished: False, theme: Ui.dark, dt: 0.01 })
	(gone.applied, gone.number.is_editing()) == (Unchanged, False)
}

## A held Backspace repeats, and does nothing more after the edit ends.
expect {
	code = Seam.key_code(Backspace)
	hold = |state, dt| send(state, { input: { ..Seam.input, held: [code] }, events: [], is_finished: False, dt })
	down = send(edit(begin, 3), { input: { ..Seam.input, held: [code], pressed: [code] }, events: [], is_finished: False, dt: 0.01 })
	waiting = hold(down, 0.3)
	repeated = hold(waiting, 0.2)
	([down, waiting, repeated, hold(repeated, 0.05)].map(shown), shown(hold(press(repeated, [Escape]), 1.0))) == (["3: -2.|", "3: -2.|", "3: -2|", "3: -|"], "no edit")
}

## A number shows at least one decimal place and at most three, also when it is large.
expect [4.0, -0.5, 1.125, 0.70710677, 12345.678, -0.0001, 1000000.0].map(NumberField.show) == ["4.0", "-0.5", "1.125", "0.707", "12345.678", "0.0", "1000000.0"]

# What a field draws: its border, its background, the colour of its text and its strings, with a bar for the caret.
drawn : State, U64 -> { border : Ui.Rgba, background : Ui.Rgba, text : Str }
drawn = |state, id| {
	field = fields.find_first(|each| each.id == id) ?? crash "drawn: no such field"
	node = state.number.view({ field, buttons: Button.idle, focus: state.focus, theme: Ui.dark })
	bars = [Ui.dark.text, Ui.dark.error]
	text = node.build({ panel: |config, children| if (children.is_empty() and bars.contains(config.background)) "|" else Str.join_with(children, ""), text: |each| each.str })
	match node {
		Panel(config, _) => { border: config.border.color, background: config.background, text }
		Text(_) => crash "drawn: a field is a Panel"
	}
}

## The field with the edit has the accent, a bad text the error colour, and the focus without an edit its own fill.
expect {
	{ accent, error, border, field, focus, .. } = Ui.dark
	open = edit(begin, 1)
	actual = [drawn(open, 1), drawn(open, 3), drawn(type_text(open, "-"), 1), drawn(press(open, [Enter]), 1)]
	actual == [
		{ border: accent, background: field, text: "x4.0|" },
		{ border: border.color, background: field, text: "x-2.0" },
		{ border: error, background: field, text: "x4.0-|" },
		{ border: border.color, background: focus, text: "x4.0" },
	]
}

## A long text shows the characters before the caret, or the ones after it when the caret is at the start.
expect {
	long = type_text(edit(begin, 1), "123456789")
	{ at_end, at_start } = { at_end: drawn(long, 1).text, at_start: drawn(press(long, [Home]), 1).text }
	(at_end.ends_with("56789|"), at_end.contains("4.0"), at_start.starts_with("x|4.0123")) == (True, False, True)
}

## A typed number replaces one that only looks the same, because the box rounds it. A field that the person did not change applies nothing.
expect {
	close = [{ ..(fields.first() ?? crash "fields: there are three"), value: 4.0004 }]
	step = |state, { events, text, key }| {
		input = { ..Seam.input, text, pressed: key.map(Seam.key_code) }
		next = state.number.update({ input, results: { ui: { corner: { x: 0.0, y: 0.0 } } }, events, focus: Focus.on(1), fields: close, is_finished: False, theme: Ui.dark, dt: 0.01 })
		{ number: next.number, applied: next.applied }
	}
	enter = |text| {
		opened = step({ number: NumberField.new(Other), applied: Unchanged }, { events: [Clicked(1)], text: "", key: [] })
		typed = step(opened, { events: [], text, key: [] })
		[Enter, Tab].map(|key| step(typed, { events: [], text: "", key: [key] }).applied)
	}
	new = Applied({ id: 1, value: 4.0 })
	["4", "4.0", ""].map(enter) == [[new, new], [new, new], [Unchanged, Unchanged]]
}

## A cancel ends the edit and applies nothing. is_changed is true from the first typed character until the edit ends.
expect {
	opened = click(begin, 1)
	typed = type_text(opened, "5")
	cancelled = { ..typed, number: typed.number.cancel() }
	after = press(cancelled, [End])
	([begin, opened, typed, cancelled].map(|state| state.number.is_changed()), shown(after), after.applied, press(after, [Enter]).number.is_editing()) == ([False, False, True, False], "no edit", [], True)
}
