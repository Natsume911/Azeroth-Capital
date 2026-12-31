import SwiftUI
import Charts
import CapitalCore

struct MarketView: View {
    @EnvironmentObject var model: AppModel
    @Kept("market.query") private var query = ""
    @Kept("market.sort") private var sort = "turnover"
    @Kept("market.category") private var category = ""
    @Kept("market.liquid") private var liquidOnly = false
    @State private var table: MarketTable?
    @State private var failed = false
    @Kept("market.item") private var selection: UInt32? = nil
    /// Column-header sorting, applied to the loaded rows.
    @Kept("market.order") private var order: [KeyPathComparator<MarketRow>] = []

    private var rows: [MarketRow] {
        guard let table else { return [] }
        return order.isEmpty ? table.rows : table.rows.sorted(using: order)
    }

    var body: some View {
        VStack(spacing: 0) {
                toolbar
                if let table, !table.rows.isEmpty {
                    Table(rows, selection: $selection, sortOrder: $order) {
                        TableColumn(L("Oggetto", "Item"), value: \.name) { r in
                            HStack(spacing: 6) {
                                ItemIcon(icon: r.icon, quality: r.quality, size: 20)
                                if r.watched { Image(systemName: "star.fill").foregroundStyle(Color.gold).font(.acCaption2) }
                                ItemName(name: r.name, quality: r.quality)
                            }
                            .help(r.name)
                        }
                        .width(min: 140, ideal: 180)
                        TableColumn(L("Minimo", "Min"), value: \.minBuyout) { r in Text(coins: r.minBuyout).numeric() }.width(min: 64, ideal: 76)
                        TableColumn(L("Mercato", "Market"), value: \.marketValue) { r in Text(coins: r.marketValue).numeric() }.width(min: 64, ideal: 76)
                        TableColumn(L("Quantità", "Qty"), value: \.quantity) { r in Text(Fmt.int(r.quantity)).numeric() }.width(min: 44, ideal: 50)
                        TableColumn(L("Venduti/gg", "Sold/day"), value: \.soldSortKey) { r in Text(Fmt.sales(r.soldPerDay)).numeric() }.width(min: 50, ideal: 64)
                        TableColumn("24 h", value: \.changeSortKey) { r in Text(Fmt.percent(r.change24h)).foregroundStyle(Color.signed(r.change24h)).numeric() }.width(min: 46, ideal: 52)
                        TableColumn(L("Liquidità", "Liquidity"), value: \.supplySortKey) { r in
                            HStack(spacing: 4) {
                                Chip(text: Fmt.liquidity(r.liquidity.grade), color: Color.liquidity(r.liquidity.grade))
                                Text(Fmt.days(r.liquidity.daysOfSupply)).font(.acCaption).foregroundStyle(Color.muted)
                            }
                            .help(L("Tempo per vendere tutto: quanto durerebbe quello in vendita al ritmo di vendita di oggi. ", "Time to sell it all: how long what is on sale lasts at today's pace of sales. ") + Fmt.glossary("liquidita"))
                        }
                        .width(min: 80, ideal: 90)
                        TableColumn(L("7 gg", "7 d"), value: \.weekSortKey) { r in Sparkline(values: r.sparkline).frame(height: 18) }.width(min: 50, ideal: 64)
                    }
                    footer(table)
                } else {
                    ListGap(answered: table != nil, failed: failed, retry: { await load() }) {
                        EmptyState(icon: "magnifyingglass", art: .lens, title: L("Nessun prezzo", "No prices"),
                                   message: L("Aggiorna il mercato o cambia ricerca.", "Refresh the market or change the search."))
                    }
                }
            }
        .frame(minWidth: 320)
        // The item's detail opens in the native inspector beside the table.
        .inspector(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            Group {
                if let id = selection {
                    ItemDetailView(itemId: id).id(id)
                } else {
                    EmptyState(icon: "cursorarrow.click", art: .scale, title: L("Seleziona un oggetto", "Select an item"),
                               message: L("Grafico, statistiche, previsioni a 24 ore e 7 giorni, ricette e scorte.", "Chart, statistics, 24-hour and 7-day forecasts, recipes and holdings."))
                }
            }
            .background(Color.canvas)
            .inspectorColumnWidth(min: 320, ideal: 380, max: 620)
        }
        .task(id: "\(model.revision)|\(model.market.house)|\(sort)|\(category)|\(liquidOnly)|\(query)") { await load() }
        .onAppear(perform: takeFocus)
        .onChange(of: model.selectedItem) { takeFocus() }
    }

    /// An item opened from another page: search for it and open its detail.
    private func takeFocus() {
        if let q = model.marketQuery {
            query = q
            category = ""
            liquidOnly = false
            model.marketQuery = nil
        }
        if let id = model.selectedItem { selection = id; model.selectedItem = nil }
    }

