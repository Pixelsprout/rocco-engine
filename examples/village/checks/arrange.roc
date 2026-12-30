app [main!] {
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	village: "village/main.roc",
}

import pf.OsStr
import pf.Path
import pf.Stdout
import lib.JsonValue
import village.Hands
import village.Village

usage =
	\\usage: roc examples/village/checks/arrange.roc <out>
	\\
	\\Checks that the Editor places, duplicates and deletes nodes, in a copy of the
	\\village. It duplicates HouseA and moves the copy. In prefab/village_static it
	\\places a barrel and deletes a crate. Each one goes back with Undo, before a
	\\save and after it, and the file is then the same as before. The last save
	\\changes only the new and the deleted lines, and the village plays it with one
	\\more full house.
	\\
	\\It also places a mesh that is not loaded yet, asks for a Prefab that has the
	\\open one in it, and saves a new node whose Group is gone from the file.
	\\
	\\Run it from the repository root on macOS or Linux, after
	\\`roc scripts/build.roc editor` and `roc scripts/build.roc game village`. It
	\\writes the screenshots and the changed Prefab files to <out>, changes
	\\nothing in the village and takes about two minutes.

# Places in the Editor's 1440 by 900 window.
tree_filter = { x: 100, y: 155 }

first_row = { x: 100, y: 188 }

second_row = { x: 100, y: 224 }

asset_filter = { x: 1200, y: 668 }

first_asset = { x: 440, y: 736 }

place_button = { x: 1114, y: 668 }

plus_x = { x: 1183, y: 228 }

# The start of the first line of HouseB in village.json.
house_b = "  {\"id\": \"6b6d749aad72e909\""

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
	files = { village: assets.join("prefabs").join("village.json"), static: assets.join("prefabs").join("village_static.json") }
	in_editor! = |prefab, drive!| Hands.run!({ log: out.join("${prefab}.log"), launch: Hands.editor(project, prefab), drive! })
	in_editor!("village", |game| duplicates!(game, { out, file: files.village }))?
	in_editor!("village_static", |game| places_and_deletes!(game, { out, file: files.static }))?
	play = { program: Game, arguments: ["--hosted-compat"], env: [{ name: "ROCCO_ASSETS", value: assets.display() }] }
	Hands.run!({ log: out.join("play.log"), launch: play, drive!: |game| has_new_house!(game, out) })?
	Hands.run!({ log: out.join("lost.log"), launch: Hands.editor(project, "village"), drive!: |game| loses_its_group!(game, { out, file: files.village }) })?
	Stdout.line!("arrange: a copy of HouseA, a new barrel and a deleted crate go to the file and to the village, and Undo takes each back before a save and after it. A mesh loads before it comes, the open Prefab cannot go into itself, and a new node without its Group goes to the top level")?
	Ok({})
}

Part : { out : Path, file : Path }

duplicates! : Village.Game, Part => Try({}, _)
duplicates! = |game, { out, file }| {
	first = file.read_utf8!()?
	Hands.wait_open!(game, { prefab: "village", left: 200 })?
	find_node!(game, "HouseA")?
	duplicate!(game)?
	shows!(game, "HouseA 2")?
	Hands.undo!(game)?
	is_as_in_file!(game, "one undo of the copy")?

	copy_and_move! = || {
		find_node!(game, "HouseA")?
		duplicate!(game)?
		Hands.press!(game, "W")?
		for _ in 0..<12 {
			Hands.click!(game, plus_x)?
		}
		save!(game)
	}
	copy_and_move!()?
	for _ in 0..<13 {
		Hands.undo!(game)?
	}
	save!(game)?
	Village.require(file.read_utf8!()? == first, "Undo after a save and another save must give the first file back")?

	copy_and_move!()?
	_ = Village.screenshot!(game, out.join("duplicate.png"))?
	lines = changed({ before: first, after: file.read_utf8!()? })
	Village.require(lines.gone == [] and lines.new.len() == 13 and (lines.new.first() ?? "").contains("\"name\": \"HouseA 2\"") and (lines.new.first() ?? "").contains("\"pos\": [6, 0, 0]"), "The file must have only HouseA 2 with its 11 nodes as new lines: ${Str.inspect(lines)}")
}

