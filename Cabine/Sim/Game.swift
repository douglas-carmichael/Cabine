//
//  Game.swift
//  Cabine
//
//  Ties the pieces together: owns the world, the cab and the current service run; translates input into
//  control movements; steps the simulation; and assembles the RenderScene for each frame.
//

import Foundation
import Metal
import Observation
import simd

/// Everything the player can do, however it is triggered (keyboard, menu, controller or pointer).
enum GameAction: String, CaseIterable, Sendable {
    case notchUp, notchDown, neutral, emergencyBrake
    case horn, vigilance, depart
    case openDoorsLeft, openDoorsRight, closeDoors
    case cycleMode, toggleHeadlights, toggleCabLight, cyclePanelLight
    case reverserForward, reverserBackward
    case technicalPagePrevious, technicalPageNext, servicePagePrevious, servicePageNext
    case lookLeft, lookRight, lookUp, lookDown, resetView, zoomIn, zoomOut

    /// Actions that stay active while their key or button is held.
    var isMomentary: Bool {
        switch self {
        case .horn, .vigilance, .depart, .openDoorsLeft, .openDoorsRight, .closeDoors,
             .technicalPagePrevious, .technicalPageNext, .servicePagePrevious, .servicePageNext,
             .lookLeft, .lookRight, .lookUp, .lookDown, .zoomIn, .zoomOut: true
        default: false
        }
    }
}

struct Toast: Identifiable, Equatable {
    let id: Int
    let text: String
    let style: MessageStyle
    let expires: Double
}

/// State shown by the SwiftUI overlay. Values are only assigned when they change.
@Observable @MainActor
final class HUDModel {
    var speed = 0
    var limit = 70
    var nextStation = ""
    /// Metres to the stop marker (negative once past it), quantised so the overlay only updates when the text would change.
    var distance = 0.0
    var deviation = 0
    var clock = "08:42:00"
    var notch = "0"
    var signal: SignalAspect?
    var signalDistance = 0
    var score = 0
    var toasts: [Toast] = []
    var hoveredControl: CabControlID?
    var atPlatform = false
    var doorsServing = false
    var doorsOpen = false
    var departureReady = false
    var autopilot = false
    var emergency = false
    var finished = false
    var terminus = ""
    var framesPerSecond = 0

    fileprivate func set<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<HUDModel, T>, _ value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
}

/// What the Train Systems window shows: the state of the rame's systems, refreshed a few times a second.
@Observable @MainActor
final class SystemsModel {
    /// Nil until a service is running.
    var snapshot: TrainSystems?
}

/// Where the driver is looking.
struct ViewState {
    var yaw: Float = 0                  // radians, positive looks right
    var pitch: Float = radians(-10)     // radians, positive looks up
    var fov: Float = radians(64)        // vertical field of view

    static let home = ViewState()
}

/// Continuous sound parameters sampled by the audio engine every frame.
struct SoundState: Sendable {
    var speed: Float = 0
    var effort: Float = 0               // +1 power … -1 brake
    var brakeCylinder: Float = 0
    var emergency: Float = 0
    var horn = false
    var alarm = false
    var doorBuzzer = false
    var compressor = false
    var inStation: Float = 0            // 0 tunnel … 1 station
    var curvature: Float = 0
    var paused = false
}

@MainActor
final class Game {
    let renderer: Renderer
    let textures: TextureFactory
    /// One table of materials for every draw: the cab's and the trains' first, then the world's, which are
    /// replaced when another line is loaded.
    let materials = MaterialLibrary()
    private let worldMaterials: Int
    private(set) var line: Line
    private(set) var world: World
    let cab: Cab?
    let rollingStock: RollingStock?
    let hud = HUDModel()
    let systems = SystemsModel()

    private(set) var session: Session
    /// True until the player starts a run: the scene is alive but the controls are inert.
    private(set) var isAttract = true
    var paused = false

    var time: Double = 0
    var view = ViewState.home
    private var viewTarget = ViewState.home
    var showCab = true
    var post = PostSettings()
    var renderScale: Float = 1
    var reduceMotion = false
    var cameraCutPending = true
    /// Short prompts that walk a new driver through the first station-to-station run.
    var coaching = true
    private var coachStep = 0

    /// One-shot sounds raised since the audio engine last collected them.
    var pendingSounds: [SoundCue] = []
    var pendingClicks = 0
    private(set) var sound = SoundState()

    // Input
    private var edges = DriverInput()
    private var activity = false
    private var heldActions: Set<GameAction> = []
    private var draggingLever = false
    private var pressedByPointer: CabControlID?
    private var pointer: (ndc: Vec2, aspect: Float)?

    // Camera motion
    private var swayPitch = Spring(0)
    private var swayRoll = Spring(0)
    private var curveYaw: Float = 0
    private var accumulator = 0.0
    private var toastCounter = 0
    private var fpsTimer = 0.0
    private var fpsFrames = 0
    private var blink = 0.0
    private var systemsTimer = 0.0
    private let worldSeed: UInt64?
    /// Seconds between two detents when the automatic driver moves the controller, and since it last did.
    private static let leverStep = 0.07
    private var leverClock = 0.0
    /// The refresh tick at which the service display's picture of the line was last taken.
    private var routeDrawn = -1
    /// The furthest any world light reaches along the track: a station's light strips.
    private static let lightReach = 60.0

