//
//  CBTC.swift
//  Cabine
//
//  How the trains are kept apart: communications-based train control, in moving block.
//
//  Every train reports where it is by radio several times a second (PCCLink.swift). From those reports a
//  zone controller gives each train a movement authority: leave to run as far as a point it names, and no
//  further. That point is the rear of the train ahead, as that train last reported it, less what its report
//  may be out by and less a margin; or the end of the line. It moves forward as the train ahead does, so a
//  train follows the one ahead at the distance it needs to stop in and no more, where fixed blocks would
//  hold it a whole block back. This is what the published descriptions of CBTC call moving block ("the
//  protected section for each train is a 'block' that moves with and trails behind it"; the occupancy
//  counted for a train "must include a safety margin for location uncertainty": both from the English
//  Wikipedia article "Communications-based train control").
//
//  The train's own equipment holds the last authority it received and works out, at every moment, how fast
//  the train may be going and still stop short of the end of it: a braking curve, drawn from a deceleration
//  it can count on in any conditions and the time the brake takes to bite (the safe braking model of the
//  CBTC standard, IEEE 1474.1). A train that gets above the curve is braked by the equipment itself. A
//  driver is warned before that, on a lower curve; the automatic driver stops on a gentler one still. What
//  the driver is shown is in the cab, not at the trackside: how far the authority reaches and how fast the
//  train may go.
//
//  The lineside signals of Signalling.swift stay where they are, as they do under SACEM on RER A. There
//  the system's taking a train in hand cancels them, and each shows a St Andrew's cross in place of its
//  aspect; when the system lets go of the train they light again (« L'activation du SACEM entraîne
//  l'annulation automatique du système de signalisation lumineuse classique »; « Les signaux annulés se
//  rallument et doivent être respectés »: the French Wikipedia article on SACEM, "Fonctionnement"). SACEM
//  leaves a few kinds of signal lit, the absolute stop among them; here every signal is cancelled. A train
//  that has lost its authority is braked to a stand, and then runs on the signals, in fixed blocks, until it
//  has one again. What the RATP's métro lines under OCTYS do with their signals is not published in
//  anything this was written from, and SACEM's way is borrowed.
//
//  The figures below are the game's own: no operator publishes its margins or the rates its curves are
//  drawn from.
//

import Foundation

enum CBTC {
    /// Metres kept between the end of a movement authority and the rear of the train ahead.
    static let safetyMargin = 25.0
    /// What a train's report of its own position may be out by, in metres: a metre and a half where a
    /// beacon has just set it right, and two metres more for every hundred run since on the count of its
    /// wheels alone.
    static func uncertainty(sinceBeacon distance: Double) -> Double {
        min(1.5 + 0.02 * max(distance, 0), 8)
    }
    /// How far ahead an authority reaches at most, in metres: beyond that the way is simply clear.
    static let horizon = 1_500.0

    /// The deceleration the equipment counts on when it must stop the train itself, m/s²: two thirds of
    /// what the emergency brake gives on a good day. And the seconds the brake takes to bite once called for.
    static let guaranteedBrake = 1.2
    static let brakeDelay = 1.0
    /// The curve a driver is warned on: the full service brake with something in hand, and the time to move
    /// the controller.
    static let warningBrake = 0.9
    static let warningDelay = 2.5
    /// The train's equipment stops it this far short of the end of its authority at the latest, and the
    /// automatic driver aims to stop this far short, in metres.
    static let cushion = 3.0
    static let stoppingShort = 6.0
    /// A train is not sent off from a platform with less than this much authority ahead of it, in metres.
    static let departureRoom = 40.0

    /// The speed, in m/s, from which a train can still stop in `distance` metres, braking at `rate` after
    /// running on for `delay` seconds at that speed.
    static func stoppingSpeed(distance: Double, rate: Double, delay: Double) -> Double {
        guard distance > 0 else { return 0 }
        return -rate * delay + (rate * rate * delay * delay + 2 * rate * distance).squareRoot()
    }

    /// The speed above which the train's equipment brakes it, `distance` metres short of the end of its authority.
    static func interventionSpeed(distance: Double) -> Double {
        stoppingSpeed(distance: distance - cushion, rate: guaranteedBrake, delay: brakeDelay)
    }

    /// The speed above which the driver is warned.
    static func warningSpeed(distance: Double) -> Double {
        stoppingSpeed(distance: distance - cushion, rate: warningBrake, delay: warningDelay)
    }
}

/// Leave to run as far as a point, as a zone controller gives it.
struct MovementAuthority: Sendable, Equatable {
    /// What an authority ends at.
    enum Limit: Sendable, Equatable {
        /// The train ahead, by the number of its set.
        case train(Int)
        case endOfLine
        /// Nothing within the horizon: the way is clear as far as an authority reaches.
        case horizon
        /// An order of the control centre's: the train is held, or the line is stopped.
        case order
    }

    /// Travel distance at which it ends, m.
    var end: Double
    var limit: Limit

    /// What ends it, in the cab's words.
    var cause: String {
        switch limit {
        case let .train(number): String(format: "RAME %02d", number)
        case .endOfLine: "FIN DE LIGNE"
        case .horizon: "VOIE LIBRE"
        case .order: "ORDRE DU PCC"
        }
    }
}
