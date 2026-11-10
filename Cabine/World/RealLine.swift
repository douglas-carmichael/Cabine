//
//  RealLine.swift
//  Cabine
//
//  Turns a real line's data into a line the game can build and run. The stations are where they really are
//  along the track and the curves between them are the real ones; what the game cannot yet do is bent to
//  fit, and listed here:
//
//    - every station is drawn straight and level, with its two throats, so a curve or a gradient that really
//      runs through a platform is moved just outside it;
//    - the levels are an estimate made from the ground above (nobody publishes the real ones), kept to the
//      steepest gradient of the network, so a line climbing a hill runs deeper under it, as the real one does;
//    - stretches in the open air are in tunnel like the rest.
//

import Foundation

extension Line {
    /// The steepest gradient the levels are fitted to.
    static let steepestGradient = 0.04
    /// The tightest curve of the network (Bastille, on ligne 1).
    static let tightestRadius = 40.0
    /// Sideways acceleration (m/s²) at the speed limit of a curve on real, canted track: what the limits that
    /// OpenStreetMap records on lignes 1 and 11 work out at against the radii of their curves.
    static let cantedComfort = 1.7

    static func real(_ data: RealLineData) -> Line {
        let half = Station.boxLength / 2 + Station.throat       // the straight, level part of a station, either side of its centre
        let lead = tail + half                                   // from the end of the line to the first station's centre
        let step = data.headingStep

        // Stations, at their real distances from the first.
        let centres = data.stations.map { lead + $0.at }
        let length = centres[centres.count - 1] + lead
        let count = Int((length / step).rounded(.up))
        func piece(at s: Double) -> Int { min(max(Int(s / step), 0), count - 1) }

        // Curvature of each piece, from the real heading.
        var curvature = (0..<count).map { j -> Double in
            let s = Double(j) * step
            return (data.heading(at: s + step - lead) - data.heading(at: s - lead)) / step
        }
        // Straighten each station, and give the turning taken out of it to the track on either side.
        for (i, centre) in centres.enumerated() {
            let zone = piece(at: centre - half + step / 2)...piece(at: centre + half - step / 2)
            let middle = piece(at: centre)
            var before = 0.0, after = 0.0
            for j in zone {
                if j < middle { before += curvature[j] * step } else { after += curvature[j] * step }
                curvature[j] = 0
            }
            // Turns one way and then the other inside a station are a step sideways in the drawing: only what
            // is left of them after they cancel is real.
            if before * after < 0 {
                let cancelled = min(abs(before), abs(after))
                before -= before < 0 ? -cancelled : cancelled
                after -= after < 0 ? -cancelled : cancelled
            }
            if i > 0 {
                let free = (centre - half) - (centres[i - 1] + half)
                let spread = max(step, min(free / 2, half))
                let pieces = min(piece(at: centre - half - spread + step / 2), zone.lowerBound - 1)..<zone.lowerBound
                for j in pieces { curvature[j] += before / (Double(pieces.count) * step) }
            }
            if i + 1 < centres.count {
                let free = (centres[i + 1] - half) - (centre + half)
                let spread = max(step, min(free / 2, half))
                let pieces = (zone.upperBound + 1)..<max(piece(at: centre + half + spread - step / 2) + 1, zone.upperBound + 2)
                for j in pieces { curvature[j] += after / (Double(pieces.count) * step) }
            }
        }
        // No curve is tighter than the tightest on the network: spread a sharper one along the track.
        let sharpest = 1 / tightestRadius
        for _ in 0..<200 {
            guard let worst = curvature.indices.max(by: { abs(curvature[$0]) < abs(curvature[$1]) }), abs(curvature[worst]) > sharpest * 1.0001 else { break }
            var lo = worst, hi = worst
            var turning = curvature[worst]
            while abs(turning) / Double(hi - lo + 1) > sharpest && (lo > 0 || hi < count - 1) {
                if lo > 0 { lo -= 1; turning += curvature[lo] }
                if hi < count - 1 { hi += 1; turning += curvature[hi] }
            }
            for j in lo...hi { curvature[j] = turning / Double(hi - lo + 1) }
        }

        // Levels. Each station is level, no higher than the estimate anywhere along it, and within reach of
        // its neighbours at the steepest gradient.
        let steepest = steepestGradient
        var levels = centres.map { centre -> Double in
            (Array(stride(from: centre - half, to: centre + half, by: step)) + [centre + half]).map { data.railLevel(at: $0 - lead) }.min() ?? 0
        }
        for i in 1..<levels.count {
            levels[i] = min(levels[i], levels[i - 1] + steepest * (centres[i] - centres[i - 1] - 2 * half))
        }
        for i in (0..<levels.count - 1).reversed() {
            levels[i] = min(levels[i], levels[i + 1] + steepest * (centres[i + 1] - centres[i] - 2 * half))
        }
        /// Rail level at a chainage: the station's level along a station, and between two of them the
        /// estimate, held down so that it meets both.
        func level(at s: Double) -> Double {
            guard let next = centres.firstIndex(where: { $0 + half >= s }) else { return levels[levels.count - 1] }
            if s >= centres[next] - half || next == 0 { return levels[next] }
            let a = centres[next - 1] + half, b = centres[next] - half
            return min(data.railLevel(at: s - lead), levels[next - 1] + steepest * (s - a), levels[next] + steepest * (b - s))
        }
        var pieces: [AlignmentPiece] = []
        pieces.reserveCapacity(count)
        var here = level(at: 0)
        for j in 0..<count {
            let there = level(at: min(Double(j + 1) * step, length))
            pieces.append(AlignmentPiece(length: step, curvature: curvature[j], grade: (there - here) / step))
            here = there
        }
        // The line is laid out as it lies on the map: north is -z, and heights are above the sea.
        let alignment = Alignment(pieces: pieces, start: DVec3(0, level(at: 0), 0), heading: data.heading(at: 0))

        let stations = data.stations.enumerated().map { i, stop in
            Station(id: i, name: stop.name, center: centres[i], theme: theme(named: stop.name))
        }
        // The limits OpenStreetMap records are the real ones; where it has none, the curves set them.
        let limits = data.speedLimits.map { SpeedZone(start: lead + $0.from, end: lead + $0.to, limit: Double($0.kmh) / 3.6) }
        return Line(id: data.id, designation: data.id,
                    colour: UInt32(data.colour, radix: 16) ?? 0x808080, textColour: UInt32(data.textColour, radix: 16) ?? 0xFFFFFF,
                    isReal: true, service: data.service, openAir: data.openAir.reduce(0) { $0 + $1.to - $1.from },
                    comfort: cantedComfort, limits: limits, alignment: alignment, stations: stations)
    }

    /// The real stations are not modelled one by one. Each takes its colours from its name, so that a station
    /// looks the same on every visit, and on every line that calls there.
    private static func theme(named name: String) -> StationTheme {
        var hash: UInt64 = 1_469_598_103_934_665_603            // FNV-1a: the same on every run, unlike `Hasher`
        for byte in name.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        let accents: [UInt32] = [0xE4572E, 0xC98B3A, 0x1F4E9E, 0x2E8B57, 0x2A9DB5, 0xD9A404,
                                 0x7B4FA6, 0xE07B1A, 0xA63A2B, 0x7A8B2F, 0xC2417A]
        let temperatures: [Float] = [3000, 3300, 3400, 3600, 4200, 4300, 4300, 4500, 4800, 5200]
        let accent = accents[Int(hash % UInt64(accents.count))]
        let temperature = temperatures[Int((hash >> 16) % UInt64(temperatures.count))]
        return StationTheme(accent: srgb(accent),
                            tileTint: temperature < 3700 ? Vec3(1.0, 0.97, 0.90) : Vec3(1, 1, 1),
                            vault: (hash >> 32) % 3 == 1 ? .painted : .tiled,
                            lightTemperature: temperature,
                            accentHex: accent)
    }
}
