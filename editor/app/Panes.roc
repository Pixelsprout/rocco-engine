import Arrange
import Bar
import FreeCamera
import Handle
import LogPane
import Marks
import Nodes
import PanelId
import Placement
import PropertiesCard
import Run
import Saves
import ScenePane
import SideCard
import ValueRows
import editor.Assets
import editor.Editor
import editor.Filter
import editor.Properties
import editor.Shell
import editor.Tree
import linalg.Vec3
import pf.Image
import pf.Input
import pf.Key
import pf.MouseButton
import pf.Prefab
import pf.Vocabulary exposing [Command, Element]
import ui.Button
import ui.Card
import ui.Focus
import ui.MenuBar
import ui.NumberField
import ui.Scroll
import ui.Split
import ui.Tabs
import ui.TextField
import ui.TreeView
import ui.Ui
import ui.Widget

## Builds the layout and routes the hits of its Panels. The app names each
## Panel by its PanelId, so no route depends on the place or the order.
Panes := [].{

	## `Root` is the open Prefab, which the person edits. `Source` is one that it
	## places. The parent keeps the edits of the Root and their undo meanwhile.
	Document : [Root, Source({ node_count : U64, parent : Shell })]

	## What the camera can go to.
	Framing : [Whole, OneNode({ path : Editor.Path, center : Vec3.Vec3, reach : F32 })]

	## What the person has picked in the app's own controls. `framed` is the node
	## that the camera shows since the last framing, until the camera moves.
	## `marks` are the kinds of nodes that have a mark in the Scene. `colliders` says
	## if each Collider shows its size, and not only the selected one. `axes` and
	## `origin` say how the Handle sits on the selected node.
	Controls : { mode : PropertiesCard.Mode, axes : ScenePane.Axes, origin : Handle.Origin, marks : List(Marks.Kind), colliders : [Shown, Hidden], framed : [NoNode, Framed(Editor.Path)] }

	## The state of the widgets. `focus` moves along the menu titles, the filter
	## of the Tree, the Tree and the fields of the Properties card, `name` first,
	## and then the Assets Pane. `card` scrolls the Properties card. `split` has
	## the handle between the Tree and the Scene pane, and `scene_split` the one
	## between the Scene pane and the lower Pane, which has the tabs `lower`: the
	## Assets Pane and the log of the run.
	Widgets : { buttons : Button, focus : Focus, menu : MenuBar, name : TextField, number : NumberField, card : Scroll, tree_filter : Filter, tree : TreeView, split : Split, scene_split : Split, lower : Tabs, assets : Assets, log : LogPane }

	## What the Scene pane has: the open Prefab, or words that say why there is
	## none.
	Stage : [Shows, Says(Str)]

	Project : { folder : Str, root : [NoPrefab, Prefab(Str)] }

	Context : {
		project : Project,
		stage : Stage,
		assets : List(Editor.Asset),
		pictures : Assets.Pictures,
		shell : Shell.View,
		document : Document,
		controls : Controls,
		facts : Try(Nodes.Facts, [NotOne]),
		sources : List(Nodes.Source),
		placement : Placement.View,
		saves : Saves.View,
		history : History,
		placeable : [Nothing, Asset(Str)],
		note : [NoNote, Note(Str)],
		problems : List(Str),
		run : Run.View,
	}

	## The names of the edits that Undo and Redo would change.
	History : { undo : [Nothing, Edit(Str)], redo : [Nothing, Edit(Str)] }

	Action : [PickMode(PropertiesCard.Mode), SetAxes(ScenePane.Axes), SetOrigin(Handle.Origin), SwitchMarks(Marks.Kind), SwitchColliders, Frame(Framing), OpenSource(Str), ReturnToRoot]

	start : Controls
	start = {
		mode: Select,
		axes: Local,
		origin: Center,
		# A Prefab can keep its data in many Markers at one place.
		marks: [Light, Speaker],
		colliders: Hidden,
		framed: NoNode,
	}

	new : Widget.System -> Widgets
	new = |system| {
		buttons: Button.idle,
		focus: Focus.none,
		menu: MenuBar.closed,
		name: TextField.new(system),
		number: NumberField.new(system),
		tree_filter: Filter.new(system),
		tree: TreeView.new({ id: PanelId.tree, thumb: PanelId.tree_thumb }),
		# The first Tree column is 291 of the 1440 pixels of the first window.
		split: Split.new({ handle: PanelId.split, axis: Row, ratio: 291.0 / (1440.0 - Split.handle_size), min: { first: 207.0, second: 540.0 } }),
		# The Scene pane has 560 of the 900 pixels of the first window. At its
		# least size it still has room for the mode rail and the capsule.
		scene_split: Split.new({ handle: PanelId.scene_split, axis: Col, ratio: 587.0 / (856.0 - Split.handle_size), min: { first: 267.0, second: 150.0 } }),
		card: SideCard.new({}),
		lower: lower_tabs(PanelId.lower.assets),
		log: LogPane.start,
		assets: Assets.init({ system, ids: PanelId.assets }).model,
	}

	## The widgets for another Prefab. The sizes of the Panes, the log and the Assets
	## Pane with its focus stay.
	renew : Widgets, { system : Widget.System, assets : List(Editor.Asset) } -> Widgets
	renew = |{ split, scene_split, lower, log, assets: browser, focus, buttons, .. }, { system, assets }| {
		is_kept = browser.focus_order({ assets, target: NoTarget }).any(|id| focus.is_on(id))
		{ ..new(system), split, scene_split, lower, log, assets: browser, buttons, focus: if (is_kept) focus else Focus.none }
	}

	## Puts the focus on the grid of the Assets Pane, for a project with no open
	## Prefab.
	on_assets : Widgets -> Widgets
	on_assets = |widgets| { ..widgets, focus: Focus.on(PanelId.assets.grid) }

	## Opens the Log tab at its last line.
	show_log : Widgets -> Widgets
	show_log = |widgets| { ..widgets, lower: lower_tabs(PanelId.lower.log), log: widgets.log.to_end() }

	## Gives the clicks of the pointer and the keys, what the person did in the
	## Tree, the name or the number that they typed and what the Assets Mod asks
	## for. The context is the one that the last `view` drew. `is_saving` ends the
	## edit of a field, so the save holds it. During a drag of a row, only the Tree
	## has the keys. While `is_handled`, a drag of the Handle has them. `refused`
	## says why a typed text did not apply.
	update : { context : Context, widgets : Widgets, input : Vocabulary.Input, results : Vocabulary.QueryResults, is_handled : Bool, is_saving : Bool, dt : F32 } -> { widgets : Widgets, events : List(Widget.Event), tree : Tree.Input, typed : Properties.Input, refused : List(Str), drop : Arrange.Drop, asked : List(Editor.Command), commands : List(Command) }
	update = |{ context, widgets: { buttons, focus, menu, name, number, card, tree_filter, tree, split, scene_split, lower, assets, log }, input: given, results, is_handled, is_saving, dt }| {
		no_keys = { ..given, pressed: [], held: [], text: "" }
		for_tree = if (is_handled) no_keys else given
		input = if (is_handled or tree.is_dragging()) no_keys else given
		shown = menus(context)
		theme = theme_of(context)
		around = around_of(context)
		{ names, values } = match context.shell.properties {
			NotOne => { names: [], values: { numbers: [], words: [], order: [] } }
			Node(shown_node) => { names: [PropertiesCard.name_field(shown_node.node, theme.ui)], values: PropertiesCard.values(shown_node, around) }
		}
		{ numbers, words, order } = values
		fields = numbers.map(|each| each.field)
		texts = names.concat(words.map(|each| each.field))
		{ rows, selected } = tree_rows(context)
		# An open menu uses the arrows, so Tab does not start an edit under it.
		tabbed = if (menu.is_open()) [] else List.join([
			names.map(|field| field.id),
			order,
			lower.focus_order(),
			if (is_on_log(lower)) LogPane.focus_order else assets.focus_order({ assets: context.assets, target: target_of(context) }),
		])
		pointer = buttons.update({ input, results })
		# The left button gives its own event. A press of another one in the Scene
		# ends an edit too, so the keys of a flight are not text.
		elsewhere = if (results.ui.over.is_empty() and (MouseButton.pressed(input, Right) or MouseButton.pressed(input, Middle))) [Pressed(Nowhere)] else []
		keys = focus.update({ input, order: List.join([menu.focus_order(shown), run_controls(context.run).keep_oks(|{ id, ask, .. }| ask.map_ok(|_| id)), if (context.stage == Shows) [PanelId.tree_filter.field] else [], if (rows.is_empty()) [] else [PanelId.tree], tabbed]) })
		events = List.join([pointer.events, elsewhere, keys.events])
		# A bad number keeps the focus at a Tab, so the name must see it after that.
		entered = number.update({ input, results, events, focus: keys.focus, fields, is_finished: is_saving, theme: theme.ui, dt })
		named = name.update({ input, results, events, focus: entered.focus, fields: texts, is_finished: is_saving, theme: theme.ui, dt })
		read = match named.applied {
			Applied({ id, text }) => match words.find_first(|each| each.field.id == id) {
				Ok(each) => (each.read)(text).map_ok(|found| [found])
				Err(NotFound) => Ok([Name(text)])
			}
			Unchanged => Ok([])
		}
		typed = List.join([
			match entered.applied {
				Applied({ id, value }) => numbers.keep_if(|each| each.field.id == id).map(|each| (each.edit)(value))
				Unchanged => []
			},
			read ?? [],
		])
		opened = menu.update({ input, events, focus: named.focus, menus: shown })
		splits = { split: split.update({ input, results, size: input.window.width }), scene_split: scene_split.update({ input, results, size: input.window.height - Bar.height }) }
		before = { filter: tree_filter, query: context.shell.tree.query, focus: opened.focus }
		searched = if (context.stage == Shows) search(before, { width: filter_width(splits, input.window), input, results, events, theme: theme.ui, dt }) else { filter: tree_filter, query: before.query, focus: before.focus, copies: [] }
		moved = tree.update({ rows, selected, input: for_tree, results, events, focus: searched.focus, dt })
		node_of = |id| context.shell.tree.rows.find_first(|row| PanelId.of(row.path, Row) == id).map_ok(|row| row.path)
		way_of = |{ row, onto }| {
			to = match onto {
				Row(id) => node_of(id)?
				Below => []
			}
			Ok({ path: node_of(row)?, to })
		}
		pulled = moved.tree.drag({
			rows,
			input: for_tree,
			results,
			below: { id: PanelId.tree_below, label: "Top level" },
			can_drop: |drag| match way_of(drag) {
				Ok(way) => match Arrange.move(context.shell.preview, way) {
					Moves(_) => True
					Stays | Refused(_) => False
				}
				Err(NotFound) => False
			},
			dt,
		})
		drop = match pulled.dropped {
			Dropped(drag) | Refused(drag) => way_of(drag).map_ok(|way| Drop(way)) ?? NoDrop
			NoDrop => NoDrop
		}
		picked = match moved.selection {
			Selected(id) => node_of(id).map_ok(|path| [Click(path)]) ?? []
			Unchanged => []
		}
		browsed = assets.step({
			context: context.shell.preview,
			shown: { assets: context.assets, room: lower_room(splits, input.window), target: target_of(context) },
			input,
			results,
			events,
			focus: moved.focus,
			dt,
		})
		# The filter key of the Assets Pane works while the log shows.
		has_browser = is_on_log(lower) and browsed.focus.is_on(PanelId.assets.filter)
		# A click in the log gives it the keys that scroll it.
		focused = if (events.contains(Clicked(PanelId.log.list))) Focus.on(PanelId.log.list) else browsed.focus
		scrolled = card.update({ input, results, focus: Focus.none })
		entered_id = if (browsed.focus == focus) Err(NotFound) else names.map(|field| field.id).concat(order).find_first(|id| browsed.focus.is_on(id))
		seen_card = match (entered_id, context.shell.properties) {
			(Ok(id), Node(shown_node)) => PropertiesCard.place(id, { shown: shown_node, mode: context.controls.mode, around }).map_ok(|place| scrolled.reveal(place)) ?? scrolled
			_ => scrolled
		}
		{
			widgets: { buttons: pointer.buttons, focus: focused, menu: opened.bar, name: named.text, number: entered.number, card: seen_card, tree_filter: searched.filter, tree: pulled.tree, split: splits.split, scene_split: splits.scene_split, lower: if (has_browser) lower_tabs(PanelId.lower.assets) else lower.update(events), assets: browsed.model, log: log.update({ input, results, events, focus: focused }) },
			events,
			tree: if (searched.query == before.query) picked else picked.append(Filter(searched.query)),
			typed,
			refused: match read {
				Err(Refused(reason)) => [reason]
				Ok(_) => []
			},
			drop,
			asked: browsed.commands,
			commands: List.join([entered.copies, named.copies, searched.copies, browsed.copies]).map(|text| Copy(text)),
		}
	}

	## Scrolls the Tree to the selected row, after a click in the Scene.
	reveal : Widgets, Context -> Widgets
	reveal = |widgets, context| {
		{ rows, selected } = tree_rows(context)
		match selected {
			Selected(id) => { ..widgets, tree: widgets.tree.reveal({ rows, id }) }
			NoSelection => widgets
		}
	}

	## The actions of the app's own controls. Tree, Properties and Placement
	## read their clicks from the same events.
	actions : Context, List(Widget.Event) -> List(Action)
	actions = |context, events| bindings(context).keep_oks(
		|{ id, action }| if (events.contains(Clicked(id))) Ok(action) else Err(Idle),
	)

	## The actions of the keys with no text field and no menu open: Q, W, E and R
	## pick the Edit mode, and F frames the selection or the whole Prefab. The
	## right button gives Q, W, E and R to the camera.
	key_actions : Context, { input : Vocabulary.Input, is_in_scene : Bool } -> List(Action)
	key_actions = |context, { input, is_in_scene }| {
		if context.stage != Shows or is_shortcut(input) {
			return []
		}
		picked = match context.document {
			Root if !is_flying(input) => modes.keep_oks(|{ key, mode, .. }| if (Key.pressed(input, key)) Ok(PickMode(mode)) else Err(Idle))
			_ => []
		}
		if (is_in_scene and Key.pressed(input, F)) picked.append(Frame(selected_framing(context))) else picked
	}

	## What the controls of the run and their keys ask for: P with the command key
	## plays and stops, with Shift it pauses and with Alt it steps. `keys` is what the
	## Shortcut gave, or `NoKeys` while the person types.
	run_asks : Context, { events : List(Widget.Event), keys : [NoKeys, Keys({ fired : List(U16), fired_with_alt : List(U16), is_shifted : Bool })] } -> List(Run.Ask)
	run_asks = |context, { events, keys }| {
		pressed = match keys {
			Keys({ fired, is_shifted, .. }) if fired.contains(Key.code(P)) => if (is_shifted) [PanelId.run.pause] else [PanelId.run.play, PanelId.run.stop]
			Keys({ fired_with_alt, .. }) if fired_with_alt.contains(Key.code(P)) => [PanelId.run.step]
			_ => []
		}
		run_controls(context.run).keep_oks(|{ id, ask, .. }| if (pressed.contains(id) or events.contains(Clicked(id))) ask else Err(Off))
	}

	## What a menu item asks to do with the nodes.
	arrange_click : Context, List(Widget.Event) -> [Nothing, Arrange(Arrange.Arranging)]
	arrange_click = |context, events| match arrange_items(context).find_first(|{ id, .. }| events.contains(Clicked(id))) {
		Ok({ arranging, .. }) => Arrange(arranging)
		Err(NotFound) => Nothing
	}

	## The asset that Place in the menu would add.
	placeable : Widgets, { assets : List(Editor.Asset), stage : Stage, document : Document } -> [Nothing, Asset(Str)]
	placeable = |widgets, { assets, stage, document }| widgets.assets.placeable({ assets, target: target_of({ stage, document }) })

	## What a key asks to do with the nodes, with no text field and no menu open.
	## The camera has the keys of a flight. `commanded` has the letters that were
	## pressed with the command key.
	arrange_key : Context, { input : Vocabulary.Input, commanded : List(U16) } -> [Nothing, Arrange(Arrange.Arranging)]
	arrange_key = |context, { input, commanded }| if !has_selection(context) or is_flying(input) {
		Nothing
	} else if commanded.contains(Key.code(D)) {
		Arrange(Duplicate)
	} else if !is_shortcut(input) and [Delete, Backspace].any(|key| Key.pressed(input, key)) {
		Arrange(Delete)
	} else {
		Nothing
	}

	## True while a text field or an open menu has the keys.
	has_keys : Widgets -> Bool
	has_keys = |{ menu, name, number, tree_filter, assets, .. }| menu.is_open() or name.is_editing() or number.is_editing() or tree_filter.is_editing() or assets.is_editing()

	## Save is apart from the actions, because it changes no control.
	is_save_click : Context, List(Widget.Event) -> Bool
	is_save_click = |context, events| context.saves.is_unsaved and events.contains(Clicked(PanelId.save))

	is_leave_click : List(Widget.Event) -> Bool
	is_leave_click = |events| events.contains(Clicked(PanelId.leave.item))

	## Undo and Redo are apart from the actions, because they are for the Shell.
	history_click : List(Widget.Event) -> [Stay, Undo, Redo]
	history_click = |events| if (events.contains(Clicked(PanelId.undo))) Undo else if (events.contains(Clicked(PanelId.redo))) Redo else Stay

	## The View menu's item turns the light UI theme on and off.
	theme_commands : Context, List(Widget.Event) -> List(Editor.Command)
	theme_commands = |context, events| if events.contains(Clicked(PanelId.theme)) {
		[SetTheme(Bar.other_theme(theme_of(context)))]
	} else {
		[]
	}

	edits : Context, List(Widget.Event) -> Properties.Input
	edits = |context, events| match context.shell.properties {
		NotOne => []
		Node({ node, .. }) => PropertiesCard.edits(node, { mode: context.controls.mode, axes: context.controls.axes, around: around_of(context), events })
	}

	## `marks` float over the Scene and under each card. `over` floats over the bar,
	## such as a question.
	view : Context, { widgets : Widgets, icons : U32, window : ScenePane.Window, marks : List(Ui.Node), over : List(Ui.Node) } -> List(Element)
	view = |context, { widgets, icons, window, marks, over }| {
		ui = theme_of(context).ui
		scenes = widgets.scene_split.view({
			first: scene_pane(context, { widgets, icons, window }),
			second: lower_pane(context, { widgets, window }),
			size: window.height - Bar.height,
			buttons: widgets.buttons,
			theme: ui,
		})
		root : Ui.Node
		root = Panel(
			{
				..Ui.default_panel,
				direction: Col,
				width: Ui.grow,
				height: Ui.grow,
			},
			List.join([
				marks,
				[
					Panel({ ..Ui.default_panel, height: Fixed(Bar.height) }, []),
					Panel(
						{ ..Ui.default_panel, width: Ui.grow, height: Ui.grow },
						[
							widgets.split.view({
								first: tree_pane(context, { widgets, window }),
								second: scenes,
								size: window.width,
								buttons: widgets.buttons,
								theme: ui,
							}),
						],
					),
					# The last floating Panel is on top, so an open menu covers the Panes.
					menu_bar(context, { widgets, icons, width: window.width }),
				],
				over,
			]),
		)
		[root.build({ panel: |config, children| Panel(config, children), text: |text| Text(text) })]
	}

	## The Prefabs that the Assets Pane has a place for a picture of.
	wanted : Widgets, { assets : List(Editor.Asset), window : ScenePane.Window } -> { chosen : List({ id : U64, name : Str }), list : List({ id : U64, name : Str }), turn : Assets.Turn }
	wanted = |widgets, { assets, window }| {
		seen = widgets.assets.wanted({ assets, room: lower_room(widgets, window) })
		if (is_on_log(widgets.lower)) { ..seen, chosen: [], list: [] } else seen
	}

	## The Scene pane in the window.
	scene_area : Widgets, ScenePane.Window -> FreeCamera.Area
	scene_area = |{ split, scene_split, .. }, { width, height } as window| {
		window,
		left: width - split.sizes(width).second + inner_margin,
		top: Bar.height + ScenePane.margin,
		right: width - ScenePane.margin,
		bottom: Bar.height + scene_split.sizes(height - Bar.height).first - inner_margin,
	}
}

