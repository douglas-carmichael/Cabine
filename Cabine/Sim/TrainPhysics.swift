//
//  TrainPhysics.swift
//  Cabine
//
//  Longitudinal dynamics of a five-car rubber-tyred metro train, shared by the player's train and the
//  traffic around it, plus the automatic driver used for traffic and for "PA" (pilotage automatique).
//

import Foundation

enum TrainSpec {
    static let carCount = 5
    static let carLength = 15.0
    static let length = Double(carCount) * carLength
    static let width = 2.40
    /// Starting acceleration on the level at the nominal load, m/s²: published for the MP 89.
    static let maxAcceleration = 1.25
    /// m/s; above this, at the nominal load, the motors are power-limited (an estimate).
    static let baseSpeed = 9.5
    /// The MP 89 CC's top speed in service, published: the drive is cut above it.
    static let maxSpeed = 70.0 / 3.6
    static let serviceBrake = 1.25              // m/s² at F5 (an estimate)
    /// m/s², published as 6.4 km/h a second.
    static let emergencyBrake = 1.78
    static let seats = 130
    static let capacity = 560
    /// Distance from the nose of the train to the driver's eye.
    static let cabSetback = 1.92
    /// Distance from the nose to the middle of the cab's side window, where the stop marker should appear.
    static let markerSetback = 1.33

    // MARK: Mass, effort and resistance

    /// kg: the empty set, and the set with every place taken, which is the load its performance is quoted at.
    static let tare = Rame.cars.reduce(0) { $0 + $1.tare }
    static let nominalMass = tare + Double(capacity) * Rame.passengerMass
    /// What the other trains on the line, and the runs the timetable is made from, are taken to weigh: a
    /// third full.
    static let typicalMass = tare + Double(capacity) / 3 * Rame.passengerMass
    /// Rolling resistance of the tyres, N for every kg (so also m/s² of a train with no rotating parts).
    static let rollingResistance = 0.075
    /// Air resistance in a tunnel, N for every (m/s)².
    static let airResistance = 34.8
    /// Drag of a curve as a share of the train's weight, for every 1/m of curvature: 5 ‰ on a 100 m curve.
    static let curveResistance = 0.5
    /// N at the rail: the effort that starts the train at `maxAcceleration` on the level at the nominal load.
    static let startingEffort = nominalMass * (Rame.rotatingMass * maxAcceleration + rollingResistance)
    /// W at the rail: what that effort amounts to at the base speed, the most the drive gives.
    static let tractivePower = startingEffort * baseSpeed

    /// Effort demanded by each detent of the controller: index 0 = neutral, positive = power, negative = brake.
    static func effort(forNotch notch: Int) -> Double {
        switch notch {
        case 1: 0.30
        case 2: 0.55
        case 3: 0.80
        case 4...: 1.0
        case -1: -0.20
        case -2: -0.40
        case -3: -0.60
        case -4: -0.80
        case ...(-5): -1.0
        default: 0
        }
    }

    /// The detent whose effort is nearest to a command: what the controller shows while the automatic driver
    /// works it. Midway between two it is the stronger one. The lever leaves `current` only for a detent that
    /// is clearly nearer, so that a command hovering between two does not rock it. The emergency position is
    /// never the automatic driver's.
    static func notch(nearest command: Double, from current: Int) -> Int {
        let detents = -5...4
        let held = min(max(current, detents.lowerBound), detents.upperBound)
        func distance(_ notch: Int) -> Double { abs(effort(forNotch: notch) - command) }
        var nearest = held
        for notch in detents {
            let nearer = distance(notch) - distance(nearest)
            if nearer < -1e-9 || (nearer <= 1e-9 && abs(notch) > abs(nearest)) { nearest = notch }
        }
        return distance(nearest) < distance(held) - 0.04 ? nearest : held
    }

    /// N at the rail with the controller full forward: the drive is matched to the load, so that a notch
    /// gives the same acceleration whatever the train weighs, up to the nominal load and to its power.
    static func availableEffort(speed v: Double, mass: Double) -> Double {
        min(min(mass, nominalMass) * (Rame.rotatingMass * maxAcceleration + rollingResistance), tractivePower / max(v, 0.1))
    }

