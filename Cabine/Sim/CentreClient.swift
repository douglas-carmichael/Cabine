//
//  CentreClient.swift
//  Cabine
//
//  The cab's end of the wire to a real control centre (PCCWire.swift, Centre.swift). It dials the PCC,
//  says which line the game holds, fetches the PCC's line when the game does not hold it, puts the train
//  in service with it when a service starts, reports where the train is and what it is doing, and keeps
//  `state` up to date with what comes back: the line, the other trains, the movement authority, the
//  operator's orders. A connection that fails or falls silent is dialled again every two seconds.
//
//  The line is the control centre's. The client says which line the game must load to be on it
//  (`lineToLoad`), and the game says when it has (`use`).
//
//  Everything runs on the main actor: the connection is started on the main queue, so that what arrives
//  is handled between two frames, in the order it came.
//

import Foundation
import Network

@MainActor
final class CentreClient {
    /// Where the control centre is.
    let host: String
    let port: UInt16
    /// What the control centre has told the cab, as it stands.
    private(set) var state = Centre()
    /// Lines sent and received since the client was started, and connections opened.
    private(set) var sent = 0
    private(set) var received = 0
    private(set) var connections = 0
    /// The last thing that went wrong, in the wire's own words: for the tools.
    private(set) var lastError: String?

    private let cab: PCCWire.Hello.Cab
    private var line: PCCWire.LineDescription
    private var connection: NWConnection?
    /// Which connection is the present one: what an older one still has to say is ignored.
    private var generation = 0
    private var running = false
    private var buffer = Data()
    private var silence = 0.0
    /// Seconds the present connection has waited for the control centre to say hello.
    private var unanswered = 0.0
    private var redial = 0.0
    private var requests = 0
    /// The request that asked for the control centre's line, and the one that asked to enter service.
    private var lineRequest: String?
    private var joinRequest: String?
    /// Seconds until the line is next asked for, while it is wanted and has not come.
    private var lineClock = 0.0
    /// True while the game does not hold the control centre's line, and it is to be fetched.
    private var wantsLine = false
    /// The lines the control centre has handed over and the game has yet to take up, by id and revision.
    private var handed: [String: (package: PCCWire.LinePackage, raw: Data)] = [:]
    /// Seconds until the train is next asked into service: at once, then every two seconds for as long as
    /// no answer comes or the answer is no.
    private var joinClock = 0.0
    /// The service the cab wants its train in: asked for again after a reconnection.
    private var service: (track: Int, station: Int, rame: Int)?
    private var orders: [CentreOrder] = []
    private var positionClock = 0.0
    private var statusClock = 0.0
    private var sequence = 0
    private var statuses = 0
    private var lastStatus: PCCWire.Status?
    /// The cab's own health requests: when the next is due, their count, and when the last went.
    private var pingClock = 0.0
    private var pings = 0
    private var pingSent: (id: Int, at: Double)?
    private let started = ProcessInfo.processInfo.systemUptime

    /// Seconds between two reports of the train's position, between two of its state, between two attempts
    /// to reach a control centre that is not there, between two requests for a line that has not come, and
    /// between two health requests of the cab's own.
    static let positionPeriod = 0.2
    static let statusPeriod = 0.3
    static let redialPeriod = 2.0
    static let lineRequestPeriod = 5.0
    static let pingPeriod = 2.0
    /// How long the control centre may say nothing before it is taken to be gone, and how long after that
    /// it is dialled again, s: the wire's own figures, which a test may shorten.
    var patience = Centre.timeout
    var redialEvery = CentreClient.redialPeriod

    /// - Parameters:
    ///   - address: `host` or `host:port`; the port is the wire's own when it is left out.
    ///   - cab: this cab's lasting identity, and the name the control centre shows for it.
    ///   - line: the line the game holds.
    init(address: String, cab: (id: String, name: String), line: PCCWire.LineDescription) {
        let (host, port) = CentreClient.parse(address)
        self.host = host
        self.port = port
        self.cab = .init(id: cab.id, name: cab.name)
        self.line = line
        state.address = port == UInt16(PCCWire.port) ? host : "\(host):\(port)"
    }

