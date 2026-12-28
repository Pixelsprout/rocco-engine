# 0066: Mods preserve unique ownership of shared application state

Status: proposed, 2026-12-28. Builds on [ADR 0065](0065-apps-and-mods-share-a-programming-model.md).

## Context

ADR 0065 gives every Mod the same snapshot on a Fixed step. If Tree
selects HouseB while Properties moves HouseA, both must still see HouseA
as selected. How long does the snapshot need to live?

The host hands its one reference to the boxed Model to `step`. It keeps
Scenes for interpolation. Even with a single owner of the box, two fields
inside it can share the same list. If a Mod keeps the old list of Groups
for its next step, updating one position can cost a copy of the whole list.

## Decision

Compile the parent and its Mods together as one Roc app. Each Mod's
private Model is part of the app's Model. The parent owns shared state.
**Finish the shared reads before applying the writes.**

1. Give every Mod the same Context, including idle Mods. A Mod keeps
   its own state, such as expanded Paths or grid spacing. It lets go of
   the Context when it returns.
2. Collect Commands as data. For example, Properties returns
   `SetPosition(house_a_path, pos)`. The Path and position can outlive
   the read without keeping the list of Groups alive. A closure over
   the open Prefab would keep that list alive.
3. Apply Commands in the declared order, passing each result to the
   next update. The Shell can select HouseB first and still resolve
   HouseA's full Path against the current Prefab for the position edit.
   It passes the current list to `List.set` and keeps the returned list.
4. Build the view from the updated Context. The Shell can use the
   Group list to draw the preview. Avoid caching a preview or returning
   a Scene that keeps the editable list alive across the next write.

The reference count of the allocation being updated can rise during
the reads. What matters for an in-place update is that it has returned
to one by the write. This gives Roc the opportunity to reuse storage.
Correctness must hold even when Roc copies.

## Accessors

A lens pairs a getter with a setter that takes the containing value
and returns the updated value. For example, compose a lens for a
Group's local position with one for its x coordinate. Pass the current
Group to the accessor on each use. Capturing the old Model in the
accessor would keep it alive.

For a valid field, writing back what was read leaves the document
unchanged, reading after a write gives the written value, and the last
of two writes wins. Resolving a Path can also fail. If HouseA is gone,
leave the document unchanged. Never redirect the edit to HouseB.

These laws describe the result. Check storage reuse separately. This
decision requires no common lens package or new type at the Seam.

## Evidence and consequences

A Headless run on Linux x86-64 with Roc 0.1.0 used 1,024 Groups. After
one selection step, each of four steps selected the next Group and
edited the previous one. The host logged allocation and reallocation
requests of at least 60,000 bytes during `step`.

| Group list allocations per edit | `--opt=dev` | `--opt=speed` |
|---|---:|---:|
| Only the Shell kept the list | 0 | 0 |
| The Model also kept the previous preview's list | 1 | 1 |

Each list allocation requested 90,128 bytes. Smaller allocations still
occurred. These counts describe that build and fixture.

When changing a frequently used accessor or the Mod composition, repeat
the comparison with the same inputs and verify the edits in both runs.
If a feature needs history, make the cost explicit. Keeping a Path and
the old field value may suffice in place of a whole Prefab snapshot.
