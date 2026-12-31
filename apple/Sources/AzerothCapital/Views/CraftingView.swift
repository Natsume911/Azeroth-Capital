import AppKit
import SwiftUI
import CapitalCore

struct CraftingView: View {
    @EnvironmentObject var model: AppModel
    /// Every recipe of the house, with the figures it sorts and filters by
    /// (one engine call: sorted and filtered here).
    @State private var ranking: RecipeRankingInfo?
    @State private var failed = false
    private var characterId: String? { model.craftingCharacter }
    @Kept("crafting.profession") private var profession = ""
    @Kept("crafting.recipe") private var selection: UInt32? = nil
    @Kept("crafting.tab") private var tab = UserDefaults.standard.string(forKey: "AzerothCapitalCraftingTab") ?? "path"
    /// What the list sorts by (`RecipeRank.sorts`), which recipes it shows
    /// (`all`, `known`, `learn`) and its filters.
    @Kept("crafting.sort") private var sortBy = "daily"
    @Kept("crafting.show") private var show = "all"
    @Kept("crafting.rare") private var rareOnly = false
    @Kept("crafting.cooldown") private var cooldownOnly = false
    @Kept("crafting.affordable") private var affordable = false

    var body: some View {
        VStack(spacing: 0) {
            SplitBar(spacing: 8) {
                // The path to 300 first, the first view of Professions; then
                // the plan (what to buy, craft and sell), what to do with
                // what you own, every recipe last.
                HStack {
                    TabBar(tabs: Self.tabs, selection: $tab)
                        .onChange(of: tab) { UserDefaults.standard.set(tab, forKey: "AzerothCapitalCraftingTab") }
                    if let help = tabHelp { HelpTip(help) }
                }
                CharacterPicker(selection: $model.craftingCharacter)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            Divider()
            switch tab {
            case "lab": lab
            case "planner": PlannerView(characterId: characterId)
            case "recipes": RecipesToBuyView()
            case "path": PathTo300View(characterId: characterId)
            default: StockAdviceView()
            }
        }
        .task(id: "\(model.revision)|\(characterId ?? "")|\(model.market.house)") { await load() }
        // (Back returns to it, whatever tab the links in between opened.)
        .onAppear { PageMemory.now["crafting.tab"] = tab }
    }

    private static var tabs: [PageTab] {
        [
            PageTab(id: "path", title: L("Percorso a 300", "Path to 300")),
            PageTab(id: "planner", title: L("Piano", "Plan")),
            PageTab(id: "stock", title: L("Le tue scorte", "Your stock")),
            PageTab(id: "lab", title: L("Tutte le ricette", "All recipes")),
            PageTab(id: "recipes", title: L("Ricette da comprare", "Recipes to buy")),
        ]
    }

    /// What the tab shown counts and why, behind a "?" beside the tabs.
    private var tabHelp: String? {
        switch tab {
        case "stock":
            return L("Somma le scorte di tutti i personaggi di questa casa d'aste. Una creazione è consigliata solo se rende almeno 50 argento e il 3% più che vendere i materiali, entro due giorni di vendite (un'asta lunga) e i tempi di ricarica. Le creazioni condividono i reagenti: per un piano completo usa la scheda Piano. Incassi: quello che resta dopo il taglio della casa d'aste.",
                     "Adds up the stock of every character of this auction house. A craft is advised only when it beats selling the materials by at least 50 silver and 3%, within two days of sales (one long auction) and cooldowns. Crafts share reagents: for a complete plan use the Plan tab. Takings: what is left after the auction house cut.")
        case "lab":
            return L("Le ricette che i tuoi personaggi conoscono e quelle ancora da imparare di cui si conosce una fonte. Ordinale per una cifra: profitto al giorno (la tua parte delle vendite del prodotto, come nel piano), in una settimana, ROI, velocità di rientro, liquidità, capitale necessario, domanda vicino agli eventi. Passa il mouse su una cifra per come è calcolata, o perché è sconosciuta: le sconosciute vanno in fondo.",
                     "The recipes your characters know and those still to learn with a known source. Sort them by one figure: daily profit (your share of the product's sales, as in the plan), weekly profit, ROI, payback speed, liquidity, capital needed, demand near events. Hover a figure for how it was worked out, or why it is unknown: unknown ones go last.")
        case "recipes":
            return L("Le ricette in vendita qui che un tuo personaggio può imparare: quanto costano, quanto rende una creazione ai prezzi di oggi e in quanto tempo si ripagano vendendo la tua parte delle vendite del prodotto (un decimo). Passa il mouse sul giudizio per il perché.",
                     "The recipes on sale here that a character of yours can learn: what they cost, what one craft earns at today's prices, and how soon they pay for themselves selling your share of the product's sales (a tenth). Hover the verdict for the reason.")
        default:
            return nil
        }
    }

    /// The recipes kept by the filters, in the order of the sort chosen.
    private var rows: [RankedRecipeInfo] {
        let budget = ranking?.budget
        let kept = (ranking?.recipes ?? []).filter { r in
            (profession.isEmpty || r.craft.profession == profession)
                && (show == "all" || (show == "learn") == r.toLearn)
                && (!rareOnly || r.rare == true)
                && (!cooldownOnly || r.cooldown)
                && (!affordable || RecipeRank.fits(r, budget: budget))
        }
        return RecipeRank.sorted(kept, by: sortBy)
    }

    private var lab: some View {
        let shown = rows
        // The table's last two figures: never the one sorted by a second time.
        let third = sortBy == "daily" ? "weekly" : "daily"
        let fourth = sortBy == "capital" ? "roi" : "capital"
        return VStack(alignment: .leading, spacing: 0) {
                WrapRow(spacing: 14, lineSpacing: 8, centered: true) {
                    Picker(L("Ordina per", "Sort by"), selection: $sortBy) {
                        ForEach(RecipeRank.sorts, id: \.self) { Text(RecipeRank.label($0)).tag($0) }
                    }
                    .frame(width: 260)
                    Picker(L("Professione", "Profession"), selection: $profession) {
                        Text(L("Tutte", "All")).tag("")
                        ForEach(ranking?.professions ?? [], id: \.self) { Text(Fmt.profession($0)).tag($0) }
                    }
                    .frame(width: 220)
                    Picker(L("Ricette", "Recipes"), selection: $show) {
                        Text(L("Note e da imparare", "Known and to learn")).tag("all")
                        Text(L("Solo note", "Known only")).tag("known")
                        Text(L("Da imparare", "Still to learn")).tag("learn")
                    }
                    .labelsHidden()
                    .frame(width: 180)
                    // Rarity is a filter only where it was measured.
                    if ranking?.recipes.contains(where: { $0.rare != nil }) == true {
                        Toggle(L("Rare", "Rare"), isOn: $rareOnly)
                            .help(L("Ricette che nessun istruttore o mercante noto insegna, in vendita qui meno di un giorno su due.", "Recipes no known trainer or merchant teaches, on sale here fewer than one day in two."))
                    }
                    Toggle(L("Con ricarica", "Cooldowns"), isOn: $cooldownOnly)
                    Toggle(ranking?.budget.map { Lf("Entro {budget}", "Within {budget}", ["budget": "\(Fmt.coins($0))"]) } ?? L("Entro il mio oro", "Within my gold"), isOn: $affordable)
                        .disabled(ranking?.budget == nil)
                        .help(ranking?.budgetWhy ?? "")
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, sortBy == "roi" || sortBy == "payback" ? 2 : 8)
                if sortBy == "roi" || sortBy == "payback" {
                    Text(L("Si ripaga prima non vuol dire che renda più oro: confronta anche il profitto al giorno.", "The fastest payback is not necessarily the one that earns the most gold: compare the daily profit too."))
                        .font(.acCaption)
                        .foregroundStyle(Color.muted)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                }
                if shown.isEmpty {
                    if ranking?.recipes.isEmpty ?? true {
                        ListGap(answered: ranking != nil, failed: failed, retry: { await load() }) {
                            EmptyState(icon: "flask", art: .flask, title: L("Nessuna ricetta da mostrare", "No crafts to show"),
                                       message: L("Servono prezzi del mercato e ricette: aggiorna il mercato e apri le professioni in gioco (poi /reload e importa).", "Market prices and recipes are needed: refresh the market and open your professions in game (then /reload and import)."))
                        }
                    } else {
                        EmptyState(icon: "line.3.horizontal.decrease.circle", art: .lens, title: L("Nessuna ricetta con questi filtri", "No recipe with these filters"),
                                   message: L("Togli un filtro per vederne altre.", "Remove a filter to see more."))
                    }
                } else {
                    Table(shown, selection: $selection) {
                        TableColumn(L("Ricetta", "Recipe")) { r in
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    if r.craft.known { Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.profit).font(.acCaption) }
                                    Text(r.craft.name).lineLimit(1)
                                    if r.toLearn { Chip(text: RecipeRank.learnChip(r), color: .gold).help(RecipeRank.learnHelp(r)) }
                                    if r.cooldown { Chip(text: L("ricarica", "cooldown"), color: .muted).help(L("Una creazione per tempo di ricarica.", "One craft per cooldown.")) }
                                    if r.rare == true { Chip(text: L("rara", "rare"), color: .purple).help(r.rarityWhy) }
                                }
                                Text(verbatim: "\(Fmt.profession(r.craft.profession)) · \(r.craft.productName)")
                                    .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                            }
                        }
                        .width(min: 220, ideal: 340)
                        // The figure sorted by, the row's largest.
                        TableColumn(RecipeRank.title(sortBy)) { r in RankFigure(r: r, by: sortBy, strong: true) }
                            .width(min: 90, ideal: 110)
                        TableColumn(L("Profitto a creazione", "Profit a craft")) { r in
                            if r.craft.complete {
                                MoneyText(copper: r.craft.profit, signed: true)
                            } else {
                                Text(L("sconosciuto", "unknown")).italic().foregroundStyle(Color.faint).help(r.roiWhy)
                            }
                        }
                        TableColumn(RecipeRank.title(third)) { r in RankFigure(r: r, by: third) }
                        TableColumn(RecipeRank.title(fourth)) { r in RankFigure(r: r, by: fourth) }
                        TableColumn(L("Note", "Notes")) { r in WarningChips(codes: r.craft.warnings.filter { $0 != "cooldown" }) }
                    }
                }
            }
        .frame(minWidth: 320)
        // The recipe's detail opens in the native inspector.
        .inspector(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            Group {
                if let id = selection, let r = shown.first(where: { $0.craft.spellId == id }) {
                    CraftDetail(craft: r.craft, rank: r)
                } else {
                    EmptyState(icon: "list.bullet.clipboard", art: .flask, title: L("Dettaglio ricetta", "Recipe detail"),
                               message: L("Seleziona una ricetta per vedere il costo di ogni reagente e da dove conviene comprarlo.", "Select a recipe to see each reagent's cost and where to buy it."))
                }
            }
            .background(Color.canvas)
            .inspectorColumnWidth(min: 320, ideal: 380, max: 560)
        }
    }

    private func load() async {
        let market = model.market
        let character = characterId
        let answer = await model.call { try $0.recipeRanking(market: market, characterId: character) }
        guard !Task.isCancelled else { return }
        failed = answer == nil
        // (After a failure the last answer stays.)
        if let answer { ranking = answer }
    }
}

