# Forest timing on the M5, 18 December 2026

Does the default Forest tour meet both host timing limits at 1920 × 1080?

**Yes.** The [windowed results](forest-gate-m5-2026-12-18.json) pass both limits with four 2048 shadow cascades and a 150 m shadow distance.
The reduced tier kept its 150 m range. Neither limit required a distance change.

| Host time, p95 | Shadows on | Shadows off | Limit with shadows |
| --- | ---: | ---: | ---: |
| Interpolation + Render_Submit | 1.856 ms | 1.546 ms | 4 ms |
| Frame | 1.914 ms | 1.594 ms | 16.7 ms |

Disabling shadows saved 0.320 ms at p95, or **16.73%** of the shadows-on p95 Frame time.
This estimate compares two runs. Spans measure host work, including Commit. They cannot establish GPU duration or displayed frame rate.

## Tree budget

| Per Frame | Model | Median with shadows | p95 with shadows |
| --- | ---: | ---: | ---: |
| Full trees | 21 | 45 | 51 |
| Reduced trees | 470 | 572 | 621 |
| Impostors | 27k to 47k | 29,294 | 46,917 |
| View triangles, estimate | 3.4 M | 3.63 M | 3.96 M |
| Caster instances across cascades | 600 | 6,426 | 6,606 |
| Shadow triangles across cascades | 4.5 M | 39.62 M | 41.31 M |

Both windowed runs matched all three [selection probe](forest-selection-m5-2026-12-18.md) tier counts on every tour Frame.
The windowed CSV lacks view triangles. The table uses the probe's colour pass counts for that row only.
The counts include both tiers in fades and exclude terrain.

I summed Scatter casters and shadow triangles across tiers and cascades before calculating percentiles.
Each cascade counts a tree separately. Median shadow triangles reached 8.8 times the model.
The control had zero casters and shadow triangles on every tour Frame.
At the corner, Bridge `stats` reported 46 full trees, 601 reduced trees and 46,917 impostors in both runs.

## Capture and checks

The MacBook Pro (Mac17,2) had an Apple M5, 16 GB and Metal.
The build used commit `dda9824abeb198705befb1afcc3a900c71d3371e`.
The operator ran the local capture command on the built-in display.
The [Forest tour](../../examples/forest/README.md#drive-the-tour-over-the-bridge) used windowed Lockstep and Spans.

```sh
roc scripts/build.roc host --release --spans
roc scripts/build.roc inputs --release
roc scripts/build.roc game forest
out="$PWD/docs/evidence/raw/forest-m5/windowed"
mkdir -p "$out"
cp examples/forest/forest.bin "$out/on.bin"
probe=$(mktemp -d examples/m5probe.XXXXXX)
cp examples/forest/main.roc examples/forest/Player.roc "$probe/"
(
  cd "$probe"
  sed -i '' 's/Light.sun(/Light.directional(/' main.roc
  roc build --target=arm64mac --output="$out/off.bin" main.roc
)
python3 "$out/run.py"
```

The local runner and captures stay under `docs/evidence/raw/forest-m5/windowed/`.
The directory `tour-0rm66hsz` holds both CSVs, logs, screenshots, Bridge replies and the summary.
To repeat the capture without the local runner, use these steps for each binary.

1. Start the binary from `examples/forest` with a free `ROCCO_BRIDGE` port, `ROCCO_EXIT_AFTER_FRAMES=20000` and a separate absolute `ROCCO_SPANS_CSV` path.
2. Send `step 120` for warmup.
3. Check the screenshot for a 960 × 540 logical window and a 1920 × 1080 framebuffer.
4. Send `step 2400 --held P`.
5. Check the screenshot dimensions again.
6. Record `stats` and `scene`.
7. Send `quit` to flush the CSV.

Both screenshot pairs confirmed 2× scaling. Both tours ended at step 2,520 at (-960, 40, -960), facing (0, 12, 0).
The two Scenes differed in the light's shadow flag and kept the same light direction and colour.

I excluded paused Frames and the first 120 steps.
Each run retained 2,400 consecutive single-step Frames, 128–2527 with shadows and 134–2533 without shadows.
I summed the relevant Spans per Frame before calculating p95 by linear interpolation with `bench/analyse.py`.
Frame includes all 13 Spans. It excludes timer overhead metadata and worker job time.
