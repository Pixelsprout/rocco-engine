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
	\\usage: roc examples/village/checks/foliage.roc <out> [--hero-steps <count>]
	\\       [--replay] [--retina-1080] [--compat]
	\\
	\\Checks complete loading, the source and field vegetation, four Groups, six
	\\Colliders, shadow casting, camera poses, wind motion and the vegetation,
	\\lighting and quality controls. The native log must report no problem.
	\\The report is <out>/observations.json. Run it from the repository root
	\\after `roc scripts/build.roc game village`.
	\\
	\\  --hero-steps   Steps of the hero view after readiness, 1680 by default.
	\\  --replay       Run again into <out>-replay; every image, camera and
	\\                 readiness step must repeat.
	\\  --retina-1080  Ask for 960 by 540 logical pixels on a 2x display.
	\\  --compat       Bound the steps to 2 for a software GPU.

Options : {
	out : Str,
	hero_steps : U64,
	replay : [Once, Replay],
	window : [Default, Retina1080],
	pace : [Full, Compat],
}

# What a replay must repeat.
Run : { images : List({ name : Str, sha256 : Str }), ready_step : U64, cameras : List(JsonValue) }

full_hd : Village.Size
full_hd = { width: 1920, height: 1080 }

poses : List(Str)
poses = ["square", "foliage", "canopy"]

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args.map(OsStr.display)))

check! : List(Str) => Try({}, _)
check! = |args| {
	options = parse(args)?
	first = run!(Village.out_dir!(options.out)?, options)?
	if options.replay == Replay {
		second = run!(Village.out_dir!("${options.out.drop_suffix("/")}-replay")?, options)?
		Village.require(first.images == second.images, "Equal seeds and steps must reproduce every captured pose and control")?
		Village.require(first.ready_step == second.ready_step, "The replay became ready at another step")?
		Village.require(first.cameras == second.cameras, "The replay cameras differ")?
	}
	Ok({})
}

