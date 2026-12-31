# The village with the Import cache (2026-12-31)

Question: does the second start of the village show it in 0.7 s or less, and what does the
first start pay? For ticket 5woo1r56 and
[ADR 0085](../adr/0085-the-host-imports-glb-textures-and-keeps-a-copy.md). The method is the
one of [village-load-times-2026-12-30.md](village-load-times-2026-12-30.md).

Machine: Apple M5, 10 cores, 16 GB, macOS 27.2, Metal. Release build, warm file cache.
No cache: the BC7 engine of commit ae7b78b5. With cache: the same engine with commit af85bb65 of
the branch feat/import-cache. Both programs have the timers of the earlier reports.

## Result

The second start shows the village after 397 ms. The target was 700 ms.

| | No cache | First start | Second start |
|---|---|---|---|
| Village shown, ms after process start | 830 [794-1,239] | 835 [794-865] | 397 [387-440] |
| First frame, ms | 169 [165-508] | 173 [165-189] | 169 [164-203] |
| Longest frame while loading, ms | 14.6 [9.8-18.0] | 13.5 [8.2-19.0] | 11.0 [7.2-16.8] |
| CPU of the process, ms | 4,872 | 4,987 | 1,285 |
| Peak memory footprint, MB, 3 runs | 1,933 | 1,951 | 1,906 |

Times are the median [range] of 16 rounds. Each round ran all three starts, in an order that
changes. The second start was faster than no cache in 16 of 16 rounds. The first start was
slower than no cache in 11 of 16 rounds, by a median of 5 ms. The load average was 3 to 10.

The cache holds 58 copies, 249 MB on disk.

## Godot

Nobody ran Godot again for this report, because its exported pack is no longer on the Mac.
On the same Mac, the report of 2026-12-30 has 596 ms [539-15,390] and 739 ms [641-1,166] for
`world.tscn` in the release template, in two series of 7 runs. Its load average was 8 to 21, so
compare the numbers only roughly. That scene has characters that the Rocco village does not have,
and no plant field and no sky.

## Where the second start spends its time

These are ms of CPU on the workers, the median of 8 runs.

| Stage | ms |
|---|---|
| SHA-256 of the PNGs | 286 |
| Read of the 93 `.glb` files | 138 |
| Sky decode and lighting | 96 |
| Read and check of the copies | 76 |
| Decode of the textures that stay RGBA8, and of Images | 26 |

The host still reads each PNG and hashes it, because the hash is the name of the copy.

## Commands

The scripts, the timer code and the raw times are in
`docs/evidence/raw/village-import-cache-2026-12-31/` on the owner's Mac. Git ignores that folder.
The scripts have fixed paths.

1. `python3 pairs.py 16` times the three starts in turn.
2. `python3 mem.py` prints the peak memory footprint.

## Not checked

- Load times on Windows and Linux.
- A cold file cache, and a slow disk.
- Two games that fill one cache at the same time, in real processes.
