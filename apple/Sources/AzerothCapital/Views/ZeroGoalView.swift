import SwiftUI
import Charts
import CapitalCore

/// «Obiettivo da zero» / "Goal from nothing" on Today: a character's gold
/// goal from the presets (a target, a deadline, the time a day: never a
/// typed number), with the gold now and the progress, the odds by the
/// deadline and the day it is likely in one plain line, the one change that
/// moves them most, the rungs of the capital ladder, the next three steps;
/// changed or cleared from the card. Its detail opens from the card: the
/// odds day by day, each rung with what, where, how long, the gold and where
/// each number comes from, the sessions checked against the plan.
///
/// The Monte Carlo runs in the engine (`zeroGoal`): asked when the page
/// opens and when the data are refreshed; the steps alone (`zeroGoalSteps`)
/// after each refresh and every few minutes while the page is open. The
/// Windows app's ZeroGoal.tsx shows the same.
///
/// `isSet`: whether there is a goal, for the page, which orders its cards by
/// it; `onSaved`: set or cleared here; `onOther`: opens the form of the
/// other goal (nil: that one is set, and has its own card).
struct ZeroGoalPanel: View {
    @EnvironmentObject var model: AppModel
    @Binding var isSet: Bool?
    var onSaved: () -> Void = {}
    var onOther: (() -> Void)?
    @State private var goal: ZeroGoalInfo?
    @State private var presets: GoalPresetsInfo?
    @State private var steps: [GoalStepInfo] = []
    @State private var loaded = false
    /// The goal could not be worked out (not the same as no goal).
    @State private var failed = false
    @State private var editing = false
    @State private var detail = false
    /// The goal asked again (set or cleared here).
    @State private var saved = 0

    /// How often the steps are asked again while the page is open.
    private static let stepsEvery: UInt64 = 300_000_000_000

