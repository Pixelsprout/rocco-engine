package
	[Assets, Branch, Editor, Edits, Fields, Filter, Properties, Shell, Tree]
	{
		linalg: "../packages/linalg/main.roc",
		ui: "../packages/ui/main.roc",
	}

import Editor
import Fields
import Shell
import linalg.Quat
import linalg.Vec3
import ui.Ui

# Authored Paths from prefab/village. The Group numbers 10 and 20 are
# game properties. Distinct local transforms make a wrong target visible.
house_a : Editor.Node
house_a = {
	tags: [],
	properties: [{ name: "group", value: I64(10) }],
	kind: Group,
	path: [0x9057650765bacd2f],
	name: "HouseA",
	pos: {
		x: -8.0,
		y: 1.0,
		z: 3.0,
	},
	rot: {
		x: 0.0,
		y: 1.0,
		z: 0.0,
		w: 0.0,
	},
	scale: {
		x: 2.0,
		y: 2.0,
		z: 2.0,
	},
}

house_b : Editor.Node
house_b = {
	tags: [],
	properties: [{ name: "group", value: I64(20) }],
	kind: Group,
	path: [0x6b6d749aad72e909],
	name: "HouseB",
	pos: {
		x: 8.0,
		y: 0.0,
		z: 7.0,
	},
	rot: Quat.identity,
	scale: Vec3.one,
}

# The rotation of HouseA in degrees.
half_turn : Vec3.Vec3
half_turn = { x: 0.0, y: 180.0, z: 0.0 }

village : Editor.Prefab
village = { name: "prefab/village", nodes: [house_a, house_b] }

moved : Vec3.Vec3
moved = {
	x: -3.0,
	y: 4.0,
	z: 9.0,
}

select_a : Shell.Input
select_a = { tree: [Click(house_a.path)], properties: [] }

switch_and_move : Shell.Input
switch_and_move = { tree: [Click(house_b.path)], properties: [Position(moved)] }

idle : Shell.Input
idle = { tree: [], properties: [] }

rows = [
	{ name: "HouseA", path: house_a.path, kind: Group },
	{ name: "HouseB", path: house_b.path, kind: Group },
]

selected_a : Shell.View
selected_a = {
	tree: { rows, selection: [house_a.path], query: "" },
	properties: Node({ node: house_a, degrees: half_turn }),
	preview: { prefab: village, selection: [house_a.path], theme: Editor.dark },
}

selected_b : Shell.View
selected_b = {
	tree: { rows, selection: [house_b.path], query: "" },
	properties: Node({ node: house_b, degrees: Vec3.zero }),
	preview: {
		theme: Editor.dark,
		selection: [house_b.path],
		prefab: { ..village, nodes: [{ ..house_a, pos: moved }, house_b] },
	},
}

start : Shell
start = Shell.init({ prefab: village, theme: Editor.dark })

change : Shell.Step
change = start.step(select_a).model.step(switch_and_move)

## The first view after selecting HouseA shows its full local transform.
expect {
	start.step(select_a).model.view() == selected_a
}

## Both Mods step with HouseA. Only HouseA moves, even though Tree selects HouseB first.
expect {
	actual =
		\\Tree saw HouseA: ${Str.inspect(change.observed.tree == [house_a.path])}
		\\Properties saw HouseA: ${Str.inspect(change.observed.properties == [house_a.path])}
		\\Commands: ${Str.inspect(change.commands)}
		\\HouseB selected and HouseA moved: ${Str.inspect(change.model.view() == selected_b)}
	expected =
		\\Tree saw HouseA: True
		\\Properties saw HouseA: True
		\\Commands: ${Str.inspect([Select([house_b.path]), SetPosition(house_a.path, moved)])}
		\\HouseB selected and HouseA moved: True
	actual == expected
}

## An idle step observes HouseB in both Mods and issues no more Commands.
expect {
	next = change.model.step(idle)
	actual =
		\\Tree saw HouseB: ${Str.inspect(next.observed.tree == [house_b.path])}
		\\Properties saw HouseB: ${Str.inspect(next.observed.properties == [house_b.path])}
		\\Commands: ${Str.inspect(next.commands)}
		\\View unchanged: ${Str.inspect(next.model.view() == selected_b)}
	expected =
		\\Tree saw HouseB: True
		\\Properties saw HouseB: True
		\\Commands: []
		\\View unchanged: True
	actual == expected
}

## Two position writes in one step take effect in list order. The last one wins.
expect {
	selected = start.step(select_a).model
	forward = selected.step({ ..idle, properties: [Position(Vec3.zero), Position(moved)] })
	backward = selected.step({ ..idle, properties: [Position(moved), Position(Vec3.zero)] })
	{ forward: forward.model.view().properties, backward: backward.model.view().properties } == {
		forward: Node({ node: { ..house_a, pos: moved }, degrees: half_turn }),
		backward: Node({ node: { ..house_a, pos: Vec3.zero }, degrees: half_turn }),
	}
}

## A stale row cannot replace a valid selection, and a first click cannot target a simultaneous edit.
expect {
	input = { tree: [Click(house_a.path), Click([42])], properties: [Position(moved)] }
	view = start.step(input).model.view()
	view.preview == { prefab: village, selection: [house_a.path], theme: Editor.dark }
}

replay : List(Shell.Input) -> List({ view : Shell.View, commands : List(Editor.Command) })
replay = |inputs| {
	var $shell = start
	var $frames = []
	for input in inputs {
		result = $shell.step(input)
		$shell = result.model
		$frames = $frames.append({ view: $shell.view(), commands: result.commands })
	}
	$frames
}

## Replaying the same inputs from the original Prefab reproduces every view and Command.
expect {
	inputs = [
		select_a,
		switch_and_move,
		idle,
	]
	expected = [
		{ view: selected_a, commands: [Select([house_a.path])] },
		{ view: selected_b, commands: [Select([house_b.path]), SetPosition(house_a.path, moved)] },
		{ view: selected_b, commands: [] },
	]
	[replay(inputs), replay(inputs)] == [expected, expected]
}

## Repeated local ids under different parents need the entire authored Path.
expect {
	left = { ..house_a, path: [1, 5] }
	right = { ..house_b, path: [2, 5] }
	nested = Shell.init({ prefab: { ..village, nodes: [right, left] }, theme: Editor.dark })
	selected = nested.step({ ..idle, tree: [Click(left.path)] })
	edited = selected.model.step({ ..idle, properties: [Position(moved)] })
	view = edited.model.view()
	{ properties: view.properties, nodes: view.preview.prefab.nodes } == {
		properties: Node({ node: { ..left, pos: moved }, degrees: half_turn }),
		nodes: [right, { ..left, pos: moved }],
	}
}

