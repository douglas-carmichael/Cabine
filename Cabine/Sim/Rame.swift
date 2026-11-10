//
//  Rame.swift
//  Cabine
//
//  The trainset the technical model is built on: the RATP MP 89 CC in the five-car formation it runs in on
//  Ligne 6 of the Paris Métro. Its livery here is invented; the machinery under the floor is not.
//
//  Published figures (RATP data as reported in the French and English Wikipedia articles "MP 89" and on
//  Métropolitor):
//    · formation S-N-N-N-S, 75.4 m over five 15 m cars, 2.45 m wide, aluminium bodies with full gangways
//    · S cars are driving trailers and carry the air compressor and the static converter; N cars are motor
//      cars on two B' bogies, each bogie with one self-ventilated three-phase asynchronous motor
//      (Alstom 4 ELA 2848 C, 585 V, 1 100 kg) driving both axles through a 9.113 reduction
//    · 2 000 kW continuous for the eight motors of a six-car set, so 250 kW a motor; GTO voltage-source
//      inverters; 750 V DC collected by shoes on the guide bars, returned through the running rails
//    · electrodynamic regenerative braking backed by disc brakes; 144.2 t for six cars
//    · three double-leaf doors a side on every car, 1.65 m wide, with electric operators (Faiveley screw
//      drive on about half the fleet, Fersystem belt drive on the rest)
//    · load tyres inflated with nitrogen, each beside a steel safety wheel, with horizontal guide tyres
//
//  Everything else below (efficiencies, thermal constants, pressures, reservoir volumes, converter and
//  battery ratings, substation spacing) is not published at this level of detail. Those values are
//  engineering estimates of the usual order for a metro car of this generation, chosen so that the model
//  stays consistent with the figures above and with the train's dynamics in `TrainSpec`.
//

import Foundation

enum CarKind: Sendable {
    /// S: trailer with a driving cab, the compressor, the static converter and a battery.
    case drivingTrailer
    /// N: motor car with a traction inverter and one motor on each bogie.
    case motor
}

enum Rame {
    struct Car: Sendable {
        let name: String
        let kind: CarKind
        /// Empty mass in kg.
        let tare: Double
        /// Passengers at four standing per square metre.
        let capacity: Int
        let seats: Int
    }

    /// Leading car first. 144.2 t for the six-car set works out at about 21.6 t for a trailer and 25.25 t for
    /// a motor car; the five-car set is then 118.95 t empty.
    static let cars: [Car] = [
        Car(name: "S1", kind: .drivingTrailer, tare: 21_600, capacity: 104, seats: 23),
        Car(name: "N1", kind: .motor, tare: 25_250, capacity: 117, seats: 28),
        Car(name: "N2", kind: .motor, tare: 25_250, capacity: 118, seats: 28),
        Car(name: "N3", kind: .motor, tare: 25_250, capacity: 117, seats: 28),
        Car(name: "S2", kind: .drivingTrailer, tare: 21_600, capacity: 104, seats: 23)
    ]
    static let motorCars = cars.indices.filter { cars[$0].kind == .motor }
    static let trailerCars = cars.indices.filter { cars[$0].kind == .drivingTrailer }
    static let designation = "MP 89 CC"
    /// The MP 89 CC fleet: fifty-two sets, numbered 01 to 52 (published). Each service is worked by one of
    /// them: see `RameIdentity`.
    static let fleet = 52

    static let passengerMass = 70.0
    /// Inertia of wheels, gears and rotors, as a factor on the mass that has to be accelerated.
    static let rotatingMass = 1.07
    static let doorsPerSide = 3
    static let doorWidth = 1.65

    // MARK: Traction chain

