import Charts
import SwiftUI
import CapitalCore

struct DashboardView: View {
    @EnvironmentObject var model: AppModel
    @State private var gold: GoldTodayInfo?
    @State private var trend: MarketTrendInfo?
    @State private var cooldowns: [CooldownInfo] = []
    @State private var wealth: [MoneyPoint] = []
    @State private var stock: [StockAdviceInfo] = []
    @State private var events: [GameEventInfo] = []
    @State private var wealthDays: UInt32 = 30
    /// The events whose details are open.
    @State private var openEvents: Set<String> = []
    @AppStorage("setupDismissed") private var setupDismissed = false

    var body: some View {
        if let d = model.dashboard, d.quoteCount > 0 || !d.characters.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    if !setupDismissed, !model.demoMode, !setupDone(d) { setupPanel(d) }
                    kpis(d)
                    if wealth.count >= 2 { wealthPanel }
                    if events.contains(where: { $0.kind != "reset" }) { eventsPanel }
                    // By what can be acted on first; an empty panel is one line.
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: Theme.gap, alignment: .top)], alignment: .leading, spacing: Theme.gap) {
                        if !d.alerts.isEmpty { alerts(d) }
                        cooldownPanel
                        topCrafts(d)
                        topFlips(d)
                        trendPanel
                        stockPanel
                        characters(d)
                    }
                    dataHealth(d)
                }
                .padding(Theme.page)
            }
            .task(id: model.revision) {
                let market = model.market
                let dayStart = Int64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
                gold = await model.call { try $0.goldToday(dayStart: dayStart) }
                trend = await model.call { try $0.marketTrend(market: market) }
                cooldowns = await model.call { try $0.cooldowns(market: market) } ?? []
                stock = await model.call { try $0.stockAdvice(market: market) } ?? []
                events = await model.call { try $0.upcomingEvents(market: market) } ?? []
                await loadWealth()
            }
            .onChange(of: wealthDays) { Task { await loadWealth() } }
        } else {
            EmptyState(
                icon: "chart.xyaxis.line", art: .scale,
                title: L("Benvenuto in Azeroth Capital", "Welcome to Azeroth Capital"),
                message: L(
                    "Scarica i prezzi del tuo mercato con Aggiorna, poi installa l'addon e importa i tuoi personaggi da Impostazioni. Puoi anche esplorare la demo.",
                    "Download your market's prices with Refresh, then install the addon and import your characters from Settings. You can also explore the demo."
                ),
                action: (L("Aggiorna il mercato", "Refresh the market"), { Task { await model.refresh(force: true) } }),
                link: (L("Apri Impostazioni", "Open Settings"), { model.openSettings(SettingsTab.game) })
            )
        }
    }

    // ---------------------------------------------------------------- events

    /// What the calendar brings (raid openings, the weekly reset) and the
    /// items each event moves, with their prices now.
    private var eventsPanel: some View {
        Panel(title: L("Eventi", "Events")) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(events, id: \.id) { e in
                    VStack(alignment: .leading, spacing: 6) {
                        // One line per event; what it moves behind Details.
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: Self.eventIcon(e.kind)).foregroundStyle(Color.gold)
                            Text(e.title).font(.acCallout.weight(.semibold)).lineLimit(1).help(e.title)
                            if !e.announced {
                                Chip(text: L("non annunciato", "not announced"), color: .caution)
                                    .help(L("Non annunciato da Blizzard. La data viene da: ", "Not announced by Blizzard. The date comes from: ") + e.source + ".")
                            }
                            Spacer()
                            Text(Self.countdown(e.startsAt)).font(.acCallout.monospacedDigit()).foregroundStyle(Color.gold)
                            Text(Date(timeIntervalSince1970: TimeInterval(e.startsAt)).formatted(date: .abbreviated, time: .shortened))
                                .font(.acCaption).foregroundStyle(Color.muted)
                            Disclosure(L("Dettagli", "Details"), isOpen: eventOpen(e.id), link: true)
                        }
                        if openEvents.contains(e.id) { eventDetail(e) }
                    }
                }
            }
        }
    }

    private func eventOpen(_ id: String) -> Binding<Bool> {
        Binding(get: { openEvents.contains(id) }, set: { on in setEvent(id, open: on) })
    }

    private func setEvent(_ id: String, open: Bool) {
        if open {
            openEvents.insert(id)
        } else {
            openEvents.remove(id)
        }
    }

    /// What the event is, what it moved, and the items it moves now.
    private func eventDetail(_ e: GameEventInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(e.detail).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            if let end = e.endsAt {
                Text(L("Fino al ", "Until ") + Date(timeIntervalSince1970: TimeInterval(end)).formatted(date: .abbreviated, time: .omitted) + ".")
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
            // A date Blizzard did not announce is said to be one.
            if !e.announced {
                Text(L("Non annunciato da Blizzard. La data viene da: ", "Not announced by Blizzard. The date comes from: ") + e.source + ".")
                    .font(.acCaption2).foregroundStyle(Color.caution).fixedSize(horizontal: false, vertical: true)
            }
            if let m = Self.measured(e) {
                Text(m).font(.acCaption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            }
            // Day by day, by kind of item, and what the last one did.
            ForEach(e.study, id: \.self) { line in
                Text(line).font(.acCaption).fixedSize(horizontal: false, vertical: true)
            }
            let onSale = e.items.filter { $0.itemId != nil }
            let missing = e.items.filter { $0.itemId == nil }.map(\.name)
            if !onSale.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 4) {
                    ForEach(Array(onSale.enumerated()), id: \.offset) { _, i in eventItem(i) }
                }
            }
            // Items not on sale here: one line, not a wall of empty rows.
            if !missing.isEmpty {
                Text(L("Non in vendita su questa casa d'aste: ", "Not on sale on this auction house: ") + missing.joined(separator: ", ") + ".")
                    .font(.acCaption2).foregroundStyle(Color.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
    }

    private func eventItem(_ i: EventItemInfo) -> some View {
        Button { if let id = i.itemId { model.openItem(id, name: i.name) } } label: {
            HStack(spacing: 6) {
                Image(systemName: i.expect == "up" ? "arrow.up.right" : "arrow.down.right")
                    .foregroundStyle(i.expect == "up" ? Color.profit : Color.loss).font(.acCaption)
                VStack(alignment: .leading, spacing: 0) {
                    Text(i.name).lineLimit(1)
                    Text(i.why).font(.acCaption2).foregroundStyle(Color.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                if let v = i.marketValue { Text(coins: v).font(.acCaption) }
                if let c = i.changeRunUp {
                    Text(Fmt.percent(c)).font(.acCaption2.monospacedDigit()).foregroundStyle(Color.signed(c))
                        .help(L("dall'inizio della corsa (2 settimane prima dell'evento)", "since the run-up began (2 weeks before the event)")
                              + (i.changeSinceStart.map { " · " + L("dall'inizio: ", "since it started: ") + Fmt.percent($0) } ?? ""))
                } else if let c = i.change7d {
                    Text(Fmt.percent(c)).font(.acCaption2.monospacedDigit()).foregroundStyle(Color.signed(c)).help(L("ultimi 7 giorni", "last 7 days"))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(i.itemId == nil)
        .help(i.name + " — " + i.why)
    }

    /// What the market did, measured on this auction house: the median
    /// change since the run-up began of the items expected to rise and of
    /// those expected to fall.
    static func measured(_ e: GameEventInfo) -> String? {
        guard e.measuredUp != nil || e.measuredDown != nil else { return nil }
        let since = Date(timeIntervalSince1970: TimeInterval(e.runUpFrom)).formatted(date: .abbreviated, time: .omitted)
        var parts: [String] = []
        if let u = e.measuredUp { parts.append(Lf("attesi in salita {measured_up}", "expected to rise {measured_up}", ["measured_up": "\(Fmt.percent(u))"])) }
        if let d = e.measuredDown { parts.append(Lf("attesi in calo {measured_down}", "expected to fall {measured_down}", ["measured_down": "\(Fmt.percent(d))"])) }
        var text = Lf("Misurato su questa casa d'aste dal {since} (mediana): ", "Measured on this auction house since {since} (median): ", ["since": "\(since)"]) + parts.joined(separator: ", ")
        if let m = e.marketChange {
            text += Lf("; il mercato nel complesso {market_change}", "; the market as a whole {market_change}", ["market_change": "\(Fmt.percent(m))"])
        }
        return text + "."
    }

    /// `in 2 d 5 h`, `in 3 h`, `started 2 d ago`.
    /// The symbol of each kind of event.
    static func eventIcon(_ kind: String) -> String {
        switch kind {
        case "raid": return "flag.2.crossed.fill"
        case "holiday": return "gift.fill"
        case "faire": return "ticket.fill"
        case "patch": return "wrench.and.screwdriver.fill"
        case "other": return "calendar"
        default: return "arrow.clockwise"
        }
    }

    static func countdown(_ at: Int64) -> String {
        let left = at - Int64(Date().timeIntervalSince1970)
        if left <= -86_400 { return Lf("iniziato da {left} gg", "started {left} d ago", ["left": "\(-left / 86_400)"]) }
        if left <= 0 { return L("in corso", "under way") }
        let days = left / 86_400, hours = (left % 86_400) / 3_600, minutes = (left % 3_600) / 60
        if days > 0 { return Lf("tra {days} gg {hours} h", "in {days} d {hours} h", ["days": "\(days)", "hours": "\(hours)"]) }
        if hours > 0 { return Lf("tra {hours} h {minutes} min", "in {hours} h {minutes} min", ["hours": "\(hours)", "minutes": "\(minutes)"]) }
        return Lf("tra {minutes} min", "in {minutes} min", ["minutes": "\(minutes)"])
    }

    // ------------------------------------------------------------ first steps

    private func setupDone(_ d: Dashboard) -> Bool {
        d.quoteCount > 0 && model.wowFolder != nil && model.addonStatus == "current" && model.lastGameSync != nil
    }

    private func setupPanel(_ d: Dashboard) -> some View {
        Panel(title: L("Primi passi", "First steps"), trailing: AnyView(Button(L("Nascondi", "Hide")) { setupDismissed = true }.buttonStyle(GoldLink()))) {
            VStack(alignment: .leading, spacing: 10) {
                SetupStep(done: d.quoteCount > 0, title: L("Prezzi del mercato scaricati", "Market prices downloaded"),
                          detail: L("Premi Aggiorna (⌘R).", "Press Refresh (⌘R).")) {
                    Button(L("Aggiorna", "Refresh")) { Task { await model.refresh(force: true) } }
                }
                SetupStep(done: model.wowFolder != nil, title: L("Cartella del gioco scelta", "Game folder chosen"),
                          detail: L("La cartella _forever_ dentro World of Warcraft.", "The _forever_ folder inside World of Warcraft.")) {
                    Button(L("Scegli…", "Choose…")) { model.chooseGameFolder() }
                }
                SetupStep(done: model.addonStatus == "current", title: L("Addon installato", "Addon installed"),
                          detail: L("Poi in gioco attivalo in AddOns, nella schermata dei personaggi.", "Then enable it in game under AddOns, on the character screen.")) {
                    if model.wowFolder != nil {
                        Button(L("Installa", "Install")) { Task { await model.installAddon() } }
                    }
                }
                SetupStep(done: model.lastGameSync != nil, title: L("Primo salvataggio dal gioco", "First save from the game"),
                          detail: L("Entra con un personaggio, apri banca e posta, poi scrivi /reload: l'app importa tutto da sola.", "Log in with a character, open the bank and the mailbox, then type /reload: the app imports everything by itself.")) {
                    EmptyView()
                }
                SetupStep(done: model.hasCredentials, title: L("Account Battle.net (facoltativo)", "Battle.net account (optional)"),
                          detail: L("Tutti i personaggi dell'account, con livelli e ricette.", "Every character of the account, with levels and recipes.")) {
                    Button(L("Impostazioni", "Settings")) { model.openSettings(SettingsTab.battleNet) }
                }
            }
        }
    }

    private func loadWealth() async {
        let days = wealthDays
        wealth = await model.call { try $0.goldHistory(days: days) } ?? []
    }

    /// Gold of all characters over time, as the addon logged it.
    private var wealthPanel: some View {
        Panel(title: L("Oro nel tempo", "Gold over time"), trailing: AnyView(
            Picker("", selection: $wealthDays) {
                Text(L("7 gg", "7 d")).tag(UInt32(7))
                Text(L("30 gg", "30 d")).tag(UInt32(30))
                Text(L("90 gg", "90 d")).tag(UInt32(90))
            }
            .pickerStyle(.segmented)
            .fixedSize()
        )) {
            let first = wealth.first?.copper ?? 0
            let last = wealth.last?.copper ?? 0
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(coins: last).font(.acTitle2.weight(.semibold).monospacedDigit()).foregroundStyle(Color.gold)
                Text(signedCoins: last - first).font(.acCallout.monospacedDigit()).foregroundStyle(Color.signed(last - first))
                if first > 0 {
                    Text(Fmt.percent(Double(last - first) / Double(first) * 100)).font(.acCallout.monospacedDigit()).foregroundStyle(Color.muted)
                }
            }
            Chart(wealth, id: \.at) { p in
                AreaMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(p.at))), y: .value("g", Double(p.copper) / 10_000))
                    .foregroundStyle(LinearGradient(colors: [Color.gold.opacity(0.35), Color.gold.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(p.at))), y: .value("g", Double(p.copper) / 10_000))
                    .foregroundStyle(Color.gold)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis {
                AxisMarks(position: .trailing) { v in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    AxisValueLabel { Text("\(Int(v.as(Double.self) ?? 0))g").font(.acCaption2) }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .frame(height: 170)
            .accessibilityLabel(L("Grafico dell'oro nel tempo", "Chart of gold over time"))
        }
    }

    private func kpis(_ d: Dashboard) -> some View {
        TileGrid {
            MetricTile(title: L("Patrimonio", "Net worth"), copper: d.gold + d.goodsMarketValue,
                       detail: L("oro in tasca ", "gold on hand ") + Fmt.coins(d.gold) + " · " + L("se vendi tutto in 7 giorni ", "if you sell it all in 7 days ") + Fmt.coins(d.gold + d.goodsLiquidationValue), tint: .gold, icon: "banknote")
            MetricTile(title: L("Oro", "Gold"), copper: d.gold, detail: d.characters.count == 1 ? L("1 personaggio", "1 character") : Lf("{characters} personaggi", "{characters} characters", ["characters": "\(d.characters.count)"]), icon: "dollarsign.circle")
            MetricTile(title: L("Merci", "Goods"), copper: d.goodsMarketValue, detail: L("a valore di mercato", "at market value"), icon: "shippingbox")
            if let g = gold {
                MetricTile(title: L("Oro oggi", "Gold today"), copper: g.change, signed: true,
                           detail: L("vendite ", "sales ") + Fmt.coins(g.sales) + " · " + L("acquisti ", "buys ") + Fmt.coins(g.purchases),
                           tint: Color.signed(g.change), icon: "sun.max")
            }
            MetricTile(title: L("Flusso 7 giorni", "7-day flow"), copper: d.netFlow7d, signed: true,
                       detail: L("30 giorni ", "30 days ") + Fmt.signedCoins(d.netFlow30d), tint: Color.signed(d.netFlow7d), icon: "arrow.up.arrow.down")
            MetricTile(title: L("Mercato", "Market"), value: Fmt.int(d.quoteCount), detail: L("oggetti quotati · ", "items quoted · ") + Fmt.age(d.snapshotAt), icon: "building.columns")
        }
    }

    /// What to do with the materials the characters own.
    private var stockPanel: some View {
        Panel(title: L("Le tue scorte", "Your stock"),
              help: L("Importa i personaggi con l'addon: qui vedrai cosa conviene usare nelle creazioni, vendere o tenere tra borse, banche e posta.", "Import your characters with the addon: here you will see what to craft, sell or keep across bags, banks and mail."),
              trailing: AnyView(Button(L("Apri Professioni", "Open Professions")) { model.openProduction("stock") }.buttonStyle(GoldLink()))) {
            if stock.isEmpty {
                EmptyLine(text: L("Nessuna scorta letta dall'addon.", "No stock read by the addon."),
                          action: (title: L("Importa dal gioco", "Import from the game"), run: { Task { await model.importFromGame() } }))
            }
            // One row each: the advice in words and the sale's band are
            // the tooltip.
            let shown = Array(stock.prefix(4))
            let scale = StockAdviceView.scale(shown)
            ForEach(shown) { a in
                StockAdviceRow(advice: a, scale: scale)
            }
        }
    }

    private var trendPanel: some View {
        Panel(title: L("Tendenza del mercato (24 h)", "Market trend (24 h)"),
              help: L("Solo oggetti liquidi (almeno 3 vendite al giorno e 10 unità in vendita). Mediana dell'ultimo giorno contro quella del giorno prima; stabili entro ±3%; esclusi i salti oltre +200% o −90%, dovuti a inserzioni isolate.", "Only liquid items (at least 3 sales a day and 10 units listed). The last day's median against the day before; stable within ±3%; jumps beyond +200% or −90%, caused by isolated listings, are left out.")) {
            if let t = trend, t.rising + t.falling + t.stable > 0 {
                HStack(spacing: 18) {
                    Label("\(t.rising)", systemImage: "arrow.up.right").foregroundStyle(Color.profit)
                    Label("\(t.falling)", systemImage: "arrow.down.right").foregroundStyle(Color.loss)
                    Label("\(t.stable)", systemImage: "arrow.right").foregroundStyle(Color.muted)
                    Spacer()
                    if let idx = t.indexChange24h {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(Fmt.percent(idx)).font(.acTitle3.monospacedDigit().weight(.semibold)).foregroundStyle(Color.signed(idx))
                            Text(L("indice ponderato", "weighted index")).font(.acCaption2).foregroundStyle(Color.muted)
                        }
                    }
                }
                .font(.acCallout.monospacedDigit())
                HStack(alignment: .top, spacing: 16) {
                    movers(L("In salita", "Rising"), t.gainers)
                    movers(L("In discesa", "Falling"), t.losers)
                }
            } else {
                EmptyLine(text: L("Serve almeno un giorno di storico per la tendenza.", "The trend needs at least a day of history."))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func movers(_ title: String, _ list: [TrendMoverInfo]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
            if list.isEmpty { Text("—").font(.acCaption).foregroundStyle(Color.muted) }
            ForEach(list, id: \.itemId) { m in
                Button {
                    model.openItem(m.itemId, name: m.name)
                } label: {
                    HStack {
                        Text(m.name).lineLimit(1)
                        Spacer()
                        Text(Fmt.percent(m.change24h, digits: 0)).monospacedDigit().foregroundStyle(m.change24h >= 0 ? Color.profit : Color.loss)
                    }
                    .font(.acCaption)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var cooldownPanel: some View {
        Panel(title: L("Tempi di ricarica delle professioni", "Profession cooldowns"),
              help: cooldowns.isEmpty ? L("Nessuna ricetta con tempo di ricarica conosciuta. Apri le professioni in gioco con l'addon, o collega l'account Battle.net.", "No known recipe with a cooldown. Open your professions in game with the addon, or link your Battle.net account.") : nil) {
            if cooldowns.isEmpty {
                if model.hasCredentials {
                    EmptyLine(text: L("Nessuna ricetta con tempo di ricarica conosciuta.", "No known recipe with a cooldown."))
                } else {
                    EmptyLine(text: L("Nessuna ricetta con tempo di ricarica conosciuta.", "No known recipe with a cooldown."),
                              action: (title: L("Collega Battle.net", "Link Battle.net"), run: { model.openSettings(SettingsTab.battleNet) }))
                }
            }
            ForEach(Array(cooldowns.prefix(6).enumerated()), id: \.offset) { _, c in
                // Never seen in the profession window: Battle.net knows the
                // recipe, not when it was last used.
                let unknown = c.ready && c.readyAt == nil
                HStack {
                    Image(systemName: unknown ? "questionmark.circle" : (c.ready ? "checkmark.circle.fill" : "hourglass"))
                        .foregroundStyle(unknown ? Color.caution : (c.ready ? Color.profit : .muted))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.name).lineLimit(1)
                        Text(unknown ? c.character + " · " + L("apri la professione in gioco", "open the profession in game") : c.character)
                            .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        if unknown {
                            Text(L("da verificare", "to check")).foregroundStyle(Color.caution)
                        } else if c.ready {
                            Text(L("pronto", "ready")).foregroundStyle(Color.profit)
                        } else if let at = c.readyAt {
                            Text(Fmt.until(at)).monospacedDigit()
                        }
                        if let p = c.profit { Text(signedCoins: p).font(.acCaption).foregroundStyle(Color.signed(p)) }
                    }
                }
                .font(.acCallout)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func topCrafts(_ d: Dashboard) -> some View {
        Panel(title: L("Creazioni migliori", "Best crafts"),
              help: d.topCrafts.isEmpty ? L("Nessuna creazione redditizia con le ricette note. Importa i personaggi e apri le professioni in gioco.", "No profitable craft with known recipes. Import your characters and open your professions in game.") : nil,
              trailing: AnyView(Button(L("Apri Professioni", "Open Professions")) { model.openProduction("lab") }.buttonStyle(GoldLink()))) {
            if d.topCrafts.isEmpty {
                EmptyLine(text: L("Nessuna creazione redditizia con le ricette note.", "No profitable craft with known recipes."))
            }
            ForEach(d.topCrafts) { c in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name).lineLimit(1)
                        Text(Fmt.profession(c.profession)).font(.acCaption).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        MoneyText(copper: c.profit, signed: true)
                        Text(L("al giorno ", "per day ") + Fmt.coins(c.dailyPotential)).font(.acCaption).foregroundStyle(Color.muted)
                    }
                }
                Divider()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func topFlips(_ d: Dashboard) -> some View {
        Panel(title: L("Occasioni d'acquisto", "Buying opportunities"), trailing: AnyView(Button(L("Apri Occasioni", "Open Bargains")) { model.go(to: .trading) }.buttonStyle(GoldLink()))) {
            if d.topFlips.isEmpty {
                EmptyLine(text: L("Nessuna occasione sopra le soglie impostate.", "No opportunity above your thresholds."))
            }
            let scale = RangeScale(d.topFlips.map { $0.outcome })
            ForEach(d.topFlips) { f in
                flipRow(f, scale: scale)
                Divider()
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// A bargain on one row: `5× Item`, its profit's median and range bar;
    /// the discount, the prices and the band in full coins are the tooltip.
    private func flipRow(_ f: Flip, scale: RangeScale) -> some View {
        let deal = Lf("Sconto {ratio}: compra a {buy_unit}, rivendi a {sell_unit}.", "Discount {ratio}: buy at {buy_unit}, resell at {sell_unit}.", ["ratio": "\(Fmt.ratio(f.discount))", "buy_unit": "\(Fmt.coins(f.buyUnit))", "sell_unit": "\(Fmt.coins(f.sellUnit))"])
        let tip = ([f.name, deal] + Fmt.outcomeTip(f.outcome, fallback: f.totalProfit)).joined(separator: "\n")
        return Button { model.openItem(f.itemId, name: f.name) } label: {
            HStack(spacing: 8) {
                Text(verbatim: "\(Fmt.int(f.quantity))× \(f.name)").lineLimit(1)
                Spacer(minLength: 8)
                OutcomeText(outcome: f.outcome, fallback: f.totalProfit, loss: true, scale: scale, tip: tip)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    private func alerts(_ d: Dashboard) -> some View {
        Panel(title: L("Avvisi", "Alerts")) {
            ForEach(d.alerts) { a in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: a.kind == "undercut" ? "arrow.down.right.circle.fill" : (a.kind == "cooldown_ready" ? "hourglass.bottomhalf.filled" : (a.severity >= 3 ? "exclamationmark.triangle.fill" : (a.severity == 2 ? "bell.badge.fill" : "info.circle"))))
                        .foregroundStyle(a.severity >= 3 ? .orange : (a.severity == 2 ? Color.gold : .muted))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.acCallout.weight(.medium))
                        Text(a.detail).font(.acCaption).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    if let id = a.itemId {
                        Button(L("Apri", "Open")) {
                            model.openItem(id)
                        }
                        .buttonStyle(GoldLink())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func characters(_ d: Dashboard) -> some View {
        Panel(title: L("Personaggi", "Characters"),
              help: d.characters.isEmpty ? L("Nessun personaggio. Collega l'account Battle.net da Impostazioni, oppure installa l'addon, entra in gioco, fai /reload e importa.", "No characters. Link your Battle.net account in Settings, or install the addon, log in, /reload and import.") : nil) {
            if d.characters.isEmpty {
                EmptyLine(text: L("Nessun personaggio.", "No characters."),
                          action: (title: L("Impostazioni", "Settings"), run: { model.openSettings(SettingsTab.game) }))
            }
            ForEach(d.characters) { c in
                Button { model.openCrafting(characterId: c.id, faction: c.faction) } label: { characterRow(c) }
                    .buttonStyle(.plain)
                    .help(Lf("Apri Professioni per {name}", "Open Professions for {name}", ["name": "\(c.name)"]))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func characterRow(_ c: CharacterSummary) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(c.name).font(.acCallout.weight(.medium))
                    if c.linked { Chip(text: "Battle.net", color: .blue) }
                }
                Text(verbatim: "\(L("Livello", "Level")) \(c.level) · \(Fmt.house(c.faction)) · \(c.professions.joined(separator: ", "))")
                    .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if c.profileOnly {
                    Text(L("oro con l'addon", "gold via addon")).font(.acCaption).foregroundStyle(Color.muted)
                } else {
                    Text(coins: c.money).monospacedDigit()
                }
                Text(Fmt.age(c.updatedAt)).font(.acCaption2).foregroundStyle(Color.muted)
            }
            Image(systemName: "chevron.right").font(.acCaption).foregroundStyle(Color.faint)
        }
        .contentShape(Rectangle())
    }

    private func dataHealth(_ d: Dashboard) -> some View {
        HStack(spacing: 16) {
            Label(Fmt.int(d.recipeCount) + " " + L("ricette nel catalogo", "recipes in catalogue"), systemImage: "book")
            Label(Fmt.number(d.historyDays, digits: 0) + L(" giorni di storico", " days of history"), systemImage: "clock.arrow.circlepath")
            Label(Fmt.source(d.source), systemImage: "antenna.radiowaves.left.and.right")
        }
        .font(.acCaption)
        .foregroundStyle(Color.muted)
    }
}

/// One line of the First steps checklist: a tick when done, otherwise what
/// to do and its button.
struct SetupStep<Action: View>: View {
    let done: Bool
    let title: String
    let detail: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.profit : Color.muted)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(done ? .regular : .medium)
                if !done { Text(detail).font(.acCaption).foregroundStyle(Color.muted) }
            }
            Spacer()
            if !done { action }
        }
    }
}
