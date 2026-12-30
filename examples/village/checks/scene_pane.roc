app [main!] {
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	village: "village/main.roc",
}

import pf.OsStr
import pf.Path
import pf.Stdout
import lib.JsonValue
import village.Village

usage =
	\\usage: roc examples/village/checks/scene_pane.roc <out>
	\\
	\\Checks the Editor's Scene pane with the village open. Clicks select HouseA,
	\\then its Prefab, then nothing. The camera flies, orbits, pans, zooms and
	\\frames HouseB with the pointer and the keys that the Editor's README gives.
	\\Then an edit and its undo leave it there. A click on the mark of a Light
	\\selects it in house_a.
	\\
	\\Last, the Handles move, turn and scale HouseB in a copy of the village, with
	\\and without a snap, and one undo takes each back. The village then plays
	\\the saved copy, and each part of the house must be where the Editor had it.
	\\
	\\Run it from the repository root on macOS or Linux, after
	\\`roc scripts/build.roc editor` and `roc scripts/build.roc game village`. It
	\\writes a screenshot of each view to <out>, saves nothing in the village
	\\and takes about a minute.

Vec : { x : F64, y : F64, z : F64 }

Camera : { eye : Vec, target : Vec, fov_y : F64 }

At : { x : F64, y : F64 }

# One step: the pointer with its buttons, and the keys that are down.
Hand : { at : At, held : List(Str), tap : List(Str), wheel : F64, keys : List(Str) }

# The Scene pane of a 1440 by 900 window goes from (304, 64) to (1420, 624).
middle : At
middle = { x: 862, y: 344 }

# The first camera has this point in the middle of the Pane.
village_middle : Vec
village_middle = { x: 0, y: 1, z: -5 }

# HouseB, whose place is the village's middle. `center` and `half` are the box
# around the meshes of prefab/house_b, from the corners in their .glb files.
house_b = { id: 7740971542203525385, group: 20, center: { x: 6.6, y: 3.358934, z: 5.000106 }, half: { x: 2.756538, y: 3.358934, z: 3.78614 } }

# A wall that the first camera sees, and the ids of HouseA and of the Prefab in it.
house_a = { wall: { x: -6.16, y: 2, z: 5.2 }, id: "[0x9057650765bacd2f]", source: "[0x504f1c630b148974]" }

# From prefab/house_a.
lamp = { pos: { x: -3.28, y: 3.1, z: 2.05 }, id: "[0xbfd11c8ad1ddecbd]" }

# Above the trees, in the first view.
sky : At
sky = { x: 1000, y: 80 }

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args.map(OsStr.display)))

check! : List(Str) => Try({}, _)
check! = |args| {
	out = match args {
		[folder] if !folder.starts_with("-") => Village.out_dir!(folder)?
		_ => return Err(Usage(usage))
	}
	# The Editor and the village run in their own folders.
	project = Path.absolute!(Path.utf8("examples/village"))?
	run!({ log: out.join("village.log"), launch: editor(project, "village"), drive!: |game| drive!(game, out) })?
	run!({ log: out.join("house_a.log"), launch: editor(project, "house_a"), drive!: |game| pick_light!(game, out) })?

	copy = out.join("copy")
	assets = Village.copy_assets!(project.join("assets"), copy)?
	shown = run!({ log: out.join("handles.log"), launch: editor(copy, "village"), drive!: |game| handles!(game, out) })?
	play = { program: Game, arguments: ["--hosted-compat"], env: [{ name: "ROCCO_ASSETS", value: assets.display() }] }
	run!({ log: out.join("play.log"), launch: play, drive!: |game| plays_as_shown!(game, { out, shown }) })?
	Stdout.line!("scene pane: clicks select HouseA, its Prefab, nothing and a Light. The camera flies, orbits, pans, zooms and frames HouseB. The Handles move, turn and scale HouseB, one undo takes each back, and the village shows the saved house where the Editor had it")?
	Ok({})
}

App : { program : [Editor, Game], arguments : List(Str), env : List({ name : Str, value : Str }) }

editor : Path, Str -> App
editor = |project, prefab| { program: Editor, arguments: [project.display(), "prefab/${prefab}"], env: [] }

