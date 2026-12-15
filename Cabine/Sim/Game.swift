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
    /// Look closely at one of the three displays, or away from it again.
    case viewTechnical, viewInstruments, viewService
    /// The radio to the control centre: call it or take its call, acknowledge a written instruction, call
    /// it in emergency.
    case radioCall, radioAcknowledge, radioEmergency
    /// Putting a stabled train into service: its service switch, and the button that closes its line breakers.
    case serviceSwitch, closeBreakers
    /// The DÉLESTAGE switch, turned over: it sheds the low-voltage load, or takes it up again.
    case toggleLoadShedding

    /// Actions that stay active while their key or button is held.
    var isMomentary: Bool {
        switch self {
        case .horn, .vigilance, .depart, .openDoorsLeft, .openDoorsRight, .closeDoors,
             .technicalPagePrevious, .technicalPageNext, .servicePagePrevious, .servicePageNext,
             .lookLeft, .lookRight, .lookUp, .lookDown, .zoomIn, .zoomOut,
             .radioCall, .radioAcknowledge, .radioEmergency, .closeBreakers: true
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
    /// Under CBTC: metres to the end of the movement authority, in place of the signal; -1 when the way is
    /// clear as far as an authority reaches.
    var authority: Int?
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
    /// In PCC mode, how the game stands with its control centre, for the start panel; nil otherwise.
    var centre: Centre.Summary?
    var centreAddress = ""

    fileprivate func set<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<HUDModel, T>, _ value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
}

/// What the Train Systems window shows: the state of the rame's systems, refreshed a few times a second.
@Observable @MainActor
final class SystemsModel {
    /// Nil until a service is running.
    var snapshot: TrainSystems?
    /// The train's link to the control centre, for the Network pane.
    var link: PCCLink?
}

/// Where the driver is looking.
struct ViewState {
    var yaw: Float = 0                  // radians, positive looks right
    var pitch: Float = radians(-10)     // radians, positive looks up
    var fov: Float = radians(64)        // vertical field of view
    /// How far the driver's head has moved from its place, in cab space: it leans in to read a display.
    var lean = Vec3.zero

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
    /// The people on the platforms.
    let crowd: Crowd?
    let hud = HUDModel()
    let systems = SystemsModel()

    private(set) var session: Session
    /// True until the player starts a run: the scene is alive but the controls are inert.
    private(set) var isAttract = true
    /// How often something goes wrong with the link to the control centre in the services started from now on.
    var incidents = PCCLink.Incidents.none
    /// The real control centre the game is connected to, in PCC mode (Centre.swift); nil when the game runs
    /// its own wayside. The services started while there is one take their other trains and their movement
    /// authority from it.
    private(set) var centre: CentreClient?
    var paused = false

    var time: Double = 0
    var view = ViewState.home
    private var viewTarget = ViewState.home
    /// The display the driver has turned to look at closely, if any, and the view to go back to from it.
    private(set) var focus: CabControlID?
    private var viewBeforeFocus = ViewState.home
    /// Seconds left of the turn towards a display, or away from it, which is taken more slowly than a look.
    private var focusTurn = 0.0
    /// Width over height of the view the scene is drawn in: what a display must fit when it is looked at.
    var viewAspect: Float = 16.0 / 9.0
    var showCab = true
    var post = PostSettings()
    var renderScale: Float = 1
    var reduceMotion = false
    var cameraCutPending = true
    /// Short prompts that walk a new driver through the first station-to-station run.
    var coaching = true
    private var coachStep = 0
    /// True once the driver has been told that, on PA, DÉPART hands the train to the automatic driver.
    private var coachedHandOver = false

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
    /// What the automatic driver asks of the train, eased, which is what the lever is moved to show.
    private var leverCommand = 0.0
    /// The refresh tick at which the service display's picture of the line was last taken.
    private var routeDrawn = -1
    /// The set that worked the last service, so that the next is given another.
    private var lastRame: Int?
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
        crowd = Crowd(materials: materials, renderer: renderer)
        worldMaterials = materials.count
        world = World(line: line, materials: materials, renderer: renderer, textures: textures, seed: seed ?? .random(in: 0 ... .max))
        session = Session(line: line, direction: .forward, difficulty: .standard)
        syncCabFromSession(snap: true)
    }

    /// Replaces the line with another from `LineCatalog`, and returns to the idle scene at its first station.
    /// Nothing is kept of the old line: its geometry, textures and materials go.
    /// - Parameter again: true builds the line even when it bears the id of the present one, as when a
    ///   control centre has handed over its own line of that id.
    func load(line id: String, again: Bool = false) {
        guard again || id != line.id else { return }
        world.dispose()
        materials.truncate(to: worldMaterials)
        line = LineCatalog.line(id)
        world = World(line: line, materials: materials, renderer: renderer, textures: textures, seed: worldSeed ?? .random(in: 0 ... .max))
        rollingStock?.show(line)
        endRun()
        centre?.use(line.described())
    }

    // MARK: The control centre

    /// Connects the game to a real control centre at `address` (`host`, or `host:port`), or, given nil, has
    /// it run its own wayside again. It is the services started from then on that it applies to.
    /// - Parameter cab: this cab's lasting identity and the name the control centre shows for it; the app's own
    ///   unless a tool gives another.
    func connect(to address: String?, cab: (id: String, name: String)? = nil) {
        wantedCentre = (address, cab)
        // A service that is running on a control centre keeps it to its end.
        if isAttract || !session.supervised { settleCentre() }
    }

    /// Where the control centre is to be, as last asked; and the change made, if one is owed.
    private var wantedCentre: (address: String?, cab: (id: String, name: String)?)?

    private func settleCentre() {
        guard let wanted = wantedCentre else { return }
        wantedCentre = nil
        guard let address = wanted.address else {
            centre?.stop()
            centre = nil
            return
        }
        let (host, port) = CentreClient.parse(address)
        // The cab's identity is taken before anything is done with it. The first time it is asked for it is
        // made and kept, and keeping a setting tells the app that its settings have changed, which brings
        // it back here before this has finished: the client is then made there, and found here.
        let identity = wanted.cab ?? Game.cabIdentity
        if let centre, centre.host == host, centre.port == port { return }
        centre?.stop()
        let client = CentreClient(address: address, cab: identity, line: line.described())
        client.start()
        centre = client
    }

    /// What this cab is to a control centre: an identifier made once and kept, and the name of the Mac.
    static var cabIdentity: (id: String, name: String) {
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: "cabIdentity") ?? UUID().uuidString
        if defaults.string(forKey: "cabIdentity") == nil { defaults.set(id, forKey: "cabIdentity") }
        return (id, Host.current().localizedName ?? "Cabine")
    }

    // MARK: Runs

    /// - Parameter prepare: true for a service that begins with the train stabled, for the driver to put
    ///   into service step by step.
    func startRun(direction: Direction, difficulty: Difficulty, startStation: Int = 0, seed: UInt64? = nil, prepare: Bool = false) {
        // Every service is worked by another set of the fleet: a service drawn from the clock is drawn again
        // if that gives it the set that worked the last one.
        settleCentre()
        var drawn = seed ?? UInt64(Date().timeIntervalSince1970)
        if seed == nil, RameIdentity(seed: drawn, direction: direction).number == lastRame { drawn &+= 1 }
        // Nor is it given the number of another cab's train, when a control centre says which those are.
        if seed == nil, let cabs = centre?.state.trains.filter({ $0.kind == "cab" }).map(\.rame), !cabs.isEmpty {
            var tries = 0
            while cabs.contains(RameIdentity(seed: drawn, direction: direction).number), tries < Rame.fleet {
                drawn &+= 1
                tries += 1
            }
        }
        session = Session(line: line, direction: direction, difficulty: difficulty, startStation: startStation, seed: drawn, incidents: incidents,
                          prepare: prepare, supervised: centre != nil)
        lastRame = session.systems.rame.number
        centre?.join(track: Line.track(for: direction), station: session.stationIndex, rame: session.systems.rame.number)
        crowd?.reset(seed: worldSeed ?? drawn)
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
            // A train to be put into service is found as it was left: asleep, its reverser at neutral.
            cab.inService = !prepare
            if prepare { cab.reverser = 1 }
            // Nothing of its load is shed: the check-list has the driver see to that.
            cab.loadShedding = false
        }
        view = .home
        viewTarget = .home
        focus = nil
        cameraCutPending = true
        accumulator = 0
        coachStep = 0
        coachedHandOver = false
        coachedStep = nil
        syncCabFromSession(snap: true)
        if !prepare {
            post(text: "\(session.currentStation.name): passengers are boarding. Wait for the DÉPART lamp.", style: .info, duration: 7)
        }
    }

    /// The step of putting the train into service that the driver was last told how to do, and when.
    private var coachedStep: Session.Preparation?
    private var coachedAt = 0.0

    /// For pictures and checks: the game puts the train into service by itself, working the desk a step at
    /// a time as a driver would, a moment after each step is asked for.
    var demonstratesPreparation = false

    private func demonstratePreparation() {
        guard demonstratesPreparation, let cab, let step = session.preparation, session.preparationClock > 1.5 else { return }
        switch step {
        case .asleep: cab.inService = true
        case .starting, .charging: break
        case .breakers: edges.breakers = true
        case .loadShedding: if cab.stepRotary(.loadShedding, by: -1) { pendingClicks += 1 }
        case .brakeTest: cab.setNotch(session.preparationClock < 5 ? -5 : 0)
        case .vigilanceTest: edges.vigilance = true
        case .radioCheck: if session.link.voice == .standby { edges.radioCall = true }
        case .departure:
            cab.reverser = 2
            edges.openRight = true
        }
    }

    private func coach() {
        // Putting a train into service is coached whatever the setting: it was asked for with its steps.
        // Each step is told when it begins, and again if nothing has come of it after a while.
        if !isAttract, let step = session.preparation {
            if step != coachedStep || time - coachedAt > 24 {
                coachedStep = step
                coachedAt = time
                if step == .loadShedding, cab?.loadShedding == false {
                    // The switch is found where it should be: the check passes by itself, and the driver
                    // is only told that it is being made.
                    post(text: "Load shedding check: DÉLESTAGE is on 0, nothing is shed.", style: .info, duration: 6)
                } else {
                    post(text: step.instruction, style: .info, duration: 22)
                }
            }
            return
        }
        guard coaching, !isAttract, coachStep < 5 else { return }
        let s = session
        guard !s.autopilot else { return }
        // With the selector on PA the driver gives the departure and the train drives itself to the next
        // platform: a driver told to push the controller forward there would be driving by hand, with
        // nothing keeping the train to its limits. (Under CA the train has itself by now.)
        let handsOver = cab.map { DrivingMode(rawValue: $0.mode) == .semiAutomatic } ?? false
        let departure: LocalizedStringResource = "Doors locked. Press DÉPART (D): the train drives itself to the next station."
        switch coachStep {
        case 0:
            if s.departureReady && s.doors.phase == .open {
                post(text: "Boarding is complete. Close the doors (C).", style: .info, duration: 8)
                coachStep = 1
            }
        case 1:
            if s.doors.isClosed && s.train.isStopped {
                post(text: handsOver ? departure : "Doors locked. Push the controller forward (W) to move off.", style: .info, duration: 8)
                coachedHandOver = handsOver
                coachStep = 2
            }
        default:
            // The stop comes however the train got there: by hand, slowly enough to have had none of the
            // prompts on the way, or under PA, which lets go at the platform and leaves the doors to the driver.
            if s.arrived && s.train.isStopped && s.doors.isClosed && !s.servingStation {
                post(text: "Stopped at the platform. Open the right-hand doors (E).", style: .info, duration: 8)
                coachStep = 5
            } else if handsOver && !coachedHandOver && s.servingStation && s.doors.isClosed && s.train.isStopped {
                // The selector was turned to PA after the doors were locked.
                post(text: departure, style: .info, duration: 8)
                coachedHandOver = true
            } else if coachStep == 2 && s.train.speed > 11 {
                post(text: "Return to 0 (N) to coast. Speed limits are on boards on the right-hand wall.", style: .info, duration: 8)
                coachStep = 3
            } else if coachStep <= 3 && !s.servingStation && s.distanceToStop < 230 && s.train.speed > 5 {
                post(text: "Station ahead: brake (S) and stop with the yellow marker beside your window.", style: .info, duration: 9)
                coachStep = 4
            }
        }
    }

    /// Returns to the idle scene shown behind the start screen.
    func endRun() {
        centre?.leave(reason: session.finished ? "finished" : "ended")
        isAttract = true
        paused = false
        settleCentre()
        session = Session(line: line, direction: .forward, difficulty: .standard)
        crowd?.reset(seed: worldSeed ?? UInt64(Date().timeIntervalSince1970))
        cab?.setNotch(0)
        cab?.emergencyLatched = false
        cab?.loadShedding = false
        focus = nil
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
        case .radioCall: .radioCall
        case .radioAcknowledge: .radioAcknowledge
        case .radioEmergency: .radioEmergency
        case .closeBreakers: .breakers
        default: nil
        }
    }

    /// Sends the control centre a coded report.
    func send(_ report: PCCLink.Report) {
        guard !isAttract, !paused else { return }
        edges.report = report
        activity = true
        pendingClicks += 1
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
            if pressed {
                viewTarget = .home
                focus = nil
            }
            return
        case .viewTechnical, .viewInstruments, .viewService:
            if pressed && !isAttract && !paused {
                toggleFocus(action == .viewTechnical ? .technicalDisplay : (action == .viewInstruments ? .instrumentDisplay : .serviceDisplay))
            }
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
        case .serviceSwitch:
            turnServiceSwitch(to: !cab.inService)
        case .toggleLoadShedding:
            if cab.stepRotary(.loadShedding, by: cab.loadShedding ? -1 : 1) { pendingClicks += 1 }
        default:
            break
        }
    }

    /// Turns the service switch, by its key, by a click or by scrolling over it. It only does anything to a
    /// train that is being put into service: one that is in service stays in service, with its passengers
    /// aboard, and the knob stays on 1. (`quiet` leaves that unsaid: scrolling would say it over and over.)
    private func turnServiceSwitch(to on: Bool, quiet: Bool = false) {
        guard let cab else { return }
        guard session.preparation != nil else {
            if !quiet { post(text: "The train is in service: the service switch stays on 1", style: .info) }
            return
        }
        if cab.stepRotary(.serviceSwitch, by: on ? 1 : -1) { pendingClicks += 1 }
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
        case .radioCall: edges.radioCall = true
        case .radioAcknowledge: edges.radioAcknowledge = true
        case .radioEmergency: edges.radioEmergency = true
        case .breakers: edges.breakers = true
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
        return (CabFrame.eye + view.lean, lookMatrix().transformDirection(local))
    }

    /// Projects a cab-space point to normalised device coordinates.
    private func project(_ p: Vec3, aspect: Float) -> Vec2? {
        let v = lookMatrix().rigidInverse.transformDirection(p - CabFrame.eye - view.lean)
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
        // Working a control tells the vigilance device the driver is there; looking at a display does not.
        if case .display = control.kind {} else { activity = true }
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
            if id == .serviceSwitch {
                // A switch of two positions: a click on either side turns it over, if the train lets it.
                turnServiceSwitch(to: !cab.inService)
            } else if cab.stepRotary(id, by: delta) || cab.stepRotary(id, by: -delta) {
                pendingClicks += 1
            }
        case .mushroom:
            perform(.emergencyBrake)
        case .display:
            toggleFocus(id)
        }
        return true
    }

    // MARK: Looking at a display

    /// The view that puts a display in the middle of what the driver sees, as large as the window lets it be:
    /// the driver leans in to where it reads best, and looks at the middle of its glass.
    private func viewState(facing control: CabControl, size: Vec2) -> ViewState? {
        guard let cab, let eye = CabFrame.readingPoint(control.id) else { return nil }
        let toward = cab.hitCenter(control) - eye
        let distance = simd_length(toward)
        guard distance > 0.05 else { return nil }
        // The glass fills nine tenths of the view's height or of its width, whichever it reaches first.
        let fromHeight = 2 * atan(size.y / 2 / distance / 0.9)
        let fromWidth = 2 * atan(size.x / 2 / distance / 0.9 / max(viewAspect, 0.3))
        return ViewState(yaw: atan2(toward.x, -toward.z), pitch: asin(toward.y / distance), fov: max(fromHeight, fromWidth),
                         lean: eye - CabFrame.eye)
    }

    /// Turns the driver's eyes to a display, close enough to read it, or back to where they were looking
    /// if it is the one they are already on. Turning to another display keeps the view to go back to.
    func toggleFocus(_ id: CabControlID) {
        guard let cab, let control = cab.control(id), case let .display(size) = control.kind else { return }
        if focus == id {
            viewTarget = viewBeforeFocus
            focus = nil
        } else if let facing = viewState(facing: control, size: size) {
            if focus == nil { viewBeforeFocus = viewTarget }
            viewTarget = facing
            focus = id
        } else {
            return
        }
        focusTurn = 0.7
        // With Reduce Motion the view is simply there, without the sweep across the cab.
        if reduceMotion { view = viewTarget }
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
    /// It moves in silence: the click of a detent is the sound of a hand on the lever, and no hand is on it.
    private func workLever(_ dt: Double) {
        guard let cab else { return }
        guard !isAttract, let command = session.automaticCommand else {
            cab.followAutomatic(nil)
            return
        }
        // The driver has just taken the lever: the session lets go at its next step.
        guard !edges.controllerMoved else { return }
        let held = cab.leverNotch
        if cab.autoNotch == nil {
            cab.followAutomatic(held)
            leverCommand = command
        }
        // The lever follows the command a fifth of a second behind, so that it settles into a notch and
        // stays there while the command finds its level.
        leverCommand += (command - leverCommand) * damp(5, dt)
        leverClock = min(leverClock + dt, Game.leverStep)
        let wanted = TrainSpec.notch(nearest: leverCommand, from: held)
        if wanted != held && leverClock >= Game.leverStep {
            leverClock = 0
            cab.followAutomatic(held + (wanted > held ? 1 : -1))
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
                if id == .serviceSwitch {
                    if (step > 0) != cab.inService { turnServiceSwitch(to: step > 0, quiet: true) }
                } else if cab.stepRotary(id, by: step) {
                    pendingClicks += 1
                    activity = true
                }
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
        // A display being looked at may be brought closer than the view through the windscreen ever is.
        viewTarget.fov = clamp(viewTarget.fov + delta, focus == nil ? radians(22) : min(viewTarget.fov, radians(22)), radians(80))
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
        focusTurn = max(0, focusTurn - dt)
        let ease = damp(focusTurn > 0 ? 7 : 14, Float(dt))
        view.yaw += (viewTarget.yaw - view.yaw) * ease
        view.pitch += (viewTarget.pitch - view.pitch) * ease
        view.fov += (viewTarget.fov - view.fov) * ease
        view.lean += (viewTarget.lean - view.lean) * ease

        // In PCC mode the service runs on what the control centre has told the cab by now, and takes its
        // operator's orders.
        if !isAttract, session.supervised {
            session.centre = centre?.state
            for order in centre?.takeOrders() ?? [] { session.receive(order) }
        }
        if !paused {
            demonstratePreparation()
            stepSimulation(dt)
            workLever(dt)
            coach()
        }
        // Then the control centre is told of the train. A service that has reached its terminus is over.
        if let centre {
            let serving = !isAttract && session.supervised
            if serving, session.finished { centre.leave(reason: "finished") }
            centre.update(dt: frameDt, session: serving && !session.finished ? session : nil, paused: paused,
                          events: serving ? session.takeReports() : [])
        }
        // While the game is paused the people hold still, but they are there: a picture taken frozen has
        // its platforms peopled too.
        crowd?.update(dt: paused ? 0 : Float(dt), session: session, line: line)
        updateCameraMotion(Float(dt))
        syncCabFromSession(snap: false)
        cab?.update(dt: Float(dt))
        if let p = pointer { pointerMoved(ndc: p.ndc, aspect: p.aspect) }
        updateHUD()
        systemsTimer += dt
        if systemsTimer >= 0.25 {
            systemsTimer = 0
            systems.snapshot = isAttract ? nil : session.systems
            systems.link = isAttract ? nil : session.link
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
                input.serviceSwitch = cab.inService
                input.loadShedding = cab.loadShedding
            }
            if first {
                input.vigilance = edges.vigilance
                input.depart = edges.depart
                input.openLeft = edges.openLeft
                input.openRight = edges.openRight
                input.closeDoors = edges.closeDoors
                input.radioCall = edges.radioCall
                input.radioAcknowledge = edges.radioAcknowledge
                input.radioEmergency = edges.radioEmergency
                input.report = edges.report
                input.breakers = edges.breakers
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
        world.applySignals(session.signalling, direction: session.direction)
        world.applySignals(session.oncoming.signalling, direction: session.direction.opposite)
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
        // Glance slightly into curves, unless the eyes are on a display.
        let goal = focus == nil ? clamp(curvature * 9, -0.16, 0.16) * scale : 0
        curveYaw += (goal - curveYaw) * damp(focus == nil ? 1.6 : 6, dt)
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
        // A train being put into service: dark while it sleeps, every lamp lit for a moment as it wakes, and
        // no line voltage on it until its breakers are closed.
        let asleep = s.preparation == .asleep
        let starting = s.preparation == .starting
        let live = s.preparation.map { $0.rawValue > Session.Preparation.breakers.rawValue } ?? true
        defer {
            if asleep {
                for lamp in CabLamp.allCases { cab.lampLevels[lamp.rawValue] = 0 }
                for key in cab.buttonLevels.keys { cab.buttonLevels[key] = 0 }
            } else if starting && s.preparationClock < 2.5 {
                for lamp in CabLamp.allCases { cab.lampLevels[lamp.rawValue] = 1 }
            } else if !live {
                cab.lampLevels[CabLamp.lineVoltage.rawValue] = 0
            }
        }
        cab.lampLevels[CabLamp.lineVoltage.rawValue] = 1
        // The load shed shows in the cab: its lamp is lit, and the cab's own lighting is down to its
        // emergency level with the saloons' (`Cab.shed`).
        cab.lampLevels[CabLamp.shedding.rawValue] = s.systems.shedding ? 1 : 0
        cab.shed = s.systems.shedding
        cab.lampLevels[CabLamp.doors.rawValue] = s.doors.isClosed ? 0 : 1
        cab.lampLevels[CabLamp.brake.rawValue] = s.brakeCylinder > 0.25 ? 1 : 0
        cab.lampLevels[CabLamp.emergency.rawValue] = (s.emergencyActive || driverEmergency) ? 1 : 0
        cab.lampLevels[CabLamp.vigilance.rawValue] = s.vigilanceAlarm ? flash : 0
        cab.lampLevels[CabLamp.overspeed.rawValue] = s.overspeed || s.curveWarning ? flash : 0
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
        // The radio: the call button flashes while the control centre rings and stays lit through a call;
        // the acknowledge button flashes while a written instruction waits.
        switch s.link.voice {
        case .standby: cab.buttonLevels[.radioCall] = 0.04
        case .ringing: cab.buttonLevels[.radioCall] = flash
        case .calling, .talking: cab.buttonLevels[.radioCall] = 0.8
        }
        cab.buttonLevels[.radioAcknowledge] = s.link.unacknowledged > 0 ? flash : 0.03
        cab.buttonLevels[.radioEmergency] = 0.05
        // The breakers' button is lit while they are closed, and flashes when it is waiting to be pressed.
        cab.buttonLevels[.breakers] = s.preparation == .breakers ? flash : (live ? 0.45 : 0)

        cab.systems = s.systems
        cab.link = s.link
        cab.showCarNumber(s.systems.rame.cars[0])

        // The instrument display, each figure rounded to the step it shows.
        var dash = CabDash.Data()
        dash.speed = (cab.speedKmh * 4).rounded() / 4
        dash.limit = Int((s.speedLimit(line: line) * 3.6).rounded())
        dash.lineSpeed = Int((line.lineSpeed * 3.6).rounded())
        dash.mainReservoir = (Float(s.mainReservoir) * 20).rounded() / 20
        dash.brakeCylinder = (Float(s.brakeCylinder) * 20).rounded() / 20
        dash.current = (Float(s.current) / 5).rounded() * 5
        dash.voltage = (Float(s.systems.supply.voltage) / 2).rounded() * 2
        dash.breakersOpen = !live
        dash.parked = s.preparation != nil
        dash.mode = (DrivingMode(rawValue: cab.mode) ?? .manual).code
        dash.automatic = s.autopilot
        dash.notch = Game.notchLabel(cab.leverNotch)
        dash.emergency = s.emergencyActive || driverEmergency
        // The displays of a train being put into service: dark, then starting, a step of a tenth at a time.
        let boot: Int? = asleep ? 0 : (starting ? max(1, Int(s.preparationClock / Session.startingTime * 10) * 10) : nil)
        dash.boot = boot
        dash.controlled = s.underControl
        if let room = s.authorityRoom, let ceiling = s.permittedSpeed {
            dash.permitted = Int((ceiling * 3.6).rounded(.down))
            dash.room = s.link.authority?.limit == .horizon ? nil : Int(max(room, 0) / 10) * 10
        }
        cab.dash = dash

        var d = CabDisplayData()
        d.boot = boot
        if let step = s.preparation, boot == nil {
            d.preparation = step.rawValue
            if step == .charging {
                d.preparationNote = String(format: "%.1f / %.1f bar", (s.mainReservoir * 10).rounded(.down) / 10, Session.workingPressure).replacingOccurrences(of: ".", with: ",")
            } else if step == .loadShedding {
                // Where the switch stands, and what to do about it if that is not on 0.
                d.preparationNote = cab.loadShedding ? "SUR 1 · REMETTRE SUR 0" : "SUR 0"
            } else if step == .brakeTest, let stage = s.brakeTestStage(notch: cab.notch) {
                d.preparationNote = Game.brakeTestNote(stage, cylinder: s.brakeCylinder)
            } else if step == .radioCheck {
                d.preparationNote = s.link.voice == .standby ? "" : (s.link.voice == .calling ? "APPEL EN COURS" : "EN COMMUNICATION")
            }
        }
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
        d.automatic = s.autopilot
        if s.emergencyActive || driverEmergency {
            d.message = "FREINAGE D'URGENCE"
        } else if s.overspeed {
            d.message = "SURVITESSE"
        } else if s.curveWarning {
            d.message = "FREINEZ · FIN D'AUTORISATION"
        } else if s.heldAtPlatform {
            d.message = "RETENUE À QUAI"
        } else if s.haltingForAuthority {
            d.message = "ARRÊT · AUTORISATION PERDUE"
        } else if s.autopilot {
            d.message = mode == .automatic ? "CONDUITE AUTO" : "PILOTAGE AUTO"
        } else if cab.reverser != 2 && s.train.isStopped {
            // Nothing will move, by hand or automatically, until a forward direction is selected.
            d.message = cab.reverser == 0 ? "INVERSEUR SUR AR" : "INVERSEUR AU NEUTRE"
        } else if s.departureReady {
            d.message = "DÉPART AUTORISÉ"
        } else if s.systems.shedding {
            // With nothing more pressing to say, the display recalls that the load is shed.
            d.message = "DÉLESTAGE EN SERVICE"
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

    /// What the check-list says of the brake test in hand: what the driver is to do next, and the pressure
    /// to watch while doing it. While the brake is coming on that is the pressure in the cylinders against
    /// the one they have to reach, so that the driver holds the controller until they have.
    nonisolated static func brakeTestNote(_ stage: Session.BrakeTestStage, cylinder: Double) -> String {
        func bar(_ tenths: Double) -> String { String(format: "%.1f", tenths / 10).replacingOccurrences(of: ".", with: ",") }
        let reading = "CF " + bar((cylinder * 10).rounded())
        // The pressure to reach, to the tenth above: the reading shows it from the moment it is reached.
        let wanted = bar((Session.appliedPressure * 10 - 1e-6).rounded(.up))
        switch stage {
        case .apply: return "SERRER À F5 · \(reading) / \(wanted) bar"
        case .hold: return "MAINTENIR · \(reading) / \(wanted) bar"
        case .release: return "DESSERRER À 0 · \(reading) bar"
        case .emptying: return "DESSERRAGE · \(reading) bar"
        }
    }

    static func notchLabel(_ notch: Int) -> String {
        notch == 0 ? "0" : (notch > 0 ? "T\(notch)" : (notch <= -6 ? "FU" : "F\(-notch)"))
    }

    private func updateHUD() {
        let s = session
        hud.set(\.centre, centre?.state.summary)
        hud.set(\.centreAddress, centre.map { "\($0.host):\($0.port)" } ?? "")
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
        if let room = s.authorityRoom {
            // Under CBTC the driver is shown the end of the movement authority, to the nearest ten metres.
            hud.set(\.signal, nil)
            hud.set(\.authority, s.link.authority?.limit == .horizon ? -1 : Int(max(room, 0) / 10) * 10)
        } else if let next = s.signalling.next(after: s.train.position) {
            hud.set(\.authority, nil)
            hud.set(\.signal, next.aspect)
            hud.set(\.signalDistance, Int(next.spec.position - s.train.position))
        } else {
            hud.set(\.authority, nil)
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
        let cameraPosition = pose.origin + DVec3(pose.rotation * (CabFrame.eye + view.lean))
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
            world.applySignals(session.signalling, direction: direction)
            world.applySignals(session.oncoming.signalling, direction: direction.opposite)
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
        // A stabled train shows no lights.
        if cab?.headlights ?? true, session.preparation != .asleep {
            let forward = -pose.rotation.columns.2
            let aim = simd_normalize(forward - pose.rotation.columns.1 * 0.035)
            for x in [Float(-0.74), 0.74] {
                let p = pose.origin + DVec3(pose.rotation * Vec3(x, 1.32, -0.06))
                let lamp = WorldLight(kind: .spot, position: p, direction: aim, color: lightTint(4600) * 170, range: 150,
                                      radius: 0.07, outerAngle: radians(78), spotExponent: 9, spotFlood: 0.035)
                scene.dynamicLights.append(lamp.gpu(relativeTo: eye))
            }
        }

        // A study of the figures stands across both tracks: no train is drawn through it.
        if crowd?.study == nil { addTraffic(to: &scene, eye: eye, ownChainage: s) }
        crowd?.draw(into: &scene, eye: eye, world: world, line: line, around: s)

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
                    // The door leaves: those of the platform side, which is the train's right, slide apart
                    // as its doors open. The last car is turned end for end, so its own left is that side.
                    let slide = Float(train.doors) * RollingStock.leafTravel
                    var rightLeaves: [InstanceData] = [], leftLeaves: [InstanceData] = []
                    for centre in RollingStock.doorCentres {
                        for right in [true, false] {
                            let open = right != last ? slide : 0
                            for z in [centre - RollingStock.leafWidth - open, centre + open] {
                                let leaf = InstanceData(model: model * Mat4.translation(0, 0, z), tint: Vec4(1, 1, 1, 1), misc: .zero)
                                if right { rightLeaves.append(leaf) } else { leftLeaves.append(leaf) }
                            }
                        }
                    }
                    scene.worldDraws.append(DrawItem(mesh: stock.rightLeaf, model: .identity, space: SPACE_WORLD, lights: lights, ambient: ambient,
                                                     instances: rightLeaves))
                    scene.worldDraws.append(DrawItem(mesh: stock.leftLeaf, model: .identity, space: SPACE_WORLD, lights: lights, ambient: ambient,
                                                     instances: leftLeaves))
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
        if let study = value("--figures").flatMap({ Int($0) }) {
            crowd?.study = study
            crowd?.studyDirection = direction
        }
        let station = value("--station").flatMap { Int($0) } ?? 0
        let prepare = arguments.contains("--prepare")
        startRun(direction: direction, difficulty: .standard, startStation: station, seed: 21, prepare: prepare)
        // A train being put into service, woken at once; or put into service by the game itself.
        if arguments.contains("--wake") { cab?.inService = true }
        demonstratesPreparation = arguments.contains("--demonstrate")
        // A service begins with the train signing in to the network, which takes it some six seconds, and
        // until then it is on the lineside signals. A picture is of a train in its ordinary state: it is
        // given that time at its platform first, unless it is the putting into service that is to be shown.
        if !prepare {
            for _ in 0..<(8 * 30) { session.step(dt: 1.0 / 30.0, input: DriverInput(), line: line) }
            session.events.removeAll()
        }
        hud.toasts = []
        if let offset = value("--offset").flatMap({ Double($0) }) { session.debugMove(by: offset) }
        if let u = value("--u").flatMap({ Double($0) }) { session.debugMove(to: u) }
        if let speed = value("--speed").flatMap({ Double($0) }) { session.debugSetSpeed(speed / 3.6) }
        // Wherever it has been put, it holds the movement authority for that place.
        session.debugRenewAuthority()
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
        if let name = value("--fault"), let fault = PCCLink.Fault.allCases.first(where: { String(describing: $0) == name }) {
            session.debugFault(fault, for: 120)
        }
        if let page = value("--tech").flatMap({ Int($0) }).flatMap({ TechnicalPage(rawValue: $0) }) { cab.technicalPage = page }
        if let page = value("--svc").flatMap({ Int($0) }).flatMap({ ServicePage(rawValue: $0) }) { cab.servicePage = page }
        if let mode = value("--mode").flatMap({ Int($0) }) { cab.mode = clamp(mode, 0, 2) }
        if arguments.contains("--cab-light") { cab.cabLight = true }
        if arguments.contains("--shed") { cab.loadShedding = true }
        if arguments.contains("--dials") { cab.instruments = .dials }
        if let name = value("--look"), let id = CabControlID.allCases.first(where: { String(describing: $0) == name }) {
            toggleFocus(id)
            view = viewTarget
        }
        if arguments.contains("--no-headlights") { cab.headlights = false }
        if let n = value("--notch").flatMap({ Int($0) }) { cab.setNotch(n) }
        if let p = value("--panel").flatMap({ Int($0) }) { cab.panelLight = p }
        world.applySignals(session.signalling, direction: session.direction)
        world.applySignals(session.oncoming.signalling, direction: session.direction.opposite)
        syncCabFromSession(snap: true)
        paused = arguments.contains("--frozen")
    }
}
