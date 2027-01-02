# The Runner

The Runner builds, starts and stops the game of a Project for the Editor. No
Rocco app can start a program, so the Editor asks this program beside it.
[ADR 0087](../adr/0087-a-runner-builds-and-starts-the-game-for-the-editor.md)
gives the reasons. The Editor's [Play, Pause, Step and Stop](../../editor/app/README.md#play-the-game)
send the requests on this page. A script can send them too, and so can an app that
opens [a Link](../../guide/calls.md#a-link-to-the-runner).

Start the Editor with its Runner from the repository root:

```sh
roc scripts/build.roc editor
roc scripts/tools.roc runner examples/village prefab/village
```

The Runner ends when you close the Editor, and it ends its game first. Ctrl+C in
the terminal ends all three at once. This is on purpose: Ctrl+C is a forced end, as
for other programs in a terminal, so the Editor does not ask about unsaved edits.

## Connect

The Runner listens on a free port of 127.0.0.1. The Editor gets two variables:

| Variable | Value |
| --- | --- |
| `ROCCO_RUNNER` | The address, such as `127.0.0.1:50123` |
| `ROCCO_RUNNER_TOKEN` | The token, which is new for each Runner |

The host of the Editor reads both when the Editor opens a Link, and sends the `hello`
below itself.

The Runner takes both out of the environment of each build and each game. It also
takes out `ROCCO_BRIDGE`, so a game does not use the port of an Editor that
someone drives.

To write a client without the Editor, run
`roc scripts/tools.roc runner --no-editor`. It prints the port and the token on one
line, and it ends when its client leaves:

```
{"port":50123,"token":"8812734456-1203948857"}
```

Requests and replies are JSON Lines, as on [the Bridge](../../guide/bridge.md). The
first line must be a `hello` with the token:

```
{"op":"hello","token":"8812734456-1203948857"}
{"ok":true,"protocol":1,"project":null}
{"event":"state","state":"idle"}
```

Any other first line gets one error, and the Runner closes the connection. It has
one client at a time. When that client leaves, the Runner ends the build or the
game and keeps the Project and the log for the next one. A client that reads
nothing for 10 seconds while lines wait for it loses its connection. The Runner
does nothing else while it waits.

### Bytes

Either side can also send bytes between two lines. A line with `#` and a count comes
first, and then exactly that many bytes with no line end:

```
#3
abc{"ok":true}
```

One message has at most 4 MiB, as text or as bytes. A count over that, or a `#` line
with no count, ends the connection. No request takes bytes yet, so the Runner answers
them with an error.

## Requests

Each request gets one reply, in order. `{"ok":true}` means that the job starts. A
line with a `state` then tells how it went. A job that cannot start gets
`{"ok":false,"error":"..."}` and changes nothing.

| `op` | What it does |
| --- | --- |
| `open` | Makes the folder in `project` the Project. The reply has its full path. Another Project ends the run and clears the log. |
| `build` | Builds the game with the steps of `roc scripts/build.roc game`, shaders too. Clears the log. |
| `start` | Starts the game from its beginning and plays it. The last build must have worked. The second start after a build clears the log. |
| `stop` | Ends the build or the game at once. |
| `pause` | Holds the game. Before the game is ready, it holds the first step. |
| `play` | Lets the game go on. |
| `step` | Runs `n` steps of a paused game. The default is 1. |
| `log` | Replies with `count` and `lost`, and then sends the `count` lines of the log again. |
| `echo` | Sends `text` back as bytes, after the reply. It tests a connection, and needs no Project. |

Only one build or game runs at a time. The game gets the keyboard, the mouse and
the gamepads of the person, as
[`devices`](../../guide/bridge.md#real-devices) does on the Bridge.

## States

A line with `"event":"state"` tells each change:

| `state` | Meaning | More fields |
| --- | --- | --- |
| `idle` | There is no Project yet, or no build of it | |
| `building` | The build runs | |
| `built` | The game can start | |
| `build_failed` | The log has the reason | `code`, `signal` or `error` |
| `starting` | The game started and does not answer yet | `pid` |
| `playing` | The game runs on the Real clock | `steps` |
| `paused` | The game waits. Each `step` sends this again. | `steps` |
| `ended` | The game ended with exit code 0 | `code` |
| `crashed` | The game ended in any other way | `code`, `signal` or `error` |
| `stopped` | `stop`, another Project or a client that left ended it | |

## The log

Each line of the log goes to the client when it arrives:

```
{"event":"log","from":"build","text":"== roc build --target=arm64mac --output=./pong.bin main.roc"}
{"event":"log","from":"game","text":"game: ready"}
{"event":"log","from":"command","steps":60,"command":{"Tell":{"port":"clock","msg":"tick"}}}
{"event":"log","from":"runner","text":"The game ended with exit code 0."}
```

`from` is `build` or `game` for a line that the program printed, and `runner` for a
note of the Runner. A `command` line has a Command of the game, as
[`hear`](../../guide/bridge.md#hear) gives it. A Log is not there, because the host
prints its text. The log keeps the newest lines, up to 1 MiB, and `lost` in the
reply to `log` counts the ones that are gone.

If `roc` is missing, the build fails and says so. If the `roc` on PATH has another
version than the header of `main.roc` names, the log says so and the build goes on.

## When the Runner dies

The game ends when its connection to the Runner closes, so it also ends after a
crash or a `kill -9` of the Runner. The Runner asks for this in its `hello` to the
Bridge. Until that `hello`, which comes when the window opens, a game can outlive
a Runner that dies. The same is true for the moment after a `Restart` of the game.

On Windows, a `Restart` goes on in a new process, and the Runner sees only the exit
code of the first one. So a game that crashes after a `Restart` shows there as
`ended`.

A Project can name an engine release that is too old for this. Then the Runner ends
the game at once, and the `error` of the state says so.

## The code

`scripts/RunnerState.roc` decides what each event does, with no effects, and has the
tests. `scripts/Runner.roc` has the sockets and the processes.
`roc scripts/tools.roc runner-check` drives a real Runner with the small game in
`scripts/runner-game/`, and CI runs it on macOS, Linux and Windows.
