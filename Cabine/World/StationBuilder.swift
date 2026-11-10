//
//  StationBuilder.swift
//  Cabine
//
//  Vaulted stations with two side platforms: glazed tile, a coloured plinth, poster bays, name plates,
//  seats, way-out passages and suspended strip lighting.
//

import Foundation
import simd

/// Per-station materials and textures.
struct StationKit {
    var tile: UInt16
    var plinth: UInt16
    var vault: UInt16
    var accentGloss: UInt16
    var accentPlastic: UInt16
    var diffuser: UInt16
    var housing: UInt16
    var passageCeiling: UInt16
    /// The name plate and the two next-train indicators: drawn while any of the station is built.
    var signTexture: TextureID = -1
    var indicatorForward: TextureID = -1
    var indicatorReverse: TextureID = -1
    /// The poster in each advertising bay (`Adverts.plan`), settled when the line is loaded.
    var adverts: [Int] = []
}

enum BayKind { case poster, sign, exit }

extension World {
    // Station cross-section (metres, rail level at y = 0)
    static let stationA: Float = 6.9
    static let stationYc: Float = 1.6
    static let stationB: Float = 4.3
    static let platformY: Float = 1.05
    static let nosingX: Float = 2.78
    static let recessX: Float = 3.13
    static let nosingBottomY: Float = 0.90
    static let luminaireX: Float = 3.55
    static let luminaireY: Float = 3.92
    static let stationLineIntensity: Float = 12
    static let plinthTopY: Float = 1.33
    static let passageTopY: Float = 3.20
    static let passageDepth: Float = 2.8
    static let passageWidth = 2.5
    /// The doorway in the side of a way-out passage, by which people leave the station and come into it:
    /// how far behind the platform wall it begins, how wide it is and how high.
    static let doorwayStart: Float = 0.5
    static let doorwayWidth: Float = 1.15
    static let doorwayHeight: Float = 2.06
    static let paintStartY: Float = 3.75
    static let bayPitch = 6.7
    static let bayStart = 4.15
    static let bayCount = 11

    static let baysRight: [BayKind] = [.poster, .sign, .poster, .exit, .poster, .sign, .poster, .poster, .sign, .poster, .poster]
    static let baysLeft: [BayKind] = [.poster, .poster, .sign, .poster, .poster, .sign, .poster, .exit, .poster, .sign, .poster]

    /// Right-hand station wall: horizontal position and inward unit normal at a given height.
    static func stationWall(at y: Float) -> (x: Float, normal: Vec2) {
        let t = (y - stationYc) / stationB
        let x = stationA * sqrt(max(0, 1 - t * t))
        let n = -simd_normalize(Vec2(x / (stationA * stationA), (y - stationYc) / (stationB * stationB)))
        return (x, n)
    }

    static func bayCenter(_ station: Station, _ index: Int) -> Double {
        station.start + bayStart + bayPitch * (Double(index) + 0.5)
    }

    func stationKit(for station: Station) -> StationKit {
        if var kit = stationKits[station.id] {
            if kit.signTexture < 0 {
                drawStationTextures(&kit, station: station)
                stationKits[station.id] = kit
            }
            return kit
        }
        let theme = station.theme
        let m = materials
        let temp = lightTint(theme.lightTemperature)
        let tile = m.add(color: theme.tileTint, layer: .tile)
        let vault: UInt16 = theme.vault == .painted
            ? m.add(color: Vec3(0.80, 0.78, 0.72), roughness: 1.9, layer: .paint)
            : tile
        var kit = StationKit(
            tile: tile,
            plinth: m.add(color: theme.accent * 0.85 + Vec3(repeating: 0.02), layer: .tile),
            vault: vault,
            accentGloss: m.add(color: theme.accent, roughness: 0.9, layer: .paint),
            accentPlastic: m.add(color: theme.accent * 0.9, roughness: 0.32),
            diffuser: m.add(color: Vec3(0.9, 0.9, 0.9), roughness: 0.5, emissive: temp * (World.stationLineIntensity / 0.22) * 0.9),
            housing: m.add(color: Vec3(0.86, 0.86, 0.84), roughness: 1.2, layer: .paint),
            passageCeiling: m.add(color: Vec3(0.85, 0.85, 0.82), roughness: 1.6, layer: .paint))
        kit.adverts = Adverts.plan(station: station.id, seed: seed)
        drawStationTextures(&kit, station: station)
        stationKits[station.id] = kit
        return kit
    }

