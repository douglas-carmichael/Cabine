//
//  Adverts.swift
//  Cabine
//
//  The posters in the stations' advertising bays. Eight are drawn by hand; the rest come from a table of
//  campaigns, each a few words, a layout, a motif and three colours. Every name on them is invented: none is
//  meant to be a real business, show or product.
//
//  Which posters a station carries is drawn by lot when the line is loaded (`plan(station:seed:)`).
//

import Foundation
import CoreGraphics
import CoreText

/// One advertising campaign: what it says, and how it is laid out and coloured.
struct Advert: Sendable {
    /// Where the picture and the words go.
    enum Layout: Sendable {
        /// The picture down one side on the accent colour, the words down the other.
        case artLeft, artRight
        /// A band of the accent colour across the middle with the name on it, over a faint pattern.
        case band
        /// A panel of paper with the name on it, on a patterned ground of the accent colour.
        case panel
        /// The picture over the top two thirds, the words along the bottom.
        case footer
        /// Words only, large, beside a rule of the accent colour; the picture small in a corner.
        case type
    }

    enum Motif: Sendable {
        case none, moon, rings, bicycle, bubbles, books, waves, awning, sea, peaks, skyline, cup, leaves, notes, beams, mosaic,
             burst, plane, glasses, clock, umbrella, drop, tree, speech, fish, dots, stripes, rays, flower, gears
    }

    var name: String
    /// The second line of the name, or a line over it, according to the layout.
    var second = ""
    var tagline: String
    var foot = ""
    var layout: Layout
    var motif: Motif
    /// Words that belong to the motif: the price in a burst, what the speech bubbles say (separated by "|").
    var mark = ""
    var ground: UInt32
    var ink: UInt32
    var accent: UInt32
    var face = "Futura-Bold"
}

enum Adverts {
    static let width = 1024, height = 640
    static var size: CGSize { CGSize(width: width, height: height) }
    /// The posters drawn by hand come first, then the campaigns.
    static let bespoke = 8
    static var count: Int { bespoke + campaigns.count }

