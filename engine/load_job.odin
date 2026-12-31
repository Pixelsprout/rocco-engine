package engine

import "arenas"
import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "core:time"
import "system"

LOAD_JOB_BAD_PNG :: "the PNG does not decode"

// A read job reads and parses one asset. A decode job decodes the PNGs of
// one texture key: one PNG, or a sky's six.
Load_Job_Kind :: enum u8 {
	Read,
	Decode_Texture,
	Decode_Image,
	Decode_Sky,
 Bake_Source,
	// The saver of the Import cache runs these two.
	Save_Import,
	Prune_Imports,
}

// A Pack Image's two copies from one decode: pixels is bled sRGB, linear is
// the decode as it is.
Decoded_Image :: struct {
	width, height: int,
	pixels, linear: []byte,
}

// A Pack Image's key and size, known from its PNG before the decode.
Image_Read :: struct {
	key:           Texture_Key,
	width, height: int,
	sized:         bool,
	png:           []byte,
}

// The bytes of a Prefab or Shader file. The main thread parses them.
File_Read :: distinct []byte

Load_Output :: union {
 Scatter_Data,
 Lod_Set,
	Mesh_Data,
	Image_Read,
	Sky_Read,
	Heightfield,
	File_Read,
	Texture,
	Decoded_Image,
	Sky_Decoded,
}

// A job reads and writes only its own memory: the input the main thread
// copied into its arena, and the output it builds there. The files that it
// reads or writes are assets and copies in the Import cache. It never logs, never
// calls Roc and touches no table, so a worker thread can run it. The main
// thread owns owner and done, and frees the arena with the job. A job with
// no owner was cancelled while out on a worker. next links the pool's queues,
// under their mutexes.
Load_Job :: struct {
	arena:   arenas.Arena,
	kind:    Load_Job_Kind,
	asset:   Asset_Kind,
	dir:     string,
	name:    string,
	// A decode job's PNGs and the texture it builds.
	pngs:    [][]byte,
	texture: Texture,
	// The GPU takes a BC7 texture.
	gpu_bc7: bool,
	// Where the Import cache keeps the converted texture.
	copy:    Import_Copy,
	// The output came from the copy.
	imported: bool,
	import_limit: i64,
	output:  Load_Output,
	// Empty when the job succeeded. A mesh with notes still loads.
	reason:  string,
	notes:   Glb_Notes,
	start:   time.Tick,
	end:     time.Tick,
	bytes:   int,
	owner:   Load_Job_Owner,
	done:    bool,
	next:    ^Load_Job,
}

Load_Job_Owner :: union {
	^Asset_Load,
	^Texture_Wait,
}

// The strings and the PNGs go into the job's arena. allocator holds the job
// itself and must not be a frame allocator, because the arena takes its
// blocks from it on the web.
load_job_new :: proc(kind: Load_Job_Kind, asset: Asset_Kind, dir, name: string, pngs: [][]byte, allocator: mem.Allocator) -> ^Load_Job {
	job := new(Load_Job, allocator)
	job.kind = kind
	job.asset = asset
	arena := arenas.allocator(&job.arena)
	job.dir = strings.clone(dir, arena)
	job.name = strings.clone(name, arena)
	job.pngs = make([][]byte, len(pngs), arena)
	for png, i in pngs {
		job.pngs[i] = slice.clone(png, arena)
	}
	return job
}

load_job_free :: proc(job: ^Load_Job, allocator: mem.Allocator) {
	if job == nil { return }
	arenas.destroy(&job.arena)
	free(job, allocator)
}

