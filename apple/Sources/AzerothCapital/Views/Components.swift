import SwiftUI
import CapitalCore

/// A KPI tile: label in small caps, value large, an optional detail line.
/// Amounts go in `copper` and show as coins (never decimal gold).
struct MetricTile: View {
    let title: String
    var value: String = ""
    /// An amount, shown as coins in place of `value`.
    var copper: Int64? = nil
    /// With `copper`: a "+" before a gain.
    var signed = false
    var detail: String? = nil
    var tint: Color = .primary
    var icon: String? = nil
    /// The longer explanation, behind a "?" beside the title.
    var help: String? = nil
    /// A short warning under the value, as a caution chip.
    var badge: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.acCaption).foregroundStyle(Color.gold) }
                Text(title).font(.acSystem(size: 10.5, weight: .semibold)).tracking(1.1).textCase(.uppercase).foregroundStyle(Color.muted)
                    .lineLimit(1).minimumScaleFactor(0.8).help(title)
                if let help { HelpTip(help) }
            }
            valueText
                .font(.acSystem(size: 24, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            if let badge { Chip(text: badge, color: .caution) }
            if let detail { Text(detail).font(.acCaption).foregroundStyle(Color.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .card()
        .accessibilityElement(children: .combine)
    }

    private var valueText: Text {
        if let copper { return signed ? Text(signedCoins: copper) : Text(coins: copper) }
        return Text(value)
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

/// A titled card. `help` puts the panel's explanation behind a "?" beside
/// the title instead of a footnote; `helpContent`, a view there in its
/// place (text with a small table).
struct Panel<Content: View>: View {
    let title: String
    var help: String? = nil
    /// What the "?" is about, as its tooltip ("Come farlo in gioco").
    var helpLabel: String? = nil
    var helpContent: AnyView? = nil
    var trailing: AnyView? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title).font(.acSystem(size: 11, weight: .semibold)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.muted)
                if let help {
                    HelpTip(help, label: helpLabel)
                } else if let helpContent {
                    HelpPopover(label: helpLabel) { helpContent }
                }
                Spacer()
                if let trailing { trailing.font(.acCallout) }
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
        let k = Lang.coinLetters
        var t = Text(verbatim: sign)
        if g >= 1_000 {
            let f = NumberFormatter()
            f.numberStyle = .decimal
            f.locale = Lang.locale
            t = t + Text(verbatim: f.string(from: NSNumber(value: g)) ?? String(g)) + Text(verbatim: k.gold).foregroundStyle(Color.coinGold)
        } else if g > 0 {
            t = t + part(g, k.gold, .coinGold)
            if s > 0 { t = t + Text(verbatim: " ") + part(s, k.silver, .coinSilver) }
        } else if s > 0 {
            t = t + part(s, k.silver, .coinSilver)
            if c > 0 { t = t + Text(verbatim: " ") + part(c, k.copper, .coinCopper) }
        } else {
            t = t + part(c, k.copper, .coinCopper)
        }
        self = t
    }

    init(coins copper: Int64?) {
        if let copper { self.init(coins: copper) } else { self.init(verbatim: "—") }
    }

    /// Coins with a "+" before a gain (a loss already has its "−").
    init(signedCoins copper: Int64) {
        self = copper > 0 ? Text(verbatim: "+") + Text(coins: copper) : Text(coins: copper)
    }
}

/// Copper amount: coins, or signed and coloured as profit or loss.
struct MoneyText: View {
    let copper: Int64
    var signed = false

    var body: some View {
        if signed {
            Text(signedCoins: copper)
                .font(.acBody.monospacedDigit())
                .foregroundStyle(Color.signed(copper))
        } else {
            Text(coins: copper).font(.acBody.monospacedDigit())
        }
    }
}

/// An outcome in a row, by the rules every range follows, on one line: the
/// median in compact money (`Fmt.compactCoins`), coloured as a gain or a
/// loss, and its range bar on `scale` (the group's, so rows compare; its
/// own band when nil); with `loss`, a small amber chip when it loses 2 times
/// in 10 or more (`perde 2 su 10`). Without a band, the mean and a faint
/// dotted bar; without an outcome at all (a vendor's price, a sure profit),
/// `fallback` and the bar's place left empty, so the figures of a list line
/// up. The band in full coins, the odds, the player's own results behind it
/// or why there is no band are the tooltip (`tip` in its place, for a row
/// that says more).
struct OutcomeText: View {
    let outcome: OutcomeInfo?
    let fallback: Int64
    /// A gain with its `+` (off for a sale or a cost).
    var signed = true
    var loss = false
    /// Gains and losses in their colours (off for amounts that are
    /// neither, as what a sale brings or what a path costs).
    var tinted = true
    var scale: RangeScale? = nil
    var tip: String? = nil
    /// The range bar beside the figure (off at the simple level of detail).
    var bar = true

    var body: some View {
        let value = Fmt.median(outcome, fallback: fallback)
        let chip: String? = loss ? Fmt.lossChip(outcome) : nil
        let tipText = tip ?? Fmt.outcomeTip(outcome, fallback: fallback, signed: signed, loss: loss).joined(separator: "\n")
        HStack(alignment: .center, spacing: 8) {
            if let chip { Chip(text: chip, color: .caution) }
            Text(verbatim: Fmt.compactCoins(value, signed: signed))
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(tinted ? Color.signed(value) : Color.primary)
                .lineLimit(1)
                .fixedSize()
            if bar {
                RangeBar(outcome: outcome, scale: scale ?? RangeScale([outcome]), tinted: tinted)
            }
        }
        .help(tipText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tipText)
    }
}

/// An outcome in a detail pane, in full: the median and its band in full
/// coins (`Fmt.bandWords`), how often it loses from 2 in 10 (with `loss`)
/// and the player's own results behind it; without a band, the mean with
/// why there is none.
struct OutcomeDetail: View {
    let outcome: OutcomeInfo?
    let fallback: Int64
    var signed = true
    var loss = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let words = Fmt.bandWords(outcome, signed: signed) {
                    Text(verbatim: words).fontWeight(.medium).monospacedDigit()
                        .foregroundStyle(Color.signed(outcome?.p50 ?? 0))
                } else {
                    let value = outcome?.mean ?? fallback
                    let amount: Text = signed ? Text(signedCoins: value) : Text(coins: value)
                    amount.monospacedDigit().foregroundStyle(Color.signed(value))
                    if let tag = Fmt.evidenceTag(outcome) { OutcomeTag(text: tag) }
                }
                if let own = Fmt.ownTag(outcome) { OutcomeTag(text: own) }
            }
            if loss, let odds = Fmt.lossLine(outcome) {
                Text(odds).font(.acCaption).foregroundStyle(Color.caution)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The scale a group's range bars share: from its lowest P10 to its
/// highest P90, zero always inside, so rows compare at a glance.
struct RangeScale: Equatable {
    let lo: Int64
    let hi: Int64

    init(lo: Int64, hi: Int64) {
        self.lo = Swift.min(lo, 0)
        self.hi = Swift.max(hi, 0)
    }

    /// Over the bands of a group (outcomes without one do not count).
    init(_ outcomes: [OutcomeInfo?]) {
        var lo: Int64 = 0
        var hi: Int64 = 0
        for item in outcomes {
            guard let o = item, Fmt.hasBand(o), let p10 = o.p10, let p90 = o.p90 else { continue }
            lo = Swift.min(lo, p10)
            hi = Swift.max(hi, p90)
        }
        self.init(lo: lo, hi: hi)
    }

    /// Where an amount falls on a bar `width` wide, the ends kept clear for
    /// the median's dot.
    func x(_ value: Int64, in width: CGFloat) -> CGFloat {
        let inset: CGFloat = 3
        let usable = Swift.max(width - 2 * inset, 1)
        let span = Double(hi) - Double(lo)
        guard span > 0 else { return width / 2 }
        let f = Swift.min(Swift.max((Double(value) - Double(lo)) / span, 0), 1)
        return inset + CGFloat(f) * usable
    }
}

/// A band as a small bar: a short track from P10 to P90 with a dot at the
/// median, on its group's scale. A band that crosses zero shows the zero
/// tick, its part below zero in the loss colour; the rest as a gain, or in
/// gold when `tinted` is off. An outcome without a band has a faint dotted
/// line in its place; no outcome at all, the place empty. Plain shapes, so
/// it draws the same on every macOS. The Windows app draws the same
/// (`RangeBar`).
struct RangeBar: View {
    static let width: CGFloat = 56
    let outcome: OutcomeInfo?
    let scale: RangeScale
    /// Gains and losses in their colours (off for what a sale brings or a
    /// path costs: the track in gold).
    var tinted = true

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let y = geo.size.height / 2
            if let o = outcome, Fmt.hasBand(o), let lo = o.p10, let mid = o.p50, let hi = o.p90 {
                let xLo = scale.x(lo, in: w)
                let xHi = scale.x(hi, in: w)
                let xMid = scale.x(mid, in: w)
                let x0 = scale.x(0, in: w)
                let crosses = lo < 0 && hi > 0
                let gain = tinted ? Color.profit.opacity(0.7) : Color.gold.opacity(0.65)
                ZStack {
                    // The rail: the group's whole scale, faint.
                    Rectangle().fill(Color.hairline)
                        .frame(width: w - 6, height: 1)
                        .position(x: w / 2, y: y)
                    if crosses {
                        segment(xLo, x0, Color.loss.opacity(0.75), y: y)
                        segment(x0, xHi, gain, y: y)
                    } else {
                        segment(xLo, xHi, hi <= 0 ? Color.loss.opacity(0.75) : gain, y: y)
                    }
                    if crosses {
                        Rectangle().fill(Color.muted)
                            .frame(width: 1, height: geo.size.height - 1)
                            .position(x: x0, y: y)
                    }
                    Circle().fill(mid < 0 ? Color.loss : Color.primary)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().stroke(Color.surface, lineWidth: 1.5))
                        .position(x: xMid, y: y)
                }
            } else if outcome != nil {
                // No band: a dotted line keeps the place.
                Path { p in
                    p.move(to: CGPoint(x: 2, y: y))
                    p.addLine(to: CGPoint(x: w - 2, y: y))
                }
                .stroke(Color.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1, 3]))
            }
        }
        .frame(width: Self.width, height: 10)
        .accessibilityHidden(true)
    }

    /// The track between two points, never thinner than a point.
    private func segment(_ a: CGFloat, _ b: CGFloat, _ color: Color, y: CGFloat) -> some View {
        let width = Swift.max(b - a, 1)
        return Capsule().fill(color)
            .frame(width: width, height: 3)
            .position(x: a + width / 2, y: y)
    }
}

