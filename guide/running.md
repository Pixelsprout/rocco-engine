---
title: Running and debugging
summary: Run, check and test a game with roc, read the log, use hot reload and know its limits, and set the ROCCO_ variables.
order: 12
---

# Running and debugging

While you build a game, you run it many times, and you want each change to
show up quickly. rocco keeps this simple. You use the normal `roc`
commands, the host writes what went wrong to the terminal, and hot reload
lets you change code while the game keeps running.

## The roc commands

Run each command in the folder that holds `main.roc`:

| Command | Does |
|---|---|
| `roc main.roc` | Builds the game with the dev backend and runs it. |
| `roc run main.roc <args>` | The same, and gives the words after `main.roc` to the game as `args` in the [Config]. |
| `roc check main.roc` | Finds type errors without building. |
| `roc test main.roc` | Runs each `expect` in the game. |

The dev backend builds fast. To make a fast binary, see
[Shipping a game](shipping.md).

## Read the log

When something looks wrong, read the terminal first. The host repairs many
problems so that the game keeps running, such as a misspelt asset name, and
it writes one log line for each. A `dbg` in your Roc code also prints to the
terminal. To write your own line, return `Log("text")` as a Command. The
host prints it to stderr as `game: text`, at most 32 lines per step. If it
drops some, it prints one `game: N lines dropped` line. Unlike `dbg`, a
`Log` is fine in a shipped build. [`Mesh.resolve`][Mesh.resolve] prints
nothing itself: a name that is not in the [Manifest] gives 0, the fallback
mesh, and the host logs mesh id 0 once when a Draw uses it.

When the game stops, the host prints `Frame Count: N`, the number of frames
that it ran.

## Hot reload

Hot reload changes the code of a running game and keeps its Model:

1. Run `roc run main.roc`.
2. Change `main.roc` and save it.
3. The running game picks up the new code and carries on from its current
   Model.

Hot reload has some limits:

- Don't change the `Model` type. The host can't see the layout of the
  Model, so new code that reads the old Model is undefined. After a change
  to the `Model` type, restart the game.
- The host does not call `launch` or `init` again. After a change to
  `launch` or `init`, restart the game.
- Hot reload needs the dev backend, which is the default of `roc run`.
- rocco tests hot reload only on macOS.

## The debug camera

Run with `ROCCO_DEBUG_CAMERA=1` to get a fly camera. It flies with W, A, S
and D, and the mouse turns it. Use it to look at a Scene from a different
place.

The game still gets all of the [Input], so these keys also move your game.
The host ignores the `camera` and `cursor` of the [Scene], and locks the
mouse.

## Lockstep and Headless

In Lockstep, each frame runs exactly one fixed step, whatever the time. So
a run does the same work each time, at any speed. Use it with a fixed seed
to repeat a run.

Headless runs the game with no window and no GPU. The host still calls each
function, runs the Commands, calls `loaded` and answers the Queries. It
draws nothing, and it lays out the UI at the size in the [Launch] with a
DPI scale of 1. Use it to run a game in a script or in CI:

```sh
ROCCO_HEADLESS=1 ROCCO_EXIT_AFTER_FRAMES=600 ROCCO_SEED=7 roc main.roc
```

The game gets no key presses in Headless, because it has no window.

## Drive a run from a script

To let a script, a CI test or an agent play the game, turn on the Bridge
with `ROCCO_BRIDGE=<port>`. See [The Bridge](bridge.md).

## The ROCCO_ variables

Set a variable before the command, for example
`ROCCO_SEED=7 roc main.roc`.

