#+test
package engine

import "core:encoding/json"
import "core:fmt"
import "core:net"
import "core:os"
import "core:testing"

@(private = "file")
session_path :: proc(folder: string) -> string {
	return fmt.tprintf("%v/.rocco/session.json", folder)
}

@(private = "file")
session_read :: proc(t: ^testing.T, folder: string) -> json.Object {
	data, err := os.read_entire_file(session_path(folder), context.temp_allocator)
	testing.expect_value(t, err, nil)
	return driver_parse(t, string(data))
}

@(test)
test_the_session_file_names_the_port_the_process_and_the_driver :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	folder := test_temp_dir(t, "rocco-session")
	defer os.remove_all(folder)
	r: Step_Run
	step_run_open(t, &r)
	port := bridge_transport_port(&r.s.bridge.transport)

	bridge_session_open(&r.s, folder, bridge_transport_port(&r.s.bridge.transport))
	session := session_read(t, folder)
	testing.expect_value(t, session["port"].(json.Integer), i64(port))
	testing.expect_value(t, session["pid"].(json.Integer), i64(os.get_pid()))
	_, no_driver := session["driver"].(json.Null)
	testing.expect(t, no_driver)

	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	testing.expect_value(t, session_read(t, folder)["driver"].(json.String), "agent")
	observer := observer_dial(t, &r, "editor")
	defer net.close(observer)
	testing.expect_value(t, session_read(t, folder)["driver"].(json.String), "agent")

	net.close(r.driver)
	for r.s.bridge.transport.driver != nil {
		bridge_poll(&r.s, wait = false)
	}
	bridge_poll(&r.s, wait = false)
	_, no_driver = session_read(t, folder)["driver"].(json.Null)
	testing.expect(t, no_driver)

	r.driver = driver_dial(t, port)
	step_run_close(&r)
	testing.expect(t, !os.exists(session_path(folder)))
}

@(test)
test_a_stale_session_file_is_replaced_and_a_newer_run_keeps_its_own :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	folder := test_temp_dir(t, "rocco-session")
	defer os.remove_all(folder)
	testing.expect_value(t, os.make_directory(fmt.tprintf("%v/.rocco", folder)), nil)
	testing.expect_value(t, os.write_entire_file(session_path(folder), "half a fi"), nil)
	r: Step_Run
	step_run_open(t, &r)

	bridge_session_open(&r.s, folder, bridge_transport_port(&r.s.bridge.transport))
	testing.expect_value(t, session_read(t, folder)["port"].(json.Integer), i64(bridge_transport_port(&r.s.bridge.transport)))

	newer := fmt.tprintf(`{{"port":7879,"pid":%v,"driver":null}}`, os.get_pid() + 1)
	testing.expect_value(t, os.write_entire_file(session_path(folder), newer), nil)
	step_run_request(t, &r, `{"op":"hello","name":"agent"}`)
	testing.expect_value(t, session_read(t, folder)["port"].(json.Integer), 7879)
	step_run_close(&r)
	testing.expect_value(t, session_read(t, folder)["port"].(json.Integer), 7879)
}

@(test)
test_a_folder_that_takes_no_session_file_does_not_stop_the_run :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	folder := test_temp_dir(t, "rocco-session")
	defer os.remove_all(folder)
	testing.expect_value(t, os.write_entire_file(fmt.tprintf("%v/.rocco", folder), "a file"), nil)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)

	bridge_session_open(&r.s, folder, bridge_transport_port(&r.s.bridge.transport))

	testing.expect_value(t, step_run_request(t, &r, `{"op":"step"}`)["steps"].(json.Integer), 1)
}
