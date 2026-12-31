import ui.Ui

## Breaks a text that can hold a path. The engine wraps a Text only at a space,
## and a path can have none.
Lines := [].{

	## One Text for each line of `room` pixels. A line also ends after a
	## separator of a path, and a part with no separator is cut.
	of : Ui.Text, F32 -> List(Ui.Node)
	of = |text, room| {
		is_wide = |str| Ui.measure_text({ ..text, str }).width > room
		bytes = text.str.to_utf8()
		ends = bytes.map_with_index(|byte, index| { byte, end: index + 1 }).keep_if(|{ byte, end }| end == bytes.len() or [' ', '/', '\\', '-', '_'].contains(byte)).map(|{ end, .. }| end)
		part = |from, end| Str.from_utf8_lossy(bytes.sublist({ start: from, len: end - from }))
		{ start, end: last, found } = ends.fold(
			{ start: 0, end: 0, found: [] },
			|{ start: from, end: to, found: before }, next| if to > from and is_wide(part(from, next).trim_end()) {
				{ start: to, end: next, found: before.append(part(from, to)) }
			} else {
				{ start: from, end: next, found: before }
			},
		)
		found.append(part(start, last)).map(|str| Text(Ui.fit_text({ ..text, str: str.trim_end() }, room)))
	}
}

strings : List(Ui.Node) -> List(Str)
strings = |nodes| nodes.join_map(|node| node.build({ panel: |_, children| children.join(), text: |text| [text.str] }))

code : Str -> Ui.Text
code = |str| Ui.text_in(Ui.dark.fonts.code, { str, size: Small, color: Ui.dark.text })

## A long path breaks after a separator and loses no character. A part with no separator is cut.
expect {
	path = "/home/pip/games/the-lighthouse-keeper-and-the-very-long-winter-night"
	broken = strings(Lines.of(code(path), 200.0))
	fits = broken.all(|str| Ui.measure_text(code(str)).width <= 200.0)
	cut = strings(Lines.of(code("/abcdefghijklmnopqrstuvwxyz"), 80.0))
	(Str.join_with(broken, ""), broken.len() > 1, fits, strings(Lines.of(code("one two"), 60.0)), cut.last().map_ok(|str| str.ends_with("..."))) == (path, True, True, ["one two"], Ok(True))
}
