//
//  CabDash.swift
//  Cabine
//
//  The instrument display in the middle of the desk: the speed, with the limit that applies marked on its
//  scale; the two pressures of the brake, CP and CF; the traction current of the leading motor car; and the
//  line voltage. It reads what the three dials read, in figures, and takes their place when the instruments
//  are set to it.
//
//  It is the game's own: the cab of the real MP 89 CC is not described anywhere we have read beyond a touch
//  screen for the station announcements, so nothing here claims to be the real desk's display.
//

import Foundation
import CoreGraphics
import CoreText

enum CabDash {
    /// The drawing space, whatever the resolution of the texture behind it: 2 000 units to the metre of the
    /// glass (`CabFrame.dashSize`).
    static let size = CGSize(width: 920, height: 256)
    /// Pixels of display texture for every unit of the drawing space.
    static let scale = 2

    /// What the display reads. The game rounds each figure to the step the display can show, so that it is
    /// drawn again only when something on it would change.
    struct Data: Equatable {
        /// km/h, and the limit that applies and the line's own.
        var speed: Float = 0
        var limit = 70
        var lineSpeed = 70
        /// bar: the main reservoir pipe (CP) and the brake cylinders of the leading car (CF); and whether the
        /// train stands on its parking brake, which shows in neither.
        var mainReservoir: Float = 0
        var brakeCylinder: Float = 0
        var parked = false
        /// A in the leading motor car's traction chain: positive in traction, negative while its motors brake.
        var current: Float = 0
        /// V at the collector shoes, and whether the line breakers are still open: the line is live before
        /// the train takes anything from it.
        var voltage: Float = 750
        var breakersOpen = false
        /// The driving mode, whether the train is driving itself, and the notch the controller is in.
        var mode = "CM"
        var automatic = false
        var notch = "0"
        var emergency = false
        /// While the train is being put into service: nil once the display is running, 0 while it is dark,
        /// 1…100 while it starts.
        var boot: Int?
        /// Under CBTC: the speed in km/h above which the train's equipment would brake it for the end of its
        /// movement authority, and how many metres off that end is (nil when the way is clear as far as an
        /// authority reaches). Both nil for a train that is running on the lineside signals.
        var permitted: Int?
        var room: Int?
        var controlled = false
    }

    // MARK: Palette and type

    private static let background: UInt32 = 0x04080C
    private static let panel: UInt32 = 0x0A1722
    private static let track: UInt32 = 0x16303F
    private static let rule: UInt32 = 0x24465C
    private static let text: UInt32 = 0xE6F1F6
    private static let dim: UInt32 = 0x7FA0B2
    private static let faint: UInt32 = 0x3F6F88
    private static let accent: UInt32 = 0xFF8A3D
    private static let green: UInt32 = 0x58D68D
    private static let amber: UInt32 = 0xFFB02E
    private static let red: UInt32 = 0xFF5A4A
    private static let cyan: UInt32 = 0x5AC8FA

    private static func figures(_ size: CGFloat) -> CTFont { Canvas.font("DINAlternate-Bold", size) }
    private static func legend(_ size: CGFloat) -> CTFont { Canvas.font("AvenirNext-DemiBold", size) }
    private static func strong(_ size: CGFloat) -> CTFont { Canvas.font("AvenirNext-Bold", size) }

    /// A figure with a decimal comma, as French instruments write it.
    private static func number(_ value: Float, _ places: Int = 0, signed: Bool = false) -> String {
        let nothing = abs(value) < 0.5 * pow(10, -Float(places))
        let format = signed && !nothing ? "%+.\(places)f" : "%.\(places)f"
        // The zero is a Double like the figure: left to itself it would be an Int, which is no argument
        // for %f, and Foundation says so in the log every time.
        let shown: Double = nothing ? 0 : Double(value)
        return String(format: format, shown).replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−")
    }

    // MARK: Drawing

    static func draw(_ c: Canvas, _ d: Data) {
        if let boot = d.boot {
            // Dark, or starting: a bar that fills as the display's computer comes up.
            c.fill(Canvas.color(0x010203))
            guard boot > 0 else { return }
            let w = size.width, h = size.height
            c.text("INSTRUMENTS · INITIALISATION", at: CGPoint(x: w / 2, y: h / 2 - 22), font: legend(13), color: Canvas.color(dim), tracking: 2)
            c.fillRect(CGRect(x: w / 2 - 150, y: h / 2, width: 300, height: 6), Canvas.color(track), radius: 3)
            c.fillRect(CGRect(x: w / 2 - 150, y: h / 2, width: 3 * CGFloat(boot), height: 6), Canvas.color(accent), radius: 3)
            return
        }
        c.fill(Canvas.color(background))
        pressures(c, d)
        speed(c, d)
        electrics(c, d)
    }

