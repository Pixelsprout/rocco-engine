#+build windows
package engine

import win32 "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

TIME_ZONE_ID_STANDARD :: 1
TIME_ZONE_ID_DAYLIGHT :: 2
TIME_ZONE_ID_INVALID :: 0xFFFFFFFF
// 1970 in the 100 ns units since 1601 of a FILETIME.
UNIX_EPOCH_FILETIME :: 116444736000000000

@(default_calling_convention = "system")
foreign kernel32 {
	GetTimeZoneInformation :: proc(zone: ^win32.TIME_ZONE_INFORMATION) -> win32.DWORD ---
}

platform_start_time :: proc() -> Start_Time {
	file_time: win32.FILETIME
	win32.GetSystemTimeAsFileTime(&file_time)
	units := i64(file_time.dwHighDateTime) << 32 | i64(file_time.dwLowDateTime)
	started := Start_Time{unix_seconds = (units - UNIX_EPOCH_FILETIME) / 10_000_000}

	zone: win32.TIME_ZONE_INFORMATION
	season := GetTimeZoneInformation(&zone)
	if season != TIME_ZONE_ID_INVALID {
		started.utc_offset_minutes = windows_utc_offset(zone, season)
	}
	return started
}

// Windows gives the minutes to add to local time to get UTC.
windows_utc_offset :: proc(zone: win32.TIME_ZONE_INFORMATION, season: win32.DWORD) -> i32 {
	bias := zone.Bias
	switch season {
	case TIME_ZONE_ID_STANDARD:
		bias += zone.StandardBias
	case TIME_ZONE_ID_DAYLIGHT:
		bias += zone.DaylightBias
	}
	return -i32(bias)
}
