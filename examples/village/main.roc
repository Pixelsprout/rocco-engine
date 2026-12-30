app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", linalg: "../../packages/linalg/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0", ui: "../../packages/ui/main.roc" }

import ui.Ui
import Display
import Capture
import Lighting
import Effects
import Vegetation
import Quality
import cam.Camera as Cam
import linalg.Vec3 as V
import linalg.Quat
import mesh.Mesh as Mesh
import pf.Vocabulary exposing [Command, Manifest, Vec3]
import pf.Config
import pf.Draw
import pf.Environment
import pf.Id
import pf.Input
import pf.Key
import pf.Launch
import pf.Port
import pf.Prefab
import pf.Query
import pf.QueryResults
import pf.Scene

SceneSettings : { lighting : Lighting.Settings, vegetation : Vegetation.Settings }

SceneParts : { settings : SceneSettings, ground : Vocabulary.Node, buildings : List({ id : U64, children : List(Vocabulary.Node) }), statics : List(Vocabulary.Node), source : Vocabulary.Node, field : Vocabulary.Node, after : List(Vocabulary.Node) }

# A Prefab that the village Prefab places. The game sends it as a Prefab Node,
# inside its building's Group when `group` is not 0. `draws` holds its Draws
# in its own space, for the Changes that stop them casting shadows. `lamps`
# holds the Paths of its Lights, for the Changes that turn them off.
Placement : { id : U64, prefab : U32, group : U64, pos : Vec3, rot : Vocabulary.Quat, scale : Vec3, draws : List({ path : List(U64), draw : Vocabulary.Draw }), lamps : List(List(U64)) }

# What the game reads from the village Prefab besides the Draws it shades.
# `buildings` holds the building Group ids. A ray that hits a box in `picks`
# selects that box's building.
Layout : { buildings : List(U64), placements : List(Placement), boxes : List({ pos : Vec3, rot : Vocabulary.Quat, half : Vec3 }), picks : List({ collider : U64, group : U64 }), chimneys : List({ id : U64, pos : Vec3, rot : Vocabulary.Quat, scale : Vec3 }) }

Model : { manifest : Manifest, requested : List(Str), loaded_packs : List(Str), meshes : List(Str), lighting : Lighting.Settings, effects : Effects.Settings, seed : U64, eye : Vec3, yaw : F32, pitch : F32, mode : [Walk, Free, Hero, Tour, Square], time : F32, route_i : U64, selected : U64, captured : Bool, vegetation : Vegetation.Settings, layout : Layout, prepared : Vegetation.Prepared, shadow : Vocabulary.Shadow, parts : [Unbuilt, Built(SceneParts)], capture : Capture.State }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |config| {
	_capture = Capture.start(config.args)
	startup = Quality.startup(config.args)
	{ ..Launch.default, window: Display.window(config, { ..Launch.default.window, title: "Village", samples: startup.samples }), shadow_map: startup.shadow_map, shadow_cascades: startup.shadow_cascades, capacity: { ..Launch.default.capacity, meshes: 128, draws: 32768 } }
}

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |config| { model: { manifest: [], requested: [], loaded_packs: [], meshes: config.assets.keep_if(|name| name.starts_with("mesh/")), lighting: Lighting.default, effects: Effects.default, seed: config.seed, eye: { x: 0.0, y: 1.7, z: 17.0 }, yaw: 0.0, pitch: 0.0, mode: Hero, time: 0.0, route_i: 0, selected: 0, captured: Bool.False, vegetation: config.args.fold(Vegetation.default, |settings, arg| Vegetation.configure(settings, arg.drop_prefix("--"))), layout: empty_layout, prepared: Vegetation.empty, shadow: Quality.appearance(config.args), parts: Unbuilt, capture: Capture.start(config.args) }, commands: [] }

loaded : Model, Str, Manifest -> Model
loaded = |model, pack, manifest| {
	combined = { ..model, manifest: List.join([model.manifest, manifest]), loaded_packs: List.join([model.loaded_packs, [pack]]) }
	if ready(combined) {
		village = read_village(combined.manifest)
		refresh_parts({ ..combined, layout: village.layout, prepared: village.prepared, parts: Unbuilt })
	} else {
		{ ..combined, parts: Unbuilt }
	}
}

village_name = "prefab/village"

# The Pack of the village Prefab and every mesh it names.
village_pack = "village"

empty_layout : Layout
empty_layout = { buildings: [], placements: [], boxes: [], picks: [], chimneys: [] }

# The village Prefab's own nodes are the Draws the game shades, its building
# Groups, the mesh_info Markers and the Prefabs it places. Their nodes hold the
# static parts and the boxes.
read_village : Manifest -> { layout : Layout, prepared : Vegetation.Prepared }
read_village = |manifest| {
	world = Prefab.world(manifest, { name: village_name, at: Prefab.identity })
	own = world.keep_if(|placed| placed.path.len() == placed.node.path.len())
	buildings = own.keep_oks(
		|placed| match (placed.node.kind, Prefab.property(placed.node, "group")) {
			(Group, Ok(I64(_))) => Ok({ path: placed.path, id: own_id(placed.path) })
			_ => Err(NotABuilding)
		},
	)
	group_of = |path| match buildings.find_first(|building| path.starts_with(building.path)) {
		Ok(building) => building.id
		Err(NotFound) => 0
	}
	# The ground's Draw has id 1, so the placed Prefab ids start after it.
	(after_ground, _ground) = Id.empty.fresh()
	placed = own.fold(
		{ ids: after_ground, placements: [] },
		|so_far, node| match node.node.kind {
			Prefab(name) => {
				(next, id) = so_far.ids.fresh()
				parts = Prefab.world(manifest, { name, at: Prefab.identity })
				lamps = parts.keep_oks(
					|part| match part.node.kind {
						Light(_) => Ok(part.path)
						_ => Err(NotALight)
					},
				)
				draws = parts.keep_oks(
					|inner| match inner.node.kind {
						Draw(authored) => Ok({ path: inner.path, draw: { ..Draw.default, mesh: Mesh.resolve(manifest, authored.mesh), pos: inner.pos, rot: inner.rot, scale: inner.scale, tint: authored.tint, glow: authored.glow } })
						_ => Err(NotADraw)
					},
				)
				placement = { id, prefab: Mesh.resolve(manifest, name), group: group_of(node.path), pos: node.pos, rot: node.rot, scale: node.scale, draws, lamps }
				{ ids: next, placements: so_far.placements.append({ path: node.path, placement }) }
			}
			_ => so_far
		},
	)
	boxes = world.keep_oks(
		|node| match node.node.kind {
			Collider(Box(half)) => Ok({ pos: node.pos, rot: node.rot, half: V.mul(half, node.scale) })
			_ => Err(NotABox)
		},
	)
	picks = placed.placements.keep_if(|each| each.placement.group != 0).join_map(
		|{ path, placement }| world.keep_oks(
			|node| match node.node.kind {
				Collider(_) if node.path.len() > path.len() and node.path.starts_with(path) => Ok({ collider: Prefab.node_id(placement.id, node.path.drop_first(path.len())), group: placement.group })
				_ => Err(NotItsBox)
			},
		),
	)
	# Each placed prefab/house_a gives one. HouseC's chimney gives no smoke.
	chimneys = world.keep_if(|node| node.node.name == "HouseA/Prop_Chimney2").map(|node| { id: own_id(node.path), pos: node.pos, rot: node.rot, scale: node.scale })
	layout = { buildings: buildings.map(|building| building.id), placements: placed.placements.map(|each| each.placement), boxes, picks, chimneys }
	{ layout, prepared: Vegetation.prepare(manifest, { nodes: own.map(|node| { placed: node, group: group_of(node.path) }), pack: village_pack }) }
}

