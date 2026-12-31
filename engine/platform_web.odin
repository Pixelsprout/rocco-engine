#+build freestanding
package engine

import sg "../sokol-odin/sokol/gfx"
import "core:strings"
import "system"

import "base:runtime"

// scripts/web/rocco_web.c defines these.
foreign import env "env.o"

EXPECTED_BACKEND :: sg.Backend.WGPU
// The web build writes the page's asset file list here, in index.data.
WEB_FILE_LIST :: "asset-files.txt"
// emscripten's unistd.h.
F_OK :: 0

Read_Done :: #type proc "c" (user: rawptr, rgba: [^]u8, width, height: i32, error: cstring)

// The page calls back with a file path, not a pointer, so the callback finds
// the Packs here.
g_web_packs: ^Packs

@(default_calling_convention = "c")
foreign env {
	rocco_web_read_texture :: proc(device, texture: rawptr, width, height: i32, done: Read_Done, user: rawptr) ---
	rocco_web_on_gpu_done :: proc(device: rawptr, done: proc "c" (user: rawptr), user: rawptr) ---
	rocco_web_dispatch_quit :: proc() ---
	rocco_web_dispatch_ready :: proc() ---
	rocco_web_args :: proc(out: [^]u8, size: i32) ---
	rocco_web_fetch :: proc(path: cstring) ---
	rocco_web_copy :: proc(text: cstring) -> i32 ---
	rocco_web_system :: proc() -> Person_System ---
	rocco_web_paste_guard_open :: proc(limit: i32) ---
	rocco_web_paste_guard_close :: proc() ---
	access :: proc(path: cstring, mode: i32) -> i32 ---
	unlink :: proc(path: cstring) -> i32 ---
}

shader_open_file :: proc(path: string) -> (^system.File, system.Error) {
	return system.open(path)
}

platform_command_line :: proc(allocator := context.allocator) -> []string {
	return system.args
}

// WebGPU reads a texture back only through a mapped buffer, which maps
// after the Frame. platform_read_target_later reads it instead.
platform_read_target :: proc(color: sg.Image, size: [2]i32, rgba: []byte) -> (error: string) {
	return "the web host reads the target only after the Frame"
}

// Calls done once the copy of the target maps, from the browser's event loop.
platform_read_target_later :: proc(color: sg.Image, size: [2]i32, done: Read_Done, user: rawptr) -> (error: string) {
	if size.x <= 0 || size.y <= 0 {
		return "no Frame has been drawn yet"
	}
	texture := sg.wgpu_query_image_info(color).tex
	if texture == nil {
		return "the target has no WebGPU texture"
	}
	rocco_web_read_texture(sg.wgpu_device(), texture, size.x, size.y, done, user)
	return ""
}

// The browser copies only soon after the person presses a key or clicks. This
// runs in a frame callback, which is soon enough. False when it refused.
platform_clipboard_put :: proc(text: cstring) -> bool {
	return rocco_web_copy(text) != 0
}

platform_clipboard_owned :: proc() -> bool {
	return false
}

platform_person_system :: proc() -> Person_System {
	return rocco_web_system()
}

// sokol puts a whole paste on the wasm stack before it cuts it, so the page
// stops a paste past the limit first.
platform_clipboard_open :: proc() {
	rocco_web_paste_guard_open(CLIPBOARD_LIMIT)
}

// Counts the Frame that sokol just submitted until the GPU finishes it. The
// browser calls back between Frames, also when the device is lost.
platform_frame_submitted :: proc(gate: ^Page_Gate) {
	page_gate_submitted(gate)
	rocco_web_on_gpu_done(sg.wgpu_device(), proc "c" (user: rawptr) {
		context = runtime.default_context()
		page_gate_finished((^Page_Gate)(user))
	}, gate)
}

// The page can hide its loading screen once the canvas shows the game.
platform_first_frame :: proc() {
	rocco_web_dispatch_ready()
}

// The page decides what the player sees after the run.
platform_run_ended :: proc() {
	rocco_web_paste_guard_close()
	rocco_web_dispatch_quit()
}

// A Load fetches each listed file that the page's file system does not hold.
// Runs before packs_init, which lists the folders.
web_fetcher :: proc(p: ^Packs) -> Pack_Fetcher {
	system.listed_files_read(WEB_FILE_LIST, context.allocator)
	g_web_packs = p
	return {
		ctx = p,
		files = system.listed_files,
		held = proc(ctx: rawptr, path: string) -> bool {
			return access(strings.clone_to_cstring(path, context.temp_allocator), F_OK) == 0
		},
		start = proc(ctx: rawptr, path: string) {
			rocco_web_fetch(strings.clone_to_cstring(path, context.temp_allocator))
		},
		remove = proc(ctx: rawptr, path: string) {
			unlink(strings.clone_to_cstring(path, context.temp_allocator))
		},
	}
}

// scripts/web/rocco_web.c calls this between Frames. file is the absolute
// path, and the working folder is the root.
@(export, link_name = "rocco_web_fetch_done")
web_fetch_done :: proc "c" (file: cstring, ok: i32) {
	context = runtime.default_context()
	context.allocator = {libc_allocator_proc, nil}
	if g_web_packs != nil {
		pack_fetch_arrived(g_web_packs, strings.trim_prefix(string(file), "/"), ok != 0)
	}
}

// The page's paste guard calls this in place of sokol's paste event.
@(export, link_name = "rocco_web_paste_too_large")
web_paste_too_large :: proc "c" () {
	context = g_state.ctx
	if !g_state.bridge.on || bridge_devices_on(&g_state.bridge) {
		input_on_paste_too_large(&g_state.input)
	}
}
