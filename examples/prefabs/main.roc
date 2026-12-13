app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", collide: "../../packages/collide/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0-RC2" }

import cam.Camera as Cam
import collide.Ground
import mesh.Mesh as Mesh
import pf.Config
import pf.Draw
import pf.Heightfield
import pf.Id
import pf.Launch
import pf.Light
import pf.Prefab
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest, PrefabNode, Quat, Vec3]

# The guide pages copy the regions in this file. Run roc scripts/build.roc docs after a change.

Change : [Replace(List(U64), Vocabulary.Node), Hide(List(U64))]

Model : { ids : Id.Ids, placed : U64, yard : U32, changes : List(Change), on_spawns : List(Vocabulary.Draw), terrain : List(Vocabulary.Draw) }

yard_name = "prefab/yard"

mound_name = "heightfield/mound"

placement : { pos : Vec3, rot : Quat, scale : Vec3 }
placement = { pos: { x: 1.0, y: 0.0, z: 0.0 }, rot: { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }, scale: { x: 1.0, y: 1.0, z: 1.0 } }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Prefabs", width: 800, height: 600 } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	(ids, placed) = Id.empty.fresh()
	{ model: { ids, placed, yard: 0, changes: [], on_spawns: [], terrain: [] }, commands: [Load({ pack: "yard", assets: [yard_name] })] }
}

# region: loaded
# loaded reads the yard once. The Primitives stand on each spawn Marker, on
# the mound where it lies under one, and the Changes stay the same for every
# step. The yard's Ground node names the mound in an asset property, so the
# Load of the yard loads the mound too.
loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, manifest| {
	mound = Heightfield.find(manifest, mound_name).map_ok(Heightfield.grid)
	ground = match mound {
		Ok(grid) => Ground.heights(grid)
		Err(Missing) => |_x, _z, _from| Miss
	}
	world = Prefab.world(manifest, { name: yard_name, at: placement })
	balls = Prefab.tagged(world, "spawn").map(
		|spawn| {
			size = match Prefab.property(spawn.node, "size") {
				Ok(F32(found)) => found
				_ => 0.5
			}
			floor = match ground(spawn.pos.x, spawn.pos.z, spawn.pos.y + size) {
				Hit(surface) => surface.y
				Miss => spawn.pos.y
			}
			{ ..Draw.default, mesh: Mesh.primitive(Cube), pos: { ..spawn.pos, y: floor + size / 2.0 }, scale: { x: size, y: size, z: size }, tint: { r: 0.95, g: 0.75, b: 0.2 } }
		},
	)
	blocks = match mound {
		Ok(grid) => terrain_blocks(grid)
		Err(Missing) => []
	}
	spawned = with_ids(model.ids, balls)
	terrain = with_ids(spawned.ids, blocks)
	{ ..model, ids: terrain.ids, yard: Mesh.resolve(manifest, yard_name), changes: changes(manifest), on_spawns: spawned.draws, terrain: terrain.draws }
}

# Gives each Draw the next id from `ids`, in order.
with_ids : Id.Ids, List(Vocabulary.Draw) -> { ids : Id.Ids, draws : List(Vocabulary.Draw) }
with_ids = |ids, draws| draws.fold(
	{ ids, draws: [] },
	|so_far, draw| {
		(next, id) = so_far.ids.fresh()
		{ ids: next, draws: so_far.draws.append({ ..draw, id }) }
	},
)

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

