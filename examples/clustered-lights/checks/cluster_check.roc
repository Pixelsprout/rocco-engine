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
	\\usage: roc examples/clustered-lights/checks/cluster_check.roc [<out.png>]
	\\
	\\Checks 200 point lights on one floor across camera and light movement.
	\\Run it from the repository root after
	\\`roc scripts/build.roc game clustered-lights`.
	\\
	\\It pauses the lights and looks at four views: the start, after D, after A,
	\\and after the lights move again. In each view it takes a screenshot with
	\\the clustered lights on, one with them off and one with them on again,
	\\and checks that every lamp lights the floor below it.
	\\
	\\The screenshots, clustered-evidence.json and clustered-native.log go in
	\\the folder of <out.png>, by default build/bridge-check/clustered.png.

# One view: the steps before it and the keys held during them.
View : { steps : U64, held : List(Str) }

views : List(View)
views = [{ steps: 1, held: [] }, { steps: 60, held: ["D"] }, { steps: 60, held: ["A"] }, { steps: 60, held: [] }]

# The floor sample beside each lamp, clear of the lamp's own sphere.
floor_offset : { x : F64, z : F64 }
floor_offset = { x: 0.45, z: 0.35 }

lamp_count : U64
lamp_count = 200

min_floor_gain : F64
min_floor_gain = 12

