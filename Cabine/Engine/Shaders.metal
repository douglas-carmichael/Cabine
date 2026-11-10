//
//  Shaders.metal
//  Cabine
//
//  Forward PBR shading for the world and the driver's cab, plus glass and light-glare sprites.
//  All lighting is done in camera-relative world space (the camera sits at the origin).
//

#include <metal_stdlib>
#include "ShaderTypes.h"

using namespace metal;

constant float PI = 3.14159265359;

static inline float sq(float x) { return x * x; }

// MARK: - Vertex stage

struct VertexIn {
    float3 position [[attribute(0)]];
    float3 normal   [[attribute(1)]];
    float2 uv       [[attribute(2)]];
    float4 color    [[attribute(3)]];
    ushort2 matAux  [[attribute(4)]];
};

struct VSOut {
    float4 position [[position]];
    float3 worldPos;
    float3 normal;
    float2 uv;
    float4 color;
    float4 tint [[flat]];
    float highlight [[flat]];
    uint material [[flat]];
};

vertex VSOut vertexMain(VertexIn in [[stage_in]],
                        constant FrameUniforms &frame [[buffer(BUFFER_FRAME)]],
                        const device InstanceData *instances [[buffer(BUFFER_INSTANCES)]],
                        uint iid [[instance_id]])
{
    InstanceData inst = instances[iid];
    float4 wp = inst.model * float4(in.position, 1.0);
    VSOut out;
    out.position = frame.viewProj * wp;
    out.worldPos = wp.xyz;
    float3x3 nm = float3x3(inst.model[0].xyz, inst.model[1].xyz, inst.model[2].xyz);
    out.normal = nm * in.normal;
    out.uv = in.uv;
    out.color = in.color;
    out.tint = inst.tint;
    out.highlight = inst.misc.x;
    out.material = in.matAux.x;
    return out;
}

struct DepthOut {
    float4 position [[position]];
};

// Depth pre-pass of the cab (feeds the ambient-occlusion pass).
vertex DepthOut vertexDepth(VertexIn in [[stage_in]],
                            constant FrameUniforms &frame [[buffer(BUFFER_FRAME)]],
                            const device InstanceData *instances [[buffer(BUFFER_INSTANCES)]],
                            uint iid [[instance_id]])
{
    DepthOut out;
    out.position = frame.viewProj * (instances[iid].model * float4(in.position, 1.0));
    return out;
}

// Shadow map of the cab interior light.
vertex DepthOut vertexShadow(VertexIn in [[stage_in]],
                             constant FrameUniforms &frame [[buffer(BUFFER_FRAME)]],
                             const device InstanceData *instances [[buffer(BUFFER_INSTANCES)]],
                             uint iid [[instance_id]])
{
    DepthOut out;
    float4 wp = instances[iid].model * float4(in.position, 1.0);
    out.position = frame.cabShadowViewProj * (frame.cabFromWorld * wp);
    return out;
}

// MARK: - BRDF

struct Surface {
    float3 P;
    float3 N;
    float3 V;
    float3 diffuse;
    float3 f0;
    float a;        // GGX alpha (roughness squared)
    float NoV;
};

static inline float D_GGX(float NoH, float a) {
    float a2 = a * a;
    float d = (NoH * a2 - NoH) * NoH + 1.0;
    return a2 / (PI * d * d + 1e-7);
}

static inline float V_SmithGGX(float NoV, float NoL, float a) {
    return 0.5 / max(mix(2.0 * NoL * NoV, NoL + NoV, a), 1e-4);
}

static inline float3 F_Schlick(float3 f0, float VoH) {
    float f = pow(saturate(1.0 - VoH), 5.0);
    return f0 + (1.0 - f0) * f;
}