## A simultaneous switch to HouseB cannot redirect HouseA's rotation or scale.
expect {
	selected = start.step(select_a).model
	edited = selected.step({
		tree: [Click(house_b.path)],
		properties: [Rotation(Quat.identity), Scale(Vec3.one)],
	})
	edited.model.view().preview == {
		theme: Editor.dark,
		selection: [house_b.path],
		prefab: { ..village, nodes: [{ ..house_a, rot: Quat.identity, scale: Vec3.one }, house_b] },
	}
}

turn_to : Shell, Vec3.Vec3 -> Shell
turn_to = |shell, degrees| shell.step({ ..idle, properties: [Degrees(degrees)] }).model

shown_degrees : Shell -> Vec3.Vec3
shown_degrees = |shell| match shell.view().properties {
	Node({ degrees, .. }) => degrees
	NotOne => crash "shown_degrees: no node is selected"
}

## Typed degrees stay as typed, also at 90 and past it, where the quaternion alone gives others. A reload of the same rotation keeps them.
expect {
	typed = [{ x: 90.0, y: 30.0, z: 20.0 }, { x: 120.0, y: 30.0, z: 0.0 }, { x: 0.0, y: 270.0, z: -180.0 }]
	selected = start.step(select_a).model
	turned = typed.map(|degrees| turn_to(selected, degrees))
	{ now: turned.map(shown_degrees), reloaded: turned.map(|shell| shown_degrees(shell.reload(shell.view().preview.prefab).model)) } == { now: typed, reloaded: typed }
}

## Typed degrees belong to one Group and one rotation. A step button or another Group shows the degrees of its own quaternion.
expect {
	typed = turn_to(start.step(select_a).model, { x: 120.0, y: 0.0, z: 0.0 })
	stepped = typed.step({ ..idle, properties: [Rotation(Quat.identity)] }).model
	other = typed.step({ ..idle, tree: [Click(house_b.path)] }).model
	[stepped, other].map(shown_degrees) == [Vec3.zero, Vec3.zero]
}

## A typed name shows in the Tree and in Properties, without the spaces at its ends. A blank one changes nothing.
expect {
	selected = start.step(select_a).model
	named = |text| {
		view = selected.step({ ..idle, properties: [Name(text)] }).model.view()
		shown = match view.properties {
			Node({ node, .. }) => node.name
			NotOne => "nothing"
		}
		(view.tree.rows.map(|row| row.name), shown)
	}
	["  The Inn ", "   ", ""].map(named) == [(["The Inn", "HouseB"], "The Inn"), (["HouseA", "HouseB"], "HouseA"), (["HouseA", "HouseB"], "HouseA")]
}

## Reloading the Prefab shows its new placements and keeps the selected Group, but not one that is gone.
expect {
	selected = start.step(select_a).model
	newer = { ..village, nodes: [house_b, { ..house_a, pos: moved }] }
	{ kept: selected.reload(newer).model.view().preview, gone: selected.reload({ ..village, nodes: [house_b] }).model.view().properties } == {
		kept: { prefab: newer, selection: [house_a.path], theme: Editor.dark },
		gone: NotOne,
	}
}

# A Mod of a project. It stands for any Mod outside the stock set.
Swatch :: {}.{
	View : { background : Ui.Rgba, x_axis : Ui.Rgba }

	view : Editor.Context -> View
	view = |{ theme, .. }| { background: theme.ui.accent, x_axis: theme.axes.x }
}

# A project's own UI theme, made from a stock one.
paper : Editor.Theme
paper = { ..Editor.light, ui: { ..Ui.light, accent: Ui.srgb(0x1559b0) } }

## SetTheme reaches a project's own Mod in the same step as Tree and Properties, whichever Mod sends it.
expect {
	before = start.step(select_a).model
	after = write(before, [SetTheme(paper)])
	view = after.view()
	actual =
		\\Before: ${Str.inspect(Swatch.view(before.view().preview) == { background: Editor.dark.ui.accent, x_axis: Editor.dark.axes.x })}
		\\After: ${Str.inspect(Swatch.view(view.preview) == { background: paper.ui.accent, x_axis: paper.axes.x })}
		\\Same rest: ${Str.inspect(view == { ..selected_a, preview: { ..selected_a.preview, theme: paper } })}
	actual ==
		\\Before: True
		\\After: True
		\\Same rest: True
}

## A turn or a scale around another point than the place of the node also moves it. Its undo has the name of the turn or the scale.
expect {
	(pos, rot, scale) = ({ x: 1.0, y: 1.0, z: 1.0 }, Quat.from_yaw(1.0), Vec3.scale(Vec3.one, 3.0))
	name = |commands| write(start.step(select_a).model, commands).history().undo
	turned = name([SetPosition(house_a.path, pos), SetRotation(house_a.path, rot)])
	scaled = name([SetScale(house_a.path, scale), SetPosition(house_a.path, pos)])
	both = name([SetRotation(house_a.path, rot), SetScale(house_a.path, scale)])
	(turned, scaled, both) == (Edit("Rotate HouseA"), Edit("Scale HouseA"), Edit("Edit HouseA"))
}

## A new copy of the Prefab keeps the UI theme.
expect write(start, [SetTheme(paper)]).reload({ ..village, nodes: [house_b] }).model.view().preview.theme == paper

## OpenPrefab and PlaceAsset reach the app and change nothing in the Shell. They have no undo.
expect {
	next = start.step(select_a).model.step_with({ input: idle, extra: [OpenPrefab("prefab/inn"), PlaceAsset("mesh/Barrel")], gesture: New })
	(next.commands, next.model.view() == selected_a, next.model.history().undo) == ([OpenPrefab("prefab/inn"), PlaceAsset("mesh/Barrel")], True, Nothing)
}

write : Shell, List(Editor.Command) -> Shell
write = |shell, commands| shell.step_with({ input: idle, extra: commands, gesture: New }).model

white : Editor.Rgb
white = { r: 1.0, g: 1.0, b: 1.0 }

# A node of each kind. `laws_start` has them all.
kinds : List(Editor.Kind)
kinds = [
	Scatter({ scatter: "scatter/grass", tint: white, glow: white, casts_shadow: True }),
	Group,
	Draw({ mesh: "mesh/Barrel", tint: white, glow: white, casts_shadow: True }),
	Light(Point({ pos: Vec3.zero, color: white, range: 6.0 })),
	Light(Ambient(white)),
	Light(Directional({ dir: Vec3.one, color: white, shadow: True })),
	Collider(Box(Vec3.one)),
	Collider(Sphere(2.0)),
	Collider(Capsule({ radius: 0.5, half_height: 1.0 })),
	Speaker({ sound: "sound/creak", gain: 1.0, pitch: 1.0, range: 8.0, repeat: Loop }),
	Prefab("prefab/house_a"),
	Marker,
]

