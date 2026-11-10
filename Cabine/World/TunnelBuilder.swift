//
//  TunnelBuilder.swift
//  Cabine
//
//  Running tunnel between stations: a masonry vault for two tracks, with refuge niches, cable runs on
//  both walls, sparse lamps, and the rubber-tyre track (rails, roll ways and lateral guide bars).
//

import Foundation
import simd

/// One straight piece of a cross-section. Rings built from the same segment list can be stitched together
/// even when individual points move (e.g. a wall stepping back into a niche).
struct RingSegment {
    var a: Vec2
    var b: Vec2
    var na: Vec2
    var nb: Vec2
    var material: UInt16
    var colorA: UInt32
    var colorB: UInt32
    var ua: Float
    var ub: Float
    /// When set, texture u runs along the track and v across the profile (used for wall tiles).
    var swapUV = false
}

/// Accumulates a cross-section in drawing order. Seen from behind, the surface normal lies to the right
/// of the direction of travel, so a clockwise outline faces inwards.
struct RingBuilder {
    var segments: [RingSegment] = []
    private var perimeter: Float = 0

    mutating func add(_ a: Vec2, _ b: Vec2, material: UInt16, shadeA: UInt32, shadeB: UInt32,
                      normalA: Vec2? = nil, normalB: Vec2? = nil, lateralUV: Bool = false, swapUV: Bool = false) {
        let d = b - a
        let len = simd_length(d)
        let n = len > 1e-6 ? Vec2(d.y, -d.x) / len : Vec2(0, 1)
        let ua = lateralUV ? a.x : perimeter
        let ub = lateralUV ? b.x : perimeter + len
        segments.append(RingSegment(a: a, b: b, na: normalA ?? n, nb: normalB ?? n, material: material,
                                    colorA: shadeA, colorB: shadeB, ua: ua, ub: ub, swapUV: swapUV))
        perimeter += len
    }
}

extension World {
    // Running tunnel cross-section (metres, rail level at y = 0)
    static let tunnelHalfWidth: Float = 3.55
    static let trackBedY: Float = -0.22
    static let ductTopY: Float = 0.05
    static let ductInnerX: Float = 3.20
    static let tunnelSpringY: Float = 2.40
    static let tunnelRise: Float = 2.30
    static let nicheTopY: Float = 2.05
    static let nicheDepth: Float = 0.55
    static let nicheLength = 1.4

    // MARK: Ring emission

    @discardableResult
    func emitRing(_ c: ChunkContext, s: Double, segments: [RingSegment]) -> UInt32 {
        let f = c.alignment.frame(at: s)
        let o = c.local(f.position)
        let v = c.v(s)
        let mb = c.mb
        let base = UInt32(mb.vertices.count)
        for seg in segments {
            mb.material = seg.material
            mb.color = seg.colorA
            mb.vertex(o + f.right * seg.a.x + f.up * seg.a.y, f.right * seg.na.x + f.up * seg.na.y,
                      seg.swapUV ? Vec2(v, seg.ua) : Vec2(seg.ua, v))
            mb.color = seg.colorB
            mb.vertex(o + f.right * seg.b.x + f.up * seg.b.y, f.right * seg.nb.x + f.up * seg.nb.y,
                      seg.swapUV ? Vec2(v, seg.ub) : Vec2(seg.ub, v))
        }
        mb.color = 0xFFFF_FFFF
        return base
    }

    func stitchRings(_ c: ChunkContext, _ base0: UInt32, _ base1: UInt32, segments: [RingSegment]) {
        for (i, seg) in segments.enumerated() where simd_distance_squared(seg.a, seg.b) > 1e-10 {
            let a = base0 + UInt32(i * 2), b = a + 1
            let d = base1 + UInt32(i * 2), cc = d + 1
            c.mb.tri(a, d, cc)
            c.mb.tri(a, cc, b)
        }
    }

