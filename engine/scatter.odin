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
SCATTER_BATCH_LIMIT :: 4096
SCATTER_PLACEMENT_LIMIT :: 256
SCATTER_UNIFORM_SLOTS :: SCATTER_BATCH_LIMIT * 6 * (MAX_CASCADES + 2)

Scatter_Point :: struct { mesh: string, pos: [3]f32, yaw, scale: f32 }
Scatter_Data :: struct { points: []Scatter_Point }
Scatter_Sorted_Point :: struct { point: Scatter_Point, column, row: i32 }
Scatter_Asset :: struct { name: string, data: Scatter_Data, refs: int, live: bool, base: Scatter_Placement }
Scatter_Group :: struct { mesh: u32, column, row: i32, first, count: int, box: Box }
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
 buffer: sg.Buffer,
 uploaded: int,
}
Scatter_Cache :: struct { id: u64, active, pending: Scatter_Placement, used: u64 }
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
 for point,i in data.points {
  point := point
  point.pos = pose.pos + linalg.quaternion128_mul_vector3(pose.rot,point.pos)
  result[i]={point,i32(math.floor(point.pos.x/cell)),i32(math.floor(point.pos.z/cell))}
 }
 slice.stable_sort_by(result,proc(a,b: Scatter_Sorted_Point)->bool {
  if a.row != b.row { return a.row < b.row }
  if a.column != b.column { return a.column < b.column }
  return a.point.mesh < b.point.mesh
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
 placement^={}
}

scatter_placement_build :: proc(p: ^Packs,asset: u32,pose: Pose,tint,glow: Rgb,cell: f32)->Scatter_Placement {
 result := Scatter_Placement{allocator=p.allocator,asset=asset,pose=pose,tint=tint,glow=glow,cell=cell}
 sorted := scatter_sorted(p.scatters[asset-1].data,pose,cell,context.temp_allocator)
 result.instances=make([]Surface_Instance,len(sorted),p.allocator)
 groups := make([dynamic]Scatter_Group,p.allocator)
 for each,i in sorted {
  point := each.point
  mesh_id,found := mesh_table_find(p.meshes,point.mesh)
  if !found { continue }
  mesh,live := mesh_lookup(p.meshes,mesh_id)
  if !live || mesh_skinned(mesh) { continue }
  rotation := pose.rot * quaternion(x=0,z=0,y=math.sin(point.yaw*0.5),w=math.cos(point.yaw*0.5))
  x := Draw_Transform{position=point.pos,rotation=rotation,scale={point.scale,point.scale,point.scale},scale_rotation=1}
  model := draw_model_matrix(x)
  result.instances[i]=surface_instance({model=model,normal_model=draw_normal_matrix(x)},{tint.r,tint.g,tint.b,1})
  box := box_transform(mesh.box,model)
  if len(groups)==0 || groups[len(groups)-1].column!=each.column || groups[len(groups)-1].row!=each.row || groups[len(groups)-1].mesh!=mesh_id {
   append(&groups,Scatter_Group{mesh=mesh_id,column=each.column,row=each.row,first=i,box=box})
  }
  group := &groups[len(groups)-1]
  group.count+=1
  for axis in 0 ..< 3 { group.box.min[axis]=min(group.box.min[axis],box.min[axis]); group.box.max[axis]=max(group.box.max[axis],box.max[axis]) }
 }
 result.groups=groups[:]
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

frame_render_scatters :: proc(fr: ^Frame_Render,view_proj: Mat4,pass: Surface_Pass) {
 if fr.packs==nil { return }
 submitted:=0
 for batch in fr.scatter_batches {
  if pass==.Shadow && !batch.draw.casts_shadow { continue }
  if !frustum_contains_box(frustum_from_matrix(view_proj),batch.group.box) { continue }
  mesh,ok:=mesh_lookup(fr.packs.meshes,batch.group.mesh)
  if !ok || len(mesh.lod.tiers)>0 { continue }
  draw:=batch.draw
  drawn:=false
  for &part in surface_resolve_parts(fr.packs,&draw,mesh,fr.scatter_values,fr.render_time) {
   if part.material.alpha_mode==.Blend {
    key:=fmt.tprintf("scatter_blend/%v",mesh.name)
    if key not_in fr.packs.logged_assets { pack_log_asset(fr.packs,key,"a Scatter Blend part draws nothing") }
    continue
   }
   if part.surface!=nil && !shader_bool(shader_interface(part.surface.shader)["instancing"]) {
    key:=fmt.tprintf("scatter_instancing/%v",mesh.name)
    if key not_in fr.packs.logged_assets { pack_log_asset(fr.packs,key,"a Scatter Surface must permit instancing") }; continue
   }
   pipeline,valid:=part_pipeline(part.material)
   if !valid { continue }
   fs:=frame_render_part_params(Fs_Params{tint={1,1,1,1},glow={draw.glow.r,draw.glow.g,draw.glow.b,0}},&part)
   drawn=true
   if submitted==SCATTER_BATCH_LIMIT { if "scatter_uniform_reserve" not_in fr.packs.logged_assets { pack_log_asset(fr.packs,"scatter_uniform_reserve","Scatter uniform reserve exhausted") }; return }; submitted+=1
   if fr.submits.submit_scatter!=nil {
    group:=batch.group
    fr.submits.submit_scatter(fr.submits.ctx,pass,mesh,&part,pipeline,view_proj,fs,batch.placement.buffer,group.first,batch.placement.instances[group.first:group.first+group.count])
   }
  }
  if pass==.Colour && drawn { fr.stats.counts[.Scatter_Points]+=u64(batch.group.count) }
 }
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
  box:=box_transform(batch.group.box,light_view)
  if cascade_covers(cascade^,box) { cascade.lo.z=min(cascade.lo.z,box.min.z); cascade.hi.z=max(cascade.hi.z,box.max.z) }
 }
 cascade.lo.z=math.floor(cascade.lo.z/SHADOW_GRID)*SHADOW_GRID
 cascade.hi.z=math.ceil(cascade.hi.z/SHADOW_GRID)*SHADOW_GRID
 cascade.view_proj=mat4_ortho_reversed(cascade.lo.x,cascade.hi.x,cascade.lo.y,cascade.hi.y,-cascade.hi.z,-cascade.lo.z)*light_view
}

scatter_buffer_writable :: proc(state: sg.Resource_State) -> bool { return state == .UNSEALED }
