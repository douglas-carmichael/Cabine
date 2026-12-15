//
//  CabModel.swift
//  Cabine
//
//  Procedural model of the driver's cab: shell and glazing, the wrap-around desk, the instrument
//  binnacle with its gauges, lamps and displays, and every operable control as a separate animated part.
//
//  Cab space: x right, y up from rail level, z back from the nose of the train (forward is -z).
//

import Foundation
import Metal
import simd

enum CabControlID: Int, CaseIterable, Sendable {
    case manipulator, reverser, horn, vigilance, depart, modeSelector
    case doorOpenLeft, doorClose, doorOpenRight
    case headlights, cabLight, panelLight, emergency
    /// Page keys beside the two displays.
    case technicalPrevious, technicalNext, servicePrevious, serviceNext
    /// The displays themselves, from left to right: a click on one brings it before the driver's eyes.
    case technicalDisplay, instrumentDisplay, serviceDisplay
    /// The radio to the control centre: call (or take a call), acknowledge a written instruction, emergency call.
    case radioCall, radioAcknowledge, radioEmergency
    /// Putting the train into service: the service switch, and the button that closes the line breakers.
    case serviceSwitch, breakers
    /// The switch that sheds the low-voltage load (DÉLESTAGE): 0 in ordinary service, 1 when the batteries
    /// have to last.
    case loadShedding

    /// True for the three displays.
    var isDisplay: Bool { self == .technicalDisplay || self == .instrumentDisplay || self == .serviceDisplay }
}

/// The two forms the instruments in the middle of the desk can take.
enum CabInstruments: Sendable {
    /// One display that draws the speed, the two pressures, the traction current and the line voltage.
    case digital
    /// The three dials with their needles.
    case dials
}

enum CabNodeMotion {
    case rotateX        // levers
    case rotateZ        // knobs and needles
    case translateZ     // push buttons
}

struct CabNode {
    var mesh: GPUMesh
    /// Pivot frame in cab space.
    var base: Mat4
    var motion: CabNodeMotion
    var value: Float = 0
    var control: CabControlID? = nil
    /// The form of the instruments this part belongs to: nil for a part that is always there.
    var instruments: CabInstruments? = nil

    var transform: Mat4 {
        switch motion {
        case .rotateX: return base * Mat4.rotationX(value)
        case .rotateZ: return base * Mat4.rotationZ(value)
        case .translateZ: return base * Mat4.translation(0, 0, value)
        }
    }
}

struct CabControl {
    enum Kind {
        case lever
        case momentary
        case rotary(angles: [Float])    // radians, clockwise seen from above, one per position
        case mushroom
        /// A display: picked by its glass, `size` metres across and up, centred on `hitCenter`.
        case display(size: Vec2)
    }

    let id: CabControlID
    let node: Int
    let kind: Kind
    /// Pick sphere in the node's own space.
    let hitCenter: Vec3
    let hitRadius: Float
    /// Legend engraved on the desk.
    let legend: String
}

enum CabNeedle: Int, CaseIterable {
    case speed, mainReservoir, brakeCylinder, current
}

enum CabLamp: Int, CaseIterable {
    /// In the order they stand in on the strip, left to right. DÉLESTAGE is beside HT: both speak of what
    /// the train has to run on.
    case lineVoltage, shedding, doors, brake, emergency, vigilance, overspeed, autopilot, departure

    var legend: String {
        switch self {
        case .lineVoltage: "HT"
        case .shedding: "DÉLESTAGE"
        case .doors: "PORTES"
        case .brake: "FREIN"
        case .emergency: "FU"
        case .vigilance: "VIGILANCE"
        case .overspeed: "SURVITESSE"
        case .autopilot: "PA"
        case .departure: "DÉPART"
        }
    }

    var color: Vec3 {
        switch self {
        case .lineVoltage: Vec3(1.0, 0.95, 0.85)
        case .shedding, .doors, .brake: Vec3(1.0, 0.55, 0.06)
        case .emergency, .vigilance, .overspeed: Vec3(1.0, 0.06, 0.03)
        case .autopilot: Vec3(0.15, 0.45, 1.0)
        case .departure: Vec3(0.12, 1.0, 0.25)
        }
    }
}

/// Reference frames used to place parts on the desk and the binnacle.
enum CabFrame {
    static let eye = Vec3(0, 2.44, 1.92)

    // Control surface of the desk: x right, y up the slope towards the windscreen, z out of the surface.
    static let deskNear = Vec2(1.30, 1.93)      // (z, y)
    static let deskFar = Vec2(0.86, 2.03)
    static let deskY = simd_normalize(Vec3(0, deskFar.y - deskNear.y, deskFar.x - deskNear.x))
    static let deskZ = simd_cross(Vec3(1, 0, 0), deskY)
    static let desk = Mat4(columns: Vec3(1, 0, 0), deskY, deskZ, origin: Vec3(0, deskNear.y, deskNear.x))
    static let deskDepth = simd_length(deskFar - deskNear)

    // Binnacle face: x right, y up the face, z towards the driver.
    static let faceBottom = Vec2(0.88, 2.03)    // (z, y)
    static let faceTop = Vec2(0.81, 2.24)
    static let faceY = simd_normalize(Vec3(0, faceTop.y - faceBottom.y, faceTop.x - faceBottom.x))
    static let faceZ = simd_cross(Vec3(1, 0, 0), faceY)
    static let faceCenter = (faceBottom + faceTop) * 0.5
    static let faceHeight = simd_length(faceTop - faceBottom)
    static let podHalfWidth: Float = 0.27
    static let podWidth: Float = 0.36
    static let podAngle: Float = radians(20)

    /// Placement of a binnacle pod: 0 is the centre section, -1 and +1 the angled side pods.
    static func pod(_ index: Int) -> Mat4 {
        guard index != 0 else { return .identity }
        let side = Float(index)
        return Mat4.translation(side * podHalfWidth, 0, faceCenter.x) * Mat4.rotationY(-side * podAngle) * Mat4.translation(0, 0, -faceCenter.x)
    }

    /// Frame at the centre of a pod's face.
    static func face(_ index: Int) -> Mat4 {
        let x = Float(index) * podWidth / 2
        return pod(index) * Mat4(columns: Vec3(1, 0, 0), faceY, faceZ, origin: Vec3(x, faceCenter.y, faceCenter.x))
    }

    // Windscreen: x right, y up the glass, z into the cab.
    static let glassBottom = Vec2(0.40, 2.00)   // (z, y)
    static let glassTop = Vec2(0.70, 3.08)
    static let glassHalfWidth: Float = 0.96
    static let glassY = simd_normalize(Vec3(0, glassTop.y - glassBottom.y, glassTop.x - glassBottom.x))
    static let glassZ = simd_cross(Vec3(1, 0, 0), glassY)
    static let glassCenter = (glassBottom + glassTop) * 0.5
    static let glassHalfHeight = simd_length(glassTop - glassBottom) * 0.5
    static let glass = Mat4(columns: Vec3(1, 0, 0), glassY, glassZ, origin: Vec3(0, glassCenter.y, glassCenter.x))

    // Shell
    static let floorY: Float = 1.15
    static let ceilingY: Float = 3.28
    static let halfWidth: Float = 1.14
    static let frontZ: Float = 0.36
    static let rearZ: Float = 2.75
    static let sideWindowZ: ClosedRange<Float> = 0.84...1.82
    static let sideWindowY: ClosedRange<Float> = 2.00...3.02

    static let lampPosition = Vec3(0, 3.20, 1.45)
    static let lampTarget = Vec3(0, 1.95, 0.95)

    /// The glass of the two side displays, and of the instrument display in the middle of the centre pod,
    /// in metres; and where the middle of that one sits on the pod's face.
    static let screenSize = Vec2(0.27, 0.165)
    static let dashSize = Vec2(0.46, 0.128)
    static let dashCenter = Vec2(0, -0.022)