    /// One reading on a side panel: its symbol and name, its figure and unit, and where its bar goes.
    private static func reading(_ c: Canvas, x: CGFloat, y: CGFloat, symbol: String, name: String, figure: String, unit: String,
                                color: UInt32) -> CGRect {
        c.text(symbol, at: CGPoint(x: x + 14, y: y + 18), font: strong(22), color: Canvas.color(text), align: .left)
        c.text(name, at: CGPoint(x: x + 14, y: y + 44), font: legend(10), color: Canvas.color(dim), align: .left, tracking: 1.2)
        c.text(unit, at: CGPoint(x: x + 272, y: y + 40), font: legend(14), color: Canvas.color(dim), align: .right)
        let unitWidth = c.measure(unit, font: legend(14))
        // The figure keeps clear of the name beside it: a long one is set smaller.
        let room = 264 - unitWidth - 14 - c.measure(name, font: legend(10), tracking: 1.2) - 10
        let size = min(52, (52 * room / max(c.measure(figure, font: figures(52)), 1)).rounded(.down))
        c.text(figure, at: CGPoint(x: x + 264 - unitWidth, y: y + 30), font: figures(size), color: Canvas.color(color), align: .right)
        return CGRect(x: x + 14, y: y + 68, width: 258, height: 12)
    }

    /// CP and CF: what the duplex gauge shows with its two needles.
    private static func pressures(_ c: Canvas, _ d: Data) {
        let x: CGFloat = 16
        c.fillRect(CGRect(x: x, y: 12, width: 286, height: 232), Canvas.color(panel), radius: 12)

        // Main reservoir pipe, 0 to 10 bar, with the band the compressors keep it in.
        let cp = d.mainReservoir
        let low = cp < Float(Rame.compressorCutIn.lag)
        var bar = reading(c, x: x, y: 18, symbol: "CP", name: "CONDUITE PRINCIPALE", figure: number(cp, 1), unit: "bar", color: low ? amber : text)
        c.fillRect(bar, Canvas.color(track), radius: 4)
        let scale = { (value: Float, full: Float) in bar.minX + bar.width * CGFloat(min(max(value / full, 0), 1)) }
        c.fillRect(CGRect(x: bar.minX, y: bar.minY, width: max(4, scale(cp, 10) - bar.minX), height: bar.height), Canvas.color(low ? amber : green), radius: 4)
        c.fillRect(CGRect(x: scale(Float(Rame.compressorCutIn.lag), 10), y: bar.maxY + 4, width: scale(Float(Rame.compressorCutOut), 10) - scale(Float(Rame.compressorCutIn.lag), 10), height: 3),
                   Canvas.color(green))
        for mark in [0, 5, 10] {
            c.text("\(mark)", at: CGPoint(x: scale(Float(mark), 10), y: bar.maxY + 16), font: legend(9), color: Canvas.color(faint),
                   align: mark == 0 ? .left : (mark == 10 ? .right : .center))
        }

        c.line(from: CGPoint(x: x + 14, y: 128), to: CGPoint(x: x + 272, y: 128), Canvas.color(rule), width: 1)

        // Brake cylinders, 0 to 4 bar: amber once the brake is on, red in an emergency application.
        let cf = d.brakeCylinder
        let on = cf > 0.25
        bar = reading(c, x: x, y: 134, symbol: "CF", name: "CYLINDRES DE FREIN", figure: number(cf, 1), unit: "bar",
                      color: cf > 3.0 ? red : (on ? amber : text))
        // A train that is not in service is held by its parking brake: that is why it stands with nothing
        // in its cylinders.
        if d.parked {
            c.text("STATIONNEMENT", at: CGPoint(x: x + 60, y: 134 + 18), font: legend(10), color: Canvas.color(amber), align: .left, tracking: 1.2)
        }
        c.fillRect(bar, Canvas.color(track), radius: 4)
        if cf > 0.03 {
            c.fillRect(CGRect(x: bar.minX, y: bar.minY, width: max(4, scale(cf, 4) - bar.minX), height: bar.height),
                       Canvas.color(cf > 3.0 ? red : amber), radius: 4)
        }
        for mark in [0, 2, 4] {
            c.text("\(mark)", at: CGPoint(x: scale(Float(mark), 4), y: bar.maxY + 12), font: legend(9), color: Canvas.color(faint),
                   align: mark == 0 ? .left : (mark == 4 ? .right : .center))
        }
    }