    /// - Parameter id: the line to build, from `LineCatalog`; an unknown one gives Ligne 21.
    /// - Parameter seed: what the posters in the stations are drawn from; nil draws them afresh each time a
    ///   line is loaded, as the app does. The headless tools give one, so that their pictures can be repeated.
    init(renderer: Renderer, line id: String = LineCatalog.fictional, seed: UInt64? = nil) {
        self.renderer = renderer
        worldSeed = seed
        textures = TextureFactory(device: renderer.device, queue: renderer.queue)
        line = LineCatalog.line(id)
        cab = Cab(materials: materials, renderer: renderer, textures: textures)
        rollingStock = RollingStock(line: line, materials: materials, renderer: renderer, textures: textures)
        worldMaterials = materials.count
        world = World(line: line, materials: materials, renderer: renderer, textures: textures, seed: seed ?? .random(in: 0 ... .max))
        session = Session(line: line, direction: .forward, difficulty: .standard)
        syncCabFromSession(snap: true)
    }

    /// Replaces the line with another from `LineCatalog`, and returns to the idle scene at its first station.
    /// Nothing is kept of the old line: its geometry, textures and materials go.
    func load(line id: String) {
        guard id != line.id else { return }
        world.dispose()
        materials.truncate(to: worldMaterials)
        line = LineCatalog.line(id)
        world = World(line: line, materials: materials, renderer: renderer, textures: textures, seed: worldSeed ?? .random(in: 0 ... .max))
        rollingStock?.show(line)
        endRun()
    }

    // MARK: Runs

    func startRun(direction: Direction, difficulty: Difficulty, startStation: Int = 0, seed: UInt64? = nil) {
        session = Session(line: line, direction: direction, difficulty: difficulty, startStation: startStation,
                          seed: seed ?? UInt64(Date().timeIntervalSince1970))
        isAttract = false
        paused = false
        hud.toasts = []
        if let cab {
            cab.setNotch(0)
            cab.reverser = 2
            cab.mode = 0
            cab.emergencyLatched = false
            cab.headlights = true
            cab.technicalPage = .doors
            cab.servicePage = .service
        }
        view = .home
        viewTarget = .home
        cameraCutPending = true
        accumulator = 0
        coachStep = 0
        syncCabFromSession(snap: true)
        post(text: "\(session.currentStation.name): passengers are boarding. Wait for the DÉPART lamp.", style: .info, duration: 7)
    }

    private func coach() {
        guard coaching, !isAttract, coachStep < 5 else { return }
        let s = session
        guard !s.autopilot else { return }
        switch coachStep {
        case 0:
            if s.departureReady && s.doors.phase == .open {
                post(text: "Boarding is complete. Close the doors (C).", style: .info, duration: 8)
                coachStep = 1
            }
        case 1:
            if s.doors.isClosed && s.train.isStopped {
                post(text: "Doors locked. Push the controller forward (W) to move off.", style: .info, duration: 8)
                coachStep = 2
            }
        case 2:
            if s.train.speed > 11 {
                post(text: "Return to 0 (N) to coast. Speed limits are on boards on the right-hand wall.", style: .info, duration: 8)
                coachStep = 3
            }
        case 3:
            if !s.servingStation && s.distanceToStop < 230 && s.train.speed > 5 {
                post(text: "Station ahead: brake (S) and stop with the yellow marker beside your window.", style: .info, duration: 9)
                coachStep = 4
            }
        case 4:
            if s.arrived && s.train.isStopped && s.doors.isClosed && !s.servingStation {
                post(text: "Stopped at the platform. Open the right-hand doors (E).", style: .info, duration: 8)
                coachStep = 5
            }
        default:
            break
        }
    }

    /// Returns to the idle scene shown behind the start screen.
    func endRun() {
        isAttract = true
        paused = false
        session = Session(line: line, direction: .forward, difficulty: .standard)
        cab?.setNotch(0)
        cab?.emergencyLatched = false
        cameraCutPending = true
        hud.toasts = []
        syncCabFromSession(snap: true)
    }

    // MARK: Actions

    private func control(for action: GameAction) -> CabControlID? {
        switch action {
        case .horn: .horn
        case .vigilance: .vigilance
        case .depart: .depart
        case .openDoorsLeft: .doorOpenLeft
        case .openDoorsRight: .doorOpenRight
        case .closeDoors: .doorClose
        case .technicalPagePrevious: .technicalPrevious
        case .technicalPageNext: .technicalNext
        case .servicePagePrevious: .servicePrevious
        case .servicePageNext: .serviceNext
        default: nil
        }
    }

    /// Entry point for keyboard, menu and controller input.
    func perform(_ action: GameAction, pressed: Bool = true) {
        if action.isMomentary {
            if pressed { heldActions.insert(action) } else { heldActions.remove(action) }
        }
        switch action {
        case .lookLeft, .lookRight, .lookUp, .lookDown, .zoomIn, .zoomOut:
            return
        case .resetView:
            if pressed { viewTarget = .home }
            return
        default:
            break
        }
        guard let cab else { return }
        if let id = control(for: action) {
            // Presses count only while driving, but a release always gets through, so that a button held as the
            // service pauses or ends does not stay down.
            if pressed && (isAttract || paused) { return }
            setButton(id, down: pressed)
            return
        }
        guard pressed, !isAttract, !paused else { return }
        activity = true
        switch action {
        case .notchUp:
            takeLever()
            if cab.notch < CabGeometry.notchRange.upperBound { cab.stepNotch(1); pendingClicks += 1 }
        case .notchDown:
            takeLever()
            if cab.notch > CabGeometry.notchRange.lowerBound { cab.stepNotch(-1); pendingClicks += 1 }
        case .neutral:
            takeLever()
            if cab.notch != 0 { cab.setNotch(0); pendingClicks += 1 }
        case .emergencyBrake:
            cab.emergencyLatched.toggle()
            pendingClicks += 1
            if cab.emergencyLatched { pendingSounds.append(.emergencyVent) }
        case .cycleMode:
            // CM, PA, CA and round to CM again.
            cab.mode = (cab.mode + 1) % DrivingMode.allCases.count
            pendingClicks += 1
        case .toggleHeadlights:
            if cab.stepRotary(.headlights, by: cab.headlights ? -1 : 1) { pendingClicks += 1 }
        case .toggleCabLight:
            if cab.stepRotary(.cabLight, by: cab.cabLight ? -1 : 1) { pendingClicks += 1 }
        case .cyclePanelLight:
            cab.panelLight = (cab.panelLight + 1) % 3
            pendingClicks += 1
        case .reverserForward:
            if cab.stepRotary(.reverser, by: 1) { pendingClicks += 1 }
        case .reverserBackward:
            if cab.stepRotary(.reverser, by: -1) { pendingClicks += 1 }
        default:
            break
        }
    }

