//
//  People.swift
//  Cabine
//
//  The people on the platforms, as figures that move: each is drawn from a dozen parts (trunk, head, the two
//  halves of each arm and leg) placed afresh every frame from the pose of the moment, so that a figure walks
//  with its knees bending and its arms swinging, stands shifting its weight, or sits. What they do, and
//  where they go, is in Crowd.swift; this file is what a figure is and how it holds itself.
//
//  A figure faces its own +z, with +y up and +x to its left. Its measures are those of someone 1.72 m tall,
//  scaled to the person.
//

import Foundation
import simd

/// The measures of the figure, in metres, for a height of 1.72 m.
enum Figure {
    static let height: Float = 1.72
    /// Hip to knee, knee to ankle, and ankle to the sole of the shoe.
    static let thigh: Float = 0.43
    static let shin: Float = 0.40
    static let sole: Float = 0.065
    /// The shoe reaches this far before and behind the ankle.
    static let toe: Float = 0.175
    static let heel: Float = 0.085
    /// The hip joints from the middle of the body, the shoulders from it and above the hips, the neck above them.
    static let hipWidth: Float = 0.082
    static let shoulderWidth: Float = 0.200
    static let shoulderHeight: Float = 0.435
    static let neckHeight: Float = 0.52
    static let upperArm: Float = 0.30
    static let forearm: Float = 0.27
    /// How high the hips are when the figure stands, and when it sits on a platform seat.
    static let standing = thigh + shin + sole
    static let seated: Float = 0.565

    /// The parts a figure is drawn from. Each is one mesh, drawn once for every figure in view.
    enum Part: Int, CaseIterable {
        case trunk, coat, head, hair, longHair, upperArm, forearm, hand, thigh, shin, pack, telephone
    }
}

/// How a figure holds itself at one moment. Angles are in radians.
struct Pose {
    /// Each thigh swung forward (+) or back from the vertical, and each knee bent: left then right.
    var hip = SIMD2<Float>(0, 0)
    var knee = SIMD2<Float>(0, 0)
    /// Each arm swung forward or back at the shoulder, each elbow bent, and each forearm turned in across
    /// the body.
    var shoulder = SIMD2<Float>(0, 0)
    var elbow = SIMD2<Float>(0, 0)
    var forearmTurn = SIMD2<Float>(0, 0)
    /// How much the right hand is holding a telephone up, 0…1.
    var telephone: Float = 0
    /// The hips above the ground, to one side of where the figure stands, and turned with the stride.
    var hipHeight = Figure.standing
    var sway: Float = 0
    var hipTurn: Float = 0
    /// The trunk leaning forward and turned against the hips; the head turned and bowed.
    var lean: Float = 0
    var twist: Float = 0
    var headTurn: Float = 0
    var headBow: Float = 0
    /// How far the stride opens the skirts of a long coat, as a share of its depth.
    var spread: Float = 0
}

/// What someone does with their arms while they stand.
enum Bearing: Int, CaseIterable, Sendable {
    /// Arms at the sides.
    case easy
    /// Hands in the pockets.
    case pockets
    /// One hand holding a telephone, the eyes on it.
    case telephone
    /// One hand on the strap of a bag.
    case strap
}

/// The walk, the stand and the seat of a figure.
enum Gait {
    /// A smooth rise and fall from 0 through 1 and back, for `x` from −1 to +1; nothing outside.
    @inline(__always) private static func swell(_ x: Float) -> Float {
        abs(x) < 1 ? 0.5 * (1 + cos(.pi * x)) : 0
    }

    /// The thigh's swing through one stride, `phase` 0 at the moment its heel comes down: forward at heel
    /// strike, back at toe-off.
    @inline(__always) private static func hip(_ phase: Float, _ amount: Float) -> Float {
        radians(7 + 26 * cos(2 * .pi * (phase + 0.04))) * amount
    }

