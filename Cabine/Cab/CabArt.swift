//
//  CabArt.swift
//  Cabine
//
//  Printed and engraved artwork for the driver's desk: gauge faces, annunciator legends, engraved
//  faceplates and the background of the live displays.
//

import Foundation
import CoreGraphics
import CoreText
import Metal
import simd

/// One engraved element on a faceplate. Coordinates are metres from the plate centre, +y towards the top.
enum PlateItem {
    case text(String, at: Vec2, height: Float, align: TextAlign = .center, color: UInt32 = 0xE9E9E6)
    case line(from: Vec2, to: Vec2, width: Float = 0.0006, color: UInt32 = 0xE9E9E6)
    case arc(center: Vec2, radius: Float, fromDegrees: Float, toDegrees: Float, width: Float = 0.0006, color: UInt32 = 0xE9E9E6)
    case dot(at: Vec2, radius: Float, color: UInt32 = 0xE9E9E6)
    case rect(center: Vec2, size: Vec2, radius: Float = 0, fill: UInt32)
    case frame(center: Vec2, size: Vec2, radius: Float = 0.002, width: Float = 0.0005, color: UInt32 = 0xE9E9E6)
}

/// Gauge scale definitions shared by the artwork and the needle animation.
enum GaugeScale {
    /// Needle angle in radians, clockwise from 12 o'clock.
    static func speed(_ kmh: Float) -> Float { radians(-135 + 270 * clamp(kmh, 0, 100) / 100) }
    static func pressure(_ bar: Float) -> Float { radians(-135 + 270 * clamp(bar, 0, 10) / 10) }
    static func current(_ amps: Float) -> Float { radians(120 * clamp(amps, -1000, 1000) / 1000) }
}

@MainActor
struct CabArt {
    let textures: TextureFactory
    let renderer: Renderer

    static let plateBackground: UInt32 = 0x3A3B3D
    static let engraving = "DINAlternate-Bold"
    static let condensed = "DINCondensed-Bold"

    private func register(_ texture: MTLTexture?) -> TextureID {
        guard let texture else { return -1 }
        return renderer.registerTexture(texture)
    }

    nonisolated private static func polar(_ c: CGPoint, _ r: CGFloat, _ clockwiseFromUp: CGFloat) -> CGPoint {
        CGPoint(x: c.x + r * sin(clockwiseFromUp), y: c.y - r * cos(clockwiseFromUp))
    }

    // MARK: Gauge faces

    func speedometerDial() -> TextureID {
        register(textures.make(width: 1024, height: 1024, label: "dial.speed") { c in
            let center = CGPoint(x: 512, y: 512), R: CGFloat = 500
            c.fill(Canvas.gray(0.0))
            c.fillCircle(center: center, radius: R, Canvas.color(0x0C0D0E))
            // Restricted band above line speed
            let a70 = CGFloat(GaugeScale.speed(70)), a100 = CGFloat(GaugeScale.speed(100))
            c.arc(center: center, radius: R - 26, from: a70 - .pi / 2, to: a100 - .pi / 2, Canvas.color(0xC8281E), width: 20)
            for v in stride(from: 0, through: 100, by: 2) {
                let a = CGFloat(GaugeScale.speed(Float(v)))
                let major = v % 10 == 0, mid = v % 10 == 5 || v % 5 == 0
                let len: CGFloat = major ? 74 : (mid ? 50 : 30)
                let width: CGFloat = major ? 13 : (mid ? 7 : 4.5)
                c.line(from: CabArt.polar(center, R - 14, a), to: CabArt.polar(center, R - 14 - len, a), Canvas.gray(0.96), width: width)
            }
            let numerals = Canvas.font(CabArt.engraving, 96)
            for v in stride(from: 0, through: 100, by: 10) {
                let a = CGFloat(GaugeScale.speed(Float(v)))
                c.text("\(v)", at: CabArt.polar(center, R - 150, a), font: numerals, color: Canvas.gray(0.97))
            }
            c.text("km/h", at: CGPoint(x: 512, y: 700), font: Canvas.font(CabArt.engraving, 62), color: Canvas.gray(0.8))
            c.text("VITESSE", at: CGPoint(x: 512, y: 330), font: Canvas.font(CabArt.condensed, 44), color: Canvas.gray(0.55), tracking: 6)
            c.fillCircle(center: center, radius: 60, Canvas.color(0x050505))
        })
    }

