app [main!] {
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	village: "village/main.roc",
}

import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stdout
import lib.JsonValue
import lib.Text
import village.Village

usage =
	\\usage: roc examples/village/checks/capture.roc <out> [--movie] [--retina-1080]
	\\
	\\Checks source Draw loading, both initial house collisions, Group
	\\selection, mouse look and the free camera, then records 150 camera poses
	\\along the source tour. The report is <out>/observations.json, with the
	\\SHA-256 of the route's JSON. Run it from the repository root after
	\\`roc scripts/build.roc game village`.
	\\
	\\  --movie        Capture each route pose and make <out>/route.mp4 with ffmpeg.
	\\  --retina-1080  Ask for 960 by 540 logical pixels on a 2x display.

Options : { out : Str, movie : [NoMovie, Movie], window : [Default, Retina1080] }

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args.map(OsStr.display)))

check! : List(Str) => Try({}, _)
check! = |args| {
	options = parse(args)?
	out = Village.out_dir!(options.out)?
	game = Village.launch!({
		log: out.join("host.log"),
		exit_after_frames: 20_000,
		arguments: if (options.window == Retina1080) ["--retina-1080"] else [],
		run_prefix: Village.env_words!("RUN_PREFIX"),
	})?
	Village.require(Village.is_loading(Village.scene!(game)?), "Startup must show loading feedback")?
	_ = Village.screenshot!(game, out.join("loading.png"))?
	ready = Village.wait_ready!(game, 128)?
	placed = Village.draws(Village.nodes(ready.scene))
	Village.require(placed.count_if(Village.is_source) == Village.source_placements and Village.prefabs(Village.nodes(ready.scene)).len() == 5 and placed.all(|draw| Village.int_at(draw, "mesh") ?? 0 != 0), "All source assets must load")?
	var $views = []
	for name in ["hero", "square", "walk"] {
		view!(game, name)?
		$views = $views.append({ key: name, value: camera!(game)? })
		shot = Village.screenshot!(game, out.join("${name}.png"))?
		Village.require(shot.physical == { width: 1920, height: 1080 }, "${name} has ${Str.inspect(shot.physical)} physical pixels")?
	}

	view!(game, "walk")?
	Village.advance!(game, { steps: 424, held: ["W", "LeftShift"] })?
	Village.advance!(game, { steps: 600, held: ["D", "LeftShift"] })?
	collision_b = eye!(game)?
	Village.require(is_between(collision_b.x, { low: 4.2, high: 4.3 }) and is_near(collision_b.z, 5), "House B must stop the walk at x 4.2 to 4.3, z 5: ${Str.inspect(collision_b)}")?
	Village.step!(game, { mouse: Moved({ dx: 392.6991, dy: 0 }) })?
	Village.step!(game, { tap: ["Enter"] })?
	house = Village.group(Village.scene!(game)?, Village.houses.b)?
	Village.require(house.get("selected") == Ok(JsonValue.Bool(Bool.True)), "The selected house must retain Group ancestry")?

	view!(game, "walk")?
	Village.advance!(game, { steps: 565, held: ["W", "LeftShift"] })?
	Village.advance!(game, { steps: 600, held: ["A", "LeftShift"] })?
	collision_a = eye!(game)?
	Village.require(is_between(collision_a.x, { low: -4.1, high: -4.0 }) and is_near(collision_a.z, 1), "House A must stop the walk at x -4.1 to -4.0, z 1: ${Str.inspect(collision_a)}")?

	view!(game, "free")?
	before = eye!(game)?
	Village.advance!(game, { steps: 120, held: ["Space"] })?
	free_camera = camera!(game)?
	after = eye!(game)?
	Village.require(after.y > before.y + 5.9, "The free camera must rise with Space")?

	view!(game, "walk")?
	Village.step!(game, { mouse: Moved({ dx: 100, dy: -50 }) })?
	look = camera!(game)?
	look_eye = point(look, "eye")?
	look_target = point(look, "target")?
	Village.require(look_target.x > look_eye.x and look_target.y > look_eye.y, "The mouse must turn the walk camera right and up")?

	view!(game, "tour")?
	frames = out.join("route")
	Path.create_all!(frames)?
	var $route = []
	for frame in (0.U64).until(150) {
		$route = $route.append(camera!(game)?)
		if options.movie == Movie {
			_ = Village.screenshot!(game, frames.join("${frame_name(frame)}.png"))?
		}
		Village.step!(game, { count: 24 })?
	}
	Village.quit!(game)?
	route = JsonValue.Array($route)
	route_sha256 = route_hash(route)
	observations = JsonValue.Object(
		List.join([
			[
				{ key: "ready_step", value: JsonValue.Int(ready.ready_step.to_i64_wrap()) },
				{ key: "draw_count", value: JsonValue.Int(placed.len().to_i64_wrap()) },
			],
			$views,
			[
				{ key: "collision_b", value: collision_b.json },
				{ key: "selected_group", value: JsonValue.Int(Village.houses.b) },
				{ key: "collision_a", value: collision_a.json },
				{ key: "free_camera", value: free_camera.get("eye") ?? JsonValue.Null },
				{ key: "mouse_look", value: look },
				{ key: "route", value: route },
				{ key: "route_sha256", value: JsonValue.String(route_sha256) },
			],
		]),
	)
	Village.write_json!(out.join("observations.json"), observations)?
	if options.movie == Movie {
		Cmd.new("ffmpeg")
			.args(["-y", "-framerate", "5", "-i", frames.join("%04d.png").display(), "-c:v", "libx264", "-pix_fmt", "yuv420p", out.join("route.mp4").display()].map(OsStr.from_str))
			.stdout(Null)
			.stderr(Null)
			.call!()?
	}
	summary = JsonValue.Object([{ key: "evidence", value: JsonValue.String(out.display()) }, { key: "route_sha256", value: JsonValue.String(route_sha256) }])
	Stdout.line!(summary.to_compact_str())?
	Ok({})
}

