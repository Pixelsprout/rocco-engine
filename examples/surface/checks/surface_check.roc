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
	\\usage: roc examples/surface/checks/surface_check.roc [<out-dir>]
	\\
	\\Checks runtime Surface packages, slot changes, wind, shadows, Shader Pack
	\\invalidation, invalid versions and default PBR parity. Run it from the
	\\repository root after `roc scripts/build.roc game surface`.
	\\
	\\It runs the game seven times. The screenshots, each run's log and
	\\surface-evidence.json go in <out-dir>, by default build/surface-check.
	\\For the invalid version run it writes
	\\examples/surface/assets/shaders/Broken.shaderpack and deletes it after.

# How a run drives the game after hello. Wind takes frames 1, 60 and 120,
# Controls presses each control key, and Frame takes one frame.
Drive : [Wind, Controls, Frame]

# One game run. A Broken run expects the shader contract failure in its log.
Run : { label : Str, args : List(Str), drive : Drive, shaders : [Valid, Broken] }

Session : { folder : Path, suffix : Str, tmp : Path }

# The bark at the foot of the tree, which no Surface slot changes.
bark : Checks.Vec3
bark = { x: 0, y: 0.4, z: 0.13 }

min_leaf_pixels : U64
min_leaf_pixels = 1000

min_shadow_pixels : U64
min_shadow_pixels = 100

