// Local SSIM contrast compensation for fractional reductions in mpv.
// PREKERNEL already holds the 2x reconstruction. Reuse it directly.
//!HOOK POSTKERNEL
//!BIND HOOKED
//!BIND PREKERNEL
//!WHEN PREKERNEL.w HOOKED.w > PREKERNEL.h HOOKED.h > *
//!DESC EriSSIM (contrast)

vec4 hook() {
    const vec3 y = vec3(0.2126, 0.7152, 0.0722);
    vec4 center = HOOKED_tex(HOOKED_pos);
    float luma = dot(center.rgb, y);
    vec2 sum = vec2(0.0);
    vec2 squares = vec2(0.0);
    float lo = luma;
    float hi = luma;
    // Compare the same neighbourhood before and after the reduction.
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            vec2 offset = vec2(i, j) * HOOKED_pt;
            float before = dot(PREKERNEL_tex(PREKERNEL_pos + offset).rgb, y);
            float after = dot(HOOKED_tex(HOOKED_pos + offset).rgb, y);
            vec2 pair = vec2(before, after);
            sum += pair;
            squares += pair * pair;
            lo = min(lo, before);
            hi = max(hi, before);
        }
    }
    vec2 mean = sum / 9.0;
    vec2 variance = max(squares / 9.0 - mean * mean, 0.0);
    const float c2 = 0.03 * 0.03;
    float gain = clamp(sqrt((variance.x + c2) / (variance.y + c2)), 1.0, 1.25);
    float delta = (gain - 1.0) * (luma - mean.y);
    delta = clamp(delta, max(lo - luma, -0.025), min(hi - luma, 0.025));
    return vec4(clamp(center.rgb + delta, 0.0, 1.0), center.a);
}
