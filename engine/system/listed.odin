package system

import "core:slice"
import "core:strings"

import "base:runtime"

// The asset file list of a web page, as paths below the working folder. When
// the page has one, a folder lists from it, not from the file system, because
// the page fetches most files only when a Load needs them.
listed_files: []string

// Reads the list at path, one file per line. A missing list leaves
// listed_files nil.
listed_files_read :: proc(path: string, allocator: runtime.Allocator) {
	bytes, err := read_entire_file(path, allocator)
	if err != nil {
		return
	}
	files := make([dynamic]string, allocator)
	text := string(bytes)
	for line in strings.split_lines_iterator(&text) {
		if line != "" {
			append(&files, line)
		}
	}
	listed_files = files[:]
}

// The files and folders directly in dir, in name order, from a list of file
// paths. A folder with nothing listed does not exist.
listed_dir :: proc(files: []string, dir: string, allocator: runtime.Allocator) -> ([]File_Info, Error) {
	prefix := strings.concatenate({dir, "/"}, context.temp_allocator)
	entries := make([dynamic]File_Info, allocator)
	outer: for file in files {
		if !strings.has_prefix(file, prefix) {
			continue
		}
		name, type := file[len(prefix):], File_Type.Regular
		if i := strings.index_byte(name, '/'); i >= 0 {
			name, type = name[:i], .Directory
		}
		for entry in entries {
			if entry.name == name {
				continue outer
			}
		}
		append(&entries, File_Info{name = strings.clone(name, allocator), type = type})
	}
	if len(entries) == 0 {
		delete(entries)
		return nil, .Not_Exist
	}
	slice.sort_by(entries[:], proc(a, b: File_Info) -> bool {return a.name < b.name})
	return entries[:], nil
}