    /// Where the driver's eyes go to read a display closely: straight before its glass, less than an arm's
    /// length off. For the technical display they go a hand and a half higher than that, because the handle
    /// of the controller stands between the driver and the foot of that display: from there the whole of the
    /// glass is seen over the handle, in every notch.
    static func readingPoint(_ id: CabControlID) -> Vec3? {
        switch id {
        case .technicalDisplay: face(-1).transformPoint(Vec3(0, 0.13, 0.82))
        case .instrumentDisplay: face(0).transformPoint(Vec3(dashCenter.x, dashCenter.y, 0.86))
        case .serviceDisplay: face(1).transformPoint(Vec3(0, 0, 0.84))
        default: nil
        }
    }
}

struct CabMaterials {
    var deskSurface: UInt16 = 0
    var dashMat: UInt16 = 0
    var rubber: UInt16 = 0
    var darkPaint: UInt16 = 0
    var wall: UInt16 = 0
    var pillar: UInt16 = 0
    var ceiling: UInt16 = 0
    var floor: UInt16 = 0
    var chrome: UInt16 = 0
    var satinBlack: UInt16 = 0
    var steel: UInt16 = 0
    var handle: UInt16 = 0
    var accent: UInt16 = 0
    var red: UInt16 = 0
    var redKey: UInt16 = 0
    var plate: UInt16 = 0
    var decal: UInt16 = 0
    var dialFace: UInt16 = 0
    var needleWhite: UInt16 = 0
    var needleRed: UInt16 = 0
    var gaugeGlass: UInt16 = 0
    var windscreen: UInt16 = 0
    var sideGlass: UInt16 = 0
    var screen: UInt16 = 0
    var domeLamp: UInt16 = 0
    var seat: UInt16 = 0
    var white: UInt16 = 0
    var lamps: [UInt16] = []
    var buttonCaps: [CabControlID: UInt16] = [:]
}

/// Output of the cab builder.
struct CabModel {
    var staticMesh: GPUMesh
    var nodes: [CabNode]
    var controls: [CabControl]
    var needles: [Int]                      // node index per CabNeedle
    var materials: CabMaterials
    var infoScreen: MTLTexture?
    var doorScreen: MTLTexture?
    /// The instrument display in the middle of the desk.
    var dashScreen: MTLTexture?
    /// The plate over the windscreen that carries the number of the leading car.
    var numberPlate: MTLTexture?
}

@MainActor
final class CabBuilder {
    private let library: MaterialLibrary
    private let renderer: Renderer
    private let art: CabArt
    private var m = CabMaterials()
    private let mb = MeshBuilder()
    private var nodes: [CabNode] = []
    private var controls: [CabControl] = []
    private var needles = [Int](repeating: 0, count: CabNeedle.allCases.count)
    private var infoScreen: MTLTexture?
    private var doorScreen: MTLTexture?
    private var dashScreen: MTLTexture?
    private var numberPlate: MTLTexture?

    init(materials: MaterialLibrary, renderer: Renderer, textures: TextureFactory) {
        library = materials
        self.renderer = renderer
        art = CabArt(textures: textures, renderer: renderer)
    }

    func build() -> CabModel? {
        makeMaterials()
        buildShell()
        buildDesk()
        buildBinnacle()
        buildDeskControls()
        buildDetails()
        guard let mesh = renderer.makeMesh(mb.build(), label: "cab") else { return nil }
        return CabModel(staticMesh: mesh, nodes: nodes, controls: controls, needles: needles, materials: m,
                        infoScreen: infoScreen, doorScreen: doorScreen, dashScreen: dashScreen, numberPlate: numberPlate)
    }

    // MARK: Materials

    private func makeMaterials() {
        let l = library
        m.deskSurface = l.add(color: Vec3(0.085, 0.087, 0.092), layer: .plastic)
        m.dashMat = l.add(color: Vec3(0.016, 0.016, 0.018), roughness: 0.95)
        m.rubber = l.add(color: Vec3(0.018, 0.018, 0.02), roughness: 0.72)
        m.darkPaint = l.add(color: Vec3(0.06, 0.064, 0.07), layer: .paint)
        m.wall = l.add(color: Vec3(0.46, 0.49, 0.48), roughness: 1.35, layer: .paint)
        m.pillar = l.add(color: Vec3(0.075, 0.08, 0.085), roughness: 1.4, layer: .paint)
        m.ceiling = l.add(color: Vec3(0.58, 0.58, 0.56), layer: .perforated)
        m.floor = l.add(color: Vec3(1, 1, 1), layer: .rubber)
        m.chrome = l.add(color: Vec3(0.88, 0.88, 0.9), roughness: 0.14, metallic: 1)
        m.satinBlack = l.add(color: Vec3(0.022, 0.022, 0.024), roughness: 0.36)
        m.steel = l.add(color: Vec3(0.62, 0.62, 0.64), roughness: 0.27, metallic: 1)
        m.handle = l.add(color: Vec3(0.03, 0.03, 0.032), roughness: 0.52)
        m.accent = l.add(color: srgb(0xE4572E), roughness: 0.4)
        m.red = l.add(color: Vec3(0.55, 0.018, 0.012), roughness: 0.28)
        m.redKey = l.add(color: Vec3(0.45, 0.03, 0.02), roughness: 0.4)
        m.plate = l.add(color: Vec3(1, 1, 1), roughness: 1.1, metallic: 0.75, layer: .brushed, uvScale: 1.3, flags: MATERIAL_FLAG_DECAL_ALBEDO)
        m.decal = l.add(color: Vec3(1, 1, 1), roughness: 0.45, flags: MATERIAL_FLAG_DECAL_ALBEDO)
        m.dialFace = l.add(color: Vec3(1, 1, 1), roughness: 0.55, flags: MATERIAL_FLAG_DECAL_ALBEDO | MATERIAL_FLAG_DECAL_EMISSIVE)
        m.needleWhite = l.add(color: Vec3(0.9, 0.9, 0.86), roughness: 0.5)
        m.needleRed = l.add(color: Vec3(0.85, 0.12, 0.04), roughness: 0.5)
        m.gaugeGlass = l.add(color: Vec3(1, 1, 1), alpha: 0.02, roughness: 0.06, flags: MATERIAL_FLAG_GLASS, extra: 0.12)
        m.windscreen = l.add(color: Vec3(1, 1, 1), alpha: 0.05, roughness: 0.05, uvScale: 0.9, flags: MATERIAL_FLAG_GLASS, extra: 1.0)
        m.sideGlass = l.add(color: Vec3(1, 1, 1), alpha: 0.06, roughness: 0.05, uvScale: 1.3, flags: MATERIAL_FLAG_GLASS, extra: 0.7)
        m.screen = l.add(color: Vec3(0.03, 0.03, 0.03), roughness: 0.25, emissive: Vec3(0.75, 0.75, 0.75),
                         flags: MATERIAL_FLAG_DECAL_ALBEDO | MATERIAL_FLAG_DECAL_EMISSIVE)
        m.domeLamp = l.add(color: Vec3(0.8, 0.8, 0.78), roughness: 0.5)
        m.seat = l.add(color: Vec3(0.035, 0.05, 0.085), roughness: 1.2, layer: .noise, uvScale: 14)
        m.white = l.add(color: Vec3(0.85, 0.85, 0.83), roughness: 0.45)
        m.lamps = CabLamp.allCases.map { lamp in
            l.add(color: lamp.color * 0.07 + Vec3(repeating: 0.012), roughness: 0.3,
                  flags: MATERIAL_FLAG_DECAL_ALBEDO | MATERIAL_FLAG_DECAL_EMISSIVE)
        }
    }

    // MARK: Helpers

    /// Lathe profiles revolve around local y; this turns them so their axis follows the frame's z.
    private func alongZ(_ frame: Mat4) -> Mat4 { frame * Mat4.rotationX(.pi / 2) }

