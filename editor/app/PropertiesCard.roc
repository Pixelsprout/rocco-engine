import Groups
import PanelId
import ScenePane
import SideCard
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

## The card of the selected Group: its name and nine numbers, which the person
## can type, and the step buttons of the Edit mode.
PropertiesCard := [].{

	## The Edit mode. `Select` shows the values alone. Each other one adds its
	## steps to the card.
	Mode : [Select, Move, Rotate, Scale]

	## The selected Group, with its rotation in degrees.
	Shown : { group : Editor.Group, degrees : Vec3.Vec3 }

	## A number of the card and the edit that a new one makes.
	AxisField : { kind : [Position, Rotation, Scale], field : NumberField.Field, edit : F32 -> Properties.Edit }

	name_field : Editor.Group, Ui.Theme -> TextField.Field
	name_field = |{ path, name, .. }, ui| { id: PanelId.of(path, Name), text: name, placeholder: "", width: SideCard.inner_width(ui) }

	## The nine fields in Tab order. An edit changes one axis and keeps the others.
	axis_fields : Shown, Editor.Theme -> List(AxisField)
	axis_fields = |{ group, degrees }, { ui, axes: colors, .. }| {
		width = (SideCard.inner_width(ui) - ui.gap.parts * 2.0) / 3.0
		axes = |{ kind, vec, limit }, edit| {
			field = |{ axis, value, str, color }| { id: PanelId.of(group.path, Field(kind, axis)), value, limit, label: { str, color }, width }
			[
				{ kind, field: field({ axis: X, value: vec.x, str: "x", color: colors.x }), edit: |x| edit({ ..vec, x }) },
				{ kind, field: field({ axis: Y, value: vec.y, str: "y", color: colors.y }), edit: |y| edit({ ..vec, y }) },
				{ kind, field: field({ axis: Z, value: vec.z, str: "z", color: colors.z }), edit: |z| edit({ ..vec, z }) },
			]
		}
		List.join([
			axes({ kind: Position, vec: group.pos, limit: NoLimit }, |pos| Position(pos)),
			axes({ kind: Rotation, vec: degrees, limit: NoLimit }, |turned| Degrees(turned)),
			axes({ kind: Scale, vec: group.scale, limit: AboveZero }, |scale| Scale(scale)),
		])
	}

	## The edits of the step buttons that got a click.
	edits : Editor.Group, { mode : Mode, axes : ScenePane.Axes, events : List(Widget.Event) } -> Properties.Input
	edits = |group, { mode, axes, events }| steps(group, { mode, axes }).keep_oks(
		|step| if (events.contains(Clicked(step.id))) Ok(step.edit) else Err(Idle),
	)

	## The place of one part of the card from the top of its content, so the
	## card can scroll to the field that gets the focus.
	place : [Name, Section([Position, Rotation, Scale]), Source], { mode : Mode, ui : Ui.Theme } -> { top : F32, height : F32 }
	place = |part, { mode, ui }| {
		field = field_height(ui)
		name = field + ui.gap.parts + ui.fonts.code.small
		section = |step_mode| ui.fonts.text.small + ui.gap.parts + field + (if (mode == step_mode) ui.gap.parts + SideCard.button_height else 0.0)
		gap = Card.panel(ui).gap
		position = { top: name + gap, height: section(Move) }
		rotation = { top: position.top + position.height + gap, height: section(Rotate) }
		scale = { top: rotation.top + rotation.height + gap, height: section(Scale) }
		match part {
			Name => { top: 0.0, height: name }
			Section(Position) => position
			Section(Rotation) => rotation
			Section(Scale) => scale
			Source => {
				divider = ui.border.width + 10.0
				pose = divider + ui.fonts.text.small + (ui.fonts.code.small + 4.0) * 2.0
				{ top: scale.top + scale.height + gap + pose + gap + divider, height: ui.fonts.text.small + 6.0 + field }
			}
		}
	}

	## `facts` is missing for a Group that the last loaded file does not have.
	view : Shown, { prefab : Editor.Prefab, facts : Try(Groups.Facts, [NotFound]), mode : Mode, axes : ScenePane.Axes, theme : Editor.Theme, room : F32, widgets : { name : TextField, number : NumberField, buttons : Button, focus : Focus, card : Scroll, ..widgets } } -> Ui.Node
	view = |shown, { prefab, facts, mode, axes, theme, room, widgets: { name, number, buttons, focus, card, .. } }| {
		{ ui, .. } = theme
		{ group, .. } = shown
		values = axis_fields(shown, theme)
		# The host draws a line of a field that is wholly outside a Scroll Panel, so
		# the card leaves out each field that does not show.
		seen = |part, node| {
			{ top, height } = place(part, { mode, ui })
			above = card.offset()
			below = above + SideCard.list_height(ui, room)
			field_top = match part {
				Name => top
				_ => top + ui.fonts.text.small + ui.gap.parts
			}
			field_bottom = if (part == Source) top + height else field_top + field_height(ui)
			if (field_bottom - 1.0 > above and field_top + 1.0 < below) node else Panel({ ..Ui.default_panel, height: Fixed(field_height(ui)) }, [])
		}
		row = |kind| seen(
			Section(kind),
			Widget.row(
				ui.gap.parts,
				values.keep_if(|value| value.kind == kind).map(|{ field, .. }| number.view({ field, buttons, focus, theme: ui })),
			),
		)
		step_row = |step_mode| if (mode == step_mode) step_rows(steps(group, { mode, axes }), { ui, buttons }) else []
		pose = Groups.world(prefab, group.path)
		line = |str| Text(Ui.text_in(ui.fonts.code, { str, size: Small, color: ui.detail_text }))
		divided = |{ title, gap }, children| Card.divided(ui, Card.section({ theme: ui, title, gap }, children))
		sections = match facts {
			Err(NotFound) => []
			Ok({ source, draws, box, .. }) => List.join([
				match source {
					NoSource => []
					Source(source_name) => [
						divided(
							{ title: "Prefab", gap: 6.0 },
							[
								seen(Source, ValueField.view(ui, { label: NoLabel, value: source_name })),
								SideCard.button(buttons, { ui, id: PanelId.of(group.path, OpenSource), title: Ui.text_in(ui.fonts.text, { str: "Open source Prefab", size: Body, color: ui.text }) }),
							],
						),
					]
				},
				if (draws == 0) [] else [divided({ title: "Draw", gap: 4.0 }, [line("${draws.to_str()} Draws")])],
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
							seen(Name, name.view({ field: name_field(group, ui), buttons, focus, theme: ui })),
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
			{ ui, scroll: card, room },
		)
	}
}

field_height : Ui.Theme -> F32
field_height = |ui| ui.pad.field.top + ui.pad.field.bottom + ui.fonts.code.body

Step : { id : U64, title : Str, edit : Properties.Edit }

# One pair of buttons for each axis, below that axis.
step_rows : List(Step), { ui : Ui.Theme, buttons : Button } -> List(Ui.Node)
step_rows = |found, { ui, buttons }| {
	button = |step| SideCard.button(buttons, { ui, id: step.id, title: Ui.text_in(ui.fonts.code, { str: step.title, size: Small, color: ui.text }) })
	if (found.is_empty()) [] else [Widget.row(ui.gap.parts, found.chunks_of(2).map(|pair| Widget.row(4.0, pair.map(button))))]
}

# Drawing and hit routing use the same Path and edit pair.
steps : Editor.Group, { mode : PropertiesCard.Mode, axes : ScenePane.Axes } -> List(Step)
steps = |group, { mode, axes }| {
	pair = |{ kind, amount, adjust }| [
		{ id: PanelId.of(group.path, Step(kind, Less)), title: "-${amount}", edit: adjust(-1.0) },
		{ id: PanelId.of(group.path, Step(kind, More)), title: "+${amount}", edit: adjust(1.0) },
	]
	move = |axis, dir| {
		along = if (axes == Local) Quat.rotate(dir, group.rot) else dir
		pair({ kind: Move(axis), amount: "0.5", adjust: |sign| Position(Vec3.add(group.pos, Vec3.scale(along, sign * 0.5))) })
	}
	match mode {
		Select => []
		Move => List.join([
			move(X, { x: 1.0, y: 0.0, z: 0.0 }),
			move(Y, { x: 0.0, y: 1.0, z: 0.0 }),
			move(Z, { x: 0.0, y: 0.0, z: 1.0 }),
		])
		Rotate => pair({ kind: Turn, amount: "15 deg yaw", adjust: |sign| Rotation(turn(group.rot, sign)) })
		Scale => pair({
			kind: Size,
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

# The strings of the card of a Group with a source, in a room of `room` pixels.
strings : { room : F32, scrolled : F32 } -> List(Str)
strings = |{ room, scrolled }| {
	group = { path: [7], name: "Inn", pos: { x: 1.5, y: 2.5, z: 3.5 }, rot: Quat.identity, scale: { x: 4.5, y: 5.5, z: 6.5 } }
	results = { ui: { over: [], scroll: [{ id: PanelId.side_card, view: { width: 268.0, height: SideCard.list_height(Editor.dark.ui, room) }, content: { width: 268.0, height: 600.0 } }] } }
	card = SideCard.new({}).update({ input: Input.empty, results, focus: Focus.none }).reveal({ top: scrolled, height: SideCard.list_height(Editor.dark.ui, room) })
	node = PropertiesCard.view(
		{ group, degrees: Vec3.zero },
		{
			prefab: { name: "", groups: [group] },
			facts: Ok({ path: [7], leaves: [], draws: 1, box: NoBox, center: Vec3.zero, source: Source("prefab/inn") }),
			mode: Move,
			axes: Local,
			theme: Editor.dark,
			room,
			widgets: { name: TextField.new(Other), number: NumberField.new(Other), buttons: Button.idle, focus: Focus.none, card },
		},
	)
	node.build({ panel: |_, children| children.join(), text: |text| [text.str] })
}

## A low card draws only the fields that show, and it draws the others after a scroll.
expect {
	shows = |found| ["Inn", "1.5", "4.5", "prefab/inn"].map(|str| found.contains(str))
	(shows(strings({ room: 700.0, scrolled: 0.0 })), shows(strings({ room: 200.0, scrolled: 0.0 })), shows(strings({ room: 200.0, scrolled: 340.0 }))) == ([True, True, True, True], [True, True, False, False], [False, False, False, True])
}
