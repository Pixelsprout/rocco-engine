---
title: Extensions
summary: Connect a game to a WebSocket server, ship the extension library beside the binary, and write an extension of your own.
order: 13
---

# Extensions

A game is pure Roc, so it cannot open a socket or a database by itself. An
extension can. It is a shared library that the host loads beside your game.
Your game sends it a `Tell`, and its answer arrives in the QueryResults of a
later step. Your `step` stays pure, so you can test it with `expect` and no
server.

rocco has one extension of its own, `websocket`. It connects to a WebSocket
server. This page shows how to use it, and then how to write another one.

## Connect to a server

Name the extension in your Launch:

<!-- region: examples/websocket/main.roc#launch -->
```roc
launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "WebSocket" }, extensions: ["websocket"] }
```
<!-- endregion -->

The [websocket package][WebSocket] holds one connection as a value in your
Model. `connect`, `send` and `close` make the Tells. `update` reads
`results.ports` and gives you what happened since the last step. In this
example, two games on one server turn the same cube:

<!-- region: examples/websocket/main.roc#play -->
```roc
dial : Model -> { model : Model, commands : List(Command) }
dial = |model| {
	{ socket, tells } = model.socket.connect({ url: model.url, protocols: [] })
	{ model: { ..model, socket, note: "Connecting to ${model.url}" }, commands: commands_of(tells) }
}

# A Tell of the package is a Command of the platform.
commands_of : List(WebSocket.Tell) -> List(Command)
commands_of = |tells| tells.map(|Tell(message)| Tell(message))

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, _dt| {
	{ socket, events } = model.socket.update(results.ports)
	heard = events.fold({ ..model, socket }, hear)
	if Key.pressed(input, R) and heard.socket.status() == Closed {
		dial(heard)
	} else if Key.pressed(input, X) {
		closing = heard.socket.close({ code: 1000, reason: "" })
		{ model: { ..heard, socket: closing.socket }, commands: commands_of(closing.tells) }
	} else if Key.pressed(input, Space) {
		{ model: heard, commands: commands_of([heard.socket.send(Text("turn"))].keep_oks(|sent| sent)) }
	} else {
		{ model: heard, commands: [] }
	}
}

hear : Model, WebSocket.Event -> Model
hear = |model, event| match event {
	Opened(_) => { ..model, note: "Connected. Space turns the cube" }
	Received(Text("turn")) => { ..model, turns: model.turns + 1 }
	Received(_) => model
	Closed({ code, reason, .. }) => { ..model, note: "Closed with ${code.to_str()} ${reason}. R connects again" }
	Failed({ detail, .. }) => { ..model, note: "${detail}. R connects again" }
}
```
<!-- endregion -->

The host gives a message to your game only while the Scene Listens on the
port. Put `Port.listen(WebSocket.port)` in `Scene.queries` in every `view`.

A connection ends once, with a `Closed` or a `Failed` event. It does not
connect again by itself, so your game decides when to call `connect`.

`examples/websocket` is the whole game. To try it, start any WebSocket
server that sends each message to every client, and give its URL as the
first Arg.

## The library

The host looks for the library in the `extensions/` folder next to your
binary:

| OS | File |
|---|---|
| macOS | `extensions/websocket.dylib` |
| Linux | `extensions/websocket.so` |
| Windows | `extensions/websocket.dll` |

Each [release](https://github.com/Pixelsprout/rocco-engine/releases/latest)
has the three files. Take them from the same release as your bundle URLs, and
ship the one for the player's OS. When you run `roc main.roc` in your game's
folder, the host looks in the `extensions/` folder there.
`ROCCO_EXTENSIONS=path` names another folder.

If the host cannot load an extension that your Launch names, the game prints
the reason and exits with code 1.

## Limits of the websocket extension

- It has no TLS, so a `wss://` URL fails with `Unsupported`. Other people on
  the network can read and change what a `ws://` connection sends. Do not
  send a password or a token over it. Use it on your own machine or network,
  or through a tunnel that encrypts.
- It does not work in a [web build](web.md).
- A message from the server is at most 1 MiB. At most 4 MiB can wait to be
  sent.
- It has no compression and no request headers of your own.

## Lockstep and the Bridge

A server's answer takes real time. A Lockstep or Headless run does not wait
for it, so the step that gets a message differs from run to run. Test your
game's rules with `expect` and messages that you write yourself.

A Driver can also play the server. Do not connect, and send the lines of the
extension with the `tell` op of [the Bridge](bridge.md).

## Write an extension

An extension is a shared library with one exported C function,
`rocco_ext_init`. `extensions/abi/abi.odin` has every type and its rules. In
Odin, this one answers each message on the port `shout`:

```odin
package shout

import "base:runtime"
import "core:strings"
import abi "../abi"

api: ^abi.Api
ports := [?]cstring{"shout", nil}
extension := abi.Extension {
	version = abi.VERSION,
	on_tell = proc "c" (port: cstring, msg: [^]u8, size: uint) {
		context = runtime.default_context()
		text := strings.to_upper(string(msg[:size]), context.temp_allocator)
		api.deliver(api.host, port, raw_data(text), uint(len(text)))
		free_all(context.temp_allocator)
	},
	poll = proc "c" () {},
	shutdown = proc "c" () {},
}

@(export)
rocco_ext_init :: proc "c" (host_api: ^abi.Api) -> ^abi.Extension {
	if host_api.version != abi.VERSION {
		return nil
	}
	api = host_api
	extension.ports = &ports[0]
	return &extension
}
```

The host calls each function on its main thread, and the game waits for it.
So do slow work on a thread of your own, keep its result, and deliver it in
`poll`. The host calls `poll` once a frame. Call `deliver` only from the main
thread. When it returns `Full`, keep the message and try again in the next
`poll`.

An extension is native code. It can do anything that your game's process can
do, so ship only libraries that you trust.

[WebSocket]: https://pixelsprout.dev/projects/rocco/api/websocket/
