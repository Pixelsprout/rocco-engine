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
	\\usage: roc examples/village/checks/lighting.roc <out> [--views <view>...]
	\\       [--switches <switch>...] [--steps <count>] [--require-1080] [--retina-1080]
	\\
	\\Captures each view with each lighting switch turned off, in a new game
	\\process each time, after equal steps from readiness. With "all" and "sky"
	\\among the switches, the sky must change the lower quarter of each view.
	\\The report is <out>/lighting.json. Run it from the repository root after
	\\`roc scripts/build.roc game village`.
	\\
	\\  --views         hero, square and tour by default.
	\\  --switches      all, sky, sun, exposure, ground, lamps, bloom and haze by default.
	\\  --steps         Steps after readiness, 480 by default.
	\\  --require-1080  Fail a capture that is not 1920 by 1080 physical pixels.
	\\  --retina-1080   Ask for 960 by 540 logical pixels on a 2x display.

Options : {
	out : Str,
	views : List(Str),
	switches : List(Str),
	steps : U64,
	size : [Require1080, AnySize],
	window : [Default, Retina1080],
}

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| Village.finish!(check!(args.map(OsStr.display)))

check! : List(Str) => Try({}, _)
check! = |args| {
	options = parse(args)?
	out = Village.out_dir!(options.out)?
	binary = Path.read_bytes!(Village.binary!()?)?
	var $captures = []
	var $sky_differences = []
	for view in options.views {
		for switch in options.switches {
			capture = capture!({ out, view, switch, options })?
			$captures = $captures.append(capture.row)
			Stdout.line!("${view} ${switch} ${capture.sha256}")?
		}
		if options.switches.contains("all") and options.switches.contains("sky") {
			lit = Driver.png_rgba(Path.read_bytes!(out.join("${view}-all.png"))?)?
			unlit = Driver.png_rgba(Path.read_bytes!(out.join("${view}-sky.png"))?)?
			delta = surface_difference(lit, unlit)?
			Village.require(delta > 0.5, "The sky did not affect visible surfaces in ${view}: ${delta.to_str()}")?
			$sky_differences = $sky_differences.append({ key: view, value: JsonValue.Float(delta) })
		}
	}
	report = JsonValue.Object(
		List.join([
			[
				{ key: "seed", value: JsonValue.Int(0) },
				{ key: "retina_1080", value: JsonValue.Bool(options.window == Retina1080) },
				{ key: "binary_sha256", value: JsonValue.String(Crypto.SHA256.hash(binary).to_hex()) },
				{ key: "captures", value: JsonValue.Array($captures) },
			],
			if ($sky_differences.is_empty()) [] else [{ key: "surface_sky_difference", value: JsonValue.Object($sky_differences) }],
		]),
	)
	Village.write_json!(out.join("lighting.json"), report)
}

capture! : { out : Path, view : Str, switch : Str, options : Options } => Try({ row : JsonValue, sha256 : Str }, _)
capture! = |{ out, view, switch, options }| {
	name = "${view}-${switch}"
	game = Village.launch!({
		log: out.join("${name}.log"),
		exit_after_frames: 20_000,
		arguments: if (options.window == Retina1080) ["--retina-1080"] else [],
	})?
	ready = Village.wait_ready!(game, 1024)?
	Village.tell!(game, { port: "lighting", message: "all" })?
	if switch != "all" {
		Village.tell!(game, { port: "lighting", message: switch })?
	}
	Village.tell!(game, { port: "view", message: view })?
	Village.step!(game, { count: options.steps })?
	scene = Village.scene!(game)?
	path = out.join("${name}.png")
	shot = Village.screenshot!(game, path)?
	if options.size == Require1080 {
		Village.require(shot.physical == { width: 1920, height: 1080 }, "${name} has ${Str.inspect(shot.physical)} physical pixels, not 1920 by 1080")?
	}
	Village.quit!(game)?
	sha256 = Crypto.SHA256.hash(Path.read_bytes!(path)?).to_hex()
	row = JsonValue.Object([
		{ key: "view", value: JsonValue.String(view) },
		{ key: "disabled", value: JsonValue.String(switch) },
		{ key: "ready_step", value: JsonValue.Int(ready.ready_step.to_i64_wrap()) },
		{ key: "steps_after_ready", value: JsonValue.Int(options.steps.to_i64_wrap()) },
		{ key: "physical", value: JsonValue.Array([JsonValue.Int(shot.physical.width), JsonValue.Int(shot.physical.height)]) },
		{ key: "camera", value: scene.get("camera") ?? JsonValue.Null },
		{ key: "environment", value: scene.get("environment") ?? JsonValue.Null },
		{ key: "sha256", value: JsonValue.String(sha256) },
	])
	Ok({ row, sha256 })
}

