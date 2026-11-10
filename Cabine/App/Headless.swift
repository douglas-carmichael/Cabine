//
//  Headless.swift
//  Cabine
//
//  Command-line entry points used for automated checks: render a frame to a PNG without opening a
//  window, write every display page and Train Systems pane to PNGs, draw the start panel for each line,
//  describe the lines, or run the simulation self-test. `--line` picks the line; without it, Ligne 21.
//
//    Cabine --selftest [--line 4] [--verbose]
//    Cabine --lines [--line 4] [--verbose]
//    Cabine --pages <directory> [--line 4] [--at 300] [--dir reverse]
//    Cabine --panels <directory>
//    Cabine --capture out.png [--line 4] [--station 3] [--offset -40] [--dir reverse] [--u 1234.5]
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
            || arguments.contains("--pages") || arguments.contains("--lines") || arguments.contains("--panels")
            || arguments.contains("--adverts")
    }

    private static func value(_ name: String, in arguments: [String]) -> String? {
        guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    /// The line `--line` asks for: Ligne 21 without it.
    static func lineID(_ arguments: [String]) -> String {
        value("--line", in: arguments) ?? LineCatalog.fictional
    }

    static func run(_ arguments: [String]) -> Int32 {
        // A tool given nothing to work on (no argument after it, or another option) stops here, rather than
        // falling through to another mode.
        for (name, needs) in [("--make-icon", "a directory"), ("--pages", "a directory"), ("--panels", "a directory"),
                              ("--adverts", "a directory"), ("--capture", "a file name")] {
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
        if arguments.contains("--lines") {
            return describeLines(arguments)
        }
        if let directory = value("--adverts", in: arguments) {
            return writeAdverts(to: directory, arguments)
        }
        guard let device = MTLCreateSystemDefaultDevice() else {
            FileHandle.standardError.write(Data("No Metal device available\n".utf8))
            return 2
        }
        do {
            let start = Date()
            let renderer = try Renderer(device: device, outputFormat: .bgra8Unorm)
            let game = Game(renderer: renderer, line: lineID(arguments), seed: seed(arguments))
            let buildTime = Date().timeIntervalSince(start)
            if arguments.contains("--capture") {
                return capture(arguments, renderer: renderer, game: game, buildTime: buildTime)
            }
            if let directory = value("--panels", in: arguments) {
                return writePanels(to: directory, game: game)
            }
            return selfTest(arguments, game: game)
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
            // There is no run loop here to empty the autorelease pool between frames, as the app's does.
            autoreleasepool {
                game.update(dt: dt)
                let scene = game.buildScene(dt: dt)
                renderer.render(scene, to: target, synchronous: true)
            }
        }
        let renderTime = Date().timeIntervalSince(renderStart) / Double(frames)
        guard writePNG(target, to: path) else { return 5 }
        print(String(format: "captured %dx%d  build %.2fs  %.2f ms/frame  draws %d  tris %d  chunks %d of %d (%.0f MB)  lights %d  u=%.1f",
                     width, height, buildTime, renderTime * 1000, renderer.lastDrawCount, renderer.lastTriangleCount,
                     game.world.built.count, game.world.chunks.count, game.world.builtMegabytes, game.world.lights.count,
                     game.session.train.position))
        return 0
    }

    /// Draws the start panel as it stands for each line to `start-<line>.png`, in a window that is never put
    /// on the screen: a way to check its layout where there is no screen to show it on, as when the Mac is
    /// locked. The scene behind the panel and its glass are not drawn, so it stands on a plain dark ground.
    private static func writePanels(to directory: String, game: Game) -> Int32 {
        let result = startPanels(game: game, directory: directory)
        print("wrote \(result.written) of \(LineCatalog.summaries.count) start panels to \(directory)")
        return result.written == LineCatalog.summaries.count && result.failures == 0 ? 0 : 1
    }

    /// Puts the start panel up once, as the app does, and chooses each line in turn while it is showing, the
    /// first of them again at the end so that every line is come to from another. After each choice the
    /// direction picker must name that line's termini: it is the one control whose choices stay the same
    /// from line to line while what they are called changes. With a directory, each panel is also written
    /// there as `start-<id>.png`.
    private static func startPanels(game: Game, directory: String?) -> (written: Int, failures: Int) {
        let model = AppModel()
        game.load(line: model.lineID)
        model.attach(game, sound: false)
        let size = CGSize(width: 640, height: 600)
        let panel = StartPanel()
            .environment(model)
            .frame(width: size.width, height: size.height)
            .background(Color(white: 0.5))
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: panel)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        /// Lets SwiftUI lay the panel out and settle.
        func settle() {
            for _ in 0..<3 {
                host.layoutSubtreeIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
        }
        /// What every segmented control under a view offers, in order.
        func segments(in view: NSView) -> [[String]] {
            var found: [[String]] = []
            if let control = view as? NSSegmentedControl {
                found.append((0..<control.segmentCount).map { control.label(forSegment: $0) ?? "" })
            }
            for child in view.subviews { found += segments(in: child) }
            return found
        }
        settle()
        var written = Set<String>(), failures = 0
        for summary in LineCatalog.summaries + LineCatalog.summaries.prefix(1) {
            model.selectLine(summary.id, remember: false)
            settle()
            let termini = Direction.allCases.map { game.line.terminus(for: $0).name }
            let offered = segments(in: host)
            if !offered.contains(termini) {
                failures += 1
                print("  PANEL FAILED: ligne \(summary.id) should offer \(termini) as directions; the panel's pickers read \(offered)")
            }
            guard let directory, let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let url = URL(fileURLWithPath: directory).appendingPathComponent("start-\(summary.id).png")
            if let png = bitmap.representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil { written.insert(summary.id) }
        }
        return (written.count, failures)
    }

    /// Prints what the game makes of every line in the catalogue, or of the one `--line` names: its stations
    /// with their distances and levels, its curves, gradients and speed limits. `--verbose` lists the limits.
    private static func describeLines(_ arguments: [String]) -> Int32 {
        let wanted = value("--line", in: arguments)
        let summaries = LineCatalog.summaries.filter { wanted == nil || $0.id == wanted }
        guard !summaries.isEmpty else {
            FileHandle.standardError.write(Data("No line \(wanted ?? ""): choose from \(LineCatalog.summaries.map(\.id).joined(separator: ", "))\n".utf8))
            return 64
        }
        for summary in summaries {
            let line = LineCatalog.line(summary.id)
            let a = line.alignment
            let tightest = a.curvature.map(abs).max().map { $0 > 0 ? 1 / $0 : .infinity } ?? .infinity
            let steepest = a.grade.map(abs).max() ?? 0
            let heights = a.positions.map(\.y)
            let restricted = line.speedZones.reduce(0) { $0 + $1.end - $1.start }
            let lowest = line.speedZones.map(\.limit).min().map { String(format: "%.0f km/h", $0 * 3.6) } ?? "none"
            print(String(format: "Ligne %@: %@ – %@, %d stations, %.2f km between the end stops, %.2f km of track",
                         line.designation, summary.firstTerminus, summary.lastTerminus, summary.stationCount, summary.length / 1000, line.length / 1000))
            if line.isReal {
                let service = line.service.isEmpty ? "never worked by the MP 89 CC" : "MP 89 CC in service \(line.service)"
                print(String(format: "  real line, %@; %.2f km in the open air, drawn in tunnel", service, line.openAir / 1000))
            } else {
                print("  invented line")
            }
            print(String(format: "  tightest curve %.0f m, steepest gradient %.1f %%, rail level %.0f–%.0f m; %d speed limits over %.2f km, lowest %@; %d substations",
                         tightest, steepest * 100, heights.min() ?? 0, heights.max() ?? 0, line.speedZones.count, restricted / 1000, lowest, line.substations.count))
            var previous: Station?
            for station in line.stations {
                let gap = previous.map { String(format: "%7.1f", station.center - $0.center) } ?? "       "
                print(String(format: "  %2d  %8.1f %@  %6.1f m  %@", station.id, station.center, gap, a.position(at: station.center).y, station.name))
                previous = station
            }
            if arguments.contains("--verbose") {
                for zone in line.speedZones {
                    print(String(format: "      %2.0f km/h from %8.1f to %8.1f (%.0f m)", zone.limit * 3.6, zone.start, zone.end, zone.end - zone.start))
                }
            }
        }
        return 0
    }

    /// What the posters in the stations are drawn from: the same every time unless `--seed` says otherwise,
    /// so that a picture can be taken again and compared.
    private static func seed(_ arguments: [String]) -> UInt64 {
        value("--seed", in: arguments).flatMap { UInt64($0) } ?? 1
    }

    /// Writes every poster to a PNG file, sheets of twelve of them, and what a few stations of the line
    /// would carry with the seed given.
    private static func writeAdverts(to directory: String, _ arguments: [String]) -> Int32 {
        let folder = URL(fileURLWithPath: directory)
        func save(_ image: CGImage?, _ name: String) -> Bool {
            guard let image, let destination = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { return false }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination)
        }
        var written = 0
        let start = Date()
        var posters: [CGImage] = []
        for index in 0..<Adverts.count {
            guard let image = Canvas.image(width: Adverts.width, height: Adverts.height, draw: { Adverts.draw(index, $0) }) else { continue }
            posters.append(image)
        }
        let drawing = Date().timeIntervalSince(start) / Double(max(posters.count, 1))
        for (index, image) in posters.enumerated() where save(image, String(format: "poster-%02d.png", index)) { written += 1 }
        // Sheets: three across, four down, at half size.
        let w = Adverts.width / 2, h = Adverts.height / 2, gap = 16
        var sheets = 0
        for first in stride(from: 0, to: posters.count, by: 12) {
            let sheet = Canvas.image(width: 3 * w + 4 * gap, height: 4 * h + 5 * gap) { c in
                c.fill(Canvas.gray(0.12))
                for (k, image) in posters[first..<min(first + 12, posters.count)].enumerated() {
                    let rect = CGRect(x: gap + (k % 3) * (w + gap), y: gap + (k / 3) * (h + gap), width: w, height: h)
                    // Images are drawn the right way up in a context whose y runs downwards.
                    c.ctx.saveGState()
                    c.ctx.translateBy(x: rect.minX, y: rect.maxY)
                    c.ctx.scaleBy(x: 1, y: -1)
                    c.ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
                    c.ctx.restoreGState()
                }
            }
            if save(sheet, String(format: "sheet-%d.png", sheets + 1)) { sheets += 1 }
        }
        print(String(format: "wrote %d posters and %d sheets to %@: %.1f ms to draw one", written, sheets, directory, drawing * 1000))
        let line = LineCatalog.line(lineID(arguments))
        for station in line.stations.prefix(4) {
            let plan = Adverts.plan(station: station.id, seed: seed(arguments))
            let carried = Set(plan.filter { $0 >= 0 }).sorted().map { Adverts.label($0) }.joined(separator: ", ")
            print("  \(station.name): \(carried)")
        }
        return written == Adverts.count ? 0 : 1
    }

    /// Lets a service run itself for a while (`--at`, seconds), then writes every page of the two desk displays
    /// and every pane of the Train Systems window to PNG files: a quick way to check their layout against
    /// real figures.
    private static func dumpPages(to directory: String, _ arguments: [String]) -> Int32 {
        let seconds = value("--at", in: arguments).flatMap { Double($0) } ?? 75
        let line = LineCatalog.line(lineID(arguments))
        var session = Session(line: line, direction: value("--dir", in: arguments) == "reverse" ? .reverse : .forward, difficulty: .standard)
        var input = DriverInput()
        input.mode = .automatic
        while session.elapsed < seconds && !session.finished {
            session.step(dt: 1.0 / 60.0, input: input, line: line)
            session.events.removeAll()
        }
        var d = CabDisplayData()
        d.clock = Game.clockString(session.clock)
        d.line = line.designation
        d.lineColour = line.colour
        d.lineText = line.textColour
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
        d.describeRoute(session, line: line)
        let route = RouteView.make(session: session, line: line)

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
            if write("service-\(page.rawValue)-\(page.tab.lowercased()).png", { CabPages.drawService($0, d, session.systems, route) }) { written += 1 }
        }
        // The panes of the Train Systems window, from the same moment.
        let panes = SystemsView.writePanes(for: session.systems, to: URL(fileURLWithPath: directory))
        print(String(format: "wrote %d pages and %d panes to %@ at %d s: %.0f km/h, gradient %+.0f ‰, traction %.0f kN, electric brake %.0f kN, discs %.0f kN, doors %@",
                     written, panes, directory, Int(session.elapsed), session.train.speed * 3.6, session.train.gradient * 1000,
                     session.systems.motion.traction / 1000, session.systems.electricBrakeForce / 1000,
                     session.systems.frictionBrakeForce / 1000, String(describing: session.doors.phase)))
        return written == TechnicalPage.allCases.count + ServicePage.allCases.count && panes == SystemsSection.allCases.count ? 0 : 1
    }

    /// Drives whole services with the automatic driver and checks the result: under PA with a driver working
    /// the doors and giving each departure, and under CA with nobody touching anything.
    /// Runs every check on the game's line: Ligne 21, or the one `--line` names. Without `--line` it also runs
    /// a service each way on every real line.
    private static func selfTest(_ arguments: [String], game: Game) -> Int32 {
        var failures = 0
        let verbose = arguments.contains("--verbose")
        let line = game.line
        for direction in Direction.allCases {
            for mode in [DrivingMode.semiAutomatic, .automatic] {
                failures += automaticService(line: line, direction: direction, mode: mode, verbose: verbose)
            }
        }
        failures += handOver(line: line)
        failures += berthing(line: line)
        failures += manualDrive(line: line, verbose: verbose)
        if value("--line", in: arguments) == nil { failures += realLines(verbose: verbose) }
        failures += controllerCheck(game: game)
        failures += worldCheck(game: game)
        let panels = startPanels(game: game, directory: nil).failures
        print(panels == 0 ? "  start panel ok: the directions offered follow the line" : "  start panel: \(panels) failed")
        failures += panels
        failures += soundCheck()
        print(failures == 0 ? "SELFTEST PASSED" : "SELFTEST FAILED (\(failures))")
        return failures == 0 ? 0 : 1
    }

    /// Results of checks run side by side, each kept in its own place.
    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var failures: [Int]
        private var output: [[String]]

        init(count: Int) {
            failures = [Int](repeating: 0, count: count)
            output = [[String]](repeating: [], count: count)
        }

        func set(_ index: Int, failures count: Int, output lines: [String]) {
            lock.lock()
            failures[index] = count
            output[index] = lines
            lock.unlock()
        }

        var results: (failures: Int, output: [String]) {
            lock.lock()
            defer { lock.unlock() }
            return (failures.reduce(0, +), output.flatMap { $0 })
        }
    }

    /// One service each way under PA on every real line, all at once: each is a simulation of its own. A
    /// service prints one line, and more only where something is wrong.
    private nonisolated static func realLines(verbose: Bool) -> Int {
        let jobs = LineCatalog.summaries.filter(\.isReal).flatMap { summary in Direction.allCases.map { (id: summary.id, direction: $0) } }
        let collector = Collector(count: jobs.count)
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            var lines: [String] = []
            let failures = automaticService(line: LineCatalog.line(jobs[i].id), direction: jobs[i].direction, mode: .semiAutomatic,
                                            verbose: verbose, brief: true) { lines.append($0) }
            collector.set(i, failures: failures, output: lines)
        }
        let results = collector.results
        results.output.forEach { print($0) }
        return results.failures
    }

    /// One service from end to end with the selector on PA or CA. `brief` leaves out the stops that went
    /// well and the technical model's report, and names the line.
    private nonisolated static func automaticService(line: Line, direction: Direction, mode: DrivingMode, verbose: Bool, brief: Bool = false,
                                                     print: (String) -> Void = { Swift.print($0) }) -> Int {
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
        let title = brief ? "Ligne \(line.designation) \(direction) \(mode.code)" : "Direction \(direction) \(mode.code)"
        print("\(title): finished=\(session.finished) elapsed=\(Int(session.elapsed)) s  vmax=\(String(format: "%.1f", maxSpeed * 3.6)) km/h  score \(session.score.total)/\(session.score.maximum)  restrictive aspects seen: \(yellows) yellow, \(reds) red")
        for stop in session.score.stops {
            let bad = abs(stop.stopError) > 0.6
            if bad || !brief {
                print(String(format: "  %-24@ error %+.2f m  delay %+5.0f s  points %d/%d/%d", stop.station as NSString, stop.stopError, stop.arrivalDelay,
                             stop.accuracyPoints, stop.punctualityPoints, stop.comfortPoints))
            }
            if bad { failures += 1 }
        }
        for penalty in session.score.penalties {
            print("  PENALTY \(penalty.reason) -\(penalty.points)")
            failures += 1
        }
        if !session.finished || session.score.stops.count != line.stations.count - 1 { failures += 1 }
        failures += systemsCheck(session.systems, throughShoes: throughShoes, label: brief ? title : "\(direction) \(mode.code)",
                                 report: verbose || (!brief && direction == .forward && mode == .semiAutomatic), print: print)
        return failures
    }

    /// Checks that the technical model stayed within what an MP 89 could plausibly show over a service, and
    /// that its energy account adds up.
    /// `throughShoes` is the power at the shoes summed over the service, J.
    private nonisolated static func systemsCheck(_ systems: TrainSystems, throughShoes: Double, label: String, report: Bool,
                                                 print: (String) -> Void) -> Int {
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
        // At the rail, the work the motors did has gone into the brakes, into rolling, air and curve
        // resistance, into the climb, and into what speed the train still has. If the technical model and the
        // dynamics disagree about a gradient or a resistance, this does not close.
        let kinetic = 0.5 * systems.motion.mass * Rame.rotatingMass * systems.motion.speed * systems.motion.speed
        let unaccounted = e.traction - e.electricBraking - e.friction - e.resistance - e.potential - kinetic
        expect(-1.5...1.5, unaccounted / max(e.traction, 1) * 100, "work at the rail unaccounted for (% of the traction work)")
        if report {
            print(String(format: "  systems %@: %.2f km  drawn %.1f kWh  returned %.1f  rheostats %.1f  auxiliaries %.1f  discs %.1f  →  %.2f kWh/km net, %.0f %% returned",
                         label, km, kWh(e.drawn), kWh(e.returned), kWh(e.rheostat), kWh(e.auxiliaries), kWh(e.friction), systems.consumption, systems.regenerationRate * 100))
            print(String(format: "    at the wheel: traction %.1f kWh, electric brake %.1f kWh;  line %.0f…%.0f V, peak %.0f kW / %.0f A;  %d chains",
                         kWh(e.traction), kWh(e.electricBraking), s.minVoltage, s.maxVoltage, s.peakPower / 1000, s.peakCurrent, chains))
            print(String(format: "    where it went: resistance %.1f kWh, the climb %+.1f kWh, discs %.1f kWh, electric brake %.1f kWh;  unaccounted for %+.2f %%",
                         kWh(e.resistance), kWh(e.potential), kWh(e.friction), kWh(e.electricBraking), unaccounted / max(e.traction, 1) * 100))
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
        var session = Session(line: line, direction: .forward, difficulty: .standard)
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
                input.controllerMoved = false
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
        expect(session.automaticCommand != nil, "the automatic driver must say what it asks of the train while it has it")

        // Up to CA on the move: the train keeps itself. Moving the controller gives it to the driver...
        input.mode = .automatic
        run(2)
        expect(session.autopilot, "PA must stay engaged when the selector goes up to CA")
        input.notch = -1
        run(1)
        input.notch = 0
        run(3)
        expect(!session.autopilot && session.takenOver, "moving the controller under CA must hand the train to the driver")
        expect(session.automaticCommand == nil, "the automatic driver must ask nothing once it has let go")
        // ...until DÉPART hands it back.
        input.depart = true
        run(0.5)
        expect(session.autopilot && !session.takenOver, "DÉPART must hand the train back under CA")
        // The automatic driver works the controller itself, so the driver takes it from wherever it stands,
        // and taking it is taking the train even if it is then left at 0.
        input.controllerMoved = true
        run(0.5)
        expect(!session.autopilot && session.takenOver, "taking the controller, even to leave it at 0, must hand the train to the driver")
        // Then it works the next station with nobody touching anything.
        input.depart = true
        run(0.5)
        expect(session.autopilot && !session.takenOver, "DÉPART must hand the train back again")
        run(240) { $0.stationIndex == 1 && $0.servingStation && $0.doors.phase == .open }
        expect(session.stationIndex == 1 && session.doors.phase == .open, "CA must stop at the next station and open the doors")
        if let stop = session.score.stops.first { expect(abs(stop.stopError) <= 0.6, "CA must stop on the marker") }
        run(120) { $0.stationIndex == 2 }
        expect(session.stationIndex == 2 && session.autopilot, "CA must close the doors and leave on its own")
        expect(session.score.penalties.isEmpty, "none of this may cost a penalty")

        // What the controller shows of the automatic driver's command: the nearest notch, never the emergency
        // one, and no rocking between two notches when the command lies between them.
        expect(TrainSpec.notch(nearest: 1, from: 0) == 4 && TrainSpec.notch(nearest: -1, from: 0) == -5 && TrainSpec.notch(nearest: -3, from: -6) == -5,
               "full power must show as T4 and full braking as F5")
        expect(TrainSpec.notch(nearest: 0.02, from: 3) == 0 && TrainSpec.notch(nearest: AutoDriver.standingBrake, from: 0) == -4,
               "coasting must show as 0 and the standing brake as F4")
        expect(TrainSpec.notch(nearest: 0.43, from: 1) == 1 && TrainSpec.notch(nearest: 0.43, from: 2) == 2,
               "a command between two notches must leave the lever where it is")
        let worst = stride(from: -1.0, through: 1.0, by: 0.01).map { abs(TrainSpec.effort(forNotch: TrainSpec.notch(nearest: $0, from: 0)) - $0) }.max() ?? 1
        expect(worst <= 0.171, String(format: "the lever must never be far from the command (%.3f at worst)", worst))
        print(failures == 0 ? "  hand-over rules ok" : "  hand-over rules: \(failures) failed")
        return failures
    }

    /// Drives the game itself, as a player would but with no window: under CA and then under PA the controller
    /// on the desk must follow the automatic driver, taking it must give the driver the train from the notch
    /// the lever stood in, and it must be the driver's again when the automatic driver lets go.
    private static func controllerCheck(game: Game) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  CONTROLLER FAILED: \(what)")
            }
        }
        guard let cab = game.cab else {
            print("  CONTROLLER FAILED: no cab")
            return 1
        }
        let dt = 1.0 / 60.0
        func run(_ seconds: Double, until done: () -> Bool = { false }) {
            var t = 0.0
            while t < seconds && !done() {
                autoreleasepool { game.update(dt: dt) }
                t += dt
            }
        }
        func press(_ action: GameAction) {
            game.perform(action, pressed: true)
            run(0.1)
            game.perform(action, pressed: false)
        }
        defer {
            game.endRun()
            cab.mode = DrivingMode.manual.rawValue
        }

        // CA: the train holds itself at the platform, then leaves by itself.
        game.startRun(direction: .forward, difficulty: .standard, seed: 1)
        cab.mode = DrivingMode.automatic.rawValue
        run(3)
        // The standing brake lies midway between F3 and F4: coming from 0 the lever stops at the first of them.
        expect(game.session.autopilot && (-4 ... -3).contains(cab.leverNotch) && cab.notch == 0,
               "standing at a platform under CA the lever must be held at F3 or F4, the driver's own position staying 0 (lever \(cab.leverNotch), driver \(cab.notch))")
        run(120) { game.session.train.speed > 3 }
        run(1)
        expect(cab.leverNotch == 4 && cab.notch == 0 && abs(cab.leverTravel - 4) < 0.01, "pulling away under CA the lever must be at T4 (it is at \(cab.leverNotch))")
        // The driver pulls the lever back one notch: the train is theirs, at T3.
        game.perform(.notchDown)
        run(0.2)
        expect(!game.session.autopilot && game.session.takenOver && cab.autoNotch == nil && cab.notch == 3,
               "pulling the lever back from T4 must give the driver the train at T3 (notch \(cab.notch), automatic driving \(game.session.autopilot))")
        // Back to 0 and DÉPART: the automatic driver has it again and works the lever.
        game.perform(.neutral)
        press(.depart)
        run(1.5)
        expect(game.session.autopilot && cab.autoNotch != nil && cab.notch == 0, "after DÉPART under CA the automatic driver must work the lever again")
        // It brakes for the next station with the lever in the braking notches.
        var braked = false
        run(240) {
            if game.session.train.speed > 5 && cab.leverNotch <= -2 { braked = true }
            return game.session.stationIndex == 1 && game.session.servingStation
        }
        expect(braked, "running into a station under CA the lever must come back into the braking notches")

        // PA: the driver gives the departure; the lever follows until the train has arrived, then comes back to 0.
        game.endRun()
        game.startRun(direction: .forward, difficulty: .standard, seed: 1)
        cab.mode = DrivingMode.semiAutomatic.rawValue
        run(120) { game.session.departureReady }
        press(.closeDoors)
        run(20) { game.session.doors.isClosed }
        expect(cab.leverNotch == 0, "under PA the lever must stay where the driver left it until DÉPART")
        press(.depart)
        run(30) { game.session.train.speed > 3 }
        run(1)
        expect(game.session.autopilot && cab.leverNotch == 4 && cab.notch == 0, "pulling away under PA the lever must be at T4 (it is at \(cab.leverNotch))")
        run(240) { !game.session.autopilot }
        run(0.5)
        expect(game.session.arrived && cab.autoNotch == nil && cab.leverNotch == 0 && abs(cab.leverTravel) < 0.01,
               "when PA lets go at the platform the lever must come back to the driver's 0 (it is at \(cab.leverNotch))")
        print(failures == 0 ? "  controller ok: it follows the automatic driver under CA and PA" : "  controller: \(failures) failed")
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
            var session = Session(line: line, direction: .forward, difficulty: .standard)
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
        var session = Session(line: line, direction: .forward, difficulty: .standard)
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
                let limit = line.speedLimit(head: u, direction: .forward)
                // Where must the train be slow or stopped?
                let targetIndex = session.servingStation ? session.stationIndex + 1 : session.stationIndex
                var stopAt = session.stops[min(targetIndex, session.stops.count - 1)]
                // A red signal on the way is stopped at 10 m short. The starting signal just past the marker does
                // not move the station stop: the marker comes first.
                if let next = session.signalling.next(after: u), next.aspect == .red, next.spec.position < stopAt {
                    stopAt = next.spec.position - 10
                }
                let d = stopAt - u
                var required = d > 0.3 ? v * v / (2 * max(d - 0.6, 0.3)) : 2
                for r in line.restrictions(ahead: u, direction: .forward) where r.limit < v {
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
        print(String(format: "Manual drive: finished=%@ elapsed=%d s  score %d/%d  worst stop %.2f m  latest arrival %+.0f s  penalties %d",
                     session.finished ? "true" : "false", Int(session.elapsed), session.score.total, session.score.maximum, worst, latest, session.score.penalties.count))
        for stop in session.score.stops where verbose || abs(stop.stopError) > 2 {
            print(String(format: "  %-24@ error %+.2f m  delay %+5.0f s  points %d/%d/%d", stop.station as NSString, stop.stopError, stop.arrivalDelay,
                         stop.accuracyPoints, stop.punctualityPoints, stop.comfortPoints))
        }
        for penalty in session.score.penalties { print("  PENALTY \(penalty.reason) -\(penalty.points)") }
        if !session.finished || session.score.stops.count != line.stations.count - 1 || worst > 2 || latest > 25 || !session.score.penalties.isEmpty { failures += 1 }
        return failures
    }

    /// Runs the length of every line, a window of the world at a time as the game does while driving, so that
    /// each chunk of each line is built once; then runs a stretch out and back twice, and changes line. The
    /// world must keep to its window: geometry, lights and textures made as the train comes and let go behind
    /// it, nothing more held on a second visit than on the first, and nothing left of a line once another
    /// is loaded.
    private static func worldCheck(game: Game) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  WORLD FAILED: \(what)")
            }
        }
        let renderer = game.renderer
        let home = game.line.id
        let ids = [home] + LineCatalog.summaries.map(\.id).filter { $0 != home }
        /// Textures and materials held with the world built at the start of the line.
        func atStart() -> (textures: Int, materials: Int) {
            game.world.prepare(from: -200, to: 800)
            // What is still to be drawn would be drawn in the frames to come: counted, it is all the same.
            return (renderer.liveTextureCount, game.materials.count)
        }
        var first: (textures: Int, materials: Int)?
        // Somewhere to draw a frame of each line once it is loaded: the cab, the trains and the world must
        // still agree on their materials and textures after a change of line.
        let canvas = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 320, height: 180, mipmapped: false)
        canvas.usage = [.renderTarget, .shaderRead]
        let target = renderer.device.makeTexture(descriptor: canvas)
        expect(target != nil, "no texture to draw into")
        func draw() {
            guard let target else { return }
            for _ in 0..<2 {
                game.update(dt: 1.0 / 60.0)
                renderer.render(game.buildScene(dt: 1.0 / 60.0), to: target, synchronous: true)
            }
            expect(renderer.lastDrawCount > 20, "ligne \(game.line.id): only \(renderer.lastDrawCount) draws in a frame")
        }
        let start = Date()
        var distance = 0.0
        /// The longest the world took over one move of the window, in seconds: a frame's worth of driving.
        var slowest = 0.0
        var posters = 0
        for id in ids {
            game.load(line: id)
            draw()
            let world = game.world, length = game.line.length
            let fresh = atStart()
            if id == home { first = fresh }
            // A scene that is new has every poster drawn before its first frame.
            expect(world.advertCounts.live >= 5 && world.advertCounts.waiting == 0,
                   "ligne \(id): \(world.advertCounts.live) posters at the first station, \(world.advertCounts.waiting) of them not drawn")
            // The posters of each station: fourteen of them, five to seven campaigns, none twice running.
            var sets = Set<[Int]>()
            for station in game.line.stations {
                let plan = Adverts.plan(station: station.id, seed: world.seed)
                let walls = [Array(plan.prefix(World.bayCount)), Array(plan.suffix(World.bayCount))].map { $0.filter { $0 >= 0 } }
                let carried = Set(walls.joined())
                sets.insert(carried.sorted())
                let repeats = walls.contains { wall in zip(wall, wall.dropFirst()).contains { $0 == $1 } }
                expect(plan == Adverts.plan(station: station.id, seed: world.seed), "ligne \(id): the posters of \(station.name) change from one asking to the next")
                expect(walls.joined().count == 14 && carried.allSatisfy { $0 < Adverts.count } && (5...7).contains(carried.count) && !repeats,
                       "ligne \(id): \(station.name) carries \(walls)")
            }
            expect(sets.count > game.line.stations.count * 3 / 4, "ligne \(id): only \(sets.count) different sets of posters in \(game.line.stations.count) stations")
            expect(Adverts.plan(station: 0, seed: world.seed) != Adverts.plan(station: 0, seed: world.seed &+ 1), "ligne \(id): another seed gives the same posters")
            var peak = (chunks: 0, megabytes: 0.0, lights: 0, posters: 0, waiting: 0)
            func run(_ chainages: [Double]) {
                for s in chainages {
                    let began = Date()
                    autoreleasepool { _ = world.prepare(from: s - 200, to: s + 800) }
                    if s > 0 { slowest = max(slowest, Date().timeIntervalSince(began)) }
                    peak.chunks = max(peak.chunks, world.built.count)
                    peak.megabytes = max(peak.megabytes, world.builtMegabytes)
                    peak.lights = max(peak.lights, world.lights.count)
                    peak.posters = max(peak.posters, world.advertCounts.live)
                    peak.waiting = max(peak.waiting, world.advertCounts.waiting)
                }
            }
            run(Array(stride(from: 0.0, through: length, by: 40)))
            distance += length
            let stretch = Array(stride(from: 0.0, through: 1_600, by: 40))
            var held: [(textures: Int, materials: Int)] = []
            for _ in 0..<2 {
                run(stretch + stretch.reversed())
                distance += 3_200
                held.append(atStart())
            }
            expect(held[0] == held[1], "ligne \(id): a second run of the same stretch held \(held[1].textures) textures and \(held[1].materials) materials, the first \(held[0].textures) and \(held[0].materials)")
            expect(peak.chunks <= 70 && peak.megabytes <= 80, "ligne \(id): up to \(peak.chunks) chunks and \(Int(peak.megabytes)) MB built at once")
            expect(peak.lights <= 400, "ligne \(id): up to \(peak.lights) lights at once")
            expect(peak.waiting <= 16, "ligne \(id): up to \(peak.waiting) posters waiting to be drawn")
            posters = max(posters, peak.posters)
            expect(world.chunks.last.map { abs($0.s1 - length) < 0.01 } ?? false, "ligne \(id): the chunks do not reach the end of the line")
        }
        game.load(line: home)
        draw()
        if let first {
            let again = atStart()
            expect(again == first, "back on ligne \(home): \(again.textures) textures and \(again.materials) materials, \(first.textures) and \(first.materials) at first")
        }
        print(String(format: failures == 0 ? "  world ok: %d lines, %.0f km built, %.0f ms a kilometre, slowest step %.1f ms, up to %d of %d posters at once"
                                           : "  world: %d lines, %.0f km built, %.0f ms a kilometre, slowest step %.1f ms, up to %d of %d posters at once",
                     ids.count, distance / 1000, Date().timeIntervalSince(start) * 1000 / (distance / 1000), slowest * 1000, posters, Adverts.count))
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