Point : { x : F64, y : F64, z : F64, json : JsonValue }

# Sets a view and steps twice so the camera takes it.
view! : Village.Game, Str => Try({}, _)
view! = |game, name| {
	Village.tell!(game, { port: "view", message: name })?
	Village.step!(game, { count: 2 })
}

camera! : Village.Game => Try(JsonValue, _)
camera! = |game| Ok(Village.scene!(game)?.get("camera") ?? JsonValue.Null)

eye! : Village.Game => Try(Point, _)
eye! = |game| point(camera!(game)?, "eye")

point : JsonValue, Str -> Try(Point, [NoPoint(Str)])
point = |camera, key| {
	json = camera.get(key) ? |_| NoPoint(key)
	coordinate = |axis| Village.number_at(json, axis).map_err(|_| NoPoint(key))
	Ok({ x: coordinate("x")?, y: coordinate("y")?, z: coordinate("z")?, json })
}

is_between : F64, { low : F64, high : F64 } -> Bool
is_between = |value, { low, high }| value > low and value < high

is_near : F64, F64 -> Bool
is_near = |value, wanted| (value - wanted).abs() < 0.1

# The SHA-256 of json.dumps(route, sort_keys=True), so a hash matches the
# older evidence.
route_hash : JsonValue -> Str
route_hash = |route| Crypto.SHA256.hash(sorted_keys(route).to_str().to_utf8()).to_hex()

sorted_keys : JsonValue -> JsonValue
sorted_keys = |value| match value {
	JsonValue.Object(members) => JsonValue.Object(members.map(|member| { key: member.key, value: sorted_keys(member.value) }).sort_with(|a, b| Text.compare(a.key, b.key)))
	JsonValue.Array(items) => JsonValue.Array(items.map(sorted_keys))
	_ => value
}

frame_name : U64 -> Str
frame_name = |frame| {
	digits = frame.to_str()
	"${"0".repeat(4 - digits.count_utf8_bytes())}${digits}"
}

parse : List(Str) -> Try(Options, [Usage(Str)])
parse = |args| parse_from(args, { out: "", movie: NoMovie, window: Default })

parse_from : List(Str), Options -> Try(Options, [Usage(Str)])
parse_from = |args, options| match args {
	[] => if (options.out == "") Err(Usage(usage)) else Ok(options)
	["--movie", .. as rest] => parse_from(rest, { ..options, movie: Movie })
	["--retina-1080", .. as rest] => parse_from(rest, { ..options, window: Retina1080 })
	[word, .. as rest] if options.out == "" and !word.starts_with("-") => parse_from(rest, { ..options, out: word })
	_ => Err(Usage(usage))
}

## The guide's flags parse, and a second out folder gives the usage.
expect [parse(["/tmp/r", "--retina-1080", "--movie"]), parse(["/tmp/r"]), parse(["a", "b"]), parse([])] == [Ok({ out: "/tmp/r", movie: Movie, window: Retina1080 }), Ok({ out: "/tmp/r", movie: NoMovie, window: Default }), Err(Usage(usage)), Err(Usage(usage))]

## Route frames are named with four digits.
expect [frame_name(0), frame_name(42), frame_name(149)] == ["0000", "0042", "0149"]

## The route hash is the one Python gives for json.dumps(route, sort_keys=True).
expect {
	text = "[{\"eye\":{\"x\":1.5,\"y\":2,\"z\":-3.25},\"target\":{\"x\":0,\"y\":0.1,\"z\":1e-05},\"up\":{\"x\":0,\"y\":1,\"z\":0},\"fov_y\":0.8},{\"fov_y\":0.8,\"up\":{\"z\":0,\"y\":1,\"x\":0},\"eye\":{\"x\":12.0,\"y\":2.5,\"z\":6},\"target\":{\"x\":-1,\"y\":0,\"z\":1e20}}]"
	JsonValue.parse(text).map_ok(route_hash) == Ok("d9465e78a294f7566fe2d20d1e80a99333c02f3b6e180c669dfe625a636e98fa")
}

## A point reads the three coordinates, whole or not.
expect {
	camera = JsonValue.parse("{\"eye\":{\"x\":4.25,\"y\":1,\"z\":5.01}}") ?? JsonValue.Null
	match point(camera, "eye") {
		Ok(eye) => is_between(eye.x, { low: 4.2, high: 4.3 }) and is_near(eye.z, 5) and eye.y == 1 and point(camera, "target").is_err()
		Err(_) => Bool.False
	}
}