route : List(Vec3)
route = [{ x: 0.3, y: 1.7, z: 12.0 }, { x: -0.5, y: 1.7, z: 6.0 }, { x: 0.4, y: 1.7, z: 0.0 }, { x: -0.2, y: 1.7, z: -5.0 }, { x: -1.2, y: 1.7, z: -9.5 }, { x: -2.4, y: 1.7, z: -12.6 }]

set_view : Model, Str -> Model
set_view = |model, name| match name {
	"hero" => { ..model, mode: Hero, time: 0.0 }
	"square" => { ..model, mode: Square, time: 0.0 }
	"walk" => { ..model, mode: Walk, eye: { x: 0.0, y: 1.7, z: 17.0 }, yaw: 0.0, pitch: 0.0, time: 0.0 }
	"tour" => { ..model, mode: Tour, eye: { x: 0.0, y: 1.7, z: 17.0 }, route_i: 0, time: 0.0 }
	"free" => { ..model, mode: Free, eye: camera(model).eye, time: 0.0 }
	"foliage" => { ..model, mode: Free, eye: { x: 10.5, y: 1.1, z: 14.5 }, yaw: 0.85, pitch: -0.1, time: 0.0 }
	"canopy" => { ..model, mode: Free, eye: { x: -13.0, y: 4.0, z: 12.0 }, yaw: -0.71, pitch: 0.4, time: 0.0 }
	_ => model
}

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| {
	if !ready(model) {
		if (Key.pressed(input, Escape)) { model, commands: [Quit] } else match next_request(model) {
			Ok(request) => { model: { ..model, requested: model.requested.append(request.pack) }, commands: [Load({ pack: request.pack, assets: request.assets })] }
			Err(_) => { model, commands: [] }
		}
	} else if model.capture.enabled {
		if (Key.pressed(input, Escape)) { model, commands: [Capture.marker(model.capture, "aborted", model.route_i), Quit] } else capture_step(model, dt)
	} else {
		views = Port.messages(results, "view").fold(model, set_view)
		from_view = { ..views, lighting: Port.messages(results, "lighting").fold(views.lighting, Lighting.compare), effects: Port.messages(results, "effects").fold(views.effects, Effects.compare) }
		from_vegetation = { ..from_view, vegetation: Port.messages(results, "vegetation").fold(from_view.vegetation, Vegetation.configure) }
		from_port = { ..from_vegetation, shadow: Port.messages(results, "quality").fold(from_vegetation.shadow, Quality.configure) }
		vegetation = if (Key.pressed(input, Num4)) Vegetation.configure(from_port.vegetation, "wind") else if (Key.pressed(input, Num5)) Vegetation.configure(from_port.vegetation, "canopy") else if (Key.pressed(input, Num6)) Vegetation.configure(from_port.vegetation, "grass") else if (Key.pressed(input, Num7)) Vegetation.configure(from_port.vegetation, "field") else if (Key.pressed(input, Num8)) Vegetation.configure(from_port.vegetation, "casting") else from_port.vegetation
		controlled = { ..from_port, vegetation }
		chosen = if (Key.pressed(input, Num1)) set_view(controlled, "hero") else if (Key.pressed(input, Num2)) set_view(controlled, "square") else if (Key.pressed(input, Num3)) set_view(controlled, "walk") else if (Key.pressed(input, T)) set_view(controlled, "tour") else if (Key.pressed(input, F)) set_view(controlled, "free") else if (Key.pressed(input, R)) { ..set_view(controlled, "hero"), selected: 0 } else controlled
		effect_keys = [(Num9, "outline"), (Num0, "occlusion"), (C, "colour"), (M, "smoke"), (N, "dust"), (P, "pulse"), (G, "glow"), (H, "controls")]
		controls = effect_keys.fold(chosen.effects, |settings, (key, name)| if (Key.pressed(input, key)) Effects.compare(settings, name) else settings)
		captured = if (Key.pressed(input, Tab)) !chosen.captured else chosen.captured
		looked = { ..chosen, captured, effects: controls, yaw: chosen.yaw - input.mouse.dx * 0.004 + Key.axis(input, E, Q) * dt * 1.6, pitch: clamp(chosen.pitch - input.mouse.dy * 0.003, -1.4, 1.4), time: chosen.time + dt }
		moved = match looked.mode {
			Walk => walk(looked, input, dt)
			Free => walk(looked, input, dt)
			Tour => tour(looked, dt)
			_ => looked
		}
		selected = if (Key.pressed(input, Enter)) match QueryResults.ray(results, 900) {
			Ok(hit) => pick(moved.layout, hit.id)
			Err(_) => 0
		} else moved.selected
		commands = if (Key.pressed(input, Escape)) [Quit] else []
		{ model: refresh_parts({ ..moved, selected }), commands }
	}
}

capture_bool : Bool -> Str
capture_bool = |value| if (value) "true" else "false"

capture_settings : Model -> Command
capture_settings = |model| {
	vegetation = model.vegetation
	effects = model.effects
	lighting = model.lighting
	field_casts = model.prepared.field.any(
		|node| match node {
			Draw(draw) => draw.casts_shadow
			_ => Bool.False
		},
	)
	fields = [
		("density", vegetation.density.to_str()),
		("distance", vegetation.distance.to_str()),
		("wind", capture_bool(vegetation.wind)),
		("canopy", capture_bool(vegetation.canopy)),
		("grass", capture_bool(vegetation.grass)),
		("field", capture_bool(vegetation.field)),
		("source_casts_shadow", capture_bool(vegetation.casts_shadow)),
		("field_casts_shadow", capture_bool(field_casts)),
		("outline", capture_bool(effects.outline)),
		("visible_only", capture_bool(effects.visible_only)),
		("width", effects.width.to_str()),
		("pulse", capture_bool(effects.pulse)),
		("glow", capture_bool(effects.glow)),
		("colour", capture_bool(effects.colour)),
		("smoke", capture_bool(effects.smoke)),
		("dust", capture_bool(effects.dust)),
		("controls", capture_bool(effects.controls)),
		("sun", capture_bool(lighting.sun)),
		("sky", capture_bool(lighting.sky)),
		("exposure", capture_bool(lighting.exposure)),
		("bloom", capture_bool(lighting.bloom)),
		("haze", capture_bool(lighting.haze)),
		("lamps", capture_bool(lighting.lamps)),
		("ground", capture_bool(lighting.ground)),
	]
	Port.tell("village.capture.settings.v1", "{${Str.join_with(fields.map(|(name, value)| "\"${name}\":${value}"), ",")}}")
}

capture_step : Model, F32 -> { model : Model, commands : List(Command) }
capture_step = |model, dt| {
	result = capture_advance(model, dt)
	{ model: refresh_parts(result.model), commands: result.commands }
}

