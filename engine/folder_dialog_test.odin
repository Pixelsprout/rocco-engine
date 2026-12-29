#+test
package engine

import sapp "../sokol-odin/sokol/app"
import "core:encoding/json"
import "core:slice"
import "core:strings"
import "core:testing"

Fake_Choice :: struct {
	tag:    Choice_Tag,
	failed: Choice_Failure_Tag,
	text:   string,
}

// The system's dialog in a test. Each open of it adds one to opens.
Fake_Dialog :: struct {
	opens:        int,
	closes:       int,
	title, start: string,
	// open fails with it.
	refuses:      string,
	// take gives it once.
	choice:       Maybe(Folder_Choice),
	// close does not work yet.
	stays:        bool,
	// The mouse, for the cursor test.
	locked:       bool,
}

// Guarded by the Roc heap test lock.
g_fake_dialog: Fake_Dialog

fake_dialog_open :: proc(title, start: string) -> (why: string) {
	if g_fake_dialog.refuses != "" { return g_fake_dialog.refuses }
	g_fake_dialog.opens += 1
	g_fake_dialog.title = strings.clone(title, context.temp_allocator)
	g_fake_dialog.start = strings.clone(start, context.temp_allocator)
	return ""
}

fake_dialog_take :: proc() -> (choice: Folder_Choice, done: bool) {
	choice, done = g_fake_dialog.choice.?
	g_fake_dialog.choice = nil
	return
}

fake_dialog_close :: proc() -> (gone: bool) {
	g_fake_dialog.closes += 1
	return !g_fake_dialog.stays
}

fake_choose_folder :: proc(title := "", start := "") -> Command {
	return {tag = .ChooseFolder, payload = {choose_folder = {title = roc_str_from_slice(title), start = roc_str_from_slice(start)}}}
}

// Runs one step with these Commands.
dialog_test_step :: proc(s: ^State, commands: ..Command) {
	g_fake.next_commands = commands
	frame_run(s, fake_platform(s.clock.fixed_dt))
}

@(test)
test_a_chosen_folder_comes_in_a_later_step :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	g_fake_dialog = {}
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)

	dialog_test_step(&s, fake_choose_folder("Open a project", FOLDER_TEST_ROOT + "games"))
	testing.expect_value(t, g_fake_dialog.opens, 0)
	for _ in 0 ..< 3 {
		steps := g_fake.steps
		dialog_test_step(&s)
		testing.expect_value(t, g_fake.steps, steps + 1)
		testing.expect_value(t, len(g_fake.choices), 0)
	}
	testing.expect_value(t, g_fake_dialog.opens, 1)
	testing.expect_value(t, g_fake_dialog.title, "Open a project")
	testing.expect_value(t, g_fake_dialog.start, FOLDER_TEST_ROOT + "games")

	g_fake_dialog.choice = Folder_Choice{kind = .Chosen, text = FOLDER_TEST_ROOT + "games/é b"}
	dialog_test_step(&s)
	expect_choices(t, {tag = .Chosen, text = FOLDER_TEST_ROOT + "games/é b"})
	dialog_test_step(&s)
	testing.expect_value(t, len(g_fake.choices), 0)
	testing.expect_value(t, g_fake_dialog.opens, 1)
}

@(test)
test_a_second_request_is_refused_while_the_dialog_is_open :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	g_fake_dialog = {}
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	already_open := Fake_Choice{tag = .Failed, failed = .AlreadyOpen}

	dialog_test_step(&s, fake_choose_folder("one"), fake_choose_folder("two"))
	dialog_test_step(&s, fake_choose_folder("three"))
	expect_choices(t, already_open)
	dialog_test_step(&s)
	expect_choices(t, already_open)
	g_fake_dialog.choice = Folder_Choice{kind = .Cancelled}
	dialog_test_step(&s)
	expect_choices(t, {tag = .Cancelled})
	testing.expect_value(t, g_fake_dialog.opens, 1)
	testing.expect_value(t, g_fake_dialog.title, "one")

	dialog_test_step(&s, fake_choose_folder("four"))
	dialog_test_step(&s)
	testing.expect_value(t, g_fake_dialog.opens, 2)
	testing.expect_value(t, g_fake_dialog.title, "four")
}

@(test)
test_a_bad_title_or_start_opens_no_dialog :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	g_fake_dialog = {}
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	long := strings.repeat("é", FOLDER_DIALOG_TITLE_LIMIT / 2, context.temp_allocator)

	dialog_test_step(
		&s,
		fake_choose_folder("a\nb"),
		fake_choose_folder("a\x00"),
		fake_choose_folder(strings.concatenate({long, "a"}, context.temp_allocator)),
		fake_choose_folder(start = "games"),
		fake_choose_folder(start = FOLDER_TEST_ROOT + "a\x00b"),
		fake_choose_folder(long),
	)
	dialog_test_step(&s)
	bad_title, bad_start := Fake_Choice{tag = .Failed, failed = .BadTitle}, Fake_Choice{tag = .Failed, failed = .BadStart}
	expect_choices(t, bad_title, bad_title, bad_title, bad_start, bad_start)
	testing.expect_value(t, g_fake_dialog.opens, 1)
	testing.expect_value(t, g_fake_dialog.title, long)
}

