//
//  Cab.swift
//  Cabine
//
//  Runtime behaviour of the driver's cab: the logical position of every control, spring animation of the
//  moving parts, lamp and display updates, and ray picking for the pointer.
//

import Foundation
import Metal
import CoreGraphics
import simd

/// What the two desk displays show. Filled in by the game every frame; redrawn only when it changes.
struct CabDisplayData: Equatable {
    var clock = "00:00:00"
    /// The line's roundel: its figure, its colour and the colour of the figure.
    var line = ""
    var lineColour: UInt32 = 0
    var lineText: UInt32 = 0xFFFFFF
    var destination = ""
    var nextStop = ""
    var distance = ""
    var departure = ""
    var delay = ""
    var delayIsLate = false
    var notch = "0"
    var limit = ""
    var mode = "CM"
    /// True while the automatic driver has the train: the mode is lit only then, so that a selector left on
    /// PA or CA does not read as a train that is driving itself.
    var automatic = false
    var message = ""
    var terminus = false
    /// The signal ahead: its aspect (nil when there is none in sight), its name and how far off it is.
    var signalAspect: SignalAspect?
    var signalName = ""
    var signalDistance = ""
    /// Under CBTC, in place of the signal: what the movement authority ends at, how far off, and whether
    /// that is near enough to be braking for.
    var cabSignalling = false
    var authorityCause = ""
    var authorityDistance = ""
    var authorityShort = false
    /// The next lower limit ahead, in km/h, and how far off it begins; empty when none is in sight.
    var nextLimit = ""
    var nextLimitDistance = ""
    /// Gradient under the train in ‰, positive uphill.
    var gradient = 0
    /// Passengers as a percentage of the places aboard.
    var load = 0

    var doorsLeftOpen: Float = 0        // 0 closed … 1 fully open
    var doorsRightOpen: Float = 0
    var doorStatus = "PORTES FERMÉES"
    var platformSide = ""
    var passengers = 0
    var boarding: Float = 0             // 0 … 1 progress of the station stop
    var atPlatform = false

    var technicalPage = TechnicalPage.doors
    var servicePage = ServicePage.service
    /// While the train is being put into service: nil once the displays are running; 0 while they are dark;
    /// 1…100 while they start, as how far they have got.
    var boot: Int?
    /// The step of putting the train into service that is in hand, and what there is to read of it (the
    /// pressure the main pipe has reached); nil for a train in service.
    var preparation: Int?
    var preparationNote = ""
    /// Counts up a few times a second, so that pages of measurements keep themselves fresh; `quickRefresh`
    /// counts faster, for the page that scrolls with the train.
    var refresh = 0
    var quickRefresh = 0

    /// The part of this the technical display depends on with its present page.
    var technicalFace: CabDisplayData {
        var face = CabDisplayData()
        face.technicalPage = technicalPage
        face.boot = boot
        face.preparation = preparation
        face.preparationNote = preparationNote
        if boot != nil || preparation != nil { return face }
        if technicalPage.isLive {
            face.refresh = refresh
        } else {
            face.doorsLeftOpen = doorsLeftOpen
            face.doorsRightOpen = doorsRightOpen
            face.doorStatus = doorStatus
            face.platformSide = platformSide
            face.passengers = passengers
            face.boarding = boarding
            face.atPlatform = atPlatform
        }
        return face
    }

    /// The part of this the service display depends on with its present page.
    var serviceFace: CabDisplayData {
        var face = CabDisplayData()
        face.servicePage = servicePage
        face.boot = boot
        if boot != nil { return face }
        if servicePage.isLive {
            face.refresh = servicePage == .profile ? quickRefresh : refresh
        } else {
            face.clock = clock
            face.line = line
            face.lineColour = lineColour
            face.lineText = lineText
            face.destination = destination
            face.nextStop = nextStop
            face.distance = distance
            face.departure = departure
            face.delay = delay
            face.delayIsLate = delayIsLate
            face.notch = notch
            face.limit = limit
            face.mode = mode
            face.automatic = automatic
            face.message = message
            face.terminus = terminus
            face.signalAspect = signalAspect
            face.signalName = signalName
            face.signalDistance = signalDistance
            face.cabSignalling = cabSignalling
            face.authorityCause = authorityCause
            face.authorityDistance = authorityDistance
            face.authorityShort = authorityShort
            face.nextLimit = nextLimit
            face.nextLimitDistance = nextLimitDistance
            face.gradient = gradient
            face.load = load
            face.passengers = passengers
        }
        return face
    }
}

@MainActor
final class Cab {
    private(set) var model: CabModel
    private let library: MaterialLibrary
    private let textures: TextureFactory

