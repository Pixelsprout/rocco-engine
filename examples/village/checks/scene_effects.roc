app [main!] {
	io: "../../../scripts/io/main.roc",
	lib: "../../../scripts/lib/main.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
}

import pf.Cmd
import pf.Duration
import pf.Env
import pf.Monotonic
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stderr
import pf.Stdout
import pf.System
import pf.Tcp
import io.BridgeIo
import lib.Driver
import lib.JsonValue

usage =
	\\usage: roc examples/village/checks/scene_effects.roc <out> [--retina-1080 | --hosted-compat] [--movie] [--canopy-only] [--compare-probe <dir>]
	\\
	\\Checks the full-density village effects with bounded native rendering.
	\\Run it from the repository root after `roc scripts/build.roc game village`.
	\\
	\\The first run checks asset readiness, wind, particles, selection
	\\policies, colour, UI and a clean native exit, and writes effects.json in
	\\<out>. A second run in <out>-replay must repeat its images and cameras.
	\\A third run in <out>-seed7 must change the particle source streams.
	\\
	\\  --retina-1080     request 960x540 logical pixels with high DPI
	\\  --hosted-compat   check full-scene compatibility at 960x540; this does
	\\                    not establish 1080p acceptance
	\\  --movie           record an eight-frame route preview; needs ffmpeg
	\\  --canopy-only     stop after the startup and wind checks, with one run
	\\  --compare-probe   record early and later wind results, and require the
	\\                    early probe in <dir> to pass
	\\
	\\ROCCO_RENDER_DIAGNOSTICS=1 makes the game write renderer.jsonl. RUN_PREFIX
	\\wraps each game run, and VILLAGE_SEED_RUN_PREFIX wraps the seed run.
	\\The provenance and scene files need sha256sum and gzip.

Size : { width : U64, height : U64 }

Display : [Strict, Retina, Hosted]

Options : {
	out : Str,
	display : Display,
	movie : [NoMovie, Movie],
	scope : [AllChecks, CanopyOnly],
	probe : [NoProbe, Probe(Str)],
}

# One game process. SeedOnly captures one image after readiness.
Run : {
	out : Path,
	display : Display,
	seed : U64,
	checks : [SeedOnly, CanopyOnly, AllEffects, AllEffectsAndMovie],
	diagnostics : [Diagnostics, NoDiagnostics],
	probe : [NoProbe, Probe(Path)],
}

Log : { out : Path, started : Monotonic }

Session : {
	bridge : Driver.Bridge(Tcp.Connection),
	log : Log,
	diagnostics : [Diagnostics, NoDiagnostics],
	physical : Size,
	logical : Size,
}

source_placements = 1436

warmup_steps = 432

step_chunk = 24

main! : List(OsStr) => Try({}, [Exit(I32)])
main! = |args| match parse(args.map(OsStr.display)) {
	Ok(options) =>
		match check!(options) {
			Ok({}) => Ok({})
			Err(CheckFailed(message)) => {
				Stderr.line!("scene_effects: ${message}") ?? {}
				Err(Exit(1))
			}
			Err(other) => {
				Stderr.line!("scene_effects: ${Str.inspect(other)}") ?? {}
				Err(Exit(1))
			}
		}

	Err(Usage) => {
		Stderr.line!(usage) ?? {}
		Err(Exit(2))
	}
}

parse : List(Str) -> Try(Options, [Usage])
parse = |args| {
	var $out = []
	var $display = Strict
	var $movie = NoMovie
	var $scope = AllChecks
	var $probe = NoProbe
	var $rest = args
	while !$rest.is_empty() {
		match $rest {
			["--retina-1080", .. as tail] => {
				if $display == Hosted {
					return Err(Usage)
				}
				$display = Retina
				$rest = tail
			}
			["--hosted-compat", .. as tail] => {
				if $display == Retina {
					return Err(Usage)
				}
				$display = Hosted
				$rest = tail
			}
			["--movie", .. as tail] => {
				$movie = Movie
				$rest = tail
			}
			["--canopy-only", .. as tail] => {
				$scope = CanopyOnly
				$rest = tail
			}
			["--compare-probe", dir, .. as tail] => {
				$probe = Probe(dir)
				$rest = tail
			}
			[word, .. as tail] => {
				if word.starts_with("-") {
					return Err(Usage)
				}
				$out = $out.append(word)
				$rest = tail
			}
			[] => {}
		}
	}
	match $out {
		[out] => Ok({ out, display: $display, movie: $movie, scope: $scope, probe: $probe })
		_ => Err(Usage)
	}
}

check! : Options => Try({}, _)
check! = |options| {
	root = Env.cwd!()?
	game = root.join("examples").join("village")
	if !(game.join("main.roc").is_file!() ?? Bool.False) {
		return Err(CheckFailed("run this check from the repository root"))
	}
	started = Monotonic.now!()
	out = absolute_text({ root: root.display(), path: options.out })
	probe = match options.probe {
		Probe(dir) => Probe(Path.utf8(absolute_text({ root: root.display(), path: dir })))
		NoProbe => NoProbe
	}
	first_checks = match (options.scope, options.movie) {
		(CanopyOnly, _) => CanopyOnly
		(AllChecks, Movie) => AllEffectsAndMovie
		(AllChecks, NoMovie) => AllEffects
	}
	first = run_once!(
		{ root, game, started },
		{ out: Path.utf8(out), display: options.display, seed: 0, checks: first_checks, diagnostics: Diagnostics, probe },
	)?
	if options.scope == CanopyOnly {
		return Ok({})
	}
	second = run_once!(
		{ root, game, started },
		{ out: Path.utf8("${out}-replay"), display: options.display, seed: 0, checks: AllEffects, diagnostics: NoDiagnostics, probe: NoProbe },
	)?
	ensure(first.get("images") == second.get("images"), "Fixed seeds and inputs must repeat all effect pixels")?
	ensure(first.get("cameras") == second.get("cameras"), "Fixed seeds and inputs must repeat all cameras")?
	ensure(first.get("ready_step") == second.get("ready_step"), "Fixed seeds and inputs must repeat the ready step")?
	alternate = run_once!(
		{ root, game, started },
		{ out: Path.utf8("${out}-seed7"), display: options.display, seed: 7, checks: SeedOnly, diagnostics: NoDiagnostics, probe: NoProbe },
	)?
	ensure(first.get("emitters") != alternate.get("emitters"), "Game seed must change particle source streams")
}

# Runs one game process. The report in effects-partial.json follows each
# step, so a failure keeps the evidence gathered before it.
run_once! : { root : Path, game : Path, started : Monotonic }, Run => Try(JsonValue, _)
run_once! = |{ root, game, started }, run| {
	out = run.out
	out.create_all!()?
	final_file = out.join("effects.json")
	if final_file.exists!()? {
		final_file.delete!()?
	}
	log = { out, started }
	report = initial_report(run)
	progress!(
		log,
		{
			event: "start",
			values: [
				("seed", JsonValue.Int(run.seed.to_i64_wrap())),
				("canopy_only", JsonValue.Bool(run.checks == CanopyOnly)),
				("warmup_steps", report.get("warmup_steps") ?? JsonValue.Null),
			],
		},
	)?
	if run.diagnostics == Diagnostics {
		preserve!(log, { root, game })?
	}
	_ = keep!(log, report)?
	launched = launch!({ log, game, run })?
	outcome = drive!({ log, run, child: launched.child, port: launched.port, report })
	closed = launched.child.close!()
	latest = match outcome {
		Ok(done) => done
		Err(_) => read_json!(out.join("effects-partial.json")) ?? report
	}
	failed = match outcome {
		Ok(_) => latest
		Err(problem) => {
			failure = failure_of(problem)
			progress!(log, { event: "failure", values: members_of(failure) })?
			put(latest, { key: "failure", value: failure })
		}
	}
	compared = match run.probe {
		Probe(dir) => put(failed, { key: "probe_comparison", value: compare_probe!(log, { probe: dir, current: failed })? })
		NoProbe => failed
	}
	_ = keep!(log, compared)?
	_ = outcome?
	closed?
	early_complete = compared.get("probe_comparison").map_ok(|comparison| comparison.get("early_complete") == Ok(JsonValue.Bool(Bool.True)))
	if early_complete == Ok(Bool.False) {
		message = "The early canopy probe must complete all native checks before full-scene acceptance"
		failure = object([("type", JsonValue.String("CheckFailed")), ("message", JsonValue.String(message))])
		_ = keep!(log, put(compared, { key: "failure", value: failure }))?
		progress!(log, { event: "failure", values: members_of(failure) })?
		return Err(CheckFailed(message))
	}
	binary_digest = sha256!(game.join(binary_name(System.target!())))?
	passed = put_all(
		compared,
		[
			("result", JsonValue.String("passed")),
			("native_log_diagnostics", JsonValue.Int(0)),
			("binary_sha256", JsonValue.String(binary_digest)),
		],
	)
	final_file.write_utf8!("${passed.to_pretty_str()}\n")?
	progress!(log, { event: "complete", values: [("ready_step", passed.get("ready_step") ?? JsonValue.Null)] })?
	Ok(passed)
}

