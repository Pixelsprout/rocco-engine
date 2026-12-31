package engine

import "core:crypto/sha2"
import "core:encoding/endian"
import "core:encoding/hex"
import "core:fmt"
import "core:hash/xxhash"
import "core:mem"
import "core:slice"
import "core:strings"
import "core:time"
import "system"

IMPORT_CACHE_ENV :: "ROCCO_IMPORT_CACHE"
// Raise it when one PNG with the same choices gives other bytes, such as after
// a change to the encoder, the mips or the alpha coverage. Old copies then have
// names that no Load looks for.
IMPORT_VERSION :: 1
IMPORT_CACHE_LIMIT :: 2_000_000_000
IMPORT_SUFFIX :: ".bc7"
IMPORT_MAGIC :: "ROCCOBC7"
IMPORT_HEADER_BYTES :: len(IMPORT_MAGIC) + sha2.DIGEST_SIZE_256 + size_of(u64)
// A temporary file this old belongs to a write that a crash stopped.
IMPORT_TEMP_AGE :: time.Hour

// Where a run keeps its copies. With no dir it keeps none.
Import_Place :: struct {
	dir:     string,
	// Why a run that wants copies has no dir.
	problem: string,
}

// How many textures the run took from copies, and how many it converted.
Import_Counts :: struct {
	read, made: int,
}

// The key says which PNG and which choices the copy holds.
Import_Copy :: struct {
	key:  [sha2.DIGEST_SIZE_256]byte,
	path: string,
}

// The Import cache of one run (ADR 0085). Only the main thread touches it. The
// Load workers read copies, and the one worker of saver writes and deletes them.
Import_Cache :: struct {
	place:     Import_Place,
	version:   u32,
	limit:     i64,
	counts:    Import_Counts,
	saver:     Load_Pool,
	// A copy was sent to saver since the last check of the limit.
	grown:     bool,
	// A run logs its first problem with the folder and no other.
	logged:    bool,
	allocator: mem.Allocator,
}

// A replay, a test or a Driver must not fill or read the folder of the person, so
// only a run on the real clock with no Frame count uses it. ROCCO_IMPORT_CACHE
// names a folder for any run.
import_place :: proc(folder: string, mode: Run_Mode, exit_after_frames: int, system: Person_System, get: proc(name: string) -> string) -> Import_Place {
	if folder != "" {
		return {dir = folder}
	}
	if mode != .Real_Clock || exit_after_frames > 0 {
		return {}
	}
	dir, problem := import_person_dir(system, get)
	if problem != "" {
		return {problem = problem}
	}
	return {dir = strings.concatenate({dir, "/rocco/imports"}, context.temp_allocator)}
}

import_person_dir :: proc(system: Person_System, get: proc(name: string) -> string) -> (dir, problem: string) {
	switch system {
	case .Windows:
		dir = get("LOCALAPPDATA")
		return dir, "LOCALAPPDATA is not set" if dir == "" else ""
	case .MacOS:
		home := get("HOME")
		if home == "" { return "", "HOME is not set" }
		return strings.concatenate({home, "/Library/Caches"}, context.temp_allocator), ""
	case .Other:
		// The XDG rules ignore a relative path.
		if cache := get("XDG_CACHE_HOME"); strings.has_prefix(cache, "/") { return cache, "" }
		home := get("HOME")
		if home == "" { return "", "HOME is not set" }
		return strings.concatenate({home, "/.cache"}, context.temp_allocator), ""
	}
	return
}

import_cache_init :: proc(c: ^Import_Cache, place: Import_Place, allocator: mem.Allocator) {
	c^ = {
		place     = {dir = strings.clone(place.dir, allocator)},
		version   = IMPORT_VERSION,
		limit     = IMPORT_CACHE_LIMIT,
		allocator = allocator,
	}
	if place.problem != "" {
		import_cache_log(c, place.problem)
	}
}

// Waits for the copies that saver still writes, so the next start has them.
import_cache_destroy :: proc(c: ^Import_Cache) {
	load_pool_finish(&c.saver)
	import_cache_poll(c)
	load_pool_stop(&c.saver, c.allocator)
	delete(c.place.dir, c.allocator)
	c^ = {}
}

// The copy of a texture that the GPU can take as BC7. The path is empty when
// the run keeps no copies or a rule keeps the texture RGBA8.
import_copy :: proc(c: ^Import_Cache, key: Texture_Key, allocator: mem.Allocator) -> (out: Import_Copy) {
	if c.place.dir == "" || key.nearest {
		return
	}
	choices: [10]byte
	endian.unchecked_put_u32le(choices[0:], c.version)
	endian.unchecked_put_u32le(choices[4:], key.cutoff_bits)
	choices[8] = 1 if key.role == .Srgb else 0
	choices[9] = 1 if key.mipmaps else 0
	digest := key.digest
	hash: sha2.Context_256
	sha2.init_256(&hash)
	sha2.update(&hash, digest[:])
	sha2.update(&hash, choices[:])
	sha2.final(&hash, out.key[:])
	name := hex.encode(out.key[:], context.temp_allocator)
	out.path = strings.concatenate({c.place.dir, "/", string(name), IMPORT_SUFFIX}, allocator)
	return
}