    static let campaigns: [Advert] = [
        Advert(name: "CAP AU SUD", tagline: "le train de nuit vers la mer", foot: "départs tous les soirs · gare du Midi",
               layout: .footer, motif: .sea, ground: 0xFFF4DC, ink: 0x14325C, accent: 0xF2994A),
        Advert(name: "LES HAUTS-PRÉS", tagline: "la montagne à trois heures de train", foot: "ski · raquettes · grand air",
               layout: .footer, motif: .peaks, ground: 0xF4F8FB, ink: 0x1D3557, accent: 0x5DA9E9),
        Advert(name: "MUSÉE", second: "DES MACHINES", tagline: "deux siècles d'inventions", foot: "entrée libre le premier dimanche du mois",
               layout: .artLeft, motif: .gears, ground: 0xF3EAD8, ink: 0x2A2A2A, accent: 0x9C3D2A, face: "Didot-Bold"),
        Advert(name: "ORCHESTRE", second: "DES QUAIS", tagline: "Ravel · Debussy · Fauré", foot: "salle Bellecour · du 12 au 20 mai",
               layout: .artRight, motif: .notes, ground: 0x14142B, ink: 0xF5E9C8, accent: 0x8A1C3B, face: "Didot-Bold"),
        Advert(name: "LE DERNIER", second: "QUAI", tagline: "au cinéma le 14 février", foot: "« Un film qui ne vous lâche pas »",
               layout: .type, motif: .moon, ground: 0x0E0E12, ink: 0xF2F2F2, accent: 0xE2B33C, face: "HelveticaNeue-CondensedBlack"),
        Advert(name: "AUX TROIS QUAIS", second: "GRAND MAGASIN", tagline: "soldes d'hiver sur cinq étages", foot: "du 8 janvier au 4 février",
               layout: .artLeft, motif: .burst, mark: "−40 %", ground: 0xFFFFFF, ink: 0x111111, accent: 0xE4002B),
        Advert(name: "ALLÔVILLE", second: "FORFAIT MOBILE", tagline: "40 Go · 9,90 € par mois", foot: "sans engagement, dans toute la ville",
               layout: .band, motif: .dots, ground: 0x0B1F3A, ink: 0xFFFFFF, accent: 0x00C2A8),
        Advert(name: "CRÉDIT", second: "DES FAUBOURGS", tagline: "votre projet commence ici", foot: "prêts · épargne · assurances",
               layout: .artLeft, motif: .tree, ground: 0xF7F5EF, ink: 0x143D2B, accent: 0x2F7D4F, face: "GillSans-Bold"),
        Advert(name: "PARLEZ !", tagline: "anglais · espagnol · italien · allemand", foot: "le premier cours est offert",
               layout: .artRight, motif: .speech, mark: "Hello!|¡Hola!|Ciao!", ground: 0xFFD23F, ink: 0x1B1B3A, accent: 0x3A2E8C),
        Advert(name: "OPTIQUE", second: "BELLEVUE", tagline: "la deuxième paire offerte", foot: "examen de la vue sans rendez-vous",
               layout: .artLeft, motif: .glasses, ground: 0xEAF4F4, ink: 0x0B3954, accent: 0xFF6663),
        Advert(name: "MAISON", second: "TILLEUL", tagline: "canapés · tables · luminaires", foot: "fabriqué en France depuis 1958",
               layout: .artRight, motif: .leaves, ground: 0xF2EFE6, ink: 0x3B3A30, accent: 0x7A9E7E, face: "Baskerville-Bold"),
        Advert(name: "PANIER VIF", tagline: "vos courses livrées en une heure", foot: "fruits, légumes, épicerie · de 7 h à 22 h",
               layout: .band, motif: .bubbles, ground: 0xF8F4E3, ink: 0x1F3B2C, accent: 0x4C9A2A),
        Advert(name: "LE COURRIER", second: "DU MATIN", tagline: "chaque jour, toute la ville", foot: "en kiosque dès 6 heures",
               layout: .type, motif: .none, ground: 0xFAFAF5, ink: 0x101010, accent: 0xC1121F, face: "Didot-Bold"),
        Advert(name: "AQUARIUM", second: "DES DOCKS", tagline: "5 000 poissons, un seul océan", foot: "nocturne le samedi",
               layout: .footer, motif: .fish, ground: 0x02182B, ink: 0xE0FBFC, accent: 0x0077B6),
        Advert(name: "PARAPLUIE", second: "ASSURANCES", tagline: "couvert, quoi qu'il arrive", foot: "habitation · auto · santé",
               layout: .artLeft, motif: .umbrella, ground: 0xFFFFFF, ink: 0x22223B, accent: 0x4A4E69),
        Advert(name: "TONUS", second: "SALLES DE SPORT", tagline: "ouvert 7 jours sur 7, de 6 h à 23 h", foot: "sans engagement",
               layout: .band, motif: .rays, ground: 0x111111, ink: 0xFFFFFF, accent: 0xFFDD00, face: "HelveticaNeue-CondensedBlack"),
        Advert(name: "LE CHAT", second: "QUI SWINGUE", tagline: "jazz tous les soirs dès 21 heures", foot: "7, passage des Lanternes",
               layout: .footer, motif: .moon, ground: 0x1A1423, ink: 0xF4D35E, accent: 0x372549),
        Advert(name: "AU LILAS", second: "BLANC", tagline: "fleuriste depuis 1926", foot: "bouquets · plantes · livraison le jour même",
               layout: .artRight, motif: .flower, ground: 0xFBF5F3, ink: 0x522B47, accent: 0xC98BB9, face: "Baskerville-Bold"),
        Advert(name: "HORLOGERIE", second: "DU CADRAN", tagline: "réparation · vente · gravure", foot: "maison fondée en 1894",
               layout: .artLeft, motif: .clock, ground: 0xF5F0E1, ink: 0x1E212D, accent: 0x9A7340, face: "Didot-Bold"),
        Advert(name: "BALLET", second: "DE L'AUBE", tagline: "Giselle", foot: "théâtre des Remparts · du 3 au 28 juin",
               layout: .footer, motif: .beams, ground: 0xFDF0F0, ink: 0x3D2C3E, accent: 0xD98DA5, face: "Didot-Bold"),
        Advert(name: "PLANÉTARIUM", second: "DE LA BUTTE", tagline: "le ciel à portée de main", foot: "séances à 14 h, 16 h et 18 h",
               layout: .footer, motif: .rings, ground: 0x0B0C2A, ink: 0xE8E9F3, accent: 0x3D348B),
        Advert(name: "PARTIR", second: "AGENCE DE VOYAGES", tagline: "Lisbonne · Naples · Athènes", foot: "vols et hôtels dès 49 €",
               layout: .artLeft, motif: .plane, ground: 0xFFFFFF, ink: 0x003459, accent: 0x00A8E8),
        Advert(name: "LA CABOSSE", second: "D'OR", tagline: "CHOCOLATIER", foot: "tablettes · bonbons · pâtes à tartiner",
               layout: .panel, motif: .stripes, ground: 0xF6E7CB, ink: 0x3E2215, accent: 0x6B3A1E, face: "Didot-Bold"),
        Advert(name: "LA VILLE RESPIRE", second: "DIMANCHE SANS VOITURE", tagline: "le premier dimanche de chaque mois", foot: "à pied, à vélo, en métro",
               layout: .band, motif: .skyline, ground: 0xDFF3E4, ink: 0x12372A, accent: 0x2A9D8F),
        Advert(name: "THÉS", second: "DU COMPTOIR", tagline: "cent vingt thés du monde entier", foot: "dégustation tous les samedis",
               layout: .artLeft, motif: .cup, ground: 0xF7F3E8, ink: 0x2D2A26, accent: 0xB5651D, face: "Baskerville-Bold"),
        Advert(name: "FOIRE", second: "AUX LIVRES", tagline: "trois jours, deux cents éditeurs", foot: "quai des Brumes · 9, 10 et 11 mai",
               layout: .artRight, motif: .books, ground: 0xFFF8E7, ink: 0x1D1E2C, accent: 0xE07A5F),
        Advert(name: "L'ÉTABLI", tagline: "outillage · peinture · conseils", foot: "ouvert le dimanche matin",
               layout: .type, motif: .gears, ground: 0xFFC300, ink: 0x1A1A1A, accent: 0x1A1A1A, face: "HelveticaNeue-CondensedBlack"),
        Advert(name: "DONNEZ", second: "VOTRE SANG", tagline: "une heure pour sauver trois vies", foot: "collecte chaque jeudi à la mairie",
               layout: .artLeft, motif: .drop, ground: 0xFFFFFF, ink: 0x1B1B1B, accent: 0xD00000),
        Advert(name: "LAISSEZ DESCENDRE", second: "AVANT DE MONTER", tagline: "le métro va plus vite quand chacun y met du sien", foot: "merci",
               layout: .type, motif: .none, ground: 0xF1F5F9, ink: 0x0B2545, accent: 0x00A5CF, face: "AvenirNext-Heavy"),
        Advert(name: "FESTIVAL DU COURT", tagline: "soixante films en six soirs", foot: "cinéma l'Éclipse · du 2 au 7 octobre",
               layout: .footer, motif: .beams, ground: 0x0A0A0A, ink: 0xFFFFFF, accent: 0x7B2CBF),
        Advert(name: "BAINS DU CANAL", second: "PISCINE · HAMMAM · SOLARIUM", tagline: "nocturnes le jeudi jusqu'à 23 heures", foot: "quai de la Gare d'Eau",
               layout: .band, motif: .waves, ground: 0xE0F4FF, ink: 0x023E7D, accent: 0x0096C7),
        Advert(name: "LE GRAND", second: "CHAPITEAU", tagline: "CLOWNS · ACROBATES · FUNAMBULES", foot: "du 20 décembre au 15 janvier",
               layout: .panel, motif: .rays, ground: 0xFFF1D0, ink: 0x7A0C0C, accent: 0xDD1C1A, face: "Rockwell-Bold")
    ]

    /// What a poster is called in the names of textures and files.
    static func label(_ index: Int) -> String {
        let names = ["cafe", "theatre", "expo", "velo", "soda", "librairie", "radio", "marche"]
        if index < bespoke { return names[index] }
        let advert = campaigns[index - bespoke]
        return (advert.name + (advert.second.isEmpty ? "" : " " + advert.second)).lowercased()
    }

    /// Draws poster `index` on a canvas of `width` × `height`.
    static func draw(_ index: Int, _ c: Canvas) {
        if index < bespoke {
            drawBespoke(index, c)
        } else {
            draw(campaigns[(index - bespoke) % campaigns.count], c)
        }
        // Paper edge
        c.strokeRect(CGRect(origin: .zero, size: size).insetBy(dx: 5, dy: 5), Canvas.gray(0.97), width: 10)
    }

