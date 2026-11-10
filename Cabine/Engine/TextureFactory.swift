//
//  TextureFactory.swift
//  Cabine
//
//  Signage, dial faces, faceplates and screens are drawn with Core Graphics / Core Text and uploaded as
//  textures. Drawing closures use a top-left origin with y pointing down, in pixels.
//

import Foundation
import CoreGraphics
import CoreText
import Metal

enum TextAlign { case left, center, right }

/// Small Core Graphics helper bound to a flipped (top-left origin) bitmap context.
struct Canvas {
    let ctx: CGContext
    let size: CGSize

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func gray(_ white: CGFloat, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: white, green: white, blue: white, alpha: alpha)
    }

    static func font(_ name: String, _ size: CGFloat) -> CTFont {
        CTFontCreateWithName(name as CFString, size, nil)
    }

    func fill(_ color: CGColor) {
        ctx.setFillColor(color)
        ctx.fill(CGRect(origin: .zero, size: size))
    }

    func fillRect(_ rect: CGRect, _ color: CGColor, radius: CGFloat = 0) {
        ctx.setFillColor(color)
        if radius > 0 {
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
        } else {
            ctx.fill(rect)
        }
    }

    func strokeRect(_ rect: CGRect, _ color: CGColor, width: CGFloat, radius: CGFloat = 0) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        if radius > 0 {
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.strokePath()
        } else {
            ctx.stroke(rect)
        }
    }

    func fillCircle(center: CGPoint, radius: CGFloat, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    func strokeCircle(center: CGPoint, radius: CGFloat, _ color: CGColor, width: CGFloat) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    func line(from a: CGPoint, to b: CGPoint, _ color: CGColor, width: CGFloat, cap: CGLineCap = .butt) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.setLineCap(cap)
        ctx.move(to: a)
        ctx.addLine(to: b)
        ctx.strokePath()
    }

    /// A line through several points, drawn in one stroke so that its joints are clean.
    func polyline(_ points: [CGPoint], _ color: CGColor, width: CGFloat) {
        guard points.count > 1 else { return }
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addLines(between: points)
        ctx.strokePath()
    }

    func fillPolygon(_ points: [CGPoint], _ color: CGColor) {
        guard points.count > 2 else { return }
        ctx.setFillColor(color)
        ctx.addLines(between: points)
        ctx.closePath()
        ctx.fillPath()
    }

    /// Arc with angles in radians measured clockwise from the +x axis (because y points down).
    func arc(center: CGPoint, radius: CGFloat, from a0: CGFloat, to a1: CGFloat, _ color: CGColor, width: CGFloat) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.setLineCap(.butt)
        ctx.addArc(center: center, radius: radius, startAngle: a0, endAngle: a1, clockwise: false)
        ctx.strokePath()
    }

    func linearGradient(_ rect: CGRect, top: CGColor, bottom: CGColor) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let g = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1]) else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(g, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
        ctx.restoreGState()
    }

    func measure(_ string: String, font: CTFont, tracking: CGFloat = 0) -> CGFloat {
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTKernAttributeName: tracking]
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attrs as CFDictionary))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// Draws a single line of text. `point.y` is the vertical centre of the capital letters.
    /// When `maxWidth` is given the text is condensed horizontally to fit.
    @discardableResult
    func text(_ string: String, at point: CGPoint, font: CTFont, color: CGColor, align: TextAlign = .center,
              tracking: CGFloat = 0, maxWidth: CGFloat? = nil, rotation: CGFloat = 0) -> CGFloat {
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color, kCTKernAttributeName: tracking]
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attrs as CFDictionary))
        var width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        if tracking != 0 { width -= tracking }
        var squeeze: CGFloat = 1
        if let maxWidth, width > maxWidth, width > 0 {
            squeeze = maxWidth / width
            width = maxWidth
        }
        let capHeight = CTFontGetCapHeight(font)
        var x: CGFloat = 0
        switch align {
        case .left: x = 0
        case .center: x = -width / 2
        case .right: x = -width
        }
        ctx.saveGState()
        ctx.translateBy(x: point.x, y: point.y)
        if rotation != 0 { ctx.rotate(by: rotation) }
        ctx.translateBy(x: x, y: capHeight / 2)
        ctx.scaleBy(x: squeeze, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        return width
    }
}

extension Canvas {
    /// Bitmap context with a top-left origin, as every drawing closure expects.
    static func makeContext(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(false)
        ctx.interpolationQuality = .high
        return ctx
    }

    /// Runs a drawing into an image rather than a texture (for checking artwork without a renderer).
    static func image(width: Int, height: Int, scale: Int = 1, draw: (Canvas) -> Void) -> CGImage? {
        guard let ctx = makeContext(width: width * scale, height: height * scale) else { return nil }
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        draw(Canvas(ctx: ctx, size: CGSize(width: width, height: height)))
        return ctx.makeImage()
    }
}

@MainActor
final class TextureFactory {
    let device: MTLDevice
    let queue: MTLCommandQueue

    init(device: MTLDevice, queue: MTLCommandQueue) {
        self.device = device
        self.queue = queue
    }

    private func makeContext(width: Int, height: Int) -> CGContext? {
        Canvas.makeContext(width: width, height: height)
    }

    /// Creates an sRGB texture and fills it with the supplied drawing. With a `scale` above 1 the texture has
    /// that many pixels for every unit the drawing works in, so artwork can be sharpened without being redrawn.
    func make(width: Int, height: Int, scale: Int = 1, mipmapped: Bool = true, label: String, draw: (Canvas) -> Void) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: width * scale, height: height * scale, mipmapped: mipmapped)
        d.usage = mipmapped ? [.shaderRead, .renderTarget] : .shaderRead
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d) else { return nil }
        texture.label = label
        update(texture, scale: scale, draw: draw)
        return texture
    }

    /// Creates an sRGB texture with nothing drawn on it yet, for `update` to fill in when there is time.
    func blank(width: Int, height: Int, label: String) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: width, height: height, mipmapped: true)
        d.usage = [.shaderRead, .renderTarget]
        d.storageMode = .shared
        let texture = device.makeTexture(descriptor: d)
        texture?.label = label
        return texture
    }

    /// Redraws an existing texture (used for the cab's live displays).
    func update(_ texture: MTLTexture, scale: Int = 1, draw: (Canvas) -> Void) {
        guard let ctx = makeContext(width: texture.width, height: texture.height) else { return }
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        draw(Canvas(ctx: ctx, size: CGSize(width: texture.width / scale, height: texture.height / scale)))
        guard let data = ctx.data else { return }
        texture.replace(region: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0,
                        withBytes: data, bytesPerRow: ctx.bytesPerRow)
        if texture.mipmapLevelCount > 1, let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            cb.commit()
        }
    }
}
