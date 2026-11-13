//
//  Session.swift
//  Cabine
//
//  One service run: the player's train, the rules it operates under (door interlocks, speed supervision,
//  signals, vigilance), the timetable, passengers and scoring.
//

import Foundation

enum Difficulty: Int, CaseIterable, Identifiable, Sendable {
    /// No automatic brake applications, and unsafe door openings are blocked; mistakes still cost points.
    case relaxed
    /// Speed supervision and signal protection apply the emergency brake.
    case standard
    /// Standard plus the driver vigilance device and a tighter timetable.
    case expert

    var id: Int { rawValue }
}

enum DoorSide: Sendable { case left, right }

enum DoorPhase: Sendable { case closed, opening, open, warning, closing }

struct DoorState: Sendable {
    var phase: DoorPhase = .closed
    var side: DoorSide = .right
    /// 0 closed … 1 fully open
    var progress: Double = 0
    var timer: Double = 0

    var isClosed: Bool { phase == .closed }
}

/// The passengers one station stop moves, car by car with the leading car first, and how many of them have
/// moved so far.
struct PassengerExchange: Sendable, Equatable {
    /// Those who are to get out of each car, and those who are to get in.
    var alighting: [Int]
    var boarding: [Int]
    /// Those who have.
    var alighted: [Int]
    var boarded: [Int]

    init(alighting: [Int] = [Int](repeating: 0, count: Rame.cars.count), boarding: [Int] = [Int](repeating: 0, count: Rame.cars.count)) {
        self.alighting = alighting
        self.boarding = boarding
        alighted = [Int](repeating: 0, count: alighting.count)
        boarded = [Int](repeating: 0, count: boarding.count)
    }

    /// Everyone the stop moves.
    var total: Int { alighting.reduce(0, +) + boarding.reduce(0, +) }
}

enum SoundCue: Sendable, Equatable {
    case doorBuzzer, doorOpen, doorClose, doorLocked
    case alarm, alarmStop, warningBeep, emergencyVent, brakeRelease
    case chime, departureBell
    case announce(String)
}

enum MessageStyle: Sendable { case info, success, warning, failure }

enum GameEvent: Sendable {
    case message(String, MessageStyle)
    case sound(SoundCue)
}

struct StopReport: Identifiable, Sendable {
    let id: Int
    let station: String
    /// Metres past (+) or short of (-) the mark.
    let stopError: Double
    /// Seconds late (+) or early (-) on arrival.
    let arrivalDelay: Double
    let accuracyPoints: Int
    let punctualityPoints: Int
    let comfortPoints: Int

    var total: Int { accuracyPoints + punctualityPoints + comfortPoints }
}

struct Penalty: Identifiable, Sendable {
    let id: Int
    let reason: String
    let points: Int
}

struct ScoreSheet: Sendable {
    var stops: [StopReport] = []
    var penalties: [Penalty] = []

    var total: Int { stops.reduce(0) { $0 + $1.total } - penalties.reduce(0) { $0 + $1.points } }
    var maximum: Int { stops.count * 300 }
}

/// Position of the CONDUITE selector on the desk.
enum DrivingMode: Int, Sendable, CaseIterable {
    /// CM, conduite manuelle: the driver drives.
    case manual
    /// PA, pilotage automatique: the train runs itself from one station to the next. The driver works the
    /// doors and gives each departure, as on lines that keep a driver in the cab.
    case semiAutomatic
    /// CA, conduite automatique: the train also works its own doors and departs on time, as on driverless lines.
    case automatic

    /// Legend engraved beside the selector and shown on the desk display.
    var code: String {
        switch self {
        case .manual: "CM"
        case .semiAutomatic: "PA"
        case .automatic: "CA"
        }
    }
}

/// What the driver is doing with the controls this step.
struct DriverInput: Sendable {
    var notch = 0
    /// -1 reverse, 0 neutral, +1 forward
    var reverser = 1
    var mode = DrivingMode.manual
    var emergency = false
    var horn = false
    var headlights = true
    var cabLight = false
    // Edges (true only on the step the button goes down)
    var vigilance = false
    var depart = false
    var openLeft = false
    var openRight = false
    var closeDoors = false
    /// Any deliberate control movement, used by the vigilance device.
    var activity = false
    /// The driver moved the traction and brake controller (true only on that step). While the automatic
    /// driver has the train it works the controller itself, so `notch` alone cannot say that the driver has
    /// taken hold of it.
    var controllerMoved = false
    /// The radio (edges): the call key, the key that acknowledges a written instruction, the emergency call
    /// key, and a coded report to send.
    var radioCall = false
    var radioAcknowledge = false
    var radioEmergency = false
    var report: PCCLink.Report?
    /// Putting the train into service: the service switch (where it stands) and the button that closes
    /// the line breakers (an edge).
    var serviceSwitch = true
    var breakers = false
    /// Where the DÉLESTAGE switch stands: true on 1, where the low-voltage load is shed so that the
    /// batteries last. It is on 0 in ordinary service.
    var loadShedding = false
}

struct EmergencyCause: OptionSet, Sendable {
    let rawValue: Int
    static let driver = EmergencyCause(rawValue: 1)
    static let signal = EmergencyCause(rawValue: 2)
    static let overspeed = EmergencyCause(rawValue: 4)
    static let vigilance = EmergencyCause(rawValue: 8)
    /// The train lost its movement authority on the move.
    static let communication = EmergencyCause(rawValue: 16)
    /// The train got above the braking curve to the end of its movement authority.
    static let endOfAuthority = EmergencyCause(rawValue: 32)
    /// The operator of a real control centre applied it (Centre.swift): it stays on until the operator lets it off.
    static let centre = EmergencyCause(rawValue: 64)
}

struct Session: Sendable {
    static let startClock = 8.0 * 3600 + 42 * 60        // 08:42:00
    static let scheduledDwell = 25.0
    static let platformTolerance = 3.5
    /// The selector must rest on CA this long before the train takes over, so turning it through CA does nothing.
    static let selectorSettle = 0.8
    /// Pause under CA between coming to rest at a platform and the doors opening.
    static let automaticDoorDelay = 0.8

    let direction: Direction
    let difficulty: Difficulty
    let stations: [Station]
    let stops: [Double]
    let platforms: [ClosedRange<Double>]
    /// Travel distance at which the track ends, beyond the last platform: where the last movement authority ends.
    let endOfTrack: Double

    private(set) var train: TrainBody
    private(set) var doors = DoorState()
    private(set) var traffic: Traffic
    private(set) var oncoming: Traffic
    private(set) var signalling: Signalling

    private(set) var elapsed = 0.0
    /// Index of the station the train is at, or will call at next.
    private(set) var stationIndex: Int
    /// True from the first door opening at a station until the train pulls away.
    private(set) var servingStation = false
    private(set) var arrived = false
    private var stoppedAtStation = false
    private(set) var timetable: [(arrival: Double, departure: Double)] = []
    private(set) var referenceSpeed: [Double] = []

    /// The passengers in each car, leading car first. They are whole people: each got in by one of that
    /// car's doors, or has walked through from the next car since.
    private(set) var carPassengers = [Int](repeating: 0, count: Rame.cars.count)
    /// Everyone aboard.
    var passengers: Int { carPassengers.reduce(0, +) }
    /// Those waiting on the platform of each station. People come onto it all the time, at the station's
    /// own rate, and a train that stops there takes them: the driver's, one by one as they board, or the one
    /// ahead. So a train close behind another finds few people, and a late one finds a crowd.
    private(set) var waiting: [Int] = []
    /// People a second who come to wait at each station, and the part of the next one that has come.
    private let gathering: [Double]
    private var gathered: [Double]
    /// The part of a person that the train ahead has taken aboard at each station.
    private var takenAhead: [Double]
    /// Those who came onto the platform after the stop in hand began: when each will have reached the doors.
    private var latecomers: [Double] = []
    /// When the service ahead next clears each platform. The driver's train is one of a service: the train
    /// before it keeps to the timetable one usual gap ahead, and others run before that one at the same
    /// interval, each taking whoever is waiting. Only the nearest of them are run as trains (`traffic`); the
    /// rest are these times. The last of them has gone from a platform long before the driver's train can
    /// be seen from it, so a train that keeps time finds the usual number there, and a late one more.
    /// (.infinity: no more to come.)
    private var clearedAt: [Double] = []
    /// A platform gathers its usual number of people in this many seconds: about what a train of this
    /// service runs behind the one ahead by, which is also about the interval between trains at a busy
    /// hour. (An estimate, like the usual numbers themselves: together they leave a train that keeps its
    /// place about a third full.)
    static let usualGap = 105.0
    /// Seconds from coming onto the platform to stepping into a train that stands there.
    static let latecomerWalk = 6.0
    /// People a second through the fifteen doorways of a train.
    static let doorwayFlow = 6.0
    /// No platform holds more than this.
    static let platformCrowd = 180
    /// What the station stop in hand moves, car by car, and how much of it has moved.
    private(set) var exchange = PassengerExchange()
    private(set) var boarding = 0.0
    private var boardingDuration = 12.0
    private var leftBehindCharged = false
    /// Seconds since a passenger last walked from one car to the next.
    private var strollClock = 0.0
    /// What the service was drawn from.
    let seed: UInt64

    /// The steps of putting a stabled train into service, in order: what the driver does, or waits for.
    /// The order is that of any train of this kind (wake it, give it the line, see that nothing of its
    /// load is shed, wait for its air, prove its brakes and its vigilance device, raise the control
    /// centre); the RATP's own procedure for the MP 89 is not published, and this is not it.
    enum Preparation: Int, CaseIterable, Sendable {
        /// The train is stabled, on its batteries: the driver turns the service switch.
        case asleep
        /// The lamps are tested and the train's computers and displays start.
        case starting
        /// The driver closes the line breakers.
        case breakers
        /// The driver sees that the DÉLESTAGE switch is on 0, and turns it back if it is not: with the
        /// converters running nothing of the low-voltage load is to stay shed.
        case loadShedding
        /// The converters have started, and the compressors fill the main pipe.
        case charging
        /// The driver applies the full service brake, sees the cylinders fill, and lets it off.
        case brakeTest
        /// The driver presses VIGILANCE.
        case vigilanceTest
        /// The driver calls the control centre, which answers.
        case radioCheck
        /// The driver sets the reverser forward and opens the doors to the platform: the service begins.
        case departure
    }

