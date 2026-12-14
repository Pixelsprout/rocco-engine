app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0" }

import cam.Camera as Cam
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
import pf.Vocabulary exposing [Command, Manifest, WorldGrid]

# The guide pages copy the regions in this file. Run roc scripts/build.roc docs after a change.

# The World loads by Chunk. The game keeps two columns of squares loaded,
# focus - 1 and focus, and D and A move the focus by one column. It keeps
# the Heightfield tile of each loaded Chunk.
Model : { world : U32, grid : Try(WorldGrid, [Missing]), focus : I32, requested : List(Str), tiles : Dict(Square, Heightfield.Grid) }

Square : { column : I32, row : I32 }

world_name = "prefab/world"

ground_id : U64
ground_id = 1

world_id : U64
world_id = 2

# The marker of the tile in grid slot s has the id tile_marker_id + s.
tile_marker_id : U64
tile_marker_id = 10

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Streaming", width: 800, height: 600 } }

# The base Pack holds the tree, which two squares share, so the tree stays
# loaded while the game swaps their Chunks.
init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	model = { world: 0, grid: Err(Missing), focus: 0, requested: [], tiles: Dict.empty() }
	{ model, commands: [Load({ pack: "world", assets: [world_name] }), Load({ pack: "base", assets: ["mesh/tree"] })] }
}

# A Chunk's entry gives its Heightfield tile.
loaded : Model, Str, Manifest -> Model
loaded = |model, pack, manifest|
	if pack == "world" {
		{ ..model, world: Mesh.resolve(manifest, world_name), grid: Prefab.grid(manifest, world_name) }
	} else {
		match tile_of(model, { pack, manifest }) {
			Ok((square, tile)) => { ..model, tiles: model.tiles.insert(square, tile) }
			Err(_) => model
		}
	}

tile_of : Model, { pack : Str, manifest : Manifest } -> Try((Square, Heightfield.Grid), [Missing, NotFound])
tile_of = |model, { pack, manifest }| {
	grid = model.grid?
	{ column, row, .. } = grid.squares.find_first(|square| chunk_name(square) == pack)?
	field = Heightfield.find(manifest, pack)?
	Ok(({ column, row }, Heightfield.grid(field)))
}

# region: step
# Each Chunk loads in a Pack of its own name. The Unloads come before the
# Loads.
step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, _results, _dt| {
	focus = model.focus + press(input, D) - press(input, A)
	match model.grid {
		Err(Missing) => { model: { ..model, focus }, commands: [] }
		Ok(grid) => {
			wanted = grid.squares.keep_if(|square| square.column == focus or square.column == focus - 1).map(chunk_name)
			unloads = model.requested.keep_if(|name| !wanted.contains(name))
			loads = wanted.keep_if(|name| !model.requested.contains(name))
			requested = List.join([model.requested.keep_if(|name| wanted.contains(name)), loads])
			tiles = model.tiles.keep_if(|(square, _)| wanted.contains(chunk_name(square)))
			commands = List.join([unloads.map(|name| Unload(name)), loads.map(|name| Load({ pack: name, assets: [name] }))])
			{ model: { ..model, focus, requested, tiles }, commands }
		}
	}
}

press : Vocabulary.Input, Key -> I32
press = |input, key| if (Key.pressed(input, key)) 1 else 0

chunk_name : { column : I32, row : I32, .. } -> Str
chunk_name = |{ column, row, .. }| "chunk/world/${column.to_str()}_${row.to_str()}"

# endregion

