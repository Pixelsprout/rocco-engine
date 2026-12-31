#+build !freestanding
package engine

import "base:runtime"
import "core:mem"
import "core:os"
import "core:sync"
import "system"

// A pass can wait for a worker's result.
LOAD_POOL_BLOCKS :: true

// The workers run read and decode jobs (ADR 0053). Requests and results each
// have their own mutex. Only the main thread sends, cancels and takes.
Load_Pool :: struct {
	threads:       []Load_Thread,
	request_lock:  sync.Mutex,
	request_ready: sync.Cond,
	requests:      Load_Queue,
	quit:          bool,
	result_lock:   sync.Mutex,
	result_ready:  sync.Cond,
	results:       Load_Queue,
}

// Exits the process on a bad value, so a typo cannot change the run silently.
load_workers_from_env :: proc() -> int {
	value := system.get_env(LOAD_WORKERS_ENV, context.temp_allocator)
	workers, ok := load_workers_parse(value, os.get_processor_core_count())
	if !ok {
		system.eprintfln("%v must be a whole number from 0 to %v", LOAD_WORKERS_ENV, LOAD_WORKERS_MAX)
		system.exit(1)
	}
	return workers
}

// The pool must not move while it runs: each worker holds its address.
load_pool_start :: proc(pool: ^Load_Pool, workers: int, allocator: mem.Allocator) {
	if workers <= 0 {
		return
	}
	pool.threads = make([]Load_Thread, workers, allocator)
	for &t in pool.threads {
		t = load_thread_start(pool, load_pool_work)
	}
}

load_pool_workers :: proc(pool: ^Load_Pool) -> int {
	return len(pool.threads)
}

// A thread runs any job.
load_pool_takes :: proc(pool: ^Load_Pool, job: ^Load_Job) -> bool {
	return len(pool.threads) > 0
}

load_pool_send :: proc(pool: ^Load_Pool, job: ^Load_Job) {
	sync.mutex_lock(&pool.request_lock)
	load_queue_push(&pool.requests, job)
	sync.cond_signal(&pool.request_ready)
	sync.mutex_unlock(&pool.request_lock)
}

// True when no worker took the job yet. The pool then lets it go.
load_pool_cancel :: proc(pool: ^Load_Pool, job: ^Load_Job) -> bool {
	sync.mutex_lock(&pool.request_lock)
	defer sync.mutex_unlock(&pool.request_lock)
	return load_queue_remove(&pool.requests, job)
}

// The oldest result, or nil. With wait, it waits for one, so a job must be
// out on a worker.
load_pool_take :: proc(pool: ^Load_Pool, wait: bool) -> ^Load_Job {
	sync.mutex_lock(&pool.result_lock)
	defer sync.mutex_unlock(&pool.result_lock)
	for wait && pool.results.head == nil {
		sync.cond_wait(&pool.result_ready, &pool.result_lock)
	}
	return load_queue_pop(&pool.results)
}

// Runs every request and joins the threads. The results stay for
// load_pool_take.
load_pool_finish :: proc(pool: ^Load_Pool) {
	sync.mutex_lock(&pool.request_lock)
	pool.quit = true
	sync.cond_broadcast(&pool.request_ready)
	sync.mutex_unlock(&pool.request_lock)
	for &t in pool.threads {
		if t == nil { continue }
		load_thread_join(t)
		t = nil
	}
}

// Clears the requests, lets each worker finish its job, joins the threads and
// frees every job that still waits in the pool.
load_pool_stop :: proc(pool: ^Load_Pool, allocator: mem.Allocator) {
	if pool.threads == nil {
		return
	}
	sync.mutex_lock(&pool.request_lock)
	cleared := pool.requests
	pool.requests = {}
	sync.mutex_unlock(&pool.request_lock)
	for job := load_queue_pop(&cleared); job != nil; job = load_queue_pop(&cleared) {
		load_job_free(job, allocator)
	}
	load_pool_finish(pool)
	delete(pool.threads, allocator)
	for job := load_queue_pop(&pool.results); job != nil; job = load_queue_pop(&pool.results) {
		load_job_free(job, allocator)
	}
	pool^ = {}
}

// A job allocates only from its own arena, so any other allocation on a
// worker panics.
load_pool_context :: proc() -> runtime.Context {
	ctx := runtime.default_context()
	ctx.allocator = mem.panic_allocator()
	ctx.temp_allocator = mem.panic_allocator()
	return ctx
}

load_pool_work :: proc(pool: ^Load_Pool) {
	for {
		sync.mutex_lock(&pool.request_lock)
		for pool.requests.head == nil && !pool.quit {
			sync.cond_wait(&pool.request_ready, &pool.request_lock)
		}
		job := load_queue_pop(&pool.requests)
		sync.mutex_unlock(&pool.request_lock)
		if job == nil {
			return
		}
		load_job_run(job)
		sync.mutex_lock(&pool.result_lock)
		load_queue_push(&pool.results, job)
		sync.cond_signal(&pool.result_ready)
		sync.mutex_unlock(&pool.result_lock)
	}
}
