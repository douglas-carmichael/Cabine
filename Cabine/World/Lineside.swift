//
//  Lineside.swift
//  Cabine
//
//  Equipment the driver works to: colour-light signals, speed boards and the stop markers on platforms.
//

import Foundation
import simd

/// A signal as built in the world. Its three lenses are separate materials so an aspect change is just
/// a change of emissive colour.
struct SignalHead {
    let spec: SignalSpec
    /// Indexed by `SignalAspect.rawValue`: red, yellow, green; and after them the cross that is lit when
    /// the signal is cancelled.
    let lensMaterials: [UInt16]
    let lensPositions: [DVec3]
    /// Where the cross is, below the head.
    let crossPosition: DVec3
    let lightIndex: Int
}

/// A speed board as planned for the line: where it stands on the centre line, which way it faces, and the
/// limit it shows in km/h (nil for the board that ends a restriction).
struct SpeedBoard {
    let chainage: Double
    let direction: Direction
    let limit: Int?
}

extension SignalAspect {
    var color: Vec3 {
        switch self {
        case .red: Vec3(1.0, 0.035, 0.02)
        case .yellow: Vec3(1.0, 0.56, 0.04)
        case .green: Vec3(0.04, 1.0, 0.36)
        }
    }
}

extension World {
    /// Builds the signals, boards and markers that fall inside a chunk.
    func buildLineside(_ c: ChunkContext, station: Station?) {
        if let station {
            for direction in Direction.allCases {
                let marker = line.chainage(line.stopPosition(station, direction) - TrainSpec.markerSetback, direction)
                if marker >= c.s0 && marker < c.s1 { buildStopMarker(c, chainage: marker, direction: direction) }
            }
        } else {
            for direction in Direction.allCases {
                for spec in signalSpecs[direction.rawValue] {
                    let s = line.chainage(spec.position, direction)
                    if s >= c.s0 && s < c.s1 { buildSignal(c, spec: spec, chainage: s) }
                    let cabinet = signalCabinetChainage(s, direction: direction)
                    if cabinet >= c.s0 && cabinet < c.s1 { buildSignalCabinet(c, chainage: cabinet, direction: direction) }
                }
            }
            for board in speedBoards where board.chainage >= c.s0 && board.chainage < c.s1 {
                buildSpeedBoard(c, chainage: board.chainage, direction: board.direction, limit: board.limit)
            }
        }
    }

    /// Works out every speed board of the line. A lower limit is posted where it begins. A higher one that
    /// follows straight on is posted a train's length further, where the last car is clear of the lower
    /// limit, and so is the end of a restriction that nothing follows. No board hangs along a platform: one
    /// due there stands just before the platform if it lowers the speed, and just after it otherwise.
    func planSpeedBoards() -> [SpeedBoard] {
        var boards: [SpeedBoard] = []
        for direction in Direction.allCases {
            let platforms = line.stations.map { line.platform($0, direction) }
            func clear(_ u: Double, early: Bool) -> Double {
                for p in platforms where u >= p.lowerBound - 2 && u <= p.upperBound + 2 {
                    return early ? p.lowerBound - 3 : p.upperBound + 3
                }
                return u
            }
            let zones = line.zones(in: direction)
            for (i, zone) in zones.enumerated() {
                let before = i > 0 && zones[i - 1].exit >= zone.entry - 1 ? zones[i - 1] : nil
                let followed = i + 1 < zones.count && zones[i + 1].entry <= zone.exit + 1
                let rising = before.map { $0.limit < zone.limit } ?? false
                let post = clear(zone.entry + (rising ? TrainSpec.length : 0), early: !rising)
                if post < zone.exit {
                    boards.append(SpeedBoard(chainage: line.chainage(post, direction), direction: direction, limit: Int((zone.limit * 3.6).rounded())))
                }
                if !followed {
                    let resume = clear(zone.exit + TrainSpec.length, early: false)
                    boards.append(SpeedBoard(chainage: line.chainage(resume, direction), direction: direction, limit: nil))
                }
            }
        }
        return boards
    }

