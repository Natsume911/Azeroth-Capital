import SwiftUI
import CapitalCore

/// The home page: the next move first (one action, why, the gold, where in
/// the game, with the time the player has today beside it), then today's
/// plan as one number, the stock for the reset apart, and the cycle (buy,
/// craft, sell) built from the same lines, in plain words. Every line says
/// what it is for. Every block links to its detail page.
struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @State private var stock: [StockAdviceInfo] = []
    @State private var deals: CapitalCore.TradingView?
    @State private var events: [GameEventInfo] = []
    @State private var gold: GoldTodayInfo?
    @State private var loaded = false
    /// Today's plan (`today_plan`): loaded beside the rest of the page.
    @State private var today: TodayPlanInfo?
    @State private var todayLoaded = false
    @State private var leftOutOpen = false
    /// The plan's groups opened past their first rows.
    @State private var openKinds: Set<String> = []
    /// The stock for the next weekly reset (`reset_stock`), loaded on its
    /// own beside today's plan.
    @State private var reset: ResetStockInfo?
    @State private var resetLoaded = false

    var body: some View {
        ScrollView {
            // The answer first: today's plan as one number with its range,
            // the stock for the reset under it, then the cycle that makes
            // gold; the goal and the next event after it.
            VStack(alignment: .leading, spacing: Theme.gap) {
                if !ready { setup }
                nextMovePanel
                planPanel
                if let r = reset, !r.lines.isEmpty { resetPanel(r) }
                // What the character's own raid nights cost (RaidNightView.swift).
                RaidNightPanel()
                cyclePanel
                HStack(alignment: .top, spacing: Theme.gap) {
                    dealsPanel
                    stockPanel
                }
                GoalPanel()
                // With the stock for the reset on the page the raid's card
                // stays off: its information is on the Overview. Until the
                // stock is in, neither shows.
                if resetLoaded, !showsReset, let e = events.first(where: { $0.kind == "raid" }) { eventPanel(e) }
            }
            .padding(Theme.page)
        }
        .task(id: "\(model.revision)|\(model.market.house)") { await load() }
        .task(id: "\(model.revision)|\(model.market.house)") { await loadToday() }
        .task(id: "\(model.revision)|\(model.market.house)") { await loadReset() }
    }

    /// The stock for the reset, on its own: the panel shows once it is in.
    private func loadReset() async {
        let market = model.market
        reset = await model.quietCall { try $0.resetStock(market: market) }
        resetLoaded = true
    }

    /// Whether the stock for the reset has lines, so its panel shows.
    private var showsReset: Bool {
        !(reset?.lines.isEmpty ?? true)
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
        let dayStart = Int64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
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

    // ----------------------------------------------------------- next move

    /// A setup step as the next move: what, why, where, and its button.
    private struct SetupMove {
        let what: String
        let why: String
        let place: String
        let buttonTitle: String?
        let run: (() -> Void)?
    }

    /// The setup step still to do, as the next move; nil once the prices,
    /// the addon and the game are in.
    private var setupMove: SetupMove? {
        if (model.dashboard?.quoteCount ?? 0) == 0 {
            return SetupMove(what: L("Scarica i prezzi del mercato", "Download the market prices"),
                             why: L("Senza prezzi il piano non sa cosa rende.", "Without prices the plan cannot tell what pays."),
                             place: L("qui nell'app: Aggiorna (⌘R)", "here in the app: Refresh (⌘R)"),
                             buttonTitle: L("Aggiorna", "Refresh"),
                             run: { Task { await model.refresh(force: true) } })
        }
        if model.addonStatus != "current" {
            let noFolder = model.wowFolder == nil
            let run: () -> Void
            if noFolder {
                run = { model.chooseGameFolder() }
            } else {
                run = { Task { await model.installAddon() } }
            }
            return SetupMove(what: L("Installa l'addon", "Install the addon"),
                             why: L("L'addon legge oro, borse, banca e ricette dei tuoi personaggi.", "The addon reads your characters' gold, bags, bank and recipes."),
                             place: L("qui nell'app; poi in gioco attivalo in AddOns nella schermata dei personaggi", "here in the app; then enable it under AddOns on the character screen"),
                             buttonTitle: noFolder ? L("Scegli la cartella…", "Choose the folder…") : L("Installa", "Install"),
                             run: run)
        }
        if model.lastGameSync == nil {
            return SetupMove(what: L("Entra in gioco e scrivi /reload", "Log in and type /reload"),
                             why: L("Così l'app legge il tuo personaggio: oro, borse, banca, posta e professioni.", "So the app reads your character: gold, bags, bank, mail and professions."),
                             place: L("in gioco: apri banca, posta e professioni, poi /reload", "in game: open the bank, mailbox and professions, then /reload"),
                             buttonTitle: nil, run: nil)
        }
        return nil
    }

    /// What a line of the plan adds to the day: its median, else its mean.
    private static func lineValue(_ l: PlanLineInfo) -> Int64 {
        Fmt.median(l.outcome, fallback: l.outcome.mean)
    }

    /// What a line asks to do, in one imperative sentence (the engine's
    /// words, `nextText`, for the line it ranks first).
    static func moveWhat(_ l: PlanLineInfo) -> String {
        let n = "\(Fmt.int(l.quantity))× \(l.name)"
        switch l.kind {
        case "craft":
            return l.gold > 0 ? L("Compra i materiali e crea \(n)", "Buy the materials and craft \(n)") : L("Crea \(n)", "Craft \(n)")
        case "cooldown":
            return l.gold > 0 ? L("Compra i materiali e crea \(n) (cooldown pronto)", "Buy the materials and craft \(n) (cooldown ready)") : L("Crea \(n) (cooldown pronto)", "Craft \(n) (cooldown ready)")
        case "flip": return L("Compra \(n) e rimettili all'asta", "Buy \(n) and post them again")
        case "resale": return L("Compra \(n) dal mercante e rivendili all'asta", "Buy \(n) from the merchant and sell them at auction")
        case "disenchant": return L("Compra \(n) all'asta e disincantali", "Buy \(n) at auction and disenchant them")
        case "carry": return L("Compra \(n) e rivendili nell'altra casa d'aste", "Buy \(n) and sell them at the other auction house")
        default: return L("Vendi \(n)", "Sell \(n)")
        }
    }

    /// Where in the game a line is done: the game's own windows, as the
    /// addon marks them.
    static func moveWhere(_ l: PlanLineInfo) -> String {
        let strip = L("casa d'aste, riga «Da comprare» sopra la ricerca (quantità già scritta)", "auction house, «To buy» row over the search (quantity written)")
        switch l.kind {
        case "craft", "cooldown":
            return l.gold > 0
                ? strip + "; " + L("poi la finestra della professione, quantità già scritta", "then the profession window, quantity written")
                : L("finestra della professione: la ricetta è segnata in oro, la quantità già scritta", "the profession window: the recipe is marked in gold, the quantity written")
        case "flip": return strip + "; " + L("poi rimettili all'asta col prezzo già scritto", "then post them again, price written")
        case "resale": return L("il mercante (pagina Occasioni › Dal mercante all'asta); poi la casa d'aste, prezzo già scritto", "the merchant (Bargains page › Merchant to auction); then the auction house, price written")
        case "disenchant": return strip + "; " + L("poi Disincanta dalle borse e metti all'asta polveri, essenze e frammenti", "then Disenchant from the bags and post the dust, essences and shards")
        case "carry": return strip + "; " + L("poi l'altra casa d'aste (pagina Tra mercati)", "then the other auction house (Cross-market page)")
        default: return L("casa d'aste: angolo d'oro nelle borse, clic destro, prezzo già scritto", "auction house: gold corner in the bags, right-click, price written")
        }
    }

    /// A plan line's own page: a craft its recipe in Production › Plan,
    /// anything else its item.
    private func open(_ l: PlanLineInfo) {
        if l.kind == "craft" || l.kind == "cooldown", l.spellId > 0 {
            model.openRecipe(l.spellId)
        } else if l.itemId > 0 {
            model.openItem(l.itemId, name: l.name)
        }
    }

    /// The next move, at the top of the page: one action (the setup step
    /// still to do, else the engine's next step: of the lines with no sign
    /// of doubt, the most gold for each minute), why, its gold, wait and
    /// risk, where in the game; the time the player has today beside it.
    @ViewBuilder
    private var nextMovePanel: some View {
        let setup = ready ? nil : setupMove
        // The engine's next step (the one the game's guide shows first).
        // When every line carries a sign of doubt there is none: the card
        // says so, and the plan below stays as it is.
        let lines = today?.lines ?? []
        let ranked = today?.next.map { Int($0) }.flatMap { $0 < lines.count ? $0 : nil }
        let top = ranked.map { lines[$0] }
        let what = today?.nextText ?? top.map(Self.moveWhat) ?? ""
        let none = setup == nil && top == nil && !lines.isEmpty
        if setup != nil || top != nil || none {
            Panel(title: L("Prossima mossa", "Next move"), help: GameHowTo.text, helpLabel: GameHowTo.title) {
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 5) {
                        if let m = setup {
                            Text(m.what).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                            Text(m.why).font(.callout).fixedSize(horizontal: false, vertical: true)
                            (Text(L("Dove: ", "Where: ")).fontWeight(.semibold) + Text(m.place)).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let title = m.buttonTitle, let run = m.run {
                                Button(title) { run() }.buttonStyle(.borderedProminent)
                            }
                        } else if none {
                            Text(L("Oggi nessuna mossa senza dubbi", "No move without doubts today")).font(.title3.weight(.semibold))
                            Text(L("Ogni riga del piano ha un segnale da controllare (scritto sulla riga): guardale qui sotto prima di comprare.", "Every line of the plan has a sign to check (written on the line): look at them below before you buy."))
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                        } else if let l = top, let t = today {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Button { open(l) } label: {
                                    Text(what).font(.title3.weight(.semibold)).multilineTextAlignment(.leading)
                                }
                                .buttonStyle(.plain)
                                .fixedSize(horizontal: false, vertical: true)
                                RowTags(tags: [Self.purposeOf(l.kind)])
                            }
                            let first = t.lines.count > 1
                                ? L("Fra le righe senza dubbi, è quella che rende di più per minuto di gioco.", "Of the lines with no doubts, it brings the most gold for each minute of play.")
                                : L("È l'unica riga del piano di oggi.", "It is the only line of today's plan.")
                            Text(first).font(.callout).fixedSize(horizontal: false, vertical: true)
                            if let facts = t.nextFacts {
                                Text(facts).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            if let last = l.lastTime {
                                Text(last).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            let value = Self.lineValue(l)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(l.kind == "sell" ? L("In più rispetto al mercante:", "Over a merchant's price:") : L("Guadagno previsto:", "Expected gain:"))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(Fmt.aboutAmount(value)).font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Color.signed(value))
                            }
                            (Text(L("Dove: ", "Where: ")).fontWeight(.semibold) + Text(Self.moveWhere(l))).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            // A move the player does not want: skipped for
                            // today, or its item never offered again.
                            HStack(spacing: 8) {
                                Button(L("Salta per oggi", "Skip for today")) {
                                    Task { if await model.call({ try $0.skipMove(key: l.key) }) != nil { await loadToday() } }
                                }
                                if l.itemId > 0 {
                                    Button(L("Mai questo oggetto", "Never this item")) {
                                        Task { if await model.call({ try $0.setItemExcluded(itemId: l.itemId, excluded: true) }) != nil { await loadToday() } }
                                    }
                                }
                            }
                            .controlSize(.small)
                            .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if setup == nil { timeChoice }
                }
                if let excluded = today?.excluded, !excluded.isEmpty {
                    HStack(spacing: 6) {
                        Text(L("Mai proposti:", "Never offered:")).foregroundStyle(.secondary)
                        ForEach(excluded, id: \.itemId) { x in
                            Text(x.name)
                            Button(L("consenti di nuovo", "allow again")) {
                                Task { if await model.call({ try $0.setItemExcluded(itemId: x.itemId, excluded: false) }) != nil { await loadToday() } }
                            }
                            .buttonStyle(.link)
                        }
                    }
                    .font(.caption)
                    .padding(.top, 6)
                }
            }
        }
    }

    /// The time choice: how much of the player's usual session today's
    /// plan may take (the same setting as Settings › Strategy).
    @ViewBuilder
    private var timeChoice: some View {
        if let s = model.settings {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Quanto tempo hai oggi?", "How much time do you have today?")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { s.timeChoice }, set: { v in model.updateSettings { $0.timeChoice = v } })) {
                    Text(L("Ho poco tempo", "Little time")).tag("short")
                    Text(L("Il solito", "The usual")).tag("usual")
                    Text(L("Tanto tempo", "Plenty of time")).tag("long")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if let t = today, let minutes = t.timeLimit, minutes.isFinite {
                    let n = Fmt.int(Int(minutes.rounded()))
                    Text(t.timeMeasured
                        ? L("Circa \(n) minuti, misurati sulle tue sessioni.", "About \(n) minutes, measured on your sessions.")
                        : L("Circa \(n) minuti: una stima, finché l'addon non ha misurato una settimana di gioco.", "About \(n) minutes: an estimate until the addon has measured a week of play."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 340, alignment: .leading)
        }
    }

    // -------------------------------------------------------------- cycle

    /// The cycle that makes gold, built from today's plan itself (the same
    /// lines, never another plan): what to buy, craft and sell, one line
    /// each, and where in the game; how each is done is behind the "?".
    @ViewBuilder
    private var cyclePanel: some View {
        if let t = today, !t.lines.isEmpty {
            Panel(title: L("Il tuo giro", "Your cycle"), help: GameHowTo.text, helpLabel: GameHowTo.title, trailing: AnyView(
                Button(L("Apri il piano", "Open the plan")) { model.openProduction("planner") }.buttonStyle(GoldLink())
            )) {
                VStack(alignment: .leading, spacing: 14) {
                    step(1, L("Compra", "Buy"), Self.buyText(t.lines), L("Casa d'aste: riga «Da comprare» sopra la ricerca.", "Auction house: «To buy» row over the search."))
                    step(2, L("Crea", "Craft"), Self.craftText(t.lines), L("Finestra della professione: quantità già scritta.", "Profession window: quantity already written."))
                    step(3, L("Vendi", "Sell"), Self.sellText(t.lines), L("Casa d'aste: angolo d'oro nelle borse, clic destro.", "Auction house: gold corner in the bags, right-click."))
                }
            }
        } else if !todayLoaded {
            ProgressView()
        }
    }

    // ---------------------------------------------------------- today's plan

    /// The day as one number (`today_plan`): the head line with its band,
    /// where the number comes from and the pace, then the plan's lines by
    /// kind, one row each, then its warnings and what was left out. Until it
    /// is in, the skeleton.
    private var planPanel: some View {
        Panel(title: L("Il piano di oggi", "Today's plan"), help: todayHelp(today), helpLabel: L("Cosa c'è nel numero", "What is in the number"), trailing: AnyView(
            Button(L("Apri il piano", "Open the plan")) { model.openProduction("planner") }.buttonStyle(GoldLink())
        )) {
            if let t = today {
                todayPlan(t)
            } else if todayLoaded {
                EmptyLine(text: ready
                    ? L("Il piano ha bisogno dei prezzi del mercato e delle ricette dei tuoi personaggi.", "The plan needs market prices and your characters' recipes.")
                    : L("Ancora nessun piano: segui i tre passi di «Per iniziare» qui sopra.", "No plan yet: follow the three steps of «To start» above."))
            } else {
                ProgressView()
            }
        }
    }

    /// Prices or the character missing: the plan cannot be made yet (not
    /// "nothing to do").
    private func dataMissing(_ t: TodayPlanInfo) -> Bool {
        (model.dashboard?.quoteCount ?? 0) == 0 || t.character == nil
    }

    /// The sentence an empty plan shows: what is missing and where to go,
    /// else that nothing earns enough today.
    private func emptyPlanText(_ t: TodayPlanInfo) -> String {
        let why: String = t.evidenceText.isEmpty ? "" : t.evidenceText.prefix(1).uppercased() + String(t.evidenceText.dropFirst()) + "."
        if !dataMissing(t) {
            return (why + " " + L("Guarda le occasioni e le tue scorte qui sotto.", "Look at the bargains and your stock below.")).trimmingCharacters(in: .whitespaces)
        }
        if !ready {
            return (why + " " + L("Segui i tre passi di «Per iniziare» qui sopra.", "Follow the three steps of «To start» above.")).trimmingCharacters(in: .whitespaces)
        }
        return why
    }

    private func todayPlan(_ t: TodayPlanInfo) -> some View {
        let empty = t.lines.isEmpty
        let missing = empty && dataMissing(t)
        // For whom, and the gold an hour or the counts, on one small line.
        let who: String? = t.character.map { L("per \($0)", "for \($0)") }
        let howLong: String? = empty ? nil : pace(t)
        let meta = [who, howLong].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    if !missing {
                        Text(L("Guadagno previsto oggi", "Expected gain today")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Text(missing ? L("Ancora nessun piano", "No plan yet") : t.headline).font(.title2.weight(.semibold)).textSelection(.enabled)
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
            // Nothing else above the lines: the warnings come after them.
            if empty {
                // What is missing and where to go (never "nothing to do"
                // while data is missing).
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(emptyPlanText(t)).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if (model.dashboard?.quoteCount ?? 0) == 0 {
                        Button(L("Aggiorna", "Refresh")) { Task { await model.refresh(force: true) } }
                    }
                }
            } else {
                planLines(t.lines)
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
    private static let kindOrder = ["cooldown", "craft", "flip", "resale", "disenchant", "carry", "sell"]

    /// A purchase from a merchant to sell at auction, or at auction to
    /// disenchant, is a bargain too; a cooldown's craft is a craft.
    static func purposeOf(_ kind: String) -> RowTag {
        Fmt.purpose(kind == "resale" || kind == "disenchant" ? "flip" : kind == "cooldown" ? "craft" : kind)
    }

    static func kindName(_ kind: String) -> String {
        switch kind {
        case "craft": return L("Creazioni", "Crafts")
        case "cooldown": return L("Cooldown pronti", "Cooldowns ready")
        case "flip": return L("Compra e rivendi", "Buy and resell")
        case "resale": return L("Dal mercante all'asta", "Merchant to auction")
        case "disenchant": return L("Da disincantare", "To disenchant")
        case "carry": return L("Tra case", "Between houses")
        case "sell": return L("Vendi dalle scorte", "Sell from stock")
        default: return kind
        }
    }

    /// The symbol of a kind of line, in place of the item's icon.
    static func kindSymbol(_ kind: String) -> String {
        switch kind {
        case "craft": return "hammer"
        case "cooldown": return "hourglass"
        case "flip": return "repeat"
        case "resale": return "storefront"
        case "disenchant": return "sparkles"
        case "carry": return "arrow.left.arrow.right"
        default: return "tag"
        }
    }

    /// The rows a group shows before its fold.
    private static let shownRows = 5

    /// The plan's lines grouped by kind: crafts, bargains, trades between
    /// houses, sales from stock.
    private func planLines(_ lines: [PlanLineInfo]) -> some View {
        let known = Self.kindOrder.filter { k in lines.contains(where: { $0.kind == k }) }
        let others = Set(lines.map(\.kind)).subtracting(Self.kindOrder).sorted()
        let kinds: [String] = known + others
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(kinds, id: \.self) { kind in
                planGroup(kind, lines.filter { $0.kind == kind })
            }
        }
    }

    /// A group: its name with its total on the right, its best rows by
    /// median, the rest under one row that opens them in place. Every bar
    /// of the group shares one scale, the folded rows' too.
    private func planGroup(_ kind: String, _ group: [PlanLineInfo]) -> some View {
        let rows: [PlanLineInfo] = group.sorted { (a: PlanLineInfo, b: PlanLineInfo) -> Bool in
            Fmt.median(a.outcome, fallback: a.outcome.mean) > Fmt.median(b.outcome, fallback: b.outcome.mean)
        }
        let scale = RangeScale(rows.map { Optional($0.outcome) })
        let total: Int64 = rows.reduce(0) { $0 + Fmt.median($1.outcome, fallback: $1.outcome.mean) }
        let head = Array(rows.prefix(Self.shownRows))
        let rest = Array(rows.dropFirst(Self.shownRows))
        let restTotal: Int64 = rest.reduce(0) { $0 + Fmt.median($1.outcome, fallback: $1.outcome.mean) }
        let open = openKinds.contains(kind)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Self.kindName(kind))
                    .font(.system(size: 10.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary)
                // A sale from stock counts what it adds over a merchant's
                // price: said once, on the group.
                if kind == "sell" {
                    Text(L("in più rispetto al mercante", "over a merchant's price")).font(.caption).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                // Over the rows' figures, the bar's width to its right.
                Text(verbatim: Fmt.compactCoins(total, signed: true))
                    .font(.callout.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(Color.signed(total))
                    .padding(.trailing, RangeBar.width + 8)
                    .help(L("Il gruppo in tutto: \(Fmt.signedCoins(total))", "The group in all: \(Fmt.signedCoins(total))"))
            }
            ForEach(Array(head.enumerated()), id: \.offset) { _, l in
                planLine(l, scale: scale)
            }
            if !rest.isEmpty {
                if open {
                    ForEach(Array(rest.enumerated()), id: \.offset) { _, l in
                        planLine(l, scale: scale)
                    }
                }
                foldRow(kind, count: rest.count, total: restTotal, open: open)
            }
        }
    }

    /// The row under a group's first rows: `+ altri 9 · circa 3 g` (`+ 9
    /// more · about 3g`), which opens them in place; open, it closes them.
    private func foldRow(_ kind: String, count: Int, total: Int64, open: Bool) -> some View {
        Button {
            let next: Set<String> = open ? openKinds.subtracting([kind]) : openKinds.union([kind])
            withAnimation(.easeOut(duration: 0.15)) { openKinds = next }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text(open
                     ? L("Mostra meno", "Show fewer")
                     : L("+ altri \(count) · \(Fmt.aboutAmount(total))", "+ \(count) more · \(Fmt.aboutAmount(total))"))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.callout)
            .foregroundStyle(Color.gold)
            .padding(.leading, 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? L("aperto", "open") : L("chiuso", "closed"))
    }

    /// Days to cash in words, as Production's tag says the same batch's
    /// days (`in giornata`, `oltre 1 giorno`, `~2 giorni`); unknown, said so.
    private static func cashWords(_ days: Double?) -> String {
        Fmt.sellDaysTag(days)?.text ?? L("sconosciuto", "unknown")
    }

    /// The chance of a loss with the band; without one, said so.
    private static func lossWords(_ o: OutcomeInfo) -> String {
        guard Fmt.hasBand(o), let n = o.lossTenths else { return L("senza fascia", "no range") }
        if n == 0 { return L("meno di 1 volta su 10", "less than once in 10") }
        if n >= 10 { return L("più di 9 volte su 10", "more than 9 times in 10") }
        return n == 1 ? L("1 volta su 10", "1 time in 10") : L("\(n) volte su 10", "\(n) times in 10")
    }

    /// The figures every line carries, the same way whatever its kind: the
    /// gold it ties up, its minutes (or why they are not measured), the
    /// days until its gold is back, how often it loses, what the figures
    /// rest on; a cooldown's worth a day. One number each, with its label;
    /// the sentence behind each on hover.
    static func lineFigures(_ l: PlanLineInfo) -> [(label: String, value: String, help: String)] {
        // The addon's minutes until the player's are measured: "~", the words on hover.
        let minutes = l.minutes.flatMap { $0.isFinite ? (l.minutesWhy == nil ? "" : "~") + Fmt.int(Int(max(1, $0.rounded()))) : nil } ?? L("non misurati", "not measured")
        var out: [(label: String, value: String, help: String)] = [
            (L("Capitale", "Capital"), Fmt.coins(l.gold), l.kind == "sell" ? L("Merce già tua: nessun oro da spendere.", "Goods already yours: no gold to spend.") : ""),
            (L("Minuti", "Minutes"), minutes, l.minutesWhy ?? ""),
            (L("Incasso", "Cash back"), cashWords(l.sellDays), l.sellText ?? ""),
            (L("Perde", "Loses"), lossWords(l.outcome), ""),
            (L("Prova", "Evidence"), l.evidenceText, ""),
        ]
        if let d = l.perDay { out.insert((L("Al giorno", "A day"), Fmt.coins(d), l.why), at: 1) }
        return out
    }

    /// A line of the plan: on one row its kind's symbol, `12× Item`, its
    /// reason as tags (a sale's length and speed, what cut it short), then
    /// the median and its range bar; under it the figures every line
    /// carries ([`lineFigures`]). Why it has that quantity, the band in
    /// full coins, its odds and the days to cash are the tooltip. A row
    /// opens its item (a craft or a cooldown, its recipe).
    private func planLine(_ l: PlanLineInfo, scale: RangeScale) -> some View {
        // A bargain bought whole already says in its reason how often it
        // loses: the tooltip does not say it twice. A sale's reason is its
        // length and speed, already its tags.
        let flipWhole = ["flip", "resale", "disenchant"].contains(l.kind) && l.stop == "whole"
        let tagsSayWhy = l.kind == "sell" && l.stop == "whole"
        // What the line is for first, then why it has that quantity.
        var tags: [RowTag] = [Self.purposeOf(l.kind)] + Fmt.saleTags(hours: l.durationHours, speed: l.speed)
        if l.outlet == "disenchant" { tags.append(RowTag(text: L("da disincantare", "to disenchant"), color: .secondary)) }
        if l.kind != "cooldown", let cut = Fmt.limitTag(stop: l.stop, limit: l.limit) { tags.append(cut) }
        // A sign that the line may be wrong in the game: never the next
        // move; its words in the tooltip.
        if !l.doubt.isEmpty { tags.append(RowTag(text: L("da controllare", "to check"), color: .caution)) }
        let doubt = l.doubtText.map { L("Da controllare: \($0).", "To check: \($0).") } ?? ""
        let over = l.kind == "sell" ? L("In più rispetto al mercante.", "Over a merchant's price.") : ""
        let tip = ([l.name, over, doubt] + Fmt.outcomeTip(l.outcome, fallback: l.outcome.mean, loss: !flipWhole) + [tagsSayWhy ? "" : l.why, l.sellText ?? ""])
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        // A craft opens its recipe in the plan, anything else its item.
        return VStack(alignment: .leading, spacing: 2) {
            Button { open(l) } label: {
                HStack(spacing: 8) {
                    ItemIcon(icon: nil, size: 18, fallback: Self.kindSymbol(l.kind))
                    Text(verbatim: "\(Fmt.int(l.quantity))× \(l.name)")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    RowTags(tags: tags)
                    Spacer(minLength: 8)
                    OutcomeText(outcome: l.outcome, fallback: l.outcome.mean, loss: true, scale: scale, tip: tip)
                        .font(.callout)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(l.itemId == 0)
            .help(tip)
            HStack(spacing: 12) {
                ForEach(Array(Self.lineFigures(l).enumerated()), id: \.offset) { _, f in
                    (Text(f.label).foregroundStyle(.tertiary) + Text(verbatim: " " + f.value))
                        .lineLimit(1)
                        .help(f.help)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.leading, 26)
            // How the last advice of this item went, from the player's own records.
            if let last = l.lastTime {
                Text(last).font(.caption).foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 26)
            }
        }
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
    /// what more gold or time would bring, the gold used, the words.
    private func todayHelp(_ info: TodayPlanInfo?) -> String {
        var parts: [String] = [
            L("Guadagno previsto oggi, netto: dopo il taglio della casa d'aste e i depositi delle aste che scadono. Creazioni, cooldown pronti, occasioni, scambi tra case e vendite dalle scorte insieme; una vendita dalle scorte conta quello che aggiunge al prezzo del mercante. La scorta per il reset è a parte e non si somma.",
              "Today's expected gain, net: after the auction house cut and the deposits of listings that expire. Crafts, ready cooldowns, bargains, trades between houses and sales from stock together; a sale from stock counts what it adds over a merchant's price. The stock for the reset is apart and not added."),
            L("Sotto ogni riga, per ogni tipo allo stesso modo: il capitale che impegna, i minuti (misurati sulle tue sessioni; prima, una stima con ~; o perché non ci sono: il viaggio, il mercante), in quanti giorni rientra l'oro (le stesse regole delle tue scorte), quante volte su 10 perde e su che cosa si basa; e, se l'hai già fatta, com'è andata l'ultima volta. Quando stringe il tempo misurato, ciò che non ha minuti resta fuori.",
              "Under each line, the same way for every kind: the gold it ties up, the minutes (measured on your sessions; before that, an estimate marked ~; or why there are none: the trip, the merchant), in how many days the gold is back (the same rule as your stock), how many times in 10 it loses and what it rests on; and, if you did it before, how it went last time. When measured time is short, what has no minutes is left out."),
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
        parts.append(L("Il piano spende \(Fmt.coins(t.gold)) dei \(Fmt.coins(t.cash)) che puoi spendere.", "The plan spends \(Fmt.coins(t.gold)) of the \(Fmt.coins(t.cash)) you can spend."))
        if t.keptPrevious {
            parts.append(L("Il piano è quello di prima: il nuovo non valeva il cambio.",
                           "The plan is the one from before: the new one was not worth the change."))
        }
        parts.append(Fmt.glossary("fascia"))
        parts.append(Fmt.glossary("taglio"))
        return parts.joined(separator: "\n\n")
    }

    /// The account's gold since midnight, beside today's plan.
    @ViewBuilder
    private var goldTodayFigure: some View {
        if let g = gold, g.characters > 0 {
            figure(L("Già guadagnati oggi", "Already made today"), Text(signedCoins: g.change), Color.signed(g.change))
                .help(L("Quanto è cambiato l'oro di tutti i tuoi personaggi da mezzanotte.", "How much the gold of all your characters changed since midnight."))
        }
    }

    private func figure(_ title: String, _ value: Text, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            value.font(.title3.monospacedDigit().weight(.semibold)).foregroundStyle(tint)
        }
    }

    /// A step: its title, the one line of data and where in the game; how
    /// to do it is behind "Come farlo in gioco".
    private func step(_ n: Int, _ title: String, _ text: String, _ place: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline.monospacedDigit()).foregroundStyle(Color.gold)
                .frame(width: 26, height: 26).background(Color.gold.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                Text(place).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A list of names in words: `a, b e altri 3` (never `e altri 1`: the
    /// last one is named).
    private static func listWords(_ names: [String], max: Int = 3) -> String {
        if names.count <= max + 1 { return names.joined(separator: ", ") }
        let rest = names.count - max
        return names.prefix(max).joined(separator: ", ") + L(" e altri \(rest)", " and \(rest) more")
    }

    /// What today's plan buys: the materials of its crafts, the bargains and
    /// the trades between houses, and the gold it spends.
    static func buyText(_ lines: [PlanLineInfo]) -> String {
        let buys = lines.filter { ($0.kind == "craft" && $0.gold > 0) || ["flip", "resale", "disenchant", "carry"].contains($0.kind) }
        if buys.isEmpty {
            return L("Niente da comprare: i materiali li hai già.", "Nothing to buy: you already have the materials.")
        }
        let names: [String] = buys.map { l in
            let n = "\(Fmt.int(l.quantity))× \(l.name)"
            if l.kind == "craft" { return L("i materiali per \(n)", "the materials for \(n)") }
            return "\(n) (\(purposeOf(l.kind).text))"
        }
        let spend: Int64 = buys.reduce(0) { $0 + $1.gold }
        return listWords(names) + ". " + L("Spendi in tutto \(Fmt.coins(spend)).", "You spend \(Fmt.coins(spend)) in all.")
    }

    /// What today's plan crafts.
    static func craftText(_ lines: [PlanLineInfo]) -> String {
        let crafts = lines.filter { $0.kind == "craft" }
        if crafts.isEmpty { return L("Nessuna creazione oggi.", "No crafts today.") }
        return listWords(crafts.map { "\(Fmt.int($0.quantity))× \($0.name)" }) + "."
    }

    /// What today's plan sells here: the crafts' products, the bargains and
    /// the sales from stock (a trade sells at the other house).
    static func sellText(_ lines: [PlanLineInfo]) -> String {
        let here = lines.filter { $0.kind != "carry" }
        let away = lines.filter { $0.kind == "carry" }
        let names: [String] = here.map { l in
            if l.kind == "craft" { return L("\(l.name) (dalle creazioni)", "\(l.name) (from the crafts)") }
            if l.kind == "disenchant" {
                return L("quello che danno \(Fmt.int(l.quantity))× \(l.name) disincantati", "what \(Fmt.int(l.quantity))× \(l.name) give disenchanted")
            }
            return "\(Fmt.int(l.quantity))× \(l.name)"
        }
        var s = names.isEmpty ? "" : listWords(names) + "."
        if !away.isEmpty {
            let other = listWords(away.map(\.name))
            s += (s.isEmpty ? "" : " ") + L("Nell'altra casa d'aste: \(other).", "At the other auction house: \(other).")
        }
        return s + " " + L("Il prezzo è già scritto, mai sotto il tuo costo (taglio della casa d'aste e deposito compresi).",
                           "The price is already written, never under your cost (auction house cut and deposit included).")
    }

    // -------------------------------------------------- stock for the reset

    /// The stock for the next weekly reset (`reset_stock`), as today's plan
    /// says the day: the head line large with where it comes from, the
    /// weekly rhythm and the range ahead (7 or 14 days) as two chips, one row a
    /// product, then the whole stock's fall-back risk. Not added to today's
    /// number; how it is worked out is behind the "?".
    private func resetPanel(_ r: ResetStockInfo) -> some View {
        let title = L("Scorta per il reset", "Stock for the reset")
        return Panel(title: r.whenShort.isEmpty ? title : title + " · " + r.whenShort,
                     help: resetHelp(r), helpLabel: L("Come si calcola", "How it is worked out")) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Scorta per il reset (a parte, non si somma al guadagno di oggi)", "Stock for the reset (apart, not added to today's gain)"))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .help(Fmt.glossary("reset"))
                    Text(r.amount).font(.title2.weight(.semibold)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !r.evidenceText.isEmpty {
                        Text(r.evidenceText).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 6) {
                        Chip(text: Self.rhythmName(r.rhythm.state), color: r.rhythm.state == "on" ? Color.profit : Color.secondary)
                            .help(r.rhythm.text)
                        Chip(text: Self.weekBandName(r.weekBand, days: r.bandDays), color: r.weekBand == "failed" ? Color.caution : Color.secondary)
                    }
                    .padding(.top, 3)
                }
                resetLines(r.lines)
                if !r.riskText.isEmpty {
                    Text(r.riskText).font(.caption)
                        .foregroundStyle(Self.riskMatters(r) ? Color.caution : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The fold key of the stock's rows (beside the plan's kinds).
    private static let resetKey = "reset-stock"

    /// The stock's rows in the engine's order: the first five, the rest
    /// under the fold row of the plan's groups; every bar on one scale.
    private func resetLines(_ lines: [ResetStockLineInfo]) -> some View {
        let scale = RangeScale(lines.map { Optional($0.outcome) })
        let head = Array(lines.prefix(Self.shownRows))
        let rest = Array(lines.dropFirst(Self.shownRows))
        let restTotal: Int64 = rest.reduce(0) { $0 + Fmt.median($1.outcome, fallback: $1.outcome.mean) }
        let open = openKinds.contains(Self.resetKey)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(head.enumerated()), id: \.offset) { _, l in
                resetLine(l, scale: scale)
            }
            if !rest.isEmpty {
                if open {
                    ForEach(Array(rest.enumerated()), id: \.offset) { _, l in
                        resetLine(l, scale: scale)
                    }
                }
                foldRow(Self.resetKey, count: rest.count, total: restTotal, open: open)
            }
        }
    }

    /// A product of the stock on one row: its symbol and name, how many to
    /// make (`da fare 35`, with `+5 oggi` when today's plan crafts some
    /// already) or to sell, its lots, listing length and best weekday as
    /// tags, then the median and its range bar. Why it has that quantity
    /// and its fall-back risk are the tooltip. A row opens its item.
    private func resetLine(_ l: ResetStockLineInfo, scale: RangeScale) -> some View {
        var tags: [RowTag] = [Fmt.purpose("reset")]
        if l.lots > 0 {
            tags.append(RowTag(text: "\(Fmt.int(l.lots)) × \(Fmt.int(l.lotSize))", color: .secondary))
        }
        if let hours = l.durationHours { tags.append(RowTag(text: "\(hours) h", color: .secondary)) }
        if let day = l.bestWeekday, !day.isEmpty { tags.append(RowTag(text: day, color: .secondary)) }
        let lots = l.lots > 0 ? L("\(Fmt.int(l.lots)) lotti da \(Fmt.int(l.lotSize)). ", "\(Fmt.int(l.lots)) batches of \(Fmt.int(l.lotSize)). ") + Fmt.glossary("lotto") : ""
        let tip = ([l.name] + Fmt.outcomeTip(l.outcome, fallback: l.outcome.mean) + [l.why, l.riskText, lots])
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let craft = l.kind == "craft"
        let quantity = craft
            ? L("da fare \(Fmt.int(l.left))", "to make \(Fmt.int(l.left))")
            : L("da vendere \(Fmt.int(l.units))", "to sell \(Fmt.int(l.units))")
        return Button { model.openItem(l.itemId, name: l.name) } label: {
            HStack(spacing: 8) {
                ItemIcon(icon: nil, size: 18, fallback: Self.kindSymbol(l.kind))
                Text(verbatim: l.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(verbatim: quantity)
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                if craft, l.inToday > 0 {
                    Text(verbatim: L("+\(Fmt.int(l.inToday)) oggi", "+\(Fmt.int(l.inToday)) today"))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).fixedSize()
                }
                RowTags(tags: tags)
                Spacer(minLength: 8)
                OutcomeText(outcome: l.outcome, fallback: l.outcome.mean, loss: true, scale: scale, tip: tip)
                    .font(.callout)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(l.itemId == 0)
        .help(tip)
    }

    /// The weekly rhythm's state as its chip.
    static func rhythmName(_ state: String) -> String {
        switch state {
        case "on": return L("ritmo misurato", "rhythm measured")
        case "few": return L("ritmo: settimane insufficienti", "rhythm: too few weeks")
        case "worse": return L("ritmo: nessun giorno conviene", "rhythm: no day pays")
        default: return state
        }
    }

    /// The state of the price range ahead that decides (`days`: 7 or 14)
    /// as its chip.
    static func weekBandName(_ state: String, days: UInt32) -> String {
        let range = L("fascia a \(days) giorni", "\(days)-day range")
        switch state {
        case "passed": return range
        case "failed": return L("\(range): non passa", "\(range): fails its test")
        default: return L("\(range): non misurata", "\(range): not measured")
        }
    }

    /// The fall-back risk in amber only when it is at least a tenth of what
    /// the stock should bring.
    static func riskMatters(_ r: ResetStockInfo) -> Bool {
        guard let risk = r.risk, risk > 0 else { return false }
        return Double(risk) >= Double(r.outcome.mean) / 10
    }

    /// Behind the panel's "?": that the stock is not in today's number, the
    /// rhythm's gate, where the figures come from, what the raids did so
    /// far, and how the target is set.
    private func resetHelp(_ r: ResetStockInfo) -> String {
        var parts: [String] = [r.notAdded, r.rhythm.text, r.evidenceText]
        if let context = r.context { parts.append(context) }
        parts.append(L("Obiettivo: la tua quota delle vendite di 7 giorni; contano prima le scorte e le aste aperte di tutti i personaggi.",
                       "Target: your share of 7 days of sales; what all characters hold or have on auction counts first."))
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    // ------------------------------------------------------------ bargains

    private var dealsPanel: some View {
        let vendor = Array((deals?.vendorFlips ?? []).prefix(2))
        let flips = Array((deals?.flips ?? []).prefix(3 - vendor.count))
        // Room left: goods from a merchant, then gear to disenchant some
        // character can.
        let resales = Array((deals?.merchantResales ?? []).prefix(max(0, 3 - vendor.count - flips.count)))
        let skill = deals?.enchanting
        let de = Array((deals?.disenchantDeals ?? []).filter { d in skill.map { $0 >= d.skill } ?? false }.prefix(max(0, 3 - vendor.count - flips.count - resales.count)))
        let empty = vendor.isEmpty && flips.isEmpty && resales.isEmpty && de.isEmpty
        let scale = RangeScale(flips.map { $0.outcome })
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
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(vendor, id: \.itemId) { v in
                        dealLine(v.itemId, quantity: v.quantity, name: v.name, symbol: "cart",
                                 text: L("Compra \(v.quantity) a non più di \(Fmt.coins(v.maxUnit)) l'uno e vendili al mercante.", "Buy \(v.quantity) at no more than \(Fmt.coins(v.maxUnit)) each and sell them to a merchant."),
                                 profit: v.profit, outcome: nil, scale: scale)
                    }
                    ForEach(flips, id: \.itemId) { f in
                        dealLine(f.itemId, quantity: f.quantity, name: f.name, symbol: Self.kindSymbol("flip"),
                                 text: L("Compra \(f.quantity) a \(Fmt.coins(f.buyUnit)) l'uno, rivendi a \(Fmt.coins(f.sellUnit)) l'uno.", "Buy \(f.quantity) at \(Fmt.coins(f.buyUnit)) each, resell at \(Fmt.coins(f.sellUnit)) each."),
                                 profit: f.totalProfit, outcome: f.outcome, scale: scale)
                    }
                    ForEach(resales, id: \.itemId) { r in
                        dealLine(r.itemId, quantity: r.quantity, name: r.name, symbol: Self.kindSymbol("resale"),
                                 text: L("Compra \(r.quantity) da \(r.merchant) a \(Fmt.coins(r.buyUnit)) l'uno e rivendili all'asta: \(Fmt.coins(r.netUnit)) netti l'uno.",
                                         "Buy \(r.quantity) from \(r.merchant) at \(Fmt.coins(r.buyUnit)) each and sell them at auction: \(Fmt.coins(r.netUnit)) net each."),
                                 profit: r.profit, outcome: nil, scale: scale)
                    }
                    ForEach(de, id: \.itemId) { d in
                        dealLine(d.itemId, quantity: d.quantity, name: d.name, symbol: Self.kindSymbol("disenchant"),
                                 text: L("Compra \(d.quantity) a non più di \(Fmt.coins(d.maxUnit)) l'uno e disincantali: in media \(Fmt.coins(d.expected)) l'uno.",
                                         "Buy \(d.quantity) at no more than \(Fmt.coins(d.maxUnit)) each and disenchant them: \(Fmt.coins(d.expected)) each on average."),
                                 profit: d.profit, outcome: nil, scale: scale)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// A bargain on one row: `5× Item`, its profit's median and range bar
    /// (how often it loses as a chip from 2 in 10); what to buy and resell
    /// at, the band in full coins and the odds are the tooltip. A sale to a
    /// vendor has no band: its profit as before, the bar's place empty.
    private func dealLine(_ id: UInt32, quantity: UInt64, name: String, symbol: String, text: String,
                          profit: Int64, outcome: OutcomeInfo?, scale: RangeScale) -> some View {
        let tip = ([name, text] + Fmt.outcomeTip(outcome, fallback: profit)).joined(separator: "\n")
        return Button { model.openItem(id, name: name) } label: {
            HStack(spacing: 8) {
                ItemIcon(icon: nil, size: 18, fallback: symbol)
                Text(verbatim: "\(Fmt.int(quantity))× \(name)").font(.callout.weight(.medium)).lineLimit(1)
                RowTags(tags: [Fmt.purpose("deal")])
                Spacer(minLength: 8)
                OutcomeText(outcome: outcome, fallback: profit, loss: true, scale: scale, tip: tip).font(.callout)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    // ---------------------------------------------------------------- stock

    private var stockPanel: some View {
        let useful = Array(stock.filter { $0.action != "keep" }.prefix(3))
        let scale = StockAdviceView.scale(useful)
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
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(useful, id: \.itemId) { a in
                        StockAdviceRow(advice: a, scale: scale)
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

/// How each step of the cycle is done in game, in the game's own windows
/// (the addon's panels are off by default): the same explanation on Today
/// and on Production ("Come farlo in gioco").
enum GameHowTo {
    static var title: String { L("Come farlo in gioco", "How to do it in game") }

    static var text: String {
        [
            L("Il giro che fa oro: compra i materiali, crea, vendi. L'addon lavora dentro le finestre del gioco: ogni acquisto, creazione e asta è un tuo clic sul pulsante del gioco.",
              "The cycle that makes gold: buy the materials, craft, sell. The addon works inside the game's own windows: every purchase, craft and auction is your click on the game's button."),
            L("Compra: alla casa d'aste, sopra la ricerca del gioco, c'è la riga «Da comprare» con i materiali del piano (quelli di una creazione tutti insieme). Clic su un materiale: il gioco lo cerca e la quantità è già scritta, con il prezzo massimo sotto il prezzo. Compri col pulsante Compra del gioco. I reagenti del mercante: dal mercante, il pulsante accanto alla sua finestra ne compra un lotto a ogni clic.",
              "Buy: at the auction house, over the game's search, the «To buy» row holds the plan's materials (those of one craft all together). Click a material: the game searches it and the quantity is already written, with the price ceiling under the price. You buy with the game's Buy button. Merchant reagents: at the merchant, the button beside its window buys one batch per click."),
            L("Crea: gli acquisti arrivano per posta e l'addon li raccoglie da solo quando apri la cassetta. Apri la professione: le ricette del piano sono segnate in oro; scegline una e la quantità è già scritta nella finestra del gioco. Premi Crea.",
              "Craft: purchases arrive by mail and the addon collects them by itself when you open the mailbox. Open the profession: the plan's recipes are marked in gold; pick one and the quantity is already written in the game's window. Press Create."),
            L("Vendi: alla casa d'aste, nelle borse, un angolo d'oro segna cosa vendere oggi. Clic destro sull'oggetto: si apre la finestra di vendita del gioco con il prezzo già scritto (mai sotto il tuo costo) e una riga che dice perché. Poi il pulsante del gioco per metterlo all'asta.",
              "Sell: at the auction house, a gold corner in the bags marks what to sell today. Right-click the item: the game's sell window opens with the price already written (never under your cost) and one line that says why. Then the game's button to post it."),
            L("Il riquadro Prossimo passo e i pannelli dell'addon sono spenti di base: il riquadro si apre con un clic sul pulsante della minimappa; per averli sempre, Opzioni › Pannelli di Azeroth Capital.",
              "The Next step card and the addon's panels are off by default: a click on the minimap button opens the card; to have them always, Options › Azeroth Capital panels."),
        ].joined(separator: "\n\n")
    }
}

/// The goal. Gold, kept in the engine's settings, as odds: the chance of
/// reaching it by the deadline in tenths with its word, what it takes a
/// day beside what was made so far and what today's plan is worth, what
/// moves the odds most, when it is reached. Or a profession of a character
/// at 300, a choice whose gold the path derives, funded in stages
/// (GoalPlanView.swift). Under the panel, one line of the record with its
/// link. Behind the "?", what the odds rest on and what the app said of
/// the goals of the last days.
struct GoalPanel: View {
    @EnvironmentObject var model: AppModel
    @State private var editing = false
    @State private var amount: Int64?
    @State private var date = Date().addingTimeInterval(14 * 86_400)
    /// `gold` or `profession`, in the form; the profession picked.
    @State private var kind = "gold"
    @State private var choices: [GoalChoiceInfo] = []
    @State private var picked = ""
    /// A profession's goal with its phases (`goal_plan`), when it is one.
    @State private var plan: GoalPlanInfo?
    /// The goal with its odds (`goal`), once loaded.
    @State private var info: GoldGoalInfo?
    @State private var loaded = false
    /// What the app said of the goals, day by day (`goal_log`).
    @State private var log: [GoalLogInfo] = []
    /// The record, for its one line under the panel (`track_record`).
    @State private var record: TrackRecordInfo?

    /// The goal the engine keeps, as the app's settings hold it.
    private var goalCopper: Int64 { model.settings?.goalGold ?? 0 }
    private var goalDeadline: Int64 { model.settings?.goalDeadline ?? 0 }
    private var hasGoal: Bool { goalCopper > 0 && goalDeadline > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Panel(title: L("Il tuo obiettivo", "Your goal"), help: plan != nil ? GoalPlanBody.help : helpText, helpLabel: L("Su cosa poggia", "What it rests on"),
                  trailing: (hasGoal || plan != nil) && !editing ? AnyView(Button(L("Cambia", "Change")) { startEditing() }.buttonStyle(GoldLink())) : nil) {
                if editing {
                    form
                } else if let p = plan {
                    GoalPlanBody(plan: p)
                } else if !hasGoal {
                    // No goal: one line, and the link that opens the form.
                    HStack(spacing: 8) {
                        Text(L("Nessun obiettivo", "No goal")).font(.callout).foregroundStyle(.secondary)
                        Button(L("Imposta", "Set")) { startEditing() }.buttonStyle(GoldLink()).font(.callout)
                        Spacer(minLength: 0)
                    }
                } else if let d = info {
                    odds(d)
                } else if loaded {
                    EmptyLine(text: L("L'obiettivo non si può calcolare adesso.", "The goal cannot be worked out right now."))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            recordLine
        }
        .task(id: "\(model.revision)|\(model.market.house)|\(goalCopper)|\(goalDeadline)") { await load() }
        .task(id: model.revision) { record = await model.quietCall { try $0.trackRecord() } }
    }

    /// The goal with its odds (it also keeps today's odds for the goal's
    /// memory), then the memory.
    private func load() async {
        plan = await model.quietCall { try $0.goalPlan() } ?? nil
        if hasGoal {
            // Another goal: its odds, not the last one's, once they are in.
            if info?.goal != goalCopper || info?.deadline != goalDeadline {
                info = nil
                loaded = false
            }
            info = await model.quietCall { try $0.goal() } ?? nil
        } else {
            info = nil
        }
        loaded = true
        log = await model.quietCall { try $0.goalLog() } ?? []
    }

    // ---------------------------------------------------------------- form

    /// The form: the kind of goal (a choice), then an amount (committed
    /// with Return) or a profession of a character, and a day.
    private func startEditing() {
        kind = plan != nil ? "profession" : "gold"
        picked = plan.map { $0.characterId + "|" + $0.profession } ?? ""
        if let p = plan { date = Date(timeIntervalSince1970: TimeInterval(p.deadline)) }
        editing = true
        Task { choices = (await model.quietCall { try $0.goalChoices() } ?? []).filter { $0.kind == "profession" } }
    }

    /// The profession picked, else the first one offered.
    private var choice: GoalChoiceInfo? {
        if let found = choices.first(where: { $0.key == picked }) { return found }
        return choices.first
    }

    /// The picker's selection: the profession picked, else the first one.
    private var pickedKey: Binding<String> {
        Binding(get: { choice?.key ?? "" }, set: { picked = $0 })
    }

    /// Whether the goal can be set: an amount for gold, a profession picked.
    private var canSet: Bool {
        if kind == "gold" {
            guard let a = amount else { return false }
            return a > 0
        }
        return choice != nil
    }

    /// Sets the goal chosen, to the end of the chosen day (local time).
    private func setGoalNow() {
        let end = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: date) ?? date
        let deadline = Int64(end.timeIntervalSince1970)
        if kind == "profession" {
            guard let c = choice else { return }
            Task {
                if await model.setProfessionGoal(c, deadline: deadline) { editing = false }
            }
            return
        }
        guard let a = amount, a > 0 else { return }
        Task {
            if await model.setGoal(a, deadline: deadline) { editing = false }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $kind) {
                Text(L("Oro", "Gold")).tag("gold")
                Text(L("Professione a 300", "Profession to 300")).tag("profession")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            HStack {
                if kind == "gold" {
                    Text(L("Voglio arrivare a", "I want to reach"))
                    MoneyField(title: "1000g", copper: $amount)
                } else if choices.isEmpty {
                    Text(L("Nessuna professione sotto 300 con un percorso: servono le professioni dei personaggi.", "No profession under 300 with a path: your characters' professions are needed."))
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text(L("Voglio portare a 300", "I want to take to 300"))
                    Picker("", selection: pickedKey) {
                        ForEach(choices, id: \.key) { c in Text(c.pickerLabel).tag(c.key) }
                    }
                    .labelsHidden().fixedSize()
                }
                Text(L("entro il", "by"))
                DatePicker("", selection: $date, in: Date()..., displayedComponents: .date).labelsHidden().fixedSize()
                Button(L("Imposta", "Set")) { setGoalNow() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSet)
                Button(L("Annulla", "Cancel")) { editing = false }
                Spacer(minLength: 0)
                if hasGoal || plan != nil {
                    Button(L("Togli l'obiettivo", "Remove the goal")) {
                        Task {
                            if await model.setGoal(nil, deadline: nil) { editing = false }
                        }
                    }
                    .buttonStyle(DangerTextButtonStyle())
                }
            }
            if kind == "profession" {
                Text(L("L'oro non si scrive: viene dal percorso a 300 ai prezzi di oggi, tratto per tratto.",
                       "The gold is not typed: it comes from the path to 300 at today's prices, one stretch at a time."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // ---------------------------------------------------------------- odds

    /// In this order: the head line (tinted by its word), the sentence,
    /// what it takes a day, the lever, the arrival, the notes.
    private func odds(_ d: GoldGoalInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !d.headline.isEmpty {
                Text(d.headline).font(.title2.weight(.semibold)).foregroundStyle(Self.headlineColor(d.reachWord))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !d.sentence.isEmpty {
                Text(d.sentence).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if !d.needText.isEmpty {
                Text(d.needText).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let lever = d.leverText, !lever.isEmpty {
                Text(lever).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let arrival = Self.arrival(d) {
                Text(arrival).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !d.notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(d.notes.enumerated()), id: \.offset) { _, note in
                        Text(note).font(.caption).foregroundStyle(Self.falling(note) ? Color.caution : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// The head line's colour by its word: likely and almost sure as a
    /// gain, in the balance amber, hard as a loss; none for the other
    /// states (not measurable yet, deadline passed).
    static func headlineColor(_ word: String?) -> Color {
        switch word ?? "" {
        case "almost_sure", "likely": return .profit
        case "in_the_balance": return .caution
        case "hard", "very_hard": return .loss
        default: return .primary
        }
    }

    /// The note that says the plan's value has been falling: amber.
    static func falling(_ note: String) -> Bool {
        note.hasPrefix("Il valore del piano scende") || note.hasPrefix("The plan's value has been falling")
    }

    /// `Arrivo: tra il 19 dic e il 4 gen, più probabile il 4 gen` (`Arrival:
    /// between Dec 19 and Jan 4, most likely Jan 4`); `più tardi` (`later`)
    /// past the days followed. Nil without a likely date.
    static func arrival(_ d: GoldGoalInfo) -> String? {
        guard let likely = d.etaP50 else { return nil }
        let early = d.etaP10 ?? likely
        if let late = d.etaP90, Fmt.day(early) == Fmt.day(late) {
            return L("Arrivo: \(Fmt.theDay(likely))", "Arrival: \(Fmt.day(likely))")
        }
        let lateIt = d.etaP90.map { Fmt.theDay($0) } ?? "più tardi"
        let lateEn = d.etaP90.map { Fmt.day($0) } ?? "later"
        return L("Arrivo: tra \(Fmt.theDay(early)) e \(lateIt), più probabile \(Fmt.theDay(likely))",
                 "Arrival: between \(Fmt.day(early)) and \(lateEn), most likely \(Fmt.day(likely))")
    }

    // -------------------------------------------------------------- record

    /// The record in one line under the panel, its last words a link to it
    /// (Accounting).
    @ViewBuilder
    private var recordLine: some View {
        if let line = record?.todayLine, !line.isEmpty {
            let link = L("Apri il registro.", "Open the record.")
            if line.hasSuffix(link) {
                let head = String(line.dropLast(link.count)).trimmingCharacters(in: .whitespaces)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(head).foregroundStyle(.secondary)
                    Button(link) { model.go(to: .accounting) }.buttonStyle(GoldLink())
                }
                .font(.caption)
                .padding(.horizontal, 4)
            } else {
                Text(line).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        }
    }

    // ---------------------------------------------------------------- help

    /// What the odds rest on, then what the app said of the goals of the
    /// last days and what came of each at its deadline.
    private var helpText: String {
        var parts = [
            L("La probabilità viene da 2.000 percorsi simulati dei giorni che restano, sulle tue giornate delle ultime quattro settimane; le spese straordinarie restano fuori e sono dette a parte. Un acquisto grosso futuro non lo vede nessuno: per questo c'è il \u{201C}se\u{201D}.",
              "The chance comes from 2,000 simulated paths of the days left, on your days of the last four weeks; extraordinary spending is left out and said apart. A big purchase ahead nobody can see: hence the \u{201C}if\u{201D}."),
        ]
        let memory = Self.memory(log)
        if !memory.isEmpty { parts.append(memory.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    /// The last seven days the odds were said, and, after the last of a
    /// goal whose deadline has passed, what came of it.
    static func memory(_ log: [GoalLogInfo]) -> [String] {
        let recent = Array(log.suffix(7))
        var lines: [String] = []
        for (i, e) in recent.enumerated() {
            lines.append(e.text)
            let next: GoalLogInfo? = i + 1 < recent.count ? recent[i + 1] : nil
            let lastOfGoal = next.map { $0.goal != e.goal || $0.deadline != e.deadline } ?? true
            guard lastOfGoal, let reached = e.reached else { continue }
            if let gold = e.finalGold {
                let g = Fmt.int(Fmt.wholeGold(gold))
                lines.append(reached
                    ? L("Obiettivo raggiunto: \(g) g alla scadenza", "Goal reached: \(g)g at the deadline")
                    : L("Obiettivo mancato: \(g) g alla scadenza", "Goal missed: \(g)g at the deadline"))
            } else {
                lines.append(reached ? L("Obiettivo raggiunto", "Goal reached") : L("Obiettivo mancato", "Goal missed"))
            }
        }
        return lines
    }
}
