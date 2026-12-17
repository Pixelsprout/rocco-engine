package engine

import sg "../sokol-odin/sokol/gfx"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:mem"
import "core:strings"
import "system"

FAR_GROUND_PIECE_LIMIT :: 4096

Far_Ground_Options :: struct {
 enabled: bool,
 cell: f32,
 image: string,
 tint: [3]f32,
 roughness: f32,
}

Far_Ground_Piece :: struct {
 square: int,
 mesh: Mesh,
}

far_ground_parse :: proc(value: json.Value, allocator: mem.Allocator) -> (o: Far_Ground_Options, err: string) {
 if value == nil { return }
 root, ok := value.(json.Object)
 if !ok { return {}, "far_ground must be an object" }
 if err = prefab_file_unknown_key(root, {"cell", "image", "tint", "roughness"}, "far_ground"); err != "" { return }
 o = {enabled=true,cell=8,tint={1,1,1},roughness=1}
 if v, has := root["cell"]; has { o.cell, _ = prefab_file_number(v) }
 if v, has := root["tint"]; has && !prefab_file_numbers(v,o.tint[:]) { return {}, "far_ground.tint must be 3 numbers" }
 if v, has := root["roughness"]; has { o.roughness, ok = prefab_file_number(v); if !ok || o.roughness < 0 || o.roughness > 1 { return {}, "far_ground.roughness must be between 0 and 1" } }
 if v, has := root["image"]; has {
  name, valid := v.(json.String)
  if !valid || !strings.has_prefix(name, IMAGE_PREFIX) { return {}, "far_ground.image must be an image/ name" }
  o.image = strings.clone(name,allocator)
 }
 return
}

far_ground_cell_valid :: proc(cell, size: f32, field: ^Heightfield) -> bool {
 return cell > 0 && cell <= size && abs(cell / field.cell - math.round(cell / field.cell)) <= WORLD_WHOLE_SLACK && abs(size / cell - math.round(size / cell)) <= WORLD_WHOLE_SLACK
}

far_ground_build :: proc(field: ^Heightfield, square: World_Square, size, cell: f32, allocator: mem.Allocator) -> Mesh_Data {
 n := int(math.round(size/cell))
 vertices := make([dynamic]Vertex, allocator)
 indices := make([dynamic]u16, allocator)
 for row in 0 ..= n {
  for col in 0 ..= n {
   x := f32(square.column)*size + f32(col)*cell
   z := f32(square.row)*size + f32(row)*cell
   c := clamp(int(math.round((x-field.origin.x)/field.cell)),0,field.columns-1)
   r := clamp(int(math.round((z-field.origin.z)/field.cell)),0,field.rows-1)
   left,right := max(c-1,0),min(c+1,field.columns-1)
   top,bottom := max(r-1,0),min(r+1,field.rows-1)
   dx := f32(int(field.values[r*field.columns+right])-int(field.values[r*field.columns+left]))*field.scale/(f32(right-left)*field.cell)
   dz := f32(int(field.values[bottom*field.columns+c])-int(field.values[top*field.columns+c]))*field.scale/(f32(bottom-top)*field.cell)
   normal := v3_normalize([3]f32{-dx,1,-dz})
   append(&vertices,Vertex{pos={x,field.origin.y+f32(field.values[r*field.columns+c])*field.scale,z},normal=normal,color={1,1,1,1},uv={(x-field.origin.x)/(f32(field.columns-1)*field.cell),(z-field.origin.z)/(f32(field.rows-1)*field.cell)},tangent={1,0,0,1}})
  }
 }
 for row in 0 ..< n { for col in 0 ..< n {
  a := u16(row*(n+1)+col); b := a+u16(n+1)
  append(&indices,a,b,b+1,a,b+1,a+1)
 } }
 for edge in 0 ..< 4 { for i in 0 ..< n {
  a,b: int
  switch edge {
  case 0: a,b=i,i+1
  case 1: a,b=i*(n+1)+n,(i+1)*(n+1)+n
  case 2: a,b=n*(n+1)+n-i,n*(n+1)+n-i-1
  case 3: a,b=(n-i)*(n+1),(n-i-1)*(n+1)
  }
  base := u16(len(vertices))
  va,vb := vertices[a],vertices[b]
  va.pos.y-=4; vb.pos.y-=4
  append(&vertices,vertices[a],vertices[b],va,vb)
  append(&indices,base,base+1,base+2,base+1,base+3,base+2)
 } }
 return {vertices=vertices[:],indices=indices[:]}
}

