app [main!] {
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	village: "village/main.roc",
}

import pf.OsStr
import pf.Path
import pf.Stdout
import lib.Driver
import lib.JsonValue
import village.Village

usage =
	\\usage: roc examples/village/checks/saved_edit.roc <out> [--retina-1080]
	\\
	\\Checks that a HouseA placement saved in village.json moves the house in a
	\\separate village run. It makes the same edit two ways, each in its own
	\\copy of the Prefab files: with the Editor and its Save, and as text
	\\with no Editor. Both runs must match. The house with its lanterns, their
	\\lamps and its ivy, its ten windows, its smoke and its Collider must move
	\\together against an unedited run.
	\\
	\\Run it from the repository root on macOS or Linux, after
	\\`roc scripts/build.roc game village` and `roc scripts/build.roc editor`.
	\\The report is <out>/saved-edit.json, beside the screenshots of each run.
	\\The check takes about eight minutes.
	\\The repository's own Prefab files stay as they are.
	\\
	\\  --retina-1080  Ask for 960 by 540 logical pixels on a 2x display.

Options : { out : Str, window : [Hosted, Retina1080] }

Vec : { x : F64, y : F64, z : F64 }

Quat : { x : F64, y : F64, z : F64, w : F64 }

Pose : { pos : Vec, rot : Quat, scale : Vec }

# One walk to the left at a fixed z: what the first ray hits, and where the
# player stops.
Lane : { hit : JsonValue, stop : Vec }

Run : { scene : JsonValue, selected : JsonValue, north : Lane, south : Lane }

# The edit of the Editor README's placement check: +0.5 on X, +15 degrees of
# yaw and +0.125 of scale.
edit : Pose
edit = {
	pos: { x: 0.5, y: 0, z: 0 },
	rot: { x: 0, y: 0.13052621, z: 0, w: 0.9914449 },
	scale: { x: 1.125, y: 1.125, z: 1.125 },
}

edit_fields = "\"pos\": [0.5, 0, 0], \"rot\": [0, 0.13052621, 0, 0.9914449], \"scale\": [1.125, 1.125, 1.125]"

house_group = Village.houses.a

# What prefab/house_a holds on the east wall. The scene reply shows a Prefab Node
# and not its parts, so the check reads these in the file.
fittings : List({ name : Str, kind : Str })
fittings = [
	{ name: "Lantern_Wall2", kind: "draw" },
	{ name: "Lantern_Wall3", kind: "draw" },
	{ name: "Lamp 1", kind: "light" },
	{ name: "Lamp 2", kind: "light" },
	{ name: "Prop_Vine62", kind: "draw" },
	{ name: "Prop_Vine22", kind: "draw" },
]

# The lamps of the other houses, which the game itself puts at the root.
other_lamps = 4

shots = ["square", "hero", "house", "selected"]

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args.map(OsStr.display)))