# Runs one program for one part of the check.
run! : { log : Path, launch : App, drive! : Village.Game => Try(a, _) } => Try(a, _)
run! = |{ log, launch: { program, arguments, env }, drive!: part! }| {
	launch : Village.Launch
	launch = {
		program,
		arguments,
		log,
		exit_after_frames: 20_000,
		env: env.append({ name: "ROCCO_STORE", value: "${log.display()}.store" }),
		run_prefix: Village.env_words!("RUN_PREFIX"),
	}
	game = Village.launch!(launch)?
	answer = match part!(game) {
		Ok(value) => {
			Village.quit!(game)?
			value
		}
		Err(problem) => {
			game.child.kill!() ?? {}
			return Err(problem)
		}
	}
	problems = Village.log_problems(log.read_utf8!()?)
	Village.require(problems.is_empty(), "${log.display()} has problems: ${Str.join_with(problems.take_first(5), "; ")}")?
	Ok(answer)
}

drive! : Village.Game, Path => Try({}, _)
drive! = |game, out| {
	wait_open!(game, { prefab: "village", left: 200 })?
	shoot! = |name| {
		_ = Village.screenshot!(game, out.join("${name}.png"))?
		Ok({})
	}
	first = camera!(game)?
	shoot!("first")?
	Village.require(is_seen_at(first, { point: village_middle, place: middle }), "The first camera must have the village in the middle: ${Str.inspect(first)}")?

	pick_house!(game, first)?
	shoot!("pick")?
	click!(game, sky)?
	Village.require(selected(texts!(game)?) == [], "A click on empty space must select nothing")?

	move!(game, { ..rest, held: ["Right"], tap: ["Right"] })?
	move!(game, { ..rest, held: ["Right"], at: { x: 962, y: 344 } })?
	looked = camera!(game)?
	Village.require(is_near(looked.eye, first.eye) and seen(looked, village_middle).x < 800, "A look must turn the view and leave the eye: ${Str.inspect(looked)}")?
	for _ in 0..<30 {
		move!(game, { ..rest, held: ["Right"], at: { x: 962, y: 344 }, keys: ["W", "D", "E"] })?
	}
	move!(game, { ..rest, at: { x: 962, y: 344 } })?
	flown = camera!(game)?
	way = sub(flown.eye, looked.eye)
	ahead = sub(looked.target, looked.eye)
	Village.require(dot(way, ahead) > 0 and flown.eye.y > looked.eye.y and is_near(sub(flown.target, flown.eye), ahead), "W, D and E must fly the camera with the same direction: ${Str.inspect(flown)}")?
	Village.require(mode_text(texts!(game)?) == "Select", "W and E with the right button must not pick an Edit mode")?
	shoot!("fly")?

	pivot = point_in_middle(flown)
	drag!(game, { button: "Left", keys: ["LeftAlt"], by: { x: 200, y: 60 } })?
	orbited = camera!(game)?
	Village.require(is_seen_at(orbited, { point: pivot, place: middle }) and (distance(orbited.eye, pivot) - distance(flown.eye, pivot)).abs() < 0.01 and distance(orbited.eye, flown.eye) > 10 and orbited.eye.y > flown.eye.y, "Alt and a left drag must orbit the point in the middle: ${Str.inspect(orbited)}")?
	shoot!("orbit")?

	drag!(game, { button: "Middle", keys: [], by: { x: -120, y: 50 } })?
	panned = camera!(game)?
	Village.require(is_seen_at(panned, { point: pivot, place: { x: middle.x - 120, y: middle.y + 50 } }), "A middle drag must take the point under the pointer along: ${Str.inspect(seen(panned, pivot))}")?
	drag!(game, { button: "Left", keys: ["LeftAlt", "LeftShift"], by: { x: 120, y: -50 } })?
	Village.require(is_near(camera!(game)?.eye, orbited.eye), "Shift, Alt and a left drag must pan back")?

	at = { x: 1000, y: 250 }
	move!(game, { ..rest, at })?
	move!(game, { ..rest, at, wheel: 5 })?
	zoomed = camera!(game)?
	ratio = distance(zoomed.eye, zoomed.target) / distance(orbited.eye, orbited.target)
	gone = sub(zoomed.eye, orbited.eye)
	Village.require((ratio - 0.59049).abs() < 0.001 and is_near(along(orbited, at), unit(gone)), "The wheel must go toward the point under the pointer: ${Str.inspect(zoomed)}")?
	shoot!("zoom")?

	Village.require(selected(texts!(game)?) == [], "A drag of the camera must select nothing")?

	select_house_b!(game)?
	Village.require(camera!(game)? == zoomed, "The filter and a selection must leave the camera")?
	press!(game, "F")?
	framed = camera!(game)?
	corners = [-1.0, 1.0].join_map(|x| [-1.0, 1.0].join_map(|y| [-1.0, 1.0].map(|z| { x: house_b.center.x + x * house_b.half.x, y: house_b.center.y + y * house_b.half.y, z: house_b.center.z + z * house_b.half.z })))
	in_pane = |{ x, y }| x > 304 and x < 1420 and y > 64 and y < 624
	Village.require(is_seen_at(framed, { point: house_b.center, place: middle }) and corners.all(|corner| in_pane(seen(framed, corner))), "F must show HouseB in the middle of the Pane: ${Str.inspect(framed)}")?
	shoot!("house-b")?

	press!(game, "W")?
	Village.require(mode_text(texts!(game)?) == "Move", "W with the right button up must pick Move")?
	click!(game, { x: 1183, y: 228 })?
	Village.require(texts!(game)?.contains("Unsaved"), "The step button must move HouseB")?
	undo!(game)?
	Village.require(!texts!(game)?.contains("Unsaved") and camera!(game)? == framed, "An edit and its undo must leave the camera")
}

