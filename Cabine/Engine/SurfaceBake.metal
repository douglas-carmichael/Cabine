//
//  SurfaceBake.metal
//  Cabine
//
//  Procedural surface materials. Each layer is evaluated once at launch into a tiling texture array
//  (albedo + normal/roughness/occlusion) so the main pass gets mip-mapped, anisotropically filtered
//  detail without shipping any image assets.
//

#include <metal_stdlib>
#include "ShaderTypes.h"

using namespace metal;

struct BakeIn {
    float4 position [[position]];
    float2 uv;
};

struct SurfaceSample {
    float3 albedo;
    float height;   // metres
    float rough;
    float ao;
    float alpha;
};

static inline float sqr(float x) { return x * x; }
static inline float2 wrapP(float2 i, float2 period) { return i - period * floor(i / period); }

static inline float hash21(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

static inline float2 hash22(float2 p) {
    float3 p3 = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

// Tileable value noise: `p` in lattice units, repeating every `period` cells.
static float vnoise(float2 p, float2 period) {
    float2 i = floor(p), f = p - i;
    float2 w = f * f * (3.0 - 2.0 * f);
    float a = hash21(wrapP(i, period));
    float b = hash21(wrapP(i + float2(1, 0), period));
    float c = hash21(wrapP(i + float2(0, 1), period));
    float d = hash21(wrapP(i + float2(1, 1), period));
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

static float fbm(float2 uv, float2 freq, int octaves) {
    float s = 0.0, amp = 0.5, norm = 0.0;
    float2 f = freq;
    for (int o = 0; o < octaves; o++) {
        s += amp * vnoise(uv * f + float(o) * 17.0, f);
        norm += amp;
        f *= 2.0;
        amp *= 0.5;
    }
    return s / norm;
}

struct Cell {
    float f1;
    float f2;
    float2 id;
};

static Cell worley(float2 p, float2 period) {
    float2 i = floor(p), f = p - i;
    Cell c;
    c.f1 = 8.0;
    c.f2 = 8.0;
    c.id = float2(0.0);
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 g = float2(x, y);
            float2 id = wrapP(i + g, period);
            float2 r = g + hash22(id) * 0.8 + 0.1 - f;
            float d = dot(r, r);
            if (d < c.f1) {
                c.f2 = c.f1;
                c.f1 = d;
                c.id = id;
            } else if (d < c.f2) {
                c.f2 = d;
            }
        }
    }
    c.f1 = sqrt(c.f1);
    c.f2 = sqrt(c.f2);
    return c;
}

// 0 — tunnel masonry, sooty and stained (4 m)
static SurfaceSample layerTunnel(float2 uv) {
    SurfaceSample s;
    float n1 = fbm(uv, float2(4.0), 6);
    float n2 = fbm(uv + 0.31, float2(24.0), 4);
    float2 b = uv * float2(5.0, 12.0);
    float row = floor(b.y);
    b.x += 0.5 * fmod(row, 2.0);
    float2 bf = fract(b);
    float2 dj = min(bf, 1.0 - bf) * float2(0.8, 0.3333);
    float jd = min(dj.x, dj.y);
    float joint = (1.0 - smoothstep(0.003, 0.012, jd)) * (0.35 + 0.65 * smoothstep(0.35, 0.7, n2));
    float blockTone = hash21(wrapP(floor(b), float2(5.0, 12.0)));
    float streak = smoothstep(0.50, 0.78, fbm(uv + 0.7, float2(24.0, 2.0), 4));
    float3 c = mix(float3(0.105, 0.097, 0.088), float3(0.235, 0.215, 0.19), n1);
    c *= 0.8 + 0.4 * n2;
    c *= 0.94 + 0.12 * blockTone;
    c *= mix(1.0, 0.7, streak);
    c *= mix(1.0, 0.7, joint);
    s.albedo = c;
    s.height = -joint * 0.004 + (n1 - 0.5) * 0.012 + (n2 - 0.5) * 0.004;
    s.rough = 0.92 - 0.12 * n2;
    s.ao = 1.0 - joint * 0.35;
    s.alpha = 1.0;
    return s;
}

// 1 — glazed bevelled wall tile, 150 x 75 mm in running bond (1.2 m)
static SurfaceSample layerTile(float2 uv) {
    SurfaceSample s;
    float2 g = uv * float2(8.0, 16.0);
    float row = floor(g.y);
    g.x += 0.5 * fmod(row, 2.0);
    float2 cell = wrapP(floor(g), float2(8.0, 16.0));
    float2 f = fract(g);
    float2 dmm = min(f, 1.0 - f) * float2(150.0, 75.0);
    float d = min(dmm.x, dmm.y);
    float grout = 1.0 - smoothstep(0.9, 1.7, d);
    float bevel = smoothstep(1.2, 10.5, d);
    float profile = 1.0 - sqr(1.0 - bevel);
    float2 tilt = (hash22(cell + 3.7) - 0.5) * 2.0;
    float r1 = hash21(cell + 11.1);
    float r2 = hash21(cell + 23.9);
    float heightMM = profile * 2.6 + tilt.x * (f.x - 0.5) * 1.8 + tilt.y * (f.y - 0.5) * 1.0;
    heightMM += (fbm(uv, float2(32.0), 3) - 0.5) * 0.3;
    s.height = heightMM * 0.001;
    float3 glaze = float3(0.80, 0.80, 0.77) * (0.93 + 0.09 * r1);
    glaze = mix(glaze, glaze * float3(1.0, 0.98, 0.93), r2);
    float grime = fbm(uv + 0.5, float2(6.0), 5);
    float3 groutColor = float3(0.27, 0.25, 0.22) * (0.7 + 0.5 * grime);
    float dirtEdge = (1.0 - smoothstep(1.5, 7.0, d)) * (0.2 + 0.6 * grime);
    float3 c = mix(glaze, glaze * float3(0.60, 0.56, 0.48), dirtEdge * 0.6);
    c = mix(c, groutColor, grout);
    s.albedo = c;
    s.rough = mix(mix(0.09, 0.20, r2), 0.85, grout);
    s.rough = mix(s.rough, 0.5, dirtEdge * 0.5);
    s.ao = 1.0 - grout * 0.3;
    s.alpha = 1.0;
    return s;
}

// 2 — platform asphalt with fine aggregate and worn, slightly polished paths (2 m)
static SurfaceSample layerPlatform(float2 uv) {
    SurfaceSample s;
    float n = fbm(uv, float2(8.0), 5);
    float wear = fbm(uv + 0.2, float2(3.0), 4);
    Cell agg = worley(uv * 110.0, float2(110.0));
    float stone = 1.0 - smoothstep(0.12, 0.3, agg.f1);
    float tone = hash21(agg.id + 1.3);
    float3 c = float3(0.105, 0.105, 0.11) * (0.8 + 0.45 * n);
    c += stone * tone * 0.07;
    s.albedo = c;
    s.height = (stone * 0.0006 + (n - 0.5) * 0.0015);
    s.rough = mix(0.82, 0.46, smoothstep(0.35, 0.7, wear)) + stone * 0.05;
    s.ao = 1.0;
    s.alpha = 1.0;
    return s;
}

// 3 — track ballast (1.5 m)
static SurfaceSample layerBallast(float2 uv) {
    SurfaceSample s;
    Cell c1 = worley(uv * 34.0, float2(34.0));
    Cell c2 = worley(uv * 71.0 + 3.3, float2(71.0));
    float e1 = smoothstep(0.0, 0.28, c1.f2 - c1.f1);
    float e2 = smoothstep(0.0, 0.3, c2.f2 - c2.f1);
    float tone = hash21(c1.id + 5.1);
    float dust = fbm(uv, float2(5.0), 4);
    float3 col = mix(float3(0.085, 0.08, 0.075), float3(0.22, 0.20, 0.18), tone);
    col *= 0.75 + 0.5 * fbm(uv, float2(64.0), 3);
    col *= mix(0.4, 1.0, e1) * mix(0.75, 1.0, e2);
    col = mix(col, float3(0.13, 0.11, 0.09), smoothstep(0.45, 0.8, dust) * 0.5);
    s.albedo = col;
    s.height = (e1 * (0.5 + 0.5 * tone) * (1.0 - c1.f1 * 0.5) + e2 * 0.2) * 0.022;
    s.rough = 0.93;
    s.ao = mix(0.45, 1.0, e1);
    s.alpha = 1.0;
    return s;
}

// 4 — cast concrete (2 m)
static SurfaceSample layerConcrete(float2 uv) {
    SurfaceSample s;
    float n = fbm(uv, float2(5.0), 6);
    float fine = fbm(uv + 0.4, float2(96.0), 3);
    Cell pits = worley(uv * 70.0, float2(70.0));
    float pit = (1.0 - smoothstep(0.05, 0.13, pits.f1)) * step(0.6, hash21(pits.id + 9.0));
    float stain = smoothstep(0.55, 0.85, fbm(uv + 0.9, float2(10.0, 2.0), 4));
    float3 c = float3(0.40, 0.39, 0.37) * (0.78 + 0.4 * n) * (0.92 + 0.16 * fine);
    c *= mix(1.0, 0.6, stain);
    c *= mix(1.0, 0.5, pit);
    s.albedo = c;
    s.height = (n - 0.5) * 0.002 + (fine - 0.5) * 0.0006 - pit * 0.0015;
    s.rough = 0.86 - 0.1 * fine;
    s.ao = 1.0 - pit * 0.5;
    s.alpha = 1.0;
    return s;
}

// 5 — weathered, rusty steel (1 m)
static SurfaceSample layerRust(float2 uv) {
    SurfaceSample s;
    float n = fbm(uv, float2(6.0), 6);
    float fine = fbm(uv + 0.6, float2(48.0), 4);
    float r = smoothstep(0.32, 0.66, n + (fine - 0.5) * 0.3);
    float3 steel = float3(0.075, 0.072, 0.07);
    float3 rust = mix(float3(0.11, 0.058, 0.032), float3(0.19, 0.105, 0.055), fine);
    s.albedo = mix(steel, rust, r) * (0.8 + 0.4 * fine);
    s.height = r * 0.0008 + (fine - 0.5) * 0.0006;
    s.rough = mix(0.5, 0.92, r);
    s.ao = 1.0;
    s.alpha = 1.0;
    return s;
}

// 6 — brushed metal, grain along u (0.25 m)
static SurfaceSample layerBrushed(float2 uv) {
    SurfaceSample s;
    float streak = fbm(uv, float2(4.0, 256.0), 4);
    float fine = vnoise(uv * float2(16.0, 1024.0), float2(16.0, 1024.0));
    s.albedo = float3(0.9 + 0.1 * streak);
    s.height = (fine - 0.5) * 0.000012 + (streak - 0.5) * 0.00002;
    s.rough = 0.26 + 0.16 * streak + 0.06 * fine;
    s.ao = 1.0;
    s.alpha = 1.0;
    return s;
}

// 7 — moulded plastic with a fine leather-like grain (0.08 m)
static SurfaceSample layerPlastic(float2 uv) {
    SurfaceSample s;
    Cell c = worley(uv * 40.0, float2(40.0));
    float bump = smoothstep(0.0, 0.35, c.f2 - c.f1);
    float tone = hash21(c.id + 2.2);
    s.albedo = float3(0.94 + 0.06 * tone) * mix(0.9, 1.0, bump);
    s.height = bump * 0.00010;
    s.rough = 0.60 + 0.10 * tone;
    s.ao = mix(0.85, 1.0, bump);
    s.alpha = 1.0;
    return s;
}

// 8 — studded rubber flooring (0.2 m)
static SurfaceSample layerRubber(float2 uv) {
    SurfaceSample s;
    float2 f = fract(uv * 5.0) - 0.5;
    float r = length(f);
    float stud = 1.0 - smoothstep(0.26, 0.33, r);
    float n = fbm(uv, float2(16.0), 4);
    float3 c = float3(0.035, 0.036, 0.038) * (0.8 + 0.4 * n);
    c = mix(c + float3(0.035, 0.03, 0.025) * n, c, stud);   // dust settles between the studs
    s.albedo = c;
    s.height = stud * 0.0016;
    s.rough = mix(0.85, 0.62, stud);
    s.ao = mix(0.75, 1.0, stud);
    s.alpha = 1.0;
    return s;
}

// 9 — sprayed paint with a faint orange-peel texture (0.5 m)
static SurfaceSample layerPaint(float2 uv) {
    SurfaceSample s;
    float peel = fbm(uv, float2(64.0), 3);
    float dust = fbm(uv + 0.3, float2(5.0), 5);
    s.albedo = float3(0.95 + 0.05 * dust);
    s.height = (peel - 0.5) * 0.00007;
    s.rough = 0.30 + 0.18 * dust;
    s.ao = 1.0;
    s.alpha = 1.0;
    return s;
}

// 10 — dirt mask for glass: smears, dust specks and dried runs (1 m)
static SurfaceSample layerGlassDirt(float2 uv) {
    SurfaceSample s;
    float smear = pow(fbm(uv, float2(5.0), 6), 2.6) * 0.9;
    float specks = step(0.9965, hash21(floor(uv * 512.0))) * 0.8;
    float runs = smoothstep(0.66, 0.92, fbm(uv + 0.8, float2(72.0, 2.0), 3)) * 0.10;
    float wipe = smoothstep(0.55, 0.75, fbm(uv + 0.15, float2(2.0, 28.0), 3)) * 0.07;
    float m = saturate(smear + specks + runs + wipe);
    s.albedo = float3(m);
    s.height = 0.0;
    s.rough = 0.5;
    s.ao = 1.0;
    s.alpha = m;
    return s;
}

// 11 — perforated panel (0.08 m)
static SurfaceSample layerPerforated(float2 uv) {
    SurfaceSample s;
    float2 f = fract(uv * 8.0) - 0.5;
    float hole = 1.0 - smoothstep(0.20, 0.27, length(f));
    s.albedo = float3(mix(0.92, 0.05, hole));
    s.height = -hole * 0.0008;
    s.rough = 0.62;
    s.ao = 1.0 - hole * 0.7;
    s.alpha = 1.0;
    return s;
}

// 12 — diamond knurling (0.02 m)
static SurfaceSample layerKnurl(float2 uv) {
    SurfaceSample s;
    float a = abs(fract((uv.x + uv.y) * 10.0) - 0.5);
    float b = abs(fract((uv.x - uv.y) * 10.0) - 0.5);
    float h = 1.0 - (a + b);
    s.albedo = float3(mix(0.8, 1.0, h));
    s.height = h * 0.00035;
    s.rough = 0.42;
    s.ao = mix(0.7, 1.0, h);
    s.alpha = 1.0;
    return s;
}

// 13 — yellow / black hazard stripes (0.6 m)
static SurfaceSample layerHazard(float2 uv) {
    SurfaceSample s;
    float t = fract((uv.x + uv.y) * 3.0);
    float edge = 0.02;
    float y = smoothstep(0.0, edge, t) - smoothstep(0.5, 0.5 + edge, t);
    float wear = fbm(uv, float2(12.0), 5);
    float3 c = mix(float3(0.025), float3(0.80, 0.56, 0.02), y);
    c *= 0.7 + 0.45 * wear;
    c = mix(c, float3(0.20, 0.19, 0.18), smoothstep(0.62, 0.85, wear) * 0.6);
    s.albedo = c;
    s.height = 0.0;
    s.rough = 0.6;
    s.ao = 1.0;
    s.alpha = 1.0;
    return s;
}

// 14 — tactile warning studs (0.4 m)
static SurfaceSample layerTactile(float2 uv) {
    SurfaceSample s;
    float2 f = fract(uv * 8.0) - 0.5;
    float dome = 1.0 - smoothstep(0.20, 0.36, length(f));
    float n = fbm(uv, float2(10.0), 5);
    float3 c = float3(0.78, 0.55, 0.03) * (0.7 + 0.4 * n);
    c *= mix(0.62, 1.0, dome);
    s.albedo = c;
    s.height = dome * 0.004;
    s.rough = 0.62;
    s.ao = mix(0.8, 1.0, dome);
    s.alpha = 1.0;
    return s;
}

// 15 — neutral mottled noise for miscellaneous grime (1 m)
static SurfaceSample layerNoise(float2 uv) {
    SurfaceSample s;
    float n = fbm(uv, float2(6.0), 6);
    float fine = fbm(uv + 0.5, float2(64.0), 3);
    s.albedo = float3(0.62 + 0.38 * n) * (0.92 + 0.16 * fine);
    s.height = (fine - 0.5) * 0.0003;
    s.rough = 0.72 + 0.2 * n;
    s.ao = 1.0;
    s.alpha = 1.0;
    return s;
}

static SurfaceSample sampleLayer(int layer, float2 uv) {
    switch (layer) {
        case 0: return layerTunnel(uv);
        case 1: return layerTile(uv);
        case 2: return layerPlatform(uv);
        case 3: return layerBallast(uv);
        case 4: return layerConcrete(uv);
        case 5: return layerRust(uv);
        case 6: return layerBrushed(uv);
        case 7: return layerPlastic(uv);
        case 8: return layerRubber(uv);
        case 9: return layerPaint(uv);
        case 10: return layerGlassDirt(uv);
        case 11: return layerPerforated(uv);
        case 12: return layerKnurl(uv);
        case 13: return layerHazard(uv);
        case 14: return layerTactile(uv);
        default: return layerNoise(uv);
    }
}

struct BakeOut {
    float4 albedo [[color(0)]];
    float4 normal [[color(1)]];
};

// u.a: x = layer index, y = texel size (1 / resolution), z = physical size of one repeat in metres
fragment BakeOut fragmentBake(BakeIn in [[stage_in]], constant PostUniforms &u [[buffer(BUFFER_DRAW)]]) {
    int layer = int(u.a.x);
    float texel = u.a.y;
    float metres = texel * u.a.z;
    float3 albedo = float3(0.0);
    float3 normal = float3(0.0);
    float rough = 0.0, ao = 0.0, alpha = 0.0;
    // 2x2 supersampling keeps hard procedural edges clean before mip generation.
    for (int sy = 0; sy < 2; sy++) {
        for (int sx = 0; sx < 2; sx++) {
            float2 uv = fract(in.uv + (float2(sx, sy) - 0.5) * texel * 0.5);
            SurfaceSample s = sampleLayer(layer, uv);
            float hx = sampleLayer(layer, fract(uv + float2(texel, 0.0))).height;
            float hy = sampleLayer(layer, fract(uv + float2(0.0, texel))).height;
            normal += normalize(float3(-(hx - s.height) / metres, -(hy - s.height) / metres, 1.0));
            albedo += s.albedo;
            rough += s.rough;
            ao += s.ao;
            alpha += s.alpha;
        }
    }
    normal = normalize(normal);
    BakeOut out;
    out.albedo = float4(albedo * 0.25, alpha * 0.25);
    out.normal = float4(normal.xy * 0.5 + 0.5, rough * 0.25, ao * 0.25);
    return out;
}
