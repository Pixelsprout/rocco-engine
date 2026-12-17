#+test
package engine

import sg "../sokol-odin/sokol/gfx"
import "core:testing"
import "core:strings"
import "core:os"
import "core:fmt"
import "core:slice"

Far_Ground_Failed_GPU :: struct { created, destroyed: int }

@(test)
test_far_ground_parses_defaults_and_rejects_bad_cells :: proc(t: ^testing.T) {
 a, err := prefab_file_parse(`{"rocco_prefab":1,"chunks":{"size":16},"far_ground":{"tint":[0.2,0.3,0.4]},"nodes":[]}`)
 defer prefab_asset_destroy(a)
 testing.expect_value(t, err, "")
 testing.expect_value(t, a.far_ground.cell, 8)
 field := Heightfield{cell=1}
 testing.expect(t, far_ground_cell_valid(8,16,&field))
 testing.expect(t, !far_ground_cell_valid(3,16,&field))
 testing.expect(t, !far_ground_cell_valid(0,16,&field))
}

@(test)
test_far_ground_builds_shared_edges_normals_and_four_metre_skirts :: proc(t: ^testing.T) {
 field := Heightfield{columns=3,rows=3,cell=1,scale=1,values={0,1,2,0,1,2,0,1,2}}
 data := far_ground_build(&field, World_Square{tile=true},2,1,context.temp_allocator)
 defer free_all(context.temp_allocator)
 testing.expect_value(t, len(data.vertices), 41)
 testing.expect_value(t, len(data.indices), 72)
 testing.expect_value(t, data.vertices[2].pos, [3]f32{2,2,0})
 testing.expect(t, data.vertices[0].normal.x < 0)
 box := mesh_box(data.vertices)
 testing.expect_value(t, box.min.y, -4)
}

@(test)
test_far_ground_world_owns_pieces_without_mesh_slots_and_logs_bad_cell_once :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 for cell in ([]string{"1","3"}) {
  files := make(map[string][]byte,context.temp_allocator)
  files["prefabs/land.json"] = transmute([]byte)strings.concatenate({`{"rocco_prefab":1,"chunks":{"size":2,"heightfield":"heightfield/land"},"far_ground":{"cell":`,cell,`},"nodes":[]}`},context.temp_allocator)
  files["heightfields/land.png"] = world_tile_test_png()
  files["heightfields/land.json"] = transmute([]byte)string(WORLD_TILE_TEST_SIDECAR)
  dir := temp_assets_dir(t,files)
  defer os.remove_all(dir)
  f: Upload_Fixture
  upload_fixture_init(&f,dir)
  defer upload_fixture_destroy(&f)
  before := f.packs.meshes.count
  for _ in 0 ..< 2 {
   pack_request(&f.packs,"land",{"prefab/land"})
   finished,_ := pack_upload_pass(&f.packs,context.temp_allocator)
   testing.expect_value(t,len(finished),1)
   world,ok := world_lookup(&f.packs,finished[0].lines[0].id)
   testing.expect(t,ok)
   testing.expect_value(t,len(world.far_ground),2 if cell == "1" else 0)
   testing.expect_value(t,f.packs.meshes.count,before)
   pack_unload(&f.packs,"land")
   testing.expect_value(t,len(f.packs.worlds),0)
  }
  testing.expect_value(t,len(f.packs.logged_tiles),1 if cell == "3" else 0)
 }
}

@(test)
test_far_ground_releases_partial_gpu_allocation :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 f: Upload_Fixture
 dir := world_tile_test_dir(t)
 defer os.remove_all(dir)
 upload_fixture_init(&f,dir)
 defer upload_fixture_destroy(&f)
 pack_request(&f.packs,"land",{"prefab/land"})
 pack_upload_pass(&f.packs,context.temp_allocator)
 world := &f.packs.worlds[0]
 f.packs.meshes.uploaded=false
 far_ground_init(&f.packs,world,{enabled=true,cell=1,tint={1,1,1},roughness=1})
 testing.expect_value(t,len(world.far_ground),2)
 gpu: Far_Ground_Failed_GPU
 f.packs.meshes.gpu={&gpu,far_ground_failed_create,far_ground_failed_destroy}
 testing.expect(t,!far_ground_upload(&f.packs,world))
 testing.expect_value(t,gpu.destroyed,2)
 testing.expect_value(t,len(world.far_ground),0)
}

far_ground_failed_create :: proc(ctx: rawptr, desc: sg.Buffer_Desc) -> sg.Buffer {
 gpu := (^Far_Ground_Failed_GPU)(ctx)
 gpu.created+=1
 return {id=u32(gpu.created)} if gpu.created < 3 else sg.Buffer{}
}

far_ground_failed_destroy :: proc(ctx: rawptr, buffer: sg.Buffer) {
 gpu := (^Far_Ground_Failed_GPU)(ctx)
 gpu.destroyed+=1
}

@(test)
test_far_ground_reserve_is_shared_between_worlds :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 f: Upload_Fixture
 dir := world_tile_test_dir(t)
 defer os.remove_all(dir)
 upload_fixture_init(&f,dir)
 defer upload_fixture_destroy(&f)
 pack_request(&f.packs,"land",{"prefab/land"})
 pack_upload_pass(&f.packs,context.temp_allocator)
 f.packs.worlds[0].far_ground=make([]Far_Ground_Piece,FAR_GROUND_PIECE_LIMIT,f.packs.allocator)
 other := f.packs.worlds[0]
 other.far_ground=nil
 far_ground_init(&f.packs,&other,{enabled=true,cell=1})
 testing.expect_value(t,len(other.far_ground),0)
 testing.expect_value(t,len(f.packs.logged_tiles),1)
 testing.expect_value(t,len(f.packs.worlds[0].far_ground),FAR_GROUND_PIECE_LIMIT)
}

