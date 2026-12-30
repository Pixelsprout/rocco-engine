package engine

import "core:strconv"
import "core:strings"
import "system"

START_TIME_ENV :: "ROCCO_START_TIME"
// The last second of the year 9999, so a game can print each value as a date.
START_TIME_LIMIT :: 253402300799
// Real zones go from -12 to +14 hours.
UTC_OFFSET_LIMIT :: 24 * 60

// Exits the process on a bad value, as seed_from_env does.
start_time_from_env :: proc(mode: Run_Mode) -> Start_Time {
	value := system.get_env(START_TIME_ENV, context.temp_allocator)
	started, ok := start_time(value, mode, platform_start_time)
	if !ok {
		system.eprintfln("%v must be Unix seconds, with an optional comma and offset from UTC in minutes, such as 1700000000,-300, got %q", START_TIME_ENV, value)
		system.exit(1)
	}
	return started
}

// Only a real clock run asks the system, so the other runs get the same Config
// each time.
start_time :: proc(value: string, mode: Run_Mode, now: proc() -> Start_Time) -> (started: Start_Time, ok: bool) {
	if value == "" {
		return now() if mode == .Real_Clock else {}, true
	}
	seconds, comma, minutes := strings.partition(value, ",")
	started.unix_seconds = start_time_number(seconds, 0, START_TIME_LIMIT) or_return
	if comma != "" {
		started.utc_offset_minutes = i32(start_time_number(minutes, -UTC_OFFSET_LIMIT, UTC_OFFSET_LIMIT) or_return)
	}
	return started, true
}

// strconv accepts "_" between digits and wraps on overflow.
@(private = "file")
start_time_number :: proc(text: string, low, high: i64) -> (n: i64, ok: bool) {
	digits := strings.trim_prefix(text, "-")
	if len(digits) == 0 || len(digits) > 12 {
		return 0, false
	}
	for c in digits {
		if c < '0' || c > '9' {
			return 0, false
		}
	}
	n = strconv.parse_i64_of_base(text, 10) or_return
	return n, n >= low && n <= high
}