check! : List(Str) => Try({}, _)
check! = |args| {
	options = parse(args)?
	out = Village.out_dir!(options.out)?
	village_assets = Path.absolute!(Path.utf8("examples/village/assets"))?
	source = village_assets.join("prefabs")
	before = village_text!(source)?

	unedited_assets = copy_assets!(village_assets, out.join("unedited"))?
	editor_assets = copy_assets!(village_assets, out.join("editor"))?
	agent_assets = copy_assets!(village_assets, out.join("agent"))?
	save_in_editor!(out.join("editor"))?
	agent_assets.join("prefabs").join("village.json").write_utf8!(with_edit(before)?)?

	for assets in [editor_assets, agent_assets] {
		only_house_line_changed(before, village_text!(assets.join("prefabs"))?)?
		same_house_source!(source, assets.join("prefabs"))?
	}
	holds_fittings(source.join("house_a.json").read_utf8!()?)?
	Village.require(village_text!(source)? == before, "The check must not change the repository's village.json")?

	unedited = play!({ out: out.join("unedited"), assets: unedited_assets, window: options.window })?
	editor = play!({ out: out.join("editor"), assets: editor_assets, window: options.window })?
	agent = play!({ out: out.join("agent"), assets: agent_assets, window: options.window })?

	Village.require(editor.scene.same_as(agent.scene), "The Editor's save and the text edit must give the same scene")?
	Village.require(editor.selected.same_as(agent.selected), "Both edits must give the same scene after the walks")?
	Village.require(editor.north == agent.north and editor.south == agent.south, "Both edits must stop the same walks")?
	for name in shots {
		file = "${name}.png"
		routes = Driver.png_changed_pixels(out.join("editor").join(file).read_bytes!()?, out.join("agent").join(file).read_bytes!()?)?
		Village.require(routes == 0, "${file} differs between the two edits in ${routes.to_str()} pixels")?
		moved = Driver.png_changed_pixels(out.join("unedited").join(file).read_bytes!()?, out.join("agent").join(file).read_bytes!()?)?
		Village.require(moved > 0, "${file} must show the edit")?
	}
	moved = house_moved(unedited.scene, editor.scene)?
	walls_moved(unedited, editor)?

	report = JsonValue.Object([
		{ key: "edit", value: JsonValue.String(edit_fields) },
		{ key: "same_source_text", value: JsonValue.Bool(village_text!(editor_assets.join("prefabs"))? == village_text!(agent_assets.join("prefabs"))?) },
		{ key: "scene_nodes_moved", value: moved },
		{ key: "unedited", value: lanes_json(unedited) },
		{ key: "editor", value: lanes_json(editor) },
		{ key: "agent", value: lanes_json(agent) },
	])
	Village.write_json!(out.join("saved-edit.json"), report)?
	Stdout.line!(report.to_compact_str())?
	Ok({})
}

# The Prefab files are copies. The other folders are links, since they take
# 700 MB and nothing here writes them.
copy_assets! : Path, Path => Try(Path, _)
copy_assets! = |from, run| {
	if run.exists!()? {
		run.delete_all!()?
	}
	assets = run.join("assets")
	assets.create_all!()?
	for entry in from.list!()? {
		name = entry.filename()?.display()
		if entry.is_dir!()? and name != "prefabs" {
			entry.symlink!(assets.join(name), Directory)?
		}
	}
	from.join("prefabs").copy_dir!(assets.join("prefabs"))?
	Ok(assets)
}

village_text! : Path => Try(Str, _)
village_text! = |prefabs| prefabs.join("village.json").read_utf8!()

same_house_source! : Path, Path => Try({}, _)
same_house_source! = |source, copy| {
	first = source.join("house_a.json").read_bytes!()?
	second = copy.join("house_a.json").read_bytes!()?
	Village.require(first == second, "The edit must leave house_a.json as it was")
}

# Runs the body, and stops the game if the body fails.
with_game! : Village.Launch, (Village.Game => Try(a, _)) => Try(a, _)
with_game! = |launch, body!| {
	game = Village.launch!(launch)?
	result = body!(game)
	match result {
		Ok(value) => {
			Village.quit!(game)?
			Ok(value)
		}
		Err(problem) => {
			game.child.kill!() ?? {}
			Err(problem)
		}
	}
}

# Makes the edit with the pointer, as the Editor's README gives it, and saves
# it. The project is a folder with the copied assets in it.
save_in_editor! : Path => Try({}, _)
save_in_editor! = |project| {
	launch : Village.Launch
	launch = {
		program: Editor,
		arguments: [project.display(), "prefab/village"],
		log: project.join("editor.log"),
		exit_after_frames: 20_000,
		run_prefix: Village.env_words!("RUN_PREFIX"),
	}
	with_game!(
		launch,
		|game| {
			Village.step!(game, { count: 2 })?
			opened = Village.screenshot!(game, project.join("editor-opened.png"))?
			Village.require(opened.logical == { width: 1440, height: 900 }, "The Editor's window must be 1440 by 900: ${Str.inspect(opened.logical)}")?
			# The filter brings HouseA to the first row of the Tree.
			click!(game, { x: 100, y: 155 })?
			Village.step!(game, { text: "HouseA" })?
			for (x, y) in [(100, 188), (342, 136), (1183, 228), (342, 170), (1322, 289), (342, 204), (1322, 350)] {
				click!(game, { x, y })?
			}
			Village.require(ui_texts(Village.scene!(game)?).contains("Unsaved"), "The Editor must show the edit as unsaved")?
			Village.step!(game, { held: ["LeftControl"], tap: ["S"] })?
			wait_saved!(game, 120)?
			_ = Village.screenshot!(game, project.join("editor-saved.png"))?
			Ok({})
		},
	)
}

