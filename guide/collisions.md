---
title: Collisions and Queries
summary: Why rocco answers questions about shapes instead of running physics, the Colliders and Queries a Scene holds, the results the next step gets, and the one-step latency.
order: 8
---

# Collisions and Queries

Almost every game needs to know when things touch: the player stands on
the ground, walks into a wall or picks up a coin. But what should happen
next is different in every game, and a general physics engine makes many
of those choices for you.

So rocco has no physics. It moves nothing and pushes nothing apart.
Instead, it answers questions about shapes. Your game puts the shapes, the
Colliders, and the questions, the Queries, in its [Scene]. The host answers
the Queries, the next `step` gets the QueryResults, and your game decides
what they mean.

## A first Query

The entity game asks three Queries for its player each step: the Contacts
of its Collider, a ray down to the ground, and an Overlap sphere that pulls
pickups in:

<!-- region: examples/entity-game/main.roc#queries -->
```roc
	# Every Contact the game reads involves the player.
	queries = match player(curr) {
		Ok(p) => [Query.contacts_of(p.id), ground_ray(p), Query.overlap(p.id, Sphere(magnet_radius), player_middle(p))]
		Err(NotFound) => []
	}
```
<!-- endregion -->

In the next step, it reads the ground ray and the Overlap:

<!-- region: examples/entity-game/main.roc#results -->
```roc
step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Command) }
step = |model, input, results, dt| { model: update(model, input, results.contacts, dt) |> see_ground(results) |> magnet(results, dt), commands: quit_on_escape(input) }

# The floor has no collider, so a miss means the floor.
see_ground : Model, Vocabulary.QueryResults -> Model
see_ground = |m, results| match player(m) {
	Ok(p) => {
		ground_below = match QueryResults.ray(results, p.id) {
			Ok(hit) => hit.point.y
			Err(Miss) => 0.0
		}
		{ ..m, ground_below }
	}
	Err(NotFound) => m
}

magnet_radius : F32
magnet_radius = 2.0

# Units per second.
magnet_speed : F32
magnet_speed = 4.0

magnet : Model, Vocabulary.QueryResults, F32 -> Model
magnet = |m, results, dt| match player(m) {
	Ok(p) => {
		caught = QueryResults.overlaps(results, p.id, 0)
		if List.is_empty(caught) {
			m
		} else {
			map_entities(
				m,
				|e| if is_pickup(e) and List.contains(caught, e.id) {
					{ ..e, pos: toward(e.pos, player_middle(p), magnet_speed * dt) }
				} else {
					e
				},
			)
		}
	}
	Err(NotFound) => m
}
```
<!-- endregion -->

The rest of this page explains each part.

## Colliders

A [Collider] is a shape with the id of a [Draw]. Put your Colliders in
`Scene.nodes` with the `Collider` tag, and make each one with the
[Collider module][Collider module]:

- [`Collider.box`][Collider.box] makes a box. Its `rot` turns it in any
  direction. `Quat.from_yaw` gives a turn about +y.
- [`Collider.sphere`][Collider.sphere] makes a sphere.
- [`Collider.capsule`][Collider.capsule] makes a capsule. The host does not
  test capsules yet: it skips each one and logs one line.

An entity with no Collider touches nothing. The shape of a Collider does
not need to match the mesh of the Draw. The entity game gives each kind of
entity its own shape, next to its Draw:

<!-- region: examples/entity-game/main.roc#colliders -->
```roc
# The player's box sits on its feet.
player_half : Vec3
player_half = { x: 0.3, y: 0.5, z: 0.3 }

door_half : Vec3
door_half = { x: 1.5, y: 1.5, z: 0.15 }

block_half : Vec3
block_half = { x: 0.5, y: 0.5, z: 0.5 }

goal_half : Vec3
goal_half = { x: 1.0, y: 0.05, z: 0.75 }

pickup_radius : F32
pickup_radius = 0.4

# The floor and drops touch nothing, and a drop is not drawn until its delay
# ends. The pose is local to the entity's parent, and the host composes the
# world Pose before the Queries.
leaves : MeshIds, Entity, Pose.Pose -> List(Vocabulary.Node)
leaves = |meshes, e, pose| {
	drawn = Draw(draw(meshes, e, pose))
	match e.kind {
		Player(_) => [drawn, Collider(Collider.box(e.id, { ..pose.pos, y: pose.pos.y + player_half.y }, pose.rot, player_half))]
		Pickup => [drawn, Collider(Collider.sphere(e.id, pose.pos, pickup_radius)), Light(pickup_light(pose.pos))]
		Block => [drawn, Collider(Collider.box(e.id, pose.pos, pose.rot, block_half))]
		Goal => [drawn, Collider(Collider.box(e.id, pose.pos, pose.rot, goal_half))]
		Door(_) => [drawn, Collider(Collider.box(e.id, pose.pos, pose.rot, door_half))]
		Drop(_) if waiting(e) => []
		Drop(_) => [drawn]
	}
}
```
<!-- endregion -->