# No value is a stock one, so a write that spills into another field shows.
node_of : Editor.Kind -> Editor.Node
node_of = |kind| { ..house_a, path: [7, kinds.find_first_index(|each| each == kind) ?? 99], name: Editor.kind_name(kind), kind, scale: if (Editor.has_scale(kind)) house_a.scale else Vec3.one }

# The first node is selected and not the one that a law writes.
laws_start : Editor.Context
laws_start = {
	prefab: { ..village, nodes: [house_b].concat(kinds.map(node_of)) },
	selection: [house_b.path],
	theme: paper,
}

# One setting Command: the value that is there, two others, the Context that
# `second` must give, and the writes that have no target.
Law : {
	name : Str,
	current : Editor.Command,
	first : Editor.Command,
	second : Editor.Command,
	expected : Editor.Context,
	missing : List(Editor.Command),
}

# Two other values for each field of a kind, and the kind with the second one.
FieldLaw : { current : Editor.Field, first : Editor.Field, second : Editor.Field, expected : Editor.Kind }

field_laws : Editor.Kind -> List(FieldLaw)
field_laws = |kind| {
	color = { r: 0.0, g: 2.5, b: -1.0 }
	size = { x: 0.25, y: 3.0, z: 1000.5 }
	shadow = |expected| { current: CastsShadow(True), first: CastsShadow(True), second: CastsShadow(False), expected }
	tint = |expected| { current: Tint(white), first: Tint({ ..white, g: 0.5 }), second: Tint(color), expected }
	light = |expected| { current: Color(white), first: Color({ ..white, g: 0.5 }), second: Color(color), expected }
	match kind {
		Draw(draw) => [tint(Draw({ ..draw, tint: color })), shadow(Draw({ ..draw, casts_shadow: False }))]
		Scatter(scatter) => [tint(Scatter({ ..scatter, tint: color })), shadow(Scatter({ ..scatter, casts_shadow: False }))]
		Light(Ambient(_)) => [light(Light(Ambient(color)))]
		Light(Directional(sun)) => [light(Light(Directional({ ..sun, color })))]
		Light(Point(lamp)) => [light(Light(Point({ ..lamp, color }))), { current: Range(6.0), first: Range(1.0), second: Range(0.123), expected: Light(Point({ ..lamp, range: 0.123 })) }]
		Collider(Box(_)) => [{ current: HalfSize(Vec3.one), first: HalfSize(Vec3.zero), second: HalfSize(size), expected: Collider(Box(size)) }]
		Collider(Sphere(_)) => [{ current: Radius(2.0), first: Radius(1.0), second: Radius(0.123), expected: Collider(Sphere(0.123)) }]
		Collider(Capsule(capsule)) => [
			{ current: Radius(0.5), first: Radius(1.0), second: Radius(0.123), expected: Collider(Capsule({ ..capsule, radius: 0.123 })) },
			{ current: HalfHeight(1.0), first: HalfHeight(2.0), second: HalfHeight(0.123), expected: Collider(Capsule({ ..capsule, half_height: 0.123 })) },
		]
		Speaker(speaker) => [
			{ current: Sound("sound/creak"), first: Sound("sound/a"), second: Sound("sound/wind"), expected: Speaker({ ..speaker, sound: "sound/wind" }) },
			{ current: Gain(1.0), first: Gain(2.0), second: Gain(0.0), expected: Speaker({ ..speaker, gain: 0.0 }) },
			{ current: Range(8.0), first: Range(1.0), second: Range(0.123), expected: Speaker({ ..speaker, range: 0.123 }) },
		]
		Group | Prefab(_) | Marker => []
	}
}

# A field that each kind but one or two lacks.
every_field : List(Editor.Field)
every_field = [Tint(white), CastsShadow(False), Color(white), Range(9.0), HalfSize(Vec3.zero), Radius(9.0), HalfHeight(9.0), Sound("sound/wind"), Gain(9.0)]

# The values are ones that a clamp, a snap or a normalize would change.
laws_of : Editor.Node -> List(Law)
laws_of = |node| {
	path = node.path
	gone = path.append(42)
	changed_to = |changed| { ..laws_start, prefab: { ..laws_start.prefab, nodes: laws_start.prefab.nodes.map(|each| if (each.path == path) changed else each) } }
	pos = { x: 0.123, y: -7.77, z: 1000.5 }
	rot = { x: 0.3, y: 0.0, z: -2.0, w: 0.7 }
	scale = { x: 0.0, y: -1.5, z: 0.01 }
	set_scale = {
		name: "SetScale",
		current: SetScale(path, node.scale),
		first: SetScale(path, Vec3.one),
		second: SetScale(path, scale),
		expected: changed_to({ ..node, scale }),
		missing: [SetScale(gone, scale)],
	}
	List.join([
		[
			{
				name: "Select",
				current: Select(laws_start.selection),
				first: Select([]),
				second: Select([path]),
				expected: { ..laws_start, selection: [path] },
				missing: [Select([gone]), Select([path, gone])],
			},
			{
				name: "SetName",
				current: SetName(path, node.name),
				first: SetName(path, "Inn"),
				second: SetName(path, " \"Old\" Inn "),
				expected: changed_to({ ..node, name: " \"Old\" Inn " }),
				missing: [SetName(gone, "Inn")],
			},
			{
				name: "SetPosition",
				current: SetPosition(path, node.pos),
				first: SetPosition(path, Vec3.one),
				second: SetPosition(path, pos),
				expected: changed_to({ ..node, pos }),
				missing: [SetPosition(gone, pos)],
			},
			{
				name: "SetRotation",
				current: SetRotation(path, node.rot),
				first: SetRotation(path, Quat.identity),
				second: SetRotation(path, rot),
				expected: changed_to({ ..node, rot }),
				# A kind with no scale has no target for one.
				missing: [SetRotation(gone, rot)].concat(if (Editor.has_scale(node.kind)) [] else [SetScale(path, scale)]),
			},
			{
				name: "SetTheme",
				current: SetTheme(paper),
				first: SetTheme(Editor.dark),
				second: SetTheme(Editor.light),
				expected: { ..laws_start, theme: Editor.light },
				# There is always a UI theme, so this write has no missing target.
				missing: [],
			},
		],
		if (Editor.has_scale(node.kind)) [set_scale] else [],
		field_laws(node.kind).map(
			|{ current, first, second, expected }| {
				name: "SetField ${Str.inspect(second)}",
				current: SetField(path, current),
				first: SetField(path, first),
				second: SetField(path, second),
				expected: changed_to({ ..node, kind: expected }),
				missing: [SetField(gone, second)],
			},
		),
		[
			{
				name: "SetProperty",
				current: SetProperty(path, { name: "group", value: I64(10) }),
				first: SetProperty(path, { name: "group", value: I64(11) }),
				second: SetProperty(path, { name: "group", value: I64(-3) }),
				expected: changed_to({ ..node, properties: [{ name: "group", value: I64(-3) }] }),
				missing: [
					SetProperty(gone, { name: "group", value: I64(-3) }),
					SetProperty(path, { name: "lost", value: I64(-3) }),
					SetProperty(path, { name: "group", value: Str("-3") }),
				].concat(every_field.drop_if(|field| field_laws(node.kind).any(|law| Fields.is_same(law.current, field))).map(|field| SetField(path, field))),
			},
		],
	])
}