is_shortcut : Vocabulary.Input -> Bool
is_shortcut = |{ held, pressed, .. }| [LeftControl, RightControl, LeftAlt, RightAlt, LeftSuper, RightSuper].map(Key.code).any(|code| held.contains(code) or pressed.contains(code))

is_flying : Vocabulary.Input -> Bool
is_flying = |input| MouseButton.held(input, Right) or MouseButton.pressed(input, Right)

# True for a selection that the person can change. A source has none.
has_selection : Panes.Context -> Bool
has_selection = |context| target_of(context) == PrefabOpen and !context.shell.preview.selection.is_empty()

# A source is only to look at.
target_of : { stage : Panes.Stage, document : Panes.Document, ..context } -> Assets.Target
target_of = |{ stage, document, .. }| match document {
	Root if stage == Shows => PrefabOpen
	_ => NoTarget
}

arrange_items : Panes.Context -> List({ id : U64, title : Str, arranging : Arrange.Arranging })
arrange_items = |context| {
	{ place, duplicate, delete, new_group } = PanelId.arrange
	selection = selection_name(context)
	List.join([
		match context.placeable {
			Asset(name) => [{ id: place, title: "Place ${Arrange.short(name)}", arranging: Place(name) }]
			Nothing => []
		},
		if (target_of(context) == PrefabOpen) [{ id: new_group, title: "New Group", arranging: NewGroup }] else [],
		if (has_selection(context)) [{ id: duplicate, title: "Duplicate ${selection}", arranging: Duplicate }, { id: delete, title: "Delete ${selection}", arranging: Delete }] else [],
	])
}