    /// Presses or releases one of the desk's push buttons and raises the matching edge for the simulation.
    private func setButton(_ id: CabControlID, down: Bool) {
        guard let cab else { return }
        let was = cab.isPressed(id)
        cab.setPressed(id, down)
        guard down != was else { return }
        pendingClicks += 1
        guard down else { return }
        activity = true
        switch id {
        case .vigilance: edges.vigilance = true
        case .depart: edges.depart = true
        case .doorOpenLeft: edges.openLeft = true
        case .doorOpenRight: edges.openRight = true
        case .doorClose: edges.closeDoors = true
        case .technicalPrevious: cab.turnTechnicalPage(by: -1)
        case .technicalNext: cab.turnTechnicalPage(by: 1)
        case .servicePrevious: cab.turnServicePage(by: -1)
        case .serviceNext: cab.turnServicePage(by: 1)
        default: break
        }
    }

    // MARK: Pointer

    private func lookMatrix() -> Mat4 {
        Mat4.rotationY(-(view.yaw + curveYaw)) * Mat4.rotationX(view.pitch + swayPitch.value) * Mat4.rotationZ(swayRoll.value)
    }

    /// Ray through a point of the view (normalised device coordinates, y up) in cab space.
    private func pointerRay(ndc: Vec2, aspect: Float) -> (origin: Vec3, direction: Vec3) {
        let t = tan(view.fov * 0.5)
        let local = simd_normalize(Vec3(ndc.x * aspect * t, ndc.y * t, -1))
        return (CabFrame.eye, lookMatrix().transformDirection(local))
    }

    /// Projects a cab-space point to normalised device coordinates.
    private func project(_ p: Vec3, aspect: Float) -> Vec2? {
        let v = lookMatrix().rigidInverse.transformDirection(p - CabFrame.eye)
        guard v.z < -0.01 else { return nil }
        let t = tan(view.fov * 0.5)
        return Vec2(v.x / (-v.z * t * aspect), v.y / (-v.z * t))
    }

    func pointerMoved(ndc: Vec2?, aspect: Float) {
        guard let ndc else {
            pointer = nil
            if !draggingLever { cab?.hovered = nil }
            return
        }
        pointer = (ndc, aspect)
        guard let cab, !draggingLever else { return }
        guard !isAttract, !paused, showCab else {
            cab.hovered = nil
            return
        }
        let ray = pointerRay(ndc: ndc, aspect: aspect)
        cab.hovered = cab.pick(origin: ray.origin, direction: ray.direction)
    }

    /// Returns true when the click landed on a control.
    @discardableResult
    func pointerDown(ndc: Vec2, aspect: Float) -> Bool {
        pointerMoved(ndc: ndc, aspect: aspect)
        guard let cab, let id = cab.hovered, let control = cab.control(id) else { return false }
        activity = true
        switch control.kind {
        case .lever:
            draggingLever = true
            cab.isDraggingLever = true
        case .momentary:
            pressedByPointer = id
            setButton(id, down: true)
        case .rotary:
            // Clicking to the right of the knob turns it clockwise, to the left anticlockwise.
            let center = project(cab.hitCenter(control), aspect: aspect) ?? ndc
            let delta = ndc.x >= center.x ? 1 : -1
            if cab.stepRotary(id, by: delta) || cab.stepRotary(id, by: -delta) { pendingClicks += 1 }
        case .mushroom:
            perform(.emergencyBrake)
        }
        return true
    }

    /// `deltaY` is the pointer movement in points (positive up); `viewHeight` the height of the view.
    func pointerDragged(deltaY: Float, viewHeight: Float) {
        guard let cab, draggingLever else { return }
        takeLever()
        let before = cab.notch
        cab.dragLever(by: deltaY / max(viewHeight * 0.036, 8))
        if cab.notch != before { pendingClicks += 1 }
        activity = true
    }

    var isDraggingControl: Bool { draggingLever || pressedByPointer != nil }

    /// The driver moves the controller. If the automatic driver was working it, it is the driver's from where
    /// it stands, and the session is told, so that the automatic driver lets go of the train.
    private func takeLever() {
        cab?.takeLever()
        edges.controllerMoved = true
    }

    /// While the automatic driver has the train it works the controller as a driver would: the lever goes, a
    /// detent at a time, to the notch nearest what it asks for, and back to the driver's own when it lets go.
    private func workLever(_ dt: Double) {
        guard let cab else { return }
        guard !isAttract, let command = session.automaticCommand else {
            let before = cab.leverNotch
            cab.followAutomatic(nil)
            if cab.leverNotch != before { pendingClicks += 1 }
            return
        }
        // The driver has just taken the lever: the session lets go at its next step.
        guard !edges.controllerMoved else { return }
        let held = cab.leverNotch
        if cab.autoNotch == nil { cab.followAutomatic(held) }
        leverClock = min(leverClock + dt, Game.leverStep)
        let wanted = TrainSpec.notch(nearest: command, from: held)
        if wanted != held && leverClock >= Game.leverStep {
            leverClock = 0
            cab.followAutomatic(held + (wanted > held ? 1 : -1))
            pendingClicks += 1
        }
    }

