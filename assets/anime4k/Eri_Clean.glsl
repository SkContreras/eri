//!HOOK MAIN
//!BIND HOOKED
//!DESC EriClean (block edges and chroma)

#define ERI_DEBLOCK 0.55
#define ERI_CHROMA 0.40

const vec3 eriLuma = vec3(0.2126, 0.7152, 0.0722);

// Only smooth a small step between two flat regions across an 8x8 or
// 16x16 boundary. A ramp, a line or a strong contour should stay intact.
vec3 eriBoundary(vec3 a, vec3 b, vec3 c, vec3 d) {
    float stepY = abs(dot(c - b, eriLuma));
    float sides = max(abs(dot(b - a, eriLuma)), abs(dot(d - c, eriLuma)));
    float flatness = 1.0 - smoothstep(0.006, 0.025, sides);
    float block = smoothstep(sides + 0.003, sides + 0.015, stepY);
    float weak = 1.0 - smoothstep(0.042, 0.095, length(c - b));
    return (c - b) * (flatness * block * weak);
}

// Bilateral weights reject both luminance edges and strongly colored lines.
float eriWeight(vec3 delta) {
    float dy = abs(dot(delta, eriLuma));
    return (1.0 - smoothstep(0.018, 0.075, dy))
         * (1.0 - smoothstep(0.06, 0.22, length(delta)));
}

vec4 hook() {
    vec4 base = HOOKED_tex(HOOKED_pos);
    vec3 c = base.rgb;
    vec3 l = HOOKED_texOff(vec2(-1, 0)).rgb;
    vec3 r = HOOKED_texOff(vec2(1, 0)).rgb;
    vec3 u = HOOKED_texOff(vec2(0, -1)).rgb;
    vec3 d = HOOKED_texOff(vec2(0, 1)).rgb;
    vec2 grid = mod(floor(HOOKED_pos * HOOKED_size), 8.0);
    vec3 stepFix = vec3(0.0);
    if (grid.x == 0.0) stepFix += eriBoundary(r, c, l, HOOKED_texOff(vec2(-2, 0)).rgb);
    if (grid.x == 7.0) stepFix += eriBoundary(l, c, r, HOOKED_texOff(vec2(2, 0)).rgb);
    if (grid.y == 0.0) stepFix += eriBoundary(d, c, u, HOOKED_texOff(vec2(0, -2)).rgb);
    if (grid.y == 7.0) stepFix += eriBoundary(u, c, d, HOOKED_texOff(vec2(0, 2)).rgb);
    vec3 diff = ((l-c) * eriWeight(l-c) + (r-c) * eriWeight(r-c)
               + (u-c) * eriWeight(u-c) + (d-c) * eriWeight(d-c)) * 0.25;
    vec3 chroma = diff - dot(diff, eriLuma);
    vec3 rgb = c + (0.30 * ERI_DEBLOCK) * stepFix + ERI_CHROMA * chroma;
    return vec4(clamp(rgb, 0.0, 1.0), base.a);
}
