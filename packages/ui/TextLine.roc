import Button
import FieldBox
import Focus
import Font
import KeyRepeat
import Pen
import Seam
import Shortcut
import Ui
import Widget

## One line of text that a person edits: what TextField and NumberField share.
## At most one field has the edit.
TextLine :: { system : Widget.System, edit : [NoEdit, Edit(Typing)], repeat : KeyRepeat, shortcut : Shortcut }.{

	## `label` stands before the text, and `placeholder` in the place of an
	## empty one. `press` says what the press that starts
	## an edit does. A double click selects a word, or all if `press` does.
	Field : { id : U64, text : Str, placeholder : Str, label : List(Ui.Text), font : Ui.ThemeFont, width : F32, press : [PlacesCaret, SelectsAll] }

	Input(input, pointer) : { text : Str, pastes : List([Pasted(Str), TooLarge]), copies : List([Copied, Refused, TooLarge]), held : List(U16), pressed : List(U16), pointer : { x : F32, held : List(U8), released : List(U8), ..pointer }, ..input }

	Results(results, ui) : { ui : { corner : { x : F32, y : F32 }, ..ui }, ..results }

	new : Widget.System -> TextLine
	new = |system| { system, edit: NoEdit, repeat: KeyRepeat.idle, shortcut: Shortcut.idle }

	is_editing : TextLine -> Bool
	is_editing = |line| line.edit != NoEdit

	is_changed : TextLine -> Bool
	is_changed = |line| match line.edit {
		Edit(typing) => typing.is_changed
		NoEdit => False
	}

	current : TextLine, U64 -> Try(Str, [NoEdit])
	current = |line, id| match line.edit {
		Edit(typing) if typing.id == id => Ok(text_of(typing))
		_ => Err(NoEdit)
	}

	cancel : TextLine -> TextLine
	cancel = |line| { ..line, edit: NoEdit }

	## `applied` has the text now and the `first` one, from the start of the
	## edit. The two can be equal, if the person typed the same text again.
	## Enter and Tab keep an edit open while `accepts` refuses its text.
	update : TextLine, { input : Input(_, _), results : Results(_, _), events : List(Widget.Event), focus : Focus, fields : List(Field), accepts : (U64, Str -> Bool), is_finished : Bool, theme : Ui.Theme, dt : F32 } -> { line : TextLine, focus : Focus, applied : [Applied({ id : U64, text : Str, first : Str }), Unchanged], copies : List(Str) }
	update = |line, { input, results, events, focus, fields, accepts, is_finished, theme, dt }| {
		open = match line.edit {
			Edit(typing) => fields.find_first(|{ id, .. }| id == typing.id).map_ok(|field| { typing, field })
			NoEdit => Err(NotFound)
		}
		keys = line.repeat.update({ input, keys: if (open.is_ok()) editing_keys else [], dt })
		commanded = line.shortcut.update({ input, keys: [A, C, X].map(Seam.key_code), command: OfSystem(line.system) })
		is_shifted = Seam.is_down(input, [LeftShift, RightShift])
		is_shortcut = |key| !is_shifted and commanded.fired.contains(Seam.key_code(key))
		pointer = |field| {
			x: input.pointer.x,
			corner: results.ui.corner.x,
			is_pressed: events.contains(Pressed(Over(field.id))),
			is_held: Seam.is_button_held(input, Left),
			is_released: Seam.is_button_released(input, Left),
			is_shifted,
			dt,
		}
		ended = match open {
			Err(_) => { edit: NoEdit, focus, applied: Unchanged, copies: [] }
			Ok({ typing, field }) => {
				slot = slot_of(field, theme)
				pointed = point(finish_cut(typing, input.copies), { slot, now: pointer(field) })
				all = if (is_shortcut(A)) select_all(pointed) else pointed
				pasted = input.pastes.fold(
					insert(all, input.text),
					|typing_now, paste| match paste {
						Pasted(text) => insert(typing_now, one_line(text))
						TooLarge => typing_now
					},
				)
				modifiers = modifiers_of(line.system, input)
				typed = reveal(keys.fired.fold(pasted, |typing_now, code| press_key(typing_now, { code, modifiers })), slot)
				copied = selected(typed)
				is_cut = is_shortcut(X)
				is_copy = !copied.is_empty() and (is_cut or is_shortcut(C))
				last = finish({ ..typed, is_cut: is_copy and is_cut }, { reason: reason_to_end(typed.id, { input, events, focus, is_finished }), focus, accepts })
				{ edit: last.edit, focus: last.focus, applied: last.applied, copies: if (is_copy) [copied] else [] }
			}
		}
		# The Enter that ends an edit is also a click on the focused field.
		started = fields.find_first(
			|{ id, .. }| {
				is_tabbed = Seam.is_key_pressed(input, Tab) and ended.focus.is_on(id)
				(is_tabbed or events.contains(Clicked(id)) or events.contains(Pressed(Over(id)))) and !is_edit_of(line.edit, id)
			},
		)
		next = { ..line, repeat: keys.repeat, shortcut: commanded.shortcut }
		match (ended.edit, started) {
			(NoEdit, Ok(field)) => {
				edit = Edit(press_first(start(field), { slot: slot_of(field, theme), now: pointer(field) }))
				{ line: { ..next, edit }, focus: Focus.on(field.id), applied: ended.applied, copies: ended.copies }
			}
			_ => { line: { ..next, edit: ended.edit }, focus: ended.focus, applied: ended.applied, copies: ended.copies }
		}
	}

	## The box of a field. `is_bad` gives the text of an edit the error colour.
	view : TextLine, { field : Field, is_bad : (Str -> Bool), buttons : Button, focus : Focus, theme : Ui.Theme } -> Ui.Node
	view = |line, { field, is_bad, buttons, focus, theme }| {
		config = { ..FieldBox.config(theme), id: field.id, width: Fixed(field.width) }
		slot = slot_of(field, theme)
		is_empty = (line.current(field.id) ?? field.text).is_empty()
		hint = if (is_empty and !field.placeholder.is_empty()) [Text(Ui.fit_text(Ui.text_in(field.font, { str: field.placeholder, size: Body, color: theme.detail_text }), slot.room))] else []
		content = |parts| field.label.map(|text| Text(text)).append(Panel({ ..Ui.default_panel, child_align: { x: Start, y: Center } }, parts.concat(hint)))
		match line.edit {
			Edit(typing) if typing.id == field.id => {
				is_wrong = is_bad(text_of(typing))
				border = { width: 2.0, color: if (is_wrong) theme.error else theme.accent }
				Panel({ ..config, border }, content(parts_of(typing, { slot, theme, color: if (is_wrong) theme.error else theme.text, is_open: True })))
			}
			_ => {
				colors = { ..theme, button: theme.field }
				{ background, .. } = buttons.panel({ id: field.id, width: Fixed(field.width), theme: colors, focus })
				Panel({ ..config, background }, content(parts_of(start(field), { slot, theme, color: theme.text, is_open: False })))
			}
		}
	}

	## Two TextLines are equal when their states are equal.
	is_eq : _

	## The text of the edit in a test: `[` is the anchor and `|` the caret.
	inspect : TextLine -> Str
	inspect = |line| match line.edit {
		NoEdit => "no edit"
		Edit({ id, bytes, caret, anchor, .. }) => {
			part = |from, to| Str.from_utf8_lossy(bytes.sublist({ start: from, len: to - from }))
			marked =
				if caret == anchor {
					"${part(0, caret)}|${part(caret, bytes.len())}"
				} else if anchor < caret {
					"${part(0, anchor)}[${part(anchor, caret)}|${part(caret, bytes.len())}"
				} else {
					"${part(0, caret)}|${part(caret, anchor)}[${part(anchor, bytes.len())}"
				}
			"${id.to_str()}: ${marked}"
		}
	}
}

