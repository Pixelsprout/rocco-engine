package engine

import sg "../sokol-odin/sokol/gfx"
import "core:math"
import "core:strings"
import "system"

IMPOSTOR_UNIFORM_BYTES :: 4 * 1024 * 1024

Impostor_Atlas :: struct {
 base, normal: sg.Image,
 base_view, normal_view: sg.View,
 sampler: sg.Sampler,
 grid, size, levels: int,
 material: Material,
 center: [3]f32,
 radius: f32,
 ready: bool,
}

Impostor_Bake :: struct {
 atlas: Impostor_Atlas,
 frame: int,
 depth: sg.Image,
 attachments: sg.Attachments,
 shader: sg.Shader,
 pipeline, double_pipeline: sg.Pipeline,
 scratch: [2]sg.Image,
 reference, threshold, auxiliary: sg.Image,
 post_shader: sg.Shader,
 post_pipeline: sg.Pipeline,
 post_step: int,
}

Impostor_Load :: struct {
 table: Mesh_Table,
 mesh: ^Mesh,
 tier: int,
 buffers: int,
 textures: int,
 bake: Impostor_Bake,
 started: bool,
}

impostor_load_unit :: proc(p: ^Packs, a: ^Asset_Load) -> (finished: bool, reason: string) {
 set := &a.job.output.(Lod_Set)
 if len(set.source.vertices)==0 { return true,"" }
 if p.meshes.bake_renderer==nil {return false,"impostor baking needs a graphics renderer"}
 if a.bake==nil {
  a.bake=new(Impostor_Load,p.allocator)
  load:=a.bake
  mesh_table_init(&load.table,len(Primitive)+1,p.allocator,p.allocator)
  data:=mesh_data_clone(set.source,p.allocator)
  data.textures=make([]Texture,len(set.source.textures),p.allocator)
  for tex,i in set.source.textures { data.textures[i]=texture_clone(tex,p.allocator) }
  slot,_:=mesh_table_add(&load.table,strings.clone("mesh/impostor-source",p.allocator),data)
  load.mesh=&load.table.meshes[slot]
  return false,""
 }
 load:=a.bake
 if load.buffers<len(Mesh_Buffer) {
  which:=Mesh_Buffer(load.buffers)
  handle:=mesh_buffer_make(&load.table,load.mesh.data,load.mesh.vertex_colors,which)
  switch which {
  case .Vertices: load.mesh.vertices=handle
  case .Surface_Vertices: load.mesh.surface_vertices=handle
  case .Indices: load.mesh.indices=handle
  }
  load.buffers+=1
  if sg.query_buffer_state(handle)!=.VALID {return false,"impostor source buffer upload failed"}
  return false,""
 }
 if !load.started {
  load.mesh.textures=make([]Mesh_Texture,len(load.mesh.data.textures),p.allocator)
  load.started=true
 }
 if load.textures<len(load.mesh.data.textures) {
  tex:=load.mesh.data.textures[load.textures]
  if len(tex.levels)>0 {
   handle,ok:=texture_cache_acquire(&load.table.texture_cache,tex)
   if !ok {return false,"impostor source texture upload failed"}
   load.mesh.textures[load.textures]=handle
  }
  load.textures+=1
  return false,""
 }
 for data_part,i in load.mesh.data.parts {
  part:=&load.mesh.parts[i]
  part.texture=mesh_texture_at(load.mesh.textures,data_part.texture)
  part.metallic_roughness=mesh_texture_at(load.mesh.textures,data_part.metallic_roughness)
  part.emissive=mesh_texture_at(load.mesh.textures,data_part.emissive)
  part.normal=mesh_texture_at(load.mesh.textures,data_part.normal)
  part.occlusion=mesh_texture_at(load.mesh.textures,data_part.occlusion)
 }
 for &part in load.mesh.surface_parts {
  source:=load.mesh.parts[part.source_part]
  part.texture=source.texture;part.metallic_roughness=source.metallic_roughness;part.emissive=source.emissive;part.normal=source.normal;part.occlusion=source.occlusion
 }
 for load.tier<len(set.tiers) && set.tiers[load.tier].impostor==nil {load.tier+=1}
 if load.tier==len(set.tiers) {return true,""}
 options:=set.tiers[load.tier].impostor
 if load.bake.atlas.base.id==0 {
  if options.shader!="" {
   id,found:=shader_table_find(&p.shaders,options.shader)
   shader,valid:=shader_lookup(&p.shaders,id)
   if !found || !valid || !shader.ready || (shader.programs[9].handle.id==0 || shader.programs[10].handle.id==0 || shader.programs[11].handle.id==0) {
    system.eprintfln("LOD %q impostor shader %q has no bake or impostor draw program; rebuild its Shader asset",a.name,options.shader)
    load.tier+=1
    return false,""
   }
   parts:=load.mesh.surface_parts
   for &part in parts {
    resolved,default_reason:=impostor_surface_defaults(p,shader)
    if default_reason!="" {return false,default_reason}
    free(part.surface,p.allocator)
    part.surface=new_clone(resolved,p.allocator)
   }
  }
  bounds:=load.mesh.box
  if id,found:=shader_table_find(&p.shaders,options.shader);found {
   shader,_:=shader_lookup(&p.shaders,id)
   bounds.min-=shader.package_data.max_displacement
   bounds.max+=shader.package_data.max_displacement
  }
  if !impostor_bake_begin(&load.bake,options^,bounds) {return false,"impostor atlas allocation failed"}
  load.bake.atlas.material=impostor_source_material(load.mesh.parts)
  return false,""
 }
 if load.bake.frame<load.bake.atlas.grid*load.bake.atlas.grid {
  impostor_bake_frame(&load.bake,p.meshes.bake_renderer,load.mesh)
  return false,""
 }
 // Postpasses finish before the atlas becomes visible to the tier picker.
 post_done:=impostor_bake_post(&load.bake)
 p.meshes.bake_renderer.applied={}
 p.meshes.bake_renderer.has_bindings,p.meshes.bake_renderer.has_material=false,false
 if !post_done {return false,""}
 load.bake.atlas.ready=true
 options.atlas=new_clone(load.bake.atlas,p.allocator)
 impostor_bake_destroy(&load.bake,keep_atlas=true)
 load.bake={}
 load.tier+=1
 return false,""
}