    // MARK: Control positions (written by input, read by the simulation)

    /// Detent the lever rests in: +4 full power … 0 … -5 full service brake, -6 emergency.
    var notch = 0
    /// Continuous lever position in notch units; differs from `notch` only while the lever is being dragged,
    /// or while the automatic driver holds it elsewhere.
    var leverTravel: Float = 0
    var isDraggingLever = false
    /// The detent the automatic driver holds the lever in while it has the train: nil while the lever is the
    /// driver's. `notch` stays the driver's own position, which is what the simulation is told.
    private(set) var autoNotch: Int?
    /// The detent the lever is in, whoever put it there.
    var leverNotch: Int { autoNotch ?? notch }
    /// 0 = AR (reverse), 1 = N, 2 = AV (forward)
    var reverser = 2
    /// 0 = CM (manual), 1 = PA (automatic between stations), 2 = CA (fully automatic); see `DrivingMode`
    var mode = 0
    var headlights = true
    var cabLight = false
    /// Where the service switch stands: on 1 for a train in service, on 0 for one that is stabled.
    var inService = true
    /// Where the DÉLESTAGE switch stands: on 1 with the low-voltage load shed, on 0 in ordinary service.
    var loadShedding = false
    /// 0 off, 1 dim, 2 bright
    var panelLight = 1
    var emergencyLatched = false
    /// Pages showing on the two displays.
    var technicalPage = TechnicalPage.doors
    var servicePage = ServicePage.service
    /// The form the instruments in the middle of the desk take: one display, or the three dials.
    var instruments = CabInstruments.digital
    private(set) var pressed: Set<CabControlID> = []

    // MARK: Indications (written by the simulation)

    var speedKmh: Float = 0
    var mainReservoirBar: Float = 8.6
    var brakeCylinderBar: Float = 0
    var tractionAmps: Float = 0
    var lampLevels = [Float](repeating: 0, count: CabLamp.allCases.count)
    var buttonLevels: [CabControlID: Float] = [:]
    var display = CabDisplayData()
    /// What the instrument display in the middle of the desk reads.
    var dash = CabDash.Data()
    /// Latest state of the train's systems, for the pages that show it.
    var systems: TrainSystems?
    /// The line round the train, for the pages of the service display that draw it.
    var route: RouteView?
    /// The rame's link to the control centre, for the page that shows it.
    var link: PCCLink?

    /// True while the low-voltage load is shed (DÉLESTAGE on 1 in a train that is awake). The cab's own
    /// lighting then burns at its emergency level, as the saloons' does: the ceiling lamp at a third, the
    /// instrument lighting no brighter than dim, the displays at their lowest.
    var shed = false

    var hovered: CabControlID?
    /// 0 in a dark tunnel … 1 in a brightly lit station; lamps and displays are driven harder in bright surroundings.
    var ambientLevel: Float = 0

    // MARK: Animation state

    private var springs: [Int: Spring] = [:]            // per node index
    private var needleSprings: [Spring]
    private var drawnTechnical: CabDisplayData?
    private var drawnService: CabDisplayData?
    private var drawnDash: CabDash.Data?
    /// Seconds the cab has been animated for, and when each display (technical, service, instruments) was
    /// last drawn on that clock.
    private var displayClock: Float = 0
    private var drawnAt: [Float] = [-1, -1, -1]
    private var hoverLevels: [CabControlID: Float] = [:]
    private var carNumber = ""

    /// Colours of the illuminated push buttons when lit.
    private static let buttonColors: [CabControlID: Vec3] = [
        .vigilance: Vec3(0.15, 0.4, 1.0), .depart: Vec3(1.0, 0.95, 0.85), .doorOpenLeft: Vec3(0.15, 1.0, 0.3),
        .doorOpenRight: Vec3(0.15, 1.0, 0.3), .doorClose: Vec3(1.0, 0.12, 0.05),
        .technicalPrevious: Vec3(1.0, 0.72, 0.45), .technicalNext: Vec3(1.0, 0.72, 0.45),
        .servicePrevious: Vec3(1.0, 0.72, 0.45), .serviceNext: Vec3(1.0, 0.72, 0.45),
        .radioCall: Vec3(0.15, 1.0, 0.3), .radioAcknowledge: Vec3(1.0, 0.62, 0.1), .radioEmergency: Vec3(1.0, 0.12, 0.05),
        .breakers: Vec3(1.0, 0.62, 0.1)
    ]

