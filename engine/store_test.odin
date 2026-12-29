#+test
package engine

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "system"

Fake_Value_Result :: struct {
	key:    string,
	tag:    Value_Result_Tag,
	failed: Value_Failure_Tag,
	reason: string,
}

// An empty folder for the Stores of one test. The caller removes it.
store_test_dir :: proc(t: ^testing.T, loc := #caller_location) -> string {
	dir, err := os.make_directory_temp("", "rocco-store-*", context.temp_allocator)
	testing.expect_value(t, err, nil, loc)
	return dir
}

store_test_open :: proc(dir: string, name := "game") -> Store {
	return store_open({keeps = true, dir = dir}, name, context.temp_allocator)
}

fake_save_value :: proc(key, value: string) -> Command {
	return {tag = .SaveValue, payload = {save_value = {key = roc_str_from_slice(key), value = roc_str_from_slice(value)}}}
}

fake_remove_value :: proc(key: string) -> Command {
	return {tag = .RemoveValue, payload = {remove_value = roc_str_from_slice(key)}}
}

store_expect :: proc(t: ^testing.T, s: ^Store, want: ..Saved_Value, loc := #caller_location) {
	got := store_read(s, context.temp_allocator)
	if !testing.expect_value(t, len(got), len(want), loc) {
		return
	}
	for value, i in want {
		testing.expect_value(t, got[i].key, value.key, loc)
		testing.expect_value(t, got[i].value, value.value, loc)
	}
}

store_expect_problem :: proc(t: ^testing.T, got: Store_Problem, _: string, want: Store_Problem, loc := #caller_location) {
	testing.expect_value(t, got, want, loc)
}

@(test)
test_a_store_gives_back_each_value_in_key_order :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := store_test_dir(t)
	defer os.remove_all(dir)
	s := store_test_open(dir)

	store_expect(t, &s)
	store_save(&s, "theme", "dark")
	store_save(&s, "recent", "a\r\n\"é\"\x00b")
	store_save(&s, "empty", "")
	store_save(&s, "theme", "light")

	again := store_test_open(dir)
	store_expect(t, &again, {"empty", ""}, {"recent", "a\r\n\"é\"\x00b"}, {"theme", "light"})

	problem, _ := store_remove(&again, "recent")
	testing.expect_value(t, problem, Store_Problem.None)
	problem, _ = store_remove(&again, "never")
	testing.expect_value(t, problem, Store_Problem.None)
	store_expect(t, &s, {"empty", ""}, {"theme", "light"})

	other := store_test_open(dir, "other")
	store_expect(t, &other)
	problem, _ = store_remove(&other, "theme")
	testing.expect_value(t, problem, Store_Problem.None)
	store_expect(t, &s, {"empty", ""}, {"theme", "light"})
}

// Takes each name that a write of path has for its temporary file.
replace_test_block :: proc(t: ^testing.T, path: string) {
	for i in 1 ..= system.REPLACE_NAMES {
		testing.expect_value(t, os.make_directory(fmt.tprintf("%v.%v.tmp", path, i)), nil)
	}
}

@(test)
test_a_store_makes_its_missing_folders :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := store_test_dir(t)
	defer os.remove_all(dir)
	s := store_test_open(fmt.tprintf("%v/not/yet", dir))

	store_expect(t, &s)
	problem, why := store_save(&s, "a", "1")
	testing.expectf(t, problem == .None, "%v %v", problem, why)
	store_expect(t, &s, {"a", "1"})
}

