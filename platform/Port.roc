import QueryResults
import Vocabulary

## Builds the Tell Commands and the Listen Queries of a port, and reads the
## messages that `step` gets. A port is a named channel between your game and a
## Driver, an extension or the Runner. Send a Listen in `Scene.queries` every step for each
## port that you want to read.
##
## A Link is a port whose far end is the Runner, the program that starts games
## for the Editor. Open one with `Port.open_link` and read `Input.links` to learn
## if it opened. Only an app that a Runner started can have one, so a shipped
## game gets `Failed(NoRunner)`.
Port := [].{

	## Sends `msg` to `port`. A Driver reads it in the `step` reply. On a Link, the
	## Runner gets it as one line.
	tell : Str, Str -> Vocabulary.Command
	tell = |port, msg| Tell({ port, msg })

	## Sends `bytes` to the Runner. `port` must be a Link.
	tell_bytes : Str, List(U8) -> Vocabulary.Command
	tell_bytes = |port, bytes| TellBytes({ port, bytes })

	## Makes `port` the Link of this run.
	open_link : Str -> Vocabulary.Command
	open_link = |port| OpenLink(port)

	## Asks for the messages sent to `port` since the last step.
	listen : Str -> Vocabulary.Query
	listen = |port| Listen(port)

	## The messages that `port` received, in arrival order.
	messages : Vocabulary.QueryResults, Str -> List(Str)
	messages = |results, port| results.ports.keep_if(|row| row.port == port).map(|row| row.msg)

	## The byte messages that the Link `port` received, in arrival order.
	byte_messages : Vocabulary.QueryResults, Str -> List(List(U8))
	byte_messages = |results, port| results.port_bytes.keep_if(|row| row.port == port).map(|row| row.bytes)
}

expect Port.tell("town", "hi") == Tell({ port: "town", msg: "hi" })

## The Link has a Command to open it and one for bytes.
expect Port.tell_bytes("runner", [0, 255]) == TellBytes({ port: "runner", bytes: [0, 255] })
expect Port.open_link("runner") == OpenLink("runner")
expect Port.listen("town") == Listen("town")
expect Port.messages(QueryResults.empty, "town") == []
expect Port.messages({ ..QueryResults.empty, ports: [{ port: "a", msg: "1" }, { port: "town", msg: "2" }, { port: "town", msg: "" }] }, "town") == ["2", ""]

## A port gives only its own byte messages, and an empty one counts.
expect Port.byte_messages(QueryResults.empty, "runner") == []
expect Port.byte_messages({ ..QueryResults.empty, port_bytes: [{ port: "runner", bytes: [1] }, { port: "a", bytes: [2] }, { port: "runner", bytes: [] }] }, "runner") == [[1], []]
