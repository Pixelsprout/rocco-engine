# 0075: The Shell records the old value of each edit, and undo writes it back

Status: accepted, 2026-12-30. For tvo3tuhb. Builds on
[ADR 0066](0066-mods-preserve-unique-ownership-of-shared-application-state.md)
and [ADR 0067](0067-the-host-saves-group-placements-into-the-prefab-source.md).
Extended for ahwfdp1z: `AddNodes` and `DeleteNode` have an undo too. Extended for
qegeewff: so does `MoveNode`.

## Context

A person must be able to take back an edit from any Mod, also from a Mod of a
project that does not know about undo. ADR 0066 makes the Shell's `apply` the
only setter, and asks that history does not keep whole Prefabs.

## Decision

- The Shell reads the old value of a field just before `apply` changes it. An
  edit in the history is a list of Paths with their old values.
- An undo turns the old values into the same setting Commands and applies them.
  It records what they replace, and that is the redo. So a redo gives back what
  was there, also when a reload changed the value meanwhile.
- `SetName`, `SetPosition`, `SetRotation` and `SetScale` have an undo, because
  they change the Prefab. `Select` and `SetTheme` do not.
- `AddNodes` and `DeleteNode` have an undo too. The history keeps the Path of an
  added node, and the whole Branch of a deleted one: the node, all under it and
  its place in the parent. So an undo gives the same ids back.
- `MoveNode` has an undo. The history keeps the old parent, the place in it and
  the old local Pose. An undo writes these numbers back and calculates nothing, so
  the file gets its old text. The selection follows the node.
- The parts of an edit have an order, because one can need another. An undo goes
  through them from the last to the first.
- An undo or a redo that gives nodes back selects them.
- A Command that changes nothing makes no edit and keeps the redo. A gesture
  that ends at its first values makes none either.
- The app tells the Shell if a step goes on with the gesture of the step before.
  All the edits of a gesture are one undo. The first old value of each field
  stays, so a long drag costs no more than a short one.
- Undo and redo are calls on the Shell and not Commands. They are not setters,
  and a recorded undo would have an undo of its own.
- A save does not touch the history. The unsaved mark compares with the file, so
  it follows an undo without a rule of its own.
- A reload drops the old values of a node that is gone and gives its name to
  the app, which shows it. It tries each undo and each redo on the new file in
  order, so a deleted Branch whose parent is gone has no undo either.
- The parent of an open source is its whole Shell, so its history waits with it.

## Considered options

- Keep each Prefab. Rejected: each kept list of Groups makes the next edit copy
  the list, as the measurement in ADR 0066 shows.
- Record the Command with the old value and the new one. Rejected: the new value
  is in the Prefab at the time of the undo.
- Let each Mod undo its own edits. Rejected: each Mod would need the same code,
  and the order of the edits of two Mods would be lost.
- Group the edits by time. Rejected: two quick clicks would be one undo.

## Consequences

- A new Command that changes the Prefab must add its old value to
  `editor/History.roc`. `MoveNode` changes Paths, but the older edits keep the
  old ones. Undo goes from the last edit to the first, so each edit finds the
  Paths of its own time.
- The history has no limit. It ends with the session.
- With 100,000 Groups, a step with one selection and one move made 12 Roc allocations
  instead of 10 and took 6 microseconds instead of 5 (`--opt=speed`, Headless,
  on a Mac). The list of Groups is still updated in place.
