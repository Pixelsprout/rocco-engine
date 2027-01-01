# rocco design

This document says where the line between Roc and Odin goes, and why. It is
the guiding document for the engine. A change that contradicts it needs a
change to this document first.

Roc authors the game. Odin manages the systems beneath the game. The engine is
a Roc platform. The game is a Roc app.

Written 2026-09-22. Verified claims name their evidence. Claims without
evidence are marked as decisions.

## 1. The seam in one table

| Odin manages | Roc manages |
|---|---|
| the window, the clock, the accumulator | the `Model`: the one value that is the game |
| opening the window, sizing the GPU resources and the tables | the window, the step rate, the shadow map size and cascade count and the capacities, once, as `launch` |
| input, and turning it into levels and edges | the rules, as `step` |
| GPU resources, meshes, shaders | the picture, as `view` |
| the asset tables, their ids and each asset's lifetime | which assets load together, as Packs; which mesh a game object uses |
| the audio device, the mixer and their thread | what should be heard, as a Play Command or a Speaker Node in the Scene |
| answering Queries about the Colliders | which shapes touch, as Colliders; which facts it asks for, as Queries; what a Contact means |
| the hit test and the scroll sizes, after the layout | which Panels it tags, and what a hover, a click or a scroll means |
| messages from a Driver, an extension or the Runner, as a port queue; the connection to the Runner and its token | which port is the Link; which ports it Listens on, as Queries; what it Tells, as Commands |
| the Roc heap, the six hooks, hot reload | nothing about memory |
| the vocabulary types: `Config`, `Launch`, `Input`, `QueryResults`, `Scene`, `Command` | the `Model` type, which the host never reads |

Odin produces facts. Roc produces decisions. Both cross the seam as plain
values. Roc never asks the engine a question mid-step. Roc never calls a draw
function.

## 2. The five functions

```roc
# once, before init and before the window opens
launch : Config -> Launch
# once, at startup
init : Config -> { model : Model, commands : List(Command) }
# once per fixed step, at the Launch's step_hz
step : Model, Input, QueryResults, F32 -> { model : Model, commands : List(Command) }
# once per Load, at the top of a later Frame, before its steps
loaded : Model, Str, Manifest -> Model
# once per fixed step, after step
view : Model -> Scene
```

`launch` returns the Launch: the window, the fixed step rate, the shadow map
size, the shadow cascade count and the table capacities. It can also
name a second assets folder and a Store. The host calls it once, with the same
Config that `init` gets, but without the names in that folder and without the
values of the Store. ADR 0073 and ADR 0074 record the Store and `Restart`. The host checks the Launch and sizes its tables from it.
Then the host calls `init`. If a numeric field is zero, or a capacity is
outside its bounds, the host prints the field's name and exits with code 1.
Hot reload does not call `launch` again. ADR 0007 records the decision.

`init` returns Commands so that a game can load its first pack before the
first step. See section "Packs own asset lifetimes".

The host calls `step` then `view` inside the fixed-step loop. The host holds
the current `Scene` and the previous `Scene`. At render time the host
interpolates between them by the accumulator remainder. Roc never sees a
previous `Model` and never sees an alpha.

Between `step` and `view`, the host runs each command in list order, then
frees the list. The list does not stay in the Seam. A command means do this
once, and `view` runs again from the same `Model`. So commands come from
`step`, not from `Scene`. `Quit` asks sokol to quit, and the current frame
finishes. The Commands from `init` run the same way, before the first
`view`. A `Load` calls `loaded` in a later Frame, never before the next
`view`. A `Play` starts
after `view`, once the Listener has moved to the new Camera, because a
device can mix a voice as soon as it starts. Decision.

The host answers the Queries in the previous `Scene` against that `Scene`.
The next `step` gets the QueryResults. The first step gets
empty QueryResults. ADR 0005 records the decision.

A message for a port waits in the host's port queue until the next step
runs. That step gets the messages of each port that a `Listen` Query in the
previous `Scene` names, and the host drops the rest. A `Tell` is a Command
the host does not act on: the Bridge writes it in the `step` reply, and
ADR 0018 records both rules. A `Log` goes to no port: the host writes it to
stderr, and the Bridge also writes it in the `step` reply.

`OpenLink` makes one port the Link, whose far end is the Runner. The host then
also sends each `Tell` and `TellBytes` on that port to the Runner. It polls the
socket once in each Frame and waits for nothing. What the Runner sends reaches the
game only through `Input.links` and the QueryResults, so a Driver can record it and
give it back. ADR 0088 records the rules.

With no `ContactsOf` Query, the host does no contact search. With one or
more, it searches the grid cells under each asking owner. It gives each
Contact that involves an asking owner, once, in id order. The host tests
overlap, not sweep, so the normal and depth describe where the shapes are
now. Decision.

The host walks the grid cells along each Raycast and tests the box and
sphere Colliders in them. It skips the owner's Collider and each excluded
id. It measures the distance in world units along `dir`, up to
`max_distance`. A ray that starts inside a Collider hits it at the origin,
with the normal against `dir`. Equal distances go to the lower id. The host
skips a capsule Collider and logs one line. If two Raycasts share an owner
and a slot, the host logs once and answers the first.

The host tests each Overlap against the box and sphere Colliders in the grid
cells under it. An Overlap box does not turn. The host skips the owner's
Collider and each excluded id. Shapes that only touch at a face do not
overlap. The host gives the hits of one Overlap in id order. The host skips
a capsule Collider and logs one line. If two Overlaps share an owner and a
slot, the host logs once and answers the first. A Raycast and an Overlap can
use the same owner and slot.

The host tests each DrawRay against the Draws of the Scene and needs no
Collider. A sphere around each Draw comes first, then its box, then its
triangles, nearest box first. It hits what the Scene shows, at the Poses of the
current Scene with no interpolation. `engine/draw_ray.odin` holds the search and
`engine/mesh_triangles.odin` the triangles, which a mesh keeps only after a
DrawRay. ADR 0083 records what a skinned Draw, a Scatter, a LOD set and a cut-out
texture do. Decision.

The host answers the other Queries in `engine/collision.odin`. Once per step it
composes each Collider's world Pose down the tree of the current Scene. It
skips that walk when the Scene has no Queries. Then it builds the Shapes and
a uniform grid over them on the ground plane. ADR 0005 records the grid. The
grid finds the pairs whose world boxes overlap. A test for each pair of
shapes then gives the normal and depth. Two boxes get a separating axis test
on 15 axes. Two spheres, and a box and a sphere, get direct tests. When two
Colliders share an id, the first one collides. The host logs each shared id
and each unknown kind once per run, and skips the Collider. A skipped
Collider does not claim its id. Decision.

```
             fixed step, step_hz                       render frame, display rate
  ┌────────────── Odin ───────────────┐      ┌────────────── Odin ────────────────┐
  │ clock, key codes held and pressed │      │ accumulator remainder → alpha      │
  │ mouse delta                       │      │ Scene[n-1], Scene[n]               │
  │ QueryResults from Scene[n-1]      │      │ cursor from Scene[n] → mouse lock  │
  │                                   │      │ ui from Scene[n] → layout, quads   │
  └──────────────┬────────────────────┘      └──────────────┬─────────────────────┘
                 │ Input, QueryResults, dt                  │ pair Draws, Groups by id
                 ▼                                          ▼
   step : Model, Input, QueryResults, F32          lerp local, compose world
                 │ Model (one reference, mutated in place)  model matrix per Draw
                 │ and List(Command)                        mesh id → mesh handle
                 ▼
  ┌────────────── Odin ───────────────┐
  │ run each command in list order;   │
  │ free the list                     │
  └──────────────┬────────────────────┘
                 │ Model
                 ▼
   view : Model -> Scene
                 │ Scene[n]
                 ▼
  ┌────────────── Odin ───────────────┐
  │ keep Scene[n]; drop Scene[n-2]    │
  └───────────────────────────────────┘
```

The Frame render is the host module on the render frame side. Once per
frame it builds the Pairing from the previous `Scene`. Then it walks the tree
of the current `Scene`, interpolates each Group and Draw at the Alpha, and
submits each Draw.

## 3. The vocabulary

The platform header names five types. Nothing in them names a game. The
test: if a field would be meaningless to a different game, the field belongs
in the app.

`platform/Vocabulary.roc` holds every type and its doc comment, and it is the
source of truth. This document does not copy the signatures. The table below
says what each type carries across the seam and what it leaves out on
purpose.