# `caret`, `anchor` and `left` are byte offsets at the start of a character or
# at the end. The selection goes from `anchor` to `caret`. `left` is the first
# character that shows. `is_changed` is true once the person put in or removed a
# character, also if the text is the first one again. `is_cut` waits for the result of the Copy.
Typing : {
	id : U64,
	first : Str,
	press : [PlacesCaret, SelectsAll],
	bytes : List(U8),
	caret : U64,
	anchor : U64,
	left : U64,
	is_changed : Bool,
	is_cut : Bool,
	drag : [NoDrag, Dragging({ text_x : F32, wait : F32 })],
	tap : [NoTap, Tap({ x : F32, wait : F32 })],
}

# The font of a field, where its text starts and how much room the text has.
Slot : { font : Ui.ThemeFont, start : F32, room : F32 }

PointerNow : { x : F32, corner : F32, is_pressed : Bool, is_held : Bool, is_released : Bool, is_shifted : Bool, dt : F32 }

Modifiers : { shift : Bool, word : Bool, line : Bool, system : Widget.System }

caret_width : F32
caret_width = 2.0

double_click_seconds : F32
double_click_seconds = 0.4

double_click_reach : F32
double_click_reach = 4.0

# A drag past an edge of the field scrolls by one character in this time.
scroll_seconds : F32
scroll_seconds = 0.04

