import Groups
import PanelId
import Placement
import PropertiesCard
import Saves
import ScenePane
import SideCard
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
import ui.Split
import ui.Tabs
import ui.TextField
import ui.TreeView
import ui.Ui
import ui.Widget

## Builds the layout and routes the hits of its Panels. The app names each
## Panel by its PanelId, so no route depends on the place or the order.
Panes := [].{

	## `Root` is the Prefab that the Editor started with. `Source` is one that it
	## places. The parent keeps the edits of the Root and their undo meanwhile.
	Document : [Root, Source({ node_count : U64, parent : Shell })]

	Framing : [Whole, OneGroup(Editor.Path, Vec3.Vec3)]

	## What the person has picked in the app's own controls.
	Controls : { mode : PropertiesCard.Mode, axes : ScenePane.Axes, framing : Framing }

	## The state of the widgets. `focus` moves along the menu titles, the Tree
	## and the fields of the Properties card, `name` first. `split` has the handle between the
	## Tree and the Scene pane.
	Widgets : { buttons : Button, focus : Focus, menu : MenuBar, name : TextField, number : NumberField, tree : TreeView, split : Split }

	## What the start arguments name: the project folder and the Root.
	Project : { folder : Str, root : Str }

	Context : {
		project : Project,
		shell : Shell.View,
		document : Document,
		controls : Controls,
		facts : List(Groups.Facts),
		roots : List(Groups.Leaf),
		placement : Placement.View,
		saves : Saves.View,
		history : History,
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
	}

	## Gives the clicks of the pointer and the keys, the Group that the person
	## picked in the Tree and the name or the number that they typed. The context
	## is the one that the last `view` drew. `is_saving` ends the edit of a field,
	## so the save holds it.
	update : { context : Context, widgets : Widgets, input : Vocabulary.Input, results : Vocabulary.QueryResults, is_saving : Bool, dt : F32 } -> { widgets : Widgets, events : List(Widget.Event), tree : List([Click(Editor.Path)]), typed : Properties.Input, commands : List(Command) }
	update = |{ context, widgets: { buttons, focus, menu, name, number, tree, split }, input, results, is_saving, dt }| {
		shown = menus(context)
		theme = theme_of(context)
		{ names, values } = match context.shell.properties {
			NoSelection => { names: [], values: [] }
			Group(shown_group) => { names: [PropertiesCard.name_field(shown_group.group, theme.ui)], values: PropertiesCard.axis_fields(shown_group, theme) }
		}
		fields = values.map(|value| value.field)
		# An open menu uses the arrows, so Tab does not start an edit under it.
		tabbed = if (menu.is_open()) [] else names.map(|field| field.id).concat(fields.map(|field| field.id))
		pointer = buttons.update({ input, results })
		keys = focus.update({ input, order: List.join([menu.focus_order(shown), [PanelId.tree], tabbed]) })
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
		{ rows, selected } = tree_rows(context)
		moved = tree.update({ rows, selected, input, results, events, focus: opened.focus, dt })
		picked = match moved.selection {
			Selected(id) => context.shell.tree.rows.find_first(|row| PanelId.of(row.path, Row) == id).map_ok(|row| [Click(row.path)]) ?? []
			Unchanged => []
		}
		{
			widgets: { buttons: pointer.buttons, focus: moved.focus, menu: opened.bar, name: named.text, number: entered.number, tree: moved.tree, split: split.update({ input, results, size: input.window.width }) },
			events,
			tree: picked,
			typed,
			commands: entered.copies.concat(named.copies).map(|text| Copy(text)),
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

	## Undo and Redo are apart from the actions, because they are for the Shell.
	history_click : List(Widget.Event) -> [Stay, Undo, Redo]
	history_click = |events| if (events.contains(Clicked(PanelId.undo))) Undo else if (events.contains(Clicked(PanelId.redo))) Redo else Stay

	## The View menu's item turns the light UI theme on and off.
	theme_commands : Context, List(Widget.Event) -> List(Editor.Command)
	theme_commands = |context, events| if events.contains(Clicked(PanelId.theme)) {
		[SetTheme(if (is_light(context)) Editor.dark else Editor.light)]
	} else {
		[]
	}

	edits : Context, List(Widget.Event) -> Properties.Input
	edits = |context, events| match context.shell.properties {
		NoSelection => []
		Group({ group, .. }) => PropertiesCard.edits(group, { mode: context.controls.mode, axes: context.controls.axes, events })
	}

	view : Context, { widgets : Widgets, icons : U32, width : F32 } -> List(Element)
	view = |context, { widgets, icons, width }| {
		root : Ui.Node
		root = Panel(
			{
				..Ui.default_panel,
				direction: Col,
				width: Ui.grow,
				height: Ui.grow,
			},
			[
				Panel({ ..Ui.default_panel, height: Fixed(ScenePane.bar_height) }, []),
				Panel(
					{ ..Ui.default_panel, width: Ui.grow, height: Ui.grow },
					[
						widgets.split.view({
							first: tree_pane(context, widgets),
							second: scene_pane(context, { widgets, icons }),
							size: width,
							buttons: widgets.buttons,
							theme: theme_of(context).ui,
						}),
					],
				),
				# The last floating Panel is on top, so an open menu covers the Panes.
				menu_bar(context, { widgets, icons, width }),
			],
		)
		[root.build({ panel: |config, children| Panel(config, children), text: |text| Text(text) })]
	}

	## The left edge of the Scene pane in a window of `width` pixels.
	scene_left : Widgets, F32 -> F32
	scene_left = |{ split, .. }, width| width - split.sizes(width).second + inner_margin
}

# The handle of the Split is in the middle of the margin between the
# Tree and the Scene pane. Each Pane draws the rest of that margin.
inner_margin : F32
inner_margin = (ScenePane.margin - Split.handle_size) / 2.0

theme_of : Panes.Context -> Editor.Theme
theme_of = |context| context.shell.preview.theme

is_light : Panes.Context -> Bool
is_light = |context| theme_of(context) == Editor.light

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
					Root => context.placement.grids.map(|{ id, title, state }| { id, label: title, mark: if (state == Highlighted) Marked else NoMark })
				},
				[{ id: PanelId.theme, label: "Light theme", mark: if (is_light(context)) Marked else NoMark }],
			]),
		},
	]
}

