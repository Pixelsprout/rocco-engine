# 0079: The host opens the folder dialog of the system

Status: accepted, 2026-12-30. For jbfxwshg. Builds on
[ADR 0073](0073-a-store-keeps-named-values-between-runs.md),
[ADR 0074](0074-restart-runs-the-same-program-again.md) and
[ADR 0076](0076-a-new-project-is-a-copy-of-one-template.md).

## Context

A person who opens a project in the Editor must type or paste its path. Each
system has a folder dialog that does this better. A Roc game has no effects, so
it cannot open one, and it cannot list folders to draw its own.

## Decision

### The Command

- `ChooseFolder({ title, start })` is a Command. `Input.choices` of a later step
  gives `Chosen(path)`, `Cancelled` or `Failed` with a reason.
- A game can ask for one folder only. It can give a title and a start folder. It
  learns the path of the chosen folder and nothing else.
- One dialog is open at a time. A second request gets `AlreadyOpen` in the next
  step, and the first one keeps its answer.
- A title has at most 256 bytes and no control character. A start folder is `""`
  or an absolute path. The host does not check that it exists.
- `NotAvailable(why)` says that this run or this system has no dialog. A game
  must keep another way to give a path.
- A path that is not UTF-8 gives `NotUtf8`, because a `Str` cannot hold it.

### The host

- The Frame opens the dialog before its steps, and not in the step that asked. So
  a step never waits for the system. A request from `init` waits for the window.
- No call waits for the person. The Frames and the steps go on.
- The host lets go of each held key and button when the dialog opens and when it
  closes. Their up events can go to the dialog. A locked cursor is free while the
  dialog is open.
- macOS: an `NSOpenPanel` is a sheet on the game window, and a completion
  handler gives the answer on the main thread. A block of the run loop opens it
  between two Frames, because AppKit can run the run loop during the open. sokol
  would then start a Frame inside a Frame.
- Windows: an `IFileOpenDialog` runs on its own thread with its own COM
  apartment. The game window owns it, so the person cannot click the game.
- Linux: the FileChooser portal of the desktop shows the dialog in its own
  process. A thread of the host speaks to it over D-Bus. The host loads
  `libdbus-1.so.3` at run time. Without the library, the bus, or a portal of
  version 3 or later, the answer is `NotAvailable`.
- No system needs a new name in the link stubs.

### The end of the run

- `Quit`, `Restart` and the Frame limit close the dialog and give no answer. On
  macOS, a window with a sheet does not close. The host cancels the sheet and
  asks for the end again in each Frame until the sheet is gone.
- On Windows and Linux, the host does not wait for the thread. The end of the
  process closes the dialog of Windows. A portal closes the dialog of a program
  that left the bus.

### Runs that must repeat

- A Lockstep or Headless run opens no dialog and gives `NotAvailable`.
- A Bridge run opens none either, also with devices on. The request stays open
  until the Driver sends `choice` in a `step`. The Bridge protocol is 19.
- A replay takes the answer from the logged Input. The path is then in the log.
- A capture file holds only the byte counts of the title and the start folder.

## Considered options

- A Command that lists a folder, so a game draws its own dialog. Rejected: a game
  could then read the disk of the person.
- The answer beside `Input.folders`. Rejected: a `CheckFolder` names its path in
  the answer, and here the path is the answer.
- A call that waits, such as `runModal`. Rejected: the picture and the sound of
  the game would stop.
- GTK or `zenity` on Linux. Rejected: the player's machine must then have it, and
  the portal shows the dialog of each desktop.
- A link to `libdbus` and `ole32`. Rejected: a game would not start on a machine
  without `libdbus`, and each new library needs a stub.
- An environment variable that gives the answer to a test. Rejected: one run can
  ask more than once, and a Driver can answer each time.
- A dialog for files, or for more than one folder. Rejected for now: nothing
  needs it.

## Consequences

- `Input` grew, so each game builds again. A game that starts from `Input.empty`
  needs no edit.
- The first open of the panel on macOS can hold up a few Frames.
- On macOS, a path can hold an `é` as two characters. It then differs from the
  typed path of the same folder, and macOS opens both.
- On Linux, some portals give the same answer for a failure and for a closed
  window. The host reads both as `Cancelled`.
- After a `Quit` on macOS, the game takes some more steps while the sheet
  closes.