editing_keys : List(U16)
editing_keys = [Backspace, Delete, Left, Right, Home, End, Up, Down].map(Seam.key_code)

# The caret stands in the last pixels before its character, so it needs room in
# front of the first one.
slot_of : TextLine.Field, Ui.Theme -> Slot
slot_of = |{ label, font, width, .. }, theme| {
	labels = label.fold(0.0, |sum, text| sum + Ui.measure_text(text).width + FieldBox.gap)
	from = theme.pad.field.left + labels + caret_width
	{ font, start: from, room: width - from - theme.pad.field.right }
}

# All the text is selected.
start : TextLine.Field -> Typing
start = |{ id, text, press, .. }| {
	bytes = text.to_utf8()
	{ id, first: text, press, bytes, caret: bytes.len(), anchor: 0, left: 0, is_changed: False, is_cut: False, drag: NoDrag, tap: NoTap }
}

is_edit_of : [NoEdit, Edit(Typing)], U64 -> Bool
is_edit_of = |edit, id| match edit {
	Edit(typing) => typing.id == id
	NoEdit => False
}

text_of : Typing -> Str
text_of = |typing| Str.from_utf8_lossy(typing.bytes)

modifiers_of : Widget.System, { held : List(U16), pressed : List(U16), ..input } -> Modifiers
modifiers_of = |system, input| {
	alt = Seam.is_down(input, [LeftAlt, RightAlt])
	shift = Seam.is_down(input, [LeftShift, RightShift])
	if system == MacOS {
		{ shift, word: alt, line: Seam.is_down(input, [LeftSuper, RightSuper]), system }
	} else {
		{ shift, word: Seam.is_down(input, [LeftControl, RightControl]) and !alt, line: False, system }
	}
}

# The start of the character before a place, and of the one after it.
before : List(U8), U64 -> U64
before = |bytes, at| bytes.take_first(at).find_last_index(|byte| !Pen.is_inside(byte)) ?? 0

after : List(U8), U64 -> U64
after = |bytes, at| match bytes.drop_first(at + 1).find_first_index(|byte| !Pen.is_inside(byte)) {
	Ok(more) => at + 1 + more
	Err(_) => bytes.len()
}

# A character outside ASCII counts as a letter. Its bytes are all of one kind,
# so a place between two kinds is never inside a character.
kind_of : U8 -> [Space, Letter, Mark]
kind_of = |byte| {
	lower = byte.bitwise_or(0x20)
	if byte == ' ' {
		Space
	} else if byte >= 0x80 or byte == '_' or (byte >= '0' and byte <= '9') or (lower >= 'a' and lower <= 'z') {
		Letter
	} else {
		Mark
	}
}