    /// Where a control currently appears in the view, in normalised device coordinates.
    func viewPosition(of id: CabControlID, aspect: Float) -> Vec2? {
        guard let cab, let control = cab.control(id) else { return nil }
        return project(cab.hitCenter(control), aspect: aspect)
    }

    func pointerUp() {
        if draggingLever {
            draggingLever = false
            cab?.endLeverDrag()
        }
        if let id = pressedByPointer {
            setButton(id, down: false)
            pressedByPointer = nil
        }
    }

    /// Scrolling over a lever or selector moves it; anywhere else it zooms the view.
    func scroll(deltaY: Float) {
        if let cab, let id = cab.hovered, let control = cab.control(id), !isAttract, !paused {
            let step = deltaY > 0 ? 1 : -1
            switch control.kind {
            case .lever:
                perform(step > 0 ? .notchUp : .notchDown)
                return
            case .rotary:
                if cab.stepRotary(id, by: step) { pendingClicks += 1; activity = true }
                return
            default:
                break
            }
        }
        zoom(by: -deltaY * 0.012)
    }

    func look(deltaYaw: Float, deltaPitch: Float) {
        viewTarget.yaw = clamp(viewTarget.yaw + deltaYaw, radians(-150), radians(150))
        viewTarget.pitch = clamp(viewTarget.pitch + deltaPitch, radians(-62), radians(42))
    }

    func zoom(by delta: Float) {
        viewTarget.fov = clamp(viewTarget.fov + delta, radians(22), radians(80))
    }

    // MARK: Update

    private func post(text: LocalizedStringResource, style: MessageStyle, duration: Double = 4.5) {
        post(message: String(localized: text), style: style, duration: duration)
    }

    private func post(message text: String, style: MessageStyle, duration: Double = 4.5) {
        toastCounter += 1
        var toasts = hud.toasts
        toasts.append(Toast(id: toastCounter, text: text, style: style, expires: time + duration))
        if toasts.count > 3 { toasts.removeFirst(toasts.count - 3) }
        hud.toasts = toasts
    }

    func update(dt frameDt: Double) {
        let dt = min(frameDt, 0.1)
        time += dt
        blink += dt
        fpsTimer += frameDt
        fpsFrames += 1
        if fpsTimer >= 0.5 {
            hud.set(\.framesPerSecond, Int((Double(fpsFrames) / fpsTimer).rounded()))
            fpsTimer = 0
            fpsFrames = 0
        }

        // Held view keys
        let lookRate = Float(dt) * 1.4
        if heldActions.contains(.lookLeft) { look(deltaYaw: -lookRate, deltaPitch: 0) }
        if heldActions.contains(.lookRight) { look(deltaYaw: lookRate, deltaPitch: 0) }
        if heldActions.contains(.lookUp) { look(deltaYaw: 0, deltaPitch: lookRate * 0.7) }
        if heldActions.contains(.lookDown) { look(deltaYaw: 0, deltaPitch: -lookRate * 0.7) }
        if heldActions.contains(.zoomIn) { zoom(by: -Float(dt) * 0.9) }
        if heldActions.contains(.zoomOut) { zoom(by: Float(dt) * 0.9) }
        let ease = damp(14, Float(dt))
        view.yaw += (viewTarget.yaw - view.yaw) * ease
        view.pitch += (viewTarget.pitch - view.pitch) * ease
        view.fov += (viewTarget.fov - view.fov) * ease

        if !paused {
            stepSimulation(dt)
            workLever(dt)
            coach()
        }
        updateCameraMotion(Float(dt))
        syncCabFromSession(snap: false)
        cab?.update(dt: Float(dt))
        if let p = pointer { pointerMoved(ndc: p.ndc, aspect: p.aspect) }
        updateHUD()
        systemsTimer += dt
        if systemsTimer >= 0.25 {
            systemsTimer = 0
            systems.snapshot = isAttract ? nil : session.systems
        }
        if hud.toasts.contains(where: { $0.expires < time }) {
            hud.toasts.removeAll { $0.expires < time }
        }
    }

    private func stepSimulation(_ dt: Double) {
        let h = 1.0 / 120.0
        accumulator += dt
        var first = true
        while accumulator >= h {
            accumulator -= h
            var input = DriverInput()
            if let cab, !isAttract {
                input.notch = cab.notch
                input.reverser = cab.reverser - 1
                input.mode = DrivingMode(rawValue: cab.mode) ?? .manual
                input.emergency = cab.emergencyLatched
                input.horn = cab.isPressed(.horn)
                input.headlights = cab.headlights
                input.cabLight = cab.cabLight
            }
            if first {
                input.vigilance = edges.vigilance
                input.depart = edges.depart
                input.openLeft = edges.openLeft
                input.openRight = edges.openRight
                input.closeDoors = edges.closeDoors
                input.activity = activity
                input.controllerMoved = edges.controllerMoved
                edges = DriverInput()
                activity = false
                first = false
            }
            session.step(dt: h, input: input, line: line)
        }
        for event in session.events {
            switch event {
            case let .message(text, style):
                if !isAttract { post(message: text, style: style) }
            case let .sound(cue):
                if !isAttract { pendingSounds.append(cue) }
            }
        }
        session.events.removeAll(keepingCapacity: true)
        world.applySignals(session.signalling.aspects, direction: session.direction)
        world.applySignals(session.oncoming.signalling.aspects, direction: session.direction.opposite)
    }

