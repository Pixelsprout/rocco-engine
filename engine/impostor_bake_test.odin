#+test
package engine

import "core:testing"
import "core:os"

@(test)
test_impostor_bake_frames_are_bounded_and_directions_cover_the_hemisphere :: proc(t: ^testing.T) {
 options := Lod_Impostor{grid = 3, size = 64}
 for i in 0 ..< 9 {
  direction := impostor_bake_direction(options.grid, i)
  testing.expect(t, direction.y >= 0)
  testing.expect(t, abs(v3_length(direction)-1) < 0.001)
 }
 testing.expect_value(t, impostor_bake_direction(3, 4), [3]f32{0,1,0})
}

@(test)
test_impostor_options_reject_unsafe_atlas_sizes :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 for source in ([]string{
  `{"tiers":[{"mesh":"primitive/cube","until":10},{"impostor":{"grid":1},"until":20}]}`,
  `{"tiers":[{"mesh":"primitive/cube","until":10},{"impostor":{"size":63},"until":20}]}`,
  `{"tiers":[{"mesh":"primitive/cube","until":10},{"impostor":{"shader":"mesh/a"},"until":20}]}`,
 }) {
  _,reason:=lod_parse(transmute([]byte)source,context.temp_allocator)
  testing.expect(t,reason!="")
 }
}

@(test)
test_impostor_source_decode_keeps_mesh_out_of_resident_table :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 job:=load_job_new(.Bake_Source,.Mesh,"","primitive/sphere",nil,context.allocator)
 defer load_job_free(job,context.allocator)
 load_job_run(job)
 testing.expect_value(t,job.reason,"")
 data,valid:=job.output.(Mesh_Data)
 testing.expect(t,valid && len(data.vertices)>0 && len(data.indices)>0)
 testing.expect_value(t,len(data.influences),0)
}

@(test)
test_cancelled_lod_releases_its_queued_impostor_source :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 files:=make(map[string][]byte,context.temp_allocator)
 files["lods/tree.json"]=transmute([]byte)string(`{"tiers":[{"mesh":"primitive/sphere","until":10},{"impostor":{},"until":100}]}`)
 dir:=temp_assets_dir(t,files)
 defer os.remove_all(dir)
 f:Upload_Fixture
 upload_fixture_init(&f,dir)
 defer upload_fixture_destroy(&f)
 testing.expect(t,pack_request(&f.packs,"trees",{"lod/tree"}))
 finished,_:=upload_pass_tight(&f)
 testing.expect_value(t,len(finished),0)
 _,resident:=mesh_table_find(&f.meshes,"lod/tree")
 testing.expect(t,!resident)
 testing.expect(t,pack_unload(&f.packs,"trees"))
 testing.expect_value(t,len(f.packs.uploads.jobs),0)
 testing.expect_value(t,len(f.packs.uploads.assets),0)
 testing.expect_value(t,f.meshes.count,len(Primitive))
}

@(test)
test_impostor_uniform_reserve_counts_every_surface_part :: proc(t: ^testing.T) {
 parts: [3]Mesh_Part
 mesh:=Mesh{surface_parts=parts[:]}
 load:=Impostor_Load{mesh=&mesh,bake={atlas={base={id=1},grid=12}}}
 asset:=Asset_Load{bake=&load}
 testing.expect_value(t,impostor_uniform_bytes(&asset),3*6*UNIFORM_ALIGN)
 load.bake.frame=144
 testing.expect_value(t,impostor_uniform_bytes(&asset),UNIFORM_ALIGN)
 testing.expect(t,uniform_buffer_size({draws=1},1)>=IMPOSTOR_UNIFORM_BYTES)
}

@(test)
test_failed_impostor_source_keeps_other_lod_tiers_available :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 files:=make(map[string][]byte,context.temp_allocator)
 files["lods/tree.json"]=transmute([]byte)string(`{"tiers":[{"mesh":"mesh/missing","until":10},{"mesh":"primitive/sphere","until":20},{"impostor":{},"until":100}]}`)
 dir:=temp_assets_dir(t,files)
 defer os.remove_all(dir)
 f:Upload_Fixture
 upload_fixture_init(&f,dir)
 f.meshes.uploaded=false
 defer upload_fixture_destroy(&f)
 testing.expect(t,pack_request(&f.packs,"trees",{"lod/tree"}))
 finished,_:=pack_upload_pass(&f.packs,context.temp_allocator)
 testing.expect_value(t,len(finished),1)
 testing.expect(t,finished[0].lines[0].id!=0)
 set,_:=mesh_lookup(&f.meshes,finished[0].lines[0].id)
 mesh,tier:=lod_pick(&f.meshes,set.lod.tiers,2)
 testing.expect(t,mesh==&f.meshes.meshes[Primitive.Sphere] && tier==1)
 testing.expect(t,set.lod.tiers[2].impostor.atlas==nil)
}

@(test)
test_impostor_material_constants_come_from_the_first_source_part :: proc(t: ^testing.T) {
 parts:=[]Mesh_Part{{material={roughness=0.7,metallic=0.2,occlusion_strength=0.4}},{material={roughness=0.1,metallic=1}}}
 material:=impostor_source_material(parts)
 testing.expect_value(t,material.roughness,f32(0.7))
 testing.expect_value(t,material.metallic,f32(0.2))
 testing.expect_value(t,material.occlusion_strength,f32(0.4))
}
