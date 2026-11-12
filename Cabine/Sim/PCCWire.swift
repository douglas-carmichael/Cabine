//
//  PCCWire.swift
//  Cabine
//
//  What passes between a Cabine and a real control centre, when the game is connected to one: cabinePCC,
//  which then keeps the lines and hands the game the one it is running, runs the other trains of that line
//  and gives this one its movement authority. The wire is specified by the PCC, which is its server
//  (docs/cabine-link.md in its repository): one JSON object a line over TCP, a string `type` in every
//  object, units in the field names, optional fields left out, unknown fields and unknown kinds of message
//  ignored.
//
//  A position on it is `uM`, the metres the nose of a train has travelled along its track: the travel
//  distance of Session, on track 1 for a forward service and on track 2 for one in reverse.
//

import Foundation

enum PCCWire {
    static let version = 1
    /// The port a PCC listens on by preference: 5289, for the MP 89.
    static let port = 5289
    /// The longest line either end accepts, bytes.
    static let lineLimit = 1 << 20

    /// Metres to the millimetre, and other figures to a thousandth: what goes on the wire.
    static func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

    // MARK: The line

    /// Which line, and which revision of its geometry.
    struct LineReference: Codable, Sendable, Equatable {
        var id: String
        var rev: String
        var name: String
    }

    /// A line as a PCC needs it to run trains on it: its length, its stations, and for each track where
    /// trains stop, the speed limits and the beacons; with the figures of the stock and of the moving block,
    /// so that the PCC's rames drive as the game's own do.
    struct LineDescription: Codable, Sendable, Equatable {
        struct Train: Codable, Sendable, Equatable {
            var lengthM: Double
            var maxSpeedMS: Double
            var accelerationMS2: Double
            var serviceBrakeMS2: Double
            var emergencyBrakeMS2: Double
            var approachDecelMS2: Double
            var marginMS: Double
            var capacity: Int
        }

        struct MovingBlock: Codable, Sendable, Equatable {
            var safetyMarginM: Double
            var stoppingShortM: Double
            var horizonM: Double
            var departureRoomM: Double
            var uncertaintyBaseM: Double
            var uncertaintyPerM: Double
            var uncertaintyMaxM: Double
        }

        struct Dwell: Codable, Sendable, Equatable {
            var minS: Double
            var maxS: Double
            var terminusS: Double
            var doorsOpenS: Double
            var doorsCloseS: Double
            var departS: Double
        }

        struct StationName: Codable, Sendable, Equatable {
            var name: String
        }

        struct Zone: Codable, Sendable, Equatable {
            var fromM: Double
            var toM: Double
            var limitMS: Double
        }

        struct Track: Codable, Sendable, Equatable {
            var track: Int
            /// Where the nose rests at each station, in the order of travel.
            var stopsM: [Double]
            var zones: [Zone]
            var beaconsM: [Double]
        }

        var id: String
        var name: String
        var rev: String
        var lengthM: Double
        var colour: String
        var textColour: String
        var lineSpeedMS: Double
        var train: Train
        var cbtc: MovingBlock
        var dwell: Dwell
        var endBufferM: Double
        var stations: [StationName]
        var tracks: [Track]

        var reference: LineReference { LineReference(id: id, rev: rev, name: name) }
    }

    // MARK: What the cab sends

    struct Hello: Encodable, Sendable {
        struct Cab: Encodable, Sendable {
            var id: String
            var name: String
        }

        var type = "hello"
        var `protocol` = PCCWire.version
        var app = "Cabine"
        var appVersion: String
        var cab: Cab
        /// The line the game holds at that moment.
        var line: LineReference
    }

    /// Asks the control centre for a line of its library: the one it is on, when none is named.
    struct LineRequest: Encodable, Sendable {
        var type = "lineRequest"
        var id: String
        var line: LineReference?
    }

    struct Join: Encodable, Sendable {
        var type = "join"
        var id: String
        var track: Int
        var uM: Double
        var station: Int
        var rame: Int
    }

    struct Leave: Encodable, Sendable {
        var type = "leave"
        var id: String
        var reason: String
    }

    struct Position: Encodable, Sendable {
        var type = "position"
        var seq: Int
        var tS: Double
        var track: Int
        var uM: Double
        var speedMS: Double
        var accelerationMS2: Double
    }

    struct Status: Encodable, Sendable, Equatable {
        struct Doors: Encodable, Sendable, Equatable {
            var phase: String
            var side: String
            var open: Double
        }