    /// The step of putting the train into service that is in hand; nil for a train that is in service.
    private(set) var preparation: Preparation?
    /// Seconds the step in hand has taken so far.
    private(set) var preparationClock = 0.0
    private(set) var brakeProved = false
    /// The main pipe must hold this much before the brakes are tested, bar.
    static let workingPressure = 7.0
    /// Seconds the train's computers take to start.
    static let startingTime = 8.0
    /// Seconds the check that the load is not shed takes, with the switch found where it should be.
    static let sheddingCheck = 2.0
    /// Bar in the brake cylinders from which the brake counts as on, for the brake test: a little under
    /// what the full service brake gives an empty train, which the cylinders take a second and a half to
    /// reach. And the bar under which it counts as off.
    static let appliedPressure = Rame.serviceCylinder.empty - 0.15
    static let releasedPressure = 0.3

    /// What the brake test is waiting for, in order.
    enum BrakeTestStage: Sendable {
        /// The controller is to be pulled back to the full service brake.
        case apply
        /// It is there, and is to be held there: the cylinders are filling, and have not yet been seen
        /// to hold `appliedPressure`.
        case hold
        /// The brake has been seen to come on: the controller is to be returned to 0.
        case release
        /// It is at 0: the cylinders are emptying.
        case emptying
    }

    /// What the brake test is waiting for with the controller in `notch`; nil when the brake test is not
    /// the step in hand. The check-list says it, so that a driver who lets the brake off too soon, or
    /// leaves the controller short of F5 or away from 0, is told what is still wanted.
    func brakeTestStage(notch: Int) -> BrakeTestStage? {
        guard preparation == .brakeTest else { return nil }
        if !brakeProved { return notch <= -5 ? .hold : .apply }
        return notch == 0 ? .emptying : .release
    }

    /// True while the train runs under CBTC: it holds a movement authority, and that, not the lineside
    /// signals, is what it runs on (CBTC.swift).
    var underControl: Bool { link.hasAuthority && preparation == nil }
    private var wasUnderControl = false
    /// Under CBTC: metres from the nose to the end of the movement authority, and the speed in m/s above
    /// which the train's equipment would brake it there. (Far from the end that is more than any limit:
    /// the cab only shows it where it is the lower of the two.)
    private(set) var authorityRoom: Double?
    private(set) var permittedSpeed: Double?
    /// True while a driver is above the curve on which the equipment warns of the end of the authority.
    private(set) var curveWarning = false
    /// Where the automatic driver takes the end of the authority to be: it follows the real one smoothly
    /// as that moves away, and is never beyond it.
    private var followedEnd = 0.0

    /// True while the automatic driver has the train (PA between stations, CA throughout).
    private(set) var autopilot = false
    /// What the automatic driver asks of the train while it has it, +1 full power … -1 full service brake:
    /// the controller on the desk follows it.
    private(set) var automaticCommand: Double?
    /// True while the automatic driver is bringing the train to a stand because the movement authority it
    /// was running on has gone. It does not drop a train that is moving: nobody would be driving it, and
    /// under Relaxed rules nothing else brakes it. It lets go once the train is at a stand, as it does
    /// after an emergency brake application, even if the authority has come back by then.
    private(set) var haltingForAuthority = false
    /// Under CA: the driver has taken control back, and DÉPART hands it to the train again.
    private(set) var takenOver = false
    private var selectedMode = DrivingMode.manual
    /// Seconds the CONDUITE selector has rested in its present position.
    private var selectorTime = 0.0
    /// Under CA: the reason the train cannot take over yet has been shown to the driver.
    private var obstacleAnnounced = false
    /// Seconds the train has stood at a platform under CA with its doors still closed.
    private var standingTime = 0.0
    private(set) var emergencyCauses: EmergencyCause = []
    private(set) var overspeed = false
    private(set) var vigilanceAlarm = false
    private var vigilanceTimer = 0.0
    private var tripResetTimer = 0.0
    private var alarmTimer = 0.0
    private var passedSignalIndex: Int?
    private var lastPowerTime = -10.0
    private var fullBrakeNoted = false

    /// Everything under the floor: traction chains, brakes, air, doors, auxiliaries, tyres, energy.
    private(set) var systems: TrainSystems
    /// The rame's link to the control centre: its radio, and what it exchanges with the wayside.
    private(set) var link: PCCLink
    /// True for a service whose other trains and movement authority come from a real control centre
    /// (Centre.swift), in place of the game's own traffic.
    let supervised: Bool
    /// That control centre as it stands: `Game` sets it before the steps of each frame. Nil when there is
    /// none, or none any more.
    var centre: Centre?
    /// What has happened in the cab that the control centre's operator should see, until it is sent.
    private(set) var reports: [PCCWire.CabEvent] = []
    private var reportedBrake = false
    /// What that emergency brake application was put down to, while it lasts.
    private var reportedCause: String?

    // Comfort tracking for the current run between stations
    private var harshEvents = 0
    private var emergencyUsed = false

    private(set) var score = ScoreSheet()
    private(set) var finished = false
    private(set) var collided = false
    private var penaltyCounter = 0
    var events: [GameEvent] = []

    /// - Parameters:
    ///   - incidents: how often something goes wrong with the link to the control centre.
    ///   - prepare: true for a service that begins with the train stabled, for the driver to put into service.
    ///   - supervised: true for a service that takes its other trains and its movement authority from a real
    ///     control centre: it begins with no train but its own, and is told of the others.
    init(line: Line, direction: Direction, difficulty: Difficulty, startStation: Int = 0, seed: UInt64 = 21,
         incidents: PCCLink.Incidents = .none, prepare: Bool = false, supervised: Bool = false) {
        self.direction = direction
        self.difficulty = difficulty
        self.seed = seed
        self.supervised = supervised
        stations = line.stations(in: direction)
        stops = stations.map { line.stopPosition($0, direction) }
        platforms = stations.map { line.platform($0, direction) }
        endOfTrack = max((platforms.last?.upperBound ?? 0) + 20, line.length - 15)
        let start = min(max(startStation, 0), stations.count - 2)
        stationIndex = start
        train = TrainBody(position: stops[start])
        signalling = Signalling(line: line, direction: direction)
        systems = TrainSystems(substations: line.substations, clock: Session.startClock, seed: seed,
                               rame: RameIdentity(seed: seed, direction: direction))
        link = PCCLink(stops: stops, line: line.designation, rame: systems.rame.number, seed: seed, revision: line.described().rev)
        link.incidents = incidents

        // Trains ahead on the same track, and a steady flow coming the other way.
        var ahead = Traffic(line: line, direction: direction, seed: seed)
        var other = Traffic(line: line, direction: direction.opposite, seed: seed &+ 99, headway: supervised ? nil : 150)
        if !supervised {
            if start + 1 < stations.count - 1 { ahead.addTrain(atStation: start + 1, dwell: 46) }
            if start + 4 < stations.count { ahead.addTrain(atStation: start + 4, dwell: 22) }
            for k in stride(from: 1, to: stations.count - 1, by: 2) { other.addTrain(atStation: k, dwell: Double(6 + (k * 7) % 18)) }
        }
        traffic = ahead
        oncoming = other

        // Waiting passengers: each station has its usual number, which is who has gathered there when a train
        // comes in step with the one ahead. Nobody waits at the terminus. The train ahead stands at the next
        // platform with its doors open, and most of those who were waiting there are aboard it already.
        var random = SeededRandom(seed &+ 7)
        let terminus = stations.count - 1
        let usual = (0...terminus).map { $0 == terminus ? 0 : 18 + random.int(70) }
        gathering = usual.map { Double($0) / Session.usualGap }
        gathered = [Double](repeating: 0, count: usual.count)
        takenAhead = gathered
        waiting = usual
        if start + 1 < stations.count - 1 { waiting[start + 1] = usual[start + 1] / 4 }

        buildTimetable(line: line, start: start)
        // Further down the line the service ahead is still to call: each platform holds those who have come
        // since the last train left it.
        clearedAt = stations.indices.map { i in
            let last = timetable[i].arrival - Session.usualGap
            return i <= start + 1 || last < 0 ? .infinity : last - (last / Session.usualGap).rounded(.down) * Session.usualGap
        }
        for i in waiting.indices where clearedAt[i].isFinite {
            waiting[i] = Int(gathering[i] * (Session.usualGap - clearedAt[i]))
        }

        if prepare {
            // The run begins with the train stabled at the platform, its doors shut: the driver puts it
            // into service, and the people on the platform get in when the doors are opened to them.
            preparation = .asleep
            arrived = true
            systems.stable()
            link.asleep = true
        } else {
            // The run begins at a platform with the doors open and boarding under way: whoever was waiting
            // there is getting in, and a fifth of them are aboard already.
            doors.phase = .open
            doors.progress = 1
            doors.side = .right
            servingStation = true
            arrived = true
            exchange = PassengerExchange(alighting: [Int](repeating: 0, count: Rame.cars.count),
                                         boarding: Session.share(waiting[start], weights: boardingShares(station: start), room: Session.room(in: carPassengers)))
            boarding = 0.2
            boardingDuration = 14
            exchangePassengers()
        }
        elapsed = 0
        signalling.update(occupied: traffic.occupied + [train.tail...train.position])
    }

    // MARK: Putting into service

    /// How far the train has been put into service, for its technical model.
    private var power: TrainSystems.Power {
        guard let preparation else { return .live }
        return preparation == .asleep ? .asleep : (preparation.rawValue <= Preparation.breakers.rawValue ? .battery : .live)
    }