    // MARK: Choosing

    /// Which poster each advertising bay of a station carries: `World.bayCount` entries for the right-hand
    /// wall, then as many for the left, -1 where a bay holds something else. A station carries five to seven
    /// campaigns, each of them two or three times over as a bill-poster's round leaves them, and never the
    /// same one in two bays running.
    @MainActor static func plan(station: Int, seed: UInt64) -> [Int] {
        var random = SeededRandom(seed ^ (UInt64(station + 1) &* 0xD6E8FEB86659FD93))
        var pool = Array(0..<count)
        var chosen: [Int] = []
        for _ in 0..<min(5 + random.int(3), pool.count) {
            chosen.append(pool.remove(at: random.int(pool.count)))
        }
        var out = [Int](repeating: -1, count: World.bayCount * 2)
        var hand: [Int] = []
        var previous = -1
        for (wall, kinds) in [World.baysRight, World.baysLeft].enumerated() {
            previous = -1
            for bay in 0..<World.bayCount where kinds[bay] == .poster {
                if hand.isEmpty {
                    // Deal the campaigns out again in a new order.
                    hand = chosen
                    for i in stride(from: hand.count - 1, to: 0, by: -1) { hand.swapAt(i, random.int(i + 1)) }
                }
                var pick = hand.count - 1
                if hand[pick] == previous && hand.count > 1 { pick -= 1 }
                previous = hand.remove(at: pick)
                out[wall * World.bayCount + bay] = previous
            }
        }
        return out
    }

    // MARK: Colour and type

    private static func luminance(_ hex: UInt32) -> CGFloat {
        0.2126 * CGFloat((hex >> 16) & 0xFF) / 255 + 0.7152 * CGFloat((hex >> 8) & 0xFF) / 255 + 0.0722 * CGFloat(hex & 0xFF) / 255
    }

    /// Of the paper and the ink, the one that stands out more against the accent colour, then the other.
    private static func tones(_ a: Advert) -> (UInt32, UInt32) {
        abs(luminance(a.ground) - luminance(a.accent)) >= abs(luminance(a.ink) - luminance(a.accent)) ? (a.ground, a.ink) : (a.ink, a.ground)
    }

    private static func shade(_ hex: UInt32, _ k: CGFloat) -> CGColor {
        CGColor(srgbRed: min(CGFloat((hex >> 16) & 0xFF) / 255 * k, 1), green: min(CGFloat((hex >> 8) & 0xFF) / 255 * k, 1),
                blue: min(CGFloat(hex & 0xFF) / 255 * k, 1), alpha: 1)
    }

    private static func faded(_ color: CGColor, _ alpha: CGFloat) -> CGColor { color.copy(alpha: alpha) ?? color }

    /// The face asked for, as large as `size` allows with the words still fitting `width`.
    private static func fitted(_ c: Canvas, _ string: String, _ face: String, _ size: CGFloat, _ width: CGFloat, tracking: CGFloat = 0) -> CTFont {
        let font = Canvas.font(face, size)
        let measured = c.measure(string, font: font, tracking: tracking)
        return measured > width ? Canvas.font(face, max(size * width / measured, size * 0.4)) : font
    }

    private static func seed(of string: String) -> UInt64 {
        string.utf8.reduce(0xCBF29CE484222325) { ($0 ^ UInt64($1)) &* 0x100000001B3 }
    }

    // MARK: Layouts