places_and_deletes! : Village.Game, Part => Try({}, _)
places_and_deletes! = |game, { out, file }| {
	first = file.read_utf8!()?
	Hands.wait_open!(game, { prefab: "village_static", left: 200 })?

	place!(game, "mesh/BirchTree_1")?
	shows!(game, "Loading mesh/BirchTree_1 ...")?
	wait_text!(game, { text: "Unsaved", left: 200 })?
	_ = Village.screenshot!(game, out.join("loaded.png"))?
	Hands.undo!(game)?
	is_as_in_file!(game, "one undo of the tree")?

	place!(game, "prefab/village_static")?
	Village.require(!Hands.texts!(game)?.contains("Unsaved"), "The open Prefab must have no Place button")?
	# The Assets Pane lists this name before prefab/village_static.
	place!(game, "prefab/village")?
	wait_text!(game, { text: "Not placed. village has village_static in it.", left: 400 })?
	_ = Village.screenshot!(game, out.join("refused.png"))?

	arrange! = || {
		place!(game, "mesh/Barrel")?
		wait_text!(game, { text: "Unsaved", left: 200 })?
		find_node!(game, "Crate_Wooden2")?
		Hands.press!(game, "Delete")
	}
	arrange!()?
	Village.require(!(Hands.texts!(game)?).contains("Props/Crate_Wooden2"), "Delete must take the crate out of the Tree")?
	Hands.undo!(game)?
	shows!(game, "Props/Crate_Wooden2")?
	Hands.undo!(game)?
	is_as_in_file!(game, "an undo of the crate and of the barrel")?

	arrange!()?
	save!(game)?
	Hands.undo!(game)?
	Hands.undo!(game)?
	shows!(game, "Unsaved")?
	save!(game)?
	Village.require(ids_of(file.read_utf8!()?)? == ids_of(first)?, "Undo after a save must give each node back with its id and its place in the list")?

	arrange!()?
	save!(game)?
	_ = Village.screenshot!(game, out.join("arranged.png"))?
	saved = ids_of(file.read_utf8!()?)?
	old = ids_of(first)?
	crate = JsonValue.String("fe90ccc5a323d82b")
	Village.require(saved.take_first(old.len() - 1) == old.drop_if(|id| id == crate) and saved.len() == old.len(), "The file must lose the crate and have the barrel at its end")
}

# An agent deletes HouseB while the Editor has a new window in it.
loses_its_group! : Village.Game, Part => Try({}, _)
loses_its_group! = |game, { out, file }| {
	Hands.wait_open!(game, { prefab: "village", left: 200 })?
	# The Tree shows HouseB over its window.
	find_node!(game, "HouseB/Window_Wide_Round12")?
	Hands.click!(game, second_row)?
	duplicate!(game)?
	text = file.read_utf8!()?
	{ before, after } = text.split_first(house_b) ? |_| CheckFailed("village.json has no HouseB")
	{ after: rest, .. } = after.split_first("\n  ]},\n") ? |_| CheckFailed("HouseB has no end")
	file.write_utf8!("${before}${rest}")?
	save!(game)?
	wait_text!(game, { text: "HouseB/Window_Wide_Round12 2 is at the top level, because the file lost its Group.", left: 200 })?
	save!(game)?
	_ = Village.screenshot!(game, out.join("lost-group.png"))?
	saved = JsonValue.parse(file.read_utf8!()?)?
	last = (saved.get("nodes")?).items()?.last()?
	Village.require(last.get("name") == Ok(JsonValue.String("HouseB/Window_Wide_Round12 2")), "The new window must be the last node of the top level: ${Str.inspect(last)}")
}

