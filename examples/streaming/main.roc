app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", collide: "../../packages/collide/main.roc", controller: "../../packages/controller/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0", stream: "../../packages/stream/main.roc" }

import cam.Camera as Cam
import collide.Ground
import collide.Solids
import controller.Controller
import mesh.Mesh as Mesh
import pf.Config
import pf.Draw
import pf.Heightfield
import pf.Input
import pf.Key
import pf.Launch
import pf.Light
import pf.Prefab
import pf.Query
import pf.QueryResults
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest, PrefabNode, Vec3, WorldGrid]
import stream.Streaming

# The guide pages copy the regions in this file. Run roc scripts/build.roc docs after a change.

# The player walks the World on the Heightfield tiles of its loaded Chunks.
# The Streaming policy picks the Chunks near the player.
Model : { world : U32, streaming : Try(World, [Missing]), tiles : Dict(Square, Heightfield.Grid), solids : Solids, player : Controller.Controller, footing : Footing }

# Held after a step that kept the player in place at a pending tile.
Footing : [Held, Free]

# The World's grid and the policy that streams it. Both come from the
# World's loaded.
World : { grid : WorldGrid, stream : Streaming }

Square : { column : I32, row : I32 }

world_name = "prefab/world"

ground_id : U64
ground_id = 1

world_id : U64
world_id = 2

player_id : U64
player_id = 3

# The marker of the tile in grid slot s has the id tile_marker_id + s.
tile_marker_id : U64
tile_marker_id = 10

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Streaming", width: 800, height: 600 } }

# The base Pack holds the tree, which two squares share, so the tree stays
# loaded while the policy swaps their Chunks.
init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	model = { world: 0, streaming: Err(Missing), tiles: Dict.empty(), solids: Solids.build([], 1.0), player: Controller.new(player_tuning, player_start), footing: Free }
	{ model, commands: [Load({ pack: "world", assets: [world_name] }), Load({ pack: "base", assets: ["mesh/tree"] })] }
}

# region: loaded
# The World's loaded starts the policy and builds the Solids of the whole
# World. A Chunk's loaded marks it resident and keeps its Heightfield tile.
loaded : Model, Str, Manifest -> Model
loaded = |model, pack, manifest|
	if pack == "world" {
		match Prefab.grid(manifest, world_name) {
			Ok(grid) => {
				# At most four Chunks, so the east column waits until the
				# player walks far enough from square (-1, -1) to unload it.
				stream = Streaming.init({ load_radius: 10.0, max_chunks: 4 }, { world: world_name, grid })
				solids = Solids.build(Prefab.world(manifest, { name: world_name, at: Prefab.identity }).keep_oks(solid_of), 2.0)
				{ ..model, world: Mesh.resolve(manifest, world_name), streaming: Ok({ grid, stream }), solids }
			}
			Err(Missing) => model
		}
	} else {
		match model.streaming {
			Ok({ grid, stream }) => {
				tiles = match tile_of(grid, { pack, manifest }) {
					Ok((square, tile)) => model.tiles.insert(square, tile)
					Err(_) => model.tiles
				}
				{ ..model, streaming: Ok({ grid, stream: stream.loaded(pack) }), tiles }
			}
			Err(Missing) => model
		}
	}

tile_of : WorldGrid, { pack : Str, manifest : Manifest } -> Try((Square, Heightfield.Grid), [Missing, NotFound])
tile_of = |grid, { pack, manifest }| {
	{ column, row, .. } = grid.squares.find_first(|square| Streaming.chunk_name({ world: world_name, column: square.column, row: square.row }) == pack)?
	field = Heightfield.find(manifest, pack)?
	Ok(({ column, row }, Heightfield.grid(field)))
}

# The World's Colliders turn only about y.
solid_of : Prefab.Placed -> Try(Solids.Solid, [NotSolid])
solid_of = |{ node, pos, rot, scale, .. }| match node.kind {
	Collider(Box(half)) => Ok(Box({ center: pos, half_extents: { x: half.x * scale.x, y: half.y * scale.y, z: half.z * scale.z }, yaw: 2.0 * F32.atan2({ x: rot.w, y: rot.y }) }))
	_ => Err(NotSolid)
}

# endregion

