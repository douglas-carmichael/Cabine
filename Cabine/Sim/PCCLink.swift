//
//  PCCLink.swift
//  Cabine
//
//  The rame's link to the line's control centre, the PCC (poste de commande centralisé): the radio it
//  reaches the wayside by, the addresses at each end, what is said over it and how well it is heard. The
//  RÉSEAU, DIAG and MSG pages of the service display show it, and the Network pane of Train Systems.
//
//  What is modelled on published fact (ETSI TR 103 580 V1.1.1, 2019, on urban rail in the 5,9 GHz band,
//  which describes the radio of the CBTC systems "installed on the RATP lines"):
//    · the train talks to the wayside by radio in the 5,9 GHz band, on one of six 5 MHz channels from
//      5 907,5 to 5 932,5 MHz, with a radio at the front of the train and one at the rear
//    · access points along the track are grouped in cells of about two inter-stations; all those of a cell
//      transmit together, 50 ms in every 118 ms, and each train answers in a 6,5 ms slot of its own, which
//      it is given when it signs in to the cell
//    · a receiver hears down to −105 dBm, and a line is planned so that it never gets less than −77 dBm
//    · wayside, the train's partners are a zone controller, which gives it its movement authority, and the
//      supervision at the PCC; a train passing from one zone to the next talks to both
//    · what a train exchanges, how often and in how many bytes (the report's Annex B, written for the other
//      radio in use in Europe, the nearest thing published): a location report every 200 ms, a functional
//      status every 300 ms, the movement authority every 600 ms, line information every 400 ms and a
//      health request every 500 ms, all as UDP packets over IP
//  Voice goes another way, by the RATP's own TETRA network: that is from the network's supplier, not from
//  the report (below).
//
//  Everything else is an estimate or an invention, and none of it is the RATP's: where the access points
//  stand and where cells and zones change, the addresses (a private 10.x plan), the latency and losses, and
//  the wording of the messages. Ligne 6, which the MP 89 CC works, really is being equipped with a
//  radio-based CBTC, to the RATP's OCTYS standard (Alstom's announcement of 23 April 2018: 47 MP 89 trains
//  and 28 stations); the other lines are given the same link here.
//
//  How the RATP's network lets a train on, and how it protects what is said, is not published. The steps
//  the link goes through here are those the standards for networks of this kind describe, in an order and
//  with timings of the game's own:
//    · IEEE 802.1X, port-based network access control: before its equipment is let on the network the train
//      proves who it is to an authentication server, here with a certificate, and is then admitted and put
//      in the network kept for signalling (what network people call admission control, or NAC)
//    · an encrypted tunnel between the train's router and a gateway at the wayside, whose keys are renewed
//      from time to time
//    · EN 50159, on safety-related messages sent over a network that others can reach: each message carries
//      a sequence number, a time stamp and a safety code, and one that comes late, out of turn or damaged is
//      rejected; the session with a zone controller opens with each end identifying the other
//  The servers the train is shown reaching (authentication, time, maintenance) are plausible company for a
//  zone controller and a supervision, no more.
//
//  Signing in is told in thirteen steps (`Step`), from the radios' first listening to the train's being
//  placed on the line by its zone controller, and the first movement authority that follows. Beyond the
//  three mechanisms above, the steps are what any network of this kind does before it can carry anything:
//  the radios scan the band and fall in with a cell, the router is given its address and learns its routes,
//  the clock is set (a message is judged by its time stamp, so the two ends must agree on the time), the
//  train and its zone controller check that they hold the same revision of the track data, the supervision
//  registers the train and sends the picture of the traffic. The names on the pages (EAP-TLS, IKEv2) are
//  those of the standard ways of doing these things; nothing says they are the RATP's.
//
//  Things go wrong with such a link, and `Fault` lists those the game plays: an access point out of
//  service, interference, a zone controller handing over to its standby, the supervision not answering, the
//  tunnel's keys failing to renew, a whole cell falling silent. What follows from each is what the published
//  descriptions of CBTC say follows: a train runs on a movement authority that the zone controller renews
//  several times a second (CBTC.swift), and one that is not renewed within a set time is no authority
//  at all, so the train's own equipment brakes it to a stand ("On-board automatic protection mechanisms
//  stop the train if no message is received during a given time window": the abstract of Performance
//  Evaluation of Train Moving-Block Control, G. Neglia, S. Alouf and others, INRIA research report 8917,
//  2016, a study of how often the radio alone causes such stops). How long the RATP's systems wait is not
//  published: the three seconds here are the game's. The game keeps its lineside signals for this: they
//  are lit again for a train that has lost its authority, and its driver carries on by hand, on them.
//
//  The driver and the control centre talk by another way than the signalling: the RATP has its own TETRA
//  network, which its supplier describes as used for group calls, status and short data messages (SDS) and
//  emergency calls. That is what is played here: a voice call either way, an emergency call, coded reports
//  the driver sends with one press as a status message is sent, and written instructions from the centre
//  that the driver acknowledges. There is no dialogue by data link of the kind aircraft have (CPDLC); the
//  nearest things are these coded messages and what the signalling itself puts on the driver's display.
//  The words exchanged, the codes and what the centre answers are the game's own: the RATP's are not
//  published.
//
//  The wayside is simulated: `step` plays both ends from what the session knows. What the train takes
//  from the link is its movement authority (`authority`): the last the zone controller sent that got
//  through, while it is still being renewed. The train runs on that. Everything else is shown, not obeyed.
//
//  In PCC mode (Centre.swift) the wayside's side of that is a real control centre's, reached over a real
//  network: the movement authority is the one it sends, and four steps of signing in wait for its own
//  answers (`Reach`). The radio between the train and the wayside is still this model's: what the control
//  centre says has to get through it like anything else.
//

import Foundation

struct PCCLink: Sendable {

    // MARK: What it is told

    /// What the session tells the link at each step.
    struct Input: Sendable {
        var dt = 0.0
        /// Time of day, seconds.
        var clock = 0.0
        /// Travel distance of the nose and of the tail, m, and the speed, m/s.
        var position = 0.0
        var tail = 0.0
        var speed = 0.0
        /// Chainage of the nose, m: the kilometre point the train reports.
        var chainage = 0.0
        /// Angle the track turns through between the nose and the access point ahead, and between the tail
        /// and the one behind, rad: a tunnel carries the radio round a curve, but not for nothing.
        var bendAhead = 0.0
        var bendBehind = 0.0
        var mode = DrivingMode.manual
        var automatic = false
        var doors = DoorState()
        var passengers = 0
        var emergency = false
        /// The limit the train is under, km/h, and the next lower one with how far off it begins.
        var limit = 0
        var nextLimit: (limit: Int, distance: Double)?
        /// The movement authority the zone controller has for the train at this moment: it reaches the
        /// train with the next authority message that gets through.
        var authority: MovementAuthority?
        /// The station the train is at or runs to, whether it is at its platform, and its scheduled departure
        /// (time of day) and dwell there.
        var station = ""
        var atPlatform = false
        var departure = 0.0
        /// Seconds late (+) or early.
        var deviation = 0.0
        /// The train is kept at a platform by its starting signal, or by the end of its movement authority;
        /// and whether that is by an order of the control centre's operator, where it is otherwise for
        /// its distance from the train ahead.
        var held = false
        var heldByOrder = false
        /// The other trains on the line, as the supervision knows them.
        var others: [Neighbour] = []
        /// What the driver does with the radio on this step: presses the call key, the key that
        /// acknowledges a message, or the emergency call key; or sends a coded report.
        var call = false
        var acknowledge = false
        var emergencyCall = false
        var report: Report?
        /// What the driver would have to tell of: where the train stands between stations with the way
        /// shut ahead of it, if it does (at the end of its authority, or at a closed signal); and what has
        /// braked the train in emergency, if anything has, in the cab's words.
        var stoppedAt: String?
        var braked: String?
        /// True when what braked the train was the loss of its movement authority: the centre knows of that.
        var brakedByLink = false
        /// How things stand with a real control centre, when the game is connected to one (Centre.swift);
        /// nil when the wayside is the game's own.
        var centre: Reach?
    }

    /// A real control centre, as far as the link is concerned: whether it answers, whether it runs this
    /// train's line, whether it has the train in service, and whether it has sent the picture of the traffic;
    /// and the connection to it as it stands, for the page that shows it.
    struct Reach: Sendable, Equatable {
        var connected = false
        var onLine = false
        var inService = false
        var pictured = false
        var name = ""
        /// The line it is running, when that is not this train's.
        var otherLine: String?
        /// Where it is, as the player gave it.
        var address = ""
        /// The line it is on, by name; why this game cannot have that line, when it cannot; and whether the
        /// line is on its way.
        var line: String?
        var lineTrouble: Centre.LineTrouble?
        var fetchingLine = false
        /// The state of its line (`normal`, `stopped`, `emergency`), and how many trains it has on it and how
        /// many of them are cabs.
        var mode = ""
        var rames = 0
        var cabs = 0
        /// Seconds: the round trip of the cab's last health request, since anything was heard, since the
        /// last picture of the traffic and since the last movement authority.
        var roundTrip: Double?
        var silence = 0.0
        var pictureAge = Double.infinity
        var authorityAge = Double.infinity
        /// Lines sent and received, and how many times the connection has been opened.
        var sent = 0
        var received = 0
        var connections = 0
        /// It has said it is closing; its operator's emergency brake is on this train.
        var closing = false
        var braked = false
    }

