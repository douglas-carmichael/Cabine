//
//  RollingStock.swift
//  Cabine
//
//  The five-car train as the other services on the line show it: its outside, and as much of its inside as
//  is seen through its windows. A car is modelled once (with and without a driving end) and placed along
//  the track for every vehicle. Its windows and doorways are openings: the saloon behind them has a floor,
//  a lit ceiling, benches along the walls and a pole by each doorway, and the people in it are those of
//  Riders.swift. The door leaves are a mesh of their own, hung outside the body as the real ones are, so
//  that they can be slid open at a platform.
//

import Foundation
import Metal
import CoreGraphics
import simd

@MainActor
final class RollingStock {
    static let bodyLength: Float = 14.6
    static let frontBogie = 2.4
    static let rearBogie = 12.2

    let middleCar: GPUMesh
    let cabCar: GPUMesh
    let lamps: GPUMesh
    /// One leaf of a door, for the right-hand side of a car and for the left.
    let rightLeaf: GPUMesh
    let leftLeaf: GPUMesh

    /// Where the doors are, in metres behind the front of a car, and how far each leaf slides.
    static let doorCentres: [Float] = [2.5, 7.3, 12.1]
    static let leafWidth: Float = 0.66
    static let leafTravel: Float = 0.60
    /// The floor of the saloon above the rails, and the middle of a bench from the middle of the car.
    static let floorHeight: Float = 1.12
    static let benchOffset: Float = 0.90

    /// The stretches of each side wall that have a bench, in metres behind the front of the car: `cab` for
    /// a car whose front is a driving end.
    static func benches(cab: Bool) -> [ClosedRange<Float>] {
        (cab ? [] : [Float(0.40)...1.70]) + [3.35...6.45, 8.15...11.25, 12.95...14.15]
    }
    /// The stripe and the roundel on the front, which take the line's colour and figure.
    private let materials: MaterialLibrary
    private let textures: TextureFactory
    private let stripe: UInt16
    private let badge: MTLTexture?

    private struct Paints {
        var body: UInt16, skirt: UInt16, roof: UInt16, door: UInt16, stripe: UInt16
        var glass: UInt16, tyre: UInt16, under: UInt16, lamp: UInt16, badge: UInt16
        /// The saloon: its walls and ceiling, which the lighting makes glow, its floor, benches and poles,
        /// the inside of a door, and the panes of the windows.
        var lining: UInt16, ceiling: UInt16, floor: UInt16, bench: UInt16, pole: UInt16, doorLining: UInt16, pane: UInt16
    }

    init?(line: Line, materials: MaterialLibrary, renderer: Renderer, textures: TextureFactory) {
        let paints = Paints(
            body: materials.add(color: Vec3(0.80, 0.80, 0.78), layer: .paint),
            skirt: materials.add(color: Vec3(0.09, 0.095, 0.10), layer: .paint),
            roof: materials.add(color: Vec3(0.30, 0.31, 0.32), roughness: 1.6, layer: .paint),
            door: materials.add(color: srgb(0x12355B), layer: .paint),
            stripe: materials.add(color: srgb(line.colour), layer: .paint),
            glass: materials.add(color: Vec3(0.008, 0.01, 0.012), roughness: 0.07),
            tyre: materials.add(color: Vec3(0.014, 0.014, 0.015), roughness: 0.85),
            under: materials.add(color: Vec3(0.028, 0.028, 0.03), roughness: 0.75),
            lamp: materials.add(color: Vec3(0.2, 0.2, 0.2), roughness: 0.2, emissive: Vec3(70, 70, 70)),
            badge: materials.add(color: Vec3(1, 1, 1), roughness: 0.4, emissive: Vec3(0.9, 0.9, 0.9),
                                 flags: MATERIAL_FLAG_DECAL_ALBEDO | MATERIAL_FLAG_DECAL_EMISSIVE),
            lining: materials.add(color: srgb(0xE9E2CE), roughness: 0.8, emissive: srgb(0xE9E2CE) * 0.34),
            ceiling: materials.add(color: srgb(0xFFFBEF), roughness: 0.6, emissive: srgb(0xFFFBEF) * 0.9),
            floor: materials.add(color: Vec3(0.11, 0.11, 0.12), roughness: 0.7, emissive: Vec3(0.02, 0.02, 0.02)),
            bench: materials.add(color: srgb(0x1F4E79), roughness: 0.75, emissive: srgb(0x1F4E79) * 0.22),
            pole: materials.add(color: Vec3(0.62, 0.63, 0.62), roughness: 0.3, metallic: 0.8, emissive: Vec3(0.12, 0.12, 0.12)),
            doorLining: materials.add(color: srgb(0xC9D3DA), roughness: 0.7, emissive: srgb(0xC9D3DA) * 0.3),
            pane: materials.add(color: Vec3(1, 1, 1), alpha: 0.07, roughness: 0.06, flags: MATERIAL_FLAG_GLASS, extra: 0.25))
        let roundel = textures.make(width: 256, height: 256, label: "badge") { Signage.drawLineBadge($0, line: line) }
        let badge = roundel.map(renderer.registerTexture) ?? -1
        self.materials = materials
        self.textures = textures
        stripe = paints.stripe
        self.badge = roundel

        guard let middle = renderer.makeMesh(RollingStock.buildCar(cab: false, paints: paints, badge: badge), label: "car.middle"),
              let cab = renderer.makeMesh(RollingStock.buildCar(cab: true, paints: paints, badge: badge), label: "car.cab"),
              let lampMesh = renderer.makeMesh(RollingStock.buildLamps(paints: paints), label: "car.lamps"),
              let right = renderer.makeMesh(RollingStock.buildLeaf(paints: paints, left: false), label: "car.leaf.right"),
              let left = renderer.makeMesh(RollingStock.buildLeaf(paints: paints, left: true), label: "car.leaf.left")
        else { return nil }
        middleCar = middle
        cabCar = cab
        lamps = lampMesh
        rightLeaf = right
        leftLeaf = left
    }

