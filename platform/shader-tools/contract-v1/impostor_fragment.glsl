layout(binding=6) uniform impostor_params {
 mat4 imp_mvp; mat4 imp_model; mat4 imp_normal;
 vec4 imp_options; vec4 imp_bounds; vec4 imp_camera; vec4 imp_reserved;
};
in vec3 imp_plane;
vec3 imp_direction(vec2 p) { return normalize(vec3((p.x+p.y)*0.5,1.0-max(abs(p.x),abs(p.y)),(p.x-p.y)*0.5)); }
void imp_frame(vec2 cell, out vec4 base, out vec4 nd, out vec3 local) {
 float grid=imp_options.y;
 vec3 d=imp_direction(cell/(grid-1.0)*2.0-1.0);
 vec3 right=normalize(cross(abs(d.y)>0.999?vec3(0,0,1):vec3(0,1,0),d));
 vec3 up=cross(d,right);
 vec3 offset=imp_plane-imp_bounds.xyz;
 vec2 uv=vec2(dot(offset,right),dot(offset,up))/(2.0*imp_bounds.w)+0.5;
#if !SOKOL_GLSL
 uv.y=1.0-uv.y;
#endif
 vec2 coord=(cell+clamp(uv,vec2(0.001),vec2(0.999)))/grid;
 base=texture(sampler2D(base_tex,base_smp),coord);
 nd=texture(sampler2D(normal_tex,normal_smp),coord);
 if(any(lessThan(uv,vec2(0)))||any(greaterThan(uv,vec2(1)))) base.a=0.0;
 local=imp_bounds.xyz+right*dot(offset,right)+up*dot(offset,up)+d*(4.0*imp_bounds.w*(nd.a-0.5));
}
float imp_bayer() { const int b[16]=int[16](0,8,2,10,12,4,14,6,3,11,1,9,15,7,13,5); ivec2 p=ivec2(gl_FragCoord.xy)&ivec2(3);return(float(b[p.y*4+p.x])+0.5)/16.0; }
void impostor_sample() {
 vec3 d=normalize((inverse(imp_model)*vec4(imp_camera.xyz,1)).xyz-imp_bounds.xyz);
 d.y=abs(d.y); d/=max(abs(d.x)+d.y+abs(d.z),0.00001);
 vec2 oct=vec2(d.x+d.z,d.x-d.z)*0.5+0.5;
 vec2 point=clamp(oct*(imp_options.y-1.0),vec2(0),vec2(imp_options.y-1.001));
 vec2 cell=floor(point), f=fract(point);
 vec2 a=cell,b=cell+vec2(1,0),c=cell+vec2(0,1);
 vec3 w=vec3(1.0-f.x-f.y,f.x,f.y);
 if(f.x+f.y>1.0){a=cell+vec2(1);b=cell+vec2(0,1);c=cell+vec2(1,0);w=vec3(f.x+f.y-1.0,1.0-f.x,1.0-f.y);}
 vec4 ba,bb,bc,na,nb,nc;vec3 pa,pb,pc;
 imp_frame(a,ba,na,pa);imp_frame(b,bb,nb,pb);imp_frame(c,bc,nc,pc);
 imp_base=ba*w.x+bb*w.y+bc*w.z;
 imp_keep=imp_base.a>=0.5;
 float weight=environment_params.w;
 imp_keep=imp_keep && (weight==0.0 || ((weight>0.0)==(imp_bayer()<abs(weight))));
 vec3 local=w.x>=w.y&&w.x>=w.z?pa:(w.y>=w.z?pb:pc);
 v_world=(imp_model*vec4(local,1)).xyz;
 vec4 clip=imp_mvp*vec4(v_world,1);imp_depth=clip.z/clip.w;
 imp_nrm=normalize((imp_normal*vec4((na.rgb*w.x+nb.rgb*w.y+nc.rgb*w.z)*2.0-1.0,0)).xyz);
 v_nrm=imp_nrm;v_geometry=imp_nrm;v_col=vec4(1);v_uv=vec2(0);v_tng=vec4(1,0,0,1);v_time=0;v_instance_tint=vec4(1);
}
