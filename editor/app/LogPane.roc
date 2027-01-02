import PanelId
import Run
import editor.Editor
import ui.Button
import ui.Focus
import ui.Scroll
import ui.Tabs
import ui.Ui
import ui.Widget

## The Log tab of the lower Pane: what the build, the game and the Runner said. It
## stays at the last line until the person scrolls up, and it draws only the rows
## that show.
LogPane :: { scroll : Scroll, hidden : List(Run.Source) }.{

	Shown : { lines : List(Run.LogLine), lost : U64, why_empty : Str }

	start : LogPane
	start = { scroll: new_scroll, hidden: [PortMessage, Command] }

	## The ids that take the focus.
	focus_order : List(U64)
	focus_order = switches.map(|{ id, .. }| id).append(ids.list)

	update : LogPane, { input : Widget.Input(_, _), results : Widget.Results(_, _), events : List(Widget.Event), focus : Focus } -> LogPane
	update = |pane, { input, results, events, focus }| {
		clicked = switches.keep_if(|{ id, .. }| events.contains(Clicked(id)))
		{
			scroll: pane.scroll.update({ input, results, focus }),
			hidden: clicked.fold(pane.hidden, |hidden, { from, .. }| if (hidden.contains(from)) hidden.drop_if(|each| each == from) else hidden.append(from)),
		}
	}

	## Goes to the last line and stays there.
	to_end : LogPane -> LogPane
	to_end = |pane| { ..pane, scroll: new_scroll }

	## The pane in the whole of `room`.
	view : LogPane, { shown : Shown, room : { width : F32, height : F32 }, tabs : Tabs, theme : Editor.Theme, buttons : Button, focus : Focus } -> Ui.Node
	view = |{ scroll, hidden }, { shown, room, tabs, theme: { ui, .. }, buttons, focus }| {
		fill = { ..Ui.default_panel, width: Ui.grow, height: Ui.grow }
		style = Button.field_corners(ui)
		toggles = switches.map(|{ id, from, label }| buttons.tool({ id, label, look: if (hidden.contains(from)) Raised else Active, theme: style, focus }))
		head = Panel(
			{ ..Ui.default_panel, width: Ui.grow, height: Fixed(head_height), gap: gap },
			List.join([[tabs.view({ buttons, focus, theme: ui }), Panel(fill, [])], toggles]),
		)
		lines = shown.lines.drop_if(|line| hidden.contains(line.from))
		body = if lines.is_empty() {
			words = if (shown.lines.is_empty()) shown.why_empty else "The log has only Port messages and Commands. Turn them on above."
			Panel({ ..fill, id: ids.list, child_align: { x: Center, y: Center } }, [Text({ ..Ui.text_in(ui.fonts.text, { str: words, size: Body, color: ui.detail_text }), wrap: Words })])
		} else {
			gone = if (shown.lost > 0) [{ from: Runner, text: "${shown.lost.to_str()} older lines are gone." }] else []
			rows = rows_view(gone.concat(lines), { scroll, room: { width: room.width, height: room.height - head_height - gap }, ui })
			border = if (focus.is_on(ids.list)) { width: 1.0, color: ui.accent } else Ui.default_panel.border
			Panel({ ..fill, gap, border, radius: ui.radius.field, background: ui.field }, [rows, scroll.track({ ..ui, surface: ui.field })])
		}
		Panel({ ..fill, direction: Col, gap }, [head, body])
	}

	is_eq : _
}

ids = PanelId.log

switches : List({ id : U64, from : Run.Source, label : Str })
switches = [
	{ id: ids.ports, from: PortMessage, label: "Port messages" },
	{ id: ids.commands, from: Command, label: "Commands" },
]

new_scroll : Scroll
new_scroll = Scroll.new({ id: ids.list, thumb: ids.thumb, line: row_height * 3.0, stick: StickToBottom })

row_height : F32
row_height = 20.0

head_height : F32
head_height = 32.0

gap : F32
gap = 8.0

# The column with the source of a line.
source_width : F32
source_width = 84.0

rows_view : List(Run.LogLine), { scroll : Scroll, room : { width : F32, height : F32 }, ui : Ui.Theme } -> Ui.Node
rows_view = |lines, { scroll, room, ui }| {
	code = |str, color| Ui.text_in(ui.fonts.code, { str, size: Small, color })
	# Each character of the code font has the same width.
	columns = ((room.width - source_width - 32.0) / Ui.measure_text(code("0", ui.text)).width).max(20.0).to_u64_wrap()
	counts = lines.map(|{ text, .. }| row_count(text, columns))
	total = counts.fold(0, |sum, count| sum + count)
	most = (total.to_f32() * row_height - room.height).max(0.0)
	offset = if (scroll.is_stuck()) most else scroll.offset().min(most)
	first = (offset / row_height).to_u64_wrap()
	last = (first + (room.height / row_height).to_u64_wrap() + 2).min(total)
	drawn = lines.map2(counts, |line, count| { line, count }).fold(
		{ at: 0, rows: [] },
		|{ at, rows }, { line, count }| {
			end = at + count
			if end <= first or at >= last {
				return { at: end, rows }
			}
			parts = split(line.text, columns).map_with_index(|str, index| { at: at + index, source: if (index == 0) name_of(line.from) else "", str, from: line.from })
			{ at: end, rows: rows.concat(parts.keep_if(|part| part.at >= first and part.at < last)) }
		},
	).rows
	row = |{ source, str, from, .. }| {
		color = match from {
			Game => ui.text
			Runner => ui.accent
			Build | PortMessage | Command => ui.detail_text
		}
		Panel(
			{ ..Ui.default_panel, height: Fixed(row_height), width: Ui.grow, child_align: { x: Start, y: Center } },
			[Panel({ ..Ui.default_panel, width: Fixed(source_width) }, [Text(code(source, { ..ui.detail_text, a: 0.6 }))]), Text(code(str, color))],
		)
	}
	space = |count| if (count > 0) [Panel({ ..Ui.default_panel, height: Fixed(count.to_f32() * row_height) }, [])] else []
	Panel(
		{ ..Ui.default_panel, id: ids.list, direction: Col, width: Ui.grow, height: Ui.grow, pad: { left: 12.0, right: 0.0, top: 0.0, bottom: 0.0 }, overflow: Scroll({ x: 0.0, y: -offset }) },
		List.join([space(first), drawn.map(row), space(total - last)]),
	)
}

name_of : Run.Source -> Str
name_of = |from| match from {
	Build => "build"
	Game => "game"
	Runner => "runner"
	PortMessage => "port"
	Command => "command"
}

row_count : Str, U64 -> U64
row_count = |text, columns| if (text.count_utf8_bytes() <= columns) 1 else split(text, columns).len()

# Cuts a text after each `columns` characters.
split : Str, U64 -> List(Str)
split = |text, columns| {
	if text.count_utf8_bytes() <= columns {
		return [text]
	}
	cut = text.to_utf8().fold(
		{ parts: [], part: [], count: 0 },
		|{ parts, part, count }, byte| {
			is_start = byte < 0x80 or byte >= 0xC0
			if is_start and count == columns {
				{ parts: parts.append(part), part: [byte], count: 1 }
			} else {
				{ parts, part: part.append(byte), count: if (is_start) count + 1 else count }
			}
		},
	)
	cut.parts.append(cut.part).map(Str.from_utf8_lossy)
}