# A game sees the Panels under the pointer one step after it moves there.
click! : Village.Game, { x : I64, y : I64 } => Try({}, _)
click! = |game, { x, y }| {
	at = [{ key: "x", value: JsonValue.Int(x) }, { key: "y", value: JsonValue.Int(y) }]
	Village.step!(game, { pointer: Pointer(JsonValue.Object(at)) })?
	Village.step!(game, { pointer: Pointer(JsonValue.Object(at.append({ key: "tap", value: JsonValue.Array([JsonValue.String("Left")]) }))) })?
	Village.step!(game, {})
}

wait_saved! : Village.Game, U64 => Try({}, _)
wait_saved! = |game, left| {
	texts = ui_texts(Village.scene!(game)?)
	if texts.contains("Saved") {
		Ok({})
	} else if left == 0 {
		Err(CheckFailed("The Editor did not save: ${Str.join_with(texts, ", ")}"))
	} else {
		Village.step!(game, {})?
		wait_saved!(game, left - 1)
	}
}

ui_texts : JsonValue -> List(Str)
ui_texts = |scene| strings(scene.get("ui") ?? JsonValue.Null)

strings : JsonValue -> List(Str)
strings = |value| match value {
	JsonValue.String(text) => [text]
	JsonValue.Array(items) => items.join_map(strings)
	JsonValue.Object(members) => members.join_map(|member| strings(member.value))
	_ => []
}

# Each run sends the same requests, so two runs of one placement match.
play! : { out : Path, assets : Path, window : [Hosted, Retina1080] } => Try(Run, _)
play! = |{ out, assets, window }| {
	log = out.join("host.log")
	launch : Village.Launch
	launch = {
		log,
		exit_after_frames: 20_000,
		arguments: [if (window == Retina1080) "--retina-1080" else "--hosted-compat"],
		env: [{ name: "ROCCO_ASSETS", value: assets.display() }],
		run_prefix: Village.env_words!("RUN_PREFIX"),
	}
	run = with_game!(
		launch,
		|game| {
			scene = Village.wait_ready!(game, 128)?.scene
			view!(game, "square")?
			_ = Village.screenshot!(game, out.join("square.png"))?
			view!(game, "hero")?
			Village.advance!(game, { steps: 240, held: [] })?
			_ = Village.screenshot!(game, out.join("hero.png"))?

			face_house!(game, 565)?
			_ = Village.screenshot!(game, out.join("house.png"))?
			Village.step!(game, { tap: ["Enter"] })?
			_ = Village.screenshot!(game, out.join("selected.png"))?
			# The field's 22,000 Draws take half a minute to read in each scene.
			Village.tell!(game, { port: "vegetation", message: "field" })?
			Village.step!(game, {})?
			selected = Village.scene!(game)?
			Village.require(Village.group(selected, house_group)?.get("selected") == Ok(JsonValue.Bool(Bool.True)), "Enter must select HouseA from z 1")?

			south = lane!(game, 424)?
			north = lane!(game, 663)?
			Ok({ scene, selected, south, north })
		},
	)?
	problems = Village.log_problems(log.read_utf8!()?)
	Village.require(problems.is_empty(), "host.log has problems: ${Str.join_with(problems.take_first(5), "; ")}")?
	Ok(run)
}

view! : Village.Game, Str => Try({}, _)
view! = |game, name| {
	Village.tell!(game, { port: "view", message: name })?
	Village.step!(game, { count: 2 })
}

# Jogs up the lane for some steps from (0, 17), then turns left to HouseA.
face_house! : Village.Game, U64 => Try({}, _)
face_house! = |game, steps| {
	view!(game, "walk")?
	Village.advance!(game, { steps, held: ["W", "LeftShift"] })?
	Village.step!(game, { mouse: Moved({ dx: -392.6991, dy: 0 }) })
}