    init?(materials: MaterialLibrary, renderer: Renderer, textures: TextureFactory) {
        let builder = CabBuilder(materials: materials, renderer: renderer, textures: textures)
        guard let model = builder.build() else { return nil }
        self.model = model
        library = materials
        self.textures = textures
        needleSprings = CabNeedle.allCases.map { _ in Spring(0) }
        for control in model.controls { springs[control.node] = Spring(0) }
        leverTravel = Float(notch)
        snapAnimation()
    }

    func control(_ id: CabControlID) -> CabControl? {
        model.controls.first { $0.id == id }
    }

    /// Letters the plate over the windscreen with the number of the car this cab belongs to.
    func showCarNumber(_ number: String) {
        guard number != carNumber, let plate = model.numberPlate else { return }
        carNumber = number
        textures.update(plate) { CabArt.drawCarNumber($0, number) }
    }

    // MARK: Input

    func setPressed(_ id: CabControlID, _ down: Bool) {
        if down { pressed.insert(id) } else { pressed.remove(id) }
    }

    func isPressed(_ id: CabControlID) -> Bool { pressed.contains(id) }

    /// Moves the lever by whole detents.
    func stepNotch(_ delta: Int) {
        notch = clamp(notch + delta, CabGeometry.notchRange.lowerBound, CabGeometry.notchRange.upperBound)
        leverTravel = Float(notch)
    }

    /// Puts the lever in a detent, whoever had it.
    func setNotch(_ value: Int) {
        autoNotch = nil
        notch = clamp(value, CabGeometry.notchRange.lowerBound, CabGeometry.notchRange.upperBound)
        leverTravel = Float(notch)
    }

    /// Puts the lever where the automatic driver wants it, or with nil lets it go back to the driver's own
    /// position.
    func followAutomatic(_ value: Int?) {
        if let value {
            autoNotch = clamp(value, -5, CabGeometry.notchRange.upperBound)
            leverTravel = Float(leverNotch)
        } else if autoNotch != nil {
            autoNotch = nil
            if !isDraggingLever { leverTravel = Float(notch) }
        }
    }

    /// The driver takes hold of a lever the automatic driver was working: it is theirs from where it stands.
    func takeLever() {
        guard let held = autoNotch else { return }
        notch = held
        autoNotch = nil
        leverTravel = Float(notch)
    }

    /// Continuous movement while dragging; the lever falls into the nearest detent as it passes.
    func dragLever(by notches: Float) {
        leverTravel = clamp(leverTravel + notches, Float(CabGeometry.notchRange.lowerBound), Float(CabGeometry.notchRange.upperBound))
        notch = Int(leverTravel.rounded())
    }

    func endLeverDrag() {
        isDraggingLever = false
        leverTravel = Float(notch)
    }

    /// Turns to the next or previous page of a display, going round at the ends.
    func turnTechnicalPage(by delta: Int) {
        let count = TechnicalPage.allCases.count
        technicalPage = TechnicalPage(rawValue: ((technicalPage.rawValue + delta) % count + count) % count) ?? .doors
    }

    func turnServicePage(by delta: Int) {
        let count = ServicePage.allCases.count
        servicePage = ServicePage(rawValue: ((servicePage.rawValue + delta) % count + count) % count) ?? .service
    }

    /// Cycles a rotary control. Returns true when the position changed.
    @discardableResult
    func stepRotary(_ id: CabControlID, by delta: Int) -> Bool {
        switch id {
        case .reverser:
            let v = clamp(reverser + delta, 0, 2)
            defer { reverser = v }
            return v != reverser
        case .modeSelector:
            let v = clamp(mode + delta, 0, 2)
            defer { mode = v }
            return v != mode
        case .headlights:
            let v = delta > 0
            defer { headlights = v }
            return v != headlights
        case .cabLight:
            let v = delta > 0
            defer { cabLight = v }
            return v != cabLight
        case .panelLight:
            let v = clamp(panelLight + delta, 0, 2)
            defer { panelLight = v }
            return v != panelLight
        case .serviceSwitch:
            let v = delta > 0
            defer { inService = v }
            return v != inService
        case .loadShedding:
            let v = delta > 0
            defer { loadShedding = v }
            return v != loadShedding
        default:
            return false
        }
    }

    /// Position index of a rotary control.
    func rotaryPosition(_ id: CabControlID) -> Int {
        switch id {
        case .reverser: reverser
        case .modeSelector: mode
        case .headlights: headlights ? 1 : 0
        case .cabLight: cabLight ? 1 : 0
        case .panelLight: panelLight
        case .serviceSwitch: inService ? 1 : 0
        case .loadShedding: loadShedding ? 1 : 0
        default: 0
        }
    }

    // MARK: Animation

