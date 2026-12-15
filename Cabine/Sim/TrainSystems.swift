//
//  TrainSystems.swift
//  Cabine
//
//  The technical state of the player's rame. Each step it takes what the dynamics ask of the train (drive,
//  service brake, emergency brake) and works out what every part of an MP 89 CC is doing to deliver it: the
//  supply at the shoes, the three traction chains and their six motors, the blend of electric and disc
//  braking, the air system, the thirty doors, the auxiliaries, the saloons and the eighty tyres. It also
//  keeps the energy account, the service statistics, two minutes of history and a journal of events.
//
//  Nothing here feeds back into how the train moves: `TrainBody` remains the single source of the motion,
//  so the timetable, scoring and automatic driving behave exactly as they do without it.
//

import Foundation

struct TrainSystems: Sendable {

    // MARK: Inputs

    /// What the rest of the simulation tells the systems each step.
    struct Input: Sendable {
        var dt = 0.0
        /// Time of day, seconds.
        var clock = 0.0
        /// m/s along the direction of travel.
        var speed = 0.0
        /// m/s² along the direction of travel.
        var acceleration = 0.0
        /// Demands of the dynamics, m/s² (all positive).
        var tractionDemand = 0.0
        var serviceBrakeDemand = 0.0
        var emergencyBrakeDemand = 0.0
        /// What the track is doing to the train, from the dynamics: the gradient under it (rise over run), and
        /// in m/s² the pull of that gradient (negative uphill), the rolling and air resistance, and the drag
        /// of the curve.
        var gradient = 0.0
        var gravity = 0.0
        var resistance = 0.0
        var curveDrag = 0.0
        var passengers = 0
        /// The passengers in each car, leading car first: whole people, as the session counts them in and out.
        var carPassengers: [Int] = []
        var doors = DoorState()
        /// Curvature of the track under the train, 1/m.
        var curvature = 0.0
        /// Distance along the line, for the feeding substations.
        var chainage = 0.0
        /// 0 in tunnel … 1 in a station.
        var inStation = 0.0
        /// Power that other trains nearby are drawing, W: what the line can take back from this one.
        var lineDemand = 0.0
        var horn = false
        var headlights = true
        var cabLight = false
        /// How far the train has been put into service.
        var power = Power.live
        /// The train is not in service and stands on its parking brake, which is applied by springs and
        /// shows no pressure: its brake cylinders hold only what the driver asks for.
        var parked = false
        /// Where the DÉLESTAGE switch stands: true on 1, where the low-voltage load is shed.
        var shedding = false
    }

    /// How far a train has been put into service.
    enum Power: Sendable {
        /// Stabled: nothing runs but what the batteries keep alive.
        case asleep
        /// The batteries feed the control circuits and the cab; the line breakers are open, so nothing
        /// that runs off the line does: no converters, no compressors, no ventilation.
        case battery
        /// The line breakers are closed and everything runs.
        case live
    }

    // MARK: Parts

    struct Supply: Sendable {
        /// Voltage at the collector shoes.
        var voltage = Rame.lineVoltage
        /// Net current through the shoes, A: positive drawn from the line, negative returned to it.
        var current = 0.0
        /// Net power through the shoes, W: positive drawn from the line, negative returned to it. What the
        /// rheostats burn never reaches the shoes.
        var power = 0.0
        /// Share of the braking power that is being put to use rather than burnt in the rheostats, 0…1.
        var receptivity = 1.0
        /// Distance to the nearest substation, m.
        var substationDistance = 0.0
    }

    struct Motor: Sendable {
        /// N·m at the shaft: positive driving, negative braking.
        var torque = 0.0
        /// Shaft speed, rpm.
        var speed = 0.0
        /// A rms in each phase.
        var current = 0.0
        /// V rms between phases.
        var voltage = 0.0
        /// Stator frequency, Hz.
        var frequency = 0.0
        /// Slip frequency, Hz (negative when braking).
        var slip = 0.0
        /// W at the shaft.
        var power = 0.0
        var losses = 0.0
        var windingTemperature: Double
        var bearingTemperature: Double
    }

    /// How the GTO inverter is chopping: free-running PWM at low speed, then patterns locked to the output
    /// frequency with fewer and fewer pulses, and plain six-step above base speed.
    enum Modulation: Sendable { case blocked, asynchronous, ninePulse, fivePulse, threePulse, fullWave }

    /// Where the energy of the electric brake is going.
    enum BrakeMode: Sendable { case none, regenerative, mixed, rheostatic }

    /// One motor car's traction chain: line breaker, input filter, inverter, braking rheostat, two motors.
    struct TractionUnit: Sendable {
        let car: Int
        var breakerClosed = true
        var filterVoltage = Rame.lineVoltage
        /// A in the DC link: positive drawn, negative produced by the motors.
        var current = 0.0
        /// W at the DC link.
        var power = 0.0
        /// N at the rail from this car: positive driving, negative braking.
        var effort = 0.0
        var modulation = Modulation.blocked
        var brakeMode = BrakeMode.none
        var inverterTemperature: Double
        /// W being burnt in the braking rheostat.
        var rheostatPower = 0.0
        var rheostatTemperature: Double
        /// Front bogie, rear bogie.
        var motors: [Motor]
    }

    struct CarBrake: Sendable {
        /// Brake cylinder pressure, bar.
        var cylinder = 0.0
        /// N held back by the discs of this car.
        var frictionForce = 0.0
        /// N held back by this car's motors.
        var electricForce = 0.0
        /// °C, one per bogie.
        var discTemperature: [Double]
        /// mm of lining left, one per bogie.
        var padThickness: [Double]
    }

    struct Compressor: Sendable {
        let car: Int
        var running = false
        /// The lead compressor starts first; the duty passes to the other one after every cycle.
        var lead: Bool
        /// Hours on the meter.
        var hours: Double
        var starts: Int
        /// Seconds run since the service began.
        var runTime = 0.0
        /// Delivery temperature, °C.
        var temperature: Double
    }

    struct Air: Sendable {
        /// Main reservoir pipe, bar.
        var mainReservoir = 8.6
        var compressors: [Compressor]
        /// Air springs of the secondary suspension, bar, one per bogie. They follow the load of the car and
        /// are what the load-weighing reads.
        var suspension: [Double]
    }