| Type | Carries | Does not carry |
|---|---|---|
| `Config` | a seed; the asset names found on disk, with no ids; the Args; the values of the Store; the time of the start and the offset of the time zone; the folder of the start | how many pickups a round has; an id |
| `Launch` | the window size, title, fullscreen, `high_dpi`, MSAA and vsync; the fixed step rate; the shadow map size; the shadow cascade count; the table capacities; the names of a second assets folder and of the Store | anything that changes after the window opens |
| `Manifest` | each name one `Load` asked for, then each asset and Prefab that its Prefabs reach, once each, with its id or 0, a Sound's length in seconds and an Image's size in pixels; for a Prefab, its nodes in pre-order with their Paths, names, tags, properties, local Poses and kinds; for a heightfield, its grid size, cell, scale, origin and 16-bit values; for a World, its nodes and the column and row of each square with content | a name outside the closure of the `Load`; a nested Prefab's nodes inside its parent's entry; a world Pose; a heightfield's heights in metres |
| `Input` | sokol key codes held (levels) and pressed (edges); mouse delta; one `Gamepad` for each connected pad, at most 4: its slot, the GamepadButton codes held and pressed, the sticks and the triggers after the host's dead zones; the window size in logical pixels; the Pointer: position, inside, buttons, wheel; the text typed since the last step; the text of each paste; the result of each `SavePrefab`, `Copy`, `SaveValue` and `RemoveValue` of the last step; why a `Restart` did not start; the answer to each `CheckFolder`; the result of each `MakeProject`; the answer to each `ChooseFolder`; what happened to the Link; if the person tried to close the window while the Scene held it | the clipboard, unless the person pastes; a movement vector; a jump flag; a pad's brand or button labels; a dead zone setting |
| `QueryResults` | one list for each kind of Query in the last `Scene`. `contacts` holds each overlapping pair that involves an asking owner, once. Each pair has `a < b`, the normal from a to b and the depth. The list is sorted by `(a, b)`. `rays` holds one RayHit for each Raycast that hits, for the nearest Collider, in Query order. `overlaps` holds one OverlapHit for each Collider that an Overlap touches, in Query order and then id order. `draw_rays` holds one RayHit for each DrawRay that hits, for the nearest Draw, in Query order. `ports` holds the messages for each port that a Listen names, in arrival order, and `port_bytes` holds the byte messages of a Link. `ui` holds the tagged Panels under the Pointer and the Scroll sizes, with no Query | what the Contact means; a time of impact; a Contact that no Query asked for |
| `Scene` | a camera eye, target, up and field of view; the 3D tree of Nodes as a list of roots: Groups by a stable Group id, Draws by mesh id with a stable draw id, the Lights, the Colliders that can touch and the Speakers by a stable Speaker id; placed Prefabs by a placement id, with their Changes; the cursor mode; if the game holds a close of the window; a sky id; a clear colour; the UI as a list of root Elements, each a tree; the Queries | an entity kind; a score; a mesh catalogue; quit; a physics body; the window size |
| `List(Command)` | what the host does once after this step: `Quit`, `Restart`, `Load`, `Unload`, `SavePrefab`, `SaveValue`, `RemoveValue`, `CheckFolder`, `ChooseFolder`, `MakeProject`, `Copy`, `Play`, `Burst`; `OpenLink`; `Tell` and `TellBytes`, which a Driver reads, and the Runner on a Link; and `Log`, which goes to stderr and the step reply | anything that should exist every step |

Key codes are sokol's: `SPACE = 32`, `A = 65`, `W = 87`. Games name them with
`pf.Key`, for example `Key.held(input, W)`. `Input` still carries `U16` codes.
The game binds keys to intent. The engine does not. The host filters no key
out of `held` or `pressed`, including the keys it reacts to itself. The host
binds no key to quit. A game returns `Quit` from `step`, for example on
`Escape`. A game with no quit key closes when the player closes the window,
or with Cmd+Q on macOS.

The cursor is a state, so it is a field in `Scene` and not a command. Once
per render frame the host reads `cursor` from the current `Scene`. It locks
or frees the mouse only when the state changes. The debug camera forces
`Locked` and ignores `Scene.cursor`. Decision.

A held close is a state too: `Scene.holds_close`. The host reads it when the
person closes the window. [ADR 0080](adr/0080-a-game-can-hold-a-window-close.md)
gives the rules.

A Collider has the id of the entity it belongs to. An entity with no
Collider touches nothing, so a game opts in per entity. A Collider is a leaf
Node, and its `pos` and `rot` are local to its Group. The render shape is
not the collision shape. `shape` is a tag union. `Box` carries the half
extents, and `rot`, a unit quaternion, turns the box in any direction. Two
boxes are tested on 15 separating axes: three face axes each and nine edge
cross products. `Sphere` carries the radius. `Capsule` carries the radius
and the half height of a segment along its own y, which `rot` turns. The
host does not test capsules yet. Games build Colliders with
`pf.Collider`, for example `Collider.box(id, pos, rot, half)`. The host
switches on every tag, so a new shape breaks the Odin compile until the host
adds a case for it. Decision.

A game puts its Queries in `Scene.queries` and builds them with `pf.Query`,
for example `Query.contacts_of(owner)` or `Query.ray(owner, origin, dir,
max_distance)`. `Query.ray` uses slot 0, and `Query.ray_slot` takes a slot.
`QueryResults.ray(results, owner)` gives the RayHit in slot 0, or `Err(Miss)`.
`QueryResults.ray_slot` takes a slot. `Query.overlap(owner, shape, pos)`
uses slot 0, and `Query.overlap_slot` takes a slot.
`QueryResults.overlaps(results, owner, slot)` gives the ids that Overlap
touched. `Query.draw_ray` and `QueryResults.draw_ray` do the same for a DrawRay.
A game with no Queries gets empty
QueryResults. `QueryResults.empty` gives empty QueryResults for tests.

The host latches input between fixed steps. A key press waits in a pending
set until a step takes it as `pressed`. The mouse delta waits the same way.
So the first step of a frame gets them, and later steps in that frame get an
empty `pressed` and a zero delta. If a frame runs no step, the next step that
runs gets them. `held` is the key state when the step runs. When the
window loses focus, the host releases every held key, because their key-up
events go to the other window. Decision.

Under the Bridge, the real devices reach the step only when the Driver
turns devices on in hello. Then the host merges them with the request.
ADR 0021.

The host polls the gamepads once per frame, before the steps of that frame,
through one Gamepad reader per OS (ADR 0015). Gamepad button presses latch
as key presses do. A button that is down when its pad connects is held,
not pressed. The sticks and the triggers carry the last polled value, after the
dead zones. When the window loses focus, the host releases every held
button and sets the axes to zero. While the Bridge is on, a Bridge pad
replaces the real pad in its slot. Decision.

A tint and a light colour are each an `Rgb`, not a `Vec3`. Roc records are
structural, so the two names keep a position from passing as a colour. Each
channel is linear, like a glTF colour. A tint channel runs from 0 to 1. A
light colour carries intensity, so a channel can exceed 1. The host
multiplies the mesh base colour by the tint and lights the result in linear.
The tint does not multiply the lit result, so a dielectric's highlight
keeps the light's colour. A metal's highlight takes its tinted base colour
through F0. The Main pass draws the 3D view in linear HDR. The Post pass
multiplies it by `Scene.environment.exposure` and applies the tone map that
`Scene.environment.tone_map` names: ACES, AgX or Khronos PBR Neutral. So a
bright channel rolls off towards 1 instead of clipping. Then the Post pass
encodes the result to sRGB and draws the UI over it, so the Environment
never changes a UI colour. Decision, ADR 0026.

Bloom runs between the Main pass and the Post pass, when
`Scene.environment.bloom.strength` is above 0. The first mip has half the
window's logical size, so the halo reaches as far at any display scale. At
2x it is a quarter of the physical size. A prefilter reads the resolved HDR
image with 13 taps, each the mean of the HDR texels under one mip texel. So
a small bright pixel does not flicker or vanish at 2x. It keeps the light
above `threshold` with a soft `knee` and draws the first mip. 13-tap
downsamples (Jimenez 2014) make up to 6 mips, and stop before a mip side
under 8 px. Tent upsamples then add each mip into the one above it. The
Post pass computes `(hdr + strength * bloom) * exposure`, then the tone
map. The threshold reads the colour before the exposure, so the exposure
does not change which surfaces bloom. A window resize remakes the mips with
the other target images. A change of display scale alone remakes only the
mips whose size changes. A `strength` of 0 runs no bloom pass. Decision,
Milestone 37.

A glow is an `Rgb` that carries intensity, like a light colour. The shader
adds the mesh emissive and the Draw glow after the lights and before the
tone map. Emissive lights no other surface. Decision.

The seed is the start value for any randomness in the game. Roc has no random
effect, so a game keeps a generator state in its `Model` and advances it in
`step`. The same seed and the same `(Input, dt)` log give the same run. The
host reads the seed from `ROCCO_SEED`. The default is 0. Decision.

### The camera is a description

