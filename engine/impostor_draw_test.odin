#+test
package engine

import "core:testing"
import sg "../sokol-odin/sokol/gfx"

Impostor_Observed :: struct {count:int,weights:[3]f32,tint,glow:[4]f32,options:^Lod_Impostor}

@(test)
test_ready_impostor_pick_fallback_and_shadow_source_permission :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 table:Mesh_Table
 mesh_table_init(&table,16,context.allocator,context.allocator)
 defer mesh_table_destroy(&table)
 atlas:=Impostor_Atlas{ready=true}
 options:=Lod_Impostor{atlas=&atlas}
 tiers:=[]Lod_Tier{{mesh="primitive/cube",until=10},{impostor=&options,until=100}}
 mesh,imp,index:=lod_camera_pick(&table,tiers,20)
 testing.expect(t,mesh==nil && imp==&options && index==1)
 atlas.ready=false
 mesh,imp,index=lod_camera_pick(&table,tiers,20)
 testing.expect(t,mesh==&table.meshes[Primitive.Cube] && imp==nil && index==0)
 atlas.ready=true
 mesh,imp,index=lod_camera_pick(&table,tiers,100)
 testing.expect(t,mesh==nil && imp==nil && index == -1)
 options.atlas=nil
 id,_:=lod_table_add(&table,"lod/test",{tiers=tiers})
 set,_:=mesh_lookup(&table,id)
 fr:=Frame_Render{lod_meshes=&table}
 placed:=[]Placed{{lod=set,impostor=&options,mesh=&table.meshes[Primitive.Cube],source_draw={casts_shadow=true},transform={scale={1,1,1}}}}
 shadow:=lod_shadow_placed(&fr,placed,{camera={fov_y=1.04719755}},20,0)
 testing.expect(t,shadow[0].impostor==nil && shadow[0].shadow_count>0)
}

@(test)
test_impostor_fade_pairs_ready_atlas_with_mesh :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 table:Mesh_Table
 mesh_table_init(&table,16,context.allocator,context.allocator)
 defer mesh_table_destroy(&table)
 options:=Lod_Impostor{atlas=new(Impostor_Atlas,context.allocator)}
 options.atlas.ready=true
 id,_:=lod_table_add(&table,"lod/fade-impostor",{tiers=[]Lod_Tier{{mesh="primitive/sphere",until=10},{impostor=&options,until=100}}})
 set,_:=mesh_lookup(&table,id)
 fr:=Frame_Render{lod_meshes=&table,placed=make([dynamic]Placed,context.temp_allocator)}
 append(&fr.placed,Placed{lod=set,lod_tier=0,lod_scaled_distance=9.5,mesh=&table.meshes[Primitive.Sphere],transform={scale={1,1,1}},source_draw={casts_shadow=true}})
 lod_camera_fades(&fr,{})
 testing.expect_value(t,len(fr.placed),2)
 testing.expect(t,fr.placed[0].impostor==nil && fr.placed[1].impostor==set.lod.tiers[1].impostor)
 testing.expect_value(t,fr.placed[0].lod_weight,f32(0.5))
 testing.expect_value(t,fr.placed[1].lod_weight,f32(-0.5))
}

@(test)
test_impostor_draws_without_resident_mesh_tiers :: proc(t: ^testing.T) {
 f:Frame_Fixture
 frame_fixture_init(&f)
 defer frame_fixture_destroy(&f)
 atlas:=new(Impostor_Atlas,context.allocator)
 atlas^={ready=true,center={0,0,0},radius=1}
 options:=Lod_Impostor{atlas=atlas}
 id,_:=lod_table_add(&f.meshes,"lod/impostor-only",{tiers=[]Lod_Tier{{mesh="mesh/not-resident",until=1},{impostor=&options,until=100}}})
 scene:=scene_lit({{id=90,mesh=id,scale={1,1,1},rot=IDENTITY,casts_shadow=true,material={surface={tag=.Surface}}}},nil)
 frame_fixture_draw(&f,scene,scene,0)
 testing.expect_value(t,len(f.fr.placed),1)
 testing.expect(t,f.fr.placed[0].impostor!=nil && !f.fr.placed[0].lod_hidden)
 testing.expect_value(t,f.fr.placed[0].shadow_count,0)
}

@(test)
test_impostor_submission_keeps_tint_glow_and_pass_coverage :: proc(t:^testing.T) {
 observed:Impostor_Observed
 options:Lod_Impostor
 placed:=[]Placed{{impostor=&options,camera_visible=true,selected=true,lod_weight=0.5,tint={r=0.2,g=0.3,b=0.4},glow={r=1,g=2,b=3},transform={scale={1,1,1}}}}
 draws:=[]Draw_Params{{p=&placed[0]}}
 fr:=Frame_Render{submits={ctx=&observed,submit_impostor=impostor_observe}}
 frame_render_impostors(&fr,draws,mat4_identity(),.Main)
 frame_render_impostors(&fr,draws,mat4_identity(),.Scene_Depth)
 frame_render_impostors(&fr,draws,mat4_identity(),.Selection)
 frame_render_impostors(&fr,draws,mat4_identity(),.Shadow)
 testing.expect_value(t,observed.count,3)
 testing.expect_value(t,observed.weights,[3]f32{0.5,0.5,0})
 testing.expect_value(t,observed.tint,[4]f32{0.2,0.3,0.4,1})
 testing.expect_value(t,observed.glow,[4]f32{1,2,3,0})
 testing.expect(t,observed.options==&options)
}

impostor_observe :: proc(ctx:rawptr,pass:Pass,options:^Lod_Impostor,model,normal,view_proj:Mat4,tint,glow:[4]f32,weight:f32,buffer:sg.Buffer,first,count:int) {
 observed:=(^Impostor_Observed)(ctx)
 observed.weights[observed.count]=weight
 observed.count+=1
 observed.tint=tint;observed.glow=glow;observed.options=options
}
