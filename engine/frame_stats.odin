package engine

import "core:fmt"
import "core:strings"

FRAME_COUNT_NAMES :: [Frame_Count]string {
	.Far_Ground_Pieces = "far_ground_pieces",
	.Draws_Visible = "draws_visible",
	.Draws_Culled_Frustum = "draws_culled_frustum",
}

Frame_Count :: enum {
 Far_Ground_Pieces,
	Draws_Visible,
	Draws_Culled_Frustum,
}

Frame_Stats :: struct {
	counts: [Frame_Count]u64,
}

frame_stats_json :: proc(reply: ^strings.Builder, stats: Frame_Stats) {
	strings.write_byte(reply, '{')
	for name, i in FRAME_COUNT_NAMES {
		if int(i) != 0 { strings.write_byte(reply, ',') }
		fmt.sbprintf(reply, `"%v":%v`, name, stats.counts[i])
	}
	strings.write_byte(reply, '}')
}
