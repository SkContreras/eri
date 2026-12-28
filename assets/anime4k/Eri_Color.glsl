//!HOOK MAIN
//!BIND HOOKED
//!DESC EriColor (SDR levels and matrix)

// Constants are set once per source. Positive temperature warms the image.
#define ERI_BLACK 0.0
#define ERI_TEMPERATURE 0.0
#define ERI_VIBRANCE 0.0
#define ERI_GAMMA 1.0
#define ERI_CONTRAST 1.0
#define ERI_MATRIX 0

vec3 eriRematrix(vec3 rgb, vec3 src, vec3 dst) {
    // Recover Cb and Cr from the already decoded R'G'B'. Change primaries
    // only on explicit request, without applying TV range expansion twice.
    float y = dot(rgb, src);
    vec2 rb = y + (rgb.rb - y) * (1.0 - dst.rb) / (1.0 - src.rb);
    return vec3(rb.x, (y - dot(rb, dst.rb)) / dst.g, rb.y);
}

vec4 hook() {
    vec4 base = HOOKED_tex(HOOKED_pos);
    vec3 c = base.rgb;
    const vec3 sd = vec3(0.299, 0.587, 0.114);
    const vec3 hd = vec3(0.2126, 0.7152, 0.0722);
#if ERI_MATRIX == 1
    c = eriRematrix(c, sd, hd);
#elif ERI_MATRIX == 2
    c = eriRematrix(c, hd, sd);
#endif
    c = (c - ERI_BLACK) / (1.0 - ERI_BLACK);
    c = (c - 0.5) * ERI_CONTRAST + 0.5;
    c *= vec3(1.0 + ERI_TEMPERATURE, 1.0, 1.0 - ERI_TEMPERATURE);
    c = pow(clamp(c, 0.0, 1.0), vec3(1.0 / ERI_GAMMA));
    float y = dot(c, hd);
    float chroma = max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
    c += (c - y) * ERI_VIBRANCE * (1.0 - smoothstep(0.0, 0.7, chroma));
    return vec4(clamp(c, 0.0, 1.0), base.a);
}
