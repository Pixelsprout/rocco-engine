app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0-RC2" }

import cam.Camera as Cam
import mesh.Mesh as Mesh
import pf.Config
import pf.Draw
import pf.Id
import pf.Launch
import pf.Light
import pf.Prefab
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest, PrefabNode, Quat, Vec3]

# The guide pages copy the regions in this file. Run roc scripts/build.roc docs after a change.

Change : [Replace(List(U64), Vocabulary.Node), Hide(List(U64))]

Model : { ids : Id.Ids, placed : U64, yard : U32, changes : List(Change), on_spawns : List(Vocabulary.Draw) }

yard_name = "prefab/yard"

placement : { pos : Vec3, rot : Quat, scale : Vec3 }
placement = { pos: { x: 1.0, y: 0.0, z: 0.0 }, rot: { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }, scale: { x: 1.0, y: 1.0, z: 1.0 } }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Prefabs", width: 800, height: 600 } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	(ids, placed) = Id.empty.fresh()
	{ model: { ids, placed, yard: 0, changes: [], on_spawns: [] }, commands: [Load({ pack: "yard", assets: [yard_name] })] }
}

# region: loaded
# loaded reads the yard once. The Primitives stand on each spawn Marker, and
# the Changes stay the same for every step.
loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, manifest| {
	world = Prefab.world(manifest, { name: yard_name, at: placement })
	spawned = Prefab.tagged(world, "spawn").fold(
		{ ids: model.ids, draws: [] },
		|so_far, spawn| {
			(ids, id) = so_far.ids.fresh()
			size = match Prefab.property(spawn.node, "size") {
				Ok(F32(found)) => found
				_ => 0.5
			}
			ball = { ..Draw.default, id, mesh: Mesh.primitive(Cube), pos: { ..spawn.pos, y: spawn.pos.y + size / 2.0 }, scale: { x: size, y: size, z: size }, tint: { r: 0.95, g: 0.75, b: 0.2 } }
			{ ids, draws: so_far.draws.append(ball) }
		},
	)
	{ ..model, ids: spawned.ids, yard: Mesh.resolve(manifest, yard_name), changes: changes(manifest), on_spawns: spawned.draws }
}

# Hide the Young tree and paint the Big tree's Crown red. A Replace Pose is in
# the yard's own space, so it comes from Prefab.identity, not the placement.
changes : Manifest -> List(Change)
changes = |manifest| {
	yard_path = |name| match Prefab.nodes(manifest, yard_name).find_first(|node| node.name == name) {
		Ok(node) => node.path
		Err(NotFound) => []
	}
	big = yard_path("Big tree")
	own = Prefab.world(manifest, { name: yard_name, at: Prefab.identity })
	red = own.keep_oks(
		|placed| match placed.node.kind {
			Draw(authored) if placed.node.name == "Crown" and placed.path.take_first(big.len()) == big =>
				Ok(Replace(placed.path, Draw({ ..Draw.default, mesh: Mesh.resolve(manifest, authored.mesh), pos: placed.pos, rot: placed.rot, scale: placed.scale, tint: { r: 0.9, g: 0.1, b: 0.1 } })))
			_ => Err(NotTheCrown)
		},
	)
	List.join([[Hide(yard_path("Young tree"))], red])
}

# endregion

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, _input, _results, _dt| { model, commands: [] }

# region: view
view : Model -> Vocabulary.Scene
view = |model| {
	..Scene.empty,
	camera: Cam.look_at({ x: 3.0, y: 5.0, z: 9.0 }, { x: 0.5, y: 1.0, z: 0.0 }),
	nodes: List.join([
		[Light(Light.ambient({ r: 0.3, g: 0.3, b: 0.35 })), Light(Light.sun({ x: -0.4, y: -0.8, z: -0.45 }, { r: 3.0, g: 3.0, b: 3.0 }))],
		[Prefab({ id: model.placed, prefab: model.yard, pos: placement.pos, rot: placement.rot, scale: placement.scale, changes: model.changes })],
		model.on_spawns.map(|ball| Draw(ball)),
	]),
}
# endregion

expect init(Config.empty).commands == [Load({ pack: "yard", assets: ["prefab/yard"] })]

## The yard's Marker sits at (1.2, 0, 1.8) and the yard is placed at x = 1, so
## the ball stands on (2.2, 0, 1.8). Its size property gives its scale.
expect {
	model = loaded(init(Config.empty).model, "yard", fake_manifest)
	balls = model.on_spawns.map(|draw| { pos: draw.pos, scale: draw.scale, mesh: draw.mesh })
	balls == [{ pos: { x: 2.2, y: 0.3, z: 1.8 }, scale: { x: 0.6, y: 0.6, z: 0.6 }, mesh: Mesh.primitive(Cube) }]
}

