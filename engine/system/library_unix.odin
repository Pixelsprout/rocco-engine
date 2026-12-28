#+build linux, darwin
package system

import "core:strings"

when ODIN_OS == .Darwin {
	foreign import libc "system:System"
	RTLD_DEFAULT :: ~uintptr(1) // -2
} else {
	foreign import libc "system:c"
	RTLD_DEFAULT :: uintptr(0)
}

LIBRARY_SUFFIX :: ".dylib" when ODIN_OS == .Darwin else ".so"
RTLD_NOW :: 2

Library :: distinct rawptr

@(private = "file", default_calling_convention = "c")
foreign libc {
	dlopen :: proc(path: cstring, flags: i32) -> rawptr ---
	dlsym :: proc(library: rawptr, name: cstring) -> rawptr ---
}

// problem is in the temp allocator.
library_open :: proc(path: string) -> (library: Library, problem: string) {
	// The link catalogs have no dlerror, so look it up in the running program.
	// The lookup clears the last error, so it comes before dlopen.
	dlerror := (proc "c" () -> cstring)(dlsym(rawptr(RTLD_DEFAULT), "dlerror"))
	handle := dlopen(strings.clone_to_cstring(path, context.temp_allocator), RTLD_NOW)
	if handle != nil {
		return Library(handle), ""
	}
	if dlerror != nil {
		if text := dlerror(); text != nil {
			return nil, strings.clone_from_cstring(text, context.temp_allocator)
		}
	}
	return nil, "the system gives no reason"
}

library_symbol :: proc(library: Library, name: cstring) -> rawptr {
	return dlsym(rawptr(library), name)
}