static inline float3 specularBRDF(Surface s, float3 L) {
    float3 H = normalize(s.V + L);
    float NoL = saturate(dot(s.N, L));
    float NoH = saturate(dot(s.N, H));
    float VoH = saturate(dot(s.V, H));
    return D_GGX(NoH, s.a) * V_SmithGGX(s.NoV, NoL, s.a) * F_Schlick(s.f0, VoH);
}

// Exact irradiance of an isotropic line emitter (intensity per metre), with horizon clipping,
// and a representative-point specular term.
static float3 evalLineLight(Surface s, GPULight l) {
    float3 L0 = l.positionRange.xyz - s.P;
    float3 Ld = l.axisRadius.xyz;
    float3 L1 = L0 + Ld;
    float lenSq = dot(Ld, Ld);
    float tC = saturate(-dot(L0, Ld) / lenSq);
    float distC = length(L0 + Ld * tC);
    float range = l.positionRange.w;
    float win = saturate(1.0 - sq(sq(distC / range)));
    win *= win;
    if (win <= 0.0) return float3(0.0);

    // Diffuse: clip the segment to the surface's upper hemisphere, then integrate analytically.
    float3 diffuse = float3(0.0);
    float f0 = dot(L0, s.N), f1 = dot(L1, s.N);
    if (f0 > 0.0 || f1 > 0.0) {
        float3 A = L0, B = L1;
        if (f0 < 0.0) A = L0 + (L1 - L0) * (f0 / (f0 - f1));
        if (f1 < 0.0) B = L1 + (L0 - L1) * (f1 / (f1 - f0));
        float3 AB = B - A;
        float len = length(AB);
        if (len > 1e-4) {
            float3 u = AB / len;
            float xa = dot(A, u);
            float xb = xa + len;
            float3 foot = A - u * xa;
            float h = max(length(foot), 0.03);
            float3 p = foot / h;
            float Np = dot(s.N, p), Nu = dot(s.N, u);
            float ra = sqrt(h * h + xa * xa), rb = sqrt(h * h + xb * xb);
            float E = Np * (xb / (h * rb) - xa / (h * ra)) - Nu * (1.0 / rb - 1.0 / ra);
            diffuse = s.diffuse * (max(E, 0.0) / PI);
        }
    }

    // Specular: closest point of the segment to the reflection ray.
    float3 R = reflect(-s.V, s.N);
    float RoL0 = dot(R, L0), RoLd = dot(R, Ld), L0oLd = dot(L0, Ld);
    float t = (RoL0 * RoLd - L0oLd) / max(lenSq - RoLd * RoLd, 1e-5);
    float3 Lr = L0 + Ld * saturate(t);
    float radius = l.axisRadius.w;
    float3 centerToRay = dot(Lr, R) * R - Lr;
    Lr += centerToRay * saturate(radius / (length(centerToRay) + 1e-5));
    float dr = max(length(Lr), 0.05);
    float3 L = Lr / dr;
    float lineAngle = saturate(sqrt(lenSq) / dr);
    float sphereAngle = saturate(radius / dr);
    float energy = (s.a / saturate(s.a + 0.5 * lineAngle)) * sq(s.a / saturate(s.a + 0.5 * sphereAngle));
    float NoL = saturate(dot(s.N, L));
    float3 spec = specularBRDF(s, L) * (energy * NoL * lineAngle / dr);

    return (diffuse + spec) * l.colorType.rgb * win;
}

// Beam shape of a spot light: a hot spot (t^exponent) on top of a faint wide flood.
// cone: x = cos(outer), y = 1 / (1 - cos(outer)), z = hot-spot exponent, w = flood level
static inline float spotProfile(float cosAngle, float4 cone) {
    float t = saturate((cosAngle - cone.x) * cone.y);
    return pow(t, cone.z) + cone.w * t * t;
}

