//
//  CabPages.swift
//  Cabine
//
//  What the two desk displays show. The left one is the technical display: doors, a synopsis of the rame,
//  the forces on it, and a page for each of its systems. The right one is the service display: the next stop
//  and what lies before it, the profile of the line ahead, the whole line with its trains and times, the
//  energy account, the figures of the service, and the journal. Text on them is French, as it is on the
//  train this one is modelled on.
//
//  Pages are drawn in a 648 × 396 space whatever the resolution of the texture behind them.
//

import Foundation
import CoreGraphics
import CoreText

/// Pages of the technical display, left of the instruments.
enum TechnicalPage: Int, CaseIterable, Sendable {
    case doors, train, motion, traction, braking, air, supply, running, comfort

    /// Legend of the page's tab along the bottom of the display.
    var tab: String {
        switch self {
        case .doors: "PORTES"
        case .train: "RAME"
        case .motion: "MARCHE"
        case .traction: "TRACTION"
        case .braking: "FREIN"
        case .air: "AIR"
        case .supply: "ÉLEC"
        case .running: "PNEUS"
        case .comfort: "CONFORT"
        }
    }

    /// Pages that show measurements, and so are redrawn several times a second.
    var isLive: Bool { self != .doors }
}

/// Pages of the service display, right of the instruments.
enum ServicePage: Int, CaseIterable, Sendable {
    case service, profile, line, energy, summary, journal, network, diagnostics, messages

    var tab: String {
        switch self {
        case .service: "SERVICE"
        case .profile: "PROFIL"
        case .line: "LIGNE"
        case .energy: "ÉNERGIE"
        case .summary: "BILAN"
        case .journal: "JOURNAL"
        case .network: "RÉSEAU"
        case .diagnostics: "DIAG"
        case .messages: "MSG"
        }
    }

    var isLive: Bool { self != .service }
}

extension TrainSystems.Modulation {
    /// As the traction page names it.
    var legend: String {
        switch self {
        case .blocked: "BLOQUÉ"
        case .asynchronous: "MLI ASYNC."
        case .ninePulse: "MLI SYNC. 9"
        case .fivePulse: "MLI SYNC. 5"
        case .threePulse: "MLI SYNC. 3"
        case .fullWave: "PLEINE ONDE"
        }
    }
}

extension TrainSystems.BrakeMode {
    var legend: String {
        switch self {
        case .none: "—"
        case .regenerative: "RÉCUP."
        case .mixed: "MIXTE"
        case .rheostatic: "RHÉO."
        }
    }
}

extension TrainSystems.EventKind {
    /// The line the journal page prints for this event.
    var legend: String {
        switch self {
        case let .inService(rame): String(format: "MISE EN SERVICE DE LA RAME %02d", rame)
        case let .compressorStarted(car): "COMPRESSEUR \(Rame.cars[car].name) : MARCHE"
        case let .compressorStopped(car): "COMPRESSEUR \(Rame.cars[car].name) : ARRÊT"
        case let .doorsOpened(side): side == .right ? "OUVERTURE DES PORTES À DROITE" : "OUVERTURE DES PORTES À GAUCHE"
        case .doorsLocked: "PORTES FERMÉES ET VERROUILLÉES"
        case .emergencyBrake: "FREINAGE D'URGENCE"
        case .emergencyReleased: "DESSERRAGE DU FREIN D'URGENCE"
        case .rheostaticBraking: "LIGNE NON RÉCEPTIVE : FREINAGE RHÉOSTATIQUE"
        case let .lowLineVoltage(volts): "TENSION LIGNE BASSE : \(volts) V"
        case let .mode(mode): "COMMUTATEUR CONDUITE SUR \(mode.code)"
        case let .automaticDriving(engaged): engaged ? "CONDUITE AUTOMATIQUE ENCLENCHÉE" : "REPRISE EN CONDUITE MANUELLE"
        case let .departure(station): "DÉPART DE \(station.uppercased())"
        case let .arrival(station): "ARRIVÉE À \(station.uppercased())"
        case let .link(event): event.line
        case let .prepared(step): step.doneLegend
        case let .loadShedding(on): on ? "DÉLESTAGE EN SERVICE" : "DÉLESTAGE HORS SERVICE"
        }
    }
}

extension Session.Preparation {
    /// What the driver is to do at this step, as the preparation page words it.
    var legend: String {
        switch self {
        case .asleep: "MISE EN SERVICE : COMMUTATEUR SUR 1"
        case .starting: "DÉMARRAGE DES CALCULATEURS"
        case .breakers: "FERMETURE DES DISJONCTEURS"
        case .loadShedding: "DÉLESTAGE : COMMUTATEUR SUR 0"
        case .charging: "REMPLISSAGE DE LA CONDUITE PRINCIPALE"
        case .brakeTest: "ESSAI DE FREIN : F5 PUIS 0"
        case .vigilanceTest: "ESSAI DE LA VEILLE : BOUTON VIGILANCE"
        case .radioCheck: "ESSAI RADIO : APPEL DU PCC"
        case .departure: "INVERSEUR AV · OUVERTURE DES PORTES"
        }
    }

    /// What has been done once this step is over, as the journal words it.
    var doneLegend: String {
        switch self {
        case .asleep: "MISE EN SERVICE : BATTERIES EN CIRCUIT"
        case .starting: "CALCULATEURS ET ÉCRANS DÉMARRÉS"
        case .breakers: "DISJONCTEURS FERMÉS · HAUTE TENSION PRÉSENTE"
        case .loadShedding: "DÉLESTAGE VÉRIFIÉ : HORS SERVICE"
        case .charging: "CONDUITE PRINCIPALE À LA PRESSION DE SERVICE"
        case .brakeTest: "ESSAI DE FREIN SATISFAISANT"
        case .vigilanceTest: "ESSAI DE LA VEILLE AUTOMATIQUE SATISFAISANT"
        case .radioCheck: "ESSAI RADIO AVEC LE PCC SATISFAISANT"
        case .departure: "RAME EN SERVICE VOYAGEURS"
        }
    }
}

extension PCCLink.Step {
    /// What the network pages call this step of signing in.
    var legend: String {
        switch self {
        case .scan: "BALAYAGE DES CANAUX"
        case .radio: "SYNCHRONISATION RADIO"
        case .authentication: "AUTHENTIFICATION 802.1X"
        case .admission: "ADMISSION RÉSEAU (NAC)"
        case .addressing: "ADRESSAGE DU ROUTEUR"
        case .routing: "ROUTAGE"
        case .time: "SYNCHRONISATION HORAIRE"
        case .tunnel: "TUNNEL CHIFFRÉ"
        case .zone: "SESSION CZ"
        case .database: "DONNÉES DE VOIE"
        case .supervision: "INSCRIPTION AU PCC"
        case .discovery: "IMAGE DU TRAFIC"
        case .localisation: "LOCALISATION"
        }
    }
}

extension PCCLink.Equipment {
    /// What the diagnostics page calls this piece of wayside equipment.
    func legend(zone: Int) -> String {
        switch self {
        case .gateway: "PASSERELLE"
        case .authentication: "SERVEUR AAA"
        case .zoneController: "CONTRÔLEUR CZ \(zone + 1)"
        case .supervision: "SUPERVISION PCC"
        case .time: "SERVEUR HORAIRE"
        case .maintenance: "MAINTENANCE"
        }
    }
}

extension PCCLink.Event {
    /// The line the journal page prints for this event: what happened to the network, or what came by radio.
    var line: String {
        switch self {
        case .ringing: "PHONIE : APPEL DU PCC"
        case let .said(word, _): "PCC : " + word.text
        default: "RÉSEAU : " + legend
        }
    }

    /// What happened to the network, in the journal's words.
    var legend: String {
        switch self {
        case .ringing, .said: ""
        case .scanning: "BALAYAGE DES CANAUX RADIO"
        case let .cellHeard(accessPoint): String(format: "BORNE %03d ENTENDUE, SYNCHRONISATION", accessPoint)
        case let .synchronised(slot): "RADIO SYNCHRONISÉE · CRÉNEAU \(slot)"
        case .authenticating: "AUTHENTIFICATION 802.1X EN COURS"
        case .authenticated: "AUTHENTIFICATION ACCEPTÉE"
        case let .admitted(network): "ADMISSION (NAC) ACCORDÉE · VLAN \(network)"
        case .addressed: "ADRESSE ATTRIBUÉE AU ROUTEUR EMBARQUÉ"
        case let .routed(paths): "ROUTEUR EMBARQUÉ PRÊT · \(paths) CHEMIN\(paths > 1 ? "S" : "") RADIO"
        case let .clockSet(offset): "HORLOGE SYNCHRONISÉE · ÉCART \(offset) ms"
        case .tunnelOpened: "TUNNEL CHIFFRÉ OUVERT"
        case let .zoneSession(zone): "SESSION OUVERTE AVEC CZ \(zone + 1)"
        case .databaseChecked: "DONNÉES DE VOIE CONFORMES"
        case .registered: "RAME INSCRITE AU PCC"
        case let .discovered(rames): "IMAGE DU TRAFIC REÇUE · \(rames) RAME\(rames > 1 ? "S" : "")"
        case .localised: "RAME LOCALISÉE"
        case .authorityGranted: "PREMIÈRE AUTORISATION DE MOUVEMENT · RAME SOUS CBTC"
        case let .zoneTransfer(from, to): "TRANSFERT CZ \(from + 1) → CZ \(to + 1)"
        case .reauthenticated: "RÉAUTHENTIFICATION ACCEPTÉE"
        case .keysRenewed: "CLÉS DU TUNNEL RENOUVELÉES"
        case .lost: "LIAISON RADIO PERDUE"
        case .restored: "LIAISON RADIO RÉTABLIE"
        case let .fault(fault):
            switch fault {
            case .accessPoint: "BORNE HORS SERVICE · UNE SEULE RADIO"
            case .interference: "BROUILLAGE · MESSAGES PERDUS"
            case .zoneController: "CONTRÔLEUR DE ZONE EN BASCULE SUR LE SECOURS"
            case .supervision: "SUPERVISION PCC INJOIGNABLE"
            case .tunnel: "CLÉS NON RENOUVELÉES · TUNNEL FERMÉ"
            case .cell: "CELLULE RADIO SILENCIEUSE"
            }
        case let .faultCleared(fault):
            switch fault {
            case .accessPoint: "LIAISON DE NOUVEAU SUR DEUX RADIOS"
            case .interference: "FIN DU BROUILLAGE"
            case .zoneController: "SESSION REPRISE PAR LE CZ DE SECOURS"
            case .supervision: "SUPERVISION PCC DE NOUVEAU JOINTE"
            case .tunnel: "TUNNEL CHIFFRÉ ROUVERT"
            case .cell: "CELLULE RADIO DE NOUVEAU ENTENDUE"
            }
        case .authorityExpired: "AUTORISATION DE MOUVEMENT EXPIRÉE"
        case .authorityRenewed: "AUTORISATION DE MOUVEMENT RENOUVELÉE"
        case .centreSilent: "PCC INJOIGNABLE"
        case .centreBack: "PCC DE NOUVEAU JOINT"
        }
    }

    /// True for what the journal prints in red, and for what it prints in amber.
    var isAlarm: Bool {
        switch self {
        case .lost, .authorityExpired, .centreSilent, .fault(.cell), .fault(.zoneController): true
        default: false
        }
    }

    var isCaution: Bool {
        if case .fault = self { return !isAlarm }
        return false
    }
}

enum CabPages {
    static let size = CGSize(width: 648, height: 396)
    /// Pixels of display texture for every unit of the drawing space.
    static let scale = 2

    /// The train is rolling: the motors turn whether or not they are powered.
    private static func moving(_ s: TrainSystems) -> Bool {
        (s.traction.first?.motors.first?.speed ?? 0) > 30
    }

    // MARK: Palette and type

    private static let background: UInt32 = 0x06121C
    private static let band: UInt32 = 0x0C2231
    private static let rule: UInt32 = 0x24465C
    private static let text: UInt32 = 0xDCEBF2
    private static let dim: UInt32 = 0x7FA0B2
    private static let faint: UInt32 = 0x3F6F88
    private static let accent: UInt32 = 0xFF8A3D
    private static let green: UInt32 = 0x58D68D
    private static let amber: UInt32 = 0xFFB02E
    private static let red: UInt32 = 0xFF5A4A
    private static let cyan: UInt32 = 0x5AC8FA
    private static let cell: UInt32 = 0x16384C

    private static func heading(_ size: CGFloat) -> CTFont { Canvas.font("AvenirNext-DemiBold", size) }
    private static func strong(_ size: CGFloat) -> CTFont { Canvas.font("AvenirNext-Bold", size) }
    private static func digits(_ size: CGFloat) -> CTFont { Canvas.font("Menlo-Bold", size) }

    /// Number with a decimal comma, as French instruments write it.
    private static func number(_ value: Double, _ places: Int = 0, signed: Bool = false) -> String {
        // A figure that rounds to nothing carries no sign.
        let nothing = abs(value) < 0.5 * pow(10, -Double(places))
        let format = signed && !nothing ? "%+.\(places)f" : "%.\(places)f"
        // The zero is a Double like the figure: left to itself it would be an Int, which is no argument
        // for %f, and Foundation says so in the log every time.
        let shown: Double = nothing ? 0 : value
        return String(format: format, shown).replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−")
    }

    /// Whole number with thin groups of three: 212 044.
    private static func grouped(_ value: Double) -> String {
        var digits = String(Int(value.rounded()))
        var out = ""
        while digits.count > 3 {
            out = " " + digits.suffix(3) + out
            digits.removeLast(3)
        }
        return digits + out
    }

