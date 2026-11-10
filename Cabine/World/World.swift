//
//  World.swift
//  Cabine
//
//  The static environment: the route is cut into chunks of about 25 m, each with its own mesh, a list of
//  the lights that can reach it and a local origin so vertex coordinates stay small. The whole line is laid
//  out in chunks from the start, but only the stretch round the train has geometry: chunks are built as the
//  train nears them and let go once it has left them behind, so a long line costs no more than a short one.
//

import Foundation
import Metal
import simd

final class WorldChunk {
    let s0: Double
    let s1: Double
    let origin: DVec3
    let stationIndex: Int?
    /// The tunnel or station zone the chunk is cut from, and which of the zone's pieces it is.
    let zoneStart: Double
    let zoneEnd: Double
    let part: Int
    let parts: Int
    /// Nil until the chunk is built, and again once it has been let go.
    fileprivate(set) var mesh: GPUMesh?
    var lightIndices: [UInt32] = []
    var ambient: Vec3 = .zero
    /// What was made for this chunk alone and goes when it does: lights (as indices in `World.lights`),
    /// textures, and signal heads (by direction and signal index).
    fileprivate var lights: [Int] = []
    fileprivate var textures: [TextureID] = []
    fileprivate var signals: [(direction: Int, index: Int)] = []

    init(s0: Double, s1: Double, origin: DVec3, stationIndex: Int?, zoneStart: Double, zoneEnd: Double, part: Int, parts: Int) {
        self.s0 = s0
        self.s1 = s1
        self.origin = origin
        self.stationIndex = stationIndex
        self.zoneStart = zoneStart
        self.zoneEnd = zoneEnd
        self.part = part
        self.parts = parts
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
    var alarmRed: UInt16 = 0
    var mirror: UInt16 = 0
    var binHoop: UInt16 = 0
    var binBag: UInt16 = 0
}

@MainActor
final class World {
    static let tunnelLampIntensity: Float = 7
    /// How far beyond what is asked for geometry is kept, so that a train creeping to and fro builds nothing.
    static let keepMargin = 150.0

    let line: Line
    /// The table every draw's materials come from, shared with the cab and the trains. The world's own are
    /// the ones added after it was made.
    let materials: MaterialLibrary
    let renderer: Renderer
    let textures: TextureFactory
    var palette = WorldPalette()

    /// The whole line, in order. `built` says which of them have geometry at present.
    private(set) var chunks: [WorldChunk] = []
    private(set) var built: Range<Int> = 0..<0
    /// Lights of the chunks that are built. A slot whose chunk has gone is dark until another light takes it.
    var lights: [WorldLight] = []
    private var freeLights: [Int] = []
    /// The chunk or station whose lights and textures are being made.
    private var building: WorldChunk?
    private var buildingStation: Int?

    let signage: Signage
    var stationKits: [Int: StationKit] = [:]
    /// How many chunks of each station are built, and the lights that belong to the station as a whole.
    private var stationUse: [Int: Int] = [:]
    private var stationLights: [Int: [Int]] = [:]
    /// What the choice of posters in each station is drawn from.
    let seed: UInt64
    /// The posters in use, by their number in `Adverts`, with how many built stations carry each. One that
    /// is not `drawn` yet is still blank: they are drawn one a frame, well before the train reaches them.
    private var adverts: [Int: (id: TextureID, texture: MTLTexture, uses: Int, drawn: Bool)] = [:]
    private var advertsWaiting: [Int] = []
    var exitSignTexture: TextureID = -1
    /// Signal heads per direction (indexed by `Direction.rawValue`), by signal index: those of built chunks.
    var signalHeads: [[Int: SignalHead]] = [[:], [:]]
    /// The three lens materials of each signal, kept from one building of its chunk to the next.
    var signalLenses: [[Int: [UInt16]]] = [[:], [:]]
    /// Signals and speed boards along the line, worked out once.
    private(set) var signalSpecs: [[SignalSpec]] = [[], []]
    private(set) var speedBoards: [SpeedBoard] = []
    var speedBoardTextures: [Int: TextureID] = [:]
    var stopMarkerTexture: TextureID = -1
    var alarmPlateTexture: TextureID = -1
    var noEntryTexture: TextureID = -1
    var peoplePalette = PeoplePalette()
    /// Textures that last as long as the world does.
    private var lastingTextures: [TextureID] = []

