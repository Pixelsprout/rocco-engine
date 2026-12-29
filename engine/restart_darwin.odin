package engine

import "base:runtime"
import "core:os"
import "core:strings"
import "core:sys/posix"

// A run opens far fewer files than this.
RESTART_FILES :: 1024

// The files that this process got from its parent, such as the shared memory
// of `roc main.roc`. The next program gets the same ones and no other.
g_restart_files: [RESTART_FILES]bool

platform_restart_begin :: proc() {
	for &open, file in g_restart_files {
		open = posix.fcntl(posix.FD(file), .GETFD) != -1
	}
}

// Replaces the program in this process, so the parent still waits for the same
// process and no second one exists. Returns only on a failure.
platform_restart :: proc(r: ^Restart) -> (why: string) {
	heap := runtime.heap_allocator()
	words := make([]cstring, len(r.words) + 1, heap)
	for word, i in r.words {
		words[i] = strings.clone_to_cstring(word, heap)
	}
	for open, file in g_restart_files {
		if !open { posix.fcntl(posix.FD(file), .SETFD, i32(posix.FD_CLOEXEC)) }
	}
	posix.execve(strings.clone_to_cstring(r.program, heap), raw_data(words), posix.environ)
	return os.error_string(posix.errno())
}
