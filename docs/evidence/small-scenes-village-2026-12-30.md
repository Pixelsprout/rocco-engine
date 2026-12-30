# Small Scenes in the Assets Pane of the village

Ticket fyul3jca, [ADR 0078](../adr/0078-a-panel-shows-a-small-scene.md).

## Question

What do the pictures and the turning preview cost the Editor in Frame time and
memory? Does the first look at a large Prefab stall it? What does a game with no
Small Scene pay?

## Machine and builds

- Apple M5, 16 GB, macOS 27.2.1, Metal, window 1440 x 900 at 2x.
- Before: commit `2edd7c6`. After: commit `8a4e723`.
- Release host with Spans: `roc scripts/build.roc host --release --spans`, then
  `roc scripts/build.roc editor`.
- CPU time is the sum of the host's Spans of one Frame. GPU time was not measured.
- `footprint -p <process id>` gave the memory.

## Commands

Each run had a Store of its own in `<out>`, and wrote its Spans to a CSV file. The
two runs of the Editor start in `editor/app`. The Driver steps with
`roc scripts/tools.roc bridge --port <port> step 1`, or the same request on one
connection.

```sh
# The village is open, with a Driver.
ROCCO_BRIDGE=<port> ROCCO_STORE=<out>/store ROCCO_SPANS_CSV=<out>/spans.csv \
  ROCCO_EXIT_AFTER_FRAMES=1000000 ./editor.bin ../../examples/village prefab/village

# The first look at the village, on the real clock.
ROCCO_STORE=<out>/store ROCCO_SPANS_CSV=<out>/spans.csv \
  ROCCO_EXIT_AFTER_FRAMES=1500 ./editor.bin ../../examples/village prefab/house_d

# A game with no Small Scene, in bench/draws and bench/ui. The first 120 Frames
# do not count.
ROCCO_HEADLESS=1 ROCCO_SEED=0 ROCCO_EXIT_AFTER_FRAMES=2120 \
  ROCCO_SPANS_CSV=<out>/spans.csv ./draws.bin 1024
ROCCO_LOCKSTEP=1 ROCCO_SEED=0 ROCCO_EXIT_AFTER_FRAMES=600 \
  ROCCO_SPANS_CSV=<out>/spans.csv ./draws.bin 1024
```

The Driver rests the pointer on the list, then turns the wheel by 30 each Frame, and
then drags on the preview. `footprint` ran after each phase, and 4 times a second in
the real-clock run.

## The village is open

`examples/village` with `prefab/village`: 1,219 Draws and five nested Prefabs. A
Driver steps the Editor over the Bridge, 300 Frames in each phase. The preview is
480 x 360 pixels and shows the whole village.

| Phase | Before p50 | p95 | max | After p50 | p95 | max |
| --- | --- | --- | --- | --- | --- | --- |
| Still list | 0.90 ms | 1.03 ms | 1.11 ms | 0.90 ms | 1.04 ms | 1.17 ms |
| Scroll | 0.89 ms | 1.03 ms | 1.11 ms | 0.90 ms | 1.02 ms | 1.05 ms |
| Preview turns | none | none | none | 1.31 ms | 1.47 ms | 1.63 ms |

| Memory footprint | Before | After |
| --- | --- | --- |
| Settled | 2,273 MB | 2,301 MB |
| Just after the six pictures were made | 2,276 MB | 2,510 MB |

A picture that does not change costs nothing measurable. A preview of the whole
village that turns adds 0.4 ms of CPU, all of it in the submit of its Draws.

## The first look at the village

The same project with `prefab/house_d` open, on the real clock, 1,500 Frames. The
Editor then loads the village, with 704 MB of `.glb` files in the project, only to
draw its picture.

| | Before | After |
| --- | --- | --- |
| p50 | 0.26 ms | 0.28 ms |
| p99 | 1.64 ms | 6.23 ms |
| Worst Frame | 8.4 ms | 9.4 ms |
| Peak footprint | 4,065 MB | 4,833 MB |
| Footprint at the end | 1,338 MB | 1,411 MB |

The files decode on the load threads. The worst Frames are uploads, which the host
already limits, and no Frame passed 16.7 ms. The peak is the decoded textures of
the village, which leave again when its picture is ready.

## A game with no Small Scene

`bench/draws` and `bench/ui` at N = 1024, six runs of each binary in turn, median
CPU time of a Frame without the commit.

| Bench | Before | After | Change |
| --- | --- | --- | --- |
| draws, Headless | 103.0 us | 106.0 us | +3.0 us |
| ui, Headless | 413.5 us | 417.8 us | +4.3 us |
| draws, windowed Lockstep | 320.6 us | 316.3 us | -4.3 us |
| ui, windowed Lockstep | 414.3 us | 420.8 us | +6.5 us |

## Limits of the check

- A run with a Driver has no limit of two pictures in one Frame. The real-clock run
  above has it.
- Only macOS with Metal was measured. The picture was also seen in Chrome with
  WebGPU, with `roc scripts/tools.roc screenshot --web inventory`. Windows and Linux
  were type-checked and not run.