launch! : { log : Log, game : Path, run : Run } => Try({ child : Cmd.Child, port : U16 }, _)
launch! = |{ log, game, run }| {
	listener = Tcp.listen!("127.0.0.1", 0, Duration.seconds(5))?
	port = listener.local_port!()?
	prefix_text =
		if run.checks == SeedOnly {
			match Env.var_str!("VILLAGE_SEED_RUN_PREFIX") {
				Ok(text) => text
				Err(VarNotFound(_)) => Env.var_str!("RUN_PREFIX") ?? ""
				Err(other) => return Err(other)
			}
		} else {
			Env.var_str!("RUN_PREFIX") ?? ""
		}
	binary = game.join(binary_name(System.target!())).display()
	words = List.join([prefix_words(prefix_text), [binary], arguments_of(run.display)])
	diagnostics_env = match Env.var_str!("ROCCO_RENDER_DIAGNOSTICS") {
		Ok("1") => [(OsStr.from_str("ROCCO_RENDER_DIAGNOSTICS_PATH"), OsStr.from_str(log.out.join("renderer.jsonl").display()))]
		_ => []
	}
	command = match words {
		[program, .. as rest] => Cmd.new(OsStr.from_str(program)).args(rest.map(OsStr.from_str))
		[] => crash "launch!: the binary is always in the words"
	}
	child = command
		.cwd(game)
		.env("ROCCO_BRIDGE", "${port.to_str()}")
		.env("ROCCO_SEED", "${run.seed.to_str()}")
		.env("ROCCO_EXIT_AFTER_FRAMES", "20000")
		.envs(diagnostics_env)
		.stdout(File(log.out.join("host.log"), Truncate, {}))
		.stderr(MergeWithStdout)
		.spawn!()?
	Ok({ child, port })
}

drive! : { log : Log, run : Run, child : Cmd.Child, port : U16, report : JsonValue } => Try(JsonValue, _)
drive! = |{ log, run, child, port, report }| {
	keep_trying! = || match child.poll!() {
		Ok(Running) => KeepTrying
		Ok(Finished(output)) => GiveUp("the game exited first: ${Str.inspect(output.status)}")
		Err(problem) => GiveUp(Str.inspect(problem))
	}
	bridge = Driver.connect!(BridgeIo.io, { port, wait_millis: 60_000, keep_trying! })?
	session = { bridge, log, diagnostics: run.diagnostics, physical: physical_of(run.display), logical: logical_of(run.display) }
	hello = Driver.send!(bridge, Hello({}))?.value
	var $report = keep!(log, put(report, { key: "hello", value: hello }))?
	progress!(log, { event: "connected", values: [("hello", hello)] })?
	initial = scene!(bridge)?
	ensure(nodes_of(initial).is_empty() and !ui_of(initial).is_empty(), "Startup must show loading feedback and no nodes")?
	var $ready_step = 0
	var $scene = initial
	while nodes_of($scene).is_empty() {
		if $ready_step == 128 {
			return Err(CheckFailed("Full village readiness timed out"))
		}
		$ready_step = $ready_step + 1
		send_all!(bridge, [Step({})])?
		$scene = scene!(bridge)?
		if nodes_of($scene).is_empty() {
			if $ready_step % 16 == 0 {
				progress!(log, { event: "loading", values: [("ready_step", JsonValue.Int($ready_step))] })?
			}
			ensure(!ui_of($scene).is_empty(), "Incomplete assets must retain loading feedback")?
		}
	}
	if run.diagnostics == Diagnostics {
		_ = scene_checkpoint!(log, { dir: log.out, name: "ready", reply: Driver.send!(bridge, Scene)?.value })?
	}
	progress!(log, { event: "ready", values: [("ready_step", JsonValue.Int($ready_step))] })?
	check_ready_scene(nodes_of($scene))?
	$report = keep!(
		log,
		put_all(
			$report,
			[
				("ready_step", JsonValue.Int($ready_step)),
				("emitters", JsonValue.Array(Driver.scene_emitters(nodes_of($scene)))),
				("environment", $scene.get("environment") ?? JsonValue.Null),
				("shadow", $scene.get("shadow") ?? JsonValue.Null),
			],
		),
	)?
	if run.checks == SeedOnly {
		send_all!(bridge, [Step({ count: 2 })])?
		$report = snap!(session, { report: $report, name: "seed" })?
	} else {
		send_all!(bridge, [Tell({ port: "view", message: "canopy" }), Step({})])?
		$report = snap!(session, { report: $report, name: "wind-start" })?
		send_all!(bridge, [Step({ count: 2 })])?
		$report = snap!(session, { report: $report, name: "wind-moving" })?
		ensure(image_of($report, "wind-start") != image_of($report, "wind-moving"), "Full-density canopy wind must change pixels")?
		if run.checks != CanopyOnly {
			$report = check_effects!(session, { report: $report, movie: run.checks == AllEffectsAndMovie })?
		}
	}
	send_all!(bridge, [Quit])?
	status = wait_for_exit!(child)?
	ensure(status == Exited(0), "The game must exit with 0, not ${Str.inspect(status)}")?
	problems = log_problems(Str.from_utf8_lossy(log.out.join("host.log").read_bytes!()?))
	ensure(problems.is_empty(), "host.log has native diagnostics:\n${Str.join_with(problems.take_first(20), "\n")}")?
	Ok($report)
}

