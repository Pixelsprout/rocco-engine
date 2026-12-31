package engine

import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "core:time"
import "system"

// The kind of an asset name is the text before its first "/".
MESH_PREFIX :: "mesh/"
PRIMITIVE_PREFIX :: "primitive/"

// One name and id of a Manifest, before it crosses the seam.
Manifest_Line :: struct {
	name: string,
	id:   u32,
}

Asset_Kind :: enum {
	Scatter,
	Mesh,
 Lod,
	Sky,
	Sound,
	Image,
	Shader,
	Prefab,
	Heightfield,
	Chunk,
	Unknown,
}

Held_Asset :: struct {
	kind: Asset_Kind,
	id:   u32,
}

// A Load from its Command until its loaded or its Unload. The Packs own the
// names, because the Command's strings die with the step.
Pending_Load :: struct {
	pack:   string,
	assets: []string,
	wait:   Load_Wait,
	// A loaded Pack loads again after a save. It stays loaded meanwhile.
	reload: bool,
}

// A Load the upload pass finished, for its loaded call. The names live in the
// pass's allocator.
Finished_Load :: struct {
	pack:  string,
	lines: []Manifest_Line,
}

// One Load in progress. listed holds each name with a Manifest line, and
// walked each Prefab whose names are listed.
Pack_Loader :: struct {
	p:        ^Packs,
	pack:     string,
	held:     [dynamic]Held_Asset,
	requests: [dynamic]string,
	lines:    [dynamic]Manifest_Line,
	listed:   map[string]struct {},
	walked:   map[string]struct {},
}

// Where one assets folder keeps each kind. sound_files maps each Sound name
// to its file in sound_dir.
Asset_Folder :: struct {
	mesh_dir:        string,
	sky_dir:         string,
	sound_dir:       string,
	image_dir:       string,
	shader_dir:      string,
	prefab_dir:      string,
	heightfield_dir: string,
	scatter_dir:     string,
	lod_dir:         string,
	sound_files:     map[string]string,
}

// An asset unloads when the refs of its slot reach 0. Each logged set keeps a
// nonsense Command or a bad asset to one log line per run.
// on_disk holds the names of folder, then those that only second holds; it is
// also Config.assets.
Packs :: struct {
	using folder:   Asset_Folder,
	// The folder of Launch.assets. in_second borrows its names from on_disk.
	second:         Asset_Folder,
	in_second:      map[string]struct {},
	scatters: [dynamic]Scatter_Asset,
 scatter_cells: map[u64]f32,
 scatter_upload_bytes: u64,
	meshes:         ^Mesh_Table,
	skies:          ^Sky_Table,
	images:         ^Image_Table,
	audio:          ^Audio,
	shaders: Shader_Table,
	prefabs:        Prefab_Table,
	heightfields:   Heightfield_Table,
	on_disk:        []string,
	loaded:         map[string][]Held_Asset,
	// The names each loaded Pack's Load asked for.
	asked:          map[string][]string,
	// The loading Packs, oldest first. The upload pass finishes them in order.
	pending:        [dynamic]Pending_Load,
	shader_requests: map[string][]string,
	shader_revision: [32]byte,
	shader_revision_set: bool,
	shader_poll_at: time.Tick,
	shader_polled: bool,
	mesh_refs:      []int,
	sky_refs:       []int,
	sound_refs:     []int,
	image_refs:     []int,
	logged_packs:   map[string]struct {},
	logged_loading: map[string]struct {},
	logged_unloads: map[string]struct {},
	logged_assets:  map[string]struct {},
	logged_full:    map[string]struct {},
	logged_stems:   map[string]struct {},
	// Each Prefab cycle, logged once, by prefab_cycle_key.
	logged_cycles:  map[string]struct {},
	uploads:        Pack_Uploads,
	// The Worlds a Load named directly, and the Chunks that loaded Packs
	// hold. world_revision changes whenever a square's residency can change.
	worlds:         [dynamic]World,
	chunks:         [dynamic]Chunk_Slot,
	world_revision: u64,
	// Changes when a save replaces a Prefab and when a Pack loads or unloads,
	// because either can change the id that a name in a Prefab has.
	prefab_revision: u64,
	// A bad Chunk name and a nested World log once by name. An Unload of a
	// World whose Chunk Packs stay logs once by World name, and so does a
	// World whose heightfield gives no Heightfield tiles.
	logged_chunks:  map[string]struct {},
	logged_worlds:  map[string]struct {},
	logged_world_unloads: map[string]struct {},
	logged_tiles:   map[string]struct {},
	allocator:      mem.Allocator,
	perm:           mem.Allocator,
}

// The file that an asset's read opens, in the temp allocator. A sky's is its
// folder of faces, and a heightfield also opens heightfield_sidecar_path.
asset_path :: proc(kind: Asset_Kind, dir, name: string) -> string {
	stem := name[strings.index_byte(name, '/') + 1:]
	#partial switch kind {
	case .Mesh:
			return fmt.tprintf("%v/%v.glb", dir, stem)
	case .Image, .Heightfield:
		return fmt.tprintf("%v/%v.png", dir, stem)
	case .Scatter, .Lod, .Prefab:
		return fmt.tprintf("%v/%v.json", dir, stem)
	case .Shader:
		return fmt.tprintf("%v/%v.shaderpack", dir, stem)
	case .Sky:
		return fmt.tprintf("%v/%v/", dir, stem)
	}
	return ""
}