    /// Flat faces joining two different cross-sections at the same chainage (niche ends and similar steps).
    func stitchTransition(_ c: ChunkContext, s: Double, from: [RingSegment], to: [RingSegment], shade: UInt32) {
        let f = c.alignment.frame(at: s)
        let o = c.local(f.position)
        let mb = c.mb
        for i in 0..<min(from.count, to.count) {
            let A = o + f.right * from[i].a.x + f.up * from[i].a.y
            let B = o + f.right * from[i].b.x + f.up * from[i].b.y
            let D = o + f.right * to[i].a.x + f.up * to[i].a.y
            let C = o + f.right * to[i].b.x + f.up * to[i].b.y
            var n = simd_cross(D - A, C - A) + simd_cross(C - A, B - A)
            let area = simd_length(n)
            if area < 1e-6 { continue }
            n /= area
            mb.material = to[i].material
            mb.color = shade
            let va = mb.vertex(A, n, Vec2(from[i].a.x, from[i].a.y))
            let vb = mb.vertex(B, n, Vec2(from[i].b.x, from[i].b.y))
            let vd = mb.vertex(D, n, Vec2(to[i].a.x, to[i].a.y))
            let vc = mb.vertex(C, n, Vec2(to[i].b.x, to[i].b.y))
            mb.tri(va, vd, vc)
            mb.tri(va, vc, vb)
        }
        mb.color = 0xFFFF_FFFF
    }

    // MARK: Cross-section

    func tunnelSegments(nicheLeft dL: Float, nicheRight dR: Float) -> [RingSegment] {
        let p = palette
        let W = World.tunnelHalfWidth, floorY = World.trackBedY, ductTop = World.ductTopY, ductIn = World.ductInnerX
        let springY = World.tunnelSpringY, rise = World.tunnelRise, nicheTop = World.nicheTopY
        var ring = RingBuilder()

        // Track bed
        let xs: [Float] = [ductIn, 1.6, 0, -1.6, -ductIn]
        let aos: [Float] = [0.6, 0.92, 1.0, 0.92, 0.6]
        for i in 0..<4 {
            ring.add(Vec2(xs[i], floorY), Vec2(xs[i + 1], floorY), material: p.ballast,
                     shadeA: packShade(1, ao: aos[i]), shadeB: packShade(1, ao: aos[i + 1]), lateralUV: true)
        }
        let nicheShade = packShade(0.7, ao: 0.45)
        let wallLow = packShade(0.72, ao: 0.7), wallHigh = packShade(1, ao: 1)

        // Left side, going up
        ring.add(Vec2(-ductIn, floorY), Vec2(-ductIn, ductTop), material: p.duct, shadeA: packShade(0.7, ao: 0.55), shadeB: packShade(1, ao: 0.9))
        ring.add(Vec2(-ductIn, ductTop), Vec2(-W, ductTop), material: p.duct, shadeA: packShade(1, ao: 0.9), shadeB: packShade(0.8, ao: 0.65))
        ring.add(Vec2(-W, ductTop), Vec2(-W - dL, ductTop), material: p.duct, shadeA: nicheShade, shadeB: nicheShade)
        ring.add(Vec2(-W - dL, ductTop), Vec2(-W - dL, nicheTop), material: p.tunnelWall,
                 shadeA: dL > 0 ? nicheShade : wallLow, shadeB: dL > 0 ? nicheShade : wallHigh)
        ring.add(Vec2(-W - dL, nicheTop), Vec2(-W, nicheTop), material: p.tunnelWall, shadeA: nicheShade, shadeB: nicheShade)
        ring.add(Vec2(-W, nicheTop), Vec2(-W, springY), material: p.tunnelWall, shadeA: wallHigh, shadeB: wallHigh)

        // Vault
        let steps = 22
        func vaultPoint(_ phi: Float) -> Vec2 { Vec2(W * cos(phi), springY + rise * sin(phi)) }
        func vaultNormal(_ phi: Float) -> Vec2 { -simd_normalize(Vec2(cos(phi) / W, sin(phi) / rise)) }
        func vaultShade(_ phi: Float) -> UInt32 { packShade(1 - 0.25 * sin(phi), ao: 1 - 0.12 * sin(phi)) }
        for i in 0..<steps {
            let p0 = Float.pi * (1 - Float(i) / Float(steps)), p1 = Float.pi * (1 - Float(i + 1) / Float(steps))
            ring.add(vaultPoint(p0), vaultPoint(p1), material: p.tunnelVault, shadeA: vaultShade(p0), shadeB: vaultShade(p1),
                     normalA: vaultNormal(p0), normalB: vaultNormal(p1))
        }

        // Right side, going down
        ring.add(Vec2(W, springY), Vec2(W, nicheTop), material: p.tunnelWall, shadeA: wallHigh, shadeB: wallHigh)
        ring.add(Vec2(W, nicheTop), Vec2(W + dR, nicheTop), material: p.tunnelWall, shadeA: nicheShade, shadeB: nicheShade)
        ring.add(Vec2(W + dR, nicheTop), Vec2(W + dR, ductTop), material: p.tunnelWall,
                 shadeA: dR > 0 ? nicheShade : wallHigh, shadeB: dR > 0 ? nicheShade : wallLow)
        ring.add(Vec2(W + dR, ductTop), Vec2(W, ductTop), material: p.duct, shadeA: nicheShade, shadeB: nicheShade)
        ring.add(Vec2(W, ductTop), Vec2(ductIn, ductTop), material: p.duct, shadeA: packShade(0.8, ao: 0.65), shadeB: packShade(1, ao: 0.9))
        ring.add(Vec2(ductIn, ductTop), Vec2(ductIn, floorY), material: p.duct, shadeA: packShade(1, ao: 0.9), shadeB: packShade(0.7, ao: 0.55))
        return ring.segments
    }

