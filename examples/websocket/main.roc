app [init, launch, loaded, step, view] { mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0", ui: "../../packages/ui/main.roc", websocket: "../../packages/websocket/main.roc" }

# The guide pages copy the regions in this file. Run roc scripts/build.roc docs after a change.

# Two games on one server turn the same cube. Space sends turn, and each turn
# that the server sends rotates the cube. X closes the connection, and R
# connects again. The first Arg is the URL of a server that sends each message
# to every client, or only back.

import mesh.Mesh as Mesh
import ui.Ui
import websocket.WebSocket
import pf.Vocabulary exposing [Command, Manifest]
import pf.Draw
import pf.Input
import pf.Key
import pf.Launch
import pf.Light
import pf.Port
import pf.QueryResults
import pf.Scene

Model : { socket : WebSocket, url : Str, note : Str, turns : U64 }

# region: launch
launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "WebSocket" }, extensions: ["websocket"] }

# endregion

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |config| {
	url = config.args.first() ?? "ws://127.0.0.1:9001/"
	dial({ socket: WebSocket.new(1), url, note: "", turns: 0 })
}

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, _manifest| model

# region: play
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

# endregion

view : Model -> Vocabulary.Scene
view = |model| {
	# One turn is an eighth of a circle.
	half_angle = 0.3926991 * (model.turns % 8).to_f32()
	cube = { ..Draw.default, id: 1, mesh: Mesh.primitive(Cube), rot: { x: 0.0, y: half_angle.sin(), z: 0.0, w: half_angle.cos() }, tint: { r: 0.9, g: 0.22, b: 0.03 } }
	hud = Panel(Ui.panel(LeftTop, { x: 16.0, y: 16.0 }), [Text({ ..Ui.label(model.note), wrap: None })])
	{
		..Scene.empty,
		camera: { ..Scene.empty.camera, eye: { x: 2.0, y: 2.0, z: 4.0 }, target: { x: 0.0, y: 0.0, z: 0.0 } },
		nodes: [
			Light(Light.ambient({ r: 0.3, g: 0.3, b: 0.3 })),
			Light(Light.directional({ x: -0.4, y: -0.8, z: -0.45 }, { r: 4.0, g: 4.0, b: 4.0 })),
			Draw(cube),
		],
		queries: [Port.listen(WebSocket.port)],
		ui: [hud],
	}
}

start : Model
start = init({ seed: 0, assets: [], args: ["ws://town"] }).model

from_server : List(Str) -> Vocabulary.QueryResults
from_server = |msgs| { ..QueryResults.empty, ports: msgs.map(|msg| { port: WebSocket.port, msg }) }

online : Model
online = step(start, Input.empty, from_server(["open 1.1 "]), 0.0).model

expect init({ seed: 0, assets: [], args: ["ws://town"] }).commands == [Port.tell("websocket", "connect 1.1 : ws://town")]

expect view(start).queries == [Port.listen("websocket")]

## Space sends only while the connection is open.
expect {
	space = { ..Input.empty, pressed: [Key.code(Space)] }
	step(start, space, QueryResults.empty, 0.0).commands == [] and step(online, space, QueryResults.empty, 0.0).commands == [Port.tell("websocket", "text 1.1 turn")]
}

## R connects again only after the connection ended.
expect {
	press_r = { ..Input.empty, pressed: [Key.code(R)] }
	press_x = { ..Input.empty, pressed: [Key.code(X)] }
	hung_up = step(online, press_x, QueryResults.empty, 0.0)
	ended = step(hung_up.model, Input.empty, from_server(["closed 1.1 clean 1000 "]), 0.0).model
	step(online, press_r, QueryResults.empty, 0.0).commands == []
		and hung_up.commands == [Port.tell("websocket", "close 1.1 1000 ")]
		and step(ended, press_r, QueryResults.empty, 0.0).commands == [Port.tell("websocket", "connect 1.2 : ws://town")]
}

## Only the server's turn turns the cube.
expect step(online, Input.empty, from_server(["text 1.1 turn", "text 1.1 hello", "text 1.1 turn"]), 0.0).model.turns == 2

expect step(start, Input.empty, from_server(["failed 1.1 unreachable No server"]), 0.0).model.note == "No server. R connects again"
