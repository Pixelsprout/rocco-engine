import Field
import VillageCanopy
import VillageGrass
import mesh.Mesh
import pf.Draw
import pf.Material
import pf.Prefab
import pf.Shader
import pf.Vocabulary

Vegetation := [].{
	Settings : { density : U64, distance : F32, wind : Bool, canopy : Bool, grass : Bool, field : Bool, casts_shadow : Bool }
	default : Settings
	default = { density: 22000, distance: 65.0, wind: Bool.True, canopy: Bool.True, grass: Bool.True, field: Bool.True, casts_shadow: Bool.True }

	Placement : { draw : Vocabulary.Draw, asset : Str, group : U64, kind : [Canopy, Plant, Static] }
	Prepared : { source : List(Placement), field : List(Vocabulary.Node), field_plain : List(Vocabulary.Node) }
	empty : Prepared
	empty = { source: [], field: [], field_plain: [] }

	assets : List(Str)
	assets = ["shader/VillageCanopy", "shader/VillageGrass", "image/T_Noise_Terrain"]

	## Builds the Draws that need a material from the game: one for each Draw
	## among the village Prefab's own `nodes`, and the field. `group` is the
	## id of the building Group above a node, or 0. `pack` is the Pack that
	## holds the meshes. The Markers tagged `mesh_info` give each mesh's kind
	## and shader values. The Draw ids count up from 100, where the capture's
	## source range starts.
	prepare : Vocabulary.Manifest, { nodes : List({ placed : Prefab.Placed, group : U64 }), pack : Str } -> Prepared
	prepare = |manifest, { nodes, pack }| {
		shapes = nodes.keep_oks(|each| mesh_info(each.placed.node))
		shape_of = |asset| shapes.find_first(|shape| shape.asset == asset) ?? { ..no_info, asset }
		draws = nodes.keep_oks(
			|{ placed, group }| match placed.node.kind {
				Draw(authored) => Ok({ placed, group, mesh: authored.mesh })
				_ => Err(NotADraw)
			},
		)
		source = draws.map_with_index(
			|{ placed, group, mesh }, i| {
				shape = shape_of(mesh)
				{ draw: { ..mesh_draw(manifest, { shape, pack }), id: 100 + i, pos: placed.pos, rot: placed.rot, scale: placed.scale }, asset: mesh, group, kind: shape.kind }
			},
		)
		field = shapes.keep_if(|shape| shape.kind == Plant).map(
			|shape| {
				base = mesh_draw(manifest, { shape, pack })
				values = VillageGrass.material("village-vegetation", { plant_height: shape.plant_height, vertex_weights: shape.vertex_weights, field_fade: Bool.True })
				field_base = { ..base, material: { ..Material.surface(values), properties: [DoubleSided(Bool.True), Alpha(Mask(0.2))] } }
				Field.placements.keep_if(|placement| placement.asset == shape.asset).map(|placement| { ..field_base, id: placement.id, pos: placement.pos, rot: placement.rot, scale: placement.scale, casts_shadow: Bool.False })
			},
		).join()
		{ shaded, plain } = prepare_field(field)
		{ source, field: shaded, field_plain: plain }
	}

	draw : Placement, Settings -> Vocabulary.Draw
	draw = |placement, settings| {
		base = placement.draw
		use_shader = match placement.kind {
			Canopy => settings.canopy
			Plant => settings.grass
			Static => Bool.True
		}
		{ ..base, casts_shadow: settings.casts_shadow, material: if (use_shader) base.material else Material.default, slot_materials: if (use_shader) base.slot_materials else [] }
	}

	## The field ignores the eye. The grass shader fades plants beyond `distance` plus 10 metres.
	field_nodes : Prepared, Settings -> List(Vocabulary.Node)
	field_nodes = |prepared, settings| if (!settings.field) [] else {
		field = if (settings.grass) prepared.field else prepared.field_plain
		field.keep_if(
			|node| match node {
				Draw(plant) => plant.id - 100000 < settings.density
				_ => Bool.False
			},
		)
	}

	scene_values : Settings, Vocabulary.Vec3 -> List(Shader.Values)
	scene_values = |settings, eye| {
		wind = if (settings.wind) 1.0 else 0.0
		[VillageCanopy.scene("village-vegetation", { wind: wind }), VillageGrass.scene("village-vegetation", { wind: wind, viewer: eye, visibility_distance: settings.distance })]
	}

	configure : Settings, Str -> Settings
	configure = |settings, message| match message {
		"wind" => { ..settings, wind: !settings.wind }
		"canopy" => { ..settings, canopy: !settings.canopy }
		"grass" => { ..settings, grass: !settings.grass }
		"field" => { ..settings, field: !settings.field }
		"casting" => { ..settings, casts_shadow: !settings.casts_shadow }
		_ => match message.split_on("=") {
			["density", number] => match U64.from_str(number) {
				Ok(density) => { ..settings, density: U64.min(density, 22000) }
				Err(_) => settings
			}
			["distance", number] => match F32.from_str(number) {
				Ok(distance) => if (distance >= 0.0 and distance < 1000000.0) { ..settings, distance: F32.max(1.0, F32.min(200.0, distance)) } else settings
				Err(_) => settings
			}
			_ => settings
		}
	}
}

