#+test
#+build windows
package engine

import "core:testing"

@(test)
test_the_windows_offset_adds_the_bias_of_the_season :: proc(t: ^testing.T) {
	testing.expect_value(t, windows_utc_offset({Bias = 300, DaylightBias = -60}, TIME_ZONE_ID_STANDARD), -300)
	testing.expect_value(t, windows_utc_offset({Bias = 300, DaylightBias = -60}, TIME_ZONE_ID_DAYLIGHT), -240)
	testing.expect_value(t, windows_utc_offset({Bias = -330, DaylightBias = -60}, 0), 330)
}
