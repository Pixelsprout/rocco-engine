# 0065: An extension is a shared library that owns Ports

Status: proposed, 2026-12-26. Builds on: ADR 0018.

## Context

ADR 0018 made Ports the one channel between a game and the outside, and said
that an extension later feeds the same queue. `docs/research/scaling.md`
section 4c sketched the C ABI. The roadmap planned a database as its first
proof.

A WebSocket client came first. It needs little more than what Ports have: it
answers with events, not with the result of one question, so it does not need
`Ask`. It also proves the hard parts of the ABI: work off the main thread,
messages that arrive at any time, and more messages than the queue can hold.

## Decision

- `Launch.extensions : List(Str)` names the extensions. The host loads
  `extensions/<name>.so`, `.dylib` or `.dll` from the folder of the binary.
  `ROCCO_EXTENSIONS` gives another folder. A name has only `a-z`, `0-9`, `_`
  and `-`, so it cannot leave the folder.
- Any failure to load ends the run before the window opens. A game that names
  an extension needs it, and a missing one is a packaging mistake.
- A library exports `rocco_ext_init`. It takes the host's `Api` and returns an
  `Extension`: the ports it owns, and the hooks `on_tell`, `poll` and
  `shutdown`. Both structs start with a version, and the versions must match.
- One extension owns a port. The host gives it each `Tell` on that port, and
  takes messages from it for its own ports only.
- The Bridge and the extensions share one queue, with the drop rule and the
  size cap of ADR 0018. The queue moves out of the Bridge, so it runs in every
  mode.
- The host calls every hook on the main thread, and `deliver` works only
  there. `poll` runs once a Frame, also while the Bridge holds the run.
- `deliver` returns `Queued`, `Full` or `Refused`. After `Full`, the extension
  keeps the message for a later `poll`.
- The host never unloads a library, because a thread of it can still run.
- A web build loads no extension. A Launch that names one ends the run.
- `extensions/websocket` is the first extension, and `packages/websocket` is
  its pure half. It has no TLS, so it refuses `wss://` and never falls back to
  a plain connection.

## Considered options

- The sketch in `scaling.md`, where `deliver` works from any thread and
  returns nothing. Rejected: it needs a lock on the queue, and a full queue
  would lose messages without a word. A library that has a thread needs a
  buffer of its own anyway.
- `on_ask` in version 1. Rejected: `Ask` has no consumer yet, and its rules
  would be a guess. It comes with the first extension that answers a question,
  such as a database, and raises the version.
- Networking inside the host. Rejected: the roadmap keeps it out of the
  engine, and most games do not need it.
- A bundled TLS library. Rejected for now: it adds an archive and its security
  updates for each target. The system libraries differ on each OS.
- Skip an extension that does not load, and log it. Rejected: the game would
  start and then wait for a server that it can never reach.

## Consequences

- The Launch changed, so every game rebuilds.
- A run with an extension does not repeat step for step, because its messages
  come from outside. Lockstep and Headless do not change that.
- A game with an extension ships one library for each OS, and a release holds
  the libraries of `extensions/websocket`.
- A change to the ABI breaks each built extension. The version turns that into
  an error at the start.
- An extension is native code with every right of the game's process.