    /// Rolling and air resistance as a deceleration, m/s².
    static func resistance(speed v: Double, mass: Double = typicalMass) -> Double {
        (mass * rollingResistance + airResistance * v * v) / (mass * Rame.rotatingMass)
    }

    /// Drag of a curve as a deceleration, m/s², for a curvature in 1/m.
    static func curveDrag(curvature: Double) -> Double {
        9.81 * curveResistance * abs(curvature) / Rame.rotatingMass
    }

    /// What a gradient (rise over run) does to the train, m/s² along its direction of travel: negative uphill.
    static func gravity(grade: Double) -> Double {
        -9.81 * grade / (1 + grade * grade).squareRoot() / Rame.rotatingMass
    }
}

struct TrainBody: Sendable {
    /// Distance travelled by the nose of the train along its direction of travel.
    var position: Double
    var speed: Double = 0
    var acceleration: Double = 0
    /// Realised effort: +1 full power … -1 full service brake (lags the command).
    var effort: Double = 0
    /// 0 … 1 application of the emergency brake.
    var emergency: Double = 0
    var jerk: Double = 0
    /// kg, with the passengers aboard.
    var mass = TrainSpec.typicalMass
    /// What the last step asked of the drive and of the brakes, in m/s² (both positive). The technical model
    /// of the train turns these into forces, currents and pressures.
    var tractionDemand: Double = 0
    var serviceBrakeDemand: Double = 0
    var emergencyBrakeDemand: Double = 0
    /// What the track did to the train in the last step, in m/s² along its direction of travel: the pull of
    /// the gradient (negative uphill), and the rolling and air resistance and the drag of the curve (positive).
    var gravity: Double = 0
    var resistance: Double = 0
    var curveDrag: Double = 0
    /// The gradient (rise over run) and the curvature (1/m, unsigned) under the train, averaged over its cars.
    var gradient: Double = 0
    var curvature: Double = 0

    var tail: Double { position - TrainSpec.length }
    var isStopped: Bool { abs(speed) < 0.02 }

    /// Advances the train by `dt`.
    /// - Parameters:
    ///   - command: demanded effort, +1 … -1.
    ///   - emergencyBrake: vent the brake pipe (also cuts traction).
    ///   - tractionEnabled: false while an interlock (doors, trips) inhibits power.
    ///   - reverse: reverser set to "AR".
    ///   - grade: slope along the direction of travel at a distance travelled (rise over run).
    ///   - curvature: curvature of the track at a distance travelled (1/m, either sign).
    mutating func step(dt: Double, command: Double, emergencyBrake: Bool, tractionEnabled: Bool = true,
                       reverse: Bool = false, grade: (Double) -> Double, curvature bend: (Double) -> Double = { _ in 0 }) {
        var target = min(max(command, -1), 1)
        if (emergencyBrake || !tractionEnabled) && target > 0 { target = 0 }

        // Effort follows the command at a limited rate (jerk limiting and brake build-up time).
        let rate: Double
        if target > effort {
            rate = effort < 0 ? 2.4 : 1.1          // releasing brake / building power
        } else {
            rate = effort > 0 ? 3.5 : 1.7          // cutting power / applying brake
        }
        let delta = target - effort
        effort += min(max(delta, -rate * dt), rate * dt)
        let emergencyTarget = emergencyBrake ? 1.0 : 0.0
        let emergencyRate = emergencyBrake ? 4.0 : 1.4
        emergency += min(max(emergencyTarget - emergency, -emergencyRate * dt), emergencyRate * dt)

        // The track under the middle of each car: a train 75 m long is rarely all on one gradient.
        var slope = 0.0, bent = 0.0
        for car in 0..<TrainSpec.carCount {
            let u = position - (Double(car) + 0.5) * TrainSpec.carLength
            let g = grade(u)
            slope += g / (1 + g * g).squareRoot()
            bent += abs(bend(u))
        }
        gradient = slope / Double(TrainSpec.carCount)
        curvature = bent / Double(TrainSpec.carCount)

        // Everything below is a force at the rail divided by the mass that has to be accelerated, wheels,
        // gears and rotors included.
        let v = abs(speed)
        let inertia = mass * Rame.rotatingMass
        var traction = 0.0
        if effort > 0 {
            traction = effort * TrainSpec.availableEffort(speed: v, mass: mass) / inertia
            if reverse {
                traction = speed < -2.6 ? 0 : -traction
            } else if speed > TrainSpec.maxSpeed {
                traction = 0
            }
        }
        // The brakes are matched to the load too: a notch gives the same deceleration full or empty.
        let brake = min(max(-effort, 0) * TrainSpec.serviceBrake + emergency * TrainSpec.emergencyBrake, TrainSpec.emergencyBrake)
        tractionDemand = abs(traction)
        emergencyBrakeDemand = min(emergency * TrainSpec.emergencyBrake, brake)
        serviceBrakeDemand = brake - emergencyBrakeDemand
        gravity = -9.81 * gradient / Rame.rotatingMass
        resistance = TrainSpec.resistance(speed: v, mass: mass)
        curveDrag = v > 0.02 ? TrainSpec.curveDrag(curvature: curvature) : 0
        let drive = traction + gravity
        var friction = brake + resistance + curveDrag
        // Hill-hold: at rest with no power demanded, the brakes keep the train where it is.
        if v < 0.02 && effort <= 0 && target <= 0 { friction += TrainSpec.serviceBrake }

        let previous = acceleration
        var newSpeed: Double
        if v < 0.02 {
            // At rest the brakes and rolling resistance hold the train unless the net drive overcomes them,
            // and the holding brake lets go only to the motors: the train does not roll back down a gradient
            // while they take up the load.
            if abs(drive) <= friction || (drive < 0) != reverse {
                newSpeed = 0
            } else {
                newSpeed = speed + (drive - (drive > 0 ? friction : -friction)) * dt
            }
        } else {
            let s: Double = speed > 0 ? 1 : -1
            newSpeed = speed + (drive - s * friction) * dt
            if newSpeed * speed < 0 { newSpeed = 0 }        // friction cannot reverse the train
        }
        acceleration = (newSpeed - speed) / dt
        jerk = (acceleration - previous) / dt
        position += (speed + newSpeed) * 0.5 * dt
        speed = newSpeed
    }
}