lower_tabs : U64 -> Tabs
lower_tabs = |selected| Tabs.new({ tabs: [{ id: PanelId.lower.assets, label: "Assets" }, { id: PanelId.lower.log, label: "Log" }], selected })

is_on_log : Tabs -> Bool
is_on_log = |lower| lower.selected() == PanelId.lower.log

# The buttons of the run. One that is `Off` takes no click. `icon` is the left edge of
# the drawing in the last row of editor_icons.png.
run_controls : Run.View -> List({ id : U64, icon : U32, ask : Try(Run.Ask, [Off]), is_lit : Bool })
run_controls = |{ can, .. }| {
	{ play, pause, stop, step } = PanelId.run
	one_of = |asks| can.find_first(|ask| asks.contains(ask)).map_err(|_| Off)
	pauses = one_of([Pause, Resume])
	[
		{ id: play, icon: 0, ask: one_of([Play]), is_lit: False },
		{ id: pause, icon: 40, ask: pauses, is_lit: pauses == Ok(Resume) },
		{ id: stop, icon: 80, ask: one_of([Stop]), is_lit: False },
		{ id: step, icon: 120, ask: one_of([Step]), is_lit: False },
	]
}

# The inside of the card that holds the lower Pane.
lower_room : { split : Split, scene_split : Split, ..widgets }, ScenePane.Window -> { width : F32, height : F32 }
lower_room = |{ split, scene_split, .. }, { width, height }| {
	around = inner_margin + ScenePane.margin + pane_pad * 2.0
	{
		width: (split.sizes(width).second - around).max(0.0),
		height: (scene_split.sizes(height - Bar.height).second - around).max(0.0),
	}
}

