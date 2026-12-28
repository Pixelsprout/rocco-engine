import editor.Editor
import editor.Shell
import pf.Prefab
import pf.Vocabulary exposing [Element]
import ui.Button
import ui.Focus
import ui.Ui
import ui.Widget

## Keep Clay layout and the hit ids it assigns together. The app routes
## those ids without depending on the position or order of the Panels.
Panes := [].{
	Document : [Village, House(U64)]

	# The Tree instance owns these ids. A reordered row keeps its hit target.
	row_id : Editor.Path -> U64
	row_id = |path| Prefab.node_id(1, path)

	open_id : Editor.Path -> U64
	open_id = |path| Prefab.node_id(2, path)

	back_id : U64
	back_id = 1

	view : Shell.View, { buttons : Button, source : [NoSource, Source(Str)], document : Document } -> List(Element)
	view = |panes, { buttons, source, document }| {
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
						Village => []
					},
				]),
			),
			pane(
				RightTop,
				List.join([
					[caption("PROPERTIES")],
					match panes.properties {
						NoSelection => match document {
							House(node_count) =>
								[
									title_line("Source Prefab"),
									caption("Authored nodes"),
									title_line(node_count.to_str()),
								]
							Village => [title_line("Select a Group")]
						}
						Group(group) => [
							title_line("Group / ${group.name}"),
							caption("Local position"),
							title_line(vector(group.pos)),
							caption("Rotation   /   XYZW"),
							title_line("${vector(group.rot)}   ${group.rot.w.to_str()}"),
							caption("Scale"),
							title_line(vector(group.scale)),
						]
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

button : Button, { id : U64, title : Str, state : [Normal, Highlighted] } -> Element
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