    /// Refuge niches in a tunnel zone, alternating sides.
    func niches(zoneStart: Double, zoneEnd: Double) -> [(start: Double, end: Double, left: Bool)] {
        var out: [(Double, Double, Bool)] = []
        var s = zoneStart + 18
        var k = 0
        while s + World.nicheLength < zoneEnd - 14 {
            out.append((s, s + World.nicheLength, k % 2 == 0))
            s += 28
            k += 1
        }
        return out
    }

    // MARK: Chunk

    func buildTunnelChunk(_ c: ChunkContext, zoneStart: Double, zoneEnd: Double) {
        let zoneNiches = niches(zoneStart: zoneStart, zoneEnd: zoneEnd).filter { $0.end > c.s0 && $0.start < c.s1 }
        var breaks = c.ringStations()
        for n in zoneNiches {
            if n.start > c.s0 && n.start < c.s1 { breaks.append(n.start) }
            if n.end > c.s0 && n.end < c.s1 { breaks.append(n.end) }
        }
        breaks.sort()

        func state(at s: Double) -> (Float, Float) {
            for n in zoneNiches where s > n.start && s < n.end {
                return n.left ? (World.nicheDepth, 0) : (0, World.nicheDepth)
            }
            return (0, 0)
        }

        var previousBase: UInt32? = nil
        var previousState: (Float, Float)? = nil
        var previousSegments: [RingSegment] = []
        for j in 0..<(breaks.count - 1) {
            let a = breaks[j], b = breaks[j + 1]
            if b - a < 1e-4 { continue }
            let st = state(at: (a + b) / 2)
            let baseA: UInt32
            let segments: [RingSegment]
            if let pb = previousBase, let ps = previousState, ps == st {
                baseA = pb
                segments = previousSegments
            } else {
                segments = tunnelSegments(nicheLeft: st.0, nicheRight: st.1)
                if previousState != nil {
                    stitchTransition(c, s: a, from: previousSegments, to: segments, shade: packShade(0.7, ao: 0.5))
                }
                baseA = emitRing(c, s: a, segments: segments)
            }
            let baseB = emitRing(c, s: b, segments: segments)
            stitchRings(c, baseA, baseB, segments: segments)
            previousBase = baseB
            previousState = st
            previousSegments = segments
        }

        buildTrack(c, offset: Line.trackOffset)
        buildTrack(c, offset: -Line.trackOffset)
        buildCables(c)
        buildTunnelLamps(c, zoneStart: zoneStart, zoneEnd: zoneEnd)
        buildTunnelFittings(c, zoneStart: zoneStart, zoneEnd: zoneEnd)
        if c.s0 <= 0.01 { buildLineEnd(c, s: 0.3, facingForward: true) }
        if c.s1 >= line.length - 0.01 { buildLineEnd(c, s: line.length - 0.3, facingForward: false) }
    }

    // MARK: Track

    private static let railProfile: [Vec2] = [
        Vec2(-0.065, -0.150), Vec2(0.065, -0.150), Vec2(0.065, -0.138), Vec2(0.009, -0.125), Vec2(0.009, -0.040),
        Vec2(0.032, -0.034), Vec2(0.032, -0.005), Vec2(0.026, 0.0), Vec2(-0.026, 0.0), Vec2(-0.032, -0.005),
        Vec2(-0.032, -0.034), Vec2(-0.009, -0.040), Vec2(-0.009, -0.125), Vec2(-0.065, -0.138)
    ]

