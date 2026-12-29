#+build freestanding
package engine

import "core:strings"

// A page has no folders of the person, so each path waits here only for the
// next step.
Folder_Checks :: struct {
	wait:  bool,
	paths: [dynamic]string,
}

folder_checks_send :: proc(f: ^Folder_Checks, path: string) {
	append(&f.paths, strings.clone(path))
}

folder_checks_take :: proc(f: ^Folder_Checks) -> []Folder_Answer {
	answers := make([]Folder_Answer, len(f.paths), context.temp_allocator)
	for path, i in f.paths {
		answers[i] = {path = strings.clone(path, context.temp_allocator), problem = .Not_Supported}
		delete(path)
	}
	clear(&f.paths)
	return answers
}

folder_checks_close :: proc(f: ^Folder_Checks) {
	for path in f.paths { delete(path) }
	delete(f.paths)
	f^ = {}
}
