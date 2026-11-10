//
//  World.swift
//  Cabine
//
//  The static environment: the route is cut into chunks of about 25 m, each with its own mesh, a list of
//  the lights that can reach it and a local origin so vertex coordinates stay small.
//

import Foundation
import Metal
import simd

final class WorldChunk {
    let s0: Double
    let s1: Double
    let origin: DVec3
    let mesh: GPUMesh
    let stationIndex: Int?
    var lightIndices: [UInt32] = []
    var ambient: Vec3 = .zero

    init(s0: Double, s1: Double, origin: DVec3, mesh: GPUMesh, stationIndex: Int?) {
        self.s0 = s0
        self.s1 = s1
        self.origin = origin
        self.mesh = mesh
        self.stationIndex = stationIndex
    }
}

/// Working state while one chunk is being generated.
struct ChunkContext {
    let s0: Double
    let s1: Double
    let origin: DVec3
    /// Texture v coordinates are measured from here; a multiple of 12 m so every surface layer tiles across chunks.
    let vBase: Double
    let alignment: Alignment
    let mb = MeshBuilder()

    @inline(__always) func local(_ p: DVec3) -> Vec3 { Vec3(p - origin) }

    @inline(__always) func v(_ s: Double) -> Float { Float(s - vBase) }

    /// Frame for sweeping a profile whose origin is offset from the centre line.
    func sweepFrame(_ s: Double, x: Double = 0, y: Double = 0) -> SweepFrame {
        let f = alignment.frame(at: s)
        return SweepFrame(origin: local(f.point(x: x, y: y)), right: f.right, up: f.up, v: v(s))
    }

    /// Transform whose local axes are x = right, y = up, z = backwards along the track at chainage `s`.
    func placement(_ s: Double, x: Double = 0, y: Double = 0) -> Mat4 {
        let f = alignment.frame(at: s)
        return Mat4(columns: f.right, f.up, -f.tangent, origin: local(f.point(x: x, y: y)))
    }

    /// Ring positions for swept geometry: dense enough that curves stay smooth.
    func ringStations(spacing: Double = 1.25) -> [Double] {
        let n = max(1, Int(((s1 - s0) / spacing).rounded(.up)))
        return (0...n).map { s0 + (s1 - s0) * Double($0) / Double(n) }
    }
}

/// Material indices shared by all world geometry.
struct WorldPalette {
    var tunnelWall: UInt16 = 0
    var tunnelVault: UInt16 = 0
    var duct: UInt16 = 0
    var ballast: UInt16 = 0
    var sleeper: UInt16 = 0
    var railRust: UInt16 = 0
    var railHead: UInt16 = 0
    var rollway: UInt16 = 0
    var rollwayTop: UInt16 = 0
    var guideBar: UInt16 = 0
    var guideFace: UInt16 = 0
    var insulator: UInt16 = 0
    var cable: UInt16 = 0
    var cableRed: UInt16 = 0
    var bracket: UInt16 = 0
    var lampHousing: UInt16 = 0
    var lampTube: UInt16 = 0
    var concrete: UInt16 = 0
    var darkConcrete: UInt16 = 0
    var platformFloor: UInt16 = 0
    var platformEdge: UInt16 = 0
    var tactile: UInt16 = 0
    var hazard: UInt16 = 0
    var paintedSteel: UInt16 = 0
    var darkSteel: UInt16 = 0
    var signalHousing: UInt16 = 0
    var blackMatte: UInt16 = 0
    var whitePaint: UInt16 = 0
    var chrome: UInt16 = 0
    var decalGloss: UInt16 = 0
    var decalMatte: UInt16 = 0
    var decalLit: UInt16 = 0
    var decalBoard: UInt16 = 0
    var markerPaint: UInt16 = 0
}

@MainActor
final class World {
    static let tunnelLampIntensity: Float = 7

    let line: Line
    let materials = MaterialLibrary()
    let renderer: Renderer
    let textures: TextureFactory
    var palette = WorldPalette()

    private(set) var chunks: [WorldChunk] = []
    var lights: [WorldLight] = []

    let signage: Signage
    var stationKits: [Int: StationKit] = [:]
    var posterTextures: [TextureID] = []
    var exitSignTexture: TextureID = -1
    /// Signal heads per direction (indexed by `Direction.rawValue`), ordered by signal index.
    var signalHeads: [[SignalHead]] = [[], []]
    var speedBoardTextures: [Int: TextureID] = [:]
    var stopMarkerTexture: TextureID = -1
    var peoplePalette = PeoplePalette()