extension RankedRecipeInfo: Identifiable { public var id: UInt32 { craft.spellId } }

/// The recipe list's sorts, as the engine's `recipe_rank::rank` orders
/// them: the most gold, return, sales and move near events first; the
/// fastest payback and the least capital first; an unknown figure last;
/// ties by daily profit, then by name.
enum RecipeRank {
    static let sorts = ["daily", "weekly", "roi", "payback", "liquidity", "capital", "events"]

    static func label(_ by: String) -> String {
        switch by {
        case "daily": return L("Profitto al giorno", "Daily profit")
        case "weekly": return L("Profitto in una settimana", "Weekly profit")
        case "roi": return L("ROI", "ROI")
        case "payback": return L("Velocità di rientro", "Payback speed")
        case "liquidity": return L("Liquidità", "Liquidity")
        case "capital": return L("Capitale necessario", "Capital needed")
        default: return L("Domanda vicino agli eventi", "Demand near events")
        }
    }

    /// The sorted figure's column title.
    static func title(_ by: String) -> String {
        switch by {
        case "daily": return L("Al giorno", "A day")
        case "weekly": return L("In 7 giorni", "In 7 days")
        case "roi": return L("ROI", "ROI")
        case "payback": return L("Si ripaga in", "Pays back in")
        case "liquidity": return L("Venduti/giorno", "Sold/day")
        case "capital": return L("Capitale", "Capital")
        default: return L("Vicino agli eventi", "Near events")
        }
    }

    /// The figure a sort reads, the smaller first; `nil`: unknown.
    static func key(_ r: RankedRecipeInfo, _ by: String) -> Double? {
        let v: Double?
        switch by {
        case "daily": v = r.daily.map { -Double($0) }
        case "weekly": v = r.weekly.map { -Double($0) }
        case "roi": v = r.roi.map { -$0 }
        case "payback": v = r.paybackDays
        case "liquidity": v = r.soldPerDay.map { -$0 }
        case "capital": v = r.capital.map { Double($0) }
        default: v = r.eventChange.map { -$0 }
        }
        return v.flatMap { $0.isFinite ? $0 : nil }
    }

    static func sorted(_ rows: [RankedRecipeInfo], by: String) -> [RankedRecipeInfo] {
        // -1, 0, 1, the unknown last.
        func cmp(_ a: Double?, _ b: Double?) -> Int {
            switch (a, b) {
            case let (x?, y?): return x < y ? -1 : (x > y ? 1 : 0)
            case (.some, nil): return -1
            case (nil, .some): return 1
            default: return 0
            }
        }
        return rows.sorted { a, b in
            let first = cmp(key(a, by), key(b, by))
            if first != 0 { return first < 0 }
            let daily = cmp(key(a, "daily"), key(b, "daily"))
            if daily != 0 { return daily < 0 }
            if a.craft.name != b.craft.name { return a.craft.name < b.craft.name }
            return a.craft.spellId < b.craft.spellId
        }
    }

    /// Why a figure is what it is, or why it is unknown: the engine's sentence.
    static func why(_ r: RankedRecipeInfo, _ by: String) -> String {
        switch by {
        case "daily": return r.dailyWhy
        case "weekly": return r.weeklyWhy
        case "roi": return r.roiWhy
        case "payback": return r.paybackWhy
        case "liquidity": return r.liquidityWhy
        case "capital": return r.capitalWhy
        default: return r.eventWhy
        }
    }

    /// Whether starting it (its materials for a day, and its price when it is
    /// still to learn) fits the gold the plan may spend.
    static func fits(_ r: RankedRecipeInfo, budget: Int64?) -> Bool {
        guard let budget, let need = r.startCost else { return false }
        return need <= budget
    }

    /// `to learn · at auction 3g 80s`.
    static func learnChip(_ r: RankedRecipeInfo) -> String {
        let place: String
        switch r.learnSource ?? "" {
        case "auction": place = L("all'asta", "at auction")
        case "merchant": place = L("dal mercante", "from a merchant")
        case "trainer": place = L("dall'istruttore", "from the trainer")
        case "favor": place = L("a Favor", "for Favor")
        case "drop": place = L("cade nel mondo", "drops")
        default: place = ""
        }
        let price = r.learnPrice.map { " " + Fmt.coins($0) } ?? ""
        return L("da imparare", "to learn") + " · " + place + price
    }

    static func learnHelp(_ r: RankedRecipeInfo) -> String {
        let skill = r.skillRequired.map { [Lf("Serve abilità {skill_required}.", "Needs skill {skill_required}.", ["skill_required": "\($0)"])] } ?? []
        return (r.learnSources + skill).joined(separator: "\n")
    }
}

/// A recipe's figure for a sort, in a row or in its detail; an unknown one
/// in words (why on hover).
struct RankFigure: View {
    let r: RankedRecipeInfo
    let by: String
    var strong = false

    var body: some View {
        figure
            .font(strong ? Font.acBody.weight(.semibold).monospacedDigit() : Font.acBody.monospacedDigit())
            .help(RecipeRank.why(r, by))
    }

    @ViewBuilder
    private var figure: some View {
        switch by {
        case "daily":
            if let v = r.daily { Text(signedCoins: v).foregroundStyle(Color.signed(v)) } else { unknown }
        case "weekly":
            if let v = r.weekly { Text(signedCoins: v).foregroundStyle(Color.signed(v)) } else { unknown }
        case "roi":
            if let v = r.roi { Text(Fmt.percent(v * 100, signed: true, digits: 0)).foregroundStyle(Color.signed(v)) } else { unknown }
        case "payback":
            if let v = r.paybackDays { Text(Fmt.days(v)) } else { unknown }
        case "liquidity":
            if let v = r.soldPerDay { Text(Fmt.sales(v)) } else { unknown }
        case "capital":
            if let v = r.capital { Text(coins: v) } else { unknown }
        default:
            if let v = r.eventChange { Text(Fmt.percent(v, signed: true, digits: 0)).foregroundStyle(Color.signed(v)) } else { unknown }
        }
    }

    /// A recipe at a loss never pays back (a known one: the materials' gold
    /// never all comes back).
    private var never: Bool {
        by == "payback" && r.craft.complete && (r.toLearn ? r.craft.profit <= 0 : r.craft.profit < 0)
    }

    private var unknown: some View {
        Text(by == "events" ? L("non misurato", "not measured") : never ? L("mai", "never") : L("sconosciuto", "unknown"))
            .italic()
            .foregroundStyle(Color.faint)
    }
}

/// Every figure of the ranking for one recipe, each with why.
struct RankPanel: View {
    let r: RankedRecipeInfo