| Variable | Effect |
|---|---|
| `ROCCO_SEED=N` | Sets `seed` in the Config. N is an unsigned 64-bit integer. The default is 0. |
| `ROCCO_DEBUG_CAMERA=1` | Gives a fly camera. The host ignores `camera` and `cursor` in the [Scene], and locks the mouse. |
| `ROCCO_EXIT_AFTER_FRAMES=N` | Stops the game after N frames, with exit code 0. N is a positive integer. |
| `ROCCO_LOCKSTEP=1` | Lockstep: each frame runs one fixed step and draws once, whatever the time. Turns vsync off. `0` is the real clock. |
| `ROCCO_HEADLESS=1` | Headless: Lockstep with no window and no GPU. Needs `ROCCO_EXIT_AFTER_FRAMES` or `ROCCO_BRIDGE`. |
| `ROCCO_BRIDGE=N` | Turns on [the Bridge](bridge.md) on port N of 127.0.0.1. N is a port from 1 to 65535. The run is Lockstep that pauses until a Driver asks for steps, or for [`play`](bridge.md#play-and-pause). |
| `ROCCO_NO_GAMEPADS=1` | Reads no gamepads. `Input.gamepads` stays empty, even with a pad connected. The Bridge pads still reach the game. |
| `ROCCO_ALLOC_REPORT=1` | Prints one line for each fixed step: the Roc allocations, frees and reallocations, the live blocks, and the time of `step` and `view` in microseconds. |
| `ROCCO_ASSETS=path` | Gives the path of the `assets` folder. See [Assets and Packs](assets.md). |
| `ROCCO_STORE=path` | Keeps saved values in this folder and not in the player's own. In Lockstep, Headless and Bridge runs, nothing is saved without it. See [Saving and restarting](saving.md#where-the-values-are). |
| `ROCCO_START_TIME=SECONDS,MINUTES` | Sets `started` in the Config: Unix seconds, then the offset from UTC in minutes, which you can leave out. Without it, a real clock run gets the time of the system, and the other runs get 0. |
| `ROCCO_START_FOLDER=path` | Sets `folder` in the Config to this absolute path. Without it, a real clock run gets the folder that you started the game in, and the other runs get `""`. The game still runs in the same folder. |
| `ROCCO_IMPORT_CACHE=path` | Keeps the converted textures in this folder and not in the player's own. Lockstep, Headless and Bridge runs, and runs with `ROCCO_EXIT_AFTER_FRAMES`, keep none without it. See [The Import cache](assets.md#the-import-cache). |
| `ROCCO_LOAD_WORKERS=N` | Sets the number of threads that read and decode assets for Loads, from 0 to 64. `0` does that work on the main thread. The default is the core count minus 2, from 1 to 8. A web build ignores it, and picks the number of its [Web Workers](web.md#textures-and-memory) itself. |
| `ROCCO_RUNNER=127.0.0.1:N` | The address of the Runner, for [a Link](calls.md#a-link-to-the-runner). The Runner sets it for the Editor. Do not set it yourself. |
| `ROCCO_RUNNER_TOKEN=token` | The token that goes with `ROCCO_RUNNER`. |

The host checks the values of `ROCCO_SEED`, `ROCCO_EXIT_AFTER_FRAMES`,
`ROCCO_LOCKSTEP`, `ROCCO_HEADLESS`, `ROCCO_BRIDGE`, `ROCCO_START_TIME`,
`ROCCO_START_FOLDER` and `ROCCO_LOAD_WORKERS`.
If one of them is not valid, the game prints the rule and exits with code 1. `ROCCO_DEBUG_CAMERA`,
`ROCCO_NO_GAMEPADS` and `ROCCO_ALLOC_REPORT` are on only for the value `1`.

`ROCCO_SPANS_CSV` is only for a host that an engine developer builds with
Spans. A release host stops with exit code 1 if it is set.

Engine developers can build [D3D11 GPU timestamp diagnostics](../docs/guides/d3d11-gpu-timing.md) for Windows performance checks.
Ordinary builds compile out those hooks.

[Config]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Config
[Manifest]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Manifest
[Scene]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Scene
[Input]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Input
[Launch]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Launch
[Mesh.resolve]: https://pixelsprout.dev/projects/rocco/api/mesh/#Mesh.resolve
