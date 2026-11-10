//
//  Fittings.swift
//  Cabine
//
//  The small things a driver passes every day. In the running tunnels: an alarm point every hundred metres
//  on each wall, with the distance plate over it. In the stations: the barrier that closes each end of a
//  platform, the mirror at its head in which the driver watches the doors, an alarm point at each end, and
//  the litter bins.
//
//  The alarm points (avertisseurs d'alarme) stand where the Paris Métro has them, on every platform and
//  every hundred metres of line, and so does the mirror at the head of the platform. What they look like,
//  and the distance plates, are estimates.
//

import Foundation
import simd

extension World {
    /// Metres between two alarm points along the line.
    static let alarmSpacing = 100.0
    /// Where the bins of a platform stand, in metres from the start of the station: between two bays.
    static let binPositions = [bayStart + bayPitch * 3, bayStart + bayPitch * 8]
    /// How far a bin stands from the middle of the tunnel.
    static var binOffset: Double { Double(stationWall(at: platformY + 0.4).x) - 0.36 }

    // MARK: Tunnels

    /// The tunnel between two stations that holds chainage `s`: where it begins and ends.
    func tunnelZone(containing s: Double) -> (start: Double, end: Double) {
        var start = 0.0
        for station in line.stations {
            if s < station.start { return (start, station.start) }
            start = station.end
        }
        return (start, line.length)
    }

    /// Moves a point along a wall clear of the refuge it would stand across.
    private func clearOfNiches(_ s: Double, left: Bool, margin: Double) -> Double {
        let zone = tunnelZone(containing: s)
        for niche in niches(zoneStart: zone.start, zoneEnd: zone.end) where niche.left == left && s > niche.start - margin && s < niche.end + margin {
            return niche.end + margin
        }
        return s
    }

    /// The alarm points and distance plates that fall inside a chunk of running tunnel.
    func buildTunnelFittings(_ c: ChunkContext, zoneStart: Double, zoneEnd: Double) {
        // A point stands at a round hundred metres unless a refuge is there, so those of the chunks either
        // side are looked at too: one of them may have been moved into this chunk.
        let first = Int(((c.s0 - 5) / World.alarmSpacing).rounded(.up)), last = Int(((c.s1 + 5) / World.alarmSpacing).rounded(.down))
        guard first <= last else { return }
        for k in first...last {
            let s = Double(k) * World.alarmSpacing
            // Not in the last metres before a station, where its headwall and signals are.
            guard s > zoneStart + 8, s < zoneEnd - 8 else { continue }
            var plate: TextureID?
            for side in [1.0, -1.0] {
                let at = clearOfNiches(s, left: side < 0, margin: 0.5)
                guard at >= c.s0 && at < c.s1 else { continue }
                let texture = plate ?? passing(signage.distancePlate(k))
                plate = texture
                buildAlarmPoint(c, chainage: at, side: side, plate: texture)
            }
        }
    }

    private func buildAlarmPoint(_ c: ChunkContext, chainage s: Double, side: Double, plate: TextureID) {
        let mb = c.mb, p = palette
        let sx = Float(side)
        if alarmPlateTexture < 0 { alarmPlateTexture = lasting(signage.alarmPlate()) }
        // The origin is 165 mm off the wall: the cables run between it and the masonry.
        mb.transformed(c.placement(s, x: side * Double(World.tunnelHalfWidth - 0.165), y: 1.60)) {
            mb.material = p.bracket
            mb.box(center: Vec3(sx * 0.05, 0, 0), size: Vec3(0.012, 0.46, 0.34))
            mb.material = p.alarmRed
            mb.box(center: .zero, size: Vec3(0.085, 0.30, 0.22), bevel: 0.008)
            mb.material = p.darkSteel
            mb.box(center: Vec3(-sx * 0.052, -0.07, 0), size: Vec3(0.022, 0.085, 0.032), bevel: 0.004)
            // Its label faces the track; the distance plate is on the masonry over the cables.
            mb.with(material: p.decalBoard, texture: alarmPlateTexture) {
                mb.decal(origin: Vec3(-sx * 0.0432, 0.015, -sx * 0.095), right: Vec3(0, 0, sx * 0.19), up: Vec3(0, 0.118, 0))
            }
            mb.with(material: p.decalBoard, texture: plate) {
                mb.decal(origin: Vec3(sx * 0.152, 0.68, -sx * 0.12), right: Vec3(0, 0, sx * 0.24), up: Vec3(0, 0.24, 0))
            }
        }
    }

