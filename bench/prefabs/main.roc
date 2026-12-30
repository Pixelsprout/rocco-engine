app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", linalg: "../../packages/linalg/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0", shared: "../shared/main.roc" }

import shared.Bench
import cam.Camera as Cam
import mesh.Mesh as Mesh
import linalg.Quat
import pf.Vocabulary exposing [Command, Config, Draw, Input, Manifest, PrefabNode, Scene, Vec3]
import pf.Light
import pf.Environment
import pf.Debug
import pf.Shadow
import pf.Launch
import pf.Material
import pf.Pose
import pf.Prefab

# The Prefab cost bench game. It draws the N still cubes of prefab/grid-N under
# one Sun, in the mode that the second Arg names:
# - draws: view builds one root Draw per cube, as bench/draws does.
# - kept: loaded builds the Draws once, and view returns the same list.
# - prefab: view sends one Prefab Node, and the host expands it.
# prefab/grid-N places N / 100 copies of prefab/block, 100 cubes each, so one
# Prefab expands into N Draws in one Group.
Mode : [Draws, Kept, OnePrefab]

Cube : { pos : Vec3, rot : Vocabulary.Quat, scale : Vec3 }

Model : { n : U64, mode : Mode, grid : U32, cube : U32, cubes : List(Cube), kept : List(Vocabulary.Node) }

# The N that have a prefab/grid-N file.
grid_ns : List(U64)
grid_ns = [1500, 20000]

grid_name : U64 -> Str
grid_name = |n| "prefab/grid-${n.to_str()}"

launch : Config -> Vocabulary.Launch
launch = |config| {
	..Launch.default,
	window: { ..Launch.default.window, high_dpi: False },
	capacity: { ..Launch.default.capacity, draws: Bench.draws_for_n(config.args, Launch.default.capacity.draws) },
}

# A bad N or mode must stop the run, so a typo cannot give a benchmark of the
# wrong thing.
init : Config -> { model : Model, commands : List(Command) }
init = |config| {
	n = match Bench.n_arg(config.args) {
		Ok(found) if grid_ns.contains(found) => found
		_ => crash "The prefabs bench game needs N, 1500 or 20000, as its first Arg."
	}
	mode = match config.args.get(1) {
		Ok("draws") => Draws
		Ok("kept") => Kept
		Ok("prefab") => OnePrefab
		_ => crash "The prefabs bench game needs draws, kept or prefab as its second Arg."
	}
	{ model: { n, mode, grid: 0, cube: 0, cubes: [], kept: [] }, commands: [Load({ pack: "grid", assets: [grid_name(n)] })] }
}

# Every mode reads the cubes from the same Prefab, so each draws the same Scene.
loaded : Model, Str, Manifest -> Model
loaded = |m, _pack, manifest| {
	cube = Mesh.resolve(manifest, "primitive/cube")
	cubes = Prefab.world(manifest, { name: grid_name(m.n), at: Prefab.identity }).keep_oks(
		|placed| match placed.node.kind {
			Draw(_) => Ok({ pos: placed.pos, rot: placed.rot, scale: placed.scale })
			_ => Err(NotADraw)
		},
	)
	with_cubes = { ..m, grid: Mesh.resolve(manifest, grid_name(m.n)), cube, cubes }
	match m.mode {
		Kept => { ..with_cubes, kept: cube_nodes(with_cubes) }
		_ => with_cubes
	}
}

step : Model, Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |m, _input, _results, _dt| { model: m, commands: [] }

view : Model -> Scene
view = |m| {
	camera: Cam.look_at({ x: 0.0, y: 40.0, z: 30.0 }, { x: 0.0, y: 0.0, z: 0.0 }),
	nodes: match m.mode {
		Draws => cube_nodes(m)
		Kept => m.kept
		OnePrefab => [sun, Prefab({ id: 1, prefab: m.grid, pos: Prefab.identity.pos, rot: Prefab.identity.rot, scale: Prefab.identity.scale, changes: [] })]
	},
	cursor: Free,
	holds_close: False,
	environment: Environment.default,
	shadow: Shadow.default,
	debug: Debug.off,
	post: [],
	shader_values: [],
	small_scenes: [],
	ui: [],
	queries: [],
}