    /// One thing wrong between the train and a real control centre, as the RÉSEAU page lists it.
    struct CentreAlarm: Sendable, Equatable {
        enum Kind: Sendable, Equatable {
            /// Not answering, for so many seconds.
            case unreachable(Double)
            case closing
            case emergencyStop
            case braked
            case lineRefused
            case lineUnusable
            case lineUnknown
            case lineOtherRevision
            case authorityExpired
            case lineOutOfService
            /// It is on another line than the game holds, by name; true while that line is being fetched.
            case otherLine(String, fetching: Bool)
            case noLine
            case notRegistered
            /// The movement authority has not been renewed for so many seconds.
            case authorityStale(Double)
            case pictureStale
            /// An answer takes so many seconds.
            case slow(Double)
            case held
            case call
            case message
        }

        var kind: Kind
        /// An alarm, in red; otherwise a caution, in amber.
        var alarm: Bool

        /// As the cab's display words it.
        var text: String {
            switch kind {
            case let .unreachable(seconds): "PCC INJOIGNABLE DEPUIS " + PCCLink.span(seconds)
            case .closing: "LE PCC FERME LA LIGNE"
            case .emergencyStop: "ARRÊT GÉNÉRAL DE LA LIGNE"
            case .braked: "FREINAGE D'URGENCE COMMANDÉ PAR LE PCC"
            case .lineRefused: "LIGNE DU PCC NON TRANSMISE"
            case .lineUnusable: "LIGNE DU PCC INEXPLOITABLE"
            case .lineUnknown: "LIGNE DU PCC INCONNUE DE CETTE RAME"
            case .lineOtherRevision: "AUTRE RÉVISION DE LA LIGNE AU PCC"
            case .authorityExpired: "AUTORISATION DE MOUVEMENT EXPIRÉE"
            case .lineOutOfService: "LIGNE HORS SERVICE AU PCC"
            case let .otherLine(name, fetching): (fetching ? "RÉCEPTION DE " : "LE PCC EXPLOITE ") + name.uppercased()
            case .noLine: "LE PCC N'EXPLOITE AUCUNE LIGNE"
            case .notRegistered: "RAME NON INSCRITE AU PCC"
            case let .authorityStale(seconds): "AUTORISATION NON RENOUVELÉE DEPUIS " + PCCLink.span(seconds)
            case .pictureStale: "IMAGE DU TRAFIC PÉRIMÉE"
            case let .slow(seconds): "ALLER-RETOUR ÉLEVÉ : " + String(Int((seconds * 1000).rounded())) + " ms"
            case .held: "RETENUE À QUAI SUR ORDRE DU PCC"
            case .call: "APPEL DU PCC"
            case .message: "MESSAGE DU PCC À ACQUITTER"
            }
        }
    }

    /// What is wrong between the train and its real control centre at this moment, the alarms first. Empty
    /// when all is well, and when the wayside is the game's own.
    var centreAlarms: [CentreAlarm] {
        guard let centre else { return [] }
        var alarms: [CentreAlarm] = []
        func raise(_ kind: CentreAlarm.Kind, alarm: Bool = true) { alarms.append(CentreAlarm(kind: kind, alarm: alarm)) }
        if !centre.connected {
            raise(.unreachable(centre.silence))
        } else {
            if centre.closing { raise(.closing) }
            if centre.mode == "emergency" { raise(.emergencyStop) }
            if centre.braked { raise(.braked) }
            switch centre.lineTrouble {
            case .refused?: raise(.lineRefused)
            case .unusable?: raise(.lineUnusable)
            case .notBuiltIn?: raise(.lineUnknown)
            case .otherRevision?: raise(.lineOtherRevision)
            case nil: break
            }
        }
        if state == .established || state == .degraded, !hasAuthority { raise(.authorityExpired) }
        guard centre.connected else { return alarms }
        if centre.mode == "stopped", centre.line != nil { raise(.lineOutOfService, alarm: false) }
        if centre.lineTrouble == nil, !centre.onLine {
            if let other = centre.otherLine {
                raise(.otherLine(other, fetching: centre.fetchingLine), alarm: false)
            } else if centre.line == nil {
                raise(.noLine, alarm: false)
            }
        }
        if centre.onLine, !centre.inService { raise(.notRegistered, alarm: false) }
        if centre.inService {
            if centre.authorityAge > Centre.fresh, centre.authorityAge.isFinite { raise(.authorityStale(centre.authorityAge), alarm: false) }
            if centre.pictureAge > Centre.fresh, centre.pictureAge.isFinite { raise(.pictureStale, alarm: false) }
        }
        if let roundTrip = centre.roundTrip, roundTrip > 0.25 { raise(.slow(roundTrip), alarm: false) }
        if heldByOrder { raise(.held, alarm: false) }
        if voice == .ringing { raise(.call, alarm: false) }
        if unacknowledged > 0 { raise(.message, alarm: false) }
        return alarms
    }

    /// Another train on the line.
    struct Neighbour: Sendable, Equatable {
        /// The number of its set.
        var number = 0
        /// Metres from this train's nose to it along this train's own way: more than nothing ahead.
        var distance = 0.0
        /// True for a train on this train's own track, false for one on the other.
        var sameTrack = true
    }

    // MARK: Parts

    enum State: Sendable, Equatable {
        /// Listening for a cell.
        case searching
        /// Heard a cell and asked it for a slot.
        case signingIn
        case established
        /// Heard, but poorly: messages are being lost.
        case degraded
        case lost
    }

    /// The steps of signing in, in order: each must succeed before the next begins.
    enum Step: Int, CaseIterable, Sendable {
        /// The radios listen on each channel of the band in turn, and choose the cell they hear best.
        case scan
        /// The radio falls in with that cell's cycle and is given a slot in it.
        case radio
        /// The train proves who it is to the authentication server (IEEE 802.1X).
        case authentication
        /// Its equipment is admitted to the network and put in the part kept for signalling.
        case admission
        /// The train's router is given its address.
        case addressing
        /// It learns its routes, by each radio that hears, and reaches its gateway.
        case routing
        /// Its clock is set by the time server: every message is stamped, and judged by its stamp.
        case time
        /// An encrypted tunnel is opened to the gateway at the wayside.
        case tunnel
        /// The zone controller and the train identify each other and open a session.
        case zone
        /// The two compare the track data each holds, which must be of one revision.
        case database
        /// The supervision at the PCC registers the train and sends its mission.
        case supervision
        /// The supervision sends the picture of the traffic: the other trains on the line.
        case discovery
        /// The zone controller places the train on the line: from here on it can be given an authority.
        case localisation

        /// The steps go in eight stages: those of a stage share its clock, and the last of them ends it.
        /// Seconds into its stage at which the step is done.
        var mark: Double {
            switch self {
            case .scan: 0.25
            case .radio: 0.5
            case .authentication: 1.2
            case .admission: 0.4
            case .addressing: 0.7
            case .routing: 0.3
            case .time: 0.5
            case .tunnel: 0.9
            case .zone: 0.45
            case .database: 0.8
            case .supervision: 0.7
            case .discovery: 0.55
            case .localisation: 0.9
            }
        }

        /// True for the last step of its stage.
        var endsStage: Bool {
            switch self {
            case .scan, .admission, .routing, .zone, .discovery: false
            default: true
            }
        }

        /// Seconds it takes.
        var duration: Double {
            guard rawValue > 0, let before = Step(rawValue: rawValue - 1), !before.endsStage else { return mark }
            return mark - before.mark
        }
    }

    /// Signing in as it went, for the record: when each step was done, and what it settled, as things
    /// stood then.
    struct Startup: Sendable, Equatable {
        /// Seconds from the moment the radios began to listen to the end of each step done so far, in order.
        var times: [Double] = []
        /// When the first movement authority reached the train, on the same clock; nil until it has.
        var authority: Double?
        /// The access point heard best, the level it was heard at, dBm, and its cell.
        var accessPoint = 0
        var level = 0.0
        var cell = 0
        var slot = 0
        /// How many radios carried the link, and whether the front one was sending.
        var paths = 0
        var byFront = true
        /// Milliseconds the train's clock was out by before it was set.
        var offset = 0
        var zone = 0
        /// The other trains in the first picture of the traffic.
        var rames = 0
        /// Where the zone controller placed the train, m, and what that may be out by, m.
        var chainage = 0.0
        var uncertainty = 0.0
    }

    /// Something worth a line in the train's journal: a step of signing in, or what has happened to the
    /// link since.
    enum Event: Sendable, Equatable {
        case scanning
        case cellHeard(accessPoint: Int)
        case synchronised(slot: Int)
        case authenticating
        case authenticated
        case admitted(network: Int)
        case addressed
        case routed(paths: Int)
        case clockSet(offset: Int)
        case tunnelOpened
        case zoneSession(zone: Int)
        case databaseChecked
        case registered
        case discovered(rames: Int)
        case localised
        /// The first movement authority has reached the train: it is under CBTC.
        case authorityGranted
        case zoneTransfer(from: Int, to: Int)
        case reauthenticated
        case keysRenewed
        case lost
        case restored
        case fault(Fault)
        case faultCleared(Fault)
        /// The movement authority was not renewed in time, and has since been.
        case authorityExpired
        case authorityRenewed
        /// A real control centre has stopped answering, and answers again.
        case centreSilent
        case centreBack
        /// The control centre calls the driver, and says something, by voice or in writing.
        case ringing
        case said(Word, spoken: Bool)
    }

