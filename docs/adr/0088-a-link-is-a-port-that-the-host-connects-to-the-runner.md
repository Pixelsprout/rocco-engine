# 0088: A Link is a Port that the host connects to the Runner

Status: accepted, 2027-01-02. Ticket u6mzhjb3. Builds on
[ADR 0087](0087-a-runner-builds-and-starts-the-game-for-the-editor.md) and
[ADR 0018](0018-ports-begin-as-tell-and-listen-over-the-bridge.md).

## Context

The Editor must ask the Runner to build and start a game. ADR 0087 says that it does
so through a Link, and that no app can connect to anything else. A Link is the first
socket that a Rocco app opens, so three rules of the engine are at risk: a Frame waits
for nothing, `step` depends only on its arguments, and an app learns no secret that it
does not need.

## Decision

- `OpenLink(port)` makes one port of the app the Link. `Tell`, `Listen` and
  `Port.messages` work on it as on each port. `TellBytes` and `QueryResults.port_bytes`
  carry bytes, for the Scenes of a Watch.
- The host reads the address and the token from its environment and sends the `hello`
  itself. It connects only to 127.0.0.1. The app names neither.
- `Input.links` says if the Link opened, closed or failed, and how many messages are
  lost. A lost Link stays closed until the app sends `OpenLink` again.
- The host polls one socket that does not block, once in each Frame. At most 16 MiB
  waits in each direction. It drops the newest outgoing message, because the Runner
  must get a whole prefix of the requests, and the oldest incoming one, because the
  newest state matters most.
- Text goes as one line. Bytes go after a line with `#` and their count. JSON never
  starts with `#`, so a reader of lines alone still finds each line.
- All that the Link gives arrives as an argument of `step`. The Bridge records it in
  the `step` reply, and a Driver can give it back in a `step` request. That run opens
  no socket.

## Considered options

- A reserved port name that is always the Link. It needs no Command, but a name would
  have a hidden meaning, and an app could not say when to connect again.
- Commands and messages of their own, apart from Ports. The types are clearer, but
  each rule of a Port would exist twice.
- Text only, and a second connection for a Watch. Ticket csnjdrqm still measures which
  one a Watch uses.
- A thread for the socket. It saves one system call in a Frame, and needs a lock for
  each queue.
- Connect again by itself. The app must then learn that the Runner is a new one with
  no run, so a `Closed` is clearer.

## Consequences

- Each game must be built again, because `Input` and `QueryResults` grow.
- A game can send `OpenLink` too. It gets `NoRunner`, because the Runner takes its
  variables out of the environment of a game.
- Text and bytes arrive in two lists, so their order is not known. A byte message must
  say what it is.
- A run that plays on the Real clock records nothing, as it does for its Commands.
- One step can record 16 MiB, so a Bridge request can now have 128 MiB. That limit
  was 1 MiB.
