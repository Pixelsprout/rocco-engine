package engine

import sg "../sokol-odin/sokol/gfx"
import "core:encoding/json"
import "core:math"
import "core:fmt"
import "core:math/linalg"
import "core:mem"
import "core:slice"
import "core:strings"

SCATTER_PREFIX :: "scatter/"
SCATTER_UPLOAD_POINTS :: 8192
SCATTER_SHADOW_CELL :: 16.0
SCATTER_BATCH_LIMIT :: 4096
SCATTER_PLACEMENT_LIMIT :: 256
SCATTER_UNIFORM_SLOTS :: SCATTER_BATCH_LIMIT * 6 * (MAX_CASCADES + 2)

Scatter_Point :: struct { mesh: string, pos: [3]f32, yaw, scale: f32 }
Scatter_Data :: struct { points: []Scatter_Point }
Scatter_Sorted_Point :: struct { point: Scatter_Point, column, row, shadow_column, shadow_row: i32 }
Scatter_Asset :: struct { name: string, data: Scatter_Data, refs: int, live: bool, base: Scatter_Placement }
Scatter_Group :: struct {
	mesh: u32,
	column, row: i32,
	first, count: int,
	box, source_box, shadow_source_box: Box,
	shadow_first, shadow_count: int,
	min_scale, max_scale: f32,
}
Scatter_Shadow_Range :: struct { first, count: int, box: Box }
Scatter_Placement :: struct {
 allocator: mem.Allocator,
 failed: bool,
 borrowed: bool,
 asset: u32,
 pose: Pose,
 tint, glow: Rgb,
 cell: f32,
 instances: []Surface_Instance,
 groups: []Scatter_Group,
 shadow_ranges: []Scatter_Shadow_Range,
 buffer: sg.Buffer,
 uploaded: int,
}
Scatter_Cache :: struct { id: u64, active, pending: Scatter_Placement, used: u64 }
Scatter_Point_Pick :: struct {
	instance: ^Surface_Instance,
	batch: int,
}

Scatter_Camera_Key :: struct {
	placement: ^Scatter_Placement,
	lod: u32,
	tier: int,
	weight: f32,
}

Scatter_Camera_Batch :: struct { source: Scatter_Batch, mesh: ^Mesh, impostor: ^Lod_Impostor, tier, first, count: int, weight: f32, transient: bool }

Scatter_Batch :: struct { placement: ^Scatter_Placement, group: ^Scatter_Group, draw: Draw }

scatter_parse :: proc(bytes: []byte, allocator: mem.Allocator) -> (data: Scatter_Data, reason: string) {
 value, err := json.parse(bytes, parse_integers=true, allocator=allocator)
 if err != nil { return {}, "invalid Scatter JSON" }
 root, object := value.(json.Object)
 if !object { return {}, "Scatter needs an object" }
 meshes, array := root["meshes"].(json.Array)
 if !array { return {}, "Scatter needs meshes" }
 points := make([dynamic]Scatter_Point, allocator)
 for entry in meshes {
  mesh, ok := entry.(json.Object)
  if !ok { return {}, "Scatter mesh needs an object" }
  name, named := mesh["mesh"].(json.String)
  if !named || !(strings.has_prefix(name,MESH_PREFIX) || strings.has_prefix(name,PRIMITIVE_PREFIX) || strings.has_prefix(name,LOD_PREFIX)) { return {}, "Scatter mesh needs a mesh or LOD name" }
  values, listed := mesh["points"].(json.Array)
  if !listed { return {}, "Scatter mesh needs points" }
  for point in values {
   numbers: [5]f32
   if !prefab_file_numbers(point,numbers[:]) || numbers[4] <= 0 { return {}, "Scatter points need five finite numbers and positive scale" }
   append(&points,Scatter_Point{string(name),{numbers[0],numbers[1],numbers[2]},numbers[3],numbers[4]})
  }
 }
 return {points[:]}, ""
}

