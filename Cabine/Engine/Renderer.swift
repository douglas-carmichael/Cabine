//
//  Renderer.swift
//  Cabine
//
//  Forward HDR renderer: cab shadow map → cab depth pre-pass → ambient occlusion → 4x MSAA main pass
//  → motion blur → bloom → eye adaptation → tone-mapped composite.
//

import Foundation
import Metal
import MetalFX
import simd

enum RendererError: Error {
    case noDevice
    case missingLibrary
    case missingFunction(String)
    case resourceCreationFailed(String)
}

/// Bump allocator over a shared buffer; one arena per in-flight frame.
private final class FrameArena {
    let buffer: MTLBuffer
    let capacity: Int
    private(set) var offset = 0

    init?(device: MTLDevice, capacity: Int) {
        guard let b = device.makeBuffer(length: capacity, options: .storageModeShared) else { return nil }
        b.label = "FrameArena"
        buffer = b
        self.capacity = capacity
    }

    func reset() { offset = 0 }

    func allocate(_ size: Int, alignment: Int = 256) -> (pointer: UnsafeMutableRawPointer, offset: Int)? {
        let aligned = (offset + alignment - 1) & ~(alignment - 1)
        guard aligned + size <= capacity else { return nil }
        offset = aligned + size
        return (buffer.contents() + aligned, aligned)
    }

    func write<T>(_ value: T) -> Int? {
        guard let (p, off) = allocate(MemoryLayout<T>.stride) else { return nil }
        p.storeBytes(of: value, as: T.self)
        return off
    }

    func write<T>(array: [T]) -> Int? {
        let bytes = max(MemoryLayout<T>.stride * array.count, 16)
        guard let (p, off) = allocate(bytes) else { return nil }
        array.withUnsafeBytes { src in
            if let base = src.baseAddress, src.count > 0 { p.copyMemory(from: base, byteCount: src.count) }
        }
        return off
    }
}

@MainActor
final class Renderer {
    static let sampleCount = 4
    static let hdrFormat: MTLPixelFormat = .rgba16Float
    static let depthFormat: MTLPixelFormat = .depth32Float
    static let bloomFormat: MTLPixelFormat = .rg11b10Float
    static let bloomLevels = 6
    static let shadowSize = 2048
    static let surfaceSize = 1024

    let device: MTLDevice
    let queue: MTLCommandQueue
    let outputFormat: MTLPixelFormat

    private let library: MTLLibrary
    private let vertexDescriptor: MTLVertexDescriptor

    private let pMain: MTLRenderPipelineState
    private let pGlass: MTLRenderPipelineState
    private let pSprite: MTLRenderPipelineState
    private let pDepth: MTLRenderPipelineState
    private let pShadow: MTLRenderPipelineState
    private let pSSAO: MTLRenderPipelineState
    private let pSSAOBlur: MTLRenderPipelineState
    private let pMotionBlur: MTLRenderPipelineState
    private let pBloomDown: MTLRenderPipelineState
    private let pBloomUp: MTLRenderPipelineState
    private let pExposure: MTLRenderPipelineState
    private let pComposite: MTLRenderPipelineState
    private let pCopy: MTLRenderPipelineState

    // MetalFX spatial upscaling from the internal resolution to the drawable
    private struct Upscaler {
        var scaler: any MTLFXSpatialScaler
        var input: MTLTexture
        var output: MTLTexture
        var key: [Int]
    }
    private var upscaler: Upscaler?
    private var pendingUpscalerKey: [Int] = []
    private var pendingUpscalerFrames = 0

    private let dsWrite: MTLDepthStencilState
    private let dsRead: MTLDepthStencilState
    private let dsShadow: MTLDepthStencilState

    private var surfaceAlbedo: MTLTexture
    private var surfaceNormal: MTLTexture
    private let whiteTexture: MTLTexture
    private let shadowMap: MTLTexture
    private let luminance: [MTLTexture]
    private var luminanceIndex = 0
    private var exposureValid = false

    /// Registered textures by `TextureID`. A released slot is empty until another texture takes it.
    private var textures: [MTLTexture?] = []
    private var freeTextures: [TextureID] = []

    private struct Targets {
        var width: Int
        var height: Int
        var hdrMSAA: MTLTexture
        var depthMSAA: MTLTexture
        var hdrResolve: MTLTexture
        var depthResolve: MTLTexture
        var hdrBlurred: MTLTexture
        var bloom: [MTLTexture]
        var aoDepth: MTLTexture
        var aoA: MTLTexture
        var aoB: MTLTexture
    }
    private var targets: Targets?

    private var arenas: [FrameArena] = []
    private var frameIndex = 0
    private let inflight = DispatchSemaphore(value: 3)
    private var previousViewProj: Mat4?
    private var previousCameraPosition: DVec3 = .zero

    /// Rolling statistics for the debug overlay.
    private(set) var lastDrawCount = 0
    private(set) var lastTriangleCount = 0

    // MARK: Setup

