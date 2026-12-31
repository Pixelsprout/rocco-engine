#+test
package engine

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:sync"
import "core:testing"

LOAD_POOL_TEST_WORKERS :: 4

load_pool_test_cleaner_runs: int

// Two meshes that share a texture, a Prefab that names more assets, and one
// asset of each other kind, some of them broken.
load_pool_test_dir :: proc(t: ^testing.T) -> string {
	files := make(map[string][]byte, context.temp_allocator)
	files["meshes/a.glb"] = textured_glb(upload_png(1))
	files["meshes/b.glb"] = textured_glb(upload_png(1), material = `{"name":"other","pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}`)
	files["meshes/c.glb"] = textured_glb(upload_png(7))
	files["meshes/plain.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
	files["meshes/broken.glb"] = transmute([]byte)string("not a glb")
	files["images/coin.png"] = png_make(3, 2, PNG_RGBA, make([]byte, 3 * 2 * 4, context.temp_allocator))
	files["images/broken.png"] = transmute([]byte)string("not a png")
	face := png_make(2, 2, PNG_RGBA, make([]byte, 2 * 2 * 4, context.temp_allocator))
	for name in SKY_FACES {
		files[fmt.tprintf("sky/clear/%v.png", name)] = face
	}
	files["heightfields/hill.png"] = png_make(2, 2, PNG_GRAY, {0, 1, 2, 3})
	files["heightfields/hill.json"] = transmute([]byte)string(`{"cell":1,"scale":1,"origin":[0,0,0]}`)
	files["prefabs/house.json"] = transmute([]byte)string(`{"rocco_prefab": 1, "nodes": [
  {"id": "0000000000000001", "name": "C", "draw": {"mesh": "mesh/c"}},
  {"id": "0000000000000002", "name": "Plain", "draw": {"mesh": "mesh/plain"}},
  {"id": "0000000000000003", "name": "Broken", "draw": {"mesh": "mesh/broken"}}]}`)
	return temp_assets_dir(t, files)
}

// Runs the same Loads, each Frame in block mode, and gives every finished
// Load in loaded order.
load_pool_test_run :: proc(dir: string, workers: int) -> (loads: [dynamic]Finished_Load, jobs: int) {
	f: Upload_Fixture
	upload_fixture_init(&f, dir, workers = workers)
	defer upload_fixture_destroy(&f)
	loads = make([dynamic]Finished_Load, context.temp_allocator)

	pack_request(&f.packs, "A", {"mesh/a", "mesh/plain"})
	pack_request(&f.packs, "B", {"mesh/b", "image/coin", "image/broken"})
	pack_request(&f.packs, "room", {"prefab/house", "sky/clear", "heightfield/hill", "mesh/a"})
	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator)
	append(&loads, ..finished)
	jobs += stats.jobs

	pack_unload(&f.packs, "A")
	pack_request(&f.packs, "again", {"mesh/a", "mesh/c"})
	finished, stats = pack_upload_pass(&f.packs, context.temp_allocator)
	append(&loads, ..finished)
	jobs += stats.jobs
	return
}

@(test)
test_loads_with_0_and_n_workers_give_equal_manifests_and_loaded_order :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := load_pool_test_dir(t)
	defer os.remove_all(dir)

	want, want_jobs := load_pool_test_run(dir, workers = 0)
	got, got_jobs := load_pool_test_run(dir, workers = LOAD_POOL_TEST_WORKERS)

	testing.expect_value(t, len(want), 4)
	testing.expect_value(t, got_jobs, want_jobs)
	testing.expect_value(t, len(got), len(want))
	for load, i in want {
		if i >= len(got) { break }
		testing.expect_value(t, got[i].pack, load.pack)
		testing.expectf(t, len(got[i].lines) == len(load.lines), "%v: lines %v, want %v", load.pack, got[i].lines, load.lines)
		for line, k in load.lines {
			if k >= len(got[i].lines) { break }
			testing.expect_value(t, got[i].lines[k], line)
		}
	}
}

// The test plays the pool's one worker, so it picks when a job runs. The
// worker's nil thread tells load_pool_stop that no thread is to join.
load_pool_test_manual :: proc(f: ^Upload_Fixture) {
	f.packs.uploads.pool.threads = make([]Load_Thread, 1, context.allocator)
}

load_pool_test_take_request :: proc(pool: ^Load_Pool) -> ^Load_Job {
	sync.mutex_lock(&pool.request_lock)
	defer sync.mutex_unlock(&pool.request_lock)
	return load_queue_pop(&pool.requests)
}

