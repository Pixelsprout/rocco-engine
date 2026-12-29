import Bar
import Groups
import PanelId
import Placement
import PropertiesCard
import Saves
import ScenePane
import SideCard
import editor.Assets
import editor.Editor
import editor.Properties
import editor.Shell
import linalg.Vec3
import pf.Image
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

	Framing : [Whole, OneGroup(Editor.Path, Vec3.Vec3)]

	## What the person has picked in the app's own controls.
	Controls : { mode : PropertiesCard.Mode, axes : ScenePane.Axes, framing : Framing }

	## The state of the widgets. `focus` moves along the menu titles, the Tree
	## and the fields of the Properties card, `name` first, and then the Assets
	## Pane. `card` scrolls the Properties card. `split` has the handle between the
	## Tree and the Scene pane, and `scene_split` the one between the Scene pane
	## and the Assets Pane.
	Widgets : { buttons : Button, focus : Focus, menu : MenuBar, name : TextField, number : NumberField, card : Scroll, tree : TreeView, split : Split, scene_split : Split, assets : Assets }

	## What the Scene pane has: the open Prefab, or words that say why there is
	## none.
	Stage : [Shows, Says(Str)]

	## The project folder and the Root. With no open Prefab, the Root is "".
	Project : { folder : Str, root : Str }

	Context : {
		project : Project,
		stage : Stage,
		assets : List(Editor.Asset),
		pictures : Assets.Pictures,
		shell : Shell.View,
		document : Document,
		controls : Controls,
		facts : List(Groups.Facts),
		roots : List(Groups.Leaf),
		placement : Placement.View,
		saves : Saves.View,
		history : History,
		problems : List(Str),
	}

	## The names of the edits that Undo and Redo would change.
	History : { undo : [Nothing, Edit(Str)], redo : [Nothing, Edit(Str)] }

	Action : [PickMode(PropertiesCard.Mode), SetAxes(ScenePane.Axes), SetFraming(Framing), OpenSource(Str), ReturnToRoot]

	start : Controls
	start = {
		mode: Select,
		axes: Local,
		framing: Whole,
	}

	new : Widget.System -> Widgets
	new = |system| {
		buttons: Button.idle,
		focus: Focus.none,
		menu: MenuBar.closed,
		name: TextField.new(system),
		number: NumberField.new(system),
		tree: TreeView.new({ id: PanelId.tree, thumb: PanelId.tree_thumb }),
		# The first Tree column is 291 of the 1440 pixels of the first window.
		split: Split.new({ handle: PanelId.split, axis: Row, ratio: 291.0 / (1440.0 - Split.handle_size), min: { first: 207.0, second: 540.0 } }),
		# The Scene pane has 560 of the 900 pixels of the first window. At its
		# least size it still has room for the mode rail and the capsule.
		scene_split: Split.new({ handle: PanelId.scene_split, axis: Col, ratio: 587.0 / (856.0 - Split.handle_size), min: { first: 267.0, second: 150.0 } }),
		card: SideCard.new({}),
		assets: Assets.init({ system, ids: PanelId.assets }).model,
	}

	## The widgets for another Prefab. The sizes of the Panes and the Assets Pane
	## with its focus stay.
	renew : Widgets, { system : Widget.System, assets : List(Editor.Asset) } -> Widgets
	renew = |{ split, scene_split, assets: browser, focus, buttons, .. }, { system, assets }| {
		is_kept = browser.focus_order(assets).any(|id| focus.is_on(id))
		{ ..new(system), split, scene_split, assets: browser, buttons, focus: if (is_kept) focus else Focus.none }
	}

	## Puts the focus on the grid of the Assets Pane, for a project with no open
	## Prefab.
	on_assets : Widgets -> Widgets
	on_assets = |widgets| { ..widgets, focus: Focus.on(PanelId.assets.grid) }

	## Gives the clicks of the pointer and the keys, the Group that the person
	## picked in the Tree, the name or the number that they typed and what the
	## Assets Mod asks for. The context
	## is the one that the last `view` drew. `is_saving` ends the edit of a field,
	## so the save holds it.
	update : { context : Context, widgets : Widgets, input : Vocabulary.Input, results : Vocabulary.QueryResults, is_saving : Bool, dt : F32 } -> { widgets : Widgets, events : List(Widget.Event), tree : List([Click(Editor.Path)]), typed : Properties.Input, asked : List(Editor.Command), commands : List(Command) }
	update = |{ context, widgets: { buttons, focus, menu, name, number, card, tree, split, scene_split, assets }, input, results, is_saving, dt }| {
		shown = menus(context)
		theme = theme_of(context)
		{ names, values } = match context.shell.properties {
			NoSelection => { names: [], values: [] }
			Group(shown_group) => { names: [PropertiesCard.name_field(shown_group.group, theme.ui)], values: PropertiesCard.axis_fields(shown_group, theme) }
		}
		fields = values.map(|value| value.field)
		{ rows, selected } = tree_rows(context)
		# An open menu uses the arrows, so Tab does not start an edit under it.
		tabbed = if (menu.is_open()) [] else List.join([
			names.map(|field| field.id),
			fields.map(|field| field.id),
			assets.focus_order(context.assets),
		])
		pointer = buttons.update({ input, results })
		keys = focus.update({ input, order: List.join([menu.focus_order(shown), if (rows.is_empty()) [] else [PanelId.tree], tabbed]) })
		events = pointer.events.concat(keys.events)
		# A bad number keeps the focus at a Tab, so the name must see it after that.
		entered = number.update({ input, results, events, focus: keys.focus, fields, is_finished: is_saving, theme: theme.ui, dt })
		named = name.update({ input, results, events, focus: entered.focus, fields: names, is_finished: is_saving, theme: theme.ui, dt })
		typed = List.join([
			match entered.applied {
				Applied({ id, value }) => values.keep_if(|each| each.field.id == id).map(|each| (each.edit)(value))
				Unchanged => []
			},
			match named.applied {
				Applied({ text, .. }) => [Name(text)]
				Unchanged => []
			},
		])
		opened = menu.update({ input, events, focus: named.focus, menus: shown })
		moved = tree.update({ rows, selected, input, results, events, focus: opened.focus, dt })
		picked = match moved.selection {
			Selected(id) => context.shell.tree.rows.find_first(|row| PanelId.of(row.path, Row) == id).map_ok(|row| [Click(row.path)]) ?? []
			Unchanged => []
		}
		splits = { split: split.update({ input, results, size: input.window.width }), scene_split: scene_split.update({ input, results, size: input.window.height - Bar.height }) }
		browsed = assets.step({
			context: context.shell.preview,
			shown: { assets: context.assets, room: assets_room(splits, input.window) },
			input,
			results,
			events,
			focus: moved.focus,
			dt,
		})
		scrolled = card.update({ input, results, focus: Focus.none })
		entered_part = if browsed.focus == focus {
			Err(NotFound)
		} else if names.any(|field| browsed.focus.is_on(field.id)) {
			Ok(Name)
		} else {
			values.find_first(|value| browsed.focus.is_on(value.field.id)).map_ok(|value| Section(value.kind))
		}
		seen_card = match entered_part {
			Ok(part) => scrolled.reveal(PropertiesCard.place(part, { mode: context.controls.mode, ui: theme.ui }))
			Err(_) => scrolled
		}
		{
			widgets: { buttons: pointer.buttons, focus: browsed.focus, menu: opened.bar, name: named.text, number: entered.number, card: seen_card, tree: moved.tree, split: splits.split, scene_split: splits.scene_split, assets: browsed.model },
			events,
			tree: picked,
			typed,
			asked: browsed.commands,
			commands: List.join([entered.copies, named.copies, browsed.copies]).map(|text| Copy(text)),
		}
	}

	## The actions of the app's own controls. Tree, Properties and Placement
	## read their clicks from the same events.
	actions : Context, List(Widget.Event) -> List(Action)
	actions = |context, events| bindings(context).keep_oks(
		|{ id, action }| if (events.contains(Clicked(id))) Ok(action) else Err(Idle),
	)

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
		NoSelection => []
		Group({ group, .. }) => PropertiesCard.edits(group, { mode: context.controls.mode, axes: context.controls.axes, events })
	}

	## `over` floats over the bar, such as a question.
	view : Context, { widgets : Widgets, icons : U32, window : ScenePane.Window, over : List(Ui.Node) } -> List(Element)
	view = |context, { widgets, icons, window, over }| {
		ui = theme_of(context).ui
		scenes = widgets.scene_split.view({
			first: scene_pane(context, { widgets, icons, window }),
			second: assets_pane(context, { widgets, window }),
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
			[
				Panel({ ..Ui.default_panel, height: Fixed(Bar.height) }, []),
				Panel(
					{ ..Ui.default_panel, width: Ui.grow, height: Ui.grow },
					[
						widgets.split.view({
							first: tree_pane(context, widgets),
							second: scenes,
							size: window.width,
							buttons: widgets.buttons,
							theme: ui,
						}),
					],
				),
				# The last floating Panel is on top, so an open menu covers the Panes.
				menu_bar(context, { widgets, icons, width: window.width }),
			].concat(over),
		)
		[root.build({ panel: |config, children| Panel(config, children), text: |text| Text(text) })]
	}

	## The Prefabs that the Assets Pane has a place for a picture of.
	wanted : Widgets, { assets : List(Editor.Asset), window : ScenePane.Window } -> { chosen : List({ id : U64, name : Str }), list : List({ id : U64, name : Str }), turn : Assets.Turn }
	wanted = |widgets, { assets, window }| widgets.assets.wanted({ assets, room: assets_room(widgets, window) })

	## The left and the bottom edge of the Scene pane in the window.
	scene_edges : Widgets, ScenePane.Window -> { left : F32, bottom : F32 }
	scene_edges = |{ split, scene_split, .. }, { width, height }| {
		left: width - split.sizes(width).second + inner_margin,
		bottom: Bar.height + scene_split.sizes(height - Bar.height).first - inner_margin,
	}
}