run! : Path, Options => Try(Run, _)
run! = |out, options| {
	(steps, motion_steps) = match options.pace {
		Full => (options.hero_steps, 60)
		Compat => (2, 2)
	}
	game = Village.launch!({
		log: out.join("host.log"),
		exit_after_frames: 20_000,
		arguments: if (options.window == Retina1080) ["--retina-1080"] else [],
		run_prefix: Village.env_words!("RUN_PREFIX"),
	})?
	Village.require(Village.is_loading(Village.scene!(game)?), "Startup must show loading feedback")?
	_ = Village.screenshot!(game, out.join("loading.png"))?
	ready = Village.wait_ready!(game, 128)?
	Stdout.line!("Loaded complete village")?
	nodes = Village.nodes(ready.scene)
	placed = Village.draws(nodes)
	field = placed.keep_if(Village.is_field)
	source = placed.keep_if(Village.is_source)
	groups = nodes.keep_oks(|node| node.get("Group")).map(|group| Village.int_at(group, "id") ?? -1)
	Village.require(source.len() == Village.source_placements, "${source.len().to_str()} source Draws, not ${Village.source_placements.to_str()}")?
	Village.require(placed.all(|draw| Village.int_at(draw, "mesh") ?? 0 != 0), "Every Draw must have a mesh")?
	Village.require(!field.is_empty() and !field.any(casts_shadow), "Field Draws must not cast shadows")?
	Village.require(source.all(casts_shadow), "Source Draws must cast shadows")?
	Village.require(groups == Village.root_groups, "Groups ${Str.inspect(groups)}, not ${Str.inspect(Village.root_groups)}")?
	Village.require(Village.prefabs(nodes).len() == 5, "The scene must place five Prefabs, which hold the six Colliders")?

	Village.tell!(game, { port: "effects", message: "none" })?
	Village.tell!(game, { port: "view", message: "hero" })?
	Village.step!(game, { count: steps })?
	hero_camera = camera!(game)?
	hero = Village.screenshot!(game, out.join("hero.png"))?
	Village.require(hero.physical == full_hd, "hero has ${Str.inspect(hero.physical)} physical pixels")?
	Stdout.line!("Captured hero")?
	var $cameras = [hero_camera]
	for name in poses {
		Village.tell!(game, { port: "view", message: name })?
		Village.step!(game, { count: 1 })?
		$cameras = $cameras.append(camera!(game)?)
		shot = Village.screenshot!(game, out.join("${name}.png"))?
		Village.require(shot.physical == full_hd, "${name} has ${Str.inspect(shot.physical)} physical pixels")?
	}
	Village.step!(game, { count: motion_steps })?
	_ = Village.screenshot!(game, out.join("canopy-moving.png"))?
	Village.require(read!(out, "canopy")? != read!(out, "canopy-moving")?, "Wind must move the canopy")?
	Village.tell!(game, { port: "vegetation", message: "wind" })?
	Village.step!(game, { count: 1 })?
	_ = Village.screenshot!(game, out.join("canopy-still.png"))?
	Village.step!(game, { count: motion_steps })?
	_ = Village.screenshot!(game, out.join("canopy-still-later.png"))?
	Village.require(read!(out, "canopy-still")? == read!(out, "canopy-still-later")?, "Disabled wind must retain the same pixels")?

	Village.tell!(game, { port: "vegetation", message: "casting" })?
	Village.step!(game, { count: 1 })?
	uncast = Village.draws(Village.nodes(Village.scene!(game)?))
	Village.require(!uncast.any(|draw| Village.int_at(draw, "id") ?? 0 >= 100 and casts_shadow(draw)), "Source casting off must stop every placement casting")?
	Village.tell!(game, { port: "vegetation", message: "casting" })?
	Village.tell!(game, { port: "vegetation", message: "field" })?
	Village.step!(game, { count: 1 })?
	unfielded = Village.draws(Village.nodes(Village.scene!(game)?))
	Village.require(unfielded.len() == without_field and !unfielded.any(Village.is_field), "Field off must leave the ${without_field.to_str()} source and ground Draws")?
	Village.tell!(game, { port: "vegetation", message: "field" })?
	Village.tell!(game, { port: "lighting", message: "sky" })?
	Village.tell!(game, { port: "quality", message: "shadow-distance=60" })?
	Village.step!(game, { count: 1 })?
	controlled = Village.scene!(game)?
	sky = controlled.get("environment").map_ok(|environment| Village.number_at(environment, "sky") ?? -1) ?? -1
	distance = controlled.get("shadow").map_ok(|shadow| Village.number_at(shadow, "distance") ?? -1) ?? -1
	Village.require(sky == 0, "The sky control must turn the sky off")?
	Village.require(distance == 60, "The quality control must set the shadow distance to 60")?
	Village.require(Village.draws(Village.nodes(controlled)).len() > without_field, "Field on must bring the field back")?
	Village.quit!(game)?

	problems = Village.log_problems(Path.read_utf8!(out.join("host.log"))?)
	Village.require(problems.is_empty(), "The native log reports problems:\n${Str.join_with(problems, "\n")}")?
	names = List.join([["loading", "hero"], poses, ["canopy-moving", "canopy-still", "canopy-still-later"]])
	var $images = []
	for name in names {
		$images = $images.append({ name, sha256: Crypto.SHA256.hash(read!(out, name)?).to_hex() })
	}
	binary = Path.read_bytes!(Village.binary!()?)?
	int = |value| JsonValue.Int(value.to_i64_wrap())
	named_cameras = List.join([["hero"], poses]).map2($cameras, |name, camera| { key: "${name}_camera", value: camera })
	pose_steps = List.join([[{ key: "hero", value: int(steps) }], poses.map_with_index(|name, index| { key: name, value: int(steps + index + 1) })])
	observations = JsonValue.Object(
		List.join([
			[
				{ key: "retina_1080", value: JsonValue.Bool(options.window == Retina1080) },
				{ key: "motion_steps", value: int(motion_steps) },
				{ key: "seed", value: int(0) },
				{ key: "hero_steps", value: int(steps) },
				{ key: "field_seed", value: int(777) },
				{ key: "generated_field_draw_count", value: int(22_000) },
				{ key: "ready_step", value: int(ready.ready_step) },
				{ key: "draw_count", value: int(placed.len()) },
				{ key: "source_draw_count", value: int(source.len()) },
				{ key: "visible_field_draw_count", value: int(field.len()) },
				{ key: "groups", value: JsonValue.Array(groups.map(|id| JsonValue.Int(id))) },
				{ key: "environment", value: ready.scene.get("environment") ?? JsonValue.Null },
				{ key: "shadow", value: ready.scene.get("shadow") ?? JsonValue.Null },
				{ key: "settings", value: settings },
				{ key: "physical", value: JsonValue.Array([JsonValue.Int(hero.physical.width), JsonValue.Int(hero.physical.height)]) },
				{ key: "hero_sha256", value: JsonValue.String($images.find_first(|image| image.name == "hero").map_ok(|image| image.sha256) ?? "") },
				{ key: "pose_steps", value: JsonValue.Object(pose_steps) },
			],
			named_cameras,
			[
				{ key: "controls", value: JsonValue.Array(["wind", "casting", "field", "lighting sky", "quality shadow-distance"].map(|control| JsonValue.String(control))) },
				{ key: "native_log_diagnostics", value: int(0) },
				{ key: "image_sha256", value: JsonValue.Object($images.map(|image| { key: "${image.name}.png", value: JsonValue.String(image.sha256) })) },
				{ key: "binary_sha256", value: JsonValue.String(Crypto.SHA256.hash(binary).to_hex()) },
			],
		]),
	)
	Village.write_json!(out.join("observations.json"), observations)?
	Stdout.line!(observations.to_compact_str())?
	Ok({ images: $images, ready_step: ready.ready_step, cameras: $cameras })
}

