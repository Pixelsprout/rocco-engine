# 0074: Restart runs the same program again

Status: accepted, 2026-12-30. For hb1bohs5. Builds on
[ADR 0007](0007-launch-runs-before-the-window-opens.md) and
[ADR 0069](0069-a-launch-can-name-a-second-assets-folder.md).

## Context

The Launch decides the project folder and the table sizes, and it runs once. So
the Editor cannot open another project in the same run. It must start again with
other Args. A Roc game cannot start a program, and it must not get that power
for this need.

## Decision

- `Restart(args)` is a Command. It ends the run as `Quit` does and starts the
  same program with `args`. It names no program, so a game can start no other
  one.
- The new run gets the same environment and working directory, and the same
  first word of the command line. Thus it has the same Bridge port and finds the
  same assets.
- The Args hold no zero byte. They have at most 8,192 bytes, with one more
  counted for each Arg. That always fits in a Windows command line.
- If the host cannot do it, the run goes on. The next step gets the reason in
  `Input.restarts`: `BadArgs`, `NotSupported` or `StartFailed`.
- The later one of a `Quit` and a `Restart` wins.
- The host first closes the window, the sound, the Bridge and its files. The
  start is the last thing that it does.
- On macOS and Linux, `execve` replaces the program in the same process. The
  parent waits for the same process, and no second one exists. The host closes
  each file that it opened itself. A file from the parent stays open, because
  `roc main.roc` passes the game that way.
- Windows has no such call. The host starts a new process with
  `CreateProcessW` and ends at once.
- The host writes the Windows command line itself. `core:os` drops an empty Arg
  and does not quote a tab.
- A web page gives `NotSupported`. The page decides what comes after a run.
- A `Quit` or a `Restart` from `init` now ends a windowed run too, after its
  first Frame. sokol forgets a request that comes before its loop, so the host
  asks again.

## Considered options

- A Command that starts any program. Rejected: a game from another person could
  then run anything.
- A new `launch` in the same process. Rejected: the window, the device and each
  table take their size from the Launch, and a restart uses the path that each
  run tests.
- A child process on each system. Rejected for macOS and Linux: the shell or
  `roc` would see the game end while its child still runs.
- `os.process_start` on Windows. Rejected for its quoting, as above.

## Consequences

- If the start fails after the run ended, the host prints the reason and exits
  with 1. This is rare, because the host looks for the program's file first.
- On Windows, the parent sees the first process end with 0 at a Restart. A
  script that waits for the game must know this. `roc main.roc` then deletes
  its temporary files, so a Restart there can fail. Restart a built game.
- A failed write of the Spans or the capture file exits with 1 and does not
  start the program again.
- On macOS and Linux, a thread that waits for a dead network drive can hold up
  the `execve`.
- A Driver keeps the port and must connect again after a Restart.
