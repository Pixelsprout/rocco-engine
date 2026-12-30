#+build darwin
package engine

import "base:intrinsics"
import "base:runtime"
import NS "core:sys/darwin/Foundation"
import ObjC "core:sys/darwin/ObjectiveC"
import "core:strings"
import sapp "../sokol-odin/sokol/app"

MODAL_RESPONSE_OK :: 1

// The one NSOpenPanel. AppKit calls the blocks on the main thread, so nothing
// here needs a lock. The strings live in the runtime's heap, because a block
// can run after the host freed its memory.
Folder_Panel :: struct {
	// A block of the run loop still has to open the panel.
	wanted:       bool,
	title, start: string,
	// Retained from the open until the person or the host closed it.
	panel:        ^NS.Object,
	cancelled:    bool,
	done:         bool,
	choice:       Folder_Choice,
	// Each lives for the whole run.
	show_block:   ^NS.Block,
	cancel_block: ^NS.Block,
	ended_block:  ^NS.Block,
}

g_folder_panel: Folder_Panel

// NSOpenPanel can run the run loop while it opens. In a Frame, sokol would
// then start a second Frame inside it. So a block opens it between two Frames.
platform_folder_dialog_open :: proc(title, start: string) -> (why: string) {
	p := &g_folder_panel
	if ObjC.objc_lookUpClass("NSOpenPanel") == nil { return "AppKit has no NSOpenPanel" }
	heap := runtime.heap_allocator()
	if p.show_block == nil {
		p.show_block = NS.Block_createGlobal(nil, folder_panel_show, heap)
		p.cancel_block = NS.Block_createGlobal(nil, folder_panel_cancel, heap)
		p.ended_block = NS.Block_createGlobalWithParam(nil, folder_panel_ended, heap)
	}
	p.title, p.start = strings.clone(title, heap), strings.clone(start, heap)
	p.wanted = true
	folder_panel_later(p.show_block)
	return ""
}

platform_folder_dialog_take :: proc() -> (choice: Folder_Choice, done: bool) {
	p := &g_folder_panel
	if !p.done { return }
	choice = {kind = p.choice.kind, text = strings.clone(p.choice.text, context.temp_allocator)}
	folder_panel_forget(p)
	return choice, true
}

platform_folder_dialog_close :: proc() -> (gone: bool) {
	p := &g_folder_panel
	p.wanted = false
	if p.panel != nil && !p.cancelled {
		p.cancelled = true
		folder_panel_later(p.cancel_block)
	}
	window := (^NS.Object)(sapp.macos_get_window())
	if p.panel != nil || (window != nil && intrinsics.objc_send(^NS.Object, window, "attachedSheet") != nil) { return false }
	folder_panel_forget(p)
	return true
}

@(private = "file")
folder_panel_later :: proc(block: ^NS.Block) {
	loop := intrinsics.objc_send(^NS.Object, (^NS.Object)(ObjC.objc_lookUpClass("NSRunLoop")), "mainRunLoop")
	intrinsics.objc_send(nil, loop, "performBlock:", block)
}

@(private = "file")
folder_panel_show :: proc "c" (_: rawptr) {
	context = runtime.default_context()
	p := &g_folder_panel
	if !p.wanted { return }
	p.wanted = false
	NS.scoped_autoreleasepool()
	window := (^NS.Object)(sapp.macos_get_window())
	panel := intrinsics.objc_send(^NS.Object, (^NS.Object)(ObjC.objc_lookUpClass("NSOpenPanel")), "openPanel")
	if window == nil || panel == nil {
		p.choice = {kind = .Not_Available, text = strings.clone("AppKit opened no panel", runtime.heap_allocator())}
		p.done = true
		return
	}
	p.panel = intrinsics.objc_send(^NS.Object, panel, "retain")
	intrinsics.objc_send(nil, panel, "setCanChooseFiles:", NS.BOOL(false))
	intrinsics.objc_send(nil, panel, "setCanChooseDirectories:", NS.BOOL(true))
	intrinsics.objc_send(nil, panel, "setAllowsMultipleSelection:", NS.BOOL(false))
	intrinsics.objc_send(nil, panel, "setCanCreateDirectories:", NS.BOOL(true))
	// Quit in the Dock ends the run, as it does with no dialog.
	intrinsics.objc_send(nil, panel, "setPreventsApplicationTerminationWhenModal:", NS.BOOL(false))
	if p.title != "" {
		// A sheet does not show the title of its panel.
		intrinsics.objc_send(nil, panel, "setMessage:", folder_panel_string(p.title))
	}
	if p.start != "" {
		intrinsics.objc_send(nil, panel, "setDirectoryURL:", folder_panel_url(p.start))
	}
	intrinsics.objc_send(nil, panel, "beginSheetModalForWindow:completionHandler:", window, p.ended_block)
}

@(private = "file")
folder_panel_cancel :: proc "c" (_: rawptr) {
	if g_folder_panel.panel != nil {
		intrinsics.objc_send(nil, g_folder_panel.panel, "cancel:", (^NS.Object)(nil))
	}
}

@(private = "file")
folder_panel_ended :: proc "c" (_: rawptr, response: int) {
	context = runtime.default_context()
	p := &g_folder_panel
	if p.panel == nil { return }
	NS.scoped_autoreleasepool()
	p.choice = {kind = .Cancelled}
	if response == MODAL_RESPONSE_OK {
		p.choice = folder_panel_choice(intrinsics.objc_send(^NS.Object, p.panel, "URL"))
		p.choice.text = strings.clone(p.choice.text, runtime.heap_allocator())
	}
	intrinsics.objc_send(nil, p.panel, "release")
	p.panel = nil
	p.done = true
}

// The text belongs to the autorelease pool.
folder_panel_choice :: proc(url: ^NS.Object) -> Folder_Choice {
	if url == nil { return {kind = .Not_Available, text = "the panel gave no path"} }
	path := intrinsics.objc_send(^NS.String, url, "path")
	// An NSString cannot hold bytes that are not UTF-8.
	if path == nil || path->length() == 0 { return {kind = .Not_Utf8} }
	return folder_choice_of_path(string(intrinsics.objc_send(cstring, path, "UTF8String")))
}

folder_panel_url :: proc(path: string) -> ^NS.Object {
	return intrinsics.objc_send(^NS.Object, (^NS.Object)(ObjC.objc_lookUpClass("NSURL")), "fileURLWithPath:isDirectory:", folder_panel_string(path), NS.BOOL(true))
}

@(private = "file")
folder_panel_forget :: proc(p: ^Folder_Panel) {
	heap := runtime.heap_allocator()
	delete(p.title, heap)
	delete(p.start, heap)
	delete(p.choice.text, heap)
	p.title, p.start, p.choice = "", "", {}
	p.done, p.cancelled = false, false
}

folder_panel_string :: proc(text: string) -> ^NS.String {
	made := NS.String.alloc()->initWithBytes(raw_data(text), NS.UInteger(len(text)), NS.UTF8StringEncoding)
	return intrinsics.objc_send(^NS.String, made, "autorelease")
}
