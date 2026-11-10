//
//  IconMaker.swift
//  Cabine
//
//  Development aid: `Cabine --make-icon <AppIcon.appiconset>` draws the app icon at every required size.
//  The artwork is code, like everything else in the project.
//

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum IconMaker {
    private static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// Draws the icon into a 1024-point square (origin top-left).
    private static func draw(_ ctx: CGContext) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

        // Soft drop shadow under the plate
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.45))
        ctx.addPath(shape)
        ctx.setFillColor(color(0x0A0B0E))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()

        // Tunnel darkness
        let vanishing = CGPoint(x: 512, y: 470)
        if let g = CGGradient(colorsSpace: space, colors: [color(0x3B3A36), color(0x15161A), color(0x050608)] as CFArray, locations: [0, 0.45, 1]) {
            ctx.drawRadialGradient(g, startCenter: vanishing, startRadius: 0, endCenter: vanishing, endRadius: 640, options: [.drawsAfterEndLocation])
        }

        // Vault rings receding towards the vanishing point
        func vault(scale s: CGFloat) -> CGPath {
            let half = 400 * s, floor = vanishing.y + 330 * s, spring = vanishing.y - 40 * s, rise = 270 * s
            let p = CGMutablePath()
            p.move(to: CGPoint(x: vanishing.x - half, y: floor))
            p.addLine(to: CGPoint(x: vanishing.x - half, y: spring))
            p.addCurve(to: CGPoint(x: vanishing.x + half, y: spring),
                       control1: CGPoint(x: vanishing.x - half, y: spring - rise * 1.33),
                       control2: CGPoint(x: vanishing.x + half, y: spring - rise * 1.33))
            p.addLine(to: CGPoint(x: vanishing.x + half, y: floor))
            return p
        }
        var s: CGFloat = 1.25
        var ringIndex = 0
        while s > 0.05 {
            ctx.addPath(vault(scale: s))
            ctx.setStrokeColor(color(0xCFC6B4, 0.10 + 0.5 * (1 - min(s, 1))))
            ctx.setLineWidth(max(1.5, 16 * s))
            ctx.strokePath()
            // Tunnel lamps on alternating walls
            if ringIndex > 0 && ringIndex < 7 {
                let side: CGFloat = ringIndex % 2 == 0 ? -1 : 1
                let p = CGPoint(x: vanishing.x + side * 400 * s * 0.93, y: vanishing.y - 60 * s)
                if let glow = CGGradient(colorsSpace: space, colors: [color(0xFFF3D6, 0.95), color(0xFFD9A0, 0.25), color(0xFFD9A0, 0)] as CFArray, locations: [0, 0.3, 1]) {
                    ctx.drawRadialGradient(glow, startCenter: p, startRadius: 0, endCenter: p, endRadius: 70 * s + 8, options: [])
                }
            }
            s *= 0.66
            ringIndex += 1
        }

        // A lit station far ahead
        if let glow = CGGradient(colorsSpace: space, colors: [color(0xFFF7E8, 1), color(0xFFE2B0, 0.5), color(0xFFE2B0, 0)] as CFArray, locations: [0, 0.35, 1]) {
            ctx.drawRadialGradient(glow, startCenter: vanishing, startRadius: 0, endCenter: vanishing, endRadius: 78, options: [])
        }

        // Track: sleepers and two rails
        let floorY: CGFloat = vanishing.y + 330 * 1.25
        for i in 0..<14 {
            let t = pow(0.74, CGFloat(i))
            let y = vanishing.y + (floorY - vanishing.y) * t * 0.8
            let half = 150 * t * 1.25
            ctx.setStrokeColor(color(0x8E8676, 0.25 + 0.35 * t))
            ctx.setLineWidth(max(1, 16 * t))
            ctx.move(to: CGPoint(x: vanishing.x - half, y: y))
            ctx.addLine(to: CGPoint(x: vanishing.x + half, y: y))
            ctx.strokePath()
        }
        for side in [CGFloat(-1), 1] {
            ctx.setStrokeColor(color(0xE8E4DA, 0.95))
            ctx.setLineWidth(9)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: vanishing.x + side * 4, y: vanishing.y + 6))
            ctx.addLine(to: CGPoint(x: vanishing.x + side * 150, y: floorY))
            ctx.strokePath()
        }

        // Signal showing clear on the right-hand wall
        let signal = CGPoint(x: 706, y: 430)
        ctx.setFillColor(color(0x08090B))
        ctx.addPath(CGPath(roundedRect: CGRect(x: signal.x - 30, y: signal.y - 74, width: 60, height: 148), cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(color(0x3A0A08))
        ctx.fillEllipse(in: CGRect(x: signal.x - 15, y: signal.y + 25, width: 30, height: 30))
        ctx.setFillColor(color(0x3A2A06))
        ctx.fillEllipse(in: CGRect(x: signal.x - 15, y: signal.y - 15, width: 30, height: 30))
        let green = CGPoint(x: signal.x, y: signal.y - 40)
        if let glow = CGGradient(colorsSpace: space, colors: [color(0xC9FFD9, 1), color(0x25E06A, 0.85), color(0x25E06A, 0)] as CFArray, locations: [0, 0.22, 1]) {
            ctx.drawRadialGradient(glow, startCenter: green, startRadius: 0, endCenter: green, endRadius: 78, options: [])
        }

        // The desk: a dark cowl with a speedometer
        let desk = CGMutablePath()
        desk.move(to: CGPoint(x: 100, y: 924))
        desk.addLine(to: CGPoint(x: 100, y: 742))
        desk.addCurve(to: CGPoint(x: 924, y: 742), control1: CGPoint(x: 330, y: 672), control2: CGPoint(x: 694, y: 672))
        desk.addLine(to: CGPoint(x: 924, y: 924))
        desk.closeSubpath()
        ctx.addPath(desk)
        ctx.setFillColor(color(0x101114))
        ctx.fillPath()
        ctx.addPath(desk)
        ctx.setStrokeColor(color(0xFFFFFF, 0.10))
        ctx.setLineWidth(3)
        ctx.strokePath()

        let dial = CGPoint(x: 512, y: 782)
        let radius: CGFloat = 112
        ctx.setFillColor(color(0x050506))
        ctx.fillEllipse(in: CGRect(x: dial.x - radius - 14, y: dial.y - radius - 14, width: (radius + 14) * 2, height: (radius + 14) * 2))
        ctx.setStrokeColor(color(0xBFC3C9, 0.9))
        ctx.setLineWidth(7)
        ctx.strokeEllipse(in: CGRect(x: dial.x - radius - 10, y: dial.y - radius - 10, width: (radius + 10) * 2, height: (radius + 10) * 2))
        for i in 0...10 {
            let a = (-135 + 27 * CGFloat(i)) * .pi / 180
            let major = i % 5 == 0
            let r0 = radius - (major ? 30 : 19), r1 = radius - 6
            ctx.setStrokeColor(i >= 8 ? color(0xE4572E) : color(0xF2F2F0))
            ctx.setLineWidth(major ? 9 : 5.5)
            ctx.setLineCap(.butt)
            ctx.move(to: CGPoint(x: dial.x + r0 * sin(a), y: dial.y - r0 * cos(a)))
            ctx.addLine(to: CGPoint(x: dial.x + r1 * sin(a), y: dial.y - r1 * cos(a)))
            ctx.strokePath()
        }
        let needle: CGFloat = 38 * .pi / 180
        ctx.setStrokeColor(color(0xE4572E))
        ctx.setLineWidth(11)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: dial.x - 22 * sin(needle), y: dial.y + 22 * cos(needle)))
        ctx.addLine(to: CGPoint(x: dial.x + (radius - 24) * sin(needle), y: dial.y - (radius - 24) * cos(needle)))
        ctx.strokePath()
        ctx.setFillColor(color(0x1B1C20))
        ctx.fillEllipse(in: CGRect(x: dial.x - 19, y: dial.y - 19, width: 38, height: 38))
        ctx.restoreGState()

        // Edge highlight
        ctx.addPath(CGPath(roundedRect: plate.insetBy(dx: 2, dy: 2), cornerWidth: 184, cornerHeight: 184, transform: nil))
        ctx.setStrokeColor(color(0xFFFFFF, 0.14))
        ctx.setLineWidth(4)
        ctx.strokePath()
    }

    private static func render(size: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: 0, y: CGFloat(size))
        ctx.scaleBy(x: CGFloat(size) / 1024, y: -CGFloat(size) / 1024)
        draw(ctx)
        return ctx.makeImage()
    }

    static func run(directory: String) -> Int32 {
        let entries: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
        var images: [String] = []
        for entry in entries {
            let pixels = entry.points * entry.scale
            let name = "icon_\(entry.points)x\(entry.points)\(entry.scale == 2 ? "@2x" : "").png"
            guard let image = render(size: pixels),
                  let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: directory).appendingPathComponent(name) as CFURL,
                                                             UTType.png.identifier as CFString, 1, nil) else { return 1 }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { return 1 }
            images.append("    { \"filename\" : \"\(name)\", \"idiom\" : \"mac\", \"scale\" : \"\(entry.scale)x\", \"size\" : \"\(entry.points)x\(entry.points)\" }")
        }
        let json = "{\n  \"images\" : [\n\(images.joined(separator: ",\n"))\n  ],\n  \"info\" : {\n    \"author\" : \"xcode\",\n    \"version\" : 1\n  }\n}\n"
        do {
            try json.write(toFile: (directory as NSString).appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
        } catch {
            return 1
        }
        print("Wrote \(entries.count) icon images to \(directory)")
        return 0
    }
}
