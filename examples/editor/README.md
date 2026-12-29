# Offline village Editor

After building the native host (see [CONTRIBUTING.md](../../CONTRIBUTING.md)),
run these commands from the repository root.

```sh
roc scripts/build.roc game editor
examples/editor/editor_linux.bin
```

On macOS run `examples/editor/editor.bin`. On Windows run
`examples\editor\editor.exe`. The [assets link](assets) points to
`examples/village/assets`. If your checkout does not support symlinks, set
`ROCCO_ASSETS` to the absolute path of that directory before launching.

The Editor loads `prefab/village` and its dependencies in one Pack. The
first load can take a minute. The host expands the Prefab in the Editor's
own Scene. No village game process is needed.

1. Click **HouseA** in the tree. The Group and its local transform appear
   in Properties. The cyan highlight covers the nested house and all ten
   windows authored alongside it in the village.
2. In Properties, use **X**, **Y** and **Z** to move by 0.5 units,
   **Yaw** to turn by 15 degrees about local Y, and **Scale** to change
   all three scale components by 0.125. Scale stays positive. Rotation
   is shown as a quaternion in XYZW order. The house and windows use
   village coordinates, so turning and scaling pivot around the Group
   origin at the village origin.
3. Select another Group to see HouseA without its highlight. Its edits
   stay in the preview.
4. Select HouseA and click **Open source Prefab** to inspect the original
   `prefab/house_a` by itself. The windows belong to the village.
   **Back to village** clears selection and keeps your edits.

Edits last until you close the Editor. Neither Prefab file changes.

## Repeat the placement check

Run `roc test examples/editor/main.roc` for the pointer and Scene tests.
For the real village, use the [Bridge](../../guide/bridge.md) with the
default 1280 by 720 window. For each row, step with the pointer at the
given coordinates, then tap Left there. Use two steps before the first tap
to let the Pack load.

| Button | Pointer | Result |
| --- | --- | --- |
| HouseA | `87,112` | Position (0, 0, 0), identity rotation, unit scale |
| X + | `1180,160` | Position (0.5, 0, 0) |
| Yaw + | `1180,355` | Rotation (0, 0.131, 0, 0.991) |
| Scale + | `1180,458` | Scale (1.125, 1.125, 1.125) |
| Open source Prefab | `1140,558` | Original house without the village windows |

Before opening the source, inspect the village Prefab Changes in `scene`.
The 40 nested Draws, ten window Draws and one box Collider all have
Paths starting with HouseA's local id `9057650765bacd2f` (hex). The box
center is approximately (-6.1635, 3.375, 2.9502) and its half extents
are (3.375, 3.375, 2.25).

### Check Village Placement

Select HouseA in a fresh village and click **X -** and **Z +** once.
Properties should show local XYZ **(-0.5, 0, 0.5)**, identity rotation and
unit scale. Choose **Grid 1**. The orange marker at the center of the
cyan grid predicts **(0, 0, 1)**. Snap rounds local X and Z to the nearest
grid intersection, breaking ties toward positive coordinates and keeping Y.

Click **Snap** twice. The first click should move the house and windows
together and update Properties immediately. The second should leave them
still. Check that rotation and scale stayed the same, HouseB stayed put
and **Open source Prefab** still shows the original house. The grid only
appears for an editable selection in the village.
