#+test
package engine

import "core:testing"
import "core:time"

@(private = "file")
FIXED_NOW :: Start_Time{unix_seconds = 1_700_000_000, utc_offset_minutes = 60}

@(private = "file")
fixed_now :: proc() -> Start_Time {
	return FIXED_NOW
}

@(test)
test_only_a_real_clock_run_gets_the_time_of_the_system :: proc(t: ^testing.T) {
	for mode in Run_Mode {
		started, ok := start_time("", mode, fixed_now)
		testing.expect(t, ok)
		testing.expect_value(t, started, FIXED_NOW if mode == .Real_Clock else Start_Time{})
	}
}

@(test)
test_the_variable_sets_the_start_time_in_every_mode :: proc(t: ^testing.T) {
	Case :: struct {
		value: string,
		want:  Start_Time,
	}
	cases := []Case {
		{"0", {}},
		{"1798617600", {unix_seconds = 1_798_617_600}},
		{"1798617600,780", {unix_seconds = 1_798_617_600, utc_offset_minutes = 780}},
		{"1798617600,-300", {unix_seconds = 1_798_617_600, utc_offset_minutes = -300}},
		{"253402300799,-1440", {unix_seconds = 253_402_300_799, utc_offset_minutes = -1440}},
	}
	for c in cases {
		for mode in Run_Mode {
			started, ok := start_time(c.value, mode, fixed_now)
			testing.expectf(t, ok, "expected %q to parse", c.value)
			testing.expect_value(t, started, c.want)
		}
	}
}

@(test)
test_a_bad_start_time_is_rejected :: proc(t: ^testing.T) {
	for value in ([]string{"now", "-1", "+1", "1_0", " 1", "1.5", ",", "1,", ",60", "1,2,3", "1,1441", "1,-1441", "1,--5", "1,x", "253402300800", "36893488147419103233"}) {
		_, ok := start_time(value, .Real_Clock, fixed_now)
		testing.expectf(t, !ok, "expected %q to be rejected", value)
	}
}

@(test)
test_the_system_gives_the_time_and_a_real_offset :: proc(t: ^testing.T) {
	started := platform_start_time()
	now := time.to_unix_seconds(time.now())
	testing.expectf(t, abs(now - started.unix_seconds) <= 5, "the start is %v, now is %v", started.unix_seconds, now)
	testing.expectf(t, started.utc_offset_minutes >= -12 * 60 && started.utc_offset_minutes <= 14 * 60, "the offset is %v minutes", started.utc_offset_minutes)
}
