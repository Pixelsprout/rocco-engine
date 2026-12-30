package engine

import "base:runtime"
import "core:os"
import win32 "core:sys/windows"

platform_restart_begin :: proc() {}

// Windows cannot replace the program in a process. So a new process starts,
// and this one ends at once. The caller has destroyed the window by then.
platform_restart :: proc(r: ^Restart) -> (why: string) {
	heap := runtime.heap_allocator()
	startup := win32.STARTUPINFOW {
		cb         = size_of(win32.STARTUPINFOW),
		dwFlags    = win32.STARTF_USESTDHANDLES,
		hStdInput  = win32.GetStdHandle(win32.STD_INPUT_HANDLE),
		hStdOutput = win32.GetStdHandle(win32.STD_OUTPUT_HANDLE),
		hStdError  = win32.GetStdHandle(win32.STD_ERROR_HANDLE),
	}
	for handle in ([]win32.HANDLE{startup.hStdInput, startup.hStdOutput, startup.hStdError}) {
		win32.SetHandleInformation(handle, win32.HANDLE_FLAG_INHERIT, win32.HANDLE_FLAG_INHERIT)
	}
	process: win32.PROCESS_INFORMATION
	// CreateProcessW can write into the command line, so it gets its own copy.
	line := win32.utf8_to_wstring(restart_command_line(r.words, heap), heap)
	if !win32.CreateProcessW(win32.utf8_to_wstring(r.program, heap), line, nil, nil, true, 0, nil, nil, &startup, &process) {
		return os.error_string(os.Platform_Error(win32.GetLastError()))
	}
	win32.CloseHandle(process.hThread)
	win32.CloseHandle(process.hProcess)
	os.exit(0)
}
