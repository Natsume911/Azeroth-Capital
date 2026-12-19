import AppKit
import SwiftUI
import CapitalCore

/// The world catalogue in the app: where an item is found (the item's
/// page) and where a character farms best (the Atlas). The data is
/// Efficient Games' EG Link data set (CC BY 4.0), merged by the engine
/// across the game's builds; every place it shows carries the credit line.
/// The way to take a place into the game is the one the Maps page already
/// has: a `/way` command for TomTom, copied to paste in the game's chat.
/// As the Windows app's World.tsx.
enum WorldText {
    /// «Duskwood 73.7, 48.8», or nothing when the spot is not known.
    static func place(_ p: WorldPlaceDto) -> String {
        if let zone = p.zone, let x = p.x, let y = p.y {
            return "\(zone) \(Fmt.number(x, digits: 1)), \(Fmt.number(y, digits: 1))"
        }
        return p.zone ?? ""
    }

    static func side(_ side: String?) -> String? {
        switch side {
        case "alliance": return L("Alleanza", "Alliance")
        case "horde": return L("Orda", "Horde")
        default: return nil
        }
    }

    static func levels(_ lo: UInt32?, _ hi: UInt32?) -> String? {
        guard lo != nil || hi != nil else { return nil }
        if let lo, let hi, lo != hi { return L("livelli \(lo)–\(hi)", "levels \(lo)–\(hi)") }
        let l = hi ?? lo ?? 0
        return L("livello \(l)", "level \(l)")
    }

    static func kindName(_ kind: String) -> String {
        switch kind {
        case "creature": return L("creatura", "creature")
        case "skinning": return L("scuoiatura", "skinning")
        case "mining": return L("estrazione", "mining")
        case "herbalism": return L("erbalismo", "herbalism")
        case "pickpocket": return L("borseggio", "pick pocket")
        case "fishing": return L("pesca", "fishing")
        case "container": return L("contenitore", "container")
        default: return L("oggetto", "object")
        }
    }

    static func kindSymbol(_ kind: String) -> String {
        switch kind {
        case "herbalism": return "leaf"
        case "mining": return "hammer"
        case "fishing": return "fish"
        default: return "pawprint"
        }
    }

    static func unit(_ kind: String) -> String {
        switch kind {
        case "herbalism", "mining": return L("a nodo", "a node")
        case "fishing": return L("a pescata", "a catch")
        default: return L("a uccisione", "a kill")
        }
    }

    /// The credit, with the build and the day of the data.
    static func credit(_ text: String, build: String?, at: String?) -> String {
        var parts = [text]
        if let build { parts.append(L("build \(build)", "build \(build)")) }
        if let at { parts.append(L("dati fino al \(at)", "data up to \(at)")) }
        return parts.joined(separator: " · ")
    }
}

/// A place in words and, when the spot is known, the button that copies
/// its `/way` command for TomTom.
struct WorldPlaceLine: View {
    @EnvironmentObject var model: AppModel
    let place: WorldPlaceDto

    var body: some View {
        let text = WorldText.place(place)
        HStack(spacing: 4) {
            Text(text.isEmpty ? L("posizione non nota", "place not known") : text).foregroundStyle(Color.muted)
            if let way = place.waypoint {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(way, forType: .string)
                    model.status = L("Comando /way copiato: incollalo nella chat di gioco, con TomTom.", "/way command copied: paste it in the game chat, with TomTom.")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help(L("Copia il comando /way per TomTom", "Copy the /way command for TomTom"))
            }
        }
        .font(.acCaption)
    }
}

/// «Dove si trova» on the item's page: merchants, drops and recipes.
struct WhereToFindPanel: View {
    @EnvironmentObject var model: AppModel
    let itemId: UInt32
    @State private var data: WhereToFindDto?

