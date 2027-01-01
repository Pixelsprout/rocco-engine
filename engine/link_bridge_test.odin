#+test
package engine

import "core:encoding/json"
import "core:fmt"
import "core:net"
import "core:strings"
import "core:testing"
import "core:time"

// A Lockstep run with a Driver, and a Runner that the test plays.
link_driven_open :: proc(t: ^testing.T, r: ^Link_Run, runner := true) -> (driver: net.TCP_Socket) {
	if runner { link_run_open(t, r) } else { link_run_init(r, {}) }
	err := bridge_open(&r.s.bridge, 0, context.allocator)
	testing.expect_value(t, err, nil)
	return driver_dial(t, bridge_transport_port(&r.s.bridge.transport))
}

link_driven_close :: proc(r: ^Link_Run, driver: net.TCP_Socket) {
	net.close(driver)
	bridge_close(&r.s.bridge)
	link_run_close(r)
}

link_driven_request :: proc(t: ^testing.T, r: ^Link_Run, driver: net.TCP_Socket, line: string, commands: ..Command) -> json.Object {
	driver_send(t, driver, line)
	driver_send(t, driver, "\n")
	bridge_poll(&r.s, wait = true)
	for first := true; r.s.bridge.transport.holding; first = false {
		if first { link_run_step(r, ..commands) } else { link_run_step(r) }
	}
	return driver_read_reply(t, driver)
}

json_text :: proc(value: json.Value) -> string {
	b := strings.builder_make(context.temp_allocator)
	_ = json.marshal_to_builder(&b, value, {sort_maps_by_key = true})
	return strings.to_string(b)
}

@(test)
test_a_step_reply_records_what_came_over_the_link_and_a_driver_can_replay_it :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	opening := [?]Command{fake_open_link("runner"), fake_tell("runner", "ask")}
	recorded: [dynamic]json.Value
	recorded.allocator = context.temp_allocator
	links, texts, bytes: []string
	{
		r: Link_Run
		driver := link_driven_open(t, &r)
		defer link_driven_close(&r, driver)
		first := link_driven_request(t, &r, driver, `{"op":"step"}`, ..opening[:])
		_, has_link := first["link"]
		testing.expect(t, !has_link)
		// A paused run opens the connection too.
		for _ in 0 ..< 3 { link_run_step(&r) }
		link_driven_request(t, &r, driver, `{"op":"step"}`)
		testing.expect_value(t, link_run_accept(t, &r), LINK_TEST_HELLO)
		driver_send(t, r.runner, LINK_TEST_READY + "\n#3\n\x00\xFFa")
		for _ in 0 ..< 2000 {
			if len(r.bytes) > 0 { break }
			reply := link_driven_request(t, &r, driver, `{"op":"step","n":2}`)
			entries, _ := reply["link"].(json.Array)
			append(&recorded, ..entries[:])
			time.sleep(time.Millisecond)
		}
		net.close(r.runner)
		r.runner = 0
		for _ in 0 ..< 2000 {
			if len(r.links) > 1 { break }
			reply := link_driven_request(t, &r, driver, `{"op":"step"}`)
			entries, _ := reply["link"].(json.Array)
			append(&recorded, ..entries[:])
			time.sleep(time.Millisecond)
		}
		links, texts, bytes = r.links[:], r.texts[:], r.bytes[:]
		expect_strings(t, links, `"Opened"`, `"Closed"`)
		expect_strings(t, texts, "runner " + LINK_TEST_READY)
		expect_strings(t, bytes, "runner \x00\xFFa")
	}
	testing.expect(t, len(recorded) >= 2)
	opened, _ := recorded[0].(json.Object)
	testing.expect_value(t, json_text(opened["links"]), `["Opened"]`)
	testing.expect_value(t, json_text(opened["ports"]), `[{"msg":"{\"ok\":true,\"protocol\":1,\"project\":null}","port":"runner"}]`)

	again: [dynamic]json.Value
	again.allocator = context.temp_allocator
	r: Link_Run
	driver := link_driven_open(t, &r, runner = false)
	defer link_driven_close(&r, driver)
	link_driven_request(t, &r, driver, `{"op":"step","link":{}}`, fake_open_link("runner"), fake_tell("runner", "ask"))
	for entry in recorded {
		at, _ := entry.(json.Object)["step"].(json.Integer)
		if gap := int(at) - int(r.s.steps) - 1; gap > 0 {
			link_driven_request(t, &r, driver, fmt.tprintf(`{{"op":"step","n":%v}}`, gap))
		}
		reply := link_driven_request(t, &r, driver, fmt.tprintf(`{{"op":"step","link":%v}}`, json_text(entry)))
		entries, _ := reply["link"].(json.Array)
		append(&again, ..entries[:])
	}
	expect_strings(t, r.links[:], ..links)
	expect_strings(t, r.texts[:], ..texts)
	expect_strings(t, r.bytes[:], ..bytes)
	testing.expect_value(t, len(again), len(recorded))
	for entry, i in recorded { testing.expect_value(t, json_text(again[i]), json_text(entry)) }
}