    private static func draw(_ a: Advert, _ c: Canvas) {
        let full = CGRect(origin: .zero, size: size)
        let ground = Canvas.color(a.ground), ink = Canvas.color(a.ink), accent = Canvas.color(a.accent)
        let (first, other) = tones(a)
        var random = SeededRandom(seed(of: a.name + a.second))
        let body = "AvenirNext-DemiBold", small = "AvenirNext-Regular"

        switch a.layout {
        case .artLeft, .artRight:
            let left = a.layout == .artLeft
            let art = CGRect(x: left ? 0 : 594, y: 0, width: 430, height: 640)
            c.fill(ground)
            c.fillRect(art, accent)
            motif(a, c, in: art.insetBy(dx: 30, dy: 60), Canvas.color(first), Canvas.color(other), behind: accent, &random)
            let x: CGFloat = left ? 974 : 50, room: CGFloat = 494
            let align: TextAlign = left ? .right : .left
            let size: CGFloat = a.second.isEmpty ? 112 : 98
            var y = max(70, (520 - size * (a.second.isEmpty ? 1.0 : 2.0) - 80) / 2) + size / 2
            c.text(a.name, at: CGPoint(x: x, y: y), font: fitted(c, a.name, a.face, size, room), color: ink, align: align, maxWidth: room)
            if !a.second.isEmpty {
                y += size
                let readable = abs(luminance(a.accent) - luminance(a.ground)) > 0.3
                c.text(a.second, at: CGPoint(x: x, y: y), font: fitted(c, a.second, a.face, size, room), color: readable ? accent : faded(ink, 0.7), align: align, maxWidth: room)
            }
            y += size / 2 + 62
            c.text(a.tagline, at: CGPoint(x: x, y: y), font: fitted(c, a.tagline, body, 42, room), color: ink, align: align, maxWidth: room)
            c.text(a.foot, at: CGPoint(x: x, y: 566), font: fitted(c, a.foot, small, 32, room), color: faded(ink, 0.78), align: align, maxWidth: room)

        case .band:
            c.fill(ground)
            let solid = a.motif == .awning
            motif(a, c, in: full, solid ? accent : faded(accent, 0.24), faded(ink, 0.18), behind: ground, &random)
            if !a.second.isEmpty {
                c.text(a.second, at: CGPoint(x: 512, y: solid ? 182 : 122), font: fitted(c, a.second, "AvenirNext-Bold", 40, 900, tracking: 8), color: ink, tracking: 8, maxWidth: 900)
            }
            c.fillRect(CGRect(x: 0, y: 208, width: 1024, height: 226), accent)
            c.text(a.name, at: CGPoint(x: 512, y: 322), font: fitted(c, a.name, a.face, 156, 930, tracking: 4), color: Canvas.color(first), tracking: 4, maxWidth: 930)
            c.text(a.tagline, at: CGPoint(x: 512, y: 506), font: fitted(c, a.tagline, body, 50, 920), color: ink, maxWidth: 920)
            c.text(a.foot, at: CGPoint(x: 512, y: 576), font: fitted(c, a.foot, small, 34, 900), color: faded(ink, 0.8), maxWidth: 900)

        case .panel:
            c.fill(accent)
            motif(a, c, in: full, shade(a.accent, 0.78), shade(a.accent, 1.18), behind: accent, &random)
            c.fillRect(CGRect(x: 60, y: 70, width: 904, height: 300), ground)
            if a.second.isEmpty {
                c.text(a.name, at: CGPoint(x: 512, y: 222), font: fitted(c, a.name, a.face, 140, 820, tracking: 8), color: accent, tracking: 8, maxWidth: 820)
            } else {
                c.text(a.name, at: CGPoint(x: 512, y: 152), font: fitted(c, a.name, a.face, 122, 820, tracking: 8), color: accent, tracking: 8, maxWidth: 820)
                c.text(a.second, at: CGPoint(x: 512, y: 284), font: fitted(c, a.second, a.face, 108, 820, tracking: 8), color: ink, tracking: 8, maxWidth: 820)
            }
            c.text(a.tagline, at: CGPoint(x: 512, y: 456), font: fitted(c, a.tagline, "AvenirNext-Bold", 60, 900, tracking: 8), color: ground, tracking: 8, maxWidth: 900)
            c.text(a.foot, at: CGPoint(x: 512, y: 548), font: fitted(c, a.foot, small, 40, 900), color: faded(ground, 0.92), maxWidth: 900)

        case .footer:
            let art = CGRect(x: 0, y: 0, width: 1024, height: 412)
            c.linearGradient(art, top: accent, bottom: shade(a.accent, 0.66))
            motif(a, c, in: art, Canvas.color(first), Canvas.color(other), behind: shade(a.accent, 0.85), &random)
            c.fillRect(CGRect(x: 0, y: 412, width: 1024, height: 228), ground)
            let name = a.second.isEmpty ? a.name : a.name + " " + a.second
            c.text(name, at: CGPoint(x: 56, y: 484), font: fitted(c, name, a.face, 96, 912, tracking: 2), color: ink, align: .left, tracking: 2, maxWidth: 912)
            c.text(a.tagline, at: CGPoint(x: 58, y: 572), font: fitted(c, a.tagline, body, 40, 520), color: ink, align: .left, maxWidth: 520)
            c.text(a.foot, at: CGPoint(x: 968, y: 574), font: fitted(c, a.foot, small, 31, 372), color: faded(ink, 0.78), align: .right, maxWidth: 372)

        case .type:
            c.fill(ground)
            c.fillRect(CGRect(x: 56, y: 62, width: 22, height: 516), accent)
            let size: CGFloat = a.second.isEmpty ? 168 : 132
            let room: CGFloat = 850
            var y = 78 + size / 2
            c.text(a.name, at: CGPoint(x: 112, y: y), font: fitted(c, a.name, a.face, size, room), color: ink, align: .left, maxWidth: room)
            if !a.second.isEmpty {
                y += size * 0.98
                c.text(a.second, at: CGPoint(x: 112, y: y), font: fitted(c, a.second, a.face, size, room), color: a.accent == a.ink ? ink : accent, align: .left, maxWidth: room)
            }
            y += size / 2 + 58
            let narrow: CGFloat = a.motif == .none ? room : 640
            c.text(a.tagline, at: CGPoint(x: 114, y: y), font: fitted(c, a.tagline, body, 44, narrow), color: ink, align: .left, maxWidth: narrow)
            c.text(a.foot, at: CGPoint(x: 114, y: 562), font: fitted(c, a.foot, small, 34, narrow), color: faded(ink, 0.78), align: .left, maxWidth: narrow)
            motif(a, c, in: CGRect(x: 778, y: 396, width: 196, height: 196), a.accent == a.ink ? ink : accent, ink, behind: ground, &random)
        }
    }

    // MARK: Motifs

