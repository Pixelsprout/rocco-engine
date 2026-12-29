# Offline village Editor

After building the native host (see [CONTRIBUTING.md](../../CONTRIBUTING.md)),
run these commands from the repository root. The build compiles the outline
shader, so it needs the pinned `sokol-shdc`. The first command fetches it.

```sh
python3 platform/shader-tools/tests/contract/install.py
ROCCO_SHDC="$PWD/build/shader-tools/sokol-shdc" roc scripts/build.roc game editor
examples/editor/editor_linux.bin
```

On macOS run `examples/editor/editor.bin`. On Windows run
`examples\editor\editor.exe`. In [assets](assets), `meshes` and `prefabs` are
links to the village's folders. If your checkout does not support symlinks,
copy those two folders from `examples/village/assets` in their place.

The Editor loads `prefab/village` and its dependencies in one Pack. The
first load can take a minute. The host expands the Prefab in the Editor's
own Scene. No village game process is needed.

The Tree is docked on the left. The rest of the window is the Stage, where
the tools, the Properties card and the snap capsule float over the Scene.

1. Click **HouseA** in the Tree. The row opens to show the nested house and
   the ten windows authored alongside it. The Scene outlines the Group and
   draws its x, y and z axis lines from its pivot. Properties shows its
   local transform and its World Pose.
2. Pick a tool from the rail at the top left of the Stage. **Select** shows
   the values alone. **Move** adds steps of 0.5 units under each Position
   field, **Rotate** turns by 15 degrees about local Y, and **Scale** changes
   all three components by 0.125. Scale stays positive. Rotation is a
   quaternion: the fields show x, y and z, and World Pose shows all of
   x, y, z and w. The house and windows use village coordinates, so turning
   and scaling pivot around the Group origin at the village origin.
3. **Local** in the capsule makes the Move steps and the axis lines follow
   the Group's rotation. Click it to change to **World**, which keeps them
   on the village axes. **Frame Group** moves the camera to the Group, and
   **Whole village** moves it back.
4. Select another Group to see HouseA without its outline. Its edits stay in
   the preview.
5. Select HouseA and click **Open source Prefab** to inspect the original
   `prefab/house_a` by itself. The **Prefab** menu opens any of the four
   houses with no selection. The windows belong to the village.
   **Back to village**, in the card and in the Prefab menu, clears the
   selection and keeps your edits.

Edits last until you close the Editor. Neither Prefab file changes.

`source/icons.svg` draws the logo and the tool icons of
`assets/images/editor_icons.png`. After a change, save it as a 160 by 104 PNG
with a transparent background.

## Repeat the placement check

Run `roc test examples/editor/main.roc` for the pointer and Scene tests.
For the real village, use the [Bridge](../../guide/bridge.md) with the
default 1440 by 900 window. For each row, step with the pointer at the
given coordinates, then tap Left there. Use two steps before the first tap
to let the Pack load.

| Button | Pointer | Result |
| --- | --- | --- |
| HouseA | `100,157` | Position (0, 0, 0), identity rotation, unit scale |
| Move tool | `342,136` | Steps under Position |
| X +0.5 | `1183,222` | Position (0.5, 0, 0) |
| Rotate tool | `342,170` | Steps under Rotation |
| +15 deg yaw | `1322,283` | World Pose rot (0, 0.131, 0, 0.991) |
| Scale tool | `342,204` | Steps under Scale |
| +0.125 | `1322,344` | Scale (1.125, 1.125, 1.125) |
| Open source Prefab | `1254,525` | Original house without the village windows |
| Back to village | `1254,167` | The village with the edits and no selection |

Before opening the source, inspect the village Prefab Changes in `scene`.
The 40 nested Draws, ten window Draws and one box Collider all have
Paths starting with HouseA's local id `9057650765bacd2f` (hex). The box
center is approximately (-6.1635, 3.375, 2.9502) and its half extents
are (3.375, 3.375, 2.25).

### Check Village Placement

Select HouseA in a fresh village, pick the Move tool and click **X -0.5** at
`1138,222` and **Z +0.5** at `1367,222` once each. Properties should show
Position **(-0.5, 0, 0.5)**, identity rotation and unit scale. Choose **Grid 1**
from the **View** menu. The orange marker at the center of the grid predicts
**(0, 0, 1)**. Snap rounds local X and Z to the nearest grid intersection,
breaking ties toward positive coordinates and keeping Y.

Click **Snap 1** in the capsule at `416,844` twice. The first click should move
the house and windows together and update Properties immediately. The second
should leave them still. Check that rotation and scale stayed the same,
HouseB stayed put and **Open source Prefab** still shows the original house.
The grid only appears for an editable selection in the village.