heightfield_sidecar_path :: proc(dir, name: string) -> string {
	return fmt.tprintf("%v/%v.json", dir, strings.trim_prefix(name, HEIGHTFIELD_PREFIX))
}

sky_face_path :: proc(dir, name, face: string) -> string {
	return fmt.tprintf("%v%v.png", asset_path(.Sky, dir, name), face)
}

// Names the meshes, skies, Sounds, Images, Shaders, Prefabs and heightfields
// under assets_dir. A folder that does not exist has no names.
@(private = "file")
asset_folder_read :: proc(assets_dir: string, logged_stems: ^map[string]struct {}, allocator: mem.Allocator) -> (folder: Asset_Folder, names: []string) {
	mesh_dir := fmt.aprintf("%v/meshes", assets_dir, allocator = allocator)
	sky_dir := fmt.aprintf("%v/sky", assets_dir, allocator = allocator)
	sound_dir := fmt.aprintf("%v/sound", assets_dir, allocator = allocator)
	image_dir := fmt.aprintf("%v/images", assets_dir, allocator = allocator)
	shader_dir := fmt.aprintf("%v/shaders", assets_dir, allocator = allocator)
	shader_names := shader_names_on_disk(shader_dir, allocator)
	defer delete(shader_names, allocator)
	lod_dir := fmt.aprintf("%v/lods", assets_dir, allocator = allocator)
	lod_names := lod_names_on_disk(lod_dir, allocator)
 defer delete(lod_names, allocator)
	scatter_dir := fmt.aprintf("%v/scatters", assets_dir, allocator = allocator)
	scatter_names := lod_names_on_disk(scatter_dir, allocator)
 for &name in scatter_names { old:=name; name=strings.concatenate({"scatter/", strings.trim_prefix(old,"lod/")},allocator); delete(old,allocator) }
 defer delete(scatter_names,allocator)
 mesh_names := mesh_names_on_disk(mesh_dir, allocator)
	defer delete(mesh_names, allocator)
	sky_names := sky_names_on_disk(sky_dir, allocator)
	defer delete(sky_names, allocator)
	sound_files := make(map[string]string, allocator)
	sound_names := sound_names_on_disk(sound_dir, &sound_files, logged_stems, allocator)
	defer delete(sound_names, allocator)
	image_names := image_names_on_disk(image_dir, allocator)
	defer delete(image_names, allocator)
	prefab_dir := fmt.aprintf("%v/prefabs", assets_dir, allocator = allocator)
	prefab_names := prefab_names_on_disk(prefab_dir, allocator)
	defer delete(prefab_names, allocator)
	heightfield_dir := fmt.aprintf("%v/heightfields", assets_dir, allocator = allocator)
	heightfield_names := heightfield_names_on_disk(heightfield_dir, allocator)
	defer delete(heightfield_names, allocator)
	folder = {
		mesh_dir        = mesh_dir,
		sky_dir         = sky_dir,
		sound_dir       = sound_dir,
		image_dir       = image_dir,
		shader_dir      = shader_dir,
		prefab_dir      = prefab_dir,
		heightfield_dir = heightfield_dir,
		scatter_dir     = scatter_dir,
		lod_dir         = lod_dir,
		sound_files     = sound_files,
	}
	names = slice.concatenate([][]string{scatter_names, lod_names, mesh_names, sky_names, sound_names, image_names, shader_names, prefab_names, heightfield_names}, allocator)
	return
}

@(private = "file")
asset_folder_destroy :: proc(folder: Asset_Folder, allocator: mem.Allocator) {
	for dir in ([]string{folder.mesh_dir, folder.sky_dir, folder.sound_dir, folder.image_dir, folder.shader_dir, folder.prefab_dir, folder.heightfield_dir, folder.scatter_dir, folder.lod_dir}) {
		delete(dir, allocator)
	}
	for name, file in folder.sound_files {
		delete(name, allocator)
		delete(file, allocator)
	}
	delete(folder.sound_files)
}

// Reads the names under assets_dir and loads none of them. A Load needs
// packs_attach first. The allocator must free, because packs unload in any
// order.
packs_init :: proc(p: ^Packs, assets_dir: string, allocator: mem.Allocator) {
	logged_stems := make(map[string]struct {}, allocator)
	folder, names := asset_folder_read(assets_dir, &logged_stems, allocator)
	p^ = {
		scatters = make([dynamic]Scatter_Asset,allocator),
 scatter_cells=make(map[u64]f32,allocator),
		folder         = folder,
		in_second      = make(map[string]struct {}, allocator),
		shaders = {allocator = allocator},
		on_disk        = names,
		loaded         = make(map[string][]Held_Asset, allocator),
		asked          = make(map[string][]string, allocator),
		pending        = make([dynamic]Pending_Load, allocator),
		shader_requests = make(map[string][]string, allocator),
		logged_packs   = make(map[string]struct {}, allocator),
		logged_loading = make(map[string]struct {}, allocator),
		logged_unloads = make(map[string]struct {}, allocator),
		logged_assets  = make(map[string]struct {}, allocator),
		logged_full    = make(map[string]struct {}, allocator),
		logged_stems   = logged_stems,
		logged_cycles  = make(map[string]struct {}, allocator),
		uploads        = {budget = UPLOAD_BUDGET},
		worlds         = make([dynamic]World, allocator),
		chunks         = make([dynamic]Chunk_Slot, allocator),
		logged_chunks  = make(map[string]struct {}, allocator),
		logged_worlds  = make(map[string]struct {}, allocator),
		logged_world_unloads = make(map[string]struct {}, allocator),
		logged_tiles   = make(map[string]struct {}, allocator),
		allocator      = allocator,
	}
	prefab_table_init(&p.prefabs, allocator)
	heightfield_table_init(&p.heightfields, allocator)
}

