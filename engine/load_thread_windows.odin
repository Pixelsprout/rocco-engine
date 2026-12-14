#+build windows
package engine

import win32 "core:sys/windows"

// The host links -no-thread-local, so core:os's thread-local temp arena is one
// global. core:thread frees it in each thread that ends, and two workers that
// end together free its blocks twice. A plain Win32 thread frees nothing.
Load_Thread :: win32.HANDLE

load_thread_start :: proc(pool: ^Load_Pool) -> Load_Thread {
	handle := win32.CreateThread(nil, 0, load_thread_main, pool, 0, nil)
	if handle == nil {
		panic("CreateThread failed for a Load worker")
	}
	return handle
}

load_thread_join :: proc(t: Load_Thread) {
	win32.WaitForSingleObject(t, win32.INFINITE)
	win32.CloseHandle(t)
}

@(private = "file")
load_thread_main :: proc "system" (data: rawptr) -> win32.DWORD {
	context = load_pool_context()
	load_pool_work((^Load_Pool)(data))
	return 0
}