@(test)
test_a_system_with_no_dialog_gives_the_reason :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	g_fake_dialog = {refuses = "no portal"}
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)

	dialog_test_step(&s, fake_choose_folder())
	dialog_test_step(&s)
	expect_choices(t, {tag = .Failed, failed = .NotAvailable, text = "no portal"})
	dialog_test_step(&s, fake_choose_folder())
	dialog_test_step(&s)
	expect_choices(t, {tag = .Failed, failed = .NotAvailable, text = "no portal"})
}

@(test)
test_a_path_that_is_not_utf8_is_a_failure :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	testing.expect_value(t, folder_choice_of_path("/a/é"), Folder_Choice{kind = .Chosen, text = "/a/é"})
	testing.expect_value(t, folder_choice_of_path("/a/\xff"), Folder_Choice{kind = .Not_Utf8})
	g_fake_dialog = {}
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)

	dialog_test_step(&s, fake_choose_folder())
	dialog_test_step(&s)
	g_fake_dialog.choice = folder_choice_of_path("/a/\xff")
	dialog_test_step(&s)
	expect_choices(t, {tag = .Failed, failed = .NotUtf8})
}

@(test)
test_a_windows_path_with_half_a_pair_is_not_utf8 :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	good := [?]u16{'C', ':', '\\', 0xE9, 0xD83D, 0xDE00, 0}
	testing.expect_value(t, folder_choice_of_wide(&good[0]), Folder_Choice{kind = .Chosen, text = `C:\é😀`})
	for bad in ([][4]u16{{'a', 0xD83D, 0, 0}, {0xD83D, 'a', 0, 0}, {0xDE00, 'a', 0, 0}, {0xD83D, 0xD83D, 0xDE00, 0}}) {
		units := bad
		testing.expect_value(t, folder_choice_of_wide(&units[0]), Folder_Choice{kind = .Not_Utf8})
	}
}

@(test)
test_a_portal_uri_gives_the_bytes_of_the_path :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for c in ([]struct {
			uri:  string,
			want: Folder_Choice,
		}{
		{"file:///home/pip", {kind = .Chosen, text = "/home/pip"}},
		{"file:///a%20b/%C3%A9%25", {kind = .Chosen, text = "/a b/é%"}},
		{"file:///a/%ff", {kind = .Not_Utf8}},
	}) {
		choice, ok := folder_choice_of_uri(c.uri)
		testing.expectf(t, ok, "%v", c.uri)
		testing.expect_value(t, choice, c.want)
	}
	for uri in ([]string{"", "sftp://host/a", "file://host/a", "file:///a%2", "file:///a%zz", "file:///a%00"}) {
		_, ok := folder_choice_of_uri(uri)
		testing.expectf(t, !ok, "%v", uri)
	}
}

// Lockstep and Headless take the same steps on each machine.
@(test)
test_a_run_that_must_repeat_opens_no_dialog :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	for mode in ([]Run_Mode{.Lockstep, .Headless}) {
		g_fake_dialog = {}
		s: State
		fake_host_init(&s, mode = mode, init_commands = []Command{fake_choose_folder()})
		defer fake_host_destroy(&s)

		dialog_test_step(&s)
		if testing.expect_value(t, len(g_fake.choices), 1) {
			testing.expect_value(t, g_fake.choices[0].failed, Choice_Failure_Tag.NotAvailable)
		}
		testing.expect_value(t, g_fake_dialog.opens, 0)
	}
}

// The up events of these go to the dialog.
@(test)
test_the_dialog_leaves_no_key_or_button_held :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	g_fake_dialog = {}
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	press :: proc(s: ^State) {
		key := sapp.Event{type = .KEY_DOWN, key_code = .ENTER}
		button := sapp.Event{type = .MOUSE_DOWN, mouse_button = .LEFT}
		input_on_event(&s.input, &key)
		input_on_event(&s.input, &button)
	}

	press(&s)
	dialog_test_step(&s, fake_choose_folder())
	testing.expect_value(t, g_fake.held_len, 1)
	testing.expect_value(t, g_fake.pointer.held_len, 1)
	dialog_test_step(&s)
	testing.expect_value(t, g_fake.held_len, 0)
	testing.expect_value(t, g_fake.pointer.held_len, 0)
	expect_mouse_buttons(t, g_fake.pointer.released[:g_fake.pointer.released_len], {0})

	press(&s)
	dialog_test_step(&s)
	testing.expect_value(t, g_fake.held_len, 1)
	g_fake_dialog.choice = Folder_Choice{kind = .Cancelled}
	dialog_test_step(&s)
	testing.expect_value(t, len(g_fake.choices), 1)
	testing.expect_value(t, g_fake.held_len, 0)
	testing.expect_value(t, g_fake.pointer.held_len, 0)
}