    var body: some View {
        Panel(title: L("In classifica", "Ranking")) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(RecipeRank.sorts, id: \.self) { by in
                    HStack {
                        Text(RecipeRank.label(by)).foregroundStyle(Color.muted)
                        Spacer()
                        if by == "liquidity", let sold = r.soldPerDay {
                            Text(Fmt.salesLine(sold) + (r.sellDays.map { " · " + L("lotto in", "batch in") + " " + Fmt.days($0) } ?? "")).monospacedDigit()
                        } else {
                            RankFigure(r: r, by: by)
                        }
                    }
                    .font(.acCallout)
                    .help(RecipeRank.why(r, by))
                }
                HStack {
                    Text(L("Rarità", "Rarity")).foregroundStyle(Color.muted)
                    Spacer()
                    Text(r.rare.map { $0 ? L("rara", "rare") : L("non rara", "not rare") } ?? L("non misurata", "not measured"))
                }
                .font(.acCallout)
                .help(r.rarityWhy)
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                ForEach(RecipeRank.sorts, id: \.self) { by in
                    why(RecipeRank.label(by), RecipeRank.why(r, by))
                }
                why(L("Rarità", "Rarity"), r.rarityWhy)
                if r.toLearn && !r.learnSources.isEmpty {
                    why(L("Dove impararla", "Where to learn it"), r.learnSources.joined(separator: " · "))
                }
            }
        }
    }

    private func why(_ label: String, _ text: String) -> some View {
        (Text(label + ": ").bold() + Text(text))
            .font(.acCaption)
            .foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct CraftDetail: View {
    let craft: Craft
    /// The recipe's figures in the list of every recipe, when it comes from it.
    var rank: RankedRecipeInfo? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(craft.name).font(.acTitle3.weight(.semibold))
                Text(verbatim: "\(Fmt.profession(craft.profession)) · \(L("produce", "makes")) \(Fmt.number(craft.expectedYield, digits: 1))× \(craft.productName)")
                    .font(.acCaption).foregroundStyle(Color.muted)
                Panel(title: L("Reagenti", "Reagents")) {
                    ForEach(craft.reagents) { r in
                        HStack {
                            Text("\(r.quantity)×")
                            Text(r.name)
                            if r.source == "vendor" { Text(L("mercante", "vendor")).font(.acCaption2).foregroundStyle(Color.muted) }
                            Spacer()
                            Text(coins: r.totalCost).monospacedDigit()
                        }
                        .font(.acCallout)
                        if let made = r.makeText {
                            Text(made).font(.acCaption).foregroundStyle(Color.muted).textSelection(.enabled)
                        }
                    }
                    Divider()
                    HStack { Text(L("Costo totale", "Total cost")).bold(); Spacer()
                        if craft.complete { Text(coins: craft.cost).monospacedDigit().bold() } else { Text(L("sconosciuto", "unknown")).foregroundStyle(Color.faint) }
                    }
                }
                Panel(title: L("Conti di una creazione", "Craft economics")) {
                    row(L("Prezzo di vendita unitario", "Unit sale price"), Fmt.coins(craft.saleUnit))
                    if let usual = craft.usualUnit {
                        row(L("Di solito si vende a", "It usually sells at"), Fmt.coins(usual))
                    }
                    if let counted = craft.countedUnit {
                        row(L("Contato qui, a metà tra i due", "Counted here, halfway between the two"), Fmt.coins(counted))
                    }
                    row(L("Deposito perso atteso", "Expected deposit loss"), Fmt.coins(craft.expectedDepositLoss))
                        .help(Fmt.glossary("deposito"))
                    row(L("Incassi all'asta (dopo il taglio della casa d'aste)", "Takings at auction (after the auction house cut)"), Fmt.coins(craft.revenueNet))
                    if let m = craft.merchantNet { row(L("Dal mercante", "From a merchant"), Fmt.coins(m)) }
                    if let de = craft.disenchantNet {
                        row(craft.disenchantObserved.map { Lf("Disincantato (in media, contati i tuoi: {disenchant_observed})", "Disenchanted (on average, yours counted: {disenchant_observed})", ["disenchant_observed": "\($0)"]) } ?? L("Disincantato (in media, stima)", "Disenchanted (on average, estimate)"), Fmt.coins(de))
                            .help(disenchantTitle(craft.disenchanter, craft.disenchantObserved))
                    }
                    row(L("Probabilità di vendita", "Sell-through"), Fmt.ratio(craft.sellThrough))
                    row(L("Venduti al giorno", "Sold per day"), Fmt.salesLine(craft.soldPerDay))
                    Divider()
                    HStack {
                        Text(L("Profitto per creazione", "Profit per craft")).bold()
                        if craft.outlet == "merchant" { Text(L("· venduto al mercante", "· sold to a merchant")).font(.acCaption).foregroundStyle(Color.muted) }
                        if craft.outlet == "disenchant" {
                            Text(craft.disenchanter.map { Lf("· da disincantare ({disenchanter})", "· to disenchant ({disenchanter})", ["disenchanter": "\($0)"]) } ?? L("· da disincantare", "· to disenchant"))
                                .font(.acCaption).foregroundStyle(Color.muted)
                        }
                        Spacer()
                        if craft.complete { MoneyText(copper: craft.profit, signed: true).bold() } else { Text(L("sconosciuto", "unknown")).foregroundStyle(Color.faint) }
                    }
                    if !craft.complete {
                        Text(L("Un reagente non ha un prezzo in questa casa d'aste né da un mercante: costo e profitto non si possono dire.", "A reagent has no price at this auction house nor from a merchant: the cost and the profit cannot be told."))
                            .font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    if craft.onlyToday {
                        Text(L("Rende solo al prezzo di oggi.", "It pays only at today's price.")).font(.acCaption).foregroundStyle(Color.muted)
                    }
                }
                WarningChips(codes: craft.warnings)
                if let rank { RankPanel(r: rank) }
            }
            .padding(16)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(Color.muted); Spacer(); Text(value).monospacedDigit() }.font(.acCallout)
    }
}

struct PlannerView: View {
    @EnvironmentObject var model: AppModel
    let characterId: String?
    @Kept("plan.budget") private var budget: Int64? = nil
    /// Asked for and not in yet.
    @State private var working = false
    @Kept("plan.bank") private var includeBank = true
    @State private var plan: Plan?
    @State private var failed = false
    /// When the plan on screen was worked out.
    @State private var computedAt: Date?

    /// What the reserve keeps aside: the plan may spend the rest of the
    /// gold (or of the budget), `cashAvailable` = gold × (1 − reserve).
    private func keptAside(_ p: Plan) -> Int64 {
        let r = model.settings?.plannerReserve ?? 0.25
        guard r > 0, r < 1 else { return 0 }
        return Int64((Double(p.cashAvailable) * r / (1 - r)).rounded())
    }

