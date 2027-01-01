---
title: Assets and Packs
summary: Why assets load in named Packs, how to load and unload a Pack, what the Manifest holds, Prefabs and their files, heightfields, Worlds and their Chunks, how a game streams a World, and the meshes that need no file.
order: 5
---

# Assets and Packs

A game rarely needs every asset at once. A puzzle game may need a different
set of blocks and a different sky for each theme, and a larger game needs
to bring content in and out as the player moves. If the engine loaded
everything at startup, you could never change what is loaded. If your game
loaded files one by one, it would have to track which ones are still in
use.

rocco solves this with Packs. A Pack is a named set of assets, such as
meshes, skies, Sounds and Images, that load and unload together. Your game lists the
assets of each Pack in Roc, and sends a `Load` or `Unload` [Command]. The
host takes care of the files, the GPU data and the ids.

## Load a Pack

The entity game loads one mesh and one sky in a Pack called `sprout`:

<!-- region: examples/entity-game/main.roc#load -->
```roc
init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| { model: new_game(primitive_meshes, round_pickups, Id.empty), commands: [Load({ pack: "sprout", assets: ["mesh/sprout", sky_name] })] }

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, manifest| { ..model, meshes: resolve_meshes(manifest) }

sky_name : Str
sky_name = "sky/meadow"

# sprout is 0, the fallback, until loaded. A sky of 0 draws no sky.
primitive_meshes : MeshIds
primitive_meshes = {
	cube: Mesh.primitive(Cube),
	sphere: Mesh.primitive(Sphere),
	plane: Mesh.primitive(Plane),
	sprout: 0,
	sky: 0,
}

resolve_meshes : Manifest -> MeshIds
resolve_meshes = |manifest| { ..primitive_meshes, sprout: Mesh.resolve(manifest, "mesh/sprout"), sky: Mesh.resolve(manifest, sky_name) }
```
<!-- endregion -->

You can send `Load({ pack, assets })` from `init` or from `step`. The host
runs the Load at the top of a later frame, before that frame's steps:

1. The host loads each named asset that is not loaded yet.
2. The host calls `loaded` with the pack name and the [Manifest].
3. The next `step` gets the Model that `loaded` returned.

`loaded` comes in the next frame at the earliest. So the `view` of the step that
sent the `Load` never has its ids, and a `Load` from `init` is not done
before the first `view`. Draw something without the assets until `loaded`
arrives. If you send several Loads, their `loaded` calls come in the order
you sent them.

A Pack is loading from its `Load` until its `loaded`. Keep a list of the
Packs you have asked for, and send each `Load` once. If you send an
`Unload` for a loading Pack, the host cancels the Load, and `loaded` never
comes for it. A later `Load` of the same name starts again.

The host reports no progress inside a `Load`. If a loading screen must count
the assets, give each asset a Pack of its own and count the `loaded` calls.
Send all those Loads in one step. The host then reads and decodes several
assets at the same time. If you wait for each `loaded` before you send the next
`Load`, most of the host's worker threads have nothing to do. The
[village example](../examples/village/main.roc) loads its 93 meshes this way.