    init(line: Line, renderer: Renderer, textures: TextureFactory) {
        self.line = line
        self.renderer = renderer
        self.textures = textures
        self.signage = Signage(textures: textures, renderer: renderer)
        makePalette()
        peoplePalette = makePeoplePalette()
        posterTextures = signage.posters()
        exitSignTexture = signage.exitSign()
        buildChunks()
        for i in signalHeads.indices { signalHeads[i].sort { $0.spec.index < $1.spec.index } }
        assignLights()
        assignAmbient()
    }

    /// Bounce light: bright under the white station vaults, fading quickly into the running tunnels.
    private func assignAmbient() {
        for chunk in chunks {
            let mid = (chunk.s0 + chunk.s1) / 2
            var ambient = Vec3(repeating: 0.0035)
            for station in line.stations {
                let d = max(0, max(station.start - mid, mid - station.end))
                if d < 70 {
                    let temp = lightTint(station.theme.lightTemperature)
                    let k: Float = d <= 0 ? 1.0 : 0.22 * Float(exp(-d / 9))
                    ambient += temp * (1.25 * k)
                }
            }
            chunk.ambient = ambient
        }
    }

    private func makePalette() {
        let m = materials
        palette.tunnelWall = m.add(color: Vec3(1, 1, 1), layer: .tunnel)
        palette.tunnelVault = m.add(color: Vec3(0.82, 0.80, 0.78), layer: .tunnel)
        palette.duct = m.add(color: Vec3(0.55, 0.53, 0.50), layer: .concrete)
        palette.ballast = m.add(color: Vec3(1, 1, 1), layer: .ballast)
        palette.sleeper = m.add(color: Vec3(0.34, 0.32, 0.29), layer: .concrete)
        palette.railRust = m.add(color: Vec3(1, 1, 1), metallic: 0.3, layer: .rust)
        palette.railHead = m.add(color: Vec3(0.56, 0.55, 0.53), roughness: 0.32, metallic: 1)
        palette.rollway = m.add(color: Vec3(0.8, 0.8, 0.8), metallic: 0.3, layer: .rust)
        palette.rollwayTop = m.add(color: Vec3(0.045, 0.045, 0.05), roughness: 0.38, metallic: 0.6)
        palette.guideBar = m.add(color: Vec3(0.9, 0.9, 0.9), metallic: 0.3, layer: .rust)
        palette.guideFace = m.add(color: Vec3(0.60, 0.58, 0.55), roughness: 0.28, metallic: 1)
        palette.insulator = m.add(color: Vec3(0.16, 0.10, 0.075), roughness: 0.3)
        palette.cable = m.add(color: Vec3(0.022, 0.022, 0.024), roughness: 0.6)
        palette.cableRed = m.add(color: Vec3(0.20, 0.03, 0.02), roughness: 0.55)
        palette.bracket = m.add(color: Vec3(0.055, 0.055, 0.06), roughness: 0.7, metallic: 0.4)
        palette.lampHousing = m.add(color: Vec3(0.25, 0.26, 0.27), roughness: 0.6, metallic: 0.5)
        palette.lampTube = m.add(color: Vec3(1, 1, 1), roughness: 0.4, emissive: lightTint(5200) * 55)
        palette.concrete = m.add(color: Vec3(1, 1, 1), layer: .concrete)
        palette.darkConcrete = m.add(color: Vec3(0.38, 0.36, 0.34), layer: .concrete)
        palette.platformFloor = m.add(color: Vec3(1.7, 1.7, 1.7), layer: .platform)
        palette.platformEdge = m.add(color: Vec3(1.7, 1.7, 1.65), roughness: 0.9, layer: .concrete)
        palette.tactile = m.add(color: Vec3(1, 1, 1), layer: .tactile)
        palette.hazard = m.add(color: Vec3(1, 1, 1), layer: .hazard)
        palette.paintedSteel = m.add(color: Vec3(0.30, 0.32, 0.34), layer: .paint)
        palette.darkSteel = m.add(color: Vec3(0.05, 0.05, 0.055), roughness: 0.5, metallic: 0.8)
        palette.signalHousing = m.add(color: Vec3(0.02, 0.02, 0.022), roughness: 0.55)
        palette.blackMatte = m.add(color: Vec3(0.012, 0.012, 0.013), roughness: 0.85)
        palette.whitePaint = m.add(color: Vec3(0.78, 0.78, 0.76), layer: .paint)
        palette.chrome = m.add(color: Vec3(0.85, 0.85, 0.86), roughness: 0.18, metallic: 1)
        palette.decalGloss = m.add(color: Vec3(1, 1, 1), roughness: 0.28, flags: MATERIAL_FLAG_DECAL_ALBEDO)
        palette.decalMatte = m.add(color: Vec3(1, 1, 1), roughness: 0.62, flags: MATERIAL_FLAG_DECAL_ALBEDO)
        palette.decalLit = m.add(color: Vec3(0.02, 0.02, 0.02), roughness: 0.4, emissive: Vec3(5, 5, 5), flags: MATERIAL_FLAG_DECAL_EMISSIVE)
        // Reflective boards: a touch of self-illumination stands in for retro-reflection in the headlights.
        palette.decalBoard = m.add(color: Vec3(1, 1, 1), roughness: 0.5, emissive: Vec3(0.035, 0.035, 0.035),
                                   flags: MATERIAL_FLAG_DECAL_ALBEDO | MATERIAL_FLAG_DECAL_EMISSIVE)
        palette.markerPaint = m.add(color: Vec3(0.85, 0.60, 0.02), roughness: 0.6)
    }

