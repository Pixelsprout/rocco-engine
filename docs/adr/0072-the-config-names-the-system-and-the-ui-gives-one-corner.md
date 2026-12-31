# 0072: The Config names the person's system, and the UI gives one corner

Status: accepted, 2026-12-29. For 8jrcvsby. Builds on
[ADR 0071](0071-input-carries-typed-text-and-pastes-and-copy-is-a-command.md).

## Context

A text field lives in `packages/ui`, and its state is in the game's Model. It
needs two facts that Roc code did not have:

- The person's system. Copy is Cmd+C on macOS and Ctrl+C elsewhere. The keys
  that move by a word also differ.
- The place of the field in the window. A press must put the caret at the
  pointer, and `results.ui.over` gives ids only.

## Decision

- `Config.system` is `MacOS`, `Windows` or `Other`. `Other` is Linux, or a page
  that cannot tell. The host sets it once, so `init` puts it in the Model.
- A native host uses the system that it was built for. A web host reads
  `navigator.userAgentData.platform`, or `navigator.platform` without it. An
  iPad and an iPhone count as `MacOS`, because their keyboards have Cmd.
- The value is for keys only. A game must not use it to change its rules,
  because a replay on another system would differ.
- `QueryResults.ui.corner` is the top-left corner of the first Panel in `over`,
  in logical pixels. It is (0, 0) when `over` is empty.
- A shortcut never fires while Alt is down. Windows sends AltGr as Ctrl and Alt.
- `Shortcut` in `packages/ui` holds the rule for a modifier. A modifier is down
  if it was down at any time in the step of the key. The text fields and the
  Editor both use it.
- The Editor is an exception to one command key for each system. It saves with
  Cmd+S and with Ctrl+S on every system. Neither moves a caret or changes a text,
  so a person who presses the key of another system loses nothing.
- The size of a field comes from the game, as for a `Slider`. The text widths
  come from the font table of `packages/ui`.
- `TextField` and `NumberField` share one private module. A character is one
  Unicode code point.

## Considered options

- Accept both Cmd and Ctrl on each system. Rejected: Ctrl+A goes to the start
  of the line on macOS, and the word keys cannot be right for both.
- The system in Input. Rejected: it does not change in a run, so each step would
  carry a constant.
- Named shortcuts in Input, such as `Copy` or `WordLeft`. Rejected: the game
  decides what a key does, and the list would grow with each widget.
- The box of each tagged Panel in the results. Rejected: each step would copy a
  list that one widget reads. The field needs only its own corner, and only at
  a press.
- A position in each row of `ui.scroll`. Rejected: a field would be a Scroll
  Panel, and it would take the wheel from the list around it.
- The host edits the text. Rejected: the game would not own its text, and a
  replay would need the host's state.

## Consequences

- `Config` and `QueryResults.ui` grew. A test that starts from `Config.empty` or
  `QueryResults.empty` does not change. A test that writes a whole `ui` record
  must add `corner`.
- The `ui` in a `scene` reply has a `corner`, and a `SavePrefab` in a reply has a
  `name`. The Bridge protocol is 15.
- A run log needs the Config as well as the Input to replay the same edits.
- Key codes are places on the keyboard. On a French layout, select all is the
  key marked Q.
- A letter with a separate accent mark is two characters, so Backspace removes
  the mark first.
