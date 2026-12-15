//
//  LineCatalog.swift
//  Cabine
//
//  The lines the game can run: the invented Ligne 21 it began with, and real lines of the Paris Métro, read
//  from the data files that Tools/import_lines.py writes from OpenStreetMap (Cabine/Lines/ligne-<n>.json).
//
//  In PCC mode the line is the control centre's: it keeps the lines and hands the game the one it is running
//  (Sim/PCCWire.swift), as the very data of those files. A line handed over stands in for the game's own of
//  the same id for as long as it is held, and is kept on disk so that it need not be asked for twice.
//

import Foundation

/// A real line as the importer describes it. Distances are metres from the first station's stopping point.
struct RealLineData: Decodable, Sendable {
    struct Stop: Decodable, Sendable {
        let name: String
        let at: Double
    }

    /// A stretch that is not in tunnel: on a "viaduct" or on the "surface".
    struct OpenStretch: Decodable, Sendable {
        let from: Double
        let to: Double
        let kind: String
    }

    /// A speed limit recorded in OpenStreetMap.
    struct Limit: Decodable, Sendable {
        let from: Double
        let to: Double
        let kmh: Int
    }

    /// Where the data came from: the drawing of the track, the stations and tags, the ground levels, and
    /// the date of the OpenStreetMap extract.
    struct Source: Decodable, Sendable, Equatable {
        let track: String
        let stations: String
        let ground: String
        let date: String
    }

    let format: Int
    let id: String
    let name: String
    let colour: String
    let textColour: String
    /// Years the MP 89 CC has worked the line ("1997-2012", "2023-"); empty if it never has.
    let service: String
    let source: Source
    let length: Double
    let stations: [Stop]
    /// Metres between `heading` samples, and the heading itself in degrees clockwise from north.
    let headingStep: Double
    let heading: [Double]
    /// Metres between level samples; the ground level, and an estimate of the rail level, in metres above the sea.
    let levelStep: Double
    let ground: [Double]
    let rail: [Double]
    let openAir: [OpenStretch]
    let speedLimits: [Limit]

    /// True when a line can be made of it.
    var isUsable: Bool {
        format == 1 && stations.count >= 2 && heading.count >= 2 && !rail.isEmpty && length > 0 && headingStep > 0 && levelStep > 0
    }

    /// Heading in radians at `r` metres from the first stop, constant beyond either end.
    func heading(at r: Double) -> Double {
        RealLineData.sample(heading, step: headingStep, at: r) * .pi / 180
    }

    /// Estimated rail level at `r` metres from the first stop.
    func railLevel(at r: Double) -> Double {
        RealLineData.sample(rail, step: levelStep, at: r)
    }

    private static func sample(_ values: [Double], step: Double, at r: Double) -> Double {
        guard let last = values.last, step > 0 else { return 0 }
        let f = max(r, 0) / step
        let i = Int(f)
        guard i + 1 < values.count else { return last }
        return values[i] + (values[i + 1] - values[i]) * (f - Double(i))
    }
}

/// What the game says about a line before building it.
struct LineSummary: Identifiable, Sendable, Equatable {
    let id: String
    /// The figure on the line's roundel.
    let designation: String
    /// The roundel's colour, and the colour of the figure on it.
    let colour: UInt32
    let textColour: UInt32
    let firstTerminus: String
    let lastTerminus: String
    let stationCount: Int
    /// Metres between the stopping points of the two termini.
    let length: Double
    /// False for the invented Ligne 21.
    let isReal: Bool
    /// Years the MP 89 CC has worked the line ("1997-2012", "2023-"); empty if it never has.
    let service: String
    /// Metres of the real line in the open air, which the game draws in tunnel like the rest.
    let openAir: Double
    /// Where a real line's data came from, as its data file says (`RealLineData.Source`); nil for Ligne 21.
    var source: RealLineData.Source? = nil
}

extension LineSummary {
    /// A sentence or two about the line for the start panel: what it is, whether the MP 89 CC really worked
    /// it, and what the game does not yet show of it.
    var blurb: String {
        func kilometres(_ metres: Double) -> String { (metres / 1000).formatted(.number.precision(.fractionLength(1))) }
        guard isReal else {
            return String(localized: "An invented line: \(kilometres(length)) km and \(stationCount) stations.")
        }
        var parts = [String(localized: "A real line of the Paris Métro: \(kilometres(length)) km and \(stationCount) stations.")]
        let years = service.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        if years.count == 2, !years[0].isEmpty {
            parts.append(years[1].isEmpty ? String(localized: "The MP 89 CC has worked it since \(years[0]).")
                                          : String(localized: "The MP 89 CC worked it from \(years[0]) to \(years[1])."))
        } else {
            parts.append(String(localized: "The MP 89 CC has never worked it."))
        }
        if openAir >= 100 {
            parts.append(String(localized: "Its \(kilometres(openAir)) km in the open air are drawn in tunnel for now."))
        }
        return parts.joined(separator: " ")
    }