    /// Frame on the right-hand side of the track for a direction of travel: local +z faces an approaching
    /// driver and local +x is that driver's right.
    private func facingFrame(_ c: ChunkContext, chainage s: Double, direction: Direction, offset: Double, height: Double) -> Mat4 {
        let side: Double = direction == .forward ? 1 : -1
        var m = c.placement(s, x: side * offset, y: height)
        if direction == .reverse { m = m * Mat4.rotationY(.pi) }
        return m
    }

    private func buildSignal(_ c: ChunkContext, spec: SignalSpec, chainage s: Double) {
        let mb = c.mb
        let p = palette
        let frame = facingFrame(c, chainage: s, direction: spec.direction, offset: Double(World.tunnelHalfWidth) - 0.30, height: 2.78)
        // red, yellow, green — matching SignalAspect raw values; green sits at the top.
        let offsets: [Float] = [-0.25, 0, 0.25]
        // The lenses keep their materials from one building of the chunk to the next.
        let lensMaterials = signalLenses[spec.direction.rawValue][spec.index] ?? (0..<4).map { i in
            i < 3 ? materials.add(color: (SignalAspect(rawValue: i) ?? .red).color * 0.035 + Vec3(repeating: 0.006), roughness: 0.25)
                  : materials.add(color: Vec3(0.05, 0.05, 0.052), roughness: 0.3)
        }
        signalLenses[spec.direction.rawValue][spec.index] = lensMaterials
        var lensPositions: [DVec3] = []
        let plate = passing(signage.signalPlate(spec.name))
        mb.transformed(frame) {
            mb.material = p.signalHousing
            mb.box(center: Vec3(0, 0, -0.02), size: Vec3(0.38, 0.96, 0.03), bevel: 0.006)
            mb.box(center: Vec3(0, 0, 0.06), size: Vec3(0.24, 0.82, 0.16), bevel: 0.02)
            mb.material = p.darkSteel
            mb.box(min: Vec3(0.10, 0.28, -0.03), max: Vec3(0.32, 0.34, 0.03))
            mb.box(min: Vec3(0.10, -0.34, -0.03), max: Vec3(0.32, -0.28, 0.03))
            for (i, y) in offsets.enumerated() {
                mb.material = lensMaterials[i]
                mb.transformed(.translation(0, y, 0.142)) { mb.disc(radius: 0.062, segments: 20, uvFit: false) }
                mb.material = p.signalHousing
                mb.box(center: Vec3(0, y + 0.082, 0.185), size: Vec3(0.17, 0.016, 0.10), bevel: 0.004)
                lensPositions.append(c.origin + DVec3(frame.transformPoint(Vec3(0, y, 0.16))))
            }
            mb.with(material: p.decalMatte, texture: plate) {
                mb.decal(origin: Vec3(-0.13, -0.60, 0.0), right: Vec3(0.26, 0, 0), up: Vec3(0, 0.0975, 0))
            }
            // Below the name, the St Andrew's cross that is lit when the signal is cancelled for a train
            // that holds a movement authority: two bars across a dark plate.
            mb.material = p.signalHousing
            mb.box(center: Vec3(0, -0.78, -0.012), size: Vec3(0.27, 0.27, 0.024), bevel: 0.005)
            mb.material = lensMaterials[3]
            for turn in [Float.pi / 4, -Float.pi / 4] {
                mb.transformed(.translation(0, -0.78, 0.004) * Mat4.rotationZ(turn)) {
                    mb.box(center: .zero, size: Vec3(0.30, 0.036, 0.008))
                }
            }
        }
        let crossPosition = c.origin + DVec3(frame.transformPoint(Vec3(0, -0.78, 0.03)))
        let facing = simd_normalize(frame.transformDirection(Vec3(0, 0, 1)))
        let light = addLight(WorldLight(kind: .point, position: lensPositions[2], color: SignalAspect.green.color, range: 9,
                                        radius: 0.06, intensity: 1.4, glare: 18, glareRadius: 0.17, glareFacing: facing,
                                        sMin: s - 9, sMax: s + 9))
        noteSignal(SignalHead(spec: spec, lensMaterials: lensMaterials, lensPositions: lensPositions, crossPosition: crossPosition, lightIndex: light))
    }

