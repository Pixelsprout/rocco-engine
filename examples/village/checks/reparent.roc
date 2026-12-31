app [main!] {
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	village: "village/main.roc",
}

import pf.OsStr
import pf.Path
import pf.Stdout
import village.Hands
import village.Village

usage =
	\\usage: roc examples/village/checks/reparent.roc <out>
	\\
	\\Checks New Group and the drag of a row in the Tree, in a copy of
	\\prefab/village_static. It makes a Group, drags two barrels into it, moves the
	\\Group and saves. Undo takes each step back, before a save and after it, and
	\\the file is then the same as before. The village then plays the last save.
	\\
	\\It also drags a barrel to the top level and a row to the end of a long Tree. It
	\\ends a drag with Escape and in the Scene, and drags a turned barrel into a
	\\stretched Group, which the Editor refuses.
	\\
	\\Run it from the repository root on macOS or Linux, after
	\\`roc scripts/build.roc editor` and `roc scripts/build.roc game village`. It
	\\writes the screenshots and the changed Prefab file to <out> and changes
	\\nothing in the village. play.png must show both barrels on the stones of the
	\\lane. They were at its edge, beside the fence.

# Places in the Editor's 1440 by 900 window. New Group is the first item of the menu
# while there is no edit and no selection.
prefab_menu = { x: 201, y: 21 }

new_group = { x: 210, y: 54 }

name_field = { x: 1240, y: 110 }

scale_x = { x: 1175, y: 314 }

# The row of the Group while a drag shows the end of the whole Tree.
group_at_end = { x: 100, y: 750 }

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args.map(OsStr.display)))

check! : List(Str) => Try({}, _)
check! = |args| {
	out = match args {
		[folder] if !folder.starts_with("-") => Village.out_dir!(folder)?
		_ => return Err(Usage(usage))
	}
	project = out.join("copy")
	assets = Village.copy_assets!(Path.absolute!(Path.utf8("examples/village/assets"))?, project)?
	file = assets.join("prefabs").join("village_static.json")
	Hands.run!({ log: out.join("groups.log"), launch: Hands.editor(project, "village_static"), drive!: |game| groups_barrels!(game, { out, file }) })?
	Hands.run!({ log: out.join("drags.log"), launch: Hands.editor(project, "village_static"), drive!: |game| ends_drags!(game, out) })?
	Hands.knows_each_path!(out.join("groups.log"))?
	Hands.knows_each_path!(out.join("drags.log"))?
	play = { program: Game, arguments: ["--hosted-compat"], env: [{ name: "ROCCO_ASSETS", value: assets.display() }] }
	Hands.run!({ log: out.join("play.log"), launch: play, drive!: |game| shows_barrels!(game, out) })?
	Stdout.line!("reparent: a new Group takes two barrels and moves them, in the file and in the village. Undo takes each step back before a save and after it. A drag goes to the top level and to the end of a long Tree, and Escape, a drop in the Scene and a slant change nothing")?
	Ok({})
}

Part : { out : Path, file : Path }

groups_barrels! : Village.Game, Part => Try({}, _)
groups_barrels! = |game, { out, file }| {
	first = file.read_utf8!()?
	Hands.wait_open!(game, { prefab: "village_static", left: 200 })?

	group! = || {
		Hands.click!(game, prefab_menu)?
		Hands.click!(game, new_group)?
		Hands.type_in!(game, { field: name_field, text: "Barrels" })?
		Hands.press!(game, "Enter")?
		Hands.type_in!(game, { field: Hands.tree_filter, text: "barrel" })?
		# The rows are Barrel_Apples2, Barrel2, Barrel3, Barrel4 and the Group.
		drag!(game, { from: Hands.row(1), to: Hands.row(4), end: Release })?
		drag!(game, { from: Hands.row(1), to: Hands.row(3), end: Hold })?
		_ = Village.screenshot!(game, out.join("drag.png"))?
		drop!(game, Hands.row(3))?
		is_selected!(game, "de1e91b48a89dfa9")?
		Hands.click!(game, Hands.row(2))?
		Hands.press!(game, "W")?
		for _ in 0..<4 {
			Hands.click!(game, Hands.plus_x)?
		}
		Ok({})
	}
	# Four steps of the Group, two barrels, the name and the Group.
	undo_all! = || {
		for _ in 0..<4 {
			Hands.undo!(game)?
		}
		# The barrel stays selected when it leaves the Group.
		Hands.click!(game, Hands.row(4))?
		Hands.undo!(game)?
		is_selected!(game, "de1e91b48a89dfa9")?
		for _ in 0..<3 {
			Hands.undo!(game)?
		}
		Ok({})
	}
	group!()?
	undo_all!()?
	Hands.is_as_in_file!(game, "an undo of all")?

	# The Tree and its filter are as before, and the filter hides no node from the menu.
	group!()?
	Hands.save!(game)?
	undo_all!()?
	Hands.shows!(game, "Unsaved")?
	Hands.save!(game)?
	Village.require(file.read_utf8!()? == first, "Undo after a save and another save must give the first file back")?

	group!()?
	Hands.save!(game)?
	_ = Village.screenshot!(game, out.join("grouped.png"))?
	is_grouped({ before: first, after: file.read_utf8!()? })
}

