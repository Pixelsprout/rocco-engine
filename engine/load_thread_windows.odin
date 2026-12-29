#+build windows
package engine

import win32 "core:sys/windows"

// The host links -no-thread-local, so core:os's thread-local temp arena is one
// global. core:thread frees it in each thread that ends, and two workers that
// end together free its blocks twice. A plain Win32 thread frees nothing.
Load_Thread :: win32.HANDLE

load_thread_start :: proc(data: ^$T, $work: proc(data: ^T)) -> Load_Thread {
	thread_main :: proc "system" (data: rawptr) -> win32.DWORD {
		context = load_pool_context()
		work((^T)(data))
		return 0
	}
	handle := win32.CreateThread(nil, 0, thread_main, data, 0, nil)
	if handle == nil {
		panic("CreateThread failed")
	}
	return handle
}

load_thread_join :: proc(t: Load_Thread) {
	win32.WaitForSingleObject(t, win32.INFINITE)
	win32.CloseHandle(t)
}
