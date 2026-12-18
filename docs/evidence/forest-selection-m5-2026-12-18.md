# Forest selection on the M5, 18 December 2026

How many tree triangles does the host select on the Forest tour?

**The M5 timing gate remains open.** The release host could not open the Bridge listener or use a display.
Core Graphics returned no main display. Metal returned no default device.
The windowed run produced no Spans CSV.
The Headless probe below measures selection only. It cannot establish either p95 time or the shadow share of Frame time.

## Tree budget

The [summary](forest-selection-m5-2026-12-18.json) covers 2,400 consecutive Frames per run after 120 warmup Frames.
Each Frame ran one step. Each run ended at the corner at (-960, 40, -960).

| Default settings | Model | Median | p95 |
| --- | ---: | ---: | ---: |
| Full trees | 21 | 45 | 51 |
| Reduced trees | 470 | 572 | 621 |
| Impostors | 27k to 47k | 29,294 | 46,917 |
| View triangles | 3.4 M | 3.63 M | 3.96 M |
| Caster instances across cascades | 600 | 6,426 | 6,606 |
| Shadow triangles across cascades | 4.5 M | 39.62 M | 41.31 M |

The median shadow count reached 8.8 times the model.
The last cascade alone selected a median of 24.59 M triangles.
The host tests groups of trees against each cascade. One tree can contribute to several cascades.

## Distance trials

I chose 100 m for each trial. The example keeps its original settings.

| Run | Reduced until | Shadows | Median view triangles | Median shadow triangles |
| --- | ---: | ---: | ---: | ---: |
| selection | 150 m | 150 m | 3.63 M | 39.62 M |
| off | 150 m | Off | 3.63 M | 0 |
| reduced | 100 m | 150 m | 2.03 M | 39.62 M |
| short | 100 m | 100 m | 2.03 M | 25.49 M |

Disabling shadows preserved the view count on every Frame.
Reducing the mesh range alone saved view triangles. Impostors cannot cast, so the shadow pass still selects a mesh.

## Method

I used a MacBook Pro (Mac17,2), Apple M5, 16 GB, at commit `206d18478270007b0c0c1c1d8b1ca04e53cb7438`.
The example requested a 960 × 540 high-DPI window, four cascades and a 2048 shadow map.
Headless used the 16:9 aspect ratio without a framebuffer.

I copied `engine` to `forest_probe` for a temporary release host.
The probe pressed P at step 121 and marked the impostor atlases ready using full mesh bounds.
It ran the pass selection code with empty GPU callbacks.
It counted two triangles per impostor and multiplied each colour part's index count by its instance count divided by three.
These counts include both tiers during fades. They exclude terrain.

For each Frame, I summed `scatter_casters_*` and `scatter_shadow_triangles_*` separately across tiers and cascades.
I used `scatter_points_0` through `scatter_points_2` for view counts.
I calculated percentiles by linear interpolation after summing each Frame.

The local folder `docs/evidence/raw/forest-m5/` holds the probe patch, four CSV files, logs and `summarize.py`.
I used these commands for the baseline after copying and patching the host.

```sh
roc scripts/build.roc inputs --release
odin build forest_probe -build-mode:static -out:platform/targets/arm64mac/libhost.a -o:speed -define:ROCCO_SPANS=true -vet -strict-style
roc scripts/build.roc game forest
cd examples/forest
ROCCO_HEADLESS=1 ROCCO_EXIT_AFTER_FRAMES=2520 \
  ROCCO_SPANS_CSV=../../docs/evidence/raw/forest-m5/selection.csv ./forest.bin
```

For `off`, I replaced `Light.sun` with `Light.directional` in a game copy.
For `reduced`, I used the original light and changed the second tier in all four LOD files.
For `short`, I also changed `Scene.shadow.distance`.

These commands reproduce the variants from the repository root with the same probe host.
Use a fresh output directory for a repeat measurement.

```sh
out="$PWD/docs/evidence/raw/forest-m5"
cp -R examples/forest/assets "$out/assets"
mkdir examples/forest_probe
cp examples/forest/main.roc examples/forest/Player.roc examples/forest_probe/
cd examples/forest_probe
export ROCCO_HEADLESS=1 ROCCO_EXIT_AFTER_FRAMES=2520
sed -i '' 's/Light.sun(/Light.directional(/' main.roc
roc build --target=arm64mac --output=./off.bin main.roc
ROCCO_ASSETS=../forest/assets ROCCO_SPANS_CSV="$out/off.csv" ./off.bin

for species in ash aspen oak pine; do
  sed -i '' 's/"until": 150$/"until": 100/' "$out/assets/lods/trees/$species.json"
done
export ROCCO_ASSETS="$out/assets"
ROCCO_SPANS_CSV="$out/reduced.csv" ../forest/forest.bin
sed -i '' 's/Light.directional(/Light.sun(/; s/distance: 150.0/distance: 100.0/' main.roc
roc build --target=arm64mac --output=./short.bin main.roc
ROCCO_SPANS_CSV="$out/short.csv" ./short.bin
cd "$out"
python3 summarize.py
```

## Windowed gate still required

Build the unmodified host with `roc scripts/build.roc host --release --spans`.
Build the release inputs and Forest again.
Use the [Bridge tour](../../examples/forest/README.md#drive-the-tour-over-the-bridge) with a separate Spans CSV per run.
Set `ROCCO_EXIT_AFTER_FRAMES` high enough for paused Frames.
Verify a 1920 × 1080 framebuffer.
Exclude paused Frames and the 120 warmup steps.
Repeat with the directional light.

Compare p95 of the per-Frame sum of Interpolation and Render_Submit with 4 ms.
Compare p95 of the sum of all Frame spans with 16.7 ms.
Exclude timer cost and worker job time.
Report the percentage change in Frame time relative to shadows on.
If either limit fails, repeat the distance trials in the order above.
