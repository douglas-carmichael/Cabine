//
//  Crowd.swift
//  Cabine
//
//  The people on the platforms and what they do. Each platform has as many people as the service says are
//  waiting there. They stand about, some sit, now and then one walks a few metres; when a train comes in
//  they turn to watch it, get up, and walk to where its doors will stop, standing clear of the doorways;
//  when the doors open those getting out come out first and make for the way out, and those getting in
//  follow; afterwards the platform fills again from the way in. The way out is a passage in the wall with a
//  doorway in its side: people go in, turn through the doorway and are gone, and come in the same way.
//
//  It is only what the driver sees. How many board and alight, and by which car, is decided by `Session`
//  and counted there; the crowd is told and shows it. Nothing here is read back by the simulation.
//
//  Nobody ever leaves the platform by its edge unless a train stands there with its doors open: whoever was
//  on the way to a door when it closed stops where they are. The people inside the other trains are those
//  of Riders.swift; someone who steps out of one becomes one of the platform's people here, and someone who
//  steps in becomes one of the train's.
//
//  A platform is measured in its own two directions: `along`, in metres from the end trains come in by to
//  the end they leave by, and `off`, in metres from the middle of the tunnel towards the wall. A heading of 0
//  is the way the trains go, and a quarter turn (+π/2) faces the wall.
//

import Foundation
import simd

@MainActor
final class Crowd {
    private struct Key: Hashable {
        let station: Int
        /// +1 for the platform of the forward track, −1 for the other.
        let side: Int
    }

    private let kit: FigureKit
    private var platforms: [Key: Platform] = [:]
    /// The people inside the other trains, and the trains near enough to have them shown.
    private let riders = Riders()
    private var trains: [Riders.Train] = []
    private var seed: UInt64 = 1
    /// How far ahead of the train and behind it the platforms are peopled, in metres of line.
    private static let reach = (behind: 160.0, ahead: 800.0)
    /// For looking at the figures themselves (`--figures`): a row of them stood across the track ahead of the
    /// cab in place of the people of the platforms. 1 is a stride in ten steps seen from the side, 2 the
    /// stride from the front with the ways of standing and sitting.
    var study: Int?
    /// Which way the train of a study runs: the row stands ahead of its cab.
    var studyDirection = Direction.forward

    init?(materials: MaterialLibrary, renderer: Renderer) {
        guard let kit = FigureKit(materials: materials, renderer: renderer) else { return nil }
        self.kit = kit
    }

    /// Forgets everyone: another service, or another line.
    func reset(seed: UInt64) {
        platforms = [:]
        riders.reset(seed: seed)
        trains = []
        self.seed = seed
    }

    /// How many people are on the platforms at present, and in the other trains.
    var count: Int { platforms.values.reduce(0) { $0 + $1.agents.count } }
    var riding: Int { riders.count }

    /// What the people of one platform are doing at this moment, for the self-test.
    struct Census {
        /// Those the service counts as waiting there, those making for the way out, and those on the move.
        var waiting = 0, leaving = 0, walking = 0
        /// Those making for the way out who have come to a stand.
        var held = 0
        /// Metres from the platform edge to whoever stands nearest it, those stepping in or out apart; and
        /// between the two who stand nearest each other.
        var nearestEdge = Float.infinity
        var closest = Float.infinity
        /// Those beyond the edge of the platform while no train stands there with its doors open.
        var overEdge = 0
    }

    /// - Parameter side: +1 for the platform of the forward track, −1 for the other.
    func census(station: Int, side: Int) -> Census? {
        platforms[Key(station: station, side: side)]?.census()
    }

    // MARK: Frame

