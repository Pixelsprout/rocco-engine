# Village Loads as jobs under a 4 ms upload budget, with 0 workers and with workers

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

## With workers

Commit `f219ee8` on branch `ws/idhb5jzp` (idhb5jzp) runs the jobs on 6 workers, the default for 10 cores. The same machine and commands ran three rounds with workers and one control round with `ROCCO_LOAD_WORKERS=0`, one after the other.

| | Workers 1 | Workers 2 | Workers 3 | 0 workers, control |
| --- | ---: | ---: | ---: | ---: |
| Frame 1, all Spans (ms) | 0.31 | 0.29 | 0.27 | 0.35 |
| Last Frame with upload work | 405 | 415 | 393 | 172 |
| Fixed steps up to that Frame | 407 | 449 | 433 | 501 |
| Longest Frame, all Spans (ms) | 17.0 | 19.4 | 15.5 | 93.9 |
| Longest `upload` Span (ms) | 8.2 | 6.8 | 6.4 | 93.8 |
| Median `upload` Span while loading (ms) | 0.01 | 0.01 | 0.01 | 6.2 |
| p95 `upload` Span while loading (ms) | 3.3 | 3.5 | 3.6 | 75.1 |
| Frames over 33 ms | 0 | 0 | 0 | 45 |
| Frames over 100 ms | 0 | 0 | 0 | 0 |
| All `upload` Spans (s) | 0.17 | 0.18 | 0.18 | 3.52 |
| Peak job bytes that wait for upload | 50 072 117 | 50 072 117 | 50 072 117 | 50 072 117 |

- With workers, no Frame is over 33 ms. The longest `upload` Span falls from about 94 ms to under 9 ms, because no decode runs on the main thread.
- The main thread spends about 0.18 s in the upload pass, against 3.5 s with 0 workers.
- The Loads end at about Frame 400, not Frame 170, but sooner in time. The game steps at 120 Hz, so the Loads end after about 3.4 s to 3.7 s with workers and 4.2 s with 0 workers.
- The village sends its next Load only after `loaded`. With workers, a small Load takes two Frames: the pass that sends its read job does not wait for the result. With 0 workers, the pass runs the job at once.
- The texture cache report is the same in every round: 65 live images.
- Raw logs, Spans CSVs and `summary.json`: `docs/evidence/raw/world-streaming/load-workers/` (not in git).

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
