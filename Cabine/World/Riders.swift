//
//  Riders.swift
//  Cabine
//
//  The people inside the other trains. Each train near the driver has its own: sitting on the benches along
//  the walls, standing in the vestibules. When the train stands at a platform with its doors open, those
//  who are getting out stand up, walk down the car to the nearest doorway on the platform side, which is
//  always the train's right, and step out, where the platform takes them on as its own people and they make
//  for the way out. Those who get in from the platform come in by a doorway and find a seat, or a place to
//  stand. Nobody leaves a train by any other way: not by the doors of the far side, nor on to the track.
//
//  It is only what the driver sees, as Crowd.swift is: the service counts the passengers of the driver's own
//  train, and nobody counts these.
//
//  A person in a car is placed in the car's own plan: `x` metres to the right of its middle, as the train
//  runs, and `z` metres behind its front. A heading of 0 faces the front of the train, and a quarter turn
//  (+π/2) faces its right-hand side.
//

import Foundation
import simd

@MainActor
final class Riders {
    /// Which train: one of those ahead on the driver's track, or one of those on the other.
    struct Key: Hashable {
        let oncoming: Bool
        let id: Int
    }

    /// A train as the riders need to know it.
    struct Train {
        let key: Key
        let direction: Direction
        /// Travel distance of its nose, in its own direction, m.
        let head: Double
        /// How far its doors on the platform side are open, 0…1, and whether it stands at a platform.
        let doors: Float
        let berthed: Bool
    }

    /// Someone who has just stepped out of a train, for the platform to take on.
    struct Arrival {
        let train: Key
        /// Metres behind the nose of the train at which they stepped out.
        let behindNose: Float
        let looks: Looks
    }

    /// How far from the driver a train's people are kept, and how far they are drawn, in metres of line.
    static let reach = 420.0
    static let sight: Float = 150

    private var trains: [Key: Carriages] = [:]
    private var seed: UInt64 = 1

    func reset(seed: UInt64) {
        trains = [:]
        self.seed = seed
    }

    /// True for a train whose people are being shown.
    func has(_ key: Key) -> Bool { trains[key] != nil }

    /// How many people are in the trains at present.
    var count: Int { trains.values.reduce(0) { $0 + $1.riders.count } }

    /// For the self-test: how many people one train has, how many of them are sitting, and how many are
    /// where nobody may be: beyond a side wall anywhere but in a doorway of the right-hand side.
    func census(_ key: Key) -> (riders: Int, sitting: Int, strays: Int) {
        guard let carriages = trains[key] else { return (0, 0, 0) }
        let strays = carriages.riders.filter { rider in
            let inDoorway = RollingStock.doorCentres.contains { abs($0 - rider.at.y) < RollingStock.leafWidth }
            return rider.at.x < -1.0 || (rider.at.x > 1.0 && !inDoorway) || rider.at.y < 0 || rider.at.y > RollingStock.bodyLength
        }
        return (carriages.riders.count, carriages.riders.filter { $0.seat > 0.9 }.count, strays.count)
    }

    /// Moves everyone on by `dt` and returns those who have stepped out on to a platform.
    func update(dt: Float, trains near: [Train]) -> [Arrival] {
        var out: [Arrival] = []
        let wanted = Set(near.map(\.key))
        for key in trains.keys where !wanted.contains(key) { trains[key] = nil }
        for train in near {
            let carriages: Carriages
            if let existing = trains[train.key] {
                carriages = existing
            } else {
                carriages = Carriages(seed: seed &* 2_654_435_761 &+ UInt64(train.key.id) &* 97 &+ (train.key.oncoming ? 7 : 3))
                trains[train.key] = carriages
            }
            for (behindNose, looks) in carriages.step(dt: dt, doors: train.doors, berthed: train.berthed) {
                out.append(Arrival(train: train.key, behindNose: behindNose, looks: looks))
            }
        }
        return out
    }

    /// Someone steps into a train from the platform, `behindNose` metres behind its nose, by the doorway
    /// that is there.
    func admit(_ looks: Looks, to key: Key, behindNose: Float) {
        trains[key]?.admit(looks, behindNose: behindNose)
    }