    var body: some View {
        Group {
            if let w = data {
                Panel(title: L("Dove si trova", "Where to find it"),
                      help: L("Mercanti, creature, nodi e pesca del catalogo del mondo (quel che i giocatori hanno registrato) e i mercanti che hai visto tu: il tuo prezzo vale sul loro. Una probabilità è in percentuale solo quando i conti bastano; altrimenti dice quante volte è caduto.",
                              "Merchants, creatures, nodes and fishing of the world catalogue (what players recorded) and the merchants you saw: your price wins over theirs. A chance is a percentage only when the counts are enough; otherwise it says how often it dropped.")) {
                    if w.merchants.isEmpty && w.drops.isEmpty && w.recipes.isEmpty {
                        Text(w.emptyNote ?? L("Nessun luogo noto per questo oggetto.", "No place known for this item."))
                            .font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            if !w.merchants.isEmpty { merchants(w.merchants) }
                            if !w.drops.isEmpty { drops(w.drops) }
                            if !w.recipes.isEmpty { recipes(w.recipes) }
                        }
                    }
                    if w.hasCatalogue {
                        Text(WorldText.credit(w.credit, build: w.build, at: w.at)).font(.acCaption2).foregroundStyle(Color.muted)
                    }
                }
            }
        }
        .task(id: "\(itemId)-\(model.revision)") {
            let market = model.market
            let id = itemId
            data = await model.quietCall { try $0.whereToFind(market: market, itemId: id) }
        }
    }

    private func merchants(_ list: [WorldMerchantDto]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Mercanti", "Merchants")).font(.acCaption.weight(.semibold))
            ForEach(Array(list.enumerated()), id: \.offset) { _, m in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(m.name).font(.acCallout.weight(.medium))
                        if let side = WorldText.side(m.side) { Text(side).font(.acCaption).foregroundStyle(Color.muted) }
                        Chip(text: m.origin == "visited" ? L("visto da te", "seen by you") : L("dal catalogo", "from the catalogue"),
                             color: m.origin == "visited" ? Color.profit : .muted)
                        if let stock = m.stock { Chip(text: L("limitato: \(stock)", "limited: \(stock)"), color: .gold) }
                        Spacer()
                        Text(Fmt.coins(m.unitPrice) + L(" l'uno", " each")).font(.acCallout).monospacedDigit()
                    }
                    HStack(spacing: 6) {
                        WorldPlaceLine(place: m.place)
                        if let standing = m.standing {
                            Text("· " + L("prezzo con reputazione \(standing)", "\(standing) price")).font(.acCaption).foregroundStyle(Color.muted)
                        }
                        if m.olderBuild {
                            Text("· " + L("visto in una build precedente: il prezzo può essere cambiato", "seen in an earlier build: the price may have changed"))
                                .font(.acCaption).foregroundStyle(Color.muted)
                        }
                    }
                }
            }
        }
    }

    private func drops(_ list: [WorldDropDto]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Lo lasciano cadere", "Dropped by")).font(.acCaption.weight(.semibold))
            ForEach(Array(list.enumerated()), id: \.offset) { _, d in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: WorldText.kindSymbol(d.kind)).foregroundStyle(Color.gold).font(.acCaption)
                        Text(d.name).font(.acCallout.weight(.medium))
                        Text(WorldText.kindName(d.kind)).font(.acCaption).foregroundStyle(Color.muted)
                        if d.elite { Chip(text: L("élite o raro", "elite or rare"), color: .loss) }
                        if d.quest { Chip(text: L("solo con la missione", "only on the quest"), color: .muted) }
                        Spacer()
                        Text(d.chanceText).font(.acCallout).monospacedDigit()
                            .help(L("\(d.drops) volte su \(d.windows) bottini", "\(d.drops) times in \(d.windows) loot windows"))
                    }
                    HStack(spacing: 6) {
                        WorldPlaceLine(place: d.place)
                        if let lv = WorldText.levels(d.levelMin, d.levelMax) { Text("· " + lv).font(.acCaption).foregroundStyle(Color.muted) }
                    }
                }
            }
        }
    }

    private func recipes(_ list: [WorldRecipeDto]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Dove si impara la ricetta", "Where the recipe is learned")).font(.acCaption.weight(.semibold))
            ForEach(Array(list.enumerated()), id: \.offset) { _, r in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(r.name).font(.acCallout.weight(.medium))
                        Text(r.profession + (r.skill.map { " \($0)" } ?? "")).font(.acCaption).foregroundStyle(Color.muted)
                    }
                    ForEach(Array(r.trainers.enumerated()), id: \.offset) { _, t in
                        HStack(spacing: 6) {
                            Text(L("Si impara da \(t.name)", "Taught by \(t.name)")).font(.acCaption)
                            if let cost = t.cost { Text(Fmt.coins(cost)).font(.acCaption).monospacedDigit() }
                            WorldPlaceLine(place: t.place)
                        }
                    }
                    if let scroll = r.recipeItemName {
                        ForEach(Array(r.soldBy.enumerated()), id: \.offset) { _, m in
                            HStack(spacing: 6) {
                                Text(L("\(scroll) da \(m.name)", "\(scroll) from \(m.name)")).font(.acCaption)
                                Text(Fmt.coins(m.unitPrice)).font(.acCaption).monospacedDigit()
                                WorldPlaceLine(place: m.place)
                            }
                        }
                    }
                    if r.trainers.isEmpty && r.soldBy.isEmpty {
                        Text(r.recipeItemName.map { L("Si impara da \($0): nessun mercante noto la vende.", "Learned from \($0): no merchant known sells it.") }
                             ?? L("Nessun istruttore noto la insegna.", "No trainer known teaches it."))
                            .font(.acCaption).foregroundStyle(Color.muted)
                    }
                }
            }
        }
    }
}