    /// The knee's bend through one stride: a little as the leg takes the weight, a lot as it swings through.
    @inline(__always) private static func knee(_ phase: Float, _ amount: Float) -> Float {
        let p = phase - floor(phase)
        let lift = (30 + 28 * min(amount, 1)) * min(amount * 2.5, 1)
        return radians(4 + amount * 11 * swell((p - 0.12) / 0.11) + lift * swell((p - 0.72) / 0.17))
    }

    /// How far below the hip the lowest point of a foot is, for a thigh at `hip` and a knee bent by `knee`:
    /// the heel when the shin points forward, the toe when it trails.
    @inline(__always) private static func reach(hip: Float, knee: Float) -> Float {
        let shin = hip - knee
        let foot = shin >= 0 ? Figure.heel * sin(shin) : -Figure.toe * sin(shin)
        return Figure.thigh * cos(hip) + (Figure.shin + Figure.sole) * cos(shin) + foot
    }

    /// How far before the hip the foot is on the ground at heel strike, less how far behind it at toe-off:
    /// with the roll of the foot from heel to toe, the ground a leg covers while it carries the weight.
    private static func carry(_ amount: Float) -> Float {
        func ahead(_ phase: Float) -> Float {
            let h = hip(phase, amount), k = knee(phase, amount)
            return Figure.thigh * sin(h) + Figure.shin * sin(h - k)
        }
        return ahead(0) - ahead(0.6) + (Figure.toe + Figure.heel) * min(amount * 2, 1)
    }

    /// How much of a full stride someone walking at `speed` m/s takes (for a height of 1.72 m): nothing at a
    /// stand, the whole of it at an ordinary 1.3 m/s, more in a hurry.
    static func amount(speed: Float) -> Float {
        speed < 0.03 ? 0 : min(0.45 + 0.42 * speed, 1.4) * smoothstep(0.03, 0.35, speed)
    }

    /// Metres of ground to one whole stride, left foot to left foot: a foot is on the ground for six tenths
    /// of it, so the stride is what the leg carries in that time. Feet that are down do not slide.
    static func stride(amount: Float) -> Float {
        max(carry(amount) / 0.6, 0.25)
    }