    /// Adds the people of every train in sight to a scene.
    func draw(_ near: [Train], with kit: FigureKit, into scene: inout RenderScene, eye: DVec3, world: World, line: Line) {
        for train in near {
            guard let carriages = trains[train.key] else { continue }
            for car in 0..<TrainSpec.carCount {
                let pose = RollingStock.carPose(line: line, head: train.head, direction: train.direction, index: car)
                let origin = Vec3(pose.origin - eye)
                let middle = origin + pose.rotation * Vec3(0, 2, RollingStock.bodyLength / 2)
                guard simd_length(middle) < Riders.sight else { continue }
                let right = pose.rotation.columns.0, up = pose.rotation.columns.1, forward = -pose.rotation.columns.2
                var batch = FigureKit.Batch()
                for rider in carriages.riders where rider.car == car {
                    let facing = forward * cos(rider.heading) + right * sin(rider.heading)
                    let at = origin + right * rider.at.x + up * RollingStock.floorHeight - forward * rider.at.y
                    // Someone sitting still shows no legs through the windows: they are left out.
                    kit.place(rider.looks, rider.pose, root: Mat4(columns: simd_cross(up, facing), up, facing, origin: at), in: &batch,
                              legs: rider.seat < 0.98)
                }
                guard !batch.isEmpty else { continue }
                // The people of a saloon are lit by its own lighting, wherever the train is.
                let chainage = line.chainage(train.head - (Double(car) + 0.5) * TrainSpec.carLength, train.direction)
                scene.worldDraws.append(contentsOf: kit.draws(batch, lights: world.lightIndices(near: chainage),
                                                              ambient: world.ambient(at: chainage) + Vec3(0.40, 0.40, 0.36)))
            }
        }
    }
}

/// One person in a train.
private struct Rider {
    var car: Int
    /// In the car's plan: metres to the right of its middle and behind its front.
    var at: SIMD2<Float>
    var heading: Float
    /// The way they turn to at rest.
    var facing: Float
    var speed: Float = 0
    /// The points still to walk through, nearest first, and seconds before they set off.
    var path: [SIMD2<Float>] = []
    var delay: Float = 0
    /// True for someone getting out at the stop in hand.
    var leaving = false
    /// The seat they have, or are going to; and 0 standing … 1 sitting.
    var place: Int?
    var sitting = false
    var seat: Float = 0
    var looks: Looks
    var pace: Float
    var phase: Float
    var shift: Float
    var shiftRate: Float
    var pose = Pose()

    var isWalking: Bool { !path.isEmpty && delay <= 0 }
}

/// The five cars of one train and the people in them.
@MainActor
private final class Carriages {
    /// Half the width of the aisle people walk down, and how far outside the body someone has stepped out.
    static let aisle: Float = 0.24
    static let outside: Float = 1.42

    private(set) var riders: [Rider] = []
    private var random: SeededRandom
    /// The seats of each car, as (x, z) in its plan, and whether each is taken.
    private let seats: [[SIMD2<Float>]]
    private var taken: [[Bool]]
    private var exchanging = false

    init(seed: UInt64) {
        random = SeededRandom(seed)
        var seats: [[SIMD2<Float>]] = []
        for car in 0..<TrainSpec.carCount {
            // The first car has its driving end at the front; the last is the same car turned end for end.
            let last = car == TrainSpec.carCount - 1
            var places: [SIMD2<Float>] = []
            for bench in RollingStock.benches(cab: car == 0 || last) {
                var z = bench.lowerBound + 0.27
                while z <= bench.upperBound - 0.2 {
                    let behindFront = last ? RollingStock.bodyLength - z : z
                    places.append(SIMD2(RollingStock.benchOffset, behindFront))
                    places.append(SIMD2(-RollingStock.benchOffset, behindFront))
                    z += 0.52
                }
            }
            seats.append(places)
        }
        self.seats = seats
        taken = seats.map { [Bool](repeating: false, count: $0.count) }

        // Whoever is aboard is already there: this train is this full, give or take, from end to end.
        let load = random.range(0.22, 0.68)
        for car in 0..<TrainSpec.carCount {
            for place in seats[car].indices where random.chance(load * random.range(0.7, 1.3)) {
                var rider = newcomer(car: car, at: seats[car][place])
                sit(&rider, place)
                rider.seat = 1
                rider.heading = rider.facing
                riders.append(rider)
            }
            for _ in 0..<Int(load * random.range(0, 9)) {
                var rider = newcomer(car: car, at: standingPlace(car: car, near: random.range(1, RollingStock.bodyLength - 1)))
                rider.facing = random.range(-.pi, .pi)
                rider.heading = rider.facing
                riders.append(rider)
            }
        }
        for i in riders.indices { settle(i) }
    }

    private func newcomer(car: Int, at: SIMD2<Float>) -> Rider {
        var looks = Looks.drawn(&random)
        // Nobody's head goes through the ceiling.
        looks.height = min(looks.height, 1.80)
        return Rider(car: car, at: at, heading: 0, facing: 0, looks: looks, pace: random.range(0.9, 1.25), phase: random.unit(),
                     shift: random.range(0, 6), shiftRate: random.range(0.4, 0.9))
    }