    /// Where the relay cabinet of a signal at chainage `s` stands: just beyond it, clear of any refuge.
    func signalCabinetChainage(_ s: Double, direction: Direction) -> Double {
        clearOfNiches(s + (direction == .forward ? 0.9 : -0.9), left: direction == .reverse, margin: 0.42)
    }

    /// The relay cabinet of a signal: on the cable duct at the foot of the wall.
    func buildSignalCabinet(_ c: ChunkContext, chainage at: Double, direction: Direction) {
        let mb = c.mb, p = palette
        let side: Double = direction == .forward ? 1 : -1
        mb.transformed(c.placement(at, x: side * Double(World.tunnelHalfWidth - 0.19), y: Double(World.ductTopY))) {
            mb.material = p.paintedSteel
            mb.box(center: Vec3(0, 0.46, 0), size: Vec3(0.30, 0.92, 0.56), bevel: 0.012)
            mb.box(center: Vec3(0, 0.935, 0), size: Vec3(0.34, 0.03, 0.60), bevel: 0.006)
            mb.material = p.darkSteel
            mb.box(center: Vec3(Float(-side) * 0.152, 0.46, 0), size: Vec3(0.008, 0.82, 0.012))
            mb.box(center: Vec3(Float(-side) * 0.156, 0.50, 0.08), size: Vec3(0.014, 0.10, 0.022), bevel: 0.003)
        }
    }

    // MARK: Stations

    /// Transform on a station wall at a height above the rails: x runs along the wall the way lettering reads,
    /// y up the wall, z out of it.
    private func wallMount(_ c: ChunkContext, chainage s: Double, side: Double, y: Float) -> Mat4 {
        let wall = World.stationWall(at: y)
        let f = c.alignment.frame(at: s)
        let normal = f.right * (Float(side) * wall.normal.x) + f.up * wall.normal.y
        let up = f.right * (Float(side) * wall.normal.y) - f.up * wall.normal.x
        return Mat4(columns: side > 0 ? -f.tangent : f.tangent, up, normal, origin: c.local(f.point(x: side * Double(wall.x), y: Double(y))))
    }

