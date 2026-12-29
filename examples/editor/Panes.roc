import Placement
import editor.Editor
import editor.Shell
import editor.Properties
import linalg.Quat
import linalg.Vec3
import pf.Prefab
import pf.Vocabulary exposing [Element]
import ui.Button
import ui.Focus
import ui.Ui
import ui.Widget

## Keep Clay layout and the hit ids it assigns together. The app routes
## those ids without depending on the position or order of the Panels.
Panes := [].{
	Document : [Village, House({ node_count : U64, parent : Editor.Prefab })]

	# The Tree instance owns these ids. A reordered row keeps its hit target.
	row_id : Editor.Path -> U64
	row_id = |path| panel_id(1, path)

	open_id : Editor.Path -> U64
	open_id = |path| panel_id(2, path)

	back_id : U64
	back_id = 1

	edits : Properties.View, List(Widget.Event) -> Properties.Input
	edits = |properties, events| match properties {
		NoSelection => []
		Group(group) => fields(group).join_map(|field| field.rows).join_map(
			|row| row.keep_oks(|control| if (events.contains(Clicked(control.id))) Ok(control.edit) else Err(Idle)),
		)
	}

	view : Shell.View, { buttons : Button, source : [NoSource, Source(Str)], document : Document, controls : List(Placement.Control) } -> List(Element)
	view = |panes, { buttons, source, document, controls }| {
		tree = panes.tree
		rows = tree.rows.map(
			|row| {
				button(
					buttons,
					{
						id: row_id(row.path),
						title: row.name,
						state: if (tree.selection == Selected(row.path)) Highlighted else Normal,
					},
				)
			},
		)
		[
			pane(
				LeftTop,
				List.join([
					[caption("PREFAB TREE"), title_line(panes.preview.prefab.name)],
					rows,
					match document {
						House(_) => [
							button(
								buttons,
								{
									id: back_id,
									title: "Back to village",
									state: Normal,
								},
							),
						]
						Village => List.join([[caption("VILLAGE PLACEMENT")], controls.map(|control| button(buttons, control))])
					},
				]),
			),
			pane(
				RightTop,
				List.join([
					[caption("PROPERTIES")],
					match panes.properties {
						NoSelection => match document {
							House({ node_count, .. }) =>
								[
									title_line("Source Prefab"),
									caption("Authored nodes"),
									title_line(node_count.to_str()),
								]
							Village => [title_line("Select a Group")]
						}
						Group(group) => List.join([
							[title_line("Group / ${group.name}")],
							fields(group).join_map(
								|field| List.join([
									[caption(field.label), title_line(field.value)],
									field.rows.map(|row| control_row(buttons, row)),
								]),
							),
						])
					},
					match (panes.properties, source) {
						(Group(group), Source(name)) => [
							caption("Nested Prefab"),
							title_line(name),
							button(
								buttons,
								{
									id: open_id(group.path),
									title: "Open source Prefab",
									state: Normal,
								},
							),
						]
						_ => []
					},
				]),
			),
		]
	}
}

# Bit 63 is only for placed Prefab nodes, so a Panel id leaves it clear.
panel_id : U64, Editor.Path -> U64
panel_id = |key, path| Prefab.node_id(key, path).bitwise_and(0x7FFFFFFFFFFFFFFF)

Control : { id : U64, title : Str, edit : Properties.Edit }

Field : { label : Str, value : Str, rows : List(List(Control)) }