    private func addNode(_ builder: MeshBuilder, base: Mat4, motion: CabNodeMotion, control: CabControlID? = nil,
                         instruments: CabInstruments? = nil, label: String) -> Int {
        guard let mesh = renderer.makeMesh(builder.build(), label: "cab.\(label)") else { return -1 }
        nodes.append(CabNode(mesh: mesh, base: base, motion: motion, control: control, instruments: instruments))
        return nodes.count - 1
    }

    private func screw(_ frame: Mat4, at p: Vec2) {
        mb.material = m.steel
        mb.transformed(alongZ(frame * .translation(p.x, p.y, 0))) {
            mb.cylinder(radius: 0.0032, height: 0.0034, segments: 8, bevel: 0.0008, capBottom: false)
        }
    }

    /// Engraved faceplate lying on a surface frame, with a screw in each corner.
    private func plate(_ frame: Mat4, center: Vec2, size: Vec2, items: [PlateItem], label: String, screws: Bool = true) {
        let texture = art.faceplate(size: size, items: items, label: label)
        mb.material = m.satinBlack
        mb.transformed(frame * .translation(center.x, center.y, 0)) {
            mb.extrude(MeshBuilder.roundedRect(width: size.x, height: size.y, radius: 0.006), height: 0.0024, bevel: 0.0007,
                       topUV: .fit, topMaterial: m.plate, topTexture: texture)
        }
        if screws {
            let inset: Float = 0.009
            for sx in [Float(-1), 1] {
                for sy in [Float(-1), 1] {
                    screw(frame, at: center + Vec2(sx * (size.x / 2 - inset), sy * (size.y / 2 - inset)))
                }
            }
        }
    }

    // MARK: Shell

    private func buildShell() {
        let W = CabFrame.halfWidth, floorY = CabFrame.floorY, ceilY = CabFrame.ceilingY
        let z0 = CabFrame.frontZ, z1 = CabFrame.rearZ
        let wz = CabFrame.sideWindowZ, wy = CabFrame.sideWindowY
        let gb = CabFrame.glassBottom, gt = CabFrame.glassTop, gw = CabFrame.glassHalfWidth

        // One side built for x = +W, then mirrored.
        func side() {
            func wallRect(_ za: Float, _ zb: Float, _ ya: Float, _ yb: Float) {
                mb.quadMetric(Vec3(W, ya, za), Vec3(W, ya, zb), Vec3(W, yb, zb), Vec3(W, yb, za))
            }
            mb.material = m.wall
            mb.color = packShade(1, ao: 0.9)
            wallRect(z0, z1, floorY, wy.lowerBound)
            wallRect(wz.upperBound, z1, wy.lowerBound, ceilY)
            wallRect(wz.lowerBound, wz.upperBound, wy.upperBound, ceilY)
            // Corner post between the windscreen and the side window
            mb.material = m.pillar
            // (Fanned from the window-side corner: the outline is concave where the header meets the glass.)
            mb.fan([Vec3(W, gb.y, wz.lowerBound), Vec3(W, ceilY, wz.lowerBound), Vec3(W, ceilY, gt.x), Vec3(W, gt.y, gt.x), Vec3(W, gb.y, gb.x)],
                   uvs: [Vec2(wz.lowerBound, gb.y), Vec2(wz.lowerBound, ceilY), Vec2(gt.x, ceilY), Vec2(gt.x, gt.y), Vec2(gb.x, gb.y)])
            mb.quadMetric(Vec3(gw, gb.y, gb.x), Vec3(W, gb.y, gb.x), Vec3(W, gt.y, gt.x), Vec3(gw, gt.y, gt.x))
            mb.color = 0xFFFF_FFFF

            // Side window: rubber gasket and glass
            mb.material = m.rubber
            let zc = (wz.lowerBound + wz.upperBound) / 2, yc = (wy.lowerBound + wy.upperBound) / 2
            let zl = wz.upperBound - wz.lowerBound, yl = wy.upperBound - wy.lowerBound
            mb.box(center: Vec3(W - 0.006, wy.lowerBound, zc), size: Vec3(0.03, 0.035, zl + 0.035), bevel: 0.006)
            mb.box(center: Vec3(W - 0.006, wy.upperBound, zc), size: Vec3(0.03, 0.035, zl + 0.035), bevel: 0.006)
            mb.box(center: Vec3(W - 0.006, yc, wz.lowerBound), size: Vec3(0.03, yl + 0.035, 0.035), bevel: 0.006)
            mb.box(center: Vec3(W - 0.006, yc, wz.upperBound), size: Vec3(0.03, yl + 0.035, 0.035), bevel: 0.006)
            mb.with(material: m.sideGlass, pass: .transparent) {
                mb.quadMetric(Vec3(W + 0.015, wy.lowerBound, wz.lowerBound), Vec3(W + 0.015, wy.lowerBound, wz.upperBound),
                              Vec3(W + 0.015, wy.upperBound, wz.upperBound), Vec3(W + 0.015, wy.upperBound, wz.lowerBound))
            }

            // Grab handle on the corner post
            mb.material = m.chrome
            let hx = W - 0.055, hz: Float = 0.80
            mb.tube([Vec3(W - 0.005, 2.30, hz), Vec3(hx, 2.30, hz), Vec3(hx, 2.34, hz), Vec3(hx, 2.80, hz), Vec3(hx, 2.84, hz), Vec3(W - 0.005, 2.84, hz)],
                    radius: 0.011, sides: 8)

            // Side console behind the desk
            mb.material = m.deskSurface
            mb.box(min: Vec3(W - 0.27, floorY, 1.33), max: Vec3(W, 1.93, 2.16), bevel: 0.014)
        }
        side()
        mb.transformed(.scale(Vec3(-1, 1, 1))) { side() }

        // Floor, ceiling, header, rear wall
        mb.material = m.floor
        mb.quadMetric(Vec3(-W, floorY, z1), Vec3(W, floorY, z1), Vec3(W, floorY, z0), Vec3(-W, floorY, z0))
        mb.material = m.ceiling
        mb.quadMetric(Vec3(-W, ceilY, CabFrame.glassTop.x), Vec3(W, ceilY, CabFrame.glassTop.x), Vec3(W, ceilY, z1), Vec3(-W, ceilY, z1))
        mb.material = m.pillar
        mb.quadMetric(Vec3(-W, gt.y, gt.x), Vec3(W, gt.y, gt.x), Vec3(W, ceilY, gt.x), Vec3(-W, ceilY, gt.x))
        mb.material = m.wall
        mb.color = packShade(1, ao: 0.85)
        mb.quadMetric(Vec3(W, floorY, z1), Vec3(-W, floorY, z1), Vec3(-W, ceilY, z1), Vec3(W, ceilY, z1))
        mb.color = 0xFFFF_FFFF

        // Door to the saloon
        mb.material = m.darkPaint
        mb.box(min: Vec3(-0.40, floorY, z1 - 0.035), max: Vec3(0.40, 3.14, z1), bevel: 0.01)
        mb.material = m.satinBlack
        mb.box(min: Vec3(-0.27, 2.25, z1 - 0.042), max: Vec3(0.27, 2.95, z1 - 0.03), bevel: 0.006)
        mb.material = m.chrome
        mb.tube([Vec3(0.31, 2.02, z1 - 0.035), Vec3(0.31, 2.02, z1 - 0.085), Vec3(0.31, 2.20, z1 - 0.085), Vec3(0.31, 2.20, z1 - 0.035)], radius: 0.009, sides: 8)

        // Windscreen gasket, glass and the wiper resting outside
        let g = CabFrame.glass
        let hh = CabFrame.glassHalfHeight
        mb.transformed(g) {
            mb.material = m.rubber
            mb.box(center: Vec3(0, -hh, 0.004), size: Vec3(gw * 2 + 0.05, 0.04, 0.03), bevel: 0.007)
            mb.box(center: Vec3(0, hh, 0.004), size: Vec3(gw * 2 + 0.05, 0.04, 0.03), bevel: 0.007)
            mb.box(center: Vec3(-gw, 0, 0.004), size: Vec3(0.04, hh * 2 + 0.05, 0.03), bevel: 0.007)
            mb.box(center: Vec3(gw, 0, 0.004), size: Vec3(0.04, hh * 2 + 0.05, 0.03), bevel: 0.007)
            mb.with(material: m.windscreen, pass: .transparent) {
                mb.quadMetric(Vec3(-gw, -hh, -0.012), Vec3(gw, -hh, -0.012), Vec3(gw, hh, -0.012), Vec3(-gw, hh, -0.012))
            }
            // Wiper
            mb.material = m.satinBlack
            mb.box(center: Vec3(-0.12, -hh + 0.085, -0.04), size: Vec3(0.92, 0.022, 0.016), bevel: 0.004)
            mb.transformed(.translation(0.36, -hh + 0.02, -0.045) * .rotationZ(radians(8))) {
                mb.box(center: Vec3(-0.25, 0.03, 0), size: Vec3(0.52, 0.016, 0.012), bevel: 0.003)
            }
        }

        // Roller blind housing under the header
        mb.material = m.satinBlack
        mb.cylinder(from: Vec3(-0.9, gt.y - 0.03, gt.x + 0.045), to: Vec3(0.9, gt.y - 0.03, gt.x + 0.045), radius: 0.028, segments: 12, bevel: 0.004)

        // Ceiling lamp
        mb.transformed(.translation(CabFrame.lampPosition.x, ceilY, CabFrame.lampPosition.z) * .rotationX(.pi)) {
            mb.material = m.white
            mb.cylinder(radius: 0.10, height: 0.022, segments: 28, bevel: 0.006, capBottom: false)
            mb.material = m.domeLamp
            mb.transformed(.translation(0, 0.022, 0)) { mb.cylinder(radius: 0.082, height: 0.004, segments: 28, capBottom: false) }
        }

        // Driver's seat (only seen when looking down or back)
        mb.material = m.seat
        mb.box(center: Vec3(0, 1.66, 1.98), size: Vec3(0.50, 0.10, 0.46), bevel: 0.03)
        mb.box(center: Vec3(0, 2.05, 2.26), size: Vec3(0.48, 0.74, 0.09), bevel: 0.03)
        mb.material = m.satinBlack
        mb.cylinder(from: Vec3(0, floorY, 2.0), to: Vec3(0, 1.61, 2.0), radius: 0.045, segments: 12)
    }