    /// Carries the step of putting the train into service that is in hand: each is done by the driver, or
    /// by waiting, and when it is done it goes in the journal and the next begins.
    private mutating func prepare(dt: Double, input: DriverInput) {
        guard let step = preparation else { return }
        preparationClock += dt
        var done = false
        switch step {
        case .asleep:
            done = input.serviceSwitch
        case .starting:
            // Turning the switch back puts the train to sleep again.
            if !input.serviceSwitch {
                preparation = .asleep
                preparationClock = 0
                link.asleep = true
                return
            }
            done = preparationClock >= Session.startingTime
            // The radios start with the rest: the train looks for the network from here on.
            if done { link.asleep = false }
        case .breakers:
            done = input.breakers
        case .loadShedding:
            // A check of where the switch stands, which takes a moment; it waits for a switch that is on 1.
            done = !input.loadShedding && preparationClock >= Session.sheddingCheck
        case .charging:
            done = systems.air.mainReservoir >= Session.workingPressure
        case .brakeTest:
            // The brake must be seen to come on, and then to go off: the cylinders of a train that is not
            // yet in service are empty but for what the driver asks, so they fall to nothing. It is the
            // controller that is tested: the emergency brake button fills the cylinders and proves nothing.
            if input.notch <= -5 && systems.cabCylinder >= Session.appliedPressure { brakeProved = true }
            done = brakeProved && input.notch == 0 && systems.cabCylinder < Session.releasedPressure
        case .vigilanceTest:
            done = input.vigilance
        case .radioCheck:
            // Done when the control centre has answered (`heard`).
            break
        case .departure:
            // Done when the doors are opened to the platform (`openDoors`).
            break
        }
        if done { finish(step) }
    }

    /// A step of putting the train into service is done: the next begins.
    private mutating func finish(_ step: Preparation) {
        systems.record(.prepared(step))
        preparationClock = 0
        preparation = Preparation(rawValue: step.rawValue + 1)
        events.append(.sound(.chime))
    }

    /// The doors are opened to the platform for the first time: the train is in service. Boarding begins as
    /// it does at the start of any other service, and the timetable starts from here.
    private mutating func enterService() {
        preparation = nil
        let late = elapsed
        timetable = timetable.map { (arrival: $0.arrival + late, departure: $0.departure + late) }
        clearedAt = clearedAt.map { $0 + late }
        servingStation = true
        arrived = true
        exchange = PassengerExchange(alighting: [Int](repeating: 0, count: Rame.cars.count),
                                     boarding: Session.share(waiting[stationIndex], weights: boardingShares(station: stationIndex), room: Session.room(in: carPassengers)))
        boarding = 0
        boardingDuration = 14
        latecomers = []
        say("The train is in service: passengers are boarding", .success)
    }

    // MARK: Passengers

    /// How those waiting at a station share themselves between the cars: most of them near the way in, which
    /// opens beside the fourth car at every platform, the fewest at the head of the train, and never in quite
    /// the same way at two stations.
    func boardingShares(station index: Int) -> [Double] {
        var random = SeededRandom(seed &* 31 &+ UInt64(index) &* 7_919 &+ 5)
        let wayIn = Station.boxLength - Line.stopSetback - Station.wayOut
        let drawn = Rame.cars.indices.map { car in
            let middle = (Double(car) + 0.5) * TrainSpec.carLength
            return (0.6 + exp(-abs(middle - wayIn) / 22)) * random.rangeDouble(0.8, 1.2)
        }
        let sum = drawn.reduce(0, +)
        return drawn.map { $0 / sum }
    }

    /// Room left in each car for those getting in: a car by the way in fills beyond its nominal places before
    /// people walk further along.
    static func room(in cars: [Int]) -> [Int] {
        zip(Rame.cars, cars).map { max(0, Int(Double($0.capacity) * 1.2) - $1) }
    }

    /// Shares `count` whole people out in proportion to `weights`, no share above its `room`: what one cannot
    /// take goes to the others. Fractions are settled by largest remainder, so the shares add up to `count`
    /// whenever there is room for them all.
    static func share(_ count: Int, weights: [Double], room: [Int]) -> [Int] {
        var shares = [Int](repeating: 0, count: weights.count)
        var left = count
        var open = weights.indices.filter { room[$0] > 0 && weights[$0] > 0 }
        while left > 0 && !open.isEmpty {
            let sum = open.reduce(0.0) { $0 + weights[$1] }
            var remainders: [(index: Int, part: Double)] = []
            var given = 0
            for i in open {
                let exact = Double(left) * weights[i] / sum
                let whole = min(Int(exact), room[i] - shares[i])
                shares[i] += whole
                given += whole
                remainders.append((i, exact - Double(whole)))
            }
            left -= given
            remainders.sort { $0.part != $1.part ? $0.part > $1.part : $0.index < $1.index }
            for (i, _) in remainders where left > 0 && shares[i] < room[i] {
                shares[i] += 1
                left -= 1
                given += 1
            }
            open = open.filter { shares[$0] < room[$0] }
            if given == 0 { break }
        }
        return shares
    }

    /// Moves the passengers the stop has got to so far: those getting out go first, through the first half
    /// of it, and those getting in follow from a third of the way through, as the doorways clear. The last
    /// is in a little before the stop is over, so that nobody is still stepping in as the doors close. Each
    /// one who gets in leaves the platform.
    private mutating func exchangePassengers() {
        let leaving = exchange.alighting.contains { $0 > 0 }
        let out = leaving ? min(1, boarding / 0.45) : 1
        let into = leaving ? max(0, min(1, (boarding - 0.3) / 0.6)) : min(1, boarding / 0.9)
        for car in carPassengers.indices {
            let alighted = Int((Double(exchange.alighting[car]) * out + 1e-9).rounded(.down))
            if alighted > exchange.alighted[car] {
                carPassengers[car] -= alighted - exchange.alighted[car]
                exchange.alighted[car] = alighted
            }
            let boarded = Int((Double(exchange.boarding[car]) * into + 1e-9).rounded(.down))
            if boarded > exchange.boarded[car] {
                let joining = boarded - exchange.boarded[car]
                carPassengers[car] += joining
                if stationIndex < waiting.count { waiting[stationIndex] = max(0, waiting[stationIndex] - joining) }
                exchange.boarded[car] = boarded
            }
        }
    }

    /// People come onto every platform all the time. The service ahead takes whoever is there as it calls
    /// (`clearedAt`), and so does a train ahead that stands at a platform with its doors open. Those who
    /// come while the driver's own train stands at theirs make for its doors (`boardLatecomers`).
    private mutating func gather(dt: Double) {
        for i in waiting.indices where elapsed >= clearedAt[i] {
            waiting[i] = 0
            gathered[i] = 0
            let next = clearedAt[i] + Session.usualGap
            clearedAt[i] = next < timetable[i].arrival - Session.usualGap + 1 ? next : .infinity
        }
        for i in waiting.indices where gathering[i] > 0 {
            gathered[i] += gathering[i] * dt
            let came = min(Int(gathered[i]), max(0, Session.platformCrowd - waiting[i]))
            gathered[i] -= Double(Int(gathered[i]))
            guard came > 0 else { continue }
            waiting[i] += came
            if servingStation && i == stationIndex && doors.phase == .open {
                latecomers.append(contentsOf: [Double](repeating: elapsed + Session.latecomerWalk, count: came))
            }
        }
        for other in traffic.trains where other.phase == .dwelling && other.doors > 0.6 && waiting.indices.contains(other.stationIndex) {
            let i = other.stationIndex
            takenAhead[i] += Session.doorwayFlow * dt
            let whole = Int(takenAhead[i])
            takenAhead[i] -= Double(whole)
            waiting[i] = max(0, waiting[i] - whole)
        }
    }

    /// Those who came onto the platform after the stop began get in as they reach the doors, for as long as
    /// the doors stand open and there is room: by the car with room that most people board by.
    private mutating func boardLatecomers() {
        while let due = latecomers.first, due <= elapsed {
            latecomers.removeFirst()
            let toCome = zip(exchange.boarding, exchange.boarded).map { $0 - $1 }
            guard waiting[stationIndex] > toCome.reduce(0, +) else { continue }
            let room = zip(Session.room(in: carPassengers), toCome).map { max(0, $0 - $1) }
            guard let car = Session.share(1, weights: boardingShares(station: stationIndex), room: room).firstIndex(of: 1) else { continue }
            carPassengers[car] += 1
            waiting[stationIndex] -= 1
            exchange.boarding[car] += 1
            exchange.boarded[car] += 1
        }
    }

    /// On the move, now and then, someone in a crowded car walks through to the next one if it has more
    /// room: the gangways are open from end to end.
    private mutating func stroll(dt: Double) {
        guard doors.isClosed, abs(train.speed) > 2 else { return }
        strollClock += dt
        guard strollClock >= 3 else { return }
        strollClock = 0
        var best: (from: Int, to: Int, gap: Double)?
        for car in 0..<(carPassengers.count - 1) {
            let a = Double(carPassengers[car]) / Double(Rame.cars[car].capacity)
            let b = Double(carPassengers[car + 1]) / Double(Rame.cars[car + 1].capacity)
            let gap = abs(a - b)
            if gap > (best?.gap ?? 0.12) { best = a > b ? (car, car + 1, gap) : (car + 1, car, gap) }
        }
        if let best, carPassengers[best.from] > 0 {
            carPassengers[best.from] -= 1
            carPassengers[best.to] += 1
        }
    }

    /// Scheduled times from reference runs made by the automatic driver under clear signals.
    private mutating func buildTimetable(line: Line, start: Int) {
        let margin = difficulty == .expert ? 1.06 : 1.14
        timetable = Array(repeating: (arrival: 0.0, departure: 0.0), count: stations.count)
        referenceSpeed = [Double](repeating: 8, count: stations.count)
        var t = 28.0
        timetable[start] = (arrival: 0, departure: t)
        let dir = direction
        for k in start..<(stations.count - 1) {
            var body = TrainBody(position: stops[k])
            var time = 0.0
            let dt = 0.1
            while time < 400 {
                let u = body.position
                let command = line.automaticCommand(speed: body.speed, at: u, direction: dir, stopAt: stops[k + 1])
                body.step(dt: dt, command: command, emergencyBrake: false, grade: { line.grade(u: $0, direction: dir) },
                          curvature: { line.curvature(u: $0, direction: dir) })
                time += dt
                if body.isStopped && stops[k + 1] - body.position < 1 && time > 5 { break }
            }
            let run = time * margin + 3
            referenceSpeed[k] = (stops[k + 1] - stops[k]) / run
            let arrival = t + run
            t = arrival + Session.scheduledDwell
            timetable[k + 1] = (arrival: arrival, departure: t)
        }
    }

