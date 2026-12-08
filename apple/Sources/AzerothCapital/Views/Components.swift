import SwiftUI
import CapitalCore

/// A KPI tile: label in small caps, value large, an optional detail line.
struct MetricTile: View {
    let title: String
    let value: String
    var detail: String? = nil
    var tint: Color = .primary
    var icon: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.caption).foregroundStyle(Color.gold) }
                Text(title).font(.system(size: 10.5, weight: .semibold)).tracking(1.1).textCase(.uppercase).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8).help(title)
            }
            Text(value)
                .font(.system(size: 24, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Tiles that wrap to the window width.
struct TileGrid<Content: View>: View {
    var minWidth: CGFloat = 176
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: Theme.gap, alignment: .top)], alignment: .leading, spacing: Theme.gap) {
            content
        }
    }
}

/// A titled card.
struct Panel<Content: View>: View {
    let title: String
    var trailing: AnyView? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 11, weight: .semibold)).tracking(1.2).textCase(.uppercase).foregroundStyle(.secondary)
                Spacer()
                if let trailing { trailing.font(.callout) }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card()
    }
}

extension View {
    /// The card surface of the design system: raised, hairline border.
    func card() -> some View {
        background(Color.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }

    /// Numbers in tables: right-aligned, tabular digits.
    func numeric() -> some View {
        frame(maxWidth: .infinity, alignment: .trailing).monospacedDigit()
    }
}

extension Text {
    /// An amount in the game's coins, each unit in its coin colour:
    /// `12g 34s 56c`. Large amounts drop the small coins.
    init(coins copper: Int64) {
        let sign = copper < 0 ? "−" : ""
        let v = copper.magnitude
        let g = v / 10_000, s = (v / 100) % 100, c = v % 100
        func part(_ n: UInt64, _ unit: String, _ color: Color) -> Text {
            Text(verbatim: String(n)) + Text(verbatim: unit).foregroundStyle(color)
        }
        var t = Text(verbatim: sign)
        if g >= 1_000 {
            let f = NumberFormatter()
            f.numberStyle = .decimal
            f.locale = Locale(identifier: Lang.current == "it" ? "it_IT" : "en_US")
            t = t + Text(verbatim: f.string(from: NSNumber(value: g)) ?? String(g)) + Text(verbatim: "g").foregroundStyle(Color.coinGold)
        } else if g > 0 {
            t = t + part(g, "g", .coinGold)
            if s > 0 { t = t + Text(verbatim: " ") + part(s, "s", .coinSilver) }
        } else if s > 0 {
            t = t + part(s, "s", .coinSilver)
            if c > 0 { t = t + Text(verbatim: " ") + part(c, "c", .coinCopper) }
        } else {
            t = t + part(c, "c", .coinCopper)
        }
        self = t
    }

    init(coins copper: Int64?) {
        if let copper { self.init(coins: copper) } else { self.init(verbatim: "—") }
    }
}

/// Copper amount: coins, or signed and coloured as profit or loss.
struct MoneyText: View {
    let copper: Int64
    var signed = false

    var body: some View {
        if signed {
            Text((copper > 0 ? "+" : "") + Fmt.money(copper))
                .font(.body.monospacedDigit())
                .foregroundStyle(Color.signed(copper))
        } else {
            Text(coins: copper).font(.body.monospacedDigit())
        }
    }
}

/// Lightweight sparkline (no Charts overhead, fine for hundreds of rows).
struct Sparkline: View {
    let values: [Int64]

    var body: some View {
        GeometryReader { geo in
            if values.count >= 2, let lo = values.min(), let hi = values.max() {
                let span = max(Double(hi - lo), 1)
                let step = geo.size.width / CGFloat(values.count - 1)
                let rising = (values.last ?? 0) >= (values.first ?? 0)
                Path { p in
                    for (i, v) in values.enumerated() {
                        let pt = CGPoint(x: CGFloat(i) * step, y: geo.size.height * (1 - CGFloat(Double(v - lo) / span)))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }
                .stroke(rising ? Color.profit : Color.loss, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            }
        }
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    var action: (title: String, run: () -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            if let action { Button(action.title, action: action.run).buttonStyle(.borderedProminent) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

/// Item name with its quality as a small gem: colour stays reserved for
/// profit and loss, the quality still reads at a glance.
/// An item's icon from Blizzard's own render service (the address its Game
/// Data API gives for item media), framed in the item's quality colour. A
/// symbol stands in while it loads, or when the catalogue has no icon.
struct ItemIcon: View {
    let icon: String?
    var quality: UInt8? = nil
    var size: CGFloat = 28
    var fallback: String = "shippingbox"

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.well)
            if let url = Self.url(icon) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().interpolation(.high).scaledToFill()
                    } else {
                        symbol
                    }
                }
            } else {
                symbol
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(quality.map { Color.quality($0) } ?? Color.hairline, lineWidth: quality == nil ? 1 : 1.5)
        )
        .accessibilityHidden(true)
    }

    private var symbol: some View {
        Image(systemName: fallback).font(.system(size: size * 0.42)).foregroundStyle(.secondary)
    }

    /// Icon names are file names (`inv_misc_herb_16`): anything else is not
    /// turned into a URL.
    static func url(_ icon: String?) -> URL? {
        guard let icon, !icon.isEmpty, icon.count <= 96,
              icon.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
        return URL(string: "https://render.worldofwarcraft.com/us/icons/56/\(icon.lowercased()).jpg")
    }
}

struct ItemName: View {
    let name: String
    let quality: UInt8?

    var body: some View {
        HStack(spacing: 6) {
            if let q = quality, q != 1 {
                Image(systemName: "diamond.fill").font(.system(size: 7)).foregroundStyle(Color.quality(q))
                    .accessibilityLabel(Fmt.quality(q))
            }
            Text(name).lineLimit(1)
        }
    }
}

struct WarningChips: View {
    let codes: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(codes.filter { $0 != "estimated_prices" }, id: \.self) { code in
                Text(Fmt.warning(code))
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// Text field accepting gold amounts (`250g`, `12g 50s`, `1,5g`).
struct MoneyField: View {
    let title: String
    @Binding var copper: Int64?
    @State private var text = ""

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.roundedBorder)
            .frame(width: 140)
            .onAppear { text = copper.map(Fmt.money) ?? "" }
            .onSubmit { copper = text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : parseMoney(text: text) }
            .help(L("Esempi: 250g, 12g 50s, 1,5g", "Examples: 250g, 12g 50s, 1.5g"))
    }
}

/// Small coloured capsule label.
struct Chip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}

/// A text link in the brand gold (the system link style is always blue).
struct GoldLink: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.gold)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}