If two Colliders have the same id, the host uses the first one, skips the
second and logs the id once.

A Collider's `pos` and `rot` are local to its Group, as a Draw's are. Before
it answers the Queries, the host composes each Collider's world Pose from
the current Scene, so a Collider turns with its Group in pitch and roll as
well as yaw. It does not interpolate Colliders. A Collider at the root of
the tree is already in the world. See [Groups](scene.md#groups).

## Queries

A [Query] asks the host about the Colliders or the Draws. Put your Queries in
`Scene.queries`, and make each one with the [Query module][Query module]:

| Query | Asks for | Make it with |
|---|---|---|
| `ContactsOf` | each Collider that overlaps the owner's Collider | [`Query.contacts_of`][Query.contacts_of] |
| `Raycast` | the nearest Collider along a ray | [`Query.ray`][Query.ray] or [`Query.ray_slot`][Query.ray_slot] |
| `Overlap` | each Collider that a box or a sphere touches | [`Query.overlap`][Query.overlap] or [`Query.overlap_slot`][Query.overlap_slot] |
| `DrawRay` | the nearest Draw along a ray | [`Query.draw_ray`][Query.draw_ray] or [`Query.draw_ray_slot`][Query.draw_ray_slot] |

Queries stay in world space, even for an owner inside a Group. Give a
Query a world position. `Pose.compose` in `packages/linalg` gives the
world Pose of a child. Contacts, RayHits and OverlapHits are in world
space too.

The owner is the draw id that a Query belongs to. A slot tells apart two
Raycasts, two Overlaps or two DrawRays of one owner. Queries of two kinds can
use the same owner and slot. The [Query] type gives the full rules for owners
and slots.

## The one-step latency

The host answers the Queries of a Scene against the Colliders of the same
Scene, and the next `step` gets the [QueryResults]. So the QueryResults are
always one step old:

1. `step` N moves the player.
2. `view` N puts the player's Collider and Queries in Scene N.
3. The host answers the Queries of Scene N.
4. `step` N+1 gets the QueryResults.

The first step gets empty QueryResults, because the host does not answer
the Queries of the Scene that `view` returns after `init`.

Plan your stages around this latency. For example, the entity game pushes
the player out of a block before it moves the player, because the Contact
comes from where the player was.

## Read the results

The QueryResults hold one list for each kind of Query. A miss has no row.
The [QueryResults module][QueryResults module] reads the lists:

- `QueryResults.ray(results, owner)` gives the [RayHit] of slot 0, or
  `Err(Miss)`. `QueryResults.ray_slot` takes a slot.
- `QueryResults.overlaps(results, owner, slot)` gives the ids that the
  Overlap touched, in id order.
- `QueryResults.draw_ray(results, owner)` gives the [RayHit] of a DrawRay in
  slot 0, or `Err(Miss)`. `QueryResults.draw_ray_slot` takes a slot.
- `results.contacts` is the list of [Contact]s.

## Contacts

With no `ContactsOf` Query, the host finds no Contacts. With one or more,
it gives each overlapping pair that includes the owner of a `ContactsOf`
Query, once:

- `a` is the lower id and `b` is the higher id.
- `normal` points from `a` to `b`.
- `depth` is how far the shapes overlap along `normal`.
- The list is sorted by `a`, then by `b`.

Your Collider can be either `a` or `b`. The entity game reads a Contact
from the side of one id, then checks whether the other id is the thing it
wants:

<!-- region: examples/entity-game/main.roc#touches -->
```roc
touches : List(Contact), U64, U64 -> Bool
touches = |contacts, id, other| List.any(contacts, |c| seen_from(c, id).map_ok(|side| side.other == other) ?? Bool.False)
```
<!-- endregion -->

<!-- region: examples/entity-game/main.roc#win -->
```roc
win : Model, List(Contact) -> Model
win = |m, contacts|
	match (m.phase, player(m)) {
		(Playing, Ok(p)) if List.any(m.entities, |e| e.kind == Goal and touches(contacts, p.id, e.id)) => { ..m, phase: Won(0.0) }
		_ => m
	}
```
<!-- endregion -->

The host tests where the shapes are at each step, not the path between two
steps. So a small, fast shape can pass through a thin shape in one step.

## Rays and Overlaps

- The host makes the ray direction a unit vector. A zero direction hits
  nothing.
- A ray that starts inside a Collider hits it at the origin of the ray.
- If two Colliders are at the same distance, the lower id wins.
- An Overlap box does not turn.
- Two shapes that only touch at a face do not overlap.
- To skip more ids than the owner, make the `Raycast` or `Overlap` tag
  yourself and fill its `exclude` list.

## Rays against the Draws

Most scenery has no Collider. A `DrawRay` asks which Draw is under a ray
instead, so an editor can select a wall, or a game can put a mark on any
surface. It takes the same values as a Raycast:

```roc
aim = Query.draw_ray(pick_owner, ray.origin, ray.dir, 1000.0)
```

The next `step` reads the answer:

```roc
under = match QueryResults.draw_ray(results, pick_owner) {
	Ok(hit) => Found(hit.id, hit.point, hit.normal)
	Err(Miss) => Nothing
}
```

`hit.id` is the id of the Draw. For a Draw inside a placed Prefab it is the id
that `Prefab.node_id(placed_id, path)` gives, so you can compare it with the
nodes in the Manifest. A Draw with no id gives 0.

The ray hits what the Scene shows:

- It tests the triangles, not the box, so it goes through a doorway.
- It hits a skinned mesh in its current pose.
- It goes through the back of a surface that draws only one side.
- A LOD set counts as its nearest mesh, and not at all past its last tier.

It ignores a few things on purpose. It does not read textures, so it hits the
clear part of a leaf card. It does not follow a shader that moves the vertices.
It goes through a Scatter, so grass does not hide the ground, and through the far
ground of a World.

The host keeps no triangles until the first `DrawRay`. For each mesh that a ray
reaches after that, it reads the mesh file once more, which can take a few
milliseconds, and keeps the triangles until the mesh unloads. If your game needs
the first answer without that wait, send a `DrawRay` before you load the Pack:
each later Load then keeps its triangles. In a web build this is the only way,
because the page does not keep the files. There, a mesh that loaded before the
first `DrawRay` answers with its box, and the host logs its name.

[Scene]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Scene
[Draw]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Draw
[Collider]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Collider
[Collider module]: https://pixelsprout.dev/projects/rocco/api/platform/Collider/
[Collider.box]: https://pixelsprout.dev/projects/rocco/api/platform/Collider/#Collider.box
[Collider.sphere]: https://pixelsprout.dev/projects/rocco/api/platform/Collider/#Collider.sphere
[Collider.capsule]: https://pixelsprout.dev/projects/rocco/api/platform/Collider/#Collider.capsule
[Query]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Query
[Query module]: https://pixelsprout.dev/projects/rocco/api/platform/Query/
[Query.contacts_of]: https://pixelsprout.dev/projects/rocco/api/platform/Query/#Query.contacts_of
[Query.ray]: https://pixelsprout.dev/projects/rocco/api/platform/Query/#Query.ray
[Query.ray_slot]: https://pixelsprout.dev/projects/rocco/api/platform/Query/#Query.ray_slot
[Query.overlap]: https://pixelsprout.dev/projects/rocco/api/platform/Query/#Query.overlap
[Query.overlap_slot]: https://pixelsprout.dev/projects/rocco/api/platform/Query/#Query.overlap_slot
[Query.draw_ray]: https://pixelsprout.dev/projects/rocco/api/platform/Query/#Query.draw_ray
[Query.draw_ray_slot]: https://pixelsprout.dev/projects/rocco/api/platform/Query/#Query.draw_ray_slot
[QueryResults]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.QueryResults
[QueryResults module]: https://pixelsprout.dev/projects/rocco/api/platform/QueryResults/
[RayHit]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.RayHit
[Contact]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Contact