    /// Gives someone a seat: they will face across the car from it.
    private func sit(_ rider: inout Rider, _ place: Int) {
        taken[rider.car][place] = true
        rider.place = place
        rider.sitting = true
        rider.facing = seats[rider.car][place].x > 0 ? -.pi / 2 : .pi / 2
    }

    /// Somewhere to stand in a car near `z` metres behind its front: in the aisle, clear of the others.
    private func standingPlace(car: Int, near z: Float) -> SIMD2<Float> {
        var best = SIMD2<Float>(0, z)
        for _ in 0..<10 {
            let p = SIMD2(random.range(-0.34, 0.34), min(max(z + random.range(-1.6, 1.6), 0.5), RollingStock.bodyLength - 0.5))
            best = p
            if !riders.contains(where: { $0.car == car && simd_distance_squared($0.path.last ?? $0.at, p) < 0.2 }) { break }
        }
        return best
    }

    /// The doorway of a car nearest to `z` metres behind its front.
    private func doorway(near z: Float) -> Float {
        RollingStock.doorCentres.min { abs($0 - z) < abs($1 - z) } ?? RollingStock.doorCentres[0]
    }

    /// The pose of someone who is not moving: it is kept until they move again.
    private func settle(_ i: Int) {
        riders[i].pose = Gait.pose(phase: riders[i].phase, amount: 0, seat: riders[i].seat, bearing: riders[i].looks.bearing, shift: riders[i].shift)
    }

    // MARK: Step

    /// Moves everyone on, and returns those who have stepped out: how far behind the nose, and who.
    func step(dt: Float, doors: Float, berthed: Bool) -> [(Float, Looks)] {
        let open = berthed && doors > 0.6
        if open && !exchanging {
            // The doors are open: some get out here. Each gets up in their own time and makes for the
            // nearest doorway of the platform side.
            exchanging = true
            let share = random.range(0.2, 0.45)
            for i in riders.indices where !riders[i].leaving && random.chance(share) {
                leave(i, delay: random.range(0, 4.5))
            }
        } else if !open && exchanging {
            // The doors are closing: whoever has not reached a doorway stays aboard after all.
            exchanging = false
            for i in riders.indices where riders[i].leaving && riders[i].at.x < 0.7 {
                riders[i].leaving = false
                riders[i].path = [standingPlace(car: riders[i].car, near: riders[i].at.y)]
                riders[i].facing = random.range(-.pi, .pi)
            }
        }

        var out: [(Float, Looks)] = []
        for i in riders.indices { move(i, dt: dt) }
        riders.removeAll { rider in
            // Through the doorway and on to the platform: the platform has them now.
            guard rider.leaving, rider.at.x > 1.22 else { return false }
            out.append((Float(rider.car) * Float(TrainSpec.carLength) + rider.at.y, rider.looks))
            return true
        }
        return out
    }

    /// Sends someone out by the nearest doorway on the right-hand side.
    private func leave(_ i: Int, delay: Float) {
        var r = riders[i]
        r.leaving = true
        r.delay = delay
        if let place = r.place {
            taken[r.car][place] = false
            r.place = nil
        }
        r.sitting = false
        let lane = random.range(-Carriages.aisle, Carriages.aisle)
        let door = doorway(near: r.at.y) + random.range(-0.36, 0.36)
        r.path = [SIMD2(lane, r.at.y), SIMD2(lane, door), SIMD2(0.8, door), SIMD2(Carriages.outside, door)]
        r.facing = .pi / 2
        riders[i] = r
    }

    /// Someone steps in from the platform by the doorway nearest to `behindNose`, and looks for a seat.
    func admit(_ looks: Looks, behindNose: Float) {
        let car = min(max(Int(behindNose / Float(TrainSpec.carLength)), 0), TrainSpec.carCount - 1)
        let local = behindNose - Float(car) * Float(TrainSpec.carLength)
        let door = doorway(near: local)
        let z = min(max(local, door - 0.45), door + 0.45)
        var looks = looks
        looks.height = min(looks.height, 1.80)
        var rider = Rider(car: car, at: SIMD2(1.12, z), heading: -.pi / 2, facing: random.range(-.pi, .pi), looks: looks,
                          pace: random.range(0.9, 1.25), phase: random.unit(), shift: random.range(0, 6), shiftRate: random.range(0.4, 0.9))
        rider.speed = 0.8
        let lane = random.range(-Carriages.aisle, Carriages.aisle)
        // A free seat not too far down the car, if there is one; or else a place to stand.
        let free = seats[car].indices.filter { !taken[car][$0] && abs(seats[car][$0].y - z) < 5.5 }
        if let place = free.min(by: { abs(seats[car][$0].y - z) < abs(seats[car][$1].y - z) }), random.chance(0.8) {
            let seat = seats[car][place]
            rider.path = [SIMD2(lane, z), SIMD2(lane, seat.y), seat]
            sit(&rider, place)
            rider.sitting = false       // not until they are there
        } else {
            let place = standingPlace(car: car, near: z)
            rider.path = [SIMD2(lane, z), place]
        }
        riders.append(rider)
    }

