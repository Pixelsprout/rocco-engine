package engine

import sg "../sokol-odin/sokol/gfx"
import "arenas"
import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "core:time"
import "system"

// A real-clock upload pass stops when this much time has passed, after at
// least one job and one upload unit.
UPLOAD_BUDGET :: 4 * time.Millisecond

// What one upload pass did. peak_bytes is the most job memory that waited
// for its upload at once during the pass. job_time sums the Span ticks of
// each job result the pass took, so with workers it is not time of the pass.
Upload_Pass_Stats :: struct {
	jobs:       int,
	units:      int,
	peak_bytes: int,
	job_time:   time.Duration,
	// True when the pass ends while a live Load waits for a file on its way.
	fetching:   bool,
}

// The Load jobs and what they wait for. Only the main thread touches it,
// except the pool's queues.
Pack_Uploads :: struct {
 bake_uniform_bytes: int,
 bake_deferred: bool,
	// Oldest first, each job whose result the pass has not taken. The pass
	// takes results in this order, so N workers load as 0 do.
	jobs:          [dynamic]^Load_Job,
	pool:          Load_Pool,
	imports:       Import_Cache,
	fetcher:       Pack_Fetcher,
	// By path. Only the web fetches, and it has 0 workers.
	fetches:       map[string]^File_Fetch,
	assets:        map[string]^Asset_Load,
	textures:      map[Texture_Key]^Texture_Wait,
	// A failed asset's reason waits here until a finished Load logs it.
	failed:        map[string]string,
	// A real-clock pass stops after this. Tests set 0.
	budget:        time.Duration,
	// True while a finished Load builds its Manifest, so no asset loads then.
	prepared:      bool,
	waiting_bytes: int,
	peak_bytes:    int,
	job_time:      time.Duration,
}

// What one loading Pack waits for.
Load_Wait :: struct {
	started:  bool,
	// Each name the Load and its Prefabs reach.
	seen:     map[string]struct {},
	// Each Prefab whose names joined the Load.
	expanded: map[string]struct {},
	// Each Chunk whose World is not loaded yet.
	chunks:   [dynamic]string,
	assets:   [dynamic]^Asset_Load,
	// One ref on each asset found or uploaded for the Load, so no other
	// Unload frees it before the Manifest.
	held:     [dynamic]Held_Asset,
}

// One asset that live Loads wait for, from its read job to its upload. Two
// Loads that name it share it. A mesh has one texture wait per texture of its
// data, nil where it has none, and one per alpha cutoff texture for its
// ordinary image. A Pack Image has one. Its read job waits for its fetches.
// A Sound has no job: it waits here only for its fetch, and loads with the
// Manifest.
Asset_Load :: struct {
 bake: ^Impostor_Load,
 source_job: ^Load_Job,
 bake_transferred: bool,
	name:         string,
	kind:         Asset_Kind,
	job:          ^Load_Job,
	fetches:      [dynamic]^File_Fetch,
	ran:          bool,
	waiters:      int,
	textures:     []^Texture_Wait,
	ordinary:     []^Texture_Wait,
	// A mesh's buffers, one per upload unit, until its table takes them.
	buffers:      Mesh_Buffers,
	buffers_made: int,
 scatter_id: u32,
}

// One texture key that assets wait for. A key the cache holds needs no
// decode: the wait holds a ref on its images. Otherwise one decode job runs,
// and the result belongs to the key, not to the Load that queued it. Each
// GPU copy of the key uploads as one unit into staged, and the cache takes
// them with the last copy. reason says why the decode failed.
Texture_Wait :: struct {
	key:           Texture_Key,
	use:           Texture_Use,
	job:           ^Load_Job,
	ran:           bool,
	failed:        bool,
	upload_failed: bool,
	reason:        string,
	staged:        Texture_Image,
	entry:         ^Texture_Image,
	waiters:       int,
}

Texture_Use :: enum u8 {
	Mesh,
	Image,
	Sky,
}

Asset_Outcome :: enum u8 {
	Added,
	Failed,
	Full,
}