impostor_load_destroy :: proc(p: ^Packs,a: ^Asset_Load) {
 if a.bake==nil {return}
 impostor_bake_destroy(&a.bake.bake)
 if !a.bake_transferred {
  for tier in a.job.output.(Lod_Set).tiers {
   if tier.impostor!=nil && tier.impostor.atlas!=nil {impostor_atlas_destroy(tier.impostor.atlas);free(tier.impostor.atlas,p.allocator);tier.impostor.atlas=nil}
  }
 }
 if a.bake.mesh!=nil {
 for &part in a.bake.mesh.surface_parts {free(part.surface,p.allocator);part.surface=nil}
 mesh_table_remove(&a.bake.table,mesh_slot(mesh_id(&a.bake.table,len(Primitive))))}
 mesh_table_destroy(&a.bake.table)
 free(a.bake,p.allocator)
 a.bake=nil
}

impostor_bake_direction :: proc(grid, frame: int) -> [3]f32 {
 x := f32(frame % grid) / f32(grid-1) * 2-1
 z := f32(frame / grid) / f32(grid-1) * 2-1
 return v3_normalize({(x+z)*0.5, 1-max(abs(x),abs(z)), (x-z)*0.5})
}

impostor_bake_begin :: proc(b: ^Impostor_Bake, options: Lod_Impostor, box: Box) -> bool {
 b.atlas.grid = options.grid if options.grid > 0 else 12
 b.atlas.size = options.size if options.size > 0 else 1024
 b.atlas.center = (box.min+box.max)*0.5
 b.atlas.radius = max(v3_length(box.max-box.min)*0.5,0.001)
 size := i32(b.atlas.size)
 b.atlas.levels = 1+int(math.log2(f32(size)))
 desc := sg.Image_Desc{width=size,height=size,pixel_format=.RGBA8,usage={color_attachment=true},num_mipmaps=i32(b.atlas.levels)}
 b.atlas.base = sg.make_image(desc)
 b.atlas.normal = sg.make_image(desc)
 for &image in b.scratch { image=sg.make_image(desc) }
 desc.width=i32(b.atlas.grid);desc.height=desc.width;desc.num_mipmaps=1
 b.reference=sg.make_image(desc);b.threshold=sg.make_image(desc);b.auxiliary=sg.make_image(desc)
 b.post_shader=sg.make_shader(impostor_post_shader_desc(sg.query_backend()))
 b.post_pipeline=sg.make_pipeline({shader=b.post_shader,color_count=2,colors={0={pixel_format=.RGBA8},1={pixel_format=.RGBA8}},depth={pixel_format=.NONE},sample_count=1})
 b.atlas.base_view = sg.make_view({texture={image=b.atlas.base}})
 b.atlas.normal_view = sg.make_view({texture={image=b.atlas.normal}})
 b.atlas.sampler = sg.make_sampler({min_filter=.LINEAR,mag_filter=.LINEAR,mipmap_filter=.LINEAR,wrap_u=.CLAMP_TO_EDGE,wrap_v=.CLAMP_TO_EDGE})
 b.depth=sg.make_image({width=size,height=size,pixel_format=.DEPTH,usage={depth_stencil_attachment=true}})
 b.attachments={colors={0=sg.make_view({color_attachment={image=b.atlas.base}}),1=sg.make_view({color_attachment={image=b.atlas.normal}})},depth_stencil=sg.make_view({depth_stencil_attachment={image=b.depth}})}
 b.shader=sg.make_shader(impostor_bake_shader_desc(sg.query_backend()))
 d:=sg.Pipeline_Desc{shader=b.shader,color_count=2,colors={0={pixel_format=.RGBA8},1={pixel_format=.RGBA8}},depth={pixel_format=.DEPTH,compare=.GREATER_EQUAL,write_enabled=true},sample_count=1,index_type=.UINT16,cull_mode=.NONE,face_winding=.CCW}
 d.layout.buffers[0].stride=size_of(Vertex)
 d.layout.attrs[0]={format=.FLOAT3,offset=i32(offset_of(Vertex,pos))}
 d.layout.attrs[1]={format=.FLOAT4,offset=i32(offset_of(Vertex,color))}
 d.layout.attrs[2]={format=.FLOAT3,offset=i32(offset_of(Vertex,normal))}
 d.layout.attrs[3]={format=.FLOAT2,offset=i32(offset_of(Vertex,uv))}
 d.layout.attrs[4]={format=.FLOAT4,offset=i32(offset_of(Vertex,tangent))}
 b.double_pipeline=sg.make_pipeline(d)
 d.cull_mode=.BACK
 b.pipeline=sg.make_pipeline(d)
 return sg.query_image_state(b.atlas.base)==.VALID && sg.query_image_state(b.atlas.normal)==.VALID && sg.query_pipeline_state(b.pipeline)==.VALID
}