parse : List(Str) -> Try(Options, [Usage(Str)])
parse = |args| {
	defaults = {
		out: "",
		views: ["hero", "square", "tour"],
		switches: ["all", "sky", "sun", "exposure", "ground", "lamps", "bloom", "haze"],
		steps: 480,
		size: AnySize,
		window: Default,
	}
	parse_from(args, defaults)
}

parse_from : List(Str), Options -> Try(Options, [Usage(Str)])
parse_from = |args, options| match args {
	[] => if (options.out == "") Err(Usage(usage)) else Ok(options)
	["--views", .. as rest] => {
		taken = Village.take_words(rest)
		if (taken.words.is_empty()) Err(Usage(usage)) else parse_from(taken.rest, { ..options, views: taken.words })
	}

	["--switches", .. as rest] => {
		taken = Village.take_words(rest)
		if (taken.words.is_empty()) Err(Usage(usage)) else parse_from(taken.rest, { ..options, switches: taken.words })
	}

	["--steps", count, .. as rest] =>
		match U64.from_str(count) {
			Ok(steps) => parse_from(rest, { ..options, steps: steps })
			Err(_) => Err(Usage(usage))
		}

	["--require-1080", .. as rest] => parse_from(rest, { ..options, size: Require1080 })
	["--retina-1080", .. as rest] => parse_from(rest, { ..options, window: Retina1080 })
	[word, .. as rest] if options.out == "" and !word.starts_with("-") => parse_from(rest, { ..options, out: word })
	_ => Err(Usage(usage))
}

# The mean change of each colour channel in the lower quarter of the image,
# where the ground and the buildings are in the approved views.
surface_difference : Driver.Image, Driver.Image -> Try(F64, [SizesDiffer])
surface_difference = |left, right| {
	if left.width != right.width or left.height != right.height {
		return Err(SizesDiffer)
	}
	var $index = (left.height * 3 // 4) * left.width * 4
	var $total = 0.U64
	var $count = 0.U64
	while $index < left.pixels.len() {
		if $index % 4 != 3 {
			a = left.pixels.get($index) ?? 0
			b = right.pixels.get($index) ?? 0
			$total = $total + (if (a > b) a - b else b - a).to_u64()
			$count = $count + 1
		}
		$index = $index + 1
	}
	Ok(if ($count == 0) 0 else $total.to_f64() / $count.to_f64())
}

## The defaults capture three views with eight switches after 480 steps.
expect {
	parsed = parse(["/tmp/out"])
	parsed == Ok({ out: "/tmp/out", views: ["hero", "square", "tour"], switches: ["all", "sky", "sun", "exposure", "ground", "lamps", "bloom", "haze"], steps: 480, size: AnySize, window: Default })
}

## The flags take their words up to the next flag.
expect {
	parsed = parse(["out", "--views", "tour", "--steps", "2400", "--switches", "all", "sky", "--require-1080", "--retina-1080"])
	parsed == Ok({ out: "out", views: ["tour"], switches: ["all", "sky"], steps: 2400, size: Require1080, window: Retina1080 })
}

## A missing out folder, an empty list or an unknown flag gives the usage.
expect [parse([]), parse(["out", "--views"]), parse(["out", "--color"]), parse(["out", "--steps", "x"])] == [Err(Usage(usage)), Err(Usage(usage)), Err(Usage(usage)), Err(Usage(usage))]

## The difference counts only the colour channels of the lower quarter.
expect {
	image = |lower| { width: 1, height: 4, pixels: List.join([[0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0], lower]) }
	surface_difference(image([0, 0, 0, 0]), image([30, 0, 60, 255])) == Ok(30) and surface_difference(image([0, 0, 0, 0]), { width: 4, height: 1, pixels: [] }) == Err(SizesDiffer)
}