    private func drawStationTextures(_ kit: inout StationKit, station: Station) {
        kit.signTexture = signage.stationName(station.name)
        kit.indicatorForward = signage.nextTrainIndicator(destination: line.lastTerminus.name, first: 2 + station.id % 3, second: 6 + (station.id * 2) % 4)
        kit.indicatorReverse = signage.nextTrainIndicator(destination: line.firstTerminus.name, first: 1 + (station.id * 2) % 4, second: 5 + station.id % 3)
        for advert in Set(kit.adverts) where advert >= 0 { retainAdvert(advert) }
    }

    /// Lets go of a station's textures once none of it is built; its materials are kept for the next time.
    func releaseStationTextures(_ id: Int) {
        guard var kit = stationKits[id] else { return }
        for texture in [kit.signTexture, kit.indicatorForward, kit.indicatorReverse] { renderer.releaseTexture(texture) }
        for advert in Set(kit.adverts) where advert >= 0 { releaseAdvert(advert) }
        kit.signTexture = -1
        kit.indicatorForward = -1
        kit.indicatorReverse = -1
        stationKits[id] = kit
    }

    // MARK: Cross-section

    /// Station cross-section. When a way-out passage is open on a side, the lower wall on that side is
    /// re-routed around the passage (floor, end wall, ceiling) using the same number of segments.
    func stationSegments(_ kit: StationKit, style: VaultStyle, passageLeft: Bool, passageRight: Bool) -> [RingSegment] {
        let p = palette
        let floorY = World.trackBedY, rx = World.recessX, nx = World.nosingX, nb = World.nosingBottomY, py = World.platformY
        let a = World.stationA, b = World.stationB, yc = World.stationYc
        let wallX = World.stationWall(at: py).x
        var ring = RingBuilder()

        // Track bed
        let xs: [Float] = [rx, 1.6, 0, -1.6, -rx]
        let aos: [Float] = [0.5, 0.9, 1.0, 0.9, 0.5]
        for i in 0..<4 {
            ring.add(Vec2(xs[i], floorY), Vec2(xs[i + 1], floorY), material: p.ballast,
                     shadeA: packShade(1, ao: aos[i]), shadeB: packShade(1, ao: aos[i + 1]), lateralUV: true)
        }
        let under = packShade(0.55, ao: 0.4)

        func platformTop(side: Float, fromWall: Bool) {
            // Strips from the platform edge towards the wall.
            let bounds: [Float] = [nx, nx + 0.12, nx + 0.42, nx + 0.82, wallX]
            let mats: [UInt16] = [p.platformEdge, p.platformFloor, p.tactile, p.platformFloor]
            let order = fromWall ? [3, 2, 1, 0] : [0, 1, 2, 3]
            for i in order {
                let x0 = fromWall ? bounds[i + 1] : bounds[i]
                let x1 = fromWall ? bounds[i] : bounds[i + 1]
                let ao0: Float = x0 >= wallX - 0.01 ? 0.72 : 1, ao1: Float = x1 >= wallX - 0.01 ? 0.72 : 1
                ring.add(Vec2(side * x0, py), Vec2(side * x1, py), material: mats[i],
                         shadeA: packShade(1, ao: ao0), shadeB: packShade(1, ao: ao1), lateralUV: true)
            }
        }

        // Left platform
        ring.add(Vec2(-rx, floorY), Vec2(-rx, nb), material: p.darkConcrete, shadeA: under, shadeB: under)
        ring.add(Vec2(-rx, nb), Vec2(-nx, nb), material: p.darkConcrete, shadeA: under, shadeB: packShade(0.6, ao: 0.55))
        ring.add(Vec2(-nx, nb), Vec2(-nx, py), material: p.platformEdge, shadeA: packShade(0.85, ao: 0.85), shadeB: packShade(1, ao: 1))
        platformTop(side: -1, fromWall: false)

        // Vault. Angles run from the left platform (pi + phi0) over the crown to the right platform (-phi0).
        func phi(_ y: Float) -> Float { asin((y - yc) / b) }
        func point(_ ph: Float) -> Vec2 { Vec2(a * cos(ph), yc + b * sin(ph)) }
        func normal(_ ph: Float) -> Vec2 { -simd_normalize(Vec2(cos(ph) / a, sin(ph) / b)) }
        let phiBase = phi(py), phiPlinth = phi(World.plinthTopY), phiPassage = phi(World.passageTopY), phiPaint = phi(World.paintStartY)

        struct Span { var from: Float; var to: Float; var steps: Int; var zone: Int }   // zone 0 plinth, 1 lower wall, 2 wall, 3 crown
        let spans: [Span] = [
            Span(from: .pi - phiBase, to: .pi - phiPlinth, steps: 3, zone: 0),
            Span(from: .pi - phiPlinth, to: .pi - phiPassage, steps: 6, zone: 1),
            Span(from: .pi - phiPassage, to: .pi - phiPaint, steps: 2, zone: 2),
            Span(from: .pi - phiPaint, to: phiPaint, steps: 26, zone: 3),
            Span(from: phiPaint, to: phiPassage, steps: 2, zone: 2),
            Span(from: phiPassage, to: phiPlinth, steps: 6, zone: 1),
            Span(from: phiPlinth, to: phiBase, steps: 3, zone: 0)
        ]

        // Route around an open passage: 9 segments = floor (3), end wall (3), ceiling (3).
        func passagePoint(side: Float, index: Int) -> Vec2 {
            let d = World.passageDepth, top = World.passageTopY
            let topX = World.stationWall(at: top).x
            let path: [Vec2] = [Vec2(wallX, py), Vec2(wallX + d, py), Vec2(wallX + d, top), Vec2(topX, top)]
            let leg = min(index / 3, 2), t = Float(index - leg * 3) / 3
            let pt = index >= 9 ? path[3] : path[leg] + (path[leg + 1] - path[leg]) * t
            return Vec2(side * pt.x, pt.y)
        }

        for (spanIndex, span) in spans.enumerated() {
            let leftSide = spanIndex < 2, rightSide = spanIndex > 4
            let open = (leftSide && passageLeft) || (rightSide && passageRight)
            for i in 0..<span.steps {
                let p0 = span.from + (span.to - span.from) * Float(i) / Float(span.steps)
                let p1 = span.from + (span.to - span.from) * Float(i + 1) / Float(span.steps)
                if open {
                    // Index along the passage path, counted from the platform upwards.
                    let localIndex = spanIndex == 0 ? i : (spanIndex == 1 ? 3 + i : (spanIndex == 5 ? 8 - i : 2 - i))
                    let side: Float = leftSide ? -1 : 1
                    let lower = passagePoint(side: side, index: localIndex), upper = passagePoint(side: side, index: localIndex + 1)
                    let from = leftSide ? lower : upper, to = leftSide ? upper : lower
                    let leg = localIndex / 3
                    let mat: UInt16 = leg == 0 ? p.platformFloor : (leg == 1 ? kit.tile : kit.passageCeiling)
                    let shade = packShade(1, ao: leg == 0 ? 0.9 : 0.8)
                    ring.add(from, to, material: mat, shadeA: shade, shadeB: shade, lateralUV: leg == 0, swapUV: leg != 0)
                } else {
                    let mat: UInt16 = span.zone == 0 ? kit.plinth : (span.zone == 3 ? kit.vault : kit.tile)
                    let base0: Float = span.zone == 0 && i == (leftSide ? 0 : span.steps - 1) ? 0.75 : 1
                    let aoA = leftSide ? (i == 0 && span.zone == 0 ? base0 : 1) : 1
                    let aoB = rightSide ? (i == span.steps - 1 && span.zone == 0 ? base0 : 1) : 1
                    ring.add(point(p0), point(p1), material: mat, shadeA: packShade(1, ao: aoA), shadeB: packShade(1, ao: aoB),
                             normalA: normal(p0), normalB: normal(p1), swapUV: true)
                }
            }
        }

        // Right platform
        platformTop(side: 1, fromWall: true)
        ring.add(Vec2(nx, py), Vec2(nx, nb), material: p.platformEdge, shadeA: packShade(1, ao: 1), shadeB: packShade(0.85, ao: 0.85))
        ring.add(Vec2(nx, nb), Vec2(rx, nb), material: p.darkConcrete, shadeA: packShade(0.6, ao: 0.55), shadeB: under)
        ring.add(Vec2(rx, nb), Vec2(rx, floorY), material: p.darkConcrete, shadeA: under, shadeB: under)
        return ring.segments
    }

