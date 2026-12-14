import Driver
import JsonValue

## The shared steps of a Bridge check: tools.roc bridge-check and the check
## apps in examples/<game>/checks/. As with lib.Driver, the app hands its
## effects over in an Io, since a package cannot import the platform.
Checks := [].{

	## The effects of a check, beside the Driver's own. env_var! gives "" for
	## a variable that is not set. target! gives what
	## `roc scripts/build.roc target` prints.
	Io(conn) : {
		driver : Driver.Io(conn),
		line! : Str => {},
		error_line! : Str => {},
		env_var! : Str => Str,
		free_port! : () => Try(U16, [NoFreePort(Str)]),
		start! : Launch => Try(Game, [StartFailed(Str)]),
		read_text! : Str => Try(Str, [ReadFailed(Str)]),
		target! : () => Try(Str, [TargetFailed(Str)]),
	}

	## A game to start. binary and dir are absolute, or relative to the
	## repository root with "/" between their parts. The game runs in dir with
	## ROCCO_BRIDGE set to port, after the words of prefix and with args after
	## the binary, and its stdout and stderr go to the file log. env holds
	## more variables for the game, such as ROCCO_HEADLESS.
	Launch : { prefix : List(Str), binary : Str, args : List(Str), env : List(EnvVar), dir : Str, port : U16, log : Str }

	## One environment variable for a game, such as ROCCO_HEADLESS=1.
	EnvVar : { name : Str, value : Str }

	## A started game. stop! kills it if it still runs, and waits for it.
	Game : { poll! : () => [Running, Exited(I32), Lost(Str)], stop! : () => {} }

	## One run of a game in examples/, such as tutorial/03-moving. The game
	## gets args on its command line and env in its environment. Its log goes
	## to <log_dir>/<name>.log. drive! gets the Bridge once it connects, and
	## must end the run, such as with Quit.
	Run(conn, err) := { game : Str, suffix : Str, args : List(Str) ?? [], env : List(EnvVar) ?? [], log_dir : Str, drive! : Driver.Bridge(conn) => Try({}, [..err]) }

	## One run of any game binary, as Launch gives binary, dir and args. The
	## run prints label first, and gives what drive! gives.
	Start(conn, a, err) : { label : Str, binary : Str, dir : Str, args : List(Str), env : List(EnvVar), log : Str, drive! : Driver.Bridge(conn) => Try(a, [..err]) }

	Vec3 : { x : F64, y : F64, z : F64 }

	## A pixel of a screenshot. y counts down from the top.
	Point : { x : I64, y : I64 }

	Rgb : { r : F64, g : F64, b : F64 }

	## The camera of a scene reply.
	Camera : { eye : Vec3, target : Vec3, up : Vec3, fov_y : F64 }

	## A check! for an app: when ok holds, it prints "PASS: <message>" with
	## line!, and otherwise it fails with the message.
	checker : (Str => {}) -> (Bool, Str => Try({}, [CheckFailed(Str)]))
	checker = |line!| |ok, message|
		if ok {
			line!("PASS: ${message}")
			Ok({})
		} else {
			Err(CheckFailed(message))
		}

	## The words of a failed check's error, for its FAIL line.
	failure_text : [CheckFailed(Str), Refused(Driver.Reply), NoField(Str), GaveUp(Str), GameLost(Str), NoExit(Str), StartFailed(Str), ConnectFailed(Str), TargetFailed(Str), NoFreePort(Str), ..others] -> Str
	failure_text = |problem| match problem {
		CheckFailed(message) => message
		Refused(reply) => "the host refused a request: ${reply.line}"
		NoField(why) | GaveUp(why) | GameLost(why) | NoExit(why) | StartFailed(why) | ConnectFailed(why) | TargetFailed(why) | NoFreePort(why) => why
		_ => Str.inspect(problem)
	}

	## The file name ending of a linked game on this machine, such as ".bin".
	binary_suffix! : Io(conn) => Try(Str, [TargetFailed(Str)])
	binary_suffix! = |io| Checks.target_value((io.target!)()?, "suffix")

	## The flags to add to each `odin build` of an executable on this machine.
	odin_link_flags! : Io(conn) => Try(List(Str), [TargetFailed(Str)])
	odin_link_flags! = |io| {
		linker = Checks.target_value((io.target!)()?, "odin_linker")?
		Ok(if (linker.is_empty()) [] else ["-linker:${linker}"])
	}

	## Starts the game on a free port, drives it, and checks that it exits
	## with 0. RUN_PREFIX wraps the game, such as the xvfb-run line in the
	## Linux image. When a step fails, it stops the game and prints the end
	## of its log on stderr.
	run_game! : Io(conn), Run(conn, err) => Try({}, [NoFreePort(Str), StartFailed(Str), ConnectFailed(Str), GaveUp(Str), GameLost(Str), NoExit(Str), CheckFailed(Str), ..err])
	run_game! = |io, run| {
		game = run.game
		name = game.split_on("/").last() ?? game
		dir = "examples/${game}"
		Checks.run!(io, { label: game, binary: "${dir}/${name}${run.suffix}", dir, args: run.args, env: run.env, log: "${run.log_dir}/${name}.log", drive!: run.drive! })
	}

	## Starts a game binary with its arguments on a free port, drives it, and
	## checks that it exits with 0, as run_game! does.
	run! : Io(conn), Start(conn, a, err) => Try(a, [NoFreePort(Str), StartFailed(Str), ConnectFailed(Str), GaveUp(Str), GameLost(Str), NoExit(Str), CheckFailed(Str), ..err])
	run! = |io, { label, binary, dir, args, env, log, drive! }| {
		port = (io.free_port!)()?
		(io.line!)("== ${label} on Bridge port ${port.to_str()}")
		started = (io.start!)({ prefix: Checks.prefix_words((io.env_var!)("RUN_PREFIX")), binary, dir, args, env, port, log })?
		match drive_game!(io, { started, port, drive! }) {
			Ok(value) => Ok(value)
			Err(problem) => {
				(started.stop!)()
				tail = match (io.read_text!)(log) {
					Ok(text) => Str.from_utf8_lossy(text.to_utf8().take_last(4000))
					Err(ReadFailed(why)) => "cannot read ${log}: ${why}"
				}
				(io.error_line!)(tail)
				Err(problem)
			}
		}
	}

	## The pixel of a world point in a screenshot of width by height, as
	## engine/frame_render.odin projects it. y counts down from the top. A
	## point outside the view gives a pixel outside the screenshot.
	project : Camera, { point : Vec3, width : U64, height : U64 } -> { x : I64, y : I64 }
	project = |camera, { point, width, height }| {
		forward = unit(minus(camera.target, camera.eye))
		side = unit(cross(forward, camera.up))
		up = cross(side, forward)
		relative = minus(point, camera.eye)
		depth = dot(relative, forward)
		tan_half = (camera.fov_y / 2).tan()
		wide = width.to_f64()
		high = height.to_f64()
		across = dot(relative, side) / (depth * tan_half * wide / high)
		upward = dot(relative, up) / (depth * tan_half)
		{ x: ((across + 1) / 2 * wide).to_i64_wrap(), y: ((1 - upward) / 2 * high).to_i64_wrap() }
	}

	## The colour of a pixel. A pixel outside the image reads as black.
	pixel_at : Driver.Image, Point -> Rgb
	pixel_at = |image, { x, y }|
		if x < 0 or y < 0 or x >= image.width.to_i64_wrap() or y >= image.height.to_i64_wrap() {
			{ r: 0, g: 0, b: 0 }
		} else {
			index = (y.to_u64_wrap() * image.width + x.to_u64_wrap()) * 4
			channel = |offset| (image.pixels.get(index + offset) ?? 0).to_f64()
			{ r: channel(0), g: channel(1), b: channel(2) }
		}

	## The mean colour of the square of pixels within radius of centre on
	## each axis, such as the 3 by 3 pixels for radius 1.
	patch_mean : Driver.Image, { centre : Point, radius : I64 } -> Rgb
	patch_mean = |image, { centre, radius }| {
		var $sum = { r: 0, g: 0, b: 0 }
		var $dy = -radius
		while $dy <= radius {
			var $dx = -radius
			while $dx <= radius {
				rgb = Checks.pixel_at(image, { x: centre.x + $dx, y: centre.y + $dy })
				$sum = { r: $sum.r + rgb.r, g: $sum.g + rgb.g, b: $sum.b + rgb.b }
				$dx = $dx + 1
			}
			$dy = $dy + 1
		}
		count = ((2 * radius + 1) * (2 * radius + 1)).to_f64()
		{ r: $sum.r / count, g: $sum.g / count, b: $sum.b / count }
	}

	## Whether a game's log shows a sokol graphics error or panic.
	has_graphics_errors : Str -> Bool
	has_graphics_errors = |log| log.contains("[sg][error]") or log.contains("[sg][panic]")

	## The value at a path of keys in a reply. The error names the path.
	field : JsonValue, List(Str) -> Try(JsonValue, [NoField(Str)])
	field = |value, keys| {
		var $current = value
		for key in keys {
			$current = $current.get(key) ? |_| NoField("no ${Str.join_with(keys, ".")} in ${short_text(value)}")
		}
		Ok($current)
	}

	number_at : JsonValue, List(Str) -> Try(F64, [NoField(Str)])
	number_at = |value, keys| Ok(Checks.field(value, keys)?.number() ? |_| NoField("${Str.join_with(keys, ".")} is not a number in ${short_text(value)}"))

	items_at : JsonValue, List(Str) -> Try(List(JsonValue), [NoField(Str)])
	items_at = |value, keys| Ok(Checks.field(value, keys)?.items() ? |_| NoField("${Str.join_with(keys, ".")} is not a list in ${short_text(value)}"))

	## The x, y and z of a pos in a reply.
	vec3_of : JsonValue -> Try(Vec3, [NotVec3(Str)])
	vec3_of = |value| {
		axis = |key| value.get(key).map_ok(JsonValue.number) ?? Err(NotNumber)
		match (axis("x"), axis("y"), axis("z")) {
			(Ok(x), Ok(y), Ok(z)) => Ok({ x, y, z })
			_ => Err(NotVec3(value.to_compact_str()))
		}
	}

	## The camera of a scene reply's "camera".
	camera_of : JsonValue -> Try(Camera, [NotCamera(Str)])
	camera_of = |value| {
		vector = |key| value.get(key).map_ok(Checks.vec3_of) ?? Err(NotVec3(key))
		fov_y = value.get("fov_y").map_ok(JsonValue.number) ?? Err(NotNumber)
		match (vector("eye"), vector("target"), vector("up"), fov_y) {
			(Ok(eye), Ok(target), Ok(up), Ok(angle)) => Ok({ eye, target, up, fov_y: angle })
			_ => Err(NotCamera(value.to_compact_str()))
		}
	}

	## The value of a key=value line that `roc scripts/build.roc target`
	## prints, such as suffix. A Windows line end may follow the value.
	target_value : Str, Str -> Try(Str, [TargetFailed(Str)])
	target_value = |lines, key| {
		for line in lines.split_on("\n") {
			if line.starts_with("${key}=") {
				return Ok(line.drop_prefix("${key}=").drop_suffix("\r"))
			}
		}
		Err(TargetFailed("roc scripts/build.roc target printed no ${key}"))
	}

	## The words of RUN_PREFIX, split on spaces and tabs as the shell splits
	## an unquoted value.
	prefix_words : Str -> List(Str)
	prefix_words = |prefix|
		prefix
			.split_on("\t")
			.join_map(|part| part.split_on(" "))
			.keep_if(|word| !word.is_empty())
}