impostor_bake_frame :: proc(b: ^Impostor_Bake, r: ^Renderer, mesh: ^Mesh) {
 first:=b.frame==0
 action:=sg.Pass_Action{colors={0={load_action=.LOAD,store_action=.STORE},1={load_action=.LOAD,store_action=.STORE}},depth={load_action=.LOAD,store_action=.STORE}}
 if first { action.colors[0].load_action=.CLEAR;action.colors[1].load_action=.CLEAR;action.depth={load_action=.CLEAR,store_action=.STORE,clear_value=0} }
 sg.begin_pass({attachments=b.attachments,action=action})
 grid,size:=b.atlas.grid,b.atlas.size
 x0,y0:=b.frame%grid*size/grid,b.frame/grid*size/grid
 x1,y1:=(b.frame%grid+1)*size/grid,(b.frame/grid+1)*size/grid
 sg.apply_viewport(i32(x0),i32(y0),i32(x1-x0),i32(y1-y0),true)
 direction:=impostor_bake_direction(grid,b.frame)
 radius,center:=b.atlas.radius,b.atlas.center
 up:=UP
 if abs(direction.y)>0.999 { up={0,0,1} }
 eye:=center+direction*2*radius
 saved_camera:=r.lights.camera_pos
 defer r.lights.camera_pos=saved_camera
 r.lights.camera_pos={eye.x,eye.y,eye.z,0}
 vp:=mat4_ortho_reversed(-radius,radius,-radius,radius,0,4*radius)*mat4_look_at(center+direction*2*radius,center,up)
 parts:=mesh.parts
 if len(mesh.surface_parts)>0 && mesh.surface_parts[0].surface!=nil {parts=mesh.surface_parts}
 for &part in parts {
  params:=Fs_Params{tint=part.base_colour if part.raw_colour else [4]f32{1,1,1,1},material={part.material.roughness,part.material.metallic,0,part.material.alpha_cutoff},maps={part.material.normal_scale,part.material.occlusion_strength,f32(part.material.alpha_mode),0}}
  if part.surface!=nil { renderer_surface(r,.Bake,mesh,&part,.Opaque,{mvp=vp,model=mat4_identity(),normal_model=mat4_identity()},params,nil);continue }
  sg.apply_pipeline(b.double_pipeline if part.material.double_sided else b.pipeline)
  tex:=mesh_part_textures(&part,r.white,r.flat_normal)
  sg.apply_bindings({vertex_buffers={0=mesh.vertices},index_buffer=mesh.indices,views={0=tex.base.view,4=tex.normal.view},samplers={0=tex.base.sampler,4=tex.normal.sampler}})
  vs:=Surface_Vertex_Params{mvp=vp,model=mat4_identity(),normal_model=mat4_identity()}
  sg.apply_uniforms(0,{ptr=&vs,size=size_of(vs)})
  sg.apply_uniforms(1,{ptr=&params,size=size_of(params)})
  sg.draw(part.first,part.count,1)
 }
 sg.end_pass()
 b.frame+=1
 r.has_material,r.has_bindings=false,false
 r.applied={}
}