# The checks after the canopy wind: still wind, the hero warmup, selection
# outlines, colour over the UI, particles and vegetation switches.
check_effects! : Session, { report : JsonValue, movie : Bool } => Try(JsonValue, _)
check_effects! = |session, { report, movie }| {
	bridge = session.bridge
	log = session.log
	var $report = report
	send_all!(bridge, [Tell({ port: "vegetation", message: "wind" }), Step({})])?
	$report = snap!(session, { report: $report, name: "wind-off" })?
	send_all!(bridge, [Step({ count: 2 })])?
	$report = snap!(session, { report: $report, name: "wind-off-later" })?
	ensure(image_of($report, "wind-off") == image_of($report, "wind-off-later"), "Disabled wind must keep the same pixels")?
	send_all!(bridge, [Tell({ port: "vegetation", message: "wind" }), Tell({ port: "view", message: "hero" })])?
	var $completed = 0
	for chunk in chunks(warmup_steps) {
		progress!(log, { event: "warmup-request", values: [("completed", int($completed)), ("total", int(warmup_steps)), ("chunk", int(step_chunk))] })?
		send_all!(bridge, [Step({ count: chunk })])?
		$completed = $completed + chunk
		progress!(log, { event: "warmup-complete", values: [("completed", int($completed)), ("total", int(warmup_steps))] })?
	}
	$report = put_in($report, { group: "cameras", key: "hero", value: scene!(bridge)?.get("camera")? })
	$report = snap!(session, { report: $report, name: "hero" })?
	send_all!(
		bridge,
		[
			Tell({ port: "vegetation", message: "wind" }),
			Tell({ port: "effects", message: "pulse" }),
			Tell({ port: "view", message: "walk" }),
			Step({ count: 2 }),
			Step({ mouse: Moved({ dx: 125.7, dy: 0 }) }),
			Step({ tap: ["Enter"] }),
		],
	)?
	selected = scene!(bridge)?
	group = nodes_of(selected).keep_oks(|node| node.get("Group")).find_first(|candidate| int_at(candidate, "id") == Ok(20))?
	children = group.get("children")?.items()?
	ensure(group.get("selected") == Ok(JsonValue.Bool(Bool.True)) and children.len() > 1, "Group 20 must be selected with its children")?
	ensure(children.all(is_white_tint), "A selected Group keeps each child's white tint")?
	send_all!(bridge, [Tell({ port: "view", message: "square" }), Step({})])?
	outline_camera = scene!(bridge)?.get("camera")?
	$report = put_all($report, [("selected_group", int(20)), ("selected_children", int(children.len()))])
	$report = put_in($report, { group: "cameras", key: "outline", value: outline_camera })
	$report = snap!(session, { report: $report, name: "visible" })?
	send_all!(bridge, [Tell({ port: "effects", message: "through" }), Step({})])?
	ensure(scene!(bridge)?.get("camera") == Ok(outline_camera), "The through policy must keep the outline camera")?
	$report = snap!(session, { report: $report, name: "through" })?
	send_all!(bridge, [Tell({ port: "effects", message: "outline" }), Step({})])?
	$report = snap!(session, { report: $report, name: "outline-off" })?
	physical = session.physical
	minimum = 1000 * physical.width * physical.height // (1920 * 1080)
	policy_changed = changed_pixels!(log.out, ["visible", "through"])?
	outline_changed = changed_pixels!(log.out, ["visible", "outline-off"])?
	$report = keep!(
		log,
		put_all(
			$report,
			[
				("policy_changed_pixels", int(policy_changed)),
				("outline_changed_pixels", int(outline_changed)),
				("minimum_changed_pixels", int(minimum)),
			],
		),
	)?
	ensure(policy_changed > minimum, "The through policy must change more than ${minimum.to_str()} pixels")?
	ensure(outline_changed > minimum, "Turning outlines off must change more than ${minimum.to_str()} pixels")?
	send_all!(bridge, [Tell({ port: "effects", message: "controls" }), Step({})])?
	$report = snap!(session, { report: $report, name: "ui" })?
	send_all!(bridge, [Tell({ port: "effects", message: "colour" }), Step({})])?
	$report = snap!(session, { report: $report, name: "ui-no-colour" })?
	with_colour = Driver.png_rgba(log.out.join("ui.png").read_bytes!()?)?
	without_colour = Driver.png_rgba(log.out.join("ui-no-colour.png").read_bytes!()?)?
	region = ui_region({ physical, logical: session.logical })
	ensure(is_region_same({ first: with_colour, second: without_colour, region }), "Post changed opaque UI pixels")?
	$report = keep!(
		log,
		put_all(
			$report,
			[
				("ui_region", JsonValue.Array([region.x0, region.y0, region.x1, region.y1].map(int))),
				("ui_unchanged_pixels", int((region.x1 - region.x0) * (region.y1 - region.y0))),
			],
		),
	)?
	colour_changed = changed_pixels!(log.out, ["ui", "ui-no-colour"])?
	ensure(colour_changed > minimum, "The colour pass must change more than ${minimum.to_str()} pixels")?
	send_all!(bridge, [Tell({ port: "effects", message: "smoke" }), Step({})])?
	ensure(Driver.scene_emitters(nodes_of(scene!(bridge)?)).len() == 40, "Smoke off must leave 40 Emitters")?
	send_all!(bridge, [Tell({ port: "effects", message: "dust" }), Step({})])?
	ensure(Driver.scene_emitters(nodes_of(scene!(bridge)?)).is_empty(), "Smoke and dust off must leave no Emitters")?
	send_all!(bridge, [Tell({ port: "effects", message: "none" }), Step({}), Tell({ port: "effects", message: "all" }), Step({})])?
	ensure(Driver.scene_emitters(nodes_of(scene!(bridge)?)).len() == 41, "All effects on must give 41 Emitters")?
	send_all!(bridge, [Tell({ port: "vegetation", message: "field" }), Tell({ port: "vegetation", message: "casting" }), Step({})])?
	switched = draws(nodes_of(scene!(bridge)?))
	ensure(switched.len() == 1437 and switched.all(|draw| id_of(draw) < 100 or !casts_shadow(draw)), "Field off must leave 1437 Draws that cast no vegetation shadow")?
	send_all!(bridge, [Tell({ port: "vegetation", message: "field" }), Tell({ port: "vegetation", message: "casting" }), Step({})])?
	restored = draws(nodes_of(scene!(bridge)?))
	ensure(restored.len() > 20000 and restored.all(|draw| id_of(draw) < 100000 or !casts_shadow(draw)), "Field on must restore the field without its shadows")?
	if movie {
		record_route!(session, $report)
	} else {
		Ok($report)
	}
}

# Eight frames at 120-step intervals along the source tour. The movie keeps
# each frame's hash and camera, and the raw frames are removed.
record_route! : Session, JsonValue => Try(JsonValue, _)
record_route! = |session, report| {
	bridge = session.bridge
	send_all!(
		bridge,
		[
			Step({ tap: ["R"] }),
			Tell({ port: "effects", message: "controls" }),
			Tell({ port: "vegetation", message: "wind" }),
			Tell({ port: "view", message: "tour" }),
		],
	)?
	frames = session.log.out.join("route")
	frames.create_all!()?
	var $report = report
	var $route = []
	var $frame = 0
	while $frame < 8 {
		for chunk in chunks(120) {
			send_all!(bridge, [Step({ count: chunk })])?
			{}
		}
		camera = scene!(bridge)?.get("camera")?
		taken = capture!(session, { report: $report, dir: frames, name: frame_name($frame) })?
		$report = taken.report
		$route = $route.append(object([("step", int(($frame + 1) * 120)), ("camera", camera), ("sha256", JsonValue.String(taken.digest))]))
		$frame = $frame + 1
	}
	pattern = frames.join("%04d.png").display()
	movie = session.log.out.join("route.mp4").display()
	Cmd.new("ffmpeg")
		.args(["-y", "-framerate", "1", "-i", pattern, "-c:v", "libx264", "-pix_fmt", "yuv420p", movie].map(OsStr.from_str))
		.stdout(Null)
		.stderr(Null)
		.call!()?
	for image in frames.list!()? {
		if image.display().ends_with(".png") {
			image.delete!()?
		}
	}
	keep!(session.log, put($report, { key: "route_preview", value: JsonValue.Array($route) }))
}

# Captures into report.images.
snap! : Session, { report : JsonValue, name : Str } => Try(JsonValue, _)
snap! = |session, { report, name }| {
	taken = capture!(session, { report, dir: session.log.out, name })?
	keep!(session.log, put_in(taken.report, { group: "images", key: name, value: JsonValue.String(taken.digest) }))
}

# The wind captures record the camera first, since the screenshot op does not step.
capture! : Session, { report : JsonValue, dir : Path, name : Str } => Try({ report : JsonValue, digest : Str }, _)
capture! = |session, { report, dir, name }| {
	with_camera =
		if name == "wind-start" or name == "wind-moving" {
			reply = Driver.send!(session.bridge, Scene)?.value
			if session.diagnostics == Diagnostics {
				_ = scene_checkpoint!(session.log, { dir, name, reply })?
				{}
			}
			put_in(report, { group: "cameras", key: name, value: reply.get("scene")?.get("camera")? })
		} else {
			report
		}
	path = dir.join("${name}.png")
	reply = Driver.send!(session.bridge, Screenshot(path.display()))?.value
	png = Driver.png_size(path.read_bytes!()?)?
	sizes = check_capture({ reply, png, physical: session.physical, logical: session.logical })?
	digest = sha256!(path)?
	sizes_json = [("physical", size_json(sizes.physical)), ("logical", size_json(sizes.logical))]
	captured = put_in(with_camera, { group: "captures", key: name, value: object(sizes_json) })
	Ok({ report: put_all(captured, sizes_json), digest })
}

