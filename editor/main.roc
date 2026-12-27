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
	pos: { x: -8.0, y: 1.0, z: 3.0 },
	rot: { x: 0.0, y: 1.0, z: 0.0, w: 0.0 },
	scale: { x: 2.0, y: 2.0, z: 2.0 },
}

house_b : Editor.Group
house_b = {
	path: [0x6b6d749aad72e909],
	name: "HouseB",
	pos: { x: 8.0, y: 0.0, z: 7.0 },
	rot: Quat.identity,
	scale: Vec3.one,
}

village : Editor.Prefab
village = { name: "prefab/village", groups: [house_a, house_b] }

moved : Vec3.Vec3
moved = { x: -3.0, y: 4.0, z: 9.0 }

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

## The first view after selecting HouseA shows its full local transform.
expect {
	start = Shell.init(village)
	start.view().properties == NoSelection and start.step(select_a).model.view() == selected_a
}

## Both Mods step with HouseA. Only HouseA moves, even though Tree selects HouseB first.
expect {
	change = Shell.init(village).step(select_a).model.step(switch_and_move)
	{ observed: change.observed, commands: change.commands, view: change.model.view() } == {
		observed: { tree: Selected(house_a.path), properties: Selected(house_a.path) },
		commands: [Select(house_b.path), SetPosition(house_a.path, moved)],
		view: selected_b,
	}
}

## An idle step observes HouseB in both Mods and issues no more Commands.
expect {
	change = Shell.init(village).step(select_a).model.step(switch_and_move)
	next = change.model.step(idle)
	{ observed: next.observed, commands: next.commands, view: next.model.view() } == {
		observed: { tree: Selected(house_b.path), properties: Selected(house_b.path) },
		commands: [],
		view: selected_b,
	}
}

## Two position writes in one step take effect in list order. The last one wins.
expect {
	start = Shell.init(village).step(select_a).model
	forward = start.step({ ..idle, properties: [Position(Vec3.zero), Position(moved)] })
	backward = start.step({ ..idle, properties: [Position(moved), Position(Vec3.zero)] })
	{ forward: forward.model.view().properties, backward: backward.model.view().properties } == {
		forward: Group({ ..house_a, pos: moved }),
		backward: Group({ ..house_a, pos: Vec3.zero }),
	}
}

## A stale row cannot replace a valid selection, and a first click cannot target a simultaneous edit.
expect {
	input = { tree: [Click(house_a.path), Click([42])], properties: [Position(moved)] }
	view = Shell.init(village).step(input).model.view()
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
	inputs = [select_a, switch_and_move, idle]
	expected = [
		{ view: selected_a, commands: [Select(house_a.path)] },
		{ view: selected_b, commands: [Select(house_b.path), SetPosition(house_a.path, moved)] },
		{ view: selected_b, commands: [] },
	]
	[replay(inputs), replay(inputs)] == [expected, expected]
}
