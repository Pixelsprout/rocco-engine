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
	\\usage: roc examples/environment-lighting/checks/environment_check.roc [<out.png>]
	\\
	\\Checks the environment response, exposure, a missing sky, Pack unload,
	\\sky blends and sky fog. Run it from the repository root after
	\\`roc scripts/build.roc game environment-lighting`.
	\\
	\\The screenshots, environment-evidence.json and environment-native.log go
	\\in the folder of <out.png>, by default build/environment-check/reference.png.

# The centres of the eight material spheres: two rows of four.
spheres : List(Checks.Vec3)
spheres = [0, 1].join_map(|row| [0, 1, 2, 3].map(|column| { x: (column.to_f64() - 1.5) * 1.7, y: 1.6 - row.to_f64() * 1.7, z: 0.6 }))

# The metal spheres, from the least rough to the most.
metals : List(Checks.Vec3)
metals = [0, 1, 2, 3].map(|column| { x: (column.to_f64() - 1.5) * 1.7, y: -0.1, z: 0 })

metal_radius : F64
metal_radius = 0.55

# The unlit reference surface.
reference : Checks.Vec3
reference = { x: -3, y: -1.1, z: 0 }

# Where the screen patches sit, as shares of the width and the height.
sky_top : { x : F64, y : F64 }
sky_top = { x: 0.05, y: 0.02 }