// The upload pass: it starts each new Load, then runs upload units and jobs
// until no work is left. With workers, it takes their results instead of
// running jobs, and with block it waits for them. With block false, it stops
// once budget has passed, after at least one job and one unit. It gives the
// complete Loads at the front of the queue, in Load order, for their loaded
// calls.
pack_upload_pass :: proc(p: ^Packs, allocator: mem.Allocator, block := true, budget := UPLOAD_BUDGET) -> (finished: []Finished_Load, stats: Upload_Pass_Stats) {
	u := &p.uploads
	u.peak_bytes = u.waiting_bytes
	u.job_time = 0
 u.bake_uniform_bytes=0
 u.bake_deferred=false
	start := time.tick_now()
	if load_pool_workers(&u.pool) > 0 {
		pack_take_results(p, wait = false)
	}
	import_cache_poll(&u.imports)
	pack_fetch_poll(p)
	pack_sounds_fetched(p)
	for &load in p.pending {
		if !load.wait.started {
			pack_load_start(p, &load)
		}
	}
	done := make([dynamic]Finished_Load, allocator)
	for {
		for {
			over := !block && time.tick_since(start) >= budget
			if (!over || stats.units == 0) && pack_upload_unit(p) {
				stats.units += 1
				continue
			}
			if (!over || stats.jobs == 0) && pack_run_job(p, block) {
				stats.jobs += 1
				continue
			}
			break
		}
		// A finished World can give a later Load the names of its Chunks.
		if !pack_finish_loads(p, &done) || !block {
			break
		}
	}
	if len(done) > 0 {
		import_cache_loaded(&u.imports)
	}
	stats.peak_bytes = u.peak_bytes
	stats.job_time = u.job_time
	stats.fetching = pack_fetch_waiting(p) || pack_worker_waiting(p) || u.bake_deferred
	return done[:], stats
}

// Frees a Load's wait at its Manifest or its Unload. With release, it drops
// the refs the wait held, which unloads an asset no Pack holds.
pack_load_wait_free :: proc(p: ^Packs, load: ^Pending_Load, release := true) {
	for a in load.wait.assets {
		a.waiters -= 1
		if a.waiters == 0 {
			pack_asset_free(p, a)
		}
	}
	if release {
		for asset in load.wait.held {
			pack_asset_release(p, asset)
		}
	}
	pack_load_wait_delete(p, load)
}

// Frees every job and wait, and releases the texture images the waits hold.
// The tables still hold the uploaded assets and free them.
pack_uploads_destroy :: proc(p: ^Packs) {
	u := &p.uploads
	// Each asset, wait and job belongs to a pending Load, so the cancels free
	// them all.
	for &load in p.pending {
		pack_load_wait_free(p, &load, release = false)
	}
	assert(len(u.assets) == 0 && len(u.textures) == 0 && len(u.jobs) == 0)
	load_pool_stop(&u.pool, p.allocator)
	import_cache_destroy(&u.imports)
	pack_fetches_destroy(p)
	delete(u.jobs)
	delete(u.assets)
	delete(u.textures)
	for name, reason in u.failed {
		delete(name, p.allocator)
		delete(reason, p.allocator)
	}
	delete(u.failed)
}

@(private = "file")
pack_load_start :: proc(p: ^Packs, load: ^Pending_Load) {
	load.wait = {
		started  = true,
		seen     = make(map[string]struct {}, p.allocator),
		expanded = make(map[string]struct {}, p.allocator),
		chunks   = make([dynamic]string, p.allocator),
		assets   = make([dynamic]^Asset_Load, p.allocator),
		held     = make([dynamic]Held_Asset, p.allocator),
	}
	for name in load.assets {
		pack_load_want(p, load, name)
	}
}

// The checks follow pack_asset_id, so a name that it would log or give id 0
// queues no job. The finished Load's Manifest logs it. A Sound loads there,
// as before, so it waits here only for a fetch.
@(private = "file")
pack_load_want :: proc(p: ^Packs, load: ^Pending_Load, name: string) {
	kind := pack_kind(name)
	if name in load.wait.seen {
		return
	}
	load.wait.seen[strings.clone(name, p.allocator)] = {}
	if kind == .Unknown {
		return
	}
	// A Chunk loads the names of its square. Its own slot comes with the
	// Manifest.
	if kind == .Chunk {
		if !pack_load_chunk(p, load, name) {
			append(&load.wait.chunks, strings.clone(name, p.allocator))
		}
		return
	}
	if id, found := pack_table_find(p, kind, name); found {
		if kind != .Sound {
			pack_load_hold(p, load, {kind, id}, name)
		}
		return
	}
	u := &p.uploads
	if name in p.logged_assets || name in u.failed || !slice.contains(p.on_disk, name) {
		return
	}
	if a, loading := u.assets[name]; loading {
		a.waiters += 1
		append(&load.wait.assets, a)
		return
	}
	if pack_table_full(p, kind) {
		return
	}
	a := new(Asset_Load, p.allocator)
	a^ = {name = strings.clone(name, p.allocator), kind = kind, waiters = 1, fetches = make([dynamic]^File_Fetch, p.allocator)}
	pack_fetch_want(p, a)
	if kind == .Sound && len(a.fetches) == 0 {
		pack_asset_free(p, a)
		return
	}
	if kind != .Sound {
		a.job = load_job_new(.Read, kind, pack_dir(p, kind, name), name, nil, p.allocator)
		a.job.owner = a
		pack_job_queue(p, a.job)
	}
	u.assets[a.name] = a
	append(&load.wait.assets, a)
}