# E and Q make three cases that the host logs once, for the Bridge check. E
# loads the empty square (3, 3) twice in one step, so the second Load names
# a loading Pack. Q unloads the World while its Chunk Packs stay loaded.
step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, _results, dt| {
	streamed = stream_step(model, { input, dt })
	if Key.pressed(input, Q) {
		{ model: { ..streamed.model, world: 0, streaming: Err(Missing) }, commands: streamed.commands.append(Unload("world")) }
	} else if Key.pressed(input, E) {
		empty = Load({ pack: empty_chunk, assets: [empty_chunk] })
		{ ..streamed, commands: List.join([streamed.commands, [empty, empty]]) }
	} else {
		streamed
	}
}

empty_chunk : Str
empty_chunk = Streaming.chunk_name({ world: world_name, column: 3, row: 3 })

# region: step
# Each Chunk loads in a Pack of its own name. The Unloads come before the
# Loads, and a Chunk's tile goes in the step that unloads it.
stream_step : Model, { input : Vocabulary.Input, dt : F32 } -> { model : Model, commands : List(Command) }
stream_step = |model, { input, dt }| match model.streaming {
	Err(Missing) => { model, commands: [] }
	Ok({ grid, stream }) => {
		foot = model.player.pos
		{ stream: next, unloads, loads } = stream.update({ x: foot.x, z: foot.z })
		tiles = unloads.fold(model.tiles, |kept, chunk| kept.remove({ column: chunk.column, row: chunk.row }))
		walked = walk(model.player, { input, grid, tiles, solids: model.solids, dt })
		commands = List.join([unloads.map(|chunk| Unload(chunk.name)), loads.map(|chunk| Load({ pack: chunk.name, assets: [chunk.name] }))])
		{ model: { ..model, streaming: Ok({ grid, stream: next }), tiles, player: walked.player, footing: walked.footing }, commands }
	}
}

# Until the tile under the player arrives, the controller does not run. A
# step into a square whose tile is pending keeps the old foot and stops the
# player, as at a wall. The new heading stays, so the player can turn away.
walk : Controller.Controller, { input : Vocabulary.Input, grid : WorldGrid, tiles : Dict(Square, Heightfield.Grid), solids : Solids, dt : F32 } -> { player : Controller.Controller, footing : Footing }
walk = |player, { input, grid, tiles, solids, dt }| {
	{ ground, covers } = Ground.tiles({ origin: { x: 0.0, z: 0.0 }, grid, tiles })
	if !covers(player.pos.x, player.pos.z) {
		{ player, footing: Held }
	} else {
		moved = Controller.step(player, walk_intent(input), Ground.highest(ground, Ground.tops(solids)), solids, dt)
		if covers(moved.pos.x, moved.pos.z) {
			{ player: moved, footing: Free }
		} else {
			{ player: { ..player, heading: moved.heading, vel: { x: 0.0, y: player.vel.y, z: 0.0 } }, footing: Held }
		}
	}
}

# endregion

# WASD walks on the x/z plane: D along +x and W along -z, away from the camera.
walk_intent : Vocabulary.Input -> Controller.Intent
walk_intent = |input| { move: { x: Key.axis(input, A, D), y: Key.axis(input, W, S) }, jump_pressed: Key.pressed(input, Space), jump_held: Key.held(input, Space) }

player_tuning : Controller.Tuning
player_tuning = { ..Controller.default_tuning, gallop: 4.0 }

# Above square (-1, 0), south of its crate. The player falls onto the tile
# once it arrives.
player_start : Vec3
player_start = { x: -4.0, y: 1.0, z: 2.0 }

# One Raycast down onto the centre of each square, in the grid's order, so a
# Driver sees which crates the host keeps. A marker sits on each kept tile.
# The player shows red in a held step.
view : Model -> Vocabulary.Scene
view = |model| {
	grid = model.streaming.map_ok(|world| world.grid)
	squares = match grid {
		Ok({ size, squares: listed }) => listed.map(|square| { x: (square.column.to_f32() + 0.5) * size, z: (square.row.to_f32() + 0.5) * size })
		Err(Missing) => []
	}
	markers = match grid {
		Ok({ squares: listed, .. }) => listed.map_with_index(|{ column, row, .. }, slot| model.tiles.get({ column, row }).map_ok(|tile| tile_marker(tile, slot))).keep_oks(|marker| marker)
		Err(Missing) => []
	}
	ground = { ..Draw.default, id: ground_id, mesh: Mesh.primitive(Plane), pos: { x: 4.0, y: 0.0, z: 0.0 }, scale: { x: 24.0, y: 1.0, z: 16.0 }, tint: { r: 0.45, g: 0.47, b: 0.5 } }
	world = if (model.world == 0) [] else [Prefab({ id: world_id, prefab: model.world, pos: Prefab.identity.pos, rot: Prefab.identity.rot, scale: Prefab.identity.scale, changes: [] })]
	{
		..Scene.empty,
		camera: Cam.look_at({ x: 4.0, y: 18.0, z: 16.0 }, { x: 4.0, y: 0.0, z: 0.0 }),
		nodes: List.join([
			[Light(Light.ambient({ r: 0.3, g: 0.3, b: 0.35 })), Light(Light.sun({ x: -0.3, y: -0.9, z: -0.3 }, { r: 3.0, g: 3.0, b: 3.0 })), Draw(ground)],
			world,
			markers,
			[Draw(player_draw(model))],
		]),
		queries: squares.map_with_index(|{ x, z }, slot| Query.ray_slot(ground_id, slot.to_u32_wrap(), { x, y: 10.0, z }, { x: 0.0, y: -1.0, z: 0.0 }, 20.0)),
	}
}

