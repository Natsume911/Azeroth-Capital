import SwiftUI
import CapitalCore

/// The home page: what to do now to make gold, in the order of the game's
/// cycle (buy, craft, sell) and in plain words, as the addon's Next step
/// panel says it in game. Every block links to its detail page.
struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @State private var plan: Plan?
    @State private var stock: [StockAdviceInfo] = []
    @State private var deals: CapitalCore.TradingView?
    @State private var events: [GameEventInfo] = []
    @State private var gold: GoldTodayInfo?
    @State private var loaded = false
    /// Today's plan (`today_plan`): loaded beside the rest of the page.
    @State private var today: TodayPlanInfo?
    @State private var todayLoaded = false
    @State private var leftOutOpen = false

    var body: some View {
        ScrollView {
            // The answer first: today's plan as one number with its range,
            // then the cycle that makes gold; the goal and the next event
            // after it.
            VStack(alignment: .leading, spacing: Theme.gap) {
                if !ready { setup }
                planPanel
                cyclePanel
                HStack(alignment: .top, spacing: Theme.gap) {
                    dealsPanel
                    stockPanel
                }
                GoalPanel()
                if let e = events.first(where: { $0.kind == "raid" }) { eventPanel(e) }
            }
            .padding(Theme.page)
        }
        .task(id: "\(model.revision)|\(model.market.house)") { await load() }
        .task(id: "\(model.revision)|\(model.market.house)") { await loadToday() }
    }

    /// Today's plan, fetched with the rest of the page but on its own: it
    /// can take a second, so the block keeps its skeleton (or the plan shown
    /// before) until it is in, and the other panels do not wait for it.
    private func loadToday() async {
        let market = model.market
        let character = model.craftingCharacter
        today = await model.quietCall { try $0.todayPlan(market: market, characterId: character) }
        todayLoaded = true
    }

    private func load() async {
        let market = model.market
        let character = model.craftingCharacter
        let dayStart = Int64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        plan = await model.quietCall { try $0.productionPlan(market: market, characterId: character, budget: nil, includeBank: true) }
        stock = await model.quietCall { try $0.stockAdvice(market: market) } ?? []
        deals = await model.quietCall { try $0.trading(market: market, budget: nil) }
        events = await model.quietCall { try $0.upcomingEvents(market: market) } ?? []
        gold = await model.quietCall { try $0.goldToday(dayStart: dayStart) }
        loaded = true
    }

    // -------------------------------------------------------------- setup

    /// Ready when prices are in, the addon is installed and the game has
    /// been read once.
    private var ready: Bool {
        (model.dashboard?.quoteCount ?? 0) > 0 && model.addonStatus == "current" && model.lastGameSync != nil || model.demoMode
    }

    private var setup: some View {
        Panel(title: L("Per iniziare", "To start"), trailing: AnyView(
            Button(L("Impostazioni", "Settings")) { model.openSettings(SettingsTab.game) }.buttonStyle(GoldLink())
        )) {
            VStack(alignment: .leading, spacing: 10) {
                SetupStep(done: (model.dashboard?.quoteCount ?? 0) > 0, title: L("Prezzi del mercato scaricati", "Market prices downloaded"),
                          detail: L("Premi Aggiorna (⌘R).", "Press Refresh (⌘R).")) {
                    Button(L("Aggiorna", "Refresh")) { Task { await model.refresh(force: true) } }
                }
                SetupStep(done: model.addonStatus == "current", title: L("Addon installato", "Addon installed"),
                          detail: L("Scegli la cartella _forever_ del gioco e installa; poi attivalo in AddOns nella schermata dei personaggi.", "Choose the game's _forever_ folder and install; then enable it under AddOns on the character screen.")) {
                    if model.wowFolder == nil {
                        Button(L("Scegli…", "Choose…")) { model.chooseGameFolder() }
                    } else {
                        Button(L("Installa", "Install")) { Task { await model.installAddon() } }
                    }
                }
                SetupStep(done: model.lastGameSync != nil, title: L("Il gioco letto una volta", "The game read once"),
                          detail: L("Entra con un personaggio, apri banca, posta e professioni, poi scrivi /reload: l'app legge tutto da sola.", "Log in with a character, open the bank, mailbox and professions, then type /reload: the app reads everything by itself.")) {
                    EmptyView()
                }
            }
        }
    }

    // -------------------------------------------------------------- cycle

    /// The production plan's buy → craft → sell steps.
    private var cyclePanel: some View {
        Panel(title: L("Il tuo giro", "Your cycle"), help: GameHowTo.text, helpLabel: GameHowTo.title, trailing: AnyView(
            Button(L("Apri il piano", "Open the plan")) { model.openProduction("planner") }.buttonStyle(GoldLink())
        )) {
            if let p = plan, !p.crafts.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    step(1, L("Compra", "Buy"), buyText(p))
                    step(2, L("Crea", "Craft"), craftText(p))
                    step(3, L("Vendi", "Sell"), sellText(p))
                }
            } else if let p = plan {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Nessun craft conviene adesso.", "No craft pays right now.")).font(.callout.weight(.medium))
                    ForEach(p.notes.prefix(3), id: \.self) { Text("· " + $0).font(.caption).foregroundStyle(.secondary) }
                    Text(L("Guarda le occasioni e le tue scorte qui sotto: spesso rendono di più.", "Look at the bargains and your stock below: they often pay more."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if loaded {
                EmptyLine(text: L("Il piano ha bisogno dei prezzi del mercato e delle ricette dei tuoi personaggi.", "The plan needs market prices and your characters' recipes."))
            } else {
                ProgressView()
            }
        }
    }

    // ---------------------------------------------------------- today's plan

    /// The day as one number (`today_plan`): the head line with its band,
    /// where the number comes from, then the plan's lines by kind and what
    /// was left out. Until it is in, the skeleton.
    private var planPanel: some View {
        Panel(title: L("Il piano di oggi", "Today's plan"), help: todayHelp(today), helpLabel: L("Cosa c'è nel numero", "What is in the number"), trailing: AnyView(
            Button(L("Apri il piano", "Open the plan")) { model.openProduction("planner") }.buttonStyle(GoldLink())
        )) {
            if let t = today {
                todayPlan(t)
            } else if todayLoaded {
                EmptyLine(text: L("Il piano ha bisogno dei prezzi del mercato e delle ricette dei tuoi personaggi.", "The plan needs market prices and your characters' recipes."))
            } else {
                ProgressView()
            }
        }
    }

    private func todayPlan(_ t: TodayPlanInfo) -> some View {
        let empty = t.lines.isEmpty
        // For whom, and the gold an hour or the counts, on one small line.
        let who: String? = t.character.map { L("per \($0)", "for \($0)") }
        let howLong: String? = empty ? nil : pace(t)
        let meta = [who, howLong].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.headline).font(.title2.weight(.semibold)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !empty, !t.evidenceText.isEmpty {
                        Text(t.evidenceText).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !meta.isEmpty {
                        Text(meta).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                goldTodayFigure
            }
            if let c = t.concentration {
                Label(c, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = t.riskNote {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(L("Impostazioni › Strategia", "Settings › Strategy")) { model.openSettings(SettingsTab.strategy) }
                        .buttonStyle(GoldLink()).font(.caption).fixedSize()
                }
            }
            if empty {
                // The head line already says it: why, and what to do.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(L("Con l'oro e il tempo che hai non c'è niente da fare oggi: aggiorna i prezzi o importa il personaggio.",
                           "Nothing to do today with the gold and time you have: refresh the prices or import your character."))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Button(L("Aggiorna", "Refresh")) { Task { await model.refresh(force: true) } }
                }
            } else {
                planLines(t.lines)
            }
            if !t.leftOut.isEmpty { leftOut(t.leftOut) }
        }
    }

    /// The gold an hour once the player's minutes are measured, else the
    /// counts in words.
    private func pace(_ t: TodayPlanInfo) -> String {
        if t.minutesMeasured, let perHour = t.perHour {
            let g = Fmt.int(Fmt.wholeGold(perHour))
            return L("circa \(g) g l'ora", "about \(g)g an hour")
        }
        return t.countsText
    }

    /// The kinds of line, in the order of the day.
    private static let kindOrder = ["craft", "flip", "carry", "sell"]

    static func kindName(_ kind: String) -> String {
        switch kind {
        case "craft": return L("Craft", "Craft")
        case "flip": return L("Compra e rivendi", "Buy and resell")
        case "carry": return L("Tra case", "Between houses")
        case "sell": return L("Vendi dalle scorte", "Sell from stock")
        default: return kind
        }
    }

    /// The plan's lines grouped by kind: crafts, bargains, trades between
    /// houses, sales from stock. A row opens its item.
    private func planLines(_ lines: [PlanLineInfo]) -> some View {
        let known = Self.kindOrder.filter { k in lines.contains(where: { $0.kind == k }) }
        let others = Set(lines.map(\.kind)).subtracting(Self.kindOrder).sorted()
        let kinds: [String] = known + others
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(kinds, id: \.self) { kind in
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.kindName(kind))
                        .font(.system(size: 10.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary)
                    ForEach(Array(lines.filter { $0.kind == kind }.enumerated()), id: \.offset) { _, l in
                        planLine(l)
                    }
                }
            }
        }
    }

    /// `12× Item · +4g (1 to 6)`, and why it has that quantity under it.
    private func planLine(_ l: PlanLineInfo) -> some View {
        // A bargain bought whole already says in its reason how often it
        // loses.
        let loss = !(l.kind == "flip" && l.stop == "whole")
        return Button { model.openItem(l.itemId) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(Fmt.int(l.quantity))× \(l.name)").font(.callout.weight(.medium)).lineLimit(1).help(l.name)
                    if !l.why.isEmpty {
                        Text(l.why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                OutcomeText(outcome: l.outcome, fallback: l.outcome.mean, loss: loss, stacked: true).font(.callout)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(l.itemId == 0)
    }

    /// What the plan left out and why, closed until asked for.
    private func leftOut(_ items: [LeftOutInfo]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Disclosure(L("Lasciati fuori (\(items.count))", "Left out (\(items.count))"), isOpen: $leftOutOpen)
                .font(.callout)
            if leftOutOpen {
                ForEach(Array(items.enumerated()), id: \.offset) { _, l in
                    Text(verbatim: "\(l.name) — \(l.why)").font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Behind the panel's "?": what is in the number, what its band means,
    /// what more gold or time would bring, the gold used.
    private func todayHelp(_ info: TodayPlanInfo?) -> String {
        var parts: [String] = [
            L("Netto: dopo il taglio della casa e i depositi delle aste che scadono. Craft, occasioni, scambi tra case e vendite dalle scorte insieme; una vendita dalle scorte conta quello che aggiunge al prezzo del mercante.",
              "Net: after the house's cut and the deposits of listings that expire. Crafts, bargains, trades between houses and sales from stock together; a sale from stock counts what it adds over a merchant's price."),
        ]
        guard let t = info else { return parts[0] }
        if Fmt.hasBand(t.outcome) {
            parts.append(L("La fascia contiene otto casi su dieci, misurata sui prezzi di questa casa.",
                           "The range holds eight cases in ten, measured on this house's prices."))
        }
        if let g = t.goldWorth {
            parts.append(L("100 g in più oggi renderebbero circa \(Fmt.rangeCoins(g)).", "100g more would bring about \(Fmt.rangeCoins(g)) today."))
        }
        if let h = t.hourWorth {
            parts.append(L("Un'ora in più renderebbe circa \(Fmt.rangeCoins(h)).", "An hour more would bring about \(Fmt.rangeCoins(h))."))
        }
        parts.append(L("Oro usato \(Fmt.coins(t.gold)) di \(Fmt.coins(t.cash)).", "Gold used \(Fmt.coins(t.gold)) of \(Fmt.coins(t.cash))."))
        if t.keptPrevious {
            parts.append(L("Il piano è quello di prima: il nuovo non valeva il cambio.",
                           "The plan is the one from before: the new one was not worth the change."))
        }
        return parts.joined(separator: "\n\n")
    }

    /// The account's gold since midnight, beside today's plan.
    @ViewBuilder
    private var goldTodayFigure: some View {
        if let g = gold, g.characters > 0 {
            figure(L("Oro oggi", "Gold today"), Text(signedCoins: g.change), Color.signed(g.change))
        }
    }

    private func figure(_ title: String, _ value: Text, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            value.font(.title3.monospacedDigit().weight(.semibold)).foregroundStyle(tint)
        }
    }

    /// A step: its title and the one line of data; how to do it in game is
    /// behind "Come farlo in gioco".
    private func step(_ n: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline.monospacedDigit()).foregroundStyle(Color.gold)
                .frame(width: 26, height: 26).background(Color.gold.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func buyText(_ p: Plan) -> String {
        let auction = p.shopping.filter { !$0.fromVendor }
        let vendor = p.shopping.filter { $0.fromVendor }
        if auction.isEmpty && vendor.isEmpty {
            return L("Niente da comprare: i materiali li hai già.", "Nothing to buy: you already have the materials.")
        }
        let names = auction.prefix(3).map { "\($0.quantity)× \($0.name)" }.joined(separator: ", ")
        var s = L("\(auction.count) materiali all'asta", "\(auction.count) materials at the auction house")
        if !names.isEmpty { s += " (" + names + (auction.count > 3 ? L(" e altri", " and more") : "") + ")" }
        if !vendor.isEmpty { s += L(", \(vendor.count) dal mercante", ", \(vendor.count) from a merchant") }
        return s + "."
    }

    private func craftText(_ p: Plan) -> String {
        let top = p.crafts.sorted { $0.expectedProfit > $1.expectedProfit }.prefix(3)
        let names = top.map { c in "\(c.crafts)× \(c.name) · \(Fmt.outcome(c.outcome, fallback: c.expectedProfit))" }.joined(separator: ", ")
        let more = p.crafts.count > 3 ? L(" e altri \(p.crafts.count - 3)", " and \(p.crafts.count - 3) more") : ""
        return names + more + "."
    }

    private func sellText(_ p: Plan) -> String {
        let units = p.crafts.reduce(0.0) { $0 + $1.units }
        return L("Metti all'asta i \(Fmt.number(units, digits: 0)) prodotti, mai sotto il minimo che il pannello mostra: copre costo, commissione e deposito.",
                 "Post the \(Fmt.number(units, digits: 0)) products, never below the floor the panel shows: it covers cost, cut and deposit.")
    }

    // ------------------------------------------------------------ bargains

    private var dealsPanel: some View {
        let vendor = (deals?.vendorFlips ?? []).prefix(2)
        let flips = (deals?.flips ?? []).prefix(3 - vendor.count)
        let empty = vendor.isEmpty && flips.isEmpty
        return Panel(title: L("Occasioni di oggi", "Today's bargains"), trailing: empty ? nil : AnyView(
            Button(L("Tutte", "All")) { model.go(to: .trading) }.buttonStyle(GoldLink())
        )) {
            if empty {
                if loaded {
                    EmptyLine(text: L("Nessuna occasione sicura adesso.", "No safe bargain right now."),
                              action: (title: L("Apri Occasioni", "Open Bargains"), run: { model.go(to: .trading) }))
                } else {
                    Text(verbatim: "…").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(vendor), id: \.itemId) { v in
                        line(v.itemId, v.name, L("Compra \(v.quantity) a ≤ \(Fmt.coins(v.maxUnit)) e vendili al mercante.", "Buy \(v.quantity) at ≤ \(Fmt.coins(v.maxUnit)) and sell them to a vendor."), v.profit)
                    }
                    ForEach(Array(flips), id: \.itemId) { f in
                        line(f.itemId, f.name, L("Compra \(f.quantity) a \(Fmt.coins(f.buyUnit)), rivendi a \(Fmt.coins(f.sellUnit)).", "Buy \(f.quantity) at \(Fmt.coins(f.buyUnit)), resell at \(Fmt.coins(f.sellUnit))."), f.totalProfit, outcome: f.outcome)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// A bargain: its profit with its band and how often it loses (a sale
    /// to a vendor has no band: its profit as before).
    private func line(_ id: UInt32, _ name: String, _ text: String, _ profit: Int64, outcome: OutcomeInfo? = nil) -> some View {
        Button { model.openItem(id) } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.callout.weight(.medium)).lineLimit(1)
                    Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(text)
                }
                Spacer(minLength: 8)
                OutcomeText(outcome: outcome, fallback: profit, loss: true, stacked: true).font(.callout)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // ---------------------------------------------------------------- stock

    private var stockPanel: some View {
        let useful = stock.filter { $0.action != "keep" }.prefix(3)
        return Panel(title: L("Le tue scorte", "Your stock"), trailing: useful.isEmpty ? nil : AnyView(
            Button(L("Tutte", "All")) { model.openProduction("stock") }.buttonStyle(GoldLink())
        )) {
            if useful.isEmpty {
                if loaded {
                    EmptyLine(text: L("Niente da fare con quello che hai in borsa, banca e posta.", "Nothing to do with what is in your bags, bank and mail."),
                              action: (title: L("Apri Produzione", "Open Production"), run: { model.openProduction("stock") }))
                } else {
                    Text(verbatim: "…").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(useful), id: \.itemId) { a in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Chip(text: Fmt.stockAction(a.action), color: Fmt.stockColor(a.action))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: "\(a.quantity)× \(a.name)").font(.callout.weight(.medium)).lineLimit(1)
                                Text(StockAdviceView.short(a, underName: true)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    .help(StockAdviceView.detail(a))
                                if let wait = StockAdviceView.waitSentence(a) {
                                    Text(wait).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(wait)
                                }
                            }
                            if let tag = StockAdviceView.lengthTag(a) {
                                Spacer(minLength: 8)
                                Chip(text: tag, color: Color.speed(a.speed ?? ""))
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // ---------------------------------------------------------------- event

    private func eventPanel(_ e: GameEventInfo) -> some View {
        Panel(title: L("Prossimo evento", "Next event"), trailing: AnyView(
            Button(L("Dettagli", "Details")) { model.go(to: .dashboard) }.buttonStyle(GoldLink())
        )) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "flag.2.crossed.fill").foregroundStyle(Color.gold)
                    Text(e.title).font(.callout.weight(.semibold))
                    Spacer()
                    Text(DashboardView.countdown(e.startsAt)).font(.callout.monospacedDigit()).foregroundStyle(Color.gold)
                }
                let up = e.items.filter { $0.expect == "up" && $0.itemId != nil }.prefix(4).map(\.name)
                if !up.isEmpty {
                    Text(L("Domanda in salita per: ", "Demand rising for: ") + up.joined(separator: ", ") + ".")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let m = DashboardView.measured(e) { Text(m).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

/// How each step of the cycle is done in game: the same explanation on
/// Today and on Production ("Come farlo in gioco").
enum GameHowTo {
    static var title: String { L("Come farlo in gioco", "How to do it in game") }

    static var text: String {
        [
            L("Il giro che fa oro: compra i materiali, crea, vendi. In gioco lo stesso elenco è nel riquadro Prossimo passo, e un tasto fa ogni passo.",
              "The cycle that makes gold: buy the materials, craft, sell. In game the same list is in the Next step panel, and one key does each step."),
            L("Compra: il tasto Prossimo passo all'asta; con Auctionator, scheda Shopping, lista \"Azeroth Capital · Spesa\" (quantità e prezzo massimo già impostati); senza, il nostro pannello all'asta, scheda Compra. I reagenti da mercante li compri col pannello accanto al mercante.",
              "Buy: the Next step key at the auction house; with Auctionator, Shopping tab, list \"Azeroth Capital · Shopping\" (quantity and price ceiling set); without it, our auction panel, Buy tab. Vendor reagents come from the panel beside the merchant."),
            L("Crea: gli acquisti arrivano per posta: raccoglili (pulsante Raccogli tutto accanto alla posta). Poi apri la professione: accanto compare \"da creare\" con questi craft, un clic per lotto.",
              "Craft: purchases arrive by mail: collect them (Collect all, beside the mailbox). Then open the profession: \"to craft\" appears beside it with these crafts, one click per batch."),
            L("Vendi: metti all'asta i prodotti al prezzo dell'app: con Auctionator, scheda Vendi; senza, il nostro pannello, scheda Vendi. Il tooltip dell'oggetto mostra il prezzo consigliato e il minimo sotto cui non scendere.",
              "Sell: list the products at the app's price: with Auctionator, Selling tab; without it, our panel, Sell tab. The item's tooltip shows the suggested price and the floor not to go below."),
        ].joined(separator: "\n\n")
    }
}

/// A gold goal by a date, against the pace the account's gold has had over
/// the last week (measured, not a promise).
struct GoalPanel: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("goldGoal") private var goalCopper: Int = 0
    @AppStorage("goldGoalDeadline") private var goalDeadline: Int = 0
    @State private var editing = false
    @State private var amount: Int64?
    @State private var date = Date().addingTimeInterval(14 * 86_400)
    @State private var info: GoldGoalInfo?

    private var hasGoal: Bool { goalCopper > 0 && goalDeadline > 0 }

    var body: some View {
        Panel(title: L("Il tuo obiettivo", "Your goal"),
              help: L("L'app confronta l'oro di tutti i tuoi personaggi con il ritmo che hai tenuto davvero nell'ultima settimana, e ti dice quanto serve al giorno.",
                      "The app sets the gold of all your characters against the pace you actually kept over the last week, and tells you what it takes a day."),
              trailing: hasGoal && !editing ? AnyView(Button(L("Cambia", "Change")) { editing = true }.buttonStyle(GoldLink())) : nil) {
            if editing {
                HStack {
                    Text(L("Voglio arrivare a", "I want to reach"))
                    MoneyField(title: "1000g", copper: $amount)
                    Text(L("entro il", "by"))
                    DatePicker("", selection: $date, in: Date()..., displayedComponents: .date).labelsHidden().fixedSize()
                    Button(L("Imposta", "Set")) {
                        guard let a = amount, a > 0 else { return }
                        goalCopper = Int(a)
                        goalDeadline = Int(Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: date)?.timeIntervalSince1970 ?? date.timeIntervalSince1970)
                        editing = false
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled((amount ?? 0) <= 0)
                    Button(L("Annulla", "Cancel")) { editing = false }
                    Spacer(minLength: 0)
                    if hasGoal {
                        Button(L("Togli l'obiettivo", "Remove the goal")) {
                            goalCopper = 0
                            goalDeadline = 0
                            editing = false
                        }
                        .buttonStyle(DangerTextButtonStyle())
                    }
                }
            } else if !hasGoal {
                // No goal: one line, and the link that opens the form.
                HStack(spacing: 8) {
                    Text(L("Nessun obiettivo", "No goal")).font(.callout).foregroundStyle(.secondary)
                    Button(L("Imposta", "Set")) { editing = true }.buttonStyle(GoldLink()).font(.callout)
                    Spacer(minLength: 0)
                }
            } else if let d = info {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(coins: d.current).font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(Color.gold)
                        Text(L("di \(Fmt.coins(d.goal)) entro \(Fmt.theDay(d.deadline))", "of \(Fmt.coins(d.goal)) by \(Fmt.day(d.deadline))")).foregroundStyle(.secondary)
                    }
                    ProgressView(value: d.goal > 0 ? min(1, Double(d.current) / Double(d.goal)) : 0).tint(d.remaining == 0 ? Color.profit : Color.gold)
                    Text(summary(d)).font(.caption).help(paceRange(d) ?? "")
                    if d.remaining > 0, d.oneOffSpending > 0 {
                        Text(L("Spese straordinarie escluse: \(Fmt.coins(d.oneOffSpending))", "One-off spending left out: \(Fmt.coins(d.oneOffSpending))"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: "\(model.revision)|\(goalCopper)|\(goalDeadline)") {
            guard hasGoal else { info = nil; return }
            let goal = Int64(goalCopper), deadline = Int64(goalDeadline)
            info = await model.quietCall { try $0.goldGoal(goal: goal, deadline: deadline) }
        }
    }

    private func summary(_ d: GoldGoalInfo) -> String {
        if d.remaining == 0 { return L("Obiettivo raggiunto.", "Goal reached.") }
        var s = L("Mancano \(Fmt.coins(d.remaining)) in \(Int(d.daysLeft.rounded(.up))) giorni", "\(Fmt.coins(d.remaining)) to go in \(Int(d.daysLeft.rounded(.up))) days")
        s += d.neededPerDay.map { L(": \(Fmt.coins($0)) al giorno.", ": \(Fmt.coins($0)) a day.") } ?? "."
        let days = Int(d.paceDays.rounded())
        if let pace = d.pacePerDay {
            if pace <= 0 {
                s += " " + L("Negli ultimi \(days) giorni il tuo oro non è cresciuto.", "Your gold has not grown over the last \(days) days.")
            } else if let early = d.etaEarly, let late = d.etaLate, Fmt.day(early) != Fmt.day(late) {
                // The range the pace has had over the days measured; one-off
                // spending (a mount, a recipe) left out of it.
                s += " " + L("Al tuo ritmo ci arrivi tra \(Fmt.theDay(early)) e \(Fmt.theDay(late)), se non fai spese straordinarie.",
                             "At your pace you get there between \(Fmt.day(early)) and \(Fmt.day(late)), if you make no one-off spending.")
            } else if let eta = d.eta {
                let inTime = eta <= d.deadline
                s += " " + L("Al ritmo degli ultimi \(days) giorni (\(Fmt.coins(pace)) al giorno) ci arrivi \(Fmt.theDay(eta)): \(inTime ? "in tempo" : "dopo la scadenza").",
                             "At the last \(days) days' pace (\(Fmt.coins(pace)) a day) you get there on \(Fmt.day(eta)): \(inTime ? "in time" : "after the deadline").")
            }
        } else {
            s += " " + L("Il ritmo si misura dopo almeno un giorno di dati dell'addon.", "The pace is measured after at least a day of the addon's data.")
        }
        return s
    }

    /// The pace's range over the days measured, as the summary's tooltip.
    private func paceRange(_ d: GoldGoalInfo) -> String? {
        guard let low = d.paceLow, let high = d.paceHigh else { return nil }
        let days = Int(d.paceDays.rounded())
        return L("Ritmo degli ultimi \(days) giorni: tra \(Fmt.coins(low)) e \(Fmt.coins(high)) al giorno.",
                 "Pace of the last \(days) days: between \(Fmt.coins(low)) and \(Fmt.coins(high)) a day.")
    }
}
