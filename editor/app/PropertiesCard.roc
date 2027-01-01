import Nodes
import PanelId
import ScenePane
import SideCard
import ValueRows
import editor.Editor
import editor.Properties
import linalg.Quat
import linalg.Vec3
import pf.Input
import ui.Button
import ui.Card
import ui.Focus
import ui.NumberField
import ui.Scroll
import ui.TextField
import ui.Ui
import ui.ValueField
import ui.Widget

## The card of the selected node: its name, the numbers of its Pose, the fields of
## its kind and its game properties, which the person can change, and the step
## buttons of the Edit mode.
PropertiesCard := [].{

	## The Edit mode. `Select` shows the values alone. Each other one adds its
	## steps to the card.
	Mode : [Select, Move, Rotate, Scale]

	## The selected node, with its rotation in degrees.
	Shown : { node : Editor.Node, degrees : Vec3.Vec3 }

	name_field : Editor.Node, Ui.Theme -> TextField.Field
	name_field = |{ path, name, .. }, ui| { id: PanelId.of(path, Name), text: name, placeholder: "", width: SideCard.inner_width(ui) }

	## The fields of the kind and the properties with a number or a text, and the
	## ids of all the fields and switches in Tab order.
	values : Shown, ValueRows.Around -> { numbers : List(ValueRows.Number), words : List(ValueRows.Words), order : List(U64) }
	values = |{ node, .. } as shown, around| {
		rows = ValueRows.of_kind(node, around).concat(ValueRows.of_properties(node, around))
		axes = axis_fields(shown, around.theme)
		{
			numbers: axes.map(|{ field, edit, .. }| { field, edit }).concat(ValueRows.numbers(rows)),
			words: ValueRows.words(rows),
			order: axes.map(|{ field, .. }| field.id).concat(rows.join_map(ValueRows.ids)),
		}
	}

	## The edits of the step buttons and the switches that got a click.
	edits : Editor.Node, { mode : Mode, axes : ScenePane.Axes, around : ValueRows.Around, events : List(Widget.Event) } -> Properties.Input
	edits = |node, { mode, axes, around, events }| {
		stepped = steps(node, { mode, axes }).keep_oks(
			|step| if (events.contains(Clicked(step.id))) Ok(step.edit) else Err(Idle),
		)
		List.join([
			stepped,
			ValueRows.clicked(ValueRows.of_kind(node, around), events),
			ValueRows.clicked(ValueRows.of_properties(node, around), events),
		])
	}

	## The place of the field or switch `id` from the top of the card's content, so
	## the card can scroll to it when it gets the focus.
	place : U64, { shown : Shown, mode : Mode, around : ValueRows.Around } -> Try({ top : F32, height : F32 }, [NotFound])
	place = |id, { shown, mode, around }| {
		{ ui, .. } = around.theme
		{ node, .. } = shown
		gap = Card.panel(ui).gap
		part = |ids, height| { ids, height, gap }
		axes = axis_fields(shown, around.theme)
		section = |kind, step_mode| part(
			axes.keep_if(|axis| axis.kind == kind).map(|{ field, .. }| field.id),
			ui.fonts.text.small + ui.gap.parts + SideCard.field_height(ui) + (if (mode == step_mode) ui.gap.parts + SideCard.button_height else 0.0),
		)
		rows = |found, after| found.map(|row| { ids: ValueRows.ids(row), height: ValueRows.height(row, ui), gap: after })
		parts = List.join([
			[part([PanelId.of(node.path, Name)], SideCard.field_height(ui) + ui.gap.parts + ui.fonts.code.small), section(Position, Move), section(Rotation, Rotate)],
			if (Editor.has_scale(node.kind)) [section(Scale, Scale)] else [],
			rows(ValueRows.of_kind(node, around), gap),
			# The caption of the properties.
			[{ ids: [], height: ui.fonts.text.small, gap: property_gap }],
			rows(ValueRows.of_properties(node, around), property_gap),
		])
		parts.fold_until(
			{ top: 0.0, found: Err(NotFound) },
			|{ top, found }, { ids, height, gap: after }| if (ids.contains(id)) Break({ top, found: Ok({ top, height }) }) else Continue({ top: top + height + after, found }),
		).found
	}

	## `facts` is missing for a node that is not the selected one.
	view : Shown, { prefab : Editor.Prefab, facts : Try(Nodes.Facts, [NotOne]), mode : Mode, axes : ScenePane.Axes, around : ValueRows.Around, room : F32, widgets : { name : TextField, number : NumberField, buttons : Button, focus : Focus, card : Scroll, ..widgets } } -> Ui.Node
	view = |shown, { prefab, facts, mode, axes, around, room, widgets: { name, number, buttons, focus, card, .. } as widgets }| {
		{ ui, .. } = around.theme
		{ node, .. } = shown
		fields = axis_fields(shown, around.theme)
		row = |kind| Widget.row(
			ui.gap.parts,
			fields.keep_if(|value| value.kind == kind).map(|{ field, .. }| number.view({ field, buttons, focus, theme: ui })),
		)
		step_row = |step_mode| if (mode == step_mode) step_rows(steps(node, { mode, axes }), { ui, buttons }) else []
		pose = Nodes.world(prefab, node.path)
		line = |str| Text(Ui.text_in(ui.fonts.code, { str, size: Small, color: ui.detail_text }))
		divided = |{ title, gap }, children| Card.divided(ui, Card.section({ theme: ui, title, gap }, children))
		kind_rows = ValueRows.of_kind(node, around).map(|each| ValueRows.view(each, { ui, caption: |title| Card.caption(ui, title), widgets }))
		# The name of a property is the one in the file, so it keeps its letters.
		plain = |title| Text(Ui.text_in(ui.fonts.text, { str: title, size: Small, color: ui.detail_text }))
		property_rows = ValueRows.of_properties(node, around).map(|each| ValueRows.view(each, { ui, caption: plain, widgets }))
		sections = match facts {
			Err(NotOne) => []
			Ok({ source, draws, box, .. }) => List.join([
				match source {
					NoSource => []
					Source(source_name) => [
						divided(
							{ title: "Prefab", gap: 6.0 },
							[
								ValueField.view(ui, { label: NoLabel, value: source_name }),
								SideCard.button(buttons, { ui, id: PanelId.of(node.path, OpenSource), title: Ui.text_in(ui.fonts.text, { str: "Open source Prefab", size: Body, color: ui.text }) }),
							],
						),
					]
				},
				if (draws == 0 or !is_place(node.kind)) [] else [divided({ title: "Draw", gap: 4.0 }, [line("${draws.to_str()} Draws")])],
				match box {
					NoBox => []
					Box(size) => {
						world = Vec3.mul(size, pose.scale)
						text = "Box ${NumberField.show(world.x)} x ${NumberField.show(world.y)} x ${NumberField.show(world.z)}"
						[divided({ title: "Collider", gap: 4.0 }, [line(text)])]
					}
				},
			])
		}
		SideCard.view(
			List.join([
				[
					Widget.column(
						ui.gap.parts,
						[
							name.view({ field: name_field(node, ui), buttons, focus, theme: ui }),
							# The last id of the Path is the one in the Prefab file.
							Card.details(ui, [Editor.kind_name(node.kind), "[${node.path.last().map_ok(hex) ?? ""}]"]),
						],
					),
					Card.section({ theme: ui, title: "Position", gap: ui.gap.parts }, [row(Position)].concat(step_row(Move))),
					Card.section({ theme: ui, title: "Rotation", gap: ui.gap.parts }, [row(Rotation)].concat(step_row(Rotate))),
				],
				if (Editor.has_scale(node.kind)) [Card.section({ theme: ui, title: "Scale", gap: ui.gap.parts }, [row(Scale)].concat(step_row(Scale)))] else [],
				kind_rows,
				if (property_rows.is_empty()) [] else [Card.section({ theme: ui, title: "Properties", gap: property_gap }, property_rows)],
				[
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
			{ ui, scroll: card, room },
		)
	}
}

# A number of the Pose and the edit that a new one makes.
AxisField : { kind : [Position, Rotation, Scale], field : NumberField.Field, edit : F32 -> Properties.Edit }

# The Pose fields in Tab order: six, and three more for a kind with a scale. An edit changes one axis and keeps the others.
axis_fields : PropertiesCard.Shown, Editor.Theme -> List(AxisField)
axis_fields = |{ node, degrees }, { ui, axes: colors, .. }| {
	width = (SideCard.inner_width(ui) - ui.gap.parts * 2.0) / 3.0
	axes = |{ kind, vec, limit }, edit| {
		field = |{ axis, value, str, color }| { id: PanelId.of(node.path, Field(kind, axis)), value, limit, label: { str, color }, width }
		[
			{ kind, field: field({ axis: X, value: vec.x, str: "x", color: colors.x }), edit: |x| edit({ ..vec, x }) },
			{ kind, field: field({ axis: Y, value: vec.y, str: "y", color: colors.y }), edit: |y| edit({ ..vec, y }) },
			{ kind, field: field({ axis: Z, value: vec.z, str: "z", color: colors.z }), edit: |z| edit({ ..vec, z }) },
		]
	}
	List.join([
		axes({ kind: Position, vec: node.pos, limit: NoLimit }, |pos| Position(pos)),
		axes({ kind: Rotation, vec: degrees, limit: NoLimit }, |turned| Degrees(turned)),
		if (Editor.has_scale(node.kind)) axes({ kind: Scale, vec: node.scale, limit: AboveZero }, |scale| Scale(scale)) else [],
	])
}

# A Group and a Prefab hold other nodes.
is_place : Editor.Kind -> Bool
is_place = |kind| match kind {
	Group | Prefab(_) => True
	_ => False
}

property_gap : F32
property_gap = 8.0

Step : { id : U64, title : Str, edit : Properties.Edit }

# One pair of buttons for each axis, below that axis.
step_rows : List(Step), { ui : Ui.Theme, buttons : Button } -> List(Ui.Node)
step_rows = |found, { ui, buttons }| {
	button = |step| SideCard.button(buttons, { ui, id: step.id, title: Ui.text_in(ui.fonts.code, { str: step.title, size: Small, color: ui.text }) })
	if (found.is_empty()) [] else [Widget.row(ui.gap.parts, found.chunks_of(2).map(|pair| Widget.row(4.0, pair.map(button))))]
}

# Drawing and hit routing use the same Path and edit pair.
steps : Editor.Node, { mode : PropertiesCard.Mode, axes : ScenePane.Axes } -> List(Step)
steps = |node, { mode, axes }| {
	pair = |{ kind, amount, adjust }| [
		{ id: PanelId.of(node.path, Step(kind, Less)), title: "-${amount}", edit: adjust(-1.0) },
		{ id: PanelId.of(node.path, Step(kind, More)), title: "+${amount}", edit: adjust(1.0) },
	]
	move = |axis, dir| {
		along = if (axes == Local) Quat.rotate(dir, node.rot) else dir
		pair({ kind: Move(axis), amount: "0.5", adjust: |sign| Position(Vec3.add(node.pos, Vec3.scale(along, sign * 0.5))) })
	}
	match mode {
		Select => []
		Move => List.join([
			move(X, { x: 1.0, y: 0.0, z: 0.0 }),
			move(Y, { x: 0.0, y: 1.0, z: 0.0 }),
			move(Z, { x: 0.0, y: 0.0, z: 1.0 }),
		])
		Rotate => pair({ kind: Turn, amount: "15 deg yaw", adjust: |sign| Rotation(turn(node.rot, sign)) })
		Scale => pair({
			kind: Size,
			amount: "0.125",
			adjust: |sign| {
				next = Vec3.add(node.scale, Vec3.scale(Vec3.one, sign * 0.125))
				Scale(if (next.x > 0.0 and next.y > 0.0 and next.z > 0.0) next else node.scale)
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
