package engine

import sg "../sokol-odin/sokol/gfx"
import "system"

renderer_impostor_init :: proc(r: ^Renderer, launch: Launch) {
 shader_table_init(&r.impostor_defaults,context.allocator)
 r.impostor_defaults.sample_count=msaa_sample_count(launch.window.samples)
 r.impostor_defaults.uploaded=true
 source:=#load("shaders/impostor-default.shaderpack")
 bytes:=make([]byte,len(source),context.allocator)
 copy(bytes,source)
 _,reason,ok:=shader_add_bytes(&r.impostor_defaults,"shader/impostor-default",bytes)
 if !ok {system.eprintfln("impostor default shader: %v",reason)}
}

frame_render_impostors :: proc(fr: ^Frame_Render, draws: []Draw_Params, view_proj: Mat4, pass: Pass) {
 if fr.submits.submit_impostor==nil || pass==.Shadow {return}
 for d in draws {
  p:=d.p
  if p.impostor==nil || !p.camera_visible || pass==.Selection && (!p.selected || !lod_depth_tier(p.lod_weight)) {continue}
  tint:=[4]f32{p.tint.r,p.tint.g,p.tint.b,1}
  glow:=[4]f32{p.glow.r,p.glow.g,p.glow.b,0}
  fr.submits.submit_impostor(fr.submits.ctx,pass,p.impostor,p.model,draw_normal_matrix(p.transform),view_proj,tint,glow,0 if pass==.Selection else p.lod_weight,{},0,1)
 }
}

renderer_impostor :: proc(ctx: rawptr, pass: Pass, options: ^Lod_Impostor, model,normal,view_proj: Mat4,tint,glow: [4]f32,weight:f32, buffer:sg.Buffer,first,count:int) {
 if pass==.Shadow {return}
 r:=(^Renderer)(ctx)
 atlas:=options.atlas
 if atlas==nil || !atlas.ready {return}
 table:=r.shaders
 id,found:=shader_table_find(table,options.shader)
 if options.shader=="" {table=&r.impostor_defaults;id,found=shader_table_find(table,"shader/impostor-default")}
 shader,valid:=shader_lookup(table,id)
 if !found || !valid {return}
 sp:=Surface_Pass.Colour if pass==.Main else .Selection
 pipeline,ok:=shader_pipeline(table,shader,{sp,.Impostor_Instanced if buffer.id!=0 else .Impostor,.Mask,.NONE})
 if !ok {return}
 renderer_apply_pipeline(r,pipeline)
 surface,reason:=impostor_surface_defaults(r.packs,shader)
 if reason!="" {return}
 program:=shader.programs[(12 if sp==.Colour else 13) if buffer.id!=0 else (10 if sp==.Colour else 11)]
 bindings:sg.Bindings
 views:=[8]sg.View{atlas.base_view,r.white.view,r.shadow.texture,r.white.view,atlas.normal_view,r.white.view,r.environment.diffuse.view,r.environment.specular.view}
 samplers:=[8]sg.Sampler{atlas.sampler,r.white.sampler,r.shadow.sampler,r.white.sampler,atlas.sampler,r.white.sampler,r.environment.diffuse.sampler,r.environment.specular.sampler}
 for view in shader_array(program.reflection["views"]) {
  o:=shader_object(view)
  if texture,has:=o["texture"];has {slot:=shader_int(shader_object(texture)["slot"]);if slot<8 {bindings.views[slot]=views[slot]} else {
    index:=slot-8
    view:=surface.textures[index].view
    if surface.imported[index]!=0 {view=r.white.view;if surface.imported[index]==1 {view=atlas.base_view};if surface.imported[index]==4 {view=atlas.normal_view}}
    bindings.views[slot]=view
   }}
  if storage,has:=o["storage_buffer"];has {slot:=shader_int(shader_object(storage)["slot"]);bindings.views[slot]=r.cluster_views[slot-12]}
 }
 for sampler in shader_array(program.reflection["samplers"]) {slot:=shader_int(shader_object(sampler)["slot"]);bindings.samplers[slot]=samplers[slot] if slot<8 else shader.samplers[slot-8]}
 if buffer.id!=0 {bindings.vertex_buffers[0]=buffer;bindings.vertex_buffer_offsets[0]=i32(first*size_of(Surface_Instance))}
 sg.apply_bindings(bindings)
 vs:=Surface_Vertex_Params{mvp=view_proj,model=model,normal_model=normal,render_time={0,f32(atlas.grid),0,0},draw_info={atlas.center.x,atlas.center.y,atlas.center.z,atlas.radius},camera=r.lights.camera_pos}
 fs:=Fs_Params{tint=tint,glow=glow,material={atlas.material.roughness,atlas.material.metallic,1 if atlas.material.unlit else 0,0.5},environment_params=r.environment.params}
 fs.emissive={atlas.material.emissive.x,atlas.material.emissive.y,atlas.material.emissive.z,0}
 fs.environment_params.w=weight
 for block in shader_array(program.reflection["uniform_blocks"]) {
  slot:=shader_int(shader_object(block)["slot"])
  data:sg.Range
  switch slot {
  case 0,6:data={ptr=&vs,size=size_of(vs)}
  case 1:data={ptr=&fs,size=size_of(fs)}
  case 2:data={ptr=&r.lights,size=size_of(r.lights)}
  case 4:data={ptr=&surface.vertex,size=size_of(surface.vertex)}
  case 5:data={ptr=&surface.fragment,size=size_of(surface.fragment)}
  }
  sg.apply_uniforms(slot,data)
 }
 sg.draw(0,6,count)
 r.has_material,r.has_bindings=false,false
}