    /// The speed: an arc that fills with it, the limit marked on the arc, and the figure in the middle.
    private static func speed(_ c: Canvas, _ d: Data) {
        let centre = CGPoint(x: 460, y: 140), radius: CGFloat = 104
        let full: Float = 90
        // Angles clockwise from 12 o'clock.
        func angle(_ kmh: Float) -> CGFloat { CGFloat(radians(-128 + 256 * min(max(kmh, 0), full) / full)) }
        func point(_ r: CGFloat, _ a: CGFloat) -> CGPoint { CGPoint(x: centre.x + r * sin(a), y: centre.y - r * cos(a)) }
        func arc(from: Float, to: Float, _ color: UInt32, width: CGFloat, radius r: CGFloat = radius) {
            guard to > from else { return }
            c.arc(center: centre, radius: r, from: angle(from) - .pi / 2, to: angle(to) - .pi / 2, Canvas.color(color), width: width)
        }

        let over = d.speed > Float(d.limit) + 5, above = d.speed > Float(d.limit) + 0.5
        let color: UInt32 = over ? red : (above ? amber : green)
        arc(from: 0, to: full, track, width: 14)
        // Above the line's own speed the scale is red, as the dial's is.
        arc(from: Float(d.lineSpeed), to: full, 0x5A1F1B, width: 14)
        arc(from: 0, to: d.speed, color, width: 14)
        for mark in stride(from: 0, through: Int(full), by: 5) {
            let a = angle(Float(mark)), major = mark % 10 == 0
            c.line(from: point(radius - 11, a), to: point(radius - (major ? 21 : 16), a), Canvas.color(major ? dim : faint), width: major ? 2 : 1)
            if mark % 20 == 0 {
                c.text("\(mark)", at: point(radius - 33, a), font: legend(12), color: Canvas.color(dim))
            }
        }
        // The limit that applies now: a mark across the arc, and its figure on a board in the corner.
        let a = angle(Float(d.limit))
        c.line(from: point(radius - 9, a), to: point(radius + 13, a), Canvas.color(red), width: 4)
        let board = CGPoint(x: 592, y: 40)
        c.fillCircle(center: board, radius: 21, Canvas.color(0xF2F2EE))
        c.strokeCircle(center: board, radius: 19, Canvas.color(red), width: 4.5)
        c.text("\(d.limit)", at: CGPoint(x: board.x, y: board.y + 1), font: strong(17), color: Canvas.color(0x101113))
        // Cab signalling. Under CBTC: outside the arc, a pointer at the speed the braking curve allows as the
        // end of the movement authority comes near, and in the other corner how far off that end is. On
        // the lineside signals, the word for it.
        if d.controlled {
            if let permitted = d.permitted, permitted < d.limit {
                let p = angle(Float(permitted))
                c.line(from: point(radius + 9, p), to: point(radius + 22, p), Canvas.color(cyan), width: 5)
            }
            c.fillRect(CGRect(x: 306, y: 22, width: 58, height: 20), Canvas.color(0x0B3A4A), radius: 5)
            c.text("CBTC", at: CGPoint(x: 335, y: 32.5), font: strong(12), color: Canvas.color(cyan))
            c.text(d.room.map { "FIN \($0) m" } ?? "VOIE LIBRE", at: CGPoint(x: 335, y: 54), font: legend(11),
                   color: Canvas.color((d.room ?? 999) < 150 ? amber : dim))
        } else {
            c.fillRect(CGRect(x: 300, y: 22, width: 70, height: 20), Canvas.color(0x4A3505), radius: 5)
            c.text("SIGNAUX", at: CGPoint(x: 335, y: 32.5), font: strong(11), color: Canvas.color(amber))
        }

        c.text(number(d.speed.rounded()), at: CGPoint(x: centre.x, y: centre.y - 4), font: figures(88), color: Canvas.color(over ? red : text))
        c.text("km/h", at: CGPoint(x: centre.x, y: centre.y + 46), font: legend(15), color: Canvas.color(dim))

        // The driving mode and the notch the controller is in, in the opening of the arc.
        let modeColor: UInt32 = d.emergency ? 0x7A1B14 : (d.automatic ? (d.mode == "CA" ? 0x0E5A4C : 0x123A7A) : panel)
        c.fillRect(CGRect(x: centre.x - 62, y: 218, width: 58, height: 26), Canvas.color(modeColor), radius: 6)
        c.text(d.emergency ? "FU" : d.mode, at: CGPoint(x: centre.x - 33, y: 232), font: strong(15), color: Canvas.color(text))
        let notchColor: UInt32 = d.notch.hasPrefix("T") ? green : (d.notch == "0" ? text : (d.notch == "FU" ? red : 0xF2C200))
        c.fillRect(CGRect(x: centre.x + 4, y: 218, width: 58, height: 26), Canvas.color(panel), radius: 6)
        c.text(d.notch, at: CGPoint(x: centre.x + 33, y: 232), font: strong(15), color: Canvas.color(notchColor))
    }

