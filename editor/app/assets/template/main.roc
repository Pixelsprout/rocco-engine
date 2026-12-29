app [init, launch, loaded, step, view] {
	cam: "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.18.0/camera-HLS76Hv8JbDs36cekdTAA8jgx3qmQi7nPtxFuaAo1Yim.tar.zst",
	collide: "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.18.0/collide-DYwwchFqnw9kt1WHyBjHLXrWdHfJdsi1aeYTscDJXyBX.tar.zst",
	controller: "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.18.0/controller-7JNxiqGVUGsNBmy1nXrNo2PAKnsefSyuEMEmdUYEjmX6.tar.zst",
	linalg: "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.18.0/linalg-AUvBrZDyCmb8ytBYHDnUKaQKydkHYEDSpC7V91He1vg9.tar.zst",
	mesh: "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.18.0/mesh-AxmjX7LvxzNvaT8mDK47VVGLrMC4hgMRBWfFYMQf8e4C.tar.zst",
	pf: platform "https://github.com/Pixelsprout/rocco-engine/releases/download/v0.18.0/platform-6khRGLg6uVwjxjUNWHFWXKamND4nmdfMZD8LNejzUsQx.tar.zst",
	roc: "0.1.0",
}

import cam.Camera as Cam
import collide.Ground
import collide.Solids
import controller.Controller
import linalg.Quat
import mesh.Mesh as Mesh
import pf.Config
import pf.Draw
import pf.Id
import pf.Input
import pf.Key
import pf.Launch
import pf.Light
import pf.Prefab
import pf.QueryResults
import pf.Scene
import pf.Vocabulary exposing [Command, Manifest, Vec3]

# WASD or the arrows walk, Space jumps and Escape quits. The place is the Prefab
# assets/prefabs/start.json, which the Editor changes.

Model : { player : Controller.Controller, solids : Solids, pip : U32, start : U32, ids : { player : U64, start : U64 } }

launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "{{project_name}}" } }

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	(ids, player) = Id.empty.fresh()
	(_, start) = ids.fresh()
	{
		model: { player: Controller.new(Controller.default_tuning, { x: 0.0, y: 0.0, z: 0.0 }), solids: Solids.build([], 4.0), pip: 0, start: 0, ids: { player, start } },
		commands: [Load({ pack: "start", assets: ["prefab/start", "mesh/pip"] })],
	}
}

# Reads the Prefab once. The player starts on the Marker with the tag "player",
# and each box Collider is a Solid that the player walks around.
loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, manifest| {
	placed = Prefab.world(manifest, { name: "prefab/start", at: Prefab.identity })
	player = match Prefab.tagged(placed, "player").first() {
		Ok({ pos, rot, .. }) => { ..Controller.new(Controller.default_tuning, pos), heading: yaw_of(rot) }
		Err(_) => model.player
	}
	{ ..model, player, solids: Solids.build(boxes(placed), 4.0), pip: Mesh.resolve(manifest, "mesh/pip"), start: Mesh.resolve(manifest, "prefab/start") }
}

boxes : List(Prefab.Placed) -> List(Solids.Solid)
boxes = |placed| placed.keep_oks(
	|{ node, pos, rot, scale, .. }| match node.kind {
		Collider(Box(half)) => Ok(Box({ center: pos, half_extents: { x: half.x * scale.x, y: half.y * scale.y, z: half.z * scale.z }, yaw: yaw_of(rot) }))
		_ => Err(NoBox)
	},
)

# The turn about +y. A Solid has no other one.
yaw_of : Vocabulary.Quat -> F32
yaw_of = |{ x, y, z, w }| F32.atan2({ y: 2.0 * (w * y + x * z), x: 1.0 - 2.0 * (x * x + y * y) })

step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, _results, dt| {
	ground = Ground.highest(Ground.flat(0.0), Ground.tops(model.solids))
	player = Controller.step(model.player, intent(input), ground, model.solids, dt)
	{ model: { ..model, player }, commands: if (Key.pressed(input, Escape)) [Quit] else [] }
}

# D is +x and W is -z, away from the camera.
intent : Vocabulary.Input -> Controller.Intent
intent = |input| {
	x = clamp(Key.axis(input, A, D) + Key.axis(input, Left, Right))
	y = clamp(Key.axis(input, W, S) + Key.axis(input, Up, Down))
	length = F32.max(1.0, (x * x + y * y).sqrt())
	{ move: { x: x / length, y: y / length }, jump_pressed: Key.pressed(input, Space), jump_held: Key.held(input, Space) }
}

clamp : F32 -> F32
clamp = |value| F32.max(-1.0, F32.min(value, 1.0))

view : Model -> Vocabulary.Scene
view = |{ player, pip, start, ids, .. }| {
	..Scene.empty,
	camera: Cam.follow({ ..player.pos, y: player.pos.y + 1.0 }, { x: 0.0, y: 5.0, z: 8.0 }),
	nodes: List.join([
		[Light(Light.ambient({ r: 0.3, g: 0.33, b: 0.4 })), Light(Light.sun({ x: -0.4, y: -0.8, z: -0.45 }, { r: 4.0, g: 3.9, b: 3.6 }))],
		# An id of 0 is an asset that is not loaded yet.
		if (start == 0) [] else [
			Prefab({ id: ids.start, prefab: start, pos: Prefab.identity.pos, rot: Prefab.identity.rot, scale: Prefab.identity.scale, changes: [] }),
			Draw({ ..Draw.default, id: ids.player, mesh: pip, pos: player.pos, rot: Quat.from_yaw(player.heading) }),
		],
	]),
}

# Steps the game for a second with these keys down.
walk : Model, List(Key) -> Vec3
walk = |model, keys| {
	input = { ..Input.empty, held: keys.map(Key.code) }
	List.repeat(1.0 / 60.0, 60).fold(model, |so_far, dt| step(so_far, input, QueryResults.empty, dt).model).player.pos
}

## W walks away from the camera and D to the right.
expect {
	{ model, .. } = init(Config.empty)
	away = walk(model, [W])
	right = walk(model, [D])
	away.z < -1.0 and right.x > 1.0
}

## A Solid stops the player.
expect {
	{ model, .. } = init(Config.empty)
	wall = Box({ center: { x: 0.0, y: 1.0, z: -2.0 }, half_extents: { x: 4.0, y: 1.0, z: 0.5 }, yaw: 0.0 })
	walk({ ..model, solids: Solids.build([wall], 4.0) }, [W]).z > -1.5
}