    // MARK: Chunk

    func buildStationChunk(_ c: ChunkContext, station: Station, part: Int, parts: Int) {
        let kit = stationKit(for: station)
        let style = station.theme.vault
        let halfPassage = World.passageWidth / 2

        // Passage openings on each side
        var passages: [(start: Double, end: Double, left: Bool)] = []
        for i in 0..<World.bayCount {
            let s = World.bayCenter(station, i)
            if World.baysRight[i] == .exit { passages.append((s - halfPassage, s + halfPassage, false)) }
            if World.baysLeft[i] == .exit { passages.append((s - halfPassage, s + halfPassage, true)) }
        }
        var breaks = c.ringStations(spacing: 5.2)
        for pg in passages {
            if pg.start > c.s0 && pg.start < c.s1 { breaks.append(pg.start) }
            if pg.end > c.s0 && pg.end < c.s1 { breaks.append(pg.end) }
        }
        breaks.sort()

        func state(at s: Double) -> (Bool, Bool) {
            var left = false, right = false
            for pg in passages where s > pg.start && s < pg.end {
                if pg.left { left = true } else { right = true }
            }
            return (left, right)
        }

        var previousBase: UInt32? = nil
        var previousState: (Bool, Bool)? = nil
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
                segments = stationSegments(kit, style: style, passageLeft: st.0, passageRight: st.1)
                if previousState != nil {
                    stitchTransition(c, s: a, from: previousSegments, to: segments, shade: packShade(1, ao: 0.85))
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

        if part == 0 {
            buildHeadwall(c, s: station.start, facingForward: true, kit: kit)
        }
        if part == parts - 1 {
            buildHeadwall(c, s: station.end, facingForward: false, kit: kit)
        }
        buildLuminaires(c, station: station, kit: kit)
        buildFurniture(c, station: station, kit: kit)
        buildPlatformFittings(c, station: station, kit: kit)
    }

    /// The station's light strips and passage lamps as lights: made once for the station, by `World.build`.
    func addStationLights(_ station: Station) {
        let temp = lightTint(station.theme.lightTemperature)
        let sa = station.start + 1.2, sb = station.end - 1.2
        let fa = line.alignment.frame(at: sa), fb = line.alignment.frame(at: sb)
        for side in [-1.0, 1.0] {
            let x = side * Double(World.luminaireX), y = Double(World.luminaireY) - 0.03
            addLight(WorldLight(kind: .line, position: fa.point(x: x, y: y), end: fb.point(x: x, y: y),
                                color: temp * World.stationLineIntensity, range: 34, radius: 0.07,
                                sMin: sa - 34, sMax: sb + 34))
        }
        // A lamp inside each way-out passage
        for i in 0..<World.bayCount {
            for (kinds, side) in [(World.baysRight, 1.0), (World.baysLeft, -1.0)] where kinds[i] == .exit {
                let s = World.bayCenter(station, i)
                let f = line.alignment.frame(at: s)
                let x = side * Double(World.stationWall(at: World.platformY).x + World.passageDepth * 0.55)
                addLight(WorldLight(kind: .point, position: f.point(x: x, y: Double(World.passageTopY) - 0.25),
                                    color: lightTint(3600) * 9, range: 9, radius: 0.15, sMin: s - 9, sMax: s + 9))
            }
        }
    }

    // MARK: End walls

    private func rayTunnelOutline(from c0: Vec2, angle: Float) -> Vec2 {
        let W = World.tunnelHalfWidth, springY = World.tunnelSpringY, rise = World.tunnelRise
        let cx = cos(angle), sy = sin(angle)
        if cx > 1e-4 {
            let t = (W - c0.x) / cx
            let y = c0.y + t * sy
            if y <= springY { return Vec2(W, y) }
        }
        let dy = c0.y - springY
        let A = (cx / W) * (cx / W) + (sy / rise) * (sy / rise)
        let B = 2 * (c0.x * cx / (W * W) + dy * sy / (rise * rise))
        let C = (c0.x / W) * (c0.x / W) + (dy / rise) * (dy / rise) - 1
        let t = (-B + sqrt(max(0, B * B - 4 * A * C))) / (2 * A)
        return c0 + Vec2(cx, sy) * t
    }

    private func rayStationOutline(from c0: Vec2, angle: Float) -> Vec2 {
        let a = World.stationA, b = World.stationB, yc = World.stationYc
        let cx = cos(angle), sy = sin(angle)
        let dy = c0.y - yc
        let A = (cx / a) * (cx / a) + (sy / b) * (sy / b)
        let B = 2 * (c0.x * cx / (a * a) + dy * sy / (b * b))
        let C = (c0.x / a) * (c0.x / a) + (dy / b) * (dy / b) - 1
        let t = (-B + sqrt(max(0, B * B - 4 * A * C))) / (2 * A)
        var hit = c0 + Vec2(cx, sy) * t
        if hit.y < World.platformY && sy < -1e-5 {
            let tp = (World.platformY - c0.y) / sy
            hit = c0 + Vec2(cx, sy) * tp
        }
        return hit
    }

    /// Tiled wall closing the station vault around the tunnel mouth, plus the platform ends seen from the tunnel.
    func buildHeadwall(_ c: ChunkContext, s: Double, facingForward: Bool, kit: StationKit) {
        let mb = c.mb
        let p = palette
        let c0 = Vec2(0, 2.0)
        let startAngle = atan2(World.platformY - c0.y, World.tunnelHalfWidth)
        let steps = 44
        let zFlip: Float = facingForward ? -1 : 1
        for sideX in [Float(1), -1] {
            mb.transformed(c.placement(s) * Mat4.scale(Vec3(sideX, 1, zFlip))) {
                mb.material = kit.tile
                var inner: [UInt32] = [], outer: [UInt32] = []
                for j in 0...steps {
                    let ang = startAngle + (.pi / 2 - startAngle) * Float(j) / Float(steps)
                    let pi = rayTunnelOutline(from: c0, angle: ang)
                    let po = rayStationOutline(from: c0, angle: ang)
                    // Soot around the tunnel mouth
                    mb.color = packShade(0.55, ao: 0.8)
                    inner.append(mb.vertex(Vec3(pi.x, pi.y, 0), Vec3(0, 0, 1), Vec2(pi.x, pi.y)))
                    mb.color = packShade(1, ao: po.y < World.platformY + 0.05 ? 0.75 : 0.95)
                    outer.append(mb.vertex(Vec3(po.x, po.y, 0), Vec3(0, 0, 1), Vec2(po.x, po.y)))
                }
                for j in 0..<steps {
                    mb.quad(inner[j], outer[j], outer[j + 1], inner[j + 1])
                }
                mb.color = 0xFFFF_FFFF
            }
            // Platform end, facing into the tunnel.
            mb.transformed(c.placement(s) * Mat4.scale(Vec3(sideX, 1, -zFlip))) {
                mb.material = p.darkConcrete
                mb.color = packShade(0.7, ao: 0.6)
                let rx = World.recessX, nx = World.nosingX, nb = World.nosingBottomY, py = World.platformY
                mb.quadMetric(Vec3(rx, World.trackBedY, 0), Vec3(3.7, World.trackBedY, 0), Vec3(3.7, nb, 0), Vec3(rx, nb, 0))
                mb.quadMetric(Vec3(nx, nb, 0), Vec3(3.7, nb, 0), Vec3(3.7, py, 0), Vec3(nx, py, 0))
                mb.color = 0xFFFF_FFFF
            }
        }
    }

    // MARK: Lighting strips

    func buildLuminaires(_ c: ChunkContext, station: Station, kit: StationKit) {
        let mb = c.mb
        let sa = max(c.s0, station.start + 1.2), sb = min(c.s1, station.end - 1.2)
        guard sb > sa else { return }
        var housing = Profile([Vec2(-0.11, 0), Vec2(0.11, 0), Vec2(0.11, 0.07), Vec2(0.07, 0.10), Vec2(-0.07, 0.10), Vec2(-0.11, 0.07)], closed: true)
        housing.smoothCos = 2
        housing.segmentMaterials = [kit.diffuser, kit.housing, kit.housing, kit.accentGloss, kit.housing, kit.housing]
        for side in [-1.0, 1.0] {
            let x = side * Double(World.luminaireX), y = Double(World.luminaireY)
            mb.sweep(housing, frames: [c.sweepFrame(sa, x: x, y: y), c.sweepFrame(sb, x: x, y: y)],
                     capStart: sa <= station.start + 1.3, capEnd: sb >= station.end - 1.3)
            // Hangers up to the vault
            let pitch = 4.1
            var k = Int(((sa - station.start) / pitch).rounded(.up))
            mb.material = palette.chrome
            while station.start + Double(k) * pitch < sb {
                let s = station.start + Double(k) * pitch
                if s > sa {
                    let wallTop = World.stationYc + World.stationB * sqrt(max(0, 1 - pow(World.luminaireX / World.stationA, 2)))
                    let f = c.alignment.frame(at: s)
                    mb.cylinder(from: c.local(f.point(x: x, y: y + 0.10)), to: c.local(f.point(x: x, y: Double(wallTop) + 0.02)),
                                radius: 0.011, segments: 6, capBottom: false, capTop: false)
                }
                k += 1
            }
        }
    }

    // MARK: Furniture

    /// Panel that follows the curve of the station wall. `side` is +1 for the right wall, -1 for the left.
    private func wallPanel(_ c: ChunkContext, side: Double, center: Double, width: Double, yBottom: Float, yTop: Float,
                           inset: Float, rows: Int = 7) {
        let mb = c.mb
        let sLow = center - width / 2, sHigh = center + width / 2
        // Reading direction: on the right wall text runs towards decreasing chainage.
        let sLeft = side > 0 ? sHigh : sLow, sRight = side > 0 ? sLow : sHigh
        let fl = c.alignment.frame(at: sLeft), fr = c.alignment.frame(at: sRight)
        var left: [UInt32] = [], right: [UInt32] = []
        for j in 0...rows {
            let t = Float(j) / Float(rows)
            let y = yBottom + (yTop - yBottom) * t
            let wall = World.stationWall(at: y)
            let px = Double(Float(side) * (wall.x + wall.normal.x * inset)), pyy = Double(y + wall.normal.y * inset)
            let nl = fl.right * (Float(side) * wall.normal.x) + fl.up * wall.normal.y
            let nr = fr.right * (Float(side) * wall.normal.x) + fr.up * wall.normal.y
            left.append(mb.vertex(c.local(fl.point(x: px, y: pyy)), nl, Vec2(0, 1 - t)))
            right.append(mb.vertex(c.local(fr.point(x: px, y: pyy)), nr, Vec2(1, 1 - t)))
        }
        for j in 0..<rows {
            mb.quad(left[j], right[j], right[j + 1], left[j + 1])
        }
    }

    private func seatRow(_ mb: MeshBuilder, kit: StationKit) {
        let p = palette
        mb.material = p.darkSteel
        mb.box(center: Vec3(0, 0.40, -0.05), size: Vec3(2.2, 0.06, 0.08), bevel: 0.008)
        mb.box(center: Vec3(-0.9, 0.20, -0.05), size: Vec3(0.06, 0.40, 0.30), bevel: 0.008)
        mb.box(center: Vec3(0.9, 0.20, -0.05), size: Vec3(0.06, 0.40, 0.30), bevel: 0.008)
        mb.material = kit.accentPlastic
        for i in 0..<4 {
            let x = (Float(i) - 1.5) * 0.54
            mb.box(center: Vec3(x, 0.455, 0.02), size: Vec3(0.44, 0.045, 0.40), bevel: 0.018)
            mb.transformed(.translation(x, 0.66, -0.20) * .rotationX(radians(-12))) {
                mb.box(center: .zero, size: Vec3(0.44, 0.40, 0.04), bevel: 0.018)
            }
        }
    }

    func buildFurniture(_ c: ChunkContext, station: Station, kit: StationKit) {
        let mb = c.mb
        let p = palette
        let py = Double(World.platformY)
        for (kinds, side) in [(World.baysRight, 1.0), (World.baysLeft, -1.0)] {
            for i in 0..<World.bayCount {
                let s = World.bayCenter(station, i)
                guard s >= c.s0 && s < c.s1 else { continue }
                switch kinds[i] {
                case .poster:
                    mb.material = kit.accentGloss
                    wallPanel(c, side: side, center: s, width: 4.06, yBottom: 1.80, yTop: 4.14, inset: 0.016)
                    let poster = advertTexture(kit.adverts[(side > 0 ? 0 : World.bayCount) + i])
                    mb.with(material: p.decalMatte, texture: poster) {
                        wallPanel(c, side: side, center: s, width: 3.78, yBottom: 1.93, yTop: 4.02, inset: 0.03)
                    }
                case .sign:
                    // Name plate, tangent to the wall
                    let yMid: Float = 2.52
                    let wall = World.stationWall(at: yMid)
                    let f = c.alignment.frame(at: s)
                    let n3 = f.right * (Float(side) * wall.normal.x) + f.up * wall.normal.y
                    let up3 = f.right * (Float(side) * wall.normal.y) - f.up * wall.normal.x
                    let center = c.local(f.point(x: side * Double(wall.x), y: Double(yMid))) + n3 * 0.05
                    let along = (side > 0 ? -f.tangent : f.tangent)
                    let w: Float = 2.95, h: Float = 0.60
                    mb.material = p.whitePaint
                    mb.decal(origin: center - along * (w / 2 + 0.03) - up3 * (h / 2 + 0.03) - n3 * 0.012, right: along * (w + 0.06), up: up3 * (h + 0.06))
                    mb.with(material: p.decalGloss, texture: kit.signTexture) {
                        mb.decal(origin: center - along * (w / 2) - up3 * (h / 2), right: along * w, up: up3 * h)
                    }
                    // Seats below
                    let wallBase = Double(World.stationWall(at: 1.5).x)
                    mb.transformed(c.placement(s, x: side * (wallBase - 0.42), y: py) * Mat4.rotationY(side > 0 ? -.pi / 2 : .pi / 2)) {
                        seatRow(mb, kit: kit)
                    }
                case .exit:
                    // Illuminated way-out sign hanging across the platform
                    let x = side * 4.9, y = 3.42
                    for facing in [Float(1), -1] {
                        mb.transformed(c.placement(s, x: x, y: y) * Mat4.scale(Vec3(facing, 1, facing))) {
                            mb.with(material: p.decalLit, texture: exitSignTexture) {
                                mb.decal(origin: Vec3(-0.6, -0.18, 0.045), right: Vec3(1.2, 0, 0), up: Vec3(0, 0.36, 0))
                            }
                        }
                    }
                    mb.transformed(c.placement(s, x: x, y: y)) {
                        mb.material = p.darkSteel
                        mb.box(center: .zero, size: Vec3(1.26, 0.42, 0.085), bevel: 0.01)
                        mb.material = p.chrome
                        mb.cylinder(from: Vec3(-0.45, 0.21, 0), to: Vec3(-0.45, 1.1, 0), radius: 0.01, segments: 6)
                        mb.cylinder(from: Vec3(0.45, 0.21, 0), to: Vec3(0.45, 1.1, 0), radius: 0.01, segments: 6)
                    }
                    // The doorway of the passage, in the cheek that this platform's trains come to first, so
                    // that from a train running in the people who go through it pass out of sight behind the
                    // wall. It is a frame in the station's colour round an opening with nothing lit beyond:
                    // the corridor it would lead to is not built, and whoever crosses it is seen no more.
                    let cheek = c.alignment.frame(at: s - side * World.passageWidth / 2)
                    let inward = cheek.tangent * Float(side), back = cheek.right * Float(side)
                    let wallX = Double(World.stationWall(at: World.platformY).x)
                    let corner = c.local(cheek.point(x: side * (wallX + Double(World.doorwayStart + World.doorwayWidth)), y: py))
                    mb.transformed(Mat4(columns: -back, cheek.up, inward, origin: corner)) {
                        let w = World.doorwayWidth, h = World.doorwayHeight, proud: Float = 0.012
                        let facing = Vec3(0, 0, 1)
                        mb.material = p.darkConcrete
                        mb.color = packShade(0.2)
                        let a = mb.vertex(Vec3(0, 0, proud), facing, Vec2(0, 0)), b = mb.vertex(Vec3(w, 0, proud), facing, Vec2(w, 0))
                        mb.color = packShade(0.035)
                        let top = mb.vertex(Vec3(w, h, proud), facing, Vec2(w, h)), d = mb.vertex(Vec3(0, h, proud), facing, Vec2(0, h))
                        mb.quad(a, b, top, d)
                        mb.color = 0xFFFF_FFFF
                        mb.material = kit.accentGloss
                        mb.box(center: Vec3(-0.045, (h + 0.09) / 2, 0.014), size: Vec3(0.09, h + 0.09, 0.028))
                        mb.box(center: Vec3(w + 0.045, (h + 0.09) / 2, 0.014), size: Vec3(0.09, h + 0.09, 0.028))
                        mb.box(center: Vec3(w / 2, h + 0.045, 0.014), size: Vec3(w, 0.09, 0.028))
                    }
                }
            }
            // Next-train indicator near the middle of each platform
            let sInd = station.center + side * 3.2
            if sInd >= c.s0 && sInd < c.s1 {
                let x = side * 4.55, y = 3.48
                let tex = side > 0 ? kit.indicatorForward : kit.indicatorReverse
                for facing in [Float(1), -1] {
                    mb.transformed(c.placement(sInd, x: x, y: y) * Mat4.scale(Vec3(facing, 1, facing))) {
                        mb.with(material: p.decalLit, texture: tex) {
                            mb.decal(origin: Vec3(-0.78, -0.195, 0.065), right: Vec3(1.56, 0, 0), up: Vec3(0, 0.39, 0))
                        }
                    }
                }
                mb.transformed(c.placement(sInd, x: x, y: y)) {
                    mb.material = p.blackMatte
                    mb.box(center: .zero, size: Vec3(1.64, 0.46, 0.125), bevel: 0.012)
                    mb.material = p.chrome
                    mb.cylinder(from: Vec3(-0.6, 0.23, 0), to: Vec3(-0.6, 1.0, 0), radius: 0.012, segments: 6)
                    mb.cylinder(from: Vec3(0.6, 0.23, 0), to: Vec3(0.6, 1.0, 0), radius: 0.012, segments: 6)
                }
            }
        }
    }
}
