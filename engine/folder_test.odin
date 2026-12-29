#+test
package engine

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import "system"

// The start of an absolute path on this system.
FOLDER_TEST_ROOT :: "C:/" when ODIN_OS == .Windows else "/"

Fake_Folder_Answer :: struct {
	path:   string,
	tag:    Folder_Answer_Tag,
	failed: Folder_Failure_Tag,
	reason: string,
}

g_folder_test_gate: sync.Sema

fake_check_folder :: proc(path: string) -> Command {
	return {tag = .CheckFolder, payload = {check_folder = roc_str_from_slice(path)}}
}

// A temporary folder with these empty files.
folder_test_dir :: proc(t: ^testing.T, paths: ..string) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	for path in paths { files[path] = {} }
	return temp_assets_dir(t, files)
}

@(test)
test_each_folder_gets_its_answer_in_the_next_step_of_lockstep :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	dir := folder_test_dir(t, "project/assets/a.png", "files/.hidden", "fake/assets", "file")
	defer os.remove_all(dir)
	testing.expect_value(t, os.make_directory(fmt.tprintf("%v/empty", dir)), nil)
	testing.expect_value(t, os.make_directory(fmt.tprintf("%v/é b", dir)), nil)
	s: State
	fake_host_init(&s, mode = .Lockstep)
	defer fake_host_destroy(&s)
	want := []struct {
		name: string,
		tag:  Folder_Answer_Tag,
	}{{"project", .HasAssets}, {"files", .HasFiles}, {"fake", .HasFiles}, {"file", .Missing}, {"file/x", .Missing}, {"none", .Missing}, {"empty", .Empty}, {"é b", .Empty}, {"empty/", .Empty}, {"empty", .Empty}}

	commands := make([dynamic]Command, context.temp_allocator)
	for w in want {
		append(&commands, fake_check_folder(fmt.tprintf("%v/%v", dir, w.name)))
	}
	append(&commands, fake_check_folder("project"), fake_check_folder(""), fake_check_folder(FOLDER_TEST_ROOT + "a\x00b"))
	g_fake.next_commands = commands[:]
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, len(g_fake.folders), 0)
	frame_run(&s, fake_platform(s.clock.fixed_dt))

	if testing.expect_value(t, len(g_fake.folders), len(want) + 3) {
		for w, i in want {
			testing.expect_value(t, g_fake.folders[i], Fake_Folder_Answer{path = fmt.tprintf("%v/%v", dir, w.name), tag = w.tag})
		}
		for path, i in ([]string{"project", "", FOLDER_TEST_ROOT + "a\x00b"}) {
			testing.expect_value(t, g_fake.folders[len(want) + i], Fake_Folder_Answer{path = path, tag = .Failed, failed = .BadPath})
		}
	}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	testing.expect_value(t, len(g_fake.folders), 0)
}

@(test)
test_an_unreadable_folder_gives_the_reason :: proc(t: ^testing.T) {
	roc_heap_test_begin()
	defer roc_heap_test_end()
	defer free_all(context.temp_allocator)
	s: State
	fake_host_init(&s, mode = .Lockstep)
	defer fake_host_destroy(&s)
	s.seam.folders.look = proc(path: string) -> (Folder_Look, system.Error) {
		return .Missing, .Permission_Denied
	}

	g_fake.next_commands = {fake_check_folder(FOLDER_TEST_ROOT + "locked")}
	frame_run(&s, fake_platform(s.clock.fixed_dt))
	frame_run(&s, fake_platform(s.clock.fixed_dt))

	if testing.expect_value(t, len(g_fake.folders), 1) {
		got := g_fake.folders[0]
		testing.expect_value(t, got.failed, Folder_Failure_Tag.Unreadable)
		testing.expectf(t, strings.contains(got.reason, "ermission"), "%v", got.reason)
	}
}

// Only a superuser can read a folder with no permissions.
@(test)
test_a_locked_folder_is_unreadable :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		defer free_all(context.temp_allocator)
		dir := folder_test_dir(t, "locked/assets/a.png")
		defer os.remove_all(dir)
		path := fmt.tprintf("%v/locked", dir)
		testing.expect_value(t, os.chmod(path, {}), nil)
		defer os.chmod(path, os.perm(0o700))
		if _, err := os.open(path); err == nil { return }

		_, err := system.look_at_folder(path)
		testing.expect_value(t, err, system.Error(.Permission_Denied))
	}
}

// A drive that does not answer must not hold up a Frame, another folder or the
// end of the run.
@(test)
test_a_slow_folder_holds_up_nothing_else :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	f := Folder_Checks {
		look = proc(path: string) -> (Folder_Look, system.Error) {
			if path == FOLDER_TEST_ROOT + "slow" { sync.sema_wait(&g_folder_test_gate) }
			return .Empty, nil
		},
	}
	folder_checks_send(&f, FOLDER_TEST_ROOT + "slow")
	folder_checks_send(&f, FOLDER_TEST_ROOT + "fast")

	got: []Folder_Answer
	for _ in 0 ..< 1000 {
		got = folder_checks_take(&f)
		if len(got) > 0 { break }
		time.sleep(time.Millisecond)
	}
	if testing.expect_value(t, len(got), 1) {
		testing.expect_value(t, got[0].path, FOLDER_TEST_ROOT + "fast")
	}
	testing.expect_value(t, len(folder_checks_take(&f)), 0)

	folder_checks_close(&f)
	sync.sema_post(&g_folder_test_gate)
}

@(test)
test_more_folders_than_threads_all_get_an_answer :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	f := Folder_Checks {
		wait = true,
		look = proc(path: string) -> (Folder_Look, system.Error) {return .Empty, nil},
	}
	defer folder_checks_close(&f)
	for i in 0 ..< 3 * FOLDER_THREADS {
		folder_checks_send(&f, fmt.tprintf("%v%v", FOLDER_TEST_ROOT, i))
	}

	got := folder_checks_take(&f)
	if testing.expect_value(t, len(got), 3 * FOLDER_THREADS) {
		for answer, i in got {
			testing.expect_value(t, answer.path, fmt.tprintf("%v%v", FOLDER_TEST_ROOT, i))
		}
	}
}

@(test)
test_a_folder_path_is_absolute :: proc(t: ^testing.T) {
	for path in ([]string{"/", "/a b", "/a/../b"}) {
		testing.expectf(t, folder_path_ok(path, .MacOS) && folder_path_ok(path, .Other), "%q", path)
	}
	for path in ([]string{"", "a", "./a", "~/a", `C:\a`, "/a\x00"}) {
		testing.expectf(t, !folder_path_ok(path, .MacOS), "%q", path)
	}
	for path in ([]string{`C:\`, `c:/a`, `\\server\share\a`, "//server/share"}) {
		testing.expectf(t, folder_path_ok(path, .Windows), "%q", path)
	}
	// Windows reads the first two from the current drive and folder. The others
	// name a device.
	for path in ([]string{`\a`, "C:a", "C:", "a", "", "NUL", `\\.\pipe\x`, `\\?\C:\a`, "1:/a", "C:\\a\x00"}) {
		testing.expectf(t, !folder_path_ok(path, .Windows), "%q", path)
	}
}