# HouseA is one click deep and its Prefab two. The first row of the Tree is far
# from both, so they show there only after the Tree scrolls.
pick_house! : Village.Game, Camera => Try({}, _)
pick_house! = |game, camera| {
	wall = seen(camera, house_a.wall)
	is_named = |texts, name| texts.keep_if(|text| text == name).len() == 2
	Village.require(!texts!(game)?.contains("HouseA"), "The row of HouseA must be out of view before the click")?
	click!(game, wall)?
	outer = texts!(game)?
	Village.require(selected(outer) == [house_a.id] and is_named(outer, "HouseA"), "A click on the wall must select HouseA and show its row: ${Str.inspect(selected(outer))}")?
	for _ in 0..<2 {
		click!(game, wall)?
		Village.require(selected(texts!(game)?) == [house_a.source], "Another click there must select the Prefab in HouseA and stop: ${Str.inspect(selected(texts!(game)?))}")?
	}
	Ok({})
}

pick_light! : Village.Game, Path => Try({}, _)
pick_light! = |game, out| {
	wait_open!(game, { prefab: "house_a", left: 200 })?
	click!(game, seen(camera!(game)?, lamp.pos))?
	texts = texts!(game)?
	_ = Village.screenshot!(game, out.join("light.png"))?
	Village.require(selected(texts) == [lamp.id] and texts.contains("Lamp 1"), "A click on the mark of a Light must select it: ${Str.inspect(selected(texts))}")
}

# The filter brings HouseB to the first row of the Tree.
select_house_b! : Village.Game => Try({}, _)
select_house_b! = |game| {
	click!(game, { x: 100, y: 155 })?
	Village.step!(game, { text: "HouseB" })?
	click!(game, { x: 100, y: 188 })?
	move!(game, rest)
}

