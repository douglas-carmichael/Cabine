//
//  PostShaders.metal
//  Cabine
//
//  Screen-space passes: ambient occlusion for the cab, motion blur, bloom, eye adaptation and the
//  final tone-mapped composite.
//

#include <metal_stdlib>
#include "ShaderTypes.h"

using namespace metal;

constexpr sampler linearClampPost(address::clamp_to_edge, filter::linear);
constexpr sampler pointClampPost(address::clamp_to_edge, filter::nearest);

struct FSOut {
    float4 position [[position]];
    float2 uv;
};

vertex FSOut vertexFullscreen(uint vid [[vertex_id]]) {
    FSOut out;
    float2 p = float2((vid << 1) & 2, vid & 2);
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(p.x, 1.0 - p.y);
    return out;
}

static inline float interleavedGradientNoise(float2 p) {
    return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715))));
}

static inline float3 viewPosFromDepth(float2 uv, float d, constant FrameUniforms &frame) {
    float z = frame.projParams.x / max(d, 1e-7);
    float2 ndc = float2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0);
    return float3(ndc.x * frame.projParams.z * frame.projParams.y * z, ndc.y * frame.projParams.y * z, -z);
}

// MARK: - Scalable ambient obscurance (cab interior only)

// u.a: x = world radius, y = intensity, z = bias, w = unused
// u.b: xy = texel size of the depth texture
fragment float4 fragmentSSAO(FSOut in [[stage_in]],
                             constant FrameUniforms &frame [[buffer(BUFFER_FRAME)]],
                             constant PostUniforms &u [[buffer(BUFFER_DRAW)]],
                             depth2d<float> depthTex [[texture(0)]])
{
    float2 uv = in.uv;
    float d = depthTex.sample(pointClampPost, uv);
    if (d <= 0.0) return float4(1.0);
    float2 px = u.b.xy;
    float3 P = viewPosFromDepth(uv, d, frame);

    float dl = depthTex.sample(pointClampPost, uv - float2(px.x, 0.0));
    float dr = depthTex.sample(pointClampPost, uv + float2(px.x, 0.0));
    float du = depthTex.sample(pointClampPost, uv - float2(0.0, px.y));
    float dd = depthTex.sample(pointClampPost, uv + float2(0.0, px.y));
    float3 dx = abs(dl - d) < abs(dr - d)
        ? P - viewPosFromDepth(uv - float2(px.x, 0.0), dl, frame)
        : viewPosFromDepth(uv + float2(px.x, 0.0), dr, frame) - P;
    float3 dy = abs(du - d) < abs(dd - d)
        ? P - viewPosFromDepth(uv - float2(0.0, px.y), du, frame)
        : viewPosFromDepth(uv + float2(0.0, px.y), dd, frame) - P;
    float3 n = normalize(cross(dy, dx));

    float radius = u.a.x;
    float z = -P.z;
    float screenRadius = radius / (2.0 * frame.projParams.y * z);   // in units of screen height
    screenRadius = min(screenRadius, 0.25);
    const int taps = 14;
    float rnd = interleavedGradientNoise(in.position.xy) * 6.2831853;
    float r2 = radius * radius;
    float sum = 0.0;
    for (int i = 0; i < taps; i++) {
        float alpha = (float(i) + 0.5) / float(taps);
        float ang = alpha * 6.2831853 * 5.0 + rnd;
        float2 off = float2(cos(ang) / frame.projParams.z, sin(ang)) * (alpha * screenRadius);
        float2 suv = uv + off;
        float ds = depthTex.sample(pointClampPost, suv);
        if (ds <= 0.0) continue;
        float3 Q = viewPosFromDepth(suv, ds, frame);
        float3 v = Q - P;
        float vv = dot(v, v);
        float vn = dot(v, n);
        float f = max(r2 - vv, 0.0);
        sum += f * f * f * max((vn - u.a.z * z) / (vv + 1e-5), 0.0);
    }
    float ao = max(0.0, 1.0 - u.a.y * 5.0 * sum / (float(taps) * r2 * r2 * r2));
    return float4(ao);
}