# The copy has the same parts as HouseA, 6 units to the right.
has_new_house! : Village.Game, Path => Try({}, _)
has_new_house! = |game, out| {
	scene = Village.wait_ready!(game, 128)?.scene
	Village.tell!(game, { port: "view", message: "walk" })?
	Village.step!(game, { count: 2 })?
	_ = Village.screenshot!(game, out.join("play.png"))?
	groups = Village.nodes(scene).keep_oks(|node| node.get("Group"))
	new = groups.drop_if(|group| Village.root_groups.contains(Village.int_at(group, "id") ?? 0))
	parts = |group| {
		children = (group.get("children")?).items()?
		house = Village.prefabs(children).first()?
		pos = (house.get("pose")?).get("pos")?
		Ok({ draws: Village.draws(children).len(), prefabs: Village.prefabs(children).len(), x: Village.number_at(pos, "x")? })
	}
	house_a = parts(Village.group(scene, Village.houses.a)?)?
	match new.map(parts) {
		[Ok(copy)] => Village.require((copy.draws, copy.prefabs) == (house_a.draws, house_a.prefabs) and (copy.x - house_a.x - 6).abs() < 0.001, "The new house must have the parts of HouseA: ${Str.inspect((copy, house_a))}")
		_ => Err(CheckFailed("The village must have one more house and not ${new.len().to_str()}"))
	}
}

find_node! : Village.Game, Str => Try({}, _)
find_node! = |game, name| {
	type_in!(game, { field: tree_filter, text: name })?
	Hands.click!(game, first_row)?
	Hands.move!(game, Hands.rest)
}

place! : Village.Game, Str => Try({}, _)
place! = |game, asset| {
	type_in!(game, { field: asset_filter, text: asset })?
	Hands.click!(game, first_asset)?
	Hands.click!(game, place_button)
}

type_in! : Village.Game, { field : Hands.At, text : Str } => Try({}, _)
type_in! = |game, { field, text: typed }| {
	Hands.click!(game, field)?
	with_command!(game, "A")?
	Village.step!(game, { text: typed })?
	Village.step!(game, {})
}

duplicate! : Village.Game => Try({}, _)
duplicate! = |game| Village.step!(game, { held: ["LeftSuper"], tap: ["D"] })

save! : Village.Game => Try({}, _)
save! = |game| {
	Village.step!(game, { held: ["LeftSuper"], tap: ["S"] })?
	Hands.wait_saved!(game, 200)
}

# One of the two is the shortcut of this system.
with_command! : Village.Game, Str => Try({}, _)
with_command! = |game, key| {
	Village.step!(game, { held: ["LeftControl"], tap: [key] })?
	Village.step!(game, { held: ["LeftSuper"], tap: [key] })
}

shows! : Village.Game, Str => Try({}, _)
shows! = |game, text| Village.require(Hands.texts!(game)?.contains(text), "The Editor must show \"${text}\"")

is_as_in_file! : Village.Game, Str => Try({}, _)
is_as_in_file! = |game, what| Village.require(!Hands.texts!(game)?.contains("Unsaved"), "The Editor must have no edit after ${what}")

wait_text! : Village.Game, { text : Str, left : U64 } => Try({}, _)
wait_text! = |game, { text, left }| if Hands.texts!(game)?.contains(text) {
	Ok({})
} else if left == 0 {
	shows!(game, text)
} else {
	Village.step!(game, {})?
	wait_text!(game, { text, left: left - 1 })
}

ids_of : Str -> Try(List(JsonValue), _)
ids_of = |text| Ok((JsonValue.parse(text)?.get("nodes")?).items()?.keep_oks(|node| node.get("id")))

# The lines between the first and the last lines that two files share.
changed : { before : Str, after : Str } -> { gone : List(Str), new : List(Str) }
changed = |{ before, after }| {
	(old, new) = (before.split_on("\n"), after.split_on("\n"))
	same = |a, b| a.map2(b, |x, y| x == y).find_first_index(|is_same| !is_same) ?? a.len().min(b.len())
	head = same(old, new)
	(old_rest, new_rest) = (old.drop_first(head), new.drop_first(head))
	tail = same(old_rest.rev(), new_rest.rev())
	{ gone: old_rest.drop_last(tail), new: new_rest.drop_last(tail) }
}

expect changed({ before: "a\nb\nc", after: "a\nx\ny\nc" }) == { gone: ["b"], new: ["x", "y"] }
expect changed({ before: "a\nc", after: "a\nb\nc" }) == { gone: [], new: ["b"] }
