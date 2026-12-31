package system

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import win32 "core:sys/windows"
import "core:time"

// A Load worker calls these, so they use no shared temp arena, as open_read
// says. cache_files_posix.odin says what each one does.

delete_file :: proc(path: string) -> Error {
	err := last_error(win32.DeleteFileW(wide_path(path) or_return))
	return nil if err == os.Platform_Error(win32.ERROR_FILE_NOT_FOUND) else err
}

make_folders :: proc(path: string) -> Error {
	if path == "" || (is_folder(path) or_return) { return nil }
	parent, _ := os.split_path(path)
	if parent != path {
		make_folders(parent) or_return
	}
	err := last_error(win32.CreateDirectoryW(wide_path(path) or_return, nil))
	return nil if (is_folder(path) or_return) else err
}

write_cache_file :: proc(path: string, parts: [][]byte) -> Error {
	wide := wide_path(path) or_return
	temp: win32.wstring
	file := win32.INVALID_HANDLE
	for i := 1; i <= REPLACE_NAMES && file == win32.INVALID_HANDLE; i += 1 {
		temp = wide_path(fmt.tprintf("%v.%v.tmp", path, i)) or_return
		file = win32.CreateFileW(temp, win32.FILE_GENERIC_WRITE, 0, nil, win32.CREATE_NEW, win32.FILE_ATTRIBUTE_NORMAL, nil)
		if file == win32.INVALID_HANDLE && win32.GetLastError() != win32.ERROR_FILE_EXISTS { break }
	}
	if file == win32.INVALID_HANDLE { return os.Platform_Error(win32.GetLastError()) }
	err: Error
	for part in parts {
		// WriteFile takes a 32-bit size.
		for rest := part; len(rest) > 0 && err == nil; {
			written: win32.DWORD
			err = last_error(win32.WriteFile(file, raw_data(rest), win32.DWORD(min(len(rest), 1 << 30)), &written, nil))
			rest = rest[written:]
		}
	}
	if close_err := last_error(win32.CloseHandle(file)); err == nil { err = close_err }
	if err == nil { err = last_error(win32.MoveFileExW(temp, wide, win32.MOVEFILE_REPLACE_EXISTING)) }
	if err != nil { win32.DeleteFileW(temp) }
	return err
}

mark_file_used :: proc(path: string, first: []byte) -> Error {
	share: win32.DWORD = win32.FILE_SHARE_READ | win32.FILE_SHARE_WRITE | win32.FILE_SHARE_DELETE
	file := win32.CreateFileW(wide_path(path) or_return, win32.FILE_GENERIC_WRITE, share, nil, win32.OPEN_EXISTING, win32.FILE_ATTRIBUTE_NORMAL, nil)
	if file == win32.INVALID_HANDLE { return os.Platform_Error(win32.GetLastError()) }
	written: win32.DWORD
	err := last_error(win32.WriteFile(file, raw_data(first), win32.DWORD(len(first)), &written, nil))
	if close_err := last_error(win32.CloseHandle(file)); err == nil { err = close_err }
	return err
}

list_cache_files :: proc(path: string, allocator: runtime.Allocator) -> (files: []Cache_File, err: Error) {
	entry: win32.WIN32_FIND_DATAW
	search := win32.FindFirstFileW(wide_path(strings.concatenate({path, `\*`}, context.temp_allocator)) or_return, &entry)
	if search == win32.INVALID_HANDLE { return nil, os.Platform_Error(win32.GetLastError()) }
	defer win32.FindClose(search)
	list := make([dynamic]Cache_File, allocator)
	for {
		if entry.dwFileAttributes & win32.FILE_ATTRIBUTE_DIRECTORY == 0 {
			name := win32.wstring_to_utf8(cstring16(raw_data(entry.cFileName[:])), -1, allocator) or_return
			size := i64(entry.nFileSizeHigh) << 32 | i64(entry.nFileSizeLow)
			append(&list, Cache_File{name, size, time.unix(0, win32.FILETIME_as_unix_nanoseconds(entry.ftLastWriteTime))})
		}
		if !win32.FindNextFileW(search, &entry) { break }
	}
	if code := win32.GetLastError(); code != win32.ERROR_NO_MORE_FILES { return nil, os.Platform_Error(code) }
	return list[:], nil
}

@(private = "file")
last_error :: proc(ok: win32.BOOL) -> Error {
	return nil if ok else os.Platform_Error(win32.GetLastError())
}