load_pool_test_give_result :: proc(pool: ^Load_Pool, job: ^Load_Job) {
	sync.mutex_lock(&pool.result_lock)
	defer sync.mutex_unlock(&pool.result_lock)
	load_queue_push(&pool.results, job)
}

@(test)
test_an_unload_while_a_job_runs_frees_its_result_when_it_arrives :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := load_pool_test_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	load_pool_test_manual(&f)
	pool := &f.packs.uploads.pool

	pack_request(&f.packs, "A", {"mesh/plain"})
	_, sent := upload_pass_tight(&f)
	testing.expect_value(t, sent.jobs, 0)
	job := load_pool_test_take_request(pool)
	testing.expect(t, job != nil)
	load_job_run(job)
	testing.expect(t, pack_unload(&f.packs, "A"))
	load_pool_test_give_result(pool, job)

	finished, stats := pack_upload_pass(&f.packs, context.temp_allocator, block = false)
	testing.expect_value(t, len(finished), 0)
	testing.expect_value(t, stats.jobs, 0)
	testing.expect(t, pool.results.head == nil)
	testing.expect(t, !upload_has_mesh(&f, "mesh/plain"))
}

@(test)
test_an_unload_takes_a_job_no_worker_started_off_the_requests :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := load_pool_test_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir)
	defer upload_fixture_destroy(&f)
	load_pool_test_manual(&f)
	pool := &f.packs.uploads.pool

	pack_request(&f.packs, "A", {"mesh/plain"})
	upload_pass_tight(&f)
	testing.expect(t, pool.requests.head != nil)
	testing.expect(t, pack_unload(&f.packs, "A"))
	testing.expect(t, pool.requests.head == nil)
	testing.expect_value(t, len(f.packs.uploads.jobs), 0)
}

// The fixture's destroy clears the requests, waits for the jobs that run,
// joins the workers and frees each job. The memory tracker finds no leak.
@(test)
test_packs_destroy_stops_the_workers_and_frees_every_job :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir := load_pool_test_dir(t)
	defer os.remove_all(dir)
	f: Upload_Fixture
	upload_fixture_init(&f, dir, workers = 2)

	pack_request(&f.packs, "A", {"mesh/a", "mesh/b", "mesh/c", "mesh/plain"})
	pack_request(&f.packs, "B", {"prefab/house", "sky/clear", "heightfield/hill", "image/coin"})
	upload_pass_tight(&f)
	upload_fixture_destroy(&f)

	testing.expect_value(t, load_pool_workers(&f.packs.uploads.pool), 0)
}

// The Windows host links -no-thread-local, so there a thread-local cleaner
// frees globals that every thread shares.
@(test)
test_load_workers_run_the_thread_local_cleaners_only_off_windows :: proc(t: ^testing.T) {
	runtime.add_thread_local_cleaner(load_pool_test_count_cleaner)
	before := sync.atomic_load(&load_pool_test_cleaner_runs)
	pool: Load_Pool
	load_pool_start(&pool, LOAD_POOL_TEST_WORKERS, context.allocator)
	load_pool_stop(&pool, context.allocator)
	runs := sync.atomic_load(&load_pool_test_cleaner_runs) - before
	when ODIN_OS == .Windows {
		testing.expect_value(t, runs, 0)
	} else {
		testing.expectf(t, runs >= LOAD_POOL_TEST_WORKERS, "%v cleaner runs, want at least %v", runs, LOAD_POOL_TEST_WORKERS)
	}
}

@(test)
test_load_workers_default_to_the_core_count_minus_2_from_1_to_8 :: proc(t: ^testing.T) {
	Case :: struct {
		value:   string,
		cores:   int,
		workers: int,
		ok:      bool,
	}
	cases := []Case {
		{"", 1, 1, true},
		{"", 4, 2, true},
		{"", 8, 6, true},
		{"", 10, 8, true},
		{"", 32, 8, true},
		{"0", 8, 0, true},
		{"12", 4, 12, true},
		{"64", 4, 64, true},
		{"65", 4, 0, false},
		{"-1", 4, 0, false},
		{"two", 4, 0, false},
	}
	for c in cases {
		workers, ok := load_workers_parse(c.value, c.cores)
		testing.expectf(t, workers == c.workers && ok == c.ok, "%q on %v cores gives %v %v", c.value, c.cores, workers, ok)
	}
}

load_pool_test_count_cleaner :: proc "contextless" () {
	sync.atomic_add(&load_pool_test_cleaner_runs, 1)
}
