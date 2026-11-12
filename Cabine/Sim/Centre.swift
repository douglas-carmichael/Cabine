//
//  Centre.swift
//  Cabine
//
//  A real control centre, when the game is connected to one: PCC mode. The game then no longer works out
//  the other trains of its line, nor its own movement authority, nor even chooses its line: a PCC does
//  (cabinePCC, or anything else that speaks the wire of PCCWire.swift), for every Cabine connected to it.
//  It keeps the lines and hands the game the one it is running, drives the automatic rames of it, keeps
//  every train apart in moving block and supervises the cabs.
//
//  `Centre` is what that PCC has told this cab, as a plain value: `CentreClient` keeps it up to date from
//  the wire, and the session, which knows nothing of sockets, runs on it. The train's own radio stays the
//  game's (PCCLink.swift): what the PCC says is what the wayside has to say, and it still has to reach the
//  train through the access points, the tunnel and the losses of that model.
//

import Foundation

/// What a real control centre has told this cab, as it stands at one moment.
struct Centre: Sendable, Equatable {
    /// How far the cab has got with the control centre.
    enum Stage: Int, Sendable, Comparable {
        /// No connection, or nothing heard over it within the time allowed.
        case unreachable
        /// The two have said hello.
        case connected
        /// The control centre is running this cab's line, and sends the picture of its traffic.
        case onLine
        /// The cab's train is in service with it, and is sent a movement authority.
        case inService

        static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    /// Why the cab cannot be on the control centre's line.
    enum LineTrouble: Sendable, Equatable {
        /// The control centre would not hand the line over, in the wire's words.
        case refused(String)
        /// What it handed over cannot be made a line of.
        case unusable
        /// The line has no source, and this game has none of its own under that name.
        case notBuiltIn
        /// The line as this game builds it is another revision than the control centre runs: another version
        /// of the game made the control centre's copy.
        case otherRevision(String)
    }

    var stage = Stage.unreachable
    /// What the control centre calls itself.
    var name = ""
    /// The line it is on, if it is on one.
    var line: PCCWire.LineReference?
    /// The name of that line, while it is not the one this cab holds.
    var otherLine: String?
    /// True while that line is being fetched from it, and why it cannot be had when it cannot.
    var fetchingLine = false
    var lineTrouble: LineTrouble?
    /// The other trains of the line as it last told of them, how many pictures it has sent, and the seconds
    /// since the last.
    var trains: [PCCWire.Picture.Train] = []
    var pictures = 0
    var pictureAge = Double.infinity
    /// The movement authority it last gave the cab's train, and the seconds since.
    var authority: PCCWire.Authority?
    var authorityAge = Double.infinity
    /// How many trains it has on the line, how many of them are cabs, and the numbers in use.
    var rames = 0
    var cabs = 0
    var numbers: [Int] = []
    /// The state of its line as it last told it (`normal`, `stopped`, `emergency`), and the line's time of
    /// day, seconds since midnight.
    var mode = ""
    var clockS: Double?
    /// True once it has said that it is closing.
    var closing = false

    /// The connection itself: where it goes, the lines sent and received over it since the mode was turned
    /// on, how many times it has been opened, the seconds since anything was heard, the round trip of the
    /// last health request the cab made, and the last thing that went wrong, in the wire's words.
    var address = ""
    var sent = 0
    var received = 0
    var connections = 0
    var silence = 0.0
    var roundTrip: Double?
    var lastError: String?

    /// A movement authority older than this is no longer the control centre's word, s: it renews one every
    /// 0,6 s, so two have then been missed.
    static let fresh = 1.5
    /// A picture of the traffic not renewed for this long is dropped, and a control centre silent for this
    /// long is taken to be gone, s.
    static let timeout = 3.0

    /// The trains of the picture, while it is still worth acting on.
    var picture: [PCCWire.Picture.Train]? {
        stage >= .onLine && pictures > 0 && pictureAge < Centre.timeout ? trains : nil
    }

    /// How the cab stands with the control centre, in the few things a panel shows of it: they change
    /// seldom, where the picture changes five times a second.
    struct Summary: Sendable, Equatable {
        var stage = Stage.unreachable
        var name = ""
        /// The line the control centre is on, by name.
        var line: String?
        var otherLine: String?
        var fetchingLine = false
        var lineTrouble: LineTrouble?
        var rames = 0
        var cabs = 0
    }

    var summary: Summary {
        Summary(stage: stage, name: name, line: line?.name, otherLine: otherLine, fetchingLine: fetchingLine, lineTrouble: lineTrouble,
                rames: rames, cabs: cabs)
    }
}

/// What a control centre's operator orders of a cab.
enum CentreOrder: Sendable, Equatable {
    /// Words for the driver's display, to be acknowledged.
    case message(String)
    /// The operator rings the driver.
    case call
    /// The emergency brake, applied and let off.
    case brake(Bool)
    /// The train is kept at its platform, and let go.
    case hold(Bool)
}
