//!HOOK MAIN
//!BIND HOOKED
//!DESC Sameeri-Detail

// Native-size line enhancement after Restore. Work on luma so colored edges
// stay aligned. Ignore small compression variations and limit overshoot.
vec4 hook() {
    const vec3 luma = vec3(0.2126, 0.7152, 0.0722);
    vec4 base = HOOKED_tex(HOOKED_pos);
    float y = dot(base.rgb, luma);
    vec2 dx = vec2(HOOKED_pt.x, 0.0);
    vec2 dy = vec2(0.0, HOOKED_pt.y);
    float n = dot(HOOKED_tex(HOOKED_pos - dy).rgb, luma);
    float s = dot(HOOKED_tex(HOOKED_pos + dy).rgb, luma);
    float w = dot(HOOKED_tex(HOOKED_pos - dx).rgb, luma);
    float e = dot(HOOKED_tex(HOOKED_pos + dx).rgb, luma);
    float lo = min(y, min(min(n, s), min(w, e)));
    float hi = max(y, max(max(n, s), max(w, e)));
    float contrast = hi - lo;
    float detail = y - 0.25 * (n + s + w + e);
    float gain = 1.15 * smoothstep(0.018, 0.11, contrast);
    float margin = min(0.022, contrast * 0.10);
    float delta = clamp(detail * gain, max(-0.075, lo - y - margin),
                                      min( 0.075, hi - y + margin));
    return vec4(clamp(base.rgb + vec3(delta), 0.0, 1.0), base.a);
}