    var body: some View {
        Panel(title: L("Obiettivo da zero", "Goal from nothing"), help: Self.help, helpLabel: L("Su cosa poggia", "What it rests on"),
              trailing: goal != nil && !editing ? AnyView(trailingLinks) : nil) {
            content
        }
        .task(id: "\(model.revision)|\(model.market.house)|\(model.craftingCharacter ?? "")|\(saved)") { await load() }
        .task(id: "\(model.market.house)|\(model.craftingCharacter ?? "")|\(saved)") { await refreshSteps() }
        .sheet(isPresented: $detail) {
            if let g = goal { ZeroGoalDetail(goal: g, presets: presets) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if editing, let p = presets {
            ZeroGoalForm(presets: p, current: goal, onDone: done, onCancel: { editing = false }, onOther: onOther)
        } else if let g = goal {
            ZeroGoalBody(goal: g, steps: steps.isEmpty ? g.steps : steps, onSwitch: switchTo)
        } else if !loaded {
            ProgressView().controlSize(.small)
        } else if failed {
            EmptyLine(text: L("L'obiettivo non si può calcolare adesso.", "The goal cannot be worked out right now."),
                      action: (title: L("Riprova", "Try again"), run: { Task { await load() } }))
        } else if let p = presets, p.characterId != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Scegli un obiettivo: anche partendo da 1 rame, il piano dice quanto è probabile, entro quando, e cosa fare passo per passo.",
                       "Choose a goal: even from 1 copper, the plan says how likely it is, by when, and what to do step by step."))
                    .font(.acCallout).fixedSize(horizontal: false, vertical: true)
                Text(Lf("Per {character}, che ha {gold}.", "For {character}, who has {gold}.", ["character": p.character ?? "", "gold": Fmt.coins(p.gold)]))
                    .font(.acCaption).foregroundStyle(Color.muted)
                ZeroGoalForm(presets: p, current: nil, onDone: done, onCancel: nil, onOther: onOther)
                PastGoals(presets: p)
            }
        } else if presets == nil {
            EmptyLine(text: L("L'obiettivo non si può calcolare adesso.", "The goal cannot be worked out right now."))
        } else {
            EmptyLine(text: L("Serve un personaggio di questo mercato: entra in gioco una volta con l'addon.", "A character of this market is needed: log in once with the addon."))
        }
    }

    private var trailingLinks: some View {
        HStack(spacing: 8) {
            if let g = goal {
                Text(Lf("{character}, livello {level}", "{character}, level {level}", ["character": g.character, "level": String(g.level)]))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
            Button(L("Dettagli", "Details")) { detail = true }.buttonStyle(GoldLink())
            Button(L("Cambia", "Change")) { editing = true }.buttonStyle(GoldLink())
        }
    }

    private func done() {
        onSaved()
        editing = false
        saved += 1
    }

    /// The goal that is likely, in one click: its deadline (or amount), the
    /// time chip kept.
    private func switchTo(_ l: GoalLongerInfo) {
        guard let g = goal else { return }
        let who = g.characterId, t = l.target, d = l.days, c = g.chip
        Task {
            if await model.call(doing: L("Imposto l'obiettivo", "Setting the goal"), { try $0.setZeroGoal(characterId: who, target: t, days: d, chip: c) }) != nil {
                done()
                model.exportSoon()
            }
        }
    }

    /// The goal with its odds (the Monte Carlo) and what it can be set to.
    private func load() async {
        let market = model.market
        let character = model.craftingCharacter
        let key = model.answersKey
        presets = await model.quietCall { try $0.goalPresets(market: market, characterId: character) }
        let fetched = await model.quietCall { try $0.zeroGoal(market: market, characterId: character) }
        goal = fetched ?? nil
        failed = fetched == nil
        steps = goal?.steps ?? []
        loaded = true
        guard !Task.isCancelled else { return }
        isSet = goal != nil
        model.keepAnswer("goalSet|" + key, goal != nil)
    }

    /// The steps alone, every few minutes while the page is open: they
    /// refill as each is done.
    private func refreshSteps() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: Self.stepsEvery)
            if Task.isCancelled || goal == nil { continue }
            let market = model.market
            let character = model.craftingCharacter
            if let fresh = await model.quietCall({ try $0.zeroGoalSteps(market: market, characterId: character, n: 3) }) {
                steps = fresh
            }
        }
    }

    static var help: String { L(
        "L'obiettivo si sceglie dalle preimpostazioni, mai un numero scritto. Il piano dà tempo di gioco e oro: prima ciò che non chiede oro (farmare, raccogliere, vendere ciò che hai nelle borse), poi i gradini che chiedono oro man mano che l'oro cresce. La probabilità viene da 500 percorsi simulati dei giorni che restano, con il tuo ritmo misurato e i prezzi di questa casa; il giorno probabile è quello in cui 8 percorsi su 10 sono arrivati. A ogni sessione il piano si confronta con ciò che hai fatto davvero, e si corregge.",
        "The goal is chosen from the presets, never a typed number. The plan gives out play time and gold: first what needs no gold (farming, gathering, selling what the bags hold), then the rungs that need gold as the gold grows. The chance comes from 500 simulated paths of the days left, with your measured pace and this house's prices; the likely day is the one by which 8 paths in 10 have arrived. At each session the plan is set against what you really did, and corrects itself."
    ) }
}

// MARK: - Words

enum ZeroGoalWords {
    /// The colour of the odds by their word (none before they are measured).
    static func color(_ word: String?) -> Color {
        switch word {
        case "almost_sure", "likely": return .profit
        case "in_the_balance": return .caution
        case "hard", "very_hard": return .loss
        default: return .primary
        }
    }

    /// A deadline preset in words.
    static func deadline(_ days: UInt32) -> String {
        switch days {
        case 7: return L("1 settimana", "1 week")
        case 14: return L("2 settimane", "2 weeks")
        case 30: return L("1 mese", "1 month")
        default: return Lf("{days} giorni", "{days} days", ["days": String(days)])
        }
    }

