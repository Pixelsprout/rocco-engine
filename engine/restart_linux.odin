package engine

import "base:runtime"
import "core:os"
import "core:strings"
import "core:sys/linux"

// A run opens far fewer files than this.
RESTART_FILES :: 1024
// core:sys/linux does not have it.
FD_CLOEXEC :: linux.Fd(1)

// The files that this process got from its parent, such as the shared memory
// of `roc main.roc`. The next program gets the same ones and no other.
g_restart_files: [RESTART_FILES]bool

platform_restart_begin :: proc() {
	for &open, file in g_restart_files {
		_, err := linux.fcntl(linux.Fd(file), linux.F_GETFD)
		open = err == .NONE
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
	// Linux puts the environment after the nil that ends the words of this run.
	argv := runtime.args__.([]cstring)
	environment := raw_data(argv)[len(argv) + 1:]
	for open, file in g_restart_files {
		if !open { linux.fcntl(linux.Fd(file), linux.F_SETFD, FD_CLOEXEC) }
	}
	return os.error_string(linux.execve(strings.clone_to_cstring(r.program, heap), raw_data(words), environment))
}
