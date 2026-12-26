#+build freestanding
package system

LIBRARY_SUFFIX :: ".wasm"

Library :: distinct rawptr

library_open :: proc(path: string) -> (library: Library, problem: string) {
	return nil, "a web build loads no libraries"
}

library_symbol :: proc(library: Library, name: cstring) -> rawptr {
	return nil
}