## Every setting Command obeys the lens laws for a node of each kind. `expected` is a whole Context, so it also shows that a write stays in its field.
expect {
	shell = write(
		Shell.init({ prefab: laws_start.prefab, theme: laws_start.theme }),
		[Select(laws_start.selection)],
	)
	after = |from, commands| write(from, commands).context()
	broken = kinds.map(node_of).join_map(
		|node| laws_of(node).join_map(
			|{ name, current, first, second, expected, missing }| [
				{ law: "${name} of a ${node.name} writes what it read", holds: after(shell, [current]) == laws_start },
				{ law: "${name} of a ${node.name} reads what it wrote", holds: after(shell, [second]) == expected },
				{ law: "${name} of a ${node.name} keeps the last write of one step", holds: after(shell, [first, second]) == expected },
				{ law: "${name} of a ${node.name} keeps the last write of two steps", holds: after(write(shell, [first]), [second]) == expected },
				{ law: "${name} of a ${node.name} changes nothing without its target", holds: after(shell, missing) == laws_start },
			],
		),
	).keep_if(|{ holds, .. }| !holds).map(|{ law, .. }| law)
	(kinds.len(), broken) == (12, [])
}

## An undo takes back each edit of a node of each kind. A scale that no kind can show has none.
expect {
	shell = Shell.init({ prefab: laws_start.prefab, theme: laws_start.theme })
	broken = kinds.map(node_of).drop_if(
		|node| {
			edits = [SetName(node.path, "Inn"), SetPosition(node.path, moved), SetRotation(node.path, Quat.identity), SetScale(node.path, moved)]
			undone = edits.map(|command| write(shell, [command]).undo().context() == shell.context())
			offers = edits.map(|command| write(shell, [command]).history().undo)
			undone == [True, True, True, True] and offers == [Edit("Rename Inn"), Edit("Move ${node.name}"), Edit("Rotate ${node.name}"), if (Editor.has_scale(node.kind)) Edit("Scale ${node.name}") else Nothing]
		},
	)
	broken.map(|node| node.name) == []
}

## An undo takes back each field of each kind and each property. Two writes of one field are one edit, and two fields are two.
expect {
	shell = Shell.init({ prefab: laws_start.prefab, theme: laws_start.theme })
	broken = kinds.map(node_of).join_map(
		|node| {
			property = { current: SetProperty(node.path, { name: "group", value: I64(10) }), first: SetProperty(node.path, { name: "group", value: I64(11) }), second: SetProperty(node.path, { name: "group", value: I64(12) }) }
			field_laws(node.kind).map(|{ current, first, second, .. }| { current: SetField(node.path, current), first: SetField(node.path, first), second: SetField(node.path, second) }).append(property).drop_if(
				|{ current, first, second }| {
					after = write(shell, [first, second])
					after.undo().context() == shell.context() and after.undo().redo().context() == after.context() and after.history().undo == Edit("Edit ${node.name}") and write(shell, [current]).history().undo == Nothing
				},
			).map(|{ second, .. }| Str.inspect(second))
		},
	)
	lamp = node_of(Light(Point({ pos: Vec3.zero, color: white, range: 6.0 })))
	both = write(write(shell, [SetField(lamp.path, Range(2.0))]), [SetField(lamp.path, Color({ ..white, r: 0.0 }))])
	kind_after = |model| Editor.resolve(model.context().prefab, lamp.path).map_ok(|{ node, .. }| node.kind)
	(broken, kind_after(both.undo()), kind_after(both.undo().undo())) == ([], Ok(Light(Point({ pos: Vec3.zero, color: white, range: 2.0 }))), Ok(lamp.kind))
}

## A new copy of the Prefab ends the undo of a field or a property that the node does not have any more.
expect {
	lamp = node_of(Light(Point({ pos: Vec3.zero, color: white, range: 6.0 })))
	shell = Shell.init({ prefab: { ..village, nodes: [lamp] }, theme: paper })
	ranged = write(shell, [SetField(lamp.path, Range(2.0))])
	grouped = write(shell, [SetProperty(lamp.path, { name: "group", value: I64(11) })])
	dropped = |model, node| model.reload({ ..village, nodes: [node] }).dropped
	(
		dropped(ranged, { ..lamp, name: "Glow" }),
		dropped(ranged, { ..lamp, kind: Light(Ambient(white)) }),
		dropped(grouped, { ..lamp, kind: Marker }),
		dropped(grouped, { ..lamp, properties: [] }),
	) == ([], [lamp.name], [], [lamp.name])
}

## Properties sends a typed field or property of the selected node, and nothing with two nodes selected.
expect {
	input = { ..idle, properties: [Field(Gain(0.5)), Property({ name: "group", value: I64(12) })] }
	both = write(start, [Select([house_a.path, house_b.path])])
	(start.step(select_a).model.step(input).commands, both.step(input).commands) == ([SetField(house_a.path, Gain(0.5)), SetProperty(house_a.path, { name: "group", value: I64(12) })], [])
}

## Properties shows and edits a node only if it is the one that is selected.
expect {
	both = write(start, [Select([house_a.path, house_b.path])])
	next = both.step({ ..idle, properties: [Position(moved)] })
	(both.context().selection, both.view().properties, next.commands) == ([house_a.path, house_b.path], NotOne, [])
}