scatter_sorted :: proc(data: Scatter_Data, pose: Pose, cell: f32, allocator: mem.Allocator) -> []Scatter_Sorted_Point {
 result := make([]Scatter_Sorted_Point,len(data.points),allocator)
 shadow_cell := min(cell, SCATTER_SHADOW_CELL)
 for point,i in data.points {
  point := point
  point.pos = pose.pos + linalg.quaternion128_mul_vector3(pose.rot,point.pos)
  result[i] = {
   point,
   i32(math.floor(point.pos.x / cell)),
   i32(math.floor(point.pos.z / cell)),
   i32(math.floor(point.pos.x / shadow_cell)),
   i32(math.floor(point.pos.z / shadow_cell)),
  }
 }
 slice.stable_sort_by(result,proc(a,b: Scatter_Sorted_Point)->bool {
  if a.row != b.row { return a.row < b.row }
  if a.column != b.column { return a.column < b.column }
  if a.point.mesh != b.point.mesh { return a.point.mesh < b.point.mesh }
  if a.shadow_row != b.shadow_row { return a.shadow_row < b.shadow_row }
  return a.shadow_column < b.shadow_column
 })
 return result
}

scatter_find :: proc(p: ^Packs,name: string)->(u32,bool) {
 for asset,i in p.scatters { if asset.live && asset.name == name { return u32(i+1),true } }
 return 0,false
}

scatter_add :: proc(p: ^Packs,name: string,data: Scatter_Data)->u32 {
 asset := Scatter_Asset{name=strings.clone(name,p.allocator),live=true}
 asset.data.points=make([]Scatter_Point,len(data.points),p.allocator)
 for point,i in data.points { asset.data.points[i]=point; asset.data.points[i].mesh=strings.clone(point.mesh,p.allocator) }
 append(&p.scatters,asset)
 return u32(len(p.scatters))
}

scatter_asset_destroy :: proc(p: ^Packs,asset: ^Scatter_Asset) {
 scatter_placement_destroy(&asset.base,p.allocator)
 for point in asset.data.points { delete(point.mesh,p.allocator) }
 delete(asset.data.points,p.allocator)
 delete(asset.name,p.allocator)
 asset^={}
}

scatter_placement_destroy :: proc(placement: ^Scatter_Placement,allocator: mem.Allocator) {
 allocator := allocator
 if placement.allocator.procedure!=nil { allocator=placement.allocator }
 if placement.borrowed { placement^={}; return }
 if placement.buffer.id != 0 { sg.destroy_buffer(placement.buffer) }
 delete(placement.instances,allocator)
 delete(placement.groups,allocator)
 delete(placement.shadow_ranges, allocator)
 placement^={}
}

scatter_placement_build :: proc(p: ^Packs,asset: u32,pose: Pose,tint,glow: Rgb,cell: f32)->Scatter_Placement {
 result := Scatter_Placement{allocator=p.allocator,asset=asset,pose=pose,tint=tint,glow=glow,cell=cell}
 sorted := scatter_sorted(p.scatters[asset-1].data,pose,cell,context.temp_allocator)
 result.instances=make([]Surface_Instance,len(sorted),p.allocator)
 groups := make([dynamic]Scatter_Group, p.allocator)
 ranges := make([dynamic]Scatter_Shadow_Range, p.allocator)
 previous: Scatter_Sorted_Point
 count := 0
 for each in sorted {
  point := each.point
  mesh_id, found := mesh_table_find(p.meshes, point.mesh)
  if !found { continue }
  mesh, live := mesh_lookup(p.meshes, mesh_id)
  if !live || mesh_skinned(mesh) { continue }
  rotation := pose.rot * quaternion(x=0,z=0,y=math.sin(point.yaw*0.5),w=math.cos(point.yaw*0.5))
  x := Draw_Transform{position=point.pos,rotation=rotation,scale={point.scale,point.scale,point.scale},scale_rotation=1}
  model := draw_model_matrix(x)
  i := count
  count += 1
  result.instances[i] = surface_instance({model=model,normal_model=draw_normal_matrix(x)},{tint.r,tint.g,tint.b,1})
  new_group := len(groups) == 0 || previous.column != each.column || previous.row != each.row || previous.point.mesh != point.mesh
  if new_group {
   camera_box, shadow_box := scatter_source_boxes(p.meshes, mesh)
   append(&groups, Scatter_Group{
    mesh = mesh_id, column = each.column, row = each.row, first = i, shadow_first = len(ranges),
    source_box = camera_box, shadow_source_box = shadow_box,
    min_scale = point.scale, max_scale = point.scale,
   })
  }
  group := &groups[len(groups)-1]
  box := box_transform(group.source_box, model)
  group.box = scatter_box_union(group.box, box) if group.count > 0 else box
  group.count += 1
  group.min_scale = min(group.min_scale, point.scale)
  group.max_scale = max(group.max_scale, point.scale)
  if new_group || previous.shadow_column != each.shadow_column || previous.shadow_row != each.shadow_row {
   append(&ranges, Scatter_Shadow_Range{first = i})
   group.shadow_count += 1
  }
  shadow := &ranges[len(ranges)-1]
  box = box_transform(group.shadow_source_box, model)
  shadow.box = scatter_box_union(shadow.box, box) if shadow.count > 0 else box
  shadow.count += 1
  previous = each
 }
 result.instances = result.instances[:count]
 result.groups = groups[:]
 result.shadow_ranges = ranges[:]
 return result
}

