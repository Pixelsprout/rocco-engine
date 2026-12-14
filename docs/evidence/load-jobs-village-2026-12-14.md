# Village Loads as jobs under a 4 ms upload budget, with 0 workers

## Question

Does the village still freeze Frame 1 when each Load runs as read and decode jobs in the upload pass, with a 4 ms budget per Frame and 0 workers (ADR 0053)? Before this change, the village Loads took about 18 s, and Frames 2 to 9 lasted 0.9 s to 4.9 s ([pack-load-profile-2026-12-14.md](pack-load-profile-2026-12-14.md)).

## Result

No Frame freezes. Frame 1 takes under 0.5 ms. The Loads spread over about 170 Frames.

| | Round 1 | Round 2 | Round 3 |
| --- | ---: | ---: | ---: |
| Frame 1, all Spans (ms) | 0.41 | 0.40 | 0.28 |
| Last Frame with upload work | 176 | 168 | 171 |
| Longest Frame, all Spans (ms) | 181.0 | 98.6 | 101.9 |
| Longest `upload` Span (ms) | 172.3 | 98.5 | 101.8 |
| Median `upload` Span while loading (ms) | 6.5 | 5.9 | 5.1 |
| p95 `upload` Span while loading (ms) | 85.5 | 78.8 | 78.7 |
| Frames over 33 ms | 48 | 45 | 45 |
| Frames over 100 ms | 4 | 0 | 1 |
| All `upload` Spans (s) | 4.29 | 3.57 | 3.59 |
| Peak job bytes that wait for upload | 50 072 117 | 50 072 117 | 50 072 117 |

- The total Load time falls from about 18.2 s to about 3.6 s. A texture key that the cache already holds now skips its decode.
- In each long Frame, the `upload` Span is almost the whole Frame. With 0 workers the pass runs one whole job, and a job that decodes a 2048 x 2048 texture takes 60 to 90 ms. The worker pool (idhb5jzp) moves these jobs off the main thread.
- Round 1 has four Frames over 100 ms near its end (Frames 168 to 173). Rounds 2 and 3 have at most one, at 101.9 ms. Other worktrees ran builds and tests on the machine during the runs, which is the likely cause of the spread.
- The texture cache report is the same as before the change: 65 live images (53 ordinary, 7 cutoff, 4 Pack Images, 1 sky).
- A Bridge screenshot of the village after the Loads (debug host, Lockstep, 400 steps) shows every mesh with its textures.

## Method

- Machine: Apple M5, 10 cores, 16 GB, on AC power. macOS, Metal.
- Commit `9c13754` on branch `ws/kxrnhcn4`. Release host with Spans (`-o:speed`).
- Three rounds, one after the other, through the shared window slot. Each round runs 1200 Frames in real time.
- Commands, from the worktree:

```sh
roc scripts/build.roc inputs --release
roc scripts/build.roc host --release --spans
roc scripts/build.roc game village
cd examples/village
ROCCO_TEXTURE_CACHE_REPORT=1 ROCCO_ASSETS=$PWD/assets \
  ROCCO_SPANS_CSV=roundN.spans.csv ROCCO_EXIT_AFTER_FRAMES=1200 \
  taskpolicy -a ./village.bin --retina-1080 2> roundN.log
```

- "All Spans" is the sum of every `_us` column of a row except `span_cost_us`. "While loading" covers the Frames up to the last Frame with upload work.
- Raw logs, Spans CSVs and per-round summaries: `docs/evidence/raw/world-streaming/load-jobs/` (not in git). Numbers: [load-jobs-village-2026-12-14.json](load-jobs-village-2026-12-14.json).