prepare_field : List(Vocabulary.Draw) -> { shaded : List(Vocabulary.Node), plain : List(Vocabulary.Node) }
prepare_field = |field| {
	shaded = field.map(|plant| Draw(plant))
	plain = field.map(|plant| Draw({ ..plant, material: Material.default }))
	{ shaded, plain }
}

canopy_soften : Str -> F32
canopy_soften = |asset| if (asset.starts_with("mesh/Pine_")) 0.6 else 0.85

expect canopy_soften("mesh/Pine_1") == 0.6
expect canopy_soften("mesh/CommonTree_1") == 0.85

MeshInfo : { asset : Str, kind : [Canopy, Plant, Static], leaves : List({ name : Str, index : U32 }), canopy_center : Vocabulary.Vec3, canopy_radius : F32, canopy_base : F32, plant_height : F32, vertex_weights : Bool }

# A mesh with no mesh_info Marker draws as authored.
no_info : MeshInfo
no_info = { asset: "", kind: Static, leaves: [], canopy_center: { x: 0.0, y: 0.0, z: 0.0 }, canopy_radius: 0.0, canopy_base: 0.0, plant_height: 0.0, vertex_weights: Bool.False }

# `leaves` holds each leaf slot as name:index, joined by commas.
mesh_info : Vocabulary.PrefabNode -> Try(MeshInfo, [NotMeshInfo])
mesh_info = |node| {
	if !node.tags.contains("mesh_info") {
		return Err(NotMeshInfo)
	}
	values = (
		Prefab.property(node, "mesh"),
		Prefab.property(node, "kind"),
		Prefab.property(node, "leaves"),
		Prefab.property(node, "canopy_center"),
		Prefab.property(node, "canopy_radius"),
		Prefab.property(node, "canopy_base"),
		Prefab.property(node, "plant_height"),
		Prefab.property(node, "vertex_weights"),
	)
	match values {
		(Ok(Asset(asset)), Ok(Str(kind_name)), Ok(Str(slots)), Ok(Vec3(canopy_center)), Ok(F32(canopy_radius)), Ok(F32(canopy_base)), Ok(F32(plant_height)), Ok(Bool(vertex_weights))) => {
			kind = match kind_name {
				"Canopy" => Canopy
				"Plant" => Plant
				_ => Static
			}
			leaves = slots.split_on(",").keep_oks(
				|slot| match slot.split_on(":") {
					[name, index] => U32.from_str(index).map_ok(|number| { name, index: number })
					_ => Err(NotASlot)
				},
			)
			Ok({ asset, kind, leaves, canopy_center, canopy_radius, canopy_base, plant_height, vertex_weights })
		}
		_ => Err(NotMeshInfo)
	}
}

