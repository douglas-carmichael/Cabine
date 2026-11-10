//
//  CabPages.swift
//  Cabine
//
//  What the two desk displays show. The left one is the technical display: doors, a synopsis of the rame,
//  and a page for each of its systems. The right one is the service display: next stop and timetable, the
//  energy account, and the journal. Text on them is French, as it is on the train this one is modelled on.
//
//  Pages are drawn in a 648 × 396 space whatever the resolution of the texture behind them.
//

import Foundation
import CoreGraphics
import CoreText

/// Pages of the technical display, left of the instruments.
enum TechnicalPage: Int, CaseIterable, Sendable {
    case doors, train, traction, braking, air, supply, running, comfort

    /// Legend of the page's tab along the bottom of the display.
    var tab: String {
        switch self {
        case .doors: "PORTES"
        case .train: "RAME"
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
    case service, energy, journal

    var tab: String {
        switch self {
        case .service: "SERVICE"
        case .energy: "ÉNERGIE"
        case .journal: "JOURNAL"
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
        case .inService: "MISE EN SERVICE DE LA RAME"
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
        }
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
        return String(format: format, nothing ? 0 : value).replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−")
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
        let tabs = TechnicalPage.allCases.map(\.tab)
        guard let s = systems, d.technicalPage != .doors else {
            doors(c, d, systems, tabs: tabs)
            return
        }
        switch d.technicalPage {
        case .doors: break
        case .train: train(c, d, s, tabs: tabs)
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
        frame(c, title: "RAME \(Rame.number)", status: emergency ? "FREINAGE D'URGENCE" : "\(Rame.designation) · RAS", statusColor: emergency ? red : green,
              tabs: tabs, selected: TechnicalPage.train.rawValue)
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
        frame(c, title: "ALIMENTATION", status: u > 500 ? "750 V PRÉSENT" : "ABSENCE HT", statusColor: u > 500 ? green : red,
              tabs: tabs, selected: TechnicalPage.supply.rawValue)
        let w = size.width

        // Collection from the guide bars
        label(c, "CAPTAGE 750 V", 22, 66, size: 12)
        value(c, number(u), 22, 98, size: 36, color: u < 650 || u > 880 ? amber : text, align: .left)
        label(c, "V", 112, 104, size: 15)
        let power = (s.tractionPower + s.auxiliaryPower - s.rheostatPower) / 1000
        let figures: [(String, String, UInt32)] = [
            ("I LIGNE", number(s.supply.current, signed: true) + " A", s.supply.current < -5 ? cyan : text),
            ("PUISSANCE", number(max(power, s.supply.current < 0 ? -9_999 : 0), signed: true) + " kW", power < 0 ? cyan : text),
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
        frame(c, title: "VOYAGEURS · CONFORT", status: number(total) + " VOYAGEURS", statusColor: text, tabs: tabs, selected: TechnicalPage.comfort.rawValue)
        let cars = Array(Rame.cars.indices)
        carHeader(c, y: 68, columns: carColumns, cars: cars, width: 78)

        var y: CGFloat = 102
        label(c, "VOYAGEURS", 22, y)
        for (column, car) in zip(carColumns, cars) { value(c, number(s.saloons[car].passengers), column, y) }
        y += 30
        label(c, "CHARGE %", 22, y)
        for (column, car) in zip(carColumns, cars) {
            let load = s.load(ofCar: car)
            let color: UInt32 = load >= 1 ? red : (load >= 0.75 ? amber : green)
            value(c, number(load * 100), column, y, color: color)
            bar(c, CGRect(x: column - 34, y: y + 13, width: 68, height: 6), fraction: load, color: color)
        }
        y += 42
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
                value(c, string, column, y, color: color)
            }
            y += 30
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

    static func drawService(_ c: Canvas, _ d: CabDisplayData, _ systems: TrainSystems?) {
        let tabs = ServicePage.allCases.map(\.tab)
        guard let s = systems, d.servicePage != .service else {
            service(c, d, tabs: tabs)
            return
        }
        switch d.servicePage {
        case .service: break
        case .energy: energy(c, d, s, tabs: tabs)
        case .journal: journal(c, d, s, tabs: tabs)
        }
    }

    private static func service(_ c: Canvas, _ d: CabDisplayData, tabs: [String]) {
        let w = size.width
        frame(c, title: "", status: "", statusColor: text, tabs: tabs, selected: ServicePage.service.rawValue, tall: true)
        // Header
        c.fillCircle(center: CGPoint(x: 38, y: 31), radius: 22, Canvas.color(0xE4572E))
        c.text(Line.designation, at: CGPoint(x: 38, y: 32), font: strong(26), color: Canvas.gray(1))
        c.text(d.destination, at: CGPoint(x: 74, y: 32), font: heading(26), color: Canvas.color(text), align: .left, maxWidth: 380)
        c.text(d.clock, at: CGPoint(x: w - 18, y: 32), font: digits(28), color: Canvas.color(text), align: .right)

        // Next stop
        c.text(d.terminus ? "TERMINUS" : "PROCHAIN ARRÊT", at: CGPoint(x: 22, y: 92), font: heading(20), color: Canvas.color(dim), align: .left, tracking: 2)
        c.text(d.nextStop, at: CGPoint(x: 22, y: 136), font: strong(44), color: Canvas.gray(1), align: .left, maxWidth: w - 190)
        c.text(d.distance, at: CGPoint(x: w - 20, y: 136), font: digits(40), color: Canvas.color(accent), align: .right)
        c.line(from: CGPoint(x: 18, y: 176), to: CGPoint(x: w - 18, y: 176), Canvas.color(rule), width: 2)

        // Schedule
        c.text("DÉPART", at: CGPoint(x: 22, y: 204), font: heading(18), color: Canvas.color(dim), align: .left, tracking: 2)
        c.text(d.departure, at: CGPoint(x: 22, y: 242), font: digits(34), color: Canvas.color(text), align: .left)
        c.text("ÉCART", at: CGPoint(x: 250, y: 204), font: heading(18), color: Canvas.color(dim), align: .left, tracking: 2)
        c.text(d.delay, at: CGPoint(x: 250, y: 242), font: digits(34), color: Canvas.color(d.delayIsLate ? red : green), align: .left)
        c.text("LIMITE", at: CGPoint(x: 450, y: 204), font: heading(18), color: Canvas.color(dim), align: .left, tracking: 2)
        c.text(d.limit, at: CGPoint(x: 450, y: 242), font: digits(34), color: Canvas.color(text), align: .left)
        c.line(from: CGPoint(x: 18, y: 274), to: CGPoint(x: w - 18, y: 274), Canvas.color(rule), width: 2)

        // Footer: controller position, mode, message
        c.fillRect(CGRect(x: 20, y: 290, width: 112, height: 70), Canvas.color(band), radius: 10)
        let notchColor: UInt32 = d.notch.hasPrefix("T") ? green : (d.notch == "0" ? text : (d.notch == "FU" ? red : 0xF2C200))
        c.text(d.notch, at: CGPoint(x: 76, y: 326), font: digits(44), color: Canvas.color(notchColor))
        let modeColor: UInt32 = d.mode == "PA" ? 0x123A7A : (d.mode == "CA" ? 0x0E5A4C : band)
        c.fillRect(CGRect(x: 146, y: 290, width: 86, height: 70), Canvas.color(modeColor), radius: 10)
        c.text(d.mode, at: CGPoint(x: 189, y: 326), font: strong(34), color: Canvas.color(text))
        c.text(d.message, at: CGPoint(x: 250, y: 326), font: heading(24), color: Canvas.color(accent), align: .left, maxWidth: w - 270)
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

    private static func journal(_ c: Canvas, _ d: CabDisplayData, _ s: TrainSystems, tabs: [String]) {
        frame(c, title: "JOURNAL", status: "COMPTEUR " + grouped(s.odometer) + " km", statusColor: dim, tabs: tabs, selected: ServicePage.journal.rawValue)
        // Newest first.
        var y: CGFloat = 68
        for event in s.journal.reversed().prefix(11) {
            value(c, clock(event.clock), 22, y, size: 14, color: dim, align: .left)
            let color: UInt32
            switch event.kind {
            case .emergencyBrake, .lowLineVoltage: color = red
            case .rheostaticBraking: color = amber
            case .arrival, .departure: color = text
            default: color = dim
            }
            c.text(event.kind.legend, at: CGPoint(x: 112, y: y), font: heading(14), color: Canvas.color(color), align: .left, tracking: 0.6, maxWidth: size.width - 134)
            y += 27.5
        }
    }
}