capture_advance : Model, F32 -> { model : Model, commands : List(Command) }
capture_advance = |model, dt| {
	state = model.capture
	transition = match state.phase {
		Loading => {
			capture = { ..state, phase: Warmup, count: 1 }
			prepared = { ..set_view(model, "hero"), selected: house_b, lighting: Lighting.default, vegetation: Vegetation.default, effects: Effects.default, capture }
			{ model: prepared, commands: [Capture.marker(capture, "ready", 0), Capture.marker(capture, "warmup_start", 0), capture_settings(prepared)] }
		}
		Warmup => if state.count >= Capture.warmup(state) {
			capture = { ..state, phase: Route, count: 1, cycle: 1 }
			{ model: { ..set_view(model, "tour"), capture }, commands: [Capture.marker(state, "warmup_end", model.route_i), Capture.marker(capture, "route_start", 0)] }
		} else { model: { ..model, capture: { ..state, count: state.count + 1 } }, commands: [] }
		Route => if state.count >= Capture.length(state) {
			if state.cycle == 1 {
				capture = { ..state, count: 1, cycle: 2 }
				{ model: { ..set_view(model, "tour"), capture }, commands: [Capture.marker(state, "route_end", model.route_i), Capture.marker(capture, "route_start", 0)] }
			} else {
				capture = { ..state, phase: Drain, count: 1 }
				{ model: { ..model, capture }, commands: [Capture.marker(state, "route_end", model.route_i)] }
			}
		} else { model: { ..model, capture: { ..state, count: state.count + 1 } }, commands: [] }
		Drain => if state.count >= Capture.drain(state) {
			{ model: { ..model, capture: { ..state, phase: Done } }, commands: [Capture.marker(state, "complete", model.route_i), Quit] }
		} else { model: { ..model, capture: { ..state, count: state.count + 1 } }, commands: [] }
		Done => { model, commands: [] }
	}
	timed = { ..transition.model, time: transition.model.time + dt }
	moved = if (timed.capture.phase == Route) tour(timed, dt) else timed
	waypoint = if (moved.route_i != transition.model.route_i) [Capture.marker(moved.capture, "waypoint", moved.route_i)] else []
	{ model: moved, commands: List.join([transition.commands, waypoint]) }
}

clamp : F32, F32, F32 -> F32
clamp = |n, lo, hi| F32.max(lo, F32.min(n, hi))

# A ray that hits a building's box selects the building's Group.
pick : Layout, U64 -> U64
pick = |layout, collider| match layout.picks.find_first(|each| each.collider == collider) {
	Ok(found) => found.group
	Err(NotFound) => collider
}

blocked : List({ pos : Vec3, rot : Vocabulary.Quat, half : Vec3 }), Vec3 -> Bool
blocked = |boxes, point| boxes.any(
	|box| {
		local = Quat.rotate(V.sub(point, box.pos), Quat.conjugate(box.rot))
		local.x.abs() < box.half.x + 0.3 and local.z.abs() < box.half.z + 0.3
	},
)

walk : Model, Vocabulary.Input, F32 -> Model
walk = |model, input, dt| {
	forward = Key.axis(input, S, W)
	right = Key.axis(input, A, D)
	vertical = if (model.mode == Free) Key.axis(input, LeftControl, Space) else 0.0
	dir = V.normalize({ x: right * model.yaw.cos() - forward * model.yaw.sin(), y: vertical, z: -forward * model.yaw.cos() - right * model.yaw.sin() })
	speed = if (model.mode == Free) 6.0 else if (Key.held(input, LeftShift)) 3.4 else 1.45
	candidate = V.add(model.eye, V.scale(dir, speed * dt))
	x_only = { ..model.eye, x: clamp(candidate.x, -95.0, 95.0) }
	x = if (model.mode == Walk and blocked(model.layout.boxes, x_only)) model.eye.x else x_only.x
	z_only = { ..model.eye, x, z: clamp(candidate.z, -95.0, 95.0) }
	z = if (model.mode == Walk and blocked(model.layout.boxes, z_only)) model.eye.z else z_only.z
	y = if (model.mode == Walk) 1.7 else clamp(candidate.y, 0.2, 80.0)
	{ ..model, eye: { x, y, z } }
}

tour : Model, F32 -> Model
tour = |model, dt| {
	if (model.time < 1.5) model else match route.get(model.route_i) {
		Err(_) => model
		Ok(target) => {
			delta = V.sub(target, model.eye)
			distance = V.length(delta)
			if (distance <= 1.45 * dt) { ..model, eye: target, route_i: model.route_i + 1 } else { ..model, eye: V.add(model.eye, V.scale(V.normalize(delta), 1.45 * dt)) }
		}
	}
}

camera : Model -> Vocabulary.Camera
camera = |model| {
	view = match model.mode {
		Hero => {
			u = clamp(model.time / 14.0, 0.0, 1.0)
			k = u * u * (3.0 - 2.0 * u)
			Cam.look_at({ x: 3.6 - 1.2 * k, y: 1.9 - 0.15 * k, z: 21.5 - 6.0 * k }, { x: -1.2, y: 2.6, z: -8.0 })
		}
		Square => Cam.look_at({ x: 5.8143424, y: 8.0, z: 13.974774 }, { x: 0.0, y: 2.5, z: -2.0 })
		Tour => Cam.look_at(model.eye, V.add(model.eye, { x: 0.0, y: 0.0, z: -1.0 }))
		_ => Cam.look_at(model.eye, V.add(model.eye, { x: -model.yaw.sin() * model.pitch.cos(), y: model.pitch.sin(), z: -model.yaw.cos() * model.pitch.cos() }))
	}
	{ ..view, fov_y: 1.3089969 }
}

# The id of a building's Group or of a chimney's smoke, from the Path of its
# node in the village Prefab. A duplicate has a new Path, so it has an id of its
# own. Only the nodes of placed Prefabs may set bit 63, so this clears it.
own_id : List(U64) -> U64
own_id = |path| Prefab.node_id(0, path).bitwise_and(9223372036854775807)

# HouseB, which the performance capture selects.
house_b : U64
house_b = own_id([0x6b6d749aad72e909])

# Group ids are apart from draw ids.
source_group_id : U64
source_group_id = 1

field_group_id : U64
field_group_id = 2

group : U64, Bool -> { id : U64, pos : Vec3, rot : Vocabulary.Quat, selected : Bool }
group = |id, selected| { id, pos: V.zero, rot: Quat.identity, selected }

# The placed Prefabs of one building, or with 0 of no building. With the lamps
# off, a Change hides each Light. With shadow casting off, a Change for each
# Draw stops it casting.
prefab_nodes : Model, U64 -> List(Vocabulary.Node)
prefab_nodes = |model, id| model.layout.placements.keep_if(|placement| placement.group == id).map(
	|placement| {
		dark = if (model.lighting.lamps) [] else placement.lamps.map(|path| Hide(path))
		plain = if (model.vegetation.casts_shadow) [] else placement.draws.map(|{ path, draw }| Replace(path, Draw({ ..draw, casts_shadow: Bool.False })))
		changes = List.join([dark, plain])
		Prefab({ id: placement.id, prefab: placement.prefab, pos: placement.pos, rot: placement.rot, scale: placement.scale, changes })
	},
)

source_nodes : Model, U64 -> List(Vocabulary.Node)
source_nodes = |model, id| model.prepared.source.keep_if(|placement| placement.group == id).map(|placement| Draw(Lighting.windows(Vegetation.draw(placement, model.vegetation), { asset: placement.asset, pack: village_pack, settings: model.lighting })))

scene_settings : Model -> SceneSettings
scene_settings = |model| { lighting: model.lighting, vegetation: model.vegetation }

