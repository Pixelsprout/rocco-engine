layout(binding=0) uniform engine_vertex {
 mat4 mvp; mat4 model; mat4 normal_model;
 vec4 render_time; vec4 draw_info; vec4 camera; vec4 reserved_vertex;
};
out vec3 imp_plane;
void main() {
 vec2 corners[6]=vec2[6](vec2(-1,-1),vec2(1,-1),vec2(1,1),vec2(-1,-1),vec2(1,1),vec2(-1,1));
 vec3 d=normalize((inverse(model)*vec4(camera.xyz,1)).xyz-draw_info.xyz);
 vec3 right=normalize(cross(abs(d.y)>0.999?vec3(0,0,1):vec3(0,1,0),d));
 vec3 up=cross(d,right);
 imp_plane=draw_info.xyz+(right*corners[gl_VertexIndex].x+up*corners[gl_VertexIndex].y)*draw_info.w;
 gl_Position=mvp*model*vec4(imp_plane,1);
}