# The two ends of the run of one kind that goes on from a place.
run_right : List(U8), U64 -> U64
run_right = |bytes, at| match bytes.get(at) {
	Ok(byte) => bytes.drop_first(at).find_first_index(|each| kind_of(each) != kind_of(byte)).map_ok(|more| at + more) ?? bytes.len()
	Err(_) => at
}

run_left : List(U8), U64 -> U64
run_left = |bytes, at| match bytes.take_first(at).last() {
	Ok(byte) => bytes.take_first(at).find_last_index(|each| kind_of(each) != kind_of(byte)).map_ok(|index| index + 1) ?? 0
	Err(_) => at
}

skip_right : List(U8), U64 -> U64
skip_right = |bytes, at| if (bytes.get(at) == Ok(' ')) run_right(bytes, at) else at

word_left : List(U8), U64 -> U64
word_left = |bytes, at| run_left(bytes, if (bytes.take_first(at).last() == Ok(' ')) run_left(bytes, at) else at)

# Windows goes to the start of the next word, and the others to the end of one.
word_right : List(U8), { at : U64, system : Widget.System } -> U64
word_right = |bytes, { at, system }| if system == Windows {
	skip_right(bytes, if (bytes.get(at) == Ok(' ')) at else run_right(bytes, at))
} else {
	run_right(bytes, skip_right(bytes, at))
}

span : Typing -> { low : U64, high : U64 }
span = |{ caret, anchor, .. }| { low: caret.min(anchor), high: caret.max(anchor) }

selected : Typing -> Str
selected = |typing| {
	{ low, high } = span(typing)
	Str.from_utf8_lossy(typing.bytes.sublist({ start: low, len: high - low }))
}

select_all : Typing -> Typing
select_all = |typing| { ..typing, anchor: 0, caret: typing.bytes.len() }

# The bytes after `low` change, so a `left` past it could point inside a character.
put : Typing, { low : U64, high : U64, new : List(U8) } -> Typing
put = |typing, { low, high, new }| {
	at = low + new.len()
	{
		..typing,
		bytes: List.join([typing.bytes.take_first(low), new, typing.bytes.drop_first(high)]),
		caret: at,
		anchor: at,
		left: typing.left.min(low),
		is_changed: typing.is_changed or low < high or !new.is_empty(),
	}
}

insert : Typing, Str -> Typing
insert = |typing, text| if text.is_empty() {
	typing
} else {
	{ low, high } = span(typing)
	put(typing, { low, high, new: text.to_utf8() })
}

# A line break and a tab become a space. The other control characters go.
one_line : Str -> Str
one_line = |text| {
	spaced = ["\r\n", "\r", "\n", "\t", "\u(85)", "\u(2028)", "\u(2029)"].fold(text, |each, mark| Str.join_with(each.split_on(mark), " "))
	Str.from_utf8_lossy(spaced.to_utf8().keep_if(|byte| byte >= 0x20 and byte != 0x7F))
}

# The Copy of a cut answers in the next step, before any other edit.
finish_cut : Typing, List([Copied, Refused, TooLarge]) -> Typing
finish_cut = |typing, copies| if typing.is_cut and !copies.is_empty() and copies.all(|copy| copy == Copied) {
	{ low, high } = span(typing)
	put({ ..typing, is_cut: False }, { low, high, new: [] })
} else {
	{ ..typing, is_cut: False }
}