# The screenshot reply and the PNG must both have the expected sizes.
check_capture : { reply : JsonValue, png : Size, physical : Size, logical : Size } -> Try({ physical : Size, logical : Size }, [CheckFailed(Str)])
check_capture = |{ reply, png, physical, logical }| {
	physical_reply = reply.get("physical").map_ok(size_of) ?? Err(BadSize)
	logical_reply = reply.get("logical").map_ok(size_of) ?? Err(BadSize)
	ensure(physical_reply == Ok(physical), "The screenshot must have ${size_text(physical)} physical pixels: ${reply.to_compact_str()}")?
	ensure(logical_reply == Ok(logical), "The screenshot must have ${size_text(logical)} logical pixels: ${reply.to_compact_str()}")?
	ensure(png == physical, "The PNG must have ${size_text(physical)} pixels, not ${size_text(png)}")?
	Ok({ physical, logical })
}

changed_pixels! : Path, List(Str) => Try(U64, _)
changed_pixels! = |dir, names| match names {
	[first, second] => Driver.png_changed_pixels(dir.join("${first}.png").read_bytes!()?, dir.join("${second}.png").read_bytes!()?)
	_ => crash "changed_pixels!: compares two images"
}

is_region_same : { first : Driver.Image, second : Driver.Image, region : { x0 : U64, y0 : U64, x1 : U64, y1 : U64 } } -> Bool
is_region_same = |{ first, second, region }| {
	row = |image, y| image.pixels.sublist({ start: (y * image.width + region.x0) * 4, len: (region.x1 - region.x0) * 4 })
	rows : List(U64)
	rows = (region.y0).until(region.y1).collect()
	rows.all(|y| row(first, y) == row(second, y))
}

# The UI panel covers logical pixels 40..250 across and 40..75 down.
ui_region : { physical : Size, logical : Size } -> { x0 : U64, y0 : U64, x1 : U64, y1 : U64 }
ui_region = |{ physical, logical }| {
	across = |x| x * physical.width // logical.width
	down = |y| y * physical.height // logical.height
	{ x0: across(40), y0: down(40), x1: across(250), y1: down(75) }
}

# A step count split into Bridge requests of at most step_chunk steps.
chunks : U64 -> List(U64)
chunks = |total| {
	var $left = total
	var $found = []
	while $left > 0 {
		chunk = if ($left < step_chunk) $left else step_chunk
		$found = $found.append(chunk)
		$left = $left - chunk
	}
	$found
}

wait_for_exit! : Cmd.Child => Try(Cmd.ExitStatus, _)
wait_for_exit! = |child| {
	started = Monotonic.now!()
	while Bool.True {
		match child.poll!()? {
			Finished(output) => {
				return Ok(output.status)
			}
			Running => {
				if started.elapsed!().to_seconds() >= 30 {
					return Err(CheckFailed("The game did not exit within 30 seconds of quit"))
				}
				Sleep.millis!(50)?
			}
		}
	}
}

# The lines of host.log that report a native problem.
log_problems : Str -> List(Str)
log_problems = |text| {
	words = ["panic", "[error]", "[warn]", "not in", "failed", "absent", "invalid", "capacity"]
	is_count = |rest| match rest.to_utf8() {
		[digit, ..] => digit >= '0' and digit <= '9'
		[] => Bool.False
	}
	text
		.split_on("\n")
		.keep_if(
			|line| {
				lower = line.with_ascii_lowercased()
				words.any(|word| lower.contains(word)) or lower.split_on("first ").drop_first(1).any(is_count)
			},
		)
}

check_ready_scene : List(JsonValue) -> Try({}, [CheckFailed(Str)])
check_ready_scene = |nodes| {
	placed = draws(nodes)
	source_count = placed.count_if(|draw| id_of(draw) >= 100 and id_of(draw) < 100000)
	field_count = placed.count_if(|draw| id_of(draw) >= 100000)
	ensure(source_count == source_placements, "The scene must hold ${source_placements.to_str()} source Draws, not ${source_count.to_str()}")?
	ensure(field_count > 20000, "The scene must hold more than 20000 field Draws, not ${field_count.to_str()}")?
	ensure(placed.all(|draw| (int_at(draw, "mesh") ?? 0) != 0), "Every Draw must have a mesh")?
	groups = nodes.keep_oks(|node| node.get("Group")).map(|group| int_at(group, "id") ?? -1)
	ensure(groups == [10, 20, 30, 40, 1, 2], "The root Groups must be 10, 20, 30, 40, 1, 2, not ${Str.inspect(groups)}")?
	colliders = nodes.count_if(|node| node.get("Collider").is_ok())
	ensure(colliders == 6, "The scene must hold 6 Colliders, not ${colliders.to_str()}")?
	emitters = Driver.scene_emitters(nodes)
	ensure(emitters.len() == 41, "The scene must hold 41 Emitters, not ${emitters.len().to_str()}")?
	ensure(emitters.all(|emitter| (int_at(emitter, "image") ?? 0) > 0), "Every Emitter must have an image")?
	blends = emitters.map(|emitter| emitter.get("blend").map_ok(|blend| blend.text() ?? "") ?? "")
	ensure(blends.contains("Alpha") and blends.contains("Add") and blends.all(|blend| blend == "Alpha" or blend == "Add"), "The Emitters must blend with Alpha and Add only")
}

# The Draws of a Node tree, depth first through Groups.
draws : List(JsonValue) -> List(JsonValue)
draws = |nodes|
	nodes.fold(
		[],
		|found, node| match node.get("Draw") {
			Ok(draw) => found.append(draw)
			Err(_) => found.concat(draws(node.get("Group").map_ok(|group| group.get("children").map_ok(|list| list.items() ?? []) ?? []) ?? []))
		},
	)

compare_probe! : Log, { probe : Path, current : JsonValue } => Try(JsonValue, _)
compare_probe! = |log, { probe, current }| {
	read_or_empty! = |name| {
		file = probe.join(name)
		if (file.is_file!() ?? Bool.False) read_json!(file) else Ok(object([]))
	}
	comparison = probe_comparison({ probe: probe.display(), previous: read_or_empty!("effects-partial.json")?, successful: read_or_empty!("effects.json")?, current })
	log.out.join("probe-comparison.json").write_utf8!("${comparison.to_pretty_str()}\n")?
	progress!(
		log,
		{
			event: "probe-comparison",
			values: ["early_wind", "later_wind", "disagree"].map(|key| (key, comparison.get(key) ?? JsonValue.Null)),
		},
	)?
	Ok(comparison)
}

# Compares the wind of an early probe run with this run. The early probe is
# complete only when its final report passed with the same images.
probe_comparison : { probe : Str, previous : JsonValue, successful : JsonValue, current : JsonValue } -> JsonValue
probe_comparison = |{ probe, previous, successful, current }| {
	early = wind_result(previous)
	later = wind_result(current)
	early_complete =
		successful.get("result") == Ok(JsonValue.String("passed"))
			and successful.get("native_log_diagnostics") == Ok(JsonValue.Int(0))
			and !is_truthy(previous.get("failure"))
			and !is_truthy(successful.get("failure"))
			and successful.get("images") == previous.get("images")
			and wind_result(successful) == "passed"
	early_failure =
		match previous.get("failure") {
			Ok(failure) => failure
			Err(Missing) =>
				if early_complete {
					JsonValue.Null
				} else {
					object([("type", JsonValue.String("IncompleteProbe")), ("message", JsonValue.String("The early probe has no matching successful final native report"))])
				}
		}
	later_images = match current.get("images") {
		Ok(JsonValue.Object(members)) => JsonValue.Object(members.keep_if(|member| member.key.starts_with("wind-")))
		_ => object([])
	}
	object([
		("probe", JsonValue.String(probe)),
		("early_wind", JsonValue.String(early)),
		("later_wind", JsonValue.String(later)),
		("early_complete", JsonValue.Bool(early_complete)),
		("disagree", JsonValue.Bool(early != later)),
		("early_ready_step", previous.get("ready_step") ?? JsonValue.Null),
		("later_ready_step", current.get("ready_step") ?? JsonValue.Null),
		("early_images", previous.get("images") ?? object([])),
		("later_images", later_images),
		("early_failure", early_failure),
		("later_failure", current.get("failure") ?? JsonValue.Null),
	])
}

