package engine

import "core:mem"
import "core:strings"

// Windows takes a command line of 32,767 units. Each byte of an Arg becomes at
// most two and each Arg adds three, so these Args and a program path fit there.
RESTART_ARGS_LIMIT :: 8192

// What starts after the run ends. It lives in the runtime's heap, because the
// run's own memory is gone by then.
Restart :: struct {
	on:      bool,
	program: string,
	// The name of the program as this run got it, then the Args.
	words:   []string,
}

Restart_Problem :: enum {
	None,
	Bad_Args,
	Not_Supported,
	Start_Failed,
}

restart_args_ok :: proc(args: []string) -> bool {
	size := 0
	for arg in args {
		if strings.index_byte(arg, 0) >= 0 { return false }
		size += len(arg) + 1
	}
	return size <= RESTART_ARGS_LIMIT
}

// The Windows command line for the words. core:os drops an empty Arg and does
// not quote a tab. In quotes, a backslash is plain unless a quote follows it.
restart_command_line :: proc(words: []string, allocator: mem.Allocator) -> string {
	b := strings.builder_make(allocator)
	for word, i in words {
		if i > 0 { strings.write_byte(&b, ' ') }
		strings.write_byte(&b, '"')
		backslashes := 0
		for char in transmute([]u8)word {
			if char == '"' {
				restart_write_backslashes(&b, backslashes + 1)
			}
			backslashes = backslashes + 1 if char == '\\' else 0
			strings.write_byte(&b, char)
		}
		// Windows reads the first word to its next quote and keeps each backslash.
		if i > 0 { restart_write_backslashes(&b, backslashes) }
		strings.write_byte(&b, '"')
	}
	return strings.to_string(b)
}

@(private = "file")
restart_write_backslashes :: proc(b: ^strings.Builder, count: int) {
	for _ in 0 ..< count { strings.write_byte(b, '\\') }
}