    func buildTrack(_ c: ChunkContext, offset: Double) {
        let p = palette
        let mb = c.mb
        let stations = c.ringStations()

        var rail = Profile(World.railProfile, closed: true)
        rail.smoothCos = 0.3
        var railMaterials = [UInt16](repeating: p.railRust, count: World.railProfile.count)
        railMaterials[6] = p.railHead
        railMaterials[7] = p.railHead
        railMaterials[8] = p.railHead
        rail.segmentMaterials = railMaterials

        var rollway = Profile([Vec2(-0.15, -0.155), Vec2(0.15, -0.155), Vec2(0.15, 0.02), Vec2(-0.15, 0.02)], closed: true)
        rollway.smoothCos = 2
        rollway.segmentMaterials = [p.rollway, p.rollway, p.rollwayTop, p.rollway]

        for side in [-1.0, 1.0] {
            mb.color = packShade(1, ao: 0.95)
            mb.sweep(rail, frames: stations.map { c.sweepFrame($0, x: offset + side * 0.7525) })
            mb.sweep(rollway, frames: stations.map { c.sweepFrame($0, x: offset + side * 1.02) })

            // Lateral guide bar: an angle section whose inner face is polished by the guide tyres.
            let pts: [Vec2] = side > 0
                ? [Vec2(0, 0.22), Vec2(0.02, 0.22), Vec2(0.02, 0.335), Vec2(0.075, 0.335), Vec2(0.075, 0.36), Vec2(0, 0.36)]
                : [Vec2(0, 0.36), Vec2(-0.075, 0.36), Vec2(-0.075, 0.335), Vec2(-0.02, 0.335), Vec2(-0.02, 0.22), Vec2(0, 0.22)]
            var bar = Profile(pts, closed: true)
            bar.smoothCos = 2
            bar.segmentMaterials = [p.guideBar, p.guideBar, p.guideBar, p.guideBar, p.guideBar, p.guideFace]
            mb.sweep(bar, frames: stations.map { c.sweepFrame($0, x: offset + side * 1.30) })
        }
        mb.color = 0xFFFF_FFFF

        // Sleepers at a fixed global pitch so they line up across chunk boundaries.
        let pitch = 0.75
        var k = Int((c.s0 / pitch).rounded(.up))
        mb.material = p.sleeper
        while Double(k) * pitch < c.s1 {
            let s = Double(k) * pitch
            mb.color = packShade(0.8 + 0.2 * Float((k * 37) % 11) / 10, ao: 0.9)
            mb.transformed(c.placement(s, x: offset, y: -0.225)) {
                mb.box(center: .zero, size: Vec3(2.42, 0.14, 0.24))
            }
            k += 1
        }
        mb.color = 0xFFFF_FFFF

        // Guide-bar supports with insulators.
        let postPitch = 2.5
        k = Int((c.s0 / postPitch).rounded(.up))
        while Double(k) * postPitch < c.s1 {
            let s = Double(k) * postPitch
            for side in [-1.0, 1.0] {
                mb.transformed(c.placement(s, x: offset + side * 1.375, y: 0)) {
                    mb.material = p.guideBar
                    mb.box(min: Vec3(-0.035, -0.155, -0.04), max: Vec3(0.035, 0.14, 0.04))
                    mb.material = p.insulator
                    mb.transformed(.translation(0, 0.14, 0)) { mb.cylinder(radius: 0.045, height: 0.10, segments: 10, bevel: 0.012) }
                    mb.material = p.guideBar
                    mb.box(min: Vec3(Float(-side) * 0.075 - 0.02, 0.24, -0.03), max: Vec3(Float(-side) * 0.075 + 0.055, 0.335, 0.03))
                }
            }
            k += 1
        }
    }

    // MARK: Cables

    func buildCables(_ c: ChunkContext) {
        let p = palette
        let mb = c.mb
        let span = 1.25
        // (height, radius, red?)
        let runs: [(Float, Float, Bool)] = [(1.28, 0.020, false), (1.46, 0.016, false), (1.62, 0.022, false), (1.80, 0.014, true), (1.96, 0.018, false), (2.14, 0.024, false)]
        var samples: [Double] = [c.s0]
        var k = Int((c.s0 / (span / 2)).rounded(.down)) + 1
        while Double(k) * span / 2 < c.s1 - 1e-6 {
            samples.append(Double(k) * span / 2)
            k += 1
        }
        samples.append(c.s1)

        for side in [-1.0, 1.0] {
            for (i, run) in runs.enumerated() where !(side < 0 && i == 3) {
                let x = side * Double(World.tunnelHalfWidth - 0.075)
                var path: [Vec3] = []
                path.reserveCapacity(samples.count)
                for s in samples {
                    let t = (s / span) - (s / span).rounded(.down)
                    let sag = 0.022 * 4 * t * (1 - t)
                    let f = c.alignment.frame(at: s)
                    path.append(c.local(f.point(x: x, y: Double(run.0) - sag)))
                }
                mb.material = run.2 ? p.cableRed : p.cable
                mb.tube(path, radius: run.1, sides: 5)
            }
            // Brackets
            var b = Int((c.s0 / span).rounded(.up))
            mb.material = p.bracket
            while Double(b) * span < c.s1 {
                let s = Double(b) * span
                mb.transformed(c.placement(s, x: side * Double(World.tunnelHalfWidth - 0.05), y: 1.72)) {
                    mb.box(center: .zero, size: Vec3(0.10, 1.04, 0.035))
                }
                b += 1
            }
        }
    }