    /// The button of the goal that is likely: the longer deadline, or the
    /// smaller amount within it.
    static func switchTo(_ l: GoalLongerInfo, _ g: ZeroGoalInfo) -> String {
        l.target == g.target
            ? Lf("Passa a {span}", "Switch to {span}", ["span": deadline(l.days)])
            : Lf("Passa a {gold} in {span}", "Switch to {gold} in {span}", ["gold": Fmt.coins(l.target), "span": deadline(l.days)])
    }

    /// A time chip in words, as the game's goal card says it.
    static func chip(_ chip: String) -> String {
        switch chip {
        case "short": return L("Poco tempo", "Little time")
        case "long": return L("Tanto tempo", "Plenty of time")
        default: return L("Il solito", "The usual")
        }
    }

    /// Minutes as the card says them: `45 min`, `1 h 30 min`.
    static func minutes(_ value: Double) -> String {
        let m = Int(max(0, value.isFinite ? value : 0).rounded())
        if m < 60 { return Lf("{minutes} min", "{minutes} min", ["minutes": String(m)]) }
        let h = m / 60, rest = m % 60
        if rest == 0 { return Lf("{hours} h", "{hours} h", ["hours": String(h)]) }
        return Lf("{hours} h {minutes} min", "{hours} h {minutes} min", ["hours": String(h), "minutes": String(rest)])
    }

    /// When a rung comes in: today, else its day (`dal 24 dic`, `dall'8
    /// gen`; the engine's date is the end of that day).
    static func rungWhen(_ s: GoalStageInfo) -> String {
        if s.day == 0 { return L("da oggi", "from today") }
        let text = Fmt.day(s.date - 43_200)
        let italian = text.hasPrefix("8 ") || text.hasPrefix("11 ") ? "dall'" + text : "dal " + text
        return Lf(italian, "from {date}", ["date": text])
    }
}

// MARK: - Form

/// The goal's choices: the targets (the presets and the next round amount
/// above the gold), the deadlines, the time a day (the chips with their
/// minutes). Set saves it for the character; Remove clears it.
struct ZeroGoalForm: View {
    @EnvironmentObject var model: AppModel
    let presets: GoalPresetsInfo
    let current: ZeroGoalInfo?
    let onDone: () -> Void
    let onCancel: (() -> Void)?
    let onOther: (() -> Void)?
    @State private var target: Int64 = 0
    @State private var days: UInt32 = 7
    @State private var chip = "usual"

    private var targets: [Int64] {
        var all = presets.targets
        if presets.next > 0, !all.contains(presets.next) { all.append(presets.next) }
        if let w = wanted, !all.contains(w.target) { all.append(w.target) }
        return all.sorted()
    }

    /// The goal when it is an item wanted, not reached: its price is a
    /// choice too, by its name.
    private var wanted: ZeroGoalInfo? {
        guard let g = current, g.itemId != nil, g.reachedAt == nil else { return nil }
        return g
    }

