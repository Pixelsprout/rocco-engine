import Bar
import Lines
import PanelId
import editor.Editor
import pf.Input
import pf.Key
import pf.QueryResults
import pf.Vocabulary exposing [Element]
import ui.Button
import ui.Card
import ui.Focus
import ui.MenuBar
import ui.TreeView
import ui.Ui
import ui.Widget

## The window while no Prefab is open: a message, and the Prefabs of the project
## to open one of them.
PickPane :: { buttons : Button, focus : Focus, menu : MenuBar, tree : TreeView, chosen : U64 }.{

	## `prefabs` may be empty, such as during a load.
	Context : { theme : Editor.Theme, folder : Str, message : Str, prefabs : List(Str), problems : List(Str), window : { width : F32, height : F32 } }

	Action : [Open(Str), Leave, SwitchTheme]

	start : PickPane
	start = { buttons: Button.idle, focus: Focus.on(PanelId.prefabs.list), menu: MenuBar.closed, tree: TreeView.new({ id: PanelId.prefabs.list, thumb: PanelId.prefabs.thumb }), chosen: 0 }

	## The context is the one of the last `view`.
	update : PickPane, { context : Context, input : Vocabulary.Input, results : Vocabulary.QueryResults, dt : F32 } -> { pane : PickPane, actions : List(Action) }
	update = |pane, { context, input, results, dt }| {
		{ prefabs, .. } = context
		shown = menus(context)
		pointer = pane.buttons.update({ input, results })
		list = if (prefabs.is_empty()) [] else [PanelId.prefabs.list, PanelId.prefabs.open]
		keys = pane.focus.update({ input, order: pane.menu.focus_order(shown).concat(list) })
		events = pointer.events.concat(keys.events)
		opened = pane.menu.update({ input, events, focus: keys.focus, menus: shown })
		moved = pane.tree.update({ rows: rows(context), selected: Selected(PanelId.prefab(pane.chosen)), input, results, events, focus: opened.focus, dt })
		chosen = match moved.selection {
			Selected(id) => prefabs.map_with_index(|_, place| place).find_first(|place| PanelId.prefab(place) == id) ?? pane.chosen
			Unchanged => pane.chosen
		}
		# Enter on the list opens the chosen row. A click there only chooses.
		is_open = events.contains(Clicked(PanelId.prefabs.open)) or keys.events.contains(Clicked(PanelId.prefabs.list))
		{
			pane: { buttons: pointer.buttons, focus: moved.focus, menu: opened.bar, tree: moved.tree, chosen },
			actions: List.join([
				if (is_open) prefabs.get(chosen).map_ok(|name| [Open(name)]) ?? [] else [],
				if (events.contains(Clicked(PanelId.leave.item))) [Leave] else [],
				if (events.contains(Clicked(PanelId.theme))) [SwitchTheme] else [],
			]),
		}
	}

	view : PickPane, { context : Context, icons : U32 } -> List(Element)
	view = |pane, { context, icons }| {
		{ theme, folder, message, prefabs, problems, window } = context
		ui = theme.ui
		text = |str, color| Ui.text_in(ui.fonts.text, { str, size: Body, color })
		inner = (window.width - 32.0).min(width) - ui.pad.card.left - ui.pad.card.right
		most = (window.height - Bar.height - 180.0).max(row_height)
		list = Panel(
			{ ..Ui.default_panel, width: Ui.grow, height: Fixed((prefabs.len().to_f32() * row_height).min(most)), gap: 6.0 },
			[
				pane.tree.view({ rows: rows(context), selected: Selected(PanelId.prefab(pane.chosen)), buttons: pane.buttons, theme: ui }),
				pane.tree.scrollbar(ui),
			],
		)
		chosen = prefabs.get(pane.chosen) ?? ""
		open = Ui.fit_text(text("Open ${chosen.drop_prefix("prefab/")}", ui.text), inner - 32.0).str
		choice = if prefabs.is_empty() {
			[]
		} else {
			[list, Panel(Ui.default_panel, [pane.buttons.tool({ id: PanelId.prefabs.open, label: open, look: Active, theme: ui, focus: pane.focus })])]
		}
		card = Panel({ ..Card.panel(ui), width: Fixed(inner + ui.pad.card.left + ui.pad.card.right) }, [Panel({ ..Ui.default_panel, direction: Col }, Lines.of(text(message, ui.text), inner))].concat(choice))
		titles = pane.menu.view({ menus: menus(context), buttons: pane.buttons, focus: pane.focus, theme: ui })
		label = Bar.project_label(ui, folder)
		room = (window.width - Ui.measure_text(label).width) / 2.0 - 32.0
		problem = Text(Ui.fit_text(Ui.text_in(ui.fonts.text, { str: Str.join_with(problems, " "), size: Small, color: ui.error }), room))
		root : Ui.Node
		root = Panel(
			{ ..Ui.default_panel, direction: Col, width: Ui.grow, height: Ui.grow, background: ui.window },
			[
				Panel({ ..Ui.default_panel, height: Fixed(Bar.height) }, []),
				Panel({ ..Ui.default_panel, width: Ui.grow, height: Ui.grow, child_align: { x: Center, y: Center } }, [card]),
				Bar.view({ theme, icons }, { center: [Text(label)], children: [titles, Panel({ ..Ui.default_panel, width: Ui.grow }, []), problem] }),
			],
		)
		[root.build({ panel: |config, children| Panel(config, children), text: |str| Text(str) })]
	}
}