// A Prefab's names join the Load once the Prefab is in its table.
@(private = "file")
pack_load_hold :: proc(p: ^Packs, load: ^Pending_Load, asset: Held_Asset, name: string) {
	if pack_refcounted(asset) {
		pack_refs(p, asset)^ += 1
		append(&load.wait.held, asset)
	}
	if asset.kind == .Scatter {
  for point in p.scatters[asset.id-1].data.points { pack_load_want(p,load,point.mesh) }
 }
 if asset.kind==.Lod {
  mesh,ok:=mesh_lookup(p.meshes,asset.id)
  if ok {for tier in mesh.lod.tiers {if tier.impostor!=nil && tier.impostor.shader!="" {pack_load_want(p,load,tier.impostor.shader)}}}
 }
 if asset.kind == .Prefab {
		pack_load_expand(p, load, name, asset.id)
	}
}

// A World that the Load names directly loads only its heightfield: its
// Chunks load the rest. It stays a World when another Prefab of the Load
// places it. A World that the Load only reaches expands as a plain Prefab.
@(private = "file")
pack_load_expand :: proc(p: ^Packs, load: ^Pending_Load, name: string, id: u32) {
	prefab, ok := prefab_lookup(&p.prefabs, id)
	if !ok || name in load.wait.expanded {
		return
	}
	if prefab.chunk_size > 0 && slice.contains(load.assets, name) {
		if prefab.far_ground.image != "" { pack_load_want(p, load, prefab.far_ground.image) }
		if prefab.heightfield != "" {
			pack_load_want(p, load, prefab.heightfield)
		}
		return
	}
	load.wait.expanded[strings.clone(name, p.allocator)] = {}
	for each in prefab_asset_names(prefab^, context.temp_allocator) {
		pack_load_want(p, load, each)
	}
}

// False while the Chunk's World is not loaded.
@(private = "file")
pack_load_chunk :: proc(p: ^Packs, load: ^Pending_Load, name: string) -> bool {
	world_name, column, row, parsed := chunk_name_parse(name)
	if !parsed {
		return true
	}
	_, square := world_square(p, world_name, column, row) or_return
	for each in square.names {
		pack_load_want(p, load, each)
	}
	return true
}

@(private = "file")
pack_load_wait_delete :: proc(p: ^Packs, load: ^Pending_Load) {
	for set in ([]^map[string]struct {}{&load.wait.seen, &load.wait.expanded}) {
		for name in set {
			delete(name, p.allocator)
		}
		delete(set^)
	}
	for name in load.wait.chunks {
		delete(name, p.allocator)
	}
	delete(load.wait.chunks)
	delete(load.wait.assets)
	delete(load.wait.held)
	load.wait = {}
}

@(private = "file")
pack_job_queue :: proc(p: ^Packs, job: ^Load_Job) {
	append(&p.uploads.jobs, job)
	if load_pool_accepts(&p.uploads.pool, job) {
		load_pool_send(&p.uploads.pool, job)
	}
}

// True for a job that a pass must leave to a Web Worker. A native pass can wait
// for its workers instead, so there it is always false.
@(private = "file")
pack_job_is_out :: proc(p: ^Packs, job: ^Load_Job) -> bool {
	return !LOAD_POOL_BLOCKS && load_pool_accepts(&p.uploads.pool, job) && !job.done
}

@(private = "file")
pack_worker_waiting :: proc(p: ^Packs) -> bool {
	for job in p.uploads.jobs {
		if pack_job_is_out(p, job) { return true }
	}
	return false
}

// Takes the oldest job's result. With workers, it waits for the result when
// block is true. With 0 workers, it runs the oldest job whose files are all
// in the page, inline. A page also does that beside its Web Workers. A job is never split. A read whose fetch failed does
// not run: it fails.
@(private = "file")
pack_run_job :: proc(p: ^Packs, block: bool) -> bool {
	if LOAD_POOL_BLOCKS && load_pool_workers(&p.uploads.pool) > 0 {
		return pack_take_job(p, block)
	}
	u := &p.uploads
	pack_take_results(p, wait = false)
	i := pack_job_next(p, block)
	if i < 0 {
		return false
	}
	job := u.jobs[i]
	ordered_remove(&u.jobs, i)
	if job.done {
		pack_job_done(p, job)
		return true
	}
	reason: string
	if a, read := job.owner.(^Asset_Load); read {
		_, reason = pack_fetch_state(a)
	}
	if reason == "" {
		load_job_run(job)
	} else {
		job.reason = strings.clone(reason, arenas.allocator(&job.arena))
	}
	pack_job_done(p, job)
	return true
}

// Takes the oldest job once a worker gives its result.
@(private = "file")
pack_take_job :: proc(p: ^Packs, wait: bool) -> bool {
	u := &p.uploads
	if len(u.jobs) == 0 {
		return false
	}
	job := u.jobs[0]
	pack_take_results(p, wait = false)
	for wait && !job.done {
		pack_take_results(p, wait = true)
	}
	if !job.done {
		return false
	}
	ordered_remove(&u.jobs, 0)
	pack_job_done(p, job)
	return true
}

