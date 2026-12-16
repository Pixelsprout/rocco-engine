# 0056: The Streaming policy caps Loads in flight and resident Chunks

Status: accepted, 2026-12-14. Grilled for the world streaming map
(dz7xx70d). Builds on: ADR 0046, ADR 0052, ADR 0053, ADR 0054, ADR 0055.
Amended by: ADR 0062 (a World's Far ground), for the fog end of a game
with a far layer.

## Context

The game picks the Chunks near the player, and the engine ships the policy
as a Roc package that any game imports. A package does not import the
platform (ADR 0046), so it cannot make Commands.

The job queue is FIFO, and the upload pass takes the oldest Load first
(ADR 0053). So the order of the Loads sets their priority, and a Load
cannot jump the queue once it is sent. An Unload of a loading Pack cancels
it (ADR 0054).

The host has fixed slot pools that the game sizes in its Launch Capacity.
A mesh that finds its pool full gets id 0. The policy cannot see slot use.

With 128 m chunks and a load radius of 244 m, 16 to 22 Chunks are wanted.
With an unload radius of 308 m, 16 to 32 stay resident.

## Decision

- `packages/stream`, module `Streaming`, is a pure state record that the
  game holds in its Model. It imports neither the platform nor collide.
- The module is named `Streaming`, not `Stream`, because Roc 0.1.0
  reserves `Stream` for a builtin type. Games write `import stream.Streaming`.
- The game loads the World and its base Pack. In the World's `loaded`, it
  calls `Streaming.init(config, { world, grid })`. The policy wants only the
  squares that have content. One state serves one World.
- Each step, `Streaming.update(state, { x, z })` returns
  `{ stream, unloads, loads }`: the new state, then the Unloads and the
  Loads as `{ name, column, row }` records. The game sends the Unloads,
  then the Loads, as Commands, so an Unload frees its slots before a Load
  in the same step. The game passes each Pack `loaded` back with
  `Streaming.loaded`. `Streaming.clear` gives `{ stream, unloads }`, with
  an Unload for every requested or loaded Chunk.
- The policy wants a Chunk when the nearest point of its square lies
  within the load radius, and drops it past the unload radius. The game
  sets the load radius to its fog end. The unload radius defaults to the
  load radius plus half a chunk.
- The policy loads nearest first from the player's position, with the
  player's own square first. It takes no speed or direction.
- At most `max_requests` Chunk Loads are in flight, 4 by default. Each time
  one completes or is cancelled, the policy picks the nearest wanted Chunk
  again.
- Resident plus requested Chunks never pass `max_chunks`. At the cap, the
  policy first unloads the farthest resident Chunk beyond the load radius.
  If there is none, it waits.
- The policy has no outrun signal. The hold of ADR 0055 stops the player
  at a pending tile, and the proof is a release run at top speed across
  the world with no held steps.

## Considered options

- Send every wanted Load at once. Rejected: the FIFO queue fixes the order
  at the step that sends them, so a Chunk that becomes the nearest while
  the player moves waits behind farther ones.
- Return Commands through a callback that the game gives. Rejected: it
  hides a platform dependency in a package.
- A look-ahead from the player's speed and direction. Rejected for now: at
  8 m/s a new Chunk enters the ring about 30 s before the player reaches
  it. A game that runs faster can add it as a config field.
- No cap on resident Chunks, with Capacity sized by a guide rule only.
  Rejected: a game that overruns its pool sees meshes go missing with no
  signal from the policy.
- An outrun signal that a game uses to slow the player. Rejected: the hold
  already keeps the player on the ground, and slowing down is a game's
  design.

## Consequences

- A game sizes its mesh Capacity as its base Pack meshes plus `max_chunks`
  times the most unique meshes in one Chunk. The guide gives this rule.
- The host's log for a full pool names the pool and the Capacity field,
  in place of "GPU texture upload failed".
- The game drops a Heightfield tile in the step that the policy unloads its
  Chunk, keyed by the record's column and row (ADR 0055).