// Keys that name another folder, a Windows device or the same file on a disk
// that ignores case.
@(test)
test_each_key_has_its_own_file_inside_the_folder_of_the_store :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := store_test_dir(t)
	defer os.remove_all(dir)
	s := store_test_open(fmt.tprintf("%v/in", dir))
	keys := []string{"..", "../../out", "/etc/x", `C:\x`, "a:b", "con", "nul.txt", "Key", "KEY", "key", "key.", "key ", "é", "e\u0301", "%", "%25", "\n"}

	for key in keys {
		problem, why := store_save(&s, key, key)
		testing.expectf(t, problem == .None, "%q: %v %v", key, problem, why)
	}
	got := store_read(&s, context.temp_allocator)
	testing.expect_value(t, len(got), len(keys))
	for saved in got {
		testing.expect_value(t, saved.value, saved.key)
	}

	outside, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
	testing.expect_value(t, len(outside), 1)
	files, _ := os.read_all_directory_by_path(s.dir, context.temp_allocator)
	testing.expect_value(t, len(files), len(keys))
	for file in files {
		testing.expectf(t, strings.has_prefix(file.name, "value-"), "%v", file.name)
		for char in file.name {
			testing.expectf(t, char < 128 && !(char >= 'A' && char <= 'Z') && !strings.contains_rune(`./\: `, char), "%v", file.name)
		}
	}
}

@(test)
test_a_key_or_a_value_past_its_limit_is_refused_and_not_cut :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := store_test_dir(t)
	defer os.remove_all(dir)
	s := store_test_open(dir)
	long := strings.repeat("k", STORE_KEY_LIMIT + 1, context.temp_allocator)
	large := strings.repeat("v", STORE_VALUE_LIMIT + 1, context.temp_allocator)

	store_expect_problem(t, store_save(&s, "", "v"), .Bad_Key)
	store_expect_problem(t, store_save(&s, long, "v"), .Bad_Key)
	store_expect_problem(t, store_remove(&s, ""), .Bad_Key)
	store_expect_problem(t, store_save(&s, long[1:], large[1:]), .None)
	store_expect_problem(t, store_save(&s, long[1:], large), .Too_Large)
	store_expect(t, &s, {long[1:], large[1:]})
}

@(test)
test_a_broken_file_is_left_out_and_the_other_values_stay :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := store_test_dir(t)
	defer os.remove_all(dir)
	s := store_test_open(dir)
	store_save(&s, "good", "1")
	put :: proc(t: ^testing.T, s: ^Store, name, text: string) {
		err := os.write_entire_file(fmt.tprintf("%v/%v", s.dir, name), transmute([]byte)text)
		testing.expect_value(t, err, nil)
	}
	put(t, &s, "value-bad", "\xff\xfe")
	put(t, &s, "value-large", strings.repeat("v", STORE_VALUE_LIMIT + 1, context.temp_allocator))
	// What a crash in a write leaves, and names that the host never writes.
	put(t, &s, "value-good.tmp", "2")
	put(t, &s, "value-", "3")
	put(t, &s, "value-%6b", "4")
	put(t, &s, "value-%zz", "5")
	put(t, &s, "value-Up", "6")
	put(t, &s, "notes", "7")
	testing.expect_value(t, os.make_directory(fmt.tprintf("%v/value-folder", s.dir)), nil)

	store_expect(t, &s, {"good", "1"})
	store_expect_problem(t, store_save(&s, "bad", "fixed"), .None)
	store_expect(t, &s, {"bad", "fixed"}, {"good", "1"})
}

@(test)
test_a_failed_write_keeps_the_old_value_and_gives_the_reason :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := store_test_dir(t)
	defer os.remove_all(dir)
	s := store_test_open(dir)
	store_save(&s, "a", "old")
	replace_test_block(t, fmt.tprintf("%v/value-a", s.dir))

	problem, why := store_save(&s, "a", "new")
	testing.expect_value(t, problem, Store_Problem.Write_Failed)
	testing.expectf(t, strings.contains(why, "value-a"), "%v", why)
	store_expect(t, &s, {"a", "old"})

	// A file where the folder must be.
	testing.expect_value(t, os.write_entire_file(fmt.tprintf("%v/rocco-file", dir), transmute([]byte)string("x")), nil)
	blocked := store_test_open(dir, "file")
	store_expect(t, &blocked)
	store_expect_problem(t, store_save(&blocked, "a", "1"), .Write_Failed)

	homeless := store_open({keeps = true, problem = "HOME is not set"}, "game", context.temp_allocator)
	store_expect(t, &homeless)
	problem, why = store_save(&homeless, "a", "1")
	testing.expect_value(t, problem, Store_Problem.Write_Failed)
	testing.expect_value(t, why, "HOME is not set")
}