// Runs the job whole. The output, the reason and the notes live in the job's
// arena.
load_job_run :: proc(job: ^Load_Job) {
	job.start = time.tick_now()
	scratch: arenas.Arena
	defer arenas.destroy(&scratch)
	arena := arenas.allocator(&job.arena)
	context.allocator = arena
	context.temp_allocator = arenas.allocator(&scratch)
	reason: string
	switch job.kind {
	case .Read:
		job.output, job.notes, reason = load_job_read(job.asset, job.dir, job.name, arena)
 case .Bake_Source:
  if strings.has_prefix(job.name,PRIMITIVE_PREFIX) {
   for primitive in Primitive { if PRIMITIVE_NAMES[primitive]==job.name {job.output=primitive_build(primitive,arena);break} }
  } else {
   bytes,err:=system.read_entire_file(asset_path(.Mesh,job.dir,job.name),arena)
   if err!=nil {reason=system.error_string(err);break}
   data,_,error:=glb_parse(bytes,arena)
   if error!=.None {reason=GLB_ERROR_REASONS[error];break}
   if len(data.influences)>0 {reason="an impostor source cannot be skinned";break}
   job.output=data
  }
	case .Save_Import:
		reason = import_copy_write(job.copy, job.output.(Texture))
	case .Prune_Imports:
		import_cache_prune(job.dir, job.import_limit)
	case .Decode_Texture:
		if job.copy.path != "" {
			if tex, found := import_copy_read(job.copy, job.pngs[0], job.texture, arena); found {
				job.output, job.imported = tex, true
				break
			}
		}
		width, height, rgba, ok := png_decode(job.pngs[0])
		if !ok {
			reason = LOAD_JOB_BAD_PNG
			break
		}
		converts := texture_converts(width, height, job.texture.sampler, job.gpu_bc7)
		// The RGBA8 levels of a converted texture go with the scratch.
		tex := texture_build(width, height, rgba, job.texture.sampler, job.texture.srgb, context.temp_allocator if converts else arena, job.texture.alpha_cutoff, borrow = converts)
		if converts {
			tex = texture_to_bc7(tex, arena)
		}
		tex.key = job.texture.key
		job.output = tex
	case .Decode_Image:
		width, height, rgba, ok := png_decode(job.pngs[0])
		if !ok {
			reason = fmt.tprintf("%v is not a PNG it can read", asset_path(.Image, job.dir, job.name))
			break
		}
		linear := slice.clone(rgba, arena)
		image_bleed(width, height, rgba)
		job.output = Decoded_Image{width = width, height = height, pixels = slice.clone(rgba, arena), linear = linear}
	case .Decode_Sky:
		files: [len(SKY_FACES)][]byte
		copy(files[:], job.pngs)
		decoded, sky_reason, ok := sky_decode(job.dir, job.name, files, arena, lighting = true)
		if !ok {
			reason = sky_reason
			break
		}
		job.output = decoded
	}
	job.reason = strings.clone(reason, arena)
	job.bytes = int(job.arena.total_used)
	job.end = time.tick_now()
}

// The reasons match the ones the synchronous loaders give.
@(private = "file")
load_job_read :: proc(kind: Asset_Kind, dir, name: string, allocator: mem.Allocator) -> (output: Load_Output, notes: Glb_Notes, reason: string) {
	ok: bool
	#partial switch kind {
	case .Mesh:
		path := asset_path(kind, dir, name)
		// The textures keep slices of the file, so it stays in the arena.
		bytes, read_err := system.read_entire_file(path, allocator)
		if read_err != nil {
			return nil, {}, system.error_string(read_err)
		}
		data, glb_notes, glb_err := glb_parse(bytes, allocator, decode = false)
		if glb_err != .None {
			return nil, {}, GLB_ERROR_REASONS[glb_err]
		}
		return data, glb_notes, ""
	case .Image:
		path := asset_path(kind, dir, name)
		bytes, read_err := system.read_entire_file(path, allocator)
		if read_err != nil {
			return nil, {}, fmt.tprintf("%v: %v", path, system.error_string(read_err))
		}
		read := Image_Read{key = texture_key(bytes, .Srgb_And_Linear, mipmaps = false), png = bytes}
		read.width, read.height, read.sized = png_size(bytes)
		return read, {}, ""
	case .Sky:
		read: Sky_Read
		read, reason, ok = sky_files_read(dir, name, allocator)
		if !ok { return nil, {}, reason }
		return read, {}, ""
	case .Heightfield:
		field: Heightfield
		field, reason, ok = heightfield_read(dir, name, allocator)
		if !ok { return nil, {}, reason }
		return field, {}, ""
	case .Scatter:
 bytes,err:=system.read_entire_file(asset_path(kind,dir,name),allocator)
 if err!=nil { return nil,{},system.error_string(err) }; data,why:=scatter_parse(bytes,allocator); return data,{},why
 case .Lod:
 bytes, err := system.read_entire_file(asset_path(kind, dir, name), allocator)
 if err != nil { return nil, {}, system.error_string(err) }
 set, why := lod_parse(bytes, allocator)
 if why != "" { return set, {}, why }
 return set, {}, ""
 case .Prefab:
		path := asset_path(kind, dir, name)
		bytes, read_err := system.read_entire_file(path, allocator)
		if read_err != nil {
			return nil, {}, fmt.tprintf("%v: %v", path, system.error_string(read_err))
		}
		return File_Read(bytes), {}, ""
	case .Shader:
		bytes: []byte
		bytes, reason, ok = shader_read_asset(dir, name, allocator)
		if !ok { return nil, {}, reason }
		return File_Read(bytes), {}, ""
	}
	return nil, {}, fmt.tprintf("a Load job cannot read %v", name)
}