/// «Dove farmare» on the Atlas: the places that pay the most a kill for
/// the character, at this house's prices.
struct WhereToFarmPanel: View {
    @EnvironmentObject var model: AppModel
    @State private var data: FarmIndexDto?
    @State private var characters: [CharacterSummary] = []
    @State private var characterId = ""
    @State private var open: String?

    var body: some View {
        Panel(title: L("Dove farmare", "Where to farm"), help: data?.rules, trailing: picker) {
            if let f = data {
                Text(headline(f)).font(.acCaption).foregroundStyle(Color.muted)
                if f.spots.isEmpty {
                    Text(f.emptyNote ?? L("Nessun posto da proporre.", "No place to suggest."))
                        .font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(f.spots.enumerated()), id: \.offset) { _, s in row(s) }
                    }
                }
                Text(L("Esclusi élite e rari.", "Elites and rares left out.")).font(.acCaption).foregroundStyle(Color.muted).help(f.rules)
                if !f.sessions.isEmpty { sessions(f) }
                if f.hasCatalogue { Text(f.credit).font(.acCaption2).foregroundStyle(Color.muted) }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .task(id: "\(characterId)-\(model.revision)") { await load() }
    }

    private var picker: AnyView? {
        let list = characters.filter { !$0.id.hasPrefix("bnet-") }
        guard list.count > 1 else { return nil }
        return AnyView(
            Picker("", selection: $characterId) {
                Text(L("Ultimo giocato", "Played last")).tag("")
                ForEach(list, id: \.id) { c in Text(c.name).tag(c.id) }
            }
            .labelsHidden()
            .frame(width: 190)
        )
    }

    private func headline(_ f: FarmIndexDto) -> String {
        var text = f.pace
        if let name = f.character {
            let level = f.level.map { L(", livello \($0)", ", level \($0)") } ?? ""
            text = f.measured > 0
                ? L("\(name)\(level): oro all'ora dal tuo ritmo dove l'hai misurato, altrove valore a uccisione, ai prezzi di questa casa d'aste",
                    "\(name)\(level): gold an hour from your pace where you measured it, elsewhere worth a kill, at this auction house's prices")
                : L("\(name)\(level): valore a uccisione ai prezzi di questa casa d'aste · \(f.pace)", "\(name)\(level): worth a kill at this auction house's prices · \(f.pace)")
        }
        if !f.priced && f.hasCatalogue {
            text += L(" · prezzi della casa d'aste non ancora scaricati: contano solo i mercanti", " · auction prices not downloaded yet: merchants only")
        }
        return text
    }