// Adds the folder of Launch.assets. The game's own file keeps a name that
// both folders hold, so a project cannot replace what the Editor draws with.
// Runs once, before any Load.
packs_add_folder :: proc(p: ^Packs, assets_dir: string) {
	names: []string
	p.second, names = asset_folder_read(assets_dir, &p.logged_stems, p.allocator)
	defer delete(names, p.allocator)
	own := make(map[string]struct {}, context.temp_allocator)
	for name in p.on_disk {
		own[name] = {}
	}
	added := make([dynamic]string, 0, len(names), context.temp_allocator)
	for name in names {
		if name in own {
			system.eprintfln("%v also holds %q; the game uses its own file", assets_dir, name)
			delete(name, p.allocator)
			continue
		}
		append(&added, name)
		p.in_second[name] = {}
	}
	old := p.on_disk
	p.on_disk = slice.concatenate([][]string{old, added[:]}, p.allocator)
	delete(old, p.allocator)
}

// The folder that holds name, or the game's own folder for an unknown name.
pack_folder :: proc(p: ^Packs, name: string) -> ^Asset_Folder {
	return &p.second if name in p.in_second else &p.folder
}

pack_dir :: proc(p: ^Packs, kind: Asset_Kind, name: string) -> string {
	return folder_dir(pack_folder(p, name), kind)
}

@(private = "file")
folder_dir :: proc(folder: ^Asset_Folder, kind: Asset_Kind) -> string {
	switch kind {
	case .Scatter:
		return folder.scatter_dir
	case .Lod:
		return folder.lod_dir
	case .Mesh:
		return folder.mesh_dir
	case .Sky:
		return folder.sky_dir
	case .Sound:
		return folder.sound_dir
	case .Image:
		return folder.image_dir
	case .Shader:
		return folder.shader_dir
	case .Prefab:
		return folder.prefab_dir
	case .Heightfield:
		return folder.heightfield_dir
	case .Chunk, .Unknown:
	}
	return ""
}

// Names each folder that can hold an asset of this kind, for a log line.
pack_dirs_text :: proc(p: ^Packs, kind: Asset_Kind) -> string {
	own := folder_dir(&p.folder, kind)
	return own if p.second.mesh_dir == "" else fmt.tprintf("%v or %v", own, folder_dir(&p.second, kind))
}

// Runs after launch, because the tables take their size from the Launch.
// The refs take one slot per table slot from perm.
packs_attach :: proc(p: ^Packs, meshes: ^Mesh_Table, skies: ^Sky_Table, images: ^Image_Table, audio: ^Audio, perm: mem.Allocator) {
	p.meshes = meshes
	p.skies = skies
	p.images = images
	p.audio = audio
	p.mesh_refs = make([]int, len(meshes.meshes), perm)
	p.sky_refs = make([]int, len(skies.skies), perm)
	p.sound_refs = make([]int, len(audio.sounds.sounds), perm)
	p.image_refs = make([]int, len(images.images), perm)
	p.perm = perm
}

// Frees what the packs own. The assets stay in their tables.
packs_destroy :: proc(p: ^Packs) {
	for pack, names in p.shader_requests {
		for name in names { delete(name, p.allocator) }
		delete(names, p.allocator); delete(pack, p.allocator)
	}
	delete(p.shader_requests)
	for pack, names in p.asked {
		pack_names_delete(p, names)
		delete(pack, p.allocator)
	}
	delete(p.asked)
	for &asset in p.scatters { scatter_asset_destroy(p,&asset) }; delete(p.scatters); delete(p.scatter_cells)
	shader_table_destroy(&p.shaders)
	prefab_table_destroy(&p.prefabs)
	heightfield_table_destroy(&p.heightfields)
	for name, ids in p.loaded {
		delete(name, p.allocator)
		delete(ids, p.allocator)
	}
	delete(p.loaded)
	pack_uploads_destroy(p)
	for &load in p.pending {
		pending_load_delete(p, &load)
	}
	delete(p.pending)
	asset_folder_destroy(p.folder, p.allocator)
	asset_folder_destroy(p.second, p.allocator)
	delete(p.in_second)
	for &world in p.worlds {
		world_destroy(p, &world)
	}
	delete(p.worlds)
	for slot in p.chunks {
		delete(slot.name, p.allocator)
	}
	delete(p.chunks)
	for set in ([]^map[string]struct {}{&p.logged_packs, &p.logged_loading, &p.logged_unloads, &p.logged_assets, &p.logged_full, &p.logged_stems, &p.logged_cycles, &p.logged_chunks, &p.logged_worlds, &p.logged_world_unloads, &p.logged_tiles}) {
		for name in set {
			delete(name, p.allocator)
		}
		delete(set^)
	}
	for name in p.on_disk {
		delete(name, p.allocator)
	}
	delete(p.on_disk, p.allocator)
	delete(p.mesh_refs, p.perm)
	delete(p.sky_refs, p.perm)
	delete(p.sound_refs, p.perm)
	delete(p.image_refs, p.perm)
}