wind_result : JsonValue -> Str
wind_result = |report| match (image_of(report, "wind-start"), image_of(report, "wind-moving")) {
	(Ok(start), Ok(moving)) => if (start != moving) "passed" else "failed"
	_ => "unavailable"
}

# Copies the binary and the generated shaders, and records the hash of every
# input, so a failed run can be compared with a passing one.
preserve! : Log, { root : Path, game : Path } => Try({}, _)
preserve! = |log, { root, game }| {
	destination = log.out.join("provenance")
	destination.create_all!()?
	target = System.target!()
	binary = game.join(binary_name(target))
	binary.copy!(destination.join(binary_name(target)))?
	shader_dir = game.join("assets").join("shaders")
	shader_names = relative_files!(shader_dir)?
	shader_digests = sha256_all!(shader_dir, shader_names)?
	for name in shader_names {
		copy = destination.join("shaders").join(name)
		match copy.parent() {
			Ok(parent) => parent.create_all!()?
			Err(NoParent) => {}
		}
		shader_dir.join(name).copy!(copy)?
	}
	generated = file_records!(shader_dir, { names: shader_names, digests: shader_digests })?
	asset_names = relative_files!(game.join("assets"))?.drop_if(|name| name.starts_with("shaders/")).map(|name| "assets/${name}")
	assets = file_records!(game, { names: asset_names, digests: sha256_all!(game, asset_names)? })?
	library_dir = root.join("platform").join("targets").join(target_dir(target))
	var $library_names = []
	for entry in library_dir.list!()? {
		if entry.is_file!()? {
			$library_names = $library_names.append(entry.filename()?.display())
		}
	}
	libraries = file_records!(library_dir, { names: $library_names, digests: sha256_all!(library_dir, $library_names)? })?
	source_names = relative_files!(game)?
		.drop_if(|name| name.split_on("/").contains("assets"))
		.keep_if(|name| [".roc", ".glsl", ".json", ".py"].any(|suffix| name.ends_with(suffix)))
	sources = JsonValue.Object(source_names.map2(sha256_all!(game, source_names)?, |key, digest| { key, value: JsonValue.String(digest) }))
	environment_keys = ["ROCCO_SHDC", "LIBGL_ALWAYS_SOFTWARE", "GITHUB_SHA", "GITHUB_RUN_ID", "RUNNER_OS", "RUNNER_ARCH"]
	var $environment = []
	for key in environment_keys {
		match Env.var_str!(OsStr.from_str(key)) {
			Ok(value) => {
				$environment = $environment.append((key, JsonValue.String(value)))
			}
			Err(_) => {}
		}
	}
	var $commands = []
	for words in runtime_commands({ root: root.display(), target }) {
		$commands = $commands.append(run_command!(words))
	}
	runtime = object([
		("system", JsonValue.String(Str.inspect(target.os()))),
		("machine", JsonValue.String(Str.inspect(target.arch()))),
		("run_prefix", JsonValue.String(Env.var_str!("RUN_PREFIX") ?? "")),
		("environment", object($environment)),
		("commands", JsonValue.Array($commands)),
	])
	destination.join("runtime.json").write_utf8!("${runtime.to_pretty_str()}\n")?
	binary_digest = sha256!(binary)?
	binary_record = object([("name", JsonValue.String(binary_name(target))), ("bytes", int(binary.size_in_bytes!()?)), ("sha256", JsonValue.String(binary_digest))])
	inputs = object([("binary", binary_record), ("generated", generated), ("assets", assets), ("libraries", libraries), ("sources", sources)])
	destination.join("inputs.json").write_utf8!("${inputs.to_pretty_str()}\n")?
	build = read_json!(shader_dir.join("build.json"))?
	shader_packages = build.get("assets")?.items()?
	ensure(shader_packages.len() == 5, "build.json must list 5 shader packages: ${build.to_compact_str()}")?
	for shader_package in shader_packages {
		file = shader_package.get("file")?
		recorded = generated.get(file.text()?).map_ok(|record| record.get("sha256")) ?? Err(Missing)
		ensure(recorded == shader_package.get("sha256"), "The shader package ${file.to_compact_str()} differs from build.json")?
	}
	progress!(
		log,
		{
			event: "provenance",
			values: [("binary_sha256", JsonValue.String(binary_digest)), ("shader_packages", int(shader_packages.len())), ("source_assets", int(asset_names.len()))],
		},
	)
}

runtime_commands : { root : Str, target : System.Target } -> List(List(Str))
runtime_commands = |{ root, target }| {
	common = [["odin", "version"], ["roc", "version"], ["git", "-C", root, "rev-parse", "HEAD"]]
	own = match target.os() {
		MacOS(_) => [["sw_vers"], ["system_profiler", "SPDisplaysDataType", "-json", "-detailLevel", "mini"], ["xcrun", "clang", "--version"]]
		Linux(_) => [["uname", "-a"], ["sh", "-c", "dpkg-query -W 'libgl1-mesa-dri' 'libglx-mesa0' 'mesa-vulkan-drivers'"]]
		Windows(_) => [["powershell", "-NoProfile", "-Command", "Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,AdapterRAM | ConvertTo-Json"]]
	}
	List.join([common, own])
}

run_command! : List(Str) => JsonValue
run_command! = |words| {
	command = JsonValue.Array(words.map(|word| JsonValue.String(word)))
	result = match words {
		[program, .. as rest] =>
			Cmd.new(OsStr.from_str(program))
				.args(rest.map(OsStr.from_str))
				.stderr(MergeWithStdout)
				.timeout(Duration.seconds(15))
				.run!()
		[] => crash "run_command!: each command has a program"
	}
	match result {
		Ok(output) => {
			code = match output.status {
				Exited(number) => number
				Signaled(signal) => -signal
			}
			text = Str.from_utf8_lossy(output.stdout_bytes.take_first(65536))
			object([("command", command), ("returncode", JsonValue.Int(code.to_i64())), ("output", JsonValue.String(text))])
		}
		Err(problem) => object([("command", command), ("error", JsonValue.String(Str.inspect(problem)))])
	}
}

# Writes the whole scene reply as gzip, and a summary beside it.
scene_checkpoint! : Log, { dir : Path, name : Str, reply : JsonValue } => Try(JsonValue, _)
scene_checkpoint! = |log, { dir, name, reply }| {
	scene = reply.get("scene")?
	nodes = nodes_of(scene)
	placed = draws(nodes)
	file = dir.join("${name}-scene.json")
	file.write_utf8!(reply.to_compact_str())?
	Cmd.new("gzip").args(["-f", "-n", file.display()].map(OsStr.from_str)).call!()?
	steps = reply.get("steps") ?? JsonValue.Null
	camera = scene.get("camera") ?? JsonValue.Null
	summary = object([
		("steps", steps),
		("camera", camera),
		("environment", scene.get("environment") ?? JsonValue.Null),
		("shadow", scene.get("shadow") ?? JsonValue.Null),
		("draws", int(placed.len())),
		("meshes", tally(placed.map(|draw| draw.get("mesh").map_ok(JsonValue.to_compact_str) ?? "null"))),
		("root_nodes", tally(nodes.map(first_key))),
		("emitters", int(Driver.scene_emitters(nodes).len())),
		("first_draws", JsonValue.Array(placed.take_first(3))),
		("source_draws", int(placed.count_if(|draw| id_of(draw) >= 100 and id_of(draw) < 100000))),
		("field_draws", int(placed.count_if(|draw| id_of(draw) >= 100000))),
	])
	file.write_utf8!("${summary.to_pretty_str()}\n")?
	progress!(log, { event: "scene", values: [("name", JsonValue.String(name)), ("steps", steps), ("draws", int(placed.len())), ("camera", camera)] })?
	Ok(summary)
}