    // MARK: Derived state

    var isLastStation: Bool { stationIndex >= stations.count - 1 }
    var currentStation: Station { stations[min(stationIndex, stations.count - 1)] }
    var distanceToStop: Double { stops[min(stationIndex, stops.count - 1)] - train.position }
    var clock: Double { Session.startClock + elapsed }
    var emergencyActive: Bool { !emergencyCauses.isEmpty }

    // What the cab's instruments read.
    /// Main reservoir pipe (CP on the duplex gauge), bar.
    var mainReservoir: Double { systems.air.mainReservoir }
    /// Brake cylinders of the leading car (CF), bar.
    var brakeCylinder: Double { systems.cabCylinder }
    /// Traction current of the leading motor car, A: negative while its motors brake.
    var current: Double { systems.cabCurrent }
    var compressorRunning: Bool { systems.compressorRunning }

    /// True when the whole train is alongside the platform of the station it is serving.
    var berthed: Bool {
        guard stationIndex < platforms.count else { return false }
        let p = platforms[stationIndex]
        return train.position <= p.upperBound + 0.5 && train.tail >= p.lowerBound - 0.5
    }

    /// True when the train is within tolerance of the stop marker of the station it is due to serve, with the whole
    /// train alongside the platform: where the doors may safely be opened.
    private var atPlatform: Bool {
        stationIndex < stops.count && abs(distanceToStop) <= Session.platformTolerance && berthed
    }

    var departureReady: Bool {
        servingStation && !isLastStation && boarding >= 1 && elapsed >= timetable[stationIndex].departure - 4
    }

    /// True when the train may not leave the platform it is standing at: under CBTC, when its movement
    /// authority leaves it too little room ahead; on the signals, when the starting signal shows danger.
    private var departureBarred: Bool {
        if underControl, let authority = link.authority { return authority.end - train.position < CBTC.departureRoom }
        guard let next = signalling.next(after: train.position) else { return false }
        return next.spec.kind == .exit && next.aspect == .red
    }

    /// Under CA the train leaves a platform once its doors are locked, the timetable lets it go and the
    /// way ahead is open to it.
    private var automaticDepartureDue: Bool {
        doors.isClosed && !isLastStation && elapsed >= timetable[stationIndex].departure && !departureBarred
    }

    /// True while the train, driving itself under CA, is kept at a platform because its movement authority
    /// leaves it too little room ahead. (The automatic driver only has a train that holds an authority, so
    /// it is never the starting signal that keeps it.)
    var heldAtPlatform: Bool {
        autopilot && selectedMode == .automatic && departureReady && departureBarred
    }

    /// Seconds late (+) or early (-) against the timetable, projected to the next arrival while running.
    var scheduleDeviation: Double {
        guard stationIndex < timetable.count else { return 0 }
        if servingStation || (arrived && train.isStopped) {
            return elapsed - timetable[stationIndex].departure
        }
        let previous = max(stationIndex - 1, 0)
        let remaining = max(distanceToStop, 0) / max(referenceSpeed[previous], 1)
        return elapsed + remaining - timetable[stationIndex].arrival
    }

    func speedLimit(line: Line) -> Double {
        line.speedLimit(head: train.position, direction: direction)
    }

    // MARK: Step

    private mutating func penalise(_ reason: LocalizedStringResource, _ points: Int) {
        penaltyCounter += 1
        score.penalties.append(Penalty(id: penaltyCounter, reason: String(localized: reason), points: points))
    }

    private mutating func say(_ text: LocalizedStringResource, _ style: MessageStyle = .info) {
        events.append(.message(String(localized: text), style))
    }

    mutating func step(dt: Double, input: DriverInput, line: Line) {
        guard !finished else {
            train.step(dt: dt, command: -1, emergencyBrake: false) { _ in 0 }
            updateSystems(dt: dt, input: input, line: line)
            updateLink(dt: dt, input: input, line: line)
            return
        }
        elapsed += dt
        let dir = direction
        prepare(dt: dt, input: input)

        // Traffic and signals
        let own = train.tail...train.position
        if supervised {
            // The other trains are the control centre's: those of this track, and those of the other. Its
            // picture counts once the train is in service with it: until then it may still show the
            // automatic rame that stands at this very platform, whose place the train is taking.
            let track = Line.track(for: direction)
            let picture = centre.flatMap { $0.stage == .inService ? $0.picture : nil }
            let serial = centre?.pictures ?? -1, age = centre?.pictureAge ?? 0
            traffic.follow(picture?.filter { $0.track == track }, serial: serial, age: age, dt: dt, line: line, others: [own], controlled: [underControl])
            oncoming.follow(picture?.filter { $0.track != track }, serial: serial, age: age, dt: dt, line: line)
        } else {
            traffic.step(dt: dt, line: line, others: [own], controlled: [underControl])
            oncoming.step(dt: dt, line: line)
        }
        // The signals ahead of a train that holds a movement authority are cancelled for it; the trains
        // ahead always hold one.
        signalling.update(occupied: traffic.occupied + [own], controlled: [Bool](repeating: true, count: traffic.trains.count) + [underControl])
        gather(dt: dt)

        // Under CA the train works its own doors, through the same controls as the driver.
        var controls = input
        if autopilot && input.mode == .automatic {
            workDoors(dt: dt, controls: &controls)
        } else {
            standingTime = 0
        }
        updateDoors(dt: dt, input: controls, line: line)
        updateSupervision(dt: dt, input: input, line: line)

        // Driving command
        var command = TrainSpec.effort(forNotch: input.notch)
        var emergency = emergencyActive
        if input.notch <= -6 || input.emergency {
            emergency = true
        }
        if autopilot {
            let u = train.position
            // Once a station has been served the target is the next one down the line.
            let targetIndex = servingStation ? stationIndex + 1 : stationIndex
            var stopAt = stops[min(targetIndex, stops.count - 1)]
            // It runs on the movement authority, and stops a little short of the end of it. Once it has lost
            // the authority it does not know how far it may go: it stops where it is (`haltingForAuthority`).
            if let authority = link.authority, !haltingForAuthority {
                let end = authority.end
                followedEnd = end < followedEnd || followedEnd < u ? end : followedEnd + (end - followedEnd) * damp(1.6, dt)
                stopAt = min(stopAt, followedEnd - CBTC.stoppingShort)
            } else {
                stopAt = min(stopAt, u)
            }
            command = line.automaticCommand(speed: train.speed, at: u, direction: dir, stopAt: stopAt)
            // Under CA nothing moves until the train is free to leave the platform.
            if input.mode == .automatic && servingStation && !automaticDepartureDue { command = AutoDriver.standingBrake }
        }
        automaticCommand = autopilot ? command : nil
        // Traction is locked out unless the doors are proven closed and a direction is selected, and until
        // the train has been put into service.
        let tractionEnabled = doors.isClosed && input.reverser != 0 && !emergency && preparation == nil
        // An emergency brake application counts against the comfort of the run, unless it was the train's
        // own answer to a lost link: that is nobody's driving.
        let byLinkAlone = !emergencyCauses.isEmpty && emergencyCauses.isSubset(of: [.communication, .centre]) && input.notch > -6 && !input.emergency
        if emergency && train.speed > 1 && !byLinkAlone { emergencyUsed = true }

        // Comfort: passengers notice power thrown straight into heavy braking, and full service braking at speed.
        if !autopilot {
            if input.notch > 0 { lastPowerTime = elapsed }
            if input.notch <= -3 && elapsed - lastPowerTime < 1.0 && train.speed > 3 {
                harshEvents += 1
                lastPowerTime = -10
            }
            if input.notch <= -5 && train.speed > 6 {
                if !fullBrakeNoted { harshEvents += 1 }
                fullBrakeNoted = true
            } else if input.notch > -5 {
                fullBrakeNoted = false
            }
        }

        let wasMoving = !train.isStopped
        train.mass = TrainSpec.tare + Double(passengers) * Rame.passengerMass
        train.step(dt: dt, command: command, emergencyBrake: emergency, tractionEnabled: tractionEnabled,
                   reverse: input.reverser < 0, grade: { line.grade(u: $0, direction: dir) },
                   curvature: { line.curvature(u: $0, direction: dir) })

        // Running into the train ahead ends the service on the spot.
        for other in traffic.trains {
            let gap = other.body.tail - train.position
            if gap < 0.4 && gap > -TrainSpec.length {
                train.speed = 0
                collided = true
                finished = true
                penalise("Collision with the train ahead", 500)
                say("Collision! The service is terminated.", .failure)
                events.append(.sound(.emergencyVent))
                return
            }
        }

        stroll(dt: dt)
        updateSystems(dt: dt, input: input, line: line)
        updateStationLogic(dt: dt, wasMoving: wasMoving, input: input)
        updateLink(dt: dt, input: input, line: line)
    }

    // MARK: Doors

    /// Under CA the train presses its own door buttons: open once it has come to rest at the marker, close when
    /// departure is due and the starting signal allows it. Going through the driver's controls keeps every
    /// interlock, sound and score the same as when the driver does it.
    private mutating func workDoors(dt: Double, controls: inout DriverInput) {
        if doors.isClosed && train.isStopped && !servingStation && atPlatform {
            standingTime += dt
            if standingTime >= Session.automaticDoorDelay { controls.openRight = true }
        } else {
            standingTime = 0
        }
        if doors.phase == .open && departureReady && !departureBarred { controls.closeDoors = true }
    }