scatter_placement_upload :: proc(placement: ^Scatter_Placement)->(bytes: int,done: bool) {
 if len(placement.instances)==0 { return 0,true }
 if placement.buffer.id==0 {
  placement.buffer=sg.make_buffer({size=uint(len(placement.instances)*size_of(Surface_Instance)),usage={vertex_buffer=true,write_unsealed=true},label="Scatter instances"})
  if !scatter_buffer_writable(sg.query_buffer_state(placement.buffer)) { placement.failed=true; return 0,true }
 }
 end := min(placement.uploaded+SCATTER_UPLOAD_POINTS,len(placement.instances))
 data := placement.instances[placement.uploaded:end]
 sg.write_buffer_unsealed({dst={buffer=placement.buffer,offset=uint(placement.uploaded*size_of(Surface_Instance))},src={data={ptr=raw_data(data),size=uint(len(data)*size_of(Surface_Instance))}}})
 bytes=len(data)*size_of(Surface_Instance)
 placement.uploaded=end
 if end==len(placement.instances) { sg.seal_buffer(placement.buffer); return bytes,true }
 return bytes,false
}

scatter_dir :: proc(p: ^Packs)->string { return fmt.tprintf("%v/scatters",strings.trim_suffix(p.mesh_dir,"/meshes")) }

scatter_visit :: proc(fr: ^Frame_Render,node: ^Scatter_Node,parent: ^Walk_Parent) {
 p := fr.packs
 if p==nil || node.scatter==0 || int(node.scatter)>len(p.scatters) || !p.scatters[node.scatter-1].live { return }
 pose := pose_under(parent.id.grouped,parent.scene_world,pose_of(node.pos,node.rot))
 cell := f32(128)
 if size,found:=p.scatter_cells[node.id]; found { cell=size }
 cache: ^Scatter_Cache
 for each in fr.scatter_cache { if each.id==node.id && each.used!=fr.scatter_frame { cache=each; break } }
 if cache==nil && len(fr.scatter_cache)>=SCATTER_PLACEMENT_LIMIT { pack_log_asset(p,"scatter_placement_reserve","Scatter placement reserve exhausted"); return }
 if cache==nil { cache=new(Scatter_Cache,fr.allocator); cache.id=node.id; append(&fr.scatter_cache,cache) }
 cache.used=fr.scatter_frame
 target := &cache.pending
 current := &cache.active
 if target.asset!=0 && !(target.asset==node.scatter && target.pose==pose && target.tint==node.tint && target.glow==node.glow && target.cell==cell) { scatter_placement_destroy(target,p.allocator) }
 if target.asset==0 && !(current.asset==node.scatter && current.pose==pose && current.tint==node.tint && current.glow==node.glow && current.cell==cell) {
  // Identity placements share the asset buffer; only replacements own their copy.
  if pose==POSE_IDENTITY && node.tint==(Rgb{1,1,1}) && node.glow==(Rgb{}) && cell==128 && p.scatters[node.scatter-1].base.asset!=0 {
   target^=p.scatters[node.scatter-1].base; target.borrowed=true
  } else { target^=scatter_placement_build(p,node.scatter,pose,node.tint,node.glow,cell) }
 }
 if target.asset!=0 {
  bytes,done := 0,true
  if fr.submits.submit_scatter!=nil && !target.borrowed { bytes,done=scatter_placement_upload(target) }
  fr.stats.counts[.Scatter_Upload_Bytes]+=u64(bytes)
  if target.failed {
   if "scatter_buffer_failure" not_in p.logged_assets { pack_log_asset(p,"scatter_buffer_failure","Scatter GPU buffer allocation failed; the previous buffer stays") }
   scatter_placement_destroy(target,p.allocator)
  } else if done { scatter_placement_destroy(current,p.allocator); current^=target^; target^={} }
 }
 if current.asset==0 { return }
 draw := Draw{id=node.id,scale={1,1,1},rot={w=1},scale_rot={w=1},tint={1,1,1},glow=current.glow,casts_shadow=node.casts_shadow,material=node.material,shader_values=node.shader_values}
 for &group in current.groups {
  draw.mesh=group.mesh
  append(&fr.scatter_batches,Scatter_Batch{current,&group,draw})
 }
}

