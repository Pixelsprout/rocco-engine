package
	[Editor, Properties, Shell, Tree]
	{
		linalg: "../packages/linalg/main.roc",
		ui: "../packages/ui/main.roc",
	}

import Editor
import Shell
import linalg.Quat
import linalg.Vec3
import ui.Ui

# Authored Paths from prefab/village. The Group numbers 10 and 20 are
# game properties. Distinct local transforms make a wrong target visible.
house_a : Editor.Group
house_a = {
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

house_b : Editor.Group
house_b = {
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
village = { name: "prefab/village", groups: [house_a, house_b] }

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
	{ name: "HouseA", path: house_a.path },
	{ name: "HouseB", path: house_b.path },
]

selected_a : Shell.View
selected_a = {
	tree: { rows, selection: Selected(house_a.path) },
	properties: Group({ group: house_a, degrees: half_turn }),
	preview: { prefab: village, selection: Selected(house_a.path), theme: Editor.dark },
}

selected_b : Shell.View
selected_b = {
	tree: { rows, selection: Selected(house_b.path) },
	properties: Group({ group: house_b, degrees: Vec3.zero }),
	preview: {
		theme: Editor.dark,
		selection: Selected(house_b.path),
		prefab: { ..village, groups: [{ ..house_a, pos: moved }, house_b] },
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
		\\Tree saw HouseA: ${Str.inspect(change.observed.tree == Selected(house_a.path))}
		\\Properties saw HouseA: ${Str.inspect(change.observed.properties == Selected(house_a.path))}
		\\Commands: ${Str.inspect(change.commands)}
		\\HouseB selected and HouseA moved: ${Str.inspect(change.model.view() == selected_b)}
	expected =
		\\Tree saw HouseA: True
		\\Properties saw HouseA: True
		\\Commands: ${Str.inspect([Select(house_b.path), SetPosition(house_a.path, moved)])}
		\\HouseB selected and HouseA moved: True
	actual == expected
}

## An idle step observes HouseB in both Mods and issues no more Commands.
expect {
	next = change.model.step(idle)
	actual =
		\\Tree saw HouseB: ${Str.inspect(next.observed.tree == Selected(house_b.path))}
		\\Properties saw HouseB: ${Str.inspect(next.observed.properties == Selected(house_b.path))}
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
		forward: Group({ group: { ..house_a, pos: moved }, degrees: half_turn }),
		backward: Group({ group: { ..house_a, pos: Vec3.zero }, degrees: half_turn }),
	}
}

## A stale row cannot replace a valid selection, and a first click cannot target a simultaneous edit.
expect {
	input = { tree: [Click(house_a.path), Click([42])], properties: [Position(moved)] }
	view = start.step(input).model.view()
	view.preview == { prefab: village, selection: Selected(house_a.path), theme: Editor.dark }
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
		{ view: selected_a, commands: [Select(house_a.path)] },
		{ view: selected_b, commands: [Select(house_b.path), SetPosition(house_a.path, moved)] },
		{ view: selected_b, commands: [] },
	]
	[replay(inputs), replay(inputs)] == [expected, expected]
}

## Repeated local ids under different parents need the entire authored Path.
expect {
	left = { ..house_a, path: [1, 5] }
	right = { ..house_b, path: [2, 5] }
	nested = Shell.init({ prefab: { ..village, groups: [right, left] }, theme: Editor.dark })
	selected = nested.step({ ..idle, tree: [Click(left.path)] })
	edited = selected.model.step({ ..idle, properties: [Position(moved)] })
	view = edited.model.view()
	{ properties: view.properties, groups: view.preview.prefab.groups } == {
		properties: Group({ group: { ..left, pos: moved }, degrees: half_turn }),
		groups: [right, { ..left, pos: moved }],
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
		selection: Selected(house_b.path),
		prefab: { ..village, groups: [{ ..house_a, rot: Quat.identity, scale: Vec3.one }, house_b] },
	}
}

turn_to : Shell, Vec3.Vec3 -> Shell
turn_to = |shell, degrees| shell.step({ ..idle, properties: [Degrees(degrees)] }).model

shown_degrees : Shell -> Vec3.Vec3
shown_degrees = |shell| match shell.view().properties {
	Group({ degrees, .. }) => degrees
	NoSelection => crash "shown_degrees: no Group is selected"
}