## The filter keeps each node with every word in its name or its kind, and the Groups that hold it. An edit goes on while its row is hidden.
expect {
	node = |path, name, kind| { ..house_b, path, name, kind }
	barrel = Draw({ mesh: "mesh/Barrel", tint: white, glow: white, casts_shadow: True })
	yard = Shell.init({
		theme: Editor.dark,
		prefab: {
			name: "prefab/yard",
			nodes: [
				node([1], "Barrel", barrel),
				node([2], "Shed", Group),
				node([2, 3], "Shelf", Group),
				node([2, 3, 4], "Barrel_Apples", barrel),
				node([2, 5], "Lamp", Light(Ambient(white))),
				node([6], "Barrel spot", Marker),
				node([7], "Well", Group),
			],
		},
	})
	shown = |shell| shell.view().tree.rows.map(|row| row.name)
	filtered = |query| shown(yard.step({ ..idle, tree: [Filter(query)] }).model)
	lamp = yard.step({ ..idle, tree: [Click([2, 5]), Filter("well")] }).model.step({ ..idle, properties: [Name("Lantern")] }).model
	actual = {
		found: ["", "BARREL", "draw barrel", "light", "shed", "no such"].map(filtered),
		selection: lamp.view().tree.selection,
		hidden: shown(lamp),
		cleared: shown(lamp.step({ ..idle, tree: [Filter("lantern")] }).model),
	}
	actual == {
		found: [
			["Barrel", "Shed", "Shelf", "Barrel_Apples", "Lamp", "Barrel spot", "Well"],
			["Barrel", "Shed", "Shelf", "Barrel_Apples", "Barrel spot"],
			["Barrel", "Shed", "Shelf", "Barrel_Apples"],
			["Shed", "Lamp"],
			["Shed"],
			[],
		],
		selection: [[2, 5]],
		hidden: ["Well"],
		cleared: ["Shed", "Lantern"],
	}
}

## The axis letters read on a field, and each mark shows in the Tree, in both stock UI themes.
expect {
	[Editor.dark, Editor.light].all(
		|{ ui, axes, nodes, .. }| {
			letters = [axes.x, axes.y, axes.z]
			marks = [nodes.group, nodes.prefab, nodes.draw, nodes.collider, nodes.other]
			letters.all(|letter| Ui.contrast(letter, ui.field) >= 4.5) and marks.all(|mark| Ui.contrast(mark, ui.surface) >= 3.0)
		},
	)
}

context_of : Shell -> Editor.Context
context_of = |shell| shell.context()

## An undo puts the old position back and a redo the new one. With nothing left, each changes nothing.
expect {
	before = start.step(select_a).model
	after = write(before, [SetPosition(house_a.path, moved)])
	undone = after.undo()
	{ undone: [undone, undone.undo()].map(context_of), redone: [undone.redo(), undone.redo().redo()].map(context_of) } == {
		undone: List.repeat(context_of(before), 2),
		redone: List.repeat(context_of(after), 2),
	}
}

# Every Command that changes a node, for both Houses and for a shed that comes
# and goes. One is for a Group that is not there and two change no Prefab. The
# values repeat, so some of them change nothing.
any_command : List(Editor.Command)
any_command = List.join([
	[house_a.path, house_b.path].join_map(
		|path| [
			SetName(path, "Inn"),
			SetName(path, "HouseB"),
			SetPosition(path, moved),
			SetPosition(path, Vec3.zero),
			SetRotation(path, Quat.identity),
			SetRotation(path, Quat.from_yaw(1.0)),
			SetScale(path, Vec3.one),
			SetScale(path, moved),
		],
	),
	[First, Last, After(house_a.path), After([42])].map(|place| AddNodes({ nodes: shed([]), place })),
	[house_a.path, shed_path].map(|parent| AddNodes({ nodes: shed(parent), place: Last })),
	[house_a.path, house_b.path, shed_path, shed_path.append(4)].map(|path| DeleteNode(path)),
	[(house_a.path, house_b.path), (house_b.path, []), (house_a.path.concat(shed_path), []), (shed_path.append(4), house_b.path), (shed_path, shed_path.append(4)), (house_b.path.append(4), shed_path)].join_map(
		|(path, to)| [First, Last, After(house_a.path)].map(|place| MoveNode({ path, to, place, pose: { pos: moved, rot: Quat.identity, scale: Vec3.one } })),
	),
	[SetPosition(shed_path.append(4), moved), SetPosition([42], moved), Select([house_b.path]), SetTheme(paper)],
])

shed_path : Editor.Path
shed_path = [3]

shed : Editor.Path -> List(Editor.Node)
shed = |parent| [
	{ ..house_b, path: List.join([parent, shed_path]), name: "Shed" },
	{ ..house_b, path: List.join([parent, shed_path, [4]]), name: "Shelf" },
]

# Lists of steps with up to 3 Commands each, from a small random generator.
random_steps : U64 -> List(List(Editor.Command))
random_steps = |seed| {
	next = |state| (state * 48271).rem_by(2147483647)
	var $state = next(seed + 1)
	var $steps = []
	for _ in (0.U64).until(12) {
		var $commands = []
		$state = next($state)
		for _ in (0.U64).until($state.rem_by(4)) {
			$state = next($state)
			$commands = $commands.append(any_command.get($state.rem_by(any_command.len())) ?? crash "random_steps: no such Command")
		}
		$steps = $steps.append($commands)
	}
	$steps
}

times : Shell, U64, (Shell -> Shell) -> Shell
times = |shell, count, act| List.repeat({}, count).fold(shell, |each, _| act(each))

## Any edits, then as many undos, give the first Prefab. As many redos give the last one. Each undo stops at the Prefab before its edit.
expect {
	broken = List.from_iter((0.U64).until(200)).keep_if(
		|seed| {
			shells = random_steps(seed).fold([start], |found, commands| found.append(write(found.last() ?? start, commands)))
			prefabs = shells.map(|shell| context_of(shell).prefab)
			# A step that changes nothing has no undo of its own.
			distinct = prefabs.fold([], |found, prefab| if (found.last() == Ok(prefab)) found else found.append(prefab))
			edits = distinct.len() - 1
			last = shells.last() ?? start
			undone = times(last, edits, Shell.undo)
			walk = |from, count, act| context_of(times(from, count, act)).prefab
			back = List.from_iter((0.U64).to(edits)).map(|count| walk(last, count, Shell.undo))
			forth = List.from_iter((0.U64).to(edits)).map(|count| walk(undone, count, Shell.redo))
			back != List.from_iter(distinct.iter()).rev() or forth != distinct
		},
	)
	broken == []
}

# One step for each x. The first one starts a drag and the others go on with it.
drag_to : Shell, List(F32) -> Shell
drag_to = |shell, xs| xs.fold_with_index(
	shell,
	|dragged, x, index| dragged.step_with({ input: idle, extra: [SetPosition(house_a.path, { ..moved, x })], gesture: if (index == 0) New else Same }).model,
)

