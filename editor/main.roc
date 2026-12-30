package
	[Assets, Editor, Properties, Shell, Tree]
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
	{ kept: selected.reload(newer).model.view().preview, gone: selected.reload({ ..village, groups: [house_b] }).model.view().properties } == {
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
expect write(start, [SetTheme(paper)]).reload({ ..village, groups: [house_b] }).model.view().preview.theme == paper

## OpenPrefab reaches the app and changes nothing in the Shell. It has no undo.
expect {
	next = start.step(select_a).model.step_with({ input: idle, extra: [OpenPrefab("prefab/inn")], gesture: New })
	(next.commands, next.model.view() == selected_a, next.model.history().undo) == ([OpenPrefab("prefab/inn")], True, Nothing)
}

write : Shell, List(Editor.Command) -> Shell
write = |shell, commands| shell.step_with({ input: idle, extra: commands, gesture: New }).model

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

context_of : Shell -> Editor.Context
context_of = |shell| shell.view().preview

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

# Every setting Command for both Houses, one for a Group that is not there and
# two that change no Prefab. The values repeat, so some of them change nothing.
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
	[SetPosition([42], moved), Select(house_b.path), SetTheme(paper)],
])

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
		[SetScale(a, Vec3.one), SetPosition(a, moved)],
		[SetPosition(a, moved), SetPosition(b, moved)],
		[SetPosition(a, moved), SetName(b, "Inn")],
		[Select(a), SetTheme(paper)],
	]
	names = cases.map(
		|commands| {
			after = write(start, commands)
			(after.history(), after.undo().history())
		},
	)
	expected = ["Rename Inn", "Move HouseA", "Rotate HouseA", "Scale HouseA", "Edit HouseA", "Move 2 Groups", "Edit 2 Groups"].map(
		|name| ({ undo: Edit(name), redo: Nothing }, { undo: Nothing, redo: Edit(if (name == "Rename Inn") "Rename HouseB" else name) }),
	)
	names == expected.append(({ undo: Nothing, redo: Nothing }, { undo: Nothing, redo: Nothing }))
}

## A project's own Mod gets its undo from the Shell. A new edit leaves nothing to redo, and a selection keeps it.
expect {
	moved_a = write(start, [SetPosition(house_a.path, moved)])
	undone = moved_a.undo()
	histories = [undone, write(undone, [Select(house_b.path)]), write(undone, [SetScale(house_a.path, Vec3.one)])].map(Shell.history)
	histories == [{ undo: Nothing, redo: Edit("Move HouseA") }, { undo: Nothing, redo: Edit("Move HouseA") }, { undo: Edit("Scale HouseA"), redo: Nothing }]
}

## An undo and a redo keep the selection and the UI theme.
expect {
	after = write(start, [SetPosition(house_a.path, moved), Select(house_b.path), SetTheme(paper)])
	[after.undo(), after.undo().redo()].map(|shell| (context_of(shell).selection, context_of(shell).theme)) == List.repeat((Selected(house_b.path), paper), 2)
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
	gone = edited.reload({ ..open, groups: open.groups.drop_if(|group| group.path == house_a.path) })
	groups = |shell| context_of(shell).prefab.groups
	actual = {
		kept: kept.dropped,
		dropped: gone.dropped,
		history: gone.model.history(),
		undone: groups(times(gone.model, 2, Shell.undo)),
		redone: groups(gone.model.redo()),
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
	theirs = { ..village, groups: [{ ..house_a, pos: Vec3.one }, house_b] }
	loaded = named.reload(theirs).model
	[loaded.undo(), loaded.undo().redo()].map(|shell| context_of(shell).prefab) == [village, theirs]
}