    struct Door: Sendable {
        /// 0 closed … 1 fully open.
        var position = 0.0
        var locked = true
        var cycles: Int
        /// A drawn by the operator from the 72 V supply.
        var current = 0.0
        /// How late this door starts, as a share of the travel: no two operators are quite alike.
        let lag: Double
    }

    /// Static converter of an S car: 750 V to the 400 V three-phase and 72 V DC auxiliary supplies.
    struct Converter: Sendable {
        let car: Int
        /// A taken from the line.
        var inputCurrent = 0.0
        /// W supplied at 400 V three-phase.
        var acLoad = 0.0
        /// W supplied at 72 V.
        var dcLoad = 0.0
        var temperature: Double
    }

    struct Battery: Sendable {
        let car: Int
        var voltage = 81.0
        /// A, positive while charging.
        var current = 0.0
        /// 0…1
        var charge: Double
        var temperature: Double
    }

    struct Saloon: Sendable {
        var passengers = 0.0
        var temperature: Double
        /// 0 stopped, 1 low, 2 high.
        var ventilation = 1
    }

    struct Tyre: Sendable {
        /// Inflation pressure at 20 °C, bar.
        let coldPressure: Double
        /// How hard this tyre works compared with its neighbours.
        let share: Double
        var pressure: Double
        var temperature: Double
        /// mm of tread left.
        var tread: Double
    }

    struct Bogie: Sendable {
        let car: Int
        let motored: Bool
        /// Front left, front right, rear left, rear right.
        var loadTyres: [Tyre]
        var guideTyres: [Tyre]
        /// Wheel bearings, °C.
        var hubTemperature: Double
        /// Oil of the reduction gear, °C (motor bogies).
        var gearTemperature: Double
        /// mm left on the positive collector shoes.
        var shoeThickness: Double
    }

    /// The train as a whole: how it is moving and every force on it, N at the rail. The efforts and
    /// resistances are positive; `gradient` is signed, negative when it holds the train back.
    struct Motion: Sendable {
        /// m/s and m/s² along the direction of travel.
        var speed = 0.0
        var acceleration = 0.0
        /// kg, with the passengers.
        var mass = 0.0
        var traction = 0.0
        var electricBrake = 0.0
        var frictionBrake = 0.0
        var rolling = 0.0
        var air = 0.0
        var curve = 0.0
        var gradient = 0.0
        /// Rise over run under the train, and the radius of the curve it is on (m; infinite on straight track).
        var slope = 0.0
        var radius = Double.infinity

        /// N: what is left to speed the train up or slow it down.
        var net: Double { traction - electricBrake - frictionBrake - rolling - air - curve + gradient }
        /// W at the rail: positive from the motors, negative into them.
        var power: Double { (traction - electricBrake) * abs(speed) }
        /// Share of the weight on the motor cars' tyres that their effort asks of the grip.
        var adhesion: Double {
            let weight = Rame.motorCars.reduce(0.0) { $0 + Rame.cars[$1].tare } * 9.81
            return max(traction, electricBrake) / max(weight * mass / TrainSpec.tare, 1)
        }
    }

    /// Joules since the service began.
    struct Energy: Sendable {
        /// Taken from the line at the shoes.
        var drawn = 0.0
        /// Returned to the line by the electric brake.
        var returned = 0.0
        /// Burnt in the braking rheostats.
        var rheostat = 0.0
        /// Used by the auxiliaries.
        var auxiliaries = 0.0
        /// Turned into heat by the discs.
        var friction = 0.0
        /// Delivered to the rail by the motors.
        var traction = 0.0
        /// Taken from the rail by the motors in braking.
        var electricBraking = 0.0
        /// Lost to the rolling of the tyres, to the air and to the curves.
        var resistance = 0.0
        /// Put into the climb: what the train has gained in height, as energy. Negative once it stands lower
        /// than it started.
        var potential = 0.0

        var net: Double { drawn - returned }
    }

    struct Statistics: Sendable {
        /// m
        var distance = 0.0
        /// Seconds in each state.
        var powering = 0.0
        var coasting = 0.0
        var braking = 0.0
        var standing = 0.0
        /// m/s
        var maxSpeed = 0.0
        var serviceBrakings = 0
        var emergencyBrakings = 0
        var doorCycles = 0
        var compressorStarts = 0
        /// W, A, V
        var peakPower = 0.0
        var peakCurrent = 0.0
        var minVoltage = Rame.lineVoltage
        var maxVoltage = Rame.lineVoltage
        /// °C
        var maxWinding = 0.0
        var maxDisc = 0.0
        var maxRheostat = 0.0

        var moving: Double { powering + coasting + braking }
    }

    /// One point of the two-minute record behind the graphs.
    struct Sample: Sendable, Identifiable {
        let id: Int
        /// Seconds since the service began.
        let time: Double
        /// km/h
        let speed: Double
        let voltage: Double
        /// kW through the shoes: positive drawn, negative returned.
        let power: Double
        /// kW in the rheostats.
        let rheostat: Double
        let cylinder: Double
        let reservoir: Double
    }

    enum EventKind: Sendable, Equatable {
        case inService(rame: Int)
        case compressorStarted(car: Int)
        case compressorStopped(car: Int)
        case doorsOpened(DoorSide)
        case doorsLocked
        case emergencyBrake
        case emergencyReleased
        case rheostaticBraking
        case lowLineVoltage(volts: Int)
        case mode(DrivingMode)
        case automaticDriving(engaged: Bool)
        case departure(station: String)
        case arrival(station: String)
        /// A step of the train's signing in to the network, or something that has happened to its link since.
        case link(PCCLink.Event)
        /// A step of putting the train into service is done.
        case prepared(Session.Preparation)
        /// The low-voltage load was shed, or taken up again (DÉLESTAGE).
        case loadShedding(on: Bool)
    }

    struct Event: Sendable, Identifiable {
        let id: Int
        /// Time of day, seconds.
        let clock: Double
        let kind: EventKind
    }

    // MARK: State