# The mound has no GPU copy, so it draws as one cube under each grid cell,
# from below the yard's plane up to the height at the cell's centre.
terrain_blocks : Heightfield.Grid -> List(Vocabulary.Draw)
terrain_blocks = |grid| {
	ground = Ground.heights(grid)
	base = -0.1
	var $blocks = []
	for row in 0..<(grid.rows - 1) {
		for column in 0..<(grid.columns - 1) {
			x = grid.origin.x + (column.to_f32() + 0.5) * grid.cell
			z = grid.origin.z + (row.to_f32() + 0.5) * grid.cell
			top = match ground(x, z, 0.0) {
				Hit(surface) => surface.y
				Miss => crash "terrain_blocks: a cell centre lies off the grid"
			}
			$blocks = $blocks.append({ ..Draw.default, mesh: Mesh.primitive(Cube), pos: { x, y: (top + base) / 2.0, z }, scale: { x: grid.cell, y: top - base, z: grid.cell }, tint: tint_at(top) })
		}
	}
	$blocks
}

# Low ground is the yard's green, and the colour lightens up to 1 m.
tint_at : F32 -> Vocabulary.Rgb
tint_at = |height| {
	t = F32.min(F32.max(height, 0.0), 1.0)
	{ r: 0.35 + 0.35 * t, g: 0.45 + 0.25 * t, b: 0.3 + 0.1 * t }
}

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
		model.terrain.map(|block| Draw(block)),
	]),
}
# endregion

expect init(Config.empty).commands == [Load({ pack: "yard", assets: ["prefab/yard"] })]

## The yard's Marker sits at (1.2, 0, 1.8) and the yard is placed at x = 1, so
## the ball stands on the mound's corner at (2.2, 0.2, 1.8). Its size property
## gives its scale.
expect {
	model = loaded(init(Config.empty).model, "yard", fake_manifest)
	balls = model.on_spawns.map(|draw| { pos: draw.pos, scale: draw.scale, mesh: draw.mesh })
	balls == [{ pos: { x: 2.2, y: 0.5, z: 1.8 }, scale: { x: 0.6, y: 0.6, z: 0.6 }, mesh: Mesh.primitive(Cube) }]
}

## The Ground from the mound's grid answers the height of its first corner.
expect {
	field = Heightfield.find(fake_manifest, mound_name)?
	match Ground.heights(Heightfield.grid(field))(2.2, 1.8, 1.0) {
		Hit(surface) => surface.y == 0.2
		Miss => Bool.False
	}
}

## With no mound, the ball stands on the Marker's own height and no terrain
## draws.
expect {
	model = loaded(init(Config.empty).model, "yard", fake_manifest.drop_last(1))
	model.on_spawns.map(|draw| draw.pos) == [{ x: 2.2, y: 0.3, z: 1.8 }] and model.terrain.is_empty()
}

## The 2 by 2 mound has one cell, so one block draws, with an id after the
## ball's. Its top is the height at the cell's centre.
expect {
	model = loaded(init(Config.empty).model, "yard", fake_manifest)
	blocks = model.terrain.map(|draw| { id: draw.id, x: draw.pos.x, z: draw.pos.z, top: draw.pos.y + draw.scale.y / 2.0 })
	match blocks {
		[block] => block.id == 3 and (block.x - 2.45).abs() < 0.0001 and (block.z - 2.05).abs() < 0.0001 and (block.top - 0.35).abs() < 0.0001
		_ => Bool.False
	}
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

## view draws the ball and the terrain block after the yard.
expect {
	model = loaded(init(Config.empty).model, "yard", fake_manifest)
	ids = view(model).nodes.keep_oks(
		|node| match node {
			Draw(draw) => Ok(draw.id)
			_ => Err(NotADraw)
		},
	)
	ids == [2, 3]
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

# The yard, tree and mound of assets, cut down and with short ids. Its
# numbers differ from yard.json and mound.png on purpose: the expected values
# in the expects come from these numbers by hand. The mound's first corner
# lies under the Spawn Marker.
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
	{
		..plain_entry,
		name: mound_name,
		id: 23,
		size: { w: 2, h: 2 },
		content: Heightfield({ columns: 2, rows: 2, cell: 0.5, scale: 0.05, origin: { x: 2.2, y: 0.1, z: 1.8 }, values: [2, 4, 6, 8] }),
	},
]
