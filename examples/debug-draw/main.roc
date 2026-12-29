app [init, launch, loaded, step, view] { cam: "../../packages/camera/main.roc", linalg: "../../packages/linalg/main.roc", mesh: "../../packages/mesh/main.roc", pf: platform "../../platform/main.roc", roc: "0.1.0" }

# A sentry turns and looks for the crate. Debug lines show where it looks and
# what its Raycast hit, debug text names each part, and the host draws the
# Colliders that the Raycast tests. D turns the debug drawing on and off.
# The guide pages copy the region in this file. Run roc scripts/build.roc docs after a change.

import cam.Camera as Cam
import linalg.Quat
import linalg.Vec3 as V
import mesh.Mesh as Mesh
import pf.Collider
import pf.Config
import pf.Debug
import pf.Draw
import pf.Input
import pf.Key
import pf.Launch
import pf.Light
import pf.Query
import pf.QueryResults
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest, Rgba, Vec3]

# hit is where the last Raycast hit.
Model : { angle : F32, hit : [Hit(Vec3), Miss], debug : Bool }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "Debug drawing" } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| { model: { angle: -0.3, hit: Miss, debug: Bool.True }, commands: [] }

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, _manifest| model

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| {
	debug = if (Key.pressed(input, D)) !model.debug else model.debug
	hit = match results.rays {
		[ray, ..] => Hit(ray.point)
		[] => Miss
	}
	{ model: { angle: model.angle + 0.4 * dt, hit, debug }, commands: [] }
}

sentry_id : U64
sentry_id = 1

sentry_eye : Vec3
sentry_eye = { x: -2.5, y: 0.8, z: 0.0 }

sight : F32
sight = 6.0

look : F32 -> Vec3
look = |angle| { x: angle.cos(), y: 0.0, z: angle.sin() }

crate_pos : Vec3
crate_pos = { x: 1.6, y: 0.6, z: 0.0 }

crate_rot : Vocabulary.Quat
crate_rot = Quat.from_yaw(0.5)

white : Rgba
white = { r: 1.0, g: 1.0, b: 1.0, a: 1.0 }

yellow : Rgba
yellow = { r: 1.0, g: 0.8, b: 0.0, a: 1.0 }

red : Rgba
red = { r: 1.0, g: 0.05, b: 0.05, a: 1.0 }

# region: debug
debug : Model -> Vocabulary.Debug
debug = |model| {
	end = V.add(sentry_eye, V.scale(look(model.angle), sight))
	mark = match model.hit {
		Hit(point) => [
			{ from: { ..point, y: point.y - 0.4 }, to: { ..point, y: point.y + 0.4 }, color: red, depth: OnTop },
			{ from: { ..point, z: point.z - 0.4 }, to: { ..point, z: point.z + 0.4 }, color: red, depth: OnTop },
		]
		Miss => []
	}
	{
		lines: List.join([[{ from: sentry_eye, to: end, color: yellow, depth: Tested }], mark]),
		texts: [
			{ str: "sentry", pos: { ..sentry_eye, y: 1.6 }, size: 16.0, color: white },
			{ str: "crate", pos: { ..crate_pos, y: 1.6 }, size: 16.0, color: white },
		],
		colliders: Bool.True,
	}
}

# endregion

view : Model -> Vocabulary.Scene
view = |model| {
	ground = { ..Draw.default, id: 10, mesh: Mesh.primitive(Plane), scale: { x: 9.0, y: 1.0, z: 7.0 }, tint: { r: 0.3, g: 0.33, b: 0.3 } }
	sentry = { ..Draw.default, id: sentry_id, mesh: Mesh.primitive(Cylinder), pos: { ..sentry_eye, y: 0.55 }, scale: { x: 0.6, y: 1.1, z: 0.6 }, tint: { r: 0.2, g: 0.45, b: 0.9 } }
	crate = { ..Draw.default, id: 2, mesh: Mesh.primitive(Cube), pos: crate_pos, scale: { x: 1.2, y: 1.2, z: 1.2 }, rot: crate_rot, tint: { r: 0.7, g: 0.4, b: 0.15 } }
	ball = { ..Draw.default, id: 3, mesh: Mesh.primitive(Sphere), pos: { x: 0.4, y: 0.5, z: 1.9 }, tint: { r: 0.6, g: 0.6, b: 0.65 } }
	{
		..Scene.empty,
		camera: Cam.look_at({ x: 0.5, y: 3.6, z: 6.5 }, { x: -0.2, y: 0.5, z: 0.0 }),
		nodes: [
			Light(Light.ambient({ r: 0.3, g: 0.3, b: 0.35 })),
			Light(Light.sun({ x: -0.4, y: -0.8, z: -0.45 }, { r: 3.0, g: 3.0, b: 3.0 })),
			Draw(ground),
			Draw(sentry),
			Draw(crate),
			Draw(ball),
			Collider(Collider.box(sentry_id, sentry.pos, Quat.identity, { x: 0.3, y: 0.55, z: 0.3 })),
			Collider(Collider.box(2, crate_pos, crate_rot, { x: 0.6, y: 0.6, z: 0.6 })),
			Collider(Collider.sphere(3, ball.pos, 0.5)),
		],
		queries: [Query.ray(sentry_id, sentry_eye, look(model.angle), sight)],
		debug: if (model.debug) debug(model) else Debug.off,
	}
}

start : Model
start = init(Config.empty).model

ray_hit : Vocabulary.RayHit
ray_hit = { owner: sentry_id, slot: 0, id: 2, point: { x: 1.0, y: 0.8, z: 0.0 }, normal: { x: -1.0, y: 0.0, z: 0.0 }, distance: 3.5 }

## The sight line shows with no hit, and a hit adds its red cross.
expect {
	seen = step(start, Input.empty, { ..QueryResults.empty, rays: [ray_hit] }, 0.0).model
	view(start).debug.lines.len() == 1 and view(seen).debug.lines.len() == 3
}

## D turns the debug drawing off and on again.
expect {
	press = |model| step(model, { ..Input.empty, pressed: [Key.code(D)] }, QueryResults.empty, 0.0).model
	off = press(start)
	view(off).debug == Debug.off and view(press(off)).debug.colliders
}