/// A small tag of a row: its words and colour (amber for what cut it
/// short, a speed's colour, neutral otherwise).
struct RowTag: Hashable {
    let text: String
    let color: Color
}

/// A row's tags on its one line, as chips.
struct RowTags: View {
    let tags: [RowTag]

    var body: some View {
        if !tags.isEmpty {
            HStack(spacing: 4) {
                ForEach(tags, id: \.self) { t in Chip(text: t.text, color: t.color) }
            }
            .fixedSize()
        }
    }
}

/// A small outlined tag beside an outcome: why it has no band (`stima
/// iniziale`, `non stimabile`, `non misurato`), or the player's own results
/// behind its band (`tarato su 43 tuoi lotti`).
struct OutcomeTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.acSystem(size: 10.5, weight: .medium))
            .foregroundStyle(Color.muted)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Color.hairline, lineWidth: 1))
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

/// An empty page: an illustration (or an icon), one title, one line of why,
/// one action (UX rule R10). A longer explanation goes behind the "?"
/// beside the title.
struct EmptyState: View {
    let icon: String
    /// The illustration drawn in place of the icon (Illustrations.swift).
    var art: Illustration? = nil
    let title: String
    let message: String
    var action: (title: String, run: () -> Void)? = nil
    /// A second way out, as a link under the action.
    var link: (title: String, run: () -> Void)? = nil
    var help: String? = nil
    /// The action as the page's primary button (gold), or a plain one.
    var prominent = true