frame_render_scatters :: proc(fr: ^Frame_Render,view_proj: Mat4,pass: Surface_Pass,near: f32=0,cascade: int=0,fov: f32=math.PI/3) {
 if fr.packs==nil { return }
 batches:=fr.scatter_camera[:]
 if pass == .Shadow {
  shadows := make([dynamic]Scatter_Camera_Batch, context.temp_allocator)
  planes := frustum_from_matrix(view_proj)
  for source in fr.scatter_batches {
   group := source.group
   if !source.draw.casts_shadow || !frustum_contains_box(planes, group.box) { continue }
   mesh, ok := mesh_lookup(fr.packs.meshes, group.mesh)
   if !ok { continue }
   tier := 0
   if len(mesh.lod.tiers) > 0 {
    scale := group.max_scale
    mesh, tier = lod_pick(fr.packs.meshes, mesh.lod.tiers, lod_distance(near, {scale, scale, scale}, fov), true)
   }
   if mesh == nil { continue }
   for range in scatter_group_shadow_ranges(source) {
    if !frustum_contains_box(planes, range.box) { continue }
    last := len(shadows) - 1
    if last >= 0 && shadows[last].source.placement == source.placement && shadows[last].source.group == group && shadows[last].first + shadows[last].count == range.first {
     shadows[last].count += range.count
    } else {
     append(&shadows, Scatter_Camera_Batch{source = source, mesh = mesh, tier = tier, first = range.first, count = range.count})
    }
   }
  }
  batches = shadows[:]
 }
 submitted:=0
 for batch in batches {
  source:=batch.source
  buffer:=source.placement.buffer
  instances:=source.placement.instances
  if batch.transient {buffer=fr.scatter_transient.buffer;instances=fr.scatter_instances[:]}
  if batch.impostor!=nil {
   if batch.impostor.shader!="" {
    id,found:=shader_table_find(&fr.packs.shaders,batch.impostor.shader)
    shader,live:=shader_lookup(&fr.packs.shaders,id)
    if !found || !live || !shader_bool(shader_interface(shader)["instancing"]) {
     key:=fmt.tprintf("scatter_impostor_instancing/%v",batch.impostor.shader)
     if key not_in fr.packs.logged_assets {pack_log_asset(fr.packs,key,"a Scatter impostor Shader must permit instancing")};continue
    }
   }
   if submitted>=SCATTER_BATCH_LIMIT {scatter_reserve_warning(fr);return};submitted+=1
   if fr.submits.submit_impostor!=nil {fr.submits.submit_impostor(fr.submits.ctx,.Main if pass==.Colour else .Scene_Depth,batch.impostor,mat4_identity(),mat4_identity(),view_proj,{1,1,1,1},{source.draw.glow.r,source.draw.glow.g,source.draw.glow.b,0},batch.weight,buffer,batch.first,batch.count)}
   if pass==.Colour {scatter_count_drawn(fr,batch)}
   continue
  }
  mesh:=batch.mesh
  draw:=source.draw
  drawn:=false
  for &part in lod_resolve_parts(fr.packs,&draw,mesh,fr.scatter_values,fr.render_time) {
   if part.material.alpha_mode==.Blend {
    key:=fmt.tprintf("scatter_blend/%v",mesh.name)
    if key not_in fr.packs.logged_assets {pack_log_asset(fr.packs,key,"a Scatter Blend part draws nothing")};continue
   }
   if part.surface!=nil && !shader_bool(shader_interface(part.surface.shader)["instancing"]) {
    key:=fmt.tprintf("scatter_instancing/%v",mesh.name)
    if key not_in fr.packs.logged_assets {pack_log_asset(fr.packs,key,"a Scatter Surface must permit instancing")};continue
   }
   pipeline,valid:=part_pipeline(part.material)
   if !valid {continue}
   material:=part.material
   if batch.weight!=0 && material.alpha_mode==.Opaque {pipeline=.Mask;part.material.alpha_cutoff=0}
   fs:=frame_render_part_params(Fs_Params{tint={1,1,1,1},glow={draw.glow.r,draw.glow.g,draw.glow.b,0},environment_params={0,0,0,batch.weight}},&part)
   if submitted>=SCATTER_BATCH_LIMIT {scatter_reserve_warning(fr);return};submitted+=1
   drawn=true
   if pass==.Shadow && batch.tier<len(fr.stats.lod) {fr.stats.lod[batch.tier].scatter_triangles[cascade]+=u64(part.count/3*batch.count)}
   if fr.submits.submit_scatter!=nil {fr.submits.submit_scatter(fr.submits.ctx,pass,mesh,&part,pipeline,view_proj,fs,buffer,batch.first,instances[batch.first:batch.first+batch.count])}
  }
  if pass==.Colour && drawn {scatter_count_drawn(fr,batch)}
  if pass==.Shadow && drawn && batch.tier<len(fr.stats.lod) {fr.stats.lod[batch.tier].scatter_casters[cascade]+=u64(batch.count)}
 }
}