    // MARK: Chunking

    private func buildChunks() {
        var zones: [(start: Double, end: Double, station: Int?)] = []
        var cursor = 0.0
        for station in line.stations {
            zones.append((cursor, station.start, nil))
            zones.append((station.start, station.end, station.id))
            cursor = station.end
        }
        zones.append((cursor, line.length, nil))

        for zone in zones {
            let length = zone.end - zone.start
            guard length > 0.5 else { continue }
            let count = zone.station != nil ? 4 : max(1, Int((length / 25).rounded()))
            for i in 0..<count {
                let s0 = zone.start + length * Double(i) / Double(count)
                let s1 = zone.start + length * Double(i + 1) / Double(count)
                let origin = line.alignment.position(at: s0)
                let ctx = ChunkContext(s0: s0, s1: s1, origin: origin, vBase: (s0 / 12).rounded(.down) * 12, alignment: line.alignment)
                if let stationIndex = zone.station {
                    buildStationChunk(ctx, station: line.stations[stationIndex], part: i, parts: count)
                } else {
                    buildTunnelChunk(ctx, zoneStart: zone.start, zoneEnd: zone.end)
                }
                buildLineside(ctx, station: zone.station.map { line.stations[$0] })
                let data = ctx.mb.build()
                if let mesh = renderer.makeMesh(data, label: "chunk\(chunks.count)") {
                    chunks.append(WorldChunk(s0: s0, s1: s1, origin: origin, mesh: mesh, stationIndex: zone.station))
                }
            }
        }
    }

    /// Registers a light and returns its index in `lights`.
    @discardableResult
    func addLight(_ light: WorldLight) -> Int {
        lights.append(light)
        return lights.count - 1
    }

    /// Bins lights into chunks by chainage and keeps the most significant ones for each chunk.
    func assignLights() {
        for chunk in chunks {
            let mid = (chunk.s0 + chunk.s1) / 2
            var candidates: [(index: Int, score: Double)] = []
            for (i, light) in lights.enumerated() where light.sMax >= chunk.s0 && light.sMin <= chunk.s1 {
                let center = (light.sMin + light.sMax) / 2
                let reach = (light.sMax - light.sMin) / 2
                let power = Double(light.color.x + light.color.y + light.color.z) * (light.kind == .line ? 4 : 1)
                let score = power / (1 + pow(max(0, abs(center - mid) - reach * 0.5) / 6, 2))
                candidates.append((i, score))
            }
            candidates.sort { $0.score > $1.score }
            chunk.lightIndices = candidates.prefix(Int(MAX_DRAW_LIGHTS)).map { UInt32($0.index) }
        }
    }

    // MARK: Queries

    func chunkIndex(at s: Double) -> Int {
        var lo = 0, hi = chunks.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if chunks[mid].s1 < s { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Indices of the chunks overlapping the chainage interval.
    func chunkRange(from sMin: Double, to sMax: Double) -> Range<Int> {
        guard !chunks.isEmpty else { return 0..<0 }
        let a = chunkIndex(at: max(sMin, 0))
        var b = a
        while b < chunks.count && chunks[b].s0 <= sMax { b += 1 }
        return a..<b
    }

    func lightIndices(near s: Double) -> [UInt32] {
        guard !chunks.isEmpty else { return [] }
        return chunks[chunkIndex(at: s)].lightIndices
    }

    func ambient(at s: Double) -> Vec3 {
        guard !chunks.isEmpty else { return .zero }
        return chunks[chunkIndex(at: s)].ambient
    }
}
