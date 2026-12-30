# Benchmarks

This document states how rocco measures its CPU time per Frame. It gives
every step that a reader needs to repeat a run and check a number.

The main question is the cost of the Seam: the price of a pure game behind
the Game calls, with a new Scene from every fixed step. The second question
is capacity: how far each axis scales before a Frame misses its budget.

The terms Lockstep, Headless, Bench game, Odin twin, Span and Args have the
meanings in [GLOSSARY.md](../../GLOSSARY.md).

## Results

- Reference result directory:
  [`bench/results/2026-10-21-intel-r-core-tm-i7-9700f-cpu-3-00ghz/`](../../bench/results/2026-10-21-intel-r-core-tm-i7-9700f-cpu-3-00ghz/),
  at commit `e1eb378`.
- Reference headline before rigid instancing: N = 8,192 on the reference machine. The p99 Frame CPU time
  of `mixed` is 12.8 ms at N = 8,192 and 25.7 ms at N = 16,384. See
  `headline.txt` in that directory.

The reference PC headline needs a new full sweep after rigid instancing.
The local Mac comparison below tests three sizes and does not replace that reference.

The first reference run, at commit `a8fd5c0`, gave N = 4,096. The grid of
ADR 0005 then cut the `queries` Span of `colliders` from 15.5 ms to 1.1 ms at
N = 16,384. Git history keeps that run's summaries. At that reference point,
`render_submit` took the largest part of the `mixed` Frame.

The reference run comes before Milestone 22, which made the 3D Scene a tree.
On an Apple M5, Headless and Lockstep, the first tree walk raised the
`interpolation` median of `draws` by about 8% at N = 1,024 and N = 16,384,
and the `queries` median of `colliders` by about 9%. A root Draw or
Collider now skips the walk. The `interpolation` median of `draws` is then
within 1% of the flat list before the tree, at N = 1,024 and N = 16,384.
The `queries` median of `colliders` stays 4% to 7% above it, for the copy
of each Collider into the list that the search reads. The next reference
run includes the tree.

The section "Reference run" tells how to make these results. An earlier
directory, `bench/results/2026-10-19-apple-m5/`, held a sweep made on battery
power with other programs running. Its numbers were noise, so it is deleted.

### Rigid instancing and camera culling, 2026-11-05

The paired Mac run compares commit `2502881` with rigid instancing and camera culling.
Both hosts use pinned Odin `902106f`, `-o:speed`, `ROCCO_SPANS=true`, `-vet`, and `-strict-style`.
The Roc compiler is `nightly-2026-10-11-7d256b9`.
The machine is an Apple M5 with 16 GB RAM, on AC power with Low Power Mode off.
The run uses 960 × 540 physical pixels, 4x MSAA, a 2048 shadow map, and one cascade.
Lockstep disables vsync and uses Seed 0.

Each configuration uses three processes with 120 warmup Frames and 600 measured Frames each.
Each baseline/candidate pair alternates its order.
Every process uses `taskpolicy -a` with the same final binary for its variant.
The archive retains all 21,600 measured samples and 4,320 warmup Frames.
Each table statistic pools 1,800 measured Frames per variant and configuration.
The report also retains each process median and the spread.
Render submission includes camera culling, batch construction, instance upload, uniforms, and native submission.

| Game | N | Median submission, baseline → candidate | Median µs per Draw, baseline → candidate | Two-step CPU estimate p99, baseline → candidate |
| --- | ---: | ---: | ---: | ---: |
| draws | 64 | 55.08 → 40.08 µs | 0.861 → 0.626 | 0.142 → 0.127 ms |
| draws | 1,024 | 460.23 → 181.38 µs | 0.449 → 0.177 | 0.703 → 0.404 ms |
| draws | 16,384 | 7.89 → 3.01 ms | 0.481 → 0.184 | 12.11 → 7.28 ms |
| mixed | 64 | 152.63 → 59.37 µs | 2.385 → 0.928 | 0.341 → 0.850 ms |
| mixed | 1,024 | 1.96 → 0.39 ms | 1.919 → 0.386 | 2.772 → 2.987 ms |
| mixed | 16,384 | 33.51 → 6.99 ms | 2.045 → 0.427 | 42.50 → 15.67 ms |

At N = 16,384, median submission decreases by 62% for draws and 79% for mixed.
The mixed CPU span total p95 decreases from 39.88 to 13.02 ms.
The span total includes cluster construction.
The two-step estimate uses the existing benchmark formula, including cluster construction once per Frame.
The largest tested mixed size is 16,384, with a 15.67 ms p99 estimate.
Intermediate sizes remain unmeasured in this local comparison.
The PC reference headline remains 8,192 until its full sweep runs again.

Unrelated user processes remained active.
The final snapshot records vitest at 98% CPU, an existing engine at 33%, and stage at 20%.
No process was stopped for these measurements.
Small mixed workloads have worse tails in this run despite lower median submission cost.
These results show CPU work under contention.
They do not measure GPU work or real-clock pacing.
They do not establish final village or PC acceptance.

An earlier implementation increased submission cost at N = 1,024 and N = 16,384.
Its 9,000 measured samples remain in the archive under `exploratory/`.
The final implementation reuses batch scratch, caches compatible runs, and shares colour parameters.
The scratch test peaks at 11,696,448 bytes for 32,768 Draws and four shadow cascades.
The arena returns to zero used bytes after each of its 15 pipeline calls.