    /// Moves everyone on by `dt`.
    func update(dt: Float, session: Session, line: Line) {
        let here = line.chainage(session.train.position, session.direction)
        let ahead = session.direction == .forward ? Crowd.reach.ahead : Crowd.reach.behind
        let behind = session.direction == .forward ? Crowd.reach.behind : Crowd.reach.ahead
        var wanted = Set<Key>()
        for station in line.stations where station.end > here - behind && station.start < here + ahead {
            for side in [1, -1] { wanted.insert(Key(station: station.id, side: side)) }
        }
        for key in platforms.keys where !wanted.contains(key) { platforms[key] = nil }

        // The other trains near enough for their people to be shown.
        trains = []
        for (traffic, oncoming) in [(session.traffic, false), (session.oncoming, true)] {
            let direction = oncoming ? session.direction.opposite : session.direction
            for train in traffic.trains where abs(line.chainage(train.body.position, direction) - here) < Riders.reach {
                trains.append(Riders.Train(key: Riders.Key(oncoming: oncoming, id: train.id), direction: direction, head: train.body.position,
                                         doors: Float(train.doors), berthed: train.phase == .dwelling || train.phase == .departing))
            }
        }
        /// The platform each of those trains stands at, and where its nose is along it.
        var berthedAt: [Riders.Key: (platform: Platform, nose: Float)] = [:]

        let own = session.direction == .forward ? 1 : -1
        for key in wanted {
            let station = line.stations[key.station]
            let direction: Direction = key.side > 0 ? .forward : .reverse
            let entry = line.platform(station, direction).lowerBound
            // The trains of this platform's track, as the platform sees them.
            var berths: [Berth] = []
            var desired: Int?
            var exchange: PassengerExchange?
            var shares: [Double]?
            if key.side == own {
                let index = session.direction == .forward ? key.station : line.stations.count - 1 - key.station
                desired = index < session.waiting.count ? session.waiting[index] : 0
                shares = session.boardingShares(station: index)
                let doors = session.doors.side == .right ? Float(session.doors.progress) : 0
                let serving = session.stationIndex == index && session.servingStation
                berths.append(Berth(nose: Float(session.train.position - entry), speed: Float(session.train.speed), doors: doors, counted: true))
                if serving { exchange = session.exchange }
                for train in session.traffic.trains {
                    berths.append(Berth(nose: Float(train.body.position - entry), speed: Float(train.body.speed), doors: Float(train.doors), counted: false,
                                        train: Riders.Key(oncoming: false, id: train.id)))
                }
            } else {
                for train in session.oncoming.trains {
                    berths.append(Berth(nose: Float(train.body.position - entry), speed: Float(train.body.speed), doors: Float(train.doors), counted: false,
                                        train: Riders.Key(oncoming: true, id: train.id)))
                }
            }
            // The one that matters is the one at the platform, or else the next one coming.
            let near = berths.filter { $0.nose > -220 && $0.nose < Platform.stop + 90 }
            let standing = near.first { $0.isBerthed }
            let next = near.filter { $0.nose < Platform.stop + 2 }.max { $0.nose < $1.nose }
            let berth = standing ?? next ?? near.first

            let platform: Platform
            if let existing = platforms[key] {
                platform = existing
            } else {
                platform = Platform(side: key.side, seed: seed &* 1_000_003 &+ UInt64(key.station) &* 7_919 &+ (key.side > 0 ? 13 : 29),
                                    desired: desired, shares: shares, berth: berth, exchange: exchange)
                platforms[key] = platform
            }
            // Where the people inside the train are shown, it is they who get out of it, and whoever steps
            // in from the platform joins them.
            let shown = berth.flatMap { $0.isBerthed ? $0.train : nil }.flatMap { riders.has($0) ? $0 : nil }
            platform.ridersShown = shown != nil
            platform.step(dt: dt, berth: berth, desired: desired, exchange: exchange, shares: shares)
            let boarders = platform.takeBoarders()
            if let shown, let berth {
                berthedAt[shown] = (platform, berth.nose)
                for boarder in boarders { riders.admit(boarder.looks, to: shown, behindNose: berth.nose - boarder.along) }
            }
        }

        for arrival in riders.update(dt: dt, trains: trains) {
            guard let (platform, nose) = berthedAt[arrival.train] else { continue }
            platform.receive(along: nose - arrival.behindNose, looks: arrival.looks)
        }
    }

    /// Adds everyone in sight to a scene.
    func draw(into scene: inout RenderScene, eye: DVec3, world: World, line: Line, around here: Double) {
        if let study {
            drawStudy(study, into: &scene, eye: eye, world: world, line: line, around: here)
            return
        }
        for (key, platform) in platforms where !platform.agents.isEmpty {
            let station = line.stations[key.station]
            guard abs(station.center - here) < 520 else { continue }
            // Stations are straight and level: one frame serves the whole platform.
            let frame = line.alignment.frame(at: key.side > 0 ? station.start : station.end)
            let along = key.side > 0 ? frame.tangent : -frame.tangent
            let off = key.side > 0 ? frame.right : -frame.right
            let base = Vec3(frame.position - eye) + frame.up * World.platformY
            // People are lit by the lights of the stretch of platform they stand on.
            var batches: [Int: FigureKit.Batch] = [:]
            for agent in platform.agents {
                let chainage = key.side > 0 ? station.start + Double(agent.at.x) : station.end - Double(agent.at.x)
                let chunk = world.chunkIndex(at: chainage)
                guard world.chunks[chunk].mesh != nil else { continue }
                let forward = along * cos(agent.heading) + off * sin(agent.heading)
                let origin = base + along * agent.at.x + off * agent.at.y
                let root = Mat4(columns: simd_cross(frame.up, forward), frame.up, forward, origin: origin)
                kit.place(agent.looks, agent.pose, root: root, in: &batches[chunk, default: FigureKit.Batch()])
            }
            for (chunk, batch) in batches where !batch.isEmpty {
                scene.worldDraws.append(contentsOf: kit.draws(batch, lights: world.chunks[chunk].lightIndices, ambient: world.chunks[chunk].ambient))
            }
        }
        riders.draw(trains, with: kit, into: &scene, eye: eye, world: world, line: line)
    }