        struct Brake: Encodable, Sendable, Equatable {
            var applied: Bool
            var cause: String?
        }

        struct Stop: Encodable, Sendable, Equatable {
            var index: Int
            var atPlatform: Bool
        }

        var type = "status"
        var seq = 0
        var tS = 0.0
        var mode: String
        var automatic: Bool
        var doors: Doors
        var emergencyBrake: Brake
        var passengers: Int
        var station: Stop
        var deviationS: Double
        var held: Bool
        var paused: Bool
        var underControl: Bool
    }

    /// Something that happens in the cab that the centre's operator should see.
    struct CabEvent: Encodable, Sendable, Equatable {
        var type = "event"
        var event: String
        var code: String?
        var text: String?
        var applied: Bool?
        var cause: String?
    }

    struct Pong: Encodable, Sendable {
        var type = "pong"
        var id: Int
        var tS: Double
    }

    /// A health request of the cab's own, which the PCC answers with a `pong` of the same `id`: it gives the
    /// cab the round trip.
    struct OwnPing: Encodable, Sendable {
        var type = "ping"
        var id: Int
        var tS: Double
    }

    /// The cab's answer to a `command`.
    struct Answer: Encodable, Sendable {
        var type = "result"
        var id: String?
        var ok: Bool
    }

    // MARK: What the PCC sends

    struct Welcome: Decodable, Sendable {
        struct Periods: Decodable, Sendable {
            var positionPeriodS: Double?
            var statusPeriodS: Double?
            var timeoutS: Double?
        }

        var `protocol`: Int
        var app: String?
        var name: String?
        var line: LineReference?
        var onLine: Bool?
        var link: Periods?
    }

    /// A line of the control centre's library: the description its engine runs on, and the line as this game
    /// builds it, which is the data of the game's own line files. A package with no source is a line the game
    /// has built in.
    struct LinePackage: Decodable, Sendable {
        var format: Int
        var description: LineDescription
        var source: RealLineData?
    }

    /// The control centre's answer to a request for a line.
    struct LinePush: Decodable, Sendable {
        var id: String?
        var package: LinePackage
    }

    struct Result: Decodable, Sendable {
        var id: String?
        var ok: Bool
        var error: String?
        var message: String?
        var rame: Int?
    }

    struct Picture: Decodable, Sendable {
        struct Train: Decodable, Sendable, Equatable {
            var rame: Int
            var kind: String?
            var name: String?
            var track: Int
            var uM: Double
            var speedMS: Double?
            var accelerationMS2: Double?
            var doors: Double?
            var phase: String?
            var station: Int?
            var lengthM: Double?
        }

        var tS: Double?
        var trains: [Train]
    }

    struct Authority: Decodable, Sendable, Equatable {
        var seq: Int?
        var track: Int
        var endM: Double
        var reason: String?
        var rame: Int?
        var gapM: Double?
        var validS: Double?
    }

    struct Info: Decodable, Sendable {
        var clockS: Double?
        var mode: String?
        var rames: Int?
        var cabs: Int?
        var numbers: [Int]?
    }

    struct Ping: Decodable, Sendable {
        var id: Int
        var tS: Double?
    }

    struct Command: Decodable, Sendable {
        /// What a command carries: nothing, a switch, or words.
        enum Value: Decodable, Sendable, Equatable {
            case flag(Bool)
            case text(String)
            case number(Double)

            init(from decoder: any Decoder) throws {
                let box = try decoder.singleValueContainer()
                if let flag = try? box.decode(Bool.self) {
                    self = .flag(flag)
                } else if let number = try? box.decode(Double.self) {
                    self = .number(number)
                } else {
                    self = .text(try box.decode(String.self))
                }
            }
        }

        var id: String?
        var command: String
        var value: Value?
    }

    struct Notice: Decodable, Sendable {
        var event: String
        var line: LineReference?
        var rame: Int?
        var name: String?
        var state: String?
        var inS: Double?
    }

    struct Failure: Decodable, Sendable {
        var error: String
        var message: String?
    }

    /// One line from the PCC, decoded. A kind of message this build does not know is `unknown`, and does no
    /// harm; a line that is not a message at all is nil.
    enum Incoming: Sendable {
        case welcome(Welcome)
        case result(Result)
        case traffic(Picture)
        case authority(Authority)
        case info(Info)
        case ping(Ping)
        case command(Command)
        case notice(Notice)
        case failure(Failure)
        /// A line of the control centre's library, with the message as it came, to be kept for another time.
        case line(LinePush, raw: Data)
        /// The answer to a health request of the cab's own.
        case pong(Ping)
        case unknown(String)