    /// The traction current, as the ammeter shows it, and the line voltage.
    private static func electrics(_ c: Canvas, _ d: Data) {
        let x: CGFloat = 618
        c.fillRect(CGRect(x: x, y: 12, width: 286, height: 232), Canvas.color(panel), radius: 12)

        // Traction current of the leading motor car, ±1 000 A about the middle: traction to the right,
        // braking, when the motors give current back, to the left.
        let i = d.current
        var bar = reading(c, x: x, y: 18, symbol: "I", name: "INTENSITÉ", figure: number(i, signed: true), unit: "A",
                          color: i > 5 ? accent : (i < -5 ? cyan : text))
        c.fillRect(bar, Canvas.color(track), radius: 4)
        let share = CGFloat(min(max(i / 1_000, -1), 1)) * bar.width / 2
        if share > 1 {
            c.fillRect(CGRect(x: bar.midX, y: bar.minY, width: share, height: bar.height), Canvas.color(accent))
        } else if share < -1 {
            c.fillRect(CGRect(x: bar.midX + share, y: bar.minY, width: -share, height: bar.height), Canvas.color(cyan))
        }
        c.line(from: CGPoint(x: bar.midX, y: bar.minY - 3), to: CGPoint(x: bar.midX, y: bar.maxY + 3), Canvas.color(dim), width: 1.5)
        c.text("FREIN", at: CGPoint(x: bar.minX, y: bar.maxY + 14), font: legend(9), color: Canvas.color(cyan), align: .left, tracking: 1)
        c.text("TRACTION", at: CGPoint(x: bar.maxX, y: bar.maxY + 14), font: legend(9), color: Canvas.color(accent), align: .right, tracking: 1)

        c.line(from: CGPoint(x: x + 14, y: 128), to: CGPoint(x: x + 272, y: 128), Canvas.color(rule), width: 1)

        // Line voltage, 500 to 900 V, with the nominal 750 V marked.
        let u = d.voltage
        let sound = u >= 650 && u <= 880
        bar = reading(c, x: x, y: 134, symbol: "U", name: "TENSION LIGNE", figure: number(u), unit: "V", color: sound ? text : amber)
        // The voltage is the line's, read at the shoes: it is there before the breakers are closed.
        if d.breakersOpen {
            c.text("DISJ. OUVERTS", at: CGPoint(x: x + 46, y: 134 + 18), font: legend(10), color: Canvas.color(amber), align: .left, tracking: 1.2)
        }
        c.fillRect(bar, Canvas.color(track), radius: 4)
        let scale = { (volts: Float) in bar.minX + bar.width * CGFloat(min(max((volts - 500) / 400, 0), 1)) }
        c.fillRect(CGRect(x: bar.minX, y: bar.minY, width: max(4, scale(u) - bar.minX), height: bar.height), Canvas.color(sound ? green : amber), radius: 4)
        let nominal = scale(Float(Rame.lineVoltage))
        c.line(from: CGPoint(x: nominal, y: bar.minY - 3), to: CGPoint(x: nominal, y: bar.maxY + 3), Canvas.color(text), width: 1.5)
        for mark in [500, 750, 900] {
            c.text("\(mark)", at: CGPoint(x: scale(Float(mark)), y: bar.maxY + 12), font: legend(9), color: Canvas.color(faint),
                   align: mark == 500 ? .left : (mark == 900 ? .right : .center))
        }
    }
}