root_name : Panes.Context -> Str
root_name = |context| context.project.root.drop_prefix("prefab/")

# The end of the path tells two projects apart, and a full path has no room.
project_label : Str -> Str
project_label = |folder| {
	parts = Str.join_with(folder.split_on("\\"), "/").split_on("/").keep_if(|part| part != "")
	Str.join_with(parts.take_last(2), "/")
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
	project = Ui.text_in(ui.fonts.code, { str: project_label(context.project.folder), size: Small, color: ui.detail_text })
	path = Panel(in_parent(Ui.default_panel, { at: CenterCenter, offset: { x: 0.0, y: 0.0 } }), [Text(project)])
	titles = widgets.menu.view({ menus: menus(context), buttons: widgets.buttons, focus: widgets.focus, theme: ui })
	space = Panel({ ..Ui.default_panel, width: Ui.grow }, [])
	# The centred path takes half its width from the right side.
	status = save_status(context.saves, { ui, room: (width - Ui.measure_text(project).width) / 2.0 - 32.0 })
	Panel(
		{
			..Ui.default_panel,
			direction: Col,
			width: Ui.grow,
			height: Fixed(ScenePane.bar_height),
			background: ui.surface,
			floating: Float({ to: Parent, attach: LeftTop, on: LeftTop, offset: { x: 0.0, y: 0.0 } }),
		},
		[
			Panel(
				{
					..Ui.default_panel,
					width: Ui.grow,
					height: Ui.grow,
					gap: ui.gap.items,
					pad: horizontal(12.0),
					child_align: { x: Start, y: Center },
				},
				[path, wordmark(icons, theme.logo), titles, space, status],
			),
			Card.rule(ui),
		],
	)
}

save_status : Saves.View, { ui : Ui.Theme, room : F32 } -> Ui.Node
save_status = |{ is_unsaved, result, lost, no_undo }, { ui, room }| {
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
	])
	error = if (problems.is_empty()) [] else [Text(Ui.fit_text(Ui.text_in(ui.fonts.text, { str: Str.join_with(problems, " "), size: Small, color: ui.error }), room - badge.width))]
	Panel({ ..Ui.default_panel, gap: status_gap, child_align: { x: Start, y: Center } }, error.concat(badge.parts))
}

