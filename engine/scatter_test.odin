#+test
package engine

import "core:testing"
import "core:os"

@(test)
scatter_parser_groups_points_by_square_and_mesh :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 data, reason := scatter_parse(transmute([]byte)string(`{"meshes":[{"mesh":"primitive/cube","points":[[129,0,0,0,1],[-1,0,0,0,1],[1,0,0,0,1]]},{"mesh":"primitive/sphere","points":[[1,0,0,0,1]]}]}`), context.temp_allocator)
 testing.expect_value(t, reason, "")
 points := scatter_sorted(data, POSE_IDENTITY, 128, context.temp_allocator)
 testing.expect_value(t, points[0].column, i32(-1))
 testing.expect_value(t, points[1].column, i32(0))
 testing.expect_value(t, points[2].point.mesh, "primitive/sphere")
 testing.expect_value(t, points[3].column, i32(1))
}

@(test)
scatter_change_rebuilds_without_placed_entries :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 fixture: Frame_Fixture
 frame_fixture_init(&fixture)
 defer frame_fixture_destroy(&fixture)
 p: Packs
 packs_init(&p,"missing-scatter-assets",context.allocator)
 p.meshes=&fixture.meshes
 defer packs_destroy(&p)
 id:=scatter_add(&p,"scatter/test",{[]Scatter_Point{{mesh="primitive/cube",pos={1,0,0},scale=1},{mesh="primitive/cube",pos={2,0,0},scale=1}}})
 fixture.fr.packs=&p
 fixture.fr.draw_capacity=1
 node:=Node{tag=.Scatter,payload={scatter={id=71,scatter=id,rot={w=1},tint={1,1,1},casts_shadow=true}}}
 nodes:=[]Node{node}
 scene:=scene_lit(nil,nil)
 scene.nodes=Roc_List(Node){elements=raw_data(nodes),length=uint(len(nodes))}
 frame_fixture_draw(&fixture,scene,scene,0)
 testing.expect_value(t,len(fixture.fr.placed),0)
 testing.expect_value(t,len(fixture.fr.scatter_cache),1)
 testing.expect_value(t,len(fixture.fr.scatter_cache[0].active.instances),2)
 original:=fixture.fr.scatter_cache[0].active.instances[0].model[3][0]
 original_buffer:=raw_data(fixture.fr.scatter_cache[0].active.instances)
 frame_fixture_draw(&fixture,scene,scene,0)
 testing.expect(t,raw_data(fixture.fr.scatter_cache[0].active.instances)==original_buffer)
 nodes[0].payload.scatter.pos.x=5
 frame_fixture_draw(&fixture,scene,scene,0)
 testing.expect_value(t,fixture.fr.scatter_cache[0].active.instances[0].model[3][0],original+5)
 testing.expect_value(t,len(fixture.fr.placed),0)
}

@(test)
scatter_load_holds_mesh_dependencies_and_unload_releases_them :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 files:=make(map[string][]byte,context.temp_allocator)
 files["scatters/test.json"]=transmute([]byte)string(`{"meshes":[{"mesh":"mesh/tree","points":[[1,0,0,0,1]]}]}`)
 files["meshes/tree.glb"]=triangle_glb(TRIANGLE_PRIMITIVES)
 dir:=temp_assets_dir(t,files)
 defer os.remove_all(dir)
 table:Mesh_Table
 mesh_table_init(&table,16,context.allocator,context.allocator)
 defer mesh_table_destroy(&table)
 p:Packs
 packs_init(&p,dir,context.allocator)
 defer packs_destroy(&p)
 skies:Sky_Table; images:Image_Table; audio:Audio
 packs_attach(&p,&table,&skies,&images,&audio,context.allocator)
 testing.expect(t,pack_request(&p,"forest",{"scatter/test"}))
 finished,_:=pack_upload_pass(&p,context.temp_allocator)
 testing.expect_value(t,len(finished),1)
 _,found:=scatter_find(&p,"scatter/test")
 testing.expect(t,found)
 id,loaded:=mesh_table_find(&table,"mesh/tree")
 testing.expect(t,loaded)
 testing.expect_value(t,p.mesh_refs[mesh_slot(id)],1)
 testing.expect(t,pack_request(&p,"forest2",{"scatter/test"}))
 again,_:=pack_upload_pass(&p,context.temp_allocator)
 testing.expect_value(t,len(again),1)
 testing.expect(t,pack_unload(&p,"forest"))
 _,loaded=mesh_table_find(&table,"mesh/tree")
 testing.expect(t,loaded)
 testing.expect(t,pack_unload(&p,"forest2"))
 _,loaded=mesh_table_find(&table,"mesh/tree")
 testing.expect(t,!loaded)
}

@(test)
scatter_rejects_nonpositive_scale_and_invalid_points :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 sources := []string{`{"meshes":[{"mesh":"primitive/cube","points":[[0,0,0,0,0]]}]}`,`{"meshes":[{"mesh":"prefab/tree","points":[]}]}`,`{"meshes":[{"mesh":"primitive/cube","points":[[0,0,0]]}]}`}
 for source in sources {
  _,reason:=scatter_parse(transmute([]byte)source,context.temp_allocator)
  testing.expect(t,reason!="")
 }
}