far_ground_init :: proc(p: ^Packs, world: ^World, options: Far_Ground_Options) {
 if !options.enabled { return }
 field, has := heightfield_lookup(&p.heightfields,world.heightfield)
 if !has || world.tile_step == 0 || !far_ground_cell_valid(options.cell,world.size,field) {
  key := fmt.tprintf("far_ground/%v",world.name)
  if key not_in p.logged_tiles {
   p.logged_tiles[strings.clone(key,p.allocator)]={}
   system.eprintfln("World %q has an invalid Far ground cell or Heightfield; it builds no Far ground",world.name)
  }
  return
 }
 if options.image != "" {
  image := pack_asset_id(p,fmt.tprintf("World %q",world.name),options.image)
  if image.id != 0 {
   world.far_image=image.id
   p.image_refs[image_slot(image.id)]+=1
  }
 }
 used, needed := 0, 0
 for each in p.worlds { used += len(each.far_ground) }
 for square in world.squares { if square.tile { needed += 1 } }
 side := f64(world.size/options.cell)
 if used + needed > FAR_GROUND_PIECE_LIMIT || (side+1)*(side+1)+16*side > 65536 {
  key := fmt.tprintf("far_ground_resources/%v",world.name)
  if key not_in p.logged_tiles {
   p.logged_tiles[strings.clone(key,p.allocator)]={}
   system.eprintfln("World %q cannot allocate Far ground: the host buffer or piece reserve (%v pieces) is exhausted",world.name,FAR_GROUND_PIECE_LIMIT)
  }
  if world.far_image != 0 { pack_asset_release(p,{.Image,world.far_image}); world.far_image=0 }
  return
 }
 pieces := make([dynamic]Far_Ground_Piece,p.allocator)
 for square,i in world.squares {
  if !square.tile { continue }
  data := far_ground_build(field,square,world.size,options.cell,p.allocator)
  mesh := Mesh{data=data,box=mesh_box(data.vertices),index_count=len(data.indices)}
  mesh.parts=make([]Mesh_Part,1,p.allocator)
  mesh.parts[0]={count=len(data.indices),material={roughness=options.roughness},base_colour={options.tint.x,options.tint.y,options.tint.z,1},raw_colour=true}

  append(&pieces,Far_Ground_Piece{square=i,mesh=mesh})
 }
 world.far_ground=pieces[:]
 if p.meshes.uploaded { far_ground_upload(p,world) }
}

far_ground_destroy :: proc(p: ^Packs, world: ^World) {
 for &piece in world.far_ground {
  mesh := &piece.mesh
  for buffer in ([3]sg.Buffer{mesh.vertices,mesh.surface_vertices,mesh.indices}) {
   if buffer.id != 0 { p.meshes.gpu.destroy_buffer(p.meshes.gpu.ctx,buffer) }
  }
  far_ground_data_delete(mesh.data,p.allocator)
  delete(mesh.parts,p.allocator)
 }
 delete(world.far_ground,p.allocator)
 delete(world.far_placements)
 if world.far_image != 0 { pack_asset_release(p,{.Image,world.far_image}) }
 world.far_ground=nil; world.far_image=0; world.far_placements=nil
}

