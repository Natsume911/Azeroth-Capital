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
    @State private var kind = "all"
    @State private var onlyMine = true
    @State private var item: CrossItem?
    @State private var query = ""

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
                EmptyState(icon: "arrow.triangle.swap", title: L("Nessun confronto disponibile", "No comparison available"),
                           message: L("Aggiorna i prezzi: il confronto usa le tre case d'asta della stessa regione e dello stesso ruleset.",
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

    private func bestPanel(_ d: CrossMarket) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("La migliore operazione ora", "The best trade now"))
                    .font(.system(size: 11, weight: .semibold)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.gold)
                Spacer()
                Text(who(d)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(d.best).font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true).lineLimit(3)
            if !d.missing.isEmpty {
                Label(L("Mancano prezzi recenti per: \(d.missing.joined(separator: ", ")). Aggiorna il mercato.",
                        "No recent prices for: \(d.missing.joined(separator: ", ")). Refresh the market."),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.caution)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Color.gold.opacity(0.45), lineWidth: 1))
    }

    private func who(_ d: CrossMarket) -> String {
        if d.character.isEmpty {
            return L("Nessun personaggio importato: ogni casa è guardata come raggiungibile.", "No character imported: every house is looked at as reachable.")
        }
        let alt = d.otherFactionCharacter ? L(" · hai un personaggio dell'altra fazione", " · you have a character of the other faction") : ""
        return "\(d.character) · \(Self.houseName(d.home)) · \(Fmt.money(d.capital))\(alt)"
    }

    static func houseName(_ h: String) -> String {
        h == "alliance" ? L("Alleanza", "Alliance") : (h == "horde" ? L("Orda", "Horde") : (h == "neutral" ? "Blackwater" : "—"))
    }

    // -------------------------------------------------------------- houses

    private func houseTile(_ h: CrossHouse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(h.name).font(.headline).lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                accessChip(h.access)
            }
            HStack(alignment: .top, spacing: 8) {
                fact(L("In vendita", "Listed"), Fmt.gold(h.listedValue))
                fact(L("Scambi/giorno", "Sold a day"), h.turnoverPerDay.map { Fmt.gold($0) } ?? "—", note: Self.salesName(h.sales))
                fact(L("Offerta", "Supply"), Fmt.days(h.daysOfSupply))
            }
            HStack(alignment: .top, spacing: 8) {
                fact("24 h · 7 " + L("g", "d"), "\(Fmt.percent(h.change24h.map { $0 * 100 })) · \(Fmt.percent(h.change7d.map { $0 * 100 }))")
                fact(L("Aste", "Auctions"), "\(h.auctions)", note: L("\(h.items) oggetti", "\(h.items) items"))
                fact(L("Taglio", "Cut"), Fmt.percent(h.cutPercent, signed: false, digits: 0))
            }
            Text(L("Dati \(h.confidence)/100 · prezzi di \(Fmt.age(Int64(Date().timeIntervalSince1970) - h.ageSecs))",
                   "Data \(h.confidence)/100 · prices from \(Fmt.age(Int64(Date().timeIntervalSince1970) - h.ageSecs))"))
                .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                .help(L("Affidabilità dei dati: freschezza, origine delle vendite, storico, numero di aste.",
                        "Data confidence: freshness, where the sales come from, history, number of auctions."))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card()
    }

    private func fact(_ label: String, _ value: String, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.callout.monospacedDigit().weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            if let note { Text(note).font(.caption2).foregroundStyle(.tertiary).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func accessChip(_ access: String) -> some View {
        switch access {
        case "direct": return Chip(text: L("ci arrivi", "in reach"), color: .profit)
        case "with_alt": return Chip(text: L("con un alt", "with an alt"), color: .caution)
        default: return Chip(text: L("fuori portata", "out of reach"), color: .secondary)
        }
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

    private func bar(_ d: CrossMarket) -> some View {
        HStack(spacing: 12) {
            Picker("", selection: $tab) {
                Text(L("Il tuo oro", "Your gold")).tag("plan")
                Text(L("Tutte le operazioni", "Every trade")).tag("trades")
                Text(L("Vendi ciò che hai", "Sell what you hold")).tag("stock")
                Text(L("Categorie", "Categories")).tag("categories")
                Text(L("Un oggetto", "One item")).tag("compare")
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Spacer()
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
                TextField(L("Numero dell'oggetto", "Item number"), text: $query)
                    .textFieldStyle(.roundedBorder).frame(width: 150)
                    .onSubmit { if let id = UInt32(query.trimmingCharacters(in: .whitespaces)) { Task { await compare(id) } } }
            }
        }
        .padding(.horizontal, Theme.page).padding(.bottom, 10)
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
                   emptyMessage: d.best)
        }
    }

    private func filtered(_ rows: [CrossTrade]) -> [CrossTrade] {
        rows.filter { o in (!onlyMine || o.access == "direct") && (kind == "all" || o.kind == kind) }
    }

    // -------------------------------------------------------------- trades

    private func trades(_ rows: [CrossTrade], emptyTitle: String, emptyMessage: String) -> some View {
        HStack(spacing: 0) {
            if rows.isEmpty {
                EmptyState(icon: "arrow.triangle.swap", title: emptyTitle, message: emptyMessage)
            } else {
                Table(rows, selection: $selected) {
                    TableColumn(L("Punti", "Score")) { o in ScoreBadge(score: o.score) }.width(42)
                    TableColumn(L("Oggetto", "Item")) { o in Text(o.name).lineLimit(1) }.width(min: 130, ideal: 180)
                    TableColumn(L("Percorso", "Route")) { o in Text(Self.route(o)).lineLimit(1) }.width(min: 110, ideal: 140)
                    TableColumn(L("Q.tà", "Qty")) { o in Text("\(o.quantity)").numeric() }.width(40)
                    TableColumn(L("Profitto netto", "Net profit")) { o in MoneyText(copper: o.netProfit, signed: true) }.width(min: 84, ideal: 96)
                    TableColumn(L("Capitale", "Capital")) { o in Text(coins: o.capital).numeric() }.width(min: 76, ideal: 88)
                    TableColumn(L("Resa", "Return")) { o in Text(Fmt.ratio(o.roi)).numeric() }.width(46)
                    TableColumn(L("Tempo", "Time")) { o in Text(Fmt.days(o.daysToSell)).numeric() }.width(50)
                    TableColumn(L("Tipo", "Kind")) { o in Chip(text: o.kindName, color: Self.kindColor(o.kind)) }.width(min: 96, ideal: 130)
                    TableColumn(L("Dati", "Data")) { o in Text("\(o.confidence)").numeric() }.width(36)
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
        default: return .secondary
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
                Text(o.name).font(.headline)
                HStack(spacing: 6) {
                    Chip(text: o.kindName, color: Self.kindColor(o.kind))
                    Text(Self.route(o)).font(.caption).foregroundStyle(.secondary)
                }
                Text(o.route).font(.callout).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(o.lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Text(L("Punteggio \(o.score) su 100", "Score \(o.score) of 100")).font(.subheadline.weight(.semibold))
                ForEach(o.reasons, id: \.factor) { r in
                    HStack(spacing: 8) {
                        Text(Self.factorName(r.factor)).font(.caption).frame(width: 130, alignment: .leading)
                        ProgressView(value: min(max(r.value, 0), 1)).tint(Color.gold)
                        Text(String(format: "+%.0f", r.points)).font(.caption.monospacedDigit()).frame(width: 30, alignment: .trailing)
                    }
                }
                if o.access == "with_alt" {
                    Text(L("Con un secondo personaggio il punteggio è dimezzato: il passaggio a Blackwater può essere comprato da chiunque.",
                           "With a second character the score is halved: anyone can buy the hand-off at Blackwater."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button(L("Confronta le case", "Compare the houses")) {
                        query = String(o.itemId)
                        tab = "compare"
                        Task { await compare(o.itemId) }
                    }
                    Button(L("Apri nel mercato", "Open in Market")) { model.openItem(o.itemId) }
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
                EmptyState(icon: "shippingbox", title: L("Niente da vendere in borse, banca e posta", "Nothing to sell in bags, bank and mail"),
                           message: L("Qui compare dove conviene vendere ciò che hai: la tua casa, Blackwater o un mercante. Serve l'addon, che legge borse, banca e posta.",
                                      "Where to sell what you hold appears here: your own house, Blackwater or a merchant. It takes the addon, which reads bags, bank and mail."))
            } else {
                Table(d.stock) {
                    TableColumn(L("Oggetto", "Item")) { l in Text(l.name).lineLimit(1) }.width(min: 130, ideal: 180)
                    TableColumn(L("Q.tà", "Qty")) { l in Text("\(l.quantity)").numeric() }.width(44)
                    TableColumn(L("Vendi a", "Sell at")) { l in Text(Self.sellAt(l)).lineLimit(1) }.width(min: 80, ideal: 96)
                    TableColumn(L("Netto", "Net")) { l in Text(coins: Self.bestNet(l)).numeric() }.width(min: 76, ideal: 90)
                    TableColumn(L("A casa tua", "At home")) { l in Text(coins: l.homeNet).numeric() }.width(min: 76, ideal: 90)
                    TableColumn(L("In più", "Gain")) { l in MoneyText(copper: l.gain, signed: true) }.width(min: 70, ideal: 84)
                    TableColumn(L("Consiglio", "Advice")) { l in
                        Text(l.line).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(l.line)
                    }.width(min: 260, ideal: 440)
                }
            }
        }
        .overlay(alignment: .bottom) {
            Text(L("Netto dopo il taglio della casa e il deposito che ci si aspetta di perdere. Un'altra casa è consigliata solo se rende almeno il 10% in più.",
                   "Net after the house's cut and the deposit expected to be lost. Another house is advised only when it brings at least 10% more."))
                .font(.caption2).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity).background(.bar)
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
                Text(L("Dove costa meno ogni categoria: 1,00× è la casa più economica, 1,20× costa il 20% in più (mediana degli oggetti che si vendono). Sotto: liquidità mediana da 0 a 100 e numero di oggetti.",
                       "Where each category costs least: 1.00× is the cheapest house, 1.20× costs 20% more (median of the items that sell). Below: median liquidity from 0 to 100 and number of items."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow {
                        Text(L("Categoria", "Category")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(d.houses) { h in
                            Text(h.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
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
            Text(index.map { String(format: "%.2f×", $0) } ?? "—").font(.callout.monospacedDigit().weight(.medium))
            Text(c.map { L("liquidità \($0.liquidity) · \($0.items) oggetti", "liquidity \($0.liquidity) · \($0.items) items") } ?? L("non in vendita", "not listed"))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(minWidth: 190, alignment: .leading)
        .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // ------------------------------------------------------------ one item

    private struct Metric: Identifiable {
        let id: String
        let value: (CrossHouseItem) -> String
    }

    private var metrics: [Metric] {
        [
            Metric(id: L("Prezzo minimo", "Lowest price")) { Fmt.money($0.min) },
            Metric(id: L("Valore di mercato", "Market value")) { Fmt.money($0.market) + ($0.outlier ? " ⚠︎" : "") },
            Metric(id: L("Mediana del mese", "Month's median")) { h in h.historyMedian.map { Fmt.money($0) } ?? "—" },
            Metric(id: L("In vendita", "Listed")) { L("\($0.quantity) in \($0.auctions) aste", "\($0.quantity) in \($0.auctions) auctions") },
            Metric(id: L("Venduti al giorno", "Sold a day")) { "\(Fmt.number($0.soldPerDay)) (\(Self.salesName($0.sales)))" },
            Metric(id: L("Quota che si vende", "Sell-through")) { h in h.sellThrough.map { Fmt.ratio($0) } ?? "—" },
            Metric(id: L("Giorni di offerta", "Days of supply")) { Fmt.number($0.daysOfSupply) },
            Metric(id: L("Netto per unità venduta", "Net per unit sold")) { Fmt.money($0.netUnit) },
            Metric(id: L("Comprarne 10", "Buying 10")) { Self.cost($0, 10) },
            Metric(id: L("Comprarne 50", "Buying 50")) { Self.cost($0, 50) },
            Metric(id: L("Variazione 7 giorni", "7-day change")) { h in Fmt.percent(h.change7d.map { $0 * 100 }) },
            Metric(id: L("Liquidità", "Liquidity")) { "\($0.liquidity)/100" },
            Metric(id: L("Affidabilità dei dati", "Data confidence")) { "\($0.confidence)/100" },
        ]
    }

    static func cost(_ h: CrossHouseItem, _ units: UInt64) -> String {
        guard let c = h.buyCosts.first(where: { $0.units == units }) else { return L("non così tanti a un prezzo noto", "not that many at a known price") }
        return Fmt.money(c.total) + (h.exactDepth ? "" : " ~")
    }

    private struct HousePoint: Identifiable {
        let id = UUID()
        let day: Int
        let value: Double
        let house: String
    }

    private var comparison: some View {
        Group {
            if let c = item {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.gap) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.name).font(.title3.weight(.semibold))
                            Text("#\(c.itemId)").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button(L("Apri nel mercato", "Open in Market")) { model.openItem(c.itemId) }
                        }
                        ForEach(Array(c.lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                        Panel(title: L("Le case a confronto", "The houses side by side")) {
                            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                                GridRow {
                                    Text("")
                                    ForEach(c.houses) { h in
                                        HStack(spacing: 6) {
                                            Text(h.name).font(.callout.weight(.semibold))
                                            if h.house == c.buyAt { Chip(text: L("compra", "buy"), color: .profit) }
                                            if h.house == c.sellAt { Chip(text: L("vendi", "sell"), color: .gold) }
                                        }
                                    }
                                }
                                ForEach(metrics) { m in
                                    GridRow {
                                        Text(m.id).font(.callout).foregroundStyle(.secondary)
                                        ForEach(c.houses) { h in
                                            Text(m.value(h)).font(.callout.monospacedDigit()).lineLimit(1)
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
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(c.opportunities) { o in
                                        HStack(spacing: 10) {
                                            ScoreBadge(score: o.score)
                                            Text(Self.route(o)).frame(width: 190, alignment: .leading)
                                            Chip(text: o.kindName, color: Self.kindColor(o.kind))
                                            Spacer()
                                            Text("\(o.quantity) ×").monospacedDigit().foregroundStyle(.secondary)
                                            MoneyText(copper: o.netProfit, signed: true)
                                            Text(Fmt.days(o.daysToSell)).monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(Theme.page)
                }
            } else {
                EmptyState(icon: "square.split.2x1", title: L("Un oggetto nelle tre case", "One item in the three houses"),
                           message: L("Scegli un'operazione e premi «Confronta le case», oppure scrivi qui sopra il numero dell'oggetto.",
                                      "Pick a trade and press “Compare the houses”, or type the item's number above."))
            }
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
        return Group {
            if points.count >= 2 {
                Chart(points) { p in
                    LineMark(x: .value("d", p.day), y: .value("g", p.value), series: .value("h", p.house))
                        .foregroundStyle(by: .value("h", p.house))
                        .interpolationMethod(.monotone)
                }
                .chartYScale(domain: scale.domain)
                .chartXAxisLabel(L("giorni fa", "days ago"))
                .frame(height: 220)
            } else {
                Text(L("Lo storico arriva con i prossimi aggiornamenti.", "The history comes with the next refreshes."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

/// The score of a trade, 0 to 100, coloured by how good it is.
struct ScoreBadge: View {
    let score: UInt8

    var body: some View {
        Text("\(score)")
            .font(.callout.monospacedDigit().weight(.semibold))
            .foregroundStyle(score >= 75 ? Color.profit : (score >= 50 ? Color.gold : Color.secondary))
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