    /// What can go wrong with the link.
    enum Fault: Int, CaseIterable, Sendable {
        /// The access point ahead is out of service: the front radio hears nothing until the train is by.
        /// The rear radio carries the link alone.
        case accessPoint
        /// Something else is transmitting in the band: messages are lost, and some arrive damaged.
        case interference
        /// The zone controller hands over to its standby: no movement authority until the standby has the train.
        case zoneController
        /// The supervision at the PCC does not answer: no regulation, no traffic picture. The train keeps
        /// its movement authority, which is the zone controller's.
        case supervision
        /// The tunnel's keys could not be renewed: it is torn down and opened again, and nothing passes
        /// meanwhile. It is back before the movement authority can run out: two authority messages are
        /// missed at most, where it takes five to reach the time allowed.
        case tunnel
        /// The whole cell falls silent: neither radio hears anything.
        case cell

        /// Seconds it lasts, between these bounds.
        var duration: ClosedRange<Float> {
            switch self {
            case .accessPoint: 12...22
            case .interference: 8...18
            case .zoneController: 2...7
            case .supervision: 15...40
            case .tunnel: 0.8...1.1
            case .cell: 6...16
            }
        }

        /// How often it is the one that happens, against the others.
        var weight: Float {
            switch self {
            case .accessPoint: 30
            case .interference: 22
            case .supervision: 18
            case .zoneController: 12
            case .cell: 10
            case .tunnel: 8
            }
        }
    }

    /// How often things go wrong.
    enum Incidents: Int, CaseIterable, Sendable {
        case none, occasional, frequent

        /// Seconds between two of them, between these bounds; nil for never.
        var interval: ClosedRange<Float>? {
            switch self {
            case .none: nil
            case .occasional: 150...450
            case .frequent: 40...110
            }
        }
    }

    /// How the train stands with the network: what it has been granted, and when each grant runs out.
    struct Access: Sendable, Equatable {
        var authenticated = false
        var admitted = false
        var routed = false
        var tunnelled = false
        /// Seconds until the train must prove who it is again, and until the tunnel's keys are renewed.
        var reauthentication = 0.0
        var keys = 0.0
        /// True while the router sends by the front radio, false by the rear; and how often it has changed.
        var byFront = true
        var changes = 0
    }

    /// Messages since the train signed in.
    struct Counters: Sendable, Equatable {
        /// Sent by the train, and those of them the wayside acknowledged.
        var sent = 0
        var acknowledged = 0
        /// Received sound from the wayside; missed, as the gaps in their sequence numbers show; and received
        /// but rejected, for coming late or damaged.
        var received = 0
        var missed = 0
        var rejected = 0
        var cellChanges = 0
        var zoneTransfers = 0

        /// Those that did not get through, either way.
        var dropped: Int { sent - acknowledged + missed + rejected }
        /// The share that got through, 0…1.
        var success: Double {
            let all = sent + received + missed + rejected
            return all > 0 ? Double(acknowledged + received) / Double(all) : 1
        }
    }

    /// What the train reaches at the wayside, beyond the access point it hears.
    enum Equipment: Int, CaseIterable, Sendable {
        case gateway, authentication, zoneController, supervision, time, maintenance
    }

    /// One of the train's two radios and the access point it is on.
    struct Radio: Sendable, Equatable {
        /// Number of the access point, from the start of the line.
        var accessPoint = 0
        /// Travel distance at which that access point stands, m.
        var at = 0.0
        /// Received level, dBm.
        var level = -120.0
        var attached = false

        /// 0…5, as the bars of the display show it.
        var bars: Int {
            guard attached else { return 0 }
            return level >= -62 ? 5 : (level >= -70 ? 4 : (level >= PCCLink.plannedLevel ? 3 : (level >= -86 ? 2 : 1)))
        }
    }

    /// What is exchanged: each flow, with which way it goes.
    enum FlowKind: Int, CaseIterable, Sendable {
        case location, status, authority, lineData, health, regulation

        /// True for what the train sends.
        var isUplink: Bool { self == .location || self == .status }

        /// Seconds between two messages; nil for one sent only when there is something to say.
        var period: Double? {
            switch self {
            case .location: 0.2
            case .status: 0.3
            case .authority: 0.6
            case .lineData: 0.4
            case .health: 0.5
            case .regulation: nil
            }
        }

        /// Bytes in an average message.
        var size: Int {
            switch self {
            case .location, .authority: 200
            case .status, .lineData: 500
            case .health: 50
            case .regulation: 120
            }
        }
    }

    struct Flow: Sendable, Identifiable {
        let kind: FlowKind
        var id: Int { kind.rawValue }
        /// Messages and bytes since the session opened.
        var frames = 0
        var bytes = 0
        /// What the last one said.
        var content = ""
        fileprivate var due = 0.0
    }

    struct Entry: Sendable, Identifiable {
        enum Weight: Sendable { case routine, notable, alarm }

        let id: Int
        /// Time of day, seconds.
        let clock: Double
        /// True for something the train sent, false for something it received, nil for the link itself.
        let uplink: Bool?
        let text: String
        let weight: Weight
    }

    /// The voice radio: at rest, the driver calling the centre, the centre calling the driver, or the two
    /// in conversation.
    enum Voice: Sendable, Equatable { case standby, calling, ringing, talking }

    /// What a driver can tell the control centre with one press, sent as data.
    enum Report: Int, CaseIterable, Sendable {
        case radioCheck, readyToDepart, stoppedAtSignal, passengerIll, technicalFault, incidentOver, requestCall

        /// As the cab words it.
        var text: String {
            switch self {
            case .radioCheck: "ESSAI DE LIAISON"
            case .readyToDepart: "PRÊT AU DÉPART"
            case .stoppedAtSignal: "ARRÊT AU SIGNAL"
            case .passengerIll: "MALAISE VOYAGEUR"
            case .technicalFault: "AVARIE MATÉRIEL"
            case .incidentOver: "FIN D'INCIDENT"
            case .requestCall: "DEMANDE D'APPEL PHONIE"
            }
        }
    }

    /// What the control centre says to the driver, by voice or in writing.
    enum Word: Sendable, Equatable {
        case listening
        case radioGood
        case dataGood
        case received
        case whatHappened
        case resumeWhenPossible
        case linkLostDriveOnSignals
        case knownFaultDriveOnSignals
        case linkBackNormalRunning
        case trackOccupiedWait
        case heldForSpacing
        case heldByOrder
        case departAt(String)
        case helpSent(String)
        case withdrawAtTerminus
        case incidentClosed
        case youAskedForCall
        case emergencyReceived
        case callBack
        /// The operator of a real control centre rings the driver, and writes to the driver.
        case reportIn
        case operatorSays(String)

        /// As the centre words it.
        var text: String {
            switch self {
            case .listening: "PCC, J'ÉCOUTE."
            case .radioGood: "JE VOUS REÇOIS CINQ SUR CINQ."
            case .dataGood: "ESSAI REÇU · LIAISON CORRECTE"
            case .received: "REÇU"
            case .whatHappened: "VOUS ÊTES À L'ARRÊT. QUE SE PASSE-T-IL ?"
            case .resumeWhenPossible: "REÇU. REPRENEZ LA MARCHE DÈS QUE POSSIBLE ET RENDEZ COMPTE."
            case .linkLostDriveOnSignals: "NOUS AVONS PERDU VOTRE LIAISON CBTC. POURSUIVEZ EN CONDUITE MANUELLE SUR SIGNAUX."
            case .knownFaultDriveOnSignals: "DÉFAUT CONNU. POURSUIVEZ EN CONDUITE MANUELLE SUR SIGNAUX."
            case .linkBackNormalRunning: "LIAISON CBTC RÉTABLIE · REPRISE DE LA MARCHE NORMALE"
            case .trackOccupiedWait: "VOIE OCCUPÉE EN AVAL · PATIENTEZ"
            case .heldForSpacing: "RETENUE À QUAI · ESPACEMENT AVEC LA RAME EN AVAL"
            case .heldByOrder: "RETENUE À QUAI · ORDRE DU PCC"
            case let .departAt(time): "DÉPART À \(time)"
            case let .helpSent(station): "SECOURS DEMANDÉS À \(station.uppercased()) · POURSUIVEZ JUSQU'À LA STATION"
            case .withdrawAtTerminus: "REÇU · POURSUIVEZ · RAME RETIRÉE AU TERMINUS"
            case .incidentClosed: "FIN D'INCIDENT ENREGISTRÉE · MARCHE NORMALE"
            case .youAskedForCall: "VOUS AVEZ DEMANDÉ UN APPEL. J'ÉCOUTE."
            case .emergencyReceived: "APPEL D'URGENCE REÇU. RESTEZ À L'ÉCOUTE."
            case .callBack: "APPEL SANS RÉPONSE · RAPPELEZ LE PCC"
            case .reportIn: "ICI LE PCC. RENDEZ COMPTE DE VOTRE SITUATION."
            case let .operatorSays(text): text
            }
        }

        /// True for a written instruction the driver must acknowledge.
        var needsAcknowledgement: Bool {
            switch self {
            case .linkBackNormalRunning, .helpSent, .withdrawAtTerminus, .callBack, .operatorSays: true
            default: false
            }
        }
    }

