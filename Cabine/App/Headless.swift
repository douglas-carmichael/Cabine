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
//           [--simulate 20] [--notch 3] [--pax 300] [--mode 0|1|2] [--tech 0…8] [--svc 0…8]
//           [--look serviceDisplay] [--dials] [--figures 1|2] [--fault cell] [--prepare [--wake] [--demonstrate]]
//
//  (docs/developer-tools.md has every option. `Game.configureForCapture` reads those that set the scene.)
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
            || arguments.contains("--adverts") || arguments.contains("--pcc-test")
    }

    static func value(_ name: String, in arguments: [String]) -> String? {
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
                              ("--adverts", "a directory"), ("--capture", "a file name"), ("--export", "a directory")] {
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
        if arguments.contains("--pcc-test") {
            return centreService(arguments)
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
        game.viewAspect = Float(width) / Float(max(height, 1))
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
    /// `--export <directory>` writes each line as a control centre is told of it, to `ligne-<id>.line.json`.
    private static func describeLines(_ arguments: [String]) -> Int32 {
        let wanted = value("--line", in: arguments)
        let summaries = LineCatalog.summaries.filter { wanted == nil || $0.id == wanted }
        guard !summaries.isEmpty else {
            FileHandle.standardError.write(Data("No line \(wanted ?? ""): choose from \(LineCatalog.summaries.map(\.id).joined(separator: ", "))\n".utf8))
            return 64
        }
        if let directory = value("--export", in: arguments) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            // `--source <file>` makes the package of a line that is not one of the game's own: a data file
            // in the form of the game's, from the importer or from anywhere else.
            var lines: [(id: String, line: Line, source: Data?)] = summaries.map { ($0.id, LineCatalog.line($0.id), LineCatalog.sourceFile(of: $0.id)) }
            if let path = value("--source", in: arguments) {
                guard let file = try? Data(contentsOf: URL(fileURLWithPath: path)),
                      let data = try? JSONDecoder().decode(RealLineData.self, from: file), data.isUsable else {
                    FileHandle.standardError.write(Data("\(path) is not a line file the game can build\n".utf8))
                    return 1
                }
                lines = [(data.id, Line.real(data), file)]
            }
            for (id, line, data) in lines {
                let description = line.described()
                let file = URL(fileURLWithPath: directory).appendingPathComponent("ligne-\(id).line.json")
                // A package: the description a control centre runs the line on, and the line as the game holds
                // it, which is its data file as it stands, for the control centre to keep and hand on.
                guard let described = try? encoder.encode(description) else { return 1 }
                var package = Data("{\"description\":".utf8) + described + Data(",\"format\":1".utf8)
                // The data file, less the line end it finishes on.
                let source = data.map { $0.prefix(upTo: $0.lastIndex { ![0x0A, 0x0D, 0x20, 0x09].contains($0) }.map { $0 + 1 } ?? $0.endIndex) }
                if let source {
                    package += Data(",\"source\":".utf8) + source
                }
                package += Data("}\n".utf8)
                guard (try? JSONSerialization.jsonObject(with: package)) != nil, (try? package.write(to: file)) != nil else {
                    FileHandle.standardError.write(Data("Could not write \(file.path)\n".utf8))
                    return 1
                }
                print(String(format: "Ligne %@: revision %@, %d stations, %d + %d speed limits, %d + %d beacons, %@, %d bytes: %@",
                             description.id, description.rev, description.stations.count, description.tracks[0].zones.count,
                             description.tracks[1].zones.count, description.tracks[0].beaconsM.count, description.tracks[1].beaconsM.count,
                             source == nil ? "built into the game" : "with its source", package.count, file.lastPathComponent))
            }
            return 0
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
        let direction: Direction = value("--dir", in: arguments) == "reverse" ? .reverse : .forward
        // `--centre` draws a service in PCC mode, under a control centre that the tool plays.
        var played = value("--centre", in: arguments).map { PlayedCentre(kind: $0, line: line, direction: direction) }
        var session = Session(line: line, direction: direction, difficulty: .standard, supervised: played != nil)
        var input = DriverInput()
        input.mode = .automatic
        // The driver uses the radio a little on the way, so that the messages page has something on it: a
        // call at 12 s, a link test at 40 s, a passenger taken ill reported at 70 s and acknowledged at 80 s.
        let radio: [(at: Double, act: (inout DriverInput) -> Void)] = [
            (12, { $0.radioCall = true }), (40, { $0.report = .radioCheck }), (70, { $0.report = .passengerIll }), (80, { $0.radioAcknowledge = true })
        ]
        var done = 0
        while session.elapsed < seconds && !session.finished {
            input.radioCall = false
            input.radioAcknowledge = false
            input.report = nil
            if done < radio.count, session.elapsed >= radio[done].at {
                radio[done].act(&input)
                done += 1
            }
            if let told = played?.step(dt: 1.0 / 60.0, session: session, line: line, end: seconds) {
                session.centre = told.centre
                if told.brakes { session.receive(.brake(true)) }
            }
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
        d.automatic = true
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
            if write("service-\(page.rawValue)-\(page.tab.lowercased()).png", { CabPages.drawService($0, d, session.systems, route, session.link) }) { written += 1 }
        }
        // The panes of the Train Systems window, from the same moment.
        let panes = SystemsView.writePanes(for: session.systems, link: session.link, to: URL(fileURLWithPath: directory))
        print(String(format: "wrote %d pages and %d panes to %@ at %d s: %.0f km/h, gradient %+.0f ‰, traction %.0f kN, electric brake %.0f kN, discs %.0f kN, doors %@",
                     written, panes, directory, Int(session.elapsed), session.train.speed * 3.6, session.train.gradient * 1000,
                     session.systems.motion.traction / 1000, session.systems.electricBrakeForce / 1000,
                     session.systems.frictionBrakeForce / 1000, String(describing: session.doors.phase)))
        return written == TechnicalPage.allCases.count + ServicePage.allCases.count && panes == SystemsSection.allCases.count ? 0 : 1
    }

    /// Drives whole services with the automatic driver and checks the result: under PA with a driver working
    /// the doors and giving each departure, and under CA with nobody touching anything.
    /// Runs every check on the game's line: Ligne 21, or the one `--line` names. Without `--line` it also runs
    /// a service each way on every real line, and the automatic driver alone over each of them.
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
        failures += steadiness(line: line)
        failures += cbtcCheck(line: line)
        failures += incidentsCheck(line: line)
        failures += preparationCheck(line: line)
        failures += sheddingCheck(line: line)
        failures += radioCheck(line: line)
        failures += berthing(line: line)
        failures += manualDrive(line: line, verbose: verbose)
        if value("--line", in: arguments) == nil { failures += realLines(verbose: verbose) }
        failures += controllerCheck(game: game)
        failures += coachingCheck(game: game)
        failures += deskCheck(game: game)
        failures += crowdCheck(game: game)
        failures += ridersCheck()
        failures += worldCheck(game: game)
        let panels = startPanels(game: game, directory: nil).failures
        print(panels == 0 ? "  start panel ok: the directions offered follow the line" : "  start panel: \(panels) failed")
        failures += panels
        failures += centreCheck(line: line)
        failures += followCheck(game: game)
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
    /// service prints one line, and more only where something is wrong. Then the automatic driver's
    /// steadiness on each of those lines.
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
        // And the automatic driver alone over each of them, both ways: what it asks of the train must be as
        // steady there as on the game's own line, whatever their gradients and limits.
        let real = LineCatalog.summaries.filter(\.isReal)
        let steady = Collector(count: real.count)
        DispatchQueue.concurrentPerform(iterations: real.count) { i in
            var lines: [String] = []
            let line = LineCatalog.line(real[i].id)
            let failures = steadiness(line: line, name: "Ligne \(line.designation) ") { lines.append($0) }
            steady.set(i, failures: failures, output: lines)
        }
        let steadiest = steady.results
        steadiest.output.forEach { print($0) }
        return results.failures + steadiest.failures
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
        var miscounted = 0, mostAboard = 0
        var unboarded = 0, toBoard = 0, boarded = 0, wasServing = session.servingStation
        var linkSteps = 0, linkUp = 0, slowest = 0.0, signedIn: Double?
        var accessPoints = Set<Int>(), cells = Set<Int>(), zones = Set<Int>()
        var steps: [PCCLink.Event] = []
        // The most the train has been over its limit while the automatic driver had it, m/s (under it: negative).
        var overLimit = -Double.infinity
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
            if session.autopilot { overLimit = max(overLimit, session.train.speed - session.speedLimit(line: line)) }
            // Every car holds a whole number of people, never fewer than none nor more than it has room
            // for, and between stations the technical model counts the same ones.
            for (car, count) in session.carPassengers.enumerated() {
                let saloon = session.systems.saloons[car].passengers
                if count < 0 || count > Rame.cars[car].capacity * 6 / 5 || (!session.servingStation && saloon != Double(count)) { miscounted += 1 }
            }
            mostAboard = max(mostAboard, session.passengers)
            // Whoever was to get in at a stop is in when the train leaves.
            if session.servingStation {
                toBoard = session.exchange.boarding.reduce(0, +)
                boarded = session.exchange.boarded.reduce(0, +)
            } else if wasServing {
                unboarded += toBoard - boarded
            }
            wasServing = session.servingStation
            // The link to the PCC: once signed in it stays up, from one access point to the next.
            if signedIn == nil, session.link.isUp { signedIn = session.elapsed }
            if session.elapsed > 10 {
                linkSteps += 1
                if session.link.isUp {
                    linkUp += 1
                    slowest = max(slowest, session.link.latency)
                }
            }
            for event in session.systems.journal.suffix(4) {
                if case let .link(step) = event.kind, !steps.contains(step) { steps.append(step) }
            }
            accessPoints.insert(session.link.front.accessPoint)
            cells.insert(session.link.cell)
            zones.insert(session.link.zone)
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
        // The automatic driver keeps the train under every limit: a train it is driving is never over one.
        // (Speed supervision only sounds at 5 km/h over, and only brakes at 10: neither would show here.)
        if overLimit > 0 {
            failures += 1
            print(String(format: "  OVER THE LIMIT %@: the automatic driver had the train %.1f km/h over a limit", title, overLimit * 3.6))
        }
        // The passengers: counted right all the way, everyone who was to get in at a stop aboard when the
        // train left it, and everyone out at the terminus.
        if miscounted > 0 || session.passengers != 0 || unboarded != 0 || mostAboard == 0 {
            failures += 1
            print("  PASSENGERS \(title): \(miscounted) wrong counts, \(session.passengers) still aboard at the terminus, \(unboarded) left on the platforms who were to board, \(mostAboard) aboard at most")
        }
        // The link: up nearly all the way, every flow exchanged at its own rate, and the train handed from
        // access point to access point, cell to cell and zone to zone down the line.
        // It signs in step by step, each step in the journal in its turn: heard, authenticated, admitted,
        // routed, tunnelled, in session with its zone controller, registered at the PCC, told of the others.
        // And every message is accounted for: sent and acknowledged or lost, received or missed or rejected.
        let link = session.link
        let up = Double(linkUp) / Double(max(linkSteps, 1))
        let reports = link.flows[PCCLink.FlowKind.location.rawValue].frames, due = Int((session.elapsed - (signedIn ?? 0)) / 0.2)
        let silent = link.flows.filter { $0.kind.period != nil && $0.frames == 0 }.count
        let along = Int((session.stops[session.stops.count - 1] - session.stops[0]) / PCCLink.spacing)
        let order: [PCCLink.Event] = [.scanning, .authenticating, .authenticated, .admitted(network: PCCLink.signallingNetwork), .addressed, .tunnelOpened,
                                      .databaseChecked, .registered, .localised, .authorityGranted]
        let places = order.map { step in steps.firstIndex(of: step) ?? -1 }
        let inOrder = !places.contains(-1) && places == places.sorted() && steps.contains { if case .cellHeard = $0 { true } else { false } }
            && steps.contains { if case .discovered = $0 { true } else { false } }
        let counted = link.counters, messages = link.flows.reduce(0) { $0 + $1.frames }
        let accounted = counted.sent + counted.received + counted.missed + counted.rejected == messages && counted.acknowledged <= counted.sent
        let reached = PCCLink.Equipment.allCases.allSatisfy { link.answer(of: $0) != nil }
        let summary = String(format: "signed in after %.1f s, up %.1f %% of the time, %d location reports for %d due, %d access points, %d cells, %d zones, answers within %.0f ms, %d of %d messages dropped (%.2f %% through)",
                             signedIn ?? -1, up * 100, reports, due, accessPoints.count, cells.count, zones.count, slowest, counted.dropped, messages, counted.success * 100)
        if (signedIn ?? 99) > 9 || up < 0.97 || silent > 0 || abs(reports - due) > due / 8 || accessPoints.count < along - 1
            || cells.count < (line.stations.count + 1) / 2 || zones.count < (line.stations.count + 4) / 5 || slowest > 400
            || !inOrder || !accounted || !reached || counted.success < 0.99 || !link.access.admitted || !link.access.tunnelled {
            failures += 1
            print("  LINK \(title): \(summary), \(silent) flows silent, steps in the journal \(inOrder ? "in order" : "missing or out of order: \(steps)"), messages \(accounted ? "accounted for" : "not accounted for"), wayside equipment \(reached ? "reached" : "not all reached")")
        } else if verbose || (!brief && direction == .forward && mode == .semiAutomatic) {
            print("  link \(direction) \(mode.code): \(summary)")
        }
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
        run(60) { $0.train.speed > 3 }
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
        // (Half the widest step between two detents, and half of what holds the lever in the one it is in.)
        expect(worst <= 0.15 + TrainSpec.detentHold / 2 + 0.001, String(format: "the lever must never be far from the command (%.3f at worst)", worst))
        print(failures == 0 ? "  hand-over rules ok" : "  hand-over rules: \(failures) failed")
        return failures
    }

    /// Runs the automatic driver alone from each station to the next, each way, on clear track, and adds up
    /// how far what it asks of the train moves on the way (the sum of every change, where +1 is full power
    /// and −1 full braking). A driver who pulls away, eases off, brakes for a curve or two and then for the
    /// station moves the controller through a few times its travel, and a little more for every limit on the
    /// way; one that flickers between power and brake moves it through hundreds. Once the train is under way
    /// what it asks never leaps: the brake is eased off and the power brought on, as a hand moves a
    /// controller. And the lever that shows it, which goes to the nearest detent, is not rocked on the way
    /// into the station: over the last 200 m it changes its way three times at most (into the brake, eased
    /// where the gradient or a limit lets it, and into the hold that keeps the train at the mark).
    /// `name` goes before what is printed, for a line that is not the one being tested throughout.
    private nonisolated static func steadiness(line: Line, name: String = "", print: (String) -> Void = { Swift.print($0) }) -> Int {
        var failures = 0
        let dt = 1.0 / 120.0
        var worst = 0.0, worstTurns = 0
        for direction in Direction.allCases {
            let stations = line.stations(in: direction)
            let stops = stations.map { line.stopPosition($0, direction) }
            let zones = line.zones(in: direction)
            for k in 0..<(stops.count - 1) {
                var body = TrainBody(position: stops[k])
                var time = 0.0, travel = 0.0, last = 0.0
                var leaps = 0
                var lastLimit = line.speedLimit(head: body.position, direction: direction)
                var lever = 0, way = 0, turns = 0
                var moves: [String] = []
                while time < 400 {
                    let u = body.position
                    let limit = line.speedLimit(head: u, direction: direction)
                    let command = line.automaticCommand(speed: body.speed, at: u, direction: direction, stopAt: stops[k + 1])
                    travel += abs(command - last)
                    // The last of the run is the hold that keeps the train where it has stopped: that one is sudden.
                    if stops[k + 1] - u > 1 && body.speed > 1 && abs(command - last) > 0.2 {
                        leaps += 1
                        print(String(format: "    %.0f m from the mark at %.1f km/h the command went from %+.2f to %+.2f: limit %.0f then %.0f km/h, gradient %+.1f ‰, limits ahead: %@",
                                     stops[k + 1] - u, body.speed * 3.6, last, command, lastLimit * 3.6, limit * 3.6,
                                     line.grade(u: u - TrainSpec.length / 2, direction: direction) * 1000,
                                     line.restrictions(ahead: u, direction: direction).map { String(format: "%.0f km/h in %.0f m", $0.limit * 3.6, $0.distance) }.joined(separator: ", ")))
                    }
                    last = command
                    lastLimit = limit
                    let notch = TrainSpec.notch(nearest: command, from: lever)
                    if notch != lever {
                        let now = notch > lever ? 1 : -1
                        if stops[k + 1] - u < 200 {
                            if way != 0 && now != way { turns += 1 }
                            moves.append(String(format: "%d at %.0f m (%.0f km/h, %+.0f ‰)", notch, stops[k + 1] - u, body.speed * 3.6,
                                                line.grade(u: u - TrainSpec.length / 2, direction: direction) * 1000))
                        }
                        way = now
                        lever = notch
                    }
                    body.step(dt: dt, command: command, emergencyBrake: false, grade: { line.grade(u: $0, direction: direction) },
                              curvature: { line.curvature(u: $0, direction: direction) })
                    time += dt
                    if body.isStopped && stops[k + 1] - body.position < 1 && time > 5 { break }
                }
                worst = max(worst, travel)
                worstTurns = max(worstTurns, turns)
                // Pulling away and stopping take the controller through its travel twice over; each limit on
                // the way may take it from power to brake and back.
                let limits = zones.filter { $0.exit > stops[k] - TrainSpec.length && $0.entry < stops[k + 1] }.count
                let allowed = 5.0 + 2.5 * Double(limits)
                if travel > allowed || leaps > 0 || turns > 3 || abs(stops[k + 1] - body.position) > 0.6 {
                    failures += 1
                    print(String(format: "  %@AUTOMATIC DRIVER FAILED: from %@ to %@ the command moved through %.1f (%.1f allowed, for %d limits on the way), leapt %d times, the lever changed its way %d times over the last 200 m, and the train stopped %+.2f m from the mark",
                                 name, stations[k].name, stations[k + 1].name, travel, allowed, limits, leaps, turns, body.position - stops[k + 1]))
                    if turns > 3 { print("    the lever went to " + moves.joined(separator: "; ")) }
                }
            }
        }
        if failures == 0 {
            print(String(format: "  %@automatic driver ok: steady from every station to the next, both ways (the command moves through %.1f at most and never leaps; on the way in the lever changes its way %d times at most)",
                         name, worst, worstTurns))
        }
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

        // CA: once it has signed in to the network and has its movement authority, the train holds itself at
        // the platform, then leaves by itself.
        game.startRun(direction: .forward, difficulty: .standard, seed: 1)
        cab.mode = DrivingMode.automatic.rawValue
        run(9)
        // The standing brake lies midway between F3 and F4: coming from 0 the lever stops at the first of them.
        expect(game.session.autopilot && (-4 ... -3).contains(cab.leverNotch) && cab.notch == 0,
               "standing at a platform under CA the lever must be held at F3 or F4, the driver's own position staying 0 (lever \(cab.leverNotch), driver \(cab.notch))")
        run(120) { game.session.train.speed > 3 }
        run(1)
        // (T4 where the line lets the train pull away at full power; a lower notch out of a slow curve.)
        let pulling = cab.leverNotch
        expect(pulling >= 1 && cab.notch == 0 && abs(Double(cab.leverTravel) - Double(pulling)) < 0.01
               && game.session.automaticCommand.map { TrainSpec.notch(nearest: $0, from: pulling) } == pulling,
               "pulling away under CA the lever must be in the traction notch nearest what the automatic driver asks (it is at \(pulling))")
        // The driver pulls the lever back one notch: the train is theirs, at the notch below.
        game.perform(.notchDown)
        run(0.2)
        expect(!game.session.autopilot && game.session.takenOver && cab.autoNotch == nil && cab.notch == pulling - 1,
               "pulling the lever back from T\(pulling) must give the driver the train at the notch below (notch \(cab.notch), automatic driving \(game.session.autopilot))")
        // Back to 0 and DÉPART: the automatic driver has it again and works the lever.
        game.perform(.neutral)
        press(.depart)
        run(1.5)
        expect(game.session.autopilot && cab.autoNotch != nil && cab.notch == 0, "after DÉPART under CA the automatic driver must work the lever again")
        // It brakes for the next station with the lever in the braking notches, and gets there the way a hand
        // would take it: without rocking to and fro on the way.
        var braked = false
        var last = cab.leverNotch, way = 0, turns = 0, clicks = 0
        game.pendingClicks = 0
        run(240) {
            if game.session.train.speed > 5 && cab.leverNotch <= -2 { braked = true }
            let notch = cab.leverNotch
            if notch != last {
                let now = notch > last ? 1 : -1
                if way != 0 && now != way { turns += 1 }
                way = now
                last = notch
            }
            clicks += game.pendingClicks
            game.pendingClicks = 0
            return game.session.stationIndex == 1 && game.session.servingStation
        }
        expect(braked, "running into a station under CA the lever must come back into the braking notches")
        expect(turns <= 8, "running to the next station under CA the lever must not rock: it changed its way \(turns) times")
        expect(clicks == 0, "the lever must move in silence while the automatic driver works it: \(clicks) clicks")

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
        expect(game.session.autopilot && cab.leverNotch >= 1 && cab.notch == 0
               && game.session.automaticCommand.map { TrainSpec.notch(nearest: $0, from: cab.leverNotch) } == cab.leverNotch,
               "pulling away under PA the lever must be in the traction notch nearest what the automatic driver asks (it is at \(cab.leverNotch))")
        run(240) { !game.session.autopilot }
        run(0.5)
        expect(game.session.arrived && cab.autoNotch == nil && cab.leverNotch == 0 && abs(cab.leverTravel) < 0.01,
               "when PA lets go at the platform the lever must come back to the driver's 0 (it is at \(cab.leverNotch))")
        print(failures == 0 ? "  controller ok: it follows the automatic driver under CA and PA" : "  controller: \(failures) failed")
        return failures
    }

    /// The prompts that walk a driver through the first run of a service must follow the CONDUITE selector.
    /// On PA, with the doors locked, the driver is told to press DÉPART, and never to push the controller
    /// forward: that would be driving by hand with the selector on PA, and nothing would keep the train to
    /// its limits. When PA lets go at the next platform the driver is told to open the doors, having had no
    /// prompt on the way. On CM the driver is told to push the controller forward, and to press DÉPART if
    /// the selector is then turned to PA with the train still at the platform.
    private static func coachingCheck(game: Game) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  PROMPTS FAILED: \(what)")
            }
        }
        guard let cab = game.cab else {
            print("  PROMPTS FAILED: no cab")
            return 1
        }
        let dt = 1.0 / 60.0
        var seen: [String] = []
        func run(_ seconds: Double, until done: () -> Bool = { false }) {
            var t = 0.0
            while t < seconds && !done() {
                autoreleasepool { game.update(dt: dt) }
                for toast in game.hud.toasts where !seen.contains(toast.text) { seen.append(toast.text) }
                t += dt
            }
        }
        func press(_ action: GameAction) {
            game.perform(action, pressed: true)
            run(0.1)
            game.perform(action, pressed: false)
        }
        let coaching = game.coaching
        game.coaching = true
        defer {
            game.endRun()
            cab.mode = DrivingMode.manual.rawValue
            game.coaching = coaching
        }
        let push = String(localized: "Doors locked. Push the controller forward (W) to move off.")
        let depart = String(localized: "Doors locked. Press DÉPART (D): the train drives itself to the next station.")
        let open = String(localized: "Stopped at the platform. Open the right-hand doors (E).")

        // PA from the start: DÉPART, then the doors at the next platform.
        game.startRun(direction: .forward, difficulty: .standard, seed: 1)
        cab.mode = DrivingMode.semiAutomatic.rawValue
        run(120) { game.session.departureReady }
        press(.closeDoors)
        run(20) { game.session.doors.isClosed }
        run(1)
        expect(seen.contains(depart) && !seen.contains(push),
               "with the selector on PA and the doors locked the driver must be told to press DÉPART, not to push the controller forward")
        press(.depart)
        run(30) { game.session.autopilot }
        run(240) { !game.session.autopilot }
        run(1)
        expect(game.session.arrived && seen.contains(open), "when PA lets go at the next platform the driver must be told to open the doors")
        expect(!seen.contains(push), "a driver who leaves the train to PA must never be told to push the controller forward")

        // CM: the controller; and DÉPART if the selector is turned to PA before the train has left.
        game.endRun()
        seen = []
        game.startRun(direction: .forward, difficulty: .standard, seed: 1)
        run(120) { game.session.departureReady }
        press(.closeDoors)
        run(20) { game.session.doors.isClosed }
        run(1)
        expect(seen.contains(push) && !seen.contains(depart), "with the selector on CM and the doors locked the driver must be told to push the controller forward")
        cab.mode = DrivingMode.semiAutomatic.rawValue
        run(1)
        expect(seen.contains(depart), "a driver who turns the selector to PA with the doors locked must then be told to press DÉPART")
        print(failures == 0 ? "  prompts ok: they follow the CONDUITE selector" : "  prompts: \(failures) failed")
        return failures
    }

    /// The signalling, which is CBTC in moving block. Behind a train that stands at the next platform, the
    /// automatic driver must bring its train to a stand short of the end of its movement authority, which is
    /// a margin short of that train's rear, without an emergency brake application, with the signals it
    /// comes to cancelled; and when the train ahead leaves it must follow at once, never nearer than the
    /// margin, and berth as usual. A driver who does not brake for the end of the authority must be warned,
    /// then braked by the train's own equipment, and stopped short of the end; that is charged. With relaxed
    /// rules the driver is only warned.
    private nonisolated static func cbtcCheck(line: Line) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  CBTC FAILED: \(what)")
            }
        }
        let dt = 1.0 / 60.0
        /// Metres from the nose to the rear of the train ahead.
        func gap(_ session: Session) -> Double {
            session.traffic.trains.map { $0.body.tail - session.train.position }.filter { $0 > 0 }.min() ?? .infinity
        }

        // Under the automatic driver, behind a train that stays 150 s longer at the next platform.
        var session = Session(line: line, direction: .forward, difficulty: .standard)
        var input = DriverInput()
        input.mode = .automatic
        session.debugHoldAhead(for: 150)
        var least = Double.infinity, stood: Double?, braked = false, lit = 0
        var aheadLeft: Double?, followed: Double?
        while session.elapsed < 400 && !(session.stationIndex == 1 && session.servingStation) {
            session.step(dt: dt, input: input, line: line)
            let room = gap(session)
            least = min(least, room)
            if session.emergencyActive { braked = true }
            if session.underControl, let next = session.signalling.next(after: session.train.position), !session.signalling.cancelled[next.spec.index] { lit += 1 }
            if stood == nil, session.stationIndex == 1, session.train.isStopped, !session.arrived { stood = room }
            if let ahead = session.traffic.trains.filter({ $0.body.tail > session.train.position }).min(by: { $0.body.tail < $1.body.tail }) {
                if stood != nil, aheadLeft == nil, ahead.body.speed > 0.3 { aheadLeft = session.elapsed }
            }
            if aheadLeft != nil, followed == nil, session.train.speed > 0.3 { followed = session.elapsed }
        }
        expect(stood != nil, "behind a train standing at the next platform the automatic driver must come to a stand in the tunnel")
        if let stood {
            expect(stood >= CBTC.safetyMargin && stood < CBTC.safetyMargin + CBTC.stoppingShort + 12,
                   "it must stand short of the end of its authority, a margin short of the train ahead: \(String(format: "%.1f", stood)) m from its rear")
        }
        expect(least >= CBTC.safetyMargin - 0.5, "a train under CBTC must never be nearer the train ahead than the margin: \(String(format: "%.1f", least)) m")
        expect(!braked && session.score.penalties.isEmpty, "the automatic driver must not need the emergency brake to stop for the end of its authority")
        // (The signals follow the train's state a step behind: the one step on which it takes its authority.)
        expect(lit <= 1, "every signal a train under CBTC comes to must be cancelled for it: one was lit on \(lit) steps")
        if let aheadLeft, let followed {
            expect(followed - aheadLeft < 6, "when the train ahead leaves, the train behind must follow at once: it waited \(String(format: "%.1f", followed - aheadLeft)) s")
        } else {
            expect(false, "the train behind must follow the train ahead when it leaves")
        }
        expect(session.stationIndex == 1 && session.servingStation && abs(session.score.stops.last?.stopError ?? 9) < 0.6,
               "it must then berth at the platform as usual")

        // A driver who does not brake for the end of the authority: warned, then braked, and stopped short.
        func drive(_ difficulty: Difficulty) -> (session: Session, warned: Bool, braked: Bool, short: Double) {
            var session = Session(line: line, direction: .forward, difficulty: difficulty)
            var input = DriverInput()
            session.debugHoldAhead(for: 600)
            var warned = false, braked = false, short = Double.infinity
            while session.elapsed < 240 {
                input.closeDoors = session.doors.phase == .open && session.departureReady
                // The limits kept, as the automatic driver keeps them, with never a thought for the train ahead.
                let wanted = line.automaticCommand(speed: session.train.speed, at: session.train.position, direction: .forward, stopAt: nil)
                input.notch = session.doors.isClosed && !session.emergencyActive ? TrainSpec.notch(nearest: wanted, from: input.notch) : 0
                session.step(dt: dt, input: input, line: line)
                if session.curveWarning { warned = true }
                if session.emergencyCauses.contains(.endOfAuthority) { braked = true }
                if let room = session.authorityRoom { short = min(short, room) }
                if braked && session.train.isStopped { break }
                if gap(session) < 2 { break }
            }
            return (session, warned, braked, short)
        }
        let careless = drive(.standard)
        expect(careless.warned && careless.braked, "a driver who does not brake for the end of the authority must be warned, then braked by the train's equipment")
        expect(careless.short > 0 && gap(careless.session) >= CBTC.safetyMargin - 0.5,
               "the train must be stopped short of the end of its authority: \(String(format: "%.1f", careless.short)) m short, \(String(format: "%.1f", gap(careless.session))) m from the train ahead")
        expect(careless.session.score.penalties.count == 1, "being stopped by the equipment must be charged to the driver, once: \(careless.session.score.penalties.map(\.reason))")
        let relaxed = drive(.relaxed)
        expect(relaxed.warned && !relaxed.braked, "with relaxed rules the driver must be warned and not braked")
        if failures == 0 {
            print(String(format: "  cbtc ok: the automatic driver stands %.1f m behind the train ahead and follows it %.1f s after it leaves, never nearer than %.1f m; a driver who does not brake is stopped %.1f m short of the end of the authority",
                         stood ?? 0, (followed ?? 0) - (aheadLeft ?? 0), least, careless.short))
        } else {
            print("  cbtc: \(failures) failed")
        }
        return failures
    }

    /// What a fault of the radio link does. A silent cell must stop a train that is running on its movement
    /// authority, by an emergency brake application that is not charged to the driver, raise an alarm in the
    /// cab and go in the journal; the lineside signals must then be lit for it. When the cell is heard again
    /// the train must have its movement authority back, and take DÉPART again. The same fault must brake a
    /// train driven by hand under CBTC just the same, and leave it to run on the signals. A fault that leaves
    /// the movement authority alone (the supervision not answering) must only raise a caution, and a zone
    /// controller that changes over within the time allowed must not stop the train either.
    private nonisolated static func incidentsCheck(line: Line) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  INCIDENTS FAILED: \(what)")
            }
        }
        let dt = 1.0 / 60.0
        /// A service under `mode`, run until the train is well on its way between two stations.
        func underway(_ mode: DrivingMode, rules: Difficulty = .standard) -> (Session, DriverInput) {
            var session = Session(line: line, direction: .forward, difficulty: rules)
            var input = DriverInput()
            input.mode = .automatic
            // (Wherever the line first lets it: at a fair speed, with room ahead before the next stop.)
            while session.elapsed < 900 && !(session.train.speed > 6 && session.autopilot && session.distanceToStop > 220) {
                session.step(dt: dt, input: input, line: line)
            }
            if mode == .manual {
                // The driver takes the train from the automatic driver and keeps it rolling.
                input.mode = .manual
                input.notch = 1
            }
            session.step(dt: dt, input: input, line: line)
            session.events.removeAll()
            return (session, input)
        }
        func run(_ session: inout Session, _ input: DriverInput, _ seconds: Double, until done: (Session) -> Bool = { _ in false }) {
            var t = 0.0
            while t < seconds && !done(session) {
                session.step(dt: dt, input: input, line: line)
                t += dt
            }
        }
        func journal(_ session: Session, has event: PCCLink.Event) -> Bool {
            session.systems.journal.contains { $0.kind == .link(event) }
        }

        // A silent cell, under the automatic driver.
        var (session, input) = underway(.automatic)
        expect(session.autopilot && session.link.hasAuthority, "under CA between stations the train must have a movement authority")
        session.debugFault(.cell, for: 10)
        run(&session, input, 5)
        expect(session.emergencyCauses.contains(.communication) || session.train.isStopped, "a silent cell must brake a train the automatic driver has: speed \(String(format: "%.1f", session.train.speed)) m/s after 5 s")
        expect(!session.autopilot, "the automatic driver must let go when the movement authority is lost")
        expect(session.link.alert?.alarm == true, "a lost link must raise an alarm in the cab")
        expect(journal(session, has: .fault(.cell)) && journal(session, has: .authorityExpired), "the fault and the loss of the movement authority must be in the journal")
        run(&session, input, 20) { $0.train.isStopped && $0.link.hasAuthority && !$0.emergencyActive }
        expect(session.train.isStopped && session.link.hasAuthority && session.link.alert == nil, "once the cell is heard again the train must have its movement authority back and the alarm must clear")
        expect(session.score.penalties.isEmpty, "a brake application for a lost link must not be charged to the driver: \(session.score.penalties.map(\.reason))")
        input.depart = true
        session.step(dt: dt, input: input, line: line)
        input.depart = false
        run(&session, input, 30) { $0.autopilot && $0.train.speed > 3 }
        expect(session.autopilot && session.train.speed > 3, "after DÉPART the automatic driver must take the train again")

        // Under Relaxed rules the train's equipment brakes nothing, so it is the automatic driver that must
        // stop a train it has when the movement authority goes: with the service brake, to a stand, never
        // letting go of it on the move (nobody would be driving it), never gathering speed nor running over
        // a limit on the way, and with nothing charged. It lets go at the stand, even when the authority has
        // come back by then (a zone controller a little too long changing over), and takes DÉPART again.
        // Under CA, and under PA, which a driver may come down to on the move.
        for (mode, fault, seconds) in [(DrivingMode.automatic, PCCLink.Fault.cell, 10.0), (.semiAutomatic, .zoneController, 4.5)] {
            (session, input) = underway(.automatic, rules: .relaxed)
            input.mode = mode
            run(&session, input, 1)
            expect(session.autopilot, "coming down to \(mode.code) on the move must leave the train with the automatic driver")
            session.debugFault(fault, for: seconds)
            var lostAt: Double?, gathered = 0.0, dropped = false, braked = false, over = false, time = 0.0
            while time < 45 && !(lostAt != nil && session.train.isStopped && !session.autopilot) {
                session.step(dt: dt, input: input, line: line)
                time += dt
                if lostAt == nil, !session.link.hasAuthority { lostAt = session.train.speed }
                guard let lostAt else { continue }
                gathered = max(gathered, session.train.speed - lostAt)
                dropped = dropped || (!session.autopilot && !session.train.isStopped)
                braked = braked || session.emergencyActive
                over = over || session.overspeed
            }
            let rules = "under Relaxed rules and \(mode.code)"
            expect(lostAt != nil, "\(rules), the fault must cost the train its movement authority")
            expect(session.train.isStopped && !session.autopilot,
                   "\(rules), the automatic driver must bring a train that has lost its movement authority to a stand and let go there: \(String(format: "%.1f", session.train.speed)) m/s after \(Int(time)) s, automatic driving \(session.autopilot)")
            expect(!dropped, "\(rules), the automatic driver must not let go of a train that is moving when the movement authority is lost")
            expect(!braked && session.score.penalties.isEmpty, "\(rules), a lost movement authority must apply no emergency brake and charge nothing: \(session.score.penalties.map(\.reason))")
            expect(gathered < 0.5 && !over, "\(rules), the train must not gather speed (\(String(format: "%+.1f", gathered)) m/s) nor run over a limit once its movement authority is lost")
            expect(mode != .automatic || session.takenOver, "\(rules), the train must then wait for DÉPART")
            run(&session, input, 30) { $0.link.hasAuthority }
            input.depart = true
            session.step(dt: dt, input: input, line: line)
            input.depart = false
            run(&session, input, 30) { $0.autopilot && $0.train.speed > 3 }
            expect(session.autopilot && session.train.speed > 3, "\(rules), the automatic driver must take the train again on DÉPART once the authority is back")
        }

        // The same fault, driving by hand under CBTC: the train is braked just the same, the signals ahead
        // are lit for it, and it may run on them.
        (session, input) = underway(.manual)
        expect(session.underControl && session.signalling.next(after: session.train.position).map { session.signalling.cancelled[$0.spec.index] } == true,
               "the signals ahead of a train under CBTC must be cancelled")
        session.debugFault(.cell, for: 30)
        run(&session, input, 6)
        expect(session.emergencyCauses.contains(.communication) || session.train.isStopped, "a silent cell must brake a train driven by hand under CBTC as it does any other")
        expect(session.link.alert?.alarm == true, "a lost link must raise an alarm in the cab whoever drives")
        input.notch = 0
        run(&session, input, 12) { $0.train.isStopped && !$0.emergencyActive }
        expect(!session.underControl && session.signalling.next(after: session.train.position).map { !session.signalling.cancelled[$0.spec.index] } == true,
               "the signals ahead of a train that has lost its movement authority must be lit for it")
        input.notch = 2
        run(&session, input, 6)
        expect(session.train.speed > 2 && session.score.penalties.isEmpty, "a train without its movement authority must be free to run by hand on the signals")
        input.notch = 0

        // The supervision not answering: a caution, the movement authority kept, no orders meanwhile.
        (session, input) = underway(.automatic)
        let orders = session.link.flows[PCCLink.FlowKind.regulation.rawValue].frames
        session.debugFault(.supervision, for: 12)
        run(&session, input, 10)
        expect(session.autopilot && !session.emergencyActive && session.link.hasAuthority, "the supervision not answering must not stop the train")
        expect(session.link.alert.map { !$0.alarm } == true, "the supervision not answering must raise a caution, not an alarm")
        expect(session.link.flows[PCCLink.FlowKind.regulation.rawValue].frames == orders && session.link.answer(of: .supervision) == nil,
               "no order may come from a supervision that cannot be reached")

        // The tunnel's keys failing to renew: it is open again before the movement authority can run out,
        // wherever in the authority's period it happens.
        (session, input) = underway(.automatic)
        for tenths in 0..<6 {
            run(&session, input, 0.5 + 0.1 * Double(tenths))
            session.debugFault(.tunnel, for: Double(PCCLink.Fault.tunnel.duration.upperBound))
            run(&session, input, 4)
            expect(session.autopilot && !session.emergencyActive && session.link.hasAuthority,
                   "a tunnel that has to be opened again must not cost the train its movement authority (try \(tenths + 1))")
        }

        // A zone controller changing over: in time, nothing; too slowly, a stop.
        (session, input) = underway(.automatic)
        session.debugFault(.zoneController, for: 2)
        run(&session, input, 6)
        expect(session.autopilot && !session.emergencyActive, "a zone controller that changes over within the time allowed must not stop the train")
        session.debugFault(.zoneController, for: 6.5)
        run(&session, input, 6)
        expect(session.emergencyCauses.contains(.communication) || session.train.isStopped, "a zone controller that is too long changing over must stop the train")

        print(failures == 0 ? "  incidents ok: a lost movement authority stops the train, whoever drives, and leaves it to run on the signals (under Relaxed rules the automatic driver stops its own); lesser faults only raise a caution"
              : "  incidents: \(failures) failed")
        return failures
    }

    /// A service that begins with the train stabled. Asleep it must draw nothing from the line, run no
    /// compressor, keep its radios off, its doors shut and its traction locked. Each step must be done by
    /// what the driver is told to do, and by nothing else, in order: the service switch, the wait for the
    /// computers, the line breakers, the check that nothing of the load is shed, the air, the brake test,
    /// the vigilance test, the call to the control centre, and the doors. Then the train is in service, the timetable starts from there, and the run to
    /// the next station is an ordinary one.
    private nonisolated static func preparationCheck(line: Line) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  PREPARATION FAILED: \(what)")
            }
        }
        let dt = 1.0 / 60.0
        var session = Session(line: line, direction: .forward, difficulty: .standard, prepare: true)
        var input = DriverInput()
        input.serviceSwitch = false
        func run(_ seconds: Double, until done: (Session) -> Bool = { _ in false }) {
            var t = 0.0
            while t < seconds && !done(session) {
                session.step(dt: dt, input: input, line: line)
                t += dt
            }
        }
        /// One press of a button: true for one step.
        func press(_ key: WritableKeyPath<DriverInput, Bool>) {
            input[keyPath: key] = true
            session.step(dt: dt, input: input, line: line)
            input[keyPath: key] = false
        }

        // Stabled.
        run(3)
        expect(session.preparation == .asleep && !session.servingStation && session.doors.isClosed, "a train to be prepared must begin asleep, its doors shut")
        expect(session.link.state == .searching && session.link.counters.sent == 0, "the radios of a stabled train must be off")
        expect(session.systems.converters.allSatisfy { $0.inputCurrent == 0 } && !session.systems.compressorRunning && session.systems.air.mainReservoir < 5.2,
               "a stabled train must draw nothing from the line and run no compressor")
        input.notch = 4
        run(3)
        expect(session.train.speed == 0, "a train that is not in service must not move: \(session.train.speed) m/s at T4")
        input.notch = 0
        press(\.openRight)
        expect(session.doors.isClosed, "the doors of a train that is not in service must stay shut")
        press(\.breakers)
        press(\.vigilance)
        expect(session.preparation == .asleep, "nothing but the service switch may wake the train")

        // The service switch: the computers start, then the radios.
        input.serviceSwitch = true
        run(1)
        expect(session.preparation == .starting, "the service switch must start the train's computers")
        run(12) { $0.preparation == .breakers }
        expect(session.preparation == .breakers, "the computers must be up \(Int(Session.startingTime)) s after the service switch")
        run(8)
        expect(session.link.isUp, "once the train is awake its radios must sign in to the network")
        expect(!session.systems.compressorRunning && session.systems.batteries.allSatisfy { $0.current < 0 },
               "until the breakers are closed the train must run on its batteries, with no compressor")

        // The breakers, the check that nothing of the load is shed, and the air. The check is of where the
        // DÉLESTAGE switch stands: found on 0 it takes its two seconds, and found on 1 it waits for the
        // driver to turn the switch back. (On a copy of the service: the one that is timed finds it on 0.)
        press(\.breakers)
        expect(session.preparation == .loadShedding, "DISJONCTEURS must close the line breakers, and the check of the load shedding come next")
        let found = session
        input.loadShedding = true
        run(6)
        expect(session.preparation == .loadShedding && session.systems.shedding,
               "with DÉLESTAGE on 1 the check-list must wait at the load shedding: \(String(describing: session.preparation))")
        input.loadShedding = false
        run(0.5) { $0.preparation == .charging }
        expect(session.preparation == .charging && !session.systems.shedding, "turning DÉLESTAGE back to 0 must pass the check")
        session = found
        run(Session.sheddingCheck - 0.5)
        expect(session.preparation == .loadShedding, "the check of the load shedding must take its \(Int(Session.sheddingCheck)) s with the switch found on 0")
        run(1) { $0.preparation == .charging }
        expect(session.preparation == .charging, "with DÉLESTAGE on 0 the check of the load shedding must pass by itself")
        run(2)
        expect(session.systems.compressorRunning && session.systems.converters.contains { $0.inputCurrent > 1 }, "with the breakers closed the converters and the compressors must start")
        input.notch = -5
        run(3)
        input.notch = 0
        expect(session.preparation == .charging, "the brake test may not be taken before the main pipe has its pressure")
        run(120) { $0.preparation == .brakeTest }
        expect(session.preparation == .brakeTest && session.systems.air.mainReservoir >= Session.workingPressure,
               "the main pipe must reach \(Session.workingPressure) bar: \(String(format: "%.1f", session.systems.air.mainReservoir)) bar")

        // The brake test, the vigilance test, the radio check. A train that is not in service stands on its
        // parking brake, so its cylinders are empty until the driver applies the brake, fill when they do,
        // and empty again when the brake is let off: the driver sees the brake come on and go off.
        expect(session.systems.cabCylinder < 0.1,
               "the brake cylinders of a train that is not in service must be empty until the driver applies the brake: \(String(format: "%.2f", session.systems.cabCylinder)) bar")
        // What the check-list says is what the test is waiting for. A brake let off before the cylinders
        // have filled has not been seen to come on; nor has one applied short of F5, or by the emergency
        // brake button; and a controller left in a power notch is not back at 0. Each leaves the test to
        // be taken, and none spoils it. (On a copy of the service: the one that is timed takes the test once.)
        let timed = session
        expect(session.brakeTestStage(notch: 0) == .apply && Game.brakeTestNote(.apply, cylinder: session.brakeCylinder) == "SERRER À F5 · CF 0,0 / 2,5 bar",
               "the check-list must begin by asking for the brake at F5, and say the pressure to reach: \(Game.brakeTestNote(.apply, cylinder: session.brakeCylinder))")
        input.notch = -5
        run(0.6)
        expect(session.brakeTestStage(notch: -5) == .hold, "while the cylinders fill at F5 the check-list must ask for the brake to be held")
        input.notch = 0
        run(3)
        expect(session.preparation == .brakeTest && session.brakeTestStage(notch: 0) == .apply,
               "a brake let off before the cylinders have filled must leave the brake test to be taken")
        input.notch = -4
        run(3)
        input.notch = 0
        input.emergency = true
        run(3)
        expect(session.systems.cabCylinder > Session.appliedPressure && session.brakeTestStage(notch: 0) == .apply,
               "neither F4 nor the emergency brake button may pass for the full service brake of the brake test")
        input.emergency = false
        run(3)
        input.notch = -5
        run(2)
        expect(session.brakeTestStage(notch: -5) == .release && Game.brakeTestNote(.release, cylinder: session.brakeCylinder) == "DESSERRER À 0 · CF 2,6 bar",
               "once the cylinders are seen to have filled the check-list must ask for the controller at 0: \(Game.brakeTestNote(.release, cylinder: session.brakeCylinder))")
        input.notch = 2
        run(3)
        expect(session.preparation == .brakeTest && session.brakeTestStage(notch: 2) == .release,
               "the brake test is not over while the controller is away from 0, in a power notch as in a brake notch")
        input.notch = 0
        run(0.3)
        expect(session.brakeTestStage(notch: 0) == .emptying || session.preparation == .vigilanceTest, "with the controller at 0 the check-list must say that the cylinders are emptying")
        run(4) { $0.preparation == .vigilanceTest }
        expect(session.preparation == .vigilanceTest, "a brake test that was first taken too briefly must still be passed by F5 held and let off")
        session = timed
        input.notch = -5
        run(3)
        expect(session.preparation == .brakeTest, "the brake test is not over until the brake is let off")
        expect(session.systems.cabCylinder >= Rame.serviceCylinder.empty - 0.15,
               "the full service brake must fill the brake cylinders: \(String(format: "%.2f", session.systems.cabCylinder)) bar")
        input.notch = 0
        run(4) { $0.preparation == .vigilanceTest }
        expect(session.preparation == .vigilanceTest, "applying the full service brake and letting it off must pass the brake test")
        expect(session.systems.cabCylinder < Session.releasedPressure,
               "letting the brake off must be seen to empty the brake cylinders: \(String(format: "%.2f", session.systems.cabCylinder)) bar")
        run(2)
        expect(session.systems.cabCylinder < 0.1, "the cylinders must stay empty until the train is in service: \(String(format: "%.2f", session.systems.cabCylinder)) bar")
        press(\.vigilance)
        expect(session.preparation == .radioCheck, "pressing VIGILANCE must pass the vigilance test")
        press(\.radioCall)
        run(30) { $0.preparation == .departure }
        expect(session.preparation == .departure, "the control centre's answer to a call must pass the radio check")

        // The doors: the train is in service, and the timetable starts from here.
        let begun = session.elapsed
        press(\.openRight)
        expect(session.preparation == nil && session.servingStation, "opening the doors to the platform must put the train in service")
        // In service, the train is held at the platform by its service brake, as in any other service.
        run(2)
        expect(abs(session.systems.cabCylinder - Rame.holdingCylinder) < 0.1,
               "a train in service must be held at its platform by its service brake: \(String(format: "%.2f", session.systems.cabCylinder)) bar in the cylinders")
        let steps = session.systems.journal.compactMap { event -> Session.Preparation? in
            if case let .prepared(step) = event.kind { return step } else { return nil }
        }
        expect(steps == Session.Preparation.allCases, "every step must be in the journal, in order: \(steps)")
        /// The run to the next station under PA, the driver doing their share as in any other service.
        func firstStop(_ session: inout Session, _ input: inout DriverInput) -> StopReport? {
            input.mode = .semiAutomatic
            var t = 0.0
            while t < 400 && session.score.stops.isEmpty {
                input.depart = false
                input.closeDoors = false
                input.openRight = false
                if session.doors.phase == .open && session.departureReady { input.closeDoors = true }
                if session.doors.isClosed && session.train.isStopped && !session.autopilot {
                    if session.arrived && !session.servingStation { input.openRight = true } else { input.depart = true }
                }
                session.step(dt: dt, input: input, line: line)
                t += dt
            }
            return session.score.stops.first
        }
        let stop = firstStop(&session, &input)
        // The same run by a train that began its service at the platform, doors open. (The two need not
        // agree to the second: the train ahead has had the time of the preparation to get away, where it may
        // hold an ordinary service back. A timetable that began when the train was woken would be out by
        // the whole of the preparation.)
        var ordinary = Session(line: line, direction: .forward, difficulty: .standard)
        var hands = DriverInput()
        let usual = firstStop(&ordinary, &hands)
        expect(stop != nil && usual != nil && abs(stop!.arrivalDelay - usual!.arrivalDelay) < 12 && session.score.penalties.isEmpty,
               "the run to the next station must be an ordinary one, on a timetable that starts when the train enters service: delay \(stop.map { String(format: "%+.0f", $0.arrivalDelay) } ?? "none") s, where a service begun at the platform has \(usual.map { String(format: "%+.0f", $0.arrivalDelay) } ?? "none") s; penalties \(session.score.penalties.map(\.reason))")
        print(failures == 0 ? String(format: "  preparation ok: in service %.0f s after the service switch, by its nine steps in order; the run that follows is on time", begun - 3 - 3 - 2 - 3 * dt)
              : "  preparation: \(failures) failed")
        return failures
    }

    /// Load shedding (DÉLESTAGE). With the switch on 1 the saloons must be down to their emergency lighting,
    /// their ventilation and the cab's air conditioning must stop, the train must take less from the line,
    /// the journal and the driver must be told, and a full train must grow warmer than one that keeps its
    /// fans; back on 0 everything must come back. Off the line it is the batteries that are spared: they
    /// must give what the full lighting takes less. A train that is asleep has nothing to shed.
    private nonisolated static func sheddingCheck(line: Line) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  LOAD SHEDDING FAILED: \(what)")
            }
        }
        let dt = 1.0 / 60.0
        var session = Session(line: line, direction: .forward, difficulty: .standard)
        var input = DriverInput()
        var said: [String] = []
        func run(_ seconds: Double) {
            var t = 0.0
            while t < seconds {
                session.step(dt: dt, input: input, line: line)
                for event in session.events { if case let .message(text, _) = event { said.append(text) } }
                session.events.removeAll()
                t += dt
            }
        }
        func sheds(_ on: Bool) -> Int { session.systems.journal.filter { $0.kind == .loadShedding(on: on) }.count }
        /// W at 72 V from the two converters, less what the batteries take: the lighting, the control
        /// electronics and the lamps.
        func lowVoltage() -> Double {
            zip(session.systems.converters, session.systems.batteries).reduce(0) { $0 + $1.0.dcLoad - $1.1.current * $1.1.voltage }
        }

        // In service, at the platform, its doors open and nearly every place taken.
        session.debugSetPassengers(450)
        run(8)
        let carried = (dc: lowVoltage(), line: session.systems.auxiliaryPower)
        expect(!session.systems.shedding && session.systems.saloons.allSatisfy { $0.ventilation > 0 } && sheds(true) == 0,
               "a train in service with DÉLESTAGE on 0 must carry its full load, every saloon ventilated")
        let before = session
        input.loadShedding = true
        run(8)
        let saved = Double(Rame.cars.count) * (TrainSystems.lightingLoad - TrainSystems.emergencyLighting)
        expect(session.systems.shedding && sheds(true) == 1
               && said.contains(String(localized: "Load shedding on: the saloons are on emergency lighting, with their ventilation and the cab's air conditioning stopped")),
               "DÉLESTAGE on 1 must shed the load, enter it in the journal and tell the driver: \(said)")
        let relieved = carried.line - session.systems.auxiliaryPower
        expect(session.systems.saloons.allSatisfy { $0.ventilation == 0 } && !session.systems.cabCooling,
               "with the load shed the ventilation of every saloon and the cab's air conditioning must be stopped")
        expect(abs(carried.dc - lowVoltage() - saved) < 60,
               "with the load shed the lighting must be down to its emergency third: \(String(format: "%.0f", carried.dc - lowVoltage())) W less at 72 V, for \(String(format: "%.0f", saved)) W")
        expect(session.systems.auxiliaryPower < carried.line - saved,
               "with the load shed the train must take less from the line: \(String(format: "%.1f", session.systems.auxiliaryPower / 1000)) kW, from \(String(format: "%.1f", carried.line / 1000)) kW")
        // Five minutes at the platform, full: without its fans the train grows warmer than with them.
        var kept = before
        for _ in 0..<Int(300 / dt) { kept.step(dt: dt, input: DriverInput(), line: line) }
        run(292)
        func warmth(_ s: Session) -> Double { s.systems.saloons.reduce(0) { $0 + $1.temperature } / Double(s.systems.saloons.count) }
        let warmer = warmth(session) - warmth(kept)
        expect(warmer > 0.3,
               "a full train without its ventilation must grow warmer than one that keeps it: \(String(format: "%.2f", warmth(session))) °C against \(String(format: "%.2f", warmth(kept))) °C after five minutes")
        input.loadShedding = false
        run(8)
        expect(!session.systems.shedding && sheds(false) == 1 && session.systems.saloons.allSatisfy { $0.ventilation > 0 } && abs(lowVoltage() - carried.dc) < 60
               && said.contains(String(localized: "Load shedding off: the train carries its full load again")),
               "DÉLESTAGE back on 0 must give the train its full load again, and say so in the journal: \(String(format: "%.0f", lowVoltage())) W at 72 V, from \(String(format: "%.0f", carried.dc)) W")

        // Off the line: a stabled train, asleep and then awake on its batteries.
        var stabled = Session(line: line, direction: .forward, difficulty: .standard, prepare: true)
        var hands = DriverInput()
        hands.serviceSwitch = false
        hands.loadShedding = true
        func wake(_ seconds: Double, until done: (Session) -> Bool = { _ in false }) {
            var t = 0.0
            while t < seconds && !done(stabled) {
                stabled.step(dt: dt, input: hands, line: line)
                t += dt
            }
        }
        wake(3)
        expect(!stabled.systems.shedding && stabled.systems.journal.allSatisfy { $0.kind != .loadShedding(on: true) }
               && stabled.systems.batteries.allSatisfy { abs($0.current + 3) < 0.01 },
               "a train that is asleep has nothing to shed, wherever its switch stands")
        hands.loadShedding = false
        hands.serviceSwitch = true
        wake(14) { $0.preparation == .breakers }
        wake(1)
        let lit = stabled.systems.batteries.map(\.current)
        hands.loadShedding = true
        wake(1)
        let spared = stabled.systems.batteries.map(\.current)
        let lamps = saved / Double(stabled.systems.batteries.count) / Rame.batteryVoltage
        expect(stabled.systems.shedding && zip(lit, spared).allSatisfy { abs($1 - $0 - lamps) < 0.1 }
               && spared.allSatisfy { abs($0 + TrainSystems.shedBatteryCurrent + 4.4) < 0.1 },
               "awake on its batteries, a train with its load shed must spare them what the full lighting takes: \(lit.map { String(format: "%.1f", $0) }) A, then \(spared.map { String(format: "%.1f", $0) }) A")
        // The cab's lamp is lighting too: lit, it takes a third of what it takes in full while the load is shed.
        hands.cabLight = true
        wake(1)
        let dimmed = stabled.systems.batteries.map(\.current)
        hands.loadShedding = false
        wake(1)
        let bright = stabled.systems.batteries.map(\.current)
        expect(zip(spared, dimmed).allSatisfy { abs($0 - $1 - 0.8 / 3) < 0.01 } && zip(lit, bright).allSatisfy { abs($0 - $1 - 0.8) < 0.01 },
               "the cab's lamp must take a third of its current with the load shed: \(String(format: "%.2f", spared[0] - dimmed[0])) A shed, \(String(format: "%.2f", lit[0] - bright[0])) A in full")
        print(failures == 0 ? String(format: "  load shedding ok: %.1f kW less at 72 V and %.1f kW less from the line in service, the saloons unventilated and %.1f °C warmer after five minutes full; %.0f A a battery off the line, where the full lighting takes %.0f A; the cab's lamp at a third",
                                     saved / 1000, relieved / 1000, warmer, -spared[0], -lit[0])
              : "  load shedding: \(failures) failed")
        return failures
    }

    /// The radio between the driver and the control centre. A call from the driver must be answered, and
    /// what is said must depend on where the train is; a coded report must have its written answer; a
    /// written instruction that wants acknowledging must stay unacknowledged until the driver does so; an
    /// emergency brake application must bring a call from the centre; and the radio must go on working
    /// when the signalling's own link is lost.
    private nonisolated static func radioCheck(line: Line) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  RADIO FAILED: \(what)")
            }
        }
        let dt = 1.0 / 60.0
        var session = Session(line: line, direction: .forward, difficulty: .standard)
        var input = DriverInput()
        func run(_ seconds: Double, until done: (Session) -> Bool = { _ in false }) {
            var t = 0.0
            while t < seconds && !done(session) {
                session.step(dt: dt, input: input, line: line)
                t += dt
            }
        }
        func press(_ key: WritableKeyPath<DriverInput, Bool>) {
            input[keyPath: key] = true
            session.step(dt: dt, input: input, line: line)
            input[keyPath: key] = false
        }
        func heard(_ text: String) -> Bool { session.link.messages.contains { !$0.fromDriver && $0.text.contains(text) } }
        run(8)

        // The driver calls: with nothing to report, it is a radio check.
        press(\.radioCall)
        expect(session.link.voice == .calling, "the call key must call the control centre")
        run(30) { $0.link.voice == .standby && !$0.link.messages.isEmpty }
        expect(heard(PCCLink.Word.radioGood.text) && session.link.messages.contains { $0.fromDriver && $0.spoken }, "a call with nothing to report must be answered as a radio check")

        // A coded report, and its written answer.
        input.report = .passengerIll
        session.step(dt: dt, input: input, line: line)
        input.report = nil
        run(8) { $0.link.unacknowledged > 0 }
        expect(session.link.unacknowledged == 1 && session.link.messages.contains { $0.fromDriver && !$0.spoken && $0.text == PCCLink.Report.passengerIll.text },
               "a report of a passenger taken ill must bring a written answer to acknowledge")
        run(2)
        expect(session.link.unacknowledged == 1, "a written instruction must wait for the driver's acknowledgement")
        press(\.radioAcknowledge)
        expect(session.link.unacknowledged == 0, "the acknowledge key must acknowledge it")

        // An emergency brake application on the move: the centre calls, and is told why.
        input.mode = .automatic
        run(200) { $0.train.speed > 8 }
        input.emergency = true
        run(4)
        expect(session.link.voice == .ringing, "an emergency brake application must bring a call from the control centre")
        press(\.radioCall)
        run(40) { $0.link.voice == .standby }
        expect(heard(PCCLink.Word.resumeWhenPossible.text) && session.link.messages.contains { $0.fromDriver && $0.text.contains("FREINAGE D'URGENCE") },
               "asked what has happened, the driver must report the emergency brake application")
        input.emergency = false
        run(6)

        // The signalling's link lost: the radio still works, and the centre uses it.
        session.debugFault(.cell, for: 30)
        run(12) { $0.link.voice == .ringing }
        expect(session.link.voice == .ringing && session.link.state == .lost, "when the signalling link is lost the control centre must call by radio")
        press(\.radioCall)
        run(30) { $0.link.voice == .standby }
        expect(heard(PCCLink.Word.linkLostDriveOnSignals.text), "the centre must tell the driver to carry on by hand on the signals")
        run(40) { $0.link.unacknowledged > 0 }
        expect(heard(PCCLink.Word.linkBackNormalRunning.text) && session.link.unacknowledged == 1, "when the link is back the centre must say so in writing, to be acknowledged")
        print(failures == 0 ? "  radio ok: calls both ways, coded reports answered, instructions acknowledged, and the radio works without the signalling link"
              : "  radio: \(failures) failed")
        return failures
    }

    /// The desk of a train being put into service, and its radio. Stabled, its displays and lamps must be
    /// dark; woken, the displays must start; the check-list must follow the steps as the desk is worked; and
    /// at the end the train must be in service with its displays as usual. Then the radio buttons: a call
    /// lights APPEL, and a written instruction flashes ACQUIT until it is acknowledged.
    private static func deskCheck(game: Game) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  DESK FAILED: \(what)")
            }
        }
        guard let cab = game.cab else {
            print("  DESK FAILED: no cab")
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
            game.demonstratesPreparation = false
            game.endRun()
            cab.mode = DrivingMode.manual.rawValue
        }
        game.startRun(direction: .forward, difficulty: .standard, seed: 1, prepare: true)
        run(1)
        expect(!cab.inService && cab.display.boot == 0 && cab.dash.boot == 0 && cab.lampLevels.allSatisfy { $0 == 0 },
               "the desk of a stabled train must be dark: switch \(cab.inService ? 1 : 0), displays \(String(describing: cab.display.boot)), lamps \(cab.lampLevels)")
        press(.closeBreakers)
        press(.openDoorsRight)
        expect(game.session.preparation == .asleep && game.session.doors.isClosed, "nothing on the desk but the service switch may wake the train")
        press(.serviceSwitch)
        run(1)
        expect(cab.inService && game.session.preparation == .starting && (cab.display.boot ?? 0) > 0 && cab.lampLevels.allSatisfy { $0 == 1 },
               "the service switch must start the displays and test the lamps")
        run(12) { game.session.preparation == .breakers }
        expect(cab.display.boot == nil && cab.display.preparation == Session.Preparation.breakers.rawValue
               && cab.lampLevels[CabLamp.lineVoltage.rawValue] == 0, "once started the technical display must show the check-list, and the HT lamp stay out until the breakers are closed")
        press(.serviceSwitch)
        run(0.5)
        // Awake, the switch may still be turned back, and puts the train to sleep again only while it starts.
        if !cab.inService { press(.serviceSwitch) }
        // DÉLESTAGE, by its key: on 1 the load is shed and the check-list waits at its step, saying what
        // to do; back on 0 the check-list moves on.
        expect(!cab.loadShedding, "the train must be found with DÉLESTAGE on 0")
        press(.toggleLoadShedding)
        expect(cab.loadShedding && game.session.systems.shedding, "the key of DÉLESTAGE must turn it to 1 and shed the load")
        expect(cab.lampLevels[CabLamp.shedding.rawValue] == 1 && cab.shed, "awake on its batteries with its load shed, the train must light its DÉLESTAGE lamp")
        press(.closeBreakers)
        run(Session.sheddingCheck + 2)
        expect(game.session.preparation == .loadShedding && cab.display.preparationNote == "SUR 1 · REMETTRE SUR 0",
               "with DÉLESTAGE on 1 the check-list must wait and say to turn it back: \(String(describing: game.session.preparation)), \(cab.display.preparationNote)")
        press(.toggleLoadShedding)
        run(1) { game.session.preparation != .loadShedding }
        expect(!cab.loadShedding && game.session.preparation == .charging, "DÉLESTAGE back on 0 must pass the check: \(String(describing: game.session.preparation))")
        game.demonstratesPreparation = true
        run(150) { game.session.preparation == nil }
        expect(game.session.preparation == nil && game.session.servingStation && cab.display.preparation == nil && cab.lampLevels[CabLamp.lineVoltage.rawValue] == 1,
               "worked through its steps from the desk, the train must be in service: step \(String(describing: game.session.preparation))")
        press(.serviceSwitch)
        expect(cab.inService, "the service switch of a train in service must stay on 1")
        // By the pointer too: a click on the knob, and the scroll wheel over it.
        let aspect: Float = 16.0 / 9.0
        if let at = game.viewPosition(of: .serviceSwitch, aspect: aspect) {
            game.pointerDown(ndc: at, aspect: aspect)
            game.pointerUp()
            run(0.1)
            expect(cab.hovered == .serviceSwitch && cab.inService, "a click on the service switch of a train in service must leave it on 1 (the pointer is on \(String(describing: cab.hovered)))")
            game.scroll(deltaY: -1)
            run(0.1)
            expect(cab.inService && game.session.preparation == nil, "scrolling over the service switch of a train in service must leave it on 1")
            game.pointerMoved(ndc: nil, aspect: aspect)
        } else {
            expect(false, "the service switch must be somewhere in front of the driver")
        }
        // DÉLESTAGE in service, by a click on its knob: the load is shed, and taken up again by another.
        // It shows in the cab: the DÉLESTAGE lamp is lit, and the cab's own lighting, here with its lamp on
        // and its desk lighting on bright, is down to its emergency level; back on 0 it is all as it was.
        let lighting = (lamp: cab.cabLight, desk: cab.panelLight)
        defer { (cab.cabLight, cab.panelLight) = lighting }
        cab.cabLight = true
        cab.panelLight = 2
        run(0.1)
        let full = (lamp: cab.lampColor, screens: cab.screenLevel)
        expect(cab.lampLevels[CabLamp.shedding.rawValue] == 0 && !cab.shed && cab.deskLighting == 2 && cab.ceilingLampLevel == 1,
               "with DÉLESTAGE on 0 its lamp must be out and the cab's lighting in full")
        if let at = game.viewPosition(of: .loadShedding, aspect: aspect) {
            game.pointerDown(ndc: at, aspect: aspect)
            game.pointerUp()
            run(0.3)
            expect(cab.hovered == .loadShedding && cab.loadShedding && game.session.systems.shedding,
                   "a click on DÉLESTAGE must turn it to 1 and shed the load (the pointer is on \(String(describing: cab.hovered)))")
            expect(cab.lampLevels[CabLamp.shedding.rawValue] == 1 && cab.shed, "with the load shed the DÉLESTAGE lamp must be lit")
            expect(cab.ceilingLampLevel == Cab.emergencyLighting && cab.deskLighting == 1 && cab.screenLevel < full.screens
                   && simd_length(cab.lampColor) < simd_length(full.lamp) * 0.5,
                   "with the load shed the cab's lamp must be at its emergency third, its desk lighting no brighter than dim and its displays at their lowest: lamp \(cab.ceilingLampLevel), desk \(cab.deskLighting), displays \(cab.screenLevel) from \(full.screens)")
            game.pointerDown(ndc: at, aspect: aspect)
            game.pointerUp()
            run(0.3)
            expect(!cab.loadShedding && !game.session.systems.shedding, "a second click on DÉLESTAGE must turn it back to 0")
            expect(cab.lampLevels[CabLamp.shedding.rawValue] == 0 && !cab.shed && cab.lampColor == full.lamp && cab.screenLevel == full.screens,
                   "with DÉLESTAGE back on 0 its lamp must go out and the cab's lighting come back in full")
            game.pointerMoved(ndc: nil, aspect: aspect)
        } else {
            expect(false, "DÉLESTAGE must be somewhere in front of the driver")
        }

        // The radio buttons.
        run(30) { game.session.link.voice == .standby }
        press(.radioCall)
        run(0.5)
        expect(game.session.link.voice != .standby && (cab.buttonLevels[.radioCall] ?? 0) > 0.5, "APPEL must call the control centre and light")
        run(30) { game.session.link.voice == .standby }
        game.send(.passengerIll)
        run(8) { game.session.link.unacknowledged > 0 }
        var flashed = false
        run(1.5) {
            if (cab.buttonLevels[.radioAcknowledge] ?? 0) > 0.5 { flashed = true }
            return false
        }
        expect(game.session.link.unacknowledged == 1 && flashed, "a written instruction must flash ACQUIT")
        press(.radioAcknowledge)
        run(0.2)
        expect(game.session.link.unacknowledged == 0, "ACQUIT must acknowledge it")
        print(failures == 0 ? "  desk ok: dark when stabled, started by the service switch, in service by its check-list; DÉLESTAGE sheds the load, lights its lamp, dims the cab and holds the check-list; APPEL and ACQUIT answer" : "  desk: \(failures) failed")
        return failures
    }

    /// Follows a train into the next station under CA and through its stop, watching the people of its
    /// platform. Before it comes there must be as many of them as the service counts waiting. While it runs
    /// in they must be seen walking to where its doors will stop, not all at once but for most of the time
    /// it takes, and none may stand on the tactile strip or on top of another. By the time it leaves, the
    /// platform must hold whom the service still counts there, and those who got out must be on their way.
    private static func crowdCheck(game: Game) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  CROWD FAILED: \(what)")
            }
        }
        guard let cab = game.cab, let crowd = game.crowd else {
            print("  CROWD FAILED: no cab, or no crowd")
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
        defer {
            game.endRun()
            cab.mode = DrivingMode.manual.rawValue
        }
        game.startRun(direction: .forward, difficulty: .standard, seed: 1)
        cab.mode = DrivingMode.automatic.rawValue
        let entry = game.line.platform(game.line.stations[1], .forward).lowerBound
        var counted: (people: Int, service: Int)?
        var approach = 0.0, walking = 0.0, most = 0, nearest = Float.infinity, overEdge = 0
        run(300) {
            let session = game.session
            let nose = session.train.position - entry
            let arrived = session.stationIndex == 1 && session.servingStation
            for side in [1, -1] { overEdge += crowd.census(station: 1, side: side)?.overEdge ?? 0 }
            if let census = crowd.census(station: 1, side: 1) {
                if counted == nil, nose > -260, session.stationIndex == 1 { counted = (census.waiting, session.waiting[1]) }
                if nose > -170, !arrived {
                    approach += dt
                    if census.walking > 0 { walking += dt }
                    most = max(most, census.walking)
                    nearest = min(nearest, census.nearestEdge)
                }
            }
            return arrived
        }
        expect(counted != nil, "the platform of the next station must be peopled before the train reaches it")
        if let counted {
            // (Where the next station is close and the train ahead has only just left it, that may be nobody.)
            expect(abs(counted.people - counted.service) <= 3 && (counted.people > 0 || counted.service == 0),
                   "the platform must hold those the service counts waiting there: \(counted.people) people for \(counted.service) counted")
        }
        expect(walking > approach * 0.6 && most >= 3,
               "people must be seen walking to the doors while the train runs in: someone walked for \(String(format: "%.0f", walking)) s of \(String(format: "%.0f", approach)), \(most) at once at most")
        // The strip ends 0.82 m from the edge, and a person stands on more than a point.
        expect(nearest > 0.88, "nobody may stand on the tactile strip while a train runs in: someone stood \(String(format: "%.2f", nearest)) m from the edge")

        // The stop: those getting out make for the way out and are not held up; those left when the train
        // goes are those the service counts.
        var held = 0.0, out = 0, apart = Float.infinity
        run(180) {
            let session = game.session
            for side in [1, -1] { overEdge += crowd.census(station: 1, side: side)?.overEdge ?? 0 }
            if let census = crowd.census(station: 1, side: 1) {
                out = max(out, census.leaving)
                if census.held > 0 { held += dt }
                if session.doors.isClosed { apart = min(apart, census.closest) }
            }
            return session.stationIndex == 2 && session.train.position - entry > 100
        }
        expect(game.session.stationIndex == 2, "the train must have left the station under CA")
        if let census = crowd.census(station: 1, side: 1) {
            expect(abs(census.waiting - game.session.waiting[1]) <= 2,
                   "after the stop the platform must hold those the service still counts there: \(census.waiting) people for \(game.session.waiting[1]) counted")
        }
        expect(out > 0, "someone must be seen getting out and making for the way out")
        expect(held < 4, "those making for the way out must not be held up: someone stood still for \(String(format: "%.1f", held)) s")
        expect(apart > 0.3, "nobody may stand on top of another: two people stood \(String(format: "%.2f", apart)) m apart")
        expect(overEdge == 0, "nobody may be beyond the edge of a platform unless a train stands there with its doors open: seen \(overEdge) times")
        if failures == 0 {
            print(String(format: "  crowd ok: %d waiting, walking for %.0f s of the %.0f s the train takes to run in (%d at once), none nearer the edge than %.2f m, %d seen leaving",
                         counted?.people ?? 0, walking, approach, most, nearest, out))
        } else {
            print("  crowd: \(failures) failed")
        }
        return failures
    }

    /// The people inside another train, through one stop: they must sit and stand inside the car, some of
    /// them must get out when the doors open, each by a doorway of the platform side and by no other way,
    /// nobody may get out once the doors are shut, and whoever steps in must find a place inside.
    private static func ridersCheck() -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  RIDERS FAILED: \(what)")
            }
        }
        let riders = Riders()
        riders.reset(seed: 5)
        let key = Riders.Key(oncoming: true, id: 1)
        let dt: Float = 1.0 / 60.0
        var strays = 0, out = 0, astray = 0, late = 0
        func run(_ seconds: Float, doors: Float, berthed: Bool, shut: Bool = false) {
            var t: Float = 0
            while t < seconds {
                let train = Riders.Train(key: key, direction: .forward, head: 400, doors: doors, berthed: berthed)
                for arrival in riders.update(dt: dt, trains: [train]) {
                    out += 1
                    if shut { late += 1 }
                    // Out by a doorway: within a leaf's width of the middle of one.
                    let behindFront = arrival.behindNose.truncatingRemainder(dividingBy: Float(TrainSpec.carLength))
                    if !RollingStock.doorCentres.contains(where: { abs($0 - behindFront) < RollingStock.leafWidth }) { astray += 1 }
                }
                strays += riders.census(key).strays
                t += dt
            }
        }
        run(2, doors: 0, berthed: false)
        let aboard = riders.census(key)
        expect(aboard.riders > 20 && aboard.sitting > aboard.riders / 2, "a train must have people in it, most of them sitting: \(aboard.riders) aboard, \(aboard.sitting) sitting")
        expect(out == 0, "nobody may get out of a train that is running: \(out) did")
        run(22, doors: 1, berthed: true)
        let got = out
        expect(got >= 3 && got < aboard.riders, "some of those aboard must get out at a stop, and not all: \(got) of \(aboard.riders) did")
        for _ in 0..<4 {
            var random = SeededRandom(9)
            riders.admit(Looks.drawn(&random), to: key, behindNose: 22.3)
        }
        run(1, doors: 1, berthed: true)
        run(12, doors: 0, berthed: true, shut: true)
        run(6, doors: 0, berthed: false, shut: true)
        let after = riders.census(key)
        expect(late == 0, "nobody may get out once the doors are shut: \(late) did")
        expect(astray == 0, "everyone who gets out must do so by a doorway: \(astray) did not")
        expect(strays == 0, "nobody may be beyond a side wall of a car except in a doorway of the platform side: seen \(strays) times")
        expect(after.riders == aboard.riders - out + 4, "those aboard must be those who were, less those who got out, and those who got in: \(after.riders) for \(aboard.riders) − \(out) + 4")
        print(failures == 0 ? "  riders ok: \(aboard.riders) aboard, \(aboard.sitting) sitting; \(got) got out at the stop, each by a doorway of the platform side; 4 got in"
              : "  riders: \(failures) failed")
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
                // Under CBTC the cab shows how far the movement authority reaches, and a careful driver stops
                // well short of the end of it. On the signals, a red one on the way is stopped at 10 m short.
                // The starting signal just past the marker does not move the station stop: the marker comes first.
                if session.underControl, let room = session.authorityRoom {
                    stopAt = min(stopAt, u + room - 12)
                } else if let next = session.signalling.next(after: u), next.aspect == .red, next.spec.position < stopAt {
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
