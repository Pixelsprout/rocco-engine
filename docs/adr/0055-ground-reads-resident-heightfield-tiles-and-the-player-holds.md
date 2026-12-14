# 0055: Ground reads resident Heightfield tiles, and the player holds at a pending one

Status: accepted, 2026-12-14. Grilled for the world streaming map
(itk34yyv). Builds on: ADR 0046, ADR 0051, ADR 0052, ADR 0054.

## Context

Same-step collision is pure Roc (ADR 0046). A game builds a Ground from a
heightfield grid that it gets in `loaded` (ADR 0051). ADR 0052 cuts a
World's heightfield into one Heightfield tile per Chunk and gives each
tile in its chunk's Manifest. So the game holds only the tiles of the
loaded chunks, about 27 at once.

`Ground.heights` misses past its grid. The controller asks the Ground at
the foot. The unicorn game also asks it far from the player: it sets jars,
sparkles and a toy on the terrain at init, and checks for safe ground
1.5 m around the foot.

A Load completes Frames after it is sent (ADR 0054), so the tile under
the player can be missing at spawn, or if the player outruns the loader.

## Decision

- `packages/collide` gets `Ground.tiles`, which takes the chunk size, the
  grid origin and a Dict from (column, row) to a grid. A query finds its
  square by floor division, reads that one tile and blends bilinearly as
  `Ground.heights` does. It never reads a neighbouring tile. A point on a
  shared edge reads either tile, and both give the same height.
- A Heightfield tile is resident exactly while its chunk's Pack is loaded.
  There is no separate collision radius and no tile-only asset. The game
  converts a tile to metres once, in `loaded`, and drops it in the step
  that unloads its chunk.
- The Model holds the tiles as data. The step builds the Ground closure
  from them each step. Game wrappers, such as a cave floor, wrap it.
- The World's `loaded` grid marks the squares that have a tile.
  `Ground.tiles` gives `covers(x, z)`, which is false for a square that
  has a tile that is not resident. The Ground answers Miss there.
- The player holds at a pending tile. If the next foot lies in a square
  that `covers` rejects, the game keeps the old foot, as at a wall. At
  spawn, the game skips the controller until the tile under the spawn
  arrives. A square with no tile is never held, and the Ground there is
  whatever the game combines, such as `Ground.flat` for a sea.
- The game builds Solids once for the whole World, from the tree in the
  World's `loaded`, not chunk by chunk.
- A placed object far from the player takes its height from its pose in
  the World tree. A game asks the Ground only where `covers` is true.

## Considered options

- Fold one `Ground.heights` for each tile with `Ground.highest`. Rejected:
  about 27 closure calls for each query, and a safe-ground check makes 9
  queries.
- Ghost samples, or reads of the next tile near an edge. Rejected: the
  shared edge samples already make a query inside a square read one tile.
- A collision radius wider than the load radius, through a tile-only
  asset loaded first. Rejected: the ring of about 244 m always holds the
  player's square and its 8 neighbours, and the policy loads the nearest
  chunk first.
- Fall on Miss. Rejected: the player drops through the world.
- Stretch the nearest edge height into a plane. Rejected: the player runs
  over a hole where no terrain mesh draws.
- A third Surface variant for a missing tile. Rejected: every Ground in
  every game would change.
- Solids by chunk. Rejected: a whole World has a few thousand boxes, and
  one build costs less than a rebuild each time a chunk moves.
- Heights for far objects from the terrain at init. Rejected: the tiles
  are not resident, and the export already knows each object's height.

## Consequences

- The hold makes an outrun safe but visible: the player stops. The
  streaming policy must keep it from happening.
- The World's `loaded` grid gains a tile mark for each square. This is a
  Vocabulary change on top of ADR 0052.
- The unicorn game's jars, sparkles and toy move from terrain queries at
  init to heights in the World tree.
- The game holds about 66 KB for each resident tile, about 1.8 MB for 27.
