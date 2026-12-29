package engine

import "core:strings"
import "system"

// The most folders that the host looks at together. The others wait.
FOLDER_THREADS :: 16

Folder_Look :: system.Folder_Look

// path and why live in the temp allocator.
Folder_Answer :: struct {
	path:    string,
	problem: Folder_Problem,
	// Only with no problem.
	look:    Folder_Look,
	why:     string,
}

Folder_Problem :: enum {
	None,
	Bad_Path,
	Not_Supported,
	Unreadable,
}

folder_path_ok :: proc(path: string, person: Person_System) -> bool {
	if strings.index_byte(path, 0) >= 0 { return false }
	switch person {
	case .MacOS, .Other:
		return strings.has_prefix(path, "/")
	case .Windows:
		// Windows reads \a and C:a from the current drive or folder, and \\.\
		// and \\?\ are the names of devices.
		slash :: proc(char: u8) -> bool {return char == '\\' || char == '/'}
		if len(path) < 3 { return false }
		if slash(path[0]) { return slash(path[1]) && path[2] != '.' && path[2] != '?' && !slash(path[2]) }
		letter := path[0] | 0x20
		return letter >= 'a' && letter <= 'z' && path[1] == ':' && slash(path[2])
	}
	return false
}