// Queues a Load for the upload pass. A Load of a loaded or loading Pack is
// ignored and logged once, and gives ok = false.
pack_request :: proc(p: ^Packs, pack: string, assets: []string) -> (ok: bool) {
	if pack in p.loaded {
		pack_log_repeat(p, &p.logged_packs, pack, "pack %q is already loaded; ignoring the Load")
		return false
	}
	if pack_pending_index(p, pack) >= 0 {
		pack_log_repeat(p, &p.logged_loading, pack, "pack %q is loading; ignoring the Load")
		return false
	}
	append(&p.pending, Pending_Load{pack = strings.clone(pack, p.allocator), assets = pack_names_clone(p, assets)})
	return true
}

pack_any_holds :: proc(p: ^Packs, asset: Held_Asset) -> bool {
	for _, held in p.loaded {
		if slice.contains(held, asset) { return true }
	}
	return false
}

// Queues each loaded Pack that holds the saved Prefab, so its loaded runs
// again. With other names in the Prefab, a Load that already walked it
// starts again.
pack_reload_holders :: proc(p: ^Packs, name: string, id: u32, same_names: bool) {
	if !same_names {
		for &load in p.pending {
			if name in load.wait.seen {
				pack_load_wait_free(p, &load)
			}
		}
	}
	holders := make([dynamic]string, context.temp_allocator)
	for pack, held in p.loaded {
		if slice.contains(held, Held_Asset{.Prefab, id}) && pack_pending_index(p, pack) < 0 {
			append(&holders, pack)
		}
	}
	// A map has no fixed order, and Lockstep needs one.
	slice.sort(holders[:])
	for pack in holders {
		append(&p.pending, Pending_Load{pack = strings.clone(pack, p.allocator), assets = pack_names_clone(p, p.asked[pack]), reload = true})
	}
}

// Loads a loaded Pack again. The old refs go last, so an asset in both
// closures keeps its id.
pack_load_again :: proc(p: ^Packs, pack: string, assets: []string, allocator: mem.Allocator) -> []Manifest_Line {
	name, held, _ := pack_take(p, pack)
	pack_forget_names(p, pack)
	lines, _ := pack_load(p, pack, assets, allocator)
	for asset in held {
		pack_asset_release(p, asset)
	}
	delete(name, p.allocator)
	delete(held, p.allocator)
	return lines
}

// Loads each named asset that is not loaded yet, and every asset a named
// Prefab reaches. The Manifest has one line per name: the Load's names in
// order, then each name reached through Prefabs, depth first, once each. A
// name that did not load has id 0. A pack that is already loaded gives
// ok = false.
pack_load :: proc(p: ^Packs, pack: string, assets: []string, allocator: mem.Allocator) -> (manifest: []Manifest_Line, ok: bool) {
	if pack in p.loaded {
		if pack not_in p.logged_packs {
			p.logged_packs[strings.clone(pack, p.allocator)] = {}
			system.eprintfln("pack %q is already loaded; ignoring the Load", pack)
		}
		return nil, false
	}

	l := Pack_Loader {
		p        = p,
		pack     = pack,
		held     = make([dynamic]Held_Asset, 0, len(assets), p.allocator),
		requests = make([dynamic]string, 0, len(assets), p.allocator),
		lines    = make([dynamic]Manifest_Line, 0, len(assets), allocator),
		listed   = make(map[string]struct {}, context.temp_allocator),
		walked   = make(map[string]struct {}, context.temp_allocator),
	}
	who := fmt.tprintf("pack %q", pack)
	for name in assets {
		asset := pack_loader_add(&l, who, name)
		append(&l.lines, Manifest_Line{name = name, id = asset.id})
		l.listed[name] = {}
	}
	// The walk appends to l.lines, which can move it, so index it each time.
	// A World named here loads no assets: its Chunks do. Each one is a World
	// before the walk, so a Prefab of this Load that places it does not
	// expand it.
	for i in 0 ..< len(assets) {
		line := l.lines[i]
		if pack_kind(line.name) != .Prefab || line.name in l.walked {
			continue
		}
		if asset, live := prefab_lookup(&p.prefabs, line.id); live && asset.chunk_size > 0 {
			l.walked[line.name] = {}
			world_add(p, line.id, asset)
			if whole, has_whole := world_whole_line(p, line.id); has_whole && whole.name not_in l.listed {
				whole.name = strings.clone(whole.name, allocator)
				append(&l.lines, whole)
				l.listed[whole.name] = {}
			}
		}
	}
	for i in 0 ..< len(assets) {
		line := l.lines[i]
		#partial switch pack_kind(line.name) {
		case .Prefab:
			if line.name in l.walked {
				continue
			}
			chain := []string{line.name}
			pack_loader_walk(&l, line.id, chain)
		case .Chunk:
			pack_loader_walk_chunk(&l, line.id)
		}
	}
	for i:=0;i<len(l.held);i+=1 {
  held:=l.held[i]
  if held.kind!=.Lod {continue}
  mesh,valid:=mesh_lookup(p.meshes,held.id)
  if !valid {continue}
  for tier in mesh.lod.tiers {if tier.impostor!=nil && tier.impostor.shader!="" {pack_loader_add(&l,who,tier.impostor.shader)}}
 }
 p.loaded[strings.clone(pack, p.allocator)] = l.held[:]
	if p.shader_requests == nil { p.shader_requests = make(map[string][]string, p.allocator) }
	p.shader_requests[strings.clone(pack, p.allocator)] = l.requests[:]
	if len(l.requests) > 0 { p.shader_revision_set = false }
	if p.asked == nil { p.asked = make(map[string][]string, p.allocator) }
	p.asked[strings.clone(pack, p.allocator)] = pack_names_clone(p, assets)
	p.prefab_revision += 1
	return l.lines[:], true
}

