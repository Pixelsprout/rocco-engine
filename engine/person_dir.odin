package engine

import "core:strings"

// Where each system keeps one kind of a person's files.
Person_Dir :: struct {
	windows_variable: string,
	// These two are in the home folder.
	macos:            string,
	other:            string,
	xdg_variable:     string,
}

person_dir :: proc(kind: Person_Dir, system: Person_System, get: proc(name: string) -> string) -> (dir, problem: string) {
	in_home := kind.other
	switch system {
	case .Windows:
		dir = get(kind.windows_variable)
		return dir, strings.concatenate({kind.windows_variable, " is not set"}, context.temp_allocator) if dir == "" else ""
	case .MacOS:
		in_home = kind.macos
	case .Other:
		// The XDG rules ignore a relative path.
		if dir = get(kind.xdg_variable); strings.has_prefix(dir, "/") { return dir, "" }
	}
	home := get("HOME")
	if home == "" { return "", "HOME is not set" }
	return strings.concatenate({home, "/", in_home}, context.temp_allocator), ""
}
