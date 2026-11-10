//
//  Signage.swift
//  Cabine
//
//  Everything with lettering on it in the world but the advertising posters (`Adverts.swift`): station name
//  plates, way-out signs, next-train indicators, lineside speed boards and signal number plates.
//

import Foundation
import CoreGraphics
import CoreText
import Metal
import simd

@MainActor
struct Signage {
    let textures: TextureFactory
    let renderer: Renderer

    private func register(_ texture: MTLTexture?) -> TextureID {
        guard let texture else { return -1 }
        return renderer.registerTexture(texture)
    }

    /// Enamel-style name plate: white capitals on deep blue with a white keyline.
    func stationName(_ name: String) -> TextureID {
        register(textures.make(width: 1024, height: 208, label: "sign.\(name)") { c in
            c.fill(Canvas.color(0x0E2A6B))
            c.linearGradient(CGRect(origin: .zero, size: c.size), top: Canvas.color(0x12357F), bottom: Canvas.color(0x0B2259))
            c.strokeRect(CGRect(x: 12, y: 12, width: c.size.width - 24, height: c.size.height - 24), Canvas.gray(0.96), width: 7)
            let font = Canvas.font("GillSans-SemiBold", 104)
            c.text(name.uppercased(), at: CGPoint(x: c.size.width / 2, y: c.size.height / 2 + 2), font: font,
                   color: Canvas.gray(0.97), tracking: 5, maxWidth: c.size.width - 96)
        })
    }

    /// Internally lit way-out sign.
    func exitSign() -> TextureID {
        register(textures.make(width: 512, height: 160, label: "sign.sortie") { c in
            c.fill(Canvas.color(0x0B3FA8))
            let font = Canvas.font("AvenirNext-DemiBold", 92)
            let w = c.text("SORTIE", at: CGPoint(x: c.size.width / 2 - 44, y: c.size.height / 2), font: font, color: Canvas.gray(1), tracking: 4)
            // Arrow
            let ax = c.size.width / 2 - 44 + w / 2 + 34, ay = c.size.height / 2
            c.line(from: CGPoint(x: ax, y: ay), to: CGPoint(x: ax + 62, y: ay), Canvas.gray(1), width: 13, cap: .round)
            c.line(from: CGPoint(x: ax + 62, y: ay), to: CGPoint(x: ax + 36, y: ay - 26), Canvas.gray(1), width: 13, cap: .round)
            c.line(from: CGPoint(x: ax + 62, y: ay), to: CGPoint(x: ax + 36, y: ay + 26), Canvas.gray(1), width: 13, cap: .round)
        })
    }

    /// Hanging next-train indicator: destination and waiting times in amber.
    func nextTrainIndicator(destination: String, first: Int, second: Int) -> TextureID {
        register(textures.make(width: 768, height: 192, label: "indicator.\(destination)") { c in
            c.fill(Canvas.gray(0.015))
            let amber = Canvas.color(0xFFB000)
            let small = Canvas.font("DINCondensed-Bold", 60)
            let big = Canvas.font("DINCondensed-Bold", 120)
            c.text(destination.uppercased(), at: CGPoint(x: 28, y: 52), font: small, color: amber, align: .left, tracking: 2, maxWidth: 470)
            c.text("PROCHAINS TRAINS", at: CGPoint(x: 28, y: 138), font: Canvas.font("DINCondensed-Bold", 44), color: Canvas.color(0xFFB000, alpha: 0.6), align: .left, tracking: 2)
            c.text(String(format: "%02d", first), at: CGPoint(x: 590, y: 96), font: big, color: amber, align: .right)
            c.text(String(format: "%02d", second), at: CGPoint(x: 740, y: 96), font: big, color: amber, align: .right)
            c.text("min", at: CGPoint(x: 600, y: 164), font: Canvas.font("DINCondensed-Bold", 34), color: Canvas.color(0xFFB000, alpha: 0.6), align: .right)
        })
    }

    /// Line roundel with the line's figure, on a 256-pixel square.
    static func drawLineBadge(_ c: Canvas, line: Line) {
        c.fill(Canvas.gray(0.96))
        c.fillCircle(center: CGPoint(x: 128, y: 128), radius: 104, Canvas.color(line.colour))
        c.text(line.designation, at: CGPoint(x: 128, y: 130), font: Canvas.font("AvenirNext-Bold", 124),
               color: Canvas.color(line.textColour), maxWidth: 168)
    }

    /// Square lineside speed board. `limit` in km/h; nil draws the end-of-restriction board.
    func speedBoard(limit: Int?) -> TextureID {
        register(textures.make(width: 256, height: 256, label: "speed.\(limit ?? 0)") { c in
            if let limit {
                c.fill(Canvas.gray(0.02))
                c.strokeRect(CGRect(x: 10, y: 10, width: 236, height: 236), Canvas.gray(0.95), width: 10)
                c.text("\(limit)", at: CGPoint(x: 128, y: 130), font: Canvas.font("DINCondensed-Bold", 190), color: Canvas.gray(0.97), maxWidth: 190)
            } else {
                c.fill(Canvas.gray(0.95))
                c.strokeRect(CGRect(x: 10, y: 10, width: 236, height: 236), Canvas.gray(0.02), width: 10)
                c.line(from: CGPoint(x: 40, y: 216), to: CGPoint(x: 216, y: 40), Canvas.gray(0.02), width: 30)
            }
        })
    }

