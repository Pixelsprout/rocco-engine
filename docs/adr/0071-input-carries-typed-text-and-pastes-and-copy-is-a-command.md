# 0071: Input carries typed text and pastes, and Copy is a Command

Status: accepted, 2026-12-29. For 0cg8t1s6. Builds on
[ADR 0067](0067-the-host-saves-group-placements-into-the-prefab-source.md),
which added the first Command with a result in Input.

## Context

A text field needs the characters that the person typed. `Input.pressed`
holds key codes, and a key code does not know the keyboard layout, Shift or a
dead key. A text field also needs copy, cut and paste.

Clipboard text can be private. A browser lets a page write the clipboard only
soon after the person presses a key or clicks. A Command runs later, in a
frame.

## Decision

- `Input.text` is one `Str` with the characters typed since the previous
  step, in order. The system applies the layout, Shift, dead keys and its own
  key repeat. The host drops control characters and each character that comes
  with Cmd or Ctrl. AltGr characters stay.
- `Input.pastes` has one entry for each paste since the previous step:
  `Pasted(Str)` or `TooLarge`. The host reads the clipboard only for the
  paste event of the system.
- `Copy(Str)` is a Command. The next step gets one entry in `Input.copies`
  for each `Copy`: `Copied`, `Refused` or `TooLarge`.
- The limit is 65,536 bytes of UTF-8 for a paste and for a copy. The host
  does not cut text. It reports `TooLarge`.
- The first step of a frame gets the text and the pastes. If a frame runs no
  step, the next step gets them. A lost focus drops no text that arrived
  before it.
- The host does not write clipboard text to a log. A capture file holds only
  the byte count of a `Copy`.
- The Bridge `step` takes `text` and `paste`. With `devices` off, the Bridge
  does not touch the system clipboard: a `Copy` shows in the reply and gives
  `Copied`, and a real paste does not read the clipboard. With `devices` on,
  a person plays, so copy and paste use the system clipboard.
- On the web, the host copies with a hidden text area and
  `document.execCommand("copy")`.

## What a replay file holds

The engine records no Input today. A replay is a log of Input and dt. With
these fields, such a log holds:

- the text that the person typed into the game;
- the text that the person pasted into the game;
- the result of each `Copy`, but not the copied text, because that is output
  of `step`.

It never holds other clipboard text, because no such text enters Input. A
replay file is thus as private as what the person typed and pasted. A tool
that records Input must tell the person this. A replay must not send `Copy`
to the system clipboard.

## Considered options

- `navigator.clipboard.writeText` on the web. Rejected: it does not exist on
  a page without HTTPS, it answers later through a promise, and headless
  Chromium refused it. `execCommand` answers at once, so the host can report
  `Refused`.
- A copy inside the browser's key event. Rejected: the game decides what to
  copy in `step`, after the event. The tests below show that a frame is soon
  enough.
- The clipboard as an Input field at every step. Rejected: each game, log and
  replay would get private text that the person did not paste.
- A list of characters with key codes. Rejected: one key press can give no
  character or two, and a text field needs only the text.
- One result field with the pasted text or an error for the last paste.
  Rejected: two pastes in one step would lose one.
- Cut text at the limit. Rejected: the person would not see the loss.

## Consequences

- A cut must delete its text after `Copied`, one step later. A refused copy
  then loses nothing. The `TextField` of `packages/ui` does this.
- On the web, a copy works for a limited time after the key press. In tests,
  Chromium and Firefox still copied after 1.5 s and refused after 6 s. WebKit
  copied after 0.5 s and refused after 1.5 s. A `Copy` in the step that sees
  the key is within a frame or two.
- In a WebKit test, no paste event came while the canvas had the focus. Paste
  in Safari is thus not proven.
- A browser key event carries only half of a character outside the Basic
  Multilingual Plane, such as an emoji. The host drops the half. A paste keeps
  such characters.
- X11 sends the accent and the letter apart for a dead key, because sokol
  opens no input method. No test pressed a real dead key on macOS or Windows.
  On X11 the copied text goes away when the game exits.
- Input does not hold the order of text and keys within one step. If a person
  types a character and presses Backspace in the same step, a game cannot tell
  which came first.
- Input methods, such as those for Japanese, are out of scope.
- A game that ignores the fields behaves as before. The Input type grew, so
  a test that writes a full Input record must add three fields. A test that
  starts from `Input.empty` does not change.
- This change made the Bridge protocol 14.
