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

Model : { caster : U32, fade : U32, impostor : U32, custom : U32, points : U64, reported : Bool, scatter : U32, world : U32, cube : U32, sphere : U32, plane : U32, cylinder : U32 }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "LOD sets", width: 800, height: 600 } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	model = { caster: 0, fade: 0, impostor: 0, custom: 0, points: 0, reported: Bool.False, scatter: 0, world: 0, cube: Mesh.primitive(Cube), sphere: Mesh.primitive(Sphere), plane: Mesh.primitive(Plane), cylinder: Mesh.primitive(Cylinder) }
	{ model, commands: [Load({ pack: "shapes", assets: ["scatter/shapes", "lod/shapes", "prefab/ground", "lod/bake", "lod/bake-custom", "lod/bake-fade", "lod/caster"] }), Load({ pack: "near", assets: ["chunk/ground/0_0"] })] }
}

loaded : Model, Str, Manifest -> Model
loaded = |model, pack, manifest| if (pack == "near") { ..model, points: Scatter.find(manifest, "chunk/ground/0_0").fold(0, |count, scatter| count + scatter.meshes.fold(0, |total, mesh| total + mesh.points.len())) } else { ..model, caster: Mesh.resolve(manifest, "lod/caster"), fade: Mesh.resolve(manifest, "lod/bake-fade"), impostor: Mesh.resolve(manifest, "lod/bake"), custom: Mesh.resolve(manifest, "lod/bake-custom"), scatter: Mesh.resolve(manifest, "scatter/shapes"), world: Mesh.resolve(manifest, "prefab/ground"), cube: Mesh.resolve(manifest, "lod/shapes"), sphere: Mesh.resolve(manifest, "lod/shapes"), cylinder: Mesh.resolve(manifest, "lod/shapes") }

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
		shadow: { ..Scene.empty.shadow, distance: 40.0 },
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
				Draw({ ..Draw.default, id: 93, mesh: model.caster, pos: { x: 2.55, y: 1.2, z: -0.38 }, scale: { x: 0.3, y: 0.3, z: 0.3 } }),
				Draw({ ..Draw.default, id: 92, mesh: model.fade, pos: { x: 2.0, y: 0.5, z: 1.0 }, tint: { r: 0.8, g: 0.3, b: 0.1 } }),
				Draw({ ..Draw.default, id: 90, mesh: model.impostor, pos: { x: 2.0, y: 0.0, z: -1.0 } }),
				Draw({ ..Draw.default, id: 91, mesh: model.custom, pos: { x: 3.5, y: 0.5, z: -1.0 } }),
				Scatter({ ..Scatter.default, id: 80, scatter: model.scatter, tint: { r: 0.3, g: 0.8, b: 0.4 } }),
			],
		]),
	}
}