The game decides the camera. `Scene.camera` says where the eye is, what it
looks at, which way is up and the vertical field of view. The host
interpolates `eye`, `target` and `up` like a draw. If `up` is zero or lies
along the view, the host uses +y and logs once. See
`docs/adr/0001-transforms-cross-the-seam.md`. Pure helpers such as `look_at`,
`follow` and `project` live in the camera package in `packages/camera/`.
`project` gives the window pixel of a world point, so a game can place UI over
it. The package does not depend on the platform: Roc records are structural,
so its `View` record fits `Scene.camera`. Decision.

`ROCCO_DEBUG_CAMERA=1` gives the host a fly camera for debugging. The host
then ignores `Scene.camera`, and the game still gets all input.

### Lights are data

The game decides the Lights in its Scene. A Light is a leaf Node:
`Light(light)`, where `light` is `Ambient`, `Directional` or `Point`. Games
build them with `pf.Light`, for example `Light.point(pos, color, range)`.
The host has no light of its own, so a Scene with no Light draws black.
Decision.

A Directional `dir` is the way the light travels. The host negates and
normalises it. A Point light falls off as
`clamp(1 - (d/range)^2, 0, 1)^2 / max(d^2, 0.01^2)`. The window takes it to
zero at `range`, and the inverse square stops growing inside 1 cm.

Light colours are physical, as in glTF and Filament. A directional colour is
illuminance and a point colour is intensity, and the BRDF carries the `1/pi`.
A white matte surface facing a directional light of colour `c` shows about
`c / pi`, so a light of `pi` lights it to 1. Decision.

### Shadows

Only the Sun casts a shadow. The Sun is the first Directional, in Node
order, that sets `shadow`, which `pf.Light.sun` does. A second Directional
that sets `shadow` still lights but casts no shadow, and the host logs it
once. Decision.

The host draws the Sun's shadow maps before the main pass, one per cascade.
`Launch.shadow_cascades` sets the count, from 1 to 4, and the default is 1.

The host takes `Scene.shadow` from the current Scene, with no interpolation.
It replaces an invalid field with its `Shadow.default` value and logs once
per field. No field changes the map size or the cascade count.

With one cascade and a `Scene.shadow.distance` of 0, the default, the host
draws one map over the box of every Draw at its interpolated pose. The host snaps that box outward to whole units, so the
map changes size in steps. A skinned mesh's box is padded at load by 25% of
its largest side, so the view also covers its posed limbs.

Otherwise, the host splits the camera's view from the near plane to
`Scene.shadow.distance`. A distance of 0 with two to four cascades means 150
metres. The split is the practical scheme: a mix of the log and the linear
split, weighted by `Scene.shadow.distribution`, 0.5 by default. The camera
has no far plane, and a far end fitted to the Draws would move the splits
as the camera moves, so the game sets the distance. Decision.

The host fits each cascade to a sphere around its slice of the view. The
radius depends only on the depths, the field of view and the aspect, so the
texel size stays fixed while the camera turns or moves. The centre snaps to
whole texels in the Sun's view, so the shadow does not shimmer. The map is
two texels wider than the sphere on each side, so the snap and the filter
stay inside it. The depth range reaches every caster over the cascade's
square, so a caster toward the Sun still casts. A Draw outside the square
gets no submit in that cascade.

Each cascade is one layer of the shadow texture array, at the Launch
`shadow_map` size, and adds one shadow uniform block per Draw. The Draw
limit assumes 4 cascades for every game.

The shader picks a cascade by the depth along the view. It blends into the
next cascade over the last `Scene.shadow.blend` of each cascade, 10% by
default, and the last cascade fades to no shadow. It samples both cascades every time, because D3D needs uniform
control flow around the comparison sample. Past the shadow distance,
nothing casts a shadow.

The shadow darkens only the Sun's own light. Unlit meshes cast a shadow but
do not receive one, and the sky does neither.

The shader moves each sample point `Scene.shadow.normal_bias` along its
normal, and the shadow pipeline adds a slope-scaled depth bias.
`Scene.shadow.depth_bias` offsets the comparison depth. `Scene.shadow.filter`
softens each edge through the hardware comparison sampler: `Hard` takes one
sample, `Pcf3`, the default, takes 3 x 3, and `Pcf5` takes 5 x 5. The Launch
sets the map size, 2048 by default.

Each mesh has a glTF metallic-roughness material. The BRDF is the glTF 2.0
Appendix B model with Filament's terms: GGX distribution with
`alpha = roughness^2`, height-correlated Smith visibility, Schlick Fresnel
with `F0 = mix(0.04, base, metallic)`, and Lambert diffuse
`(1 - F) * (1 - metallic) * base / pi`. Roughness clamps to at least 0.045.
The ambient light adds `ambient * ((1 - metallic) * base + EnvBRDFApprox)`,
after Karis (2014), so metal keeps its colour in shade. There are no shadows
and no environment map. A mesh's glTF emissive, and the glow of each Draw,
add after the lights and before the tone map. A mesh with
`KHR_materials_unlit` skips the lights and draws its base colour plus the
emissive. The tone map still applies to it.

A material's `normalTexture` bends the normal for every light, through the
tangent frame of each vertex, with the glTF handedness. A part with no
normal map binds a flat 1 x 1 normal image, so the shader has no branch. The
Sun's shadow lookup keeps the vertex normal. The red of `occlusionTexture`
multiplies the ambient line, diffuse and specular, by `mix(1, ao,
strength)`; direct light does not change. The loader reads `TANGENT`. A
normal-mapped primitive with no `TANGENT` gets Lengyel tangents and the note
`Generated_Tangents`. ADR 0025 records the tangent decision.

The host takes the first ambient, in the depth-first, pre-order walk of the
tree. The host accepts four Directionals and 1024 Points, in Scene order. The Sun
always keeps the first Directional slot. Each Frame the host builds a
cluster grid over the camera view and lists the Points that reach each
cluster, so a fragment shades only with the Points of its own cluster. A
full cluster keeps its nearest 64 Points. The host drops a second ambient,
a Directional with a zero `dir` and a Point with a range <= 0. It logs each
reason and each limit once per run. ADR 0033 records the decision.

The host gathers the current `Scene`'s lights once per frame. Lights have
no id, and a Light's own Pose does not interpolate. A Light in a Group
follows the Group's interpolated Pose: the Group moves a Point and turns a
Directional `dir`, and does not change an Ambient. A Light that moves inside
its Group jumps once per fixed step.

### The UI is a Description

The game decides the UI in its Scene. `Scene.ui` is a list of root
Elements, and each Element is a tree:
`Element := [Panel(PanelConfig, List(Element)), Text(Text)]`. A `Panel` holds its
children in its own list. A `Text` is a leaf. `Element` is nominal, because
only a nominal recursive union crosses the host boundary. The tree crosses
the seam as it is, with no flattening. An Element has no id. Its place in
the tree is its identity. Games write the tags directly, for example
`Panel(config, [Text(text)])`. The UI package in `packages/ui/` gives the
defaults, `default_panel` and `label`, and small helpers, such as
`float_at` and `panel`. Its widget modules, such as
`Button`, `Focus`, `MenuBar` and `TreeView`, keep widget state in the Model, read
the pointer and `QueryResults.ui` through open records, and return a
`Ui.Node`. A package cannot name the nominal Element, so the game turns a
Node into an Element with `Node.build`. The widgets are not Vocabulary, and
the engine has no widget and no focus. A game with no UI returns `ui: []`,
which allocates nothing. Decision.
`docs/adr/0014-the-scene-crosses-the-seam-as-a-tree.md` records the tree.
`docs/adr/0004-ui-layout-runs-in-the-host.md` records the layout options.

A Panel carries Clay's layout fields and Clay's defaults in its config. The
config's type is `PanelConfig`. The tag names are short forms of Clay's,
such as `Row` for `LEFT_TO_RIGHT`:

| Field | Values | Default |
|---|---|---|
| `id` | the Hit id; 0 is not tagged | 0 |
| `width`, `height` | `Fit({ min, max })`, `Grow({ min, max })`, `Fixed(F32)`, `Percent(F32)` from 0 to 1 | `Fit` with no limit |
| `pad` | `{ left, right, top, bottom }` | 0 on each side |
| `gap` | the space between children | 0 |
| `direction` | `Row` or `Col` | `Row` |
| `child_align` | `{ x, y }`, each `Start`, `Center` or `End` | `Start`, `Start` |
| `background` | an `Rgba` | alpha 0, so nothing draws |
| `radius` | one corner radius for all four corners | 0 |
| `border` | `{ width, color }`, a line inside the edges | width 0, so nothing draws |
| `overflow` | `Visible`, `Clip`, or `Scroll({ x, y })` | `Visible` |
| `floating` | `NoFloat`, or `Float({ to, attach, on, offset })` | `NoFloat` |
| `image` | `NoImage`, `Show(Image, [Stretch, Fit])`, or `SmallScene(U64)` | `NoImage` |