// Depth-aware separable blur. u.a: xy = direction * texel, z = near plane
fragment float4 fragmentSSAOBlur(FSOut in [[stage_in]],
                                 constant PostUniforms &u [[buffer(BUFFER_DRAW)]],
                                 texture2d<float> aoTex [[texture(0)]],
                                 depth2d<float> depthTex [[texture(1)]])
{
    float d0 = depthTex.sample(pointClampPost, in.uv);
    if (d0 <= 0.0) return float4(1.0);
    float z0 = u.a.z / d0;
    const float weights[4] = { 0.30, 0.22, 0.10, 0.03 };
    float sum = aoTex.sample(pointClampPost, in.uv).r * weights[0];
    float wsum = weights[0];
    for (int i = 1; i < 4; i++) {
        for (int sgn = -1; sgn <= 1; sgn += 2) {
            float2 suv = in.uv + u.a.xy * float(i * sgn);
            float ds = depthTex.sample(pointClampPost, suv);
            if (ds <= 0.0) continue;
            float z = u.a.z / ds;
            float w = weights[i] * exp(-abs(z - z0) / (0.02 * z0 + 0.002));
            sum += aoTex.sample(pointClampPost, suv).r * w;
            wsum += w;
        }
    }
    return float4(sum / wsum);
}

// MARK: - Camera motion blur

// The world is static and the cab is rigidly attached to the camera, so velocity can be derived from
// depth alone. The alpha channel of the scene marks world pixels (1) versus cab pixels (0).
// u.a: x = shutter fraction, y = maximum blur length (uv units)
fragment float4 fragmentMotionBlur(FSOut in [[stage_in]],
                                   constant FrameUniforms &frame [[buffer(BUFFER_FRAME)]],
                                   constant PostUniforms &u [[buffer(BUFFER_DRAW)]],
                                   texture2d<float> hdr [[texture(0)]],
                                   depth2d<float> depthTex [[texture(1)]])
{
    float4 c0 = hdr.sample(linearClampPost, in.uv);
    if (c0.a < 0.5) return c0;
    float d = depthTex.sample(pointClampPost, in.uv);
    if (d <= 0.0) return c0;
    float2 ndc = float2(in.uv.x * 2.0 - 1.0, 1.0 - in.uv.y * 2.0);
    float4 wp = frame.invViewProj * float4(ndc, d, 1.0);
    wp /= wp.w;
    float4 pc = frame.prevViewProj * float4(wp.xyz, 1.0);
    if (pc.w <= 0.0) return c0;
    float2 vel = (ndc - pc.xy / pc.w) * float2(0.5, -0.5) * u.a.x;
    float len = length(vel);
    if (len < 0.0004) return c0;
    if (len > u.a.y) vel *= u.a.y / len;
    const int taps = 10;
    float jitter = interleavedGradientNoise(in.position.xy) - 0.5;
    float3 sum = c0.rgb;
    float wsum = 1.0;
    for (int i = 0; i < taps; i++) {
        float t = (float(i) + 0.5 + jitter) / float(taps) - 0.5;
        float4 c = hdr.sample(linearClampPost, in.uv + vel * t);
        sum += c.rgb * c.a;
        wsum += c.a;
    }
    return float4(sum / wsum, c0.a);
}

// MARK: - Bloom

static inline float luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