    /// `host` and `port` of an address as it is typed: `pcc.local`, `192.168.1.20:5289`, `[::1]:5289`.
    static func parse(_ address: String) -> (host: String, port: UInt16) {
        let text = address.trimmingCharacters(in: .whitespaces)
        let fallback = UInt16(PCCWire.port)
        if text.hasPrefix("["), let close = text.firstIndex(of: "]") {
            let host = String(text[text.index(after: text.startIndex)..<close])
            let rest = text[text.index(after: close)...]
            return (host, rest.hasPrefix(":") ? UInt16(rest.dropFirst()) ?? fallback : fallback)
        }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2, let port = UInt16(parts[1]) { return (String(parts[0]), port) }
        return (text.isEmpty ? "127.0.0.1" : text, fallback)
    }

    /// A client that is let go of without being stopped takes its connection with it. A connection that
    /// has been started is kept by the system until it is cancelled: left to itself it would go on dialling,
    /// reach the control centre, and stay there saying nothing, as a second connection from this cab.
    isolated deinit {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
    }

    /// The seconds on this cab's own clock, which stamp what it sends.
    private var now: Double { ProcessInfo.processInfo.systemUptime - started }

    // MARK: Starting, stopping, and the line

    func start() {
        guard !running else { return }
        running = true
        open()
    }

    func stop() {
        running = false
        close()
    }

    /// The game holds another line now: the control centre is told, on the same connection, and answers
    /// whether that is the line it is on.
    func use(_ line: PCCWire.LineDescription) {
        guard line.reference != self.line.reference else { return }
        self.line = line
        service = nil
        joinRequest = nil
        if state.stage == .inService { state.stage = .onLine }
        guard connection != nil, state.stage >= .connected else { return }
        place(on: state.line, told: nil)
        send(hello)
    }

    /// The id of the line the game must load to be on the control centre's line: one it holds already, or
    /// one the control centre has just handed it, which is taken into the catalogue here. Nil while the game
    /// is on that line, while the control centre is on none, while the line is on its way, and when it
    /// cannot be had (`state.lineTrouble` says why). The caller loads the line and says so with `use`.
    func lineToLoad() -> String? {
        guard connection != nil, state.stage >= .connected, let theirs = state.line else { return nil }
        guard theirs.id != line.id || theirs.rev != line.rev else { return nil }
        guard state.lineTrouble == nil else { return nil }
        if LineCatalog.holds(theirs) {
            wantsLine = false
            state.fetchingLine = false
            return theirs.id
        }
        if let arrived = handed.removeValue(forKey: CentreClient.key(theirs)) {
            wantsLine = false
            state.fetchingLine = false
            do {
                try LineCatalog.adopt(arrived.package, raw: arrived.raw)
                return theirs.id
            } catch let refusal as LineCatalog.Refusal {
                switch refusal {
                case .notBuiltIn: state.lineTrouble = .notBuiltIn
                case .unusable: state.lineTrouble = .unusable
                case let .otherRevision(mine): state.lineTrouble = .otherRevision(mine)
                }
            } catch {
                state.lineTrouble = .unusable
            }
            lastError = "the line \(theirs.name) could not be taken up: \(String(describing: state.lineTrouble))"
            return nil
        }
        // It has to be fetched: `update` asks for it.
        wantsLine = true
        state.fetchingLine = true
        return nil
    }

    private static func key(_ line: PCCWire.LineReference) -> String { line.id + "\u{1F}" + line.rev }

    private var hello: PCCWire.Hello {
        PCCWire.Hello(appVersion: CentreClient.version, cab: cab, line: line.reference)
    }

    // MARK: A service