horizon : { x : F64, y : F64 }
horizon = { x: 0.05, y: 0.5 }

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match parse(args.map(OsStr.display)) {
	Ok(out) =>
		match check_environment!(out) {
			Ok({}) => {
				Stdout.line!("PASS: environment lighting check") ?? {}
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
	[] => Ok("build/environment-check/reference.png")
	[path] if !path.starts_with("-") => Ok(path)
	_ => Err(Usage)
}

check! = Checks.checker(|text| Stdout.line!(text) ?? {})

check_environment! = |out| {
	folder = Path.absolute!(Path.from_os_str(OsStr.from_str(out)))?.parent() ? |_| CheckFailed("${out} has no folder")
	folder.create_all!()?
	suffix = Checks.binary_suffix!(BridgeIo.checks)?
	tmp = Env.create_temp_dir!()?
	result = run!({ folder, suffix, tmp })
	Path.delete_all!(tmp) ?? {}
	result
}

run! = |{ folder, suffix, tmp }| {
	Checks.run_game!(BridgeIo.checks, { game: "environment-lighting", suffix, log_dir: tmp.display(), drive!: |bridge| drive!(bridge, folder) })?
	log = Str.from_utf8_lossy(tmp.join("environment-lighting.log").read_bytes!()?)
	folder.join("environment-native.log").write_utf8!(log)?
	check!(!Checks.has_graphics_errors(log), "the graphics log has no errors")
}

drive! = |bridge, folder| {
	_ = send!(bridge, Hello({}))?
	_ = send!(bridge, Step({}))?
	scene = Checks.field(send!(bridge, Scene)?, ["scene"])?
	first = (Checks.items_at(scene, ["nodes"])?).first() ?? JsonValue.Null
	check!(Checks.number_at(first, ["Draw", "mesh"])? != 0, "reference surfaces loaded")?
	camera = Checks.camera_of(Checks.field(scene, ["camera"])?)?
	shot! = |name| {
		path = folder.join("${name}.png")
		_ = send!(bridge, Screenshot(path.display()))?
		path.read_bytes!()
	}
	tap! = |key| send!(bridge, Step({ tap: [key] }))

	warm_bytes = shot!("warm")?
	_ = tap!("S")?
	cool_bytes = shot!("cool")?
	warm = Driver.png_rgba(warm_bytes)?
	cool = Driver.png_rgba(cool_bytes)?
	patch = |image, point| Checks.patch_mean(image, { centre: Checks.project(camera, { point, width: image.width, height: image.height }), radius: 2 })

	var $changes = []
	for sphere in spheres {
		a = patch(warm, sphere)
		c = patch(cool, sphere)
		check!(a.r > a.b + 8 and c.b > c.r + 8, "both material rows follow the cubemap colour")?
		$changes = $changes.append(largest_difference(a, c))
	}
	peaks = metals.map(|metal| peak(warm, { camera, centre: metal }))
	falling = peaks.map2(peaks.drop_first(1), |rougher_before, rougher| rougher_before > rougher + 15).all(|ok| ok)
	check!(falling, "roughness reduces the metal reflection peak")?
	check!(patch(warm, reference) == patch(cool, reference), "unlit reference keeps its authored colour")?

	_ = tap!("E")?
	exposed = Driver.png_rgba(shot!("exposure")?)?
	check!(total(patch(exposed, reference)) > total(patch(cool, reference)) + 30, "exposure applies after lighting")?

	_ = tap!("E")?
	_ = tap!("N")?
	none_bytes = shot!("none")?
	none = Driver.png_rgba(none_bytes)?
	for sphere in spheres {
		dark = patch(none, sphere)
		check!(dark.r.max(dark.g).max(dark.b) < 2, "absent sky contributes no lighting")?
	}

	_ = tap!("S")?
	_ = tap!("U")?
	check!(shot!("unloaded")? == none_bytes, "unloaded sky removes background and lighting together")?
	_ = tap!("R")?
	check!(shot!("restored")? == warm_bytes, "Pack reload restores the complete environment")?

	_ = tap!("B")?
	half = Driver.png_rgba(shot!("blend-half")?)?
	for sphere in spheres {
		w = warmth(patch(warm, sphere))
		h = warmth(patch(half, sphere))
		c = warmth(patch(cool, sphere))
		check!(w.min(c) + 5 < h and h < w.max(c) - 5, "a lit surface at ${vec3_text(sphere)} blends between the skies: ${whole(w)}, ${whole(h)}, ${whole(c)}")?
	}
	sky = [warm, half, cool].map(|image| warmth(screen_patch(image, sky_top)))
	sky_warm = sky.first() ?? 0
	sky_half = sky.get(1) ?? 0
	sky_cool = sky.last() ?? 0
	check!(sky_warm > 30 and sky_cool < -30 and sky_half.abs() < 20, "the background blends with the light: ${Str.join_with(sky.map(|value| value.to_str()), ", ")}")?

	_ = tap!("B")?
	check!(shot!("blend-full")? == cool_bytes, "a blend of 1 draws the second sky alone")?

	_ = tap!("B")?
	_ = tap!("F")?
	fogged = Driver.png_rgba(shot!("sky-fog")?)?
	at_horizon = largest_difference(screen_patch(fogged, horizon), screen_patch(warm, horizon))
	at_top = largest_difference(screen_patch(fogged, sky_top), screen_patch(warm, sky_top))
	check!(at_horizon > 100 and at_top < at_horizon / 2, "sky fog is strongest at the horizon: ${whole(at_horizon)} there, ${whole(at_top)} at the top")?
	_ = send!(bridge, Quit)?

	floats = |values| JsonValue.Array(values.map(|value| JsonValue.Float(value)))
	authored = patch(warm, reference)
	evidence = JsonValue.Object([
		{ key: "material_colour_changes", value: floats($changes) },
		{ key: "reference", value: floats([authored.r, authored.g, authored.b]) },
		{ key: "metal_reflection_peaks", value: floats(peaks) },
		{ key: "result", value: JsonValue.String("passed") },
	])
	folder.join("environment-evidence.json").write_utf8!("${evidence.to_pretty_str()}\n")?
	Ok({})
}

# The brightest pixel in the disc of a metal sphere. Its radius in pixels is
# how far the sphere's edge projects from its centre on x.
peak : Driver.Image, { camera : Checks.Camera, centre : Checks.Vec3 } -> F64
peak = |image, { camera, centre }| {
	size = |point| Checks.project(camera, { point, width: image.width, height: image.height })
	middle = size(centre)
	radius = (size({ ..centre, x: centre.x + metal_radius }).x - middle.x).abs()
	var $brightest = 0
	var $dy = -radius
	while $dy <= radius {
		var $dx = -radius
		while $dx <= radius {
			if $dx * $dx + $dy * $dy <= radius * radius {
				rgb = Checks.pixel_at(image, { x: middle.x + $dx, y: middle.y + $dy })
				$brightest = $brightest.max(total(rgb) / 3)
			}
			$dx = $dx + 1
		}
		$dy = $dy + 1
	}
	$brightest
}

# The mean of the 5 by 5 pixels at a share of the width and the height.
screen_patch : Driver.Image, { x : F64, y : F64 } -> Checks.Rgb
screen_patch = |image, share| {
	centre = { x: (share.x * image.width.to_f64()).to_i64_wrap(), y: (share.y * image.height.to_f64()).to_i64_wrap() }
	Checks.patch_mean(image, { centre, radius: 2 })
}

warmth : Checks.Rgb -> F64
warmth = |rgb| rgb.r - rgb.b

total : Checks.Rgb -> F64
total = |{ r, g, b }| r + g + b

largest_difference : Checks.Rgb, Checks.Rgb -> F64
largest_difference = |a, b| (a.r - b.r).abs().max((a.g - b.g).abs()).max((a.b - b.b).abs())

send! = |bridge, op| Driver.send!(bridge, op).map_ok(|reply| reply.value)

vec3_text : Checks.Vec3 -> Str
vec3_text = |{ x, y, z }| "(${x.to_str()}, ${y.to_str()}, ${z.to_str()})"

# The value rounded to a whole number, as Python's f"{value:.0f}" writes it
# for a value that is not halfway.
whole : F64 -> Str
whole = |value| {
	magnitude = (value.abs() + 0.5).floor_to_i64_try() ?? 0
	(if (value < 0) -magnitude else magnitude).to_str()
}

## The default out path is used with no argument, and a flag is a usage error.
expect [parse([]), parse(["a.png"]), parse(["-x"])] == [Ok("build/environment-check/reference.png"), Ok("a.png"), Err(Usage)]

## The spheres are two rows of four, left to right, top row first.
expect spheres.len() == 8 and spheres.first() == Ok({ x: -2.55, y: 1.6, z: 0.6 }) and spheres.last() == Ok({ x: 2.55, y: 1.6 - 1.7, z: 0.6 })

## peak finds the brightest pixel within the projected radius.
expect {
	camera = { eye: { x: 0, y: 0, z: 1 }, target: { x: 0, y: 0, z: 0 }, up: { x: 0, y: 1, z: 0 }, fov_y: F64.pi / 2 }
	pixels : List(U8)
	pixels = List.join((0.U64).until(16 * 16).map(|index| if (index == 8 * 16 + 9) [240, 240, 240, 255] else [30, 30, 30, 255]).collect())
	peak({ width: 16, height: 16, pixels }, { camera, centre: { x: 0, y: 0, z: 0 } }) == 240
}

## whole rounds to the nearest whole number on each side of zero.
expect [whole(43.4), whole(-42.6), whole(0.2)] == ["43", "-43", "0"]