    // MARK: Desk

    private func buildDesk() {
        let W = CabFrame.halfWidth
        let n = CabFrame.deskNear, f = CabFrame.deskFar
        let pts: [Vec2] = [
            Vec2(0.36, 1.15), Vec2(0.60, 1.15), Vec2(0.60, 1.78), Vec2(n.x - 0.03, 1.80), Vec2(n.x + 0.03, 1.84),
            Vec2(n.x + 0.03, n.y - 0.03), Vec2(n.x, n.y), Vec2(f.x, f.y), Vec2(0.44, 2.01), Vec2(0.36, 2.01)
        ]
        var profile = Profile(pts, closed: true)
        profile.smoothCos = 0.5
        profile.segmentMaterials = [m.darkPaint, m.darkPaint, m.darkPaint, m.rubber, m.rubber, m.rubber,
                                    m.deskSurface, m.dashMat, m.dashMat, m.darkPaint]
        // Profile x runs along +z and the sweep travels along +x.
        let frames = [SweepFrame(origin: Vec3(-W, 0, 0), right: Vec3(0, 0, 1), up: Vec3(0, 1, 0), v: 0),
                      SweepFrame(origin: Vec3(W, 0, 0), right: Vec3(0, 0, 1), up: Vec3(0, 1, 0), v: 2 * W)]
        mb.sweep(profile, frames: frames)
    }

    // MARK: Binnacle

    private func buildBinnacle() {
        let fb = CabFrame.faceBottom, ft = CabFrame.faceTop
        let pts: [Vec2] = [Vec2(0.50, 2.01), fb, ft, Vec2(ft.x + 0.025, ft.y + 0.022), Vec2(ft.x, ft.y + 0.035), Vec2(0.52, 2.22)]
        var profile = Profile(pts, closed: true)
        profile.smoothCos = 0.55
        profile.segmentMaterials = [m.darkPaint, m.satinBlack, m.rubber, m.rubber, m.dashMat, m.dashMat]
        let right = Vec3(0, 0, 1), up = Vec3(0, 1, 0)
        for index in [-1, 0, 1] {
            let x0: Float = index == 0 ? -CabFrame.podHalfWidth : (index < 0 ? -CabFrame.podWidth : 0)
            let x1: Float = index == 0 ? CabFrame.podHalfWidth : (index < 0 ? 0 : CabFrame.podWidth)
            mb.transformed(CabFrame.pod(index)) {
                mb.sweep(profile, frames: [SweepFrame(origin: Vec3(x0, 0, 0), right: right, up: up, v: 0),
                                           SweepFrame(origin: Vec3(x1, 0, 0), right: right, up: up, v: x1 - x0)],
                         capStart: true, capEnd: true)
            }
        }
        buildGauges()
        buildAnnunciator()
        buildScreens()
    }

    /// One dial with its needles. It goes into `gb`, the mesh of the dials, and not into the cab's own: the
    /// three dials are drawn only when the instruments are set to them.
    private func gauge(_ gb: MeshBuilder, center: Vec2, dialRadius: Float, texture: TextureID, needles specs: [(CabNeedle, UInt16, Float)]) {
        let frame = CabFrame.face(0) * Mat4.translation(center.x, center.y, 0)
        let ro = dialRadius + 0.011
        // Bezel
        gb.material = m.satinBlack
        var bezel = Profile([Vec2(ro, 0), Vec2(ro, 0.012), Vec2(ro - 0.004, 0.017), Vec2(dialRadius + 0.002, 0.017),
                             Vec2(dialRadius, 0.013), Vec2(dialRadius, 0.001)])
        bezel.smoothCos = 0.6
        gb.transformed(alongZ(frame)) { gb.lathe(bezel, segments: 48) }
        gb.material = m.chrome
        gb.transformed(alongZ(frame * .translation(0, 0, 0.0165))) { gb.torus(majorRadius: ro - 0.0035, minorRadius: 0.0014, segments: 48, sides: 6) }
        // Face, standing a millimetre proud of the panel behind it: at the same height the two surfaces fight
        // for the depth buffer and patches of the dial drop out.
        gb.with(material: m.dialFace, texture: texture) {
            gb.transformed(frame * .translation(0, 0, 0.0026)) { gb.disc(radius: dialRadius, segments: 48) }
        }
        // Needles
        for (i, spec) in specs.enumerated() {
            let nb = MeshBuilder()
            let height = 0.0045 + Float(i) * 0.0022
            let tip = dialRadius * 0.86, tail = dialRadius * 0.20
            nb.material = spec.1
            nb.fan([Vec3(-0.0026, -tail, height), Vec3(0.0026, -tail, height), Vec3(0.0009, tip, height), Vec3(-0.0009, tip, height)])
            nb.material = m.satinBlack
            nb.transformed(Mat4.translation(0, 0, 0.002) * Mat4.rotationX(.pi / 2)) {
                nb.cylinder(radius: dialRadius * 0.135 * spec.2, height: height + 0.0015, segments: 20, bevel: 0.001, capBottom: false)
            }
            let index = addNode(nb, base: frame, motion: .rotateZ, instruments: .dials, label: "needle\(spec.0.rawValue)")
            needles[spec.0.rawValue] = index
        }
        // Glass
        gb.with(material: m.gaugeGlass, pass: .transparent) {
            gb.transformed(frame * .translation(0, 0, 0.0135)) { gb.disc(radius: dialRadius + 0.001, segments: 40, uvFit: false) }
        }
    }

