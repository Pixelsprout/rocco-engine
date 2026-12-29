// Three physical pixels, outside the selected shape. It ignores scene depth,
// so a house behind a tree keeps its whole outline.
const int REACH = 4;
const float WIDTH = 3.0;

vec4 rocco_post(PostInput data) {
    vec4 colour = sample_scene_colour(data.uv);
    if (sample_selection_coverage(data.uv).r > 0.5) { return colour; }
    float nearest = float(REACH) + 1.0;
    for (int y = -REACH; y <= REACH; y++) {
        for (int x = -REACH; x <= REACH; x++) {
            vec2 offset = vec2(x, y);
            if (sample_selection_coverage(data.uv + offset * data.pixel_size).r > 0.5) {
                nearest = min(nearest, length(offset));
            }
        }
    }
    return mix(colour, param_outline(), clamp(WIDTH + 1.0 - nearest, 0.0, 1.0));
}
