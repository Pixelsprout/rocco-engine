#+test
package engine

import "core:testing"
import "core:os"
import "arenas"
import sg "../sokol-odin/sokol/gfx"

Scatter_Shadow_Proof :: struct { calls,points: int, buffer: sg.Buffer, mesh: ^Mesh, weight: f32 }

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

@(test)
scatter_lod_range_requires_points_at_bands_and_scale_edges :: proc(t: ^testing.T) {
 tiers:=[]Lod_Tier{{until=10},{until=100}}
 testing.expect_value(t,scatter_range_tier(tiers,2,8),0)
 testing.expect_value(t,scatter_range_tier(tiers,2,9),-1)
 testing.expect_value(t,scatter_range_tier(tiers,10,89),1)
 testing.expect_value(t,scatter_range_tier(tiers,99,101),-1)
 testing.expect_value(t,scatter_range_tier(tiers,101,120),2)
}

@(test)
scatter_lod_points_split_by_tier_fade_and_cull :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 table:Mesh_Table
 mesh_table_init(&table,32,context.allocator,context.allocator)
 defer mesh_table_destroy(&table)
 id,_:=lod_table_add(&table,"lod/test",{tiers=[]Lod_Tier{{mesh="primitive/cube",until=10},{mesh="primitive/sphere",until=30}}})
 p:Packs
 packs_init(&p,"missing",context.allocator)
 p.meshes=&table
 defer packs_destroy(&p)
 asset:=scatter_add(&p,"scatter/test",{points=[]Scatter_Point{{mesh="lod/test",pos={0,0,-5},scale=1},{mesh="lod/test",pos={0,0,-9.5},scale=1},{mesh="lod/test",pos={0,0,-15},scale=1},{mesh="lod/test",pos={0,0,-40},scale=1},{mesh="lod/test",pos={20,0,-5},scale=1}}})
 placement:=scatter_placement_build(&p,asset,POSE_IDENTITY,{1,1,1},{},128)
 defer scatter_placement_destroy(&placement,context.allocator)
 batches:=make([dynamic]Scatter_Batch,context.temp_allocator)
 for &group in placement.groups {append(&batches,Scatter_Batch{&placement,&group,Draw{mesh=id,casts_shadow=true}})}
 fr:=Frame_Render{packs=&p,scatter_batches=batches,stats={lod=make([]Lod_Counts,2,context.temp_allocator)}}
 camera:=Camera_Pose{eye={0,0,0},target={0,0,-1},up={0,1,0},fov_y=1.04719755}
 scatter_camera_prepare(&fr,{camera=camera,view_proj=scene_view_proj(camera,1)})
 frame_render_scatters(&fr,scene_view_proj(camera,1),.Colour)
 testing.expect_value(t,fr.stats.counts[.Scatter_Points],u64(3))
 testing.expect_value(t,fr.stats.counts[.Scatter_In_Band],u64(1))
 testing.expect_value(t,fr.stats.counts[.Scatter_Culled_Distance],u64(1))
 testing.expect_value(t,fr.stats.counts[.Scatter_Culled_Frustum],u64(1))
 testing.expect_value(t,len(fr.scatter_instances),4)
 testing.expect_value(t,fr.stats.lod[0].scatter_points,u64(2))
 testing.expect_value(t,fr.stats.lod[1].scatter_points,u64(2))
 for batch in fr.scatter_camera {testing.expect(t,batch.transient)}
 testing.expect(t,placement.groups[0].box.min.z < -40)
 fr.stats.counts[.Scatter_Points]=0
 for &count in fr.stats.lod {count.scatter_points=0}
 for &part in table.meshes[Primitive.Cube].parts {part.material.alpha_mode=.Blend}
 frame_render_scatters(&fr,scene_view_proj(camera,1),.Colour)
 testing.expect_value(t,fr.stats.lod[0].scatter_points,u64(0))
 testing.expect_value(t,fr.stats.lod[1].scatter_points,u64(2))
 testing.expect_value(t,fr.stats.counts[.Scatter_Points],u64(1))

 table.meshes[Primitive.Cube].box={{-3,-3,-3},{3,3,3}}
 scatter_camera_prepare(&fr,{camera=camera,view_proj=scene_view_proj(camera,1)})
 testing.expect_value(t,placement.groups[0].source_box.max.x,f32(3))
 testing.expect(t,placement.groups[0].box.min.z<=-43)

}

