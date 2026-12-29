#+build windows
package system

import "base:runtime"
import "core:os"
import "core:strings"
import win32 "core:sys/windows"

// os.open builds the wide path in core:os's temp arena. The Windows host links
// with -no-thread-local, so that arena is one global that a Load worker must
// not share with the main thread. This builds the path in
// context.temp_allocator. Delete sharing lets a writer rename over the file.
open_read :: proc(path: string) -> (file: ^os.File, err: os.Error) {
	wide := wide_path(path) or_return
	handle := win32.CreateFileW(wide, win32.FILE_GENERIC_READ, win32.FILE_SHARE_READ | win32.FILE_SHARE_WRITE | win32.FILE_SHARE_DELETE, nil, win32.OPEN_EXISTING, win32.FILE_ATTRIBUTE_NORMAL, nil)
	if handle == win32.INVALID_HANDLE { return nil, os.Platform_Error(win32.GetLastError()) }
	return os.new_file(uintptr(handle), path), nil
}

// The full path for a Win32 call, in context.temp_allocator.
wide_path :: proc(path: string) -> (win32.wstring, os.Error) {
	relative := win32.utf8_to_wstring(path, context.temp_allocator)
	if relative == nil { return nil, .Invalid_Path }
	size := win32.GetFullPathNameW(relative, 0, nil, nil)
	if size == 0 { return nil, os.Platform_Error(win32.GetLastError()) }
	buffer := make([]u16, size, context.temp_allocator)
	size = win32.GetFullPathNameW(relative, size, cstring16(raw_data(buffer)), nil)
	if size == 0 { return nil, os.Platform_Error(win32.GetLastError()) }
	normal, _ := win32.utf16_to_utf8(buffer[:size], context.temp_allocator)
	if len(normal) >= 248 && !strings.has_prefix(normal, `\\?\`) {
		if strings.has_prefix(normal, `\\`) {
			normal = strings.concatenate({`\\?\UNC\`, normal[2:]}, context.temp_allocator)
		} else {
			normal = strings.concatenate({`\\?\`, normal}, context.temp_allocator)
		}
	}
	wide := win32.utf8_to_wstring(normal, context.temp_allocator)
	if wide == nil { return nil, .Invalid_Path }
	return wide, nil
}

// core:os gives FindClose a nil handle when path is a file, and the process
// ends there.
read_all_directory_by_path :: proc(path: string, allocator: runtime.Allocator) -> (entries: []os.File_Info, err: os.Error) {
	if os.is_file(path) { return nil, .Invalid_Dir }
	return os.read_all_directory_by_path(path, allocator)
}

read_entire_file :: proc(path: string, allocator: runtime.Allocator) -> (data: []byte, err: os.Error) {
	file := open_read(path) or_return
	defer os.close(file)
	return os.read_entire_file_from_file(file, allocator)
}