# Counts each word, in the order the words first appear.
tally : List(Str) -> JsonValue
tally = |words| {
	counts = words.fold(
		[],
		|found, word|
			if found.any(|member| member.key == word) {
				found.map(|member| if (member.key == word) { key: word, count: member.count + 1 } else member)
			} else {
				found.append({ key: word, count: 1 })
			},
	)
	JsonValue.Object(counts.map(|{ key, count }| { key, value: int(count) }))
}

first_key : JsonValue -> Str
first_key = |node| match node {
	JsonValue.Object([first, ..]) => first.key
	_ => "?"
}

# A record of bytes and sha256 for each file, keyed by its name.
file_records! : Path, { names : List(Str), digests : List(Str) } => Try(JsonValue, _)
file_records! = |dir, { names, digests }| {
	var $records = []
	for (name, digest) in names.map2(digests, |left, right| (left, right)) {
		bytes = dir.join(name).size_in_bytes!()?
		$records = $records.append({ key: name, value: object([("bytes", int(bytes)), ("sha256", JsonValue.String(digest))]) })
	}
	Ok(JsonValue.Object($records))
}

# The files under dir, with / between folders, sorted by name.
relative_files! : Path => Try(List(Str), _)
relative_files! = |dir| {
	var $found = []
	for entry in dir.list!()? {
		name = entry.filename()?.display()
		if entry.is_dir!()? {
			$found = $found.concat(relative_files!(entry)?.map(|inner| "${name}/${inner}"))
		} else if entry.is_file!()? {
			$found = $found.append(name)
		}
	}
	Ok($found.sort_with(compare_names))
}

sha256! : Path => Try(Str, _)
sha256! = |file| {
	dir = file.parent() ? |_| CheckFailed("sha256!: ${file.display()} has no folder")
	digests = sha256_all!(dir, [file.filename()?.display()])?
	digests.first().map_err(|_| CheckFailed("sha256sum printed nothing for ${file.display()}"))
}

# basic-cli has no SHA-256, so this runs sha256sum once for many files.
sha256_all! : Path, List(Str) => Try(List(Str), _)
sha256_all! = |dir, names| {
	if names.is_empty() {
		return Ok([])
	}
	text = Cmd.new("sha256sum").args(names.map(OsStr.from_str)).cwd(dir).output_limit(NoLimit).capture!()?
	digests = text.split_on("\n").keep_if(|line| !line.is_empty()).map(|line| Str.from_utf8_lossy(line.to_utf8().take_first(64)))
	if digests.len() == names.len() {
		Ok(digests)
	} else {
		Err(CheckFailed("sha256sum printed ${digests.len().to_str()} digests for ${names.len().to_str()} files"))
	}
}

progress! : Log, { event : Str, values : List((Str, JsonValue)) } => Try({}, _)
progress! = |log, { event, values }| {
	seconds = log.started.elapsed!().to_millis().to_f64() / 1000
	row = object(List.join([[("event", JsonValue.String(event)), ("monotonic_seconds", JsonValue.Float(seconds))], values])).to_compact_str()
	log.out.join("progress.jsonl").append_utf8!("${row}\n")?
	Stdout.line!("[village-probe] ${row}")
}

# Writes the report to effects-partial.json and gives it back.
keep! : Log, JsonValue => Try(JsonValue, _)
keep! = |log, report| {
	log.out.join("effects-partial.json").write_utf8!("${report.to_pretty_str()}\n")?
	Ok(report)
}

read_json! : Path => Try(JsonValue, _)
read_json! = |file| JsonValue.parse(file.read_utf8!()?)

send_all! : Driver.Bridge(Tcp.Connection), List(Driver.Op) => Try({}, _)
send_all! = |bridge, ops| {
	for op in ops {
		_ = Driver.send!(bridge, op)?
		{}
	}
	Ok({})
}

scene! : Driver.Bridge(Tcp.Connection) => Try(JsonValue, _)
scene! = |bridge| Driver.send!(bridge, Scene)?.value.get("scene")

initial_report : Run -> JsonValue
initial_report = |run| {
	quick = run.checks == SeedOnly or run.checks == CanopyOnly
	evidence_mode = match run.display {
		Hosted => "hosted-compat-960"
		Retina => "strict-1080-retina"
		Strict => "strict-1080"
	}
	object([
		("seed", int(run.seed)),
		("full_density", int(22000)),
		("source_placements", int(source_placements)),
		("warmup_steps", int(if (quick) 0 else warmup_steps)),
		("evidence_mode", JsonValue.String(evidence_mode)),
		("expected_physical", size_json(physical_of(run.display))),
		("expected_logical", size_json(logical_of(run.display))),
		("captures", object([])),
		("cameras", object([])),
		("images", object([])),
		("diagnostics", JsonValue.Bool(run.diagnostics == Diagnostics)),
		("canopy_only", JsonValue.Bool(run.checks == CanopyOnly)),
	])
}

failure_of : _ -> JsonValue
failure_of = |problem| {
	(kind, message) = match problem {
		CheckFailed(text) => ("CheckFailed", text)
		other => ("Error", Str.inspect(other))
	}
	object([("type", JsonValue.String(kind)), ("message", JsonValue.String(message))])
}

physical_of : Display -> Size
physical_of = |display| match display {
	Hosted => { width: 960, height: 540 }
	Retina | Strict => { width: 1920, height: 1080 }
}

logical_of : Display -> Size
logical_of = |display| match display {
	Hosted | Retina => { width: 960, height: 540 }
	Strict => { width: 1920, height: 1080 }
}

arguments_of : Display -> List(Str)
arguments_of = |display| match display {
	Hosted => ["--hosted-compat"]
	Retina => ["--retina-1080"]
	Strict => []
}

binary_name : System.Target -> Str
binary_name = |target| match target.os() {
	Windows(_) => "village.exe"
	Linux(_) => "village_linux.bin"
	MacOS(_) => "village.bin"
}

target_dir : System.Target -> Str
target_dir = |target| match target.os() {
	Windows(_) => "x64win"
	Linux(_) => "x64glibc"
	MacOS(_) => "arm64mac"
}

# RUN_PREFIX splits on spaces and tabs, as an unquoted shell value does.
prefix_words : Str -> List(Str)
prefix_words = |text| text.replace_each("\t", " ").split_on(" ").keep_if(|word| !word.is_empty())

absolute_text : { root : Str, path : Str } -> Str
absolute_text = |{ root, path }| {
	trimmed = if (path.ends_with("/") and path != "/") path.drop_suffix("/") else path
	is_absolute = match trimmed.to_utf8() {
		['/', ..] | ['\\', ..] => Bool.True
		[_, ':', ..] => Bool.True
		_ => Bool.False
	}
	if (is_absolute) trimmed else "${root}/${trimmed}"
}

frame_name : U64 -> Str
frame_name = |frame| {
	digits = frame.to_str()
	"${"0".repeat(4 - digits.count_utf8_bytes().min(4))}${digits}"
}

ensure : Bool, Str -> Try({}, [CheckFailed(Str)])
ensure = |condition, message| if (condition) Ok({}) else Err(CheckFailed(message))

object : List((Str, JsonValue)) -> JsonValue
object = |pairs| JsonValue.Object(pairs.map(|(key, value)| { key, value }))

members_of : JsonValue -> List((Str, JsonValue))
members_of = |value| match value {
	JsonValue.Object(members) => members.map(|{ key, value: member }| (key, member))
	_ => []
}

