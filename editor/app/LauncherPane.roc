import Bar
import Gallery
import Launcher
import Lines
import PanelId
import ProjectPath
import pf.Vocabulary exposing [Element]
import ui.Button
import ui.Card
import ui.Focus
import ui.Tabs
import ui.TextField
import ui.Ui
import ui.Widget

## Draws the launcher.
LauncherPane := [].{
	view : Launcher.View, { icons : U32 } -> List(Element)
	view = |shown, { icons }| {
		ui = shown.theme.ui
		{ pad, window, .. } = shown.layout
		{ menu, buttons, focus, .. } = shown.widgets
		titles = menu.view({ menus: shown.menus, buttons, focus, theme: ui })
		room = window.width - 82.0 - 110.0
		problem = line(ui, { str: Ui.fit_text(small(ui, Str.join_with(shown.problems, " ")), room).str, color: ui.error })
		root : Ui.Node
		root = Panel(
			# The tone map changes the clear colour of the Scene, and not this one.
			{ ..Ui.default_panel, direction: Col, width: Ui.grow, height: Ui.grow, background: ui.window },
			[
				Panel({ ..Ui.default_panel, height: Fixed(Bar.height) }, []),
				Panel({ ..Ui.default_panel, width: Ui.grow, height: Ui.grow, pad: Ui.pad_all(pad), gap: 20.0 }, content(shown)),
				Bar.view({ theme: shown.theme, icons }, { center: [], children: [titles, space, problem] }),
			],
		)
		[root.build({ panel: |config, children| Panel(config, children), text: |text| Text(text) })]
	}
}

ids = PanelId.launcher

space : Ui.Node
space = Panel({ ..Ui.default_panel, width: Ui.grow }, [])

column : Ui.PanelConfig
column = { ..Ui.default_panel, direction: Col, width: Ui.grow }

small : Ui.Theme, Str -> Ui.Text
small = |ui, str| Ui.text_in(ui.fonts.text, { str, size: Small, color: ui.detail_text })

code : Ui.Theme, Str -> Ui.Text
code = |ui, str| Ui.text_in(ui.fonts.code, { str, size: Small, color: ui.detail_text })

title : Ui.Theme, Str -> Ui.Text
title = |ui, str| Ui.text_in(ui.fonts.text, { str, size: Title, color: ui.text })

line : Ui.Theme, { str : Str, color : Ui.Rgba } -> Ui.Node
line = |ui, { str, color }| Text({ ..small(ui, str), color })

body : Ui.Theme, { str : Str, color : Ui.Rgba } -> Ui.Text
body = |ui, { str, color }| Ui.text_in(ui.fonts.text, { str, size: Body, color })

content : Launcher.View -> List(Ui.Node)
content = |shown| {
	ui = shown.theme.ui
	match shown.opening {
		Opening(path) => {
			words = [Text(body(ui, { str: "Opening ${path.name()}", color: ui.text }))].concat(Lines.of(code(ui, path.to_str()), shown.layout.width))
			[Panel({ ..column, height: Ui.grow, gap: 6.0, child_align: { x: Center, y: Center } }, words)]
		}
		_ => match (shown.layout.side, shown.form) {
			(Below, Form(_)) | (Below, New(_)) => [Panel({ ..column, child_align: { x: Center, y: Start } }, [Panel({ ..Card.panel(ui), width: Fit({ min: shown.layout.width.min(520.0), max: 0.0 }) }, form(shown))])]
			(Below, _) => [main(shown)]
			(Beside, _) => [main(shown), Panel({ ..Card.panel(ui), width: Fixed(Gallery.side_width) }, side(shown))]
		}
	}
}

main : Launcher.View -> Ui.Node
main = |shown| {
	parts = if shown.total == 0 {
		[Panel({ ..Ui.default_panel, height: Fixed(Gallery.row_height), child_align: { x: Start, y: Center } }, [Text(title(shown.theme.ui, "Projects"))]), first_run(shown)]
	} else {
		List.join([
			[head(shown), if (shown.count == 0) no_match(shown) else cards(shown), pages(shown)],
			if (shown.layout.side == Below) [strip(shown)] else [],
		])
	}
	Panel({ ..column, height: Ui.grow, gap: Gallery.gap }, parts)
}

button : Launcher.View, { id : U64, label : Str, look : Button.Look } -> Ui.Node
button = |{ theme, widgets: { buttons, focus, .. }, .. }, { id, label, look }| buttons.tool({ id, label, look, theme: theme.ui, focus })