    /// Whether the plan shown is not the one the game gets: that one counts
    /// all the gold, the bank and the mail.
    private var narrowed: Bool { !model.demoMode && (budget != nil || !includeBank) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // The budget and the stock it may use: the plan follows both.
                    HStack(spacing: 10) {
                        Text(L("Budget", "Budget"))
                        BudgetField(title: L("vuoto = tutto l'oro", "empty = all gold"), budget: $budget)
                        Toggle(L("Usa banca e posta", "Use bank and mail"), isOn: $includeBank)
                            .help(L("Conta anche ciò che hai in banca, nella posta e gli acquisti in arrivo, come l'esportazione per il gioco.", "Also count what is in the bank, in the mail and purchases on their way, as the export to the game does."))
                        if working, plan != nil { ProgressView().controlSize(.small) }
                        Spacer()
                    }
                    if let p = plan {
                        TileGrid {
                            let kept = keptAside(p)
                            MetricTile(title: L("Puoi spendere", "You can spend"), copper: p.cashAvailable,
                                       detail: kept > 0 ? Lf("{kept} restano da parte (riserva)", "{kept} kept aside (reserve)", ["kept": "\(Fmt.coins(kept))"]) : L("niente resta da parte", "nothing kept aside"),
                                       help: Fmt.glossary("riserva"))
                            MetricTile(title: L("Il piano spende", "The plan spends"), copper: max(0, p.cashNeeded))
                            profitTile(p)
                        }
                        if let at = computedAt {
                            Text(Lf("Piano calcolato alle {built_at}.", "Plan built at {built_at}.", ["built_at": Fmt.date(at, date: .omitted)]))
                                .font(.acCaption).foregroundStyle(Color.muted)
                        }
                        if !p.crafts.isEmpty { cycle(p) }
                        Panel(title: L("Produzione", "Production"), help: L(
                            "Il piano condivide budget e scorte tra le ricette, riduce il prezzo atteso man mano che aumenti l'offerta e non supera la tua quota del volume giornaliero, a meno che di solito tu non ne venda di più. Compra e vendi sempre manualmente in gioco.",
                            "The plan shares budget and stock between recipes, lowers the expected price as you add supply and never exceeds your share of daily volume, unless you usually sell more. Always buy and sell manually in game."
                        )) {
                            let scale = RangeScale(p.crafts.map { $0.outcome })
                            ForEach(p.crafts) { c in
                                // A recipe opened from Today: its row marked.
                                craftRow(c, scale: scale)
                                    .padding(.vertical, 2)
                                    .background(model.craftingFocus == c.spellId ? Color.gold.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                    .id(c.spellId)
                            }
                            if p.crafts.isEmpty { Text(L("Niente da produrre con questi vincoli.", "Nothing to craft with these constraints.")).foregroundStyle(Color.muted) }
                        }
                        Panel(title: L("Lista della spesa", "Shopping list"), trailing: AnyView(HStack {
                            Button(L("Copia", "Copy")) { copy(p) }
                            Button(L("CSV…", "CSV…")) { Task { await exportCSV() } }
                            if Start.listGoesByItself(model.startFacts, character: characterId, played: model.playedMarket, market: model.market) {
                                // (The list with a budget, or without the bank, is
                                // this page's only: what the game gets is said.)
                                if !narrowed {
                                    Text(model.gameRestartNeeded
                                        ? L("Va nel gioco da sola: chiudi e riapri WoW per caricarla.", "It goes to the game by itself: quit and restart WoW to load it.")
                                        : L("Va nel gioco da sola: /reload per caricarla.", "It goes to the game by itself: /reload to load it.")).font(.acCaption).foregroundStyle(Color.muted)
                                }
                            } else {
                                Button(L("Esporta all'addon", "Export to addon")) { Task { await model.exportAddonData(characterId: characterId) } }
                            }
                        })) {
                            if narrowed {
                                Text(L("Nel gioco va il piano per tutto l'oro, con banca e posta: non questa lista.", "The game gets the plan for all your gold, bank and mail included: not this list.")).font(.acCaption).foregroundStyle(Color.muted)
                            }
                            ForEach(p.shopping) { s in
                                HStack(alignment: .firstTextBaseline) {
                                    Text("\(s.quantity)×").monospacedDigit().frame(width: 60, alignment: .trailing)
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack {
                                            Text(s.name)
                                            if s.fromVendor { Text(L("mercante", "vendor")).font(.acCaption2).foregroundStyle(Color.muted) }
                                            RowTags(tags: [Fmt.purpose("earn")])
                                        }
                                        if !s.usedFor.isEmpty {
                                            Text(L("per ", "for ") + s.usedFor.prefix(3).joined(separator: ", ")).font(.acCaption).foregroundStyle(Color.muted)
                                        }
                                        if let convert = s.convertText {
                                            Text(convert).font(.acCaption).foregroundStyle(Color.muted).textSelection(.enabled)
                                        }
                                        if let note = s.eventNote {
                                            Label(note, systemImage: "flag.2.crossed").font(.acCaption).foregroundStyle(Color.gold)
                                        }
                                    }
                                    Spacer()
                                    Text(coins: s.cost).monospacedDigit()
                                }
                            }
                            if p.shopping.isEmpty {
                                Text(p.crafts.isEmpty ? L("Niente da comprare.", "Nothing to buy.") : L("Hai già tutto quello che serve.", "You already have everything."))
                                    .foregroundStyle(Color.muted)
                            }
                        }
                        stockPanel(p)
                        ForEach(p.notes, id: \.self) { Text("· " + $0).font(.acCaption).foregroundStyle(Color.muted) }
                    } else if prices != .arrived {
                        withoutPrices
                    } else {
                        // Being worked out, or it failed: the page asks for it by itself.
                        ListGap(answered: false, failed: failed, retry: { await load() }) { EmptyView() }
                    }
                }
                .padding(16)
            }
            .task(id: "\(model.revision)|\(characterId ?? "")|\(budget.map { "\($0)" } ?? "")|\(includeBank)") {
                await load()
                // The recipe opened from another page: shown, then unmarked.
                if let focus = model.craftingFocus, plan?.crafts.contains(where: { $0.spellId == focus }) == true {
                    withAnimation { proxy.scrollTo(focus, anchor: .center) }
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    model.craftingFocus = nil
                }
            }
        }
    }

    /// The plan is worked out from the auction house's prices.
    private var prices: Start.PricesStep { Start.pricesStep(model.startFacts) }

    /// Before the first prices are in (the download can take a minute), or
    /// when it failed: said here, in place of the plan.
    @ViewBuilder
    private var withoutPrices: some View {
        if prices == .coming {
            EmptyState(icon: "function", art: .anvil, title: L("I prezzi stanno arrivando", "The prices are on their way"),
                       message: L("Il piano compare qui appena ci sono i prezzi della tua casa d'aste.", "The plan shows here as soon as your auction house's prices are in."))
        } else {
            EmptyState(icon: "function", art: .anvil, title: L("Prezzi non scaricati", "Prices not downloaded"),
                       message: L("Il piano compare qui appena ci sono i prezzi della tua casa d'aste.", "The plan shows here as soon as your auction house's prices are in."),
                       action: (title: L("Riprova", "Try again"), run: { Task { await model.refresh(force: true) } }))
        }
    }

    private func load() async {
        // No prices, no plan to ask for: the page says so (the data that
        // arrive bump the revision, and this runs again).
        guard prices == .arrived else {
            plan = nil
            computedAt = nil
            return
        }
        let market = model.market
        let character = characterId
        let budget = self.budget
        let bank = includeBank
        working = true
        let answer = await model.call { try $0.productionPlan(market: market, characterId: character, budget: budget, includeBank: bank) }
        guard !Task.isCancelled else { return }
        working = false
        failed = answer == nil
        // (After a failure the last plan stays, with its own time.)
        if let answer {
            plan = answer
            computedAt = Date()
        }
    }

    /// A batch of the plan on one row: `12×`, the recipe (a flag when an
    /// event moves it, the event in its tooltip), what cut it short and how
    /// long it takes to sell as tags, what it spends, then the profit's
    /// median and its range bar on the plan's scale; under it what to make
    /// first. The band in full coins, its odds and the sentence on the units already on sale are
    /// the tooltip.
    private func craftRow(_ c: PlannedCraft, scale: RangeScale) -> some View {
        let toDisenchant: RowTag? = c.outlet == "disenchant" ? RowTag(text: L("da disincantare", "to disenchant"), color: .purposeDeal) : nil
        let tags: [RowTag] = [Fmt.purpose("earn"), toDisenchant, Fmt.limitTag(stop: "", limit: c.limit), Fmt.sellDaysTag(c.sellDays)].compactMap { $0 }
        let who: String? = c.outlet == "disenchant"
            ? (c.disenchanter.map { Lf("Lo disincanta {disenchanter}: rende in media più che venderlo. Polveri, essenze e frammenti si vendono all'asta.", "{disenchanter} disenchants it: on average it gives more than selling it. The dust, essences and shards sell at auction.", ["disenchanter": "\($0)"]) }
                ?? L("Disincantato rende in media più che venderlo.", "Disenchanted it gives more than selling it, on average."))
            : nil
        let tip = ([c.name] + Fmt.outcomeTip(c.outcome, fallback: c.expectedProfit) + [c.sellText, who].compactMap { $0 }).joined(separator: "\n")
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Text(verbatim: "\(c.crafts)×").monospacedDigit().frame(width: 44, alignment: .trailing)
                Text(c.name).lineLimit(1).truncationMode(.tail).help(c.name)
                if let note = c.eventNote {
                    Image(systemName: "flag.2.crossed").font(.acCaption).foregroundStyle(Color.gold).help(note)
                        .accessibilityLabel(note)
                }
                RowTags(tags: tags)
                Spacer(minLength: 8)
                Text(L("spendi ", "spend ") + Fmt.compactCoins(c.cash)).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1).fixedSize()
                    .help(L("spendi ", "spend ") + Fmt.coins(c.cash))
                OutcomeText(outcome: c.outcome, fallback: c.expectedProfit, loss: true, scale: scale, tip: tip)
            }
            // What to make first, under the recipe's name.
            if let made = c.makeText {
                Text(made).font(.acCaption).foregroundStyle(Color.muted).textSelection(.enabled).padding(.leading, 52)
            }
        }
    }

    /// The plan's expected profit: its median in compact money with the
    /// band under it once the house's tables passed their test (how often
    /// it loses from 2 in 10, the player's own results behind it), else the
    /// mean with why there is none; the profit as before when the plan has
    /// no outcome. The band in full coins is the tooltip.
    @ViewBuilder
    private func profitTile(_ p: Plan) -> some View {
        let tip = Fmt.outcomeTip(p.outcome, fallback: p.expectedProfit).joined(separator: "\n")
        if let parts = Fmt.bandParts(p.outcome) {
            let under: [String?] = [parts.range, Fmt.lossLine(p.outcome), Fmt.ownTag(p.outcome)]
            let detail = under.compactMap { $0 }.joined(separator: " · ")
            // In a Group: the tile has a `help` of its own (the "?").
            Group {
                MetricTile(title: L("Guadagno previsto", "Expected gain"), value: parts.median, detail: detail, tint: Color.signed(p.outcome?.p50 ?? 0))
            }
            .help(tip)
        } else {
            let value = p.outcome?.mean ?? p.expectedProfit
            Group {
                MetricTile(title: L("Guadagno previsto", "Expected gain"), value: Fmt.compactCoins(value, signed: true), detail: Fmt.evidenceTag(p.outcome), tint: Color.signed(value))
            }
            .help(tip)
        }
    }

    /// The plan as three steps, one line of data each; how each is done in
    /// game is behind "Come farlo in gioco", the same as on Today.
    private func cycle(_ p: Plan) -> some View {
        let buying = p.shopping.filter { !$0.fromVendor }.count
        let vendor = p.shopping.filter { $0.fromVendor }.count
        let crafts = p.crafts.reduce(0) { $0 + Int($1.crafts) }
        // The median only: the tile above has its range.
        let profit = Fmt.compactCoins(Fmt.median(p.outcome, fallback: p.expectedProfit), signed: true)
        return Panel(title: L("Il giro: compra, crea, vendi", "The cycle: buy, craft, sell"), help: GameHowTo.text, helpLabel: GameHowTo.title) {
            VStack(alignment: .leading, spacing: 10) {
                step(1, L("Compra i reagenti", "Buy the reagents"),
                     vendor > 0
                        ? Lf("{buying} all'asta, {vendor} dal mercante · spendi {need}", "{buying} at the auction house, {vendor} from a vendor · spend {need}", ["buying": "\(buying)", "vendor": "\(vendor)", "need": Fmt.coins(max(0, p.cashNeeded))])
                        : Lf("{buying} all'asta · spendi {need}", "{buying} at the auction house · spend {need}", ["buying": "\(buying)", "need": Fmt.coins(max(0, p.cashNeeded))]))
                step(2, L("Crea", "Craft"),
                     (Lang.isOne(Int(crafts)) ? Lf("{n} creazione: ", "{n} craft: ", ["n": "\(crafts)"]) : Lf("{n} creazioni: ", "{n} crafts: ", ["n": "\(crafts)"])) + p.crafts.prefix(3).map { "\($0.crafts)× \($0.name)" }.joined(separator: ", "))
                step(3, L("Vendi", "Sell"),
                     Lf("Guadagno previsto {gain} · prezzo già scritto in gioco", "Expected gain {gain} · price written in game", ["gain": "\(profit)"]))
            }
        }
    }

    private func step(_ n: Int, _ title: String, _ summary: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.acHeadline.monospacedDigit()).foregroundStyle(Color.gold)
                .frame(width: 24, height: 24).background(Color.gold.opacity(0.14), in: Circle())
            Text(title).font(.acCallout.weight(.semibold))
            Text(summary).font(.acCallout).foregroundStyle(Color.muted).lineLimit(1).help(summary)
        }
    }

    private func exportCSV() async {
        let market = model.market
        let character = characterId
        let budget = self.budget
        let bank = includeBank
        guard let csv = await model.call({ try $0.productionPlanCsv(market: market, characterId: character, budget: budget, includeBank: bank) }) else { return }
        if GameFolder.saveText(csv, suggestedName: L("lista-della-spesa.csv", "shopping-list.csv")) {
            model.status = L("Lista esportata.", "List exported.")
        }
    }

    private func copy(_ p: Plan) {
        let text = p.shopping.map { "\($0.quantity)x \($0.name) — \(Fmt.money($0.cost))" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.status = L("Lista copiata.", "List copied.")
    }
}

extension PlannerView {
    /// What the plan takes from what the character owns, and how fresh that
    /// inventory is: a bank seen days ago may no longer hold those reagents.
    func stockPanel(_ p: Plan) -> some View {
        Panel(title: L("Dalle tue scorte", "From your stock"),
              help: L("Borse, banca e posta si aggiornano quando l'addon le vede: apri banca e posta in gioco, poi /reload.", "Bags, bank and mail update when the addon sees them: open the bank and the mailbox in game, then /reload.")) {
            HStack(spacing: 14) {
                if let name = p.characterName { Text(name).font(.acCallout.weight(.medium)) }
                ForEach(p.stockSeen, id: \.section) { s in
                    Label(Fmt.location(s.section) + ": " + (s.at.map { Fmt.age($0) } ?? L("mai vista", "never seen")), systemImage: s.at == nil ? "exclamationmark.circle" : "clock")
                        .font(.acCaption)
                        .foregroundStyle(s.at == nil ? Color.caution : Color.muted)
                }
            }
            if p.fromStock.isEmpty {
                Text(L("Il piano non usa nulla delle tue scorte.", "The plan uses nothing from your stock.")).font(.acCallout).foregroundStyle(Color.muted)
            }
            ForEach(p.fromStock, id: \.itemId) { s in
                HStack {
                    Text("\(s.quantity)×").monospacedDigit().frame(width: 60, alignment: .trailing)
                    Text(s.name)
                    Spacer()
                }
            }
        }
    }
}

