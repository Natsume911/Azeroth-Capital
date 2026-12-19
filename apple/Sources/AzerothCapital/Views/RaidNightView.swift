import SwiftUI
import CapitalCore

/// The raid night on the home page, under the stock for the reset: what a
/// character's own raid nights use up (the addon counts, inside raid
/// instances, the consumables that leave the bags; moves are not use), a
/// typical night at today's prices, craft or buy for each consumable, the
/// trend of two weeks of prices and the one line that says when to stock
/// up. Before any night is recorded: one sentence, nothing else. The same
/// card as the Windows app's (desktop/src/pages/RaidNight.tsx).
struct RaidNightPanel: View {
    @EnvironmentObject var model: AppModel
    /// The raid night (`raid_night`), loaded on its own.
    @State private var info: RaidNightInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let r = info {
                panel(r)
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task(id: "\(model.revision)|\(model.market.house)|\(model.craftingCharacter ?? "")") { await load() }
    }

    private func load() async {
        let market = model.market
        let character = model.craftingCharacter
        info = await model.quietCall { try $0.raidNight(market: market, characterId: character) }
    }

    private func panel(_ r: RaidNightInfo) -> some View {
        let title = L("Serata di raid", "Raid night")
        return Panel(title: r.character.map { title + " · " + $0 } ?? title,
                     help: r.nights > 0 ? r.note : nil, helpLabel: L("Come si misura", "How it is measured")) {
            if r.nights == 0 {
                EmptyLine(text: r.headline)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("Una serata tipica, ai prezzi di oggi", "A typical night, at today's prices"))
                                .font(.acCaption.weight(.medium)).foregroundStyle(Color.muted)
                            Text(r.headline).font(.acTitle2.weight(.semibold)).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(r.detail).font(.acCaption).foregroundStyle(Color.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        if r.trend.count >= 2 {
                            Sparkline(values: r.trend.map(\.total))
                                .frame(width: 96, height: 28)
                                .help(r.trendText ?? "")
                        }
                    }
                    if let s = r.stockUp {
                        Button { model.openItem(s.itemId, name: s.name) } label: {
                            Label(s.text, systemImage: "cart")
                                .font(.acCallout.weight(.medium))
                                .foregroundStyle(Color.profit)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(.plain)
                        .help(Lf("Comprate ora costano {saving} meno che al prezzo solito.", "Bought now they cost {saving} less than at the usual price.", ["saving": "\(Fmt.coins(s.saving))"]))
                    }
                    table(r.lines)
                    if let trend = r.trendText {
                        Text(trend).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// One row a consumable: how many a night, what buying and crafting a
    /// unit cost, the cheaper way, a night of it; its sentence on hover, a
    /// click opens it.
    private func table(_ lines: [RaidNightLineInfo]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            GridRow {
                Text(L("Consumabile", "Consumable"))
                Text(L("A serata", "A night")).gridColumnAlignment(.trailing)
                Text(L("Comprare", "Buy")).gridColumnAlignment(.trailing)
                Text(L("Creare", "Craft")).gridColumnAlignment(.trailing)
                Text(L("Conviene", "Cheaper"))
                Text(L("Una serata", "Its night")).gridColumnAlignment(.trailing)
            }
            .font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
            ForEach(lines, id: \.itemId) { l in
                GridRow {
                    Button { model.openItem(l.itemId, name: l.name) } label: {
                        Text(verbatim: l.name).lineLimit(1).truncationMode(.tail)
                    }
                    .buttonStyle(.plain)
                    Text(verbatim: Self.units(l.perNight)).monospacedDigit()
                    Text(coins: l.buyUnit).monospacedDigit()
                    Text(coins: l.craftUnit).monospacedDigit()
                    Text(verbatim: Self.cheaper(l)).foregroundStyle(l.cheaper == "craft" ? Color.profit : Color.muted)
                    Text(coins: l.nightBest).monospacedDigit()
                }
                .font(.acCallout)
                .help(l.text)
            }
        }
    }

    /// Units a night as the language writes them: «3», «1,5» / «1.5».
    static func units(_ u: Double) -> String {
        if abs(u - u.rounded()) < 1e-9 { return String(Int64(u.rounded())) }
        let s = String(format: "%.1f", u)
        return Lang.decimalSeparator == "." ? s : s.replacingOccurrences(of: ".", with: Lang.decimalSeparator)
    }

    /// The cheaper way and what it saves a unit: «creare −9s», «comprare».
    static func cheaper(_ l: RaidNightLineInfo) -> String {
        switch l.cheaper {
        case "craft": return L("creare", "craft") + (l.savingUnit.map { " −" + Fmt.coins($0) } ?? "")
        case "buy": return L("comprare", "buy") + (l.savingUnit.flatMap { $0 > 0 ? " −" + Fmt.coins($0) : nil } ?? "")
        default: return l.craftUnit == nil ? L("comprare", "buy") : "—"
        }
    }
}