# A button of the side card, as wide as the card.
wide_button : Launcher.View, { id : U64, label : Str, look : Button.Look } -> Ui.Node
wide_button = |{ theme, widgets: { buttons, focus, .. }, .. }, { id, label, look }| {
	colors = Button.themed(theme.ui, look)
	config = buttons.panel({ id, width: Ui.grow, theme: colors, focus })
	Panel({ ..config, height: Fixed(Gallery.row_height), child_align: { x: Center, y: Center }, pad: Ui.default_panel.pad }, [Widget.label(colors, label)])
}

head : Launcher.View -> Ui.Node
head = |shown| {
	{ theme, widgets, layout, query, count, total, search, .. } = shown
	ui = theme.ui
	noun = |number, { one, more }| "${number.to_str()} ${if (number == 1) one else more}"
	counted = if (query.trim() == "") noun(total, { one: "project", more: "projects" }) else noun(count, { one: "match", more: "matches" })
	# The text of an edit scrolls in the room of the field. At rest it is cut.
	narrow = Launcher.search_theme(ui)
	{ left, right, .. } = narrow.pad.field
	field = if (widgets.search.is_editing()) search else { ..search, text: Ui.fit_text(body(ui, { str: query, color: ui.text }), search.width - left - right - 2.0).str }
	input = widgets.search.view({ field, buttons: widgets.buttons, focus: widgets.focus, theme: narrow })
	clear = widgets.buttons.in_field({ id: ids.clear, label: "Clear", theme: ui, focus: widgets.focus })
	box = Panel(Ui.default_panel, if (query == "") [input] else [input, clear])
	name = Panel({ ..Ui.default_panel, pad: { left: 0.0, right: 12.0, top: 0.0, bottom: 0.0 } }, [Text(title(ui, "Projects"))])
	amount = Text(code(ui, counted))
	forms = [
		button(shown, { id: ids.new_form, label: if (layout.head == Tight) "New" else "New project", look: Raised }),
		button(shown, { id: ids.open_form, label: if (layout.head == Tight) "Open" else "Open project", look: Raised }),
	]
	row = |nodes| Panel({ ..Ui.default_panel, width: Ui.grow, height: Fixed(Gallery.row_height), gap: 8.0, child_align: { x: Start, y: Center } }, nodes)
	match layout.head {
		Wide => row([name, box, amount, space].concat(forms))
		Tight => Panel({ ..column, gap: 8.0 }, [row([name, amount, space].concat(forms)), box])
	}
}

cards : Launcher.View -> Ui.Node
cards = |shown| {
	{ layout, .. } = shown
	rows = shown.cards.chunks_of(layout.columns).map(|row| Panel({ ..Ui.default_panel, gap: Gallery.gap }, row.map(|each| card(shown, each))))
	Panel({ ..column, id: ids.cards, height: Fixed(layout.height), gap: Gallery.gap }, rows)
}

card : Launcher.View, Launcher.Card -> Ui.Node
card = |{ theme: { ui, .. }, layout, chosen, widgets: { buttons, focus, .. }, .. }, each| {
	{ id, path, opened, found, .. } = each
	state = if (chosen != Chosen(each)) Idle else if (focus.is_on(ids.cards)) Focused else Chosen
	theme = { ..ui, button: ui.surface, radius: { ..ui.radius, button: ui.radius.card } }
	inner = layout.card.width - 28.0
	time = code(ui, if (found == Missing) "Missing" else opened.short)
	name = Ui.fit_text(body(ui, { str: path.name(), color: ui.text }), inner - Ui.measure_text(time).width - 12.0)
	names = Panel(
		{ ..column, gap: 2.0, pad: { left: 4.0, right: 4.0, top: 0.0, bottom: 0.0 } },
		[
			Panel({ ..Ui.default_panel, width: Ui.grow, child_align: { x: Start, y: Center } }, [Text(name), space, Text(time)]),
			Text(Ui.fit_text_start(code(ui, path.parent().to_str()), inner)),
		],
	)
	Panel(
		{
			..buttons.choice({ id, width: Fixed(layout.card.width), theme, state }),
			height: Fixed(layout.card.height),
			direction: Col,
			child_align: { x: Start, y: Start },
			pad: Ui.pad_all(10.0),
			gap: 8.0,
		},
		[picture(ui, { path, found }), names],
	)
}