    var body: some View {
        VStack(spacing: 10) {
            if let art {
                IllustrationView(art: art)
            } else {
                Image(systemName: icon).font(.acSystem(size: 34)).foregroundStyle(Color.muted)
            }
            HStack(spacing: 4) {
                Text(title).font(.acHeadline)
                if let help { HelpTip(help) }
            }
            Text(message).font(.acCallout).foregroundStyle(Color.muted).multilineTextAlignment(.center).frame(maxWidth: 460)
            if let action {
                if prominent {
                    Button(action.title, action: action.run).buttonStyle(.borderedProminent)
                } else {
                    Button(action.title, action: action.run).buttonStyle(.bordered)
                }
            }
            if let link { Button(link.title, action: link.run).buttonStyle(GoldLink()) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

/// An empty panel in one line: why, and the link that fixes it. The card
/// shrinks to this line instead of keeping its height.
struct EmptyLine: View {
    let text: String
    var action: (title: String, run: () -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Text(text).font(.acCallout).foregroundStyle(Color.muted).lineLimit(1).help(text)
            if let action { Button(action.title, action: action.run).buttonStyle(GoldLink()).font(.acCallout).fixedSize() }
            Spacer(minLength: 0)
        }
    }
}

/// Where a list's rows would be: why there are none (`EmptyReason`). While
/// the answer is on its way, after a failure and without prices it says so;
/// `nothing`, the page's own words, only when there is really nothing.
struct ListGap<Nothing: View>: View {
    @EnvironmentObject var model: AppModel
    let answered: Bool
    let failed: Bool
    let needsPrices: Bool
    /// In a card, on one line, instead of the middle of a page.
    let line: Bool
    let retry: () async -> Void
    let nothing: Nothing

    init(answered: Bool, failed: Bool, needsPrices: Bool = true, line: Bool = false, retry: @escaping () async -> Void, @ViewBuilder nothing: () -> Nothing) {
        self.answered = answered
        self.failed = failed
        self.needsPrices = needsPrices
        self.line = line
        self.retry = retry
        self.nothing = nothing()
    }

    var body: some View {
        let prices = Start.pricesStep(model.startFacts)
        switch EmptyReason.of(answered: answered, failed: failed, prices: prices == .arrived, needsPrices: needsPrices) {
        case .loading:
            row(L("Un momento…", "One moment…"), waiting: true)
        case .failed:
            row(L("Questa lista non si è caricata.", "This list did not load."),
                action: (title: L("Riprova", "Try again"), run: { Task { await retry() } }))
        case .noPrices:
            if prices == .coming {
                row(L("I prezzi stanno arrivando", "The prices are on their way"), waiting: true)
            } else {
                row(L("Ancora nessun prezzo per questa casa d'aste.", "No prices for this auction house yet."),
                    action: (title: L("Aggiorna", "Refresh"), run: { Task { await model.refresh(force: true) } }))
            }
        case .nothing:
            nothing
        }
    }

    @ViewBuilder
    private func row(_ text: String, waiting: Bool = false, action: (title: String, run: () -> Void)? = nil) -> some View {
        if line {
            HStack(spacing: 8) {
                if waiting { ProgressView().controlSize(.small) }
                EmptyLine(text: text, action: action)
            }
        } else {
            VStack(spacing: 10) {
                if waiting { ProgressView() }
                Text(text).font(.acCallout).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                if let action { Button(action.title, action: action.run).buttonStyle(.bordered) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(40)
        }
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
        Image(systemName: fallback).font(.system(size: size * 0.42)).foregroundStyle(Color.muted)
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
                Image(systemName: "diamond.fill").font(.acSystem(size: 7)).foregroundStyle(Color.quality(q))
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
                    .font(.acCaption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// A page's own value that Back gives back as it was (a tab, a budget, a
/// filter): as `@State`, with a key of the page's (`PageMemory`). A page
/// opened any other way starts from the value written here.
@propertyWrapper
struct Kept<Value>: DynamicProperty {
    @State private var value: Value
    private let key: String

    init(wrappedValue: Value, _ key: String) {
        self.key = key
        _value = State(initialValue: PageMemory.value(key, else: wrappedValue))
    }

    var wrappedValue: Value {
        get { value }
        nonmutating set {
            value = newValue
            PageMemory.now[key] = newValue as Any
        }
    }

    var projectedValue: Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

/// Text field accepting gold amounts (`250g`, `12g 50s`, `1,5g`; a number
/// alone is gold, and what it was understood as stands in the field). The amount
/// follows what is typed at every key, so the button beside the field takes
/// it without Return (a click on a Mac does not end the typing). A text that
/// is not an amount turns the border red and sets `unreadable`: the button
/// is to go off. `onCommit` runs on Return (Return computes).
struct MoneyField: View {
    let title: String
    @Binding var copper: Int64?
    @Binding var unreadable: Bool
    let width: CGFloat
    /// Enter on an amount that can be read.
    let onCommit: (() -> Void)?
    /// The field left with one.
    let onLeave: (() -> Void)?
    @State private var text = ""
    @FocusState private var focused: Bool

    init(title: String, copper: Binding<Int64?>, unreadable: Binding<Bool>, width: CGFloat = 140, onCommit: (() -> Void)? = nil, onLeave: (() -> Void)? = nil) {
        self.title = title
        self._copper = copper
        self._unreadable = unreadable
        self.width = width
        self.onCommit = onCommit
        self.onLeave = onLeave
    }

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.roundedBorder)
            .frame(width: width)
            .focused($focused)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.loss, lineWidth: 1).opacity(unreadable ? 1 : 0))
            .overlay(alignment: .trailing) {
                if focused, let said = understood {
                    Text("= " + said)
                        .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1).fixedSize()
                        .padding(.trailing, 6)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { show() }
            .onChange(of: text) { take() }
            // Changed from outside (the alert saved for the item, just read).
            .onChange(of: copper) {
                if amount(of: entry) != copper { show() }
            }
            .onChange(of: focused) {
                if !focused && !unreadable {
                    show()
                    onLeave?()
                }
            }
            .onSubmit {
                if !unreadable { onCommit?() }
            }
            .help(L("Esempi: 250g, 12g 50s, 1,5g", "Examples: 250g, 12g 50s, 1.5g"))
    }

    private var entry: MoneyEntry {
        MoneyEntry.read(text, held: copper, shown: { Fmt.exactCoins($0) }, parse: { Fmt.parseMoney($0) })
    }

    /// What the amount being typed was understood as, when it does not say
    /// so itself.
    private var understood: String? {
        MoneyEntry.understood(text, short: { Fmt.coins($0) }, long: { Fmt.money($0) }, parse: { Fmt.parseMoney($0) })
    }

    private func amount(of entry: MoneyEntry) -> Int64? {
        if case .amount(let v) = entry { return v }
        return nil
    }

    private func take() {
        let now = entry
        let v = amount(of: now)
        if copper != v { copper = v }
        if unreadable != (now == .unreadable) { unreadable = now == .unreadable }
    }

    private func show() {
        text = copper.map { Fmt.exactCoins($0) } ?? ""
        if unreadable { unreadable = false }
    }
}

/// A budget the page works with as it is typed, a moment after the last key
/// (at once on Enter or on leaving the field): no button. An amount that
/// cannot be read changes nothing: none would be all the gold.
struct BudgetField: View {
    let title: String
    @Binding var budget: Int64?
    @State private var typed: Int64?
    @State private var unreadable = false

    init(title: String, budget: Binding<Int64?>) {
        self.title = title
        _budget = budget
        // (A page Back opened again has one already.)
        _typed = State(initialValue: budget.wrappedValue)
    }

    var body: some View {
        MoneyField(title: title, copper: $typed, unreadable: $unreadable, onCommit: take, onLeave: take)
            .task(id: unreadable ? "?" : typed.map { "\($0)" } ?? "") {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !Task.isCancelled { take() }
            }
    }

    private func take() {
        if !unreadable, budget != typed { budget = typed }
    }
}

/// Views side by side, wrapping onto the next line when the row is full:
/// figures under a line of the plan, filters over a table. Each view keeps
/// its own width, so nothing is squeezed in a narrow window.
struct WrapRow: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 2
    /// Controls of different heights: each line on one axis, not by the tops.
    var centered = false

    private struct Line {
        var views: Range<Int>
        var width: CGFloat
        var height: CGFloat
    }

    /// The half point forgives the rounding between measuring and placing.
    private func lines(_ sizes: [CGSize], limit: CGFloat) -> [Line] {
        var out: [Line] = []
        for (i, size) in sizes.enumerated() {
            if let last = out.last, last.width + spacing + size.width <= limit + 0.5 {
                out[out.count - 1] = Line(views: last.views.lowerBound..<(i + 1), width: last.width + spacing + size.width, height: max(last.height, size.height))
            } else {
                out.append(Line(views: i..<(i + 1), width: size.width, height: size.height))
            }
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? .infinity
        let rows = lines(subviews.map { $0.sizeThatFits(.unspecified) }, limit: limit)
        let height = rows.reduce(CGFloat(0)) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        let widest = rows.map { $0.width }.max() ?? 0
        return CGSize(width: limit.isFinite ? limit : widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for row in lines(sizes, limit: bounds.width) {
            var x = bounds.minX
            for i in row.views {
                let size = sizes[i]
                let top = centered ? y + (row.height - size.height) / 2 : y
                subviews[i].place(at: CGPoint(x: x, y: top), anchor: .topLeading, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }
}

/// A page's bar of controls: the first view on the left (the tabs, a title)
/// and the others on the right while they fit on one line; in a narrow
/// window each goes on a line of its own, where a WrapRow wraps further.
/// The views stay the same ones: two versions of a bar swapped to fit left
/// a menu stuck open.
struct SplitBar: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 6
    /// Under the last line once the bar has more than one (on one line the
    /// tabs' underline meets the divider).
    var wrappedBottom: CGFloat = 8

    private func onOneLine(_ sizes: [CGSize]) -> CGFloat {
        sizes.reduce(CGFloat(0)) { $0 + $1.width } + spacing * CGFloat(max(0, sizes.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let whole = onOneLine(ideal)
        guard let width = proposal.width, width.isFinite else {
            return CGSize(width: whole, height: ideal.map { $0.height }.max() ?? 0)
        }
        if whole <= width + 0.5 {
            return CGSize(width: width, height: ideal.map { $0.height }.max() ?? 0)
        }
        let rows = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: rows.reduce(CGFloat(0), +) + lineSpacing * CGFloat(max(0, rows.count - 1)) + wrappedBottom)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let whole = onOneLine(ideal)
        if whole <= bounds.width + 0.5 {
            // The room left over goes between the first view and the others.
            var x = bounds.minX
            for (i, v) in subviews.enumerated() {
                let size = ideal[i]
                v.place(at: CGPoint(x: x, y: bounds.minY + (bounds.height - size.height) / 2), anchor: .topLeading, proposal: ProposedViewSize(size))
                x += size.width + spacing
                if i == 0 { x += max(0, bounds.width - whole) }
            }
            return
        }
        var y = bounds.minY
        for v in subviews {
            let line = ProposedViewSize(width: bounds.width, height: nil)
            v.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: line)
            y += v.sizeThatFits(line).height + lineSpacing
        }
    }
}

/// Small coloured capsule label.
struct Chip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.acCaption2.weight(.semibold))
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

/// Red text for an action that deletes (UX rule R11): no border, never
/// beside the primary button, always followed by a confirmation.
struct DangerTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.loss)
            .padding(.vertical, 4)
            .padding(.horizontal, 2)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

// MARK: - Explanations and states

/// A "?" that opens a short explanation in a popover: the place for every
/// paragraph that used to sit under a control or at the foot of a page
/// (UX rule R3). Closes on Escape, on a click outside, or on a second click.
/// `label` names it (tooltip and accessibility), as "Come farlo in gioco".
struct HelpTip: View {
    let text: String
    let label: String?
    @State private var shown = false

    init(_ text: String, label: String? = nil) {
        self.text = text
        self.label = label
    }

    var body: some View {
        Button {
            shown.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.acSystem(size: 13))
                .foregroundStyle(shown ? AnyShapeStyle(Color.gold) : AnyShapeStyle(HierarchicalShapeStyle.tertiary))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label ?? L("Spiegazione", "Explanation"))
        .accessibilityLabel(label ?? L("Spiegazione", "Explanation"))
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text)
                .font(.acCallout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(12)
                .frame(width: 340, alignment: .leading)
        }
    }
}

/// A "?" as `HelpTip` whose popover holds a view rather than one
/// paragraph: the numbers behind a panel, with a small table.
struct HelpPopover<Content: View>: View {
    let label: String?
    let content: Content
    @State private var shown = false

    init(label: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        Button {
            shown.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.acSystem(size: 13))
                .foregroundStyle(shown ? AnyShapeStyle(Color.gold) : AnyShapeStyle(HierarchicalShapeStyle.tertiary))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label ?? L("Spiegazione", "Explanation"))
        .accessibilityLabel(label ?? L("Spiegazione", "Explanation"))
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            content
                .font(.acCallout)
                .textSelection(.enabled)
                .padding(12)
                .frame(width: 360, alignment: .leading)
        }
    }
}

/// The tone of a state (UX rule R5): fine, attention, broken, not set, news.
enum StatusTone {
    case ok, warn, err, off, gold

    var color: Color {
        switch self {
        case .ok: return .profit
        case .warn: return .caution
        case .err: return .loss
        case .off: return .muted
        case .gold: return .gold
        }
    }

    /// Filled, for chips.
    var symbol: String {
        switch self {
        case .ok: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.circle.fill"
        case .err: return "xmark.circle.fill"
        case .off: return "circle.dashed"
        case .gold: return "arrow.down.circle.fill"
        }
    }

    /// Outlined, for the Settings status strip.
    var outline: String {
        switch self {
        case .ok: return "checkmark.circle"
        case .warn: return "exclamationmark.circle"
        case .err: return "xmark.circle"
        case .off: return "circle.dashed"
        case .gold: return "arrow.down.circle"
        }
    }
}

/// A state as a chip: a symbol and a short value ("Aggiornato", "2 h fa").
struct StatusChip: View {
    let tone: StatusTone
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: tone.symbol).font(.acSystem(size: 10, weight: .semibold))
            Text(text).font(.acSystem(size: 11, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 1)
        .background(tone.color.opacity(0.16), in: Capsule())
        .foregroundStyle(tone.color)
        .fixedSize()
    }
}

/// One item of the Settings status strip: what, its state, the tab it opens.
struct StatusItem {
    let key: String
    let tone: StatusTone
    let value: String
    let tab: String
    var busy = false
}

/// Prices, game, addon and Battle.net at a glance, above the Settings tabs:
/// each item opens its tab.
struct SettingsStatus: View {
    let items: [StatusItem]
    let open: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                if i > 0 { Divider().padding(.vertical, 10) }
                Button { open(item.tab) } label: {
                    HStack(spacing: 10) {
                        if item.busy {
                            ProgressView().controlSize(.small).frame(width: 18, height: 18)
                        } else {
                            Image(systemName: item.tone.outline).font(.acSystem(size: 18)).foregroundStyle(item.tone.color)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.key).font(.acSystem(size: 10.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(Color.muted)
                            Text(item.value).font(.acSystem(size: 13, weight: .medium)).lineLimit(1).help(item.value)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(height: 58)
        .card()
    }
}

// MARK: - Tabs

struct PageTab: Identifiable {
    let id: String
    let title: String
    /// What the tab is for, as its tooltip.
    var help: String? = nil
}

/// Sections of a page as underlined tabs (UX rule R8: tabs switch sections,
/// a segmented control only chooses a value). The same look as the Windows
/// app's `.tabs`: 13.5 pt, the selected one semibold with a gold underline.
struct TabBar: View {
    let tabs: [PageTab]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs) { t in
                let on = selection == t.id
                Button { selection = t.id } label: {
                    Text(t.title)
                        .font(.acSystem(size: 13.5, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Color.primary : Color.muted)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(Color.gold).frame(height: 2).opacity(on ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.help ?? t.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// The Settings tab bar of the spec: the same control as every page's tabs.
typealias SettingsTabBar = TabBar

// MARK: - Settings rows

/// A Settings group: a small-caps title with its "?" and a trailing link,
/// over a card of rows (a grouped `Form` section).
struct SettingsGroup<Content: View>: View {
    let title: String?
    let help: String?
    let trailing: AnyView?
    let content: Content

    init(_ title: String? = nil, help: String? = nil, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.help = help
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        Section {
            content
        } header: {
            if let title {
                HStack(spacing: 4) {
                    Text(title).font(.acSystem(size: 11, weight: .semibold)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.muted)
                    if let help { HelpTip(help) }
                    Spacer()
                    if let trailing { trailing.font(.acCallout) }
                }
            }
        }
    }
}

/// One Settings row: a short label (with its "?"), one line of helper text
/// under it, the control on the right. The value lives in the control,
/// never in the label (UX rule R4). `helpContent` puts a view behind the
/// "?" in place of `help` (text with a small table), as `Panel` does.
struct SettingRow<Control: View>: View {
    let label: String
    let help: String?
    let helpContent: AnyView?
    let helper: String?
    let caution: Bool
    let mono: Bool
    /// The helper on as many lines as it needs (a sentence that must be
    /// read whole), not one line with the rest in its tooltip.
    let wrap: Bool
    let link: (title: String, url: URL)?
    let control: Control

    init(_ label: String, help: String? = nil, helpContent: AnyView? = nil, helper: String? = nil, caution: Bool = false, mono: Bool = false,
         wrap: Bool = false, link: (title: String, url: URL)? = nil, @ViewBuilder control: () -> Control) {
        self.label = label
        self.help = help
        self.helpContent = helpContent
        self.helper = helper
        self.caution = caution
        self.mono = mono
        self.wrap = wrap
        self.link = link
        self.control = control()
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) { control }
                .fixedSize()
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 2) {
                    Text(label).font(.acSystem(size: 13, weight: .medium))
                    if let help {
                        HelpTip(help)
                    } else if let helpContent {
                        HelpPopover { helpContent }
                    }
                }
                if helper != nil || link != nil {
                    HStack(spacing: 4) {
                        if let helper {
                            Text(helper)
                                .font(mono ? Font.acSystem(size: 11.5, weight: .regular, design: .monospaced) : Font.acCaption)
                                .foregroundStyle(caution ? Color.caution : Color.muted)
                                .lineLimit(wrap ? nil : 1)
                                .fixedSize(horizontal: false, vertical: wrap)
                                .truncationMode(mono ? .middle : .tail)
                                .textSelection(.enabled)
                                .help(helper)
                        }
                        if let link {
                            Link(destination: link.url) {
                                HStack(spacing: 2) {
                                    Text(link.title)
                                    Image(systemName: "arrow.up.right")
                                }
                            }
                            .font(.acCaption)
                        }
                    }
                }
            }
        }
    }
}

/// A number typed or stepped: committed on Return and when the field loses
/// focus, kept within its range and on its step. Accepts "5,5" and "5.5";
/// text that is not a number turns the border red and goes back on blur.
struct NumberField: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let decimals: Int
    let unit: String
    let onCommit: (Double) -> Void
    @State private var text = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    init(value: Double, range: ClosedRange<Double>, step: Double = 1, decimals: Int = 0, unit: String, onCommit: @escaping (Double) -> Void) {
        self.value = value
        self.range = range
        self.step = step
        self.decimals = decimals
        self.unit = unit
        self.onCommit = onCommit
    }

    var body: some View {
        HStack(spacing: 6) {
            TextField("", text: $text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .font(.acBody.monospacedDigit())
                .frame(width: 76)
                .focused($focused)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.loss, lineWidth: 1).opacity(invalid ? 1 : 0))
                .onSubmit { commit(revert: false) }
                .onChange(of: focused) {
                    if !focused { commit(revert: true) }
                }
            Text(unit).foregroundStyle(Color.muted).frame(minWidth: 34, alignment: .leading)
            Stepper("", value: Binding(get: { value }, set: { v in onCommit(clamp(v)) }), in: range, step: step)
                .labelsHidden()
        }
        .onAppear { text = format(value) }
        .onChange(of: value) {
            if !focused {
                text = format(value)
                invalid = false
            }
        }
    }

    private func commit(revert: Bool) {
        guard let v = parse(text) else {
            if revert {
                text = format(value)
                invalid = false
            } else {
                invalid = true
            }
            return
        }
        let c = clamp(v)
        invalid = false
        text = format(c)
        if c != value { onCommit(c) }
    }

    private func clamp(_ v: Double) -> Double {
        let stepped = step > 0 ? ((v - range.lowerBound) / step).rounded() * step + range.lowerBound : v
        return min(max(stepped, range.lowerBound), range.upperBound)
    }

    private func parse(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let v = Double(t), v.isFinite else { return nil }
        return v
    }

    private func format(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(decimals)).grouping(.never).locale(Fmt.locale))
    }
}

/// A slider with its value beside it: the value follows the drag, the
/// setting is written when the drag ends.
struct SliderField: View {
    let value: Double
    let range: ClosedRange<Double>
    let shown: (Double) -> String
    let onCommit: (Double) -> Void
    @State private var live: Double?

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { live ?? value }, set: { v in live = v }), in: range, onEditingChanged: { editing in
                if !editing, let v = live {
                    live = nil
                    onCommit(v)
                }
            })
            .labelsHidden()
            .frame(width: 200)
            Text(shown(live ?? value)).monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
}

/// A title with a chevron that turns when open (`link`: gold, as in
/// "Dettagli ▸" in a row's control column). The caller shows what it opens.
struct Disclosure: View {
    let title: String
    let summary: String?
    @Binding var isOpen: Bool
    let link: Bool

    init(_ title: String, summary: String? = nil, isOpen: Binding<Bool>, link: Bool = false) {
        self.title = title
        self.summary = summary
        self._isOpen = isOpen
        self.link = link
    }

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { isOpen.toggle() }
        } label: {
            HStack(spacing: 6) {
                if !link { chevron }
                Text(title)
                    .fontWeight(link ? .regular : .medium)
                    .foregroundStyle(link ? Color.gold : Color.primary)
                if let summary {
                    Text(summary).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                }
                if link { chevron }
                if !link { Spacer(minLength: 0) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? L("aperto", "open") : L("chiuso", "closed"))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.acSystem(size: 11, weight: .semibold))
            .foregroundStyle(link ? Color.gold : Color.muted)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
    }
}