    /// The instruments in the middle of the desk, in both their forms: the display that draws them, and the
    /// three dials. `Cab` draws one or the other.
    private func buildGauges() {
        // Inset panel behind the instruments
        mb.material = m.satinBlack
        mb.transformed(CabFrame.face(0)) {
            mb.extrude(MeshBuilder.roundedRect(width: 0.50, height: CabFrame.faceHeight - 0.02, radius: 0.012), height: 0.0015, bevel: 0.0006)
        }
        let gb = MeshBuilder()
        gauge(gb, center: Vec2(0, -0.016), dialRadius: 0.062, texture: art.speedometerDial(), needles: [(.speed, m.needleRed, 1)])
        gauge(gb, center: Vec2(-0.165, -0.022), dialRadius: 0.043, texture: art.pressureDial(),
              needles: [(.brakeCylinder, m.needleWhite, 1), (.mainReservoir, m.needleRed, 0.8)])
        gauge(gb, center: Vec2(0.165, -0.022), dialRadius: 0.043, texture: art.ammeterDial(), needles: [(.current, m.needleWhite, 1)])
        _ = addNode(gb, base: .identity, motion: .translateZ, instruments: .dials, label: "dials")

        let (id, texture) = art.makeScreen(width: Int(CabDash.size.width), height: Int(CabDash.size.height), scale: CabDash.scale, label: "screen.dash")
        dashScreen = texture
        display(.instrumentDisplay, frame: CabFrame.face(0) * Mat4.translation(CabFrame.dashCenter.x, CabFrame.dashCenter.y, 0),
                size: CabFrame.dashSize, border: 0.012, texture: id, instruments: .digital, legend: "INSTRUMENTS")
    }

    /// A display: its bezel, its picture and its glass, as one part of its own, so that it lights up under
    /// the pointer like any other control and can be picked by its glass.
    private func display(_ id: CabControlID, frame: Mat4, size: Vec2, border: Float = 0.015, texture: TextureID,
                         instruments: CabInstruments? = nil, legend: String) {
        let w = size.x, h = size.y
        let nb = MeshBuilder()
        nb.material = m.satinBlack
        nb.extrude(MeshBuilder.roundedRect(width: w + border * 2, height: h + border * 2, radius: 0.01), height: 0.007, bevel: 0.002)
        nb.with(material: m.screen, texture: texture) {
            nb.decal(origin: Vec3(-w / 2, -h / 2, 0.0074), right: Vec3(w, 0, 0), up: Vec3(0, h, 0))
        }
        nb.with(material: m.gaugeGlass, pass: .transparent) {
            nb.quadMetric(Vec3(-w / 2, -h / 2, 0.0082), Vec3(w / 2, -h / 2, 0.0082), Vec3(w / 2, h / 2, 0.0082), Vec3(-w / 2, h / 2, 0.0082))
        }
        let node = addNode(nb, base: frame, motion: .translateZ, control: id, instruments: instruments, label: "display\(id.rawValue)")
        controls.append(CabControl(id: id, node: node, kind: .display(size: size), hitCenter: Vec3(0, 0, 0.0082),
                                   hitRadius: simd_length(size) / 2, legend: legend))
    }

    private func buildAnnunciator() {
        let lamps = CabLamp.allCases
        let frame = CabFrame.face(0) * Mat4.translation(0, 0.082, 0)
        // The strip is as wide as the instrument display under it, however many lamps share it.
        let total: Float = 0.444, cellH: Float = 0.0225, gap: Float = 0.004
        let cellW = (total - Float(lamps.count - 1) * gap) / Float(lamps.count)
        let texture = art.annunciatorStrip(lamps.map(\.legend), cellAspect: cellW / cellH)
        mb.material = m.satinBlack
        mb.transformed(frame) {
            mb.extrude(MeshBuilder.roundedRect(width: total + 0.016, height: cellH + 0.012, radius: 0.004), height: 0.005, bevel: 0.001)
        }
        for (i, _) in lamps.enumerated() {
            let x = -total / 2 + Float(i) * (cellW + gap)
            let u0 = Float(i) / Float(lamps.count), u1 = Float(i + 1) / Float(lamps.count)
            mb.with(material: m.lamps[i], texture: texture) {
                mb.transformed(frame) {
                    mb.decal(origin: Vec3(x, -cellH / 2, 0.0056), right: Vec3(cellW, 0, 0), up: Vec3(0, cellH, 0),
                             uvMin: Vec2(u0, 0), uvMax: Vec2(u1, 1))
                }
            }
        }
    }

    private func buildScreens() {
        let w = CabFrame.screenSize.x
        for index in [-1, 1] {
            let frame = CabFrame.face(index)
            let (id, texture) = art.makeScreen(width: Int(CabPages.size.width), height: Int(CabPages.size.height), scale: CabPages.scale,
                                               label: index < 0 ? "screen.doors" : "screen.info")
            if index < 0 { doorScreen = texture } else { infoScreen = texture }
            display(index < 0 ? .technicalDisplay : .serviceDisplay, frame: frame, size: CabFrame.screenSize, texture: id,
                    legend: index < 0 ? "ÉCRAN TECHNIQUE" : "ÉCRAN DE SERVICE")
            // Page keys on the side of the display nearest the driver's line of sight: upper for the previous
            // page, lower for the next.
            let x = -Float(index) * (w / 2 + 0.031)
            softKey(index < 0 ? .technicalPrevious : .servicePrevious, frame: frame, at: Vec2(x, 0.019), legend: "PAGE −")
            softKey(index < 0 ? .technicalNext : .serviceNext, frame: frame, at: Vec2(x, -0.019), legend: "PAGE +")
        }
    }

    /// Small backlit key standing on a binnacle face.
    private func softKey(_ id: CabControlID, frame: Mat4, at p: Vec2, legend: String) {
        let base = frame * Mat4.translation(p.x, p.y, 0)
        mb.material = m.satinBlack
        mb.transformed(base) {
            mb.extrude(MeshBuilder.roundedRect(width: 0.022, height: 0.022, radius: 0.004), height: 0.0045, bevel: 0.0012)
        }
        let cap = library.add(color: Vec3(0.05, 0.05, 0.048), roughness: 0.45)
        m.buttonCaps[id] = cap
        let nb = MeshBuilder()
        nb.material = cap
        nb.transformed(.translation(0, 0, 0.003)) {
            nb.extrude(MeshBuilder.roundedRect(width: 0.016, height: 0.016, radius: 0.003), height: 0.005, bevel: 0.0012)
        }
        let node = addNode(nb, base: base, motion: .translateZ, control: id, label: "key\(id.rawValue)")
        controls.append(CabControl(id: id, node: node, kind: .momentary, hitCenter: Vec3(0, 0, 0.006), hitRadius: 0.013, legend: legend))
    }

    // MARK: Desk controls

    private func pushButton(_ id: CabControlID, at p: Vec2, size: Float = 0.030, unlit: Vec3, legend: String) {
        let frame = CabFrame.desk * Mat4.translation(p.x, p.y, 0.0024)
        mb.material = m.satinBlack
        mb.transformed(frame) {
            mb.extrude(MeshBuilder.roundedRect(width: size + 0.012, height: size + 0.012, radius: 0.006), height: 0.0065, bevel: 0.0018)
        }
        let cap = library.add(color: unlit, roughness: 0.32)
        m.buttonCaps[id] = cap
        let nb = MeshBuilder()
        nb.material = cap
        nb.transformed(.translation(0, 0, 0.004)) {
            nb.extrude(MeshBuilder.roundedRect(width: size, height: size, radius: 0.004), height: 0.0075, bevel: 0.0018)
        }
        let node = addNode(nb, base: frame, motion: .translateZ, control: id, label: "button\(id.rawValue)")
        controls.append(CabControl(id: id, node: node, kind: .momentary, hitCenter: Vec3(0, 0, 0.008), hitRadius: size * 0.78, legend: legend))
    }

