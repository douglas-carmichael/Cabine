//
//  HeadlessCentre.swift
//  Cabine
//
//  Checks of PCC mode, in which the other trains and the movement authority come from a real control
//  centre (Centre.swift): a group of the self-test, which needs no control centre, and `--pcc-test`, which
//  runs a service against one.
//

import Foundation
import Network

// MARK: - A control centre played by the test

/// A control centre that says what the test has it say, on a socket of this Mac: enough of the wire to
/// take a cab through its connection, and no simulation behind it.
@MainActor
private final class CentreStub {
    private var listener: NWListener?
    private var connections: [Int: NWConnection] = [:]
    private var buffers: [Int: Data] = [:]
    /// The connections it has said hello to: only those are sent anything more.
    private var welcomed: Set<Int> = []
    private var opened = 0
    private(set) var port: UInt16 = 0
    /// How many connections are open to it at present.
    var open: Int { connections.count }

    // What the cab has said.
    private(set) var hellos = 0
    private(set) var lineRequests = 0
    private(set) var joins: [[String: Any]] = []
    private(set) var leaves = 0
    private(set) var positions = 0
    private(set) var statuses = 0
    private(set) var pongs = 0
    private(set) var answers = 0
    private(set) var events: [String] = []
    private(set) var lastPosition = 0.0
    private(set) var lastStatus: [String: Any]?

    // What it is and says.
    /// The line it is on, if it is on one, and the package of it that it hands a cab that asks: none when it
    /// is a line it will not hand over.
    private var line: (id: String, rev: String, name: String)?
    private var package: Data?
    /// The connections whose cab holds that line.
    private var onLine: Set<Int> = []
    /// True while it says nothing at all, though the connection stays open.
    var silent = false
    /// How many of the next requests to enter service it refuses.
    var refusals = 0
    /// How many of its trains it says are cabs in service.
    var cabs = 2
    /// The train it places ahead of the cab on track 1, and the one on track 2.
    var ahead = (rame: 12, uM: 0.0, speed: 0.0, phase: "dwelling", doors: 1.0, station: 1)
    var across = (rame: 31, uM: 0.0)
    private var joined: (connection: Int, track: Int)?
    private var clocks = (traffic: 0.0, info: 0.0, ping: 0.0, authority: 0.0)
    private var pings = 0
    private var authorities = 0
    private var time = 0.0

    func start() -> Bool {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: parameters) else { return false }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            let box = Unchecked(connection)
            MainActor.assumeIsolated { self?.accept(box.value) }
        }
        listener.start(queue: .main)
        // The port is known once the listener is ready.
        let limit = Date().addingTimeInterval(2)
        while (listener.port?.rawValue ?? 0) == 0, Date() < limit { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) }
        port = listener.port?.rawValue ?? 0
        return port != 0
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in connections.values { connection.cancel() }
        connections = [:]
    }

    /// Closes every connection, as a control centre that quits does; it goes on listening.
    func hangUp() {
        for connection in connections.values { connection.cancel() }
        connections = [:]
        buffers = [:]
        welcomed = []
        onLine = []
        joined = nil
    }

    /// Puts it on a line, or on none, and tells every cab.
    /// - Parameter package: what it hands a cab that asks for that line.
    func run(_ description: PCCWire.LineDescription?, package: Data? = nil) {
        line = description.map { ($0.id, $0.rev, $0.name) }
        self.package = package
        onLine = []
        joined = nil
        var event: [String: Any] = ["type": "event", "event": "line"]
        if let reference { event["line"] = reference }
        for id in welcomed { send(event, to: id) }
    }

    private func accept(_ connection: NWConnection) {
        opened += 1
        let id = opened
        connections[id] = connection
        buffers[id] = Data()
        connection.start(queue: .main)
        listen(id)
    }

    private func listen(_ id: Int) {
        connections[id]?.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, complete, error in
            let over = complete || error != nil
            MainActor.assumeIsolated {
                guard let self, self.connections[id] != nil else { return }
                if let data { self.take(data, from: id) }
                if over {
                    self.connections[id] = nil
                    self.welcomed.remove(id)
                    self.onLine.remove(id)
                    if self.joined?.connection == id { self.joined = nil }
                } else {
                    self.listen(id)
                }
            }
        }
    }

    private func take(_ data: Data, from id: Int) {
        buffers[id, default: Data()].append(data)
        while let buffer = buffers[id], let end = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<end])
            buffers[id] = Data(buffer[buffer.index(after: end)...])
            guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let type = message["type"] as? String else { continue }
            handle(type, message, from: id)
        }
    }

    private func send(_ object: [String: Any], to id: Int) {
        guard !silent, let connection = connections[id], var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private var reference: [String: Any]? {
        line.map { ["id": $0.id, "rev": $0.rev, "name": $0.name] }
    }

    private func handle(_ type: String, _ message: [String: Any], from id: Int) {
        switch type {
        case "hello":
            hellos += 1
            let named = message["line"] as? [String: Any]
            var answer: [String: Any] = ["type": "hello", "protocol": 1, "app": "essai", "name": "PCC ESSAI",
                                         "link": ["positionPeriodS": 0.2, "statusPeriodS": 0.3, "timeoutS": 3]]
            // The line is its own: a cab is on it when the line the cab holds is that very one.
            let same = line.map { $0.id == named?["id"] as? String && $0.rev == named?["rev"] as? String } ?? false
            if let reference { answer["line"] = reference }
            answer["onLine"] = same
            if same { onLine.insert(id) } else { onLine.remove(id) }
            // A control centre that is saying nothing does not answer, and has nothing more for that cab.
            if !silent { welcomed.insert(id) }
            send(answer, to: id)
        case "lineRequest":
            lineRequests += 1
            if let package, let object = try? JSONSerialization.jsonObject(with: package) {
                send(["type": "line", "id": message["id"] ?? "", "package": object], to: id)
            } else {
                send(["type": "result", "id": message["id"] ?? "", "ok": false, "error": line == nil ? "noLine" : "noSuchLine"], to: id)
            }
        case "join":
            joins.append(message)
            if refusals > 0 {
                refusals -= 1
                send(["type": "result", "id": message["id"] ?? "", "ok": false, "error": "badValue", "message": "refused for the test"], to: id)
                return
            }
            joined = (id, message["track"] as? Int ?? 1)
            lastPosition = message["uM"] as? Double ?? 0
            clocks.authority = 0
            send(["type": "result", "id": message["id"] ?? "", "ok": true, "rame": message["rame"] ?? 0], to: id)
        case "leave":
            leaves += 1
            joined = nil
            send(["type": "result", "id": message["id"] ?? "", "ok": true], to: id)
        case "position":
            positions += 1
            lastPosition = message["uM"] as? Double ?? lastPosition
        case "status":
            statuses += 1
            lastStatus = message
        case "pong":
            pongs += 1
        case "ping":
            // A health request of the cab's own.
            send(["type": "pong", "id": message["id"] ?? 0, "tS": message["tS"] ?? 0], to: id)
        case "result":
            answers += 1
        case "event":
            events.append((message["event"] as? String ?? "") + ((message["code"] as? String).map { ":" + $0 } ?? ""))
        default:
            break
        }
    }

    /// Takes the cab's train out of service, as a control centre does when a cab has said nothing for too
    /// long, and tells the cab so as it would at the cab's next report.
    func disown() {
        guard let joined else { return }
        self.joined = nil
        send(["type": "result", "ok": false, "error": "notInService", "message": "position: not in service"], to: joined.connection)
    }

    /// Sends an operator's order to the cab in service.
    func order(_ command: String, _ value: Any?) {
        guard let joined else { return }
        var message: [String: Any] = ["type": "command", "id": "c\(answers + 1)", "command": command]
        if let value { message["value"] = value }
        send(message, to: joined.connection)
    }

    /// Sends what is due: the picture of the traffic, the line information and the health request to every
    /// cab on the line, and its movement authority to the one in service.
    func tick(_ dt: Double) {
        time += dt
        if ahead.phase == "running" { ahead.uM += ahead.speed * dt }
        clocks.traffic -= dt
        clocks.info -= dt
        clocks.ping -= dt
        clocks.authority -= dt
        let traffic = clocks.traffic <= 0, info = clocks.info <= 0, ping = clocks.ping <= 0
        if traffic { clocks.traffic = 0.2 }
        if info { clocks.info = 0.4 }
        if ping {
            clocks.ping = 0.5
            pings += 1
        }
        for id in connections.keys where welcomed.contains(id) {
            // The line information goes to every cab, and says so when there is no line; the picture and the
            // health request go to the cabs on the line.
            if info, line == nil { send(["type": "info", "tS": time, "clockS": 31_320, "mode": "stopped", "rames": 0, "cabs": 0, "numbers": [Int]()], to: id) }
            guard line != nil, onLine.contains(id) || !info else { continue }
            if info { send(["type": "info", "tS": time, "clockS": 31_320 + time, "mode": "normal", "rames": 3, "cabs": cabs, "numbers": [ahead.rame, across.rame, 44]], to: id) }
            guard onLine.contains(id) else { continue }
            if traffic {
                send(["type": "traffic", "tS": time, "trains": [
                    ["rame": ahead.rame, "kind": "auto", "track": 1, "uM": ahead.uM, "speedMS": ahead.phase == "running" ? ahead.speed : 0,
                     "accelerationMS2": 0, "doors": ahead.doors, "phase": ahead.phase, "station": ahead.station, "lengthM": TrainSpec.length],
                    ["rame": across.rame, "kind": "cab", "name": "autre cabine", "track": 2, "uM": across.uM, "speedMS": 0, "doors": 0,
                     "phase": "running", "station": 2, "lengthM": TrainSpec.length],
                    ["rame": 44, "kind": "auto", "track": 2, "uM": 5, "speedMS": 0, "doors": 0, "phase": "tail", "lengthM": TrainSpec.length]]], to: id)
            }
            if ping { send(["type": "ping", "id": pings, "tS": time], to: id) }
        }
        if let joined, line != nil, clocks.authority <= 0 {
            clocks.authority = 0.6
            authorities += 1
            // As a zone controller gives it: as far as a margin short of the rear of the train ahead.
            let end = ahead.uM - TrainSpec.length - CBTC.uncertainty(sinceBeacon: 0) - CBTC.safetyMargin
            send(["type": "authority", "seq": authorities, "tS": time, "track": joined.track, "endM": end, "reason": "train", "rame": ahead.rame,
                  "gapM": ahead.uM - TrainSpec.length - lastPosition, "validS": 3], to: joined.connection)
        }
    }
}