    /// What stands at the two ends of each platform, and the bins along it.
    func buildPlatformFittings(_ c: ChunkContext, station: Station, kit: StationKit) {
        let mb = c.mb, p = palette
        let py = Double(World.platformY)
        func inChunk(_ s: Double) -> Bool { s >= c.s0 && s < c.s1 }

        for side in [1.0, -1.0] {
            let sx = Float(side)
            for atStart in [true, false] {
                // 1. The barrier across the end of the platform, with its notice on both faces.
                let gate = atStart ? station.start + 1.0 : station.end - 1.0
                if inChunk(gate) {
                    if noEntryTexture < 0 { noEntryTexture = lasting(signage.noEntrySign()) }
                    let inner = World.nosingX + 0.34, outer = World.stationWall(at: World.platformY + 1.0).x - 0.07
                    let mid = (inner + outer) / 2
                    mb.transformed(c.placement(gate, x: 0, y: py)) {
                        mb.material = p.paintedSteel
                        for x in [inner, mid - 0.45, mid + 0.45, outer] {
                            mb.cylinder(from: Vec3(sx * x, 0, 0), to: Vec3(sx * x, 1.08, 0), radius: 0.024, segments: 10)
                        }
                        for y in [Float(0.30), 0.68, 1.06] {
                            mb.cylinder(from: Vec3(sx * inner, y, 0), to: Vec3(sx * outer, y, 0), radius: 0.018, segments: 8)
                        }
                        mb.material = p.whitePaint
                        mb.box(center: Vec3(sx * mid, 0.72, 0), size: Vec3(0.62, 0.46, 0.014))
                        mb.with(material: p.decalMatte, texture: noEntryTexture) {
                            mb.decal(origin: Vec3(sx * mid - 0.30, 0.50, 0.008), right: Vec3(0.60, 0, 0), up: Vec3(0, 0.44, 0))
                            mb.decal(origin: Vec3(sx * mid + 0.30, 0.50, -0.008), right: Vec3(-0.60, 0, 0), up: Vec3(0, 0.44, 0))
                        }
                    }
                }
                // 2. An alarm point on the wall beside it.
                let alarm = atStart ? station.start + 2.5 : station.end - 2.5
                if inChunk(alarm) {
                    if alarmPlateTexture < 0 { alarmPlateTexture = lasting(signage.alarmPlate()) }
                    mb.transformed(wallMount(c, chainage: alarm, side: side, y: World.platformY + 1.42)) {
                        mb.material = p.alarmRed
                        mb.box(center: Vec3(0, 0, 0.05), size: Vec3(0.24, 0.32, 0.10), bevel: 0.008)
                        mb.material = p.darkSteel
                        mb.box(center: Vec3(0, -0.075, 0.108), size: Vec3(0.034, 0.09, 0.022), bevel: 0.004)
                        mb.with(material: p.decalMatte, texture: alarmPlateTexture) {
                            mb.decal(origin: Vec3(-0.10, 0.008, 0.1006), right: Vec3(0.20, 0, 0), up: Vec3(0, 0.124, 0))
                        }
                    }
                }
            }

            // 3. The mirror at the head of the platform, ahead of where the cab comes to rest and turned
            // towards it, in which the driver sees the length of the train before closing the doors. It
            // stands by the barrier, near enough to the edge to be seen through the windscreen.
            let head = side > 0 ? station.end - 1.2 : station.start + 1.2
            if inChunk(head) {
                var frame = c.placement(head, x: side * Double(World.nosingX + 0.52), y: py)
                if side < 0 { frame = frame * Mat4.rotationY(.pi) }
                mb.transformed(frame) {
                    mb.material = p.paintedSteel
                    mb.cylinder(from: .zero, to: Vec3(0, 2.34, 0), radius: 0.032, segments: 10)
                    mb.box(center: Vec3(0, 0.012, 0), size: Vec3(0.20, 0.024, 0.20), bevel: 0.004)
                    mb.transformed(Mat4.translation(0, 1.98, 0) * Mat4.rotationY(-0.27) * Mat4.rotationX(0.10)) {
                        mb.box(center: Vec3(0, 0, -0.012), size: Vec3(0.70, 0.90, 0.03), bevel: 0.006)
                        mb.material = p.mirror
                        mb.quad(Vec3(-0.32, -0.42, 0.006), Vec3(0.32, -0.42, 0.006), Vec3(0.32, 0.42, 0.006), Vec3(-0.32, 0.42, 0.006))
                    }
                }
            }

            // 4. Litter bins against the wall: a hoop on a post, and the bag that hangs from it.
            for offset in World.binPositions where inChunk(station.start + offset) {
                mb.transformed(c.placement(station.start + offset, x: side * World.binOffset, y: py)) {
                    mb.material = p.paintedSteel
                    mb.cylinder(from: Vec3(sx * 0.22, 0, 0), to: Vec3(sx * 0.22, 0.98, 0), radius: 0.022, segments: 8)
                    mb.box(center: Vec3(sx * 0.21, 0.90, 0), size: Vec3(0.06, 0.03, 0.05))
                    mb.material = p.binHoop
                    mb.transformed(.translation(0, 0.90, 0)) { mb.torus(majorRadius: 0.19, minorRadius: 0.017, segments: 20, sides: 6) }
                    mb.material = p.binBag
                    mb.transformed(.translation(0, 0.20, 0)) {
                        mb.cylinder(radius: 0.13, height: 0.70, segments: 14, capBottom: true, capTop: false, topRadius: 0.182)
                    }
                }
            }
        }
    }
}
