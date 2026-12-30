---
title: The Scene
summary: Why your game describes each frame instead of drawing it, the tree of Nodes, how the host pairs Draws and Groups by id to draw smoothly, and the camera, lights and colours.
order: 4
---

# The Scene

In many engines, game code draws things: it calls a draw function for each
object, every frame. That ties your game to the display rate, and it makes
the drawing code hard to test.

In rocco, your game never draws. Instead, `view` returns a [Scene] each
fixed step: a plain value that describes what should be on the screen now,
and which shapes can touch. The host keeps the last two Scenes, compares
them and does the drawing. Because it has two Scenes, the host can draw
smooth frames between steps at whatever rate the display runs, and your
game never has to think about frames.

Your game builds a new Scene from the Model at each step. It never changes
an old Scene, and it doesn't need to keep one.

## A first Scene

Pong's `view` draws six cubes, each with its own id, scale and tint. It
adds a Camera from the camera package, two Lights and its UI:

<!-- region: examples/pong/main.roc#view -->
```roc
box : U32, U64, Vec3, Vec3, Rgb -> Vocabulary.Draw
box = |mesh, id, pos, scale, tint| { ..Draw.default, id, mesh, pos, scale, tint }

view : Model -> Vocabulary.Scene
view = |m| {
	c = m.cube
	nodes = [
		Light(ambient),
		Light(sun),
		Draw(box(c, 10, { x: 0.0, y: -0.1, z: 0.0 }, { x: 2.0 * half_width, y: 0.1, z: 2.0 * half_depth }, { r: 0.01, g: 0.013, b: 0.02 })),
		Draw(box(c, 11, { x: 0.0, y: 0.1, z: -half_depth - 0.15 }, { x: 2.0 * half_width, y: 0.3, z: 0.3 }, white)),
		Draw(box(c, 12, { x: 0.0, y: 0.1, z: half_depth + 0.15 }, { x: 2.0 * half_width, y: 0.3, z: 0.3 }, white)),
		Draw(box(c, 0, { x: -paddle_x, y: 0.2, z: m.left }, { x: 2.0 * paddle_half_thick, y: 0.4, z: 2.0 * paddle_half_len }, { r: 0.073, g: 0.448, b: 1.0 })),
		Draw(box(c, 1, { x: paddle_x, y: 0.2, z: m.right }, { x: 2.0 * paddle_half_thick, y: 0.4, z: 2.0 * paddle_half_len }, { r: 1.0, g: 0.214, b: 0.073 })),
		Draw(box(c, m.ball.id, { x: m.ball.x, y: 0.2, z: m.ball.z }, { x: 2.0 * ball_half, y: 2.0 * ball_half, z: 2.0 * ball_half }, white)),
	]

	{ ..Scene.empty, camera: Cam.look_at({ x: 0.0, y: 14.0, z: 7.0 }, { x: 0.0, y: 0.0, z: 0.0 }), nodes, ui: hud(m) }
}
```
<!-- endregion -->