    init(device: MTLDevice, outputFormat: MTLPixelFormat = .bgra8Unorm) throws {
        self.device = device
        self.outputFormat = outputFormat
        guard let queue = device.makeCommandQueue() else { throw RendererError.resourceCreationFailed("command queue") }
        queue.label = "Cabine.main"
        self.queue = queue
        guard let library = device.makeDefaultLibrary() else { throw RendererError.missingLibrary }
        self.library = library

        precondition(MemoryLayout<Vertex>.stride == 40, "Vertex layout must match the vertex descriptor")
        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float3
        vd.attributes[0].offset = 0
        vd.attributes[1].format = .float3
        vd.attributes[1].offset = 12
        vd.attributes[2].format = .float2
        vd.attributes[2].offset = 24
        vd.attributes[3].format = .uchar4Normalized
        vd.attributes[3].offset = 32
        vd.attributes[4].format = .ushort2
        vd.attributes[4].offset = 36
        for i in 0..<5 { vd.attributes[i].bufferIndex = Int(BUFFER_VERTICES) }
        vd.layouts[0].stride = MemoryLayout<Vertex>.stride
        vd.layouts[0].stepFunction = .perVertex
        vertexDescriptor = vd

        func pipeline(_ label: String, vertex: String, fragment: String?, colors: [MTLPixelFormat], depth: MTLPixelFormat?,
                      samples: Int = 1, blend: Blend = .opaque, mesh: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.label = label
            guard let vf = library.makeFunction(name: vertex) else { throw RendererError.missingFunction(vertex) }
            d.vertexFunction = vf
            if let fragment {
                guard let ff = library.makeFunction(name: fragment) else { throw RendererError.missingFunction(fragment) }
                d.fragmentFunction = ff
            }
            if mesh { d.vertexDescriptor = vd }
            d.rasterSampleCount = samples
            for (i, format) in colors.enumerated() {
                let a = d.colorAttachments[i]!
                a.pixelFormat = format
                switch blend {
                case .opaque:
                    a.isBlendingEnabled = false
                case .premultiplied:
                    a.isBlendingEnabled = true
                    a.sourceRGBBlendFactor = .one
                    a.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    a.sourceAlphaBlendFactor = .zero
                    a.destinationAlphaBlendFactor = .one
                case .additive:
                    a.isBlendingEnabled = true
                    a.sourceRGBBlendFactor = .one
                    a.destinationRGBBlendFactor = .one
                    a.sourceAlphaBlendFactor = .zero
                    a.destinationAlphaBlendFactor = .one
                }
            }
            if let depth { d.depthAttachmentPixelFormat = depth }
            return try device.makeRenderPipelineState(descriptor: d)
        }

        let hdr = Renderer.hdrFormat, depth = Renderer.depthFormat, msaa = Renderer.sampleCount
        pMain = try pipeline("main", vertex: "vertexMain", fragment: "fragmentMain", colors: [hdr], depth: depth, samples: msaa, mesh: true)
        pGlass = try pipeline("glass", vertex: "vertexMain", fragment: "fragmentGlass", colors: [hdr], depth: depth, samples: msaa, blend: .premultiplied, mesh: true)
        pSprite = try pipeline("sprite", vertex: "vertexSprite", fragment: "fragmentSprite", colors: [hdr], depth: depth, samples: msaa, blend: .additive)
        pDepth = try pipeline("depth", vertex: "vertexDepth", fragment: nil, colors: [], depth: depth, mesh: true)
        pShadow = try pipeline("shadow", vertex: "vertexShadow", fragment: nil, colors: [], depth: depth, mesh: true)
        pSSAO = try pipeline("ssao", vertex: "vertexFullscreen", fragment: "fragmentSSAO", colors: [.r8Unorm], depth: nil)
        pSSAOBlur = try pipeline("ssaoBlur", vertex: "vertexFullscreen", fragment: "fragmentSSAOBlur", colors: [.r8Unorm], depth: nil)
        pMotionBlur = try pipeline("motionBlur", vertex: "vertexFullscreen", fragment: "fragmentMotionBlur", colors: [hdr], depth: nil)
        pBloomDown = try pipeline("bloomDown", vertex: "vertexFullscreen", fragment: "fragmentBloomDown", colors: [Renderer.bloomFormat], depth: nil)
        pBloomUp = try pipeline("bloomUp", vertex: "vertexFullscreen", fragment: "fragmentBloomUp", colors: [Renderer.bloomFormat], depth: nil, blend: .additive)
        pExposure = try pipeline("exposure", vertex: "vertexFullscreen", fragment: "fragmentExposure", colors: [.r16Float], depth: nil)
        pComposite = try pipeline("composite", vertex: "vertexFullscreen", fragment: "fragmentComposite", colors: [outputFormat], depth: nil)
        pCopy = try pipeline("copy", vertex: "vertexFullscreen", fragment: "fragmentCopy", colors: [outputFormat], depth: nil)

        func depthState(_ compare: MTLCompareFunction, write: Bool) throws -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = compare
            d.isDepthWriteEnabled = write
            guard let s = device.makeDepthStencilState(descriptor: d) else { throw RendererError.resourceCreationFailed("depth state") }
            return s
        }
        dsWrite = try depthState(.greaterEqual, write: true)       // reverse-Z
        dsRead = try depthState(.greaterEqual, write: false)
        dsShadow = try depthState(.lessEqual, write: true)

