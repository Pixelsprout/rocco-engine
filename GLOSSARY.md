# rocco

rocco is a game engine written in Odin that hosts games written in Roc. This
glossary fixes the words on both sides of the seam between them. It says what
each term is; `docs/DESIGN.md` and the ADRs say how it behaves, and
`docs/CONCEPTS.md` explains the general graphics and memory concepts.

## The two sides

**Engine**:
The Odin code that runs the window, the clock, input, the GPU and memory: the
whole of the non-Roc half.
_Avoid_: runtime, backend, native side, C side

**Host**:
The engine seen from the seam: the party that calls the five calls and owns
the one pointer to the Model.
_Avoid_: script host, runtime

**Host assembly**:
The host module that builds the host from a Launch and the Game calls before
the window opens, with a window or Headless. A run and the tests both use it.
_Avoid_: bootstrap, setup, wiring, factory

**Platform**:
The one Roc platform package every game builds on: the Vocabulary, the
binding of `Model`, and the host it links against.
_Avoid_: SDK, framework, engine API

**Game**:
A Roc app built on the platform that declares `Model` and defines the five
calls. "App" is Roc's word for the file kind; "game" is what it is.
_Avoid_: script, scripting, application code, client

**Seam**:
The boundary between game and engine, which only plain values cross: facts go
in, and a Launch, a Scene and Commands come out.
_Avoid_: API, FFI boundary, scripting API, bridge

**Game calls**:
The struct of procedures through which the host reaches the five calls and
`drop_model`, so a fake game can stand in for the Roc app in tests.
_Avoid_: callbacks, vtable, bindings

**Glue**:
The Odin bindings for the Vocabulary that `roc glue` generates. Never written
by hand.
_Avoid_: bindings, FFI header, ABI file

## The web

**Web build**:
A game built to run in a browser page through WebGPU, from the same source as
a native build.
_Avoid_: wasm build, browser port, HTML5 build

**Page**:
The HTML document that loads a Web build and shows everything outside the
canvas. A game that supplies none gets the **Default page**.
_Avoid_: web shell, shell, HTML wrapper, index, stock page, template

**Site**:
rocco's public website: its landing page, the Guide, the Tour, the API
reference and the roadmap. The devlog is not part of it. Its landing page is
not a **Page**.
_Avoid_: docs site, homepage, project page

**Tour**:
The interactive, in-browser form of the Tutorial, where a reader edits a
game's source beside the lesson text and runs it in a Preview, with assets
only the Tour supplies.
_Avoid_: playground, sandbox, interactive guide

**Tour step**:
One screen of the Tour, made from one Tutorial page: its lesson text, a
Starting source and an Answer.
_Avoid_: lesson, page, chapter

**Starting source**:
The game source a Tour step opens with: the app the previous page ends with.
_Avoid_: template, scaffold

**Answer**:
The game source a Tour step shows on Show answer: the app its Tutorial page
ends with.
_Avoid_: solution

**Preview**:
The part of a Tour step that runs the reader's game, interpreted rather than
compiled. It is not a Web build.
_Avoid_: game window, output, canvas, Web build

**Tour host**:
The web host a Preview runs, which runs the game through Roc's interpreter.
_Avoid_: playground host, interpreter host

**Preview loader**:
The engine script in a Preview that takes each lowered game from the Tour page
and starts or hot reloads the Tour host.
_Avoid_: Tour bridge, shim

**Hot reload**:
A Run that gives the running Preview a new game and keeps its Model.
_Avoid_: hot swap, live reload

**Baseline image**:
The first game image a Preview starts with. A later image hot reloads only if
its identity matches this one.
_Avoid_: base image, last image, baseline

**Build id**:
The id one CI build writes into both its Compile worker and its Tour host, so
a Preview can refuse a pair from different builds.
_Avoid_: version, FORMAT_VERSION, build number

**Compile worker**:
The part of the Tour page that checks the reader's game and lowers it for the
Tour host.
_Avoid_: compiler service, build server

**Source bundle**:
The platform and package source files the compile worker reads, for one pinned
engine release.
_Avoid_: asset pack, Pack

**Tour artifacts**:
The compile worker, the Source bundle and the Preview folder that one engine
release ships, from one build with one build id.
_Avoid_: Tour bundle, Tour pack

## The five calls

**launch**:
The game's function from Config to a Launch, called once before the window
opens.
_Avoid_: setup, start, conf, boot, configure

**init**:
The game's function from Config to the first Model and a list of Commands.
_Avoid_: setup, start, new

