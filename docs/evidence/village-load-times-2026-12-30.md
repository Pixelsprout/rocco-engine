# Village load times: Rocco, Godot and Unreal (2026-12-30)

Machine: Apple M5, 10 cores, 16 GB, macOS 27.2, Metal, 1920x1080 window. All runs use a warm file cache.
Times are ms from process start, median [range]. "Load avg" is the 1-minute load average; other agents used the CPU.
Raw data and the timing patches are in `docs/evidence/raw/village-load-times-2026-12-30/` on the owner's Mac. Git ignores that folder. The scripts there made the numbers. The patches apply to commit 121eba6. The tickets of b69e7epv use this report.

## Answer
- The owner's debug build shows the village after 25.3 s. The release build needs 3.6 to 4.0 s.
- Godot 4.8 shows the source scene in 0.60 to 0.74 s from an exported pack.
- Two causes explain most of the gap: the unoptimised debug host, and a village that loads one mesh at a time.
- With all Loads in flight, release needs 1.04 to 1.26 s. The rest is PNG decode and mips, which Godot does once at import.

## Input
- 109 asset files, about 739 MB: 93 GLB (738.5 MB), 6 Prefab JSON and other JSON, 10 PNG. No audio, no JPEG.
- 320 embedded PNGs, only 53 unique (118 MB). Sizes: 41 at 2048, 8 at 1024, 3 at 512, 1 at 1008x981. 8-bit RGB or RGBA.
- 60 texture decode jobs, 198 Mtexel with mips, 1,063 MB of RGBA8 on the GPU.
- 93 meshes, 161 primitives, 153,495 triangles, 187,289 vertices.
- village.json: 1,219 Draws, 93 markers, 5 Prefab Nodes, 4 Groups. The game adds a field of 22,000 plants.