@(test)
scatter_shadow_uses_persistent_range_outside_camera_and_finer_mesh :: proc(t: ^testing.T) {
 defer free_all(context.temp_allocator)
 table:Mesh_Table
 mesh_table_init(&table,32,context.allocator,context.allocator)
 defer mesh_table_destroy(&table)
 bake:Lod_Impostor
 id,_:=lod_table_add(&table,"lod/shadow",{tiers=[]Lod_Tier{{mesh="primitive/cube",until=10},{mesh="primitive/sphere",until=20},{impostor=&bake,until=100}}})
 p:Packs
 packs_init(&p,"missing",context.allocator)
 p.meshes=&table
 defer packs_destroy(&p)
 group:=Scatter_Group{mesh=id,first=1,count=2,box={{-0.5,-0.5,-0.5},{0.5,0.5,0.5}},shadow_count=1,max_scale=2,min_scale=1}
 placement:=Scatter_Placement{buffer={id=71},instances=make([]Surface_Instance,3,context.temp_allocator),shadow_ranges={Scatter_Shadow_Range{first=1,count=2,box=group.box}}}
 batches:=make([dynamic]Scatter_Batch,context.temp_allocator)
 append(&batches,Scatter_Batch{&placement,&group,Draw{mesh=id,casts_shadow=true}})
 proof:Scatter_Shadow_Proof
 fr:=Frame_Render{packs=&p,scatter_batches=batches,scatter_transient={buffer={id=999}},stats={lod=make([]Lod_Counts,3,context.temp_allocator)},submits={ctx=&proof,submit_scatter=proc(ctx:rawptr,pass:Surface_Pass,mesh:^Mesh,part:^Mesh_Part,pipeline:Mesh_Pipeline,view:Mat4,fs:Fs_Params,buffer:sg.Buffer,first:int,instances:[]Surface_Instance){
  proof:=(^Scatter_Shadow_Proof)(ctx)
  proof.calls+=1;proof.points=len(instances);proof.buffer=buffer;proof.mesh=mesh;proof.weight=fs.environment_params.w
 }}}
 frame_render_scatters(&fr,mat4_identity(),.Shadow,60,2)
 testing.expect(t,proof.calls>0)
 testing.expect_value(t,proof.points,2)
 testing.expect_value(t,proof.buffer.id,u32(71))
 testing.expect(t,proof.mesh==&table.meshes[Primitive.Sphere])
 testing.expect_value(t,proof.weight,f32(0))
 testing.expect_value(t,fr.stats.lod[1].scatter_casters[2],u64(2))
 testing.expect(t,fr.stats.lod[1].scatter_triangles[2]>0)
}

