app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", linalg: "../../packages/linalg/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0", ui: "../../packages/ui/main.roc" }

# An inventory of 3D pictures. Each slot shows a Small Scene that the host draws
# once. The large one turns while you drag it or hold an arrow key.

import cam.Camera as Cam
import linalg.Quat
import mesh.Mesh as Mesh
import pf.Config
import pf.Draw
import pf.Environment
import pf.Input
import pf.Key
import pf.Launch
import pf.Light
import pf.MouseButton
import pf.QueryResults
import pf.Scene
import pf.Vocabulary exposing [Command, Element, Manifest]
import ui.Button
import ui.Card
import ui.Focus
import ui.Ui
import ui.Widget

Model : { buttons : Button, chosen : U64, yaw : F32, drag : [Idle, From(F32)] }

Item : { id : U64, name : Str, about : Str, nodes : List(Vocabulary.Node) }

# The Panel of the large picture, and the Small Scene in it. The id of an item
# names its button and its Small Scene.
large_id : U64
large_id = 100

items : List(Item)
items = [
	{ id: 1, name: "Sword", about: "Blunt, but long", nodes: sword },
	{ id: 2, name: "Potion", about: "Still warm", nodes: potion },
	{ id: 3, name: "Shield", about: "Oak and iron", nodes: shield },
	{ id: 4, name: "Lantern", about: "Lights the way", nodes: lantern },
]

part : { mesh : U32, pos : Vocabulary.Vec3, scale : Vocabulary.Vec3, tint : Vocabulary.Rgb } -> Vocabulary.Draw
part = |{ mesh, pos, scale, tint }| { ..Draw.default, mesh, pos, scale, tint }

steel : Vocabulary.Rgb
steel = { r: 0.55, g: 0.6, b: 0.68 }

wood : Vocabulary.Rgb
wood = { r: 0.35, g: 0.17, b: 0.07 }

brass : Vocabulary.Rgb
brass = { r: 0.8, g: 0.5, b: 0.12 }

sword : List(Vocabulary.Node)
sword = [
	Draw(part({ mesh: Mesh.primitive(Cube), pos: { x: 0.0, y: 0.35, z: 0.0 }, scale: { x: 0.18, y: 1.4, z: 0.05 }, tint: steel })),
	Draw(part({ mesh: Mesh.primitive(Cube), pos: { x: 0.0, y: -0.4, z: 0.0 }, scale: { x: 0.6, y: 0.1, z: 0.14 }, tint: brass })),
	Draw(part({ mesh: Mesh.primitive(Cylinder), pos: { x: 0.0, y: -0.65, z: 0.0 }, scale: { x: 0.12, y: 0.4, z: 0.12 }, tint: wood })),
	Draw(part({ mesh: Mesh.primitive(Sphere), pos: { x: 0.0, y: -0.9, z: 0.0 }, scale: { x: 0.18, y: 0.18, z: 0.18 }, tint: brass })),
]

potion : List(Vocabulary.Node)
potion = [
	Draw({ ..part({ mesh: Mesh.primitive(Sphere), pos: { x: 0.0, y: -0.25, z: 0.0 }, scale: { x: 1.1, y: 1.1, z: 1.1 }, tint: { r: 0.6, g: 0.05, b: 0.3 } }), glow: { r: 0.25, g: 0.0, b: 0.1 } }),
	Draw(part({ mesh: Mesh.primitive(Cylinder), pos: { x: 0.0, y: 0.45, z: 0.0 }, scale: { x: 0.32, y: 0.5, z: 0.32 }, tint: { r: 0.6, g: 0.7, b: 0.75 } })),
	Draw(part({ mesh: Mesh.primitive(Cylinder), pos: { x: 0.0, y: 0.78, z: 0.0 }, scale: { x: 0.26, y: 0.24, z: 0.26 }, tint: wood })),
]