// u.a: xy = source texel size, z = 1 for the first pass (firefly suppression)
fragment float4 fragmentBloomDown(FSOut in [[stage_in]],
                                  constant PostUniforms &u [[buffer(BUFFER_DRAW)]],
                                  texture2d<float> src [[texture(0)]])
{
    float2 t = u.a.xy;
    float2 uv = in.uv;
    float3 a = src.sample(linearClampPost, uv + t * float2(-2, -2)).rgb;
    float3 b = src.sample(linearClampPost, uv + t * float2(0, -2)).rgb;
    float3 c = src.sample(linearClampPost, uv + t * float2(2, -2)).rgb;
    float3 d = src.sample(linearClampPost, uv + t * float2(-2, 0)).rgb;
    float3 e = src.sample(linearClampPost, uv).rgb;
    float3 f = src.sample(linearClampPost, uv + t * float2(2, 0)).rgb;
    float3 g = src.sample(linearClampPost, uv + t * float2(-2, 2)).rgb;
    float3 h = src.sample(linearClampPost, uv + t * float2(0, 2)).rgb;
    float3 i = src.sample(linearClampPost, uv + t * float2(2, 2)).rgb;
    float3 j = src.sample(linearClampPost, uv + t * float2(-1, -1)).rgb;
    float3 k = src.sample(linearClampPost, uv + t * float2(1, -1)).rgb;
    float3 l = src.sample(linearClampPost, uv + t * float2(-1, 1)).rgb;
    float3 m = src.sample(linearClampPost, uv + t * float2(1, 1)).rgb;
    float3 result;
    if (u.a.z > 0.5) {
        // Karis average on the five 2x2 groups keeps single hot pixels from flickering.
        float3 g0 = (a + b + d + e) * 0.25;
        float3 g1 = (b + c + e + f) * 0.25;
        float3 g2 = (d + e + g + h) * 0.25;
        float3 g3 = (e + f + h + i) * 0.25;
        float3 g4 = (j + k + l + m) * 0.25;
        float w0 = 0.125 / (1.0 + luma(g0));
        float w1 = 0.125 / (1.0 + luma(g1));
        float w2 = 0.125 / (1.0 + luma(g2));
        float w3 = 0.125 / (1.0 + luma(g3));
        float w4 = 0.5 / (1.0 + luma(g4));
        result = (g0 * w0 + g1 * w1 + g2 * w2 + g3 * w3 + g4 * w4) / (w0 + w1 + w2 + w3 + w4);
    } else {
        result = e * 0.125 + (a + c + g + i) * 0.03125 + (b + d + f + h) * 0.0625 + (j + k + l + m) * 0.125;
    }
    return float4(max(result, 0.0), 1.0);
}

// 3x3 tent upsample; blended additively into the next larger level. u.a: xy = texel * radius, z = weight
fragment float4 fragmentBloomUp(FSOut in [[stage_in]],
                                constant PostUniforms &u [[buffer(BUFFER_DRAW)]],
                                texture2d<float> src [[texture(0)]])
{
    float2 t = u.a.xy;
    float2 uv = in.uv;
    float3 s = src.sample(linearClampPost, uv).rgb * 4.0;
    s += (src.sample(linearClampPost, uv + float2(t.x, 0)).rgb + src.sample(linearClampPost, uv - float2(t.x, 0)).rgb +
          src.sample(linearClampPost, uv + float2(0, t.y)).rgb + src.sample(linearClampPost, uv - float2(0, t.y)).rgb) * 2.0;
    s += src.sample(linearClampPost, uv + t).rgb + src.sample(linearClampPost, uv - t).rgb +
         src.sample(linearClampPost, uv + float2(t.x, -t.y)).rgb + src.sample(linearClampPost, uv + float2(-t.x, t.y)).rgb;
    return float4(s * (u.a.z / 16.0), 1.0);
}

// MARK: - Eye adaptation