@(test)
test_a_write_keeps_the_temporary_file_of_another_program :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := store_test_dir(t)
	defer os.remove_all(dir)
	s := store_test_open(dir)
	store_save(&s, "a", "old")
	for name in ([]string{"value-a.tmp", "value-a.1.tmp"}) {
		testing.expect_value(t, os.write_entire_file(fmt.tprintf("%v/%v", s.dir, name), transmute([]byte)string("theirs")), nil)
	}
	// No rename can replace this folder with a file.
	testing.expect_value(t, os.make_directory(fmt.tprintf("%v/value-b", s.dir)), nil)

	store_expect_problem(t, store_save(&s, "a", "new"), .None)
	store_expect_problem(t, store_save(&s, "b", "1"), .Write_Failed)
	store_expect(t, &s, {"a", "new"})
	files, _ := os.read_all_directory_by_path(s.dir, context.temp_allocator)
	testing.expect_value(t, len(files), 4)
	for name in ([]string{"value-a.tmp", "value-a.1.tmp"}) {
		bytes, _ := os.read_entire_file(fmt.tprintf("%v/%v", s.dir, name), context.temp_allocator)
		testing.expect_value(t, string(bytes), "theirs")
	}
}

// A run that keeps nothing gives the results of one that does, so its game
// takes the same steps on each machine.
@(test)
test_a_run_that_keeps_nothing_checks_a_write_and_reads_none :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	s := store_open({}, "game", context.temp_allocator)

	store_expect_problem(t, store_save(&s, "a", "1"), .None)
	store_expect_problem(t, store_remove(&s, "a"), .None)
	store_expect_problem(t, store_save(&s, "", "1"), .Bad_Key)
	store_expect_problem(t, store_save(&s, "a", strings.repeat("v", STORE_VALUE_LIMIT + 1, context.temp_allocator)), .Too_Large)
	store_expect(t, &s)
}

@(test)
test_the_store_is_in_the_folder_of_the_person :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	mac := proc(name: string) -> string {return "/Users/ana" if name == "HOME" else "/no"}
	linux := proc(name: string) -> string {return "/home/ana" if name == "HOME" else ""}
	xdg := proc(name: string) -> string {return "/data" if name == "XDG_DATA_HOME" else "/home/ana"}
	xdg_relative := proc(name: string) -> string {return "data" if name == "XDG_DATA_HOME" else "/home/ana"}
	windows := proc(name: string) -> string {return `C:\Users\ana\AppData\Roaming` if name == "APPDATA" else `C:\no`}
	none := proc(name: string) -> string {return ""}
	cases := []struct {
		system: Person_System,
		get:    proc(name: string) -> string,
		dir:    string,
	} {
		{.MacOS, mac, "/Users/ana/Library/Application Support"},
		{.Other, linux, "/home/ana/.local/share"},
		{.Other, xdg, "/data"},
		{.Other, xdg_relative, "/home/ana/.local/share"},
		{.Windows, windows, `C:\Users\ana\AppData\Roaming`},
	}
	for c in cases {
		dir, problem := store_person_dir(c.system, c.get)
		testing.expect_value(t, dir, c.dir)
		testing.expect_value(t, problem, "")
	}
	_, problem := store_person_dir(.MacOS, none)
	testing.expect_value(t, problem, "HOME is not set")
	_, problem = store_person_dir(.Windows, none)
	testing.expect_value(t, problem, "APPDATA is not set")
}