    /// The body sways with the train: nodding under braking, leaning in curves, a little vibration at speed.
    private func updateCameraMotion(_ dt: Float) {
        let u = session.train.position
        let s = line.chainage(u - 6, session.direction)
        let sign: Float = session.direction == .forward ? 1 : -1
        let curvature = Float(line.alignment.curvature(at: s)) * sign
        let v = Float(session.train.speed)
        let scale: Float = reduceMotion ? 0 : 1
        swayPitch.target = -Float(session.train.acceleration) * 0.0045 * scale
        swayRoll.target = -curvature * v * v * 0.0045 * scale
        swayPitch.update(dt: dt, frequency: 1.1, damping: 0.55)
        swayRoll.update(dt: dt, frequency: 0.9, damping: 0.7)
        // Glance slightly into curves.
        let goal = clamp(curvature * 9, -0.16, 0.16) * scale
        curveYaw += (goal - curveYaw) * damp(1.6, dt)
    }

    /// Pushes instrument readings, lamps and display contents into the cab.
    private func syncCabFromSession(snap: Bool) {
        guard let cab else { return }
        let s = session
        cab.speedKmh = Float(abs(s.train.speed) * 3.6)
        cab.mainReservoirBar = Float(s.mainReservoir)
        cab.brakeCylinderBar = Float(s.brakeCylinder)
        cab.tractionAmps = Float(s.current)

        let flash: Float = blink.truncatingRemainder(dividingBy: 0.7) < 0.35 ? 1 : 0
        let driverEmergency = cab.emergencyLatched || cab.notch <= -6
        cab.lampLevels[CabLamp.lineVoltage.rawValue] = 1
        cab.lampLevels[CabLamp.doors.rawValue] = s.doors.isClosed ? 0 : 1
        cab.lampLevels[CabLamp.brake.rawValue] = s.brakeCylinder > 0.25 ? 1 : 0
        cab.lampLevels[CabLamp.emergency.rawValue] = (s.emergencyActive || driverEmergency) ? 1 : 0
        cab.lampLevels[CabLamp.vigilance.rawValue] = s.vigilanceAlarm ? flash : 0
        cab.lampLevels[CabLamp.overspeed.rawValue] = s.overspeed ? flash : 0
        cab.lampLevels[CabLamp.autopilot.rawValue] = s.autopilot ? 1 : 0
        cab.lampLevels[CabLamp.departure.rawValue] = s.departureReady ? 1 : 0

        let canOpen = s.train.isStopped && s.arrived && s.doors.isClosed && !s.servingStation
        cab.buttonLevels[.doorOpenRight] = canOpen ? flash : (s.doors.phase == .open && s.doors.side == .right ? 0.5 : 0)
        cab.buttonLevels[.doorOpenLeft] = s.doors.phase == .open && s.doors.side == .left ? 0.5 : 0
        cab.buttonLevels[.doorClose] = s.doors.phase == .open && s.departureReady ? flash : (s.doors.phase == .warning || s.doors.phase == .closing ? 1 : 0)
        // DÉPART flashes when the automatic driver is waiting for it: the departure order under PA, or the
        // hand-back under CA once the driver has taken control.
        let mode = DrivingMode(rawValue: cab.mode) ?? .manual
        let departWanted = !s.autopilot && (mode == .semiAutomatic ? s.doors.isClosed && s.servingStation
                                                                   : mode == .automatic && s.takenOver)
        cab.buttonLevels[.depart] = departWanted ? flash : (s.autopilot ? 0.6 : 0)
        cab.buttonLevels[.vigilance] = s.vigilanceAlarm ? flash : 0
        // The page keys are backlit all the time.
        for key in [CabControlID.technicalPrevious, .technicalNext, .servicePrevious, .serviceNext] { cab.buttonLevels[key] = 0.05 }

        cab.systems = s.systems
        var d = CabDisplayData()
        d.technicalPage = cab.technicalPage
        d.servicePage = cab.servicePage
        d.refresh = Int(time * 3.3)
        d.quickRefresh = Int(time * 6)
        d.clock = Game.clockString(s.clock)
        d.line = line.designation
        d.lineColour = line.colour
        d.lineText = line.textColour
        d.destination = s.stations.last?.name.uppercased() ?? ""
        d.nextStop = s.currentStation.name
        d.terminus = s.isLastStation
        d.distance = s.servingStation ? "À QUAI" : Game.distanceLabel(s.distanceToStop)
        if s.stationIndex < s.timetable.count {
            d.departure = s.isLastStation ? "—" : Game.clockString(Session.startClock + s.timetable[s.stationIndex].departure)
        }
        let deviation = s.scheduleDeviation
        d.delay = Game.signedTime(deviation)
        d.delayIsLate = deviation > 15
        d.notch = Game.notchLabel(cab.leverNotch)
        d.limit = "\(Int((s.speedLimit(line: line) * 3.6).rounded()))"
        d.mode = mode.code
        if s.emergencyActive || driverEmergency {
            d.message = "FREINAGE D'URGENCE"
        } else if s.overspeed {
            d.message = "SURVITESSE"
        } else if s.heldAtSignal {
            d.message = "ATTENTE SIGNAL"
        } else if s.autopilot {
            d.message = mode == .automatic ? "CONDUITE AUTO" : "PILOTAGE AUTO"
        } else if cab.reverser != 2 && s.train.isStopped {
            // Nothing will move, by hand or automatically, until a forward direction is selected.
            d.message = cab.reverser == 0 ? "INVERSEUR SUR AR" : "INVERSEUR AU NEUTRE"
        } else if s.departureReady {
            d.message = "DÉPART AUTORISÉ"
        }
        // Coarse steps keep the display from redrawing on every animation frame.
        d.doorsLeftOpen = s.doors.side == .left ? Float((s.doors.progress * 4).rounded() / 4) : 0
        d.doorsRightOpen = s.doors.side == .right ? Float((s.doors.progress * 4).rounded() / 4) : 0
        switch s.doors.phase {
        case .closed: d.doorStatus = "PORTES FERMÉES"
        case .opening: d.doorStatus = "OUVERTURE"
        case .open: d.doorStatus = s.doors.side == .right ? "OUVERTES À DROITE" : "OUVERTES À GAUCHE"
        case .warning, .closing: d.doorStatus = "FERMETURE"
        }
        d.atPlatform = s.arrived || s.servingStation
        d.platformSide = d.atPlatform ? "QUAI À DROITE" : "EN LIGNE"
        d.passengers = s.passengers
        d.boarding = Float((s.boarding * 20).rounded() / 20)
        d.describeRoute(s, line: line)
        // The pages that draw the line take a fresh picture of it each time they are about to be redrawn.
        let routeTick = cab.servicePage == .profile ? d.quickRefresh : d.refresh
        if cab.servicePage == .profile || cab.servicePage == .line {
            if routeTick != routeDrawn || cab.route == nil {
                routeDrawn = routeTick
                cab.route = RouteView.make(session: s, line: line)
            }
        } else {
            cab.route = nil
        }
        cab.display = d
        if snap { cab.snapAnimation() }
    }

