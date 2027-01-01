app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0", ui: "../../packages/ui/main.roc" }

# A game for the Bridge check: it Listens on the port echo and Tells each
# message back on the same port. A left click on the button Tells click.
# A left click outside the UI casts a ray under the pointer, and the next
# step Tells pick with the Collider it hit, or none, and Logs it. It also Tells
# mesh with the Draw under the pointer, or none.
# It Tells typed text on typed and a paste on paste. Cmd+C or Ctrl+C copies the
# HUD text, and the next step Tells copy with the result.
# A message on start Tells the Args, the saved values, the start time and
# the start folder that init got. save takes a key, a line end and a value, remove takes a key, and
# restart takes one Arg on each line. folder takes a path. The next step Tells
# each result on value, restart or folder. link makes the port runner the Link, and
# the next steps Tell each event of it on link. ask sends a text to the Runner and
# ask_bytes sends one as bytes. heard and heard_bytes Tell what the Runner sends.
# choose takes a title, a line end and
# a start folder, and the answer goes to choice.

import cam.Camera as Cam
import mesh.Mesh as Mesh
import ui.Ui
import pf.Vocabulary exposing [Command, Manifest]
import pf.Draw
import pf.Input
import pf.Key
import pf.Launch
import pf.Light
import pf.MouseButton
import pf.Port
import pf.Collider
import pf.Query
import pf.QueryResults
import pf.Scene

Model : { heard : List(Str), aim : [Aim(Cam.Ray), Idle], start : Str }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Echo" }, store: "bridge-echo" }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |config| { model: { heard: [], aim: Idle, start: Str.inspect({ args: config.args, saved: config.saved, started: config.started, folder: config.folder }) }, commands: [] }

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, _manifest| model

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, _dt| {
	echoed = reply(model, results)
	{
		model: { ..echoed.model, aim: aim(input, results) },
		commands: List.join([echoed.commands, clicks(input, results), picked(model, results), typed(input), copies(model, input), host_calls(model, results), host_answers(input), runner_calls(results), runner_answers(input, results)]),
	}
}

aim : Vocabulary.Input, Vocabulary.QueryResults -> [Aim(Cam.Ray), Idle]
aim = |input, results| if MouseButton.released(input, Left) and results.ui.over.is_empty() {
	match Cam.unproject(camera, input.window, { x: input.pointer.x, y: input.pointer.y }) {
		Ok(ray) => Aim(ray)
		Err(SeesNothing) => Idle
	}
} else {
	Idle
}

picked : Model, Vocabulary.QueryResults -> List(Command)
picked = |model, results| match model.aim {
	Aim(_) => {
		picked_id = hit_text(QueryResults.ray(results, pick_owner))
		[Port.tell("pick", picked_id), Log("picked ${picked_id}"), Port.tell("mesh", hit_text(QueryResults.draw_ray(results, pick_owner)))]
	}
	Idle => []
}

hit_text : Try(Vocabulary.RayHit, [Miss]) -> Str
hit_text = |result| match result {
	Ok(hit) => hit.id.to_str()
	Err(Miss) => "none"
}

# No Collider and no Draw has this id, so the rays skip nothing.
pick_owner : U64
pick_owner = 100

cube_id : U64
cube_id = 1

camera : Vocabulary.Camera
camera = Cam.look_at({ x: 2.0, y: 2.0, z: 4.0 }, { x: 0.0, y: 0.0, z: 0.0 })

clicks : Vocabulary.Input, Vocabulary.QueryResults -> List(Command)
clicks = |input, results| if MouseButton.released(input, Left) and List.contains(results.ui.over, button_id) {
	[Port.tell("click", button_id.to_str())]
} else {
	[]
}

# The Bridge check points at these ids, at the 960 by 540 window of
# Launch.default.
button_id : U64
button_id = 7

menu_id : U64
menu_id = 8

log_id : U64
log_id = 9

reply : Model, Vocabulary.QueryResults -> { model : Model, commands : List(Command) }
reply = |model, results| {
	msgs = Port.messages(results, "echo")
	{ model: { ..model, heard: model.heard.concat(msgs) }, commands: msgs.map(|msg| Port.tell("echo", msg)) }
}

