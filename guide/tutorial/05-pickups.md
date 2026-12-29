---
title: "5. Pickups"
summary: Put five pickups on the ground. Give Pip and each pickup a Collider, ask for Pip's Contacts, and collect each pickup that Pip touches.
order: 5
---

# 5. Pickups

Pip can walk, but it has nothing to do. In this chapter, you put five
pickups on the ground, and Pip collects each one that it touches. You use:

- Colliders, the shapes that the host can test,
- a `ContactsOf` Query, which asks which Colliders touch Pip,
- the Contacts, which the next `step` gets.

![Pip on the ground with five orange pickups around it](../images/tutorial-05-pickups.png)

rocco has no physics. It moves nothing by itself. Instead, your game gives
the host shapes and questions, and the host gives back the answers. Your
game decides what the answers mean. [Collisions and Queries](../collisions.md)
explains this in more detail.

<!-- tour:skip -->
This chapter starts from your app from
[4. Lights, a sun and its shadow](04-lights.md). The full app is
[`examples/tutorial/05-pickups/main.roc`](../../examples/tutorial/05-pickups/main.roc).
To see every change, compare the two chapter apps:

```sh
git diff --no-index examples/tutorial/04-lights/main.roc examples/tutorial/05-pickups/main.roc
```
<!-- /tour:skip -->
<!-- tour-only
The editor starts with your app from [4. Lights, a sun and its shadow](04-lights.md).
If you get lost, press Show answer to see the full app of this chapter.
-->

`pip.glb` stays the same, and so does the header:

```roc
app [init, launch, loaded, step, view] { cam: "{{camera_url}}", linalg: "{{linalg_url}}", mesh: "{{mesh_url}}", pf: platform "{{platform_url}}", roc: "{{roc_nightly}}" }
```

## The imports

Add `Contact` to the exposed types, and import `Collider` and `Query`:

<!-- region: examples/tutorial/05-pickups/main.roc#imports -->
```roc
import cam.Camera as Cam
import linalg.Vec3 as V
import linalg.Quat
import mesh.Mesh as Mesh
import pf.Vocabulary exposing [Command, Contact, Manifest, Vec3]
import pf.Collider
import pf.Draw
import pf.Id
import pf.Key
import pf.Launch
import pf.Light
import pf.Query
import pf.Scene
```
<!-- endregion -->

## The Model

A pickup needs a position and an id. Add a `Pickup` type, and keep the
pickups that are left in the Model:

<!-- region: examples/tutorial/05-pickups/main.roc#model -->
```roc
# id is the draw id of the pickup and of its Collider.
Pickup : { id : U64, pos : Vec3 }

# ids makes the ids of Pip and the pickups. Pip takes the first one, so Pip is
# always `a` in a Contact.
# pip is 0, the fallback mesh, until loaded gives its id.
# yaw turns Pip about +y. At 0, Pip faces +z.
Model : { ids : Id.Ids, pip_id : U64, cube : U32, sphere : U32, pip : U32, pos : Vec3, yaw : F32, pickups : List(Pickup) }
```
<!-- endregion -->

The pickups are spheres, so the Model now holds two primitive meshes.
Rename `ground` to `cube`, to name each mesh by its shape, and add
`sphere`. Change `model.ground` to `model.cube` in `view` too.

A pickup goes away when Pip collects it, so it needs an id. Without one,
the host would pair each pickup by its place in the list, and the pickups
after a collected one would slide over from their neighbours. Each pickup's
Draw and its Collider use the same id, so a Contact names the pickup.

## init

List the five places, and give the pickup at each one a fresh id. Then put
the pickups in the first Model:

<!-- region: examples/tutorial/05-pickups/main.roc#init -->
```roc
pickup_spots : List(Vec3)
pickup_spots = [
	{ x: -2.0, y: 0.45, z: -1.6 },
	{ x: 2.1, y: 0.45, z: -1.9 },
	{ x: 0.5, y: 0.45, z: -1.0 },
	{ x: -1.7, y: 0.45, z: 1.6 },
	{ x: 1.8, y: 0.45, z: 1.9 },
]

# Gives each pickup the next id from ids.
spawn_pickups : Id.Ids -> { ids : Id.Ids, pickups : List(Pickup) }
spawn_pickups = |ids| pickup_spots.fold(
	{ ids, pickups: [] },
	|so_far, pos| {
		(next, id) = so_far.ids.fresh()
		{ ids: next, pickups: so_far.pickups.append({ id, pos }) }
	},
)

init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	(after_pip, pip_id) = Id.empty.fresh()
	spawned = spawn_pickups(after_pip)
	model = { ids: spawned.ids, pip_id, cube: Mesh.primitive(Cube), sphere: Mesh.primitive(Sphere), pip: 0, pos: V.zero, yaw: 0.0, pickups: spawned.pickups }
	{ model, commands: [Load({ pack: "pip", assets: ["mesh/pip"] })] }
}
```
<!-- endregion -->

