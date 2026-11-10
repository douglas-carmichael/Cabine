//
//  RenderScene.swift
//  Cabine
//
//  Plain-data description of one frame, produced by the game and consumed by the renderer.
//

import Foundation
import Metal
import simd

typealias TextureID = Int

/// Layers of the procedurally baked surface texture array (see SurfaceBake.metal).
enum SurfaceLayer: Int, CaseIterable {
    case tunnel = 0, tile, platform, ballast, concrete, rust, brushed, plastic, rubber, paint
    case glassDirt, perforated, knurl, hazard, tactile, noise

    /// Metres covered by one repeat of the texture.
    var size: Float {
        switch self {
        case .tunnel: 4
        case .tile: 1.2
        case .platform: 2
        case .ballast: 1.5
        case .concrete: 2
        case .rust: 1
        case .brushed: 0.25
        case .plastic: 0.08
        case .rubber: 0.2
        case .paint: 0.5
        case .glassDirt: 1
        case .perforated: 0.08
        case .knurl: 0.02
        case .hazard: 0.6
        case .tactile: 0.4
        case .noise: 1
        }
    }
}

/// Table of materials referenced by index from every vertex. Entries can be changed at runtime
/// (lamps switching on, screens lighting up) without touching any geometry.
final class MaterialLibrary {
    private(set) var materials: [GPUMaterial] = []

    /// - Parameter roughness: absolute roughness for untextured materials; a multiplier on the texture's own
    ///   roughness when `layer` is set (defaults to 1 in that case).
    @discardableResult
    func add(color: Vec3 = Vec3(1, 1, 1), alpha: Float = 1, roughness: Float? = nil, metallic: Float = 0,
             layer: SurfaceLayer? = nil, uvScale: Float? = nil, normalStrength: Float = 1,
             emissive: Vec3 = .zero, flags: Int32 = 0, extra: Float = 0) -> UInt16 {
        let rough = roughness ?? (layer == nil ? 0.5 : 1.0)
        let scale = uvScale ?? (layer.map { 1 / $0.size } ?? 1)
        let m = GPUMaterial(baseColor: Vec4(color, alpha),
                            emissive: Vec4(emissive, 0),
                            params: Vec4(rough, metallic, Float(layer?.rawValue ?? -1), scale),
                            params2: Vec4(Float(flags), normalStrength, extra, 0))
        materials.append(m)
        precondition(materials.count < 65_535, "Too many materials")
        return UInt16(materials.count - 1)
    }

    var count: Int { materials.count }

    /// Forgets every material added after the first `count`: those of a world that has been let go.
    func truncate(to count: Int) {
        if count < materials.count { materials.removeSubrange(count...) }
    }

    func setEmissive(_ id: UInt16, _ emissive: Vec3) {
        materials[Int(id)].emissive = Vec4(emissive, 0)
    }

    func setColor(_ id: UInt16, _ color: Vec3) {
        materials[Int(id)].baseColor = Vec4(color, materials[Int(id)].baseColor.w)
    }
}

/// Light stored in double-precision world space; converted to camera-relative floats every frame.
struct WorldLight {
    enum Kind { case point, spot, line }

    var kind: Kind = .point
    var position: DVec3
    var end: DVec3 = .zero              // line lights: far end of the tube
    var direction: Vec3 = Vec3(0, -1, 0) // spot lights
    var color: Vec3
    var range: Float
    var radius: Float = 0.05
    var outerAngle: Float = 0.9          // radians (spot): where the beam fades to nothing
    var spotExponent: Float = 8          // larger = tighter hot spot
    var spotFlood: Float = 0.03          // wide, dim spill around the hot spot
    var intensity: Float = 1             // runtime multiplier (signals, flicker, switches)
    /// Strength and size of the glare sprite drawn at the light's position (0 = none).
    var glare: Float = 0
    var glareRadius: Float = 0.25
    /// When non-zero, the glare is only seen from in front of the lamp (signals face approaching trains).
    var glareFacing: Vec3 = .zero
    /// Chainage interval the light can influence, used to bin lights into world chunks.
    var sMin: Double = 0
    var sMax: Double = 0