        private struct Envelope: Decodable {
            var type: String
        }

        init?(line: Data) {
            let decoder = JSONDecoder()
            guard let kind = (try? decoder.decode(Envelope.self, from: line))?.type else { return nil }
            func read<T: Decodable>(_ wrap: (T) -> Incoming) -> Incoming? {
                (try? decoder.decode(T.self, from: line)).map(wrap)
            }
            let message: Incoming?
            switch kind {
            case "hello": message = read(Incoming.welcome)
            case "result": message = read(Incoming.result)
            case "traffic": message = read(Incoming.traffic)
            case "authority": message = read(Incoming.authority)
            case "info": message = read(Incoming.info)
            case "ping": message = read(Incoming.ping)
            case "command": message = read(Incoming.command)
            case "event": message = read(Incoming.notice)
            case "error": message = read(Incoming.failure)
            case "line": message = (try? decoder.decode(LinePush.self, from: line)).map { .line($0, raw: line) }
            case "pong": message = read(Incoming.pong)
            default: message = .unknown(kind)
            }
            guard let message else { return nil }
            self = message
        }
    }

    /// One message as a line of the wire, without its line feed.
    static func encode<T: Encodable>(_ message: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(message)) ?? Data("{}".utf8)
    }
}

// MARK: - A line, as the PCC is told of it

extension Line {
    /// The track a service in this direction runs on, as the wire numbers them.
    static func track(for direction: Direction) -> Int { direction == .forward ? 1 : 2 }

    /// The line as a PCC needs it. Everything in it is what the game itself runs on: the stopping points,
    /// the speed limits and the signals' places are those of this `Line`, and the figures of the train, of
    /// the moving block and of a station stop are those the game's own traffic is driven with.
    func described() -> PCCWire.LineDescription {
        func hex(_ colour: UInt32) -> String { String(format: "%06X", colour & 0xFF_FFFF) }
        let r = PCCWire.rounded
        let tracks = Direction.allCases.map { direction in
            PCCWire.LineDescription.Track(
                track: Line.track(for: direction),
                stopsM: stations(in: direction).map { r(stopPosition($0, direction)) },
                zones: zones(in: direction).map { .init(fromM: r($0.entry), toM: r($0.exit), limitMS: r($0.limit)) },
                beaconsM: makeSignals(direction).map { r($0.position) })
        }
        var description = PCCWire.LineDescription(
            id: id, name: "Ligne " + designation, rev: "", lengthM: r(length),
            colour: hex(colour), textColour: hex(textColour), lineSpeedMS: r(lineSpeed),
            train: .init(lengthM: TrainSpec.length, maxSpeedMS: r(TrainSpec.maxSpeed), accelerationMS2: TrainSpec.maxAcceleration,
                         serviceBrakeMS2: TrainSpec.serviceBrake, emergencyBrakeMS2: TrainSpec.emergencyBrake,
                         approachDecelMS2: AutoDriver.approachDeceleration, marginMS: AutoDriver.margin, capacity: TrainSpec.capacity),
            cbtc: .init(safetyMarginM: CBTC.safetyMargin, stoppingShortM: CBTC.stoppingShort, horizonM: CBTC.horizon,
                        departureRoomM: CBTC.departureRoom, uncertaintyBaseM: CBTC.uncertainty(sinceBeacon: 0),
                        uncertaintyPerM: r(CBTC.uncertainty(sinceBeacon: 100) - CBTC.uncertainty(sinceBeacon: 0)) / 100,
                        uncertaintyMaxM: CBTC.uncertainty(sinceBeacon: 1_000_000)),
            dwell: .init(minS: Traffic.dwell.lowerBound, maxS: Traffic.dwell.upperBound, terminusS: Traffic.terminusDwell,
                         doorsOpenS: Traffic.doorsOpening, doorsCloseS: Traffic.doorsClosing, departS: Traffic.departing),
            endBufferM: Traffic.endBuffer,
            stations: stations.map { .init(name: $0.name) },
            tracks: tracks)
        description.rev = Line.revision(of: description)
        return description
    }

    /// The revision of a description: sixteen hexadecimal figures drawn from everything in it but the
    /// revision itself, so that two that differ anywhere differ here.
    static func revision(of description: PCCWire.LineDescription) -> String {
        var plain = description
        plain.rev = ""
        // FNV-1a, 64 bits.
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in PCCWire.encode(plain) {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(format: "%016llx", hash)
    }
}