/// What a control centre would have told a cab, made up for the tools that draw the displays of a service in
/// PCC mode: it has the train in service, keeps a train some way ahead of it and another on the other track,
/// and renews the picture and the movement authority at the wire's own periods. There is no socket and no
/// simulation behind it.
struct PlayedCentre {
    /// How the control centre behaves at the end of the run: `nominal`, `silent` (it stops answering eight
    /// seconds before the end) or `emergency` (a general emergency stop six seconds before the end).
    let kind: String
    private var centre = Centre()
    private var toldAt = 0.0
    private var authorityAt = 0.0
    private var infoAt = 0.0
    private let track: Int

    init(kind: String, line: Line, direction: Direction) {
        self.kind = kind
        track = Line.track(for: direction)
        centre.stage = .inService
        centre.name = "PCC Ligne \(line.designation)"
        centre.address = "pcc.local"
        centre.line = line.described().reference
        centre.connections = 1
        centre.mode = "normal"
        centre.rames = 16
        centre.cabs = 2
        centre.roundTrip = 0.004
    }

    /// The control centre as the cab knows it `dt` seconds on, for a service that will be drawn at `end`.
    /// True in the second value when its operator brakes the train at this step.
    mutating func step(dt: Double, session: Session, line: Line, end: Double) -> (centre: Centre, brakes: Bool) {
        let remaining = end - session.elapsed
        var brakes = false
        if kind == "silent", remaining <= 8 {
            // It has stopped answering: what is known of the connection outlives it.
            if centre.stage != .unreachable {
                centre.stage = .unreachable
                centre.trains = []
                centre.pictures = 0
                centre.authority = nil
                centre.lastError = "silent for 3.0 s"
            }
            centre.silence += dt
            centre.pictureAge += dt
            centre.authorityAge += dt
            return (centre, false)
        }
        if kind == "emergency", remaining <= 6, centre.mode != "emergency" {
            centre.mode = "emergency"
            brakes = true
        }
        toldAt += dt
        authorityAt += dt
        infoAt += dt
        // A train that keeps some way ahead, and one on the other track.
        let ahead = session.train.position + 620
        if toldAt >= 0.2 {
            toldAt = 0
            centre.trains = [
                PCCWire.Picture.Train(rame: 12, kind: "auto", track: track, uM: min(ahead, line.length - 40), speedMS: session.train.speed, accelerationMS2: 0, doors: 0,
                                      phase: "running", station: min(session.stationIndex + 1, session.stops.count - 1), lengthM: TrainSpec.length),
                PCCWire.Picture.Train(rame: 31, kind: "cab", track: 3 - track, uM: max(line.length - session.train.position - 400, 60), speedMS: 12, doors: 0,
                                      phase: "running", station: 2, lengthM: TrainSpec.length)
            ]
            centre.pictures += 1
            centre.pictureAge = 0
            centre.received += 1
        }
        if authorityAt >= 0.6 {
            authorityAt = 0
            let emergency = centre.mode == "emergency"
            centre.authority = PCCWire.Authority(seq: nil, track: track,
                                                 endM: emergency ? session.train.position : ahead - TrainSpec.length - 1.5 - CBTC.safetyMargin,
                                                 reason: emergency ? "emergency" : "train", rame: emergency ? nil : 12, gapM: nil, validS: 3)
            centre.authorityAge = 0
            centre.received += 1
        }
        if infoAt >= 0.4 {
            infoAt = 0
            centre.received += 2
            centre.sent += 4
            centre.clockS = session.clock
        }
        centre.silence = min(toldAt, authorityAt)
        centre.pictureAge += dt
        centre.authorityAge += dt
        return (centre, brakes)
    }
}

/// Carries a value that is not marked as safe to pass between threads into the main actor, from a
/// callback that Network.framework makes on the main queue.
private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

// MARK: - The checks

