import AppKit
import SwiftUI
import CapitalCore

@main
struct AzerothCapitalApp: App {
    @StateObject private var model = AppModel()
    @AppStorage("appearance") private var appearance = "system"
    /// The text's size (Settings › General): the window is rebuilt with
    /// every text style scaled (Theme.swift's TextScale).
    @AppStorage(TextScale.key) private var textSize = "normal"

    init() {
        // Item icons are fetched once and kept: room for a few thousand.
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup("Azeroth Capital", id: "main") {
            RootView()
                .font(.acBody)
                .id(textSize)
                .environmentObject(model)
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(appearance == "dark" ? .dark : (appearance == "light" ? .light : nil))
                .tint(Color.gold)
                .task { model.start() }
        }
        .defaultSize(width: 1400, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {}
            // The search, from anywhere.
            CommandGroup(after: .textEditing) {
                Button(L("Cerca…", "Search…")) { model.showSearch = true }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(model.showOnboarding)
            }
            CommandMenu(L("Mercato", "Market")) {
                Button(L("Aggiorna", "Refresh")) { Task { await model.refresh(force: true) } }
                    .keyboardShortcut("r", modifiers: .command)
                Button(L("Importa dal gioco", "Import from the game")) { Task { await model.importFromGame() } }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button(L("Esporta all'addon", "Export to the addon")) { Task { await model.exportAddonData() } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }
            // Help: where to report a problem or an idea, opened in the
            // browser (the player sends it, not the app).
            CommandGroup(replacing: .help) {
                Button(L("Invia feedback…", "Send feedback…")) { NSWorkspace.shared.open(AppInfo.feedbackURL) }
                Button(L("Discord di Azeroth Capital", "Azeroth Capital Discord")) { NSWorkspace.shared.open(AppInfo.discordURL) }
                Divider()
                Button(L("Sito e guide", "Website and guides")) {
                    if let site = URL(string: L("https://azerothcapital.com/it/", "https://azerothcapital.com/")) { NSWorkspace.shared.open(site) }
                }
            }
        }

        MenuBarExtra {
            MenuBarView().environmentObject(model)
        } label: {
            Image(systemName: "diamond.circle")
        }
        .menuBarExtraStyle(.window)
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            // Six sections, each on the tab used last; Settings apart.
            List(selection: Binding(get: { model.page?.section }, set: { if let s = $0 { model.openSection(s) } })) {
                Section {
                    ForEach(AppSection.main) { row($0) }
                }
                Section {
                    row(.settings)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top) {
                VStack(alignment: .leading, spacing: 10) {
                    BrandLockup(markSize: 30)
                    SidebarSearchField()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 10)
            }
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
            .navigationSplitViewColumnWidth(min: 200, ideal: 224)
        } detail: {
            VStack(spacing: 0) {
                SectionTabs()
                UpdateBanner()
                DemoBanner()
                EconomyBanner()
                RestartBanner()
                Group {
                    switch model.page ?? .today {
                    case .today: TodayView()
                    case .dashboard: DashboardView()
                    case .market: MarketView()
                    case .markets: MarketsView()
                    case .demand: DemandView()
                    case .crafting: CraftingView()
                    case .trading: TradingView()
                    case .vendor: VendorFlipView()
                    case .character: CharacterView()
                    case .portfolio: PortfolioView()
                    case .accounting: AccountingView()
                    case .maps: MapsView()
                    case .atlas: AtlasView()
                    case .services: ServicesView()
                    case .settings: SettingsView()
                    }
                }
                // Another market is another page: nothing drawn for the old
                // one stays under the new one's name. (Settings is where a
                // market is chosen: it stays as it is.)
                .id("\(model.visit)|\(model.page == .settings ? "" : model.marketKey)")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                StatusBar()
            }
            .background(Color.canvas)
            .navigationTitle((model.page ?? .today).section.title)
            .navigationSubtitle(Fmt.market(model.market))
            .toolbar { toolbarContent }
            .sheet(isPresented: $model.showSearch) { SearchPalette().environmentObject(model) }
        }
        .sheet(isPresented: $model.showOnboarding) { OnboardingView().environmentObject(model) }
        // A failure of the player's own action, in plain words.
        .sheet(item: $model.shownError) { failure in ErrorSheet(failure: failure).environmentObject(model) }
        // Two launches in a row of this version did not finish starting:
        // before anything opens, going back to the version before is
        // offered.
        .alert(L("Azeroth Capital non si è avviato", "Azeroth Capital did not start"),
               isPresented: Binding(get: { model.launchOffer != nil }, set: { if !$0 { model.launchOffer = nil } }),
               presenting: model.launchOffer) { offer in
            Button(Lf("Torna alla {previous}", "Go back to {previous}", ["previous": offer.previous ?? ""])) { Task { await model.goBackAtLaunch() } }
            Button(L("Avvia comunque", "Start anyway"), role: .cancel) { model.startAnyway() }
        } message: { offer in
            Text(Lf("La versione {current} non ha finito di avviarsi le ultime due volte. Puoi tornare alla {previous}, quella di prima dell'aggiornamento: i tuoi dati restano (se la {current} li ha aggiornati, tornano alla copia presa prima dell'aggiornamento e quelli di adesso restano in una copia a parte).",
                    "Version {current} did not finish starting the last two times. You can go back to {previous}, the one before the update: your data stays (if {current} updated it, it goes back to the copy taken before the update and the data now stays in a copy of its own).",
                    ["current": AppInfo.version, "previous": offer.previous ?? ""]))
        }
        // A newer version left the data (the way back did not set it back):
        // the newest copy this version reads is offered before it opens.
        .alert(L("I tuoi dati sono di una versione più recente", "Your data is from a newer version"),
               isPresented: Binding(get: { model.newerData != nil }, set: { if !$0 { model.newerData = nil } }),
               presenting: model.newerData) { newer in
            if newer.copy != nil {
                Button(L("Rimetti la copia", "Put back the copy")) { model.putBackReadableCopy() }
            }
            Button(L("Esci", "Quit"), role: .cancel) { NSApp.terminate(nil) }
        } message: { newer in
            if let copy = newer.copy {
                Text(Lf("La versione {version} non sa leggere i tuoi dati come li ha lasciati una versione più recente di Azeroth Capital. Rimettere la copia del {date}, che questa versione sa leggere? I dati di adesso restano in una copia a parte, che la versione più recente può ripristinare.",
                        "Version {version} cannot read your data as a newer version of Azeroth Capital left it. Put back the copy of {date}, which this version reads? Your data as it is now stays in a copy of its own, which the newer version can restore.",
                        ["version": AppInfo.version, "date": Fmt.date(copy.at)]))
            } else {
                Text(Lf("La versione {version} non sa leggere i tuoi dati come li ha lasciati una versione più recente di Azeroth Capital, e non resta una copia che sappia leggere. Installa di nuovo la versione più recente: azerothcapital.com/download",
                        "Version {version} cannot read your data as a newer version of Azeroth Capital left it, and no copy it can read is left. Install the newer version again: azerothcapital.com/download",
                        ["version": AppInfo.version]))
            }
        }
        .modifier(DamagedDataAlert())
        .onAppear(perform: applyWindowFrameArgument)
    }

    /// Toolbar of the main window: house, data freshness, refresh.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if let previous = model.backStack.last {
                Button { model.goBack() } label: {
                    Label(Lf("Torna a {place_title}", "Back to {place_title}", ["place_title": "\(previous.placeTitle)"]), systemImage: "chevron.left")
                        .labelStyle(.titleAndIcon)
                }
                .keyboardShortcut("[", modifiers: .command)
                .help(L("Torna alla pagina di prima (⌘[)", "Back to the previous page (⌘[)"))
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if model.demoMode {
                Text("DEMO")
                    .font(.acCaption2.weight(.bold)).tracking(1)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.caution.opacity(0.18), in: Capsule())
                    .foregroundStyle(Color.caution)
                    .help(L("Mercato fittizio: nessun dato reale.", "Fictional market: no real data."))
            }
            MarketPicker()
            // In the demo the chip above and the status bar already say where
            // prices come from.
            if !model.demoMode, let d = model.dashboard, let at = d.snapshotAt {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Fmt.source(d.source)).font(.acCaption2.weight(.medium))
                    Text(Fmt.age(at)).font(.acCaption2).foregroundStyle(Color.muted)
                }
                .accessibilityElement(children: .combine)
            }
            Button {
                Task { await model.refresh(force: true) }
            } label: {
                if model.busy { ProgressView().controlSize(.small) } else { Label(L("Aggiorna", "Refresh"), systemImage: "arrow.clockwise") }
            }
            .disabled(model.busy)
            .help(L("Scarica i prezzi più recenti (⌘R)", "Download the latest prices (⌘R)"))
        }
    }

    private func row(_ section: AppSection) -> some View {
        Label(section.title, systemImage: section.icon).tag(section)
    }

    /// `-AzerothCapitalWindow 1024x740` sizes the window (screenshots).
    private func applyWindowFrameArgument() {
        guard let arg = UserDefaults.standard.string(forKey: "AzerothCapitalWindow") else { return }
        let parts = arg.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts.allSatisfy({ $0.isFinite && $0 >= 200 && $0 <= 20_000 }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let screen = window.screen else { return }
            let frame = screen.visibleFrame
            window.setFrame(NSRect(x: frame.minX, y: frame.maxY - parts[1], width: min(parts[0], frame.width), height: min(parts[1], frame.height)), display: true)
        }
    }
}