    private func target(for control: CabControl) -> Float {
        switch control.kind {
        case .lever:
            return -CabGeometry.leverAngle(forNotch: leverTravel)
        case .momentary:
            return pressed.contains(control.id) ? -0.0034 : 0
        case let .rotary(angles):
            let index = clamp(rotaryPosition(control.id), 0, angles.count - 1)
            return -angles[index]
        case .mushroom:
            return emergencyLatched ? -0.0085 : 0
        case .display:
            return 0
        }
    }

    /// False for a part of the form the instruments are not in at present.
    private func isShown(_ node: CabNode) -> Bool {
        node.instruments == nil || node.instruments == instruments
    }

    private func needleTarget(_ needle: CabNeedle) -> Float {
        switch needle {
        case .speed: -GaugeScale.speed(speedKmh)
        case .mainReservoir: -GaugeScale.pressure(mainReservoirBar)
        case .brakeCylinder: -GaugeScale.pressure(brakeCylinderBar)
        case .current: -GaugeScale.current(tractionAmps)
        }
    }

    /// Jumps every moving part to its target (used after loading or teleporting).
    func snapAnimation() {
        for control in model.controls {
            let t = target(for: control)
            springs[control.node]?.snap(t)
            model.nodes[control.node].value = t
        }
        for needle in CabNeedle.allCases {
            let t = needleTarget(needle)
            needleSprings[needle.rawValue].snap(t)
            model.nodes[model.needles[needle.rawValue]].value = t
        }
    }

    func update(dt: Float) {
        for control in model.controls {
            guard var spring = springs[control.node] else { continue }
            spring.target = target(for: control)
            switch control.kind {
            // A hand on the lever is quick; the automatic driver moves it without hurry or bounce.
            case .lever: spring.update(dt: dt, frequency: isDraggingLever ? 16 : (autoNotch != nil ? 5 : 7),
                                       damping: isDraggingLever ? 1 : (autoNotch != nil ? 0.9 : 0.62))
            case .momentary: spring.update(dt: dt, frequency: 22, damping: 0.7)
            case .rotary: spring.update(dt: dt, frequency: 11, damping: 0.6)
            case .mushroom: spring.update(dt: dt, frequency: 16, damping: 0.55)
            case .display: break
            }
            springs[control.node] = spring
            model.nodes[control.node].value = spring.value
        }
        for needle in CabNeedle.allCases {
            var spring = needleSprings[needle.rawValue]
            spring.target = needleTarget(needle)
            spring.update(dt: dt, frequency: needle == .speed ? 2.6 : 3.4, damping: 0.85)
            needleSprings[needle.rawValue] = spring
            model.nodes[model.needles[needle.rawValue]].value = spring.value
        }
        for id in CabControlID.allCases {
            let goal: Float = hovered == id ? 1 : 0
            let current = hoverLevels[id] ?? 0
            hoverLevels[id] = current + (goal - current) * damp(18, dt)
        }
        updateMaterials()
        displayClock += dt
        redrawDisplay()
    }

    /// Lamp levels, button illumination and instrument lighting are expressed through emissive materials.
    private func updateMaterials() {
        let m = model.materials
        for lamp in CabLamp.allCases {
            let level = lampLevels[lamp.rawValue]
            library.setEmissive(m.lamps[lamp.rawValue], lamp.color * (level * (1.5 + 3.0 * ambientLevel)))
        }
        for (id, material) in m.buttonCaps {
            let color = Cab.buttonColors[id] ?? Vec3(1, 1, 1)
            library.setEmissive(material, color * ((buttonLevels[id] ?? 0) * (1.3 + 2.6 * ambientLevel)))
        }
        let lit = deskLighting
        let panel: Float = lit == 0 ? 0 : (lit == 1 ? 0.045 : 0.13)
        let warm = lightTint(3300, strength: 0.7)
        library.setEmissive(m.dialFace, warm * panel)
        library.setEmissive(m.needleWhite, warm * panel * 1.3)
        library.setEmissive(m.needleRed, Vec3(1, 0.22, 0.08) * panel * 1.6)
        library.setEmissive(m.domeLamp, cabLight ? lightTint(4000) * (9 * ceilingLampLevel) : .zero)
        library.setEmissive(m.screen, Vec3(repeating: screenLevel * (1 + 2.2 * ambientLevel)))
    }

    /// What the cab's lighting is brought down to while the low-voltage load is shed.
    static let emergencyLighting: Float = 1.0 / 3

    /// The setting the instrument lighting burns at: where PUPITRE stands, and no brighter than dim while
    /// the load is shed.
    var deskLighting: Int { shed ? min(panelLight, 1) : panelLight }

