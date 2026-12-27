// LICENSE
// =======
// Copyright (c) 2017-2019 Advanced Micro Devices, Inc. All rights reserved.
// -------
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation
// files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy,
// modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions:
// -------
// The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
// Software.
// -------
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
// WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE AUTHORS OR
// COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
// ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
// Adapted from FidelityFX CAS, sharpen-only, five samples. SDR only.
//!HOOK SCALED
//!BIND HOOKED
//!DESC EriCAS (sharpen)

#define ERI_CAS 0.35

vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    vec3 a = HOOKED_texOff(vec2(-1, 0)).rgb;
    vec3 b = HOOKED_texOff(vec2(1, 0)).rgb;
    vec3 d = HOOKED_texOff(vec2(0, -1)).rgb;
    vec3 e = HOOKED_texOff(vec2(0, 1)).rgb;
    vec3 c = center.rgb;
    vec3 lo = max(min(c, min(min(a, b), min(d, e))), 0.0);
    vec3 hi = max(lo, min(max(c, max(max(a, b), max(d, e))), 1.0));

    // Approximate linear light. A shared green weight avoids colour fringes.
    float peak = hi.g * hi.g;
    float amp = sqrt(clamp(min(lo.g * lo.g, 1.0 - peak) / max(peak, 1e-6), 0.0, 1.0));
    float w = -amp / (8.0 - 3.0 * 0.2);
    vec3 sum = a*a + b*b + d*d + e*e;
    vec3 sharp = sqrt(max((c*c + w * sum) / (1.0 + 4.0 * w), 0.0));
    return vec4(mix(c, clamp(sharp, lo, hi), ERI_CAS), center.a);
}