## The ball's id comes from the game's own Ids, after the placed id.
expect {
	model = loaded(init(Config.empty).model, "yard", fake_manifest)
	model.on_spawns.map(|draw| draw.id) == [2] and model.placed == 1
}

## view places the yard once with the Prefab id from the Manifest.
expect {
	model = loaded(init(Config.empty).model, "yard", fake_manifest)
	placed = view(model).nodes.keep_oks(
		|node| match node {
			Prefab(p) => Ok({ id: p.id, prefab: p.prefab, pos: p.pos })
			_ => Err(NotAPrefab)
		},
	)
	placed == [{ id: 1, prefab: 21, pos: placement.pos }]
}

## The Young tree is hidden, and the Big tree's Crown is red at its Pose in
## the yard's own space. Id 0 takes the Crown's id.
expect {
	model = loaded(init(Config.empty).model, "yard", fake_manifest)
	match model.changes {
		[Hide(hidden), Replace(path, Draw(red))] =>
			hidden == [trees_id, young_id] and path == [trees_id, big_id, crown_id] and red.id == 0
				and red.tint == { r: 0.9, g: 0.1, b: 0.1 } and red.mesh == Mesh.primitive(Sphere)
				and red.pos == { x: -2.4, y: 2.0, z: -1.0 } and red.scale == { x: 2.0, y: 2.0, z: 2.0 }
		_ => Bool.False
	}
}

## The host draws the red Crown with this id, so a Query or the Bridge can
## name it. It sets bit 63, so no id from `Id.fresh` can take it.
expect {
	model = loaded(init(Config.empty).model, "yard", fake_manifest)
	crown = Prefab.node_id(model.placed, [trees_id, big_id, crown_id])
	crown >= 9223372036854775808 and !model.on_spawns.any(|draw| draw.id == crown)
}

trees_id = 2

big_id = 3

young_id = 4

crown_id = 9

fake_node : { path : List(U64), name : Str, kind : Vocabulary.PrefabKind, pos : Vec3, scale : Vec3 } -> PrefabNode
fake_node = |{ path, name, kind, pos, scale }| { path, name, tags: [], properties: [], pos, rot: placement.rot, scale, kind }

# Each fake Manifest entry updates this one.
plain_entry : { name : Str, id : U32, duration : F32, size : { w : U32, h : U32 }, clips : List({ name : Str, id : U32, duration : F32 }), content : [Plain, Prefab(List(PrefabNode)), Heightfield(Vocabulary.Heightfield)] }
plain_entry = { name: "", id: 0, duration: 0.0, size: { w: 0, h: 0 }, clips: [], content: Plain }

unit : Vec3
unit = { x: 1.0, y: 1.0, z: 1.0 }

# The yard and tree of assets/prefabs, cut down and with short ids. Its
# numbers differ from yard.json on purpose: the expected Poses in the expects
# come from these numbers by hand.
fake_manifest : Manifest
fake_manifest = [
	{
		..plain_entry,
		name: "prefab/yard",
		id: 21,
		content: Prefab([
			fake_node({ path: [trees_id], name: "Trees", kind: Group, pos: { x: 0.0, y: 0.0, z: -1.0 }, scale: unit }),
			fake_node({ path: [trees_id, big_id], name: "Big tree", kind: Prefab("prefab/tree"), pos: { x: -2.4, y: 0.0, z: 0.0 }, scale: { x: 2.0, y: 2.0, z: 2.0 } }),
			fake_node({ path: [trees_id, young_id], name: "Young tree", kind: Prefab("prefab/tree"), pos: { x: 0.0, y: 0.0, z: -1.0 }, scale: unit }),
			{ ..fake_node({ path: [5], name: "Spawn", kind: Marker, pos: { x: 1.2, y: 0.0, z: 1.8 }, scale: unit }), tags: ["spawn"], properties: [{ name: "size", value: F32(0.6) }] },
		]),
	},
	{
		..plain_entry,
		name: "prefab/tree",
		id: 22,
		content: Prefab([fake_node({ path: [crown_id], name: "Crown", kind: Draw({ mesh: "primitive/sphere", tint: { r: 0.2, g: 0.55, b: 0.25 }, glow: { r: 0.0, g: 0.0, b: 0.0 }, casts_shadow: Bool.True }), pos: { x: 0.0, y: 1.0, z: 0.0 }, scale: unit })]),
	},
	{ ..plain_entry, name: "primitive/sphere", id: Mesh.primitive(Sphere) },
]
