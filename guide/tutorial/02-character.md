---
title: "2. The character"
summary: Load Pip from a .glb file with a Load Command, keep its mesh id from the Manifest in loaded, and draw it on the ground.
order: 2
---

# 2. The character

A cube is a fine start, but a game needs its own meshes, and those come
from files. In this chapter, you load Pip from a file and draw it on the
ground. You use:

- the `Load` Command, which loads the files of a Pack,
- the `loaded` call, which gets the mesh ids,
- the Manifest, which gives each name its id,
- `Id`, which makes an id for Pip's Draw.

![Pip stands on a green ground](../images/tutorial-02-character.png)

<!-- tour:skip -->
This chapter starts from your app from
[1. A window, a camera and a cube](01-window.md). The full app is
[`examples/tutorial/02-character/main.roc`](../../examples/tutorial/02-character/main.roc).
To see every change, compare the two chapter apps:

```sh
git diff --no-index examples/tutorial/01-window/main.roc examples/tutorial/02-character/main.roc
```
<!-- /tour:skip -->
<!-- tour-only
The editor starts with your app from [1. A window, a camera and a cube](01-window.md).
If you get lost, press Show answer to see the full app of this chapter.
-->

The header stays the same:

```roc
app [init, launch, loaded, step, view] { cam: "{{camera_url}}", mesh: "{{mesh_url}}", pf: platform "{{platform_url}}", roc: "{{roc_nightly}}" }
```

<!-- tour:skip -->
## Get the mesh file

Pip is a binary glTF file, `pip.glb`.

1. Make the folder `pip/assets/meshes/`.
2. Download
   [`pip.glb`](../../examples/tutorial/02-character/assets/meshes/pip.glb?raw=true).
3. Put it in `pip/assets/meshes/`.

The host looks for the `assets` folder next to `main.roc`. A mesh takes the
name `mesh/` and its file stem, so `pip.glb` is `mesh/pip`.
[Assets and Packs](../assets.md) shows where each kind of asset goes.

If you are curious, Pip comes from a Blender script:
[`examples/tutorial/source/make_meshes.py`](../../examples/tutorial/source/make_meshes.py).
<!-- /tour:skip -->
<!-- tour-only
## The mesh file

Pip is a binary glTF file, `pip.glb`. The Tour gives your game its assets,
so the file is already there. A mesh takes the name `mesh/` and its file stem, so
`pip.glb` is `mesh/pip`. [Assets and Packs](../assets.md) shows where each kind
of asset goes.
-->

## The Model

Import `Id` below `pf.Draw`:

```roc
import pf.Id
```

Then change the Model. The cube becomes the ground, and Pip gets its own
mesh id and its own draw id:

<!-- region: examples/tutorial/02-character/main.roc#model -->
```roc
# ids makes the ids of the Draws, and pip_id is the id of Pip's Draw.
# pip is 0, the fallback mesh, until loaded gives its id.
Model : { ids : Id.Ids, pip_id : U64, ground : U32, pip : U32 }
```
<!-- endregion -->

A mesh id says which mesh to draw. A draw id says which thing in your game
a Draw stands for, so the host can tell that it is the same Pip at every
step. You don't make up draw ids yourself: `ids` is a counter that makes
them for you.

## Load the Pack

A Pack is a named set of assets that load together. Your game asks for a
Pack with the `Load` Command. Change `init`, and fill in `loaded`:

<!-- region: examples/tutorial/02-character/main.roc#load -->
```roc
init : Vocabulary.Config -> { model : Model, commands : List(Command) }
init = |_config| {
	(ids, pip_id) = Id.empty.fresh()
	model = { ids, pip_id, ground: Mesh.primitive(Cube), pip: 0 }
	{ model, commands: [Load({ pack: "pip", assets: ["mesh/pip"] })] }
}

loaded : Model, Str, Manifest -> Model
loaded = |model, _pack, manifest| { ..model, pip: Mesh.resolve(manifest, "mesh/pip") }
```
<!-- endregion -->

`Id.empty` is a counter that has made no ids yet. `fresh` gives the next id
and the counter that follows it. Keep both in the Model: `pip_id`, so Pip
has the same id at every step, and `ids`, so the next thing you make gets an
id that nothing else has.

The host runs the `Load` right after `init` returns:

1. The host loads `pip.glb`.
2. The host calls `loaded` with the pack name `"pip"` and the Manifest.
3. The host calls `view` with the Model that `loaded` returned.

So the first `view` already has Pip's id.

The Manifest lists each name that the `Load` asked for, with its id.
`Mesh.resolve` finds a name in the Manifest. Call it in `loaded` and keep
the id in the Model, rather than looking up names in `view`.

If the file is missing, its name gets id 0. Id 0 is the fallback mesh, a
magenta cube, so a misspelt name shows up on the screen and the game keeps
running.

## view

Draw the cube as a flat ground, and draw Pip on top of it:

<!-- region: examples/tutorial/02-character/main.roc#view -->
```roc
view : Model -> Vocabulary.Scene
view = |model| {
	ground = { ..Draw.default, mesh: model.ground, pos: { x: 0.0, y: -0.1, z: 0.0 }, scale: { x: 6.0, y: 0.2, z: 6.0 }, tint: { r: 0.12, g: 0.25, b: 0.1 } }
	pip = { ..Draw.default, id: model.pip_id, mesh: model.pip }
	camera = Cam.look_at({ x: 0.0, y: 1.4, z: 2.6 }, { x: 0.0, y: 0.5, z: 0.0 })
	{ ..Scene.empty, camera, nodes: [Light(sky_light), Light(sunlight), Draw(ground), Draw(pip)] }
}
```
<!-- endregion -->

- The ground is the cube, scaled to 6 units wide and 0.2 units high. Its
  top is at y 0.
- Pip stands on y 0 and faces `+z`, toward the camera. Pip is about 1.1
  units tall. Its colours come from the file, so it keeps the white tint of
  `Draw.default`.
- Pip's Draw has the id from the Model. The ground is scenery that never
  changes, so it needs no id. The rule is to give an id to anything that
  comes, goes or moves between lists. [Pairing by
  id](../scene.md#pairing-by-id) explains why.
- `nodes` holds the lights from chapter 1, then the ground and Pip.
- The camera moves closer and looks at the middle of Pip.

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

<!-- tour:skip -->
Pip stands in the middle of a green ground. If you see a magenta cube
instead, check that the file is at `pip/assets/meshes/pip.glb`.
<!-- /tour:skip -->
<!-- tour-only
Pip stands in the middle of a green ground.
-->

Next, read [3. Moving](03-moving.md), where you make Pip walk with the keys.