Pong starts each Draw from `Draw.default` and its Scene from `Scene.empty`,
then sets only the fields it cares about. It keeps the default `queries`,
`environment` and `cursor`. Start your own records the same way.
[Defaults to start from](#defaults-to-start-from) lists every default
record.

A Scene is a Description: it says what should be true now, and the host
works out what to change. A [Command] is different, because it asks the
host to do one thing once.

## The fields

| Field | Holds | Page |
|---|---|---|
| `camera` | the [Camera] | this page |
| `nodes` | the root [Node]s of the 3D tree: Groups, Draws, Lights, Colliders, Speakers and Emitters | this page |
| `environment` | the [Environment]: the sky id, the colour behind the 3D view, the tone map, the exposure, fog and bloom | this page and [Assets and Packs](assets.md) |
| `queries` | the [Query]s for the next step | [Collisions and Queries](collisions.md) |
| `cursor` | the [Cursor] | [Input](input.md) |
| `holds_close` | if the window stays open when the player closes it | [Input](input.md#hold-a-close) |
| `ui` | the root [Element]s of the UI tree over the 3D view | [The UI](ui.md) |
| `debug` | the [Debug] lines, text and Collider wireframes | [this page](#debug-drawing) |
| `small_scenes` | the 3D pictures that Panels of the UI show | [this page](#small-scenes) |

## Particles

Put an [Emitter] in the Node tree to draw smoke, dust or sparks.
Start each Emitter from `Emitter.default` and set `rate` in particles per second.
Call `Emitter.burst(id, count)` from `init` or `step` for a single burst.
The host resolves bursts against the Scene from that same call.

An Emitter's `pos` is local to its Group, as a Draw's `pos` is.
An Emitter at the root is at a world place.
Put an Emitter in a Group to carry it on a moving object: a torch on the player or exhaust on a cart.
Under an Attach, an Emitter follows the Joint.
The host takes the world place from the current Scene, with no interpolation.

A particle lives in the world after it spawns, so a moving Emitter leaves a trail.
The particles of one step spawn along the line from the previous world place to the current one, so a fast Emitter leaves an even trail.
A burst spawns at the current world place.

The host simulates particles at the fixed step rate.
The Emitter's seed controls its random velocity offsets.
`velocity_spread` sets the uniform offset range for each velocity axis.
`velocity` and `velocity_spread` turn with the Group, so exhaust points out of the back of a turning cart.
The host interpolates position, size and colour for each frame.
Size uses world units; colour uses linear HDR values.

Four fields shape outdoor effects, each 0 for none.
They stay in the world under any Group, because they stand for gravity, lift and wind.
`acceleration` adds to each particle's velocity every second: gravity for spray, a lift for smoke.
`spawn_radius` starts each particle on a level disc round the world place.
`swirl` turns each particle about the upright line through the world place, in radians a second, counter-clockwise seen from above.
`outward` moves each particle away from that line in metres a second, or toward it when negative.
A dust devil is an Emitter that moves with a swirl, a lift and a little outward drift.

`time_scale` is the Emitter's clock against the host's step.
Use 0 to hold an Emitter's particles still while the game pauses, and other values for a game's own tempo.

Use `Alpha` for smoke and dust.
The host sorts Alpha Emitters with Blend Draws by world place.
Use `Add` for sparks.
The host draws Add Emitters after that sort.
Particles test opaque depth and write no depth.

Image id `0` selects the built-in soft round sprite.
A nonzero `image` id selects a Pack image.
If that image is missing or unloaded, the host omits those particles and logs once.
Particles keep no Pack reference.

The host pairs an Emitter with the Emitter of the same id anywhere in the previous Scene.
An Emitter that moves to another Group keeps its particles and its random sequence.
If two Emitters share an id, the first in a depth-first walk wins and the host logs once.
Give an id to an Emitter that you burst.
An Emitter with id 0 pairs by its place among the id-0 Emitters under its nearest Group with an id.
So a torch Group that you repeat needs no Emitter ids, and a burst cannot name id 0.

Removing an Emitter, or the Group that holds it, stops new emission.
Existing particles drain where they are, with its last world place and settings.
Reusing a draining id keeps its random sequence.
A changed seed resets the sequence for future particles.
After a removed Emitter drains, its id starts a new sequence.
Settings changes also affect particles already alive.

The host accepts 128 Emitters, including draining Emitters, and 8192 particles.
Emitters keep their host slot until they drain.
New Emitters take the first free slot.
Continuous emission fills free particle slots in slot order.
Bursts fill free particle slots in command order.
Bursts run before continuous emission.
Dropped emissions do not queue for later steps.
The first 128 distinct burst ids per step are accepted.
Repeated burst ids combine up to 8192 particles.

Run the `particles` example for smoke, a Pack-image dust Emitter, additive sparks and a cart that trails exhaust.
Press B for sparks, R to remove or restore the Emitters, U to unload the image, and L to reload it.

## The tree of Nodes

`Scene.nodes` holds the 3D part of the Scene as a tree. A [Node] is one of
eight tags, and your game writes the tags directly:

- `Draw(draw)`: a [Draw], a mesh to draw. See [Pairing by id](#pairing-by-id).
- `Light(light)`: a [Light]. See [Lights](#lights).
- `Collider(collider)`: a [Collider], a shape that Queries can test. See
  [Collisions and Queries](collisions.md).
- `Speaker(speaker)`: a [Speaker], a Sound that plays while the Scene holds
  it. See [Sound](sound.md#speakers).
- `Emitter(emitter)`: an [Emitter], a place the host spawns particles from.
  See [Particles](#particles).
- `Group({ id, pos, rot, selected }, children)`: a Group id, a Pose and a list of
  child Nodes. See [Groups](#groups).
- `Attach({ draw, joint }, children)`: a draw id, the name of a Joint in
  that Draw's Skin and a list of child Nodes. See
  [Attaching to a Joint](#attaching-to-a-joint).
- `Prefab({ id, prefab, pos, rot, scale, changes })`: a placed Prefab, a
  tree of Nodes from a Pack. See [Prefabs](#prefabs).

A game with no Groups writes a flat list of leaves, such as
`[Light(Light.ambient(grey)), Draw(floor), Draw(player)]`. The order of the
list matters only for Lights. A Roc test can read the tree with a pattern,
such as `[Light(_), Light(_), Draw(d), ..]`.

## Groups

A Group holds the Nodes that belong to one thing, such as a player and the
drops it carries. It has a Group id and a Pose: a `pos` and a `rot`. The
Pose of each child is local to the Group, so a child at `pos` (0, 0, 1)
sits one unit in front of its Group and turns with it. Groups can nest.
A root Node's Pose is in the world.

A Group has no scale. The `scale` of a Draw acts on that Draw only.

Set `selected` to `Bool.False` for an ordinary Group.
Set it to `Bool.True` to include every descendant Draw in one Selection union.
Nested Groups inherit selection from any selected ancestor.
The current Scene supplies selection membership without interpolation.
The host supplies coverage and nearest selected depth, including geometry behind walls.
A Post shader compares selected depth with independent scene depth to choose its occlusion policy.
Blend materials cover their full shape, including alpha-zero glass.
Mask materials preserve their cutoff and deformation.
See [Runtime Post effects](../docs/guides/post-runtime.md) for the shader inputs and example policies.

A Group id is optional, as a draw id is. See [Pairing by id](#pairing-by-id).
Group ids and draw ids are apart. A Group pairs only with a Group, so an
entity can use its own id for both its Group and its Draw. Keep a Group's
id the same from one step to the next, as you do for a Draw.

To draw a frame between two steps, the host pairs each Group with the
first Group of the same id in the previous Scene, in tree order. Then, for
each Node:

- If the Node has the same parent Group id in both Scenes, the host
  interpolates its local Pose and then composes it with the interpolated
  Pose of its parent. A drop on a turning player follows an arc, not a
  straight line between the two steps.
- If the parent changed, the host composes the world Pose in each Scene
  and interpolates between those. A Node that moves to a new Group does
  not jump.

If two Groups in a Scene share an id, both draw their children. The first
one pairs, and the host logs once. `Launch.capacity.groups`, 1024 by
default, is the number of Groups the host pairs in one Scene. Past it, the
host pairs the first Groups and logs once. See [Launch](launch.md).

A Light has no id. It takes the interpolated Pose of its Group, and its own
local values come from the current Scene. A Group moves and turns a Point
light, turns the `dir` of a Directional light and does not change an
Ambient light.

The host composes each Collider's world Pose from the current Scene, with
no interpolation, before it answers the Queries. Queries, Contacts,
RayHits and OverlapHits stay in world space.

When your game moves a Node to a new Group and wants it to stay where it
is, give it the local Pose that [`Pose.relative`][Pose.relative] returns.
[`Pose.compose`][Pose.compose] gives the world Pose of a local one, with
the rule the host uses. Both are in `packages/linalg`.

## Prefabs

A Prefab is a tree of Nodes that an author writes before the game runs, in
a JSON file that a Pack loads. A large part of a level that does not
change, such as a yard with trees and a lamp, is one Prefab.
[Assets and Packs](assets.md#prefabs) gives the file and how it loads.

To place a Prefab, put one `Prefab` Node in the Scene:

- `id`: the placement id. Get it from your `Id.Ids`, with `Id.empty` and
  `ids.fresh()`, and keep it the same from one step to the next.
- `prefab`: the Prefab's id from the Manifest, as a Draw's `mesh` is a
  mesh id. `Mesh.resolve(manifest, "prefab/yard")` gives it.
- `pos`, `rot` and `scale`: the Pose of the Prefab's root.
- `changes`: the nodes to alter in this step. See [Changes](#changes).

The host expands the Prefab. It draws it as a Group with the id
`Prefab.node_id(id, [])`, and the Group's children are the Prefab's Draws,
Lights, Colliders and Speakers. The Groups in the Prefab only move, turn
and scale the nodes under them. A Prefab node in the Prefab expands in
the same way. Your game sends one Node for the whole Prefab, so a large
Prefab costs little at the seam.

Each expanded Draw, Collider and Speaker gets the id
[`Prefab.node_id(placed, path)`][Prefab.node_id]. A Path is the list of
local ids from the placed Prefab down to the node, through each nested
Prefab. These ids set bit 63. `Id.fresh` never sets it, so an expanded id
never takes one of your ids. Use the id to name an expanded node, for
example in a Query or a Contact.

The placed `scale` and the `scale` of each Group and nested Prefab node in
the file move the children and size each part:

- A Draw's scale and a Box's half sizes take the scale on each axis.
- A Sphere's radius takes the largest scale factor.
- A Capsule's radius takes the larger of the x and z factors. Its half
  height takes the y factor.
- A Point Light's `range` and a Speaker's `range` do not scale.

Keep these scales positive. A negative scale mirrors the positions of the
nodes directly under it, but not the parts themselves, and not the
positions inside a Group or a nested Prefab under it.

Each placed Prefab is one Group in the Scene, so it takes one of the
`Launch.capacity.groups` that the host pairs, 1024 by default. The Groups
inside the Prefab take none.

If the `prefab` id is not a loaded Prefab, the host draws nothing for the
Node and logs once for that id. The `scene` reply of the
[Bridge](bridge.md) shows the Prefab Node as your game sent it, not the
expanded nodes.

### Changes

A Change alters one node of a placed Prefab for the step that sends it:

- `Hide(path)` leaves out the node and every node under it.
- `Replace(path, node)` sends `node` in its place.

The path starts below the placed Prefab. It can continue into a nested
Prefab. The Pose of a replacement is in the placed Prefab's own space: the
space that `Prefab.world(manifest, { name, at: Prefab.identity })` gives.
The placed Pose and scale then apply to it. A replacement Draw, Collider or
Speaker with id 0 takes the id of the node that it replaces, so it pairs
with that node in the last Scene.

If no node has the path, the Change does nothing and the host logs once.
A Change inside a subtree that an earlier Change hid or replaced does
nothing. So if two Changes name one path, the first one applies.
Send a Change only for a node that must change. With no Changes, the host
uses the same expansion from the step before, so a Prefab costs least
when most of it stays as authored. The placed `pos` and `rot` can change
each step at no extra cost. A placed `scale` that changes each step makes
the host build the whole expansion again in each step.

### Read a Prefab in loaded

`loaded` gets the nodes of each Prefab in its Manifest entry, in the
`content` field. The `Prefab` module reads them:

- [`Prefab.nodes(manifest, name)`][Prefab.nodes]: the nodes of one Prefab,
  in pre-order, with Poses local to the parent node.
- [`Prefab.world(manifest, { name, at })`][Prefab.world]: every node, with
  the nodes of each nested Prefab after it. Each Pose is composed into the
  space of `at` with the host's rule.
- [`Prefab.tagged(placed, tag)`][Prefab.tagged]: the nodes that carry a tag.
- [`Prefab.property(node, name)`][Prefab.property]: the value of a property,
  or `Err(Missing)`.

`examples/prefabs` loads `prefab/yard`, which places `prefab/tree` three
times at different scales. Its `loaded` puts a cube on each Marker tagged
`spawn`, with the size from the Marker's `size` property. Each cube stands
on the heightfield that the yard names, as
[Heightfields](assets.md#heightfields) shows. Then it finds
the Changes that its `view` sends: a Hide of one tree, and a red Draw in
place of the crown of another:

<!-- region: examples/prefabs/main.roc#loaded -->
```roc
# loaded reads the yard once. The Primitives stand on each spawn Marker, on
# the mound where it lies under one, and the Changes stay the same for every
# step. The yard's Ground node names the mound in an asset property, so the
# Load of the yard loads the mound too. The mound's grid stays in the Model
# for step.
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
	{ ..model, mound, ids: terrain.ids, yard: Mesh.resolve(manifest, yard_name), changes: changes(manifest), on_spawns: spawned.draws, terrain: terrain.draws }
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
```
<!-- endregion -->

`view` sends the Prefab with its Changes, the cubes, the terrain and the
walking character:

<!-- region: examples/prefabs/main.roc#view -->
```roc
view : Model -> Vocabulary.Scene
view = |model| {
	..Scene.empty,
	camera: Cam.look_at({ x: 3.0, y: 5.0, z: 9.0 }, { x: 0.5, y: 1.0, z: 0.0 }),
	nodes: List.join([
		[Light(Light.ambient({ r: 0.3, g: 0.3, b: 0.35 })), Light(Light.sun({ x: -0.4, y: -0.8, z: -0.45 }, { r: 3.0, g: 3.0, b: 3.0 }))],
		[Prefab({ id: model.placed, prefab: model.yard, pos: placement.pos, rot: placement.rot, scale: placement.scale, changes: model.changes })],
		model.on_spawns.map(|ball| Draw(ball)),
		model.terrain.map(|block| Draw(block)),
		[Draw(walker_draw(model))],
	]),
}
```
<!-- endregion -->

The yard also names `mesh/lantern`, which is not on disk. That name gets
id 0, so the lantern draws as the fallback mesh, and the host logs it once.

## Attaching to a Joint

An Attach puts its children on one Joint of a skinned Draw, such as a hat
on a head or a lantern in a hand. Name the Draw by its draw id and the
Joint by its node name in the .glb:

```roc
Attach({ draw: pip_id, joint: "head" }, [Draw(orb), Light(glow)])
```

Each child's Pose is local to the Joint. The host poses the Skin first and
then places the children in the same frame, so they follow the Clip with no
lag. The children take the Joint's position and rot, never its scale. To
size an attached mesh, set the `scale` of its own Draw.

The Attach can sit anywhere in the tree. Its parent Group does not move
it; only the Joint does. Draws, Lights, Colliders, Speakers and Emitters under an
Attach all move with the Joint.

If no Draw has that id, the Draw's mesh has no Skin, or the Skin has no
Joint of that name, the host draws none of the children and logs once for
that draw id and joint. The log lists the Joint names of the Skin, so a
typo is easy to find. `examples/attach` shows an orb on Pip's head and a
lantern in Pip's hand.

## Animation

A skinned Draw plays its Clips through its `pose`, and `ground.feet` keeps
its feet out of the ground in a fade. [Animation](animation.md) explains
Clips, fades, phase sync and Grounding.

## Pairing by id

The host draws frames at the rate of the display, not at the step rate. To
draw a frame that falls between two steps, it interpolates between the
previous Scene and the current one.

To do that, the host pairs each Draw in the current Scene with the Draw
that has the same `id` in the previous Scene. It interpolates `pos`,
`scale`, `rot` and `scale_rot` between the two, but not `mesh` or `tint`.
A Draw with no partner simply draws where it is.

The host blends the `pose` of a skinned Draw too. [The Pose of a
Draw](animation.md#the-pose-of-a-draw) gives the rules.

An id is optional. A Draw or Group with id 0 has no id, and the host pairs
it by its place instead: the first Draw with id 0 in a Group pairs with the
first one there in the previous Scene, the second with the second, and so on.
Only siblings of the same kind that also have id 0 count, so a new Light or a
Draw with an id shifts nothing. Fixed scenery works well this way.

If a list of Draws with id 0 gains or loses one near the front, each Draw after
it pairs with its neighbour and slides from there. So give an id to anything
that comes, goes or moves between lists. For those things, follow these rules:

- Give each such Draw an id that no other Draw in the Scene has.
- Keep the id of a thing the same from one step to the next.
- Give a new thing a new id, so that it does not slide from where an old
  thing was. `Id.Ids` makes one for you, as shown below.
- Give an id to a Draw that an Attach names. An Attach to draw id 0 places
  nothing, and the host logs it once.
- Keep every id below 2^63. The host uses the higher ids for the nodes of
  placed Prefabs, and a debug build logs a typed id that is too high.

If two Draws in a Scene have the same id, both draw, and the host logs the
id once. A Draw keeps its id when it moves to a new Group, so it pairs
with its previous self.

Pong gives the ball a new id at each serve. So the new ball appears at the
centre, and doesn't slide back across the court:

<!-- region: examples/pong/main.roc#serve -->
```roc
serve : Model, F32 -> Model
serve = |m, dir| {
	rng = next_rng(m.rng)
	serves = m.serves + 1
	ball = { id: ball_id_base + serves, x: 0.0, z: 0.0, vx: dir * serve_speed, vz: (unit(rng) - 0.5) * 6.0 }

	{ ..m, ball, serves, rng }
}
```
<!-- endregion -->

You don't need to number things by hand. `Id.empty` is a counter, and
`ids.fresh()` gives the next id with the counter that follows it. Keep the
counter in your Model, and no two things ever get the same id. It starts at
1 on every run, so a replay gets the same ids too. The entity game gives
each new entity its id this way, from the pickups at the start of a round to
the drops that fall from a collected one:

<!-- region: examples/entity-game/main.roc#with-ids -->
```roc
# Gives each new entity the next id, in order.
with_ids : Id.Ids, List(Entity) -> { ids : Id.Ids, entities : List(Entity) }
with_ids = |ids, entities| entities.fold(
	{ ids, entities: [] },
	|so_far, entity| {
		(next, id) = so_far.ids.fresh()
		{ ids: next, entities: so_far.entities.append({ ..entity, id }) }
	},
)
```
<!-- endregion -->

Its floor and the player's shadow are always there, so they have no id.

A Speaker, a Panel, an Emitter that you burst and a Draw that an Attach
names always need an id, because your game names them by it. If there is only
ever one of a thing, as with a tutorial's music Speaker, a constant works
well.

## The camera

The [camera package][Camera package] makes a Camera. Add
`cam: "{{camera_url}}"` to the header of your app, then write
`import cam.Camera as Cam`. On GitHub, get the URL as
[Shipping a game](shipping.md#the-header) explains. Pong uses
[`Cam.look_at`][Camera.look_at] above. [`Cam.follow`][Camera.follow] keeps
the eye at an offset from a target, such as the player.

The host interpolates the `eye`, `target` and `up` of the Camera, but not
`fov_y`. If `up` is zero or points along the view, the host uses +y and
logs once.

## Lights

The host has no light of its own, so a Scene with no Lights draws black.
The [Light] type lists the kinds of Light. Put each one in `Scene.nodes`
with the `Light` tag.

Light colours are linear, and they carry the intensity, so a channel can go
above 1. The surface divides the diffuse light by pi. So a Directional
colour of 3.14 lights a white matte surface that faces it to about 1,
before the tone map.

Use [`Light.sun`][Light.sun] for the one light that casts a shadow. With
one cascade, the shadow map covers each Draw of the Scene. With more
cascades, set by `Launch.shadow_cascades`, the maps cover the first 150
metres of the view.

The host uses the first Ambient light.
It accepts four Directional lights, with the Sun first, and 1,024 Point lights in Scene order.
A late Sun replaces the last retained Directional when necessary.
The host divides the camera view into screen tiles and depth slices, called clusters.
Each cluster keeps up to 64 Point lights.
A full cluster keeps lights nearest its centre, with Scene order resolving ties.
The host logs each limit once per run.
Large floor meshes can receive lamps across their whole surface.
The `clustered-lights` example shows 200 moving lamps on one tiled floor Draw.

“First” follows a depth-first walk of the tree.
A Group's children come immediately after the Group, before the Nodes that follow it.
The first Directional light that sets `shadow` is the Sun.
Point lights cast no shadows.

A few rules to know:

- The host drops a Directional light with a zero `dir`, and a Point light
  with a `range` of 0 or less. It logs each reason once.
- Lights have no id, so the host does not interpolate them. A light that
  moves inside its Group jumps once each fixed step. A light moves smoothly
  when its Group does.

## Glow

A Draw's `glow` is the light that its surface gives off. The host adds it
after the lights, so a glowing surface shows in a Scene with no Light at
all. Like a light colour, a glow is linear and can go above 1. The glow
example's window keeps a dark tint and puts its brightness in the glow:

<!-- region: examples/glow/main.roc#window -->
```roc
window : Vocabulary.Draw
window = { ..Draw.default, id: 3, mesh: Mesh.primitive(Cube), pos: { x: 0.0, y: 1.4, z: -1.33 }, scale: { x: 1.4, y: 0.6, z: 0.06 }, tint: { r: 0.02, g: 0.018, b: 0.015 }, glow: { r: 3.2, g: 1.9, b: 0.6 } }
```
<!-- endregion -->

A glow lights nothing else. The floor under a glowing window stays dark.
So a thing that should light its surroundings also needs a Light. Put a
Draw with a glow and a Point Light side by side. The glow example's orbs
each pair a glowing sphere with a Point Light at its centre, in the same
colour:

<!-- region: examples/glow/main.roc#orb -->
```roc
orb : U64, Vec3, Rgb -> List(Vocabulary.Node)
orb = |id, pos, color| {
	lit = { r: color.r * 3.0, g: color.g * 3.0, b: color.b * 3.0 }
	sphere = { ..Draw.default, id, mesh: Mesh.primitive(Sphere), pos, scale: { x: 0.5, y: 0.5, z: 0.5 }, tint: color, glow: lit }
	[Draw(sphere), Light(Light.point(pos, lit, 4.0))]
}
```
<!-- endregion -->

Each Point counts toward the Scene's 1,024 Point limit.
A glTF mesh can also glow through its Material's emissive, and its Draw's glow adds to that.
See [Assets and Packs](assets.md).

A tint above 1 is no longer the way to make a surface glow. A tint
multiplies the lit colour, so it shows only where a Light reaches.

## Colours

Every colour is linear, not sRGB. The host multiplies the colour of the
mesh by the `tint` of the Draw. The fallback mesh ignores the tint and the
glow. The host adds the glow after the lights and before the tone map.

The host draws the 3D view in linear colour and turns it into screen
colour at the end of each frame, as [The environment](#the-environment)
explains. The UI draws after that, so it shows the colours you give it.

## The environment

`Scene.environment` sets the look of the whole 3D view: what shows behind
the meshes, how the linear colour becomes screen colour, the fog and the
bloom. Start from `Environment.default` and set only what you need. The
glow example sets its tone map and its bloom from its Model:

<!-- region: examples/glow/main.roc#environment -->
```roc
bloom_strength : F32
bloom_strength = 0.2

environment : Model -> Vocabulary.Environment
environment = |model| {
	strength = if (model.bloom) bloom_strength else 0.0
	{ ..Environment.default, tone_map: model.tone_map, bloom: { ..Environment.default.bloom, strength } }
}
```
<!-- endregion -->

The host takes the environment from the newest Scene each frame, with no
blend between two Scenes, so a change shows at once. None of it changes
the UI.

| Field | Default | Sets |
|---|---|---|
| `sky` | 0, no sky | the sky drawn behind the meshes |
| `sky_blend` | an `amount` of 0, which is off | a second sky that `sky` blends toward |
| `clear` | black | the colour behind the meshes where no sky is |
| `tone_map` | `Aces` | how a bright colour rolls off to the screen |
| `exposure` | 1 | a multiplier on every colour before the tone map |
| `fog` | an `amount` of 0, which is off | a fade towards one colour with distance |
| `bloom` | a `strength` of 0, which is off | a soft halo around very bright surfaces |

### Sky and clear colour

Each frame starts from the `clear` colour. The meshes draw over it, and
then the sky fills every pixel that no mesh covers. A `sky` of 0, or an id
that the host does not know, draws no sky, so the `clear` colour shows
behind the meshes instead. [Assets and Packs](assets.md) shows how to load
a sky and get its id. Like every colour, `clear` is linear, and both it and
the sky go through the tone map.

The sky also lights the meshes, so changing `sky` from one frame to the
next makes the light jump. To move between two skies smoothly, such as
over a day, set `sky_blend`: a second sky `to` and an `amount` from 0 to 1.
The background and the light of the lit surfaces blend toward `to`
together. An `amount` of 0 shows `sky` alone and 1 shows `to` alone. Once a
blend reaches 1, set `sky` to the second sky and the amount back to 0, and
nothing changes on screen.

```roc
environment: { ..Environment.default, sky: model.dawn, sky_blend: { to: model.noon, amount: model.day_share } }
```

### Tone map and exposure

The host multiplies the 3D view by `exposure`, then tone maps all of it
and encodes it to sRGB for the screen. Lit and unlit surfaces, the sky and
the `clear` colour all go through the tone map. Under the default `Aces`
tone map an unlit colour shows a little darker than its value. `Neutral`
keeps a colour closest to its value, and `AgX` keeps a bright colour from
shifting hue. The glow example cycles the three with T, so you can compare
them on one Scene.

`exposure` is a plain multiplier: 2 doubles every colour before the tone
map, and 0.5 halves it. Use it to brighten or darken the whole Scene
without changing each Light.

```roc
environment: { ..Environment.default, tone_map: AgX, exposure: 1.4 }
```

### Fog

Fog fades each mesh towards one colour as it gets further from the camera.
Up to `start` units away a surface draws as it would without fog. From
there the fog grows in a straight line until, at `end` units and beyond,
the surface is `amount` of the way to `color`. An `amount` of 1 hides a far
surface in the fog colour, and the default `amount` of 0 turns fog off.

```roc
environment: { ..Environment.default, fog: { color: { r: 0.32, g: 0.36, b: 0.45 }, start: 8.0, end: 40.0, amount: 1.0, sky: 0.0 } }
```

The distance is measured straight from the camera, so the fog stays put
when the camera turns on the spot. The fog mixes the whole colour of a
surface after its lights and its glow, so a far lamp or an unlit sign
fades too. The `clear` colour does not fog. To fog the sky, set the fog's
`sky` from 0 to 1. The host mixes the fog colour into the sky by that much
at the horizon and below, less higher up, and not at all straight
overhead, so far meshes melt into a hazy horizon. It works even with an
`amount` of 0. With no sky, set the fog `color` to the `clear` colour
instead, so that far meshes melt into what is behind them instead of
showing as flat shapes against it. The fog colour is linear, like every
other colour, and goes through the tone map with the rest of the 3D view.

### Bloom

Bloom spreads the light of a very bright surface into a soft halo around
it, the way a lamp or a neon sign looks on a hazy night or through a
camera. It is off until you raise `strength`. The glow example above sets
only the strength, 0.2, and keeps the default threshold and knee. Press B
in the glow example to turn its bloom off and on.

The host keeps the light above `threshold`, blurs it at up to six sizes,
sums the blurs and adds `strength` times the result to the 3D view,
before the exposure and the tone map. `knee` softens the cut: the halo
fades in from `threshold - knee` and takes all the light above `threshold`
from `threshold + knee`. The threshold compares the brightest channel of
the colour before the exposure, so a change of exposure makes the halo
brighter or dimmer but does not change which surfaces bloom.

The default threshold of 2 suits a glow of about 3, like the glow
example's window, orbs and neon. It halos them but not a wall or a floor
that a Light makes a little brighter than 1. If a lit surface starts to
glow, raise the threshold. If a glow gets no halo, make the glow brighter
or lower the threshold. A strength of about 0.2 gives a clear halo, and a
strength near 1 washes the Scene out.

The blurs are sized in logical pixels, so the halo looks the same on a
Retina display and on a 1x display. The largest blur needs a window of at
least 512 logical pixels on its shorter side. A smaller window drops it
and shows a smaller, dimmer halo, so check the strength at the window size
your players use. Bloom adds up to eleven small passes to each frame, and
a strength of 0 runs none of them.

## Debug drawing

A game computes many things that a player never sees: where a Raycast goes,
what it hit, how big a Collider is. Set `Scene.debug` to see them while you
work. This sentry shows where it looks, marks the point that its Raycast
hit and names each part:

<!-- region: examples/debug-draw/main.roc#debug -->
```roc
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
```
<!-- endregion -->

`view` then sets `debug: debug(model)`, or `Debug.off` to draw none of it.
`Scene.empty` has `Debug.off`. Run the `debug-draw` example and press D to
turn its debug drawing off and on.

Each entry of `lines` joins two world points in a linear colour. With
`depth: Tested`, a surface in front of the line hides it, so you can tell
what is behind what. With `depth: OnTop`, the line always shows. A line is
1.5 logical pixels wide however far away it is. Lines draw in the 3D view, so bloom, the
tone map and Post shaders change them, but Lights and fog do not.

Each entry of `texts` puts one line of text at a world point, centred on it. The size
is in logical pixels and does not change with the distance. The text uses
the default UI font and draws under the UI and over everything else, so a wall does
not hide it. Text at a point behind the camera does not draw.

`colliders` draws the shape of every Collider in the Scene in green, on top
of the 3D view. Each shape is where the Queries test it. The host does not
interpolate debug drawing, so at a low step rate a wireframe can be a little
ahead of the Draw that it belongs to.

The host draws at most 16384 lines in a frame. A Box takes 12 of them, a
Sphere 72 and a Capsule 100, after the game's own `lines`. Each character of
text takes one of the [Launch](launch.md) capacity `ui_quads` that the UI
left over. Past either limit, the host logs once and drops the rest.

## Small Scenes

A Panel of the UI can show a small 3D picture of its own, such as an item in
an inventory or the player on a character screen. Put a Small Scene in
`Scene.small_scenes`, and give a Panel the `image` `SmallScene(id)` with the
same id. `examples/inventory` shows four items and a large picture that turns.
Each picture has its own Camera, Lights and Environment:

<!-- region: examples/inventory/main.roc#inventory-picture -->
```roc
# A Small Scene has its own Camera, Lights and Environment. Its Nodes stand
# still, and only the large one gets a new `yaw`.
picture : { id : U64, yaw : F32 }, List(Vocabulary.Node) -> Vocabulary.SmallScene
picture = |{ id, yaw }, nodes| {
	turned = Group({ id: 0, pos: { x: 0.0, y: 0.0, z: 0.0 }, rot: Quat.from_yaw(yaw), selected: False }, nodes)
	{
		id,
		camera: { ..Cam.look_at({ x: 0.0, y: 0.7, z: 3.0 }, { x: 0.0, y: 0.0, z: 0.0 }), fov_y: 0.75 },
		nodes: [
			Light(Light.ambient({ r: 0.5, g: 0.55, b: 0.65 })),
			Light(Light.directional({ x: -0.5, y: -0.7, z: -0.6 }, { r: 3.5, g: 3.3, b: 3.0 })),
			turned,
		],
		environment: { ..Environment.default, clear: { r: 0.03, g: 0.035, b: 0.05 } },
		update: OnChange,
	}
}
```
<!-- endregion -->

The view lists one Small Scene for each slot and one for the large picture. The
Panels name them by id:

<!-- region: examples/inventory/main.roc#inventory-view -->
```roc
view : Model -> Vocabulary.Scene
view = |model| {
	small_scenes = List.join([
		items.map(|item| picture({ id: item.id, yaw: 0.6 }, item.nodes)),
		items.keep_if(|item| item.id == model.chosen).map(|item| picture({ id: large_id, yaw: model.yaw }, item.nodes)),
	])
	{ ..Scene.empty, environment: { ..Environment.default, clear: { r: 0.012, g: 0.014, b: 0.02 } }, small_scenes, ui: [element(bag(model))] }
}

slot : Model, Item -> Ui.Node
slot = |{ buttons, chosen, .. }, { id, name, .. }| {
	look = buttons.panel({ id, width: Fixed(132.0), theme, focus: Focus.none })
	border = if (id == chosen) { width: 2.0, color: theme.accent } else theme.border
	Panel(
		{ ..look, direction: Col, gap: 6.0, border, child_align: { x: Center, y: Center } },
		[
			Panel({ ..Ui.default_panel, width: Fixed(112.0), height: Fixed(96.0), radius: 6.0, background: theme.field, image: SmallScene(id) }, []),
			Widget.label(theme, name),
		],
	)
}
```
<!-- endregion -->

The picture has the size of the Panel. Until the first one is ready, the Panel
shows its `background`.

A Small Scene draws Draws, Groups, Attaches and Prefabs, with their Clips. It
skips Scatters, Emitters, Colliders and Speakers. No light casts a shadow in it,
and `bloom` and `sky_blend` do nothing. It uses the first 16 Points.

### What a picture costs

The host draws a picture again only when it has to: when the Small Scene, the
size of the Panel or the loaded Packs change. So a page of still items costs
almost nothing, and only the one that turns is drawn in each Frame. The host
draws at most two pictures in one Frame, so a page of new items fills in over a
few Frames. A run with a Driver has no such limit, so its screenshots are the
same each time. The host draws at most 64 Small Scenes, and it frees a picture
when its id leaves the list.

A picture does not interpolate. It changes once in each fixed step, like the UI.

### Keep a picture without its meshes

A list of hundreds of Prefabs should not hold the meshes of all of them. Load one
Prefab, show its Small Scene, and wait until `results.ui.drawn` holds the id. From
then on, give that Small Scene `update: Keep` and unload the Pack. The host leaves
the picture as it is and reads no Nodes, so they can be `[]`. Go back to
`OnChange` when the Prefab changes. The Editor's Assets Pane works like this.

## Defaults to start from

The platform gives a default record for each large record. Start from it
with a record update, and set only the fields that you need.

| Record | Default | Use |
|---|---|---|
| Scene | [`Scene.empty`][Scene.empty] | the start of each Scene in `view` |
| Environment | [`Environment.default`][Environment.default] | the start of `Scene.environment`. Set `sky`, `tone_map`, `fog` or `bloom`. |
| Debug | [`Debug.off`][Debug.off] | no debug drawing. Set `lines`, `texts` or `colliders`. |
| Emitter | [`Emitter.default`][Emitter.default] | the start of each Emitter. Set `rate`, and `id` to burst it. |
| Draw | [`Draw.default`][Draw.default] | the start of each Draw. Set `mesh`, and `id` if it comes, goes or moves between lists. |
| Speaker | [`Speaker.default`][Speaker.default] | the start of each Speaker. Set `id` and `sound`. |
| Launch | [`Launch.default`][Launch.default] | the value of `launch`, or the start of it |
| PanelConfig | [`Ui.default_panel`][Ui.default_panel] | the config of each Panel in the UI |
| Text | [`Ui.label`][Ui.label] | the start of each Text in the UI. `Ui.label(str)` shows the string. |
| Config | [`Config.empty`][Config.empty] | the Config in a test |
| Input | [`Input.empty`][Input.empty] | the Input in a test |
| QueryResults | [`QueryResults.empty`][QueryResults.empty] | the QueryResults in a test |
| An entry of a Manifest | [`ManifestEntry.empty`][ManifestEntry.empty] | the start of each entry of the Manifest that a test gives `loaded` |

[Command]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Command
[Scene]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Scene
[Camera]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Camera
[Draw]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Draw
[Light]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Light
[Node]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Node
[Collider]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Collider
[Speaker]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Speaker
[Emitter]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Emitter
[Query]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Query
[Cursor]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Cursor
[Debug]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Debug
[Debug.off]: https://pixelsprout.dev/projects/rocco/api/platform/Debug/#Debug.off
[Element]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Element
[Scene.empty]: https://pixelsprout.dev/projects/rocco/api/platform/Scene/#Scene.empty
[Environment]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Environment
[Environment.default]: https://pixelsprout.dev/projects/rocco/api/platform/Environment/#Environment.default
[Emitter.default]: https://pixelsprout.dev/projects/rocco/api/platform/Emitter/#Emitter.default
[Draw.default]: https://pixelsprout.dev/projects/rocco/api/platform/Draw/#Draw.default
[Speaker.default]: https://pixelsprout.dev/projects/rocco/api/platform/Speaker/#Speaker.default
[Launch.default]: https://pixelsprout.dev/projects/rocco/api/platform/Launch/#Launch.default
[Ui.default_panel]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.default_panel
[Ui.label]: https://pixelsprout.dev/projects/rocco/api/ui/#Ui.label
[Config.empty]: https://pixelsprout.dev/projects/rocco/api/platform/Config/#Config.empty
[Input.empty]: https://pixelsprout.dev/projects/rocco/api/platform/Input/#Input.empty
[QueryResults.empty]: https://pixelsprout.dev/projects/rocco/api/platform/QueryResults/#QueryResults.empty
[ManifestEntry.empty]: https://pixelsprout.dev/projects/rocco/api/platform/ManifestEntry/#ManifestEntry.empty
[Light.sun]: https://pixelsprout.dev/projects/rocco/api/platform/Light/#Light.sun
[Prefab.node_id]: https://pixelsprout.dev/projects/rocco/api/platform/Prefab/#Prefab.node_id
[Prefab.nodes]: https://pixelsprout.dev/projects/rocco/api/platform/Prefab/#Prefab.nodes
[Prefab.world]: https://pixelsprout.dev/projects/rocco/api/platform/Prefab/#Prefab.world
[Prefab.tagged]: https://pixelsprout.dev/projects/rocco/api/platform/Prefab/#Prefab.tagged
[Prefab.property]: https://pixelsprout.dev/projects/rocco/api/platform/Prefab/#Prefab.property
[Pose.compose]: https://pixelsprout.dev/projects/rocco/api/linalg/Pose/#Pose.compose
[Pose.relative]: https://pixelsprout.dev/projects/rocco/api/linalg/Pose/#Pose.relative
[Camera package]: https://pixelsprout.dev/projects/rocco/api/camera/
[Camera.look_at]: https://pixelsprout.dev/projects/rocco/api/camera/#Camera.look_at
[Camera.follow]: https://pixelsprout.dev/projects/rocco/api/camera/#Camera.follow