    private static func motif(_ a: Advert, _ c: Canvas, in rect: CGRect, _ primary: CGColor, _ secondary: CGColor, behind: CGColor,
                              _ random: inout SeededRandom) {
        let ctx = c.ctx
        ctx.saveGState()
        ctx.clip(to: rect)
        defer { ctx.restoreGState() }
        // Half the shorter side: figures are drawn in a square of two units about the middle of the rectangle.
        let m = min(rect.width, rect.height) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + x * m, y: rect.midY + y * m) }
        func anywhere() -> CGPoint {
            CGPoint(x: rect.minX + CGFloat(random.unit()) * rect.width, y: rect.minY + CGFloat(random.unit()) * rect.height)
        }
        func ellipse(_ centre: CGPoint, _ w: CGFloat, _ h: CGFloat, _ color: CGColor, turned angle: CGFloat = 0) {
            ctx.saveGState()
            ctx.translateBy(x: centre.x, y: centre.y)
            ctx.rotate(by: angle)
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
            ctx.restoreGState()
        }

        switch a.motif {
        case .none:
            break

        case .moon:
            for _ in 0..<max(8, Int(rect.width * rect.height / 9_000)) {
                c.fillCircle(center: anywhere(), radius: CGFloat(random.range(1.5, 4)), faded(primary, 0.8))
            }
            c.fillCircle(center: p(0.18, -0.08), radius: m * 0.56, primary)
            c.fillCircle(center: p(-0.06, -0.24), radius: m * 0.5, behind)

        case .rings:
            for i in 0..<9 {
                c.strokeCircle(center: p(-0.5, 0.1), radius: m * (0.14 + 0.17 * CGFloat(i)), faded(primary, 0.85 - 0.08 * CGFloat(i)), width: m * 0.035)
            }
            c.fillCircle(center: p(-0.5, 0.1), radius: m * 0.08, primary)
            for (i, orbit) in [3, 5, 8].enumerated() {
                let angle = CGFloat(i) * 2.2 - 0.6, r = m * (0.14 + 0.17 * CGFloat(orbit))
                c.fillCircle(center: CGPoint(x: p(-0.5, 0.1).x + cos(angle) * r, y: p(-0.5, 0.1).y + sin(angle) * r), radius: m * (0.05 + 0.02 * CGFloat(i)), primary)
            }

        case .bicycle:
            let rear = p(-0.52, 0.32), front = p(0.52, 0.32), seat = p(-0.16, -0.3), crank = p(-0.02, 0.32), head = p(0.34, -0.26)
            c.strokeCircle(center: rear, radius: m * 0.36, primary, width: m * 0.05)
            c.strokeCircle(center: front, radius: m * 0.36, primary, width: m * 0.05)
            for (from, to) in [(rear, seat), (seat, crank), (rear, crank), (seat, head), (crank, head), (head, front), (head, p(0.3, -0.42))] {
                c.line(from: from, to: to, secondary, width: m * 0.045, cap: .round)
            }
            c.line(from: p(-0.26, -0.34), to: p(-0.04, -0.34), secondary, width: m * 0.06, cap: .round)
            c.line(from: p(0.2, -0.44), to: p(0.4, -0.42), secondary, width: m * 0.05, cap: .round)

        case .bubbles:
            for _ in 0..<max(6, Int(rect.width * rect.height / 9_500)) {
                c.strokeCircle(center: anywhere(), radius: CGFloat(random.range(8, 46)), primary, width: 5)
            }

        case .books:
            var x = rect.midX - m * 0.82
            let base = rect.midY + m * 0.62
            var i = 0
            while x < rect.midX + m * 0.7 {
                let w = m * CGFloat(random.range(0.1, 0.18)), h = m * CGFloat(random.range(0.75, 1.2))
                c.fillRect(CGRect(x: x, y: base - h, width: w, height: h), i % 2 == 0 ? primary : secondary)
                c.fillRect(CGRect(x: x + w * 0.2, y: base - h + m * 0.09, width: w * 0.6, height: m * 0.03), faded(behind, 0.75))
                x += w + m * 0.02
                i += 1
            }
            c.fillRect(CGRect(x: rect.midX - m * 0.92, y: base, width: m * 1.84, height: m * 0.05), secondary)

        case .waves:
            let rows = 12
            for i in 0..<rows {
                let y = rect.minY + rect.height * (0.1 + 0.8 * CGFloat(i) / CGFloat(rows - 1))
                var points: [CGPoint] = []
                var x = rect.minX - 8
                while x <= rect.maxX + 16 {
                    points.append(CGPoint(x: x, y: y + sin(x / 70 + CGFloat(i) * 0.6) * (8 + CGFloat(i) * 2.2)))
                    x += 16
                }
                c.polyline(points, primary, width: 7)
            }

        case .awning:
            let stripe = rect.width / 16
            for i in 0..<16 where i % 2 == 0 {
                c.fillRect(CGRect(x: rect.minX + CGFloat(i) * stripe, y: rect.minY, width: stripe, height: rect.height * 0.2), primary)
            }
            for i in 0..<16 {
                c.fillCircle(center: CGPoint(x: rect.minX + (CGFloat(i) + 0.5) * stripe, y: rect.minY + rect.height * 0.2), radius: stripe / 2, primary)
            }

        case .sea:
            c.fillCircle(center: p(0, -0.12), radius: m * 0.52, secondary)
            let horizon = rect.midY + m * 0.22
            c.fillRect(CGRect(x: rect.minX, y: horizon, width: rect.width, height: rect.maxY - horizon), primary)
            for i in 0..<4 {
                let half = m * (0.46 - 0.09 * CGFloat(i))
                c.fillRect(CGRect(x: rect.midX - half, y: horizon + m * (0.12 + 0.17 * CGFloat(i)), width: half * 2, height: m * 0.05), faded(secondary, 0.85), radius: m * 0.025)
            }

        case .peaks:
            c.fillCircle(center: p(1.1, -0.5), radius: m * 0.22, secondary)
            let base = rect.maxY
            let mountains: [(CGFloat, CGFloat, CGFloat)] = [(-1.0, 1.15, 0.95), (0.95, 1.0, 0.85), (0.0, 1.55, 1.05)]
            for (x, h, w) in mountains {
                let peak = CGPoint(x: rect.midX + x * m, y: base - h * m)
                c.fillPolygon([CGPoint(x: peak.x - w * m, y: base), peak, CGPoint(x: peak.x + w * m, y: base)], primary)
                let cap = h * m * 0.26
                c.fillPolygon([peak, CGPoint(x: peak.x + w * m * 0.26 * 0.68, y: peak.y + cap * 0.68 * 1.0), CGPoint(x: peak.x + w * m * 0.07, y: peak.y + cap * 0.55),
                               CGPoint(x: peak.x - w * m * 0.02, y: peak.y + cap), CGPoint(x: peak.x - w * m * 0.1, y: peak.y + cap * 0.6),
                               CGPoint(x: peak.x - w * m * 0.26 * 0.8, y: peak.y + cap * 0.8)], secondary)
            }

        case .skyline:
            var x = rect.minX
            while x < rect.maxX {
                let w = CGFloat(random.range(46, 110)), h = rect.height * CGFloat(random.range(0.2, 0.6))
                let block = CGRect(x: x, y: rect.maxY - h, width: w - 6, height: h)
                c.fillRect(block, primary)
                var wy = block.minY + 14
                while wy < block.maxY - 16 {
                    var wx = block.minX + 10
                    while wx < block.maxX - 14 {
                        if random.chance(0.55) { c.fillRect(CGRect(x: wx, y: wy, width: 9, height: 12), secondary) }
                        wx += 20
                    }
                    wy += 26
                }
                x += w
            }

        case .cup:
            c.strokeCircle(center: p(0.52, 0.22), radius: m * 0.2, primary, width: m * 0.07)
            c.fillPolygon([p(-0.52, -0.05), p(0.52, -0.05), p(0.36, 0.6), p(-0.36, 0.6)], primary)
            c.fillRect(CGRect(x: rect.midX - m * 0.7, y: rect.midY + m * 0.66, width: m * 1.4, height: m * 0.07), primary, radius: m * 0.035)
            for i in -1...1 {
                let points = (0...14).map { k -> CGPoint in
                    let t = CGFloat(k) / 14
                    return p(CGFloat(i) * 0.26 + sin(t * 6.3) * 0.06, -0.2 - t * 0.62)
                }
                c.polyline(points, faded(secondary, 0.85), width: m * 0.04)
            }

        case .leaves:
            c.line(from: p(0, 0.9), to: p(0, -0.62), primary, width: m * 0.035, cap: .round)
            for i in 0..<5 {
                let y = 0.6 - CGFloat(i) * 0.28
                for side in [CGFloat(-1), 1] {
                    let at = p(side * 0.24, y - 0.2)
                    ellipse(at, m * 0.56, m * 0.22, i % 2 == 0 ? primary : secondary, turned: side * -0.7)
                }
            }
            ellipse(p(0, -0.78), m * 0.2, m * 0.5, primary)

        case .notes:
            for i in 0..<5 {
                let y = rect.midY + m * (-0.34 + 0.2 * CGFloat(i))
                c.line(from: CGPoint(x: rect.minX, y: y), to: CGPoint(x: rect.maxX, y: y), faded(secondary, 0.4), width: 3)
            }
            let heads = [p(-0.6, 0.46), p(-0.1, 0.26), p(0.5, 0.36)]
            let stem = m * 0.86
            for head in heads {
                ellipse(head, m * 0.32, m * 0.22, primary, turned: -0.35)
                c.line(from: CGPoint(x: head.x + m * 0.135, y: head.y - m * 0.03), to: CGPoint(x: head.x + m * 0.135, y: head.y - stem), primary, width: m * 0.045)
            }
            let a0 = CGPoint(x: heads[0].x + m * 0.135, y: heads[0].y - stem), a1 = CGPoint(x: heads[1].x + m * 0.135, y: heads[1].y - stem)
            c.fillPolygon([a0, a1, CGPoint(x: a1.x, y: a1.y + m * 0.12), CGPoint(x: a0.x, y: a0.y + m * 0.12)], primary)
            // The third note carries a flag.
            let top = CGPoint(x: heads[2].x + m * 0.135, y: heads[2].y - stem)
            c.polyline([top, CGPoint(x: top.x + m * 0.2, y: top.y + m * 0.16), CGPoint(x: top.x + m * 0.18, y: top.y + m * 0.36)], primary, width: m * 0.05)

        case .beams:
            for (from, to) in [(-0.9, -0.3), (0.0, 0.0), (0.9, 0.3)] as [(CGFloat, CGFloat)] {
                let top = CGPoint(x: rect.midX + from * rect.width / 2, y: rect.minY)
                let foot = CGPoint(x: rect.midX + to * rect.width / 2, y: rect.maxY - rect.height * 0.14)
                c.fillPolygon([top, CGPoint(x: foot.x - m * 0.4, y: foot.y), CGPoint(x: foot.x + m * 0.4, y: foot.y)], faded(primary, 0.26))
            }
            ellipse(CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.14), rect.width * 0.72, rect.height * 0.16, faded(primary, 0.55))
            // A dancer, or a player, in the light: a head and a body.
            c.fillCircle(center: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.5), radius: m * 0.07, secondary)
            c.fillPolygon([CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.46), CGPoint(x: rect.midX + m * 0.16, y: rect.maxY - rect.height * 0.15),
                           CGPoint(x: rect.midX - m * 0.16, y: rect.maxY - rect.height * 0.15)], secondary)

        case .mosaic:
            let cell = m / 4.5
            var y = rect.minY
            while y < rect.maxY {
                var x = rect.minX
                while x < rect.maxX {
                    let k = random.int(4)
                    if k > 0 { c.fillRect(CGRect(x: x + 3, y: y + 3, width: cell - 6, height: cell - 6), k == 1 ? primary : (k == 2 ? secondary : faded(primary, 0.45))) }
                    x += cell
                }
                y += cell
            }

        case .burst:
            let points = (0..<32).map { i -> CGPoint in
                let angle = CGFloat(i) / 32 * 2 * .pi, r = m * (i % 2 == 0 ? 0.96 : 0.74)
                return CGPoint(x: rect.midX + cos(angle) * r, y: rect.midY + sin(angle) * r)
            }
            c.fillPolygon(points, primary)
            if !a.mark.isEmpty {
                c.text(a.mark, at: CGPoint(x: rect.midX, y: rect.midY), font: fitted(c, a.mark, "Futura-Bold", m * 0.6, m * 1.12), color: behind, maxWidth: m * 1.14, rotation: -0.14)
            }

        case .plane:
            let trail = (0...22).map { k -> CGPoint in
                let t = CGFloat(k) / 22
                return p(-0.95 + t * 1.2, 0.7 - t * 0.95 - sin(t * .pi) * 0.14)
            }
            ctx.setLineDash(phase: 0, lengths: [m * 0.08, m * 0.07])
            c.polyline(trail, faded(secondary, 0.7), width: m * 0.03)
            ctx.setLineDash(phase: 0, lengths: [])
            c.fillPolygon([p(0.78, -0.62), p(-0.02, -0.42), p(0.3, -0.22), p(0.42, 0.14)], primary)
            c.line(from: p(0.78, -0.62), to: p(0.3, -0.22), behind, width: m * 0.025)
            for (x, y, r) in [(0.22, 0.62, 0.2), (0.48, 0.66, 0.15), (-0.02, 0.68, 0.13)] as [(CGFloat, CGFloat, CGFloat)] {
                c.fillCircle(center: p(x, y), radius: m * r, faded(primary, 0.9))
            }

        case .glasses:
            for side in [CGFloat(-1), 1] {
                c.strokeCircle(center: p(side * 0.45, 0), radius: m * 0.33, primary, width: m * 0.075)
                c.line(from: p(side * 0.78, -0.06), to: p(side * 0.98, -0.22), primary, width: m * 0.065, cap: .round)
                c.line(from: p(side * 0.45 - 0.14, -0.08), to: p(side * 0.45 - 0.02, -0.18), faded(secondary, 0.8), width: m * 0.04, cap: .round)
            }
            c.arc(center: p(0, 0.02), radius: m * 0.12, from: .pi, to: 2 * .pi, primary, width: m * 0.065)

        case .clock:
            c.fillCircle(center: p(0, 0), radius: m * 0.84, primary)
            c.strokeCircle(center: p(0, 0), radius: m * 0.84, secondary, width: m * 0.06)
            for i in 0..<12 {
                let angle = CGFloat(i) / 12 * 2 * .pi
                c.line(from: p(cos(angle) * 0.62, sin(angle) * 0.62), to: p(cos(angle) * 0.74, sin(angle) * 0.74), secondary, width: m * (i % 3 == 0 ? 0.055 : 0.028))
            }
            c.line(from: p(0, 0), to: p(-0.33, -0.19), secondary, width: m * 0.065, cap: .round)
            c.line(from: p(0, 0), to: p(0.5, -0.29), secondary, width: m * 0.045, cap: .round)
            c.fillCircle(center: p(0, 0), radius: m * 0.07, secondary)

        case .umbrella:
            ctx.setFillColor(primary)
            ctx.move(to: p(-0.82, -0.05))
            ctx.addArc(center: p(0, -0.05), radius: m * 0.82, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
            ctx.closePath()
            ctx.fillPath()
            for i in 0..<4 { c.fillCircle(center: p(-0.615 + 0.41 * CGFloat(i), -0.05), radius: m * 0.205, behind) }
            c.line(from: p(0, -0.9), to: p(0, 0.62), primary, width: m * 0.05, cap: .round)
            c.arc(center: p(0.12, 0.62), radius: m * 0.12, from: 0, to: .pi, primary, width: m * 0.05)
            for _ in 0..<34 {
                let at = anywhere()
                let under = abs(at.x - rect.midX) < m * 0.86 && at.y > rect.midY - m * 0.9
                if !under { c.line(from: at, to: CGPoint(x: at.x - m * 0.04, y: at.y + m * 0.14), faded(secondary, 0.55), width: m * 0.022, cap: .round) }
            }

        case .drop:
            c.fillCircle(center: p(0, 0.27), radius: m * 0.5, primary)
            c.fillPolygon([p(0, -0.83), p(0.445, 0.05), p(-0.445, 0.05)], primary)
            c.arc(center: p(0, 0.27), radius: m * 0.32, from: .pi * 0.56, to: .pi * 0.96, faded(behind, 0.85), width: m * 0.065)

        case .tree:
            c.fillRect(CGRect(x: rect.midX - m * 0.07, y: rect.midY + m * 0.1, width: m * 0.14, height: m * 0.72), secondary)
            for (x, y, r) in [(-0.34, -0.02, 0.36), (0.34, -0.02, 0.36), (0, -0.4, 0.44), (0, 0.0, 0.3)] as [(CGFloat, CGFloat, CGFloat)] {
                c.fillCircle(center: p(x, y), radius: m * r, primary)
            }
            c.line(from: p(-0.9, 0.82), to: p(0.9, 0.82), secondary, width: m * 0.04, cap: .round)

        case .speech:
            let words = a.mark.split(separator: "|").map(String.init)
            let spots: [(CGFloat, CGFloat, CGFloat)] = [(-0.12, -0.62, 1), (0.12, -0.02, -1), (-0.12, 0.58, 1)]
            for (i, word) in words.prefix(3).enumerated() {
                let (x, y, side) = spots[i]
                let box = CGRect(x: rect.midX + (x - 0.7) * m, y: rect.midY + (y - 0.2) * m, width: m * 1.4, height: m * 0.4)
                let tone = i % 2 == 0 ? primary : faded(primary, 0.78)
                c.fillRect(box, tone, radius: m * 0.12)
                c.fillPolygon([CGPoint(x: box.midX + side * m * 0.26, y: box.maxY - 1), CGPoint(x: box.midX + side * m * 0.46, y: box.maxY - 1),
                               CGPoint(x: box.midX + side * m * 0.5, y: box.maxY + m * 0.15)], tone)
                c.text(word, at: CGPoint(x: box.midX, y: box.midY), font: fitted(c, word, "AvenirNext-Bold", m * 0.24, box.width * 0.82), color: behind, maxWidth: box.width * 0.84)
            }

        case .fish:
            for _ in 0..<max(5, Int(rect.width * rect.height / 26_000)) {
                c.strokeCircle(center: anywhere(), radius: CGFloat(random.range(5, 16)), faded(primary, 0.45), width: 3)
            }
            let shoal: [(CGFloat, CGFloat, CGFloat, CGFloat, CGColor)] = [(-1.5, -0.4, 0.62, 1, primary), (0.1, 0.12, 0.95, -1, secondary), (1.5, -0.3, 0.5, -1, primary),
                                                                          (-0.9, 0.55, 0.42, 1, primary), (1.3, 0.5, 0.56, 1, faded(primary, 0.7))]
            for (x, y, s, way, tone) in shoal {
                let centre = p(x, y), w = m * s, h = w * 0.5
                ellipse(centre, w, h, tone)
                c.fillPolygon([CGPoint(x: centre.x - way * w * 0.4, y: centre.y), CGPoint(x: centre.x - way * w * 0.78, y: centre.y - h * 0.5),
                               CGPoint(x: centre.x - way * w * 0.78, y: centre.y + h * 0.5)], tone)
                c.fillCircle(center: CGPoint(x: centre.x + way * w * 0.26, y: centre.y - h * 0.1), radius: w * 0.045, behind)
            }

        case .dots:
            let pitch: CGFloat = 44
            var y = rect.minY + pitch / 2
            var row = 0
            while y < rect.maxY {
                var x = rect.minX + (row % 2 == 0 ? pitch / 2 : pitch)
                while x < rect.maxX {
                    c.fillCircle(center: CGPoint(x: x, y: y), radius: 3 + 15 * (x - rect.minX) / rect.width, primary)
                    x += pitch
                }
                y += pitch * 0.87
                row += 1
            }

        case .stripes:
            var x = rect.minX - 20
            while x < rect.maxX {
                c.fillRect(CGRect(x: x, y: rect.minY, width: 46, height: rect.height), primary)
                x += 120
            }

        case .rays:
            let origin = CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.12)
            let reach = rect.width + rect.height
            for i in stride(from: 0, to: 18, by: 2) {
                let a0 = .pi + CGFloat(i) / 18 * .pi, a1 = .pi + CGFloat(i + 1) / 18 * .pi
                c.fillPolygon([origin, CGPoint(x: origin.x + cos(a0) * reach, y: origin.y + sin(a0) * reach),
                               CGPoint(x: origin.x + cos(a1) * reach, y: origin.y + sin(a1) * reach)], primary)
            }

        case .flower:
            c.line(from: p(0, 0.95), to: p(0, -0.2), secondary, width: m * 0.04, cap: .round)
            ellipse(p(-0.2, 0.52), m * 0.46, m * 0.18, secondary, turned: 0.6)
            ellipse(p(0.2, 0.36), m * 0.46, m * 0.18, secondary, turned: -0.6)
            for i in 0..<7 {
                let angle = CGFloat(i) / 7 * 2 * .pi
                c.fillCircle(center: p(cos(angle) * 0.34, -0.3 + sin(angle) * 0.34), radius: m * 0.2, primary)
            }
            c.fillCircle(center: p(0, -0.3), radius: m * 0.17, secondary)

        case .gears:
            func gear(_ centre: CGPoint, _ radius: CGFloat, teeth: Int, phase: CGFloat, _ color: CGColor) {
                for i in 0..<teeth {
                    ctx.saveGState()
                    ctx.translateBy(x: centre.x, y: centre.y)
                    ctx.rotate(by: phase + CGFloat(i) / CGFloat(teeth) * 2 * .pi)
                    ctx.setFillColor(color)
                    ctx.fill(CGRect(x: -radius * 0.13, y: -radius * 1.2, width: radius * 0.26, height: radius * 0.4))
                    ctx.restoreGState()
                }
                c.fillCircle(center: centre, radius: radius, color)
                c.fillCircle(center: centre, radius: radius * 0.34, behind)
            }
            gear(p(-0.3, -0.25), m * 0.5, teeth: 12, phase: 0, primary)
            gear(p(0.45, 0.42), m * 0.34, teeth: 9, phase: 0.2, secondary)
        }
    }

    // MARK: Posters drawn by hand

    private static func drawBespoke(_ index: Int, _ c: Canvas) {
        let size = Adverts.size
        switch index {
        case 0:
            c.linearGradient(CGRect(origin: .zero, size: size), top: Canvas.color(0x0C1B3D), bottom: Canvas.color(0x1F2F6B))
            c.fillCircle(center: CGPoint(x: 770, y: 240), radius: 170, Canvas.color(0xF6D36B))
            c.fillCircle(center: CGPoint(x: 700, y: 200), radius: 150, Canvas.color(0x13224F))
            for i in 0..<40 {
                var r = SeededRandom(UInt64(i) &* 977)
                c.fillCircle(center: CGPoint(x: CGFloat(r.range(30, 990)), y: CGFloat(r.range(30, 380))), radius: CGFloat(r.range(1.5, 4)), Canvas.gray(1, alpha: 0.8))
            }
            c.text("CAFÉ MINUIT", at: CGPoint(x: 70, y: 430), font: Canvas.font("Futura-Bold", 104), color: Canvas.color(0xF6D36B), align: .left, tracking: 2)
            c.text("ouvert jusqu'au dernier métro", at: CGPoint(x: 74, y: 530), font: Canvas.font("AvenirNext-Medium", 46), color: Canvas.gray(0.95), align: .left)

        case 1:
            c.fill(Canvas.color(0xB3261E))
            for i in 0..<9 {
                c.fillRect(CGRect(x: CGFloat(i) * 120 - 20, y: 0, width: 46, height: 640), Canvas.color(0x8E1B15))
            }
            c.fillRect(CGRect(x: 60, y: 70, width: 904, height: 300), Canvas.gray(0.97))
            c.text("THÉÂTRE", at: CGPoint(x: 512, y: 150), font: Canvas.font("Didot-Bold", 130), color: Canvas.color(0xB3261E), tracking: 10)
            c.text("DU LEVANT", at: CGPoint(x: 512, y: 285), font: Canvas.font("Didot-Bold", 110), color: Canvas.gray(0.08), tracking: 10)
            c.text("SAISON 26 · 27", at: CGPoint(x: 512, y: 455), font: Canvas.font("AvenirNext-Bold", 70), color: Canvas.gray(0.97), tracking: 12)
            c.text("abonnez-vous dès maintenant", at: CGPoint(x: 512, y: 548), font: Canvas.font("AvenirNext-Regular", 42), color: Canvas.gray(0.97, alpha: 0.9))

        case 2:
            c.linearGradient(CGRect(origin: .zero, size: size), top: Canvas.color(0xF28B30), bottom: Canvas.color(0x5B2A86))
            for i in 0..<9 {
                c.strokeCircle(center: CGPoint(x: 230, y: 330), radius: CGFloat(40 + i * 46), Canvas.gray(1, alpha: 0.55 - CGFloat(i) * 0.05), width: 12)
            }
            c.text("LUMIÈRES", at: CGPoint(x: 960, y: 210), font: Canvas.font("Futura-Bold", 124), color: Canvas.gray(1), align: .right, tracking: 4)
            c.text("l'exposition", at: CGPoint(x: 960, y: 330), font: Canvas.font("AvenirNext-MediumItalic", 60), color: Canvas.gray(1), align: .right)
            c.text("HALLE AUX BLÉS", at: CGPoint(x: 960, y: 470), font: Canvas.font("AvenirNext-Bold", 54), color: Canvas.color(0xFFE28A), align: .right, tracking: 6)
            c.text("jusqu'au 30 mars", at: CGPoint(x: 960, y: 545), font: Canvas.font("AvenirNext-Regular", 40), color: Canvas.gray(1, alpha: 0.9), align: .right)

        case 3:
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

        case 4:
            c.fill(Canvas.color(0xF39A1E))
            for i in 0..<70 {
                var r = SeededRandom(UInt64(i) &* 131 &+ 7)
                let rad = CGFloat(r.range(8, 46))
                c.strokeCircle(center: CGPoint(x: CGFloat(r.range(0, 1024)), y: CGFloat(r.range(0, 640))), radius: rad, Canvas.gray(1, alpha: 0.45), width: 5)
            }
            c.fillRect(CGRect(x: 0, y: 210, width: 1024, height: 230), Canvas.color(0xD9480F))
            c.text("BULLADE", at: CGPoint(x: 512, y: 322), font: Canvas.font("Futura-Bold", 170), color: Canvas.gray(1), tracking: 6, maxWidth: 940)
            c.text("la boisson qui pétille", at: CGPoint(x: 512, y: 530), font: Canvas.font("AvenirNext-DemiBoldItalic", 58), color: Canvas.color(0x7A2706))

        case 5:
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

        case 6:
            c.fill(Canvas.color(0x2B1B4D))
            for i in 0..<14 {
                let y = CGFloat(120 + i * 30)
                var points: [CGPoint] = []
                var px: CGFloat = 0
                while px <= 1024 {
                    points.append(CGPoint(x: px, y: y + sin(px / 70 + CGFloat(i) * 0.6) * (10 + CGFloat(i) * 3)))
                    px += 16
                }
                c.polyline(points, Canvas.color(0xE84A8A, alpha: 0.25 + CGFloat(i) * 0.05), width: 7)
            }
            c.text("ONDE 21", at: CGPoint(x: 512, y: 250), font: Canvas.font("Futura-Bold", 180), color: Canvas.gray(1), tracking: 8, maxWidth: 930)
            c.text("la radio qui vous accompagne", at: CGPoint(x: 512, y: 560), font: Canvas.font("AvenirNext-Medium", 48), color: Canvas.color(0xF7C6DC))

        default:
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
    }
}
