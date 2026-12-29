#+build freestanding
package engine

foreign import env "env.o"

@(default_calling_convention = "c")
foreign env {
	rocco_web_unix_seconds :: proc() -> f64 ---
	rocco_web_utc_offset :: proc() -> i32 ---
}

platform_start_time :: proc() -> Start_Time {
	return {unix_seconds = i64(rocco_web_unix_seconds()), utc_offset_minutes = rocco_web_utc_offset()}
}