    /// Repaints the trains for another line.
    func show(_ line: Line) {
        materials.setColor(stripe, srgb(line.colour))
        if let badge { textures.update(badge) { Signage.drawLineBadge($0, line: line) } }
    }

    private static func buildCar(cab: Bool, paints p: Paints, badge: TextureID) -> MeshData {
        let mb = MeshBuilder()
        let length = bodyLength
        let floor = floorHeight
        // The side walls stand between these heights; the windows are cut between the sill and the head.
        let foot: Float = 1.10, top: Float = 2.96, sill: Float = 1.98, head: Float = 2.86

        // Body shell: the hull below the side walls and the roof above them, swept from end to end, and the
        // two ends. The side walls between are built panel by panel, round the windows and the doorways.
        let outline = [Vec2(-1.16, 0.60), Vec2(1.16, 0.60), Vec2(1.20, foot), Vec2(1.20, top), Vec2(1.13, 3.28),
                       Vec2(0.86, 3.47), Vec2(-0.86, 3.47), Vec2(-1.13, 3.28), Vec2(-1.20, top), Vec2(-1.20, foot)]
        var hull = Profile([outline[9], outline[0], outline[1], outline[2]])
        hull.smoothCos = 0.8
        hull.segmentMaterials = [p.skirt, p.under, p.skirt]
        var roof = Profile(Array(outline[3...8]))
        roof.smoothCos = 0.8
        roof.segmentMaterials = [p.body, p.roof, p.roof, p.roof, p.body]
        mb.material = p.body
        mb.sweepStraight(hull, fromZ: length, toZ: 0, capStart: false, capEnd: false)
        mb.sweepStraight(roof, fromZ: length, toZ: 0, capStart: false, capEnd: false)
        /// An end wall at `z`, facing the front of the car or the back.
        func end(_ z: Float, facingFront: Bool) {
            let points = (facingFront ? outline.reversed() : outline).map { Vec3($0.x, $0.y, z) }
            mb.fan(points, uvs: points.map { Vec2($0.x, $0.y) })
        }
        mb.material = p.body
        end(0, facingFront: true)
        end(length, facingFront: false)
        // The saloon begins behind the driving end, if there is one.
        let saloonFront: Float = cab ? 1.84 : 0.03
        mb.material = p.lining
        end(saloonFront, facingFront: false)
        end(length - 0.03, facingFront: true)

        // Sides (built for the right-hand side, then mirrored)
        let doorCenters = doorCentres
        let doorHalf = leafWidth
        var windows: [(Float, Float)] = [(0.95, 1.75), (3.25, 6.55), (8.05, 11.35), (12.85, 14.0)]
        if cab { windows.removeFirst() }
        func side() {
            let x: Float = 1.204, inside: Float = 1.165
            /// A rectangle of the side seen from outside, `dx` proud of it.
            func rect(_ za: Float, _ zb: Float, _ y0: Float, _ y1: Float, dx: Float = 0) {
                let xx = x + dx
                mb.quadMetric(Vec3(xx, y0, zb), Vec3(xx, y0, za), Vec3(xx, y1, za), Vec3(xx, y1, zb))
            }
            /// A panel of the wall: paint outside, lining inside.
            func panel(_ za: Float, _ zb: Float, _ y0: Float, _ y1: Float) {
                guard zb > za, y1 > y0 else { return }
                mb.material = p.body
                rect(za, zb, y0, y1, dx: -0.004)
                mb.material = p.lining
                mb.quad(Vec3(inside, y0, za), Vec3(inside, y0, zb), Vec3(inside, y1, zb), Vec3(inside, y1, za))
            }
            // The wall between the doorways, with its windows; a doorway is left open, for the leaves.
            var stretches: [(Float, Float)] = []
            var from: Float = 0
            for zc in doorCenters {
                stretches.append((from, zc - doorHalf))
                from = zc + doorHalf
            }
            stretches.append((from, length))
            for (za, zb) in stretches {
                let cut = windows.filter { $0.0 >= za && $0.1 <= zb }.sorted { $0.0 < $1.0 }
                panel(za, zb, foot, sill)
                panel(za, zb, head, top)
                var z = za
                for (wa, wb) in cut {
                    panel(z, wa, sill, head)
                    mb.with(material: p.pane, pass: .transparent) { rect(wa, wb, sill, head, dx: -0.02) }
                    mb.material = p.stripe
                    rect(wa - 0.1, wb + 0.1, 1.80, 1.90)
                    z = wb
                }
                panel(z, zb, sill, head)
            }
            for zc in doorCenters {
                panel(zc - doorHalf, zc + doorHalf, foot, 1.14)
            }
            if cab {
                mb.material = p.glass
                rect(0.85, 1.80, 2.0, 3.0, dx: 0.002)
                mb.material = p.stripe
                rect(0.0, 1.9, 1.10, 1.62)
            }
            // A bench along the wall wherever there is no doorway, its back just below the windows.
            for bench in benches(cab: cab) {
                let middle = (bench.lowerBound + bench.upperBound) / 2, span = bench.upperBound - bench.lowerBound
                mb.material = p.bench
                mb.box(center: Vec3(benchOffset + 0.02, floor + 0.22, middle), size: Vec3(0.46, 0.44, span), bevel: 0.03)
                mb.box(center: Vec3(1.115, floor + 0.62, middle), size: Vec3(0.08, 0.44, span), bevel: 0.02)
            }
            // Running gear: two rubber-tyred bogies
            for bogie in [Float(frontBogie), Float(rearBogie)] {
                for dz in [Float(-0.95), 0.95] {
                    mb.material = p.tyre
                    mb.cylinder(from: Vec3(0.86, 0.50, bogie + dz), to: Vec3(1.14, 0.50, bogie + dz), radius: 0.49, segments: 18, bevel: 0.03)
                    mb.cylinder(from: Vec3(1.20, 0.28, bogie + dz * 1.5), to: Vec3(1.20, 0.36, bogie + dz * 1.5), radius: 0.16, segments: 12)
                }
            }
        }
        side()
        mb.transformed(.scale(Vec3(-1, 1, 1))) { side() }

        // The saloon: floor, lit ceiling, and a pole in the middle of each vestibule.
        mb.material = p.floor
        mb.quad(Vec3(-1.165, floor, length - 0.03), Vec3(1.165, floor, length - 0.03), Vec3(1.165, floor, saloonFront), Vec3(-1.165, floor, saloonFront))
        mb.material = p.ceiling
        mb.quad(Vec3(-1.165, top, saloonFront), Vec3(1.165, top, saloonFront), Vec3(1.165, top, length - 0.03), Vec3(-1.165, top, length - 0.03))
        mb.material = p.pole
        for zc in doorCenters {
            mb.cylinder(from: Vec3(0, floor, zc), to: Vec3(0, top, zc), radius: 0.017, segments: 8)
        }

        // Underframe and roof equipment
        mb.material = p.under
        mb.box(center: Vec3(0, 0.42, Float(frontBogie)), size: Vec3(1.7, 0.5, 2.7), bevel: 0.03)
        mb.box(center: Vec3(0, 0.42, Float(rearBogie)), size: Vec3(1.7, 0.5, 2.7), bevel: 0.03)
        mb.box(center: Vec3(0, 0.38, 7.3), size: Vec3(2.1, 0.44, 5.6), bevel: 0.03)
        mb.material = p.roof
        mb.box(center: Vec3(0, 3.52, 4.0), size: Vec3(1.45, 0.16, 2.3), bevel: 0.04)
        mb.box(center: Vec3(0, 3.52, 10.6), size: Vec3(1.45, 0.16, 2.3), bevel: 0.04)
        // Gangway bellows at the inner end
        mb.material = p.under
        mb.box(center: Vec3(0, 2.06, length + 0.2), size: Vec3(1.5, 2.0, 0.42), bevel: 0.03)

        if cab {
            // Driving end: windscreen, bumper and a lit line badge
            mb.material = p.glass
            mb.quad(Vec3(0.98, 2.0, -0.004), Vec3(-0.98, 2.0, -0.004), Vec3(-0.98, 3.06, -0.004), Vec3(0.98, 3.06, -0.004))
            mb.material = p.stripe
            mb.quad(Vec3(1.19, 1.10, -0.004), Vec3(-1.19, 1.10, -0.004), Vec3(-1.19, 1.62, -0.004), Vec3(1.19, 1.62, -0.004))
            mb.material = p.under
            mb.box(center: Vec3(0, 0.82, -0.06), size: Vec3(2.2, 0.36, 0.14), bevel: 0.03)
            mb.box(center: Vec3(0, 0.80, -0.22), size: Vec3(0.3, 0.22, 0.3), bevel: 0.03)
            mb.with(material: p.badge, texture: badge) {
                mb.quad(Vec3(0.13, 3.13, -0.005), Vec3(-0.13, 3.13, -0.005), Vec3(-0.13, 3.39, -0.005), Vec3(0.13, 3.39, -0.005))
            }
        } else {
            mb.material = p.under
            mb.box(center: Vec3(0, 2.06, -0.2), size: Vec3(1.5, 2.0, 0.42), bevel: 0.03)
        }
        return mb.build()
    }

