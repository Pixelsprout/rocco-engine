void rocco_surface(inout Surface surface, SurfaceInput data) {
    surface.base_colour = vec3(0.1, 0.8, 0.2);
    surface.opacity = step(0.35, data.uv.x);
}
