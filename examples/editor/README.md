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
2. Click **Open source Prefab** to inspect `prefab/house_a` by itself.
   The windows belong to the village and stay there.
3. Click **Back to village** to reopen the village with no selection.

This view is read-only. Selecting a Group and opening its source leave
both files unchanged.

Run `roc test examples/editor/main.roc` to check loading, selection and
navigation. To capture the same interaction with the [Bridge](../../guide/bridge.md),
use the default 1280 by 720 window. Step twice with the pointer at
`87,112`, then tap Left there. Step once at `1140,321`, then tap Left
there. The Bridge drives only the Editor during this check.