    /// Small identification plate under a signal.
    func signalPlate(_ text: String) -> TextureID {
        register(textures.make(width: 256, height: 96, label: "plate.\(text)") { c in
            c.fill(Canvas.gray(0.93))
            c.strokeRect(CGRect(x: 4, y: 4, width: 248, height: 88), Canvas.gray(0.05), width: 5)
            c.text(text, at: CGPoint(x: 128, y: 49), font: Canvas.font("DINCondensed-Bold", 70), color: Canvas.gray(0.04), tracking: 3, maxWidth: 220)
        })
    }

    /// Stop marker for the driver: a yellow board with a black bar and the train length.
    func stopMarker() -> TextureID {
        register(textures.make(width: 256, height: 256, label: "stopMarker") { c in
            c.fill(Canvas.color(0xF2C200))
            c.strokeRect(CGRect(x: 8, y: 8, width: 240, height: 240), Canvas.gray(0.03), width: 9)
            c.fillRect(CGRect(x: 34, y: 150, width: 188, height: 46), Canvas.gray(0.03))
            c.text("5 V", at: CGPoint(x: 128, y: 86), font: Canvas.font("DINCondensed-Bold", 120), color: Canvas.gray(0.03), tracking: 4)
        })
    }

    /// The label of an alarm point (avertisseur d'alarme), by which the traction current is cut.
    func alarmPlate() -> TextureID {
        register(textures.make(width: 320, height: 200, label: "plate.alarm") { c in
            c.fill(Canvas.gray(0.95))
            c.strokeRect(CGRect(x: 6, y: 6, width: 308, height: 188), Canvas.color(0xC4161C), width: 8)
            let font = Canvas.font("DINCondensed-Bold", 70)
            c.text("AVERTISSEUR", at: CGPoint(x: 160, y: 66), font: font, color: Canvas.color(0xC4161C), tracking: 2, maxWidth: 280)
            c.text("D'ALARME", at: CGPoint(x: 160, y: 138), font: font, color: Canvas.color(0xC4161C), tracking: 2, maxWidth: 280)
        })
    }

    /// The notice on the barrier at the end of a platform.
    func noEntrySign() -> TextureID {
        register(textures.make(width: 640, height: 470, label: "sign.noEntry") { c in
            c.fill(Canvas.gray(0.96))
            c.strokeRect(CGRect(x: 10, y: 10, width: 620, height: 450), Canvas.color(0xC4161C), width: 12)
            // No way through on foot: a walker in a red ring, struck out.
            let centre = CGPoint(x: 320, y: 132)
            c.fillCircle(center: CGPoint(x: centre.x, y: centre.y - 52), radius: 13, Canvas.gray(0.08))
            c.line(from: CGPoint(x: centre.x, y: centre.y - 36), to: CGPoint(x: centre.x - 4, y: centre.y + 14), Canvas.gray(0.08), width: 15, cap: .round)
            c.line(from: CGPoint(x: centre.x - 4, y: centre.y + 14), to: CGPoint(x: centre.x - 26, y: centre.y + 58), Canvas.gray(0.08), width: 12, cap: .round)
            c.line(from: CGPoint(x: centre.x - 4, y: centre.y + 14), to: CGPoint(x: centre.x + 22, y: centre.y + 58), Canvas.gray(0.08), width: 12, cap: .round)
            c.line(from: CGPoint(x: centre.x - 2, y: centre.y - 26), to: CGPoint(x: centre.x - 30, y: centre.y + 2), Canvas.gray(0.08), width: 10, cap: .round)
            c.line(from: CGPoint(x: centre.x - 2, y: centre.y - 26), to: CGPoint(x: centre.x + 28, y: centre.y - 8), Canvas.gray(0.08), width: 10, cap: .round)
            c.strokeCircle(center: centre, radius: 88, Canvas.color(0xC4161C), width: 20)
            c.line(from: CGPoint(x: centre.x - 62, y: centre.y - 62), to: CGPoint(x: centre.x + 62, y: centre.y + 62), Canvas.color(0xC4161C), width: 20)
            c.text("PASSAGE INTERDIT", at: CGPoint(x: 320, y: 282), font: Canvas.font("DINCondensed-Bold", 76), color: Canvas.gray(0.06), tracking: 2, maxWidth: 580)
            c.text("AU PUBLIC", at: CGPoint(x: 320, y: 348), font: Canvas.font("DINCondensed-Bold", 76), color: Canvas.gray(0.06), tracking: 2, maxWidth: 580)
            c.text("DANGER", at: CGPoint(x: 320, y: 418), font: Canvas.font("DINCondensed-Bold", 70), color: Canvas.color(0xC4161C), tracking: 8)
        })
    }

    /// Hectometre post plate.
    func distancePlate(_ hectometres: Int) -> TextureID {
        register(textures.make(width: 128, height: 128, mipmapped: true, label: "pk.\(hectometres)") { c in
            c.fill(Canvas.gray(0.9))
            c.text("\(hectometres)", at: CGPoint(x: 64, y: 66), font: Canvas.font("DINCondensed-Bold", 86), color: Canvas.gray(0.05), maxWidth: 108)
        })
    }
}
