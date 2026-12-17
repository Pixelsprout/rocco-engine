# 0062: A World's Far ground is built by the host from its heightfield

Status: accepted, 2026-12-16. Grilled for the Forest at distance map
(xh811y3s), ticket ml4gwiet. Builds on: ADR 0050, ADR 0051, ADR 0052,
ADR 0055, ADR 0056, ADR 0059.

## Context

The forest example shows trees to about 1.5 km in a 2 km x 2 km World.
The load radius stays near 250 m, because mesh slots and `max_chunks`
bound it (ADR 0056). Inside that radius lie about 5% of the trees, so
nearly the whole visible forest lies past it.

Scatter points draw in any Chunk, and the impostor is the last tree tier
out to about 1.5 km (ADR 0059, ADR 0060). The ground under them has no
such path. The engine has no terrain renderer. A game draws its ground
with its own meshes, which draw only while their Chunk is loaded (ADR
0052). The unicorn game exports 64 m terrain meshes from Blender.

The host already keeps a World's whole heightfield on the CPU from the
World's Load (ADR 0052).

## Decision

- A World file may give a top-level field:

  ```json
  "far_ground": { "cell": 8, "image": "image/forest_ground", "tint": [0.3, 0.4, 0.2], "roughness": 0.9 }
  ```

  A World without the field has no Far ground.
- The host builds the **Far ground** from the World's heightfield at the
  World's Load. It takes every sample at `cell` metres, 8 by default.
  `cell` must be a whole multiple of the heightfield's `cell` and must
  divide the chunk size. Otherwise the host logs once and builds no Far
  ground.
- The Far ground has one piece per square that has a heightfield tile.
  A piece draws only while its Chunk is not loaded, which includes while
  the Chunk loads. Each piece hangs a 4 m skirt down its edges, so no
  crack shows where it meets the game's own ground. The host frustum-culls
  each piece by its box.
- The host takes the normals from the heightfield and lights the Far
  ground with `rocco_lighting`, fog included. `image` is optional. The
  ground samples it by world x and z over the heightfield's area, and
  `tint` multiplies it. Without `image`, the ground is the flat `tint`.
  The Far ground takes no Surface shader and no material beyond
  `roughness`. A forest tint is paint in the Image.
- The World's Load holds the Far ground and its Image until the World
  unloads. This amends ADR 0052: a World's Load still loads none of its
  nodes' assets, but it loads the assets of its Far ground.
- The Far ground is internal to the host and takes no mesh slot. Its
  Image takes one image slot.
- The Far ground casts no shadow, has no Collider and does not show in
  Queries or in selection. The hold of ADR 0055 stays the only rule at the
  edge of the loaded area. It draws the same way on the web.
- This amends ADR 0056's guide rule. A game with no far layer sets its
  load radius to its fog end. A game with a far layer, a Far ground or
  Scatter points past the load radius, sets its fog end at its last tree
  tier's `until` or a little past it.

## Considered options

- A merged mesh per Chunk that the author exports (HLOD). Rejected: 256
  more mesh assets press on the mesh Capacity, and each tree change needs
  a new export. The impostor tier already reaches 1.5 km.
- A forest tint on the ground and no trees far out. Rejected as the only
  far form. A tint is still possible as paint in the Far ground's Image.
- One ground mesh for the whole World that the author exports. Rejected:
  a second copy of the terrain that can drift from the heightfield.
- One Far ground mesh for the whole World, always drawn and set a little
  lower. Rejected: the straight lines between coarse samples lie above the
  true heights in valleys and poke through the near ground, and it
  overdraws the whole near area.
- The Far ground and its Image in the base Pack. Rejected: the World file
  would name an Image that its own Load does not hold.

## Consequences

- The `far_ground` field is a Prefab file change, not a Vocabulary
  change. No game rebuilds for it.
- A 2 km World at 8 m costs about 2 MiB for the Far ground and about
  5 MiB for a 1024² Image with mips. With five species of impostors at
  1024 (ADR 0060), the resident far layer is about 62 MiB of GPU memory.
- The web fetch at start adds one PNG. The impostors are baked at load,
  not fetched.
- "Far proxy" is no longer an LOD tier. A tree's tiers end at the
  impostor.
- A full terrain LOD system stays out of scope. The Far ground has one
  resolution.

## Evidence

[The Image load check](../evidence/far-ground-review-2026-12-17.md) covers synchronous Loads, queued Loads, browser fetches and shared Image lifetime.