status_gap : F32
status_gap = 8.0

wordmark : U32, Ui.Rgba -> Ui.Node
wordmark = |icons, tint| Panel(
	{ ..Ui.default_panel, width: Fixed(82.0) },
	[
		Panel(
			{
				..Ui.default_panel,
				width: Fixed(68.0),
				height: Fixed(30.0),
				image: if (icons == 0) NoImage else Show({ ..Image.default, id: icons, region: Px({ x: 0, y: 44, w: 136, h: 60 }), tint }, Stretch),
			},
			[],
		),
	],
)

# The left column hides the Scene, so the Tree splits the window with the Scene pane.
tree_pane : Panes.Context, Panes.Widgets -> Ui.Node
tree_pane = |context, { buttons, focus, tree, .. }| {
	ui = theme_of(context).ui
	{ rows, selected } = tree_rows(context)
	prefab = Panel(
		{ ..Ui.default_panel, pad: { ..horizontal(8.0), top: 12.0, bottom: 6.0 } },
		[Card.caption(ui, context.shell.preview.prefab.name)],
	)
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
					pad: Ui.pad_all(8.0),
					gap: ui.gap.items,
				},
				[tree_tabs.view({ buttons, focus, theme: ui }), prefab, tree.view({ rows, selected, buttons, theme: ui })],
			),
		],
	)
}

tree_tabs : Tabs
tree_tabs = Tabs.new({ tabs: [{ id: PanelId.tree_tab, label: "Tree" }], selected: PanelId.tree_tab })

# The Groups, and under the selected one the nodes that it holds. Only a Group
# takes a click, so the other rows have no id.
tree_rows : Panes.Context -> { rows : List(TreeView.Row), selected : [NoSelection, Selected(U64)] }
tree_rows = |context| {
	theme = theme_of(context)
	tree = context.shell.tree
	match context.document {
		Source(_) => { rows: context.roots.map(|leaf| leaf_row(leaf, { theme, depth: 0 })), selected: NoSelection }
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
# Strips cover the rest of the margin on the three sides without the handle.
scene_pane : Panes.Context, { widgets : Panes.Widgets, icons : U32 } -> Ui.Node
scene_pane = |context, { widgets, icons }| {
	{ buttons, .. } = widgets
	ui = theme_of(context).ui
	fill = { ..Ui.default_panel, width: Ui.grow, height: Ui.grow }
	border = { width: inner_margin, color: ui.window }
	floats = match context.document {
		Source({ node_count, .. }) => [source_card(context, { node_count, buttons })]
		Root => [mode_rail(context.controls.mode, { ui, buttons, icons })].concat(
			match context.shell.properties {
				NoSelection => []
				Group(shown) => {
					{ mode, axes, .. } = context.controls
					card = PropertiesCard.view(shown, { prefab: context.shell.preview.prefab, facts: facts_of(context, shown.group.path), mode, axes, theme: theme_of(context), widgets })
					[card, capsule(context, buttons)]
				}
			},
		)
	}
	surface = Panel({ ..fill, radius: ui.radius.card, border: ui.border }, floats)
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
	Panel({ ..fill, direction: Col }, [strip, Panel(fill, [Panel({ ..fill, border }, [rounded]), side]), strip])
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

source_card : Panes.Context, { node_count : U64, buttons : Button } -> Ui.Node
source_card = |context, { node_count, buttons }| {
	ui = theme_of(context).ui
	SideCard.view(
		ui,
		[
			Card.heading(
				ui,
				{
					title: context.shell.preview.prefab.name.drop_prefix("prefab/"),
					details: ["Source Prefab", "${node_count.to_str()} nodes"],
				},
			),
			SideCard.button(buttons, { ui, id: PanelId.source_back, title: Ui.text_in(ui.fonts.text, { str: "Back to ${root_name(context)}", size: Body, color: ui.text }) }),
		],
	)
}

## A project shows the last two parts of its path, with either separator.
expect ["examples/village", "/home/pip/games/village/", "C:\\games\\village", "village"].map(project_label) == ["examples/village", "games/village", "games/village", "village"]