// Not ok for a copy that is missing, cut off or damaged. A worker thread can
// call this.
import_copy_read :: proc(copy: Import_Copy, png: []byte, want: Texture, allocator: mem.Allocator) -> (tex: Texture, ok: bool) {
	width, height := png_size(png) or_return
	if !texture_converts(width, height, want.sampler, gpu_bc7 = true) {
		return
	}
	bytes, err := system.read_entire_file(copy.path, allocator)
	if err != nil || len(bytes) < IMPORT_HEADER_BYTES {
		return
	}
	header, blocks := bytes[:IMPORT_HEADER_BYTES], bytes[IMPORT_HEADER_BYTES:]
	expected := import_copy_header(copy.key, blocks)
	if string(header) != string(expected[:]) {
		return
	}
	tex = want
	tex.format = .Bc7
	tex.pixels = blocks
	tex.levels = texture_bc7_levels(width, height, want.sampler.mipmaps, blocks, allocator) or_return
	// The last use, for the limit. A folder that refuses this still gives copies.
	_ = system.mark_file_used(copy.path, header[:1])
	return tex, true
}

// A worker thread can call this.
import_copy_write :: proc(copy: Import_Copy, tex: Texture) -> (why: string) {
	dir, _ := system.split_path(copy.path)
	if err := system.make_folders(dir); err != nil {
		return fmt.tprintf("%v: %v", dir, system.error_string(err))
	}
	header := import_copy_header(copy.key, tex.pixels)
	if err := system.write_cache_file(copy.path, {header[:], tex.pixels}); err != nil {
		return fmt.tprintf("%v: %v", copy.path, system.error_string(err))
	}
	return ""
}

// Deletes the copies with the oldest last use until the rest fit in limit. It
// leaves each file that the host did not name. A worker thread can call this.
import_cache_prune :: proc(dir: string, limit: i64) {
	files, err := system.list_cache_files(dir, context.temp_allocator)
	if err != nil {
		return
	}
	copies := make([dynamic]system.Cache_File, context.temp_allocator)
	total: i64
	for file in files {
		switch import_file_kind(file.name) {
		case .Copy:
			append(&copies, file)
			total += file.size
		case .Temporary:
			if time.since(file.used) > IMPORT_TEMP_AGE {
				_ = system.delete_file(fmt.tprintf("%v/%v", dir, file.name))
			}
		case .Other:
		}
	}
	slice.sort_by(copies[:], proc(a, b: system.Cache_File) -> bool {return time.diff(a.used, b.used) > 0})
	for file in copies {
		if total <= limit {
			return
		}
		if system.delete_file(fmt.tprintf("%v/%v", dir, file.name)) == nil {
			total -= file.size
		}
	}
}

// Takes over a job whose texture is on the GPU, and writes its copy in the
// background.
import_cache_save :: proc(c: ^Import_Cache, job: ^Load_Job) {
	job.kind = .Save_Import
	import_cache_send(c, job)
	c.grown = true
}

// Frees what saver finished. After a Load, it asks for a check of the limit.
import_cache_poll :: proc(c: ^Import_Cache, loaded := false) {
	for job := load_pool_take(&c.saver, wait = false); job != nil; job = load_pool_take(&c.saver, wait = false) {
		if job.reason != "" {
			import_cache_log(c, job.reason)
		}
		load_job_free(job, c.allocator)
	}
	if loaded && c.grown {
		job := load_job_new(.Prune_Imports, .Unknown, c.place.dir, "", nil, c.allocator)
		job.import_limit = c.limit
		import_cache_send(c, job)
		c.grown = false
	}
}

@(private = "file")
Import_File_Kind :: enum {
	Other,
	Copy,
	Temporary,
}

@(private = "file")
import_file_kind :: proc(name: string) -> Import_File_Kind {
	DIGITS :: 2 * sha2.DIGEST_SIZE_256
	if len(name) < DIGITS + len(IMPORT_SUFFIX) || name[DIGITS:][:len(IMPORT_SUFFIX)] != IMPORT_SUFFIX {
		return .Other
	}
	for char in transmute([]byte)name[:DIGITS] {
		switch char {
		case '0' ..= '9', 'a' ..= 'f':
		case:
			return .Other
		}
	}
	rest := name[DIGITS + len(IMPORT_SUFFIX):]
	if rest == "" {
		return .Copy
	}
	return .Temporary if strings.has_suffix(rest, ".tmp") else .Other
}

@(private = "file")
import_copy_header :: proc(key: [sha2.DIGEST_SIZE_256]byte, blocks: []byte) -> (header: [IMPORT_HEADER_BYTES]byte) {
	key := key
	copy(header[:], IMPORT_MAGIC)
	copy(header[len(IMPORT_MAGIC):], key[:])
	endian.unchecked_put_u64le(header[len(IMPORT_MAGIC) + len(key):], u64(xxhash.XXH3_64(blocks)))
	return
}

// The thread starts with the first copy, so a run that makes none has no thread.
@(private = "file")
import_cache_send :: proc(c: ^Import_Cache, job: ^Load_Job) {
	if load_pool_workers(&c.saver) == 0 {
		load_pool_start(&c.saver, 1, c.allocator)
	}
	load_pool_send(&c.saver, job)
}

@(private = "file")
import_cache_log :: proc(c: ^Import_Cache, why: string) {
	if !c.logged {
		system.eprintfln("the host cannot write the Import cache, so the next start converts the textures again: %v", why)
		c.logged = true
	}
}