    /// The row of figures of a study, ten of them across the track, nine metres ahead.
    private func drawStudy(_ study: Int, into scene: inout RenderScene, eye: DVec3, world: World, line: Line, around here: Double) {
        let ahead: Float = studyDirection == .forward ? 1 : -1
        let chainage = here + 9 * Double(ahead)
        let chunk = world.chunkIndex(at: chainage)
        guard world.chunks[chunk].mesh != nil else { return }
        let frame = line.alignment.frame(at: chainage)
        let base = Vec3(frame.position - eye) + frame.up * World.platformY
        var random = SeededRandom(77)
        var batch = FigureKit.Batch()
        for i in 0..<10 {
            var looks = Looks.drawn(&random)
            looks.height = 1.72
            looks.build = 1
            looks.longCoat = i % 3 == 1
            looks.pack = i % 4 == 2 ? Vec3(0.02, 0.02, 0.03) : nil
            var pose: Pose
            var forward = frame.right * ahead
            if study == 1 {
                pose = Gait.pose(phase: Float(i) / 10, amount: Gait.amount(speed: 1.3), seat: 0, bearing: .easy, shift: 0)
            } else {
                forward = -frame.tangent * ahead
                switch i {
                case 0..<4: pose = Gait.pose(phase: Float(i) / 4, amount: Gait.amount(speed: 1.3), seat: 0, bearing: .easy, shift: 0)
                case 4..<8: pose = Gait.pose(phase: 0, amount: 0, seat: 0, bearing: Bearing.allCases[i - 4], shift: Float(i))
                case 8: pose = Gait.pose(phase: 0, amount: 0, seat: 1, bearing: .easy, shift: 0)
                default: pose = Gait.pose(phase: 0.3, amount: Gait.amount(speed: 2.4), seat: 0, bearing: .easy, shift: 0, hurry: 1)
                }
            }
            let origin = base + frame.right * ((Float(i) - 4.5) * 1.05 * ahead)
            kit.place(looks, pose, root: Mat4(columns: simd_cross(frame.up, forward), frame.up, forward, origin: origin), in: &batch)
        }
        scene.worldDraws.append(contentsOf: kit.draws(batch, lights: world.chunks[chunk].lightIndices, ambient: world.chunks[chunk].ambient))
    }
}

/// Where the nose of a train rests, in metres along its platform.
private let berthStop = Float(Station.boxLength - Line.stopSetback)

/// A train as a platform sees it.
private struct Berth {
    /// Where its nose is, in metres along the platform (negative before it reaches it).
    var nose: Float
    var speed: Float
    /// How far its doors on the platform's side are open, 0…1.
    var doors: Float
    /// True for the driver's own train, whose passengers the service counts.
    var counted: Bool
    /// Which of the other trains it is; nil for the driver's own.
    var train: Riders.Key?

    var isBerthed: Bool { abs(nose - berthStop) < 4 && abs(speed) < 0.05 }
    var isComing: Bool { nose > -170 && nose < berthStop - 1 && speed > 0.4 }
}

/// One person.
private struct Agent {
    enum Intent {
        /// Waiting for a train, wherever they have chosen to.
        case wait
        /// Going to stand by a door of the train that is coming, or standing there.
        case door
        /// Getting in.
        case board
        /// Off the train and making for the way out.
        case leave
    }

    var at: SIMD2<Float>
    var heading: Float
    /// The way they turn to when they stand.
    var facing: Float
    var speed: Float = 0
    var intent = Intent.wait
    /// The points still to walk through, nearest first.
    var path: [SIMD2<Float>] = []
    /// Seconds before they set off: nobody moves the instant a train appears.
    var delay: Float = 0
    /// For someone who waits for the train to be nearly upon them before going to their door: how many
    /// metres before them its nose is when they set off (less than nothing: once it has gone by).
    var cue: Float?
    var hurried = false
    /// The car and the door they mean to board by.
    var car = 0
    var door = 0
    /// 0 standing … 1 sitting, and whether they mean to be sitting.
    var seat: Float = 0
    var sitting = false
    var looks: Looks
    /// m/s they walk at when nothing presses.
    var pace: Float
    var phase: Float
    var shift: Float
    var shiftRate: Float
    var headTurn: Float = 0
    /// Where they are looking, on the platform's own plan; nil for straight ahead. And seconds until they
    /// look somewhere else.
    var gaze: SIMD2<Float>?
    var glance: Float
    var pose = Pose()

    var isWalking: Bool { !path.isEmpty && delay <= 0 && cue == nil }
    /// True for those the service still counts as waiting on the platform.
    var isWaiting: Bool { intent == .wait || intent == .door }
}

/// One platform and its people.
@MainActor
private final class Platform {
    /// Where the nose of a train rests, and where its doors are behind that.
    static let stop = berthStop
    static let doorSetbacks: [Float] = [2.5, 7.3, 12.1]
    /// The way out: the middle of its mouth, and the cheek of it that trains come to first, which has the
    /// doorway people go out by. The doorway is this far behind the wall.
    static let wayOut = Float(Station.wayOut)
    static let cheek = wayOut - Float(World.passageWidth) / 2
    static let doorwayBehindWall = World.doorwayStart + World.doorwayWidth / 2
    static let edge = World.nosingX
    static var wall: Float { World.stationWall(at: World.platformY).x }
    /// Nobody waits nearer the edge than the far side of the tactile strip, nor walks nearer the wall than this.
    static let clearOfEdge = edge + 0.95
    static var clearOfWall: Float { wall - 0.55 }
    /// Places to stand by a door, as (along from its middle, off): to either side of the doorway, never before it.
    static let places: [SIMD2<Float>] = [
        SIMD2(-1.3, 3.80), SIMD2(1.3, 3.80), SIMD2(-1.75, 4.35), SIMD2(1.75, 4.35), SIMD2(-1.0, 4.55), SIMD2(1.0, 4.55),
        SIMD2(-2.15, 3.90), SIMD2(2.15, 3.90), SIMD2(-1.5, 5.05), SIMD2(1.5, 5.05), SIMD2(-0.5, 5.25), SIMD2(0.5, 5.25),
        SIMD2(-2.3, 4.7), SIMD2(2.3, 4.7)
    ]

    private enum Phase { case quiet, expecting, exchanging }

