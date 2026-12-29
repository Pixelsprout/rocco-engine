package engine

import "core:unicode/utf8"
import "system"

START_FOLDER_ENV :: "ROCCO_START_FOLDER"

// Exits the process on a bad value, as start_time_from_env does. The string is
// in the temp allocator.
start_folder_from_env :: proc(mode: Run_Mode) -> string {
	value := system.get_env(START_FOLDER_ENV, context.temp_allocator)
	folder, ok := start_folder(value, mode, platform_start_folder)
	if !ok {
		system.eprintfln("%v must be an absolute path, got %q", START_FOLDER_ENV, value)
		system.exit(1)
	}
	return folder
}

// Only a real clock run asks the system, so the other runs get the same Config
// on each machine. A Roc Str is UTF-8, and a macOS or Linux path can hold other
// bytes.
start_folder :: proc(value: string, mode: Run_Mode, now: proc() -> string) -> (folder: string, ok: bool) {
	usable :: proc(path: string) -> bool {return folder_path_ok(path, person_system()) && utf8.valid_string(path)}
	if value != "" { return value, usable(value) }
	if mode != .Real_Clock { return "", true }
	folder = now()
	return folder if usable(folder) else "", true
}