static float3 evalLight(Surface s, GPULight l) {
    int type = int(l.colorType.w);
    if (type == LIGHT_LINE) return evalLineLight(s, l);

    float3 Lv = l.positionRange.xyz - s.P;
    float d2 = dot(Lv, Lv);
    float range = l.positionRange.w;
    float win = saturate(1.0 - sq(d2 / (range * range)));
    win *= win;
    if (win <= 0.0) return float3(0.0);
    float d = sqrt(d2);
    float3 L = Lv / max(d, 1e-4);
    float atten = win / max(d2, 0.01);
    if (type == LIGHT_SPOT) {
        atten *= spotProfile(dot(-L, l.axisRadius.xyz), l.cone);
        if (atten <= 0.0) return float3(0.0);
    }
    float radius = l.axisRadius.w;
    float3 R = reflect(-s.V, s.N);
    float3 centerToRay = dot(Lv, R) * R - Lv;
    float3 Lr = Lv + centerToRay * saturate(radius / (length(centerToRay) + 1e-5));
    float3 Ls = normalize(Lr);
    float sphereAngle = saturate(radius / max(d, 1e-4));
    float energy = sq(s.a / saturate(s.a + 0.5 * sphereAngle));
    float NoL = saturate(dot(s.N, L));
    float NoLs = saturate(dot(s.N, Ls));
    float3 diffuse = s.diffuse * (NoL / PI);
    float3 spec = specularBRDF(s, Ls) * (energy * NoLs);
    return (diffuse + spec) * l.colorType.rgb * atten;
}

// Representative position of a light, used for the cab's analytic window shadows.
static inline float3 lightAnchor(GPULight l, float3 P) {
    if (int(l.colorType.w) == LIGHT_LINE) {
        float3 L0 = l.positionRange.xyz - P;
        float3 Ld = l.axisRadius.xyz;
        float t = saturate(-dot(L0, Ld) / dot(Ld, Ld));
        // Bias towards the brightest (closest) part of the tube but keep some length for soft edges.
        return l.positionRange.xyz + Ld * t;
    }
    return l.positionRange.xyz;
}

// Light only reaches the cab interior through its window openings. Each opening is a rectangle in
// cab space; a fragment is lit when the segment to the light passes through one of them.
static float portalVisibility(float3 Xc, float3 Lc, constant FrameUniforms &frame) {
    float vis = 0.0;
    float3 d = Lc - Xc;
    for (int i = 0; i < frame.portalCount; i++) {
        float3 c = frame.portalCenter[i].xyz;
        float soft = frame.portalCenter[i].w;
        float3 u = frame.portalU[i].xyz;
        float3 v = frame.portalV[i].xyz;
        float3 n = cross(u, v);
        float denom = dot(d, n);
        if (abs(denom) < 1e-7) continue;
        float t = dot(c - Xc, n) / denom;
        if (t <= 0.0 || t >= 1.0) continue;
        float3 h = Xc + d * t - c;
        float lu = length(u), lv = length(v);
        float a = abs(dot(h, u)) / (lu * lu);
        float b = abs(dot(h, v)) / (lv * lv);
        // Penumbra widens with the fragment's distance behind the opening.
        float pen = soft * (0.3 + t * length(d));
        float va = 1.0 - smoothstep(1.0 - pen / lu, 1.0 + pen / lu, a);
        float vb = 1.0 - smoothstep(1.0 - pen / lv, 1.0 + pen / lv, b);
        vis = max(vis, va * vb);
    }
    return vis;
}

static float3 perturbNormal(float3 N, float3 P, float2 uv, float3 tn) {
    float3 dp1 = dfdx(P), dp2 = dfdy(P);
    float2 duv1 = dfdx(uv), duv2 = dfdy(uv);
    float3 dp2perp = cross(dp2, N), dp1perp = cross(N, dp1);
    float3 T = dp2perp * duv1.x + dp1perp * duv2.x;
    float3 B = dp2perp * duv1.y + dp1perp * duv2.y;
    float invmax = rsqrt(max(max(dot(T, T), dot(B, B)), 1e-20));
    return normalize(T * (tn.x * invmax) + B * (tn.y * invmax) + N * tn.z);
}