// Marks each result the workers gave as done. A cancelled job frees here.
@(private = "file")
pack_take_results :: proc(p: ^Packs, wait: bool) {
	for job := load_pool_take(&p.uploads.pool, wait); job != nil; job = load_pool_take(&p.uploads.pool, false) {
		if job.owner == nil {
			load_job_free(job, p.allocator)
		} else {
			job.done = true
		}
	}
}

// The index of the next job to run or settle, or -1. A blocking pass keeps the
// order of a native run, so a job waits there behind a fetch or a Web Worker.
@(private = "file")
pack_job_next :: proc(p: ^Packs, block: bool) -> int {
	for job, i in p.uploads.jobs {
		if pack_job_is_out(p, job) {
			if block {
				return -1
			}
			continue
		}
		if a, read := job.owner.(^Asset_Load); read {
			if state, _ := pack_fetch_state(a); state == .Fetching {
				if block {
					return -1
				}
				continue
			}
		}
		return i
	}
	return -1
}

// A Sound whose file arrived is ready for the Manifest. One whose fetch
// failed fails.
@(private = "file")
pack_sounds_fetched :: proc(p: ^Packs) {
	sounds := make([dynamic]^Asset_Load, context.temp_allocator)
	for _, a in p.uploads.assets {
		if a.kind == .Sound && !a.ran {
			append(&sounds, a)
		}
	}
	for a in sounds {
		switch state, reason := pack_fetch_state(a); state {
		case .Arrived:
			a.ran = true
		case .Failed:
			pack_asset_settle(p, a, 0, reason, .Failed)
		case .Fetching:
		}
	}
}

@(private = "file")
pack_job_done :: proc(p: ^Packs, job: ^Load_Job) {
	u := &p.uploads
	u.waiting_bytes += job.bytes
	u.peak_bytes = max(u.peak_bytes, u.waiting_bytes)
	u.job_time += time.tick_diff(job.start, job.end)
	switch owner in job.owner {
	case ^Asset_Load:
		owner.ran = true
		pack_fetch_release(p, owner)
		if job.reason != "" {
   if job.kind==.Bake_Source {
    if slice.contains(p.on_disk,job.name) {system.eprintfln("LOD %q could not bake its impostor: %v",owner.name,job.reason)}
    return
   }
			pack_asset_settle(p, owner, 0, job.reason, .Failed)
			return
		}
  if job.kind == .Bake_Source {
   set:=&owner.job.output.(Lod_Set)
   set.source=job.output.(Mesh_Data)
  } else {pack_asset_read(p, owner)}
	case ^Texture_Wait:
		owner.ran = true
		if job.reason != "" {
			owner.failed = true
			owner.reason = strings.clone(job.reason, p.allocator)
			pack_job_release(p, &owner.job)
		}
	}
}

// Looks up each texture key of a read result. A miss queues a decode job.
@(private = "file")
pack_asset_read :: proc(p: ^Packs, a: ^Asset_Load) {
 if data,ok:=a.job.output.(Scatter_Data); ok {
  for &load in p.pending { if a.name in load.wait.seen { for point in data.points { pack_load_want(p,&load,point.mesh) } } }
 }
	#partial switch read in a.job.output {
 case Lod_Set:
  for tier in read.tiers {
   if tier.impostor==nil {continue}
   for &load in p.pending {
    if slice.contains(load.wait.assets[:],a) && tier.impostor.shader!="" {pack_load_want(p,&load,tier.impostor.shader)}
   }
  }
  for tier in read.tiers {
   if tier.impostor==nil {continue}
   source:=read.tiers[0].mesh
   a.source_job=load_job_new(.Bake_Source,.Mesh,pack_dir(p,.Mesh,source),source,nil,p.allocator)
   a.source_job.owner=a
   old_name,old_kind:=a.name,a.kind
   a.name,a.kind=source,.Mesh
   pack_fetch_want(p,a)
   a.name,a.kind=old_name,old_kind
   a.ran=false
   pack_job_queue(p,a.source_job)
   break
  }
	case Mesh_Data:
		a.textures = make([]^Texture_Wait, len(read.textures), p.allocator)
		a.ordinary = make([]^Texture_Wait, len(read.textures), p.allocator)
		for tex, i in read.textures {
			if tex.png == nil {
				continue
			}
			a.textures[i] = pack_mesh_texture_want(p, a.name, tex)
			if tex.alpha_cutoff > 0 && p.meshes.uploaded {
				ordinary := tex
				ordinary.key.cutoff_bits = 0
				ordinary.alpha_cutoff = 0
				a.ordinary[i] = pack_mesh_texture_want(p, a.name, ordinary)
			}
		}
	case Image_Read:
		a.textures = make([]^Texture_Wait, 1, p.allocator)
		w, decode := pack_texture_want(p, read.key, .Image, hit = read.sized)
		if decode {
			pngs := [][]byte{read.png}
			pack_texture_decode(p, w, load_job_new(.Decode_Image, .Image, pack_dir(p, .Image, a.name), a.name, pngs, p.allocator))
		}
		a.textures[0] = w
	case Sky_Read:
		a.textures = make([]^Texture_Wait, 1, p.allocator)
		w, decode := pack_texture_want(p, read.key, .Sky, hit = read.sized)
		if decode {
			files := read.files
			pack_texture_decode(p, w, load_job_new(.Decode_Sky, .Sky, pack_dir(p, .Sky, a.name), a.name, files[:], p.allocator))
		}
		a.textures[0] = w
	}
}