    init(line: Line, materials: MaterialLibrary, renderer: Renderer, textures: TextureFactory, seed: UInt64) {
        self.line = line
        self.seed = seed
        self.materials = materials
        self.renderer = renderer
        self.textures = textures
        self.signage = Signage(textures: textures, renderer: renderer)
        makePalette()
        peoplePalette = makePeoplePalette()
        exitSignTexture = lasting(signage.exitSign())
        for direction in Direction.allCases {
            signalSpecs[direction.rawValue] = line.makeSignals(direction)
        }
        speedBoards = planSpeedBoards()
        layOutChunks()
    }

    /// Bounce light: bright under the white station vaults, fading quickly into the running tunnels.
    func ambient(at s: Double) -> Vec3 {
        var ambient = Vec3(repeating: 0.0035)
        for station in line.stations where s > station.start - 70 && s < station.end + 70 {
            let d = max(0, max(station.start - s, s - station.end))
            let temp = lightTint(station.theme.lightTemperature)
            let k: Float = d <= 0 ? 1.0 : 0.22 * Float(exp(-d / 9))
            ambient += temp * (1.25 * k)
        }
        return ambient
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
        palette.alarmRed = m.add(color: Vec3(0.52, 0.025, 0.02), roughness: 0.42)
        palette.mirror = m.add(color: Vec3(0.86, 0.88, 0.90), roughness: 0.05, metallic: 1)
        palette.binHoop = m.add(color: Vec3(0.03, 0.22, 0.12), roughness: 0.45)
        palette.binBag = m.add(color: Vec3(0.46, 0.50, 0.47), roughness: 0.3)
    }

    // MARK: Chunking

