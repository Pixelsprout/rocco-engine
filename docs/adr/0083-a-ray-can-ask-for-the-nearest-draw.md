# 0083: A ray can ask for the nearest Draw

Status: accepted, 2026-12-30. For tv1jmnbw. Builds on
[ADR 0005](0005-queries-ask-the-engine.md) and
[ADR 0043](0043-a-prefab-is-a-pack-asset-the-host-expands.md).

## Context

A Raycast hits only Colliders, and most scenery has none. So the Editor cannot
know which node is under the pointer, or where an asset would land. The host has
the meshes, but it deletes the vertices when the GPU has them. The village has
23,000 Draws from 98 meshes, and 704 MB of mesh files that are mostly textures.

## Decision

**The Query** is `DrawRay`, with the values of a Raycast: owner, slot, origin,
dir, max_distance and exclude. The answer is a RayHit in
`QueryResults.draw_rays`: the draw id, the point, the normal and the distance. It
arrives one step later, as every answer does. A Draw of a placed Prefab gives the
id of `Prefab.node_id`, because the search reads the expanded nodes. The ray skips
the Draw with the owner's id. Id 0 is no id, so it matches no owner.

**A ray hits what the Scene shows.** Each case follows from that rule, except the
ones that would cost the texture or hide what the person wants to reach:

| Case | What the ray does |
| --- | --- |
| A skinned Draw | It hits the triangles in the Pose and at the Clip time of the Draw, with Grounding. |
| A back face | It goes through a back face that the renderer culls, with the material changes of the Draw. The normal always points against the ray. |
| A LOD set | It tests the nearest mesh tier at every distance. Past the last tier, as the Camera sees it, the Draw is not there. |
| An unknown mesh id | It hits the Fallback mesh, which is what draws. |
| A cut-out or a Blend texture | It hits the whole triangle. The host does not keep the pixels. |
| A Surface that moves vertices | It hits the mesh as it is in the file. |
| A Scatter | It goes through. A Scatter is thousands of plants with one id, and it would hide the ground from every click and every dropped asset. |
| The far ground of a World | It goes through, because that is not a Draw. |

**The search** has three stages. A sphere around the origin of each Draw needs no
matrix and rejects most Draws. The box of the mesh comes next. Then the triangles
of the Draws that are left, nearest box first, until the next box starts past the
hit. The host takes the ray into the space of each Group, and not each Draw into
the world.

**The triangles** are the positions, the indices and, for a skinned mesh, the
weights. A mesh has none until a DrawRay reaches its box. The host then reads the
mesh file again, without its textures, and keeps the triangles until the mesh
unloads. After the first DrawRay of a run, each Load keeps the triangles of its
meshes, so that no file is read twice. A game that sends no DrawRay keeps no
triangle and reads no file.

If the file is gone, changed after the Load, or was never on disk, as in a web
build, the ray tests the box of that mesh. The host logs the name once.

## Cost

On an Apple M5 with the release host, in the full village, while other
builds used every core:

- One ray took 0.16 ms on average and 0.31 ms at most, over 600 rays from two
  places in all directions, each the best of five.
- One ray in each step took a median of 0.48 ms over 1,500 steps, with the step
  and the frame in between.
- A debug host takes about 3 ms.
- The first ray that reaches a mesh also reads its file: 1 to 3 ms for each mesh.
- The triangles of all 98 meshes take 3.2 MB. The 9 meshes that five views reached
  take 0.35 MB.

Most of the time goes to the 23,000 sphere tests. It grows with the Draws in the
Scene, and not with the triangles.

## Considered options

- A field of the Launch that keeps every triangle from the start. Rejected: each
  game would have to know about it, and a Query without it could not answer.
- Keep the triangles always. Rejected: every game would pay for a Query that few
  games send.
- Draw the ids into a texture and read back one pixel. Rejected: a Headless run has
  no GPU, the answer comes some frames later, and it gives no answer for a ray that
  is not from the Camera.
- A bounding volume tree over the triangles or the Draws. Rejected for now: the
  search is fast enough without one, and the Draws can change in every step.
- A mode of Raycast. Rejected: an existing game would get other answers from a
  Query that it already sends, and one owner could not ask both in one slot.

## Consequences

- `QueryResults` has a new list. A test that starts from `QueryResults.empty` does
  not change.
- `BRIDGE_PROTOCOL` goes up, because `results` in a reply has `draw_rays`.
- A click on a leaf card selects the tree even where the card is clear.
- A click cannot select a Scatter. The Tree of the Editor can.
- `exclude` lists Draw ids. To skip a whole placed Prefab, a game lists the ids of
  its Draws.