    private func roundButton(_ id: CabControlID, at p: Vec2, radius: Float, color: Vec3, legend: String) {
        let frame = CabFrame.desk * Mat4.translation(p.x, p.y, 0.0024)
        mb.material = m.chrome
        var ring = Profile([Vec2(radius + 0.007, 0), Vec2(radius + 0.007, 0.006), Vec2(radius + 0.004, 0.009), Vec2(radius + 0.001, 0.009), Vec2(radius + 0.001, 0.002)])
        ring.smoothCos = 0.6
        mb.transformed(alongZ(frame)) { mb.lathe(ring, segments: 36) }
        let cap = library.add(color: color, roughness: 0.38)
        m.buttonCaps[id] = cap
        let nb = MeshBuilder()
        nb.material = cap
        var dome = Profile([Vec2(radius, 0.002), Vec2(radius, 0.011), Vec2(radius * 0.86, 0.0145), Vec2(radius * 0.5, 0.0165), Vec2(0, 0.017)])
        dome.smoothCos = 0.3
        nb.transformed(Mat4.rotationX(.pi / 2)) { nb.lathe(dome, segments: 32) }
        let node = addNode(nb, base: frame, motion: .translateZ, control: id, label: "button\(id.rawValue)")
        controls.append(CabControl(id: id, node: node, kind: .momentary, hitCenter: Vec3(0, 0, 0.01), hitRadius: radius * 1.25, legend: legend))
    }

    /// Selector switch with a winged knob. `angles` are in degrees clockwise from "straight ahead".
    private func rotarySwitch(_ id: CabControlID, at p: Vec2, angles: [Float], legend: String, large: Bool = false) {
        let frame = CabFrame.desk * Mat4.translation(p.x, p.y, 0.0024)
        let r: Float = large ? 0.024 : 0.0165
        mb.material = m.chrome
        var collar = Profile([Vec2(r + 0.004, 0), Vec2(r + 0.004, 0.004), Vec2(r + 0.001, 0.0065), Vec2(r - 0.003, 0.0065)])
        collar.smoothCos = 0.5
        mb.transformed(alongZ(frame)) { mb.lathe(collar, segments: 32) }

        let nb = MeshBuilder()
        nb.material = large ? m.satinBlack : m.handle
        var body = Profile([Vec2(r - 0.003, 0.004), Vec2(r - 0.003, 0.016), Vec2(r - 0.005, 0.019), Vec2(0, 0.019)])
        body.smoothCos = 0.5
        nb.transformed(Mat4.rotationX(.pi / 2)) { nb.lathe(body, segments: 28) }
        if large {
            // Key-style handle
            nb.material = m.redKey
            nb.box(center: Vec3(0, 0.012, 0.028), size: Vec3(0.017, 0.074, 0.02), bevel: 0.004)
            nb.material = m.white
            nb.box(center: Vec3(0, 0.036, 0.0385), size: Vec3(0.004, 0.02, 0.0012))
        } else {
            nb.box(center: Vec3(0, 0.002, 0.025), size: Vec3(0.0085, 0.036, 0.014), bevel: 0.0025)
            nb.material = m.white
            nb.box(center: Vec3(0, 0.011, 0.0323), size: Vec3(0.0022, 0.014, 0.0008))
        }
        let node = addNode(nb, base: frame, motion: .rotateZ, control: id, label: "switch\(id.rawValue)")
        controls.append(CabControl(id: id, node: node, kind: .rotary(angles: angles.map { radians($0) }),
                                   hitCenter: Vec3(0, 0, 0.02), hitRadius: large ? 0.045 : 0.03, legend: legend))
    }

    private func buildManipulator(at p: Vec2) {
        // Curved housing concentric with the lever pivot, which sits a little below the desk surface.
        let pivotDepth: Float = 0.02, radius: Float = 0.075, halfWidth: Float = 0.055, slot: Float = 0.008
        let frame = CabFrame.desk * Mat4.translation(p.x, p.y, -pivotDepth + 0.0024)
        let maxAngle = acos(pivotDepth / radius)
        let arcLength = 2 * maxAngle * radius

        // Engraved scale on the unrolled housing: y = arc distance from neutral, forward positive.
        var items: [PlateItem] = []
        let notchLabels: [(Int, String)] = [(4, "T4"), (3, "T3"), (2, "T2"), (1, "T1"), (0, "0"), (-1, "F1"), (-2, "F2"), (-3, "F3"), (-4, "F4"), (-5, "F5"), (-6, "FU")]
        for (notch, label) in notchLabels {
            let y = radius * CabGeometry.leverAngle(forNotch: Float(notch))
            let color: UInt32 = notch == -6 ? 0xF24A2F : (notch == 0 ? 0xFFFFFF : (notch > 0 ? 0xE9E9E6 : 0xF2C200))
            items.append(.line(from: Vec2(-0.02, y), to: Vec2(-0.011, y), width: 0.0011, color: color))
            items.append(.line(from: Vec2(0.011, y), to: Vec2(0.02, y), width: 0.0011, color: color))
            items.append(.text(label, at: Vec2(0.036, y), height: 0.0062, color: color))
        }
        items.append(.text("TRACTION", at: Vec2(-0.037, radius * radians(18)), height: 0.0042))
        items.append(.text("FREINAGE", at: Vec2(-0.037, radius * radians(-18)), height: 0.0042, color: 0xF2C200))
        let scale = art.faceplate(size: Vec2(halfWidth * 2, arcLength), items: items, pixelsPerMetre: 4200, label: "manipulator")

        mb.transformed(frame) {
            let steps = 28
            // Two curved strips either side of the slot
            for (xa, xb) in [(-halfWidth, -slot), (slot, halfWidth)] {
                mb.with(material: m.plate, texture: scale) {
                    var left: [UInt32] = [], right: [UInt32] = []
                    for i in 0...steps {
                        let a = -maxAngle + 2 * maxAngle * Float(i) / Float(steps)
                        let nrm = Vec3(0, sin(a), cos(a))
                        let v = 1 - Float(i) / Float(steps)
                        left.append(mb.vertex(Vec3(xa, 0, 0) + nrm * radius, nrm, Vec2((xa + halfWidth) / (2 * halfWidth), v)))
                        right.append(mb.vertex(Vec3(xb, 0, 0) + nrm * radius, nrm, Vec2((xb + halfWidth) / (2 * halfWidth), v)))
                    }
                    for i in 0..<steps { mb.quad(left[i], right[i], right[i + 1], left[i + 1]) }
                }
            }
            // Slot floor and walls
            mb.material = m.rubber
            var floorL: [UInt32] = [], floorR: [UInt32] = []
            for i in 0...steps {
                let a = -maxAngle + 2 * maxAngle * Float(i) / Float(steps)
                let nrm = Vec3(0, sin(a), cos(a))
                floorL.append(mb.vertex(Vec3(-slot, 0, 0) + nrm * (radius - 0.006), nrm, Vec2(0, Float(i))))
                floorR.append(mb.vertex(Vec3(slot, 0, 0) + nrm * (radius - 0.006), nrm, Vec2(1, Float(i))))
            }
            for i in 0..<steps { mb.quad(floorL[i], floorR[i], floorR[i + 1], floorL[i + 1]) }
            for sx in [Float(-1), 1] {
                var top: [UInt32] = [], bottom: [UInt32] = []
                for i in 0...steps {
                    let a = -maxAngle + 2 * maxAngle * Float(i) / Float(steps)
                    let radial = Vec3(0, sin(a), cos(a))
                    top.append(mb.vertex(Vec3(sx * slot, 0, 0) + radial * radius, Vec3(-sx, 0, 0), Vec2(0, Float(i))))
                    bottom.append(mb.vertex(Vec3(sx * slot, 0, 0) + radial * (radius - 0.006), Vec3(-sx, 0, 0), Vec2(1, Float(i))))
                }
                for i in 0..<steps {
                    if sx > 0 { mb.quad(bottom[i], top[i], top[i + 1], bottom[i + 1]) } else { mb.quad(top[i], bottom[i], bottom[i + 1], top[i + 1]) }
                }
            }
            // End cheeks
            mb.material = m.satinBlack
            for sx in [Float(-1), 1] {
                var ring: [Vec3] = []
                for i in 0...steps {
                    let a = -maxAngle + 2 * maxAngle * Float(i) / Float(steps)
                    ring.append(Vec3(sx * halfWidth, sin(a) * radius, cos(a) * radius))
                }
                let hub = mb.vertex(Vec3(sx * halfWidth, 0, pivotDepth), Vec3(sx, 0, 0), .zero)
                let ids = ring.map { mb.vertex($0, Vec3(sx, 0, 0), Vec2($0.y, $0.z)) }
                for i in 0..<steps {
                    if sx > 0 { mb.tri(hub, ids[i + 1], ids[i]) } else { mb.tri(hub, ids[i], ids[i + 1]) }
                }
            }
        }

        // Lever. Its handle stands 135 mm over the pivot and no higher: the technical display is behind it,
        // seen from the driver's seat, and a taller lever hides the foot of that display.
        let grip: Float = 0.135
        let nb = MeshBuilder()
        nb.material = m.steel
        nb.cylinder(from: Vec3(0, 0, 0.03), to: Vec3(0, 0, grip - 0.006), radius: 0.0082, segments: 14, capBottom: false, capTop: false)
        nb.material = m.satinBlack
        nb.transformed(Mat4.translation(0, 0, radius + 0.001) * Mat4.rotationX(.pi / 2)) {
            var guardProfile = Profile([Vec2(0.0082, 0.007), Vec2(0.017, 0.004), Vec2(0.019, 0), Vec2(0.0082, 0)])
            guardProfile.smoothCos = 0.3
            nb.lathe(guardProfile, segments: 20)
        }
        nb.material = m.steel
        nb.sphere(center: Vec3(0, 0, grip), radius: 0.0155, segments: 16, rings: 10)
        nb.material = m.handle
        nb.transformed(Mat4.translation(-0.06, 0, grip) * Mat4.rotationZ(-.pi / 2)) {
            nb.capsule(radius: 0.0185, height: 0.12, segments: 18, rings: 6)
        }
        nb.material = m.accent
        for sx in [Float(-1), 1] {
            nb.transformed(Mat4.translation(sx * 0.036, 0, grip) * Mat4.rotationZ(-.pi / 2)) {
                nb.transformed(.translation(0, -0.0035, 0)) { nb.cylinder(radius: 0.0192, height: 0.007, segments: 18, capBottom: false, capTop: false) }
            }
        }
        let node = addNode(nb, base: frame, motion: .rotateX, control: .manipulator, label: "lever")
        controls.append(CabControl(id: .manipulator, node: node, kind: .lever, hitCenter: Vec3(0, 0, grip - 0.015), hitRadius: 0.07, legend: "MANIPULATEUR"))
    }