# Drawing and hit routing use the same Path and action pair.
fields : Editor.Group -> List(Field)
fields = |group| {
	pos = group.pos
	move = |step| step * 0.5
	pair = |{ key, title, adjust }| [
		{
			id: panel_id(key * 2, group.path),
			title: "${title} -",
			edit: adjust(-1.0),
		},
		{
			id: panel_id(key * 2 + 1, group.path),
			title: "${title} +",
			edit: adjust(1.0),
		},
	]
	rot = group.rot
	[
		{
			label: "Local position   /   XYZ",
			value: vector(pos),
			rows: [
				pair({
					key: 2,
					title: "X",
					adjust: |step| Position({ ..pos, x: pos.x + move(step) }),
				}),
				pair({
					key: 3,
					title: "Y",
					adjust: |step| Position({ ..pos, y: pos.y + move(step) }),
				}),
				pair({
					key: 4,
					title: "Z",
					adjust: |step| Position({ ..pos, z: pos.z + move(step) }),
				}),
			],
		},
		{
			label: "Rotation   /   XYZW",
			value: "${decimal(rot.x)}   ${decimal(rot.y)}   ${decimal(rot.z)}   ${decimal(rot.w)}",
			rows: [
				pair({
					key: 5,
					title: "Yaw",
					adjust: |step| Rotation(turn(rot, step)),
				}),
			],
		},
		{
			label: "Scale",
			value: vector(group.scale),
			rows: [
				pair({
					key: 6,
					title: "Scale",
					adjust: |step| {
						next = Vec3.add(group.scale, Vec3.scale(Vec3.one, step * 0.125))
						Scale(if (next.x > 0.0 and next.y > 0.0 and next.z > 0.0) next else group.scale)
					},
				}),
			],
		},
	]
}

# Keep the authored quaternion unit length across repeated 15 degree steps.
turn : Quat.Quat, F32 -> Quat.Quat
turn = |rot, step| Quat.normalize(Quat.mul(rot, Quat.from_yaw(step * 3.1415927 / 12.0)))

decimal : F32 -> Str
decimal = |value| ((value * 1000.0 + 0.5).div_floor_by(1.0) / 1000.0).to_str()

control_row : Button, List(Control) -> Element
control_row = |buttons, row| Panel(
	{ ..Ui.default_panel, gap: 8.0 },
	row.map(
		|control| Panel(
			buttons.panel({
				id: control.id,
				look,
				focus: Focus.none,
				width: Fixed(94.0),
			}),
			[title_line(control.title)],
		),
	),
)

vector : { x : F32, y : F32, z : F32, ..extra } -> Str
vector = |v| "${v.x.to_str()}   ${v.y.to_str()}   ${v.z.to_str()}"

pane : Ui.AttachPoint, List(Element) -> Element
pane = |anchor, children| Panel(
	{
		..Ui.float_at(anchor, { x: if (anchor == LeftTop) 18.0 else -18.0, y: 18.0 }),
		direction: Col,
		gap: 10.0,
		pad: Ui.pad_all(16.0),
		width: Fixed(228.0),
		background: look.panel,
		radius: 10.0,
	},
	children,
)

caption : Str -> Element
caption = |str| Text({
	..Ui.label(str),
	size: 15.0,
	color: {
		r: 0.3,
		g: 0.76,
		b: 0.8,
		a: 1.0,
	},
})

title_line : Str -> Element
title_line = |str| Text({ ..Ui.label(str), size: 19.0 })

button : Button, Placement.Control -> Element
button = |buttons, { id, title, state }| {
	style = match state {
		Highlighted => {
			..look,
			idle: look.focus,
			hover: look.focus,
		}
		Normal => look
	}
	config = buttons.panel({
		id,
		look: style,
		focus: Focus.none,
		width: Fixed(196.0),
	})
	Panel(config, [title_line(if (state == Highlighted) "> ${title}" else title)])
}

look : Widget.Look
look = {
	idle: {
		r: 0.06,
		g: 0.09,
		b: 0.14,
		a: 1.0,
	},
	down: {
		r: 0.03,
		g: 0.13,
		b: 0.19,
		a: 1.0,
	},
	hover: {
		r: 0.11,
		g: 0.21,
		b: 0.30,
		a: 1.0,
	},
	focus: {
		r: 0.015,
		g: 0.24,
		b: 0.26,
		a: 1.0,
	},
	panel: {
		r: 0.014,
		g: 0.025,
		b: 0.044,
		a: 0.97,
	},
	text: Ui.default_text.color,
	size: 19.0,
	pad: 9.0,
}
