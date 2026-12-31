#+build freestanding
package engine

import "core:mem"

// The web has no threads, so its pool is always empty and every job runs on
// the main thread (ADR 0053).
Load_Pool :: struct {}

load_workers_from_env :: proc() -> int {
	return 0
}

load_pool_start :: proc(pool: ^Load_Pool, workers: int, allocator: mem.Allocator) {}

load_pool_workers :: proc(pool: ^Load_Pool) -> int {
	return 0
}

load_pool_send :: proc(pool: ^Load_Pool, job: ^Load_Job) {}

load_pool_cancel :: proc(pool: ^Load_Pool, job: ^Load_Job) -> bool {
	return false
}

load_pool_take :: proc(pool: ^Load_Pool, wait: bool) -> ^Load_Job {
	return nil
}

load_pool_finish :: proc(pool: ^Load_Pool) {}

load_pool_stop :: proc(pool: ^Load_Pool, allocator: mem.Allocator) {}
