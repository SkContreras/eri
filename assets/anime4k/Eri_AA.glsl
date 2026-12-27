//!HOOK MAIN
//!BIND HOOKED
//!DESC EriAA (diagonal edges)

#define ERI_AA 0.25

vec4 hook() {
    vec4 base = HOOKED_tex(HOOKED_pos);
    const vec3 k = vec3(0.2126, 0.7152, 0.0722);
    vec3 nw = HOOKED_texOff(vec2(-1, -1)).rgb;
    vec3 ne = HOOKED_texOff(vec2(1, -1)).rgb;
    vec3 sw = HOOKED_texOff(vec2(-1, 1)).rgb;
    vec3 se = HOOKED_texOff(vec2(1, 1)).rgb;
    vec2 g = vec2(dot(ne + se - nw - sw, k), dot(sw + se - nw - ne, k));
    vec2 a = abs(g);
    float diagonal = min(a.x, a.y) / max(0.001, max(a.x, a.y));
    float amount = smoothstep(0.10, 0.45, length(g)) * smoothstep(0.2, 0.8, diagonal);
    // Average only along the tangent that most closely matches the center.
    vec3 pair = g.x * g.y > 0.0 ? (ne + sw) * 0.5 : (nw + se) * 0.5;
    amount *= 1.0 - smoothstep(0.12, 0.35, length(pair - base.rgb));
    return vec4(mix(base.rgb, pair, ERI_AA * amount), base.a);
}
