import Charts
import SwiftUI
import CapitalCore

extension CrossTrade: Identifiable { public var id: String { "\(itemId)-\(buy)-\(sell)" } }
extension CrossStock: Identifiable { public var id: UInt32 { itemId } }
extension CrossHouse: Identifiable { public var id: String { house } }
extension CrossHouseItem: Identifiable { public var id: String { house } }

/// The three auction houses of the character's region and ruleset side by
/// side: the best trade it can make now, its gold over the trades that pay,
/// every trade with its costs and what it rests on, where to sell what it
/// holds, and one item across the houses.
struct MarketsView: View {
    @EnvironmentObject var model: AppModel
    @State private var data: CrossMarket?
    @State private var loaded = false
    @State private var tab = "plan"
    @State private var selected: String?
    /// Column-header sorting of the trades (both tabs) and of the stock;
    /// empty keeps the engine's order.
    @State private var tradeOrder: [KeyPathComparator<CrossTrade>] = []
    @State private var stockOrder: [KeyPathComparator<CrossStock>] = []
    @State private var kind = "all"
    @State private var onlyMine = true
    @State private var item: CrossItem?
    @State private var query = ""
    /// Items whose name matches the search of "Un oggetto", to pick from.
    @State private var matches: [MarketRow] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let d = data {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    bestPanel(d)
                    HStack(alignment: .top, spacing: Theme.gap) {
                        ForEach(d.houses) { h in houseTile(h) }
                    }
                }
                .padding(.horizontal, Theme.page).padding(.top, Theme.page).padding(.bottom, 12)
                bar(d)
                Divider()
                content(d)
            } else if loaded {
                EmptyState(icon: "arrow.triangle.swap", art: .scale, title: L("Nessun confronto disponibile", "No comparison available"),
                           message: L("Aggiorna i prezzi: il confronto usa le tre case d'aste della stessa regione e dello stesso tipo di reame.",
                                      "Refresh the prices: the comparison uses the three auction houses of the same region and ruleset."))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(model.revision)|\(model.market.region)|\(model.market.ruleset)|\(model.craftingCharacter ?? "")") { await load() }
    }

    private func load() async {
        let market = model.market
        let character = model.craftingCharacter
        data = await model.quietCall { try $0.crossMarket(market: market, characterId: character) }
        loaded = true
        if let id = item?.itemId { await compare(id) }
    }

    private func compare(_ id: UInt32) async {
        let market = model.market
        let character = model.craftingCharacter
        let found = await model.quietCall { try $0.crossItem(market: market, itemId: id, characterId: character) }
        item = found ?? nil
    }

    // ---------------------------------------------------------- the answer

    /// The answer: the best trade as figures (what, where, how much, how
    /// long), the engine's sentence only when there is none.
    private func bestPanel(_ d: CrossMarket) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("La migliore operazione ora", "The best trade now"))
                    .font(.acSystem(size: 11, weight: .semibold)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.gold)
                Spacer()
                Text(who(d)).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1).help(who(d))
            }
            if let o = d.plan.first {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(o.name).font(.acTitle2.weight(.semibold)).lineLimit(1)
                    Chip(text: Self.route(o), color: .gold)
                    Spacer(minLength: 8)
                    Button(L("Confronta le case", "Compare the houses")) { compareHouses(o) }
                }
                HStack(alignment: .top, spacing: 28) {
                    heroFigure(L("Quantità", "Quantity"), Text(Fmt.int(o.quantity)))
                    heroFigure(L("Spendi", "You spend"), Text(coins: o.buyTotal))
                    heroFigure(L("Prezzo l'uno", "Price each"), Text(coins: o.buyUnit))
                    profitFigure(o)
                    heroFigure(L("Tempo", "Time"), Text(verbatim: "~" + Fmt.days(o.daysToSell)))
                }
                Text(o.route).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1).help(o.route)
            } else {
                Text(d.best).font(.acCallout).fixedSize(horizontal: false, vertical: true).lineLimit(3)
            }
            if !d.missing.isEmpty {
                Label(Lf("Mancano prezzi recenti per: {missing}. Aggiorna il mercato.",
                         "No recent prices for: {missing}. Refresh the market.", ["missing": d.missing.joined(separator: ", ")]),
                      systemImage: "exclamationmark.triangle")
                    .font(.acCaption).foregroundStyle(Color.caution).lineLimit(1)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Color.gold.opacity(0.45), lineWidth: 1))
    }

    /// The profit of the best trade: its median in compact money with its
    /// return beside it (`+4 g (20 %)`) and the band under it (`(tra 1 e
    /// 6)`) once the destination's tables passed, with the player's own
    /// results behind the range when they bear on it; else the mean with
    /// why there is no range (`non misurato` where its sales are an
    /// estimate). How often it loses under it, from 2 in 10. The band in
    /// full coins is the tooltip.
    private func profitFigure(_ o: CrossTrade) -> some View {
        let parts = Fmt.bandParts(o.outcome)
        let value = Fmt.median(o.outcome, fallback: o.netProfit)
        return VStack(alignment: .leading, spacing: 2) {
            Text(L("Profitto", "Profit")).font(.acCaption).foregroundStyle(Color.muted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: parts?.median ?? Fmt.compactCoins(value, signed: true)).foregroundStyle(Color.signed(value))
                if let tag = Fmt.evidenceTag(o.outcome) { OutcomeTag(text: tag) }
                if let own = Fmt.ownTag(o.outcome) { OutcomeTag(text: own) }
                Text(verbatim: "(\(Fmt.ratio(o.roi)))").foregroundStyle(Color.muted)
            }
            .font(.acTitle3.monospacedDigit().weight(.semibold))
            if let range = parts?.range {
                Text(verbatim: range).font(.acCaption.monospacedDigit()).foregroundStyle(Color.muted)
            }
            if let odds = Fmt.lossLine(o.outcome) {
                Text(odds).font(.acCaption).foregroundStyle(Color.caution)
            }
        }
        .help(Fmt.outcomeTip(o.outcome, fallback: o.netProfit).joined(separator: "\n"))
    }

    private func heroFigure(_ label: String, _ value: Text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.acCaption).foregroundStyle(Color.muted)
            value.font(.acTitle3.monospacedDigit().weight(.semibold))
        }
    }

    private func compareHouses(_ o: CrossTrade) {
        query = String(o.itemId)
        matches = []
        tab = "compare"
        Task { await compare(o.itemId) }
    }

    private func who(_ d: CrossMarket) -> String {
        if d.character.isEmpty {
            return L("Nessun personaggio importato: ogni casa è guardata come raggiungibile.", "No character imported: every house is looked at as reachable.")
        }
        let alt = d.otherFactionCharacter ? L(" · hai un personaggio dell'altra fazione", " · you have a character of the other faction") : ""
        return "\(d.character) · \(Self.houseName(d.home)) · \(Fmt.coins(d.capital))\(alt)"
    }

    static func houseName(_ h: String) -> String {
        h == "alliance" ? L("Alleanza", "Alliance") : (h == "horde" ? L("Orda", "Horde") : (h == "neutral" ? "Blackwater" : "—"))
    }

    // -------------------------------------------------------------- houses

    /// Three figures per house and how it is reached; the rest behind the
    /// card's "?".
    private func houseTile(_ h: CrossHouse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text(h.name).font(.acHeadline).lineLimit(1).fixedSize()
                HelpTip(houseDetail(h), label: L("Altri dati della casa", "More about the house"))
                Spacer(minLength: 4)
                accessChip(h.access)
            }
            HStack(alignment: .top, spacing: 8) {
                fact(L("In vendita", "Listed"), Text(coins: h.listedValue))
                fact(L("Scambi/giorno", "Sold a day"), Text(coins: h.turnoverPerDay), note: Self.salesName(h.sales))
                fact(L("Taglio", "Cut"), Text(Fmt.percent(h.cutPercent, signed: false, digits: 0)))
            }
            if let factor = h.houseFactor, factor.isFinite, factor > 0 {
                let line = Self.houseFactorText(factor)
                Text(line).font(.acCaption2).foregroundStyle(Color.muted).lineLimit(1).help(line)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card()
    }

    /// What the card leaves out: supply, changes, auctions and how far the
    /// data can be trusted.
    private func houseDetail(_ h: CrossHouse) -> String {
        var parts = [L("Offerta", "Supply") + ": " + Fmt.days(h.daysOfSupply)]
        if h.change24h != nil || h.change7d != nil {
            parts.append(L("24 h · 7 gg", "24 h · 7 d") + ": " + Fmt.percent(h.change24h.map { $0 * 100 }) + " · " + Fmt.percent(h.change7d.map { $0 * 100 }))
        }
        parts.append(Lf("Aste: {auctions} su {items} oggetti", "Auctions: {auctions} over {items} items", ["auctions": "\(Fmt.int(h.auctions))", "items": "\(Fmt.int(h.items))"]))
        let age = Fmt.age(Int64(Date().timeIntervalSince1970) - h.ageSecs)
        parts.append(Lf("Dati {confidence}/100 · prezzi di {age}", "Data {confidence}/100 · prices from {age}", ["confidence": "\(h.confidence)", "age": "\(age)"]))
        parts.append(L("Affidabilità dei dati: freschezza, origine delle vendite, storico, numero di aste.",
                       "Data confidence: freshness, where the sales come from, history, number of auctions."))
        return parts.joined(separator: "\n")
    }

    private func fact(_ label: String, _ value: Text, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.acCaption2).foregroundStyle(Color.muted).lineLimit(1).help(label)
            value.font(.acCallout.monospacedDigit().weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            if let note { Text(note).font(.acCaption2).foregroundStyle(Color.faint).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func accessChip(_ access: String) -> some View {
        switch access {
        case "direct": return Chip(text: L("ci arrivi", "in reach"), color: .profit)
        case "with_alt": return Chip(text: L("con un alt", "with an alt"), color: .caution)
        default: return Chip(text: L("fuori portata", "out of reach"), color: .muted)
        }
    }

    /// `vendite regionali × 1,8 (casa grande)`: the factor the region's sales
    /// a day are sized by at this house, with its size when it is far from
    /// the average.
    static func houseFactorText(_ factor: Double) -> String {
        let n = Fmt.number(factor, digits: 1)
        if factor >= 1.2 { return Lf("vendite regionali × {n} (casa grande)", "region's sales × {n} (a large house)", ["n": "\(n)"]) }
        if factor <= 0.8 { return Lf("vendite regionali × {n} (casa piccola)", "region's sales × {n} (a small house)", ["n": "\(n)"]) }
        return Lf("vendite regionali × {n}", "region's sales × {n}", ["n": "\(n)"])
    }

    static func salesName(_ s: String) -> String {
        switch s {
        case "measured": return L("vendite misurate", "sales measured")
        case "regional": return L("media regionale", "regional average")
        case "scaled": return L("stima", "estimate")
        default: return L("vendite non note", "sales not known")
        }
    }

    // ----------------------------------------------------------------- bar

    private static var tabs: [PageTab] {
        [
            PageTab(id: "plan", title: L("Il tuo oro", "Your gold")),
            PageTab(id: "trades", title: L("Tutte le operazioni", "Every trade")),
            PageTab(id: "stock", title: L("Vendi ciò che hai", "Sell what you hold")),
            PageTab(id: "categories", title: L("Categorie", "Categories")),
            PageTab(id: "compare", title: L("Un oggetto", "One item")),
        ]
    }

    /// What the tab shown needs explaining: its columns, or how it counts.
    private var tabHelp: String? {
        switch tab {
        case "plan", "trades":
            return L("Punti: punteggio da 0 a 100: margine, resa, liquidità, dati, tempo, stabilità e spazio, pesati come in Impostazioni.", "Score: from 0 to 100: margin, return, liquidity, data, time, stability and room, weighted as in Settings.")
                + "\n" + L("Resa: profitto netto sul capitale impegnato.", "Return: net profit over the capital tied up.")
                + "\n" + L("Tempo: giorni stimati per vendere tutto al ritmo del mercato.", "Time: estimated days to sell it all at the market's pace.")
                + "\n" + L("Dati: affidabilità dei dati da 0 a 100: freschezza, origine delle vendite, storico.", "Data: data confidence from 0 to 100: freshness, where the sales come from, history.")
        case "stock":
            return L("Netto dopo il taglio della casa d'aste e il deposito che ci si aspetta di perdere. Un'altra casa è consigliata solo se rende almeno il 10% in più.",
                     "Net after the house's cut and the deposit expected to be lost. Another house is advised only when it brings at least 10% more.")
        case "categories":
            return L("Dove costa meno ogni categoria: 1,00× è la casa più economica, 1,20× costa il 20% in più (mediana degli oggetti che si vendono). Sotto: liquidità mediana da 0 a 100 e numero di oggetti.",
                     "Where each category costs least: 1.00× is the cheapest house, 1.20× costs 20% more (median of the items that sell). Below: median liquidity from 0 to 100 and number of items.")
        default:
            return nil
        }
    }

    private func bar(_ d: CrossMarket) -> some View {
        SplitBar(spacing: 12) {
            HStack(spacing: 12) {
                TabBar(tabs: Self.tabs, selection: $tab)
                if let help = tabHelp { HelpTip(help) }
            }
            WrapRow(spacing: 12, lineSpacing: 6, centered: true) {
                if tab == "trades" {
                    Toggle(L("Solo quelle che posso fare", "Only those I can make"), isOn: $onlyMine).toggleStyle(.checkbox)
                    Picker("", selection: $kind) {
                        Text(L("Ogni tipo", "Every kind")).tag("all")
                        Text(L("Flip immediato", "Immediate flip")).tag("immediate_flip")
                        Text(L("Alta liquidità", "High liquidity")).tag("high_liquidity")
                        Text(L("Arbitraggio", "Arbitrage")).tag("cross_market_arbitrage")
                        Text(L("Poca concorrenza", "Low competition")).tag("low_competition")
                        Text(L("Speculativa", "Speculative")).tag("speculative")
                        Text(L("Mercato saturo", "Saturation risk")).tag("saturation_risk")
                        Text(L("Capitale fermo", "Capital trap")).tag("capital_trap")
                        Text(L("Non raggiungibile", "Out of reach")).tag("inaccessible")
                    }
                    .fixedSize()
                }
                if tab == "compare" {
                    // A name (searched as on the Market page) or an item's number.
                    TextField(L("Nome o numero dell'oggetto", "Item name or number"), text: $query)
                        .textFieldStyle(.roundedBorder).frame(width: 220)
                        .onSubmit { Task { await findItem() } }
                }
            }
        }
        .padding(.horizontal, Theme.page)
    }

    /// The item typed in "Un oggetto": its number compares it at once; a
    /// name lists the matches to pick (one match is compared at once).
    private func findItem() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if let id = UInt32(q) {
            matches = []
            await compare(id)
            return
        }
        let market = model.market
        let found = await model.quietCall { try $0.marketTable(market: market, query: q, sort: "turnover", limit: 12, category: "", liquidOnly: false) }
        let rows = found?.rows ?? []
        if rows.count == 1, let only = rows.first {
            matches = []
            await compare(only.itemId)
        } else {
            matches = rows
            if rows.isEmpty { model.status = L("Nessun oggetto con questo nome.", "No item with this name.") }
        }
    }

    @ViewBuilder
    private func content(_ d: CrossMarket) -> some View {
        switch tab {
        case "trades":
            trades(filtered(d.opportunities),
                   emptyTitle: L("Nessuna operazione con questi filtri", "No trade with these filters"),
                   emptyMessage: L("Togli un filtro, o aggiorna i prezzi delle tre case.", "Remove a filter, or refresh the prices of the three houses."))
        case "stock": stock(d)
        case "categories": categories(d)
        case "compare": comparison
        default:
            trades(d.plan,
                   emptyTitle: L("Niente da fare ora con il tuo oro", "Nothing to do with your gold now"),
                   emptyMessage: L("Il perché è scritto in alto. Guarda Tutte le operazioni per vedere quelli scartati.", "The reason is written above. Look at Every trade to see the ones left out."))
        }
    }

    private func filtered(_ rows: [CrossTrade]) -> [CrossTrade] {
        rows.filter { o in (!onlyMine || o.access == "direct") && (kind == "all" || o.kind == kind) }
    }

    // -------------------------------------------------------------- trades

    private func trades(_ rows: [CrossTrade], emptyTitle: String, emptyMessage: String) -> some View {
        HStack(spacing: 0) {
            if rows.isEmpty {
                EmptyState(icon: "arrow.triangle.swap", art: .scale, title: emptyTitle, message: emptyMessage)
            } else {
                let scale = RangeScale(rows.map { $0.outcome })
                let shown = tradeOrder.isEmpty ? rows : rows.sorted(using: tradeOrder)
                Table(shown, selection: $selected, sortOrder: $tradeOrder) {
                    TableColumn(L("Punti", "Score"), value: \.score) { o in ScoreBadge(score: o.score).help(L("Punteggio da 0 a 100: margine, resa, liquidità, dati, tempo, stabilità e spazio, pesati come in Impostazioni.", "Score from 0 to 100: margin, return, liquidity, data, time, stability and room, weighted as in Settings.")) }.width(42)
                    TableColumn(L("Oggetto", "Item"), value: \.name) { o in Text(o.name).lineLimit(1) }.width(min: 130, ideal: 180)
                    TableColumn(L("Percorso", "Route"), value: \.tradeRouteSortKey) { o in Text(Self.route(o)).lineLimit(1).help(Self.route(o)) }.width(min: 110, ideal: 140)
                    TableColumn(L("Q.tà", "Qty"), value: \.quantity) { o in Text(Fmt.int(o.quantity)).numeric() }.width(40)
                    TableColumn(L("Profitto netto", "Net profit"), value: \.tradeProfitSortKey) { o in
                        OutcomeText(outcome: o.outcome, fallback: o.netProfit, loss: true, scale: scale).numeric()
                    }
                    .width(min: 110, ideal: 170)
                    TableColumn(L("Capitale", "Capital"), value: \.capital) { o in Text(coins: o.capital).numeric() }.width(min: 76, ideal: 88)
                    TableColumn(L("Resa", "Return"), value: \.roi) { o in
                        Text(Fmt.ratio(o.roi)).numeric().help(L("Profitto netto sul capitale impegnato.", "Net profit over the capital tied up."))
                    }.width(46)
                    TableColumn(L("Tempo", "Time"), value: \.daysToSell) { o in
                        Text(Fmt.days(o.daysToSell)).numeric().help(L("Giorni stimati per vendere tutto al ritmo del mercato.", "Estimated days to sell it all at the market's pace."))
                    }.width(56)
                    TableColumn(L("Tipo", "Kind"), value: \.kindName) { o in Chip(text: o.kindName, color: Self.kindColor(o.kind)).help(o.kindName) }.width(min: 96, ideal: 130)
                    TableColumn(L("Dati", "Data"), value: \.confidence) { o in
                        Text("\(o.confidence)").numeric().help(L("Affidabilità dei dati da 0 a 100: freschezza, origine delle vendite, storico.", "Data confidence from 0 to 100: freshness, where the sales come from, history."))
                    }.width(36)
                }
                if let o = rows.first(where: { $0.id == selected }) {
                    Divider()
                    tradeDetail(o).frame(width: 330)
                }
            }
        }
    }

    static func route(_ o: CrossTrade) -> String {
        o.buy == o.sell ? "\(houseName(o.buy)) ↺" : "\(houseName(o.buy)) → \(houseName(o.sell))"
    }

    static func kindColor(_ kind: String) -> Color {
        switch kind {
        case "immediate_flip", "high_liquidity", "cross_market_arbitrage", "low_competition": return .profit
        case "speculative", "saturation_risk": return .caution
        case "capital_trap": return .loss
        default: return .muted
        }
    }

    static func factorName(_ f: String) -> String {
        switch f {
        case "margin": return L("Margine", "Margin")
        case "daily_return": return L("Resa al giorno", "Return a day")
        case "liquidity": return L("Liquidità", "Liquidity")
        case "confidence": return L("Affidabilità dei dati", "Data confidence")
        case "time": return L("Tempo di vendita", "Time to sell")
        case "stability": return L("Stabilità del prezzo", "Price stability")
        case "room": return L("Spazio nel mercato", "Room in the market")
        default: return f
        }
    }

    private func tradeDetail(_ o: CrossTrade) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(o.name).font(.acHeadline)
                HStack(spacing: 6) {
                    Chip(text: o.kindName, color: Self.kindColor(o.kind))
                    Text(Self.route(o)).font(.acCaption).foregroundStyle(Color.muted)
                }
                Text(o.route).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                // A detail pane: the band in full coins.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(L("Profitto netto", "Net profit")).font(.acCallout).foregroundStyle(Color.muted)
                    OutcomeDetail(outcome: o.outcome, fallback: o.netProfit, loss: true).font(.acCallout)
                }
                ForEach(Array(o.lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Text(Lf("Punteggio {score} su 100", "Score {score} of 100", ["score": "\(o.score)"])).font(.acSubheadline.weight(.semibold))
                ForEach(o.reasons, id: \.factor) { r in
                    HStack(spacing: 8) {
                        Text(Self.factorName(r.factor)).font(.acCaption).frame(width: 130, alignment: .leading)
                        ProgressView(value: min(max(r.value, 0), 1)).tint(Color.gold)
                        Text("+" + Fmt.number(r.points, digits: 0)).font(.acCaption.monospacedDigit()).frame(width: 30, alignment: .trailing)
                    }
                }
                if o.access == "with_alt" {
                    Text(L("Con un secondo personaggio il punteggio è dimezzato: il passaggio a Blackwater può essere comprato da chiunque.",
                           "With a second character the score is halved: anyone can buy the hand-off at Blackwater."))
                        .font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button(L("Confronta le case", "Compare the houses")) { compareHouses(o) }
                    Button(L("Apri nel mercato", "Open in Market")) { model.openItem(o.itemId, name: o.name) }
                }
                .padding(.top, 4)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color.surface)
    }

    // --------------------------------------------------------------- stock

    private func stock(_ d: CrossMarket) -> some View {
        Group {
            if d.stock.isEmpty {
                EmptyState(icon: "shippingbox", art: .satchel, title: L("Niente da vendere in borse, banca e posta", "Nothing to sell in bags, bank and mail"),
                           message: L("Serve l'addon, che legge borse, banca e posta.", "It takes the addon, which reads bags, bank and mail."),
                           action: model.gameAction,
                           help: L("Qui compare dove conviene vendere ciò che hai: la tua casa, Blackwater o un mercante. Serve l'addon, che legge borse, banca e posta.",
                                   "Where to sell what you hold appears here: your own house, Blackwater or a merchant. It takes the addon, which reads bags, bank and mail."),
                           prominent: false)
            } else {
                let shown = stockOrder.isEmpty ? d.stock : d.stock.sorted(using: stockOrder)
                Table(shown, sortOrder: $stockOrder) {
                    TableColumn(L("Oggetto", "Item"), value: \.name) { l in Text(l.name).lineLimit(1) }.width(min: 130, ideal: 180)
                    TableColumn(L("Q.tà", "Qty"), value: \.quantity) { l in Text(Fmt.int(l.quantity)).numeric() }.width(44)
                    TableColumn(L("Vendi a", "Sell at"), value: \.stockSellAtSortKey) { l in Text(Self.sellAt(l)).lineLimit(1).help(Self.sellAt(l)) }.width(min: 80, ideal: 96)
                    TableColumn(L("Netto", "Net"), value: \.stockNetSortKey) { l in Text(coins: Self.bestNet(l)).numeric() }.width(min: 76, ideal: 90)
                    TableColumn(L("A casa tua", "At home"), value: \.stockHomeSortKey) { l in Text(coins: l.homeNet).numeric() }.width(min: 76, ideal: 90)
                    TableColumn(L("In più", "Gain"), value: \.gain) { l in MoneyText(copper: l.gain, signed: true) }.width(min: 70, ideal: 84)
                    TableColumn(L("Consiglio", "Advice"), value: \.line) { l in
                        Text(l.line).font(.acCallout).foregroundStyle(Color.muted).lineLimit(1).help(l.line)
                    }.width(min: 260, ideal: 440)
                }
            }
        }
    }

    static func sellAt(_ l: CrossStock) -> String {
        if l.vendorBetter { return L("Mercante", "Merchant") }
        return l.bestName.isEmpty ? "—" : l.bestName
    }

    static func bestNet(_ l: CrossStock) -> Int64 {
        l.vendorBetter ? (l.vendor ?? l.bestNet) : l.bestNet
    }

    // ---------------------------------------------------------- categories

    private func categoryNames(_ d: CrossMarket) -> [String] {
        var seen: [String: UInt32] = [:]
        for h in d.houses {
            for c in h.categories { seen[c.category] = max(seen[c.category] ?? 0, c.items) }
        }
        return seen.filter { $0.value >= 3 }.keys.sorted()
    }

    private func categories(_ d: CrossMarket) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow {
                        Text(L("Categoria", "Category")).font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
                        ForEach(d.houses) { h in
                            Text(h.name).font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
                        }
                    }
                    ForEach(categoryNames(d), id: \.self) { name in
                        GridRow {
                            Text(Fmt.category(name)).lineLimit(1)
                            ForEach(d.houses) { h in
                                heatCell(h.categories.first(where: { $0.category == name }))
                            }
                        }
                    }
                }
            }
            .padding(Theme.page)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func heatCell(_ c: CrossCategory?) -> some View {
        let index = c?.priceIndex
        let tint: Color
        if let i = index {
            tint = i <= 1.02 ? Color.profit.opacity(0.30) : (i <= 1.10 ? Color.profit.opacity(0.14) : (i <= 1.25 ? Color.caution.opacity(0.20) : Color.loss.opacity(0.24)))
        } else {
            tint = Color.well
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(index.map { Fmt.number($0, digits: 2) + "×" } ?? "—").font(.acCallout.monospacedDigit().weight(.medium))
            Text(c.map { Lf("liquidità {liquidity} · {items} oggetti", "liquidity {liquidity} · {items} items", ["liquidity": "\($0.liquidity)", "items": "\($0.items)"]) } ?? L("non in vendita", "not listed"))
                .font(.acCaption2).foregroundStyle(Color.muted).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(minWidth: 190, alignment: .leading)
        .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // ------------------------------------------------------------ one item

    private struct Metric: Identifiable {
        let id: String
        /// A small note under the value, in the caution colour, and its
        /// tooltip.
        let note: ((CrossHouseItem) -> (text: String, help: String)?)?
        let value: (CrossHouseItem) -> String

        init(id: String, note: ((CrossHouseItem) -> (text: String, help: String)?)? = nil, value: @escaping (CrossHouseItem) -> String) {
            self.id = id
            self.note = note
            self.value = value
        }
    }

    /// A market value far above what buyers paid in the region lately (over
    /// three times): one seller's ask, not the market.
    private static func askNote(_ h: CrossHouseItem) -> (text: String, help: String)? {
        guard let ratio = h.againstSales, ratio.isFinite, ratio > 3 else { return nil }
        let times = Fmt.number(ratio, digits: 1)
        return (text: L("è ciò che chiedono, non ciò che pagano", "what they ask, not what they pay"),
                help: Lf("{times} volte il prezzo pagato di recente nella regione", "{times} times the price paid lately in the region", ["times": "\(times)"]))
    }

    private var metrics: [Metric] {
        [
            Metric(id: L("Prezzo minimo", "Lowest price")) { Fmt.coins($0.min) },
            Metric(id: L("Valore di mercato", "Market value"), note: { Self.askNote($0) }) { Fmt.coins($0.market) + ($0.outlier ? " ⚠︎" : "") },
            Metric(id: L("Mediana del mese", "Month's median")) { h in Fmt.coins(h.historyMedian) },
            Metric(id: L("In vendita", "Listed")) { Lf("{quantity} in {auctions} aste", "{quantity} in {auctions} auctions", ["quantity": "\(Fmt.int($0.quantity))", "auctions": "\(Fmt.int($0.auctions))"]) },
            Metric(id: L("Venduti al giorno", "Sold a day")) { "\(Fmt.sales($0.soldPerDay)) (\(Self.salesName($0.sales)))" },
            Metric(id: L("Quota che si vende", "Sell-through")) { h in h.sellThrough.map { Fmt.ratio($0) } ?? "—" },
            Metric(id: L("Tempo per vendere tutto", "Time to sell it all")) { Fmt.days($0.daysOfSupply) },
            Metric(id: L("Netto per unità venduta", "Net per unit sold")) { Fmt.coins($0.netUnit) },
            Metric(id: L("Comprarne 10", "Buying 10")) { Self.cost($0, 10) },
            Metric(id: L("Comprarne 50", "Buying 50")) { Self.cost($0, 50) },
            Metric(id: L("Variazione 7 giorni", "7-day change")) { h in Fmt.percent(h.change7d.map { $0 * 100 }) },
            Metric(id: L("Liquidità", "Liquidity")) { "\($0.liquidity)/100" },
            Metric(id: L("Affidabilità dei dati", "Data confidence")) { "\($0.confidence)/100" },
        ]
    }

    static func cost(_ h: CrossHouseItem, _ units: UInt64) -> String {
        guard let c = h.buyCosts.first(where: { $0.units == units }) else { return L("non così tanti a un prezzo noto", "not that many at a known price") }
        return Fmt.coins(c.total) + (h.exactDepth ? "" : " ~")
    }

    private struct HousePoint: Identifiable {
        let id = UUID()
        let day: Int
        let value: Double
        let house: String
    }

    private var comparison: some View {
        Group {
            if !matches.isEmpty {
                matchList
            } else if let c = item {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.gap) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.name).font(.acTitle3.weight(.semibold))
                            Text("#\(c.itemId)").font(.acCaption).foregroundStyle(Color.muted)
                            Spacer()
                            Button(L("Apri nel mercato", "Open in Market")) { model.openItem(c.itemId, name: c.name) }
                        }
                        ForEach(Array(c.lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                        }
                        Panel(title: L("Le case a confronto", "The houses side by side")) {
                            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                                GridRow {
                                    Text("")
                                    ForEach(c.houses) { h in
                                        HStack(spacing: 6) {
                                            Text(h.name).font(.acCallout.weight(.semibold))
                                            if h.house == c.buyAt { Chip(text: L("compra", "buy"), color: .profit) }
                                            if h.house == c.sellAt { Chip(text: L("vendi", "sell"), color: .gold) }
                                        }
                                    }
                                }
                                ForEach(metrics) { m in
                                    GridRow {
                                        Text(m.id).font(.acCallout).foregroundStyle(Color.muted)
                                        ForEach(c.houses) { h in
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(m.value(h)).font(.acCallout.monospacedDigit()).lineLimit(1)
                                                if let note = m.note?(h) {
                                                    Text(note.text).font(.acCaption2).foregroundStyle(Color.caution).lineLimit(1).help(note.help)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Panel(title: L("Valore di mercato per casa, ultimi 30 giorni (oro)", "Market value by house, last 30 days (gold)")) {
                            spreadChart(c)
                        }
                        if !c.opportunities.isEmpty {
                            Panel(title: L("Gli scambi di questo oggetto", "The trades of this item")) {
                                let scale = RangeScale(c.opportunities.map { $0.outcome })
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(c.opportunities) { o in
                                        HStack(spacing: 10) {
                                            ScoreBadge(score: o.score)
                                            Text(Self.route(o)).frame(width: 190, alignment: .leading)
                                            Chip(text: o.kindName, color: Self.kindColor(o.kind))
                                            Spacer()
                                            Text(Fmt.int(o.quantity) + " ×").monospacedDigit().foregroundStyle(Color.muted)
                                            OutcomeText(outcome: o.outcome, fallback: o.netProfit, loss: true, scale: scale)
                                            Text(Fmt.days(o.daysToSell)).monospacedDigit().foregroundStyle(Color.muted).frame(width: 60, alignment: .trailing)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(Theme.page)
                }
            } else {
                EmptyState(icon: "square.split.2x1", art: .lens, title: L("Un oggetto nelle tre case", "One item in the three houses"),
                           message: L("Scrivi qui sopra il nome o il numero dell'oggetto, o premi «Confronta le case» su un'operazione.",
                                      "Type the item's name or number above, or press “Compare the houses” on a trade."))
            }
        }
    }

    /// The items whose name matches the search, to pick one.
    private var matchList: some View {
        ScrollView {
            Panel(title: L("Scegli l'oggetto", "Pick the item")) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(matches) { r in
                        Button {
                            matches = []
                            query = r.name
                            Task { await compare(r.itemId) }
                        } label: {
                            HStack(spacing: 8) {
                                ItemIcon(icon: r.icon, quality: r.quality, size: 22)
                                ItemName(name: r.name, quality: r.quality)
                                Spacer()
                                Text(coins: r.marketValue).font(.acCallout.monospacedDigit())
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(Theme.page)
        }
    }

    private func spreadChart(_ c: CrossItem) -> some View {
        var points: [HousePoint] = []
        for h in c.houses {
            let n = h.history.count
            for (i, v) in h.history.enumerated() where v > 0 {
                points.append(HousePoint(day: i - (n - 1), value: Double(v) / 10_000, house: h.name))
            }
        }
        let scale = ItemDetailView.yScale(points.map(\.value))
        return VStack(alignment: .leading, spacing: 6) {
            if points.count >= 2 {
                Chart(points) { p in
                    LineMark(x: .value("d", p.day), y: .value("g", p.value), series: .value("h", p.house))
                        .foregroundStyle(by: .value("h", p.house))
                        .interpolationMethod(.monotone)
                }
                .chartYScale(domain: scale.domain)
                // Spikes left off the scale stay inside the plot.
                .chartPlotStyle { plot in plot.clipped() }
                .chartXAxisLabel(L("giorni fa", "days ago"))
                .frame(height: 220)
                if scale.clipped {
                    Text(L("Picchi isolati fuori scala: un singolo giorno anomalo non schiaccia il grafico.", "Isolated spikes off the scale: one odd day does not flatten the chart."))
                        .font(.acCaption).foregroundStyle(Color.muted)
                }
            } else {
                Text(L("Lo storico arriva con i prossimi aggiornamenti.", "The history comes with the next refreshes."))
                    .font(.acCallout).foregroundStyle(Color.muted)
            }
        }
    }
}

/// The score of a trade, 0 to 100, coloured by how good it is.
struct ScoreBadge: View {
    let score: UInt8

    var body: some View {
        Text("\(score)")
            .font(.acCallout.monospacedDigit().weight(.semibold))
            .foregroundStyle(score >= 75 ? Color.profit : (score >= 50 ? Color.gold : Color.muted))
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