An empty config means the same in Roc and in Clay, except that the glue
orders tags by name, so an Odin literal must set `overflow` and `to`. A
floating Panel puts its `attach` point, one of the nine `AttachPoint`s, on
the `on` point of the window (`to: Window`, Clay's root) or of its parent
Panel (`to: Parent`), then moves by `offset`. So a `RightBottom` Panel on
`RightBottom` of the window puts its own bottom-right corner on the
window's. It ignores its parent's layout. A root Panel with `to: Parent`
floats on the window.

`Clip` and `Scroll` set Clay's clip config. `Scroll` also gives the offset
from the Scene as Clay's child offset. The game owns the offset; the host
never feeds Clay a wheel or a drag. The UI pass applies Clay's scissor
commands as one clip rect per run of quads.

A `Show` Panel sets Clay's image config to the Panel's config and gives
Clay the tint as its background colour. Clay then emits the Image command
before a Rectangle in the tint. The host draws the Panel's real background
at the Image command, then the Image, and drops that Rectangle, so the
background draws under the Image and the children over it. `Stretch` fills
the Panel rect. `Fit` scales the region to fit inside it, keeps its shape
and centres it. The Image quad keeps the Panel rect for the corner radius,
so the box SDF rounds a `Fit` Image at the Panel's corners. An id that
finds no Image draws an 8 by 8 magenta and black checker, and the Image
table logs each such id once. A `Px` region is cut to the Image's edges.
Decision, Milestone 34.

A Text carries the string, a size, an `Rgba` colour and a wrap mode,
`Words` or `None`. `Words` is Clay's default. Clay takes a whole font size,
so the host rounds the size after the DPI scale. The font is the host's one
baked font, so the Text names no font.

`Rgba` is a colour with alpha. Each channel is linear, from 0 to 1, and
alpha is not premultiplied. A Tint stays `Rgb`. Decision.

Sizes are logical pixels. Two layout results flow back to the game, in
`QueryResults.ui`: the tagged Panels under the Pointer, innermost first, and
the view and content sizes of the tagged Scroll Panels. The host hit tests
the pointer of the last step after the Frame's layout, so `over` lags by one
step. A floating Panel blocks the pointer when it, or any Panel inside it, has
a Hit id. `docs/adr/0004-ui-layout-runs-in-the-host.md` records the
decision. The host multiplies each size by `sapp.dpi_scale()`. `sapp.dpi_scale()` is 2 on
a Retina Mac with `high_dpi` on. It is 1 with `high_dpi` off. Headless lays
out at dpi 1. Decision.

The game learns the window size from `Input.window`, in logical pixels:
`sapp.width()` and `sapp.height()` over `sapp.dpi_scale()`, read once per
frame. Every step of a frame gets the same size. Headless gives the Launch
width and height. A game that projects a world point into the window, such
as a label over a character, uses it. See ADR 0004. Decision.

The host runs C Clay through its Odin bindings. Clay is a git submodule
pinned to a commit. The `inputs` step copies its prebuilt lib per target,
like sokol's. The Clay arena comes from the permanent arena at init, sized
by `MinMemorySize()` with a cap of 32,768 elements and 65,536 measured
words. Clay's default of 8,192 elements is below the largest N of the UI
bench game. The host allocates nothing per frame for the UI.

Once per frame, the host lays out the current Scene's UI against
`sapp.width()` and `sapp.height()`. One recursive procedure walks the tree
in pre-order. A `Panel` opens and configures a Clay element, walks its
children, then closes the element. A `Text` adds text. A tree cannot be
unbalanced, so the host has no open or close to repair. The UI does not
interpolate. It changes once per fixed step. Text strings
point into the current Scene, which lives for the frame, so the host copies
no string. Decision.

The host measures text with its baked fonts, in a plain procedure that
Clay calls back. Clay's font id is the tag of the Text's `font`. One SDF
atlas holds ASCII 32 to 126 of three OFL fonts: Atkinson Hyperlegible
Regular, the default, JetBrains Mono Medium and Space Grotesk Medium. One
atlas keeps text in two fonts in one draw. The bake scales each font so that
its ascent and descent fill the bake size, so a `size` is a line height in
every font. Space Grotesk and JetBrains Mono each have one weight. At 11 to
13 CSS pixels, their Medium in the SDF shader looks like the Regular of a
browser on macOS. A Font step in `scripts/build.roc` runs an Odin bake tool that uses `vendor:stb/truetype`.
The tool writes `engine/font_baked.odin`, which is committed. If the tool
cannot run, the committed file stays, as for `engine/shader_basic.odin`.
The `font-table` step copies each font's advances and the kern pairs into
`packages/ui/Font.roc`, so Roc measures with the same numbers. `Ui.wrap`
copies Clay's `Words` rule. An Odin test and `packages/ui/TextCorpus.roc`
check both sides against one corpus.

The host draws Clay's render commands inside the Main pass, after the sky.
The UI pipeline has no depth test and no depth write. It blends by alpha
and uses sample count 4. Every rectangle and glyph goes into one dynamic
vertex buffer per frame, sized at init for 16384 quads. Rectangles, borders,
glyphs and Images share one program. The font atlas binds in the first texture
slot for the whole UI, and an Image binds in the second, with the Linear or
Nearest sampler of its `filter`. Each quad carries its kind and, for an
Image, its id and filter. The UI makes one draw for each run of quads with
one scissor rect and one Image. The other quads bind no Image, so they
join any run. A UI with no clip and one Image, or none, is one draw
call. Each scissor change, and each change of Image or filter, adds one
draw. A `ui` program in `engine/shaders/basic.glsl` draws rounded
rectangles and their borders, SDF glyphs and Images with `smoothstep`. An Image texel is
sRGB, so the sample is linear, and the tint multiplies it. The glyph edge is `0.7071`
times the length of the screen-space gradient of the distance, so it covers
about one pixel. `ui_push_text` rounds each line origin to whole physical
pixels and keeps the advances fractional, so a glyph at the bake size meets
the atlas texel grid. UI colours skip the tone map and go through the sRGB encode,
like the sky, so the UI draws at its authored colour. The Frame render owns
the UI draw. It submits the quads through a submit procedure, like the
meshes, so a test can record them without sokol.

The host logs each of these errors once and keeps drawing:

- a character outside ASCII 32 to 126: the host draws `?`.
- more quads than the vertex buffer holds: the host drops the rest.
- an empty `Px` region: the host draws no Image for that Panel.

A Clay error, such as a `Percent` over 1, logs once per kind, and the host
draws what fits. The UI draws in every case. A bug is visible, not fatal.
Decision.

### The environment is Scene data

The look goes in `Scene`, like the Lights. `Config` cannot carry it,
because `Config` goes from the host to the game. A start-up `Command` locks
the choice for the whole game, but a Theme can change the look per level.

The sky, the clear colour, the tone map, the exposure, the fog and the
bloom go in one `Scene` record, `Scene.environment`. Then `Scene` does not
gain one field for each effect, and a game builds the record once per
Theme. The host passes the tone map as a number in the Post pass's
uniforms, and the tone map shader branches on it. Decision, ADR 0026,
built in Milestone 37.

### Packs own asset lifetimes

A Pack is a named set of assets that load and unload together. The game
names the assets of each pack in Roc. "Level" is a game word. The engine
has no level. `docs/adr/0003-packs-own-asset-lifetimes.md` records the
options. Decision, built in Milestone 12.

The game sends `Load({ pack, assets })` from `init` or `step`. The host
keeps it as pending. At the top of a later Frame, before the fixed steps,
the upload pass loads each named asset that is not loaded yet. Then it
calls `loaded` with the pack name and the Manifest. The earliest is the
next Frame, so the `view` of the step that sent the `Load` never has its
ids. This holds in every run mode, Headless included, and for a `Load`
from `init`: the first `view` draws without its assets. `loaded` calls
fire in Load order. `loaded` is the only promise that ids exist. ADR 0054
records the contract.

A Lockstep run waits at the upload pass for every pending `Load`, so each
`loaded` fires before the first step after its `Load`'s step. A Bridge
Frame that runs no step runs no upload pass. The Bridge `step` reply lists
the packs whose `loaded` fired in its steps, in order.

The Manifest holds every name the `Load` asked for, in the order asked.
Then it holds each asset and Prefab that a Prefab of the `Load` names,
once each: the closure of the `Load` (ADR 0044). The host lists a
Prefab's names in node order, and the names of a nested Prefab follow
the nested Prefab's own name. The pack
holds every asset of the closure. A name not on disk, or a file that
fails to load, gets id 0 and one log line.
`Config.assets` lists the names on disk, with no ids, so a game can check
its names in `init`.

The upload pass splits each `Load` into jobs (ADR 0053). A read job reads
and parses one asset. The read job of a mesh, Image or sky gives each
texture with a key from its PNG bytes, before any decode. The pass looks up each key in the
texture cache and queues one decode job per miss, so two `Load`s that need
one key decode it once. A Prefab joins its names to the `Load` when it
arrives, so the closure loads over several Frames. Sounds still load
whole when the `Load` completes.

The pass then uploads units, from the oldest `Load` first. One unit is one
image with its mip chain, or one buffer. A Pack Image has two images and a
sky four, and a mesh has three buffers. A mesh goes into its table with its
last buffer. Any other asset goes into its table as one more unit, once its
images are in the texture cache. With 0 workers, the pass runs the jobs
itself, one whole job at a time. In real time the
pass stops after 4 ms, but it runs at least one job and one unit in each
Frame. So a heavy job still makes one long Frame. Lockstep and Headless
have no budget: the pass runs until every pending `Load` is complete. A
release village run with 0 workers spreads its Loads over about 170
Frames, with no Frame 1 freeze
([evidence](evidence/load-jobs-village-2026-12-14.md)). With workers, no
decode runs on the main thread, and no Frame of the run is over 33 ms
([evidence](evidence/load-workers-village-2026-12-14.md)).

An asset fails in its job, but the `Load`'s Manifest logs it, with the
line a synchronous `Load` gave. The upload pass has its own Span,
`upload`, and the Spans CSV records the most job bytes that waited for
an upload during the pass. Each job result carries its Span ticks, so the
CSV also records how long the jobs ran whose results the pass took, apart
from the Frame's own time.

A Pack is loading from its `Load` until its `loaded` or its `Unload`. A
game tracks the Packs it has requested and sends each `Load` once. An
`Unload` of a loading Pack cancels its `Load`, and `loaded` never fires
for it. The host frees the results of its jobs and releases each asset it
uploaded. A decode belongs to its texture key, so another loading Pack
that needs the key still gets it. A later `Load` of the same name starts
again.

The game sends `Unload(pack)` when it is done with a pack. Packs are
independent. Any number can be loaded at once, and each unloads by name in
any order. An asset named by two loaded packs loads once and keeps one id.
Each asset counts the packs that hold it and unloads when the count is zero.
A pack keeps only its name, the names its `Load` asked for and its asset list.

A `SavePrefab` changes, adds, deletes and moves nodes in a Prefab file. The host
puts the new Prefab in the slot of the old one, so its id stays, and loads
each pack that holds it again. See ADRs 0067 and 0081.

A swap is `Load(new)`, then `loaded`, then `Unload(old)` from a later step.
The new ids exist before the old ones go, so no frame draws a stale id.

These Commands do nothing and log once per pack name:

- a `Load` for a pack that is loaded,
- a `Load` for a pack that is loading,
- an `Unload` for a pack that is not loaded or loading.

The primitives load at startup, before `init`. They belong to no pack and
never unload, so a game can draw them before any `Load`. Their ids are
fixed. The fallback is id 0, the id a failed name gets, so a missing mesh
draws as the fallback. `engine/mesh.odin` lists the others. Each is its
slot at generation 0. No primitive slot goes on a free list, so the ids never
change.

GPU resources belong to the asset. Vertex and image data are scratch until
the upload, and no arena holds an asset, because packs unload in any order.
The mesh table owns each mesh's name and data on the heap and frees the
vertex data after the upload. The engine has no level arena.

### Assets are organised by type

Files sit on disk by type, not by pack, so one file serves many packs:

- A mesh is a `.glb` file in `assets/meshes/`. Its name is `mesh/<stem>`,
  such as `mesh/sprout`.
- A sky is a directory in `assets/sky/` that holds six PNGs named `px`,
  `nx`, `py`, `ny`, `pz` and `nz`. Its name is `sky/<dir>`. Face `px`
  holds the directions nearest +x, with its top row towards +y and its left
  column towards +z; `engine/sky.odin` states the layout. The host draws
  `Scene.environment.sky` as a cube around the camera at the far plane,
  after every mesh, with no lights. The tone map applies to it. Where no
  mesh and no sky draws, the window shows `Scene.environment.clear`.
- A Sound is a `.wav` or `.ogg` file in `assets/sound/`. Its name is
  `sound/<stem>`. The host decodes it fully at load. If two files share a
  stem, the first in sorted order loads and the host logs once. Sound 0
  plays nothing. Decision, Milestone 20.
- An Image is a `.png` file in `assets/images/`. Its name is
  `image/<stem>`. The host decodes it to RGBA8, bleeds the edge colours into
  each fully transparent pixel, and uploads it as sRGB with no mipmaps. Its
  Manifest entry carries its size in pixels. No Image has id 0. Id 0, or a
  stale id, draws a magenta and black checker and logs once for each id. A
  game shows `NoImage` until `loaded` gives the id, as Kula and Agent Town
  do. ADR 0024 records the decision, Milestone 34.
- A Prefab is a `.json` file in `assets/prefabs/`. Its name is
  `prefab/<stem>`. The host parses it at load and keeps its nodes on the
  heap while a pack holds it. Its Manifest entry carries the nodes. The
  Prefab table has no capacity and grows with the Prefab count. ADR 0043
  and ADR 0044 record the decision, Milestone 47.
- A heightfield is a grey `.png` file in `assets/heightfields/` with a
  JSON sidecar of the same stem, which holds `cell`, `scale` and `origin`.
  Its name is `heightfield/<stem>`. The host decodes it to 16-bit values
  at load and keeps them on the CPU while a pack holds it. It has no GPU
  copy. Its Manifest entry carries the grid, and `Heightfield.grid` in Roc
  turns it into the record that `Ground.heights` takes, with each height
  `origin.y + value * scale`. The heightfield table has no capacity. ADR
  0051 records the decision, Milestone 47.
- A World is a Prefab with a top-level `"chunks": { "size": <metres> }`
  field, when a `Load` names it directly. The host groups its nodes into
  squares by the origin of each node and loads none of its assets. Its
  Manifest entry carries the tree and the grid of squares with content. A
  Chunk is the name `chunk/<world>/<column>_<row>`: its `Load` loads the
  assets of that square's nodes, and its Manifest lists them after the
  Chunk. The host draws a World node only while a loaded Pack holds its
  Chunk. A Chunk of an empty square or of a World that is not loaded gets
  id 0 and one log line. ADR 0052 records the decision.
- A World can name one heightfield in `chunks.heightfield`. The World holds
  it on the CPU and cuts it into one Heightfield tile per square that it
  covers whole, with shared edge samples. A Chunk's Manifest entry carries
  its tile as `Heightfield`, and the World's grid marks the squares with a
  tile. If the size is not a whole number of cells or the origin is off a
  square corner, the host logs once and the World's Manifest lists the
  whole grid. ADR 0052 and ADR 0055 record the decision.

Each asset table uses the slot-and-generation id of the mesh table and
reuses freed slots through a free list. The mesh table has 64 slots. The
sky table has 16 slots, and sky 0 means no sky. Decision, built in
Milestone 12. The Sound table has 64 slots, and Sound 0 means no Sound. It
holds each Sound as f32 samples at the rate the engine mixes at, with the
channels of its file. Built in Milestone 20. The Image table has 256
slots, and slot 0 holds no Image, so Image 0 draws the checker. Built in
Milestone 34.

### Meshes are ids

The engine assigns a `U32` to each mesh it loads and hands the ids to the
game. The game keeps the ids it needs in its `Model`. A name the engine did
not load resolves to id 0. The engine draws id 0 as the fallback mesh. A
typo is visible, not fatal.

A closed tag union of mesh names is not allowed in `Scene`. It would rebuild
`libhost.a` for every new asset.

Games treat mesh ids as opaque. A game never hard-codes an id and never does
maths on one. It gets each id from the Manifest in `loaded`. The
primitive ids are the one exception: `Mesh.primitive` returns them.

The low 16 bits of a mesh id are the slot in the mesh table. The high 16
bits are the slot's generation. Unloading a mesh empties its slot and adds
1 to its generation. An id kept from an unloaded pack then resolves to the
fallback and is logged once, instead of drawing the mesh that took its
slot. A mesh unloads when the last pack that holds it unloads, and its slot
goes on the free list. The next mesh takes a freed slot before a new one.
The first generation is
0, so before any unload an id is its slot. The primitives never unload. The
generation wraps after 65536 unloads of one slot, and then a very old id can
match again. Decision.

Assets are `.glb` files in `assets/meshes/`, in the directory of the
program path (`argv[0]`). `roc run` sets `argv[0]` to the game's `main.roc`,
and a built game has its binary in the game directory, so both find the
game's assets from any working directory. `ROCCO_ASSETS` replaces the
`assets` path. `Launch.assets` can add a second folder, which the host lists
after `launch` (ADR 0069). At startup the engine lists the files directly in
`assets/meshes/` and loads none of them. `Config.assets` holds each name,
such as `mesh/sprout`, in sorted order. Names are case-sensitive. A `Load` reads
each named file that is not loaded yet. Ids follow the order of the Loads,
so the same Loads give the same ids. A primitive is named
`primitive/<shape>`, such as `primitive/cube`, and `engine/mesh.odin` lists
them. A loaded mesh has the `mesh/` prefix, so a file never takes the name of a
primitive. A name with no known prefix is not a mesh: it gets id 0 and one
log line. A name that is not on disk, or a file that does
not load, gets id 0 in the Manifest and one log line per run.

A skinned mesh draws through its own pipeline and its own shadow
pipeline, with a 56-byte vertex that adds four Joint indices and four
weights. Once per frame, the host samples each skinned Draw's `pose` into
a skin block of 64 Joint matrices, which both passes apply. The vertex
shader moves each vertex and its normal by the weighted Joint matrices. The
uniform buffer holds skin blocks for at most 256 skinned Draws per frame.
Past that, the host drops the rest and logs once. ADR 0016 records the
decision.

The primitives have type-safe tags in the mesh package:
`Mesh.primitive(Cube)` returns the fixed id and takes no `Config`.
`Mesh.resolve(manifest, "mesh/name")` resolves a loaded name to its mesh id. It
returns 0 on a miss and prints nothing. The tags live in the package
only. The vocabulary still carries only a `U32`. A host test and a `roc
test` in `packages/mesh` pin the same four primitive ids. Decision.

A refcounted type (`Str`) enters the vocabulary in four places: the asset
names in `Config`, the Manifest, the pack names in `Load` and `Unload`, and
the strings of Text Elements. The names cross once per `init` or per pack.
Text strings cross once per fixed step, inside the `Scene`. The host reads
them in place and copies none.

### A scale acts along its own axes

`scale` acts along the axes of `scale_rot`, in the mesh's space. `rot` then
turns the result. The model matrix is `T · R · F · S · F⁻¹`, where `F` is
`scale_rot`. With `scale_rot` at `Quat.identity`, this is `T · R · S`. A
squash that must stay along a world axis while `rot` spins sets `scale_rot`
to `conjugate(rot) · F_world`. The host lights normals with the inverse
transpose of the model matrix, so a non-uniform scale keeps them correct. A
zero scale factor gives a zero normal along that axis. Decision.
`docs/adr/0001-transforms-cross-the-seam.md` records the options.

### The 3D Scene is a tree

`Scene.nodes` holds the root Nodes. A Group carries a Group id and a Pose,
and its children's Poses are local to it. A Group has no scale, and a
Draw's scale acts on that Draw only. A game with no Groups writes a flat
list of leaves. The tree is still a Description: the host keeps no Node
from one `Scene` to build the next. The Frame render, the Pairing and the
Queries each loop over the root Nodes. A root Draw or Collider skips the
walk, because its Pose is already a world Pose. One recursive procedure,
`tree_walk` in `engine/scene_tree.odin`, walks each other root Node. Queries, Contacts, RayHits and
OverlapHits stay in world space. `Pose.compose` and `Pose.relative` in
`packages/linalg` give a game the host's rule. ADR 0014 records the
decision.

The host interpolates in local space, then composes. If a Node's parent
Group id is the same in both `Scene`s, the host lerps and slerps its local
Pose. If the parent changed, it interpolates between the two world Poses.
So a child of a turning Group follows an arc, not a chord.

A Group pairs only with a Group, by its Group id. Group ids and draw ids
are apart, so an entity's Group and its Draw can both carry the entity id.
If the previous `Scene` has two Groups with one id, the first pairs, and the
host logs the first duplicate once per run. Both Groups still draw their
children. `Launch.capacity.groups` sizes the Group map, so the Frame render
does not allocate. Past it, the first Groups pair and the host logs once.
A Draw whose parent changed, and whose previous parent Group did not pair,
does not pair. It draws at its current Pose.

### Prefabs expand in the host

A Prefab is a tree of nodes in a JSON Pack asset (ADR 0043). A game places
it with one `Prefab` Node: a placement id, the Prefab's id from the
Manifest, a Pose, a scale and a list of Changes. A level that is mostly
still then costs one Node per placed Prefab at the seam, not one per part.

The Seam expands each placed Prefab once per step, after `view` and before
the Queries. Each becomes a Group with the id `Prefab.node_id(placed, [])`
and the placed `pos` and `rot`. The Group's children are the Prefab's
Draws, Lights, Colliders and Speakers, flattened, with Poses relative to
the Group. The Prefab's own Groups and Markers compose Poses and emit no
Node. The Frame render, the Pairing, the Queries, the Speakers and the
particles read the expanded list, so the walkers of the tree do not
change. The `Scene` that the game returned stays as it is for the Bridge.

An expanded Draw, Collider or Speaker has the id
`Prefab.node_id(placed, path)`: SplitMix64 folded over the placed id and
each Path id, then bit 63 set. `Prefab.node_id` in Roc and
`prefab_node_id` in Odin share test vectors. `Id.fresh` never sets bit 63,
so a game's own ids and the expanded ids are apart.

For a parent Pose `P` and a child `c`, the host and `Prefab.world` compose
with one rule:

```
pos   = P.pos + rotate(P.rot, P.scale * c.pos)
rot   = P.rot * c.rot
scale = c.scale * (|P.scale * rotate(c.rot, x)|, |P.scale * rotate(c.rot, y)|, |P.scale * rotate(c.rot, z)|)
```

The scale is exact when `c.rot` maps axes onto axes. Otherwise the box
stays turned. A Sphere radius takes the largest scale factor. A Capsule
radius takes the larger of the x and z factors, and its half height takes
the y factor. A Point Light's `range` and a Speaker's `range` do not scale.

A Change alters one node for one step. `Hide(path)` drops the node and its
subtree. `Replace(path, node)` puts `node` where the subtree began. A
replacement's Pose is in the placed Prefab's space, and the placed scale
applies to it. A replacement Draw, Collider or Speaker with id 0 takes the
hash id. A path that the Prefab does not hold logs once.

The host keeps an expansion cache keyed on the placed id, the Prefab id
with its generation, the scale and a revision. The revision changes when a
Pack loads or unloads and when a save replaces a Prefab, so an entry never
keeps an id from before. The cache is derived from the asset
and the placement, not from a Scene, so the host still builds no Scene
from the last one. With no Changes, the Group's children are the cached
list. With Changes, the host copies the cached leaves into reused
buffers. An entry that no step used for two steps goes. The `prefab_expand`
Span measures the pass.

A stale or unknown Prefab id draws nothing and logs once per id. A placed
id of 0 logs once and still expands. A Prefab cycle expands to its first
repeat and logs once, from the load or the expansion. Asset names in the
Prefab resolve when the host builds a cache entry. A missing name gives
id 0, which the load logged.

`loaded` gets each Prefab of the closure as a flat pre-order list with
Paths. A nested Prefab stays one node there. `Prefab.world` composes the
nested Prefabs in Roc, with the rule above, so a game can find a Marker's
world Pose or the Pose of a `Replace`. The engine never runs Roc for a
node.

`bench/prefabs` draws N still cubes in three ways: N root Draws built in
`view`, the same Draws built once in `loaded` and returned by `view`, and
one Prefab that expands into N Draws. At N = 20,000 on an Apple M5, over
two rounds of 3 processes, the median Frame takes 5.5 to 5.8 ms with the
Prefab, 7.8 to 7.9 ms with Draws built in `view` and 5.3 to 5.6 ms with
the Draws built once. The expanded Draws sit under a Group, so the
interpolation walks them, where root Draws skip the walk.

### Draws carry a stable id

The host pairs draws across two `Scene`s by `id` and interpolates position,
scale, rot and scale_rot between them, in the space of their Group. A draw
whose id has no partner in the previous `Scene` is drawn where it is.
Entities use their entity id. Fixed scenery uses ids the entities never
reach.

The host also blends a draw's `pose`. A `time` blends when its `clip` is
the same in both `Scene`s and the time did not go back, as it does at a
loop's wrap. `fade_time` blends by the rule of `time` with `fade_clip`.
`fade` blends only when both `clip` and `fade_clip` are the same.
Otherwise the pose takes the current values.

Draw ids must be unique in a `Scene`, across all Groups. The Frame render
pairs each current draw with the previous `Scene`. If the previous `Scene`
has two draws with one id, the first one pairs, and the Frame render logs
the id once per run. If the current `Scene` has two draws with one id, each
one draws and interpolates from the same previous draw. The log then comes
at the next frame, if that `Scene` is the previous one when the frame
renders. The Pairing is built once per frame, so a `Scene` that is previous
only between two steps inside one frame is never checked. A duplicate that
persists is still logged.

## 4. The platform does not know the game

The platform header binds `Model` with a for-clause:

```roc
platform ""
    requires {} {
        [Model: model] for init : Vocabulary.Config -> { model : model, commands : List(Vocabulary.Command) },
        launch : Vocabulary.Config -> Vocabulary.Launch,
        step : Model, Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Model, commands : List(Vocabulary.Command) },
        loaded : Model, Str, Vocabulary.Manifest -> Model,
        view : Model -> Vocabulary.Scene,
    }
    exposes [Collider, Config, Debug, Draw, Emitter, Environment, GamepadButton, Heightfield, Id, Image, Input, Key, Launch, Light, Material, MouseButton, Port, Pose, Post, Prefab, Query, QueryResults, Scatter, Scene, Shader, Shadow, Sound, Speaker, Vocabulary]
```

The clause appears on one entry. It declares the alias `Model` for the rest
of the header and the platform body. The app must declare a type named
exactly `Model`. The compiler names the missing type if it does not.

The host cannot hold a value whose layout differs per game. The wrappers box
it. A Launch has no Model, so its wrapper boxes nothing:

```roc
launch_for_host : Vocabulary.Config -> Vocabulary.Launch
launch_for_host = |config| launch(config)

init_for_host : Vocabulary.Config -> { model : Box(Model), commands : List(Command) }
init_for_host = |config| {
    started = init(config)
    { model: Box.box(started.model), commands: started.commands }
}

step_for_host : Box(Model), Vocabulary.Input, Vocabulary.QueryResults, F32 -> { model : Box(Model), commands : List(Command) }
step_for_host = |boxed, input, results, dt| {
    stepped = step(Box.unbox(boxed), input, results, dt)
    { model: Box.box(stepped.model), commands: stepped.commands }
}

loaded_for_host : Box(Model), Str, Manifest -> Box(Model)
loaded_for_host = |boxed, pack, manifest| Box.box(loaded(Box.unbox(boxed), pack, manifest))

view_for_host : Box(Model) -> Vocabulary.Scene
view_for_host = |boxed| view(Box.unbox(boxed))
```

The glue emits `Model` as one opaque pointer. The five entrypoints are:

```
roc_launch(Config)                        -> Launch
roc_init(Config)                          -> { ptr, List(Command) }
roc_step(ptr, Input, QueryResults, f32)   -> { ptr, List(Command) }
roc_loaded(ptr, Str, Manifest)            -> ptr
roc_view(ptr)                             -> Scene
```

`Load` holds a `Str` and a `List(Str)`, so the glue frees a `Command` with a
decref that switches on the tag. Decision.

Nothing about the game appears in the generated ABI. `libhost.a` is rebuilt
only when `Config`, `Launch`, `Manifest`, `Input`, `QueryResults`, `Scene` or
`Command` change. Those types are the engine's public API.

The vocabulary lives in `platform/Vocabulary.roc`. The header must use
qualified names such as `Vocabulary.Config`, because it does not see the
body's `import`. Games import the vocabulary and declare none of it. The
modules `pf.Scene`, `pf.Draw`, `pf.Launch`, `pf.Config` and `pf.Input` hold
a default for each record a game builds, so a game writes the type qualified
and starts its records from the default:

```roc
import pf.Vocabulary exposing [Command, Manifest]
import pf.Scene

view : Model -> Vocabulary.Scene
view = |m| { ..Scene.empty, camera: m.camera, nodes: [Draw(m.player)] }
```

Packages declare the types they need by shape and never import the platform,
so they stay publishable. The aliases are structural, so a package's
`{ x : F32, y : F32, z : F32 }` and the vocabulary's `Vec3` are one type.

Evidence: three unrelated games link and run against one host library on
`nightly-2026-10-11-7d256b9`. See `examples/cards`, `examples/entity-game`
and `examples/pong`. `roc scripts/tools.roc host-check` links all three and checks that
the host library and the glue do not change. The Zig glue output for that
platform contains no game word.

## 5. Memory: one reference, mutated in place

Axiom: every Roc value the host holds or passes has a refcount of 1. The one
exception is the increment before `roc_view`, and `roc_view` consumes that
reference before it returns. The host never passes static (refcount 0) data
into Roc. A static list would make Roc copy it on write, and a game that kept
it would hold a pointer into a host buffer.

The host keeps exactly one reference to the `Model`. This is a decision with
consequences, and it answers a question from the Roc community: how do you
provide a previous `Model` for interpolation without cloning?

You do not. Holding a previous `Model` while stepping the current one gives
the current one a refcount of two. Roc must then copy every list it writes.
The spike measured that copy at one allocation per step, the size of the
entity list. Keeping the refcount at one lets Roc mutate the entity list in
place. The spike measured that mode at zero allocations per step at small
sizes.

So interpolation moves out of Roc. `view` runs at step rate and returns a
`Scene`. The host keeps two `Scene`s and interpolates between them. A `Scene`
is the render extract the host needs anyway, so this trades two copies for
one.

Call protocol, per fixed step:

1. The host owns one box pointer `m`.
2. Call `roc_step(m, input, results, dt)`. Roc consumes `m` and returns
   `m'` and a commands list. The host must not use `m` again. Passing `m`
   twice is a double free. The host runs each command in list order, then
   frees the list. It frees only the list and keeps `m'`.
3. Increment the refcount on `m'`. Call `roc_view(m')`. Roc consumes one
   reference and returns a `Scene`. The host still holds `m'` with refcount
   one.
4. Store the `Scene` as current. Free the `Scene` that was previous. The one
   that was current becomes previous.

After `init`, the host runs steps 3 and 4 once. The first frame then has a
`Scene` to draw.

`loaded` follows the rule of step 2. Roc consumes `m` and returns `m'`, and
the host keeps only `m'`. The host allocates the pack name and the Manifest
at refcount 1 and passes them in, and Roc consumes them. The host calls
`loaded` in the upload pass of a later Frame, before step 2 of that
Frame's first step. Decision, built in Milestone 12. ADR 0054 moved
`loaded` to a later Frame.

The host allocates the `Input` lists and the `Config` names with
`roc_alloc` at refcount 1, through glue helpers. An empty list allocates
nothing. The glue helpers also free each `Scene` the host drops. The host
never computes a header offset itself.

At shutdown the host calls the `drop_model_for_host` export. Roc frees the
box, because only the compiler knows the layout of the `Model` inside it.
The glue at `nightly-2026-09-12-220fd47` emits only generic box helpers.

The refcount is an `isize` eight bytes before the data pointer. Zero marks
static data.

The host honours `roc_dealloc`. Every allocation Roc frees goes back to the
Roc heap the same frame. There is no arena and no harvest. Evidence: one live
block at steady state over 888 steps, zero bad frees over 899.

`roc_realloc` carries no old size. The Roc heap writes the size in a header
of at least 16 bytes, and at least the alignment, before each block.
`roc_realloc` reads the old size there and resizes the block in the backing
allocator, so a block can grow in place. An allocation map version measured
about 3 times slower per alloc and free pair, and it always copied on
realloc. The Roc heap in `engine/roc_runtime.odin` keeps the header, the
alloc counters and the six hooks. The Seam in `engine/seam.odin` keeps only
the game calls and the call protocol above.

The box shell costs one allocation and one free per step. The pool described
in the roadmap removes the system heap from that path.

## 6. What is refused

- **No hosted draw functions.** `draw_cube!` makes Roc immediate-mode and
  chatty. It takes interpolation, batching and draw order away from the host,
  which is the only party that knows the GPU.
- **No mutable engine handles in Roc.** That is Unity's `MonoBehaviour` with
  a refcount to get wrong.
- **No game type in the platform header.** See section 3.
- **No previous `Model` across the seam.** See section 5.
- **No command in `Scene`.** Commands come from `step`, because `view` runs
  again from the same `Model` and a command means do this once. Quit is a
  command. The cursor is a state, so it is a field in `Scene`.
- **No hosted function until a pure value cannot express the need.** A sound
  with a duration has host-side lifetime, and it arrived as a Description: a
  Speaker Node in the Scene, paired by id, with a `Play` Command for a sound
  that the game fires and forgets. `docs/adr/0017-sounds-the-game-controls-are-speaker-nodes.md`
  records why it is not `Spawn` and `Destroy`, and why a sound the game
  controls is a Node. A physics body with a
  warm-start cache is the next case. Descriptions first. Commands only when
  a description cannot say it.

## 7. Where the design comes from

| Engine | Game state lives in | Script reaches the engine by | Verdict |
|---|---|---|---|
| Unity classic | engine GameObjects | `Update()` mutating through handles | chatty, impure, refused |
| Unity DOTS | blittable structs in chunks | systems over queries | right data, wrong granularity for an FFI |
| Godot | a Node tree | per-node callbacks on a boxed `Variant` | refused; but its Servers layer is what Odin should be |
| Bevy | the World, as tables | systems as functions over typed queries; extract per frame | right data; the seam sits where Bevy places a system call |
| Elm | an opaque `model` the runtime holds | it does not; `update` and `view` are pure | the control model rocco uses |

Godot's `RenderingServer` takes ids and commands and never knows what a
player is. Odin is that layer. Bevy's extract copies render data out of the
World once per frame. `view` is that copy, written in Roc. Elm's runtime owns
`model` as an opaque value and calls `update` and `view`. The host owns the
`Model` as an opaque pointer and calls `step` and `view`.

## 8. What functional programming buys

- **Replay.** `step` is pure. A log of `(Input, dt)` reproduces any bug.
- **Tests without an engine.** `roc test` runs `step` and `view` directly.
  The example game's six tests run in 34 ms.
- **The schedule is composition.** A game's `update` is `model
  |> steer(input) |> integrate(dt) |> collect`, and `step` wraps it. Each
  stage is `Model -> Model` and a unit test. Reordering the
  pipeline reorders the systems.
- **Hot reload keeps the state.** The `Model` lives in host-owned memory.
  Replacing the code that produces it does not disturb it. Measured.
- **Render state is derived.** `view` recomputes the `Scene` every step and
  stores nothing.

## 9. Costs, stated

- `List(Record)` is array-of-structs. Bevy stores columns. The repack at the
  seam is where to fix it if it ever matters.
- One allocation per step for each non-empty `Scene` list: the root Nodes,
  each Group's children, the root Elements, each Panel's children and the
  queries. It is the extract; it would exist anyway. A long Text
  string built at run time adds one allocation. A short one fits inside the
  `Str` and adds none.
- One allocation and one free per step for each non-empty `QueryResults`
  list. An empty list allocates nothing.
- The Query search runs only when a Query asks. It then builds the grid,
  which costs time for each Collider, not only for each pair.
  See section 10 for the cost at 1,000 Colliders.
- One box shell allocation and free per step. The pool removes it.
- One allocation and one free per step for each non-empty `Input` list. The
  refcount-1 axiom costs this. The pool removes it.
- `List.map`, `List.keep_if` and `List.concat` can allocate where a
  `List.update` loop does not. Under `--opt=dev`, `List.map` always copies.
  The example games use them anyway: game code stays idiomatic, and the
  alloc check records the counts. See section 10.
- Functional entities need explicit ids. Put `id : U64` on the entity record.
- A loaded heightfield costs two bytes per sample in the host. A game that
  keeps the `Heightfield.grid` heights in its Model pays four more bytes per
  sample. Each `loaded` whose Manifest names it copies the values across
  the seam.
- The glue must learn `U32`, `Str`, `Box` and `List(U16)` before this
  platform links. The Zig glue emits all four and is the reference.
- `roc check` on `nightly-2026-09-12-220fd47` segfaults for some
  platform-module alias shapes. Write wrapper signatures inline when it does.
  Minimal reproduction is recorded in the old course notes.

## Planned shader authoring

Agreed during immersive scene scoping, 2026-11-05. Not implemented.
[ADR 0028](adr/0028-game-shaders-are-pack-assets.md) records the contract.

The game asset build compiles GLSL Surface shaders and Post shaders.
Published platform bundles load versioned Shader assets through Packs without an engine rebuild.
Generated Roc helpers provide typed parameters and named Material slots.
Only plain values cross the Seam.
The engine owns GPU resources, pass execution, and resource lifetimes.

Surface hooks inherit imported materials by default.
Their deformation, alpha rules, and simulation-derived time stay consistent across colour, shadow, and selection passes.
The engine expands bounds by declared vertex displacement.

Post shaders run before bloom in HDR or after tone mapping before UI.
Declared inputs include scene colour, scene depth, and Selection input.
Selection input preserves coverage and nearest depth even behind other objects.
Outline appearance and occlusion policy belong to a game-authored Post shader.
This replaces Milestone 40's proposed engine-owned outline style.

Interface-preserving shader edits reload together at a frame boundary.
Interface changes initially require rebuilding the game and restarting.
Failed reloads keep the last valid shader.
Without a valid shader, the engine logs and omits affected Mesh parts or skips the Post effect.
It does not substitute a shader or material.

Appearance changes apply live.
Allocation-heavy quality settings can initially require restart through Launch.
The implementation must preserve the existing startup contract of ADR 0007.

## 10. Verified and not verified

Milestone 2 verified these items on `arm64mac` and `x64glibc`, with
`nightly-2026-09-12-220fd47`. `roc scripts/tools.roc alloc-check` runs each game for 240
frames with no input, under `--opt=dev` and `--opt=speed`. It checks every
fixed step after the first 10. On `x64glibc`, the Docker image runs the check
under `xvfb-run` with software GL.

- Both games run against the engine: `examples/cards` and
  `examples/entity-game`.
- The call protocol in section 5 holds. Each step makes 2 allocations and 2
  frees: the new box shell and the new `Scene` draws list, then the old box
  and the dropped `Scene`. No step reallocates. The live block count stays
  constant: 3 for cards, 4 for entity-game. Shutdown leaves no Roc block.
- In-place mutation with a boxed `Model`. `Box.unbox` on a unique box does
  not copy the `Model`, and a `List.update` loop over the entity list
  mutates in place on both backends.
- `view` at step rate is under budget. Mean time per fixed step, in
  microseconds, including the host's `Input` lists and `Scene` drop:

  | Game | Backend | `step` | `view` |
  |---|---|---|---|
  | cards | dev | 7.1 | 4.9 |
  | cards | speed | 8.5 | 5.2 |
  | entity-game | dev | 27.0 | 10.2 |
  | entity-game | speed | 7.9 | 5.7 |

  These are `arm64mac` numbers. On `x64glibc` in the Docker image, under
  x86_64 emulation, entity-game takes 62.7 and 13.0 microseconds for `step`
  under dev and speed. One fixed step at the default 120 Hz is 8,333
  microseconds.
- Hot reload keeps the state when the `Model` type does not change. The
  user checked this by hand on macOS with entity-game.

The measurement found these costs in game code. Section 9 lists them.

- `List.map` copies the list under `--opt=dev`. Under `--opt=speed` it
  mutates in place. entity-game uses `List.map` and accepts the copy under
  `--opt=dev`.
- On `nightly-2026-09-27-a3ce7f1`, a `List.update` loop copies the list on
  every update under `--opt=dev` if the fallback of `??` names the list. A
  fallback that holds the list is a second reference.
- On `nightly-2026-10-11-7d256b9`, `List.keep_if`, `List.drop_if` and
  `List.keep_oks` allocate one list for each element they keep, because
  they fold with `List.concat(acc, [item])`. `[x].concat(list)` allocates
  twice. entity-game skips the fold of `sweep` on a quiet step, and
  otherwise accepts these costs.
- From `nightly-2026-11-04-2622062`, `List.keep_if` and `List.drop_if`
  filter a unique list in place and copy a shared list into one buffer.
  `List.keep_oks` fills one buffer. tutorial/10-animation then makes 10
  allocs and 4 reallocs a step, down from 15 and 7. entity-game makes no
  reallocs, down from 4.

Milestone 6 timed the contact search on `arm64mac`.
`test_contact_search_timing_at_1000_colliders` in `engine/collision_test.odin`
scatters 1,000 Colliders over 100 by 100 units, half boxes and half
spheres, and finds 191 Contacts.

| Build | Mean per step, microseconds |
|---|---|
| `-debug`, as `scripts/build.roc host --debug` builds the host | about 1,300 |
| `-o:speed` | about 230 |

The cost does not come from the pairs. The same Colliders spread apart cost
about the same. The id check and the sort take most of the time.
`slice.sort_by` took about 200 microseconds for 1,000 elements, so the host
uses its own heap sort.

The grid of ADR 0005 replaced the sweep and prune on 2026-10-21. The same
test on `x64win`, an i7-9700F, before and after:

| Build | Sweep and prune, microseconds | Grid, microseconds |
|---|---|---|
| `-debug` | about 1,190 | about 450 |
| `-o:speed` | about 220 | about 110 |

The test calls `contacts_find`, which gives every pair. The Seam asks only
for the asking owners' pairs, which costs less.

Not verified:

- Hot reload after a change to the `Model` type. The host cannot see the
  layout, so the new code reads the old bytes. This is undefined.
- The allocation counts with input. A pressed key adds one allocation and
  one free for each non-empty `Input` list, and a stage that changes the
  entity list may allocate. The check runs with no input.
- The allocation counts on `x64win`. Both games run there, checked by hand,
  but the alloc check is a shell script and has not run on Windows.