    static let lineVoltage = 750.0
    /// Voltage the braking chopper holds the line to when nothing else is drawing current.
    static let maximumLineVoltage = 900.0
    static let gearRatio = 9.113
    static let gearEfficiency = 0.975
    /// Rolling radius of a loaded load tyre, in metres.
    static let wheelRadius = 0.49
    static let motorsPerCar = 2
    static let motorPower = 250_000.0           // W continuous
    static let motorVoltage = 585.0             // V between phases at and above base speed
    static let polePairs = 2.0
    /// Shaft speed in rad/s at `TrainSpec.baseSpeed`, where constant torque gives way to constant power.
    static let motorBaseSpeed = TrainSpec.baseSpeed / wheelRadius * gearRatio
    static let motorBaseFrequency = motorBaseSpeed / (2 * .pi) * polePairs
    static let motorRatedTorque = motorPower / motorBaseSpeed
    /// Short-time limits of the drive in braking.
    static let brakingPeakPower = 380_000.0     // W per motor
    static let brakingPeakTorque = 2_100.0      // N·m per motor
    /// The electric brake fades out between these speeds (m/s) and the discs take over.
    static let electricBrakeFade = 1.0...2.3

    // MARK: Friction brake and air

    /// Cylinder pressure for a full service application: empty car, and the extra for a full one.
    static let serviceCylinder = (empty: 2.6, load: 0.8)
    static let emergencyCylinder = (empty: 3.1, load: 0.8)
    static let holdingCylinder = 2.2
    /// Main reservoir pipe: the lead compressor cuts in first, the second joins if pressure keeps falling.
    static let compressorCutIn = (lead: 7.6, lag: 7.0)
    static let compressorCutOut = 9.0
    /// Pressure rise in bar per second with one compressor running.
    static let compressorRate = 0.0375

    // MARK: Auxiliaries

    static let batteryVoltage = 72.0
    static let batteryCapacity = 140.0          // Ah
    static let converterEfficiency = 0.92

    // MARK: Running gear

    /// Inflation pressures at 20 °C, in bar.
    static let loadTyrePressure = 9.0
    static let guideTyrePressure = 10.0
    static let newTread = 16.0                  // mm
    static let newBrakePad = 24.0               // mm
    static let newShoe = 40.0                   // mm of wear strip on a collector shoe
}

/// The set that works one service. Every service is given a set of its own from the fleet, with that set's
/// number, the numbers painted on its cars and the distance it has run.
///
/// The numbering is the RATP's (as the French Wikipedia article "MP 89" gives it): sets 01 to 52, and for
/// set n in five cars the cars 89 S (2n − 1), 89 N1 (2n − 1), 89 N2 (2n), 89 N1 (2n) and 89 S (2n). Set 04
/// is 89 S 007, 89 N1 007, 89 N2 008, 89 N1 008, 89 S 008. The distance run is an estimate: nobody
/// publishes a set's odometer.
struct RameIdentity: Sendable, Equatable {
    /// 1…52.
    let number: Int
    /// The numbers painted on the cars, leading car first.
    let cars: [String]
    /// km on the set when the service began.
    let odometer: Double

    /// As it is written on the desk and in the journal: two figures.
    var label: String { String(format: "%02d", number) }

    /// - Parameters:
    ///   - seed: what the service is drawn from: the same seed gives the same set.
    ///   - direction: which way the service runs. A set keeps its place on the line, so its odd-numbered
    ///     driving trailer leads one way and its even-numbered one the other.
    init(seed: UInt64, direction: Direction) {
        number = Int((seed &- 1) % UInt64(Rame.fleet)) + 1
        let odd = number * 2 - 1, even = number * 2
        let formation = [String(format: "89 S %03d", odd), String(format: "89 N1 %03d", odd), String(format: "89 N2 %03d", even),
                         String(format: "89 N1 %03d", even), String(format: "89 S %03d", even)]
        cars = direction == .forward ? formation : formation.reversed()
        // The first sets were delivered three years before the last, at about 85 000 km a year since.
        var random = SeededRandom(seed &* 0x9E37_79B9 &+ 0x52_41_4D_45)
        odometer = (2_300_000 + Double(Rame.fleet - number) * 4_900 + random.rangeDouble(0, 70_000)).rounded()
    }
}