# Two letters on a colour that follows the path, so a project keeps its look.
picture : Ui.Theme, { path : ProjectPath, found : Launcher.Found } -> Ui.Node
picture = |ui, { path, found }| {
	fill = { ..column, height: Ui.grow, radius: 8.0, gap: 4.0, child_align: { x: Center, y: Center } }
	letters = |color| Text({ ..title(ui, path.letters()), size: 48.0, color })
	match fault(found) {
		Ok({ short, .. }) => Panel({ ..fill, background: ui.field, border: ui.border }, [letters(ui.detail_text), Text(body(ui, { str: short, color: ui.error }))])
		Err(NoFault) => Panel({ ..fill, background: color_of(path) }, [letters(Ui.srgb(0xeceef2))])
	}
}

colors_of_letters : List(U32)
colors_of_letters = [0x1f4e79, 0x6a3a84, 0x2f6650, 0x7a3d57, 0x3b3f8f, 0x24606b, 0x6b5a1e, 0x5a4632]

color_of : ProjectPath -> Ui.Rgba
color_of = |path| {
	hash = path.to_str().to_utf8().fold(7.U64, |sum, byte| (sum * 31 + byte.to_u64()).rem_by(9973))
	Ui.srgb(colors_of_letters.get(hash.rem_by(colors_of_letters.len())) ?? crash "color_of: the index is in the list")
}

pages : Launcher.View -> Ui.Node
pages = |shown| {
	ui = shown.theme.ui
	{ index, count } = shown.page
	step = |{ id, label, is_open }| if is_open {
		button(shown, { id, label, look: Flat })
	} else {
		sides = { ..ui.pad.button, top: 0.0, bottom: 0.0 }
		Panel({ ..Ui.default_panel, height: Fixed(Gallery.row_height), pad: sides, child_align: { x: Start, y: Center } }, [Text(body(ui, { str: label, color: ui.detail_text }))])
	}
	place = Panel({ ..Ui.default_panel, width: Fit({ min: 72.0, max: 0.0 }), child_align: { x: Center, y: Center } }, [Text(code(ui, "${(index + 1).to_str()} of ${count.to_str()}"))])
	parts = [step({ id: ids.previous, label: "Previous", is_open: index > 0 }), place, step({ id: ids.next, label: "Next", is_open: index + 1 < count })]
	Panel({ ..Ui.default_panel, width: Ui.grow, height: Fixed(Gallery.row_height), gap: 4.0, child_align: { x: Center, y: Center } }, if (count > 1) parts else [])
}

no_match : Launcher.View -> Ui.Node
no_match = |shown| {
	{ theme: { ui, .. }, layout, query, system, .. } = shown
	clear = button(shown, { id: ids.clear_query, label: "Clear the search", look: Raised })
	words = if ProjectPath.is_like(query) {
		path = ProjectPath.read(query, system).map_ok(ProjectPath.to_str) ?? query.trim()
		List.join([
			[Text(title(ui, "This folder is not in the list")), Text(Ui.fit_text_start(code(ui, path), layout.width - 40.0))],
			refusal(shown, layout.width.min(520.0)),
			[Panel({ ..Ui.default_panel, gap: 8.0 }, [button(shown, { id: ids.open_query, label: open_label(shown, "Open this folder"), look: Active }), clear])],
		])
	} else {
		name = Ui.fit_text(title(ui, query.trim()), layout.width - 250.0).str
		[Text(title(ui, "No project matches \"${name}\"")), Text(small(ui, "The search looks at the names and the folders.")), clear]
	}
	Panel({ ..column, height: Fixed(layout.height), gap: 12.0, child_align: { x: Center, y: Center } }, words)
}

open_label : Launcher.View, Str -> Str
open_label = |{ opening, .. }, label| match opening {
	Asking => "Opening ..."
	Making => "Making ..."
	_ => label
}

choose_label : Launcher.View -> Str
choose_label = |{ is_choosing, .. }| if (is_choosing) "Choosing ..." else "Choose folder..."

# The two cards of the first run.
first_run : Launcher.View -> Ui.Node
first_run = |shown| {
	is_tight = shown.layout.head == Tight
	width = if (is_tight) shown.layout.width else ((shown.layout.width - Gallery.gap) / 2.0).min(420.0)
	cards_of = [
		first_card(shown, { id: ids.new_form, width, name: "New project", says: "Make a folder with a game that runs and one starting Prefab." }),
		first_card(shown, { id: ids.open_form, width, name: "Open project", says: "Choose a folder that you have." }),
	]
	Panel({ ..Ui.default_panel, direction: if (is_tight) Col else Row, gap: Gallery.gap }, cards_of)
}

