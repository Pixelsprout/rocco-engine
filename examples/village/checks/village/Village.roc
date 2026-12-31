import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stderr
import pf.System
import pf.Tcp
import io.BridgeIo
import lib.Driver
import lib.JsonValue
import lib.Text

## The village game under a check: its process, its Bridge, and readers for
## its scene replies. A check runs from the repository root.
Village := [].{

	## A running game and its Bridge.
	Game : { child : Cmd.Child, bridge : Driver.Bridge(Tcp.Connection) }

	## How a check starts the game. The log takes the game's standard output
	## and standard error. The run_prefix words go before the game, as
	## RUN_PREFIX gives them. program is the village, or the Editor.
	Launch := {
		log : Path,
		program : [Game, Editor] ?? Game,
		exit_after_frames : U64,
		seed : U64 ?? 0,
		arguments : List(Str) ?? [],
		env : List({ name : Str, value : Str }) ?? [],
		run_prefix : List(Str) ?? [],
	}

	## A place, a direction or a scale in the village.
	Vec : { x : F64, y : F64, z : F64 }

	## A turn in the village.
	Quat : { x : F64, y : F64, z : F64, w : F64 }

	## A size in pixels.
	Size : { width : I64, height : I64 }

	## The sizes that a screenshot reply gives.
	Shot : { physical : Size, logical : Size }

	## The game's binary for this OS, in examples/village.
	binary! : () => Try(Path, [NotRepositoryRoot(Str)])
	binary! = || Ok(program!(Game)?.binary)

	## An absolute folder for a check's output. It makes the folder.
	out_dir! : Str => Try(Path, _)
	out_dir! = |name| {
		path = Path.utf8(name)
		Path.create_all!(path)?
		Path.absolute!(path)
	}

	## The words of an environment variable such as RUN_PREFIX, split on
	## spaces and tabs. An unset variable has none.
	env_words! : Str => List(Str)
	env_words! = |name| {
		text = Env.var_str!(OsStr.from_str(name)) ?? ""
		text.replace_each("\t", " ").split_on(" ").keep_if(|word| !word.is_empty())
	}

	## Starts the game, connects to its Bridge and says hello with devices
	## off. The connection waits up to 60 s, and stops early when the game
	## exits.
	launch! : Launch => Try(Game, _)
	launch! = |launch| {
		{ dir, binary } = program!(launch.program)?
		port = free_port!()?
		command = match launch.run_prefix {
			[] => Cmd.new(binary.to_os_str()).args(launch.arguments.map(OsStr.from_str))
			[program, .. as words] => Cmd.new(OsStr.from_str(program)).args(List.join([words, [binary.display()], launch.arguments]).map(OsStr.from_str))
		}
		# The renderer's diagnostics go beside the log when ROCCO_RENDER_DIAGNOSTICS is 1.
		diagnostics = match (Env.var_str!("ROCCO_RENDER_DIAGNOSTICS"), launch.log.parent()) {
			(Ok("1"), Ok(folder)) => [{ name: "ROCCO_RENDER_DIAGNOSTICS_PATH", value: folder.join("renderer.jsonl").display() }]
			_ => []
		}
		game_env = List.join([
			[
				{ name: "ROCCO_BRIDGE", value: port.to_str() },
				{ name: "ROCCO_SEED", value: launch.seed.to_str() },
				{ name: "ROCCO_EXIT_AFTER_FRAMES", value: launch.exit_after_frames.to_str() },
			],
			diagnostics,
			launch.env,
		])
		child =
			command
				.cwd(dir)
				.envs(game_env.map(|{ name, value }| (OsStr.from_str(name), OsStr.from_str(value))))
				.stdout(File(launch.log, Truncate, {}))
				.stderr(MergeWithStdout)
				.spawn!()?
		keep_trying! = || match child.poll!() {
			Ok(Running) => KeepTrying
			Ok(Finished(output)) => GiveUp("the game exited with ${Str.inspect(output.status)} before its Bridge opened")
			Err(problem) => GiveUp(Str.inspect(problem))
		}
		bridge = Driver.connect!(BridgeIo.io, { port, wait_millis: 60_000, keep_trying! })?
		_ = Driver.send!(bridge, Hello({}))?
		Ok({ child, bridge })
	}

	## Sends quit and waits up to 30 s for the game to exit with status 0.
	quit! : Game => Try({}, _)
	quit! = |game| {
		_ = Driver.send!(game.bridge, Quit)?
		var $waited = 0.U64
		while $waited < 30_000 {
			match game.child.poll!()? {
				Finished(output) =>
					return match output.status {
						Exited(0) => Ok({})
						status => Err(CheckFailed("The game exited with ${Str.inspect(status)}"))
					}

				Running => {
					Sleep.millis!(50)?
					$waited = $waited + 50
				}
			}
		}
		game.child.kill!()?
		Err(CheckFailed("The game did not exit within 30 s of quit"))
	}

	## The scene of a scene reply.
	scene! : Game => Try(JsonValue, _)
	scene! = |game| {
		reply = Driver.send!(game.bridge, Scene)?
		Ok(reply.value.get("scene") ? |_| BadScene(reply.line))
	}

	## True while the game shows its loading feedback and no Nodes.
	is_loading : JsonValue -> Bool
	is_loading = |scene| Village.nodes(scene).is_empty() and !(scene.get("ui").map_ok(|ui| ui.items() ?? []) ?? []).is_empty()

	## Steps one at a time until the scene has Nodes. Each step before that
	## must keep the loading feedback.
	wait_ready! : Game, U64 => Try({ ready_step : U64, scene : JsonValue }, _)
	wait_ready! = |game, limit| {
		var $step = 0.U64
		while $step < limit {
			_ = Driver.send!(game.bridge, Step({}))?
			$step = $step + 1
			scene = Village.scene!(game)?
			if !Village.nodes(scene).is_empty() {
				return Ok({ ready_step: $step, scene })
			}
			Village.require(Village.is_loading(scene), "Loading must keep its feedback")?
		}
		Err(CheckFailed("The village did not finish loading in ${limit.to_str()} steps"))
	}

	## Steps the game in requests of at most 24 steps.
	advance! : Game, { steps : U64, held : List(Str) } => Try({}, _)
	advance! = |game, { steps, held }| {
		for count in chunks(steps) {
			_ = Driver.send!(game.bridge, Step({ count, held }))?
		}
		Ok({})
	}

	## Sends one step request.
	step! : Game, Driver.Step => Try({}, _)
	step! = |game, step| {
		_ = Driver.send!(game.bridge, Step(step))?
		Ok({})
	}

	## Sends a message to one of the game's ports.
	tell! : Game, { port : Str, message : Str } => Try({}, _)
	tell! = |game, message| {
		_ = Driver.send!(game.bridge, Tell(message))?
		Ok({})
	}

	## Writes a screenshot to path, which must be absolute.
	screenshot! : Game, Path => Try(Shot, _)
	screenshot! = |game, path| {
		reply = Driver.send!(game.bridge, Screenshot(path.display()))?
		physical = size_of(reply.value, "physical") ? |_| BadShot(reply.line)
		logical = size_of(reply.value, "logical") ? |_| BadShot(reply.line)
		Ok({ physical, logical })
	}

	## A folder with the village's assets, for a check that edits them. The Prefab
	## files are copies. The other folders are links, since they take 700 MB
	## and nothing writes them.
	copy_assets! : Path, Path => Try(Path, _)
	copy_assets! = |from, project| {
		if project.exists!()? {
			project.delete_all!()?
		}
		assets = project.join("assets")
		assets.create_all!()?
		for entry in from.list!()? {
			name = entry.filename()?.display()
			if entry.is_dir!()? and name != "prefabs" {
				entry.symlink!(assets.join(name), Directory)?
			}
		}
		from.join("prefabs").copy_dir!(assets.join("prefabs"))?
		Ok(assets)
	}

	## The top-level Nodes of a scene.
	nodes : JsonValue -> List(JsonValue)
	nodes = |scene| scene.get("nodes").map_ok(|list| list.items() ?? []) ?? []

	## The Draws of a Node tree, with the Draws inside Groups, depth first.
	draws : List(JsonValue) -> List(JsonValue)
	draws = |tree|
		tree.fold(
			[],
			|found, node| match node.get("Draw") {
				Ok(draw) => found.append(draw)
				Err(_) =>
					match node.get("Group") {
						Ok(parent) => found.concat(Village.draws(parent.get("children").map_ok(|list| list.items() ?? []) ?? []))
						Err(_) => found
					}
			},
		)

	## The Prefab Nodes of a Node tree, with those inside Groups, depth first.
	## The Bridge shows each as the game sent it, not expanded.
	prefabs : List(JsonValue) -> List(JsonValue)
	prefabs = |tree|
		tree.fold(
			[],
			|found, node| match node.get("Prefab") {
				Ok(placed) => found.append(placed)
				Err(_) =>
					match node.get("Group") {
						Ok(parent) => found.concat(Village.prefabs(parent.get("children").map_ok(|list| list.items() ?? []) ?? []))
						Err(_) => found
					}
			},
		)

	## The source placements that the game draws itself. Five Prefab Nodes hold
	## the other 217 and the six Colliders.
	source_placements : U64
	source_placements = 1219

	## The game's own source Draws (canopy, plants and lit windows) have ids
	## from 100 below 100000. The other source placements are in Prefabs.
	is_source : JsonValue -> Bool
	is_source = |draw| {
		id = Village.int_at(draw, "id") ?? -1
		id >= 100 and id < 100_000
	}

	## A generated field Draw has an id of 100000 or more.
	is_field : JsonValue -> Bool
	is_field = |draw| Village.int_at(draw, "id") ?? -1 >= 100_000

	## The Group ids of the four houses. The game makes each from the id of the
	## house's node in village.json, and a test in the game's main.roc pins them.
	houses : { a : I64, b : I64, c : I64, d : I64 }
	houses = { a: 3248842207799745014, b: 1010077498104054085, c: 2272982806698586981, d: 6645630663350971285 }

	## The ids of the root Groups in order: the houses, the source Draws outside
	## them, and the field.
	root_groups : List(I64)
	root_groups = [Village.houses.a, Village.houses.b, Village.houses.c, Village.houses.d, 1, 2]

	## The top-level Group with this id.
	group : JsonValue, I64 -> Try(JsonValue, [NoGroup(I64)])
	group = |scene, id| {
		groups = Village.nodes(scene).keep_oks(|node| node.get("Group"))
		groups.find_first(|candidate| Village.int_at(candidate, "id") == Ok(id)).map_err(|_| NoGroup(id))
	}

	## The whole number at key.
	int_at : JsonValue, Str -> Try(I64, [NotInt(Str)])
	int_at = |value, key| match value.get(key) {
		Ok(JsonValue.Int(whole)) => Ok(whole)
		_ => Err(NotInt(key))
	}

	## The number at key, whole or not.
	number_at : JsonValue, Str -> Try(F64, [NotNumber(Str)])
	number_at = |value, key| match value.get(key).map_ok(JsonValue.number) {
		Ok(Ok(number)) => Ok(number)
		_ => Err(NotNumber(key))
	}

	## The place, direction or scale at key.
	vec_at : JsonValue, Str -> Try(Vec, _)
	vec_at = |value, key| {
		json = value.get(key)?
		Ok({ x: number_at(json, "x")?, y: number_at(json, "y")?, z: number_at(json, "z")? })
	}

	## The turn at key.
	quat_at : JsonValue, Str -> Try(Quat, _)
	quat_at = |value, key| {
		json = value.get(key)?
		Ok({ x: number_at(json, "x")?, y: number_at(json, "y")?, z: number_at(json, "z")?, w: number_at(json, "w")? })
	}

	## Fails the check with the message unless the condition holds.
	require : Bool, Str -> Try({}, [CheckFailed(Str)])
	require = |condition, message| if (condition) Ok({}) else Err(CheckFailed(message))

	## The lines of a native log that report a problem: a panic, an error or
	## warning line, a missing or failed asset, or a full capacity.
	log_problems : Str -> List(Str)
	log_problems = |log|
		Text.lines(log).keep_if(
			|line| {
				lower = line.with_ascii_lowercased()
				problem_words.any(|word| lower.contains(word)) or has_first_count(lower)
			},
		)

	## Writes the value as indented JSON with a final newline.
	write_json! : Path, JsonValue => Try({}, _)
	write_json! = |path, value| Path.write_utf8!(path, "${value.to_pretty_str()}\n")

	## The words after a flag that takes several, up to the next flag.
	take_words : List(Str) -> { words : List(Str), rest : List(Str) }
	take_words = |args| {
		count = args.find_first_index(|word| word.starts_with("--")) ?? args.len()
		{ words: args.take_first(count), rest: args.drop_first(count) }
	}

	## Ends a check: a failure prints its message and exits 1, and a usage
	## error prints the usage and exits 2.
	finish! : Try({}, _) => Try({}, [Exit(I32)])
	finish! = |result| match result {
		Ok({}) => Ok({})
		Err(Usage(text)) => {
			Stderr.line!(text) ?? {}
			Err(Exit(2))
		}
		Err(CheckFailed(message)) => {
			Stderr.line!("FAIL: ${message}") ?? {}
			Err(Exit(1))
		}
		Err(other) => {
			Stderr.line!("FAIL: ${Str.inspect(other)}") ?? {}
			Err(Exit(1))
		}
	}
}