    /// Search on its own row, filters below: nothing gets squeezed when
    /// the item's detail takes half the window.
    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack {
                TextField(L("Cerca per nome o ID", "Search by name or ID"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 180)
                if !query.isEmpty {
                    Button(L("Mostra tutto", "Show all")) { query = "" }
                        .buttonStyle(GoldLink())
                        .help(L("Togli la ricerca e torna a tutto il mercato", "Clear the search and show the whole market"))
                }
            }
            filters
        }
        .padding(10)
    }

    private var filters: some View {
        WrapRow(spacing: 8, lineSpacing: 6, centered: true) {
            Picker(L("Categoria", "Category"), selection: $category) {
                Text(L("Tutte le categorie", "All categories")).tag("")
                ForEach(table?.categories ?? [], id: \.self) { c in Text(Fmt.category(c)).tag(c) }
            }
            .labelsHidden()
            .frame(width: 160)
            .help(L("Categoria", "Category"))
            Toggle(L("Solo liquidi", "Liquid only"), isOn: $liquidOnly)
                .fixedSize()
                .help(L("Solo oggetti venduti almeno una volta al giorno.", "Only items sold at least once a day."))
            // Which 500 rows load; the column headers sort what is shown.
            // Only worth showing when the market has more than 500 items.
            if (table?.totalItems ?? 0) > 500 {
                HStack(spacing: 8) {
                    Text(L("Primi 500 per", "Top 500 by")).foregroundStyle(Color.muted)
                    Picker(L("Primi 500 per", "Top 500 by"), selection: $sort) {
                        Text(L("Oro scambiato", "Turnover")).tag("turnover")
                        Text(L("Vendite al giorno", "Sold a day")).tag("velocity")
                        Text(L("Quantità", "Quantity")).tag("quantity")
                        Text(Lc("price", "Variazione", "Change")).tag("change")
                        Text(L("Prezzo", "Price")).tag("price")
                        Text(L("Nome", "Name")).tag("name")
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    .help(L("Quali 500 righe caricare; le intestazioni delle colonne ordinano quelle mostrate.", "Which 500 rows to load; the column headers sort those shown."))
                }
            }
        }
    }

    private func footer(_ t: MarketTable) -> some View {
        HStack {
            Text(Lf("{rows} di {total_items} oggetti", "{rows} of {total_items} items", ["rows": "\(Fmt.int(t.rows.count))", "total_items": "\(Fmt.int(t.totalItems))"]))
            Spacer()
            Text(Fmt.date(t.takenAt))
        }
        .font(.acCaption)
        .foregroundStyle(Color.muted)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func load() async {
        // Typing restarts this task: wait for a pause before searching.
        if !query.isEmpty {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
        }
        let market = model.market
        let q = query
        let s = sort
        let c = category
        let liquid = liquidOnly
        let answer = await model.call { try $0.marketTable(market: market, query: q, sort: s, limit: 500, category: c, liquidOnly: liquid) }
        guard !Task.isCancelled else { return }
        // (The rows of another search are no answer to this one.)
        table = answer
        failed = answer == nil
    }
}

struct ItemDetailView: View {
    @EnvironmentObject var model: AppModel
    let itemId: UInt32
    @State private var detail: ItemDetail?
    /// The house `detail` is of: an alert is saved there, whatever house is
    /// chosen meanwhile.
    @State private var home: MarketId?
    /// "Unwatch" pressed, its answer on the way.
    @State private var stopping = false
    @State private var failed = false
    @State private var refs: [PriceRefInfo] = []
    /// The chart's period: `24h`, `7d` or `30d` (with the 24 h forecast on
    /// the first, the 7-day one on the others).
    @State private var horizon = "7d"
    @State private var alertBelow: Int64?
    @State private var alertAbove: Int64?
    @State private var belowUnreadable = false
    @State private var aboveUnreadable = false
    /// A coming event that moves this item, and how.
    @State private var event: GameEventInfo?
    @State private var eventItem: EventItemInfo?
    @State private var showStats = false
    /// The lot typed in the liquidity card, and the liquidity at that
    /// quantity (nil: the quantity the engine chose).
    @State private var chosenLot: UInt64?
    @State private var atLot: LiquidityInfo?
    @State private var askingLot = false
    /// The "like last time" path (`last_time_path`): today's price moved
    /// as the previous event of the same kind moved its group; nil without
    /// an event near. Not a forecast.
    @State private var lastTime: LastTimePathInfo?
    /// The path's point under the pointer, with its label on the chart.
    @State private var pathHover: PathPointInfo?
    /// The stock advice for this item, when the player holds some: the
    /// verdict at the top.
    @State private var advice: StockAdviceInfo?

    var body: some View {
        ScrollView {
            if let d = detail {
                // The decision first (price, references, liquidity), the one
                // action (watch) before the forecast and the statistics.
                VStack(alignment: .leading, spacing: 14) {
                    header(d)
                    // (Together, so a page with nothing to offer has no gap for it.)
                    VStack(alignment: .leading, spacing: 0) {
                        verdict(d)
                        if let q = d.quote, q.minBuyout > 0, d.holdings.isEmpty { WantItem(itemId: d.item.id, price: q.minBuyout) }
                    }
                    if let r = d.marketReset { resetNote(r) }
                    if let m = d.moved, m.away || !m.facts.isEmpty { moveNote(m) }
                    if let e = event, let i = eventItem { eventNote(e, i) }
                    chart(d)
                    if !refs.isEmpty { referencesPanel }
                    if d.liquidity != nil || Self.regionSales(d.quote) != nil { liquidityPanel(d) }
                    if let de = d.disenchant { disenchant(de) }
                    if !d.craftedBy.isEmpty { crafted(d) }
                    if !d.usedIn.isEmpty {
                        Panel(title: L("Usato in", "Used in")) {
                            Text(d.usedIn.joined(separator: " · ")).font(.acCallout)
                        }
                    }
                    WhereToFindPanel(itemId: d.item.id)
                    if !d.holdings.isEmpty { holdings(d) }
                    watch(d)
                    forecastPanel(d)
                    stats(d)
                }
                .padding(16)
            } else {
                ListGap(answered: false, failed: failed, retry: { await load() }) { EmptyView() }
            }
        }
        .task(id: model.revision) { await load() }
    }

    private func load() async {
        let market = model.market
        let id = itemId
        let answer = await model.call { try $0.itemDetail(market: market, itemId: id) }
        guard !Task.isCancelled else { return }
        failed = answer == nil
        if let answer {
            // The amounts first, so the fields open with them; two being
            // typed while new prices come in stay as they are.
            if !belowUnreadable && alertBelow == detail?.alertBelow { alertBelow = answer.alertBelow }
            if !aboveUnreadable && alertAbove == detail?.alertAbove { alertAbove = answer.alertAbove }
            detail = answer
            home = market
            stopping = false
        }
        refs = await model.call { try $0.priceReferences(market: market, itemId: id) } ?? []
        // A quantity typed before stays across refreshes.
        if let lot = chosenLot {
            await askLiquidity(lot)
        } else {
            atLot = nil
        }
        let events = await model.call { try $0.upcomingEvents(market: market) } ?? []
        event = events.first { e in e.items.contains { $0.itemId == id } }
        eventItem = event?.items.first { $0.itemId == id }
        lastTime = await model.quietCall { try $0.lastTimePath(market: market, itemId: id) } ?? nil
        pathHover = nil
        advice = (await model.quietCall { try $0.stockAdvice(market: market) } ?? []).first { $0.itemId == id }
    }

    /// The verdict, first: what to do with the units held (the stock
    /// advice, the same words as Production › Your stock), else the best of
    /// disenchant, merchant and auction, else how it sells here; how long
    /// what is on sale takes to sell, in plain words.
    @ViewBuilder
    private func verdict(_ d: ItemDetail) -> some View {
        let head: String? = {
            if let a = advice, a.action != "keep" { return StockAdviceView.short(a) }
            if let de = d.disenchant, de.best != "unknown", de.best != "tie" { return disenchantVerdict(de) }
            if let a = advice { return StockAdviceView.short(a) }
            if let l = d.liquidity {
                let sold = Self.soldWords(d)
                // (Held with no advice: up for sale already, bound, in today's plan.)
                let held = d.holdings.reduce(0) { $0 + $1.quantity }
                if held > 0 {
                    return Lf("Ne hai {n}. Liquidità {speed}, venduti: {sold}.", "You hold {n}. Liquidity {speed}, sold: {sold}.", ["n": "\(Fmt.int(held))", "speed": "\(Fmt.liquidity(l.grade))", "sold": "\(sold)"])
                }
                return Lf("Non ne hai. Liquidità {speed}, venduti: {sold}.", "You hold none. Liquidity {speed}, sold: {sold}.", ["speed": "\(Fmt.liquidity(l.grade))", "sold": "\(sold)"])
            }
            return nil
        }()
        // The whole sentence under the head, without saying it twice.
        let more: String? = advice.flatMap { a -> String? in
            guard a.action != "keep" else { return nil }
            let full = StockAdviceView.detail(a)
            let short = StockAdviceView.short(a)
            let rest = full.hasPrefix(short) ? String(full.dropFirst(short.count)).trimmingCharacters(in: .whitespaces) : full
            return rest.isEmpty ? nil : rest
        }
        let supply = d.liquidity?.daysOfSupply
        if head != nil || supply != nil {
            VStack(alignment: .leading, spacing: 3) {
                if let head { Text(head).font(.acCallout.weight(.semibold)).fixedSize(horizontal: false, vertical: true) }
                if let more, more != head { Text(more).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true) }
                if let supply {
                    Text(Lf("Tempo per vendere tutto quello in vendita, al ritmo di oggi: {supply}", "Time to sell everything on sale, at today's pace: {supply}", ["supply": "\(Fmt.days(supply))"]))
                        .font(.acCaption).foregroundStyle(Color.muted)
                        .help(Fmt.glossary("liquidita"))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.gold.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    /// A market reset: the whole offer bought out and listed again at three
    /// times the usual price or more. Asked only until units are seen
    /// bought at the new level (no margin is counted on it); then how many
    /// sell a day and the most to post at once. The same note as the
    /// Windows app's (desktop/src/pages/MarketDetail.tsx).
    private func resetNote(_ r: MarketResetInfo) -> some View {
        let selling = r.state == "selling"
        var facts = [
            Lf("{units} in vendita al nuovo prezzo", "{units} on sale at the new price", ["units": "\(Fmt.int(r.units))"]),
            Lf("visto dal {since}", "seen since {since}", ["since": "\(Fmt.date(r.since))"]),
        ]
        if selling {
            let perDay = Fmt.int(Int64(r.perDay.rounded()))
            facts.append(Lf("circa {per_day} al giorno, al massimo {cap} alla volta", "about {per_day} a day, at most {cap} at a time", ["per_day": "\(perDay)", "cap": "\(Fmt.int(r.cap))"]))
        } else {
            facts.append(L("nessun margine contato sul nuovo prezzo", "no margin counted on the new price"))
        }
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.caution)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(L("Mercato ripreso", "Market reset")).font(.acCallout.weight(.semibold))
                    Chip(text: selling ? L("si vende", "selling") : L("solo chiesto", "asked only"), color: selling ? Color.profit : Color.caution)
                        .help(selling ? L("Unità viste comprate al nuovo prezzo", "Units seen bought at the new price") : L("Nessuno visto comprare al nuovo prezzo", "Nobody seen buying at the new price"))
                }
                Text(r.text).font(.acCallout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text(facts.joined(separator: " · ")).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                if let own = r.ownSales {
                    Text(own).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
        }
        .padding(10)
        .background(Color.caution.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
    }

    /// Why the price stands where it stands: how far from the usual one,
    /// what is on sale and what the rest of its kind did, then how often
    /// such a price comes back and what follows.
    private func moveNote(_ m: MoveInfo) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: m.change < 0 ? "chart.line.downtrend.xyaxis" : "chart.line.uptrend.xyaxis").foregroundStyle(Color.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.headline).font(.acCallout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                if !m.facts.isEmpty {
                    Text(m.facts.joined(separator: " ")).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                }
                if let outlook = m.outlook {
                    Text(outlook).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let so = m.so {
                    Text(so).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
            Spacer()
        }
        .padding(10)
        .background(Color.gold.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }

    private func eventNote(_ e: GameEventInfo, _ i: EventItemInfo) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "flag.2.crossed.fill").foregroundStyle(Color.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title + " · " + DashboardView.countdown(e.startsAt)).font(.acCallout.weight(.semibold))
                Text((i.expect == "up" ? L("Domanda in salita", "Demand rising") : L("Prezzo in calo", "Price falling")) + ": " + i.why)
                    .font(.acCaption).foregroundStyle(i.expect == "up" ? Color.profit : Color.loss)
                // What the market actually did since the run-up began: the
                // expectation checked against this auction house.
                if let c = i.changeRunUp {
                    let since = Fmt.date(Date(timeIntervalSince1970: TimeInterval(e.runUpFrom)), time: .omitted)
                    // Against the whole market: an item falling less than
                    // everything else is still lifted by the event.
                    let relative = e.marketChange.map { c - $0 }
                    Text(Lf("Misurato qui dal {since}: ", "Measured here since {since}: ", ["since": "\(since)"]) + Fmt.percent(c)
                         + (e.marketChange.map { Lf(" (mercato {market_change})", " (market {market_change})", ["market_change": "\(Fmt.percent($0))"]) } ?? "")
                         + ((i.expect == "up") == ((relative ?? c) >= 0) ? "" : L(" · finora il contrario", " · the opposite so far")))
                        .font(.acCaption.monospacedDigit()).foregroundStyle(Color.muted)
                }
            }
            Spacer()
        }
        .padding(10)
        .background(Color.gold.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func header(_ d: ItemDetail) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                ItemName(name: d.item.name, quality: d.item.quality).font(.acTitle3.weight(.semibold))
                Text("#\(d.item.id)" + (d.item.className.map { " · \(Fmt.category($0))" } ?? "") + (d.item.itemLevel.map { " · ilvl \($0)" } ?? ""))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
            Spacer()
            // Watch from the header: the same call as the panel below.
            Button { Task { await toggleWatch(d) } } label: {
                Image(systemName: d.watched ? "star.fill" : "star").foregroundStyle(Color.gold)
            }
            .buttonStyle(.borderless)
            .disabled(!d.watched && (belowUnreadable || aboveUnreadable))
            .help(d.watched ? L("Smetti di osservare", "Unwatch") : L("Osserva", "Watch"))
            // The item's page on Umbral Market, as Umbral's terms ask of the
            // data it gives (an item linked to its page).
            if let url = d.sourceUrl.flatMap(URL.init(string:)) {
                Link("Umbral Market \u{2197}", destination: url)
                    .foregroundStyle(Color.gold)
                    .help(L("Scheda dell'oggetto su Umbral Market", "The item's page on Umbral Market"))
            }
        }
    }

    private struct SeriesPoint: Identifiable {
        let id = UUID()
        let date: Date
        let value: Double
        let series: String
    }

    /// The price axis around the data, with a margin: a flat series (a single
    /// day of data) still gets a readable axis around its price. An isolated
    /// spike (one mis-listed day) is left above the axis instead of flattening
    /// every other day: `clipped` tells the caption.
    static func yScale(_ values: [Double]) -> (domain: ClosedRange<Double>, clipped: Bool) {
        let finite = values.filter { $0.isFinite && $0 > 0 }.sorted()
        guard let lo = finite.first, var hi = finite.last else { return (0...1, false) }
        var clipped = false
        if finite.count >= 8 {
            let p90 = finite[Int(Double(finite.count - 1) * 0.9)]
            if hi > p90 * 2 {
                hi = p90 * 1.3
                clipped = true
            }
        }
        let pad = max((hi - lo) * 0.08, hi * 0.05, 0.0001)
        return (max(0, lo - pad)...(hi + pad), clipped)
    }

    /// The price axis: the history and the forecast's mean decide it; the
    /// forecast band may widen it by half at most, and is clipped beyond, so
    /// an uncertain forecast never flattens the prices actually seen.
    static func chartScale(history: [Double], means: [Double], band: [Double]) -> (domain: ClosedRange<Double>, clipped: Bool) {
        let base = yScale(history + means)
        let span = max(base.domain.upperBound - base.domain.lowerBound, base.domain.upperBound * 0.1)
        let finite = band.filter { $0.isFinite && $0 > 0 }
        guard let lo = finite.min(), let hi = finite.max() else { return base }
        let lower = max(0, min(base.domain.lowerBound, max(lo, base.domain.lowerBound - span * 0.5)))
        let upper = max(base.domain.upperBound, min(hi, base.domain.upperBound + span * 0.5))
        return (lower...upper, base.clipped)
    }

    private func chart(_ d: ItemDetail) -> some View {
        let days: Int64 = horizon == "24h" ? 1 : (horizon == "7d" ? 7 : 30)
        let now = Int64(Date().timeIntervalSince1970)
        let since = now - days * 86_400
        let window = d.history.filter { $0.at >= since }
        let history = window.flatMap { h in [
            SeriesPoint(date: Date(timeIntervalSince1970: TimeInterval(h.at)), value: Double(h.marketValue) / 10_000, series: L("Mercato", "Market")),
            SeriesPoint(date: Date(timeIntervalSince1970: TimeInterval(h.at)), value: Double(h.minBuyout) / 10_000, series: L("Minimo", "Min")),
        ] }
        // The forecast the period calls for: the next day on 24 hours, the
        // next week on 7 and 30 days.
        let forecast = horizon == "24h" ? d.forecast24h : d.forecast7d
        let points = forecast?.points ?? []
        // The "like last time" path, from now on: it may widen the price
        // axis as the band does, never as the prices seen. Not on the
        // 24-hour view: two weeks ahead would squash its day of history.
        let path: [PathPointInfo] = horizon == "24h" ? [] : (lastTime?.points ?? [])
        let band: [Double] = points.flatMap { [Double($0.lo80) / 10_000, Double($0.hi80) / 10_000] }
        let pathValues: [Double] = path.map { Double($0.value) / 10_000 }
        let scale = Self.chartScale(history: history.map(\.value),
                                    means: points.map { Double($0.mean) / 10_000 },
                                    band: band + pathValues)
        // The time axis is the period itself, then the forecast, or the
        // path when it reaches further: a period with little history shows
        // where the history starts.
        let start = Date(timeIntervalSince1970: TimeInterval(since))
        let lastAt: Int64 = max(now, points.last?.at ?? now, path.map(\.at).max() ?? now)
        let end = Date(timeIntervalSince1970: TimeInterval(lastAt))
        let firstSeen = window.first.map { Date(timeIntervalSince1970: TimeInterval($0.at)) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(L("Prezzo", "Price")).font(.acHeadline)
                HelpTip(L("A destra di \"ora\" la previsione, con la fascia all'80 %. L'app registra un punto a ogni aggiornamento del mercato: lo storico si allunga da solo.",
                          "Right of \"now\" is the forecast, with its 80 % band. The app records a point at every market refresh: the history grows by itself."))
                Spacer()
                Picker("", selection: $horizon) {
                    Text(L("24 ore", "24 hours")).tag("24h")
                    Text(L("7 giorni", "7 days")).tag("7d")
                    Text(L("30 giorni", "30 days")).tag("30d")
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
            }
            if let p = lastTime, !path.isEmpty { pathLegend(p) }
            Chart {
                ForEach(history) { p in
                    LineMark(x: .value("t", p.date), y: .value("g", p.value), series: .value("s", p.series))
                        .foregroundStyle(by: .value("s", p.series))
                        .lineStyle(StrokeStyle(lineWidth: p.series == L("Mercato", "Market") ? 2 : 1))
                        .interpolationMethod(.monotone)
                }
                // One band (80 %): two bands in one series draw a saw.
                ForEach(points, id: \.at) { p in
                    AreaMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(p.at))),
                             yStart: .value("lo", Double(p.lo80) / 10_000),
                             yEnd: .value("hi", Double(p.hi80) / 10_000))
                        .foregroundStyle(Color.gold.opacity(0.16))
                        .interpolationMethod(.monotone)
                }
                // The "like last time" path: dashed and muted, over the
                // band and under the forecast's line.
                ForEach(path, id: \.at) { p in
                    LineMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(p.at))), y: .value("g", Double(p.value) / 10_000),
                             series: .value("s", Self.pathSeries))
                        .foregroundStyle(Self.pathColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
                if let h = pathHover {
                    PointMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(h.at))), y: .value("g", Double(h.value) / 10_000))
                        .foregroundStyle(Self.pathColor)
                        .symbolSize(28)
                        .annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            Text(Self.pathPointText(h))
                                .font(.acCaption2.monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.surface, in: RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.hairline, lineWidth: 1))
                        }
                }
                ForEach(points, id: \.at) { p in
                    LineMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(p.at))), y: .value("g", Double(p.mean) / 10_000),
                             series: .value("s", L("Previsione", "Forecast")))
                        .foregroundStyle(Color.gold)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                }
                RuleMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(now))))
                    .foregroundStyle(Color.hairline)
                    .annotation(position: .top, alignment: .leading) { Text(L("ora", "now")).font(.acCaption2).foregroundStyle(Color.muted) }
                // The event this item moves, where it falls on the axis.
                if let e = event, e.startsAt >= since, e.startsAt <= lastAt {
                    RuleMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(e.startsAt))))
                        .foregroundStyle(Color.gold.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .annotation(position: .top, alignment: .trailing) {
                            Image(systemName: "flag.2.crossed.fill").font(.acCaption2).foregroundStyle(Color.gold)
                        }
                }
            }
            .chartXScale(domain: start...end)
            .chartForegroundStyleScale([
                L("Mercato", "Market"): Color.gold,
                L("Minimo", "Min"): Color.emerald.opacity(0.75),
                L("Previsione", "Forecast"): Color.goldBright,
            ])
            .chartYScale(domain: scale.domain)
            .chartPlotStyle { plot in plot.clipped() }
            .chartYAxis {
                AxisMarks(position: .trailing) { value in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    AxisValueLabel { Text(Fmt.coins(Int64(((value.as(Double.self) ?? 0) * 10_000).rounded()))).font(.acCaption2) }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    if horizon == "24h" {
                        AxisValueLabel(format: .dateTime.hour().locale(Fmt.locale))
                    } else {
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Fmt.locale))
                    }
                }
            }
            .chartLegend(position: .top, alignment: .leading)
            // Over the path's days, the pointer labels its nearest point.
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(Color.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            var next: PathPointInfo? = nil
                            if case .active(let location) = phase {
                                next = Self.pathPoint(path, at: location, proxy: proxy, geo: geo)
                            }
                            if next != pathHover { pathHover = next }
                        }
                }
            }
            .frame(height: 240)
            if window.count < 2 {
                Text(L("Pochi punti in questo periodo.", "Few points in this period."))
                    .font(.acCaption).foregroundStyle(Color.muted)
            } else if let first = firstSeen, first.timeIntervalSince(start) > 86_400 {
                Text(Lf("Storico disponibile dal {first}.", "History available since {first}.", ["first": Fmt.date(first, time: .omitted)]))
                    .font(.acCaption).foregroundStyle(Color.muted)
            } else if scale.clipped {
                Text(L("Picchi isolati fuori scala: un singolo giorno anomalo non schiaccia il grafico.", "Isolated spikes off the scale: one odd day does not flatten the chart."))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
        }
    }

    /// The "like last time" path's series and colour: muted, not the
    /// forecast's gold.
    private static let pathSeries = "last-time"
    private static let pathColor = Color.muted

    /// The path's legend entry above the chart: a dashed stroke and its
    /// label, the note ("not a forecast: …") as its tooltip and behind the
    /// "?".
    private func pathLegend(_ p: LastTimePathInfo) -> some View {
        HStack(spacing: 6) {
            Path { line in
                line.move(to: CGPoint(x: 0, y: 1))
                line.addLine(to: CGPoint(x: 18, y: 1))
            }
            .stroke(Self.pathColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            .frame(width: 18, height: 2)
            Text(p.label).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.tail).help(p.label)
            if !p.note.isEmpty { HelpTip(p.note, label: p.label) }
            Spacer(minLength: 0)
        }
        .help(p.note)
    }

    /// The path's point nearest the pointer, while the pointer is over the
    /// path's days (half a day either side); nil elsewhere.
    private static func pathPoint(_ path: [PathPointInfo], at location: CGPoint, proxy: ChartProxy, geo: GeometryProxy) -> PathPointInfo? {
        guard let first = path.map(\.at).min(), let last = path.map(\.at).max(), let frame = proxy.plotFrame else { return nil }
        let x = location.x - geo[frame].origin.x
        guard let date = proxy.value(atX: x, as: Date.self) else { return nil }
        let t = Int64(date.timeIntervalSince1970)
        guard t >= first - 43_200, t <= last + 43_200 else { return nil }
        return path.min { abs($0.at - t) < abs($1.at - t) }
    }

    /// A point of the path as its label says it: `12 dic: circa 1g 20s`
    /// (`Dec 12: about 1g 20s`).
    static func pathPointText(_ p: PathPointInfo) -> String {
        let day = Fmt.day(p.at)
        let value = Fmt.compactCoins(p.value)
        return Lf("{at}: circa {value}", "{at}: about {value}", ["at": "\(day)", "value": "\(value)"])
    }

    static func modelName(_ label: String) -> String {
        switch label {
        case "Naive": return L("Prezzo fermo", "Naive")
        case "Recent trend (drift)": return L("Tendenza recente", "Recent trend (drift)")
        case "Seasonal naive": return L("Ritmo ripetuto", "Seasonal naive")
        case "Exponential smoothing": return L("Livellamento esponenziale", "Exponential smoothing")
        case "Damped trend (Holt)": return L("Tendenza smorzata (Holt)", "Damped trend (Holt)")
        case "Holt-Winters (seasonal)": return L("Holt-Winters (stagionale)", "Holt-Winters (seasonal)")
        case "Back toward the week's median": return L("Ritorno verso la settimana", "Back toward the week's median")
        default: return label
        }
    }

    /// What the chosen model says, in plain words: a flat line is a finding
    /// (no trend held up on the past), not a missing forecast.
    static func modelMeaning(_ f: PriceForecast, event: GameEventInfo?) -> String {
        let end = f.points.last?.mean ?? 0
        let lastSeen = (f.points.first?.at ?? 0) - f.stepSecs
        var s: String
        switch f.model {
        case "Naive", "Exponential smoothing":
            s = Lf("Nessuna tendenza ha retto sui dati passati: la previsione migliore è che il prezzo resti intorno a {end}. La fascia dice quanto può muoversi.", "No trend held up on the past data: the best forecast is that the price stays around {end}. The band says how far it may move.", ["end": "\(Fmt.coins(end))"])
        case "Recent trend (drift)":
            s = Lf("Segue la tendenza delle ultime due settimane, che sui dati passati ha previsto meglio di un prezzo fermo: {expected_change_pct} a fine periodo.", "It follows the trend of the last two weeks, which forecast better than a still price on the past data: {expected_change_pct} by the end of the period.", ["expected_change_pct": "\(Fmt.percent(f.expectedChangePct))"])
        case "Damped trend (Holt)":
            s = Lf("Una tendenza che rallenta: {expected_change_pct} a fine periodo.", "A trend that slows down: {expected_change_pct} by the end of the period.", ["expected_change_pct": "\(Fmt.percent(f.expectedChangePct))"])
        case "Back toward the week's median":
            s = Lf("Il prezzo tende a tornare verso quello della sua ultima settimana, che sui dati passati ha previsto meglio di un prezzo fermo: circa {end} a fine periodo. Un prezzo sceso sotto la settimana resta così il primo giorno.", "The price tends to go back toward its last week's, which forecast better than a still price on the past data: about {end} by the end of the period. A price that fell below its week stays there the first day.", ["end": "\(Fmt.coins(end))"])
        default:
            s = L("Un ritmo che si ripete (ore della sera, giorni di reset): la linea lo segue.", "A rhythm that repeats (evening hours, reset days): the line follows it.")
        }
        if let e = event, let last = f.points.last?.at, e.startsAt > lastSeen, e.startsAt <= last {
            // Italian writes the event's name in lower case inside a sentence.
            s += " " + Lf("Il modello guarda solo i prezzi: non sa che {event} cade in questo periodo.",
                          "The model only sees prices: it does not know that {event} falls in this period.",
                          ["event": L(e.title.lowercased(), e.title)])
        }
        return s
    }

    /// The forecast of the chart's period, with the value expected in a day
    /// and in three beside it, and a hotfix that moved its price level
    /// lately; hidden when there is none of them.
    @ViewBuilder
    private func forecastPanel(_ d: ItemDetail) -> some View {
        let f = horizon == "24h" ? d.forecast24h : d.forecast7d
        let expected = Self.expectedLine(d)
        let level = [d.priceLevel, d.quest].compactMap { $0 }.joined(separator: "\n")
        if f != nil || expected != nil || !level.isEmpty {
            forecastSummary(f, expected: expected, level: level.isEmpty ? nil : level)
        }
    }

    /// `Atteso tra un giorno 12s, tra tre 13s`: the market value expected in
    /// a day and in three, in coins (nil when the engine has neither).
    static func expectedLine(_ d: ItemDetail) -> Text? {
        if let one = d.expectedPrice1d, let three = d.expectedPrice3d {
            return Text(L("Atteso tra un giorno ", "Expected in a day ")) + Text(coins: one) + Text(L(", tra tre ", ", in three ")) + Text(coins: three)
        }
        if let one = d.expectedPrice1d {
            return Text(L("Atteso tra un giorno ", "Expected in a day ")) + Text(coins: one)
        }
        if let three = d.expectedPrice3d {
            return Text(L("Atteso tra tre giorni ", "Expected in three days ")) + Text(coins: three)
        }
        return nil
    }

    /// The forecast in one line: change, direction, the price at the end of
    /// the period and its 80 % band; under it the value expected in a day
    /// and in three, and the hotfix that moved the price level lately (its
    /// figures count only the days since). The model and its scores are
    /// behind "?".
    private func forecastSummary(_ f: PriceForecast?, expected: Text?, level: String?) -> some View {
        Panel(title: L("Previsione", "Forecast"), help: f.map { forecastHelp($0) }) {
            VStack(alignment: .leading, spacing: 4) {
                if let f {
                    let last = f.points.last
                    let direction = f.direction == "up" ? L("in salita", "rising") : (f.direction == "down" ? L("in discesa", "falling") : L("stabile", "flat"))
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Fmt.percent(f.expectedChangePct)).font(.acCallout.monospacedDigit().weight(.semibold)).foregroundStyle(Color.signed(f.expectedChangePct))
                        Text(verbatim: "· " + direction).foregroundStyle(Color.muted)
                        if let last {
                            Text(verbatim: "·").foregroundStyle(Color.muted)
                            Text(coins: last.mean).monospacedDigit()
                            Text(verbatim: "(\(Fmt.coins(last.lo80)) – \(Fmt.coins(last.hi80)))").font(.acCaption).foregroundStyle(Color.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.acCallout)
                }
                if let expected {
                    expected
                        .font(f == nil ? Font.acCallout.monospacedDigit() : Font.acCaption.monospacedDigit())
                        .foregroundStyle(f == nil ? Color.primary : Color.muted)
                }
                if let level {
                    Text(verbatim: level).font(.acCaption).foregroundStyle(.orange)
                }
            }
        }
    }

    /// The model, its confidence and what it means, for the forecast's "?".
    private func forecastHelp(_ f: PriceForecast) -> String {
        let confidence: String
        switch f.confidence {
        case "high": confidence = L("alta", "high")
        case "medium": confidence = L("media", "medium")
        default: confidence = L("bassa", "low")
        }
        let modelLine = Self.modelName(f.model) + " · " + L("affidabilità ", "confidence ") + confidence
            + (f.mase.map { " · MASE " + Fmt.number($0, digits: 2) } ?? "")
        return modelLine + "\n\n" + Self.modelMeaning(f, event: event) + "\n\n" + L(
            "Modello scelto con backtest sullo storico locale (MASE < 1 batte la previsione ingenua). La fascia mostra l'incertezza: non è una garanzia.",
            "Model chosen by backtesting on local history (MASE < 1 beats the naive forecast). The band shows the uncertainty: not a guarantee."
        )
    }

    /// Every reference price side by side, as traders compare them.
    private var referencesPanel: some View {
        Panel(title: L("Riferimenti di prezzo", "Price references"),
              help: L("Le altre case d'aste sono quelle della stessa regione e dello stesso tipo di reame, all'ultimo aggiornamento (massimo 2 giorni).", "Other houses are those of the same region and ruleset, at their last refresh (at most 2 days old).")) {
            let market = refs.first(where: { $0.kind == "market" })?.value
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 10) {
                ForEach(refs, id: \.kind) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Fmt.priceRef(r.kind)).font(.acCaption).foregroundStyle(Color.muted)
                        Text(coins: r.value).font(.acCallout.monospacedDigit())
                        if let m = market, m > 0, r.kind != "market" {
                            let pct = (Double(r.value) / Double(m) - 1) * 100
                            Text(Fmt.percent(pct, digits: 0)).font(.acCaption2.monospacedDigit())
                                .foregroundStyle(abs(pct) < 3 ? Color.muted : (pct > 0 ? Color.profit : Color.loss))
                        }
                    }
                }
            }
        }
    }

    /// Liquidity at the player's price: the sentence (sales an hour,
    /// undercuts, time at the front, the lot's hours, the length to post),
    /// the quantity that asks again, the length's odds, where the figures
    /// come from, the turnover, the region's sales. The net of each length
    /// and the sessions counted are behind "?".
    private func liquidityPanel(_ d: ItemDetail) -> some View {
        let base = d.liquidity
        let l = atLot ?? base
        let atPrice = l.map { $0.perHour != nil || $0.lot != nil || $0.sell != nil } ?? false
        return Panel(title: L("Liquidità", "Liquidity"),
                     help: atPrice ? l.map { Self.liquidityHelp($0) } : nil,
                     trailing: base.map { AnyView(Chip(text: Fmt.liquidity($0.grade), color: Color.liquidity($0.grade))) }) {
            VStack(alignment: .leading, spacing: 10) {
                if let l, atPrice {
                    Text(Self.liquiditySentence(l))
                        .font(.acCallout)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(askingLot ? 0.55 : 1)
                    HStack(spacing: 8) {
                        Text(L("Quantità", "Quantity")).foregroundStyle(Color.muted)
                        NumberField(value: Double(chosenLot ?? base?.lot ?? 1), range: 1...100_000, step: 1, unit: L("unità", "units")) { v in
                            let quantity = UInt64(max(1, v.rounded()))
                            chosenLot = quantity
                            Task { await askLiquidity(quantity) }
                        }
                        if askingLot { ProgressView().controlSize(.small) }
                        Spacer(minLength: 0)
                        if let a = l.sell, a.reason != "not_worth" {
                            Chip(text: Fmt.speed(a.speed), color: Color.speed(a.speed))
                        }
                    }
                    .font(.acCallout)
                    Text(Self.liquiditySources(l)).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let base {
                    HStack(spacing: 24) {
                        stat(L("Venduti al giorno", "Sold per day"), Self.soldWords(d))
                        stat(L("Oro scambiato al giorno", "Turnover per day"), Fmt.coins(base.turnoverPerDay))
                        stat(L("Tempo per vendere tutto", "Time to sell it all"), Fmt.days(base.daysOfSupply))
                    }
                }
                if let region = Self.regionSales(d.quote) {
                    region.font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The liquidity at another quantity, from the engine (off the main
    /// thread; an error arrives as the app's alert).
    private func askLiquidity(_ quantity: UInt64) async {
        let market = model.market
        let id = itemId
        askingLot = true
        defer { askingLot = false }
        let found = await model.call { try $0.itemLiquidity(market: market, itemId: id, quantity: quantity) }
        if let l = found ?? nil { atLot = l }
    }

    /// How many sell, in one sentence: an hour from one an hour, a day below.
    static func salesRate(_ perHour: Double?) -> String {
        guard let perHour, perHour.isFinite else { return L("Vendite non note.", "Sales not known.") }
        if perHour >= 1 {
            let n = Fmt.int(Int64(perHour.rounded()))
            return Lf("Se ne vendono circa {per_hour} l'ora.", "About {per_hour} sell an hour.", ["per_hour": "\(n)"])
        }
        let day = perHour * 24
        if day >= 1.5 {
            let n = Fmt.int(Int64(day.rounded()))
            return Lf("Se ne vendono circa {day} al giorno.", "About {day} sell a day.", ["day": "\(n)"])
        }
        if day >= 0.5 { return L("Se ne vende circa una al giorno.", "About one sells a day.") }
        return L("Se ne vende meno di una al giorno.", "Fewer than one sells a day.")
    }

    /// `Se ne vendono circa 17 l'ora. Qualcuno va sotto il minimo ogni 2
    /// ore; un'asta resta in testa metà del tempo. 20 unità: circa 5 ore.
    /// Durata consigliata: 24 h, vende prima che scada 8 volte su 10.`
    static func liquiditySentence(_ l: LiquidityInfo) -> String {
        var parts = [salesRate(l.perHour)]
        let undercut: String
        if let every = l.undercutEveryHours, every.isFinite {
            undercut = L("Qualcuno va sotto il minimo ", "Someone undercuts the lowest price ") + Fmt.every(every)
        } else {
            undercut = L("Quanto spesso qualcuno va sotto il minimo: non misurato", "How often someone undercuts: not measured")
        }
        if let share = l.frontShare, share.isFinite {
            parts.append(undercut + "; " + L("un'asta resta in testa ", "a listing stays at the front ") + Fmt.shareOfTime(share) + ".")
        } else {
            parts.append(undercut + ".")
        }
        if let lot = l.lot, let hours = l.lotHours {
            let time = Fmt.aboutHours(hours)
            let values = ["n": Fmt.int(lot), "hours": time]
            parts.append(Lang.isOne(Int(lot)) ? Lf("{n} unità: {hours}.", "{n} unit: {hours}.", values) : Lf("{n} unità: {hours}.", "{n} units: {hours}.", values))
        }
        if let a = l.sell {
            parts.append(a.reason == "not_worth"
                ? L("Non conviene venderla all'asta.", "Not worth selling at auction.")
                : Lf("Durata consigliata: {duration_hours} h, vende prima che scada {p_first_tenths} volte su 10.", "Suggested length: {duration_hours} h, sells before it expires {p_first_tenths} times in 10.", ["duration_hours": "\(a.durationHours)", "p_first_tenths": "\(a.pFirstTenths)"]))
        }
        return parts.joined(separator: " ")
    }

    /// `Nella regione si vende circa 3 inserzioni su 10; pagato in media
    /// 12s`: the feed's share of listings that sell and the average paid
    /// lately (nil when it says neither).
    static func regionSales(_ q: Quote?) -> Text? {
        guard let q, q.saleRate != nil || q.avgSale != nil else { return nil }
        var t = Text(verbatim: "")
        if let rate = q.saleRate {
            let tenths = rate.isFinite ? Int((rate * 10).rounded()) : 0
            t = t + Text(Lf("Nella regione si vende circa {tenths} inserzioni su 10", "In the region about {tenths} listings in 10 sell", ["tenths": "\(tenths)"]))
        }
        if let paid = q.avgSale {
            t = t + Text(q.saleRate != nil ? L("; pagato in media ", "; paid on average ") : L("Nella regione pagato in media ", "In the region paid on average "))
            t = t + Text(coins: paid)
        }
        return t
    }

    /// The item's sales a day in words: the median day of the last week
    /// with the range of the usual days when the house's sales are
    /// measured, else the figure the plan counts on.
    static func soldWords(_ d: ItemDetail) -> String {
        if let w = d.salesWeek { return Fmt.salesLine(w.median, low: w.low, high: w.high) }
        return Fmt.salesLine(d.liquidity?.soldPerDay)
    }

    /// Where the figures come from, small: the sales, the hours at the
    /// front, the player's own auctions the odds were tuned on, and where
    /// the chance comes from (the engine's words: this house's auctions
    /// followed hour by hour, or those followed at every house).
    static func liquiditySources(_ l: LiquidityInfo) -> String {
        var parts = [
            !l.salesText.isEmpty ? l.salesText : (l.salesSource == "house" ? L("vendite: viste in questa casa", "sales: seen at this house") : L("vendite: stima regionale adattata alla casa", "sales: regional estimate sized to the house")),
            l.frontHours > 0 ? Lf("in testa: dalle ultime {front_hours} ore", "at the front: from the last {front_hours} hours", ["front_hours": "\(Fmt.int(l.frontHours))"]) : L("in testa: stima iniziale", "at the front: first estimate"),
        ]
        if let a = l.sell, a.tunedOn > 0 {
            parts.append(Lf("tarato su {tuned_on} tue aste", "tuned on {tuned_on} of your auctions", ["tuned_on": "\(Fmt.int(a.tunedOn))"]))
        }
        if let a = l.sell, !a.oddsText.isEmpty {
            parts.append(a.oddsText)
        }
        return parts.joined(separator: " · ")
    }

    /// The "?" of the liquidity card: what the figures are, the net of each
    /// length, a tie, the sessions a day it counts on, where the undercuts
    /// come from.
    static func liquidityHelp(_ l: LiquidityInfo) -> String {
        var out = [
            L("Le cifre sono per la quantità scelta, al prezzo che l'app consiglia di chiedere: quante se ne vendono, quanto spesso qualcuno va sotto il prezzo più basso, quanto un'asta resta la più economica.",
              "The figures are for the quantity chosen, at the price the app advises asking: how many sell, how often someone goes under the lowest price, how long a listing stays the cheapest."),
        ]
        if let a = l.sell {
            if a.netPerUnit.count == 3 {
                let n2 = Fmt.coins(a.netPerUnit[0]), n8 = Fmt.coins(a.netPerUnit[1]), n24 = Fmt.coins(a.netPerUnit[2])
                out.append(Lf("Netto per unità, depositi persi contati: 2 h {n2} · 8 h {n8} · 24 h {n24}.", "Net per unit, deposits lost counted: 2 h {n2} · 8 h {n8} · 24 h {n24}.", ["n2": "\(n2)", "n8": "\(n8)", "n24": "\(n24)"]))
            }
            if a.reason == "tie_longer" {
                out.append(L("Le durate rendono quasi lo stesso (entro il 2%): l'app sceglie la più lunga.", "The lengths net almost the same (within 2%): the app picks the longer one."))
            }
            let times = a.sessions == 1 ? L("una volta al giorno", "once a day") : Lf("{sessions} volte al giorno", "{sessions} times a day", ["sessions": "\(a.sessions)"])
            let from: String
            switch a.sessionsSource {
            case "measured": from = L("misurato dall'addon", "measured by the addon")
            case "setting": from = L("scelto in Impostazioni", "chosen in Settings")
            default: from = L("predefinito, finché l'addon non ha misurato una settimana di gioco", "the default, until the addon has measured a week of play")
            }
            out.append(Lf("La durata conta che tu apra la casa d'aste {times} ({from}).", "The length counts on you opening the auction house {times} ({from}).", ["times": "\(times)", "from": "\(from)"]))
        }
        switch l.undercutSource {
        case "hours": out.append(L("Chi va sotto il minimo: dai prezzi orari salvati dall'app.", "Undercuts: from the hourly prices the app saved."))
        case "scans": out.append(L("Chi va sotto il minimo: dalle scansioni dell'addon.", "Undercuts: from the addon's scans."))
        default: break
        }
        return out.joined(separator: "\n\n")
    }

    /// The rest of the statistics, folded: minimum, market value and median
    /// are already among the references.
    private func stats(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Disclosure(L("Altre statistiche", "More statistics"), summary: L("14 giorni", "14 days"), isOpen: $showStats)
            if showStats {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                    if let q = d.quote {
                        GridRow {
                            stat(L("Quantità", "Quantity"), Fmt.int(q.quantity))
                            stat(L("Aste", "Auctions"), Fmt.int(q.auctions))
                            stat(L("Venduti al giorno", "Sold a day"), Fmt.salesLine(q.soldPerDay))
                        }
                    }
                    if let s = d.stats14d {
                        GridRow {
                            stat(L("Mediana 14 gg", "14 d median"), Fmt.coins(s.median))
                            stat(L("Volatilità", "Volatility"), s.volatility.map { Fmt.percent($0 * 100, signed: false) } ?? "—")
                                .help(L("Quanto il prezzo oscilla da un giorno all'altro.", "How much the price swings from one day to the next."))
                            stat(L("Trend al giorno", "Trend a day"), Fmt.percent(s.trendPctPerDay))
                        }
                        GridRow {
                            stat("Z-score", Fmt.number(s.zScore, digits: 2))
                                .help(L("Quanto il prezzo di oggi è lontano dalla sua media, in deviazioni standard: sotto −2 è insolitamente basso.",
                                        "How far today's price is from its mean, in standard deviations: below −2 is unusually low."))
                            stat(L("7 gg", "7 d"), Fmt.percent(s.change7d))
                            stat(L("Ritorno alla media", "Mean reversion"), d.halfLifeHours.map { Fmt.number($0, digits: 0) + " h" } ?? "—")
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card()
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.acCaption2).foregroundStyle(Color.muted)
            Text(value).font(.acCallout.monospacedDigit())
        }
    }

    /// The alerts. On a watched item a price is saved by itself, on Enter,
    /// on leaving its field or on leaving the page (a click on another
    /// button does not end the typing on a Mac); the button is there only
    /// while one typed is not saved. On another item Enter, or the button,
    /// starts watching.
    private func watch(_ d: ItemDetail) -> some View {
        // As drawn: the page may be gone when they are written.
        let below = alertBelow, above = alertAbove
        let unsaved = below != d.alertBelow || above != d.alertAbove
        let readable = !belowUnreadable && !aboveUnreadable
        let save: () -> Void = { Task { await watchItem(d, below: below, above: above) } }
        let leave: () -> Void = { if d.watched, unsaved, readable, !stopping { save() } }
        let enter: () -> Void = {
            if d.watched {
                leave()
            } else if readable, below != nil || above != nil {
                save()
            }
        }
        return Panel(title: L("Osservazione e avvisi", "Watch and alerts")) {
            HStack {
                MoneyField(title: L("Avvisa sotto", "Alert below"), copper: $alertBelow, unreadable: $belowUnreadable, onCommit: enter, onLeave: leave)
                MoneyField(title: L("Avvisa sopra", "Alert above"), copper: $alertAbove, unreadable: $aboveUnreadable, onCommit: enter, onLeave: leave)
                Spacer()
                if d.watched {
                    Button(L("Smetti di osservare", "Unwatch")) {
                        stopping = true
                        Task { await unwatch(d) }
                    }
                }
                if !d.watched || unsaved {
                    Button(d.watched ? L("Aggiorna avvisi", "Update alerts") : L("Osserva", "Watch"), action: save)
                        .buttonStyle(.borderedProminent)
                        .disabled(!readable)
                }
            }
        }
        .onDisappear(perform: leave)
    }

    private func watchItem(_ d: ItemDetail, below: Int64?, above: Int64?) async {
        let market = home ?? model.market
        if await model.call({ try $0.watch(market: market, itemId: d.item.id, alertBelow: below, alertAbove: above) }) != nil, d.watched {
            model.status = L("Avvisi salvati.", "Alerts saved.")
        }
        await model.reload()
    }

    private func unwatch(_ d: ItemDetail) async {
        let market = home ?? model.market
        _ = await model.call { try $0.unwatch(market: market, itemId: d.item.id) }
        await model.reload()
    }

    private func toggleWatch(_ d: ItemDetail) async {
        if d.watched {
            stopping = true
            await unwatch(d)
        } else {
            await watchItem(d, below: alertBelow, above: alertAbove)
        }
    }

    /// The best of an item's options, in words (`DisenchantInfo.best`).
    private func disenchantVerdict(_ d: DisenchantInfo) -> String {
        switch d.best {
        case "disenchant":
            return d.skill > 1 ? Lf("Disincantalo (serve Incantamento {skill}).", "Disenchant it (it needs Enchanting {skill}).", ["skill": "\(d.skill)"]) : L("Disincantalo.", "Disenchant it.")
        case "merchant": return L("Vendilo al mercante.", "Sell it to a merchant.")
        case "auction": return L("Mettilo all'asta.", "Put it up for auction.")
        case "tie": return L("Due strade rendono uguale: nessuna scelta.", "Two ways pay the same: no pick.")
        default: return L("Manca un prezzo: nessuna scelta.", "A price is missing: no pick.")
        }
    }

    /// A chance as the game's tables write it: 75 %, 0,5 %.
    private func chance(_ c: Double) -> String {
        let whole = abs(c * 100 - (c * 100).rounded()) < 1e-9
        return Fmt.percent(c * 100, signed: false, digits: whole ? 0 : 1)
    }

    /// The player's own disenchants of the item's band, as the addon's
    /// tooltip says them: "Your disenchants of this band: 34, on average
    /// 76s (the rules count as 60)".
    private func observedLine(_ d: DisenchantInfo) -> String {
        let n = d.observedCount ?? 0
        let avg = d.observedValue.map { Lf(", in media {observed_value}", ", on average {observed_value}", ["observed_value": "\(Fmt.coins($0))"]) } ?? L(", a un risultato manca un prezzo", ", a result has no price")
        var counts = ""
        if d.rulesDropped {
            if d.counted == nil {
                counts = L(" (non tornano con le regole)", " (they do not fit the rules)")
            } else if n >= 20 {
                counts = L(" (non tornano con le regole: contano solo loro)", " (they do not fit the rules: only they count)")
            } else {
                counts = L(" (non tornano con le regole: conta il valore più basso)", " (they do not fit the rules: the lower value counts)")
            }
        } else if d.observedValue != nil && d.expected != nil {
            counts = L(" (le regole contano come 60)", " (the rules count as 60)")
        }
        return Lf("I tuoi disincanti di questa fascia: {n}", "Your disenchants of this band: {n}", ["n": "\(n)"]) + avg + counts
    }

    /// Disenchant it, sell it to a merchant or at auction, as the addon's
    /// line in the item's tooltip: the three options, the better first, the
    /// best marked, and each result with its chance.
    private func disenchant(_ d: DisenchantInfo) -> some View {
        var options: [DisenchantOption] = [
            DisenchantOption(key: "disenchant", label: L("Disincanto (stima)", "Disenchant (estimate)"), value: d.counted, none: L("manca un prezzo", "a price is missing")),
            DisenchantOption(key: "merchant", label: L("Mercante", "Merchant"), value: d.merchant, none: L("non lo compra", "does not buy it")),
            DisenchantOption(key: "auction", label: L("Asta, netto", "Auction, net"), value: d.auction, none: L("nessun prezzo", "no price")),
        ]
        options.sort { ($0.value ?? Int64.min) > ($1.value ?? Int64.min) }
        let results = d.results.map { r -> String in
            let qty = r.min == r.max ? "\(r.min)" : "\(r.min)-\(r.max)"
            return "\(chance(r.chance)) \(qty)× \(r.name)"
        }.joined(separator: " · ")
        return Panel(title: L("Disincanto", "Disenchant"),
                     help: L("Stima dalle regole del gioco classico: ogni risultato con la sua probabilità, al prezzo di questa casa meno il taglio della casa d'aste (o a quello del mercante, se paga di più). L'addon registra i tuoi disincanti: la stima conta come 60 e i tuoi della stessa fascia si aggiungono dal primo, qui e nel gioco.",
                             "An estimate from the classic game's rules: each result with its chance, at this house's price less the cut (or a merchant's, when it pays more). The addon records your own disenchants: the estimate counts as 60, and yours of the same band are added from the first, here and in game.")) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(options) { o in
                    HStack(spacing: 6) {
                        Text(o.label).fontWeight(o.key == d.best ? .semibold : .regular)
                        if o.key == d.best { Chip(text: L("meglio", "best"), color: .profit) }
                        Spacer()
                        if let v = o.value { MoneyText(copper: v) } else { Text(o.none).foregroundStyle(Color.muted) }
                    }
                    .font(.acCallout)
                }
                Text(disenchantVerdict(d)).font(.acCaption).foregroundStyle(Color.muted)
                if !results.isEmpty { Text(results).font(.acCaption).foregroundStyle(Color.muted) }
                if d.observedCount != nil { Text(observedLine(d)).font(.acCaption).foregroundStyle(Color.muted) }
            }
        }
    }

    private func crafted(_ d: ItemDetail) -> some View {
        Panel(title: L("Si produce con", "Crafted with")) {
            ForEach(d.craftedBy) { c in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(c.name).font(.acCallout.weight(.medium))
                        if c.known { Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.profit).help(L("Ricetta nota", "Known recipe")) }
                        Spacer()
                        // (A material with no price: neither its cost nor
                        // its profit is known.)
                        if c.complete {
                            Text(L("costo ", "cost ") + Fmt.coins(c.cost)).font(.acCaption).foregroundStyle(Color.muted)
                            MoneyText(copper: c.profit, signed: true)
                        } else {
                            Text(L("manca il prezzo di un reagente", "a reagent has no price")).font(.acCaption).foregroundStyle(Color.muted)
                        }
                    }
                    Text(c.reagents.map { "\($0.quantity)× \($0.name)" }.joined(separator: ", ")).font(.acCaption).foregroundStyle(Color.muted)
                }
            }
        }
    }

    private func holdings(_ d: ItemDetail) -> some View {
        Panel(title: L("Nelle tue scorte", "In your holdings")) {
            ForEach(Array(d.holdings.enumerated()), id: \.offset) { _, h in
                HStack {
                    Text(h.character)
                    Text(Fmt.location(h.location)).foregroundStyle(Color.muted)
                    Spacer()
                    Text(Fmt.int(h.quantity)).monospacedDigit()
                }
                .font(.acCallout)
            }
        }
    }
}

/// One of an item's three options in its Disenchant panel.
private struct DisenchantOption: Identifiable {
    let key: String
    let label: String
    let value: Int64?
    /// What is said when the value is unknown.
    let none: String
    var id: String { key }
}

/// Sort keys for the market table's column headers (missing values last).
extension MarketRow {
    var soldSortKey: Double { soldPerDay ?? -1 }
    var changeSortKey: Double { change24h ?? 0 }
    var supplySortKey: Double { liquidity.daysOfSupply ?? .greatestFiniteMagnitude }
    /// The week's move of the sparkline, first to last point.
    var weekSortKey: Double {
        guard let first = sparkline.first, let last = sparkline.last, first > 0 else { return 0 }
        return Double(last) / Double(first) - 1
    }
}
