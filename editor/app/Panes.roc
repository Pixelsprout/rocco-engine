import Groups
import Placement
import Saves
import ScenePane
import editor.Editor
import editor.Properties
import editor.Shell
import linalg.Quat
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
import ui.ValueField
import ui.Widget

## Keep Clay layout and the hit ids it assigns together. The app routes
## those ids without depending on the position or order of the Panels.
Panes := [].{

	## `Root` is the Prefab that the Editor started with. `Source` is one that it
	## places. The parent keeps the edits of the Root meanwhile.
	Document : [Root, Source({ node_count : U64, parent : Editor.Prefab })]

	## The Edit mode. `Select` shows the values alone. Each other one adds its
	## steps to the Properties card.
	Mode : [Select, Move, Rotate, Scale]

	Framing : [Whole, OneGroup(Editor.Path, Vec3.Vec3)]

	## What the person has picked in the app's own controls.
	Controls : { mode : Mode, axes : ScenePane.Axes, framing : Framing }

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
	}

	Action : [PickMode(Mode), SetAxes(ScenePane.Axes), SetFraming(Framing), OpenSource(Str), ReturnToRoot]

	start : Controls
	start = {
		mode: Select,
		axes: Local,
		framing: Whole,
	}

	new : [MacOS, Windows, Other] -> Widgets
	new = |system| {
		buttons: Button.idle,
		focus: Focus.none,
		menu: MenuBar.closed,
		name: TextField.new(system),
		number: NumberField.new(system),
		tree: TreeView.new({ id: tree_id, thumb: tree_id + 1 }),
		# The first Tree column is 291 of the 1440 pixels of the first window.
		split: Split.new({ handle: split_id, axis: Row, ratio: 291.0 / 1434.0, min: { first: 207.0, second: 540.0 } }),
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
			Group(properties) => { names: [name_field(properties.group, theme.ui)], values: axis_fields(properties, theme) }
		}
		fields = values.map(|value| value.field)
		# An open menu uses the arrows, so Tab does not start an edit under it.
		tabbed = if (menu.is_open()) [] else names.map(|field| field.id).concat(fields.map(|field| field.id))
		pointer = buttons.update({ input, results })
		keys = focus.update({ input, order: List.join([menu.focus_order(shown), [tree_id], tabbed]) })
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
			Selected(id) => context.shell.tree.rows.find_first(|row| row_id(row.path) == id).map_ok(|row| [Click(row.path)]) ?? []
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
	is_save_click = |context, events| context.saves.is_unsaved and events.contains(Clicked(save_id))

	## The View menu's item turns the light UI theme on and off.
	theme_commands : Context, List(Widget.Event) -> List(Editor.Command)
	theme_commands = |context, events| if events.contains(Clicked(theme_id)) {
		[SetTheme(if (is_light(context)) Editor.dark else Editor.light)]
	} else {
		[]
	}

	edits : Context, List(Widget.Event) -> Properties.Input
	edits = |context, events| match context.shell.properties {
		NoSelection => []
		Group({ group, .. }) => steps(group, context.controls).keep_oks(
			|step| if (events.contains(Clicked(step.id))) Ok(step.edit) else Err(Idle),
		)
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

	tree_id : U64
	tree_id = 60

	split_id : U64
	split_id = 63
}

# The handle of the Split has 6 pixels in the middle of the margin between the
# Tree and the Scene pane. Each Pane draws the rest of that margin.
inner_margin : F32
inner_margin = (ScenePane.margin - 6.0) / 2.0

# The Tree instance owns these ids. A reordered row keeps its hit target.
row_id : Editor.Path -> U64
row_id = |path| panel_id(1, path)

source_id : Editor.Path -> U64
source_id = |path| panel_id(2, path)

menu_source_id : Editor.Path -> U64
menu_source_id = |path| panel_id(3, path)

# Bit 63 is only for placed Prefab nodes, so a Panel id leaves it clear.
panel_id : U64, Editor.Path -> U64
panel_id = |key, path| Prefab.node_id(key, path).bitwise_and(0x7FFFFFFFFFFFFFFF)

back_id : U64
back_id = 1

menu_back_id : U64
menu_back_id = 6

save_id : U64
save_id = 7

axes_id : U64
axes_id = 30

frame_id : U64
frame_id = 31

theme_id : U64
theme_id = 32

theme_of : Panes.Context -> Editor.Theme
theme_of = |context| context.shell.preview.theme