    /// How hard the ceiling lamp burns when it is on: in full, or at its emergency third with the load shed.
    var ceilingLampLevel: Float { shed ? Cab.emergencyLighting : 1 }

    /// The backlight of the displays, which follows PUPITRE, and is at its lowest while the load is shed.
    var screenLevel: Float {
        if shed { return 0.35 }
        return panelLight == 0 ? 0.35 : (panelLight == 1 ? 0.6 : 0.95)
    }

    /// Intensity of the shadow-casting ceiling lamp (plus a faint desk wash from the instrument lighting).
    var lampColor: Vec3 {
        var c = Vec3.zero
        if cabLight { c += lightTint(4000) * (14 * ceilingLampLevel) }
        let lit = deskLighting
        if lit > 0 { c += lightTint(3300, strength: 0.7) * (lit == 1 ? 1.5 : 3.4) }
        return c
    }

    // MARK: Drawing

    func drawItems(cabToCamera: Mat4, lights: [UInt32]) -> [DrawItem] {
        var items: [DrawItem] = []
        items.reserveCapacity(model.nodes.count + 1)
        items.append(DrawItem(mesh: model.staticMesh, model: cabToCamera, space: SPACE_CAB, lights: lights))
        for node in model.nodes where isShown(node) {
            let highlight = node.control.flatMap { hoverLevels[$0] } ?? 0
            items.append(DrawItem(mesh: node.mesh, model: cabToCamera * node.transform, space: SPACE_CAB, lights: lights, highlight: highlight))
        }
        return items
    }

    // MARK: Picking

    /// Centre of a control's pick sphere in cab space.
    func hitCenter(_ control: CabControl) -> Vec3 {
        model.nodes[control.node].transform.transformPoint(control.hitCenter)
    }

    /// Nearest control hit by a ray given in cab space. A display is hit on its glass, from in front; every
    /// other control anywhere in its pick sphere.
    func pick(origin: Vec3, direction: Vec3) -> CabControlID? {
        var best: (CabControlID, Float)?
        for control in model.controls where isShown(model.nodes[control.node]) {
            if case let .display(size) = control.kind {
                let inverse = model.nodes[control.node].transform.rigidInverse
                let o = inverse.transformPoint(origin), d = inverse.transformDirection(direction)
                guard d.z < -1e-5 else { continue }
                let t = (control.hitCenter.z - o.z) / d.z
                let p = o + d * t
                if t > 0, abs(p.x - control.hitCenter.x) <= size.x / 2, abs(p.y - control.hitCenter.y) <= size.y / 2,
                   best == nil || t < best!.1 { best = (control.id, t) }
                continue
            }
            let c = hitCenter(control)
            let oc = origin - c
            let b = simd_dot(oc, direction)
            let disc = b * b - (simd_dot(oc, oc) - control.hitRadius * control.hitRadius)
            if disc < 0 { continue }
            let t = -b - sqrt(disc)
            if t > 0, best == nil || t < best!.1 { best = (control.id, t) }
        }
        return best?.0
    }

    // MARK: Displays

    /// Redraws the display that has waited longest with something new to show: one a call, so that no two
    /// ever land in the same frame. The two page displays are drawn ten times a second at most; the
    /// instruments a little faster, because a speed that lags is the first thing a driver sees.
    private func redrawDisplay() {
        let d = display
        let technical = d.technicalFace, service = d.serviceFace
        var due: (screen: Int, drawn: Float)?
        func consider(_ screen: Int, stale: Bool, every: Float) {
            guard stale, displayClock - drawnAt[screen] >= every, due == nil || drawnAt[screen] < due!.drawn else { return }
            due = (screen, drawnAt[screen])
        }
        consider(0, stale: technical != drawnTechnical, every: 0.1)
        consider(1, stale: service != drawnService, every: 0.1)
        consider(2, stale: instruments == .digital && dash != drawnDash, every: 0.08)
        guard let due else { return }
        drawnAt[due.screen] = displayClock
        switch due.screen {
        case 0:
            drawnTechnical = technical
            if let screen = model.doorScreen {
                textures.update(screen, scale: CabPages.scale) { c in CabPages.drawTechnical(c, d, systems) }
            }
        case 1:
            drawnService = service
            if let screen = model.infoScreen {
                textures.update(screen, scale: CabPages.scale) { c in CabPages.drawService(c, d, systems, route, link) }
            }
        default:
            let reading = dash
            drawnDash = reading
            if let screen = model.dashScreen {
                textures.update(screen, scale: CabDash.scale) { c in CabDash.draw(c, reading) }
            }
        }
    }
}