    private(set) var supply = Supply()
    /// One per motor car, front to back.
    private(set) var traction: [TractionUnit]
    /// One per car.
    private(set) var brakes: [CarBrake]
    private(set) var air: Air
    /// Fifteen doors a side, front to back.
    private(set) var leftDoors: [Door]
    private(set) var rightDoors: [Door]
    private(set) var converters: [Converter]
    private(set) var batteries: [Battery]
    private(set) var saloons: [Saloon]
    /// Two per car, front to back.
    private(set) var bogies: [Bogie]
    private(set) var cabTemperature = 22.4
    private(set) var cabCooling = false
    /// True while the low-voltage load is shed (DÉLESTAGE): the saloons are on their emergency lighting,
    /// and so is the cab's lamp; their ventilation and the cab's air conditioning are stopped. A train
    /// that is asleep has nothing to shed, wherever its switch stands.
    private(set) var shedding = false
    private(set) var motion = Motion()
    private(set) var energy = Energy()
    private(set) var statistics = Statistics()
    private(set) var history: [Sample] = []
    private(set) var journal: [Event] = []
    /// Air around the train, °C.
    private(set) var ambient = 21.5
    /// The set this is: its number, the numbers on its cars and what it had run when the service began.
    let rame: RameIdentity
    /// km on the set when the service began.
    var odometerAtStart: Double { rame.odometer }
    /// Total draw of the auxiliaries at the line, W.
    private(set) var auxiliaryPower = 0.0
    /// What the cab's instruments read: brake cylinder of the leading car and traction current of the leading motor car.
    private(set) var cabCylinder = 0.0
    private(set) var cabCurrent = 0.0

    private let substations: [Double]
    private var elapsed = 0.0
    private var clock = 0.0
    private var slowTime = 0.0
    private var sampleTime = 0.0
    private var sampleCount = 0
    private var eventCount = 0
    private var lastDoorPhase = DoorPhase.closed
    private var sinceBraking = 10.0
    private var wasEmergency = false
    private var rheostaticNoted = false
    private var lowVoltageNoted = false

    static let historyLength = 240
    static let sampleInterval = 0.5
    static let journalLength = 80

    // MARK: Setting up

    /// - Parameters:
    ///   - substations: where the line is fed, as distances along it.
    ///   - clock: time of day the service begins, seconds.
    ///   - seed: gives every tyre, door and meter its own history.
    ///   - rame: the set that works the service.
    init(substations: [Double], clock: Double, seed: UInt64, rame: RameIdentity) {
        self.substations = substations.sorted()
        self.clock = clock
        self.rame = rame
        var random = SeededRandom(seed &+ 0x21)
        // A set that has been out since the start of the morning peak: warm, not hot.
        traction = Rame.motorCars.map { car in
            TractionUnit(car: car, inverterTemperature: random.rangeDouble(41, 47), rheostatTemperature: random.rangeDouble(70, 110),
                         motors: (0..<Rame.motorsPerCar).map { _ in
                             Motor(windingTemperature: random.rangeDouble(62, 71), bearingTemperature: random.rangeDouble(38, 44))
                         })
        }
        brakes = Rame.cars.map { _ in
            CarBrake(discTemperature: [random.rangeDouble(34, 42), random.rangeDouble(34, 42)],
                     padThickness: [random.rangeDouble(9, 21), random.rangeDouble(9, 21)])
        }
        let lead = random.int(2)
        air = Air(compressors: Rame.trailerCars.enumerated().map { index, car in
            Compressor(car: car, lead: index == lead, hours: random.rangeDouble(18_000, 31_000).rounded(),
                       starts: 210_000 + random.int(160_000), temperature: random.rangeDouble(30, 38))
        }, suspension: [Double](repeating: 2.3, count: Rame.cars.count * 2))
        let doorCount = Rame.cars.count * Rame.doorsPerSide
        leftDoors = (0..<doorCount).map { _ in Door(cycles: 300_000 + random.int(90_000), lag: random.rangeDouble(0, 0.11)) }
        rightDoors = (0..<doorCount).map { _ in Door(cycles: 1_900_000 + random.int(400_000), lag: random.rangeDouble(0, 0.11)) }
        converters = Rame.trailerCars.map { Converter(car: $0, temperature: random.rangeDouble(40, 46)) }
        batteries = Rame.trailerCars.map { Battery(car: $0, charge: random.rangeDouble(0.90, 0.95), temperature: random.rangeDouble(25, 28)) }
        saloons = Rame.cars.map { _ in Saloon(temperature: random.rangeDouble(23.5, 24.5)) }
        bogies = Rame.cars.indices.flatMap { car in
            (0..<2).map { _ in
                let motored = Rame.cars[car].kind == .motor
                func tyres(cold: Double, warm: Double) -> [Tyre] {
                    (0..<4).map { _ in
                        let p = cold + random.rangeDouble(-0.22, 0.14)
                        let t = warm + random.rangeDouble(-2, 2)
                        return Tyre(coldPressure: p, share: random.rangeDouble(0.93, 1.07),
                                    pressure: TrainSystems.pressure(cold: p, at: t), temperature: t,
                                    tread: random.rangeDouble(5.5, Rame.newTread - 0.5))
                    }
                }
                return Bogie(car: car, motored: motored, loadTyres: tyres(cold: Rame.loadTyrePressure, warm: 38),
                             guideTyres: tyres(cold: Rame.guideTyrePressure, warm: 29),
                             hubTemperature: random.rangeDouble(33, 38), gearTemperature: random.rangeDouble(48, 56),
                             shoeThickness: random.rangeDouble(14, Rame.newShoe - 2))
            }
        }
        record(.inService(rame: rame.number))
    }

    // MARK: Readings

    /// Gauge pressure of a tyre that was inflated to `cold` bar at 20 °C, once it has warmed to `temperature`.
    static func pressure(cold: Double, at temperature: Double) -> Double {
        (cold + 1.013) * (temperature + 273.15) / 293.15 - 1.013
    }

    /// kg, with its passengers.
    func mass(ofCar car: Int) -> Double {
        Rame.cars[car].tare + saloons[car].passengers * Rame.passengerMass
    }

    var mass: Double { Rame.cars.indices.reduce(0) { $0 + mass(ofCar: $1) } }

    /// Passengers as a share of the car's capacity at four standing per square metre.
    func load(ofCar car: Int) -> Double {
        saloons[car].passengers / Double(Rame.cars[car].capacity)
    }

    /// What the load-weighing makes of the car's load from the pressure in its air springs, 0…1.
    func weighedLoad(ofCar car: Int) -> Double {
        let p = (air.suspension[car * 2] + air.suspension[car * 2 + 1]) / 2
        return clamp((p - TrainSystems.suspensionEmpty) / TrainSystems.suspensionSpan, 0, 1.3)
    }

