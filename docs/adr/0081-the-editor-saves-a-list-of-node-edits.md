# 0081: The Editor saves a list of node edits, not a whole Prefab

Status: accepted, 2026-12-30. Grilled for ahwfdp1z. The host does all four edits:
`SetFields`, `AddNode`, `DeleteNode` and `MoveNode`. The Editor sends each of
them since qegeewff, and the fields of a kind and the properties since kad28u7t. Extends
[ADR 0067](0067-the-host-saves-group-placements-into-the-prefab-source.md),
which deferred this choice.

## Context

`SavePrefab` writes the names and placements of Groups. An author must also add,
duplicate and delete nodes and move them to another Group. People and agents edit
the same file.

## Decision

- `SavePrefab` takes a list of edits. Each names a node by its local id: set
  some fields, add a node under a parent, delete a node with its children, or
  move a node to another parent. The host applies them in list order.
- An edit can name a node of any kind, not only a Group. A kind with no
  `scale` in the file gets none.
- `SetFields` also has a list of the changed fields of the kind, such as the
  range of a Light, and a list of the changed game properties. The host sets the
  value of a field or a property that the node has. It adds no property and does
  not change a type. If the file gave the node another kind or took the property
  away, the host skips that value and the save goes on. The Editor then names the
  node in the menu bar.
- A game reads the first property with a name, so an edit of a property is for
  that one.
- Only an added node arrives whole. The host writes it in the style of the
  file. For every other edit, the host changes only the text of that edit.
- The rules of ADR 0067 stay: the host reads the file from disk, a save is all
  or nothing, and the person's value wins for a field that both changed.
- The Editor makes the random id of each new node. A duplicate gets new ids for
  its whole subtree, and keeps everything else, properties too.
- A delete wins over a change of the same node in the file. A delete of a node
  that is already gone is no error.
- If the file lost the parent of an added or moved node, the save fails with
  that id. The Editor sends the node again for the top level, at the same place
  in the Prefab, and names it in the menu bar. If the changed file reaches the
  Editor before a save does, the same happens then.
- An undo of a delete gives back the same ids.
- An added or moved node says its place in the parent: first, last or after
  another child. If that child is gone, the node goes last and the save goes on,
  because only the order is lost.
- An added node arrives without children. The Editor adds a Group and then each
  node in it, so each error names one node.
- A move changes the indent of the moved lines and no other byte of the node. It
  keeps the numbers of the Pose, and the Editor sends the new Pose with it.
- The save fails if an added node places a Prefab that contains the saved one.
  The host reads the files for this check, because a file can be newer than the
  Prefab that is loaded. A cycle that someone else made does not stop a save.
- The Editor sends the fields first, then the new and the moved nodes in the
  order of the open Prefab, and the deletes last. So each parent comes before its
  children, a node can leave a Group that the same save deletes, and a new node can
  say that it comes after a deleted one.
- The host does a save before it draws the step that asked for it. The Editor
  compares with the saved Prefab from that step on. Else its Changes would name
  nodes that the save took away.

## Considered options

- The Editor sends the whole tree. Rejected: it writes over what an agent
  changed since the last Load, and the diff hides the edit.
- Drop an added node whose parent is gone. Rejected: the author loses work that
  the file never had.
- Leave the properties out of a duplicate. Rejected: a game that needs them
  would break with no sign of why.

## Consequences

- If a save fails, the Editor shows one step or more as if it had worked. A new node
  is not there for that time, and the host can log one Change with an unknown Path.
- A move to another parent changes the Path of a node, and so does a delete.
  A Change of the game that names the old Path does nothing. The host logs it
  once. The Editor cannot see the Changes of a game, so it gives no warning.
- A game must not use a property as the only identity of a node, because a
  duplicate has the same one. `Prefab.node_id` is different for each.
- The undo history holds each deleted subtree until the session ends.