# Connects, drives and waits for the exit. The Bridge goes out of scope before
# the wait, so its socket is closed while the game exits.
drive_game! : Checks.Io(conn), { started : Checks.Game, port : U16, drive! : Driver.Bridge(conn) => Try(a, [..err]) } => Try(a, [NoFreePort(Str), StartFailed(Str), ConnectFailed(Str), GaveUp(Str), GameLost(Str), NoExit(Str), CheckFailed(Str), ..err])
drive_game! = |io, { started, port, drive! }| {
	value = connect_and_drive!(io, { started, port, drive! })?
	deadline = (io.driver.now_millis!)() + 60_000
	code = wait_for_exit!(io, { started, deadline })?
	Checks.checker(io.line!)(code == 0, "the game exited with code ${code.to_str()}")?
	Ok(value)
}

connect_and_drive! : Checks.Io(conn), { started : Checks.Game, port : U16, drive! : Driver.Bridge(conn) => Try(a, [..err]) } => Try(a, [NoFreePort(Str), StartFailed(Str), ConnectFailed(Str), GaveUp(Str), GameLost(Str), NoExit(Str), CheckFailed(Str), ..err])
connect_and_drive! = |io, { started, port, drive! }| {
	keep_trying! = || match (started.poll!)() {
		Running => KeepTrying
		Exited(code) => GiveUp("the game exited with code ${code.to_str()} before the Bridge connected")
		Lost(why) => GiveUp(why)
	}
	bridge = Driver.connect!(io.driver, { port, wait_millis: 120_000, keep_trying! })?
	drive!(bridge)
}

