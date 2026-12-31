app [init, launch, loaded, step, view] {
	cam: "../../packages/camera/main.roc",
	collide: "../../packages/collide/main.roc",
	controller: "../../packages/controller/main.roc",
	mesh: "../../packages/mesh/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "0.1.0",
	stream: "../../packages/stream/main.roc",
}

import collide.Ground
import collide.Solids
import mesh.Mesh
import pf.Config
import pf.Heightfield
import pf.Input
import pf.Key
import pf.Launch
import pf.Light
import pf.ManifestEntry
import pf.Prefab
import pf.QueryResults
import pf.Scatter
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest, Vec3]
import stream.Streaming
import Player

Model : {
	world : Try(World, [Missing]),
	base : [Loading, Ready],
	chunks : Dict(Streaming.Square, Chunk),
	player : Player,
	shadows : Bool,
}

Chunk : { ground : Ground.Ground, trunks : Solids }

World : { id : U32, streaming : Streaming, chunk_size : F32 }

world_name = "prefab/forest"

base_assets : List(Str)
base_assets = List.join([
	["scatter/forest"],
	["ash", "aspen", "oak", "pine"].join_map(|species| ["mesh/${species}-lod0", "mesh/${species}-lod1", "lod/trees/${species}"]),
])

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |config| {
	full_hd = config.args.contains("--full-hd")
	window = { ..Launch.default.window, title: "Forest" }
	{
		..Launch.default,
		window: if (full_hd) { ..window, width: 1920, height: 1080, high_dpi: Bool.False } else window,
		shadow_map: 2048,
		shadow_cascades: 4,
		capacity: { ..Launch.default.capacity, meshes: 128 },
	}
}

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |config| {
	model = {
		world: Err(Missing),
		base: Loading,
		chunks: Dict.empty(),
		player: Player.new,
		shadows: !config.args.contains("--no-shadows"),
	}
	{ model, commands: [Load({ pack: "base", assets: base_assets }), Load({ pack: "world", assets: [world_name] })] }
}

loaded : Model, Str, Manifest -> Model
loaded = |model, pack, manifest| match pack {
	"base" => { ..model, base: Ready }
	"world" => match Prefab.grid(manifest, world_name) {
		Ok(grid) => {
			streaming = Streaming.init({ load_radius: 250.0, max_chunks: 48 }, { world: world_name, grid })
			{ ..model, world: Ok({ id: Mesh.resolve(manifest, world_name), streaming, chunk_size: grid.size }) }
		}
		Err(Missing) => model
	}
	_ => match (model.world, Heightfield.find(manifest, pack)) {
		(Ok(world), Ok(field)) => {
			square = square_at(field.origin, world.chunk_size)
			points = Scatter.find(manifest, pack)
				.keep_if(|scatter| scatter.scatter == "scatter/forest")
				.join_map(|scatter| scatter.meshes.join_map(|mesh| mesh.points.map(trunk)))
			chunk = { ground: Ground.heights(Heightfield.grid(field)), trunks: Solids.build(points, 4.0) }
			{ ..model, world: Ok({ ..world, streaming: world.streaming.loaded(pack) }), chunks: model.chunks.insert(square, chunk) }
		}
		(Ok(world), Err(Missing)) => { ..model, world: Ok({ ..world, streaming: world.streaming.loaded(pack) }) }
		_ => model
	}
}

trunk : Vocabulary.ScatterPoint -> Solids.Solid
trunk = |{ x, y, z, yaw, scale }| {
	half = 0.35 * scale
	half_height = 1.25 * scale
	Box({ center: { x, y: y + half_height - 0.12, z }, half_extents: { x: half, y: half_height, z: half }, yaw })
}

square_at : { x : F32, z : F32, .. }, F32 -> Streaming.Square
square_at = |at, size| { column: (at.x / size).div_floor_by(1.0).to_i32_wrap(), row: (at.z / size).div_floor_by(1.0).to_i32_wrap() }

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, _results, dt| {
	match model.world {
		Ok(world) if model.base == Ready => {
			space = {
				ground: |x, z, y| terrain(model.chunks, { at: { x, y, z }, size: world.chunk_size }),
				trunks: |at| trunks_near(model.chunks, { at, size: world.chunk_size }),
			}
			player = model.player.step({ input, dt, space })
			at = player.camera().eye
			{ stream: updated, loads, unloads } = world.streaming.update({ x: at.x, z: at.z })
			chunks = unloads.fold(model.chunks, |kept, chunk| kept.remove({ column: chunk.column, row: chunk.row }))
			commands = List.join([unloads.map(|chunk| Unload(chunk.name)), loads.map(|chunk| Load({ pack: chunk.name, assets: [chunk.name] }))])
			{ model: { ..model, world: Ok({ ..world, streaming: updated }), chunks, player }, commands }
		}
		_ => {
			space = { ground: |_x, _z, _y| Miss, trunks: |_at| Solids.build([], 2.0) }
			{ model: { ..model, player: model.player.step({ input, dt, space }) }, commands: [] }
		}
	}
}

terrain : Dict(Streaming.Square, Chunk), { at : Vec3, size : F32 } -> Ground.Surface
terrain = |chunks, { at, size }| match chunks.get(square_at(at, size)) {
	Ok({ ground, .. }) => ground(at.x, at.z, at.y)
	Err(KeyNotFound) => Miss
}