build_parts : Model -> SceneParts
build_parts = |model| {
	settings: scene_settings(model),
	ground: Lighting.ground(model.lighting),
	buildings: model.layout.buildings.map(|id| { id, children: List.join([prefab_nodes(model, id), source_nodes(model, id)]) }),
	statics: prefab_nodes(model, 0),
	source: Group(group(source_group_id, Bool.False), source_nodes(model, 0)),
	field: Group(group(field_group_id, Bool.False), Vegetation.field_nodes(model.prepared, model.vegetation)),
	after: Lighting.nodes(model.lighting),
}

# The parts ignore the eye, so only a settings change rebuilds them.
refresh_parts : Model -> Model
refresh_parts = |model| match model.parts {
	Built(parts) if parts.settings == scene_settings(model) => model
	_ => if (ready(model)) { ..model, parts: Built(build_parts(model)) } else { ..model, parts: Unbuilt }
}

scene_nodes : Model, SceneParts -> List(Vocabulary.Node)
scene_nodes = |model, parts| List.join([[parts.ground], parts.buildings.map(|building| Group(group(building.id, model.selected == building.id), building.children)), parts.statics, [parts.source, parts.field], parts.after])

view : Model -> Vocabulary.Scene
view = |model| if (!ready(model)) loading_view(model) else {
	cam_view = camera(model)
	parts = match model.parts {
		Built(built) if built.settings == scene_settings(model) => built
		_ => build_parts(model)
	}
	nodes = scene_nodes(model, parts)
	environment = Lighting.environment(model.manifest, model.lighting)
	{ ..Scene.empty, camera: cam_view, nodes: List.join([nodes, Effects.emitters(model.manifest, model.seed, model.effects, model.layout.chimneys)]), environment, shadow: model.shadow, shader_values: Vegetation.scene_values(model.vegetation, cam_view.eye), cursor: if (model.captured) Locked else Free, post: Effects.post(model.effects, model.selected), ui: effects_ui(model.effects), queries: [Port.listen("view"), Port.listen("lighting"), Port.listen("vegetation"), Port.listen("quality"), Port.listen("effects"), Query.ray(900, cam_view.eye, V.normalize(V.sub(cam_view.target, cam_view.eye)), 80.0)] }
}

expect {
	boxes = ready_test_model.layout.boxes
	boxes.len() == 2 and blocked(boxes, { x: -6.4, y: 1.7, z: 1.0 }) and blocked(boxes, { x: 3.9, y: 1.7, z: -1.6 }) and !blocked(boxes, { x: 0.0, y: 1.7, z: 5.0 })
}
expect {
	start = { ..ready_test_model, mode: Walk, eye: { x: -3.09, y: 1.7, z: 1.0 } }
	moved = walk(start, { ..Input.empty, held: [Key.code(A)] }, 1.0 / 120.0)
	moved.eye.x == start.eye.x
}
expect {
	start = init(Config.empty).model
	camera(start).eye == { x: 3.6, y: 1.9, z: 21.5 } and V.length(V.sub(camera({ ..start, time: 14.0 }).eye, { x: 2.4, y: 1.75, z: 15.5 })) < 0.00001
}

ready : Model -> Bool
ready = |model| requests(model).all(|request| model.loaded_packs.contains(request.pack)) and expected_assets.all(|asset| model.manifest.any(|entry| entry.name == asset and entry.id != 0)) and model.manifest.all(|entry| entry.id != 0)

# A Load's loaded fires once its whole closure is in, and the host gives no
# progress. One Pack per mesh, one at a time, lets the loading screen count
# the meshes; the village Pack then finds its meshes loaded.
requests : Model -> List({ pack : Str, assets : List(Str) })
requests = |model| List.join([model.meshes.map(|asset| { pack: asset, assets: [asset] }), [{ pack: village_pack, assets: [village_name] }, { pack: "lighting", assets: Lighting.assets }, { pack: "village-vegetation", assets: Vegetation.assets }, { pack: "effects", assets: Effects.assets }]])

# The next Pack to ask for, once the last one has loaded. Each Load goes once.
next_request : Model -> Try({ pack : Str, assets : List(Str) }, [NotFound, Waiting])
next_request = |model| if (model.requested.any(|pack| !model.loaded_packs.contains(pack))) Err(Waiting) else requests(model).find_first(|request| !model.requested.contains(request.pack))

expected_assets : List(Str)
expected_assets = List.join([[village_name], Lighting.assets, Vegetation.assets.keep_if(|asset| !Lighting.assets.contains(asset)), Effects.assets])

loading_view : Model -> Vocabulary.Scene
loading_view = |model| {
	failed = model.manifest.any(|entry| entry.id == 0)
	title = if (failed) "Village could not load" else "Loading village"
	progress = if (failed) "Read the host log. Press Escape to exit." else {
		shown = List.join([model.meshes, expected_assets])
		"${shown.keep_if(|asset| model.manifest.any(|entry| entry.name == asset and entry.id != 0)).len().to_str()} / ${shown.len().to_str()} assets"
	}
	panel = { ..Ui.panel(CenterCenter, { x: 0.0, y: 0.0 }), direction: Col, gap: 16.0, child_align: { x: Center, y: Center } }
	{ ..Scene.empty, environment: { ..Environment.default, clear: { r: 0.025, g: 0.04, b: 0.055 } }, ui: [Panel(panel, [Text({ ..Ui.label(title), size: 36.0 }), Text(Ui.label(progress))])] }
}

expect view(init(Config.empty).model).nodes.is_empty()
expect !ready(init(Config.empty).model)
expect {
	start = init(Config.empty).model
	manifest = expected_assets.map(|asset| { name: asset, id: 4, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain })
	full = { ..start, loaded_packs: requests(start).map(|request| request.pack), manifest, prepared: read_village(manifest).prepared }
	ready(full) and !view(full).nodes.is_empty() and view(full).ui.is_empty()
}
expect {
	start = init(Config.empty).model
	manifest = expected_assets.map(|asset| { name: asset, id: 0, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain })
	failed = loaded(start, "village", manifest)
	!ready(failed) and view(failed).nodes.is_empty() and !view(failed).ui.is_empty()
}

expect {
	start = init(Config.empty).model
	manifest = expected_assets.map(|name| { name, id: 4, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain })
	partial = { ..start, loaded_packs: requests(start).map(|request| request.pack).keep_if(|pack| pack != "village-vegetation"), manifest }
	!ready(partial)
}
expect {
	start = init(Config.empty).model
	manifest = expected_assets.map(|name| { name: if (name == "shader/VillageGround") "extra" else name, id: 4, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain })
	!ready({ ..start, loaded_packs: requests(start).map(|request| request.pack), manifest })
}

effects_ui : Effects.Settings -> List(Vocabulary.Element)
effects_ui = |settings| if settings.controls {
	panel = { ..Ui.float_at(LeftTop, { x: 16.0, y: 16.0 }), direction: Col, gap: 5.0, pad: { left: 12.0, right: 12.0, top: 10.0, bottom: 10.0 }, background: { r: 0.02, g: 0.03, b: 0.04, a: 1.0 } }
	[Panel(panel, [Text(Ui.label("9 Outline | 0 Visible / through walls")), Text(Ui.label("C Colour | M Smoke | N Dust")), Text(Ui.label("P Pulse | G Glow | H Hide controls"))])]
} else []