## One undo takes back a whole drag. The next drag of the same Group has its own, and so has an edit after a press without one.
expect {
	pressed = |shell| shell.step_with({ input: idle, extra: [], gesture: New }).model
	released = |shell, x| shell.step_with({ input: idle, extra: [SetPosition(house_a.path, { ..moved, x })], gesture: Same }).model
	first = drag_to(start, [1.0, 2.0, 3.0])
	second = drag_to(first, [4.0, 5.0])
	third = released(pressed(second), 6.0)
	walk = [1, 2, 3].map(|count| context_of(times(third, count, Shell.undo)))
	{ back: walk, forth: context_of(times(times(third, 3, Shell.undo), 3, Shell.redo)) } == { back: [second, first, start].map(context_of), forth: context_of(third) }
}

## A drag that ends where it started leaves nothing to undo.
expect {
	named = write(start, [SetName(house_a.path, "Inn")])
	home = drag_to(write(named, [SetPosition(house_a.path, moved)]), [1.0, moved.x])
	context_of(times(home, 2, Shell.undo)) == context_of(start)
}

## A drag that goes on after an undo gets an undo of its own.
expect {
	dragged = drag_to(write(start, [SetName(house_a.path, "Inn")]), [1.0, 2.0])
	undone = dragged.undo()
	after = undone.step_with({ input: idle, extra: [SetPosition(house_a.path, moved)], gesture: Same }).model
	{ once: context_of(after.undo()), twice: context_of(after.undo().undo()) } == { once: context_of(undone), twice: context_of(start) }
}

## An edit is named after its fields and its Groups, for the undo and then for the redo.
expect {
	(a, b) = (house_a.path, house_b.path)
	cases = [
		[SetName(b, "Inn")],
		[SetPosition(a, moved)],
		[SetRotation(a, Quat.identity)],
		[SetScale(a, Vec3.one)],
		[SetScale(a, Vec3.one), SetRotation(a, Quat.identity)],
		[SetScale(a, Vec3.one), SetPosition(b, moved)],
		[SetPosition(a, moved), SetPosition(b, moved)],
		[SetPosition(a, moved), SetName(b, "Inn")],
		[Select([a]), SetTheme(paper)],
	]
	names = cases.map(
		|commands| {
			after = write(start, commands)
			(after.history(), after.undo().history())
		},
	)
	expected = ["Rename Inn", "Move HouseA", "Rotate HouseA", "Scale HouseA", "Edit HouseA", "Edit 2 nodes", "Move 2 nodes", "Edit 2 nodes"].map(
		|name| ({ undo: Edit(name), redo: Nothing }, { undo: Nothing, redo: Edit(if (name == "Rename Inn") "Rename HouseB" else name) }),
	)
	names == expected.append(({ undo: Nothing, redo: Nothing }, { undo: Nothing, redo: Nothing }))
}

## A project's own Mod gets its undo from the Shell. A new edit leaves nothing to redo, and a selection keeps it.
expect {
	moved_a = write(start, [SetPosition(house_a.path, moved)])
	undone = moved_a.undo()
	histories = [undone, write(undone, [Select([house_b.path])]), write(undone, [SetScale(house_a.path, Vec3.one)])].map(Shell.history)
	histories == [{ undo: Nothing, redo: Edit("Move HouseA") }, { undo: Nothing, redo: Edit("Move HouseA") }, { undo: Edit("Scale HouseA"), redo: Nothing }]
}

## A gesture that ends at its first values keeps the redo, as one that Escape cancels. The same is true if a new copy of the Prefab comes during it. One that changed something leaves nothing to redo.
expect {
	undone = write(start, [SetPosition(house_b.path, moved)]).undo()
	scaled = undone.step_with({ input: idle, extra: [SetScale(house_a.path, moved)], gesture: New }).model
	back = |shell| shell.step_with({ input: idle, extra: [SetScale(house_a.path, house_a.scale)], gesture: Same }).model
	cancelled = back(scaled)
	reloaded = back(scaled.reload(context_of(scaled).prefab).model)
	none = { undo: Nothing, redo: Nothing }
	(
		[undone, scaled, cancelled, reloaded, write(cancelled, [])].map(Shell.history),
		[cancelled, reloaded].map(|shell| context_of(shell.redo()).prefab == context_of(undone.redo()).prefab),
	) == (
		[{ ..none, redo: Edit("Move HouseB") }, { ..none, undo: Edit("Scale HouseA") }, { ..none, redo: Edit("Move HouseB") }, { ..none, redo: Edit("Move HouseB") }, { ..none, redo: Edit("Move HouseB") }],
		[True, True],
	)
}

## An undo and a redo keep the selection and the UI theme.
expect {
	after = write(start, [SetPosition(house_a.path, moved), Select([house_b.path]), SetTheme(paper)])
	[after.undo(), after.undo().redo()].map(|shell| (context_of(shell).selection, context_of(shell).theme)) == List.repeat(([house_b.path], paper), 2)
}

## A redo of a typed rotation shows the typed degrees again.
expect {
	typed = { x: 120.0, y: 30.0, z: 0.0 }
	turned = turn_to(start.step(select_a).model, typed)
	[turned.undo(), turned.undo().redo()].map(shown_degrees) == [half_turn, typed]
}

## A new copy of the Prefab ends the undo of a Group that is gone and says which one. The rest of the history still works.
expect {
	edited = [
		[SetPosition(house_a.path, moved)],
		[SetScale(house_b.path, moved)],
		[SetName(house_a.path, "Inn"), SetPosition(house_b.path, moved)],
	].fold(start, write).undo()
	open = context_of(edited).prefab
	kept = edited.reload(open)
	gone = edited.reload({ ..open, nodes: open.nodes.drop_if(|node| node.path == house_a.path) })
	nodes = |shell| context_of(shell).prefab.nodes
	actual = {
		kept: kept.dropped,
		dropped: gone.dropped,
		history: gone.model.history(),
		undone: nodes(times(gone.model, 2, Shell.undo)),
		redone: nodes(gone.model.redo()),
	}
	actual == {
		kept: [],
		dropped: ["HouseA"],
		history: { undo: Edit("Scale HouseB"), redo: Edit("Move HouseB") },
		undone: [house_b],
		redone: [{ ..house_b, pos: moved, scale: moved }],
	}
}

## A redo after a reload gives the value that the file had, not the one from before it.
expect {
	named = write(start, [SetPosition(house_a.path, moved)])
	theirs = { ..village, nodes: [{ ..house_a, pos: Vec3.one }, house_b] }
	loaded = named.reload(theirs).model
	[loaded.undo(), loaded.undo().redo()].map(|shell| context_of(shell).prefab) == [village, theirs]
}

# A Group with a Group in it, between two top-level nodes. The names give the order.
yard : Editor.Prefab
yard = {
	name: "prefab/yard",
	nodes: [
		{ ..house_b, path: [1], name: "Well" },
		{ ..house_b, path: [2], name: "Shed" },
		{ ..house_b, path: [2, 3], name: "Shelf" },
		{ ..house_b, path: [2, 3, 4], name: "Jar" },
		{ ..house_b, path: [2, 5], name: "Lamp" },
		{ ..house_b, path: [6], name: "Gate" },
	],
}