constexpr sampler surfaceSampler(address::repeat, filter::linear, mip_filter::linear, max_anisotropy(8));
constexpr sampler decalSampler(address::clamp_to_edge, filter::linear, mip_filter::linear, max_anisotropy(8));
constexpr sampler linearClamp(address::clamp_to_edge, filter::linear);
constexpr sampler shadowSampler(address::clamp_to_edge, filter::linear, compare_func::less_equal);

// What the cab's glossy surfaces "see": bright towards the windows, dim towards the interior.
static inline float3 cabEnvironment(float3 Rc, constant FrameUniforms &frame) {
    float window = smoothstep(-0.15, 0.75, -Rc.z * 0.8 + Rc.y * 0.35 + abs(Rc.x) * 0.25);
    return frame.cabFill.rgb * 0.6 + frame.cabAmbient.rgb * window * 1.4;
}

static float cabShadowTerm(float3 Xc, float3 Nc, constant FrameUniforms &frame, depth2d<float> shadowMap) {
    float4 sc = frame.cabShadowViewProj * float4(Xc + Nc * 0.004, 1.0);
    if (sc.w <= 0.0) return 1.0;
    float3 p = sc.xyz / sc.w;
    float2 uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) return 1.0;
    float texel = 1.0 / float(shadowMap.get_width());
    float sum = 0.0;
    const float2 taps[9] = {
        float2(0.0, 0.0), float2(-0.94, -0.40), float2(0.95, -0.77), float2(-0.09, -0.93), float2(0.34, 0.29),
        float2(-0.92, 0.46), float2(-0.38, 0.28), float2(0.97, 0.19), float2(0.19, 0.97)
    };
    for (int i = 0; i < 9; i++) {
        sum += shadowMap.sample_compare(shadowSampler, uv + taps[i] * texel * 2.2, p.z - 0.0012);
    }
    return sum / 9.0;
}

// MARK: - Main fragment stage