# Each case drags one Handle of HouseB from a place to another, both from the
# middle of the house, and gives the Pose that the house must get. The house
# starts with its place at the village's middle, no turn and a scale of 1. The
# last two cases stay and go to the file. They give each part of the house.
handles! : Village.Game, Path => Try(List(Part), _)
handles! = |game, out| {
	wait_open!(game, { prefab: "village", left: 200 })?
	select_house_b!(game)?
	press!(game, "F")?
	camera = camera!(game)?
	first = parts!(game)?
	Village.require(first.len() == 24, "HouseB must have 20 Draws and four windows, not ${first.len().to_str()}")?

	# The length of a pixel at the middle of the house, in units.
	pixel = dot(sub(house_b.center, camera.eye), axes(camera).forward) / axes(camera).focal
	arrow = |direction, pixels| scale(direction, pixels * pixel)
	x_axis = { x: 1, y: 0, z: 0 }
	on_ring = |degrees| arrow(turned(yaw(degrees), { x: 0, y: 0, z: 1 }), 80)
	pull = |by| { from: arrow(x_axis, 60), to: add(arrow(x_axis, 60), { x: by, y: 0, z: 0 }) }
	stretch = |by| { from: arrow(x_axis, 85), to: arrow(x_axis, 85 + by) }
	turn = |by| { from: on_ring(25), to: on_ring(25 + by) }
	in_place = |rot, size| { pos: sub(house_b.center, turned(rot, times(house_b.center, size))), rot, scale: size }
	one = { x: 1, y: 1, z: 1 }
	moved = |x| { pos: { x, y: 0, z: 0 }, rot: yaw(0), scale: one }
	snap = ["LeftControl"]
	cases = [
		{ name: "move", key: "W", way: pull(1.7), keys: [], pose: moved(1.7) },
		{ name: "move-snap", key: "W", way: pull(1.7), keys: snap, pose: moved(2) },
		{ name: "turn", key: "E", way: turn(38), keys: [], pose: in_place(yaw(38), one) },
		{ name: "turn-snap", key: "E", way: turn(38), keys: snap, pose: in_place(yaw(45), one) },
		{ name: "scale", key: "R", way: stretch(0.53 * 90), keys: [], pose: in_place(yaw(0), { ..one, x: 1.53 }) },
		{ name: "scale-snap", key: "R", way: stretch(0.53 * 90), keys: snap, pose: in_place(yaw(0), { ..one, x: 1.5 }) },
	]
	for { name, key, way, keys, pose } in cases {
		press!(game, key)?
		pull_handle!(game, { camera, way, keys })?
		_ = Village.screenshot!(game, out.join("handle-${name}.png"))?
		same_parts(parts!(game)?, { wanted: first.map(|part| placed(pose, part)), of: "the ${name} in the Editor" })?
		undo!(game)?
		same_parts(parts!(game)?, { wanted: first, of: "one undo of the ${name}" })?
		Village.require(!texts!(game)?.contains("Unsaved"), "One undo must take the whole ${name} back")?
	}

	eighth = yaw(45)
	along_x = |{ from, to }| { from: turned(eighth, from), to: turned(eighth, to) }
	press!(game, "E")?
	pull_handle!(game, { camera, way: turn(38), keys: snap })?
	press!(game, "R")?
	pull_handle!(game, { camera, way: along_x(stretch(0.53 * 90)), keys: snap })?
	shown = parts!(game)?
	pose = in_place(eighth, { ..one, x: 1.5 })
	same_parts(shown, { wanted: first.map(|part| placed(pose, part)), of: "the turn and the uneven scale in the Editor" })?
	Village.step!(game, { held: ["LeftControl"], tap: ["S"] })?
	wait_saved!(game, 120)?
	_ = Village.screenshot!(game, out.join("handles-saved.png"))?
	Ok(shown)
}

pull_handle! : Village.Game, { camera : Camera, way : { from : Vec, to : Vec }, keys : List(Str) } => Try({}, _)
pull_handle! = |game, { camera, way, keys }| {
	at = |from_center| seen(camera, add(house_b.center, from_center))
	(first, last) = (at(way.from), at(way.to))
	held = { ..rest, held: ["Left"], keys }
	move!(game, { ..rest, at: first })?
	move!(game, { ..rest, at: first, held: ["Left"] })?
	move!(game, { ..held, at: { x: (first.x + last.x) / 2, y: (first.y + last.y) / 2 } })?
	move!(game, { ..held, at: last })?
	move!(game, { ..rest, at: last, keys })?
	move!(game, rest)
}

# One of the two is the shortcut of this system, and the other does nothing.
undo! : Village.Game => Try({}, _)
undo! = |game| {
	Village.step!(game, { held: ["LeftControl"], tap: ["Z"] })?
	Village.step!(game, { held: ["LeftSuper"], tap: ["Z"] })?
	Village.step!(game, {})
}

wait_saved! : Village.Game, U64 => Try({}, _)
wait_saved! = |game, left| {
	texts = texts!(game)?
	if texts.contains("Saved") {
		Ok({})
	} else if left == 0 {
		Err(CheckFailed("The Editor did not save HouseB: ${Str.join_with(texts, " | ")}"))
	} else {
		Village.step!(game, {})?
		wait_saved!(game, left - 1)
	}
}