@(test)
scatter_lod_stages_one_hundred_thousand_fades_within_frame_arena :: proc(t:^testing.T) {
 table:Mesh_Table
 mesh_table_init(&table,32,context.allocator,context.allocator)
 defer mesh_table_destroy(&table)
 id,_:=lod_table_add(&table,"lod/stress",{tiers=[]Lod_Tier{{mesh="primitive/cube",until=10},{mesh="primitive/sphere",until=30}}})
 p:Packs
 packs_init(&p,"missing",context.allocator)
 p.meshes=&table
 defer packs_destroy(&p)
 instances:=make([]Surface_Instance,50_000,context.allocator)
 defer delete(instances)
 transform:=Draw_Transform{position={0,0,-9.5},scale={1,1,1},rotation=1,scale_rotation=1}
 for &instance in instances {instance=surface_instance({model=draw_model_matrix(transform),normal_model=draw_normal_matrix(transform)},{1,1,1,1})}
 placement:=Scatter_Placement{instances=instances}
 box:=Box{{-0.5,-0.5,-10},{0.5,0.5,-9}}
 groups:=[2]Scatter_Group{{mesh=id,count=len(instances),box=box,min_scale=1,max_scale=1},{mesh=id,count=len(instances),box=box,min_scale=1,max_scale=1}}
 batches:=make([dynamic]Scatter_Batch,context.allocator)
 defer delete(batches)
 for &group in groups {append(&batches,Scatter_Batch{&placement,&group,Draw{mesh=id}})}
 fr:=Frame_Render{packs=&p,scatter_batches=batches,stats={lod=make([]Lod_Counts,2,context.allocator)},scatter_instances=make([dynamic]Surface_Instance,context.allocator)}
 defer delete(fr.stats.lod)
 defer delete(fr.scatter_instances)
 arena:arenas.Arena
 testing.expect_value(t,arenas.init_static(&arena,64*1024*1024),nil)
 defer arenas.destroy(&arena)
 context.temp_allocator=arenas.allocator(&arena)
 camera:=Camera_Pose{target={0,0,-1},up={0,1,0},fov_y=1.04719755}
 scatter_camera_prepare(&fr,{camera=camera,view_proj=scene_view_proj(camera,1)})
 testing.expect_value(t,len(fr.scatter_instances),200_000)
 testing.expect_value(t, len(fr.scatter_camera), 2)
 testing.expect_value(t, fr.stats.counts[.Scatter_In_Band], u64(100_000))
 testing.expect_value(t, fr.scatter_camera[1].first, 100_000)
}

@(test)
scatter_fade_batches_keep_trees_from_every_square :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	meshes: Mesh_Table
	mesh_table_init(&meshes, 32, context.allocator, context.allocator)
	defer mesh_table_destroy(&meshes)
	lod, _ := lod_table_add(&meshes, "lod/fade", {
		tiers = []Lod_Tier{{mesh = "primitive/cube", until = 10}, {mesh = "primitive/sphere", until = 30}},
	})
	packs: Packs
	packs_init(&packs, "missing-scatter-assets", context.allocator)
	packs.meshes = &meshes
	defer packs_destroy(&packs)

	// Each square has points in all sixteen fade levels, so separate submits
	// for each square would exceed the per-pass limit.
	instances: [16]Surface_Instance
	for &instance, index in instances {
		distance := 10 - f32(index + 1) / 16
		instance = surface_instance({model = mat4_translate({0, 0, -distance}), normal_model = mat4_identity()}, {1, 1, 1, 1})
	}
	other_instances := instances
	for &instance in other_instances {
		instance.tint = {0, 0, 1, 1}
	}
	placement := Scatter_Placement{instances = instances[:]}
	other := Scatter_Placement{instances = other_instances[:]}
	groups: [130]Scatter_Group
	batches := make([dynamic]Scatter_Batch, context.temp_allocator)
	for &group, index in groups {
		group = {mesh = lod, count = len(instances), box = {{-0.5, -0.5, -10.5}, {0.5, 0.5, -8.5}}, min_scale = 1, max_scale = 1}
		append(&batches, Scatter_Batch{&placement if index % 2 == 0 else &other, &group, Draw{mesh = lod}})
	}
	stats: [2]Lod_Counts
	fr := Frame_Render{packs = &packs, scatter_batches = batches, stats = {lod = stats[:]}}
	camera := Camera_Pose{target = {0, 0, -1}, up = {0, 1, 0}, fov_y = 1.04719755}
	view := scene_view_proj(camera, 1)
	scatter_camera_prepare(&fr, {camera = camera, view_proj = view})
	frame_render_scatters(&fr, view, .Colour)

	points := u64(len(groups) * len(instances))
	testing.expect_value(t, fr.stats.counts[.Scatter_Points], points)
	testing.expect_value(t, fr.stats.lod[0].scatter_points, points)
	testing.expect_value(t, fr.stats.lod[1].scatter_points, points)
	for batch in fr.scatter_camera {
		tint := [4]f32{1, 1, 1, 1} if batch.source.placement == &placement else [4]f32{0, 0, 1, 1}
		for instance in fr.scatter_instances[batch.first:batch.first + batch.count] {
			testing.expect_value(t, instance.tint, tint)
		}
	}
}

