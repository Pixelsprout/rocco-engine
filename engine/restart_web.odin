#+build freestanding
package engine

platform_restart_begin :: proc() {}

// The page decides what happens after the run, and it has no Args to give.
restart_request :: proc(r: ^Restart, args: []string) -> (problem: Restart_Problem, why: string) {
	return .Not_Supported, ""
}

restart_drop :: proc(r: ^Restart) {}

restart_run :: proc(r: ^Restart) {}