@(private = "file")
pack_mesh_texture_want :: proc(p: ^Packs, name: string, tex: Texture) -> ^Texture_Wait {
	w, decode := pack_texture_want(p, tex.key, .Mesh)
	if decode {
		pngs := [][]byte{tex.png}
		job := load_job_new(.Decode_Texture, .Mesh, "", name, pngs, p.allocator)
		job.texture = {key = tex.key, sampler = tex.sampler, srgb = tex.srgb, alpha_cutoff = tex.alpha_cutoff}
		job.gpu_bc7 = p.meshes.uploaded && p.meshes.texture_cache.gpu_bc7
		if job.gpu_bc7 {
			job.copy = import_copy_of(&p.uploads.imports, tex.key, arenas.allocator(&job.arena))
		}
		pack_texture_decode(p, w, job)
	}
	return w
}

// The wait for a key, which assets share. decode is true for a new wait
// whose key the cache does not hold: its decode job is the caller's to make.
// hit false skips the cache, for a key whose size is not known.
@(private = "file")
pack_texture_want :: proc(p: ^Packs, key: Texture_Key, use: Texture_Use, hit := true) -> (w: ^Texture_Wait, decode: bool) {
	u := &p.uploads
	if found, waiting := u.textures[key]; waiting {
		found.waiters += 1
		return found, false
	}
	w = new(Texture_Wait, p.allocator)
	w^ = {key = key, use = use, waiters = 1, staged = {key = key}}
	u.textures[key] = w
	if pack_texture_gpu(p, use) && hit {
		if entry, held := texture_cache_hold(&p.meshes.texture_cache, key); held {
			w.entry = entry
			w.ran = true
			return w, false
		}
	}
	return w, true
}

// False without a GPU: then the asset keeps the decoded pixels.
@(private = "file")
pack_texture_gpu :: proc(p: ^Packs, use: Texture_Use) -> bool {
	switch use {
	case .Mesh:
		return p.meshes.uploaded
	case .Image:
		return p.images.uploaded
	case .Sky:
		return p.skies.uploaded
	}
	return false
}

@(private = "file")
pack_texture_decode :: proc(p: ^Packs, w: ^Texture_Wait, job: ^Load_Job) {
	w.job = job
	job.owner = w
	pack_job_queue(p, job)
}

// Picks the next upload unit from the oldest Load first: one image with its
// mip chain, or one mesh buffer. An asset whose images and buffers are all
// made goes into its table; a mesh does so with its last buffer.
@(private = "file")
pack_upload_unit :: proc(p: ^Packs) -> bool {
	for &load in p.pending {
		for a in load.wait.assets {
			if !a.ran || a.kind == .Sound {
				continue
			}
			for w in a.textures {
				if pack_texture_uploadable(p, w) {
					pack_texture_upload(p, w)
					return true
				}
			}
			for w in a.ordinary {
				if pack_texture_uploadable(p, w) {
					pack_texture_upload(p, w)
					return true
				}
			}
			if !pack_asset_ready(p, a) {
				continue
			}
			if a.kind == .Mesh && p.meshes.uploaded && a.buffers_made < len(Mesh_Buffer) && !pack_table_full(p, .Mesh) {
				which := Mesh_Buffer(a.buffers_made)
				data := a.job.output.(Mesh_Data)
				a.buffers[which] = mesh_buffer_make(p.meshes, data, data.vertex_colors, which)
				a.buffers_made += 1
				if a.buffers_made < len(Mesh_Buffer) {
					return true
				}
			}
   if a.kind==.Scatter {
    if a.scatter_id==0 {
     a.scatter_id=scatter_add(p,a.name,a.job.output.(Scatter_Data))
     p.scatters[a.scatter_id-1].live=false
     p.scatters[a.scatter_id-1].base=scatter_placement_build(p,a.scatter_id,POSE_IDENTITY,{1,1,1},{},128)
    }
    if p.meshes.uploaded {
     bytes,done:=scatter_placement_upload(&p.scatters[a.scatter_id-1].base)
     p.scatter_upload_bytes+=u64(bytes)
     if p.scatters[a.scatter_id-1].base.failed { pack_asset_settle(p,a,0,"Scatter GPU buffer allocation failed",.Failed); return true }
     if !done { return true }
    }
   }
   if a.kind == .Lod && p.meshes.uploaded {
    if pack_table_full(p,.Lod) {pack_asset_settle(p,a,0,"",.Full);return true}
    bytes:=impostor_uniform_bytes(a)
    if bytes>IMPOSTOR_UNIFORM_BYTES {pack_asset_settle(p,a,0,"impostor bake uniform reserve exhausted",.Failed);return true}
    if bytes>IMPOSTOR_UNIFORM_BYTES-p.uploads.bake_uniform_bytes {p.uploads.bake_deferred=true;continue}
    p.uploads.bake_uniform_bytes+=bytes
    finished, reason := impostor_load_unit(p,a)
    if reason != "" { pack_asset_settle(p,a,0,reason,.Failed);return true }
    if !finished { return true }
   }
			id, reason, outcome := pack_asset_add(p, a)
			pack_asset_settle(p, a, id, reason, outcome)
			return true
		}
	}
	return false
}