fragment float4 fragmentMain(VSOut in [[stage_in]],
                             bool frontFacing [[front_facing]],
                             constant FrameUniforms &frame [[buffer(BUFFER_FRAME)]],
                             constant DrawUniforms &draw [[buffer(BUFFER_DRAW)]],
                             const device GPULight *lights [[buffer(BUFFER_LIGHTS)]],
                             const device GPUMaterial *materials [[buffer(BUFFER_MATERIALS)]],
                             texture2d_array<float> surfAlbedo [[texture(TEXTURE_SURFACE_ALBEDO)]],
                             texture2d_array<float> surfNormal [[texture(TEXTURE_SURFACE_NORMAL)]],
                             texture2d<float> decalTex [[texture(TEXTURE_DECAL)]],
                             depth2d<float> cabShadow [[texture(TEXTURE_CAB_SHADOW)]],
                             texture2d<float> ssaoTex [[texture(TEXTURE_SSAO)]])
{
    GPUMaterial mat = materials[in.material];
    uint flags = uint(mat.params2.x);
    int space = int(draw.params.x);

    float3 Ng = normalize(in.normal);
    if ((flags & MATERIAL_FLAG_TWO_SIDED) != 0 && !frontFacing) Ng = -Ng;
    float3 N = Ng;
    float3 P = in.worldPos;
    float dist = length(P);
    float3 V = -P / max(dist, 1e-5);

    float3 base = mat.baseColor.rgb * in.color.rgb * in.tint.rgb;
    float rough = mat.params.x;
    float metallic = mat.params.y;
    float ao = in.color.a;
    float3 emissive = mat.emissive.rgb * in.tint.rgb * in.tint.a;

    int layer = int(mat.params.z);
    if (layer >= 0) {
        float2 suv = in.uv * mat.params.w;
        float4 a = surfAlbedo.sample(surfaceSampler, suv, layer);
        float4 nr = surfNormal.sample(surfaceSampler, suv, layer);
        base *= a.rgb;
        rough = saturate(nr.z * mat.params.x);
        ao *= nr.w;
        float2 nxy = (nr.xy * 2.0 - 1.0) * mat.params2.y;
        float3 tn = float3(nxy, sqrt(saturate(1.0 - dot(nxy, nxy))));
        N = perturbNormal(N, P, suv, tn);
    }
    if ((flags & (MATERIAL_FLAG_DECAL_ALBEDO | MATERIAL_FLAG_DECAL_EMISSIVE | MATERIAL_FLAG_DECAL_ALPHA)) != 0) {
        float4 d = decalTex.sample(decalSampler, in.uv);
        if ((flags & MATERIAL_FLAG_DECAL_ALPHA) != 0 && d.a < 0.5) discard_fragment();
        if ((flags & MATERIAL_FLAG_DECAL_ALBEDO) != 0) base *= d.rgb;
        if ((flags & MATERIAL_FLAG_DECAL_EMISSIVE) != 0) emissive *= d.rgb;
    }

    float maskAlpha = space == SPACE_CAB ? 0.0 : 1.0;
    if ((flags & MATERIAL_FLAG_UNLIT) != 0) {
        float3 c = emissive;
        if (space != SPACE_CAB) {
            float fog = 1.0 - exp(-dist * frame.fogColor.a);
            c = mix(c, frame.fogColor.rgb, fog);
        }
        return float4(c, maskAlpha);
    }

    // Specular anti-aliasing (geometric normal variance widens the lobe).
    float3 dndx = dfdx(Ng), dndy = dfdy(Ng);
    float variance = 0.25 * (dot(dndx, dndx) + dot(dndy, dndy));
    float a = max(rough * rough, 0.0015);
    a = sqrt(saturate(a * a + min(2.0 * variance, 0.18)));

    Surface s;
    s.P = P;
    s.N = N;
    s.V = V;
    s.NoV = max(dot(N, V), 1e-4);
    s.diffuse = base * (1.0 - metallic);
    s.f0 = mix(float3(0.04), base, metallic);
    s.a = a;

    float3 color = float3(0.0);

    if (space == SPACE_CAB) {
        float3 Xc = (frame.cabFromWorld * float4(P, 1.0)).xyz;
        float3 Nc = (frame.cabFromWorld * float4(Ng, 0.0)).xyz;
        float ssao = ssaoTex.sample(linearClamp, in.position.xy * frame.viewport.zw).r;
        ao *= ssao;

        // Exterior lights, shadowed by the cab shell (only the window openings let light in).
        for (uint i = 0; i < draw.lightCount; i++) {
            GPULight l = lights[draw.lightIndices[i]];
            float3 Lc = (frame.cabFromWorld * float4(lightAnchor(l, P), 1.0)).xyz;
            float vis = portalVisibility(Xc, Lc, frame);
            if (vis > 0.001) color += evalLight(s, l) * vis;
        }
        for (int i = 0; i < frame.dynamicLightCount; i++) {
            GPULight l = frame.dynamicLights[i];
            float3 Lc = (frame.cabFromWorld * float4(lightAnchor(l, P), 1.0)).xyz;
            float vis = portalVisibility(Xc, Lc, frame);
            if (vis > 0.001) color += evalLight(s, l) * vis;
        }
        color *= mix(1.0, ao, 0.5);

        // Interior lamp with a shadow map.
        if (frame.cabLightColor.r + frame.cabLightColor.g + frame.cabLightColor.b > 0.0) {
            float3 toL = frame.cabLightPos.xyz - Xc;
            float d2 = dot(toL, toL);
            float3 Lc = toL * rsqrt(max(d2, 1e-6));
            float cone = saturate((dot(-Lc, frame.cabLightDir.xyz) - frame.cabLightDir.w) * frame.cabLightColor.w);
            if (cone > 0.0) {
                float shadow = cabShadowTerm(Xc, Nc, frame, cabShadow);
                float3 Lw = (frame.worldFromCab * float4(Lc, 0.0)).xyz;
                float NoL = saturate(dot(N, Lw));
                float3 lit = (s.diffuse / PI + specularBRDF(s, Lw)) * NoL;
                color += lit * frame.cabLightColor.rgb * (cone * cone * shadow / max(d2, 0.01));
            }
        }

        // Ambient: light from the windows (mostly from the front and above) plus a little interior bounce.
        float hemi = saturate(0.55 - Nc.z * 0.35 + Nc.y * 0.25);
        float3 ambient = frame.cabAmbient.rgb * hemi + frame.cabFill.rgb;
        color += s.diffuse * ambient * ao;
        float3 Rc = (frame.cabFromWorld * float4(reflect(-V, N), 0.0)).xyz;
        float3 envF = s.f0 + (max(float3(1.0 - rough), s.f0) - s.f0) * pow(1.0 - s.NoV, 5.0);
        color += cabEnvironment(Rc, frame) * envF * ao * (1.0 - rough * 0.7);
    } else {
        for (uint i = 0; i < draw.lightCount; i++) {
            color += evalLight(s, lights[draw.lightIndices[i]]);
        }
        for (int i = 0; i < frame.dynamicLightCount; i++) {
            color += evalLight(s, frame.dynamicLights[i]);
        }
        float3 ambient = draw.ambient.rgb;
        color += (s.diffuse + s.f0 * (1.0 - rough) * 0.5) * ambient * ao;
        color *= mix(0.55, 1.0, ao);
    }

    color += emissive;

    if (in.highlight > 0.0) {
        float rim = pow(1.0 - s.NoV, 2.0);
        color += float3(1.0, 0.72, 0.30) * in.highlight * (0.02 + rim * 0.22);
    }

    if (space != SPACE_CAB) {
        float fog = 1.0 - exp(-dist * frame.fogColor.a);
        color = mix(color, frame.fogColor.rgb, fog);
    }
    return float4(color, maskAlpha);
}