    /// Distance to the stop marker as shown on the desk display (French conventions).
    static func distanceLabel(_ distance: Double) -> String {
        if distance < -0.25 { return String(format: "+%.1f m", -distance).replacingOccurrences(of: ".", with: ",") }
        let d = max(distance, 0)
        if d < 20 { return String(format: "%.1f m", d).replacingOccurrences(of: ".", with: ",") }
        if d < 100 { return "\(Int(d)) m" }
        if d < 1000 { return "\(Int(d / 10) * 10) m" }
        return String(format: "%.1f km", d / 1000).replacingOccurrences(of: ".", with: ",")
    }

    static func clockString(_ seconds: Double) -> String {
        let t = Int(seconds) % 86_400
        return String(format: "%02d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
    }

    static func signedTime(_ seconds: Double) -> String {
        let t = Int(abs(seconds).rounded())
        return String(format: "%@%d:%02d", seconds < 0 ? "−" : "+", t / 60, t % 60)
    }

    static func notchLabel(_ notch: Int) -> String {
        notch == 0 ? "0" : (notch > 0 ? "T\(notch)" : (notch <= -6 ? "FU" : "F\(-notch)"))
    }

    private func updateHUD() {
        let s = session
        hud.set(\.speed, Int((abs(s.train.speed) * 3.6).rounded()))
        hud.set(\.limit, Int((s.speedLimit(line: line) * 3.6).rounded()))
        hud.set(\.nextStation, s.currentStation.name)
        let toStop = s.distanceToStop
        let step: Double = toStop < 20 ? 0.1 : (toStop < 100 ? 1 : 10)
        hud.set(\.distance, (toStop / step).rounded(toStop < 20 ? .toNearestOrEven : .down) * step)
        hud.set(\.doorsServing, s.servingStation)
        hud.set(\.deviation, Int(s.scheduleDeviation.rounded()))
        hud.set(\.clock, Game.clockString(s.clock))
        hud.set(\.notch, Game.notchLabel(cab?.leverNotch ?? 0))
        if let next = s.signalling.next(after: s.train.position) {
            hud.set(\.signal, next.aspect)
            hud.set(\.signalDistance, Int(next.spec.position - s.train.position))
        } else {
            hud.set(\.signal, nil)
        }
        hud.set(\.score, s.score.total)
        hud.set(\.hoveredControl, cab?.hovered)
        hud.set(\.atPlatform, s.arrived || s.servingStation)
        hud.set(\.doorsOpen, !s.doors.isClosed)
        hud.set(\.departureReady, s.departureReady)
        hud.set(\.autopilot, s.autopilot)
        hud.set(\.emergency, s.emergencyActive)
        hud.set(\.finished, s.finished && !isAttract)
        hud.set(\.terminus, s.stations.last?.name ?? "")

        // Continuous sound parameters
        sound.speed = Float(abs(s.train.speed))
        sound.effort = Float(s.train.effort)
        sound.brakeCylinder = Float(s.brakeCylinder)
        sound.emergency = Float(s.train.emergency)
        sound.horn = !isAttract && (cab?.isPressed(.horn) ?? false)
        sound.alarm = !isAttract && (s.overspeed || s.vigilanceAlarm)
        sound.doorBuzzer = !isAttract && s.doors.phase == .warning
        sound.compressor = s.compressorRunning
        let chainage = line.chainage(s.train.position, s.direction)
        let target: Float = line.station(containing: chainage, margin: 6) != nil ? 1 : 0
        sound.inStation += (target - sound.inStation) * 0.08
        sound.curvature = Float(abs(line.alignment.curvature(at: chainage)))
        sound.paused = paused
    }

    // MARK: Scene

    /// Pose of the leading car: origin at the nose on the track centre line at rail level.
    func carPose() -> (origin: DVec3, rotation: Mat3) {
        RollingStock.carPose(line: line, head: session.train.position, direction: session.direction, index: 0)
    }

    func buildScene(dt: Double = 1.0 / 60.0) -> RenderScene {
        var scene = RenderScene()
        scene.time = Float(time)
        scene.dt = Float(dt)
        scene.cameraCut = cameraCutPending
        cameraCutPending = false
        scene.renderScale = renderScale
        // Motion blur has a setting of its own, already off under Reduce Motion (`AppModel.applySettings`), so
        // turning Cab movement off leaves it alone.
        scene.post = post

        let direction = session.direction
        let pose = carPose()
        let cameraPosition = pose.origin + DVec3(pose.rotation * CabFrame.eye)
        // A faint vibration that grows with speed.
        let v = Float(abs(session.train.speed))
        var shake = Vec3.zero
        if !reduceMotion && v > 0.5 {
            let t = Float(time)
            let amount = min(v / 20, 1) * 0.0022
            shake = Vec3(sin(t * 31.7) * 0.6, sin(t * 23.3) + sin(t * 47.1) * 0.5, 0) * amount
        }
        scene.camera = RenderCamera(position: cameraPosition + DVec3(pose.rotation * shake),
                                    rotation: pose.rotation * lookMatrix().upperLeft3x3, fovY: view.fov, near: 0.04)
        let eye = scene.camera.position

        // World chunks around the camera (more ahead than behind).
        let s = line.chainage(session.train.position, direction)
        let ahead = 720.0, behind = 130.0
        let near = direction == .forward ? s - behind : s - ahead, far = direction == .forward ? s + ahead : s + behind
        // The world builds itself round the train: a little more than is drawn, so that the lights of what
        // lies just beyond reach the last chunks in view. Signals built this frame take their aspects at once.
        if world.prepare(from: near - Game.lightReach, to: far + Game.lightReach) {
            world.applySignals(session.signalling.aspects, direction: direction)
            world.applySignals(session.oncoming.signalling.aspects, direction: direction.opposite)
        }
        let range = world.chunkRange(from: near, to: far)
        scene.worldDraws.reserveCapacity(range.count + 16)
        for i in range {
            let chunk = world.chunks[i]
            guard let mesh = chunk.mesh else { continue }
            scene.worldDraws.append(DrawItem(mesh: mesh, model: .translation(Vec3(chunk.origin - eye)),
                                             space: SPACE_WORLD, lights: chunk.lightIndices, ambient: chunk.ambient))
        }

        // Lights and their glare
        scene.lights = world.lights.map { $0.gpu(relativeTo: eye) }
        for light in world.lights where light.glare > 0 && light.intensity > 0 {
            let rel = Vec3(light.position - eye)
            let d2 = simd_length_squared(rel)
            if d2 > 900 * 900 { continue }
            var strength = light.intensity * light.glare
            if light.glareFacing != .zero {
                // Lenses throw their light forwards: nothing from behind, brightest head-on.
                let towardsViewer = -simd_dot(rel, light.glareFacing) / max(d2.squareRoot(), 0.01)
                if towardsViewer < 0.12 { continue }
                strength *= min(1, towardsViewer * 1.6)
            }
            scene.sprites.append(SpriteInstance(positionRadius: Vec4(rel, light.glareRadius), color: Vec4(light.color * strength, 1.6)))
        }
        if cab?.headlights ?? true {
            let forward = -pose.rotation.columns.2
            let aim = simd_normalize(forward - pose.rotation.columns.1 * 0.035)
            for x in [Float(-0.74), 0.74] {
                let p = pose.origin + DVec3(pose.rotation * Vec3(x, 1.32, -0.06))
                let lamp = WorldLight(kind: .spot, position: p, direction: aim, color: lightTint(4600) * 170, range: 150,
                                      radius: 0.07, outerAngle: radians(78), spotExponent: 9, spotFlood: 0.035)
                scene.dynamicLights.append(lamp.gpu(relativeTo: eye))
            }
        }

        addTraffic(to: &scene, eye: eye, ownChainage: s)

        scene.materials = materials.materials
        let ambient = world.ambient(at: s)
        scene.fogColor = ambient * 0.05 + Vec3(repeating: 0.0012)
        scene.fogDensity = 0.0020

        let cabToCamera = Mat4(columns: pose.rotation.columns.0, pose.rotation.columns.1, pose.rotation.columns.2,
                               origin: Vec3(pose.origin - eye))
        scene.cab.cabFromWorld = cabToCamera.rigidInverse
        cab?.ambientLevel = clamp((ambient.x + ambient.y + ambient.z) / 3.2, 0, 1)
        if let cab, showCab {
            scene.cabDraws = cab.drawItems(cabToCamera: cabToCamera, lights: world.lightIndices(near: s))
            scene.cab.ambient = ambient * 0.9
            scene.cab.fill = Vec3(repeating: 0.0012) + cab.lampColor * 0.004
            scene.cab.lampPosition = CabFrame.lampPosition
            scene.cab.lampDirection = simd_normalize(CabFrame.lampTarget - CabFrame.lampPosition)
            scene.cab.lampColor = cab.lampColor
            let wz = CabFrame.sideWindowZ, wy = CabFrame.sideWindowY
            let sideCenterZ = (wz.lowerBound + wz.upperBound) / 2, sideCenterY = (wy.lowerBound + wy.upperBound) / 2
            let sideU = Vec3(0, 0, (wz.upperBound - wz.lowerBound) / 2), sideV = Vec3(0, (wy.upperBound - wy.lowerBound) / 2, 0)
            scene.cab.portals = [
                (center: Vec3(0, CabFrame.glassCenter.y, CabFrame.glassCenter.x), u: Vec3(CabFrame.glassHalfWidth, 0, 0),
                 v: CabFrame.glassY * CabFrame.glassHalfHeight, softness: 0.035),
                (center: Vec3(CabFrame.halfWidth, sideCenterY, sideCenterZ), u: sideU, v: sideV, softness: 0.035),
                (center: Vec3(-CabFrame.halfWidth, sideCenterY, sideCenterZ), u: sideU, v: sideV, softness: 0.035)
            ]
        }
        return scene
    }

    /// Other trains: car bodies, head and tail lamps, their glare, and the headlights of the nearest ones.
    private func addTraffic(to scene: inout RenderScene, eye: DVec3, ownChainage: Double) {
        guard let stock = rollingStock else { return }
        var headlights: [(distance: Float, light: WorldLight)] = []
        for (traffic, direction) in [(session.traffic, session.direction), (session.oncoming, session.direction.opposite)] {
            for train in traffic.trains {
                let headChainage = line.chainage(train.body.position, direction)
                if abs(headChainage - ownChainage) > 900 { continue }
                for index in 0..<TrainSpec.carCount {
                    let pose = RollingStock.carPose(line: line, head: train.body.position, direction: direction, index: index)
                    var model = Mat4(columns: pose.rotation.columns.0, pose.rotation.columns.1, pose.rotation.columns.2,
                                     origin: Vec3(pose.origin - eye))
                    let last = index == TrainSpec.carCount - 1
                    if last { model = model * Mat4.translation(0, 0, RollingStock.bodyLength) * Mat4.rotationY(.pi) }
                    let carChainage = line.chainage(train.body.position - (Double(index) + 0.5) * TrainSpec.carLength, direction)
                    let lights = world.lightIndices(near: carChainage)
                    let ambient = world.ambient(at: carChainage)
                    let mesh = index == 0 || last ? stock.cabCar : stock.middleCar
                    scene.worldDraws.append(DrawItem(mesh: mesh, model: model, space: SPACE_WORLD, lights: lights, ambient: ambient))
                    if index == 0 || last {
                        let tint = index == 0 ? Vec4(1.0, 0.93, 0.82, 1) : Vec4(1.0, 0.02, 0.01, 0.12)
                        scene.worldDraws.append(DrawItem(mesh: stock.lamps, model: model, space: SPACE_WORLD, lights: lights, ambient: ambient, tint: tint))
                        for x in [Float(-0.74), 0.74] {
                            let p = model.transformPoint(Vec3(x, 1.34, -0.05))
                            let color: Vec3 = index == 0 ? Vec3(1.0, 0.93, 0.82) * 26 : Vec3(1.0, 0.02, 0.01) * 5
                            scene.sprites.append(SpriteInstance(positionRadius: Vec4(p, index == 0 ? 0.34 : 0.2), color: Vec4(color, 2.0)))
                        }
                    }
                    if index == 0 {
                        let forward = -pose.rotation.columns.2
                        let p = pose.origin + DVec3(pose.rotation * Vec3(0, 1.34, -0.1))
                        let lamp = WorldLight(kind: .spot, position: p, direction: simd_normalize(forward - pose.rotation.columns.1 * 0.03),
                                              color: lightTint(4600) * 300, range: 130, radius: 0.5,
                                              outerAngle: radians(75), spotExponent: 9, spotFlood: 0.03)
                        headlights.append((simd_length(Vec3(p - eye)), lamp))
                    }
                }
            }
        }
        headlights.sort { $0.distance < $1.distance }
        for candidate in headlights.prefix(2) where candidate.distance < 260 {
            scene.dynamicLights.append(candidate.light.gpu(relativeTo: eye))
        }
    }
}

extension Game {
    /// Extra scenario switches for offscreen captures.
    func configureForCapture(_ arguments: [String]) {
        func value(_ name: String) -> String? {
            guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        if arguments.contains("--no-cab") { showCab = false }
        let direction: Direction = value("--dir") == "reverse" ? .reverse : .forward
        let station = value("--station").flatMap { Int($0) } ?? 0
        startRun(direction: direction, difficulty: .standard, startStation: station, seed: 21)
        hud.toasts = []
        if let offset = value("--offset").flatMap({ Double($0) }) { session.debugMove(by: offset) }
        if let u = value("--u").flatMap({ Double($0) }) { session.debugMove(to: u) }
        if let speed = value("--speed").flatMap({ Double($0) }) { session.debugSetSpeed(speed / 3.6) }
        if let yaw = value("--yaw").flatMap({ Float($0) }) { view.yaw = radians(yaw) }
        if let pitch = value("--pitch").flatMap({ Float($0) }) { view.pitch = radians(pitch) }
        if let fov = value("--fov").flatMap({ Float($0) }) { view.fov = radians(fov) }
        viewTarget = view
        if arguments.contains("--no-blur") { post.motionBlur = false }
        if let scale = value("--scale").flatMap({ Float($0) }) { renderScale = scale }
        if arguments.contains("--no-fx") { post.sharpUpscaling = false }
        if let seconds = value("--simulate").flatMap({ Double($0) }) {
            // Let traffic and signals evolve before the frame is taken.
            var t = 0.0
            while t < seconds {
                session.step(dt: 1.0 / 30.0, input: DriverInput(), line: line)
                t += 1.0 / 30.0
            }
            session.events.removeAll()
        }
        guard let cab else { return }
        if let passengers = value("--pax").flatMap({ Int($0) }) { session.debugSetPassengers(passengers) }
        if let page = value("--tech").flatMap({ Int($0) }).flatMap({ TechnicalPage(rawValue: $0) }) { cab.technicalPage = page }
        if let page = value("--svc").flatMap({ Int($0) }).flatMap({ ServicePage(rawValue: $0) }) { cab.servicePage = page }
        if let mode = value("--mode").flatMap({ Int($0) }) { cab.mode = clamp(mode, 0, 2) }
        if arguments.contains("--cab-light") { cab.cabLight = true }
        if arguments.contains("--no-headlights") { cab.headlights = false }
        if let n = value("--notch").flatMap({ Int($0) }) { cab.setNotch(n) }
        if let p = value("--panel").flatMap({ Int($0) }) { cab.panelLight = p }
        world.applySignals(session.signalling.aspects, direction: session.direction)
        world.applySignals(session.oncoming.signalling.aspects, direction: session.direction.opposite)
        syncCabFromSession(snap: true)
        paused = arguments.contains("--frozen")
    }
}
