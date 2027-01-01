#+test
package engine

import "core:encoding/json"
import "core:fmt"
import "core:net"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"

// Sends one request on socket, polls as frame_cb does until the reply arrives,
// and reads it. A poll does not block while a step is owed, so it can run
// before the request arrives.
observer_request :: proc(t: ^testing.T, r: ^Step_Run, socket: net.TCP_Socket, line: string) -> json.Object {
	driver_send(t, socket, line)
	driver_send(t, socket, "\n")
	fd := []Bridge_Poll_Fd{bridge_poll_fd(socket, read = true, write = false)}
	for !bridge_poll_ready(fd[0]) {
		bridge_poll(&r.s, wait = false)
		bridge_poll_wait(fd, block = false)
	}
	return driver_read_reply(t, socket)
}

observer_dial :: proc(t: ^testing.T, r: ^Step_Run, name: string) -> net.TCP_Socket {
	socket := driver_dial(t, bridge_transport_port(&r.s.bridge.transport))
	hello := observer_request(t, r, socket, fmt.tprintf(`{{"op":"hello","role":"observer","name":%q}}`, name))
	testing.expect_value(t, hello["role"].(json.String), "observer")
	return socket
}

@(private = "file")
expect_refused :: proc(t: ^testing.T, reply: json.Object, error: string, loc := #caller_location) {
	testing.expect_value(t, reply["ok"].(json.Boolean), false, loc)
	got, _ := reply["error"].(json.String)
	testing.expect_value(t, got, error, loc)
}

@(test)
test_two_observers_read_the_run_while_a_driver_steps_it :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	editor := observer_dial(t, &r, "editor")
	defer net.close(editor)
	logger := observer_dial(t, &r, "logger")
	defer net.close(logger)

	step_run_send(t, &r, `{"op":"step","n":3}`)
	step_run_frame(&r)

	for observer in ([]net.TCP_Socket{editor, logger}) {
		scene := observer_request(t, &r, observer, `{"op":"scene"}`)
		testing.expect_value(t, scene["steps"].(json.Integer), 1)
	}
	step_run_until_reply(&r)
	testing.expect_value(t, driver_read_reply(t, r.driver)["steps"].(json.Integer), 3)
}

@(test)
test_hello_names_the_process_its_role_and_the_driver :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	observer := driver_dial(t, bridge_transport_port(&r.s.bridge.transport))
	defer net.close(observer)
	hello_editor :: `{"op":"hello","role":"observer","name":"editor"}`

	hello := observer_request(t, &r, observer, hello_editor)
	testing.expect_value(t, hello["name"].(json.String), "editor")
	testing.expect_value(t, hello["role"].(json.String), "observer")
	_, no_driver := hello["driver"].(json.Null)
	testing.expect(t, no_driver)
	testing.expect(t, hello["pid"].(json.Integer) > 0)
	capabilities := hello["capabilities"].(json.Array)
	testing.expect_value(t, len(capabilities), 5)
	for want, i in ([]string{"observers", "hear", "close", "screenshot", "play"}) {
		testing.expect_value(t, capabilities[i].(json.String), want)
	}

	hello = step_run_request(t, &r, `{"op":"hello"}`)
	testing.expect_value(t, hello["role"].(json.String), "driver")
	testing.expect_value(t, hello["driver"].(json.String), "unnamed")
	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	hello = observer_request(t, &r, observer, hello_editor)
	testing.expect_value(t, hello["driver"].(json.String), "agent")
}

@(test)
test_an_observer_cannot_change_the_run :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","devices":true}`)
	observer := observer_dial(t, &r, "editor")
	defer net.close(observer)

	for op in ([]string{"step", "tell", "inject", "close", "quit"}) {
		reply := observer_request(t, &r, observer, fmt.tprintf(`{{"op":%q,"port":"echo","msg":"hi","events":[]}}`, op))
		expect_refused(t, reply, fmt.tprintf("an Observer cannot send %q", op))
	}
	expect_refused(t, observer_request(t, &r, observer, `{"op":"hello","devices":true}`), "an Observer cannot turn devices on")
	expect_refused(t, observer_request(t, &r, observer, `{"op":"hello","role":"driver"}`), "a connection keeps its first role")

	testing.expect(t, bridge_devices_on(&r.s.bridge))
	testing.expect(t, !r.s.bridge.quit)
	testing.expect_value(t, r.s.bridge.owed_steps, 0)
	testing.expect_value(t, len(r.s.bridge.ports.queue), 0)
}