    private mutating func updateDoors(dt: Double, input: DriverInput, line: Line) {
        let requested: DoorSide? = input.openRight ? .right : (input.openLeft ? .left : nil)
        if let side = requested, doors.phase == .closed || doors.phase == .warning || doors.phase == .closing {
            openDoors(side: side)
        }
        if input.closeDoors && doors.phase == .open {
            doors.phase = .warning
            doors.timer = 1.9
            events.append(.sound(.doorBuzzer))
            if servingStation && boarding < 1 && !leftBehindCharged && !isLastStation {
                leftBehindCharged = true
                penalise("Doors closed on boarding passengers", 40)
                say("Doors closed before boarding finished", .warning)
            }
        }
        switch doors.phase {
        case .opening:
            doors.progress = min(1, doors.progress + dt / 2.2)
            if doors.progress >= 1 { doors.phase = .open }
        case .warning:
            doors.timer -= dt
            if doors.timer <= 0 {
                doors.phase = .closing
                events.append(.sound(.doorClose))
            }
        case .closing:
            doors.progress = max(0, doors.progress - dt / 2.5)
            if doors.progress <= 0 {
                doors.phase = .closed
                events.append(.sound(.doorLocked))
            }
        case .open, .closed:
            break
        }
    }

    private mutating func openDoors(side: DoorSide) {
        guard train.isStopped else {
            say("Doors stay locked while the train is moving", .warning)
            return
        }
        if let preparation, preparation != .departure {
            say("The doors stay shut until the train has been put into service", .warning)
            return
        }
        let atPlatform = atPlatform
        let partly = stationIndex < platforms.count && train.position > platforms[stationIndex].lowerBound + 10
            && train.tail < platforms[stationIndex].upperBound - 10
        let unsafe = !atPlatform || side != .right
        if unsafe {
            if difficulty == .relaxed {
                say(!atPlatform ? (partly ? "Not berthed correctly: draw up to the stop marker" : "There is no platform here")
                                : "The platform is on the right", .warning)
                return
            }
            if side != .right && (atPlatform || partly) {
                penalise("Doors opened on the wrong side", 150)
                say("Doors opened on the track side!", .failure)
            } else if partly {
                penalise("Doors opened off the platform", 100)
                say("Doors opened with part of the train off the platform", .failure)
            } else {
                penalise("Doors opened away from a platform", 120)
                say("Doors opened in the tunnel!", .failure)
            }
        }
        doors.side = side
        doors.phase = .opening
        events.append(.sound(.doorOpen))

        if atPlatform && side == .right && !servingStation {
            if preparation == .departure {
                systems.record(.prepared(.departure))
                enterService()
            } else {
                beginStationStop()
            }
        }
    }

    /// First correct door opening at a station: the stop is scored and boarding begins.
    private mutating func beginStationStop() {
        servingStation = true
        leftBehindCharged = false
        let error = train.position - stops[stationIndex]
        let delay = elapsed - timetable[stationIndex].arrival
        let a = abs(error)
        let accuracy = a <= 0.5 ? 100 : (a <= 1 ? 85 : (a <= 2 ? 60 : 30))
        let punctuality = delay <= 10 ? 100 : max(0, Int(100 - (delay - 10) * 1.25))
        let comfort = max(0, 100 - harshEvents * 20 - (emergencyUsed ? 50 : 0))
        let report = StopReport(id: stationIndex, station: stations[stationIndex].name, stopError: error, arrivalDelay: delay,
                                accuracyPoints: accuracy, punctualityPoints: punctuality, comfortPoints: comfort)
        score.stops.append(report)
        harshEvents = 0
        emergencyUsed = false

        let quality = String(localized: a <= 0.5 ? "Perfect stop" : (a <= 1 ? "Good stop" : (a <= 2 ? "Fair stop" : "Poor stop")))
        let metres = a.formatted(.number.precision(.fractionLength(1)))
        let position = a < 0.05 ? String(localized: "on the mark")
            : (error > 0 ? String(localized: "\(metres) m long") : String(localized: "\(metres) m short"))
        say("\(quality), \(position) · +\(report.total) points", a <= 1 ? .success : .info)

        // Passenger exchange: who is to get out of each car and who is to get in. They do it while the doors
        // stand open (`exchangePassengers`), so closing early leaves some of them where they were.
        let last = isLastStation
        let aboard = carPassengers.map(Double.init)
        let alighting = Session.share(last ? passengers : Int(Double(passengers) * 0.28), weights: aboard, room: carPassengers)
        let staying = zip(carPassengers, alighting).map { $0 - $1 }
        let joining = last ? 0 : min(waiting[stationIndex], TrainSpec.capacity - staying.reduce(0, +))
        exchange = PassengerExchange(alighting: alighting,
                                     boarding: Session.share(joining, weights: boardingShares(station: stationIndex), room: Session.room(in: staying)))
        boardingDuration = 7 + Double(exchange.total) / 9
        boarding = 0
        latecomers = []
        if last { events.append(.sound(.announce("Terminus. Tous les voyageurs sont invités à descendre."))) }
    }

    // MARK: Automatic driving

    /// What stands in the way of the automatic driver taking the train, if anything: it only takes it with
    /// the controller at 0, a forward direction and no emergency brake application. Once it has the train it
    /// works the controller itself, and `input.notch`, the driver's own position, stays at 0 until the
    /// driver moves it. With `countingAuthority` false, only what the driver and the train's brakes put in
    /// its way: not the want of a movement authority.
    private func automaticDrivingObstacle(_ input: DriverInput, countingAuthority: Bool = true) -> LocalizedStringResource? {
        if preparation != nil { return "Automatic driving is unavailable until the train has been put into service" }
        if input.notch != 0 { return "Return the controller to 0 to engage automatic driving" }
        if input.reverser <= 0 { return "Set the reverser to AV to engage automatic driving" }
        if emergencyActive || input.emergency { return "Automatic driving is unavailable during an emergency brake application" }
        guard countingAuthority else { return nil }
        // The automatic driver runs on the movement authority the zone controller sends by radio.
        if link.state == .searching || link.state == .signingIn { return "Automatic driving will be available once the train has signed in to the network" }
        if !link.hasAuthority { return "Automatic driving is unavailable: the train has no movement authority from the zone controller" }
        if emergencyCauses.contains(.endOfAuthority) { return "Automatic driving is unavailable during an emergency brake application" }
        return nil
    }

    /// True when the one thing in the automatic driver's way is an emergency brake application that the
    /// operator of a control centre ordered: the train's own equipment has braked nothing, and the driver
    /// has neither braked nor taken hold of the controls.
    private func stoppedByCentreAlone(_ input: DriverInput) -> Bool {
        emergencyCauses == .centre && !input.emergency && !input.controllerMoved && input.notch == 0 && input.reverser > 0
    }

    /// Hands the train to the automatic driver, and back, according to the CONDUITE selector.
    private mutating func updateAutomaticDriving(dt: Double, input: DriverInput) {
        let mode = input.mode
        let had = autopilot
        let obstacle = automaticDrivingObstacle(input)
        let ready = obstacle == nil
        if mode != selectedMode {
            // PA only has the train between a departure and the next platform, so the automatic driver lets
            // go if the selector comes down from CA while the train is standing at one.
            if autopilot && mode == .semiAutomatic && train.isStopped && (arrived || servingStation) { autopilot = false }
            selectedMode = mode
            selectorTime = 0
            takenOver = false
            systems.record(.mode(mode))
        } else {
            selectorTime += dt
        }

        switch mode {
        case .manual:
            break
        case .semiAutomatic:
            // The driver gives each departure with DÉPART.
            if input.depart && !autopilot {
                if !doors.isClosed {
                    say("Close the doors before departure", .warning)
                } else if let obstacle {
                    say(obstacle, .warning)
                } else {
                    autopilot = true
                    systems.record(.automaticDriving(engaged: true))
                    events.append(.sound(.departureBell))
                    say("Automatic driving engaged", .info)
                }
            }
        case .automatic:
            // The train takes over by itself, and again on DÉPART once the driver has had control.
            if !autopilot {
                if input.depart {
                    takenOver = false
                    if let obstacle {
                        say(obstacle, .warning)
                        obstacleAnnounced = true
                    }
                }
                if !takenOver && selectorTime >= Session.selectorSettle {
                    if ready {
                        autopilot = true
                        systems.record(.automaticDriving(engaged: true))
                        events.append(.sound(.departureBell))
                        say("Fully automatic driving engaged", .info)
                    } else if let obstacle, !obstacleAnnounced {
                        // Say once why nothing is happening after the selector was turned to CA.
                        say(obstacle, .warning)
                    }
                    obstacleAnnounced = !ready
                }
            }
        }
        if mode != .automatic || autopilot || takenOver { obstacleAnnounced = false }

        // The automatic driver runs on the movement authority. If that goes while the train is moving, and
        // nothing else is braking it, the automatic driver does not let go there and then, which would
        // leave the train running on with nobody driving it: it brings it to a stand with the service
        // brake (`step`), and lets go there. (Under Standard and Expert rules the train's own equipment
        // has braked it in emergency by now, and the automatic driver lets go at once, as at any emergency
        // brake application.)
        let free = automaticDrivingObstacle(input, countingAuthority: false) == nil
        if autopilot && had && !haltingForAuthority && !ready && free && !train.isStopped {
            haltingForAuthority = true
            say("No movement authority: the automatic driver is stopping the train", .warning)
        }
        let halting = haltingForAuthority && free && !train.isStopped

        // The driver takes the train back by moving the controller, wherever that leaves it. Putting it to 0
        // and pressing DÉPART in one movement is handing the train over, not taking it back.
        if autopilot && (mode == .manual || (haltingForAuthority ? !halting : !ready) || (had && input.controllerMoved)) {
            autopilot = false
            systems.record(.automaticDriving(engaged: false))
            if mode == .automatic && stoppedByCentreAlone(input) {
                // The operator of the control centre has stopped the train, and nobody in the cab has taken
                // it back. Under CA the train is still its own: it takes itself again when the operator lets
                // the brake off, as a train with nobody aboard has to. The driver has been told of the
                // brake, and is not told as well that automatic driving cannot be had during it.
                obstacleAnnounced = true
            } else if mode == .automatic {
                takenOver = true
                say("Automatic driving released: press DÉPART (D) to hand control back", .info)
            } else if !arrived {
                say("Automatic driving released: you have control", .info)
            }
        }
        if !autopilot { haltingForAuthority = false }
    }