in_yard : Shell
in_yard = Shell.init({ prefab: yard, theme: Editor.dark })

names_of : Shell -> List(Str)
names_of = |shell| shell.context().prefab.nodes.map(|node| node.name)

## A delete takes the node and all that is in it, also from the selection. One undo gives the same nodes back in their old places, and a redo takes them again.
expect {
	cases = [
		([1], ["Shed", "Shelf", "Jar", "Lamp", "Gate"]),
		([2], ["Well", "Gate"]),
		([2, 3], ["Well", "Shed", "Lamp", "Gate"]),
		([2, 5], ["Well", "Shed", "Shelf", "Jar", "Gate"]),
		([6], ["Well", "Shed", "Shelf", "Jar", "Lamp"]),
		([9], ["Well", "Shed", "Shelf", "Jar", "Lamp", "Gate"]),
	]
	broken = cases.drop_if(
		|(path, left)| {
			gone = write(in_yard, [Select([path]), DeleteNode(path)])
			back = gone.undo()
			names_of(gone) == left and gone.context().selection == [] and back.context().prefab == yard and names_of(back.redo()) == left
		},
	)
	both = write(in_yard, [Select([[2, 3, 4], [6]]), DeleteNode([2])])
	(broken, both.context().selection) == ([], [[6]])
}

## A new node goes to its place among the nodes with the same parent. The parent must be a Group of the Prefab, and no node may have the Path already.
expect {
	jar = { ..house_b, path: [8], name: "Jar 2", kind: Marker }
	add = |parent, place| names_of(write(in_yard, [AddNodes({ nodes: [{ ..jar, path: List.join([parent, [8]]) }], place })]))
	placed = [
		add([], First),
		add([], After([2])),
		add([], Last),
		add([2], First),
		add([2], After([2, 3])),
		add([2], After([2, 99])),
	]
	in_marker = write(write(in_yard, [AddNodes({ nodes: [jar], place: Last })]), [AddNodes({ nodes: [{ ..jar, path: [8, 9] }], place: Last })])
	refused = [
		add([99], Last),
		names_of(write(in_yard, [AddNodes({ nodes: [{ ..jar, path: [2] }], place: Last })])),
		names_of(write(in_yard, [AddNodes({ nodes: [], place: Last })])),
		names_of(write(in_yard, [AddNodes({ nodes: [jar, { ..jar, path: [2, 9] }], place: Last })])),
	]
	(placed, refused, names_of(in_marker).len()) == (
		[
			["Jar 2", "Well", "Shed", "Shelf", "Jar", "Lamp", "Gate"],
			["Well", "Shed", "Shelf", "Jar", "Lamp", "Jar 2", "Gate"],
			["Well", "Shed", "Shelf", "Jar", "Lamp", "Gate", "Jar 2"],
			["Well", "Shed", "Jar 2", "Shelf", "Jar", "Lamp", "Gate"],
			["Well", "Shed", "Shelf", "Jar", "Jar 2", "Lamp", "Gate"],
			["Well", "Shed", "Shelf", "Jar", "Lamp", "Jar 2", "Gate"],
		],
		List.repeat(names_of(in_yard), 4),
		7,
	)
}

## An add and a delete have the same name for the undo and for the redo. What the same edit changes in a new node is part of the add.
expect {
	added = [AddNodes({ nodes: shed([]), place: Last }), SetPosition(shed_path, moved), SetName(shed_path.append(4), "Top"), Select([shed_path])]
	names = [added, [DeleteNode(house_a.path)], [DeleteNode(house_a.path), DeleteNode(house_b.path)], [DeleteNode(house_a.path), SetPosition(house_b.path, moved)]].map(
		|commands| {
			after = write(start, commands)
			(after.history().undo, after.undo().history().redo)
		},
	)
	names == ["Add Shed", "Delete HouseA", "Delete 2 nodes", "Edit 2 nodes"].map(|name| (Edit(name), Edit(name)))
}

## An undo or a redo that gives nodes back selects them, so the next edit is of what came back. One that takes them away selects nothing.
expect {
	deleted = write(start, [Select([house_a.path]), DeleteNode(house_a.path)])
	added = write(start, [AddNodes({ nodes: shed([]), place: Last }), Select([shed_path])])
	walks = [deleted.undo(), deleted.undo().redo(), added.undo(), added.undo().redo()]
	walks.map(|shell| shell.context().selection) == [[house_a.path], [], [], [shed_path]]
}

## A new copy of the Prefab keeps the undo of an add and of a delete while it has a place. An undo that the copy has no use for is gone, and the names say which.
expect {
	deleted = write(in_yard, [DeleteNode([2, 3])])
	added = write(in_yard, [AddNodes({ nodes: [{ ..house_b, path: [8], name: "Jar 2" }], place: First })])
	of = |shell| shell.context().prefab
	without = |prefab, path| { ..prefab, nodes: prefab.nodes.drop_if(|node| node.path.starts_with(path)) }
	reload = |shell, prefab| {
		{ model, dropped } = shell.reload(prefab)
		(dropped, names_of(model.undo()), names_of(model.redo()))
	}
	cases = [
		reload(deleted, without(of(deleted), [6])),
		reload(deleted, without(of(deleted), [2])),
		reload(deleted, yard),
		reload(added, without(of(added), [8])),
		reload(added.undo(), without(yard, [6])),
	]
	cases == [
		([], ["Well", "Shed", "Shelf", "Jar", "Lamp"], ["Well", "Shed", "Lamp"]),
		(["Shelf"], ["Well", "Gate"], ["Well", "Gate"]),
		(["Shelf"], names_of(in_yard), names_of(in_yard)),
		(["Jar 2"], names_of(in_yard), names_of(in_yard)),
		([], ["Well", "Shed", "Shelf", "Jar", "Lamp"], ["Jar 2", "Well", "Shed", "Shelf", "Jar", "Lamp"]),
	]
}

## The undo of an older edit of a node stays while the undo of its delete can give the node back.
expect {
	deleted = write(write(in_yard, [SetPosition([1], moved)]), [DeleteNode([1])])
	{ model, dropped } = deleted.reload(deleted.context().prefab)
	(dropped, model.undo().undo().context().prefab) == ([], yard)
}

