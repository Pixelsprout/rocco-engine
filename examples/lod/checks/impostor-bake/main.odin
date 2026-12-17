package main

import engine "../../../../engine"
import sapp "../../../../sokol-odin/sokol/app"
import sg "../../../../sokol-odin/sokol/gfx"
import sglue "../../../../sokol-odin/sokol/glue"
import slog "../../../../sokol-odin/sokol/log"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:time"

EXPECT_MISSING :: #config(IMPOSTOR_EXPECT_MISSING,false)

saved: runtime.Context
renderer: engine.Renderer
packs: engine.Packs
audio: engine.Audio
target: engine.Target_Layer
pipeline: sg.Pipeline
debug_sampler: sg.Sampler
frame_count, errors: int
capture_level: int
coverage: f64
atlas: ^engine.Impostor_Atlas
spans: engine.Span_Sink

main :: proc() {
 saved=context
 assert(len(os.args)==3 || len(os.args)==4)
 sapp.run({init_cb=init,frame_cb=frame,cleanup_cb=cleanup,width=768,height=384,window_title="Impostor bake maps",logger={func=logger},gl={major_version=4,minor_version=3}})
 assert(errors==0)
}

logger :: proc "c" (tag:cstring,level,item:u32,message:cstring,line:u32,file:cstring,user:rawptr) {
 context=saved
 slog.func(tag,level,item,message,line,file,user)
 if level<=1 {errors+=1}
}

init :: proc "c" () {
 context=saved
 launch:=engine.launch_default()
 gfx:=engine.app_gfx_desc(launch.capacity,1)
 gfx.environment,gfx.logger=sglue.environment(),{func=logger}
 sg.setup(gfx)
 engine.mesh_table_init(&renderer.meshes,int(launch.capacity.meshes),context.allocator,context.allocator)
 engine.sky_table_init(&renderer.skies,int(launch.capacity.skies),context.allocator,context.allocator)
 engine.image_table_init(&renderer.images,int(launch.capacity.images),context.allocator,context.allocator)
 engine.packs_init(&packs,os.args[1],context.allocator)
 engine.packs_attach(&packs,&renderer.meshes,&renderer.skies,&renderer.images,&audio,context.allocator)
 renderer.shaders=&packs.shaders
 renderer.packs=&packs
 engine.renderer_init(&renderer,launch)
 debug_sampler=sg.make_sampler({min_filter=.NEAREST,mag_filter=.NEAREST,mipmap_filter=.NEAREST})
 target=engine.target_layer_make({768,384},1,.RGBA8,"atlas-evidence","",readable=true)
 pipeline=sg.make_pipeline({shader=sg.make_shader(engine.impostor_debug_shader_desc(sg.query_backend())),sample_count=1,depth={pixel_format=.NONE},colors={0={pixel_format=.RGBA8}}})
 assert(engine.pack_request(&packs,"bake",{os.args[3] if len(os.args)==4 else "lod/bake"}))
 engine.span_sink_init(&spans,fmt.tprintf("%s.csv",os.args[2]),600,context.allocator)
 fmt.println("frame,upload_us,units,jobs,phase")
}

frame :: proc "c" () {
 context=saved
 defer free_all(context.temp_allocator)
 frame_count+=1
 phase:="jobs"
 if asset,found:=packs.uploads.assets[os.args[3] if len(os.args)==4 else "lod/bake"];found && asset.bake!=nil {
  load:=asset.bake
  phase="buffers" if load.buffers<len(engine.Mesh_Buffer) else "textures" if !load.started || load.textures<len(load.mesh.data.textures) else "atlas_setup" if load.bake.atlas.base.id==0 else "atlas_frame" if load.bake.frame<load.bake.atlas.grid*load.bake.atlas.grid else "post"
 }
 start:=time.tick_now()
 tick:=engine.span_open()
 finished,stats:=engine.pack_upload_pass(&packs,context.temp_allocator,block=false,budget=0)
 engine.span_close(&spans,.Upload,tick)
 engine.span_frame_end(&spans,frame_count,0)
 fmt.printf("%d,%.3f,%d,%d,%s\n",frame_count,f64(time.tick_since(start))/1000,stats.units,stats.jobs,phase)
 if atlas==nil && len(finished)==0 {
  _,resident:=engine.mesh_table_find(&renderer.meshes,os.args[3] if len(os.args)==4 else "lod/bake")
  assert(!resident)
 }
 if len(finished)>0 {
  assert(renderer.meshes.count==len(engine.Primitive)+1)
  assert(finished[0].lines[0].id!=0)
  mesh,ok:=engine.mesh_lookup(&renderer.meshes,finished[0].lines[0].id)
  assert(ok)
  options:=mesh.lod.tiers[1].impostor
  if options.shader!="" {
   _,held:=engine.pack_asset_lookup(&packs,"bake",options.shader)
   assert(held)
  }
  atlas=options.atlas
  when EXPECT_MISSING {
   assert(atlas==nil)
   fmt.println("PASS: older Shader loads while its impostor remains unavailable")
   sg.commit()
   sapp.request_quit()
   return
  } else {assert(atlas!=nil && atlas.ready)}
 }
 if atlas!=nil {
  sg.begin_pass({attachments=target.attachments,action={colors={0={load_action=.CLEAR}}}})
  sg.apply_pipeline(pipeline)
  for view,i in ([2]sg.View{atlas.base_view,atlas.normal_view}) {
   sg.apply_viewport(i32(i*384),0,384,384,true)
   sg.apply_bindings({views={0=view},samplers={0=debug_sampler}})
   settings:=[4]f32{f32(capture_level),0,0,0}
   sg.apply_uniforms(0,{ptr=&settings,size=size_of(settings)})
   sg.draw(0,3,1)
  }
  sg.end_pass()
 }
 sg.commit()
 if atlas!=nil {
  pixels:=make([]byte,768*384*4,context.temp_allocator)
  assert(engine.platform_read_target(target.image,{768,384},pixels)=="")
  covered:=0
  for y in 0..<384 {for x in 0..<384 {if pixels[(y*768+x)*4+3]>=128 {covered+=1}}}
  fraction:=f64(covered)/f64(384*384)
  if capture_level==0 {coverage=fraction} else {assert(abs(fraction-coverage)<0.01)}
  fmt.printf("mip%d_coverage,%.5f\n",capture_level,fraction)
  if capture_level==0 {assert(engine.screenshot_write(os.args[2],{768,384},pixels)=="")}
  capture_level+=1
  if capture_level==5 {sapp.request_quit()}
 }
 assert(frame_count<600)
}

cleanup :: proc "c" () {
 context=saved
 engine.span_sink_write(&spans)
 engine.span_sink_destroy(&spans)
 engine.shader_table_destroy(&renderer.impostor_defaults)
 engine.packs_destroy(&packs)
 engine.mesh_table_destroy(&renderer.meshes)
 engine.sky_table_destroy(&renderer.skies)
 engine.image_table_destroy(&renderer.images)
 sg.shutdown()
}
