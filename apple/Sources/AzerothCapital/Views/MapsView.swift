import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CapitalCore

/// Farming maps: the gathering nodes recorded in game, the shortest loop
/// between them for each zone, on the zone's real map, and the way to take
/// that loop into the game (the addon's route with TomTom, or `/way`).
///
/// The zone's real map is drawn from the game installed on this Mac (the
/// World of Warcraft folder, chosen once and only read): no Blizzard map
/// art is shipped with the app or downloaded. Until it is chosen, the page
/// says how to see it, in place of the map.
@MainActor
struct MapsView: View {
    @EnvironmentObject var model: AppModel
    @State private var zones: [String] = []
    @Kept("maps.zone") private var zone: String? = nil
    @Kept("maps.kind") private var kind: String? = nil
    @State private var route: Route?
    /// The loop being read, and the one that did not load.
    @State private var routeLoading = false
    @State private var routeFailed = false
    @State private var background: NSImage?
    /// The zone's real map, and what is missing when there is none.
    @State private var gameMap: NSImage?
    @State private var mapNote: String?
    @State private var loadingMap = false
    @State private var hasGameRoot = GameRoot.resolve() != nil
    /// On the loop (default) or the whole zone.
    @Kept("maps.whole") private var wholeZone = false
    /// The node picked in the list, shown larger on the map.
    @State private var selected: Int?

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 10) {
                toolbar
                mapCard
            }
            .padding(Theme.page - 6)
            .frame(minWidth: 400)
            sidePanel.frame(minWidth: 260, idealWidth: 340)
        }
        .task(id: model.revision) {
            zones = await model.call { try $0.zones() } ?? zones
            if zone == nil { zone = zones.first }
            await loadRoute()
        }
        .onChange(of: zone) { _ in selected = nil; Task { @MainActor in await loadRoute() } }
        .onChange(of: kind) { _ in selected = nil; Task { @MainActor in await loadRoute() } }
    }

    // MARK: - Toolbar

    /// One line, nothing cut: the zone and what to show as two menus, and
    /// the rest in a third. (Two versions of the bar kept side by side to
    /// fit the window left a menu stuck open when one replaced the other.)
    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker(selection: $zone) {
                Text(L("Scegli una zona", "Choose a zone")).tag(String?.none)
                ForEach(zones, id: \.self) { Text(verbatim: $0).tag(String?.some($0)) }
            } label: {
                Image(systemName: "map").foregroundStyle(Color.gold)
            }
            .pickerStyle(.menu)
            .frame(minWidth: 180, maxWidth: 300)
            kindPicker.pickerStyle(.menu).fixedSize()
            Spacer(minLength: 8)
            Menu {
                Button(L("Cartella di World of Warcraft…", "World of Warcraft folder…")) { chooseGameRoot() }
                Button(L("Immagine di sfondo…", "Background image…")) { chooseBackground() }
                Divider()
                Button(L("Importa punti…", "Import points…")) { importPoints() }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L("Altro", "More"))
        }
    }

    private var kindPicker: some View {
        Picker(L("Mostra", "Show"), selection: $kind) {
            Text(L("Tutto", "All")).tag(String?.none)
            Text(L("Erbe", "Herbs")).tag(String?.some("herb"))
            Text(L("Minerali", "Ore")).tag(String?.some("ore"))
            Text(L("Pesca", "Fishing")).tag(String?.some("fish"))
            Text(L("Segnati", "Marked")).tag(String?.some("manual"))
        }
    }

    // MARK: - Map

    private var mapImage: NSImage? { gameMap ?? background }

    /// The real map's invitation above the map (never over a node), then
    /// the map with its zoom switch in a corner.
    private var mapCard: some View {
        VStack(spacing: 10) {
            if mapImage == nil { mapBanner }
            ZStack(alignment: .topTrailing) {
                MapCanvas(route: route, background: mapImage, wholeZone: wholeZone, selected: selected) { selected = $0 }
                    .padding(8)
                if let r = route, !r.points.isEmpty {
                    Picker("", selection: $wholeZone) {
                        Text(L("Sul percorso", "On the loop")).tag(false)
                        Text(L("Zona intera", "Whole zone")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .padding(16)
                }
                if (route?.points.isEmpty ?? true) && zone != nil && !routeLoading {
                    VStack(spacing: 6) {
                        if routeFailed {
                            Text(L("Il percorso non si è caricato.", "The loop did not load."))
                            Button(L("Riprova", "Try again")) { Task { @MainActor in await loadRoute() } }.buttonStyle(GoldLink())
                        } else if let kind {
                            Text(Self.noneOfKind(kind))
                            Button(L("Mostra tutto", "Show all")) { self.kind = nil }.buttonStyle(GoldLink())
                        } else {
                            Text(L("Nessun nodo in questa zona per ora: raccogli con l'addon attivo e si segnano da soli.", "No nodes in this zone yet: gather with the addon on and they are noted by themselves."))
                        }
                    }
                        .font(.acCallout).foregroundStyle(Color.muted)
                        .padding(10)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .card()
        }
    }

    /// The zone may have nodes, none of the kind shown.
    private static func noneOfKind(_ kind: String) -> String {
        switch kind {
        case "herb": return L("Nessun'erba fra i nodi segnati in questa zona.", "No herbs among the nodes noted in this zone.")
        case "ore": return L("Nessun minerale fra i nodi segnati in questa zona.", "No ore among the nodes noted in this zone.")
        case "fish": return L("Nessun banco di pesca fra i nodi segnati in questa zona.", "No fishing pools among the nodes noted in this zone.")
        default: return L("Nessun punto segnato a mano in questa zona.", "No points marked by hand in this zone.")
        }
    }

    /// In place of the real map: how to see it, or why it is not there.
    @ViewBuilder
    private var mapBanner: some View {
        let place = zone ?? L("questa zona", "this zone")
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: loadingMap ? "hourglass" : (hasGameRoot ? "exclamationmark.triangle.fill" : "map.fill"))
                .font(.acSystem(size: 26))
                .foregroundStyle(hasGameRoot && !loadingMap ? Color.caution : Color.gold)
            VStack(alignment: .leading, spacing: 4) {
                if loadingMap {
                    Text(Lf("Disegno la mappa di {place}…", "Drawing the map of {place}…", ["place": "\(place)"])).font(.acHeadline)
                    Text(L("La prima volta ci vuole qualche secondo: poi resta pronta.", "The first time takes a few seconds: then it stays ready."))
                        .font(.acCallout).foregroundStyle(Color.muted)
                } else if !hasGameRoot {
                    Text(Lf("Vedi la mappa vera di {place}", "See the real map of {place}", ["place": "\(place)"])).font(.acHeadline)
                    Text(L("Scegli una volta la cartella World of Warcraft: l'app ne legge le mappe sul tuo Mac, senza cambiare nulla.",
                           "Choose the World of Warcraft folder once: the app reads its maps on your Mac and changes nothing."))
                        .font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(Lf("La mappa di {place} non si può disegnare", "The map of {place} cannot be drawn", ["place": "\(place)"])).font(.acHeadline)
                    Text(verbatim: mapNote ?? L("Sincronizza dopo essere entrato in gioco con l'addon aggiornato.", "Sync after logging in with the updated addon."))
                        .font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            // A plain button: the page's one primary is the route action.
            if !loadingMap {
                Button(hasGameRoot ? L("Scegli di nuovo…", "Choose again…") : L("Scegli la cartella…", "Choose the folder…")) { chooseGameRoot() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Color.gold.opacity(0.5), lineWidth: 1))
    }

    // MARK: - Side panel

    private var sidePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let r = route, !r.points.isEmpty {
                    Panel(title: L("Il tuo percorso di raccolta", "Your gathering loop"),
                          help: L("Il percorso collega i nodi nel modo più breve in linea d'aria: non sa di montagne, acqua o nemici.",
                                  "The loop joins the nodes by the shortest way as the crow flies: it knows nothing of mountains, water or enemies.")) {
                        Text(Lf("{n} nodi, in quest'ordine", "{n} nodes, in this order", ["n": "\(r.points.count)"]))
                            .font(.acTitle3.weight(.semibold))
                        Text(verbatim: summary(r.points)).font(.acCallout).foregroundStyle(Color.muted)
                        VStack(spacing: 2) {
                            ForEach(Array(r.points.enumerated()), id: \.offset) { i, p in
                                Button { selected = selected == i ? nil : i } label: {
                                    HStack(spacing: 10) {
                                        NodeBadge(kind: p.kind, number: i + 1, size: 22)
                                        Text(verbatim: p.name).foregroundStyle(.primary).lineLimit(1)
                                        // Where each node is: the names repeat, the places do not.
                                        Text(verbatim: String(format: "%.1f, %.1f", p.x, p.y))
                                            .font(.acCaption.monospacedDigit()).foregroundStyle(Color.muted)
                                        Spacer()
                                        if i == 0 {
                                            Text(L("partenza", "start")).font(.acCaption).foregroundStyle(Color.gold)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    .padding(.horizontal, 6)
                                    .background(selected == i ? Color.gold.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(String(format: "%.1f, %.1f", p.x, p.y))
                            }
                        }
                    }
                    Panel(title: L("Nel gioco", "In game")) {
                        Button {
                            Task { await model.exportAddonData() }
                        } label: {
                            Label(L("Manda il percorso all'addon", "Send the loop to the addon"), systemImage: "paperplane.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        // (The game's loop goes through every node of each
                        // zone.)
                        if kind != nil {
                            Text(L("In gioco arriva il percorso con tutti i nodi della zona, non solo quelli mostrati qui.", "The game gets the loop with every node of the zone, not only the ones shown here."))
                                .font(.acCallout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 4) {
                            Text(model.gameRestartNeeded
                                 ? L("Poi chiudi e riapri WoW, e in gioco scrivi /ac route.", "Then quit and restart WoW, and type /ac route in game.")
                                 : L("Poi in gioco: /reload e /ac route.", "Then in game: /reload and /ac route."))
                                .font(.acCallout).foregroundStyle(Color.muted)
                            HelpTip(L("Poi in gioco scrivi /reload e /ac route. Con TomTom vedi tutti i nodi e la freccia ti porta dal primo; senza TomTom compare il segnalino della mappa, e /ac route next passa al nodo dopo. Sulla mappa del mondo il percorso è già disegnato.",
                                      "Then in game type /reload and /ac route. With TomTom you see every node and the arrow takes you to the first; without TomTom the map's pin appears, and /ac route next moves to the next node. The loop is already drawn on the world map."))
                        }
                        Button(L("Copia i punti per TomTom (/way)", "Copy the points for TomTom (/way)")) { copy(r.wayCommands.joined(separator: "\n")) }
                            .buttonStyle(.link)
                    }
                } else if routeLoading || routeFailed {
                    // On its way, or it did not load (the map says so):
                    // never "no nodes".
                    EmptyView()
                } else if let kind, zone != nil {
                    EmptyState(icon: "leaf", art: .atlas, title: L("Nessun nodo di questo tipo", "No nodes of this kind"), message: Self.noneOfKind(kind))
                } else {
                    EmptyState(icon: "leaf", art: .atlas, title: L("Nessun nodo", "No nodes"),
                               message: L("Raccogli con l'addon attivo, poi /reload.", "Gather with the addon on, then /reload."),
                               help: L("Raccogli erbe, minerali o pesca con l'addon attivo: ogni nodo si segna da solo, con zona e posizione. Dopo /reload compare qui, con il percorso di raccolta più breve tra i nodi.",
                                       "Gather herbs, ore or fish with the addon on: every node is noted by itself, with zone and position. After /reload it shows here, with the shortest loop between the nodes."))
                }
            }
            .padding(Theme.page - 6)
        }
    }

    /// "5 Peacebloom · 5 Silverleaf": what the loop gathers.
    private func summary(_ points: [MapPointRecord]) -> String {
        var counts: [(String, Int)] = []
        for p in points {
            if let i = counts.firstIndex(where: { $0.0 == p.name }) { counts[i].1 += 1 } else { counts.append((p.name, 1)) }
        }
        return counts.sorted { $0.1 > $1.1 }.map { "\($0.1) \($0.0)" }.joined(separator: " · ")
    }

    // MARK: - Loading

    private func loadRoute() async {
        guard let zone else { route = nil; routeLoading = false; routeFailed = false; return }
        let k = kind
        routeLoading = true
        let answer = await model.call { try $0.route(zone: zone, kind: k) }
        // Another zone chosen while this one was read: its own is coming.
        guard self.zone == zone, kind == k else { return }
        routeLoading = false
        routeFailed = answer == nil
        route = answer
        await loadGameMap()
    }

    /// The zone's real map, from the game installed on this Mac.
    private func loadGameMap() async {
        gameMap = nil
        mapNote = nil
        loadingMap = false
        guard hasGameRoot, let id = route?.mapId else { return }
        loadingMap = true
        let found = await model.gameMap(mapId: id)
        // (A map drawn for the first time takes seconds.)
        guard route?.mapId == id else { return }
        loadingMap = false
        gameMap = found.image.flatMap { NSImage(contentsOf: $0) }
        mapNote = found.note
    }

    private func chooseGameRoot() {
        switch GameRoot.choose(near: model.wowFolder) {
        case .chosen:
            hasGameRoot = true
            Task { @MainActor in await loadGameMap() }
        case .cancelled:
            break
        case .wrong:
            model.errorMessage = L("Questa non sembra la cartella World of Warcraft: scegli quella che contiene _forever_ e Data.",
                                   "This does not look like the World of Warcraft folder: choose the one holding _forever_ and Data.")
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.status = L("Punti copiati: incollali nella chat di gioco, con TomTom.", "Points copied: paste them in the game chat, with TomTom.")
    }

    private func chooseBackground() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        if panel.runModal() == .OK, let url = panel.url { background = NSImage(contentsOf: url) }
    }

    private func importPoints() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url), data.count < 4_000_000,
              let json = String(data: data, encoding: .utf8) else { return }
        Task {
            if let n = await model.call({ try $0.importMapPointsJson(json: json) }) {
                model.status = Lf("Importati {n} punti.", "Imported {n} points.", ["n": "\(n)"])
                await model.reload()
            }
        }
    }
}

// MARK: - Nodes

/// What a node is, as a colour and a symbol.
enum NodeKind {
    static func colour(_ kind: String) -> Color {
        switch kind {
        case "herb": return Color(nsColor: NSColor(hex: 0x3FAE5A))
        case "ore": return Color(nsColor: NSColor(hex: 0xC98A3B))
        case "fish": return Color(nsColor: NSColor(hex: 0x3D8FD6))
        default: return Color.gold
        }
    }

    static func symbol(_ kind: String) -> String {
        switch kind {
        case "herb": return "leaf.fill"
        case "ore": return "mountain.2.fill"
        case "fish": return "fish.fill"
        default: return "mappin"
        }
    }
}

/// A numbered disc in the node's colour.
struct NodeBadge: View {
    let kind: String
    let number: Int
    var size: CGFloat = 24
    var highlighted = false

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.55)).frame(width: size + 4, height: size + 4)
            Circle().fill(NodeKind.colour(kind)).frame(width: size, height: size)
            if highlighted {
                Circle().strokeBorder(Color.white, lineWidth: 2).frame(width: size + 4, height: size + 4)
            }
            Text(verbatim: "\(number)")
                .font(.system(size: size * 0.48, weight: .bold).monospacedDigit())
                // (Dark digits: white on the green is 2.8:1. The gold is itself dark in light.)
                .foregroundStyle(["herb", "ore", "fish"].contains(kind) ? Color(nsColor: NSColor(hex: 0x1D1B17)) : Color.surface)
        }
    }
}

// MARK: - Canvas

/// The map, a window of it around the loop (or the whole zone), the loop's
/// way with arrows, and the nodes as numbered discs. Points are fractions
/// of the zone's map, as in the game.
struct MapCanvas: View {
    let route: Route?
    let background: NSImage?
    var wholeZone = false
    var selected: Int? = nil
    var pick: (Int?) -> Void = { _ in }

    /// A zone's map is about 3:2 (1002 × 668); without one, the same shape.
    private var ratio: CGFloat {
        guard let background, background.size.height > 0 else { return 1002.0 / 668.0 }
        return background.size.width / background.size.height
    }

    /// The part of the map shown, in fractions: the loop with a margin,
    /// shaped like the frame; the whole map when that is smaller.
    private func window(frame: CGSize) -> CGRect {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard !wholeZone, let points = route?.points, !points.isEmpty, frame.width > 0, frame.height > 0 else { return full }
        let xs = points.map { CGFloat($0.x) / 100 }, ys = points.map { CGFloat($0.y) / 100 }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return full }
        // A margin around the loop, and never closer than a quarter of the zone.
        var du: CGFloat = max((x1 - x0) * 1.35, 0.25)
        var dv: CGFloat = max((y1 - y0) * 1.35, 0.25)
        // The window's shape matches the frame's (in the map's own pixels).
        let frameRatio = frame.width / frame.height
        if ratio * du / dv > frameRatio { dv = ratio * du / frameRatio } else { du = frameRatio * dv / ratio }
        if du >= 1 || dv >= 1 { return full }
        let cx: CGFloat = (x0 + x1) / 2
        let cy: CGFloat = (y0 + y1) / 2
        let u: CGFloat = min(max(cx - du / 2, 0), 1 - du)
        let v: CGFloat = min(max(cy - dv / 2, 0), 1 - dv)
        return CGRect(x: u, y: v, width: du, height: dv)
    }

    var body: some View {
        GeometryReader { geo in
            // The frame: the map's shape when the whole map shows, else all
            // the room there is.
            let fitWidth: CGFloat = min(geo.size.width, geo.size.height * ratio)
            let fit = CGSize(width: fitWidth, height: fitWidth / ratio)
            let zoomed = !wholeZone && !(route?.points.isEmpty ?? true)
            let frame = zoomed ? geo.size : fit
            let w = window(frame: frame)
            let isFull = w.width >= 1 && w.height >= 1
            let size = isFull ? fit : frame
            let mapSize = CGSize(width: size.width / w.width, height: size.height / w.height)
            let at = { (p: MapPointRecord) -> CGPoint in
                let fx: CGFloat = (CGFloat(p.x) / 100 - w.minX) / w.width
                let fy: CGFloat = (CGFloat(p.y) / 100 - w.minY) / w.height
                return CGPoint(x: fx * size.width, y: fy * size.height)
            }
            ZStack(alignment: .topLeading) {
                if let background {
                    // The whole map at the zoom asked, moved so the window
                    // shows, inside a frame of the window's own size.
                    Image(nsImage: background).resizable().interpolation(.high)
                        .frame(width: mapSize.width, height: mapSize.height)
                        .offset(x: -w.minX * mapSize.width, y: -w.minY * mapSize.height)
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .clipped()
                } else {
                    // No map yet: a quiet parchment-dark field, no grid.
                    RoundedRectangle(cornerRadius: 8).fill(Color.well)
                        .frame(width: size.width, height: size.height)
                }
                if let points = route?.points, !points.isEmpty {
                    Canvas { ctx, _ in
                        // The way, node to node, with an arrow halfway along
                        // each leg; the leg back to the start is dashed.
                        for i in points.indices {
                            let a = at(points[i]), b = at(points[(i + 1) % points.count])
                            var leg = Path()
                            leg.move(to: a)
                            leg.addLine(to: b)
                            let back = i == points.count - 1
                            ctx.stroke(leg, with: .color(.black.opacity(0.45)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            ctx.stroke(leg, with: .color(Color.goldBright), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: back ? [6, 5] : []))
                            let dx = b.x - a.x, dy = b.y - a.y
                            let len = max(sqrt(dx * dx + dy * dy), 1)
                            if len > 40 && !back {
                                let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                                let ux = dx / len, uy = dy / len
                                var arrow = Path()
                                arrow.move(to: CGPoint(x: m.x + ux * 6, y: m.y + uy * 6))
                                arrow.addLine(to: CGPoint(x: m.x - ux * 5 - uy * 5, y: m.y - uy * 5 + ux * 5))
                                arrow.addLine(to: CGPoint(x: m.x - ux * 5 + uy * 5, y: m.y - uy * 5 - ux * 5))
                                arrow.closeSubpath()
                                ctx.fill(arrow, with: .color(Color.goldBright))
                            }
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                    ForEach(Array(points.enumerated()), id: \.offset) { i, p in
                        NodeBadge(kind: p.kind, number: i + 1, size: selected == i ? 30 : 22, highlighted: selected == i)
                            .overlay(alignment: .top) {
                                if i == 0 {
                                    Text(Lc("route", "Partenza", "Start"))
                                        .font(.acCaption2.weight(.bold))
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color.gold, in: Capsule())
                                        .foregroundStyle(.black)
                                        .offset(y: -18)
                                        .fixedSize()
                                }
                            }
                            .help(Text(verbatim: "\(i + 1). \(p.name)"))
                            .onTapGesture { pick(selected == i ? nil : i) }
                            .position(at(p))
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