// The World a Manifest line names, if the line names a loaded World.
pack_line_world :: proc(p: ^Packs, line: Manifest_Line) -> (world: ^World, ok: bool) {
	if pack_kind(line.name) != .Prefab {
		return nil, false
	}
	return world_lookup(p, line.id)
}

// The Prefab a Manifest line names, if the line names a loaded Prefab.
pack_line_prefab :: proc(p: ^Packs, line: Manifest_Line) -> (prefab: ^Prefab_Asset, ok: bool) {
	if pack_kind(line.name) != .Prefab {
		return nil, false
	}
	return prefab_lookup(&p.prefabs, line.id)
}

// The heightfield a Manifest line names, if the line names a loaded
// heightfield.
pack_line_heightfield :: proc(p: ^Packs, line: Manifest_Line) -> (field: ^Heightfield, ok: bool) {
	if pack_kind(line.name) != .Heightfield {
		return nil, false
	}
	return heightfield_lookup(&p.heightfields, line.id)
}

// The mesh a Manifest line names, if the line names a loaded mesh.
pack_line_mesh :: proc(p: ^Packs, line: Manifest_Line) -> (mesh: ^Mesh, ok: bool) {
	if pack_kind(line.name) != .Mesh {
		return nil, false
	}
	return mesh_lookup(p.meshes, line.id)
}

// A Sound's length in seconds at pitch 1. Every other kind, and a name that
// did not load, has 0.
pack_line_duration :: proc(p: ^Packs, line: Manifest_Line) -> f32 {
	if pack_kind(line.name) != .Sound {
		return 0
	}
	return sound_duration(&p.audio.sounds, line.id)
}

// The width and height in pixels of an Image or a heightfield's PNG. Every
// other kind, and a name that did not load, has 0 by 0.
pack_line_size :: proc(p: ^Packs, line: Manifest_Line) -> (width, height: u32) {
	if field, is_field := pack_line_heightfield(p, line); is_field {
		return u32(field.columns), u32(field.rows)
	}
	if pack_kind(line.name) != .Image {
		return 0, 0
	}
	image, ok := image_lookup(p.images, line.id)
	if !ok {
		return 0, 0
	}
	return u32(image.width), u32(image.height)
}

// The box around a mesh in its own space, and for an LOD set the box of its
// nearest mesh. Every other kind, and a name that did not load, has none.
pack_line_bounds :: proc(p: ^Packs, line: Manifest_Line) -> Box {
	#partial switch pack_kind(line.name) {
	case .Mesh:
		if mesh, ok := mesh_lookup(p.meshes, line.id); ok {
			return mesh.box
		}
	case .Lod:
		set := mesh_lookup(p.meshes, line.id) or_break
		if mesh, _ := lod_pick(p.meshes, set.lod.tiers, 0); mesh != nil {
			return mesh.box
		}
	}
	return {}
}

// Unloads each asset no other loaded pack holds. An Unload of a loading
// pack cancels its Load, so loaded never fires for it. An unknown pack gives
// ok = false.
pack_unload :: proc(p: ^Packs, pack: string) -> (ok: bool) {
	if i := pack_pending_index(p, pack); i >= 0 {
		reload := p.pending[i].reload
		pack_load_wait_free(p, &p.pending[i])
		pending_load_delete(p, &p.pending[i])
		ordered_remove(&p.pending, i)
		if !reload { return true }
	}
	name, held, found := pack_take(p, pack)
	if !found {
		if pack not_in p.logged_unloads {
			p.logged_unloads[strings.clone(pack, p.allocator)] = {}
			system.eprintfln("pack %q is not loaded; ignoring the Unload", pack)
		}
		return false
	}
	for asset in held {
		pack_asset_release(p, asset)
	}
	pack_forget_names(p, pack)
	delete(name, p.allocator)
	delete(held, p.allocator)
	p.prefab_revision += 1
	return true
}