    /// One leaf of a door: it hangs outside the body and covers half a doorway, from its own z = 0 back to
    /// `leafWidth`, with a pane in its upper half. Painted outside, lined inside.
    private static func buildLeaf(paints p: Paints, left: Bool) -> MeshData {
        let mb = MeshBuilder()
        let w = leafWidth, foot: Float = 1.14, top: Float = 2.96, sill: Float = 1.96, head: Float = 2.86
        let outer: Float = 1.236, inner: Float = 1.206
        func leaf() {
            func panel(_ za: Float, _ zb: Float, _ y0: Float, _ y1: Float) {
                mb.material = p.door
                mb.quadMetric(Vec3(outer, y0, zb), Vec3(outer, y0, za), Vec3(outer, y1, za), Vec3(outer, y1, zb))
                mb.material = p.doorLining
                mb.quad(Vec3(inner, y0, za), Vec3(inner, y0, zb), Vec3(inner, y1, zb), Vec3(inner, y1, za))
            }
            panel(0, w, foot, sill)
            panel(0, w, head, top)
            panel(0, 0.10, sill, head)
            panel(w - 0.10, w, sill, head)
            mb.with(material: p.pane, pass: .transparent) {
                mb.quad(Vec3(outer - 0.01, sill, w - 0.10), Vec3(outer - 0.01, sill, 0.10), Vec3(outer - 0.01, head, 0.10), Vec3(outer - 0.01, head, w - 0.10))
            }
            // The edges of the leaf, which show when it stands open.
            mb.material = p.under
            mb.quad(Vec3(outer, foot, 0), Vec3(inner, foot, 0), Vec3(inner, top, 0), Vec3(outer, top, 0))
            mb.quad(Vec3(inner, foot, w), Vec3(outer, foot, w), Vec3(outer, top, w), Vec3(inner, top, w))
        }
        if left { mb.transformed(.scale(Vec3(-1, 1, 1))) { leaf() } } else { leaf() }
        return mb.build()
    }