@(test)
test_a_driver_gives_each_event_of_a_link :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	driver := link_driven_open(t, &r, runner = false)
	defer link_driven_close(&r, driver)
	events := [?]string{`"Opened"`, `"Closed"`, `{"Lost":{"sent":1,"received":2}}`, `{"Failed":"AlreadyOpen"}`, `{"Failed":"NoRunner"}`, `{"Failed":"NotSupported"}`, `{"Failed":{"NotReached":"é"}}`, `{"Failed":{"Refused":"no"}}`}
	link_driven_request(t, &r, driver, fmt.tprintf(`{{"op":"step","n":2,"link":{{"links":[%v]}}}}`, strings.join(events[:], ",", context.temp_allocator)))
	expect_strings(t, r.links[:], ..events[:])
}

@(test)
test_a_driven_run_with_no_runner_and_no_link_gives_no_runner :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	driver := link_driven_open(t, &r, runner = false)
	defer link_driven_close(&r, driver)
	link_driven_request(t, &r, driver, `{"op":"step"}`, fake_open_link("runner"))
	// The next step decides, so a pause does not.
	for _ in 0 ..< 3 { link_run_step(&r) }
	reply := link_driven_request(t, &r, driver, `{"op":"step"}`)
	expect_strings(t, r.links[:], `{"Failed":"NoRunner"}`)
	testing.expect_value(t, json_text(reply["link"]), `[{"links":[{"Failed":"NoRunner"}],"port_bytes":[],"ports":[],"step":2}]`)
}

@(test)
test_a_step_refuses_a_bad_link_and_runs_nothing :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Link_Run
	driver := link_driven_open(t, &r)
	defer link_driven_close(&r, driver)
	shape := `"link" must be an object with "links", "ports" or "port_bytes", as in the step reply`
	for link in ([]string {
			`[]`,
			`{"links":"Opened"}`,
			`{"links":["Open"]}`,
			`{"links":[{"Failed":"Refused"}]}`,
			`{"links":[{"Lost":{"sent":-1,"received":0}}]}`,
			`{"ports":[{"port":"runner"}]}`,
			`{"port_bytes":[{"port":"runner","bytes":[1]}]}`,
			`{"port_bytes":[{"port":"runner","bytes":"!!!!"}]}`,
			`{"text":"x"}`,
		}) {
		reply := link_driven_request(t, &r, driver, fmt.tprintf(`{{"op":"step","link":%v}}`, link))
		expect_field(t, reply, "error", shape)
	}
	testing.expect_value(t, r.s.steps, 0)

	// This run has a real Runner by now, and two would give two stories.
	link_driven_request(t, &r, driver, `{"op":"step"}`, fake_open_link("runner"))
	link_driven_request(t, &r, driver, `{"op":"step"}`)
	reply := link_driven_request(t, &r, driver, `{"op":"step","link":{}}`)
	expect_field(t, reply, "error", "the Link of this run has a Runner already")
}