// MARK: - Glass

// Windows and gauge covers. Output is premultiplied: rgb = light added by the pane (reflections, lit dirt),
// a = how much of the background the pane hides.
fragment float4 fragmentGlass(VSOut in [[stage_in]],
                              bool frontFacing [[front_facing]],
                              constant FrameUniforms &frame [[buffer(BUFFER_FRAME)]],
                              constant DrawUniforms &draw [[buffer(BUFFER_DRAW)]],
                              const device GPULight *lights [[buffer(BUFFER_LIGHTS)]],
                              const device GPUMaterial *materials [[buffer(BUFFER_MATERIALS)]],
                              texture2d_array<float> surfAlbedo [[texture(TEXTURE_SURFACE_ALBEDO)]])
{
    GPUMaterial mat = materials[in.material];
    float3 N = normalize(in.normal);
    if (!frontFacing) N = -N;
    float3 P = in.worldPos;
    float dist = length(P);
    float3 V = -P / max(dist, 1e-5);
    float NoV = max(dot(N, V), 1e-4);
    float fresnel = 0.04 + 0.96 * pow(1.0 - NoV, 5.0);

    Surface s;
    s.P = P;
    s.N = N;
    s.V = V;
    s.NoV = NoV;
    s.diffuse = float3(0.0);
    s.f0 = float3(0.04);
    s.a = max(sq(mat.params.x), 0.002);

    float3 Rc = (frame.cabFromWorld * float4(reflect(-V, N), 0.0)).xyz;
    float3 reflection = cabEnvironment(Rc, frame) * fresnel * mat.baseColor.rgb;

    // Dust and smears on the pane scatter whatever light falls on them.
    float dirtAmount = mat.params2.z;
    float3 scatter = float3(0.0);
    float dirt = 0.0;
    if (dirtAmount > 0.0) {
        float d = surfAlbedo.sample(surfaceSampler, in.uv * mat.params.w, 10).r;
        dirt = saturate(d * dirtAmount);
        float3 incoming = frame.cabAmbient.rgb * 0.6;
        for (uint i = 0; i < draw.lightCount; i++) {
            GPULight l = lights[draw.lightIndices[i]];
            float3 Lv = lightAnchor(l, P) - P;
            float d2 = dot(Lv, Lv);
            float range = l.positionRange.w;
            float win = saturate(1.0 - sq(d2 / (range * range)));
            float scale = int(l.colorType.w) == LIGHT_LINE ? min(length(l.axisRadius.xyz), sqrt(d2) * 2.0) : 1.0;
            incoming += l.colorType.rgb * (win * win * scale / max(d2, 0.25));
        }
        for (int i = 0; i < frame.dynamicLightCount; i++) {
            GPULight l = frame.dynamicLights[i];
            float3 Lv = l.positionRange.xyz - P;
            float d2 = dot(Lv, Lv);
            float3 L = Lv * rsqrt(max(d2, 1e-6));
            float range = l.positionRange.w;
            float win = saturate(1.0 - sq(d2 / (range * range)));
            float atten = win * win / max(d2, 0.25);
            if (int(l.colorType.w) == LIGHT_SPOT) {
                atten *= spotProfile(dot(-L, l.axisRadius.xyz), l.cone);
            }
            // Forward scattering: dirt glows most when looking towards the light.
            float phase = 0.25 + 1.5 * pow(saturate(dot(-V, L)), 6.0);
            incoming += l.colorType.rgb * atten * phase;
        }
        scatter = incoming * dirt * 0.0035;
    }

    float alpha = saturate(mat.baseColor.a + fresnel * 0.6 + dirt * 0.05);
    float3 color = reflection + scatter + mat.emissive.rgb;
    return float4(color, alpha);
}

