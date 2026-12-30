# Editor Watch handoff

Keep an existing agent in control of a game while the Editor watches the same run. The first question for the next agent is whether the Editor can receive typed snapshots without changing what a JSON Driver sends or receives.

## Start here

Read [ADR 0042](../adr/0042-the-editor-is-a-rocco-app-that-watches-over-the-bridge.md) and [the Bridge guide](../../guide/bridge.md). Use the [Dex workflow](../agents/issue-tracker.md). Run `dex show 4e3wbyyp --full` first. Its spike evidence includes the exact tuple shape, compiler versions and test values. The throwaway fixture is absent from this branch. Recreate it under [spikes](../../spikes/README.md) if needed.

| Dex task | Next decision |
| --- | --- |
| `4e3wbyyp` | Finish the partial Odin to Roc proof. Identify what the glue can derive from [Vocabulary](../../platform/Vocabulary.roc) and what needs explicit conversion. |
| `7ka4fulr` | Implement Editor 1a independently. Establish Driver authority and Observer isolation before adding a binary reader. |
| `csnjdrqm` | Once both above are done, run the mixed-client integration tests in this ticket. Show how bytes reach the Editor and who owns each buffer. |
| `v54r3fta` | Compare equal payloads at the same update rate. Report game thread cost separately from worker time and snapshot age. Feed the decision back to Editor 1c, `cq1gm8fd`. |

## What the spike establishes

An Odin encoder produced positional CBOR that Roc decoded into typed rows with the same library as [LaraRoc BoardWire](https://github.com/Pixelsprout/lararoc/blob/main/examples/signals-app/BoardWire.roc). The test passed literal bytes into Roc. It exercised neither a socket nor a live game. Parent indices and paths were supplied by hand. Verify instance identity with two copies of the same Prefab before relying on selection across frames.

## Where to investigate

- Follow [the transport](../../engine/bridge_transport.odin) from its single Driver socket through JSON line framing and reply writes. Keep the existing JSON path available. Negotiate a version and codec before sending binary data. Decide how to frame Watch data so a legacy reader never sees it.
- Keep ordinary Ports opaque. An unknown peer may speak any application protocol. Put the schema in the two adapters. Check frame length and version before allocating or decoding. A bounded input alone does not prove a bounded decoder.
- Trace the lifetime of a Scene across the next step before passing it to a worker. Demonstrate safe ownership when a slow Watch is replaced or disconnected. Avoid serializing JSON only to parse it again for binary delivery.
- Treat [draft PR #104](https://github.com/Pixelsprout/rocco-engine/pull/104) as an optional Link implementation. The spike requires no extension ABI change. Recheck the draft before depending on its queue or polling semantics.

## Suggested skills

Use `/grilling` to settle framing and ownership choices, then `/implement` for one unblocked Dex task at a time. Record evidence in Dex before closing each task.
