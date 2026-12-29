# 0069: A Launch can name a second assets folder

Status: accepted, 2026-12-29. For rv1ptg0j. Builds on
[ADR 0007](0007-launch-runs-before-the-window-opens.md),
[ADR 0042](0042-the-editor-is-a-rocco-app-that-watches-over-the-bridge.md) and
[ADR 0067](0067-the-host-saves-group-placements-into-the-prefab-source.md).

## Context

The Editor draws with its own icons and outline shader, and it opens the
Prefabs and meshes of a project. The host read one assets folder, so
`examples/editor/assets` joined the two with symbolic links to the village.
A checkout on Windows can have no such links, and each other project needed
a change to that folder. A save must reach the project's own Prefab file.

## Decision

- `Launch.assets` names a second assets folder. `""` is none, and that is
  the default. A relative path starts at the working directory.
- The host lists it after `launch`, so `Config.assets` in `init` holds the
  names of both folders. `launch` still gets the names of the first one.
- One name is one asset. If both folders hold a name, the host uses the
  app's own file and logs the other one.
- Every read of an asset, and `SavePrefab`, uses the folder that holds the
  name. A save of a project's Prefab writes to the project.
- A folder that does not exist has no names. The app sees that in
  `Config.assets` and can tell the person.
- The Editor app is in `editor/app/`, beside the package in `editor/` that a
  project's own Shell imports. The package names no platform type.
- The Editor takes the project folder and the Prefab as Args and returns
  `<project>/assets` in its Launch.

## Considered options

- Make a run folder at build time, with copies or links. Rejected: a save
  into a copy does not reach the source, and links do not work everywhere.
- Point `ROCCO_ASSETS` at the project and put the Editor's files there.
  Rejected: it adds the Editor's files to each project.
- A list of folders in `ROCCO_ASSETS`. Rejected: the person then sets a
  variable and an Arg for one project, and the separator differs by OS.
- A list of folders in the Launch. Deferred until an app needs a third.

## Consequences

- This is a Vocabulary change, so each game builds again. A game that starts
  from `Launch.default` needs no edit.
- `launch` and `init` no longer always get the same `assets`.
- Shader hot reload watches only the app's own folder. After a rebuild of a
  project's shaders, start the Editor again.
- A web page packs one assets folder, so a second one has no names there.
