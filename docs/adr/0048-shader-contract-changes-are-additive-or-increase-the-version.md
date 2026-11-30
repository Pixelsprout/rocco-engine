# 0048: Shader contract changes are additive or increase the version

Status: accepted, 2026-11-30.
Amends: ADR 0028 (Game shaders are Pack assets), for its rule that the
engine rejects an incompatible Shader asset.

## Context

Each Shader asset bakes the Prelude of the shader tools that built it. A
change to the Prelude reaches a game only when the game rebuilds its Pack,
but a change to the uniform lanes or bindings reaches it with the host.
The engine repo rebuilds every Shader asset on each build. unicorn-game
commits its Shader assets and rebuilds them by hand, so an old Pack can
meet a newer host, or the reverse when the engine checkout moves back.

The Unicorn game engine track holds six changes to the Prelude. Some fit in
free lanes. Ambient-only contact AO adds a binding. Soft shadows sized in
world units would change what `fog_color.w` means.

## Decision

- A change is additive when an old Shader asset draws exactly as before on
  the new host, and a new Shader asset draws the old look on an old host.
  New hook fields, Prelude code and new data in a free lane whose zero
  value means the old behaviour are additive. An additive change keeps the
  contract version.
- A change is breaking when a uniform lane changes meaning, a uniform block
  changes size, or a binding is added, removed or changes type. A breaking
  change increases the contract version by one.
- The host accepts one contract version. It rejects an older one with a
  message to rebuild the asset with the current shader tools, and a newer
  one with a message to update rocco. Both messages name the two numbers.
- Each breaking change increases the version when it lands. Breaking
  changes are not held back to share one increase.
- A hook input field never changes meaning, across contract versions too.
  To change one, remove or rename it, so a hook that reads it fails the
  asset build with its file and line.
- Each Shader asset records which Prelude it baked. When that differs from
  the host's Prelude, the host loads the asset and logs one warning.

## Considered options

- Every Prelude change increases the version. Rejected: unicorn-game would
  rebuild after almost every lighting change, though an additive change
  leaves its look alone.
- The host accepts two contract versions. Rejected: it doubles the lane
  filling and binding checks for one consumer that rebuilds with one
  command.
- Redefine a hook field in place. Rejected: hook source recompiles, so the
  game's look changes with no error.

## Consequences

- The engine shading in `engine/shaders/basic.glsl` and the Prelude are
  two copies of the same code. A CI check compares their shared functions.
- At the first increase, `platform/shader-tools/contract-v1/` becomes
  `contract/`, and the version lives only in `contract.json`.
- `docs/guides/shader-contract.md` lists the free lanes and who holds them.
