import AppKit
import SwiftUI

/// Azeroth Capital design tokens: obsidian, gold and emerald. Every colour
/// has a light and a dark variant, so the app follows the system theme
/// (or the one chosen in Settings) with the same identity.
enum Theme {
    /// Outer padding of a page.
    static let page: CGFloat = 22
    /// Space between cards.
    static let gap: CGFloat = 14
    /// Corner radius of cards and tiles.
    static let radius: CGFloat = 12
    /// Brand typeface (bundled, SIL OFL). Falls back to the system serif.
    static func brand(_ size: CGFloat, semibold: Bool = true) -> Font {
        let name = semibold ? "Cinzel-SemiBold" : "Cinzel-Medium"
        if NSFont(name: name, size: size) != nil { return .custom(name, size: size) }
        return .system(size: size, weight: semibold ? .semibold : .medium, design: .serif)
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension Color {
    /// A colour that resolves differently in light and dark appearance.
    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    // Brand
    static let gold = adaptive(light: NSColor(hex: 0x8A6A2E), dark: NSColor(hex: 0xD9B866))
    static let goldBright = adaptive(light: NSColor(hex: 0xA8823A), dark: NSColor(hex: 0xF0D592))
    static let emerald = adaptive(light: NSColor(hex: 0x17704F), dark: NSColor(hex: 0x3CC48F))

    // Meaning: profit and loss are never used for anything else.
    static let profit = emerald
    static let loss = adaptive(light: NSColor(hex: 0xB4232A), dark: NSColor(hex: 0xF2685F))
    static let caution = adaptive(light: NSColor(hex: 0xB26A00), dark: NSColor(hex: 0xF0A64A))

    // Surfaces
    /// Page background: warm paper in light, obsidian in dark.
    static let canvas = adaptive(light: NSColor(hex: 0xF4F2ED), dark: NSColor(hex: 0x0F0E0C))
    /// Cards and tiles, one step above the canvas.
    static let surface = adaptive(light: NSColor(hex: 0xFFFFFF), dark: NSColor(hex: 0x191714))
    /// Raised elements inside cards (rows, wells).
    static let well = adaptive(light: NSColor(hex: 0xF7F5F0), dark: NSColor(hex: 0x211E1A))
    /// Hairline borders.
    static let hairline = adaptive(light: NSColor(hex: 0x000000, alpha: 0.08), dark: NSColor(hex: 0xD9B866, alpha: 0.12))

    // Coins, as the game shows them.
    static let coinGold = adaptive(light: NSColor(hex: 0x9C7A1C), dark: NSColor(hex: 0xF2C94C))
    static let coinSilver = adaptive(light: NSColor(hex: 0x7A7F87), dark: NSColor(hex: 0xC7CDD6))
    static let coinCopper = adaptive(light: NSColor(hex: 0x9A5A2C), dark: NSColor(hex: 0xD08A55))

    static let panel = surface

    // What a line is for: the same words and hues as the addon's tags.
    static let purposeDeal = adaptive(light: NSColor(hex: 0x2F6DB5), dark: NSColor(hex: 0x6FB8FF))
    static let purposeCarry = adaptive(light: NSColor(hex: 0x7048B8), dark: NSColor(hex: 0xC79BFF))
    static let purposeReset = adaptive(light: NSColor(hex: 0xC25A12), dark: NSColor(hex: 0xFF9030))
}

// MARK: - Brand mark

/// The Azeroth Capital monogram, drawn natively: a Roman "A" whose peak
/// breaks out of a coin ring, with an emerald in place of the crossbar.
/// Geometry matches `scripts/brand/gen.py` (1024-unit canvas).
struct BrandMark: View {
    var body: some View {
        Canvas { ctx, size in
            // The mark spans x 213…811, y 171…836 of the brand canvas.
            let box = CGRect(x: 205, y: 160, width: 614, height: 690)
            let s = min(size.width / box.width, size.height / box.height)
            let ox = (size.width - box.width * s) / 2 - box.minX * s
            let oy = (size.height - box.height * s) / 2 - box.minY * s
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }

            let gold = Gradient(stops: [
                .init(color: Color(nsColor: NSColor(hex: 0xFDF1CB)), location: 0),
                .init(color: Color(nsColor: NSColor(hex: 0xEDD18A)), location: 0.26),
                .init(color: Color(nsColor: NSColor(hex: 0xCFA757)), location: 0.52),
                .init(color: Color(nsColor: NSColor(hex: 0xA07836)), location: 0.78),
                .init(color: Color(nsColor: NSColor(hex: 0x6E501F)), location: 1),
            ])
            let goldShading = GraphicsContext.Shading.linearGradient(gold, startPoint: p(260, 170), endPoint: p(760, 840))

            // Ring and hairlines.
            let cx: CGFloat = 512, cy: CGFloat = 520, r: CGFloat = 284, w: CGFloat = 25
            func circle(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: ox + (cx - radius) * s, y: oy + (cy - radius) * s, width: radius * 2 * s, height: radius * 2 * s))
            }
            let a = aPath(p)
            ctx.drawLayer { l in
                l.stroke(circle(r), with: goldShading, lineWidth: w * s)
                l.opacity = 0.45
                l.stroke(circle(r - w / 2 - 16), with: goldShading, lineWidth: max(0.6, 2.2 * s))
                l.opacity = 1
                // Cut the ring where the peak crosses it.
                l.blendMode = .destinationOut
                l.stroke(a, with: .color(.black), style: StrokeStyle(lineWidth: 16 * s, lineJoin: .miter))
            }
            ctx.fill(a, with: goldShading)

            // The emerald: four facets.
            let gem = gemPoints()
            let facets: [(CGPoint, CGPoint, CGPoint, UInt32)] = [
                (gem.top, gem.centre, gem.left, 0x7FE3BF),
                (gem.top, gem.right, gem.centre, 0x2FA57E),
                (gem.left, gem.centre, gem.bottom, 0x2FA57E),
                (gem.centre, gem.right, gem.bottom, 0x17704F),
            ]
            for (x, y, z, hex) in facets {
                var t = Path()
                t.move(to: p(x.x, x.y)); t.addLine(to: p(y.x, y.y)); t.addLine(to: p(z.x, z.y)); t.closeSubpath()
                ctx.fill(t, with: .color(Color(nsColor: NSColor(hex: hex))))
            }
        }
        .accessibilityLabel("Azeroth Capital")
    }

    // Same construction as the brand generator.
    private static let apexY: CGFloat = 520 - 284 - 12.5 - 26
    private static let footY: CGFloat = 700
    private static let half: CGFloat = 150
    private static let thin: CGFloat = 28
    private static let thick: CGFloat = 58

    private func aPath(_ p: (CGFloat, CGFloat) -> CGPoint) -> Path {
        let cx: CGFloat = 512, apex = Self.apexY, foot = Self.footY
        let k = Self.half / (foot - apex)
        let lo = cx - Self.half, ro = cx + Self.half
        let li = lo + Self.thin, ri = ro - Self.thick
        let d = (ri - li) / (2 * k)
        let iy = foot - d, ix = li + k * d
        let y0 = foot - 11
        let pts: [(CGFloat, CGFloat)] = [
            (cx, apex),
            (cx + k * (y0 - apex), y0),
            (ro + 20, y0), (ro + 20, foot), (ri - 16, foot), (ri - 16, y0),
            (ri - k * (foot - y0), y0),
            (ix, iy),
            (li + k * (foot - y0), y0),
            (lo + Self.thin + 12, y0), (lo + Self.thin + 12, foot), (lo - 22, foot), (lo - 22, y0),
            (cx - k * (y0 - apex), y0),
        ]
        var path = Path()
        path.move(to: p(pts[0].0, pts[0].1))
        for q in pts.dropFirst() { path.addLine(to: p(q.0, q.1)) }
        path.closeSubpath()
        return path
    }

    private func gemPoints() -> (top: CGPoint, right: CGPoint, bottom: CGPoint, left: CGPoint, centre: CGPoint) {
        let cx: CGFloat = 512, apex = Self.apexY, foot = Self.footY
        let k = Self.half / (foot - apex)
        let li = cx - Self.half + Self.thin, ri = cx + Self.half - Self.thick
        let yc = apex + 0.70 * (foot - apex)
        let left = li + k * (foot - yc), right = ri - k * (foot - yc)
        let gx = (left + right) / 2
        let hw = (right - left) / 2 - 12, hh = hw * 1.38
        return (CGPoint(x: gx, y: yc - hh), CGPoint(x: gx + hw, y: yc), CGPoint(x: gx, y: yc + hh), CGPoint(x: gx - hw, y: yc), CGPoint(x: gx, y: yc - hh * 0.18))
    }
}

/// Mark and wordmark, for the sidebar and the welcome screen.
struct BrandLockup: View {
    var markSize: CGFloat = 30
    var body: some View {
        HStack(spacing: 10) {
            BrandMark().frame(width: markSize, height: markSize)
            VStack(alignment: .leading, spacing: 1) {
                Text("AZEROTH").font(Theme.brand(markSize * 0.5)).tracking(markSize * 0.08).foregroundStyle(Color.goldBright)
                Text("CAPITAL").font(Theme.brand(markSize * 0.27, semibold: false)).tracking(markSize * 0.17).foregroundStyle(Color.gold)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Azeroth Capital")
    }
}
