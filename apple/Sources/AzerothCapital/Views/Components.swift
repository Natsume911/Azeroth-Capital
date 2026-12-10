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
                if let icon { Image(systemName: icon).font(.caption).foregroundStyle(Color.gold) }
                Text(title).font(.system(size: 10.5, weight: .semibold)).tracking(1.1).textCase(.uppercase).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8).help(title)
                if let help { HelpTip(help) }
            }
            valueText
                .font(.system(size: 24, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            if let badge { Chip(text: badge, color: .caution) }
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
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
                Text(title).font(.system(size: 11, weight: .semibold)).tracking(1.2).textCase(.uppercase).foregroundStyle(.secondary)
                if let help {
                    HelpTip(help, label: helpLabel)
                } else if let helpContent {
                    HelpPopover(label: helpLabel) { helpContent }
                }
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
                .font(.body.monospacedDigit())
                .foregroundStyle(Color.signed(copper))
        } else {
            Text(coins: copper).font(.body.monospacedDigit())
        }
    }
}

/// An outcome by the rules every page follows (`Fmt.band`): the median and
/// its band, coloured as a gain or a loss, with how often it loses when
/// `loss` and the tag of the player's own results behind it (`Fmt.ownTag`);
/// without a band, the mean in coins with a small tag saying why; without
/// an outcome, `fallback` as the page showed it before, with no tag.
/// `stacked`: the tags or the odds on a second line (table cells).
struct OutcomeText: View {
    let outcome: OutcomeInfo?
    let fallback: Int64
    /// A gain with its `+` (off for a sale or a cost).
    var signed = true
    var loss = false
    var stacked = false
    /// Gains and losses in their colours (off for amounts that are
    /// neither, as what a sale brings or what a path costs).
    var tinted = true

    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .trailing, spacing: 2) {
                    main
                    second
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    main
                    second
                }
            }
        }
        .lineLimit(1)
        .help(Fmt.outcome(outcome, fallback: fallback, signed: signed, loss: loss))
    }

    /// The median and its band, or the mean.
    private var main: Text {
        if let band = Fmt.band(outcome, signed: signed) {
            return Text(verbatim: band).fontWeight(.medium).monospacedDigit().foregroundStyle(color(outcome?.p50 ?? 0))
        }
        let value = outcome?.mean ?? fallback
        let amount: Text = signed ? Text(signedCoins: value) : Text(coins: value)
        return amount.monospacedDigit().foregroundStyle(color(value))
    }

    /// How often the band loses (with `loss`) and the player's own results
    /// behind it (`tarato su 43 tuoi lotti`, `verificato: 24 su 30 nella
    /// fascia`) on one line; or why there is no band.
    @ViewBuilder
    private var second: some View {
        if Fmt.hasBand(outcome) {
            let odds: String? = loss ? Fmt.lossOdds(outcome) : nil
            let own: String? = Fmt.ownTag(outcome)
            if odds != nil || own != nil {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let odds {
                        Text(odds).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                    if let own {
                        OutcomeTag(text: own)
                    }
                }
            }
        } else if let tag = Fmt.evidenceTag(outcome) {
            OutcomeTag(text: tag)
        }
    }

    private func color(_ v: Int64) -> Color { tinted ? Color.signed(v) : Color.primary }
}

/// A small outlined tag beside an outcome: why it has no band (`stima
/// iniziale`, `non stimabile`, `non misurato`), or the player's own results
/// behind its band (`tarato su 43 tuoi lotti`).
struct OutcomeTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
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

/// An empty page: one title, one line of why, one action (UX rule R10).
/// A longer explanation goes behind the "?" beside the title.
struct EmptyState: View {
    let icon: String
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
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Text(title).font(.headline)
                if let help { HelpTip(help) }
            }
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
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
            Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(text)
            if let action { Button(action.title, action: action.run).buttonStyle(GoldLink()).font(.callout).fixedSize() }
            Spacer(minLength: 0)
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
/// `onCommit` runs after Return has set the amount (Return computes).
struct MoneyField: View {
    let title: String
    @Binding var copper: Int64?
    var onCommit: (() -> Void)? = nil
    @State private var text = ""

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.roundedBorder)
            .frame(width: 140)
            .onAppear { text = copper.map { Fmt.coins($0) } ?? "" }
            .onSubmit {
                copper = text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : parseMoney(text: text)
                onCommit?()
            }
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
                .font(.system(size: 13))
                .foregroundStyle(shown ? AnyShapeStyle(Color.gold) : AnyShapeStyle(HierarchicalShapeStyle.tertiary))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label ?? L("Spiegazione", "Explanation"))
        .accessibilityLabel(label ?? L("Spiegazione", "Explanation"))
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text)
                .font(.callout)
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
                .font(.system(size: 13))
                .foregroundStyle(shown ? AnyShapeStyle(Color.gold) : AnyShapeStyle(HierarchicalShapeStyle.tertiary))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label ?? L("Spiegazione", "Explanation"))
        .accessibilityLabel(label ?? L("Spiegazione", "Explanation"))
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            content
                .font(.callout)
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
        case .off: return .secondary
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
            Image(systemName: tone.symbol).font(.system(size: 10, weight: .semibold))
            Text(text).font(.system(size: 11, weight: .semibold)).lineLimit(1)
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
                            Image(systemName: item.tone.outline).font(.system(size: 18)).foregroundStyle(item.tone.color)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.key).font(.system(size: 10.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary)
                            Text(item.value).font(.system(size: 13, weight: .medium)).lineLimit(1).help(item.value)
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
                        .font(.system(size: 13.5, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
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
                    Text(title).font(.system(size: 11, weight: .semibold)).tracking(1.2).textCase(.uppercase).foregroundStyle(.secondary)
                    if let help { HelpTip(help) }
                    Spacer()
                    if let trailing { trailing.font(.callout) }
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
                    Text(label).font(.system(size: 13, weight: .medium))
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
                                .font(mono ? Font.system(size: 11.5, weight: .regular, design: .monospaced) : Font.caption)
                                .foregroundStyle(caution ? Color.caution : Color.secondary)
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
                            .font(.caption)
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
                .font(.body.monospacedDigit())
                .frame(width: 76)
                .focused($focused)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.loss, lineWidth: 1).opacity(invalid ? 1 : 0))
                .onSubmit { commit(revert: false) }
                .onChange(of: focused) {
                    if !focused { commit(revert: true) }
                }
            Text(unit).foregroundStyle(.secondary).frame(minWidth: 34, alignment: .leading)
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
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(link ? Color.gold : Color.secondary)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
    }
}