@(test)
test_an_observer_hears_each_command_when_its_step_ends :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	observer := observer_dial(t, &r, "logger")
	defer net.close(observer)
	hear := observer_request(t, &r, observer, `{"op":"hear"}`)
	testing.expect_value(t, hear["ok"].(json.Boolean), true)

	tell := Command{tag = .Tell}
	tell.payload.tell = {port = roc_str_from_slice("door"), msg = roc_str_from_slice("a,\nb")}
	g_fake.next_commands = {fake_log("ready"), tell}
	step_run_send(t, &r, `{"op":"step","n":3}`)
	step_run_frame(&r)
	testing.expect(t, r.s.bridge.transport.holding)
	testing.expect_value(t, driver_read_lines(t, observer, 2), `{"event":"command","steps":1,"command":{"Log":"ready"}}` + "\n" + `{"event":"command","steps":1,"command":{"Tell":{"port":"door","msg":"a,\nb"}}}` + "\n")

	step_run_frame(&r)
	g_fake.next_commands = {fake_unload("room")}
	step_run_frame(&r)
	testing.expect_value(t, driver_read_lines(t, observer, 1), `{"event":"command","steps":3,"command":{"Unload":"room"}}` + "\n")
	testing.expect_value(t, len(driver_read_reply(t, r.driver)["commands"].(json.Array)), 3)
}

@(test)
test_only_an_observer_can_hear :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)

	expect_refused(t, step_run_request(t, &r, `{"op":"hear"}`), "only an Observer can hear a run")
}

// Nobody reads the Observer's socket while the steps run. A send that waits
// for it would hang the test.
@(test)
test_a_slow_observer_loses_the_old_lines_and_learns_how_many :: proc(t: ^testing.T) {
	STEPS :: 1024
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	observer := observer_dial(t, &r, "slow")
	defer net.close(observer)
	observer_request(t, &r, observer, `{"op":"hear"}`)

	msg := strings.repeat("x", 16 * 1024, context.allocator)
	defer delete(msg)
	for _ in 0 ..< STEPS {
		g_fake.next_commands = {fake_log(msg)}
		reply := step_run_request(t, &r, `{"op":"step"}`)
		testing.expect_value(t, reply["ok"].(json.Boolean), true)
		free_all(context.temp_allocator)
	}

	testing.expect_value(t, net.set_blocking(observer, false), nil)
	lines: Json_Lines
	json_lines_init(&lines, context.allocator)
	defer json_lines_destroy(&lines)
	buf := make([]u8, 64 * 1024)
	defer delete(buf)
	lost, heard, last: i64
	for last < STEPS {
		bridge_poll(&r.s, wait = false)
		n, err := net.recv_tcp(observer, buf)
		if err == .Would_Block {
			continue
		}
		if err != nil || n == 0 {
			testing.fail_now(t, "the host dropped a slow Observer")
		}
		json_lines_push(&lines, buf[:n])
		for {
			line, status := json_lines_next(&lines)
			if status == .None {
				break
			}
			event := driver_parse(t, line)
			switch event["event"].(json.String) {
			case "lost":
				lost += event["count"].(json.Integer)
				last += event["count"].(json.Integer)
			case "command":
				heard += 1
				last += 1
				testing.expect_value(t, event["steps"].(json.Integer), last)
			}
			free_all(context.temp_allocator)
		}
	}
	testing.expect(t, lost > 0)
	testing.expect_value(t, lost + heard, STEPS)
}

@(test)
test_a_lost_observer_leaves_the_driver_and_the_others :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	lost := observer_dial(t, &r, "lost")
	observer_request(t, &r, lost, `{"op":"hear"}`)
	kept := observer_dial(t, &r, "kept")
	defer net.close(kept)
	observer_request(t, &r, kept, `{"op":"hear"}`)

	step_run_send(t, &r, `{"op":"step","n":3}`)
	net.close(lost)
	for i in 1 ..= 3 {
		g_fake.next_commands = {fake_log("on")}
		step_run_frame(&r)
		bridge_poll(&r.s, wait = false)
		testing.expect_value(t, driver_read_lines(t, kept, 1), fmt.tprintf("{{\"event\":\"command\",\"steps\":%v,\"command\":{{\"Log\":\"on\"}}}}\n", i))
	}
	testing.expect_value(t, driver_read_reply(t, r.driver)["steps"].(json.Integer), 3)
	for len(r.s.bridge.transport.connections) > 2 {
		bridge_poll(&r.s, wait = false)
	}
}