## A new node leaves a Group that the file lost, with all that is in it. It becomes the last node, it stays selected, and each older undo still works there.
expect {
	old = { ..house_b, path: [2, 8], name: "Crate" }
	lid = { ..house_b, path: [2, 8, 9], name: "Lid" }
	added = write(in_yard, [AddNodes({ nodes: [old, lid], place: First }), Select([[2, 8]])])
	edited = write(write(added, [SetPosition([2, 8], moved)]), [SetName([2, 8, 9], "Top")])
	# The Group is 100 to the right.
	out = |node| { ..node, pos: { ..node.pos, x: node.pos.x + 100.0 } }
	home = edited.to_top({ path: [2, 8], out })
	at = |shell, path| Editor.resolve(shell.context().prefab, path).map_ok(|{ node, .. }| (node.name, node.pos.x))
	actual = {
		names: names_of(home),
		selection: home.context().selection,
		places: [home, home.undo(), home.undo().undo()].map(|shell| [at(shell, [8]), at(shell, [8, 9])]),
		none: names_of(times(home, 3, Shell.undo)),
		again: times(times(home, 3, Shell.undo), 3, Shell.redo).context().prefab == home.context().prefab,
	}
	actual == {
		names: ["Well", "Shed", "Shelf", "Jar", "Lamp", "Gate", "Crate", "Top"],
		selection: [[8]],
		places: [
			[Ok(("Crate", 97.0)), Ok(("Top", 8.0))],
			[Ok(("Crate", 97.0)), Ok(("Lid", 8.0))],
			[Ok(("Crate", 108.0)), Ok(("Lid", 8.0))],
		],
		none: names_of(in_yard),
		again: True,
	}
}

at_one : Editor.Pose
at_one = { pos: Vec3.one, rot: Quat.from_yaw(1.0), scale: moved }

## A move takes the node with all that is in it to another Group or to the top level, with the Pose of the Command. The nodes in it keep their own. The selection follows each node.
expect {
	move = |path, to, place| write(in_yard, [Select([[2, 3], [2, 3, 4], [6]]), MoveNode({ path, to, place, pose: at_one })])
	out = move([2, 3], [], First)
	into = move([2, 3], [6], Last)
	{ nodes, .. } = into.context().prefab
	actual = {
		out: (names_of(out), out.context().selection),
		into: (names_of(into), into.context().selection),
		pose: nodes.keep_if(|node| node.path.first() == Ok(6)).map(|{ path, pos, rot, scale, .. }| (path, { pos, rot, scale } == at_one)),
		after: [move([2, 5], [], After([1])), move([2, 5], [], After([2, 3])), move([1], [2], After([2, 3]))].map(names_of),
	}
	actual == {
		out: (["Shelf", "Jar", "Well", "Shed", "Lamp", "Gate"], [[3], [3, 4], [6]]),
		into: (["Well", "Shed", "Lamp", "Gate", "Shelf", "Jar"], [[6, 3], [6, 3, 4], [6]]),
		pose: [([6], False), ([6, 3], True), ([6, 3, 4], False)],
		after: [["Well", "Lamp", "Shed", "Shelf", "Jar", "Gate"], ["Well", "Shed", "Shelf", "Jar", "Gate", "Lamp"], ["Shed", "Shelf", "Jar", "Well", "Lamp", "Gate"]],
	}
}

## A node cannot go into itself, into a node in it, into a node that is no Group, or into one that is gone. A node that is gone goes nowhere.
expect {
	marker = { ..house_b, path: [8], name: "Spot", kind: Marker }
	before = write(in_yard, [AddNodes({ nodes: [marker], place: Last }), Select([[2, 3]])])
	moves = [([2], [2]), ([2], [2, 3]), ([1], [8]), ([1], [99]), ([99], [2])]
	moves.map(|(path, to)| write(before, [MoveNode({ path, to, place: Last, pose: at_one })]).context() == before.context()) == List.repeat(True, 5)
}

## One undo takes a move back: the old Path, the old place among the others and the old Pose. The selection follows, and so does an older undo of the node. A redo moves it again.
expect {
	renamed = write(in_yard, [Select([[2, 3, 4]]), SetName([2, 3], "Rack")])
	after = write(renamed, [MoveNode({ path: [2, 3], to: [6], place: Last, pose: at_one })])
	turned = write(after, [SetRotation([6, 3], Quat.identity)])
	walk = [0, 1, 2, 3].map(|count| times(turned, count, Shell.undo))
	actual = {
		back: walk.map(context_of) == [turned, after, renamed, write(in_yard, [Select([[2, 3, 4]])])].map(context_of),
		forth: times(walk.last()?, 3, Shell.redo).context() == turned.context(),
		names: (after.history().undo, after.undo().history().redo),
		both: write(in_yard, [MoveNode({ path: [1], to: [2], place: Last, pose: at_one }), MoveNode({ path: [6], to: [2], place: Last, pose: at_one })]).history().undo,
	}
	actual == { back: True, forth: True, names: (Edit("Reparent Rack"), Edit("Reparent Rack")), both: Edit("Reparent 2 nodes") }
}

## A move to the place that the node has already is no edit.
expect {
	{ pos, rot, scale, .. } = house_b
	write(in_yard, [MoveNode({ path: [2, 5], to: [2], place: Last, pose: { pos, rot, scale } })]).history().undo == Nothing
}

## A new copy of the Prefab keeps the undo of a move while the old parent is there. Without it the undo is gone, and the name says which. A move of a node into a Group that the file lost keeps its undo at the top level.
expect {
	into_gate = write(write(in_yard, [SetPosition([2, 3], moved)]), [Select([[2, 3]]), MoveNode({ path: [2, 3], to: [6], place: Last, pose: at_one })])
	open = into_gate.context().prefab
	without = |prefab, path| { ..prefab, nodes: prefab.nodes.drop_if(|node| node.path.starts_with(path)) }
	kept = into_gate.reload(without(open, [1]))
	lost = into_gate.reload(without(open, [2]))
	home = into_gate.to_top({ path: [6, 3], out: |node| { ..node, pos: Vec3.zero } })
	homed = home.reload(without(home.context().prefab, [6]))
	shown = |shell| (names_of(shell), shell.context().selection)
	actual = {
		kept: (kept.dropped, shown(kept.model.undo())),
		lost: (lost.dropped, lost.model.history().undo),
		homed: (homed.dropped, shown(homed.model), shown(homed.model.undo()), homed.model.undo().undo().context().prefab == without(yard, [6])),
	}
	actual == {
		kept: ([], (["Shed", "Shelf", "Jar", "Lamp", "Gate"], [[2, 3]])),
		lost: (["Shelf"], Nothing),
		homed: ([], (["Well", "Shed", "Lamp", "Shelf", "Jar"], [[3]]), (["Well", "Shed", "Shelf", "Jar", "Lamp"], [[2, 3]]), True),
	}
}