impostor_atlas_destroy :: proc(a: ^Impostor_Atlas) {
 if sg.isvalid() { sg.destroy_view(a.base_view);sg.destroy_view(a.normal_view);sg.destroy_image(a.base);sg.destroy_image(a.normal);sg.destroy_sampler(a.sampler) }
 a^={}
}

impostor_bake_destroy :: proc(b: ^Impostor_Bake, keep_atlas:=false) {
 if sg.isvalid() {
  for view in b.attachments.colors { if view.id!=0 { sg.destroy_view(view) } }
  for image in b.scratch {sg.destroy_image(image)}
  sg.destroy_image(b.auxiliary);sg.destroy_image(b.reference);sg.destroy_image(b.threshold);sg.destroy_pipeline(b.post_pipeline);sg.destroy_shader(b.post_shader)
  sg.destroy_view(b.attachments.depth_stencil);sg.destroy_image(b.depth);sg.destroy_pipeline(b.double_pipeline);sg.destroy_pipeline(b.pipeline);sg.destroy_shader(b.shader)
 }
 if !keep_atlas { impostor_atlas_destroy(&b.atlas) }
}

// Each postpass is one upload unit; atlas and scratch images never alias a pass.
impostor_bake_post :: proc(b: ^Impostor_Bake) -> bool {
 if b.post_step>=3+(b.atlas.levels-1)*3 {return true}
 step:=b.post_step
 mode,source_level,destination_level:=0,0,0
 sources:=[2]sg.Image{b.atlas.base,b.atlas.normal}
 destinations:=b.scratch
 reference:=b.reference
 size:=b.atlas.size
 if step==0 {mode=2;destinations={b.reference,b.threshold};reference=b.atlas.normal;size=b.atlas.grid}
 if step==1 {mode=0}
 if step==2 {mode=5;sources=b.scratch;destinations={b.atlas.base,b.atlas.normal}}
 if step>=3 {
  level:=1+(step-3)/3
  stage:=(step-3)%3
  source_level=level-1;destination_level=level;size=max(1,b.atlas.size>>uint(level))
  if stage==0 {mode=1}
  if stage==1 {mode=3;sources=b.scratch;source_level=level;destination_level=0;destinations={b.threshold,b.auxiliary};size=b.atlas.grid}
  if stage==2 {mode=4;sources=b.scratch;source_level=level;destinations={b.atlas.base,b.atlas.normal};reference=b.threshold}
 }
 attachments:sg.Attachments
 for image,i in destinations {attachments.colors[i]=sg.make_view({color_attachment={image=image,mip_level=i32(destination_level)}})}
 views:=[3]sg.View{sg.make_view({texture={image=sources[0]}}),sg.make_view({texture={image=sources[1]}}),sg.make_view({texture={image=reference}})}
 sg.begin_pass({attachments=attachments,action={colors={0={load_action=.DONTCARE},1={load_action=.DONTCARE}}}})
 sg.apply_viewport(0,0,i32(size),i32(size),true)
 sg.apply_pipeline(b.post_pipeline)
 sg.apply_bindings({views={0=views[0],1=views[1],2=views[2]},samplers={0=b.atlas.sampler,1=b.atlas.sampler,2=b.atlas.sampler}})
 settings:=[4]f32{f32(mode),f32(source_level),f32(b.atlas.grid),0}
 sg.apply_uniforms(0,{ptr=&settings,size=size_of(settings)})
 sg.draw(0,3,1)
 sg.end_pass()
 for view in attachments.colors {if view.id!=0 {sg.destroy_view(view)}}
 for view in views {sg.destroy_view(view)}
 b.post_step+=1
 return false
}

