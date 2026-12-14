# Village Loads as jobs on Load workers

## Question

Does the village keep every Frame under 33 ms when its Load jobs run on workers (ADR 0053)? With 0 workers, the pass runs one whole job, and a decode of a 2048 x 2048 texture makes a Frame of 60 to 90 ms ([load-jobs-village-2026-12-14.md](load-jobs-village-2026-12-14.md)).

## Result

With workers, no Frame is over 33 ms. The longest `upload` Span falls from about 94 ms to under 9 ms, because no decode runs on the main thread.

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

- The main thread spends about 0.18 s in the upload pass, against 3.5 s with 0 workers.
- The Loads end at about Frame 400, not Frame 170, but sooner in time. The game steps at 120 Hz, so the Loads end after about 3.4 s to 3.7 s with workers and 4.2 s with 0 workers.
- The village sends its next Load only after `loaded`. With workers, a small Load takes two Frames: the pass that sends its read job does not wait for the result. With 0 workers, the pass runs the job at once.
- The texture cache report is the same in every round: 65 live images.

## Method

- Machine: Apple M5, 10 cores, 16 GB, on AC power. macOS, Metal.
- Commit `f219ee8` on branch `ws/idhb5jzp` (idhb5jzp). Release host with Spans (`-o:speed`). The jobs run on 6 workers, the default for 10 cores.
- Three rounds with workers and one control round with `ROCCO_LOAD_WORKERS=0`, one after the other, through the shared window slot. Each round runs 1200 Frames in real time.
- Commands, from the worktree. The control round adds `ROCCO_LOAD_WORKERS=0`:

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
- Raw logs, Spans CSVs and `summary.json`: `docs/evidence/raw/world-streaming/load-workers/` (not in git). Numbers: [load-workers-village-2026-12-14.json](load-workers-village-2026-12-14.json).
