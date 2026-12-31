# Forest

Prepare the pinned tree bundle and generate the terrain and Scatter from the repository root.

```sh
sh scripts/toolchain.sh run roc scripts/tools.roc forest-assets
roc scripts/build.roc game forest
roc scripts/tools.roc screenshot forest /tmp/forest.png
```

Start the game from its own directory.

```sh
cd examples/forest
./forest.bin
```

The game starts in flight above the centre of the forest.

| Key | Action |
| --- | --- |
| W, A, S, D | Move relative to the Camera. |
| Arrow keys | Turn or tilt the Camera. |
| E, Q | Rise or descend in flight. |
| F | Switch between walk and flight. During the tour, switch to manual flight. |
| P | Start the tour at the centre. |

## Drive the tour over the Bridge

Start the game with `ROCCO_BRIDGE=7878 ./forest.bin` from `examples/forest`.
Run these commands from the repository root.

```sh
roc scripts/tools.roc bridge --port 7878 --wait 60 step 120
roc scripts/tools.roc bridge --port 7878 step 2400 --held P
roc scripts/tools.roc bridge --port 7878 scene
roc scripts/tools.roc bridge --port 7878 stats
roc scripts/tools.roc bridge --port 7878 quit
```

The first request lets the Packs load. The second request runs the 1.8 m eye-height walk through the centre and the 40 m flight. The Camera stops at the northwest corner and looks at the centre.

The default 960 × 540 window uses high DPI. Pass `--full-hd` for a 1920 × 1080 window with high DPI off. Pass `--no-shadows` to turn off the sun's shadow, which is most of the GPU work. CI uses it for the web page.

See the [asset preparation guide](tools/README.md) and [tree sources](assets/meshes/README.md).

The [M5 selection report](../../docs/evidence/forest-selection-m5-2026-12-18.md) compares tree and shadow counts with the budget.

The [M5 timing report](../../docs/evidence/forest-gate-m5-2026-12-18.md) gives the windowed results with and without shadows.
