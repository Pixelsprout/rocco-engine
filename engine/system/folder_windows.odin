package system

import "core:os"
import "core:strings"
import win32 "core:sys/windows"

// Reads at most three entries, so a folder of many files costs no more. A
// thread can call this: it uses no shared temp arena, as open_read says.
look_at_folder :: proc(path: string) -> (look: Folder_Look, err: Error) {
	if folder := is_folder(path) or_return; !folder { return {}, nil }
	holds := first_entry(path) or_return
	if holds == .Files {
		assets := strings.concatenate({path, `\assets`}, context.temp_allocator)
		if folder := is_folder(assets) or_return; folder { holds = .Assets }
	}
	return {holds, real_path(path) or_return}, nil
}

// The full path of a drive that gives no better name, such as some RAM disks.
@(private = "file")
real_path :: proc(path: string) -> (real: string, err: Error) {
	wide := wide_path(path) or_return
	share: win32.DWORD = win32.FILE_SHARE_READ | win32.FILE_SHARE_WRITE | win32.FILE_SHARE_DELETE
	// Windows opens a folder only with this flag.
	handle := win32.CreateFileW(wide, 0, share, nil, win32.OPEN_EXISTING, win32.FILE_FLAG_BACKUP_SEMANTICS, nil)
	if handle != win32.INVALID_HANDLE {
		defer win32.CloseHandle(handle)
		size := win32.GetFinalPathNameByHandleW(handle, nil, 0, win32.VOLUME_NAME_DOS)
		buffer := make([]u16, size + 1, context.temp_allocator)
		written := win32.GetFinalPathNameByHandleW(handle, cstring16(raw_data(buffer)), size + 1, win32.VOLUME_NAME_DOS)
		if written > 0 && written <= size {
			real = win32.utf16_to_utf8(buffer[:written], context.temp_allocator) or_return
			return without_long_prefix(real), nil
		}
	}
	real = win32.wstring_to_utf8(wide, -1, context.temp_allocator) or_return
	return without_long_prefix(real), nil
}

@(private = "file")
without_long_prefix :: proc(path: string) -> string {
	if strings.has_prefix(path, `\\?\UNC\`) {
		return strings.concatenate({`\\`, path[len(`\\?\UNC\`):]}, context.temp_allocator)
	}
	return strings.trim_prefix(path, `\\?\`)
}

@(private = "file")
is_folder :: proc(path: string) -> (yes: bool, err: Error) {
	wide := wide_path(path) or_return
	attributes := win32.GetFileAttributesW(wide)
	if attributes != win32.INVALID_FILE_ATTRIBUTES {
		return attributes & win32.FILE_ATTRIBUTE_DIRECTORY != 0, nil
	}
	switch code := win32.GetLastError(); code {
	case win32.ERROR_FILE_NOT_FOUND, win32.ERROR_PATH_NOT_FOUND, win32.ERROR_INVALID_NAME:
		return false, nil
	case:
		return false, os.Platform_Error(code)
	}
}

@(private = "file")
first_entry :: proc(path: string) -> (holds: Folder_Holds, err: Error) {
	wide := wide_path(strings.concatenate({path, `\*`}, context.temp_allocator)) or_return
	entry: win32.WIN32_FIND_DATAW
	search := win32.FindFirstFileW(wide, &entry)
	if search == win32.INVALID_HANDLE {
		code := win32.GetLastError()
		// The top folder of an empty drive has no "." entry.
		if code == win32.ERROR_FILE_NOT_FOUND { return .Nothing, nil }
		return .Missing, os.Platform_Error(code)
	}
	defer win32.FindClose(search)
	for {
		name := entry.cFileName
		is_dots := name[0] == '.' && (name[1] == 0 || (name[1] == '.' && name[2] == 0))
		if !is_dots { return .Files, nil }
		if !win32.FindNextFileW(search, &entry) { break }
	}
	if code := win32.GetLastError(); code != win32.ERROR_NO_MORE_FILES { return .Missing, os.Platform_Error(code) }
	return .Nothing, nil
}