press_key : Typing, { code : U16, modifiers : Modifiers } -> Typing
press_key = |typing, { code, modifiers: { shift, word, line, system } }| {
	{ bytes, caret, .. } = typing
	{ low, high } = span(typing)
	to_left = if (line) 0 else if (word) word_left(bytes, caret) else before(bytes, caret)
	to_right = if (line) bytes.len() else if (word) word_right(bytes, { at: caret, system }) else after(bytes, caret)
	is_jump = word or line
	move = |to| { ..typing, caret: to, anchor: if (shift) typing.anchor else to }
	is_key = |key| code == Seam.key_code(key)
	if is_key(Backspace) {
		put(typing, if (low < high) { low, high, new: [] } else { low: to_left, high: caret, new: [] })
	} else if is_key(Delete) {
		put(typing, if (low < high) { low, high, new: [] } else { low: caret, high: to_right, new: [] })
	} else if is_key(Left) {
		move(if (low < high and !shift and !is_jump) low else to_left)
	} else if is_key(Right) {
		move(if (low < high and !shift and !is_jump) high else to_right)
	} else if is_key(Home) or (is_key(Up) and system == MacOS) {
		move(0)
	} else if is_key(End) or (is_key(Down) and system == MacOS) {
		move(bytes.len())
	} else {
		typing
	}
}

# Where each character that shows starts, and where the last one ends. The last
# stop can be outside the room.
stops : Typing, Slot -> List({ at : U64, x : F32 })
stops = |{ bytes, left, .. }, { font, room, .. }| {
	scale = font.body / Font.bake_size
	{ pen, found } = bytes.drop_first(left).fold_with_index_until(
		{ pen: Pen.start(Font.face(font.face)), found: [] },
		|walked, byte, index| if Pen.is_inside(byte) {
			Continue(walked)
		} else {
			stop = { at: left + index, x: walked.pen.kerned(byte).x() * scale }
			next = { pen: walked.pen.byte(byte), found: walked.found.append(stop) }
			if (stop.x > room) Break(next) else Continue(next)
		},
	)
	match found.last() {
		Ok(last) if last.x > room => found
		_ => found.append({ at: bytes.len(), x: pen.x() * scale })
	}
}

# Scrolls just far enough to show the caret, and leaves no room empty while text
# is out of sight on the left. A selection of all the text scrolls nothing.
reveal : Typing, Slot -> Typing
reveal = |typing, { font, room, .. }| {
	{ bytes, caret, anchor, .. } = typing
	face = Font.face(font.face)
	scale = font.body / Font.bake_size
	first_shown = |end| {
		var $at = end
		var $is_full = False
		while $at > 0 and !$is_full {
			next = before(bytes, $at)
			if Pen.width(face, bytes.sublist({ start: next, len: end - next })) * scale > room {
				$is_full = True
			} else {
				$at = next
			}
		}
		$at
	}
	full = typing.left.min(first_shown(bytes.len()))
	is_all = anchor == 0 and caret == bytes.len()
	{ ..typing, left: if (is_all) full else full.max(first_shown(caret)).min(caret) }
}

# The press that starts an edit. A later one always places the caret.
press_first : Typing, { slot : Slot, now : PointerNow } -> Typing
press_first = |typing, { slot, now }| if now.is_pressed and typing.press == SelectsAll {
	{ ..typing, tap: Tap({ x: now.x, wait: double_click_seconds }) }
} else {
	point(typing, { slot, now })
}

point : Typing, { slot : Slot, now : PointerNow } -> Typing
point = |typing, { slot, now }| {
	tap = match typing.tap {
		Tap({ x, wait }) if wait > now.dt => Tap({ x, wait: wait - now.dt })
		_ => NoTap
	}
	if now.is_pressed {
		text_x = now.corner + slot.start
		first = { x: now.x, wait: double_click_seconds }
		is_second = match tap {
			Tap({ x, .. }) => (x - now.x).abs() < double_click_reach
			NoTap => False
		}
		if is_second {
			{ ..select_word(typing, { slot, x: now.x - text_x }), tap: NoTap, drag: NoDrag }
		} else {
			caret = nearest(typing, { slot, x: now.x - text_x })
			{
				..typing,
				caret,
				anchor: if (now.is_shifted) typing.anchor else caret,
				tap: Tap(first),
				# A tap ends in the step of its press and is no drag.
				drag: if (now.is_held) Dragging({ text_x, wait: 0.0 }) else NoDrag,
			}
		}
	} else {
		match typing.drag {
			Dragging({ text_x, wait }) if now.is_held or now.is_released => {
				moved = drag_to(typing, { slot, x: now.x - text_x, wait: wait - now.dt })
				{ ..typing, caret: moved.caret, tap, drag: if (now.is_held) Dragging({ text_x, wait: moved.wait }) else NoDrag }
			}
			_ => { ..typing, tap, drag: NoDrag }
		}
	}
}