shield : List(Vocabulary.Node)
shield = [
	Group(
		{ id: 0, pos: { x: 0.0, y: 0.0, z: 0.0 }, rot: Quat.from_axis_angle({ x: 1.0, y: 0.0, z: 0.0 }, 1.5707964), selected: False },
		[
			Draw(part({ mesh: Mesh.primitive(Cylinder), pos: { x: 0.0, y: 0.0, z: 0.0 }, scale: { x: 1.8, y: 0.12, z: 1.8 }, tint: steel })),
			Draw(part({ mesh: Mesh.primitive(Cylinder), pos: { x: 0.0, y: 0.05, z: 0.0 }, scale: { x: 1.55, y: 0.12, z: 1.55 }, tint: wood })),
			Draw(part({ mesh: Mesh.primitive(Sphere), pos: { x: 0.0, y: 0.1, z: 0.0 }, scale: { x: 0.5, y: 0.3, z: 0.5 }, tint: brass })),
		],
	),
]

lantern : List(Vocabulary.Node)
lantern = [
	Draw({ ..part({ mesh: Mesh.primitive(Sphere), pos: { x: 0.0, y: -0.05, z: 0.0 }, scale: { x: 0.5, y: 0.6, z: 0.5 }, tint: { r: 1.0, g: 0.8, b: 0.4 } }), glow: { r: 3.0, g: 1.6, b: 0.4 } }),
	Draw(part({ mesh: Mesh.primitive(Cube), pos: { x: 0.0, y: -0.65, z: 0.0 }, scale: { x: 0.9, y: 0.14, z: 0.9 }, tint: steel })),
	Draw(part({ mesh: Mesh.primitive(Cube), pos: { x: 0.0, y: 0.55, z: 0.0 }, scale: { x: 0.9, y: 0.14, z: 0.9 }, tint: steel })),
	Draw(part({ mesh: Mesh.primitive(Cube), pos: { x: -0.38, y: -0.05, z: 0.38 }, scale: { x: 0.08, y: 1.1, z: 0.08 }, tint: steel })),
	Draw(part({ mesh: Mesh.primitive(Cube), pos: { x: 0.38, y: -0.05, z: 0.38 }, scale: { x: 0.08, y: 1.1, z: 0.08 }, tint: steel })),
	Draw(part({ mesh: Mesh.primitive(Cube), pos: { x: -0.38, y: -0.05, z: -0.38 }, scale: { x: 0.08, y: 1.1, z: 0.08 }, tint: steel })),
	Draw(part({ mesh: Mesh.primitive(Cube), pos: { x: 0.38, y: -0.05, z: -0.38 }, scale: { x: 0.08, y: 1.1, z: 0.08 }, tint: steel })),
	Light(Light.point({ x: 0.0, y: -0.05, z: 0.0 }, { r: 3.0, g: 1.6, b: 0.4 }, 3.0)),
]

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Inventory" } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| { model: { buttons: Button.idle, chosen: 1, yaw: 0.6, drag: Idle }, commands: [] }

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, _manifest| model

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| {
	pointer = model.buttons.update({ input, results })
	chosen = items.find_first(|item| pointer.events.contains(Clicked(item.id))).map_ok(|item| item.id) ?? model.chosen
	is_down = |key| input.held.contains(Key.code(key))
	keys = (if (is_down(Right)) dt * 2.0 else 0.0) - (if (is_down(Left)) dt * 2.0 else 0.0)
	is_held = input.pointer.held.contains(MouseButton.code(Left))
	is_grabbed = input.pointer.pressed.contains(MouseButton.code(Left)) and results.ui.over.contains(large_id)
	dragged = match model.drag {
		From(x) if is_held => (input.pointer.x - x) * 0.01
		_ => 0.0
	}
	drag = if (is_held and (is_grabbed or model.drag != Idle)) From(input.pointer.x) else Idle
	{ model: { buttons: pointer.buttons, chosen, yaw: model.yaw + keys + dragged, drag }, commands: [] }
}