/// The data's file is damaged: a copy is offered here, because Settings,
/// where copies are put back, cannot open without it.
private struct DamagedDataAlert: ViewModifier {
    @EnvironmentObject var model: AppModel

    func body(content: Content) -> some View {
        content.alert(L("Impossibile leggere i tuoi dati", "Couldn't read your data"),
                      isPresented: Binding(get: { model.damagedData != nil }, set: { if !$0 { model.damagedData = nil } }),
                      presenting: model.damagedData) { damaged in
            Button(damaged.copy != nil ? L("Rimetti la copia", "Put back the copy") : L("Riparti da zero", "Start afresh")) {
                // Once this alert is closed: if the copy is damaged too, the
                // one before is offered in an alert of its own.
                Task { model.replaceDamagedData(damaged) }
            }
            Button(L("Esci", "Quit"), role: .cancel) { NSApp.terminate(nil) }
        } message: { damaged in
            Text(Self.words(damaged))
        }
    }

    private static func words(_ damaged: AppModel.DamagedData) -> String {
        guard let copy = damaged.copy else {
            return L("Il file dei dati è rovinato e non c'è una copia da rimettere. Puoi ripartire da zero: prezzi e personaggi tornano con il prossimo download e la prossima volta che giochi. Il file rovinato resta accanto, nella cartella dell'app.",
                     "The data file is damaged and there is no copy to put back. You can start afresh: prices and characters come back with the next download and the next time you play. The damaged file stays beside it, in the app's folder.")
        }
        return Lf("Il file dei dati è rovinato. Rimettere la copia del {date}? Il file rovinato resta accanto, nella cartella dell'app.",
                  "The data file is damaged. Put back the copy of {date}? The damaged file stays beside it, in the app's folder.",
                  ["date": Fmt.date(Int64(copy.at.timeIntervalSince1970))])
    }
}