expect Effects.post(Effects.default, 0).len() == 1
expect Effects.post(Effects.default, 20).len() == 2
expect Effects.post(Effects.compare(Effects.default, "none"), 20).is_empty()

ready_test_model : Model
ready_test_model = {
	start = init(Config.empty).model
	manifest = List.join([waiting_for_village.manifest, village_manifest])
	village = read_village(manifest)
	{ ..start, loaded_packs: requests(start).map(|request| request.pack), manifest, layout: village.layout, prepared: village.prepared, selected: test_house }
}

reference_view : Model -> Vocabulary.Scene
reference_view = |model| if (!ready(model)) loading_view(model) else {
	cam_view = camera(model)
	source = |id| model.prepared.source.keep_if(|placement| placement.group == id).map(|placement| Draw(Lighting.windows(Vegetation.draw(placement, model.vegetation), { asset: placement.asset, pack: village_pack, settings: model.lighting })))
	identity = |id| { id, pos: V.zero, rot: Quat.identity, selected: model.selected == id }
	casting = |draws| if (model.vegetation.casts_shadow) [] else draws.map(|{ path, draw }| Replace(path, Draw({ ..draw, casts_shadow: Bool.False })))
	dark = |paths| if (model.lighting.lamps) [] else paths.map(|path| Hide(path))
	prefabs = |id| model.layout.placements.keep_if(|placement| placement.group == id).map(|placement| Prefab({ id: placement.id, prefab: placement.prefab, pos: placement.pos, rot: placement.rot, scale: placement.scale, changes: List.join([dark(placement.lamps), casting(placement.draws)]) }))
	buildings = model.layout.buildings.map(|id| Group(identity(id), List.join([prefabs(id), source(id)])))
	nodes = List.join([[Lighting.ground(model.lighting)], buildings, prefabs(0), [Group(identity(1), source(0)), Group(identity(2), Vegetation.field_nodes(model.prepared, model.vegetation))], Lighting.nodes(model.lighting)])
	environment = Lighting.environment(model.manifest, model.lighting)
	{ ..Scene.empty, camera: cam_view, nodes: List.join([nodes, Effects.emitters(model.manifest, model.seed, model.effects, model.layout.chimneys)]), environment, shadow: model.shadow, shader_values: Vegetation.scene_values(model.vegetation, cam_view.eye), cursor: if (model.captured) Locked else Free, post: Effects.post(model.effects, model.selected), ui: effects_ui(model.effects), queries: [Port.listen("view"), Port.listen("lighting"), Port.listen("vegetation"), Port.listen("quality"), Port.listen("effects"), Query.ray(900, cam_view.eye, V.normalize(V.sub(cam_view.target, cam_view.eye)), 80.0)] }
}

expect {
	built = refresh_parts(ready_test_model)
	cameras = ["hero", "square", "walk", "tour", "free", "foliage", "canopy"].map(|name| set_view(built, name))
	vegetation = ["wind", "canopy", "grass", "field", "casting", "density=0", "density=1", "density=12345", "density=22000", "distance=1", "distance=65", "distance=200"].map(|message| { ..built, vegetation: Vegetation.configure(built.vegetation, message) })
	lighting = ["all", "none", "sun", "sky", "exposure", "bloom", "haze", "lamps", "ground"].map(|message| { ..built, lighting: Lighting.compare(built.lighting, message) })
	effects = ["all", "none", "outline", "occlusion", "colour", "smoke", "dust", "pulse", "glow", "controls"].map(|message| { ..built, effects: Effects.compare(built.effects, message) })
	other = [{ ..built, time: 14.0 }, { ..built, selected: 0 }, { ..built, selected: test_house }, { ..built, selected: house_b }, { ..built, captured: Bool.True }, { ..set_view(built, "free"), eye: { x: -95.0, y: 80.0, z: 95.0 } }, { ..set_view(built, "free"), eye: { x: 95.0, y: 0.2, z: -95.0 } }]
	List.join([cameras, vegetation, lighting, effects, other]).all(|model| view(model) == reference_view(model) and view(refresh_parts(model)) == reference_view(model))
}

expect {
	built = refresh_parts(ready_test_model)
	controls = [Num1, Num2, Num3, Num4, Num5, Num6, Num7, Num8, Num9, Num0, C, M, N, P, G, H, T, F, R, Tab, Enter]
	checked = controls.fold(
		{ model: built, matches: Bool.True },
		|state, key| {
			next = step(state.model, { ..Input.empty, pressed: [Key.code(key)] }, QueryResults.empty, 1.0 / 120.0).model
			{ model: next, matches: state.matches and view(next) == reference_view(next) }
		},
	)
	checked.matches
}

expect {
	built = refresh_parts(ready_test_model)
	changed_manifest = { ..built, manifest: built.manifest.map(|asset| { ..asset, id: 9 }) }
	reloaded = loaded(changed_manifest, "repeat", [])
	failed = loaded(built, "failed", [{ name: "failed", id: 0, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain }])
	view(reloaded) == reference_view(reloaded) and reloaded.prepared.source.all(|placement| placement.draw.mesh == 9) and !ready(failed) and failed.parts == Unbuilt and view(failed) == reference_view(failed)
}

## The Scene Nodes do not depend on the eye. The grass shader fades distant plants.
expect {
	built = refresh_parts(set_view(ready_test_model, "free"))
	corner = refresh_parts({ ..built, eye: { x: -95.0, y: 80.0, z: 95.0 } })
	view(corner).nodes == view(built).nodes and corner.parts == built.parts
}

expect {
	field = [
		{ ..Draw.default, id: 100003, pos: { x: -74.0, y: 0.0, z: 17.0 } },
		{ ..Draw.default, id: 100000, pos: { x: 74.0, y: 0.0, z: -5.0 } },
		{ ..Draw.default, id: 100002, pos: { x: -74.0, y: 0.0, z: -17.0 } },
		{ ..Draw.default, id: 100001, pos: { x: 74.0, y: 0.0, z: 5.0 } },
	]
	prepared = { source: ready_test_model.prepared.source.take_first(4), field: field.map(|plant| Draw(plant)), field_plain: field.map(|plant| Draw(plant)) }
	start = refresh_parts({ ..set_view(ready_test_model, "tour"), prepared })
	checked = List.repeat({}, 3600).fold(
		{ model: start, matches: Bool.True },
		|state, _| {
			next = step(state.model, Input.empty, QueryResults.empty, 1.0 / 120.0).model
			{ model: next, matches: state.matches and view(next) == reference_view(next) }
		},
	)
	checked.matches and checked.model.route_i == 6
}

expect {
	start = { ..ready_test_model, capture: Capture.start(["--capture-route=operation-v1"]) }
	first = capture_step(start, 1.0 / 120.0)
	first.model.selected == house_b and first.model.capture.count == 1 and first.commands.len() == 3
}
expect {
	start = { ..ready_test_model, capture: { ..Capture.start(["--capture-route=full-v1"]), phase: Warmup, count: 1800 } }
	first = capture_step(start, 1.0 / 120.0)
	first.model.mode == Tour and first.model.capture.phase == Route and first.model.capture.count == 1 and first.model.capture.cycle == 1
}
expect {
	start = { ..ready_test_model, capture: { ..Capture.start(["--capture-route=full-v1"]), phase: Route, count: 3600, cycle: 1 } }
	first = capture_step(start, 1.0 / 120.0)
	first.model.eye == { x: 0.0, y: 1.7, z: 17.0 } and first.model.capture.count == 1 and first.model.capture.cycle == 2
}
expect {
	start = { ..ready_test_model, capture: { ..Capture.start(["--capture-route=full-v1"]), phase: Drain, count: 120, cycle: 2 } }
	first = capture_step(start, 1.0 / 120.0)
	first.model.capture.phase == Done and first.commands.last() == Ok(Quit)
}