// Drops the Shader and Load names of a Pack that leaves loaded.
@(private = "file")
pack_forget_names :: proc(p: ^Packs, pack: string) {
	if pack in p.shader_requests {
		request_pack, names := delete_key(&p.shader_requests, pack)
		if len(names) > 0 { p.shader_revision_set = false }
		pack_names_delete(p, names)
		delete(request_pack, p.allocator)
	}
	if pack in p.asked {
		asked_pack, names := delete_key(&p.asked, pack)
		pack_names_delete(p, names)
		delete(asked_pack, p.allocator)
	}
}

@(private = "file")
pack_names_clone :: proc(p: ^Packs, names: []string) -> []string {
	out := make([]string, len(names), p.allocator)
	for name, i in names {
		out[i] = strings.clone(name, p.allocator)
	}
	return out
}

@(private = "file")
pack_names_delete :: proc(p: ^Packs, names: []string) {
	for name in names { delete(name, p.allocator) }
	delete(names, p.allocator)
}

// Drops one ref, and unloads the asset when no Pack holds it.
pack_asset_release :: proc(p: ^Packs, asset: Held_Asset) {
	refs := pack_refs(p, asset)
	refs^ -= 1
	if refs^ > 0 {
		return
	}
	switch asset.kind {
 case .Scatter: scatter_asset_destroy(p,&p.scatters[asset.id-1])
	case .Mesh, .Lod:
		mesh_table_remove(p.meshes, mesh_slot(asset.id))
	case .Sky:
		sky_table_remove(p.skies, sky_slot(asset.id))
	case .Sound:
		audio_sound_remove(p.audio, sound_slot(asset.id))
	case .Image:
		image_table_remove(p.images, image_slot(asset.id))
	case .Shader:
		shader_table_remove(&p.shaders, mesh_slot(asset.id))
	case .Prefab:
		world_drop(p, asset.id)
		prefab_table_remove(&p.prefabs, prefab_slot(asset.id))
	case .Heightfield:
		heightfield_table_remove(&p.heightfields, heightfield_slot(asset.id))
	case .Chunk:
		chunk_remove(p, asset.id)
	case .Unknown:
	}
}

// Resolves one name and holds its asset once for the pack.
@(private = "file")
pack_loader_add :: proc(l: ^Pack_Loader, who, name: string) -> Held_Asset {
	if pack_kind(name) == .Shader && !slice.contains(l.requests[:], name) { append(&l.requests, strings.clone(name, l.p.allocator)) }
	asset := pack_asset_id(l.p, who, name)
	if pack_refcounted(asset) && !slice.contains(l.held[:], asset) {
		append(&l.held, asset)
		refs := pack_refs(l.p, asset)
		refs^ += 1
		if asset.kind == .Chunk && refs^ == 1 {
			l.p.world_revision += 1
		}
	}
 if asset.kind==.Scatter && asset.id!=0 {
  for point in l.p.scatters[asset.id-1].data.points { pack_loader_add(l,who,point.mesh) }
 }
	return asset
}

// Lists each name the Prefab reaches, depth first. chain holds the Prefabs
// from the Load's name down to this one, so a name on it is a cycle.
@(private = "file")
pack_loader_walk :: proc(l: ^Pack_Loader, id: u32, chain: []string) {
	prefab := chain[len(chain) - 1]
	l.walked[prefab] = {}
	asset, loaded := prefab_lookup(&l.p.prefabs, id)
	if !loaded {
		return
	}
	who := fmt.tprintf("Prefab %q in pack %q", prefab, l.pack)
	if asset.chunk_size > 0 && len(chain) > 1 && prefab not_in l.p.logged_worlds {
		l.p.logged_worlds[strings.clone(prefab, l.p.allocator)] = {}
		system.eprintfln("Prefab %q places the World %q, which expands as a plain Prefab", chain[len(chain) - 2], prefab)
	}
	for name in prefab_asset_names(asset^, context.temp_allocator) {
		pack_loader_visit(l, who, name, chain)
	}
}

// Lists the names of a Chunk's square and walks each Prefab among them. A
// Chunk of a World that is not loaded lists nothing.
@(private = "file")
pack_loader_walk_chunk :: proc(l: ^Pack_Loader, id: u32) {
	world, square, ok := world_chunk_square(l.p, id)
	if !ok {
		return
	}
	who := fmt.tprintf("Chunk %q in pack %q", square.chunk, l.pack)
	chain := []string{fmt.tprintf("%v%v", PREFAB_PREFIX, world.name)}
	for name in square.names {
		pack_loader_visit(l, who, name, chain)
	}
}

// Lists one name that the last Prefab of chain names, and walks it if it is
// a Prefab.
@(private = "file")
pack_loader_visit :: proc(l: ^Pack_Loader, who, name: string, chain: []string) {
	if name not_in l.listed {
		found := pack_loader_add(l, who, name)
		line := Manifest_Line{name = strings.clone(name, l.lines.allocator), id = found.id}
		append(&l.lines, line)
		l.listed[line.name] = {}
	}
	if pack_kind(name) != .Prefab {
		return
	}
	if slice.contains(chain, name) {
		if key := prefab_cycle_key(chain, name, context.temp_allocator); key not_in l.p.logged_cycles {
			l.p.logged_cycles[strings.clone(key, l.p.allocator)] = {}
			system.eprintfln("%v places %q, which places it again; it expands only to the first repeat", who, name)
		}
		return
	}
	if name in l.walked {
		return
	}
	next, _ := prefab_table_find(&l.p.prefabs, name)
	pack_loader_walk(l, next, slice.concatenate([][]string{chain, {name}}, context.temp_allocator))
}