## Typed degrees stay as typed, also at 90 and past it, where the quaternion alone gives others. A reload of the same rotation keeps them.
expect {
	typed = [{ x: 90.0, y: 30.0, z: 20.0 }, { x: 120.0, y: 30.0, z: 0.0 }, { x: 0.0, y: 270.0, z: -180.0 }]
	selected = start.step(select_a).model
	turned = typed.map(|degrees| turn_to(selected, degrees))
	{ now: turned.map(shown_degrees), reloaded: turned.map(|shell| shown_degrees(shell.reload(shell.view().preview.prefab))) } == { now: typed, reloaded: typed }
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
			Group({ group, .. }) => group.name
			NoSelection => "nothing"
		}
		(view.tree.rows.map(|row| row.name), shown)
	}
	["  The Inn ", "   ", ""].map(named) == [(["The Inn", "HouseB"], "The Inn"), (["HouseA", "HouseB"], "HouseA"), (["HouseA", "HouseB"], "HouseA")]
}

## Reloading the Prefab shows its new placements and keeps the selected Group, but not one that is gone.
expect {
	selected = start.step(select_a).model
	newer = { ..village, groups: [house_b, { ..house_a, pos: moved }] }
	{ kept: selected.reload(newer).view().preview, gone: selected.reload({ ..village, groups: [house_b] }).view().properties } == {
		kept: { prefab: newer, selection: Selected(house_a.path), theme: Editor.dark },
		gone: NoSelection,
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

## A new copy of the Prefab keeps the UI theme.
expect write(start, [SetTheme(paper)]).reload({ ..village, groups: [house_b] }).view().preview.theme == paper

write : Shell, List(Editor.Command) -> Shell
write = |shell, commands| shell.step_with({ input: idle, extra: commands }).model

# HouseA is selected and nothing has its stock value, so a write that spills
# into another field shows.
laws_start : Editor.Context
laws_start = {
	prefab: { ..village, groups: [house_a, { ..house_b, pos: moved }] },
	selection: Selected(house_a.path),
	theme: paper,
}

# One setting Command: the value that is there, two others, the Context that
# `second` must give, and the same write to a target that is not there.
Law : {
	name : Str,
	current : Editor.Command,
	first : Editor.Command,
	second : Editor.Command,
	expected : Editor.Context,
	missing : List(Editor.Command),
}

# The values are ones that a clamp, a snap or a normalize would change.
laws : List(Law)
laws = {
	path = house_a.path
	gone = [house_a.path.first() ?? 0, 42]
	with_a = |group| { ..laws_start, prefab: { ..laws_start.prefab, groups: [group, { ..house_b, pos: moved }] } }
	pos = { x: 0.123, y: -7.77, z: 1000.5 }
	rot = { x: 0.3, y: 0.0, z: -2.0, w: 0.7 }
	scale = { x: 0.0, y: -1.5, z: 0.01 }
	[
		{
			name: "Select",
			current: Select(path),
			first: Select(path),
			second: Select(house_b.path),
			expected: { ..laws_start, selection: Selected(house_b.path) },
			missing: [Select(gone)],
		},
		{
			name: "SetName",
			current: SetName(path, house_a.name),
			first: SetName(path, "Inn"),
			second: SetName(path, " \"Old\" Inn "),
			expected: with_a({ ..house_a, name: " \"Old\" Inn " }),
			missing: [SetName(gone, "Inn")],
		},
		{
			name: "SetPosition",
			current: SetPosition(path, house_a.pos),
			first: SetPosition(path, Vec3.one),
			second: SetPosition(path, pos),
			expected: with_a({ ..house_a, pos }),
			missing: [SetPosition(gone, pos)],
		},
		{
			name: "SetRotation",
			current: SetRotation(path, house_a.rot),
			first: SetRotation(path, Quat.identity),
			second: SetRotation(path, rot),
			expected: with_a({ ..house_a, rot }),
			missing: [SetRotation(gone, rot)],
		},
		{
			name: "SetScale",
			current: SetScale(path, house_a.scale),
			first: SetScale(path, Vec3.one),
			second: SetScale(path, scale),
			expected: with_a({ ..house_a, scale }),
			missing: [SetScale(gone, scale)],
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
	]
}

## Every setting Command obeys the lens laws. `expected` is a whole Context, so it also shows that a write stays in its field.
expect {
	shell = write(
		Shell.init({ prefab: laws_start.prefab, theme: laws_start.theme }),
		[Select(house_a.path)],
	)
	after = |from, commands| write(from, commands).view().preview
	broken = laws.join_map(
		|{ name, current, first, second, expected, missing }| [
			{ law: "${name} writes what it read", holds: after(shell, [current]) == laws_start },
			{ law: "${name} reads what it wrote", holds: after(shell, [second]) == expected },
			{ law: "${name} keeps the last write of one step", holds: after(shell, [first, second]) == expected },
			{ law: "${name} keeps the last write of two steps", holds: after(write(shell, [first]), [second]) == expected },
			{ law: "${name} changes nothing without its target", holds: after(shell, missing) == laws_start },
		],
	).keep_if(|{ holds, .. }| !holds).map(|{ law, .. }| law)
	broken == []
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