    var compressorRunning: Bool { air.compressors.contains { $0.running } }
    /// W at the DC links of the three inverters: positive driving, negative braking.
    var tractionPower: Double { traction.reduce(0) { $0 + $1.power } }
    /// N at the rail.
    var tractiveEffort: Double { traction.reduce(0) { $0 + max($1.effort, 0) } }
    var electricBrakeForce: Double { brakes.reduce(0) { $0 + $1.electricForce } }
    var frictionBrakeForce: Double { brakes.reduce(0) { $0 + $1.frictionForce } }
    var rheostatPower: Double { traction.reduce(0) { $0 + $1.rheostatPower } }
    /// km on the set now.
    var odometer: Double { odometerAtStart + statistics.distance / 1000 }
    /// Net energy from the line for every kilometre run, kWh/km.
    var consumption: Double {
        statistics.distance > 50 ? energy.net / 3.6e6 / (statistics.distance / 1000) : 0
    }
    /// Share of the energy the motors took from the train in braking that went back to the line.
    var regenerationRate: Double {
        energy.drawn > 1 ? energy.returned / energy.drawn : 0
    }

    /// Leaves the train as one that has stood out of service: its air leaked down, its batteries part used.
    mutating func stable() {
        air.mainReservoir = 5.1
        for i in air.compressors.indices { air.compressors[i].running = false }
        for i in batteries.indices { batteries[i].charge = 0.86 }
    }

    /// For tools that put a train on the move: its brakes are off, as they would be by the time it had
    /// got up to that speed, where a train just placed would still show the brake that held it at rest.
    mutating func debugReleaseBrakes() {
        for car in brakes.indices { brakes[car].cylinder = 0 }
        cabCylinder = 0
    }

    /// Adds a line to the journal.
    mutating func record(_ kind: EventKind) {
        eventCount += 1
        journal.append(Event(id: eventCount, clock: clock, kind: kind))
        if journal.count > TrainSystems.journalLength { journal.removeFirst(journal.count - TrainSystems.journalLength) }
    }

    // MARK: Constants of the model

    /// The 72 V loads of a car, W: its lighting, and its control electronics. With the load shed the
    /// lighting is down to its emergency third. (Estimates, like the other ratings of the auxiliaries.)
    static let lightingLoad = 1_300.0
    static let emergencyLighting = lightingLoad / 3
    static let controlLoad = 700.0
    /// A from each battery of a train that is awake with its line breakers open, its load shed: the control
    /// electronics and the emergency lighting. With the full lighting burning each gives what that takes more.
    static let shedBatteryCurrent = 38.0
    /// W/K between a saloon and the tunnel when no fan turns: what its vents let through.
    private static let stillExchange = 450.0
    private static let suspensionEmpty = 2.1
    private static let suspensionSpan = 3.0
    /// Source of the line: no-load voltage, internal resistance of a substation, resistance of the bars and rails per metre.
    private static let noLoadVoltage = 780.0
    private static let substationResistance = 0.014
    private static let lineResistance = 0.000_021
    /// Motor: magnetising and torque-producing currents at rated torque and full flux, equivalent winding
    /// resistance, iron and windage losses at base speed, slip at rated torque.
    private static let magnetisingCurrent = 105.0
    private static let torqueCurrent = 290.0
    private static let windingResistance = 0.040
    private static let ironLoss = 3_500.0
    private static let windageLoss = 900.0
    private static let ratedSlip = 0.9
    /// W lost in the inverter for every ampere in a motor phase.
    private static let inverterLoss = 20.0

    // MARK: Step

