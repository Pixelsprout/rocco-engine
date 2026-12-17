#+test
package engine

import "core:testing"
import "core:os"
import "core:math"

@(test)
lod_pick_distance_and_fallback :: proc(t: ^testing.T) {
 tiers := []Lod_Tier{{mesh = "primitive/cube", until = 10}, {mesh = "primitive/sphere", until = 30}}
 table: Mesh_Table
 mesh_table_init(&table, 16, context.allocator, context.allocator)
 defer mesh_table_destroy(&table)
 m, tier := lod_pick(&table, tiers, 12)
 testing.expect(t, m == &table.meshes[Primitive.Sphere] && tier == 1)
 m, _ = lod_pick(&table, tiers, 30)
 testing.expect(t, m == nil)
 tiers[0].mesh = "mesh/unloaded"
 m, tier = lod_pick(&table, tiers, 2)
 testing.expect(t, m == &table.meshes[Primitive.Sphere] && tier == 1)
 testing.expect_value(t, lod_distance(20, {2, 1, 1}, math.PI / 3), f32(10))
 testing.expect(t, lod_distance(20, {1, 1, 1}, math.PI / 2) > 34)
}

@(test)
lod_parser_rejects_invalid_sets :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 cases := []string{
  `{"tiers":[]}`,
  `{"tiers":[{"mesh":"mesh/a","until":0}]}`,
  `{"tiers":[{"mesh":"mesh/a","until":2},{"mesh":"mesh/b","until":1}]}`,
  `{"tiers":[{"mesh":"lod/a","until":2}]}`,
  `{"tiers":[{"impostor":{},"until":2}]}`,
  `{"tiers":[{"mesh":"mesh/a","impostor":{},"until":2}]}`,
 }
 for value in cases { _, reason := lod_parse(transmute([]byte)value, context.temp_allocator); testing.expect(t, reason != "") }
 set, reason := lod_parse(transmute([]byte)string(`{"tiers":[{"mesh":"mesh/a","until":2},{"impostor":{"grid":12,"size":2048},"until":20}]}`), context.temp_allocator)
 testing.expect_value(t, reason, "")
 testing.expect_value(t, set.tiers[1].impostor.grid, 12)
}

@(test)
lod_pack_load_does_not_load_mesh_tiers :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 files := make(map[string][]byte, context.temp_allocator)
 files["lods/shapes.json"] = transmute([]byte)string(`{"tiers":[{"mesh":"mesh/a","until":10}]}`)
 files["meshes/a.glb"] = triangle_glb(TRIANGLE_PRIMITIVES)
 dir := temp_assets_dir(t, files)
 defer os.remove_all(dir)
 table: Mesh_Table
 mesh_table_init(&table, 16, context.allocator, context.allocator)
 defer mesh_table_destroy(&table)
 p: Packs
 packs_init(&p, dir, context.allocator)
 defer packs_destroy(&p)
 skies: Sky_Table
 images: Image_Table
 audio: Audio
 packs_attach(&p, &table, &skies, &images, &audio, context.allocator)
 testing.expect(t, pack_request(&p, "base", {"lod/shapes"}))
 finished, _ := pack_upload_pass(&p, context.temp_allocator)
 testing.expect_value(t, len(finished), 1)
 testing.expect(t, finished[0].lines[0].id != 0)
 _, loaded := mesh_table_find(&table, "mesh/a")
 testing.expect(t, !loaded)
 testing.expect(t, pack_unload(&p, "base"))
}

@(test)
lod_shadow_pick_uses_slice_near_and_skips_impostors :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 table: Mesh_Table
 mesh_table_init(&table, 16, context.allocator, context.allocator)
 defer mesh_table_destroy(&table)
 bake: Lod_Impostor
 id, added := lod_table_add(&table, "lod/tree", {tiers = []Lod_Tier{{mesh = "primitive/cube", until = 10}, {mesh = "primitive/sphere", until = 20}, {impostor = &bake, until = 100}}})
 testing.expect(t, added)
 set, _ := mesh_lookup(&table, id)
 fr := Frame_Render{lod_meshes = &table, stats = {lod = make([]Lod_Counts, 3, context.temp_allocator)}}
 original := []Placed{{lod = set, mesh = &table.meshes[Primitive.Cube], source_draw={casts_shadow=true}, shadow_count = 36, transform = {scale = {1, 1, 1}}}}
 view := Frame_View{camera = {fov_y = math.PI / 3}}
 picked := lod_shadow_placed(&fr, original, view, 12, 1)
 testing.expect(t, picked[0].mesh == &table.meshes[Primitive.Sphere])
 picked = lod_shadow_placed(&fr, original, view, 40, 2)
 testing.expect(t, picked[0].mesh == &table.meshes[Primitive.Sphere])
}
