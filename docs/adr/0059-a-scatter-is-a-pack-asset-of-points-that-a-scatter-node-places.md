# 0059: A scatter is a Pack asset of points that a Scatter node places

Status: accepted, 2026-12-15. Grilled for the Forest at distance map
(xh811y3s), ticket kie8lxv1. Builds on: ADR 0003, ADR 0043, ADR 0044,
ADR 0046, ADR 0051, ADR 0052, ADR 0053, ADR 0058.

## Context

The forest example wants about 100,000 painted trees of 3 to 5 species in
a 2 km World. The measure ticket (x189an2m) placed them as plain Draws in a
World on the M5. They cost about 71 ms of host CPU per Frame against a
16.7 ms budget, mostly in the walk over every placed Draw in each of 20
passes. The 15.5 MB World JSON took 200 to 256 ms to parse, the expansion
rebuild walks every World node, and 100,000 root Draws overflow the 64 MB
Frame arena.

The game needs the trunk positions near the player for same-step
collision (ADR 0046), and it gets bulk data only in `loaded` (ADR 0051).

## Decision

- A **Scatter** is a Pack asset of kind `scatter`, in
  `assets/scatters/<stem>.json`, such as `scatter/forest`:

  ```json
  { "meshes": [
    { "mesh": "lod/trees/oak",  "points": [[x, y, z, yaw, scale], ...] },
    { "mesh": "lod/trees/pine", "points": [...] }
  ] }
  ```

  Each `mesh` names a mesh or an LOD set (they share the Mesh id space,
  ADR 0058). A **Scatter point** is a position, a yaw in radians about +y,
  and one uniform scale. `y` comes from the source; the host does not snap
  points to a heightfield. A Load of a scatter loads the meshes and LOD
  sets it names. Per ADR 0058 that does not load an LOD set's mesh tiers.
- A Scatter is also a new leaf Node in the Vocabulary and in Prefab files.
  It names a scatter id and has a Pose. Its `tint`, `glow`, `material`,
  `casts_shadow` and `shader_values` apply to every point and every tier.
  A point has no tint or material of its own.
- A game loads its scatters, the LOD sets and their mesh tiers in its base
  Pack, as it loads other shared assets (ADR 0052). All points stay
  resident while a Pack holds the scatter. This is a guide rule, not an
  engine check.
- In a World, a Scatter node belongs to no square, like a Group. The host
  assigns each point to the square that holds its world-space origin, and
  it keeps per-square point lists grouped by mesh.
- The points of a Scatter node draw whether their Chunk is loaded or not.
  This is an exception to ADR 0052, whose other nodes draw only in a loaded
  Chunk. The LOD tier fallback of ADR 0058 decides what shows.
- A chunk Manifest carries the points of its square, in world space:
  `{ scatter, meshes : List { mesh, points : List { x, y, z, yaw, scale } } }`.
  The scatter's own Manifest entry carries no points. A platform module,
  `Scatter.roc`, finds a square's points in a Manifest. The game keeps
  each mesh's trunk radius in its own code.
- A Change can hide or replace the whole Scatter node, not one point.

## Considered options

- Plain Draws in the World. Rejected by the measure: per-Draw cost, parse
  time and the Frame arena.
- A density Image and a Seed that the host expands at load. Rejected: Roc
  needs the exact points for collision, so the host and Roc would have to
  agree bit for bit, or the host would send a list back anyway. A
  generator that writes the list can be a game-level script.
- A World field that names scatter files, as a World names its
  heightfield. Rejected: a Node also serves a plain Prefab or the game's
  own `view`, such as the village field plants.
- A full rotation and a 3-axis scale per point. Rejected: hemi-octahedral
  impostors assume an upright object, and the LOD distance of ADR 0058 is
  exact only for a uniform scale.
- glTF with `EXT_mesh_gpu_instancing`. Rejected: it names glTF meshes, not
  LOD sets, and it carries the meshes too.
- A data PNG or a raw binary file. Rejected: the Editor cannot show them,
  and the host has no raw reader (ADR 0051). A release Bake may pack the
  JSON to binary later (ADR 0044).
- Species meshes loaded per Chunk. Rejected: with 3 to 5 species over the
  whole World, every nearby Chunk holds every species.
- All points in the scatter's own Manifest entry. Rejected: 100,000 points
  would cross the seam in the base `loaded` for no use.

## Consequences

- The `scatter` kind, the Scatter node and the chunk Manifest's points are
  Vocabulary changes. Every game rebuilds.
- A scatter outside a World gives the game no points. Add this when a game
  asks.
- How the host draws a scatter within the Frame budget is open on the
  Forest at distance map.