@(private = "file")
pack_texture_uploadable :: proc(p: ^Packs, w: ^Texture_Wait) -> bool {
	return w != nil && w.ran && !w.failed && !w.upload_failed && w.entry == nil && pack_texture_gpu(p, w.use)
}

// One GPU copy of the key: one image with its mip chain. With the last copy,
// the cache takes the key and the wait holds its ref. A mesh texture needs
// its decode no more; a Pack Image or sky reads its size there.
@(private = "file")
pack_texture_upload :: proc(p: ^Packs, w: ^Texture_Wait) {
	descs: [TEXTURE_COPIES_MAX]sg.Image_Desc
	copies: int
	#partial switch out in w.job.output {
	case Texture:
		descs[0], copies = texture_image_desc(out), 1
	case Decoded_Image:
		image := image_descs(out.width, out.height, out.pixels, out.linear)
		copy(descs[:], image[:])
		copies = len(image)
	case Sky_Decoded:
		descs, copies = sky_descs(out.side, out.pixels, out.lighting), TEXTURE_COPIES_MAX
	}
	cache := &p.meshes.texture_cache
	if !texture_cache_stage(cache, &w.staged, descs[w.staged.copies]) {
		w.upload_failed = true
		pack_job_release(p, &w.job)
		return
	}
	if w.staged.copies < copies {
		return
	}
	w.entry = texture_cache_insert(cache, &w.staged)
	if w.use == .Mesh {
		// The saver thread owns a job that the cache took.
		bytes := w.job.bytes
		if import_cache_uploaded(&p.uploads.imports, w.job) {
			p.uploads.waiting_bytes -= bytes
			w.job = nil
		}
		pack_job_release(p, &w.job)
	}
}

// Without a GPU, a decoded texture is ready: the asset keeps its pixels.
@(private = "file")
pack_texture_ready :: proc(p: ^Packs, w: ^Texture_Wait) -> bool {
	return w == nil || w.failed || w.upload_failed || w.entry != nil || (w.ran && !pack_texture_gpu(p, w.use))
}

@(private = "file")
pack_asset_ready :: proc(p: ^Packs, a: ^Asset_Load) -> bool {
	if !a.ran { return false }
 if data,ok:=a.job.output.(Scatter_Data); ok {
  for point in data.points { if _,pending:=p.uploads.assets[point.mesh]; pending { return false } }
 }
 if a.kind==.Lod {
  for tier in a.job.output.(Lod_Set).tiers {if tier.impostor!=nil && tier.impostor.shader in p.uploads.assets {return false}}
 }
	for w in a.textures {
		if !pack_texture_ready(p, w) { return false }
	}
	for w in a.ordinary {
		if !pack_texture_ready(p, w) { return false }
	}
	return true
}

// Gives the asset to each Load that waits for it, then frees it. A failure
// waits in failed for the first finished Load to log it.
@(private = "file")
pack_asset_settle :: proc(p: ^Packs, a: ^Asset_Load, id: u32, reason: string, outcome: Asset_Outcome) {
	u := &p.uploads
	delete_key(&u.assets, a.name)
	if outcome == .Failed && a.name not_in u.failed {
		u.failed[strings.clone(a.name, p.allocator)] = strings.clone(reason, p.allocator)
	}
	for &load in p.pending {
		i, waits := slice.linear_search(load.wait.assets[:], a)
		if !waits {
			continue
		}
		ordered_remove(&load.wait.assets, i)
		if outcome == .Added {
			pack_load_hold(p, &load, {a.kind, id}, a.name)
		}
	}
	pack_asset_free(p, a)
}

