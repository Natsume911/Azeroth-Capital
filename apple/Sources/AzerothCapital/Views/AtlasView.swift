import AppKit
import SwiftUI
import CapitalCore

/// The Atlas: Azeroth, its two continents and every zone, with the game's
/// own painted maps (drawn from the game installed on this Mac, never
/// shipped), what the game says of each zone (levels, flight points,
/// dungeon entrances, through the addon), the places the characters used,
/// the rank trainers of the path to 300, a few sentences of story written
/// for the app, and where the character farms best (the world catalogue).
@MainActor
struct AtlasView: View {
    @EnvironmentObject var model: AppModel
    @State private var atlas: AtlasViewDto?
    @Kept("atlas.zone") private var selected: UInt32? = nil
    @State private var zone: AtlasZoneDto?
    /// What did not load: the world, the zone opened.
    @State private var failed = false
    @State private var zoneFailed = false
    /// Drawn maps, small for the cards and full for the open zone.
    @State private var thumbs: [UInt32: NSImage] = [:]
    @State private var full: [UInt32: NSImage] = [:]
    @State private var hasGameRoot = GameRoot.resolve() != nil
    @State private var drawing = false
    /// The zones shown: a name to find, and a continent (`all`, a
    /// continent's map id, or `others` for battlegrounds and the rest).
    @Kept("atlas.search") private var search = ""
    @Kept("atlas.region") private var region = "all"

    var body: some View {
        Group {
            if let id = selected {
                ZoneDetail(zone: zone, image: full[id], hasGameRoot: hasGameRoot, failed: zoneFailed, retry: { await openZone(id) }, back: { selected = nil }, chooseFolder: chooseGameRoot)
                    .task(id: id) { await openZone(id) }
            } else {
                home
            }
        }
        .task(id: model.revision) {
            await load()
        }
    }

    private func load() async {
        // (A world already on screen stays there when its next reading fails.)
        let fetched = await model.call { try $0.atlas() }
        failed = fetched == nil
        if let fetched { atlas = fetched }
        await drawThumbnails()
    }