    mutating func step(_ x: Input) {
        let dt = x.dt
        guard dt > 0 else { return }
        elapsed += dt
        clock = x.clock
        let v = abs(x.speed)
        // Tunnels run warmer than stations.
        ambient += (lerp(24.5, 21.0, x.inStation) - ambient) * damp(0.15, dt)

        seat(x)
        let total = mass
        let inertia = total * Rame.rotatingMass

        // What the dynamics ask for, as forces at the rail.
        let tractionForce = inertia * x.tractionDemand
        let serviceForce = inertia * x.serviceBrakeDemand
        let emergencyForce = inertia * x.emergencyBrakeDemand
        let emergency = x.emergencyBrakeDemand > 0.05

        // The electric brake does as much of the service braking as the motors can take; it fades out as
        // the train comes to rest, and is cut altogether in an emergency application.
        let shaftSpeed = v / Rame.wheelRadius * Rame.gearRatio
        let motorCount = Double(traction.count * Rame.motorsPerCar)
        let torqueLimit = min(Rame.brakingPeakTorque, Rame.brakingPeakPower / max(shaftSpeed, 1))
        let fade = smoothstep(Rame.electricBrakeFade.lowerBound, Rame.electricBrakeFade.upperBound, v)
        let electricLimit = motorCount * torqueLimit * Rame.gearRatio / (Rame.wheelRadius * Rame.gearEfficiency) * fade
        let electricForce = emergency ? 0 : min(serviceForce, electricLimit)

        // Traction chains
        let unitForce = (tractionForce - electricForce) / Double(traction.count)
        var drawn = 0.0, produced = 0.0
        for i in traction.indices {
            driveUnit(i, force: unitForce, shaftSpeed: shaftSpeed, dt: dt)
            if traction[i].power >= 0 { drawn += traction[i].power } else { produced -= traction[i].power }
        }

        // Friction brake: each car is asked for its share of the deceleration. The motor cars' electric
        // brake covers their own share first; what it has left over relieves the trailers.
        var motorShare = 0.0, trailerShare = 0.0
        for car in Rame.cars.indices {
            let share = mass(ofCar: car) / total
            if Rame.cars[car].kind == .motor { motorShare += share } else { trailerShare += share }
        }
        let motorDemand = serviceForce * motorShare, trailerDemand = serviceForce * trailerShare
        let motorRelief = motorDemand > 1 ? min(1, electricForce / motorDemand) : 0
        let trailerRelief = trailerDemand > 1 ? clamp((electricForce - motorDemand) / trailerDemand, 0, 1) : 0
        // At a stand a train in service is held by its service brake, until it takes power. One that has
        // not been put into service is held by its parking brake, and its cylinders are empty: so that a
        // brake test shows the brake coming on and going off again.
        let holding = v < 0.05 && x.tractionDemand <= 0 && !x.parked
        var airUsed = 0.0
        var friction = 0.0
        let fill = 1 - exp(-dt / 0.35)
        for car in Rame.cars.indices {
            let share = mass(ofCar: car) / total
            let motor = Rame.cars[car].kind == .motor
            let service = serviceForce * share * (1 - (motor ? motorRelief : trailerRelief))
            let urgent = emergencyForce * share
            let carInertia = mass(ofCar: car) * Rame.rotatingMass
            let filling = clamp(load(ofCar: car), 0, 1.2)
            // The load-weighing raises the cylinder pressure with the weight of the car.
            var target = service / (carInertia * TrainSpec.serviceBrake) * (Rame.serviceCylinder.empty + Rame.serviceCylinder.load * filling)
                + urgent / (carInertia * TrainSpec.emergencyBrake) * (Rame.emergencyCylinder.empty + Rame.emergencyCylinder.load * filling)
            if holding { target = max(target, Rame.holdingCylinder) }
            let before = brakes[car].cylinder
            brakes[car].cylinder += (target - before) * fill
            if brakes[car].cylinder > before { airUsed += (brakes[car].cylinder - before) * 0.009 }
            brakes[car].frictionForce = service + urgent
            brakes[car].electricForce = motor ? electricForce / Double(traction.count) : 0
            friction += service + urgent
            // Each bogie's discs take half the car's braking as heat.
            let heat = (service + urgent) * v / 2
            for b in 0..<2 {
                let t = brakes[car].discTemperature[b]
                brakes[car].discTemperature[b] += (heat - (45 + 14 * v) * (t - ambient)) / 95_000 * dt
                brakes[car].padThickness[b] = max(1, brakes[car].padThickness[b] - heat * dt * 2.5e-9)
            }
        }

        // The driver sheds the low-voltage load, or takes it up again.
        let shed = x.shedding && x.power != .asleep
        if shed != shedding {
            shedding = shed
            record(.loadShedding(on: shed))
        }

        // Auxiliaries, then the line: what the train draws, or what it can give back.
        updateAuxiliaries(x, dt: dt)
        let net = drawn + auxiliaryPower - produced
        var rheostat = 0.0
        var returned = 0.0
        if net < 0 {
            returned = min(-net, max(x.lineDemand, 0))
            rheostat = -net - returned
        }
        supply.receptivity = produced > 2_000 ? 1 - rheostat / produced : 1
        updateSupply(chainage: x.chainage, net: net, returned: returned, rheostat: rheostat, dt: dt)
        for i in traction.indices {
            let share = produced > 1 && traction[i].power < 0 ? -traction[i].power / produced : 0
            let burnt = rheostat * share
            traction[i].rheostatPower = burnt
            traction[i].filterVoltage = supply.voltage
            traction[i].current = traction[i].power / max(supply.voltage, 300)
            if traction[i].power >= -1_000 {
                traction[i].brakeMode = .none
            } else if burnt < 0.03 * -traction[i].power {
                traction[i].brakeMode = .regenerative
            } else if burnt > 0.97 * -traction[i].power {
                traction[i].brakeMode = .rheostatic
            } else {
                traction[i].brakeMode = .mixed
            }
            // The grids cool by themselves, and a fan cuts in once they are properly hot.
            let t = traction[i].rheostatTemperature
            let cooling = t > 120 ? 820.0 : 220.0
            traction[i].rheostatTemperature += (burnt - cooling * (t - ambient)) / 140_000 * dt
        }

        updateAir(x, used: airUsed, dt: dt)
        updateDoors(x.doors)

        slowTime += dt
        if slowTime >= 0.2 {
            updateRunningGear(speed: v, curvature: x.curvature, dt: slowTime)
            updateSaloons(doors: x.doors, ventilated: x.power == .live && !shedding, dt: slowTime)
            slowTime = 0
        }

        // Instruments in the cab
        cabCylinder = brakes[0].cylinder
        cabCurrent += (traction[0].current - cabCurrent) * (1 - exp(-dt / 0.25))

        // Energy and statistics
        energy.drawn += max(net, 0) * dt
        energy.returned += returned * dt
        energy.rheostat += rheostat * dt
        energy.auxiliaries += auxiliaryPower * dt
        energy.friction += friction * v * dt
        energy.traction += tractionForce * v * dt
        energy.electricBraking += electricForce * v * dt

        // The train as a whole. The dynamics give the gradient and the resistances as accelerations of the
        // same mass, wheels, gears and rotors included.
        let rolling = v > 0.02 ? total * TrainSpec.rollingResistance : 0
        let airDrag = TrainSpec.airResistance * v * v
        motion = Motion(speed: x.speed, acceleration: x.acceleration, mass: total, traction: tractionForce, electricBrake: electricForce,
                        frictionBrake: v > 0.02 ? friction : 0, rolling: rolling, air: airDrag, curve: inertia * x.curveDrag,
                        gradient: inertia * x.gravity, slope: x.gradient,
                        radius: abs(x.curvature) > 1e-5 ? 1 / abs(x.curvature) : .infinity)
        energy.resistance += (inertia * (x.resistance + x.curveDrag)) * v * dt
        energy.potential -= inertia * x.gravity * v * dt

        statistics.distance += v * dt
        statistics.maxSpeed = max(statistics.maxSpeed, v)
        let braking = x.serviceBrakeDemand > 0.05 || emergency
        if v < 0.05 {
            statistics.standing += dt
        } else if x.tractionDemand > 0.02 {
            statistics.powering += dt
        } else if braking {
            statistics.braking += dt
        } else {
            statistics.coasting += dt
        }
        // One braking for each approach, however often the brake is eased and reapplied on the way down.
        if braking {
            if sinceBraking > 4 && v > 1 { statistics.serviceBrakings += 1 }
            sinceBraking = 0
        } else {
            sinceBraking += dt
        }
        if emergency != wasEmergency {
            if emergency {
                statistics.emergencyBrakings += 1
                record(.emergencyBrake)
            } else {
                record(.emergencyReleased)
            }
            wasEmergency = emergency
        }
        statistics.peakPower = max(statistics.peakPower, net)
        statistics.peakCurrent = max(statistics.peakCurrent, supply.current)
        statistics.minVoltage = min(statistics.minVoltage, supply.voltage)
        statistics.maxVoltage = max(statistics.maxVoltage, supply.voltage)
        for unit in traction {
            statistics.maxRheostat = max(statistics.maxRheostat, unit.rheostatTemperature)
            for motor in unit.motors { statistics.maxWinding = max(statistics.maxWinding, motor.windingTemperature) }
        }
        for brake in brakes { statistics.maxDisc = max(statistics.maxDisc, brake.discTemperature[0], brake.discTemperature[1]) }

        // Journal: the first time each braking burns energy, and each time the line sags.
        if rheostat > 50_000 {
            if !rheostaticNoted { record(.rheostaticBraking) }
            rheostaticNoted = true
        } else if produced < 1_000 {
            rheostaticNoted = false
        }
        if supply.voltage < 650 {
            if !lowVoltageNoted { record(.lowLineVoltage(volts: Int(supply.voltage.rounded()))) }
            lowVoltageNoted = true
        } else if supply.voltage > 690 {
            lowVoltageNoted = false
        }

        sampleTime += dt
        if sampleTime >= TrainSystems.sampleInterval {
            // Keep the remainder, so that samples stay half a second apart whatever the step length.
            sampleTime -= TrainSystems.sampleInterval
            sampleCount += 1
            history.append(Sample(id: sampleCount, time: elapsed, speed: v * 3.6, voltage: supply.voltage,
                                  power: supply.power / 1000, rheostat: rheostat / 1000,
                                  cylinder: cabCylinder, reservoir: air.mainReservoir))
            if history.count > TrainSystems.historyLength { history.removeFirst(history.count - TrainSystems.historyLength) }
        }
    }

