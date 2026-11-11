//
//  AppModel.swift
//  Cabine
//
//  App-level state shared by the window, the menus and Settings: which screen is showing, the options
//  for the next service, and the bridge to the game.
//

import SwiftUI
import Observation

enum AppPhase: Equatable {
    case loading
    case title
    case driving
    case paused
    case summary
}

/// Keys for values stored in UserDefaults (edited in Settings with @AppStorage).
enum SettingsKey {
    static let line = "line"
    static let difficulty = "difficulty"
    static let direction = "direction"
    static let showAids = "showDrivingAids"
    static let showHints = "showControlHints"
    static let renderScale = "renderScale"              // 0 = automatic, otherwise a percentage
    static let motionBlur = "motionBlur"
    static let ambientOcclusion = "ambientOcclusion"
    static let bloom = "bloomStrength"
    static let cabSway = "cabSway"
    static let volume = "masterVolume"
    static let announcements = "stationAnnouncements"
    static let lookSensitivity = "lookSensitivity"
    static let pauseInBackground = "pauseInBackground"
    static let digitalInstruments = "digitalInstruments"
    static let networkIncidents = "networkIncidents"
    static let prepareTrain = "prepareTrain"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            line: LineCatalog.fictional,
            difficulty: Difficulty.standard.rawValue,
            direction: Direction.forward.rawValue,
            showAids: true,
            showHints: true,
            renderScale: 0,
            motionBlur: true,
            ambientOcclusion: true,
            bloom: 1.0,
            cabSway: true,
            volume: 0.8,
            announcements: true,
            lookSensitivity: 1.0,
            pauseInBackground: true,
            digitalInstruments: true,
            networkIncidents: PCCLink.Incidents.occasional.rawValue,
            prepareTrain: false
        ])
    }
}

extension Difficulty {
    var title: LocalizedStringResource {
        switch self {
        case .relaxed: "Relaxed"
        case .standard: "Standard"
        case .expert: "Expert"
        }
    }

    var summary: LocalizedStringResource {
        switch self {
        case .relaxed: "Nothing brakes the train for you and unsafe door openings are blocked, though mistakes still cost points."
        case .standard: "Speed supervision, movement authority supervision and signal protection apply the emergency brake when you break the rules."
        case .expert: "Adds the driver vigilance device and a tighter timetable."
        }
    }
}

@Observable @MainActor
final class AppModel {
    var phase: AppPhase = .loading
    private(set) var game: Game?
    private(set) var audio: SoundEngine?
    var loadError: String?

    // Options for the next service
    /// The line it runs on: one of `LineCatalog.summaries`.
    private(set) var lineID: String
    var direction: Direction
    var difficulty: Difficulty
    var startStation = 0
    /// True for a service that begins with the train stabled, for the driver to put into service.
    var prepareTrain = UserDefaults.standard.bool(forKey: SettingsKey.prepareTrain)

    var showInspector = false
    var confirmEndService = false
    /// System showing in the Train Systems window.
    var systemsSection: SystemsSection? = .overview
    private(set) var summary: ScoreSheet?
    private(set) var summaryTitle = ""
    var controllerName: String?

    /// Set from the environment by the root view.
    var reduceMotion = false
    var reducedResources = false

    private var finishTimer: Double?
    @ObservationIgnored private var settingsObserver: (any NSObjectProtocol)?

