# 0073: A Store keeps named values between runs, and a game can ask what a folder is

Status: accepted, 2026-12-30. For hb1bohs5. Builds on
[ADR 0007](0007-launch-runs-before-the-window-opens.md),
[ADR 0067](0067-the-host-saves-group-placements-into-the-prefab-source.md) and
[ADR 0071](0071-input-carries-typed-text-and-pastes-and-copy-is-a-command.md).

## Context

A game cannot keep a setting or a best score, because Roc code has no effects.
The Editor's launcher must keep its list of recent projects, and it must know
which of those folders still hold a project.

`launch` runs before `init`, so the host knows the Launch when it makes the
Config of `init`. An engine test, a replay or a Driver must give the same steps
on each machine.

## Decision

### The Store

- `Launch.store` names the Store. `""` is none, and that is the default. A name
  has 1 to 64 lower-case letters, digits, `-` and `_`. The host stops on another
  name, as for each bad Launch field.
- `SaveValue({ key, value })` and `RemoveValue(key)` are Commands. The next step
  gets one entry in `Input.values` for each, in the order sent.
- `Config.saved` holds every value, sorted by key. `launch` gets none, because
  it names the Store. Hot reload does not call `init`, so it reads nothing.
- A key is 1 to 64 bytes of UTF-8. A value is at most 1,048,576 bytes. The host
  refuses more and does not cut.
- The folder is `rocco-<store>` in the person's own folder:
  - macOS: `~/Library/Application Support`
  - Linux: `XDG_DATA_HOME`, or `~/.local/share` without it
  - Windows: `%APPDATA%`
- `ROCCO_STORE` names another folder to use in place of the person's own.

### Files

- Each value has its own file. Its name is `value-` and the key. The host writes
  each byte that is not a lower-case letter, a digit, `-` or `_` as `%` and two
  hex digits.
- Thus a key cannot leave the folder. Two keys never share a file, also on a
  disk that ignores case. No name is a Windows device, such as `con`.
- A write goes to a temporary file of its own, and a rename then replaces the old
  file. A crash leaves the old value or the new one, and so do two programs that
  write one key at the same moment.
- The host leaves out a file that is not UTF-8 or is too large, and logs it. The
  other values stay.
- On the web, each value is one `localStorage` item with the name
  `rocco/<store>/<key>`.

### Runs that must repeat

- A Lockstep, Headless or Bridge run keeps nothing, unless `ROCCO_STORE` names a
  folder. `Config.saved` is then empty. A write gives the same result as a write
  that works.
- So a check cannot read or change the values of the person, and it takes the
  same steps on each machine.
- A page driven through a Relay is Lockstep, so it keeps nothing.
- A replay log must hold the Config, as ADR 0072 says for `system`. It then
  holds the saved values, so it is as private as they are.
- A capture file holds the key and the byte count of a `SaveValue`.

### What a folder is

- `CheckFolder(path)` asks about one absolute path. `Input.folders` gives
  `Missing`, `Found` or `Failed` with a reason, beside the path. It names no file
  and reads no file.
- `Found` says if the folder holds nothing, an `assets` folder or other files. It
  also gives the real path: no link, no `..`, and the letter case of the disk. So
  two paths of one folder give one real path. A game cannot find it from the text,
  because only the system knows its links.
- The host looks at each folder on a thread of its own, at most 16 together. A
  drive that does not answer can hold a call for minutes. It holds up no Frame,
  no Load and no other folder.
- On the real clock, the answer comes in the first step after the host has it.
  The end of the run does not wait for a thread.
- A Lockstep, Headless or Bridge run waits for each answer, as it does for a
  Load. So the next step always gets it, and a slow drive holds up that run.
- The answer depends on the disk. A replay takes it from the logged Input.
- A web page gets `Failed(NotSupported)`.

### The time of the start