    /// The pose of a figure.
    /// - Parameters:
    ///   - phase: where it is in its stride, 0…1, the left heel coming down at 0.
    ///   - amount: how much of a full stride it is taking (`amount(speed:)`).
    ///   - seat: 0 standing … 1 sitting.
    ///   - bearing: what it does with its arms when it is not walking.
    ///   - shift: where it is in the slow shifting of its weight from one foot to the other, radians.
    ///   - hurry: 0…1, for someone running for the train.
    static func pose(phase: Float, amount: Float, seat: Float, bearing: Bearing, shift: Float, hurry: Float = 0) -> Pose {
        var pose = Pose()
        let left = phase, right = phase + 0.5
        pose.hip = SIMD2(hip(left, amount), hip(right, amount))
        pose.knee = SIMD2(knee(left, amount), knee(right, amount))
        // The hips ride on whichever leg reaches the ground: the higher of the two, taken smoothly so that
        // the change of feet is a dip and not a jolt.
        let a = reach(hip: pose.hip.x, knee: pose.knee.x), b = reach(hip: pose.hip.y, knee: pose.knee.y)
        let apart = a - b
        pose.hipHeight = 0.5 * (a + b + (apart * apart + 0.0002).squareRoot())
        pose.sway = 0.018 * amount * sin(2 * .pi * phase)
        pose.hipTurn = radians(4) * amount * cos(2 * .pi * (phase + 0.04))
        pose.lean = radians(2 + 4 * amount + 7 * hurry)
        pose.twist = -2 * pose.hipTurn
        pose.spread = 0.9 * amount * abs(cos(2 * .pi * (phase + 0.04)))

        // Arms swing against the legs, each forward with the leg of the other side, the elbow bending as
        // the arm comes forward.
        let swing: Float = radians(17 + 10 * hurry) * amount
        let forward = SIMD2<Float>(cos(2 * .pi * (right + 0.04)), cos(2 * .pi * (left + 0.04)))
        var shoulder = SIMD2<Float>(repeating: radians(2)) + forward * swing
        let bend: Float = radians(10 + 35 * hurry)
        let bendForward: Float = radians(12)
        var elbow = SIMD2<Float>(repeating: radians(8) + amount * bend) + simd_max(forward, .zero) * (amount * bendForward)

        // Standing: the weight shifts slowly from foot to foot, and the arms do what this person's do.
        let still = 1 - min(amount * 1.6, 1)
        if still > 0 {
            pose.sway += still * 0.022 * sin(shift)
            pose.hipTurn += still * radians(2.5) * sin(shift * 0.6 + 1)
            var restShoulder = SIMD2<Float>(0, 0)
            var restElbow = SIMD2<Float>(repeating: radians(6))
            var restTurn = SIMD2<Float>(0, 0)
            switch bearing {
            case .easy:
                break
            case .pockets:
                restShoulder = SIMD2<Float>(repeating: radians(-7))
                restElbow = SIMD2<Float>(repeating: radians(30))
            case .telephone:
                // The upper arm against the side, the forearm up and across: the telephone before the chest,
                // and the head bowed to it.
                restShoulder.y = radians(8)
                restElbow.y = radians(112)
                restTurn.y = radians(34)
                pose.headBow = still * radians(27)
                pose.telephone = still
            case .strap:
                // A hand up at the strap of the bag, by the shoulder.
                restShoulder.x = radians(6)
                restElbow.x = radians(142)
                restTurn.x = radians(12)
            }
            shoulder = shoulder * (1 - still) + restShoulder * still
            elbow = elbow * (1 - still) + restElbow * still
            pose.forearmTurn = restTurn * still
        }
        pose.shoulder = shoulder
        pose.elbow = elbow

        // Sitting: thighs level, shins down, the trunk a little back, the hands on the knees.
        if seat > 0 {
            let s = smoothstep(0, 1, seat)
            pose.hip = pose.hip * (1 - s) + SIMD2<Float>(repeating: radians(86)) * s
            pose.knee = pose.knee * (1 - s) + SIMD2<Float>(repeating: radians(88)) * s
            pose.hipHeight = pose.hipHeight * (1 - s) + Figure.seated * s
            pose.lean = pose.lean * (1 - s) + radians(-6) * s
            pose.sway *= 1 - s
            pose.hipTurn *= 1 - s
            pose.twist *= 1 - s
            pose.spread = pose.spread * (1 - s) + 0.5 * s
            if bearing != .telephone {
                pose.shoulder = pose.shoulder * (1 - s) + SIMD2<Float>(repeating: radians(26)) * s
                pose.elbow = pose.elbow * (1 - s) + SIMD2<Float>(repeating: radians(62)) * s
                pose.forearmTurn *= 1 - s
            }
        }
        return pose
    }
}

/// What one person looks like.
struct Looks: Sendable {
    /// Metres tall, and how broad for that height (1 is ordinary).
    var height: Float
    var build: Float
    var skin: Vec3
    var coat: Vec3
    var trousers: Vec3
    /// Nil for a bare head.
    var hair: Vec3?
    /// True for hair that falls to the shoulders.
    var longHair = false
    var longCoat: Bool
    /// The colour of the bag on their back, if they carry one.
    var pack: Vec3?
    var bearing: Bearing