struct MarketPicker: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Picker("", selection: Binding(get: { model.market.house }, set: { h in switchHouse(h) })) {
                Text(L("Alleanza", "Alliance")).tag("alliance")
                Text(L("Orda", "Horde")).tag("horde")
                Text("Blackwater").tag("neutral")
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .help(L("Casa d'aste", "Auction house"))
        }
    }

    private func switchHouse(_ house: String) {
        model.updateSettings(refresh: true) { $0.house = house }
    }
}

/// Shown when the character played last is on another region or ruleset
/// than the market on screen: the lists sent to the game would be another
/// economy's, and the stock and planner would leave it out.
struct EconomyBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let played = model.playedMarket, !model.demoMode,
           played.region != model.market.region || played.ruleset != model.market.ruleset {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.caution)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Lf("Il personaggio che giochi è su {market}, ma stai guardando {viewed}.", "The character you play is on {market}, but you are viewing {viewed}.", ["market": "\(Fmt.market(played))", "viewed": "\(Fmt.market(model.market))"]))
                        .font(.acCallout.weight(.medium))
                    Text(L("Prezzi, scorte e liste per il gioco vanno presi dalla sua economia.", "Prices, stock and in-game lists must come from its economy."))
                        .font(.acCaption).foregroundStyle(Color.muted)
                }
                Spacer()
                Button(Lf("Passa a {market}", "Switch to {market}", ["market": "\(Fmt.market(played))"])) { Task { await model.switchMarket(to: played) } }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.caution.opacity(0.12))
            Divider()
        }
    }
}

