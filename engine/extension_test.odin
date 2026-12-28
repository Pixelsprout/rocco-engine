#+test
package engine

import "../extensions/abi"
import "base:runtime"
import "core:strings"
import "core:testing"

// What the fake extension saw. Guarded by the Roc heap test lock.
Fake_Extension :: struct {
	api:       ^abi.Api,
	tells:     [8]string,
	tells_len: int,
	polls:     int,
	shutdowns: int,
	// poll delivers it on the port "town" when it is not empty.
	send:      string,
	sent:      abi.Deliver_Result,
}

g_fake_ports := [?]cstring{"town", "well", nil}
g_fake_extension: Fake_Extension
g_fake_hooks := abi.Extension {
	version = abi.VERSION,
	ports = raw_data(g_fake_ports[:]),
	on_tell = proc "c" (port: cstring, msg: [^]u8, len: uint) {
		context = fake_extension_context()
		f := &g_fake_extension
		f.tells[f.tells_len] = strings.concatenate({string(port), " ", string(msg[:len])}, context.temp_allocator)
		f.tells_len += 1
	},
	poll = proc "c" () {
		f := &g_fake_extension
		f.polls += 1
		if f.send != "" {
			f.sent = f.api.deliver(f.api.host, "town", raw_data(f.send), uint(len(f.send)))
		}
	},
	shutdown = proc "c" () {g_fake_extension.shutdowns += 1},
}

fake_extension_context :: proc "contextless" () -> (ctx: runtime.Context) {
	return (^Extension)(g_fake_extension.api.host).ctx
}

fake_extension_init :: proc "c" (api: ^abi.Api) -> ^abi.Extension {
	g_fake_extension.api = api
	return &g_fake_hooks
}

fake_tell :: proc(port, msg: string) -> Command {
	command := Command {
		tag = .Tell,
	}
	command.payload.tell = {port = roc_str_from_slice(port), msg = roc_str_from_slice(msg)}
	return command
}

@(private = "file")
listen_query :: proc(port: string) -> Query {
	return Query{tag = .Listen, payload = {listen = roc_str_from_slice(port)}}
}

@(test)
test_an_extension_gets_the_tells_of_its_ports_and_answers_the_next_frame :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	g_fake_extension = {}
	query := listen_query("town")
	defer roc_decref(query)
	s: State
	fake_host_init(&s, mode = .Lockstep, queries = {query})
	testing.expect_value(t, extension_add(&s.extensions, "fake", fake_extension_init, &s.ports), "")

	// A long string has its own Roc allocation, so the hook must copy it.
	g_fake.next_commands = {fake_tell("town", "a message longer than twenty-three bytes"), fake_tell("other", "no"), fake_tell("well", "")}
	frame_run(&s, fake_platform(1.0 / 120))
	g_fake.next_commands = nil
	testing.expect_value(t, g_fake_extension.tells_len, 2)
	testing.expect_value(t, g_fake_extension.tells[0], "town a message longer than twenty-three bytes")
	testing.expect_value(t, g_fake_extension.tells[1], "well ")
	testing.expect_value(t, g_fake_extension.polls, 1)
	testing.expect_value(t, g_fake.ports_len, 0)

	// poll runs before the steps, so its message reaches this Frame's step.
	g_fake_extension.send = "back"
	frame_run(&s, fake_platform(1.0 / 120))
	testing.expect_value(t, g_fake_extension.sent, abi.Deliver_Result.Queued)
	testing.expect_value(t, g_fake.ports_len, 1)
	testing.expect_value(t, g_fake.ports[0], Fake_Port{"town", "back"})

	fake_host_destroy(&s)
	testing.expect_value(t, g_fake_extension.shutdowns, 1)
}

