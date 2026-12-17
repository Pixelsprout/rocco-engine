#+test
package engine
import "core:testing"

Fade_Observed :: struct { weights: [dynamic]f32 }
@(test)
lod_fade_band_and_levels :: proc(t: ^testing.T) {
 tiers := []Lod_Tier{{until = 10}, {until = 30}}
 testing.expect_value(t, lod_fade_weight(tiers, 0, 8), f32(0))
 testing.expect_value(t, lod_fade_weight(tiers, 0, 9.5), f32(0.5))
 testing.expect_value(t, lod_fade_weight(tiers, 1, 28.5), f32(0.5))
 testing.expect_value(t, lod_fade_weight(tiers, 0, 9.501), lod_fade_weight(tiers, 0, 9.51))
}

@(test)
lod_fade_fallback_and_batch_identity :: proc(t: ^testing.T) {
 table: Mesh_Table
 mesh_table_init(&table, 16, context.allocator, context.allocator)
 defer mesh_table_destroy(&table)
	id, _ := lod_table_add(&table, "lod/fade", Lod_Set{tiers = []Lod_Tier{{mesh = "primitive/cube", until = 10}, {mesh = "primitive/sphere", until = 30}}})
 set, _ := mesh_lookup(&table, id)
 fr := Frame_Render{lod_meshes = &table}
 fr.placed = make([dynamic]Placed, context.temp_allocator)
 defer free_all(context.temp_allocator)
 append(&fr.placed, Placed{lod = set, lod_scaled_distance = 9.5, mesh = &table.meshes[Primitive.Cube], transform = {scale = {1, 1, 1}}, model = mat4_identity()})
 lod_camera_fades(&fr, {camera = {eye = {0, 0, 9.5}, fov_y = 1.04719755}})
 testing.expect_value(t, len(fr.placed), 2)
 testing.expect_value(t, fr.placed[0].lod_weight, f32(0.5))
 testing.expect_value(t, fr.placed[1].lod_weight, f32(-0.5))
 a := instance_key(&fr.placed[0], &table.meshes[Primitive.Cube].parts[0], {environment_params = {0, 0, 0, 0.5}}, 0)
 b := instance_key(&fr.placed[0], &table.meshes[Primitive.Cube].parts[0], {environment_params = {0, 0, 0, -0.5}}, 0)
 testing.expect(t, a != b)
 testing.expect(t, lod_depth_tier(0.5) && !lod_depth_tier(-0.5))
 pipeline, _ := lod_colour_pipeline(&fr.placed[0], MATERIAL_MATTE)
 testing.expect_value(t, pipeline, Mesh_Pipeline.Mask)
 clear(&fr.placed)
	missing_id, _ := lod_table_add(&table, "lod/fallback", Lod_Set{tiers = []Lod_Tier{{mesh = "primitive/cube", until = 10}, {mesh = "mesh/missing", until = 30}}})
 missing, _ := mesh_lookup(&table, missing_id)
 append(&fr.placed, Placed{lod = missing, lod_scaled_distance = 9.5, mesh = &table.meshes[Primitive.Cube], transform = {scale = {1, 1, 1}}, model = mat4_identity()})
 lod_camera_fades(&fr, {camera = {eye = {0, 0, 9.5}, fov_y = 1.04719755}})
 testing.expect_value(t, len(fr.placed), 1)
 testing.expect_value(t, fr.placed[0].lod_weight, f32(0))
}

@(test)
lod_fade_keeps_opaque_path_outside_band_and_clamps_narrow_bands :: proc(t: ^testing.T) {
 tiers := []Lod_Tier{{until = 10}, {until = 10.5}}
 testing.expect_value(t, lod_fade_weight(tiers, 1, 9.9), f32(0))
 testing.expect_value(t, lod_fade_weight(tiers, 1, 10.25), f32(0.5))
 testing.expect_value(t, lod_fade_weight(tiers, 1, 10.5), f32(0))
 p: Placed
 pipeline, _ := lod_colour_pipeline(&p, MATERIAL_MATTE)
 testing.expect_value(t, pipeline, Mesh_Pipeline.Opaque)
 part := Mesh_Part{material = MATERIAL_MATTE}
 params := frame_render_part_params({environment_params = {0, 0, 0, 0.5}}, &part)
 testing.expect_value(t, params.material.w, f32(0))
 for level in 1 ..= 16 {
  weight := lod_fade_weight(tiers, 0, 10 - f32(level) / 16)
  testing.expect_value(t, weight, f32(level) / 16)
 }
}

@(test)
lod_depth_uses_complementary_weights_and_selection_uses_one_tier :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 observed := Fade_Observed{weights = make([dynamic]f32, context.temp_allocator)}
 fr := Frame_Render{submits = FRAME_RENDER_SUBMITS_NONE}
 fr.submits.ctx = &observed
 fr.submits.submit_depth = fade_record_weight
 fr.submits.submit_selection = fade_record_weight
 parts := []Mesh_Part{{material = MATERIAL_MATTE}}
 placed := []Placed{{camera_visible = true, selected = true, parts = parts}, {camera_visible = true, parts = parts}}
 draws := []Draw_Params{{p = &placed[0], fs_params = {environment_params = {0, 0, 0, 0.5}}}, {p = &placed[1], fs_params = {environment_params = {0, 0, 0, -0.5}}}}
 span: Span_Tick
 frame_render_depth(&fr, draws, mat4_identity(), &span)
 testing.expect_value(t, len(observed.weights), 2)
 testing.expect_value(t, observed.weights[0], f32(0.5))
 testing.expect_value(t, observed.weights[1], f32(-0.5))
 clear(&observed.weights)
 frame_render_selection(&fr, draws, &span)
 testing.expect_value(t, len(observed.weights), 1)
 testing.expect_value(t, observed.weights[0], f32(0))
}

fade_record_weight :: proc(ctx: rawptr, mesh: ^Mesh, part: ^Mesh_Part, pipeline: Mesh_Pipeline, vs: Vs_Params, fs: Fs_Params, skin: ^Skin_Params) {
 append(&((^Fade_Observed)(ctx)).weights, fs.environment_params.w)
}
