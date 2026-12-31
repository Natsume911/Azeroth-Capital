import SwiftUI
import CapitalCore

/// A place the search finds by name: a section, a tab, a Production or
/// Settings tab, a setting. Its names in both languages and the words a
/// player would use ("flip", "arbitraggio", "percorso 1-300") are all
/// searched, whatever the language shown.
struct SearchDestination: Identifiable {
    enum Kind { case section, page, settings }

    let id: String
    let kind: Kind
    /// Italian, English.
    let name: (String, String)
    let words: String
    /// The section whose icon it shows (nil: Settings).
    let section: AppSection?
    /// Where it opens ("Commercio › Occasioni").
    let place: () -> String
    let open: @MainActor (AppModel) -> Void

    var title: String { L(name.0, name.1) }
}

/// What the search finds besides items and recipes. As the Windows app's
/// search.ts: keep the two lists alike.
enum SearchIndex {
    /// Lower case, no accents, words split on anything else: "Percorso
    /// 1-300" → "percorso 1 300".
    static func fold(_ text: String) -> String {
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let spaced = String(plain.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : " " })
        return spaced.split(separator: " ").joined(separator: " ")
    }

    private static func sectionNames(_ s: AppSection) -> (String, String) {
        switch s {
        case .today: return ("Oggi", "Today")
        case .market: return ("Mercato", "Market")
        case .professions: return ("Professioni", "Professions")
        case .trade: return ("Commercio", "Trade")
        case .explore: return ("Esplorazione", "Explore")
        case .wealth: return ("Patrimonio", "Wealth")
        case .settings: return ("Impostazioni", "Settings")
        }
    }

    private static func sectionWords(_ s: AppSection) -> String {
        switch s {
        case .today: return "cosa fare oggi what to do now prossima mossa next move piano di oggi today's plan giro cycle"
        case .market: return "prezzi prices asta aste auction auctions casa d'aste auction house liquidita liquidity storico history opportunita opportunities"
        case .professions: return "professione profession crafting craft creare creazioni crafts produzione production ricette recipes 1-300 percorso path livellare leveling"
        case .trade: return "commercio trading compravendita flip flipping aste auctions arbitraggio arbitrage servizi services occasioni bargains"
        case .explore: return "esplorare farming farmare farm raccolta gathering mercanti merchants vendors dungeon dungeons mappe maps zone zones"
        case .wealth: return "patrimonio net worth ricchezza capitale capital oro gold inventario inventory profitti profits storico history"
        case .settings: return "preferenze preferences opzioni options configurazione setup"
        }
    }

    private static func pageNames(_ p: Page) -> (String, String) {
        switch p {
        case .today: return ("Oggi", "Today")
        case .market: return ("Prezzi", "Prices")
        case .markets: return ("Tra mercati", "Cross-market")
        case .demand: return ("Domanda", "Demand")
        case .crafting: return ("Produzione", "Production")
        case .trading: return ("Occasioni", "Bargains")
        case .vendor: return ("Sotto il prezzo del mercante", "Under merchant price")
        case .services: return ("Servizi", "Services")
        case .atlas: return ("Atlante", "Atlas")
        case .maps: return ("Mappe", "Maps")
        case .dashboard: return ("Panoramica", "Overview")
        case .portfolio: return ("Portafoglio", "Portfolio")
        case .accounting: return ("Contabilità", "Accounting")
        case .character: return ("Personaggio", "Character")
        case .settings: return ("Impostazioni", "Settings")
        }
    }

    private static func pageWords(_ p: Page) -> String {
        switch p {
        case .today: return "piano plan prossima mossa next move"
        case .market: return "mercato market oggetto item oggetti items scheda pagina dell'oggetto item page grafico chart storico history liquidita liquidity previsioni forecast osservati watchlist"
        case .markets: return "arbitraggio arbitrage tra fazioni cross faction cross-faction case houses orda horde alleanza alliance blackwater neutrale neutral goblin confronto compare spostare move goods"
        case .demand: return "domanda per livello demand by level livello level livellamento leveling richiesta"
        case .crafting: return "piano di produzione production plan crafting craft ricette recipes"
        case .trading: return "affari deals flip flipping sconto discount sotto il prezzo below price aste auctions all'asta at auction rivendita resale disincantare disenchant favore favor"
        case .vendor: return "arbitraggio npc affari col mercante vendor flip flipping mercante merchant rivendere al mercante sell to vendor vendere al npc"
        case .services: return "incantamenti incantamento enchanting enchant enchants incantatore enchanter richieste requests clienti customers formule formulas mance tips"
        case .atlas: return "dove farmare where to farm farming farm farmare creature creatures mob mostri dungeon dungeons incursioni raids istanze instances zone zones continenti erbe herbs vene veins minerali mining pesca fishing addestratori trainers"
        case .maps: return "mappa map raccolta gathering nodi nodes erbe herbs minerali ore giro loop percorso route tomtom way mercanti merchants punti points"
        case .dashboard: return "panoramica cruscotto dashboard riepilogo summary eventi events avvisi alerts tempi di ricarica cooldowns andamento trend oro nel tempo gold over time"
        case .portfolio: return "inventario inventory scorte holdings posizioni positions aste in corso auctions personaggi characters valore value liquidazione liquidation"
        case .accounting: return "contabilita registro ledger record profitti profits guadagni earnings vendite sales acquisti purchases fifo csv fatture invoices posta mail risultati results"
        case .character: return "equipaggiamento gear talenti talents statistiche stats migliorie upgrades pezzi pieces ruolo role"
        case .settings: return ""
        }
    }

    /// Production's own tabs (CraftingView), the ones `openProduction` opens.
    private static let productionTabs: [(tab: String, name: (String, String), words: String)] = [
        ("path", ("Percorso a 300", "Path to 300"), "percorso 1-300 path 1-300 1 300 livellare level up leveling salire skill abilita addestratore trainer rango rank"),
        ("planner", ("Piano", "Plan"), "piano di produzione production plan lista della spesa shopping list cosa creare what to craft"),
        ("stock", ("Le tue scorte", "Your stock"), "scorte stock materiali materials borse bags banca bank cosa fare dei materiali"),
        ("lab", ("Tutte le ricette", "All recipes"), "ricette recipes ricette note known recipes profitto profit margine margin"),
        ("recipes", ("Ricette da comprare", "Recipes to buy"), "ricette da comprare recipes to buy formule formulas schemi patterns plans manuali comprare ricette"),
    ]

    /// The Settings tabs (SettingsTab), with the words of a tab that is one setting.
    private static let settingsTabs: [(tab: String, name: (String, String), words: String)] = [
        (SettingsTab.general, ("Generale", "General"), ""),
        (SettingsTab.game, ("Gioco e addon", "Game & addon"), ""),
        (SettingsTab.strategy, ("Strategia", "Strategy"), ""),
        (SettingsTab.data, ("Dati", "Data"), ""),
        (SettingsTab.battleNet, ("Battle.net", "Battle.net"), ""),
        (SettingsTab.notifications, ("Notifiche", "Notifications"), "avvisi alerts discord ntfy telefono phone"),
        (SettingsTab.about, ("Info", "About"), ""),
    ]

    /// The settings a player looks for, by the tab that holds each.
    private static let settings: [(tab: String, name: (String, String), words: String)] = [
        (SettingsTab.general, ("Lingua", "Language"), "italiano english inglese language lingua"),
        (SettingsTab.general, ("Aspetto", "Appearance"), "tema theme scuro dark chiaro light"),
        (SettingsTab.general, ("Dimensione del testo", "Text size"), "testo grande large font carattere accessibilità accessibility"),
        (SettingsTab.general, ("Regione e casa d'aste", "Region and auction house"), "regione region reame realm tipo di reame ruleset casa d'aste auction house fazione faction europa europe america"),
        (SettingsTab.general, ("Modalità demo", "Demo mode"), "demo prova fittizio fictional"),
        (SettingsTab.game, ("Cartella del gioco", "Game folder"), "cartella folder gioco game wow world of warcraft forever percorso path installazione"),
        (SettingsTab.game, ("Addon", "Addon"), "addon installa install aggiorna update diagnostica diagnostics"),
        (SettingsTab.game, ("Sincronizzazione automatica", "Automatic sync"), "sincronizzazione sync importa dal gioco import from the game salvataggi saves"),
        (SettingsTab.strategy, ("Profilo di rischio", "Risk profile"), "rischio risk prudente cautious audace bold profilo"),
        (SettingsTab.strategy, ("Quanto tempo hai oggi?", "How much time do you have today?"), "tempo time minuti minutes poco tempo little time scelta del tempo time choice"),
        (SettingsTab.strategy, ("Prezzo di vendita", "Sale price"), "vendita selling prezzo price sottoquotare undercut durata delle aste listing duration"),
        (SettingsTab.strategy, ("Riserva di oro", "Gold reserve"), "riserva reserve oro gold budget creazioni per ricetta crafts per recipe"),
        (SettingsTab.strategy, ("Sconto minimo delle occasioni", "Bargains' minimum discount"), "sconto discount occasioni bargains soglia threshold"),
        (SettingsTab.strategy, ("Taglio e depositi della casa d'aste", "Auction fees"), "taglio cut deposito deposit commissioni fees punteggio score"),
        (SettingsTab.data, ("Fonte dei prezzi", "Price source"), "fonte source dati data umbral blizzard api tsm tradeskillmaster tk gg auctionhouse"),
        (SettingsTab.data, ("Aggiornamento automatico", "Automatic refresh"), "aggiornamento refresh aggiorna intervallo interval"),
        (SettingsTab.data, ("Condividi i miei risultati", "Share my results"), "risultati results condivisione condividere sharing share privacy telemetria telemetry cosa viene mandato what is sent cancella delete"),
        (SettingsTab.data, ("Dati locali", "Local data"), "database cartella dei dati data folder storico history manutenzione maintenance"),
        (SettingsTab.battleNet, ("Chiavi Battle.net", "Battle.net keys"), "battlenet battle net blizzard chiavi keys api credenziali credentials account collega link profili profiles"),
        (SettingsTab.about, ("Versione e feedback", "Version and feedback"), "versione version aggiornamenti updates feedback discord licenza license fonti sources"),
    ]

    private static func settingsTabName(_ tab: String) -> (String, String) {
        settingsTabs.first(where: { $0.tab == tab })?.name ?? ("Impostazioni", "Settings")
    }

    /// Every destination: the sections, their tabs (a section with one
    /// page is found by the section), Production's and Settings' tabs, the
    /// settings.
    static var all: [SearchDestination] {
        var list: [SearchDestination] = []
        for s in AppSection.main {
            let single = s.tabs.count < 2
            var words = sectionWords(s)
            if single, let only = s.tabs.first {
                // A section with one page is found by that page's words too.
                let names = pageNames(only)
                words += " \(names.0) \(names.1) \(pageWords(only))"
            }
            list.append(SearchDestination(id: "section:\(s.rawValue)", kind: .section, name: sectionNames(s), words: words, section: s,
                                          place: { L("Sezione", "Section") }, open: { $0.go(to: $0.sectionTab(s)) }))
            if single { continue }
            for page in s.tabs {
                list.append(SearchDestination(id: "page:\(page.rawValue)", kind: .page, name: pageNames(page), words: pageWords(page), section: s,
                                              place: { "\(s.title) › \(page.title)" }, open: { $0.go(to: page) }))
            }
        }
        for t in productionTabs {
            list.append(SearchDestination(id: "production:\(t.tab)", kind: .page, name: t.name, words: t.words, section: .professions,
                                          place: { "\(Page.crafting.placeTitle) › \(L(t.name.0, t.name.1))" }, open: { $0.openProduction(t.tab) }))
        }
        list.append(SearchDestination(id: "section:settings", kind: .section, name: sectionNames(.settings), words: sectionWords(.settings), section: nil,
                                      place: { L("Sezione", "Section") }, open: { $0.go(to: .settings) }))
        for t in settingsTabs {
            list.append(SearchDestination(id: "settings-tab:\(t.tab)", kind: .settings, name: t.name, words: t.words, section: nil,
                                          place: { "\(Page.settings.title) › \(L(t.name.0, t.name.1))" }, open: { $0.openSettings(t.tab) }))
        }
        for e in settings {
            let tabName = settingsTabName(e.tab)
            list.append(SearchDestination(id: "setting:\(fold(e.name.1))", kind: .settings, name: e.name, words: e.words, section: nil,
                                          place: { "\(Page.settings.title) › \(L(tabName.0, tabName.1))" }, open: { $0.openSettings(e.tab) }))
        }
        return list
    }

    /// The sections, for the search with nothing typed.
    static var startingPoints: [SearchDestination] {
        all.filter { $0.kind == .section }
    }

    /// How well a destination answers the words typed: every word typed
    /// must begin a word of its names or of its other words; a match on the
    /// name shown counts most, the name starting with what was typed more
    /// still. Zero: no match.
    static func score(_ d: SearchDestination, _ query: String) -> Double {
        let typed = query.split(separator: " ").map(String.init)
        guard !typed.isEmpty else { return 0 }
        let shown = fold(d.title)
        let shownWords = shown.split(separator: " ")
        let names = fold(d.name.0 + " " + d.name.1).split(separator: " ")
        let others = fold(d.words).split(separator: " ")
        var total = 0.0
        for w in typed {
            if shownWords.contains(where: { $0.hasPrefix(w) }) { total += 3 }
            else if names.contains(where: { $0.hasPrefix(w) }) { total += 2 }
            else if others.contains(where: { $0.hasPrefix(w) }) { total += 1 }
            else { return 0 }
        }
        if shown.hasPrefix(query) { total += 4 }
        // A tab before its section for the same words: the more precise answer.
        if d.kind == .page { total += 0.5 }
        return total
    }

    static func find(_ query: String, kinds: [SearchDestination.Kind], limit: Int) -> [SearchDestination] {
        let q = fold(query)
        guard !q.isEmpty else { return [] }
        var scored: [(order: Int, destination: SearchDestination, score: Double)] = []
        for (order, d) in all.enumerated() where kinds.contains(d.kind) {
            let value = score(d, q)
            if value > 0 { scored.append((order, d, value)) }
        }
        scored.sort { a, b in a.score != b.score ? a.score > b.score : a.order < b.order }
        return scored.prefix(limit).map { $0.destination }
    }

    /// Recipes whose name, or the item they make, has every word typed.
    static func recipes(_ crafts: [Craft], _ query: String, limit: Int) -> [Craft] {
        let q = fold(query)
        guard q.count >= 2 else { return [] }
        let typed = q.split(separator: " ")
        var seen = Set<UInt32>()
        var found: [(c: Craft, rank: Int)] = []
        for c in crafts where !seen.contains(c.spellId) {
            let name = fold(c.name)
            let hay = (name + " " + fold(c.productName)).split(separator: " ")
            guard typed.allSatisfy({ w in hay.contains(where: { $0.hasPrefix(w) }) }) else { continue }
            seen.insert(c.spellId)
            found.append((c, (name.hasPrefix(q) ? 0 : 2) + (c.known ? 0 : 1)))
        }
        found.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            if a.c.name.count != b.c.name.count { return a.c.name.count < b.c.name.count }
            return a.c.name < b.c.name
        }
        return found.prefix(limit).map { $0.c }
    }
}

