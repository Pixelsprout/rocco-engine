#+build !freestanding
package engine

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "system"

// Finds the program now, while the game can still get the reason. A later
// request replaces an earlier one. why lives in the temp allocator.
restart_request :: proc(r: ^Restart, args: []string) -> (problem: Restart_Problem, why: string) {
	if !restart_args_ok(args) {
		return .Bad_Args, ""
	}
	program, err := os.get_executable_path(context.temp_allocator)
	if err != nil {
		return .Start_Failed, fmt.tprintf("the host does not know its own file: %v", system.error_string(err))
	}
	if !os.exists(program) {
		return .Start_Failed, fmt.tprintf("%v is gone", program)
	}
	command_line := platform_command_line(context.temp_allocator)
	restart_drop(r)
	heap := runtime.heap_allocator()
	r.on = true
	r.program = strings.clone(program, heap)
	r.words = make([]string, 1 + len(args), heap)
	// A game finds its assets from the first word, so it must not change.
	r.words[0] = strings.clone(command_line[0] if len(command_line) > 0 else program, heap)
	for arg, i in args {
		r.words[i + 1] = strings.clone(arg, heap)
	}
	return .None, ""
}

restart_drop :: proc(r: ^Restart) {
	heap := runtime.heap_allocator()
	for word in r.words {
		delete(word, heap)
	}
	delete(r.words, heap)
	delete(r.program, heap)
	r^ = {}
}

// Runs last, when the run has closed its window, its sound, its files and its
// Bridge. The game is gone, so a failure can only end the process with 1.
restart_run :: proc(r: ^Restart) {
	if !r.on {
		return
	}
	why := platform_restart(r)
	system.eprintfln("the host cannot start %v again: %v", r.program, why)
	system.exit(1)
}