pane_pad : F32
pane_pad = 8.0

# The handle of a Split is in the middle of the margin between two Panes. Each
# Pane draws the rest of that margin.
inner_margin : F32
inner_margin = (ScenePane.margin - Split.handle_size) / 2.0

theme_of : Panes.Context -> Editor.Theme
theme_of = |context| context.shell.preview.theme

around_of : Panes.Context -> ValueRows.Around
around_of = |context| { theme: theme_of(context), assets: context.assets }

# The room of the filter in the card that holds the Tree.
filter_width : { split : Split, ..widgets }, ScenePane.Window -> F32
filter_width = |{ split, .. }, { width, .. }| (split.sizes(width).first - ScenePane.margin - inner_margin - pane_pad * 2.0).max(0.0)

Searched : { filter : Filter, query : Str, focus : Focus }

# A slash goes from the Tree to its filter. Escape clears the filter. Enter, Down
# and an Escape with nothing to clear go back to the Tree, which reads Down too
# and picks a row.
search : Searched, { width : F32, input : Vocabulary.Input, results : Vocabulary.QueryResults, events : List(Widget.Event), theme : Ui.Theme, dt : F32 } -> { filter : Filter, query : Str, focus : Focus, copies : List(Str) }
search = |{ filter, query, focus } as before, { width, input, results, events, theme, dt }| {
	ids = PanelId.tree_filter
	is_pressed = |keys| keys.any(|key| input.pressed.contains(Key.code(key)))
	cleared = { filter: filter.cancel(), query: "", focus: Focus.on(ids.field) }
	in_tree = { ..before, focus: Focus.on(PanelId.tree) }
	next = if events.contains(Clicked(ids.clear)) {
		cleared
	} else if focus.is_on(PanelId.tree) {
		if (is_pressed([Slash])) { ..before, focus: Focus.on(ids.field) } else before
	} else if !focus.is_on(ids.field) {
		before
	} else if is_pressed([Escape]) {
		if (query == "") in_tree else cleared
	} else if is_pressed([Enter, KpEnter, Down]) {
		in_tree
	} else {
		before
	}
	next.filter.update({ ids, query: next.query, width, input, results, events, focus: next.focus, theme, dt })
}