**step**:
The game's pure function from Model, Input, QueryResults and dt to the next
Model and a list of Commands, called once per Fixed step.
_Avoid_: tick, simulate, advance, update (the game's Stage pipeline)

**loaded**:
The game's function from Model, a pack name and a Manifest to Model. The host
calls it once per Load, in a later Frame and in Load order. It is the only
promise that ids exist. See ADR 0054.
_Avoid_: on_load, ready, callback

**view**:
The game's function from Model to Scene, called once per Fixed step after
`step`.
_Avoid_: render, draw, extract, present

**Stage**:
One function from Model to Model in the game's `update` pipeline. The order of
the stages is the schedule.
_Avoid_: system, pass, phase

## The Vocabulary

**Vocabulary**:
The types that cross the seam, from `pf.Vocabulary`: Config, Launch, Input,
QueryResults, Scene and Command. They are the engine's public API.
_Avoid_: protocol, schema, contract, ABI

**Vocabulary change**:
Any edit to a Vocabulary type, which rebuilds the host and every game. A new
asset, entity kind or game rule is never one.
_Avoid_: breaking change, API change

**Config**:
What the host gives `launch` and `init`: the Seed, the Args and the asset
names found on disk. The names from the Launch's second assets folder and the
Saved values are only in the one that `init` gets. `started` is the time of
the start, and 0 in a Lockstep, Headless or Bridge run. `folder` is the folder
of the start, and empty in those runs.
_Avoid_: settings, options, init args, environment

**Launch**:
What the game decides once before the window opens, such as its window, step
rate, capacities, second assets folder and Store. See ADR 0069 and ADR 0073.
_Avoid_: settings, options, project file, conf, window config

**Store**:
The place that keeps a game's Saved values between runs. `Launch.store` names
it: a folder of the person, or `localStorage` on the web. See ADR 0073.
_Avoid_: save file, settings, database, preferences

**Saved value**:
One text under a key in the Store. `SaveValue` writes it, `RemoveValue` removes
it, and `init` gets it in `Config.saved`.
_Avoid_: setting, entry, record, Save (that is a Prefab)

**Args**:
The words after the game's name on the command line, as a list of strings in
Config. Their meaning is the game's decision.
_Avoid_: flags, options, parameters, argv

**Seed**:
The number in Config that starts the game's randomness.
_Avoid_: random seed, RNG, salt

**Model**:
The one value that is the game, whose type the game declares and the host
never reads inside.
_Avoid_: State, game state, script state, world, save

**Entity**:
A record with an explicit id that a game keeps in its Model. The engine has no
entity type, and a game may have no entities.
_Avoid_: game object, GameObject, body, node, actor

## Input

**Input**:
What the host gives `step` each Fixed step about what the person did: keys,
mouse, Gamepads, window size, the Pointer, Typed text and Pastes.
_Avoid_: events, controls, actions, commands

**Key**:
A named sokol key code, such as `W`, from `pf.Key`. What the key means is the
game's decision.
_Avoid_: keycode, button, action

**Held**:
A key that is down at this step: a state.
_Avoid_: down, level, pressed

**Pressed**:
A key that went down since the previous Fixed step: an edge, seen in exactly
one Input.
_Avoid_: held, down, just pressed, triggered, edge

**Gamepad**:
One connected pad in `Input.gamepads` at one step.
_Avoid_: Pad (it can mean padding), controller, joystick

**Gamepad button**:
A button of a Gamepad named by its place on the pad, such as `South`, not by
its label.
_Avoid_: key, face button label (A, Cross), action, ui.Button (the UI widget)

**Gamepad slot**:
A Gamepad's number from 0 to 3, which it keeps while connected. Not the Slot
of a Query.
_Avoid_: player index, port, controller id, XInput index

**Gamepad reader**:
The host code for one OS that reads its pads into Gamepads each Frame.
_Avoid_: driver (a Bridge client), backend, input plugin

**Typed text**:
The characters the person typed since the previous step, in `Input.text`,
after the system applied the layout, Shift and its key repeat.
_Avoid_: characters, char events, keys (the codes), string input

**Paste**:
One entry in `Input.pastes` for one time the person pasted. The game never
reads the clipboard in another way.
_Avoid_: clipboard read, clipboard contents

**Copy**:
The Command that puts text on the system clipboard, for copy and cut. Its
result is in `Input.copies` at the next step.
_Avoid_: clipboard write, cut (a Copy, then a delete)

**Pointer**:
The mouse's position, buttons and wheel in `Input.pointer`, for pointing at
the UI. The mouse delta is for mouse look.
_Avoid_: cursor (the lock), mouse (the delta), touch

**Cursor**:
The Scene field that says if the mouse is `Free` or `Locked`: a state, not a
Command.
_Avoid_: mouse mode, cursor command, grab

**Held close**:
A close of the window that does not close it, because `Scene.holds_close` is
true. The next step gets `Input.close_asked`, and the game answers with `Quit`
or stays open. See ADR 0080.
_Avoid_: close event, quit request, cancelled quit

## The Scene

**Scene**:
What `view` returns each Fixed step: the Description of what is on screen now
and what can touch.
_Avoid_: world, level, frame, render state, render list, scene graph

**Node**:
One part of the Scene's 3D tree: a Group or an Attach, which holds children,
or a leaf: a Draw, a Scatter, a Light, a Collider, a Speaker or an Emitter.
_Avoid_: scene node, game object, entity, object

**Group**:
A Node with a Group id and a Pose that holds child Nodes local to it. It draws
nothing itself.
_Avoid_: parent, frame (a render), transform, pivot, container, entity

**Attach**:
A Node that holds child Nodes local to one Joint of a Draw's Skin. See ADR 0034.
_Avoid_: socket, bone attachment, mount, parent

**Pose**:
A position and a rot, local to the parent Group or to the world at the root.
_Avoid_: frame, transform, matrix, placement

**Draw**:
A leaf Node that shows one mesh: a description, not a draw call.
_Avoid_: sprite, renderable, instance, draw call (the GPU term), object

**Tint**:
The colour of a Draw, which multiplies its mesh colour and never exceeds 1.
_Avoid_: colour (for the field), albedo, Vec3 colour

**Glow**:
The light a Draw's surface gives off, in `Draw.glow`. It adds to the mesh's
Emissive and lights no other surface.
_Avoid_: emission (for the field), bloom, self-illumination, a tint above 1

**Emissive**:
The light a glTF material gives off, one per Mesh part.
_Avoid_: glow (for the material), emission map

**Light**:
A leaf Node: `Ambient`, `Directional` or `Point`. A Scene with no Light draws
black.
_Avoid_: lamp, light source, colour (for intensity)

**Emitter**:
A leaf Node that the host turns into particles: smoke, dust or sparks. The
game never reads a particle.
_Avoid_: source, particle system, effect

**Particle**:
One billboard that an Emitter spawns. It lives in the world after it spawns.
_Avoid_: sprite, quad, Draw

**Sun**:
The first Directional Light that sets `shadow`: the only Light that casts a
shadow.
_Avoid_: main light, key light, shadow light

**Camera**:
The Scene field that says where the eye is and what it looks at.
_Avoid_: view (the call), viewport, camera target

**Environment**:
The Scene field that sets the look of the 3D view: sky, clear colour, tone
map, exposure, fog and bloom. See ADR 0026.
_Avoid_: look, post settings, render settings

**Sky blend**:
The Environment field that blends the sky and its light toward a second sky
by an amount.
_Avoid_: sky fade, sky transition, skybox lerp

## The UI

**Debug drawing**:
The Scene field that shows what a game or a tool computes: lines, text at
world points and the shape of each Collider. It is off by default.
_Avoid_: gizmo (the Editor's own handles), debug camera, overlay

**UI**:
The Scene field that lists the root Elements drawn flat over the 3D view. It
is a Description, never interpolated. "HUD" is a game's word for what it shows.
_Avoid_: HUD (in the engine), overlay, GUI, canvas, widget tree

**Element**:
One part of the UI tree: a Panel or a Text. Its identity is its place in the
tree.
_Avoid_: widget, Node (the 3D tree), Ui.Node (the package tree), control, view (the call), parent index

**Panel**:
An Element that is a rectangle and holds child Elements.
_Avoid_: Box (a collider shape), div, container, frame

**Small Scene**:
A Camera, Nodes and an Environment that a Panel shows as a picture. The host
draws it to a texture, and again only when it changes. See ADR 0078.
_Avoid_: viewport, preview (the Editor's use of one), render texture, portal, sub-scene

**Hit id**:
The `id` of a Panel. A Panel with a non-zero id is tagged, and the host hit
tests it.
_Avoid_: element id, key, name

**Overflow**:
What a Panel does with children past its edges: `Visible`, `Clip` or `Scroll`.
_Avoid_: scroll view, viewport, mask

**Text**:
An Element that draws one string in one of the engine's fonts.
_Avoid_: label, string, glyph run

**Ui.Node**:
The UI tree of `packages/ui`, with the shape of an Element. `Node.build` turns
it into an Element.
_Avoid_: Element (for the package tree), widget tree

**Widget**:
A pure Roc helper module of `packages/ui`, such as a button, whose state lives
in the Model. It is not Vocabulary.
_Avoid_: control, component

**Split**:
A Widget with two Panes and a handle between them. Its ratio is in the Model,
and each Pane has a minimum size.
_Avoid_: divider, splitter, sash, dock

**Focus**:
Which tagged Panel the keys act on, kept in the Model by `packages/ui`. Not the
window's focus.
_Avoid_: selection, active element

## Ids

**Draw id**:
A stable number on a Draw that pairs it with its predecessor in the previous
Scene. It is optional: 0 means no id, and the Draw pairs by its Position key.
An entity takes one from Ids. Scenery needs none. See ADR 0045.
_Avoid_: handle, key, index, entity id (when the draw is scenery)

**Group id**:
A stable number on a Group that pairs it as a Draw id pairs a Draw. It is
optional too. Group ids and Draw ids are apart, so an entity can use one
number for both.
_Avoid_: parent id, node id, draw id

**Emitter id**:
A stable number on an Emitter that pairs it with the Emitter of the same id
anywhere in the previous Scene. A Burst names it.
_Avoid_: source id, slot

**Position key**:
How the host pairs a Draw or Group with id 0: its nearest ancestor Group with
an id, and its index among its id-0 siblings of the same kind. Each id-0 Group
between the two adds its own index. See ADR 0045.
_Avoid_: path (a Prefab's Path), index, slot

**Ids**:
The opaque counter in `Id.roc` that a game keeps in its Model to make fresh
ids. See ADR 0045.
_Avoid_: id generator, allocator, registry, seed

**Mesh id**:
A number the engine assigns to each loaded mesh or LOD set, published in a
Manifest.
_Avoid_: mesh handle (the engine's internal GPU handle), mesh name, asset id

**Image id**:
A number the engine assigns to each loaded Image, published in a Manifest.
_Avoid_: texture id, image handle

## Assets

**Pack**:
A named list of assets that load and unload together. An asset lives from the
first loaded Pack that names it to the unload of the last. A Pack is loading
from its Load until its `loaded` or its Unload. See ADR 0003.
_Avoid_: level, bundle, asset group, scene, chunk (a square whose assets load as one Pack)

**Chunk**:
A square of a World's grid, named by its column and row, whose assets load
as one Pack. Its asset name is `chunk/<world>/<column>_<row>`, such as
`chunk/world/-1_3`. A World node of a Chunk that is not loaded draws
nothing, lights nothing, collides with nothing and plays nothing. See ADR
0052.
_Avoid_: cell (the heightfield sample spacing), tile, sector

**World**:
A Prefab whose file gives a chunk size, so the host loads its assets by
Chunk. A Load that names it directly loads only its Far ground, and its
`loaded` gives the tree and the World's grid: the size and the squares with
content. A World placed inside another Prefab expands as a plain Prefab. See
ADR 0052 and ADR 0062.
_Avoid_: level, map, terrain

**Asset name**:
The name of one asset: its kind, a `/`, then its file stem, such as
`mesh/pip` or `sound/jump`. The kind is the text before the first `/`. See
ADR 0044.
_Avoid_: path, file name, asset id, key

**Manifest**:
The name-to-id list the host hands `loaded` for one Pack, with the facts of each
asset, such as the box of a mesh.
_Avoid_: mesh table, catalogue, registry, asset list

**Impostor**:
The generated LOD tier: a camera-facing quad that samples a hemi-octahedral
atlas of the set's first mesh, baked at load. See ADR 0060.
_Avoid_: billboard, sprite, card

**Bake unit**:
One step of an impostor bake that the upload pass runs within its 4 ms
budget, as it runs an upload unit. See ADR 0060.
_Avoid_: bake job, render job

**LOD set**:
A Pack asset, named `lod/<stem>`, that lists the LOD tiers of one thing from
finest to coarsest. A Draw names it in place of a mesh.
_Avoid_: LOD group, LOD chain, mesh LODs, sidecar

**LOD tier**:
One entry of an LOD set: a mesh or the generated impostor, drawn up to its
`until` distance. Past the last tier's `until`, the Draw draws nothing.
_Avoid_: LOD level, LOD, detail level, visibility range

**LOD fade**:
The handover between two LOD tiers, or from the last tier to nothing, over
a band of distance that ends at the finer tier's `until`. In the band, both
tiers draw and a fixed screen pattern gives each pixel to one of them.
Not the fade of a Clip mix.
_Avoid_: crossfade, dissolve, LOD transition, fade (alone)

**Mesh part**:
A share of a mesh's triangles that draws with one material.
_Avoid_: submesh, glTF primitive (a unit of the file), material slot

**Alpha mode**:
How a Mesh part's material treats alpha: Opaque, Mask or Blend, from glTF's
`alphaMode`. Not the Frame's Alpha.
_Avoid_: alpha (on its own), transparency mode, blend mode, opacity

**Fallback mesh**:
The magenta cube at Mesh id 0, drawn for any id the engine does not know.
_Avoid_: default mesh, error mesh, placeholder, missing mesh

**Primitive**:
A mesh the engine builds itself rather than loads, named with a `primitive/`
prefix, such as `primitive/cube`. A loaded mesh has the `mesh/` prefix. A
Primitive belongs to no Pack.
_Avoid_: built-in, shape, basic mesh

**Primitive tag**:
A tag of `Primitive` in `packages/mesh`, such as `Cube`, that resolves to a
Primitive's fixed Mesh id. It is not Vocabulary.
_Avoid_: mesh enum, mesh name, primitive id

**Image**:
A PNG Pack asset with an Image id. It holds a picture that an `Image` value
shows, or data, such as heights, that a Surface shader samples. See ADR 0024.
_Avoid_: texture (the engine's GPU word), sprite, icon, picture, data map

**Heightfield**:
A grey PNG Pack asset with a sidecar, named with a `heightfield/` prefix,
whose grid of 16-bit heights the game gets in `loaded` to build a Ground.
See ADR 0051.
_Avoid_: heightmap, height image, terrain (a game's word), data map

**Heightfield tile**:
The piece of a World's heightfield that covers one Chunk. Neighbouring
tiles share their edge samples. See ADR 0052 and ADR 0055.
_Avoid_: tile (on its own), chunk heightfield, height patch

**Far ground**:
The low-resolution ground that the host builds from a World's heightfield.
It draws in each square whose Chunk is not loaded. See ADR 0062.
_Avoid_: terrain LOD, coarse terrain, coarse ground, far proxy, HLOD

**Scatter**:
A Pack asset, named `scatter/<stem>`, that lists Scatter points per mesh or
LOD set; also the leaf Node that places one, as a Draw places a mesh. In a
World, each point belongs to the Chunk that holds it. See ADR 0059.
_Avoid_: foliage, instances, instancer, forest (a game's word)

**Scatter point**:
One entry of a Scatter: a position, a yaw and a scale.
_Avoid_: instance, placement, spawn, pose (a Pose has no scale)

**Streaming policy**:
The rule that picks which Chunks of a World a game wants loaded, from the
player's position. It wants a Chunk within the load radius, nearest first,
and drops it past the larger unload radius. `packages/stream` holds the
engine's policy.
_Avoid_: streamer, chunk manager, loader

**Render**:
An Image that the host draws from a Scene, rather than one a Pack loads.
_Avoid_: render target, canvas, framebuffer, viewport

**Shader asset**:
A Pack asset that supplies game-authored GPU programs for the Scene's appearance.
_Avoid_: engine plugin, shader script, shader bundle

**Shader contract**:
The versioned rules a Shader asset is built against: the Prelude, the hook
inputs, the uniform lanes and the bindings. Its number is the contract version.
_Avoid_: ABI; never use it for the Vocabulary

**Prelude**:
The engine-written shader code that the shader tools build around a game's
hooks, and that each Shader asset bakes in.
_Avoid_: wrapper (the generated per-program code), header, engine include

**Shader reload**:
A development update to a loaded Shader asset.
_Avoid_: game reload, Model reload

**Surface shader**:
A Shader asset that defines how a surface moves, what its normal and material
are, and how light reaches it.
_Avoid_: mesh shader, material script

**Post shader**:
A Shader asset that changes the rendered scene image at a declared stage.
_Avoid_: screen shader, post script, render pass

**Material slot**:
A named material assignment in a mesh that a game can override, owned by the
authored mesh rather than the order of Mesh parts.
_Avoid_: part index, submesh index

**Material override**:
A game-authored surface choice for a Draw or one of its Material slots.
_Avoid_: replacement mesh, shader patch

**Selection input**:
The selected geometry's coverage and nearest depth, hidden parts included, for
a Post shader to read.
_Avoid_: outline image, outline style

## Drawing

**Main pass**:
The pass that draws the Scene's mesh parts and the sky, lit, into the HDR
image.
_Avoid_: forward pass, colour pass, opaque pass

**Shadow pass**:
The pass that draws the shadow-casting mesh parts from the Sun into the shadow
map.
_Avoid_: depth pass, shadow render

**Post pass**:
The pass after the Main pass that applies exposure, the tone map, bloom and
any Post shaders, then draws the UI.
_Avoid_: post-processing, final pass, composite

## Time

**Fixed step**:
One advance of the simulation by the fixed interval: one `step` and one `view`.
_Avoid_: tick, update, iteration, frame, sim step

**Frame**:
One render and the Fixed steps before it. The display shows it for one or
more refreshes.
_Avoid_: step, tick, render pass, refresh

**Frame render**:
The host module that turns the previous Scene, the current Scene and the Alpha
into one render.
_Avoid_: renderer, draw loop, presenter, scene renderer

**dt**:
The length of this Fixed step in seconds, as the third argument to `step`.
_Avoid_: delta, elapsed, frame time

**Alpha**:
How far the display sits between the previous Scene and the current one, in
`[0, 1)`. The game never sees it.
_Avoid_: interpolation factor, t, blend, remainder

## Effects

**Description**:
A value that says what should exist now, returned every step, which the host
reconciles against the last one. A Scene is one.
_Avoid_: command, request, event

**Command**:
A value that says do this once, for what a Description cannot say: `Quit`,
`Restart`, `Load`, `Unload`, `Play`, `Burst`, `Tell`, `TellBytes`, `OpenLink`,
`Log`, `Copy`, `SavePrefab`, `SaveValue`, `RemoveValue`, `CheckFolder`,
`ChooseFolder` or `MakeProject`.
_Avoid_: description, effect, action, message, event

**Restart**:
The Command that ends the run and starts the same program with new Args. See
ADR 0074.
_Avoid_: relaunch, reload, exec

**Folder check**:
The question of a `CheckFolder` Command: what the folder at one path is. Its
answer in `Input.folders` names no file. It gives the folder's real path.
_Avoid_: directory listing, folder scan, stat

**Folder dialog**:
The window of the system in which the person chooses one folder. A
`ChooseFolder` Command opens it, and `Input.choices` gives the answer. See
ADR 0079.
_Avoid_: file picker, file dialog, browser, open panel

**Template**:
The small game in an app's `assets/template` folder. A `MakeProject` Command
copies it into a new project's folder. See ADR 0076.
_Avoid_: starter, scaffold, boilerplate, example

**Load**:
The Command that starts loading a Pack's assets. The host calls `loaded` in a
later Frame, once every asset is ready.
_Avoid_: open, import, preload

**Unload**:
The Command that drops a Pack. An Unload of a loading Pack cancels its Load,
and `loaded` never fires for it.
_Avoid_: close, free, release

**Log**:
The Command that writes a line to stderr with a `game:` prefix.
_Avoid_: print, dbg (the Roc debug expression), trace, Tell

## Contacts and Queries

`docs/adr/0005-queries-ask-the-engine.md` records the decision.

**Collider**:
A leaf Node with a shape that Queries can test: a box, a sphere or a capsule.
_Avoid_: hitbox, body, rigidbody, bounds

**Contact**:
A fact the host finds for a ContactsOf Query: two Colliders overlap, with the
normal and depth that separate them. What it means is the game's decision.
_Avoid_: collision (the game's response), hit, overlap event, trigger

**Query**:
A value in `Scene.queries` that asks the engine about the Colliders
(`ContactsOf`, `Raycast` or `Overlap`) or about the Draws (`DrawRay`). A Query
asks; a Command tells.
_Avoid_: request, question, Answer, Event, ECS query (Bevy's)

**DrawRay**:
The Query for the nearest Draw along a ray. It tests the triangles that the
Scene shows, so the Draw needs no Collider. Its answer is a RayHit in
`QueryResults.draw_rays`.
_Avoid_: pick, mesh raycast, hit test

**Owner**:
The Draw id that a Query belongs to.
_Avoid_: source, caller, query id

**Slot**:
A number that tells apart the Raycast, Overlap or DrawRay Queries of one Owner. Not the
Gamepad slot.
_Avoid_: index, channel, query id

**QueryResults**:
What the host gives `step` each Fixed step: one flat list per kind of Query,
such as `contacts`, `rays` and `draw_rays`, plus the UI hits.
_Avoid_: Answer, Answers, Result, Response, Event, RayHit list

## Same-step collision

`docs/adr/0046-same-step-collision-lives-in-roc-packages.md` records the
decision. The game asks `packages/collide` in `step`; the host takes no part.

**Solids**:
The static boxes and spheres that a character collides with in the same step,
filed once in a grid on x and z. A box turns only by a yaw. Not Colliders,
which the host tests one step late.
_Avoid_: colliders (the host's), level geometry, static bodies, obstacles

**Ground**:
A function from `x`, `z` and a height to the highest surface at or below that
height, with its normal, or a miss. Built from a flat plane, a grid of heights
or the tops of Solids.
_Avoid_: floor, terrain (one kind of Ground), heightmap, ground check

**Stick to ground**:
Keeping a walking character's foot on the Ground as it goes down a slope or a
low step, instead of letting it fall. Not Grounding.
_Avoid_: ground snap, snap down, Grounding (the host lifting a skinned Draw)

**Intent**:
What the player asks a character to do this step: a `move` direction in world
x/z, and whether jump was pressed or is held. The game builds it from Input;
`packages/controller` reads it. Not a Description.
_Avoid_: input (the host's record), command, action

**Tuning**:
The numbers that set how a character moves: speeds, turn rate, jump height,
gravity, glide, coyote time, jump buffer, step-up, slope limit and the body
size. A zero field turns off glide, coyote time, jump buffer, step-up or the
slope limit.
_Avoid_: settings, config, params

## Sound

**Sound**:
An asset that holds audio, named with a `sound/` prefix.
_Avoid_: clip (an animation word), sample, audio file, track, sfx

**Sound id**:
A number the engine assigns to each loaded Sound, published in a Manifest.
_Avoid_: sound handle, voice, Speaker id

**Play**:
The Command that starts one Sound once. The game cannot stop it.
_Avoid_: one-shot (in the vocabulary), trigger, emit, sfx

**Speaker**:
A Node that plays a Sound while it stays in the Scene: a Description. See ADR
0017.
_Avoid_: emitter, source, track, channel, voice, audio player

**Speaker id**:
A stable number on a Speaker that pairs it with the Speaker of the previous
Scene.
_Avoid_: Sound id, voice id, Loop id

**Listener**:
The ear for placed sound: the Camera of the current Scene.
_Avoid_: microphone, audio camera, ears

**Place**:
Where a Play or a Speaker sounds: `Here`, at the Listener with no direction,
or `At` a point, with falloff and pan.
_Avoid_: position, location, spatial mode, 2D, 3D

**Voice**:
One Play or Speaker that sounds now. Launch caps how many.
_Avoid_: channel, source, instance, Sound

## Animation

**Skin**:
The Joints of a skinned mesh and the inverse bind matrix of each.
_Avoid_: skeleton, armature (the Blender term), rig

**Joint**:
One node of a Skin.
_Avoid_: bone

**Clip**:
One named, timed animation in a skinned .glb.
_Avoid_: animation (the feature, or a value the Model moves each step), action (the Blender term), track

**Clip id**:
A number the engine assigns to each loaded Clip, published in its mesh's
Manifest entry. Id 0 is no Clip.
_Avoid_: animation index, clip handle

**Clip mix**:
The value of a Draw's `pose` field: a Clip and its time, a fade Clip and its
time, and the fade weight. Not a Pose.
_Avoid_: pose (for this value), anim, animation state, blend tree

**Grounding**:
The host lifting a skinned Draw so no named foot Joint sinks below its bind
height. See ADR 0035. Not Stick to ground.
_Avoid_: foot lock, foot IK (the later task that pins a foot), ground snap

## Benchmarks

**Lockstep**:
A run mode in which each Frame runs exactly one Fixed step and one render,
whatever the wall-clock time.
_Avoid_: fixed mode, deterministic mode, frame lock

**Real clock**:
The run mode in which the Fixed steps follow the wall-clock time. It is the mode
of a game that a person starts, and a Driver can put a Bridge run on it with the
`play` op.
_Avoid_: play mode (Play is a Command), free run, real time

**Headless**:
A run with no window and no GPU, always in Lockstep.
_Avoid_: offscreen, no-render, server mode

**Bench game**:
A game that stresses one axis, such as Draw count, while every other axis
stays fixed.
_Avoid_: stress test, benchmark example, perf game

**Odin twin**:
An Odin stand-in for one Bench game behind the same Game calls, to isolate the
cost of the seam.
_Avoid_: native version, baseline game, control

**Span**:
One named, timed section of a Frame, such as the step span.
_Avoid_: phase, section, lap, timer

**Frame stats**:
The counts of what one Frame drew, such as Scatter points per LOD tier,
that the Bridge and the Spans CSV report. The game does not see them.
_Avoid_: render stats, diagnostics, counters, metrics

## The Bridge

**Bridge**:
The host module that lets outside processes drive or watch a run. Nothing in
the Vocabulary names it.
_Avoid_: debug server, remote, Seam, port, debugger

**Driver**:
The one outside process at a time that drives a run over the Bridge: a script,
a CI test or an agent.
_Avoid_: client, controller, bot, harness

**Observer**:
An outside process that watches a run over the Bridge without driving it.
_Avoid_: client, viewer, spectator, listener

**Watch**:
An Observer's standing request for the run's Scenes, at a rate it chooses.
_Avoid_: subscription, subscribe, stream, feed

**Hear**:
An Observer's standing request for each Command of the run, such as a Log or
a Tell. A slow Observer loses the oldest ones and gets their count.
_Avoid_: listen (a Query of the game), subscribe, tail

**Relay**:
The outside process that carries Bridge traffic between a Driver and a Web
build page.
_Avoid_: proxy, server, bridge server

**Port**:
A named channel between the game and a Driver, an extension or the Runner. Not the socket port in `ROCCO_BRIDGE`.
_Avoid_: channel, topic, event, subscription

**Tell**:
The Command that sends a message to a Port.
_Avoid_: publish, emit, send event

**Listen**:
The Query that asks for the messages sent to a Port since the last step.
_Avoid_: subscription, subscribe, topic

**Link**:
A Port whose far end is the Runner. An app opens it with OpenLink, and has at most one. It carries lines of text and byte messages. See ADR 0087 and ADR 0088.
_Avoid_: connection, socket, client

## The Editor

**Prefab**:
A tree of Nodes authored ahead of time and loaded by a Pack, which a game
places in its Scene. "Level" is a game's word for a large one. See ADR 0043.
_Avoid_: scene (the Description), NodePack, blueprint, template, level

**Marker**:
A Prefab node with a name, a Pose, tags and properties that draws nothing,
such as a spawn point.
_Avoid_: empty, spawn, point, locator

**Path**:
The local ids from a placed Prefab down to one of its nodes.
_Avoid_: node id, address, key

**Change**:
A game's alteration to one node of a placed Prefab for one step: replace it
or hide it.
_Avoid_: override, patch, edit, variant

**Save**:
Writing the edits of a loaded Prefab's nodes into its source file. The Packs
that hold the Prefab then load again. See ADRs 0067 and 0081.
_Avoid_: export, commit, write back, bake

**Import setting**:
A choice about how the host reads one source asset, kept in a sidecar file.
See ADR 0044.
_Avoid_: asset option, import flag, .import file

**Import**:
The one time that the host turns a source texture into a form that the GPU
reads directly. The author does not start it. See ADR 0085.
_Avoid_: bake, compile, cook, convert

**Import cache**:
The folder of the person that keeps the result of each Import, for all
Projects. For a page it is the browser's storage for the page's origin. Its content
can be deleted at any time. See ADR 0085 and ADR 0086.
_Avoid_: Store, build folder, .godot, texture cache (the host's textures in
memory)

**Bake**:
An optional build step that turns a source asset into a faster form for the
shipped output only. See ADR 0044.
_Avoid_: import, compile, cook, convert

**Editor**:
A composition of parts for authoring a game's Prefabs and inspecting its run.
_Avoid_: IDE, studio, inspector, tool

**Project**:
A game's folder, with an `assets` folder in it, that the Editor opens.
_Avoid_: workspace, repo, game folder

**Launcher**:
The screen of the Editor before it has a Project. It shows the recent Projects
and opens one of them.
_Avoid_: home, start page, welcome screen, hub

**Runner**:
The program beside the Editor that builds, starts and stops the Project's game
and keeps its log. Its client is the program that gave it the token: the Editor,
or a check. See ADR 0087.
_Avoid_: host (the engine), server, daemon, launcher (a screen of the Editor)

**Shell**:
The app that composes the Editor's parts and lays out its Panes.
_Avoid_: frame, host, workspace, window

**Mod**:
Something that a player installs into a finished game. Rocco does not
support Mods yet. The Editor's code and ADRs 0065 to 0078 use the word for a
part of an app that the parent compiles in, which is a design pattern and
not a Mod. `guide/parts.md` describes it.
_Avoid_: Mod for a part of an app

**UI theme**:
The colours, sizes and fonts of an interface, each named by its role.
Every part of one Shell uses the same one.
_Avoid_: Theme alone (the look of a level), skin, style, palette, Look

**Pane**:
One rectangle of the Shell's layout where a part of the Editor can show its UI.
_Avoid_: panel (a UI Element), dock, tab, window, viewport

**Assets Pane**:
The Pane that lists the assets of the Project by kind. It opens a Prefab, and
places a mesh or a Prefab in the open one.
_Avoid_: browser, library, content drawer, file list

**Log Pane**:
The Pane that shows what the build, the game and the Runner said in a run. It has the
same place as the Assets Pane, and the person picks which of the two shows.
_Avoid_: console, output, terminal, Log alone (the Command)

**Tool**:
A Roc package for one editing job, such as browsing files. Its core names
no Rocco type, so a part of the Editor or another Roc app can use it.
_Avoid_: module, plugin, panel, dock, widget

**Selection**:
The Paths of the nodes that the person picked in the Editor. The next edit acts
on them. The person picks one at a time.
_Avoid_: focus (the Panel with the keys), active node, target

**Place**:
To add a node that shows a mesh or a Prefab from the Assets Pane to the open Prefab.
_Avoid_: spawn (a game does that), instantiate, drop, insert

**Duplicate**:
A copy of a node with all that is in it, right after the original. It has new
ids and a new name.
_Avoid_: clone, copy and paste

**Branch**:
A node with all the nodes under it, and its place in its parent. A delete takes
one away, and an undo gives the same one back.
_Avoid_: subtree, fragment, clipboard

**Reparent**:
To move a Branch into another Group or to the top level. It becomes the last one
there and keeps its place in the Scene, so its Path and its local Pose change.
_Avoid_: move (changes the position), attach, nest

**Mark**:
A small disc over the Scene pane at the place of a Light, a Speaker or a Marker,
which draw nothing. A click on it selects as a click on a Draw does.
_Avoid_: icon, billboard, gizmo, sprite, marker (the Prefab node)

**Edit mode**:
Which edits the Editor offers for the selected node: `Select`, `Move`,
`Rotate` or `Scale`. `Select` offers none.
_Avoid_: tool (a Roc package), gizmo, edit tool

**Handle**:
A shape in the Scene pane that the person drags to move, turn or scale the
selected node.
_Avoid_: gizmo, manipulator, widget, pivot

**Pivot**:
The own place of a node, which its position gives. A Handle can sit there.
_Avoid_: origin, anchor

**Center**:
The middle of the box around what a node draws. A Handle starts there, and a
turn or a scale goes around it.
_Avoid_: centroid, middle point

**Gesture**:
One drag or one held key, from the press until it goes up. One undo takes
back all the edits of a gesture.
_Avoid_: transaction, batch, undo group

**Scene pane**:
A Pane in which the Editor draws the game's Scene with its own camera,
selection and Handles.
_Avoid_: viewport, scene view, editor view

**Free camera**:
The Editor's own camera in a Scene pane. The person looks, flies, orbits, pans and
zooms with it, and it never changes the Camera of the game.
_Avoid_: debug camera (the host's own), fly cam, viewport camera

**Game pane**:
A Pane that shows the game's own frames.
_Avoid_: viewport, game view, play window