    let side: Int
    private(set) var agents: [Agent] = []
    private var random: SeededRandom
    private var phase = Phase.quiet
    /// Seats along the wall, as (along, off), and whether each is taken.
    private let seats: [SIMD2<Float>]
    private var seatTaken: [Bool]
    /// Stretches of the wall where furniture stands: nobody waits there.
    private let furniture: [ClosedRange<Float>]
    /// How many people this platform holds when no service counts them, and how the cars share them.
    private let ownSize: Int
    private var shares: [Double]
    /// How many have taken a place at each door (car × 3 + door).
    private var placed = [Int](repeating: 0, count: Rame.cars.count * Rame.doorsPerSide)
    /// How many of those the service has moved have been shown, car by car.
    private var shownOut = [Int](repeating: 0, count: Rame.cars.count)
    private var shownIn = [Int](repeating: 0, count: Rame.cars.count)
    /// For a train whose passengers nobody counts: those still to come out, and the clocks of its doorways.
    private var toAlight = 0
    /// True for a platform of the driver's own track, whose people the service counts.
    private var counted = false
    /// True while the train at the platform has its own people shown: they get out of it by themselves.
    var ridersShown = false
    /// Where the nose of the train at the platform is, in metres along it: its doors are behind that.
    private var nose = Platform.stop
    /// Whether a train stands at the platform with its doors open.
    private var doorsOpen = false
    /// Those who have just stepped into the train: where along the platform, and who.
    private var boarders: [(along: Float, looks: Looks)] = []
    private var doorClock: Float = 0
    private var exchangeClock: Float = 0
    private var arrivalClock: Float = 1
    private var strollClock: Float = 4
    private var nextDoor = 0

    init(side: Int, seed: UInt64, desired: Int?, shares: [Double]?, berth: Berth?, exchange: PassengerExchange?) {
        self.side = side
        random = SeededRandom(seed)
        // The bays of this wall, in this platform's own measure.
        let kinds = side > 0 ? World.baysRight : World.baysLeft
        var seats: [SIMD2<Float>] = [], furniture: [ClosedRange<Float>] = []
        let seatOff = World.stationWall(at: 1.5).x - 0.44
        for bay in 0..<World.bayCount where kinds[bay] == .sign {
            let middle = World.bayStart + World.bayPitch * (Double(bay) + 0.5)
            let centre = Float(side > 0 ? middle : Station.boxLength - middle)
            for place in 0..<4 { seats.append(SIMD2(centre + (Float(place) - 1.5) * 0.54, seatOff)) }
            furniture.append((centre - 1.5)...(centre + 1.5))
        }
        for bin in World.binPositions {
            let centre = Float(side > 0 ? bin : Station.boxLength - bin)
            furniture.append((centre - 0.7)...(centre + 0.7))
        }
        self.seats = seats
        seatTaken = [Bool](repeating: false, count: seats.count)
        self.furniture = furniture
        ownSize = 6 + random.int(26)
        self.shares = shares ?? Rame.cars.map { _ in 1.0 / Double(Rame.cars.count) }

        // Whoever is waiting is already there. If a train stands with its doors open, they are at its doors.
        let open = berth.map { $0.isBerthed && $0.doors > 0.55 } ?? false
        for _ in 0..<(desired ?? ownSize) {
            guard var agent = newcomer() else { continue }
            if open {
                takeDoor(&agent)
                if let last = agent.path.last { agent.at = last }
                agent.path = []
                agent.delay = 0
                agent.heading = agent.facing
            } else if let seat = seatTaken.indices.filter({ !seatTaken[$0] }).drawn(&random), random.chance(0.16) {
                seatTaken[seat] = true
                agent.at = seats[seat]
                agent.sitting = true
                agent.seat = 1
                agent.facing = -.pi / 2
                agent.heading = agent.facing
            }
            agents.append(agent)
        }
        if open {
            phase = .exchanging
            exchangeClock = 6
            if let exchange {
                shownOut = exchange.alighted
                shownIn = exchange.boarded
            }
        }
    }

    func census() -> Crowd.Census {
        var census = Crowd.Census()
        for (i, a) in agents.enumerated() {
            if a.isWaiting {
                census.waiting += 1
                census.nearestEdge = min(census.nearestEdge, a.at.y - Platform.edge)
            }
            if a.intent == .leave {
                census.leaving += 1
                if a.speed < 0.05 { census.held += 1 }
            }
            if a.speed > 0.2 { census.walking += 1 }
            if !doorsOpen && a.at.y < Platform.edge - 0.1 { census.overEdge += 1 }
            guard a.isWaiting, a.speed < 0.05 else { continue }
            for b in agents[(i + 1)...] where b.isWaiting && b.speed < 0.05 {
                census.closest = min(census.closest, simd_distance(a.at, b.at))
            }
        }
        return census
    }

    // MARK: Places

    private func doorAlong(_ car: Int, _ door: Int) -> Float {
        nose - Float(car) * Float(TrainSpec.carLength) - Platform.doorSetbacks[door]
    }

    /// Hands over those who have stepped into the train since this was last asked.
    func takeBoarders() -> [(along: Float, looks: Looks)] {
        defer { boarders.removeAll(keepingCapacity: true) }
        return boarders
    }