@(test)
test_only_a_real_clock_run_uses_the_folder_of_the_person :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	get := proc(name: string) -> string {return "/Users/ana" if name == "HOME" else ""}
	testing.expect_value(t, store_place("", .Real_Clock, .MacOS, get), Store_Place{keeps = true, dir = "/Users/ana/Library/Application Support"})
	for mode in ([]Run_Mode{.Lockstep, .Headless}) {
		testing.expect_value(t, store_place("", mode, .MacOS, get), Store_Place{})
		testing.expect_value(t, store_place("/tmp/s", mode, .MacOS, get), Store_Place{keeps = true, dir = "/tmp/s"})
	}
	testing.expect_value(t, store_place("/tmp/s", .Real_Clock, .MacOS, get), Store_Place{keeps = true, dir = "/tmp/s"})
}

@(test)
test_a_store_name_is_a_plain_folder_name :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for name in ([]string{"a", "con", "my-game_2", strings.repeat("a", 64, context.temp_allocator)}) {
		testing.expectf(t, store_name_ok(name), "%q", name)
	}
	for name in ([]string{"..", ".", "a/b", `a\b`, "Game", "a b", "a.", "a:b", "é", strings.repeat("a", 65, context.temp_allocator)}) {
		testing.expectf(t, !store_name_ok(name), "%q", name)
	}
}

// launch names the Store, so launch gets no values and init gets them all.
@(test)
test_init_gets_the_values_of_the_last_run_and_step_gets_each_result :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	dir := store_test_dir(t)
	defer os.remove_all(dir)
	launch := launch_default()
	launch.store = roc_str_from_slice("game")
	{
		s: State
		fake_host_init(&s, launch = launch, store = {keeps = true, dir = dir})
		defer fake_host_destroy(&s)
		testing.expect_value(t, len(g_fake.saved), 0)

		large := strings.repeat("v", STORE_VALUE_LIMIT + 1, context.temp_allocator)
		g_fake.next_commands = {fake_save_value("b", "a value of more than one short string"), fake_save_value("a", "1"), fake_save_value("a", large), fake_remove_value("b"), fake_save_value("b", "2"), fake_save_value("", "3")}
		frame_run(&s, fake_platform(s.clock.fixed_dt))
		testing.expect_value(t, len(g_fake.values), 0)
		frame_run(&s, fake_platform(s.clock.fixed_dt))
		want := []Fake_Value_Result{{key = "b", tag = .Saved}, {key = "a", tag = .Saved}, {key = "a", tag = .Failed, failed = .TooLarge}, {key = "b", tag = .Removed}, {key = "b", tag = .Saved}, {tag = .Failed, failed = .BadKey}}
		if testing.expect_value(t, len(g_fake.values), len(want)) {
			for result, i in want {
				testing.expect_value(t, g_fake.values[i], result)
			}
		}
		frame_run(&s, fake_platform(s.clock.fixed_dt))
		testing.expect_value(t, len(g_fake.values), 0)
	}
	launch = launch_default()
	launch.store = roc_str_from_slice("game")
	s: State
	fake_host_init(&s, launch = launch, store = {keeps = true, dir = dir})
	defer fake_host_destroy(&s)
	testing.expect_value(t, len(g_fake.launch_saved), 0)
	if testing.expect_value(t, len(g_fake.saved), 2) {
		testing.expect_value(t, g_fake.saved[0], Saved_Value{"a", "1"})
		testing.expect_value(t, g_fake.saved[1], Saved_Value{"b", "2"})
	}
}

@(test)
test_with_no_store_a_write_fails :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	dir := store_test_dir(t)
	defer os.remove_all(dir)
	s: State
	fake_host_init(&s, store = {keeps = true, dir = dir})
	defer fake_host_destroy(&s)

	g_fake.next_commands = {fake_save_value("a", "1"), fake_remove_value("a")}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	frame_run(&s, fake_platform(s.clock.fixed_dt))

	if testing.expect_value(t, len(g_fake.values), 2) {
		testing.expect_value(t, g_fake.values[0], Fake_Value_Result{key = "a", tag = .Failed, failed = .NoStore})
		testing.expect_value(t, g_fake.values[1], Fake_Value_Result{key = "a", tag = .Failed, failed = .NoStore})
	}
	files, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
	testing.expect_value(t, len(files), 0)
}