    private func row(_ s: FarmSpotDto) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Divider()
            HStack(spacing: 6) {
                Image(systemName: WorldText.kindSymbol(s.kind)).foregroundStyle(Color.gold).font(.acCaption)
                Text(s.name).font(.acCallout.weight(.medium))
                if let lv = WorldText.levels(s.levelMin, s.levelMax) { Text(lv).font(.acCaption).foregroundStyle(Color.muted) }
                if s.skinning { Chip(text: L("con la scuoiatura", "with skinning"), color: .gold) }
                if let note = s.skillNote { Chip(text: note, color: .muted) }
                if s.rough {
                    Chip(text: L("stima grezza", "rough"), color: .caution)
                        .help(L("Conta molto su oggetti visti poche volte.", "Much of it from items seen only a few times."))
                }
                if let r = s.ratio {
                    Chip(text: L("bottino reale \(Fmt.ratio(r)) dell'atteso", "loot \(Fmt.ratio(r)) of the expected"), color: .muted)
                        .help(L("Quanto ha reso il bottino delle tue sessioni qui rispetto a quanto il catalogo si aspettava dalle stesse uccisioni, agli stessi prezzi.",
                                "What the loot of your sessions here made against what the catalogue expected of the same kills, at the same prices."))
                }
                Spacer()
                // Gold an hour first where the character's own pace measured
                // it; else what a kill is worth.
                if let hour = s.perHour {
                    Text(Fmt.coins(hour)).font(.acCallout.weight(.semibold)).monospacedDigit()
                    Text(L("l'ora", "an hour")).font(.acCaption).foregroundStyle(Color.muted)
                } else {
                    Text(Fmt.coins(s.perKill)).font(.acCallout.weight(.semibold)).monospacedDigit()
                    Text(WorldText.unit(s.kind)).font(.acCaption).foregroundStyle(Color.muted)
                }
            }
            HStack(spacing: 6) {
                WorldPlaceLine(place: s.place)
                if s.perHour != nil {
                    Text("· " + measuredOver(s.paceSessions) + " · " + Fmt.coins(s.perKill) + " " + WorldText.unit(s.kind))
                        .font(.acCaption).foregroundStyle(Color.muted).help(s.paceWords)
                } else {
                    Text("· " + L("ritmo non misurato", "pace not measured") + " · " + L("su \(s.windows) bottini", "from \(s.windows) loot windows")).font(.acCaption).foregroundStyle(Color.muted)
                }
                Spacer()
                Button(open == s.key ? L("Meno", "Less") : L("Dettagli", "Details")) { open = open == s.key ? nil : s.key }
                    .buttonStyle(.link).font(.acCaption)
            }
            if open == s.key {
                VStack(alignment: .leading, spacing: 2) {
                    if s.perHour != nil { Text(s.paceWords).font(.acCaption).fixedSize(horizontal: false, vertical: true) }
                    Text(s.words).font(.acCaption).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(s.top.enumerated()), id: \.offset) { _, t in
                        Text("\(Fmt.number(t.units, digits: 2)) × \(t.name)" + (t.unitValue.map { " · \(Fmt.coins($0)) " + L("l'uno", "each") } ?? " · " + L("senza prezzo", "no price")))
                            .font(.acCaption).foregroundStyle(Color.muted)
                    }
                    if s.coins > 0 {
                        Text(L("monete: \(Fmt.coins(s.coins)) \(WorldText.unit(s.kind))", "coins: \(Fmt.coins(s.coins)) \(WorldText.unit(s.kind))")).font(.acCaption).foregroundStyle(Color.muted)
                    }
                }
                .padding(.leading, 20)
            }
        }
        .padding(.vertical, 3)
    }

    /// «misurato su 3 sessioni» / «measured over 3 sessions».
    private func measuredOver(_ n: UInt32) -> String {
        n == 1 ? L("misurato su 1 sessione", "measured over 1 session") : L("misurato su \(n) sessioni", "measured over \(n) sessions")
    }

    /// «Le tue sessioni»: zone, day, minutes, what it did, gold an hour,
    /// against the catalogue; the evidence line under them.
    private func sessions(_ f: FarmIndexDto) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(L("Le tue sessioni", "Your sessions")).font(.acCaption.weight(.semibold))
                if f.sessionCount > UInt32(f.sessions.count) {
                    Text(L("(le ultime \(f.sessions.count) di \(f.sessionCount))", "(the last \(f.sessions.count) of \(f.sessionCount))")).font(.acCaption).foregroundStyle(Color.muted)
                }
            }
            .help(L("L'addon le registra da solo: una sessione comincia con la prima uccisione, raccolta o pesca nel mondo aperto e finisce dopo 10 minuti senza, cambiando zona o uscendo. Il tempo attivo esclude le pause oltre 3 minuti e l'assenza (AFK).",
                    "The addon records them by itself: a session starts with the first kill, gathering or catch in the open world and ends after 10 minutes without one, on a change of zone or at logout. Active time leaves out breaks over 3 minutes and time away (AFK)."))
            ForEach(Array(f.sessions.enumerated()), id: \.offset) { _, s in sessionRow(s) }
            if let e = f.evidence {
                Text(e).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 6)
    }

    private func sessionRow(_ s: FarmSessionDto) -> some View {
        var did: [String] = []
        if s.kills > 0 { did.append(L("\(s.kills) uccisioni", "\(s.kills) kills")) }
        if s.gatherings > 0 { did.append(L("\(s.gatherings) raccolte", "\(s.gatherings) gatherings")) }
        if s.casts > 0 { did.append(L("\(s.casts) pescate", "\(s.casts) catches")) }
        var tip = [s.dayPrices ? L("Bottino \(Fmt.coins(s.lootValue)) ai prezzi di quel giorno", "Loot \(Fmt.coins(s.lootValue)) at that day's prices")
                               : L("Bottino \(Fmt.coins(s.lootValue)) ai prezzi di oggi", "Loot \(Fmt.coins(s.lootValue)) at today's prices")]
        if let r = s.repairs { tip.append(L("riparazioni \(Fmt.coins(r)) (tolte dall'oro all'ora)", "repairs \(Fmt.coins(r)) (taken off gold an hour)")) }
        if s.xp > 0 { tip.append(L("\(Fmt.int(s.xp)) PE", "\(Fmt.int(s.xp)) XP")) }
        return HStack(spacing: 6) {
            Text(s.zone).font(.acCaption).lineLimit(1)
            Text(Fmt.day(s.startedAt)).font(.acCaption).foregroundStyle(Color.muted)
            Text("\(s.minutes) min").font(.acCaption).foregroundStyle(Color.muted)
            if !did.isEmpty { Text(did.joined(separator: ", ")).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1) }
            if s.origin == "yield" { Chip(text: L("da Yield", "from Yield"), color: .muted) }
            Spacer()
            if let r = s.ratio {
                Text(L("reale/atteso \(Fmt.ratio(r))", "actual/expected \(Fmt.ratio(r))")).font(.acCaption).foregroundStyle(Color.muted)
            }
            Text(s.perHour.map { Fmt.coins($0) } ?? "—").font(.acCaption.weight(.semibold)).monospacedDigit()
            Text(L("l'ora", "an hour")).font(.acCaption).foregroundStyle(Color.muted)
        }
        .padding(.vertical, 1)
        .help(tip.joined(separator: " · "))
    }

    private func load() async {
        let market = model.market
        let id: String? = characterId.isEmpty ? nil : characterId
        characters = await model.quietCall { try $0.characters() } ?? []
        data = await model.quietCall { try $0.farmIndex(market: market, characterId: id) }
    }
}

