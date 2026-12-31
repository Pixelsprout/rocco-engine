# 0070: The Shell owns one UI theme and passes it to every Mod

Status: accepted, 2026-12-29. Builds on [ADR 0065](0065-apps-and-mods-share-a-programming-model.md)
and [ADR 0066](0066-mods-preserve-unique-ownership-of-shared-application-state.md).

## Context

The Editor's colours, sizes and fonts are constants in one module of the
app. A project that adds a Mod cannot read them through the Mod contract,
and nobody can change them without editing the Editor. The widgets in
`packages/ui` take a small `Look` record, which has no accent, border,
radius or font.

## Decision

A UI theme is a plain record of roles, such as surface, text, accent and
error. A role says what a value is for, not what it looks like.

- `packages/ui` defines the base UI theme as `Ui.Theme`, with the stock
  `Ui.dark` and `Ui.light`. Every widget takes it. It replaces
  `Widget.Look`. A game can use it without the Editor.
- The Editor's UI theme is `Editor.Theme`, with the stock `Editor.dark` and
  `Editor.light`. It holds a base UI theme in `ui` and the roles that only an
  Editor needs: the axes, the selection outline, the floor and grid of the
  Scene pane, the tint of the logo and the colour of each kind of node.
- The Shell keeps the UI theme in the shared Context as `theme`. A Mod reads
  it from the Context that its `view` gets.
- `SetTheme` is a Command that carries the whole record. The Shell applies
  it with the other Commands, so every Pane changes in the same step.

A Mod uses roles and writes no fixed colour of its own. If it needs one
more colour, it derives it from a role or keeps a field in its own Model.

A project makes a UI theme by updating the stock one:

```roc
sepia = { ..Editor.light, ui: { ..Ui.light, surface: paper, text: ink } }
```

`Shell.init` takes the first UI theme with the Prefab.

## Alternatives

- **Constants that a Mod imports.** This is the least code, but a project
  cannot replace them, and a change needs a new build of every Mod.
- **Each Mod takes its own theme at `init`.** A switch would have to reach
  every Mod's Model, and two Panes could disagree.
- **Overrides for each widget.** They let one button differ, but they
  multiply the fields and hide which role a colour came from.

## Consequences

- A new role is a change to a shared record. A project that updates the
  stock theme gets the new role's stock value.
- A UI theme is data in the app. Reading one from a file and remembering
  the person's choice are later work.
- The Editor package now depends on `packages/ui`, which names no platform
  type. The Mod contract still names none.