@(private = "file")
pack_pending_index :: proc(p: ^Packs, pack: string) -> int {
	for load, i in p.pending {
		if load.pack == pack {
			return i
		}
	}
	return -1
}

pending_load_delete :: proc(p: ^Packs, load: ^Pending_Load) {
	for name in load.assets {
		delete(name, p.allocator)
	}
	delete(load.assets, p.allocator)
	delete(load.pack, p.allocator)
}

@(private = "file")
pack_log_repeat :: proc(p: ^Packs, logged: ^map[string]struct {}, pack: string, format: string) {
	if pack in logged {
		return
	}
	logged[strings.clone(pack, p.allocator)] = {}
	system.eprintfln(format, pack)
}

@(private = "file")
pack_take :: proc(p: ^Packs, pack: string) -> (name: string, held: []Held_Asset, found: bool) {
	if pack not_in p.loaded {
		return
	}
	name, held = delete_key(&p.loaded, pack)
	return name, held, true
}

// Id 0 is the fallback mesh, no sky, no Sound or no Image, and a primitive
// never unloads.
pack_refcounted :: proc(asset: Held_Asset) -> bool {
	switch asset.kind {
	case .Mesh, .Lod:
		return mesh_slot(asset.id) >= len(Primitive)
	case .Scatter, .Sky, .Sound, .Image, .Shader, .Prefab, .Heightfield, .Chunk:
		return asset.id != 0
	case .Unknown:
		return false
	}
	unreachable()
}

pack_refs :: proc(p: ^Packs, asset: Held_Asset) -> ^int {
	switch asset.kind {
 case .Scatter: return &p.scatters[asset.id-1].refs
	case .Mesh, .Lod:
		return &p.mesh_refs[mesh_slot(asset.id)]
	case .Sky:
		return &p.sky_refs[sky_slot(asset.id)]
	case .Sound:
		return &p.sound_refs[sound_slot(asset.id)]
	case .Image:
		return &p.image_refs[image_slot(asset.id)]
	case .Shader:
		return &p.shaders.refs[mesh_slot(asset.id)]
	case .Prefab:
		return &p.prefabs.refs[prefab_slot(asset.id)]
	case .Heightfield:
		return &p.heightfields.refs[heightfield_slot(asset.id)]
	case .Chunk:
		return &p.chunks[asset.id - 1].refs
	case .Unknown:
	}
	unreachable()
}

