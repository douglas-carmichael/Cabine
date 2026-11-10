//
//  People.swift
//  Cabine
//
//  Waiting passengers: simple stylised figures scattered along the platforms so stations feel occupied
//  as the train runs in. They are part of the station's static geometry.
//

import Foundation
import simd

struct PeoplePalette {
    var skin: [UInt16] = []
    var coat: [UInt16] = []
    var trousers: [UInt16] = []
    var hair: [UInt16] = []
}

extension World {
    func makePeoplePalette() -> PeoplePalette {
        let m = materials
        var p = PeoplePalette()
        for hex: UInt32 in [0xE8C4A6, 0xC99573, 0x8A5A3C, 0x5A3A28] {
            p.skin.append(m.add(color: srgb(hex), roughness: 0.6))
        }
        for hex: UInt32 in [0x23324A, 0x6B2D2A, 0x2F4F3A, 0x8A8F96, 0xB89B5E, 0x1C1D21, 0x4B3B6B, 0xA8492F, 0x2B5F75, 0xD8D3C8] {
            p.coat.append(m.add(color: srgb(hex), roughness: 0.85))
        }
        for hex: UInt32 in [0x15171C, 0x232B3D, 0x3A3530, 0x4A4F57] {
            p.trousers.append(m.add(color: srgb(hex), roughness: 0.85))
        }
        for hex: UInt32 in [0x16110D, 0x3B2616, 0x7A5A32, 0x9A9A98, 0x0C0C0E] {
            p.hair.append(m.add(color: srgb(hex), roughness: 0.7))
        }
        return p
    }

    /// One standing figure at the builder's current origin, facing local +z.
    private func person(_ mb: MeshBuilder, random: inout SeededRandom) {
        let p = peoplePalette
        let height = random.range(1.52, 1.86)
        let k = height / 1.72
        let build = random.range(0.9, 1.15)
        let coat = random.pick(p.coat), legs = random.pick(p.trousers), skin = random.pick(p.skin), hair = random.pick(p.hair)
        let longCoat = random.chance(0.35)
        let lean = random.range(-0.03, 0.03)
        mb.transformed(Mat4.scale(Vec3(k * build, k, k * build)) * Mat4.rotationX(lean)) {
            // Legs
            mb.material = legs
            let legTop: Float = 0.86
            for sx in [Float(-1), 1] {
                mb.box(center: Vec3(sx * 0.085, legTop / 2, 0), size: Vec3(0.13, legTop, 0.15), bevel: 0.035)
                mb.box(center: Vec3(sx * 0.085, 0.035, 0.04), size: Vec3(0.11, 0.07, 0.25), bevel: 0.03)
            }
            // Torso
            mb.material = coat
            let torsoBottom: Float = longCoat ? 0.50 : 0.80
            mb.box(center: Vec3(0, (torsoBottom + 1.42) / 2, 0), size: Vec3(0.40, 1.42 - torsoBottom, 0.23), bevel: 0.06)
            // Arms
            let swing = random.range(-0.12, 0.12)
            for sx in [Float(-1), 1] {
                mb.transformed(Mat4.translation(sx * 0.245, 1.38, 0) * Mat4.rotationZ(sx * 0.07) * Mat4.rotationX(sx * swing)) {
                    mb.box(center: Vec3(0, -0.30, 0), size: Vec3(0.10, 0.62, 0.115), bevel: 0.035)
                    mb.material = skin
                    mb.box(center: Vec3(0, -0.64, 0), size: Vec3(0.075, 0.09, 0.09), bevel: 0.03)
                    mb.material = coat
                }
            }
            // Neck and head
            mb.material = skin
            mb.transformed(.translation(0, 1.40, 0)) { mb.cylinder(radius: 0.05, height: 0.09, segments: 8, capBottom: false, capTop: false) }
            let turn = random.range(-0.5, 0.5)
            mb.transformed(Mat4.translation(0, 1.585, 0.005) * Mat4.rotationY(turn)) {
                mb.sphere(center: .zero, radius: 0.104, segments: 10, rings: 7, squashY: 1.16)
                mb.material = hair
                mb.transformed(.translation(0, 0.022, -0.016)) {
                    mb.sphere(center: .zero, radius: 0.109, segments: 10, rings: 6, squashY: 1.05)
                }
            }
        }
    }

    /// Scatters waiting passengers over the part of both platforms that falls inside this chunk.
    func buildPeople(_ c: ChunkContext, station: Station) {
        let mb = c.mb
        for (sideIndex, side) in [1.0, -1.0].enumerated() {
            var random = SeededRandom(UInt64(station.id) &* 7919 &+ UInt64(sideIndex) &* 104_729 &+ 13)
            let count = 7 + random.int(11)
            var placed: [(Double, Double)] = []
            for _ in 0..<count {
                // Positions are drawn for the whole platform so they do not depend on how it is chunked.
                let s = station.start + random.rangeDouble(5, Station.boxLength - 5)
                let offset = Double(World.nosingX) + random.rangeDouble(1.05, 3.5)
                let heading = Float(random.range(-0.7, 0.7))
                let seed = random.nextUInt64()
                if placed.contains(where: { abs($0.0 - s) < 0.7 && abs($0.1 - offset) < 0.6 }) { continue }
                // Keep the way-out passages and the seats clear.
                var blocked = false
                let kinds = side > 0 ? World.baysRight : World.baysLeft
                for i in 0..<World.bayCount where kinds[i] != .poster {
                    let center = World.bayCenter(station, i)
                    let reach = kinds[i] == .exit ? World.passageWidth / 2 + 0.3 : 1.3
                    if abs(s - center) < reach && offset > Double(World.nosingX) + 2.6 { blocked = true }
                }
                for bin in World.binPositions where abs(s - station.start - bin) < 0.75 && offset > World.binOffset - 0.8 { blocked = true }
                if blocked { continue }
                placed.append((s, offset))
                guard s >= c.s0 && s < c.s1 else { continue }
                var figure = SeededRandom(seed)
                // Face the track, give or take.
                let facing = (side > 0 ? Float.pi / 2 : -Float.pi / 2) + Float.pi + heading
                mb.transformed(c.placement(s, x: side * offset, y: Double(World.platformY)) * Mat4.rotationY(facing)) {
                    person(mb, random: &figure)
                }
            }
        }
    }
}