# A small sphere on sample (2, 2) of a tile, so a Driver reads the tile's
# height there.
tile_marker : Heightfield.Grid, U64 -> Vocabulary.Node
tile_marker = |tile, slot| {
	height = tile.heights.get(2 * tile.columns + 2) ?? 0.0
	pos = { x: tile.origin.x + 2.0 * tile.cell, y: height, z: tile.origin.z + 2.0 * tile.cell }
	Draw({ ..Draw.default, id: tile_marker_id + slot, mesh: Mesh.primitive(Sphere), pos, scale: { x: 0.3, y: 0.3, z: 0.3 }, tint: { r: 0.9, g: 0.9, b: 0.95 } })
}

# A cylinder the size of the player's capsule, standing on the foot.
player_draw : Model -> Vocabulary.Draw
player_draw = |model| {
	tuning = model.player.tuning
	pos = model.player.pos
	tint = match model.footing {
		Held => { r: 0.9, g: 0.1, b: 0.1 }
		Free => { r: 0.2, g: 0.55, b: 0.9 }
	}
	{ ..Draw.default, id: player_id, mesh: Mesh.primitive(Cylinder), pos: { ..pos, y: pos.y + tuning.height / 2.0 }, scale: { x: 2.0 * tuning.radius, y: tuning.height, z: 2.0 * tuning.radius }, tint }
}

fake_grid : WorldGrid
fake_grid = { size: 8.0, squares: [-1, 0].join_map(|row| [-1, 0, 1].map(|column| { column, row, tile: Tile })) }

# A crate's body in square (0, 0), outside the World file's Group.
fake_crate : PrefabNode
fake_crate = { path: [25], name: "Crate 0_0 body", tags: [], properties: [], pos: { x: 4.0, y: 0.75, z: 4.0 }, rot: { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }, scale: { x: 1.0, y: 1.0, z: 1.0 }, kind: Collider(Box({ x: 0.75, y: 0.75, z: 0.75 })) }

# A flat tile 0.5 m high on the square: 3 by 3 samples, 4 m apart.
fake_tile : Square -> Vocabulary.Heightfield
fake_tile = |{ column, row }| { columns: 3, rows: 3, cell: 4.0, scale: 1.0, origin: { x: column.to_f32() * 8.0, y: 0.5, z: row.to_f32() * 8.0 }, values: [0, 0, 0, 0, 0, 0, 0, 0, 0] }

fake_chunk : Square -> Manifest
fake_chunk = |{ column, row }| [{ name: Streaming.chunk_name({ world: world_name, column, row }), id: 7, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Heightfield(fake_tile({ column, row })) }]

world_manifest : Manifest
world_manifest = [{ name: world_name, id: 5, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: World({ nodes: [fake_crate], grid: fake_grid }) }]

ready : Model
ready = loaded(init(Config.empty).model, "world", world_manifest)

first_chunks : List(Str)
first_chunks = ["chunk/world/-1_0", "chunk/world/-1_-1", "chunk/world/0_0", "chunk/world/0_-1"]

# The model after the first step's Loads, with each Chunk's loaded.
resident : Model
resident = {
	first = step(ready, Input.empty, QueryResults.empty, 0.01).model
	[{ column: -1, row: 0 }, { column: -1, row: -1 }, { column: 0, row: 0 }, { column: 0, row: -1 }].fold(first, |model, square| loaded(model, Streaming.chunk_name({ world: world_name, column: square.column, row: square.row }), fake_chunk(square)))
}

holding_d : Vocabulary.Input
holding_d = { ..Input.empty, held: [Key.code(D)] }