    /// The credit the line's data asks for, for the start panel: whose it is, under which licence, and the
    /// date of the extract. The ODbL wants "© OpenStreetMap contributors" wherever its data is used, and the
    /// Licence Ouverte the source and its date. Nil for Ligne 21, whose data is the game's own.
    var credit: String? {
        guard let source else { return nil }
        let credits = Self.credits(of: [source.stations, source.track, source.ground])
        guard !credits.isEmpty else { return nil }
        let list = credits.joined(separator: " · ")
        return source.date.isEmpty ? String(localized: "Data: \(list).")
                                   : String(localized: "Data: \(list), as of \(source.date).")
    }

    /// Each source named once, as its publisher asks to be credited; one the game does not know (a line a
    /// control centre made from other data) as its data file names it.
    static func credits(of sources: [String]) -> [String] {
        var credits: [String] = []
        for source in sources where !source.isEmpty {
            let credit = if source.contains("OpenStreetMap") {
                "© OpenStreetMap contributors (ODbL)"
            } else if source.contains("Île-de-France Mobilités") {
                "Île-de-France Mobilités (Licence Ouverte 2.0)"
            } else if source.contains("IGN") {
                "IGN (Licence Ouverte 2.0)"
            } else {
                source
            }
            if !credits.contains(credit) { credits.append(credit) }
        }
        return credits
    }
}

enum LineCatalog {
    /// The invented line, which needs no data file and is always there.
    static let fictional = "21"
    /// Real lines, in the order they are offered.
    static let real = ["1", "4", "6", "11", "14"]

    private static let files: [String: RealLineData] = {
        var files: [String: RealLineData] = [:]
        for id in real {
            guard let url = Bundle.main.url(forResource: "ligne-\(id)", withExtension: "json") else { continue }
            do {
                let data = try JSONDecoder().decode(RealLineData.self, from: Data(contentsOf: url))
                if data.isUsable { files[id] = data }
            } catch {
                FileHandle.standardError.write(Data("ligne-\(id).json could not be read: \(error)\n".utf8))
            }
        }
        return files
    }()

    /// Every line the game has of its own, the invented one first.
    static let summaries: [LineSummary] = [Line.ligne21().summary] + real.compactMap { files[$0].map(summary(of:)) }

    /// Every line that can be run at this moment: the game's own, and those a control centre has handed it,
    /// each in the place of the game's own of the same id.
    static var offered: [LineSummary] {
        let adopted = held.all
        return summaries.map { own in adopted[own.id].map(summary(of:)) ?? own }
            + adopted.keys.sorted().filter { id in !summaries.contains { $0.id == id } }.compactMap { adopted[$0].map(summary(of:)) }
    }

    static func summary(_ id: String) -> LineSummary? {
        held.all[id].map(summary(of:)) ?? summaries.first { $0.id == id }
    }

    /// Builds a line; an unknown one gives Ligne 21.
    static func line(_ id: String) -> Line {
        (held.all[id] ?? files[id]).map(Line.real) ?? Line.ligne21()
    }

    /// The data file of one of the game's own real lines, as it is in the app: what a control centre keeps
    /// and hands on. Nil for the invented line, which has none.
    static func sourceFile(of id: String) -> Data? {
        guard real.contains(id), let url = Bundle.main.url(forResource: "ligne-\(id)", withExtension: "json") else { return nil }
        return try? Data(contentsOf: url)
    }

    // MARK: Lines from a control centre

    /// Why a line that a control centre handed over cannot be run.
    enum Refusal: Error, Equatable {
        /// The package has no source, and the game has no line of its own under that id.
        case notBuiltIn(String)
        /// The source cannot be made a line of: too few stations, no track.
        case unusable
        /// The line as this game builds it is not the one the control centre runs: another version of the
        /// game made the package. With the revision this game gives it.
        case otherRevision(String)
    }

    /// The directory lines handed over are kept in from one launch to the next, if they are to be kept.
    static var cache: URL? {
        get { held.cache }
        set { held.cache = newValue }
    }