- A saved value can say when something happened, such as when the person last
  opened a project. For this, `Config.started` holds the time of the start as
  Unix seconds, and the offset of the person's zone from UTC in minutes.
- `launch` and `init` get the same value, and it does not change in the run. Hot
  reload does not call `init`, so the Model keeps the first value. A Restart
  gives a new one.
- A Lockstep, Headless or Bridge run gets 0 for both. `ROCCO_START_TIME` sets
  them in every run, as `SECONDS` or `SECONDS,MINUTES`. The host stops on a bad
  value.
- On the web, both come from the browser.

### The folder of the start

- An Arg can be a relative path, such as `editor.bin examples/village`. To save
  such a path, a game must know where it starts. For this, `Config.folder` holds
  the working directory of the start as an absolute path.
- `launch` and `init` get the same value, and it does not change in the run. A
  Restart keeps the working directory, so the new run gets the same one.
- A Lockstep, Headless or Bridge run gets `""`, so the steps do not depend on
  the place of the start. `ROCCO_START_FOLDER` sets it in every run. The host
  stops on a value that is not an absolute path. The variable changes only what
  the game sees, and not where the host opens a relative path.
- A web page gets `""`. So does a run whose folder the system cannot name, or
  has a name that is not UTF-8.
- A replay log holds the Config, and thus this path.

### Two runs with one Store

- The Store has no lock and no read after the start. So `Config.saved` is as old
  as the start of the run, and `SaveValue` replaces a value without a look at it.
  If two runs write one key, the later write wins.
- So a program must write only what it knows is new, and give each fact a key of
  its own. The Editor does this for a project:
  - It writes the value of the project only when it opens the project. An Editor
    that is open for a while cannot bring back its older time.
  - The last Prefab has another key, which is no project alone. So a change of the
    Prefab cannot put back a project that another Editor removed.
  - The key follows the real path. If two old values have one real path, the
    Editor keeps the newer one and removes the other.
- These limits stay:
  - If an Editor opens a project at the moment when another one removes it, the
    project stays or goes by the order of the writes.
  - The launcher shows the list as it was when it started.
  - After a remove, a Prefab change in another Editor leaves a value of a few bytes
    in the Store. The next open of that project uses it.

## Considered options

- One file for all values. Rejected: one bad byte loses every value, and two
  programs with one Store would undo each other's writes.
- A Roc value of any type. Rejected: the host would need the type of each game.
  A game can encode its own value as text.
- A read Command. Rejected: the values are few and small, and `init` needs them
  before the first step.
- An error in place of a kept value in a Lockstep run. Rejected: the game would
  take other steps than in a real run.
- A list of the names in a folder. Rejected: a game could then read the disk of
  the person. The launcher needs only a few answers.
- A lock, or a write that fails if the value changed. Rejected for now: each game
  would need code for the refusal, and only the Editor shares a Store today.
- A look at the folders on the Load workers. Rejected: one dead drive would hold
  up the Loads, and `ROCCO_LOAD_WORKERS=0` has no worker.

- The time in Input, in each step. Rejected: a step that reads the clock differs
  in each run. A game adds its steps to the start.
- The name of the zone. Rejected: a game would need the zone tables to use it.
  The offset is that of the start, so another date can be an hour off.

- The host makes each path in the Args whole. Rejected: the host does not know
  which Arg is a path.

## Consequences

- `Config`, `Launch` and `Input` grew, so each game builds again. A game that
  starts from `Launch.default`, `Config.empty` or `Input.empty` needs no edit.
- The Bridge protocol is 16.
- A person can edit or delete the files, so a game must accept any text in a
  value.
- A Store is not a secret. Another program of the person can read it.
- A write waits for the disk, so a game must not save in every step.
- On itch.io, the games of all authors can share one site and its
  `localStorage`, so give the Store a name of your own.
- The web stores text as UTF-16 with a limit for the whole site, often about 5
  million units. A write past it gives `WriteFailed`.