# Steps the model count times at dt 1/60.
steps : Model, { input : Vocabulary.Input, count : U64 } -> Model
steps = |model, { input, count }| List.repeat(input, count).fold(model, |so_far, held| step(so_far, held, QueryResults.empty, 1.0 / 60.0).model)

## init loads the World and the base Pack.
expect init(Config.empty).commands == [Load({ pack: "world", assets: ["prefab/world"] }), Load({ pack: "base", assets: ["mesh/tree"] })]

## The World's loaded keeps its Prefab id and its grid.
expect ready.world == 5 and ready.streaming.map_ok(|world| world.grid) == Ok(fake_grid)

## The World's loaded builds Solids from its tree: the crate's top stands 1.5 m high.
expect Ground.tops(ready.solids)(4.0, 4.0, 10.0) == Hit({ y: 1.5, normal: { x: 0.0, y: 1.0, z: 0.0 } })

## The first step after the World's loaded sends the policy's Loads: the player's square first, then the nearest.
expect step(ready, Input.empty, QueryResults.empty, 0.01).commands == first_chunks.map(|name| Load({ pack: name, assets: [name] }))

## Before the World loads, the game sends no Load, places no World and does not move the player.
expect {
	model = init(Config.empty).model
	after = step(model, holding_d, QueryResults.empty, 0.01)
	after.commands.is_empty() and after.model.player.pos == player_start and view(model).nodes.len() == 4
}

## Until the tile under the spawn arrives, the step skips the controller and the player is held.
expect {
	after = step(ready, holding_d, QueryResults.empty, 0.01).model
	after.player.pos == player_start and after.footing == Held
}

## Once the tile under the spawn arrives, the player falls onto it and walks east.
expect {
	after = steps(resident, { input: holding_d, count: 60 })
	after.player.pos.x > player_start.x and (after.player.pos.y - 0.5).abs() < 0.0001 and after.footing == Free
}

## A step into a square whose tile is pending keeps the old foot.
expect {
	edge = { ..resident, player: { ..Controller.new(player_tuning, { x: 7.99, y: 0.5, z: 2.0 }), heading: F32.pi / 2.0, vel: { x: 4.0, y: 0.0, z: 0.0 } } }
	after = step(edge, holding_d, QueryResults.empty, 0.01).model
	after.player.pos.x == 7.99 and after.footing == Held
}

## Once that tile is resident, the same step walks into its square.
expect {
	edge = { ..loaded(resident, "chunk/world/1_0", fake_chunk({ column: 1, row: 0 })), player: { ..Controller.new(player_tuning, { x: 7.99, y: 0.5, z: 2.0 }), heading: F32.pi / 2.0, vel: { x: 4.0, y: 0.0, z: 0.0 } } }
	after = step(edge, holding_d, QueryResults.empty, 0.01).model
	after.player.pos.x > 8.0 and after.footing == Free
}

## E loads the empty square twice in one step, after the policy's Loads.
expect {
	tap_e = { ..Input.empty, pressed: [Key.code(E)] }
	commands = step(ready, tap_e, QueryResults.empty, 0.01).commands
	commands.drop_first(4) == [Load({ pack: "chunk/world/3_3", assets: ["chunk/world/3_3"] }), Load({ pack: "chunk/world/3_3", assets: ["chunk/world/3_3"] })]
}

## Q unloads the World, keeps the Chunks, and forgets the World.
expect {
	tap_q = { ..Input.empty, pressed: [Key.code(Q)] }
	after = step(resident, tap_q, QueryResults.empty, 0.01)
	after.commands == [Unload("world")] and after.model.world == 0 and after.model.streaming.is_err()
}

## view casts one ray per square.
expect view(ready).queries.len() == 6

## A Chunk's loaded keeps its tile, and view puts the tile's marker on
## sample (2, 2), in the slot of square (0, 0).
expect {
	marker = view(resident).nodes.keep_oks(
		|node| match node {
			Draw(draw) if draw.id == tile_marker_id + 4 => Ok(draw.pos)
			_ => Err(NotMarker)
		},
	)
	resident.tiles.len() == 4 and marker == [{ x: 8.0, y: 0.5, z: 8.0 }]
}

## A step that unloads a Chunk drops its tile and sends its Unload first.
expect {
	far = { ..resident, player: Controller.new(player_tuning, { x: 40.0, y: 0.5, z: 2.0 }) }
	left = step(far, Input.empty, QueryResults.empty, 0.01)
	left.model.tiles.is_empty() and left.commands.take_first(4) == first_chunks.map(|name| Unload(name))
}