problem_words : List(Str)
problem_words = ["panic", "[error]", "[warn]", "not in", "failed", "absent", "invalid", "capacity"]

# "first " and a digit, as in "first 4 of 9".
has_first_count : Str -> Bool
has_first_count = |lower|
	lower.split_on("first ").drop_first(1).any(
		|rest| match rest.to_utf8() {
			[digit, ..] => digit >= '0' and digit <= '9'
			[] => Bool.False
		},
	)

program! : [Game, Editor] => Try({ dir : Path, binary : Path }, [NotRepositoryRoot(Str)])
program! = |program| {
	(folder, name) = match program {
		Game => ("examples/village", "village")
		Editor => ("editor/app", "editor")
	}
	suffix = match System.target!().os() {
		MacOS(_) => ".bin"
		Linux(_) => "_linux.bin"
		Windows(_) => ".exe"
	}
	cwd = Env.cwd!() ? |_| NotRepositoryRoot("the working directory is unavailable")
	dir = cwd.join(folder)
	if dir.join("main.roc").is_file!() ?? Bool.False {
		Ok({ dir, binary: dir.join("${name}${suffix}") })
	} else {
		Err(NotRepositoryRoot("run the check from the repository root"))
	}
}

# The game binds the port itself, so the listener closes before the launch.
free_port! : () => Try(U16, _)
free_port! = || {
	listener = Tcp.listen!("127.0.0.1", 0, Duration.seconds(5))?
	port = listener.local_port!()?
	listener.close!()?
	Ok(port)
}