    /// Puts the cab's train in service with the control centre, where it stands, as soon as the cab is on
    /// the control centre's line; and again after a reconnection, for as long as the service lasts.
    func join(track: Int, station: Int, rame: Int) {
        service = (track, station, rame)
        joinRequest = nil
        joinClock = 0
    }

    /// The service is over.
    func leave(reason: String) {
        guard service != nil else { return }
        service = nil
        joinRequest = nil
        if state.stage == .inService {
            state.stage = .onLine
            send(PCCWire.Leave(id: request("v"), reason: reason))
        }
        state.authority = nil
        state.authorityAge = .infinity
    }

    /// Reports the train to the control centre, each kind of report when it is due, and takes time on.
    /// - Parameters:
    ///   - session: the service, if the cab's train is in one.
    ///   - events: what has happened in the cab since the last frame.
    func update(dt: Double, session: Session?, paused: Bool = false, events: [PCCWire.CabEvent] = []) {
        state.pictureAge += dt
        state.authorityAge += dt
        state.sent = sent
        state.received = received
        state.connections = connections
        state.lastError = lastError
        guard running else { return }
        if connection == nil {
            state.silence += dt
            redial -= dt
            if redial <= 0 { open() }
            return
        }
        silence += dt
        state.silence = silence
        unanswered = state.stage == .unreachable ? unanswered + dt : 0
        if silence > patience {
            // Nothing has come for too long: the control centre is taken to be gone.
            fail("silent for \(String(format: "%.1f", patience)) s")
            return
        }
        if unanswered > patience {
            // Whatever is at the other end has not said hello: it is not a control centre to be in service with.
            fail("no answer to hello in \(String(format: "%.1f", patience)) s")
            return
        }
        guard state.stage >= .connected else { return }
        // A health request of the cab's own, for the round trip.
        pingClock -= dt
        if pingClock <= 0 {
            pingClock = CentreClient.pingPeriod
            pings += 1
            pingSent = (pings, now)
            send(PCCWire.OwnPing(id: pings, tS: PCCWire.rounded(now)))
        }
        if wantsLine, state.stage == .connected {
            // The game does not hold the control centre's line: it is asked for, and again if it does not come.
            lineClock -= dt
            if lineRequest == nil || lineClock <= 0 {
                let id = request("l")
                lineRequest = id
                lineClock = CentreClient.lineRequestPeriod
                send(PCCWire.LineRequest(id: id, line: state.line))
            }
        }
        guard state.stage >= .onLine else { return }
        if let service, let session, state.stage == .onLine {
            // Ask to enter service, and ask again if no answer has come or the answer was no.
            joinClock -= dt
            if joinClock <= 0 {
                let id = request("j")
                joinRequest = id
                joinClock = redialEvery
                send(PCCWire.Join(id: id, track: service.track, uM: PCCWire.rounded(session.train.position), station: service.station, rame: service.rame))
            }
        }
        guard state.stage == .inService, let session else { return }
        for event in events { send(event) }
        positionClock -= dt
        if positionClock <= 0 {
            positionClock += CentreClient.positionPeriod
            if positionClock < 0 { positionClock = 0 }
            sequence += 1
            var position = session.wirePosition(sequence: sequence, time: now)
            // A game that is paused has a train that stands.
            if paused {
                position.speedMS = 0
                position.accelerationMS2 = 0
            }
            send(position)
        }
        statusClock -= dt
        var status = session.wireStatus(paused: paused)
        // What the train is doing is told when it is due, and at once when it changes.
        if statusClock <= 0 || status != lastStatus {
            statusClock = CentreClient.statusPeriod
            lastStatus = status
            statuses += 1
            status.seq = statuses
            status.tS = PCCWire.rounded(now)
            send(status)
        }
    }

    /// Hands over the operator's orders that have come since this was last asked.
    func takeOrders() -> [CentreOrder] {
        defer { orders.removeAll(keepingCapacity: true) }
        return orders
    }

