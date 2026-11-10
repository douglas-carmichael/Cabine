//
//  RollingStock.swift
//  Cabine
//
//  Exterior of the five-car train, used for the other services on the line. A car is modelled once
//  (with and without a driving end) and placed along the track for every vehicle.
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
    /// The stripe and the roundel on the front, which take the line's colour and figure.
    private let materials: MaterialLibrary
    private let textures: TextureFactory
    private let stripe: UInt16
    private let badge: MTLTexture?

    private struct Paints {
        var body: UInt16, skirt: UInt16, roof: UInt16, door: UInt16, stripe: UInt16
        var glass: UInt16, windowLit: UInt16, tyre: UInt16, under: UInt16, lamp: UInt16, badge: UInt16
    }

    init?(line: Line, materials: MaterialLibrary, renderer: Renderer, textures: TextureFactory) {
        let paints = Paints(
            body: materials.add(color: Vec3(0.80, 0.80, 0.78), layer: .paint),
            skirt: materials.add(color: Vec3(0.09, 0.095, 0.10), layer: .paint),
            roof: materials.add(color: Vec3(0.30, 0.31, 0.32), roughness: 1.6, layer: .paint),
            door: materials.add(color: srgb(0x12355B), layer: .paint),
            stripe: materials.add(color: srgb(line.colour), layer: .paint),
            glass: materials.add(color: Vec3(0.008, 0.01, 0.012), roughness: 0.07),
            windowLit: materials.add(color: Vec3(0.12, 0.12, 0.12), roughness: 0.12, emissive: Vec3(0.85, 0.85, 0.85),
                                     flags: MATERIAL_FLAG_DECAL_ALBEDO | MATERIAL_FLAG_DECAL_EMISSIVE),
            tyre: materials.add(color: Vec3(0.014, 0.014, 0.015), roughness: 0.85),
            under: materials.add(color: Vec3(0.028, 0.028, 0.03), roughness: 0.75),
            lamp: materials.add(color: Vec3(0.2, 0.2, 0.2), roughness: 0.2, emissive: Vec3(70, 70, 70)),
            badge: materials.add(color: Vec3(1, 1, 1), roughness: 0.4, emissive: Vec3(0.9, 0.9, 0.9),
                                 flags: MATERIAL_FLAG_DECAL_ALBEDO | MATERIAL_FLAG_DECAL_EMISSIVE))
        let interior = RollingStock.interiorTexture(textures: textures, renderer: renderer)
        let roundel = textures.make(width: 256, height: 256, label: "badge") { Signage.drawLineBadge($0, line: line) }
        let badge = roundel.map(renderer.registerTexture) ?? -1
        self.materials = materials
        self.textures = textures
        stripe = paints.stripe
        self.badge = roundel

        guard let middle = renderer.makeMesh(RollingStock.buildCar(cab: false, paints: paints, interior: interior, badge: badge), label: "car.middle"),
              let cab = renderer.makeMesh(RollingStock.buildCar(cab: true, paints: paints, interior: interior, badge: badge), label: "car.cab"),
              let lampMesh = renderer.makeMesh(RollingStock.buildLamps(paints: paints), label: "car.lamps")
        else { return nil }
        middleCar = middle
        cabCar = cab
        lamps = lampMesh
    }

    /// Repaints the trains for another line.
    func show(_ line: Line) {
        materials.setColor(stripe, srgb(line.colour))
        if let badge { textures.update(badge) { Signage.drawLineBadge($0, line: line) } }
    }

    /// A strip of saloon interior seen through the windows: light walls, seat backs, poles and a few heads.
    private static func interiorTexture(textures: TextureFactory, renderer: Renderer) -> TextureID {
        guard let texture = textures.make(width: 1024, height: 256, label: "train.interior", draw: { c in
            c.linearGradient(CGRect(origin: .zero, size: c.size), top: Canvas.color(0xF4EEDC), bottom: Canvas.color(0xC9C2AC))
            c.fillRect(CGRect(x: 0, y: 0, width: 1024, height: 26), Canvas.color(0xFFFBEF))
            var random = SeededRandom(4)
            for i in 0..<8 {
                let x = CGFloat(i) * 128
                c.fillRect(CGRect(x: x + 60, y: 26, width: 7, height: 230), Canvas.color(0x8E8F86))
                c.fillRect(CGRect(x: x + 8, y: 168, width: 44, height: 88), Canvas.color(0x1F4E79), radius: 8)
                c.fillRect(CGRect(x: x + 76, y: 168, width: 44, height: 88), Canvas.color(0x1F4E79), radius: 8)
                if random.chance(0.75) {
                    let px = x + CGFloat(random.range(10, 100)), shade = CGFloat(random.range(0.08, 0.3))
                    let tall = random.chance(0.4)
                    let top: CGFloat = tall ? 70 : 130
                    c.fillCircle(center: CGPoint(x: px, y: top), radius: 20, Canvas.gray(shade))
                    c.fillRect(CGRect(x: px - 30, y: top + 20, width: 60, height: 256 - top), Canvas.gray(shade * 0.8), radius: 16)
                }
            }
        }) else { return -1 }
        return renderer.registerTexture(texture)
    }

    private static func buildCar(cab: Bool, paints p: Paints, interior: TextureID, badge: TextureID) -> MeshData {
        let mb = MeshBuilder()
        let length = bodyLength

        // Body shell
        var shell = Profile([Vec2(-1.16, 0.60), Vec2(1.16, 0.60), Vec2(1.20, 1.10), Vec2(1.20, 2.96), Vec2(1.13, 3.28),
                             Vec2(0.86, 3.47), Vec2(-0.86, 3.47), Vec2(-1.13, 3.28), Vec2(-1.20, 2.96), Vec2(-1.20, 1.10)], closed: true)
        shell.smoothCos = 0.8
        shell.segmentMaterials = [p.under, p.skirt, p.body, p.body, p.roof, p.roof, p.roof, p.body, p.body, p.skirt]
        mb.material = p.body
        mb.sweepStraight(shell, fromZ: length, toZ: 0)

        // Sides (built for the right-hand side, then mirrored)
        let doorCenters: [Float] = [2.5, 7.3, 12.1]
        let doorHalf: Float = 0.66
        var windows: [(Float, Float)] = [(cab ? 3.25 : 0.95, cab ? 3.25 : 1.75), (3.25, 6.55), (8.05, 11.35), (12.85, 14.0)]
        if cab { windows.removeFirst() }
        func side() {
            let x: Float = 1.204
            func rect(_ za: Float, _ zb: Float, _ y0: Float, _ y1: Float, dx: Float = 0, uv: (Vec2, Vec2)? = nil) {
                let xx = x + dx
                if let uv {
                    mb.quad(Vec3(xx, y0, zb), Vec3(xx, y0, za), Vec3(xx, y1, za), Vec3(xx, y1, zb),
                            uv0: Vec2(uv.0.x, uv.1.y), uv1: Vec2(uv.1.x, uv.1.y), uv2: Vec2(uv.1.x, uv.0.y), uv3: Vec2(uv.0.x, uv.0.y))
                } else {
                    mb.quadMetric(Vec3(xx, y0, zb), Vec3(xx, y0, za), Vec3(xx, y1, za), Vec3(xx, y1, zb))
                }
            }
            for (za, zb) in windows where zb > za {
                mb.with(material: p.windowLit, texture: interior) {
                    rect(za, zb, 1.98, 2.86, uv: (Vec2(0, 0), Vec2(min((zb - za) / 3.3, 1), 1)))
                }
                mb.material = p.stripe
                rect(za - 0.1, zb + 0.1, 1.80, 1.90)
            }
            for zc in doorCenters {
                mb.material = p.door
                rect(zc - doorHalf, zc + doorHalf, 1.14, 3.0)
                mb.with(material: p.windowLit, texture: interior) {
                    rect(zc - 0.55, zc - 0.07, 1.96, 2.86, dx: 0.002, uv: (Vec2(0.26, 0), Vec2(0.40, 1)))
                    rect(zc + 0.07, zc + 0.55, 1.96, 2.86, dx: 0.002, uv: (Vec2(0.51, 0), Vec2(0.65, 1)))
                }
                mb.material = p.under
                rect(zc - 0.012, zc + 0.012, 1.14, 3.0, dx: 0.003)
            }
            if cab {
                mb.material = p.glass
                rect(0.85, 1.80, 2.0, 3.0, dx: 0.002)
                mb.material = p.stripe
                rect(0.0, 1.9, 1.10, 1.62)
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