    // MARK: - Home

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap + 6) {
                if let a = atlas {
                    header(a)
                    if !hasGameRoot || a.noted == 0 || a.instances.isEmpty { infoBar(a) }
                    if search.isEmpty && region == "all" { WhereToFarmPanel() }
                    if !search.isEmpty && nothingFound(a) {
                        EmptyLine(text: L("Nessuna zona con questo nome.", "No zone by that name."),
                                  action: (title: L("Mostra tutto", "Show all"), run: { showAll() }))
                    }
                    let continents = a.continents.filter { region == "all" || region == String($0.map.mapId) }
                    ForEach(continents, id: \.map.mapId) { c in
                        let zones = matching(c.zones)
                        if !zones.isEmpty { continent(c, zones: zones) }
                    }
                    if region == "all" || region == "others" {
                        let others = matching(a.others)
                        if !others.isEmpty {
                            section(title: L("Campi di battaglia e altro", "Battlegrounds and more"), story: nil, zones: others)
                        }
                    }
                    // Dungeons and raids after the continents.
                    if region == "all" {
                        let list = a.instances.filter { matches($0.name, $0.zoneName) }
                        if (a.instances.isEmpty ? search.isEmpty : !list.isEmpty) { instances(list) }
                    }
                } else {
                    ListGap(answered: false, failed: failed, needsPrices: false, retry: { await load() }) { EmptyView() }.frame(minHeight: 200)
                }
            }
            .padding(Theme.page)
        }
    }

    /// The title line, with the world's story behind "?", and the ways to
    /// find a zone: a name and a continent.
    private func header(_ a: AtlasViewDto) -> some View {
        SplitBar(spacing: 12, wrappedBottom: 0) {
            HStack(spacing: 10) {
                Text(verbatim: a.world?.name ?? L("Atlante", "Atlas")).font(Theme.brand(26)).foregroundStyle(Color.goldBright)
                    .lineLimit(1)
                if let story = a.world?.story { HelpTip(story) }
            }
            WrapRow(spacing: 10, lineSpacing: 6, centered: true) {
                TextField(L("Cerca una zona", "Find a zone"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                Picker("", selection: $region) {
                    Text(L("Tutto", "All")).tag("all")
                    ForEach(a.continents, id: \.map.mapId) { c in Text(Fmt.continent(c.map.name)).tag(String(c.map.mapId)) }
                    if !a.others.isEmpty { Text(L("Campi di battaglia", "Battlegrounds")).tag("others") }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private func showAll() {
        search = ""
        region = "all"
    }

    /// A name (in English or as shown) that holds the search, or a second
    /// name (an instance's zone) that does.
    private func matches(_ name: String, _ more: String? = nil) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        if name.localizedCaseInsensitiveContains(q) || Fmt.continent(name).localizedCaseInsensitiveContains(q) { return true }
        if let more, more.localizedCaseInsensitiveContains(q) { return true }
        return false
    }

    private func matching(_ zones: [AtlasMapDto]) -> [AtlasMapDto] {
        zones.filter { matches($0.name) }
    }

    private func nothingFound(_ a: AtlasViewDto) -> Bool {
        let continents = a.continents.filter { region == "all" || region == String($0.map.mapId) }
        let zones = continents.flatMap { $0.zones } + (region == "all" || region == "others" ? a.others : [])
        let instances = region == "all" ? a.instances.filter { matches($0.name, $0.zoneName) } : []
        return matching(zones).isEmpty && instances.isEmpty
    }

    /// Blizzard's own dungeons and raids: their pictures and descriptions,
    /// from the game's Adventure Guide; with none yet, the line that says
    /// how to get them.
    private func instances(_ list: [AtlasInstanceDto]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Dungeon e incursioni", "Dungeons and raids")).font(Theme.brand(24)).foregroundStyle(Color.gold)
            if list.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "book.closed.fill").foregroundStyle(Color.gold)
                    Text(L("Immagini e descrizioni di ogni dungeon e incursione arrivano dall'API ufficiale di Blizzard, in italiano: servono le tue chiavi Battle.net.",
                           "Every dungeon's and raid's picture and description come from Blizzard's official API: it takes your Battle.net keys."))
                        .font(.acCallout).foregroundStyle(Color.muted).lineLimit(1)
                    Button(L("Impostazioni", "Settings")) { model.openSettings(SettingsTab.battleNet) }.buttonStyle(GoldLink())
                    Button(L("Scarica ora", "Download now")) { downloadJournal() }.buttonStyle(GoldLink())
                        .disabled(model.busy)
                    Spacer(minLength: 0)
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: Theme.gap, alignment: .top)], alignment: .leading, spacing: Theme.gap) {
                    ForEach(list, id: \.id) { i in
                        Button { if let z = i.zone { selected = z } } label: { InstanceCard(instance: i) }
                            .buttonStyle(.plain)
                            .disabled(i.zone == nil)
                    }
                }
                Text(L("Immagini e descrizioni: © Blizzard Entertainment, dall'API ufficiale di Battle.net.", "Pictures and descriptions: © Blizzard Entertainment, from the official Battle.net API."))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
        }
    }

    /// The Adventure Guide now; without keys, says where they go.
    private func downloadJournal() {
        Task {
            if await model.refreshJournal() == false {
                model.errorMessage = L("Aggiungi le chiavi Battle.net nelle Impostazioni, poi riprova.", "Add the Battle.net keys in Settings, then try again.")
            }
        }
    }

    /// One bar for what the Atlas still needs (the game folder or a first
    /// login for the painted maps, the Battle.net keys for the dungeons'
    /// pictures): a plain button for each step not done.
    private func infoBar(_ a: AtlasViewDto) -> some View {
        let maps: String? = !hasGameRoot
            ? L("Scegli una volta la cartella World of Warcraft: l'app ne legge le mappe sul tuo Mac, senza cambiare nulla.",
                "Choose the World of Warcraft folder once: the app reads its maps on your Mac and changes nothing.")
            : (a.noted == 0
                ? L("Entra in gioco una volta con l'addon aggiornato: annota da solo mappe, livelli, punti di volo e dungeon di ogni zona. Poi sincronizza.",
                    "Log in once with the updated addon: it notes every zone's map, levels, flight points and dungeons by itself. Then sync.")
                : nil)
        let title = maps != nil
            ? L("Le mappe dipinte del gioco, zona per zona", "The game's painted maps, zone by zone")
            : L("Le tavole ufficiali della Guida dell'avventuriero", "The Adventure Guide's official pictures")
        let text = maps ?? L("Immagini e descrizioni di dungeon e incursioni, dall'API ufficiale di Blizzard.", "Pictures and descriptions of dungeons and raids, from Blizzard's official API.")
        return HStack(spacing: 14) {
            Image(systemName: "map.fill").font(.acSystem(size: 22)).foregroundStyle(Color.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.acHeadline)
                Text(text).font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !hasGameRoot {
                Button(L("Scegli la cartella…", "Choose the folder…")) { chooseGameRoot() }
                    .buttonStyle(.bordered)
            }
            if a.instances.isEmpty {
                Button(L("Scarica le tavole", "Download the pictures")) { downloadJournal() }
                    .buttonStyle(.bordered)
                    .disabled(model.busy)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Color.gold.opacity(0.5), lineWidth: 1))
    }

    private func continent(_ c: AtlasContinentDto, zones: [AtlasMapDto]) -> some View {
        section(title: Fmt.continent(c.map.name), story: c.map.story, zones: zones, banner: thumbs[c.map.mapId])
    }

    private func section(title: String, story: String?, zones: [AtlasMapDto], banner: NSImage? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                if let banner {
                    Image(nsImage: banner).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                        .frame(width: 180, height: 120).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: title).font(Theme.brand(24)).foregroundStyle(Color.gold)
                    // The story behind "?": the zones come first.
                    if let story { HelpTip(story) }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: Theme.gap, alignment: .top)], alignment: .leading, spacing: Theme.gap) {
                ForEach(zones, id: \.mapId) { z in
                    Button { selected = z.mapId } label: { ZoneCard(zone: z, image: thumbs[z.mapId]) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Loading

    /// Every noted map, drawn once (the first time takes a while: the
    /// engine draws them all in one go and keeps them), kept small.
    private func drawThumbnails() async {
        guard hasGameRoot, let a = atlas, !drawing else { return }
        drawing = true
        defer { drawing = false }
        var ids: [UInt32] = []
        for c in a.continents {
            if c.map.hasArt { ids.append(c.map.mapId) }
            ids += c.zones.filter(\.hasArt).map(\.mapId)
        }
        ids += a.others.filter(\.hasArt).map(\.mapId)
        for id in ids where thumbs[id] == nil {
            let found = await model.gameMap(mapId: id)
            guard let url = found.image, let image = NSImage(contentsOf: url) else { continue }
            thumbs[id] = image.scaled(toWidth: 480)
        }
    }

    private func openZone(_ id: UInt32) async {
        zone = nil
        zoneFailed = false
        let fetched = await model.call { try $0.atlasZone(mapId: id) }
        // (Another zone opened while this one was read: its own is coming.)
        guard selected == id else { return }
        zone = fetched ?? nil
        zoneFailed = zone == nil
        if hasGameRoot, full[id] == nil, zone?.map.hasArt == true {
            let found = await model.gameMap(mapId: id)
            if let url = found.image { full[id] = NSImage(contentsOf: url) }
        }
    }

    private func chooseGameRoot() {
        switch GameRoot.choose(near: model.wowFolder) {
        case .chosen:
            hasGameRoot = true
            Task { @MainActor in await drawThumbnails() }
        case .cancelled:
            break
        case .wrong:
            model.errorMessage = L("Questa non sembra la cartella World of Warcraft: scegli quella che contiene _forever_ e Data.",
                                   "This does not look like the World of Warcraft folder: choose the one holding _forever_ and Data.")
        }
    }
}

// MARK: - A zone's card

private struct ZoneCard: View {
    let zone: AtlasMapDto
    let image: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The game's own painting of the zone, or none at all.
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(height: 120)
                    .frame(maxWidth: .infinity)
                    .clipped()
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: zone.name).font(.acHeadline).lineLimit(1)
                    Spacer(minLength: 4)
                    if let lo = zone.levelMin, let hi = zone.levelMax {
                        Text(verbatim: lo == hi ? "\(lo)" : "\(lo)–\(hi)")
                            .font(.acCaption.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.gold.opacity(0.18), in: Capsule())
                            .foregroundStyle(Color.gold)
                            .help(L("Livelli", "Levels"))
                    }
                }
                if let story = zone.story {
                    Text(verbatim: story).font(.acCaption).foregroundStyle(Color.muted).lineLimit(3)
                }
                HStack(spacing: 12) {
                    if zone.flights > 0 { Label("\(zone.flights)", systemImage: "bird.fill").help(L("Punti di volo", "Flight points")) }
                    if zone.entrances > 0 { Label("\(zone.entrances)", systemImage: "door.left.hand.open").help(L("Dungeon", "Dungeons")) }
                    if zone.places > 0 { Label("\(zone.places)", systemImage: "mappin.and.ellipse").help(L("Luoghi che hai usato", "Places you used")) }
                    if zone.nodes > 0 { Label("\(zone.nodes)", systemImage: "leaf.fill").help(L("Nodi di raccolta", "Gathering nodes")) }
                    if zone.instances > 0 { Label("\(zone.instances)", systemImage: "book.closed.fill").help(L("Dungeon e incursioni della Guida", "Dungeons and raids of the Guide")) }
                }
                .font(.acCaption2).foregroundStyle(Color.muted)
            }
            .padding(12)
        }
        .card()
        .contentShape(Rectangle())
    }
}

