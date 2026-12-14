# 0054: `loaded` fires in a later Frame, and Lockstep waits for it

Status: accepted, 2026-12-14. Grilled for the world streaming map
(zuzt0yh1). Amends: ADR 0003. Builds on: ADR 0052, ADR 0053.

## Context

ADR 0003 made a Load synchronous: the host runs it between `step` and
`view` and calls `loaded` before that `view`. ADR 0053 moves reads and
decodes to workers and puts the upload pass at the top of each Frame,
before the fixed steps, under a 4 ms budget. So a Load now ends Frames
after the step that sends it.

Worker timing depends on the wall clock. The engines research found no
engine that makes load timing deterministic: tests wait on a ready signal,
not a Frame count. Rocco's Bridge tests, Headless runs and captures run in
Lockstep and expect the same Scenes from the same Input.

The village example sends a Load each step until its own list of loaded
Packs holds the Pack. With async loads, it would send a Load every step
while the Pack loads.

## Decision

- `loaded` fires only in the upload pass, before the steps of a later
  Frame. The earliest is the next Frame. The `view` from the step that
  sent the Load never has its ids, in every run mode.
- A Lockstep run blocks at the upload pass until every pending Load is
  complete, with no time budget. Each `loaded` then fires before the first
  step after its Load's step. The workers still run the jobs.
- `loaded` calls fire in Load order. A Load that completes early waits for
  the older Loads.
- A Pack is loading from its Load until its `loaded` or its Unload. A Load
  of a loading Pack is ignored and logged once, as a Load of a loaded Pack
  is. A game tracks the Packs it has requested.
- An Unload of a loading Pack cancels its Load. The host frees its read
  results when they arrive and releases any asset it has uploaded.
  `loaded` never fires for it. A later Load of the same name starts again.
- A decode result belongs to its texture key, not to the Load that queued
  it. The host uploads it if any live Load waits on that key, and frees it
  otherwise.
- An Unload of a World drops its node list and its heightfield only. A
  Pack that holds chunks of it stays until the game unloads that Pack. Its
  nodes draw nothing, and the host logs once with the World's name.
- A Load from `init` is async like any other Load. The game draws its own
  view until `loaded` arrives.
- The game gets no progress. It knows only that a Pack is requested or
  loaded.
- A World node whose chunk is not loaded draws nothing (ADR 0052). A stale
  id from an unloaded Pack still draws the Fallback mesh.
- The Scene shows no residency. The Bridge `step` reply gains a `loaded`
  field: the Pack names whose `loaded` fired in those steps, in order.

## Considered options

- Keep the old timing when a Load finishes in time. Rejected: a game would
  have two code paths, and which one runs would depend on the machine.
- Lockstep tests that step until `loaded` arrives. Rejected: the step
  count would vary between runs, and so would every Scene after it.
- Inline Loads in Lockstep, with 0 workers. Rejected: the tests would never
  run the threaded path.
- Fire each `loaded` as soon as its Load completes. Rejected: the
  streaming policy sets priority by the order of its Loads, and out-of-order
  calls are harder to reason about in real-time runs.
- A silent repeated Load, so a game can send its wanted set each step.
  Rejected: a Command means do this once.
- Let a Load finish after its Unload, then drop it. Rejected: it spends a
  whole Load, and the game gets `loaded` for a Pack it has dropped.
- An Unload of a World that also unloads the Packs that hold its chunks.
  Rejected: Packs are independent (ADR 0003), and the game's list of its
  Packs would go wrong with no signal.
- Block startup on the Loads from `init`. Rejected: two rules for one
  Command, and a large first Load would hold the window shut.
- A progress fraction, as Godot and Unity give. Deferred: the streaming
  policy needs none, and a progress Query can be added later without a
  break.
- Draw nothing for a stale id. Rejected: a game that drops its Draws in
  the step that sends the Unload never shows the Fallback mesh, so the
  Fallback mesh flags a game bug, not a streaming race.

## Consequences

- Every game rebuilds. A game whose first `view` drew assets from `init`
  now draws without them for at least one Frame.
- A Lockstep run cannot measure load hitches. A real-time run measures the
  33 ms Frame target.
- The village example tracks its requested Packs.
- DESIGN.md "Load", guide/assets.md and guide/bridge.md change with the
  build, not with this record.