# `icon` is the left edge of the drawing in editor_icons.png.
modes : List({ id : U64, mode : PropertiesCard.Mode, key : Key, icon : U32 })
modes = [
	{ id: PanelId.modes.select, mode: Select, key: Q, icon: 0 },
	{ id: PanelId.modes.move, mode: Move, key: W, icon: 40 },
	{ id: PanelId.modes.rotate, mode: Rotate, key: E, icon: 80 },
	{ id: PanelId.modes.scale, mode: Scale, key: R, icon: 120 },
]

mark_switches : List({ id : U64, kind : Marks.Kind, label : Str })
mark_switches = [
	{ id: PanelId.marks.light, kind: Light, label: "Light marks" },
	{ id: PanelId.marks.speaker, kind: Speaker, label: "Speaker marks" },
	{ id: PanelId.marks.marker, kind: Marker, label: "Marker marks" },
]

bindings : Panes.Context -> List({ id : U64, action : Panes.Action })
bindings = |context| {
	other = if (context.controls.axes == Local) World else Local
	other_origin = if (context.controls.origin == Center) Pivot else Center
	List.join([
		modes.map(|{ id, mode, .. }| { id, action: PickMode(mode) }),
		[{ id: PanelId.axes, action: SetAxes(other) }, { id: PanelId.origin, action: SetOrigin(other_origin) }, { id: PanelId.frame, action: Frame(next_framing(context)) }, { id: PanelId.colliders, action: SwitchColliders }],
		mark_switches.map(|{ id, kind, .. }| { id, action: SwitchMarks(kind) }),
		match context.document {
			Source(_) => [{ id: PanelId.source_back, action: ReturnToRoot }, { id: PanelId.menu_back, action: ReturnToRoot }]
			Root => List.join([
				match context.facts {
					Ok({ path, source: Source(name), .. }) => [{ id: PanelId.of(path, OpenSource), action: OpenSource(name) }]
					_ => []
				},
				context.sources.map(|{ path, name }| { id: PanelId.of(path, MenuOpenSource), action: OpenSource(name) }),
			])
		},
	])
}

# The button goes back to the whole Prefab while the camera shows the node.
next_framing : Panes.Context -> Panes.Framing
next_framing = |context| match (selected_framing(context), context.controls.framed) {
	(OneNode({ path, .. }), Framed(framed)) if path == framed => Whole
	(framing, _) => framing
}

selected_framing : Panes.Context -> Panes.Framing
selected_framing = |context| match context.shell.properties {
	NotOne => Whole
	Node({ node: { path, .. }, .. }) => match facts_of(context, path) {
		Ok(facts) => {
			{ center, reach } = Nodes.sphere(Nodes.world(context.shell.preview.prefab, path), facts)
			OneNode({ path, center, reach })
		}
		Err(NotOne) => Whole
	}
}

facts_of : Panes.Context, Editor.Path -> Try(Nodes.Facts, [NotOne])
facts_of = |context, path| match context.facts {
	Ok(facts) if facts.path == path => Ok(facts)
	_ => Err(NotOne)
}