    private func words(_ t: Int64) -> String {
        if let w = wanted, w.target == t { return w.name }
        return t == presets.next && !presets.targets.contains(t)
            ? Lf("{gold} (il prossimo traguardo)", "{gold} (the next round amount)", ["gold": Fmt.coins(t)])
            : Fmt.coins(t)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            choice(L("Quanto", "How much")) {
                Picker("", selection: $target) {
                    ForEach(targets, id: \.self) { t in Text(words(t)).tag(t) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            choice(L("Entro", "By when")) {
                Picker("", selection: $days) {
                    ForEach(presets.deadlines, id: \.self) { d in Text(ZeroGoalWords.deadline(d)).tag(d) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            choice(L("Tempo al giorno", "Time a day")) {
                Picker("", selection: $chip) {
                    ForEach(presets.chips, id: \.chip) { c in Text(ZeroGoalWords.chip(c.chip) + " · " + ZeroGoalWords.minutes(c.minutes)).tag(c.chip) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if let c = presets.chips.first(where: { $0.chip == chip }) {
                Text(c.measured
                     ? L("I minuti sono i tuoi, misurati su una settimana di gioco.", "The minutes are your own, measured over a week of play.")
                     : L("I minuti sono quelli dichiarati, finché una settimana di gioco non misura i tuoi.", "The minutes are the stated ones, until a week of play measures yours."))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
            HStack {
                Button(L("Imposta", "Set")) { set() }
                    .buttonStyle(.borderedProminent)
                    .disabled(presets.characterId == nil || target <= 0)
                if let onCancel { Button(L("Annulla", "Cancel"), action: onCancel) }
                if let onOther {
                    Button(L("Un'altra cifra, un giorno preciso o una professione a 300…", "Another amount, an exact day or a profession to 300…"), action: onOther).buttonStyle(GoldLink())
                }
                Spacer(minLength: 0)
                if current != nil {
                    Button(L("Togli l'obiettivo", "Remove the goal")) { clear() }
                        .buttonStyle(DangerTextButtonStyle())
                }
            }
        }
        .onAppear {
            let kept = current.flatMap { targets.contains($0.target) ? $0.target : nil }
            target = kept ?? (targets.contains(1_000_000) ? 1_000_000 : targets.first ?? 0)
            days = current?.days ?? presets.deadlines.first ?? 7
            chip = current?.chip ?? "usual"
        }
    }

    private func choice<Content: View>(_ label: String, @ViewBuilder _ control: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted).frame(minWidth: 110, alignment: .leading)
            control()
            Spacer(minLength: 0)
        }
    }

    // The goal reaches the game at its next /reload: the addon's data is
    // written again, quietly (as the Windows app's set_zero_goal).
    private func set() {
        guard let who = presets.characterId, target > 0 else { return }
        let t = target, d = days, c = chip
        Task {
            if await model.call(doing: L("Imposto l'obiettivo", "Setting the goal"), { try $0.setZeroGoal(characterId: who, target: t, days: d, chip: c) }) != nil {
                onDone()
                model.exportSoon()
            }
        }
    }

    private func clear() {
        guard let who = presets.characterId else { return }
        Task {
            if await model.call(doing: L("Tolgo l'obiettivo", "Removing the goal"), { try $0.clearZeroGoal(characterId: who) }) != nil {
                onDone()
                model.exportSoon()
            }
        }
    }
}

// MARK: - Card

/// The card's body with a goal: in this order, so the answer comes first.
struct ZeroGoalBody: View {
    let goal: ZeroGoalInfo
    let steps: [GoalStepInfo]
    var onSwitch: ((GoalLongerInfo) -> Void)? = nil

    /// Reached: whole, though its gold is spent since.
    private var progress: Double {
        if goal.reachedAt != nil { return 1 }
        return goal.target > 0 ? min(max(Double(goal.gold) / Double(goal.target), 0), 1) : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(Lf("{gold} di {target}", "{gold} of {target}", ["gold": Fmt.coins(goal.gold), "target": goal.amountText]))
                        .font(.acCallout.weight(.semibold).monospacedDigit())
                    Text(Lf("{chip}, {minutes} al giorno", "{chip}, {minutes} a day", ["chip": ZeroGoalWords.chip(goal.chip), "minutes": ZeroGoalWords.minutes(goal.minutes)]))
                        .font(.acCaption).foregroundStyle(Color.muted)
                }
                ProgressView(value: progress).tint(Color.gold)
            }
            if !goal.odds.headline.isEmpty {
                Text(goal.odds.headline).font(.acTitle2.weight(.semibold)).foregroundStyle(ZeroGoalWords.color(goal.odds.word))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !goal.odds.sentence.isEmpty {
                Text(goal.odds.sentence).font(.acCallout).fixedSize(horizontal: false, vertical: true)
            }
            if !goal.moved.isEmpty {
                Text(goal.moved).font(.acCallout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let lever = goal.bestLever {
                Text(lever.text).font(.acCallout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let longer = goal.longer {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(longer.text).font(.acCallout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if let onSwitch {
                        Button(ZeroGoalWords.switchTo(longer, goal)) { onSwitch(longer) }.buttonStyle(GoldLink())
                    }
                }
            }
            if !goal.stages.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("I gradini", "The rungs")).font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
                    ForEach(goal.stages, id: \.rung) { s in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(s.name).font(.acCallout.weight(.medium)).frame(minWidth: 110, alignment: .leading)
                            Text(ZeroGoalWords.rungWhen(s)).font(.acCaption).foregroundStyle(Color.muted)
                            Text(s.what).font(.acCallout).lineLimit(1)
                            if s.perHour > 0 {
                                Text(Lf("{gold} l'ora", "{gold} an hour", ["gold": Fmt.coins(s.perHour)])).font(.acCaption.monospacedDigit()).foregroundStyle(Color.muted)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Prossimi passi", "Next steps")).font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: "\(i + 1).").font(.acCallout.monospacedDigit()).foregroundStyle(Color.muted)
                            Text(s.text).font(.acCallout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !goal.notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(goal.notes.enumerated()), id: \.offset) { _, note in
                        Text(note).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

extension ZeroGoalInfo {
    /// The goal's amount: whole gold when chosen, an item's price as it is
    /// (1g 25s is not 1g).
    var amountText: String { Fmt.coins(target) }
}

// MARK: - Detail

/// The goals that ended: how they went against the chance given at the
/// start, then each in a line.
struct PastGoals: View {
    let presets: GoalPresetsInfo

    var body: some View {
        if !presets.past.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("I tuoi obiettivi conclusi", "Your goals that ended")).font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
                if !presets.record.isEmpty {
                    Text(presets.record).font(.acCallout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(presets.past.prefix(10).enumerated()), id: \.offset) { _, g in
                    Text(g.text).font(.acCallout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// "I want this" on an item's page: when it costs more than the
/// character's gold, one click makes it the goal (its lowest price, the
/// shortest deadline the plan makes) and Today shows it.
struct WantItem: View {
    @EnvironmentObject var model: AppModel
    let itemId: UInt32
    let price: Int64
    @State private var presets: GoalPresetsInfo?

    var body: some View {
        content
            .task(id: "\(model.revision)|\(itemId)|\(model.craftingCharacter ?? "")") {
                let market = model.market
                let who = model.craftingCharacter
                presets = await model.quietCall { try $0.goalPresets(market: market, characterId: who) }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let p = presets, p.characterId != nil, price > p.gold {
            if p.goalItem == itemId {
                Text(L("È il tuo obiettivo: lo trovi in Oggi.", "It is your goal: you find it on Today."))
                    .font(.acCaption).foregroundStyle(Color.muted)
                    .padding(.top, 12)
            } else {
                HStack(spacing: 10) {
                    Button(L("Voglio questo", "I want this")) { want(p) }
                    Text(Lf("Costa più dell'oro di {character}: fanne l'obiettivo e ti dico quanto è probabile, per quando e cosa fare.",
                            "It costs more than {character}'s gold: make it the goal and I'll tell you how likely it is, by when and what to do.",
                            ["character": p.character ?? ""]))
                        .font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 12)
            }
        } else {
            // (A task runs only on a view that is there.)
            Color.clear.frame(height: 0)
        }
    }

    private func want(_ p: GoalPresetsInfo) {
        let market = model.market
        let who = p.characterId
        let id = itemId
        Task {
            if await model.call(doing: L("Imposto l'obiettivo", "Setting the goal"), { try $0.setItemGoal(market: market, characterId: who, itemId: id) }) != nil {
                model.go(to: .today)
                model.exportSoon()
            }
        }
    }
}

/// The detail: the odds day by day, the rungs with what, where, how long,
/// the gold and their sources, the levers, the sessions checked.
struct ZeroGoalDetail: View {
    @Environment(\.dismiss) private var dismiss
    let goal: ZeroGoalInfo
    var presets: GoalPresetsInfo? = nil

    /// A day of the odds: its end (UTC, as the engine counts them) and the
    /// chance in percent.
    struct OddsPoint: Identifiable {
        let at: Date
        let pct: Double
        var id: Date { at }
    }

    private var points: [OddsPoint] {
        let today = Int64(Date().timeIntervalSince1970) / 86_400
        return goal.odds.byDay.enumerated().map { i, p in
            OddsPoint(at: Date(timeIntervalSince1970: TimeInterval((today + Int64(i) + 1) * 86_400)), pct: p * 100)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Lf("{gold} entro {date}", "{gold} by {date}", ["gold": goal.itemId != nil ? goal.name : Fmt.coins(goal.target), "date": Fmt.theDay(goal.deadline)])).font(.acTitle2.weight(.semibold))
                    Text(Lf("{character}, livello {level}", "{character}, level {level}", ["character": goal.character, "level": String(goal.level)])
                         + " · " + Lf("{gold} di {target}", "{gold} of {target}", ["gold": Fmt.coins(goal.gold), "target": goal.amountText])
                         + " · " + Lf("{minutes} al giorno", "{minutes} a day", ["minutes": ZeroGoalWords.minutes(goal.minutes)]))
                        .font(.acCaption).foregroundStyle(Color.muted)
                }
                odds
                rungs
                if !goal.levers.isEmpty {
                    section(L("Cosa cambia la probabilità", "What changes the chance")) {
                        ForEach(Array(goal.levers.enumerated()), id: \.offset) { _, l in
                            Text(l.text).font(.acCaption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                sessions
                if let p = presets { PastGoals(presets: p) }
                HStack {
                    Spacer()
                    Button(L("Chiudi", "Close")) { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(Theme.page)
        }
        .frame(minWidth: 680, minHeight: 520)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.acHeadline)
            content()
        }
    }

    private var odds: some View {
        section(L("La probabilità giorno per giorno", "The chance day by day")) {
            if !goal.odds.headline.isEmpty { Text(goal.odds.headline).font(.acCallout).fixedSize(horizontal: false, vertical: true) }
            if !goal.odds.sentence.isEmpty { Text(goal.odds.sentence).font(.acCallout).fixedSize(horizontal: false, vertical: true) }
            if goal.odds.measurable && !goal.odds.byDay.isEmpty {
                Chart {
                    ForEach(points) { p in
                        AreaMark(x: .value("t", p.at), y: .value("p", p.pct))
                            .foregroundStyle(LinearGradient(colors: [Color.gold.opacity(0.3), Color.gold.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("t", p.at), y: .value("p", p.pct))
                            .foregroundStyle(Color.gold)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    RuleMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(goal.deadline))))
                        .foregroundStyle(Color.gold.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .annotation(position: .top, alignment: .leading) { Text(L("Scadenza", "Deadline")).font(.acCaption2).foregroundStyle(Color.muted) }
                    if let likely = goal.odds.likelyDate {
                        RuleMark(x: .value("t", Date(timeIntervalSince1970: TimeInterval(likely))))
                            .foregroundStyle(Color.profit.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            .annotation(position: .top, alignment: .trailing) { Text(L("Probabile", "Likely")).font(.acCaption2).foregroundStyle(Color.muted) }
                    }
                }
                .chartYScale(domain: 0.0...100.0)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0.0, 25.0, 50.0, 75.0, 100.0]) { v in
                        AxisGridLine().foregroundStyle(Color.hairline)
                        AxisValueLabel { Text(Fmt.percent(v.as(Double.self) ?? 0, signed: false, digits: 0)).font(.acCaption2) }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                        AxisGridLine().foregroundStyle(Color.hairline)
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Fmt.locale))
                    }
                }
                .frame(height: 190)
                .accessibilityLabel(L("Grafico della probabilità giorno per giorno", "Chart of the chance day by day"))
                Text(Lf("Ogni giorno: la probabilità di esserci arrivati entro la sua fine, da {paths} percorsi simulati.",
                        "Each day: the chance of having arrived by its end, from {paths} simulated paths.", ["paths": Fmt.int(goal.odds.paths)]))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
        }
    }

    /// A sale made once: its minutes and its gold, not a day's.
    private func once(_ s: GoalStageInfo) -> Bool {
        goal.activities.contains { $0.key == s.key && $0.repeat == "once" }
    }

    private func howLong(_ s: GoalStageInfo) -> String {
        guard s.minutes > 0 else { return "—" }
        let minutes = ZeroGoalWords.minutes(s.minutes)
        return once(s) ? minutes : Lf("{minutes} al giorno", "{minutes} a day", ["minutes": minutes])
    }

    private var rungs: some View {
        section(L("I gradini", "The rungs")) {
            if goal.stages.isEmpty {
                Text(L("Nessun gradino ancora: serve un ritmo misurato.", "No rung yet: a measured pace is needed.")).font(.acCaption).foregroundStyle(Color.muted)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        Text(L("Gradino", "Rung"))
                        Text(L("Cosa", "What"))
                        Text(L("Dove", "Where"))
                        Text(L("Quanto tempo", "How long")).gridColumnAlignment(.trailing)
                        Text(L("Oro", "Gold")).gridColumnAlignment(.trailing)
                        Text(L("Da dove vengono i numeri", "Where the numbers come from"))
                    }
                    .font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
                    ForEach(goal.stages, id: \.rung) { s in
                        GridRow(alignment: .top) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.name).font(.acCallout.weight(.medium))
                                Text(ZeroGoalWords.rungWhen(s)).font(.acCaption).foregroundStyle(Color.muted)
                            }
                            Text(s.what).font(.acCallout).textSelection(.enabled)
                            Text(s.location.isEmpty ? "—" : s.location).font(.acCallout).textSelection(.enabled)
                            Text(howLong(s)).font(.acCallout.monospacedDigit())
                            VStack(alignment: .trailing, spacing: 1) {
                                if let g = s.goldDay {
                                    Text(once(s) ? Fmt.coins(g) : Lf("{gold} al giorno", "{gold} a day", ["gold": Fmt.coins(g)])).font(.acCallout.monospacedDigit())
                                } else {
                                    Text(L("si misura", "being measured")).font(.acCallout)
                                }
                                if s.perHour > 0 {
                                    Text(Lf("{gold} l'ora", "{gold} an hour", ["gold": Fmt.coins(s.perHour)])).font(.acCaption.monospacedDigit()).foregroundStyle(Color.muted)
                                }
                            }
                            Text(s.source).font(.acCaption).foregroundStyle(Color.muted).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var sessions: some View {
        section(L("Le sessioni controllate", "The sessions checked")) {
            Text(goal.realisation.text).font(.acCallout).fixedSize(horizontal: false, vertical: true)
            if !goal.checkpoints.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    GridRow {
                        Text(L("Quando", "When"))
                        Text(L("Minuti previsti", "Minutes planned")).gridColumnAlignment(.trailing)
                        Text(L("Minuti giocati", "Minutes played")).gridColumnAlignment(.trailing)
                        Text(L("Oro previsto", "Gold planned")).gridColumnAlignment(.trailing)
                        Text(L("Oro fatto", "Gold made")).gridColumnAlignment(.trailing)
                    }
                    .font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
                    ForEach(goal.checkpoints.sorted { $0.at > $1.at }, id: \.at) { c in
                        GridRow {
                            Text(Fmt.date(c.at)).font(.acCallout)
                            Text(c.plannedMinutes > 0 ? ZeroGoalWords.minutes(c.plannedMinutes) : "—").font(.acCallout.monospacedDigit())
                            Text(ZeroGoalWords.minutes(c.minutes)).font(.acCallout.monospacedDigit())
                            Text(coins: c.planned).font(.acCallout.monospacedDigit())
                            Text(signedCoins: c.gold).font(.acCallout.monospacedDigit()).foregroundStyle(Color.signed(c.gold))
                        }
                    }
                }
            }
        }
    }
}
