# 0078: A Panel shows a Small Scene, which the host draws to a texture

Status: accepted, 2026-12-30. For fyul3jca. Builds on
[ADR 0010](0010-screenshots-read-back-in-the-host.md),
[ADR 0024](0024-an-image-is-a-pack-asset.md),
[ADR 0043](0043-a-prefab-is-a-pack-asset-the-host-expands.md),
[ADR 0070](0070-the-shell-owns-one-ui-theme-and-passes-it-to-every-mod.md) and
[ADR 0077](0077-a-mod-asks-the-app-to-open-a-prefab.md).

## Context

The Assets Pane needs a picture of each Prefab and a larger one that turns with
the pointer. A game needs the same thing for an inventory item or a character
screen. The UI can show only an Image from a Pack, and the 3D view is one Scene
that fills the window. The owner decided that a Panel can show a small Scene.

A picture in a list stays the same for minutes, and a list can have fifty of
them. A Prefab such as the village has 1,500 Draws and 2 GB of meshes. So the
host must draw a picture only when it changes, and the meshes must be able to
leave when the picture is ready.

## Decision

**The shape.** `Scene.small_scenes` is a list of
`{ id, camera, nodes, environment, update }`, and `[]` in `Scene.empty`.
`PanelConfig.image` gets the tag `SmallScene(U64)`, which names one by its id.
The Panel holds only an id, so `packages/ui` and a Mod need no platform type.

**The parts.** A Small Scene draws as the main Scene does, with the same
shaders, pipelines and sample count.

| It has | It does not have |
| --- | --- |
| Draws with their Clips, Groups, Attach and placed Prefabs | Scatters, far ground and Emitters |
| LODs and impostors, picked for its own Camera | Colliders, Speakers and debug drawing |
| Ambient, Directional and Point lights, up to 16 Points | Shadows |
| The sky, its light, the clear colour, fog, the tone map and exposure | The sky blend, bloom and Post effects |

A node that it does not have is skipped, so a Prefab needs no second version. The
picture is opaque. Its ids are apart from those of the main Scene and of the
other Small Scenes.

**No interpolation.** The host takes the current Small Scene, as it takes the UI
and the Environment. So a picture changes at most once per step.

**The size** is the size of the Panel in physical pixels, up to 2048 on a side.
The first Panel that shows an id decides. A Panel outside its clip or the window
draws nothing, and the host then keeps the picture but does not update it.

**When the host draws.** With `update: OnChange`, the host draws again when the
Camera, the Nodes, the Environment, the size or the loaded Packs differ from
those of the picture. It compares a hash of the values that the game sent, before
it expands a Prefab. A change of `Scene.shader_values` alone does not count. With
`update: Keep`, the host leaves the picture as it is and reads no Nodes. So a game
can unload the Pack and still show the picture.

**A limit per Frame.** On the real clock, the host draws at most two in one Frame,
and the one that waited longest goes first. A preview that turns therefore cannot
starve the list. One that does not fit in the Draws that are left in a Frame
waits for the next Frame, where it goes first. In Lockstep, Headless and Bridge runs there is no such limit, so
a run repeats exactly and a screenshot shows every picture.

**What the game learns.** `QueryResults.ui.drawn` lists the ids whose picture is
the last one that the game asked for. A game waits for it before it unloads a
Pack.

**Life.** The texture lives while its id is in `small_scenes`. The host frees it in
the Frame after the id is gone. There are at most 64. Past that, the host logs
once and draws none.

**Headless** lays out the UI and has no textures. It lists each Small Scene in a
Panel as drawn, so a game behaves the same. The `scene` op of the Bridge writes
`small_scenes`, and `screenshot` shows the pictures as part of the window.

## How the host draws

- One HDR colour and depth target is shared by all Small Scenes. It grows to the
  largest one and goes when there are none. Each Small Scene has one RGBA8
  texture with one sample.
- The Main pass and a Small Scene share the walk, the instancing, the LOD choice
  and the submit code of `frame_render.odin`.
- The part draws, uniform space and skin blocks come from what the main Scene
  left of `capacity.draws`. So a Launch needs no new capacity.
- sokol takes one write to a transient buffer in a Frame before its first draw. So
  each Small Scene of a Frame has its own light cluster buffers of 250 KB, made
  when they are first needed.
- On GL the texture rows run from the bottom, so the UI flips it there.

## Cost

A game with no Small Scene pays one length check per Frame and about 200 KB for
the larger sokol pools and the lists. A picture costs four bytes per pixel. The shared target at 4 samples costs about 52
bytes per pixel. The numbers for the village are in
[the evidence report](../evidence/small-scenes-village-2026-12-30.md).

## How the Assets Pane uses it

The Pane loads one Prefab at a time, for the rows that show. It waits for `drawn`,
then sends `Keep` and unloads the Pack. The chosen Prefab keeps its Pack, because
its preview turns. A picture is made again when a Pack loads with other nodes for
one of its Prefabs, which is what happens after a save. An edit in another program
shows only when a Pack loads that Prefab again, because the host does not watch
files.

The preview is one of the 64 Small Scenes, so the Pane has at most 63 pictures.
Those in view come first, and the oldest others go. A window that shows more than
63 Prefabs leaves the last ones blank until they come nearer to the top.

The Manifest has no mesh sizes, so the Editor guesses how far the Camera must be
from the places of the Draws. A mesh has no picture for the same reason.

## Considered options

- The Nodes inside the Panel's config. Rejected: `packages/ui` copies the shape of
  PanelConfig and would need the whole Vocabulary of Nodes.
- A Command that makes an Image once. Rejected: a turning preview would send it
  each step, and the game would have to free each Image.
- Draw into the window inside the Panel's rectangle, with no texture. Rejected: the
  UI could not cut it, round it or draw over it in order, and the host would draw
  every picture in every Frame.
- One atlas for all pictures. Rejected for now: the sizes differ and change, and 64
  textures are few.
- Shadows, bloom and a transparent background. Left out: neither use needs them,
  and each one adds a pass. They can come later as fields of the record.
- Keep the last picture by itself when a mesh unloads. Rejected: the game could
  not tell an old picture from a broken one. `Keep` says it.

## Consequences

- A surface shader that moves with time stands still in a picture that does not
  change.
- An item in an inventory has no shadow under it.
- The project pictures of the launcher (4kuwkrkr) need a picture that lasts from
  one run to the next. This texture does not. That ticket can read it back.