# region: inventory-picture
# A Small Scene has its own Camera, Lights and Environment. Its Nodes stand
# still, and only the large one gets a new `yaw`.
picture : { id : U64, yaw : F32 }, List(Vocabulary.Node) -> Vocabulary.SmallScene
picture = |{ id, yaw }, nodes| {
	turned = Group({ id: 0, pos: { x: 0.0, y: 0.0, z: 0.0 }, rot: Quat.from_yaw(yaw), selected: False }, nodes)
	{
		id,
		camera: { ..Cam.look_at({ x: 0.0, y: 0.7, z: 3.0 }, { x: 0.0, y: 0.0, z: 0.0 }), fov_y: 0.75 },
		nodes: [
			Light(Light.ambient({ r: 0.5, g: 0.55, b: 0.65 })),
			Light(Light.directional({ x: -0.5, y: -0.7, z: -0.6 }, { r: 3.5, g: 3.3, b: 3.0 })),
			turned,
		],
		environment: { ..Environment.default, clear: { r: 0.03, g: 0.035, b: 0.05 } },
		update: OnChange,
	}
}

# endregion

# region: inventory-view
view : Model -> Vocabulary.Scene
view = |model| {
	small_scenes = List.join([
		items.map(|item| picture({ id: item.id, yaw: 0.6 }, item.nodes)),
		items.keep_if(|item| item.id == model.chosen).map(|item| picture({ id: large_id, yaw: model.yaw }, item.nodes)),
	])
	{ ..Scene.empty, environment: { ..Environment.default, clear: { r: 0.012, g: 0.014, b: 0.02 } }, small_scenes, ui: [element(bag(model))] }
}

slot : Model, Item -> Ui.Node
slot = |{ buttons, chosen, .. }, { id, name, .. }| {
	look = buttons.panel({ id, width: Fixed(132.0), theme, focus: Focus.none })
	border = if (id == chosen) { width: 2.0, color: theme.accent } else theme.border
	Panel(
		{ ..look, direction: Col, gap: 6.0, border, child_align: { x: Center, y: Center } },
		[
			Panel({ ..Ui.default_panel, width: Fixed(112.0), height: Fixed(96.0), radius: 6.0, background: theme.field, image: SmallScene(id) }, []),
			Widget.label(theme, name),
		],
	)
}

# endregion

theme : Ui.Theme
theme = Ui.dark

bag : Model -> Ui.Node
bag = |model| {
	chosen = items.keep_if(|item| item.id == model.chosen)
	rows = [items.take_first(2), items.drop_first(2)]
	Panel(
		{ ..Card.panel(theme), direction: Row, gap: 20.0, floating: Ui.float_at(LeftTop, { x: 150.0, y: 90.0 }).floating },
		[
			Widget.column(12.0, rows.map(|row| Widget.row(12.0, row.map(|item| slot(model, item))))),
			Widget.column(
				12.0,
				List.join([
					chosen.map(|{ name, about, .. }| Card.heading(theme, { title: name, details: [about] })),
					[Panel({ ..Ui.default_panel, id: large_id, width: Fixed(320.0), height: Fixed(272.0), radius: 10.0, background: theme.field, image: SmallScene(large_id) }, [])],
				]),
			),
		],
	)
}

element : Ui.Node -> Element
element = |node| node.build({ panel: |config, children| Panel(config, children), text: |text| Text(text) })

start : Model
start = init(Config.empty).model

## Each item has a picture, and the chosen one has a large one too.
expect view(start).small_scenes.map(|small| small.id) == [1, 2, 3, 4, large_id]

## A drag over the large picture turns it alone.
expect {
	left = [MouseButton.code(Left)]
	over = { ..QueryResults.empty, ui: { ..QueryResults.empty.ui, over: [large_id] } }
	at = |x, pressed| { ..Input.empty, pointer: { ..Input.empty.pointer, x, held: left, pressed } }
	pressed = step(start, at(400.0, left), over, 0.016).model
	turned = step(pressed, at(450.0, []), over, 0.016).model
	small = view(turned).small_scenes
	turned.yaw == start.yaw + 0.5 and small.take_first(4) == view(start).small_scenes.take_first(4) and small.last() != view(start).small_scenes.last()
}