wait_for_exit! : Checks.Io(conn), { started : Checks.Game, deadline : U64 } => Try(I32, [GameLost(Str), NoExit(Str)])
wait_for_exit! = |io, { started, deadline }| {
	while Bool.True {
		match (started.poll!)() {
			Exited(code) => {
				return Ok(code)
			}
			Lost(why) => {
				return Err(GameLost(why))
			}
			Running => {
				if (io.driver.now_millis!)() >= deadline {
					return Err(NoExit("the game did not exit within 60 s after the drive"))
				}
				(io.driver.sleep_millis!)(100)
			}
		}
	}
}

# The start of a value's text, short enough for an error line.
short_text : JsonValue -> Str
short_text = |value| {
	bytes = value.to_compact_str().to_utf8()
	if (bytes.len() > 400) "${Str.from_utf8_lossy(bytes.take_first(400))}..." else Str.from_utf8_lossy(bytes)
}

minus : Checks.Vec3, Checks.Vec3 -> Checks.Vec3
minus = |a, b| { x: a.x - b.x, y: a.y - b.y, z: a.z - b.z }

dot : Checks.Vec3, Checks.Vec3 -> F64
dot = |a, b| a.x * b.x + a.y * b.y + a.z * b.z

cross : Checks.Vec3, Checks.Vec3 -> Checks.Vec3
cross = |a, b| { x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x }