    // MARK: Passengers

    /// Each saloon holds the passengers the session counts in that car: those who got in by its doors, less
    /// those who got out, give or take the few who have walked through from the next car since. Without a
    /// count for each car, the train's passengers are shared out by the room each car has.
    private mutating func seat(_ x: Input) {
        if x.carPassengers.count == saloons.count {
            for car in saloons.indices { saloons[car].passengers = Double(x.carPassengers[car]) }
        } else {
            let places = Double(Rame.cars.reduce(0) { $0 + $1.capacity })
            for car in saloons.indices { saloons[car].passengers = Double(x.passengers) * Double(Rame.cars[car].capacity) / places }
        }
    }

    // MARK: Traction

    /// Works out one motor car's chain for the force it has to put on the rail (negative when braking).
    private mutating func driveUnit(_ i: Int, force: Double, shaftSpeed: Double, dt: Double) {
        let perMotor = force / Double(Rame.motorsPerCar)
        let active = abs(perMotor) > 60
        var electrical = 0.0
        var phaseCurrent = 0.0
        var frequency = 0.0
        let flux = shaftSpeed > Rame.motorBaseSpeed ? Rame.motorBaseSpeed / shaftSpeed : 1
        let rotorFrequency = shaftSpeed / (2 * .pi) * Rame.polePairs
        // The fan is on the shaft: the faster the motor turns, the better it cools.
        let cooling = 35 + 125 * min(shaftSpeed / Rame.motorBaseSpeed, 2)
        let windage = TrainSystems.windageLoss * pow(min(shaftSpeed / Rame.motorBaseSpeed, 2.2), 2)
        for m in traction[i].motors.indices {
            var motor = traction[i].motors[m]
            motor.speed = shaftSpeed * 60 / (2 * .pi)
            var heat = windage
            if active {
                // Gear losses are on the motor's side when driving and on the rail's side when braking.
                let torque = perMotor >= 0 ? perMotor * Rame.wheelRadius / (Rame.gearRatio * Rame.gearEfficiency)
                                           : perMotor * Rame.wheelRadius * Rame.gearEfficiency / Rame.gearRatio
                let ratio = torque / Rame.motorRatedTorque
                let iq = TrainSystems.torqueCurrent * ratio / flux
                let id = TrainSystems.magnetisingCurrent * flux
                motor.torque = torque
                motor.current = (iq * iq + id * id).squareRoot()
                motor.slip = TrainSystems.ratedSlip * ratio / (flux * flux)
                motor.frequency = max(rotorFrequency + motor.slip, 0)
                // Volts per hertz up to base speed (with a little boost for the winding resistance), then flat.
                motor.voltage = min(Rame.motorVoltage, Rame.motorVoltage * motor.frequency / Rame.motorBaseFrequency + 0.045 * motor.current)
                motor.power = torque * shaftSpeed
                let copper = 3 * TrainSystems.windingResistance * motor.current * motor.current
                let iron = TrainSystems.ironLoss * pow(motor.frequency / Rame.motorBaseFrequency, 1.3) * flux * flux
                motor.losses = copper + iron + windage
                heat = motor.losses
                electrical += motor.power + copper + iron + windage
                phaseCurrent += motor.current
                frequency = motor.frequency
            } else {
                // Coasting: the inverter is blocked and the motors turn unexcited.
                motor.torque = 0
                motor.current = 0
                motor.slip = 0
                motor.frequency = 0
                motor.voltage = 0
                motor.power = 0
                motor.losses = windage
            }
            motor.windingTemperature += (heat - cooling * (motor.windingTemperature - ambient)) / 240_000 * dt
            let bearing = ambient + 9 + 22 * min(shaftSpeed / Rame.motorBaseSpeed, 2.2)
            motor.bearingTemperature += (bearing - motor.bearingTemperature) * damp(1.0 / 280, dt)
            traction[i].motors[m] = motor
        }
        let inverterLoss = active ? 400 + TrainSystems.inverterLoss * phaseCurrent : 150
        traction[i].power = active ? electrical + inverterLoss : 0
        traction[i].effort = active ? force : 0
        let t = traction[i].inverterTemperature
        // The cooling fans run while the inverter is working or still hot.
        let fan = active || t > 52 ? 260.0 : 70.0
        traction[i].inverterTemperature += (inverterLoss - fan * (t - ambient)) / 60_000 * dt
        if !active {
            traction[i].modulation = .blocked
        } else if frequency < 22 {
            traction[i].modulation = .asynchronous
        } else if frequency < 34 {
            traction[i].modulation = .ninePulse
        } else if frequency < 45 {
            traction[i].modulation = .fivePulse
        } else if frequency < Rame.motorBaseFrequency {
            traction[i].modulation = .threePulse
        } else {
            traction[i].modulation = .fullWave
        }
    }

    // MARK: Supply