    init() {
        SettingsKey.registerDefaults()
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: SettingsKey.line) ?? LineCatalog.fictional
        lineID = LineCatalog.summary(saved) == nil ? LineCatalog.fictional : saved
        difficulty = Difficulty(rawValue: defaults.integer(forKey: SettingsKey.difficulty)) ?? .standard
        direction = Direction(rawValue: defaults.integer(forKey: SettingsKey.direction)) ?? .forward
        settingsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySettings() }
        }
    }

    // MARK: Game lifecycle

    /// Called once by the Metal view when the renderer and world are ready.
    /// - Parameter sound: false leaves the sound engine out, for tools that only draw.
    func attach(_ game: Game, sound: Bool = true) {
        self.game = game
        if sound { audio = SoundEngine() }
        applySettings()
        phase = .title
    }

    func fail(_ message: String) {
        loadError = message
    }

    var line: Line? { game?.line }

    /// The selected line, as the catalogue describes it.
    var lineSummary: LineSummary { LineCatalog.summary(lineID) ?? LineCatalog.summaries[0] }

    /// Chooses the line for the next service. The scene behind the start panel moves to the new line's first
    /// station at once; nothing changes while a service is running.
    /// - Parameter remember: false leaves the saved choice alone, for tools that go through the lines.
    func selectLine(_ id: String, remember: Bool = true) {
        guard phase == .title, id != lineID, LineCatalog.summary(id) != nil, let game else { return }
        lineID = id
        if remember { UserDefaults.standard.set(id, forKey: SettingsKey.line) }
        startStation = 0
        game.load(line: id)
    }

    /// Stations a service in the selected direction can start from (every stop except the terminus).
    var startChoices: [Station] {
        guard let line else { return [] }
        return Array(line.stations(in: direction).dropLast())
    }

    var destinationName: String {
        line?.terminus(for: direction).name ?? ""
    }

    func startService() {
        guard let game else { return }
        let defaults = UserDefaults.standard
        defaults.set(difficulty.rawValue, forKey: SettingsKey.difficulty)
        defaults.set(direction.rawValue, forKey: SettingsKey.direction)
        startStation = min(startStation, max(startChoices.count - 1, 0))
        defaults.set(prepareTrain, forKey: SettingsKey.prepareTrain)
        game.startRun(direction: direction, difficulty: difficulty, startStation: startStation, prepare: prepareTrain)
        audio?.isMuted = false
        summary = nil
        finishTimer = nil
        phase = .driving
    }

    func togglePause() {
        switch phase {
        case .driving: pause()
        case .paused: resume()
        default: break
        }
    }

    func pause() {
        guard phase == .driving else { return }
        game?.paused = true
        audio?.isMuted = true
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        game?.paused = false
        audio?.isMuted = false
        phase = .driving
    }

    func restartService() {
        startService()
    }

    /// Abandons the current service and returns to the start screen.
    func endService() {
        game?.endRun()
        audio?.isMuted = false
        summary = nil
        finishTimer = nil
        phase = .title
    }

    var isServiceActive: Bool { phase == .driving || phase == .paused }

    func presentSummary(_ sheet: ScoreSheet, terminus: String) {
        summary = sheet
        summaryTitle = terminus
        finishTimer = nil
        phase = .summary
    }

    /// Runs once per rendered frame.
    func tick(dt: Double) {
        guard let game else { return }
        audio?.update(from: game)
        if phase == .driving && game.session.finished {
            finishTimer = (finishTimer ?? 0) + dt
            if (finishTimer ?? 0) > 2.2 {
                presentSummary(game.session.score, terminus: game.session.stations.last?.name ?? "")
            }
        }
    }

    // MARK: Actions from menus and toolbar

    func perform(_ action: GameAction) {
        guard phase == .driving, let game else { return }
        game.perform(action, pressed: true)
        if action.isMomentary {
            // Menu commands have no "key up": hold the control briefly, then let go.
            let hold: Duration = action == .horn ? .milliseconds(600) : .milliseconds(180)
            Task { @MainActor in
                try? await Task.sleep(for: hold)
                game.perform(action, pressed: false)
            }
        }
    }

    func resetView() {
        game?.perform(.resetView)
    }

    /// Sends the control centre a coded report.
    func send(_ report: PCCLink.Report) {
        guard phase == .driving else { return }
        game?.send(report)
    }

    func zoom(_ direction: Float) {
        game?.zoom(by: -direction * 0.12)
    }

    // MARK: Settings

    func applySettings() {
        guard let game else { return }
        let d = UserDefaults.standard
        let lowPower = reducedResources
        game.post.motionBlur = d.bool(forKey: SettingsKey.motionBlur) && !reduceMotion && !lowPower
        game.post.ambientOcclusion = d.bool(forKey: SettingsKey.ambientOcclusion) && !lowPower
        game.post.bloomStrength = PostSettings().bloomStrength * Float(d.double(forKey: SettingsKey.bloom))
        game.reduceMotion = reduceMotion || !d.bool(forKey: SettingsKey.cabSway)
        game.coaching = d.bool(forKey: SettingsKey.showHints)
        game.cab?.instruments = d.bool(forKey: SettingsKey.digitalInstruments) ? .digital : .dials
        game.incidents = PCCLink.Incidents(rawValue: d.integer(forKey: SettingsKey.networkIncidents)) ?? .occasional
        audio?.volume = Float(d.double(forKey: SettingsKey.volume))
        audio?.announcementsEnabled = d.bool(forKey: SettingsKey.announcements)
    }

    /// Internal rendering resolution as a fraction of the drawable size.
    func renderScale(forDrawablePixels pixels: Double) -> Float {
        let setting = UserDefaults.standard.integer(forKey: SettingsKey.renderScale)
        if setting > 0 { return Float(setting) / 100 }
        // Automatic: aim for roughly 1440p of shaded pixels, less when the system asks apps to economise.
        let budget = reducedResources ? 2.1e6 : 3.9e6
        return Float(min(1, max(0.5, (budget / max(pixels, 1)).squareRoot())))
    }

    var lookSensitivity: Float {
        Float(UserDefaults.standard.double(forKey: SettingsKey.lookSensitivity))
    }

    var pauseInBackground: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.pauseInBackground)
    }
}