// The steps of a Driver that has gone still run, and an Observer still reads.
@(test)
test_a_lost_driver_leaves_the_observers_and_frees_the_run :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	observer := observer_dial(t, &r, "editor")
	defer net.close(observer)

	step_run_send(t, &r, `{"op":"step","n":2}`)
	net.close(r.driver)
	step_run_until_reply(&r)
	testing.expect_value(t, r.s.steps, 2)

	hello := observer_request(t, &r, observer, `{"op":"hello","name":"editor"}`)
	_, no_driver := hello["driver"].(json.Null)
	testing.expect(t, no_driver)
	r.driver = driver_dial(t, bridge_transport_port(&r.s.bridge.transport))
	testing.expect_value(t, step_run_request(t, &r, `{"op":"step"}`)["steps"].(json.Integer), 3)
}

@(test)
test_a_second_driver_waits_unless_it_names_its_role :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	port := bridge_transport_port(&r.s.bridge.transport)
	waiting := driver_dial(t, port)
	named := driver_dial(t, port)
	defer net.close(named)

	driver_send(t, waiting, `{"op":"step"}` + "\n")
	for _ in 0 ..< 3 {
		bridge_poll(&r.s, wait = false)
	}
	testing.expect_value(t, r.s.bridge.owed_steps, 0)
	expect_refused(t, observer_request(t, &r, named, `{"op":"hello","role":"driver","name":"bot"}`), `"agent" drives this run`)
	testing.expect_value(t, step_run_request(t, &r, `{"op":"step"}`)["steps"].(json.Integer), 1)

	net.close(r.driver)
	r.driver = waiting
	for r.s.bridge.owed_steps == 0 {
		bridge_poll(&r.s, wait = false)
	}
	step_run_until_reply(&r)
	testing.expect_value(t, driver_read_reply(t, waiting)["steps"].(json.Integer), 2)
}

@(test)
test_a_waiting_driver_that_leaves_runs_nothing :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	gone := driver_dial(t, bridge_transport_port(&r.s.bridge.transport))
	driver_send(t, gone, `{"op":"quit"}` + "\n")
	for len(r.s.bridge.transport.connections) < 2 {
		bridge_poll(&r.s, wait = false)
	}

	net.close(gone)
	for _ in 0 ..< 1000 {
		if len(r.s.bridge.transport.connections) == 1 {
			break
		}
		bridge_poll(&r.s, wait = false)
		time.sleep(time.Millisecond)
	}

	testing.expect_value(t, len(r.s.bridge.transport.connections), 1)
	testing.expect(t, !r.s.bridge.quit)
}

// The Driver sends the same requests in both runs. With observed, an Observer
// hears the run and reads its Scene in the middle of each request.
@(private = "file")
replay_scenes :: proc(t: ^testing.T, observed: bool) -> []string {
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	observer: net.TCP_Socket
	if observed {
		observer = observer_dial(t, &r, "editor")
		observer_request(t, &r, observer, `{"op":"hear"}`)
	}
	defer if observed { net.close(observer) }

	scenes := make([dynamic]string, context.temp_allocator)
	for request in ([]string{`{"op":"step","n":2,"held":["W"],"mouse":[3,1]}`, `{"op":"step","n":3,"tap":["Space"]}`, `{"op":"step","held":["A"]}`}) {
		step_run_send(t, &r, request)
		for r.s.bridge.transport.holding {
			step_run_frame(&r)
			// The game moves its Draw by the Input that the step got.
			moved := g_fake.draws[0] if len(g_fake.draws) > 0 else Draw{id = 1}
			moved.pos.x += f32(g_fake.held_len) + g_fake.mouse.x
			moved.pos.y += f32(g_fake.pressed_len)
			g_fake.draws = slice.clone([]Draw{moved}, context.temp_allocator)
			if observed {
				observer_request(t, &r, observer, `{"op":"scene"}`)
				observer_request(t, &r, observer, `{"op":"stats"}`)
			}
		}
		driver_read_reply(t, r.driver)
		step_run_send(t, &r, `{"op":"scene"}`)
		append(&scenes, driver_read_lines(t, r.driver, 1))
	}
	return scenes[:]
}

@(test)
test_a_replay_gives_the_same_scenes_with_an_observer :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)

	alone := replay_scenes(t, observed = false)
	observed := replay_scenes(t, observed = true)

	testing.expect(t, alone[0] != alone[2])
	for scene, i in alone {
		testing.expect_value(t, observed[i], scene)
	}
}
