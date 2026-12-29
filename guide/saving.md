---
title: Saving and restarting
summary: Keep settings and scores between runs, tell when and where the game started, start it again with new Args, ask what a folder is, and make a new project.
order: 11
---

# Saving and restarting

A game forgets its Model when it stops. To keep something for the next run,
such as the sound volume or the best score, save it as a value in a Store.

## Name the Store

Give the Store a name in [Launch]:

```roc
launch = |_config| { ..Launch.default, store: "my-game" }
```

The name has 1 to 64 lower-case letters, digits, `-` and `_`. The host stops
the game if it has anything else. Pick a name that no other game uses, because
two games with the same name share one Store. With no name, there is no Store
and nothing is saved.

## Save a value

Return `SaveValue` from `step` with a key and a text:

```roc
commands = if new_record { [SaveValue({ key: "best", value: score.to_str() })] } else { [] }
```

A key is any text of 1 to 64 bytes. A value is any text of up to 1,048,576
bytes, so you choose how to write your data as text. Saving a key again
replaces its whole value. If the computer crashes in the middle, the old value
or the new one is there, never half of one. `RemoveValue(key)` removes a value.

Each save waits for the disk, so save when something changes and not at every
step.

The next step gets one entry in `Input.values` for each of the two Commands, in
order. Each has the `key` and a `result`:

- `Saved` or `Removed`: it worked. Removing a key that isn't there works too.
- `Failed(BadKey)`: the key is empty or too long.
- `Failed(NoStore)`: the Launch names no Store.
- `Failed(TooLarge)`: the value is too large. The host doesn't cut it.
- `Failed(WriteFailed(why))`: the system didn't take it. The old value is still
  there.

## Read the values

`init` gets every value in `Config.saved`, sorted by key. `launch` gets none,
because it only just named the Store.

```roc
best = config.saved.find_first(|{ key, .. }| key == "best").map_ok(|{ value, .. }| value) ?? "0"
```

The player can edit or delete the files, so make sure your game can start from
any text. The host leaves out a file that it can't read, and logs its name.

## Where the values are

Each Store has a folder called `rocco-<name>`, with one file for each value:

| System | Folder |
|---|---|
| macOS | `~/Library/Application Support/rocco-<name>` |
| Linux | `~/.local/share/rocco-<name>`, or in `XDG_DATA_HOME` if that is set |
| Windows | `%APPDATA%\rocco-<name>` |