struct CharacterPicker: View {
    @EnvironmentObject var model: AppModel
    @Binding var selection: String?
    /// What no choice means on this page.
    var noneLabel = L("Tutti i personaggi", "All characters")
    @State private var characters: [CharacterSummary] = []

    var body: some View {
        Picker(L("Personaggio", "Character"), selection: $selection) {
            Text(noneLabel).tag(String?.none)
            ForEach(characters) { c in Text(c.name).tag(String?.some(c.id)) }
        }
        .frame(width: 280)
        .task(id: model.revision) { characters = await model.call { try $0.characters() } ?? [] }
    }
}


/// Every material the characters own, with its best use.
struct StockAdviceView: View {
    @EnvironmentObject var model: AppModel
    @State private var advice: [StockAdviceInfo] = []
    @State private var loaded = false
    @State private var failed = false
    /// Column-header sorting; empty keeps the engine's order.
    @Kept("stock.order") private var adviceOrder: [KeyPathComparator<StockAdviceInfo>] = []

    private var adviceRows: [StockAdviceInfo] {
        adviceOrder.isEmpty ? advice : advice.sorted(using: adviceOrder)
    }

    var body: some View {
        Group {
            if !advice.isEmpty {
                // One line per row: who holds it, the whole advice and the
                // sale's band in full coins are the tooltips.
                let scale = Self.scale(advice)
                Table(adviceRows, sortOrder: $adviceOrder) {
                    TableColumn(L("Materiale", "Material"), value: \.name) { a in
                        // What the advice is worth only in the tooltip: one
                        // figure per stack, its takings.
                        Text(a.name).lineLimit(1)
                            .help([a.name, StockAdviceView.holders(a), Lf("Valore del consiglio: {value}", "What this advice is worth: {value}", ["value": "\(Fmt.coins(a.value))"])]
                                .filter { !$0.isEmpty }.joined(separator: "\n"))
                    }
                    .width(min: 140, ideal: 190, max: 260)
                    TableColumn(L("Quantità", "Qty"), value: \.quantity) { a in Text("\(a.quantity)").numeric() }.width(56)
                    TableColumn(L("Consiglio", "Advice"), value: \.adviceActionSortKey) { a in
                        HStack(spacing: 4) {
                            Chip(text: Fmt.stockAction(a.action), color: Fmt.stockColor(a.action))
                            RowTags(tags: StockAdviceView.tags(a))
                                .help(L("Durata dell'asta e quanto presto vende", "Length of the auction and how soon it sells"))
                        }
                    }
                    .width(min: 80, ideal: 190)
                    // What the units held were bought for, beside what they
                    // net today, under the advice.
                    TableColumn(L("Cosa fare", "What to do"), value: \.adviceActionSortKey) { a in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(StockAdviceView.short(a)).font(.acCallout).lineLimit(1)
                            if let convert = a.convertText {
                                Text(verbatim: convert).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                            }
                            if let path = StockAdviceView.path(a) {
                                Text(verbatim: path).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                            }
                            if let paid = StockAdviceView.paid(a) {
                                Text(verbatim: paid).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                            }
                        }
                        .help([StockAdviceView.detail(a), a.convertText ?? "", StockAdviceView.path(a) ?? "", StockAdviceView.paid(a) ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"))
                    }
                    .width(min: 180, ideal: 240)
                    // One figure per stack: what a sale takes in after the
                    // cut, its median and its range bar; for other advice
                    // what a sale would take in, in grey.
                    TableColumn(L("Incassi (dopo il taglio)", "Takings (after the cut)"), value: \.adviceTakingsSortKey) { a in
                        if a.action == "sell" {
                            StockAdviceView.figure(a, scale: scale).numeric()
                        } else {
                            Text(coins: a.sellNet).numeric().foregroundStyle(Color.muted)
                        }
                    }
                    .width(min: 110, ideal: 140)
                }
            } else {
                ListGap(answered: loaded, failed: failed, retry: { await load() }) {
                    EmptyState(icon: "shippingbox", art: .satchel, title: L("Nessuna scorta da valutare", "No stock to assess"),
                               message: L("Servono borse, banca e posta lette dall'addon.", "It needs bags, bank and mail read by the addon."),
                               action: model.gameAction,
                               help: L("Importa i personaggi con l'addon (borse, banca e posta) e aggiorna il mercato: qui comparirà, per ogni materiale, se conviene usarlo in una creazione, venderlo o tenerlo.",
                                       "Import your characters with the addon (bags, bank and mail) and refresh the market: for each material you will see whether to craft it, sell it or keep it."),
                               prominent: false)
                }
            }
        }
        .task(id: "\(model.revision)|\(model.market.house)") { await load() }
    }

    private func load() async {
        let market = model.market
        let answer = await model.call { try $0.stockAdvice(market: market) }
        guard !Task.isCancelled else { return }
        failed = answer == nil
        if let answer {
            advice = answer
            loaded = true
        }
    }

    /// A material that goes into a craft, in the player's words: `15
    /// Moonpetal: crea 5× Draught of Clarity` (never `Crea 49× Moonpetal`
    /// on a raw material).
    static func useWords(_ a: StockAdviceInfo) -> String {
        guard let c = a.craft else { return a.name }
        let used = c.materialUsed > 0 ? min(c.materialUsed, a.quantity) : a.quantity
        return Lf("{used_units} {name}: crea {crafts}× {recipe}", "{used_units} {name}: craft {crafts}× {recipe}", ["used_units": "\(Fmt.int(used))", "name": "\(a.name)", "crafts": "\(Fmt.int(c.crafts))", "recipe": "\(c.recipe)"])
    }

    /// The advice in a few words, its amount in compact money and without
    /// a sale's band (the row's figure): `Usa 15 Moonpetal: crea 5×
    /// Draught of Clarity · +91s rispetto a venderli`, `Al mercante · 12s`,
    /// `Vendi a 24 h, in circa 11 ore`, `Tienila`.
    static func short(_ a: StockAdviceInfo) -> String {
        switch a.action {
        case "craft":
            guard let c = a.craft else { return Fmt.stockAction(a.action) }
            let gain = Fmt.compactCoins(c.totalGain, signed: true)
            return Lf("Usa {craft_use_words} · {total_gain} rispetto a venderli", "Use {craft_use_words} · {total_gain} over selling them", ["craft_use_words": "\(useWords(a))", "total_gain": "\(gain)"])
        case "vendor":
            return L("Al mercante", "To a vendor") + (a.vendorValue.map { " · " + Fmt.compactCoins($0) } ?? "")
        case "sell":
            if let hours = a.durationHours {
                // The hours only when it sells within the day: otherwise
                // its tag says it takes two or three listings.
                let when = a.speed == "within_day" ? (a.sellHours.map { ", in " + Fmt.aboutHours($0) } ?? "") : ""
                return Lf("Vendi a {hours} h{when}", "Sell for {hours} h{when}", ["hours": "\(hours)", "when": "\(when)"])
            }
            return L("All'asta", "At auction") + (a.daysToSell.map { " · " + Fmt.days($0) } ?? "")
        default:
            if let path = a.pathText { return path }
            if let d = a.daysToSell, d > 14 { return Lf("Tienila · {d} per venderla", "Keep it · {d} to sell", ["d": "\(Fmt.days(d))"]) }
            return L("Tienila", "Keep it")
        }
    }

    /// What the units held were bought for beside what one nets today, in
    /// one short line: `Pagate 14s l'una · oggi ne ricavi 13s: −1g in
    /// tutto` (and how many of them, when the purchases cover only part).
    /// Nil when no purchase is known. It informs only: what was paid is
    /// sunk, the advice weighs today's options alone.
    static func paid(_ a: StockAdviceInfo) -> String? {
        guard let unit = a.paidUnit, a.paidUnits > 0 else { return nil }
        let part = a.paidUnits < a.quantity ? Lf(" ({paid_units} di {quantity})", " ({paid_units} of {quantity})", ["paid_units": "\(a.paidUnits)", "quantity": "\(a.quantity)"]) : ""
        let paid = Lf("Pagate {paid_unit} l'una{part}", "Paid {paid_unit} each{part}", ["paid_unit": "\(Fmt.coins(unit))", "part": "\(part)"])
        guard let net = a.netUnit, let diff = a.paidDiff else { return paid }
        return paid + Lf(" · oggi ne ricavi {net_unit}: {diff} in tutto", " · today they net {net_unit}: {diff} in all", ["net_unit": "\(Fmt.coins(net))", "diff": "\(Fmt.signedCoins(diff))"])
    }

    /// Who holds a material, and where: `Alt · Borse 20, Main · Banca 5`.
    static func holders(_ a: StockAdviceInfo) -> String {
        a.holders.map { "\($0.character) · \(Fmt.location($0.location)) \($0.quantity)" }.joined(separator: ", ")
    }

    /// A sale's tags: the length to post it for (`24 h`) and how soon it
    /// sells (`in giornata`, `2–3 giorni`, `lenta`). None for other advice.
    static func tags(_ a: StockAdviceInfo) -> [RowTag] {
        guard a.action == "sell" else { return [] }
        return Fmt.saleTags(hours: a.durationHours, speed: a.speed)
    }

    /// The scale the sales of a list share for their range bars.
    static func scale(_ advice: [StockAdviceInfo]) -> RangeScale {
        RangeScale(advice.filter { $0.action == "sell" }.map { $0.outcome })
    }

    /// The figure of a row: what a sale brings with its range bar, the gain
    /// of a craft over selling, what a vendor pays, else the stock's value.
    static func figure(_ a: StockAdviceInfo, scale: RangeScale?, tip: String? = nil) -> OutcomeText {
        switch a.action {
        case "sell":
            return OutcomeText(outcome: a.outcome, fallback: a.sellNet ?? a.value, signed: false, tinted: false, scale: scale, tip: tip)
        case "craft":
            if let c = a.craft {
                return OutcomeText(outcome: nil, fallback: c.totalGain, scale: scale, tip: tip)
            }
            return OutcomeText(outcome: nil, fallback: a.value, signed: false, tinted: false, scale: scale, tip: tip)
        case "vendor":
            return OutcomeText(outcome: nil, fallback: a.vendorValue ?? a.value, signed: false, tinted: false, scale: scale, tip: tip)
        default:
            return OutcomeText(outcome: nil, fallback: a.value, signed: false, tinted: false, scale: scale, tip: tip)
        }
    }

    /// A sale at auction with its length worked out, in one sentence for
    /// the tooltip: `Vendi 20× Y a 24 h: circa 3g 20s 5c (tra 2g 10s e 4g),
    /// in circa 11 ore.` Nil for other advice.
    static func sellSentence(_ a: StockAdviceInfo) -> String? {
        guard a.action == "sell", let hours = a.durationHours else { return nil }
        let net = saleValue(a).map { ": " + $0 } ?? ""
        // The hours only when it sells within the day: otherwise the row's
        // tag says it takes two or three listings.
        let when = a.speed == "within_day" ? (a.sellHours.map { ", in " + Fmt.aboutHours($0) } ?? "") : ""
        return Lf("Vendi {quantity}× {name} a {duration_hours} h{net}{when}.", "Sell {quantity}× {name} for {duration_hours} h{net}{when}.", ["quantity": "\(a.quantity)", "name": "\(a.name)", "duration_hours": "\(hours)", "net": "\(net)", "when": "\(when)"])
    }

    /// What a sale at auction brings, in full coins for the tooltip: `circa
    /// 3g 20s 5c (tra 2g 10s e 4g)` with the house's band (and the player's
    /// own results behind it: `· tarato su 12 tue vendite`), else the mean
    /// with why there is none (`circa 3g 20s (stima iniziale)`), else the
    /// net the advice counted; nil without any.
    static func saleValue(_ a: StockAdviceInfo) -> String? {
        if let band = Fmt.bandWords(a.outcome, signed: false) {
            let own = Fmt.ownTag(a.outcome).map { " · " + $0 } ?? ""
            return Lf("circa {band}", "about {band}", ["band": "\(band)"]) + own
        }
        if let o = a.outcome, let tag = Fmt.evidenceTag(o) {
            return Lf("circa {mean} ({tag})", "about {mean} ({tag})", ["mean": "\(Fmt.coins(o.mean))", "tag": "\(tag)"])
        }
        return a.sellNet.map { Lf("circa {band}", "about {band}", ["band": "\(Fmt.coins($0))"]) }
    }

    /// Whether waiting three days fetches more, for a sale at auction:
    /// `Aspettare: tra tre giorni vale di più 6 volte su 10.` Nil without
    /// the odds (they come with the house's ranges).
    static func waitSentence(_ a: StockAdviceInfo) -> String? {
        guard a.action == "sell", let n = a.waitTenths else { return nil }
        return Lf("Aspettare: tra tre giorni {odds}.", "Wait: in three days {odds}.", ["odds": Fmt.timesInTen(n, verb: L("vale di più", "it is worth more"))])
    }

    /// The units held beyond the row's that a path to 300 takes; nil when it
    /// takes none, or all (then it is the advice itself).
    static func path(_ a: StockAdviceInfo) -> String? {
        a.action == "keep" ? nil : a.pathText
    }

    static func detail(_ a: StockAdviceInfo) -> String {
        switch a.action {
        case "craft":
            guard let c = a.craft else { return "" }
            let sold = Fmt.salesLine(c.productSoldPerDay)
            var s = Lf("Usa {craft_use_words} con {crafter} ({total_gain} rispetto a venderli). Il mercato ne compra {sold}: di più non conviene.", "Use {craft_use_words} with {crafter} ({total_gain} over selling them). The market buys {sold}: more does not pay.", ["craft_use_words": "\(useWords(a))", "crafter": "\(c.crafter)", "total_gain": "\(Fmt.signedCoins(c.totalGain))", "sold": "\(sold)"])
            if c.materialUsed < a.quantity {
                let rest = a.quantity - c.materialUsed
                if let d = a.daysToSell, d <= 14 {
                    s += " " + Lf("Gli altri {rest} vendili all'asta.", "Sell the other {rest} at auction.", ["rest": "\(rest)"])
                } else {
                    s += " " + Lf("Gli altri {rest} tienili.", "Keep the other {rest}.", ["rest": "\(rest)"])
                }
            }
            if c.shipToCrafter { s += " " + Lf("Spediscilo prima a {crafter}.", "Mail it to {crafter} first.", ["crafter": "\(c.crafter)"]) }
            if c.needsBuying { s += " " + L("Serve comprare altri reagenti.", "Other reagents must be bought.") }
            return s
        case "vendor":
            return L("Il mercante paga più della casa d'aste.", "A vendor pays more than the auction house.")
        case "sell":
            // The length to post it for and how long the lot takes, when the
            // engine worked them out.
            if let sentence = sellSentence(a) { return waitSentence(a).map { sentence + " " + $0 } ?? sentence }
            let days = a.daysToSell.map { Fmt.days($0) } ?? "—"
            let sentence = Lf("Vendila all'asta: al ritmo a cui il mercato compra, con quelle già in vendita, se ne va in {days}.", "Sell it at auction: at the pace the market buys, with what is already listed, it goes in {days}.", ["days": "\(days)"])
            return waitSentence(a).map { sentence + " " + $0 } ?? sentence
        default:
            if let path = a.pathText { return path }
            if let d = a.daysToSell, d > 14 {
                return Lf("Tienila: con quelle già in vendita servirebbero {days_to_sell} per venderla tutta.", "Keep it: with what is already listed, selling it all would take {days_to_sell}.", ["days_to_sell": "\(Fmt.days(d))"])
            }
            // (No source tells its sales here: that nobody buys it is not
            // known.)
            if a.sellNet != nil, !a.salesKnown {
                return L("Tienila: quanto si venda qui non si sa ancora.", "Keep it: how much of it sells here is not known yet.")
            }
            if a.sellNet != nil {
                return L("Tienila: nessuno la sta comprando all'asta in questo momento.", "Keep it: nobody is buying it at auction right now.")
            }
            return L("Tienila: nessun prezzo affidabile al momento.", "Keep it: no reliable price right now.")
        }
    }
}

/// A piece of stock advice on one row (Today, Overview): what to do as a
/// chip (`Usa` for a material that goes into a craft), `20× Item` (`15
/// Moonpetal: crea 5× Draught of Clarity` for a craft), what it is for and
/// a sale's length and speed as tags, then its figure: what the sale takes
/// in after the cut with its range bar, a craft's gain over selling, what a
/// vendor pays. The whole advice and who holds it are the tooltip; a click
/// opens the item.
struct StockAdviceRow: View {
    @EnvironmentObject var model: AppModel
    let advice: StockAdviceInfo
    var scale: RangeScale? = nil