    func gpu(relativeTo camera: DVec3) -> GPULight {
        let p = Vec3(position - camera)
        switch kind {
        case .point:
            return GPULight(positionRange: Vec4(p, range), colorType: Vec4(color * intensity, Float(LIGHT_POINT)),
                            axisRadius: Vec4(0, -1, 0, radius), cone: .zero)
        case .spot:
            let co = cos(outerAngle)
            return GPULight(positionRange: Vec4(p, range), colorType: Vec4(color * intensity, Float(LIGHT_SPOT)),
                            axisRadius: Vec4(simd_normalize(direction), radius), cone: Vec4(co, 1 / max(1 - co, 1e-4), spotExponent, spotFlood))
        case .line:
            return GPULight(positionRange: Vec4(p, range), colorType: Vec4(color * intensity, Float(LIGHT_LINE)),
                            axisRadius: Vec4(Vec3(end - position), radius), cone: .zero)
        }
    }
}

struct RenderCamera {
    var position: DVec3 = .zero
    /// Camera-to-world rotation (columns are the camera's right, up and backward axes).
    var rotation: Mat3 = matrix_identity_float3x3
    var fovY: Float = radians(60)
    var near: Float = 0.05
}

struct DrawItem {
    var mesh: GPUMesh
    /// Local → camera-relative world.
    var model: Mat4
    var space: Int32 = SPACE_WORLD
    var lights: [UInt32] = []
    var ambient: Vec3 = .zero
    var tint: Vec4 = Vec4(1, 1, 1, 1)
    var highlight: Float = 0
    /// When set, the mesh is drawn once per entry and `model` / `tint` / `highlight` are ignored.
    var instances: [InstanceData]? = nil
}

struct SpriteInstance {
    var positionRadius: Vec4
    var color: Vec4
}

struct CabLighting {
    /// Camera-relative world → cab local.
    var cabFromWorld: Mat4 = .identity
    var ambient: Vec3 = .zero            // exterior light spilling in through the windows
    var fill: Vec3 = .zero               // faint interior bounce
    var lampPosition: Vec3 = .zero       // cab local
    var lampDirection: Vec3 = Vec3(0, -1, 0)
    var lampColor: Vec3 = .zero
    var lampInnerAngle: Float = radians(40)
    var lampOuterAngle: Float = radians(62)
    /// Window openings: centre, half-extent u, half-extent v (cab local) and edge softness.
    var portals: [(center: Vec3, u: Vec3, v: Vec3, softness: Float)] = []
}

struct PostSettings {
    var exposureKey: Float = 0.27
    /// How strongly the eye adapts: 0 keeps a fixed exposure, 1 normalises every scene to the same brightness.
    var adaptation: Float = 0.5
    var minLuminance: Float = 0.004
    var maxLuminance: Float = 8.0
    var bloomStrength: Float = 0.085
    var vignette: Float = 0.28
    var grain: Float = 0.012
    var fade: Float = 1
    var saturation: Float = 1
    var motionBlur: Bool = true
    var shutter: Float = 0.5
    /// Use MetalFX to upscale when rendering below the output resolution.
    var sharpUpscaling: Bool = true
    var ambientOcclusion: Bool = true
    var ssaoRadius: Float = 0.05
    var ssaoIntensity: Float = 0.75
}

struct RenderScene {
    var camera = RenderCamera()
    /// Set when the camera teleports so motion blur and eye adaptation do not smear across the cut.
    var cameraCut = false
    var time: Float = 0
    var dt: Float = 1 / 60
    var renderScale: Float = 1

    var worldDraws: [DrawItem] = []
    var cabDraws: [DrawItem] = []
    var sprites: [SpriteInstance] = []
    var lights: [GPULight] = []
    var dynamicLights: [GPULight] = []
    var materials: [GPUMaterial] = []

    var fogColor: Vec3 = Vec3(0.004, 0.004, 0.005)
    var fogDensity: Float = 0.0022
    var cab = CabLighting()
    var post = PostSettings()
}

/// Geometry uploaded to the GPU.
final class GPUMesh {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let submeshes: [Submesh]
    let boundsMin: Vec3
    let boundsMax: Vec3
    let vertexCount: Int
    let indexCount: Int

    init?(device: MTLDevice, data: MeshData, label: String) {
        guard !data.vertices.isEmpty, !data.indices.isEmpty,
              let vb = data.vertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }),
              let ib = data.indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
        else { return nil }
        vb.label = "\(label).vertices"
        ib.label = "\(label).indices"
        vertexBuffer = vb
        indexBuffer = ib
        submeshes = data.submeshes
        boundsMin = data.boundsMin
        boundsMax = data.boundsMax
        vertexCount = data.vertices.count
        indexCount = data.indices.count
    }
}
