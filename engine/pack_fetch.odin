package engine

import "core:fmt"
import "core:strings"

// A failed fetch starts once more before its asset fails.
FETCH_TRIES :: 2

Fetch_State :: enum u8 {
	Fetching,
	Arrived,
	Failed,
}

// How a Load reaches the files of a web page. files is the page's asset file
// list. held tells if the page's file system holds a file, start fetches one
// into it, and remove deletes one. A native host leaves it zero: every file
// is on disk.
Pack_Fetcher :: struct {
	ctx:    rawptr,
	files:  []string,
	held:   proc(ctx: rawptr, path: string) -> bool,
	start:  proc(ctx: rawptr, path: string),
	remove: proc(ctx: rawptr, path: string),
}

// One file that an asset needs and the page did not hold. A fetch cannot
// stop, so with no owner it stays until it arrives, and then its file goes.
File_Fetch :: struct {
	path:  string,
	state: Fetch_State,
	tries: int,
	owner: ^Asset_Load,
}

// The page calls this from its event loop, between Frames. The next upload
// pass acts on it.
pack_fetch_arrived :: proc(p: ^Packs, path: string, ok: bool) {
	if f, found := p.uploads.fetches[path]; found && f.state == .Fetching {
		f.state = .Arrived if ok else .Failed
	}
}

// Starts a fetch for each file of the asset that the page does not hold. A
// fetch already in flight for the file is taken over, so a file is fetched
// once.
pack_fetch_want :: proc(p: ^Packs, a: ^Asset_Load) {
	u := &p.uploads
	if u.fetcher.start == nil {
		return
	}
	for path in pack_asset_paths(p, a.kind, a.name, context.temp_allocator) {
		f, found := u.fetches[path]
		if !found {
			if u.fetcher.held(u.fetcher.ctx, path) {
				continue
			}
			f = new(File_Fetch, p.allocator)
			f^ = {path = strings.clone(path, p.allocator), tries = 1}
			u.fetches[f.path] = f
			u.fetcher.start(u.fetcher.ctx, path)
		} else if f.state == .Failed {
			f.tries = 0
		}
		f.owner = a
		append(&a.fetches, f)
	}
}

// Fetching while any file of the asset is on its way. Failed, with a reason,
// once any of them has failed for the last time.
pack_fetch_state :: proc(a: ^Asset_Load) -> (state: Fetch_State, reason: string) {
	state = .Arrived
	for f in a.fetches {
		switch f.state {
		case .Fetching:
			state = .Fetching
		case .Failed:
			if f.tries < FETCH_TRIES {
				state = .Fetching
			} else {
				return .Failed, fmt.tprintf("the page could not fetch %v", f.path)
			}
		case .Arrived:
		}
	}
	return
}

// Starts each failed fetch again once, and removes each file that arrived
// for no owner.
pack_fetch_poll :: proc(p: ^Packs) {
	u := &p.uploads
	done := make([dynamic]^File_Fetch, context.temp_allocator)
	for path, f in u.fetches {
		switch {
		case f.state == .Fetching:
		case f.owner == nil:
			append(&done, f)
		case f.state == .Failed && f.tries < FETCH_TRIES:
			f.tries += 1
			f.state = .Fetching
			u.fetcher.start(u.fetcher.ctx, path)
		}
	}
	for f in done {
		pack_fetch_free(p, f)
	}
}

// Removes the asset's fetched files once its read is done, or once it is
// cancelled. A fetch in flight loses its owner.
pack_fetch_release :: proc(p: ^Packs, a: ^Asset_Load) {
	for f in a.fetches {
		if f.state == .Fetching {
			f.owner = nil
		} else {
			pack_fetch_free(p, f)
		}
	}
	delete(a.fetches)
	a.fetches = nil
}

// True while a live Load waits for a file on its way.
pack_fetch_waiting :: proc(p: ^Packs) -> bool {
	for _, f in p.uploads.fetches {
		if f.owner != nil && f.state == .Fetching {
			return true
		}
	}
	return false
}

// Frees each fetch, at shutdown. The page drops any call that comes after.
pack_fetches_destroy :: proc(p: ^Packs) {
	for _, f in p.uploads.fetches {
		delete(f.path, p.allocator)
		free(f, p.allocator)
	}
	delete(p.uploads.fetches)
}

// The listed files that the asset's read opens.
pack_asset_paths :: proc(p: ^Packs, kind: Asset_Kind, name: string, allocator := context.allocator) -> []string {
	exact: []string
	folder: string
	#partial switch kind {
	case .Scatter: exact={asset_path(kind,scatter_dir(p),name)}
 case .Lod:
 exact = {asset_path(kind, fmt.tprintf("%v/lods", strings.trim_suffix(p.mesh_dir, "/meshes")), name)}
 case .Mesh:
		exact = {asset_path(kind, p.mesh_dir, name)}
	case .Image:
		exact = {asset_path(kind, p.image_dir, name)}
	case .Prefab:
		exact = {asset_path(kind, p.prefab_dir, name)}
	case .Shader:
		exact = {asset_path(kind, p.shader_dir, name)}
	case .Heightfield:
		exact = {asset_path(kind, p.heightfield_dir, name), heightfield_sidecar_path(p.heightfield_dir, name)}
	case .Sound:
		exact = {fmt.tprintf("%v/%v", p.sound_dir, p.sound_files[name])}
	case .Sky:
		folder = asset_path(kind, p.sky_dir, name)
	}
	paths := make([dynamic]string, allocator)
	for file in p.uploads.fetcher.files {
		listed := folder != "" && strings.has_prefix(file, folder)
		for path in exact {
			listed ||= file == path
		}
		if listed {
			append(&paths, file)
		}
	}
	return paths[:]
}

@(private = "file")
pack_fetch_free :: proc(p: ^Packs, f: ^File_Fetch) {
	u := &p.uploads
	if f.state == .Arrived {
		u.fetcher.remove(u.fetcher.ctx, f.path)
	}
	delete_key(&u.fetches, f.path)
	delete(f.path, p.allocator)
	free(f, p.allocator)
}
