# 0063: A Scatter draws from a persistent buffer, by group, outside the per-Draw path

Status: accepted, 2026-12-16. Grilled for the Forest at distance map
(xh811y3s), ticket odnt82oq. Builds on: ADR 0052, ADR 0053, ADR 0058,
ADR 0059, ADR 0060, ADR 0061, ADR 0062.
Amended by: ADR 0064 (a shadow cascade picks its own tier), for the
instances the Shadow passes draw.

## Context

The measure ticket (x189an2m) put 100,000 plain Draws at about 71 ms of
host CPU per Frame on the M5. Each Draw adds a `Placed` entry, 304 B of
`draw_params` and a Blend sort entry in the 64 MB Frame arena, and uniform
room in a buffer sized per Draw. The instanced passes walk `Placed` once
per pipeline, per cascade and for the colour pass.

Every instance buffer today is `write_transient` and refilled each Frame.
The instance layout is `Surface_Instance`: model, normal and tint, 116 B.
The vendored sokol has compute passes, storage buffers and a base
instance on all four backends (Metal, GL core, D3D11, WGPU), but no
indirect draws.

Scatter points are static: they never move, and the points of one square
share their species meshes (ADR 0059).

## Decision

- **Out of `Placed`.** A Scatter node adds no `Placed` entry, no
  `draw_params` and no uniform slot per point. `capacity.draws` does not
  count points.
- **Scatter groups.** The host keeps, per Scatter, one group per square
  and per mesh, with a world-space box. Inside a World the squares are the
  World's squares. Outside a World the host splits the points into a fixed
  128 m grid of cells.
- **Persistent buffer.** At the Scatter's Load the host writes one
  immutable buffer of `Surface_Instance` for all points, sorted by square
  and then by mesh, so each group is one contiguous range. It writes the
  buffer in upload units (ADR 0053) with `write_unsealed` and then seals
  it. The Load is not done until the buffer is sealed. 100,000 points take
  11.6 MB. Existing pipelines and Surface shaders draw it unchanged.
- **Baked fields.** The node's Pose, `tint` and `glow` are baked into the
  buffer, with no interpolation. A Change to them rebuilds the buffer, and
  the old buffer draws until the new one is sealed. `material`,
  `casts_shadow` and `shader_values` go in the batch, not the buffer.
- **Tier pick.** Each Frame, for each group that the Camera or a cascade
  sees, the host takes the group's scaled-distance range (ADR 0058): the
  nearest box distance over the largest point scale, to the farthest box
  distance over the smallest point scale. If the range sits inside one
  tier and touches no fade band (ADR 0061), the whole group draws that
  tier from its persistent range. Otherwise the host picks per point,
  frustum-culls each point by its sphere, and writes the point's instance
  to a per-Frame transient buffer, grouped by tier and weight level.
- **One transient buffer.** The host writes the per-point instances once
  per Frame, after the Main pass begins. On Metal the first pass waits
  for the GPU to release the oldest frame. An earlier write can replace
  instances that the GPU still reads. Scene_Depth reuses the Main buffer.
  Shadow passes use the persistent buffer (ADR 0064).
- **Scatter batches.** After the pick the host builds one list of
  batches: tier mesh or impostor, pipeline, weight level, buffer, offset,
  count and box. Each instanced pass walks it after its `Placed` walk. The
  colour and Scene_Depth passes take the batches the Camera sees. Each
  cascade takes the batches whose box it covers. Selection skips Scatter
  points. A batch takes one uniform slot per pass.
- **Blend parts.** A Blend part of a tier mesh that a Scatter places draws
  nothing. The host logs once.
- **Far ground.** Each Far ground piece (ADR 0062) gets an immutable
  vertex and index buffer at the World's Load. The host skips a piece
  whose Chunk is resident, frustum-culls the rest by box, and draws them
  in the colour and Scene_Depth passes only.
- **Frame stats.** The host counts, per Frame: Scatter points per tier,
  points in a fade band, points culled by distance and by frustum, groups
  drawn whole and groups picked per point, bytes of Scatter upload and Far
  ground pieces drawn. The counts go to the Spans CSV as columns and to a
  Bridge op `stats`. Roc does not see them. They are the render
  diagnostics that ADR 0058 and ADR 0061 ask for.

## Considered options

- A compact 20 B `[x, y, z, yaw, scale]` instance layout. Rejected: it
  needs new vertex-fetch Prelude variants, a Shader contract break, to
  save memory that 11.6 MB does not yet need.
- Rebuilding every point's instance each Frame. Rejected: 11.6 MB of
  upload and 100,000 instance writes per Frame.
- A compute pass that culls and picks into a storage buffer. Rejected:
  with no indirect draws the CPU cannot learn the counts without a
  readback, so every tier would draw every point and reject the wrong
  ones in the vertex shader.
- A pick per group only. Rejected: point scales of 0.8 to 1.2 make a
  ring about 240 m thick around a 600 m switch, so many groups straddle a
  tier.
- A pick per point everywhere. Rejected: it writes every visible point to
  the transient buffer each Frame. Most far groups sit inside one tier.
- Cells smaller than a square. Rejected for now: the per-point path
  already culls by point, and scale variation, not cell size, decides
  how many groups straddle.
- One sort entry per Scatter point for Blend parts, or instanced Blend
  with no sort. Rejected: the first brings back the per-point cost, and
  trees use Mask. Add one when a game asks.

## Consequences

- In a straddling group, each visible point costs a pick, a sphere test
  and one 116 B write per Frame. The bench ticket measures how many.
- A Scatter is static scenery. A moving Scatter waits until a game asks.
- The Bridge gets its first render counters. The Spans CSV gains columns.
- The web draws a Scatter the same way. Its `stats` op gives the same
  counts, but a web build has no Spans, so it gives no timings and has no
  gate (ticket ez4faelt).
- The spec's gate: on the M5 and the i7-9700F, a 2 km World of 100,000
  points of 4 LOD-set species on a fixed fly path, with release builds,
  Lockstep and Spans, gives a p95 at or below 4 ms for Interpolation plus
  Render_Submit, and a p95 Frame at or below 16.7 ms.