unit : Checks.Vec3 -> Checks.Vec3
unit = |a| {
	length = dot(a, a).sqrt()
	{ x: a.x / length, y: a.y / length, z: a.z / length }
}

## A camera 5 units back on z sees the origin in the middle, a point one unit
## right of it to the right, and a point one unit up above it. The pixel is
## truncated, so 215.99... gives 215.
expect {
	camera = { eye: { x: 0, y: 0, z: 5 }, target: { x: 0, y: 0, z: 0 }, up: { x: 0, y: 1, z: 0 }, fov_y: F64.pi / 2 }
	pixel = |point| Checks.project(camera, { point, width: 960, height: 540 })
	actual = [pixel({ x: 0, y: 0, z: 0 }), pixel({ x: 1, y: 0, z: 0 }), pixel({ x: 0, y: 1, z: 0 }), pixel({ x: -1, y: -1, z: 0 })]
	actual == [{ x: 480, y: 270 }, { x: 534, y: 270 }, { x: 480, y: 215 }, { x: 426, y: 324 }]
}

## camera_of and vec3_of read a scene reply's camera, with integer or fraction numbers.
expect {
	text = "{\"eye\":{\"x\":0,\"y\":2.5,\"z\":6},\"target\":{\"x\":0,\"y\":0,\"z\":0},\"up\":{\"x\":0,\"y\":1,\"z\":0},\"fov_y\":0.8}"
	camera = JsonValue.parse(text).map_ok(Checks.camera_of)
	camera == Ok(Ok({ eye: { x: 0, y: 2.5, z: 6 }, target: { x: 0, y: 0, z: 0 }, up: { x: 0, y: 1, z: 0 }, fov_y: 0.8 }))
}

