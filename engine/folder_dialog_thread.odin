#+build linux, windows
package engine

import "base:runtime"
import "core:strings"
import "core:sync"
import "system"

// One dialog on its own thread, because the call of the system waits for the
// person. It lives in the runtime's heap, because its thread can outlive the
// run.
Dialog_Job :: struct {
	title, start: string,
	// sokol's window: the HWND, or the X11 id.
	window:       uintptr,
	thread:       Load_Thread,
	// The thread writes choice, and done last.
	choice:       Folder_Choice,
	done:         bool,
}

// nil while no dialog is open. Only the main thread reads it.
g_dialog_job: ^Dialog_Job

platform_folder_dialog_open :: proc(title, start: string) -> (why: string) {
	heap := runtime.heap_allocator()
	job := new(Dialog_Job, heap)
	job.title, job.start = strings.clone(title, heap), strings.clone(start, heap)
	job.window = platform_dialog_window()
	g_dialog_job = job
	context.allocator = heap
	job.thread = load_thread_start(job, dialog_job_run)
	return ""
}

platform_folder_dialog_take :: proc() -> (choice: Folder_Choice, done: bool) {
	job := g_dialog_job
	if job == nil || !sync.atomic_load_explicit(&job.done, .Acquire) { return }
	load_thread_join(job.thread)
	choice = {kind = job.choice.kind, text = strings.clone(job.choice.text, context.temp_allocator)}
	heap := runtime.heap_allocator()
	delete(job.title, heap)
	delete(job.start, heap)
	delete(job.choice.text, heap)
	free(job, heap)
	g_dialog_job = nil
	return choice, true
}

// Leaves the thread, because a join would wait for the person. The end of the
// process closes the dialog: Windows ends its thread, and the portal closes the
// dialog of a program that left the bus. It does not hold the window open.
platform_folder_dialog_close :: proc() -> (gone: bool) {
	return true
}

@(private = "file")
dialog_job_run :: proc(job: ^Dialog_Job) {
	arena: runtime.Arena
	arena.backing_allocator = runtime.heap_allocator()
	defer runtime.arena_destroy(&arena)
	context.allocator = runtime.heap_allocator()
	context.temp_allocator = runtime.arena_allocator(&arena)
	choice := platform_dialog_run(job)
	if choice.kind == .Not_Available { system.eprintfln("no folder dialog: %v", choice.text) }
	job.choice = {kind = choice.kind, text = strings.clone(choice.text)}
	sync.atomic_store_explicit(&job.done, true, .Release)
}