typed : Vocabulary.Input -> List(Command)
typed = |input| {
	text = if (input.text == "") [] else [Port.tell("typed", input.text)]
	pastes = input.pastes.map(
		|paste| match paste {
			Pasted(words) => Port.tell("paste", words)
			TooLarge => Port.tell("paste", "too large")
		},
	)
	List.join([text, pastes])
}

copies : Model, Vocabulary.Input -> List(Command)
copies = |model, input| {
	shortcut = [LeftSuper, RightSuper, LeftControl, RightControl].any(|key| Key.held(input, key))
	copy = if (shortcut and Key.pressed(input, C)) [Copy(hud_text(model))] else []
	results = input.copies.map(|result| Port.tell("copy", Str.inspect(result)))
	List.join([copy, results])
}

host_calls : Model, Vocabulary.QueryResults -> List(Command)
host_calls = |model, results| {
	starts = Port.messages(results, "start").map(|_| Port.tell("start", model.start))
	saves = Port.messages(results, "save").map(
		|msg| match msg.split_first("\n") {
			Ok({ before, after }) => SaveValue({ key: before, value: after })
			Err(NotFound) => SaveValue({ key: msg, value: "" })
		},
	)
	removes = Port.messages(results, "remove").map(|key| RemoveValue(key))
	restarts = Port.messages(results, "restart").map(|msg| Restart(msg.split_on("\n")))
	folders = Port.messages(results, "folder").map(|path| CheckFolder(path))
	chooses = Port.messages(results, "choose").map(
		|msg| match msg.split_first("\n") {
			Ok({ before, after }) => ChooseFolder({ title: before, start: after })
			Err(NotFound) => ChooseFolder({ title: msg, start: "" })
		},
	)
	List.join([starts, saves, removes, restarts, folders, chooses])
}

host_answers : Vocabulary.Input -> List(Command)
host_answers = |input| {
	values = input.values.map(|{ key, result }| Port.tell("value", "${key} ${Str.inspect(result)}"))
	restarts = input.restarts.map(|problem| Port.tell("restart", Str.inspect(problem)))
	folders = input.folders.map(|{ path, result }| Port.tell("folder", "${path} ${Str.inspect(result)}"))
	choices = input.choices.map(|choice| Port.tell("choice", Str.inspect(choice)))
	List.join([values, restarts, folders, choices])
}

listens : List(Vocabulary.Query)
listens = ["echo", "start", "save", "remove", "restart", "folder", "choose", "link", "ask", "ask_bytes", "runner"].map(Port.listen)

runner_calls : Vocabulary.QueryResults -> List(Command)
runner_calls = |results| List.join([
	Port.messages(results, "link").map(|_| Port.open_link("runner")),
	Port.messages(results, "ask").map(|msg| Port.tell("runner", msg)),
	Port.messages(results, "ask_bytes").map(|msg| Port.tell_bytes("runner", msg.to_utf8())),
])

runner_answers : Vocabulary.Input, Vocabulary.QueryResults -> List(Command)
runner_answers = |input, results| List.join([
	input.links.map(|event| Port.tell("link", Str.inspect(event))),
	Port.messages(results, "runner").map(|msg| Port.tell("heard", msg)),
	Port.byte_messages(results, "runner").map(|bytes| Port.tell("heard_bytes", Str.inspect(bytes))),
])

sky_light : Vocabulary.Light
sky_light = Light.ambient({ r: 0.3, g: 0.3, b: 0.3 })

sunlight : Vocabulary.Light
sunlight = Light.directional({ x: -0.4, y: -0.8, z: -0.45 }, { r: 4.0, g: 4.0, b: 4.0 })

hud_text : Model -> Str
hud_text = |model| match List.last(model.heard) {
	Ok(msg) => msg
	Err(_) => "Listening on echo"
}

grey : Ui.Rgba
grey = { r: 0.3, g: 0.3, b: 0.3, a: 0.9 }