# The inside of the card that holds the Assets Pane.
assets_room : { split : Split, scene_split : Split, ..widgets }, ScenePane.Window -> { width : F32, height : F32 }
assets_room = |{ split, scene_split, .. }, { width, height }| {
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

# `icon` is the left edge of the drawing in editor_icons.png.
modes : List({ id : U64, mode : PropertiesCard.Mode, icon : U32 })
modes = [
	{ id: PanelId.modes.select, mode: Select, icon: 0 },
	{ id: PanelId.modes.move, mode: Move, icon: 40 },
	{ id: PanelId.modes.rotate, mode: Rotate, icon: 80 },
	{ id: PanelId.modes.scale, mode: Scale, icon: 120 },
]

bindings : Panes.Context -> List({ id : U64, action : Panes.Action })
bindings = |context| {
	other = if (context.controls.axes == Local) World else Local
	List.join([
		modes.map(|{ id, mode, .. }| { id, action: PickMode(mode) }),
		[{ id: PanelId.axes, action: SetAxes(other) }, { id: PanelId.frame, action: SetFraming(next_framing(context)) }],
		match context.document {
			Source(_) => [{ id: PanelId.source_back, action: ReturnToRoot }, { id: PanelId.menu_back, action: ReturnToRoot }]
			Root => sources(context).join_map(
				|{ path, name }| [
					{ id: PanelId.of(path, OpenSource), action: OpenSource(name) },
					{ id: PanelId.of(path, MenuOpenSource), action: OpenSource(name) },
				],
			)
		},
	])
}

next_framing : Panes.Context -> Panes.Framing
next_framing = |context| match context.shell.properties {
	NoSelection => Whole
	Group({ group, .. }) => {
		is_framed = match context.controls.framing {
			OneGroup(path, _) => path == group.path
			Whole => False
		}
		if is_framed {
			Whole
		} else {
			pose = Groups.world(context.shell.preview.prefab, group.path)
			center = facts_of(context, group.path).map_ok(|facts| facts.center) ?? Vec3.zero
			OneGroup(group.path, Groups.out(pose, center))
		}
	}
}

facts_of : Panes.Context, Editor.Path -> Try(Groups.Facts, [NotFound])
facts_of = |context, path| context.facts.find_first(|facts| facts.path == path)

sources : Panes.Context -> List({ path : Editor.Path, name : Str })
sources = |context| context.facts.keep_oks(
	|facts| match facts.source {
		Source(name) => Ok({ path: facts.path, name })
		NoSource => Err(NoSource)
	},
)

# The bar leaves out a menu with no items.
menus : Panes.Context -> List(MenuBar.Menu)
menus = |context| {
	root = root_name(context)
	history_item = |{ id, title, edit }| match edit {
		Nothing => []
		Edit(name) => {
			ui = theme_of(context).ui
			# A menu is as wide as its longest item, and a Group name has no limit.
			label = Ui.fit_text(Ui.text_in(ui.fonts.text, { str: "${title} ${name}", size: Body, color: ui.text }), 320.0).str
			[{ id, label, mark: NoMark }]
		}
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
				match context.document {
					Source(_) => [{ id: PanelId.menu_back, label: "Back to ${root}", mark: NoMark }]
					Root => sources(context).map(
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
					Root => context.placement.grids.map(|{ id, title, state }| { id, label: title, mark: if (state == Highlighted) Marked else NoMark })
				},
				[Bar.theme_item(theme_of(context))],
			]),
		},
	]
}