A web page keeps them in the browser's `localStorage`. See
[Web builds](web.md#differences).

Set `ROCCO_STORE` to use another folder, for example while you develop. A run
with the [Bridge](bridge.md), in Lockstep or Headless saves nothing unless you
set it. Each save still gives the result that it would give in a real run, so a
test plays the same on every machine and never touches the player's values.

Other programs of the player can read these files, so don't save a password.

## The time

`Config.started` tells when the game started, so you can save when the player
last played:

- `unix_seconds`: the seconds since the start of 1970, in UTC.
- `utc_offset_minutes`: what to add for the player's local time, such as 780 for
  UTC+13 or -300 for UTC-5.

Save `unix_seconds`, because the player can change time zones. To show a date,
add the offset first:

```roc
local_seconds = config.started.unix_seconds + config.started.utc_offset_minutes.to_i64() * 60
```

The offset is the one for the moment the game started, so a time from the other
half of the year can show an hour off where the clocks change.

The value stays the same while the game runs. For the time now, add the `dt` of
your steps. Both numbers are 0 with the Bridge, in Lockstep and in Headless, so
a test plays the same every day. Set `ROCCO_START_TIME=1700000000,-300` to pick
the time and the offset yourself.

## The start folder

`Config.folder` is the folder that the player started the game in, as an
absolute path. A relative path in `config.args` starts there. If you save such a
path, save it together with this folder, because the next run can start in
another place.

It is `""` on a web page, with the Bridge, in Lockstep and in Headless. Set
`ROCCO_START_FOLDER` to pick it yourself.

## Restart

`Restart(args)` stops the game as `Quit` does, and starts the same game again
with new Args. Use it for a change that only `launch` can make:

```roc
commands = if fullscreen_picked { [Restart(["--fullscreen"])] } else { [] }
```

The new run keeps the environment and the working directory, but not the Model,
so save what you need. In the same list, the later of a `Quit` and a `Restart`
wins. A `Restart` can't start another program.

If the host can't restart, the game goes on, and the next step gets the reason
in `Input.restarts`:

- `BadArgs`: an Arg has a zero byte, or the Args have more than 8,192 bytes
  together.
- `NotSupported`: a web page can't restart itself.
- `StartFailed(why)`: the host didn't find the game's own file.

On Windows, try this with a game from `roc build`. `roc main.roc` cleans up as
soon as the first run ends, so a restart under it can fail.

## Ask what a folder is

A tool that opens projects can ask about a folder before it offers it.
`CheckFolder(path)` takes one absolute path. The answer comes in
`Input.folders`, with the `path` that you sent and a `result`:

- `Missing`: there is nothing there, or it isn't a folder.
- `Found({ real, holds })`: `holds` is `Nothing` for an empty folder, `Assets` if
  it has a folder called `assets`, or `Files` if it has something else in it,
  which can be a hidden file.
- `Failed(BadPath)`: the path isn't absolute.
- `Failed(Unreadable(why))`: the system doesn't let the game look.
- `Failed(NotSupported)`: a web page can't look at folders.

One folder can have many paths: through a link, with a `..`, or in other letters
on a disk that ignores case. `real` is the same for all of them, so compare and
save that one.

The host never tells you the names of the files. Send as many as you need in
one step. A network drive can take a long time to answer, so the host looks in
the background, and each answer comes in the first step after it is known. Show
the folder as unknown until then.

## Let the player choose a folder

Typing a path is hard work. `ChooseFolder` opens the folder dialog of the
player's system instead:

```roc
ChooseFolder({ title: "Open a project", start: config.folder })
```

The title says what the folder is for. The dialog shows the `start` folder
first, and with `""` the system picks one. The game keeps running behind the
dialog, so the answer can take many steps. It comes in `Input.choices`:

- `Chosen(path)`: the absolute path of the folder.
- `Cancelled`: the player closed the dialog. Leave everything as it was.
- `Failed(NotAvailable(why))`: there is no dialog here, so keep a text field for
  the path as a second way. This happens on a web page, and on a Linux desktop
  that has no portal.
- `Failed(AlreadyOpen)`: your game asked again while the dialog was open. The
  first request still gets its answer.
- `Failed(BadTitle)` and `Failed(BadStart)`: the title has more than 256 bytes or
  a line break, or the start folder isn't an absolute path.
- `Failed(NotUtf8)`: the name of the folder is not valid text, so your game can't
  get it.

You learn the path of the chosen folder and nothing else. To find out what is in
it, send a [`CheckFolder`](#ask-what-a-folder-is).

On macOS, a path can hold an `é` as two characters, so it can differ from the
path that the player types for the same folder. Both work.

In Lockstep and Headless no dialog opens, and the answer is `NotAvailable`. With
the Bridge, your test [gives the answer](bridge.md#the-folder-dialog).

## Make a new project

A tool such as the Editor can make a new game. Put a small game, with its
`main.roc`, in the folder `assets/template` of the tool. Then return this from
`step`:

```roc
MakeProject({ folder: "/home/pip/games/orchard-run", name: "Orchard Run", engine: Released })
```

The host copies the Template to `folder`: the `.roc` files, `README.md` and the
`assets` folder. In the `.roc` files and the README, it puts the name where the
Template has `project_name` in double braces. With `Released`, the header keeps
its URLs.
With `Local("/home/pip/rocco-engine")`, the URLs become relative paths to that
copy of the engine.

The folder must be new or empty, and the folder around it must exist. The host
never writes over a file. If something goes wrong, it takes away what it wrote.
The next step gets the result in `Input.projects`, with the `folder` that you
sent and `Made` or a reason such as `Failed(NotEmpty)` or `Failed(BadName)`. See
[ProjectError] for all of them.

[ProjectError]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.ProjectError
[Launch]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Launch