The [CPU report](../evidence/rigid-instancing-cpu-2026-11-05.json) includes percentiles, process medians, spread, machine data, commands, and binary hashes.
The [raw sample archive](https://github.com/Pixelsprout/rocco-engine/blob/82b7b17d93495131d079de8e46470b402fed09a7/docs/evidence/rigid-instancing-cpu-2026-11-05.tar.gz) includes every CSV, log, protocol, and measurement script.
The [Metal report](../evidence/rigid-instancing-metal-2026-11-05.json) records all 22 example/tutorial comparisons and Surface checks.
Eighteen screenshots match exactly after 60 Bridge steps.
Three differ by at most one byte in six channels or fewer.
The village mean difference is 0.00124 per RGB channel, with no visible difference in the inspected comparison.
The Surface fixture covers compatible transforms and tints, separate Draw phases, and a rigid-only shader.
Metal passes locally.
OpenGL and D3D11 execution remain pending CI.

### The light list per Draw

A per-Draw light list, since replaced by ADR 0033, moved the lights from
the frame to each Draw. These runs
measure its CPU cost. Apple M5 (Mac17,2), macOS 26.5.1, on AC power,
2026-10-31, windowed Lockstep, 5 processes per N. Before: commit `8dcf0b1`.
After: commit `1eee26a`. Both ran before a rebase that changed no renderer
code. These runs compare before and after on one
machine. They are not a reference run. The Mac was shared with other work,
so the rows below N = 16,384 have process medians that differ by up to 1.9
ms, and their changes in either direction are mostly noise.

| Game | N | render_submit median before | after | Frame budget p99 before | after |
|---|---|---|---|---|---|
| draws | 1024 | 909 us | 1241 us | 2.81 ms | 2.87 ms |
| draws | 4096 | 2309 us | 2372 us | 3.68 ms | 6.24 ms |
| draws | 16384 | 4194 us | 4246 us | 6.22 ms | 6.41 ms |
| lights | 8 | 1276 us | 930 us | 2.81 ms | 2.96 ms |
| lights | 40 | 1557 us | 1387 us | 2.92 ms | 3.28 ms |
| lights | 128 | 1367 us | 1607 us | 3.13 ms | 4.13 ms |
| lights | 512 | 1813 us | 2404 us | 4.05 ms | 3.65 ms |
| mixed | 1024 | 1017 us | 1399 us | 4.34 ms | 4.43 ms |
| mixed | 4096 | 1224 us | 1844 us | 5.13 ms | 7.45 ms |
| mixed | 16384 | 4779 us | 5063 us | 10.13 ms | 10.56 ms |

- `draws` has one Sun and no Point light, so it shows the cost of the larger
  fragment block alone. At N = 16,384, where the 5 process medians agree
  within 41 us, `render_submit` rises by 52 us, about 1%. `mixed` at N =
  16,384 rises by 284 us, about 6%: its 2 Point lights are tested against
  every Draw.
- `lights` at N = 512 tests 512 Point lights against each of 1,536 Draws.
  Four of its five process medians rise from about 1,810 us to about
  2,560 us. That is about 1 ns per Draw per Point light. The table's
  median, 2,404 us, includes the fifth process at 1,534 us.
- The selection runs in the `render_submit` Span.

### Clustered Point lights

[ADR 0033](../adr/0033-clustered-forward-lights.md) replaces per-Draw Point selection with a CPU cluster build.
The renderer also reuses equal Material uniforms and unchanged mesh bindings until its pipeline changes.
The CPU target passes in three paired runs with explicit macOS application resource policies.
Runs with inherited agent policies remain unstable.
Both sets remain below for comparison.

The run used Apple M5, Mac17,2, 16 GB RAM, macOS 26.5.1, AC power, and Low Power Mode off.
Both binaries used release backend libraries and an Odin release host with Spans.
Each process ran windowed Lockstep at 960 by 540 physical pixels, MSAA 4, and seed zero.
The Sun used one 2048-pixel shadow cascade.
Each process discarded 120 warmup Frames and measured the next 1,000 Frames.
The runs alternated old-eight and clustered-256 processes, with one second between processes.
The benchmark retains its fixed 1,024 floor tiles and adds one orb Draw per Point.
Thus, the candidate also submits 248 more Draws.

The table adds `cluster_build` and `render_submit` for each measured Frame before calculating percentiles.
The old build has no `cluster_build` column.
Each row has equal weight: exactly 1,000 measured Frames per process.
No pooled statistic replaces the process results.

| Process pair | Old 8 median | Clustered 256 median | Old 8 p95 | Clustered 256 p95 |
| --- | --- | --- | --- | --- |
| 1 | 403 us | 1,602 us | 2,600 us | 2,263 us |
| 2 | 422 us | 1,823 us | 2,673 us | 2,280 us |
| 3 | 406 us | 328 us | 419 us | 338 us |
| 4, requested quiet window | 402 us | 338 us | 416 us | 2,226 us |
| 5, requested quiet window | 1,768 us | 320 us | 2,676 us | 335 us |

The first three pairs shared the Mac with other work.
A requested quiet window covered the last two pairs, but long stalls remained.
The candidate's fast processes cost less than the old eight-light process.
Two candidate processes remain slower by their medians, and the fourth has a large p95 spike.
These results establish neither a stable target pass nor a stable regression.
No GPU timing or real-clock pacing claim comes from these CPU Spans.
The final shader moves Sun comparison samples outside the varying cluster loop after these CPU measurements.
The controlled experiment below measures that final build.

The slow mode also affected interpolation, UI layout, and cluster construction.
A requested quiet window did not remove it.
The next experiment launched both owned processes through `taskpolicy -a`, which selects macOS application resource policies.
It changed no global settings or unrelated processes.
The experiment kept the same warmup, measured Frame count, release libraries, and one-second cooldown.
The third pair reversed launch order.

| Application-policy pair | Old 8 median | Clustered 256 median | Old 8 p95 | Clustered 256 p95 | Old 8 p99 | Clustered 256 p99 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 400 us | 317 us | 431 us | 336 us | 445 us | 349 us |
| 2 | 397 us | 319 us | 417 us | 340 us | 433 us | 349 us |
| 3, candidate first | 397 us | 320 us | 416 us | 337 us | 432 us | 348 us |

All three candidate medians, p95s, and p99s are lower than their paired baseline.
This satisfies the milestone's CPU comparison under the stated application-policy launch.
It does not establish GPU performance or real-clock pacing.
The policy result supports an inherited scheduling-policy explanation for the earlier stalls.
It does not identify the exact operating-system mechanism.

For each binary, run this command from `bench/lights`, with `N` set to 8 or 256:

```sh
ROCCO_LOCKSTEP=1 ROCCO_EXIT_AFTER_FRAMES=1120 ROCCO_SEED=0 \
ROCCO_NO_GAMEPADS=1 ROCCO_SPANS_CSV=/absolute/path/run.csv \
taskpolicy -a /absolute/path/lights.bin N
```

[The evidence JSON](../../bench/results/2026-11-05-apple-m5/clustered-lights.json) records every process, p99, build flags, binary checksums, and machine data.
It links every compressed raw CSV with its checksum.
The evidence preserves five uncontrolled pairs, three application-policy pairs, and four excluded exploratory runs.
The baseline source is the recorded `baseline_commit`; the candidate uses this change's renderer cache and clustered lighting.

To repeat the standard benchmark, build the recorded baseline commit in a separate checkout.
Run `roc scripts/build.roc bench lights 8 --windowed` there.
Run `roc scripts/build.roc bench lights 256 --windowed` in the candidate checkout.
The standard command measures 2,000 Frames in five processes after 120 warmup Frames.
Use the same release libraries, window, power state, and idle machine for both runs.

The native Metal check uses `roc examples/clustered-lights/checks/cluster_check.roc build/bridge-check/clustered.png`.
It checks 200 lamp contributions on one tiled floor Draw across four views, including camera and light movement.
It also checks exact paused screenshot reproduction and a clean graphics log.
The local check passed all 800 floor probes on 2026-11-05.
CI runs the same check on Metal, GL, and D3D11.
Those CI results remain separate from this local evidence.

The integration merge retains the per-Draw casting gate and placed MASK part counts.
Both merged engine suites passed 774 tests, including Spans, vet, and strict style checks.
The merged Metal fixture passed all 800 probes and exact paused replay checks.
The merged MASK example also built and rendered at fixed step 120.
The agent inspected both examples, and both processes exited successfully without graphics errors.
[CI run 41959704344](https://github.com/Pixelsprout/rocco-engine/actions/runs/41959704344) passed the fixture on Metal, GL, and D3D11.
Each backend passed all 800 probes, four views, paused replay, camera movement, and lamp movement.
The processes exited successfully without graphics errors.
Later benchmark checks failed because explicit Draw records lacked the new casting field.
Commit `43dd7e2` repairs those records and passes all benchmark checks.
That later failure does not change the recorded native lighting results.

### Bloom in the glow example

These runs give one reference for the cost of bloom. They are not a gate
and not a reference run. Apple M5 (Mac17,2, 10-core GPU), macOS 26.5.1, on
AC power, 2026-11-04. The Mac was shared with other work: the 1-minute load
average was about 4. `examples/glow` ran in windowed Lockstep at its default
960 by 540 window, which is a 1920 by 1080 drawable on this Retina display.
Bloom on is glow as committed, with a `strength` of 0.2. Bloom off is the
same build with `bloom: Bool.False` in `init`, so the `strength` is 0 and
the host runs no bloom pass.

The GPU time comes from a Metal System Trace of 1,200 Frames, not from the
Spans. Build the release host with Spans first, as "Build flags" says,
because the trace sets `ROCCO_SPANS_CSV`:

```sh
cd examples/glow
xcrun xctrace record --template 'Metal System Trace' --time-limit 12s \
  --output glow.trace --env ROCCO_LOCKSTEP=1 --env ROCCO_EXIT_AFTER_FRAMES=1200 \
  --env ROCCO_SPANS_CSV=$PWD/glow.csv --launch -- ./glow.bin
xcrun xctrace export --input glow.trace \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="metal-gpu-intervals"]'
```

In the exported table, take the rows of `glow.bin` after its first 120
frames. The GPU time of one encoder in one frame is the union of its Vertex
and Fragment intervals. The GPU frame time is the union of all the frame's
intervals. Each row below is the median over about 1,070 frames, in two
traces of each build.

| Bloom | Encoders per frame | GPU frame time median | p95 | The 11 bloom encoders |
|---|---|---|---|---|
| off | 3 | 2.61 to 2.85 ms | 6.4 ms | none |
| on | 14 | 2.67 ms | 6.1 ms | 0.74 ms |

- Bloom off has 3 encoders: the Main pass, the Post pass and the copy of
  the frame to the window. The 11 bloom encoders are the prefilter into the
  960 by 540 mip (0.30 ms), 5 downsamples and 5 upsamples. The last
  upsample, into the 960 by 540 mip, takes 0.15 ms.
- The GPU frame time does not rise with bloom on. At 120 Frames a second
  the GPU is mostly idle and lowers its clock. With the bloom passes it runs
  faster, and the Main pass drops from about 1.7 ms to 1.3 ms. So the 0.74 ms
  is the better measure of the bloom work, at that clock.
- The Spans measure the CPU side. Each build ran 3 times in windowed
  Lockstep with `ROCCO_EXIT_AFTER_FRAMES=2120`, and `bench/realclock.py`
  dropped the 120 warmup Frames. The `render_submit` median rose from 12 to
  21 us with bloom off to 66 to 229 us with bloom on. Its p99 rose from 95 to
  112 us to 423 to 446 us. The spread comes from the shared Mac.
  The rise is the CPU cost of the 11 extra passes.

## What the numbers do not claim

- **No comparison with other engines.** A fair comparison needs the same
  game, written well in each engine, on the same machine, with the same
  render work. A port written by one author measures the port, not the
  engine. Engines also put work in different places: one engine does work in
  a worker thread, and another engine does the same work on the GPU. A single
  number hides that difference. The Odin twins are the control instead. They
  run the same logic, with the same Model layout, through the same run loop
  with no Roc, so the difference
  is the cost of the Seam and of Roc.
- **No GPU time.** The Spans measure CPU time only. `render_submit` and
  `commit` measure the CPU cost of the sokol calls, not the GPU work. The
  one GPU number, in "Bloom in the glow example", comes from a Metal System
  Trace on one Mac.
- **No CI timing.** On macOS, CI runs each bench game once at N=64 as a
  smoke test. On Linux and Windows, CI runs `model-size` and
  `model-size-twin` once at N=64. CI runners share their hardware, so CI
  makes no timing claims.
- **No macOS numbers yet.** The harness runs on macOS with the same
  protocol. The first results come from the Windows reference machine in
  "Hardware rules".

## Run modes

| Mode | How to set it | Fixed steps per Frame | Window and GPU |
|---|---|---|---|
| Real clock | the default | 0 or more, from the wall clock | yes |
| Lockstep | `ROCCO_LOCKSTEP=1` | exactly 1 | yes, vsync off |
| Headless | `ROCCO_HEADLESS=1` with `ROCCO_EXIT_AFTER_FRAMES` | exactly 1 | no |

In the real clock mode, a slow Frame runs more fixed steps in the next
Frame, so the work changes with the measurement. Lockstep and Headless give
each run the same work.

Lockstep turns vsync off on each backend:

- Metal: the engine sets `disable_display_sync`. CADisplayLink still calls
  `frame_cb` once per display refresh. A windowed Lockstep run therefore
  takes about Frames / refresh rate seconds.
- GL: the engine uses a swap interval of 0.
- D3D11: the engine presents with `DXGI_PRESENT_DO_NOT_WAIT`, so the display
  does not pace a windowed Lockstep run.

The wait between Frames is outside every Span, so it does not change the
Span times. On Metal, sokol waits in the first `begin_pass` of a Frame for a
free in-flight frame. It also waits in the Main `begin_pass` for the
swapchain drawable. The `render_submit` Span leaves out each `begin_pass`
call, so it does not hold these waits. On GL and D3D11, the present runs
after `frame_cb` returns, so it is outside every Span.

Headless renders nothing, so its `render_submit` and `commit` Spans are
zero. It still runs the interpolation and the UI layout. The game still gets
its Queries answered and gets `loaded` with the Manifest.

## Spans

A Span is a pair of clock reads around one named section of a Frame. A host
built with `host --spans` or `host --release --spans` has Spans. Without the
define `ROCCO_SPANS`, the Span calls compile to nothing.

The host writes the Spans to the CSV file in `ROCCO_SPANS_CSV` at exit. The
first row is a header. Then each Frame has one row: the Frame number, the
fixed steps in the Frame, one column per Span in microseconds,
`span_cost_us`, `upload_peak_bytes`, the most Load job memory that
waited for its upload in the Frame, and `load_jobs_us`. `load_jobs_us` is
how long the Load jobs ran whose results the Frame's upload pass took. The
jobs run on workers, or with `ROCCO_LOAD_WORKERS=0` inside `upload`, so
`load_jobs_us` is not a Span. No Frame total adds it, and a summary gives
its statistics apart from the Spans.

A Spans host stops at startup with exit code 1 if `ROCCO_SPANS_CSV` or
`ROCCO_EXIT_AFTER_FRAMES` is not set. The host reserves one row per Frame of
the limit, so the Spans do not allocate during a run. If the CSV does not
write, the host exits with code 1.

| Span | Runs | Measures |
|---|---|---|
| `upload` | per Frame | the upload pass: the uploads, and the Load jobs when `ROCCO_LOAD_WORKERS=0` |
| `input` | per fixed step | the copy of Input into Roc |
| `step` | per fixed step | the game's `step` |
| `commands` | per fixed step | Command execution and the decref of the Commands |
| `view` | per fixed step | the game's `view` |
| `prefab_expand` | per fixed step | the expansion of each placed Prefab into a Group of its nodes |
| `queries` | per fixed step | the collision search and the Queries |
| `query_results` | per fixed step | the copy of the QueryResults into Roc |
| `interpolation` | per Frame | the Pairing and the interpolation of the Scene |
| `ui_layout` | per Frame | Clay layout and the quad build |
| `render_submit` | per Frame | the shadow pass and the Main pass, one draw call per Draw, the sky and the UI submit, without the `begin_pass` calls |
| `commit` | per Frame | `sg.commit` |

A per-step Span sums over the fixed steps of its Frame.

### The error in a Span

- On Windows, the Span clock is `QueryPerformanceCounter`. On the reference
  machine it ticks every 100 ns (10 MHz). So a median under 1 us is correct
  to about +/-0.1 us.
- On the Mac, the clock ticks every 41.67 ns (24 MHz), and one clock read
  costs about 28 ns. A median under 1 us is correct to about +/-0.04 us.
- A Span that is shorter than one tick can read 0.
- `span_cost_us` is the mean time that one Span adds. The host measures it
  once at startup, over 100,000 Span closes, and writes it on every row. Each
  summary copies it. Test runs gave 0.011 to 0.013 us on the reference
  machine and 0.011 to 0.030 us on the Mac. Compare a small Span with it
  before you quote the Span.

## Build flags

A bench run uses a true release build:

| Part | Command | Flags |
|---|---|---|
| Host | `roc scripts/build.roc host --release --spans` | `odin build engine -build-mode:static -o:speed -define:ROCCO_SPANS=true -vet -strict-style` |
| sokol and Clay | `roc scripts/build.roc inputs --release` | the release sokol archives |
| Roc bench game | `roc build` in `bench/<game>/` | Roc's default, `--opt=speed` |
| Odin twin | `odin build bench/<game>-twin` | the host's target flags (`-no-crt -no-thread-local` on Windows), then `-o:speed -define:ROCCO_SPANS=true -vet -strict-style`, one executable with the engine and no Roc app |

- The release host has no `-debug`, so `ODIN_DEBUG` is false.
- The release host has no host tracking allocator. Only a local host, a debug host or
  `host --release --track-alloc` has it.
- `bench/analyse.py` and the chart scripts refuse a summary from a debug
  build. Each summary records the build flags and `odin_debug`.

### The Roc heap

The Roc heap stores the size of each block in a header before the block.
Realloc reads the old size from the header and resizes the block in the
backing allocator, in place when it can. An A/B comparison chose this version
over the allocation map, and the map version is deleted. Each summary records
`"roc_heap": "header"`.

The A/B results come from the Roc heap micro benchmark, `bench/roc-heap/`,
with `-o:speed`:

| Micro benchmark | Allocation map | Size header |
|---|---|---|
| One alloc and free pair | about 50 ns | about 15 ns |
| 12 doubling reallocs, 16 B to 64 KiB | 1.7 to 2.0 us | 0.98 us |
| 255 reallocs of +16 B, to 4 KiB | 24 to 25 us | 4.6 us |

The Model size bench game makes 2 allocs and no reallocs per step. So only
the micro benchmarks show the realloc gain. In the Model size sweep, the size
header was faster at N <= 512 (0.12 us against 0.21 us at N=64) and equal
within the noise above. That sweep ran with other programs on the machine.

#### Run the Roc heap micro benchmark

The micro benchmark calls `roc_alloc`, `roc_dealloc` and `roc_realloc`
directly, with no game and no window. It prints 3 rounds of ns per alloc and
free pair and us per realloc list. To run it on the current Roc heap:

```sh
odin run bench/roc-heap -o:speed -out:build/roc-heap
```

To repeat the A/B, use commit `78ae3bd`. That commit has both versions,
chosen with `-define:ROCCO_ROC_HEAP=map` or `header`:

```sh
git worktree add ../rocco-ab 78ae3bd
cd ../rocco-ab
git submodule update --init
mkdir -p bench/roc-heap build
git show main:bench/roc-heap/main.odin > bench/roc-heap/main.odin
odin run bench/roc-heap -o:speed -define:ROCCO_ROC_HEAP=map -out:build/roc-heap-map
odin run bench/roc-heap -o:speed -define:ROCCO_ROC_HEAP=header -out:build/roc-heap-header
```

No chart shows the Roc heap, because only one Roc heap version remains.

## Bench games

Each bench game reads N from its first Arg and stops if N is missing or not a
positive integer. The Roc bench games share this code, the random generator
and their test helpers in the package `bench/shared/`. Each bench game uses the Seed for its randomness, so a run
is repeatable. Each bench game changes one axis. The bench games live in
`bench/`, outside `examples/`, so `roc scripts/tools.roc run-games`, `roc scripts/tools.roc test`
and `roc scripts/tools.roc screenshot` do not run them. `sh bench/check.sh` runs `roc check` and
`roc test` on each bench game and `odin test` on each Odin twin.

| Bench game | Axis | Mode | What stays fixed |
|---|---|---|---|
| `model-size` | N entities moved by ordinary Roc list code | Headless | 100 Draws |
| `model-size-tuned` | the same, with a `step` that keeps the entity list unique and walks it once | Headless | 100 Draws |
| `model-size-twin` | the Odin twin of `model-size` | Headless | 100 Draws |
| `empty-step` | the Model of `model-size` with a `step` that returns the Model unchanged: the lower limit of the Seam | Headless | 100 Draws |
| `colliders` | N moving Colliders | Headless | 8 raycasts, 8 overlaps, one ContactsOf; 4 square units per Collider |
| `colliders-twin` | the Odin twin of `colliders` | Headless | as `colliders` |
| `draws` | N moving primitive cubes, one Draw each | windowed Lockstep | one Sun with shadows; the cubes stay in a fixed square |
| `ui` | N Panel and Text elements; one lit cell moves each step | windowed Lockstep | no Draws |
| `mixed` | all axes, see "The headline figure" | windowed Lockstep | 4 Lights and the fixed Queries |
| `lights` | N Point lights, each beside a glowing orb, drifting over a floor | windowed Lockstep | 1,024 floor tiles, one dim Sun with shadows, one Ambient |
| `prefabs` | N still primitive cubes from `prefab/grid-N`, as N root Draws built in `view`, the same Draws kept in the Model, or one Prefab that expands into N Draws; the second Arg picks the mode | windowed Lockstep | one Sun with shadows; N is 1500 or 20000, the sizes with a grid file |

The reference run does not include `lights`. Run it with explicit N, such as
`roc scripts/build.roc bench lights 8 40 128 512 --windowed`.

The reference run does not include `prefabs` either, because it needs a
second Arg. Run it by hand:

1. Run `roc scripts/build.roc host --release --spans`.
2. In `bench/prefabs`, run `roc build --opt=speed --output=prefabs.bin main.roc`.
3. In `bench/prefabs`, run
   `ROCCO_LOCKSTEP=1 ROCCO_EXIT_AFTER_FRAMES=720 ROCCO_SPANS_CSV=out.csv ./prefabs.bin 20000 prefab`.
   Run it again with `draws` and `kept` in place of `prefab`.

If the binary is in another folder, set `ROCCO_ASSETS` to `bench/prefabs/assets`.

The golden files keep each pair of games equal:

- `bench/model-size/positions.golden` holds the positions after 600 steps at
  Seed 7 and N=100. `model-size` and `model-size-twin` check against it.
- `bench/model-size/model.golden` holds the full Model at the same point.
  `model-size` and `model-size-tuned` check against it.
- `bench/colliders/colliders.golden` holds the Colliders after 600 steps at
  Seed 7 and N=100. `colliders` and `colliders-twin` check against it.

`draws` and `mixed` set the draws capacity of their Launch to N
(`Bench.draws_for_n` in `bench/shared/`). So the renderer reserves its
uniform buffer and the Pairing map for all N Draws, and the Draws curve has no
step. In the reference run, `interpolation` stays at 0.11 to 0.12 us per Draw
from 1,024 to 16,384 Draws.

## Protocol

`roc scripts/build.roc bench <game>[,<game>...] [n...] [--windowed]` builds
and runs one sweep of one or more bench games. With no `n`, the sweep uses
N = 64, 128, 256, ..., 16,384. With `n`, it uses only the N given. For
example, `roc scripts/build.roc bench model-size,model-size-twin 64 1024`
runs two games at two N in one sweep.

1. The command builds the release host with Spans, the release inputs and
   each bench game. For an Odin twin, it builds the one twin executable.
2. Each process runs 120 warmup Frames and 2,000 measured Frames, Headless.
   With `--windowed`, each process runs in windowed Lockstep.
   The command sets `ROCCO_SEED=0` for each process, so a `ROCCO_SEED` in
   your shell cannot change a run. The summary records this Seed.
3. Each game and N runs in 5 separate processes.
4. The sweep shuffles the order of all processes of all games and N, so
   thermal drift spreads over all configurations. It prints the shuffle seed
   and records it in each summary. It pauses for 1 second after each process.
5. One more Headless process per game and N runs with `ROCCO_ALLOC_REPORT=1`. It
   records the Roc heap counters. Nobody uses its times.
6. The sweep writes the raw CSVs, the Roc heap logs and one
   `<game>-<n>.run.json` per N to `bench/out/<game>/`. Git ignores
   `bench/out/`.
7. `bench/analyse.py` drops the warmup Frames and writes one summary per N to
   `bench/out/results/<date>-<machine>/<game>-<n>.json`. Git ignores these
   summaries. Only the reference run writes to `bench/results/`, the
   committed results. See "Reference run".

A summary holds:

- the bench game, N, the run mode (`headless` or `lockstep`) and the Seed;
- the median, p95, p99 and max of each Span over the Frames of all 5
  processes, with linear interpolation between the closest ranks;
- the median of each process and the spread: the largest process median
  minus the smallest;
- `frame_budget_us` (see "The headline figure");
- the Roc heap counters per measured step and the Roc heap version;
- `span_cost_us`;
- the median, p95, p99 and max of `load_jobs_us`, or null for a CSV
  without it;
- the machine, the OS, the power state, Low Power Mode, the date, the git
  hash (with `-dirty` for uncommitted changes), the build flags and
  `odin_debug`;
- the warmup and measured Frames, the process count, the cooldown and the
  shuffle seed.

## The headline figure

The headline figure is the largest N of the mixed bench game for which the
p99 Frame CPU time stays under 16.6 ms, at 2 fixed steps per Frame, on the
reference machine. Every smaller N must also stay under.

The mixed bench game, `bench/mixed/`, scales every axis with one N:

- Each entity has one Draw and one Collider.
- Every 10 entities add one UI element, counted as the UI bench game counts
  its Panel and Text elements.
- The Queries stay at 8 raycasts, 8 overlaps and one ContactsOf.
- There are 4 Lights: one Ambient, one Sun with shadows and two Points.
- The arena grows with N, so each entity keeps 4 square units.

A Lockstep Frame runs one fixed step, but a 60 Hz display with a 120 Hz fixed
step runs 2. So `bench/analyse.py` computes `frame_budget_us` for each Frame:

```
frame_budget_us = 2 * (input + step + commands + view + prefab_expand + queries + query_results)
                + interpolation + ui_layout + cluster_build + render_submit + commit
```

The percentiles come from these per-Frame sums, not from sums of Span
percentiles. `bench/headline.py` refuses a Headless summary, because Headless
renders nothing. Only a windowed Lockstep sweep of `mixed` gives the headline.

## Hardware rules

The reference machine is the author's Windows desktop: Intel Core i7-9700F,
Gigabyte `H370AORUSGAMING3WIFI` board, 16 GB of memory, NVIDIA GeForce RTX
2070 SUPER, Windows 11 and a 60 Hz display. The results directory is
`bench/results/<date>-intel-r-core-tm-i7-9700f-cpu-3-00ghz/`. Each summary
records the chip, the model, the memory, the OS, the power source and Low
Power Mode, so a reader can see the machine of each number. On Windows,
`low_power_mode` is Battery saver.

For a run that you publish on Windows:

- Set the power mode to Best performance, in Settings, System, Power. The
  default Balanced mode lets the CPU clock drop between bursts of work.
- Keep Battery saver off.
- Keep a display on. A windowed run needs a display. Set the screen and sleep
  timeouts to Never for the run, and turn off the screen saver.
- Quit other programs, other builds and other agents, and pause Windows
  Update. Windows has no load average, so check the CPU in Task Manager: no
  process may use a large part of a core.
- Do not use the machine during the run. Do not type into a bench window.

For a run on a Mac:

- Connect the charger. The power source must be AC.
- Turn off Low Power Mode.
- Keep the lid open with a display on. With the lid closed and no display,
  macOS can stop presenting Frames and the run can stop.
- Quit other programs. The 1-minute load average must be 2.0 or less before
  the run starts.

`python3 bench/machine.py --check` checks the power source, Low Power Mode
(Battery saver on Windows), the load average and the lid. It prints each
problem and exits 1. It prints nothing and exits 0 when the machine is ready.
Windows has no load average and the desktop has no lid, so on Windows it
checks only the power source and Battery saver. It does not check the power
mode.

On Windows, `python3` is often the Microsoft Store alias, which runs nothing.
Run every `python3` command in this document as `python` instead. Run the
shell commands in Git Bash from the repository root.

## Tools

| Tool | Use |
|---|---|
| `roc scripts/build.roc bench <game>[,<game>...] [n...] [--windowed]` | Builds and runs one sweep. See "Protocol". |
| `bench/analyse.py <run.json>... [--out-dir <dir>]` | Writes the summaries to `bench/out/results/<date>-<machine>/`, or to the directory you name. The bench command runs it. |
| `bench/chart.py [<results dir>]` | Draws one SVG per bench game to `bench/out/charts/<game>.svg`: N against each Span and the Frame budget, on log scales. A solid line is the median, a dashed line is p99, and a bar shows the spread between processes. |
| `bench/compare_chart.py twin\|tuned\|colliders [<results dir>]` | Draws the median and p99 `step` Span of several bench games on one chart, `bench/out/charts/<comparison>.svg`. `twin` is `model-size`, `model-size-twin` and `empty-step`. `tuned` is `model-size` and `model-size-tuned`. `colliders` is `colliders` and `colliders-twin`. |
| `bench/headline.py [<results dir>] [--game <game>]` | Prints the median and p99 Frame budget per N and the headline figure. |
| `bench/machine.py [--check]` | Prints the machine as JSON, or checks that it is ready for a reference run. |
| `odin run bench/roc-heap -o:speed -out:build/roc-heap` | Runs the Roc heap micro benchmark. See "The Roc heap". |
| `bench/realclock.py <csv> --game <game> --out <json>` | Summarises one real-clock run. See "Real-clock reference". |
| `sh bench/reference-run.sh` | Runs the full reference run. See "Reference run". |

The chart scripts and `headline.py` read the latest
`bench/out/results/<date>-<machine>/` when you name no directory. If
`bench/out/results/` is empty, they read the latest
`bench/results/<date>-<machine>/`. They use only
the Python standard library.

## Repeat a run

1. Install the tools in `CONTRIBUTING.md`, "Requirements". Put the pinned Roc
   compiler on PATH. Python 3 must be on PATH. On Windows, Git Bash must be
   installed, and the sokol D3D11 archives must be built with
   `scripts\windows\build_sokol.cmd`.
2. Build once: `roc scripts/build.roc all`.
3. Prepare the machine as "Hardware rules" says. Run
   `python3 bench/machine.py --check`.
4. Run one sweep, for example `roc scripts/build.roc bench model-size`. For a
   game that renders, add `--windowed`, for example
   `roc scripts/build.roc bench draws --windowed`.
5. Draw the charts: `python3 bench/chart.py`.
6. For a comparison, run the sweep of each game in it, then run
   `python3 bench/compare_chart.py twin` (or `tuned` or `colliders`).
7. For the headline figure, run `roc scripts/build.roc bench mixed --windowed`,
   then `python3 bench/headline.py`.
8. Run `roc scripts/build.roc all` again. A Spans host stops every run that
   has no `ROCCO_SPANS_CSV` and `ROCCO_EXIT_AFTER_FRAMES`, so the examples
   do not run until you do this.

To repeat the full reference run, use `sh bench/reference-run.sh` (see
"Reference run").

## Real-clock reference

Lockstep and Headless show the cost of the work. A player sees the real
clock: a Frame runs 0, 1 or 2 fixed steps, and the display paces the Frames.
The reference run includes one real-clock run of `examples/entity-game`, with
the release host with Spans, for 120 warmup Frames and 2,000 measured Frames.

`bench/analyse.py` needs Lockstep, so `bench/realclock.py` summarises this
run. It writes `real-clock/entity-game.json` in the result directory, with:

- the median, p95, p99 and max of each Span;
- the same statistics for the Frame CPU time: the sum of all Spans of a
  Frame;
- `steps_per_frame`: the count of Frames for each fixed step count. On a
  60 Hz display most Frames run 2 fixed steps; on a 120 Hz display most run 1;
- the machine and the git hash.

The chart scripts and `headline.py` do not read the `real-clock/`
subdirectory.

## Reference run

The reference run gives the committed result directory and the headline
figure. It runs every axis, both Odin twins, the tuned game, the mixed game
and the real-clock reference. Run it on the reference machine.

### Prepare the machine

1. Set the power mode to Best performance in Settings, System, Power. Keep
   Battery saver off.
2. Set the screen and sleep timeouts to Never and turn off the screen saver.
   Keep the display on.
3. Quit every other program, build and agent. Pause Windows Update.
4. Wait until the machine is cool and idle. Open Task Manager, Processes, and
   sort by CPU. No process must use a large part of a core.
5. Run `python bench/machine.py --check`. If it prints a problem, correct it
   and run the check again.
6. Make sure that `git status` shows no changes. Otherwise the git hash in
   each summary ends in `-dirty`.

### Run it

In Git Bash, from the repository root:

```sh
export PATH=/c/tools/roc/roc_nightly-windows_x86_64-2026-10-11-7d256b9:$PATH
roc scripts/build.roc all
sh bench/reference-run.sh
```

The script does these steps. To run them by hand in Git Bash, use the same
order:

```sh
python bench/machine.py --check
roc scripts/build.roc bench model-size,model-size-tuned,model-size-twin,empty-step,colliders,colliders-twin
roc scripts/build.roc bench draws,ui,mixed --windowed
roc scripts/build.roc host --release --spans
roc scripts/build.roc inputs --release
roc scripts/build.roc game entity-game
(cd examples/entity-game && ROCCO_EXIT_AFTER_FRAMES=2120 \
  ROCCO_SPANS_CSV=$(pwd -W)/../../bench/out/real-clock/entity-game.csv ./entity-game.exe)
python bench/analyse.py bench/out/*/*.run.json --out-dir bench/results/<date>-<machine>
python bench/realclock.py bench/out/real-clock/entity-game.csv \
  --game entity-game --out bench/results/<date>-<machine>/real-clock/entity-game.json
python bench/chart.py bench/results/<date>-<machine>
python bench/compare_chart.py twin bench/results/<date>-<machine>
python bench/compare_chart.py tuned bench/results/<date>-<machine>
python bench/compare_chart.py colliders bench/results/<date>-<machine>
python bench/headline.py bench/results/<date>-<machine>
roc scripts/build.roc all
```

On a Mac, use `python3`, `$PWD` in place of `$(pwd -W)` and
`./entity-game.bin`.

The script also does these things:

- It uses `python3` if it runs, otherwise `python`. It runs the game
  executable with the suffix of the OS and gives the game a Windows path in
  Git Bash.
- It runs all Headless games in one shuffled sweep, and all windowed games
  in a second shuffled sweep.
- It stops if `bench/machine.py --check` fails.
- It stops if `bench/results/<date>-<machine>/` for today already exists.
  Move or delete that directory first.
- Each bench command writes its summaries to `bench/out/results/`. The
  script then writes every summary again into
  `bench/results/<date>-<machine>/`, dated on the day the run started, so a
  run past midnight stays in one directory.
- It writes the output of `headline.py` to `headline.txt` in the result
  directory.

The Headless sweeps take a few minutes. On Windows, the display does not pace
a windowed process, so it runs as fast as the CPU and GPU allow: about 1 s
at N=64, and longer at large N. Each process is followed by the 1 second
cooldown. On the Mac, each windowed process takes about
2,120 / refresh rate seconds, so the windowed sweep takes about 50 minutes at
120 Hz. Do not use the machine until the script prints its last line.

Two environment variables change the script. Do not use them for a
reference run:

| Variable | Effect |
|---|---|
| `REFERENCE_NS="64 128"` | Runs only these N, to check the script. Delete the result directory after the check. |
| `REFERENCE_FORCE=1` | Starts the run although `bench/machine.py --check` fails. |

### Where the results go

| Output | Path | In git |
|---|---|---|
| Summaries | `bench/results/<date>-<machine>/<game>-<n>.json` | yes |
| Real-clock summary | `bench/results/<date>-<machine>/real-clock/entity-game.json` | yes |
| Headline report | `bench/results/<date>-<machine>/headline.txt` | yes |
| Summaries of a bench command run by hand | `bench/out/results/<date>-<machine>/<game>-<n>.json` | no |
| Charts | `bench/out/charts/*.svg` | no |
| Raw CSVs, Roc heap logs, run.json files | `bench/out/<game>/`, `bench/out/real-clock/` | no |

### After the run

1. Read `headline.txt`. The last line gives the headline figure.
2. Look at the charts in `bench/out/charts/`. Check that each curve has every
   N and that the spread bars are small.
3. Open each summary's `machine` object. Check that `power` is `ac`,
   `low_power_mode` is false and `chip` names the reference machine.
4. In "Results" at the top of this document, replace the two TODO lines with
   the link to the result directory and the headline figure.
5. Commit the result directory and this document together.