capture_test_run : Model, U64 -> { model : Model, warmup : U64, route : U64, drain : U64, done : U64, selected : Bool, events : List({ step : U64, message : Str }) }
capture_test_run = |model, steps| List.repeat({}, steps).map_with_index(|_, i| i + 1).fold(
	{ model, warmup: 0, route: 0, drain: 0, done: 0, selected: Bool.True, events: [] },
	|state, step_i| {
		next = capture_advance(state.model, 1.0 / 120.0)
		messages = next.commands.map(
			|command| match command {
				Tell(message) => if (message.port == "village.capture.v1") [message.msg] else []
				_ => []
			},
		).join()
		{
			model: next.model,
			warmup: state.warmup + if (next.model.capture.phase == Warmup) 1 else 0,
			route: state.route + if (next.model.capture.phase == Route) 1 else 0,
			drain: state.drain + if (next.model.capture.phase == Drain) 1 else 0,
			done: state.done + if (next.model.capture.phase == Done) 1 else 0,
			selected: state.selected and next.model.selected == house_b,
			events: List.join([state.events, messages.map(|message| { step: step_i, message })]),
		}
	},
)

expect {
	start = init({ ..Config.empty, args: ["--capture-route=full-v1"] }).model
	waiting = step(start, Input.empty, QueryResults.empty, 1.0 / 120.0)
	waiting.model.capture == start.capture
}
expect {
	start = init({ ..Config.empty, args: ["--capture-route=full-v1"] }).model
	finished = capture_test_run(start, 9121)
	finished.warmup == 1800 and finished.route == 7200 and finished.drain == 120 and finished.done == 1 and finished.selected and finished.events.len() == 20 and [
		{ step: 1, message: "ready|0|1|0|full" },
		{ step: 1801, message: "route_start|1|1|0|full" },
		{ step: 5401, message: "route_end|1|3600|6|full" },
		{ step: 5401, message: "route_start|2|1|0|full" },
		{ step: 9001, message: "route_end|2|3600|6|full" },
		{ step: 9121, message: "complete|2|120|6|full" },
	].all(|event| finished.events.contains(event))
}
expect {
	start = init({ ..Config.empty, args: ["--capture-route=full-v1"] }).model
	warmed = capture_test_run(start, 1800).model
	compared = List.repeat({}, 3600).fold(
		{ captured: warmed, source: set_view(warmed, "tour"), equal: Bool.True },
		|state, _| {
			captured = capture_advance(state.captured, 1.0 / 120.0).model
			source = tour({ ..state.source, time: state.source.time + 1.0 / 120.0 }, 1.0 / 120.0)
			{ captured, source, equal: state.equal and camera(captured) == camera(source) }
		},
	)
	warmed.mode == Hero and warmed.capture.count == 1800 and V.length(V.sub(camera(warmed).eye, { x: 2.4, y: 1.75, z: 15.5 })) < 0.00001 and compared.equal and compared.captured.route_i == 6 and compared.captured.capture.count == 3600
}

## loaded reads the source placements from the village Prefab: one for each
## of its own Draws, with the id of the building Group above it.
expect {
	model = loaded(waiting_for_village, "village", village_manifest)
	model.prepared.source.map(|placement| (placement.asset, placement.group, placement.kind)) == [("mesh/CommonTree_1", 0, Canopy), ("mesh/Grass_Common_Short", 0, Plant), ("mesh/Window_Wide_Round1", test_house, Static)]
}

## view places the static props at the root and House A's Prefab inside its
## Group, which carries the selection. The window is a Draw of the game's own.
expect {
	nodes = view(ready_test_model).nodes
	prefab_at_root = nodes.keep_oks(
		|node| match node {
			Prefab(placed) => Ok(placed.prefab)
			_ => Err(NotAPrefab)
		},
	)
	house = nodes.keep_oks(
		|node| match node {
			Group(building, children) if building.id == test_house => Ok((building.selected, children.len()))
			_ => Err(NotHouseA)
		},
	)
	prefab_at_root == [32] and house == [(Bool.True, 2)]
}

## A ray hit on House A's box selects its Group. Any other box keeps its own id.
expect {
	layout = ready_test_model.layout
	house_a = layout.placements.find_first(|placement| placement.prefab == 33)?
	pick(layout, Prefab.node_id(house_a.id, [22])) == test_house and pick(layout, 77) == 77 and layout.picks.len() == 1
}

## The smoke rises from the chimney in House A's Prefab.
expect ready_test_model.layout.chimneys.map(|chimney| { pos: chimney.pos, rot: chimney.rot, scale: chimney.scale }) == [{ pos: { x: -6.0, y: 5.0, z: 2.0 }, rot: Quat.identity, scale: unit }]

## A placement saved on House A's Group moves its Prefab, window, chimney and
## walking box together. A turn of 90 degrees takes (x, z) to (z, -x).
expect {
	turn = { x: 0.0, y: 0.70710677, z: 0.0, w: 0.70710677 }
	village = read_village(village_manifest_with({ pos: { x: 1.0, y: 0.0, z: 0.0 }, rot: turn, scale: V.scale(unit, 0.5) }))
	layout = village.layout
	is_at = |pos, wanted| V.length(V.sub(pos, wanted)) < 0.0001
	house = layout.placements.find_first(|placement| placement.group == test_house)?
	window = village.prepared.source.find_first(|placement| placement.group == test_house)?.draw
	chimney = layout.chimneys.first()?
	box = layout.boxes.find_first(|each| is_at(each.pos, { x: 1.5, y: 1.5, z: 3.2 }))?
	walks = [{ x: 1.5, y: 1.7, z: 4.9 }, { x: 3.0, y: 1.7, z: 3.2 }, { x: -6.4, y: 1.7, z: 1.0 }].map(|point| blocked(layout.boxes, point))
	is_at(house.pos, { x: 1.0, y: 0.0, z: 0.0 }) and is_at(house.scale, V.scale(unit, 0.5)) and is_at(window.pos, { x: 0.5, y: 0.0, z: 4.2 }) and is_at(window.scale, V.scale(unit, 0.5)) and is_at(chimney.pos, { x: 2.0, y: 2.5, z: 3.0 }) and is_at(box.half, { x: 1.5, y: 1.5, z: 1.0 }) and walks == [Bool.True, Bool.False, Bool.False]
}

## The checks and the capture tools know the four houses of village.json by
## these ids, in `Village.houses` and scripts/village_capture_summary.py.
expect [0x9057650765bacd2f, 0x6b6d749aad72e909, 0xe966c7bb0013c3f9, 0xd0fda24d9e4abfff].map(|node| own_id([node])) == [3248842207799745014, 1010077498104054085, 2272982806698586981, 6645630663350971285]