first_card : Launcher.View, { id : U64, width : F32, name : Str, says : Str } -> Ui.Node
first_card = |shown, { id, width, name, says }| {
	{ theme: { ui, .. }, widgets: { buttons, focus, .. }, .. } = shown
	theme = { ..ui, button: ui.surface, radius: { ..ui.radius, button: ui.radius.card } }
	config = buttons.panel({ id, width: Fixed(width), theme, focus })
	Panel(
		{ ..config, height: Fixed(if (shown.layout.head == Tight) 160.0 else 220.0), direction: Col, pad: Ui.pad_all(24.0), gap: 8.0, child_align: { x: Start, y: End }, border: ui.border },
		[Text(title(ui, name)), Text({ ..body(ui, { str: says, color: ui.detail_text }), wrap: Words })],
	)
}

side : Launcher.View -> List(Ui.Node)
side = |shown| {
	{ theme: { ui, .. }, form: opened, total, chosen, .. } = shown
	if opened != NoForm {
		return form(shown)
	}
	wrapped = |text| Text({ ..text, wrap: Words })
	match chosen {
		NoCard if total == 0 => [
			Card.caption(ui, "Projects"),
			wrapped(body(ui, { str: "A project is a game's folder with an assets folder in it.", color: ui.text })),
			wrapped(small(ui, "The Editor keeps the projects that you open in this list.")),
		]
		NoCard => [Text(small(ui, "No project is selected."))]
		Chosen({ path, last, opened: time, found, .. }) => {
			room = Gallery.side_width - ui.pad.card.left - ui.pad.card.right
			top = Widget.column(ui.gap.parts, Lines.of(title(ui, path.name()), room).concat(Lines.of(code(ui, path.to_str()), room)))
			remove = |look| wide_button(shown, { id: ids.remove, label: "Remove from the list", look })
			part = |name, str| Card.section({ theme: ui, title: name, gap: ui.gap.parts }, Lines.of(code(ui, str), room))
			match fault(found) {
				Ok({ long, .. }) => List.join([[top], [wrapped(body(ui, { str: long, color: ui.error })), remove(Raised)]])
				Err(NoFault) => [
					top,
					Card.rule(ui),
					part("Last Prefab", prefab_name(last)),
					part("Opened", time.long),
					Card.rule(ui),
					Widget.column(ui.gap.parts, [wide_button(shown, { id: ids.open, label: open_label(shown, "Open project"), look: Active }), remove(Flat)]),
				]
			}
		}
	}
}

prefab_name : [NoPrefab, Prefab(Str)] -> Str
prefab_name = |last| match last {
	Prefab(name) => name
	NoPrefab => "No Prefab yet"
}

# What is wrong with the folder of a card: `short` for its picture, `line` for the
# strip and `long` for the side card.
fault : Launcher.Found -> Try({ short : Str, line : Str, long : Str }, [NoFault])
fault = |found| match found {
	Project => Err(NoFault)
	Missing => Ok({ short: "Folder missing", line: "Folder missing", long: "There is no folder at this path now. Put it back, or remove the project from the list." })
	NoAssets => Ok({ short: "No assets folder", line: "No assets folder", long: "This folder has no assets folder in it now. Put it back, or remove the project from the list." })
	Unreadable(reason) => Ok({ short: "Folder not read", line: "Folder not read. ${reason}", long: "The Editor cannot look at this folder. ${reason}" })
}

# The chosen project of a window with no room for the side card.
strip : Launcher.View -> Ui.Node
strip = |shown| {
	{ theme: { ui, .. }, layout, chosen, .. } = shown
	parts = match chosen {
		NoCard => [Text(small(ui, "No project is selected."))]
		Chosen({ path, last, found, .. }) => {
			room = layout.width - (if (found == Project) 220.0 else 130.0)
			{ str, color } = match fault(found) {
				Ok(wrong) => { str: wrong.line, color: ui.error }
				Err(NoFault) => { str: prefab_name(last), color: ui.detail_text }
			}
			words = Widget.column(4.0, [Text(Ui.fit_text(body(ui, { str: path.name(), color: ui.text }), room)), Text(Ui.fit_text({ ..code(ui, str), color }, room))])
			remove = button(shown, { id: ids.remove, label: "Remove", look: Flat })
			List.join([[words, space, remove], if (found == Project) [button(shown, { id: ids.open, label: open_label(shown, "Open"), look: Active })] else []])
		}
	}
	Panel(
		{ ..Card.panel(ui), direction: Row, width: Ui.grow, height: Fixed(Gallery.strip_height), gap: 8.0, pad: { left: 16.0, right: 12.0, top: 0.0, bottom: 0.0 }, child_align: { x: Start, y: Center } },
		parts,
	)
}

