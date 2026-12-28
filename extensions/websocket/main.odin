// The websocket extension: WebSocket clients on the port "websocket".
// packages/websocket makes its Tells and reads its events. Build it with
// roc scripts/build.roc extension websocket.
package rocco_websocket

import "../abi"
import "base:builtin"
import "base:runtime"

PORT :: "websocket"

g_ports := [?]cstring{PORT, nil}
g_extension := abi.Extension {
	version  = abi.VERSION,
	ports    = raw_data(g_ports[:]),
	on_tell  = on_tell,
	poll     = poll,
	shutdown = shutdown,
}
g_api: ^abi.Api
g_client: Client

@(export)
rocco_ext_init :: proc "c" (api: ^abi.Api) -> ^abi.Extension {
	if api.version != abi.VERSION {
		return nil
	}
	g_api = api
	return &g_extension
}

on_tell :: proc "c" (port: cstring, msg: [^]u8, len: uint) {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	if problem := client_tell(&g_client, string(msg[:len])); problem != "" {
		g_api.log(g_api.host, raw_data(problem), uint(builtin.len(problem)))
	}
}

poll :: proc "c" () {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	client_poll(&g_client, read = events_deliver())
	events_deliver()
}

shutdown :: proc "c" () {
	context = runtime.default_context()
	client_destroy(&g_client)
	free_all(context.temp_allocator)
}

// all is false when the queue is full. The rest waits for the next poll.
@(private = "file")
events_deliver :: proc() -> (all: bool) {
	taken := 0
	defer remove_range(&g_client.events, 0, taken)
	for event in g_client.events {
		if g_api.deliver(g_api.host, PORT, raw_data(event), uint(len(event))) == .Full {
			return false
		}
		delete(event)
		taken += 1
	}
	return true
}
