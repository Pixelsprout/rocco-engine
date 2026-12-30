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
	\\Checks the camera of the Editor's Scene pane with the village open: it
	\\flies, orbits, pans, zooms and frames HouseB with the pointer and the keys
	\\that the Editor's README gives. Then an edit and its undo leave it there.
	\\
	\\Run it from the repository root on macOS or Linux, after
	\\`roc scripts/build.roc editor`. It writes a screenshot of each view to
	\\<out>, saves nothing in the village and takes about half a minute.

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

# The Collider of HouseB, from prefab/house_b.
house_b = { center: { x: 6.6, y: 1.5, z: 5 }, half: { x: 2, y: 1.5, z: 3 } }

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args.map(OsStr.display)))

check! : List(Str) => Try({}, _)
check! = |args| {
	out = match args {
		[folder] if !folder.starts_with("-") => Village.out_dir!(folder)?
		_ => return Err(Usage(usage))
	}
	log = out.join("editor.log")
	# The Editor runs in its own folder.
	project = Path.absolute!(Path.utf8("examples/village"))?
	launch : Village.Launch
	launch = {
		program: Editor,
		arguments: [project.display(), "prefab/village"],
		log,
		exit_after_frames: 20_000,
		env: [{ name: "ROCCO_STORE", value: out.join("store").display() }],
		run_prefix: Village.env_words!("RUN_PREFIX"),
	}
	game = Village.launch!(launch)?
	match drive!(game, out) {
		Ok({}) => Village.quit!(game)?
		Err(problem) => {
			game.child.kill!() ?? {}
			return Err(problem)
		}
	}
	problems = Village.log_problems(log.read_utf8!()?)
	Village.require(problems.is_empty(), "editor.log has problems: ${Str.join_with(problems.take_first(5), "; ")}")?
	Stdout.line!("scene pane: the camera flies, orbits, pans, zooms and frames HouseB")?
	Ok({})
}

drive! : Village.Game, Path => Try({}, _)
drive! = |game, out| {
	wait_open!(game, 200)?
	shoot! = |name| {
		_ = Village.screenshot!(game, out.join("${name}.png"))?
		Ok({})
	}
	first = camera!(game)?
	shoot!("first")?
	Village.require(is_seen_at(first, { point: village_middle, place: middle }), "The first camera must have the village in the middle: ${Str.inspect(first)}")?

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

	# The filter brings HouseB to the first row of the Tree.
	click!(game, { x: 100, y: 155 })?
	Village.step!(game, { text: "HouseB" })?
	click!(game, { x: 100, y: 188 })?
	move!(game, rest)?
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
	Village.step!(game, { held: ["LeftControl"], tap: ["Z"] })?
	Village.step!(game, { held: ["LeftSuper"], tap: ["Z"] })?
	Village.step!(game, {})?
	Village.require(!texts!(game)?.contains("Unsaved") and camera!(game)? == framed, "An edit and its undo must leave the camera")
}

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

wait_open! : Village.Game, U64 => Try({}, _)
wait_open! = |game, left| {
	texts = texts!(game)?
	if texts.contains("PREFAB/VILLAGE") {
		Village.step!(game, { count: 2 })
	} else if left == 0 {
		Err(CheckFailed("The Editor did not open the village: ${Str.join_with(texts.take_first(20), " | ")}"))
	} else {
		Village.step!(game, { count: 2 })?
		wait_open!(game, left - 1)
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