// MARK: - A zone in full

private struct ZoneDetail: View {
    @EnvironmentObject var model: AppModel
    let zone: AtlasZoneDto?
    let image: NSImage?
    let hasGameRoot: Bool
    /// The zone did not load, and how to ask for it again.
    let failed: Bool
    let retry: () async -> Void
    let back: () -> Void
    let chooseFolder: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                Button(action: back) { Label(L("Atlante", "Atlas"), systemImage: "chevron.left") }
                    .buttonStyle(.link)
                if let z = zone {
                    header(z)
                    HStack(alignment: .top, spacing: Theme.gap) {
                        PinnedMap(image: image, pins: z.pins)
                            .frame(minWidth: 300, maxWidth: .infinity)
                            .card()
                        VStack(alignment: .leading, spacing: Theme.gap) {
                            if let story = z.map.story {
                                Panel(title: L("Storia", "Story")) {
                                    Text(verbatim: story).font(.acBody).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            facts(z)
                        }
                        .frame(width: 340)
                    }
                    if !z.instances.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(L("Dungeon e incursioni", "Dungeons and raids")).font(Theme.brand(20)).foregroundStyle(Color.gold)
                            ForEach(z.instances, id: \.id) { i in InstanceRow(instance: i) }
                            Text(L("Immagini e descrizioni: © Blizzard Entertainment, dall'API ufficiale di Battle.net.", "Pictures and descriptions: © Blizzard Entertainment, from the official Battle.net API."))
                                .font(.acCaption).foregroundStyle(Color.muted)
                        }
                    }
                    if image == nil && z.map.hasArt && !hasGameRoot {
                        Button(L("Mostra la mappa vera: scegli la cartella World of Warcraft…", "Show the real map: choose the World of Warcraft folder…"), action: chooseFolder)
                            .buttonStyle(.borderedProminent)
                    }
                    lists(z)
                } else {
                    ListGap(answered: false, failed: failed, needsPrices: false, retry: retry) { EmptyView() }.frame(minHeight: 200)
                }
            }
            .padding(Theme.page)
        }
    }

    private func header(_ z: AtlasZoneDto) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: z.map.name).font(Theme.brand(30)).foregroundStyle(Color.goldBright)
            if let parent = z.parentName { Text(verbatim: Fmt.continent(parent)).font(.acTitle3).foregroundStyle(Color.muted) }
            Spacer()
            if let lo = z.map.levelMin, let hi = z.map.levelMax {
                Text(Lf("Livelli {lo}–{hi}", "Levels {lo}–{hi}", ["lo": "\(lo)", "hi": "\(hi)"]))
                    .font(.acCallout.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Color.gold.opacity(0.18), in: Capsule())
                    .foregroundStyle(Color.gold)
            }
        }
    }

    private func facts(_ z: AtlasZoneDto) -> some View {
        Panel(title: L("Sulla mappa", "On the map")) {
            ForEach(PinKind.order, id: \.self) { kind in
                let n = z.pins.filter { $0.kind == kind }.count
                if n > 0 {
                    HStack(spacing: 8) {
                        PinIcon(kind: kind, size: 18)
                        Text(PinKind.title(kind))
                        Spacer()
                        Text("\(n)").monospacedDigit().foregroundStyle(Color.muted)
                    }
                    .font(.acCallout)
                }
            }
            if z.pins.isEmpty {
                Text(L("Niente ancora: l'addon annota punti di volo e dungeon all'accesso, e i luoghi quando ne apri la finestra.",
                       "Nothing yet: the addon notes flight points and dungeons at login, and places when you open their window."))
                    .font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func lists(_ z: AtlasZoneDto) -> some View {
        let columns = [GridItem(.adaptive(minimum: 300), spacing: Theme.gap, alignment: .top)]
        LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.gap) {
            ForEach(PinKind.order, id: \.self) { kind in
                let pins = z.pins.filter { $0.kind == kind }
                if !pins.isEmpty {
                    Panel(title: PinKind.title(kind)) {
                        ForEach(Array(pins.enumerated()), id: \.offset) { _, p in
                            HStack(spacing: 8) {
                                PinIcon(kind: kind, size: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: p.name.isEmpty ? PinKind.title(kind) : p.name)
                                    if let d = PinKind.detail(p) { Text(verbatim: d).font(.acCaption).foregroundStyle(Color.muted) }
                                }
                                Spacer()
                                Text(String(format: "%.1f, %.1f", p.x, p.y)).font(.acCaption.monospacedDigit()).foregroundStyle(Color.muted)
                            }
                            .font(.acCallout)
                        }
                    }
                }
            }
            if !z.nodes.isEmpty {
                Panel(title: L("Nodi di raccolta", "Gathering nodes")) {
                    ForEach(Array(z.nodes.enumerated()), id: \.offset) { _, n in
                        HStack(spacing: 8) {
                            Image(systemName: NodeKind.symbol(n.kind)).foregroundStyle(NodeKind.colour(n.kind))
                            Text(verbatim: n.name)
                            Spacer()
                            Text("\(n.count)").monospacedDigit().foregroundStyle(Color.muted)
                        }
                        .font(.acCallout)
                    }
                }
            }
        }
    }
}