    static func drawn(_ random: inout SeededRandom) -> Looks {
        let skins: [UInt32] = [0xE8C4A6, 0xD9AE8C, 0xC99573, 0xA9764F, 0x8A5A3C, 0x5A3A28]
        let coats: [UInt32] = [0x23324A, 0x6B2D2A, 0x2F4F3A, 0x8A8F96, 0xB89B5E, 0x1C1D21, 0x4B3B6B, 0xA8492F, 0x2B5F75, 0xD8D3C8,
                               0x3C3F45, 0x7A2E3B, 0x51606B, 0xC7B79A]
        let trousers: [UInt32] = [0x15171C, 0x232B3D, 0x3A3530, 0x4A4F57, 0x2C3A52, 0x5B5348]
        let hairs: [UInt32] = [0x16110D, 0x3B2616, 0x7A5A32, 0x9A9A98, 0x0C0C0E, 0xB9A27A, 0x5A2D1C]
        let packs: [UInt32] = [0x1B1C20, 0x3A2A1E, 0x22384F, 0x6A1F1F, 0x4A5A3A]
        let height = random.range(1.52, 1.90), build = random.range(0.88, 1.16)
        let skin = srgb(random.pick(skins)), coat = srgb(random.pick(coats)), legs = srgb(random.pick(trousers))
        let hair: Vec3? = random.chance(0.94) ? srgb(random.pick(hairs)) : nil
        let longHair = hair != nil && random.chance(0.36)
        let longCoat = random.chance(0.3)
        let pack: Vec3? = random.chance(0.3) ? srgb(random.pick(packs)) : nil
        // A quarter of those waiting are on the telephone. Of the rest, some of those with a bag on their
        // back hold its strap, and some of the others keep their hands in their pockets.
        let draw = random.unit()
        let bearing: Bearing = draw < 0.25 ? .telephone : (pack != nil ? (draw < 0.6 ? .strap : .easy) : (draw < 0.62 ? .pockets : .easy))
        return Looks(height: height, build: build, skin: skin, coat: coat, trousers: legs, hair: hair, longHair: longHair, longCoat: longCoat,
                     pack: pack, bearing: bearing)
    }
}

/// The meshes of a figure's parts, and the placing of every part of every figure for a frame.
@MainActor
final class FigureKit {
    private let meshes: [GPUMesh]

    init?(materials: MaterialLibrary, renderer: Renderer) {
        // Every part is white: a figure's colours are the tints its parts are drawn with.
        let cloth = materials.add(color: Vec3(1, 1, 1), roughness: 0.9)
        let skin = materials.add(color: Vec3(1, 1, 1), roughness: 0.55)
        var built: [GPUMesh] = []
        for part in Figure.Part.allCases {
            guard let mesh = renderer.makeMesh(FigureKit.build(part, cloth: cloth, skin: skin), label: "figure.\(part)") else { return nil }
            built.append(mesh)
        }
        meshes = built
    }