# The bar leaves out a menu with no items.
menus : Panes.Context -> List(MenuBar.Menu)
menus = |context| {
	root = root_name(context)
	# A menu is as wide as its longest item, and a node name has no limit.
	item = |id, words| {
		ui = theme_of(context).ui
		{ id, label: Ui.fit_text(Ui.text_in(ui.fonts.text, { str: words, size: Body, color: ui.text }), 320.0).str, mark: NoMark }
	}
	history_item = |{ id, title, edit }| match edit {
		Nothing => []
		Edit(name) => [item(id, "${title} ${name}")]
	}
	[
		Bar.project_menu,
		{
			id: PanelId.menus.prefab,
			label: "Prefab",
			items: List.join([
				if (context.saves.is_unsaved) [{ id: PanelId.save, label: "Save ${root}", mark: NoMark }] else [],
				history_item({ id: PanelId.undo, title: "Undo", edit: context.history.undo }),
				history_item({ id: PanelId.redo, title: "Redo", edit: context.history.redo }),
				arrange_items(context).map(|{ id, title, .. }| item(id, title)),
				match context.document {
					Source(_) => [{ id: PanelId.menu_back, label: "Back to ${root}", mark: NoMark }]
					Root => context.sources.map(
						|{ path, name }| { id: PanelId.of(path, MenuOpenSource), label: "Open ${name}", mark: NoMark },
					)
				},
			]),
		},
		{
			id: PanelId.menus.view,
			label: "View",
			items: List.join([
				match context.document {
					Source(_) => []
					Root if context.stage != Shows => []
					Root => List.join([
						context.placement.grids.map(|{ id, title, state }| { id, label: title, mark: if (state == Highlighted) Marked else NoMark }),
						mark_switches.map(|{ id, kind, label }| { id, label, mark: if (context.controls.marks.contains(kind)) Marked else NoMark }),
					])
				},
				if (context.stage == Shows) [{ id: PanelId.colliders, label: "Colliders", mark: if (context.controls.colliders == Shown) Marked else NoMark }] else [],
				[Bar.theme_item(theme_of(context))],
			]),
		},
	]
}

selection_name : Panes.Context -> Str
selection_name = |context| match Editor.selected_node(context.shell.preview) {
	Ok({ name, .. }) => name
	Err(NotOne) => "${context.shell.preview.selection.len().to_str()} nodes"
}

root_name : Panes.Context -> Str
root_name = |context| match context.project.root {
	Prefab(name) => name.drop_prefix("prefab/")
	NoPrefab => ""
}

horizontal : F32 -> Ui.Padding
horizontal = |pad| {
	left: pad,
	right: pad,
	top: 0.0,
	bottom: 0.0,
}

menu_bar : Panes.Context, { widgets : Panes.Widgets, icons : U32, width : F32 } -> Ui.Node
menu_bar = |context, { widgets, icons, width }| {
	theme = theme_of(context)
	ui = theme.ui
	titles = widgets.menu.view({ menus: menus(context), buttons: widgets.buttons, focus: widgets.focus, theme: ui })
	space = Panel({ ..Ui.default_panel, width: Ui.grow }, [])
	# The centred buttons take half their width from each side. The bar has a pad of 12
	# at its edge, and a gap of 8 stays beside the buttons.
	half = (width - run_width) / 2.0 - 20.0
	project = Text(Ui.fit_text(Bar.project_label(ui, context.project.folder), (half - menus_right).max(0.0)))
	statuses = statuses_of(context, { ui, room: half })
	Bar.view({ theme, icons }, { center: [run_bar(context.run, { ui, widgets, icons })], children: [titles, project, space, statuses] })
}

# The right edge of the three menus.
menus_right : F32
menus_right = 300.0

# Four buttons of 32 pixels with their gaps.
run_width : F32
run_width = 32.0 * 4.0 + run_gap * 3.0

run_gap : F32
run_gap = 4.0

run_bar : Run.View, { ui : Ui.Theme, widgets : Panes.Widgets, icons : U32 } -> Ui.Node
run_bar = |run, { ui, widgets: { buttons, focus, .. }, icons }| {
	theme = Button.field_corners(ui)
	controls = run_controls(run).map(
		|{ id, icon, ask, is_lit }| {
			image = { ..Image.default, id: icons, region: Px({ x: icon, y: 104, w: 36, h: 36 }) }
			match ask {
				Ok(_) => buttons.icon({ id, image, look: if (is_lit) Active else Raised, theme, focus })
				Err(Off) => Button.idle.icon({ id: 0, image, look: Flat, theme: { ..theme, text: { ..ui.text, a: 0.35 } }, focus: Focus.none })
			}
		},
	)
	Panel({ ..Ui.default_panel, gap: run_gap, child_align: { x: Start, y: Center } }, controls)
}

run_status : Run.View, Ui.Theme -> Status
run_status = |{ status, .. }, ui| match status {
	Silent => { parts: [], width: 0.0 }
	Says({ words, tone }) => {
		color = match tone {
			Busy => ui.accent
			Live => ui.success
			Calm => ui.detail_text
			Bad => ui.error
		}
		status_mark(ui, { title: words, color })
	}
}

Status : { parts : List(Ui.Node), width : F32 }

# A coloured block with a text, and the width of both with the gaps.
status_mark : Ui.Theme, { title : Str, color : Ui.Rgba } -> Status
status_mark = |ui, { title, color }| {
	label = Ui.text_in(ui.fonts.text, { str: title, size: Small, color: ui.text })
	{
		parts: [Widget.block({ size: 8.0, radius: 4.0, color }), Text(label)],
		width: 8.0 + status_gap * 2.0 + Ui.measure_text(label).width,
	}
}