settings : JsonValue
settings = JsonValue.Object([
	{ key: "density", value: JsonValue.Int(22_000) },
	{ key: "visibility_distance", value: JsonValue.Int(65) },
	{ key: "fade_margin", value: JsonValue.Int(10) },
	{ key: "startup_shadow_map", value: JsonValue.Int(2048) },
	{ key: "startup_cascades", value: JsonValue.Int(2) },
	{ key: "startup_msaa", value: JsonValue.Int(4) },
])

# The ground is one Draw.
without_field : U64
without_field = Village.source_placements + 1

casts_shadow : JsonValue -> Bool
casts_shadow = |draw| draw.get("casts_shadow") == Ok(JsonValue.Bool(Bool.True))

camera! : Village.Game => Try(JsonValue, _)
camera! = |game| Ok(Village.scene!(game)?.get("camera") ?? JsonValue.Null)

read! : Path, Str => Try(List(U8), _)
read! = |out, name| Path.read_bytes!(out.join("${name}.png"))

parse : List(Str) -> Try(Options, [Usage(Str)])
parse = |args| parse_from(args, { out: "", hero_steps: 1680, replay: Once, window: Default, pace: Full })

parse_from : List(Str), Options -> Try(Options, [Usage(Str)])
parse_from = |args, options| match args {
	[] => if (options.out == "") Err(Usage(usage)) else Ok(options)
	["--hero-steps", count, .. as rest] =>
		match U64.from_str(count) {
			Ok(steps) => parse_from(rest, { ..options, hero_steps: steps })
			Err(_) => Err(Usage(usage))
		}

	["--replay", .. as rest] => parse_from(rest, { ..options, replay: Replay })
	["--retina-1080", .. as rest] => parse_from(rest, { ..options, window: Retina1080 })
	["--compat", .. as rest] => parse_from(rest, { ..options, pace: Compat })
	[word, .. as rest] if options.out == "" and !word.starts_with("-") => parse_from(rest, { ..options, out: word })
	_ => Err(Usage(usage))
}

## The hero view takes 1680 steps by default, with no replay.
expect parse(["/tmp/f"]) == Ok({ out: "/tmp/f", hero_steps: 1680, replay: Once, window: Default, pace: Full })

## The guide's flags parse in any order.
expect parse(["--replay", "/tmp/f", "--hero-steps", "240", "--retina-1080", "--compat"]) == Ok({ out: "/tmp/f", hero_steps: 240, replay: Replay, window: Retina1080, pace: Compat })

## No out folder, a bad count or an unknown flag gives the usage.
expect [parse([]), parse(["o", "--hero-steps", "-1"]), parse(["o", "--movie"])] == [Err(Usage(usage)), Err(Usage(usage)), Err(Usage(usage))]
