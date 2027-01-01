app [main!] {
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	village: "village/main.roc",
}

import pf.OsStr
import pf.Path
import pf.Stdout
import lib.Driver
import village.Hands
import village.Village

usage =
	\\usage: roc examples/village/checks/edit_fields.roc <out>
	\\
	\\Checks that the Editor changes a Light, a Collider and a game property, in a
	\\copy of the village. In prefab/house_a it makes Lamp 1 blue with twice the
	\\range, and the wall one metre thicker on each side. In prefab/village it
	\\changes the canopy_radius of mesh/CommonTree_1. Undo takes each edit back.
	\\Each save must change only the lines of those nodes.
	\\
	\\The village plays an unedited copy, the one with the lamp and the wall, and the
	\\one with the property too. The lamp must change the picture of the house, the
	\\wall must stop a walk one metre earlier, and the property must change the trees
	\\in the picture.
	\\
	\\Run it from the repository root on macOS or Linux, after
	\\`roc scripts/build.roc editor` and `roc scripts/build.roc game village`. It
	\\writes the screenshots and the changed Prefab files to <out> and changes
	\\nothing in the village.

name_field = { x: 1240, y: 110 }

# The fields of the Pose come first in Tab order.
pose_fields = 6

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args.map(OsStr.display)))

check! : List(Str) => Try({}, _)
check! = |args| {
	out = match args {
		[folder] if !folder.starts_with("-") => Village.out_dir!(folder)?
		_ => return Err(Usage(usage))
	}
	village_assets = Path.absolute!(Path.utf8("examples/village/assets"))?
	unedited = Village.copy_assets!(village_assets, out.join("unedited"))?
	edited = Village.copy_assets!(village_assets, out.join("edited"))?
	file = |assets, name| assets.join("prefabs").join("${name}.json")
	edit! = |prefab, drive!| Hands.run!({ log: out.join("${prefab}.log"), launch: Hands.editor(out.join("edited"), prefab), drive! })

	edit!("house_a", |game| edits_house!(game, out))?
	require_only_changes!(
		{ before: file(unedited, "house_a"), after: file(edited, "house_a") },
		[
			{ from: "\"box\": [3.0000000000000027, 3.0, 2.0000000000000018]", to: "\"box\": [3.0000000000000027, 3.0, 3]" },
			{ from: "\"color\": [2.2, 0.8648709, 0.2343863], \"range\": 6.0", to: "\"color\": [0.25, 0.8648709, 4], \"range\": 12" },
		],
	)?
	old = play!({ out, name: "unedited", assets: unedited })?
	house = play!({ out, name: "house", assets: edited })?

	edit!("village", |game| edits_tree!(game, out))?
	require_only_changes!({ before: file(unedited, "village"), after: file(edited, "village") }, [{ from: "\"canopy_radius\", \"f32\": 2.2888569831848145", to: "\"canopy_radius\", \"f32\": 0.5" }])?
	_ = play!({ out, name: "trees", assets: edited })?

	count_changed_pixels! = |first, second| Ok(Driver.png_changed_pixels(out.join("${first}.png").read_bytes!()?, out.join("${second}.png").read_bytes!()?)?)
	lit = count_changed_pixels!("unedited", "house")?
	Village.require(lit > 1000, "The lamp must change the picture of the house, and not ${lit.to_str()} pixels")?
	shaded = count_changed_pixels!("house", "trees")?
	Village.require(shaded > 100, "The property must change the trees in the picture, and not ${shaded.to_str()} pixels")?
	nearer = house - old
	Village.require((nearer - 1.0).abs() < 0.03, "The wall must stop the walk one metre earlier and not ${nearer.to_str()}")?
	Stdout.line!("edit_fields: a saved lamp changes ${lit.to_str()} pixels, a saved wall stops the walk ${nearer.to_str()} m earlier, and a saved property changes ${shaded.to_str()} pixels")?
	Ok({})
}