    func pressureDial() -> TextureID {
        register(textures.make(width: 512, height: 512, scale: 2, label: "dial.pressure") { c in
            let center = CGPoint(x: 256, y: 256), R: CGFloat = 250
            c.fill(Canvas.gray(0))
            c.fillCircle(center: center, radius: R, Canvas.color(0x0C0D0E))
            let a7 = CGFloat(GaugeScale.pressure(7)), a9 = CGFloat(GaugeScale.pressure(9))
            c.arc(center: center, radius: R - 16, from: a7 - .pi / 2, to: a9 - .pi / 2, Canvas.color(0x2E9E4F), width: 12)
            for i in 0...50 {
                let bar = Float(i) * 0.2
                let a = CGFloat(GaugeScale.pressure(bar))
                let major = i % 5 == 0
                c.line(from: CabArt.polar(center, R - 8, a), to: CabArt.polar(center, R - 8 - (major ? 40 : 20), a), Canvas.gray(0.96), width: major ? 7 : 2.6)
            }
            let numerals = Canvas.font(CabArt.engraving, 54)
            for v in stride(from: 0, through: 10, by: 2) {
                c.text("\(v)", at: CabArt.polar(center, R - 86, CGFloat(GaugeScale.pressure(Float(v)))), font: numerals, color: Canvas.gray(0.97))
            }
            c.text("bar", at: CGPoint(x: 256, y: 352), font: Canvas.font(CabArt.engraving, 38), color: Canvas.gray(0.8))
            c.text("CP", at: CGPoint(x: 206, y: 176), font: Canvas.font(CabArt.condensed, 40), color: Canvas.color(0xE0452F))
            c.text("CF", at: CGPoint(x: 306, y: 176), font: Canvas.font(CabArt.condensed, 40), color: Canvas.gray(0.95))
            c.fillCircle(center: center, radius: 34, Canvas.color(0x050505))
        })
    }

    func ammeterDial() -> TextureID {
        register(textures.make(width: 512, height: 512, scale: 2, label: "dial.current") { c in
            let center = CGPoint(x: 256, y: 256), R: CGFloat = 250
            c.fill(Canvas.gray(0))
            c.fillCircle(center: center, radius: R, Canvas.color(0x0C0D0E))
            let a0 = CGFloat(GaugeScale.current(0)), aMin = CGFloat(GaugeScale.current(-1000))
            c.arc(center: center, radius: R - 16, from: aMin - .pi / 2, to: a0 - .pi / 2, Canvas.color(0x2E9E4F), width: 12)
            for i in -10...10 {
                let a = CGFloat(GaugeScale.current(Float(i) * 100))
                let major = i % 5 == 0
                c.line(from: CabArt.polar(center, R - 8, a), to: CabArt.polar(center, R - 8 - (major ? 40 : 22), a), Canvas.gray(0.96), width: major ? 7 : 3)
            }
            let numerals = Canvas.font(CabArt.engraving, 50)
            for v in [-10, -5, 0, 5, 10] {
                c.text("\(abs(v))", at: CabArt.polar(center, R - 88, CGFloat(GaugeScale.current(Float(v) * 100))), font: numerals, color: Canvas.gray(0.97))
            }
            c.text("A ×100", at: CGPoint(x: 256, y: 350), font: Canvas.font(CabArt.engraving, 34), color: Canvas.gray(0.8))
            c.text("FREIN", at: CGPoint(x: 150, y: 420), font: Canvas.font(CabArt.condensed, 30), color: Canvas.color(0x49C06C), tracking: 2)
            c.text("TRACTION", at: CGPoint(x: 362, y: 420), font: Canvas.font(CabArt.condensed, 30), color: Canvas.gray(0.85), tracking: 2)
            c.fillCircle(center: center, radius: 34, Canvas.color(0x050505))
        })
    }

    /// Row of lamp lenses: black legends on white, tinted by each lamp's own emissive colour.
    /// - Parameter cellAspect: width over height of one lens, so that its legend is drawn in proportion.
    func annunciatorStrip(_ legends: [String], cellAspect: Float) -> TextureID {
        let height = 112, cell = Int((Float(height) * cellAspect).rounded())
        return register(textures.make(width: cell * legends.count, height: height, label: "annunciator") { c in
            c.fill(Canvas.gray(1))
            let font = Canvas.font(CabArt.condensed, 62)
            for (i, legend) in legends.enumerated() {
                let x = CGFloat(i * cell)
                c.text(legend, at: CGPoint(x: x + CGFloat(cell) / 2, y: CGFloat(height) / 2 + 2), font: font, color: Canvas.gray(0.02),
                       tracking: 3, maxWidth: CGFloat(cell) - 36)
            }
        })
    }

    // MARK: Faceplates

    /// Engraved plate. `size` in metres; the texture is drawn at `pixelsPerMetre`.
    func faceplate(size: Vec2, items: [PlateItem], background: UInt32 = CabArt.plateBackground, pixelsPerMetre: Float = 2600, label: String) -> TextureID {
        let pixels = CabArt.platePixels(size: size, pixelsPerMetre: pixelsPerMetre)
        return register(textures.make(width: pixels.width, height: pixels.height, label: "plate.\(label)") { c in
            CabArt.drawPlate(c, size: size, items: items, background: background, pixelsPerMetre: pixelsPerMetre)
        })
    }

    /// The plate that carries the number of the leading car, over the windscreen. Its lettering changes with
    /// the set that works the service, so the texture is kept to be drawn again (`drawCarNumber`).
    static let carNumberPlate = (size: Vec2(0.19, 0.05), pixelsPerMetre: Float(3200))