/// In the demo, always in sight and quiet (a trial, not a warning): what
/// it is in one badge, and the way out to the player's own data (the real
/// database, fresh prices).
struct DemoBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.demoMode {
            HStack(spacing: 12) {
                Text(L("Mercato demo: oggetti e prezzi inventati", "Demo market: made-up items and prices"))
                    .font(.acCaption.weight(.medium))
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 2)
                    .overlay(Capsule().strokeBorder(Color.gold.opacity(0.45)))
                    .help(L("Quando vuoi, passa ai prezzi veri e ai tuoi personaggi.", "Whenever you like, move to the real prices and your own characters."))
                Spacer()
                Button(L("Usa i miei dati", "Use my data")) {
                    Task {
                        await model.setDemo(false)
                        model.page = .today
                        // The demo was opened from the first window: region
                        // and faction first.
                        guard !model.showOnboarding else { return }
                        await model.refresh(force: true)
                    }
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .background(Color.well)
            Divider()
        }
    }
}

/// A newer version of the app is out: one click downloads and opens it.
struct UpdateBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let u = model.update {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.gold)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Lf("Disponibile Azeroth Capital {latest} (hai la {current}).", "Azeroth Capital {latest} is available (you have {current}).", ["latest": "\(u.latest)", "current": "\(u.current)"])).font(.acCallout.weight(.medium))
                    // Signed and notarized, the disk image opens without a
                    // warning; otherwise the Terminal command is the way.
                    Text(AppInfo.developerSigned
                         ? L("L'app la scarica, la controlla e apre l'immagine disco: trascina l'app su Applicazioni per sostituire questa. I tuoi dati restano.", "The app downloads it, checks it and opens the disk image: drag the app onto Applications to replace this one. Your data stays.")
                         : L("Copia il comando e incollalo nel Terminale: scarica la nuova versione, la controlla, sostituisce l'app e la riapre. I tuoi dati restano.", "Copy the command and paste it into Terminal: it downloads the new version, checks it, replaces the app and opens it again. Your data stays."))
                        .font(.acCaption).foregroundStyle(Color.muted)
                }
                Spacer()
                if let page = URL(string: u.page) { Link(L("Novità", "What's new"), destination: page).font(.acCallout) }
                if AppInfo.developerSigned {
                    if model.updating { ProgressView().controlSize(.small) }
                    Button(L("Scarica e apri", "Download and open")) { Task { await model.installUpdate() } }
                        .disabled(model.updating)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(L("Copia il comando", "Copy the command")) {
                        AppInfo.copyUpdateCommand()
                        model.status = L("Comando copiato: incollalo nel Terminale.", "Command copied: paste it into Terminal.")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.gold.opacity(0.10))
            Divider()
        }
    }
}

/// After an addon update that added files: the game must be restarted.
struct RestartBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        // Before the first character "Connect the game" says it with the
        // rest.
        if model.gameRestartNeeded, !model.demoMode, Start.hasCharacter(model.dashboard) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(Color.caution)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Addon aggiornato con file nuovi: chiudi e riapri WoW.", "Addon updated with new files: quit and restart WoW."))
                        .font(.acCallout.weight(.medium))
                    Text(L("Il gioco legge l'elenco dei file solo all'avvio, /reload non basta. L'avviso sparisce al primo salvataggio dopo il riavvio.",
                           "The game reads its file list only when it starts, /reload is not enough. This goes away at the first save after the restart."))
                        .font(.acCaption).foregroundStyle(Color.muted)
                }
                Spacer()
                Button(L("Fatto", "Done")) { model.gameRestartNeeded = false }.buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.caution.opacity(0.12))
            Divider()
        }
    }
}