@(test)
scatter_shadow_culls_outside_ranges_within_a_square :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	meshes: Mesh_Table
	mesh_table_init(&meshes, 16, context.allocator, context.allocator)
	defer mesh_table_destroy(&meshes)
	packs: Packs
	packs_init(&packs, "missing-scatter-assets", context.allocator)
	packs.meshes = &meshes
	defer packs_destroy(&packs)
	asset := scatter_add(&packs, "scatter/two-trees", {points = []Scatter_Point{
		{mesh = "primitive/cube", pos = {0, 0, 0.5}, scale = 1},
		{mesh = "primitive/cube", pos = {60, 0, 0.5}, scale = 1},
	}})
	placement := scatter_placement_build(&packs, asset, POSE_IDENTITY, {1, 1, 1}, {}, 128)
	defer scatter_placement_destroy(&placement, context.allocator)
	testing.expect_value(t, len(placement.groups), 1)
	batches := make([dynamic]Scatter_Batch, context.temp_allocator)
	append(&batches, Scatter_Batch{&placement, &placement.groups[0], Draw{casts_shadow = true}})
	stats: [1]Lod_Counts
	fr := Frame_Render{packs = &packs, scatter_batches = batches, stats = {lod = stats[:]}}
	frame_render_scatters(&fr, mat4_identity(), .Shadow)
	testing.expect_value(t, fr.stats.lod[0].scatter_casters[0], u64(1))
}

@(test)
scatter_transient_upload_waits_for_first_pass :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	f: Frame_Fixture
	frame_fixture_init(&f)
	defer frame_fixture_destroy(&f)
	p: Packs
	packs_init(&p, "missing-scatter-assets", context.allocator)
	p.meshes = &f.meshes
	defer packs_destroy(&p)
	f.fr.packs = &p
	lod_table_add(&f.meshes, "lod/tree", {tiers = []Lod_Tier{{mesh = "primitive/cube", until = 10}, {mesh = "primitive/sphere", until = 30}}})
	id := scatter_add(&p, "scatter/test", {points = []Scatter_Point{{mesh = "lod/tree", pos = {0, 0, -9.5}, scale = 1}}})
	node := Node{tag = .Scatter, payload = {scatter = {id = 71, scatter = id, rot = {w = 1}, tint = {1, 1, 1}, casts_shadow = true}}}
	f.fr.submits.upload_clusters = proc(ctx: rawptr, clusters: Cluster_Frame) {
		r := (^Recorder)(ctx)
		r.cluster_uploads += 1
		if len(r.passes) != 1 || r.pass_ends != 0 { r.early_uploads += 1 }
	}
	f.fr.submits.upload_scatter = proc(ctx: rawptr, slot: ^Instance_Slot, instances: []Surface_Instance) -> bool {
		r := (^Recorder)(ctx)
		r.scatter_uploads += 1
		if len(r.passes) == 0 || r.passes[len(r.passes)-1].pass != .Main || r.lights_calls != 0 { r.early_uploads += 1 }
		return true
	}
	for frame in 0 ..< 4 {
		nodes := make([dynamic]Node, context.temp_allocator)
		if frame % 2 == 0 { append(&nodes, ..light_nodes({light_sun({y = -1}, {r = 1})})) }
		append(&nodes, node)
		scene := scene_lit(nil, nil)
		scene.nodes = roc_list_view(nodes[:])
		frame_fixture_draw(&f, scene, scene, 0)
		testing.expect_value(t, f.rec.passes[0].pass, Pass.Shadow if frame % 2 == 0 else Pass.Main)
		testing.expect_value(t, f.rec.cluster_uploads, frame + 1)
		testing.expect_value(t, f.rec.scatter_uploads, frame + 1)
		testing.expect_value(t, f.rec.early_uploads, 0)
	}
}