/// Target-speed driver: runs up to the limit, obeys restrictions ahead and stops accurately at a target.
enum AutoDriver {
    static let planningDeceleration = 0.80
    /// Brake effort that holds the train once it has come to rest where it should.
    static let standingBrake = -0.7

    /// - Parameters:
    ///   - speed: current speed (m/s).
    ///   - limit: limit currently applying to the whole train.
    ///   - restrictions: lower limits ahead as (distance to their start, limit).
    ///   - stopDistance: distance from the nose to the point where it must come to rest, if any.
    ///   - grade: slope under the train along its direction of travel.
    /// - Returns: effort command, +1 … -1.
    static func command(speed v: Double, limit: Double, restrictions: [(distance: Double, limit: Double)],
                        stopDistance: Double?, grade: Double) -> Double {
        let b = planningDeceleration
        var allowed = max(limit - 0.9, 1.5)
        var required = 0.0
        for r in restrictions {
            let target = max(r.limit - 0.9, 1.5)
            let d = max(r.distance - 6, 0)
            allowed = min(allowed, (target * target + 2 * b * d).squareRoot())
            if target < v { required = max(required, (v * v - target * target) / (2 * max(d, 1))) }
        }
        if let stop = stopDistance {
            let d = max(stop, 0)
            // Final hold
            if d < 0.12 && v < 0.5 { return standingBrake }
            allowed = min(allowed, (2 * b * d).squareRoot() + 0.25)
            if d < 500 { required = max(required, v * v / (2 * max(d, 0.08))) }
            // Creep up to the mark instead of stopping short.
            if v < 0.7 && d > 0.6 { return d > 3 ? 0.45 : 0.25 }
        }
        let natural = TrainSpec.resistance(speed: v) - TrainSpec.gravity(grade: grade)     // deceleration when coasting

        if v > allowed || required > b * 0.75 {
            let needed = max(required, (v - allowed) * 0.6)
            let demand = (needed - natural) / TrainSpec.serviceBrake
            return -min(max(demand, 0), 1)
        }
        let gap = allowed - v
        if gap > 1.4 { return 1 }
        // Hold speed: enough power to balance resistance and gradient, trimmed by the remaining gap.
        let hold = natural / TrainSpec.maxAcceleration * max(v, TrainSpec.baseSpeed) / TrainSpec.baseSpeed
        return min(max(hold + (gap - 0.5) * 0.5, 0), 1)
    }
}