# One Raycast down onto the centre of each square, in the grid's order, so a
# Driver sees which crates the host keeps. A marker sits on each kept tile.
view : Model -> Vocabulary.Scene
view = |model| {
	squares = match model.grid {
		Ok(grid) => grid.squares.map(|square| { x: (square.column.to_f32() + 0.5) * grid.size, z: (square.row.to_f32() + 0.5) * grid.size })
		Err(Missing) => []
	}
	markers = match model.grid {
		Ok(grid) => grid.squares.map_with_index(|{ column, row, .. }, slot| model.tiles.get({ column, row }).map_ok(|tile| tile_marker(tile, slot))).keep_oks(|marker| marker)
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

fake_grid : WorldGrid
fake_grid = { size: 8.0, squares: [-1, 0].join_map(|row| [-1, 0, 1].map(|column| { column, row, tile: Tile })) }

# The tile of square (0, 0): 3 by 3 samples, 4 m apart.
fake_tile : Vocabulary.Heightfield
fake_tile = { columns: 3, rows: 3, cell: 4.0, scale: 0.5, origin: { x: 0.0, y: 1.0, z: 0.0 }, values: [0, 1, 2, 3, 4, 5, 6, 7, 8] }

fake_chunk_manifest : Manifest
fake_chunk_manifest = [{ name: "chunk/world/0_0", id: 7, duration: 0.0, size: { w: 0, h: 0 }, clips: [], content: Heightfield(fake_tile) }]

world_manifest : Manifest
world_manifest = [{ name: world_name, id: 5, duration: 0.0, size: { w: 0, h: 0 }, clips: [], content: World({ nodes: [], grid: fake_grid }) }]

ready : Model
ready = loaded(init(Config.empty).model, "world", world_manifest)

expect init(Config.empty).commands == [Load({ pack: "world", assets: ["prefab/world"] }), Load({ pack: "base", assets: ["mesh/tree"] })]

## The World's loaded keeps its Prefab id and its grid.
expect ready.world == 5 and ready.grid == Ok(fake_grid)

## The first step loads the squares of columns -1 and 0, by row and then column.
expect {
	first = step(ready, Input.empty, QueryResults.empty, 0.01)
	names = ["chunk/world/-1_-1", "chunk/world/0_-1", "chunk/world/-1_0", "chunk/world/0_0"]
	first.commands == names.map(|name| Load({ pack: name, assets: [name] })) and first.model.requested == names
}

## D moves the focus to column 1: column -1 unloads, then column 1 loads.
expect {
	first = step(ready, Input.empty, QueryResults.empty, 0.01)
	moved = step(first.model, { ..Input.empty, held: [Key.code(D)], pressed: [Key.code(D)] }, QueryResults.empty, 0.01)
	moved.commands == [Unload("chunk/world/-1_-1"), Unload("chunk/world/-1_0"), Load({ pack: "chunk/world/1_-1", assets: ["chunk/world/1_-1"] }), Load({ pack: "chunk/world/1_0", assets: ["chunk/world/1_0"] })]
}

## Before the World loads, the game sends no Load and places no World.
expect {
	model = init(Config.empty).model
	step(model, Input.empty, QueryResults.empty, 0.01).commands.is_empty() and view(model).nodes.len() == 3
}

## view casts one ray per square.
expect view(ready).queries.len() == 6

## A Chunk's loaded keeps its tile, and view puts the tile's marker on
## sample (2, 2), in the slot of square (0, 0).
expect {
	kept = loaded(ready, "chunk/world/0_0", fake_chunk_manifest)
	marker = view(kept).nodes.keep_oks(
		|node| match node {
			Draw(draw) if draw.id == tile_marker_id + 4 => Ok(draw.pos)
			_ => Err(NotMarker)
		},
	)
	kept.tiles.len() == 1 and marker == [{ x: 8.0, y: 5.0, z: 8.0 }]
}

## A step that unloads a Chunk drops its tile.
expect {
	kept = loaded(step(ready, Input.empty, QueryResults.empty, 0.01).model, "chunk/world/0_0", fake_chunk_manifest)
	left = step(kept, { ..Input.empty, held: [Key.code(A)], pressed: [Key.code(A)] }, QueryResults.empty, 0.01)
	kept.tiles.len() == 1 and left.model.tiles.is_empty()
}