## A second HouseA has its own ids and the names and properties of the first.
## Each house draws once, in its own Group and at its own place.
expect {
	houses = view(two_houses).nodes.keep_oks(
		|node| match node {
			Group(building, [Prefab(house), Draw(window)]) => Ok({ id: building.id, prefab: house.prefab, house: house.pos.x, window: window.pos.x })
			_ => Err(NotAHouse)
		},
	)
	match houses {
		[first, second] => first.id != second.id and first == { id: first.id, prefab: 33, house: 0.0, window: -8.4 } and second == { id: second.id, prefab: 33, house: 20.0, window: 11.6 }
		_ => Bool.False
	}
}

## Each House A has smoke of its own above its own chimney.
expect {
	smoke = view(two_houses).nodes.keep_oks(
		|node| match node {
			Emitter(emitter) if emitter.blend == Alpha => Ok({ id: emitter.id, pos: emitter.pos })
			_ => Err(NotSmoke)
		},
	)
	match smoke {
		[first, second] => first.id != second.id and V.length(V.sub(first.pos, { x: -6.0, y: 8.2, z: 2.0 })) < 0.0001 and V.length(V.sub(second.pos, { x: 14.0, y: 8.2, z: 2.0 })) < 0.0001
		_ => Bool.False
	}
}

## The walls of each House A stop a walk, and the ground between them does not.
expect {
	stops = |x| {
		start = { ..two_houses, mode: Walk, eye: { x, y: 1.7, z: 1.0 } }
		walk(start, { ..Input.empty, held: [Key.code(A)] }, 1.0 / 120.0).eye.x == x
	}
	[-3.09, 16.91, 5.0].map(stops) == [Bool.True, Bool.True, Bool.False]
}

## Enter selects the House A whose wall the centre ray hits, and only that one
## gets the highlight.
expect {
	houses = |model| view(model).nodes.keep_oks(
		|node| match node {
			Group(building, [Prefab(house), ..]) => Ok({ prefab_node: house.id, selected: building.selected })
			_ => Err(NotAHouse)
		},
	)
	highlighted = houses(two_houses).map(
		|house| {
			wall = Prefab.node_id(house.prefab_node, [22])
			results = { ..QueryResults.empty, rays: [{ owner: 900, slot: 0, id: wall, point: V.zero, normal: V.zero, distance: 1.0 }] }
			entered = step(two_houses, { ..Input.empty, pressed: [Key.code(Enter)] }, results, 1.0 / 120.0).model
			houses(entered).map(|each| each.selected)
		},
	)
	highlighted == [[Bool.True, Bool.False], [Bool.False, Bool.True]]
}

## The lamps switch takes out the lamps of each House A.
expect {
	hidden = |settings| view({ ..two_houses, lighting: settings }).nodes.keep_oks(
		|node| match node {
			Group(_, [Prefab(placed), ..]) => Ok(placed.changes)
			_ => Err(NotAHouse)
		},
	)
	hidden(Lighting.default) == [[], []] and hidden(Lighting.compare(Lighting.default, "lamps")) == [[Hide([23])], [Hide([23])]]
}

## With shadow casting off, a Change stops each static Draw casting.
expect {
	model = { ..ready_test_model, vegetation: Vegetation.configure(ready_test_model.vegetation, "casting") }
	changes = view(model).nodes.keep_oks(
		|node| match node {
			Prefab(placed) => Ok(placed.changes)
			_ => Err(NotAPrefab)
		},
	)
	match changes {
		[[Replace(path, Draw(rock))]] => path == [11] and rock.id == 0 and rock.mesh == 44 and !rock.casts_shadow and rock.pos == { x: 1.0, y: 0.0, z: 19.0 }
		_ => Bool.False
	}
}

## House A's Prefab holds its own lamps, and the root holds the other four. The
## lamps switch takes out both.
expect {
	lamps = |settings| {
		nodes = view({ ..ready_test_model, lighting: settings }).nodes
		at_root = nodes.keep_oks(
			|node| match node {
				Light(Point(lamp)) => Ok(lamp.pos.z)
				_ => Err(NotALamp)
			},
		)
		house = nodes.join_map(
			|node| match node {
				Group(_, [Prefab(placed), ..]) => placed.changes
				_ => []
			},
		)
		{ at_root, house }
	}
	lamps(Lighting.default) == { at_root: [-16.279999, -16.279999, 3.9499998, 6.0499997], house: [] } and lamps(Lighting.compare(Lighting.default, "lamps")) == { at_root: [], house: [Hide([23])] }
}

## The village Pack holds every mesh, so each leaf and window slot names it.
expect {
	slots = view(ready_test_model).nodes.join_map(
		|node| match node {
			Group(_, children) => children.join_map(
				|child| match child {
					Draw(draw) => draw.slot_materials.map(|slot| slot.slot.mesh)
					_ => []
				},
			)
			_ => []
		},
	)
	slots == [{ pack: "village", asset: "mesh/Window_Wide_Round1" }, { pack: "village", asset: "mesh/CommonTree_1" }]
}

## Each mesh in the Config loads as its own Pack, one per step, and the
## village Pack loads only after every mesh Pack.
expect {
	config = { ..Config.empty, assets: ["image/village_dust", "mesh/Barrel", "mesh/Bench", "prefab/village", "sky/village"] }
	loads_sent(init(config).model, 16) == [
		{ pack: "mesh/Barrel", assets: ["mesh/Barrel"] },
		{ pack: "mesh/Bench", assets: ["mesh/Bench"] },
		{ pack: village_pack, assets: [village_name] },
		{ pack: "lighting", assets: Lighting.assets },
		{ pack: "village-vegetation", assets: Vegetation.assets },
		{ pack: "effects", assets: Effects.assets },
	]
}

## A mesh in both its own Pack and the village Pack's closure has two
## Manifest lines with one id. The village is the same as with one line.
expect {
	meshes = village_manifest.keep_if(|entry| entry.name.starts_with("mesh/"))
	twice = loaded(meshes.fold(waiting_for_village, |model, entry| loaded(model, entry.name, [entry])), village_pack, village_manifest)
	once = loaded(waiting_for_village, village_pack, village_manifest)
	ready(twice) and view(twice) == view(once)
}

## A step while a Load is in flight sends nothing, so each Load goes once.
expect {
	config = { ..Config.empty, assets: ["mesh/Barrel", "mesh/Bench"] }
	first = step(init(config).model, Input.empty, QueryResults.empty, 1.0 / 120.0)
	waiting = step(first.model, Input.empty, QueryResults.empty, 1.0 / 120.0)
	arrived = step(loaded(waiting.model, "mesh/Barrel", [{ ..plain_entry, name: "mesh/Barrel", id: 4 }]), Input.empty, QueryResults.empty, 1.0 / 120.0)
	first.commands == [Load({ pack: "mesh/Barrel", assets: ["mesh/Barrel"] })] and waiting.commands.is_empty() and arrived.commands == [Load({ pack: "mesh/Bench", assets: ["mesh/Bench"] })]
}

# Steps the model up to `steps` times. Each Load gets its assets back with
# id 4 before the next step.
loads_sent : Model, U64 -> List({ pack : Str, assets : List(Str) })
loads_sent = |model, steps| if (steps == 0) [] else {
	sent = step(model, Input.empty, QueryResults.empty, 1.0 / 120.0)
	match sent.commands {
		[Load(load)] => List.join([[load], loads_sent(loaded(sent.model, load.pack, load.assets.map(|name| { ..plain_entry, name, id: 4 })), steps - 1)])
		_ => []
	}
}

# House A in the cut-down village.
test_house : U64
test_house = own_id([6])