form : Launcher.View -> List(Ui.Node)
form = |shown| match shown.form {
	NoForm => []
	New(fields) => new_form(shown, fields)
	Form(field) => {
		{ theme: { ui, .. }, widgets: { path, buttons, focus, .. }, .. } = shown
		refused = refusal(shown, field.width)
		List.join([
			[
				Text(title(ui, "Open project")),
				wide_button(shown, { id: ids.choose, label: choose_label(shown), look: Active }),
				Card.section({ theme: ui, title: "Or the path of its folder", gap: ui.gap.parts }, [path.view({ field, buttons, focus, theme: ui })]),
			],
			if (refused.is_empty()) [Text({ ..small(ui, "A project is a game's folder with an assets folder in it."), wrap: Words })] else refused,
			[
				Widget.row(
					8.0,
					[
						button(shown, { id: ids.submit, label: open_label(shown, "Open this path"), look: Raised }),
						button(shown, { id: ids.back, label: "Back", look: Flat }),
					],
				),
			],
		])
	}
}

new_form : Launcher.View, { name : TextField.Field, parent : TextField.Field, engine : [Released, Local(TextField.Field)], folder : Str } -> List(Ui.Node)
new_form = |shown, { name, parent, engine, folder }| {
	{ theme: { ui, .. }, widgets: { path, buttons, focus, .. }, .. } = shown
	input = |field| path.view({ field, buttons, focus, theme: ui })
	part = |str, nodes| Card.section({ theme: ui, title: str, gap: ui.gap.parts }, nodes)
	folder_input = |field, id| [input(field), Panel(Ui.default_panel, [button(shown, { id, label: choose_label(shown), look: Raised })])]
	{ selected, below } = match engine {
		Released => { selected: ids.released, below: [Text({ ..small(ui, "The last release, by URL. Roc loads it at the first build."), wrap: Words })] }
		Local(field) => { selected: ids.local, below: folder_input(field, ids.choose_copy) }
	}
	tabs = Tabs.new({ tabs: [{ id: ids.released, label: "Released" }, { id: ids.local, label: "Local copy" }], selected })
	List.join([
		[
			Text(title(ui, "New project")),
			part("Name", [input(name)]),
			part("Parent folder", folder_input(parent, ids.choose_parent)),
			part("New folder", Lines.of(code(ui, folder), name.width)),
			part("Engine packages", [tabs.view({ buttons, focus, theme: ui })].concat(below)),
		],
		refusal(shown, name.width),
		[
			Widget.row(
				8.0,
				[
					button(shown, { id: ids.submit, label: open_label(shown, "Make project"), look: Active }),
					button(shown, { id: ids.back, label: "Back", look: Flat }),
				],
			),
		],
	])
}

refusal : Launcher.View, F32 -> List(Ui.Node)
refusal = |shown, room| {
	{ theme: { ui, .. }, system, refusal: refused, .. } = shown
	says = |words| [Panel({ ..Ui.default_panel, direction: Col }, Lines.of(body(ui, { str: words, color: ui.error }), room))]
	match refused {
		NoRefusal => []
		NoPath => says("Choose a folder, or type its path.")
		NoHome => says(ProjectPath.advice(NoHome, system))
		NotFull => says(ProjectPath.advice(NotFull, system))
		At(path, Missing) => says("There is no folder at ${path.to_str()}.")
		At(path, NoAssets) if path.name() == "assets" => {
			label = Ui.fit_text(body(ui, { str: "Open ${path.parent().name()}", color: ui.text }), room - 24.0).str
			says("This is the assets folder. The project is the folder that holds it.").append(Panel(Ui.default_panel, [button(shown, { id: ids.holder, label, look: Raised })]))
		}
		At(path, NoAssets) => says("${path.to_str()} has no assets folder in it, so it is not a project.")
		At(path, Unreadable(reason)) => says("The Editor cannot look at ${path.to_str()}. ${reason}")
		At(_, Project) => []
		Wrong({ says: words, taken: Project(_) }) => says(words).append(Panel(Ui.default_panel, [button(shown, { id: ids.holder, label: "Open that project", look: Raised })]))
		Wrong({ says: words, .. }) => says(words)
	}
}

## The colour of a project follows its whole path.
expect color_of("/a/village") == color_of("/a/village") and color_of("/a/village") != color_of("/b/village")

## The letters read on each colour.
expect colors_of_letters.all(|hex| Ui.contrast(Ui.srgb(0xeceef2), Ui.srgb(hex)) >= 4.5)