mesh_draw : Vocabulary.Manifest, { shape : MeshInfo, pack : Str } -> Vocabulary.Draw
mesh_draw = |manifest, { shape, pack }| {
	base = { ..Draw.default, mesh: Mesh.resolve(manifest, shape.asset) }
	match shape.kind {
		Static => base
		Plant => {
			values = VillageGrass.material("village-vegetation", { plant_height: shape.plant_height, vertex_weights: shape.vertex_weights, field_fade: Bool.False })
			{ ..base, material: { ..Material.surface(values), properties: [DoubleSided(Bool.True)] } }
		}
		Canopy => {
			values = VillageCanopy.material("village-vegetation", { canopy_center: shape.canopy_center, canopy_radius: shape.canopy_radius, canopy_base: shape.canopy_base, normal_soften: canopy_soften(shape.asset) })
			{ ..base, slot_materials: shape.leaves.map(|slot| { slot: { mesh: { pack, asset: shape.asset }, source_material: slot.index }, material: { ..Material.surface(values), properties: [DoubleSided(Bool.True)] } }) }
		}
	}
}

## Invalid density values preserve the active vegetation settings.
expect Vegetation.configure(Vegetation.default, "density=invalid") == Vegetation.default

## The supplied field remains complete by default.
expect Vegetation.default.density == 22000

## Field casting stays disabled when source casting changes.
expect Vegetation.configure(Vegetation.default, "casting").casts_shadow == Bool.False

field_reference : List(Vocabulary.Draw), Vegetation.Settings -> List(Vocabulary.Node)
field_reference = |field, settings| if (!settings.field) [] else field.keep_if(|plant| plant.id - 100000 < settings.density).map(|plant| Draw({ ..plant, material: if (settings.grass) plant.material else Material.default }))

expect {
	material = { ..Material.default, properties: [DoubleSided(Bool.True), Alpha(Mask(0.2))] }
	base = { ..Draw.default, mesh: 9, material, casts_shadow: Bool.False, tint: { r: 0.2, g: 0.4, b: 0.6 }, glow: { r: 0.1, g: 0.0, b: 0.0 }, scale: { x: 0.8, y: 1.2, z: 0.9 } }
	field = [
		{ ..base, id: 100003, pos: { x: 11.0, y: 7.0, z: 0.0 } },
		{ ..base, id: 100000, pos: { x: 10.999, y: -3.0, z: 0.0 } },
		{ ..base, id: 100002, pos: { x: 11.001, y: 0.0, z: 0.0 } },
		{ ..base, id: 100001, pos: { x: 0.0, y: 0.0, z: -11.0 } },
	]
	{ shaded, plain } = prepare_field(field)
	prepared = { ..Vegetation.empty, field: shaded, field_plain: plain }
	[0, 1, 2, 3, 4, 22000].all(
		|density| [Bool.True, Bool.False].all(
			|grass| [Bool.True, Bool.False].all(
				|enabled| [1.0, 65.0, 200.0].all(
					|distance| {
						settings = { ..Vegetation.default, density, grass, field: enabled, distance }
						Vegetation.field_nodes(prepared, settings) == field_reference(field, settings)
					},
				),
			),
		),
	)
}

expect Vegetation.field_nodes(Vegetation.empty, Vegetation.default).is_empty()

## Each field Draw takes its mesh's plant values from its mesh_info Marker.
expect {
	manifest = field_meshes.map(|name| { name, id: 4, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain })
	prepared = Vegetation.prepare(manifest, { nodes: field_markers, pack: "village" })
	field = field_markers.keep_oks(|each| mesh_info(each.placed.node)).map(
		|shape| {
			base = mesh_draw(manifest, { shape, pack: "village" })
			values = VillageGrass.material("village-vegetation", { plant_height: shape.plant_height, vertex_weights: shape.vertex_weights, field_fade: Bool.True })
			field_base = { ..base, material: { ..Material.surface(values), properties: [DoubleSided(Bool.True), Alpha(Mask(0.2))] } }
			Field.placements.keep_if(|placement| placement.asset == shape.asset).map(|placement| { ..field_base, id: placement.id, pos: placement.pos, rot: placement.rot, scale: placement.scale, casts_shadow: Bool.False })
		},
	).join()
	field.len() == 22000 and prepared.field.len() == 22000 and prepared.field_plain.len() == 22000 and prepared.source.is_empty() and [0, 1, 12345, 22000].all(
		|density| [Bool.True, Bool.False].all(
			|grass| {
				settings = { ..Vegetation.default, density, grass }
				Vegetation.field_nodes(prepared, settings) == field_reference(field, settings)
			},
		),
	)
}