// Meters the upper-centre of the frame (the windscreen) and eases towards it.
// u.a: x = adaptation rate when brightening, y = rate when darkening, z = min luminance, w = max luminance
// u.b: x = dt, y = 1 on the first frame
fragment float4 fragmentExposure(FSOut in [[stage_in]],
                                 constant PostUniforms &u [[buffer(BUFFER_DRAW)]],
                                 texture2d<float> src [[texture(0)]],
                                 texture2d<float> prev [[texture(1)]])
{
    float sum = 0.0;
    float wsum = 0.0;
    for (int y = 0; y < 7; y++) {
        for (int x = 0; x < 9; x++) {
            float2 uv = float2(mix(0.12, 0.88, (float(x) + 0.5) / 9.0), mix(0.06, 0.66, (float(y) + 0.5) / 7.0));
            float2 c = (uv - float2(0.5, 0.34)) * float2(1.6, 2.2);
            float w = exp(-dot(c, c) * 2.0);
            sum += log(max(luma(src.sample(linearClampPost, uv).rgb), 1e-5)) * w;
            wsum += w;
        }
    }
    float target = clamp(exp(sum / wsum), u.a.z, u.a.w);
    float previous = prev.sample(pointClampPost, float2(0.5)).r;
    if (u.b.y > 0.5 || !(previous > 0.0)) return float4(target);
    float rate = target > previous ? u.a.x : u.a.y;
    float lum = previous + (target - previous) * (1.0 - exp(-u.b.x * rate));
    return float4(lum);
}

// MARK: - Final composite

static inline float3 RRTAndODTFit(float3 v) {
    float3 a = v * (v + 0.0245786) - 0.000090537;
    float3 b = v * (0.983729 * v + 0.4329510) + 0.238081;
    return a / b;
}

static inline float3 acesFitted(float3 color) {
    const float3x3 inputMat = float3x3(float3(0.59719, 0.07600, 0.02840),
                                       float3(0.35458, 0.90834, 0.13383),
                                       float3(0.04823, 0.01566, 0.83777));
    const float3x3 outputMat = float3x3(float3(1.60475, -0.10208, -0.00327),
                                        float3(-0.53108, 1.10813, -0.07276),
                                        float3(-0.07367, -0.00605, 1.07602));
    color = inputMat * color;
    color = RRTAndODTFit(color);
    color = outputMat * color;
    return saturate(color);
}

static inline float3 linearToSRGB(float3 c) {
    float3 lo = c * 12.92;
    float3 hi = 1.055 * pow(max(c, 0.0), float3(1.0 / 2.4)) - 0.055;
    return select(hi, lo, c <= 0.0031308);
}

// u.a: x = exposure key, y = bloom strength, z = vignette strength, w = grain strength
// u.b: x = time, y = fade (0 = black, 1 = normal), z = saturation, w = adaptation strength (0 = fixed exposure, 1 = full)
fragment float4 fragmentComposite(FSOut in [[stage_in]],
                                  constant PostUniforms &u [[buffer(BUFFER_DRAW)]],
                                  texture2d<float> hdr [[texture(0)]],
                                  texture2d<float> bloom [[texture(1)]],
                                  texture2d<float> lum [[texture(2)]])
{
    float3 scene = hdr.sample(linearClampPost, in.uv).rgb;
    float3 glow = bloom.sample(linearClampPost, in.uv).rgb;
    float adapted = max(lum.sample(pointClampPost, float2(0.5)).r, 1e-4);
    float exposure = u.a.x * pow(adapted, -u.b.w);
    float3 color = (scene + glow * u.a.y) * exposure;

    float2 c = in.uv - 0.5;
    float vig = 1.0 - u.a.z * smoothstep(0.25, 0.95, dot(c, c) * 2.2);
    color *= vig;

    color = acesFitted(color);
    float l = luma(color);
    color = mix(float3(l), color, u.b.z);
    color *= u.b.y;

    float3 encoded = linearToSRGB(color);
    float n1 = interleavedGradientNoise(in.position.xy + fract(u.b.x) * 61.0);
    float n2 = interleavedGradientNoise(in.position.yx + fract(u.b.x * 1.37) * 113.0);
    encoded += (n1 - 0.5) * u.a.w * (1.0 - l * 0.6);
    encoded += (n1 + n2 - 1.0) / 255.0;
    return float4(encoded, 1.0);
}

// Plain copy (used when presenting an offscreen image).
fragment float4 fragmentCopy(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {
    return src.sample(linearClampPost, in.uv);
}
