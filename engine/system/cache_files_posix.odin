#+build !windows
#+build !freestanding
package system

import "base:runtime"
import "core:os"

// A file that is gone already is a success.
delete_file :: proc(path: string) -> Error {
	err := os.remove(path)
	return nil if err == .Not_Exist else err
}

// Starts at the last folder. A sandbox can refuse a mkdir of an existing
// folder above the ones that it allows.
make_folders :: proc(path: string) -> Error {
	if path == "" || os.is_directory(path) { return nil }
	parent, _ := os.split_path(path)
	if parent != path {
		make_folders(parent) or_return
	}
	err := os.make_directory(path, os.perm(0o700))
	// Another program can make the folder at the same time.
	return nil if os.is_directory(path) else err
}

// As replace_file, but with no sync, because that takes longer than the write.
// A power cut can leave a file with wrong bytes, so the reader must check them.
write_cache_file :: proc(path: string, parts: [][]byte) -> Error {
	temp, file, err := open_temporary(path, os.perm(0o600))
	if err != nil { return err }
	for part in parts {
		if err == nil { _, err = os.write(file, part) }
	}
	if close_err := os.close(file); err == nil { err = close_err }
	if err == nil { err = os.rename(temp, path) }
	if err != nil { _ = os.remove(temp) }
	return err
}

// Writes the first bytes of a file again, which sets the time of its last
// write. utimes would need a new symbol in the link stubs of each system.
mark_file_used :: proc(path: string, first: []byte) -> Error {
	file := os.open(path, {.Write}) or_return
	_, err := os.write(file, first)
	if close_err := os.close(file); err == nil { err = close_err }
	return err
}

// The files of a folder, without its folders.
list_cache_files :: proc(path: string, allocator: runtime.Allocator) -> (files: []Cache_File, err: Error) {
	entries := os.read_all_directory_by_path(path, allocator) or_return
	list := make([dynamic]Cache_File, 0, len(entries), allocator)
	for entry in entries {
		if entry.type == .Regular {
			append(&list, Cache_File{entry.name, entry.size, entry.modification_time})
		}
	}
	return list[:], nil
}
