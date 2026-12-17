app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0" }

import cam.Camera as Cam
import mesh.Mesh as Mesh
import pf.Config
import pf.Draw
import pf.Launch
import pf.Prefab
import pf.Light
import pf.Scatter
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest]

Model : { points : U64, reported : Bool, scatter : U32, world : U32, cube : U32, sphere : U32, plane : U32, cylinder : U32 }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "LOD sets", width: 800, height: 600 } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	model = { points: 0, reported: Bool.False, scatter: 0, world: 0, cube: Mesh.primitive(Cube), sphere: Mesh.primitive(Sphere), plane: Mesh.primitive(Plane), cylinder: Mesh.primitive(Cylinder) }
	{ model, commands: [Load({ pack: "shapes", assets: ["scatter/shapes", "lod/shapes", "prefab/ground", "lod/bake", "lod/bake-custom"] }), Load({ pack: "near", assets: ["chunk/ground/0_0"] })] }
}

loaded : Model, Str, Manifest -> Model
loaded = |model, pack, manifest| if (pack == "near") { ..model, points: Scatter.find(manifest, "chunk/ground/0_0").fold(0, |count, scatter| count + scatter.meshes.fold(0, |total, mesh| total + mesh.points.len())) } else { ..model, scatter: Mesh.resolve(manifest, "scatter/shapes"), world: Mesh.resolve(manifest, "prefab/ground"), cube: Mesh.resolve(manifest, "lod/shapes"), sphere: Mesh.resolve(manifest, "lod/shapes"), cylinder: Mesh.resolve(manifest, "lod/shapes") }

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, _input, _results, _dt| if (model.points > 0 and !model.reported) { model: { ..model, reported: Bool.True }, commands: [Log("Chunk Scatter points: ${model.points.to_str()}")] } else { model, commands: [] }

view : Model -> Vocabulary.Scene
view = |model| {
	world = if (model.world == 0) [] else [Prefab({ id: 20, prefab: model.world, pos: Prefab.identity.pos, rot: Prefab.identity.rot, scale: Prefab.identity.scale, changes: [] })]
	ground = { ..Draw.default, id: 1, mesh: model.plane, pos: { x: 8.0, y: 0.0, z: 8.0 }, scale: { x: 16.0, y: 1.0, z: 16.0 }, tint: { r: 0.35, g: 0.38, b: 0.33 } }
	cube = { ..Draw.default, id: 2, mesh: model.cube, pos: { x: -2.4, y: 0.5, z: 2.0 }, tint: { r: 0.9, g: 0.22, b: 0.03 } }
	sphere = { ..Draw.default, id: 3, mesh: model.sphere, pos: { x: 0.0, y: 0.5, z: -6.0 }, tint: { r: 0.2, g: 0.5, b: 0.9 } }
	cylinder = { ..Draw.default, id: 4, mesh: model.cylinder, pos: { x: 4.0, y: 0.5, z: -16.0 }, tint: { r: 0.95, g: 0.75, b: 0.2 } }
	{
		..Scene.empty,
		camera: Cam.look_at({ x: 0.0, y: 6.0, z: 6.5 }, { x: 0.0, y: 0.7, z: 0.0 }),
		nodes: List.join([
			world,
			[
				Light(Light.ambient({ r: 0.3, g: 0.3, b: 0.35 })),
				Light(Light.sun({ x: -0.4, y: -0.8, z: -0.45 }, { r: 4.0, g: 4.0, b: 4.0 })),
				Draw(ground),
				Draw(cube),
				Draw(sphere),
				Draw(cylinder),
				Scatter({ ..Scatter.default, id: 80, scatter: model.scatter, tint: { r: 0.3, g: 0.8, b: 0.4 } }),
			],
		]),
	}
}