lane! : Village.Game, U64 => Try(Lane, _)
lane! = |game, steps| {
	face_house!(game, steps)?
	reply = Driver.send!(game.bridge, Scene)?
	rays = (reply.value.get("results")?.get("rays")?).items()?
	Village.advance!(game, { steps: 600, held: ["W", "LeftShift"] })?
	stop = vec_at(Village.scene!(game)?.get("camera")?, "eye")?
	Ok({ hit: rays.first() ?? JsonValue.Null, stop })
}

# HouseA's saved line with the edit written before its "group" member.
with_edit : Str -> Try(Str, [CheckFailed(Str)])
with_edit = |text| {
	lines = text.split_on("\n")
	Village.require(lines.count_if(is_house_line) == 1, "village.json must have one HouseA Group line")?
	edited = lines.map(|line| if (is_house_line(line)) line.replace_each(", \"group\": {}", ", ${edit_fields}, \"group\": {}") else line)
	Ok(Str.join_with(edited, "\n"))
}

is_house_line : Str -> Bool
is_house_line = |line| line.contains("\"name\": \"HouseA\"")

only_house_line_changed : Str, Str -> Try({}, [CheckFailed(Str)])
only_house_line_changed = |before, after| {
	old = before.split_on("\n")
	new = after.split_on("\n")
	changed = old.map_with_index(|line, i| (line, new.get(i) ?? "")).keep_if(|(first, second)| first != second)
	Village.require(old.len() == new.len() and changed.len() == 1 and changed.all(|(line, _)| is_house_line(line)), "The edit must change only the HouseA line of village.json, not ${changed.len().to_str()} lines")
}

# Requires the lanterns, lamps and ivy of HouseA in the text of house_a.json.
holds_fittings : Str -> Try({}, _)
holds_fittings = |text| {
	nodes = (JsonValue.parse(text)?.get("nodes")?).items()?
	missing = fittings.drop_if(|{ name, kind }| nodes.any(|node| node.get("name") == Ok(JsonValue.String(name)) and node.get(kind).is_ok()))
	Village.require(missing.is_empty(), "house_a.json must hold ${Str.join_with(missing.map(|{ name, .. }| name), ", ")}")
}

# A Change could hide or replace a part of the placed Prefab.
keeps_its_parts : JsonValue -> Try({}, _)
keeps_its_parts = |node| {
	changes = (node.get("Prefab")?.get("changes")?).items()?
	Village.require(changes.is_empty(), "HouseA's Prefab must have no Changes, not ${changes.len().to_str()}")
}

# Requires that the edit moved the nested house, the ten windows and the
# chimney smoke by one transform, and that every other Node stayed the same.
house_moved : JsonValue, JsonValue -> Try(JsonValue, _)
house_moved = |unedited, edited| {
	old = Village.nodes(unedited)
	new = Village.nodes(edited)
	Village.require(old.len() == new.len(), "The edit must keep the count of Nodes")?
	others = |nodes| nodes.drop_if(|node| is_house(node) or is_smoke(node))
	Village.require(JsonValue.Array(others(old)).same_as(JsonValue.Array(others(new))), "The edit must not change a Node outside HouseA")?

	lamps = new.count_if(is_lamp)
	Village.require(lamps == other_lamps, "The root must hold the ${other_lamps.to_str()} lamps of the other houses, not ${lamps.to_str()}")?

	old_children = children_of(Village.group(unedited, house_group)?)
	new_children = children_of(Village.group(edited, house_group)?)
	Village.require(old_children.len() == 11 and new_children.len() == 11, "HouseA must have its Prefab and ten windows")?
	for (first, second) in List.map2(old_children, new_children, |first, second| (first, second)) {
		if first.get("Prefab").is_ok() {
			keeps_its_parts(second)?
		}
		wanted = moved_by_edit(pose_of(first)?)
		actual = pose_of(second)?
		Village.require(is_same_pose(actual, wanted), "A part of HouseA is at ${Str.inspect(actual)}, not ${Str.inspect(wanted)}")?
	}
	smoke = |nodes| nodes.find_first(is_smoke)?.get("Emitter")
	old_smoke = vec_at(smoke(old)?, "pos")?
	new_smoke = vec_at(smoke(new)?, "pos")?
	Village.require(is_near(new_smoke, place(old_smoke)), "The smoke must rise from the moved chimney, not from ${Str.inspect(new_smoke)}")?
	Ok(JsonValue.Object([{ key: "house_prefabs", value: JsonValue.Int(1) }, { key: "fittings", value: JsonValue.Array(fittings.map(|{ name, .. }| JsonValue.String(name))) }, { key: "windows", value: JsonValue.Int(10) }, { key: "smoke_emitters", value: JsonValue.Int(1) }]))
}

