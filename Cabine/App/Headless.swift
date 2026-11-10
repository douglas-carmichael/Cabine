//
//  Headless.swift
//  Cabine
//
//  Command-line entry points used for automated checks: render a frame to a PNG without opening a
//  window, write every display page and Train Systems pane to PNGs, or run the simulation self-test.
//
//    Cabine --selftest [--verbose]
//    Cabine --pages <directory> [--at 300] [--dir east]
//    Cabine --capture out.png [--station 3] [--offset -40] [--dir east] [--u 1234.5]
//           [--yaw 20] [--pitch -15] [--fov 60] [--size 1600x900] [--frames 30] [--speed 50]
//           [--notch 3] [--pax 300] [--mode 0|1|2] [--tech 0…7] [--svc 0…2]
//

import Foundation
import Metal
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import simd

@MainActor
enum Headless {
    static func isRequested(_ arguments: [String]) -> Bool {
        arguments.contains("--capture") || arguments.contains("--selftest") || arguments.contains("--make-icon")
            || arguments.contains("--pages")
    }

    private static func value(_ name: String, in arguments: [String]) -> String? {
        guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static func run(_ arguments: [String]) -> Int32 {
        // A tool given nothing to work on (no argument after it, or another option) stops here, rather than
        // falling through to another mode.
        for (name, needs) in [("--make-icon", "a directory"), ("--pages", "a directory"), ("--capture", "a file name")] {
            guard let i = arguments.firstIndex(of: name) else { continue }
            if i + 1 >= arguments.count || arguments[i + 1].hasPrefix("--") {
                FileHandle.standardError.write(Data("\(name) needs \(needs)\n".utf8))
                return 64
            }
        }
        if let directory = value("--make-icon", in: arguments) {
            return IconMaker.run(directory: directory)
        }
        if let directory = value("--pages", in: arguments) {
            return dumpPages(to: directory, arguments)
        }
        guard let device = MTLCreateSystemDefaultDevice() else {
            FileHandle.standardError.write(Data("No Metal device available\n".utf8))
            return 2
        }
        do {
            let start = Date()
            let renderer = try Renderer(device: device, outputFormat: .bgra8Unorm)
            let game = Game(renderer: renderer)
            let buildTime = Date().timeIntervalSince(start)
            if arguments.contains("--capture") {
                return capture(arguments, renderer: renderer, game: game, buildTime: buildTime)
            }
            return selfTest(arguments, line: game.line)
        } catch {
            FileHandle.standardError.write(Data("Renderer setup failed: \(error)\n".utf8))
            return 3
        }
    }

    private static func capture(_ arguments: [String], renderer: Renderer, game: Game, buildTime: TimeInterval) -> Int32 {
        guard let path = value("--capture", in: arguments) else { return 64 }
        var width = 1600, height = 900
        if let size = value("--size", in: arguments) {
            let parts = size.lowercased().split(separator: "x").compactMap { Int($0) }
            if parts.count == 2 { width = parts[0]; height = parts[1] }
        }
        game.configureForCapture(arguments)
        let frames = max(1, value("--frames", in: arguments).flatMap { Int($0) } ?? 24)

        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        guard let target = renderer.device.makeTexture(descriptor: d) else { return 4 }

        let dt = 1.0 / 60.0
        let renderStart = Date()
        for _ in 0..<frames {
            game.update(dt: dt)
            let scene = game.buildScene(dt: dt)
            renderer.render(scene, to: target, synchronous: true)
        }
        let renderTime = Date().timeIntervalSince(renderStart) / Double(frames)
        guard writePNG(target, to: path) else { return 5 }
        print(String(format: "captured %dx%d  build %.2fs  %.2f ms/frame  draws %d  tris %d  chunks %d  lights %d  u=%.1f",
                     width, height, buildTime, renderTime * 1000, renderer.lastDrawCount, renderer.lastTriangleCount,
                     game.world.chunks.count, game.world.lights.count, game.session.train.position))
        return 0
    }

    /// Lets a service run itself for a while (`--at`, seconds), then writes every page of the two desk displays
    /// and every pane of the Train Systems window to PNG files: a quick way to check their layout against
    /// real figures.
    private static func dumpPages(to directory: String, _ arguments: [String]) -> Int32 {
        let seconds = value("--at", in: arguments).flatMap { Double($0) } ?? 75
        let line = Line()
        var session = Session(line: line, direction: value("--dir", in: arguments) == "east" ? .east : .west, difficulty: .standard)
        var input = DriverInput()
        input.mode = .automatic
        while session.elapsed < seconds && !session.finished {
            session.step(dt: 1.0 / 60.0, input: input, line: line)
            session.events.removeAll()
        }
        var d = CabDisplayData()
        d.clock = Game.clockString(session.clock)
        d.destination = session.stations.last?.name.uppercased() ?? ""
        d.nextStop = session.currentStation.name
        d.distance = session.servingStation ? "À QUAI" : Game.distanceLabel(session.distanceToStop)
        d.departure = Game.clockString(Session.startClock + session.timetable[min(session.stationIndex, session.timetable.count - 1)].departure)
        d.delay = Game.signedTime(session.scheduleDeviation)
        d.limit = "\(Int((session.speedLimit(line: line) * 3.6).rounded()))"
        d.mode = DrivingMode.automatic.code
        d.message = "CONDUITE AUTO"
        d.doorsRightOpen = Float(session.doors.progress)
        d.doorStatus = session.doors.isClosed ? "PORTES FERMÉES" : "OUVERTES À DROITE"
        d.atPlatform = session.arrived || session.servingStation
        d.platformSide = d.atPlatform ? "QUAI À DROITE" : "EN LIGNE"
        d.passengers = session.passengers
        d.boarding = Float(session.boarding)

        func write(_ name: String, _ draw: (Canvas) -> Void) -> Bool {
            guard let image = Canvas.image(width: Int(CabPages.size.width), height: Int(CabPages.size.height), scale: CabPages.scale, draw: draw),
                  let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: directory).appendingPathComponent(name) as CFURL,
                                                                    UTType.png.identifier as CFString, 1, nil) else { return false }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination)
        }
        var written = 0
        for page in TechnicalPage.allCases {
            d.technicalPage = page
            if write("technical-\(page.rawValue)-\(page.tab.lowercased()).png", { CabPages.drawTechnical($0, d, session.systems) }) { written += 1 }
        }
        for page in ServicePage.allCases {
            d.servicePage = page
            if write("service-\(page.rawValue)-\(page.tab.lowercased()).png", { CabPages.drawService($0, d, session.systems) }) { written += 1 }
        }
        // The panes of the Train Systems window, from the same moment.
        let panes = SystemsView.writePanes(for: session.systems, to: URL(fileURLWithPath: directory))
        print(String(format: "wrote %d pages and %d panes to %@ at %d s: %.0f km/h, electric brake %.0f kN, discs %.0f kN, doors %@", written, panes, directory,
                     Int(session.elapsed), session.train.speed * 3.6, session.systems.electricBrakeForce / 1000,
                     session.systems.frictionBrakeForce / 1000, String(describing: session.doors.phase)))
        return written == TechnicalPage.allCases.count + ServicePage.allCases.count && panes == SystemsSection.allCases.count ? 0 : 1
    }

    /// Drives whole services with the automatic driver and checks the result: under PA with a driver working
    /// the doors and giving each departure, and under CA with nobody touching anything.
    private static func selfTest(_ arguments: [String], line: Line) -> Int32 {
        var failures = 0
        let verbose = arguments.contains("--verbose")
        for direction in Direction.allCases {
            for mode in [DrivingMode.semiAutomatic, .automatic] {
                failures += automaticService(line: line, direction: direction, mode: mode, verbose: verbose)
            }
        }
        failures += handOver(line: line)
        failures += berthing(line: line)
        failures += manualDrive(line: line, verbose: verbose)
        failures += soundCheck()
        print(failures == 0 ? "SELFTEST PASSED" : "SELFTEST FAILED (\(failures))")
        return failures == 0 ? 0 : 1
    }

    /// One service from end to end with the selector on PA or CA.
    private static func automaticService(line: Line, direction: Direction, mode: DrivingMode, verbose: Bool) -> Int {
        var failures = 0
        var session = Session(line: line, direction: direction, difficulty: .standard)
        var input = DriverInput()
        input.mode = mode
        let dt = 1.0 / 60.0
        var maxSpeed = 0.0
        var reds = 0, yellows = 0
        var lastAspect = SignalAspect.green
        var throughShoes = 0.0
        while !session.finished && session.elapsed < 3600 {
            input.depart = false
            input.openRight = false
            input.closeDoors = false
            if mode == .semiAutomatic {
                // The driver's share of the work under PA.
                if session.doors.phase == .open && session.departureReady { input.closeDoors = true }
                if session.doors.isClosed && session.train.isStopped && !session.autopilot {
                    if session.arrived && !session.servingStation { input.openRight = true } else { input.depart = true }
                }
            }
            session.step(dt: dt, input: input, line: line)
            throughShoes += session.systems.supply.power * dt
            maxSpeed = max(maxSpeed, session.train.speed)
            if let next = session.signalling.next(after: session.train.position), next.aspect != lastAspect {
                if next.aspect == .red { reds += 1 }
                if next.aspect == .yellow { yellows += 1 }
                lastAspect = next.aspect
            }
            for event in session.events {
                if case let .message(text, style) = event, verbose || style == .failure {
                    print(String(format: "  [%6.1f s] %@", session.elapsed, text))
                    if style == .failure {
                        let u = session.train.position
                        let near = session.signalling.specs.filter { abs($0.position - u) < 400 }
                            .map { String(format: "%@@%.0f:%d", $0.name, $0.position, session.signalling.aspects[$0.index].rawValue) }
                        print(String(format: "      u=%.1f v=%.1f station=%d serving=%d stopTarget=%.1f", u, session.train.speed, session.stationIndex,
                                     session.servingStation ? 1 : 0, session.stops[min(session.stationIndex, session.stops.count - 1)]))
                        print("      signals: \(near.joined(separator: " "))")
                        print("      traffic: \(session.traffic.trains.map { String(format: "#%d %.0f v=%.1f phase=%@ st=%d", $0.id, $0.body.position, $0.body.speed, String(describing: $0.phase), $0.stationIndex) })")
                    }
                }
            }
            session.events.removeAll()
        }
        print("Direction \(direction) \(mode.code): finished=\(session.finished) elapsed=\(Int(session.elapsed)) s  vmax=\(String(format: "%.1f", maxSpeed * 3.6)) km/h  score \(session.score.total)/\(session.score.maximum)  restrictive aspects seen: \(yellows) yellow, \(reds) red")
        for stop in session.score.stops {
            print(String(format: "  %-24@ error %+.2f m  delay %+5.0f s  points %d/%d/%d", stop.station as NSString, stop.stopError, stop.arrivalDelay,
                         stop.accuracyPoints, stop.punctualityPoints, stop.comfortPoints))
            if abs(stop.stopError) > 0.6 { failures += 1 }
        }
        for penalty in session.score.penalties {
            print("  PENALTY \(penalty.reason) -\(penalty.points)")
            failures += 1
        }
        if !session.finished || session.score.stops.count != line.stations.count - 1 { failures += 1 }
        failures += systemsCheck(session.systems, throughShoes: throughShoes, label: "\(direction) \(mode.code)",
                                 report: verbose || (direction == .west && mode == .semiAutomatic))
        return failures
    }

    /// Checks that the technical model stayed within what an MP 89 could plausibly show over a service, and
    /// that its energy account adds up.
    /// `throughShoes` is the power at the shoes summed over the service, J.
    private static func systemsCheck(_ systems: TrainSystems, throughShoes: Double, label: String, report: Bool) -> Int {
        let e = systems.energy, s = systems.statistics
        let km = s.distance / 1000
        let kWh = { (joules: Double) in joules / 3.6e6 }
        var problems: [String] = []
        func expect(_ range: ClosedRange<Double>, _ value: Double, _ what: String) {
            if !value.isFinite || !range.contains(value) { problems.append(String(format: "%@ = %.2f, expected %.1f…%.1f", what, value, range.lowerBound, range.upperBound)) }
        }
        expect(4...20, systems.consumption, "net consumption (kWh/km)")
        expect(560...Rame.lineVoltage, s.minVoltage, "lowest line voltage (V)")
        expect(Rame.lineVoltage...Rame.maximumLineVoltage + 1, s.maxVoltage, "highest line voltage (V)")
        expect(6.4...9.3, systems.air.mainReservoir, "main reservoir (bar)")
        expect(40...165, s.maxWinding, "hottest winding (°C)")
        expect(25...420, s.maxRheostat, "hottest rheostat (°C)")
        expect(25...260, s.maxDisc, "hottest disc (°C)")
        expect(1_000_000...3_200_000, s.peakPower, "peak power at the shoes (W)")
        for bogie in systems.bogies {
            for tyre in bogie.loadTyres { expect(8.3...11.2, tyre.pressure, "load tyre pressure (bar)") }
        }
        // Whatever came through the shoes went into the motors or the auxiliaries; whatever the motors gave
        // back went to the line, the rheostats or the auxiliaries.
        // What went through the inverters is the work done at the rail, less the work taken back in braking,
        // plus what the motors, gears and inverters lost on the way: some, but not a third of the traffic.
        let chains = systems.traction.count
        let throughChains = e.drawn - e.returned - e.rheostat - e.auxiliaries
        let losses = throughChains - (e.traction - e.electricBraking)
        expect(0.05...0.30, losses / max(e.traction + e.electricBraking, 1), "losses in the traction chains (share of the energy handled)")
        // The power at the shoes that the displays show is what the line supplied, less what it took back: never
        // what the rheostats burnt.
        expect(-0.1...0.1, (throughShoes - (e.drawn - e.returned)) / max(e.drawn, 1) * 100, "power at the shoes against the energy account (% of the energy drawn)")
        if report {
            print(String(format: "  systems %@: %.2f km  drawn %.1f kWh  returned %.1f  rheostats %.1f  auxiliaries %.1f  discs %.1f  →  %.2f kWh/km net, %.0f %% returned",
                         label, km, kWh(e.drawn), kWh(e.returned), kWh(e.rheostat), kWh(e.auxiliaries), kWh(e.friction), systems.consumption, systems.regenerationRate * 100))
            print(String(format: "    at the wheel: traction %.1f kWh, electric brake %.1f kWh;  line %.0f…%.0f V, peak %.0f kW / %.0f A;  %d chains",
                         kWh(e.traction), kWh(e.electricBraking), s.minVoltage, s.maxVoltage, s.peakPower / 1000, s.peakCurrent, chains))
            print(String(format: "    time powering %.0f s, coasting %.0f s, braking %.0f s, standing %.0f s;  brakings %d (+%d emergency), door cycles %d, compressor starts %d",
                         s.powering, s.coasting, s.braking, s.standing, s.serviceBrakings, s.emergencyBrakings, s.doorCycles, s.compressorStarts))
            let windings = systems.traction.flatMap { $0.motors.map(\.windingTemperature) }
            let tyres = systems.bogies.flatMap { $0.loadTyres.map(\.temperature) }
            print(String(format: "    windings %.0f…%.0f °C (max %.0f), inverters %.0f °C, rheostats max %.0f °C, discs max %.0f °C, load tyres %.0f…%.0f °C, saloons %.1f…%.1f °C, CP %.2f bar",
                         windings.min() ?? 0, windings.max() ?? 0, s.maxWinding, systems.traction[0].inverterTemperature, s.maxRheostat, s.maxDisc,
                         tyres.min() ?? 0, tyres.max() ?? 0, systems.saloons.map(\.temperature).min() ?? 0, systems.saloons.map(\.temperature).max() ?? 0, systems.air.mainReservoir))
        }
        for problem in problems { print("  SYSTEMS \(label): \(problem)") }
        return problems.count
    }

    /// Checks who has the train when: CA takes it by itself and works a station stop untouched, moving the
    /// controller hands it to the driver until DÉPART, turning the selector through CA does nothing, and PA
    /// says why when it cannot start.
    private static func handOver(line: Line) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  HAND-OVER FAILED: \(what)")
            }
        }
        let dt = 1.0 / 60.0
        var session = Session(line: line, direction: .west, difficulty: .standard)
        var input = DriverInput()
        var warnings = 0
        /// Steps until `done` holds or `limit` seconds have passed; button presses last one step.
        func run(_ limit: Double, until done: (Session) -> Bool = { _ in false }) {
            var t = 0.0
            while t < limit && !done(session) {
                session.step(dt: dt, input: input, line: line)
                input.depart = false
                input.openRight = false
                input.closeDoors = false
                for event in session.events { if case .message(_, .warning) = event { warnings += 1 } }
                session.events.removeAll()
                t += dt
            }
        }

        // The selector only passes through CA: nothing engages and the doors stay as they were.
        input.mode = .automatic
        run(Session.selectorSettle * 0.5)
        input.mode = .manual
        run(40)
        expect(!session.autopilot && session.doors.phase == .open, "turning the selector through CA must not engage it")

        // PA refuses to start with the reverser out of AV, and says so.
        input.mode = .semiAutomatic
        input.closeDoors = true
        run(10) { $0.doors.isClosed }
        input.reverser = 0
        input.depart = true
        warnings = 0
        run(0.5)
        expect(!session.autopilot && warnings == 1, "PA must refuse, with one warning, when the reverser is not forward")
        input.reverser = 1
        input.depart = true
        run(0.5)
        expect(session.autopilot, "PA must start on DÉPART with the doors closed and the controller at 0")
        run(60) { $0.train.speed > 8 }

        // Up to CA on the move: the train keeps itself. Moving the controller gives it to the driver...
        input.mode = .automatic
        run(2)
        expect(session.autopilot, "PA must stay engaged when the selector goes up to CA")
        input.notch = -1
        run(1)
        input.notch = 0
        run(3)
        expect(!session.autopilot && session.takenOver, "moving the controller under CA must hand the train to the driver")
        // ...until DÉPART hands it back; then it works the next station with nobody touching anything.
        input.depart = true
        run(0.5)
        expect(session.autopilot && !session.takenOver, "DÉPART must hand the train back under CA")
        run(240) { $0.stationIndex == 1 && $0.servingStation && $0.doors.phase == .open }
        expect(session.stationIndex == 1 && session.doors.phase == .open, "CA must stop at the next station and open the doors")
        if let stop = session.score.stops.first { expect(abs(stop.stopError) <= 0.6, "CA must stop on the marker") }
        run(120) { $0.stationIndex == 2 }
        expect(session.stationIndex == 2 && session.autopilot, "CA must close the doors and leave on its own")
        expect(session.score.penalties.isEmpty, "none of this may cost a penalty")
        print(failures == 0 ? "  hand-over rules ok" : "  hand-over rules: \(failures) failed")
        return failures
    }

    /// Checks that only a stop at which the doors may safely be opened counts as an arrival, with its chime and
    /// the flashing OUVERTURE DROITE: from 3.5 m short of the marker to 3.0 m past it, where the whole train is
    /// still alongside the platform. Opening the right-hand doors must then cost nothing, and anywhere else it is
    /// charged.
    private static func berthing(line: Line) -> Int {
        var failures = 0
        let dt = 1.0 / 60.0
        // Metres past the marker where the train comes to rest; where it then creeps on to, if anywhere; and
        // whether the train ends up at a berth.
        let cases: [(rest: Double, creep: Double?, berth: Bool)] = [
            (-3.3, nil, true), (0, nil, true), (2.8, nil, true), (3.25, nil, false), (-4.2, nil, false), (2.8, 3.25, false)
        ]
        for c in cases {
            var session = Session(line: line, direction: .west, difficulty: .standard)
            let marker = session.stops[0]
            var input = DriverInput()
            var chimes = 0
            func step() {
                session.step(dt: dt, input: input, line: line)
                input.openRight = false
                for event in session.events { if case .sound(.chime) = event { chimes += 1 } }
                session.events.removeAll()
            }
            /// Rolls the train at walking pace until its nose reaches `target`, then brakes it to a stand.
            func stand(at target: Double) {
                input.notch = 0
                var steps = 0
                while session.train.position < target - 0.04 && steps < 20_000 {
                    session.debugSetSpeed(0.15)
                    step()
                    steps += 1
                }
                input.notch = -5
                while !session.train.isStopped && steps < 20_000 {
                    step()
                    steps += 1
                }
            }
            // Back down the start platform with the doors closed, then up to the spot.
            session.debugMove(to: marker - 6)
            stand(at: marker + c.rest)
            if let creep = c.creep {
                chimes = 0
                stand(at: marker + creep)
            }
            let place = String(format: "standing %+.2f m from the marker%@", session.train.position - marker,
                               c.creep == nil ? "" : String(format: " after creeping on from %+.1f m", c.rest))
            func expect(_ condition: Bool, _ what: String) {
                if !condition {
                    failures += 1
                    print("  BERTHING FAILED: \(place): \(what)")
                }
            }
            expect(session.train.isStopped && session.stationIndex == 0, "the train must stand at the first station")
            expect(session.arrived == c.berth, c.berth ? "the arrival must be recognised" : "no arrival may be recognised")
            expect(chimes == (c.berth ? 1 : 0), "the arrival chime must sound once at a berth and not at all elsewhere")
            input.openRight = true
            step()
            expect(session.score.penalties.isEmpty == c.berth, c.berth ? "opening the doors must cost nothing" : "opening the doors must be charged")
            expect(session.servingStation == c.berth, c.berth ? "opening the doors must begin the station stop" : "no station stop may begin")
        }
        print(failures == 0 ? "  berthing ok" : "  berthing: \(failures) failed")
        return failures
    }

    /// Drives one direction by hand the way a careful player would — whole notches only, no automatic
    /// driving — to check that the controller, brakes and timetable are fair for manual play.
    private static func manualDrive(line: Line, verbose: Bool) -> Int {
        var session = Session(line: line, direction: .west, difficulty: .standard)
        var input = DriverInput()
        let dt = 1.0 / 60.0
        var notch = 0
        var decisionTimer = 0.0
        while !session.finished && session.elapsed < 3600 {
            input.openRight = false
            input.closeDoors = false
            let v = session.train.speed
            let u = session.train.position
            decisionTimer -= dt
            if session.doors.phase == .open && session.departureReady { input.closeDoors = true }
            if session.doors.isClosed && session.train.isStopped && session.arrived && !session.servingStation {
                input.openRight = true
                notch = -3
            } else if !session.doors.isClosed {
                notch = -3
            } else if decisionTimer <= 0 {
                decisionTimer = 0.35        // a person does not move the lever every frame
                let limit = line.speedLimit(head: u, direction: .west)
                // Where must the train be slow or stopped?
                let targetIndex = session.servingStation ? session.stationIndex + 1 : session.stationIndex
                var stopAt = session.stops[min(targetIndex, session.stops.count - 1)]
                if let next = session.signalling.next(after: u), next.aspect == .red { stopAt = min(stopAt, next.spec.position - 10) }
                let d = stopAt - u
                var required = d > 0.3 ? v * v / (2 * max(d - 0.6, 0.3)) : 2
                for r in line.restrictions(ahead: u, direction: .west) where r.limit < v {
                    required = max(required, (v * v - r.limit * r.limit) / (2 * max(r.distance - 12, 2)))
                }
                if d < 0.5 && v < 0.4 {
                    notch = -3
                } else if required > 0.55 || v > limit + 0.4 {
                    notch = -min(5, max(1, Int((required / 0.25).rounded(.up))))
                } else if v < 0.8 && d > 1.5 {
                    notch = d > 12 ? 4 : 1
                } else if d < 40 && v < 2.5 {
                    notch = v < 1.2 && d > 3 ? 1 : 0
                } else if v < limit - 3.2 && required < 0.3 {
                    notch = 4
                } else if v < limit - 1.6 && required < 0.3 {
                    notch = max(notch, 0) > 0 ? notch : 2
                } else {
                    notch = 0
                }
            }
            input.activity = input.notch != notch
            input.notch = notch
            session.step(dt: dt, input: input, line: line)
            if verbose {
                for event in session.events { if case let .message(text, _) = event { print(String(format: "  [%6.1f s] %@", session.elapsed, text)) } }
            }
            session.events.removeAll()
        }
        var failures = 0
        let worst = session.score.stops.map { abs($0.stopError) }.max() ?? 99
        let latest = session.score.stops.map(\.arrivalDelay).max() ?? 999
        print(String(format: "Manual drive west: finished=%@ elapsed=%d s  score %d/%d  worst stop %.2f m  latest arrival %+.0f s  penalties %d",
                     session.finished ? "true" : "false", Int(session.elapsed), session.score.total, session.score.maximum, worst, latest, session.score.penalties.count))
        for penalty in session.score.penalties { print("  PENALTY \(penalty.reason) -\(penalty.points)") }
        if !session.finished || session.score.stops.count != line.stations.count - 1 || worst > 2 || latest > 25 || !session.score.penalties.isEmpty { failures += 1 }
        return failures
    }

    /// Renders the synthesiser offline in a few typical situations and checks the levels are sane.
    private static func soundCheck() -> Int {
        var failures = 0
        func scenario(_ name: String, _ setup: (Synth) -> Void, range: ClosedRange<Float>) {
            let synth = Synth(sampleRate: 48_000)
            synth.set(.volume, 1)
            setup(synth)
            _ = synth.measure(seconds: 0.6)            // let the smoothing settle
            let level = synth.measure(seconds: 1.5)
            let ok = level.peak.isFinite && level.peak < 0.98 && range.contains(level.rms)
            print(String(format: "  sound %-22@ peak %.3f  rms %.4f  %@", name as NSString, level.peak, level.rms, ok ? "ok" : "OUT OF RANGE"))
            if !ok { failures += 1 }
        }
        scenario("standing in station", { $0.set(.station, 1) }, range: 0.0005...0.05)
        scenario("pulling away", { $0.set(.speed, 4); $0.set(.effort, 1) }, range: 0.01...0.25)
        scenario("cruising 70 km/h", { $0.set(.speed, 19.4) }, range: 0.05...0.45)
        scenario("braking into station", { $0.set(.speed, 2); $0.set(.effort, -0.6); $0.set(.brake, 2.2); $0.set(.station, 1) }, range: 0.002...0.2)
        scenario("horn", { $0.set(.horn, 1) }, range: 0.05...0.5)
        scenario("alarm", { $0.set(.alarm, 1) }, range: 0.01...0.3)
        scenario("door buzzer", { $0.set(.buzzer, 1) }, range: 0.02...0.3)
        scenario("tight curve", { $0.set(.speed, 10); $0.set(.curvature, 0.008) }, range: 0.02...0.4)
        return failures
    }

    static func writePNG(_ texture: MTLTexture, to path: String) -> Bool {
        let width = texture.width, height = texture.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        texture.getBytes(&pixels, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                                  space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return false }
        let url = URL(fileURLWithPath: path)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }
}