    /// Head / tail lamps as their own mesh so each end can be tinted white or red.
    private static func buildLamps(paints p: Paints) -> MeshData {
        let mb = MeshBuilder()
        mb.material = p.lamp
        for x in [Float(-0.74), 0.74] {
            mb.transformed(Mat4.translation(x, 1.34, -0.008) * Mat4.rotationY(.pi)) { mb.disc(radius: 0.085, segments: 20, uvFit: false) }
            mb.transformed(Mat4.translation(x * 0.62, 1.34, -0.008) * Mat4.rotationY(.pi)) { mb.disc(radius: 0.045, segments: 14, uvFit: false) }
        }
        return mb.build()
    }

    /// Pose of car `index` (0 = leading) of a train whose nose is `head` metres into its journey.
    static func carPose(line: Line, head: Double, direction: Direction, index: Int) -> (origin: DVec3, rotation: Mat3) {
        let front = head - Double(index) * TrainSpec.carLength
        let a = line.trackFrame(u: front - frontBogie, direction: direction)
        let b = line.trackFrame(u: front - rearBogie, direction: direction)
        let forward = simd_normalize(Vec3(a.position - b.position))
        let right = simd_normalize(simd_cross(forward, a.up))
        let up = simd_cross(right, forward)
        return (a.position + DVec3(forward) * frontBogie, Mat3(right, up, -forward))
    }
}
