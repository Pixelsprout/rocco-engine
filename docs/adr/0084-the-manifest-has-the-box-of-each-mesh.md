# 0084: The Manifest has the box of each mesh

Status: accepted, 2026-12-30. For 2snda7tp. Builds on
[ADR 0043](0043-a-prefab-is-a-pack-asset-the-host-expands.md).

## Context

The Handles of the Editor sit at the middle of what a node draws, and F frames the
same thing. The Editor knew only the place of each Draw and its Colliders. A
house has its walls at the corners and its roof far above its Collider, so both gave a
wrong middle. The host computes a box for each mesh at the Load, for culling and for
rays.

## Decision

**A Manifest entry has `bounds`**, the lowest and the highest corner in the mesh's own
space. The host copies the box that it already has.

- A skinned mesh gives the box that the host culls with. It is larger than the bind pose
  on each side, because a Clip can reach past that.
- An LOD set gives the box of its nearest mesh, as a DrawRay tests that one.
- Every other kind, and a mesh that did not load, has 0 for both corners. The Editor uses
  the Fallback cube for a mesh with id 0, because that is what the Scene shows.

**The Editor does the rest in Roc.** It puts the box of each Draw under a node in the
axes of that node, and takes the box around them all. `Nodes.facts` keeps the middle and
the size with the selection, so a step with no edit does no work. A node that draws
nothing uses its first box Collider, and else its own place.

**The Pose of a nested node follows the host's rule.** The Editor multiplied the scales
of a parent and a child axis by axis. That is wrong for a turned child in a parent with an
uneven scale, which a Scale Handle can now make. `Nodes.within` stretches each axis of
the child as `compose` in platform/Prefab.roc does.

## Considered options

- A Query for the box of a node. Rejected: the answer comes one step later, and the box of
  a mesh never changes after the Load.
- The box of a whole Prefab in its Manifest entry. Rejected: the Editor changes the
  nodes of the open Prefab, so it would need the boxes of the meshes too.
- Rays from many sides to find the box. Rejected: it takes many steps and still misses
  thin parts.
- The Editor reads the mesh files. Rejected: it would repeat the loader of the host.

## Consequences

- Each Manifest entry is 24 bytes larger. A game that writes a Manifest entry by hand, as
  in a test, must add the field.
- `BRIDGE_PROTOCOL` goes to 24. No request and no reply changed. The number lets a tool
  tell a host with the new Manifest from an old one.
- A Scatter and a Surface that moves vertices are not in the box.
