#+build freestanding
package engine

import "arenas"
import "base:runtime"
import "core:mem"
import "core:strings"
import "core:time"

// scripts/web/rocco_web.c defines these.
foreign import env "env.o"

// A Web Worker holds one instance of the game's wasm.
LOAD_POOL_WEB_MAX :: 8
// No thread waits, so a pass leaves a job that is out for a later Frame.
LOAD_POOL_BLOCKS :: false

// The pool of a page. Each worker is a Web Worker with its own instance of the
// game's wasm and no file system, so it takes only the jobs whose whole input is
// PNG bytes. rocco.js has the code of a worker.
Load_Pool :: struct {
	workers:   int,
	// By worker.
	out:       [LOAD_POOL_WEB_MAX]^Load_Job,
	requests:  Load_Queue,
	results:   Load_Queue,
	allocator: mem.Allocator,
}

// What a worker needs beside the PNG. Both sides run the same wasm, so the bytes
// have one layout.
Web_Texture_Choices :: struct {
	sampler:      Texture_Sampler,
	alpha_cutoff: f32,
	srgb:         bool,
	gpu_bc7:      bool,
}

// rocco.js reads the five fields in this order, each as an i32.
Web_Texture_Result :: struct {
	pixels:        [^]byte,
	size:          i32,
	width, height: i32,
	format:        i32,
}

// The page calls back with a worker's index, so the callback finds the pool here.
g_web_pool: ^Load_Pool
// The job of this instance, when it is a worker's.
g_web_job: ^Load_Job

@(default_calling_convention = "c")
foreign env {
	rocco_web_workers :: proc() -> i32 ---
	// The page takes the texture from its storage when copy_name is one there of
	// copy_size bytes, and keeps the result under that name.
	rocco_web_worker_send :: proc(worker: i32, choices: rawptr, choices_size: i32, png: rawptr, png_size: i32, copy_name: rawptr, copy_name_size, copy_size: i32) ---
	rocco_web_workers_stop :: proc() ---
}

load_workers_from_env :: proc() -> int {
	return clamp(int(rocco_web_workers()), 0, LOAD_POOL_WEB_MAX)
}

load_pool_start :: proc(pool: ^Load_Pool, workers: int, allocator: mem.Allocator) {
	pool.workers = workers
	pool.allocator = allocator
	g_web_pool = pool
}

load_pool_workers :: proc(pool: ^Load_Pool) -> int {
	return pool.workers
}

load_pool_accepts :: proc(pool: ^Load_Pool, job: ^Load_Job) -> bool {
	return pool.workers > 0 && job.kind == .Decode_Texture
}

load_pool_send :: proc(pool: ^Load_Pool, job: ^Load_Job) {
	load_queue_push(&pool.requests, job)
	web_pool_dispatch(pool)
}

load_pool_cancel :: proc(pool: ^Load_Pool, job: ^Load_Job) -> bool {
	for each in pool.out {
		if each == job { return false }
	}
	for each := pool.results.head; each != nil; each = each.next {
		if each == job { return false }
	}
	// Most kinds of job never enter the pool.
	load_queue_remove(&pool.requests, job)
	return true
}

load_pool_take :: proc(pool: ^Load_Pool, wait: bool) -> ^Load_Job {
	return load_queue_pop(&pool.results)
}

load_pool_finish :: proc(pool: ^Load_Pool) {}

load_pool_stop :: proc(pool: ^Load_Pool, allocator: mem.Allocator) {
	if pool.workers == 0 {
		return
	}
	rocco_web_workers_stop()
	for job in pool.out {
		load_job_free(job, allocator)
	}
	for queue in ([]^Load_Queue{&pool.requests, &pool.results}) {
		for job := load_queue_pop(queue); job != nil; job = load_queue_pop(queue) {
			load_job_free(job, allocator)
		}
	}
	pool^ = {}
	g_web_pool = nil
}