    // MARK: Supervision

    private mutating func updateSupervision(dt: Double, input: DriverInput, line: Line) {
        // A train under CBTC runs on a movement authority that the zone controller renews by radio. If it is
        // not renewed in time while the train is moving, the train no longer knows how far it may go, and
        // the signals it has been passing were dark: its own equipment brakes it to a stand, whoever is
        // driving. The signals are then lit for it, and it carries on by hand on them. It is no fault of the
        // driver's, and costs no points. (With relaxed rules the equipment brakes nothing: a driver is only
        // told, and the automatic driver, if it has the train, stops it itself: `updateAutomaticDriving`.)
        if wasUnderControl && !link.hasAuthority && train.speed > 0.5 && difficulty != .relaxed && !emergencyCauses.contains(.communication) {
            emergencyCauses.insert(.communication)
            say("No movement authority from the zone controller: emergency brake", .failure)
            events.append(.sound(.emergencyVent))
        }
        wasUnderControl = underControl
        superviseAuthority()
        updateAutomaticDriving(dt: dt, input: input)

        // Speed supervision
        let limit = line.speedLimit(head: train.position, direction: direction)
        let excess = train.speed - limit
        let wasOverspeed = overspeed
        overspeed = excess > 1.4
        if overspeed && !wasOverspeed {
            events.append(.sound(.alarm))
            say("Overspeed: the limit here is \(Int((limit * 3.6).rounded())) km/h", .warning)
        } else if !overspeed && wasOverspeed && !vigilanceAlarm {
            events.append(.sound(.alarmStop))
        }
        if excess > 2.8 && difficulty != .relaxed && !emergencyCauses.contains(.overspeed) {
            emergencyCauses.insert(.overspeed)
            penalise("Speed supervision brake application", 80)
            say("Speed supervision: emergency brake", .failure)
            events.append(.sound(.emergencyVent))
        }

        // Signals passed at danger: by a train that is running on them. One under CBTC passes them cancelled.
        if let index = signalling.index(after: train.position) {
            // `index` is the first signal still ahead; the one before it has just been passed.
            let passed = index - 1
            if passed >= 0, passed != passedSignalIndex, signalling.specs[passed].position > train.position - 40,
               train.speed > 0.2 {
                if lastAspectAhead == .red, lastSignalAhead == passed, !lastSignalCancelled {
                    if difficulty == .relaxed {
                        penalise("Signal passed at danger", 60)
                        say("You passed signal \(signalling.specs[passed].name) at danger", .failure)
                    } else {
                        emergencyCauses.insert(.signal)
                        penalise("Signal passed at danger", 150)
                        say("Signal \(signalling.specs[passed].name) passed at danger: emergency brake", .failure)
                        events.append(.sound(.emergencyVent))
                    }
                }
                passedSignalIndex = passed
            }
            lastSignalAhead = index
            lastAspectAhead = signalling.aspects[index]
            lastSignalCancelled = signalling.cancelled[index]
        }

        // Vigilance device (expert): any control movement or the acknowledge button resets it.
        if difficulty == .expert && train.speed > 1.5 && !autopilot {
            if input.activity || input.vigilance { vigilanceTimer = 0 } else { vigilanceTimer += dt }
            let alarm = vigilanceTimer > 26
            if alarm && !vigilanceAlarm { events.append(.sound(.alarm)) }
            if !alarm && vigilanceAlarm && !overspeed { events.append(.sound(.alarmStop)) }
            vigilanceAlarm = alarm
            if vigilanceTimer > 31 && !emergencyCauses.contains(.vigilance) {
                emergencyCauses.insert(.vigilance)
                penalise("Vigilance device not acknowledged", 60)
                say("Vigilance: emergency brake", .failure)
                events.append(.sound(.emergencyVent))
            }
        } else {
            if vigilanceAlarm && !overspeed { events.append(.sound(.alarmStop)) }
            vigilanceAlarm = false
            if train.speed <= 1.5 { vigilanceTimer = 0 }
        }

        // Automatic applications release a moment after the train has stopped. One that a control centre's
        // operator applied stays on until the operator lets it off.
        if !emergencyCauses.subtracting(.centre).isEmpty {
            if train.isStopped {
                tripResetTimer += dt
                if tripResetTimer > 2.5 {
                    emergencyCauses.formIntersection(.centre)
                    tripResetTimer = 0
                    vigilanceTimer = 0
                    if emergencyCauses.isEmpty {
                        events.append(.sound(.brakeRelease))
                        say("Brakes released. Proceed with caution.", .info)
                    }
                }
            } else {
                tripResetTimer = 0
            }
        }
        _ = alarmTimer
    }

    private var lastSignalAhead: Int?
    private var lastAspectAhead: SignalAspect = .green
    private var lastSignalCancelled = false

    /// The train's own supervision of its movement authority, under CBTC: how fast it may be going and
    /// still stop short of the end of it. A driver above the warning curve is told to brake; a train above
    /// the curve of last resort is braked by its equipment, and stops short of the end whatever the driver
    /// does. That is charged to a driver who let it come to that.
    private mutating func superviseAuthority() {
        guard underControl, let authority = link.authority else {
            authorityRoom = nil
            permittedSpeed = nil
            curveWarning = false
            return
        }
        let room = authority.end - train.position
        let ceiling = CBTC.interventionSpeed(distance: room)
        authorityRoom = room
        permittedSpeed = ceiling
        let warned = curveWarning
        curveWarning = !autopilot && train.speed > 0.5 && train.speed > CBTC.warningSpeed(distance: room) + 0.2
        if curveWarning && !warned {
            say("Brake: the end of your movement authority is close", .warning)
            events.append(.sound(.warningBeep))
        }
        if train.speed > 0.5 && train.speed > ceiling + 0.2 && difficulty != .relaxed && !emergencyCauses.contains(.endOfAuthority) {
            emergencyCauses.insert(.endOfAuthority)
            if !autopilot { penalise("Stopped by the train's equipment short of the end of its movement authority", 100) }
            say("Above the braking curve to the end of the movement authority: emergency brake", .failure)
            events.append(.sound(.emergencyVent))
        }
    }

    // MARK: Systems

    /// Hands the train's motion and the state of the line around it to the technical model.
    private mutating func updateSystems(dt: Double, input: DriverInput, line: Line) {
        let chainage = line.chainage(train.position - TrainSpec.length / 2, direction)
        var x = TrainSystems.Input()
        x.dt = dt
        x.clock = clock
        x.speed = train.speed
        x.acceleration = train.acceleration
        x.tractionDemand = train.tractionDemand
        x.serviceBrakeDemand = train.serviceBrakeDemand
        x.emergencyBrakeDemand = train.emergencyBrakeDemand
        x.gradient = train.gradient
        x.gravity = train.gravity
        x.resistance = train.resistance
        x.curveDrag = train.curveDrag
        x.passengers = passengers
        x.carPassengers = carPassengers
        x.doors = doors
        x.curvature = line.alignment.curvature(at: chainage)
        x.chainage = chainage
        x.inStation = line.station(containing: chainage, margin: 6) != nil ? 1 : 0
        x.horn = input.horn
        x.headlights = input.headlights && power != .asleep
        x.cabLight = input.cabLight && power != .asleep
        x.power = power
        x.parked = preparation != nil
        x.shedding = input.loadShedding
        // Whatever the trains nearby are drawing is what the line can take back from this one in braking.
        var demand = 0.0
        for other in traffic.trains {
            demand += Session.draw(of: other.body) * exp(-abs(other.body.position - train.position) / 2_500)
        }
        for other in oncoming.trains {
            let distance = abs(line.chainage(other.body.position, direction.opposite) - chainage)
            demand += Session.draw(of: other.body) * exp(-distance / 2_500)
        }
        x.lineDemand = demand
        let shed = systems.shedding
        systems.step(x)
        if systems.shedding != shed {
            // The driver is told what the switch has done, since nothing of it shows from the cab.
            if systems.shedding {
                say("Load shedding on: the saloons are on emergency lighting, with their ventilation and the cab's air conditioning stopped", .warning)
            } else {
                say("Load shedding off: the train carries its full load again", .info)
            }
        }
    }

    // MARK: Link

    /// The movement authority the zone controller has for the train at this moment, in moving block: as far
    /// as a margin short of the rear of the train ahead, where that train reports it to be less what its
    /// report may be out by; or the end of the line; or as far as an authority reaches, when the way is clear.
    var zoneAuthority: MovementAuthority {
        let u = train.position
        var authority = MovementAuthority(end: u + CBTC.horizon, limit: .horizon)
        if let ahead = traffic.trains.filter({ $0.body.tail > u }).min(by: { $0.body.tail < $1.body.tail }) {
            // A train sets its position right at the beacons it passes, which lie where the signals stand.
            let beacon = signalling.index(after: ahead.body.position).map { $0 > 0 ? signalling.specs[$0 - 1].position : 0 } ?? ahead.body.position
            let end = ahead.body.tail - CBTC.uncertainty(sinceBeacon: ahead.body.position - beacon) - CBTC.safetyMargin
            if end < authority.end {
                authority = MovementAuthority(end: end, limit: .train(number(of: ahead, oncoming: false)))
            }
        }
        if endOfTrack < authority.end { authority = MovementAuthority(end: endOfTrack, limit: .endOfLine) }
        return authority
    }

    /// The number of the set that works another train: the control centre's own number for it, when the
    /// trains are a control centre's.
    private func number(of other: TrafficTrain, oncoming: Bool) -> Int {
        supervised ? other.id : PCCLink.number(ofTrain: other.id, oncoming: oncoming, own: systems.rame.number)
    }