trunks_near : Dict(Streaming.Square, Chunk), { at : Vec3, size : F32 } -> Solids
trunks_near = |chunks, { at, size }| {
	# Include adjacent Chunks when a trunk can reach across a square edge.
	min = { x: at.x - 1.0, y: F32.lowest, z: at.z - 1.0 }
	max = { x: at.x + 1.0, y: F32.highest, z: at.z + 1.0 }
	first = square_at(min, size)
	last = square_at(max, size)
	var $shapes = []
	for row in first.row.until(last.row + 1) {
		for column in first.column.until(last.column + 1) {
			match chunks.get({ column, row }) {
				Ok(chunk) => {
					$shapes = $shapes.append(Solids.near(chunk.trunks, { min, max }))
				}
				Err(KeyNotFound) => {}
			}
		}
	}
	Solids.build($shapes.join(), 2.0)
}

view : Model -> Vocabulary.Scene
view = |model| {
	world = match model.world {
		Ok({ id, .. }) if model.base == Ready => [Prefab({ id: 1, prefab: id, pos: Prefab.identity.pos, rot: Prefab.identity.rot, scale: Prefab.identity.scale, changes: [] })]
		_ => []
	}
	sky = { r: 0.44, g: 0.56, b: 0.67 }
	sun = if (model.shadows) Light.sun else Light.directional
	{
		..Scene.empty,
		camera: model.player.camera(),
		environment: {
			..Scene.empty.environment,
			clear: sky,
			fog: { color: sky, start: 200.0, end: 1500.0, amount: 1.0, sky: 0.0 },
		},
		shadow: { ..Scene.empty.shadow, distance: 150.0 },
		nodes: List.join([
			world,
			[
				Light(Light.ambient({ r: 0.38, g: 0.43, b: 0.48 })),
				Light(sun({ x: -0.4, y: -0.8, z: -0.45 }, { r: 3.2, g: 3.05, b: 2.75 })),
			],
		]),
	}
}

fixture : List(Vocabulary.ScatterPoint) -> Model
fixture = |points| {
	grid = { size: 128.0, squares: [{ column: -1, row: 0, tile: Tile }, { column: -1, row: -1, tile: Tile }] }
	world = [{ ..ManifestEntry.empty, name: world_name, id: 1, content: World({ nodes: [], grid }) }]
	start = loaded(loaded(init(Config.empty).model, "world", world), "base", [])
	[0, -1].fold(
		start,
		|model, row| {
			pack = Streaming.chunk_name({ world: world_name, column: -1, row })
			field = { columns: 2, rows: 2, cell: 128.0, scale: 1.0, origin: { x: -128.0, y: 12.0, z: row.to_f32() * 128.0 }, values: [0, 0, 0, 0] }
			scatters = if (row == 0) [{ scatter: "scatter/forest", meshes: [{ mesh: "lod/trees/ash", points }] }] else []
			manifest = [{ ..ManifestEntry.empty, name: pack, id: 1, scatters, content: Heightfield(field) }]
			loaded(model, pack, manifest)
		},
	)
}

replay : Model, { input : Vocabulary.Input, count : U64 } -> Model
replay = |start, { input, count }| {
	List.repeat({}, count).fold(
		start,
		|model, _| step(model, input, QueryResults.empty, 1.0 / 120.0).model,
	)
}

## P starts with a walk through the centre, then flies to the corner and stops.
expect {
	start = fixture([])
	p = { ..Input.empty, held: [Key.code(P)] }
	first = replay(start, { input: { ..p, pressed: p.held }, count: 1 })
	walking = replay(first, { input: p, count: 600 })
	flying = replay(walking, { input: p, count: 480 })
	stopped = replay(flying, { input: p, count: 1320 })
	eye_walk = view(walking).camera.eye
	eye_fly = view(flying).camera.eye
	final = view(stopped).camera
	actual = {
		walk: (eye_walk.y - 13.8).abs() < 0.001 and eye_walk.z < 0.0,
		flight: eye_fly.y == 40.0 and eye_fly.x < -100.0,
		eye: final.eye,
		target: final.target,
	}
	actual == { walk: Bool.True, flight: Bool.True, eye: { x: -960.0, y: 40.0, z: -960.0 }, target: { x: 0.0, y: 12.0, z: 0.0 } }
}

## --no-shadows keeps the sun's light and drops only its shadow.
expect {
	sun_shadows = |args| view(init({ ..Config.empty, args }).model).nodes.keep_oks(
		|node| match node {
			Light(Directional({ shadow, .. })) => Ok(shadow)
			_ => Err({})
		},
	)
	[sun_shadows([]), sun_shadows(["--no-shadows"])] == [[Bool.True], [Bool.False]]
}

## A trunk in a Chunk Manifest blocks the player even when the player holds W.
expect {
	trunk_point = { x: -1.0, y: 12.0, z: 9.0, yaw: 0.0, scale: 1.0 }
	f = { ..Input.empty, pressed: [Key.code(F)] }
	w = { ..Input.empty, held: [Key.code(W)] }
	walked = |points| {
		flying = fixture(points)
		landing = replay(flying, { input: f, count: 1 })
		landed = replay(landing, { input: Input.empty, count: 300 })
		replay(landed, { input: w, count: 240 })
	}
	blocked = walked([trunk_point])
	clear = walked([])
	view(blocked).camera.eye.z > 9.6 and view(clear).camera.eye.z < 6.0
}