max_gain_change : F64
max_gain_change = 20

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match parse(args.map(OsStr.display)) {
	Ok(out) =>
		match check_lights!(out) {
			Ok({}) => {
				Stdout.line!("PASS: clustered lighting check") ?? {}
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
	[] => Ok("build/bridge-check/clustered.png")
	[path] if !path.starts_with("-") => Ok(path)
	_ => Err(Usage)
}

check! = Checks.checker(|text| Stdout.line!(text) ?? {})

check_lights! = |out| {
	folder = Path.absolute!(Path.from_os_str(OsStr.from_str(out)))?.parent() ? |_| CheckFailed("${out} has no folder")
	folder.create_all!()?
	suffix = Checks.binary_suffix!(BridgeIo.checks)?
	tmp = Env.create_temp_dir!()?
	result = run!({ folder, suffix, tmp })
	Path.delete_all!(tmp) ?? {}
	result
}

run! = |{ folder, suffix, tmp }| {
	Checks.run_game!(BridgeIo.checks, { game: "clustered-lights", suffix, log_dir: tmp.display(), drive!: |bridge| drive!(bridge, folder) })?
	log = Str.from_utf8_lossy(tmp.join("clustered-lights.log").read_bytes!()?)
	folder.join("clustered-native.log").write_utf8!(log)?
	check!(!Checks.has_graphics_errors(log), "the graphics log has no errors")
}

drive! = |bridge, folder| {
	_ = send!(bridge, Hello({}))?
	_ = send!(bridge, Step({ tap: ["P"] }))?
	var $records = []
	var $previous = []
	var $index = 0.U64
	for view in views {
		before = Checks.field(send!(bridge, Scene)?, ["scene", "nodes"])?
		moving = $index == views.len() - 1
		if moving {
			_ = send!(bridge, Step({ tap: ["P"] }))?
		}
		_ = send!(bridge, Step({ count: view.steps, held: view.held }))?
		if moving {
			_ = send!(bridge, Step({ tap: ["P"] }))?
		}
		scene = Checks.field(send!(bridge, Scene)?, ["scene"])?
		nodes = Checks.items_at(scene, ["nodes"])?
		if moving {
			check!(!JsonValue.Array(nodes).same_as(before), "the point lights move after unpausing")?
		}
		lamps = nodes.keep_oks(|node| Checks.field(node, ["Light", "Point", "pos"])).map_try(Checks.vec3_of)?
		check!(lamps.len() == lamp_count, "view ${$index.to_str()} has ${lamp_count.to_str()} point lights")?
		floor = nodes.first() ?? JsonValue.Null
		check!(Checks.number_at(floor, ["Draw", "mesh"])? != 0, "the single tiled floor loaded")?

		shot = |kind| folder.join("clustered-${$index.to_str()}-${kind}.png")
		on = shot("on")
		off = shot("off")
		again = shot("again")
		_ = send!(bridge, Screenshot(on.display()))?
		_ = send!(bridge, Step({ tap: ["L"] }))?
		_ = send!(bridge, Screenshot(off.display()))?
		_ = send!(bridge, Step({ tap: ["L"] }))?
		_ = send!(bridge, Screenshot(again.display()))?
		on_bytes = on.read_bytes!()?
		check!(on_bytes == again.read_bytes!()?, "paused rendering reproduces the same screenshot")?

		camera = Checks.camera_of(Checks.field(scene, ["camera"])?)?
		lit = Driver.png_rgba(on_bytes)?
		dark = Driver.png_rgba(off.read_bytes!()?)?
		var $gains = []
		for lamp in lamps {
			point = { x: lamp.x + floor_offset.x, y: 0, z: lamp.z + floor_offset.z }
			gain = floor_brightness(lit, { camera, point })? - floor_brightness(dark, { camera, point })?
			if gain <= min_floor_gain {
				return Err(CheckFailed("view ${$index.to_str()}: lamp at ${vec3_text(lamp)} lost its floor light, gain ${fixed(gain)}"))
			}
			$gains = $gains.append(gain)
		}
		if !$previous.is_empty() {
			change = $previous.map2($gains, |a, b| (a - b).abs()).fold(0, F64.max)
			check!(change < max_gain_change, "camera movement keeps every lamp contribution")?
		}
		lowest = $gains.fold(F64.infinity, F64.min)
		highest = $gains.fold(-F64.infinity, F64.max)
		check!(lowest > min_floor_gain, "view ${$index.to_str()}: all ${lamp_count.to_str()} floor patches are lit; minimum gain ${fixed(lowest)}")?
		$previous = $gains
		$records = $records.append(
			JsonValue.Object([
				{ key: "view", value: JsonValue.Int($index.to_i64_wrap()) },
				{ key: "minimum_floor_gain", value: JsonValue.Float(lowest) },
				{ key: "maximum_floor_gain", value: JsonValue.Float(highest) },
			]),
		)
		$index = $index + 1
	}
	folder.join("clustered-evidence.json").write_utf8!("${JsonValue.Array($records).to_pretty_str()}\n")?
	_ = send!(bridge, Quit)?
	Ok({})
}

# The mean brightness of the 3 by 3 pixels at a floor point. The point must be
# at least 2 pixels inside the screenshot.
floor_brightness : Driver.Image, { camera : Checks.Camera, point : Checks.Vec3 } -> Try(F64, [CheckFailed(Str)])
floor_brightness = |image, { camera, point }| {
	centre = Checks.project(camera, { point, width: image.width, height: image.height })
	inside = centre.x >= 2 and centre.y >= 2 and centre.x < image.width.to_i64_wrap() - 2 and centre.y < image.height.to_i64_wrap() - 2
	if !inside {
		return Err(CheckFailed("floor sample ${vec3_text(point)} is outside the image"))
	}
	rgb = Checks.patch_mean(image, { centre, radius: 1 })
	Ok((rgb.r + rgb.g + rgb.b) / 3)
}

send! = |bridge, op| Driver.send!(bridge, op).map_ok(|reply| reply.value)

vec3_text : Checks.Vec3 -> Str
vec3_text = |{ x, y, z }| "{x: ${x.to_str()}, y: ${y.to_str()}, z: ${z.to_str()}}"

# The value with two digits after the point, as Python's f"{value:.2f}" writes it.
fixed : F64 -> Str
fixed = |value| {
	rounded = (value.abs() * 100 + 0.5).to_u64_wrap()
	cents = rounded % 100
	sign = if (value < 0 and rounded != 0) "-" else ""
	"${sign}${(rounded // 100).to_str()}.${if (cents < 10) "0" else ""}${cents.to_str()}"
}

## The default out path is used with no argument, and a flag is a usage error.
expect [parse([]), parse(["a.png"]), parse(["--help"]), parse(["a", "b"])] == [Ok("build/bridge-check/clustered.png"), Ok("a.png"), Err(Usage), Err(Usage)]

## fixed rounds to two places.
expect [fixed(12.344), fixed(12.346), fixed(3), fixed(-0.001), fixed(0.05)] == ["12.34", "12.35", "3.00", "0.00", "0.05"]

## A floor point near the edge of the screenshot fails.
expect {
	camera = { eye: { x: 0, y: 0, z: 5 }, target: { x: 0, y: 0, z: 0 }, up: { x: 0, y: 1, z: 0 }, fov_y: F64.pi / 2 }
	image = { width: 8, height: 8, pixels: List.repeat(90, 8 * 8 * 4) }
	[floor_brightness(image, { camera, point: { x: 0, y: 0, z: 0 } }), floor_brightness(image, { camera, point: { x: 5, y: 0, z: 0 } })] == [Ok(90), Err(CheckFailed("floor sample {x: 5, y: 0, z: 0} is outside the image"))]
}
