//
//  ShaderTypes.h
//  Cabine
//
//  Structures shared between the Metal shaders and the Swift renderer.
//  This header is the Swift bridging header as well, so the layouts match by construction.
//

#ifndef ShaderTypes_h
#define ShaderTypes_h

#include <simd/simd.h>

#define MAX_DYNAMIC_LIGHTS 8
#define MAX_DRAW_LIGHTS    16
#define MAX_PORTALS        6

// Buffer binding slots
#define BUFFER_VERTICES   0
#define BUFFER_FRAME      1
#define BUFFER_DRAW       2
#define BUFFER_LIGHTS     3
#define BUFFER_MATERIALS  4
#define BUFFER_INSTANCES  5

// Texture binding slots (main pass)
#define TEXTURE_SURFACE_ALBEDO 0
#define TEXTURE_SURFACE_NORMAL 1
#define TEXTURE_DECAL          2
#define TEXTURE_CAB_SHADOW     3
#define TEXTURE_SSAO           4

// Light types
#define LIGHT_POINT 0
#define LIGHT_SPOT  1
#define LIGHT_LINE  2

// Material flags (stored as a float bit-set in GPUMaterial.params2.x)
#define MATERIAL_FLAG_DECAL_ALBEDO    1   // multiply base colour by the bound decal texture
#define MATERIAL_FLAG_DECAL_EMISSIVE  2   // emissive = decal texture colour * emissive
#define MATERIAL_FLAG_UNLIT           4   // skip lighting, output emissive only
#define MATERIAL_FLAG_GLASS           8   // transparent glass shading (transparent pass)
#define MATERIAL_FLAG_TWO_SIDED      16   // flip normal for back faces
#define MATERIAL_FLAG_DECAL_ALPHA    32   // discard where decal alpha < 0.5

// Draw spaces
#define SPACE_WORLD 0
#define SPACE_CAB   1

typedef struct {
    vector_float4 positionRange;   // xyz: camera-relative position (line lights: start point), w: range
    vector_float4 colorType;       // rgb: intensity, w: LIGHT_* type
    vector_float4 axisRadius;      // xyz: spot direction (unit) or line vector (end - start), w: source radius
    vector_float4 cone;            // spot: x: cos(outer), y: 1 / (1 - cos(outer)), z: hot-spot exponent, w: flood level
} GPULight;

typedef struct {
    vector_float4 baseColor;       // rgb linear albedo multiplier, a: opacity
    vector_float4 emissive;        // rgb linear radiance
    vector_float4 params;          // x: roughness, y: metallic, z: surface layer (-1 = none), w: uv scale
    vector_float4 params2;         // x: flags, y: normal strength, z: clear-coat, w: unused
} GPUMaterial;

typedef struct {
    matrix_float4x4 model;         // local -> camera-relative world
    vector_float4 tint;            // rgb: albedo & emissive multiplier, a: emissive multiplier
    vector_float4 misc;            // x: highlight amount, yzw: unused
} InstanceData;

typedef struct {
    vector_float4 params;          // x: SPACE_*, y: unused, z: unused, w: unused
    vector_float4 ambient;         // rgb: local ambient irradiance (bounce light), a: unused
    unsigned int lightCount;
    unsigned int pad0;
    unsigned int pad1;
    unsigned int pad2;
    unsigned int lightIndices[MAX_DRAW_LIGHTS];
} DrawUniforms;

typedef struct {
    matrix_float4x4 viewProj;          // camera-relative world -> clip
    matrix_float4x4 invViewProj;
    matrix_float4x4 prevViewProj;      // current camera-relative world -> previous frame clip
    matrix_float4x4 view;              // camera-relative world -> view (rotation only)
    matrix_float4x4 cabFromWorld;      // camera-relative world -> cab local
    matrix_float4x4 worldFromCab;
    matrix_float4x4 cabShadowViewProj; // cab local -> shadow clip
    vector_float4 viewport;            // w, h, 1/w, 1/h
    vector_float4 timeParams;          // x: time, y: dt, z: frame index, w: unused
    vector_float4 fogColor;            // rgb, a: density (1/m)
    vector_float4 cabAmbient;          // rgb: exterior light spilling into the cab, a: unused
    vector_float4 cabFill;             // rgb: interior fill ambient, a: unused
    vector_float4 cabLightPos;         // xyz: console light position (cab local), w: range
    vector_float4 cabLightDir;         // xyz: direction, w: cos(outer)
    vector_float4 cabLightColor;       // rgb: intensity, w: 1 / (cos(inner) - cos(outer))
    vector_float4 cabDomePos;          // xyz: dome light position (cab local), w: range
    vector_float4 cabDomeColor;        // rgb: intensity
    vector_float4 postParams;          // x: exposure, y: bloom strength, z: vignette, w: grain
    vector_float4 projParams;          // x: near, y: tan(fovY / 2), z: aspect, w: unused
    vector_float4 portalCenter[MAX_PORTALS];   // cab-local centre, w: softness
    vector_float4 portalU[MAX_PORTALS];        // half-extent vector along u
    vector_float4 portalV[MAX_PORTALS];        // half-extent vector along v
    int portalCount;
    int dynamicLightCount;
    int pad0;
    int pad1;
    GPULight dynamicLights[MAX_DYNAMIC_LIGHTS];
} FrameUniforms;

typedef struct {
    vector_float4 a;
    vector_float4 b;
    vector_float4 c;
    vector_float4 d;
} PostUniforms;

#endif /* ShaderTypes_h */