    private func buildEmergency(at p: Vec2) {
        let frame = CabFrame.desk * Mat4.translation(p.x, p.y, 0)
        mb.material = m.satinBlack
        mb.transformed(frame) {
            mb.extrude(MeshBuilder.circle(radius: 0.058, segments: 40), height: 0.003, bevel: 0.0008, topUV: .fit, topMaterial: m.decal, topTexture: art.emergencyRing(), smoothCos: -1)
        }
        mb.material = m.satinBlack
        mb.transformed(alongZ(frame * .translation(0, 0, 0.003))) { mb.cylinder(radius: 0.023, height: 0.012, segments: 28, bevel: 0.002, capBottom: false) }
        let nb = MeshBuilder()
        nb.material = m.red
        var cap = Profile([Vec2(0.014, 0.010), Vec2(0.014, 0.022), Vec2(0.031, 0.024), Vec2(0.0325, 0.029), Vec2(0.029, 0.036), Vec2(0.018, 0.0415), Vec2(0, 0.043)])
        cap.smoothCos = 0.2
        nb.transformed(Mat4.rotationX(.pi / 2)) { nb.lathe(cap, segments: 36) }
        let node = addNode(nb, base: frame, motion: .translateZ, control: .emergency, label: "mushroom")
        controls.append(CabControl(id: .emergency, node: node, kind: .mushroom, hitCenter: Vec3(0, 0, 0.03), hitRadius: 0.045, legend: "ARRÊT D'URGENCE"))
    }