@(private = "file")
pack_asset_free :: proc(p: ^Packs, a: ^Asset_Load) {
 if a.scatter_id!=0 && !p.scatters[a.scatter_id-1].live { scatter_asset_destroy(p,&p.scatters[a.scatter_id-1]) }
	u := &p.uploads
 impostor_load_destroy(p,a)
 pack_job_release(p,&a.source_job)
	if found, ok := u.assets[a.name]; ok && found == a {
		delete_key(&u.assets, a.name)
	}
	pack_job_release(p, &a.job)
	pack_fetch_release(p, a)
	for buffer in a.buffers {
		if buffer.id != 0 {
			p.meshes.gpu.destroy_buffer(p.meshes.gpu.ctx, buffer)
		}
	}
	for w in a.textures {
		pack_texture_detach(p, w)
	}
	for w in a.ordinary {
		pack_texture_detach(p, w)
	}
	delete(a.textures, p.allocator)
	delete(a.ordinary, p.allocator)
	delete(a.name, p.allocator)
	free(a, p.allocator)
}

@(private = "file")
pack_texture_detach :: proc(p: ^Packs, w: ^Texture_Wait) {
	if w == nil {
		return
	}
	w.waiters -= 1
	if w.waiters > 0 {
		return
	}
	delete_key(&p.uploads.textures, w.key)
	texture_cache_unstage(&p.meshes.texture_cache, &w.staged)
	texture_cache_release_copies(&p.meshes.texture_cache, w.entry)
	pack_job_release(p, &w.job)
	delete(w.reason, p.allocator)
	free(w, p.allocator)
}

// Frees a job, and takes it off the queue if the pass has not taken its
// result. A worker is never interrupted: a job out on a worker loses its
// owner and frees when its result comes.
@(private = "file")
pack_job_release :: proc(p: ^Packs, job: ^^Load_Job) {
	if job^ == nil {
		return
	}
	u := &p.uploads
	if i, queued := slice.linear_search(u.jobs[:], job^); queued {
		ordered_remove(&u.jobs, i)
		if load_pool_workers(&u.pool) == 0 || job^.done || load_pool_cancel(&u.pool, job^) {
			load_job_free(job^, p.allocator)
		} else {
			job^.owner = nil
		}
	} else {
		u.waiting_bytes -= job^.bytes
		load_job_free(job^, p.allocator)
	}
	job^ = nil
}

// The front Loads whose waits are empty build their Manifests, in Load order.
// Every asset they reach is in its table or has failed, so pack_load loads
// nothing. It gives true when a Chunk whose World just loaded gave the next
// Load more work.
@(private = "file")
pack_finish_loads :: proc(p: ^Packs, done: ^[dynamic]Finished_Load) -> (more: bool) {
	for len(p.pending) > 0 {
		load := &p.pending[0]
		if !load.wait.started {
			return false
		}
		for i := 0; i < len(load.wait.chunks); {
			name := load.wait.chunks[i]
			if pack_load_chunk(p, load, name) {
				delete(name, p.allocator)
				ordered_remove(&load.wait.chunks, i)
			} else {
				i += 1
			}
		}
		for a in load.wait.assets {
			if a.kind != .Sound || !a.ran {
				return pack_job_next(p, block = true) >= 0
			}
		}
		p.uploads.prepared = true
		lines: []Manifest_Line
		if load.reload {
			lines = pack_load_again(p, load.pack, load.assets, done.allocator)
		} else {
			lines, _ = pack_load(p, load.pack, load.assets, done.allocator)
		}
		p.uploads.prepared = false
		// The first lines name the pending strings, which go next.
		for &line in lines {
			line.name = strings.clone(line.name, done.allocator)
		}
		append(done, Finished_Load{pack = strings.clone(load.pack, done.allocator), lines = lines})
		pack_load_wait_free(p, load)
		pending_load_delete(p, load)
		ordered_remove(&p.pending, 0)
	}
	return false
}

