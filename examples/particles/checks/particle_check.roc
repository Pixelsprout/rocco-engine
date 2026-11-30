app [main!] {
	io: "../../../scripts/io/main.roc",
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
}

import pf.Env
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import io.BridgeIo
import lib.Checks
import lib.Driver
import lib.JsonValue

usage =
	\\usage: roc examples/particles/checks/particle_check.roc [<out-dir>]
	\\
	\\Checks native particle replay, bursts, image unload and draining
	\\Emitters. Run it from the repository root after
	\\`roc scripts/build.roc game particles`.
	\\
	\\It drives the game twice and checks that both runs give the same
	\\pixels. The screenshots, each run's log and evidence.json go in
	\\<out-dir>, by default build/bridge-check/particles.

runs : List(U64)
runs = [0, 1]

# smoke, dust, sparks, the dust devil and the cart exhaust.
emitter_count : U64
emitter_count = 5

dust_index : U64
dust_index = 1

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match parse(args.map(OsStr.display)) {
	Ok(out) =>
		match check_particles!(out) {
			Ok({}) => {
				Stdout.line!("PASS: native particle replay check") ?? {}
				Ok({})
			}

			Err(problem) => {
				Stderr.line!("FAIL: ${Checks.failure_text(problem)}") ?? {}
				Err(Exit(1))
			}
		}

	Err(Usage) => {
		Stderr.line!(usage) ?? {}
		Err(Exit(2))
	}
}

parse : List(Str) -> Try(Str, [Usage])
parse = |args| match args {
	[] => Ok("build/bridge-check/particles")
	[path] if !path.starts_with("-") => Ok(path)
	_ => Err(Usage)
}

check! = Checks.checker(|text| Stdout.line!(text) ?? {})

check_particles! = |out| {
	folder = Path.absolute!(Path.from_os_str(OsStr.from_str(out)))?
	folder.create_all!()?
	suffix = Checks.binary_suffix!(BridgeIo.checks)?
	tmp = Env.create_temp_dir!()?
	result = replay!({ folder, suffix, tmp })
	Path.delete_all!(tmp) ?? {}
	result
}

replay! = |{ folder, suffix, tmp }| {
	for run in runs {
		name = "run-${run.to_str()}"
		Checks.run_game!(BridgeIo.checks, { game: "particles", suffix, log_dir: tmp.display(), drive!: |bridge| drive!(bridge, { folder, name }) })?
		log = Str.from_utf8_lossy(tmp.join("particles.log").read_bytes!()?)
		folder.join("${name}.log").write_utf8!(log)?
		check!(!Checks.has_graphics_errors(log), "the native graphics log has no errors")?
		check!(!log.contains("LEAK ") and !log.contains("BAD Free"), "the native allocator reports no leaks or invalid frees")?
		check!(log.split_on("Particle Image id").len() == 2, "the unloaded image logs once while particles drain")?
	}
	same = folder.join("run-0.png").read_bytes!()? == folder.join("run-1.png").read_bytes!()?
	check!(same, "two Bridge runs reproduce the same particle pixels")?
	evidence = JsonValue.Object([
		{ key: "replay_identical", value: JsonValue.Bool(Bool.True) },
		{ key: "runs", value: JsonValue.Int(runs.len().to_i64_wrap()) },
		{ key: "steps_before_capture", value: JsonValue.Int(265) },
		{ key: "checks", value: JsonValue.Array(["smoke", "dust image", "additive burst", "paused frame", "asset unload", "asset reload", "removal", "drain", "sprite orientation"].map(|text| JsonValue.String(text))) },
	])
	folder.join("evidence.json").write_utf8!("${evidence.to_pretty_str()}\n")?
	Ok({})
}