## A pos with a missing axis is not a Vec3.
expect JsonValue.parse("{\"x\":1,\"y\":2}").map_ok(Checks.vec3_of) == Ok(Err(NotVec3("{\"x\":1,\"y\":2}")))

## The target lines give the suffix and the Odin linker, and a missing key fails.
expect {
	lines = "target=x64win\r\nsuffix=.exe\r\nhost_lib=platform/targets/x64win/host.lib\r\nodin_linker=msvc\r\n"
	[Checks.target_value(lines, "suffix"), Checks.target_value(lines, "odin_linker"), Checks.target_value("target=arm64mac\n", "suffix")] == [Ok(".exe"), Ok("msvc"), Err(TargetFailed("roc scripts/build.roc target printed no suffix"))]
}

## An empty odin_linker gives an empty value.
expect Checks.target_value("suffix=.bin\nodin_linker=\n", "odin_linker") == Ok("")

## failure_text gives a check's message, the refused reply, or the inspected error.
expect {
	problems = [CheckFailed("lamp lost"), GaveUp("the game exited"), Refused({ line: "{\"ok\":false}", value: JsonValue.Null }), BadReply("x")]
	problems.map(Checks.failure_text) == ["lamp lost", "the game exited", "the host refused a request: {\"ok\":false}", "BadReply(\"x\")"]
}

## pixel_at reads the RGB of a pixel and black outside the image.
expect {
	image = { width: 2, height: 1, pixels: [10, 20, 30, 255, 40, 50, 60, 255] }
	[Checks.pixel_at(image, { x: 1, y: 0 }), Checks.pixel_at(image, { x: 2, y: 0 }), Checks.pixel_at(image, { x: 0, y: -1 })] == [{ r: 40, g: 50, b: 60 }, { r: 0, g: 0, b: 0 }, { r: 0, g: 0, b: 0 }]
}

## patch_mean averages the 3 by 3 pixels around the centre, with black outside the image.
expect {
	white = [255, 255, 255, 255]
	black = [0, 0, 0, 255]
	image = { width: 3, height: 3, pixels: List.join([white, black, black, black, white, black, black, black, white]) }
	[Checks.patch_mean(image, { centre: { x: 1, y: 1 }, radius: 1 }), Checks.patch_mean(image, { centre: { x: 0, y: 0 }, radius: 1 }), Checks.patch_mean(image, { centre: { x: 2, y: 2 }, radius: 0 })] == [{ r: 85, g: 85, b: 85 }, { r: 510 / 9, g: 510 / 9, b: 510 / 9 }, { r: 255, g: 255, b: 255 }]
}

## A log with a sokol error or panic line has graphics errors.
expect ["[sg][error] pipeline", "x\n[sg][panic] y", "[sg][warning] slow", ""].map(Checks.has_graphics_errors) == [Bool.True, Bool.True, Bool.False, Bool.False]

## field names the path it could not find, and number_at a value that is not a number.
expect {
	value = JsonValue.parse("{\"a\":{\"b\":1,\"c\":\"x\",\"d\":[2]}}") ?? JsonValue.Null
	actual = [Checks.number_at(value, ["a", "b"]), Checks.number_at(value, ["a", "c"]), Checks.number_at(value, ["a", "e"])]
	expected = [Ok(1), Err(NoField("a.c is not a number in {\"a\":{\"b\":1,\"c\":\"x\",\"d\":[2]}}")), Err(NoField("no a.e in {\"a\":{\"b\":1,\"c\":\"x\",\"d\":[2]}}"))]
	actual == expected and Checks.items_at(value, ["a", "d"]).map_ok(|items| items.len()) == Ok(1)
}

## RUN_PREFIX splits into words as the shell splits an unquoted value.
expect Checks.prefix_words("  timeout 600  xvfb-run -a\tenv A=1 ") == ["timeout", "600", "xvfb-run", "-a", "env", "A=1"]

## An empty RUN_PREFIX adds no words.
expect Checks.prefix_words("") == []