# The village places prefab/house_b with one Pose and draws the four windows of
# HouseB itself. The host puts the parts of the Prefab in that Pose.
plays_as_shown! : Village.Game, { out : Path, shown : List(Part) } => Try({}, _)
plays_as_shown! = |game, { out, shown }| {
	scene = Village.wait_ready!(game, 128)?.scene
	Village.tell!(game, { port: "view", message: "hero" })?
	Village.step!(game, { count: 2 })?
	_ = Village.screenshot!(game, out.join("handles-played.png"))?

	source = JsonValue.parse(out.join("copy").join("assets").join("prefabs").join("house_b.json").read_utf8!()?)?
	walls = (source.get("nodes")?).items()?.keep_if(|node| node.get("draw").is_ok())
	children = (Village.group(scene, house_b.group)?.get("children")?).items()?
	house = Village.prefabs(children).first()?
	pose = { ..pose_at(house.get("pose")?)?, scale: vec_at(house, "scale")? }
	played = List.join([
		try_map(walls, |wall| Ok(placed(pose, listed(wall)?)))?,
		try_map(Village.draws(children), part_of)?,
	])
	same_parts(played, { wanted: shown, of: "the saved house in the village" })
}

# One mesh in the space of the village.
Part : { pos : Vec, rot : Quat, scale : Vec }

Quat : { x : F64, y : F64, z : F64, w : F64 }

# The parts of the selected HouseB. The Editor replaces each with a Draw in the
# space of the village.
parts! : Village.Game => Try(List(Part), _)
parts! = |game| {
	preview = Village.prefabs(Village.nodes(Village.scene!(game)?)).first()?
	changes = (preview.get("changes")?).items()?.keep_oks(|change| change.get("Replace"))
	in_house = changes.keep_if(|change| (change.get("path").map_ok(|path| path.items() ?? []) ?? []).first() == Ok(JsonValue.Int(house_b.id)))
	try_map(Village.draws(in_house.keep_oks(|change| change.get("node"))), part_of)
}

part_of : JsonValue -> Try(Part, _)
part_of = |draw| Ok({ ..pose_at(draw)?, scale: vec_at(draw, "scale")? })

pose_at : JsonValue -> Try(Part, _)
pose_at = |json| {
	rot = json.get("rot")?
	number = |key| Village.number_at(rot, key)
	Ok({ pos: vec_at(json, "pos")?, rot: { x: number("x")?, y: number("y")?, z: number("z")?, w: number("w")? }, scale: { x: 1, y: 1, z: 1 } })
}

# A node in a Prefab file, which has its values in lists.
listed : JsonValue -> Try(Part, _)
listed = |node| {
	numbers = |key| try_map((node.get(key)?).items()?, |number| JsonValue.number(number).map_err(|_| NotNumber(key)))
	match (numbers("pos")?, numbers("rot")?, numbers("scale")?) {
		([x, y, z], [i, j, k, w], [a, b, c]) => Ok({ pos: { x, y, z }, rot: { x: i, y: j, z: k, w }, scale: { x: a, y: b, z: c } })
		_ => Err(CheckFailed("A node of house_b has no place"))
	}
}

try_map : List(a), (a -> Try(b, e)) -> Try(List(b), e)
try_map = |items, change| items.fold(Ok([]), |done, item| Ok(done?.append(change(item)?)))

# A part of the house after the house gets `pose`. A size along an axis of a turned
# part grows by what the house does to that axis.
placed : Part, Part -> Part
placed = |pose, part| {
	grown = |axis| {
		way = times(turned(part.rot, axis), pose.scale)
		dot(way, way).sqrt()
	}
	{
		pos: add(pose.pos, turned(pose.rot, times(part.pos, pose.scale))),
		rot: after(pose.rot, part.rot),
		scale: times(part.scale, { x: grown({ x: 1, y: 0, z: 0 }), y: grown({ x: 0, y: 1, z: 0 }), z: grown({ x: 0, y: 0, z: 1 }) }),
	}
}

# The two lists can have other orders.
same_parts : List(Part), { wanted : List(Part), of : Str } -> Try({}, _)
same_parts = |actual, { wanted, of }| {
	is_same = |a, b| distance(a.pos, b.pos) < 0.01 and distance(a.scale, b.scale) < 0.01 and (a.rot.x * b.rot.x + a.rot.y * b.rot.y + a.rot.z * b.rot.z + a.rot.w * b.rot.w).abs() > 0.99999
	lost = wanted.drop_if(|part| actual.any(|other| is_same(other, part)))
	Village.require(actual.len() == wanted.len() and lost.is_empty(), "HouseB is not right after ${of}. ${lost.len().to_str()} of ${wanted.len().to_str()} parts are in other places. The first must be at ${Str.inspect(lost.first())} and the house has ${Str.inspect(actual.first())}")
}