    func carNumberTexture() -> (TextureID, MTLTexture?) {
        let plate = CabArt.carNumberPlate
        let pixels = CabArt.platePixels(size: plate.size, pixelsPerMetre: plate.pixelsPerMetre)
        let texture = textures.make(width: pixels.width, height: pixels.height, label: "plate.carNumber") { CabArt.drawCarNumber($0, "") }
        return (register(texture), texture)
    }

    static func drawCarNumber(_ c: Canvas, _ number: String) {
        drawPlate(c, size: carNumberPlate.size, items: [.text(number, at: .zero, height: 0.02)], background: 0x101113,
                  pixelsPerMetre: carNumberPlate.pixelsPerMetre)
    }

    private static func platePixels(size: Vec2, pixelsPerMetre: Float) -> (width: Int, height: Int) {
        (max(32, Int((size.x * pixelsPerMetre).rounded())), max(32, Int((size.y * pixelsPerMetre).rounded())))
    }

    /// Draws a plate's engraving into a canvas of the plate's size in pixels.
    private static func drawPlate(_ c: Canvas, size: Vec2, items: [PlateItem], background: UInt32, pixelsPerMetre: Float) {
        let ppm = CGFloat(pixelsPerMetre)
        func pt(_ p: Vec2) -> CGPoint { CGPoint(x: (CGFloat(p.x) + CGFloat(size.x) / 2) * ppm, y: (CGFloat(size.y) / 2 - CGFloat(p.y)) * ppm) }
        c.fill(Canvas.color(background))
        for item in items {
            switch item {
            case let .text(string, at, height, align, color):
                // Cap height in metres → font size (DIN caps are about 0.71 em).
                let font = Canvas.font(CabArt.engraving, CGFloat(height) * ppm / 0.71)
                c.text(string, at: pt(at), font: font, color: Canvas.color(color), align: align, tracking: CGFloat(height) * ppm * 0.08)
            case let .line(from, to, width, color):
                c.line(from: pt(from), to: pt(to), Canvas.color(color), width: CGFloat(width) * ppm, cap: .round)
            case let .arc(center, radius, fromDegrees, toDegrees, width, color):
                // Angles clockwise from 12 o'clock.
                c.arc(center: pt(center), radius: CGFloat(radius) * ppm, from: CGFloat(radians(fromDegrees)) - .pi / 2,
                      to: CGFloat(radians(toDegrees)) - .pi / 2, Canvas.color(color), width: CGFloat(width) * ppm)
            case let .dot(at, radius, color):
                c.fillCircle(center: pt(at), radius: CGFloat(radius) * ppm, Canvas.color(color))
            case let .rect(center, rsize, radius, fill):
                let o = pt(center)
                let rw = CGFloat(rsize.x) * ppm, rh = CGFloat(rsize.y) * ppm
                c.fillRect(CGRect(x: o.x - rw / 2, y: o.y - rh / 2, width: rw, height: rh), Canvas.color(fill), radius: CGFloat(radius) * ppm)
            case let .frame(center, rsize, radius, width, color):
                let o = pt(center)
                let rw = CGFloat(rsize.x) * ppm, rh = CGFloat(rsize.y) * ppm
                c.strokeRect(CGRect(x: o.x - rw / 2, y: o.y - rh / 2, width: rw, height: rh), Canvas.color(color), width: CGFloat(width) * ppm, radius: CGFloat(radius) * ppm)
            }
        }
    }

    /// Yellow emergency-stop collar with the legend around the button.
    func emergencyRing() -> TextureID {
        register(textures.make(width: 512, height: 512, label: "emergency") { c in
            c.fill(Canvas.color(0xF2C200))
            let center = CGPoint(x: 256, y: 256)
            c.strokeCircle(center: center, radius: 246, Canvas.gray(0.03), width: 8)
            let font = Canvas.font(CabArt.engraving, 46)
            func ring(_ string: String, radius: CGFloat, startAngle: CGFloat, clockwise: Bool) {
                let chars = Array(string)
                let stepAngle: CGFloat = 0.172
                let total = stepAngle * CGFloat(chars.count - 1)
                for (i, ch) in chars.enumerated() {
                    let offset = CGFloat(i) * stepAngle - total / 2
                    let a = clockwise ? startAngle + offset : startAngle - offset
                    let p = CabArt.polar(center, radius, a)
                    c.text(String(ch), at: p, font: font, color: Canvas.gray(0.03), rotation: clockwise ? a : a + .pi)
                }
            }
            ring("ARRÊT", radius: 196, startAngle: 0, clockwise: true)
            ring("D'URGENCE", radius: 196, startAngle: .pi, clockwise: false)
        })
    }

    /// Creates an empty display texture that the cab redraws at runtime.
    func makeScreen(width: Int, height: Int, scale: Int, label: String) -> (TextureID, MTLTexture?) {
        let texture = textures.make(width: width, height: height, scale: scale, mipmapped: true, label: label) { c in
            c.fill(Canvas.gray(0.01))
        }
        return (register(texture), texture)
    }
}