    /// One part, about the joint it hangs from: a limb hangs down its own −y from the joint at its origin.
    private static func build(_ part: Figure.Part, cloth: UInt16, skin: UInt16) -> MeshData {
        let mb = MeshBuilder()
        /// A limb tapering from `top` at the joint to `bottom` at `length` below it, with a ball at the joint
        /// so that the bend of an elbow or a knee never opens a gap.
        func limb(length: Float, top: Float, bottom: Float) {
            mb.sphere(center: .zero, radius: top, segments: 8, rings: 4)
            mb.transformed(.scale(Vec3(1, -1, 1))) {
                mb.cylinder(radius: top, height: length, segments: 8, capBottom: false, capTop: true, topRadius: bottom)
            }
        }
        switch part {
        case .trunk:
            // Hips to shoulders, turned as on a lathe and then flattened from front to back. It ends in a hem
            // below the hips that is wider than the tops of the legs, as a jacket's is.
            mb.material = cloth
            var outline = Profile([Vec2(0, -0.09), Vec2(0.176, -0.085), Vec2(0.188, -0.02), Vec2(0.178, 0.07), Vec2(0.154, 0.20),
                                   Vec2(0.182, 0.36), Vec2(0.196, 0.44), Vec2(0.168, 0.505), Vec2(0.075, 0.535), Vec2(0, 0.54)])
            outline.smoothCos = 0.3
            mb.transformed(.scale(Vec3(1, 1, 0.62))) { mb.lathe(outline, segments: 16) }
        case .coat:
            // The skirts of a long coat, from the hips to above the knee. The outline runs upwards, as the
            // trunk's does: a lathe faces outwards from an outline drawn that way.
            mb.material = cloth
            var outline = Profile([Vec2(0.190, -0.37), Vec2(0.204, -0.37), Vec2(0.196, -0.10), Vec2(0.190, 0.0)])
            outline.smoothCos = 0.3
            mb.transformed(.scale(Vec3(1, 1, 0.64))) { mb.lathe(outline, segments: 16) }
        case .head:
            // A neck, and a head that is narrower than it is long: from the chin, 6 cm above the foot of
            // the neck, to the crown.
            mb.material = skin
            mb.transformed(.translation(0, -0.02, 0)) {
                mb.cylinder(radius: 0.056, height: 0.12, segments: 8, capBottom: false, capTop: false)
            }
            var outline = Profile([Vec2(0, 0.062), Vec2(0.040, 0.066), Vec2(0.066, 0.092), Vec2(0.079, 0.135), Vec2(0.084, 0.185),
                                   Vec2(0.082, 0.235), Vec2(0.068, 0.275), Vec2(0.040, 0.298), Vec2(0, 0.3045)])
            outline.smoothCos = 0.3
            mb.transformed(.translation(0, 0, 0.008) * .scale(Vec3(1, 1, 1.2))) { mb.lathe(outline, segments: 12) }
        case .hair:
            // A cap of hair over the crown and the back of the head, clear of the face.
            mb.material = cloth
            mb.transformed(.translation(0, 0.228, -0.012) * .scale(Vec3(0.90, 0.94, 1.12))) {
                mb.sphere(center: .zero, radius: 0.1, segments: 12, rings: 7)
            }
        case .longHair:
            // Hair that falls to the shoulders, behind the face and to either side of it.
            mb.material = cloth
            mb.transformed(.translation(0, 0.150, -0.030) * .scale(Vec3(0.97, 1.35, 0.98))) {
                mb.sphere(center: .zero, radius: 0.1, segments: 12, rings: 7)
            }
        case .upperArm:
            mb.material = cloth
            limb(length: Figure.upperArm, top: 0.052, bottom: 0.043)
        case .forearm:
            mb.material = cloth
            limb(length: Figure.forearm, top: 0.045, bottom: 0.036)
        case .hand:
            mb.material = skin
            mb.box(center: Vec3(0, -0.05, 0.006), size: Vec3(0.036, 0.105, 0.085), bevel: 0.016)
        case .thigh:
            mb.material = cloth
            limb(length: Figure.thigh, top: 0.080, bottom: 0.062)
        case .shin:
            mb.material = cloth
            limb(length: Figure.shin, top: 0.062, bottom: 0.044)
            // The shoe, dark whatever the trousers.
            mb.color = packShade(0.16)
            mb.box(center: Vec3(0, -(Figure.shin + Figure.sole) + 0.04, (Figure.toe - Figure.heel) / 2),
                   size: Vec3(0.098, 0.08, Figure.toe + Figure.heel), bevel: 0.028)
            mb.color = 0xFFFF_FFFF
        case .pack:
            mb.material = cloth
            mb.box(center: Vec3(0, 0.27, -0.165), size: Vec3(0.27, 0.36, 0.13), bevel: 0.04)
        case .telephone:
            // In the hand, about the elbow like the forearm: it lies along the palm, its face to the bowed head.
            mb.material = skin
            mb.box(center: Vec3(0, -(Figure.forearm + 0.075), 0.034), size: Vec3(0.068, 0.138, 0.011), bevel: 0.004)
        }
        return mb.build()
    }

    /// The parts of every figure of one group, placed for this frame: a list for each part's mesh.
    struct Batch {
        fileprivate var parts = [[InstanceData]](repeating: [], count: Figure.Part.allCases.count)

        var isEmpty: Bool { parts[Figure.Part.trunk.rawValue].isEmpty }