int : U64 -> JsonValue
int = |number| JsonValue.Int(number.to_i64_wrap())

# Sets key, in place when the object has it, as a Python dict does.
put : JsonValue, { key : Str, value : JsonValue } -> JsonValue
put = |target, { key, value }| match target {
	JsonValue.Object(members) =>
		if members.any(|member| member.key == key) {
			JsonValue.Object(members.map(|member| if (member.key == key) { key, value } else member))
		} else {
			JsonValue.Object(members.append({ key, value }))
		}

	_ => object([(key, value)])
}

put_all : JsonValue, List((Str, JsonValue)) -> JsonValue
put_all = |target, pairs| pairs.fold(target, |acc, (key, value)| put(acc, { key, value }))

put_in : JsonValue, { group : Str, key : Str, value : JsonValue } -> JsonValue
put_in = |target, { group, key, value }| put(target, { key: group, value: put(target.get(group) ?? object([]), { key, value }) })

image_of : JsonValue, Str -> Try(JsonValue, [Missing])
image_of = |report, name| report.get("images")?.get(name)

nodes_of : JsonValue -> List(JsonValue)
nodes_of = |scene| scene.get("nodes").map_ok(|nodes| nodes.items() ?? []) ?? []

ui_of : JsonValue -> List(JsonValue)
ui_of = |scene| scene.get("ui").map_ok(|ui| ui.items() ?? []) ?? []

int_at : JsonValue, Str -> Try(I64, [Missing, NotInt])
int_at = |value, key| match value.get(key)? {
	JsonValue.Int(number) => Ok(number)
	_ => Err(NotInt)
}

id_of : JsonValue -> I64
id_of = |draw| int_at(draw, "id") ?? -1

casts_shadow : JsonValue -> Bool
casts_shadow = |draw| draw.get("casts_shadow") == Ok(JsonValue.Bool(Bool.True))

is_white_tint : JsonValue -> Bool
is_white_tint = |child| {
	number = |value| match value {
		JsonValue.Int(whole) => Ok(whole.to_f64())
		JsonValue.Float(real) => Ok(real)
		_ => Err(NotNumber)
	}
	tint = child.get("Draw").map_ok(|draw| draw.get("tint")) ?? Err(Missing)
	match tint {
		Ok(JsonValue.Object(members)) => members.len() == 3 and ["r", "g", "b"].all(|channel| members.any(|member| member.key == channel and number(member.value) == Ok(1.0)))
		_ => Bool.False
	}
}

is_truthy : Try(JsonValue, [Missing]) -> Bool
is_truthy = |found| match found {
	Ok(JsonValue.Null) | Ok(JsonValue.Bool(Bool.False)) | Err(Missing) => Bool.False
	Ok(JsonValue.Object([])) | Ok(JsonValue.Array([])) | Ok(JsonValue.String("")) => Bool.False
	Ok(_) => Bool.True
}

size_json : Size -> JsonValue
size_json = |{ width, height }| JsonValue.Array([int(width), int(height)])

size_of : JsonValue -> Try(Size, [BadSize])
size_of = |value| match value {
	JsonValue.Array([JsonValue.Int(width), JsonValue.Int(height)]) if width >= 0 and height >= 0 => Ok({ width: width.to_u64_wrap(), height: height.to_u64_wrap() })
	_ => Err(BadSize)
}

size_text : Size -> Str
size_text = |{ width, height }| "${width.to_str()}x${height.to_str()}"

# Str has no ordering, so this compares the UTF-8 bytes.
compare_names : Str, Str -> [Before, Same, After]
compare_names = |left, right| compare_bytes(left.to_utf8(), right.to_utf8())

compare_bytes : List(U8), List(U8) -> [Before, Same, After]
compare_bytes = |left, right| match (left, right) {
	([], []) => Same
	([], _) => Before
	(_, []) => After
	([left_first, .. as left_rest], [right_first, .. as right_rest]) =>
		if left_first < right_first {
			Before
		} else if left_first > right_first {
			After
		} else {
			compare_bytes(left_rest, right_rest)
		}
}

## The UI panel spans logical pixels 40..250 by 40..75, scaled to physical pixels.
expect {
	actual = [
		ui_region({ physical: { width: 960, height: 540 }, logical: { width: 960, height: 540 } }),
		ui_region({ physical: { width: 1920, height: 1080 }, logical: { width: 1920, height: 1080 } }),
		ui_region({ physical: { width: 1920, height: 1080 }, logical: { width: 960, height: 540 } }),
	]
	actual == [{ x0: 40, y0: 40, x1: 250, y1: 75 }, { x0: 40, y0: 40, x1: 250, y1: 75 }, { x0: 80, y0: 80, x1: 500, y1: 150 }]
}

## The flags set the display, movie, scope and probe; the out folder is required.
expect {
	actual =
		\\default: ${Str.inspect(parse(["out"]))}
		\\all: ${Str.inspect(parse(["--retina-1080", "out", "--movie", "--canopy-only", "--compare-probe", "early"]))}
		\\hosted: ${Str.inspect(parse(["out", "--hosted-compat"]).map_ok(|options| options.display))}
		\\both displays: ${Str.inspect(parse(["out", "--hosted-compat", "--retina-1080"]))}
		\\no out: ${Str.inspect(parse(["--movie"]))}
		\\two outs: ${Str.inspect(parse(["a", "b"]))}
		\\unknown flag: ${Str.inspect(parse(["out", "--fast"]))}
		\\probe without dir: ${Str.inspect(parse(["out", "--compare-probe"]))}
	expected =
		\\default: Ok({ display: Strict, movie: NoMovie, out: "out", probe: NoProbe, scope: AllChecks })
		\\all: Ok({ display: Retina, movie: Movie, out: "out", probe: Probe("early"), scope: CanopyOnly })
		\\hosted: Ok(Hosted)
		\\both displays: Err(Usage)
		\\no out: Err(Usage)
		\\two outs: Err(Usage)
		\\unknown flag: Err(Usage)
		\\probe without dir: Err(Usage)
	actual == expected
}

## Bounded advances keep the step total in requests of 1 to 24 steps.
expect {
	totals = [0, 24, 120, 424, 432, 565, 600]
	is_bounded = |total| {
		parts = chunks(total)
		parts.fold(0, |sum, part| sum + part) == total and parts.all(|part| part > 0 and part <= 24)
	}
	totals.all(is_bounded) and chunks(565).len() == 24 and chunks(565).last() == Ok(13)
}

## A capture records the sizes when the reply and the PNG match the display.
expect {
	reply = JsonValue.parse("{\"ok\":true,\"physical\":[960,540],\"logical\":[960,540]}") ?? JsonValue.Null
	compat = { width: 960, height: 540 }
	check_capture({ reply, png: compat, physical: compat, logical: compat }) == Ok({ physical: compat, logical: compat })
}

## A capture fails on a wrong physical size, a wrong logical size or a wrong PNG size.
expect {
	compat = { width: 960, height: 540 }
	reply_of = |text| JsonValue.parse(text) ?? JsonValue.Null
	cases = [
		{ reply: reply_of("{\"physical\":[1028,749],\"logical\":[960,540]}"), png: compat },
		{ reply: reply_of("{\"physical\":[960,540],\"logical\":[480,270]}"), png: compat },
		{ reply: reply_of("{\"physical\":[960,540],\"logical\":[960,540]}"), png: { width: 1920, height: 1080 } },
		{ reply: reply_of("{\"physical\":\"960x540\",\"logical\":[960,540]}"), png: compat },
	]
	cases.all(|{ reply, png }| check_capture({ reply, png, physical: compat, logical: compat }).is_err())
}