// MARK: - Pins

enum PinKind {
    static let order = ["flight", "entrance", "rank", "trainer", "auction", "bank", "mail", "merchant"]

    static func title(_ kind: String) -> String {
        switch kind {
        case "flight": return L("Punti di volo", "Flight points")
        case "entrance": return L("Dungeon e incursioni", "Dungeons and raids")
        case "rank": return L("Istruttori di rango", "Rank trainers")
        case "trainer": return L("Istruttori", "Trainers")
        case "auction": return L("Case d'aste", "Auction houses")
        case "bank": return L("Banche", "Banks")
        case "mail": return L("Cassette della posta", "Mailboxes")
        case "merchant": return L("Mercanti", "Merchants")
        default: return kind
        }
    }

    static func symbol(_ kind: String) -> String {
        switch kind {
        case "flight": return "bird.fill"
        case "entrance": return "door.left.hand.open"
        case "rank": return "star.fill"
        case "trainer": return "graduationcap.fill"
        case "auction": return "building.columns.fill"
        case "bank": return "banknote.fill"
        case "mail": return "envelope.fill"
        default: return "cart.fill"
        }
    }

    static func colour(_ kind: String) -> Color {
        switch kind {
        case "flight": return Color(nsColor: NSColor(hex: 0x4A9BD9))
        case "entrance": return Color(nsColor: NSColor(hex: 0xB04A4A))
        case "rank": return Color.gold
        case "auction": return Color(nsColor: NSColor(hex: 0x8A6FC9))
        default: return Color(nsColor: NSColor(hex: 0x6F8F7A))
        }
    }