# Every Pack but the village's is loaded.
waiting_for_village : Model
waiting_for_village = {
	start = init(Config.empty).model
	others = expected_assets.keep_if(|name| !village_manifest.any(|entry| entry.name == name))
	{ ..start, loaded_packs: requests(start).map(|request| request.pack).keep_if(|pack| pack != "village"), manifest: others.map(|name| { ..plain_entry, name, id: 4 }) }
}

plain_entry : { name : Str, id : U32, duration : F32, size : { w : U32, h : U32 }, bounds : { min : Vocabulary.Vec3, max : Vocabulary.Vec3 }, clips : List({ name : Str, id : U32, duration : F32 }), scatters : List(Vocabulary.ChunkScatter), content : [Plain, Prefab(List(Vocabulary.PrefabNode)), World({ nodes : List(Vocabulary.PrefabNode), grid : Vocabulary.WorldGrid }), Heightfield(Vocabulary.Heightfield)] }
plain_entry = { name: "", id: 0, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain }

unit : Vec3
unit = { x: 1.0, y: 1.0, z: 1.0 }

fake_node : { path : List(U64), name : Str, kind : Vocabulary.PrefabKind, pos : Vec3 } -> Vocabulary.PrefabNode
fake_node = |{ path, name, kind, pos }| { path, name, tags: [], properties: [], pos, rot: Quat.identity, scale: unit, kind }

fake_draw : Str -> Vocabulary.PrefabKind
fake_draw = |mesh| Draw({ mesh, tint: unit_rgb, glow: { r: 0.0, g: 0.0, b: 0.0 }, casts_shadow: Bool.True })

unit_rgb : Vocabulary.Rgb
unit_rgb = { r: 1.0, g: 1.0, b: 1.0 }

fake_info : { path : List(U64), mesh : Str, kind : Str } -> Vocabulary.PrefabNode
fake_info = |{ path, mesh, kind }| {
	..fake_node({ path, name: mesh, kind: Marker, pos: V.zero }),
	tags: ["mesh_info"],
	properties: [
		{ name: "mesh", value: Asset(mesh) },
		{ name: "kind", value: Str(kind) },
		{ name: "leaves", value: Str("Leaves:1") },
		{ name: "canopy_center", value: Vec3({ x: 0.0, y: 2.0, z: 0.0 }) },
		{ name: "canopy_radius", value: F32(1.5) },
		{ name: "canopy_base", value: F32(1.0) },
		{ name: "plant_height", value: F32(0.5) },
		{ name: "vertex_weights", value: Bool(Bool.True) },
	],
}

# A cut-down village: a tree, a plant and a window of its own, a house of
# static parts with a box, and the static props with a box.
village_manifest : Vocabulary.Manifest
village_manifest = village_manifest_with({ pos: V.zero, rot: Quat.identity, scale: unit })

# The same village with a placement on House A's Group.
village_manifest_with : { pos : Vec3, rot : Vocabulary.Quat, scale : Vec3 } -> Vocabulary.Manifest
village_manifest_with = |{ pos, rot, scale }| [
	{
		..plain_entry,
		name: "prefab/village",
		id: 31,
		content: Prefab([
			fake_info({ path: [1], mesh: "mesh/CommonTree_1", kind: "Canopy" }),
			fake_info({ path: [2], mesh: "mesh/Grass_Common_Short", kind: "Plant" }),
			fake_node({ path: [3], name: "prefab/village_static", kind: Prefab("prefab/village_static"), pos: V.zero }),
			fake_node({ path: [4], name: "Trees/CommonTree_12", kind: fake_draw("mesh/CommonTree_1"), pos: { x: 5.0, y: 0.0, z: 2.0 } }),
			fake_node({ path: [5], name: "Foliage/Grass_Common_Short2", kind: fake_draw("mesh/Grass_Common_Short"), pos: { x: -3.0, y: 0.0, z: 4.0 } }),
			{ ..fake_node({ path: [6], name: "HouseA", kind: Group, pos }), rot, scale, properties: [{ name: "group", value: I64(10) }] },
			fake_node({ path: [6, 7], name: "prefab/house_a", kind: Prefab("prefab/house_a"), pos: V.zero }),
			fake_node({ path: [6, 8], name: "HouseA/Window_Wide_Round12", kind: fake_draw("mesh/Window_Wide_Round1"), pos: { x: -8.4, y: 0.0, z: -1.0 } }),
		]),
	},
	{
		..plain_entry,
		name: "prefab/village_static",
		id: 32,
		content: Prefab([
			fake_node({ path: [11], name: "Lane/RockPath_Square_Wide2", kind: fake_draw("mesh/RockPath_Square_Wide"), pos: { x: 1.0, y: 0.0, z: 19.0 } }),
			fake_node({ path: [12], name: "Collider 50", kind: Collider(Box({ x: 1.2, y: 1.0, z: 2.0 })), pos: { x: 3.9, y: 1.0, z: -1.6 } }),
		]),
	},
	{
		..plain_entry,
		name: "prefab/house_a",
		id: 33,
		content: Prefab([
			fake_node({ path: [21], name: "HouseA/Prop_Chimney2", kind: fake_draw("mesh/Prop_Chimney"), pos: { x: -6.0, y: 5.0, z: 2.0 } }),
			fake_node({ path: [22], name: "Collider 10", kind: Collider(Box({ x: 3.0, y: 3.0, z: 2.0 })), pos: { x: -6.4, y: 3.0, z: 1.0 } }),
			fake_node({ path: [23], name: "Lamp 1", kind: Light(Point({ pos: V.zero, color: unit_rgb, range: 6.0 })), pos: { x: -3.28, y: 3.1, z: 2.05 } }),
		]),
	},
	{ ..plain_entry, name: "mesh/CommonTree_1", id: 41 },
	{ ..plain_entry, name: "mesh/Grass_Common_Short", id: 42 },
	{ ..plain_entry, name: "mesh/Window_Wide_Round1", id: 43 },
	{ ..plain_entry, name: "mesh/RockPath_Square_Wide", id: 44 },
	{ ..plain_entry, name: "mesh/Prop_Chimney", id: 45 },
]

# The village with a duplicate of House A 20 metres to the east. A duplicate has
# new ids and keeps the names and properties.
two_houses : Model
two_houses = {
	start = init(Config.empty).model
	manifest = List.join([waiting_for_village.manifest, village_manifest]).map(
		|entry| match entry.content {
			Prefab(nodes) if entry.name == village_name => { ..entry, content: Prefab(List.join([nodes, second_house])) }
			_ => entry
		},
	)
	village = read_village(manifest)
	refresh_parts({ ..start, loaded_packs: requests(start).map(|request| request.pack), manifest, layout: village.layout, prepared: village.prepared })
}

second_house : List(Vocabulary.PrefabNode)
second_house = [
	{ ..fake_node({ path: [9], name: "HouseA 2", kind: Group, pos: { x: 20.0, y: 0.0, z: 0.0 } }), properties: [{ name: "group", value: I64(10) }] },
	fake_node({ path: [9, 10], name: "prefab/house_a", kind: Prefab("prefab/house_a"), pos: V.zero }),
	fake_node({ path: [9, 13], name: "HouseA/Window_Wide_Round12", kind: fake_draw("mesh/Window_Wide_Round1"), pos: { x: -8.4, y: 0.0, z: -1.0 } }),
]