frame_render_far_ground :: proc(fr: ^Frame_Render, view_proj: Mat4, pass: Surface_Pass) {
 if fr.packs == nil { return }
 p := fr.packs
 submitted := 0
 for &world in p.worlds {
  if len(world.far_ground) > 0 && world.far_ground[0].mesh.vertices.id == 0 && p.meshes.uploaded {
   if !far_ground_upload(p, &world) { continue }
  }
  resident := world_resident(p,&world)
  for transform in world.far_placements {
  model := mat4_translate(transform.position) * mat4_from_quat(transform.rotation) * mat4_scale(transform.scale)
  for &piece in world.far_ground {
   mesh := &piece.mesh
   if submitted == FAR_GROUND_PIECE_LIMIT {
    key := fmt.tprintf("far_ground_submits/%v",world.name)
    if key not_in p.logged_tiles {
     p.logged_tiles[strings.clone(key,p.allocator)]={}
     system.eprintfln("World %q exhausts the Far ground uniform reserve; remaining pieces draw nothing",world.name)
    }
    return
   }
   if resident[piece.square] || !frustum_contains_box(frustum_from_matrix(view_proj),box_transform(mesh.box,model)) { continue }
   submitted += 1
   if mesh.vertices.id == 0 { continue }
   part := &mesh.parts[0]
   if image,ok := image_lookup(p.images,world.far_image); ok { part.texture={image=image.image,view=image.view,sampler=p.images.linear} }
   fs := frame_render_part_params(Fs_Params{tint={1,1,1,1}},part)
   vs := Vs_Params{mvp=view_proj*model,model=model,normal_model=draw_normal_matrix(transform)}
   if pass == .Colour { fr.submits.submit(fr.submits.ctx,mesh,part,.Opaque,vs,fs,nil); fr.stats.counts[.Far_Ground_Pieces]+=1 }
   else if fr.submits.submit_depth != nil { fr.submits.submit_depth(fr.submits.ctx,mesh,part,.Opaque,vs,fs,nil) }
  }
 }
}
}

far_ground_data_delete :: proc(data: Mesh_Data, allocator: mem.Allocator) {
 delete(data.vertices,allocator)
 delete(data.indices,allocator)
}

far_ground_upload :: proc(p: ^Packs, world: ^World) -> bool {
 for &piece in world.far_ground {
  mesh_upload(p.meshes,&piece.mesh,piece.mesh.data)
  mesh := &piece.mesh
  valid := mesh.vertices.id != 0 && mesh.indices.id != 0 && mesh.surface_vertices.id != 0
  if p.meshes.gpu.create_buffer == mesh_gpu_create_buffer {
   valid = sg.query_buffer_state(mesh.vertices) == .VALID && sg.query_buffer_state(mesh.indices) == .VALID && sg.query_buffer_state(mesh.surface_vertices) == .VALID
  }
  if !valid {
   system.eprintfln("World %q cannot allocate Far ground GPU buffers; it releases the incomplete ground",world.name)
   far_ground_destroy(p,world)
   world.far_ground=nil; world.far_image=0
   return false
  }
 }
 for &piece in world.far_ground { far_ground_data_delete(piece.mesh.data,p.allocator); piece.mesh.data={} }
 return true
}

far_ground_place :: proc(nodes: Roc_List(Node), packs: ^Packs) {
 if packs == nil { return }
 for &world in packs.worlds { clear(&world.far_placements); world.far_placements.allocator=packs.allocator }
 walk := Tree_Walk{visit=far_ground_place_visit,data=packs}
 root := WALK_ROOT
 tree_walk(&walk,nodes.elements[:nodes.length],&root)
}

far_ground_place_visit :: proc(walk: ^Tree_Walk, node: ^Node, parent: ^Walk_Parent) {
 if node.tag != .Prefab || parent.no_world { return }
 packs := (^Packs)(walk.data)
 p := &node.payload.prefab
 world,found := world_lookup(packs,p.prefab)
 if !found || len(world.far_ground) == 0 { return }
 pose := pose_compose(parent.world,pose_of(p.pos,p.rot))
 append(&world.far_placements,Draw_Transform{position=pose.pos,rotation=pose.rot,scale=vec3_array(p.scale),scale_rotation=1})
}