    private func buildDeskControls() {
        let desk = CabFrame.desk

        // Traction / braking controller. It stands in the near half of its plate: the technical display is
        // behind it, seen from the driver's seat, and further up the desk its handle would hide the foot of
        // that display.
        let manip = Vec2(-0.50, 0.225)
        plate(desk, center: manip, size: Vec2(0.20, 0.36), items: [
            .text("TRACTION · FREINAGE", at: Vec2(0, 0.166), height: 0.0052),
            .frame(center: Vec2(0, -0.026), size: Vec2(0.132, 0.27), radius: 0.008)
        ], label: "traction")
        buildManipulator(at: manip + Vec2(0, -0.04))

        // Reverser and horn
        plate(desk, center: Vec2(-0.75, 0.225), size: Vec2(0.20, 0.36), items: [
            .text("INVERSEUR", at: Vec2(0, 0.163), height: 0.0052),
            .text("AR", at: Vec2(-0.052, 0.112), height: 0.0062),
            .text("N", at: Vec2(0, 0.128), height: 0.0062),
            .text("AV", at: Vec2(0.052, 0.112), height: 0.0062),
            .arc(center: Vec2(0, 0.05), radius: 0.058, fromDegrees: -42, toDegrees: 42),
            .line(from: Vec2(-0.08, -0.025), to: Vec2(0.08, -0.025)),
            .text("AVERTISSEUR", at: Vec2(0, -0.155), height: 0.0052)
        ], label: "reverser")
        rotarySwitch(.reverser, at: Vec2(-0.75, 0.275), angles: [-42, 0, 42], legend: "INVERSEUR", large: true)
        roundButton(.horn, at: Vec2(-0.75, 0.13), radius: 0.021, color: Vec3(0.03, 0.03, 0.032), legend: "AVERTISSEUR")

        // Driving mode
        plate(desk, center: Vec2(0, 0.315), size: Vec2(0.46, 0.20), items: [
            .text("VIGILANCE", at: Vec2(-0.15, -0.072), height: 0.0052),
            .text("DÉPART", at: Vec2(0, -0.072), height: 0.0052),
            .text("CONDUITE", at: Vec2(0.15, -0.072), height: 0.0052),
            // Far enough round the knob that it never hides the legend it points at from the driver's seat.
            .text("CM", at: Vec2(0.102, 0.0535), height: 0.006),
            .text("PA", at: Vec2(0.15, 0.072), height: 0.006),
            .text("CA", at: Vec2(0.198, 0.0535), height: 0.006),
            .arc(center: Vec2(0.15, 0.0), radius: 0.036, fromDegrees: -42, toDegrees: 42),
            .line(from: Vec2(-0.075, -0.085), to: Vec2(-0.075, 0.07)),
            .line(from: Vec2(0.075, -0.085), to: Vec2(0.075, 0.07))
        ], label: "mode")
        pushButton(.vigilance, at: Vec2(-0.15, 0.32), size: 0.034, unlit: Vec3(0.02, 0.05, 0.16), legend: "VIGILANCE")
        pushButton(.depart, at: Vec2(0, 0.32), size: 0.034, unlit: Vec3(0.32, 0.32, 0.30), legend: "DÉPART")
        rotarySwitch(.modeSelector, at: Vec2(0.15, 0.315), angles: [-42, 0, 42], legend: "CONDUITE")

        // Doors and lighting
        plate(desk, center: Vec2(0.53, 0.225), size: Vec2(0.38, 0.36), items: [
            .text("PORTES", at: Vec2(0, 0.163), height: 0.0052),
            .text("OUVERTURE", at: Vec2(-0.115, 0.045), height: 0.0042),
            .text("GAUCHE", at: Vec2(-0.115, 0.036), height: 0.0042),
            .text("FERMETURE", at: Vec2(0, 0.041), height: 0.0042),
            .text("OUVERTURE", at: Vec2(0.115, 0.045), height: 0.0042),
            .text("DROITE", at: Vec2(0.115, 0.036), height: 0.0042),
            .line(from: Vec2(-0.17, 0.018), to: Vec2(0.17, 0.018)),
            .text("ÉCLAIRAGE", at: Vec2(0, 0.004), height: 0.0048),
            .text("PHARES", at: Vec2(-0.115, -0.145), height: 0.0042),
            .text("CABINE", at: Vec2(0, -0.145), height: 0.0042),
            .text("PUPITRE", at: Vec2(0.115, -0.145), height: 0.0042),
            .text("0", at: Vec2(-0.139, -0.052), height: 0.0048), .text("1", at: Vec2(-0.091, -0.052), height: 0.0048),
            .text("0", at: Vec2(-0.024, -0.052), height: 0.0048), .text("1", at: Vec2(0.024, -0.052), height: 0.0048),
            .text("0", at: Vec2(0.083, -0.062), height: 0.0048), .text("1", at: Vec2(0.115, -0.047), height: 0.0048), .text("2", at: Vec2(0.147, -0.062), height: 0.0048)
        ], label: "doors")
        pushButton(.doorOpenLeft, at: Vec2(0.415, 0.315), unlit: Vec3(0.03, 0.16, 0.05), legend: "OUVERTURE GAUCHE")
        pushButton(.doorClose, at: Vec2(0.53, 0.315), unlit: Vec3(0.22, 0.03, 0.02), legend: "FERMETURE")
        pushButton(.doorOpenRight, at: Vec2(0.645, 0.315), unlit: Vec3(0.03, 0.16, 0.05), legend: "OUVERTURE DROITE")
        rotarySwitch(.headlights, at: Vec2(0.415, 0.135), angles: [-35, 35], legend: "PHARES")
        rotarySwitch(.cabLight, at: Vec2(0.53, 0.135), angles: [-35, 35], legend: "CABINE")
        rotarySwitch(.panelLight, at: Vec2(0.645, 0.135), angles: [-45, 0, 45], legend: "PUPITRE")

        buildEmergency(at: Vec2(0.81, 0.21))

        // On the near side of the desk, before the driver: what puts the train into service, and the radio.
        // The three of the first plate stand in the order they are worked in: the service switch, the line
        // breakers, and the switch that sheds the low-voltage load, which is seen to be on 0.
        plate(desk, center: Vec2(-0.118, 0.122), size: Vec2(0.215, 0.145), items: [
            .text("0", at: Vec2(-0.094, 0.036), height: 0.0048), .text("1", at: Vec2(-0.042, 0.036), height: 0.0048),
            .text("MISE EN", at: Vec2(-0.068, -0.046), height: 0.0042),
            .text("SERVICE", at: Vec2(-0.068, -0.055), height: 0.0042),
            .line(from: Vec2(-0.034, -0.058), to: Vec2(-0.034, 0.058)),
            .text("DISJONCTEURS", at: Vec2(0, -0.050), height: 0.0042),
            .line(from: Vec2(0.034, -0.058), to: Vec2(0.034, 0.058)),
            .text("0", at: Vec2(0.042, 0.036), height: 0.0048), .text("1", at: Vec2(0.094, 0.036), height: 0.0048),
            .text("DÉLESTAGE", at: Vec2(0.068, -0.050), height: 0.0042)
        ], label: "service")
        rotarySwitch(.serviceSwitch, at: Vec2(-0.186, 0.120), angles: [-35, 35], legend: "MISE EN SERVICE")
        pushButton(.breakers, at: Vec2(-0.118, 0.124), unlit: Vec3(0.20, 0.13, 0.02), legend: "DISJONCTEURS")
        rotarySwitch(.loadShedding, at: Vec2(-0.050, 0.120), angles: [-35, 35], legend: "DÉLESTAGE")
        plate(desk, center: Vec2(0.118, 0.122), size: Vec2(0.215, 0.145), items: [
            .text("RADIO PCC", at: Vec2(0, 0.056), height: 0.0048),
            .text("APPEL", at: Vec2(-0.068, -0.050), height: 0.0042),
            .text("ACQUIT", at: Vec2(0, -0.050), height: 0.0042),
            .text("URGENCE", at: Vec2(0.068, -0.050), height: 0.0042)
        ], label: "radio")
        pushButton(.radioCall, at: Vec2(0.050, 0.124), size: 0.028, unlit: Vec3(0.03, 0.16, 0.05), legend: "APPEL PCC")
        pushButton(.radioAcknowledge, at: Vec2(0.118, 0.124), size: 0.028, unlit: Vec3(0.20, 0.13, 0.02), legend: "ACQUIT")
        pushButton(.radioEmergency, at: Vec2(0.186, 0.124), size: 0.028, unlit: Vec3(0.22, 0.03, 0.02), legend: "URGENCE")
    }

    // MARK: Small details

    private func buildDetails() {
        // Gooseneck microphone on the right of the desk
        let base = CabFrame.desk.transformPoint(Vec3(0.86, 0.41, 0))
        mb.material = m.satinBlack
        mb.cylinder(from: base, to: base + Vec3(0, 0.012, 0), radius: 0.016, segments: 16, bevel: 0.003)
        var path: [Vec3] = []
        for i in 0...12 {
            let t = Float(i) / 12
            path.append(base + Vec3(-0.05 * t * t, 0.012 + 0.22 * t - 0.05 * t * t, 0.16 * t * t))
        }
        mb.tube(path, radius: 0.0045, sides: 8)
        if let tip = path.last {
            mb.sphere(center: tip + Vec3(-0.004, -0.004, 0.012), radius: 0.013, segments: 12, rings: 8, squashY: 0.8)
        }

        // Radio handset on the right console
        mb.material = m.satinBlack
        mb.box(center: Vec3(1.02, 1.945, 1.62), size: Vec3(0.12, 0.03, 0.26), bevel: 0.008)
        mb.material = m.handle
        mb.box(center: Vec3(1.02, 1.975, 1.62), size: Vec3(0.05, 0.03, 0.22), bevel: 0.012)
        mb.box(center: Vec3(1.02, 1.985, 1.53), size: Vec3(0.06, 0.035, 0.05), bevel: 0.012)
        mb.box(center: Vec3(1.02, 1.985, 1.71), size: Vec3(0.06, 0.035, 0.05), bevel: 0.012)

        // The number of the leading car, on a plate above the windscreen: `Cab.showCarNumber` letters it for
        // the set that works each service.
        let (texture, plate) = art.carNumberTexture()
        numberPlate = plate
        let size = CabArt.carNumberPlate.size
        mb.with(material: m.decal, texture: texture) {
            mb.decal(origin: Vec3(-size.x / 2, CabFrame.glassTop.y + 0.08, CabFrame.glassTop.x + 0.002), right: Vec3(size.x, 0, 0), up: Vec3(0, size.y, 0))
        }
    }
}

/// Geometry shared between the model and the cab's runtime behaviour.
enum CabGeometry {
    /// Lever angle in radians for a (possibly fractional) notch: +4 full power … -5 full service brake, -6 emergency.
    static func leverAngle(forNotch notch: Float) -> Float {
        if notch >= 0 { return radians(7.5) * notch }
        if notch >= -5 { return radians(6) * notch }
        return radians(-30) + radians(8) * (notch + 5)
    }

    static let notchRange: ClosedRange<Int> = -6...4
}