is_light : Panes.Context -> Bool
is_light = |context| theme_of(context) == Editor.light

# `icon` is the left edge of the drawing in editor_icons.png.
modes : List({ id : U64, mode : Panes.Mode, icon : U32 })
modes = [
	{ id: 10, mode: Select, icon: 0 },
	{ id: 11, mode: Move, icon: 40 },
	{ id: 12, mode: Rotate, icon: 80 },
	{ id: 13, mode: Scale, icon: 120 },
]

bindings : Panes.Context -> List({ id : U64, action : Panes.Action })
bindings = |context| {
	other = if (context.controls.axes == Local) World else Local
	List.join([
		modes.map(|{ id, mode, .. }| { id, action: PickMode(mode) }),
		[{ id: axes_id, action: SetAxes(other) }, { id: frame_id, action: SetFraming(next_framing(context)) }],
		match context.document {
			Source(_) => [{ id: back_id, action: ReturnToRoot }, { id: menu_back_id, action: ReturnToRoot }]
			Root => sources(context).join_map(
				|{ path, name }| [
					{ id: source_id(path), action: OpenSource(name) },
					{ id: menu_source_id(path), action: OpenSource(name) },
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
	[
		{
			id: 20,
			label: "Prefab",
			items: List.join([
				if (context.saves.is_unsaved) [{ id: save_id, label: "Save ${root}", mark: NoMark }] else [],
				match context.document {
					Source(_) => [{ id: menu_back_id, label: "Back to ${root}", mark: NoMark }]
					Root => sources(context).map(
						|{ path, name }| { id: menu_source_id(path), label: "Open ${name}", mark: NoMark },
					)
				},
			]),
		},
		{
			id: 21,
			label: "View",
			items: List.join([
				match context.document {
					Source(_) => []
					Root => context.placement.grids.map(|{ id, title, state }| { id, label: title, mark: if (state == Highlighted) Marked else NoMark })
				},
				[{ id: theme_id, label: "Light theme", mark: if (is_light(context)) Marked else NoMark }],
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
save_status = |{ is_unsaved, result, lost }, { ui, room }| {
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
tree_tabs = Tabs.new({ tabs: [{ id: 62, label: "Tree" }], selected: 62 })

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
					group = { id: row_id(row.path), label: row.name, depth, mark: theme.nodes.group, detail: "Group" }
					match facts_of(context, row.path) {
						Ok(facts) if tree.selection == Selected(row.path) => List.join([[group], facts.leaves.map(|leaf| leaf_row(leaf, { theme, depth: depth + 1 }))])
						_ => [group]
					}
				},
			),
			selected: match tree.selection {
				Selected(path) => Selected(row_id(path))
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
				Group(properties) => [properties_card(context, { properties, widgets }), capsule(context, buttons)]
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

mode_rail : Panes.Mode, { ui : Ui.Theme, buttons : Button, icons : U32 } -> Ui.Node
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
			[button(axes_id, if (context.controls.axes == Local) "Local" else "World")],
			snap,
			[button(frame_id, if (next_framing(context) == Whole) "Whole ${root_name(context)}" else "Frame Group")],
		]),
	)
}

side_card_width : F32
side_card_width = 300.0

# The Card at the right edge of the Scene pane.
side_card : Ui.Theme, List(Ui.Node) -> Ui.Node
side_card = |ui, children| Panel({ ..in_parent(Card.panel(ui), { at: RightTop, offset: { x: -16.0, y: 16.0 } }), width: Fixed(side_card_width) }, children)

# A button that fills its row, for the cards.
wide_button : Button, { ui : Ui.Theme, id : U64, title : Ui.Text } -> Ui.Node
wide_button = |buttons, { ui, id, title }| {
	theme = Button.themed({ ..ui, radius: { ..ui.radius, button: ui.radius.field } }, Raised)
	Panel(
		{
			..buttons.panel({ id, width: Ui.grow, theme, focus: Focus.none }),
			height: Fixed(28.0),
			pad: Ui.default_panel.pad,
			child_align: { x: Center, y: Center },
		},
		[Text(title)],
	)
}

source_card : Panes.Context, { node_count : U64, buttons : Button } -> Ui.Node
source_card = |context, { node_count, buttons }| {
	ui = theme_of(context).ui
	side_card(
		ui,
		[
			Card.heading(
				ui,
				{
					title: context.shell.preview.prefab.name.drop_prefix("prefab/"),
					details: ["Source Prefab", "${node_count.to_str()} nodes"],
				},
			),
			wide_button(buttons, { ui, id: back_id, title: Ui.text_in(ui.fonts.text, { str: "Back to ${root_name(context)}", size: Body, color: ui.text }) }),
		],
	)
}

properties_card : Panes.Context, { properties : ShownGroup, widgets : Panes.Widgets } -> Ui.Node
properties_card = |context, { properties, widgets }| {
	theme = theme_of(context)
	{ ui, .. } = theme
	{ group, .. } = properties
	{ buttons, .. } = widgets
	values = axis_fields(properties, theme)
	row = |kind| value_row(values.keep_if(|value| value.kind == kind), { theme, widgets })
	pose = Groups.world(context.shell.preview.prefab, group.path)
	line = |str| Text(Ui.text_in(ui.fonts.code, { str, size: Small, color: ui.detail_text }))
	divided = |{ title, gap }, children| Card.divided(ui, Card.section({ theme: ui, title, gap }, children))
	sections = match facts_of(context, group.path) {
		Err(NotFound) => []
		Ok(facts) => List.join([
			match facts.source {
				NoSource => []
				Source(name) => [
					divided(
						{ title: "Prefab", gap: 6.0 },
						[
							ValueField.view(ui, { label: NoLabel, value: name }),
							wide_button(buttons, { ui, id: source_id(group.path), title: Ui.text_in(ui.fonts.text, { str: "Open source Prefab", size: Body, color: ui.text }) }),
						],
					),
				]
			},
			if (facts.draws == 0) [] else [divided({ title: "Draw", gap: 4.0 }, [line("${facts.draws.to_str()} Draws")])],
			match facts.box {
				NoBox => []
				Box(size) => {
					world = Vec3.mul(size, pose.scale)
					box = "Box ${NumberField.show(world.x)} x ${NumberField.show(world.y)} x ${NumberField.show(world.z)}"
					[divided({ title: "Collider", gap: 4.0 }, [line(box)])]
				}
			},
		])
	}
	step_row = |mode| step_rows(context, { group, mode, buttons })
	side_card(
		ui,
		List.join([
			[
				Widget.column(
					ui.gap.parts,
					[
						widgets.name.view({ field: name_field(group, ui), buttons, focus: widgets.focus, theme: ui }),
						Card.details(ui, ["Group", "[${Str.join_with(group.path.map(hex), ", ")}]"]),
					],
				),
				Card.section({ theme: ui, title: "Position", gap: ui.gap.parts }, [row(Position)].concat(step_row(Move))),
				Card.section({ theme: ui, title: "Rotation", gap: ui.gap.parts }, [row(Rotation)].concat(step_row(Rotate))),
				Card.section({ theme: ui, title: "Scale", gap: ui.gap.parts }, [row(Scale)].concat(step_row(Scale))),
				divided(
					{ title: "World Pose", gap: 4.0 },
					[
						line("pos ${NumberField.show(pose.pos.x)}, ${NumberField.show(pose.pos.y)}, ${NumberField.show(pose.pos.z)}"),
						line("rot ${NumberField.show(pose.rot.x)}, ${NumberField.show(pose.rot.y)}, ${NumberField.show(pose.rot.z)}, ${NumberField.show(pose.rot.w)}"),
					],
				),
			],
			sections,
		]),
	)
}

ShownGroup : { group : Editor.Group, degrees : Vec3.Vec3 }

name_field : Editor.Group, Ui.Theme -> TextField.Field
name_field = |{ path, name, .. }, ui| { id: panel_id(19, path), text: name, width: side_card_width - ui.pad.card.left - ui.pad.card.right }

AxisField : { kind : [Position, Rotation, Scale], field : NumberField.Field, edit : F32 -> Properties.Edit }

# The nine fields in Tab order. An edit changes one axis and keeps the others.
axis_fields : ShownGroup, Editor.Theme -> List(AxisField)
axis_fields = |{ group, degrees }, { ui, axes: colors, .. }| {
	id = |key| panel_id(key, group.path)
	width = (side_card_width - ui.pad.card.left - ui.pad.card.right - ui.gap.parts * 2.0) / 3.0
	axes = |{ kind, key, vec, limit }, edit| [
		{ kind, field: { id: id(key), value: vec.x, limit, label: { str: "x", color: colors.x }, width }, edit: |x| edit({ ..vec, x }) },
		{ kind, field: { id: id(key + 1), value: vec.y, limit, label: { str: "y", color: colors.y }, width }, edit: |y| edit({ ..vec, y }) },
		{ kind, field: { id: id(key + 2), value: vec.z, limit, label: { str: "z", color: colors.z }, width }, edit: |z| edit({ ..vec, z }) },
	]
	List.join([
		axes({ kind: Position, key: 20, vec: group.pos, limit: NoLimit }, |pos| Position(pos)),
		axes({ kind: Rotation, key: 23, vec: degrees, limit: NoLimit }, |turned| Degrees(turned)),
		axes({ kind: Scale, key: 26, vec: group.scale, limit: AboveZero }, |scale| Scale(scale)),
	])
}

value_row : List(AxisField), { theme : Editor.Theme, widgets : Panes.Widgets } -> Ui.Node
value_row = |values, { theme: { ui, .. }, widgets: { number, buttons, focus, .. } }| Widget.row(
	ui.gap.parts,
	values.map(|{ field, .. }| number.view({ field, buttons, focus, theme: ui })),
)

# One pair of buttons for each axis, below that axis.
step_rows : Panes.Context, { group : Editor.Group, mode : Panes.Mode, buttons : Button } -> List(Ui.Node)
step_rows = |context, { group, mode, buttons }| {
	found = if (context.controls.mode == mode) steps(group, context.controls) else []
	if found.is_empty() {
		return []
	}
	ui = theme_of(context).ui
	button = |step| wide_button(buttons, { ui, id: step.id, title: Ui.text_in(ui.fonts.code, { str: step.title, size: Small, color: ui.text }) })
	[Widget.row(ui.gap.parts, found.chunks_of(2).map(|pair| Widget.row(4.0, pair.map(button))))]
}

Step : { id : U64, title : Str, edit : Properties.Edit }

# Drawing and hit routing use the same Path and edit pair.
steps : Editor.Group, Panes.Controls -> List(Step)
steps = |group, { mode, axes, .. }| {
	pair = |{ key, amount, adjust }| [
		{
			id: panel_id(key * 2, group.path),
			title: "-${amount}",
			edit: adjust(-1.0),
		},
		{
			id: panel_id(key * 2 + 1, group.path),
			title: "+${amount}",
			edit: adjust(1.0),
		},
	]
	move = |key, dir| {
		along = if (axes == Local) Quat.rotate(dir, group.rot) else dir
		pair({
			key,
			amount: "0.5",
			adjust: |sign| Position(Vec3.add(group.pos, Vec3.scale(along, sign * 0.5))),
		})
	}
	match mode {
		Select => []
		Move => List.join([
			move(2, { x: 1.0, y: 0.0, z: 0.0 }),
			move(3, { x: 0.0, y: 1.0, z: 0.0 }),
			move(4, { x: 0.0, y: 0.0, z: 1.0 }),
		])
		Rotate => pair({
			key: 5,
			amount: "15 deg yaw",
			adjust: |sign| Rotation(turn(group.rot, sign)),
		})
		Scale => pair({
			key: 6,
			amount: "0.125",
			adjust: |sign| {
				next = Vec3.add(group.scale, Vec3.scale(Vec3.one, sign * 0.125))
				Scale(if (next.x > 0.0 and next.y > 0.0 and next.z > 0.0) next else group.scale)
			},
		})
	}
}

# Keep the authored quaternion unit length across repeated 15 degree steps.
turn : Quat.Quat, F32 -> Quat.Quat
turn = |rot, step| Quat.normalize(Quat.mul(rot, Quat.from_yaw(step * 3.1415927 / 12.0)))

hex : U64 -> Str
hex = |id| {
	digits = List.from_iter((0.U8).to(15)).map(
		|index| {
			nibble = id.shr_zf_wrap(60 - index * 4).bitwise_and(15).to_u8_wrap()
			if (nibble < 10) '0' + nibble else 'a' + nibble - 10
		},
	)
	"0x${Str.from_utf8_lossy(digits)}"
}

## An id shows all its 16 digits.
expect hex(0x9057650765bacd2f) == "0x9057650765bacd2f"

## A project shows the last two parts of its path, with either separator.
expect ["examples/village", "/home/pip/games/village/", "C:\\games\\village", "village"].map(project_label) == ["examples/village", "games/village", "games/village", "village"]