// Moves the job's output into the tables. A full table is not a failure: the
// Manifest logs it as full, and a later Load tries again.
@(private = "file")
pack_asset_add :: proc(p: ^Packs, a: ^Asset_Load) -> (id: u32, reason: string, outcome: Asset_Outcome) {
	if pack_table_full(p, a.kind) {
		return 0, "", .Full
	}
	job := a.job
	ok := true
	#partial switch a.kind {
 case .Scatter: id=a.scatter_id; p.scatters[id-1].live=true
 case .Lod:
 set := job.output.(Lod_Set)
 lod_validate_names(p, set)
 id, ok = lod_table_add(p.meshes, a.name, set)
 a.bake_transferred=ok
	case .Mesh:
		id, reason, ok = pack_mesh_add(p, a)
	case .Image:
		t := p.images
		read := job.output.(Image_Read)
		w := a.textures[0]
		if w.failed {
			return 0, fmt.tprintf("%v is not a PNG it can read", asset_path(.Image, pack_dir(p, .Image, a.name), a.name)), .Failed
		}
		if w.upload_failed {
			return 0, "GPU texture upload failed", .Failed
		}
		width, height := read.width, read.height
		pixels, linear: []byte
		if w.job != nil {
			decoded := w.job.output.(Decoded_Image)
			width, height = decoded.width, decoded.height
			if w.entry == nil {
				pixels, linear = slice.clone(decoded.pixels, t.allocator), slice.clone(decoded.linear, t.allocator)
			}
		}
		slot, _ := image_table_add(t, strings.clone(a.name, t.allocator), width, height, pixels, linear, read.key)
		id = image_id(t, slot)
	case .Sky:
		t := p.skies
		read := job.output.(Sky_Read)
		w := a.textures[0]
		if w.failed {
			return 0, w.reason, .Failed
		}
		if w.upload_failed {
			return 0, "GPU texture upload failed", .Failed
		}
		side := read.side
		pixels: []byte
		lighting: Sky_Lighting
		if w.job != nil {
			decoded := w.job.output.(Sky_Decoded)
			side = decoded.side
			if w.entry == nil {
				pixels, lighting = slice.clone(decoded.pixels, t.allocator), sky_lighting_clone(decoded.lighting, t.allocator)
			}
		}
		slot, _ := sky_table_add(t, strings.clone(a.name, t.allocator), side, pixels, read.key, lighting)
		id = sky_id(t, slot)
	case .Heightfield:
		t := &p.heightfields
		field := job.output.(Heightfield)
		field.name = strings.clone(a.name, t.allocator)
		field.values = slice.clone(field.values, t.allocator)
		id = heightfield_table_add(t, field)
	case .Prefab:
		path := asset_path(.Prefab, pack_dir(p, .Prefab, a.name), a.name)
		id, reason, ok = prefab_add_file(&p.prefabs, path, a.name, ([]byte)(job.output.(File_Read)))
	case .Shader:
		t := &p.shaders
		caller_temp := context.temp_allocator
		scratch: arenas.Arena
		defer arenas.destroy(&scratch)
		context.temp_allocator = arenas.allocator(&scratch)
		id, reason, ok = shader_add_bytes(t, a.name, slice.clone(([]byte)(job.output.(File_Read)), t.allocator))
		reason = strings.clone(reason, caller_temp)
	}
	return id, reason, .Added if ok else .Failed
}

// The mesh takes the buffers the units made. Its textures are in the cache,
// or without a GPU, the mesh keeps a copy of each decode.
@(private = "file")
pack_mesh_add :: proc(p: ^Packs, a: ^Asset_Load) -> (id: u32, reason: string, ok: bool) {
	t := p.meshes
	read := a.job.output.(Mesh_Data)
	notes := a.job.notes
	data := mesh_data_clone(read, t.allocator)
	data.textures = make([]Texture, len(read.textures), t.allocator)
	for tex, i in read.textures {
		w := a.textures[i]
		if w == nil {
			continue
		}
		if w.failed {
			notes += {.Bad_Png}
			continue
		}
		if t.uploaded {
			data.textures[i] = {key = tex.key, sampler = tex.sampler, srgb = tex.srgb, alpha_cutoff = tex.alpha_cutoff}
		} else {
			data.textures[i] = texture_clone(w.job.output.(Texture), t.allocator)
			data.textures[i].sampler = tex.sampler
		}
	}
	path := asset_path(.Mesh, pack_dir(p, .Mesh, a.name), a.name)
	for note in notes {
		system.eprintfln("%v loaded, but %v", path, GLB_NOTE_REASONS[note])
	}
	slot, added := mesh_table_add(t, strings.clone(a.name, t.allocator), data, a.buffers)
	a.buffers = {}
	if !added {
		return 0, "GPU texture upload failed", false
	}
	return mesh_id(t, slot), "", true
}

@(private = "file")
pack_table_find :: proc(p: ^Packs, kind: Asset_Kind, name: string) -> (id: u32, found: bool) {
	switch kind {
 case .Scatter: return scatter_find(p,name)
	case .Mesh, .Lod:
		return mesh_table_find(p.meshes, name)
	case .Sky:
		return sky_table_find(p.skies, name)
	case .Sound:
		return sound_table_find(&p.audio.sounds, name)
	case .Image:
		return image_table_find(p.images, name)
	case .Shader:
		return shader_table_find(&p.shaders, name)
	case .Prefab:
		return prefab_table_find(&p.prefabs, name)
	case .Heightfield:
		return heightfield_table_find(&p.heightfields, name)
	case .Chunk:
		return chunk_find(p, name)
	case .Unknown:
	}
	return 0, false
}

@(private = "file")
pack_table_full :: proc(p: ^Packs, kind: Asset_Kind) -> bool {
	switch kind {
 case .Scatter: return len(p.scatters)>=SLOT_LIMIT
	case .Mesh, .Lod:
		return mesh_table_full(p.meshes)
	case .Sky:
		return sky_table_full(p.skies)
	case .Sound:
		return sound_table_full(&p.audio.sounds)
	case .Image:
		return image_table_full(p.images)
	case .Shader:
		return shader_table_full(&p.shaders)
	case .Prefab:
		return prefab_table_full(&p.prefabs)
	case .Heightfield:
		return heightfield_table_full(&p.heightfields)
	case .Chunk, .Unknown:
	}
	return true
}