    /// Cuts the line into chunks, without building any.
    private func layOutChunks() {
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
                chunks.append(WorldChunk(s0: s0, s1: s1, origin: line.alignment.position(at: s0), stationIndex: zone.station,
                                         zoneStart: zone.start, zoneEnd: zone.end, part: i, parts: count))
            }
        }
    }

    /// Sees that the line has geometry from `sMin` to `sMax`: builds the chunks that are missing and lets go
    /// of those well outside. Returns true if any were built, when the signals in them want their aspects.
    @discardableResult
    func prepare(from sMin: Double, to sMax: Double) -> Bool {
        guard !chunks.isEmpty else { return false }
        let wanted = chunkRange(from: sMin, to: sMax)
        let kept = chunkRange(from: sMin - World.keepMargin, to: sMax + World.keepMargin)
        var lo = built.lowerBound, hi = built.upperBound
        var changed = false
        // What is built stays in one piece: after a jump along the line, start again.
        let jumped = lo == hi || wanted.lowerBound > hi || wanted.upperBound < lo
        if jumped {
            for i in lo..<hi { release(chunks[i]) }
            changed = lo < hi
            lo = wanted.lowerBound
            hi = lo
        }
        while lo < hi && lo < kept.lowerBound { release(chunks[lo]); lo += 1; changed = true }
        while hi > lo && hi > kept.upperBound { hi -= 1; release(chunks[hi]); changed = true }
        var builtAny = false
        while lo > wanted.lowerBound { lo -= 1; build(chunks[lo], index: lo); builtAny = true }
        while hi < wanted.upperBound { build(chunks[hi], index: hi); hi += 1; builtAny = true }
        built = lo..<hi
        if builtAny || changed { assignLights() }
        // Posters are drawn all at once when the scene is new; as the line unrolls, one a frame, and in a
        // frame that built nothing unless too many are waiting.
        if jumped {
            while !advertsWaiting.isEmpty { drawWaitingAdvert() }
        } else if !builtAny || advertsWaiting.count > 8 {
            drawWaitingAdvert()
        }
        return builtAny
    }

    // MARK: Adverts

    /// The texture of a poster a built station carries, or -1.
    func advertTexture(_ index: Int) -> TextureID {
        adverts[index]?.id ?? -1
    }

    /// Counts one more station carrying a poster, and makes its texture if it is the first.
    func retainAdvert(_ index: Int) {
        if adverts[index] != nil {
            adverts[index]?.uses += 1
        } else if let texture = textures.blank(width: Adverts.width, height: Adverts.height, label: "poster.\(Adverts.label(index))") {
            adverts[index] = (renderer.registerTexture(texture), texture, 1, false)
            advertsWaiting.append(index)
        }
    }

    /// Counts one station fewer carrying a poster, and lets its texture go with the last.
    func releaseAdvert(_ index: Int) {
        guard let entry = adverts[index] else { return }
        if entry.uses > 1 {
            adverts[index]?.uses -= 1
        } else {
            renderer.releaseTexture(entry.id)
            adverts[index] = nil
        }
    }

    /// Draws the poster that has waited longest, if any is still wanted.
    private func drawWaitingAdvert() {
        while !advertsWaiting.isEmpty {
            let index = advertsWaiting.removeFirst()
            guard let entry = adverts[index], !entry.drawn else { continue }
            textures.update(entry.texture) { Adverts.draw(index, $0) }
            adverts[index]?.drawn = true
            return
        }
    }

    /// How many posters are in use, and how many of them are still to be drawn.
    var advertCounts: (live: Int, waiting: Int) { (adverts.count, adverts.values.filter { !$0.drawn }.count) }

    private func build(_ chunk: WorldChunk, index: Int) {
        let ctx = ChunkContext(s0: chunk.s0, s1: chunk.s1, origin: chunk.origin, vBase: (chunk.s0 / 12).rounded(.down) * 12, alignment: line.alignment)
        let station = chunk.stationIndex.map { line.stations[$0] }
        if let station {
            // A station's lights belong to all its chunks: they come with the first and go with the last.
            if stationUse[station.id, default: 0] == 0 {
                buildingStation = station.id
                addStationLights(station)
                buildingStation = nil
            }
            stationUse[station.id, default: 0] += 1
        }
        building = chunk
        if let station {
            buildStationChunk(ctx, station: station, part: chunk.part, parts: chunk.parts)
        } else {
            buildTunnelChunk(ctx, zoneStart: chunk.zoneStart, zoneEnd: chunk.zoneEnd)
        }
        buildLineside(ctx, station: station)
        building = nil
        chunk.mesh = renderer.makeMesh(ctx.mb.build(), label: "chunk\(index)")
        chunk.ambient = ambient(at: (chunk.s0 + chunk.s1) / 2)
    }

    private func release(_ chunk: WorldChunk) {
        chunk.mesh = nil
        chunk.lightIndices = []
        chunk.lights.forEach(freeLight)
        chunk.lights = []
        chunk.textures.forEach(renderer.releaseTexture)
        chunk.textures = []
        for signal in chunk.signals { signalHeads[signal.direction][signal.index] = nil }
        chunk.signals = []
        if let id = chunk.stationIndex {
            stationUse[id, default: 1] -= 1
            if stationUse[id] == 0 {
                stationLights[id]?.forEach(freeLight)
                stationLights[id] = nil
                releaseStationTextures(id)
            }
        }
    }

    /// Lets go of everything the world holds on the GPU. The world cannot be used afterwards.
    func dispose() {
        for i in built { release(chunks[i]) }
        built = 0..<0
        lastingTextures.forEach(renderer.releaseTexture)
        lastingTextures = []
    }

    /// Notes a texture that lasts as long as the world, to be released with it.
    @discardableResult
    func lasting(_ texture: TextureID) -> TextureID {
        if texture >= 0 { lastingTextures.append(texture) }
        return texture
    }

    /// Notes a texture made for the chunk being built, to be released with that chunk.
    @discardableResult
    func passing(_ texture: TextureID) -> TextureID {
        if texture >= 0 { building?.textures.append(texture) }
        return texture
    }

    /// Notes a signal head built in the chunk being built.
    func noteSignal(_ head: SignalHead) {
        signalHeads[head.spec.direction.rawValue][head.spec.index] = head
        building?.signals.append((head.spec.direction.rawValue, head.spec.index))
    }

    /// Registers a light and returns its index in `lights`. It lasts as long as the chunk, or the station,
    /// that is being built.
    @discardableResult
    func addLight(_ light: WorldLight) -> Int {
        let index: Int
        if let slot = freeLights.popLast() {
            lights[slot] = light
            index = slot
        } else {
            lights.append(light)
            index = lights.count - 1
        }
        if let station = buildingStation {
            stationLights[station, default: []].append(index)
        } else {
            building?.lights.append(index)
        }
        return index
    }

    private func freeLight(_ index: Int) {
        lights[index].intensity = 0
        lights[index].glare = 0
        lights[index].sMin = .infinity
        lights[index].sMax = -.infinity
        freeLights.append(index)
    }

    /// Megabytes of geometry built at present.
    var builtMegabytes: Double {
        built.reduce(0.0) { total, i in
            total + (chunks[i].mesh.map { Double($0.vertexCount * MemoryLayout<Vertex>.stride + $0.indexCount * 4) } ?? 0)
        } / 1_048_576
    }

    /// Bins lights into chunks by chainage and keeps the most significant ones for each chunk.
    func assignLights() {
        for chunk in chunks[built] {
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

    /// The lights that reach the chunk at `s`: none if it is not built.
    func lightIndices(near s: Double) -> [UInt32] {
        guard !chunks.isEmpty else { return [] }
        return chunks[chunkIndex(at: s)].lightIndices
    }
}
