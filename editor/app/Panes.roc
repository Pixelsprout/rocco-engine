import Groups
import Parts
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
import pf.Vocabulary exposing [Element]
import ui.Button
import ui.Ui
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

	Menu : [PrefabMenu, ViewMenu]

	Framing : [Whole, OneGroup(Editor.Path, Vec3.Vec3)]

	## What the person has picked in the app's own controls.
	Controls : { mode : Mode, menu : [Closed, Opened(Menu)], axes : ScenePane.Axes, framing : Framing }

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

	Action : [PickMode(Mode), ToggleMenu(Menu), SetAxes(ScenePane.Axes), SetFraming(Framing), OpenSource(Str), ReturnToRoot]

	start : Controls
	start = {
		mode: Select,
		menu: Closed,
		axes: Local,
		framing: Whole,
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

	## An open menu closes on an item, on Escape and on a press outside it.
	## The click on its title comes as an action.
	menu_after : Context, { events : List(Widget.Event), escape : [Pressed, Up] } -> [Closed, Opened(Menu)]
	menu_after = |context, { events, escape }| match context.controls.menu {
		Closed => Closed
		Opened(open) => {
			titles = menus(context).map(|menu| menu.id)
			items = menus(context).keep_if(|menu| menu.menu == open).join_map(|menu| menu.items).map(|item| item.id)
			is_done = events.any(
				|event| match event {
					Pressed(Over(id)) => !titles.contains(id) and !items.contains(id)
					Pressed(Nowhere) => True
					Clicked(id) => items.contains(id)
				},
			)
			if (escape == Pressed or is_done) Closed else Opened(open)
		}
	}

	## The View menu's item turns the light UI theme on and off.
	theme_commands : Context, List(Widget.Event) -> List(Editor.Command)
	theme_commands = |context, events| if events.contains(Clicked(theme_id)) {
		[SetTheme(if (is_light(context)) Editor.dark else Editor.light)]
	} else {
		[]
	}

	tree_clicks : Shell.View, List(Widget.Event) -> List([Click(Editor.Path)])
	tree_clicks = |shell, events| shell.tree.rows.keep_oks(
		|row| if (events.contains(Clicked(row_id(row.path)))) Ok(Click(row.path)) else Err(Idle),
	)

	edits : Context, List(Widget.Event) -> Properties.Input
	edits = |context, events| match context.shell.properties {
		NoSelection => []
		Group(group) => steps(group, context.controls).keep_oks(
			|step| if (events.contains(Clicked(step.id))) Ok(step.edit) else Err(Idle),
		)
	}

	view : Context, { buttons : Button, icons : U32, scroll : F32, width : F32 } -> List(Element)
	view = |context, { buttons, icons, scroll, width }| [
		Panel(
			{
				..Ui.default_panel,
				direction: Col,
				width: Parts.grow,
				height: Parts.grow,
			},
			[
				Panel({ ..Ui.default_panel, height: Fixed(ScenePane.bar_height) }, []),
				Panel(
					{ ..Ui.default_panel, width: Parts.grow, height: Parts.grow },
					[tree_pane(context, { buttons, scroll }), scene_pane(context, { buttons, icons })],
				),
				# The last floating Panel is on top, so an open menu covers the Panes.
				menu_bar(context, { buttons, icons, width }),
			],
		),
	]

	tree_id : U64
	tree_id = 60

	row_height : F32
	row_height = 34.0
}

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
		menus(context).map(|{ id, menu, .. }| { id, action: ToggleMenu(menu) }),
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
	Group(group) => {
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

MenuItem : { id : U64, title : Str, mark : [Marked, NoMark] }

MenuView : { id : U64, menu : Panes.Menu, title : Str, items : List(MenuItem) }

# A menu with no working item is left out.
menus : Panes.Context -> List(MenuView)
menus = |context| {
	root = root_name(context)
	[
		{
			id: 20,
			menu: PrefabMenu,
			title: "Prefab",
			items: List.join([
				if (context.saves.is_unsaved) [{ id: save_id, title: "Save ${root}", mark: NoMark }] else [],
				match context.document {
					Source(_) => [{ id: menu_back_id, title: "Back to ${root}", mark: NoMark }]
					Root => sources(context).map(
						|{ path, name }| { id: menu_source_id(path), title: "Open ${name}", mark: NoMark },
					)
				},
			]),
		},
		{
			id: 21,
			menu: ViewMenu,
			title: "View",
			items: List.join([
				match context.document {
					Source(_) => []
					Root => context.placement.grids.map(|{ id, title, state }| { id, title, mark: if (state == Highlighted) Marked else NoMark })
				},
				[{ id: theme_id, title: "Light theme", mark: if (is_light(context)) Marked else NoMark }],
			]),
		},
	].keep_if(|menu| !menu.items.is_empty())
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

menu_bar : Panes.Context, { buttons : Button, icons : U32, width : F32 } -> Element
menu_bar = |context, { buttons, icons, width }| {
	theme = theme_of(context)
	ui = theme.ui
	titles = menus(context).map(
		|menu| {
			is_open = context.controls.menu == Opened(menu.menu)
			title = Parts.tab(
				buttons,
				{
					ui,
					id: menu.id,
					title: menu.title,
					radius: ui.radius.field,
					state: if (is_open) Tab else Idle,
				},
			)
			Panel(Ui.default_panel, if (is_open) [title, menu_list(menu.items, { ui, buttons })] else [title])
		},
	)
	project = Parts.mono(project_label(context.project.folder), { ui, size: Small, color: ui.detail_text })
	path = Panel(in_parent(Ui.default_panel, { at: CenterCenter, offset: { x: 0.0, y: 0.0 } }), [Text(project)])
	space = Panel({ ..Ui.default_panel, width: Parts.grow }, [])
	# The centred path takes half its width from the right side.
	status = save_status(context.saves, { ui, room: (width - Ui.measure_text(project).width) / 2.0 - 32.0 })
	Panel(
		{
			..Ui.default_panel,
			direction: Col,
			width: Parts.grow,
			height: Fixed(ScenePane.bar_height),
			background: ui.surface,
			floating: Float({ to: Parent, attach: LeftTop, on: LeftTop, offset: { x: 0.0, y: 0.0 } }),
		},
		[
			Panel(
				{
					..Ui.default_panel,
					width: Parts.grow,
					height: Parts.grow,
					gap: ui.gap.items,
					pad: horizontal(12.0),
					child_align: { x: Start, y: Center },
				},
				List.join([[path, wordmark(icons, theme.logo)], titles, [space, status]]),
			),
			Parts.rule(ui),
		],
	)
}

save_status : Saves.View, { ui : Ui.Theme, room : F32 } -> Element
save_status = |{ is_unsaved, result, lost }, { ui, room }| {
	mark = |title, color| {
		label = Parts.plain(title, { ui, size: Small, color: ui.text })
		{
			parts: [Parts.block({ size: 8.0, radius: 4.0, color }), Text(label)],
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
	error = if (problems.is_empty()) [] else [Text(Ui.fit_text(Parts.plain(Str.join_with(problems, " "), { ui, size: Small, color: ui.error }), room - badge.width))]
	Panel({ ..Ui.default_panel, gap: status_gap, child_align: { x: Start, y: Center } }, error.concat(badge.parts))
}

status_gap : F32
status_gap = 8.0

wordmark : U32, Ui.Rgba -> Element
wordmark = |icons, tint| Panel(
	{ ..Ui.default_panel, width: Fixed(82.0) },
	[
		Panel(
			{
				..Ui.default_panel,
				width: Fixed(68.0),
				height: Fixed(30.0),
				image: sprite(
					icons,
					{
						region: {
							x: 0,
							y: 44,
							w: 136,
							h: 60,
						},
						tint,
					},
				),
			},
			[],
		),
	],
)

sprite : U32, { region : { x : U32, y : U32, w : U32, h : U32 }, tint : Ui.Rgba } -> [NoImage, Show(Ui.Image, [Stretch, Fit])]
sprite = |icons, { region, tint }| if (icons == 0) NoImage else Show(
	{
		..Image.default,
		id: icons,
		region: Px(region),
		tint,
	},
	Stretch,
)

menu_list : List(MenuItem), { ui : Ui.Theme, buttons : Button } -> Element
menu_list = |items, { ui, buttons }| Panel(
	{
		..Parts.surface(ui),
		width: Fixed(220.0),
		pad: Ui.pad_all(6.0),
		gap: ui.gap.items,
		background: ui.surface,
		floating: Float({
			to: Parent,
			attach: LeftTop,
			on: LeftBottom,
			offset: { x: 0.0, y: 10.0 },
		}),
	},
	items.map(
		|item| Panel(
			{
				..Parts.clickable(buttons, { ui, id: item.id, state: Idle }),
				width: Parts.grow,
				height: Fixed(32.0),
				radius: ui.radius.field,
				pad: Parts.beside_label(ui),
			},
			[
				Text(Parts.plain(item.title, { ui, size: Body, color: ui.text })),
				Panel({ ..Ui.default_panel, width: Parts.grow }, []),
				Parts.block({
					size: 8.0,
					radius: 4.0,
					color: if (item.mark == Marked) ui.accent else Parts.clear,
				}),
			],
		),
	),
)

# The left column hides the Scene, so the Tree splits the window with the Scene pane.
tree_pane : Panes.Context, { buttons : Button, scroll : F32 } -> Element
tree_pane = |context, { buttons, scroll }| {
	theme = theme_of(context)
	ui = theme.ui
	tree = context.shell.tree
	rows = match context.document {
		Source(_) => context.roots.map(|leaf| leaf_row(leaf, { theme, indent: 10.0 }))
		Root => tree.rows.join_map(
			|row| {
				is_selected = tree.selection == Selected(row.path)
				indent = 10.0 + 18.0 * (row.path.len().to_f32() - 1.0)
				leaves = match facts_of(context, row.path) {
					Ok(facts) if is_selected => facts.leaves.map(|leaf| leaf_row(leaf, { theme, indent: indent + 18.0 }))
					_ => []
				}
				group = group_row(
					buttons,
					{
						theme,
						id: row_id(row.path),
						name: row.name,
						indent,
						state: if (is_selected) Active else Idle,
					},
				)
				[group].concat(leaves)
			},
		)
	}
	title = Panel(
		{
			..Ui.default_panel,
			height: Fixed(32.0),
			background: ui.hover,
			radius: ui.radius.field,
			pad: Parts.beside_label(ui),
			child_align: { x: Start, y: Center },
		},
		[Text(Parts.plain("Tree", { ui, size: Body, color: ui.text }))],
	)
	prefab = Panel(
		{ ..Ui.default_panel, pad: { ..horizontal(8.0), top: 12.0, bottom: 6.0 } },
		[Parts.section(ui, context.shell.preview.prefab.name)],
	)
	list = Panel(
		{
			..Ui.default_panel,
			id: Panes.tree_id,
			direction: Col,
			gap: ui.gap.items,
			width: Parts.grow,
			height: Parts.grow,
			overflow: Scroll({ x: 0.0, y: -scroll }),
		},
		rows,
	)
	Panel(
		{
			..Ui.default_panel,
			# The frame of the Scene pane draws the last margin.
			width: Fixed(ScenePane.left - ScenePane.margin),
			height: Parts.grow,
			background: ui.window,
			pad: { ..Ui.pad_all(ScenePane.margin), right: 0.0 },
		},
		[
			Panel(
				{
					..Parts.surface(ui),
					width: Parts.grow,
					height: Parts.grow,
					pad: Ui.pad_all(tree_pad),
					gap: ui.gap.items,
				},
				[title, prefab, list],
			),
		],
	)
}

group_row : Button, { theme : Editor.Theme, id : U64, name : Str, indent : F32, state : [Active, Tab, Idle] } -> Element
group_row = |buttons, { theme, id, name, indent, state }| {
	{ ui, nodes, .. } = theme
	is_active = state == Active
	Panel(
		row_config(Parts.clickable(buttons, { ui, id, state }), indent),
		row_parts(
			ui,
			{
				name,
				kind: "Group",
				square: if (is_active) ui.on_accent else nodes.group,
				text: if (is_active) ui.on_accent else ui.text,
				detail: if (is_active) ui.detail_on_accent else ui.detail_text,
				indent,
			},
		),
	)
}

leaf_row : Groups.Leaf, { theme : Editor.Theme, indent : F32 } -> Element
leaf_row = |leaf, { theme, indent }| {
	{ ui, nodes, .. } = theme
	{ kind, square } = match leaf.kind {
		Draw => { kind: "Draw", square: nodes.draw }
		Collider => { kind: "Collider", square: nodes.collider }
		Prefab => { kind: "Prefab", square: nodes.prefab }
		Group => { kind: "Group", square: nodes.group }
		Other(name) => { kind: name, square: nodes.other }
	}
	Panel(
		row_config(Ui.default_panel, indent),
		row_parts(
			ui,
			{
				name: leaf.name,
				kind,
				square,
				text: ui.quiet_text,
				detail: ui.detail_text,
				indent,
			},
		),
	)
}

row_config : Ui.PanelConfig, F32 -> Ui.PanelConfig
row_config = |config, indent| {
	..config,
	width: Parts.grow,
	height: Fixed(Panes.row_height),
	gap: row_gap,
	pad: { ..horizontal(row_pad), left: indent },
	child_align: { x: Start, y: Center },
}

tree_pad : F32
tree_pad = 8.0

# What the margins of the window and the pads of the Tree's card leave.
row_width : F32
row_width = ScenePane.left - ScenePane.margin * 2.0 - tree_pad * 2.0

row_pad : F32
row_pad = 10.0

row_gap : F32
row_gap = 10.0

row_square : F32
row_square = 8.0

row_parts : Ui.Theme, { name : Str, kind : Str, square : Ui.Rgba, text : Ui.Rgba, detail : Ui.Rgba, indent : F32 } -> List(Element)
row_parts = |ui, { name, kind, square, text, detail, indent }| {
	tail = Parts.mono(kind, { ui, size: Small, color: detail })
	room = row_width - indent - row_pad - row_square - row_gap * 2.0 - Ui.measure_text(tail).width - 2.0
	[
		Parts.block({ size: row_square, radius: 2.0, color: square }),
		Panel({ ..Ui.default_panel, width: Parts.grow }, [Text(Ui.fit_text(Parts.plain(name, { ui, size: Body, color: text }), room))]),
		Text(tail),
	]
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

# Two thick borders cover the Scene around the Scene pane. The inner one rounds
# the pane's corners, and the square one covers what its outer corners leave open.
scene_pane : Panes.Context, { buttons : Button, icons : U32 } -> Element
scene_pane = |context, { buttons, icons }| {
	ui = theme_of(context).ui
	fill = { ..Ui.default_panel, width: Parts.grow, height: Parts.grow }
	border = { width: ScenePane.margin, color: ui.window }
	floats = match context.document {
		Source({ node_count, .. }) => [source_card(context, { node_count, buttons })]
		Root => [mode_rail(context.controls.mode, { ui, buttons, icons })].concat(
			match context.shell.properties {
				NoSelection => []
				Group(group) => [properties_card(context, { group, buttons }), capsule(context, buttons)]
			},
		)
	}
	surface = Panel({ ..fill, radius: ui.radius.card, border: ui.border }, floats)
	rounded = Panel(
		{
			..fill,
			pad: Ui.pad_all(ScenePane.margin),
			radius: ui.radius.card + ScenePane.margin,
			border,
		},
		[surface],
	)
	Panel({ ..fill, border }, [rounded])
}

mode_rail : Panes.Mode, { ui : Ui.Theme, buttons : Button, icons : U32 } -> Element
mode_rail = |active, { ui, buttons, icons }| Panel(
	{
		..in_parent(Parts.surface(ui), { at: LeftTop, offset: { x: 16.0, y: 16.0 } }),
		pad: Ui.pad_all(6.0),
		gap: ui.gap.items,
	},
	modes.map(
		|{ id, mode, icon }| {
			is_active = mode == active
			image = sprite(
				icons,
				{
					region: {
						x: icon,
						y: 0,
						w: 36,
						h: 36,
					},
					tint: if (is_active) ui.on_accent else ui.text,
				},
			)
			Panel(
				{
					..Parts.clickable(buttons, { ui, id, state: if (is_active) Active else Idle }),
					width: Fixed(32.0),
					height: Fixed(32.0),
					child_align: Parts.centered,
				},
				[Panel({ ..Ui.default_panel, width: Fixed(18.0), height: Fixed(18.0), image }, [])],
			)
		},
	),
)

capsule : Panes.Context, Button -> Element
capsule = |context, buttons| {
	ui = theme_of(context).ui
	button = |id, title| Parts.tab(
		buttons,
		{
			ui,
			id,
			title,
			radius: 16.0,
			state: Idle,
		},
	)
	snap = match context.placement.snap {
		Snap(control) => [button(control.id, control.title)]
		NoSnap => []
	}
	Panel(
		{
			..in_parent(Parts.surface(ui), { at: LeftBottom, offset: { x: 16.0, y: -16.0 } }),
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

card : Ui.Theme, List(Element) -> Element
card = |ui, children| Panel(
	{
		..in_parent(Parts.surface(ui), { at: RightTop, offset: { x: -16.0, y: 16.0 } }),
		width: Fixed(300.0),
		pad: ui.pad.card,
		gap: 12.0,
	},
	children,
)

heading : Ui.Theme, { title : Str, kind : Str, detail : Str } -> Element
heading = |ui, { title, kind, detail }| Parts.column(
	4.0,
	[
		Text(Parts.plain(title, { ui, size: Title, color: ui.text })),
		Parts.row(
			6.0,
			[
				Text(Parts.mono(kind, { ui, size: Small, color: ui.detail_text })),
				Parts.block({ size: 3.0, radius: 1.5, color: ui.detail_text }),
				Text(Parts.mono(detail, { ui, size: Small, color: ui.detail_text })),
			],
		),
	],
)

below_rule : { ui : Ui.Theme, gap : F32 }, List(Element) -> Element
below_rule = |{ ui, gap }, children| Parts.column(10.0, [Parts.rule(ui), Parts.column(gap, children)])

# A button that fills its row, for the cards.
wide_button : Button, { ui : Ui.Theme, id : U64, title : Ui.Text } -> Element
wide_button = |buttons, { ui, id, title }| Panel(
	{
		..Parts.clickable(buttons, { ui, id, state: Tab }),
		width: Parts.grow,
		height: Fixed(28.0),
		radius: ui.radius.field,
		child_align: Parts.centered,
	},
	[Text(title)],
)

source_card : Panes.Context, { node_count : U64, buttons : Button } -> Element
source_card = |context, { node_count, buttons }| {
	ui = theme_of(context).ui
	card(
		ui,
		[
			heading(
				ui,
				{
					title: context.shell.preview.prefab.name.drop_prefix("prefab/"),
					kind: "Source Prefab",
					detail: "${node_count.to_str()} nodes",
				},
			),
			wide_button(buttons, { ui, id: back_id, title: Parts.plain("Back to ${root_name(context)}", { ui, size: Body, color: ui.text }) }),
		],
	)
}

properties_card : Panes.Context, { group : Editor.Group, buttons : Button } -> Element
properties_card = |context, { group, buttons }| {
	{ ui, axes, .. } = theme_of(context)
	pose = Groups.world(context.shell.preview.prefab, group.path)
	line = |str| Text(Parts.mono(str, { ui, size: Small, color: ui.detail_text }))
	sections = match facts_of(context, group.path) {
		Err(NotFound) => []
		Ok(facts) => List.join([
			match facts.source {
				NoSource => []
				Source(name) => [
					below_rule(
						{ ui, gap: 6.0 },
						[
							Parts.section(ui, "Prefab"),
							Panel(Parts.field(ui), [Text(Parts.mono(name, { ui, size: Body, color: ui.text }))]),
							wide_button(buttons, { ui, id: source_id(group.path), title: Parts.plain("Open source Prefab", { ui, size: Body, color: ui.text }) }),
						],
					),
				]
			},
			if (facts.draws == 0) [] else [below_rule({ ui, gap: 4.0 }, [Parts.section(ui, "Draw"), line("${facts.draws.to_str()} Draws")])],
			match facts.box {
				NoBox => []
				Box(size) => {
					world = Vec3.mul(size, pose.scale)
					box = "Box ${decimal(world.x)} x ${decimal(world.y)} x ${decimal(world.z)}"
					[below_rule({ ui, gap: 4.0 }, [Parts.section(ui, "Collider"), line(box)])]
				}
			},
		])
	}
	step_row = |mode| step_rows(context, { group, mode, buttons })
	card(
		ui,
		List.join([
			[
				heading(
					ui,
					{
						title: group.name,
						kind: "Group",
						detail: "[${Str.join_with(group.path.map(hex), ", ")}]",
					},
				),
				property("Position", { ui, axes, value: group.pos, below: step_row(Move) }),
				property("Rotation", { ui, axes, value: { x: group.rot.x, y: group.rot.y, z: group.rot.z }, below: step_row(Rotate) }),
				property("Scale", { ui, axes, value: group.scale, below: step_row(Scale) }),
				below_rule(
					{ ui, gap: 4.0 },
					[
						Parts.section(ui, "World Pose"),
						line("pos ${decimal(pose.pos.x)}, ${decimal(pose.pos.y)}, ${decimal(pose.pos.z)}"),
						line("rot ${decimal(pose.rot.x)}, ${decimal(pose.rot.y)}, ${decimal(pose.rot.z)}, ${decimal(pose.rot.w)}"),
					],
				),
			],
			sections,
		]),
	)
}

property : Str, { ui : Ui.Theme, axes : { x : Ui.Rgba, y : Ui.Rgba, z : Ui.Rgba }, value : Vec3.Vec3, below : List(Element) } -> Element
property = |title, { ui, axes, value, below }| {
	axis = |name, color, amount| Panel(
		{ ..Parts.field(ui), gap: 7.0, overflow: Clip },
		[Text(Parts.mono(name, { ui, size: Body, color })), Text(Parts.mono(decimal(amount), { ui, size: Body, color: ui.text }))],
	)
	fields = Parts.row(
		ui.gap.parts,
		[axis("x", axes.x, value.x), axis("y", axes.y, value.y), axis("z", axes.z, value.z)],
	)
	Parts.column(ui.gap.parts, [Parts.section(ui, title), fields].concat(below))
}

# One pair of buttons for each axis, below that axis.
step_rows : Panes.Context, { group : Editor.Group, mode : Panes.Mode, buttons : Button } -> List(Element)
step_rows = |context, { group, mode, buttons }| {
	found = if (context.controls.mode == mode) steps(group, context.controls) else []
	if found.is_empty() {
		return []
	}
	ui = theme_of(context).ui
	button = |step| wide_button(buttons, { ui, id: step.id, title: Parts.mono(step.title, { ui, size: Small, color: ui.text }) })
	[Parts.row(ui.gap.parts, found.chunks_of(2).map(|pair| Parts.row(4.0, pair.map(button))))]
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

# To a thousandth, with at least one decimal place.
decimal : F32 -> Str
decimal = |value| {
	str = ((value * 1000.0 + 0.5).div_floor_by(1.0) / 1000.0).to_str()
	if (str.contains(".")) str else "${str}.0"
}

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

## A number shows at least one decimal place and at most three.
expect [4.0, -0.5, 1.125, 0.70710677].map(decimal) == ["4.0", "-0.5", "1.125", "0.707"]

## A project shows the last two parts of its path, with either separator.
expect ["examples/village", "/home/pip/games/village/", "C:\\games\\village", "village"].map(project_label) == ["examples/village", "games/village", "games/village", "village"]