edits_house! : Village.Game, Path => Try({}, _)
edits_house! = |game, out| {
	Hands.wait_open!(game, { prefab: "house_a", left: 200 })?
	Hands.find_node!(game, "Lamp 1")?
	set_value!(game, { place: pose_fields + 3, text: "12" })?
	_ = Village.screenshot!(game, out.join("lamp.png"))?
	Hands.undo!(game)?
	Hands.is_as_in_file!(game, "an undo of the range")?
	set_value!(game, { place: pose_fields + 3, text: "12" })?
	set_value!(game, { place: pose_fields, text: "0.25" })?
	set_value!(game, { place: pose_fields + 2, text: "4" })?
	Hands.find_node!(game, "Collider 10")?
	# The card has the whole size, which is 6 by 6 by 4.
	set_value!(game, { place: pose_fields + 2, text: "6" })?
	_ = Village.screenshot!(game, out.join("wall.png"))?
	Hands.save!(game)
}

edits_tree! : Village.Game, Path => Try({}, _)
edits_tree! = |game, out| {
	Hands.wait_open!(game, { prefab: "village", left: 200 })?
	Hands.find_node!(game, "mesh/CommonTree_1")?
	# After the mesh, the kind, the leaves and the three fields of the middle.
	set_value!(game, { place: pose_fields + 6, text: "0.5" })?
	_ = Village.screenshot!(game, out.join("tree.png"))?
	Hands.undo!(game)?
	Hands.is_as_in_file!(game, "an undo of the property")?
	set_value!(game, { place: pose_fields + 6, text: "0.5" })?
	Hands.save!(game)
}

# Goes from the name to a field of the card with Tab, which scrolls the card, and types there.
set_value! : Village.Game, { place : U64, text : Str } => Try({}, _)
set_value! = |game, { place, text }| {
	Hands.click!(game, name_field)?
	for _ in 0..<(place + 1) {
		Hands.press!(game, "Tab")?
	}
	Village.step!(game, { text: text })?
	Hands.press!(game, "Enter")?
	Hands.shows!(game, "Unsaved")
}

# Each pair is in one line, and the other parts of that line and all other lines stay.
require_only_changes! : { before : Path, after : Path }, List({ from : Str, to : Str }) => Try({}, _)
require_only_changes! = |{ before, after }, pairs| {
	{ gone, new } = Hands.changed({ before: before.read_utf8!()?, after: after.read_utf8!()? })
	wanted = gone.map2(pairs, |line, { from, to }| line.replace_each(from, to))
	is_right = gone.len() == pairs.len() and new == wanted and !gone.map2(new, |a, b| a == b).any(|is_same| is_same)
	Village.require(is_right, "${after.display()} must change only these parts: ${Str.inspect(pairs)}, and not ${Str.join_with(new.take_first(3), " ")}")
}

# Takes a picture of the house, and gives the x where a walk to its wall stops.
play! : { out : Path, name : Str, assets : Path } => Try(F64, _)
play! = |{ out, name, assets }| {
	# The field's 22,000 Draws take half a minute to read in each scene.
	launch = { program: Game, arguments: ["--hosted-compat", "--density=0"], env: [{ name: "ROCCO_ASSETS", value: assets.display() }] }
	Hands.run!({
		log: out.join("play-${name}.log"),
		launch,
		drive!: |game| {
			_ = Village.wait_ready!(game, 128)?
			face_house!(game, 565)?
			_ = Village.screenshot!(game, out.join("${name}.png"))?
			face_house!(game, 663)?
			Village.advance!(game, { steps: 600, held: ["W", "LeftShift"] })?
			stop = Village.vec_at(Village.scene!(game)?.get("camera")?, "eye")?
			Ok(stop.x)
		},
	})
}

# Jogs up the lane for some steps from (0, 17), then turns left to HouseA.
face_house! : Village.Game, U64 => Try({}, _)
face_house! = |game, steps| {
	Village.tell!(game, { port: "view", message: "walk" })?
	Village.step!(game, { count: 2 })?
	Village.advance!(game, { steps, held: ["W", "LeftShift"] })?
	Village.step!(game, { mouse: Moved({ dx: -392.6991, dy: 0 }) })
}