    /// The revision of a line as the game now builds it: what a control centre is told it holds.
    static func revision(of id: String) -> String? {
        guard summary(id) != nil else { return nil }
        if let known = held.revision(id) { return known }
        let revision = line(id).described().rev
        held.note(revision: revision, of: id)
        return revision
    }

    /// True when the game holds this very line: as one of its own, as one handed over before, or kept on
    /// disk from another time. A line found on disk is taken up, and one of the game's own that a different
    /// line had stood in for is the game's own again.
    static func holds(_ wanted: PCCWire.LineReference) -> Bool {
        if revision(of: wanted.id) == wanted.rev { return true }
        // The game's own, behind one a control centre handed over.
        if held.all[wanted.id] != nil, own(wanted.id)?.described().rev == wanted.rev {
            held.forget(wanted.id)
            return true
        }
        // Kept from another time.
        if let file = held.cache?.appendingPathComponent(fileName(wanted)), let raw = try? Data(contentsOf: file),
           let kept = (try? JSONDecoder().decode(PCCWire.LinePush.self, from: raw))?.package
            ?? (try? JSONDecoder().decode(PCCWire.LinePackage.self, from: raw)),
           kept.description.id == wanted.id, kept.description.rev == wanted.rev, (try? adopt(kept)) != nil {
            return true
        }
        return false
    }

    /// Takes up a line that a control centre has handed over: from then on it is the line of that id. The
    /// line is built first, and refused if what this game makes of it is not what the control centre runs.
    /// - Parameter raw: the message it came in, which is kept on disk if lines are kept.
    static func adopt(_ package: PCCWire.LinePackage, raw: Data? = nil) throws {
        let wanted = package.description
        guard let source = package.source else {
            // A line the game has built in.
            guard let mine = own(wanted.id) else { throw Refusal.notBuiltIn(wanted.id) }
            let revision = mine.described().rev
            guard revision == wanted.rev else { throw Refusal.otherRevision(revision) }
            held.forget(wanted.id)
            return
        }
        guard source.isUsable, source.id == wanted.id else { throw Refusal.unusable }
        let revision = Line.real(source).described().rev
        guard revision == wanted.rev else { throw Refusal.otherRevision(revision) }
        held.adopt(source, revision: revision)
        if let raw, let directory = held.cache {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? raw.write(to: directory.appendingPathComponent(fileName(wanted.reference)), options: .atomic)
        }
    }

    /// Gives back the game's own lines in place of every line a control centre handed over.
    static func release() {
        held.forgetAll()
    }

    /// The game's own line of that id, whatever stands in for it at this moment.
    private static func own(_ id: String) -> Line? {
        id == fictional ? Line.ligne21() : files[id].map(Line.real)
    }

    private static func fileName(_ line: PCCWire.LineReference) -> String {
        let safe = (line.id + "-" + line.rev).map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return "ligne-" + String(safe) + ".json"
    }

    private static let held = Held()

    /// The lines handed over, and the revision of each line as now built. Lines are loaded from the main
    /// actor and described from tools that run off it, so what changes is kept behind a lock.
    private final class Held: @unchecked Sendable {
        private let lock = NSLock()
        private var adopted: [String: RealLineData] = [:]
        private var revisions: [String: String] = [:]
        private var directory: URL?

        var all: [String: RealLineData] { lock.withLock { adopted } }

        var cache: URL? {
            get { lock.withLock { directory } }
            set { lock.withLock { directory = newValue } }
        }

        func revision(_ id: String) -> String? { lock.withLock { revisions[id] } }

        func note(revision: String, of id: String) { lock.withLock { revisions[id] = revision } }

        func adopt(_ data: RealLineData, revision: String) {
            lock.withLock {
                adopted[data.id] = data
                revisions[data.id] = revision
            }
        }

        func forget(_ id: String) {
            lock.withLock {
                adopted[id] = nil
                revisions[id] = nil
            }
        }

        func forgetAll() {
            lock.withLock {
                for id in adopted.keys { revisions[id] = nil }
                adopted.removeAll()
            }
        }
    }

    private static func summary(of data: RealLineData) -> LineSummary {
        LineSummary(id: data.id, designation: data.id,
                    colour: UInt32(data.colour, radix: 16) ?? 0x808080, textColour: UInt32(data.textColour, radix: 16) ?? 0xFFFFFF,
                    firstTerminus: data.stations[0].name, lastTerminus: data.stations[data.stations.count - 1].name,
                    stationCount: data.stations.count, length: data.length, isReal: true, service: data.service,
                    openAir: data.openAir.reduce(0) { $0 + $1.to - $1.from }, source: data.source)
    }
}
