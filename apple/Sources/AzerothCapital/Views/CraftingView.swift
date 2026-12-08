import AppKit
import SwiftUI
import CapitalCore

struct CraftingView: View {
    @EnvironmentObject var model: AppModel
    @State private var view: CapitalCore.CraftingView?
    private var characterId: String? { model.craftingCharacter }
    @State private var profession = ""
    @State private var knownOnly = true
    @State private var selection: UInt32?
    @State private var tab = UserDefaults.standard.string(forKey: "AzerothCapitalCraftingTab") ?? "planner"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                // The plan first: what to buy, craft and sell; then what to do
                // with what you own; every recipe last.
                Picker("", selection: $tab) {
                    Text(L("Piano", "Plan")).tag("planner")
                    Text(L("Le tue scorte", "Your stock")).tag("stock")
                    Text(L("Tutte le ricette", "All recipes")).tag("lab")
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .onChange(of: tab) { UserDefaults.standard.set(tab, forKey: "AzerothCapitalCraftingTab") }
                Spacer()
                CharacterPicker(selection: $model.craftingCharacter)
            }
            .padding(10)
            switch tab {
            case "lab": lab
            case "planner": PlannerView(characterId: characterId)
            default: StockAdviceView()
            }
        }
        .task(id: "\(model.revision)|\(characterId ?? "")|\(model.market.house)") { await load() }
    }

    private var filtered: [Craft] {
        (view?.crafts ?? []).filter { c in
            (!knownOnly || c.known) && (profession.isEmpty || c.profession == profession)
        }
    }

    private var lab: some View {
        VStack(spacing: 0) {
                HStack {
                    Picker(L("Professione", "Profession"), selection: $profession) {
                        Text(L("Tutte", "All")).tag("")
                        ForEach(view?.professions ?? [], id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    .frame(width: 240)
                    Toggle(L("Solo ricette note", "Known recipes only"), isOn: $knownOnly)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
                if filtered.isEmpty {
                    EmptyState(icon: "flask", title: L("Nessun craft da mostrare", "No crafts to show"),
                               message: L("Servono prezzi del mercato e ricette: aggiorna il mercato e apri le professioni in gioco (poi /reload e importa).", "Market prices and recipes are needed: refresh the market and open your professions in game (then /reload and import)."))
                } else {
                    Table(filtered, selection: $selection) {
                        TableColumn(L("Ricetta", "Recipe")) { c in
                            HStack(spacing: 6) {
                                if c.known { Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.profit).font(.caption) }
                                Text(c.name).lineLimit(1)
                            }
                        }
                        .width(min: 150, ideal: 220)
                        TableColumn(L("Costo", "Cost")) { c in Text(c.complete ? Fmt.money(c.cost) : "—").numeric() }
                        TableColumn(L("Ricavo netto", "Net revenue")) { c in Text(coins: c.revenueNet).numeric() }
                        TableColumn(L("Profitto", "Profit")) { c in MoneyText(copper: c.profit, signed: true) }
                        TableColumn(L("Margine", "Margin")) { c in Text(Fmt.ratio(c.margin)).numeric() }.width(70)
                        TableColumn(L("Al giorno", "Per day")) { c in Text(coins: c.dailyPotential).numeric() }
                        TableColumn(L("Note", "Notes")) { c in WarningChips(codes: c.warnings) }
                    }
                }
            }
        .frame(minWidth: 440)
        // The recipe's detail opens in the native inspector.
        .inspector(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            Group {
                if let id = selection, let c = filtered.first(where: { $0.spellId == id }) {
                    CraftDetail(craft: c)
                } else {
                    EmptyState(icon: "list.bullet.clipboard", title: L("Dettaglio ricetta", "Recipe detail"),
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
        view = await model.call { try $0.crafting(market: market, characterId: character) }
    }
}

struct CraftDetail: View {
    let craft: Craft

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(craft.name).font(.title3.weight(.semibold))
                Text(verbatim: "\(craft.profession.capitalized) · \(L("produce", "makes")) \(Fmt.number(craft.expectedYield, digits: 1))× \(craft.productName)")
                    .font(.caption).foregroundStyle(.secondary)
                Panel(title: L("Reagenti", "Reagents")) {
                    ForEach(craft.reagents) { r in
                        HStack {
                            Text("\(r.quantity)×")
                            Text(r.name)
                            if r.source == "vendor" { Text(L("mercante", "vendor")).font(.caption2).foregroundStyle(.secondary) }
                            Spacer()
                            Text(coins: r.totalCost).monospacedDigit()
                        }
                        .font(.callout)
                    }
                    Divider()
                    HStack { Text(L("Costo totale", "Total cost")).bold(); Spacer(); Text(coins: craft.cost).monospacedDigit().bold() }
                }
                Panel(title: L("Economia del craft", "Craft economics")) {
                    row(L("Prezzo di vendita unitario", "Unit sale price"), Fmt.money(craft.saleUnit))
                    row(L("Deposito perso atteso", "Expected deposit loss"), Fmt.money(craft.expectedDepositLoss))
                    row(L("Ricavo netto (dopo il taglio)", "Net revenue (after cut)"), Fmt.money(craft.revenueNet))
                    row(L("Probabilità di vendita", "Sell-through"), Fmt.ratio(craft.sellThrough))
                    row(L("Venduti al giorno", "Sold per day"), Fmt.number(craft.soldPerDay))
                    Divider()
                    HStack { Text(L("Profitto per craft", "Profit per craft")).bold(); Spacer(); MoneyText(copper: craft.profit, signed: true).bold() }
                }
                WarningChips(codes: craft.warnings)
            }
            .padding(16)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit() }.font(.callout)
    }
}

struct PlannerView: View {
    @EnvironmentObject var model: AppModel
    let characterId: String?
    @State private var budget: Int64?
    @State private var includeBank = true
    @State private var plan: Plan?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    MoneyField(title: L("Budget (vuoto = tutto l'oro)", "Budget (empty = all gold)"), copper: $budget)
                    Toggle(L("Usa banca e posta", "Use bank and mail"), isOn: $includeBank)
                        .help(L("Conta anche ciò che hai in banca, nella posta e gli acquisti in arrivo, come l'esportazione per il gioco.", "Also count what is in the bank, in the mail and purchases on their way, as the export to the game does."))
                    Spacer()
                    Button(L("Calcola piano", "Build plan")) { Task { await load() } }.buttonStyle(.borderedProminent)
                }
                if let p = plan {
                    TileGrid {
                        MetricTile(title: L("Disponibile", "Available"), value: Fmt.gold(p.cashAvailable), detail: L("dopo la riserva", "after reserve"))
                        MetricTile(title: L("Da spendere", "To spend"), value: Fmt.gold(p.cashNeeded))
                        MetricTile(title: L("Profitto atteso", "Expected profit"), value: Fmt.gold(p.expectedProfit), tint: Color.signed(p.expectedProfit))
                    }
                    if !p.crafts.isEmpty { cycle(p) }
                    Panel(title: L("Produzione", "Production")) {
                        ForEach(p.crafts) { c in
                            HStack(alignment: .firstTextBaseline) {
                                Text("\(c.crafts)×").monospacedDigit().frame(width: 44, alignment: .trailing)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(c.name)
                                    if let note = c.eventNote {
                                        Label(note, systemImage: "flag.2.crossed").font(.caption).foregroundStyle(Color.gold)
                                    }
                                }
                                Spacer()
                                Text(L("spesa ", "spend ") + Fmt.money(c.cash)).font(.caption).foregroundStyle(.secondary)
                                MoneyText(copper: c.expectedProfit, signed: true)
                            }
                        }
                        if p.crafts.isEmpty { Text(L("Niente da produrre con questi vincoli.", "Nothing to craft with these constraints.")).foregroundStyle(.secondary) }
                    }
                    Panel(title: L("Lista della spesa", "Shopping list"), trailing: AnyView(HStack {
                        Button(L("Copia", "Copy")) { copy(p) }
                        Button(L("CSV…", "CSV…")) { Task { await exportCSV() } }
                        Button(L("Esporta all'addon", "Export to addon")) { Task { await model.exportAddonData(characterId: characterId) } }
                    })) {
                        ForEach(p.shopping) { s in
                            HStack(alignment: .firstTextBaseline) {
                                Text("\(s.quantity)×").monospacedDigit().frame(width: 60, alignment: .trailing)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack {
                                        Text(s.name)
                                        if s.fromVendor { Text(L("mercante", "vendor")).font(.caption2).foregroundStyle(.secondary) }
                                    }
                                    if !s.usedFor.isEmpty {
                                        Text(L("per ", "for ") + s.usedFor.prefix(3).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                    }
                                    if let note = s.eventNote {
                                        Label(note, systemImage: "flag.2.crossed").font(.caption).foregroundStyle(Color.gold)
                                    }
                                }
                                Spacer()
                                Text(coins: s.cost).monospacedDigit()
                            }
                        }
                        if p.shopping.isEmpty { Text(L("Hai già tutto quello che serve.", "You already have everything.")).foregroundStyle(.secondary) }
                    }
                    stockPanel(p)
                    ForEach(p.notes, id: \.self) { Text("· " + $0).font(.caption).foregroundStyle(.secondary) }
                    Text(L(
                        "Il piano condivide budget e scorte tra le ricette, riduce il prezzo atteso man mano che aumenti l'offerta e non supera la tua quota del volume giornaliero. Compra e vendi sempre manualmente in gioco.",
                        "The plan shares budget and stock between recipes, lowers the expected price as you add supply and never exceeds your share of daily volume. Always buy and sell manually in game."
                    ))
                    .font(.caption).foregroundStyle(.secondary)
                } else {
                    EmptyState(icon: "function", title: L("Pianificatore di produzione", "Production planner"),
                               message: L("Indica il budget e calcola: il piano usa solo ricette che conosci.", "Set a budget and build: the plan only uses recipes you know."))
                }
            }
            .padding(16)
        }
        .task(id: "\(model.revision)|\(characterId ?? "")") { await load() }
    }

    private func load() async {
        let market = model.market
        let character = characterId
        let budget = self.budget
        let bank = includeBank
        plan = await model.call { try $0.productionPlan(market: market, characterId: character, budget: budget, includeBank: bank) }
    }

    /// The plan as three steps, and where each happens in the game.
    private func cycle(_ p: Plan) -> some View {
        let buying = p.shopping.filter { !$0.fromVendor }.count
        let vendor = p.shopping.filter { $0.fromVendor }.count
        let crafts = p.crafts.reduce(0) { $0 + Int($1.crafts) }
        return Panel(title: L("Il giro: compra, crea, vendi", "The cycle: buy, craft, sell")) {
            VStack(alignment: .leading, spacing: 10) {
                step(1, L("Compra i reagenti", "Buy the reagents"),
                     L("\(buying) all'asta" + (vendor > 0 ? ", \(vendor) dal mercante" : "") + " · \(Fmt.money(p.cashNeeded))",
                       "\(buying) at the auction house" + (vendor > 0 ? ", \(vendor) from a vendor" : "") + " · \(Fmt.money(p.cashNeeded))"),
                     L("In gioco: con Auctionator, scheda Shopping, lista \"Azeroth Capital · Spesa\" (quantità e prezzo massimo già impostati); senza, il nostro pannello all'asta, scheda Compra. I reagenti da mercante li compri col pannello accanto al mercante.",
                       "In game: with Auctionator, Shopping tab, list \"Azeroth Capital · Shopping\" (quantity and price ceiling set); without it, our auction panel, Buy tab. Vendor reagents come from the panel beside the merchant."))
                step(2, L("Crea", "Craft"),
                     L("\(crafts) craft: ", "\(crafts) crafts: ") + p.crafts.prefix(3).map { "\($0.crafts)× \($0.name)" }.joined(separator: ", "),
                     L("Gli acquisti arrivano per posta: raccoglili (pulsante Raccogli tutto accanto alla posta). Poi apri la professione: accanto compare \"da creare\" con questi craft, un clic per lotto.",
                       "Purchases arrive by mail: collect them (Collect all, beside the mailbox). Then open the profession: \"to craft\" appears beside it with these crafts, one click per batch."))
                step(3, L("Vendi", "Sell"),
                     L("Profitto atteso \(Fmt.money(p.expectedProfit))", "Expected profit \(Fmt.money(p.expectedProfit))"),
                     L("Metti all'asta i prodotti: con Auctionator, scheda Vendi; senza, il nostro pannello, scheda Vendi. Il tooltip dell'oggetto mostra il prezzo consigliato e il minimo sotto cui non scendere.",
                       "List the products: with Auctionator, Selling tab; without it, our panel, Sell tab. The item's tooltip shows the suggested price and the floor not to go below."))
            }
        }
    }

    private func step(_ n: Int, _ title: String, _ summary: String, _ how: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.headline.monospacedDigit()).foregroundStyle(Color.gold)
                .frame(width: 24, height: 24).background(Color.gold.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.callout.weight(.semibold))
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
                Text(how).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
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
        Panel(title: L("Dalle tue scorte", "From your stock")) {
            HStack(spacing: 14) {
                if let name = p.characterName { Text(name).font(.callout.weight(.medium)) }
                ForEach(p.stockSeen, id: \.section) { s in
                    Label(Fmt.location(s.section) + ": " + (s.at.map { Fmt.age($0) } ?? L("mai vista", "never seen")), systemImage: s.at == nil ? "exclamationmark.circle" : "clock")
                        .font(.caption)
                        .foregroundStyle(s.at == nil ? Color.caution : Color.secondary)
                }
            }
            if p.fromStock.isEmpty {
                Text(L("Il piano non usa nulla delle tue scorte.", "The plan uses nothing from your stock.")).font(.callout).foregroundStyle(.secondary)
            }
            ForEach(p.fromStock, id: \.itemId) { s in
                HStack {
                    Text("\(s.quantity)×").monospacedDigit().frame(width: 60, alignment: .trailing)
                    Text(s.name)
                    Spacer()
                }
            }
            Text(L("Borse, banca e posta si aggiornano quando l'addon le vede: apri banca e posta in gioco, poi /reload.", "Bags, bank and mail update when the addon sees them: open the bank and the mailbox in game, then /reload."))
                .font(.caption).foregroundStyle(.secondary)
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

    var body: some View {
        Group {
            if !advice.isEmpty {
                Table(advice) {
                    TableColumn(L("Materiale", "Material")) { a in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).lineLimit(1)
                            Text(a.holders.map { "\($0.character) · \(Fmt.location($0.location)) \($0.quantity)" }.joined(separator: ", "))
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .width(min: 160, ideal: 200, max: 260)
                    TableColumn(L("Quantità", "Qty")) { a in Text("\(a.quantity)").numeric() }.width(56)
                    TableColumn(L("Consiglio", "Advice")) { a in
                        Chip(text: Fmt.stockAction(a.action), color: Fmt.stockColor(a.action))
                    }
                    .width(80)
                    // The advice takes the room left, on up to four lines.
                    TableColumn(L("Cosa fare", "What to do")) { a in
                        Text(StockAdviceView.detail(a)).font(.callout).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                            .help(StockAdviceView.detail(a))
                    }
                    .width(min: 260)
                    TableColumn(L("Valore", "Value")) { a in Text(coins: a.value).numeric() }.width(90)
                    TableColumn(L("Venduto subito", "Sold as is")) { a in Text(coins: a.sellNet).numeric().foregroundStyle(.secondary) }.width(90)
                }
            } else if loaded {
                EmptyState(icon: "shippingbox", title: L("Nessuna scorta da valutare", "No stock to assess"),
                           message: L("Importa i personaggi con l'addon (borse, banca e posta) e aggiorna il mercato: qui comparirà, per ogni materiale, se conviene craftarlo, venderlo o tenerlo.",
                                      "Import your characters with the addon (bags, bank and mail) and refresh the market: for each material you will see whether to craft it, sell it or keep it."))
            } else {
                ProgressView().padding(40)
            }
        }
        .overlay(alignment: .bottom) {
            Text(L("Somma le scorte di tutti i personaggi di questa casa d'aste. Un craft è consigliato solo se rende almeno 50 argento e il 3% più che vendere i materiali, entro due giorni di vendite (un'asta lunga) e i cooldown. I craft condividono i reagenti: per un piano completo usa la scheda Piano.",
                   "Adds up the stock of every character of this auction house. A craft is advised only when it beats selling the materials by at least 50 silver and 3%, within two days of sales (one long auction) and cooldowns. Crafts share reagents: for a complete plan use the Plan tab."))
                .font(.caption2).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity).background(.bar)
        }
        .task(id: "\(model.revision)|\(model.market.house)") {
            let market = model.market
            advice = await model.call { try $0.stockAdvice(market: market) } ?? []
            loaded = true
        }
    }

    static func detail(_ a: StockAdviceInfo) -> String {
        switch a.action {
        case "craft":
            guard let c = a.craft else { return "" }
            let sold = Fmt.number(c.productSoldPerDay)
            var s = L("Crea \(c.crafts)× \(c.recipe) con \(c.crafter): +\(Fmt.money(c.totalGain)) rispetto a vendere. Il mercato ne compra circa \(sold) al giorno: di più non conviene.",
                      "Craft \(c.crafts)× \(c.recipe) with \(c.crafter): +\(Fmt.money(c.totalGain)) over selling. The market buys about \(sold) a day: more does not pay.")
            if c.materialUsed < a.quantity {
                let rest = a.quantity - c.materialUsed
                let used = c.materialUsed
                if let d = a.daysToSell, d <= 14 {
                    s += " " + L("Usa \(used) di questo materiale: gli altri \(rest) vendili all'asta.", "It uses \(used) of this material: sell the other \(rest) at auction.")
                } else {
                    s += " " + L("Usa \(used) di questo materiale: gli altri \(rest) tienili.", "It uses \(used) of this material: keep the other \(rest).")
                }
            }
            if c.shipToCrafter { s += " " + L("Spediscilo prima a \(c.crafter).", "Mail it to \(c.crafter) first.") }
            if c.needsBuying { s += " " + L("Serve comprare altri reagenti.", "Other reagents must be bought.") }
            return s
        case "vendor":
            return L("Il mercante paga più della casa d'aste.", "A vendor pays more than the auction house.")
        case "sell":
            let days = a.daysToSell.map { Fmt.days($0) } ?? "—"
            return L("Vendila all'asta: al ritmo a cui il mercato compra, con quelle già in vendita, se ne va in \(days).", "Sell it at auction: at the pace the market buys, with what is already listed, it goes in \(days).")
        default:
            if let d = a.daysToSell, d > 14 {
                return L("Tienila: con quelle già in vendita servirebbero \(Fmt.days(d)) per venderla tutta.", "Keep it: with what is already listed, selling it all would take \(Fmt.days(d)).")
            }
            if a.sellNet != nil {
                return L("Tienila: nessuno la sta comprando all'asta in questo momento.", "Keep it: nobody is buying it at auction right now.")
            }
            return L("Tienila: nessun prezzo affidabile al momento.", "Keep it: no reliable price right now.")
        }
    }
}