// MARK: - Light glare sprites

struct SpriteInstance {
    float4 positionRadius;   // xyz: camera-relative position, w: radius in metres
    float4 color;            // rgb: radiance, a: minimum radius in pixels
};

struct SpriteOut {
    float4 position [[position]];
    float2 local;
    float3 color [[flat]];
};

vertex SpriteOut vertexSprite(uint vid [[vertex_id]],
                              uint iid [[instance_id]],
                              constant FrameUniforms &frame [[buffer(BUFFER_FRAME)]],
                              const device SpriteInstance *sprites [[buffer(BUFFER_INSTANCES)]])
{
    SpriteInstance sp = sprites[iid];
    const float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    float2 c = corners[vid];
    float3 viewPos = (frame.view * float4(sp.positionRadius.xyz, 1.0)).xyz;
    float depth = max(-viewPos.z, 0.01);
    // Keep distant lights at least a couple of pixels wide and conserve their energy.
    float pixelWorld = depth * 2.0 * frame.projParams.y * frame.viewport.w;
    float radius = sp.positionRadius.w;
    float minRadius = sp.color.a * pixelWorld;
    float r = max(radius, minRadius);
    float energy = sq(radius / r);
    viewPos.xy += c * r;
    SpriteOut out;
    float4 clip = float4(viewPos.x / (frame.projParams.z * frame.projParams.y),
                         viewPos.y / frame.projParams.y,
                         frame.projParams.x,
                         -viewPos.z);
    out.position = clip;
    out.local = c;
    float fog = exp(-length(sp.positionRadius.xyz) * frame.fogColor.a);
    out.color = sp.color.rgb * energy * fog;
    return out;
}

fragment float4 fragmentSprite(SpriteOut in [[stage_in]]) {
    float r2 = dot(in.local, in.local);
    if (r2 > 1.0) discard_fragment();
    float core = exp(-r2 * 9.0);
    float halo = sq(1.0 - sqrt(r2)) * 0.12;
    return float4(in.color * (core + halo), 0.0);
}
