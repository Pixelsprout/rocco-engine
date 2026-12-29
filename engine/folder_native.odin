#+build !freestanding
package engine

import "base:runtime"
import "core:strings"
import "core:sync"
import "system"

// The CheckFolder Commands with no answer yet, in the order sent. Each one runs
// on its own thread, because a drive that does not answer can hold a call for
// minutes. Such a call must not hold up a Frame, a Load or another folder.
Folder_Checks :: struct {
	// Set for a run that is not on the real clock, so the step that gets an
	// answer does not depend on the drive.
	wait: bool,
	jobs: [dynamic]^Folder_Job,
	// nil looks at the real folder. A test sets it.
	look: proc(path: string) -> (Folder_Look, system.Error),
}

// It lives in the runtime's heap, because its thread can outlive the run.
Folder_Job :: struct {
	path:    string,
	bad:     bool,
	thread:  Load_Thread,
	started: bool,
	// The thread writes the rest, and done last.
	look:    Folder_Look,
	err:     system.Error,
	done:    bool,
	run:     proc(path: string) -> (Folder_Look, system.Error),
}

folder_checks_send :: proc(f: ^Folder_Checks, path: string) {
	heap := runtime.heap_allocator()
	job := new(Folder_Job, heap)
	job.path = strings.clone(path, heap)
	job.bad = !folder_path_ok(path, person_system())
	job.run = f.look if f.look != nil else system.look_at_folder
	if f.jobs == nil { f.jobs = make([dynamic]^Folder_Job, heap) }
	append(&f.jobs, job)
	folder_checks_start(f)
}

// The answers that are ready, in the order sent, or all with wait.
folder_checks_take :: proc(f: ^Folder_Checks) -> []Folder_Answer {
	answers := make([dynamic]Folder_Answer, context.temp_allocator)
	for i := 0; i < len(f.jobs); {
		job := f.jobs[i]
		if !job.bad && !(job.started && (f.wait || sync.atomic_load_explicit(&job.done, .Acquire))) {
			i += 1
			continue
		}
		if job.started { load_thread_join(job.thread) }
		answer := Folder_Answer{path = strings.clone(job.path, context.temp_allocator), look = job.look}
		answer.look.real = strings.clone(job.look.real, context.temp_allocator)
		if job.bad {
			answer.problem = .Bad_Path
		} else if job.err != nil {
			answer.problem, answer.why = .Unreadable, strings.clone(system.error_string(job.err), context.temp_allocator)
		}
		append(&answers, answer)
		folder_job_free(job)
		ordered_remove(&f.jobs, i)
		// The end of one thread makes room for the next job.
		folder_checks_start(f)
	}
	return answers[:]
}

// Leaves a thread that still waits for its drive, because joining it would hold
// up the end of the run. The process ends it.
folder_checks_close :: proc(f: ^Folder_Checks) {
	for job in f.jobs {
		if job.started {
			if !sync.atomic_load_explicit(&job.done, .Acquire) { continue }
			load_thread_join(job.thread)
		}
		folder_job_free(job)
	}
	delete(f.jobs)
	f^ = {}
}

@(private = "file")
folder_checks_start :: proc(f: ^Folder_Checks) {
	context.allocator = runtime.heap_allocator()
	running := 0
	for job in f.jobs {
		if job.started { running += 1 }
	}
	for job in f.jobs {
		if running >= FOLDER_THREADS { return }
		if job.bad || job.started { continue }
		job.started = true
		job.thread = load_thread_start(job, folder_job_run)
		running += 1
	}
}

@(private = "file")
folder_job_free :: proc(job: ^Folder_Job) {
	heap := runtime.heap_allocator()
	delete(job.path, heap)
	delete(job.look.real, heap)
	free(job, heap)
}

@(private = "file")
folder_job_run :: proc(job: ^Folder_Job) {
	arena: runtime.Arena
	arena.backing_allocator = runtime.heap_allocator()
	defer runtime.arena_destroy(&arena)
	context.allocator = runtime.heap_allocator()
	context.temp_allocator = runtime.arena_allocator(&arena)
	job.look, job.err = job.run(job.path)
	job.look.real = strings.clone(job.look.real)
	sync.atomic_store_explicit(&job.done, true, .Release)
}
