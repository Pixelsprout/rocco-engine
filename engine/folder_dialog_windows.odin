#+build windows
package engine

import "core:fmt"
import win32 "core:sys/windows"
import sapp "../sokol-odin/sokol/app"

foreign import kernel32 "system:Kernel32.lib"

DIALOG_CANCELLED :: win32.HRESULT(-2147023673) // HRESULT_FROM_WIN32(ERROR_CANCELLED)

// From the DLLs at run time, because the import-lib catalog
// (scripts/windows-import-libs) has no ole32.dll.
Dialog_Api :: struct {
	init:        proc "system" (reserved: rawptr, flags: u32) -> win32.HRESULT,
	uninit:      proc "system" (),
	create:      proc "system" (class: ^win32.GUID, outer: rawptr, scope: u32, iid: ^win32.GUID, out: ^rawptr) -> win32.HRESULT,
	free:        proc "system" (memory: rawptr),
	item:        proc "system" (path: win32.wstring, bind: rawptr, iid: ^win32.GUID, out: ^rawptr) -> win32.HRESULT,
}

@(private = "file", default_calling_convention = "system")
foreign kernel32 {
	LoadLibraryA :: proc(name: cstring) -> win32.HMODULE ---
}

platform_dialog_window :: proc() -> uintptr {
	return uintptr(sapp.win32_get_hwnd())
}

// Show disables the game window and pumps the messages of this thread. The
// main thread pumps those of the game window, so its Frames go on.
platform_dialog_run :: proc(job: ^Dialog_Job) -> Folder_Choice {
	APARTMENT_THREADED_NO_DDE :: 0x2 | 0x4
	INPROC_SERVER :: 0x1
	api, loaded := dialog_api()
	if !loaded { return {kind = .Not_Available, text = "ole32.dll or shell32.dll lacks a call"} }
	if hr := api.init(nil, APARTMENT_THREADED_NO_DDE); hr < 0 { return dialog_failure("CoInitializeEx", hr) }
	defer api.uninit()

	dialog: ^win32.IFileOpenDialog
	if hr := api.create(win32.CLSID_FileOpenDialog, nil, INPROC_SERVER, win32.IID_IFileOpenDialog, (^rawptr)(&dialog)); hr < 0 {
		return dialog_failure("CoCreateInstance", hr)
	}
	defer dialog->Release()
	options: win32.FILEOPENDIALOGOPTIONS
	if hr := dialog->GetOptions(&options); hr < 0 { return dialog_failure("GetOptions", hr) }
	options |= win32.FOS_PICKFOLDERS | win32.FOS_FORCEFILESYSTEM | win32.FOS_PATHMUSTEXIST | win32.FOS_NOCHANGEDIR
	if hr := dialog->SetOptions(options); hr < 0 { return dialog_failure("SetOptions", hr) }
	if job.title != "" { dialog->SetTitle(win32.utf8_to_wstring(job.title)) }
	if job.start != "" {
		// The shell refuses a path with forward slashes.
		start := make([]u8, len(job.start), context.temp_allocator)
		for i in 0 ..< len(start) { start[i] = '\\' if job.start[i] == '/' else job.start[i] }
		folder: ^win32.IShellItem
		// A folder that is gone leaves the choice of the first one to Windows.
		if api.item(win32.utf8_to_wstring(string(start)), nil, win32.IID_IShellItem, (^rawptr)(&folder)) >= 0 {
			dialog->SetFolder(folder)
			folder->Release()
		}
	}

	if hr := dialog->Show(win32.HWND(job.window)); hr == DIALOG_CANCELLED {
		return {kind = .Cancelled}
	} else if hr < 0 {
		return dialog_failure("Show", hr)
	}
	item: ^win32.IShellItem
	if hr := dialog->GetResult(&item); hr < 0 { return dialog_failure("GetResult", hr) }
	defer item->Release()
	wide: win32.LPWSTR
	if hr := item->GetDisplayName(.FILESYSPATH, &wide); hr < 0 { return dialog_failure("GetDisplayName", hr) }
	defer api.free(rawptr(wide))
	return folder_choice_of_wide(([^]u16)(wide))
}

@(private = "file")
dialog_api :: proc() -> (api: Dialog_Api, ok: bool) {
	ole, shell := LoadLibraryA("ole32.dll"), LoadLibraryA("shell32.dll")
	if ole == nil || shell == nil { return }
	api.init = auto_cast win32.GetProcAddress(ole, "CoInitializeEx")
	api.uninit = auto_cast win32.GetProcAddress(ole, "CoUninitialize")
	api.create = auto_cast win32.GetProcAddress(ole, "CoCreateInstance")
	api.free = auto_cast win32.GetProcAddress(ole, "CoTaskMemFree")
	api.item = auto_cast win32.GetProcAddress(shell, "SHCreateItemFromParsingName")
	return api, api.init != nil && api.uninit != nil && api.create != nil && api.free != nil && api.item != nil
}

@(private = "file")
dialog_failure :: proc(call: string, hr: win32.HRESULT) -> Folder_Choice {
	return {kind = .Not_Available, text = fmt.tprintf("%v failed with 0x%8x", call, u32(hr))}
}