    /// Someone has stepped out of the train `along` metres down the platform: they are one of the
    /// platform's people now, and make for the way out.
    func receive(along: Float, looks: Looks) {
        var agent = Agent(at: SIMD2(along, Platform.edge - 0.06), heading: .pi / 2, facing: .pi / 2, intent: .leave, looks: looks,
                          pace: random.range(1.2, 1.65) * (looks.height / Figure.height).squareRoot(), phase: random.unit(),
                          shift: 0, shiftRate: 1, glance: 9)
        agent.speed = agent.pace * 0.7
        agent.path = [SIMD2(along + random.range(-0.4, 0.4), Platform.edge + 1.2)] + wayToExit(from: along)
        agents.append(agent)
    }

    /// True where someone could stand: on the platform, behind the tactile strip, clear of the furniture and
    /// of the mouth of the way out, and not on top of anyone.
    private func isFree(_ p: SIMD2<Float>, room: Float = 0.7) -> Bool {
        guard p.x > 2.2, p.x < Float(Station.boxLength) - 2.2, p.y >= Platform.clearOfEdge, p.y <= Platform.clearOfWall else { return false }
        if p.y > Platform.clearOfWall - 0.75 && furniture.contains(where: { $0.contains(p.x) }) { return false }
        if abs(p.x - Platform.wayOut) < Float(World.passageWidth) / 2 + 0.4 && p.y > Platform.clearOfWall - 1.2 { return false }
        return !agents.contains { simd_distance_squared($0.path.last ?? $0.at, p) < room * room }
    }

    /// Somewhere to wait: opposite one of the cars, as the cars share those waiting, and oftener back
    /// towards the wall than out by the edge.
    private func waitingPlace(near: SIMD2<Float>? = nil) -> SIMD2<Float>? {
        for _ in 0..<24 {
            var p: SIMD2<Float>
            if let near {
                p = near + SIMD2(random.range(-9, 9), random.range(-2, 2))
            } else {
                var pick = random.unitDouble(), car = 0
                while car < shares.count - 1 && pick > shares[car] {
                    pick -= shares[car]
                    car += 1
                }
                p = SIMD2(Platform.stop - Float(car) * Float(TrainSpec.carLength) - random.range(0.3, 14.7),
                          Platform.clearOfEdge + (Platform.clearOfWall - Platform.clearOfEdge) * pow(random.unit(), 0.75))
            }
            p.y = min(max(p.y, Platform.clearOfEdge), Platform.clearOfWall)
            if isFree(p) { return p }
        }
        return nil
    }

    /// Someone new, standing where they have chosen to wait.
    private func newcomer() -> Agent? {
        guard let place = waitingPlace() else { return nil }
        let looks = Looks.drawn(&random)
        // Most wait facing the track; some look up the line for the train; a few face anywhere.
        let turn = random.unit()
        let facing: Float = turn < 0.6 ? -.pi / 2 + random.range(-0.5, 0.5) : (turn < 0.85 ? .pi + random.range(-0.45, 0.45) : random.range(-.pi, .pi))
        return Agent(at: place, heading: facing, facing: facing, looks: looks, pace: random.range(1.05, 1.5) * (looks.height / Figure.height).squareRoot(),
                     phase: random.unit(), shift: random.range(0, 6), shiftRate: random.range(0.5, 1.1), glance: random.range(0.5, 6))
    }

    /// Picks the door someone will board by, and sends them to stand beside it: the nearest door, or the
    /// next one along if a crowd has gathered there already.
    private func takeDoor(_ agent: inout Agent) {
        var best = (car: 0, door: 0, cost: Float.infinity)
        for car in Rame.cars.indices {
            for door in 0..<Rame.doorsPerSide {
                let cost = abs(doorAlong(car, door) - agent.at.x) + Float(placed[car * Rame.doorsPerSide + door]) * 1.1
                if cost < best.cost { best = (car, door, cost) }
            }
        }
        let slot = placed[best.car * Rame.doorsPerSide + best.door]
        placed[best.car * Rame.doorsPerSide + best.door] += 1
        var place = Platform.places[slot % Platform.places.count]
        // Past the last place, people stand further back, behind the others.
        place.y += Float(slot / Platform.places.count) * 0.7 + random.range(-0.1, 0.1)
        place.x += random.range(-0.12, 0.12)
        let target = SIMD2(doorAlong(best.car, best.door) + place.x, min(place.y, Platform.clearOfWall))
        agent.car = best.car
        agent.door = best.door
        agent.intent = .door
        agent.path = [target]
        // They wait turned to the doorway.
        agent.facing = atan2(Platform.edge - target.y, doorAlong(best.car, best.door) - target.x)
        if agent.sitting { leaveSeat(&agent) }
    }

    private func leaveSeat(_ agent: inout Agent) {
        agent.sitting = false
        if let seat = seats.firstIndex(where: { simd_distance_squared($0, agent.at) < 0.04 }) { seatTaken[seat] = false }
    }

    // MARK: Step