## Rocco, all configurations
| Configuration | Runs | Load avg | Window | First frame | Village shown |
|---|---|---|---|---|---|
| Game, debug (owner's build) | 5 | 7-14 | 189 | 246 | 25,298 [24,119-31,400] |
| Game, debug, all Loads in flight | 5 | 8-10 | 170 | 228 | 11,031 [10,713-19,821] |
| Game, -debug -o:minimal | 3 | 5-6 | 175 | 212 | 12,462 [12,361-12,783] |
| Game, -debug -o:size | 3 | 5-7 | 169 | 187 | 3,760 [3,739-4,115] |
| Game, -debug -o:speed | 6 | 9 | - | - | 3,861 [3,602-4,290] |
| Game, -debug -o:speed, all in flight | 5 | 17-18 | 214 | 236 | 1,281 [1,193-1,454] |
| Game, release | 6 | 7 | 181 | 196 | 3,586 [3,486-4,559] |
| Game, release, repeat b | 6 | about 17 at start | 213 | 233 | 3,917 [3,815-3,961] |
| Game, release, repeat c | 6 | about 7 at start | 185 | 210 | 3,958 [3,589-5,661] |
| Release, 4 in flight | 6 | - | - | - | 2,146 [2,061-3,078] |
| Release, 8 in flight | 6 | - | - | - | 1,866 [1,672-2,593] |
| Release, all 97 in flight | 6 | 6 | - | - | 1,044 [999-1,089] (serial in the same batch: 3,597) |
| Release, all in flight, repeat c | 6 | about 8 at start | 210 | 227 | 1,256 [1,070-1,391] |
| + table mips | 6 | - | - | - | 1,026 [946-1,145] (1,404 without, load avg 13) |
| + raw RGBA8 cook | 6 | - | - | - | 998 [947-1,165] |
| + BC7-sized cook, noise data | 6 | - | - | - | 497 [455-747]; repeat with table mips at load avg 27-30: 600 [471-908] |
| Editor, debug | 5 | 11-15 | 204 | 267 | 12,274 [10,546-18,150] |
| Editor, -debug -o:speed | 6 | about 11 | 253 | 285 | 1,691 [1,451-2,186] |
| Editor, release | 6 | 13.5 | - | 204 | 1,143 [1,070-1,423]; repeat 1,524 [1,257-1,790] |
One earlier debug run under load avg 7 to 17 took 46,863 ms; the 5-run series replaces it.
A run after a new binary or an evicted Metal cache adds 1.0 to 1.3 s of renderer start (seen twice). Metal compiles the MSL source then.

Editor save to `loaded`, over the Bridge, 7 saves: release 52 [49-56], debug 150 [128-170]. Only the Prefab JSON loads again. The save step itself blocks about 27 ms in release and 95 ms in debug.

Peak resident memory, one run each: 1 in flight 1.39 GB, 8 in flight 1.47 GB, 97 in flight 1.72 GB, BC7-sized 1.31 GB.

## Stages, game, CPU ms summed over all threads
| Stage | Thread | Release | Debug |
|---|---|---|---|
| PNG decode | worker | 1,870 | 23,703 |
| Convert to RGBA8 | worker | 380 | 10,253 |
| Mip chain | worker | 867 | 15,751 |
| File read | worker | 90 | 107 |
| glTF and JSON parse, with SHA-256 | worker | 246 (SHA 232) | 1,609 (SHA 1,494) |
| Sky decode and lighting | worker | 100 | 1,221 |
| GPU image and buffer creation | main | 122 | 123 images |
| Whole upload pass | main | 184 | 374 |
| Roc `step`, whole load | main | 7.6 | 505 |
| Roc `loaded`; `init` | main | 7.8; 0 | 16.5; 0 |
| Renderer start; shaders and pipelines (warm) | main | 12; 4 | 53; - |
| Audio start (no audio files) | main | 16 | - |
Texture compression: none. Collision build: no separate stage exists.
The frame does not block: longest frame 10.6 ms in release, 67 ms in debug (3 frames over 33 ms).
In one serial release run, no worker had a job for 48% of the load, and the average was 1.08 busy workers of 6.

## Godot 4.8-stable, measured
Official arm64 build, SHA-512 checked, notarised. The export template came by HTTP range from the official archive, so its checksum is not checked.
Import, once per asset: 7.1 s wall, 17.5 s CPU. Export of the pack: 2.6 s. Pack 735 MB, with BC and ETC2/ASTC copies of each texture.
| Scene and binary | Runs | Load avg | Shown | `load()` |
|---|---|---|---|---|
| world.tscn, release template | 7 | 17-21 | 596 [539-15,390] | 89 |
| world.tscn, release template, repeat | 7 | 8 | 739 [641-1,166] | 114 |
| world.tscn, threaded load | 7 | 23-25 | 590 [536-1,048] | 89 |
| world.tscn, lossless textures, no block compression | 7 | 10-13 | 5,759 [5,318-11,576] | 2,355 |
| world.tscn, editor binary | 6 | 30-31 | 890 [700-1,543] | 141 |
| finished.tscn, editor binary | 6 | 33-48 | 1,231 [990-1,768] | 232 |
- Two runs of the first pack took 15.4 s, of which `load()` 6.1 s. One was the first run ever; the other used only 630 ms of CPU. The cause is not known.
- finished.tscn exited abnormally in the release template at 0.77 s. Threaded load with sub-threads did not finish in 120 s. Neither cause was found.
- Texture memory: 433 MB compressed, 2,207 MB lossless (Rocco: 1,063 MB).
- world.tscn has characters that the Rocco village does not have. It has no plant field and no sky.
- finished.tscn has the field, sky and effects, and more characters.

## Unreal, not measured
- Cooking converts source formats such as PNG to platform formats: Epic docs, "Cooking Content".
- Default texture setting is BC1 or BC3: Epic docs, TextureCompressionSettings.
- Zen Loader reads .utoc/.ucas containers with a dependency graph made at staging: https://dev.epicgames.com/documentation/en-us/unreal-engine/zen-loader-in-unreal-engine . Epic says dependency tracking drops "from seconds down to milliseconds". It gives no hardware.
- IoStore, UE 4.25: startup level load -28%, -28%, -5% on Win64 Test builds: https://www.slideshare.net/slideshow/ue425iostore/239108822 . Hardware not given.
- Texture streaming loads the visible mips first on a worker thread. PSO precaching compiles pipelines on a thread pool and can skip a draw until its pipeline is ready.
- No published number applies to this scene.

## Fixes, ranked
1. Build the local host with `-debug -o:speed` (scripts/build.roc, `host_run`). 25.3 s to 3.9 s. Cost: a host build takes 16 to 28 s, not 1 s, and stepping in a debugger gets worse. `-o:size` gives 3.8 s for a 12 to 16 s build. pa2v63ro and t1orl0v8 say that local work stays debug. Their release host used `-o:speed -debug` until cit5kurl removed `-debug`.
2. Send the village's Loads together (examples/village/main.roc). Release 3.6 s to 1.04 s. The mesh counter still works, because `loaded` still fires for each Pack. Costs 0.33 GB more peak memory. 8 in flight gives 1.87 s for 0.09 GB.
3. Use lookup tables for the sRGB steps in the mip chain. Mip CPU 867 to 412 ms; 1.40 s to 1.03 s at load avg 13. 1.2% of values in a one-million-value sweep differ by 1 of 255, none by more. Fits ADR 0050.
4. Bake block-compressed textures with mips into shipped output. About 1.04 s to 0.50 s, with BC7-sized files of noise. GPU texture memory falls to about a quarter. Ticket lgs7xzlv (no Bake) opens such a ticket if the 2 km World test 3toc68v2 fails or textures pass 1 GiB; the village has 1,014 MiB. ADR 0044 allows an optional Bake in shipped output only, so this does not help local runs.
5. Share PNGs between GLBs. 739 MB to about 130 MB on disk. Small time gain, not measured.
6. Precompile Metal shaders. Saves about 1.0 to 1.3 s on a first run only. No ticket found.
Not worth it: a raw RGBA8 cook (998 against 1,044 ms, 1 GB of files) and stb_image (1.8 s against 1.55 s for the 53 PNGs).

## Commands
The scripts are in `docs/evidence/raw/village-load-times-2026-12-30/scripts/` on the owner's Mac. Below, `scripts/` is that folder. They have fixed paths of a worktree at commit 121eba6 and of a work folder, so change `W` and `N` first.

1. Apply the timing code: `git apply load-times-experiments.patch`. It writes one CSV of stages for each run, to the path in `ROCCO_TRACE`, and has the switches for Loads in flight, table mips and the cook. `trace-only.patch` has the timers alone, but it needs `engine/load_trace.odin` from the other patch.
2. Build both programs: `sh scripts/build.sh debug <name>`, `sh scripts/build.sh debugspeed <name>` or `sh scripts/build.sh release <name>`. `debugspeed` is `odin build engine` with `-debug -o:speed`.
3. Time a series: `python3 scripts/run.py <label> <runs> <village|editor> <program> [KEY=VALUE ...]`. It prints each median with its range.

| Rows | Command |
|---|---|
| Release, serial and 4, 8 or 97 in flight; table mips | `sh scripts/batch1.sh` |
| Raw RGBA8 cook; Editor, release | `sh scripts/batch2.sh` |
| BC7-sized cook; game, -debug -o:speed | `sh scripts/batch3.sh` |
| Game and Editor, debug; -debug -o:speed, all in flight | `sh scripts/batch4.sh` |
| Release repeat b; both Editor repeats; peak memory | `sh scripts/batch5.sh` |
| Godot, world.tscn, block and threaded; release repeat c | `sh scripts/batch6.sh` |
| Godot, world.tscn repeat and lossless textures | `sh scripts/batch7.sh` |
| Godot, editor binary; BC7-sized cook with table mips; host build times | `sh scripts/batch8.sh` |
| Editor save to `loaded` | `python3 scripts/save_reload.py <label> <editor program>` |

A game takes `--flight=<count>` from `GAME_ARGS`. `ROCCO_X_MIP=1` turns on the table mips, `ROCCO_X_COOK=<folder>` the cook and `ROCCO_X_BC=1` the BC7-sized files.
Godot runs through `scripts/godot_run.py <label> <runs> --scene=<scene> --mode=<block|thread|subthreads>`.
No script keeps the build lines of `-o:minimal` and `-o:size` or the commands of the first import and export of the Godot project.

## Not proved
- Cold-cache times. They need `sudo purge`, which was not run.
- Quality and decode of real BC7 data. The test files hold noise.
- Unreal on this scene.
- Fix 1 on Windows, Linux or the web.
- Which build the owner runs: every village.bin and editor.bin found in the main checkout and the editor worktrees was debug, and the shell history shows `build.roc all`, which defaults to debug.