# The status of the run, and of the edits at its right. Words about the edits that do
# not fit beside the run take its room, since the buttons still show the run.
statuses_of : Panes.Context, { ui : Ui.Theme, room : F32 } -> Ui.Node
statuses_of = |context, { ui, room }| {
	{ is_unsaved, result, lost, no_undo, at_top } = context.saves
	badge =
		if is_unsaved {
			status_mark(ui, { title: "Unsaved", color: ui.accent })
		} else if result == Saved {
			status_mark(ui, { title: "Saved", color: ui.success })
		} else {
			{ parts: [], width: 0.0 }
		}
	problems = List.join([
		match lost {
			[] => []
			[name] => ["The edit of ${name} had no place in the file."]
			_ => ["The edits of ${Str.join_with(lost, ", ")} had no place in the file."]
		},
		match at_top {
			[] => []
			[name] => ["${name} is at the top level, because the file lost its Group."]
			_ => ["${Str.join_with(at_top, ", ")} are at the top level, because the file lost their Groups."]
		},
		if (no_undo.is_empty()) [] else ["Undo can no longer change ${Str.join_with(no_undo, ", ")}."],
		match result {
			NotSaved(reason) => ["Not saved. ${reason}"]
			_ => []
		},
		context.problems,
	])
	line = |str, color| [Ui.text_in(ui.fonts.text, { str, size: Small, color })]
	words = match context.note {
		_ if !problems.is_empty() => line(Str.join_with(problems, " "), ui.error)
		Note(text) => line(text, ui.detail_text)
		NoNote => []
	}
	run = run_status(context.run, ui)
	is_tight = words.any(|text| Ui.measure_text(text).width > room - badge.width - run.width - statuses_gap)
	part = |nodes| Panel({ ..Ui.default_panel, gap: status_gap, child_align: { x: Start, y: Center } }, nodes)
	edits = part(words.map(|text| Text(Ui.fit_text(text, room - badge.width))).concat(badge.parts))
	shown = if (is_tight or run.parts.is_empty()) [edits] else [part(run.parts), edits]
	Panel({ ..Ui.default_panel, gap: statuses_gap, child_align: { x: Start, y: Center } }, shown)
}

status_gap : F32
status_gap = 8.0

# Wider than the gap in one status, so each block belongs to the words after it.
statuses_gap : F32
statuses_gap = 20.0

# The left column hides the Scene, so the Tree splits the window with the Scene pane.
tree_pane : Panes.Context, { widgets : Panes.Widgets, window : ScenePane.Window } -> Ui.Node
tree_pane = |context, { widgets, window }| {
	{ buttons, focus, tree_filter, tree, .. } = widgets
	ui = theme_of(context).ui
	{ rows, selected } = tree_rows(context)
	titled = { ..Ui.default_panel, pad: { ..horizontal(8.0), top: 12.0, bottom: 6.0 } }
	content = match context.stage {
		Shows => [
			Panel(titled, [Card.caption(ui, context.shell.preview.prefab.name)]),
			tree_filter.view({
				ids: PanelId.tree_filter,
				query: context.shell.tree.query,
				width: filter_width(widgets, window),
				theme: ui,
				buttons,
				focus,
			}),
			if (rows.is_empty()) Panel(titled, [Text(Ui.text_in(ui.fonts.text, { str: "No node matches", size: Small, color: ui.detail_text }))]) else tree.view({ rows, selected, buttons, theme: ui }),
		]
		Says(_) => {
			words = Ui.text_in(ui.fonts.text, { str: "No Prefab is open. Its nodes show here.", size: Small, color: ui.detail_text })
			[Panel({ ..titled, width: Ui.grow }, [Text({ ..words, wrap: Words })])]
		}
	}
	Panel(
		{
			..Ui.default_panel,
			width: Ui.grow,
			height: Ui.grow,
			background: ui.window,
			pad: { ..Ui.pad_all(ScenePane.margin), right: inner_margin },
		},
		[
			Panel(
				{
					..Card.panel(ui),
					width: Ui.grow,
					height: Ui.grow,
					pad: Ui.pad_all(pane_pad),
					gap: ui.gap.items,
				},
				[tree_tabs.view({ buttons, focus, theme: ui })].concat(content),
			),
		],
	)
}

tree_tabs : Tabs
tree_tabs = Tabs.new({ tabs: [{ id: PanelId.tree_tab, label: "Tree" }], selected: PanelId.tree_tab })

# In a source, no row has an id, so none takes a click.
tree_rows : Panes.Context -> { rows : List(TreeView.Row), selected : [NoSelection, Selected(U64)] }
tree_rows = |context| {
	theme = theme_of(context)
	{ rows, selection, .. } = context.shell.tree
	is_root = match context.document {
		Root => True
		Source(_) => False
	}
	{
		rows: rows.map(
			|{ path, name, kind }| {
				id: if (is_root) PanelId.of(path, Row) else 0,
				label: name,
				depth: path.len() - 1,
				mark: mark_of(theme, kind),
				detail: Editor.kind_name(kind),
			},
		),
		selected: match selection {
			[path] if is_root => Selected(PanelId.of(path, Row))
			_ => NoSelection
		},
	}
}

mark_of : Editor.Theme, Editor.Kind -> Ui.Rgba
mark_of = |{ nodes, .. }, kind| match kind {
	Draw(_) => nodes.draw
	Collider(_) => nodes.collider
	Prefab(_) => nodes.prefab
	Group => nodes.group
	Light(_) | Speaker(_) | Scatter(_) | Marker => nodes.other
}

selected_kind : Panes.Context -> Str
selected_kind = |context| match context.shell.properties {
	Node({ node, .. }) => Editor.kind_name(node.kind)
	NotOne => ""
}

in_parent : Ui.PanelConfig, { at : Ui.AttachPoint, offset : Ui.Offset } -> Ui.PanelConfig
in_parent = |config, { at, offset }| {
	..config,
	floating: Float({
		to: Parent,
		attach: at,
		on: at,
		offset,
	}),
}