    var body: some View {
        let a = advice
        let craft = a.action == "craft" && a.craft != nil
        let label = a.action == "sell" ? L("Incassi (dopo il taglio della casa d'aste).", "Takings (after the auction house cut).")
            : craft ? L("In più rispetto a venderli.", "Over selling them.") : ""
        let tip = [a.name, label, StockAdviceView.detail(a), a.convertText ?? "", StockAdviceView.path(a) ?? "", StockAdviceView.paid(a) ?? "", StockAdviceView.holders(a)].filter { !$0.isEmpty }.joined(separator: "\n")
        Button { model.openItem(a.itemId, name: a.name) } label: {
            HStack(spacing: 8) {
                Chip(text: Fmt.stockAction(a.action), color: Fmt.stockColor(a.action))
                    .frame(width: 64, alignment: .leading)
                Text(verbatim: craft ? StockAdviceView.useWords(a) : "\(Fmt.int(a.quantity))× \(a.name)").font(.acCallout.weight(.medium)).lineLimit(1)
                RowTags(tags: StockAdviceView.tags(a))
                Spacer(minLength: 8)
                StockAdviceView.figure(a, scale: scale, tip: tip).font(.acCallout)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }
}

/// Recipes as investments: every recipe item on sale here that a character
/// of the account could learn, with what it costs and in how long it pays
/// for itself. The same rule as the addon's tooltip on a recipe item.
struct RecipesToBuyView: View {
    @EnvironmentObject var model: AppModel
    @State private var offers: [RecipeOfferInfo] = []
    @State private var all = false
    @State private var loaded = false
    @State private var failed = false
    /// Column-header sorting; empty keeps the engine's order.
    @Kept("recipes.order") private var offerOrder: [KeyPathComparator<RecipeOfferInfo>] = []

    private var rows: [RecipeOfferInfo] { offers.filter { all || $0.verdict == "good" || $0.verdict == "slow" } }

    private var offerRows: [RecipeOfferInfo] {
        offerOrder.isEmpty ? rows : rows.sorted(using: offerOrder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer()
                Toggle(L("Anche quelle che non convengono", "Also those not worth it"), isOn: $all)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            if rows.isEmpty {
                ListGap(answered: loaded, failed: failed, retry: { await load() }) {
                    if offers.isEmpty {
                        EmptyState(
                            icon: "book.closed", art: .ledger,
                            title: L("Nessuna ricetta da comprare", "No recipe to buy"),
                            message: L("Niente in vendita per le professioni dei tuoi personaggi, o le professioni non sono ancora state lette.", "Nothing on sale for your characters' professions, or their professions are not read yet."),
                            action: fixAction,
                            help: L(
                                "Qui compaiono le ricette, gli schemi e le formule in vendita in questa casa, o dai mercanti che l'addon ha visto, che un tuo personaggio può usare. Servono il catalogo delle ricette (si scarica da solo) e i tuoi personaggi con le loro professioni (dall'addon o da Battle.net).",
                                "Here appear the recipes, patterns and formulas on sale in this house, or at the merchants the addon saw, that a character of yours can use. It needs the recipe catalogue (downloaded by itself) and your characters with their professions (from the addon or Battle.net)."
                            ),
                            prominent: false
                        )
                    } else {
                        // There are some, none worth its price: nothing is missing.
                        EmptyState(
                            icon: "book.closed", art: .ledger,
                            title: L("Nessuna ricetta si ripaga adesso.", "No recipe pays for itself right now."),
                            message: "",
                            action: (title: Lf("Mostra tutte ({sorted})", "Show all ({sorted})", ["sorted": "\(offers.count)"]), run: { all = true }),
                            prominent: false
                        )
                    }
                }
            } else {
                Table(offerRows, sortOrder: $offerOrder) {
                    TableColumn(L("Ricetta", "Recipe"), value: \.recipe) { o in
                        HStack(spacing: 8) {
                            ItemIcon(icon: o.icon, quality: o.quality, size: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Button(o.recipe) { model.openItem(o.itemId) }.buttonStyle(GoldLink())
                                Text(Fmt.profession(o.profession) + (o.skill.map { " · " + L("abilità", "skill") + " \($0)" } ?? "") + " · " + o.productName)
                                    .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                            }
                        }
                    }
                    TableColumn(L("Prezzo", "Price"), value: \.offerPriceSortKey) { o in
                        VStack(alignment: .trailing, spacing: 1) {
                            if o.source == "favor" {
                                Text("Favor \(o.favor ?? 0)").numeric()
                            } else {
                                Text(coins: o.price).numeric()
                            }
                            Text(Self.priceSource(o)).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                        }
                        .help(o.sources.joined(separator: "\n"))
                    }
                    .width(130)
                    TableColumn(L("Profitto a creazione", "Profit a craft"), value: \.offerProfitSortKey) { o in
                        if let p = o.profit { MoneyText(copper: p, signed: true).numeric() } else { Text("—").numeric() }
                    }
                    .width(110)
                    TableColumn(L("Venduti/giorno", "Sold/day"), value: \.offerSoldSortKey) { o in Text(Fmt.sales(o.soldPerDay)).numeric() }.width(90)
                    TableColumn(L("Si ripaga in", "Pays back in"), value: \.offerPaybackSortKey) { o in
                        Text(o.craftsToPayBack.map { Fmt.crafts(Int($0)) + (o.daysToPayBack.map { " · " + Fmt.days($0) } ?? "") } ?? "—").numeric()
                    }
                    .width(120)
                    TableColumn(L("Chi", "Who"), value: \.offerWhoSortKey) { o in
                        Text(!o.learners.isEmpty ? o.learners.joined(separator: ", ") : !o.later.isEmpty ? L("più avanti: ", "later: ") + o.later.joined(separator: ", ") : o.knownBy.joined(separator: ", "))
                            .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                    }
                    TableColumn(L("Giudizio", "Verdict"), value: \.offerVerdictSortKey) { o in
                        Chip(text: verdict(o.verdict), color: color(o.verdict)).help(([o.reason] + o.sources).joined(separator: "\n"))
                    }
                    .width(110)
                }
                .padding(.horizontal, 10)
            }
        }
        .padding(.bottom, 10)
        .task(id: "\(model.revision)|\(model.market.house)") { await load() }
    }

    private func load() async {
        let market = model.market
        let answer = await model.quietCall { try $0.recipeOffers(market: market) }
        guard !Task.isCancelled else { return }
        failed = answer == nil
        if let answer {
            offers = answer
            loaded = true
        }
    }

    /// What fills this tab: the game's professions.
    private var fixAction: (title: String, run: () -> Void) {
        model.gameAction
    }

    /// Where the price comes from, under it: the merchant (and how many it
    /// had), the trainer, the auction house; for Favor, who asks it.
    static func priceSource(_ o: RecipeOfferInfo) -> String {
        switch o.source {
        case "merchant": return o.merchant + (o.merchantLeft.map { Lf(" · ne aveva {merchant_left}", " · {merchant_left} left", ["merchant_left": "\($0)"]) } ?? "")
        case "trainer": return L("dall'istruttore", "from the trainer")
        case "favor": return o.favorMerchant
        default: return Lf("all'asta · {auctions} in vendita", "at auction · {auctions} on sale", ["auctions": "\(o.auctions)"])
        }
    }

    private func verdict(_ v: String) -> String {
        switch v {
        case "good": return L("Conviene", "Worth it")
        case "slow": return L("Lenta", "Slow")
        case "bad": return L("Non conviene", "Not worth it")
        case "known": return L("Già nota", "Known")
        default: return L("Da capire", "Unclear")
        }
    }

    private func color(_ v: String) -> Color {
        switch v {
        case "good": return .profit
        case "slow": return .caution
        case "bad": return .loss
        default: return .muted
        }
    }
}

extension RecipeOfferInfo: Identifiable { public var id: UInt32 { itemId } }

/// The cheapest way to 300 of each profession a character has not
/// finished, at today's prices: the same path the addon shows in game.
struct PathTo300View: View {
    @EnvironmentObject var model: AppModel
    let characterId: String?
    @State private var paths: [LevelingViewInfo] = []
    @Kept("path.pick") private var pick: String? = nil
    /// The profession a link opened the page on (Today's "Level a
    /// profession", a profession goal), taken from the model once: the
    /// next visit opens on the page's own choice.
    @Kept("path.linked") private var linked: String? = nil
    @State private var loaded = false
    @State private var failed = false

    /// The profession picked here, else a link's (none when it has no
    /// path here: the page says so), else the first.
    private var current: LevelingViewInfo? {
        if let pick, let v = paths.first(where: { $0.profession == pick }) { return v }
        if let linked { return paths.first(where: { $0.profession == linked }) }
        return paths.first
    }

    /// A link's profession, taken once: the model forgets it.
    private func takeLink() {
        guard let p = model.pathProfession else { return }
        linked = p
        pick = nil
        model.pathProfession = nil
    }

    var body: some View {
        Group {
            if let v = current {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.gap) {
                        if paths.count > 1 {
                            Picker("", selection: Binding(get: { v.profession }, set: { pick = $0 })) {
                                ForEach(paths, id: \.profession) { p in Text("\(p.professionName) \(p.skill)").tag(p.profession) }
                            }
                            .pickerStyle(.segmented)
                            .fixedSize()
                        }
                        TileGrid {
                            // Six tiles, one row: the crafts it takes are said with the skill.
                            MetricTile(title: L("Abilità", "Skill"), value: "\(v.skill) → \(v.to)", detail: "\(v.character) · \(v.professionName) · \(Fmt.crafts(Int(v.crafts)))")
                            headline(v)
                            MetricTile(
                                title: L("Da tenere da parte", "To keep aside"), copper: v.keepAside,
                                detail: v.spareCrafts > 0
                                    ? Lf("per stare tranquilli 19 volte su 20: anche {spare_crafts} creazioni in più; prima di rivendere", "to be safe 19 times in 20: {spare_crafts} more crafts too; before selling back", ["spare_crafts": "\(v.spareCrafts)"])
                                    : L("materiali, ricette e ranghi, prima di rivendere", "materials, recipes and ranks, before selling back")
                            )
                            MetricTile(title: L("Ricette e ranghi", "Recipes and ranks"), copper: v.costRecipes + v.rankCosts + v.rankFees, detail: L("compresi nel costo netto", "included in the net cost"))
                            MetricTile(title: L("Materiali", "Materials"), copper: v.costMaterials)
                            MetricTile(title: L("Rivendendo", "Selling back"), copper: v.recovered, tint: .profit)
                        }
                        if !v.stop.isEmpty {
                            Text(v.stop).font(.acCallout).foregroundStyle(Color.caution)
                        }
                        Panel(title: L("Le tappe", "The steps")) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(v.steps.enumerated()), id: \.offset) { _, step in
                                    PathStepRow(step: step)
                                    Divider()
                                }
                            }
                        }
                        if !v.shopping.isEmpty {
                            Panel(title: L("Da comprare", "To buy")) {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(v.shopping, id: \.itemId) { b in
                                        HStack {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Button(b.name) { model.openItem(b.itemId, name: b.name) }.buttonStyle(GoldLink())
                                                if let convert = b.convertText {
                                                    Text(convert).font(.acCaption).foregroundStyle(Color.muted).textSelection(.enabled)
                                                }
                                            }
                                            Spacer()
                                            Text(Fmt.int(b.quantity)).monospacedDigit()
                                            if b.short > 0 {
                                                Text(Lf("{short} non in vendita", "{short} not on sale", ["short": "\(b.short)"])).font(.acCaption).foregroundStyle(Color.caution)
                                            }
                                            Text(b.vendor ? L("mercante", "merchant") : L("asta", "auction")).font(.acCaption).foregroundStyle(Color.muted).frame(width: 70)
                                            Text(coins: b.total).monospacedDigit().frame(width: 100, alignment: .trailing)
                                        }
                                    }
                                }
                            }
                        }
                        ForEach(v.notes, id: \.self) { n in
                            Text("· " + n).font(.acCaption).foregroundStyle(Color.muted)
                        }
                    }
                    .padding(10)
                }
            } else {
                ListGap(answered: loaded, failed: failed, retry: { await load() }) {
                    EmptyState(
                        icon: "chart.line.uptrend.xyaxis", art: .flask,
                        title: emptyTitle,
                        message: L(
                            "Il percorso compare per ogni professione di un tuo personaggio non ancora al massimo: servono il personaggio (dall'addon o da Battle.net), il catalogo delle ricette e i prezzi di questa casa. In gioco lo stesso percorso è nel pannello accanto alla finestra della professione.",
                            "The path appears for every profession of a character of yours not at its top yet: it needs the character (from the addon or Battle.net), the recipe catalogue and this house's prices. In game the same path is in the panel beside the profession window."
                        ),
                        link: otherPaths
                    )
                }
            }
        }
        .onAppear(perform: takeLink)
        .onChange(of: model.pathProfession) { takeLink() }
        .task(id: "\(model.revision)|\(characterId ?? "")|\(model.market.house)") { await load() }
    }

    private func load() async {
        let market = model.market
        let character = characterId
        let answer = await model.quietCall { try $0.levelingPaths(market: market, characterId: character) }
        guard !Task.isCancelled else { return }
        failed = answer == nil
        if let answer {
            paths = answer
            loaded = true
        }
    }

    /// The empty page's title: the linked profession with no path here, or
    /// no path at all.
    private var emptyTitle: String {
        if let linked {
            return Lf("Nessun percorso per {profession}", "No path for {profession}", ["profession": Fmt.profession(linked)])
        }
        return L("Nessun percorso da mostrare", "No path to show")
    }

    /// The way to the page's own choice when the linked profession has no
    /// path here and others have one.
    private var otherPaths: (title: String, run: () -> Void)? {
        guard loaded, linked != nil, !paths.isEmpty else { return nil }
        return (title: L("Mostra gli altri percorsi", "Show the other paths"), run: { linked = nil })
    }

    /// Whether a path's products pay for it (its median, or mean, below
    /// zero: a positive figure is a cost).
    static func pathPays(_ v: LevelingViewInfo) -> Bool {
        Fmt.median(v.costOutcome, fallback: v.total) < 0
    }

    /// The cost as the headline says it: turned around when the path pays
    /// for itself, so the figure is what it brings.
    static func shownCost(_ cost: OutcomeInfo, pays: Bool) -> OutcomeInfo {
        guard pays else { return cost }
        var shown = cost
        shown.p10 = cost.p90.map { -$0 }
        shown.p50 = cost.p50.map { -$0 }
        shown.p90 = cost.p10.map { -$0 }
        shown.mean = -cost.mean
        return shown
    }

    /// The path's one headline: what it likely costs, everything included
    /// (materials, recipes, ranks) less what is sold back, its median with
    /// the band under it (the point figure without the house's bands).
    /// Titled by its sign: a red "Costo netto", or a green "Guadagno netto
    /// +X" when the products pay for the path.
    @ViewBuilder
    private func headline(_ v: LevelingViewInfo) -> some View {
        let pays = Self.pathPays(v)
        let title = pays ? L("Guadagno netto", "Net gain") : L("Costo netto", "Net cost")
        let tint: Color = pays ? .profit : .loss
        let n = Int(v.feesUnknown)
        let unread = n > 0 ? (Lang.isOne(n) ? Lf(" · istruttore non letto per {n} rango: non compreso", " · trainer not read for {n} rank: not included", ["n": "\(n)"]) : Lf(" · istruttore non letto per {n} ranghi: non compreso", " · trainer not read for {n} ranks: not included", ["n": "\(n)"])) : ""
        let what = L("probabile, con ricette e ranghi, meno ciò che rivendi", "likely, recipes and ranks included, less what you sell back") + unread
        let shown = v.costOutcome.map { Self.shownCost($0, pays: pays) }
        if let shown, let parts = Fmt.bandParts(shown, signed: pays) {
            Group {
                MetricTile(title: title, value: parts.median, detail: parts.range + " · " + what, tint: tint)
            }
            .help(Fmt.outcomeTip(shown, fallback: shown.mean, signed: pays).joined(separator: "\n"))
        } else {
            let value = shown?.mean ?? (pays ? -v.total : v.total)
            MetricTile(title: title, value: Fmt.compactCoins(value, signed: pays), detail: what, tint: tint)
        }
    }
}