    private func buildSpeedBoard(_ c: ChunkContext, chainage s: Double, direction: Direction, limit: Int?) {
        let mb = c.mb
        let key = limit ?? 0
        let texture: TextureID
        if let cached = speedBoardTextures[key] {
            texture = cached
        } else {
            texture = lasting(signage.speedBoard(limit: limit))
            speedBoardTextures[key] = texture
        }
        let frame = facingFrame(c, chainage: s, direction: direction, offset: Double(World.tunnelHalfWidth) - 0.66, height: 3.28)
        mb.transformed(frame) {
            mb.material = palette.signalHousing
            mb.box(center: Vec3(0, 0, 0), size: Vec3(0.46, 0.46, 0.03), bevel: 0.005)
            mb.material = palette.darkSteel
            mb.box(min: Vec3(0.2, -0.03, -0.03), max: Vec3(0.42, 0.03, 0.0))
            mb.with(material: palette.decalBoard, texture: texture) {
                mb.decal(origin: Vec3(-0.21, -0.21, 0.017), right: Vec3(0.42, 0, 0), up: Vec3(0, 0.42, 0))
            }
        }
    }

    private func buildStopMarker(_ c: ChunkContext, chainage s: Double, direction: Direction) {
        let mb = c.mb
        if stopMarkerTexture < 0 { stopMarkerTexture = lasting(signage.stopMarker()) }
        let frame = facingFrame(c, chainage: s, direction: direction, offset: Double(World.nosingX) + 0.46, height: Double(World.platformY))
        mb.transformed(frame) {
            mb.material = palette.darkSteel
            mb.cylinder(from: Vec3(0, 0, 0), to: Vec3(0, 1.56, 0), radius: 0.022, segments: 10)
            mb.box(center: Vec3(0, 0.01, 0), size: Vec3(0.16, 0.02, 0.16), bevel: 0.004)
            mb.material = palette.signalHousing
            mb.box(center: Vec3(0, 1.38, 0), size: Vec3(0.36, 0.36, 0.022), bevel: 0.004)
            // Readable from the approaching cab and from the side window when alongside.
            mb.with(material: palette.decalBoard, texture: stopMarkerTexture) {
                mb.decal(origin: Vec3(-0.17, 1.21, 0.012), right: Vec3(0.34, 0, 0), up: Vec3(0, 0.34, 0))
                mb.decal(origin: Vec3(-0.012, 1.21, -0.17), right: Vec3(0, 0, 0.34), up: Vec3(0, 0.34, 0))
            }
            // Painted bar across the platform edge
            mb.material = palette.markerPaint
            mb.quadMetric(Vec3(-0.46, 0.004, 0.07), Vec3(0.30, 0.004, 0.07), Vec3(0.30, 0.004, -0.07), Vec3(-0.46, 0.004, -0.07))
        }
    }

    // MARK: Runtime

    /// Applies the state of one direction's signals to the lenses and lights of those that are built: each
    /// shows its aspect, or, cancelled, shows no aspect and its cross.
    func applySignals(_ signalling: Signalling, direction: Direction) {
        let aspects = signalling.aspects
        let cross = Vec3(0.92, 0.95, 1.0)
        for head in signalHeads[direction.rawValue].values where head.spec.index < aspects.count {
            let aspect = aspects[head.spec.index], cancelled = signalling.cancelled[head.spec.index]
            for (i, material) in head.lensMaterials.enumerated() {
                if i >= 3 {
                    materials.setEmissive(material, cancelled ? cross * 26 : .zero)
                } else {
                    let color = (SignalAspect(rawValue: i) ?? .red).color
                    materials.setEmissive(material, !cancelled && i == aspect.rawValue ? color * 42 : .zero)
                }
            }
            lights[head.lightIndex].color = cancelled ? cross * 0.45 : aspect.color
            lights[head.lightIndex].position = cancelled ? head.crossPosition : head.lensPositions[aspect.rawValue]
        }
    }
}