The Manifest holds each name that the `Load` asked for, in the order asked,
with its id. If the `Load` names a Prefab, the Manifest then holds each
asset and Prefab that the Prefab names. See [Prefabs](#prefabs). `loaded`
is the only place where you get ids, so find the ones
you need there and keep them in your Model. [`Mesh.resolve`][Mesh.resolve]
finds a name in the Manifest. Call it in `loaded`, not in `view`.

A mesh id goes in the `mesh` of a [Draw]. A sky id goes in the `sky` of the
`environment` of the [Scene], as in
`environment: { ..Environment.default, sky: model.meshes.sky }`. A Sound id
goes in a Play or a Speaker, as [Sound](sound.md) shows. `Mesh.resolve`
finds any name in the Manifest, so it gives sky ids too.
`Sound.resolve` gives Sound ids.

If a name is not on disk, or its file does not load, it gets id 0 in the
Manifest, and the host logs the name once.

## The assets folder

Put the asset files in a folder called `assets`, next to your `main.roc`.
Each kind of asset has its own folder:

| Kind | Where | Name |
|---|---|---|
| Mesh | a `.glb` file in `assets/meshes/` | `mesh/` and the file stem, such as `mesh/sprout` for `sprout.glb` |
| Sky | a folder in `assets/sky/` with six PNG files | `sky/` and the folder name, such as `sky/meadow` |
| Sound | a `.wav` or `.ogg` file in `assets/sound/` | `sound/` and the file stem, such as `sound/blip` for `blip.wav` |
| Image | a `.png` file in `assets/images/` | `image/` and the file stem, such as `image/coin` for `coin.png` |
| Prefab | a `.json` file in `assets/prefabs/` | `prefab/` and the file stem, such as `prefab/yard` for `yard.json` |
| Heightfield | a grey `.png` file in `assets/heightfields/`, with a `.json` sidecar of the same stem beside it | `heightfield/` and the file stem, such as `heightfield/mound` for `mound.png` |

The six faces of a sky are `px.png`, `nx.png`, `py.png`, `ny.png`,
`pz.png` and `nz.png`. Names are case-sensitive.

At startup, the host lists the mesh names, then the sky names, then the
Sound names, then the Image names, each in sorted order. The Prefab names and then the heightfield names come last. The host puts the list in `Config.assets`. It doesn't load any of
the files yet. Your game can read the list in `init`. For example, the
cards game in [Install and first run](install.md) asks for its card mesh
only when the file is on disk. See [Config].

## Unload a Pack

When your game no longer needs a Pack, send `Unload(pack)`. The host drops
the Pack, and unloads each asset that no other loaded Pack holds.

Packs don't depend on each other. You can have any number loaded at one
time, and unload them in any order. If two loaded Packs name the same
asset, it loads once and keeps one id.

To switch from one Pack to a new one:

1. Send `Load` for the new Pack.
2. In `loaded`, keep the new ids.
3. In a later step, send `Unload` for the old Pack.

This way the new ids exist before the old ids go, so no frame draws a
stale id.

## The fallback mesh

Id 0 is the fallback mesh, a magenta cube. The host draws it for each mesh
id that it does not know. So a misspelt name shows up on the screen instead
of stopping the game.

An id from a Pack that has unloaded is stale. A stale id draws the fallback
mesh, and the host logs it once. It never draws whatever mesh took its
place.

## The Primitives

The host makes four meshes itself: a cube, a sphere, a plane and a
cylinder. They load at startup, belong to no Pack and never unload, so you
can use them with no `Load`. [`Mesh.primitive`][Mesh.primitive] gives the id
of each one from a [Primitive] tag, such as `Mesh.primitive(Cube)`. Pong
draws only the cube, so it has no `assets/` folder.

Each Primitive fits the unit cube around its origin. The plane is flat in
x-z and faces up. The cylinder stands on the y axis with closed caps. Size
a Primitive with the Draw's `scale`: a cylinder with a `scale` of
`{ x: 0.2, y: 3.0, z: 0.2 }` is a post 3 units tall, and its caps stay
flat. `examples/primitives` draws all four.

## Prefabs

A Prefab is a tree of nodes in a JSON file: Draws, Lights, Colliders,
Speakers, Markers, Groups and other Prefabs. Your game loads it in a Pack
and places it with one `Prefab` Node. The host expands it each step.
[Prefabs in the Scene guide](scene.md#prefabs) shows how to place one,
change its nodes and read it in `loaded`.

A `Load` takes Prefab names and other asset names together. A Prefab
names other assets: the mesh of each Draw, the Sound of each Speaker, each
nested Prefab and each `asset` property. The host loads all of them in the
same Pack. This set is the closure of the `Load`. The Manifest lists the
closure:

1. The names that the `Load` asked for, in the order asked.
2. Each name that a Prefab reaches, once. The host reads the names of a
   Prefab in node order. When a name is a nested Prefab, the names of that
   Prefab come next, before the next name of the outer Prefab.

Each name has one id. So `loaded` finds every id in one Manifest, and
`Mesh.resolve` gives the id of a Prefab as it gives a mesh id. The Pack
holds each asset of the closure, and `Unload` drops them with the Pack.

The host spreads each `Load` over several frames. Worker threads read
and decode each asset and each texture as a separate job. At the top of
each frame, the main thread uploads their results for about 4 ms, so a
large closure does not stop the window. One heavy texture can still make
one long frame. Two Packs that use the same texture bytes
decode them once. Lockstep and Headless runs wait for each `Load`, so a
test sees the same frames on every machine.

The Manifest entry of a mesh has its box in `bounds`: the lowest and the
highest corner, in the mesh's own space. Use it to place a camera, or to find
the middle of something you draw. A skinned mesh has a larger box than its
bind pose, so that each Clip fits in it.

The Manifest entry of a Prefab carries its nodes in `content`, as
`Prefab(nodes)`. Every other entry has `Plain`. The nodes are in pre-order.
Each node has its Path, its name, its tags, its properties, its Pose local
to its parent node, and its kind. A nested Prefab stays a `Prefab(name)`
node, and its own Manifest entry holds its nodes.

If a Prefab names an asset that is not on disk, that name gets id 0 and
the host logs once. A missing mesh then draws as the fallback mesh. If a
Prefab places itself, directly or through other Prefabs, the host expands
the chain to its first repeat and logs the cycle once. If a Prefab file
does not parse, the Prefab gets id 0, and the host logs the error with the
node that has it.

### Save a Prefab

An editing tool can change the nodes of a Prefab and write them back into the
Prefab file. Send `SavePrefab` with the name of a loaded Prefab and a list of
edits. This one moves a Group and leaves its name, rotation and scale alone:

```roc
SavePrefab({
	prefab: "prefab/village",
	edits: [SetFields({ id, name: Keep, pos: Set({ x: 0.5, y: 0.0, z: 0.0 }), rot: Keep, scale: Keep, fields: [], properties: [] })],
})
```

There are four edits. Each one names a node by its local id, the last id of its
Path:

- `SetFields` sets the name and the Pose of a node of any kind, the fields of its
  kind and the values of its properties.
- `AddNode` adds a node.
- `DeleteNode(id)` deletes a node and all its children. If the file has no such
  node, nothing happens.
- `MoveNode` moves a node and its children to another parent, or to another
  place in the same one.

The host does the edits in list order, so an edit can name a node that an
earlier one added. If one edit fails, the host writes none of them.

The host changes only the text of the edits in
`assets/prefabs/village.json`. The other nodes, the ids and the line layout stay
as they are, so a diff shows only the edit.

A `Set` Pose is local to the parent node. Only a Draw, a Group and a nested
Prefab have a `scale` in the file, so the host writes none for the other kinds. A
name can hold any text. The host writes it as a JSON string, and it does not
check that another node has the same one.

Send `Set` only for the fields that the person changed. The host reads the
file from disk when it saves, and `Keep` leaves what is there, so a scale
that someone else wrote in the meantime is not lost.

`fields` and `properties` are lists of what the person changed, and the file
keeps everything that is not in them. This gives a lamp a longer range and puts
it in another group:

```roc
SetFields({ id: lamp, name: Keep, pos: Keep, rot: Keep, scale: Keep, fields: [Range(12.0)], properties: [{ name: "group", value: I64(20) }] })
```

The node must already have the field or the property, and the property must keep
its type. The host skips any other value without an error, because someone may
have changed the kind of the node in the file.

An added node has the fields of a `PrefabNode`, with an `id` in the place of the
Path. Your game makes the id, a random `U64` that no other node of the file
uses. `parent` is `TopLevel` or `Under(id)` of a Group. `place` is `First`,
`Last` or `After(id)` of another child of that parent. If the parent has no such
child, the node goes last. This adds a Group with one barrel in it:

```roc
SavePrefab({
	prefab: "prefab/village",
	edits: [
		AddNode({ node: { ..blank, id: yard, name: "Yard", kind: Group }, parent: TopLevel, place: Last }),
		AddNode({ node: { ..blank, id: barrel, name: "Barrel", kind: barrel_draw }, parent: Under(yard), place: Last }),
	],
})
```

An added node has no children of its own, so add a Group first and then each
child. The host writes the node in the layout of the file and leaves out each
field that has its default value. The assets that a new node names load with
the Prefab, and an asset that no node names any more unloads.

`MoveNode` takes an `id`, a `parent` and a `place`. The Pose of the node keeps its
numbers, which are then local to the new parent. If the node must stay where it
is, send a `SetFields` with the new Pose in the same list.

The next `step` gets the result in `Input.saves`, one entry for each
`SavePrefab` in the order you sent them. Each entry has the `prefab` name and
a `result`, which is `Saved` or `Failed(reason)`. The reasons are:

- `NotLoaded`: no loaded Pack holds a Prefab of that name.
- `UnknownNode(id)`: a `SetFields` or a `MoveNode` names a node that the Prefab
  does not have.
- `UnknownParent({ id, parent })`: the node `id` cannot go under `parent`,
  because the Prefab has no such node.
- `NotGroup({ id, parent })`: `parent` is there, but it is not a Group.
- `DuplicateId(id)`: an added node has the id of a node that is there.
- `IntoItself({ id, parent })`: the Group `id` cannot move to `parent`, which is
  the Group or a node in it.
- `ContainsItself({ id, prefab })`: the added node `id` places `prefab`, which is
  the saved Prefab or contains it, also through other Prefabs.
- `NotFinite(id)`: a number for that node is NaN or infinite.
- `BadPrefab(text)`: the file on disk cannot be read as a Prefab, or an added
  node names an asset of the wrong kind.
- `WriteFailed(text)`: the host could not write the file.
- `NotSupported(text)`: a web build cannot save, and the host does not save
  a World.

A failed save leaves the file as it was, so keep the edits in your Model
until you see `Saved`. After a save, the host reads the Prefab again and calls
`loaded` for each Pack that holds it. It does this for an empty `edits` list
too, so you can ask for the tree on disk. The Prefab and its assets keep their
ids. `loaded` can come before or after the step that gets the result.

## Heightfields

A heightfield is a grid of heights from a grey PNG. Your game reads it in
`loaded` and builds a `Ground` from it with the collide package, so a
character can walk on the terrain in the same step. The host keeps the
values on the CPU only, while a loaded Pack holds the heightfield. It makes
no GPU copy, so a heightfield draws nothing. To shade terrain from the same
heights, load the picture as an Image too.

Load a heightfield by its name, or name it in a Prefab with an `asset`
property, such as `{"name": "terrain", "asset": "heightfield/mound"}`. The
Manifest entry of a heightfield carries its grid in `content`, as
`Heightfield(field)`. Its `size` is the size of the PNG.

The `Heightfield` module reads the grid:

- [`Heightfield.find(manifest, name)`][Heightfield.find]: the grid of the
  heightfield with that name, or `Err(Missing)`.
- [`Heightfield.grid(field)`][Heightfield.grid]: the grid in metres, the
  record that `Ground.heights` takes. Each height is
  `origin.y + value * scale`.

```roc
ground = match Heightfield.find(manifest, "heightfield/mound") {
	Ok(field) => Ground.heights(Heightfield.grid(field))
	Err(Missing) => Ground.flat(0.0)
}
```

The values cross the seam in `loaded` only. Keep the grid in your Model, so
that `step` can build the same Ground. `examples/prefabs` loads
`heightfield/mound` through its yard Prefab, stands each spawn cube on it,
and draws it as one cube for each cell of the grid. Its `loaded` keeps the
grid in the Model, and its `step` walks a character over the mound with the
controller package. Hold WASD to walk it:

<!-- region: examples/prefabs/main.roc#step -->
```roc
# The grid crosses the seam in loaded only, so step builds the Ground from the
# grid in the Model.
step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, _results, dt| {
	walker = Controller.step(model.walker, walk_intent(input), walk_ground(model.mound), no_solids, dt)
	{ model: { ..model, walker }, commands: [] }
}

# The yard's plane is at height 0 and the mound rises from it.
walk_ground : Try(Heightfield.Grid, [Missing]) -> Ground.Ground
walk_ground = |mound| match mound {
	Ok(grid) => Ground.highest(Ground.heights(grid), Ground.flat(0.0))
	Err(Missing) => Ground.flat(0.0)
}
```
<!-- endregion -->

If the sidecar is missing or bad, the PNG is in colour, or the grid is
smaller than 2 by 2, the heightfield gets id 0 and the host logs once. Its
entry then has `Plain`, so `Heightfield.find` gives `Err(Missing)`.

## Worlds and Chunks

A World is a Prefab that the host loads in squares, so a game loads only
the part of a large world near the player. Give the Prefab file a top-level `chunks` field with the
side of a square in metres, such as `"chunks": {"size": 64}`. Author the
whole world in that one file.

The host splits the World into a grid. Measured from the World's origin,
square (0, 0) spans x and z from 0 to the size. The indices can be
negative.
The host puts each Draw, Light, Collider, Speaker and Marker in the square
that holds its origin. A nested Prefab goes whole to the square of its own
origin, even when its nodes reach into the next square. A Group belongs to
no square, so the host places each of its children on its own.

A `Load` that names a World loads none of its assets. Its Manifest entry
carries `World({ nodes, grid })`: the whole tree, as a Prefab entry carries
it, and the grid. `Prefab.grid(manifest, name)` reads the grid: its `size`,
and in `squares` each square with content, by row and then by column.
`Prefab.nodes` and `Prefab.world` read the tree as they read a Prefab.

Each square with content is a Chunk, with the asset name
`chunk/<world>/<column>_<row>`, such as `chunk/world/-1_3`. A `Load` of a
Chunk loads the assets of its square's nodes. Its Manifest starts with the
Chunk, then lists each asset of the square as a Prefab lists its closure.
Load each Chunk in a Pack of its own, so that it can unload alone.

A World can name one heightfield in its `chunks` field, such as
`"chunks": {"size": 128, "heightfield": "heightfield/world"}`. The host
loads it with the World and cuts it into one Heightfield tile per square.
Neighbouring tiles share their edge samples, so a point inside a square
reads one tile. A square that the heightfield covers whole gets a tile,
even with no nodes in it. The grid marks each such square with `tile: Tile`,
and every other square has `NoTile`. The Chunk's Manifest entry carries its
tile as `Heightfield(...)`, so `Heightfield.find(manifest, chunk)` reads it
as it reads a heightfield. The tile's origin is the square's corner.

The host cuts tiles only when the size is a whole number of `cell`s and
the sidecar's `origin` lies on a square corner. Otherwise it logs once,
the grid marks no tile, and the World's Manifest lists the heightfield
after the World with the whole grid, as for a heightfield that a Load
names.

Place the World with one `Prefab` Node at the identity Pose. The host draws
only the nodes of squares whose Chunk a loaded Pack holds. A node of any
other square draws nothing, lights nothing, collides with nothing and plays
nothing, so it answers no Query. A Change still reaches it by its Path, and
a `Replace` draws its replacement.

Put the assets that several squares share in a base Pack that you load at
the start. Then a shared mesh does not unload and load again when the
player moves from one square to the next.

These cases log once:

- A Chunk of a World that is not loaded, or of an empty square, gets id 0.
  A later `Load` of the same name tries again.
- A World inside another Prefab expands as a plain Prefab, with all of its
  assets in that Pack.
- An `Unload` of a World drops only its node list and heightfield. A Pack
  that holds one of its Chunks stays loaded, and its nodes draw nothing.

### Stream a World

`packages/stream` picks the Chunks to load from the player's position. It
is pure Roc, so a game tests its streaming with `expect` and no host.
Import it as `import stream.Streaming` and keep one Streaming state in the
Model. Make it in the World's `loaded` with
`Streaming.init(config, { world, grid })`, where `grid` is the World's
`Prefab.grid`. The config sets:

- `load_radius`: the policy wants a Chunk when the nearest point of its
  square lies within this many metres of the player. Set it to the end of
  your fog, so that the edge of the loaded ring stays hidden.
- `unload_radius`: the policy drops a Chunk past this radius. It defaults
  to the load radius plus half a Chunk, so a Chunk at the edge does not
  load and unload again as the player moves to and fro.
- `max_requests`: the most Chunk Loads in flight, 4 by default.
- `max_chunks`: the most Chunks that are requested or resident at once.
  At the cap, the policy first unloads the farthest resident Chunk beyond
  the load radius. If there is none, it waits.

Each step, `stream.update({ x, z })` gives the new state, the `unloads` and
the `loads`, each a list of `{ name, column, row }` records. Send each
Unload, then each Load, so that an Unload frees its slots before a Load in
the same step. Load each Chunk in a Pack of its own name. The policy loads
the player's own square first, then the nearest. Pass every Pack name that
`loaded` gets to `stream.loaded(pack)`. When the player leaves the World,
`Streaming.clear(stream)` gives an Unload for every Chunk.

Size `capacity.meshes` for the cap: the meshes of the base Pack, plus
`max_chunks` times the most unique meshes in one Chunk.

A Chunk's Heightfield tile is resident exactly while its Pack is loaded.
Convert it once, in `loaded`, and drop it in the step that unloads its
Chunk. Each step, `Ground.tiles` in `packages/collide` builds the Ground
from the resident tiles. It also gives `covers(x, z)`, which is false on a
square whose tile is still pending. There the Ground misses, so keep the
player off it: skip the controller until the tile under the spawn arrives,
and keep the old foot when the next foot lands on a pending tile, as at a
wall. Build the Solids once, from the World's tree, and not Chunk by Chunk.
Ask the Ground only where `covers` is true. A far object takes its height
from its pose in the World's tree.

`examples/streaming` loads its World and a base Pack with the tree that two
squares share. The World's `loaded` starts the policy and builds the
Solids, and each Chunk's `loaded` keeps the Chunk's tile:

<!-- region: examples/streaming/main.roc#loaded -->
```roc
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
```
<!-- endregion -->

The example caps the policy at four Chunks, so the player stops at the
east column until a walk south takes square (-1, -1) out of the load
radius and the policy unloads it. For the Bridge check, E loads an empty
square twice in one step and Q unloads the World while its Chunks stay
loaded, so the host logs three of the cases above.

The example's `step` calls `stream_step`, which sends the policy's Unloads
and Loads and walks the player on the resident tiles:

<!-- region: examples/streaming/main.roc#step -->
```roc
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
```
<!-- endregion -->

## The Import cache

On a desktop, the host converts the textures of your meshes to BC7 the first
time that it loads them. It keeps the result, so the next start skips the PNGs
and loads faster. You do nothing to get this. The Editor and every game use it.

The converted textures are in one folder for all your games:

| System | Folder |
|---|---|
| macOS | `~/Library/Caches/rocco/imports` |
| Linux | `~/.cache/rocco/imports`, or in `XDG_CACHE_HOME` if that is set |
| Windows | `%LOCALAPPDATA%\rocco\imports` |

You can delete the folder at any time, and the next start makes it again. When
you edit a PNG, the host sees new bytes and converts it again, so you never need
to clear the cache to see an edit. Above 2 GB, the host deletes the textures that
no game has used for the longest time.

A shipped game does the same on the player's computer, so its first start is a
little slower than the ones after it. If the host can't write to the folder, it
logs that once and the game runs as normal.

Set `ROCCO_IMPORT_CACHE` to use another folder. A run with the
[Bridge](bridge.md), in Lockstep or Headless, or with `ROCCO_EXIT_AFTER_FRAMES`
uses the cache only if you set it.

A web page keeps its textures in the browser instead of a folder. See
[Textures and memory](web.md#textures-and-memory).

## Reference

### Where the host looks for assets

The host looks for `assets/` in the folder of the program path:

- With `roc main.roc` or `roc run main.roc`, that is the folder of
  `main.roc`.
- With a built binary, it is the folder of the binary. If you start the
  binary by its name from `PATH`, the path has no folder, so the host reads
  `assets/` in the working directory.

The variable `ROCCO_ASSETS` gives a different path for the `assets` folder.

`Launch.assets` names a second folder of the same shape. A relative path
starts at the working directory. The host lists it after `launch`, so only
the `Config.assets` that `init` gets holds its names. If both folders hold a
name, the host uses the file in the game's own folder and logs the other.
A save of a Prefab from the second folder writes to that folder. The host
watches only the game's own folder for shader changes, and a web page has no
second folder.

### Commands that do nothing

The host ignores these Commands, and logs each one once:

- a `Load` for a Pack that is already loaded,
- a `Load` for a Pack that is loading,
- an `Unload` for a Pack that is not loaded or loading.

### Meshes from glTF

A mesh file is a binary glTF (`.glb`) file. In glTF, a mesh has one or
more primitives, each with its own triangles and material. The host merges
every primitive of every mesh node in the glTF scene into one mesh, and
each glTF material draws as you authored it. Export the model as it is:
fur, metal and glowing lenses can share one file. The glow example's
salvage block has a matte ceramic, a metallic rust and a glowing neon
material, and `examples/glow/source/make_meshes.py` shows the Blender
nodes and export settings that make it.

- Each primitive must hold triangles. If one does not, the file does not
  load, and its name gets id 0.
- The material is glTF metallic-roughness. Each material keeps its own
  base colour, metallic and roughness factors, and its own base colour and
  metallic-roughness textures.
- Each material's normal map and occlusion map draw. See
  [Normal and occlusion maps](#normal-and-occlusion-maps).
- Each material's emissive draws: `emissiveFactor`, `emissiveTexture` and
  `KHR_materials_emissive_strength`. An emissive surface lights nothing
  else.
- A material with `KHR_materials_unlit` skips the lights and draws its base
  colour plus its emissive. The other materials of the mesh still take the
  lights.
- A primitive with no material draws matte grey.
- The primitives that share a material draw together, so a model split
  into many primitives costs one draw per material. Materials that differ
  only in their base colour factor, including Alpha, also draw together,
  because the host keeps that colour on the vertices. A robot with a red,
  a white and a grey material that share their other values costs one draw.
  Each part counts once against `Launch.capacity.draws`, except a
  double-sided Blend part, which counts twice. See
  [Past a capacity](launch.md#past-a-capacity).
- A Draw's `tint` and `glow` apply to every material of its mesh.
- A mesh draws up to 16 textures. A texture that several materials share
  counts once. Blender writes a glTF texture for each material that uses an
  image, and the host loads the textures that name the same image and
  sampler as one. A texture used as a metallic-roughness map and also as a
  base colour or emissive map counts twice, because the two read their
  colours differently. Normal and occlusion maps read their colours as
  metallic-roughness maps do, so a packed image that a material names as
  both its occlusion and its metallic-roughness texture counts once. A
  texture that cannot draw, such as a JPEG, does not count. A file with
  more still loads: the textures past the first 16
  do not draw, and the host logs a line that ends in "the textures past
  the first 16 do not draw". The host keeps room for 16 textures in every
  mesh slot, about a third of a megabyte for the 64 mesh slots of the
  default Capacity.
- A file with a Skin loads as one skinned mesh. See
  [Skinned meshes](#skinned-meshes).

### Alpha modes and glass

The material's glTF `alphaMode` selects Opaque, Mask or Blend. Opaque is the
default and ignores Alpha. Mask cuts out pixels whose Alpha is below
`alphaCutoff`, which defaults to 0.5. Blend shows surfaces behind the part.
The base colour factor and texture supply Alpha. A Draw's `tint` and `glow`
still apply to every part.

In Blender, lower the material's Alpha below 1 to export Blend. To export
Mask, connect a clip node, such as Round or Less Than, to Alpha. Enable
Backface Culling for a single-sided Mask or Blend part. With Backface
Culling off, Blender writes `doubleSided: true`. A double-sided Mask part
draws both faces. A double-sided Blend part draws its back faces before its
front faces and uses two draws of `Launch.capacity.draws`. Opaque parts
always cull back faces, even if the file says `doubleSided: true`.

The host draws Opaque and Mask parts, then the sky, then Blend parts.
Blend parts sort back to front by the centre of each Draw's world box.
This sort cannot order triangles inside one Draw. Blend parts of one Draw
keep their file order. Split overlapping glass into separate Draws when
their order matters. Blend parts cast no shadow. A Mask part casts the
whole shape of its triangles, from faces that point at the Sun; its cutout
does not appear in the shadow.

Use Alpha for glass. The host does not implement refraction or
`KHR_materials_transmission`. A material with that extension draws by its
`alphaMode` and logs `Transmission_Ignored`. An Opaque material with
Transmission stays solid.

### Normal and occlusion maps

A normal map adds detail that the mesh does not model, such as ribs,
seams and dents. An occlusion map darkens the creases that the light from
the sky and the room cannot reach. The glow example's panel has both, and
`examples/glow/source/make_panel.py` shows how to make them from one
height field.

- `normalTexture` is a tangent-space normal map, as glTF defines it. Its
  `scale` multiplies the red and green of the map, so 0 draws the mesh's
  own normals and a value above 1 makes the detail steeper. It is 1 when
  the file does not give it.
- `occlusionTexture` reads the red channel. Its `strength` mixes from no
  occlusion at 0 to the full map at 1, and it is 1 when the file does not
  give it. The host clamps it to 0 to 1. The occlusion darkens only the
  ambient light, both its diffuse and its specular part. Direct light from
  the Sun, the other Directionals and the Point lights stays as it is.
- glTF lets one image carry occlusion in red, roughness in green and
  metallic in blue. Name it as both the `occlusionTexture` and the
  `metallicRoughnessTexture`, and the host decodes it once.
- The host converts each texture to BC7, which takes about a
  quarter of the GPU memory and changes some texels a little. A texture stays
  as it is when its sampler has a nearest filter, when its width or height is
  not a multiple of 4, or when the GPU has no BC7. For pixel art, use a nearest
  filter. The host keeps the result in [the Import cache](#the-import-cache).
- Every texture reads the first UV set, `TEXCOORD_0`. A texture that names
  another `texCoord` still draws, with the first UV set, and the host logs
  a line that ends in "a texture names a texCoord other than 0, so it
  draws with the first UV set".

A normal map is baked against the mesh's tangents, the directions in which
u and v grow across each face. The host draws it right only with the same
tangents. Export them with the mesh: in Blender, tick Data > Mesh >
Tangents in the glTF export. Blender bakes normal maps in MikkTSpace, and
this writes those tangents as `TANGENT`.

If a normal-mapped primitive has no `TANGENT`, the host makes its own
tangents from the UVs and logs a line that ends in "a normal-mapped
primitive has no TANGENT, so the host makes tangents that may not match
the baker; export tangents". They match the bake on flat faces. On curved
faces, UV seams and mirrored UVs they can differ, and the light shows
creases that the bake did not have. A primitive with no normal map needs
no tangents, and logs nothing.

### Skinned meshes

A `.glb` with a Skin loads as one skinned mesh, and its Manifest entry
lists its Clips, each with a name, an id and a duration. A Draw plays a
Clip through its `pose`. With no Clip named, the mesh draws in its bind
pose. [Tutorial chapter 10](tutorial/10-animation.md) walks through it,
and [Animation](animation.md) covers fades, phase sync and Grounding.

The file must follow these rules:

- It has at most one Skin, with at most 64 Joints.
- Every mesh node uses that Skin. A file that mixes skinned and unskinned
  mesh nodes does not load.
- Each primitive has `JOINTS_0` and `WEIGHTS_0`. The host reads up to 4
  Joints for each vertex, and keeps each weight in 8 bits.
- Clip keys are LINEAR or STEP, not CUBICSPLINE. A Clip can key the
  translation, the rotation and the scale of a Joint.
- No Joint scales more along one axis than another. The host turns the
  normals with the skin matrix, so a non-uniform scale lights the mesh
  wrong. The file loads, so nothing warns you.

If a file breaks one of the first four rules, it does not load, its name
gets id 0, and the host logs the reason, for example:

```
pack "pip" names "mesh/pip", but the file has more than one Skin; its id is 0
```

The other reasons are "the file mixes skinned and unskinned mesh nodes",
"the Skin has more than 64 Joints", "a Clip has CUBICSPLINE keys; export
LINEAR or STEP keys", "a skinned primitive has no JOINTS_0 or WEIGHTS_0",
and two for a broken file: one for a bad Skin and one for a bad Clip.

A Clip that moves morph weights or a node that is not a Joint still
loads. The host skips that part of the Clip and logs a line that ends in
"so the Clip skips that channel". A file with no Skin loads as a rigid
mesh, and the host ignores its Clips.

The host pads the box of a skinned mesh by a quarter of its largest side.
The shadow map fits the boxes, so an arm or a leg that a Clip swings out
still casts its shadow.

### Images

An Image is a PNG file. The host decodes it to 8-bit RGBA and uploads it
with no mipmaps. Its Manifest entry carries its width and height in pixels.
In `loaded`, `Image.resolve(manifest, "image/coin")` gives the id and
`Image.size(manifest, "image/coin")` gives the size. Keep both in your Model.

Before the upload, the host gives each fully transparent pixel the colour
of the nearest visible pixels. Alpha stays 0, so nothing new shows, but a
scaled Image gets no dark fringe at its edges.

An `Image` value names an Image, the part of it to show, a tint and a
filter. Start from `Image.default` and set its `id`. A `Px` region counts
in the pixels that `Image.size` reports, from the top-left corner, so one
sprite sheet can hold many pictures. A Panel shows it with
`image: Show(image, Fit)`. See [Images in the UI](ui.md#images).

### The Prefab file

A Prefab file is one JSON object:

```json
{"rocco_prefab": 1, "nodes": [
  {"id": "3f9a61c2d04b7e15", "name": "Ground", "scale": [10, 1, 8], "draw": {"mesh": "primitive/plane", "tint": [0.35, 0.45, 0.3]}},
  {"id": "8b27e0f4a19c5d63", "name": "Trees", "pos": [0, 0, -1], "group": {}, "children": [
    {"id": "c41d9e7a2f6b0835", "name": "Big tree", "pos": [-2.4, 0, 0], "scale": [1.3, 1.3, 1.3], "prefab": "prefab/tree"}
  ]},
  {"id": "d2905fa83b6e1c47", "name": "Spawn", "pos": [1.2, 0, 1.8], "tags": ["spawn"], "properties": [{"name": "size", "f32": 0.6}], "marker": {}}
]}
```

- `rocco_prefab` is the file version. It must be 1.
- `chunks` makes the Prefab a World. Its `size` is the side of a square in
  metres, above 0. Leave it out for a plain Prefab.
- `nodes` holds the root nodes. A Group holds its child nodes in
  `children`. No other kind has `children`.

Each node has these fields:

| Field | Value | If it is not there |
|---|---|---|
| `id` | 16 hex digits, as a string. Each node in the file has its own id. | the file does not parse |
| `name` | a string | the file does not parse |
| `tags` | a list of strings | no tags |
| `properties` | a list of properties, as below | no properties |
| `pos` | 3 numbers, local to the parent node | `[0, 0, 0]` |
| `rot` | 4 numbers, a quaternion in the order x, y, z, w | `[0, 0, 0, 1]` |
| `scale` | 3 numbers. Only a `draw`, a `group` or a `prefab` node has it. | `[1, 1, 1]` |

The id is a string, so a tool in JavaScript or Python does not round it.
Give each new node a random id, so two people who add nodes on two
branches do not make the same id.

Each node also has exactly one kind field:

| Kind | Value |
|---|---|
| `group` | `{}`. Its `children` hold its child nodes. |
| `draw` | `mesh`, a `mesh/`, `lod/` or `primitive/` name. `tint` and `glow`, 3 numbers each, default `[1, 1, 1]` and `[0, 0, 0]`. `casts_shadow`, default `true`. |
| `light` | one of `{"ambient": color}`, `{"directional": {"dir", "color", "shadow"}}` or `{"point": {"color", "range"}}`. A directional Light needs all of `dir`, `color` and `shadow`. A Point Light is at the node's `pos`. |
| `collider` | one of `{"box": half sizes}`, `{"sphere": radius}` or `{"capsule": {"radius", "half_height"}}`. |
| `speaker` | `sound`, a `sound/` name, and `gain`, `pitch`, `range` and `repeat`, which is `"loop"` or `"once"`. All are needed. |
| `prefab` | the name of another Prefab, such as `"prefab/tree"`. |
| `marker` | `{}`. A Marker draws nothing. Your game reads its Pose, tags and properties in `loaded`. |

A property has a `name` and one value field: `bool`, `i64` (a whole
number), `f32`, `str`, `vec3` (3 numbers), `rgba` (4 numbers) or `asset`
(an asset name). An `asset` property joins the closure.

The host reads a file strictly, so a misspelt field does not pass unseen.
These fail the file:

- an unknown field,
- a value of the wrong type,
- an asset name of the wrong kind, such as a `sound/` name in `mesh`,
- two nodes with the same id,
- a node with no kind field, or with two,
- a missing required field. The required fields are `rocco_prefab` and
  `nodes` in the file, `id` and `name` in each node, `mesh` in a `draw`,
  `dir`, `color` and `shadow` in a directional Light, `color` and `range`
  in a Point Light, `radius` and `half_height` in a capsule, and every
  field of a `speaker`.

### The heightfield files

A heightfield is two files with the same stem in `assets/heightfields/`:
a grey PNG, such as `mound.png`, and a JSON sidecar, such as `mound.json`.
A sidecar with no PNG names nothing.

The PNG holds one sample in each pixel:

- A 16-bit grey PNG keeps each value, from 0 to 65535.
- An 8-bit grey PNG widens each value by 257, so 255 becomes 65535.
- A colour PNG, or a grey PNG with a transparent colour, fails.
- The grid must be at least 2 by 2.

The sidecar is one JSON object with three fields. All three are required:

```json
{"cell": 0.25, "scale": 0.001, "origin": [0, 0.02, 0.5]}
```

| Field | Value |
|---|---|
| `cell` | the distance in metres between two neighbour samples. It must be more than 0. |
| `scale` | the metres of one step of a sample value. It must be more than 0. |
| `origin` | the world position of sample 0, as 3 numbers `[x, y, z]`. |

An unknown field fails the sidecar. The sample at column `c` and row `r`
lies at `x = origin.x + c * cell` and `z = origin.z + r * cell`, with the
height `y = origin.y + value * scale`. Columns run along `+x` and rows
along `+z`. PNG row 0 is row 0. With a `scale` of 0.002, the 16 bits cover
131 m in steps of 2 mm.

### Capacities

The [Launch] sets the size of each asset table: `capacity.meshes`,
`capacity.skies`, `capacity.sounds` and `capacity.images`. When a table is full, a `Load` gives the new name id 0,
and the host logs once. See [Launch](launch.md) for the capacities. The
Prefab table and the heightfield table have no capacity: each grows with
the number of its assets that are loaded.

[Command]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Command
[Config]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Config
[Scene]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Scene
[Draw]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Draw
[Launch]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Launch
[Manifest]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Manifest
[Mesh.resolve]: https://pixelsprout.dev/projects/rocco/api/mesh/#Mesh.resolve
[Mesh.primitive]: https://pixelsprout.dev/projects/rocco/api/mesh/#Mesh.primitive
[Primitive]: https://pixelsprout.dev/projects/rocco/api/mesh/#Mesh.Primitive
[Heightfield.find]: https://pixelsprout.dev/projects/rocco/api/platform/Heightfield/#Heightfield.find
[Heightfield.grid]: https://pixelsprout.dev/projects/rocco/api/platform/Heightfield/#Heightfield.grid

A World can build [Far ground](streaming.md) from its Heightfield for squares whose Chunks are not loaded.

A Scatter asset lives at `assets/scatters/<stem>.json` with a `scatter/<stem>` name:

```json
{"meshes":[{"mesh":"mesh/tree","points":[[0,0,0,0,1]]}]}
```

Each point gives x, y, z, yaw in radians, and positive uniform scale.
A Load holds the meshes that the Scatter names.
An LOD name holds the LOD set; load its mesh tiers separately.
Place its id with `Scatter({ ..Scatter.default, scatter: id })`.
A Scatter has Pose, tint, glow, material, shadow, and shader values for all points.
Blend parts draw nothing and log once.
Scatter points do not consume `capacity.draws`.
The host reserves 256 placements and 4096 part batches per pass, and logs reserve exhaustion once.

### Impostor baking

An LOD tier can request an atlas that the host bakes during its Load:

```json
{"mesh":"mesh/tree","until":150},
{"impostor":{"grid":12,"size":1024,"shader":"shader/Tree"},"until":1500}
```

The optional `shader` names a Surface Shader asset.
The LOD Load holds that Shader without loading the mesh tier into the mesh table.
The bake uses the Shader's default parameters and imported mesh textures.
If `shader` is absent, the bake uses the built-in material.
A Shader without a bake program logs a warning and leaves the impostor tier unavailable.
Rebuild that Shader with the current tools.

`grid` defaults to 12 and must be at least 2.
`size` defaults to 1024 and must be a power of two that is at least `grid`.
The host makes base-colour/coverage and normal/depth maps.
Lighting uses material constants from the first source part.
Those constants represent the whole atlas when the source has multiple materials.
The host runs atlas frames, dilation, and coverage-preserving mip passes as upload units.
The 4 ms upload budget permits at least one unit, so an atomic unit can exceed that budget.
The impostor remains unavailable until every unit finishes.
The host then releases the temporary source mesh.

The host reserves 4 MiB of uniform space for bake work in each Frame.
If that reserve fills, the host continues the bake in the next Frame.
A source that needs more than that reserve for one atlas frame logs a resource error.
The reserve reduces the maximum `capacity.draws`; the Launch error gives the current limit.
