package [Editor, Properties, Shell, Tree] { linalg: "../packages/linalg/main.roc" }

import Editor
import Shell
import linalg.Quat
import linalg.Vec3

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
	properties: Group(house_a),
	preview: { prefab: village, selection: Selected(house_a.path) },
}

selected_b : Shell.View
selected_b = {
	tree: { rows, selection: Selected(house_b.path) },
	properties: Group(house_b),
	preview: {
		selection: Selected(house_b.path),
		prefab: { ..village, groups: [{ ..house_a, pos: moved }, house_b] },
	},
}

start : Shell
start = Shell.init(village)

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
		forward: Group({ ..house_a, pos: moved }),
		backward: Group({ ..house_a, pos: Vec3.zero }),
	}
}

## A stale row cannot replace a valid selection, and a first click cannot target a simultaneous edit.
expect {
	input = { tree: [Click(house_a.path), Click([42])], properties: [Position(moved)] }
	view = start.step(input).model.view()
	view.preview == { prefab: village, selection: Selected(house_a.path) }
}

replay : List(Shell.Input) -> List({ view : Shell.View, commands : List(Editor.Command) })
replay = |inputs| {
	var $shell = Shell.init(village)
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
	nested = Shell.init({ ..village, groups: [right, left] })
	selected = nested.step({ ..idle, tree: [Click(left.path)] })
	edited = selected.model.step({ ..idle, properties: [Position(moved)] })
	view = edited.model.view()
	{ properties: view.properties, groups: view.preview.prefab.groups } == {
		properties: Group({ ..left, pos: moved }),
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
		selection: Selected(house_b.path),
		prefab: { ..village, groups: [{ ..house_a, rot: Quat.identity, scale: Vec3.one }, house_b] },
	}
}

## Reloading the Prefab shows its new placements and keeps the selected Group, but not one that is gone.
expect {
	selected = start.step(select_a).model
	newer = { ..village, groups: [house_b, { ..house_a, pos: moved }] }
	{ kept: selected.reload(newer).view().preview, gone: selected.reload({ ..village, groups: [house_b] }).view().properties } == {
		kept: { prefab: newer, selection: Selected(house_a.path) },
		gone: NoSelection,
	}
}
