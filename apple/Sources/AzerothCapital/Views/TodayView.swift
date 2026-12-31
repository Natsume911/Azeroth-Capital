import SwiftUI
import CapitalCore

/// The home page, at the level of detail chosen at its top (or in
/// Settings): the next move first (one action, why, the gold, where in the
/// game, with the time the player has today beside it), then the goal that
/// is set (ZeroGoalView.swift: the goal, its odds, its rungs and next
/// steps; without one its form is under the plan). Simple: then "What
/// to do today", the plan's lines as plain cards (the advice, its cost, the
/// profit it should bring, when it sells, how far to trust it), the data's
/// quality in one line, and the rest of the day under one closed "More for
/// today". Advanced: today's plan as one number with every figure of each
/// line, the data's quality in full, the stock for the reset apart, the
/// cycle (buy, craft, sell) built from the same lines, in plain words.
/// Every line says what it is for and opens its "Why?". Every block links
/// to its detail page. Before the first character the page is "Connect the
/// game" and what the prices alone say (ConnectView.swift).
struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @State private var stock: [StockAdviceInfo]?
    @State private var deals: CapitalCore.TradingView?
    @State private var events: [GameEventInfo] = []
    @State private var gold: GoldTodayInfo?
    @State private var loaded = false
    /// Today's plan (`today_plan`): loaded beside the rest of the page.
    @State private var today: TodayPlanInfo?
    @State private var todayLoaded = false
    @Kept("today.left_out") private var leftOutOpen = false
    /// The plan's groups opened past their first rows.
    @State private var openKinds: Set<String> = []
    /// The stock for the next weekly reset (`reset_stock`), loaded on its
    /// own beside today's plan.
    @State private var reset: ResetStockInfo?
    @State private var resetLoaded = false
    /// The professions still under 300 (`goal_choices`), loaded on their
    /// own: their panel shows only when there is one, with no gap left
    /// where it is not.
    @State private var professions: [GoalChoiceInfo] = []
    /// "More for today" opened (simple), the lines whose "Why?" is open (by
    /// key; the next move's with `next:` before it), every card shown.
    @Kept("today.more") private var moreOpen = false
    @State private var openWhy: Set<String> = []
    @Kept("today.all") private var allCards = false
    /// The goal from the presets is set (nil: not answered yet), a
    /// profession's goal is set, the form of the player's own goal was asked
    /// for, and the card just set, which moves over the plan with the page
    /// after it.
    @State private var goalSet: Bool?
    @State private var professionGoal = false
    @State private var otherAsked = false
    @State private var justSet: Start.TodayCard?
    /// How the plans went so far, in one line (`track_record`).
    @State private var record: TrackRecordInfo?
    /// The question about sharing results is due (`ShareResults.asks`).
    @State private var asksToShare = false

    var body: some View {
        if model.shownStage == .connect {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    ConnectCard()
                    PricesAlone()
                }
                .padding(Theme.page)
            }
        } else {
            dayPage
        }
    }

    /// The page of a player whose character the addon has read (and of the
    /// demo).
    private var dayPage: some View {
        ScrollViewReader { proxy in
            dayScroll
                .onChange(of: cards) { follow(proxy) }
                .onChange(of: justSet) { follow(proxy) }
        }
    }

    private func follow(_ proxy: ScrollViewProxy) {
        guard let c = justSet, let at = cards.firstIndex(of: c), let plan = cards.firstIndex(of: .plan), at < plan else { return }
        proxy.scrollTo(c)
        justSet = nil
    }

    /// The goals and the plan, in the order of the moment (`Start.todayCards`).
    private var cards: [Start.TodayCard] {
        Start.todayCards(goal: goalSet, other: otherSet, lines: today?.lines.count)
    }

    /// The goal of the player's own: gold by a day, or a profession at 300.
    private var otherSet: Bool {
        professionGoal || ((model.settings?.goalGold ?? 0) > 0 && (model.settings?.goalDeadline ?? 0) > 0)
    }

    @ViewBuilder
    private func card(_ c: Start.TodayCard) -> some View {
        switch c {
        case .goal:
            // The goal from nothing (ZeroGoalView.swift).
            ZeroGoalPanel(isSet: $goalSet, onSaved: { justSet = .goal }, onOther: otherSet ? nil : { otherAsked = true })
        case .other:
            if otherSet || otherAsked {
                GoalPanel(asked: otherAsked && !otherSet, onSaved: {
                    justSet = .other
                    // (Not gold, which the settings hold: a profession.)
                    if !otherSet { professionGoal = true }
                }, onClosed: { otherAsked = false })
            }
        case .plan:
            VStack(alignment: .leading, spacing: Theme.gap) {
                if model.simpleMode {
                    simplePlanPanel
                } else {
                    planPanel
                    if let t = today { dataQualityPanel(t.data) }
                }
            }
        }
    }

    private var dayScroll: some View {
        ScrollView {
            // The answer first: the next move, then the day's lines (cards
            // or every figure), then the rest of the day.
            VStack(alignment: .leading, spacing: Theme.gap) {
                header
                if model.addonReadyAt != nil, !model.demoMode { addonReadyNotice }
                nextMovePanel
                // Asked once, in the page (ShareResultsView.swift).
                if asksToShare { ShareCard { asksToShare = false } }
                ForEach(cards, id: \.self) { card($0) }
                if !professions.isEmpty { LevelProfessionPanel(choices: professions) }
                if model.simpleMode { moreForToday } else { restOfDay }
            }
            .padding(Theme.page)
        }
        .onAppear { restore() }
        .task(id: "\(model.revision)|\(model.market.house)") { await load() }
        // (Old prices are said on the next move: asked again as they age.)
        .task(id: "\(model.revision)|\(model.market.house)|\(oldHours(model.dashboard?.snapshotAt, now: Date()))") { await loadToday() }
        .task(id: "\(model.revision)|\(model.market.house)") { await loadReset() }
        .task(id: "\(model.revision)|\(model.market.house)") { await loadProfessions() }
        .task(id: model.revision) { await loadOther() }
        .task(id: "\(model.revision)|\(model.demoMode)") { asksToShare = await ShareResults.asks(model) }
    }

    /// The rest of the day: open on the advanced page, under one closed
    /// "More for today" on the simple one.
    @ViewBuilder
    private var restOfDay: some View {
        if let r = reset, !r.lines.isEmpty { resetPanel(r) }
        // What the character's own raid nights cost (RaidNightView.swift).
        RaidNightPanel()
        cyclePanel
        HStack(alignment: .top, spacing: Theme.gap) {
            dealsPanel
            stockPanel
        }
        recordLine
        // With the stock for the reset on the page the raid's card stays
        // off: its information is on Wealth › Overview. Until the stock is in,
        // neither shows.
        if resetLoaded, !showsReset, let e = events.first(where: { $0.kind == "raid" }) { eventPanel(e) }
    }

    /// The record in one line, its last words a link to it
    /// (Accounting).
    @ViewBuilder
    private var recordLine: some View {
        if let line = record?.todayLine, !line.isEmpty {
            let link = L("Apri il registro.", "Open the record.")
            if line.hasSuffix(link) {
                let head = String(line.dropLast(link.count)).trimmingCharacters(in: .whitespaces)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(head).foregroundStyle(Color.muted)
                    Button(link) { model.go(to: .accounting) }.buttonStyle(GoldLink())
                }
                .font(.acCaption)
                .padding(.horizontal, 4)
            } else {
                Text(line).font(.acCaption).foregroundStyle(Color.muted).padding(.horizontal, 4)
            }
        }
    }

    /// "More for today" (simple): one closed row; open, the rest of the
    /// day's blocks under it.
    private var moreForToday: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Disclosure(L("Altro per oggi", "More for today"),
                       summary: L("scorta per il reset, serata di raid, il tuo giro, occasioni, scorte", "stock for the reset, raid night, your cycle, bargains, stock"),
                       isOpen: $moreOpen)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            if moreOpen { restOfDay }
        }
    }

    /// The page's blocks loaded together (`load`).
    private struct Blocks {
        let stock: [StockAdviceInfo]?
        let deals: CapitalCore.TradingView?
        let events: [GameEventInfo]
        let gold: GoldTodayInfo?
    }

    /// Opened again: what the page showed when it was left, until the new
    /// answers are in, so a plan that takes a moment to work out does not
    /// start from an empty page every time.
    private func restore() {
        let key = model.answersKey
        if !todayLoaded, let t = model.keptAnswers["plan|" + key] as? TodayPlanInfo {
            today = t
            todayLoaded = true
        }
        if !resetLoaded, let r = model.keptAnswers["reset|" + key] as? ResetStockInfo {
            reset = r
            resetLoaded = true
        }
        if !loaded, let b = model.keptAnswers["blocks|" + key] as? Blocks {
            stock = b.stock
            deals = b.deals
            events = b.events
            gold = b.gold
            loaded = true
        }
        if professions.isEmpty, let p = model.keptAnswers["professions|" + key] as? [GoalChoiceInfo] { professions = p }
        if goalSet == nil { goalSet = model.keptAnswers["goalSet|" + key] as? Bool }
    }

    /// Whether a profession's goal is set (one that cannot be read has its
    /// card, which says so), and the record's line.
    private func loadOther() async {
        let plan = await model.quietCall { try $0.goalPlan() }
        guard !Task.isCancelled else { return }
        if let plan { professionGoal = plan != nil } else { professionGoal = true }
        record = await model.quietCall { try $0.trackRecord() }
    }

    /// The stock for the reset, on its own: the panel shows once it is in.
    private func loadReset() async {
        let market = model.market
        let key = model.answersKey
        reset = await model.quietCall { try $0.resetStock(market: market) }
        resetLoaded = true
        if let reset { model.keepAnswer("reset|" + key, reset) }
    }

    /// The professions still under 300, the first four, for their panel.
    private func loadProfessions() async {
        let key = model.answersKey
        let all = await model.quietCall { try $0.goalChoices() } ?? []
        professions = Array(all.filter { $0.kind == "profession" }.prefix(4))
        // Left before the end: what is missing is not an answer.
        if !Task.isCancelled { model.keepAnswer("professions|" + key, professions) }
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
        let key = model.answersKey
        // (Try again: working, no longer failed.)
        if today == nil { todayLoaded = false }
        let answer = await model.quietCall { try $0.todayPlan(market: market, characterId: character) }
        guard !Task.isCancelled else { return }
        todayLoaded = true
        // After a failure the plan on the page stays.
        if let answer {
            today = answer
            model.keepAnswer("plan|" + key, answer)
        }
    }

    /// A move skipped, an item never offered or allowed again: the plan
    /// without it, here and in the file the game reads.
    private func decide(_ choice: @escaping (AzerothEngine) throws -> Void) async {
        guard await model.call(choice) != nil else { return }
        model.exportSoon()
        await loadToday()
    }

    private func load() async {
        let market = model.market
        let key = model.answersKey
        let dayStart = Int64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        if stock == nil || deals == nil { loaded = false }
        // After a failure what the page shows stays.
        let advice = await model.quietCall { try $0.stockAdvice(market: market) }
        stock = advice ?? stock
        let bargains = await model.quietCall { try $0.trading(market: market, budget: nil) }
        deals = bargains ?? deals
        events = await model.quietCall { try $0.upcomingEvents(market: market) } ?? []
        gold = await model.quietCall { try $0.goldToday(dayStart: dayStart) }
        guard !Task.isCancelled else { return }
        loaded = true
        model.keepAnswer("blocks|" + key, Blocks(stock: stock, deals: deals, events: events, gold: gold))
    }

    // ---------------------------------------------------- level of detail

    /// The top of the page: the data's quality in one line on the simple
    /// page (its panel is on the advanced one) and the switch between the
    /// two levels of detail. The demo says itself in the app's banner.
    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            if model.simpleMode, let d = today?.data { dataQualityLine(d) }
            Spacer(minLength: 8)
            Text(L("Dettaglio", "Detail")).font(.acCaption).foregroundStyle(Color.muted)
            Picker("", selection: Binding(get: { model.simpleMode ? "simple" : "advanced" }, set: { model.setDetailMode($0) })) {
                Text(L("Semplice", "Simple")).tag("simple")
                Text(L("Avanzato", "Advanced")).tag("advanced")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(L("Quanto mostrare: le schede semplici o ogni cifra", "How much to show: the simple cards or every figure"))
        }
    }

    /// Fresh prices and today's plan written for the addon: one calm line
    /// on what loads them in game, until the game has read them (its next
    /// save) or the player hides it. The Windows app's AddonReadyNotice.
    private var addonReadyNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "paperplane.fill").foregroundStyle(Color.gold)
            Text(L("Il piano di oggi e i prezzi nuovi sono pronti per il gioco: scrivi /reload in gioco (o entra con un personaggio) per caricarli.",
                   "Today's plan and fresh prices are ready for the game: type /reload in game (or log in) to load them."))
                .font(.acCallout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(L("Capito", "Got it")) { model.addonReadyAt = nil }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gold.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1))
    }

    /// The data's word as the page says it, and its colour.
    static func dataWord(_ word: String) -> (text: String, color: Color) {
        switch word {
        case "good": return (L("Buona", "Good"), .profit)
        case "poor": return (L("Scarsa", "Poor"), .loss)
        default: return (L("Discreta", "Fair"), .caution)
        }
    }

    /// A line's word of trust as the page says it, and its colour.
    static func trustWord(_ word: String) -> (text: String, color: Color) {
        switch word {
        case "high": return (L("Alta", "High"), .profit)
        case "low": return (L("Bassa", "Low"), .loss)
        default: return (L("Media", "Medium"), .caution)
        }
    }

    /// Where the sales a day come from, in a few words.
    static func salesShort(_ d: DataQualityInfo) -> String {
        switch d.salesSource {
        case "demo": return L("vendite dimostrative", "demo sales")
        case "region": return L("vendite: stima della regione", "sales: the region's estimate")
        default: return Lf("vendite misurate {days_observed}/7 giorni", "sales measured {days_observed}/7 days", ["days_observed": "\(d.daysObserved)"])
        }
    }

    /// How the data's word is decided, then (with the data) why and the
    /// sources: behind the "?".
    static func dataHelp(_ d: DataQualityInfo?) -> String {
        var parts = [L("Buona: prezzi di questa casa di al massimo 3 ore, vendite misurate qui in almeno 5 degli ultimi 7 giorni (un giorno conta con 12 ore osservate) e il tuo personaggio letto dall'addon negli ultimi 3 giorni. Scarsa: nessun prezzo, o prezzi di più di un giorno. Discreta: il resto.",
                       "Good: this house's prices at most 3 hours old, sales measured here on 5 of the last 7 days or more (a day counts with 12 hours observed) and your character read by the addon in the last 3 days. Poor: no prices, or prices over a day old. Fair: the rest.")]
        if let d {
            parts.append(d.reasons.map { $0.prefix(1).uppercased() + String($0.dropFirst()) }.joined(separator: ". ") + ".")
            parts.append(d.sources.map { $0 + "." }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    /// The data's quality in one line: its word, the prices' age, where the
    /// sales come from; the rest behind its "?".
    private func dataQualityLine(_ d: DataQualityInfo) -> some View {
        let w = Self.dataWord(d.word)
        let updated = d.updatedAt.map { Lf("aggiornati {age}", "updated {age}", ["age": "\(Fmt.age($0))"]) } ?? L("nessun prezzo", "no prices")
        return HStack(spacing: 6) {
            Circle().fill(w.color).frame(width: 8, height: 8)
            (Text(L("Dati: ", "Data: ")) + Text(w.text).fontWeight(.semibold).foregroundStyle(w.color) + Text(verbatim: " · " + updated + " · " + Self.salesShort(d)))
                .font(.acCaption)
                .foregroundStyle(Color.muted)
                .lineLimit(1)
            HelpTip(Self.dataHelp(d), label: L("Qualità dei dati", "Data quality"))
        }
    }

    /// The data under the plan in full (advanced): the word and why, the
    /// market, the prices' age, the days measured, the sales a day, every
    /// source.
    private func dataQualityPanel(_ d: DataQualityInfo) -> some View {
        let w = Self.dataWord(d.word)
        let days = Fmt.int(Int(max(0, d.historyDays.isFinite ? d.historyDays : 0)))
        var updated = L("mai", "never")
        var updatedHelp = ""
        if let at = d.updatedAt {
            updated = Fmt.age(at)
            updatedHelp = Fmt.date(at)
        }
        var sales = L("sconosciute", "unknown")
        if let v = d.salesPerDay { sales = Fmt.sales(v) }
        let salesHelp = d.salesText ?? L("Nessuna riga del piano ha vendite al giorno note qui.", "No line of the plan has known sales a day here.")
        let daysHelp = L("Giorni degli ultimi 7 con le vendite di questa casa misurate (almeno 12 ore).", "Days of the last 7 with this house's sales measured (12 hours at least).")
        let figures: [(label: String, value: String, help: String)] = [
            (label: L("Mercato", "Market"), value: d.market, help: ""),
            (label: L("Ultimo aggiornamento", "Last update"), value: updated, help: updatedHelp),
            (label: L("Giorni osservati", "Days observed"), value: "\(d.daysObserved)/7", help: daysHelp),
            (label: L("Prezzi salvati", "Saved prices"), value: Lf("{history_days} giorni", "{history_days} days", ["history_days": "\(days)"]), help: ""),
            (label: L("Vendite al giorno", "Sales a day"), value: sales, help: salesHelp),
        ]
        return Panel(title: L("Qualità dei dati", "Data quality"), help: Self.dataHelp(nil), helpLabel: L("Come si decide", "How it is decided")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(w.text).font(.acTitle3.weight(.semibold)).foregroundStyle(w.color)
                    Text(d.reasons.joined(separator: "; ")).font(.acCaption).foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                WrapRow(spacing: 12) {
                    ForEach(Array(figures.enumerated()), id: \.offset) { _, f in
                        (Text(f.label).foregroundStyle(Color.faint) + Text(verbatim: " " + f.value))
                            .lineLimit(1)
                            .help(f.help)
                    }
                }
                .font(.acCaption)
                .foregroundStyle(Color.muted)
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(d.sources, id: \.self) { source in Text(source) }
                }
                .font(.acCaption)
                .foregroundStyle(Color.faint)
                .textSelection(.enabled)
            }
        }
    }

    /// What the simple cards say, behind the panel's "?".
    static var simpleHelp: String {
        [
            L("Ogni scheda è una riga del piano di oggi: il consiglio, quanto oro impegna, il profitto stimato (netto, dopo il taglio della casa d'aste) e in quanto tempo si vende. «circa» vuol dire una stima iniziale, ancora senza fascia.",
              "Each card is a line of today's plan: the advice, the gold it ties up, the estimated profit (net, after the auction house cut) and how long it takes to sell. «about» means a first estimate, with no range yet."),
            L("Affidabilità: Alta quando la fascia è misurata sui prezzi di questa casa su almeno 30 casi, perde al massimo 1 volta su 10 e i giorni per vendere sono noti; Bassa con un segnale da controllare, una stima che qui non si può fare o una fascia che perde 3 volte su 10 o più; Media il resto (una stima iniziale, pochi casi, giorni sconosciuti).",
              "Reliability: High when the range is measured on this house's prices on 30 cases or more, loses at most 1 time in 10 and the days to sell are known; Low with a sign to check, an estimate that cannot be made here or a range that loses 3 times in 10 or more; Medium the rest (a first estimate, few cases, days unknown)."),
            L("Ogni cifra, la fascia e il resto: Dettaglio › Avanzato, in alto.", "Every figure, the range and the rest: Detail › Advanced, at the top."),
        ].joined(separator: "\n\n")
    }

    /// "What to do today" (simple): the day's gain without its range, then
    /// the plan's lines as plain cards, the best first: five, the rest
    /// behind "Show all".
    private var simplePlanPanel: some View {
        Panel(title: L("Cosa fare oggi", "What to do today"), help: Self.simpleHelp, helpLabel: L("Come leggere le schede", "How to read the cards"), trailing: AnyView(
            Button(L("Apri il piano", "Open the plan")) { model.openProduction("planner") }.buttonStyle(GoldLink())
        )) {
            if let t = today, planKnown(t) {
                simplePlan(t)
            } else {
                ListGap(answered: false, failed: today == nil && todayLoaded, line: true, retry: { await loadToday() }) { EmptyView() }
            }
        }
    }

    private func simplePlan(_ t: TodayPlanInfo) -> some View {
        let empty = t.lines.isEmpty
        let missing = empty && dataMissing(t)
        let who: String? = t.character.map { Lf("per {character}", "for {character}", ["character": "\($0)"]) }
        let meta = [who, empty ? nil : pace(t)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let sorted = t.lines.sorted { Self.lineValue($0) > Self.lineValue($1) }
        let shown = allCards ? sorted : Array(sorted.prefix(Self.shownRows))
        let value = Fmt.median(t.outcome, fallback: t.outcome.mean)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    if !missing {
                        Text(L("Guadagno previsto oggi", "Expected gain today")).font(.acCaption.weight(.medium)).foregroundStyle(Color.muted)
                    }
                    Text(missing ? L("Ancora nessun piano", "No plan yet") : empty ? t.headline : Fmt.aboutAmount(value))
                        .font(.acTitle2.weight(.semibold)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !meta.isEmpty {
                        Text(meta).font(.acCaption).foregroundStyle(Color.muted)
                    }
                }
                Spacer(minLength: 8)
                goldTodayFigure
            }
            if empty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(emptyPlanText(t)).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                    if model.dashboard?.quoteCount == 0 {
                        Button(L("Aggiorna", "Refresh")) { Task { await model.refresh(force: true) } }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, l in
                        planCard(l)
                    }
                    if sorted.count > Self.shownRows {
                        Button(allCards ? L("Mostra meno", "Show fewer") : Lf("Mostra tutte ({sorted})", "Show all ({sorted})", ["sorted": "\(sorted.count)"])) {
                            withAnimation(.easeOut(duration: 0.15)) { allCards.toggle() }
                        }
                        .buttonStyle(GoldLink())
                        .font(.acCallout)
                    }
                }
            }
            if let c = t.concentration {
                Label(c, systemImage: "exclamationmark.triangle").font(.acCaption).foregroundStyle(Color.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// What a line adds without a range, said to be a first estimate when
    /// it is one: `+87s`, `circa +9g` / `about +9g`.
    static func profitWords(_ l: PlanLineInfo) -> String {
        if Fmt.hasBand(l.outcome), let mid = l.outcome.p50 { return Fmt.compactCoins(mid, signed: true) }
        let mean = Fmt.compactCoins(l.outcome.mean, signed: true)
        return Lf("circa {band}", "about {band}", ["band": "\(mean)"])
    }

    /// One answer of a card: its label small, its value under it.
    private func answer<V: View>(_ label: String, minWidth: CGFloat, help: String = "", @ViewBuilder value: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.acCaption).foregroundStyle(Color.faint)
            value().font(.acCallout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: minWidth, maxWidth: .infinity, alignment: .topLeading)
        .help(help)
    }

    /// A card of the simple page: the item (a click opens its page), the
    /// four answers (advice, cost, estimated profit, selling time), how far
    /// to trust it (a line to check says what to check); the explanation
    /// behind "Why?". How fresh the data are is at the page's top.
    private func planCard(_ l: PlanLineInfo) -> some View {
        let trust = Self.trustWord(l.reliability)
        let cost = l.gold > 0 ? Fmt.coins(l.gold)
            : l.kind == "sell" ? L("niente: la merce è già tua", "nothing: the goods are yours") : L("niente: i materiali li hai già", "nothing: you have the materials")
        let when = l.sellWhen.isEmpty ? L("Sconosciuto", "Unknown") : l.sellWhen.prefix(1).uppercased() + String(l.sellWhen.dropFirst())
        let value = Self.lineValue(l)
        var tags: [RowTag] = [Self.purposeOf(l.kind)]
        if !l.doubt.isEmpty { tags.append(RowTag(text: L("da controllare", "to check"), color: .caution)) }
        let doubt = l.doubtText
        let reason: Text = Text(verbatim: " — " + (doubt ?? l.reliabilityText)).foregroundStyle(doubt == nil ? Color.muted : Color.caution)
        let trustLine: Text = Text(L("Affidabilità: ", "Reliability: ")) + Text(trust.text).fontWeight(.semibold).foregroundStyle(trust.color) + reason
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ItemIcon(icon: nil, size: 18, fallback: Self.kindSymbol(l.kind))
                Button { open(l) } label: {
                    Text(verbatim: l.name).font(.acCallout.weight(.semibold)).lineLimit(1).truncationMode(.tail)
                }
                .buttonStyle(.plain)
                .disabled(l.itemId == 0)
                RowTags(tags: tags)
                Spacer(minLength: 8)
                whyButton(l.key)
            }
            HStack(alignment: .top, spacing: 16) {
                answer(L("Consiglio", "Advice"), minWidth: 200) { Text(l.advice) }
                    .layoutPriority(1)
                answer(L("Costo", "Cost"), minWidth: 110) { Text(cost) }
                answer(L("Profitto stimato", "Estimated profit"), minWidth: 110,
                       help: l.kind == "sell" ? L("Quello che la vendita aggiunge al prezzo del mercante.", "What the sale adds over a merchant's price.") : "") {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: Self.profitWords(l)).foregroundStyle(Color.signed(value))
                        // On its own line: beside a long amount it ran into the next answer.
                        if l.kind == "sell" { Text(L("sul mercante", "over a merchant")).font(.acCaption).foregroundStyle(Color.muted) }
                    }
                }
                answer(L("Tempo di vendita", "Selling time"), minWidth: 110, help: l.sellText ?? "") { Text(when) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if doubt != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.caution) }
                trustLine.fixedSize(horizontal: false, vertical: true)
            }
            .font(.acCaption)
            .foregroundStyle(Color.muted)
            .help(l.reliabilityText)
            if let held = l.heldText {
                Text(held).font(.acCaption).foregroundStyle(Color.muted).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if openWhy.contains(l.key) { whyPanel(l) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(l.doubt.isEmpty ? Color.hairline : Color.caution.opacity(0.45), lineWidth: 1))
    }

    /// The "Why?" of a line, a card or the next move (`key`), which opens
    /// its explanation in place.
    private func whyButton(_ key: String) -> some View {
        let isOpen = openWhy.contains(key)
        return Button(isOpen ? L("Chiudi", "Close") : L("Perché?", "Why?")) {
            withAnimation(.easeOut(duration: 0.15)) {
                if isOpen {
                    openWhy.remove(key)
                } else {
                    openWhy.insert(key)
                }
            }
        }
        .buttonStyle(GoldLink())
        .font(.acCaption)
        .accessibilityValue(isOpen ? L("aperto", "open") : L("chiuso", "closed"))
    }

    /// The panel behind a line's "Why?" (both levels): why it is advised,
    /// what it can earn, what would change the advice, how reliable the
    /// estimate is, how fresh the data are, in the engine's sentences.
    private func whyPanel(_ l: PlanLineInfo) -> some View {
        let x = l.explain
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 18) {
                whyPart(L("Perché te la consiglio?", "Why do you advise it?"), x.why)
                whyPart(L("Quanto posso guadagnare?", "How much can I earn?"), x.earn)
            }
            if !x.change.isEmpty {
                whyPart(L("Cosa cambierebbe il consiglio?", "What would change this advice?"), x.change)
            }
            HStack(alignment: .top, spacing: 18) {
                whyPart(L("Quanto è affidabile la stima?", "How reliable is the estimate?"), x.reliable)
                whyPart(L("Quanto sono freschi i dati?", "How fresh are the data?"), x.fresh)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1))
        .textSelection(.enabled)
    }

    private func whyPart(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.acCaption.weight(.semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // ----------------------------------------------------------- next move

    /// A setup step as the next move: what, why, where, and its button.
    private struct SetupMove {
        let what: String
        let why: String
        let place: String
        let buttonTitle: String
        let run: () -> Void
    }

    /// The setup step still to do (`Start.setupNeed`), as the next move:
    /// none while the engine has not answered, and never the prices while
    /// they are being downloaded.
    private var setupMove: SetupMove? {
        guard let need = Start.setupNeed(model.startFacts) else { return nil }
        let what = Self.needTitle(need)
        switch need {
        case .prices:
            return SetupMove(what: what,
                             why: L("Senza prezzi il piano non sa cosa rende.", "Without prices the plan cannot tell what pays."),
                             place: L("qui nell'app: Aggiorna (⌘R)", "here in the app: Refresh (⌘R)"),
                             buttonTitle: L("Aggiorna", "Refresh"),
                             run: { Task { await model.refresh(force: true) } })
        case .addon:
            return SetupMove(what: what,
                             why: L("L'addon legge oro, borse, banca e ricette dei tuoi personaggi.", "The addon reads your characters' gold, bags, bank and recipes."),
                             place: L("qui nell'app; poi in gioco attivalo in AddOns nella schermata dei personaggi", "here in the app; then enable it under AddOns on the character screen"),
                             buttonTitle: L("Installa", "Install"),
                             run: { Task { await model.connectGame() } })
        // An old addon the app could not replace by itself is updated, not
        // installed.
        case .update:
            return SetupMove(what: what,
                             why: model.addonStatus == "outdated"
                                 ? L("Quello nel gioco è più vecchio di quello dell'app.", "The one in the game is older than the app's.")
                                 : L("Manca il catalogo del mondo: aggiorna l'addon.", "The world catalogue is missing: update the addon."),
                             place: L("qui nell'app", "here in the app"),
                             buttonTitle: L("Aggiorna", "Update"),
                             run: { Task { await model.connectGame() } })
        case .folder:
            return SetupMove(what: what,
                             why: L("Non è più dov'era: finché manca, oro e borse restano quelli dell'ultima lettura.", "It is no longer where it was: until it is back, gold and bags stay those of the last read."),
                             place: L("collega il disco del gioco, o scegli di nuovo la cartella qui nell'app", "connect the game's disk, or choose the folder again here in the app"),
                             buttonTitle: L("Scegli la cartella…", "Choose the folder…"),
                             run: { model.chooseGameFolder() })
        }
    }

    /// A setup step in the player's words (the menu bar says the same).
    static func needTitle(_ need: Start.Need) -> String {
        switch need {
        case .prices: return L("Scarica i prezzi del mercato", "Download the market prices")
        case .addon: return L("Installa l'addon", "Install the addon")
        case .update: return L("Aggiorna l'addon", "Update the addon")
        case .folder: return L("Ritrova la cartella del gioco", "Find the game's folder")
        }
    }

    /// The engine's next step (the one the game's guide shows first), when
    /// some line of the plan has no sign of doubt.
    static func nextLine(_ t: TodayPlanInfo?) -> PlanLineInfo? {
        guard let t, let next = t.next, Int(next) < t.lines.count else { return nil }
        return t.lines[Int(next)]
    }

    /// What the next move says when no line is one: every line has a sign to
    /// check, or the player skipped the others (`nextWhy` says which).
    static func noMove(_ t: TodayPlanInfo) -> String {
        t.lines.allSatisfy { !$0.doubt.isEmpty }
            ? L("Oggi nessuna mossa senza dubbi", "No move without doubts today")
            : L("Nessun'altra mossa per oggi", "No other move for today")
    }

    /// What a line of the plan adds to the day: its median, else its mean.
    static func lineValue(_ l: PlanLineInfo) -> Int64 {
        Fmt.median(l.outcome, fallback: l.outcome.mean)
    }

    /// What a line asks to do, in one imperative sentence (the engine's
    /// words, `nextText`, for the line it ranks first).
    static func moveWhat(_ l: PlanLineInfo) -> String {
        let n = "\(Fmt.int(l.quantity))× \(l.name)"
        switch l.kind {
        case "craft":
            return l.gold > 0 ? Lf("Compra i materiali e crea {n}", "Buy the materials and craft {n}", ["n": "\(n)"]) : Lf("Crea {n}", "Craft {n}", ["n": "\(n)"])
        case "cooldown":
            return l.gold > 0 ? Lf("Compra i materiali e crea {n} (cooldown pronto)", "Buy the materials and craft {n} (cooldown ready)", ["n": "\(n)"]) : Lf("Crea {n} (cooldown pronto)", "Craft {n} (cooldown ready)", ["n": "\(n)"])
        case "flip": return Lf("Compra {n} e rimettili all'asta", "Buy {n} and post them again", ["n": "\(n)"])
        case "resale": return Lf("Compra {n} dal mercante e rivendili all'asta", "Buy {n} from the merchant and sell them at auction", ["n": "\(n)"])
        case "disenchant": return Lf("Compra {n} all'asta e disincantali", "Buy {n} at auction and disenchant them", ["n": "\(n)"])
        case "carry": return Lf("Compra {n} e rivendili nell'altra casa d'aste", "Buy {n} and sell them at the other auction house", ["n": "\(n)"])
        default: return Lf("Vendi {n}", "Sell {n}", ["n": "\(n)"])
        }
    }

    /// Where in the game a line is done: the game's own windows, as the
    /// addon marks them.
    static func moveWhere(_ l: PlanLineInfo) -> String {
        let strip = L("casa d'aste, riga «Da comprare» sopra la ricerca (quantità già scritta)", "auction house, «To buy» row over the search (quantity written)")
        switch l.kind {
        case "craft", "cooldown":
            let place = l.gold > 0
                ? strip + "; " + L("poi la finestra della professione, quantità già scritta", "then the profession window, quantity written")
                : L("finestra della professione: la ricetta è segnata in oro, la quantità già scritta", "the profession window: the recipe is marked in gold, the quantity written")
            return l.outlet == "disenchant" ? place + "; " + L("poi Disincanta dalle borse e metti all'asta polveri, essenze e frammenti", "then Disenchant from the bags and post the dust, essences and shards") : place
        case "flip": return strip + "; " + L("poi rimettili all'asta col prezzo già scritto", "then post them again, price written")
        case "resale": return L("il mercante (Commercio › Occasioni › Dal mercante all'asta); poi la casa d'aste, prezzo già scritto", "the merchant (Trade › Bargains › Merchant to auction); then the auction house, price written")
        case "disenchant": return strip + "; " + L("poi Disincanta dalle borse e metti all'asta polveri, essenze e frammenti", "then Disenchant from the bags and post the dust, essences and shards")
        case "carry": return strip + "; " + L("poi l'altra casa d'aste (Mercato › Tra mercati)", "then the other auction house (Market › Cross-market)")
        default: return L("casa d'aste: angolo d'oro nelle borse, clic destro, prezzo già scritto", "auction house: gold corner in the bags, right-click, price written")
        }
    }

    /// A plan line's own page: a craft its recipe in Professions › Plan,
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
        let setup = setupMove
        // When every line carries a sign of doubt, or the player skipped the
        // others, there is none: the card says which, and the plan below
        // stays as it is.
        let lines = today?.lines ?? []
        let top = Self.nextLine(today)
        let what = today?.nextText ?? top.map(Self.moveWhat) ?? ""
        let none = setup == nil && top == nil && !lines.isEmpty
        // (With nothing left to do, what is never offered can still be
        // allowed again.)
        let onlyExcluded = setup == nil && top == nil && !none && !(today?.excluded.isEmpty ?? true)
        if setup != nil || top != nil || none || onlyExcluded {
            Panel(title: L("Prossima mossa", "Next move"), help: GameHowTo.text, helpLabel: GameHowTo.title) {
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 5) {
                        if let m = setup {
                            Text(m.what).font(.acTitle3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                            Text(m.why).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                            (Text(L("Dove: ", "Where: ")).fontWeight(.semibold) + Text(m.place)).font(.acCaption).foregroundStyle(Color.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(m.buttonTitle) { m.run() }.buttonStyle(.borderedProminent)
                        } else if none, let t = today {
                            Text(Self.noMove(t)).font(.acTitle3.weight(.semibold))
                            if let why = t.nextWhy {
                                Text(why).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                            }
                        } else if onlyExcluded {
                            Text(L("Nessuna mossa adesso", "No move right now")).font(.acTitle3.weight(.semibold))
                        } else if let l = top, let t = today {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Button { open(l) } label: {
                                    Text(what).font(.acTitle3.weight(.semibold)).multilineTextAlignment(.leading)
                                }
                                .buttonStyle(.plain)
                                .fixedSize(horizontal: false, vertical: true)
                                RowTags(tags: [Self.purposeOf(l.kind)])
                            }
                            if let why = t.nextWhy {
                                Text(why).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                            }
                            if let held = l.heldText, l.heldBy == nil {
                                Text(held).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                            }
                            if let facts = t.nextFacts {
                                Text(facts).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                            }
                            if let note = l.essenceNote {
                                Text(note).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                            }
                            if let last = l.lastTime {
                                Text(last).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                            }
                            let value = Self.lineValue(l)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(l.kind == "sell" ? L("In più rispetto al mercante:", "Over a merchant's price:") : L("Guadagno previsto:", "Expected gain:"))
                                    .font(.acCaption).foregroundStyle(Color.muted)
                                Text(Fmt.aboutAmount(value, signed: true)).font(.acCallout.weight(.semibold).monospacedDigit()).foregroundStyle(Color.signed(value))
                            }
                            (Text(L("Dove: ", "Where: ")).fontWeight(.semibold) + Text(Self.moveWhere(l))).font(.acCaption).foregroundStyle(Color.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            // A move the player does not want: skipped for
                            // today, or its item never offered again.
                            HStack(spacing: 8) {
                                Button(L("Salta per oggi", "Skip for today")) {
                                    Task { await decide { try $0.skipMove(key: l.key) } }
                                }
                                if l.itemId > 0 {
                                    Button(L("Mai questo oggetto", "Never this item")) {
                                        Task { await decide { try $0.setItemExcluded(itemId: l.itemId, excluded: true) } }
                                    }
                                }
                                whyButton("next:" + l.key)
                            }
                            .controlSize(.small)
                            .padding(.top, 2)
                            if openWhy.contains("next:" + l.key) { whyPanel(l) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if setup == nil { timeChoice }
                }
                if let excluded = today?.excluded, !excluded.isEmpty {
                    HStack(spacing: 6) {
                        Text(L("Mai proposti:", "Never offered:")).foregroundStyle(Color.muted)
                        ForEach(excluded, id: \.itemId) { x in
                            Text(x.name)
                            Button(L("consenti di nuovo", "allow again")) {
                                Task { await decide { try $0.setItemExcluded(itemId: x.itemId, excluded: false) } }
                            }
                            .buttonStyle(.link)
                        }
                    }
                    .font(.acCaption)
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
                Text(L("Quanto tempo hai oggi?", "How much time do you have today?")).font(.acCaption.weight(.medium)).foregroundStyle(Color.muted)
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
                        ? Lf("Circa {limit} minuti, misurati sulle tue sessioni.", "About {limit} minutes, measured on your sessions.", ["limit": "\(n)"])
                        : Lf("Circa {limit} minuti: una stima, finché l'addon non ha misurato una settimana di gioco.", "About {limit} minutes: an estimate until the addon has measured a week of play.", ["limit": "\(n)"]))
                        .font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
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
                    step(1, L("Compra", "Buy"), Self.buyText(t.lines), Self.buyWhere(t.lines))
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
            if let t = today, planKnown(t) {
                todayPlan(t)
            } else {
                ListGap(answered: false, failed: today == nil && todayLoaded, line: true, retry: { await loadToday() }) { EmptyView() }
            }
        }
    }

    /// An empty plan waits for the engine's answer on the prices before the
    /// page says why it is empty.
    private func planKnown(_ t: TodayPlanInfo) -> Bool {
        !t.lines.isEmpty || model.dashboard != nil
    }

    /// Prices or the character missing: the plan cannot be made yet (not
    /// "nothing to do").
    private func dataMissing(_ t: TodayPlanInfo) -> Bool {
        model.dashboard?.quoteCount == 0 || t.character == nil
    }

    /// The sentence an empty plan shows: what is missing and where to go,
    /// else that nothing earns enough today.
    private func emptyPlanText(_ t: TodayPlanInfo) -> String {
        let why: String = t.evidenceText.isEmpty ? "" : t.evidenceText.prefix(1).uppercased() + String(t.evidenceText.dropFirst()) + "."
        if !dataMissing(t) {
            return (why + " " + L("Guarda le occasioni e le tue scorte qui sotto.", "Look at the bargains and your stock below.")).trimmingCharacters(in: .whitespaces)
        }
        return why
    }

    private func todayPlan(_ t: TodayPlanInfo) -> some View {
        let empty = t.lines.isEmpty
        let missing = empty && dataMissing(t)
        // For whom, and the gold an hour or the counts, on one small line.
        let who: String? = t.character.map { Lf("per {character}", "for {character}", ["character": "\($0)"]) }
        let howLong: String? = empty ? nil : pace(t)
        let meta = [who, howLong].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    if !missing {
                        Text(L("Guadagno previsto oggi", "Expected gain today")).font(.acCaption.weight(.medium)).foregroundStyle(Color.muted)
                    }
                    Text(missing ? L("Ancora nessun piano", "No plan yet") : t.headline).font(.acTitle2.weight(.semibold)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !empty, !t.evidenceText.isEmpty {
                        Text(t.evidenceText).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    if !meta.isEmpty {
                        Text(meta).font(.acCaption).foregroundStyle(Color.muted)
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
                    Text(emptyPlanText(t)).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                    if model.dashboard?.quoteCount == 0 {
                        Button(L("Aggiorna", "Refresh")) { Task { await model.refresh(force: true) } }
                    }
                }
            } else {
                planLines(t.lines)
            }
            if let c = t.concentration {
                Label(c, systemImage: "exclamationmark.triangle").font(.acCaption).foregroundStyle(Color.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = t.riskNote {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(note).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    Button(L("Impostazioni › Strategia", "Settings › Strategy")) { model.openSettings(SettingsTab.strategy) }
                        .buttonStyle(GoldLink()).font(.acCaption).fixedSize()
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
            return Lf("circa {g} g l'ora", "about {g}g an hour", ["g": "\(g)"])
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
                    .font(.acSystem(size: 10.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(Color.muted)
                // A sale from stock counts what it adds over a merchant's
                // price: said once, on the group.
                if kind == "sell" {
                    Text(L("in più rispetto al mercante", "over a merchant's price")).font(.acCaption).foregroundStyle(Color.faint)
                }
                Spacer(minLength: 8)
                // Over the rows' figures, the bar's width to its right.
                Text(verbatim: Fmt.compactCoins(total, signed: true))
                    .font(.acCallout.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(Color.signed(total))
                    .padding(.trailing, RangeBar.width + 8)
                    .help(Lf("Il gruppo in tutto: {total}", "The group in all: {total}", ["total": "\(Fmt.signedCoins(total))"]))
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
                    .font(.acSystem(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text(open
                     ? L("Mostra meno", "Show fewer")
                     : Lf("+ altri {count} · {about_amount}", "+ {count} more · {about_amount}", ["count": "\(count)", "about_amount": "\(Fmt.aboutAmount(total))"]))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.acCallout)
            .foregroundStyle(Color.gold)
            .padding(.leading, 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? L("aperto", "open") : L("chiuso", "closed"))
    }

    /// Days to cash in words, as the Professions page's tag says the same batch's
    /// days (`in giornata`, `oltre 1 giorno`, `~2 giorni`); unknown, said so.
    private static func cashWords(_ days: Double?) -> String {
        Fmt.sellDaysTag(days)?.text ?? L("sconosciuto", "unknown")
    }

    /// The chance of a loss with the band; without one, said so.
    private static func lossWords(_ o: OutcomeInfo) -> String {
        guard Fmt.hasBand(o), let n = o.lossTenths else { return L("senza fascia", "no range") }
        if n == 0 { return L("meno di 1 volta su 10", "less than once in 10") }
        if n >= 10 { return L("più di 9 volte su 10", "more than 9 times in 10") }
        return n == 1 ? L("1 volta su 10", "1 time in 10") : Lf("{n} volte su 10", "{n} times in 10", ["n": "\(n)"])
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
        if l.outlet == "disenchant" { tags.append(RowTag(text: L("da disincantare", "to disenchant"), color: .muted)) }
        if l.kind != "cooldown", let cut = Fmt.limitTag(stop: l.stop, limit: l.limit) { tags.append(cut) }
        // A sign that the line may be wrong in the game: never the next
        // move; its words in the tooltip.
        if !l.doubt.isEmpty { tags.append(RowTag(text: L("da controllare", "to check"), color: .caution)) }
        let doubt = l.doubtText.map { Lf("Da controllare: {doubt_text}.", "To check: {doubt_text}.", ["doubt_text": "\($0)"]) } ?? ""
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
                        .font(.acCallout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    RowTags(tags: tags)
                    Spacer(minLength: 8)
                    OutcomeText(outcome: l.outcome, fallback: l.outcome.mean, loss: true, scale: scale, tip: tip)
                        .font(.acCallout)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(l.itemId == 0)
            .help(tip)
            WrapRow(spacing: 12) {
                ForEach(Array(Self.lineFigures(l).enumerated()), id: \.offset) { _, f in
                    (Text(f.label).foregroundStyle(Color.faint) + Text(verbatim: " " + f.value))
                        .lineLimit(1)
                        .help(f.help)
                }
            }
            .font(.acCaption)
            .foregroundStyle(Color.muted)
            .padding(.leading, 26)
            // The figures an experienced player asks for, and the "Why?".
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                WrapRow(spacing: 12) {
                    ForEach(Array(Self.advancedFigures(l).enumerated()), id: \.offset) { _, f in
                        (Text(f.label).foregroundStyle(Color.faint) + Text(verbatim: " ") + Text(verbatim: f.value).foregroundStyle(f.color ?? Color.muted))
                            .lineLimit(1)
                            .help(f.help)
                    }
                }
                Spacer(minLength: 8)
                whyButton(l.key)
            }
            .font(.acCaption)
            .foregroundStyle(Color.muted)
            .padding(.leading, 26)
            // Who else holds what this line sells: one character cannot sell
            // another's.
            if let held = l.heldText {
                Text(held).font(.acCaption).foregroundStyle(Color.faint)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 26)
            }
            // Essences split or combined in the bags: what to do.
            if let note = l.essenceNote {
                Text(note).font(.acCaption).foregroundStyle(Color.faint)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 26)
            }
            // How the last advice of this item went, from the player's own records.
            if let last = l.lastTime {
                Text(last).font(.acCaption).foregroundStyle(Color.faint)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 26)
            }
            if openWhy.contains(l.key) {
                whyPanel(l).padding(.leading, 26).padding(.vertical, 4)
            }
        }
    }

    /// The figures an experienced player asks for, when the engine has
    /// them: how far to trust the line, its range, the return on the gold
    /// tied up, the sales a day and the units on sale here, the chance a
    /// day's listing sells it out. Unknown is said so, why on hover; never
    /// a figure made up.
    static func advancedFigures(_ l: PlanLineInfo) -> [(label: String, value: String, help: String, color: Color?)] {
        let unknown = L("sconosciuto", "unknown")
        let band = Fmt.hasBand(l.outcome)
        let trust = trustWord(l.reliability)
        var roi = L("n.d.", "n/a")
        if let r = l.roi, r.isFinite {
            // A first estimate: to the nearest ten, said to be one.
            roi = band ? Fmt.ratio(r) : "~" + Fmt.int(Int((r * 10).rounded()) * 10) + "%"
        }
        var range = L("senza fascia", "no range")
        if band, let lo = l.outcome.p10, let hi = l.outcome.p90 {
            range = Fmt.rangeCoins(lo, signed: true) + " – " + Fmt.rangeCoins(hi, signed: true)
        }
        var sells = unknown
        if let p = l.sell24h, p.isFinite {
            let n = Int((p * 10).rounded())
            sells = Lf("{n} su 10", "{n} in 10", ["n": "\(n)"])
        }
        var sold = unknown
        if let v = l.soldPerDay { sold = Fmt.sales(v) }
        var onSale = unknown
        if let n = l.onSale { onSale = Fmt.int(n) }
        let trustColor: Color? = trust.color
        let rangeHelp = band ? L("Otto casi su dieci cadono qui (P10–P90).", "Eight cases in ten fall here (P10–P90).") : l.evidenceText
        let roiHelp = l.roiWhy ?? L("Profitto stimato sull'oro impegnato.", "Estimated profit over the gold tied up.")
        let soldHelp = l.soldPerDayWhy ?? L("Unità vendute al giorno in questa casa.", "Units sold a day at this house.")
        let onSaleHelp = l.onSaleWhy ?? L("Unità in vendita adesso in questa casa.", "Units on sale now at this house.")
        let sellsHelp = l.sell24hWhy ?? L("Quante volte su 10 un'asta di 24 ore le vende tutte.", "How many times in 10 a 24-hour listing sells them all.")
        return [
            (label: L("Affidabilità", "Reliability"), value: trust.text, help: l.reliabilityText, color: trustColor),
            (label: L("Fascia", "Range"), value: range, help: rangeHelp, color: nil),
            (label: L("Resa", "ROI"), value: roi, help: roiHelp, color: nil),
            (label: L("Vendite/g", "Sales/day"), value: sold, help: soldHelp, color: nil),
            (label: L("In vendita", "On sale"), value: onSale, help: onSaleHelp, color: nil),
            (label: L("Vende in 24 h", "Sells in 24 h"), value: sells, help: sellsHelp, color: nil),
        ]
    }

    /// What the plan left out and why, closed until asked for.
    private func leftOut(_ items: [LeftOutInfo]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Disclosure(Lf("Lasciati fuori ({left_out})", "Left out ({left_out})", ["left_out": "\(items.count)"]), isOpen: $leftOutOpen)
                .font(.acCallout)
            if leftOutOpen {
                ForEach(Array(items.enumerated()), id: \.offset) { _, l in
                    Text(verbatim: "\(l.name) — \(l.why)").font(.acCaption).foregroundStyle(Color.muted)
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
            L("Sulla seconda riga: l'affidabilità, la fascia, la resa sull'oro impegnato, le vendite al giorno e le unità in vendita in questa casa, quante volte su 10 un'asta di 24 ore le vende tutte; «sconosciuto» quando i dati non lo dicono (il perché passandoci sopra). «Perché?» apre la spiegazione.",
              "On the second row: the reliability, the range, the return on the gold tied up, the sales a day and the units on sale at this house, how many times in 10 a 24-hour listing sells them all; «unknown» when the data do not say it (why on hover). «Why?» opens the explanation."),
        ]
        guard let t = info else { return parts[0] }
        if Fmt.hasBand(t.outcome) {
            parts.append(L("La fascia contiene otto casi su dieci, misurata sui prezzi di questa casa.",
                           "The range holds eight cases in ten, measured on this house's prices."))
        }
        if let g = t.goldWorth {
            parts.append(Lf("100 g in più oggi renderebbero circa {gold_worth}.", "100g more would bring about {gold_worth} today.", ["gold_worth": "\(Fmt.rangeCoins(g))"]))
        }
        if let h = t.hourWorth {
            parts.append(Lf("Un'ora in più renderebbe circa {hour_worth}.", "An hour more would bring about {hour_worth}.", ["hour_worth": "\(Fmt.rangeCoins(h))"]))
        }
        parts.append(Lf("Il piano spende {gold} dei {cash} che puoi spendere.", "The plan spends {gold} of the {cash} you can spend.", ["gold": "\(Fmt.coins(t.gold))", "cash": "\(Fmt.coins(t.cash))"]))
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
            Text(title).font(.acCaption).foregroundStyle(Color.muted)
            value.font(.acTitle3.monospacedDigit().weight(.semibold)).foregroundStyle(tint)
        }
    }

    /// A step: its title, the one line of data and where in the game; how
    /// to do it is behind "Come farlo in gioco".
    private func step(_ n: Int, _ title: String, _ text: String, _ place: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.acHeadline.monospacedDigit()).foregroundStyle(Color.gold)
                .frame(width: 26, height: 26).background(Color.gold.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.acHeadline)
                Text(text).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                Text(place).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A list of names in words: `a, b e altri 3` (never `e altri 1`: the
    /// last one is named).
    private static func listWords(_ names: [String], max: Int = 3) -> String {
        if names.count <= max + 1 { return names.joined(separator: ", ") }
        let rest = names.count - max
        return names.prefix(max).joined(separator: ", ") + Lf(" e altri {names}", " and {names} more", ["names": "\(rest)"])
    }

    /// A craft of the plan, one with a cooldown (a transmute) too.
    static func isCraft(_ l: PlanLineInfo) -> Bool { l.kind == "craft" || l.kind == "cooldown" }

    /// What today's plan buys: the materials of its crafts, the bargains and
    /// the trades between houses, and the gold it spends.
    static func buyText(_ lines: [PlanLineInfo]) -> String {
        let buys = lines.filter { (isCraft($0) && $0.gold > 0) || ["flip", "resale", "disenchant", "carry"].contains($0.kind) }
        if buys.isEmpty {
            return lines.contains(where: isCraft)
                ? L("Niente da comprare: i materiali li hai già.", "Nothing to buy: you already have the materials.")
                : L("Niente da comprare oggi.", "Nothing to buy today.")
        }
        let names: [String] = buys.map { l in
            let n = "\(Fmt.int(l.quantity))× \(l.name)"
            if isCraft(l) { return Lf("i materiali per {n}", "the materials for {n}", ["n": "\(n)"]) }
            return "\(n) (\(purposeOf(l.kind).text))"
        }
        let spend: Int64 = buys.reduce(0) { $0 + $1.gold }
        return listWords(names) + ". " + Lf("Spendi in tutto {spend}.", "You spend {spend} in all.", ["spend": "\(Fmt.coins(spend))"])
    }

    /// Where in the game: what is resold from a merchant is bought from the
    /// merchant, never on the auction house's «To buy» row.
    static func buyWhere(_ lines: [PlanLineInfo]) -> String {
        let strip = L("Casa d'aste: riga «Da comprare» sopra la ricerca.", "Auction house: «To buy» row over the search.")
        let merchant = L("Dal mercante: Commercio › Occasioni › Dal mercante all'asta dice quale.", "From the merchant: Trade › Bargains › Merchant to auction says which.")
        guard lines.contains(where: { $0.kind == "resale" }) else { return strip }
        let atAuction = lines.contains { $0.kind != "resale" && $0.kind != "sell" && $0.gold > 0 }
        return atAuction ? strip + " " + merchant : merchant
    }

    /// What today's plan crafts.
    static func craftText(_ lines: [PlanLineInfo]) -> String {
        let crafts = lines.filter(isCraft)
        if crafts.isEmpty { return L("Nessuna creazione oggi.", "No crafts today.") }
        return listWords(crafts.map { "\(Fmt.int($0.quantity))× \($0.name)" }) + "."
    }

    /// What today's plan sells here: the crafts' products, the bargains and
    /// the sales from stock (a trade sells at the other house).
    static func sellText(_ lines: [PlanLineInfo]) -> String {
        let here = lines.filter { $0.kind != "carry" }
        let away = lines.filter { $0.kind == "carry" }
        let names: [String] = here.map { l in
            if isCraft(l), l.outlet != "disenchant" { return Lf("{name} (dalle creazioni)", "{name} (from the crafts)", ["name": "\(l.name)"]) }
            if l.kind == "disenchant" || (isCraft(l) && l.outlet == "disenchant") {
                return Lf("quello che danno {quantity}× {name} disincantati", "what {quantity}× {name} give disenchanted", ["quantity": "\(Fmt.int(l.quantity))", "name": "\(l.name)"])
            }
            if let who = l.heldBy {
                return Lf("{quantity}× {name} (ce li ha {who})", "{quantity}× {name} ({who} has them)", ["quantity": "\(Fmt.int(l.quantity))", "name": "\(l.name)", "who": "\(who)"])
            }
            return "\(Fmt.int(l.quantity))× \(l.name)"
        }
        var s = names.isEmpty ? "" : listWords(names) + "."
        if !away.isEmpty {
            let other = listWords(away.map(\.name))
            s += (s.isEmpty ? "" : " ") + Lf("Nell'altra casa d'aste: {other}.", "At the other auction house: {other}.", ["other": "\(other)"])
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
                        .font(.acCaption.weight(.medium)).foregroundStyle(Color.muted)
                        .help(Fmt.glossary("reset"))
                    Text(r.amount).font(.acTitle2.weight(.semibold)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !r.evidenceText.isEmpty {
                        Text(r.evidenceText).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 6) {
                        Chip(text: Self.rhythmName(r.rhythm.state), color: r.rhythm.state == "on" ? Color.profit : Color.muted)
                            .help(r.rhythm.text)
                        Chip(text: Self.weekBandName(r.weekBand, days: r.bandDays), color: r.weekBand == "failed" ? Color.caution : Color.muted)
                    }
                    .padding(.top, 3)
                }
                resetLines(r.lines)
                if !r.riskText.isEmpty {
                    Text(r.riskText).font(.acCaption)
                        .foregroundStyle(Self.riskMatters(r) ? Color.caution : Color.muted)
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
            tags.append(RowTag(text: "\(Fmt.int(l.lots)) × \(Fmt.int(l.lotSize))", color: .muted))
        }
        if let hours = l.durationHours { tags.append(RowTag(text: "\(hours) h", color: .muted)) }
        if let day = l.bestWeekday, !day.isEmpty { tags.append(RowTag(text: day, color: .muted)) }
        let lots = l.lots > 0 ? Lf("{lots} lotti da {lot_size}. ", "{lots} batches of {lot_size}. ", ["lots": "\(Fmt.int(l.lots))", "lot_size": "\(Fmt.int(l.lotSize))"]) + Fmt.glossary("lotto") : ""
        let tip = ([l.name] + Fmt.outcomeTip(l.outcome, fallback: l.outcome.mean) + [l.why, l.riskText, lots])
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let craft = l.kind == "craft"
        let quantity = craft
            ? Lf("da fare {left}", "to make {left}", ["left": "\(Fmt.int(l.left))"])
            : Lf("da vendere {units}", "to sell {units}", ["units": "\(Fmt.int(l.units))"])
        return Button { model.openItem(l.itemId, name: l.name) } label: {
            HStack(spacing: 8) {
                ItemIcon(icon: nil, size: 18, fallback: Self.kindSymbol(l.kind))
                Text(verbatim: l.name)
                    .font(.acCallout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(verbatim: quantity)
                    .font(.acCallout).foregroundStyle(Color.muted)
                    .lineLimit(1).fixedSize()
                if craft, l.inToday > 0 {
                    Text(verbatim: Lf("+{in_today} oggi", "+{in_today} today", ["in_today": "\(Fmt.int(l.inToday))"]))
                        .font(.acCaption).foregroundStyle(Color.muted)
                        .lineLimit(1).fixedSize()
                }
                RowTags(tags: tags)
                Spacer(minLength: 8)
                OutcomeText(outcome: l.outcome, fallback: l.outcome.mean, loss: true, scale: scale, tip: tip, bar: !model.simpleMode)
                    .font(.acCallout)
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
        let range = Lf("fascia a {days} giorni", "{days}-day range", ["days": "\(days)"])
        switch state {
        case "passed": return range
        case "failed": return Lf("{range}: non passa", "{range}: fails its test", ["range": "\(range)"])
        default: return Lf("{range}: non misurata", "{range}: not measured", ["range": "\(range)"])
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
                ListGap(answered: deals != nil, failed: loaded, line: true, retry: { await load() }) {
                    EmptyLine(text: L("Nessuna occasione sicura adesso.", "No safe bargain right now."),
                              action: (title: L("Apri Occasioni", "Open Bargains"), run: { model.go(to: .trading) }))
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(vendor, id: \.itemId) { v in
                        dealLine(v.itemId, quantity: v.quantity, name: v.name, symbol: "cart",
                                 text: Lf("Compra {quantity} a non più di {max_unit} l'uno e vendili al mercante.", "Buy {quantity} at no more than {max_unit} each and sell them to a merchant.", ["quantity": "\(v.quantity)", "max_unit": "\(Fmt.coins(v.maxUnit))"]),
                                 profit: v.profit, outcome: nil, scale: scale)
                    }
                    ForEach(flips, id: \.itemId) { f in
                        dealLine(f.itemId, quantity: f.quantity, name: f.name, symbol: Self.kindSymbol("flip"),
                                 text: Lf("Compra {quantity} a {buy_unit} l'uno, rivendi a {sell_unit} l'uno.", "Buy {quantity} at {buy_unit} each, resell at {sell_unit} each.", ["quantity": "\(f.quantity)", "buy_unit": "\(Fmt.coins(f.buyUnit))", "sell_unit": "\(Fmt.coins(f.sellUnit))"]),
                                 profit: f.totalProfit, outcome: f.outcome, scale: scale)
                    }
                    ForEach(resales, id: \.itemId) { r in
                        dealLine(r.itemId, quantity: r.quantity, name: r.name, symbol: Self.kindSymbol("resale"),
                                 text: Lf("Compra {quantity} da {merchant} a {buy_unit} l'uno e rivendili all'asta: {net_unit} netti l'uno.", "Buy {quantity} from {merchant} at {buy_unit} each and sell them at auction: {net_unit} net each.", ["quantity": "\(r.quantity)", "merchant": "\(r.merchant)", "buy_unit": "\(Fmt.coins(r.buyUnit))", "net_unit": "\(Fmt.coins(r.netUnit))"]),
                                 profit: r.profit, outcome: nil, scale: scale)
                    }
                    ForEach(de, id: \.itemId) { d in
                        dealLine(d.itemId, quantity: d.quantity, name: d.name, symbol: Self.kindSymbol("disenchant"),
                                 text: Lf("Compra {quantity} a non più di {max_unit} l'uno e disincantali: in media {expected} l'uno.", "Buy {quantity} at no more than {max_unit} each and disenchant them: {expected} each on average.", ["quantity": "\(d.quantity)", "max_unit": "\(Fmt.coins(d.maxUnit))", "expected": "\(Fmt.coins(d.expected))"]),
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
                Text(verbatim: "\(Fmt.int(quantity))× \(name)").font(.acCallout.weight(.medium)).lineLimit(1)
                RowTags(tags: [Fmt.purpose("deal")])
                Spacer(minLength: 8)
                OutcomeText(outcome: outcome, fallback: profit, loss: true, scale: scale, tip: tip, bar: !model.simpleMode).font(.acCallout)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    // ---------------------------------------------------------------- stock

    private var stockPanel: some View {
        let useful = Array((stock ?? []).filter { $0.action != "keep" }.prefix(3))
        let scale = StockAdviceView.scale(useful)
        return Panel(title: L("Le tue scorte", "Your stock"), trailing: useful.isEmpty ? nil : AnyView(
            Button(L("Tutte", "All")) { model.openProduction("stock") }.buttonStyle(GoldLink())
        )) {
            if useful.isEmpty {
                ListGap(answered: stock != nil, failed: loaded, line: true, retry: { await load() }) {
                    EmptyLine(text: L("Niente da fare con quello che hai in borsa, banca e posta.", "Nothing to do with what is in your bags, bank and mail."),
                              action: (title: L("Apri Professioni", "Open Professions"), run: { model.openProduction("stock") }))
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
                    Text(e.title).font(.acCallout.weight(.semibold))
                    Spacer()
                    Text(DashboardView.countdown(e.startsAt)).font(.acCallout.monospacedDigit()).foregroundStyle(Color.gold)
                }
                let up = e.items.filter { $0.expect == "up" && $0.itemId != nil }.prefix(4).map(\.name)
                if !up.isEmpty {
                    Text(L("Domanda in salita per: ", "Demand rising for: ") + up.joined(separator: ", ") + ".")
                        .font(.acCaption).foregroundStyle(Color.muted)
                }
                if let m = DashboardView.measured(e) { Text(m).font(.acCaption).foregroundStyle(Color.muted) }
            }
        }
    }
}

/// How each step of the cycle is done in game, in the game's own windows:
/// the same explanation on Today and on Professions ("Come farlo in
/// gioco").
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
            L("Il prossimo passo è in cima a Oggi, nel terminale dell'addon: si apre con un clic sul pulsante della minimappa, con il pulsante che lo fa. Un tasto (Opzioni del gioco › Tasti rapidi › AddOn, Prossimo passo) fa lo stesso nelle finestre del gioco.",
              "The next step is at the top of Today, in the addon's terminal: a click on the minimap button opens it, with the button that does it. A key (the game's Options › Keybindings › AddOns, Next step) does the same in the game's windows."),
        ].joined(separator: "\n\n")
    }
}

/// The professions still under 300, each with what its next stretch asks
/// at today's prices and the way into its path (Professions › Path to
/// 300). Today loads them and shows the panel only when there is one.
struct LevelProfessionPanel: View {
    @EnvironmentObject var model: AppModel
    let choices: [GoalChoiceInfo]

    var body: some View {
        Panel(title: L("Sali di professione", "Level a profession"),
              trailing: AnyView(Button(L("Percorso a 300", "Path to 300")) { model.openPath() }.buttonStyle(GoldLink()))) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(choices, id: \.key) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "\(c.professionName) \(c.skill) → \(c.target)").font(.acCallout.weight(.medium))
                        Text(c.character).font(.acCaption).foregroundStyle(Color.muted)
                        Spacer(minLength: 8)
                        if let next = c.nextGold {
                            Text(L("prossimo tratto", "next stretch") + " " + Fmt.coins(next)).font(.acCaption).foregroundStyle(Color.muted)
                        }
                        Button(L("Apri il percorso", "Open the path")) { model.openPath(characterId: c.characterId, profession: c.profession) }
                            .buttonStyle(GoldLink())
                            .font(.acCallout)
                    }
                }
            }
        }
    }
}

/// The goal. Gold, kept in the engine's settings, as odds: the chance of
/// reaching it by the deadline in tenths with its word, what it takes a
/// day beside what was made so far and what today's plan is worth, what
/// moves the odds most, when it is reached. Or a profession of a character
/// at 300, a choice whose gold the path derives, funded in stages
/// (GoalPlanView.swift). Behind the "?", what the odds rest on and what the
/// app said of the goals of the last days. Without a goal there is no card:
/// its form opens from the other goal's (`asked`).
struct GoalPanel: View {
    @EnvironmentObject var model: AppModel
    let asked: Bool
    let onSaved: () -> Void
    let onClosed: () -> Void
    @State private var editing = false
    @State private var amount: Int64?
    @State private var amountUnreadable = false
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
    /// The engine could not say whether there is a profession's goal.
    @State private var planFailed = false
    /// What the app said of the goals, day by day (`goal_log`).
    @State private var log: [GoalLogInfo] = []

    /// The goal the engine keeps, as the app's settings hold it.
    private var goalCopper: Int64 { model.settings?.goalGold ?? 0 }
    private var goalDeadline: Int64 { model.settings?.goalDeadline ?? 0 }
    private var hasGoal: Bool { goalCopper > 0 && goalDeadline > 0 }

    var body: some View {
        Panel(title: L("Il tuo obiettivo", "Your goal"), help: plan != nil ? GoalPlanBody.help : helpText, helpLabel: L("Su cosa poggia", "What it rests on"),
              trailing: (hasGoal || plan != nil) && !editing ? AnyView(Button(L("Cambia", "Change")) { startEditing() }.buttonStyle(GoldLink())) : nil) {
            if editing {
                form
            } else if let p = plan {
                GoalPlanBody(plan: p)
            } else if !loaded && info == nil {
                // (Never "no goal" before the engine has said so.)
                ProgressView().controlSize(.small)
            } else if planFailed && !hasGoal {
                EmptyLine(text: L("L'obiettivo non si può calcolare adesso.", "The goal cannot be worked out right now."),
                          action: (title: L("Riprova", "Try again"), run: { Task { await load() } }))
            } else if !hasGoal {
                // No goal: one line, and the link that opens the form.
                HStack(spacing: 8) {
                    Text(L("Nessun obiettivo", "No goal")).font(.acCallout).foregroundStyle(Color.muted)
                    Button(L("Imposta", "Set")) { startEditing() }.buttonStyle(GoldLink()).font(.acCallout)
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
        .onAppear { if asked { startEditing() } }
        .task(id: "\(model.revision)|\(model.market.house)|\(goalCopper)|\(goalDeadline)") { await load() }
    }

    /// The goal with its odds (it also keeps today's odds for the goal's
    /// memory), then the memory.
    private func load() async {
        let fetched = await model.quietCall { try $0.goalPlan() }
        plan = fetched ?? nil
        planFailed = fetched == nil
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

    /// The form: the kind of goal (a choice), then an amount or a
    /// profession of a character, and a day. It opens on the goal there is;
    /// a day already past, on two weeks from now.
    private func startEditing() {
        kind = plan != nil ? "profession" : "gold"
        picked = plan.map { $0.characterId + "|" + $0.profession } ?? ""
        amount = plan == nil && hasGoal ? goalCopper : nil
        amountUnreadable = false
        let day: Int64? = plan?.deadline ?? (hasGoal ? goalDeadline : nil)
        if let day {
            let until = Date(timeIntervalSince1970: TimeInterval(day))
            date = until > Date() ? until : Date().addingTimeInterval(14 * 86_400)
        }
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
            guard let a = amount, !amountUnreadable else { return false }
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
                if await model.setProfessionGoal(c, deadline: deadline) { finish(saved: true) }
            }
            return
        }
        guard let a = amount, a > 0 else { return }
        Task {
            if await model.setGoal(a, deadline: deadline) { finish(saved: true) }
        }
    }

    private func finish(saved: Bool) {
        if saved { onSaved() }
        editing = false
        onClosed()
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
                    MoneyField(title: "1000g", copper: $amount, unreadable: $amountUnreadable, onCommit: { if canSet { setGoalNow() } })
                } else if choices.isEmpty {
                    Text(L("Nessuna professione sotto 300 con un percorso: servono le professioni dei personaggi.", "No profession under 300 with a path: your characters' professions are needed."))
                        .font(.acCallout).foregroundStyle(Color.muted)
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
                Button(L("Annulla", "Cancel")) { finish(saved: false) }
                Spacer(minLength: 0)
                if hasGoal || plan != nil {
                    Button(L("Togli l'obiettivo", "Remove the goal")) {
                        Task {
                            if await model.setGoal(nil, deadline: nil) { finish(saved: false) }
                        }
                    }
                    .buttonStyle(DangerTextButtonStyle())
                }
            }
            if kind == "profession" {
                Text(L("L'oro non si scrive: viene dal percorso a 300 ai prezzi di oggi, tratto per tratto.",
                       "The gold is not typed: it comes from the path to 300 at today's prices, one stretch at a time."))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
        }
    }

    // ---------------------------------------------------------------- odds

    /// In this order: the head line (tinted by its word), the sentence,
    /// what it takes a day, the lever, the arrival, the notes.
    private func odds(_ d: GoldGoalInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !d.headline.isEmpty {
                Text(d.headline).font(.acTitle2.weight(.semibold)).foregroundStyle(Self.headlineColor(d.reachWord))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !d.sentence.isEmpty {
                Text(d.sentence).font(.acCallout).fixedSize(horizontal: false, vertical: true)
            }
            if !d.needText.isEmpty {
                Text(d.needText).font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let lever = d.leverText, !lever.isEmpty {
                Text(lever).font(.acCallout).fixedSize(horizontal: false, vertical: true)
            }
            if let arrival = Self.arrival(d) {
                Text(arrival).font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !d.notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(d.notes.enumerated()), id: \.offset) { _, note in
                        Text(note).font(.acCaption).foregroundStyle(Self.falling(note) ? Color.caution : Color.muted)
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
            return Lf("Arrivo: {date}", "Arrival: {date}", ["date": Fmt.theDay(likely)])
        }
        guard let late = d.etaP90 else {
            return Lf("Arrivo: tra {early} e più tardi, più probabile {likely}", "Arrival: between {early} and later, most likely {likely}", ["early": Fmt.theDay(early), "likely": Fmt.theDay(likely)])
        }
        return Lf("Arrivo: tra {early} e {late}, più probabile {likely}", "Arrival: between {early} and {late}, most likely {likely}", ["early": Fmt.theDay(early), "late": Fmt.theDay(late), "likely": Fmt.theDay(likely)])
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
                    ? Lf("Obiettivo raggiunto: {g} g alla scadenza", "Goal reached: {g}g at the deadline", ["g": "\(g)"])
                    : Lf("Obiettivo mancato: {g} g alla scadenza", "Goal missed: {g}g at the deadline", ["g": "\(g)"]))
            } else {
                lines.append(reached ? L("Obiettivo raggiunto", "Goal reached") : L("Obiettivo mancato", "Goal missed"))
            }
        }
        return lines
    }
}
