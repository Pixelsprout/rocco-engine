#+test
package engine

import "core:testing"
import sg "../sokol-odin/sokol/gfx"

@(test)
test_chunk_scatter_points_use_authored_pose_and_half_open_squares :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 p: Packs
 packs_init(&p, "/missing", context.allocator)
 defer packs_destroy(&p)
 data := Scatter_Data{points = []Scatter_Point{{"primitive/cube", {0, 0, 0}, 0, 1}, {"primitive/cube", {16, 0, 0}, 0, 2}}}
 scatter_add(&p, "scatter/trees", data)
 asset := Prefab_Asset{nodes = []Prefab_File_Node{{parent = -1, pos = {0, 2, 0}, rot = {0, 0, 0, 1}, scale = {1, 1, 1}, kind = Prefab_File_Scatter{scatter = "scatter/trees"}}}}
 groups := world_scatter_points(&p, &asset, 16, 0, 0)
 testing.expect_value(t, len(groups), 1)
 testing.expect_value(t, len(groups[0].points), 1)
 testing.expect_value(t, groups[0].points[0].pos, ([3]f32{0, 2, 0}))
 east := world_scatter_points(&p, &asset, 16, 1, 0)
 testing.expect_value(t, east[0].points[0].scale, f32(2))
}

@(test)
test_chunk_manifest_serializes_points_without_gpu_placement :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 roc_heap_test_begin()
 defer roc_heap_test_end()
 p: Packs
 packs_init(&p, "/missing", context.allocator)
 defer packs_destroy(&p)
 data := Scatter_Data{points = []Scatter_Point{{"primitive/cube", {1, 2, 3}, 0.25, 2}}}
 scatter_add(&p, "scatter/trees", data)
 asset, reason := prefab_file_parse(string(`{"rocco_prefab":1,"chunks":{"size":16},"nodes":[{"id":"0000000000000002","name":"ground","draw":{"mesh":"primitive/cube"}},{"id":"0000000000000001","name":"trees","scatter":{"scatter":"scatter/trees"}}]}`), context.allocator)
 testing.expect_value(t, reason, "")
 id := prefab_table_add(&p.prefabs, "prefab/land", asset)
 testing.expect(t, id != 0)
 prefab, _ := prefab_lookup(&p.prefabs,id)
 world_add(&p,id,prefab)
 chunk := chunk_asset_id(&p,"test","chunk/land/0_0")
 list := seam_chunk_scatters(&p,{name="chunk/land/0_0",id=chunk.id})
 testing.expect_value(t,list.length,uint(1))
 meshes := list.elements[0].meshes
 testing.expect_value(t,meshes.length,uint(1))
 testing.expect_value(t,meshes.elements[0].points.elements[0].y,f32(2))
 roc_list_decref(list)
 testing.expect_value(t,seam_chunk_scatters(&p,{name="scatter/trees",id=1}).length,uint(0))
}

@(test)
test_scatter_upload_accepts_unsealed_buffers :: proc(t: ^testing.T) {
 testing.expect(t, scatter_buffer_writable(.UNSEALED))
 for state in ([]sg.Resource_State{.INITIAL, .ALLOC, .VALID, .FAILED, .INVALID}) { testing.expect(t, !scatter_buffer_writable(state)) }
}

@(test)
test_chunk_scatter_points_compose_group_rotation_and_scale :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 p: Packs
 packs_init(&p,"/missing",context.allocator)
 defer packs_destroy(&p)
 scatter_add(&p,"scatter/trees",{points=[]Scatter_Point{{"primitive/cube",{0,0,1},0,0.5}}})
 asset := Prefab_Asset{nodes=[]Prefab_File_Node{
  {parent=-1,pos={4,0,4},rot={0,0.70710678,0,0.70710678},scale={2,2,2},kind=Prefab_File_Group{}},
  {parent=0,rot={0,0,0,1},scale={1,1,1},kind=Prefab_File_Scatter{scatter="scatter/trees"}},
 }}
 groups := world_scatter_points(&p,&asset,16,0,0)
 point := groups[0].points[0]
 testing.expect(t,abs(point.pos.x-6)<0.001 && abs(point.pos.z-4)<0.001)
 testing.expect(t,abs(point.yaw-1.5707963)<0.001)
 testing.expect_value(t,point.scale,f32(1))
}