        fileprivate mutating func add(_ part: Figure.Part, _ model: Mat4, _ tint: Vec3) {
            parts[part.rawValue].append(InstanceData(model: model, tint: Vec4(tint, 1), misc: .zero))
        }
    }

    /// Places the parts of one figure.
    /// - Parameters:
    ///   - root: where the figure stands, facing its +z, in the space the scene is drawn in.
    ///   - legs: false to leave the legs out, for someone whose legs cannot be seen: sitting in a train,
    ///     behind the wall below its windows.
    func place(_ looks: Looks, _ pose: Pose, root: Mat4, in batch: inout Batch, legs: Bool = true) {
        let k = looks.height / Figure.height
        let girth = Mat4.scale(Vec3(looks.build, 1, looks.build))
        let hips = root * Mat4.scale(k) * Mat4.translation(pose.sway, pose.hipHeight, 0) * Mat4.rotationY(pose.hipTurn)
        let trunk = hips * Mat4.rotationY(pose.twist) * Mat4.rotationX(pose.lean)
        batch.add(.trunk, trunk * girth, looks.coat)
        if looks.longCoat {
            batch.add(.coat, hips * Mat4.scale(Vec3(looks.build, 1, looks.build * (1 + pose.spread))), looks.coat)
        }
        if let pack = looks.pack { batch.add(.pack, trunk * girth, pack) }
        // The head stays level whatever the trunk does, then turns and bows as the person looks about.
        let head = trunk * Mat4.translation(0, Figure.neckHeight, 0) * Mat4.rotationX(-pose.lean * 0.7)
            * Mat4.rotationY(pose.headTurn) * Mat4.rotationX(pose.headBow)
        batch.add(.head, head, looks.skin)
        if let hair = looks.hair {
            batch.add(.hair, head, hair)
            if looks.longHair { batch.add(.longHair, head, hair) }
        }
        for side in 0..<2 {
            let x: Float = side == 0 ? 1 : -1
            // A limb hanging down its −y swings forward, towards +z, by a turn of minus the angle about x.
            let arm = trunk * Mat4.translation(x * Figure.shoulderWidth * looks.build, Figure.shoulderHeight, 0)
                * Mat4.rotationZ(x * radians(5)) * Mat4.rotationX(-pose.shoulder[side])
            // The forearm turns in across the body about the upper arm, then bends at the elbow.
            let lower = arm * Mat4.translation(0, -Figure.upperArm, 0) * Mat4.rotationY(-x * pose.forearmTurn[side])
                * Mat4.rotationX(-pose.elbow[side])
            batch.add(.upperArm, arm * girth, looks.coat)
            batch.add(.forearm, lower * girth, looks.coat)
            batch.add(.hand, lower * Mat4.translation(0, -Figure.forearm, 0), looks.skin)
            if side == 1 && pose.telephone > 0.5 { batch.add(.telephone, lower, Vec3(0.012, 0.013, 0.016)) }
            guard legs else { continue }
            let leg = hips * Mat4.translation(x * Figure.hipWidth * looks.build, 0, 0) * Mat4.rotationX(-pose.hip[side])
            batch.add(.thigh, leg * girth, looks.trousers)
            batch.add(.shin, leg * Mat4.translation(0, -Figure.thigh, 0) * Mat4.rotationX(pose.knee[side]) * girth, looks.trousers)
        }
    }

    /// The draws of a batch: one for each part that any figure of it has.
    func draws(_ batch: Batch, lights: [UInt32], ambient: Vec3) -> [DrawItem] {
        var items: [DrawItem] = []
        for part in Figure.Part.allCases where !batch.parts[part.rawValue].isEmpty {
            items.append(DrawItem(mesh: meshes[part.rawValue], model: .identity, space: SPACE_WORLD, lights: lights, ambient: ambient,
                                  instances: batch.parts[part.rawValue]))
        }
        return items
    }
}