/// The search (⌘K, or the field in the sidebar): sections, tabs and
/// settings by name, the items of the market through the engine's own item
/// search (the Market page's, asked once typing pauses), and recipes from
/// the production data, loaded once. Arrows choose, Return opens, Esc
/// closes. As the Windows app's SearchPalette.tsx.
@MainActor
struct SearchPalette: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var index = 0
    @State private var items: [MarketRow] = []
    @State private var itemsLoading = false
    @State private var crafts: [Craft]?
    @FocusState private var focused: Bool

    private enum Found {
        case destination(SearchDestination)
        case item(MarketRow)
        case recipe(Craft)
    }

    /// A result and its place in the list (what the arrows count).
    private struct Row: Identifiable {
        let id: Int
        let found: Found
    }

    private struct ResultGroup: Identifiable {
        let id: String
        let rows: [Row]
    }

    private var folded: String { SearchIndex.fold(query) }

    private var groups: [ResultGroup] {
        var raw: [(title: String, found: [Found])] = []
        if folded.isEmpty {
            raw.append((L("Vai a", "Go to"), SearchIndex.startingPoints.map { Found.destination($0) }))
        } else {
            raw.append((L("Sezioni e pagine", "Sections and pages"), SearchIndex.find(query, kinds: [.section, .page], limit: 6).map { Found.destination($0) }))
            raw.append((L("Impostazioni", "Settings"), SearchIndex.find(query, kinds: [.settings], limit: 4).map { Found.destination($0) }))
            raw.append((L("Oggetti", "Items"), items.map { Found.item($0) }))
            raw.append((L("Ricette", "Recipes"), SearchIndex.recipes(crafts ?? [], query, limit: 6).map { Found.recipe($0) }))
        }
        var groups: [ResultGroup] = []
        var at = 0
        for g in raw where !g.found.isEmpty {
            var rows: [Row] = []
            for f in g.found {
                rows.append(Row(id: at, found: f))
                at += 1
            }
            groups.append(ResultGroup(id: g.title, rows: rows))
        }
        return groups
    }

    private var waiting: Bool { folded.count >= 2 && (itemsLoading || crafts == nil) }

    var body: some View {
        let groups = self.groups
        let rows = groups.flatMap(\.rows)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.muted)
                TextField(L("Cerca oggetti, ricette, pagine, impostazioni…", "Search items, recipes, pages, settings…"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.acSystem(size: 15))
                    .focused($focused)
                    .onSubmit { open(rows.first(where: { $0.id == index })?.found) }
                    .onKeyPress(.downArrow) { move(1, of: rows.count); return .handled }
                    .onKeyPress(.upArrow) { move(-1, of: rows.count); return .handled }
                if waiting { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { g in
                            Text(g.id)
                                .font(.acSystem(size: 10.5, weight: .semibold)).tracking(1.1).textCase(.uppercase)
                                .foregroundStyle(Color.faint)
                                .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 4)
                            ForEach(g.rows) { r in
                                row(r).id(r.id)
                            }
                        }
                        if !folded.isEmpty, rows.isEmpty, !waiting {
                            Text(Lf("Niente per «{query}».", "Nothing for “{query}”.", ["query": "\(query.trimmingCharacters(in: .whitespaces))"]))
                                .foregroundStyle(Color.muted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 22)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .onChange(of: index) { proxy.scrollTo(index) }
            }
            Divider()
            HStack(spacing: 18) {
                hint("↑ ↓", L("per scegliere", "to choose"))
                hint("↩", L("per aprire", "to open"))
                Spacer()
                Button(L("Chiudi", "Close")) { model.showSearch = false }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(GoldLink())
            }
            .font(.acCaption)
            .foregroundStyle(Color.muted)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.well)
        }
        .frame(width: 620, height: 460)
        .background(Color.surface)
        .onAppear { focused = true }
        .onExitCommand { model.showSearch = false }
        .onChange(of: folded) {
            index = 0
            loadRecipes()
        }
        .onChange(of: rows.count) { if index >= rows.count, rows.count > 0 { index = rows.count - 1 } }
        .task(id: query) { await searchItems() }
    }

    private func hint(_ keys: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Text(keys)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.hairline))
            Text(text)
        }
    }

    @ViewBuilder
    private func row(_ r: Row) -> some View {
        let on = r.id == index
        HStack(spacing: 10) {
            switch r.found {
            case .destination(let d):
                Image(systemName: d.section?.icon ?? AppSection.settings.icon)
                    .foregroundStyle(Color.gold).frame(width: 22)
                Text(d.title).fontWeight(on ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 8)
                Text(d.place()).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
            case .item(let item):
                ItemIcon(icon: item.icon, quality: item.quality, size: 20).frame(width: 22)
                ItemName(name: item.name, quality: item.quality).fontWeight(on ? .semibold : .regular)
                Spacer(minLength: 8)
                Text(coins: item.minBuyout).font(.acCallout).monospacedDigit()
                Text(pricesPlace).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
            case .recipe(let c):
                Image(systemName: "flask").foregroundStyle(Color.gold).frame(width: 22)
                Text(c.name).fontWeight(on ? .semibold : .regular).lineLimit(1)
                Text("· " + Fmt.profession(c.profession) + (c.known ? L(" · nota", " · known") : ""))
                    .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                Spacer(minLength: 8)
                Text(pricesPlace).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                    .help(L("Si apre l'oggetto che crea, con la ricetta e i suoi materiali.", "Opens the item it makes, with the recipe and its materials."))
            }
            Image(systemName: "return").font(.acCaption).foregroundStyle(Color.gold).opacity(on ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(on ? Color.gold.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { open(r.found) }
        .onHover { if $0 { index = r.id } }
    }

    private var pricesPlace: String { "\(AppSection.market.title) › \(Page.market.title)" }

    private func move(_ step: Int, of count: Int) {
        guard count > 0 else { return }
        index = (index + step + count) % count
    }

    private func open(_ found: Found?) {
        guard let found else { return }
        model.showSearch = false
        switch found {
        case .destination(let d):
            let before = model.page
            d.open(model)
            // The page shown already: drawn again on the tab asked for.
            if model.page == before { model.redraw() }
        case .item(let item):
            model.openItem(item.itemId, name: item.name)
        case .recipe(let c):
            // The item it makes: its page shows the recipe, its materials and their cost.
            model.openItem(c.productId, name: c.productName)
        }
    }

    /// Items: the engine's search, once typing pauses (a newer query
    /// cancels this one).
    private func searchItems() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard SearchIndex.fold(q).count >= 2 else {
            items = []
            itemsLoading = false
            return
        }
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled else { return }
        itemsLoading = true
        let market = model.market
        let found = await model.quietCall { try $0.marketTable(market: market, query: q, sort: "turnover", limit: 8, category: "", liquidOnly: false) }
        guard !Task.isCancelled else { return }
        items = found?.rows ?? []
        itemsLoading = false
    }

    /// Recipes: the production data, once, when there is something to look
    /// for; kept by the model until the data or the market change.
    private func loadRecipes() {
        guard crafts == nil, folded.count >= 2 else { return }
        let market = model.market
        let key = "\(model.revision)|\(model.demoMode)|\(market.region)/\(market.ruleset)/\(market.house)"
        if let cached = model.searchRecipes, cached.key == key {
            crafts = cached.crafts
            return
        }
        Task { @MainActor in
            let view = await model.quietCall { try $0.crafting(market: market, characterId: nil) }
            let list = view?.crafts ?? []
            model.searchRecipes = (key, list)
            crafts = list
        }
    }
}
