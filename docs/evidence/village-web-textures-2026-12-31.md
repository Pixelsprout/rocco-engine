# The village on the web with BC7 textures (2026-12-31)

Question: how much sooner does the village show in a browser, and how much memory does it use,
when Web Workers convert its textures to BC7? For ticket ymhy58cc and
[ADR 0086](../adr/0086-a-page-imports-textures-in-web-workers.md).

Machine: Apple M5, 10 cores, 16 GB, macOS 27.2. Chrome in a 1920 x 1080 window, release web host,
page from a server on the same Mac. Before: commit 461b4b1c. After: commit 8fbf264e. Four
visits with the fixes of the review gave 3,599 ms for the first and 2,923 to 3,058 ms for the others.

## Result

| | Before | First visit | Second visit |
|---|---|---|---|
| Village shown, ms after the page opens | 5,298 [5,247-5,417] | 3,374 [3,265-3,485] | 2,973 [2,935-3,073] |
| Longest gap between frames, ms | 1,815 [1,701-1,905] | 593 [561-623] | 473 [422-499] |
| GPU process, peak MB | 2,248 | 1,408 | 1,238 |
| GPU process, MB after 4 s | 2,245 | 1,401 | 1,237 |
| Renderer process, peak MB | 2,031 | 2,183 | 2,686 |
| Renderer process, MB after 4 s | 1,002 | 1,638 | 1,319 |

Values are the median [range] of 6 rounds. Each round opened the page before the change and the
two visits after it, in an order that changes. "Village shown" is the first frame with 300 or more
visible draws and no Load. The load average was 3.4 to 6.0.

The peaks of the two processes together fall from 4.3 GB to 3.6 GB on a first visit and 3.9 GB
on a second one. The renderer needs more than before, because the workers and the messages between
them hold textures.

## Number of workers

One series of 3 visits for each count. The page picks 8 on this Mac.

| Workers | First visit, ms |
|---|---|
| 2 | 4,994 |
| 4 | 4,129 |
| 6 | 3,648 |
| 8 | 3,452 |

With no workers, the main thread converts the textures and the village shows after 6.8 s (1 run).

## The picture

Two screenshots of 960 x 453 at step 60 differ by 0.6 of 255 on average. 0.3% of the pixels
differ by more than 16.

## What is left

The wasm memory of the page is 598 MB at the first frame, before any texture loads. It grows to
1.1 to 1.6 GB during the Load and a wasm memory never gets smaller. The files, the SHA-256 of each
PNG and the uploads still run on the main thread.

## Commands

The scripts, the times and the screenshots are in
`docs/evidence/raw/village-web-textures-2026-12-31/` on the owner's Mac. Git ignores that folder.
The scripts have fixed paths.

1. `sh build.sh new` builds the page with a line in the console when the village shows.
2. `sh rounds.sh` runs the 6 rounds.

## Not checked

- Safari, Firefox, Windows, Linux with a real GPU, and phones.
- A download over a real network.
- A site whose copies are larger than 500 MB. A check with a limit of 1 byte deleted every copy.
