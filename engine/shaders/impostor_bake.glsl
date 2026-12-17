@header package engine
@header import sg "../sokol-odin/sokol/gfx"
@ctype mat4 Mat4
@vs impostor_bake_vs
@glsl_options fixup_clipspace
layout(binding=0) uniform bake_vertex { mat4 mvp; mat4 model; mat4 normal_model; vec4 render_time; vec4 draw_info; vec4 camera; vec4 reserved_vertex; };
in vec3 position;
in vec4 colour;
in vec3 normal;
in vec2 uv;
in vec4 tangent;
out vec4 v_colour;
out vec3 v_normal;
out vec2 v_uv;
out vec4 v_tangent;
void main() { gl_Position=mvp*vec4(position,1.0); v_colour=colour; v_normal=normal; v_uv=uv; v_tangent=tangent; }
@end
@fs impostor_bake_fs
layout(binding=1) uniform bake_material { vec4 tint; vec4 material; vec4 emissive; vec4 glow; vec4 maps; vec4 environment_params; };
layout(binding=0) uniform texture2D bake_base_tex;
layout(binding=0) uniform sampler bake_base_smp;
layout(binding=4) uniform texture2D bake_normal_tex;
layout(binding=4) uniform sampler bake_normal_smp;
in vec4 v_colour;
in vec3 v_normal;
in vec2 v_uv;
in vec4 v_tangent;
layout(location=0) out vec4 atlas_base;
layout(location=1) out vec4 atlas_normal_depth;
void main() {
 vec4 base=v_colour*tint*texture(sampler2D(bake_base_tex,bake_base_smp),v_uv);
 if(base.a < (maps.z==1.0 ? material.w : 0.001)) { discard; }
 vec3 n=normalize(v_normal);
 vec3 t=normalize(v_tangent.xyz-n*dot(n,v_tangent.xyz));
 vec3 b=cross(n,t)*v_tangent.w;
 vec3 mapped=texture(sampler2D(bake_normal_tex,bake_normal_smp),v_uv).xyz*2.0-1.0;
 mapped.xy*=maps.x;
 n=normalize(t*mapped.x+b*mapped.y+n*mapped.z);
 // Atlas alpha records geometric coverage after the source material cutoff.
 atlas_base=vec4(base.rgb,1.0);
 atlas_normal_depth=vec4(n*0.5+0.5,gl_FragCoord.z);
}
@end
@program impostor_bake impostor_bake_vs impostor_bake_fs
@vs impostor_post_vs
out vec2 post_uv;
void main() {
 vec2 p=vec2(float((gl_VertexIndex<<1)&2),float(gl_VertexIndex&2));
 gl_Position=vec4(p*2.0-1.0,0.0,1.0);
#if SOKOL_GLSL
 post_uv=p;
#else
 post_uv=vec2(p.x,1.0-p.y);
#endif
}
@end
@fs impostor_post_fs
layout(binding=0) uniform texture2D bake_input_base;
layout(binding=0) uniform sampler bake_input_smp;
layout(binding=1) uniform texture2D bake_input_normal;
layout(binding=1) uniform sampler post_normal_smp;
layout(binding=2) uniform texture2D bake_reference;
layout(binding=2) uniform sampler bake_reference_smp;
layout(binding=0) uniform bake_post { vec4 settings; };
in vec2 post_uv;
layout(location=0) out vec4 post_base;
layout(location=1) out vec4 post_normal;
vec4 read_base(ivec2 p,int level) {return texelFetch(sampler2D(bake_input_base,bake_input_smp),p,level);}
vec4 read_normal(ivec2 p,int level) {return texelFetch(sampler2D(bake_input_normal,post_normal_smp),p,level);}
void main() {
 int mode=int(settings.x),level=int(settings.y),grid=int(settings.z);
 ivec2 size=textureSize(sampler2D(bake_input_base,bake_input_smp),level);
 ivec2 p=min(ivec2(post_uv*vec2(size)),size-1);
 ivec2 cell=min(ivec2(post_uv*float(grid)),ivec2(grid-1));
 ivec2 lo=cell*size/grid,hi=(cell+1)*size/grid-1;
 if(mode==0) {
  vec4 base=read_base(p,level),normal=read_normal(p,level);
  float best=base.a;
  for(int y=-1;y<=1;y++)for(int x=-1;x<=1;x++) {
   ivec2 q=clamp(p+ivec2(x,y),lo,hi);
   vec4 candidate=read_base(q,level);
   if(candidate.a>best) {best=candidate.a;base.rgb=candidate.rgb;normal=read_normal(q,level);}
  }
  post_base=vec4(base.rgb,read_base(p,level).a);post_normal=normal;
 } else if(mode==1) {
  ivec2 outsize=max(size/2,ivec2(1));
  ivec2 q=min(ivec2(post_uv*vec2(outsize)),outsize-1)*2;
  vec4 base=vec4(0.0),normal=vec4(0.0);float weight=0.0;
  for(int y=0;y<2;y++)for(int x=0;x<2;x++) {
   ivec2 at=min(q+ivec2(x,y),size-1);
   vec4 b=read_base(at,level);base+=vec4(b.rgb*b.a,b.a);normal+=read_normal(at,level)*b.a;weight+=b.a;
  }
  post_base=vec4(base.rgb/max(weight,0.00001),base.a*0.25);post_normal=normal/max(weight,0.00001);
 } else if(mode==2||mode==3) {
  float histogram[32];for(int i=0;i<32;i++)histogram[i]=0.0;
  float covered=0.0,total=0.0;
  for(int y=lo.y;y<=hi.y;y++)for(int x=lo.x;x<=hi.x;x++) {
   float alpha=read_base(ivec2(x,y),level).a;
   histogram[clamp(int(alpha*31.0),0,31)]+=1.0;
   covered+=step(0.5,alpha);total+=1.0;
  }
  float target=texelFetch(sampler2D(bake_reference,bake_reference_smp),cell,0).r*total;
  float sum=0.0,threshold=1.0,probability=0.0;
  for(int i=31;i>=0;i--) {if(sum<target){threshold=(float(i)+0.5)/32.0;probability=clamp((target-sum)/max(histogram[i],1.0),0.0,1.0);}sum+=histogram[i];}
  post_base=mode==2 ? vec4(covered/max(total,1.0)) : vec4(threshold,probability,0.0,1.0);
  post_normal=vec4(0.0);
 } else {
  vec4 base=read_base(p,level);
  vec2 threshold=texelFetch(sampler2D(bake_reference,bake_reference_smp),cell,0).rg;
  if(mode==4) {
   int bin=clamp(int(threshold.r*32.0),0,31);
   int alpha_bin=clamp(int(base.a*31.0),0,31);
   uint hash=uint(p.x)*1664525u+uint(p.y)*1013904223u;
   hash=(hash^(hash>>16u))*2246822519u;
   float rank=float(hash&255u)/256.0;
   base.a=alpha_bin==bin ? (rank<threshold.g ? 0.504 : 0.496) : clamp(base.a*0.5/max(threshold.r,1.0/64.0),0.0,1.0);
  }
  post_base=base;post_normal=read_normal(p,level);
 }
}
@end
@program impostor_post impostor_post_vs impostor_post_fs
@fs impostor_debug_fs
layout(binding=0) uniform texture2D bake_debug_tex;
layout(binding=0) uniform sampler bake_debug_smp;
layout(binding=0) uniform bake_debug_params { vec4 debug_settings; };
in vec2 post_uv;
out vec4 debug_colour;
void main() {debug_colour=textureLod(sampler2D(bake_debug_tex,bake_debug_smp),post_uv,debug_settings.x);}
@end
@program impostor_debug impostor_post_vs impostor_debug_fs
