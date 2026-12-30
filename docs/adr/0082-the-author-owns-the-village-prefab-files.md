# 0082: The author owns the village Prefab files

Status: accepted, 2026-12-30. Grilled for ahwfdp1z. Built for qfyfcduo.
Replaces the rules for `prepare.py` in
[ADR 0067](0067-the-host-saves-group-placements-into-the-prefab-source.md).

## Context

`prepare.py` writes the village Prefabs from a Godot scene. It keeps the names
and placements of Groups, stops on a Group that the scene does not have, drops
any other added node and brings back a deleted one. So an author cannot add or
delete anything. The scene is a fixed download that never changes.

## Decision

- The Prefab files in `examples/village/assets/prefabs/` belong to the author.
- `prepare.py` writes a Prefab file only if it is missing, or for all of them
  with `--reset-prefabs`. A reset loses every edit, and the flag's help says so.
- `prefab_ids` in `source/manifest.json` holds the id of each generated node. A
  reset takes the ids from there, not from the old files, so Paths stay the same
  also if an author deleted or renamed a node.
- `validate.py` does not compare the Prefabs with generated digests any more.
  It checks only that each Draw names a prepared mesh.
- The move of HouseA's lanterns and ivy into its Group (vcgkk7rc) goes first,
  while `prepare.py` can still make it.

## Considered options

- Merge the scene with the file on each run. Rejected: the script would need to
  remember each deleted node, for a source that does not change.
- Keep the edits in a second file. Rejected: ADR 0067 already gives the Prefab
  file to the author, and a build would need one more step.

## Consequences

- A new rule in `prepare.py` does not reach the Prefabs that exist. A person
  makes that change in the Editor or by hand.
- The `mesh_info` Markers in `village.json` come from the meshes. If a mesh
  changes, a person must update its Marker.