    private static func clock(_ seconds: Double) -> String {
        let t = Int(seconds) % 86_400
        return String(format: "%02d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
    }

    /// Minutes and seconds late (+) or early (−).
    private static func deviation(_ seconds: Double) -> String {
        let t = Int(abs(seconds).rounded())
        return String(format: "%@%d:%02d", seconds < 0 ? "−" : "+", t / 60, t % 60)
    }

    // MARK: Furniture shared by every page

    /// Background, title band and the row of page tabs.
    private static func frame(_ c: Canvas, title: String, status: String, statusColor: UInt32, tabs: [String], selected: Int, tall: Bool = false) {
        let w = size.width
        c.fill(Canvas.color(background))
        let bandHeight: CGFloat = tall ? 62 : 46
        c.fillRect(CGRect(x: 0, y: 0, width: w, height: bandHeight), Canvas.color(band))
        if !title.isEmpty {
            c.text(title, at: CGPoint(x: 22, y: bandHeight / 2 + 1), font: heading(tall ? 26 : 21), color: Canvas.color(text), align: .left, tracking: 3)
        }
        if !status.isEmpty {
            c.text(status, at: CGPoint(x: w - 18, y: bandHeight / 2 + 1), font: strong(tall ? 24 : 18), color: Canvas.color(statusColor), align: .right, maxWidth: 330)
        }
        tabStrip(c, tabs: tabs, selected: selected)
    }

    private static func tabStrip(_ c: Canvas, tabs: [String], selected: Int) {
        let w = size.width, top: CGFloat = 376
        c.fillRect(CGRect(x: 0, y: top, width: w, height: size.height - top), Canvas.color(band))
        let width = w / CGFloat(tabs.count)
        for (i, tab) in tabs.enumerated() {
            let x = CGFloat(i) * width
            if i == selected {
                c.fillRect(CGRect(x: x + 2, y: top + 2, width: width - 4, height: 16), Canvas.color(accent), radius: 4)
            }
            c.text(tab, at: CGPoint(x: x + width / 2, y: top + 10), font: strong(11), color: Canvas.color(i == selected ? background : dim),
                   tracking: 1, maxWidth: width - 10)
        }
    }

    private static func label(_ c: Canvas, _ string: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 13, color: UInt32 = dim, align: TextAlign = .left, maxWidth: CGFloat? = nil) {
        c.text(string, at: CGPoint(x: x, y: y), font: heading(size), color: Canvas.color(color), align: align, tracking: 1.2, maxWidth: maxWidth)
    }

    private static func value(_ c: Canvas, _ string: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 17, color: UInt32 = text, align: TextAlign = .center, maxWidth: CGFloat? = nil) {
        c.text(string, at: CGPoint(x: x, y: y), font: digits(size), color: Canvas.color(color), align: align, maxWidth: maxWidth)
    }

    /// Horizontal bar filled from the left.
    private static func bar(_ c: Canvas, _ rect: CGRect, fraction: Double, color: UInt32) {
        c.fillRect(rect, Canvas.color(band), radius: rect.height / 2)
        let f = CGFloat(min(max(fraction, 0), 1))
        if f > 0.01 {
            c.fillRect(CGRect(x: rect.minX, y: rect.minY, width: max(rect.height, rect.width * f), height: rect.height), Canvas.color(color), radius: rect.height / 2)
        }
    }

    /// Horizontal bar that grows either way from its middle: right for positive, left for negative.
    private static func centredBar(_ c: Canvas, _ rect: CGRect, fraction: Double, positive: UInt32, negative: UInt32) {
        c.fillRect(rect, Canvas.color(band), radius: 2)
        let f = CGFloat(min(max(fraction, -1), 1))
        let mid = rect.midX
        if f > 0.01 {
            c.fillRect(CGRect(x: mid, y: rect.minY, width: rect.width / 2 * f, height: rect.height), Canvas.color(positive))
        } else if f < -0.01 {
            c.fillRect(CGRect(x: mid + rect.width / 2 * f, y: rect.minY, width: -rect.width / 2 * f, height: rect.height), Canvas.color(negative))
        }
        c.line(from: CGPoint(x: mid, y: rect.minY - 2), to: CGPoint(x: mid, y: rect.maxY + 2), Canvas.color(dim), width: 1)
    }

    /// Centres of the five car columns, drawn like the train itself with the leading car on the right.
    private static let carColumns: [CGFloat] = (0..<5).map { 582 - CGFloat($0) * 96 }
    /// Centres of the three motor car columns, leading motor car on the right.
    private static let motorColumns: [CGFloat] = (0..<3).map { 558 - CGFloat($0) * 160 }

    /// Row of car names heading a table.
    private static func carHeader(_ c: Canvas, y: CGFloat, columns: [CGFloat], cars: [Int], width: CGFloat) {
        for (column, car) in zip(columns, cars) {
            let motor = Rame.cars[car].kind == .motor
            c.fillRect(CGRect(x: column - width / 2, y: y - 12, width: width, height: 24), Canvas.color(cell), radius: 6)
            c.strokeRect(CGRect(x: column - width / 2, y: y - 12, width: width, height: 24), Canvas.color(motor ? accent : faint), width: 1.5, radius: 6)
            c.text(Rame.cars[car].name, at: CGPoint(x: column, y: y + 1), font: strong(15), color: Canvas.color(text))
        }
        if let first = columns.first {
            c.text("▶", at: CGPoint(x: first + width / 2 + 10, y: y + 1), font: strong(12), color: Canvas.color(dim))
        }
    }

    private static func waiting(_ c: Canvas) {
        c.text("EN ATTENTE DES DONNÉES", at: CGPoint(x: size.width / 2, y: 200), font: heading(18), color: Canvas.color(dim), tracking: 2)
    }

    // MARK: Technical display

    static func drawTechnical(_ c: Canvas, _ d: CabDisplayData, _ systems: TrainSystems?) {
        if let boot = d.boot {
            starting(c, boot, name: "ÉCRAN TECHNIQUE")
            return
        }
        if let step = d.preparation {
            preparation(c, step: step, note: d.preparationNote)
            return
        }
        let tabs = TechnicalPage.allCases.map(\.tab)
        guard let s = systems, d.technicalPage != .doors else {
            doors(c, d, systems, tabs: tabs)
            return
        }
        switch d.technicalPage {
        case .doors: break
        case .train: train(c, d, s, tabs: tabs)
        case .motion: motion(c, d, s, tabs: tabs)
        case .traction: traction(c, d, s, tabs: tabs)
        case .braking: braking(c, d, s, tabs: tabs)
        case .air: air(c, d, s, tabs: tabs)
        case .supply: supply(c, d, s, tabs: tabs)
        case .running: running(c, d, s, tabs: tabs)
        case .comfort: comfort(c, d, s, tabs: tabs)
        }
    }

    private static func doors(_ c: Canvas, _ d: CabDisplayData, _ systems: TrainSystems?, tabs: [String]) {
        let w = size.width
        let anyOpen = d.doorsLeftOpen > 0.02 || d.doorsRightOpen > 0.02
        frame(c, title: "PORTES", status: d.doorStatus, statusColor: anyOpen ? amber : green, tabs: tabs, selected: TechnicalPage.doors.rawValue, tall: true)

        // Five cars seen from above, front of the train on the right.
        let carW: CGFloat = 108, carH: CGFloat = 62, gap: CGFloat = 9
        let total = carW * 5 + gap * 4
        let x0 = (w - total) / 2, y0: CGFloat = 146
        for i in 0..<5 {
            let car = 4 - i
            let x = x0 + CGFloat(i) * (carW + gap)
            c.fillRect(CGRect(x: x, y: y0, width: carW, height: carH), Canvas.color(cell), radius: 9)
            c.strokeRect(CGRect(x: x, y: y0, width: carW, height: carH), Canvas.color(faint), width: 2, radius: 9)
            if i == 4 {
                c.fillRect(CGRect(x: x + carW - 22, y: y0 + 8, width: 14, height: carH - 16), Canvas.color(dim), radius: 4)
            }
            c.text(Rame.cars[car].name, at: CGPoint(x: x + (i == 4 ? carW / 2 - 8 : carW / 2), y: y0 + carH / 2 + 1), font: strong(15), color: Canvas.color(faint))
            for door in 0..<Rame.doorsPerSide {
                // The first door of a car is the one nearest the front.
                let dx = x + 18 + CGFloat(Rame.doorsPerSide - 1 - door) * 36
                let index = car * Rame.doorsPerSide + door
                // Left side of the train is drawn at the top.
                let left = systems.map { Float($0.leftDoors[index].position) } ?? d.doorsLeftOpen
                let right = systems.map { Float($0.rightDoors[index].position) } ?? d.doorsRightOpen
                for (open, yy) in [(left, y0 - 9), (right, y0 + carH - 1)] {
                    let color: UInt32 = open > 0.9 ? amber : (open > 0.02 ? red : green)
                    let spread = CGFloat(open) * 7
                    c.fillRect(CGRect(x: dx - spread, y: yy, width: 9, height: 10), Canvas.color(color))
                    c.fillRect(CGRect(x: dx + 11 + spread, y: yy, width: 9, height: 10), Canvas.color(color))
                }
            }
        }
        c.text("G", at: CGPoint(x: x0 - 19, y: y0 - 4), font: strong(20), color: Canvas.color(dim))
        c.text("D", at: CGPoint(x: x0 - 19, y: y0 + carH + 4), font: strong(20), color: Canvas.color(dim))
        c.text("▶", at: CGPoint(x: x0 + total + 18, y: y0 + carH / 2), font: strong(20), color: Canvas.color(dim))

        c.line(from: CGPoint(x: 18, y: 254), to: CGPoint(x: w - 18, y: 254), Canvas.color(rule), width: 2)
        c.text(d.platformSide, at: CGPoint(x: 22, y: 290), font: heading(24), color: Canvas.color(d.atPlatform ? accent : dim), align: .left)
        c.text("VOYAGEURS", at: CGPoint(x: w - 150, y: 280), font: heading(16), color: Canvas.color(dim), align: .right, tracking: 2)
        c.text("\(d.passengers)", at: CGPoint(x: w - 22, y: 286), font: digits(36), color: Canvas.color(text), align: .right)
        // Boarding progress
        bar(c, CGRect(x: 22, y: 334, width: w - 44, height: 16), fraction: Double(d.boarding), color: d.boarding >= 1 ? green : amber)
    }

    private static func train(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        let emergency = s.brakes.contains { $0.cylinder > 3.0 } && s.electricBrakeForce < 1
        // Nothing to report (RAS), unless the brake is on in emergency or the low-voltage load is shed.
        frame(c, title: "RAME \(s.rame.label)", status: emergency ? "FREINAGE D'URGENCE" : (s.shedding ? "\(Rame.designation) · DÉLESTAGE" : "\(Rame.designation) · RAS"),
              statusColor: emergency ? red : (s.shedding ? amber : green), tabs: tabs, selected: TechnicalPage.train.rawValue)
        let cars = Array(Rame.cars.indices)
        carHeader(c, y: 68, columns: carColumns, cars: cars, width: 78)

        let rows: [(String, (Int) -> (String, UInt32))] = [
            ("VOYAGEURS", { car in (number(s.saloons[car].passengers), text) }),
            ("CHARGE %", { car in
                let load = s.weighedLoad(ofCar: car) * 100
                return (number(load), load >= 100 ? red : (load >= 75 ? amber : green))
            }),
            ("EFFORT kN", { car in
                guard let unit = s.traction.first(where: { $0.car == car }) else { return ("—", faint) }
                return (number(unit.effort / 1000, signed: true), unit.effort > 500 ? accent : (unit.effort < -500 ? cyan : dim))
            }),
            ("COURANT A", { car in
                guard let unit = s.traction.first(where: { $0.car == car }) else { return ("—", faint) }
                return (number(unit.current, signed: true), unit.current > 5 ? accent : (unit.current < -5 ? cyan : dim))
            }),
            ("CF bar", { car in (number(s.brakes[car].cylinder, 1), s.brakes[car].cylinder > 0.25 ? amber : dim) }),
            ("T° INT. °C", { car in
                let t = s.saloons[car].temperature
                return (number(t, 1), t > 28 ? amber : text)
            })
        ]
        var y: CGFloat = 104
        for (name, cellValue) in rows {
            label(c, name, 22, y)
            for (column, car) in zip(carColumns, cars) {
                let (string, color) = cellValue(car)
                value(c, string, column, y, color: color)
            }
            y += 30
        }
        // Doors of the side that is working, as three lamps a car.
        label(c, "PORTES", 22, y)
        for (column, car) in zip(carColumns, cars) {
            for door in 0..<Rame.doorsPerSide {
                let index = car * Rame.doorsPerSide + door
                let open = max(s.leftDoors[index].position, s.rightDoors[index].position)
                let color: UInt32 = open > 0.9 ? amber : (open > 0.02 ? red : green)
                c.fillRect(CGRect(x: column + 14 - CGFloat(door) * 18, y: y - 6, width: 12, height: 12), Canvas.color(color), radius: 2)
            }
        }

        c.line(from: CGPoint(x: 18, y: 304), to: CGPoint(x: size.width - 18, y: 304), Canvas.color(rule), width: 2)
        let summary: [(String, String, UInt32)] = [
            ("LIGNE", number(s.supply.voltage) + " V", s.supply.voltage < 650 ? amber : text),
            ("I LIGNE", number(s.supply.current, signed: true) + " A", s.supply.current < -5 ? cyan : text),
            ("CP", number(s.air.mainReservoir, 1) + " bar", s.air.mainReservoir < 7 ? amber : text),
            ("BATTERIE", number(s.batteries[0].voltage, 1) + " V", text)
        ]
        for (i, item) in summary.enumerated() {
            let x = 22 + CGFloat(i) * 156
            label(c, item.0, x, 322, size: 12)
            value(c, item.1, x, 348, size: 20, color: item.2, align: .left)
        }
    }

    /// The train as a whole: how it is moving, what it is running on, and every force on it.
    private static func motion(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        let m = s.motion
        let v = abs(m.speed)
        let braking = m.electricBrake + m.frictionBrake
        let status: (String, UInt32) = v < 0.05 ? ("À L'ARRÊT", dim)
            : (m.traction > 1_500 ? ("TRACTION", accent) : (braking > 1_500 ? ("FREINAGE", cyan) : ("MARCHE SUR L'ERRE", green)))
        frame(c, title: "MARCHE", status: status.0, statusColor: status.1, tabs: tabs, selected: TechnicalPage.motion.rawValue)

        // How it is moving, and what it is on.
        let slope = m.slope * 1000
        let curved = m.radius.isFinite && m.radius < 2_500
        let figures: [(String, String, String, UInt32)] = [
            ("VITESSE", number(v * 3.6, 1), "km/h", text),
            ("ACCÉLÉRATION", number(m.acceleration, 2, signed: true), "m/s²", m.acceleration > 0.05 ? accent : (m.acceleration < -0.05 ? cyan : text)),
            (slope > 0.5 ? "RAMPE" : (slope < -0.5 ? "PENTE" : "PALIER"), number(abs(slope), 1), "‰", slope > 0.5 ? amber : (slope < -0.5 ? cyan : text)),
            (curved ? "COURBE, RAYON" : "ALIGNEMENT", curved ? number(m.radius) : "—", curved ? "m" : "", curved && m.radius < 150 ? amber : text),
            ("MASSE", number(m.mass / 1000, 1), "t", text)
        ]
        var y: CGFloat = 64
        for (name, figure, unit, color) in figures {
            label(c, name, 22, y, size: 11)
            value(c, figure, 22, y + 24, size: 24, color: color, align: .left)
            if !unit.isEmpty { label(c, unit, 22 + c.measure(figure, font: digits(24)) + 8, y + 28, size: 12) }
            y += 50
        }
        c.line(from: CGPoint(x: 212, y: 56), to: CGPoint(x: 212, y: 292), Canvas.color(rule), width: 2)

        // Every force at the rail: to the right what drives the train on, to the left what holds it back.
        let full = 250_000.0
        let forces: [(String, Double, UInt32)] = [
            ("MOTEURS", m.traction, accent),
            ("FREIN ÉLECTRIQUE", -m.electricBrake, cyan),
            ("FREIN MÉCANIQUE", -m.frictionBrake, amber),
            ("ROULEMENT", -m.rolling, dim),
            ("AIR", -m.air, dim),
            ("COURBE", -m.curve, dim),
            ("DÉCLIVITÉ", m.gradient, m.gradient < -500 ? amber : (m.gradient > 500 ? green : dim))
        ]
        y = 66
        for (name, force, color) in forces {
            label(c, name, 228, y, size: 12)
            value(c, number(force / 1000, 1, signed: true), 446, y, size: 15, color: abs(force) > 250 ? color : faint, align: .right)
            centredBar(c, CGRect(x: 458, y: y - 5, width: 172, height: 10), fraction: force / full, positive: color, negative: color)
            y += 27
        }
        c.line(from: CGPoint(x: 228, y: y - 12), to: CGPoint(x: size.width - 18, y: y - 12), Canvas.color(rule), width: 1)
        label(c, "RÉSULTANTE kN", 228, y + 4, size: 12, color: text)
        value(c, number(m.net / 1000, 1, signed: true), 446, y + 4, size: 17, color: m.net > 500 ? accent : (m.net < -500 ? cyan : text), align: .right)
        centredBar(c, CGRect(x: 458, y: y - 2, width: 172, height: 12), fraction: m.net / full, positive: accent, negative: cyan)

        // What it would take to stop from here, the gradient and the resistances included.
        c.line(from: CGPoint(x: 18, y: 304), to: CGPoint(x: size.width - 18, y: 304), Canvas.color(rule), width: 2)
        let inertia = max(m.mass, 1) * Rame.rotatingMass
        let helping = (m.mass * TrainSpec.rollingResistance + m.air + m.curve - m.gradient) / inertia
        func stop(_ brake: Double) -> String {
            guard v > 0.05 else { return "—" }
            let deceleration = brake + helping
            guard deceleration > 0.05 else { return "∞" }
            let metres = v * v / (2 * deceleration)
            return number(metres, metres < 10 ? 1 : 0) + " m"
        }
        let tiles: [(String, String, UInt32)] = [
            ("PUISSANCE JANTE", number(m.power / 1000, signed: true) + " kW", m.power > 5_000 ? accent : (m.power < -5_000 ? cyan : text)),
            ("ADHÉRENCE µ", number(m.adhesion, 2), m.adhesion > 0.35 ? amber : text),
            ("ARRÊT EN F5", stop(TrainSpec.serviceBrake), text),
            ("ARRÊT EN FU", stop(TrainSpec.emergencyBrake), text)
        ]
        for (i, tile) in tiles.enumerated() {
            let x = 22 + CGFloat(i) * 156
            label(c, tile.0, x, 322, size: 11)
            value(c, tile.1, x, 348, size: 19, color: tile.2, align: .left, maxWidth: 148)
        }
    }

    private static func traction(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        let effort = s.traction.reduce(0) { $0 + $1.effort }
        let status: (String, UInt32) = effort > 1_500 ? ("TRACTION", accent) : (effort < -1_500 ? ("FREINAGE ÉLECTRIQUE", cyan) : (moving(s) ? ("MARCHE SUR L'ERRE", dim) : ("À L'ARRÊT", dim)))
        frame(c, title: "TRACTION", status: status.0, statusColor: status.1, tabs: tabs, selected: TechnicalPage.traction.rawValue)
        // Leading motor car on the right.
        let units = Array(s.traction.indices)
        carHeader(c, y: 66, columns: motorColumns, cars: units.map { s.traction[$0].car }, width: 120)

        func pair(_ unit: TrainSystems.TractionUnit, _ pick: (TrainSystems.Motor) -> Double, _ places: Int = 0) -> String {
            unit.motors.map { number(pick($0), places) }.joined(separator: " / ")
        }
        let rows: [(String, (TrainSystems.TractionUnit) -> (String, UInt32))] = [
            ("DISJONCTEUR", { $0.breakerClosed ? ("FERMÉ", green) : ("OUVERT", red) }),
            ("U FILTRE V", { (number($0.filterVoltage), text) }),
            ("EFFORT kN", { (number($0.effort / 1000, 1, signed: true), $0.effort > 500 ? accent : ($0.effort < -500 ? cyan : dim)) }),
            ("ONDULEUR", { ($0.modulation.legend, $0.modulation == .blocked ? dim : text) }),
            ("T° ONDULEUR °C", { (number($0.inverterTemperature), $0.inverterTemperature > 75 ? amber : text) }),
            ("I PHASE A", { (pair($0, \.current), text) }),
            ("FRÉQUENCE Hz", { (number($0.motors[0].frequency, 1), text) }),
            ("GLISSEMENT Hz", { (number($0.motors[0].slip, 2, signed: true), dim) }),
            ("VITESSE tr/min", { (number($0.motors[0].speed), text) }),
            ("T° STATOR °C", { unit in
                let hottest = unit.motors.map(\.windingTemperature).max() ?? 0
                return (pair(unit, \.windingTemperature), hottest > 140 ? red : (hottest > 115 ? amber : text))
            })
        ]
        var y: CGFloat = 96
        for (index, row) in rows.enumerated() {
            label(c, row.0, 22, y)
            for (column, unit) in zip(motorColumns, units) {
                let (string, color) = row.1(s.traction[unit])
                value(c, string, column, y, size: 16, color: color, maxWidth: 150)
            }
            y += 25
            if index == 2 {
                // Line current of each chain, on the same scale as the ammeter on the desk.
                label(c, "I LIGNE A", 22, y)
                for (column, unit) in zip(motorColumns, units) {
                    let current = s.traction[unit].current
                    value(c, number(current, signed: true), column - 30, y, size: 16, color: current > 5 ? accent : (current < -5 ? cyan : dim), maxWidth: 70)
                    centredBar(c, CGRect(x: column + 8, y: y - 5, width: 66, height: 10), fraction: current / 1_000, positive: accent, negative: cyan)
                }
                y += 25
            }
        }
    }

    private static func braking(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        let electric = s.electricBrakeForce, friction = s.frictionBrakeForce
        let cylinder = s.brakes.map(\.cylinder).max() ?? 0
        let status: (String, UInt32)
        if cylinder > 3.0 && electric < 1 && moving(s) {
            status = ("URGENCE", red)
        } else if electric > 1_000 {
            let burning = s.rheostatPower > 20_000
            status = (friction > 1_000 ? "ÉLECTRIQUE + PNEUMATIQUE" : (burning ? "ÉLECTRIQUE · RHÉOSTAT" : "ÉLECTRIQUE · RÉCUPÉRATION"), cyan)
        } else if friction > 1_000 {
            status = ("PNEUMATIQUE", amber)
        } else if cylinder > 0.5 {
            status = ("IMMOBILISATION", amber)
        } else {
            status = ("DESSERRÉ", green)
        }
        frame(c, title: "FREINAGE", status: status.0, statusColor: status.1, tabs: tabs, selected: TechnicalPage.braking.rawValue)
        let cars = Array(Rame.cars.indices)
        carHeader(c, y: 66, columns: carColumns, cars: cars, width: 78)

        var y: CGFloat = 98
        label(c, "CF bar", 22, y)
        for (column, car) in zip(carColumns, cars) {
            let p = s.brakes[car].cylinder
            value(c, number(p, 1), column, y, color: p > 0.25 ? amber : dim)
            bar(c, CGRect(x: column - 32, y: y + 12, width: 64, height: 6), fraction: p / 4, color: p > 3.0 ? red : amber)
        }
        y += 38
        let unit = { (car: Int) in s.traction.first { $0.car == car } }
        let rows: [(String, (Int) -> (String, UInt32))] = [
            ("PNEUMATIQUE kN", { car in
                let f = s.brakes[car].frictionForce / 1000
                return (number(f, 1), f > 0.5 ? amber : dim)
            }),
            ("ÉLECTRIQUE kN", { car in
                guard unit(car) != nil else { return ("—", faint) }
                let f = s.brakes[car].electricForce / 1000
                return (number(f, 1), f > 0.5 ? cyan : dim)
            }),
            ("MODE", { car in
                guard let u = unit(car) else { return ("—", faint) }
                return (u.brakeMode.legend, u.brakeMode == .rheostatic ? amber : (u.brakeMode == .none ? dim : cyan))
            }),
            ("RHÉOSTAT °C", { car in
                guard let u = unit(car) else { return ("—", faint) }
                return (number(u.rheostatTemperature), u.rheostatTemperature > 300 ? red : (u.rheostatTemperature > 180 ? amber : text))
            }),
            ("DISQUES °C", { car in
                let t = s.brakes[car].discTemperature
                return (t.map { number($0) }.joined(separator: " / "), (t.max() ?? 0) > 200 ? amber : text)
            }),
            ("GARNITURES mm", { car in
                let p = s.brakes[car].padThickness
                return (p.map { number($0) }.joined(separator: " / "), (p.min() ?? 0) < 6 ? amber : text)
            })
        ]
        for (name, cellValue) in rows {
            label(c, name, 22, y)
            for (column, car) in zip(carColumns, cars) {
                let (string, color) = cellValue(car)
                value(c, string, column, y, size: 15, color: color, maxWidth: 90)
            }
            y += 27
        }

        // How the braking effort is shared between the motors and the discs.
        c.line(from: CGPoint(x: 18, y: 300), to: CGPoint(x: size.width - 18, y: 300), Canvas.color(rule), width: 2)
        label(c, "EFFORT DE FREINAGE", 22, 318, size: 12)
        let total = electric + friction
        let strip = CGRect(x: 22, y: 332, width: 380, height: 14)
        c.fillRect(strip, Canvas.color(band), radius: 4)
        if total > 500 {
            let full = 260_000.0
            let e = CGFloat(min(electric / full, 1)) * strip.width
            let f = CGFloat(min(friction / full, 1 - electric / full)) * strip.width
            if e > 1 { c.fillRect(CGRect(x: strip.minX, y: strip.minY, width: e, height: strip.height), Canvas.color(cyan)) }
            if f > 1 { c.fillRect(CGRect(x: strip.minX + e, y: strip.minY, width: f, height: strip.height), Canvas.color(amber)) }
        }
        value(c, number(electric / 1000) + " kN", 22, 360, size: 14, color: cyan, align: .left)
        value(c, number(friction / 1000) + " kN", 402, 360, size: 14, color: amber, align: .right)
        label(c, "RÉCEPTIVITÉ LIGNE", size.width - 22, 318, size: 12, align: .right)
        value(c, number(s.supply.receptivity * 100) + " %", size.width - 22, 344, size: 24, color: s.supply.receptivity < 0.5 ? amber : green, align: .right)
    }

    private static func air(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        let p = s.air.mainReservoir
        frame(c, title: "AIR COMPRIMÉ", status: s.compressorRunning ? "COMPRESSION" : "PRESSION ÉTABLIE", statusColor: s.compressorRunning ? amber : green,
              tabs: tabs, selected: TechnicalPage.air.rawValue)

        // Main reservoir pipe with the thresholds of the compressor control.
        label(c, "CONDUITE PRINCIPALE", 22, 66, size: 12)
        value(c, number(p, 2), 22, 96, size: 34, color: p < Rame.compressorCutIn.lag ? amber : text, align: .left)
        label(c, "bar", 128, 102, size: 14)
        let gauge = CGRect(x: 190, y: 86, width: 436, height: 16)
        let scale = { (bar: Double) in gauge.minX + gauge.width * CGFloat((bar - 5) / 5) }
        c.fillRect(gauge, Canvas.color(band), radius: 4)
        c.fillRect(CGRect(x: gauge.minX, y: gauge.minY, width: max(4, scale(min(max(p, 5), 10)) - gauge.minX), height: gauge.height),
                   Canvas.color(p < Rame.compressorCutIn.lag ? amber : green), radius: 4)
        let marks: [(Double, String, TextAlign)] = [
            (Rame.compressorCutIn.lag, "2e COMPRESSEUR", .right), (Rame.compressorCutIn.lead, "ENCLENCHEMENT", .left), (Rame.compressorCutOut, "ARRÊT", .center)
        ]
        for (mark, name, align) in marks {
            let x = scale(mark)
            c.line(from: CGPoint(x: x, y: gauge.minY - 4), to: CGPoint(x: x, y: gauge.maxY + 4), Canvas.color(text), width: 1.5)
            label(c, name, x + (align == .right ? -4 : (align == .left ? 4 : 0)), gauge.minY - 12, size: 10, align: align)
            value(c, number(mark, 1), x, gauge.maxY + 13, size: 11, color: dim)
        }

        // The two compressors, one in each end car.
        for (i, compressor) in s.air.compressors.enumerated() {
            let x: CGFloat = i == 0 ? 334 : 22
            let box = CGRect(x: x, y: 136, width: 292, height: 96)
            c.fillRect(box, Canvas.color(band), radius: 8)
            c.strokeRect(box, Canvas.color(compressor.running ? green : rule), width: 1.5, radius: 8)
            label(c, "COMPRESSEUR \(Rame.cars[compressor.car].name)", x + 12, 152, size: 13, color: text)
            if compressor.lead { label(c, "PILOTE", x + 280, 152, size: 11, color: accent, align: .right) }
            value(c, compressor.running ? "MARCHE" : "ARRÊT", x + 12, 178, size: 19, color: compressor.running ? green : dim, align: .left)
            value(c, number(compressor.temperature) + " °C", x + 280, 178, size: 17, color: compressor.temperature > 95 ? amber : text, align: .right)
            label(c, "HEURES", x + 12, 204, size: 11)
            value(c, grouped(compressor.hours), x + 12, 220, size: 13, align: .left)
            label(c, "DÉMARRAGES", x + 280, 204, size: 11, align: .right)
            value(c, grouped(Double(compressor.starts)), x + 280, 220, size: 13, align: .right)
        }

        // Air springs and what the load-weighing reads from them.
        let cars = Array(Rame.cars.indices)
        carHeader(c, y: 258, columns: carColumns, cars: cars, width: 78)
        let rows: [(String, (Int) -> String)] = [
            ("SUSPENSION bar", { car in number(s.air.suspension[car * 2], 1) + " / " + number(s.air.suspension[car * 2 + 1], 1) }),
            ("PESAGE %", { car in number(s.weighedLoad(ofCar: car) * 100) }),
            ("CF bar", { car in number(s.brakes[car].cylinder, 1) })
        ]
        var y: CGFloat = 290
        for (name, cellValue) in rows {
            label(c, name, 22, y)
            for (column, car) in zip(carColumns, cars) { value(c, cellValue(car), column, y, size: 15, maxWidth: 90) }
            y += 27
        }
    }

    private static func supply(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        let u = s.supply.voltage
        // The line voltage, and with it the word that the low-voltage load is shed, while it is.
        let present = u > 500 ? "750 V PRÉSENT" : "ABSENCE HT"
        frame(c, title: "ALIMENTATION", status: s.shedding ? present + " · DÉLESTAGE" : present, statusColor: u > 500 ? (s.shedding ? amber : green) : red,
              tabs: tabs, selected: TechnicalPage.supply.rawValue)
        let w = size.width

        // Collection from the guide bars
        label(c, "CAPTAGE 750 V", 22, 66, size: 12)
        value(c, number(u), 22, 98, size: 36, color: u < 650 || u > 880 ? amber : text, align: .left)
        label(c, "V", 112, 104, size: 15)
        let power = s.supply.power / 1000
        let figures: [(String, String, UInt32)] = [
            ("I LIGNE", number(s.supply.current, signed: true) + " A", s.supply.current < -5 ? cyan : text),
            ("PUISSANCE", number(max(power, -9_999), signed: true) + " kW", power <= -0.5 ? cyan : text),
            ("RÉCEPTIVITÉ", number(s.supply.receptivity * 100) + " %", s.supply.receptivity < 0.5 ? amber : green),
            ("SOUS-STATION", number(s.supply.substationDistance) + " m", text)
        ]
        for (i, item) in figures.enumerated() {
            let x = 150 + CGFloat(i) * 124
            label(c, item.0, x, 78, size: 11)
            value(c, item.1, x, 102, size: 16, color: item.2, align: .left, maxWidth: 118)
        }
        // Line breakers of the three motor cars
        label(c, "DISJONCTEURS", 22, 138, size: 12)
        for (i, unit) in s.traction.enumerated() {
            let x = 170 + CGFloat(s.traction.count - 1 - i) * 150
            c.fillCircle(center: CGPoint(x: x, y: 138), radius: 6, Canvas.color(unit.breakerClosed ? green : red))
            label(c, "\(Rame.cars[unit.car].name)  \(unit.breakerClosed ? "FERMÉ" : "OUVERT")", x + 14, 138, size: 13, color: text)
        }
        c.line(from: CGPoint(x: 18, y: 158), to: CGPoint(x: w - 18, y: 158), Canvas.color(rule), width: 2)

        // Static converters and batteries, one of each in every end car
        for (i, converter) in s.converters.enumerated() {
            let x: CGFloat = i == 0 ? 334 : 22
            let battery = s.batteries[i]
            let name = Rame.cars[converter.car].name
            label(c, "CONVERTISSEUR STATIQUE \(name)", x, 176, size: 12, color: text)
            let lines: [(String, String)] = [
                ("ENTRÉE 750 V", number(converter.inputCurrent, 1) + " A"),
                ("SORTIE 400 V ~", number(converter.acLoad / 1000, 1) + " kW"),
                ("SORTIE 72 V =", number(converter.dcLoad / 1000, 1) + " kW"),
                ("TEMPÉRATURE", number(converter.temperature) + " °C")
            ]
            var y: CGFloat = 200
            for line in lines {
                label(c, line.0, x, y, size: 12)
                value(c, line.1, x + 292, y, size: 15, align: .right)
                y += 22
            }
            c.line(from: CGPoint(x: x, y: 292), to: CGPoint(x: x + 292, y: 292), Canvas.color(rule), width: 1)
            label(c, "BATTERIE \(name)", x, 308, size: 12, color: text)
            value(c, number(battery.voltage, 1) + " V", x, 334, size: 20, align: .left)
            value(c, number(battery.current, 1, signed: true) + " A", x + 150, 334, size: 15, color: battery.current >= 0 ? green : amber)
            value(c, number(battery.charge * 100) + " %", x + 292, 334, size: 20, color: battery.charge < 0.5 ? amber : green, align: .right)
            bar(c, CGRect(x: x, y: 354, width: 292, height: 8), fraction: battery.charge, color: battery.charge < 0.5 ? amber : green)
        }
    }

    private static func running(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        var lowest = Double.infinity
        for bogie in s.bogies { for tyre in bogie.loadTyres { lowest = min(lowest, tyre.pressure) } }
        let low = lowest < 8.0
        frame(c, title: "ROULEMENT", status: low ? "PRESSION BASSE" : "PNEUS RAS", statusColor: low ? red : green,
              tabs: tabs, selected: TechnicalPage.running.rawValue)

        // One line a bogie, front of the train first.
        let columns: [(String, CGFloat, TextAlign)] = [
            ("BOGIE", 22, .left), ("PNEUS PORTEURS bar", 186, .center), ("°C", 300, .center),
            ("PNEUS DE GUIDAGE bar", 418, .center), ("°C", 530, .center), ("MOYEU", 574, .center), ("PONT", 622, .center)
        ]
        for column in columns { label(c, column.0, column.1, 62, size: 10, align: column.2) }
        c.line(from: CGPoint(x: 18, y: 72), to: CGPoint(x: size.width - 18, y: 72), Canvas.color(rule), width: 1)
        var y: CGFloat = 88
        for (index, bogie) in s.bogies.enumerated() {
            if index % 2 == 0 && index > 0 {
                c.line(from: CGPoint(x: 18, y: y - 14), to: CGPoint(x: size.width - 18, y: y - 14), Canvas.color(rule, alpha: 0.5), width: 1)
            }
            label(c, "\(Rame.cars[bogie.car].name)·\(index % 2 + 1)", 22, y, size: 13, color: bogie.motored ? accent : text)
            let load = bogie.loadTyres.map { number($0.pressure, 1) }.joined(separator: " ")
            let loadLow = bogie.loadTyres.contains { $0.pressure < 8.0 }
            value(c, load, 186, y, size: 13, color: loadLow ? red : text, maxWidth: 190)
            let loadHeat = bogie.loadTyres.map(\.temperature).max() ?? 0
            value(c, number(loadHeat), 300, y, size: 13, color: loadHeat > 80 ? amber : dim)
            value(c, bogie.guideTyres.map { number($0.pressure, 1) }.joined(separator: " "), 418, y, size: 13, maxWidth: 190)
            value(c, number(bogie.guideTyres.map(\.temperature).max() ?? 0), 530, y, size: 13, color: dim)
            value(c, number(bogie.hubTemperature), 574, y, size: 13, color: bogie.hubTemperature > 80 ? amber : dim)
            value(c, bogie.motored ? number(bogie.gearTemperature) : "—", 622, y, size: 13, color: bogie.gearTemperature > 95 ? amber : dim)
            y += 28
        }
    }

    private static func comfort(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        let total = s.saloons.reduce(0) { $0 + $1.passengers }
        let places = Rame.cars.reduce(0) { $0 + $1.capacity }
        frame(c, title: "VOYAGEURS · CONFORT", status: number(total) + " VOYAGEURS · " + number(total / Double(places) * 100) + " %", statusColor: text,
              tabs: tabs, selected: TechnicalPage.comfort.rawValue)
        let cars = Array(Rame.cars.indices)
        carHeader(c, y: 68, columns: carColumns, cars: cars, width: 78)

        // Who is in each car, the places it has at four standing to the square metre, and the one over the
        // other: the load is the count, not a reading of the suspension.
        var y: CGFloat = 100
        label(c, "VOYAGEURS", 22, y)
        for (column, car) in zip(carColumns, cars) { value(c, number(s.saloons[car].passengers), column, y) }
        y += 25
        label(c, "PLACES", 22, y)
        for (column, car) in zip(carColumns, cars) { value(c, "\(Rame.cars[car].capacity)", column, y, size: 15, color: dim) }
        y += 26
        label(c, "CHARGE %", 22, y)
        for (column, car) in zip(carColumns, cars) {
            let load = s.load(ofCar: car)
            let color: UInt32 = load >= 1 ? red : (load >= 0.75 ? amber : green)
            value(c, number(load * 100), column, y, color: color)
            bar(c, CGRect(x: column - 34, y: y + 13, width: 68, height: 6), fraction: load, color: color)
        }
        y += 40
        let rows: [(String, (Int) -> (String, UInt32))] = [
            ("T° INTÉRIEURE °C", { car in
                let t = s.saloons[car].temperature
                return (number(t, 1), t > 28 ? amber : text)
            }),
            ("VENTILATION", { car in
                switch s.saloons[car].ventilation {
                case 2: ("GV", green)
                case 1: ("PV", text)
                default: ("ARRÊT", dim)
                }
            }),
            ("MASSE t", { car in (number(s.mass(ofCar: car) / 1000, 1), text) }),
            ("SUSPENSION bar", { car in (number((s.air.suspension[car * 2] + s.air.suspension[car * 2 + 1]) / 2, 1), dim) })
        ]
        for (name, cellValue) in rows {
            label(c, name, 22, y)
            for (column, car) in zip(carColumns, cars) {
                let (string, color) = cellValue(car)
                value(c, string, column, y, size: 16, color: color)
            }
            y += 26
        }

        c.line(from: CGPoint(x: 18, y: 304), to: CGPoint(x: size.width - 18, y: 304), Canvas.color(rule), width: 2)
        let summary: [(String, String, UInt32)] = [
            ("MASSE RAME", number(s.mass / 1000, 1) + " t", text),
            ("TUNNEL", number(s.ambient, 1) + " °C", text),
            ("CABINE", number(s.cabTemperature, 1) + " °C", text),
            ("CLIMATISATION", s.cabCooling ? "MARCHE" : "ARRÊT", s.cabCooling ? cyan : dim)
        ]
        for (i, item) in summary.enumerated() {
            let x = 22 + CGFloat(i) * 156
            label(c, item.0, x, 322, size: 12)
            value(c, item.1, x, 348, size: 19, color: item.2, align: .left)
        }
    }

    // MARK: Service display

    /// Whatever page is showing, a fault of the link to the control centre is told across the foot of it:
    /// red for one that stops the automatic driver, amber for one that does not.
    private static func alertBand(_ c: Canvas, _ link: PCCLink?) {
        guard let alert = link?.alert else { return }
        let w = size.width
        c.fillRect(CGRect(x: 0, y: 356, width: w, height: 20), Canvas.color(alert.alarm ? red : amber))
        c.text("RÉSEAU : " + alert.text, at: CGPoint(x: w / 2, y: 366.5), font: strong(12), color: Canvas.color(background), tracking: 0.8, maxWidth: w - 24)
    }

    static func drawService(_ c: Canvas, _ d: CabDisplayData, _ systems: TrainSystems?, _ route: RouteView?, _ link: PCCLink?) {
        if let boot = d.boot {
            starting(c, boot, name: "ÉCRAN DE SERVICE")
            return
        }
        defer { if d.servicePage != .network && d.servicePage != .diagnostics { alertBand(c, link) } }
        let tabs = ServicePage.allCases.map(\.tab)
        switch d.servicePage {
        case .service:
            service(c, d, tabs: tabs)
        case .messages:
            guard let link else {
                frame(c, title: d.servicePage.tab, status: "", statusColor: text, tabs: tabs, selected: d.servicePage.rawValue)
                waiting(c)
                return
            }
            messages(c, d, link, tabs: tabs)
        case .network, .diagnostics:
            guard let link else {
                frame(c, title: d.servicePage.tab, status: "", statusColor: text, tabs: tabs, selected: d.servicePage.rawValue)
                waiting(c)
                return
            }
            if d.servicePage == .network {
                network(c, d, link, rame: systems?.rame.label ?? "", tabs: tabs)
            } else {
                diagnostics(c, d, link, rame: systems?.rame.label ?? "", tabs: tabs)
            }
            alertBand(c, link)
        case .profile, .line:
            guard let route, !route.stops.isEmpty else {
                frame(c, title: d.servicePage.tab, status: "", statusColor: text, tabs: tabs, selected: d.servicePage.rawValue)
                waiting(c)
                return
            }
            if d.servicePage == .profile { profile(c, d, route, tabs: tabs) } else { lineMap(c, d, route, tabs: tabs) }
        case .energy, .summary, .journal:
            guard let s = systems else {
                frame(c, title: d.servicePage.tab, status: "", statusColor: text, tabs: tabs, selected: d.servicePage.rawValue)
                waiting(c)
                return
            }
            switch d.servicePage {
            case .energy: energy(c, d, s, tabs: tabs)
            case .summary: summary(c, d, s, tabs: tabs)
            default: journal(c, d, s, tabs: tabs)
            }
        }
    }

    private static func service(_ c: Canvas, _ d: CabDisplayData, tabs: [String]) {
        let w = size.width
        frame(c, title: "", status: "", statusColor: text, tabs: tabs, selected: ServicePage.service.rawValue, tall: true)
        // Header
        c.fillCircle(center: CGPoint(x: 38, y: 31), radius: 22, Canvas.color(d.lineColour))
        c.text(d.line, at: CGPoint(x: 38, y: 32), font: strong(26), color: Canvas.color(d.lineText), maxWidth: 34)
        c.text(d.destination, at: CGPoint(x: 74, y: 32), font: heading(26), color: Canvas.color(text), align: .left, maxWidth: 380)
        c.text(d.clock, at: CGPoint(x: w - 18, y: 32), font: digits(28), color: Canvas.color(text), align: .right)

        // Next stop
        c.text(d.terminus ? "TERMINUS" : "PROCHAIN ARRÊT", at: CGPoint(x: 22, y: 82), font: heading(15), color: Canvas.color(dim), align: .left, tracking: 2)
        c.text(d.nextStop, at: CGPoint(x: 22, y: 116), font: strong(38), color: Canvas.gray(1), align: .left, maxWidth: w - 200)
        c.text(d.distance, at: CGPoint(x: w - 20, y: 116), font: digits(36), color: Canvas.color(accent), align: .right)
        c.line(from: CGPoint(x: 18, y: 146), to: CGPoint(x: w - 18, y: 146), Canvas.color(rule), width: 2)

        // The timetable, the limit and the load
        let first: [(String, String, UInt32, CGFloat)] = [
            ("DÉPART", d.departure, text, 22), ("ÉCART", d.delay, d.delayIsLate ? red : green, 208),
            ("LIMITE km/h", d.limit, text, 352), ("VOYAGEURS", "\(d.passengers) · \(d.load) %", d.load >= 100 ? red : (d.load >= 75 ? amber : text), 482)
        ]
        for (name, figure, color, x) in first {
            c.text(name, at: CGPoint(x: x, y: 162), font: heading(13), color: Canvas.color(dim), align: .left, tracking: 1.5)
            c.text(figure, at: CGPoint(x: x, y: 190), font: digits(26), color: Canvas.color(color), align: .left, maxWidth: x == 482 ? 148 : 170)
        }
        c.line(from: CGPoint(x: 18, y: 212), to: CGPoint(x: w - 18, y: 212), Canvas.color(rule), width: 2)

        // What lies ahead: under CBTC the end of the movement authority, with what ends it and how far off;
        // on the signals, the next of them. Then the next lower limit, and the gradient the train is on.
        c.text(d.cabSignalling ? "AUTORISATION · CBTC" : "SIGNAL", at: CGPoint(x: 22, y: 228), font: heading(13), color: Canvas.color(dim), align: .left, tracking: 1.5)
        if d.cabSignalling {
            let tone: UInt32 = d.authorityShort ? amber : cyan
            c.fillRect(CGRect(x: 23, y: 245, width: 22, height: 22), Canvas.color(tone), radius: 5)
            c.text("▸", at: CGPoint(x: 34, y: 256), font: strong(15), color: Canvas.color(background))
            c.text(d.authorityCause, at: CGPoint(x: 54, y: 257), font: digits(d.authorityDistance.isEmpty ? 22 : 19), color: Canvas.color(text), align: .left, maxWidth: 128)
            c.text(d.authorityDistance, at: CGPoint(x: 262, y: 257), font: digits(22), color: Canvas.color(d.authorityShort ? amber : dim), align: .right)
        } else if let aspect = d.signalAspect {
            let lamp: UInt32 = aspect == .red ? red : (aspect == .yellow ? amber : green)
            c.fillCircle(center: CGPoint(x: 34, y: 256), radius: 11, Canvas.color(lamp))
            c.text(d.signalName, at: CGPoint(x: 54, y: 257), font: digits(22), color: Canvas.color(text), align: .left)
            c.text(d.signalDistance, at: CGPoint(x: 262, y: 257), font: digits(22), color: Canvas.color(aspect == .red ? red : dim), align: .right)
        } else {
            c.text("—", at: CGPoint(x: 22, y: 257), font: digits(22), color: Canvas.color(faint), align: .left)
        }
        c.text("PROCHAINE LIMITE", at: CGPoint(x: 290, y: 228), font: heading(13), color: Canvas.color(dim), align: .left, tracking: 1.5)
        if d.nextLimit.isEmpty {
            c.text("—", at: CGPoint(x: 290, y: 257), font: digits(22), color: Canvas.color(faint), align: .left)
        } else {
            c.text(d.nextLimit, at: CGPoint(x: 290, y: 257), font: digits(26), color: Canvas.color(amber), align: .left)
            c.text("à " + d.nextLimitDistance, at: CGPoint(x: 336, y: 258), font: digits(18), color: Canvas.color(dim), align: .left)
        }
        c.text(d.gradient > 0 ? "RAMPE" : (d.gradient < 0 ? "PENTE" : "PALIER"), at: CGPoint(x: 500, y: 228), font: heading(13), color: Canvas.color(dim), align: .left, tracking: 1.5)
        let gradientColor: UInt32 = d.gradient > 0 ? amber : (d.gradient < 0 ? cyan : text)
        c.text((d.gradient > 0 ? "▲ " : (d.gradient < 0 ? "▼ " : "")) + "\(abs(d.gradient)) ‰", at: CGPoint(x: 500, y: 257), font: digits(24),
               color: Canvas.color(gradientColor), align: .left)
        c.line(from: CGPoint(x: 18, y: 280), to: CGPoint(x: w - 18, y: 280), Canvas.color(rule), width: 2)

        // Footer: controller position, mode, message
        c.fillRect(CGRect(x: 20, y: 294, width: 112, height: 66), Canvas.color(band), radius: 10)
        let notchColor: UInt32 = d.notch.hasPrefix("T") ? green : (d.notch == "0" ? text : (d.notch == "FU" ? red : 0xF2C200))
        c.text(d.notch, at: CGPoint(x: 76, y: 328), font: digits(42), color: Canvas.color(notchColor))
        // The mode is lit while the automatic driver has the train, as on the instrument display: on PA the
        // selector says nothing of that until DÉPART, nor once the driver has taken the train back.
        let modeColor: UInt32 = !d.automatic ? band : (d.mode == "CA" ? 0x0E5A4C : 0x123A7A)
        c.fillRect(CGRect(x: 146, y: 294, width: 86, height: 66), Canvas.color(modeColor), radius: 10)
        c.text(d.mode, at: CGPoint(x: 189, y: 328), font: strong(34), color: Canvas.color(text))
        c.text(d.message, at: CGPoint(x: 250, y: 328), font: heading(24), color: Canvas.color(accent), align: .left, maxWidth: w - 270)
    }

    // MARK: The line ahead

    /// The 1 250 m ahead of the train and the 150 m behind it, to one scale: the speed limits as a ceiling
    /// with the train's own speed against it, the levels with their gradients, the curves, and the track with
    /// its platforms, signals and the trains ahead.
    private static func profile(_ c: Canvas, _ d: CabDisplayData, _ r: RouteView, tabs: [String]) {
        let status: (String, UInt32) = d.gradient > 0 ? ("RAMPE \(d.gradient) ‰", amber) : (d.gradient < 0 ? ("PENTE \(-d.gradient) ‰", cyan) : ("PALIER", green))
        frame(c, title: "PROFIL", status: status.0, statusColor: status.1, tabs: tabs, selected: ServicePage.profile.rawValue)
        let left: CGFloat = 52, right = size.width - 14
        let span = RouteView.behind + RouteView.ahead
        func x(_ distance: Double) -> CGFloat { left + (right - left) * CGFloat((distance + RouteView.behind) / span) }
        func distance(_ i: Int) -> Double { -RouteView.behind + Double(i) * RouteView.step }
        let count = min(r.levels.count, r.curvature.count, r.limits.count)
        guard count > 2 else { return waiting(c) }
        /// Stretches of consecutive samples that share a value: first and last sample of each.
        func runs<T: Equatable>(_ upTo: Int, _ kind: (Int) -> T) -> [(from: Int, to: Int, kind: T)] {
            var out: [(from: Int, to: Int, kind: T)] = []
            for i in 0..<upTo {
                let k = kind(i)
                if let last = out.last, last.kind == k { out[out.count - 1].to = i } else { out.append((i, i, k)) }
            }
            return out
        }
        // Where the nose is, down the whole page.
        c.line(from: CGPoint(x: x(0), y: 52), to: CGPoint(x: x(0), y: 368), Canvas.color(faint), width: 1)

        // 1. Limits: a ceiling, with what is under it filled in.
        let limitTop: CGFloat = 70, limitBottom: CGFloat = 114
        func limitY(_ kmh: Double) -> CGFloat { limitBottom - (limitBottom - limitTop) * CGFloat(min(max(kmh, 0), 80) / 80) }
        label(c, "km/h", left - 8, 57, size: 9, align: .right)
        for mark in [0.0, 40, 80] { value(c, number(mark), left - 8, limitY(mark), size: 9, color: dim, align: .right) }
        let limits = runs(count) { r.limits[$0] }
        var ceiling: [CGPoint] = []
        for run in limits {
            let y = limitY(Double(run.kind))
            ceiling.append(CGPoint(x: x(distance(run.from)), y: y))
            ceiling.append(CGPoint(x: run.to == count - 1 ? right : x(distance(run.to + 1)), y: y))
        }
        c.fillPolygon([CGPoint(x: left, y: limitBottom)] + ceiling + [CGPoint(x: right, y: limitBottom)], Canvas.color(band))
        c.polyline(ceiling, Canvas.color(text), width: 1.5)
        for (i, run) in limits.enumerated() {
            let restricted = Double(run.kind) < r.lineSpeed - 0.5
            let from = ceiling[i * 2], to = ceiling[i * 2 + 1]
            if restricted { c.line(from: from, to: to, Canvas.color(amber), width: 2.5) }
            if to.x - from.x > 20 { value(c, number(Double(run.kind)), from.x + 4, from.y - 8, size: 11, color: restricted ? amber : text, align: .left) }
        }
        // The train's speed against it.
        let over = r.speed > r.limit + 1
        c.fillCircle(center: CGPoint(x: x(0), y: limitY(r.speed)), radius: 4.5, Canvas.color(over ? red : green))
        value(c, number(r.speed), x(0) - 8, limitY(r.speed), size: 12, color: over ? red : green, align: .right)

        // 2. Levels: the rail against the level the train is on, each stretch of gradient with its figure.
        let top: CGFloat = 128, bottom: CGFloat = 226
        let lowest = Double(r.levels[0..<count].min() ?? 0), highest = Double(r.levels[0..<count].max() ?? 0)
        let range = max(highest - lowest, 6)
        let middle = (highest + lowest) / 2
        func levelY(_ level: Double) -> CGFloat { (top + bottom) / 2 + 4 - (bottom - top - 26) * CGFloat((level - middle) / range) }
        let surface = (0..<count).map { CGPoint(x: x(distance($0)), y: levelY(Double(r.levels[$0]))) }
        c.fillPolygon([CGPoint(x: left, y: bottom)] + surface + [CGPoint(x: right, y: bottom)], Canvas.color(cell))
        c.line(from: CGPoint(x: left, y: levelY(0)), to: CGPoint(x: right, y: levelY(0)), Canvas.color(rule), width: 1)
        value(c, "0 m", left - 8, levelY(0), size: 9, color: dim, align: .right)
        for mark in [highest, lowest] where abs(levelY(mark) - levelY(0)) >= 11 {
            value(c, number(mark, signed: true), left - 8, levelY(mark), size: 9, color: dim, align: .right)
        }
        func slope(_ i: Int) -> Int {
            let gradient = Double(r.levels[i + 1] - r.levels[i]) / RouteView.step * 1000
            return gradient > 4 ? 1 : (gradient < -4 ? -1 : 0)
        }
        for run in runs(count - 1, slope) {
            let color: UInt32 = run.kind > 0 ? amber : (run.kind < 0 ? cyan : text)
            c.polyline(Array(surface[run.from...(run.to + 1)]), Canvas.color(color), width: 2)
            guard run.kind != 0, run.to - run.from >= 5 else { continue }
            let gradient = Double(r.levels[run.to + 1] - r.levels[run.from]) / (Double(run.to + 1 - run.from) * RouteView.step) * 1000
            let mid = (run.from + run.to + 1) / 2
            // The figure sits in the clear corner over the line: before the middle of a climb, after that of a fall.
            value(c, (run.kind > 0 ? "▲ " : "▼ ") + number(abs(gradient)) + " ‰", x(distance(mid)) + (run.kind > 0 ? -5 : 5), max(surface[mid].y - 10, top + 2),
                  size: 11, color: color, align: run.kind > 0 ? .right : .left)
        }

        // 3. Curves: the track as on a plan, bending up the page for a curve to the left and down it for one
        // to the right, by how sharply it turns; each curve with its radius.
        let centre: CGFloat = 256
        label(c, "TRACÉ", 14, centre, size: 9)
        c.line(from: CGPoint(x: left, y: centre), to: CGPoint(x: right, y: centre), Canvas.color(rule), width: 1)
        func bend(_ k: Float) -> CGFloat { centre + CGFloat(min(max(Double(k) * 1_700, -17), 17)) }
        let plan = (0..<count).map { CGPoint(x: x(distance($0)), y: bend(r.curvature[$0])) }
        for run in runs(count - 1, { max(abs(r.curvature[$0]), abs(r.curvature[$0 + 1])) > 1 / 222 }) {
            c.polyline(Array(plan[run.from...(run.to + 1)]), Canvas.color(run.kind ? amber : text), width: 2.5)
        }
        for run in runs(count, { abs(r.curvature[$0]) > 1 / 600 ? (r.curvature[$0] > 0 ? 1 : -1) : 0 }) where run.kind != 0 {
            guard let sharpest = (run.from...run.to).max(by: { abs(r.curvature[$0]) < abs(r.curvature[$1]) }) else { continue }
            let k = r.curvature[sharpest]
            let at = min(max(x(distance((run.from + run.to) / 2)), left + 26), right - 26)
            // Always over the line: above the hump of a curve to the left, in the hollow left by one to the right.
            value(c, "R \(number(1 / Double(abs(k)))) \(k > 0 ? "D" : "G")", at, k > 0 ? centre - 10 : bend(k) - 10, size: 10, color: abs(k) > 1 / 222 ? amber : dim)
        }

        // 4. The track: this train, the platforms with their stopping points, the signals, the trains ahead.
        let rail: CGFloat = 322
        label(c, "VOIE", 14, rail, size: 9)
        c.line(from: CGPoint(x: left, y: rail), to: CGPoint(x: right, y: rail), Canvas.color(dim), width: 1.5)
        for mark in stride(from: 0, through: Int(RouteView.ahead), by: 100) {
            let px = x(Double(mark))
            c.line(from: CGPoint(x: px, y: rail), to: CGPoint(x: px, y: rail + (mark % 500 == 0 ? 7 : 4)), Canvas.color(dim), width: 1)
            if mark % 250 == 0 && mark > 0 { value(c, mark == 1_000 ? "1 km" : "\(mark) m", px, rail + 15, size: 9, color: dim) }
        }
        var names: [(x: CGFloat, name: String)] = []
        for platform in r.platforms {
            let from = max(x(platform.from), left), to = min(x(platform.to), right)
            guard to > from else { continue }
            c.fillRect(CGRect(x: from, y: rail - 9, width: to - from, height: 7), Canvas.color(text), radius: 2)
            if platform.stop > -RouteView.behind && platform.stop < RouteView.ahead {
                c.line(from: CGPoint(x: x(platform.stop), y: rail - 13), to: CGPoint(x: x(platform.stop), y: rail + 2), Canvas.color(0xF2C200), width: 2)
            }
            names.append((min(max((from + to) / 2, left + 44), right - 44), platform.name.uppercased()))
        }
        // Names take the room there is between them, so that two close stations never run into each other.
        for (i, entry) in names.enumerated() {
            var room = 2 * min(entry.x - left + 8, right - entry.x + 8)
            if i > 0 { room = min(room, entry.x - names[i - 1].x - 10) }
            if i + 1 < names.count { room = min(room, names[i + 1].x - entry.x - 10) }
            c.text(entry.name, at: CGPoint(x: entry.x, y: rail + 31), font: heading(11), color: Canvas.color(text), tracking: 0.8, maxWidth: min(max(room, 40), 170))
        }
        for train in r.trains {
            let from = max(x(train.lowerBound), left), to = min(x(train.upperBound), right)
            if to > from { c.fillRect(CGRect(x: from, y: rail - 3, width: to - from, height: 6), Canvas.color(red), radius: 2) }
        }
        c.fillRect(CGRect(x: x(-TrainSpec.length), y: rail - 4, width: x(0) - x(-TrainSpec.length), height: 8), Canvas.color(accent), radius: 3)
        for signal in r.signals {
            let px = x(signal.distance)
            c.line(from: CGPoint(x: px, y: rail - 1), to: CGPoint(x: px, y: rail - 22), Canvas.color(signal.cancelled ? faint : dim), width: 1)
            if signal.cancelled {
                // Cancelled for a train that runs on its movement authority: a cross, as at the trackside.
                c.line(from: CGPoint(x: px - 3.5, y: rail - 28.5), to: CGPoint(x: px + 3.5, y: rail - 21.5), Canvas.color(dim), width: 1.5)
                c.line(from: CGPoint(x: px - 3.5, y: rail - 21.5), to: CGPoint(x: px + 3.5, y: rail - 28.5), Canvas.color(dim), width: 1.5)
            } else {
                let lamp: UInt32 = signal.aspect == .red ? red : (signal.aspect == .yellow ? amber : green)
                c.fillCircle(center: CGPoint(x: px, y: rail - 25), radius: 4.5, Canvas.color(lamp))
            }
            value(c, signal.name, px, rail - 37, size: 8, color: signal.distance > 0 && !signal.cancelled ? dim : faint)
        }
        // The end of the movement authority, where it falls within the page: as far as the train may run.
        if let authority = r.authority, x(authority) < right - 2 {
            let px = max(x(authority), left)
            c.line(from: CGPoint(x: px, y: rail + 7), to: CGPoint(x: px, y: rail - 16), Canvas.color(cyan), width: 2.5)
            c.fillRect(CGRect(x: px - 16, y: rail + 8, width: 32, height: 11), Canvas.color(cyan), radius: 3)
            c.text("FIN", at: CGPoint(x: px, y: rail + 13.5), font: strong(8), color: Canvas.color(background), tracking: 1)
        }
    }

    // MARK: The whole line

    /// The line from end to end with every train on it, and the times of the stations to come.
    private static func lineMap(_ c: Canvas, _ d: CabDisplayData, _ r: RouteView, tabs: [String]) {
        frame(c, title: "LIGNE \(d.line)", status: "DIRECTION " + d.destination, statusColor: text, tabs: tabs, selected: ServicePage.line.rawValue)
        let w = size.width
        guard let first = r.stops.first?.position, let last = r.stops.last?.position, last > first else { return waiting(c) }
        let x0: CGFloat = 30, x1 = w - 30, y: CGFloat = 74
        func x(_ u: Double) -> CGFloat { x0 + (x1 - x0) * CGFloat(min(max((u - first) / (last - first), 0), 1)) }
        // The trains on the other track, coming the other way, under the line; those on this one over it.
        for u in r.otherTrack where u >= first && u <= last {
            c.fillRect(CGRect(x: x(u) - 4, y: y + 9, width: 8, height: 5), Canvas.color(faint), radius: 1.5)
        }
        c.line(from: CGPoint(x: x0, y: y), to: CGPoint(x: x1, y: y), Canvas.color(d.lineColour), width: 5, cap: .round)
        for (i, stop) in r.stops.enumerated() {
            let passed = i < r.index
            let here = i == r.index
            c.fillCircle(center: CGPoint(x: x(stop.position), y: y), radius: here ? 5.5 : 4, Canvas.color(passed ? faint : background))
            c.strokeCircle(center: CGPoint(x: x(stop.position), y: y), radius: here ? 5.5 : 4, Canvas.color(here ? accent : (passed ? faint : text)), width: here ? 2.5 : 1.5)
        }
        for u in r.ownTrack where u >= first && u <= last {
            c.fillRect(CGRect(x: x(u) - 4, y: y - 14, width: 8, height: 5), Canvas.color(text), radius: 1.5)
        }
        c.text("▼", at: CGPoint(x: x(r.position), y: y - 13), font: strong(13), color: Canvas.color(accent))
        label(c, r.stops[0].name.uppercased(), x0 - 8, y + 25, size: 10, maxWidth: 230)
        label(c, r.stops[r.stops.count - 1].name.uppercased(), x1 + 8, y + 25, size: 10, align: .right, maxWidth: 230)
        value(c, number((last - first) / 1000, 1) + " km · \(r.stops.count) stations", w / 2, y + 25, size: 10, color: dim)

        // The stations to come, from the one before this one.
        let columns: [(String, CGFloat, TextAlign)] = [("STATION", 22, .left), ("DISTANCE", 356, .right), ("ARRIVÉE", 446, .right), ("DÉPART", 536, .right), ("ÉCART", w - 22, .right)]
        for (name, cx, align) in columns { label(c, name, cx, 124, size: 10, align: align) }
        c.line(from: CGPoint(x: 18, y: 135), to: CGPoint(x: w - 18, y: 135), Canvas.color(rule), width: 1)
        let rows = 9
        let from = min(max(r.index - 1, 0), max(r.stops.count - rows, 0))
        var rowY: CGFloat = 152
        for i in from..<min(from + rows, r.stops.count) {
            let stop = r.stops[i]
            let here = i == r.index, passed = i < r.index
            if here { c.fillRect(CGRect(x: 14, y: rowY - 12, width: w - 28, height: 24), Canvas.color(band), radius: 5) }
            let color: UInt32 = here ? text : (passed ? faint : dim)
            c.text(stop.name, at: CGPoint(x: 22, y: rowY), font: here ? strong(15) : heading(14), color: Canvas.color(here ? 0xFFFFFF : color), align: .left, maxWidth: 250)
            let ahead = stop.position - r.position
            let gap = passed ? "—" : (here && r.serving ? "À QUAI" : RouteView.distanceLabel(ahead))
            value(c, gap, 356, rowY, size: 14, color: color, align: .right)
            value(c, i == 0 ? "—" : clock(Session.startClock + stop.arrival), 446, rowY, size: 14, color: color, align: .right)
            value(c, i == r.stops.count - 1 ? "—" : clock(Session.startClock + stop.departure), 536, rowY, size: 14, color: color, align: .right)
            if let delay = stop.delay {
                value(c, deviation(delay), w - 22, rowY, size: 14, color: delay > 15 ? red : (passed ? faint : green), align: .right)
            } else if here {
                value(c, d.delay, w - 22, rowY, size: 14, color: d.delayIsLate ? red : green, align: .right)
            }
            rowY += 24.5
        }
    }

    private static func energy(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        let w = size.width
        frame(c, title: "ÉNERGIE", status: number(s.consumption, 2) + " kWh/km", statusColor: text, tabs: tabs, selected: ServicePage.energy.rawValue)
        let kWh = { (joules: Double) in number(joules / 3.6e6, 1) }
        let tiles: [(String, String, UInt32)] = [
            ("PRÉLEVÉE", kWh(s.energy.drawn), accent), ("RESTITUÉE", kWh(s.energy.returned), cyan),
            ("RHÉOSTATS", kWh(s.energy.rheostat), amber), ("AUXILIAIRES", kWh(s.energy.auxiliaries), text)
        ]
        for (i, tile) in tiles.enumerated() {
            let x = 18 + CGFloat(i) * 155
            c.fillRect(CGRect(x: x, y: 56, width: 147, height: 62), Canvas.color(band), radius: 8)
            label(c, tile.0, x + 10, 72, size: 11)
            value(c, tile.1, x + 10, 98, size: 24, color: tile.2, align: .left)
            label(c, "kWh", x + 137, 100, size: 11, align: .right)
        }

        // Two minutes of power at the shoes: drawn above the axis, returned below, with what the rheostats
        // burnt marked under it. The speed runs across the top.
        let plot = CGRect(x: 54, y: 132, width: w - 74, height: 150)
        c.fillRect(plot, Canvas.color(band), radius: 4)
        let top = 2_400.0, bottom = -1_800.0
        let yFor = { (kW: Double) in plot.minY + plot.height * CGFloat((top - min(max(kW, bottom), top)) / (top - bottom)) }
        for mark in [2_000.0, 1_000, 0, -1_000] {
            let y = yFor(mark)
            c.line(from: CGPoint(x: plot.minX, y: y), to: CGPoint(x: plot.maxX, y: y), Canvas.color(mark == 0 ? dim : rule), width: mark == 0 ? 1.5 : 1)
            value(c, number(mark / 1000, signed: mark != 0), plot.minX - 8, y, size: 10, color: dim, align: .right)
        }
        label(c, "MW", 18, plot.minY - 2, size: 10)
        let samples = s.history
        if !samples.isEmpty {
            let slot = plot.width / CGFloat(TrainSystems.historyLength)
            let start = TrainSystems.historyLength - samples.count
            var previous: CGPoint?
            for (i, sample) in samples.enumerated() {
                let x = plot.minX + CGFloat(start + i) * slot
                let zero = yFor(0)
                if sample.power > 5 {
                    c.fillRect(CGRect(x: x, y: yFor(sample.power), width: slot, height: zero - yFor(sample.power)), Canvas.color(accent))
                } else if sample.power < -5 {
                    c.fillRect(CGRect(x: x, y: zero, width: slot, height: yFor(sample.power) - zero), Canvas.color(cyan))
                }
                if sample.rheostat > 5 {
                    let from = yFor(min(sample.power, 0))
                    c.fillRect(CGRect(x: x, y: from, width: slot, height: yFor(min(sample.power, 0) - sample.rheostat) - from), Canvas.color(amber))
                }
                // Speed, 0…80 km/h over the height of the plot
                let point = CGPoint(x: x + slot / 2, y: plot.maxY - plot.height * CGFloat(min(sample.speed, 80) / 80))
                if let previous { c.line(from: previous, to: point, Canvas.color(text), width: 1.5, cap: .round) }
                previous = point
            }
        }
        label(c, "−2 min", plot.minX, plot.maxY + 11, size: 10)
        label(c, "km/h", plot.maxX, plot.minY + 10, size: 10, color: text, align: .right)

        let stats = s.statistics
        let km = stats.distance / 1000
        let elapsed = stats.moving + stats.standing
        let figures: [(String, String)] = [
            ("DISTANCE", number(km, 2) + " km"),
            ("V. COMMERCIALE", number(elapsed > 1 ? km / (elapsed / 3600) : 0, 1) + " km/h"),
            ("V. MAX", number(stats.maxSpeed * 3.6) + " km/h"),
            ("RÉCUPÉRATION", number(s.regenerationRate * 100) + " %")
        ]
        for (i, item) in figures.enumerated() {
            let x = 18 + CGFloat(i) * 155
            label(c, item.0, x, 318, size: 11)
            value(c, item.1, x, 344, size: 17, align: .left, maxWidth: 148)
        }
    }

    /// The service in figures: how far and how fast, where the time went, where the energy went at the rail,
    /// and the most that was asked of the train.
    private static func summary(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        let stats = s.statistics, e = s.energy
        let km = stats.distance / 1000
        let elapsed = stats.moving + stats.standing
        func duration(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
        frame(c, title: "BILAN", status: number(km, 2) + " km · " + duration(elapsed), statusColor: text, tabs: tabs, selected: ServicePage.summary.rawValue)
        let w = size.width

        // Where the time went.
        label(c, "TEMPS", 22, 64, size: 11)
        let phases: [(String, Double, UInt32)] = [("TRACTION", stats.powering, accent), ("ERRE", stats.coasting, green), ("FREINAGE", stats.braking, cyan), ("ARRÊT", stats.standing, faint)]
        let strip = CGRect(x: 22, y: 76, width: w - 44, height: 12)
        c.fillRect(strip, Canvas.color(band), radius: 4)
        var px = strip.minX
        for (_, seconds, color) in phases where elapsed > 1 {
            let width = strip.width * CGFloat(seconds / elapsed)
            if width > 0.5 { c.fillRect(CGRect(x: px, y: strip.minY, width: width, height: strip.height), Canvas.color(color)) }
            px += width
        }
        for (i, phase) in phases.enumerated() {
            let x = 22 + CGFloat(i) * 152
            c.fillRect(CGRect(x: x, y: 100, width: 8, height: 8), Canvas.color(phase.2), radius: 2)
            label(c, phase.0, x + 14, 104, size: 10)
            value(c, duration(phase.1), x + 140, 104, size: 13, align: .right)
        }
        c.line(from: CGPoint(x: 18, y: 120), to: CGPoint(x: w - 18, y: 120), Canvas.color(rule), width: 1)

        // The run, and the most asked of the train.
        let figures: [(String, String)] = [
            ("V. COMMERCIALE", number(elapsed > 1 ? km / (elapsed / 3600) : 0, 1) + " km/h"),
            ("V. MAXIMALE", number(stats.maxSpeed * 3.6, 1) + " km/h"),
            ("FREINAGES", "\(stats.serviceBrakings) + \(stats.emergencyBrakings) FU"),
            ("CYCLES PORTES", "\(stats.doorCycles)"),
            ("PUISSANCE MAX.", number(stats.peakPower / 1000) + " kW"),
            ("COURANT MAX.", number(stats.peakCurrent) + " A"),
            ("TENSION LIGNE", number(stats.minVoltage) + "–" + number(stats.maxVoltage) + " V"),
            ("COMPRESSEURS", "\(stats.compressorStarts) dém."),
            ("T° BOBINAGES", number(stats.maxWinding) + " °C"),
            ("T° RHÉOSTATS", number(stats.maxRheostat) + " °C"),
            ("T° DISQUES", number(stats.maxDisc) + " °C"),
            ("COMPTEUR RAME \(s.rame.label)", grouped(s.odometer) + " km")
        ]
        for (i, item) in figures.enumerated() {
            let x = 22 + CGFloat(i % 4) * 152, y = 136 + CGFloat(i / 4) * 40
            label(c, item.0, x, y, size: 10)
            value(c, item.1, x, y + 18, size: 14, align: .left, maxWidth: 146)
        }
        c.line(from: CGPoint(x: 18, y: 258), to: CGPoint(x: w - 18, y: 258), Canvas.color(rule), width: 1)

        // Where the motors' work went, at the rail.
        label(c, "TRAVAIL À LA JANTE kWh", 22, 272, size: 11)
        let kWh = { (joules: Double) in joules / 3.6e6 }
        let kinetic = 0.5 * s.motion.mass * Rame.rotatingMass * s.motion.speed * s.motion.speed
        let shares: [(String, Double, UInt32)] = [
            ("MOTEURS", kWh(e.traction), accent), ("FREIN ÉLEC.", kWh(e.electricBraking), cyan), ("FREIN MÉCA.", kWh(e.friction), amber),
            ("RÉSISTANCES", kWh(e.resistance), dim), ("DÉNIVELÉ", kWh(e.potential), e.potential < 0 ? green : amber), ("VITESSE", kWh(kinetic), text)
        ]
        let scale = max(kWh(e.traction), 1)
        for (i, share) in shares.enumerated() {
            let x = 22 + CGFloat(i % 3) * 204, y = 292 + CGFloat(i / 3) * 38
            label(c, share.0, x, y, size: 10)
            value(c, number(share.1, 1, signed: i == 4), x + 190, y, size: 14, color: share.2, align: .right)
            centredBar(c, CGRect(x: x, y: y + 12, width: 190, height: 7), fraction: i == 0 ? share.1 / scale : -share.1 / scale, positive: share.2, negative: share.2)
        }
    }

    private static func journal(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        // The odometer is the set's own: every service is worked by another set, with another reading.
        frame(c, title: "JOURNAL", status: "RAME \(s.rame.label) · COMPTEUR " + grouped(s.odometer) + " km", statusColor: dim,
              tabs: tabs, selected: ServicePage.journal.rawValue)
        // Newest first.
        var y: CGFloat = 68
        for event in s.journal.reversed().prefix(11) {
            value(c, clock(event.clock), 22, y, size: 14, color: dim, align: .left)
            let color: UInt32
            switch event.kind {
            case .emergencyBrake, .lowLineVoltage: color = red
            case let .link(event) where event.isAlarm: color = red
            case let .link(event) where event.isCaution: color = amber
            case .rheostaticBraking, .loadShedding(on: true): color = amber
            case .arrival, .departure, .link(.registered), .link(.restored), .link(.authorityRenewed): color = text
            default: color = dim
            }
            c.text(event.kind.legend, at: CGPoint(x: 112, y: y), font: heading(14), color: Canvas.color(color), align: .left, tracking: 0.6, maxWidth: size.width - 134)
            y += 27.5
        }
    }

    // MARK: The link to the control centre

    /// What the rame is saying to its control centre, and how: the two radios with the access points they
    /// are on, the voice radio, the addresses at each end, how long an answer takes and how much is lost,
    /// every flow of messages with what the last one said, and the last things worth a line. In PCC mode
    /// the flows give way to the connection to the real control centre, as it stands, and its alarms.
    private static func network(_ c: Canvas, _ d: CabDisplayData, _ l: PCCLink, rame: String, tabs: [String]) {
        // Until the train is on the network, and for a few seconds after, the page is the list of the steps
        // that take it there; unless it is a real control centre that keeps it waiting, which is then what
        // there is to show.
        let keptWaiting = l.centre != nil && l.state == .signingIn && l.waited > 2
        if !keptWaiting, l.state == .searching || l.state == .signingIn || (l.state != .lost && (l.sinceSignIn ?? PCCLink.startupShown) < PCCLink.startupShown) {
            startup(c, l, rame: rame, tabs: tabs)
            return
        }
        var status: (String, UInt32)
        switch l.state {
        case .searching: status = ("RECHERCHE D'UNE CELLULE", amber)
        case .signingIn: status = (l.step?.legend ?? "CONNEXION EN COURS", amber)
        case .established: status = ("LIAISON PCC ÉTABLIE", green)
        case .degraded: status = ("LIAISON DÉGRADÉE", amber)
        case .lost: status = ("LIAISON PERDUE", red)
        }
        // A real control centre that does not answer, or that the train is not on the line of, comes first.
        if let centre = l.centre, l.state != .lost {
            if !centre.connected {
                status = ("PCC INJOIGNABLE", red)
            } else if !centre.onLine {
                status = ("PCC CONNECTÉ · HORS LIGNE", amber)
            }
        }
        frame(c, title: "RÉSEAU · CBTC 5,9 GHz", status: status.0, statusColor: status.1, tabs: tabs, selected: ServicePage.network.rawValue)
        let w = size.width

        // The two radios and the voice radio: a lamp, what each is on, and how well it hears it.
        func card(_ x: CGFloat, _ title: String, lamp: UInt32) {
            c.fillRect(CGRect(x: x, y: 54, width: 198, height: 78), Canvas.color(band), radius: 8)
            c.fillCircle(center: CGPoint(x: x + 14, y: 69), radius: 5, Canvas.color(lamp))
            label(c, title, x + 26, 69, size: 11, color: text)
        }
        func radio(_ x: CGFloat, _ title: String, _ r: PCCLink.Radio) {
            let heard: UInt32 = !r.attached ? red : (r.level >= PCCLink.plannedLevel ? green : amber)
            card(x, title, lamp: l.isUp ? heard : (r.attached ? amber : red))
            // Five bars, as many lit as the level deserves.
            for bar in 0..<5 {
                let height = CGFloat(5 + bar * 3)
                c.fillRect(CGRect(x: x + 156 + CGFloat(bar) * 7, y: 77 - height, width: 5, height: height),
                           Canvas.color(bar < r.bars ? heard : faint), radius: 1)
            }
            value(c, r.attached ? String(format: "BORNE %03d", r.accessPoint) : "AUCUNE BORNE", x + 12, 95, size: 16, color: r.attached ? text : dim, align: .left)
            value(c, r.attached ? number(r.level) + " dBm" : "—", x + 188, 95, size: 13, color: heard, align: .right)
            label(c, String(format: "CELLULE %02d · %@ MHz", l.cell + 1, PCCLink.megahertz(l.channel)), x + 12, 117, size: 10)
        }
        radio(18, "RADIO AVANT", l.front)
        radio(225, "RADIO ARRIÈRE", l.rear)
        let voice: (String, UInt32) = l.voice == .standby ? ("EN VEILLE", green) : (l.voice == .ringing ? ("APPEL DU PCC", amber) : ("EN COMMUNICATION", cyan))
        card(432, "PHONIE TETRA", lamp: voice.1)
        c.text(voice.0, at: CGPoint(x: 444, y: 95), font: strong(15), color: Canvas.color(l.voice == .standby ? text : voice.1), align: .left, maxWidth: 176)
        label(c, "GROUPE " + l.voiceGroup, 444, 117, size: 10)

        // Who is at each end, each with its address and a lamp for its session; then the slot the train
        // answers in, and how the link is carrying.
        let session: UInt32 = l.state == .established ? green : (l.state == .lost ? red : amber)
        let ends: [(String, String, UInt32, UInt32?)] = [
            ("IP RAME " + rame, l.address, text, l.front.attached || l.rear.attached ? green : red),
            ("CONTRÔLEUR CZ \(l.zone + 1)", l.zoneAddress, l.isUp ? text : dim, session),
            (l.centre.flatMap { $0.name.isEmpty ? nil : String($0.name.uppercased().prefix(16)) } ?? l.pccName, l.pccAddress, l.isUp ? text : dim,
             l.centre.map { $0.connected ? session : red } ?? session),
            ("CRÉNEAU", l.isUp ? "\(l.slot) / \(PCCLink.slots)" : "—", text, nil),
            ("LATENCE", l.isUp ? number(l.latency) + " ms" : "—", l.latency > 150 ? amber : text, nil),
            ("PERTES", l.isUp ? number(l.loss * 100, 1) + " %" : "—", l.loss > 0.01 ? amber : text, nil)
        ]
        let columns: [CGFloat] = [22, 134, 272, 394, 474, 562]
        for (index, (x, item)) in zip(columns, ends).enumerated() {
            var at = x
            if let lamp = item.3 {
                c.fillCircle(center: CGPoint(x: x + 4, y: 148), radius: 3.5, Canvas.color(lamp))
                at += 12
            }
            // A heading keeps to its column: a real control centre's name can be longer than the played one's.
            let room = (index + 1 < columns.count ? columns[index + 1] : w - 18) - at - 8
            label(c, item.0, at, 148, size: 10, maxWidth: room)
            value(c, item.1, x, 166, size: 13, color: item.2, align: .left)
        }
        c.line(from: CGPoint(x: 18, y: 181), to: CGPoint(x: w - 18, y: 181), Canvas.color(rule), width: 2)

        if let centre = l.centre {
            // PCC mode: the connection to the real control centre, and what is wrong with it if anything is.
            control(c, l, centre)
        } else {
        // What is exchanged: each flow, which way it goes, how often, how many so far, and what the last said.
        label(c, "ÉCHANGES", 22, 193, size: 10)
        label(c, "PÉRIODE", 250, 193, size: 10, align: .right)
        label(c, "TRAMES", 318, 193, size: 10, align: .right)
        label(c, "DERNIER MESSAGE", 332, 193, size: 10)
        value(c, "▲ " + number(l.uplinkRate / 1000, 1) + "   ▼ " + number(l.downlinkRate / 1000, 1) + " kbit/s", w - 22, 193, size: 10, color: dim, align: .right)
        let names: [PCCLink.FlowKind: String] = [
            .location: "LOCALISATION", .status: "ÉTAT DE LA RAME", .authority: "AUTORISATION DE MVT", .lineData: "DONNÉES DE LIGNE",
            .health: "SURVEILLANCE", .regulation: "RÉGULATION PCC"
        ]
        var y: CGFloat = 212
        for flow in l.flows {
            let up = flow.kind.isUplink
            c.text(up ? "▲" : "▼", at: CGPoint(x: 28, y: y), font: strong(11), color: Canvas.color(up ? accent : cyan))
            label(c, names[flow.kind] ?? "", 40, y, size: 11, color: text, maxWidth: 160)
            value(c, flow.kind.period.map { number($0 * 1000) + " ms" } ?? "—", 250, y, size: 11, color: dim, align: .right)
            value(c, grouped(Double(flow.frames)), 318, y, size: 11, color: dim, align: .right)
            c.text(flow.content.isEmpty ? "—" : flow.content, at: CGPoint(x: 332, y: y), font: heading(11),
                   color: Canvas.color(flow.frames > 0 && l.isUp ? text : faint), align: .left, tracking: 0.4, maxWidth: w - 354)
            y += 20
        }
        }
        c.line(from: CGPoint(x: 18, y: 327), to: CGPoint(x: w - 18, y: 327), Canvas.color(rule), width: 1)

        // The last two things worth a line, newest first.
        var y: CGFloat = 342
        for entry in l.log.reversed().prefix(2) {
            value(c, clock(entry.clock), 22, y, size: 11, color: dim, align: .left)
            let arrow = entry.uplink.map { $0 ? "▲ " : "▼ " } ?? ""
            let color: UInt32 = entry.weight == .alarm ? red : (entry.weight == .notable ? amber : text)
            c.text(arrow + entry.text, at: CGPoint(x: 96, y: y), font: heading(11), color: Canvas.color(color), align: .left, tracking: 0.4, maxWidth: w - 118)
            y += 18
        }
    }

    /// PCC mode, the lower half of the RÉSEAU page: on the left the connection to the real control centre as
    /// it stands (which it is and where, how far the train has got with it, the line it is on and what it has
    /// on it, how that line is being worked, how long an answer takes and how long since it was heard), and
    /// on the right what is wrong at this moment, the alarms first.
    private static func control(_ c: Canvas, _ l: PCCLink, _ centre: PCCLink.Reach) {
        let w = size.width
        label(c, "LIAISON AVEC LE PCC", 22, 193, size: 10)
        value(c, "▲ " + grouped(Double(centre.sent)) + "   ▼ " + grouped(Double(centre.received)), 318, 193, size: 10, color: dim, align: .right)
        let standing: (String, UInt32)
        if !centre.connected {
            standing = ("INJOIGNABLE", red)
        } else if !centre.onLine {
            standing = (centre.fetchingLine ? "RÉCEPTION DE LA LIGNE" : "CONNECTÉ · HORS LIGNE", amber)
        } else if !centre.inService {
            standing = ("SUR LA LIGNE", amber)
        } else {
            standing = ("RAME EN SERVICE", green)
        }
        let working: (String, UInt32)
        switch centre.mode {
        case "normal": working = ("NORMALE", green)
        case "stopped": working = (centre.line == nil ? "AUCUNE LIGNE" : "HORS SERVICE", amber)
        case "emergency": working = ("ARRÊT GÉNÉRAL", red)
        default: working = ("—", dim)
        }
        var line = centre.line.map { $0.uppercased() } ?? "—"
        if centre.onLine { line += " · \(centre.rames) RAME\(centre.rames > 1 ? "S" : "") · \(centre.cabs) CABINE\(centre.cabs > 1 ? "S" : "")" }
        let heard = centre.connected ? number(centre.silence, 1) + " s" : PCCLink.span(centre.silence)
        let answer = centre.roundTrip.map { number($0 * 1000) + " ms" } ?? "—"
        let rows: [(String, String, UInt32)] = [
            ("PCC", centre.name.isEmpty ? "—" : centre.name.uppercased(), centre.connected ? text : dim),
            ("ADRESSE", centre.address.isEmpty ? "—" : centre.address, centre.connected ? text : dim),
            ("ÉTAT", standing.0, standing.1),
            ("LIGNE", line, centre.onLine ? text : dim),
            ("EXPLOITATION", working.0, centre.connected ? working.1 : dim),
            ("ALLER-RETOUR", answer + " · ENTENDU IL Y A " + heard, (centre.roundTrip ?? 0) > 0.25 || !centre.connected ? amber : text)
        ]
        var y: CGFloat = 212
        for row in rows {
            label(c, row.0, 22, y, size: 10)
            c.text(row.1, at: CGPoint(x: 124, y: y), font: heading(11), color: Canvas.color(row.2), align: .left, tracking: 0.4, maxWidth: 196)
            y += 19
        }
        c.line(from: CGPoint(x: 327, y: 187), to: CGPoint(x: 327, y: 321), Canvas.color(rule), width: 1)

        let alarms = l.centreAlarms
        label(c, "ALARMES", 340, 193, size: 10)
        let serious = alarms.filter(\.alarm).count
        value(c, alarms.isEmpty ? "AUCUNE" : "\(alarms.count)", w - 22, 193, size: 10, color: alarms.isEmpty ? green : (serious > 0 ? red : amber), align: .right)
        y = 212
        if alarms.isEmpty {
            c.fillCircle(center: CGPoint(x: 345, y: y), radius: 3.5, Canvas.color(green))
            c.text("LIAISON NOMINALE", at: CGPoint(x: 356, y: y), font: heading(11), color: Canvas.color(dim), align: .left, tracking: 0.4, maxWidth: w - 378)
        }
        for alarm in alarms.prefix(6) {
            c.fillCircle(center: CGPoint(x: 345, y: y), radius: 3.5, Canvas.color(alarm.alarm ? red : amber))
            c.text(alarm.text, at: CGPoint(x: 356, y: y), font: heading(11), color: Canvas.color(alarm.alarm ? red : amber), align: .left, tracking: 0.4, maxWidth: w - 378)
            y += 19
        }
    }

    /// The train coming on to the network: every step of signing in, each with a lamp, green once done and
    /// amber while in hand, what it settled and how long after the radios began to listen; then the first
    /// movement authority, which puts the train under CBTC; and the last thing the link has to say.
    private static func startup(_ c: Canvas, _ l: PCCLink, rame: String, tabs: [String]) {
        let steps = PCCLink.Step.allCases
        let done = l.stepsDone
        let status: (String, UInt32)
        switch l.state {
        case .searching: status = ("RECHERCHE D'UNE CELLULE", amber)
        case .signingIn: status = ("MISE EN RÉSEAU \(min(done + 1, steps.count)) / \(steps.count)", amber)
        default: status = (l.hasAuthority ? "RAME SOUS CBTC" : "LIAISON PCC ÉTABLIE", green)
        }
        frame(c, title: "RÉSEAU · CBTC 5,9 GHz", status: status.0, statusColor: status.1, tabs: tabs, selected: ServicePage.network.rawValue)
        let w = size.width
        let s = l.startup
        // What each step settled, as it stood when it was done.
        func result(_ step: PCCLink.Step) -> String {
            switch step {
            case .scan: String(format: "CELLULE %02d · BORNE %03d · %@ dBm", s.cell + 1, s.accessPoint, number(s.level))
            case .radio: "\(PCCLink.megahertz(PCCLink.channels[s.cell % PCCLink.channels.count])) MHz · CRÉNEAU \(s.slot) / \(PCCLink.slots)"
            case .authentication: "EAP-TLS · CERTIFICAT RAME " + rame
            case .admission: "VLAN \(PCCLink.signallingNetwork) SIGNALISATION"
            case .addressing: l.address + " / 24"
            case .routing: "\(s.paths) CHEMIN\(s.paths > 1 ? "S" : "") · RADIO \(s.byFront ? "AVANT" : "ARRIÈRE")"
            case .time: "ÉCART CORRIGÉ : \(s.offset) ms"
            case .tunnel: "IKEv2 · PASSERELLE " + l.address(of: .gateway)
            case .zone: "CZ \(s.zone + 1) · " + l.zoneAddress
            case .database: "RÉVISION " + (l.database.isEmpty ? "—" : l.database)
            case .supervision: (l.centre.flatMap { $0.name.isEmpty ? nil : $0.name.uppercased() } ?? l.pccName) + " · MISSION REÇUE"
            case .discovery: "\(s.rames) RAME\(s.rames > 1 ? "S" : "")"
            case .localisation: "PK " + PCCLink.metres(s.chainage) + " · ± " + number(s.uncertainty, 1) + " m"
            }
        }
        func row(_ y: CGFloat, _ legend: String, done: Bool, inHand: Bool, _ what: String, at time: Double?) {
            c.fillCircle(center: CGPoint(x: 27, y: y), radius: 4, Canvas.color(done ? green : (inHand ? amber : faint)))
            label(c, legend, 40, y, size: 10, color: done ? dim : (inHand ? text : faint), maxWidth: 190)
            c.text(done ? what : (inHand ? "EN COURS" : "—"), at: CGPoint(x: w - 78, y: y), font: heading(11),
                   color: Canvas.color(done ? text : (inHand ? amber : faint)), align: .right, tracking: 0.4, maxWidth: 330)
            if let time { value(c, number(time, 1) + " s", w - 22, y, size: 10, color: dim, align: .right) }
        }
        var y: CGFloat = 64
        for step in steps {
            let finished = step.rawValue < done
            row(y, step.legend, done: finished, inHand: l.step == step, result(step), at: finished && step.rawValue < s.times.count ? s.times[step.rawValue] : nil)
            y += 19.5
        }
        // The last thing signing in waits for comes from the zone controller once the train is on the network.
        let authority = l.flows.first { $0.kind == .authority }?.content ?? ""
        row(y, "AUTORISATION DE MOUVEMENT", done: s.authority != nil, inHand: l.isUp && s.authority == nil, authority.isEmpty ? "REÇUE" : authority, at: s.authority)
        c.line(from: CGPoint(x: 18, y: 344), to: CGPoint(x: w - 18, y: 344), Canvas.color(rule), width: 1)
        if let entry = l.log.last {
            value(c, clock(entry.clock), 22, 358, size: 11, color: dim, align: .left)
            let arrow = entry.uplink.map { $0 ? "▲ " : "▼ " } ?? ""
            let color: UInt32 = entry.weight == .alarm ? red : (entry.weight == .notable ? amber : text)
            c.text(arrow + entry.text, at: CGPoint(x: 96, y: 358), font: heading(11), color: Canvas.color(color), align: .left, tracking: 0.4, maxWidth: w - 118)
        }
    }

    /// The link in detail: how the train stands with the network (admission, authentication, the tunnel,
    /// its router, the check on every message), what it reaches at the wayside and how soon each answers,
    /// what has become of every message since it signed in, and the other trains it has been told of.
    private static func diagnostics(_ c: Canvas, _ d: CabDisplayData, _ l: PCCLink, rame: String, tabs: [String]) {
        let steps = PCCLink.Step.allCases.count
        let status: (String, UInt32)
        switch l.state {
        case .searching: status = ("HORS RÉSEAU", amber)
        case .signingIn: status = ("CONNEXION \(l.stepsDone) / \(steps)", amber)
        case .established: status = ("RAME ADMISE · LIAISON SÛRE", green)
        case .degraded: status = ("RAME ADMISE · RADIO FAIBLE", amber)
        case .lost: status = ("RADIO PERDUE", red)
        }
        frame(c, title: "DIAGNOSTIC RÉSEAU", status: status.0, statusColor: status.1, tabs: tabs, selected: ServicePage.diagnostics.rawValue)
        let w = size.width
        func span(_ seconds: Double) -> String { String(format: "%d:%02d", Int(max(seconds, 0)) / 60, Int(max(seconds, 0)) % 60) }

        // On the left, what the network has granted the train: a lamp, green once granted, amber while it is
        // being asked for, red when the radio is lost; and what was granted, with the time it has left to run.
        label(c, "ACCÈS ET SÉCURITÉ", 22, 62, size: 10)
        func row(_ name: String, granted: Bool, step: PCCLink.Step?, _ granting: String) -> (String, String, UInt32) {
            if l.state == .lost { return (name, granted ? "SUSPENDU" : "—", red) }
            if granted { return (name, granting, green) }
            return (name, step != nil && l.step == step ? "EN COURS…" : "—", step != nil && l.step == step ? amber : faint)
        }
        let rejected = l.counters.rejected
        var access = [
            row("AUTHENTIFICATION", granted: l.access.authenticated, step: .authentication, "802.1X · VALIDE \(span(l.access.reauthentication))"),
            row("ADMISSION (NAC)", granted: l.access.admitted, step: .admission, "ADMISE · VLAN \(PCCLink.signallingNetwork)"),
            row("ROUTEUR EMBARQUÉ", granted: l.access.routed, step: .routing, "OK · RADIO \(l.access.byFront ? "AVANT" : "ARRIÈRE")"),
            row("TUNNEL CHIFFRÉ", granted: l.access.tunnelled, step: .tunnel, "OUVERT · CLÉS \(span(l.access.keys))"),
            row("CONTRÔLE MESSAGES", granted: l.isUp, step: .zone, rejected == 0 ? "AUCUN REJET" : "\(grouped(Double(rejected))) REJETÉ\(rejected > 1 ? "S" : "")"),
            row("IMAGE DU TRAFIC", granted: l.isUp, step: .discovery, "\(l.others.count) RAME\(l.others.count > 1 ? "S" : "")")
        ]
        if l.isUp && rejected > 0 { access[4].2 = amber }
        var y: CGFloat = 82
        for item in access {
            c.fillCircle(center: CGPoint(x: 27, y: y), radius: 4, Canvas.color(item.2))
            label(c, item.0, 40, y, size: 10, color: text, maxWidth: 134)
            value(c, item.1, 318, y, size: 11, color: item.2 == green ? text : item.2, align: .right, maxWidth: 140)
            y += 20
        }

        // On the right, what the train reaches at the wayside, each with its address and how soon it answers.
        label(c, "ÉQUIPEMENTS AU SOL", 334, 62, size: 10)
        label(c, "RÉPONSE", w - 22, 62, size: 10, align: .right)
        y = 82
        for equipment in PCCLink.Equipment.allCases {
            let answer = l.answer(of: equipment)
            let lamp: UInt32 = l.state == .lost ? red : (answer == nil ? faint : (answer! > 220 ? amber : green))
            c.fillCircle(center: CGPoint(x: 339, y: y), radius: 4, Canvas.color(lamp))
            label(c, equipment.legend(zone: l.zone), 352, y, size: 10, color: text, maxWidth: 118)
            value(c, l.address(of: equipment), 560, y, size: 11, color: answer == nil ? faint : dim, align: .right)
            value(c, answer.map { number($0) + " ms" } ?? "—", w - 22, y, size: 11, color: lamp == green ? text : lamp, align: .right)
            y += 20
        }
        c.line(from: CGPoint(x: 18, y: 198), to: CGPoint(x: w - 18, y: 198), Canvas.color(rule), width: 2)

        // What has become of every message since the train signed in.
        label(c, "MESSAGES DEPUIS L'INSCRIPTION", 22, 211, size: 10)
        value(c, "▲ " + number(l.uplinkRate / 1000, 1) + "   ▼ " + number(l.downlinkRate / 1000, 1) + " kbit/s", w - 22, 211, size: 10, color: dim, align: .right)
        let n = l.counters
        let lost = n.sent - n.acknowledged
        let counts: [(String, String, UInt32)] = [
            ("ÉMIS", grouped(Double(n.sent)), text), ("ACQUITTÉS", grouped(Double(n.acknowledged)), text), ("REÇUS", grouped(Double(n.received)), text),
            ("PERDUS", grouped(Double(lost + n.missed)), lost + n.missed > 0 ? amber : text), ("REJETÉS", grouped(Double(n.rejected)), n.rejected > 0 ? amber : text),
            ("RÉUSSITE", n.sent + n.received > 0 ? number(n.success * 100, 2) + " %" : "—", n.success < 0.99 ? amber : green)
        ]
        for (i, item) in counts.enumerated() {
            let x = 22 + CGFloat(i) * 102
            label(c, item.0, x, 230, size: 10)
            value(c, item.1, x, 248, size: 14, color: item.2, align: .left, maxWidth: 98)
        }
        let moves: [(String, String)] = [
            ("CHANGEMENTS CELLULE", "\(n.cellChanges)"), ("TRANSFERTS DE ZONE", "\(n.zoneTransfers)"), ("BASCULES DE RADIO", "\(l.access.changes)"),
            ("LATENCE · PERTES", l.isUp ? number(l.latency) + " ms · " + number(l.loss * 100, 1) + " %" : "—")
        ]
        for (i, item) in moves.enumerated() {
            let x = 22 + CGFloat(i) * 153
            label(c, item.0, x, 272, size: 10, maxWidth: 148)
            value(c, item.1, x, 290, size: 14, align: .left, maxWidth: 148)
        }
        c.line(from: CGPoint(x: 18, y: 308), to: CGPoint(x: w - 18, y: 308), Canvas.color(rule), width: 1)

        // The other trains the supervision has told of: how many, the nearest ahead and the nearest on the other track.
        label(c, "RAMES CONNUES", 22, 322, size: 10)
        var picture = l.isUp ? "\(l.others.count)" : "—"
        if l.isUp, let ahead = l.ahead { picture += String(format: " · AVAL : RAME %02d À %@", ahead.number, PCCLink.metres(ahead.distance)) }
        if l.isUp, let other = l.others.first(where: { !$0.sameTrack }) {
            picture += String(format: " · VOIE 2 : RAME %02d À %@", other.number, PCCLink.metres(abs(other.distance)))
        }
        c.text(picture, at: CGPoint(x: 132, y: 322), font: heading(11), color: Canvas.color(l.isUp ? text : faint), align: .left, tracking: 0.4, maxWidth: w - 154)

        // The last thing worth a line.
        if let entry = l.log.last {
            value(c, clock(entry.clock), 22, 348, size: 11, color: dim, align: .left)
            let arrow = entry.uplink.map { $0 ? "▲ " : "▼ " } ?? ""
            let color: UInt32 = entry.weight == .alarm ? red : (entry.weight == .notable ? amber : text)
            c.text(arrow + entry.text, at: CGPoint(x: 96, y: 348), font: heading(11), color: Canvas.color(color), align: .left, tracking: 0.4, maxWidth: w - 118)
        }
    }

    // MARK: The driver and the control centre

    /// What the driver and the control centre have said to each other, newest first: the time, who spoke,
    /// whether by voice or in writing, the words, and for a written instruction whether it has been
    /// acknowledged. Above it, the state of the voice radio and how many instructions are waiting.
    private static func messages(_ c: Canvas, _ d: CabDisplayData, _ l: PCCLink, tabs: [String]) {
        let waiting = l.unacknowledged
        let status: (String, UInt32)
        if waiting > 0 {
            status = ("\(waiting) MESSAGE\(waiting > 1 ? "S" : "") À ACQUITTER", amber)
        } else {
            switch l.voice {
            case .standby: status = ("PHONIE EN VEILLE", dim)
            case .calling: status = ("APPEL DU PCC EN COURS", cyan)
            case .ringing: status = ("LE PCC APPELLE", amber)
            case .talking: status = ("EN COMMUNICATION", green)
            }
        }
        frame(c, title: "MESSAGES · PCC", status: status.0, statusColor: status.1, tabs: tabs, selected: ServicePage.messages.rawValue)
        let w = size.width
        label(c, "HEURE", 22, 60, size: 10)
        label(c, "VOIE", 104, 60, size: 10)
        label(c, "MESSAGE", 172, 60, size: 10)
        label(c, "GROUPE " + l.voiceGroup + " · TETRA", w - 22, 60, size: 10, align: .right)
        c.line(from: CGPoint(x: 18, y: 70), to: CGPoint(x: w - 18, y: 70), Canvas.color(rule), width: 1)
        if l.messages.isEmpty {
            label(c, "AUCUN MESSAGE", w / 2, 200, size: 12, color: faint, align: .center)
        }
        var y: CGFloat = 86
        for message in l.messages.reversed().prefix(11) {
            let pending = message.wantsAcknowledgement && !message.acknowledged
            value(c, clock(message.clock), 22, y, size: 11, color: dim, align: .left)
            c.text(message.fromDriver ? "▲" : "▼", at: CGPoint(x: 108, y: y), font: strong(10), color: Canvas.color(message.fromDriver ? accent : cyan))
            label(c, message.spoken ? "PHONIE" : "ÉCRIT", 118, y, size: 9, color: message.spoken ? dim : faint)
            c.text(message.text, at: CGPoint(x: 172, y: y), font: heading(11), color: Canvas.color(pending ? amber : (message.fromDriver ? dim : text)),
                   align: .left, tracking: 0.3, maxWidth: w - 194 - (message.wantsAcknowledgement ? 78 : 0))
            if message.wantsAcknowledgement {
                label(c, pending ? "À ACQUITTER" : "ACQUITTÉ", w - 22, y, size: 9, color: pending ? amber : green, align: .right)
            }
            y += 24.5
        }
    }

    // MARK: Putting the train into service

    /// A display that is dark, or starting: its name, the equipment it waits for, each marked as it answers,
    /// and a bar that fills.
    private static func starting(_ c: Canvas, _ percent: Int, name: String) {
        c.fill(Canvas.color(0x010204))
        guard percent > 0 else { return }
        let w = size.width
        c.text(Rame.designation, at: CGPoint(x: w / 2, y: 96), font: heading(30), color: Canvas.color(text), tracking: 6)
        c.text(name + " · INITIALISATION", at: CGPoint(x: w / 2, y: 128), font: heading(12), color: Canvas.color(dim), tracking: 2)
        let items = ["ALIMENTATION 72 V", "RÉSEAU DE LA RAME", "CALCULATEUR DE CONDUITE", "CALCULATEURS DE VOITURE", "ÉCRANS ET PUPITRE"]
        for (i, item) in items.enumerated() {
            let y = 172 + CGFloat(i) * 24
            let reached = percent >= (i + 1) * 18
            label(c, item, w / 2 - 150, y, size: 11, color: reached ? text : faint)
            label(c, reached ? "OK" : "…", w / 2 + 150, y, size: 11, color: reached ? green : faint, align: .right)
        }
        c.fillRect(CGRect(x: w / 2 - 150, y: 312, width: 300, height: 6), Canvas.color(band), radius: 3)
        c.fillRect(CGRect(x: w / 2 - 150, y: 312, width: 3 * CGFloat(min(percent, 100)), height: 6), Canvas.color(accent), radius: 3)
    }

    /// The check-list of putting the train into service, on the technical display until the train is in
    /// service: each step with a lamp, green when done and amber while in hand, and what there is to read
    /// of the one in hand.
    private static func preparation(_ c: Canvas, step: Int, note: String) {
        let steps = Session.Preparation.allCases
        c.fill(Canvas.color(background))
        c.fillRect(CGRect(x: 0, y: 0, width: size.width, height: 46), Canvas.color(band))
        c.text("PRÉPARATION DE LA RAME", at: CGPoint(x: 22, y: 24), font: heading(21), color: Canvas.color(text), align: .left, tracking: 3)
        c.text("ÉTAPE \(min(step + 1, steps.count)) / \(steps.count)", at: CGPoint(x: size.width - 18, y: 24), font: strong(18), color: Canvas.color(amber), align: .right)
        var y: CGFloat = 72
        for item in steps {
            let done = item.rawValue < step, inHand = item.rawValue == step
            c.fillCircle(center: CGPoint(x: 30, y: y), radius: 5, Canvas.color(done ? green : (inHand ? amber : faint)))
            label(c, item.legend, 48, y, size: 13, color: done ? dim : (inHand ? text : faint), maxWidth: 430)
            label(c, done ? "FAIT" : (inHand ? (note.isEmpty ? "EN COURS" : note) : "—"), size.width - 22, y, size: 12,
                  color: done ? green : (inHand ? amber : faint), align: .right)
            y += 33
        }
        c.fillRect(CGRect(x: 0, y: 376, width: size.width, height: size.height - 376), Canvas.color(band))
        label(c, "LA RAME N'EST PAS EN SERVICE · TRACTION ET PORTES VERROUILLÉES", size.width / 2, 386, size: 10, color: dim, align: .center)
    }
}
