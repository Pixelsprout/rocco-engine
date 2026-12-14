# 0057: A web build fetches each asset when a Load needs it

Status: accepted, 2026-12-14. Grilled for the world streaming map
(hl03i9qg). Amends: ADR 0038, ADR 0054. Builds on: ADR 0036, ADR 0052,
ADR 0053, ADR 0056.

## Context

Today a web page fetches one `index.data` with every asset before `main`
runs, and the JS heap keeps it for the life of the page. ADR 0038 rejected
assets fetched at run time "for now". A 2 km World in one `index.data`
makes the player wait for the whole World before the first Frame.

The web host has no threads (ADR 0053 runs its Load jobs with 0 workers).
The research on branch research/web-streaming
(docs/research/web-streaming.md) found that `emscripten_async_wget` writes
a file into MEMFS from the main thread, with no thread, and its callback
runs between Frames. The lazy file systems need a worker and do not fit.

A World Load reads the whole tree, nested Prefabs included (ADR 0043,
ADR 0052). So when the World's `loaded` fires, the host knows the asset
names of every Chunk. A `.glb` holds its textures, so most assets are one
file. itch.io allows at most 1,000 files in an upload.

## Decision

- The fetch unit is one file per asset, at its normal path under
  `/assets`. The host asks for every file of a Load at once. The browser
  carries them on one HTTP/2 connection.
- The host fetches a file only when MEMFS does not hold it. The build
  decides what `index.data` holds:
  - A Game page: the shaders and every Prefab. A World Load then needs no
    fetch for each level of its walk, so there is no closure index.
  - A Tour page: every file, as today.
- The host fetches with `emscripten_async_wget` into MEMFS. The read job
  opens the file with `fopen` as on native. The host unlinks the file
  after the read job copies it into the wasm heap.
- Two Loads that need one file make one fetch, through the main thread's
  dedup (ADR 0053). An Unload cannot abort a fetch. The host unlinks the
  file when it arrives, as ADR 0054 frees late read results.
- The web build writes the list of asset files into `index.data`. On the
  web, the host takes its names on disk from that list, not from the
  folders.
- A Lockstep run on the web does not block. While a Load is fetching, the
  Frame returns to the browser with no step, and a Bridge `step` waits.
  Each `loaded` still fires before the first step after its Load's step,
  so the Scenes match native.
- A failed fetch is retried once. Then the asset gets id 0 and one log
  line, as an asset that did not load, and `loaded` still fires.
- The web build fails with a clear message when the page passes itch.io's
  1,000 files.
- The memory limit stays at Emscripten's 2 GB default. Wasm memory never
  shrinks, so an Unload frees space for reuse only. The `max_chunks` cap
  (ADR 0056) bounds the peak.
- The Streaming policy is the same on the web. A game can pass other
  values if a measure shows that the web needs them.

## Considered options

- One `index.data` with the whole World. Rejected: the player waits for
  every asset before the first Frame, and the JS heap holds every byte.
- One file per Chunk, grouped by the web build. Rejected: a second copy of
  the host's grouping rules in a Roc script, and a shared asset downloads
  once per Chunk unless the base Pack holds it.
- One file per Pack. Rejected: a Pack is a list of names that the game
  gives at run time, so the build cannot know it.
- A closure index for each Prefab. Rejected: with every Prefab in
  `index.data`, no Load walks over the network.
- `emscripten_fetch` into the wasm heap. Rejected: it adds `-sFETCH` and a
  second read path. Its abort is not needed, because an Unload frees late
  results.
- A placeholder file in MEMFS for each asset. Rejected: a file that exists
  but holds no bytes.
- Retry without limit. Rejected: the Pack stays loading and the game has
  no signal (ADR 0054).
- Stop the page on a failed fetch. Rejected: one network fault would end
  the game.
- A web memory budget, or a 4 GB maximum now. Deferred: the measure of the
  peak decides.

## Consequences

- Every Game page fetches its first Pack after `main` starts. A Load from
  `init` is already async (ADR 0054), so no game changes.
- `scripts/WebData.roc` splits the assets into `index.data` and loose
  files, and writes the file list.
- A web streaming measure times a Chunk fetch from itch.io and records the
  peak memory.
- A game with more than 1,000 asset files cannot ship to itch.io until a
  later change groups files.
