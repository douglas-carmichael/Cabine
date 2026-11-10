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
    /// Indexed by `SignalAspect.rawValue`: red, yellow, green.
    let lensMaterials: [UInt16]
    let lensPositions: [DVec3]
    let lightIndex: Int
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
        for direction in Direction.allCases {
            if station == nil {
                for spec in line.makeSignals(direction) {
                    let s = line.chainage(spec.position, direction)
                    if s >= c.s0 && s < c.s1 { buildSignal(c, spec: spec, chainage: s) }
                }
                for zone in line.zones(in: direction) {
                    let entry = line.chainage(zone.entry, direction)
                    if entry >= c.s0 && entry < c.s1, line.station(containing: entry, margin: 2) == nil {
                        buildSpeedBoard(c, chainage: entry, direction: direction, limit: Int((zone.limit * 3.6).rounded()))
                    }
                    let resume = line.chainage(zone.exit + TrainSpec.length, direction)
                    if resume >= c.s0 && resume < c.s1, line.station(containing: resume, margin: 2) == nil {
                        buildSpeedBoard(c, chainage: resume, direction: direction, limit: nil)
                    }
                }
            } else if let station {
                let marker = line.chainage(line.stopPosition(station, direction) - TrainSpec.markerSetback, direction)
                if marker >= c.s0 && marker < c.s1 { buildStopMarker(c, chainage: marker, direction: direction) }
            }
        }
    }

    /// Frame on the right-hand side of the track for a direction of travel: local +z faces an approaching
    /// driver and local +x is that driver's right.
    private func facingFrame(_ c: ChunkContext, chainage s: Double, direction: Direction, offset: Double, height: Double) -> Mat4 {
        let side: Double = direction == .west ? 1 : -1
        var m = c.placement(s, x: side * offset, y: height)
        if direction == .east { m = m * Mat4.rotationY(.pi) }
        return m
    }

    private func buildSignal(_ c: ChunkContext, spec: SignalSpec, chainage s: Double) {
        let mb = c.mb
        let p = palette
        let frame = facingFrame(c, chainage: s, direction: spec.direction, offset: Double(World.tunnelHalfWidth) - 0.30, height: 2.78)
        // red, yellow, green — matching SignalAspect raw values; green sits at the top.
        let offsets: [Float] = [-0.25, 0, 0.25]
        var lensMaterials: [UInt16] = []
        var lensPositions: [DVec3] = []
        mb.transformed(frame) {
            mb.material = p.signalHousing
            mb.box(center: Vec3(0, 0, -0.02), size: Vec3(0.38, 0.96, 0.03), bevel: 0.006)
            mb.box(center: Vec3(0, 0, 0.06), size: Vec3(0.24, 0.82, 0.16), bevel: 0.02)
            mb.material = p.darkSteel
            mb.box(min: Vec3(0.10, 0.28, -0.03), max: Vec3(0.32, 0.34, 0.03))
            mb.box(min: Vec3(0.10, -0.34, -0.03), max: Vec3(0.32, -0.28, 0.03))
            for (i, y) in offsets.enumerated() {
                let aspect = SignalAspect(rawValue: i) ?? .red
                let lens = materials.add(color: aspect.color * 0.035 + Vec3(repeating: 0.006), roughness: 0.25)
                lensMaterials.append(lens)
                mb.material = lens
                mb.transformed(.translation(0, y, 0.142)) { mb.disc(radius: 0.062, segments: 20, uvFit: false) }
                mb.material = p.signalHousing
                mb.box(center: Vec3(0, y + 0.082, 0.185), size: Vec3(0.17, 0.016, 0.10), bevel: 0.004)
                lensPositions.append(c.origin + DVec3(frame.transformPoint(Vec3(0, y, 0.16))))
            }
            mb.with(material: p.decalMatte, texture: signage.signalPlate(spec.name)) {
                mb.decal(origin: Vec3(-0.13, -0.60, 0.0), right: Vec3(0.26, 0, 0), up: Vec3(0, 0.0975, 0))
            }
        }
        let facing = simd_normalize(frame.transformDirection(Vec3(0, 0, 1)))
        let light = addLight(WorldLight(kind: .point, position: lensPositions[2], color: SignalAspect.green.color, range: 9,
                                        radius: 0.06, intensity: 1.4, glare: 18, glareRadius: 0.17, glareFacing: facing,
                                        sMin: s - 9, sMax: s + 9))
        signalHeads[spec.direction.rawValue].append(SignalHead(spec: spec, lensMaterials: lensMaterials, lensPositions: lensPositions, lightIndex: light))
    }

    private func buildSpeedBoard(_ c: ChunkContext, chainage s: Double, direction: Direction, limit: Int?) {
        let mb = c.mb
        let key = limit ?? 0
        let texture: TextureID
        if let cached = speedBoardTextures[key] {
            texture = cached
        } else {
            texture = signage.speedBoard(limit: limit)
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
        if stopMarkerTexture < 0 { stopMarkerTexture = signage.stopMarker() }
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

    /// Applies the aspects of one direction's signals to their lenses and lights.
    func applySignals(_ aspects: [SignalAspect], direction: Direction) {
        let heads = signalHeads[direction.rawValue]
        for head in heads where head.spec.index < aspects.count {
            let aspect = aspects[head.spec.index]
            for (i, material) in head.lensMaterials.enumerated() {
                let lit = i == aspect.rawValue
                let color = (SignalAspect(rawValue: i) ?? .red).color
                materials.setEmissive(material, lit ? color * 42 : .zero)
            }
            lights[head.lightIndex].color = aspect.color
            lights[head.lightIndex].position = head.lensPositions[aspect.rawValue]
        }
    }
}