# The Group comes after the other nodes, and each barrel keeps its own line.
is_grouped : { before : Str, after : Str } -> Try({}, _)
is_grouped = |{ before, after }| {
	lines = |text| text.trim().split_on("\n").map(|line| line.trim().drop_suffix(","))
	(old, new) = (lines(before), lines(after))
	barrels = old.keep_if(|line| line.contains("d04fe1cdabc8b08a") or line.contains("de1e91b48a89dfa9"))
	others = old.drop_if(|line| barrels.contains(line))
	group = new.get(others.len() - 1) ?? ""
	Village.require(
		barrels.len() == 2 and new == List.join([others.drop_last(1), [group], barrels, ["]}", "]}"]]) and group.ends_with("\"name\": \"Barrels\", \"pos\": [2, 0, 0], \"group\": {}, \"children\": ["),
		"The file must have the two barrels, with their old lines, in a new Group at x 2, and not ${group}",
	)
}

ends_drags! : Village.Game, Path => Try({}, _)
ends_drags! = |game, out| {
	Hands.wait_open!(game, { prefab: "village_static", left: 200 })?
	Hands.type_in!(game, { field: Hands.tree_filter, text: "barrel" })?
	# The rows are Barrel_Apples2, Barrel4, the Group and its two barrels.
	(barrel, below) = (Hands.row(3), Hands.row(5))
	drag!(game, { from: barrel, to: below, end: Hold })?
	hold!(game, { at: below, keys: ["Escape"] })?
	drop!(game, below)?
	drag!(game, { from: barrel, to: Hands.middle, end: Release })?
	Hands.is_as_in_file!(game, "Escape and a drop in the Scene")?
	drag!(game, { from: barrel, to: below, end: Release })?
	is_selected!(game, "d04fe1cdabc8b08a")?
	Hands.shows!(game, "Unsaved")?
	Hands.undo!(game)?
	is_selected!(game, "d04fe1cdabc8b08a")?
	Hands.is_as_in_file!(game, "one undo of the barrel at the top level")?

	Hands.click!(game, Hands.row(2))?
	Hands.type_in!(game, { field: scale_x, text: "3" })?
	Hands.press!(game, "Enter")?
	drag!(game, { from: Hands.row(0), to: Hands.row(2), end: Release })?
	Hands.shows!(game, "Not moved. Props/Barrel_Apples2 is turned and Barrels is stretched, so Props/Barrel_Apples2 would slant.")?
	_ = Village.screenshot!(game, out.join("slant.png"))?
	Hands.undo!(game)?
	Hands.is_as_in_file!(game, "one undo of the scale")?

	# With no filter the Tree is longer than its Pane, and End goes to its end.
	Hands.click!(game, Hands.tree_filter)?
	Hands.press!(game, "Escape")?
	drag!(game, { from: Hands.row(1), to: Hands.row(4), end: Hold })?
	hold!(game, { at: Hands.row(4), keys: ["End"] })?
	hold!(game, { at: group_at_end, keys: [] })?
	hold!(game, { at: group_at_end, keys: [] })?
	_ = Village.screenshot!(game, out.join("long-tree.png"))?
	drop!(game, group_at_end)?
	Hands.shows!(game, "Unsaved")?
	Hands.undo!(game)?
	Hands.is_as_in_file!(game, "one undo of the row from the start of the Tree")
}

# It flies from the end of the lane to the front of HouseA, where no barrel hides the
# other one.
shows_barrels! : Village.Game, Path => Try({}, _)
shows_barrels! = |game, out| {
	_ = Village.wait_ready!(game, 128)?
	for view in ["walk", "free"] {
		Village.tell!(game, { port: "view", message: view })?
		Village.step!(game, {})?
	}
	Village.step!(game, { count: 22, held: ["D"] })?
	Village.step!(game, { count: 164, held: ["W"] })?
	Village.step!(game, { mouse: Moved({ dx: -200, dy: 60 }) })?
	Village.step!(game, {})?
	_ = Village.screenshot!(game, out.join("play.png"))?
	Ok({})
}

# Takes the row at `from` to `to`.
drag! : Village.Game, { from : Hands.At, to : Hands.At, end : [Hold, Release] } => Try({}, _)
drag! = |game, { from, to, end }| {
	Hands.move!(game, { ..Hands.rest, at: from })?
	hold!(game, { at: from, keys: [] })?
	hold!(game, { at: { ..from, y: from.y + 10 }, keys: [] })?
	hold!(game, { at: to, keys: [] })?
	hold!(game, { at: to, keys: [] })?
	if (end == Release) drop!(game, to) else Ok({})
}

hold! : Village.Game, { at : Hands.At, keys : List(Str) } => Try({}, _)
hold! = |game, { at, keys }| Hands.move!(game, { ..Hands.rest, at, held: ["Left"], keys })

drop! : Village.Game, Hands.At => Try({}, _)
drop! = |game, at| {
	Hands.move!(game, { ..Hands.rest, at })?
	Hands.move!(game, { ..Hands.rest, at })
}

is_selected! : Village.Game, Str => Try({}, _)
is_selected! = |game, id| {
	shown = Hands.selected(Hands.texts!(game)?)
	Village.require(shown == ["[0x${id}]"], "The selection must be ${id} and not ${Str.inspect(shown)}")
}