width : F32
width = 460.0

# A row of a TreeView with its gap.
row_height : F32
row_height = 36.0

menus : PickPane.Context -> List(MenuBar.Menu)
menus = |{ theme, folder, .. }| [
	{ ..Bar.project_menu, items: if (folder == "") [] else Bar.project_menu.items },
	{ id: PanelId.menus.view, label: "View", items: [Bar.theme_item(theme)] },
]

rows : PickPane.Context -> List(TreeView.Row)
rows = |{ prefabs, theme, .. }| prefabs.map_with_index(|name, place| { id: PanelId.prefab(place), label: name, depth: 0, mark: theme.nodes.prefab, detail: "Prefab" })

context : PickPane.Context
context = { theme: Editor.dark, folder: "/a", message: "Choose one.", prefabs: ["prefab/inn", "prefab/yard"], problems: [], window: { width: 800.0, height: 600.0 } }

# One step with a click for each id, or with a key.
play : List([Click(U64), Tap(U16)]) -> List(PickPane.Action)
play = |turns| turns.fold(
	{ pane: PickPane.start, actions: [] },
	|{ pane, actions }, turn| {
		{ input, over } = match turn {
			Click(id) => { input: { ..Input.empty, pointer: { ..Input.empty.pointer, pressed: [0], released: [0] } }, over: [id] }
			Tap(code) => { input: { ..Input.empty, held: [code], pressed: [code] }, over: [] }
		}
		next = pane.update({ context, input, results: { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over } }, dt: 0.01 })
		{ pane: next.pane, actions: actions.concat(next.actions) }
	},
).actions

## The keys and the pointer open the chosen Prefab. A click on a row only chooses it.
expect {
	enter = Key.code(Enter)
	[
		play([Tap(enter)]),
		play([Tap(Key.code(Down)), Tap(enter)]),
		play([Click(PanelId.prefab(1))]),
		play([Click(PanelId.prefab(1)), Click(PanelId.prefabs.open)]),
	] == [[Open("prefab/inn")], [Open("prefab/yard")], [], [Open("prefab/yard")]]
}

## The bar goes back to the launcher and changes the UI theme.
expect play([Click(PanelId.menus.project), Click(PanelId.leave.item), Click(PanelId.menus.view), Click(PanelId.theme)]) == [Leave, SwitchTheme]