root_name : Panes.Context -> Str
root_name = |context| context.project.root.drop_prefix("prefab/")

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
	project = Bar.project_label(ui, context.project.folder)
	titles = widgets.menu.view({ menus: menus(context), buttons: widgets.buttons, focus: widgets.focus, theme: ui })
	space = Panel({ ..Ui.default_panel, width: Ui.grow }, [])
	# The centred path takes half its width from the right side.
	status = save_status(context, { ui, room: (width - Ui.measure_text(project).width) / 2.0 - 32.0 })
	Bar.view({ theme, icons }, { center: [Text(project)], children: [titles, space, status] })
}

save_status : Panes.Context, { ui : Ui.Theme, room : F32 } -> Ui.Node
save_status = |context, { ui, room }| {
	{ is_unsaved, result, lost, no_undo } = context.saves
	mark = |title, color| {
		label = Ui.text_in(ui.fonts.text, { str: title, size: Small, color: ui.text })
		{
			parts: [Widget.block({ size: 8.0, radius: 4.0, color }), Text(label)],
			width: 8.0 + status_gap * 2.0 + Ui.measure_text(label).width,
		}
	}
	badge =
		if is_unsaved {
			mark("Unsaved", ui.accent)
		} else if result == Saved {
			mark("Saved", ui.success)
		} else {
			{ parts: [], width: 0.0 }
		}
	problems = List.join([
		match lost {
			[] => []
			[name] => ["The edit of ${name} had no Group to go to."]
			_ => ["The edits of ${Str.join_with(lost, ", ")} had no Group to go to."]
		},
		if (no_undo.is_empty()) [] else ["Undo can no longer change ${Str.join_with(no_undo, ", ")}."],
		match result {
			NotSaved(reason) => ["Not saved. ${reason}"]
			_ => []
		},
		context.problems,
	])
	error = if (problems.is_empty()) [] else [Text(Ui.fit_text(Ui.text_in(ui.fonts.text, { str: Str.join_with(problems, " "), size: Small, color: ui.error }), room - badge.width))]
	Panel({ ..Ui.default_panel, gap: status_gap, child_align: { x: Start, y: Center } }, error.concat(badge.parts))
}