Each pickup floats at a height of 0.45, about at Pip's waist.

`fresh` never changes a counter. It gives you a new one, so pass that on to
whatever needs the next id. `init` takes Pip's id first and gives
`after_pip` to `spawn_pickups`. There, `fold` carries the counter from one
pickup to the next, and hands back the last counter with the finished list.

## Colliders and the Query

`view` now adds a Collider for Pip and for each pickup, and one Query:

<!-- region: examples/tutorial/05-pickups/main.roc#view -->
```roc
pip_half : Vec3
pip_half = { x: 0.3, y: 0.55, z: 0.3 }

pickup_radius : F32
pickup_radius = 0.25

view : Model -> Vocabulary.Scene
view = |model| {
	ground = { ..Draw.default, mesh: model.cube, pos: { x: 0.0, y: -0.1, z: 0.0 }, scale: { x: 6.0, y: 0.2, z: 6.0 }, tint: { r: 0.12, g: 0.25, b: 0.1 } }
	pip = { ..Draw.default, id: model.pip_id, mesh: model.pip, pos: model.pos, rot: Quat.from_yaw(model.yaw) }
	pickups = model.pickups.map(|p| Draw(pickup(model.sphere, p)))
	camera = Cam.look_at({ x: 0.0, y: 3.6, z: 4.8 }, { x: 0.0, y: 0.0, z: 0.3 })
	# The box's centre is half its height up, so it stands on Pip's feet.
	pip_box = Collider.box(model.pip_id, { ..model.pos, y: pip_half.y }, Quat.from_yaw(model.yaw), pip_half)
	colliders = [Collider(pip_box)].concat(model.pickups.map(|p| Collider(Collider.sphere(p.id, p.pos, pickup_radius))))
	queries = [Query.contacts_of(model.pip_id)]
	nodes = [Light(sky_light), Light(sunlight), Draw(ground), Draw(pip)].concat(pickups).concat(colliders)
	{ ..Scene.empty, camera, nodes, queries }
}

# The sphere mesh is 1 unit wide.
pickup : U32, Pickup -> Vocabulary.Draw
pickup = |mesh, p| {
	size = 2.0 * pickup_radius
	{ ..Draw.default, id: p.id, mesh, pos: p.pos, scale: { x: size, y: size, z: size }, tint: { r: 1.0, g: 0.62, b: 0.08 } }
}
```
<!-- endregion -->

- `Collider.box` gives Pip a box. Its centre is half its height above
  Pip's feet, so the box stands on the ground. `Quat.from_yaw` turns the
  box with Pip, as it turns Pip's Draw.
- `Collider.sphere` gives each pickup a sphere, the same size as its Draw.
- The ground has no Collider, so it touches nothing.
- `Query.contacts_of(model.pip_id)` asks the host for each Collider that
  overlaps Pip's Collider.
- Each Collider goes in `nodes` with the `Collider` tag, next to the
  lights and the Draws. Each pickup's Draw takes the `Draw` tag in the
  `map`.

The shape of a Collider doesn't need to match the mesh. A box about Pip's
size is close enough for touching pickups.

## Collect in step

The host answers the Query of each Scene, and the next `step` gets the
answer in its QueryResults. So the Contacts are always one step old.

Each Contact names two Colliders, `a` and `b`, and `a` always has the
lower id. Ids only go up, and Pip took the first one. So Pip is always `a`,
and the other Collider is `b`:

<!-- region: examples/tutorial/05-pickups/main.roc#step -->
```roc
step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| { model: collect(model, results.contacts) |> walk(input, dt), commands: [] }

# The ids of the Colliders that Pip touched in the previous step.
touched : Model, List(Contact) -> List(U64)
touched = |model, contacts| List.keep_if(contacts, |c| c.a == model.pip_id).map(|c| c.b)

collect : Model, List(Contact) -> Model
collect = |model, contacts| {
	ids = touched(model, contacts)
	{ ..model, pickups: List.drop_if(model.pickups, |p| List.contains(ids, p.id)) }
}
```
<!-- endregion -->

`step` collects first, then walks, so Pip collects the pickups that it
touched where it was. `walk` stays the same as in chapter 3.

If you give a new Collider an id lower than `pip_id`, Pip becomes `b` in
its Contacts. Then `touched` misses it. Keep Pip's id the lowest, or check
both sides of each Contact.

<!-- tour:skip -->
## Run the game

In `pip/`, run:

```sh
roc main.roc
```
<!-- /tour:skip -->
<!-- tour-only
## See the game

The Preview runs your game. If you turned auto-run off, press Run. Click the
Preview to give it the keys.
-->

Walk Pip into a pickup. The pickup disappears.

Next, read [6. The door and the win](06-door.md). A door opens when every
pickup is collected, and walking through it wins the game.
