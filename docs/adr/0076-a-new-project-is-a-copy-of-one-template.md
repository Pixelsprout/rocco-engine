# 0076: A new project is a copy of one Template

Status: accepted, 2026-12-30. For i2uu7hwv. Builds on
[ADR 0067](0067-the-host-saves-group-placements-into-the-prefab-source.md) and
[ADR 0074](0074-restart-runs-the-same-program-again.md).

## Context

The Editor must make a new project from a name and a parent folder. A Roc game
cannot write files, and it must not get that power for this need. A person also
wants the same project from the command line.

## Decision

- An app can ship one Template in `assets/template`. The Template is a whole
  game with a `main.roc`, so CI can build it as it is.
- `MakeProject({ folder, name, engine })` is a Command. It copies the app's own
  Template and nothing else. It names no source path.
- The host copies the `.roc` files, `README.md` and the `assets` folder. It
  leaves out hidden files and links.
- The host writes `name` over each `{{project_name}}` in the `.roc` files and
  the README. A name has 1 to 64 bytes and no control character, `"`, `\` or
  `$`, so it cannot end a Roc string or start an interpolation.
- `folder` is an absolute path. Its last part must be a file name on macOS,
  Linux and Windows. Its parent must exist. The folder must not exist, or it
  must be empty. A link counts as a folder with files.
- The host writes the project into a staging folder beside the target. One
  rename then puts it in place. After a failure, the host removes only the paths
  that it wrote. If it cannot, `WriteFailed` names the part that is left.
- The next step gets the result in `Input.projects`. A web page gives
  `NotSupported`.
- With `Released`, the header keeps the URLs of a release. With `Local(path)`,
  the host replaces each URL of a package that the engine copy has with a
  relative path. Roc refuses an absolute path there.
- The Template uses only what the release in its header has. The Template on
  `main` can name an older release than the source beside it.
- `roc scripts/tools.roc project new` makes the same files with its own code.
  The Bridge check compares the two results byte by byte.
- `roc scripts/tools.roc project check` makes, tests, builds and runs a project
  with the release and one with the source beside it. CI runs it on each system.

## Considered options

- Commands that write a file or make a folder. Rejected: a game from another
  person could then write anywhere.
- A list of Templates with a name for each. Rejected for now: there is one
  Template, and a second field in the Command has no use yet.
- The Template as text in the Editor's Roc code. Rejected: CI could not build
  it, and a mesh does not fit.
- A copy straight into the target. Rejected: a full disk would leave half a
  project.
- The tool starts the Editor to make the project. Rejected: a new checkout has
  no built Editor.

## Consequences

- After each release, someone must point the Template's header at the new URLs.
  `CONTRIBUTING.md` has the step.
- The Editor can be newer than the release in the header. A Prefab that uses a
  newer part of the format does not load in the game until the next release. The
  scale of a Group is one such part for v0.18.0.
- A project with a local engine breaks if one of the two folders moves.
- A crash of the machine can leave a `.rocco-new-` folder in the parent.
