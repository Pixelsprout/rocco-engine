# 0065: Apps and Mods share a programming model

Status: accepted, 2026-12-27. Amended 2027-01-01, see the end. Grilled for hno7bc01. Refines the Shell
and Tool decision in ADR 0042.

## Context

The Prefab tree, properties Pane and a village placement guide all need
to agree on which Group the author is editing. Each also has state of
its own, such as expanded branches or grid spacing. A project should be
able to add the guide without changing either stock Mod.

A game faces the same choice when its inventory and dialogue share
facts about the player. Rocco already has a way for an app to own a
Model, receive facts and ask its caller to do work.

## Decision

A Mod is an optional part of an app, composed explicitly in Roc. Games
and the Editor can use the same convention. The Editor is the first
application of it.

- `init` returns the Mod's private Model and initial Commands.
- `step` takes that Model, a shared Context and the Mod's Input. It
  returns the next Model and an ordered list of Commands.
- A Mod can contribute to the app's view. Its `view` describes what to
  draw from its Model and the current Context.

The parent owns shared state and defines the Context and Command types.
Mods communicate through that state and Commands. Only the parent
interprets their Commands. For example, the Shell handles `Select`
entirely in Roc. Only platform Commands cross the Seam to the host.
The convention adds no types to the engine Vocabulary.

On each Fixed step the parent gives every Mod the same snapshot of
shared state, even if a Mod has no interactions to handle. It collects
all Commands before applying them in a deterministic order. The parent
draws with the updated Context. A Mod's view can therefore show a
change before its next step observes it.

## Selecting and editing HouseA

The Shell owns the open `prefab/village`, selection and unsaved edits.
The tree Mod keeps its expanded branches and returns `Select` with the
authored Path of the HouseA Group. The Shell updates selection. The
properties Mod reads the selected Group from the updated Context and
shows its local transform. The preview highlights the same Group.

The village placement Mod knows the grid spacing. It computes a snapped
local position and returns the same `SetPosition` Command as the
properties Mod, carrying the Group's Path and the new position. Even if
selection moves to HouseB in that step, the edit still targets HouseA.
The preview moves the Group, including its windows. Opening the shared
`prefab/house_a` source is a separate operation.

## Consequences

- A Stage still transforms a Model in sequence. Use Stages when a later
  calculation needs an earlier result in the same step. A Mod can run
  its own pipeline of Stages.
- The Shell composes stock and custom Mods on equal terms. A Mod can
  adapt a Tool whose core names no Rocco type. A code editor could
  reuse the tree Tool without knowing what a Prefab is.
- Ordinary Roc packages suffice. We defer a common framework until a
  game demonstrates what it shares with the Editor. The concrete Shell
  API, input routing and ordering between Mods remain Editor decisions.

## Amendment, 2027-01-01: a design pattern, and Contexts of a part

This ADR says Mod for a part of an app. That is a design pattern in plain
Roc. The engine provides nothing for it. A Mod is now the word for something
that a player installs, which Rocco does not support.

`examples/farm` connects five parts and shows that these rules read well in a
game. `guide/parts.md` describes them for authors.

- A part can define its own Context with only the facts that it needs. The
  parent fills it in. The Editor keeps its one shared Context.
- A function that can refuse returns a `Try`. The parent keeps all the new
  Models or none of them.
- The parent keeps the events of a step and reads them on the next one.
- The laws of ADR 0066 apply to a setter, such as `choose`. `plant` and `take`
  are transitions, so "write what you read" and "the last write wins" do not
  apply to them. An accepted transition shows in the getters and changes only
  its own target. A refused one changes nothing.
