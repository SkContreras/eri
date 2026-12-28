//!HOOK MAIN
//!BIND HOOKED
//!DESC EriAA (diagonal edges)

#define ERI_AA 0.25

// Directional antialiasing in SDR. Use both axes of a Sobel gradient so
// the central two pixels of a 2:1 staircase do not look like a vertical edge.
float eriThinLine(float a, float b) {
    return max(min(a, b), min(-a, -b));
}

vec4 hook() {
    vec4 base = HOOKED_tex(HOOKED_pos);
    const vec3 k = vec3(0.2126, 0.7152, 0.0722);
    vec3 nw = HOOKED_texOff(vec2(-1, -1)).rgb;
    vec3 ne = HOOKED_texOff(vec2(1, -1)).rgb;
    vec3 sw = HOOKED_texOff(vec2(-1, 1)).rgb;
    vec3 se = HOOKED_texOff(vec2(1, 1)).rgb;
    vec3 l = HOOKED_texOff(vec2(-1, 0)).rgb;
    vec3 r = HOOKED_texOff(vec2(1, 0)).rgb;
    vec3 u = HOOKED_texOff(vec2(0, -1)).rgb;
    vec3 d = HOOKED_texOff(vec2(0, 1)).rgb;

    vec2 g = vec2(dot(ne + se - nw - sw + 2.0 * (r - l), k),
                  dot(sw + se - nw - ne + 2.0 * (d - u), k));
    vec2 a = abs(g);
    float diagonal = min(a.x, a.y) / max(0.001, max(a.x, a.y));
    float amount = smoothstep(0.16, 0.65, length(g)) * smoothstep(0.12, 0.55, diagonal);
    // A local maximum/minimum between two opposing neighbours is likely
    // ink, a highlight or text. Preserve it even at a bend in the line.
    vec4 dy = vec4(dot(l - base.rgb, k), dot(r - base.rgb, k),
                   dot(u - base.rgb, k), dot(d - base.rgb, k));
    float thin = max(eriThinLine(dy.x, dy.y), eriThinLine(dy.z, dy.w));
    amount *= 1.0 - smoothstep(0.03, 0.10, thin);
    // The middle of an already antialiased ramp has neighbours on both
    // sides of its luminance. A jagged step is close to either endpoint.
    float above = max(0.0, max(max(dy.x, dy.y), max(dy.z, dy.w)));
    float below = max(0.0, -min(min(dy.x, dy.y), min(dy.z, dy.w)));
    float endpoint = abs(above - below) / max(above + below, 0.001);
    amount *= smoothstep(0.25, 0.80, endpoint);
    vec3 axis = a.x > a.y ? u + d : l + r;
    vec3 corner = g.x * g.y > 0.0 ? ne + sw : nw + se;
    vec3 tangent = 0.5 * mix(axis, corner, diagonal);
    vec3 candidate = mix(tangent, 0.25 * (l + r + u + d), 0.4);
    vec3 delta = candidate - base.rgb;
    float peak = max(abs(delta.r), max(abs(delta.g), abs(delta.b)));
    // Bound the correction while preserving the direction in RGB space.
    return vec4(base.rgb + delta * (ERI_AA * amount * min(1.0, 0.14 / max(peak, 0.001))), base.a);
}
