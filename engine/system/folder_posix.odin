#+build !freestanding
#+build !windows
package system

import "core:os"
import "core:strings"

// Reads at most one entry, so a folder of many files costs no more. A thread
// can call this.
look_at_folder :: proc(path: string) -> (look: Folder_Look, err: Error) {
	// The stat comes first, because an open of a named pipe waits for a writer.
	if folder := is_folder(path) or_return; !folder { return {}, nil }
	file := os.open(path) or_return
	defer os.close(file)
	// core:os asks the system for the name of the open folder.
	look.real = strings.clone(os.name(file), context.temp_allocator)
	assets := strings.concatenate({path, "/assets"}, context.temp_allocator)
	if folder := is_folder(assets) or_return; folder {
		look.holds = .Assets
		return look, nil
	}
	entries := os.read_directory_iterator_create(file)
	defer os.read_directory_iterator_destroy(&entries)
	_, _, found := os.read_directory_iterator(&entries)
	if _, read_err := os.read_directory_iterator_error(&entries); read_err != nil { return {}, read_err }
	look.holds = .Files if found else .Nothing
	return look, nil
}

@(private = "file")
is_folder :: proc(path: string) -> (yes: bool, err: Error) {
	info, stat_err := os.stat(path, context.temp_allocator)
	if stat_err == .Not_Exist { return false, nil }
	if platform_err, ok := stat_err.(os.Platform_Error); ok && platform_err == .ENOTDIR { return false, nil }
	return info.type == .Directory, stat_err
}