inside_stops : Typing, Slot -> List({ at : U64, x : F32 })
inside_stops = |typing, slot| stops(typing, slot).keep_if(|stop| stop.x <= slot.room)

nearest : Typing, { slot : Slot, x : F32 } -> U64
nearest = |typing, { slot, x }| inside_stops(typing, slot).fold(
	{ at: typing.left, x: 0.0 },
	|best, stop| if ((stop.x - x).abs() < (best.x - x).abs()) stop else best,
).at

drag_to : Typing, { slot : Slot, x : F32, wait : F32 } -> { caret : U64, wait : F32 }
drag_to = |typing, { slot, x, wait }| {
	edge = nearest(typing, { slot, x })
	if x >= 0.0 and x <= slot.room {
		{ caret: edge, wait: 0.0 }
	} else if wait > 0.0 {
		{ caret: edge, wait }
	} else {
		{ caret: if (x < 0.0) before(typing.bytes, edge) else after(typing.bytes, edge), wait: scroll_seconds }
	}
}

select_word : Typing, { slot : Slot, x : F32 } -> Typing
select_word = |typing, { slot, x }| {
	{ bytes, press, .. } = typing
	if bytes.is_empty() or press == SelectsAll {
		select_all(typing)
	} else {
		under = inside_stops(typing, slot).find_last(|stop| stop.x <= x).map_ok(|stop| stop.at) ?? typing.left
		at = under.min(before(bytes, bytes.len()))
		{ ..typing, anchor: run_left(bytes, after(bytes, at)), caret: run_right(bytes, at) }
	}
}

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

finish : Typing, { reason : [Stay, Cancel, Leave, Apply], focus : Focus, accepts : (U64, Str -> Bool) } -> { edit : [NoEdit, Edit(Typing)], focus : Focus, applied : [Applied({ id : U64, text : Str, first : Str }), Unchanged] }
finish = |typing, { reason, focus, accepts }| {
	{ id, first, .. } = typing
	own = Focus.on(id)
	text = text_of(typing)
	is_accepted = accepts(id, text)
	is_good = text == first or is_accepted
	applied = if (typing.is_changed and is_accepted) Applied({ id, text, first }) else Unchanged
	match reason {
		Stay => { edit: Edit(typing), focus, applied: Unchanged }
		Cancel => { edit: NoEdit, focus: own, applied: Unchanged }
		Leave => { edit: NoEdit, focus: if (focus == own) Focus.none else focus, applied }
		Apply => if (is_good) { edit: NoEdit, focus, applied } else { edit: Edit(typing), focus: own, applied }
	}
}

Part : { from : U64, to : U64, x : F32, end : F32, look : [Plain, Marked], glyphs : [Known, Missing] }