    private mutating func updateSupply(chainage: Double, net: Double, returned: Double, rheostat: Double, dt: Double) {
        // The train is fed from the substations either side of it, through the bars and the rails.
        var behind: Double?, ahead: Double?
        for s in substations {
            if s <= chainage { behind = chainage - s } else if ahead == nil { ahead = s - chainage }
        }
        var conductance = 0.0
        if let d = behind { conductance += 1 / (TrainSystems.substationResistance + TrainSystems.lineResistance * d) }
        if let d = ahead { conductance += 1 / (TrainSystems.substationResistance + TrainSystems.lineResistance * d) }
        let resistance = conductance > 0 ? 1 / conductance : 0.05
        supply.substationDistance = min(behind ?? .infinity, ahead ?? .infinity)

        let u = max(supply.voltage, 300)
        var target: Double
        if net >= 0 {
            target = TrainSystems.noLoadVoltage - net / u * resistance
        } else if rheostat > 1_000 {
            // Nothing more can be returned: the braking chopper holds the line at its ceiling.
            target = Rame.maximumLineVoltage
        } else {
            target = min(Rame.maximumLineVoltage, TrainSystems.noLoadVoltage + returned / u * 0.035)
        }
        target = max(target, 500)
        supply.voltage += (target - supply.voltage) * damp(9, dt)
        supply.power = net >= 0 ? net : -returned
        supply.current = supply.power / max(supply.voltage, 300)
    }

    // MARK: Auxiliaries

    private mutating func updateAuxiliaries(_ x: Input, dt: Double) {
        // 400 V three-phase: compressors, the fans of the traction equipment and of the saloons, the cab's air conditioning.
        var ac = 0.0
        for unit in traction {
            if unit.modulation != .blocked || unit.inverterTemperature > 52 { ac += 2_200 }
            if unit.rheostatTemperature > 120 { ac += 1_500 }
        }
        for saloon in saloons { ac += saloon.ventilation == 2 ? 2_400 : (saloon.ventilation == 1 ? 1_100 : 0) }
        // The cab is the one place on the train with refrigeration. It runs off the converters, and is one
        // of the loads that are shed.
        if x.power != .live || shedding {
            cabCooling = false
        } else if cabTemperature > 22.8 {
            cabCooling = true
        } else if cabTemperature < 21.8 {
            cabCooling = false
        }
        cabTemperature += ((ambient + 3.5 - cabTemperature) * 0.004 - (cabCooling ? 0.022 : 0)) * dt
        if cabCooling { ac += 2_600 }

        // 72 V: lighting, control electronics, door operators, headlights, and charging the batteries. With
        // the load shed the saloons are on their emergency lighting.
        let lighting = shedding ? TrainSystems.emergencyLighting : TrainSystems.lightingLoad
        var dc = Double(Rame.cars.count) * (lighting + TrainSystems.controlLoad)
        var doorCurrent = 0.0
        for door in leftDoors { doorCurrent += door.current }
        for door in rightDoors { doorCurrent += door.current }
        dc += doorCurrent * Rame.batteryVoltage
        if x.headlights { dc += 320 }
        // The cab's ceiling lamp is lighting too: at its emergency third with the load shed.
        let cabLamp = shedding ? 1.0 / 3 : 1.0
        if x.cabLight { dc += 60 * cabLamp }

        auxiliaryPower = 0
        guard x.power == .live else {
            // Off the line: the converters carry nothing, and the batteries feed what is awake. That is the
            // control electronics and the lighting, which is why the load is shed when they have to last.
            let lit = Double(Rame.cars.count) * (lighting - TrainSystems.emergencyLighting) / Double(batteries.count) / Rame.batteryVoltage
            let drain = x.power == .asleep ? 3.0 : TrainSystems.shedBatteryCurrent + lit + (x.headlights ? 4.4 : 0) + (x.cabLight ? 0.8 * cabLamp : 0)
            for i in converters.indices {
                converters[i].acLoad = 0
                converters[i].dcLoad = 0
                converters[i].inputCurrent = 0
                converters[i].temperature += (ambient + 2 - converters[i].temperature) * damp(1.0 / 240, dt)
                batteries[i].current = -drain
                batteries[i].charge = max(0, batteries[i].charge - drain * dt / (Rame.batteryCapacity * 3600))
                batteries[i].voltage = 74.5 + 3 * batteries[i].charge - 0.03 * drain
                batteries[i].temperature += (ambient + 2.5 - batteries[i].temperature) * damp(1.0 / 900, dt)
            }
            return
        }
        for i in converters.indices {
            var load = ac / Double(converters.count)
            if air.compressors[i].running { load += 15_000 }
            // Each battery floats on its converter, taking less and less as it fills.
            let charging = clamp((0.995 - batteries[i].charge) * 320, 0.6, 28)
            batteries[i].current = charging
            batteries[i].charge = min(1, batteries[i].charge + charging * dt / (Rame.batteryCapacity * 3600))
            batteries[i].voltage = 80.6 + 0.06 * charging
            batteries[i].temperature += (ambient + 2.5 + charging * 0.12 - batteries[i].temperature) * damp(1.0 / 900, dt)
            let direct = dc / Double(converters.count) + charging * batteries[i].voltage
            converters[i].acLoad = load
            converters[i].dcLoad = direct
            let input = (load + direct) / Rame.converterEfficiency
            converters[i].inputCurrent = input / max(supply.voltage, 300)
            converters[i].temperature += (ambient + 16 + input / 1_000 * 0.55 - converters[i].temperature) * damp(1.0 / 240, dt)
            auxiliaryPower += input
        }
    }

    // MARK: Air

    private mutating func updateAir(_ x: Input, used: Double, dt: Double) {
        var p = air.mainReservoir - used
        // The air springs follow the weight in each car, and filling them is what uses air at a station.
        for b in air.suspension.indices {
            let target = TrainSystems.suspensionEmpty + TrainSystems.suspensionSpan * clamp(load(ofCar: b / 2), 0, 1.3)
            let before = air.suspension[b]
            air.suspension[b] += (target - before) * damp(0.45, dt)
            if air.suspension[b] > before { p -= (air.suspension[b] - before) * 0.004 }
        }
        if x.horn { p -= 0.02 * dt }
        // No train is perfectly tight.
        p -= 0.0006 * dt * p / 9

        let lead = air.compressors.firstIndex { $0.lead } ?? 0
        let lag = lead == 0 ? 1 : 0
        // The compressors run off the converters: with the line breakers open there is nothing to run them.
        if x.power == .live {
            if p < Rame.compressorCutIn.lead { startCompressor(lead) }
            if p < Rame.compressorCutIn.lag { startCompressor(lag) }
        } else {
            for i in air.compressors.indices { air.compressors[i].running = false }
        }
        if p >= Rame.compressorCutOut && compressorRunning {
            for i in air.compressors.indices where air.compressors[i].running {
                air.compressors[i].running = false
                record(.compressorStopped(car: air.compressors[i].car))
            }
            // The other compressor takes the next turn.
            air.compressors[lead].lead = false
            air.compressors[lag].lead = true
        }
        for i in air.compressors.indices {
            if air.compressors[i].running {
                p += Rame.compressorRate * dt
                air.compressors[i].runTime += dt
                air.compressors[i].hours += dt / 3600
            }
            let target = air.compressors[i].running ? ambient + 64 : ambient + 4
            let rate = air.compressors[i].running ? 1.0 / 80 : 1.0 / 420
            air.compressors[i].temperature += (target - air.compressors[i].temperature) * damp(rate, dt)
        }
        air.mainReservoir = min(p, 10)
    }