@(test)
test_a_locked_cursor_is_free_while_the_dialog_is_open :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	g_fake_dialog = {}
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)
	g_fake.cursor = .Locked
	run :: proc(s: ^State, commands: ..Command) {
		g_fake.next_commands = commands
		platform := fake_platform(s.clock.fixed_dt)
		platform.mouse_locked = g_fake_dialog.locked
		platform.lock_mouse = proc(locked: bool) {g_fake_dialog.locked = locked}
		frame_run(s, platform)
	}

	run(&s, fake_choose_folder())
	run(&s)
	testing.expect(t, !g_fake_dialog.locked)
	g_fake_dialog.choice = Folder_Choice{kind = .Cancelled}
	run(&s)
	testing.expect(t, g_fake_dialog.locked)
}

// The run waits for an open dialog that holds the window, and opens no other.
@(test)
test_the_end_of_the_run_closes_the_dialog :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	g_fake_dialog = {stays = true}
	s: State
	fake_host_init(&s)
	defer fake_host_destroy(&s)

	dialog_test_step(&s, fake_choose_folder())
	dialog_test_step(&s)
	testing.expect(t, !folder_dialog_end(&s.seam.dialog))
	// The person chose nothing here, so the game gets no answer.
	g_fake_dialog.choice = Folder_Choice{kind = .Cancelled}
	dialog_test_step(&s)
	expect_choices(t)
	testing.expect(t, !folder_dialog_end(&s.seam.dialog))
	g_fake_dialog.stays = false
	testing.expect(t, folder_dialog_end(&s.seam.dialog))
	testing.expect_value(t, g_fake_dialog.closes, 3)

	dialog_test_step(&s, fake_choose_folder())
	dialog_test_step(&s)
	testing.expect_value(t, g_fake_dialog.opens, 1)
	testing.expect_value(t, len(g_fake.choices), 1)
}

@(test)
test_a_driver_gives_the_choice :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	g_fake_dialog = {}
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	cases := []struct {
		choice: string,
		want:   Fake_Choice,
	} {
		{`{"Chosen":"` + FOLDER_TEST_ROOT + `é b"}`, {tag = .Chosen, text = FOLDER_TEST_ROOT + "é b"}},
		{`"Cancelled"`, {tag = .Cancelled}},
		{`"NotUtf8"`, {tag = .Failed, failed = .NotUtf8}},
		{`{"NotAvailable":"no portal"}`, {tag = .Failed, failed = .NotAvailable, text = "no portal"}},
	}
	for c in cases {
		g_fake.next_commands = {fake_choose_folder("Open", FOLDER_TEST_ROOT + "a")}
		step_run_send(t, &r, `{"op":"step"}`)
		step_run_until_reply(&r)
		line := driver_read_lines(t, r.driver, 1)
		testing.expectf(t, strings.contains(line, `"commands":[{"ChooseFolder":{"title":"Open","start":"` + FOLDER_TEST_ROOT + `a"}}]`), "got %v", line)

		step_run_request(t, &r, `{"op":"step","n":2}`)
		expect_choices(t)
		step_run_request(t, &r, strings.concatenate({`{"op":"step","choice":`, c.choice, "}"}, context.temp_allocator))
		expect_choices(t, c.want)
	}
	testing.expect_value(t, g_fake_dialog.opens, 0)
}

@(test)
test_a_bad_choice_runs_no_step :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	r: Step_Run
	step_run_open(t, &r)
	defer step_run_close(&r)
	shape := `"choice" must be {"Chosen":path}, "Cancelled", "NotUtf8" or {"NotAvailable":reason}`

	reply := step_run_request(t, &r, `{"op":"step","choice":"Cancelled"}`)
	testing.expect_value(t, reply["error"].(json.String), "no folder dialog is open")
	g_fake.next_commands = {fake_choose_folder()}
	step_run_request(t, &r, `{"op":"step"}`)
	for c in ([][2]string{{`"Chosen"`, shape}, {`7`, shape}, {`{}`, shape}, {`{"Chosen":7}`, shape}, {`{"Chosen":"a"}`, `"Chosen" must be an absolute path`}}) {
		reply = step_run_request(t, &r, strings.concatenate({`{"op":"step","choice":`, c[0], "}"}, context.temp_allocator))
		testing.expect_value(t, reply["error"].(json.String), c[1])
	}
	testing.expect_value(t, g_fake.steps, 1)
}

expect_choices :: proc(t: ^testing.T, want: ..Fake_Choice, loc := #caller_location) {
	testing.expectf(t, slice.equal(g_fake.choices, want), "got %v, want %v", g_fake.choices, want, loc = loc)
}
