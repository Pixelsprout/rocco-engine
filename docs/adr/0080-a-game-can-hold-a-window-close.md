# 0080: A Scene field lets a game hold a window close

Status: accepted, 2026-12-30. Built for t002181a.

## Context

The Editor asks before it drops unsaved edits, but not when the person closes
the window. A game cannot see a close, and the host closes at once.

## Decision

- A Scene field says whether the game holds a close, as `Scene.cursor` says
  whether it locks the mouse. It is off in `Scene.empty`.
- While it is on, the host keeps the window open and reports the close in the
  Input of the next step. The game answers with `Quit`, or it does nothing and
  stays open.
- While it is off, the window closes at once, as before.
- A second close is one more report. It does not close the window.
- It covers the close button on macOS, Windows and Linux, and Quit in the Dock
  of macOS. sokol sends no event for the Dock, so the host adds one.
- On the web, the host turns on the browser's own "Leave site?" question. The
  game gets no report.
- `Quit`, `Restart` and the Bridge's `quit` never wait for the game.
- The field is `Scene.holds_close` and the report is `Input.close_asked`.
- The Bridge has a `close` op that does what the person does, also in a Headless
  run. Its reply says if the game holds the close.
- In a Bridge run with devices off, a close by the person ends the run. No step
  gets the real devices, so the game could not answer.

## Considered options

- A setting that is fixed at the start. Rejected: the game would get a report
  also with nothing to lose, and each close would wait for a step. A browser
  must also know before the close whether to ask.
- A second close always closes the window. Rejected: a double click on the
  button would drop the edits that this decision protects. If a step hangs, the
  host gets no second event, so it does not help there either.
- A time limit for the answer. Rejected: a person can think about the question
  for longer than any limit.

## Consequences

- A game that holds each close and never sends `Quit` closes only with the
  Force Quit of the system.
- Force Quit, a signal and a crash still lose unsaved edits.
