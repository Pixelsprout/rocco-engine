# 0077: A Mod asks the app to open a Prefab, and the app swaps the Packs

Status: accepted, 2026-12-30. For mt4f9kxd. Builds on
[ADR 0065](0065-apps-and-mods-share-a-programming-model.md),
[ADR 0066](0066-mods-preserve-unique-ownership-of-shared-application-state.md),
[ADR 0070](0070-the-shell-owns-one-ui-theme-and-passes-it-to-every-mod.md) and
[ADR 0075](0075-the-shell-records-old-values-for-undo.md).

## Context

An author must be able to see what a project has and open one Prefab after
another. The Pane for it is a Mod, so a project's own Shell can use it. A Mod does
not know about Packs, the unsaved question or the recent projects. Those belong to
the app.

## Decision

- `editor/Assets.roc` is a Mod like the Tree and Properties. The Shell gives it a
  list of assets. Each one has a name, a state and the Prefabs that use it.
- The Mod asks with the Command `OpenPrefab(name)`. The Shell's `apply` changes
  nothing for it and records no undo. The app reads it and decides.
- The app makes the list from `Config.assets` and the loaded Manifests, and leaves
  out its own icons and shader. It loads nothing to make the list. So it knows
  the users and the missing names only for the open Prefab and those it nests.
- Another Prefab replaces the whole session: the Shell, the selection and the undo
  history. The camera shows all of the new Prefab. What belongs to the person and
  not to the Prefab stays: the Edit mode, the axes, the grid, the UI theme, the
  sizes of the Panes and the filter.
- With unsaved edits, the app asks the question of the launcher first. A failed
  save keeps the Prefab open.
- Each open Prefab has a Pack with a new name. The old Pack goes in the step after
  the new one is loaded. Until then the Scene pane says which Prefab loads.
- An open source stays a look without edits inside the open Prefab. The
  Assets Pane opens the same Prefab for editing.

## Considered options

- Let the Mod send Load and Unload. Rejected: each Shell would lose the choice of
  what to do with unsaved edits.
- Keep one Shell for each Prefab that was open, with its undo. Rejected: two
  Prefabs could then have unsaved edits, and one save writes one Prefab. The
  Packs would also stay in memory.
- Load every Prefab at the start to know all the users. Rejected: the village
  takes up to a minute to load, and the list needs names only.
- Unload the old Pack first. Rejected: two Prefabs of one project share meshes,
  and the host would drop them and read them again.

## Consequences

- Both Packs are in memory for the time of a load.
- An undo cannot go back past the opening of a Prefab.
- `Config.assets` is fixed at the start and the host does not try a failed asset
  again. A new file or a corrected one needs a new start of the Editor.