expect {
	manifest = field_meshes.map(|name| { name, id: 4, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain })
	original = Vegetation.prepare(manifest, { nodes: field_markers, pack: "village" })
	reloaded = Vegetation.prepare(manifest.map(|asset| { ..asset, id: 9 }), { nodes: field_markers, pack: "village" })
	[original.field, original.field_plain].all(
		|nodes| nodes.all(
			|node| match node {
				Draw(plant) => plant.mesh == 4
				_ => Bool.False
			},
		),
	) and [reloaded.field, reloaded.field_plain].all(
		|nodes| nodes.all(
			|node| match node {
				Draw(plant) => plant.mesh == 9
				_ => Bool.False
			},
		),
	)
}

## A Marker gives its leaf slots, and a Draw with no Marker draws as authored.
expect {
	shapes = field_markers.keep_oks(|each| mesh_info(each.placed.node))
	manifest = [{ name: "mesh/Barrel", id: 5, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain }]
	barrel = { path: [99], name: "Props/Barrel2", tags: [], properties: [], pos: { x: 1.0, y: 0.0, z: 2.0 }, rot: { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }, scale: { x: 1.0, y: 1.0, z: 1.0 }, kind: Draw({ mesh: "mesh/Barrel", tint: { r: 1.0, g: 1.0, b: 1.0 }, glow: { r: 0.0, g: 0.0, b: 0.0 }, casts_shadow: Bool.True }) }
	prepared = Vegetation.prepare(manifest, { nodes: [{ placed: { path: barrel.path, node: barrel, pos: barrel.pos, rot: barrel.rot, scale: barrel.scale }, group: 20 }], pack: "village" })
	shapes.len() == 7 and shapes.all(|shape| shape.kind == Plant and shape.leaves == [{ name: "Leaves", index: 0 }, { name: "Flowers", index: 2 }])
		and prepared.source == [{ draw: { ..Draw.default, id: 100, mesh: 5, pos: barrel.pos }, asset: "mesh/Barrel", group: 20, kind: Static }]
}

field_meshes : List(Str)
field_meshes = ["mesh/Clover_1", "mesh/Flower_3_Single", "mesh/Flower_4_Single", "mesh/Grass_Common_Short", "mesh/Grass_Common_Tall", "mesh/Grass_Wispy_Short", "mesh/Grass_Wispy_Tall"]

# One mesh_info Marker for each field mesh.
field_markers : List({ placed : Prefab.Placed, group : U64 })
field_markers = field_meshes.map_with_index(
	|mesh, i| {
		node = {
			path: [i + 1],
			name: mesh,
			tags: ["mesh_info"],
			properties: [
				{ name: "mesh", value: Asset(mesh) },
				{ name: "kind", value: Str("Plant") },
				{ name: "leaves", value: Str("Leaves:0,Flowers:2") },
				{ name: "canopy_center", value: Vec3({ x: 0.0, y: 0.3, z: 0.0 }) },
				{ name: "canopy_radius", value: F32(0.4) },
				{ name: "canopy_base", value: F32(0.0) },
				{ name: "plant_height", value: F32(0.6 + i.to_f32() * 0.1) },
				{ name: "vertex_weights", value: Bool(i % 2 == 0) },
			],
			pos: { x: 0.0, y: 0.0, z: 0.0 },
			rot: { x: 0.0, y: 0.0, z: 0.0, w: 1.0 },
			scale: { x: 1.0, y: 1.0, z: 1.0 },
			kind: Marker,
		}
		{ placed: { path: node.path, node, pos: node.pos, rot: node.rot, scale: node.scale }, group: 0 }
	},
)
