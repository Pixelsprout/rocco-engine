# 0058: An LOD set is a Pack asset the host picks a tier from

Status: accepted, 2026-12-15. Grilled for the Forest at distance map
(xh811y3s), ticket oyc6wc8n. Builds on: ADR 0003, ADR 0043, ADR 0044,
ADR 0045, ADR 0052.
Amended by: ADR 0064 (a shadow cascade picks its own tier), for the tier
that the Shadow pass draws.

## Context

A Draw names one mesh by its Mesh id, and the host frustum-culls each Draw
once per Frame. A game cannot ask for a cheaper mesh far away or for a
cull by distance. The village submits all 22,000 field plants, and the
grass shader fades the far ones.

The Forest at distance map wants trees to about 1.5 km. Its residency
hypothesis: the full and reduced meshes load per Chunk, and the impostor
and far proxy stay resident for the whole World. So the name that a Draw
holds must stay valid while its full mesh is not loaded.

ADR 0044 sends import settings to a sidecar file and keeps per-draw
choices in the Vocabulary. A mesh id is a slot and a generation in the
host's mesh table.

## Decision

- An **LOD set** is a Pack asset of kind `lod`, in
  `assets/lods/<stem>.json`, such as `lod/trees/oak`. It lists its LOD
  tiers from finest to coarsest:

  ```json
  { "tiers": [
    { "mesh": "mesh/trees/oak",     "until": 40 },
    { "mesh": "mesh/trees/oak_low", "until": 150 },
    { "impostor": {},               "until": 600 },
    { "mesh": "mesh/trees/oak_far", "until": 1500 }
  ] }
  ```

  A tier is a mesh name or the generated impostor. The `impostor` object
  holds bake options later. The last `until` is the cull distance, so a
  set of one mesh tier is a mesh with a cull distance.
- An LOD set takes a slot in the mesh table, so its id shares the Mesh id
  space. `Draw.mesh` takes a mesh id or an LOD set id. The Vocabulary gets
  no new field.
- A Load of an LOD set loads the set and its impostor, not its mesh tiers.
  Each mesh tier loads under its own name, in whichever Pack the game
  chooses. This differs from a Prefab, whose Load loads its closure,
  because the closure would make every full mesh resident.
- Each Frame, in the per-Draw loop that frustum-culls, the host picks the
  tier from the distance between the Camera position and the centre of
  the Draw's world-space box. It divides that distance by the Draw's
  largest scale axis and multiplies it by `tan(fov / 2) / tan(30°)`.
  Distances in a set are metres at scale 1 and a 60° vertical field of view.
- The pick is a pure function of that distance, with no hysteresis and no
  memory per Draw. The fade between tiers hides the switch.
- If the picked tier is not loaded, the host draws the closest loaded
  tier, coarser before finer. If no tier is loaded, the Draw draws
  nothing, with no log. Past the last `until`, the Draw draws nothing.
- The Shadow pass draws the tier that the Camera distance picks.
- `tint`, `glow`, `material`, `casts_shadow` and `shader_values` apply to
  every tier. A slot assignment that names a slot a tier lacks does nothing
  on that tier, with no log. A skinned mesh is not a valid tier: the host
  logs once and skips it.
- A set is invalid if an `until` is not larger than the one before it, if
  an `impostor` has no mesh tier before it, or if a tier names an `lod/`
  asset. An invalid set logs once and gets id 0, as in ADR 0003. A tier
  that names a missing mesh logs once and is a tier that never loads.
- The render diagnostics count the Draws per tier and the Draws culled by
  distance.

## Considered options

- A sidecar file beside the full mesh. Rejected: the Draw would hold the
  full mesh's id, which a Load gives only with the full mesh, and the full
  mesh is not resident far away.
- A tier table or a `max_distance` on a Draw or a Group. Rejected: every
  Draw would repeat what one asset says once. A per-Draw override waits
  until a game asks for it.
- Hysteresis on the switch distance. Rejected: it needs memory per Draw,
  Draw ids are optional (ADR 0045), and a Bridge step would depend on
  earlier steps.
- An LOD set in its own id table, or a tag bit in the id. Rejected: the
  ids could collide with mesh ids, and a tag bit halves the slot and
  generation room.
- A screen-size term from the mesh bounds alone. Rejected for now: the
  scale and field-of-view terms cover painted scale variation and zoom
  at no cost.

## Consequences

- The village grass keeps its shader fade. It can move to an LOD set when
  a measure shows the gain.
- Which tier each shadow cascade draws, and the fade between tiers, are
  open on the Forest at distance map.