@(test)
test_extension_deliver_refuses_and_reports_full :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	g_fake_extension = {}
	queue: Port_Queue
	port_queue_init(&queue, context.allocator)
	defer port_queue_destroy(&queue)
	e := Extensions{allocator = context.allocator}
	defer extensions_shutdown(&e)
	testing.expect_value(t, extension_add(&e, "fake", fake_extension_init, &queue), "")
	api := g_fake_extension.api
	deliver :: proc(api: ^abi.Api, port: cstring, msg: string) -> abi.Deliver_Result {
		return api.deliver(api.host, port, raw_data(msg), uint(len(msg)))
	}

	testing.expect_value(t, deliver(api, "other", "x"), abi.Deliver_Result.Refused)
	testing.expect_value(t, deliver(api, nil, "x"), abi.Deliver_Result.Refused)
	testing.expect_value(t, deliver(api, "town", "\xff"), abi.Deliver_Result.Refused)
	big := strings.repeat("x", PORT_QUEUE_MAX_BYTES - len("town"), context.temp_allocator)
	testing.expect_value(t, deliver(api, "town", strings.concatenate({big, "x"}, context.temp_allocator)), abi.Deliver_Result.Refused)
	testing.expect_value(t, deliver(api, "town", big), abi.Deliver_Result.Queued)
	testing.expect_value(t, deliver(api, "town", ""), abi.Deliver_Result.Full)
	testing.expect_value(t, len(queue.queue), 1)
}

@(test)
test_extension_add_refuses_a_bad_extension :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	g_fake_extension = {}
	e := Extensions{allocator = context.allocator}
	defer extensions_shutdown(&e)
	testing.expect_value(t, extension_add(&e, "none", proc "c" (api: ^abi.Api) -> ^abi.Extension {return nil}, nil), "did not start")
	old := proc "c" (api: ^abi.Api) -> ^abi.Extension {
		@(static) hooks: abi.Extension
		hooks = g_fake_hooks
		hooks.version = abi.VERSION + 1
		return &hooks
	}
	testing.expect_value(t, extension_add(&e, "old", old, nil), "has extension ABI version 2, and this host needs 1")
	hollow := proc "c" (api: ^abi.Api) -> ^abi.Extension {
		@(static) hooks: abi.Extension
		hooks = g_fake_hooks
		hooks.poll = nil
		return &hooks
	}
	testing.expect_value(t, extension_add(&e, "hollow", hollow, nil), "leaves out its ports or a hook")
	testing.expect_value(t, len(e.loaded), 0)

	testing.expect_value(t, extension_add(&e, "fake", fake_extension_init, nil), "")
	testing.expect_value(t, extension_add(&e, "twin", fake_extension_init, nil), `owns the port "town", which "fake" owns`)
	testing.expect_value(t, len(e.loaded), 1)
}

@(test)
test_extensions_load_names_the_bad_name :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := []struct {
		names: []string,
		rule:  string,
	} {
		{{""}, `names "", but a name has only a-z, 0-9, _ and -`},
		{{"../evil"}, `names "../evil", but a name has only a-z, 0-9, _ and -`},
		{{"missing"}, `names "missing", but /no/such/folder/missing`},
	}
	for c in cases {
		roc_heap_test_begin()
		defer roc_heap_test_end()
		strs := make([]Roc_Str, len(c.names), context.temp_allocator)
		for name, i in c.names {
			strs[i] = roc_str_from_slice(name)
		}
		// The Launch owns the list, as it does in host_build.
		launch := launch_default()
		launch.extensions = roc_list_from_slice(strs)
		defer roc_decref(launch)
		e: Extensions
		rule, ok := extensions_load(&e, launch.extensions, "/no/such/folder", nil, context.allocator)
		testing.expect(t, !ok)
		testing.expectf(t, strings.has_prefix(rule, c.rule), "got %v", rule)
	}
}

// A bad extension ends host_build before init, with nothing left to destroy.
@(test)
test_host_build_names_an_extension_that_does_not_load :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	roc_heap_test_begin()
	defer roc_heap_test_end()
	launch := launch_default()
	launch.extensions = roc_list_from_slice([]Roc_Str{roc_str_from_slice("missing")})
	g_fake = {launch_in = launch}
	s: State
	err := memory_init(&s.mem)
	testing.expect_value(t, err, nil)
	defer memory_shutdown(&s.mem)
	field, _, ok := host_build(&s, {assets_dir = NO_ASSETS_DIR, extensions_dir = "/no/such/folder"}, FAKE_GAME, fake_run_command)
	testing.expect(t, !ok)
	testing.expect_value(t, field, "extensions")
	testing.expect_value(t, g_fake.inits, 0)
}

@(test)
test_extensions_dir_from_the_env_or_the_program :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect_value(t, extensions_dir_from("/x", "/games/town"), "/x")
	testing.expect_value(t, extensions_dir_from("", "/games/town"), "/games/extensions")
	testing.expect_value(t, extensions_dir_from("", "town"), "./extensions")
}
