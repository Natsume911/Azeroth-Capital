import SwiftUI
import CapitalCore

/// The character page: gear slot by slot, what the auction house sells now
/// to improve each slot, talents and stats. Click a slot to see its piece
/// and only its upgrades.
struct CharacterView: View {
    @EnvironmentObject var model: AppModel
    @State private var sheet: CharacterSheetInfo?
    @State private var loaded = false
    @State private var failed = false
    @Kept("character.budget") private var budget: Int64? = nil
    @State private var budgetUnreadable = false
    /// The reload a budget being typed waits for.
    @State private var typing: Task<Void, Never>?
    /// Every upgrade, not the first ones only.
    @State private var allUpgrades = false

    var body: some View {
        VStack(spacing: 0) {
            // Configuration in the control row (character, role, budget); the
            // sheet itself below.
            SplitBar(wrappedBottom: 0) {
                WrapRow(spacing: 12, lineSpacing: 6, centered: true) {
                    CharacterPicker(selection: $model.sheetCharacter, noneLabel: L("Ultimo giocato", "Last played"))
                    if let s = sheet {
                        HStack(spacing: 12) {
                            rolePicker(s)
                            HelpTip(roleHelp(s))
                        }
                    }
                }
                HStack(spacing: 12) {
                    Text(L("Budget", "Budget"))
                    // Taken a moment after the last key: there is no button here.
                    MoneyField(title: L("vuoto = oro del personaggio", "empty = the character's gold"), copper: $budget, unreadable: $budgetUnreadable, width: 200)
                }
            }
            .padding(10)
            if let s = sheet {
                ScrollView { content(s).padding(Theme.page) }
            } else {
                ListGap(answered: loaded, failed: failed, needsPrices: false, retry: { await load() }) {
                    EmptyState(icon: "person.crop.rectangle", art: .shield, title: L("Nessun personaggio", "No character"),
                               message: L("Entra in gioco con l'addon e fai /reload: l'app legge equipaggiamento, talenti e statistiche.", "Log in with the addon and /reload: the app reads gear, talents and stats."),
                               action: model.gameAction)
                }
            }
        }
        .task(id: "\(model.revision)|\(model.sheetCharacter ?? "")|\(model.market.house)") { await load() }
        .onChange(of: budgetKey) {
            typing?.cancel()
            typing = Task {
                try? await Task.sleep(nanoseconds: 700_000_000)
                if !Task.isCancelled { await load() }
            }
        }
    }

    /// The budget as typed so far, a text that is no amount included.
    private var budgetKey: String {
        budgetUnreadable ? "?" : budget.map { "\($0)" } ?? ""
    }

    private func load() async {
        let market = model.market
        let id = model.sheetCharacter
        let budget = self.budget
        guard !budgetUnreadable else { return }
        let answer = await model.call { try $0.characterSheet(market: market, characterId: id, budget: budget) }
        guard !Task.isCancelled else { return }
        failed = answer == nil
        // (After a failure the sheet stays; `.some(nil)`: no such character.)
        if let answer {
            sheet = answer
            loaded = true
        }
    }

