import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CapitalCore

/// Farming maps: points recorded in game (`/ac mark`) or imported, an
/// optimised loop per zone, and hand-off to the game (TomTom `/way`
/// commands or the addon's route display).
///
/// The zone's real map is drawn from the game installed on this Mac (the
/// World of Warcraft folder, chosen once): no Blizzard map art is shipped
/// with the app or downloaded. Without it, a neutral grid, or an image the
/// user provides.
struct MapsView: View {
    @EnvironmentObject var model: AppModel
    @State private var zones: [String] = []
    @State private var zone: String?
    @State private var kind: String?
    @State private var route: Route?
    @State private var background: NSImage?
    /// The zone's real map, and what is missing when there is none.
    @State private var gameMap: NSImage?
    @State private var mapNote: String?
    @State private var hasGameRoot = GameRoot.resolve() != nil

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Picker(L("Zona", "Zone"), selection: $zone) {
                        Text(L("Scegli", "Choose")).tag(String?.none)
                        ForEach(zones, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    .frame(width: 280)
                    Picker(L("Tipo", "Kind"), selection: $kind) {
                        Text(L("Tutti", "All")).tag(String?.none)
                        Text(L("Erbe", "Herbs")).tag(String?.some("herb"))
                        Text(L("Minerali", "Ore")).tag(String?.some("ore"))
                        Text(L("Manuali", "Manual")).tag(String?.some("manual"))
                    }
                    .frame(width: 180)
                    Spacer()
                    if !hasGameRoot {
                        Button(L("Mostra la mappa vera…", "Show the real map…")) { chooseGameRoot() }
                            .buttonStyle(.borderedProminent)
                            .help(L("Scegli la cartella World of Warcraft: l'app legge da lì le immagini delle mappe, senza modificare nulla.",
                                    "Choose the World of Warcraft folder: the app reads the map images from there and changes nothing."))
                    }
                    Button(L("Immagine di sfondo…", "Background image…")) { chooseBackground() }
                    Button(L("Importa punti…", "Import points…")) { importPoints() }
                }
                .padding(10)
                MapCanvas(route: route, background: gameMap ?? background)
                    .padding(10)
                if let mapNote {
                    Text(mapNote).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.bottom, 8)
                }
            }
            .frame(minWidth: 560)
            sidePanel.frame(minWidth: 300, idealWidth: 340)
        }
        .task(id: model.revision) {
            zones = await model.call { try $0.zones() } ?? []
            if zone == nil { zone = zones.first }
            await loadRoute()
        }
        .onChange(of: zone) { _ in Task { await loadRoute() } }
        .onChange(of: kind) { _ in Task { await loadRoute() } }
    }

    private var sidePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let r = route, !r.points.isEmpty {
                    Panel(title: L("Percorso", "Route")) {
                        Text(L("\(r.points.count) punti · giro di \(Int(r.length)) unità mappa", "\(r.points.count) points · loop of \(Int(r.length)) map units"))
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(Array(r.points.enumerated()), id: \.offset) { i, p in
                            HStack {
                                Text("\(i + 1).").monospacedDigit().frame(width: 28, alignment: .trailing)
                                Text(p.name)
                                Spacer()
                                Text(String(format: "%.1f, %.1f", p.x, p.y)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .font(.callout)
                        }
                    }
                    Panel(title: L("Nel gioco", "In game")) {
                        Button(L("Copia comandi /way (TomTom)", "Copy /way commands (TomTom)")) { copy(r.wayCommands.joined(separator: "\n")) }
                        Button(L("Esporta percorsi all'addon", "Export routes to the addon")) { Task { await model.exportAddonData() } }
                        Text(L("Dopo l'esportazione fai /reload e usa /ac route: con TomTom compaiono tutti i punti, altrimenti il pin della mappa con /ac route next.",
                               "After exporting, /reload and use /ac route: with TomTom all points appear, otherwise the map pin with /ac route next."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    EmptyState(icon: "mappin.and.ellipse", title: L("Nessun punto", "No points"),
                               message: L("Raccogli erbe, minerali o pesca con l'addon attivo: ogni nodo viene registrato da solo, con zona e posizione. Dopo /reload compare qui, e l'app traccia il percorso più breve tra i nodi.",
                                          "Gather herbs, ores or fish with the addon enabled: every node is recorded by itself, with zone and position. After /reload it shows here, and the app draws the shortest route between nodes."))
                }
                Text(L("Il percorso è geometrico: ignora terreno, acqua e nemici.", "The route is geometric: it ignores terrain, water and enemies."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(12)
        }
    }

    private func loadRoute() async {
        guard let zone else { route = nil; return }
        let k = kind
        route = await model.call { try $0.route(zone: zone, kind: k) }
        await loadGameMap()
    }

    /// The zone's real map, from the game installed on this Mac.
    private func loadGameMap() async {
        gameMap = nil
        mapNote = nil
        guard hasGameRoot, let id = route?.mapId else { return }
        let found = await model.gameMap(mapId: id)
        gameMap = found.image.flatMap { NSImage(contentsOf: $0) }
        mapNote = found.note
    }

    private func chooseGameRoot() {
        if GameRoot.choose() != nil {
            hasGameRoot = true
            Task { await loadGameMap() }
        } else {
            model.errorMessage = L("Questa non sembra la cartella World of Warcraft: scegli quella che contiene _forever_ e Data.",
                                   "This does not look like the World of Warcraft folder: choose the one holding _forever_ and Data.")
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.status = L("Comandi copiati: incollali nella chat di gioco con TomTom.", "Commands copied: paste them in the game chat with TomTom.")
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
                model.status = L("Importati \(n) punti.", "Imported \(n) points.")
                await model.reload()
            }
        }
    }
}

struct MapCanvas: View {
    let route: Route?
    let background: NSImage?

    var body: some View {
        GeometryReader { geo in
            // The map's own proportions (a zone's map is wider than tall);
            // points are fractions of it, as in the game.
            let ratio: CGFloat = {
                guard let background, background.size.height > 0 else { return 1 }
                return background.size.width / background.size.height
            }()
            let width = min(geo.size.width, geo.size.height * ratio)
            let height = width / ratio
            ZStack {
                if let background {
                    Image(nsImage: background).resizable().interpolation(.high).frame(width: width, height: height)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.4))
                }
                Canvas { ctx, size in
                    if background == nil {
                        var grid = Path()
                        for i in 0...10 {
                            let t = CGFloat(i) / 10
                            grid.move(to: CGPoint(x: t * size.width, y: 0)); grid.addLine(to: CGPoint(x: t * size.width, y: size.height))
                            grid.move(to: CGPoint(x: 0, y: t * size.height)); grid.addLine(to: CGPoint(x: size.width, y: t * size.height))
                        }
                        ctx.stroke(grid, with: .color(.secondary.opacity(0.18)), lineWidth: 0.5)
                    }
                    guard let points = route?.points, !points.isEmpty else { return }
                    let pt = { (p: MapPointRecord) in CGPoint(x: p.x / 100 * size.width, y: p.y / 100 * size.height) }
                    var loop = Path()
                    loop.move(to: pt(points[0]))
                    for p in points.dropFirst() { loop.addLine(to: pt(p)) }
                    loop.closeSubpath()
                    ctx.stroke(loop, with: .color(Color.gold), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    for (i, p) in points.enumerated() {
                        let c = pt(p)
                        // A dark ring keeps the dot readable on any map.
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(.black.opacity(0.6)))
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(i == 0 ? .orange : .green))
                        ctx.draw(Text("\(i + 1)").font(.caption2.bold()).foregroundColor(.white), at: CGPoint(x: c.x + 10, y: c.y - 8))
                    }
                }
                .frame(width: width, height: height)
            }
            .frame(width: width, height: height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