scatter_count_drawn :: proc(fr:^Frame_Render,batch:Scatter_Camera_Batch) {
 if batch.weight>=0 {fr.stats.counts[.Scatter_Points]+=u64(batch.count)}
 source,_:=mesh_lookup(fr.packs.meshes,batch.source.group.mesh)
 if source!=nil && len(source.lod.tiers)>0 {fr.stats.lod[batch.tier].scatter_points+=u64(batch.count)}
}

@(private = "file")
scatter_source_boxes :: proc(table: ^Mesh_Table, mesh: ^Mesh) -> (camera, shadow: Box) {
 camera, shadow = mesh.box, mesh.box
 for tier in mesh.lod.tiers {
  if tier.impostor != nil {
   atlas := tier.impostor.atlas
   if atlas != nil && atlas.radius > 0 {
    camera = scatter_box_union(camera, {atlas.center - atlas.radius, atlas.center + atlas.radius})
   }
  } else if id, found := mesh_table_find(table, tier.mesh); found {
   if m, ok := mesh_lookup(table, id); ok { shadow = scatter_box_union(shadow, m.box) }
  }
 }
 camera = scatter_box_union(camera, shadow)
 return
}

@(private = "file")
scatter_box_union :: proc(a, b: Box) -> Box {
 return {linalg.min(a.min, b.min), linalg.max(a.max, b.max)}
}

@(private = "file")
scatter_group_shadow_ranges :: proc(batch: Scatter_Batch) -> []Scatter_Shadow_Range {
 first := batch.group.shadow_first
 return batch.placement.shadow_ranges[first:first + batch.group.shadow_count]
}

