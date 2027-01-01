---
title: The Bridge
summary: Let a script, a CI test or an agent play a run over a localhost socket. Inject Input for N steps, read the Scene as JSON and save a screenshot.
order: 13
---

# The Bridge

A person plays a game with the keyboard and the mouse. A script, a CI test
or an agent cannot. It cannot press W, it cannot read where the player
stands, and it cannot see the result of 30 steps. A run on the real clock
also differs each time, so a check that waits a second and looks gives a
different answer on a slow machine.

The Bridge gives them a way in. The host listens on a localhost socket,
and one outside process, the Driver, sends it requests. The Driver gives
`step` its Input, asks for fixed steps, reads the Scene as JSON and saves a
screenshot. Between requests the run pauses, so the same requests always
give the same Scenes. To let a person play at normal speed, the Driver can put
the run on the Real clock with [`play`](#play-and-pause). Any number of other processes, the
[Observers](#observers), can watch the same run without changing it.

The game does not know that the Bridge exists. It gets the same calls with
the same kind of values, and nothing in the Vocabulary names the Bridge.
You do not change a game to drive it. To talk with the Driver, a game uses
a port, as the [tell](#tell) section shows.

## A first session

Start tutorial chapter 3 with the Bridge on port 7878:

```sh
cd examples/tutorial/03-moving
ROCCO_BRIDGE=7878 roc main.roc
```

The window opens and draws the first `view`. Pip's Pack loads at the top
of the first step's frame, so the first `view` draws the fallback mesh in
Pip's place. Nothing moves: the run waits for a Driver. In a second
terminal, at the repository root, walk Pip forward for a quarter of a second with `roc scripts/tools.roc bridge`:

```sh
$ export ROCCO_BRIDGE=7878
$ roc scripts/tools.roc bridge hello
{"ok":true,"protocol":30,"step_hz":120,"steps":0,"playing":false,"headless":false,"devices":false,"ends_with_driver":false,"web":false,"name":"unnamed","role":"driver","driver":"unnamed","pid":37559,"capabilities":["observers","hear","close","screenshot","play"]}
$ roc scripts/tools.roc bridge step 30 --held W
{"ok":true,"steps":30,"commands":[],"loaded":["pip"],"alloc":{"step":30,"allocs":3,"deallocs":3,"reallocs":0,"live":3,"step_us":1.1,"view_us":0.9}}
$ roc scripts/tools.roc bridge scene
{"ok":true,"steps":30,"scene":{"camera":{...},"nodes":[{"Light":{...}},{"Light":{...}},{"Draw":{"id":0,"mesh":1,...}},{"Draw":{"id":1,"mesh":5,"pos":{"x":0,"y":0,"z":-0.62499994},...}}],...},"results":{...}}
$ roc scripts/tools.roc bridge screenshot pip.png
{"ok":true,"path":".../pip.png","physical":[1920,1080],"logical":[960,540]}
$ roc scripts/tools.roc bridge quit
{"ok":true}
```

These are the replies from a real run on a Mac. The `scene` reply is
trimmed: the full reply is in the [scene](#scene) section. The `screenshot`
reply gives the full path of `pip.png`, trimmed here to `...`. The `step_us`
and `view_us` times differ from run to run.

Pip's Draw is the one with mesh 5. It starts at z 0, and after 30 steps
with W held it is at z -0.625: W walks Pip along -z at 2.5 units a second,
and the game runs 120 steps a second. The window shows Pip where `scene`
says, and `pip.png` holds the same image. After `quit`, the game exits with
code 0.

Each `bridge` call connects, sends one request, prints the reply and
disconnects. So an agent can drive a run across separate shell commands,
and the run keeps its place between them.

### From a Roc program

A Roc tool or check app can use the Driver in `scripts/lib/Driver.roc`
instead. `Driver.send!` sends one op and returns the reply line and its
value. `scripts/lib/` does not use the platform, so the app passes in
its own socket and clock. The package `scripts/io/` gives them as
`BridgeIo.io`. `scripts/tools.roc` and the check apps in
`examples/<game>/checks/` name it next to `lib` in their header, as
`io: "../../../scripts/io/main.roc"` from a check app.

```roc
import io.BridgeIo
import lib.Driver

walk! : () => Try({}, _)
walk! = || {
	bridge = Driver.connect!(BridgeIo.io, { port: 7878, wait_millis: 30_000 })?
	_ = Driver.send!(bridge, Hello({}))?
	_ = Driver.send!(bridge, Step({ count: 30, held: ["W"] }))?
	reply = Driver.send!(bridge, Scene)?
	nodes = reply.value.get("scene")?.get("nodes")?.items()?
	Stdout.line!("${nodes.len().to_str()} nodes")?
	_ = Driver.send!(bridge, Screenshot("/tmp/pip.png"))?
	_ = Driver.send!(bridge, Quit)?
	Ok({})
}
```

A reply with `"ok": false` is `Err(Refused(reply))`. `wait_millis` keeps
trying to connect while the game starts. A screenshot path must be
absolute, since the host writes the file from the game's folder.

`roc scripts/tools.roc bridge-check` drives a session like the one above
and checks it. It starts each game itself on a free port, and CI runs it on Linux
and Windows.
It first sends messages to `examples/bridge-echo` and checks that each
one comes back. It also walks Pip into a pickup in chapter 8 and checks that the `step`
reply holds the `Play` of the blip. In chapter 9, it walks Pip with the
stick of a pad and quits with Start.

### Screenshots of any example

`roc scripts/tools.roc screenshot <game> <out.png> [steps] [-- <arg>...]` saves one frame of an
example in `examples/`, such as `tutorial/04-lights`. It starts the built
game with the Bridge on a free port, runs the steps with no Input, saves the
screenshot and quits. With no step count, it runs one second of steps. The
words after `--` reach the game in `Config.args`. It
prints the `screenshot` reply. With `--web` first, it saves the frame from
the game's web page instead, as [Web runs](#web-runs) explains.

## Requests and replies

The Driver and the host talk in JSON Lines: one JSON object on each line,
in UTF-8, ending with a newline. Each request has an `op`. Each reply has
`ok`, and a reply to a failed request also has an `error`. The host answers
the requests in order, one reply for each:

```
{"op":"jump"}
{"ok":false,"error":"unknown op \"jump\""}
```

A bad request gets an error reply, and the connection stays open. A
request with a bad field changes nothing in the run.

You can try it by hand with `nc`:

```sh
nc 127.0.0.1 7878
```

Type a request and press Return to see the reply. The examples in this
section and the next ones show the request on the first line and the reply
on the second. They come from real runs of the tutorial on a Mac.

## hello

`hello` tells the Driver about the run:

```
{"op":"hello"}
{"ok":true,"protocol":30,"step_hz":120,"steps":0,"playing":false,"headless":false,"devices":false,"ends_with_driver":false,"web":false,"name":"unnamed","role":"driver","driver":"unnamed","pid":37559,"capabilities":["observers","hear","close","screenshot","play"]}
```

`protocol` is the version of the requests and replies. It goes up when a
reply changes shape, so a Driver can check it first. `step_hz` is the step
rate from the game's [Launch](launch.md), and `steps` is the count of fixed
steps the run has taken. `playing` is `true` while the run is on the Real clock
after [`play`](#play-and-pause). `headless` is `true` in a Headless run, and
`web` is `true` in a [web run](#web-runs). `pid` is the process id of the
game, and 0 in a web run.

`hello` takes a `name` for your process, a string of 1 to 64 bytes. The reply
gives it back, and `driver` is the name of the process that drives the run now.
It is `null` while nothing drives. A process that gives no name is `unnamed`.
`role` is `"driver"` or `"observer"`, as [Observers](#observers) explains. When
you leave it out, you are a Driver.

`capabilities` lists what this run can do beyond the ops that every run has.
Ignore a name that you do not know, because a later version can add one:

| Capability | Means |
|---|---|
| `observers` | The run takes Observers. A web run does not. |
| `hear` | An Observer can send `hear`. |
| `close` | The run has a window to `close`, or acts as if it has one in Headless. A web run does not. |
| `screenshot` | The run draws, so `screenshot` works. A Headless run does not. |
| `play` | The run can `play` on the Real clock. A Headless run and a web run cannot. |

`hello` also takes `devices`, `true` or `false`. With `devices` on, the
person's real keyboard, mouse, pointer and gamepads reach the game together
with your Input, as [Real devices](#real-devices) explains. The reply
echoes the setting. This exchange is from a run of bridge-echo:

```
{"op":"hello","devices":true}
{"ok":true,"protocol":30,"step_hz":120,"steps":0,"playing":false,"headless":false,"devices":true,"ends_with_driver":false,"web":false,"name":"unnamed","role":"driver","driver":"unnamed","pid":37559,"capabilities":["observers","hear","close","screenshot","play"]}
```

A `hello` without `devices` turns it off. The setting lasts while this
Driver stays connected, so a Driver that connects again starts with it
off. Leave it off in a test, so the run does not depend on the person.

### End the run with its Driver

A run normally goes on when its Driver leaves. A program that starts a game can
ask for the opposite, so that the game does not stay open without it. Send
`ends_with_driver` as `true`:

```
{"op":"hello","name":"runner","ends_with_driver":true}
{"ok":true,"protocol":30,"step_hz":120,"steps":0,"playing":false,"headless":false,"devices":false,"ends_with_driver":true,"web":false,"name":"runner","role":"driver","driver":"runner","pid":37559,"capabilities":["observers","hear","close","screenshot","play"]}
```

When your connection closes, the run ends as it does after `quit`, and the game
exits with code 0. This also works when your program crashes or gets `kill -9`,
because the system closes its connection. It works in a pause, while the run
[plays](#play-and-pause), and in a Headless run. A game that
[holds a close](input.md#hold-a-close) does not hold this one, so what the person
has not saved is lost.

The host looks at the connection once in each frame, also during the steps of a
long `step`. So the frame that runs when you leave still ends, with its steps and
with any Load that it waits for. Three things follow from how the host looks:

- Closing only your sending side counts as leaving. Keep it open until you have
  read your last reply.
- Requests that wait behind a running `step` are dropped when you leave.
- If you send more than 1 MiB of requests behind a running `step`, the host stops
  reading and sees that you left only after the last step.

A later `hello` without `ends_with_driver` turns it off, as for `devices`. The
next Driver starts with it off too. After a
[`Restart`](#saved-values-and-restart), the new run has no Driver, so connect again
and send it again. Until then, that run stays open if you leave. An Observer cannot send it, but its own
`hello` reply shows the setting of the Driver. From Roc, use
`Driver.send!(bridge, Hello({ on_leave: RunEnds }))`.

## Observers

An Observer watches a run that another process drives. An editor can stay
attached while a person or an agent plays, and a logger can print what the game
does. To become one, send `role` in the first request of the connection:

```
{"op":"hello","role":"observer","name":"editor"}
{"ok":true,"protocol":30,"step_hz":120,"steps":0,"playing":false,"headless":false,"devices":false,"ends_with_driver":false,"web":false,"name":"editor","role":"observer","driver":"agent","pid":37559,"capabilities":["observers","hear","close","screenshot","play"]}
```

A connection keeps its first role. An Observer can send `hello`, `scene`,
`stats`, `screenshot` and `hear`. The ops that change the run get an error:

```
{"op":"step"}
{"ok":false,"error":"an Observer cannot send \"step\""}
```

The host answers an Observer between frames, also while a `step` of the Driver
runs. It answers one request of each Observer in a frame. The run gives the
same Scenes with and without an Observer. A `scene` or a `screenshot` does take
some of the frame, because the host makes the reply there.

### hear

After `hear`, an Observer gets each Command that the game returns, in a line of
its own when the step ends. A Log and a Tell are Commands too:

```
{"op":"hear"}
{"ok":true}
{"event":"command","steps":31,"command":{"Log":"ready"}}
{"event":"command","steps":31,"command":{"Tell":{"port":"door","msg":"open"}}}
```

`steps` is the step that returned the Command, and `command` has the form that
the `step` reply uses. These lines have an `event` and no `ok`, so you can tell
them from a reply. They can come before or after the reply to a request that
you sent meanwhile. The first ones are from the next step.

A Frame never waits for an Observer. The host keeps the newest 1 MiB of event
lines, and an Observer that reads too slowly loses the oldest ones. It then gets
the number that it lost, in the place where they were:

```
{"event":"lost","count":212}
```

An Observer that reads none of its lines also gets no replies until it does.
Only an Observer can `hear`. The Driver reads its Commands in the `step` reply.
To get the Commands of a run that [plays](#play-and-pause), a Driver opens a
second connection as an Observer.

### Find a run

A run with the Bridge on writes `.rocco/session.json` in the game's folder,
beside its assets. An editor or an agent can read the port there:

```json
{"port":7878,"pid":37559,"driver":"agent"}
```

`driver` has the name from `hello`, and it is `null` while nothing drives. The
host writes the file again when the Driver changes, and removes it when the run
ends. If two runs share a folder, the file is for the newest one.

A game that crashes, or that you stop with Ctrl+C, leaves its file behind. To know if a file is stale, connect
to the port and compare `pid` in the `hello` reply with the file. If nothing
answers, or the numbers differ, ignore the file. The next run replaces it. Keep
`.rocco/` out of git.

## step

`step` runs fixed steps with the Input you give it, and replies once after
the last one:

```
{"op":"step","n":30,"held":["W"],"tap":["Space"],"mouse":[4,-2]}
{"ok":true,"steps":30,"commands":[],"loaded":["pip"],"alloc":{"step":30,"allocs":3,"deallocs":3,"reallocs":0,"live":3,"step_us":1.2,"view_us":0.9}}
```

`n` is the number of steps, 1 when you leave it out. `held` lists the keys
that are down for every step. `tap` lists keys pressed and let go before
the first step. `mouse` is the mouse movement `[dx, dy]` of the first step.
`gamepads` connects pads, as the [gamepads](#gamepads) section shows.
`pointer` sets the pointer, as the [pointer](#pointer) section shows.
`text` types and `paste` pastes, as the [text and paste](#text-and-paste)
section shows.
[The Input rules](#the-input-rules) say how the host turns these fields
into the Input that `step` gets.

The keys are the names from `pf.Key`, such as `"W"`, `"Space"`,
`"LeftShift"` and `"Num0"`. A name that `pf.Key` does not have fails the
request, and no step runs:

```
{"op":"step","held":["Jump"]}
{"ok":false,"error":"unknown Key \"Jump\" in \"held\""}
```

The reply gives the step count after the last step, the Commands the game
returned in these steps, the Packs whose `loaded` fired in these steps, and
the Roc heap counts of the last step. The `alloc` fields are the same as on the `ROCCO_ALLOC_REPORT` line in
[Running and debugging](running.md).

A Command is written with its Vocabulary tag. A tag with a payload is an
object with one key, and a tag with no payload is a string. So `Quit` is
`"Quit"`, `Unload("pip")` is `{"Unload":"pip"}`, a `Load` is
`{"Load":{"pack":"pip","assets":["mesh/pip"]}}`, and `Sound.play(3)` is
`{"Play":{"sound":3,"gain":1,"pitch":1,"at":"Here"}}`.

`loaded` lists the pack names in the order of their `loaded` calls. For a
`Load` from a step, the host calls `loaded` at the top of the next step's
frame, before that step runs. A frame with no step loads nothing, so a `Load`
from the last step of a request shows in the reply of the next `step`
request. A `Load` from `init` shows in the reply of the first `step`. So
a test can wait for a Pack: send `step` until `loaded` names it.

If the game returns `Quit`, the host stops at that step. It sends the
reply, with `steps` at the step that quit, and then ends the run. Chapter 6
quits on Escape, so a tap of Escape stops a `step` of 10 after one step:

```
{"op":"step","n":10,"tap":["Escape"]}
{"ok":true,"steps":1,"commands":["Quit"],"loaded":["pip"],"alloc":{"step":1,"allocs":12,"deallocs":10,"reallocs":6,"live":4,"step_us":65.6,"view_us":93.8}}
```

The host runs one step for each frame. In a window you see each step, and
the steps run as fast as the window draws, not at `step_hz`. While they
run, the host reads no other request. It reads the next one after it has
sent the reply.

### gamepads

`gamepads` is a list of pads that are connected for the steps of the
request. Each pad is an object much like a [Gamepad], with `slot`,
`held`, `tap`, `left_stick`, `right_stick`, `left_trigger` and
`right_trigger`. A field that you leave out is 0 or empty, so a pad with no
`slot` is in slot 0. This request walks Pip in chapter 9 with the left
stick halfway up:

```
{"op":"step","n":30,"gamepads":[{"slot":0,"left_stick":[0,0.5]}]}
{"ok":true,"steps":30,"commands":[],"loaded":["pip"],"alloc":{"step":30,"allocs":15,"deallocs":15,"reallocs":6,"live":12,"step_us":23.1,"view_us":24.0}}
```

After it, `scene` has Pip at z `-0.31249997`, half of the `-0.625` that W
gives in 30 steps.

- `held` and `tap` take the names from `pf.GamepadButton`, such as
  `"South"`, `"Start"` and `"DpadUp"`. They work as the `held` and `tap` of the keys.
- `left_stick` and `right_stick` are `[x, y]`, with `+y` up, for every
  step. Each must be inside the unit disc.
- `left_trigger` and `right_trigger` are numbers from 0 to 1, for every
  step.
- Two pads cannot have the same `slot`.

A request with no `gamepads` has no pad connected. So a pad stays
connected only while each request lists it. A bad pad fails the request,
and no step runs:

```
{"op":"step","gamepads":[{"left_stick":[1,1]}]}
{"ok":false,"error":"\"left_stick\" must be [x, y] inside the unit disc"}
```

The `step` reply does not repeat the pads or the keys back.
[Gamepads](gamepad.md) explains how a game reads a Gamepad.

### pointer

`pointer` is an object much like `Input.pointer`, with `x`, `y`, `inside`,
`held`, `tap` and `wheel`. `x` and `y` are in logical window pixels, the
unit of the UI, and you must give both. `inside` is `true` when you leave
it out. `held` and `tap` take the names from `pf.MouseButton`: `"Left"`,
`"Right"` and `"Middle"`. `wheel` is `[dx, dy]`, in the first step only.

bridge-echo has a button with id 7 at its top right, and Tells `click` when
a left click on it ends. A step with the pointer over the button, then a
step that taps Left there, gives the Tell:

```
{"op":"step","pointer":{"x":884,"y":36}}
{"ok":true,"steps":1,"commands":[],"loaded":[],"alloc":{"step":1,"allocs":3,"deallocs":2,"reallocs":0,"live":5,"step_us":3.5,"view_us":3.2}}
{"op":"step","pointer":{"x":884,"y":36,"tap":["Left"]}}
{"ok":true,"steps":2,"commands":[{"Tell":{"port":"click","msg":"7"}}],"loaded":[],"alloc":{"step":2,"allocs":6,"deallocs":8,"reallocs":0,"live":5,"step_us":6.1,"view_us":9.8}}
```

The first step is needed: a game sees the Panels under the pointer one step
after the pointer moves there, in `results.ui.over`. The [scene](#scene)
reply shows them.

A request with no `pointer` puts the pointer outside the window with no
button held, so a button held in the request before is released. With
`devices` on, the real pointer takes its place. A bad
pointer fails the request, and no step runs:

```
{"op":"step","pointer":{"x":1,"y":2,"held":["Back"]}}
{"ok":false,"error":"unknown MouseButton \"Back\" in \"held\""}
```

### text and paste

`text` is a string that the game gets in `Input.text`, and `paste` is a string
that it gets in `Input.pastes`. Both arrive in the first step of the request.
They need no keyboard and no clipboard. bridge-echo Tells what it gets, in a
Headless run too:

```
{"op":"step","text":"hé","paste":"two\nlines"}
{"ok":true,"steps":1,"commands":[{"Tell":{"port":"typed","msg":"hé"}},{"Tell":{"port":"paste","msg":"two\nlines"}}],"loaded":[],"alloc":{"step":1,"allocs":13,"deallocs":10,"reallocs":0,"live":7,"step_us":36.2,"view_us":49.6}}
```

`text` cannot hold control characters, because a keyboard gives none to the
game. Put Enter in `tap`. A `paste` can hold line breaks and tabs. A `paste` of
more than 65,536 bytes gives the game `TooLarge`, and an empty `paste` is a
paste of no text.

A `Copy` that the game returns shows in the reply as `{"Copy":"text"}`. With
`devices` off it does not reach the system clipboard, so a test never changes
what you copied, and the next step gets `Copied`. In a Headless run that is so
too. bridge-echo copies the last line that it heard on Ctrl+C:

```
{"op":"step","held":["LeftControl"],"tap":["C"]}
{"ok":true,"steps":3,"commands":[{"Copy":"heard"}],"loaded":[],"alloc":{"step":3,"allocs":15,"deallocs":15,"reallocs":0,"live":9,"step_us":20.3,"view_us":19.2}}
```

### Saved values and Restart

A Bridge run saves nothing on its own, so a test never changes the player's
values. A `SaveValue` shows in the reply with its key and value, and the next
step gets `Saved`. To test what the next run reads, start the game with
[`ROCCO_STORE`](running.md#the-rocco_-variables) set to an empty folder.

After a `Restart`, the reply arrives and the host closes the connection. The
game starts again with the same port, so connect again and say hello. The old
game can still take a connection while it closes. If `hello` gets no reply, try
again. On macOS and Linux the process keeps its id. On Windows the first process
ends with exit code 0, and the game goes on in a new one.

A `CheckFolder` gets its answer in the next step, because a Bridge run waits for
it. A `MakeProject` in a Bridge run makes real files, so send it a scratch
folder.

### The folder dialog

A `ChooseFolder` opens no dialog in a Bridge run, also with `devices` on. The
game waits for your answer, and it keeps running until you give one. Send
`choice` with a `step`, and the first step of the request gets it in
`Input.choices`. bridge-echo asks for a folder when you `tell` its `choose` port:

```
{"op":"tell","port":"choose","msg":"Open a project"}
{"op":"step"}
{"op":"step","choice":{"Chosen":"/home/pip/games"}}
```

The other choices are `"Cancelled"`, `"NotUtf8"` and
`{"NotAvailable":"no portal"}`. If the game did not ask, the request fails and no
step runs. See
[Let the player choose a folder](saving.md#let-the-player-choose-a-folder).

### The Link

When an app has [a Link to the Runner](calls.md#a-link-to-the-runner), what the
Runner sends depends on the moment. So the `step` reply records it. `link` has one
entry for each step that got something, with the same names as `Input` and the
QueryResults:

```
{"op":"step"}
{"ok":true,"steps":7,"commands":[],"loaded":[],"link":[{"step":7,"links":["Opened"],"ports":[{"port":"runner","msg":"{\"ok\":true}"}],"port_bytes":[{"port":"runner","bytes":"AP8="}]}],"alloc":{...}}
```

`bytes` is base64. A reply with nothing from the Link has no `link` field, and a
run that [plays](#play-and-pause) records nothing.

To run the same steps again with no Runner, give each entry back. Send `link` with
the `step` request that runs the step of the entry, and the first step of the
request gets it. You can also write entries yourself, to play the Runner in a test:

```
{"op":"step","link":{}}
{"op":"step","link":{"links":["Opened"],"ports":[{"port":"runner","msg":"{\"ok\":true}"}]}}
```

After the first `link`, the host opens no connection in this run, and you are the
Runner until the end. So send `link`, with `{}` if you have no entry yet, no later
than the step after the one that asks for the Link. A later one fails if the host
has reached a real Runner, and without a Runner the app has its `Failed` by then.
The host ignores the `step` in an entry. What the app sends to the Runner is in
`commands`, as each Command is.

## play and pause

Steps run as fast as the window draws, so a person cannot play the game at its
normal speed with `step`. `play` puts the run on the Real clock, where it moves
as it does with no Bridge. `pause` stops it:

```
{"op":"play"}
{"ok":true,"steps":0}
{"op":"pause"}
{"ok":true,"steps":253}
```

Each reply comes at once, and `steps` is the step count at that moment. To give
the keyboard, the mouse and the gamepads to the person, send `hello` with
`devices` on first. They are the only Input of a playing run, and with `devices`
off the game gets none.

In a pause, `step` works as in any Bridge run. While the run plays, it fails:

```
{"op":"step"}
{"ok":false,"error":"the run plays, so pause it before a step"}
```

The other ops work in both. An Observer cannot send `play` or `pause`, but
`playing` in its `hello` reply shows which one the run is in.

To the person, the game stands still in a pause. So the host drops the taps, the
clicks, the text and the mouse movement of the real devices there. A key that the
person still holds at the next step is Held, and not Pressed. The pause ends when
the next `step` or `play` arrives, so a tap while the steps of a request run does
reach the game. The host drops them only after a `play`. In a run that never got one, the next step takes them, as
[Real devices](#real-devices) explains.

No reply lists the Commands and the `loaded` Packs of a playing run. The next
`step` reply has only what its own steps gave. To get the Commands, open a second
connection as an [Observer](#observers) and send [`hear`](#hear).

The run pauses when the Driver that sent `play` disconnects, so keep the
connection open. That is why the `bridge` tool has no `play`. From Roc, use
`Driver.send!(bridge, Play)`.

A playing run depends on the time and on the person, so it does not repeat. Use
`step` in a test. As in any Bridge run, the game
[saves nothing](#saved-values-and-restart) unless `ROCCO_STORE` is set, and
[the folder dialog](#the-folder-dialog) stays closed. vsync is off, so the image
can tear on Windows and Linux.

A playing run does not wait for a Load or a `CheckFolder`, just as a run with no
Bridge does not. The answer comes in a later step.

## scene

`scene` replies with the Scene of the last step, the one the window shows,
and the QueryResults that the next `step` gives the game. This is the full
reply from chapter 3 after the 30 steps of the `step` example above. The
host sends it on one line, and it is split into lines here:

```
{"op":"scene"}
{"ok":true,"steps":30,
 "scene":{"camera":{"eye":{"x":0,"y":3.6,"z":4.8},"target":{"x":0,"y":0,"z":0.3},"up":{"x":0,"y":1,"z":0},"fov_y":1.047},
  "nodes":[{"Light":{"Ambient":{"r":0.3,"g":0.3,"b":0.3}}},
   {"Light":{"Directional":{"dir":{"x":-0.4,"y":-0.8,"z":-0.45},"color":{"r":4,"g":4,"b":4},"shadow":false}}},
   {"Draw":{"id":0,"mesh":1,"pos":{"x":0,"y":-0.1,"z":0},"scale":{"x":6,"y":0.2,"z":6},"rot":{"x":0,"y":0,"z":0,"w":1},"scale_rot":{"x":0,"y":0,"z":0,"w":1},"tint":{"r":0.12,"g":0.25,"b":0.1},"glow":{"r":0,"g":0,"b":0},"casts_shadow":true,"pose":{"clip":0,"time":0,"fade_clip":0,"fade_time":0,"fade":0},"ground":{"feet":[]}}},
   {"Draw":{"id":1,"mesh":5,"pos":{"x":0,"y":0,"z":-0.62499994},"scale":{"x":1,"y":1,"z":1},"rot":{"x":0,"y":1,"z":0,"w":-4.3711392e-08},"scale_rot":{"x":0,"y":0,"z":0,"w":1},"tint":{"r":1,"g":1,"b":1},"glow":{"r":0,"g":0,"b":0},"casts_shadow":true,"pose":{"clip":0,"time":0,"fade_clip":0,"fade_time":0,"fade":0},"ground":{"feet":[]}}}],
  "cursor":"Free","holds_close":false,
  "environment":{"sky":0,"sky_blend":{"to":0,"amount":0},"clear":{"r":0,"g":0,"b":0},"tone_map":"Aces","exposure":1,
   "fog":{"color":{"r":0.5,"g":0.5,"b":0.5},"start":10,"end":50,"amount":0,"sky":0},"bloom":{"strength":0,"threshold":2,"knee":0.5}},
  "shadow":{"distance":0,"normal_bias":0.05,"depth_bias":0,"distribution":0.5,"blend":0.1,"filter":"Pcf3"},
  "ui":[],"queries":[],"debug":{"lines":[],"texts":[],"colliders":false},"small_scenes":[]},
 "results":{"contacts":[],"rays":[],"overlaps":[],"draw_rays":[],"ports":[],"port_bytes":[],"ui":{"over":[],"corner":{"x":0,"y":0},"scroll":[],"drawn":[]}}}
```

The fields and the tags have the names you use in the game, from the
Vocabulary: `scale_rot`, `{"Light":{"Directional":{...}}}`, `"Free"`. Tags
follow the same rule as the Commands in `step`. Each number is the
shortest one that reads back as the same `F32`, so Pip's z is
`-0.62499994`, not `-0.625`.

The `nodes` field mirrors the tree of Nodes that the game wrote, with each
Pose local to its Group, as the game wrote it. A Group is an object with
its `id`, its `pose` and its `children`, and each child is a Node in the
same form:

```
{"Group":{"id":0,"pose":{"pos":{"x":1,"y":0,"z":2},"rot":{"x":0,"y":0.38268343,"z":0,"w":0.9238795}},
  "children":[{"Draw":{"id":0,...}},{"Collider":{"id":0,...}},{"Draw":{"id":40,...}}]}}
```

The leaves are `{"Draw":{...}}`, `{"Light":{...}}` and
`{"Collider":{...}}`. The reply does not give world Poses. To find where a
child is in the world, compose the Poses down the tree yourself, with the
rule of `Pose.compose` in `packages/linalg`: the world `pos` is the
parent's `pos` plus the child's `pos` turned by the parent's `rot`, and the
world `rot` is the parent's `rot` times the child's `rot`. Queries and
`results` are in world space already.

A placed Prefab shows as the game sent it, not expanded: its `id`, the
`prefab` id from the Manifest, its `pose`, its `scale` and its `changes`.
A `Hide` holds its Path. A `Replace` holds its `path` and its `node`:

```
{"Prefab":{"id":40,"prefab":5,"pose":{"pos":{"x":5,"y":0,"z":0},"rot":{"x":0,"y":0,"z":0,"w":1}},"scale":{"x":1,"y":1,"z":1},
  "changes":[{"Hide":[2]},{"Replace":{"path":[1],"node":{"Draw":{"id":0,...}}}}]}}
```

The host draws it as a Group with the id `Prefab.node_id(id, [])` whose
children are the Prefab's nodes. Those nodes are not in the reply.

A Scene with Colliders and Queries gives `results` rows. In chapter 6, Pip
touches the pickup with id 5 after 27 steps with W held. This reply is
trimmed to the `queries` and the `results`:

```
{"op":"step","n":27,"held":["W"]}
{"ok":true,"steps":27,"commands":[],"loaded":["pip"],"alloc":{"step":27,"allocs":8,"deallocs":7,"reallocs":3,"live":6,"step_us":1.8,"view_us":8.0}}
{"op":"scene"}
{"ok":true,"steps":27,"scene":{...,"queries":[{"ContactsOf":1}]},"results":{"contacts":[{"a":1,"b":5,"normal":{"x":0.82404196,"y":0,"z":-0.5665287},"depth":0.00729388}],"rays":[],"overlaps":[],"draw_rays":[],"ports":[],"port_bytes":[],"ui":{"over":[],"corner":{"x":0,"y":0},"scroll":[],"drawn":[]}}}
```

The game sees this Contact in its next step, and the pickup's Draw is then
gone from `nodes`.

The `ui` field mirrors the UI tree that the game wrote. A `Panel` is an
object with its `config` and its `children`, and each child is a `Panel` or a
`Text` in the same form. In chapter 7, after one step, the HUD is two root
Panels with one Text each. This reply is trimmed to the `ui`, and split into
lines:

```
{"op":"scene"}
{"ok":true,"steps":1,"scene":{...,"ui":[
  {"Panel":{"config":{"id":0,"width":{"Fit":{"min":0,"max":0}},"height":{"Fit":{"min":0,"max":0}},"pad":{"left":8,"right":8,"top":8,"bottom":8},"gap":0,"direction":"Row","child_align":{"x":"Start","y":"Start"},"background":{"r":0,"g":0,"b":0,"a":0.5},"radius":8,"border":{"width":0,"color":{"r":0,"g":0,"b":0,"a":0}},"overflow":"Visible","floating":{"Float":{"to":"Window","attach":"LeftTop","on":"LeftTop","offset":{"x":16,"y":16}}},"image":"NoImage"},
          "children":[{"Text":{"str":"Pickups: 0 / 5","size":24,"color":{"r":1,"g":1,"b":1,"a":1},"wrap":"None","font":"AtkinsonHyperlegible"}}]}},
  {"Panel":{"config":{...,"floating":{"Float":{"to":"Window","attach":"CenterBottom","on":"CenterBottom","offset":{"x":0,"y":-16}}},"image":"NoImage"},
          "children":[{"Text":{"str":"Collect every pickup.","size":24,"color":{"r":1,"g":1,"b":1,"a":1},"wrap":"None","font":"AtkinsonHyperlegible"}}]}}],...},...}
```

To find a string in the HUD, walk `children` down from each root, as a Roc
test matches the tree with a pattern.

`results.ui` holds the tagged Panels under the pointer of the last step, in
`over`, the top-left corner of the first of them, in `corner`, and the sizes
of the tagged Scroll Panels, in `scroll`. The ids of the
[Small Scenes](scene.md#small-scenes) whose picture is ready are in `drawn`.
After the first step of the [pointer](#pointer) example, bridge-echo's results are:

```
{"op":"scene"}
{"ok":true,"steps":1,"scene":{...},"results":{"contacts":[],"rays":[],"overlaps":[],"draw_rays":[],"ports":[],"port_bytes":[],"ui":{"over":[7],"corner":{"x":824,"y":16},"scroll":[{"id":9,"view":{"width":200,"height":100},"content":{"width":200,"height":200}}],"drawn":[]}}}
```

The `debug` field holds the [debug drawing](scene.md#debug-drawing) of the
Scene as the game wrote it. The reply does not list the lines that the host
makes for the Colliders:

```
"debug":{"lines":[{"from":{"x":0,"y":1,"z":0},"to":{"x":3,"y":1,"z":0},"color":{"r":1,"g":0.8,"b":0,"a":1},"depth":"Tested"}],
  "texts":[{"str":"sentry","pos":{"x":0,"y":1.6,"z":0},"size":16,"color":{"r":1,"g":1,"b":1,"a":1}}],"colliders":true}
```

## tell

`tell` sends the game a message on a port. A port is a named channel
between the game and a Driver, and the game names it with a `Str`. The host
queues the message and replies with `queued`, the count of messages that
wait on that port:

```
{"op":"tell","port":"echo","msg":"hi"}
{"ok":true,"queued":1}
```

The game reads a port only while it Listens on it. To Listen, put
`Port.listen("echo")` in `Scene.queries` in each `view`. In `step`,
`Port.messages(results, "echo")` gives the messages of the port, in the
order the host got them. To send a message back, return
`Port.tell("echo", msg)` as a Command. The host does not act on a `Tell`.
It writes it in `commands` in the `step` reply, as it writes every Command.

A `Log("text")` Command arrives in `commands` the same way, as
`{"Log":"text"}`, and the host also prints it to stderr as `game: text`.
The reply carries every Log. Only stderr stops at 32 lines per step. A Log
that `init` returns goes to stderr only, because no step reply holds it.
bridge-echo Logs each pick, so a click on its cube gives
`{"Log":"picked 1"}` next to the pick Tell.

The host moves the queued messages into the QueryResults of the next step
that runs. It checks them against the Queries of the Scene that the window
shows, the one that `scene` returns. If no Query there Listens on a
port, the host drops the messages of that port. It prints one line for
each port the first time:

```
the port "nobody" has no Listen, so its messages are dropped
```

So a `tell` that arrives between two `step` requests reaches the first
step of the second request. A queued message stays in the host when the
Driver disconnects, and the next Driver's `step` delivers it. The queue is
not in `scene`: the `ports` of its `results` stay empty, because the host
fills them only when the step runs.

The queue holds at most 4 MiB of port names and messages. A `tell` past
that gets the error `the port queue is full` and queues nothing. A `step`
empties the queue, so the next `tell` works again. One request is at most
128 MiB, so one `tell` can already be too long for the queue.

`examples/bridge-echo` is the smallest game that uses a port. It Listens on
`echo` in each `view`, reads the messages in `step` and Tells each one back
on `echo`. Two `tell` requests and one `step` give this exchange in a
Headless run:

```
{"op":"tell","port":"echo","msg":"hi"}
{"ok":true,"queued":1}
{"op":"tell","port":"echo","msg":"again"}
{"ok":true,"queued":2}
{"op":"step"}
{"ok":true,"steps":1,"commands":[{"Tell":{"port":"echo","msg":"hi"}},{"Tell":{"port":"echo","msg":"again"}}],"loaded":[],"alloc":{"step":1,"allocs":7,"deallocs":4,"reallocs":0,"live":6,"step_us":8.5,"view_us":16.1}}
```

A message is any string, and the empty string is a message too. It comes
back byte for byte, with its newlines, quotes, tabs and non-ASCII
characters.

## screenshot

`screenshot` saves the last frame the window drew as a PNG:

```
{"op":"screenshot","path":"pip.png"}
{"ok":true,"path":"pip.png","physical":[1920,1080],"logical":[960,540]}
```

The host writes the file itself, so a relative `path` is relative to the
folder the game runs in. This example wrote
`examples/tutorial/03-moving/pip.png`. Send an absolute path when the
Driver runs somewhere else. The `bridge` tool does this for you. The reply gives
the path back as you sent it.

The image has the window's physical pixels. `logical` is the size in the
window's own units, the size in the Launch. On a high-DPI display,
`physical` is larger: the two sizes differ by the display's scale, 2 on
most Mac screens and 1 under xvfb and on the CI runners. The PNG is opaque,
as the window is.

While no steps are owed, the window draws the Scene that `scene` returns,
so the screenshot shows it too. The host draws the first frame before it
reads any request, so a `screenshot` straight after `hello` shows the first
`view`.

A path the host cannot write, such as one in a missing folder, gets an
error, and the run goes on:

```
{"op":"screenshot","path":"/no/such/folder/pip.png"}
{"ok":false,"error":"the host cannot write \"/no/such/folder/pip.png\": file does not exist"}
```

A Headless run draws nothing, so it replies with an error there:

```
{"op":"screenshot","path":"/tmp/x.png"}
{"ok":false,"error":"a Headless run draws no image to screenshot"}
```

## quit

`quit` ends the run as a `Quit` Command does:

```
{"op":"quit"}
{"ok":true}
```

The host sends the reply, then exits with code 0. It does not answer the
requests that come after `quit`. A [web run](#web-runs) ends the page's
run instead, and the tab stays open.

## close

`close` closes the window as a person does with its close button. Use it to
test a game that [holds a close](input.md#hold-a-close). It works with
`devices` off and in a Headless run too:

```
{"op":"close"}
{"ok":true,"held":true}
```

With `held` true, the Scene that shows has `holds_close`, so the run goes on
and the next `step` gets `Input.close_asked`. With `held` false, the window
closes at once, and the run ends as it does after `quit`.

A web page has no window to close, so there the op gives an error.

## inject

`inject` is a test op. It feeds events to the real devices, as the window
does when a person types or clicks, so a check can click a button with no
OS input. It needs `devices` on in `hello`. The Agent Town relay does not
use it.

In bridge-echo, a move over the button, a step, then a click and a step
give the click Tell, through the same merge as a person's real click:

```
{"op":"inject","events":[{"type":"mouse_move","x":884,"y":36}]}
{"ok":true,"events":1}
{"op":"step"}
{"ok":true,"steps":1,"commands":[],"loaded":[],"alloc":{"step":1,"allocs":3,"deallocs":2,"reallocs":0,"live":5,"step_us":3.7,"view_us":3.5}}
{"op":"inject","events":[{"type":"mouse_down","button":"Left"},{"type":"mouse_up","button":"Left"}]}
{"ok":true,"events":2}
{"op":"step"}
{"ok":true,"steps":2,"commands":[{"Tell":{"port":"click","msg":"7"}}],"loaded":[],"alloc":{"step":2,"allocs":6,"deallocs":8,"reallocs":0,"live":5,"step_us":5.2,"view_us":8.3}}
```

`events` is a list of objects, each with a `type`:

- `{"type":"key_down","key":"W"}` and `{"type":"key_up","key":"W"}`, with
  a name from `pf.Key`.
- `{"type":"mouse_move","x":884,"y":36}`, in logical window pixels. The
  host multiplies them by the dpi of the last frame, as the window gives
  physical pixels. A move adds no mouse movement.
- `{"type":"mouse_down","button":"Left"}` and
  `{"type":"mouse_up","button":"Left"}`, with a name from `pf.MouseButton`.
- `{"type":"text","text":"hi"}` types, and `{"type":"paste","text":"hi"}`
  pastes that text. Neither reads the system clipboard.

The host reads every event first. If one is bad, it feeds none. The reply
gives the count of events. With `devices` off, `inject` fails:

```
{"op":"inject","events":[{"type":"key_down","key":"W"}]}
{"ok":false,"error":"inject needs devices on in hello"}
```

## The Input rules

While the Bridge is on, `step` gets its Input from the Driver only. The
real keyboard, mouse and gamepads do not reach the game unless the Driver
turns devices on, so a run does not depend on where the mouse is or which
pads are plugged in. The debug camera
still reads the keyboard and the mouse, so you can fly it with
`ROCCO_DEBUG_CAMERA=1` while a Driver plays.

The host builds the Input of each step from the `step` request:

- **Held**: the keys in `held`, in every step of the request. A field you
  leave out means none, so a `step` with no `held` lets go of every key.
- **Pressed**: a key in `held` that was not held in the step before, as
  with a real keyboard. A key in `tap` is also Pressed, but only in the
  first step, and it is not Held.
- **Mouse**: the `mouse` movement, in the first step only. The other steps
  get no movement.
- **Gamepads**: one Gamepad for each pad in `gamepads`, in every step of
  the request, in slot order. Each pad's buttons follow the rules of Held
  and Pressed above, by slot. The sticks and the triggers are the same in
  every step.
- **Pointer**: the `pointer` position, `inside` and `held` buttons, in
  every step of the request. Pressed and Released follow `held` across
  steps, as the keys do. A button in `tap` is Pressed and Released in the
  first step, and is not Held. The `wheel` is in the first step only. A
  position outside the window gives `inside: false`. A request with no
  `pointer` gives a pointer that is not inside, at (0, 0), with no button
  held, unless devices are on.
- **Text and paste**: the `text` and the `paste`, in the first step only.
- **Window**: not in the request. A Headless run gets the Launch width and
  height. A windowed run gets the size of its window in logical pixels.

A Bridge pad differs from a real pad in three ways:

- A pad that was absent in the step before held nothing, so its held
  buttons are pressed in its first step. A real pad that connects with a
  button down holds it but does not press it.
- The Bridge applies no dead zone. `step` gets the sticks and the triggers
  as the request gives them, so `[0, 0.5]` is 0.5. A real stick pushed
  halfway reads less, because the dead zone takes the first 0.2 of its
  travel.
- A stick outside the unit disc fails the request. The host pulls a real
  stick there back to the edge of the disc.

Pressed follows the steps, not the requests. If one request holds W and the
next one holds W too, W is Pressed only in the first step of the first
request. If a request in between leaves `held` out, W is Pressed again.

The run remembers the held keys, not the Driver. A Driver that connects
after another one left gets the held keys of the last step that ran. So if
the last `step` held W, and the new Driver's first `step` holds W too, W is
not Pressed. To press it, send a `step` without W first, or put W in `tap`.
This is also why it does not matter that each `bridge` call connects
again.

So to walk, put the key in `held`. To jump once, put Space in `tap`, or
start a `held` of Space after a step where it was not held.

The same holds for the buttons of a pad. Chapter 9 quits on Start. A pad
in slot 2 that was absent in the step before, with Start in `held`,
presses Start, so the game quits at the first step of the request. This
run had taken 31 steps before it:

```
{"op":"step","n":10,"gamepads":[{"slot":2,"held":["Start"]}]}
{"ok":true,"steps":32,"commands":["Quit"],"loaded":[],"alloc":{"step":32,"allocs":18,"deallocs":18,"reallocs":6,"live":12,"step_us":19.5,"view_us":22.5}}
```

## Real devices

A Driver that sends `{"op":"hello","devices":true}` lets the person at the
window play along. The host then merges the real devices with the `step`
request, step by step:

- **Keys**: a key is Held when the request holds it or the real keyboard
  does. Pressed follows from that union, so a key held by both is Pressed
  once, and it stays Held until both let go.
- **A real tap**: a real key that goes down and up between two steps is
  Pressed in the next step, if it was not Held in the step before.
- **Mouse**: the real mouse movement adds to the request's `mouse`.
- **Gamepads**: a pad in the request replaces the real pad in its slot. A
  real pad in another slot reaches the game as it would with no Bridge,
  with its own rules.
- **Pointer**: a request `pointer` replaces the real position, `inside` and
  wheel for that step. Without one, the real pointer passes through. The
  buttons merge like keys: Held is the union, and Pressed and Released
  follow from it. A real click between two steps is Pressed and Released
  in the next step.

- **Text and paste**: the request's `text` comes before the text that the
  person typed, and its `paste` before the person's pastes. A `Copy` from the
  game reaches the system clipboard, because the person can press its keys.
  With `devices` off, the host does not read or write the system clipboard.

- **The close button**: a close by the person reaches the game if the Scene
  [holds it](input.md#hold-a-close). With `devices` off, the close button and
  Quit in the Dock always end the run.

While the run pauses, the real devices keep what happens. The next step
takes the real taps and clicks, and the whole mouse movement of the pause. After
a [`play`](#play-and-pause), a pause drops them instead.
When the window loses focus, the real keys, pad buttons and mouse buttons
let go, and the request's Input still arrives.

To let a person play while a Driver steps the run, say hello with devices
on and step on the same connection:

```sh
roc scripts/tools.roc bridge --devices step 600
```

The real devices reach the game during those 600 steps.

## The lifecycle

1. The host reads `ROCCO_BRIDGE` and opens its socket on `127.0.0.1`
   before it calls `launch`. If another process already uses the port, the
   host prints the error and exits with code 1. It does not start a normal
   run. The error looks like
   `ROCCO_BRIDGE=7878: the host cannot listen on 127.0.0.1:7878: Address_In_Use`.
2. The host runs `launch` and `init`, opens the window and draws the first
   `view`.
3. The run waits for a Driver. It is Lockstep that pauses: each frame runs
   one fixed step while the Driver is owed steps, and no step otherwise.
   Only [`play`](#play-and-pause) puts it on the Real clock.
   The window keeps drawing while the run waits, but no faster than about
   60 frames a second.
4. A Driver connects and sends requests. The host answers them one at a
   time, between frames.
5. When the Driver disconnects, the run stays where it is, and the host
   waits for the next Driver. If the
   run was playing, it pauses. If the Driver leaves while a `step` runs, the
   host runs the rest of the steps, and nobody gets the reply. A Driver that
   sent [`ends_with_driver`](#end-the-run-with-its-driver) ends the run instead.
6. The run ends on `quit`, on a `Quit` from the game or when you close the
   window. A [`close`](#close) that the game does not hold ends it too. The
   game exits with code 0.

The host talks to one Driver at a time. A second Driver can connect, but
the host answers it only after the first one has gone. If it gives up and
closes its connection before that, its requests do nothing. If you do not want
to wait, send `"role":"driver"` in your first `hello`. You then get an error at
once when another process drives, and you can still become an
[Observer](#observers) on the same connection:

```
{"op":"hello","role":"driver","name":"bot"}
{"ok":false,"error":"\"agent\" drives this run"}
```

In Headless the host blocks on the socket while no steps are owed, so it
needs no `ROCCO_EXIT_AFTER_FRAMES`:

```sh
ROCCO_HEADLESS=1 ROCCO_BRIDGE=7878 roc main.roc
```

A Headless run takes one frame for each step, and draws nothing.

## Web runs

A web page cannot listen on a socket, so a [web build](web.md) connects
out instead. A Relay sits between the page and the Driver:

```sh
roc scripts/tools.roc bridge relay --port 7878
```

The Relay listens on one port. The page connects to it with a WebSocket,
and each Driver connects to the same port with JSON Lines, as it would to
a native run. The Relay passes each request to the page and each reply
back, so every `bridge` command and every Driver works unchanged. The
Relay runs until it passes on the reply to `quit`.

Open the page with `?bridge=` and the Relay's port, such as
`http://127.0.0.1:8000/index.html?bridge=7878`. The page tries to connect
every quarter second until the Relay answers. Until then, it shows the
first frame and runs no steps, as a native run with no Driver does. The
page turns the Bridge on only when it was served from `localhost` or
`127.0.0.1`. A page on itch.io or any other host ignores `?bridge` and
never opens a connection, so the same build is safe to upload.

The Relay serves one page and one Driver at a time. When a new page
connects, such as after a reload, it replaces the old one and its run
starts again at step 0. The old page stops trying to connect, so two open
tabs do not take turns. Reload a page to give it the Relay back. If the page goes away while a request waits for
its reply, the Driver gets the error
`the page closed before it replied`. A request that arrives while no page
is connected waits until one connects.

A page cannot write a file, so `screenshot` works a little differently
inside. The page reads the frame back from the GPU, which takes until
after the frame, and sends the PNG to the Relay. The Relay writes the file
at `path`, and the Driver gets the same reply as in a native run. The page
draws nothing until the PNG has left, so a slow frame can't hold it back. Send an
absolute path, as the `bridge` tool does, because the Relay writes it from its
own folder.

`quit` and a `Quit` Command from the game end a web run in the same way.
The page sends any reply it owes, stops drawing, shuts the engine down and
dispatches a `rocco:quit` event on `window`. What the player sees next is
up to the page. The default page shows that the game has ended, with a
button that loads the page again.

`roc scripts/tools.roc screenshot --web <game> <out.png> [steps]` does all of this
for you. It needs the page from `roc scripts/build.roc web <game>`. It
starts a Relay, a static server and Chrome on the page with `?bridge`,
then makes the same Bridge calls as a native screenshot. Chrome opens a
window at 960 by 540, and `CHROME_WINDOW` changes that size. Chrome's log,
with the page's console, goes to `chrome.log` beside the PNG. On macOS,
headless Chrome stops drawing after the first frame, so the window must
stay open. CI adds `--headless` on Linux, as [Web builds](web.md#the-bridge)
shows.

Five things differ from a native run:

- `devices` stays on until the page connects again, because the page
  cannot see a Driver come and go behind the Relay. Send `hello` without
  `devices` to turn it off.
- It refuses [`ends_with_driver`](#end-the-run-with-its-driver), for the same
  reason.
- `ROCCO_EXIT_AFTER_FRAMES` and the other switches do nothing, because a
  page has no environment.
- It takes no [Observers](#observers) and writes no `session.json`, because the
  Relay serves one Driver at a time.
- It cannot [`play`](#play-and-pause), because nothing could hear its Commands.

## Limits

- The host listens on `127.0.0.1` only. A Driver or an Observer on another
  machine cannot connect.
- The Driver sends the game a message with `tell`, or with the `link` of a
  `step`, on a port that the game Listens on. The game sends one back only as a `Tell` Command,
  which the Driver reads in the `step` reply.
- `step` runs at least one step. To read the Scene without a step, send
  `scene`.
- A request longer than 128 MiB gets the error
  `the request is longer than 128 MiB`. Only the record of [a Link](#the-link)
  comes near that.
- A screenshot's size depends on the display's scale. Compare `logical`
  with the Launch window size, and the PNG with `physical`.
- With `ROCCO_EXIT_AFTER_FRAMES`, a windowed Bridge run still stops after
  that many frames, and it counts the frames where it waits. If the frames
  run out during a `step`, the host sends the reply with the steps it ran,
  then ends the run. Leave it unset when a Driver ends the run.
- A Scene whose `cursor` is `Locked` still locks the real mouse in the
  window. With devices on, the locked real pointer is not `inside`.
- On macOS, with devices on, hover reaches only the focused window, and the
  first click on a window that is not focused only focuses it. Click again
  to reach the game. sokol's view works this way, and ADR 0021 accepts it.
- A Driver that leaves during a `step` with devices on keeps the real
  devices for the rest of that request's steps. The host sees that it left
  only at its next read, unless the Driver sent
  [`ends_with_driver`](#end-the-run-with-its-driver).
- The ops `ask` and `listen` are kept for a later version. Today they
  reply `{"ok":false,"error":"not yet"}`. A game's `Tell` arrives in the
  `step` reply, so no `listen` op is needed.

## Reference

### Requests

| Op | Fields | Reply fields |
|---|---|---|
| `hello` | `name`, `role`, `devices`, `ends_with_driver`, each optional | `protocol`, `step_hz`, `steps`, `playing`, `headless`, `devices`, `ends_with_driver`, `web`, `name`, `role`, `driver`, `pid`, `capabilities` |
| `step` | `n`, `held`, `tap`, `mouse`, `gamepads`, `pointer`, `text`, `paste`, `choice`, `link`, each optional | `steps`, `commands`, `loaded`, `link`, `alloc` |
| `play`, `pause` | none | `steps` |
| `scene` | none | `steps`, `scene`, `results` |
| `screenshot` | `path` | `path`, `physical`, `logical` |
| `tell` | `port`, `msg` | `queued` |
| `close` | none | `held` |
| `inject` | `events` | `events` |
| `hear` | none | none. Event lines follow. |
| `quit` | none | none |

### Fields

| Field | Means |
|---|---|
| `protocol` | The version of the requests and replies. Today it is 30. |
| `name` | The name of your process, a string of 1 to 64 bytes. The default is `unnamed`. |
| `role` | `"driver"` or `"observer"`. The first request of a connection decides it, and the default is `"driver"`. |
| `driver` | The name of the process that drives the run now, or `null`. |
| `pid` | The process id of the game, or 0 in a web run. |
| `capabilities` | A list of what this run can do, as [hello](#hello) shows. |
| `event` | In an event line: `command` or `lost`. |
| `command` | In a `command` event: one Command, in the form of `commands`. |
| `count` | In a `lost` event: how many event lines the Observer lost. |
| `step_hz` | The fixed steps per second, from the game's Launch. |
| `steps` | The fixed steps that the run has taken. |
| `playing` | `true` while the run is on the Real clock after `play`. |
| `headless` | `true` in a Headless run, `false` with a window. |
| `web` | `true` in a web run through a Relay, `false` in a native run. |
| `devices` | `true` lets the real devices reach the game with the Driver's Input, while this Driver stays connected. The default is `false`. |
| `ends_with_driver` | `true` ends the run when the connection of this Driver closes. The default is `false`. |
| `n` | How many steps to run, a whole number of 1 or more. The default is 1. |
| `held` | A list of Key names, held for every step. |
| `tap` | A list of Key names, Pressed but not Held, in the first step only. |
| `mouse` | `[dx, dy]`, the mouse movement in the first step only. |
| `gamepads` | A list of pad objects, connected for every step. With no `gamepads`, no pad is connected. |
| `slot` | In a pad: its slot, a whole number from 0 to 3. The default is 0. |
| `held` (pad) | In a pad: a list of GamepadButton names, held for every step. |
| `tap` (pad) | In a pad: a list of GamepadButton names, Pressed but not Held, in the first step only. |
| `left_stick`, `right_stick` | In a pad: `[x, y]` inside the unit disc, `+y` up, for every step. |
| `left_trigger`, `right_trigger` | In a pad: a number from 0 to 1, for every step. |
| `pointer` | An object: the pointer for every step. With no `pointer`, the pointer is outside the window. |
| `x`, `y` | In the pointer: the position in logical window pixels. Both are required. |
| `inside` | In the pointer: `false` puts the pointer outside the window. The default is `true`. |
| `held` (pointer) | In the pointer: a list of MouseButton names, held for every step. |
| `tap` (pointer) | In the pointer: a list of MouseButton names, Pressed and Released in the first step only. |
| `wheel` | In the pointer: `[dx, dy]`, the wheel scroll in the first step only. |
| `choice` | The answer to the game's `ChooseFolder`, in the first step only: `{"Chosen":"/a"}`, `"Cancelled"`, `"NotUtf8"` or `{"NotAvailable":"why"}`. |
| `link` | In a request: what the first step gets from the Link. In the reply: a list of what the Link gave, with the `step` of each entry. See [The Link](#the-link). |
| `commands` | The Commands the game returned in the steps, in order, such as `{"Tell":{...}}` and `{"Log":"text"}`. |
| `loaded` | The pack names whose `loaded` fired in the steps, in order. |
| `alloc` | `step`, `allocs`, `deallocs`, `reallocs`, `live`, `step_us` and `view_us` of the last step. |
| `scene` | The Scene of the last step: `camera`, `nodes`, `cursor`, `holds_close`, `environment`, `ui` and `queries`. `nodes` mirrors the tree with local Poses. `environment` holds `sky`, `clear`, `tone_map`, `exposure`, `fog` and `bloom`. |
| `results` | The QueryResults that the next step gets: `contacts`, `rays`, `overlaps`, `draw_rays`, `ports`, `port_bytes` and `ui`. `ports` and `port_bytes` are empty here, because the host fills them when the step runs. `ui` holds `over`, `corner` and `scroll`. |
| `path` | The PNG file. The host writes it, from the game's folder. |
| `physical` | `[width, height]` of the PNG, in pixels. |
| `logical` | `[width, height]` in the window's units. |
| `port` | The name of a port, a string that is not empty. |
| `msg` | The message, any string. The empty string is a message too. |
| `queued` | The count of messages that wait on the port, this one included. |
| `held` (close) | In the reply of `close`: `true` if the game holds the close, and `false` if the run ends. |
| `events` | In `inject`: a list of event objects. In the reply: the count of events fed. |
| `type` | In an event: `key_down`, `key_up`, `mouse_move`, `mouse_down` or `mouse_up`. |
| `key` | In a key event: a Key name. |
| `x`, `y` (event) | In a `mouse_move`: the position in logical window pixels. |
| `button` | In a mouse button event: a MouseButton name. |

### Values

| Vocabulary value | JSON |
|---|---|
| `Vec3` | `{"x":0,"y":1,"z":0}` |
| `Quat` | `{"x":0,"y":0,"z":0,"w":1}` |
| `Rgb`, `Rgba` | `{"r":1,"g":1,"b":1}`, `{"r":1,"g":1,"b":1,"a":1}` |
| `F32` | The shortest number that reads back as the same `F32`. NaN and infinity are `null`. |
| An id, a mesh id | A whole number. |
| A tag with a payload | An object with one key: `{"Sphere":0.25}`, `{"ContactsOf":2}`. |
| A tag with no payload | A string: `"Quit"`, `"Free"`, `"Locked"`. |
| `Element` | `{"Panel":{"config":{...},"children":[...]}}` or `{"Text":{...}}`. A Panel's two payloads get the names `config` and `children`. |
| A Panel's `image` | `"NoImage"`, `{"SmallScene":100}`, or `{"Show":{"image":{"id":1,"region":"Whole","tint":{...},"filter":"Linear"},"fit":"Fit"}}`. The two payloads of `Show` get the names `image` and `fit`. A `Px` region is `{"Px":{"x":0,"y":0,"w":16,"h":16}}`. |

### Errors

| Error | When |
|---|---|
| `unknown op "<name>"` | The `op` is not one of the ops. |
| `not yet` | The op is `ask` or `listen`. |
| `a web page has no window to close` | The op is `close` in a web run. |
| `the request is not JSON: <reason>` | The line is not JSON. |
| `the request is not a JSON object` | The line is JSON, but not an object. |
| `the request has no "op" string` | The object has no `op`, or it is not a string. |
| `the request is longer than 128 MiB` | The line is too long. |
| `the run plays, so pause it before a step` | A `step` after `play`. |
| `a Headless run has no Real clock` | A `play` in Headless. |
| `a web run cannot play on the Real clock` | A `play` in a web run. |
| `"n" must be a whole number of 1 or more` | `n` is 0, negative or not a whole number. |
| `"held" must be a list of Key names` | `held` or `tap` is not a list of strings. The error names the field. |
| `unknown Key "<name>" in "held"` | A name is not in `pf.Key`. The error names the field. |
| `"mouse" must be [dx, dy]` | `mouse` is not a list of two numbers. |
| `"gamepads" must be a list of objects` | `gamepads` is not a list, or an entry is not an object. |
| `"slot" must be a whole number from 0 to 3` | A pad's `slot` is out of range or not a whole number. |
| `two gamepads have slot <n>` | Two pads have the same `slot`. |
| `"held" must be a list of GamepadButton names` | A pad's `held` or `tap` is not a list of strings. The error names the field. |
| `unknown GamepadButton "<name>" in "held"` | A name is not in `pf.GamepadButton`. The error names the field. |
| `"left_stick" must be [x, y] inside the unit disc` | A stick is not a list of two numbers, or it is outside the unit disc. The error names the stick. |
| `"right_trigger" must be a number from 0 to 1` | A trigger is not a number from 0 to 1. The error names the trigger. |
| `"pointer" must be an object` | `pointer` is not an object. |
| `"pointer" needs "x" and "y" as numbers` | The pointer has no `x` or `y`, or one is not a number. |
| `"inside" must be true or false` | The pointer's `inside` is not a boolean. |
| `"held" must be a list of MouseButton names` | The pointer's `held` or `tap` is not a list of strings. The error names the field. |
| `unknown MouseButton "<name>" in "held"` | A name is not in `pf.MouseButton`. The error names the field. |
| `"wheel" must be [dx, dy]` | The pointer's `wheel` is not a list of two numbers. |
| `"choice" must be {"Chosen":path}, "Cancelled", "NotUtf8" or {"NotAvailable":reason}` | `choice` is none of these. |
| `"Chosen" must be an absolute path` | The path in `choice` is relative. |
| `no folder dialog is open` | A `choice`, but the game sent no `ChooseFolder` or already has its answer. |
| `"link" must be an object with "links", "ports" or "port_bytes", as in the step reply` | `link` has another form or another field. |
| `the Link of this run has a Runner already` | A `link`, but the host has reached a real Runner. |
| `"path" must be a file path` | `path` is missing, empty or not a string. |
| `a Headless run draws no image to screenshot` | A `screenshot` in Headless. |
| `the host cannot write "<path>": <reason>` | The host cannot write the PNG. |
| `"port" must be a non-empty string` | A `tell` has no `port`, or it is empty or not a string. |
| `"msg" must be a string` | A `tell` has no `msg`, or it is not a string. |
| `the port queue is full` | The queued messages and this one would be over 4 MiB. |
| `"name" must be a string of 1 to 64 bytes` | A `hello` has a `name` that is empty, too long or not a string. |
| `"role" must be "driver" or "observer"` | A `hello` has another `role`. |
| `"<name>" drives this run` | A `hello` with the role `driver`, while another process drives. |
| `a connection keeps its first role` | A `hello` with another role than the connection has. |
| `an Observer cannot send "<op>"` | An Observer sends an op that changes the run. |
| `an Observer cannot turn devices on` | An Observer sends `devices` as `true`. |
| `an Observer cannot end the run when it leaves` | An Observer sends `ends_with_driver` as `true`. |
| `a web run cannot see its Driver leave` | A `hello` has `ends_with_driver` as `true` in a web run. |
| `only an Observer can hear a run` | A Driver sends `hear`. |
| `a web run has no Observers` | A `hello` with the role `observer` in a web run. |
| `"devices" must be true or false` | A `hello` has a `devices` that is not a boolean. |
| `"ends_with_driver" must be true or false` | A `hello` has an `ends_with_driver` that is not a boolean. |
| `inject needs devices on in hello` | An `inject` while devices are off. |
| `"events" must be a list of objects` | `events` is not a list, or an event is not an object. |
| `unknown event type "<type>"` | An event's `type` is missing or not one of the types. |
| `"key" must be a Key name` | A key event's `key` is missing or not a string. |
| `unknown Key "<name>" in "key"` | A key event's `key` is not in `pf.Key`. |
| `"x" and "y" must be numbers` | A `mouse_move` has no `x` or `y`, or one is not a number. |
| `"button" must be a MouseButton name` | A mouse button event's `button` is missing or not a string. |
| `unknown MouseButton "<name>" in "button"` | A mouse button event's `button` is not in `pf.MouseButton`. |

### roc scripts/tools.roc bridge

| Command | Sends |
|---|---|
| `bridge hello` | `hello` |
| `bridge step [N] [--held KEY]... [--tap KEY]... [--mouse DX,DY]` | `step`. Give `--held` and `--tap` once for each key. |
| `bridge step [N] [--slot S] [--held-button B]... [--tap-button B]... [--left-stick X,Y] [--right-stick X,Y] [--left-trigger V] [--right-trigger V]` | `step` with one pad. Any of these flags connects it. Give `--held-button` and `--tap-button` once for each button. |
| `bridge step [N] --pointer X,Y [--held-mouse B]... [--tap-mouse B]... [--wheel DX,DY] [--outside]` | `step` with a `pointer`. The other pointer flags need `--pointer`. |
| `bridge step [N] --gamepads JSON` | `step` with the whole `gamepads` list, such as `'[{"slot":1,"held":["Start"]}]'`. |
| `bridge step [N] --chosen PATH`, `--cancelled` or `--not-available WHY` | `step` with a `choice`. |
| `bridge scene` | `scene` |
| `bridge screenshot PATH` | `screenshot`, with `PATH` made absolute from the folder you run it in. |
| `bridge tell PORT MSG` | `tell` with `MSG`. |
| `bridge tell PORT --file PATH` | `tell` with the whole file, read as UTF-8 text. |
| `bridge quit` | `quit` |
| `bridge free-port` | Nothing. It prints a free localhost port for `ROCCO_BRIDGE`. |
| `bridge relay --port P` | Nothing. It runs a Relay on port P for a web page and its Drivers, until the `quit` reply. |

The tool reads the port from `--port P` or from `ROCCO_BRIDGE`.
`--wait S` keeps trying to connect for S seconds. `--devices` sends
`hello` with devices on before the command, on the same connection, so the
real devices reach the game during it. With `--devices hello`, it sends
that one `hello`. The CLI has no `inject` command; send an `Inject` op
with `Driver.send!` from Roc. It prints the reply as
the host sent it. It exits with 0 on `"ok": true`, with 1 on
`"ok": false`, and with 2 when it cannot talk to the host. So a shell
script with `set -e` stops at the first failed request. It needs roc and
nothing else.

[Gamepad]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Gamepad

## stats

Send `{"op":"stats"}` to read the last Frame's render counts:

```sh
roc scripts/tools.roc bridge --port 7878 stats
```

```json
{"ok":true,"frame":42,"stats":{"draws_visible":3,"draws_culled_frustum":2},"imports":{"read":53,"made":0}}
```

`draws_visible` counts placed Draws that pass the Camera frustum test.
`draws_culled_frustum` counts placed Draws that fail that test.
A skinned Draw passes this test without culling.
Each Draw counts once, regardless of its parts or passes.
The host resets the counts for each Frame.
Before the first Frame, the counts are zero.
A Headless run submits no render work, so its counts are zero.

The Spans CSV records the same counts as columns on each Frame's row.
The native and web Bridge return the same count fields.
The `stats` reply contains no timings, including on the web.

`imports` counts the mesh textures since the game started. `read` counts the
ones that came from the [Import cache](assets.md#the-import-cache), and `made`
counts the ones that the host converted. To count one Load, read `stats` before
and after it. A native Bridge run uses the cache only when you set
`ROCCO_IMPORT_CACHE`. A page always uses the
[storage of the browser](web.md#textures-and-memory).
