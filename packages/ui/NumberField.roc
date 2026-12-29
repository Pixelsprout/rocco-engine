import Button
import Focus
import KeyRepeat
import Seam
import Ui
import Widget

## A box that shows a number and lets the person type another one. Keep one
## NumberField in your Model for all the number fields of one UI, because at
## most one of them has the edit. The number stays in your Model: `update`
## says which field got a new one.
##
## The field takes digits, a minus and a period. It has no selection, copy or
## paste.
NumberField :: { edit : [NoEdit, Edit(Typing)], repeat : KeyRepeat }.{

	## One number. `limit` is what the field accepts: any finite number, or
	## only one above zero, such as for a size.
	Field : { id : U64, value : F32, limit : [NoLimit, AboveZero] }

	## No field has the edit.
	idle : NumberField
	idle = { edit: NoEdit, repeat: KeyRepeat.idle }

	## True while a field has the edit. Your own keys should wait then.
	is_editing : NumberField -> Bool
	is_editing = |number| number.edit != NoEdit

	## Give it the events of `Button.update` and `Focus.update`, the focus of
	## `Focus.update`, and the fields that the last `view` drew. The focus order
	## holds the id of each field.
	##
	## A click on a field, Enter on the focused one and a Tab onto one start an
	## edit. Enter applies the number and Escape drops it. Tab applies it and
	## goes on. A press elsewhere applies it too, and so does a focus that moved
	## away. Set `is_finished` to apply it for a reason of your own, such as the
	## keys of a save.
	##
	## `applied` holds the new number. It is `Unchanged` if the person typed no
	## other number. Text that is not a number in the limit never applies: the
	## edit stays open, and a press elsewhere drops it. An edit ends when its
	## field leaves `fields`.
	update : NumberField, { input : { text : Str, held : List(U16), pressed : List(U16), ..input }, events : List(Widget.Event), focus : Focus, fields : List(Field), is_finished : Bool, dt : F32 } -> { number : NumberField, focus : Focus, applied : [Applied({ id : U64, value : F32 }), Unchanged] }
	update = |number, { input, events, focus, fields, is_finished, dt }| {
		open = match number.edit {
			Edit(typing) if fields.any(|field| field.id == typing.id) => Edit(typing)
			_ => NoEdit
		}
		keys = number.repeat.update({ input, keys: if (open == NoEdit) [] else editing_keys, dt })
		ended = match open {
			NoEdit => { edit: NoEdit, focus, applied: Unchanged }
			Edit(typing) => {
				typed = keys.fired.fold(insert(typing, input.text), press_key)
				finish(typed, { reason: reason_to_end(typed.id, { input, events, focus, is_finished }), focus })
			}
		}
		# The Enter that ends an edit is also a click on the focused field.
		started = fields.find_first(
			|{ id, .. }| {
				is_tabbed = Seam.is_key_pressed(input, Tab) and ended.focus.is_on(id)
				(is_tabbed or events.contains(Clicked(id))) and !is_edit_of(open, id)
			},
		)
		match (ended.edit, started) {
			(NoEdit, Ok(field)) => { number: { edit: Edit(start(field)), repeat: keys.repeat }, focus: Focus.on(field.id), applied: ended.applied }
			_ => { number: { edit: ended.edit, repeat: keys.repeat }, focus: ended.focus, applied: ended.applied }
		}
	}

	## A box `width` pixels wide, with a `label` in its own colour before the
	## number, such as the letter of an axis. The field with the edit has a
	## caret and a border in `theme.accent`, or in `theme.error` with its text
	## when the text cannot apply. It shows the part of a long text that is
	## around the caret.
	view : NumberField, { field : Field, label : { str : Str, color : Ui.Rgba }, width : F32, buttons : Button, focus : Focus, theme : Ui.Theme } -> Ui.Node
	view = |number, { field, label, width, buttons, focus, theme }| {
		text = |str, color| Ui.text_in(theme.fonts.code, { str, size: Body, color })
		letter = text(label.str, label.color)
		config = {
			..Ui.default_panel,
			id: field.id,
			width: Fixed(width),
			pad: theme.pad.field,
			gap: label_gap,
			background: theme.field,
			radius: theme.radius.field,
			border: theme.border,
			overflow: Clip,
		}
		match number.edit {
			Edit(typing) if typing.id == field.id => {
				color = if (parse(text_of(typing), field.limit).is_ok()) theme.text else theme.error
				border = { width: 2.0, color: if (color == theme.error) theme.error else theme.accent }
				room = width - theme.pad.field.left - theme.pad.field.right - label_gap - caret_width - Ui.measure_text(letter).width
				shown = around_caret(typing, (room / Ui.measure_text(text("0", color)).width).to_u64_wrap())
				caret = Panel({ ..Ui.default_panel, width: Fixed(caret_width), height: Fixed(theme.fonts.code.body), background: color }, [])
				part = |bytes| if (bytes.is_empty()) [] else [Text(text(Str.from_utf8_lossy(bytes), color))]
				Panel({ ..config, border }, [Text(letter), Panel(Ui.default_panel, List.join([part(shown.before), [caret], part(shown.after)]))])
			}
			_ => {
				colors = { ..theme, button: theme.field }
				{ background, .. } = buttons.panel({ id: field.id, width: Fixed(width), theme: colors, focus })
				Panel({ ..config, background }, [Text(letter), Text(text(show(field.value), theme.text))])
			}
		}
	}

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

# The text as the characters before and after the caret. They are all ASCII,
# so one byte is one character.
Typing : { id : U64, limit : [NoLimit, AboveZero], first : Str, before : List(U8), after : List(U8) }

label_gap : F32
label_gap = 7.0

caret_width : F32
caret_width = 2.0

editing_keys : List(U16)
editing_keys = [Backspace, Delete, Left, Right].map(Seam.key_code)

start : NumberField.Field -> Typing
start = |{ id, value, limit }| {
	first = NumberField.show(value)
	{ id, limit, first, before: first.to_utf8(), after: [] }
}

is_edit_of : [NoEdit, Edit(Typing)], U64 -> Bool
is_edit_of = |edit, id| match edit {
	Edit(typing) => typing.id == id
	NoEdit => False
}

insert : Typing, Str -> Typing
insert = |typing, text| {
	typed = text.to_utf8().keep_if(|byte| (byte >= '0' and byte <= '9') or byte == '-' or byte == '.')
	{ ..typing, before: typing.before.concat(typed) }
}

press_key : Typing, U16 -> Typing
press_key = |typing, code| {
	{ before, after, .. } = typing
	if code == Seam.key_code(Backspace) {
		{ ..typing, before: before.drop_last(1) }
	} else if code == Seam.key_code(Delete) {
		{ ..typing, after: after.drop_first(1) }
	} else if code == Seam.key_code(Left) {
		{ ..typing, before: before.drop_last(1), after: before.take_last(1).concat(after) }
	} else {
		{ ..typing, before: before.concat(after.take_first(1)), after: after.drop_first(1) }
	}
}

text_of : Typing -> Str
text_of = |typing| Str.from_utf8_lossy(typing.before.concat(typing.after))

parse : Str, [NoLimit, AboveZero] -> Try(F32, [NotInLimit])
parse = |text, limit| match F32.from_str(text) {
	# The sum turns a negative zero into zero.
	Ok(value) if value.abs() <= largest and (limit == NoLimit or value > 0.0) => Ok(value + 0.0)
	_ => Err(NotInLimit)
}

largest : F32
largest = 3.4028235e38

# `Leave` ends the edit for sure. `Apply` keeps it open if its text is bad.
reason_to_end : U64, { input : { pressed : List(U16), ..input }, events : List(Widget.Event), focus : Focus, is_finished : Bool } -> [Stay, Cancel, Leave, Apply]
reason_to_end = |id, { input, events, focus, is_finished }| {
	is_pressed = |key| Seam.is_key_pressed(input, key)
	is_pressed_elsewhere = events.any(
		|event| match event {
			Pressed(target) => target != Over(id)
			Clicked(_) => False
		},
	)
	if is_pressed(Escape) {
		Cancel
	} else if is_pressed_elsewhere {
		Leave
	} else if is_finished or [Enter, KpEnter, Tab].any(is_pressed) {
		Apply
	} else if focus.is_on(id) {
		Stay
	} else {
		Leave
	}
}

finish : Typing, { reason : [Stay, Cancel, Leave, Apply], focus : Focus } -> { edit : [NoEdit, Edit(Typing)], focus : Focus, applied : [Applied({ id : U64, value : F32 }), Unchanged] }
finish = |typing, { reason, focus }| {
	own = Focus.on(typing.id)
	text = text_of(typing)
	result =
		if text == typing.first {
			Ok(Unchanged)
		} else {
			parse(text, typing.limit).map_ok(|value| if (F32.from_str(typing.first) == Ok(value)) Unchanged else Applied({ id: typing.id, value }))
		}
	match (reason, result) {
		(Stay, _) => { edit: Edit(typing), focus, applied: Unchanged }
		(Cancel, _) => { edit: NoEdit, focus: own, applied: Unchanged }
		(Leave, _) => { edit: NoEdit, focus: if (focus == own) Focus.none else focus, applied: result ?? Unchanged }
		(Apply, Ok(applied)) => { edit: NoEdit, focus, applied }
		(Apply, Err(NotInLimit)) => { edit: Edit(typing), focus: own, applied: Unchanged }
	}
}

# At most `count` characters: up to the caret, then as many as fit after it.
around_caret : Typing, U64 -> { before : List(U8), after : List(U8) }
around_caret = |{ before, after, .. }, count| {
	shown = before.take_last(count)
	{ before: shown, after: after.take_first(count - shown.len()) }
}

fields : List(NumberField.Field)
fields = [{ id: 1, value: 4.0, limit: NoLimit }, { id: 2, value: 0.5, limit: AboveZero }, { id: 3, value: -2.0, limit: NoLimit }]

State : { number : NumberField, focus : Focus, applied : List({ id : U64, value : F32 }) }

begin : State
begin = { number: NumberField.idle, focus: Focus.none, applied: [] }

send : State, { input : Seam.TestInput, events : List(Widget.Event), is_finished : Bool, dt : F32 } -> State
send = |state, { input, events, is_finished, dt }| {
	keys = state.focus.update({ input, order: [1, 2, 3, 9] })
	next = state.number.update({ input, events: events.concat(keys.events), focus: keys.focus, fields, is_finished, dt })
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

# The text of the field with the edit, with a bar at the caret.
shown : State -> Str
shown = |state| match state.number.edit {
	Edit({ id, before, after, .. }) => "${id.to_str()}: ${Str.from_utf8_lossy(before)}|${Str.from_utf8_lossy(after)}"
	NoEdit => "no edit"
}

## A click starts an edit with the caret at the end. The arrows, Backspace and Delete move and remove around it.
expect {
	first = click(begin, 1)
	seen = [first, press(first, [Left]), press(first, [Left, Backspace]), press(first, [Left, Left, Delete]), press(first, [Right, Left, Left, Left, Left, Right])]
	seen.map(shown) == ["1: 4.0|", "1: 4.|0", "1: 4|0", "1: 4|0", "1: 4|.0"]
}

## Typed characters go in at the caret. Only digits, a minus and a period do.
expect shown(type_text(press(type_text(press(click(begin, 1), [Backspace]), "2a, 5"), [Left, Left, Left, Left]), "-")) == "1: -|4.25"

## Enter applies the number once, ends the edit and keeps the focus. Enter again starts the next edit.
expect {
	done = press(type_text(click(begin, 1), "5"), [Enter])
	again = press(done, [Enter])
	(done.applied, shown(done), done.focus, shown(again), again.applied.len()) == ([{ id: 1, value: 4.05 }], "no edit", Focus.on(1), "1: 4.0|", 1)
}

## The Enter key of the number pad applies too.
expect press(type_text(click(begin, 1), "5"), [KpEnter]).applied == [{ id: 1, value: 4.05 }]

## Escape ends the edit and applies nothing.
expect {
	done = press(type_text(click(begin, 1), "5"), [Escape])
	(done.applied, shown(done)) == ([], "no edit")
}

## Tab applies and starts an edit of the next field. Shift-Tab goes back.
expect {
	next = press(type_text(click(begin, 1), "5"), [Tab])
	back = send(next, { input: { ..Seam.input, held: [Seam.key_code(LeftShift)], pressed: [Seam.key_code(Tab)] }, events: [], is_finished: False, dt: 0.01 })
	(next.applied, shown(next), shown(back), shown(press(next, [Tab, Tab]))) == ([{ id: 1, value: 4.05 }], "2: 0.5|", "1: 4.0|", "no edit")
}

## A press elsewhere applies and lets the focus go. A click on another field moves the edit there.
expect {
	typed = type_text(click(begin, 1), "5")
	away = send(typed, { input: Seam.input, events: [Pressed(Nowhere)], is_finished: False, dt: 0.01 })
	other = click(typed, 3)
	new = [{ id: 1, value: 4.05 }]
	(away.applied, shown(away), away.focus, other.applied, shown(other)) == (new, "no edit", Focus.none, new, "3: -2.0|")
}

## A click on the field with the edit and Space keep the edit.
expect {
	typed = type_text(click(begin, 1), "5")
	[click(typed, 1), press(typed, [Space])].map(shown) == ["1: 4.05|", "1: 4.05|"]
}

## A focus that another widget took applies the number and stays there.
expect {
	typed = type_text(click(begin, 1), "5")
	taken = send({ ..typed, focus: Focus.on(9) }, { input: Seam.input, events: [], is_finished: False, dt: 0.01 })
	(taken.applied, shown(taken), taken.focus) == ([{ id: 1, value: 4.05 }], "no edit", Focus.on(9))
}

## The app can finish an edit. The characters of the same step count.
expect {
	saved = send(click(begin, 1), { input: { ..Seam.input, text: "5" }, events: [], is_finished: True, dt: 0.01 })
	(saved.applied, shown(saved)) == ([{ id: 1, value: 4.05 }], "no edit")
}

## An edit that changes nothing, or writes the same number in another way, applies nothing.
expect [press(click(begin, 1), [Enter]), press(type_text(click(begin, 1), "0"), [Tab]), click(press(type_text(click(begin, 1), "5"), [Backspace]), 9)].map(|state| state.applied) == [[], [], []]

## Text that is not a finite number in the limit never applies. Enter and Tab keep the edit, and a press elsewhere drops it.
expect {
	empty = |id| press(click(begin, id), [Backspace, Backspace, Backspace, Backspace])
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
	typed = |text| press(type_text(press(click(begin, 1), [Backspace, Backspace, Backspace]), text), [Enter]).applied.map(|{ value, .. }| value.to_str())
	[typed(".5"), typed("7."), typed("-0")] == [["0.5"], ["7"], ["0"]]
}

## An edit ends with its field.
expect {
	typed = type_text(click(begin, 1), "5")
	gone = typed.number.update({ input: Seam.input, events: [Pressed(Nowhere)], focus: typed.focus, fields: fields.drop_first(1), is_finished: False, dt: 0.01 })
	(gone.applied, gone.number.is_editing()) == (Unchanged, False)
}

## A held Backspace repeats, and does nothing more after the edit ends.
expect {
	code = Seam.key_code(Backspace)
	hold = |state, dt| send(state, { input: { ..Seam.input, held: [code] }, events: [], is_finished: False, dt })
	down = send(click(begin, 3), { input: { ..Seam.input, held: [code], pressed: [code] }, events: [], is_finished: False, dt: 0.01 })
	waiting = hold(down, 0.3)
	repeated = hold(waiting, 0.2)
	([down, waiting, repeated, hold(repeated, 0.05)].map(shown), shown(hold(press(repeated, [Escape]), 1.0))) == (["3: -2.|", "3: -2.|", "3: -2|", "3: -|"], "no edit")
}

## A number shows at least one decimal place and at most three, also when it is large.
expect [4.0, -0.5, 1.125, 0.70710677, 12345.678, -0.0001, 1000000.0].map(NumberField.show) == ["4.0", "-0.5", "1.125", "0.707", "12345.678", "0.0", "1000000.0"]

# What a field of 86 pixels draws: its border, its background and its strings, with a bar for the caret.
drawn : State, U64 -> { border : Ui.Rgba, background : Ui.Rgba, text : Str }
drawn = |state, id| {
	field = fields.find_first(|each| each.id == id) ?? crash "drawn: no such field"
	node = state.number.view({ field, label: { str: "x", color: Ui.dark.success }, width: 86.0, buttons: Button.idle, focus: state.focus, theme: Ui.dark })
	text = node.build({ panel: |_, children| if (children.is_empty()) "|" else Str.join_with(children, ""), text: |each| each.str })
	match node {
		Panel(config, _) => { border: config.border.color, background: config.background, text }
		Text(_) => crash "drawn: a field is a Panel"
	}
}

## The field with the edit has the accent, a bad text the error colour, and the focus without an edit its own fill.
expect {
	{ accent, error, border, field, focus, .. } = Ui.dark
	open = click(begin, 1)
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
	long = type_text(click(begin, 1), "123456789")
	[long, press(long, List.repeat(Left, 12))].map(|state| drawn(state, 1).text) == ["x456789|", "x|4.0123"]
}