# x 824 to 944 and y 16 to 56. The menu under it is x 824 to 944 and y 60 to 90.
button : Vocabulary.Element
button = {
	menu = Panel({ ..Ui.default_panel, id: menu_id, width: Fixed(120.0), height: Fixed(30.0), background: grey, floating: Float({ to: Parent, attach: LeftTop, on: LeftBottom, offset: { x: 0.0, y: 4.0 } }) }, [])
	Panel({ ..Ui.float_at(RightTop, { x: -16.0, y: 16.0 }), id: button_id, width: Fixed(120.0), height: Fixed(40.0), background: grey }, [menu])
}

# x 16 to 216 and y 424 to 524. The offset hides the first of its 10 rows.
log : Vocabulary.Element
log = {
	rows = [log_row(1), log_row(2), log_row(3), log_row(4), log_row(5), log_row(6), log_row(7), log_row(8), log_row(9), log_row(10)]
	Panel({ ..Ui.float_at(LeftBottom, { x: 16.0, y: -16.0 }), id: log_id, width: Fixed(200.0), height: Fixed(100.0), direction: Col, background: grey, overflow: Scroll({ x: 0.0, y: -20.0 }) }, rows)
}

log_row : U64 -> Vocabulary.Element
log_row = |n| Panel({ ..Ui.default_panel, width: Fixed(200.0), height: Fixed(20.0) }, [Text({ ..Ui.label("Line ${n.to_str()}"), size: 14.0, wrap: None })])

view : Model -> Vocabulary.Scene
view = |model| {
	cube = { ..Draw.default, id: cube_id, mesh: Mesh.primitive(Cube), tint: { r: 0.9, g: 0.22, b: 0.03 } }
	cube_collider = Collider.box(cube_id, cube.pos, cube.rot, { x: 0.5, y: 0.5, z: 0.5 })
	pick_rays = match model.aim {
		Aim(ray) => [Query.ray(pick_owner, ray.origin, ray.dir, 100.0), Query.draw_ray({ owner: pick_owner, origin: ray.origin, dir: ray.dir, max_distance: 100.0 })]
		Idle => []
	}
	hud = Panel(Ui.panel(LeftTop, { x: 16.0, y: 16.0 }), [Text({ ..Ui.label(hud_text(model)), wrap: None })])
	{ ..Scene.empty, camera, nodes: [Light(sky_light), Light(sunlight), Draw(cube), Collider(cube_collider)], queries: List.join([listens, pick_rays]), ui: [hud, button, log] }
}

expect reply({ heard: [], aim: Idle, start: "" }, QueryResults.empty) == { model: { heard: [], aim: Idle, start: "" }, commands: [] }
expect reply({ heard: [], aim: Idle, start: "" }, { ..QueryResults.empty, ports: [{ port: "echo", msg: "a" }, { port: "x", msg: "b" }, { port: "echo", msg: "" }] }) == { model: { heard: ["a", ""], aim: Idle, start: "" }, commands: [Port.tell("echo", "a"), Port.tell("echo", "")] }
expect hud_text({ heard: [], aim: Idle, start: "" }) == "Listening on echo"
expect hud_text({ heard: ["a", "b"], aim: Idle, start: "" }) == "b"
expect view({ heard: [], aim: Idle, start: "" }).queries == listens

released = { ..Input.empty, pointer: { ..Input.empty.pointer, released: [MouseButton.code(Left)] } }

over_button = { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over: [7] } }

expect clicks(released, over_button) == [Port.tell("click", "7")]
expect clicks(released, QueryResults.empty) == []
expect clicks(Input.empty, over_button) == []

released_at = |x, y| { ..released, pointer: { ..released.pointer, x, y, inside: Bool.True } }

# A click on the cube in the middle of the window sends both rays from the eye.
expect {
	aimed = step({ heard: [], aim: Idle, start: "" }, released_at(480.0, 270.0), QueryResults.empty, 0.0).model
	match view(aimed).queries.drop_first(listens.len()) {
		[Raycast(ray), DrawRay(draw_ray)] => ray.owner == pick_owner and ray.origin == camera.eye and draw_ray.dir == ray.dir
		_ => Bool.False
	}
}

