---
title: Launch
summary: The choices your game makes once before the window opens, their defaults, the checks at startup, and what a run mode overrides.
order: 11
---

# Launch

Some choices have to be made before the window opens, and can't change
once it is open: the window size, the step rate, the size of the shadow map,
the number of shadow cascades and the size of each table. Your game makes these choices in `launch`, which returns
a [Launch].

The host calls `launch` once, before `init`, and never again. Hot reload
doesn't call it again either, so restart the game after you change
`launch`.

## Start from the default

[`Launch.default`][Launch.default] is the Launch that most games want. To
keep all of it, return it, as the entity game does:

<!-- region: examples/entity-game/main.roc#launch -->
```roc
launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| Launch.default
```
<!-- endregion -->

To change a field, start a record update from the default. Pong changes
only the title of its window:

<!-- region: examples/pong/main.roc#launch -->
```roc
launch : Vocabulary.Config -> Vocabulary.Launch
launch = |_config| { ..Launch.default, window: { ..Launch.default.window, title: "pong" } }
```
<!-- endregion -->

`launch` gets the [Config], so a Launch can follow the Args. For example, a
game can open fullscreen when its Args hold `--fullscreen`.

## The checks at startup

The host checks the Launch before it opens the window. No number field can
be zero, `shadow_map` must be from 8 to 16384 texels, `shadow_cascades` must be at most 4, and each capacity must be
inside its limits. For example,
`capacity.groups` must be above zero and at most 1048576. If a field fails, the
host prints the name of the field and the rule, then exits with code 1. For
example:

```text
Launch.capacity.meshes must be at least 5, for the Fallback mesh and the four Primitives, so the run ends
```

`launch` itself cannot fail. If your game wants to reject its Args, return
`Quit` from `init`. A windowed run then stops after its first frame.

## Past a capacity

A capacity sets the size of a table. If a table fills up during the run,
the host does not stop. It logs once and carries on:

- `meshes`, `skies`, `sounds` or `images`: a `Load` gives the new name id 0.
- `draws`: the capacity counts Main pass submits, not Draws. Each mesh part
  uses one submit, except a double-sided Blend part, which uses two. A
  primitive uses 1 and a mesh with three single-sided materials uses up to
  3. See
  [Meshes from glTF](assets.md#meshes-from-gltf). The host walks
  `Scene.nodes` depth first to assign capacity. It draws the parts that
  fit and drops the rest. Blend parts draw later, in sorted order.
  The Draw that crosses the capacity draws only its first parts, but its
  shadow covers its Opaque and Mask parts. The host also has room for at
  most 256 skin blocks, or `draws` if that is lower. A skinned Draw uses
  one skin block for each pipeline it uses before the sky. After the sky,
  it uses one skin block for each run of one pipeline among its Blend
  submits. The host drops and logs skinned Draws after that limit.
- `groups`: the host pairs the first Groups of the Scene, in the same
  order. Every Group still draws its children, but a Group past the
  capacity does not interpolate. See [Groups](scene.md#groups).
- `ui_quads`: the host draws the first quads of the UI and drops the rest.
- `voices`: a `Play` takes the voice of the oldest Play that still sounds.
  If Speakers hold every voice, the Play plays nothing. A new Speaker
  waits silent for a free voice, and starts when one frees if it is still
  in the Scene.

## The fields

The [Launch], [Window] and [Capacity] types describe each field.

| Field | Default | A run mode overrides it |
|---|---|---|
| `window.width`, `window.height` | 960 by 540 | Headless lays out the UI at this size and opens no window. |
| `window.title` | `"rocco"` | Headless ignores it. |
| `window.fullscreen` | `False` | Headless ignores it. |
| `window.high_dpi` | `True` | Headless lays out the UI at a DPI scale of 1. |
| `window.samples` | `X4` | Headless ignores it. |
| `window.vsync` | `True` | Lockstep and Headless turn vsync off. |
| `step_hz` | 120 | No |
| `shadow_map` | 2048 | No |
| `shadow_cascades` | 1 | No |
| `assets` | `""` | No |
| `store` | `""` | Lockstep and Headless keep no values without `ROCCO_STORE`. |
| `capacity.meshes` | 64 | No |
| `capacity.skies` | 16 | No |
| `capacity.images` | 256 | No |
| `capacity.draws` | 16384 | No |
| `capacity.groups` | 1024 | No |
| `capacity.ui_quads` | 16384 | No |
| `capacity.sounds` | 64 | No |
| `capacity.voices` | 64 | No |

`shadow_cascades` goes from 1 to 4. One cascade fits one shadow map around
every Draw. More cascades split the view through `Scene.shadow.distance` (150 units by default), so shadows
near the camera are sharper, and each one costs another shadow map and
another shadow pass.

`assets` names a second assets folder, which most games leave empty. An app
that opens other projects, such as the Editor, uses it to read a project's
files beside its own. See
[Where the host looks for assets](assets.md#where-the-host-looks-for-assets).

`store` names the place that keeps the game's saved values. See
[Saving and restarting](saving.md).

[Running and debugging](running.md) explains the run modes. A field changes
only when the game starts again. No [Scene] field changes a field of the
Launch. Live shadow appearance belongs to `Scene.shadow`.
See [Shadow quality](shadows.md) for presets, effective settings and restart requirements.

[Config]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Config
[Scene]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Scene
[Launch]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Launch
[Window]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Window
[Capacity]: https://pixelsprout.dev/projects/rocco/api/platform/Vocabulary/#Vocabulary.Capacity
[Launch.default]: https://pixelsprout.dev/projects/rocco/api/platform/Launch/#Launch.default