    /// - Parameter desired: how many the service counts as waiting on this platform, for a platform of the
    ///   driver's own track; nil for the other, which keeps its own number.
    func step(dt: Float, berth: Berth?, desired: Int?, exchange: PassengerExchange?, shares: [Double]?) {
        if let shares { self.shares = shares }
        counted = desired != nil
        let berthed = berth?.isBerthed ?? false
        let open = berthed && (berth?.doors ?? 0) > 0.55
        let coming = berth?.isComing ?? false
        // The doors are where the train has stopped, which is not always quite on its mark.
        nose = berthed ? (berth?.nose ?? Platform.stop) : Platform.stop
        doorsOpen = berthed && (berth?.doors ?? 0) > 0.3

        switch phase {
        case .quiet:
            if coming || berthed { expect() }
        case .expecting:
            if open {
                beginExchange(counted: exchange != nil)
            } else if !coming && !berthed {
                settle()
            }
        case .exchanging:
            if !open { settle() }
        }
        if phase == .exchanging { carryExchange(dt: dt, exchange: exchange) }

        // The platform holds those the service counts as waiting there, or its own number. Whoever is missing
        // comes in by the way in: as the service counts them in, where it does, and otherwise sooner when a
        // train is at the platform. Whoever is too many has got into a train, or was never coming.
        let present = agents.filter(\.isWaiting).count
        let wanted = desired ?? (phase == .exchanging ? present : ownSize)
        arrivalClock -= dt
        if present < wanted && arrivalClock <= 0 {
            arrive(hurried: berthed || coming)
            if desired != nil {
                arrivalClock = wanted - present > 2 ? random.range(0.2, 0.5) : random.range(0.4, 1.2)
            } else {
                arrivalClock = berthed ? 0.45 : min(max(40 / Float(wanted - present), 0.6), 6) * random.range(0.6, 1.4)
            }
        } else if present > wanted, let surplus = agents.indices.filter({ agents[$0].isWaiting }).max(by: { agents[$0].at.y > agents[$1].at.y }) {
            if phase == .exchanging { board(surplus) } else { depart(surplus) }
        }

        // Now and then someone waiting walks a little way along, for no reason but waiting.
        strollClock -= dt
        if strollClock <= 0 {
            strollClock = random.range(5, 14)
            if phase == .quiet, let i = agents.indices.filter({ agents[$0].intent == .wait && !agents[$0].sitting && agents[$0].path.isEmpty }).drawn(&random),
               let place = waitingPlace(near: agents[i].at) {
                agents[i].path = [place]
                agents[i].delay = 0
                agents[i].hurried = false
            }
        }

        for i in agents.indices { move(i, dt: dt, berth: berth) }
        for agent in agents where agent.intent == .board && agent.path.isEmpty { boarders.append((agent.at.x, agent.looks)) }
        agents.removeAll { $0.intent == .board && $0.path.isEmpty || $0.intent == .leave && $0.path.isEmpty }
    }

    /// A train is coming: most of those waiting pick a door and, each in their own time, walk to it.
    private func expect() {
        phase = .expecting
        placed = [Int](repeating: 0, count: placed.count)
        for i in agents.indices where agents[i].intent == .wait {
            // A few stay where they are until the doors open.
            guard random.chance(0.88) else { continue }
            takeDoor(&agents[i])
            // Some go to their door as soon as they see the train. Most let it come: they move when it is
            // nearly upon them, or as it runs past.
            if random.chance(0.3) {
                agents[i].delay = random.range(0.3, 6)
            } else {
                agents[i].delay = 0
                agents[i].cue = random.range(-10, 42)
            }
        }
    }

    /// The doors are open.
    private func beginExchange(counted: Bool) {
        phase = .exchanging
        shownOut = [Int](repeating: 0, count: shownOut.count)
        shownIn = [Int](repeating: 0, count: shownIn.count)
        exchangeClock = 0
        doorClock = 0
        toAlight = counted ? 0 : 3 + random.int(18)
        // Those who had not moved yet do now.
        for i in agents.indices where agents[i].isWaiting {
            if agents[i].intent == .wait {
                takeDoor(&agents[i])
                agents[i].delay = random.range(0, 1.2)
            } else if agents[i].cue != nil {
                agents[i].cue = nil
                agents[i].delay = random.range(0, 1.2)
            }
        }
    }

    /// The doors have closed, or the train went through: whoever is left waits again where they stand.
    private func settle() {
        phase = .quiet
        for i in agents.indices where agents[i].intent == .door {
            agents[i].intent = .wait
            agents[i].delay = 0
            if agents[i].cue != nil {
                // They had not set off: they stay where they were.
                agents[i].cue = nil
                agents[i].path = []
            } else if let last = agents[i].path.last, last.y < Platform.clearOfEdge {
                // Not on the tactile strip: back behind it.
                agents[i].path = [SIMD2(last.x, Platform.clearOfEdge + 0.2)]
            }
            agents[i].facing = -.pi / 2 + random.range(-0.5, 0.5)
        }
        // Where the service does not count them in, nobody comes for a moment after a train has gone.
        if !counted { arrivalClock = random.range(4, 9) }
    }

    /// While the doors stand open: those getting out come out, and those getting in go in. For the driver's
    /// own train the service says how many, car by car, as it counts them. For another train some get out,
    /// as many as this platform chooses, and those waiting get in: as the service takes them off its count
    /// (`step`), where it counts them, and otherwise as fast as the doorways let them.
    private func carryExchange(dt: Float, exchange: PassengerExchange?) {
        exchangeClock += dt
        if let exchange {
            for car in shownOut.indices {
                while shownOut[car] < exchange.alighted[car] {
                    shownOut[car] += 1
                    // In a crowd not everyone is drawn: every one of them counts, one in two is seen.
                    if shownOut[car] % 2 == 0 || exchange.alighting[car] < 12 { alight(car: car) }
                }
                while shownIn[car] < exchange.boarded[car] {
                    shownIn[car] += 1
                    if let i = boarder(for: car) { board(i) }
                }
            }
        } else {
            doorClock -= dt
            guard doorClock <= 0 else { return }
            doorClock = random.range(0.2, 0.5)
            if toAlight > 0 {
                toAlight -= 1
                if !ridersShown { alight(car: random.int(Rame.cars.count)) }
            } else if exchangeClock > 2 && !counted {
                // Through fifteen doorways a crowd is in as soon as a few are: all of them in a dozen seconds.
                let waiting = agents.indices.filter { agents[$0].isWaiting && agents[$0].delay <= 0 }
                doorClock = min(max(11 / Float(max(waiting.count, 1)), 0.1), 0.5) * random.range(0.7, 1.3)
                if let i = waiting.min(by: { abs(agents[$0].at.y - Platform.edge) < abs(agents[$1].at.y - Platform.edge) }) { board(i) }
            }
        }
    }