struct PathStepRow: View {
    let step: LevelingStepInfo
    @State private var open = false

    @State private var alternatives = false

    var body: some View {
        if step.kind == "rank" {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(step.title).font(.acHeadline).foregroundStyle(Color.gold)
                    Text(Lf("da abilità {from}", "from skill {from}", ["from": "\(step.from)"])).font(.acCaption).foregroundStyle(Color.muted)
                    Spacer()
                    if !step.feeKnown {
                        Text(L("prezzo dell'istruttore non letto", "trainer's price not read")).font(.acCaption).foregroundStyle(Color.caution)
                    }
                    let fee = step.extraCost + (step.feeKnown ? step.fee : 0)
                    if fee > 0 { Text(coins: fee) }
                }
                ForEach(step.lines, id: \.self) { Text($0).font(.acCaption) }
            }
            .padding(10)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
        } else {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("\(step.from) → \(step.to)").font(.acCaption.monospacedDigit()).foregroundStyle(Color.muted).frame(width: 74, alignment: .leading)
                    Text(step.title).font(.acCallout.weight(.semibold))
                    Spacer()
                    Chip(text: learn, color: step.learn == "known" ? .profit : .gold)
                        .help(step.learnWhere)
                    Text(Fmt.crafts(Int(step.crafts))).monospacedDigit().frame(minWidth: 100, alignment: .trailing)
                        .help(Lf("Bastano 19 volte su 20: {crafts_95}", "Enough 19 times in 20: {crafts_95}", ["crafts_95": "\(step.crafts95)"]))
                    MoneyText(copper: -step.net, signed: true).frame(width: 110, alignment: .trailing)
                }
                Text(step.reagents.map { "\($0.quantity)× \($0.name)" }.joined(separator: " · ") + (step.made > 0 ? " — " + Lf("ne fai {made}: {to_auction} all'asta, {to_vendor} al mercante", "makes {made}: {to_auction} to auction, {to_vendor} to the merchant", ["made": "\(step.made)", "to_auction": "\(step.toAuction)", "to_vendor": "\(step.toVendor)"]) : ""))
                    .font(.acCaption).foregroundStyle(Color.muted).padding(.leading, 82)
                if open {
                    ForEach(step.lines.filter { $0 != step.altLine }, id: \.self) { Text($0).font(.acCaption).padding(.leading, 82) }
                }
                alternativesView.padding(.leading, 82)
            }
            .contentShape(Rectangle())
            .onTapGesture { open.toggle() }
        }
    }

    /// Folded under the step: the other recipes the path weighed for the
    /// stretch, with what each would cost more, and those it could not use.
    private var alternativesView: some View {
        let count = step.alternatives.count + step.excluded.count
        return VStack(alignment: .leading, spacing: 2) {
            Button {
                alternatives.toggle()
            } label: {
                Text((alternatives ? "▾ " : "▸ ") + L("Alternative considerate", "Alternatives considered") + (count > 0 ? " (\(count))" : ""))
                    .font(.acCaption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.gold)
            if alternatives {
                if step.alternatives.isEmpty {
                    Text(L("Nessun'altra ricetta nota fa tutto questo tratto.", "No other known recipe takes all of this stretch.")).font(.acCaption).foregroundStyle(Color.muted)
                }
                ForEach(step.alternatives, id: \.spellId) { a in
                    HStack {
                        Text(a.name).font(.acCaption)
                        Spacer()
                        Text(Self.alternativeText(a)).font(.acCaption.monospacedDigit()).foregroundStyle(a.extra > 0 ? Color.loss : Color.primary)
                    }
                }
                if !step.excluded.isEmpty {
                    Text(L("Non usabili qui", "Not usable here")).font(.acCaption.weight(.semibold))
                }
                ForEach(step.excluded, id: \.spellId) { x in
                    HStack {
                        Text(x.name).font(.acCaption)
                        Spacer()
                        Text(x.text).font(.acCaption).foregroundStyle(Color.muted)
                    }
                }
            }
        }
    }

    /// `+1g 66s, 2 creazioni in più (ricetta 20s compresa)`: what a weighed
    /// recipe would have cost the stretch more.
    static func alternativeText(_ a: LevelingAlternativeInfo) -> String {
        var parts = [a.extra == 0 ? L("stesso costo", "same cost") : Fmt.signedCoins(a.extra)]
        let n = Int(abs(a.extraCrafts))
        if a.extraCrafts > 0 { parts.append(Lang.isOne(n) ? Lf("{n} creazione in più", "{n} more craft", ["n": "\(n)"]) : Lf("{n} creazioni in più", "{n} more crafts", ["n": "\(n)"])) }
        if a.extraCrafts < 0 { parts.append(Lang.isOne(n) ? Lf("{n} creazione in meno", "{n} fewer craft", ["n": "\(n)"]) : Lf("{n} creazioni in meno", "{n} fewer crafts", ["n": "\(n)"])) }
        let text = parts.joined(separator: ", ")
        return a.recipeCost > 0 ? text + " " + Lf("(ricetta {recipe_cost} compresa)", "(recipe {recipe_cost} included)", ["recipe_cost": "\(Fmt.coins(a.recipeCost))"]) : text
    }

    private var learn: String {
        switch step.learn {
        case "known": return L("La conosci", "Known")
        case "trainer": return Lf("Dall'istruttore ({learn_skill})", "From the trainer ({learn_skill})", ["learn_skill": "\(step.learnSkill)"])
        case "trainer_estimated": return Lf("Dall'istruttore da {learn_skill}, da confermare", "From the trainer from {learn_skill}, to be confirmed", ["learn_skill": "\(step.learnSkill)"])
        case "vendor": return L("Dal mercante", "From a merchant")
        case "auction": return L("All'asta", "At auction")
        default: return step.learn
        }
    }
}

/// "Disenchanted by Liraen: on average, estimate" (and "34 of yours counted").
private func disenchantTitle(_ who: String?, _ observed: UInt32?) -> String {
    let basis = observed.map { Lf("in media, contati i tuoi disincanti: {observed}", "on average, your disenchants counted: {observed}", ["observed": "\($0)"]) }
        ?? L("in media, stima dalle regole del gioco", "on average, an estimate from the game's rules")
    return who.map { Lf("Lo disincanta {who}: {basis}.", "{who} disenchants it: {basis}.", ["who": "\($0)", "basis": "\(basis)"]) } ?? Lf("Da disincantare: {basis}.", "To disenchant: {basis}.", ["basis": "\(basis)"])
}
