//
//  Signage.swift
//  Cabine
//
//  Everything with lettering on it in the world: station name plates, way-out signs, posters for
//  invented businesses, lineside speed boards and signal number plates. All drawn at launch.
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

    /// Line roundel with the line number.
    func lineBadge(color: UInt32) -> TextureID {
        register(textures.make(width: 256, height: 256, label: "badge") { c in
            c.fill(Canvas.gray(0.96))
            c.fillCircle(center: CGPoint(x: 128, y: 128), radius: 104, Canvas.color(color))
            c.text(Line.designation, at: CGPoint(x: 128, y: 130), font: Canvas.font("AvenirNext-Bold", 124), color: Canvas.gray(1))
        })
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

    /// Hectometre post plate.
    func distancePlate(_ hectometres: Int) -> TextureID {
        register(textures.make(width: 128, height: 128, mipmapped: true, label: "pk.\(hectometres)") { c in
            c.fill(Canvas.gray(0.9))
            c.text("\(hectometres)", at: CGPoint(x: 64, y: 66), font: Canvas.font("DINCondensed-Bold", 86), color: Canvas.gray(0.05), maxWidth: 108)
        })
    }

    // MARK: Posters

    /// A set of posters for invented shows, shops and drinks.
    func posters() -> [TextureID] {
        let w = 1024, h = 640
        let size = CGSize(width: w, height: h)
        var out: [TextureID] = []

        func poster(_ label: String, _ draw: @escaping (Canvas) -> Void) {
            out.append(register(textures.make(width: w, height: h, label: "poster.\(label)") { c in
                draw(c)
                // Paper edge
                c.strokeRect(CGRect(origin: .zero, size: size).insetBy(dx: 5, dy: 5), Canvas.gray(0.97), width: 10)
            }))
        }

        poster("cafe") { c in
            c.linearGradient(CGRect(origin: .zero, size: size), top: Canvas.color(0x0C1B3D), bottom: Canvas.color(0x1F2F6B))
            c.fillCircle(center: CGPoint(x: 770, y: 240), radius: 170, Canvas.color(0xF6D36B))
            c.fillCircle(center: CGPoint(x: 700, y: 200), radius: 150, Canvas.color(0x13224F))
            for i in 0..<40 {
                var r = SeededRandom(UInt64(i) &* 977)
                c.fillCircle(center: CGPoint(x: CGFloat(r.range(30, 990)), y: CGFloat(r.range(30, 380))), radius: CGFloat(r.range(1.5, 4)), Canvas.gray(1, alpha: 0.8))
            }
            c.text("CAFÉ MINUIT", at: CGPoint(x: 70, y: 430), font: Canvas.font("Futura-Bold", 104), color: Canvas.color(0xF6D36B), align: .left, tracking: 2)
            c.text("ouvert jusqu'au dernier métro", at: CGPoint(x: 74, y: 530), font: Canvas.font("AvenirNext-Medium", 46), color: Canvas.gray(0.95), align: .left)
        }

        poster("theatre") { c in
            c.fill(Canvas.color(0xB3261E))
            for i in 0..<9 {
                c.fillRect(CGRect(x: CGFloat(i) * 120 - 20, y: 0, width: 46, height: 640), Canvas.color(0x8E1B15))
            }
            c.fillRect(CGRect(x: 60, y: 70, width: 904, height: 300), Canvas.gray(0.97))
            c.text("THÉÂTRE", at: CGPoint(x: 512, y: 150), font: Canvas.font("Didot-Bold", 130), color: Canvas.color(0xB3261E), tracking: 10)
            c.text("DU LEVANT", at: CGPoint(x: 512, y: 285), font: Canvas.font("Didot-Bold", 110), color: Canvas.gray(0.08), tracking: 10)
            c.text("SAISON 26 · 27", at: CGPoint(x: 512, y: 455), font: Canvas.font("AvenirNext-Bold", 70), color: Canvas.gray(0.97), tracking: 12)
            c.text("abonnez-vous dès maintenant", at: CGPoint(x: 512, y: 548), font: Canvas.font("AvenirNext-Regular", 42), color: Canvas.gray(0.97, alpha: 0.9))
        }

        poster("expo") { c in
            c.linearGradient(CGRect(origin: .zero, size: size), top: Canvas.color(0xF28B30), bottom: Canvas.color(0x5B2A86))
            for i in 0..<9 {
                c.strokeCircle(center: CGPoint(x: 230, y: 330), radius: CGFloat(40 + i * 46), Canvas.gray(1, alpha: 0.55 - CGFloat(i) * 0.05), width: 12)
            }
            c.text("LUMIÈRES", at: CGPoint(x: 960, y: 210), font: Canvas.font("Futura-Bold", 124), color: Canvas.gray(1), align: .right, tracking: 4)
            c.text("l'exposition", at: CGPoint(x: 960, y: 330), font: Canvas.font("AvenirNext-MediumItalic", 60), color: Canvas.gray(1), align: .right)
            c.text("HALLE AUX BLÉS", at: CGPoint(x: 960, y: 470), font: Canvas.font("AvenirNext-Bold", 54), color: Canvas.color(0xFFE28A), align: .right, tracking: 6)
            c.text("jusqu'au 30 mars", at: CGPoint(x: 960, y: 545), font: Canvas.font("AvenirNext-Regular", 40), color: Canvas.gray(1, alpha: 0.9), align: .right)
        }

        poster("velo") { c in
            c.fill(Canvas.color(0x1E7A4F))
            c.strokeCircle(center: CGPoint(x: 250, y: 400), radius: 150, Canvas.gray(0.97), width: 20)
            c.strokeCircle(center: CGPoint(x: 600, y: 400), radius: 150, Canvas.gray(0.97), width: 20)
            c.line(from: CGPoint(x: 250, y: 400), to: CGPoint(x: 400, y: 220), Canvas.color(0xF2C200), width: 18, cap: .round)
            c.line(from: CGPoint(x: 400, y: 220), to: CGPoint(x: 600, y: 400), Canvas.color(0xF2C200), width: 18, cap: .round)
            c.line(from: CGPoint(x: 250, y: 400), to: CGPoint(x: 440, y: 400), Canvas.color(0xF2C200), width: 18, cap: .round)
            c.line(from: CGPoint(x: 440, y: 400), to: CGPoint(x: 400, y: 220), Canvas.color(0xF2C200), width: 18, cap: .round)
            c.text("VÉLO", at: CGPoint(x: 980, y: 150), font: Canvas.font("Futura-Bold", 150), color: Canvas.gray(0.97), align: .right)
            c.text("PARC", at: CGPoint(x: 980, y: 290), font: Canvas.font("Futura-Bold", 150), color: Canvas.color(0xF2C200), align: .right)
            c.text("la ville à votre rythme", at: CGPoint(x: 980, y: 560), font: Canvas.font("AvenirNext-Medium", 44), color: Canvas.gray(0.97), align: .right)
        }

        poster("soda") { c in
            c.fill(Canvas.color(0xF39A1E))
            for i in 0..<70 {
                var r = SeededRandom(UInt64(i) &* 131 &+ 7)
                let rad = CGFloat(r.range(8, 46))
                c.strokeCircle(center: CGPoint(x: CGFloat(r.range(0, 1024)), y: CGFloat(r.range(0, 640))), radius: rad, Canvas.gray(1, alpha: 0.45), width: 5)
            }
            c.fillRect(CGRect(x: 0, y: 210, width: 1024, height: 230), Canvas.color(0xD9480F))
            c.text("ORANGINE", at: CGPoint(x: 512, y: 322), font: Canvas.font("Futura-Bold", 170), color: Canvas.gray(1), tracking: 6, maxWidth: 940)
            c.text("la boisson qui pétille", at: CGPoint(x: 512, y: 530), font: Canvas.font("AvenirNext-DemiBoldItalic", 58), color: Canvas.color(0x7A2706))
        }

        poster("librairie") { c in
            c.fill(Canvas.color(0xEFE6D2))
            let spines: [UInt32] = [0x7B2D26, 0x1F4E79, 0x2E6B4F, 0xC98B3A, 0x4A3F6B, 0x9B3B5A, 0x35505E, 0xB5562B]
            var x: CGFloat = 70
            for (i, col) in spines.enumerated() {
                let wd: CGFloat = 46 + CGFloat((i * 37) % 30)
                let ht: CGFloat = 250 + CGFloat((i * 53) % 90)
                c.fillRect(CGRect(x: x, y: 560 - ht, width: wd, height: ht), Canvas.color(col))
                c.fillRect(CGRect(x: x + 8, y: 560 - ht + 26, width: wd - 16, height: 8), Canvas.gray(1, alpha: 0.6))
                x += wd + 6
            }
            c.fillRect(CGRect(x: 50, y: 560, width: 520, height: 14), Canvas.gray(0.2))
            c.text("LIBRAIRIE", at: CGPoint(x: 975, y: 170), font: Canvas.font("Didot-Bold", 92), color: Canvas.gray(0.1), align: .right, tracking: 4)
            c.text("des Messageries", at: CGPoint(x: 975, y: 280), font: Canvas.font("Didot-Italic", 74), color: Canvas.color(0x7B2D26), align: .right)
            c.text("neuf · occasion · presse", at: CGPoint(x: 975, y: 420), font: Canvas.font("AvenirNext-Medium", 40), color: Canvas.gray(0.2), align: .right)
            c.text("12, cour des Messageries", at: CGPoint(x: 975, y: 490), font: Canvas.font("AvenirNext-Regular", 36), color: Canvas.gray(0.3), align: .right)
        }

        poster("radio") { c in
            c.fill(Canvas.color(0x2B1B4D))
            for i in 0..<14 {
                let y = CGFloat(120 + i * 30)
                c.ctx.setStrokeColor(Canvas.color(0xE84A8A, alpha: 0.25 + CGFloat(i) * 0.05))
                c.ctx.setLineWidth(7)
                c.ctx.move(to: CGPoint(x: 0, y: y))
                var px: CGFloat = 0
                while px <= 1024 {
                    c.ctx.addLine(to: CGPoint(x: px, y: y + sin(px / 70 + CGFloat(i) * 0.6) * (10 + CGFloat(i) * 3)))
                    px += 16
                }
                c.ctx.strokePath()
            }
            c.text("ONDE 21", at: CGPoint(x: 512, y: 250), font: Canvas.font("Futura-Bold", 180), color: Canvas.gray(1), tracking: 8, maxWidth: 930)
            c.text("la radio qui vous accompagne", at: CGPoint(x: 512, y: 560), font: Canvas.font("AvenirNext-Medium", 48), color: Canvas.color(0xF7C6DC))
        }

        poster("marche") { c in
            c.fill(Canvas.color(0x146C7A))
            for i in 0..<8 {
                c.fillRect(CGRect(x: CGFloat(i) * 128, y: 0, width: 64, height: 150), Canvas.color(0xF4EBD0))
            }
            c.ctx.setFillColor(Canvas.color(0xF4EBD0))
            for i in 0..<16 {
                c.ctx.fillEllipse(in: CGRect(x: CGFloat(i) * 64, y: 118, width: 64, height: 64))
            }
            c.text("MARCHÉ VIEUX", at: CGPoint(x: 512, y: 330), font: Canvas.font("Futura-Bold", 118), color: Canvas.color(0xF4EBD0), tracking: 4, maxWidth: 940)
            c.text("fruits · fleurs · fromages", at: CGPoint(x: 512, y: 450), font: Canvas.font("AvenirNext-DemiBold", 52), color: Canvas.color(0xFFD166))
            c.text("tous les dimanches, place de l'Horloge", at: CGPoint(x: 512, y: 548), font: Canvas.font("AvenirNext-Regular", 40), color: Canvas.gray(1, alpha: 0.92))
        }

        return out
    }
}
