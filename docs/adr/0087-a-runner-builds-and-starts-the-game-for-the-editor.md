# 0087: A Runner builds and starts the game for the Editor

Status: accepted, 2027-01-01. Grilled in j4z7zesq. Amends
[ADR 0042](0042-the-editor-is-a-rocco-app-that-watches-over-the-bridge.md), in
which the Editor starts the game itself and its Link reaches the game's Bridge.
Builds on [ADR 0074](0074-restart-runs-the-same-program-again.md) and
[ADR 0021](0021-real-devices-through-the-bridge.md).

## Context

An author wants to press Play in the Editor and use the game with a real
keyboard, mouse and gamepad. Three things are in the way:

- The Editor is a Rocco app, and no Rocco app can start a program. ADR 0074
  keeps it that way, because every app has the same Commands.
- A run with the Bridge on is always in Lockstep. It moves only when a Driver
  asks for steps, one in each Frame, so its speed depends on the display.
- The Editor knows a Project as a folder with an `assets` folder in it. It does
  not know how to build the game.

## Decision

**The Runner**

- The Runner is a program beside the Editor. It builds the game, starts it,
  stops it and keeps its log. One command starts the Runner and the Editor, and
  the Runner ends with the Editor.
- The Runner does a fixed list of named jobs. It takes no command line from the
  Editor. A new job needs a name and a reason of its own.
- It listens on `127.0.0.1` only. Each connection must first give a token that
  is new for each Runner. The Editor gets the address and the token in its
  environment. The Runner does not pass them on to the game.
- The Editor reaches the Runner through a Link, and has no other connection. The
  Runner talks to the Bridge of the game and passes on what the Editor asks for.
  An app with no Runner in its environment gets an error for a Link.
- An Editor that starts without a Runner works as before, with Play off and the
  reason in the menu bar.

**A Play**

- Play saves the open Prefab, builds the game and starts it from its beginning in
  its own window. If the save or the build fails, no game starts.
- The Runner builds on each Play, with the steps of `scripts/build.roc game`. It
  says so if `roc` is missing or has another version than the project needs.
- There is one run at a time. The Editor stays fully editable during it.
- When the Editor closes, the Runner stops the game that it started. A game that
  it only attached to goes on.
- A game that ends with exit code 0 has ended. Any other end is a crash, and the
  Editor shows the exit code and the last lines of the log. Nothing starts again
  by itself.

**The Bridge**

- A Driver can put a run on the Real clock with `play`, and stop it with `pause`.
  `step` works during a pause. A run with the Bridge on still starts in Lockstep,
  so each existing Driver works unchanged.
- During a pause that follows `play`, the host drops the presses of the real
  devices. A key that the person still holds at the next step counts as held.
- The Runner is the Driver of a game that it started. It is an Observer of a game
  that another process drives, and the Editor then names that Driver and turns
  Pause and Step off. If nobody drives the game, the Runner becomes its Driver.
- A game that the Runner started ends when the connection of the Runner closes.
  The Runner asks for this with a flag in `hello`. On macOS and Linux, a Runner
  that crashes or gets `kill -9` cannot stop its game itself (cqyq534p). For each
  other Driver, the run stays when the Driver leaves. If it was on the Real
  clock, it pauses.
- A Driver gets the Commands of a playing run through a second connection, as an
  Observer that hears them.

## Considered options

- A Command that starts a game, for an app that asks for the right in its Launch.
  It is smaller, but the host would then hold the code that starts a program, and
  each job after that would need another Command.
- A second host build for the Editor, with that Command in it. Rejected: the
  platform header names one host library, so it needs a second platform to build,
  test and ship. It stops no author who wants the Command in a game.
- A Runner that is always on. Rejected for now: a person must then manage it, an
  old one can stay after an update, and an open port that builds and runs code is
  a target for other programs. The same program can stay on later.
- The Editor connects to the game and to the Runner. Rejected: two connections to
  look after, and the log of a crashed game would be in neither.
- The Editor drives with many `step` requests and no new op. Rejected: the speed
  would follow the display.

## Consequences

- ADR 0074 stays true: no Rocco app can start a program.
- A Link is still a Vocabulary change and the first socket that a Rocco app opens.
- A run on the Real clock depends on the time and on the person, so it does not
  repeat. A test must stay in Lockstep.
- An agent can observe a game that the Editor started, but it cannot drive it.
- The binary Scenes of a Watch now pass through the Runner. Ticket csnjdrqm must
  measure that extra copy.
- The Runner can later watch the files of the Project, or build and run for an
  agent. Saving, the folder dialog and Restart stay in the host.
- A web run takes no Observers and has no process to start, so it is not part of
  this.
