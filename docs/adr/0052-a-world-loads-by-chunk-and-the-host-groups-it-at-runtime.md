# 0052: A World loads by Chunk, and the host groups it at runtime

Status: accepted, 2026-12-14. Grilled for the world streaming map
(8mve9pce). Builds on: ADR 0003, ADR 0043, ADR 0044, ADR 0051.
Amended by: ADR 0062 (a World's Far ground), for the assets that a
World's Load loads.

## Context

The world streaming map targets a world of about 2 km x 2 km. The game
picks the chunks near the player, and the engine loads them. A Load takes
only asset names (ADR 0003), so a chunk's contents must be named by
something.

A Prefab is authored ahead of time (ADR 0043). A chunk is not authored: it
is a runtime unit, a square that loads and unloads as the player moves.
ADR 0044 says the host always reads source files, and it rejected a
required bake.

The unicorn game builds its world in one Blender scene. It exports one
512 m x 256 m grid of heights at 1 m, 32 terrain meshes of 64 m, and 110
placements as generated Roc source. It sends one Load of 76 names. The
fog ends at 244 m, the player runs at up to 8 m/s, and the host has 128
mesh slots.

## Decision

- A World is a Prefab whose file has a top-level field
  `"chunks": { "size": <metres> }`. The host loads a World's assets by
  Chunk. The field counts only on a World that a Load names directly. A
  nested World is expanded as a plain Prefab, with one log line.
- The grid has squares at multiples of the size from the World's own
  (0, 0), in x and z. Indices can be negative. The game places a World at
  the identity pose.
- The host reads the World's nodes once and assigns each Draw, Light,
  Collider, Speaker and Marker to the square that holds its origin. A
  nested Prefab goes whole to the square of its origin. A Group belongs
  to no square, and its children are assigned one by one.
- A Load of a World gives `loaded` the whole tree once (ADR 0043) and the
  grid: the size and the squares that have content. It loads no assets.
- A chunk has the asset name `chunk/<world>/<column>_<row>`, such as
  `chunk/world/3_5`, where `<world>` is the World's Prefab name without
  `prefab/`. A Load of a chunk loads the assets of its nodes. Its
  Manifest gives their ids and the chunk's heightfield tile. A chunk of
  an empty square, or of a World that is not loaded, gets id 0 and one
  log line.
- A World names one heightfield (ADR 0051). The host cuts it into one tile
  per square. Neighbouring tiles share their edge samples, so a query
  inside a square reads one tile. The host cuts tiles only when
  `size / cell` is a whole number and the sidecar origin lies on a square
  corner. Otherwise it logs once and the game gets the whole grid, as in
  ADR 0051. A square outside the heightfield gets no tile.
- The game places the World as one Node. The host draws only the nodes
  whose chunk is loaded. A node of a chunk that is not loaded draws
  nothing, lights nothing, collides with nothing and plays nothing. A
  Change still reaches any node by its Path.
- A game loads its shared assets in a base Pack at the start, so that a
  shared mesh never drops to zero refs between two chunks. This is a
  guide rule, not an engine check.
- The unicorn game uses a chunk size of 128 m: a 16 x 16 grid for 2 km,
  about 27 chunks loaded at a fog end of 244 m, and a tile of 129 x 129
  samples at 1 m.

## Considered options

- One generated Prefab per square. Rejected: a Prefab is authored, and
  these files would be build output in the source tree that each world
  change rewrites.
- A generated index of placements per square. Rejected: a second format
  that says what a Prefab already says.
- A required build step that splits the World. Rejected by ADR 0044. A
  release bake can still compute the grouping ahead of time.
- One heightfield file per square. Rejected: 256 PNGs and 256 sidecars of
  generated output for a 2 km world.
- One world heightfield that the game gets whole. Rejected: about 8 MB in
  the host and again in the Model, and it does not grow past 2 km.
- The chunk size in the Load. Rejected: a release bake could not group
  ahead of time.
- 64 m chunks. Rejected for the unicorn game: about 73 chunks loaded at
  once overrun the 128 mesh slots.
- The term "cell" or "tile". Rejected: "cell" is the heightfield sample
  spacing, and "tile" is a heightfield piece and the game's grass tile.

## Consequences

- The `chunk/` kind, the `chunks` field, the World's `loaded` and the
  chunk Manifest's tile are Vocabulary changes. Every game rebuilds.
- The host keeps a World's node list and its whole heightfield on the CPU
  from the World's Load.
- The game's pipeline exports one World and one heightfield instead of
  cut pieces. An object that crosses a square's edge loads with the
  square of its origin.
- What a Draw shows while its chunk loads belongs to the Load contract
  decision.
