# Forest history cleanup, 2026-12-18

Question: Does the forest PR avoid retaining generated and downloaded assets in Git history?

The cleanup removes 273 asset paths from all 73 PR commits.
It preserves each commit's other files, metadata, message, and mapped parent order.
The final tracked tree is identical before and after the rewrite.
No removed asset blob remains reachable in the PR range above main.
Only the PR branch moves; main and other existing refs remain unchanged.

Machine: Apple M5, arm64, macOS 27.2.1.
Base main commit: `edc94355c1fc0bd95370f67386ec893cb725b717`.
Original size measurement: `60aa57e4bd4c2aa820d173788f41d84ad1d39af7`.
Final source before rewriting: `f37ca919b545223e374d032322e8b3489ef7c0d7`.
Verified replacement commit: `ecfe830d2fee0c750f3750b1ef970ef8d282e190`.

| Measurement relative to main | Original PR | Cleaned PR |
| --- | ---: | ---: |
| Tracked checkout growth | 63.5 MiB | 1.5 MiB |
| Incremental Git pack | 48.6 MiB | 0.4 MiB |

The pack measurement uses `git pack-objects --stdout --revs --thin --threads=2 --window-memory=64m`.
Its input lists the measured commit and excludes the base main commit.
Packing choices can change the transfer size.
The [JSON summary](forest-history-cleanup-2026-12-18.json) records exact byte counts and the complete commit map.
Use that map to resolve historical commit identifiers in earlier evidence reports.
Dex commit links now point to the mapped commits.

The optional tree bundle is 51.4 MiB.
Its release tag points to base main, so the tag retains no forest asset commits.
The [preparation check](forest-asset-storage-2026-12-18.md) verifies download, regeneration, repeated preparation, and checksum rejection.
The combined source passed 1,110 engine tests and Roc lint before rewriting.
The rewrite changes no tracked source bytes.

A verified incremental Git bundle preserves the previous PR history outside the repository.
Existing local implementation refs also retain old objects.
This measurement covers the published PR history, not local disk reclamation.
Raw verification inputs remain in `docs/evidence/raw/forest-storage/history-cleanup/`.

The cleanup used these commands with the reviewed script saved in that raw folder:

```sh
python3 /private/tmp/rewrite-forest-history.py prepare
python3 /private/tmp/rewrite-forest-history.py apply
```

The prepare command verifies every replacement tree and commit before changing any ref.
The apply command checks the expected old branch tip before its single ref update.