is_house : JsonValue -> Bool
is_house = |node| node.get("Group").map_ok(|group| Village.int_at(group, "id") == Ok(house_group)) ?? Bool.False

# The dust Emitters add their light instead.
is_smoke : JsonValue -> Bool
is_smoke = |node| node.get("Emitter").map_ok(|emitter| emitter.get("blend") == Ok(JsonValue.String("Alpha"))) ?? Bool.False

is_lamp : JsonValue -> Bool
is_lamp = |node| match node.get("Light") {
	Ok(light) => light.get("Point").is_ok()
	Err(_) => Bool.False
}

children_of : JsonValue -> List(JsonValue)
children_of = |group| group.get("children").map_ok(|list| list.items() ?? []) ?? []

# The old wall runs from z -2 to 4 at x -4.4. The new one turns 15 degrees
# around the village origin. The walk keeps 0.3 from a wall. So at z 4.987
# only the new wall stops the player, at x -2.978, and at z -1.785 only the
# old one does, at x -4.1. One step is 0.0283 long.
walls_moved : Run, Run -> Try({}, _)
walls_moved = |unedited, edited| {
	stops_at = |lane, wall| lane.stop.x >= wall and lane.stop.x < wall + 0.029
	passes = |lane| lane.stop.x < -16.9
	Village.require(passes(unedited.south) and stops_at(edited.south, -2.978), "The new wall must stop the walk at z 4.987: ${Str.inspect((unedited.south.stop, edited.south.stop))}")?
	Village.require(stops_at(unedited.north, -4.1001) and passes(edited.north), "The walk must pass where the old wall was at z -1.785: ${Str.inspect((unedited.north.stop, edited.north.stop))}")?
	hits_at = |lane, x| match vec_at(lane.hit, "point") {
		Ok(point) => (point.x - x).abs() < 0.001
		Err(_) => Bool.False
	}
	Village.require(hits_at(edited.south, -3.2883) and !hits_at(unedited.south, -3.2883), "The host's Collider must have the new wall at z 4.987")?
	Village.require(hits_at(unedited.north, -4.4) and !hits_at(edited.north, -4.4), "The host's Collider must have left the old wall at z -1.785")
}

lanes_json : Run -> JsonValue
lanes_json = |run| {
	lane = |{ hit, stop }| JsonValue.Object([
		{ key: "ray_point", value: hit.get("point") ?? JsonValue.Null },
		{ key: "walk_stop", value: vec_json(stop) },
	])
	JsonValue.Object([{ key: "z_4.987", value: lane(run.south) }, { key: "z_-1.785", value: lane(run.north) }])
}

vec_json : Vec -> JsonValue
vec_json = |{ x, y, z }| JsonValue.Object([{ key: "x", value: JsonValue.Float(x) }, { key: "y", value: JsonValue.Float(y) }, { key: "z", value: JsonValue.Float(z) }])

# A Prefab Node keeps its position and rotation in "pose". A Draw does not.
pose_of : JsonValue -> Try(Pose, _)
pose_of = |node| match node.get("Prefab") {
	Ok(placed) => {
		pose = placed.get("pose")?
		Ok({ pos: vec_at(pose, "pos")?, rot: quat_at(pose, "rot")?, scale: vec_at(placed, "scale")? })
	}
	Err(_) => {
		draw = node.get("Draw")?
		Ok({ pos: vec_at(draw, "pos")?, rot: quat_at(draw, "rot")?, scale: vec_at(draw, "scale")? })
	}
}

vec_at : JsonValue, Str -> Try(Vec, _)
vec_at = |value, key| {
	json = value.get(key)?
	Ok({ x: Village.number_at(json, "x")?, y: Village.number_at(json, "y")?, z: Village.number_at(json, "z")? })
}

