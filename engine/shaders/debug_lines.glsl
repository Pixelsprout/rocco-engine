@header package engine
@header import sg "../sokol-odin/sokol/gfx"

@vs debug_line_vs
@glsl_options fixup_clipspace
layout(binding = 0) uniform debug_line_vs_params {
    // xy is the window size and z is the line width, in window pixels.
    vec4 screen;
};
in vec4 start_clip;
in vec4 stop_clip;
in vec4 color;
out vec4 v_color;

// Both ends are in front of the near plane, so w is above zero.
void main() {
    // x picks the end of the line and y the side of it.
    const vec2 corners[6] = vec2[6](vec2(0.0,-0.5), vec2(1.0,-0.5), vec2(1.0,0.5), vec2(0.0,-0.5), vec2(1.0,0.5), vec2(0.0,0.5));
    vec2 corner = corners[gl_VertexIndex];
    vec2 along = (stop_clip.xy / stop_clip.w - start_clip.xy / start_clip.w) * screen.xy;
    float len = length(along);
    vec2 dir = len > 0.0 ? along / len : vec2(1.0, 0.0);
    vec4 end = corner.x < 0.5 ? start_clip : stop_clip;
    vec2 offset = vec2(-dir.y, dir.x) * corner.y * screen.z;
    gl_Position = vec4(end.xy + offset * 2.0 / screen.xy * end.w, end.zw);
    v_color = color;
}
@end

@fs debug_line_fs
in vec4 v_color;
out vec4 frag_color;
void main() {
    frag_color = vec4(v_color.rgb * v_color.a, v_color.a);
}
@end
@program debug_line debug_line_vs debug_line_fs