    /// A line under a pin's name: whom a flight point serves, what a rank
    /// trainer teaches, which house an auction house is.
    static func detail(_ p: AtlasPin) -> String? {
        switch p.kind {
        case "flight":
            if p.detail == "alliance" { return L("Alleanza", "Alliance") }
            if p.detail == "horde" { return L("Orda", "Horde") }
            return nil
        case "rank":
            let parts = p.detail.split(separator: " ").map(String.init)
            guard parts.count >= 2 else { return nil }
            let faction = parts.count > 2 ? parts[2] : ""
            let who = faction == "alliance" ? L(" · Alleanza", " · Alliance") : faction == "horde" ? L(" · Orda", " · Horde") : ""
            return "\(Fmt.profession(parts[0])) · \(Fmt.rank(parts[1]))\(who)"
        case "auction":
            return p.detail == "neutral" ? L("Blackwater, per entrambe le fazioni", "Blackwater, for both factions") : nil
        default:
            return nil
        }
    }
}

struct PinIcon: View {
    let kind: String
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.55)).frame(width: size + 6, height: size + 6)
            Circle().fill(PinKind.colour(kind)).frame(width: size + 2, height: size + 2)
            Image(systemName: PinKind.symbol(kind)).font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(.white)
        }
    }
}

/// The zone's map with its pins, in the map's own proportions.
private struct PinnedMap: View {
    let image: NSImage?
    let pins: [AtlasPin]

