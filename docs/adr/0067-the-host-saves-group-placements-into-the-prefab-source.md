# 0067: The host saves Group placements into the Prefab source

Status: accepted, 2026-12-29. For gl09zt6u. Builds on
[ADR 0043](0043-a-prefab-is-a-pack-asset-the-host-expands.md). Extended by
[ADR 0081](0081-the-editor-saves-a-list-of-node-edits.md): the list holds edits of
nodes of any kind, `groups` is now `edits`, and `UnknownGroup` is now `UnknownNode`.
[ADR 0082](0082-the-author-owns-the-village-prefab-files.md) replaces the rules for
`prepare.py` and the manifest digest: the author owns the whole village Prefab files.

## Context

The Editor moves HouseA only in its own Model. To keep the edit, a file
must change, and no Command wrote one. ADR 0043 says that the host loads a
saved Prefab again and calls `loaded` again. People and agents edit the
same file, so a save must not reformat it or drop their work.

`prepare.py` also writes the village Prefabs. The owner decided that
`village.json` owns the placement of its Groups.

## Decision

- `SavePrefab({ prefab, groups })` names a loaded Prefab and gives a list
  of Groups. Each has its local id, `name`, `pos`, `rot` and `scale`. Each of
  the four fields is `Set(value)` or `Keep`. `Keep` leaves what the file holds.
- The app sends `Set` only for a field that the person changed. So a scale
  that an agent wrote stays when the person saves a move of the same Group.
  If both changed one field, the person's value wins.
- The host runs it in list order with the other Commands, on the main
  thread. It reads the source file from disk, not from its table, so an
  edit that someone made since the Load stays in the file.
- One save is all or nothing. With no Groups, the host changes no text and
  still reads the file again, so an app can ask for the tree on disk.
- If a save fails with `UnknownGroup`, the Editor sends the other edits again
  without that Group. The new tree then has no such Group, and the Editor
  names each Group whose edit had no Group to go to.
- The host edits the text. It replaces only a number that reads back as
  another F32, and a name that differs. It adds a field only when the value is
  not the one that the node already has. All other bytes stay.
- The host writes a name as a JSON string. It escapes quotes, backslashes and
  control characters, and it writes other characters as UTF-8. It does not
  check that a name is the only one, because a Path has ids and not names.
- The host writes a temporary file beside the source, syncs it and renames it
  over the source. On a failure it removes the temporary file. Two programs that
  save one source at the same moment have a temporary file each,
  `<file>.<number>.tmp`, and the later rename wins.
- The name must be a Prefab that a loaded Pack holds. Those names come from
  the scan of `assets/prefabs/`, so a name cannot leave that folder.
- The next step gets one entry in `Input.saves` for each `SavePrefab`:
  `Saved`, or `Failed` with a named reason. A failure changes no file and
  calls no `loaded`, so an app keeps its unsaved edits and shows the reason.
- After a save, each Pack that holds the Prefab loads again through the
  upload pass, and `loaded` runs with a new Manifest. The Pack stays loaded
  meanwhile. Assets in the old and the new closure keep their ids and do
  not upload again. A name that the file gained loads.
- The Prefab keeps its id. The `view` of the same step already draws the
  saved placement, also inside another Prefab.
- A Group in a Prefab file can have a `scale`. It acts on its children, as
  the scale of a nested Prefab does.
- On the web the result is `NotSupported`. It is also `NotSupported` for a
  World, because its squares come from node positions and other Packs hold
  its Chunks.
- `write_prefabs` in the village's `prepare.py` keeps the id, `name`, `pos`,
  `rot` and `scale` of each Group in the files. It finds a Group by its
  `group` property, which a rename does not change. It stops and writes
  nothing if a file holds a Group that the source scene does not have. A Group
  can have the name of another node. A rename does not change the names of the
  Group's children, such as a window that `prepare.py` finds by name.
- The manifest digest of a Prefab leaves the names and placements of Groups
  out, so a save or a rename does not make `validate.py` fail.

## Considered options

- Parse the file and write it out again. Rejected: it changes the line
  layout and the text of numbers, so a diff hides the edit.
- The whole placement of each Group. Rejected: the app knows only the values
  of the last Load, so a save writes them over the fields that an agent
  changed since then.
- A new id for the saved Prefab. Rejected: the Scene draws nothing until
  the game handles `loaded`, and every outer Prefab must build again.
- The host skips a Group that the file does not have. Rejected: the save
  would report `Saved` for an edit that it did not write.
- The result as a Port message. Rejected: ports carry text from a Driver,
  and a typed result needs no parser.
- A second `loaded` with an error in it. Rejected: `loaded` reports what
  a Pack holds, and a failed save changes nothing there.
- Save the whole Prefab from a tree that the app sends. Deferred until the
  Editor edits more than the names and placements of Groups.

## Consequences

- A step that saves waits for the disk. A save follows a click, so this is
  rare.
- `loaded` can run before or after the step that gets the result. Lockstep
  and Headless run it before.
- `loaded` now runs more than once for a Pack that is edited. A game that
  sends no `SavePrefab` sees no difference.
- Two saves of one Prefab in a short time can give one `loaded`, with the
  last state.
- The rename replaces the file, so a hard link or a symbolic link at that
  file does not survive.