## The wind result needs both canopy images, and identical images fail.
expect {
	report_of = |text| JsonValue.parse(text) ?? JsonValue.Null
	actual = [
		wind_result(report_of("{\"images\":{\"wind-start\":\"sky\",\"wind-moving\":\"sky\"}}")),
		wind_result(report_of("{\"images\":{\"wind-start\":\"canopy1\",\"wind-moving\":\"canopy2\"}}")),
		wind_result(report_of("{\"images\":{\"wind-start\":\"canopy1\"}}")),
		wind_result(object([])),
	]
	actual == ["failed", "passed", "unavailable", "unavailable"]
}

## A failed check is recorded with its message, and another error with its tag.
expect {
	actual = [failure_of(CheckFailed("Full-density canopy wind must change pixels")), failure_of(HostClosed)].map(JsonValue.to_compact_str)
	actual == ["{\"type\":\"CheckFailed\",\"message\":\"Full-density canopy wind must change pixels\"}", "{\"type\":\"Error\",\"message\":\"HostClosed\"}"]
}

## A canopy or seed run skips the warmup, and the report names the evidence mode.
expect {
	run = { out: Path.utf8("/tmp/out"), display: Hosted, seed: 0, checks: CanopyOnly, diagnostics: Diagnostics, probe: NoProbe }
	report = initial_report(run)
	actual = ["warmup_steps", "evidence_mode", "expected_physical", "canopy_only"].map(|key| report.get(key).map_ok(JsonValue.to_compact_str) ?? "")
	actual == ["0", "\"hosted-compat-960\"", "[960,540]", "true"] and initial_report({ ..run, checks: AllEffects }).get("warmup_steps") == Ok(JsonValue.Int(432))
}

## Early sky-only wind and later canopy wind disagree.
expect {
	previous = JsonValue.parse("{\"images\":{\"wind-start\":\"sky\",\"wind-moving\":\"sky\"}}") ?? JsonValue.Null
	current = JsonValue.parse("{\"images\":{\"wind-start\":\"canopy1\",\"wind-moving\":\"canopy2\",\"hero\":\"h\"}}") ?? JsonValue.Null
	comparison = probe_comparison({ probe: "early", previous, successful: object([]), current })
	actual = ["early_wind", "later_wind", "disagree", "early_complete", "later_images"].map(|key| comparison.get(key).map_ok(JsonValue.to_compact_str) ?? "")
	actual == ["\"failed\"", "\"passed\"", "true", "false", "{\"wind-start\":\"canopy1\",\"wind-moving\":\"canopy2\"}"]
}

## Changed early images do not hide an early native failure.
expect {
	images = "{\"wind-start\":\"canopy1\",\"wind-moving\":\"canopy2\"}"
	failure = "{\"type\":\"CheckFailed\",\"message\":\"native graphics validation failed\"}"
	previous = JsonValue.parse("{\"images\":${images},\"failure\":${failure}}") ?? JsonValue.Null
	successful = JsonValue.parse("{\"result\":\"passed\",\"native_log_diagnostics\":0,\"images\":${images}}") ?? JsonValue.Null
	current = JsonValue.parse("{\"images\":${images}}") ?? JsonValue.Null
	comparison = probe_comparison({ probe: "early", previous, successful, current })
	actual = ["early_wind", "early_complete", "early_failure"].map(|key| comparison.get(key).map_ok(JsonValue.to_compact_str) ?? "")
	actual == ["\"passed\"", "false", failure]
}

## The early probe is complete only with its matching successful final report.
expect {
	images = "{\"wind-start\":\"canopy1\",\"wind-moving\":\"canopy2\"}"
	parsed = |text| JsonValue.parse(text) ?? JsonValue.Null
	previous = parsed("{\"images\":${images}}")
	complete = |successful| probe_comparison({ probe: "early", previous, successful, current: previous }).get("early_complete")
	actual = [
		complete(object([])),
		complete(parsed("{\"result\":\"passed\",\"native_log_diagnostics\":0,\"images\":${images}}")),
		complete(parsed("{\"result\":\"passed\",\"native_log_diagnostics\":0,\"images\":{\"wind-start\":\"other1\",\"wind-moving\":\"other2\"}}")),
	]
	incomplete = probe_comparison({ probe: "early", previous, successful: object([]), current: previous }).get("early_failure")?.get("type")
	actual == [Ok(JsonValue.Bool(Bool.False)), Ok(JsonValue.Bool(Bool.True)), Ok(JsonValue.Bool(Bool.False))] and incomplete == Ok(JsonValue.String("IncompleteProbe"))
}

## host.log problems match without case, and "first" needs a count after it.
expect {
	text = "Loaded 93 meshes\n[WARN] slow frame\nfirst frame drawn\nkept the first 64 lights\nAsset Absent\nok"
	log_problems(text) == ["[WARN] slow frame", "kept the first 64 lights", "Asset Absent"]
}

## The ready scene needs the full layout, field, Groups, Colliders and Emitters.
expect {
	draw = |id| JsonValue.Object([{ key: "Draw", value: object([("id", JsonValue.Int(id)), ("mesh", JsonValue.Int(1))]) }])
	group = |id, children| JsonValue.Object([{ key: "Group", value: object([("id", JsonValue.Int(id)), ("children", JsonValue.Array(children))]) }])
	sources : List(I64)
	sources = (100.I64).until(1536).collect()
	field : List(I64)
	field = (100000.I64).until(120001).collect()
	emitter = |blend| JsonValue.Object([{ key: "Emitter", value: object([("image", JsonValue.Int(1)), ("blend", JsonValue.String(blend))]) }])
	collider = JsonValue.Object([{ key: "Collider", value: object([]) }])
	nodes = List.join([
		[10, 20, 30, 40, 1].map(|id| group(id, [])),
		[group(2, List.join([sources.map(draw), field.map(draw)]))],
		List.repeat(collider, 6),
		List.repeat(emitter("Alpha"), 40),
		[emitter("Add")],
	])
	actual = [
		check_ready_scene(nodes).is_ok(),
		check_ready_scene(nodes.drop_last(1)).is_ok(),
		check_ready_scene(nodes.drop_first(1)).is_ok(),
		check_ready_scene(List.join([[group(2, sources.map(draw))], nodes.drop_first(5).drop_first(1)])).is_ok(),
	]
	actual == [Bool.True, Bool.False, Bool.False, Bool.False]
}

## A selected child keeps a white tint, written with whole or real numbers.
expect {
	child = |tint| JsonValue.parse("{\"Draw\":{\"tint\":${tint}}}") ?? JsonValue.Null
	actual = ["{\"r\":1,\"g\":1,\"b\":1}", "{\"r\":1.0,\"g\":1.0,\"b\":1.0}", "{\"r\":1,\"g\":0.5,\"b\":1}", "{}"].map(|tint| is_white_tint(child(tint)))
	actual == [Bool.True, Bool.True, Bool.False, Bool.False]
}

## Only the pixels inside the region decide is_region_same.
expect {
	indexes : List(U64)
	indexes = (0.U64).until(12).collect()
	image = |lit| { width: 4, height: 3, pixels: List.join(indexes.map(|index| if (index == lit) [255, 255, 255, 255] else [0, 0, 0, 255])) }
	region = { x0: 1, y0: 1, x1: 3, y1: 2 }
	actual = [is_region_same({ first: image(0), second: image(11), region }), is_region_same({ first: image(0), second: image(5), region })]
	actual == [Bool.True, Bool.False]
}

## Out paths, frame names, run prefixes and tallies.
expect {
	actual =
		\\${Str.inspect([absolute_text({ root: "/repo", path: "build/out/" }), absolute_text({ root: "/repo", path: "/tmp/out" }), absolute_text({ root: "C:/repo", path: "D:/out" })])}
		\\${Str.inspect([frame_name(0), frame_name(7), frame_name(1234)])}
		\\${Str.inspect(prefix_words(" xvfb-run\t-a  "))}
		\\${tally(["2", "1", "2"]).to_compact_str()}
	expected =
		\\["/repo/build/out", "/tmp/out", "D:/out"]
		\\["0000", "0007", "1234"]
		\\["xvfb-run", "-a"]
		\\{"2":2,"1":1}
	actual == expected
}