    /// Whoever is to board next by a car: someone waiting at its doors, or failing that whoever is nearest.
    private func boarder(for car: Int) -> Int? {
        let waiting = agents.indices.filter { agents[$0].isWaiting }
        let middle = Platform.stop - (Float(car) + 0.5) * Float(TrainSpec.carLength)
        return waiting.filter { agents[$0].intent == .door && agents[$0].car == car }.min { agents[$0].at.y < agents[$1].at.y }
            ?? waiting.min { abs(agents[$0].at.x - middle) < abs(agents[$1].at.x - middle) }
    }

    /// Sends someone in by their door: across the edge and into the train, where they are seen no more.
    private func board(_ i: Int) {
        if agents[i].intent != .door { takeDoor(&agents[i]) }
        let door = doorAlong(agents[i].car, agents[i].door) + random.range(-0.45, 0.45)
        agents[i].intent = .board
        agents[i].delay = 0
        agents[i].cue = nil
        agents[i].hurried = agents[i].at.y > 5.2
        agents[i].path = [SIMD2(door, Platform.edge + 0.55), SIMD2(door, Platform.edge - 0.25)]
    }

    /// Someone steps out of a car and makes for the way out.
    private func alight(car: Int) {
        nextDoor = (nextDoor + 1) % Rame.doorsPerSide
        let door = doorAlong(car, nextDoor) + random.range(-0.5, 0.5)
        let looks = Looks.drawn(&random)
        var agent = Agent(at: SIMD2(door, Platform.edge - 0.2), heading: .pi / 2, facing: .pi / 2, intent: .leave, looks: looks,
                          pace: random.range(1.2, 1.65) * (looks.height / Figure.height).squareRoot(), phase: random.unit(),
                          shift: 0, shiftRate: 1, glance: 9)
        agent.speed = agent.pace * 0.7
        agent.path = [SIMD2(door + random.range(-0.4, 0.4), Platform.edge + 1.2)] + wayToExit(from: door)
        agents.append(agent)
    }

    /// Someone waiting gives up and leaves.
    private func depart(_ i: Int) {
        if agents[i].sitting { leaveSeat(&agents[i]) }
        agents[i].intent = .leave
        agents[i].delay = 0
        agents[i].cue = nil
        agents[i].path = wayToExit(from: agents[i].at.x)
    }

    /// The walk from somewhere along the platform out of the station: along the middle of the platform,
    /// round into the mouth of the way out, and through the doorway in its side, beyond which nobody is seen.
    private func wayToExit(from along: Float) -> [SIMD2<Float>] {
        let lane = random.range(4.3, 5.6)
        let mouth = Platform.wayOut + random.range(-0.4, 0.7)
        let turnIn = mouth + (along < mouth ? -1 : 1) * random.range(0.6, 1.4)
        let doorway = Platform.wall + Platform.doorwayBehindWall + random.range(-0.2, 0.2)
        return [SIMD2(turnIn, lane), SIMD2(mouth, Platform.wall - 0.15), SIMD2(Platform.cheek + 0.75, doorway), SIMD2(Platform.cheek - 1.7, doorway)]
    }

    /// Someone comes up from the way in and walks to where they will wait, or straight to a door if a
    /// train is there.
    private func arrive(hurried: Bool) {
        guard var agent = newcomer() else { return }
        let place = agent.at
        let mouth = Platform.wayOut + random.range(-0.4, 0.7)
        let doorway = Platform.wall + Platform.doorwayBehindWall + random.range(-0.2, 0.2)
        let wayIn = [SIMD2(Platform.cheek + 0.75, doorway), SIMD2(mouth, Platform.wall - 0.3)]
        agent.at = SIMD2(Platform.cheek - 1.5, doorway)
        agent.heading = 0
        agent.speed = agent.pace
        agent.path = wayIn + [place]
        agent.hurried = hurried
        if phase != .quiet {
            takeDoor(&agent)
            if let target = agent.path.last { agent.path = wayIn + [target] }
        }
        agents.append(agent)
    }

    // MARK: Movement

    /// The smaller turn from one heading to another.
    private static func turn(from: Float, to: Float) -> Float {
        var d = (to - from).truncatingRemainder(dividingBy: 2 * .pi)
        if d > .pi { d -= 2 * .pi }
        if d < -.pi { d += 2 * .pi }
        return d
    }

