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
    static let maxAcceleration = 1.30           // m/s² at full power below base speed
    static let baseSpeed = 9.5                  // m/s; above this the motors are power-limited
    static let maxSpeed = 80.0 / 3.6
    static let serviceBrake = 1.25              // m/s² at F5
    static let emergencyBrake = 2.1             // m/s²
    static let seats = 130
    static let capacity = 560
    /// Distance from the nose of the train to the driver's eye.
    static let cabSetback = 1.92
    /// Distance from the nose to the middle of the cab's side window, where the stop marker should appear.
    static let markerSetback = 1.33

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

    /// Rolling and aerodynamic resistance in m/s².
    static func resistance(speed v: Double) -> Double {
        0.075 + 0.00022 * v * v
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
    /// What the last step asked of the drive and of the brakes, in m/s² (both positive). The technical model
    /// of the train turns these into forces, currents and pressures.
    var tractionDemand: Double = 0
    var serviceBrakeDemand: Double = 0
    var emergencyBrakeDemand: Double = 0

    var tail: Double { position - TrainSpec.length }
    var isStopped: Bool { abs(speed) < 0.02 }

    /// Advances the train by `dt`.
    /// - Parameters:
    ///   - command: demanded effort, +1 … -1.
    ///   - emergencyBrake: vent the brake pipe (also cuts traction).
    ///   - tractionEnabled: false while an interlock (doors, trips) inhibits power.
    ///   - reverse: reverser set to "AR".
    ///   - grade: slope along the direction of travel at a distance travelled (rise over run).
    mutating func step(dt: Double, command: Double, emergencyBrake: Bool, tractionEnabled: Bool = true,
                       reverse: Bool = false, grade: (Double) -> Double) {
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

        let v = abs(speed)
        var traction = 0.0
        if effort > 0 {
            traction = effort * TrainSpec.maxAcceleration * min(1, TrainSpec.baseSpeed / max(v, TrainSpec.baseSpeed))
            if reverse {
                traction = speed < -2.6 ? 0 : -traction
            } else if speed > TrainSpec.maxSpeed {
                traction = 0
            }
        }
        let brake = min(max(-effort, 0) * TrainSpec.serviceBrake + emergency * TrainSpec.emergencyBrake, TrainSpec.emergencyBrake)
        tractionDemand = abs(traction)
        emergencyBrakeDemand = min(emergency * TrainSpec.emergencyBrake, brake)
        serviceBrakeDemand = brake - emergencyBrakeDemand
        let g = (grade(position) + grade(position - TrainSpec.length / 2) + grade(position - TrainSpec.length)) / 3
        let gravity = -9.81 * g / (1 + g * g).squareRoot()
        let drive = traction + gravity
        var friction = brake + TrainSpec.resistance(speed: v)
        // Hill-hold: at rest with no power demanded, the brakes keep the train where it is.
        if v < 0.02 && effort <= 0 && target <= 0 { friction += TrainSpec.serviceBrake }

        let previous = acceleration
        var newSpeed: Double
        if v < 0.02 {
            // At rest the brakes and rolling resistance hold the train unless the net drive overcomes them.
            if abs(drive) <= friction {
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
        let gravity = -9.81 * grade
        let natural = TrainSpec.resistance(speed: v) - gravity      // deceleration when coasting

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
