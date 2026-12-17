package engine

import "core:fmt"
import "core:strings"

FRAME_COUNT_NAMES :: [Frame_Count]string {
 .Scatter_Points="scatter_points", .Scatter_Upload_Bytes="scatter_upload_bytes",
 .Far_Ground_Pieces = "far_ground_pieces",
 .Draws_In_Band = "draws_in_band",
 .Draws_Visible = "draws_visible",
 .Draws_Culled_Frustum = "draws_culled_frustum",
 .Draws_Culled_Distance = "draws_culled_distance",
}

Frame_Count :: enum {
 Scatter_Points, Scatter_Upload_Bytes, Far_Ground_Pieces, Draws_In_Band, Draws_Visible, Draws_Culled_Frustum, Draws_Culled_Distance }

Frame_Stats :: struct {
 counts: [Frame_Count]u64,
 lod: []Lod_Counts,
}

Lod_Counts :: struct { draws: u64, casters, triangles: [MAX_CASCADES]u64 }

frame_stats_json :: proc(reply: ^strings.Builder, stats: Frame_Stats) {
 strings.write_byte(reply, '{')
 for name, i in FRAME_COUNT_NAMES {
  if int(i) != 0 { strings.write_byte(reply, ',') }
  fmt.sbprintf(reply, `"%v":%v`, name, stats.counts[i])
 }
 for count, i in stats.lod {
  fmt.sbprintf(reply, `,"lod_draws_%v":%v`, i, count.draws)
  for caster, c in count.casters { fmt.sbprintf(reply, `,"lod_casters_%v_%v":%v,"lod_shadow_triangles_%v_%v":%v`, c, i, caster, c, i, count.triangles[c]) }
 }
 strings.write_byte(reply, '}')
}