    /// Something said between the driver and the control centre.
    struct Message: Sendable, Identifiable {
        let id: Int
        /// Time of day, seconds.
        let clock: Double
        let fromDriver: Bool
        /// True for what is spoken on the radio, false for what is sent in writing.
        let spoken: Bool
        let text: String
        /// For a written instruction: whether it wants acknowledging, and whether it has been.
        var wantsAcknowledgement = false
        var acknowledged = false
    }

    // MARK: State

    private(set) var state = State.searching
    /// The step of signing in that is in hand; nil before a cell is heard and once the link is established.
    private(set) var step: Step?
    private(set) var access = Access()
    /// How the train signed in, step by step: kept once it is on the network.
    private(set) var startup = Startup()
    /// Seconds since the train came on to the network; nil until it has.
    private(set) var sinceSignIn: Double?
    /// The real control centre the game is connected to, as last told; nil when the wayside is the game's own.
    private(set) var centre: Reach?
    /// Seconds a step of signing in has waited on that control centre beyond its own time.
    private(set) var waited = 0.0
    private(set) var counters = Counters()
    /// The other trains on the line, nearest first, once the supervision has sent them.
    private(set) var others: [Neighbour] = []
    /// What is wrong with the link at present, if anything, and how often something goes wrong.
    private(set) var fault: Fault?
    var incidents = Incidents.none
    /// True for a train whose radios are not yet switched on: it is stabled, or only just waking.
    var asleep = false
    /// Seconds since a movement authority last reached the train from the zone controller.
    private(set) var authorityAge = 0.0
    /// The last movement authority to reach the train.
    private(set) var received: MovementAuthority?
    /// What has happened since the session last asked: it puts each in the train's journal.
    private(set) var events: [Event] = []
    private(set) var front = Radio()
    private(set) var rear = Radio()
    /// The cell the train is signed in to, its channel, and the slot of the cell's cycle the train answers in.
    private(set) var cell = 0
    private(set) var slot = 0
    /// The zone controller that has the train.
    private(set) var zone = 0
    /// Milliseconds from a message to its answer, and the share of messages lost, 0…1.
    private(set) var latency = 0.0
    private(set) var loss = 0.0
    /// bit/s each way, as exchanged over the last second or so.
    private(set) var uplinkRate = 0.0
    private(set) var downlinkRate = 0.0
    private(set) var flows: [Flow] = FlowKind.allCases.map { Flow(kind: $0) }
    /// The last few things worth a line, oldest first.
    private(set) var log: [Entry] = []
    private(set) var voice = Voice.standby
    /// What the driver and the control centre have said to each other, oldest first.
    private(set) var messages: [Message] = []
    /// How many written instructions are waiting to be acknowledged.
    var unacknowledged: Int { messages.filter { $0.wantsAcknowledgement && !$0.acknowledged }.count }
    static let messageLength = 40

    /// The addresses of the train's own router, of the zone controller that has it and of the supervision at
    /// the PCC: a private plan of the game's own, 10.<line>.<set>.1 for a train.
    let address: String
    let pccAddress: String
    var zoneAddress: String { "10.\(lineOctet).200.\(zone + 1)" }
    /// The address of a piece of wayside equipment.
    func address(of equipment: Equipment) -> String {
        switch equipment {
        case .gateway: "10.\(lineOctet).240.1"
        case .authentication: "10.\(lineOctet).240.10"
        case .zoneController: zoneAddress
        case .supervision: pccAddress
        case .time: "10.\(lineOctet).250.20"
        case .maintenance: "10.\(lineOctet).250.30"
        }
    }
    /// What the line's control centre is called, and the group the voice radio listens on.
    let pccName: String
    let voiceGroup: String

    // MARK: The wayside, as the game lays it out

    static let channels = [5_907.5, 5_912.5, 5_917.5, 5_922.5, 5_927.5, 5_932.5]
    /// The cycle of a cell, s, and the trains it has slots for.
    static let cycle = 0.118
    static let slots = 8
    /// What a receiver still hears, and the least a line is planned to give it, dBm.
    static let sensitivity = -105.0
    static let plannedLevel = -77.0
    /// Metres between two access points, and where the first stands.
    static let spacing = 270.0
    static let firstAccessPoint = 60.0
    static let logLength = 12
    /// The number of the network kept for signalling, which an admitted train is put in.
    static let signallingNetwork = 110
    /// Seconds between two proofs of identity, and between two renewals of the tunnel's keys.
    static let reauthenticationPeriod = 600.0
    static let keyPeriod = 900.0
    /// A movement authority not renewed within this many seconds is no authority at all (the game's figure).
    static let authorityTimeout = 3.0
    /// Seconds the RÉSEAU page keeps the list of the steps of signing in once the train is on the network.
    static let startupShown = 4.0

    /// Travel distances at which the train passes into the next cell, and into the next zone.
    private let cellEdges: [Double]
    private let zoneEdges: [Double]
    private let lineOctet: Int
    private let rame: Int
    /// The revision of the track data the train carries, as it is shown: eight figures of the line's own.
    let database: String

    private var elapsed = 0.0
    private var entries = 0
    private var radioClock = 1.0
    private var stepClock = 0.0
    /// When the radios began to listen, on `elapsed`, and how much of the step in hand has been told.
    private var began = 0.0
    private var narrated = 0
    private var granted = false
    private var pictureClock = 0.0
    private var faultLeft = 0.0
    private var nextFault = 0.0
    private var hadAuthority = false
    private var rates = (up: 0.0, down: 0.0, time: 0.0)
    /// The lines still to be spoken in the call in hand, and seconds until the next.
    private var script: [Line] = []
    private var lineClock = 0.0
    /// What the centre will say when the driver takes its call.
    private var waiting: [Line] = []
    /// Written answers on their way: when each is due, and what it says.
    private var replies: [(due: Double, word: Word)] = []
    private var wasHeld = false
    /// True while the train is kept at a platform by an order of a real control centre's operator.
    private(set) var heldByOrder = false
    private var wasBraked = false
    private var asking = false
    private var authorityLost = 0.0
    private var toldOfLoss = false
    private var said = 0

    /// One line of a call: who says it, and what. A line of the centre's is one of its `Word`s.
    private struct Line: Sendable {
        var fromDriver: Bool
        var text: String
        var word: Word?

        static func driver(_ text: String) -> Line { Line(fromDriver: true, text: text, word: nil) }
        static func centre(_ word: Word, _ prefix: String = "") -> Line { Line(fromDriver: false, text: prefix + word.text, word: word) }
    }
    private var handover = 0.0
    private var voiceClock = 0.0
    private var wasEmergency = false
    private var wasAtPlatform = false
    private var lastStation = ""
    private var regulated = ""
    private var random: SeededRandom

    /// - Parameters:
    ///   - stops: travel distance of each station's stopping point, in the order of travel.
    ///   - line: the figure of the line.
    ///   - rame: the number of the set.
    ///   - revision: the revision of the line's track data (`Line.revision(of:)`).
    init(stops: [Double], line: String, rame: Int, seed: UInt64, revision: String = "") {
        // A cell covers two inter-stations and a zone five: both change half-way between two stations.
        func edges(every count: Int) -> [Double] {
            stride(from: count, to: stops.count, by: count).map { (stops[$0 - 1] + stops[$0]) / 2 }
        }
        cellEdges = edges(every: 2)
        zoneEdges = edges(every: 5)
        lineOctet = Int(line) ?? 21
        self.rame = rame
        database = String(revision.prefix(8)).uppercased()
        address = "10.\(lineOctet).\(rame).1"
        pccAddress = "10.\(lineOctet).250.10"
        pccName = "PCC LIGNE \(line)"
        voiceGroup = "CONDUITE L\(line)"
        random = SeededRandom(seed &* 77 &+ 0x50_43_43)
    }

    /// The channel of the cell the train is in, MHz.
    var channel: Double { PCCLink.channels[cell % PCCLink.channels.count] }

    /// True while messages pass.
    var isUp: Bool { state == .established || state == .degraded }

    /// True while the train holds a movement authority that the zone controller is still renewing: what it
    /// needs to run under CBTC at all.
    var hasAuthority: Bool { isUp && received != nil && authorityAge <= PCCLink.authorityTimeout }

    /// The movement authority the train holds, if it holds one: the last it received, while it is still
    /// being renewed.
    var authority: MovementAuthority? { hasAuthority ? received : nil }