@(private = "file")
web_pool_dispatch :: proc(pool: ^Load_Pool) {
	for &slot, worker in pool.out[:pool.workers] {
		if slot != nil { continue }
		job := load_queue_pop(&pool.requests)
		if job == nil { return }
		slot = job
		choices := Web_Texture_Choices {
			sampler      = job.texture.sampler,
			alpha_cutoff = job.texture.alpha_cutoff,
			srgb         = job.texture.srgb,
			gpu_bc7      = job.gpu_bc7,
		}
		name: string
		copy_size := 0
		if width, height, sized := png_size(job.pngs[0]); sized && job.copy.path != "" && texture_converts(width, height, choices.sampler, choices.gpu_bc7) {
			name = job.copy.path[strings.last_index(job.copy.path, "/") + 1:]
			copy_size = texture_levels_size(.Bc7, width, height, choices.sampler.mipmaps)
		}
		rocco_web_worker_send(i32(worker), &choices, size_of(choices), raw_data(job.pngs[0]), i32(len(job.pngs[0])), raw_data(name), i32(len(name)), i32(copy_size))
	}
}

// Memory for the result of a worker's job. The page fills it, then calls
// rocco_web_worker_done.
@(export, link_name = "rocco_web_worker_memory")
web_worker_memory :: proc "c" (worker, size: i32) -> [^]byte {
	context = web_context()
	job := g_web_pool.out[worker]
	// Frees the PNG and the strings, which a finished job no longer needs.
	arenas.destroy(&job.arena)
	job.pngs, job.copy, job.dir, job.name = nil, {}, "", ""
	pixels := make([]byte, int(size), arenas.allocator(&job.arena))
	job.output = Texture{pixels = pixels}
	return raw_data(pixels)
}

// The page calls this between Frames. A width of 0 means that the PNG does not
// decode. copied is 1 for a texture from the page's storage.
@(export, link_name = "rocco_web_worker_done")
web_worker_done :: proc "c" (worker, width, height, format, copied: i32, milliseconds: f64) {
	context = web_context()
	pool := g_web_pool
	job := pool.out[worker]
	pool.out[worker] = nil
	arena := arenas.allocator(&job.arena)
	tex := job.texture
	ok := width > 0
	if ok {
		tex.format = Texture_Format(format)
		tex.pixels = job.output.(Texture).pixels
		tex.levels, ok = texture_levels(tex.format, int(width), int(height), tex.sampler.mipmaps, tex.pixels, arena)
	}
	if ok {
		job.output = tex
	} else {
		job.reason = LOAD_JOB_BAD_PNG
	}
	job.imported = copied != 0
	job.bytes = int(job.arena.total_used)
	job.end = time.tick_now()
	job.start = time.tick_add(job.end, -time.Duration(milliseconds * f64(time.Millisecond)))
	load_queue_push(&pool.results, job)
	web_pool_dispatch(pool)
}

// The page cannot run workers, such as under a content security policy that
// refuses them. The jobs then run on the main thread, like every other job.
@(export, link_name = "rocco_web_workers_failed")
web_workers_failed :: proc "c" () {
	context = web_context()
	pool := g_web_pool
	if pool == nil { return }
	rocco_web_workers_stop()
	pool.workers = 0
	pool.requests = {}
	for &job in pool.out {
		// A job with no owner is no longer in the queue of the Packs.
		if job != nil && job.owner == nil {
			load_job_free(job, pool.allocator)
		}
		job = nil
	}
}

// A Web Worker calls this on its own instance, then run and free for each PNG.
@(export, link_name = "rocco_web_worker_start")
web_worker_start :: proc "c" () {
	context = web_context()
	#force_no_inline runtime._startup_runtime()
}

@(export, link_name = "rocco_web_worker_run")
web_worker_run :: proc "c" (choices: ^Web_Texture_Choices, png: [^]byte, png_size: i32) -> ^Web_Texture_Result {
	context = web_context()
	@(static) result: Web_Texture_Result
	g_web_job = load_job_new(.Decode_Texture, .Mesh, "", "", {png[:png_size]}, context.allocator)
	g_web_job.texture = {sampler = choices.sampler, srgb = choices.srgb, alpha_cutoff = choices.alpha_cutoff}
	g_web_job.gpu_bc7 = choices.gpu_bc7
	load_job_run(g_web_job)
	result = {}
	if tex, ok := g_web_job.output.(Texture); ok {
		result = {raw_data(tex.pixels), i32(len(tex.pixels)), i32(tex.levels[0].width), i32(tex.levels[0].height), i32(tex.format)}
	}
	return &result
}

@(export, link_name = "rocco_web_worker_free")
web_worker_free :: proc "c" () {
	context = web_context()
	load_job_free(g_web_job, context.allocator)
	g_web_job = nil
}

@(private = "file")
web_context :: proc "contextless" () -> runtime.Context {
	ctx := runtime.default_context()
	ctx.allocator = {libc_allocator_proc, nil}
	return ctx
}