extension Headless {
    /// PCC mode. First without a socket: a service that is told its other trains and its movement authority
    /// must show those trains where it is told they are, run on that authority, stop short of the end of
    /// it, be braked when it stops being renewed, wait at each step of signing in for the control centre's
    /// own answer, obey its operator and report to it. Then over a socket of this Mac, against a control
    /// centre played by the test: the cab must say which line it is on, send its description when asked,
    /// enter service, report, take the picture, the authority and the orders, notice a control centre that
    /// falls silent, and take up again when it is back.
    @MainActor
    static func centreCheck(line: Line) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  PCC MODE FAILED: \(what)")
            }
        }
        let dt = 1.0 / 60.0
        let track = Line.track(for: .forward)

        // Without a socket. The control centre says a train stands at the next platform, another runs on the
        // other track, and gives the cab leave to run to a margin short of the first.
        var session = Session(line: line, direction: .forward, difficulty: .standard, supervised: true)
        var input = DriverInput()
        input.mode = .automatic
        var centre = Centre()
        centre.stage = .inService
        centre.name = "PCC ESSAI"
        var ahead = PCCWire.Picture.Train(rame: 12, kind: "auto", track: track, uM: session.stops[1], speedMS: 0, accelerationMS2: 0, doors: 1,
                                          phase: "dwelling", station: 1, lengthM: TrainSpec.length)
        let across = PCCWire.Picture.Train(rame: 31, kind: "cab", track: 3 - track, uM: line.length - session.stops[1] - 300, speedMS: 0, doors: 0,
                                           phase: "running", station: 2, lengthM: TrainSpec.length)
        let hidden = PCCWire.Picture.Train(rame: 44, kind: "auto", track: 3 - track, uM: 5, phase: "tail")
        var toldAt = 0.0, authorityAt = 0.0, worstJump = 0.0, worstError = 0.0
        /// Steps the service for `seconds`, the control centre sending its picture five times a second and its
        /// authority every 0,6 s, as long as `speaking` is true.
        func run(_ seconds: Double, speaking: Bool = true, until done: (Session) -> Bool = { _ in false }) {
            var time = 0.0
            while time < seconds && !done(session) {
                if ahead.phase == "running" { ahead.uM += (ahead.speedMS ?? 0) * dt }
                toldAt += dt
                authorityAt += dt
                if speaking, toldAt >= 0.2 {
                    toldAt = 0
                    centre.trains = [ahead, across, hidden]
                    centre.pictures += 1
                    centre.pictureAge = 0
                }
                if speaking, authorityAt >= 0.6 {
                    authorityAt = 0
                    centre.authority = PCCWire.Authority(seq: nil, track: track, endM: ahead.uM - TrainSpec.length - 1.5 - CBTC.safetyMargin, reason: "train",
                                                         rame: ahead.rame, gapM: nil, validS: 3)
                    centre.authorityAge = 0
                }
                centre.pictureAge += dt
                centre.authorityAge += dt
                session.centre = centre
                let before = session.traffic.trains.first?.body.position
                session.step(dt: dt, input: input, line: line)
                if let train = session.traffic.trains.first {
                    if let before { worstJump = max(worstJump, abs(train.body.position - before) - (ahead.speedMS ?? 0) * dt) }
                    worstError = max(worstError, abs(train.body.position - ahead.uM))
                }
                time += dt
            }
        }
        run(10)
        expect(session.link.state == .established && session.link.hasAuthority && session.underControl,
               "a train in service with a control centre must sign in and hold the movement authority it sends")
        expect(session.traffic.trains.map(\.id) == [12] && session.oncoming.trains.map(\.id) == [31],
               "the other trains must be the control centre's: rame 12 ahead and rame 31 on the other track, and not the one in the tail: \(session.traffic.trains.map(\.id)) and \(session.oncoming.trains.map(\.id))")
        expect(worstError < 0.5, "a train the control centre says is standing must stand where it says: \(String(format: "%.2f", worstError)) m out")
        expect(Set(session.link.others.map(\.number)) == [12, 31] && session.link.authority?.limit == .train(12),
               "the link must name the trains by the control centre's numbers, and the authority must end at rame 12: \(session.link.others.map(\.number))")
        // The train ahead leaves: the picture now moves, and the train seen must move with it, without a jump.
        ahead.phase = "running"
        ahead.speedMS = 12
        ahead.doors = 0
        ahead.station = 2
        worstJump = 0
        worstError = 0
        run(6)
        expect(worstJump < 0.6 && worstError < 2.5,
               "a train the control centre says is running must be carried on between two pictures without jumping: a jump of \(String(format: "%.2f", worstJump)) m, \(String(format: "%.1f", worstError)) m out at worst")
        // It is back at the next platform and held there, and the cab's train, which drives itself, must come
        // up to a stand behind it in the tunnel, short of the end of its authority and never nearer than the
        // margin.
        ahead.phase = "dwelling"
        ahead.speedMS = 0
        ahead.doors = 1
        ahead.station = 1
        ahead.uM = session.stops[1]
        var nearest = Double.infinity, braked = false
        run(200) { now in
            nearest = min(nearest, ahead.uM - TrainSpec.length - now.train.position)
            braked = braked || now.emergencyActive
            return now.elapsed > 60 && now.train.isStopped && now.train.position > now.stops[0] + 50
        }
        let gap = ahead.uM - TrainSpec.length - session.train.position
        expect(session.train.isStopped && !braked && gap >= CBTC.safetyMargin && gap < 45 && nearest >= CBTC.safetyMargin - 0.5 && session.score.penalties.isEmpty,
               "the automatic driver must stop behind a train the control centre says is ahead, a margin short of it: \(String(format: "%.1f", gap)) m from its rear, \(String(format: "%.1f", nearest)) m at the nearest, emergency brake \(braked), penalties \(session.score.penalties.map(\.reason))")
        // The train ahead leaves, and the cab's train follows it, calls at that platform and leaves it in its
        // turn. Then the control centre falls silent while the train is on the move: its authority is no
        // longer renewed, and it is braked to a stand.
        ahead.phase = "running"
        ahead.speedMS = 14
        ahead.doors = 0
        ahead.station = 2
        run(300) { $0.train.speed > 8 && $0.train.position > $0.stops[1] + 60 }
        let moving = session.train.speed
        centre.stage = .unreachable
        run(8, speaking: false)
        expect(moving > 8 && !session.link.hasAuthority && session.emergencyCauses.contains(.communication),
               "a train whose control centre falls silent must lose its movement authority and be braked: \(String(format: "%.1f", moving)) m/s before, authority \(session.link.hasAuthority), causes \(session.emergencyCauses.rawValue)")
        expect(session.traffic.trains.isEmpty && session.link.alert?.text.hasPrefix("PCC INJOIGNABLE") == true,
               "with the control centre gone its trains must go from the picture, and the cab must say that it does not answer: \(session.link.alert?.text ?? "no alert")")
        centre.stage = .inService
        ahead.uM = session.train.position + 900
        run(12)
        expect(session.link.hasAuthority && session.traffic.trains.count == 1,
               "when the control centre is back the train must have its movement authority and its picture of the traffic again")

        // The operator's orders, and what the cab tells the operator. The train is first handed back to the
        // automatic driver, which the lost authority had thrown out, and is on the move under CA when the
        // operator brakes it.
        /// True when the driver has been told `text` since the events were last cleared.
        func heard(_ text: LocalizedStringResource) -> Bool {
            let wanted = String(localized: text)
            return session.events.contains { event in
                if case let .message(said, _) = event { return said == wanted }
                return false
            }
        }
        input.depart = true
        run(dt)
        input.depart = false
        run(40) { $0.autopilot && $0.train.speed > 4 }
        let driving = session.autopilot && session.train.speed > 4
        _ = session.takeReports()
        session.events.removeAll()
        session.receive(.brake(true))
        run(1)
        expect(session.emergencyCauses.contains(.centre), "the control centre's emergency brake must apply")
        run(6)
        expect(session.emergencyCauses.contains(.centre), "the control centre's emergency brake must stay on until the control centre lets it off")
        // The operator's stop is not the driver taking the train back: under CA the automatic driver lets
        // go for as long as the brake is on, and no longer.
        expect(driving && session.train.isStopped && !session.autopilot && !session.takenOver
               && !heard("Automatic driving released: press DÉPART (D) to hand control back"),
               "under CA a train that the control centre's operator brakes must stand, without that counting as the driver taking it back: on the move under CA before \(driving), \(String(format: "%.1f", session.train.speed)) m/s, automatic driving \(session.autopilot), taken over \(session.takenOver)")
        let applied = session.wireStatus(paused: false).emergencyBrake
        session.receive(.brake(false))
        // The brake takes a moment to let go, which the control centre must not be told is another
        // application, the driver's: what the cab says of its brake goes off with the order.
        run(2 * dt)
        let released = session.wireStatus(paused: false).emergencyBrake
        run(4)
        let braking = session.takeReports().filter { $0.event == "emergencyBrake" }
        expect(!session.emergencyActive, "the control centre must be able to let its emergency brake off")
        expect(applied.applied && applied.cause == "COMMANDÉ PAR LE PCC" && !released.applied && released.cause == nil
               && braking.map(\.applied) == [true, false] && braking.first?.cause == "COMMANDÉ PAR LE PCC",
               "the cab must tell the control centre of its brake going on, by whose order, and coming off, once each: \(braking.map { "\($0.applied == true ? "on" : "off") \($0.cause ?? "")" })")
        // Nobody is asked to press DÉPART: the train takes itself again, and moves off.
        expect(session.autopilot && session.train.speed > 1 && heard("The control centre has released the emergency brake") && heard("Fully automatic driving engaged"),
               "under CA a train that the control centre's operator stopped must take itself again when the operator lets the brake off: automatic driving \(session.autopilot), \(String(format: "%.1f", session.train.speed)) m/s")
        // A driver who has taken the train back keeps it through the operator's stop, and is told that
        // DÉPART hands it over again.
        input.controllerMoved = true
        run(dt)
        input.controllerMoved = false
        session.events.removeAll()
        session.receive(.brake(true))
        run(6)
        session.receive(.brake(false))
        run(4)
        expect(!session.autopilot && session.takenOver
               && heard("The control centre has released the emergency brake: press DÉPART (D) to hand control back"),
               "a train the driver had taken back under CA must stay the driver's when the operator lets its brake off, and the driver be told that DÉPART hands it over: automatic driving \(session.autopilot), taken over \(session.takenOver)")
        input.depart = true
        run(dt)
        input.depart = false
        run(1)
        expect(session.autopilot && !session.takenOver, "DÉPART must then hand the train back to the automatic driver")
        _ = session.takeReports()
        let waiting = session.link.unacknowledged
        session.receive(.message("Reprenez la marche normale"))
        run(0.5)
        expect(session.link.messages.last?.text == "REPRENEZ LA MARCHE NORMALE" && session.link.unacknowledged == waiting + 1,
               "the operator's words must be on the MSG page, to be acknowledged: \(session.link.messages.last?.text ?? "nothing")")
        _ = session.takeReports()
        input.report = .passengerIll
        input.radioAcknowledge = true
        run(dt)
        input.report = nil
        input.radioAcknowledge = false
        let told = session.takeReports()
        expect(told.contains { $0.event == "report" && $0.code == "passengerIll" } && told.contains { $0.event == "acknowledge" } && session.link.unacknowledged == waiting,
               "a coded report and an acknowledgement must be told to the control centre: \(told.map { $0.event + ($0.code.map { ":" + $0 } ?? "") })")

        // A control centre that is running another line cannot take the train: signing in must wait at the
        // track data, and the cab must say why.
        var stray = Session(line: line, direction: .forward, difficulty: .standard, supervised: true)
        var elsewhere = Centre()
        elsewhere.stage = .connected
        elsewhere.otherLine = "Ligne 4"
        stray.centre = elsewhere
        for _ in 0..<Int(12 / dt) { stray.step(dt: dt, input: input, line: line) }
        expect(stray.link.state == .signingIn && stray.link.step == .database && !stray.underControl && stray.link.alert?.text.contains("LIGNE 4") == true,
               "a train cannot sign in to a control centre that is running another line: \(stray.link.state), step \(String(describing: stray.link.step)), \(stray.link.alert?.text ?? "no alert")")

        // Before the train is in service with the control centre, its picture may still show the automatic rame
        // that stands at this very platform, and whose place the train takes: that is not a train to run into.
        var relief = Session(line: line, direction: .forward, difficulty: .standard, supervised: true)
        var before = Centre()
        before.stage = .onLine
        before.trains = [PCCWire.Picture.Train(rame: 7, kind: "auto", track: track, uM: relief.stops[0] + 0.3, speedMS: 0, doors: 1, phase: "dwelling", station: 0)]
        before.pictures = 1
        before.pictureAge = 0
        relief.centre = before
        for _ in 0..<60 { relief.step(dt: dt, input: input, line: line) }
        expect(!relief.collided && relief.traffic.trains.isEmpty,
               "the rame whose place the train takes at its platform must not be a train to run into before the train is in service")

        // A train that is put into service under a control centre is put into service as any other: the
        // control centre has it from the moment the service is asked for, while it is still asleep at its
        // platform, and nothing it says stands in the way of the eight steps. The brake test is passed by
        // the full service brake held until the cylinders have filled, and let off; the radio check by the
        // answer to a call; and once the doors are open the train runs on the control centre's authority.
        var stabled = Session(line: line, direction: .forward, difficulty: .standard, prepare: true, supervised: true)
        var hands = DriverInput()
        hands.reverser = 0
        hands.serviceSwitch = false
        var supervising = Centre()
        supervising.stage = .inService
        supervising.name = "PCC ESSAI"
        var pictured = 0.0, renewed = 0.0
        /// Steps the stabled train for `seconds`, the control centre saying that a train stands at the next
        /// platform and giving leave to run up behind it.
        func wake(_ seconds: Double, until done: (Session) -> Bool = { _ in false }) {
            var time = 0.0
            while time < seconds && !done(stabled) {
                pictured += dt
                renewed += dt
                if pictured >= 0.2 {
                    pictured = 0
                    supervising.trains = [PCCWire.Picture.Train(rame: 12, kind: "auto", track: track, uM: stabled.stops[1], speedMS: 0, accelerationMS2: 0,
                                                                doors: 1, phase: "dwelling", station: 1, lengthM: TrainSpec.length)]
                    supervising.pictures += 1
                    supervising.pictureAge = 0
                }
                if renewed >= 0.6 {
                    renewed = 0
                    supervising.authority = PCCWire.Authority(seq: nil, track: track, endM: stabled.stops[1] - TrainSpec.length - 1.5 - CBTC.safetyMargin,
                                                              reason: "train", rame: 12, gapM: nil, validS: 3)
                    supervising.authorityAge = 0
                }
                supervising.pictureAge += dt
                supervising.authorityAge += dt
                stabled.centre = supervising
                stabled.step(dt: dt, input: hands, line: line)
                time += dt
            }
        }
        /// One press of a button: true for one step.
        func tap(_ key: WritableKeyPath<DriverInput, Bool>) {
            hands[keyPath: key] = true
            wake(dt)
            hands[keyPath: key] = false
        }
        wake(2)
        hands.serviceSwitch = true
        wake(14) { $0.preparation == .breakers }
        tap(\.breakers)
        wake(120) { $0.preparation == .brakeTest }
        expect(stabled.preparation == .brakeTest && !stabled.underControl && !stabled.emergencyActive && stabled.systems.cabCylinder < 0.1,
               "a train woken under a control centre must come to its brake test with its brakes off: \(String(describing: stabled.preparation)), \(String(format: "%.2f", stabled.systems.cabCylinder)) bar")
        hands.notch = -5
        wake(3)
        expect(stabled.brakeTestStage(notch: -5) == .release, "under a control centre as without one, the full service brake held until the cylinders have filled must be seen to come on: \(String(format: "%.2f", stabled.systems.cabCylinder)) bar")
        hands.notch = 0
        wake(4) { $0.preparation == .vigilanceTest }
        expect(stabled.preparation == .vigilanceTest, "under a control centre as without one, the brake applied and let off must pass the brake test")
        tap(\.vigilance)
        tap(\.radioCall)
        wake(40) { $0.preparation == .departure }
        expect(stabled.preparation == .departure, "under a control centre the radio check must be answered: \(String(describing: stabled.preparation))")
        hands.reverser = 1
        tap(\.openRight)
        wake(5)
        expect(stabled.preparation == nil && stabled.servingStation && stabled.underControl && stabled.link.authority?.limit == .train(12),
               "once its doors are open, a train woken under a control centre must be in service on the control centre's authority: \(String(describing: stabled.preparation)), under control \(stabled.underControl)")

        // Over a socket.
        let stub = CentreStub()
        guard stub.start() else {
            print("  PCC MODE FAILED: no socket could be opened on this Mac")
            return failures + 1
        }
        defer { stub.stop() }
        let description = line.described()
        // The control centre is on the line the game holds.
        stub.run(description)
        let client = CentreClient(address: "127.0.0.1:\(stub.port)", cab: ("0C5A7E1D-21C4-4B0B-9B6E-C0FFEE000021", "essai"), line: description)
        client.patience = 1.2
        client.redialEvery = 0.4
        client.start()
        defer { client.stop() }
        var cab: Session?
        var controls = DriverInput()
        controls.mode = .automatic
        var said: [String] = []
        /// Lets `seconds` of real time pass: the sockets are served, the control centre sends what is due,
        /// and the service, if there is one, runs four times as fast as the clock.
        func spin(_ seconds: Double, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            var last = Date()
            while Date() < end && !done() {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.003))
                Thread.sleep(forTimeInterval: 0.002)
                let now = Date()
                let passed = now.timeIntervalSince(last)
                last = now
                stub.tick(passed)
                if var service = cab {
                    service.centre = client.state
                    for order in client.takeOrders() { service.receive(order) }
                    for _ in 0..<max(1, Int(passed * 4 / dt)) { service.step(dt: dt, input: controls, line: line) }
                    for event in service.events { if case let .message(text, _) = event { said.append(text) } }
                    service.events.removeAll()
                    client.update(dt: passed, session: service, events: service.takeReports())
                    cab = service
                } else {
                    client.update(dt: passed, session: nil)
                }
            }
        }
        spin(3) { client.state.stage >= .onLine }
        expect(client.state.stage == .onLine && stub.hellos == 1 && client.state.name == "PCC ESSAI",
               "the cab must reach the control centre and be on its line: \(client.state.stage), \(client.lastError ?? "no error")")
        expect(stub.lineRequests == 0, "a cab that holds the control centre's line must not ask for it: \(stub.lineRequests) requests")
        var service = Session(line: line, direction: .forward, difficulty: .standard, supervised: true)
        stub.ahead.uM = service.stops[1]
        stub.across.uM = line.length - service.stops[2]
        spin(2) { client.state.pictures > 2 }
        expect(client.state.picture?.count == 3 && client.state.rames == 3 && client.state.cabs == 2,
               "the cab must take the picture of the traffic and the line information: \(client.state.picture?.count ?? 0) trains, \(client.state.rames) rames")
        client.join(track: track, station: service.stationIndex, rame: service.systems.rame.number)
        service.centre = client.state
        cab = service
        spin(4) { cab?.underControl == true }
        expect(client.state.stage == .inService && stub.joins.count == 1 && abs((stub.joins.first?["uM"] as? Double ?? 0) - service.stops[0]) < 0.01,
               "the cab's train must enter service with the control centre where it stands: \(client.state.stage), \(stub.joins.count) join")
        expect(cab?.underControl == true && cab?.link.authority?.limit == .train(12) && cab?.traffic.trains.first?.id == 12,
               "over the wire as without it, the train must run on the control centre's authority and see its trains")
        spin(1.2)
        expect(stub.positions >= 4 && stub.statuses >= 2 && stub.pongs >= 1 && abs(stub.lastPosition - service.stops[0]) < 0.5
               && stub.lastStatus?["mode"] as? String == "CA",
               "the cab must report its position and its state, and answer the health request: \(stub.positions) positions, \(stub.statuses) states, \(stub.pongs) answers")
        stub.order("message", "Essai du PCC")
        stub.order("emergencyBrake", true)
        spin(1.5) { cab?.emergencyCauses.contains(.centre) == true && stub.answers >= 2 }
        expect(cab?.link.messages.last?.text == "ESSAI DU PCC" && cab?.emergencyCauses.contains(.centre) == true && stub.answers == 2,
               "the operator's message and emergency brake must reach the train, and each be answered: \(stub.answers) answers")
        stub.order("emergencyBrake", false)
        spin(1.5) { cab?.emergencyCauses.contains(.centre) == false && cab?.autopilot == true }
        expect(cab?.emergencyCauses.contains(.centre) == false, "the operator must be able to let the emergency brake off over the wire")
        expect(cab?.autopilot == true && cab?.takenOver == false,
               "over the wire as without it, a train under CA must take itself again when the operator lets the brake off: automatic driving \(String(describing: cab?.autopilot))")
        // The control centre says nothing more: the cab must take it to be gone, and say so; then it is
        // there again, and the train must be in service with it again without being asked.
        stub.silent = true
        spin(4) { client.state.stage == .unreachable && cab?.link.hasAuthority == false }
        expect(client.state.stage == .unreachable && cab?.link.hasAuthority == false,
               "a control centre that says nothing must be taken to be gone, and the movement authority with it: \(client.state.stage)")
        stub.silent = false
        spin(6) { client.state.stage == .inService && cab?.link.hasAuthority == true }
        expect(client.state.stage == .inService && cab?.link.hasAuthority == true && stub.joins.count == 2 && client.connections >= 2,
               "when the control centre is back the cab must dial it again and put its train back in service: \(client.state.stage), \(stub.joins.count) joins, \(client.connections) connections, \(stub.hellos) hellos heard, \(client.lastError ?? "no error")")
        expect(said.contains(String(localized: "The control centre is not answering: drive on the lineside signals")) && said.contains(String(localized: "The control centre is answering again")),
               "the driver must be told that the control centre does not answer, and that it answers again")
        client.leave(reason: "ended")
        spin(1) { stub.leaves == 1 }
        expect(stub.leaves == 1 && client.state.stage == .onLine, "at the end of the service the cab must take its train out of service with the control centre")
        // A train that the control centre refuses is asked into service again in a moment, and not at once.
        let asked = stub.joins.count
        stub.refusals = 1
        client.join(track: track, station: service.stationIndex, rame: service.systems.rame.number)
        spin(0.25)
        let atOnce = stub.joins.count - asked
        spin(2) { client.state.stage == .inService }
        expect(atOnce == 1 && stub.joins.count - asked == 2 && client.state.stage == .inService,
               "a train refused service must be asked in again in a moment, and not at once: \(atOnce) asked in a quarter of a second, \(stub.joins.count - asked) in all, \(client.state.stage)")
        // A control centre that has taken the train out of service says so when the cab next reports, and
        // the cab asks to be put back in service.
        let rejoined = stub.joins.count
        stub.disown()
        spin(2) { stub.joins.count > rejoined && client.state.stage == .inService }
        expect(stub.joins.count == rejoined + 1 && client.state.stage == .inService,
               "told that its train is no longer in service, the cab must ask to enter service again: \(stub.joins.count - rejoined) asked, \(client.state.stage)")
        // The line is the control centre's. When it changes line the cab follows, on the same connection: a
        // line the game holds is loaded as it is, and one it does not hold is fetched, built and kept.
        client.leave(reason: "ended")
        cab = nil
        let opened = client.connections
        var loaded: [String] = []
        /// Lets time pass with the game loading whichever line the client says it must.
        func follow(_ seconds: Double, until done: () -> Bool) {
            spin(seconds) {
                if let id = client.lineToLoad() {
                    loaded.append(id)
                    client.use(LineCatalog.line(id).described())
                }
                return done()
            }
        }
        let own = line.id == "4" ? "6" : "4"
        stub.run(LineCatalog.line(own).described())
        follow(3) { client.state.stage == .onLine && client.state.line?.id == own }
        expect(client.state.stage == .onLine && loaded == [own] && stub.lineRequests == 0 && client.connections == opened,
               "when the control centre changes to a line the game holds, the cab must load it and be on it without asking for it or dialling again: \(client.state.stage), loaded \(loaded), \(stub.lineRequests) requests, \(client.connections - opened) more connections")

        // A line the game does not have: one of its own under another name, with a station renamed.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("cabine-lines-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        LineCatalog.cache = kept
        defer {
            LineCatalog.release()
            LineCatalog.cache = nil
            try? FileManager.default.removeItem(at: kept)
        }
        let made = foreignLine()
        let foreign = made?.description
        let foreignPackage = made?.package ?? Data()
        if let foreign {
            stub.run(foreign, package: foreignPackage)
            follow(4) { client.state.stage == .onLine && client.state.line?.id == "6B" }
            expect(client.state.stage == .onLine && loaded.last == "6B" && stub.lineRequests == 1 && client.connections == opened,
                   "a line the game does not hold must be asked for once, built and loaded: \(client.state.stage), loaded \(loaded), \(stub.lineRequests) requests, \(String(describing: client.state.lineTrouble))")
            expect(LineCatalog.line("6B").stations.first?.name == "Quai d'Essai" && LineCatalog.offered.contains { $0.id == "6B" }
                   && LineCatalog.revision(of: "6B") == foreign.rev,
                   "the line handed over must be the one the catalogue then builds, station for station: \(LineCatalog.line("6B").stations.first?.name ?? "none")")
            // Kept on disk: given up, it is found again without the control centre.
            LineCatalog.release()
            let forgotten = LineCatalog.summary("6B") == nil
            expect(forgotten && LineCatalog.holds(foreign.reference) && LineCatalog.summary("6B") != nil,
                   "a line handed over must be kept on disk, and found there another time: forgotten \(forgotten), \((try? FileManager.default.contentsOfDirectory(atPath: kept.path)) ?? [])")

            // The same line as another version of the game would have made it: the cab must not take it for
            // the control centre's, and must say why once, not ask for ever.
            var other = foreign
            other.rev = "0000000000000000"
            let asked = stub.lineRequests
            stub.run(other, package: Data("{\"format\":1,\"description\":".utf8) + PCCWire.encode(other) + Data(",\"source\":".utf8)
                     + (foreignPackage.range(of: Data(",\"source\":".utf8)).map { foreignPackage[$0.upperBound...].dropLast() } ?? Data()) + Data("}".utf8))
            follow(3) { client.state.line?.rev == other.rev && client.state.lineTrouble != nil }
            spin(0.6)
            expect(client.state.lineTrouble == .otherRevision(foreign.rev) && client.state.stage == .connected && stub.lineRequests == asked + 1,
                   "a line that this game builds to another revision must be refused, and asked for once: \(String(describing: client.state.lineTrouble)), \(stub.lineRequests - asked) requests")

            // A line it will not hand over, and then none at all.
            var ghost = foreign
            ghost.id = "9Z"
            ghost.name = "Ligne 9Z"
            stub.run(ghost)
            follow(3) { client.state.line?.id == "9Z" && client.state.lineTrouble != nil }
            expect(client.state.lineTrouble == .refused("noSuchLine") && client.state.otherLine == "Ligne 9Z",
                   "a line the control centre will not hand over must be told as such: \(String(describing: client.state.lineTrouble))")
        } else {
            expect(false, "the test could not make a line of its own from ligne 6")
        }
        stub.run(nil)
        follow(2) { client.state.line == nil }
        expect(client.state.stage == .connected && client.state.line == nil && client.state.lineTrouble == nil && client.state.otherLine == nil && client.connections == opened,
               "a control centre that is on no line must leave the cab connected and waiting: \(client.state.stage)")
        spin(2.2) { client.state.roundTrip != nil }
        expect((client.state.roundTrip ?? 9) < 1, "the cab must measure the round trip to the control centre: \(String(describing: client.state.roundTrip))")

        // A client that is let go of without being stopped must take its connection with it: left behind,
        // it would stay open to the control centre for good, a cab that never says who it is.
        let alreadyOpen = stub.open
        var dropped: CentreClient? = CentreClient(address: "127.0.0.1:\(stub.port)", cab: ("0C5A7E1D-21C4-4B0B-9B6E-C0FFEE000022", "essai"), line: description)
        dropped?.start()
        spin(2) { stub.open == alreadyOpen + 1 }
        let reached = stub.open == alreadyOpen + 1
        dropped = nil
        spin(2) { stub.open == alreadyOpen }
        expect(reached && stub.open == alreadyOpen,
               "a client that is let go of must close its connection: \(stub.open - alreadyOpen) left open, reached \(reached)")

        print(failures == 0 ? "  pcc mode ok: the trains and the movement authority are the control centre's, its silence brakes the train, its operator is obeyed; over a socket the cab signs in, reports, takes up again after a silence, and follows the control centre's line"
              : "  pcc mode: \(failures) failed")
        return failures
    }

    /// A line the game does not have, for the tests: its own ligne 6 under another name, with its first station
    /// renamed, as the package a control centre would hand over.
    static func foreignLine() -> (description: PCCWire.LineDescription, package: Data)? {
        guard let file = LineCatalog.sourceFile(of: "6"), var source = (try? JSONSerialization.jsonObject(with: file)) as? [String: Any] else { return nil }
        source["id"] = "6B"
        source["name"] = "Ligne 6 bis"
        if var stations = source["stations"] as? [[String: Any]], !stations.isEmpty {
            stations[0]["name"] = "Quai d'Essai"
            source["stations"] = stations
        }
        guard let data = try? JSONSerialization.data(withJSONObject: source), let read = try? JSONDecoder().decode(RealLineData.self, from: data) else { return nil }
        let built = Line.real(read).described()
        return (built, Data("{\"format\":1,\"description\":".utf8) + PCCWire.encode(built) + Data(",\"source\":".utf8) + data + Data("}".utf8))
    }

    /// The app itself in PCC mode, with the start panel up: the game must load the line the control centre is
    /// on, one it holds and then one it is handed; the line must then not be the player's to choose; and out
    /// of the mode the game must be back on the line the player last chose, with the line that was handed
    /// over given up.
    static func followCheck(game: Game) -> Int {
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("  PCC MODE FAILED: \(what)")
            }
        }
        let stub = CentreStub()
        guard stub.start() else {
            print("  PCC MODE FAILED: no socket could be opened on this Mac")
            return 1
        }
        defer { stub.stop() }
        let model = AppModel()
        let home = model.lineID
        game.load(line: home)
        model.attach(game, sound: false)
        // What is handed over is kept where the test can remove it, not where the app keeps it.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("cabine-follow-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        LineCatalog.cache = kept
        defer {
            game.connect(to: nil)
            LineCatalog.release()
            LineCatalog.cache = nil
            try? FileManager.default.removeItem(at: kept)
            game.load(line: home, again: true)
        }
        /// Lets time pass as the app's frames do: the sockets are served, the game is updated, and the model
        /// has its turn.
        func run(_ seconds: Double, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            var last = Date()
            while Date() < end && !done() {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.003))
                Thread.sleep(forTimeInterval: 0.002)
                let now = Date()
                let passed = now.timeIntervalSince(last)
                last = now
                stub.tick(passed)
                autoreleasepool { game.update(dt: min(passed, 0.05)) }
                model.tick(dt: passed)
            }
        }
        let other = home == "4" ? "6" : "4"
        stub.run(LineCatalog.line(other).described())
        game.connect(to: "127.0.0.1:\(stub.port)", cab: ("0C5A7E1D-21C4-4B0B-9B6E-C0FFEE000023", "essai 3"))
        run(5) { game.line.id == other && game.centre?.state.stage == .onLine }
        expect(model.lineID == other && game.line.id == other && game.centre?.state.stage == .onLine && model.lineIsTheCentres,
               "with the start panel up the game must load the control centre's line and be on it: the game is on ligne \(game.line.id), \(String(describing: game.centre?.state.stage))")
        model.selectLine(home, remember: false)
        expect(model.lineID == other && game.line.id == other, "in PCC mode the line must not be the player's to choose")
        if let made = foreignLine() {
            stub.run(made.description, package: made.package)
            run(6) { game.line.id == "6B" && game.centre?.state.stage == .onLine }
            expect(model.lineID == "6B" && game.line.stations.first?.name == "Quai d'Essai" && model.lineSummary.id == "6B"
                   && LineCatalog.offered.contains { $0.id == "6B" } && game.centre?.state.stage == .onLine && stub.lineRequests == 1,
                   "a line the control centre hands over must be the one the game then runs and the start panel offers: the game is on ligne \(game.line.id), \(String(describing: game.centre?.state.lineTrouble)), \(stub.lineRequests) requests")
            // A service on it starts as on any line, and its train is put in service with the control centre.
            model.direction = .forward
            model.startStation = 0
            game.startRun(direction: .forward, difficulty: .standard, startStation: 0, seed: 21)
            run(4) { game.centre?.state.stage == .inService }
            expect(game.session.supervised && game.centre?.state.stage == .inService && stub.joins.count == 1,
                   "a service on a line that was handed over must be put in service with the control centre: \(String(describing: game.centre?.state.stage)), \(stub.joins.count) joins")
            game.endRun()
        } else {
            expect(false, "the test could not make a line of its own from ligne 6")
        }
        game.connect(to: nil)
        run(2) { model.lineID == home && game.line.id == home }
        expect(model.lineID == home && game.line.id == home && !model.lineIsTheCentres && !LineCatalog.offered.contains { $0.id == "6B" },
               "out of PCC mode the game must be back on the line the player last chose, and the line that was handed over given up: the game is on ligne \(game.line.id)")
        print(failures == 0 ? "  pcc mode in the app ok: with the start panel up the game loads the control centre's line, one it holds and one it is handed, and goes back to the player's own out of the mode"
              : "  pcc mode in the app: \(failures) failed")
        return failures
    }

    /// `--pcc-test`: a service in PCC mode against a real control centre, at the pace of the clock, since
    /// that is the pace the control centre runs at. It fails if the control centre is not reached, does not
    /// take the line or the train, sends no picture or no authority, if the train is not under CBTC for
    /// nearly all of its run, comes nearer the train ahead than the margin, stops off its marks or is
    /// charged anything.
    @MainActor
    static func centreService(_ arguments: [String]) -> Int32 {
        var line = LineCatalog.line(lineID(arguments))
        if arguments.contains("--scripted") {
            // The self-test's group alone, against the control centre the test plays itself.
            return centreCheck(line: line) == 0 ? 0 : 1
        }
        let address = value("--pcc", in: arguments) ?? "127.0.0.1:\(PCCWire.port)"
        let direction: Direction = value("--dir", in: arguments) == "reverse" ? .reverse : .forward
        let start = value("--station", in: arguments).flatMap { Int($0) } ?? 0
        let mode: DrivingMode = value("--mode", in: arguments) == "1" ? .semiAutomatic : .automatic
        let wanted = value("--stops", in: arguments).flatMap { Int($0) }
        let limit = value("--limit", in: arguments).flatMap { Double($0) } ?? 3600
        let verbose = arguments.contains("--verbose")
        let seed = value("--seed", in: arguments).flatMap { UInt64($0) } ?? UInt64(Date().timeIntervalSince1970)
        var failures = 0
        func expect(_ condition: Bool, _ what: String) {
            if !condition {
                failures += 1
                print("PCC TEST FAILED: \(what)")
            }
        }
        let client = CentreClient(address: address, cab: ("0C5A7E1D-21C4-4B0B-9B6E-C0FFEE0000\(String(format: "%02d", Int(seed % 100)))", "Cabine --pcc-test"),
                                  line: line.described())
        client.start()
        defer { client.stop() }
        func serve(_ seconds: Double, until done: () -> Bool = { false }, each: (Double) -> Void = { _ in }) {
            let end = Date().addingTimeInterval(seconds)
            var last = Date()
            while Date() < end && !done() {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
                Thread.sleep(forTimeInterval: 0.004)
                let now = Date()
                each(now.timeIntervalSince(last))
                last = now
            }
        }
        // The line is the control centre's: the tool loads the one it is on, fetching it if the game does not
        // hold it.
        if let directory = value("--line-cache", in: arguments) { LineCatalog.cache = URL(fileURLWithPath: directory, isDirectory: true) }
        var fetched = false
        serve(12, until: { client.state.stage >= .onLine && client.state.pictures > 0 && client.state.rames > 0 }) { passed in
            client.update(dt: passed, session: nil)
            if client.state.fetchingLine { fetched = true }
            if let id = client.lineToLoad() {
                line = LineCatalog.line(id)
                client.use(line.described())
            }
        }
        guard client.state.stage >= .onLine else {
            let why: String
            if client.state.stage == .unreachable {
                why = client.lastError ?? "no answer"
            } else if let trouble = client.state.lineTrouble {
                why = "its line, \(client.state.line?.name ?? "?"), cannot be had: \(trouble)"
            } else if client.state.line == nil {
                why = "it is on no line"
            } else {
                why = client.lastError ?? "its line, \(client.state.line?.name ?? "?"), did not come"
            }
            print("PCC TEST FAILED: no service can be run with the control centre at \(client.host):\(client.port): \(why)")
            return 1
        }
        if let wanted = value("--line", in: arguments), wanted != line.id {
            print("PCC TEST FAILED: the control centre at \(client.host):\(client.port) is on Ligne \(line.designation), not Ligne \(wanted)")
            return 1
        }
        print("\(client.state.name) at \(client.host):\(client.port) is running Ligne \(line.designation)\(fetched ? ", which it handed over" : ""): \(client.state.rames) rames, \(client.state.cabs) of them cabs")

        var session = Session(line: line, direction: direction, difficulty: .standard, startStation: start, seed: seed, supervised: true)
        client.join(track: Line.track(for: direction), station: session.stationIndex, rame: session.systems.rame.number)
        var input = DriverInput()
        input.mode = mode
        let dt = 1.0 / 60.0
        var owed = 0.0, shown = 0.0
        var controlled = 0.0, since: Double?, nearest = Double.infinity, mostTrains = 0, joinedAt: Double?
        var lost = 0
        serve(limit, until: { session.finished || session.collided || (wanted.map { session.score.stops.count >= $0 } ?? false) }) { passed in
            session.centre = client.state
            for order in client.takeOrders() { session.receive(order) }
            owed += min(passed, 0.25)
            while owed >= dt {
                owed -= dt
                input.depart = false
                input.openRight = false
                input.closeDoors = false
                if mode == .semiAutomatic {
                    // The driver's share of the work under PA.
                    if session.doors.phase == .open && session.departureReady { input.closeDoors = true }
                    if session.doors.isClosed && session.train.isStopped && !session.autopilot {
                        if session.arrived && !session.servingStation { input.openRight = true } else { input.depart = true }
                    }
                } else if session.doors.isClosed && session.train.isStopped && !session.autopilot && !session.emergencyActive && session.underControl {
                    // Under CA the driver has one thing left to do: to hand the train back to the automatic
                    // driver after an emergency stop of the train's own equipment. (After one that the control
                    // centre's operator ordered the train takes itself again, and this presses nothing.)
                    input.depart = true
                }
                session.step(dt: dt, input: input, line: line)
                if session.underControl {
                    if since == nil { since = session.elapsed }
                    controlled += dt
                }
                if let ahead = session.traffic.trains.filter({ $0.body.tail > session.train.position }).map({ $0.body.tail - session.train.position }).min() {
                    nearest = min(nearest, ahead)
                }
                mostTrains = max(mostTrains, session.traffic.trains.count + session.oncoming.trains.count)
            }
            for event in session.events {
                if case let .message(text, _) = event, verbose { print(String(format: "  %6.1f s  %@", session.elapsed, text)) }
            }
            session.events.removeAll()
            if client.state.stage == .inService, joinedAt == nil { joinedAt = session.elapsed }
            if joinedAt != nil, client.state.stage < .inService { lost += 1 }
            client.update(dt: passed, session: session.finished ? nil : session, events: session.takeReports())
            shown += passed
            if verbose, shown >= 5 {
                shown = 0
                let room = session.authorityRoom.map { String(format: "%.0f m", $0) } ?? "none"
                print(String(format: "  %6.1f s  u %7.1f m  %4.1f km/h  %@  authority %@ (%@)  %d + %d trains  station %d",
                             session.elapsed, session.train.position, session.train.speed * 3.6, "\(client.state.stage)", room,
                             session.link.authority?.cause ?? "—", session.traffic.trains.count, session.oncoming.trains.count, session.stationIndex))
            }
        }
        client.leave(reason: session.finished ? "finished" : "ended")
        serve(0.5, each: { client.update(dt: $0, session: nil) })

        let ran = session.elapsed - (since ?? session.elapsed)
        let share = ran > 0 ? controlled / ran : 0
        let stops = session.score.stops
        print(String(format: "Ligne %@ %@ %@ from station %d: %.0f s, %d stops, score %d/%d, under CBTC %.1f %% of the time from %.1f s on, %d trains seen at most, nearest %.1f m behind the train ahead",
                     line.designation, direction == .forward ? "forward" : "reverse", mode.code, start, session.elapsed, stops.count, session.score.total, session.score.maximum,
                     share * 100, since ?? 0, mostTrains, nearest.isFinite ? nearest : 0))
        expect(joinedAt != nil, "the control centre never took the train in service: \(client.lastError ?? "no answer to join")")
        expect(since != nil && share > 0.97, "the train must be under CBTC, on the control centre's authority, for nearly all of its run: \(String(format: "%.1f", share * 100)) %")
        expect(mostTrains > 0, "the control centre sent no other train")
        expect(!session.collided && nearest >= CBTC.safetyMargin - 1, "the train came within \(String(format: "%.1f", nearest)) m of the train ahead")
        expect(!stops.isEmpty && stops.allSatisfy { abs($0.stopError) <= 0.6 }, "stops off their marks: \(stops.filter { abs($0.stopError) > 0.6 }.map { "\($0.station) \(String(format: "%+.2f", $0.stopError)) m" })")
        expect(session.score.penalties.isEmpty, "penalties: \(session.score.penalties.map(\.reason))")
        expect(lost == 0, "the cab was out of service with the control centre for \(lost) frames of its run")
        if let wanted { expect(stops.count >= wanted, "only \(stops.count) of \(wanted) stops were made in \(Int(limit)) s") }
        print(failures == 0 ? "PCC TEST PASSED" : "PCC TEST FAILED (\(failures))")
        return failures == 0 ? 0 : 1
    }
}