    private func move(_ i: Int, dt: Float, berth: Berth?) {
        var a = agents[i]
        a.delay = max(0, a.delay - dt)
        // Nobody steps off the platform unless a train stands there with its doors open. Whoever was on the
        // way to a door when it closed stops and waits where they are, behind the tactile strip; whoever
        // was already in the doorway is in.
        if a.intent == .board && !doorsOpen {
            if a.at.y > Platform.edge + 0.3 {
                a.intent = .wait
                a.hurried = false
                a.path = a.at.y < Platform.clearOfEdge ? [SIMD2(a.at.x, Platform.clearOfEdge + 0.1)] : []
                a.facing = -.pi / 2 + random.range(-0.4, 0.4)
            } else {
                a.path = []
            }
        }
        if let cue = a.cue, let berth, berth.nose > a.at.x - cue || berth.isBerthed {
            a.cue = nil
            a.delay = random.range(0, 0.9)
        }
        // Getting up takes a moment, and so does sitting down.
        let seatGoal: Float = a.sitting && !a.isWalking ? 1 : 0
        a.seat += min(max(seatGoal - a.seat, -1.3 * dt), 1.3 * dt)
        if a.sitting && a.isWalking { leaveSeat(&a) }

        if a.isWalking, a.seat < 0.08, let target = a.path.first {
            let to = target - a.at
            let distance = simd_length(to)
            let last = a.path.count == 1
            if distance < (last ? 0.1 : 0.4) {
                a.path.removeFirst()
            } else {
                var want = to / distance
                // Step round whoever is in the way, on the side that is already the nearer.
                var aside = SIMD2<Float>(0, 0)
                var blocked: Float = 0
                for j in agents.indices where j != i {
                    let d = agents[j].at - a.at
                    let gap = simd_length_squared(d)
                    guard gap < 0.72, gap > 1e-6, simd_dot(d, want) > 0 else { continue }
                    let near = 1 - gap.squareRoot() / 0.85
                    let left = want.x * d.y - want.y * d.x
                    aside += SIMD2(-want.y, want.x) * (left > 0 ? -near : near)
                    blocked = max(blocked, near * simd_dot(d, want) / gap.squareRoot())
                }
                want = simd_normalize(want + aside * 1.4)
                let turn = Platform.turn(from: a.heading, to: atan2(want.y, want.x))
                a.heading += min(max(turn, -3.6 * dt), 3.6 * dt)
                // Walk at their own pace, faster for a train about to leave, slower while turning or held
                // up, and ease to a stand at the place they are going to.
                var top = a.pace * (a.hurried ? 1.5 : 1) * (0.3 + 0.7 * max(0, cos(turn))) * (1 - 0.7 * blocked)
                if last { top = min(top, (2.2 * max(distance - 0.04, 0)).squareRoot() + 0.12) }
                a.speed += min(max(top - a.speed, -2.4 * dt), 1.6 * dt)
                // Stepping round someone takes nobody onto the tactile strip, nor into the wall: only those
                // getting in or out cross the one, and only the mouth of the way out opens in the other.
                let strip = Platform.clearOfEdge - 0.05, wall = Platform.wall - 0.35
                let clearOfStrip = a.at.y >= strip && a.intent != .board
                let inFrontOfWall = a.at.y <= wall
                a.at += SIMD2(cos(a.heading), sin(a.heading)) * (a.speed * dt)
                if clearOfStrip { a.at.y = max(a.at.y, strip) }
                if inFrontOfWall && abs(a.at.x - Platform.wayOut) > Float(World.passageWidth) / 2 - 0.3 { a.at.y = min(a.at.y, wall) }
            }
        } else {
            a.speed = max(0, a.speed - 2.6 * dt)
            let turn = Platform.turn(from: a.heading, to: a.facing)
            a.heading += min(max(turn, -1.7 * dt), 1.7 * dt)
        }
        // The stride keeps time with the ground covered, for legs of this person's length.
        let k = a.looks.height / Figure.height
        let amount = Gait.amount(speed: a.speed / k)
        if amount > 0 {
            a.phase += a.speed * dt / (Gait.stride(amount: amount) * k)
            a.phase -= floor(a.phase)
        }
        a.shift += a.shiftRate * dt

        // Where they look: at the train as it comes in, or up the line for it, or nowhere in particular.
        a.glance -= dt
        if let berth, berth.nose > -120, berth.nose < Platform.stop + 20, abs(berth.speed) > 0.3, a.intent != .leave {
            a.gaze = SIMD2(min(berth.nose, a.at.x + 12), Float(Line.trackOffset))
        } else if a.glance <= 0 {
            a.glance = random.range(2.5, 9)
            let pick = random.unit()
            a.gaze = pick < 0.45 ? SIMD2(-40, Float(Line.trackOffset)) : (pick < 0.75 ? nil : a.at + SIMD2(random.range(-6, 6), random.range(-3, 1)))
        }
        var look: Float = 0
        if let gaze = a.gaze, a.speed < 0.9 || a.intent == .door {
            // A positive turn of the head is to the person's left, which is towards a smaller heading.
            look = -Platform.turn(from: a.heading, to: atan2(gaze.y - a.at.y, gaze.x - a.at.x))
            look = min(max(look, -1.25), 1.25)
        }
        a.headTurn += (look - a.headTurn) * damp(4, dt)

        a.pose = Gait.pose(phase: a.phase, amount: amount, seat: a.seat, bearing: a.looks.bearing, shift: a.shift, hurry: a.hurried && a.speed > 1.6 ? 1 : 0)
        a.pose.headTurn = a.headTurn
        agents[i] = a
    }
}

private extension Array {
    /// One of the elements, drawn with the game's own random numbers.
    func drawn(_ random: inout SeededRandom) -> Element? {
        isEmpty ? nil : self[random.int(count)]
    }
}