    private mutating func startCompressor(_ i: Int) {
        guard !air.compressors[i].running else { return }
        air.compressors[i].running = true
        air.compressors[i].starts += 1
        statistics.compressorStarts += 1
        record(.compressorStarted(car: air.compressors[i].car))
    }

    // MARK: Doors

    private mutating func updateDoors(_ state: DoorState) {
        let moving = state.phase == .opening || state.phase == .closing
        for index in leftDoors.indices {
            TrainSystems.move(&leftDoors[index], active: state.side == .left, progress: state.progress, phase: state.phase, moving: moving)
            TrainSystems.move(&rightDoors[index], active: state.side == .right, progress: state.progress, phase: state.phase, moving: moving)
        }
        if state.phase != lastDoorPhase {
            if state.phase == .opening && lastDoorPhase == .closed {
                statistics.doorCycles += 1
                record(.doorsOpened(state.side))
            }
            if state.phase == .closed { record(.doorsLocked) }
            lastDoorPhase = state.phase
        }
    }

    private static func move(_ door: inout Door, active: Bool, progress: Double, phase: DoorPhase, moving: Bool) {
        let position = active ? clamp((progress - door.lag) / (1 - door.lag), 0, 1) : 0
        if position > 0 && door.position == 0 { door.cycles += 1 }
        let travelling = active && moving && position > 0 && position < 1
        door.position = position
        door.locked = position == 0 && (phase == .closed || !active)
        // The operator pulls hardest while the leaves are moving, and a little to hold them open.
        door.current = travelling ? 4.6 : (position > 0 ? 0.4 : 0)
    }

    // MARK: Running gear

    private mutating func updateRunningGear(speed v: Double, curvature: Double, dt: Double) {
        for b in bogies.indices {
            let car = bogies[b].car
            let weight = mass(ofCar: car) * 9.81
            // Rolling resistance turns into heat in the carcass; driving and braking add the slip of the tread.
            var unitEffort = 0.0
            if bogies[b].motored, let unit = traction.first(where: { $0.car == car }) {
                unitEffort = abs(unit.effort) / 2
            }
            let rolling = 0.0052 * weight / 8 * v
            let slip = 0.012 * unitEffort / 4 * v
            for t in bogies[b].loadTyres.indices {
                var tyre = bogies[b].loadTyres[t]
                let heat = (rolling + slip) * tyre.share
                tyre.temperature += (heat - (18 + 5.5 * v) * (tyre.temperature - ambient)) / 30_000 * dt
                tyre.pressure = TrainSystems.pressure(cold: tyre.coldPressure, at: tyre.temperature)
                tyre.tread = max(1.5, tyre.tread - v * dt * 6.4e-8 * (1 + unitEffort / 40_000))
                bogies[b].loadTyres[t] = tyre
            }
            // Guide tyres are pressed against the bars all the time, and harder on the outside of a curve.
            let lateral = mass(ofCar: car) * v * v * abs(curvature) / 4
            for t in bogies[b].guideTyres.indices {
                var tyre = bogies[b].guideTyres[t]
                let outside = (t % 2 == 0) == (curvature > 0)
                let heat = 0.011 * (3_500 + (outside ? lateral : 0)) * v * tyre.share
                tyre.temperature += (heat - (9 + 3 * v) * (tyre.temperature - ambient)) / 7_000 * dt
                tyre.pressure = TrainSystems.pressure(cold: tyre.coldPressure, at: tyre.temperature)
                tyre.tread = max(1.5, tyre.tread - v * dt * 4e-8 * (1 + lateral / 4_000))
                bogies[b].guideTyres[t] = tyre
            }
            let hub = ambient + 8 + min(1.6 * v, 36)
            bogies[b].hubTemperature += (hub - bogies[b].hubTemperature) * damp(1.0 / 240, dt)
            // 2.5 % of what goes through the reduction gear stays in its oil.
            let gear = bogies[b].motored ? ambient + 14 + 0.025 * unitEffort * v / 95 : ambient + 4
            bogies[b].gearTemperature += (gear - bogies[b].gearTemperature) * damp(1.0 / 480, dt)
            bogies[b].shoeThickness = max(2, bogies[b].shoeThickness - v * dt * 2e-6)
        }
    }

    // MARK: Saloons

    /// - Parameter ventilated: false while the fans have nothing to run on, or are shed: off the line, and
    ///   with the low-voltage load shed.
    private mutating func updateSaloons(doors: DoorState, ventilated: Bool, dt: Double) {
        for car in saloons.indices {
            var saloon = saloons[car]
            let filling = load(ofCar: car)
            // The fans go to full speed when the car is warm or busy.
            if !ventilated {
                saloon.ventilation = 0
            } else if saloon.temperature > 25.6 || filling > 0.45 {
                saloon.ventilation = 2
            } else if saloon.ventilation == 0 || (saloon.temperature < 24.8 && filling < 0.35) {
                saloon.ventilation = 1
            }
            // Every passenger is worth about 95 W; the lighting and equipment add the rest, less what the
            // lighting no longer gives when it is shed. Open doors let station air in.
            let heat = saloon.passengers * 95 + 1_600 - (shedding ? TrainSystems.lightingLoad - TrainSystems.emergencyLighting : 0)
            let fans = saloon.ventilation == 2 ? 2_300.0 : (saloon.ventilation == 1 ? 900.0 : TrainSystems.stillExchange)
            let exchange = fans + 1_500 * doors.progress
            saloon.temperature += (heat - exchange * (saloon.temperature - ambient)) / 1_600_000 * dt
            saloons[car] = saloon
        }
    }
}
