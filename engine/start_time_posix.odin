#+build darwin, linux
package engine

import "core:sys/posix"
import "core:time"

platform_start_time :: proc() -> Start_Time {
	now := posix.time_t(time.to_unix_seconds(time.now()))
	local: posix.tm
	if posix.localtime_r(&now, &local) == nil {
		return {unix_seconds = i64(now)}
	}
	return {unix_seconds = i64(now), utc_offset_minutes = i32(local.tm_gmtoff / 60)}
}