yaw : F64 -> Quat
yaw = |degrees| {
	half = degrees * 3.141592653589793 / 360
	{ x: 0, y: half.sin(), z: 0, w: half.cos() }
}

# The turn `b` and then the turn `a`.
after : Quat, Quat -> Quat
after = |a, b| {
	x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
	y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
	z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
	w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
}

turned : Quat, Vec -> Vec
turned = |rot, { x, y, z }| {
	way = after(after(rot, { x, y, z, w: 0 }), { x: -rot.x, y: -rot.y, z: -rot.z, w: rot.w })
	{ x: way.x, y: way.y, z: way.z }
}

times : Vec, Vec -> Vec
times = |a, b| { x: a.x * b.x, y: a.y * b.y, z: a.z * b.z }

# The ids in the Properties card, which has one for the selected node.
selected : List(Str) -> List(Str)
selected = |texts| texts.keep_if(|text| text.starts_with("[0x"))

rest : Hand
rest = { at: middle, held: [], tap: [], wheel: 0, keys: [] }

move! : Village.Game, Hand => Try({}, _)
move! = |game, { at, held, tap, wheel, keys }| {
	names = |list| JsonValue.Array(list.map(|name| JsonValue.String(name)))
	pointer = JsonValue.Object([
		{ key: "x", value: JsonValue.Float(at.x) },
		{ key: "y", value: JsonValue.Float(at.y) },
		{ key: "held", value: names(held) },
		{ key: "tap", value: names(tap) },
		{ key: "wheel", value: JsonValue.Array([JsonValue.Float(0), JsonValue.Float(wheel)]) },
	])
	Village.step!(game, { held: keys, pointer: Pointer(pointer) })
}

# Goes down in the middle of the Pane, moves in two steps and goes up.
drag! : Village.Game, { button : Str, keys : List(Str), by : At } => Try({}, _)
drag! = |game, { button, keys, by }| {
	held = { ..rest, held: [button], keys }
	move!(game, { ..rest, keys })?
	move!(game, held)?
	move!(game, { ..held, at: { x: middle.x + by.x / 2, y: middle.y + by.y / 2 } })?
	move!(game, { ..held, at: { x: middle.x + by.x, y: middle.y + by.y } })?
	move!(game, { ..rest, at: { x: middle.x + by.x, y: middle.y + by.y }, keys })?
	move!(game, rest)
}

# A game sees the Panels under the pointer one step after it moves there.
click! : Village.Game, At => Try({}, _)
click! = |game, at| {
	move!(game, { ..rest, at })?
	move!(game, { ..rest, at, tap: ["Left"] })?
	move!(game, { ..rest, at })
}

press! : Village.Game, Str => Try({}, _)
press! = |game, key| {
	move!(game, rest)?
	move!(game, { ..rest, keys: [key] })?
	move!(game, rest)
}

wait_open! : Village.Game, { prefab : Str, left : U64 } => Try({}, _)
wait_open! = |game, { prefab, left }| {
	texts = texts!(game)?
	if texts.contains("PREFAB/${prefab.with_ascii_uppercased()}") {
		Village.step!(game, { count: 2 })
	} else if left == 0 {
		Err(CheckFailed("The Editor did not open ${prefab}: ${Str.join_with(texts.take_first(20), " | ")}"))
	} else {
		Village.step!(game, { count: 2 })?
		wait_open!(game, { prefab, left: left - 1 })
	}
}

texts! : Village.Game => Try(List(Str), _)
texts! = |game| Ok(strings(Village.scene!(game)?.get("ui")?))

strings : JsonValue -> List(Str)
strings = |value| match value {
	JsonValue.String(text) => [text]
	JsonValue.Array(items) => items.join_map(strings)
	JsonValue.Object(members) => members.join_map(|member| strings(member.value))
	_ => []
}

# Only the Move mode has a step button for the position.
mode_text : List(Str) -> Str
mode_text = |texts| if (texts.contains("+0.5")) "Move" else "Select"

camera! : Village.Game => Try(Camera, _)
camera! = |game| {
	camera = Village.scene!(game)?.get("camera")?
	Ok({ eye: vec_at(camera, "eye")?, target: vec_at(camera, "target")?, fov_y: Village.number_at(camera, "fov_y")? })
}