@(private = "file")
scatter_range_bounds :: proc(geometry: Box, instances: []Surface_Instance) -> Box {
 box := Box{{max(f32), max(f32), max(f32)}, {-max(f32), -max(f32), -max(f32)}}
 for instance in instances {
  box = scatter_box_union(box, box_transform(geometry, scatter_model(instance)))
 }
 return box
}

@(private = "file")
scatter_model :: #force_inline proc(instance: Surface_Instance) -> (model: Mat4) {
 for c in 0..<4 { for r in 0..<4 { model[r,c] = instance.model[c][r] } }
 return
}

scatter_reserve_warning :: proc(fr:^Frame_Render) {
 if "scatter_uniform_reserve" not_in fr.packs.logged_assets {pack_log_asset(fr.packs,"scatter_uniform_reserve","Scatter uniform reserve exhausted")}
}

scatter_range_tier :: proc(tiers: []Lod_Tier,near,far: f32)->int {
 for tier,i in tiers {
  if near<tier.until {
   start:=max(tier.until*0.9,tiers[i-1].until if i>0 else 0)
   return i if far<start else -1
  }
 }
 return len(tiers)
}

scatter_camera_prepare :: proc(fr: ^Frame_Render, view: Frame_View) {
 fr.scatter_camera=make([dynamic]Scatter_Camera_Batch,context.temp_allocator)
 if fr.scatter_instances.allocator.procedure==nil {fr.scatter_instances=make([dynamic]Surface_Instance,context.temp_allocator)}
 clear(&fr.scatter_instances)
 staged := make([dynamic]Scatter_Point_Pick, context.temp_allocator)
 by_key := make(map[Scatter_Camera_Key]int, context.temp_allocator)
 planes:=frustum_from_matrix(view.view_proj)
 for source in fr.scatter_batches {
  group:=source.group
  mesh,ok:=mesh_lookup(fr.packs.meshes,group.mesh)
  if !ok {continue}
  camera_box, shadow_box := scatter_source_boxes(fr.packs.meshes, mesh)
  bounds := scatter_box_union(camera_box, group.source_box)
  if bounds != group.source_box {
   group.source_box = bounds
   group.box = scatter_range_bounds(bounds, source.placement.instances[group.first:group.first + group.count])
  }
  shadow_bounds := scatter_box_union(shadow_box, group.shadow_source_box)
  if shadow_bounds != group.shadow_source_box {
   group.shadow_source_box = shadow_bounds
   for &range in scatter_group_shadow_ranges(source) {
    range.box = scatter_range_bounds(shadow_bounds, source.placement.instances[range.first:range.first + range.count])
   }
  }
  if !frustum_contains_box(planes,group.box) {fr.stats.counts[.Scatter_Culled_Frustum]+=u64(group.count);continue}
  tiers:=mesh.lod.tiers
  if len(tiers)==0 {append(&fr.scatter_camera,Scatter_Camera_Batch{source=source,mesh=mesh,first=group.first,count=group.count});fr.stats.counts[.Scatter_Groups_Whole]+=1;continue}
  nearest,farthest:=f32(0),f32(0)
  for axis in 0..<3 {eye:=view.camera.eye[axis];nearest+=math.pow(max(group.box.min[axis]-eye,eye-group.box.max[axis],0),2);farthest+=math.pow(max(abs(group.box.min[axis]-eye),abs(group.box.max[axis]-eye)),2)}
  factor:=math.tan(view.camera.fov_y/2)/math.tan(f32(math.PI/6))
  whole:=scatter_range_tier(tiers,math.sqrt(nearest)/group.max_scale*factor,math.sqrt(farthest)/group.min_scale*factor)
  if whole==len(tiers) {fr.stats.counts[.Scatter_Culled_Distance]+=u64(group.count);continue}
  if whole>=0 {
   m,imp,tier:=lod_camera_pick(fr.packs.meshes,tiers,tiers[whole-1].until if whole>0 else 0)
   if m!=nil || imp!=nil {append(&fr.scatter_camera,Scatter_Camera_Batch{source=source,mesh=m,impostor=imp,tier=tier,first=group.first,count=group.count})}
   fr.stats.counts[.Scatter_Groups_Whole]+=1
   continue
  }
  fr.stats.counts[.Scatter_Groups_Per_Point]+=1
  box:=group.source_box
  for &instance in source.placement.instances[group.first:group.first+group.count] {
   scale:=linalg.length(instance.model[0].xyz)
   model := scatter_model(instance)
   center4:=model*[4]f32{(box.min.x+box.max.x)/2,(box.min.y+box.max.y)/2,(box.min.z+box.max.z)/2,1}
   center:=center4.xyz
   distance:=linalg.length(center-view.camera.eye)/scale*factor
   if distance>=tiers[len(tiers)-1].until {fr.stats.counts[.Scatter_Culled_Distance]+=1;continue}
   radius:=linalg.length(box.max-box.min)*scale/2
   visible:=true
   for plane in planes {if linalg.dot(plane.xyz,center)+plane.w < -radius*linalg.length(plane.xyz) {visible=false;break}}
   if !visible {fr.stats.counts[.Scatter_Culled_Frustum]+=1;continue}
   m,imp,tier:=lod_camera_pick(fr.packs.meshes,tiers,distance)
   if m==nil && imp==nil {continue}
   weight:=lod_fade_weight(tiers,tier,distance)
   coarse:^Mesh;coarse_imp:^Lod_Impostor;coarse_tier:=-1
   if weight!=0 && tier+1<len(tiers) {coarse,coarse_imp,coarse_tier=lod_camera_pick(fr.packs.meshes,tiers,tiers[tier].until);if coarse_tier!=tier+1 {weight=0}}
   if weight!=0 {fr.stats.counts[.Scatter_In_Band]+=1}
   scatter_stage_camera_point(fr, &staged, &by_key, &instance, {
    source = source, mesh = m, impostor = imp, tier = tier, weight = weight,
   })
   if weight != 0 && coarse_tier == tier + 1 {
    scatter_stage_camera_point(fr, &staged, &by_key, &instance, {
     source = source, mesh = coarse, impostor = coarse_imp, tier = coarse_tier, weight = -weight,
    })
   }
  }
 }
 if len(staged) > 0 {
  // Reserve one contiguous range per batch, then fill it from every square.
  offsets := make([]int, len(fr.scatter_camera), context.temp_allocator)
  first := 0
  for &batch, index in fr.scatter_camera {
   if !batch.transient { continue }
   batch.first = first
   offsets[index] = first
   first += batch.count
  }
  resize(&fr.scatter_instances, len(staged))
  for pick in staged {
   fr.scatter_instances[offsets[pick.batch]] = pick.instance^
   offsets[pick.batch] += 1
  }
 }
}