quat_at : JsonValue, Str -> Try(Quat, _)
quat_at = |value, key| {
	json = value.get(key)?
	Ok({ x: Village.number_at(json, "x")?, y: Village.number_at(json, "y")?, z: Village.number_at(json, "z")?, w: Village.number_at(json, "w")? })
}

moved_by_edit : Pose -> Pose
moved_by_edit = |{ pos, rot, scale }| {
	pos: place(pos),
	rot: {
		x: edit.rot.w * rot.x + edit.rot.y * rot.z,
		y: edit.rot.w * rot.y + edit.rot.y * rot.w,
		z: edit.rot.w * rot.z - edit.rot.y * rot.x,
		w: edit.rot.w * rot.w - edit.rot.y * rot.y,
	},
	scale: { x: scale.x * edit.scale.x, y: scale.y * edit.scale.y, z: scale.z * edit.scale.z },
}

# Scales, turns about Y, then moves a point of the village.
place : Vec -> Vec
place = |point| {
	x = point.x * edit.scale.x
	z = point.z * edit.scale.z
	cos = 1 - 2 * edit.rot.y * edit.rot.y
	sin = 2 * edit.rot.y * edit.rot.w
	{ x: x * cos + z * sin + edit.pos.x, y: point.y * edit.scale.y + edit.pos.y, z: z * cos - x * sin + edit.pos.z }
}

# q and -q are the same turn.
is_same_pose : Pose, Pose -> Bool
is_same_pose = |first, second| {
	a = first.rot
	b = second.rot
	dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w
	is_near(first.pos, second.pos) and is_near(first.scale, second.scale) and dot.abs() > 0.99999
}

is_near : Vec, Vec -> Bool
is_near = |a, b| (a.x - b.x).abs() < 0.0001 and (a.y - b.y).abs() < 0.0001 and (a.z - b.z).abs() < 0.0001

parse : List(Str) -> Try(Options, [Usage(Str)])
parse = |args| match args {
	[out] if !out.starts_with("-") => Ok({ out, window: Hosted })
	[out, "--retina-1080"] if !out.starts_with("-") => Ok({ out, window: Retina1080 })
	_ => Err(Usage(usage))
}

## The out folder comes first, and any other order gives the usage.
expect [parse(["/tmp/s"]), parse(["/tmp/s", "--retina-1080"]), parse([]), parse(["--retina-1080"])] == [Ok({ out: "/tmp/s", window: Hosted }), Ok({ out: "/tmp/s", window: Retina1080 }), Err(Usage(usage)), Err(Usage(usage))]

## The Collider's center lands where the Editor's README says.
expect {
	center = place({ x: -6.4, y: 3, z: 1 })
	(center.x + 6.1635).abs() < 0.001 and center.y == 3.375 and (center.z - 2.9502).abs() < 0.001
}

## The text edit goes into the HouseA line alone.
expect {
	line = |name| "  {\"name\": \"${name}\", \"group\": {}, \"children\": ["
	text = Str.join_with([line("HouseA"), line("HouseB")], "\n")
	match with_edit(text) {
		Ok(edited) => only_house_line_changed(text, edited) == Ok({}) and edited.starts_with("  {\"name\": \"HouseA\", \"pos\": [0.5, 0, 0]") and only_house_line_changed(text, text).is_err()
		Err(_) => Bool.False
	}
}

## house_a.json needs each lantern, lamp and ivy node, with its own kind.
expect {
	file = |nodes| "{\"rocco_prefab\": 1, \"nodes\": [${Str.join_with(nodes.map(|{ name, kind }| "{\"name\": \"${name}\", \"${kind}\": {}}"), ", ")}]}"
	unlit = fittings.map(|part| if (part.name == "Lamp 2") { ..part, kind: "marker" } else part)
	(holds_fittings(file(fittings)), holds_fittings(file(unlit)), holds_fittings(file([]))) == (Ok({}), Err(CheckFailed("house_a.json must hold Lamp 2")), Err(CheckFailed("house_a.json must hold Lantern_Wall2, Lantern_Wall3, Lamp 1, Lamp 2, Prop_Vine62, Prop_Vine22")))
}