vec_at : JsonValue, Str -> Try(Vec, _)
vec_at = |value, key| {
	json = value.get(key)?
	Ok({ x: Village.number_at(json, "x")?, y: Village.number_at(json, "y")?, z: Village.number_at(json, "z")? })
}

Axes : { forward : Vec, right : Vec, up : Vec, focal : F64 }

# `focal` is the pixels of one unit at a depth of one unit.
axes : Camera -> Axes
axes = |{ eye, target, fov_y }| {
	forward = unit(sub(target, eye))
	right = unit({ x: -forward.z, y: 0, z: forward.x })
	up = {
		x: right.y * forward.z - right.z * forward.y,
		y: right.z * forward.x - right.x * forward.z,
		z: right.x * forward.y - right.y * forward.x,
	}
	{ forward, right, up, focal: 450 / (fov_y / 2).tan() }
}

# Where a point lands in the window.
seen : Camera, Vec -> At
seen = |camera, point| {
	{ forward, right, up, focal } = axes(camera)
	way = sub(point, camera.eye)
	depth = dot(way, forward)
	{ x: 720 + dot(way, right) * focal / depth, y: 450 - dot(way, up) * focal / depth }
}

# The way from the eye through a window position.
along : Camera, At -> Vec
along = |camera, { x, y }| {
	{ forward, right, up, focal } = axes(camera)
	unit(add(forward, add(scale(right, (x - 720) / focal), scale(up, (450 - y) / focal))))
}

# The point that an orbit goes around, at the depth of the camera's target.
point_in_middle : Camera -> Vec
point_in_middle = |camera| {
	way = along(camera, middle)
	forward = unit(sub(camera.target, camera.eye))
	add(camera.eye, scale(way, distance(camera.eye, camera.target) / dot(way, forward)))
}

is_seen_at : Camera, { point : Vec, place : At } -> Bool
is_seen_at = |camera, { point, place: { x, y } }| {
	at = seen(camera, point)
	(at.x - x).abs() < 0.5 and (at.y - y).abs() < 0.5
}

add : Vec, Vec -> Vec
add = |a, b| { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z }

sub : Vec, Vec -> Vec
sub = |a, b| { x: a.x - b.x, y: a.y - b.y, z: a.z - b.z }

scale : Vec, F64 -> Vec
scale = |{ x, y, z }, by| { x: x * by, y: y * by, z: z * by }

dot : Vec, Vec -> F64
dot = |a, b| a.x * b.x + a.y * b.y + a.z * b.z

distance : Vec, Vec -> F64
distance = |a, b| dot(sub(a, b), sub(a, b)).sqrt()

unit : Vec -> Vec
unit = |vec| scale(vec, 1 / dot(vec, vec).sqrt())

is_near : Vec, Vec -> Bool
is_near = |a, b| distance(a, b) < 0.002

ahead_camera : Camera
ahead_camera = { eye: { x: 0, y: 0, z: 10 }, target: { x: 0, y: 0, z: 0 }, fov_y: 1.5707963267948966 }

## With a lens of 90 degrees, a point 10 units up at a depth of 10 is at the top edge, and the ray through that place goes to it.
expect is_seen_at(ahead_camera, { point: { x: 0, y: 10, z: 0 }, place: { x: 720, y: 0 } }) and is_near(along(ahead_camera, { x: 720, y: 0 }), unit({ x: 0, y: 1, z: -1 }))

## The point in the middle of the Pane is 142 pixels right of the window's middle and 106 above it.
expect {
	{ x, y, z } = point_in_middle(ahead_camera)
	(x - 10 * 142 / 450).abs() < 0.001 and (y - 10 * 106 / 450).abs() < 0.001 and z.abs() < 0.001
}

## A quarter turn to the left sends +z to +x. In a house that is twice as wide, a part with that turn gets longer along its own z.
expect {
	{ x, y, z } = turned(yaw(90), { x: 0, y: 2, z: 1 })
	part = placed({ pos: { x: 1, y: 0, z: 0 }, rot: yaw(0), scale: { x: 2, y: 1, z: 1 } }, { pos: { x: 3, y: 0, z: 0 }, rot: yaw(90), scale: { x: 1, y: 1, z: 1 } })
	is_near({ x, y, z }, { x: 1, y: 2, z: 0 }) and is_near(part.pos, { x: 7, y: 0, z: 0 }) and is_near(part.scale, { x: 1, y: 1, z: 2 })
}
