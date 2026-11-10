//
//  LineCatalog.swift
//  Cabine
//
//  The lines the game can run: the invented Ligne 21 it began with, and real lines of the Paris Métro, read
//  from the data files that Tools/import_lines.py writes from OpenStreetMap (Cabine/Lines/ligne-<n>.json).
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
    struct Source: Decodable, Sendable {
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
                if data.format == 1, data.stations.count >= 2, data.heading.count >= 2, !data.rail.isEmpty { files[id] = data }
            } catch {
                FileHandle.standardError.write(Data("ligne-\(id).json could not be read: \(error)\n".utf8))
            }
        }
        return files
    }()

    /// Every line that can be run, the invented one first.
    static let summaries: [LineSummary] = [Line.ligne21().summary] + real.compactMap { files[$0].map(summary(of:)) }

    static func summary(_ id: String) -> LineSummary? {
        summaries.first { $0.id == id }
    }

    /// Builds a line; an unknown one gives Ligne 21.
    static func line(_ id: String) -> Line {
        files[id].map(Line.real) ?? Line.ligne21()
    }

    private static func summary(of data: RealLineData) -> LineSummary {
        LineSummary(id: data.id, designation: data.id,
                    colour: UInt32(data.colour, radix: 16) ?? 0x808080, textColour: UInt32(data.textColour, radix: 16) ?? 0xFFFFFF,
                    firstTerminus: data.stations[0].name, lastTerminus: data.stations[data.stations.count - 1].name,
                    stationCount: data.stations.count, length: data.length, isReal: true, service: data.service,
                    openAir: data.openAir.reduce(0) { $0 + $1.to - $1.from })
    }
}