chunks : U64 -> List(U64)
chunks = |steps| {
	var $left = steps
	var $sizes = []
	while $left > 0 {
		size = if ($left < 24) $left else 24
		$sizes = $sizes.append(size)
		$left = $left - size
	}
	$sizes
}

size_of : JsonValue, Str -> Try(Village.Size, [NoSize])
size_of = |reply, key| match reply.get(key).map_ok(|value| value.items() ?? []) {
	Ok([JsonValue.Int(width), JsonValue.Int(height)]) => Ok({ width, height })
	_ => Err(NoSize)
}

## Steps go in requests of 24 and a last, shorter one.
expect [chunks(50), chunks(24), chunks(0)] == [[24, 24, 2], [24], []]

## Draws come from Groups too, in tree order, and other Nodes are skipped.
expect {
	text =
		\\[{"Draw":{"id":1}},{"Group":{"id":10,"children":[{"Draw":{"id":2}},{"Collider":{}}]}},{"Emitter":{}},{"Draw":{"id":3}}]
	tree = JsonValue.parse(text).map_ok(|value| value.items() ?? []) ?? []
	Village.draws(tree).map(|draw| Village.int_at(draw, "id") ?? 0) == [1, 2, 3]
}

## Prefab Nodes come from Groups too, in tree order.
expect {
	text =
		\\[{"Prefab":{"id":1}},{"Group":{"id":10,"children":[{"Draw":{"id":2}},{"Prefab":{"id":3}}]}},{"Draw":{"id":4}}]
	tree = JsonValue.parse(text).map_ok(|value| value.items() ?? []) ?? []
	Village.prefabs(tree).map(|placed| Village.int_at(placed, "id") ?? 0) == [1, 3]
}

