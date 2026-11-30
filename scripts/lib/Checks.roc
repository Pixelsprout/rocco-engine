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
	## ROCCO_BRIDGE set to port, after the words of prefix and before args,
	## and its stdout and stderr go to the file log.
	Launch : { prefix : List(Str), binary : Str, dir : Str, args : List(Str), port : U16, log : Str }

	## A started game. stop! kills it if it still runs, and waits for it.
	Game : { poll! : () => [Running, Exited(I32), Lost(Str)], stop! : () => {} }

	## One run of a game in examples/, such as tutorial/03-moving. The game's
	## log goes to <log_dir>/<name>.log. drive! gets the Bridge once it
	## connects, and must end the run, such as with Quit.
	Run(conn, err) : { game : Str, suffix : Str, log_dir : Str, drive! : Driver.Bridge(conn) => Try({}, [..err]) }

	## One run of any game binary, as Launch gives binary, dir and args. The
	## run prints label first, and gives what drive! gives.
	Start(conn, a, err) : { label : Str, binary : Str, dir : Str, args : List(Str), log : Str, drive! : Driver.Bridge(conn) => Try(a, [..err]) }

	Vec3 : { x : F64, y : F64, z : F64 }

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

	## The file name ending of a linked game on this machine, such as ".bin".
	binary_suffix! : Io(conn) => Try(Str, [TargetFailed(Str)])
	binary_suffix! = |io| target_value((io.target!)()?, "suffix")

	## The flags to add to each `odin build` of an executable on this machine.
	odin_link_flags! : Io(conn) => Try(List(Str), [TargetFailed(Str)])
	odin_link_flags! = |io| {
		linker = target_value((io.target!)()?, "odin_linker")?
		Ok(if (linker.is_empty()) [] else ["-linker:${linker}"])
	}

	## Starts the game on a free port, drives it, and checks that it exits
	## with 0. RUN_PREFIX wraps the game, such as the xvfb-run line in the
	## Linux image. When a step fails, it stops the game and prints the end
	## of its log on stderr.
	run_game! : Io(conn), Run(conn, err) => Try({}, [NoFreePort(Str), StartFailed(Str), ConnectFailed(Str), GaveUp(Str), GameLost(Str), NoExit(Str), CheckFailed(Str), ..err])
	run_game! = |io, { game, suffix, log_dir, drive! }| {
		name = game.split_on("/").last() ?? game
		dir = "examples/${game}"
		Checks.run!(io, { label: game, binary: "${dir}/${name}${suffix}", dir, args: [], log: "${log_dir}/${name}.log", drive! })
	}

	## Starts a game binary with its arguments on a free port, drives it, and
	## checks that it exits with 0, as run_game! does.
	run! : Io(conn), Start(conn, a, err) => Try(a, [NoFreePort(Str), StartFailed(Str), ConnectFailed(Str), GaveUp(Str), GameLost(Str), NoExit(Str), CheckFailed(Str), ..err])
	run! = |io, { label, binary, dir, args, log, drive! }| {
		port = (io.free_port!)()?
		(io.line!)("== ${label} on Bridge port ${port.to_str()}")
		started = (io.start!)({ prefix: Checks.prefix_words((io.env_var!)("RUN_PREFIX")), binary, dir, args, port, log })?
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

# A key=value line of `roc scripts/build.roc target`. A Windows line end may
# follow the value.
target_value : Str, Str -> Try(Str, [TargetFailed(Str)])
target_value = |lines, key| {
	for line in lines.split_on("\n") {
		if line.starts_with("${key}=") {
			return Ok(line.drop_prefix("${key}=").drop_suffix("\r"))
		}
	}
	Err(TargetFailed("roc scripts/build.roc target printed no ${key}"))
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
	[target_value(lines, "suffix"), target_value(lines, "odin_linker"), target_value("target=arm64mac\n", "suffix")] == [Ok(".exe"), Ok("msvc"), Err(TargetFailed("roc scripts/build.roc target printed no suffix"))]
}

## An empty odin_linker gives an empty value.
expect target_value("suffix=.bin\nodin_linker=\n", "odin_linker") == Ok("")

## RUN_PREFIX splits into words as the shell splits an unquoted value.
expect Checks.prefix_words("  timeout 600  xvfb-run -a\tenv A=1 ") == ["timeout", "600", "xvfb-run", "-a", "env", "A=1"]

## An empty RUN_PREFIX adds no words.
expect Checks.prefix_words("") == []