    // MARK: Lamps

    func buildTunnelLamps(_ c: ChunkContext, zoneStart: Double, zoneEnd: Double) {
        let p = palette
        let mb = c.mb
        var s = zoneStart + 12
        var k = 0
        while s < zoneEnd - 8 {
            defer { s += 20; k += 1 }
            guard s >= c.s0 && s < c.s1 else { continue }
            let side: Double = k % 2 == 0 ? -1 : 1
            let wallX = side * Double(World.tunnelHalfWidth)
            let reach = 0.30
            mb.transformed(c.placement(s, x: wallX - side * reach, y: 2.66)) {
                mb.material = p.bracket
                mb.box(min: Vec3(Float(side) * 0.0 - (side > 0 ? 0 : Float(reach)), 0.10, -0.015),
                       max: Vec3((side > 0 ? Float(reach) : 0), 0.13, 0.015))
                mb.material = p.lampHousing
                mb.transformed(.translation(0, 0.02, 0)) { mb.cylinder(radius: 0.062, height: 0.10, segments: 14, bevel: 0.012) }
                mb.material = p.lampTube
                mb.transformed(.translation(0, -0.13, 0)) { mb.cylinder(radius: 0.046, height: 0.15, segments: 12, bevel: 0.012) }
            }
            let f = c.alignment.frame(at: s)
            addLight(WorldLight(kind: .point, position: f.point(x: wallX - side * reach, y: 2.60),
                                color: lightTint(5200) * World.tunnelLampIntensity, range: 18, radius: 0.06,
                                glare: 0.9, glareRadius: 0.2, sMin: s - 18, sMax: s + 18))
        }
    }

    // MARK: End of the line

    /// Closing wall and buffer stops at the far end of the tail tracks.
    func buildLineEnd(_ c: ChunkContext, s: Double, facingForward: Bool) {
        let p = palette
        let mb = c.mb
        let flip: Float = facingForward ? -1 : 1
        mb.transformed(c.placement(s) * Mat4.scale(Vec3(1, 1, flip))) {
            mb.material = p.darkConcrete
            mb.color = packShade(0.8, ao: 0.8)
            mb.quadMetric(Vec3(-4.2, -0.4, 0), Vec3(4.2, -0.4, 0), Vec3(4.2, 5.0, 0), Vec3(-4.2, 5.0, 0))
            mb.color = 0xFFFF_FFFF
        }
        let stopS = facingForward ? s + 7 : s - 7
        for offset in [-Line.trackOffset, Line.trackOffset] {
            mb.transformed(c.placement(stopS, x: offset, y: 0)) {
                mb.material = p.hazard
                mb.box(center: Vec3(0, 0.95, 0), size: Vec3(2.0, 0.36, 0.28), bevel: 0.01)
                mb.material = p.paintedSteel
                mb.box(center: Vec3(-0.8, 0.40, 0), size: Vec3(0.16, 0.9, 0.2))
                mb.box(center: Vec3(0.8, 0.40, 0), size: Vec3(0.16, 0.9, 0.2))
                mb.box(center: Vec3(-0.8, 0.45, flip * -0.6), size: Vec3(0.12, 0.12, 1.3))
                mb.box(center: Vec3(0.8, 0.45, flip * -0.6), size: Vec3(0.12, 0.12, 1.3))
            }
            let f = c.alignment.frame(at: stopS)
            addLight(WorldLight(kind: .point, position: f.point(x: offset, y: 1.5), color: Vec3(3.0, 0.12, 0.05), range: 12,
                                radius: 0.08, glare: 6, glareRadius: 0.18, sMin: stopS - 12, sMax: stopS + 12))
        }
    }
}