# A click over a Panel sends no ray.
expect step({ heard: [], aim: Idle, start: "" }, released_at(884.0, 36.0), over_button, 0.0).model.aim == Idle

aiming : Model
aiming = { heard: [], aim: Aim({ origin: camera.eye, dir: { x: 0.0, y: 0.0, z: -1.0 } }), start: "" }

cube_hit : Vocabulary.RayHit
cube_hit = {
	owner: pick_owner,
	slot: 0,
	id: cube_id,
	point: { x: 0.0, y: 0.0, z: 0.5 },
	normal: { x: 0.0, y: 0.0, z: 1.0 },
	distance: 4.0,
}

## The step after the rays Tells pick and mesh with the ids they hit.
expect step(aiming, Input.empty, { ..QueryResults.empty, rays: [cube_hit], draw_rays: [cube_hit] }, 0.0).commands == [Port.tell("pick", "1"), Log("picked 1"), Port.tell("mesh", "1")]

## The step after two rays that hit nothing Tells none.
expect step(aiming, Input.empty, QueryResults.empty, 0.0).commands == [Port.tell("pick", "none"), Log("picked none"), Port.tell("mesh", "none")]

idle : Model
idle = { heard: ["last"], aim: Idle, start: "[]" }

expect typed({ ..Input.empty, text: "hé", pastes: [Pasted("a\nb"), TooLarge] }) == [Port.tell("typed", "hé"), Port.tell("paste", "a\nb"), Port.tell("paste", "too large")]
expect typed(Input.empty) == []

# Ctrl+C copies the HUD text. C alone copies nothing.
expect copies(idle, { ..Input.empty, held: [Key.code(LeftControl)], pressed: [Key.code(C)] }) == [Copy("last")]
expect copies(idle, { ..Input.empty, pressed: [Key.code(C)] }) == []
expect copies(idle, { ..Input.empty, copies: [Copied, Refused] }) == [Port.tell("copy", "Copied"), Port.tell("copy", "Refused")]

ports_of = |port, msg| { ..QueryResults.empty, ports: [{ port, msg }] }

expect host_calls(idle, ports_of("start", "")) == [Port.tell("start", "[]")]
expect host_calls(idle, ports_of("save", "a\n1\n2")) == [SaveValue({ key: "a", value: "1\n2" })]
expect host_calls(idle, ports_of("remove", "a")) == [RemoveValue("a")]
expect host_calls(idle, ports_of("folder", "/a")) == [CheckFolder("/a")]
expect host_calls(idle, ports_of("choose", "Open\n/a")) == [ChooseFolder({ title: "Open", start: "/a" })]
expect host_answers({ ..Input.empty, choices: [Chosen("/a"), Cancelled] }) == [Port.tell("choice", "Chosen(\"/a\")"), Port.tell("choice", "Cancelled")]
expect host_calls(idle, ports_of("restart", "a b\n")) == [Restart(["a b", ""])]
expect host_answers({ ..Input.empty, values: [{ key: "a", result: Failed(NoStore) }], restarts: [BadArgs], folders: [{ path: "/a", result: Missing }] }) == [Port.tell("value", "a Failed(NoStore)"), Port.tell("restart", "BadArgs"), Port.tell("folder", "/a Missing")]

## link, ask and ask_bytes reach the Runner.
expect runner_calls(ports_of("link", "")) == [OpenLink("runner")]
expect runner_calls(ports_of("ask", "hi")) == [Port.tell("runner", "hi")]
expect runner_calls(ports_of("ask_bytes", "hi")) == [Port.tell_bytes("runner", [104, 105])]

## Each event and each message of the Link gives one Tell.
expect runner_answers({ ..Input.empty, links: [Opened, Lost({ sent: 1, received: 0 })] }, { ..ports_of("runner", "yes"), port_bytes: [{ port: "runner", bytes: [0, 255] }] }) == [Port.tell("link", "Opened"), Port.tell("link", "Lost({ received: 0, sent: 1 })"), Port.tell("heard", "yes"), Port.tell("heard_bytes", "[0, 255]")]