    // MARK: The connection

    private func request(_ kind: String) -> String {
        requests += 1
        return "\(kind)\(requests)"
    }

    private func open() {
        guard running, connection == nil, let port = NWEndpoint.Port(rawValue: port) else { return }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: nil, tcp: tcp))
        generation += 1
        let token = generation
        self.connection = connection
        buffer.removeAll(keepingCapacity: true)
        silence = 0
        unanswered = 0
        connections += 1
        connection.stateUpdateHandler = { [weak self] state in
            // What matters of the state: that the connection is open, or that it will not be.
            let ready: Bool, failed: String?
            switch state {
            case .ready: (ready, failed) = (true, nil)
            case let .failed(error): (ready, failed) = (false, "\(error)")
            case let .waiting(error): (ready, failed) = (false, "\(error)")
            case .cancelled: (ready, failed) = (false, "closed")
            default: (ready, failed) = (false, nil)
            }
            MainActor.assumeIsolated {
                guard let self, token == self.generation else { return }
                if ready {
                    self.send(self.hello)
                    self.listen(token)
                } else if let failed {
                    self.fail(failed)
                }
            }
        }
        connection.start(queue: .main)
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private func close() {
        generation += 1
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        lineRequest = nil
        lineClock = 0
        wantsLine = false
        joinRequest = nil
        joinClock = 0
        pingClock = 0
        pingSent = nil
        // What is known of the connection outlives it: the page that shows the link says how long it has
        // been gone and why.
        var fresh = Centre()
        fresh.address = state.address
        fresh.sent = sent
        fresh.received = received
        fresh.connections = connections
        fresh.lastError = lastError
        fresh.silence = state.silence
        fresh.name = state.name
        state = fresh
    }

    /// The connection is no use: it is closed, and dialled again in a moment.
    private func fail(_ reason: String) {
        lastError = reason
        close()
        redial = redialEvery
    }

    private func listen(_ token: Int) {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, complete, error in
            let over = complete || error != nil
            MainActor.assumeIsolated {
                guard let self, token == self.generation else { return }
                if let data, !data.isEmpty { self.take(data) }
                guard token == self.generation else { return }
                if over { self.fail("closed by the control centre") } else { self.listen(token) }
            }
        }
    }

    private func send<T: Encodable>(_ message: T) {
        guard let connection else { return }
        var data = PCCWire.encode(message)
        data.append(0x0A)
        sent += 1
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    /// Takes what has arrived, a line at a time.
    private func take(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            var line = buffer[buffer.startIndex..<end]
            buffer.removeSubrange(buffer.startIndex...end)
            if line.last == 0x0D { line = line.dropLast() }
            guard !line.isEmpty else { continue }
            received += 1
            silence = 0
            if let message = PCCWire.Incoming(line: Data(line)) { handle(message) }
            if connection == nil { return }
        }
        if buffer.count > PCCWire.lineLimit { fail("a line longer than the wire allows") }
    }

    private func handle(_ message: PCCWire.Incoming) {
        switch message {
        case let .welcome(welcome):
            guard welcome.protocol == PCCWire.version else {
                fail("the control centre speaks version \(welcome.protocol) of the wire")
                redial = 30
                return
            }
            state.name = welcome.name ?? "PCC"
            place(on: welcome.line, told: welcome.onLine)
        case let .result(result):
            if let id = result.id, id == lineRequest {
                // The line was asked for, and will not come.
                lineRequest = nil
                if !result.ok {
                    lastError = result.message ?? result.error
                    wantsLine = false
                    state.fetchingLine = false
                    state.lineTrouble = .refused(result.error ?? "")
                }
            } else if let id = result.id, id == joinRequest {
                joinRequest = nil
                if result.ok {
                    state.stage = .inService
                    // The picture in hand was drawn before the train was in service, and may show the rame
                    // whose place it has taken: the next one is the first to count.
                    state.pictureAge = .infinity
                    positionClock = 0
                    statusClock = 0
                    lastStatus = nil
                } else {
                    lastError = result.message ?? result.error
                }
            } else if !result.ok, result.error == "notInService", state.stage == .inService {
                // The control centre no longer has the train in service: the cab said nothing for too long,
                // a game stopped for half a minute say, and its train was handed back to automation. It is
                // asked into service again, where it now is.
                lastError = result.message ?? result.error
                state.stage = .onLine
                state.authority = nil
                state.authorityAge = .infinity
                joinRequest = nil
                joinClock = 0
            }
        case let .line(push, raw):
            if push.id == lineRequest { lineRequest = nil }
            let arrived = push.package.description.reference
            handed[CentreClient.key(arrived)] = (push.package, raw)
            // It has come: it is not asked for again while the game takes it up.
            if let wanted = state.line, wanted.id == arrived.id, wanted.rev == arrived.rev { wantsLine = false }
            // One line is fetched at a time: an older one that was never taken up is let go.
            if handed.count > 2, let wanted = state.line { handed = handed.filter { $0.key == CentreClient.key(wanted) } }
        case let .notice(notice):
            switch notice.event {
            case "line": place(on: notice.line, told: nil)
            case "closing": state.closing = true
            default: break
            }
        case let .traffic(picture):
            state.trains = picture.trains
            state.pictures += 1
            state.pictureAge = 0
        case let .authority(authority):
            state.authority = authority
            state.authorityAge = 0
        case let .info(info):
            state.rames = info.rames ?? state.rames
            state.cabs = info.cabs ?? state.cabs
            state.numbers = info.numbers ?? state.numbers
            state.mode = info.mode ?? state.mode
            state.clockS = info.clockS ?? state.clockS
        case let .ping(ping):
            send(PCCWire.Pong(id: ping.id, tS: ping.tS ?? 0))
        case let .pong(pong):
            if let asked = pingSent, asked.id == pong.id {
                state.roundTrip = max(now - asked.at, 0)
                pingSent = nil
            }
        case let .command(command):
            let order: CentreOrder?
            switch (command.command, command.value) {
            case let ("emergencyBrake", .flag(applied)): order = .brake(applied)
            case let ("hold", .flag(held)): order = .hold(held)
            case let ("message", .text(text)): order = .message(text)
            case ("call", _): order = .call
            default: order = nil
            }
            if let order { orders.append(order) }
            send(PCCWire.Answer(id: command.id, ok: order != nil))
        case let .failure(failure):
            lastError = failure.message ?? failure.error
            if failure.error == "unsupportedProtocol" {
                // It does not speak this version of the wire, and will not in two seconds' time either.
                fail(lastError ?? failure.error)
                redial = 30
            }
        case .unknown:
            break
        }
    }

    /// Where the cab stands with the line the control centre is on: on it, when that is the line the game
    /// holds, to the revision; connected and no more, when it is another or none.
    /// - Parameter told: what the control centre itself says of it, when it has said.
    private func place(on theirs: PCCWire.LineReference?, told: Bool?) {
        if theirs != state.line {
            // Another line than it was on, or none: what was wrong with the last no longer holds.
            state.lineTrouble = nil
            state.fetchingLine = false
            wantsLine = false
            lineRequest = nil
        }
        state.line = theirs
        let same = theirs.map { $0.id == line.id && $0.rev == line.rev } ?? false
        if same, told ?? true {
            state.stage = max(state.stage, .onLine)
            state.otherLine = nil
        } else {
            // The control centre is on another line, or on none: the train cannot be in service with it.
            state.stage = .connected
            state.otherLine = same ? nil : theirs?.name
            state.trains = []
            state.pictures = 0
            state.authority = nil
            joinRequest = nil
            joinClock = 0
        }
    }
}