    /// The movement authority a real control centre has for the train, in the session's own terms; nil
    /// when the train is not in service with it, or it has sent none for the train's track lately.
    var centreAuthority: MovementAuthority? {
        guard let centre, centre.stage == .inService, centre.authorityAge < Centre.fresh, let told = centre.authority,
              told.track == Line.track(for: direction) else { return nil }
        let limit: MovementAuthority.Limit
        switch told.reason {
        case "train": limit = .train(told.rame ?? 0)
        case "end": limit = .endOfLine
        case "hold", "service", "emergency": limit = .order
        default: limit = .horizon
        }
        // The service ends at its terminus, whatever leave the control centre gives beyond it.
        return endOfTrack < told.endM ? MovementAuthority(end: endOfTrack, limit: .endOfLine) : MovementAuthority(end: told.endM, limit: limit)
    }

    /// An order from the operator of the control centre.
    mutating func receive(_ order: CentreOrder) {
        switch order {
        case let .message(text):
            link.write(operator: text, clock: clock)
        case .call:
            link.ringFromOperator(clock: clock)
        case let .brake(applied):
            if applied, !emergencyCauses.contains(.centre) {
                emergencyCauses.insert(.centre)
                say("The control centre has applied the emergency brake", .failure)
                events.append(.sound(.emergencyVent))
            } else if !applied, emergencyCauses.contains(.centre) {
                emergencyCauses.remove(.centre)
                guard emergencyCauses.isEmpty else {
                    // The train's own equipment still has it braked.
                    say("The control centre has released the emergency brake", .info)
                    break
                }
                events.append(.sound(.brakeRelease))
                // The driver is told what moves the train again, which depends on who was driving it. Under
                // CA, a train the operator stopped takes itself again (`updateAutomaticDriving`), and says
                // so, or says what is still in its way; one the driver had taken back, and one that PA was
                // driving between two stations, wait for DÉPART; under CM the driver drives.
                obstacleAnnounced = false
                let waitsForDeparture = selectedMode == .automatic ? takenOver : selectedMode == .semiAutomatic && !arrived && !servingStation
                if waitsForDeparture {
                    say("The control centre has released the emergency brake: press DÉPART (D) to hand control back", .info)
                } else if selectedMode == .manual {
                    say("The control centre has released the emergency brake: you have control", .info)
                } else {
                    say("The control centre has released the emergency brake", .info)
                }
            }
        case let .hold(held):
            // A hold keeps a train at the platform it is at, or at the next it reaches.
            if !held {
                say("Control centre: the hold on your train is lifted", .info)
            } else if atPlatform {
                say("Control centre: your train is held at this platform", .warning)
            } else {
                say("Control centre: your train will be held at the next platform", .warning)
            }
            events.append(.sound(.warningBeep))
        }
    }

    /// Hands over what there is to tell the control centre's operator since this was last asked.
    mutating func takeReports() -> [PCCWire.CabEvent] {
        defer { reports.removeAll(keepingCapacity: true) }
        return reports
    }

    /// Where the train is, as a control centre is told of it.
    func wirePosition(sequence: Int, time: Double) -> PCCWire.Position {
        PCCWire.Position(seq: sequence, tS: PCCWire.rounded(time), track: Line.track(for: direction), uM: PCCWire.rounded(train.position),
                         speedMS: PCCWire.rounded(max(train.speed, 0)), accelerationMS2: PCCWire.rounded(train.acceleration))
    }

    /// What the train is doing, as a control centre is told of it.
    func wireStatus(paused: Bool) -> PCCWire.Status {
        let phase: String
        switch doors.phase {
        case .closed: phase = "closed"
        case .opening: phase = "opening"
        case .open: phase = "open"
        case .warning: phase = "warning"
        case .closing: phase = "closing"
        }
        // The emergency brake as the control centre was last told of it going on or off: the brake itself
        // takes a moment more to let go, which is not another application.
        return PCCWire.Status(mode: selectedMode.code, automatic: autopilot,
                              doors: .init(phase: phase, side: doors.side == .right ? "right" : "left", open: PCCWire.rounded(doors.progress)),
                              emergencyBrake: .init(applied: reportedBrake, cause: reportedCause),
                              passengers: passengers, station: .init(index: stationIndex, atPlatform: arrived || servingStation),
                              deviationS: scheduleDeviation.rounded(), held: heldAtPlatform, paused: paused, underControl: underControl)
    }

    /// What has braked the train in emergency, in the cab's words.
    private var brakeCause: String {
        emergencyCauses.contains(.communication) ? "PERTE DE L'AUTORISATION DE MOUVEMENT"
            : (emergencyCauses.contains(.endOfAuthority) ? "DÉPASSEMENT DE LA COURBE DE FREINAGE"
            : (emergencyCauses.contains(.signal) ? "FRANCHISSEMENT D'UN SIGNAL FERMÉ"
                : (emergencyCauses.contains(.overspeed) ? "SURVITESSE"
                    : (emergencyCauses.contains(.vigilance) ? "VEILLE AUTOMATIQUE"
                        : (emergencyCauses.contains(.centre) ? "COMMANDÉ PAR LE PCC" : "COMMANDÉ PAR LE CONDUCTEUR")))))
    }

    /// Tells the link to the control centre where the train is and what it is doing.
    private mutating func updateLink(dt: Double, input: DriverInput, line: Line) {
        let u = train.position
        var x = PCCLink.Input()
        x.dt = dt
        x.clock = clock
        x.position = u
        x.tail = train.tail
        x.speed = train.speed
        x.chainage = line.chainage(u, direction)
        // How far the tunnel turns between each radio and its access point.
        func heading(_ travel: Double) -> Double { line.alignment.heading(at: line.chainage(min(max(travel, 0), line.length), direction)) }
        x.bendAhead = heading(PCCLink.accessPoint(from: u, ahead: true).at) - heading(u)
        x.bendBehind = heading(train.tail) - heading(PCCLink.accessPoint(from: train.tail, ahead: false).at)
        x.mode = input.mode
        x.automatic = autopilot
        x.doors = doors
        x.passengers = passengers
        x.emergency = emergencyActive || input.emergency || input.notch <= -6
        let present = speedLimit(line: line)
        x.limit = Int((present * 3.6).rounded())
        if let lower = line.restrictions(ahead: u, direction: direction, range: 1_250).first(where: { $0.limit < present - 0.1 }) {
            x.nextLimit = (Int((lower.limit * 3.6).rounded()), lower.distance)
        }
        // The movement authority is the zone controller's: the game's own, or a real control centre's.
        x.authority = supervised ? centreAuthority : zoneAuthority
        if supervised {
            let stage = centre?.stage ?? .unreachable
            var reach = PCCLink.Reach(connected: stage >= .connected, onLine: stage >= .onLine, inService: stage >= .inService,
                                      pictured: stage >= .inService && centre?.picture != nil, name: centre?.name ?? "", otherLine: centre?.otherLine)
            // The connection as it stands, for the page that shows it.
            if let centre {
                reach.address = centre.address
                reach.line = centre.line?.name
                reach.lineTrouble = centre.lineTrouble
                reach.fetchingLine = centre.fetchingLine
                reach.mode = centre.mode
                reach.rames = centre.rames
                reach.cabs = centre.cabs
                reach.roundTrip = centre.roundTrip
                reach.silence = centre.silence
                reach.pictureAge = centre.pictureAge
                reach.authorityAge = centre.authorityAge
                reach.sent = centre.sent
                reach.received = centre.received
                reach.connections = centre.connections
                reach.closing = centre.closing
            }
            reach.braked = emergencyCauses.contains(.centre)
            x.centre = reach
        }
        x.station = currentStation.name
        x.atPlatform = arrived || servingStation
        if stationIndex < timetable.count { x.departure = Session.startClock + timetable[stationIndex].departure }
        x.deviation = scheduleDeviation
        x.held = x.atPlatform && departureReady && departureBarred
        x.heldByOrder = x.held && underControl && link.authority?.limit == .order
        // The radio: what the driver does with it, and what the driver would have to tell of.
        x.call = input.radioCall
        x.acknowledge = input.radioAcknowledge
        x.emergencyCall = input.radioEmergency
        x.report = input.report
        if !x.atPlatform, train.isStopped {
            if let room = authorityRoom {
                if room < 45 { x.stoppedAt = "EN FIN D'AUTORISATION DE MOUVEMENT" }
            } else if let next = signalling.next(after: u), next.aspect == .red, next.spec.position - u < 40 {
                x.stoppedAt = "AU SIGNAL \(next.spec.name) FERMÉ"
            }
        }
        if x.emergency {
            x.brakedByLink = emergencyCauses == .communication
            x.braked = brakeCause
        }
        if supervised {
            // What the operator of the control centre should see: the driver's reports and calls, and the
            // emergency brake going on and coming off.
            if let report = input.report { reports.append(.init(event: "report", code: "\(report)", text: report.text)) }
            if input.radioCall { reports.append(.init(event: "call")) }
            if input.radioAcknowledge, link.unacknowledged > 0 { reports.append(.init(event: "acknowledge")) }
            if x.emergency != reportedBrake {
                reportedBrake = x.emergency
                reports.append(.init(event: "emergencyBrake", applied: x.emergency, cause: x.braked))
            }
            reportedCause = x.emergency ? x.braked : nil
        }
        // The other trains, as the supervision would tell of them: those ahead on this track, and those on
        // the other, whose own way is this train's backwards.
        for other in traffic.trains {
            x.others.append(PCCLink.Neighbour(number: number(of: other, oncoming: false),
                                              distance: other.body.position - u, sameTrack: true))
        }
        for other in oncoming.trains {
            x.others.append(PCCLink.Neighbour(number: number(of: other, oncoming: true),
                                              distance: line.length - other.body.position - u, sameTrack: false))
        }
        link.step(x)
        // What happens to the link goes in the train's journal, and what the driver must know at once is said.
        for event in link.takeEvents() {
            // Of what is said on the radio, the journal keeps the calls and the written instructions.
            if case let .said(_, spoken) = event, spoken {} else { systems.record(.link(event)) }
            announce(event)
        }
    }