# The caret or its empty room, then the text in parts. Each part is as wide as
# its place in the line, so a caret or a selection moves no character.
parts_of : Typing, { slot : Slot, theme : Ui.Theme, color : Ui.Rgba, is_open : Bool } -> List(Ui.Node)
parts_of = |typing, { slot, theme, color, is_open }| {
	{ bytes, caret, left, .. } = typing
	{ low, high } = if (is_open) span(typing) else { low: 0, high: 0 }
	is_caret = |at| is_open and low == high and at == caret
	# A field without the edit gives its whole text, so a test or a Bridge script
	# can read it. The box clips it.
	places = stops(typing, if (is_open) slot else { ..slot, room: 1.0e9 })
	parts : List(Part)
	parts = places.map2(places.drop_first(1), |a, b| { a, b }).fold(
		[],
		|found, { a, b }| {
			byte = bytes.get(a.at) ?? '?'
			part = {
				from: a.at,
				to: b.at,
				x: a.x,
				end: b.x,
				look: if (a.at >= low and a.at < high) Marked else Plain,
				glyphs: if (byte >= Font.first and byte <= Font.last) Known else Missing,
			}
			match found.last() {
				Ok(last) if last.glyphs == Known and part.glyphs == Known and last.look == part.look and !is_caret(part.from) => found.drop_last(1).append({ ..last, to: part.to, end: part.end })
				_ => found.append(part)
			}
		},
	)
	height = Fixed(slot.font.body)
	bar = |at| Panel({ ..Ui.default_panel, width: Fixed(caret_width), height, background: if (is_caret(at)) color else Ui.default_panel.background }, [])
	drawn = |{ from, to, x, end, look, glyphs }| {
		is_followed = is_caret(to)
		width = Fixed((end - x - (if (is_followed) caret_width else 0.0)).max(1.0))
		{ ink, background } = match look {
			Marked => { ink: theme.on_accent, background: theme.accent }
			Plain => { ink: color, background: Ui.default_panel.background }
		}
		child = match glyphs {
			Known => Text(Ui.text_in(slot.font, { str: Str.from_utf8_lossy(bytes.sublist({ start: from, len: to - from })), size: Body, color: ink }))
			Missing => Panel({ ..Ui.default_panel, width: Fixed((end - x - 3.0).max(3.0)), height: Fixed(slot.font.body * 0.6), border: { width: 1.0, color: ink } }, [])
		}
		part = Panel({ ..Ui.default_panel, width, height, child_align: { x: if (glyphs == Known) Start else Center, y: Center }, background }, [child])
		if (is_followed) [part, bar(to)] else [part]
	}
	[bar(left)].concat(parts.join_map(drawn))
}

# An edit of `text` with the caret after `at` bytes.
typing_at : Str, U64 -> Typing
typing_at = |text, at| { ..start({ id: 1, text, placeholder: "", label: [], font: Ui.dark.fonts.text, width: 120.0, press: PlacesCaret }), caret: at, anchor: at }

## The caret goes over a whole character of one, two, three or four bytes, both ways.
expect {
	bytes = "a\u(e9)\u(4e2d)\u(1f600)".to_utf8()
	walk = |from, next| List.repeat({}, 5).fold([from], |seen, _| seen.append(next(bytes, seen.last() ?? from)))
	(walk(0, after), walk(10, before)) == ([0, 1, 3, 6, 10, 10], [10, 6, 3, 1, 0, 0])
}

## A word ends at a space and at a mark. An underscore, a digit and a character outside ASCII belong to a word.
expect {
	bytes = "a_1\u(e9) -- b".to_utf8()
	right = |system| [0, 5, 6].map(|at| word_right(bytes, { at, system }))
	([MacOS, Windows].map(right), [5, 6, 8, 10].map(|at| word_left(bytes, at))) == ([[5, 8, 8], [6, 6, 9]], [0, 0, 6, 9])
}

## A change of the text moves `left` back to the change, so it stays at the start of a character.
expect {
	changed = |low, high| put({ ..typing_at("The old inn", 11), left: 6 }, { low, high, new: "\u(4e2d)".to_utf8() }).left
	[changed(1, 11), changed(6, 11), changed(9, 11)] == [1, 6, 6]
}

## An edit that puts the first text back is still a change, so the field can compare its real value.
expect {
	done = |typing| finish(typing, { reason: Apply, focus: Focus.on(1), accepts: |_, _| True }).applied
	same = insert(select_all(typing_at("4.0", 3)), "4.0")
	(done(same), done(typing_at("4.0", 3))) == (Applied({ id: 1, text: "4.0", first: "4.0" }), Unchanged)
}