    /// What the cab must be told at once, if anything: the words, and whether it is an alarm or a caution.
    var alert: (text: String, alarm: Bool)? {
        if state == .lost { return ("LIAISON RADIO PERDUE · CONDUITE SUR SIGNAUX", true) }
        if state == .searching && elapsed > 6 { return ("AUCUNE CELLULE ENTENDUE · RAME HORS RÉSEAU", true) }
        // A real control centre that does not answer, or that is running another line: the train cannot be
        // given a movement authority.
        if let centre {
            if !centre.connected, state != .signingIn || waited > 2 {
                return (state == .signingIn ? "PCC INJOIGNABLE · RAME SUR SIGNAUX" : "PCC INJOIGNABLE · CONDUITE SUR SIGNAUX", true)
            }
            if centre.connected, !centre.onLine, let other = centre.otherLine, waited > 2 || state != .signingIn {
                return ("LE PCC EXPLOITE \(other.uppercased()) · RAME SUR SIGNAUX", true)
            }
            // It is there, and has not taken up the line or the train for some other reason of its own.
            if centre.connected, state == .signingIn, waited > 2 {
                if !centre.onLine { return ("LE PCC N'EXPLOITE PAS CETTE LIGNE · RAME SUR SIGNAUX", true) }
                if !centre.inService { return ("LE PCC N'A PAS INSCRIT LA RAME · RAME SUR SIGNAUX", true) }
            }
        }
        if hadAuthority || state == .established || state == .degraded {
            if !hasAuthority { return ("AUTORISATION DE MOUVEMENT EXPIRÉE · CONDUITE SUR SIGNAUX", true) }
        }
        switch fault {
        case .accessPoint: return ("BORNE HORS SERVICE · LIAISON SUR UNE SEULE RADIO", false)
        case .interference: return ("BROUILLAGE · MESSAGES PERDUS", false)
        case .zoneController: return ("CONTRÔLEUR DE ZONE : BASCULE SUR LE SECOURS", false)
        case .supervision: return ("SUPERVISION PCC INJOIGNABLE · RÉGULATION INDISPONIBLE", false)
        case .tunnel: return ("TUNNEL CHIFFRÉ : CLÉS NON RENOUVELÉES · RÉOUVERTURE", false)
        case .cell, nil: return nil
        }
    }

    /// How many of the steps of signing in are done, from none to all thirteen.
    var stepsDone: Int {
        if let step { return step.rawValue }
        return state == .searching ? 0 : Step.allCases.count
    }

    /// Whether a piece of wayside equipment answers, and in how many milliseconds; nil for one the train
    /// has not reached yet, or cannot reach.
    func answer(of equipment: Equipment) -> Double? {
        guard state != .searching, state != .lost else { return nil }
        let reached: Bool
        switch equipment {
        case .authentication: reached = access.authenticated && fault != .tunnel
        case .gateway: reached = access.tunnelled
        case .zoneController: reached = stepsDone > Step.zone.rawValue && fault != .zoneController && fault != .tunnel
        case .supervision: reached = stepsDone > Step.supervision.rawValue && fault != .supervision && fault != .tunnel
        case .time: reached = stepsDone > Step.time.rawValue && fault != .supervision && fault != .tunnel
        case .maintenance: reached = isUp && fault != .supervision && fault != .tunnel
        }
        guard reached else { return nil }
        // The gateway is the nearest, at the head of the tunnel; the servers at the PCC are furthest.
        let there = latency > 0 ? latency : 68
        switch equipment {
        case .gateway: return there * 0.55
        case .zoneController: return there
        case .authentication: return there + 9
        case .supervision: return there + 6
        case .time: return there + 4
        case .maintenance: return there + 11
        }
    }

    /// The nearest train ahead on the train's own track, if the supervision has sent one.
    var ahead: Neighbour? { others.filter { $0.sameTrack && $0.distance > 0 }.min { $0.distance < $1.distance } }

    /// Hands over what has happened since this was last asked.
    mutating func takeEvents() -> [Event] {
        defer { events.removeAll(keepingCapacity: true) }
        return events
    }

    // MARK: Step

    private mutating func note(_ text: String, uplink: Bool? = nil, weight: Entry.Weight = .routine, clock: Double) {
        entries += 1
        log.append(Entry(id: entries, clock: clock, uplink: uplink, text: text, weight: weight))
        if log.count > PCCLink.logLength { log.removeFirst(log.count - PCCLink.logLength) }
    }

    /// Something for the train's journal as well as the link's own log.
    private mutating func report(_ event: Event, _ text: String, weight: Entry.Weight = .routine, clock: Double) {
        events.append(event)
        note(text, weight: weight, clock: clock)
    }

    /// The number of the set that works another train of the service: every train another, none the
    /// driver's own.
    static func number(ofTrain id: Int, oncoming: Bool, own: Int) -> Int {
        let number = ((id - 1) * 7 + (oncoming ? 28 : 2)) % Rame.fleet + 1
        return number == own ? number % Rame.fleet + 1 : number
    }

    /// The access point a radio would be on at `position`, looking ahead or behind.
    static func accessPoint(from position: Double, ahead: Bool) -> (number: Int, at: Double) {
        let k = (position - firstAccessPoint) / spacing
        let index = max(0, Int(ahead ? k.rounded(.up) : k.rounded(.down)))
        return (index + 1, firstAccessPoint + Double(index) * spacing)
    }

    /// What a radio receives from an access point `distance` metres off along a tunnel that turns through
    /// `bend` radians on the way: 30 dBm sent, 10 dB gained in the train's antenna less its feeder, the loss of
    /// free space at 5,9 GHz, 40 dB for every radian of curve up to 28 dB, and the slow fading of a tunnel.
    private static func level(distance: Double, bend: Double, at position: Double) -> Double {
        let free = 47.9 + 20 * log10(max(distance, 3))
        let fading = 2.6 * sin(position / 7.3) + 1.7 * sin(position / 2.3 + 1.1)
        return 30 + 10 - free - min(28, abs(bend) * 40) + fading
    }

    mutating func step(_ x: Input) {
        let dt = x.dt
        guard dt > 0, !asleep else { return }
        elapsed += dt
        if let before = centre, let now = x.centre, before.connected != now.connected, state != .searching, state != .signingIn {
            if now.connected {
                report(.centreBack, "PCC DE NOUVEAU JOINT · SESSIONS REPRISES", weight: .notable, clock: x.clock)
            } else {
                report(.centreSilent, "PCC INJOIGNABLE · PLUS D'AUTORISATION DE MOUVEMENT", weight: .alarm, clock: x.clock)
            }
        }
        centre = x.centre

        // The radios, a few times a second: which access point each is on and how well it hears it.
        radioClock += dt
        if radioClock >= 0.2 {
            radioClock = 0
            let ahead = PCCLink.accessPoint(from: x.position, ahead: true)
            let behind = PCCLink.accessPoint(from: x.tail, ahead: false)
            if ahead.number != front.accessPoint && front.attached { handover = 0.4 }
            front = Radio(accessPoint: ahead.number, at: ahead.at,
                          level: PCCLink.level(distance: ahead.at - x.position, bend: x.bendAhead, at: x.position), attached: true)
            rear = Radio(accessPoint: behind.number, at: behind.at,
                         level: PCCLink.level(distance: x.tail - behind.at, bend: x.bendBehind, at: x.tail), attached: true)
            front.attached = front.level > PCCLink.sensitivity
            rear.attached = rear.level > PCCLink.sensitivity
        }
        happen(x)
        // An access point out of service leaves the front radio deaf; a silent cell leaves both.
        if fault == .accessPoint || fault == .cell { front.attached = false }
        if fault == .cell { rear.attached = false }
        let best = max(front.attached ? front.level : -200, rear.attached ? rear.level : -200)

        // The cell and the zone the train is in.
        let nowCell = cellEdges.reduce(0) { $0 + (x.position > $1 ? 1 : 0) }
        let nowZone = zoneEdges.reduce(0) { $0 + (x.position > $1 ? 1 : 0) }
        switch state {
        case .searching:
            if best > PCCLink.sensitivity {
                state = .signingIn
                step = .scan
                stepClock = 0
                narrated = 0
                began = elapsed
                startup = Startup()
                cell = nowCell
                zone = nowZone
                report(.scanning, "BALAYAGE DES \(PCCLink.channels.count) CANAUX · \(PCCLink.megahertz(PCCLink.channels[0])) À \(PCCLink.megahertz(PCCLink.channels[PCCLink.channels.count - 1])) MHz",
                       clock: x.clock)
            }
        case .signingIn:
            if best <= PCCLink.sensitivity {
                // The cell is lost before the train is on the network: it starts again.
                state = .searching
                step = nil
                access = Access()
                startup = Startup()
            } else {
                signIn(x)
            }
        case .established, .degraded, .lost:
            if best <= PCCLink.sensitivity {
                if state != .lost { report(.lost, "LIAISON RADIO PERDUE", weight: .alarm, clock: x.clock) }
                state = .lost
            } else {
                if state == .lost { report(.restored, "LIAISON RADIO RÉTABLIE · SESSIONS REPRISES", weight: .notable, clock: x.clock) }
                state = best < -88 ? .degraded : .established
            }
            if nowCell != cell {
                cell = nowCell
                slot = 1 + (cell * 3 + rame) % PCCLink.slots
                handover = 0.6
                counters.cellChanges += 1
                note(String(format: "CHANGEMENT DE CELLULE : %02d · %@ MHz · CRÉNEAU %d", cell + 1, PCCLink.megahertz(channel), slot), clock: x.clock)
            }
            if nowZone != zone {
                report(.zoneTransfer(from: zone, to: nowZone), "TRANSFERT DE ZONE : CZ \(zone + 1) → CZ \(nowZone + 1)", weight: .notable, clock: x.clock)
                zone = nowZone
                handover = 0.8
                counters.zoneTransfers += 1
            }
            keepAccess(x)
        }

        // How long an answer takes and how much is lost. A message waits half a cycle on average for its
        // slot; a change of access point, cell or zone costs a cycle or two more.
        handover = max(0, handover - dt)
        let weak = max(0, PCCLink.plannedLevel - best)
        let jammed = fault == .interference
        if jammed && state == .established { state = .degraded }
        let wanted = 59 + 9 + weak * 1.8 + (handover > 0 ? 118 : 0) + (jammed ? 45 : 0) + Double(random.range(0, 14))
        latency += (wanted - latency) * damp(3, dt)
        let losing = min(0.3, 0.0008 + weak * weak * 0.0006 + (handover > 0 ? 0.01 : 0) + (jammed ? 0.11 : 0))
        loss += (losing - loss) * damp(1.5, dt)
        // The movement authority grows old until the next one comes.
        authorityAge += dt
        if let since = sinceSignIn { sinceSignIn = since + dt }
        converse(x)
        if !isUp {
            latency = 0
            uplinkRate += (0 - uplinkRate) * damp(4, dt)
            downlinkRate += (0 - downlinkRate) * damp(4, dt)
            watchAuthority(x)
            return
        }

        exchange(x)
        watchAuthority(x)
        happenings(x)

    }

