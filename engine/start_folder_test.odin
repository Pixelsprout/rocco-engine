#+test
package engine

import "core:os"
import "core:testing"

@(private = "file")
fixed_folder :: proc() -> string {
	return FOLDER_TEST_ROOT + "home/pip"
}

@(test)
test_only_a_real_clock_run_gets_the_folder_of_the_start :: proc(t: ^testing.T) {
	for mode in Run_Mode {
		folder, ok := start_folder("", mode, fixed_folder)
		testing.expect(t, ok)
		testing.expect_value(t, folder, FOLDER_TEST_ROOT + "home/pip" if mode == .Real_Clock else "")
	}
}

@(test)
test_the_variable_sets_the_start_folder_in_every_mode :: proc(t: ^testing.T) {
	for mode in Run_Mode {
		folder, ok := start_folder(FOLDER_TEST_ROOT + "a b", mode, fixed_folder)
		testing.expect(t, ok)
		testing.expect_value(t, folder, FOLDER_TEST_ROOT + "a b")
	}
}

@(test)
test_a_start_folder_that_is_not_absolute_is_rejected :: proc(t: ^testing.T) {
	for value in ([]string{"games", "./games", "~/games", FOLDER_TEST_ROOT + "\xff"}) {
		_, ok := start_folder(value, .Real_Clock, fixed_folder)
		testing.expectf(t, !ok, "expected %q to be rejected", value)
	}
}

// Linux gives "(unreachable)/a" for a folder outside the root, and a name can
// have bytes that are not UTF-8.
@(test)
test_a_folder_that_a_game_cannot_use_is_empty :: proc(t: ^testing.T) {
	for now in ([]proc() -> string{proc() -> string {return ""}, proc() -> string {return "(unreachable)/a"}, proc() -> string {return FOLDER_TEST_ROOT + "\xff"}}) {
		folder, ok := start_folder("", .Real_Clock, now)
		testing.expect(t, ok)
		testing.expect_value(t, folder, "")
	}
}

@(test)
test_the_system_gives_the_folder_that_the_program_runs_in :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	folder := platform_start_folder()
	testing.expectf(t, folder_path_ok(folder, person_system()), "%q", folder)
	testing.expectf(t, os.is_dir(folder), "%q", folder)
}