@(test)
test_far_ground_world_holds_its_image_until_unload :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 dir := far_ground_image_test_dir(t)
 defer os.remove_all(dir)
 for queued in ([]bool{false, true}) {
  f: Upload_Fixture
  upload_fixture_init(&f,dir)
  defer upload_fixture_destroy(&f)
  if queued {
   pack_request(&f.packs,"land",{"prefab/land"})
   pack_upload_pass(&f.packs,context.temp_allocator)
  } else {
   pack_load(&f.packs,"land",{"prefab/land"},context.temp_allocator)
  }
  id,found := image_table_find(f.packs.images,"image/ground")
  if !testing.expect(t,found) { continue }
  testing.expect_value(t,f.packs.worlds[0].far_image,id)
  testing.expect_value(t,f.packs.image_refs[image_slot(id)],1)
  pack_request(&f.packs,"shared",{"image/ground"})
  pack_upload_pass(&f.packs,context.temp_allocator)
  pack_unload(&f.packs,"land")
  _,found=image_table_find(f.packs.images,"image/ground")
  testing.expect(t,found)
  testing.expect_value(t,f.packs.image_refs[image_slot(id)],1)
  pack_unload(&f.packs,"shared")
  _,found=image_table_find(f.packs.images,"image/ground")
  testing.expect(t,!found)
 }
}

@(test)
test_far_ground_placements_follow_groups_and_clear_when_world_is_absent :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 roc_heap_test_begin()
 defer roc_heap_test_end()
 f: Upload_Fixture
 dir := world_tile_test_dir(t)
 defer os.remove_all(dir)
 upload_fixture_init(&f,dir)
 defer upload_fixture_destroy(&f)
 pack_request(&f.packs,"land",{"prefab/land"})
 finished,_ := pack_upload_pass(&f.packs,context.temp_allocator)
 id := finished[0].lines[0].id
 far_ground_init(&f.packs,&f.packs.worlds[0],{enabled=true,cell=1})
 nodes := []Node{node_group(9,{4,0,5},IDENTITY,{{tag=.Prefab,payload={prefab={prefab=id,pos={x=2},rot={w=1},scale={1,1,1}}}}})}
 far_ground_place(Roc_List(Node){elements=raw_data(nodes),length=uint(len(nodes))},&f.packs)
 testing.expect_value(t,len(f.packs.worlds[0].far_placements),1)
 testing.expect_value(t,f.packs.worlds[0].far_placements[0].position,[3]f32{6,0,5})
 far_ground_place({},&f.packs)
 testing.expect_value(t,len(f.packs.worlds[0].far_placements),0)
}

far_ground_image_test_dir :: proc(t: ^testing.T) -> string {
 files := make(map[string][]byte,context.temp_allocator)
 files["prefabs/land.json"]=transmute([]byte)string(`{"rocco_prefab":1,"chunks":{"size":2,"heightfield":"heightfield/land"},"far_ground":{"cell":1,"image":"image/ground"},"nodes":[]}`)
 files["heightfields/land.png"]=world_tile_test_png()
 files["heightfields/land.json"]=transmute([]byte)string(WORLD_TILE_TEST_SIDECAR)
 files["images/ground.png"]=png_make(1,1,PNG_RGBA,{255,255,255,255})
 return temp_assets_dir(t,files)
}

@(test)
test_far_ground_waits_for_the_browser_image_fetch :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 dir := far_ground_image_test_dir(t)
 defer os.remove_all(dir)
 f: Upload_Fixture
 upload_fixture_init(&f,dir)
 defer upload_fixture_destroy(&f)
 fake: Fetch_Fake
 fetch_fake_attach(&f.packs,&fake,dir,
  {"prefabs/land.json","heightfields/land.png","heightfields/land.json","images/ground.png"},
  "prefabs/land.json","heightfields/land.png","heightfields/land.json")
 image_path := fmt.tprintf("%v/images/ground.png",dir)
 pack_request(&f.packs,"land",{"prefab/land"})
 finished,stats := pack_upload_pass(&f.packs,context.temp_allocator)
 testing.expect_value(t,len(finished),0)
 testing.expect(t,stats.fetching)
 testing.expect(t,slice.contains(fake.started[:],image_path))
 testing.expect_value(t,len(f.packs.worlds),0)
 fetch_fake_arrive(&f.packs,&fake,image_path,true)
 finished,stats=pack_upload_pass(&f.packs,context.temp_allocator)
 testing.expect_value(t,len(finished),1)
 testing.expect(t,!stats.fetching)
 image,found := image_table_find(f.packs.images,"image/ground")
 if !testing.expect(t,found) { return }
 testing.expect_value(t,f.packs.worlds[0].far_image,image)
 testing.expect(t,slice.contains(fake.removed[:],image_path))
 pack_unload(&f.packs,"land")
 _,found=image_table_find(f.packs.images,"image/ground")
 testing.expect(t,!found)
}
