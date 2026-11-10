//
//  RouteView.swift
//  Cabine
//
//  The line as the service display draws it: the stretch round the train for the PROFIL page (levels, curves,
//  limits, signals, platforms, the trains ahead) and the whole line for the LIGNE page (every station with
//  its times, and every train on both tracks). It is a picture of one moment, taken from the session a few
//  times a second.
//

import Foundation

struct RouteView: Equatable, Sendable {
    /// How far behind the nose and ahead of it the profile reaches, and how far apart its samples are, in metres.
    static let behind = 150.0
    static let ahead = 1_250.0
    static let step = 10.0

    struct Signal: Equatable, Sendable {
        /// Metres ahead of the nose.
        var distance: Double
        var aspect: SignalAspect
        var name: String
        var kind: SignalSpec.Kind
        /// True for a signal that is cancelled for this train, which runs on its movement authority.
        var cancelled = false
    }

    struct Platform: Equatable, Sendable {
        /// Metres ahead of the nose: where the platform begins and ends, and where the nose rests at it.
        var from: Double
        var to: Double
        var stop: Double
        var name: String
    }

    struct Stop: Equatable, Sendable {
        var name: String
        /// Travel distance of its stopping point.
        var position: Double
        /// Scheduled times, seconds since the service began.
        var arrival: Double
        var departure: Double
        /// Seconds late (+) or early at arrival, once the station has been served.
        var delay: Double?
    }

    // MARK: Round the train

    /// One value every `step` metres from `behind` the nose to `ahead` of it: the rail level relative to the
    /// level under the nose (m), the curvature (1/m, positive to the right), and the speed limit (km/h).
    var levels: [Float] = []
    var curvature: [Float] = []
    var limits: [Float] = []
    var signals: [Signal] = []
    var platforms: [Platform] = []
    /// The trains ahead on this track, tail to nose, in metres ahead of this train's nose.
    var trains: [ClosedRange<Double>] = []
    /// km/h: the train's speed, the limit that applies to it now, and the limit where nothing restricts it.
    var speed = 0.0
    var limit = 0.0
    var lineSpeed = 0.0

    // MARK: The whole line

    /// Every station in the order of travel.
    var stops: [Stop] = []
    /// Travel distance of the nose, and the station it is at or will call at next.
    var position = 0.0
    var index = 0
    var serving = false
    /// Under CBTC: metres from the nose to the end of the movement authority.
    var authority: Double?
    /// Noses of the other trains: on this track, and on the other one (as travel distances of this direction).
    var ownTrack: [Double] = []
    var otherTrack: [Double] = []

    static func make(session: Session, line: Line) -> RouteView {
        var view = RouteView()
        let direction = session.direction, u = session.train.position
        let sign: Double = direction == .forward ? 1 : -1
        let here = line.alignment.position(at: line.chainage(u, direction)).y
        var d = -behind
        while d <= ahead {
            let s = line.chainage(min(max(u + d, 0), line.length), direction)
            view.levels.append(Float(line.alignment.position(at: s).y - here))
            view.curvature.append(Float(line.alignment.curvature(at: s) * sign))
            view.limits.append(Float(line.speedLimit(at: s) * 3.6))
            d += step
        }
        for spec in session.signalling.specs where spec.position > u - behind && spec.position < u + ahead {
            view.signals.append(Signal(distance: spec.position - u, aspect: session.signalling.aspects[spec.index], name: spec.name, kind: spec.kind,
                                       cancelled: session.signalling.cancelled[spec.index] || (session.underControl && spec.position <= u)))
        }
        view.authority = session.authorityRoom
        for (i, platform) in session.platforms.enumerated() where platform.upperBound > u - behind && platform.lowerBound < u + ahead {
            view.platforms.append(Platform(from: platform.lowerBound - u, to: platform.upperBound - u, stop: session.stops[i] - u,
                                           name: session.stations[i].name))
        }
        for train in session.traffic.trains where train.body.position > u && train.body.tail < u + ahead {
            view.trains.append((train.body.tail - u)...(train.body.position - u))
        }
        view.speed = abs(session.train.speed) * 3.6
        view.limit = session.speedLimit(line: line) * 3.6
        view.lineSpeed = line.lineSpeed * 3.6

        let delays = Dictionary(session.score.stops.map { ($0.id, $0.arrivalDelay) }, uniquingKeysWith: { first, _ in first })
        for (i, station) in session.stations.enumerated() {
            let times = i < session.timetable.count ? session.timetable[i] : (arrival: 0, departure: 0)
            view.stops.append(Stop(name: station.name, position: session.stops[i], arrival: times.arrival, departure: times.departure,
                                   delay: delays[i]))
        }
        view.position = u
        view.index = session.stationIndex
        view.serving = session.servingStation
        view.ownTrack = session.traffic.trains.map(\.body.position)
        view.otherTrack = session.oncoming.trains.map { line.chainage(line.chainage($0.body.position, direction.opposite), direction) }
        return view
    }

    /// A distance ahead in steps coarse enough for a page that is redrawn only when its figures change.
    static func distanceLabel(_ distance: Double) -> String {
        let d = max(distance, 0)
        if d < 100 { return "\(Int(d / 5) * 5) m" }
        if d < 1_000 { return "\(Int(d / 10) * 10) m" }
        return String(format: "%.1f km", d / 1000).replacingOccurrences(of: ".", with: ",")
    }
}

extension CabDisplayData {
    /// Fills in what the SERVICE page says of the line: the signal ahead, the next lower limit, the gradient
    /// under the train and how full it is.
    mutating func describeRoute(_ session: Session, line: Line) {
        let u = session.train.position
        if let room = session.authorityRoom, let authority = session.link.authority {
            // Under CBTC what lies ahead is the end of the movement authority, not a signal.
            cabSignalling = true
            authorityCause = authority.cause
            authorityDistance = authority.limit == .horizon ? "" : RouteView.distanceLabel(room)
            authorityShort = room < 150
        } else if let next = session.signalling.next(after: u) {
            signalAspect = next.aspect
            signalName = next.spec.name
            signalDistance = RouteView.distanceLabel(next.spec.position - u)
        }
        let present = session.speedLimit(line: line)
        if let lower = line.restrictions(ahead: u, direction: session.direction, range: RouteView.ahead).first(where: { $0.limit < present - 0.1 }) {
            nextLimit = "\(Int((lower.limit * 3.6).rounded()))"
            nextLimitDistance = RouteView.distanceLabel(lower.distance)
        }
        gradient = Int((session.train.gradient * 1000).rounded())
        load = Int((Double(session.passengers) / Double(TrainSpec.capacity) * 100).rounded())
    }
}
