#+build windows
package system

import "core:fmt"
import win32 "core:sys/windows"

LIBRARY_SUFFIX :: ".dll"

Library :: distinct rawptr

// problem is in the temp allocator.
library_open :: proc(path: string) -> (library: Library, problem: string) {
	// The import-lib catalog has only LoadLibraryA, which cannot open a path
	// outside the code page, so get the wide one from the loaded kernel32.
	kernel32 := win32.GetModuleHandleW(win32.L("kernel32.dll"))
	load := (proc "system" (path: win32.LPCWSTR) -> win32.HMODULE)(win32.GetProcAddress(kernel32, "LoadLibraryW"))
	if load == nil {
		return nil, "kernel32.dll has no LoadLibraryW"
	}
	handle := load(win32.utf8_to_wstring(path, context.temp_allocator))
	if handle == nil {
		return nil, fmt.tprintf("LoadLibraryW failed with error %v", win32.GetLastError())
	}
	return Library(handle), ""
}

library_symbol :: proc(library: Library, name: cstring) -> rawptr {
	return win32.GetProcAddress(win32.HMODULE(library), name)
}