status_gap : F32
status_gap = 8.0

# The left column hides the Scene, so the Tree splits the window with the Scene pane.
tree_pane : Panes.Context, Panes.Widgets -> Ui.Node
tree_pane = |context, { buttons, focus, tree, .. }| {
	ui = theme_of(context).ui
	{ rows, selected } = tree_rows(context)
	titled = { ..Ui.default_panel, pad: { ..horizontal(8.0), top: 12.0, bottom: 6.0 } }
	content = match context.stage {
		Shows => [Panel(titled, [Card.caption(ui, context.shell.preview.prefab.name)]), tree.view({ rows, selected, buttons, theme: ui })]
		Says(_) => {
			words = Ui.text_in(ui.fonts.text, { str: "No Prefab is open. Its Groups show here.", size: Small, color: ui.detail_text })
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

# The Groups, and under the selected one the nodes that it holds. A Prefab
# without a Group shows its nodes. Only a Group takes a click, so the other rows
# have no id.
tree_rows : Panes.Context -> { rows : List(TreeView.Row), selected : [NoSelection, Selected(U64)] }
tree_rows = |context| {
	theme = theme_of(context)
	tree = context.shell.tree
	nodes = { rows: context.roots.map(|leaf| leaf_row(leaf, { theme, depth: 0 })), selected: NoSelection }
	match context.document {
		_ if tree.rows.is_empty() => nodes
		Source(_) => nodes
		Root => {
			rows: tree.rows.join_map(
				|row| {
					depth = row.path.len() - 1
					group = { id: PanelId.of(row.path, Row), label: row.name, depth, mark: theme.nodes.group, detail: "Group" }
					match facts_of(context, row.path) {
						Ok(facts) if tree.selection == Selected(row.path) => List.join([[group], facts.leaves.map(|leaf| leaf_row(leaf, { theme, depth: depth + 1 }))])
						_ => [group]
					}
				},
			),
			selected: match tree.selection {
				Selected(path) => Selected(PanelId.of(path, Row))
				NoSelection => NoSelection
			},
		}
	}
}

leaf_row : Groups.Leaf, { theme : Editor.Theme, depth : U64 } -> TreeView.Row
leaf_row = |leaf, { theme: { nodes, .. }, depth }| {
	{ detail, mark } = match leaf.kind {
		Draw => { detail: "Draw", mark: nodes.draw }
		Collider => { detail: "Collider", mark: nodes.collider }
		Prefab => { detail: "Prefab", mark: nodes.prefab }
		Group => { detail: "Group", mark: nodes.group }
		Other(name) => { detail: name, mark: nodes.other }
	}
	{ id: 0, label: leaf.name, depth, mark, detail }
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
				NoSelection => []
				Group(shown) => {
					{ mode, axes, .. } = context.controls
					card = PropertiesCard.view(shown, { prefab: context.shell.preview.prefab, facts: facts_of(context, shown.group.path), mode, axes, theme: theme_of(context), room, widgets })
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
	{ left, bottom } = Panes.scene_edges(widgets, window)
	is_narrow = window.width - ScenePane.margin - left < 640.0
	bottom - Bar.height - ScenePane.margin - 32.0 - (if (is_narrow) 52.0 else 0.0)
}

assets_pane : Panes.Context, { widgets : Panes.Widgets, window : ScenePane.Window } -> Ui.Node
assets_pane = |context, { widgets, window }| {
	theme = theme_of(context)
	shown = { assets: context.assets, room: assets_room(widgets, window) }
	pane = widgets.assets.pane({ shown, pictures: context.pictures, theme, buttons: widgets.buttons, focus: widgets.focus })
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
		pad: Ui.pad_all(6.0),
		gap: ui.gap.items,
	},
	modes.map(
		|{ id, mode, icon }| buttons.icon({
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
			direction: Row,
			pad: Ui.pad_all(4.0),
			gap: ui.gap.items,
			radius: 16.0,
		},
		List.join([
			[button(PanelId.axes, if (context.controls.axes == Local) "Local" else "World")],
			snap,
			[button(PanelId.frame, if (next_framing(context) == Whole) "Whole ${root_name(context)}" else "Frame Group")],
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