# Two borders cover the Scene around the Scene pane. The inner one rounds the
# pane's corners, and the square one covers what its outer corners leave open.
# Strips cover the rest of the margin on the two sides without a handle.
scene_pane : Panes.Context, { widgets : Panes.Widgets, icons : U32, window : ScenePane.Window } -> Ui.Node
scene_pane = |context, { widgets, icons, window }| {
	{ buttons, .. } = widgets
	ui = theme_of(context).ui
	fill = { ..Ui.default_panel, width: Ui.grow, height: Ui.grow }
	border = { width: inner_margin, color: ui.window }
	room = card_room(widgets, window)
	floats = match context.document {
		_ if context.stage != Shows => []
		Source({ node_count, .. }) => [source_card(context, { node_count, room, widgets })]
		Root => [mode_rail(context.controls.mode, { ui, buttons, icons })].concat(
			match context.shell.properties {
				NotOne => []
				Node(shown) => {
					{ mode, axes, .. } = context.controls
					card = PropertiesCard.view(shown, { prefab: context.shell.preview.prefab, facts: facts_of(context, shown.node.path), mode, axes, around: around_of(context), room, widgets })
					[card, capsule(context, buttons)]
				}
			},
		)
	}
	words = match context.stage {
		Shows => []
		Says(str) => [Text({ ..Ui.text_in(ui.fonts.text, { str, size: Body, color: ui.text }), wrap: Words })]
	}
	surface = Panel({ ..fill, radius: ui.radius.card, border: ui.border, pad: Ui.pad_all(ScenePane.margin), child_align: { x: Center, y: Center } }, words.concat(floats))
	rounded = Panel(
		{
			..fill,
			pad: Ui.pad_all(inner_margin),
			radius: ui.radius.card + inner_margin,
			border,
		},
		[surface],
	)
	strip = Panel({ ..fill, height: Fixed(ScenePane.margin - inner_margin), background: ui.window }, [])
	side = Panel({ ..fill, width: Fixed(ScenePane.margin - inner_margin), background: ui.window }, [])
	Panel({ ..fill, direction: Col }, [strip, Panel(fill, [Panel({ ..fill, border }, [rounded]), side])])
}

# The most height of the card in the Scene pane. In a narrow Pane it ends above
# the capsule, which is at the same bottom edge.
card_room : Panes.Widgets, ScenePane.Window -> F32
card_room = |widgets, window| {
	{ left, top, right, bottom, .. } = Panes.scene_area(widgets, window)
	is_narrow = right - left < 640.0
	bottom - top - 32.0 - (if (is_narrow) 52.0 else 0.0)
}

lower_pane : Panes.Context, { widgets : Panes.Widgets, window : ScenePane.Window } -> Ui.Node
lower_pane = |context, { widgets: { lower: tabs, buttons, focus, .. } as widgets, window }| {
	theme = theme_of(context)
	room = lower_room(widgets, window)
	pane = if is_on_log(tabs) {
		widgets.log.view({ shown: context.run.log, room, tabs, theme, buttons, focus })
	} else {
		widgets.assets.pane({ shown: { assets: context.assets, room, target: target_of(context) }, tabs, pictures: context.pictures, theme, buttons, focus })
	}
	fill = { ..Ui.default_panel, width: Ui.grow, height: Ui.grow }
	Panel(
		{ ..fill, background: theme.ui.window, pad: { left: inner_margin, right: ScenePane.margin, top: inner_margin, bottom: ScenePane.margin } },
		[Panel({ ..Card.panel(theme.ui), width: Ui.grow, height: Ui.grow, pad: Ui.pad_all(pane_pad) }, [pane])],
	)
}

mode_rail : PropertiesCard.Mode, { ui : Ui.Theme, buttons : Button, icons : U32 } -> Ui.Node
mode_rail = |active, { ui, buttons, icons }| Panel(
	{
		..in_parent(Card.panel(ui), { at: LeftTop, offset: { x: 16.0, y: 16.0 } }),
		id: PanelId.over_scene.modes,
		pad: Ui.pad_all(6.0),
		gap: ui.gap.items,
	},
	modes.map(
		|{ id, mode, icon, .. }| buttons.icon({
			id,
			image: { ..Image.default, id: icons, region: Px({ x: icon, y: 0, w: 36, h: 36 }) },
			look: if (mode == active) Active else Flat,
			theme: ui,
			focus: Focus.none,
		}),
	),
)

capsule : Panes.Context, Button -> Ui.Node
capsule = |context, buttons| {
	ui = theme_of(context).ui
	theme = { ..ui, radius: { ..ui.radius, button: 16.0 } }
	button = |id, label| buttons.tool({ id, label, look: Flat, theme, focus: Focus.none })
	snap = match context.placement.snap {
		Snap(control) => [button(control.id, control.title)]
		NoSnap => []
	}
	Panel(
		{
			..in_parent(Card.panel(ui), { at: LeftBottom, offset: { x: 16.0, y: -16.0 } }),
			id: PanelId.over_scene.capsule,
			direction: Row,
			pad: Ui.pad_all(4.0),
			gap: ui.gap.items,
			radius: 16.0,
		},
		List.join([
			[
				button(PanelId.axes, if (context.controls.axes == Local) "Local" else "World"),
				button(PanelId.origin, if (context.controls.origin == Center) "Center" else "Pivot"),
			],
			snap,
			[button(PanelId.frame, if (next_framing(context) == Whole) "Whole ${root_name(context)}" else "Frame ${selected_kind(context)}")],
		]),
	)
}

source_card : Panes.Context, { node_count : U64, room : F32, widgets : Panes.Widgets } -> Ui.Node
source_card = |context, { node_count, room, widgets }| {
	ui = theme_of(context).ui
	SideCard.view(
		[
			Card.heading(
				ui,
				{
					title: context.shell.preview.prefab.name.drop_prefix("prefab/"),
					details: ["Source Prefab", "${node_count.to_str()} nodes"],
				},
			),
			SideCard.button(widgets.buttons, { ui, id: PanelId.source_back, title: Ui.text_in(ui.fonts.text, { str: "Back to ${root_name(context)}", size: Body, color: ui.text }) }),
		],
		{ ui, scroll: widgets.card, room },
	)
}