// A primitive or an asset another pack loaded keeps its id. A name that
// failed once is not read again, but a full table can empty, so a name that
// found it full tries again.
// who names the asker in a log line, such as `pack "room"`.
@(private)
pack_asset_id :: proc(p: ^Packs, who, name: string) -> Held_Asset {
	kind := pack_kind(name)
	if kind == .Unknown {
		if name not_in p.logged_assets {
			pack_log_asset(p, name, fmt.tprintf("%v names %q, which has no known kind prefix", who, name))
		}
		return {kind, 0}
	}
	if kind == .Chunk {
		return chunk_asset_id(p, who, name)
	}
	found_id: u32
	found: bool
	dir := pack_dir(p, kind, name)
	full: bool
	full_reason: string
	switch kind {
 case .Scatter: found_id,found=scatter_find(p,name)
	case .Unknown, .Chunk:
		unreachable()
	case .Mesh, .Lod:
		found_id, found = mesh_table_find(p.meshes, name)
		full = mesh_table_full(p.meshes)
	case .Sky:
		found_id, found = sky_table_find(p.skies, name)
		full = sky_table_full(p.skies)
	case .Sound:
		found_id, found = sound_table_find(&p.audio.sounds, name)
		full = sound_table_full(&p.audio.sounds)
	case .Image:
		found_id, found = image_table_find(p.images, name)
		full = image_table_full(p.images)
	case .Shader:
		found_id, found = shader_table_find(&p.shaders, name)
		full = shader_table_full(&p.shaders)
	case .Prefab:
		found_id, found = prefab_table_find(&p.prefabs, name)
		full = prefab_table_full(&p.prefabs)
	case .Heightfield:
		found_id, found = heightfield_table_find(&p.heightfields, name)
		full = heightfield_table_full(&p.heightfields)
	}
	if found {
		return {kind, found_id}
	}
	if name in p.logged_assets {
		return {kind, 0}
	}
	if !slice.contains(p.on_disk, name) {
		pack_log_asset(p, name, fmt.tprintf("%v names %q, which is not in %v", who, name, pack_dirs_text(p, kind)))
		return {kind, 0}
	}
	if name in p.uploads.failed {
		failed_name, failed_reason := delete_key(&p.uploads.failed, name)
		pack_log_asset(p, name, fmt.tprintf("%v names %q, which did not load: %v", who, name, failed_reason))
		delete(failed_name, p.allocator)
		delete(failed_reason, p.allocator)
		return {kind, 0}
	}
	// A finished Load reads only what its jobs loaded. A name they did not
	// load found its table full.
	if full || (p.uploads.prepared && kind != .Sound) {
		if name not_in p.logged_full {
			p.logged_full[strings.clone(name, p.allocator)] = {}
			switch kind {
			case .Mesh, .Lod:
				full_reason = mesh_table_full_reason(p.meshes)
			case .Sky:
				full_reason = sky_table_full_reason(p.skies)
			case .Sound:
				full_reason = sound_table_full_reason(&p.audio.sounds)
			case .Image:
				full_reason = image_table_full_reason(p.images)
			case .Shader:
				full_reason = "the Shader asset table is full"
			case .Scatter: full_reason="the Scatter table is full"
			case .Prefab:
				full_reason = fmt.tprintf("the Prefab table is full at %v Prefabs", SLOT_LIMIT - 1)
			case .Heightfield:
				full_reason = heightfield_table_full_reason()
			case .Unknown, .Chunk:
				unreachable()
			}
			system.eprintfln("%v names %q, but %v; its id is 0", who, name, full_reason)
		}
		return {kind, 0}
	}
	id: u32
	reason: string
	ok: bool
	switch kind {
 case .Scatter:
  bytes,err:=system.read_entire_file(asset_path(kind,dir,name),context.temp_allocator)
  if err==nil { data:Scatter_Data; data,reason=scatter_parse(bytes,context.temp_allocator); if reason=="" { id=scatter_add(p,name,data); ok=true } } else { reason=system.error_string(err) }
	case .Mesh, .Lod:
		if kind == .Lod {
 bytes, err := system.read_entire_file(asset_path(.Lod, dir, name), context.temp_allocator)
 if err == nil { set: Lod_Set; set, reason = lod_parse(bytes, context.temp_allocator); if reason == "" { lod_validate_names(p, set); id, ok = lod_table_add(p.meshes, name, set) } } else { reason = system.error_string(err) }
 } else { id, reason, ok = mesh_load_file(p.meshes, dir, name) }
	case .Sky:
		id, reason, ok = sky_load_dir(p.skies, dir, name)
	case .Sound:
		id, reason, ok = sound_load_file(&p.audio.sounds, dir, name, pack_folder(p, name).sound_files[name])
	case .Image:
		id, reason, ok = image_load_file(p.images, dir, name)
	case .Shader:
		id, reason, ok = shader_load_file(&p.shaders, dir, name)
	case .Prefab:
		id, reason, ok = prefab_load_file(&p.prefabs, dir, name)
	case .Heightfield:
		id, reason, ok = heightfield_load_file(&p.heightfields, dir, name)
	case .Unknown, .Chunk:
		unreachable()
	}
	if !ok {
		pack_log_asset(p, name, fmt.tprintf("%v names %q, which did not load: %v", who, name, reason))
		return {kind, 0}
	}
	return {kind, id}
}

// Recognises the known kind prefixes. A name with none of them is Unknown.
pack_kind :: proc(name: string) -> Asset_Kind {
	switch {
	case strings.has_prefix(name, SCATTER_PREFIX): return .Scatter
	case strings.has_prefix(name, LOD_PREFIX):
 return .Lod
 case strings.has_prefix(name, SHADER_PREFIX):
		return .Shader
	case strings.has_prefix(name, SKY_PREFIX):
		return .Sky
	case strings.has_prefix(name, SOUND_PREFIX):
		return .Sound
	case strings.has_prefix(name, IMAGE_PREFIX):
		return .Image
	case strings.has_prefix(name, MESH_PREFIX), strings.has_prefix(name, PRIMITIVE_PREFIX):
		return .Mesh
	case strings.has_prefix(name, PREFAB_PREFIX):
		return .Prefab
	case strings.has_prefix(name, HEIGHTFIELD_PREFIX):
		return .Heightfield
	case strings.has_prefix(name, CHUNK_PREFIX):
		return .Chunk
	}
	return .Unknown
}

pack_log_asset :: proc(p: ^Packs, name, message: string) {
	p.logged_assets[strings.clone(name, p.allocator)] = {}
	system.eprintfln("%v; its id is 0", message)
}

// Asset references resolve only through the named live Pack.
pack_asset_lookup :: proc(p: ^Packs, pack, name: string) -> (Held_Asset, bool) {
 held, loaded := p.loaded[pack]
 if !loaded { return {}, false }
 kind := pack_kind(name)
 id: u32
 found: bool
 switch kind {
 case .Scatter: id,found=scatter_find(p,name)
 case .Mesh, .Lod: id, found = mesh_table_find(p.meshes, name)
 case .Sky: id, found = sky_table_find(p.skies, name)
 case .Image: id, found = image_table_find(p.images, name)
 case .Sound: id, found = sound_table_find(&p.audio.sounds, name)
 case .Shader: id, found = shader_table_find(&p.shaders, name)
 case .Prefab: id, found = prefab_table_find(&p.prefabs, name)
 case .Heightfield: id, found = heightfield_table_find(&p.heightfields, name)
 case .Chunk: id, found = chunk_find(p, name)
 case .Unknown: return {}, false
 }
 asset := Held_Asset{kind, id}
 return asset, found && slice.contains(held, asset)
}