        func texture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, usage: MTLTextureUsage, label: String) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = usage
            d.storageMode = .private
            guard let t = device.makeTexture(descriptor: d) else { throw RendererError.resourceCreationFailed(label) }
            t.label = label
            return t
        }

        shadowMap = try texture(depth, Renderer.shadowSize, Renderer.shadowSize, usage: [.renderTarget, .shaderRead], label: "cabShadow")
        luminance = [try texture(.r16Float, 1, 1, usage: [.renderTarget, .shaderRead], label: "luminanceA"),
                     try texture(.r16Float, 1, 1, usage: [.renderTarget, .shaderRead], label: "luminanceB")]

        let wd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        wd.usage = .shaderRead
        wd.storageMode = .shared
        guard let white = device.makeTexture(descriptor: wd) else { throw RendererError.resourceCreationFailed("white texture") }
        var whitePixel: UInt32 = 0xFFFF_FFFF
        white.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whitePixel, bytesPerRow: 4)
        whiteTexture = white

        // Surface arrays are created empty here and filled by `bakeSurfaces`.
        func surfaceArray(_ format: MTLPixelFormat, label: String) throws -> MTLTexture {
            let d = MTLTextureDescriptor()
            d.textureType = .type2DArray
            d.pixelFormat = format
            d.width = Renderer.surfaceSize
            d.height = Renderer.surfaceSize
            d.arrayLength = SurfaceLayer.allCases.count
            d.mipmapLevelCount = Int(log2(Double(Renderer.surfaceSize))) + 1
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            guard let t = device.makeTexture(descriptor: d) else { throw RendererError.resourceCreationFailed(label) }
            t.label = label
            return t
        }
        surfaceAlbedo = try surfaceArray(.rgba8Unorm_srgb, label: "surfaceAlbedo")
        surfaceNormal = try surfaceArray(.rgba8Unorm, label: "surfaceNormal")

        for _ in 0..<3 {
            guard let arena = FrameArena(device: device, capacity: 6 << 20) else { throw RendererError.resourceCreationFailed("frame arena") }
            arenas.append(arena)
        }

        let pBake = try pipeline("bake", vertex: "vertexFullscreen", fragment: "fragmentBake", colors: [.rgba8Unorm_srgb, .rgba8Unorm], depth: nil)
        bakeSurfaces(pipeline: pBake)
    }

    private enum Blend { case opaque, premultiplied, additive }

    /// Evaluates every procedural surface layer into the texture arrays and builds their mip chains.
    private func bakeSurfaces(pipeline: MTLRenderPipelineState) {
        guard let cb = queue.makeCommandBuffer() else { return }
        cb.label = "bakeSurfaces"
        for layer in SurfaceLayer.allCases {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = surfaceAlbedo
            rp.colorAttachments[0].slice = layer.rawValue
            rp.colorAttachments[0].loadAction = .dontCare
            rp.colorAttachments[0].storeAction = .store
            rp.colorAttachments[1].texture = surfaceNormal
            rp.colorAttachments[1].slice = layer.rawValue
            rp.colorAttachments[1].loadAction = .dontCare
            rp.colorAttachments[1].storeAction = .store
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { continue }
            enc.setRenderPipelineState(pipeline)
            var u = PostUniforms(a: Vec4(Float(layer.rawValue), 1 / Float(Renderer.surfaceSize), layer.size, 0), b: .zero, c: .zero, d: .zero)
            enc.setFragmentBytes(&u, length: MemoryLayout<PostUniforms>.stride, index: Int(BUFFER_DRAW))
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        if let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: surfaceAlbedo)
            blit.generateMipmaps(for: surfaceNormal)
            blit.endEncoding()
        }
        cb.commit()
    }

    // MARK: Texture registry

    @discardableResult
    func registerTexture(_ texture: MTLTexture) -> TextureID {
        if let id = freeTextures.popLast() {
            textures[id] = texture
            return id
        }
        textures.append(texture)
        return textures.count - 1
    }

    /// Lets a texture go. Its number may be given to the next one registered, so nothing that is still
    /// drawn may refer to it.
    func releaseTexture(_ id: TextureID) {
        guard id >= 0, id < textures.count, textures[id] != nil else { return }
        textures[id] = nil
        freeTextures.append(id)
    }

    func texture(_ id: TextureID) -> MTLTexture? {
        id >= 0 && id < textures.count ? textures[id] : nil
    }

    /// How many registered textures have not been released.
    var liveTextureCount: Int { textures.count - freeTextures.count }

    func makeMesh(_ data: MeshData, label: String) -> GPUMesh? {
        GPUMesh(device: device, data: data, label: label)
    }

    // MARK: Render targets

    private func ensureTargets(width: Int, height: Int) -> Targets? {
        if let t = targets, t.width == width, t.height == height { return t }

        func make(_ format: MTLPixelFormat, _ w: Int, _ h: Int, usage: MTLTextureUsage, samples: Int = 1, memoryless: Bool = false, label: String) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(1, w), height: max(1, h), mipmapped: false)
            d.usage = usage
            if samples > 1 {
                d.textureType = .type2DMultisample
                d.sampleCount = samples
            }
            d.storageMode = memoryless ? .memoryless : .private
            let t = device.makeTexture(descriptor: d)
            t?.label = label
            return t
        }

        let hdr = Renderer.hdrFormat, depth = Renderer.depthFormat
        var bloom: [MTLTexture] = []
        var bw = width / 2, bh = height / 2
        for i in 0..<Renderer.bloomLevels {
            guard let t = make(Renderer.bloomFormat, max(2, bw), max(2, bh), usage: [.renderTarget, .shaderRead], label: "bloom\(i)") else { return nil }
            bloom.append(t)
            bw /= 2
            bh /= 2
        }
        guard let hdrMSAA = make(hdr, width, height, usage: .renderTarget, samples: Renderer.sampleCount, memoryless: true, label: "hdrMSAA"),
              let depthMSAA = make(depth, width, height, usage: .renderTarget, samples: Renderer.sampleCount, memoryless: true, label: "depthMSAA"),
              let hdrResolve = make(hdr, width, height, usage: [.renderTarget, .shaderRead], label: "hdrResolve"),
              let depthResolve = make(depth, width, height, usage: [.renderTarget, .shaderRead], label: "depthResolve"),
              let hdrBlurred = make(hdr, width, height, usage: [.renderTarget, .shaderRead], label: "hdrBlurred"),
              let aoDepth = make(depth, width / 2, height / 2, usage: [.renderTarget, .shaderRead], label: "aoDepth"),
              let aoA = make(.r8Unorm, width / 2, height / 2, usage: [.renderTarget, .shaderRead], label: "aoA"),
              let aoB = make(.r8Unorm, width / 2, height / 2, usage: [.renderTarget, .shaderRead], label: "aoB")
        else { return nil }
        let t = Targets(width: width, height: height, hdrMSAA: hdrMSAA, depthMSAA: depthMSAA, hdrResolve: hdrResolve,
                        depthResolve: depthResolve, hdrBlurred: hdrBlurred, bloom: bloom, aoDepth: aoDepth, aoA: aoA, aoB: aoB)
        targets = t
        previousViewProj = nil
        return t
    }

    // MARK: Frame

    private struct Prepared {
        var mesh: GPUMesh
        var drawOffset: Int
        var instanceOffset: Int
        var instanceCount: Int
    }

    /// Renders `scene` into `target`. When `drawable` is supplied it is presented at the end of the frame.
    func render(_ scene: RenderScene, to target: MTLTexture, present drawable: MTLDrawable? = nil, synchronous: Bool = false) {
        inflight.wait()
        guard let cb = queue.makeCommandBuffer() else {
            inflight.signal()
            return
        }
        let semaphore = inflight
        cb.addCompletedHandler { @Sendable _ in semaphore.signal() }
        cb.label = "frame"

        let outW = target.width, outH = target.height
        let scale = clamp(scene.renderScale, 0.25, 1.0)
        let width = max(64, Int((Float(outW) * scale).rounded())) & ~1
        let height = max(64, Int((Float(outH) * scale).rounded())) & ~1
        guard let t = ensureTargets(width: width, height: height) else {
            cb.commit()
            return
        }
        let arena = arenas[frameIndex % arenas.count]
        arena.reset()
        frameIndex += 1

        // Camera
        let aspect = Float(width) / Float(height)
        let proj = Mat4.perspectiveReverseZ(fovY: scene.camera.fovY, aspect: aspect, near: scene.camera.near)
        let r = scene.camera.rotation.transpose
        let view = Mat4(columns: r.columns.0, r.columns.1, r.columns.2, origin: .zero)
        let viewProj = proj * view
        var prevViewProj = viewProj
        if let previous = previousViewProj, !scene.cameraCut {
            prevViewProj = previous * Mat4.translation(Vec3(scene.camera.position - previousCameraPosition))
        }
        previousViewProj = viewProj
        previousCameraPosition = scene.camera.position

        // Frame uniforms
        var fu = FrameUniforms()
        fu.viewProj = viewProj
        fu.invViewProj = viewProj.inverse
        fu.prevViewProj = prevViewProj
        fu.view = view
        fu.cabFromWorld = scene.cab.cabFromWorld
        fu.worldFromCab = scene.cab.cabFromWorld.rigidInverse
        let lampUp: Vec3 = abs(scene.cab.lampDirection.y) > 0.95 ? Vec3(0, 0, -1) : Vec3(0, 1, 0)
        let shadowView = Mat4.lookAt(eye: scene.cab.lampPosition, target: scene.cab.lampPosition + scene.cab.lampDirection, up: lampUp)
        let shadowProj = Mat4.perspective(fovY: min(scene.cab.lampOuterAngle * 2 + 0.1, radians(150)), aspect: 1, near: 0.05, far: 6)
        fu.cabShadowViewProj = shadowProj * shadowView
        fu.viewport = Vec4(Float(width), Float(height), 1 / Float(width), 1 / Float(height))
        fu.timeParams = Vec4(scene.time, scene.dt, Float(frameIndex), 0)
        fu.fogColor = Vec4(scene.fogColor, scene.fogDensity)
        fu.cabAmbient = Vec4(scene.cab.ambient, 0)
        fu.cabFill = Vec4(scene.cab.fill, 0)
        fu.cabLightPos = Vec4(scene.cab.lampPosition, 8)
        let co = cos(scene.cab.lampOuterAngle), ci = cos(scene.cab.lampInnerAngle)
        fu.cabLightDir = Vec4(simd_normalize(scene.cab.lampDirection), co)
        fu.cabLightColor = Vec4(scene.cab.lampColor, 1 / max(ci - co, 1e-4))
        fu.postParams = Vec4(scene.post.exposureKey, scene.post.bloomStrength, scene.post.vignette, scene.post.grain)
        fu.projParams = Vec4(scene.camera.near, tan(scene.camera.fovY * 0.5), aspect, 0)
        let portalCount = min(scene.cab.portals.count, Int(MAX_PORTALS))
        fu.portalCount = Int32(portalCount)
        withUnsafeMutableBytes(of: &fu.portalCenter) { raw in
            let p = raw.bindMemory(to: Vec4.self)
            for i in 0..<portalCount { p[i] = Vec4(scene.cab.portals[i].center, scene.cab.portals[i].softness) }
        }
        withUnsafeMutableBytes(of: &fu.portalU) { raw in
            let p = raw.bindMemory(to: Vec4.self)
            for i in 0..<portalCount { p[i] = Vec4(scene.cab.portals[i].u, 0) }
        }
        withUnsafeMutableBytes(of: &fu.portalV) { raw in
            let p = raw.bindMemory(to: Vec4.self)
            for i in 0..<portalCount { p[i] = Vec4(scene.cab.portals[i].v, 0) }
        }
        let dynamicCount = min(scene.dynamicLights.count, Int(MAX_DYNAMIC_LIGHTS))
        fu.dynamicLightCount = Int32(dynamicCount)
        withUnsafeMutableBytes(of: &fu.dynamicLights) { raw in
            let p = raw.bindMemory(to: GPULight.self)
            for i in 0..<dynamicCount { p[i] = scene.dynamicLights[i] }
        }

        let emptyLight = GPULight(positionRange: .zero, colorType: .zero, axisRadius: .zero, cone: .zero)
        let emptyMaterial = GPUMaterial(baseColor: Vec4(1, 0, 1, 1), emissive: .zero, params: Vec4(0.5, 0, -1, 1), params2: .zero)
        guard let frameOffset = arena.write(fu),
              let lightsOffset = arena.write(array: scene.lights.isEmpty ? [emptyLight] : scene.lights),
              let materialsOffset = arena.write(array: scene.materials.isEmpty ? [emptyMaterial] : scene.materials)
        else {
            cb.commit()
            return
        }

        func prepare(_ items: [DrawItem]) -> [Prepared] {
            var out: [Prepared] = []
            out.reserveCapacity(items.count)
            let indicesOffset = MemoryLayout<DrawUniforms>.offset(of: \DrawUniforms.lightIndices) ?? 48
            for item in items {
                var du = DrawUniforms()
                du.params = Vec4(Float(item.space), 0, 0, 0)
                du.ambient = Vec4(item.ambient, 0)
                let count = min(item.lights.count, Int(MAX_DRAW_LIGHTS))
                du.lightCount = UInt32(count)
                guard let (dp, drawOffset) = arena.allocate(MemoryLayout<DrawUniforms>.stride) else { break }
                dp.storeBytes(of: du, as: DrawUniforms.self)
                for i in 0..<count {
                    dp.storeBytes(of: item.lights[i], toByteOffset: indicesOffset + i * 4, as: UInt32.self)
                }
                let instanceOffset: Int?
                let instanceCount: Int
                if let instances = item.instances {
                    guard !instances.isEmpty else { continue }
                    instanceOffset = arena.write(array: instances)
                    instanceCount = instances.count
                } else {
                    instanceOffset = arena.write(InstanceData(model: item.model, tint: item.tint, misc: Vec4(item.highlight, 0, 0, 0)))
                    instanceCount = 1
                }
                guard let instanceOffset else { break }
                out.append(Prepared(mesh: item.mesh, drawOffset: drawOffset, instanceOffset: instanceOffset, instanceCount: instanceCount))
            }
            return out
        }
        let cabDraws = prepare(scene.cabDraws)
        let worldDraws = prepare(scene.worldDraws)
        let spritesOffset = scene.sprites.isEmpty ? nil : arena.write(array: scene.sprites)

        var drawCount = 0, triangleCount = 0

        func drawMeshes(_ enc: MTLRenderCommandEncoder, _ draws: [Prepared], pass: PassKind, shaded: Bool) {
            for d in draws {
                var boundMesh = false
                for sm in d.mesh.submeshes where sm.key.pass == pass {
                    if !boundMesh {
                        enc.setVertexBuffer(d.mesh.vertexBuffer, offset: 0, index: Int(BUFFER_VERTICES))
                        enc.setVertexBufferOffset(d.instanceOffset, index: Int(BUFFER_INSTANCES))
                        if shaded { enc.setFragmentBufferOffset(d.drawOffset, index: Int(BUFFER_DRAW)) }
                        boundMesh = true
                    }
                    if shaded {
                        enc.setFragmentTexture(texture(sm.key.texture) ?? whiteTexture, index: Int(TEXTURE_DECAL))
                    }
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: sm.indexCount, indexType: .uint32,
                                              indexBuffer: d.mesh.indexBuffer, indexBufferOffset: sm.indexStart * 4,
                                              instanceCount: d.instanceCount)
                    drawCount += 1
                    triangleCount += sm.indexCount / 3 * d.instanceCount
                }
            }
        }

        let hasCab = !cabDraws.isEmpty
        let lampOn = scene.cab.lampColor.x + scene.cab.lampColor.y + scene.cab.lampColor.z > 0

        // 1. Shadow map of the cab's interior lamp
        if hasCab && lampOn {
            let rp = MTLRenderPassDescriptor()
            rp.depthAttachment.texture = shadowMap
            rp.depthAttachment.loadAction = .clear
            rp.depthAttachment.clearDepth = 1
            rp.depthAttachment.storeAction = .store
            if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
                enc.label = "cabShadow"
                enc.setRenderPipelineState(pShadow)
                enc.setDepthStencilState(dsShadow)
                enc.setFrontFacing(.counterClockwise)
                enc.setCullMode(.none)
                enc.setDepthBias(1.5, slopeScale: 2.5, clamp: 0.02)
                enc.setVertexBuffer(arena.buffer, offset: frameOffset, index: Int(BUFFER_FRAME))
                enc.setVertexBuffer(arena.buffer, offset: 0, index: Int(BUFFER_INSTANCES))
                drawMeshes(enc, cabDraws, pass: .opaque, shaded: false)
                enc.endEncoding()
            }
        }

        // 2. Cab depth pre-pass and ambient occlusion
        let useAO = hasCab && scene.post.ambientOcclusion
        if useAO {
            let rp = MTLRenderPassDescriptor()
            rp.depthAttachment.texture = t.aoDepth
            rp.depthAttachment.loadAction = .clear
            rp.depthAttachment.clearDepth = 0
            rp.depthAttachment.storeAction = .store
            if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
                enc.label = "cabDepth"
                enc.setRenderPipelineState(pDepth)
                enc.setDepthStencilState(dsWrite)
                enc.setFrontFacing(.counterClockwise)
                enc.setCullMode(.back)
                enc.setVertexBuffer(arena.buffer, offset: frameOffset, index: Int(BUFFER_FRAME))
                enc.setVertexBuffer(arena.buffer, offset: 0, index: Int(BUFFER_INSTANCES))
                drawMeshes(enc, cabDraws, pass: .opaque, shaded: false)
                enc.endEncoding()
            }
            let aoTexel = Vec2(1 / Float(t.aoDepth.width), 1 / Float(t.aoDepth.height))
            fullscreen(cb, label: "ssao", pipeline: pSSAO, target: t.aoA, textures: [t.aoDepth],
                       uniforms: PostUniforms(a: Vec4(scene.post.ssaoRadius, scene.post.ssaoIntensity, 0.002, 0), b: Vec4(aoTexel.x, aoTexel.y, 0, 0), c: .zero, d: .zero),
                       frame: (arena.buffer, frameOffset))
            fullscreen(cb, label: "ssaoBlurH", pipeline: pSSAOBlur, target: t.aoB, textures: [t.aoA, t.aoDepth],
                       uniforms: PostUniforms(a: Vec4(aoTexel.x, 0, scene.camera.near, 0), b: .zero, c: .zero, d: .zero))
            fullscreen(cb, label: "ssaoBlurV", pipeline: pSSAOBlur, target: t.aoA, textures: [t.aoB, t.aoDepth],
                       uniforms: PostUniforms(a: Vec4(0, aoTexel.y, scene.camera.near, 0), b: .zero, c: .zero, d: .zero))
        }

        // 3. Main HDR pass
        do {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = t.hdrMSAA
            rp.colorAttachments[0].resolveTexture = t.hdrResolve
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].clearColor = MTLClearColor(red: Double(scene.fogColor.x), green: Double(scene.fogColor.y), blue: Double(scene.fogColor.z), alpha: 1)
            rp.colorAttachments[0].storeAction = .multisampleResolve
            rp.depthAttachment.texture = t.depthMSAA
            rp.depthAttachment.resolveTexture = t.depthResolve
            rp.depthAttachment.loadAction = .clear
            rp.depthAttachment.clearDepth = 0
            rp.depthAttachment.storeAction = .multisampleResolve
            rp.depthAttachment.depthResolveFilter = .sample0
            if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
                enc.label = "main"
                enc.setFrontFacing(.counterClockwise)
                enc.setCullMode(.back)
                enc.setDepthStencilState(dsWrite)
                enc.setRenderPipelineState(pMain)
                enc.setVertexBuffer(arena.buffer, offset: frameOffset, index: Int(BUFFER_FRAME))
                enc.setVertexBuffer(arena.buffer, offset: 0, index: Int(BUFFER_INSTANCES))
                enc.setFragmentBuffer(arena.buffer, offset: frameOffset, index: Int(BUFFER_FRAME))
                enc.setFragmentBuffer(arena.buffer, offset: 0, index: Int(BUFFER_DRAW))
                enc.setFragmentBuffer(arena.buffer, offset: lightsOffset, index: Int(BUFFER_LIGHTS))
                enc.setFragmentBuffer(arena.buffer, offset: materialsOffset, index: Int(BUFFER_MATERIALS))
                enc.setFragmentTexture(surfaceAlbedo, index: Int(TEXTURE_SURFACE_ALBEDO))
                enc.setFragmentTexture(surfaceNormal, index: Int(TEXTURE_SURFACE_NORMAL))
                enc.setFragmentTexture(whiteTexture, index: Int(TEXTURE_DECAL))
                enc.setFragmentTexture(shadowMap, index: Int(TEXTURE_CAB_SHADOW))
                enc.setFragmentTexture(useAO ? t.aoA : whiteTexture, index: Int(TEXTURE_SSAO))

                drawMeshes(enc, cabDraws, pass: .opaque, shaded: true)
                drawMeshes(enc, worldDraws, pass: .opaque, shaded: true)

                // Transparent: world glass, glare sprites, then the cab's own glazing (nearest last).
                enc.setDepthStencilState(dsRead)
                enc.setCullMode(.none)
                enc.setRenderPipelineState(pGlass)
                drawMeshes(enc, worldDraws, pass: .transparent, shaded: true)
                if let spritesOffset {
                    enc.setRenderPipelineState(pSprite)
                    enc.setVertexBuffer(arena.buffer, offset: spritesOffset, index: Int(BUFFER_INSTANCES))
                    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: scene.sprites.count)
                    enc.setVertexBuffer(arena.buffer, offset: 0, index: Int(BUFFER_INSTANCES))
                    drawCount += 1
                }
                enc.setRenderPipelineState(pGlass)
                drawMeshes(enc, cabDraws, pass: .transparent, shaded: true)
                enc.endEncoding()
            }
        }

        // 4. Motion blur
        var sceneColor = t.hdrResolve
        if scene.post.motionBlur && !scene.cameraCut {
            fullscreen(cb, label: "motionBlur", pipeline: pMotionBlur, target: t.hdrBlurred, textures: [t.hdrResolve, t.depthResolve],
                       uniforms: PostUniforms(a: Vec4(scene.post.shutter, 0.045, 0, 0), b: .zero, c: .zero, d: .zero),
                       frame: (arena.buffer, frameOffset))
            sceneColor = t.hdrBlurred
        }

        // 5. Bloom downsample chain
        var source = sceneColor
        for (i, level) in t.bloom.enumerated() {
            fullscreen(cb, label: "bloomDown\(i)", pipeline: pBloomDown, target: level, textures: [source],
                       uniforms: PostUniforms(a: Vec4(1 / Float(source.width), 1 / Float(source.height), i == 0 ? 1 : 0, 0), b: .zero, c: .zero, d: .zero))
            source = level
        }

        // 6. Eye adaptation (metered on a small, unblurred level of the chain)
        let previousLum = luminance[luminanceIndex]
        let currentLum = luminance[1 - luminanceIndex]
        luminanceIndex = 1 - luminanceIndex
        let meterLevel = t.bloom[min(4, t.bloom.count - 1)]
        let firstExposure = !exposureValid || scene.cameraCut
        fullscreen(cb, label: "exposure", pipeline: pExposure, target: currentLum, textures: [meterLevel, previousLum],
                   uniforms: PostUniforms(a: Vec4(2.2, 0.9, scene.post.minLuminance, scene.post.maxLuminance),
                                          b: Vec4(scene.dt, firstExposure ? 1 : 0, 0, 0), c: .zero, d: .zero))
        exposureValid = true

        // 7. Bloom upsample chain (additive)
        if t.bloom.count >= 2 {
            for i in stride(from: t.bloom.count - 2, through: 0, by: -1) {
                let src = t.bloom[i + 1]
                fullscreen(cb, label: "bloomUp\(i)", pipeline: pBloomUp, target: t.bloom[i], load: true, textures: [src],
                           uniforms: PostUniforms(a: Vec4(1 / Float(src.width), 1 / Float(src.height), 1, 0), b: .zero, c: .zero, d: .zero))
            }
        }

        // 8. Composite. When rendering below the output resolution, MetalFX upscales the finished image.
        let compositeUniforms = PostUniforms(a: Vec4(scene.post.exposureKey, scene.post.bloomStrength / Float(t.bloom.count), scene.post.vignette, scene.post.grain),
                                             b: Vec4(scene.time, scene.post.fade, scene.post.saturation, scene.post.adaptation), c: .zero, d: .zero)
        let wantsUpscale = scene.post.sharpUpscaling && (width < outW || height < outH) && target.pixelFormat == outputFormat
        if wantsUpscale, let fx = ensureUpscaler(inputWidth: width, inputHeight: height, outputWidth: outW, outputHeight: outH) {
            fullscreen(cb, label: "composite", pipeline: pComposite, target: fx.input, textures: [sceneColor, t.bloom[0], currentLum], uniforms: compositeUniforms)
            fx.scaler.colorTexture = fx.input
            fx.scaler.outputTexture = fx.output
            fx.scaler.inputContentWidth = width
            fx.scaler.inputContentHeight = height
            fx.scaler.encode(commandBuffer: cb)
            fullscreen(cb, label: "present", pipeline: pCopy, target: target, textures: [fx.output], uniforms: compositeUniforms)
        } else {
            fullscreen(cb, label: "composite", pipeline: pComposite, target: target, textures: [sceneColor, t.bloom[0], currentLum], uniforms: compositeUniforms)
        }

        lastDrawCount = drawCount
        lastTriangleCount = triangleCount

        if let drawable { cb.present(drawable) }
        cb.commit()
        if synchronous { cb.waitUntilCompleted() }
    }

    /// Returns a MetalFX spatial scaler for the given sizes, or nil while the size is still changing
    /// (during a live resize the plain bilinear path is used instead of rebuilding every frame).
    private func ensureUpscaler(inputWidth: Int, inputHeight: Int, outputWidth: Int, outputHeight: Int) -> Upscaler? {
        let key = [inputWidth, inputHeight, outputWidth, outputHeight]
        if let upscaler, upscaler.key == key { return upscaler }
        if key != pendingUpscalerKey {
            pendingUpscalerKey = key
            pendingUpscalerFrames = 0
            return nil
        }
        pendingUpscalerFrames += 1
        guard pendingUpscalerFrames >= 10, MTLFXSpatialScalerDescriptor.supportsDevice(device) else { return nil }
        let d = MTLFXSpatialScalerDescriptor()
        d.inputWidth = inputWidth
        d.inputHeight = inputHeight
        d.outputWidth = outputWidth
        d.outputHeight = outputHeight
        d.colorTextureFormat = outputFormat
        d.outputTextureFormat = outputFormat
        d.colorProcessingMode = .perceptual
        guard let scaler = d.makeSpatialScaler(device: device) else { return nil }
        func texture(_ w: Int, _ h: Int, usage: MTLTextureUsage, label: String) -> MTLTexture? {
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: outputFormat, width: w, height: h, mipmapped: false)
            td.usage = usage
            td.storageMode = .private
            let t = device.makeTexture(descriptor: td)
            t?.label = label
            return t
        }
        guard let input = texture(inputWidth, inputHeight, usage: scaler.colorTextureUsage.union([.renderTarget, .shaderRead]), label: "upscalerInput"),
              let output = texture(outputWidth, outputHeight, usage: scaler.outputTextureUsage.union(.shaderRead), label: "upscalerOutput")
        else { return nil }
        let made = Upscaler(scaler: scaler, input: input, output: output, key: key)
        upscaler = made
        return made
    }

    private func fullscreen(_ cb: MTLCommandBuffer, label: String, pipeline: MTLRenderPipelineState, target: MTLTexture, load: Bool = false,
                            textures: [MTLTexture], uniforms: PostUniforms, frame: (MTLBuffer, Int)? = nil) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = load ? .load : .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        enc.label = label
        enc.setRenderPipelineState(pipeline)
        for (i, tex) in textures.enumerated() { enc.setFragmentTexture(tex, index: i) }
        var u = uniforms
        enc.setFragmentBytes(&u, length: MemoryLayout<PostUniforms>.stride, index: Int(BUFFER_DRAW))
        if let frame { enc.setFragmentBuffer(frame.0, offset: frame.1, index: Int(BUFFER_FRAME)) }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// Blocks until all submitted frames have finished (used by the offscreen capture path).
    func waitForIdle() {
        if let cb = queue.makeCommandBuffer() {
            cb.commit()
            cb.waitUntilCompleted()
        }
    }
}