/// A failure of the player's own action, in plain words: what happened and
/// what to do; the technical text behind Details, with Copy for a bug
/// report. The app's own work never opens it: it says its failures in the
/// status line (`AppModel.report`). The Windows app's ErrorDialog.
struct ErrorSheet: View {
    @EnvironmentObject var model: AppModel
    let failure: PlainErrorInfo
    @State private var detailsOpen = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Qualcosa non ha funzionato", "Something went wrong"))
                .font(.acTitle3.weight(.semibold))
            Text(failure.message)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let detail = failure.detail {
                DisclosureGroup(L("Dettagli", "Details"), isExpanded: $detailsOpen) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(detail)
                            .font(.acCaption.monospaced())
                            .foregroundStyle(Color.muted)
                            .lineLimit(12)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Color.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(detail, forType: .string)
                            copied = true
                        } label: {
                            Label(copied ? L("Copiato.", "Copied.") : L("Copia", "Copy"), systemImage: "doc.on.doc")
                        }
                        .controlSize(.small)
                    }
                    .padding(.top, 6)
                }
            }
            HStack {
                Spacer()
                Button("OK") { model.shownError = nil }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

/// The sheet shows one failure at a time; a new one takes its place.
extension PlainErrorInfo: Identifiable { public var id: String { message + "|" + (detail ?? "") } }

struct StatusBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            if model.busy { ProgressView().controlSize(.mini) }
            Text(model.status.isEmpty ? L("Pronto.", "Ready.") : model.status)
                .font(.acCaption)
                .foregroundStyle(Color.muted)
                .lineLimit(1)
                // A long line (a failure of the app's own work says itself
                // here) is whole on hover.
                .help(model.status)
            Spacer()
            AttributionLink(source: model.dashboard?.source)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// Visible attribution required by the data providers' terms.
struct AttributionLink: View {
    let source: String?

    var body: some View {
        switch source {
        case "umbral":
            HStack(spacing: 6) {
                Link("Data by Umbral Market", destination: URL(string: "https://umbralmarket.com/forever")!)
                Text("· " + L("volumi: TradeSkillMaster", "volumes: TradeSkillMaster")).foregroundStyle(Color.muted)
            }
            .font(.acCaption)
        case "blizzard":
            Text(L("Dati: Blizzard Entertainment (API). Non affiliato né approvato da Blizzard.", "Data: Blizzard Entertainment (API). Not affiliated with or endorsed by Blizzard."))
                .font(.acCaption).foregroundStyle(Color.muted)
        case "demo":
            Text(L("DEMO — dati sintetici", "DEMO — synthetic data")).font(.acCaption).foregroundStyle(.orange)
        default:
            EmptyView()
        }
    }
}

struct SidebarFooter: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Without a character there is no net worth to show, not one of
            // zero.
            if let d = model.dashboard, Start.hasCharacter(d) {
                Text(L("Patrimonio", "Net worth")).font(.acSystem(size: 10, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(Color.muted)
                Text(coins: d.gold + d.goodsMarketValue).font(.acTitle3.weight(.semibold).monospacedDigit()).foregroundStyle(Color.gold)
                // Net worth counts goods at market value: the gold beside it is what the characters carry.
                Text(L("oro in tasca ", "gold on hand ") + Fmt.coins(d.gold)).font(.acCaption).foregroundStyle(Color.muted)
                    .help(L("L'oro dei tuoi personaggi, senza le merci.", "Your characters' gold, without the goods."))
            }
            Text("v\(engineVersion())").font(.acCaption2).foregroundStyle(Color.faint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(alignment: .top) { Divider() }
    }
}
