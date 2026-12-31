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
        if let lo, let hi, lo != hi { return Lf("livelli {lo}–{hi}", "levels {lo}–{hi}", ["lo": "\(lo)", "hi": "\(hi)"]) }
        let l = hi ?? lo ?? 0
        return Lf("livello {hi}", "level {hi}", ["hi": "\(l)"])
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
        if let build { parts.append(Lf("build {build}", "build {build}", ["build": "\(build)"])) }
        if let at { parts.append(Lf("dati fino al {at}", "data up to {at}", ["at": "\(at)"])) }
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
                        if let stock = m.stock { Chip(text: Lf("limitato: {stock}", "limited: {stock}", ["stock": "\(stock)"]), color: .gold) }
                        Spacer()
                        Text(Fmt.coins(m.unitPrice) + L(" l'uno", " each")).font(.acCallout).monospacedDigit()
                    }
                    HStack(spacing: 6) {
                        WorldPlaceLine(place: m.place)
                        if let standing = m.standing {
                            Text("· " + Lf("prezzo con reputazione {standing}", "{standing} price", ["standing": "\(standing)"])).font(.acCaption).foregroundStyle(Color.muted)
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
                            .help(Lf("{drops} volte su {windows} bottini", "{drops} times in {windows} loot windows", ["drops": "\(d.drops)", "windows": "\(d.windows)"]))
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
                            Text(Lf("Si impara da {name}", "Taught by {name}", ["name": "\(t.name)"])).font(.acCaption)
                            if let cost = t.cost { Text(Fmt.coins(cost)).font(.acCaption).monospacedDigit() }
                            WorldPlaceLine(place: t.place)
                        }
                    }
                    if let scroll = r.recipeItemName {
                        ForEach(Array(r.soldBy.enumerated()), id: \.offset) { _, m in
                            HStack(spacing: 6) {
                                Text(Lf("{recipe_item_name} da {name}", "{recipe_item_name} from {name}", ["recipe_item_name": "\(scroll)", "name": "\(m.name)"])).font(.acCaption)
                                Text(Fmt.coins(m.unitPrice)).font(.acCaption).monospacedDigit()
                                WorldPlaceLine(place: m.place)
                            }
                        }
                    }
                    if r.trainers.isEmpty && r.soldBy.isEmpty {
                        Text(r.recipeItemName.map { Lf("Si impara da {recipe_item_name}: nessun mercante noto la vende.", "Learned from {recipe_item_name}: no merchant known sells it.", ["recipe_item_name": "\($0)"]) }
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
    @State private var failed = false
    @State private var characters: [CharacterSummary] = []
    @Kept("farm.character") private var characterId = ""
    @Kept("farm.open") private var open: String? = nil

    var body: some View {
        Panel(title: L("Dove farmare", "Where to farm"), help: data?.rules, trailing: picker) {
            if let f = data {
                // Without a character nothing was worked out: its line says
                // so, not the prices or the pace.
                if f.character != nil { Text(headline(f)).font(.acCaption).foregroundStyle(Color.muted) }
                if f.spots.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(f.emptyNote ?? L("Nessun posto da proporre.", "No place to suggest."))
                            .font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        if f.character == nil {
                            Button(model.gameAction.title, action: model.gameAction.run).buttonStyle(GoldLink()).font(.acCallout)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(f.spots.enumerated()), id: \.offset) { _, s in row(s) }
                    }
                }
                if !f.spots.isEmpty { Text(L("Esclusi élite e rari.", "Elites and rares left out.")).font(.acCaption).foregroundStyle(Color.muted).help(f.rules) }
                if !f.sessions.isEmpty { sessions(f) }
                if f.hasCatalogue { Text(f.credit).font(.acCaption2).foregroundStyle(Color.muted) }
            } else {
                ListGap(answered: false, failed: failed, needsPrices: false, line: true, retry: { await load() }) { EmptyView() }.frame(minHeight: 60)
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
            let level = f.level.map { Lf(", livello {x}", ", level {x}", ["x": "\($0)"]) } ?? ""
            text = !f.spots.isEmpty && f.spots.allSatisfy({ rate($0) != nil })
                ? Lf("{who}: oro all'ora ai prezzi di questa casa d'aste; ogni riga dice da dove viene", "{who}: gold an hour at this auction house's prices; each row says where it comes from", ["who": "\(name)\(level)"])
                : f.measured > 0
                ? Lf("{name}{level}: oro all'ora dal tuo ritmo dove l'hai misurato, altrove valore a uccisione, ai prezzi di questa casa d'aste", "{name}{level}: gold an hour from your pace where you measured it, elsewhere worth a kill, at this auction house's prices", ["name": "\(name)", "level": "\(level)"])
                : Lf("{name}{level}: valore a uccisione ai prezzi di questa casa d'aste · {pace}", "{name}{level}: worth a kill at this auction house's prices · {pace}", ["name": "\(name)", "level": "\(level)", "pace": "\(f.pace)"])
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
                    Chip(text: Lf("bottino reale {ratio} dell'atteso", "loot {ratio} of the expected", ["ratio": "\(Fmt.ratio(r))"]), color: .muted)
                        .help(L("Quanto ha reso il bottino delle tue sessioni qui rispetto a quanto il catalogo si aspettava dalle stesse uccisioni, agli stessi prezzi.",
                                "What the loot of your sessions here made against what the catalogue expected of the same kills, at the same prices."))
                }
                Spacer()
                // Gold an hour first, with where it comes from; without it,
                // what a kill is worth.
                if let r = rate(s) {
                    if r.about { Text(L("circa", "about")).font(.acCaption).foregroundStyle(Color.muted) }
                    Text(Fmt.coins(r.hour)).font(.acCallout.weight(.semibold)).monospacedDigit()
                    Text(L("l'ora", "an hour")).font(.acCaption).foregroundStyle(Color.muted)
                } else {
                    Text(Fmt.coins(s.perKill)).font(.acCallout.weight(.semibold)).monospacedDigit()
                    Text(WorldText.unit(s.kind)).font(.acCaption).foregroundStyle(Color.muted)
                }
            }
            HStack(spacing: 6) {
                WorldPlaceLine(place: s.place)
                if let r = rate(s) {
                    Text("· " + r.words + " · " + Fmt.coins(s.perKill) + " " + WorldText.unit(s.kind))
                        .font(.acCaption).foregroundStyle(Color.muted).help(s.paceWords)
                } else {
                    Text("· " + L("ritmo non misurato", "pace not measured") + " · " + Lf("su {windows} bottini", "from {windows} loot windows", ["windows": "\(s.windows)"])).font(.acCaption).foregroundStyle(Color.muted)
                }
                Spacer()
                Button(open == s.key ? L("Meno", "Less") : L("Dettagli", "Details")) { open = open == s.key ? nil : s.key }
                    .buttonStyle(.link).font(.acCaption)
            }
            if open == s.key {
                VStack(alignment: .leading, spacing: 2) {
                    if rate(s) != nil { Text(s.paceWords).font(.acCaption).fixedSize(horizontal: false, vertical: true) }
                    Text(s.words).font(.acCaption).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(s.top.enumerated()), id: \.offset) { _, t in
                        Text("\(Fmt.number(t.units, digits: 2)) × \(t.name)" + (t.unitValue.map { " · \(Fmt.coins($0)) " + L("l'uno", "each") } ?? " · " + L("senza prezzo", "no price")))
                            .font(.acCaption).foregroundStyle(Color.muted)
                    }
                    if s.coins > 0 {
                        Text(Lf("monete: {coins} {world_text}", "coins: {coins} {world_text}", ["coins": "\(Fmt.coins(s.coins))", "world_text": "\(WorldText.unit(s.kind))"])).font(.acCaption).foregroundStyle(Color.muted)
                    }
                }
                .padding(.leading, 20)
            }
        }
        .padding(.vertical, 3)
    }

    /// A spot's gold an hour and where it comes from: `here` (the
    /// character's sessions on it), `yours` (its pace on other spots) or
    /// `typical` (nobody measured it: arithmetic at a usual pace, from `low`
    /// to `high`). Nil when the engine gives no figure for it.
    private func rate(_ s: FarmSpotDto) -> (hour: Int64, words: String, about: Bool)? {
        if let hour = s.perHour { return (hour, measuredOver(s.paceSessions), false) }
        guard s.hour > 0 else { return nil }
        if s.basis == "yours" { return (s.hour, L("al tuo ritmo in altri posti", "at your pace on other spots"), true) }
        let words = s.low < s.high
            ? Lf("non misurato: da {low} a {high}", "not measured: {low} to {high}", ["low": Fmt.coins(s.low), "high": Fmt.coins(s.high)])
            : L("ritmo non misurato", "pace not measured")
        return (s.hour, words, true)
    }

    /// «misurato su 3 sessioni» / «measured over 3 sessions».
    private func measuredOver(_ n: UInt32) -> String {
        n == 1 ? L("misurato su 1 sessione", "measured over 1 session") : Lf("misurato su {n} sessioni", "measured over {n} sessions", ["n": "\(n)"])
    }

    /// «Le tue sessioni»: zone, day, minutes, what it did, gold an hour,
    /// against the catalogue; the evidence line under them.
    private func sessions(_ f: FarmIndexDto) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(L("Le tue sessioni", "Your sessions")).font(.acCaption.weight(.semibold))
                if f.sessionCount > UInt32(f.sessions.count) {
                    Text(Lf("(le ultime {sessions} di {session_count})", "(the last {sessions} of {session_count})", ["sessions": "\(f.sessions.count)", "session_count": "\(f.sessionCount)"])).font(.acCaption).foregroundStyle(Color.muted)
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
        if s.kills > 0 { did.append(Lf("{kills} uccisioni", "{kills} kills", ["kills": "\(s.kills)"])) }
        if s.gatherings > 0 { did.append(Lf("{gatherings} raccolte", "{gatherings} gatherings", ["gatherings": "\(s.gatherings)"])) }
        if s.casts > 0 { did.append(Lf("{casts} pescate", "{casts} catches", ["casts": "\(s.casts)"])) }
        var tip = [s.dayPrices ? Lf("Bottino {loot} ai prezzi di quel giorno", "Loot {loot} at that day's prices", ["loot": "\(Fmt.coins(s.lootValue))"])
                               : Lf("Bottino {loot} ai prezzi di oggi", "Loot {loot} at today's prices", ["loot": "\(Fmt.coins(s.lootValue))"])]
        if let r = s.repairs { tip.append(Lf("riparazioni {repairs} (tolte dall'oro all'ora)", "repairs {repairs} (taken off gold an hour)", ["repairs": "\(Fmt.coins(r))"])) }
        if s.xp > 0 { tip.append(Lf("{xp} PE", "{xp} XP", ["xp": "\(Fmt.int(s.xp))"])) }
        return HStack(spacing: 6) {
            Text(s.zone).font(.acCaption).lineLimit(1)
            Text(Fmt.day(s.startedAt)).font(.acCaption).foregroundStyle(Color.muted)
            Text("\(s.minutes) min").font(.acCaption).foregroundStyle(Color.muted)
            if !did.isEmpty { Text(did.joined(separator: ", ")).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1) }
            if s.origin == "yield" { Chip(text: L("da Yield", "from Yield"), color: .muted) }
            Spacer()
            if let r = s.ratio {
                Text(Lf("reale/atteso {ratio}", "actual/expected {ratio}", ["ratio": "\(Fmt.ratio(r))"])).font(.acCaption).foregroundStyle(Color.muted)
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
        // (What is on screen stays there when its next reading fails.)
        let fetched = await model.quietCall { try $0.farmIndex(market: market, characterId: id) }
        failed = fetched == nil
        if let fetched { data = fetched }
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
            return credit + ". " + Lf("Build {build}, dati fino al {at}: {merchants} mercanti, {offers} offerte, {sources} fonti di bottino, {creatures} creature, {trainers} istruttori. Scaricato una volta al giorno, solo i file cambiati.", "Build {build}, data up to {at}: {merchants} merchants, {offers} offers, {sources} loot sources, {creatures} creatures, {trainers} trainers. Downloaded once a day, only the files that changed.", ["build": "\(build)", "at": "\(at)", "merchants": "\(Fmt.int(w.merchants))", "offers": "\(Fmt.int(w.offers))", "sources": "\(Fmt.int(w.sources))", "creatures": "\(Fmt.int(w.creatures))", "trainers": "\(Fmt.int(w.trainers))"])
        }
        if let error = w.lastError { return credit + ". " + Lf("Non ancora scaricato: {last_error}", "Not downloaded yet: {last_error}", ["last_error": "\(error)"]) }
        return credit + ". " + L("Non ancora scaricato: arriva con il prossimo aggiornamento dei prezzi.", "Not downloaded yet: it comes with the next price refresh.")
    }
}