shader_folder : Str
shader_folder = "examples/surface/assets/shaders"

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match parse(args.map(OsStr.display)) {
	Ok(out) =>
		match check_surfaces!(out) {
			Ok({}) => {
				Stdout.line!("PASS: surface check") ?? {}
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
	[] => Ok("build/surface-check")
	[path] if !path.starts_with("-") => Ok(path)
	_ => Err(Usage)
}

check! = Checks.checker(|text| Stdout.line!(text) ?? {})

check_surfaces! = |out| {
	folder = Path.absolute!(Path.from_os_str(OsStr.from_str(out)))?
	folder.create_all!()?
	suffix = Checks.binary_suffix!(BridgeIo.checks)?
	tmp = Env.create_temp_dir!()?
	result = check_runs!({ folder, suffix, tmp })
	Path.delete_all!(tmp) ?? {}
	result
}

check_runs! = |session| {
	wind_a = wind!(session, { label: "wind-a", args: [], drive: Wind, shaders: Valid })?
	wind_b = wind!(session, { label: "wind-b", args: [], drive: Wind, shaders: Valid })?
	check!(wind_a == wind_b, "equal Bridge steps reproduce equal Surface poses and shadows")?
	instances_a = wind!(session, { label: "instances-a", args: ["--instances"], drive: Wind, shaders: Valid })?
	instances_b = wind!(session, { label: "instances-b", args: ["--instances"], drive: Wind, shaders: Valid })?
	check!(instances_a == instances_b, "compatible transforms and tints repeat with separate Draw phase values")?

	run!(session, { label: "controls", args: ["--no-wind"], drive: Controls, shaders: Valid })?
	base = image!(session, "controls-base")?
	no_shadow = image!(session, "controls-no-shadow")?

	run!(session, { label: "builtin", args: ["--builtin", "--no-wind"], drive: Frame, shaders: Valid })?
	run!(session, { label: "default", args: ["--default-shader", "--no-wind"], drive: Frame, shaders: Valid })?
	parity = pbr_parity(image!(session, "builtin-frame")?, image!(session, "default-frame")?)
	check!(parity.mean < 0.2 and parity.large.to_f64() < parity.count.to_f64() * 0.005, "empty Surface hooks retain built-in PBR")?

	broken!(session)?

	evidence = JsonValue.Object([
		{ key: "base_green", value: JsonValue.Int(count_pixels(base, is_leaf).to_i64_wrap()) },
		{ key: "unloaded_green", value: JsonValue.Int(0) },
		{ key: "shadow_pixels", value: JsonValue.Int(count_pixels(base, is_shadow).to_i64_wrap()) },
		{ key: "noncasting_shadow_pixels", value: JsonValue.Int(count_pixels(no_shadow, is_shadow).to_i64_wrap()) },
		{ key: "result", value: JsonValue.String("passed") },
		{ key: "wind_hashes", value: strings(wind_a) },
		{ key: "instance_wind_hashes", value: strings(instances_a) },
		{ key: "default_pbr_mean_difference", value: JsonValue.Float(parity.mean) },
		{ key: "binary_sha256", value: JsonValue.String(sha256(Path.from_os_str(OsStr.from_str("examples/surface/surface${session.suffix}")).read_bytes!()?)) },
		{ key: "packages", value: package_hashes!()? },
	])
	session.folder.join("surface-evidence.json").write_utf8!("${evidence.to_pretty_str()}\n")
}

# A copy of the Foliage Shader Pack with version 2 in its header bytes 10
# and 11. The game must refuse it on first load.
broken! = |session| {
	foliage = Path.from_os_str(OsStr.from_str("${shader_folder}/Foliage.shaderpack")).read_bytes!()?
	broken_pack = Path.from_os_str(OsStr.from_str("${shader_folder}/Broken.shaderpack"))
	broken_pack.write_bytes!(List.join([foliage.take_first(10), [2, 0], foliage.drop_first(12)]))?
	ran = run!(session, { label: "invalid-version", args: ["--broken", "--no-wind"], drive: Frame, shaders: Broken })
	broken_pack.delete!() ?? {}
	ran?
	frame = image!(session, "invalid-version-frame")?
	check!(count_pixels(frame, is_leaf) == 0, "invalid first-load versions omit the leaf Surface")?
	check!(count_pixels(frame, is_fallback) == 0, "failed shaders never select a fallback material")
}

# Runs the game with the Wind drive and checks its three frames. It gives
# the SHA-256 of their pixels, so that a second run can be compared with it.
wind! : Session, Run => Try(List(Str), _)
wind! = |session, run| {
	run!(session, run)?
	first = image!(session, "${run.label}-1")?
	second = image!(session, "${run.label}-60")?
	third = image!(session, "${run.label}-120")?
	check!(count_pixels(first, is_leaf) > min_leaf_pixels, "named leaf slot keeps imported material and cutouts")?
	check!(first.pixels != second.pixels and second.pixels != third.pixels, "simulation steps change the wind pose")?
	Ok([first, second, third].map(|image| sha256(image.pixels)))
}

# The SHA-256 of each Shader Pack in the game's shader folder, by file name.
package_hashes! : () => Try(JsonValue, _)
package_hashes! = || {
	var $members = []
	for entry in Path.from_os_str(OsStr.from_str(shader_folder)).list!()? {
		name = entry.filename().map_ok(Path.display) ?? ""
		if name.ends_with(".shaderpack") {
			$members = $members.append({ key: name, value: JsonValue.String(sha256(entry.read_bytes!()?)) })
		}
	}
	Ok(JsonValue.Object($members))
}

sha256 : List(U8) -> Str
sha256 = |bytes| Crypto.SHA256.hash(bytes).to_hex()

strings : List(Str) -> JsonValue
strings = |texts| JsonValue.Array(texts.map(|text| JsonValue.String(text)))

run! : Session, Run => Try({}, _)
run! = |{ folder, suffix, tmp }, { label, args, drive, shaders }| {
	shot = |name| folder.join("${label}-${name}.png")
	Checks.run_game!(BridgeIo.checks, { game: "surface", suffix, args, log_dir: tmp.display(), drive!: |bridge| drive!(bridge, { drive, shot }) })?
	log = Str.from_utf8_lossy(tmp.join("surface.log").read_bytes!()?)
	folder.join("${label}.log").write_utf8!(log)?
	check!(!Checks.has_graphics_errors(log) and !log.contains("VALIDATION_FAILED"), "Surface native graphics validation")?
	match shaders {
		Broken => check!(log.contains("incompatible shader contract"), "invalid version logs the contract failure")
		Valid => check!(!log.contains("failed GPU") and !log.contains("pipeline creation"), "Surface variants and pipelines load")
	}
}

drive! = |bridge, { drive, shot }| {
	_ = send!(bridge, Hello({}))?
	shot! = |name| {
		path = shot(name)
		_ = send!(bridge, Screenshot(path.display()))?
		Ok(path)
	}
	step! = |step| send!(bridge, Step(step))
	match drive {
		Wind => {
			_ = step!({})?
			_ = shot!("1")?
			_ = step!({ count: 59 })?
			_ = shot!("60")?
			_ = step!({ count: 60 })?
			_ = shot!("120")?
		}

		Frame => {
			_ = step!({})?
			_ = shot!("frame")?
		}

		Controls => {
			_ = step!({})?
			base_bytes = shot!("base")?.read_bytes!()?
			base = Driver.png_rgba(base_bytes)?
			camera = Checks.camera_of(Checks.field(send!(bridge, Scene)?, ["scene", "camera"])?)?
			tap! = |key| step!({ tap: [key] })
			_ = tap!("C")?
			red = Driver.png_rgba(shot!("red")?.read_bytes!()?)?
			base_leaves = count_pixels(base, is_leaf).to_f64()
			check!(count_pixels(red, is_leaf).to_f64() < base_leaves / 4, "generated leaf values change only the named Surface")?
			check!(bark_pixels(base, camera) == bark_pixels(red, camera), "the unassigned bark material stays unchanged")?
			_ = tap!("C")?
			check!(shot!("normal")?.read_bytes!()? == base_bytes, "equal material values restore the frame")?
			_ = tap!("N")?
			no_shadow = Driver.png_rgba(shot!("no-shadow")?.read_bytes!()?)?
			check!(count_pixels(no_shadow, is_leaf) > min_leaf_pixels, "a non-casting Surface stays in colour rendering")?
			shadow = count_pixels(base, is_shadow)
			check!(shadow > min_shadow_pixels and count_pixels(no_shadow, is_shadow).to_f64() < shadow.to_f64() / 3, "per-Draw casting removes the cutout shadow")?
			_ = tap!("N")?
			_ = tap!("U")?
			unloaded = Driver.png_rgba(shot!("unloaded")?.read_bytes!()?)?
			check!(count_pixels(unloaded, is_leaf) == 0, "Shader Pack unload omits the affected leaf part")?
			check!(bark_pixels(base, camera) == bark_pixels(unloaded, camera), "Shader Pack unload preserves the separate Mesh Pack")?
			_ = tap!("U")?
			check!(shot!("restored")?.read_bytes!()? == base_bytes, "Shader Pack reload restores the complete material generation")?
		}
	}
	_ = send!(bridge, Quit)?
	Ok({})
}

image! : Session, Str => Try(Driver.Image, _)
image! = |session, name| Driver.png_rgba(session.folder.join("${name}.png").read_bytes!()?)

# The 5 by 5 pixels around the bark.
bark_pixels : Driver.Image, Checks.Camera -> List(Checks.Rgb)
bark_pixels = |image, camera| {
	centre = Checks.project(camera, { point: bark, width: image.width, height: image.height })
	[-2, -1, 0, 1, 2].join_map(|dy| [-2, -1, 0, 1, 2].map(|dx| Checks.pixel_at(image, { x: centre.x + dx, y: centre.y + dy })))
}

# The mean difference of the RGB channels of two frames, the count of
# channels, and how many of them differ by more than 2.
pbr_parity : Driver.Image, Driver.Image -> { mean : F64, large : U64, count : U64 }
pbr_parity = |first, second| {
	var $sum = 0.0
	var $large = 0.U64
	var $count = 0.U64
	var $index = 0.U64
	while $index < first.pixels.len().min(second.pixels.len()) {
		if $index % 4 != 3 {
			difference = ((first.pixels.get($index) ?? 0).to_f64() - (second.pixels.get($index) ?? 0).to_f64()).abs()
			$sum = $sum + difference
			$count = $count + 1
			if difference > 2 {
				$large = $large + 1
			}
		}
		$index = $index + 1
	}
	{ mean: $sum / $count.to_f64(), large: $large, count: $count }
}

is_leaf : Checks.Rgb -> Bool
is_leaf = |{ r, g, b }| g > r * 1.3 and g > b * 1.2 and g > 30

# A grey pixel of middle darkness.
is_shadow : Checks.Rgb -> Bool
is_shadow = |{ r, g, b }| {
	mean = (r + g + b) / 3
	r.max(g).max(b) - r.min(g).min(b) < 35 and mean > 20 and mean < 90
}

# The magenta of a fallback material.
is_fallback : Checks.Rgb -> Bool
is_fallback = |{ r, g, b }| r > 200 and b > 200 and g < 30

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

send! = |bridge, op| Driver.send!(bridge, op).map_ok(|reply| reply.value)

## The default out folder is used with no argument, and a flag is a usage error.
expect [parse([]), parse(["out"]), parse(["--x"])] == [Ok("build/surface-check"), Ok("out"), Err(Usage)]

## The pixel tests pick leaves, mid grey shadows and magenta.
expect {
	colours = [{ r: 40, g: 90, b: 40 }, { r: 50, g: 55, b: 60 }, { r: 220, g: 10, b: 230 }, { r: 10, g: 10, b: 10 }]
	[colours.map(is_leaf), colours.map(is_shadow), colours.map(is_fallback)] == [[Bool.True, Bool.False, Bool.False, Bool.False], [Bool.False, Bool.True, Bool.False, Bool.False], [Bool.False, Bool.False, Bool.True, Bool.False]]
}

## sha256 gives the lower-case hex digest, as Python's hashlib does.
expect sha256("abc".to_utf8()) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

## pbr_parity skips alpha and counts channels that differ by more than 2.
expect pbr_parity({ width: 1, height: 1, pixels: [10, 20, 30, 0] }, { width: 1, height: 1, pixels: [13, 20, 31, 255] }) == { mean: 4 / 3, large: 1, count: 3 }