# The Sun, then one root Draw per cube, in one list. The Sun is first, so the
# list length before each cube is its id: 1, 2, 3 and on.
cube_nodes : Model -> List(Vocabulary.Node)
cube_nodes = |m| m.cubes.fold(List.with_capacity(m.cubes.len() + 1).append(sun), |nodes, c| nodes.append(Draw(cube_draw({ id: nodes.len(), mesh: m.cube, cube: c }))))

cube_draw : { id : U64, mesh : U32, cube : Cube } -> Draw
cube_draw = |{ id, mesh, cube }| { id, mesh, pos: cube.pos, scale: cube.scale, rot: cube.rot, scale_rot: Quat.identity, tint: { r: 0.8, g: 0.8, b: 0.8 }, glow: { r: 0.0, g: 0.0, b: 0.0 }, pose: Pose.still(0, 0.0), ground: { feet: [] }, casts_shadow: Bool.True, material: Material.default, materials: [], slot_materials: [], shader_values: [] }

sun : Vocabulary.Node
sun = Light(Light.sun({ x: -2.0 / 7.0, y: -3.0 / 7.0, z: -6.0 / 7.0 }, { r: 5.03, g: 5.03, b: 5.03 }))

draws_of : Scene -> List(Draw)
draws_of = |scene| scene.nodes.keep_oks(
	|node| match node {
		Draw(d) => Ok(d)
		_ => Err(NotADraw)
	},
)

with_args : List(Str) -> Config
with_args = |args| { ..Bench.no_args, args }

loaded_with : List(Str) -> Model
loaded_with = |args| loaded(init(with_args(args)).model, "grid", fake_manifest)

expect launch(with_args(["20000", "prefab"])).capacity.draws == 20000
expect init(with_args(["1500", "draws"])).commands == [Load({ pack: "grid", assets: ["prefab/grid-1500"] })]
expect init(with_args(["20000", "kept"])).model.mode == Kept

## Each mode draws the two cubes of the fake grid, at the Poses that
## Prefab.world gives, with ids from 1.
expect {
	built = draws_of(view(loaded_with(["1500", "draws"])))
	kept = draws_of(view(loaded_with(["1500", "kept"])))
	built == kept and built.map(|d| d.id) == [1, 2] and built.map(|d| d.pos) == [{ x: 5.2, y: 0.25, z: 0.2 }, { x: 5.6, y: 0.25, z: 0.2 }]
		and built.all(|d| d.mesh == Mesh.primitive(Cube) and d.scale == { x: 0.25, y: 0.25, z: 0.25 } and d.tint == { r: 0.8, g: 0.8, b: 0.8 })
}

## The prefab mode sends the Sun and one Prefab Node, and no Draw.
expect {
	nodes = view(loaded_with(["1500", "prefab"])).nodes
	match nodes {
		[Light(_), Prefab(placed)] => placed.prefab == 31 and placed.id == 1 and placed.changes == [] and placed.scale == { x: 1.0, y: 1.0, z: 1.0 }
		_ => Bool.False
	}
}

## Only the cubes change with the mode: the Sun comes first in each.
expect ["draws", "kept", "prefab"].all(|mode| view(loaded_with(["1500", mode])).nodes.first() == Ok(sun))

cube_node : { path : List(U64), x : F32 } -> PrefabNode
cube_node = |{ path, x }| {
	path,
	name: "cube",
	tags: [],
	properties: [],
	pos: { x, y: 0.25, z: 0.2 },
	rot: Quat.identity,
	scale: { x: 0.25, y: 0.25, z: 0.25 },
	kind: Draw({ mesh: "primitive/cube", tint: { r: 0.8, g: 0.8, b: 0.8 }, glow: { r: 0.0, g: 0.0, b: 0.0 }, casts_shadow: Bool.True }),
}

# prefab/grid-1500 cut down to one block of two cubes, placed at x = 5.
fake_manifest : Manifest
fake_manifest = [
	{ name: "prefab/grid-1500", id: 31, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Prefab([{ ..cube_node({ path: [1], x: 0.0 }), name: "block 0", pos: { x: 5.0, y: 0.0, z: 0.0 }, scale: { x: 1.0, y: 1.0, z: 1.0 }, kind: Prefab("prefab/block") }]) },
	{ name: "prefab/block", id: 32, duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Prefab([cube_node({ path: [7], x: 0.2 }), cube_node({ path: [8], x: 0.6 })]) },
	{ name: "primitive/cube", id: Mesh.primitive(Cube), duration: 0.0, size: { w: 0, h: 0 }, bounds: { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } }, clips: [], scatters: [], content: Plain },
]