## Source ids run from 100 below 100000, and field ids from 100000.
expect {
	draw = |id| JsonValue.Object([{ key: "id", value: JsonValue.Int(id) }])
	ids = [0, 99, 100, 99_999, 100_000]
	(ids.map(|id| Village.is_source(draw(id))), ids.map(|id| Village.is_field(draw(id)))) == ([Bool.False, Bool.False, Bool.True, Bool.True, Bool.False], [Bool.False, Bool.False, Bool.False, Bool.False, Bool.True])
}

## group finds a top-level Group by id.
expect {
	scene = JsonValue.parse("{\"nodes\":[{\"Draw\":{\"id\":1}},{\"Group\":{\"id\":20,\"selected\":true}}]}") ?? JsonValue.Null
	match Village.group(scene, 20) {
		Ok(found) => found.get("selected") == Ok(JsonValue.Bool(Bool.True)) and Village.group(scene, 30) == Err(NoGroup(30))
		Err(_) => Bool.False
	}
}

## The loading scene has UI and no Nodes.
expect {
	scenes = ["{\"nodes\":[],\"ui\":[{\"Text\":{}}]}", "{\"nodes\":[],\"ui\":[]}", "{\"nodes\":[{\"Draw\":{}}],\"ui\":[{\"Text\":{}}]}"]
	scenes.map(|text| Village.is_loading(JsonValue.parse(text) ?? JsonValue.Null)) == [Bool.True, Bool.False, Bool.False]
}

## A log line reports a problem in any case, and "first" needs a count after it.
expect {
	log = "ready\r\nPANIC: x\n[WARN] slow\nasset absent\nfirst 4 of 9\nfirst light\nshader failed\nall fine"
	Village.log_problems(log) == ["PANIC: x", "[WARN] slow", "asset absent", "first 4 of 9", "shader failed"]
}

## take_words stops at the next flag.
expect [Village.take_words(["a", "b", "--c", "d"]), Village.take_words(["a"]), Village.take_words(["--c"])] == [{ words: ["a", "b"], rest: ["--c", "d"] }, { words: ["a"], rest: [] }, { words: [], rest: ["--c"] }]

## A screenshot size is two whole numbers.
expect {
	reply = JsonValue.parse("{\"physical\":[1920,1080],\"logical\":[960,540],\"other\":[1]}") ?? JsonValue.Null
	[size_of(reply, "physical"), size_of(reply, "logical"), size_of(reply, "other")] == [Ok({ width: 1920, height: 1080 }), Ok({ width: 960, height: 540 }), Err(NoSize)]
}