    /// Tells the driver of a fault of the link, and of its end.
    private mutating func announce(_ event: PCCLink.Event) {
        switch event {
        case .lost:
            say("Radio link to the control centre lost: drive on the lineside signals", .failure)
        case .restored:
            say("Radio link to the control centre restored", .success)
        case .authorityExpired:
            say("The movement authority has expired: drive on the lineside signals", .warning)
        case .authorityRenewed:
            say("Movement authority renewed: automatic driving is available again", .success)
        case .centreSilent:
            say("The control centre is not answering: drive on the lineside signals", .failure)
        case .centreBack:
            say("The control centre is answering again", .success)
        case let .fault(fault):
            switch fault {
            case .accessPoint: say("An access point is out of service: the link is carried by one radio", .warning)
            case .interference: say("Radio interference: messages are being lost", .warning)
            case .zoneController: say("The zone controller is changing over to its standby", .warning)
            case .supervision: say("The supervision at the control centre is not answering: no regulation", .warning)
            case .tunnel: say("The tunnel's keys could not be renewed: it is being reopened", .warning)
            case .cell: say("The radio cell has fallen silent", .failure)
            }
        case let .faultCleared(fault) where fault != .cell && fault != .zoneController:
            say("The network fault is over", .info)
        case .ringing:
            say("The control centre is calling: take the call (G)", .warning)
            events.append(.sound(.chime))
            return
        case let .said(word, spoken):
            hear(word, spoken: spoken)
            return
        default:
            return
        }
        events.append(.sound(.warningBeep))
    }

    /// What the control centre has just said, in the reader's language.
    private mutating func hear(_ word: PCCLink.Word, spoken: Bool) {
        // The centre's answer to a radio check proves the radio, when a train is being put into service.
        if preparation == .radioCheck && (word == .radioGood || word == .dataGood) { finish(.radioCheck) }
        guard word != .listening else { return }
        say(word.gist, word.needsAcknowledgement ? .warning : .info)
        if !spoken { events.append(.sound(.warningBeep)) }
    }

    /// Rough electrical draw of another train, W: its auxiliaries, and its motors while it accelerates.
    private static func draw(of body: TrainBody) -> Double {
        let mass = 135_000.0 * Rame.rotatingMass
        return 45_000 + mass * body.tractionDemand * abs(body.speed) / 0.87
    }

    // MARK: Stations

    private mutating func updateStationLogic(dt: Double, wasMoving: Bool, input: DriverInput) {
        guard stationIndex < stops.count else { return }

        // Arrival at the platform. Only a stop at which the doors may safely be opened counts, so that the chime
        // and the flashing OUVERTURE DROITE never invite a door opening that would be charged.
        if !arrived && train.isStopped && wasMoving && abs(distanceToStop) <= Session.platformTolerance {
            stoppedAtStation = true
            if atPlatform {
                arrived = true
                systems.record(.arrival(station: stations[stationIndex].name))
                // PA hands the station stop to the driver; CA carries on and works it.
                if autopilot && input.mode != .automatic { autopilot = false }
                events.append(.sound(.chime))
            }
        }
        if arrived && !servingStation && !atPlatform {
            arrived = false         // moved off the berth again without opening the doors
        }

        // Boarding
        if servingStation && doors.phase == .open {
            let before = boarding
            boarding = min(1, boarding + dt / boardingDuration)
            exchangePassengers()
            if !isLastStation { boardLatecomers() }
            if boarding >= 1 && before < 1 {
                if isLastStation {
                    finished = true
                    say("Terminus. Service complete.", .success)
                } else {
                    events.append(.sound(.departureBell))
                }
            }
        }

        // Departure
        if servingStation && doors.isClosed && train.speed > 0.6 {
            let early = timetable[stationIndex].departure - elapsed
            if early > 10 {
                penalise("Left \(stations[stationIndex].name) early", 30)
                say("Departed \(Int(early)) seconds early", .warning)
            }
            systems.record(.departure(station: stations[stationIndex].name))
            servingStation = false
            arrived = false
            stoppedAtStation = false
            leftBehindCharged = false
            boarding = 0
            exchange = PassengerExchange()
            latecomers = []
            stationIndex += 1
            if stationIndex < stations.count {
                events.append(.sound(.announce(stations[stationIndex].name)))
            }
        }

        // A platform passed without stopping
        if !servingStation && stationIndex < stops.count && train.position > platforms[stationIndex].upperBound + 20 {
            if stoppedAtStation {
                penalise("\(stations[stationIndex].name) was not served", 200)
                say("You left \(stations[stationIndex].name) without opening the doors", .failure)
            } else {
                penalise("Did not stop at \(stations[stationIndex].name)", 200)
                say("You ran through \(stations[stationIndex].name)", .failure)
            }
            stoppedAtStation = false
            arrived = false
            stationIndex += 1
            if stationIndex >= stations.count {
                finished = true
            }
        }
    }
}

extension Session.Preparation {
    /// What the driver is to do at this step, in the reader's language.
    var instruction: LocalizedStringResource {
        switch self {
        case .asleep: "The train is stabled, on its batteries. Turn the service switch to 1 (M)."
        case .starting: "The train's computers are starting. Wait for the displays."
        case .breakers: "Close the line breakers: press DISJONCTEURS (J)."
        case .loadShedding: "Check that nothing is shed: DÉLESTAGE must be on 0. If it is on 1, turn it back (X)."
        case .charging: "The compressors are filling the main pipe. Wait for CP to reach 7 bar."
        case .brakeTest: "Brake test: pull the controller back to F5 (S) and hold it there until CF reads 2.5 bar, then return it to 0 (N) and wait for CF to fall to nothing."
        case .vigilanceTest: "Vigilance test: press VIGILANCE (Space)."
        case .radioCheck: "Radio check: call the control centre (G) and wait for its answer."
        case .departure: "Set the reverser to AV (]) and open the right-hand doors (E): the service begins."
        }
    }

    /// What has been done once this step is over, for the journal, in the reader's language.
    var done: LocalizedStringResource {
        switch self {
        case .asleep: "Service switch on: batteries in circuit"
        case .starting: "Computers and displays started"
        case .breakers: "Line breakers closed: line voltage on the train"
        case .loadShedding: "Load shedding checked: off"
        case .charging: "Main pipe at working pressure"
        case .brakeTest: "Brake test passed"
        case .vigilanceTest: "Vigilance device test passed"
        case .radioCheck: "Radio check with the control centre passed"
        case .departure: "Train in passenger service"
        }
    }
}

extension PCCLink.Word {
    /// What the control centre said, in the reader's language.
    var gist: LocalizedStringResource {
        switch self {
        case .listening: "Control centre: go ahead"
        case .radioGood: "Control centre: reading you five by five"
        case .dataGood: "Control centre: test received, the data link is good"
        case .received: "Control centre: received"
        case .whatHappened: "Control centre: you are stopped, what is happening?"
        case .resumeWhenPossible: "Control centre: received, move off again as soon as you can and report"
        case .linkLostDriveOnSignals: "Control centre: we have lost your signalling link, carry on by hand on the lineside signals"
        case .knownFaultDriveOnSignals: "Control centre: the fault is known, carry on by hand on the lineside signals"
        case .linkBackNormalRunning: "Control centre: signalling link restored, resume normal running. Acknowledge (A)."
        case .trackOccupiedWait: "Control centre: the track ahead is occupied, wait"
        case .heldForSpacing: "Control centre: held at the platform to keep your distance from the train ahead"
        case .heldByOrder: "Control centre: held at the platform by order of its operator"
        case let .departAt(time): "Control centre: depart at \(time)"
        case let .helpSent(station): "Control centre: help is on its way to \(station), carry on to the station. Acknowledge (A)."
        case .withdrawAtTerminus: "Control centre: received, carry on; the train will be withdrawn at the terminus. Acknowledge (A)."
        case .incidentClosed: "Control centre: incident closed, normal running"
        case .youAskedForCall: "Control centre: you asked for a call, go ahead"
        case .emergencyReceived: "Control centre: emergency call received, stay on the air"
        case .callBack: "Control centre: no answer to our call, call back (G). Acknowledge (A)."
        case .reportIn: "Control centre: report your situation"
        case let .operatorSays(text): "Control centre: \(text). Acknowledge (A)."
        }
    }
}

// MARK: - Test hooks

extension Session {
    /// Places the train out on the line with the doors closed (offscreen captures and tests).
    mutating func debugMove(to u: Double) {
        train.position = u
        train.speed = 0
        doors = DoorState()
        servingStation = false
        arrived = false
        boarding = 0
        stationIndex = stops.firstIndex { $0 > u - 3 } ?? (stops.count - 1)
        lastSignalAhead = nil
        passedSignalIndex = nil
    }

    mutating func debugMove(by distance: Double) {
        debugMove(to: train.position + distance)
    }

    mutating func debugSetSpeed(_ v: Double) {
        train.speed = v
        if v > 0.05 { systems.debugReleaseBrakes() }
    }

    /// For tools that have just placed the train: the movement authority for where it now stands, at once,
    /// where the next message would bring it within six tenths of a second.
    mutating func debugRenewAuthority() {
        if let authority = supervised ? centreAuthority : zoneAuthority { link.debugReceive(authority) }
    }

    /// Keeps the train ahead at the platform it stands at for `seconds` longer.
    mutating func debugHoldAhead(for seconds: Double) {
        traffic.hold(after: train.position, for: seconds)
    }

    /// Makes something go wrong with the link to the control centre, for `seconds`.
    mutating func debugFault(_ fault: PCCLink.Fault, for seconds: Double) {
        link.begin(fault, for: seconds, clock: clock)
    }

    /// Puts `count` passengers aboard, shared between the cars by the room each has, and nobody getting in
    /// or out.
    mutating func debugSetPassengers(_ count: Int) {
        let places = Rame.cars.map(\.capacity)
        carPassengers = Session.share(min(max(count, 0), TrainSpec.capacity), weights: places.map(Double.init), room: places)
        exchange = PassengerExchange()
    }
}