scatter_camera_upload :: proc(fr: ^Frame_Render) {
	if len(fr.scatter_instances) == 0 || fr.submits.upload_scatter == nil { return }
	if !fr.submits.upload_scatter(fr.submits.ctx, &fr.scatter_transient, fr.scatter_instances[:]) {
		if "scatter_transient_failure" not_in fr.packs.logged_assets {
			pack_log_asset(fr.packs, "scatter_transient_failure", "Scatter camera buffer allocation failed; per-point batches draw nothing")
		}
		for i := len(fr.scatter_camera) - 1; i >= 0; i -= 1 {
			if fr.scatter_camera[i].transient { ordered_remove(&fr.scatter_camera, i) }
		}
		return
	}
	fr.stats.counts[.Scatter_Upload_Bytes] += u64(len(fr.scatter_instances) * size_of(Surface_Instance))
}

renderer_upload_scatter :: proc(ctx: rawptr, slot: ^Instance_Slot, instances: []Surface_Instance) -> bool {
	if len(instances) > slot.capacity {
		if slot.buffer.id != 0 { sg.destroy_buffer(slot.buffer) }
		slot.capacity = instance_slot_capacity(slot.capacity, len(instances))
		slot.buffer = sg.make_buffer({
			size = uint(slot.capacity * size_of(Surface_Instance)),
			usage = {vertex_buffer = true, write_transient = true},
			label = "Scatter camera instances",
		})
		if sg.query_buffer_state(slot.buffer) != .VALID {
			sg.destroy_buffer(slot.buffer)
			slot^ = {}
			return false
		}
	}
	buffer_write(slot.buffer, instances)
	return true
}

