app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0" }

# guide/install.md copies this region. Run roc scripts/build.roc docs after a change.
# region: game
import cam.Camera as Cam
import mesh.Mesh as Mesh
import pf.Vocabulary exposing [Command, Manifest]
import pf.Config
import pf.Draw
import pf.Input
import pf.Launch
import pf.Scene
import pf.Key
import pf.Light
import pf.QueryResults

# A game with no entities and no positions in the Model.
Card : [Ace, King, Number(U8)]

Model : { hand : List(Card), turns : U64, name : Str, card_mesh : U32 }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| Launch.default

# A plane until a card mesh is on disk. Asking only for names in Config keeps a missing card out of the log.
init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |config| {
	assets = if config.assets.contains("mesh/card") {
		["mesh/card"]
	} else {
		[]
	}
	model = { hand: [Ace, Number(7)], turns: 0, name: "solitaire", card_mesh: Mesh.primitive(Plane) }
	{ model, commands: [Load({ pack: "cards", assets })] }
}

loaded : Model, Str, Manifest -> Model
loaded = |m, _pack, manifest| match List.find_first(manifest, |entry| entry.name == "mesh/card") {
	Ok(entry) => { ..m, card_mesh: entry.id }
	Err(NotFound) => m
}

update : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> Model
update = |m, input, _results, _dt|
	if Key.pressed(input, Space) {
		{ ..m, hand: List.append(m.hand, King), turns: m.turns + 1 }
	} else {
		m
	}

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |m, input, results, dt| { model: update(m, input, results, dt), commands: [] }

ambient : Vocabulary.Light
ambient = Light.ambient({ r: 0.2, g: 0.2, b: 0.2 })

# The BRDF divides diffuse light by pi, so 5.03 (1.6 pi) lights a white surface facing it to 1.6.
sun : Vocabulary.Light
sun = Light.directional({ x: -2.0 / 7.0, y: -3.0 / 7.0, z: -6.0 / 7.0 }, { r: 5.03, g: 5.03, b: 5.03 })

# The Lights, then one Draw for each card.
view : Model -> Vocabulary.Scene
view = |m| {
	cards = List.map_with_index(m.hand, |card, i| Draw(card_draw(m, card, i)))
	nodes = cards.prepend(Light(sun)).prepend(Light(ambient))
	{ ..Scene.empty, camera: Cam.look_at({ x: 0.0, y: 8.0, z: 8.0 }, { x: 0.0, y: 0.0, z: 0.0 }), nodes }
}

card_draw : Model, Card, U64 -> Vocabulary.Draw
card_draw = |m, card, i| {
	tint = match card {
		Ace => { r: 1.0, g: 0.787, b: 0.033 }
		King => { r: 0.604, g: 0.033, b: 0.033 }
		Number(_) => { r: 0.787, g: 0.787, b: 0.787 }
	}
	# The slot number is the draw id, from 1: a card slides to its slot when dealt.
	{ ..Draw.default, id: i + 1, mesh: m.card_mesh, pos: { x: i.to_f32() * 1.2, y: 0.0, z: 0.0 }, scale: { x: 1.0, y: 1.0, z: 1.4 }, tint }
}
# endregion

expect {
	press = { ..Input.empty, pressed: [Key.code(Space)] }
	after = update(init(Config.empty).model, press, QueryResults.empty, 0.1)
	List.len(after.hand) == 3 and after.turns == 1 and after.card_mesh == Mesh.primitive(Plane)
}

expect launch(Config.empty) == Launch.default

expect {
	# Two Lights, then the two cards of the first hand at their slots.
	nodes = view(init(Config.empty).model).nodes
	match nodes {
		[Light(first), Light(second), Draw(ace), Draw(seven)] => first == ambient and second == sun and ace.id == 1 and seven.id == 2 and seven.pos.x == 1.2
		_ => Bool.False
	}
}
expect init(Config.empty).commands == [Load({ pack: "cards", assets: [] })]
expect init({ ..Config.empty, assets: ["mesh/card"] }).commands == [Load({ pack: "cards", assets: ["mesh/card"] })]
expect loaded(init({ ..Config.empty, assets: ["mesh/card"] }).model, "cards", [{ name: "mesh/card", id: 4, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain }]).card_mesh == 4
expect loaded(init(Config.empty).model, "cards", []).card_mesh == Mesh.primitive(Plane)
