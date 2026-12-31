# 0053: A Load reads and decodes on worker threads, and the main thread owns sokol and the tables

Status: accepted, 2026-12-14. Grilled for the world streaming map
(l7u02k7p). Builds on: ADR 0003, ADR 0050, ADR 0052.
Amended by: ADR 0085 (the host imports glb textures), for the rule that a worker
only reads files, and for the copies that the host finishes at exit. ADR 0086 (a page imports textures
in Web Workers), for the web, which had no workers.

## Context

Today a Load runs in the step that sends it. One mesh Load costs about
200 ms in release, and the catch-up loop can run 12 Loads in one Frame.
The profile (docs/evidence/pack-load-profile-2026-12-14.md) shows that
texture work is 99 % of a mesh Load and calls no sokol function. sokol
calls cost under 1 %, about 2.1 ms for one 2048 x 2048 image. 73 % of
Load time decodes textures that the texture cache then throws away,
because the cache finds a match only after the decode.

sokol_gfx is single-threaded: every `sg_*` call, `sg_alloc_*` included,
must run on the thread that called `sg_setup`. The web target has no
threads (research/sokol-threads).

## Decision

- A worker only reads files and writes bytes into memory it owns: file
  read, glTF parse and geometry, texture decode, mip build and the texture
  key. The main thread does everything that touches shared state: every
  `sg_*` call, slot allocation in the Mesh, Image and Sky tables, the
  texture cache, refcounts, the Manifest and the `loaded` call.
- The host starts a fixed pool of workers at launch. The count is the core
  count minus 2, from 1 to 8. The most was 6 until the workers also
  converted textures to BC7 (ADR 0085). `ROCCO_LOAD_WORKERS` overrides it. The game
  does not set it, so it is not in the Launch.
- There are two job kinds, in one FIFO queue. A read job reads and parses
  one asset. It returns the geometry and each texture with a key that is
  known before the decode. The main thread looks up each key in the
  texture cache and marks each miss as pending. Then it queues one decode
  job per miss. Two Loads never decode the same texture.
- A job allocates only from its own arena. It never calls Roc, never uses
  the Roc heap and never uses the Frame's temp allocator. Requests and
  results pass through two queues, each guarded by a mutex. The main
  thread takes the arena with the result, copies what the tables keep,
  uploads the bytes, and frees the arena.
- A worker never logs. A result carries its failure reason, its notes and
  its start and end ticks. The main thread logs them and records the
  Spans, so the per-asset failure rules do not change.
- The upload pass runs once per Frame, at the top of `frame_run`, before
  the fixed steps, and in Headless too. It drains results, queues decode
  jobs, then uploads until 4 ms have passed. One upload unit is one image
  with its whole mip chain, or one buffer. Each Frame uploads at least one
  unit. Units come from the oldest Load first. The pass has its own Span
  and records the peak bytes that wait for upload.
- A worker count of 0 runs the jobs on the main thread, inside the same
  pass and the same 4 ms budget, at least one job per Frame. A job is
  never split. The web build always uses 0. Tests can force 0.
- Every asset kind except sounds uses this path. Sounds load as today.
- At exit the host clears the request queue, lets each worker finish its
  job, joins the threads and frees the arenas that wait. The main thread
  can mark a Load as cancelled. It then frees that Load's results when they
  arrive and does not upload them. A worker is never interrupted.

## Considered options

- One loader thread. Rejected: one mesh with nine 2048 x 2048 textures
  costs about 580 ms on one core, and every Load behind it waits.
- One job per asset file. Rejected: it keeps the heavy mesh on one core,
  and the cache still throws away the decode.
- A worker that looks up the texture cache itself. Rejected: the cache is
  shared state, and two workers could decode the same texture.
- A budget in bytes, as the sokol research suggests. Rejected: the copy
  cost per byte differs by backend, and worker timing makes the Frame of
  `loaded` vary in any case. The Load contract gives Lockstep its
  determinism.
- `write_unsealed` images that split one texture over several Frames.
  Deferred: one 2048 x 2048 image fits the budget. A later measurement
  can bring it back.
- The budget inside the catch-up loop. Rejected: 12 steps would give 12
  budgets, and it changes Lockstep and Bridge step behaviour.
- Web workers for decode. Rejected for now: they need COOP and COEP
  headers and cannot call sokol.

## Consequences

- `glb_parse` stops writing into the Mesh table's allocator. It writes into
  the job arena.
- The texture cache needs a key before the decode, and a pending state.
  The texture format decision chooses the key.
- On the web, one heavy decode job still makes one long Frame.
- What the game sees while a Load is in flight, and when `loaded` fires,
  belong to the Load contract decision.