/// The world data set in Settings › Legal and sources: its credit (the
/// licence asks for it), how old it is and what it holds.
struct WorldSourceRow: View {
    @EnvironmentObject var model: AppModel
    @State private var status: WorldStatusDto?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Link(destination: URL(string: "https://github.com/JIVESCORP/eg-link-output-wowf")!) {
                HStack(spacing: 3) {
                    Text(L("Dati del mondo: Efficient Games", "World data: Efficient Games"))
                    Image(systemName: "arrow.up.right").font(.acCaption)
                }
            }
            Text(helper).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                .help(L("Mercanti e prezzi, istruttori, creature, nodi e pesca con quello che lasciano cadere: il set di dati EG Link di Efficient Games (https://efficient.games), licenza CC BY 4.0, raccolto dai giocatori che usano il loro addon. L'app lo seleziona e lo unisce tra le build del gioco. I contenuti del gioco (i nomi) sono di Blizzard Entertainment. Nessun dato personale.",
                        "Merchants and prices, trainers, creatures, nodes and fishing with what they drop: Efficient Games' EG Link data set (https://efficient.games), CC BY 4.0, gathered by the players who use their addon. The app selects it and merges it across the game's builds. Game content (names) belongs to Blizzard Entertainment. No personal data."))
        }
        .task { status = await model.quietCall { try $0.worldStatus() } }
    }

    private var helper: String {
        let credit = status?.credit ?? L("Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco", "World data: Efficient Games (CC BY 4.0), selected and merged across game builds")
        guard let w = status else { return credit + "." }
        if w.sources > 0 {
            let build = w.build ?? "?"
            let at = w.at ?? "?"
            return credit + ". " + L(
                "Build \(build), dati fino al \(at): \(Fmt.int(w.merchants)) mercanti, \(Fmt.int(w.offers)) offerte, \(Fmt.int(w.sources)) fonti di bottino, \(Fmt.int(w.creatures)) creature, \(Fmt.int(w.trainers)) istruttori. Scaricato una volta al giorno, solo i file cambiati.",
                "Build \(build), data up to \(at): \(Fmt.int(w.merchants)) merchants, \(Fmt.int(w.offers)) offers, \(Fmt.int(w.sources)) loot sources, \(Fmt.int(w.creatures)) creatures, \(Fmt.int(w.trainers)) trainers. Downloaded once a day, only the files that changed.")
        }
        if let error = w.lastError { return credit + ". " + L("Non ancora scaricato: \(error)", "Not downloaded yet: \(error)") }
        return credit + ". " + L("Non ancora scaricato: arriva con il prossimo aggiornamento dei prezzi.", "Not downloaded yet: it comes with the next price refresh.")
    }
}