impostor_surface_defaults :: proc(p: ^Packs,shader: ^Shader) -> (resolved: Surface_Material,reason: string) {
 resolved.shader=shader
 for value in shader_array(shader_interface(shader)["parameters"]) {
  declaration:=shader_object(value)
  target:=&resolved.vertex if shader_text(declaration["stage"])=="vertex" else &resolved.fragment
  offset:=shader_int(declaration["offset"])/4
  for component,i in shader_array(declaration["default"]) {
   n,_:=shader_number(component)
   if shader_text(declaration["type"])=="Bool" {n=1 if shader_bool(component) else 0}
   target[offset+i]=n
  }
 }
 for value in shader_array(shader_interface(shader)["textures"]) {
  declaration:=shader_object(value)
  slot:=shader_int(declaration["view"])-8
  default:=shader_object(declaration["default"])
  if imported,ok:=default["imported"];ok {
   for name,i in ([]string{"base_colour","metallic_roughness","emissive","normal","occlusion"}) {if shader_text(imported)==name {resolved.imported[slot]=i+1}}
  } else if "constant" in default {resolved.textures[slot]=shader.constants[slot]
  } else if "pack" in default {
   texture,valid:=surface_texture_lookup(p,shader_text(default["pack"]),shader_text(default["asset"]),shader_text(declaration["type"])=="cube",shader_text(declaration["colour_space"])=="srgb")
   if !valid {return {},"default impostor shader texture is absent or stale"}
   resolved.textures[slot]=texture
  } else {return {},"an impostor shader texture needs a default"}
  resolved.textures[slot].sampler=shader.samplers[slot]
 }
 return
}

impostor_uniform_bytes :: proc(a: ^Asset_Load) -> int {
 if a.bake==nil || a.bake.bake.atlas.base.id==0 {return 0}
 load:=a.bake
 if load.bake.frame>=load.bake.atlas.grid*load.bake.atlas.grid {return UNIFORM_ALIGN}
 return max(len(load.mesh.parts),len(load.mesh.surface_parts))*6*UNIFORM_ALIGN
}

impostor_source_material :: proc(parts: []Mesh_Part) -> Material {
 return parts[0].material if len(parts)>0 else MATERIAL_MATTE
}