@(private = "file")
scatter_stage_camera_point :: proc(
	fr: ^Frame_Render,
	staged: ^[dynamic]Scatter_Point_Pick,
	by_key: ^map[Scatter_Camera_Key]int,
	instance: ^Surface_Instance,
	batch: Scatter_Camera_Batch,
) {
	key := Scatter_Camera_Key{
		placement = batch.source.placement,
		lod = batch.source.group.mesh,
		tier = batch.tier,
		weight = batch.weight,
	}
	index, found := by_key^[key]
	if !found {
		index = len(fr.scatter_camera)
		by_key^[key] = index
		batch := batch
		batch.transient = true
		append(&fr.scatter_camera, batch)
	}
	fr.scatter_camera[index].count += 1
	append(staged, Scatter_Point_Pick{instance, index})
}

renderer_scatter :: proc(ctx: rawptr,pass: Surface_Pass,mesh: ^Mesh,part: ^Mesh_Part,pipeline: Mesh_Pipeline,view_proj: Mat4,fs: Fs_Params,buffer: sg.Buffer,first: int,instances: []Surface_Instance) {
 r:=(^Renderer)(ctx)
 previous_buffer,previous_offset:=r.instance_buffer,r.instance_offset
 r.instance_buffer,r.instance_offset=buffer,first*size_of(Surface_Instance)
 renderer_instances(ctx,pass,mesh,part,pipeline,view_proj,fs,instances)
 r.instance_buffer,r.instance_offset=previous_buffer,previous_offset
}

scatter_shadow_projection :: proc(fr: ^Frame_Render,to_light: [3]f32,placed: []Placed)->Mat4 {
 view:=light_view_of(to_light)
 lo:=[3]f32{max(f32),max(f32),max(f32)}; hi:=-lo
 for &p in placed { if p.shadow_count>0 { box:=light_box(view,p.model,placed_box(&p)); lo=linalg.min(lo,box.min); hi=linalg.max(hi,box.max) } }
 for batch in fr.scatter_batches { if batch.draw.casts_shadow { box:=box_transform(batch.group.box,view); lo=linalg.min(lo,box.min); hi=linalg.max(hi,box.max) } }
 if lo.x>hi.x { return mat4_identity() }
 lo=linalg.floor(lo/SHADOW_GRID)*SHADOW_GRID
 hi=linalg.max(linalg.ceil(hi/SHADOW_GRID)*SHADOW_GRID,lo+SHADOW_GRID)
 return mat4_ortho_reversed(lo.x,hi.x,lo.y,hi.y,-hi.z,-lo.z)*view
}

scatter_cascade_fit :: proc(fr: ^Frame_Render,cascade: ^Cascade_View,light_view: Mat4) {
 for batch in fr.scatter_batches {
  if !batch.draw.casts_shadow { continue }
  if !cascade_covers(cascade^, box_transform(batch.group.box, light_view)) { continue }
  for range in scatter_group_shadow_ranges(batch) {
   box := box_transform(range.box, light_view)
   if cascade_covers(cascade^, box) {
    cascade.lo.z = min(cascade.lo.z, box.min.z)
    cascade.hi.z = max(cascade.hi.z, box.max.z)
   }
  }
 }
 cascade.lo.z=math.floor(cascade.lo.z/SHADOW_GRID)*SHADOW_GRID
 cascade.hi.z=math.ceil(cascade.hi.z/SHADOW_GRID)*SHADOW_GRID
 cascade.view_proj=mat4_ortho_reversed(cascade.lo.x,cascade.hi.x,cascade.lo.y,cascade.hi.y,-cascade.hi.z,-cascade.lo.z)*light_view
}

scatter_buffer_writable :: proc(state: sg.Resource_State) -> bool { return state == .UNSEALED }