drive! = |bridge, { folder, name }| {
	shot! = |tag| {
		path = folder.join("${name}${tag}.png")
		_ = send!(bridge, Screenshot(path.display()))?
		path.read_bytes!()
	}
	step! = |step| send!(bridge, Step(step))
	emitters! = || Ok(Driver.scene_emitters(Checks.items_at(send!(bridge, Scene)?, ["scene", "nodes"])?))

	_ = send!(bridge, Hello({}))?
	initial = Driver.png_rgba(shot!("-initial")?)?
	check!(count_pixels(initial, is_burst_red) > 10, "init Burst resolves the initial Scene Emitter")?
	_ = step!({ count: 240 })?
	declared = emitters!()?
	check!(declared.len() == emitter_count, "smoke, dust, sparks, the dust devil and the cart exhaust are declared")?
	dust_image = Checks.field(declared.get(dust_index) ?? JsonValue.Null, ["image"])?
	check!(!dust_image.same_as(JsonValue.Int(0)), "the dust Pack image loaded")?
	burst = step!({ tap: ["B"] })?
	check!(Checks.items_at(burst, ["commands"])?.any(|command| command.same_as(burst_command)), "the burst reaches the host and Bridge")?
	_ = step!({ count: 24 })?
	frame = shot!("")?
	check!(frame == shot!("-paused")?, "paused frames do not advance particles")?
	_ = step!({ tap: ["U"] })?
	_ = shot!("-unloaded")?
	_ = step!({ tap: ["L"] })?
	reloaded = Checks.field(emitters!()?.get(dust_index) ?? JsonValue.Null, ["image"])?
	check!(!reloaded.same_as(dust_image), "reload uses a new image generation")?
	_ = step!({ tap: ["R"] })?
	check!(emitters!()?.is_empty(), "removal stops all Emitters")?
	_ = step!({ count: 600 })?
	drained = shot!("-drained")?
	check!(frame != drained, "live particles change the frame")?
	_ = step!({ count: 120 })?
	check!(drained == shot!("-empty")?, "removed Emitters drain completely")?
	_ = step!({ tap: ["O"] })?
	orientation = Driver.png_rgba(shot!("-orientation")?)?
	sprite = sprite_rows(orientation)
	check!(sprite.red.len() > 100 and sprite.blue.len() > 100, "the asymmetric Pack sprite shows both colours")?
	check!(mean(sprite.red) < mean(sprite.blue), "the Pack sprite preserves its red top and blue bottom")?
	_ = send!(bridge, Quit)?
	Ok({})
}

burst_command : JsonValue
burst_command = JsonValue.Object([{ key: "Burst", value: JsonValue.Object([{ key: "emitter", value: JsonValue.Int(3) }, { key: "count", value: JsonValue.Int(180) }]) }])

is_burst_red : Checks.Rgb -> Bool
is_burst_red = |{ r, g: _, b }| r > 180 and r > b * 2

# The rows of the sprite's red pixels and of its blue pixels.
sprite_rows : Driver.Image -> { red : List(U64), blue : List(U64) }
sprite_rows = |image| {
	var $red = []
	var $blue = []
	var $pixel = 0.U64
	while $pixel < image.width * image.height {
		{ r, g, b } = Checks.pixel_at(image, { x: ($pixel % image.width).to_i64_wrap(), y: ($pixel // image.width).to_i64_wrap() })
		row = $pixel // image.width
		if r > 150 and r > 2 * b and r > 2 * g {
			$red = $red.append(row)
		}
		if b > 150 and b > 2 * r and b > 2 * g {
			$blue = $blue.append(row)
		}
		$pixel = $pixel + 1
	}
	{ red: $red, blue: $blue }
}

count_pixels : Driver.Image, (Checks.Rgb -> Bool) -> U64
count_pixels = |image, keep| {
	var $count = 0.U64
	var $pixel = 0.U64
	while $pixel < image.width * image.height {
		if keep(Checks.pixel_at(image, { x: ($pixel % image.width).to_i64_wrap(), y: ($pixel // image.width).to_i64_wrap() })) {
			$count = $count + 1
		}
		$pixel = $pixel + 1
	}
	$count
}

mean : List(U64) -> F64
mean = |values| values.map(|value| value.to_f64()).sum() / values.len().to_f64()

send! = |bridge, op| Driver.send!(bridge, op).map_ok(|reply| reply.value)

## The default out folder is used with no argument, and a flag is a usage error.
expect [parse([]), parse(["out"]), parse(["--help"])] == [Ok("build/bridge-check/particles"), Ok("out"), Err(Usage)]

## sprite_rows finds a red pixel above a blue one, and skips grey.
expect {
	image = { width: 2, height: 2, pixels: [200, 10, 10, 255, 128, 128, 128, 255, 90, 90, 90, 255, 10, 10, 220, 255] }
	sprite_rows(image) == { red: [0], blue: [1] }
}

## The burst red needs a strong red with little blue.
expect [is_burst_red({ r: 200, g: 0, b: 90 }), is_burst_red({ r: 200, g: 0, b: 110 }), is_burst_red({ r: 170, g: 0, b: 0 })] == [Bool.True, Bool.False, Bool.False]