    @ViewBuilder
    private func content(_ s: CharacterSheetInfo) -> some View {
        let best = s.picks.first
        let read = s.gearSeenAt != nil
        VStack(alignment: .leading, spacing: Theme.gap) {
            TileGrid(minWidth: 200) {
                MetricTile(title: s.name, value: "\(L("Livello", "Level")) \(s.level)",
                           detail: [s.race.map(Fmt.race), s.class.map(Fmt.className), s.spec].compactMap { $0 }.joined(separator: " · "), icon: "person.fill")
                // The figures of the gear only once the addon has read it.
                if read {
                    MetricTile(title: L("Livello oggetti", "Item level"), value: Fmt.number(s.averageItemLevel),
                               detail: L("media dei pezzi indossati", "average of the worn pieces"), icon: "shield.lefthalf.filled")
                    MetricTile(title: L("Incantamenti mancanti", "Missing enchants"), value: "\(s.missingEnchants)",
                               detail: L("slot incantabili senza incantamento", "enchantable slots without one"), tint: s.missingEnchants > 0 ? Color.caution : Color.primary, icon: "sparkles")
                    if let best, let g = best.scoreGain {
                        MetricTile(title: L("Miglior acquisto", "Best buy"), value: "\(Fmt.points(g)) " + L("punti", "points"),
                                   detail: best.name + " · " + Fmt.coins(best.price), tint: Color.profit, icon: "star.fill")
                    } else {
                        MetricTile(title: L("Pezzi migliori", "Better pieces"), value: "\(s.upgrades.filter { $0.withinBudget }.count)",
                                   detail: Lf("in vendita entro {budget}", "on sale within {budget}", ["budget": Fmt.coins(s.budget)]), tint: s.upgrades.contains { $0.withinBudget } ? Color.profit : Color.primary, icon: "arrow.up.circle")
                    }
                }
            }
            if !read {
                // One empty state for the whole sheet, with the action that fills it.
                HStack(spacing: 12) {
                    Image(systemName: "info.circle").font(.acTitle3).foregroundStyle(Color.gold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Questo personaggio non è ancora stato letto", "This character has not been read yet")).font(.acCallout.weight(.medium))
                        Text(L("Entra in gioco con questo personaggio e fai /reload.", "Log in with this character and /reload.")).font(.acCaption).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Button(model.gameAction.title, action: model.gameAction.run)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            } else if !s.wornStatsKnown {
                Label(L("Mancano le statistiche dei pezzi: intanto il confronto è per livello oggetto.", "The pieces' stats are missing: meanwhile pieces are compared by item level."),
                      systemImage: "info.circle")
                    .font(.acCallout).foregroundStyle(Color.caution).lineLimit(1)
                    .help(L("Mancano le statistiche dei pezzi: le legge l'addon aggiornato. Entra in gioco e fai /reload (chiudi e riapri il gioco se l'avviso in alto lo chiede). Intanto il confronto è per livello oggetto.",
                            "The pieces' stats are missing: the updated addon reads them. Log in and /reload (restart the game if the banner above asks). Meanwhile pieces are compared by item level."))
            }
            if model.characterSlot == nil, !s.picks.isEmpty { picksPanel(s) }
            if model.characterSlot == nil, !s.marketBest.isEmpty { marketBestPanel(s) }
            HStack(alignment: .top, spacing: Theme.gap) {
                if !s.slots.isEmpty { gearPanel(s).frame(maxWidth: .infinity) }
                upgradesPanel(s).frame(maxWidth: .infinity)
            }
            if !s.talents.isEmpty || !s.stats.isEmpty {
                HStack(alignment: .top, spacing: Theme.gap) {
                    if !s.talents.isEmpty { talentsPanel(s).frame(maxWidth: .infinity) }
                    if !s.stats.isEmpty { statsPanel(s).frame(maxWidth: .infinity) }
                }
            }
        }
    }

    // ------------------------------------------------------------- role

    /// Which role the points are for: automatic (with the role it found)
    /// or one chosen here.
    private func rolePicker(_ s: CharacterSheetInfo) -> some View {
        Picker(L("Ruolo", "Role"), selection: Binding(
            get: { s.roleSource == "chosen" ? (s.role ?? "") : "" },
            set: { value in Task { await setRole(s.characterId, value.isEmpty ? nil : value) } }
        )) {
            Text(L("Automatico", "Automatic") + (s.roleSource != "chosen" ? s.role.map { " (\(Fmt.role($0)))" } ?? "" : "")).tag("")
            ForEach(["strength", "agility", "ranged", "tank", "caster", "healer"], id: \.self) { r in Text(Fmt.role(r)).tag(r) }
        }
        .frame(width: 260)
    }

    /// How pieces are rated: where the role comes from, the weights, what
    /// the points mean.
    private func roleHelp(_ s: CharacterSheetInfo) -> String {
        let source: String = {
            switch s.roleSource {
            case "chosen": return L("scelto da te", "chosen by you")
            case "talents": return L("dai talenti: ", "from the talents: ") + (Fmt.build(spec: s.spec, variant: s.buildVariant) ?? "")
            case "spec": return L("dalla specializzazione", "from the specialization")
            case "gear": return L("dall'equipaggiamento che indossi", "from the gear you wear")
            case "class": return L("ruolo tipico della classe", "the class's usual role")
            default: return L("non determinato: scegli il ruolo", "unknown: choose the role")
            }
        }()
        var parts = [L("Ruolo: ", "Role: ") + source + "."]
        if !s.buildWeapons.isEmpty {
            parts.append(L("I tuoi talenti migliorano: ", "Your talents improve: ") + s.buildWeapons.map(Fmt.category).joined(separator: ", ")
                         + L(" (un'arma di questo tipo vale il 10% in più)", " (such a weapon is worth 10% more)"))
        }
        if !s.weights.isEmpty {
            parts.append(L("Punti per ogni unità: ", "Points per unit: ") + s.weights.prefix(6).map { "\(Fmt.itemStat($0.key)) \(Fmt.number($0.value, digits: 2))" }.joined(separator: " · "))
        }
        parts.append(L("Ogni pezzo in vendita è confrontato con quello che indossi nello stesso slot: i punti in più sono la somma delle statistiche guadagnate (o perse) moltiplicate per questi pesi. Gli stessi punti compaiono nel tooltip in gioco.",
                       "Every piece on sale is compared with the one you wear in the same slot: the extra points are the stats gained (or lost) times these weights. The same points show in the in-game tooltip."))
        if s.statsPending > 0 {
            parts.append(Lf("{stats_pending} pezzi in vendita non hanno ancora statistiche: l'addon le legge al prossimo login o /reload.", "{stats_pending} pieces on sale have no stats yet: the addon reads them at the next login or /reload.", ["stats_pending": "\(s.statsPending)"]))
        }
        return parts.joined(separator: "\n\n")
    }

    private func setRole(_ id: String, _ role: String?) async {
        _ = await model.call { try $0.setCharacterRole(characterId: id, role: role) }
        await load()
        await model.exportAddonData(quiet: true)
    }

    // ------------------------------------------------------------ picks

    private func picksPanel(_ s: CharacterSheetInfo) -> some View {
        Panel(title: L("Da comprare prima", "Buy these first"),
              help: L("I pezzi che migliorano di più il personaggio per l'oro che costano, uno per slot, entro il budget.",
                      "The pieces that improve the character most for the gold they cost, one per slot, within the budget.")) {
            VStack(spacing: 2) {
                ForEach(Array(s.picks.enumerated()), id: \.offset) { _, u in upgradeRow(u, s, showSlot: true) }
            }
        }
    }

    // ------------------------------------------------------- market best

    /// The best of the whole auction house for the build, slot by slot,
    /// whatever it costs: what to aim for.
    private func marketBestPanel(_ s: CharacterSheetInfo) -> some View {
        let title = L("Il meglio dell'asta per la tua build", "The auction house's best for your build")
        return Panel(title: title,
                     help: L("Per ogni slot il pezzo con più punti per il ruolo, su tutta la casa d'aste e a qualunque prezzo, tra quelli che puoi già indossare. Verde: migliora ciò che indossi; grigio: hai già di meglio.",
                             "For each slot the piece with the most points for the role, across the whole auction house and at any price, among those you can already wear. Green: better than what you wear; grey: you already have better.")) {
            VStack(spacing: 2) {
                ForEach(Array(s.marketBest.enumerated()), id: \.offset) { _, u in
                    Button { model.openItem(u.itemId, name: u.name) } label: {
                        HStack(spacing: 10) {
                            Text(Fmt.slot(u.slot)).font(.acCaption).foregroundStyle(Color.muted).frame(width: 84, alignment: .leading)
                            ItemIcon(icon: u.icon, quality: u.quality, size: 26, fallback: Fmt.slotSymbol(u.slot))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(u.name).foregroundStyle(u.quality.map { Color.quality($0) } ?? Color.primary).lineLimit(1)
                                Text(Fmt.statLine(u.stats, weights: s.weights, max: 4) + (u.statsSource == "estimate" ? L(" · stima", " · estimate") : ""))
                                    .font(.acCaption2).foregroundStyle(Color.muted).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if let g = u.scoreGain {
                                Text(g > 0.5 ? "\(Fmt.points(g)) " + L("punti", "pts") : L("hai già di meglio", "you have better"))
                                    .font(.acCaption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(g > 0.5 ? Color.profit : Color.muted)
                            }
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(coins: u.price)
                                if !u.withinBudget { Text(L("oltre il budget", "over budget")).font(.acCaption2).foregroundStyle(Color.caution) }
                            }
                            .frame(minWidth: 86, alignment: .trailing)
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // ------------------------------------------------------------- gear

    private func gearPanel(_ s: CharacterSheetInfo) -> some View {
        Panel(title: L("Equipaggiamento", "Gear")) {
            if s.slots.isEmpty {
                Text(L("Nessun pezzo registrato.", "No piece recorded.")).font(.acCallout).foregroundStyle(Color.muted)
            }
            VStack(spacing: 2) {
                ForEach(s.slots, id: \.slot) { slot in
                    let options = s.upgrades.filter { $0.slot == slot.slot && $0.withinBudget }
                    let bestGain = options.compactMap(\.scoreGain).max()
                    Button {
                        model.characterSlot = model.characterSlot == slot.slot ? nil : slot.slot
                    } label: {
                        HStack(spacing: 10) {
                            ItemIcon(icon: slot.icon, quality: slot.quality, size: 30, fallback: Fmt.slotSymbol(slot.slot))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(slot.name ?? (slot.itemId.map { "#\($0)" } ?? "—"))
                                    .foregroundStyle(slot.quality.map { Color.quality($0) } ?? Color.primary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(Fmt.slot(slot.slot))
                                    if let l = slot.itemLevel { Text("· ilvl \(l)") }
                                    if slot.enchantable && !slot.enchanted { Text("· " + L("senza incantamento", "no enchant")).foregroundStyle(Color.caution) }
                                }
                                .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                                if !slot.stats.isEmpty {
                                    Text(Fmt.statLine(slot.stats, weights: s.weights, max: 4)).font(.acCaption2).foregroundStyle(Color.faint).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            if let g = bestGain {
                                Chip(text: Lf("fino a {best_gain} punti", "up to {best_gain} points", ["best_gain": "\(Fmt.points(g))"]), color: .green)
                                    .help(Lf("Il pezzo migliore in vendita entro il budget vale {best_gain} punti più di questo. Clic per vederli.",
                                            "The best piece on sale within the budget is worth {best_gain} points more than this one. Click to see them.",
                                            ["best_gain": "\(Fmt.points(g))"]))
                            } else if !options.isEmpty {
                                Chip(text: Lf("{n} in vendita", "{n} on sale", ["n": "\(options.count)"]), color: .green)
                                    .help(L("Pezzi di livello oggetto più alto in vendita entro il budget. Clic per vederli.", "Pieces of a higher item level on sale within the budget. Click to see them."))
                            }
                            Image(systemName: "chevron.right").font(.acCaption).foregroundStyle(Color.faint)
                        }
                        .padding(.vertical, 5)
                        .padding(.horizontal, 6)
                        .background(model.characterSlot == slot.slot ? Color.gold.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(slot.name ?? "")
                }
            }
        }
    }

    // --------------------------------------------------------- upgrades

    private func upgradesPanel(_ s: CharacterSheetInfo) -> some View {
        let found = s.upgrades.filter { model.characterSlot == nil || $0.slot == model.characterSlot }
        // Every slot together: what the gold buys now, then the rest behind
        // "Show all"; one slot: all of it.
        let folds = model.characterSlot == nil && found.count > Self.shownUpgrades
        let list = folds && !allUpgrades ? Array((found.filter { $0.withinBudget } + found.filter { !$0.withinBudget }).prefix(Self.shownUpgrades)) : found
        // Said once when no piece has its stats, not on every row.
        let unread = !found.isEmpty && found.allSatisfy { $0.deltas.isEmpty && $0.scoreGain == nil }
        let current = s.slots.first { $0.slot == model.characterSlot }
        let title = model.characterSlot.map { L("Aggiornamenti · ", "Upgrades · ") + Fmt.slot($0) } ?? L("Aggiornamenti all'asta", "Upgrades on the auction house")
        let trailing: AnyView? = model.characterSlot == nil ? nil : AnyView(Button(L("Tutti gli slot", "All slots")) { model.characterSlot = nil }.buttonStyle(GoldLink()))
        return Panel(title: title, help: L(
            "Punti: quanto il pezzo migliora il personaggio rispetto a quello che indossi, per il ruolo scelto sopra; sotto, le statistiche che cambiano. \"stima\": suffisso casuale non ancora visto in gioco, valori stimati dal livello oggetto (esatti appena lo vedi in un tooltip o all'asta). Senza statistiche il confronto è per livello oggetto (ilvl). Clic su un pezzo per il mercato.",
            "Points: how much the piece improves the character over the one you wear, for the role chosen above; below, the stats that change. \"estimate\": a random suffix not yet seen in game, values estimated from the item level (exact once you see it in a tooltip or at the auction house). Without stats pieces are compared by item level (ilvl). Click a piece for the market."
        ), trailing: trailing) {
            if let current {
                currentPiece(current, s)
                Divider()
            }
            if list.isEmpty {
                Text(model.characterSlot == nil
                     ? L("Nessun pezzo migliore in vendita per la tua classe e il tuo livello.", "No better piece on sale for your class and level.")
                     : L("Nessun pezzo migliore in vendita per questo slot.", "No better piece on sale for this slot."))
                    .font(.acCallout).foregroundStyle(Color.muted)
            }
            if unread { Text(Self.unreadStats).font(.acCaption2).foregroundStyle(Color.faint) }
            VStack(spacing: 2) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, u in upgradeRow(u, s, showSlot: model.characterSlot == nil, quiet: unread) }
            }
            if folds {
                Button(allUpgrades ? L("Mostra meno", "Show fewer") : Lf("Mostra tutte ({sorted})", "Show all ({sorted})", ["sorted": "\(found.count)"])) { allUpgrades.toggle() }
                    .buttonStyle(GoldLink())
            }
        }
    }

    /// Rows shown before "Show all".
    private static let shownUpgrades = 8

    private static var unreadStats: String {
        L("statistiche non ancora lette: confronto per livello oggetto", "stats not read yet: compared by item level")
    }

    private func upgradeRow(_ u: UpgradeInfo, _ s: CharacterSheetInfo, showSlot: Bool, quiet: Bool = false) -> some View {
        Button { model.openItem(u.itemId, name: u.name) } label: {
            HStack(alignment: .top, spacing: 10) {
                ItemIcon(icon: u.icon, quality: u.quality, size: 30, fallback: Fmt.slotSymbol(u.slot))
                VStack(alignment: .leading, spacing: 2) {
                    Text(u.name).foregroundStyle(u.quality.map { Color.quality($0) } ?? Color.primary).lineLimit(1)
                    Text([showSlot ? Fmt.slot(u.slot) : nil, u.kind.map(Fmt.category), u.requiredLevel.flatMap { $0 == 0 ? nil : Lf("liv. {required_level}", "lvl {required_level}", ["required_level": "\($0)"]) }, "ilvl \(u.itemLevel)"]
                            .compactMap { $0 }.joined(separator: " · "))
                        .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                    if !u.deltas.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(Array(u.deltas.enumerated()), id: \.offset) { _, d in
                                Text(Fmt.statChange(d.key, d.value)).foregroundStyle(d.value >= 0 ? Color.profit : Color.loss)
                            }
                            if u.statsSource == "estimate" { Text(L("stima", "estimate")).foregroundStyle(Color.caution) }
                            if u.topPick { Chip(text: L("consigliato", "recommended"), color: Color.gold) }
                        }
                        .font(.acCaption2)
                    } else if u.scoreGain == nil, !quiet {
                        Text(Self.unreadStats)
                            .font(.acCaption2).foregroundStyle(Color.faint)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    if let g = u.scoreGain {
                        Text("\(Fmt.points(g)) " + L("punti", "pts")).font(.acCallout.monospacedDigit().weight(.semibold)).foregroundStyle(Color.profit)
                    } else {
                        Text("ilvl +\(u.gain)").font(.acCallout.monospacedDigit()).foregroundStyle(Color.muted)
                    }
                }
                .frame(minWidth: 70, alignment: .trailing)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(coins: u.price)
                    if !u.withinBudget {
                        Text(L("oltre il budget", "over budget")).font(.acCaption2).foregroundStyle(Color.caution)
                    }
                }
                .frame(minWidth: 86, alignment: .trailing)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .opacity(u.withinBudget ? 1 : 0.7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(u.name + " — " + L("clic per il mercato di questo pezzo", "click for this piece's market"))
    }

    private func currentPiece(_ slot: SheetSlotInfo, _ s: CharacterSheetInfo) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ItemIcon(icon: slot.icon, quality: slot.quality, size: 44, fallback: Fmt.slotSymbol(slot.slot))
            VStack(alignment: .leading, spacing: 3) {
                Text(slot.name ?? "—").font(.acHeadline).foregroundStyle(slot.quality.map { Color.quality($0) } ?? Color.primary)
                Text([L("Indossato", "Worn"), slot.itemLevel.map { "ilvl \($0)" }, slot.enchantable ? (slot.enchanted ? L("incantato", "enchanted") : L("senza incantamento", "no enchant")) : nil,
                      slot.score.map { Lf("{score} punti", "{score} points", ["score": "\(Fmt.points($0).replacingOccurrences(of: "+", with: ""))"]) }]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.acCaption).foregroundStyle(Color.muted)
                if !slot.stats.isEmpty {
                    Text(Fmt.statLine(slot.stats, weights: s.weights, max: 8)).font(.acCaption)
                }
                if let v = slot.value {
                    HStack(spacing: 4) {
                        Text(L("Ricomprarlo costa", "Buying it again costs")).font(.acCaption).foregroundStyle(Color.muted)
                        Text(coins: v).font(.acCaption)
                    }
                }
            }
            Spacer()
            if slot.value != nil, let id = slot.itemId {
                Button(L("Mercato", "Market")) { model.openItem(id) }
            }
        }
    }

    // ---------------------------------------------------------- talents

    private func talentsPanel(_ s: CharacterSheetInfo) -> some View {
        Panel(title: L("Talenti", "Talents"), trailing: s.unspentTalents.map { n in
            AnyView(Text(n > 0 ? Lf("{n} punti liberi", "{n} unspent points", ["n": "\(n)"]) : L("tutti spesi", "all spent"))
                        .foregroundStyle(n > 0 ? Color.caution : Color.muted))
        }) {
            ForEach(s.talents, id: \.name) { tree in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(tree.name).font(.acCallout.weight(.semibold))
                        Spacer()
                        Text(Lf("{score} punti", "{score} points", ["score": "\(tree.points)"])).monospacedDigit().foregroundStyle(tree.name == s.spec ? Color.gold : .muted)
                    }
                    FlowChips(items: tree.talents.map { "\($0.name) \($0.rank)/\($0.maxRank)" })
                }
            }
        }
    }

    // ------------------------------------------------------------ stats

    private func statsPanel(_ s: CharacterSheetInfo) -> some View {
        Panel(title: L("Statistiche", "Stats")) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], alignment: .leading, spacing: 8) {
                ForEach(s.stats.sorted(by: { Fmt.statOrder($0.key) < Fmt.statOrder($1.key) }), id: \.key) { stat in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Fmt.stat(stat.key)).font(.acCaption).foregroundStyle(Color.muted)
                        Text(Fmt.statValue(stat.key, stat.value)).font(.acCallout.monospacedDigit())
                    }
                }
            }
        }
    }
}

/// Small labels that wrap onto as many lines as they need.
struct FlowChips: View {
    let items: [String]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, text in
                Text(text)
                    .font(.acCaption)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.well, in: Capsule())
                    .help(text)
            }
        }
    }
}