    private var ratio: CGFloat {
        guard let image, image.size.height > 0 else { return 1002.0 / 668.0 }
        return image.size.width / image.size.height
    }

    var body: some View {
        GeometryReader { geo in
            let width: CGFloat = min(geo.size.width, geo.size.height * ratio)
            let height: CGFloat = width / ratio
            ZStack(alignment: .topLeading) {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high).frame(width: width, height: height)
                } else {
                    // The pins on a plain field until the game's own map is drawn.
                    RoundedRectangle(cornerRadius: 8).fill(Color.well).frame(width: width, height: height)
                }
                ForEach(Array(pins.enumerated()), id: \.offset) { _, p in
                    PinIcon(kind: p.kind, size: 16)
                        .help(Text(verbatim: p.name.isEmpty ? PinKind.title(p.kind) : p.name))
                        .position(x: CGFloat(p.x) / 100 * width, y: CGFloat(p.y) / 100 * height)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(ratio, contentMode: .fit)
        .padding(8)
    }
}

extension NSImage {
    /// A copy at most `width` points wide, for cards (a full map is large).
    func scaled(toWidth width: CGFloat) -> NSImage {
        guard size.width > width, size.width > 0 else { return self }
        let target = NSSize(width: width, height: (size.height * width / size.width).rounded())
        let out = NSImage(size: target)
        out.lockFocus()
        draw(in: NSRect(origin: .zero, size: target), from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
    }
}

// MARK: - Dungeons and raids

/// Blizzard's picture of a dungeon or raid, loaded from its image service.
private struct OfficialPicture: View {
    let url: String?
    var height: CGFloat = 140

    var body: some View {
        if let url, let u = URL(string: url), url.hasPrefix("https://render.worldofwarcraft.com/") {
            // A picture Blizzard's service does not have (some wings of a
            // dungeon have none) leaves no empty box behind.
            AsyncImage(url: u) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                        .frame(height: height)
                        .frame(maxWidth: .infinity)
                        .clipped()
                case .failure:
                    EmptyView()
                default:
                    Color.well.frame(height: height).frame(maxWidth: .infinity)
                }
            }
        }
    }
}

private struct InstanceCard: View {
    let instance: AtlasInstanceDto

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OfficialPicture(url: instance.tile)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: instance.name).font(.acHeadline).lineLimit(1)
                    Spacer(minLength: 4)
                    if instance.raid {
                        Text(L("Incursione", "Raid")).font(.acCaption2.weight(.bold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.loss.opacity(0.2), in: Capsule())
                            .foregroundStyle(Color.loss)
                    }
                }
                HStack(spacing: 6) {
                    if let z = instance.zoneName { Text(verbatim: z) }
                    if let lv = instance.minLevel { Text(Lf("· dal livello {min_level}", "· from level {min_level}", ["min_level": "\(lv)"])) }
                }
                .font(.acCaption).foregroundStyle(Color.muted)
                if !instance.description.isEmpty {
                    Text(verbatim: instance.description).font(.acCaption).foregroundStyle(Color.muted).lineLimit(4)
                }
            }
            .padding(12)
        }
        .card()
        .contentShape(Rectangle())
    }
}

private struct InstanceRow: View {
    let instance: AtlasInstanceDto

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            OfficialPicture(url: instance.tile, height: 120)
                .frame(width: 220)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: instance.name).font(.acTitle3.weight(.semibold))
                    if instance.raid {
                        Text(L("Incursione", "Raid")).font(.acCaption2.weight(.bold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.loss.opacity(0.2), in: Capsule())
                            .foregroundStyle(Color.loss)
                    }
                    if let lv = instance.minLevel { Text(Lf("dal livello {min_level}", "from level {min_level}", ["min_level": "\(lv)"])).font(.acCallout).foregroundStyle(Color.muted) }
                }
                Text(verbatim: instance.description).font(.acCallout).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .card()
    }
}