    private static func turn(from: Float, to: Float) -> Float {
        var d = (to - from).truncatingRemainder(dividingBy: 2 * .pi)
        if d > .pi { d -= 2 * .pi }
        if d < -.pi { d += 2 * .pi }
        return d
    }

    private func move(_ i: Int, dt: Float) {
        var r = riders[i]
        let wasStill = r.path.isEmpty && r.speed == 0 && (r.seat == 0 || r.seat == 1)
        r.delay = max(0, r.delay - dt)
        // Getting up takes a moment, and so does sitting down.
        let seatGoal: Float = r.sitting ? 1 : 0
        r.seat += min(max(seatGoal - r.seat, -1.2 * dt), 1.2 * dt)

        if r.isWalking, r.seat < 0.08, let target = r.path.first {
            let to = target - r.at
            let distance = simd_length(to)
            let last = r.path.count == 1
            if distance < (last ? 0.08 : 0.22) {
                r.path.removeFirst()
                // At their seat: they turn and sit.
                if r.path.isEmpty, r.place != nil, !r.leaving { r.sitting = true }
            } else {
                var want = to / distance
                // Give way to whoever is just ahead in the aisle: there is no room to pass.
                var held: Float = 0
                for j in riders.indices where j != i && riders[j].car == r.car {
                    let d = riders[j].at - r.at
                    let gap = simd_length_squared(d)
                    guard gap < 0.3, gap > 1e-6, simd_dot(d, want) > 0, riders[j].seat < 0.5 else { continue }
                    held = max(held, 1 - gap.squareRoot() / 0.55)
                    want += SIMD2(-want.y, want.x) * ((want.x * d.y - want.y * d.x) > 0 ? -0.5 : 0.5)
                }
                want = simd_normalize(want)
                // A heading of 0 is towards the front of the car, which is towards smaller z.
                let turn = Carriages.turn(from: r.heading, to: atan2(want.x, -want.y))
                r.heading += min(max(turn, -4.5 * dt), 4.5 * dt)
                var top = r.pace * (0.35 + 0.65 * max(0, cos(turn))) * (1 - 0.85 * held)
                if last && !r.leaving { top = min(top, (1.8 * max(distance - 0.03, 0)).squareRoot() + 0.1) }
                r.speed += min(max(top - r.speed, -2.4 * dt), 1.5 * dt)
                let before = abs(r.at.x)
                r.at += SIMD2(sin(r.heading), -cos(r.heading)) * (r.speed * dt)
                // Nobody walks through a bench, nor through the wall: further out than the aisle only to a
                // seat of their own, and out of the car only by a doorway, and then only to get out.
                let atDoor = RollingStock.doorCentres.contains { abs($0 - r.at.y) < RollingStock.leafWidth - 0.14 }
                let limit: Float = atDoor ? (r.leaving ? 2 : 1.05) : (r.place != nil && r.path.count <= 1 ? RollingStock.benchOffset : 0.42)
                let most = max(limit, before)
                r.at.x = min(max(r.at.x, -most), most)
            }
        } else {
            r.speed = max(0, r.speed - 2.6 * dt)
            let turn = Carriages.turn(from: r.heading, to: r.facing)
            r.heading += min(max(turn, -2.2 * dt), 2.2 * dt)
        }

        let k = r.looks.height / Figure.height
        let amount = Gait.amount(speed: r.speed / k)
        if amount > 0 {
            r.phase += r.speed * dt / (Gait.stride(amount: amount) * k)
            r.phase -= floor(r.phase)
        }
        // Someone who is not moving keeps the pose they had; everyone else is posed afresh.
        let still = r.path.isEmpty && r.speed == 0 && (r.seat == 0 || r.seat == 1) && abs(Carriages.turn(from: r.heading, to: r.facing)) < 0.01
        if !still || !wasStill {
            r.shift += r.shiftRate * dt
            r.pose = Gait.pose(phase: r.phase, amount: amount, seat: r.seat, bearing: r.looks.bearing, shift: r.shift)
        }
        riders[i] = r
    }
}
