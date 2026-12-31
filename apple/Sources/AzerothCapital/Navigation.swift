import AppKit
import SwiftUI

/// Where things are: six sections in the sidebar, each holding its pages as
/// tabs, and Settings apart. A page keeps the id links have always used
/// (`trading`, `markets`, `dashboard`…): `section` says which section holds
/// it, and the page is the tab opened there. Every link, the search, the
/// launch argument and Back go through it, so no id leads to a page that is
/// gone. As the Windows app's nav.ts.
enum Page: String, CaseIterable, Identifiable, Hashable {
    // In the order of the tabs.
    case today
    case market, markets, demand
    case crafting
    case trading, vendor, services
    case atlas, maps
    case dashboard, portfolio, accounting, character
    case settings

    /// The page itself, so list rows are tagged with the same type as the
    /// selection.
    var id: Page { self }

    /// The section that holds the page: the one table every way of moving
    /// reads.
    var section: AppSection {
        switch self {
        case .today: return .today
        case .market, .markets, .demand: return .market
        case .crafting: return .professions
        case .trading, .vendor, .services: return .trade
        case .atlas, .maps: return .explore
        case .dashboard, .portfolio, .accounting, .character: return .wealth
        case .settings: return .settings
        }
    }

    /// The page's name as its tab says it.
    var title: String {
        switch self {
        case .today: return L("Oggi", "Today")
        case .market: return L("Prezzi", "Prices")
        case .markets: return L("Tra mercati", "Cross-market")
        case .demand: return L("Domanda", "Demand")
        case .crafting: return L("Produzione", "Production")
        case .trading: return L("Occasioni", "Bargains")
        case .vendor: return L("Sotto il prezzo del mercante", "Under merchant price")
        case .services: return L("Servizi", "Services")
        case .atlas: return L("Atlante", "Atlas")
        case .maps: return L("Mappe", "Maps")
        case .dashboard: return L("Panoramica", "Overview")
        case .portfolio: return L("Portafoglio", "Portfolio")
        case .accounting: return L("Contabilità", "Accounting")
        case .character: return L("Personaggio", "Character")
        case .settings: return L("Impostazioni", "Settings")
        }
    }

    /// What the window calls the place (Back, the search): its tab where
    /// the section has tabs, else the section.
    var placeTitle: String {
        section.tabs.count > 1 ? title : section.title
    }

    /// The place a name gives (`-AzerothCapitalPage`): a page's id, or a
    /// section's id for its first tab.
    static func named(_ name: String) -> Page? {
        if let page = Page(rawValue: name) { return page }
        return AppSection(rawValue: name)?.tabs.first
    }
}

/// The sidebar: six sections, then Settings.
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case today, market, professions, trade, explore, wealth, settings

    var id: AppSection { self }

    /// The six, top to bottom (Settings below them, apart).
    static let main: [AppSection] = [.today, .market, .professions, .trade, .explore, .wealth]

    var title: String {
        switch self {
        case .today: return L("Oggi", "Today")
        case .market: return L("Mercato", "Market")
        case .professions: return L("Professioni", "Professions")
        case .trade: return L("Commercio", "Trade")
        case .explore: return L("Esplorazione", "Explore")
        case .wealth: return L("Patrimonio", "Wealth")
        case .settings: return L("Impostazioni", "Settings")
        }
    }

    var icon: String {
        switch self {
        case .today: return "checklist"
        case .market: return "chart.line.uptrend.xyaxis"
        case .professions: return "flask"
        case .trade: return "arrow.left.arrow.right"
        case .explore: return "safari"
        case .wealth: return "building.columns"
        case .settings: return "gearshape"
        }
    }

    /// Its pages, as tabs in this order; the first is shown the first time.
    var tabs: [Page] { Page.allCases.filter { $0.section == self } }
}

/// The pages of the section shown, as tabs under the toolbar (none for a
/// section with one page). A page's own tabs sit lower, on the canvas.
struct SectionTabs: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let page = model.page ?? .today
        let tabs = page.section.tabs
        if tabs.count > 1 {
            VStack(spacing: 0) {
                HStack {
                    TabBar(tabs: tabs.map { PageTab(id: $0.rawValue, title: $0.title) },
                           selection: Binding(get: { page.rawValue }, set: { id in
                               if let chosen = Page(rawValue: id) { model.showTab(chosen) }
                           }))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.top, 2)
                Divider()
            }
            .background(.bar)
        }
    }
}

/// The search's field in the sidebar: a button that looks like a field and
/// opens the search (⌘K).
struct SidebarSearchField: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button { model.showSearch = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.acSystem(size: 12))
                Text(L("Cerca…", "Search…"))
                Spacer(minLength: 4)
                Text("⌘K")
                    .font(.acSystem(size: 10.5))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.hairline))
            }
            .foregroundStyle(Color.muted)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("Cerca oggetti, ricette, pagine e impostazioni (⌘K)", "Search items, recipes, pages and settings (⌘K)"))
        .disabled(model.showOnboarding)
    }
}

/// How far down each list of the window is, noted when a link is followed
/// and put back by Back. (SwiftUI's pages and tables scroll in an
/// NSScrollView; its own way to a place needs an id on every row.)
@MainActor
enum PageScroll {
    private static var going: Task<Void, Never>?

    private static func lists() -> [NSScrollView] {
        guard let root = NSApp.mainWindow?.contentView else { return [] }
        var found: [NSScrollView] = []
        var next: [NSView] = [root]
        while let view = next.popLast() {
            if let list = view as? NSScrollView { found.append(list) }
            next.append(contentsOf: view.subviews.reversed())
        }
        return found
    }

    static func now() -> [CGFloat] {
        lists().map { $0.contentView.bounds.origin.y }
    }

    /// Goes back down as the page's rows arrive, five seconds at most; a
    /// list the player has moved already stays where it is.
    static func putBack(_ offsets: [CGFloat]) {
        stop()
        guard offsets.contains(where: { $0 > 0 }) else { return }
        going = Task { @MainActor in
            for _ in 0..<50 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
                let found = lists()
                guard found.count == offsets.count else { continue }
                var waiting = false
                for (list, down) in zip(found, offsets) where down > 0 && list.contentView.bounds.origin.y <= 0 {
                    let clip = list.contentView
                    let height = list.documentView?.frame.height ?? 0
                    if height - clip.bounds.height >= down {
                        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: down))
                        list.reflectScrolledClipView(clip)
                    } else {
                        waiting = true
                    }
                }
                if !waiting { return }
            }
        }
    }

    static func stop() {
        going?.cancel()
        going = nil
    }
}