    // MARK: The driver and the control centre

    private var me: String { String(format: "RAME %02d", rame) }

    private mutating func record(_ text: String, fromDriver: Bool, spoken: Bool, wantsAcknowledgement: Bool = false, clock: Double) {
        said += 1
        messages.append(Message(id: said, clock: clock, fromDriver: fromDriver, spoken: spoken, text: text, wantsAcknowledgement: wantsAcknowledgement))
        if messages.count > PCCLink.messageLength { messages.removeFirst(messages.count - PCCLink.messageLength) }
    }

    /// A written message from the centre.
    private mutating func write(_ word: Word, clock: Double) {
        record(word.text, fromDriver: false, spoken: false, wantsAcknowledgement: word.needsAcknowledgement, clock: clock)
        events.append(.said(word, spoken: false))
    }

    /// Words from the operator of a real control centre, in writing: an instruction for the driver to acknowledge.
    mutating func write(operator text: String, clock: Double) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !words.isEmpty else { return }
        write(.operatorSays(String(words.prefix(120))), clock: clock)
        note("MESSAGE ÉCRIT DU PCC", uplink: false, weight: .notable, clock: clock)
    }

    /// The operator of a real control centre rings the driver, to hear how things stand.
    mutating func ringFromOperator(clock: Double) {
        ring([.centre(.reportIn, "\(me), ")], clock: clock)
    }

    /// The centre calls the driver: the radio rings until the call is taken.
    private mutating func ring(_ lines: [Line], clock: Double) {
        guard voice == .standby else { return }
        voice = .ringing
        voiceClock = 0
        waiting = lines
        events.append(.ringing)
        note("PHONIE : APPEL DU PCC", uplink: false, weight: .notable, clock: clock)
    }

    private mutating func talk(_ lines: [Line]) {
        voice = .talking
        script = lines
        lineClock = 0.7
    }

    /// What the driver has to say when the centre asks, or when the driver calls: the most pressing thing first.
    private func account(_ x: Input) -> [Line] {
        if let cause = x.braked {
            return [.driver("FREINAGE D'URGENCE AU PK \(PCCLink.metres(x.chainage)) : \(cause)."), .centre(.resumeWhenPossible)]
        }
        if !hasAuthority && state != .signingIn {
            return [.driver("PLUS DE LIAISON CBTC AU PK \(PCCLink.metres(x.chainage))."), .centre(.knownFaultDriveOnSignals)]
        }
        if let place = x.stoppedAt {
            return [.driver("ARRÊTÉ \(place)."), .centre(.trackOccupiedWait)]
        }
        if x.held {
            return [.driver("RETENU À QUAI À \(x.station.uppercased())."), .centre(x.heldByOrder ? .heldByOrder : .heldForSpacing)]
        }
        return [.driver("ESSAI RADIO."), .centre(.radioGood)]
    }

    /// The radio between the driver and the control centre: voice calls either way, the driver's coded
    /// reports and the centre's written answers. It is not the signalling's radio, and works without it.
    private mutating func converse(_ x: Input) {
        // Voice.
        switch voice {
        case .standby:
            if x.emergencyCall {
                note("PHONIE : APPEL D'URGENCE", uplink: true, weight: .alarm, clock: x.clock)
                talk([.driver("APPEL D'URGENCE, \(me), PK \(PCCLink.metres(x.chainage))."), .centre(.emergencyReceived, "\(me), ")] + account(x).filter { $0.fromDriver }
                     + [.centre(.received), .driver("REÇU, TERMINÉ.")])
            } else if x.call {
                voice = .calling
                voiceClock = 0
                note("PHONIE : APPEL VERS LE PCC", uplink: true, clock: x.clock)
            }
        case .calling:
            voiceClock += x.dt
            if voiceClock > 2.8 {
                talk([.driver("PCC, \(me)."), .centre(.listening, "\(me), ")] + account(x) + [.driver("REÇU, TERMINÉ.")])
            }
        case .ringing:
            voiceClock += x.dt
            if x.call || x.emergencyCall {
                talk(waiting)
            } else if voiceClock > 20 {
                // Nobody took the call: the centre leaves word.
                voice = .standby
                write(.callBack, clock: x.clock)
            }
        case .talking:
            lineClock -= x.dt
            if lineClock <= 0 {
                if script.isEmpty {
                    voice = .standby
                    note("PHONIE : FIN DE COMMUNICATION", clock: x.clock)
                } else {
                    let line = script.removeFirst()
                    record(line.text, fromDriver: line.fromDriver, spoken: true, clock: x.clock)
                    if let word = line.word { events.append(.said(word, spoken: true)) }
                    // As long as it takes to say.
                    lineClock = 1.1 + Double(line.text.count) * 0.05
                }
            }
        }

        // The driver's coded reports, and the centre's written answers a few seconds after.
        if let report = x.report {
            record(report.text, fromDriver: true, spoken: false, clock: x.clock)
            let answer: Word?
            switch report {
            case .radioCheck: answer = .dataGood
            case .readyToDepart:
                answer = x.atPlatform ? (x.held ? (x.heldByOrder ? .heldByOrder : .heldForSpacing) : .departAt(PCCLink.time(x.departure))) : .received
            case .stoppedAtSignal: answer = x.stoppedAt != nil ? .trackOccupiedWait : .received
            case .passengerIll: answer = .helpSent(x.station)
            case .technicalFault: answer = .withdrawAtTerminus
            case .incidentOver: answer = .incidentClosed
            case .requestCall: answer = nil
            }
            if let answer {
                replies.append((elapsed + Double(random.range(2, 4.5)), answer))
            } else {
                replies.append((elapsed + Double(random.range(2.5, 5)), .youAskedForCall))
            }
        }
        while let reply = replies.first, reply.due <= elapsed {
            replies.removeFirst()
            if reply.word == .youAskedForCall {
                ring([.centre(.youAskedForCall, "\(me), PCC. ")] + account(x) + [.driver("REÇU, TERMINÉ.")], clock: x.clock)
            } else {
                write(reply.word, clock: x.clock)
            }
        }
        if x.acknowledge, let i = messages.firstIndex(where: { $0.wantsAcknowledgement && !$0.acknowledged }) {
            messages[i].acknowledged = true
            record("ACQUITTÉ : " + messages[i].text, fromDriver: true, spoken: false, clock: x.clock)
        }

        // What the centre says of its own accord. A train held at a platform is told why, in writing; one
        // that has lost its movement authority is called, since nothing written by the signalling reaches
        // it, and told in writing when it is back.
        if x.held && !wasHeld { write(x.heldByOrder ? .heldByOrder : .heldForSpacing, clock: x.clock) }
        wasHeld = x.held
        heldByOrder = x.held && x.heldByOrder
        // A train braked in emergency is called and asked what has happened, unless the centre knows.
        if x.braked != nil && !wasBraked && !x.brakedByLink { asking = true }
        wasBraked = x.braked != nil
        if asking && voice == .standby {
            asking = false
            if x.braked != nil { ring([.centre(.whatHappened, "\(me), PCC. ")] + account(x), clock: x.clock) }
        }
        let lost = (hadAuthority || toldOfLoss || authorityLost > 0) && !hasAuthority && state != .signingIn && state != .searching
        if lost {
            authorityLost += x.dt
            if authorityLost > 5 && !toldOfLoss && voice == .standby {
                toldOfLoss = true
                ring([.centre(.linkLostDriveOnSignals, "\(me), PCC. "), .driver("REÇU. CONDUITE MANUELLE SUR SIGNAUX.")], clock: x.clock)
            }
        } else {
            if toldOfLoss && hasAuthority { write(.linkBackNormalRunning, clock: x.clock) }
            if hasAuthority {
                toldOfLoss = false
                authorityLost = 0
            }
        }
    }

    /// What passes during the longer steps, for the link's own log: each line when its moment in the stage comes.
    private mutating func narrate(_ step: Step, clock: Double) {
        let lines: [(at: Double, text: String)]
        switch step {
        case .authentication:
            lines = [(0.25, String(format: "EAPOL-START · IDENTITÉ RAME-%02d@L%d", rame, lineOctet)),
                     (0.6, "EAP-TLS : CERTIFICAT DU SERVEUR \(address(of: .authentication)) VÉRIFIÉ"),
                     (0.95, String(format: "EAP-TLS : CERTIFICAT RAME %02d PRÉSENTÉ", rame))]
        case .tunnel:
            lines = [(0.3, "IKE_SA_INIT : CLÉS ÉCHANGÉES AVEC \(address(of: .gateway))"), (0.6, "IKE_AUTH : PASSERELLE AUTHENTIFIÉE")]
        case .zone:
            lines = [(0.2, "DEMANDE DE SESSION SÛRE À \(zoneAddress)")]
        case .supervision:
            lines = [(0.35, String(format: "DEMANDE D'INSCRIPTION RAME %02d → %@", rame, pccAddress))]
        default:
            lines = []
        }
        while narrated < lines.count && stepClock >= lines[narrated].at {
            note(lines[narrated].text, uplink: step == .zone || step == .supervision ? true : nil, clock: clock)
            narrated += 1
        }
    }

    /// Carries the step of signing in that is in hand, and when it is done says so and begins the next.
    /// The steps of a stage share its clock, so that the whole takes what its eight stages take.
    private mutating func signIn(_ x: Input) {
        guard let step else { return }
        stepClock += x.dt
        narrate(step, clock: x.clock)
        guard stepClock >= step.mark else { return }
        // With a real control centre, four of the steps are its own to answer: the session with the zone
        // controller needs it to be there, the track data need it to be running this line, the registration
        // needs it to have the train in service, and the picture of the traffic has to have come.
        if let centre = x.centre {
            let answered: Bool
            switch step {
            case .zone: answered = centre.connected
            case .database: answered = centre.onLine
            case .supervision: answered = centre.inService
            case .discovery: answered = centre.pictured
            default: answered = true
            }
            guard answered else {
                stepClock = step.mark
                waited += x.dt
                return
            }
        }
        waited = 0
        if step.endsStage { stepClock = 0 }
        narrated = 0
        switch step {
        case .scan:
            // Each radio has listened on every channel: the cell heard best is the one to join.
            let heard = front.attached && front.level >= rear.level ? front : rear
            startup.accessPoint = heard.accessPoint
            startup.level = heard.level
            startup.cell = cell
            report(.cellHeard(accessPoint: heard.accessPoint),
                   String(format: "CELLULE %02d · BORNE %03d ENTENDUE À %@ dBm · %@ MHz", cell + 1, heard.accessPoint, PCCLink.decimal(heard.level, 0), PCCLink.megahertz(channel)),
                   clock: x.clock)
        case .radio:
            // A slot is asked for in one cycle and given in the next.
            slot = 1 + (cell * 3 + rame) % PCCLink.slots
            startup.slot = slot
            report(.synchronised(slot: slot), String(format: "CYCLE DE %.0f ms ACQUIS · CRÉNEAU %d / %d ATTRIBUÉ", PCCLink.cycle * 1000, slot, PCCLink.slots), clock: x.clock)
            report(.authenticating, String(format: "AUTHENTIFICATION 802.1X · CERTIFICAT RAME %02d", rame), clock: x.clock)
        case .authentication:
            access.authenticated = true
            access.reauthentication = PCCLink.reauthenticationPeriod
            report(.authenticated, "EAP-SUCCESS · AUTHENTIFICATION ACCEPTÉE PAR LE SERVEUR", clock: x.clock)
        case .admission:
            access.admitted = true
            report(.admitted(network: PCCLink.signallingNetwork), "ADMISSION RÉSEAU (NAC) ACCORDÉE · VLAN \(PCCLink.signallingNetwork) SIGNALISATION", clock: x.clock)
        case .addressing:
            report(.addressed, "ADRESSE \(address)/24 ATTRIBUÉE · PASSERELLE \(address(of: .gateway))", clock: x.clock)
        case .routing:
            access.routed = true
            access.byFront = front.attached && (!rear.attached || front.level >= rear.level)
            let paths = (front.attached ? 1 : 0) + (rear.attached ? 1 : 0)
            startup.paths = paths
            startup.byFront = access.byFront
            report(.routed(paths: paths), "ROUTES APPRISES : \(paths) CHEMIN\(paths > 1 ? "S" : "") RADIO · ÉMISSION PAR LA RADIO \(access.byFront ? "AVANT" : "ARRIÈRE")", clock: x.clock)
        case .time:
            // What the train's clock was out by is the game's own figure, the same for a set on a line.
            startup.offset = 2 + (rame * 7 + lineOctet * 3) % 9
            report(.clockSet(offset: startup.offset), "HEURE REÇUE DE \(address(of: .time)) · ÉCART CORRIGÉ : \(startup.offset) ms", clock: x.clock)
        case .tunnel:
            access.tunnelled = true
            access.keys = PCCLink.keyPeriod
            report(.tunnelOpened, "TUNNEL CHIFFRÉ OUVERT AVEC LA PASSERELLE \(address(of: .gateway))", clock: x.clock)
        case .zone:
            startup.zone = zone
            report(.zoneSession(zone: zone), "SESSION SÛRE OUVERTE AVEC CZ \(zone + 1) · IDENTITÉS VÉRIFIÉES", clock: x.clock)
        case .database:
            report(.databaseChecked, "DONNÉES DE VOIE RÉVISION \(database.isEmpty ? "—" : database) : CONFORMES À CELLES DU CZ", clock: x.clock)
        case .supervision:
            report(.registered, String(format: "RAME %02d INSCRITE AU %@ · MISSION REÇUE", rame, pccName), weight: .notable, clock: x.clock)
        case .discovery:
            others = x.others.sorted { abs($0.distance) < abs($1.distance) }
            startup.rames = others.count
            var text = "IMAGE DU TRAFIC REÇUE : \(others.count) RAME\(others.count > 1 ? "S" : "")"
            if let ahead { text += String(format: " · RAME %02d EN AVAL À %@", ahead.number, PCCLink.metres(ahead.distance)) }
            report(.discovered(rames: others.count), text, clock: x.clock)
        case .localisation:
            startup.chainage = x.chainage
            startup.uncertainty = CBTC.uncertainty(sinceBeacon: 0)
            report(.localised, "RAME LOCALISÉE PAR LE CZ \(zone + 1) : PK \(PCCLink.metres(x.chainage)) · ± \(PCCLink.decimal(startup.uncertainty, 1)) m", clock: x.clock)
            state = .established
            sinceSignIn = 0
        }
        startup.times.append(elapsed - began)
        self.step = Step(rawValue: step.rawValue + 1)
    }

    /// What keeps the train on the network once it is on it: the router sends by whichever radio hears
    /// better, the train proves who it is again when its admission runs out, the tunnel's keys are renewed,
    /// and the picture of the traffic is kept up.
    private mutating func keepAccess(_ x: Input) {
        guard isUp else { return }
        let front = self.front.attached ? self.front.level : -200, rear = self.rear.attached ? self.rear.level : -200
        if access.byFront ? rear > front + 6 : front > rear + 6 {
            access.byFront.toggle()
            access.changes += 1
        }
        access.reauthentication -= x.dt
        if access.reauthentication <= 0 {
            access.reauthentication = PCCLink.reauthenticationPeriod
            report(.reauthenticated, "RÉAUTHENTIFICATION 802.1X ACCEPTÉE", clock: x.clock)
        }
        access.keys -= x.dt
        if access.keys <= 0 {
            access.keys = PCCLink.keyPeriod
            report(.keysRenewed, "CLÉS DU TUNNEL RENOUVELÉES", clock: x.clock)
        }
        pictureClock += x.dt
        if pictureClock >= 1 {
            pictureClock = 0
            others = x.others.sorted { abs($0.distance) < abs($1.distance) }
        }
    }

    /// For tools that have just put the train somewhere else: the authority the zone controller has for it
    /// there, as if a message had brought it this instant.
    mutating func debugReceive(_ authority: MovementAuthority) {
        guard isUp else { return }
        received = authority
        authorityAge = 0
    }

    /// The periodic flows: each sends when it is due, and says what is true at that moment.
    private mutating func exchange(_ x: Input) {
        var up = 0.0, down = 0.0
        // Nothing passes while the tunnel is down, and what the zone controller sends does not come while
        // it is changing over; what the train sends it then goes unacknowledged.
        let closed = fault == .tunnel, zoneAway = fault == .zoneController || x.centre?.connected == false
        for i in flows.indices {
            let kind = flows[i].kind
            guard let period = kind.period else { continue }
            flows[i].due -= x.dt
            guard flows[i].due <= 0 else { continue }
            // A step may be longer than a period: every message due in it is counted.
            let sent = 1 + Int(-flows[i].due / period)
            flows[i].due += Double(sent) * period
            if closed || (zoneAway && !kind.isUplink) { continue }
            let bits = Double(sent * kind.size * 8)
            if kind.isUplink { up += bits } else { down += bits }
            flows[i].frames += sent
            flows[i].bytes += sent * kind.size
            let through = count(sent, uplink: kind.isUplink, unanswered: zoneAway)
            if kind == .authority && through > 0, let authority = x.authority {
                authorityAge = 0
                received = authority
            }
            switch kind {
            case .location:
                flows[i].content = "PK \(PCCLink.metres(x.chainage)) · \(PCCLink.decimal(abs(x.speed) * 3.6, 1)) km/h · RAME INTÈGRE"
            case .status:
                let doors: String
                switch x.doors.phase {
                case .closed: doors = "PORTES FERMÉES"
                case .opening, .open: doors = x.doors.side == .right ? "PORTES OUVERTES D" : "PORTES OUVERTES G"
                case .warning, .closing: doors = "FERMETURE PORTES"
                }
                flows[i].content = "\(x.automatic ? x.mode.code : "CM") · \(doors) · \(x.passengers) VOY." + (x.emergency ? " · FU" : "")
            case .authority:
                if let authority = x.authority, authority.limit != .horizon {
                    flows[i].content = "FIN À \(PCCLink.metres(authority.end - x.position)) · \(authority.cause)"
                } else {
                    flows[i].content = "VOIE LIBRE AU-DELÀ DE \(PCCLink.metres(CBTC.horizon))"
                }
            case .lineData:
                var text = "LIMITE \(x.limit) km/h"
                if let next = x.nextLimit { text += " · \(next.limit) À \(PCCLink.metres(next.distance))" }
                flows[i].content = text
            case .health:
                flows[i].content = "DEMANDE D'ÉTAT · RÉPONSE EN \(Int(latency.rounded())) ms"
            case .regulation:
                break
            }
        }
        rates.up += up
        rates.down += down
        rates.time += x.dt
        if rates.time >= 3 {
            // Bits a second each way, over the last three seconds: long enough to hold a whole number of
            // nearly every flow's messages, so that the figure does not waver with where the window falls.
            let sentRate = rates.up / rates.time, receivedRate = rates.down / rates.time
            uplinkRate += (sentRate * (1 - loss) - uplinkRate) * 0.6
            downlinkRate += (receivedRate * (1 - loss) - downlinkRate) * 0.6
            rates = (0, 0, 0)
        }
    }

    /// Counts `messages` sent one way, and what became of each: lost on the air as often as the link is
    /// losing them, or, of those the train receives when it hears poorly or through interference, rejected
    /// for coming late or damaged. `unanswered` is for what the train sends to something that is not there.
    /// Returns how many got through.
    @discardableResult
    private mutating func count(_ messages: Int, uplink: Bool, unanswered: Bool = false) -> Int {
        let best = max(front.attached ? front.level : -200, rear.attached ? rear.level : -200)
        let spoiled = Float(min(0.02, max(0, PCCLink.plannedLevel - best) * 0.0008)) + (fault == .interference ? 0.03 : 0)
        var through = 0
        for _ in 0..<messages {
            let lost = random.chance(Float(loss))
            if uplink {
                counters.sent += 1
                if !lost && !unanswered {
                    counters.acknowledged += 1
                    through += 1
                }
            } else if lost {
                counters.missed += 1
            } else if spoiled > 0 && random.chance(spoiled) {
                counters.rejected += 1
            } else {
                counters.received += 1
                through += 1
            }
        }
        return through
    }

    /// Says when the movement authority runs out, and when it is renewed.
    private mutating func watchAuthority(_ x: Input) {
        let has = hasAuthority
        if has && !hadAuthority {
            if counters.sent > 50 {
                report(.authorityRenewed, "AUTORISATION DE MOUVEMENT RENOUVELÉE", weight: .notable, clock: x.clock)
            } else if !granted {
                // The last thing signing in waits for: the train is under CBTC from here.
                startup.authority = elapsed - began
                report(.authorityGranted, "PREMIÈRE AUTORISATION DE MOUVEMENT REÇUE · RAME SOUS CBTC", weight: .notable, clock: x.clock)
            }
            granted = true
            hadAuthority = true
        } else if !has && hadAuthority {
            report(.authorityExpired, "AUTORISATION DE MOUVEMENT EXPIRÉE", weight: .alarm, clock: x.clock)
            hadAuthority = false
        }
    }

    /// What goes wrong, when it does: one thing at a time, for a while, as often as `incidents` says.
    private mutating func happen(_ x: Input) {
        if let fault {
            faultLeft -= x.dt
            if faultLeft <= 0 { clear(fault, clock: x.clock) }
            return
        }
        guard let interval = incidents.interval, isUp else { return }
        if nextFault <= 0 { nextFault = Double(random.range(interval.lowerBound, interval.upperBound)) }
        nextFault -= x.dt
        guard nextFault <= 0 else { return }
        var pick = random.unit() * Fault.allCases.reduce(0) { $0 + $1.weight }
        let chosen = Fault.allCases.first { fault in
            pick -= fault.weight
            return pick <= 0
        } ?? .interference
        begin(chosen, for: Double(random.range(chosen.duration.lowerBound, chosen.duration.upperBound)), clock: x.clock)
    }

    /// Something goes wrong, for `seconds`.
    mutating func begin(_ fault: Fault, for seconds: Double, clock: Double) {
        if let present = self.fault { clear(present, clock: clock) }
        self.fault = fault
        faultLeft = seconds
        let text: String
        switch fault {
        case .accessPoint: text = String(format: "BORNE %03d HORS SERVICE · RADIO AVANT SANS PORTEUSE", front.accessPoint)
        case .interference: text = "BROUILLAGE SUR \(PCCLink.megahertz(channel)) MHz · MESSAGES PERDUS"
        case .zoneController: text = "CZ \(zone + 1) NE RÉPOND PLUS · BASCULE SUR LE SECOURS"
        case .supervision: text = "SUPERVISION \(pccName) INJOIGNABLE"
        case .tunnel:
            text = "RENOUVELLEMENT DES CLÉS ÉCHOUÉ · TUNNEL FERMÉ"
            access.tunnelled = false
        case .cell: text = String(format: "CELLULE %02d SILENCIEUSE", cell + 1)
        }
        report(.fault(fault), text, weight: fault == .cell || fault == .zoneController ? .alarm : .notable, clock: clock)
    }

    private mutating func clear(_ fault: Fault, clock: Double) {
        self.fault = nil
        radioClock = 1
        let text: String
        switch fault {
        case .accessPoint: text = "LIAISON DE NOUVEAU SUR DEUX RADIOS"
        case .interference: text = "FIN DU BROUILLAGE"
        case .zoneController: text = "SESSION REPRISE PAR CZ \(zone + 1) SECOURS"
        case .supervision: text = "SUPERVISION \(pccName) DE NOUVEAU JOINTE"
        case .tunnel:
            text = "TUNNEL CHIFFRÉ ROUVERT · NOUVELLES CLÉS"
            access.tunnelled = true
            access.keys = PCCLink.keyPeriod
        case .cell: text = String(format: "CELLULE %02d DE NOUVEAU ENTENDUE", cell + 1)
        }
        report(.faultCleared(fault), text, clock: clock)
    }

    /// Takes an order from the supervision, if it is not the one already in force.
    private mutating func regulate(_ text: String) -> Bool {
        guard text != regulated else { return false }
        regulated = text
        let i = FlowKind.regulation.rawValue
        flows[i].frames += 1
        flows[i].bytes += FlowKind.regulation.size
        flows[i].content = text
        counters.received += 1
        return true
    }

    /// What is said only when something happens: the supervision's orders, the train's reports, alarms.
    private mutating func happenings(_ x: Input) {
        if x.atPlatform != wasAtPlatform || x.station != lastStation {
            if x.atPlatform {
                note("ARRIVÉE \(x.station.uppercased()) SIGNALÉE", uplink: true, clock: x.clock)
            } else if wasAtPlatform && !lastStation.isEmpty {
                note("DÉPART \(lastStation.uppercased()) SIGNALÉ", uplink: true, clock: x.clock)
            }
            wasAtPlatform = x.atPlatform
            lastStation = x.station
        }
        // The supervision's order of the moment: when to leave a platform, or how to run to the next. None
        // comes while the supervision cannot be reached.
        if fault != .supervision && fault != .tunnel {
            let order: String
            if x.atPlatform {
                order = x.held ? (x.heldByOrder ? "RETENUE À QUAI · ORDRE DU PCC" : "RETENUE À QUAI · ESPACEMENT") : "DÉPART À \(PCCLink.time(x.departure))"
            } else if x.deviation > 20 {
                order = "MARCHE TENDUE · RETARD \(PCCLink.span(x.deviation))"
            } else if x.deviation < -30 {
                order = "MARCHE DÉTENDUE · AVANCE \(PCCLink.span(-x.deviation))"
            } else {
                order = "MARCHE NORMALE"
            }
            if regulate(order) {
                note("RÉGULATION : " + order, uplink: false, weight: x.held || x.deviation > 20 ? .notable : .routine, clock: x.clock)
            }
        }
        if x.emergency != wasEmergency {
            wasEmergency = x.emergency
            if x.emergency {
                note("ALARME : FREINAGE D'URGENCE · PK \(PCCLink.metres(x.chainage))", uplink: true, weight: .alarm, clock: x.clock)
            } else {
                note("FIN D'ALARME : FREIN D'URGENCE DESSERRÉ", uplink: true, clock: x.clock)
            }
        }
    }

    // MARK: Wording

    /// A distance in whole metres with thin groups of three: 3 412 m.
    static func metres(_ value: Double) -> String {
        var digits = String(Int(max(value, 0).rounded()))
        var out = ""
        while digits.count > 3 {
            out = " " + digits.suffix(3) + out
            digits.removeLast(3)
        }
        return digits + out + " m"
    }

    static func decimal(_ value: Double, _ places: Int) -> String {
        String(format: "%.\(places)f", value).replacingOccurrences(of: ".", with: ",")
    }

    static func megahertz(_ value: Double) -> String {
        let whole = Int(value)
        return "\(whole / 1000) \(String(format: "%03d", whole % 1000)),\(Int((value - Double(whole)) * 10))"
    }

    static func time(_ seconds: Double) -> String {
        let t = Int(seconds) % 86_400
        return String(format: "%02d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
    }

    static func span(_ seconds: Double) -> String {
        let t = Int(seconds.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
