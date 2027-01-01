import AppKit
import SwiftUI
import CapitalCore

/// The Settings tabs, by the keys other pages open them with
/// (`model.openSettings(SettingsTab.game)`).
enum SettingsTab {
    static let general = "generale"
    static let game = "gioco"
    static let strategy = "strategia"
    static let data = "dati"
    static let battleNet = "battlenet"
    static let notifications = "notifiche"
    static let about = "info"

    static var all: [PageTab] {
        [
            PageTab(id: general, title: L("Generale", "General")),
            PageTab(id: game, title: L("Gioco e addon", "Game & addon")),
            PageTab(id: strategy, title: L("Strategia", "Strategy")),
            PageTab(id: data, title: L("Dati", "Data")),
            PageTab(id: battleNet, title: "Battle.net"),
            PageTab(id: notifications, title: L("Notifiche", "Notifications")),
            PageTab(id: about, title: L("Info", "About")),
        ]
    }
}

/// Settings in seven tabs, with the state of prices, game, addon and
/// Battle.net always in view above them. Every choice takes effect when it
/// is made (no Apply button): each one goes through
/// `model.updateSettings`, which changes the settings the app holds now,
/// never a copy taken when this page opened, so a change made elsewhere
/// (the house in the toolbar) is never written back with an old value.
/// Only secrets, the Battle.net keys and the channel addresses, have a
/// button that saves them to the Keychain.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("settingsTab") private var tab = SettingsTab.general
    @AppStorage("settingsAdvanced") private var advancedOpen = false
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(TextScale.key) private var textSize = "normal"
    @State private var clientId = ""
    @State private var clientSecret = ""
    @State private var stats: [TableCount] = []
    @State private var discordURL = ""
    @State private var ntfyURL = ""
    @State private var channelsLoaded = false
    @State private var savedChannels = 0
    @State private var diagnostics: AddonDiagnosticsInfo?
    /// The copies of the data kept beside the database (Data).
    @State private var backups: [BackupEntryInfo] = []
    /// When the account's profiles were last synced (nil: never linked).
    @State private var profilesSyncedAt: Int64?
    @State private var checkingUpdate = false
    @State private var latestChecked = false
    @State private var showReport = false
    @State private var showTables = false
    @State private var showTestBuilds = false
    @State private var confirming: Confirmation?
    /// Today's plan, for the minutes the time choice gives (Strategy).
    @State private var todayPlan: TodayPlanInfo?
    @State private var todayPlanLoaded = false
    /// The hours the player lists at, measured (Strategy).
    @State private var listHours: ListHoursInfo?
    /// Moves on twice a minute, so the next download is counted down.
    @State private var clock = Date()

    /// What a destructive action asks before it runs (UX rule R11).
    private enum Confirmation {
        case removeKeys, removeChannels
        case restore(BackupEntryInfo)
        case goBack(RollbackInfo)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsStatus(items: [pricesStatus, gameStatus, addonStatus, battleNetStatus]) { tab = $0 }
                VStack(spacing: 0) {
                    HStack {
                        SettingsTabBar(tabs: SettingsTab.all, selection: $tab)
                        Spacer(minLength: 0)
                    }
                    Divider()
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, Theme.page)
            .padding(.top, Theme.page)
            Form {
                tabContent
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 800, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                clock = Date()
            }
        }
        .task(id: model.revision) { await load() }
        .task(id: "\(model.revision)|\(tab)|\(model.market.region)/\(model.market.ruleset)/\(model.market.house)") { await loadTab() }
        .alert(confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { c in
            Button(L("Annulla", "Cancel"), role: .cancel) {}
            if case .restore = c {
                Button(L("Ripristina", "Restore"), role: .destructive) { perform(c) }
            } else if case .goBack(let r) = c {
                Button(Lf("Torna alla {previous}", "Go back to {previous}", ["previous": r.previous]), role: .destructive) { perform(c) }
            } else {
                Button(L("Rimuovi", "Remove"), role: .destructive) { perform(c) }
            }
        } message: { c in
            Text(confirmMessage(c))
        }
    }

    private func load() async {
        if !channelsLoaded {
            let urls = ChannelStore.load()
            discordURL = urls.first(where: { $0.contains("discord") }) ?? ""
            ntfyURL = urls.first(where: { $0.contains("ntfy") }) ?? ""
            savedChannels = urls.count
            channelsLoaded = true
        }
        stats = await model.call { try $0.databaseStats() } ?? []
        backups = await model.quietCall { $0.backups() } ?? []
        diagnostics = await model.call { try $0.addonDiagnostics() } ?? nil
        let characters = await model.quietCall { try $0.characters() } ?? []
        profilesSyncedAt = characters.compactMap(\.profileSyncedAt).max()
    }

    /// What the tab shown needs from the engine: the hours the player
    /// lists at and today's plan for the minutes of the time choice
    /// (Strategy), the ranges and the auction lives as last measured
    /// (Data). Off the main thread; the tab shows in place what is in.
    private func loadTab() async {
        switch tab {
        case SettingsTab.strategy:
            listHours = await model.quietCall { try $0.listHours() }
            let market = model.market
            let character = model.craftingCharacter
            todayPlan = await model.quietCall { try $0.todayPlan(market: market, characterId: character) }
            todayPlanLoaded = true
        case SettingsTab.data:
            await model.loadRanges()
            await model.loadLives()
        default:
            break
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case SettingsTab.game: gameTab
        case SettingsTab.strategy: strategyTab
        case SettingsTab.data: dataTab
        case SettingsTab.battleNet: battleNetTab
        case SettingsTab.notifications: notificationsTab
        case SettingsTab.about: aboutTab
        default: generalTab
        }
    }

    /// A setting bound to the app's current settings: reading shows what
    /// the app holds, writing goes through the one save path.
    private func binding<T: Equatable>(_ key: WritableKeyPath<AppSettings, T>, _ current: T, refresh: Bool = false) -> Binding<T> {
        Binding(
            get: { model.settings?[keyPath: key] ?? current },
            set: { v in model.updateSettings(refresh: refresh) { $0[keyPath: key] = v } }
        )
    }

    // ------------------------------------------------------------ status

    private var pricesStatus: StatusItem {
        let key = L("Prezzi", "Prices")
        if model.demoMode { return StatusItem(key: key, tone: .off, value: "Demo", tab: SettingsTab.data) }
        guard let d = model.dashboard else { return StatusItem(key: key, tone: .off, value: "…", tab: SettingsTab.data) }
        guard let at = d.snapshotAt else {
            return StatusItem(key: key, tone: .warn, value: L("Mai scaricati", "Never downloaded"), tab: SettingsTab.data)
        }
        let old = Date().timeIntervalSince1970 - TimeInterval(at) > 3 * 3_600
        if old { return StatusItem(key: key, tone: .warn, value: "\(Fmt.source(d.source)) · \(Fmt.age(at))", tab: SettingsTab.data) }
        return StatusItem(key: key, tone: .ok, value: "\(Self.sourceShort(d.source)) · \(Fmt.age(at))", tab: SettingsTab.data)
    }

    static func sourceShort(_ slug: String?) -> String {
        switch slug {
        case "umbral": return "Umbral"
        case "blizzard": return "Blizzard"
        case "addon_scan": return L("Scansione", "Scan")
        default: return Fmt.source(slug)
        }
    }

    private var gameStatus: StatusItem {
        let key = L("Gioco", "Game")
        if model.folderAway {
            return StatusItem(key: key, tone: .err, value: L("Cartella non trovata", "Folder not found"), tab: SettingsTab.game)
        }
        guard model.wowFolder != nil else {
            return StatusItem(key: key, tone: .err, value: L("Cartella non scelta", "No folder chosen"), tab: SettingsTab.game)
        }
        guard let last = model.lastGameSync else {
            let value = model.gameRestartNeeded ? L("Riavvia WoW", "Restart WoW") : L("In attesa di /reload", "Waiting for /reload")
            return StatusItem(key: key, tone: .warn, value: value, tab: SettingsTab.game)
        }
        let age = Fmt.age(Int64(last.timeIntervalSince1970))
        return StatusItem(key: key, tone: .ok, value: Lf("Letto {age}", "Read {age}", ["age": "\(age)"]), tab: SettingsTab.game)
    }

    /// The addon's state; with the self-test (the status strip), failed
    /// checks or caught errors turn an up-to-date addon to attention.
    private func addonState(selfTest: Bool) -> (tone: StatusTone, text: String) {
        switch model.addonStatus {
        case "current":
            if selfTest, let d = diagnostics {
                let failed = Int(d.total) - Int(d.passed)
                if failed > 0 { return (.warn, Lf("{failed} controlli falliti", "{failed} checks failed", ["failed": "\(failed)"])) }
                let errors = d.errors.filter { !$0.older }.count
                if errors > 0 { return (.warn, Lf("{errors} errori", "{errors} errors", ["errors": "\(errors)"])) }
            }
            return (.ok, L("Aggiornato", "Up to date"))
        case "outdated", "world_missing": return (.warn, L("Da aggiornare", "Out of date"))
        case "missing": return (.err, L("Non installato", "Not installed"))
        default: return (.off, L("Da controllare", "Not checked"))
        }
    }

    private var addonStatus: StatusItem {
        let s = addonState(selfTest: true)
        return StatusItem(key: "Addon", tone: s.tone, value: s.text, tab: SettingsTab.game)
    }

    private var battleNetStatus: StatusItem {
        if model.linkingBattleNet {
            return StatusItem(key: "Battle.net", tone: .off, value: L("Login in corso…", "Logging in…"), tab: SettingsTab.battleNet, busy: true)
        }
        if !model.hasCredentials {
            return StatusItem(key: "Battle.net", tone: .off, value: L("Non configurato", "Not set up"), tab: SettingsTab.battleNet)
        }
        guard let at = profilesSyncedAt else {
            return StatusItem(key: "Battle.net", tone: .off, value: L("Chiavi salvate", "Keys saved"), tab: SettingsTab.battleNet)
        }
        return StatusItem(key: "Battle.net", tone: .ok, value: Lf("Collegato · {age}", "Linked · {age}", ["age": "\(Fmt.age(at))"]), tab: SettingsTab.battleNet)
    }

    // --------------------------------------------------------- Generale

    @ViewBuilder
    private var generalTab: some View {
        if let s = model.settings {
            SettingsGroup(L("Mercato", "Market")) {
                SettingRow(L("Regione", "Region")) {
                    Picker("", selection: binding(\.region, s.region, refresh: true)) {
                        ForEach(Fmt.regions, id: \.self) { r in Text(Fmt.region(r)).tag(r) }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
                SettingRow(L("Tipo di reame", "Realm type")) {
                    Picker("", selection: binding(\.ruleset, s.ruleset, refresh: true)) {
                        ForEach(["normal", "pvp", "rp", "rp-pvp"], id: \.self) { r in Text(Fmt.ruleset(r)).tag(r) }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
                SettingRow(L("Casa d'aste", "Auction house"), helper: L("Si cambia anche dalla barra in alto.", "Also in the top bar.")) {
                    Picker("", selection: binding(\.house, s.house, refresh: true)) {
                        Text(L("Alleanza", "Alliance")).tag("alliance")
                        Text(L("Orda", "Horde")).tag("horde")
                        Text("Blackwater").tag("neutral")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsGroup(L("Lingua e aspetto", "Language & appearance")) {
                SettingRow(L("Lingua", "Language")) {
                    Picker("", selection: binding(\.language, s.language)) {
                        ForEach(Lang.choices, id: \.self) { c in Text(Lang.name(c)).tag(c) }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
                SettingRow(L("Aspetto", "Appearance")) {
                    Picker("", selection: $appearance) {
                        Text(L("Chiaro", "Light")).tag("light")
                        Text(L("Scuro", "Dark")).tag("dark")
                        Text(L("Sistema", "System")).tag("system")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                SettingRow(L("Dimensione del testo", "Text size"), helper: L("Grande ingrandisce tutto il testo dell'app di un ottavo.", "Large makes all the app's text an eighth bigger.")) {
                    Picker("", selection: $textSize) {
                        Text(L("Normale", "Normal")).tag("normal")
                        Text(L("Grande", "Large")).tag("large")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                // How much the pages show; also switched at the top of Today.
                SettingRow(L("Livello di dettaglio", "Level of detail"),
                           help: L("Semplice: Oggi mostra schede in parole semplici (consiglio, costo, profitto stimato, tempo di vendita, affidabilità) e il resto sotto «Altro per oggi»; niente fasce nelle liste. Avanzato: ogni cifra (fascia, resa, vendite al giorno, unità in vendita, probabilità di vendere in 24 ore, prove). Si cambia anche in cima a Oggi.",
                                   "Simple: Today shows cards in plain words (advice, cost, estimated profit, selling time, reliability) and the rest under «More for today»; no ranges in the lists. Advanced: every figure (range, return, sales a day, units on sale, chance of selling within 24 hours, evidence). Also switched at the top of Today."),
                           helper: model.simpleMode ? L("Schede chiare per iniziare.", "Plain cards to start with.") : L("Ogni cifra, per chi conosce il mercato.", "Every figure, for those who know the market.")) {
                    Picker("", selection: Binding(get: { model.simpleMode ? "simple" : "advanced" }, set: { model.setDetailMode($0) })) {
                        Text(L("Semplice", "Simple")).tag("simple")
                        Text(L("Avanzato", "Advanced")).tag("advanced")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
        SettingsGroup("App") {
            SettingRow(L("Modalità demo", "Demo mode"), helper: L("Mercato e personaggi fittizi, nessun download.", "Fictional market and characters, no downloads.")) {
                Toggle("", isOn: Binding(get: { model.demoMode }, set: { on in Task { await model.setDemo(on) } }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }

    // ---------------------------------------------------- Gioco e addon

    private var noFolderReason: String {
        model.folderAway ? AppModel.folderAwayText : L("Scegli prima la cartella del gioco.", "Choose the game folder first.")
    }
    private var demoReason: String { L("Non disponibile nella demo.", "Not available in the demo.") }

    @ViewBuilder
    private var gameTab: some View {
        let hasFolder = model.wowFolder != nil && !model.folderAway
        SettingsGroup(L("Stato", "Status")) {
            SettingRow(L("Cartella del gioco", "Game folder"),
                       help: L("La cartella World of Warcraft, o _forever_ dentro di lei. L'app ci installa l'addon, legge i salvataggi dell'addon e le mappe del gioco, senza cambiare nulla del gioco.",
                               "The World of Warcraft folder, or _forever_ inside it. The app installs the addon there and reads the addon's saves and the game's maps, without changing anything of the game."),
                       helper: model.folderAway ? AppModel.folderAwayText : model.wowFolder?.path, mono: !model.folderAway) {
                if model.folderAway {
                    StatusChip(tone: .err, text: L("Non trovata", "Not found"))
                } else if !hasFolder {
                    StatusChip(tone: .err, text: L("Non scelta", "Not chosen"))
                }
                Button { model.chooseGameFolder() } label: { Label(L("Scegli…", "Choose…"), systemImage: "folder") }
            }
            SettingRow("Addon", helper: addonHelper) {
                let state = addonState(selfTest: false)
                StatusChip(tone: state.tone, text: state.text)
                addonButton.disabled(!hasFolder)
            }
            SettingRow(L("Ultima lettura", "Last read"), helper: lastReadHelper) {
                if let last = model.lastGameSync {
                    Text(Fmt.age(Int64(last.timeIntervalSince1970))).foregroundStyle(Color.muted)
                } else {
                    StatusChip(tone: .off, text: L("Mai", "Never"))
                }
            }
            if model.wowFolder != nil {
                selfTestRow
                if showReport, let d = diagnostics, d.total > 0 || !d.errors.isEmpty {
                    addonReport(d)
                }
            }
        }
        SettingsGroup(L("Sincronizzazione", "Sync"), help: L(
            "L'addon registra i tuoi dati in gioco; il client li scrive su disco al logout o con /reload. Con la sincronizzazione automatica l'app li importa appena il gioco li salva e prepara Data/AppData.lua nella cartella dell'addon (prezzi nei tooltip, lista della spesa, vendite, creazioni e percorsi), anche dopo ogni aggiornamento del mercato: in gioco basta /reload. L'addon si aggiorna da solo quando aggiorni l'app. L'app non scrive mai i SavedVariables.",
            "The addon records your data in game; the client writes it to disk at logout or /reload. With automatic sync the app imports it as soon as the game saves it and prepares Data/AppData.lua in the addon folder (tooltip prices, shopping list, posts, crafts and routes), also after every market refresh: in game, /reload is enough. The addon updates itself when you update the app. The app never writes SavedVariables."
        )) {
            SettingRow(L("Sincronizzazione automatica", "Automatic sync"),
                       helper: hasFolder ? L("Importa a ogni salvataggio del gioco.", "Imports at every game save.") : noFolderReason) {
                Toggle("", isOn: $model.autoSync)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!hasFolder)
            }
            SettingRow(L("Importa dal gioco", "Import from the game"),
                       helper: hasFolder ? L("Legge subito l'ultimo salvataggio.", "Reads the latest save now.") : noFolderReason) {
                Button(L("Importa ora", "Import now")) { Task { await model.importFromGame() } }
                    .disabled(!hasFolder)
            }
            SettingRow(L("Esporta all'addon", "Export to the addon"),
                       helper: !hasFolder ? noFolderReason : (model.demoMode ? demoReason : exportHelper)) {
                Button(L("Esporta ora", "Export now")) { Task { await model.exportAddonData() } }
                    .disabled(!hasFolder || model.demoMode)
            }
        }
    }

    private var lastReadHelper: String? {
        guard model.lastGameSync == nil else { return nil }
        return model.gameRestartNeeded
            ? L("Chiudi e riapri WoW, poi entra con un personaggio.", "Quit and restart WoW, then log in with a character.")
            : L("In gioco: logout o /reload.", "In game: log out or /reload.")
    }

    /// (While the game has new files to load, a /reload loads nothing.)
    private var exportHelper: String {
        model.gameRestartNeeded
            ? L("Prezzi e liste per l'addon: poi chiudi e riapri WoW.", "Prices and lists for the addon: then quit and restart WoW.")
            : L("Prezzi e liste per l'addon: poi /reload in gioco.", "Prices and lists for the addon: then /reload in game.")
    }

    private var addonHelper: String? {
        guard model.wowFolder != nil, !model.folderAway else { return noFolderReason }
        if model.gameRestartNeeded { return L("Addon aggiornato con file nuovi: chiudi e riapri WoW.", "Addon updated with new files: quit and restart WoW.") }
        switch model.addonStatus {
        case "current": return L("Si aggiorna da solo con l'app.", "Updates itself with the app.")
        case "outdated": return L("Più vecchio di quello dell'app: aggiornalo, poi /reload in gioco.", "Older than the app's: update it, then /reload in game.")
        case "world_missing": return L("Manca il catalogo del mondo: aggiorna l'addon.", "The world catalogue is missing: update the addon.")
        default: return L("Poi attivalo in AddOns nella schermata dei personaggi.", "Then enable it under AddOns on the character screen.")
        }
    }

    /// One button whose label follows the addon's state: the tab's primary
    /// while the addon is missing or out of date.
    @ViewBuilder
    private var addonButton: some View {
        switch model.addonStatus {
        case "current":
            Button(L("Reinstalla", "Reinstall")) { Task { await model.installAddon() } }
        case "outdated", "world_missing":
            Button(L("Aggiorna", "Update")) { Task { await model.installAddon() } }
                .buttonStyle(.borderedProminent)
        default:
            Button(L("Installa", "Install")) { Task { await model.installAddon() } }
                .buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    private var selfTestRow: some View {
        let report: AddonDiagnosticsInfo? = diagnostics.flatMap { d -> AddonDiagnosticsInfo? in
            (d.total > 0 || !d.errors.isEmpty) ? d : nil
        }
        let earlier: Bool = {
            guard let d = report, let built = AppInfo.addonBuild else { return false }
            return d.addonBuild != built
        }()
        SettingRow(L("Autodiagnosi", "Self-test"),
                   help: L("L'addon fa l'autodiagnosi a ogni login: il rapporto arriva qui al primo /reload o logout.",
                           "The addon runs its self-test at each login: the report arrives here at the first /reload or logout."),
                   // (With a restart to do, the addon's row above says so.)
                   helper: earlier && !model.gameRestartNeeded ? L("Rapporto di un addon precedente: in gioco /reload.", "Report from an earlier addon: /reload in game.") : nil,
                   caution: true) {
            if let d = report {
                // (An older addon's errors stay in the report, not in the count.)
                let errors = d.errors.filter { !$0.older }.count
                let fine = d.passed == d.total && errors == 0
                StatusChip(tone: fine ? .ok : .warn,
                           text: Lf("{passed} su {total}", "{passed} of {total}", ["passed": "\(d.passed)", "total": "\(d.total)"]) + (errors == 0 ? "" : Lf(" · {errors} errori", " · {errors} errors", ["errors": "\(errors)"])))
                Disclosure(L("Dettagli", "Details"), isOpen: $showReport, link: true)
            } else {
                StatusChip(tone: .off, text: L("In attesa", "Waiting"))
            }
        }
    }

    /// What `/ac selftest` found and the errors the addon caught, with a
    /// Copy button: what to send when something does not work in game.
    private func addonReport(_ d: AddonDiagnosticsInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Lf("Autodiagnosi {age}, addon {build}.", "Self-test {age}, addon {build}.", ["age": Fmt.age(d.selftestAt), "build": d.addonBuild ?? "?"]))
                .font(.acCaption).foregroundStyle(Color.muted)
            if let built = AppInfo.addonBuild, d.addonBuild != built {
                Text(Lf("Rapporto di un addon precedente (questa app porta il {addon_build}): in gioco /reload, o chiudi e riapri il gioco se l'avviso in alto lo chiede.", "Report from an earlier addon (this app ships {addon_build}): /reload in game, or restart the game if the banner above says so.", ["addon_build": "\(built)"]))
                    .font(.acCaption).foregroundStyle(Color.caution).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(d.checks.enumerated()), id: \.offset) { _, c in
                Label {
                    Text(c.name + (c.detail.map { " — \($0)" } ?? "")).font(.acCaption)
                } icon: {
                    Image(systemName: c.ok ? "checkmark.circle" : "xmark.circle").foregroundStyle(c.ok ? Color.profit : Color.loss)
                }
            }
            ForEach(d.notes, id: \.self) { Text("· " + $0).font(.acCaption.monospaced()).foregroundStyle(Color.muted) }
            ForEach(Array(d.errors.enumerated()), id: \.offset) { _, e in
                Text(verbatim: "\(Fmt.age(e.at)) \(errorLine(e))").font(.acCaption.monospaced()).foregroundStyle(e.older ? Color.muted : Color.loss).textSelection(.enabled)
            }
            if !d.perfLines.isEmpty {
                Text(Lf("Prestazioni dell'addon (/ac perf, {age}):", "Addon performance (/ac perf, {age}):", ["age": Fmt.age(d.perfAt)]))
                    .font(.acCaption).foregroundStyle(Color.muted).padding(.top, 4)
                ForEach(d.perfLines, id: \.self) { Text(verbatim: "· " + $0).font(.acCaption.monospaced()).foregroundStyle(Color.muted).textSelection(.enabled) }
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(diagnosticsReport(d), forType: .string)
                model.status = L("Rapporto dell'addon copiato.", "Addon report copied.")
            } label: {
                Label(L("Copia il rapporto", "Copy the report"), systemImage: "doc.on.doc")
            }
            .controlSize(.small)
            .padding(.top, 4)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
    }

    /// An error the addon recorded, with the version that did when it is not
    /// the one running now.
    private func errorLine(_ e: AddonErrorInfo) -> String {
        "×\(e.count)" + (e.older ? " (addon \(e.version ?? "?"))" : "") + ": " + e.message
    }

    private func diagnosticsReport(_ d: AddonDiagnosticsInfo) -> String {
        let at = d.selftestAt.map { Fmt.date($0) } ?? "?"
        var lines = ["Azeroth Capital \(AppInfo.versionLine)", "addon \(d.addonBuild ?? "?") · self-test \(at) · \(d.passed)/\(d.total)"]
        if let built = AppInfo.addonBuild, d.addonBuild != built { lines.append("warning: report from an earlier addon, this app ships \(built)") }
        lines += d.checks.map { "\($0.ok ? "OK" : "KO") \($0.name)\($0.detail.map { " — \($0)" } ?? "")" }
        lines += d.notes.map { "note: \($0)" }
        lines += d.errors.map { "error \(errorLine($0))" }
        lines += d.perfLines.map { "perf: \($0)" }
        return lines.joined(separator: "\n")
    }

    // -------------------------------------------------------- Strategia

    /// The weights of the cross-market score as the engine ships them.
    private static let defaultWeights: (margin: Double, daily: Double, liquidity: Double, confidence: Double, time: Double, stability: Double, room: Double) =
        (0.20, 0.20, 0.20, 0.15, 0.10, 0.05, 0.10)

    @ViewBuilder
    private var strategyTab: some View {
        if let s = model.settings {
            // Today's plan: two choices, never numbers. The engine keeps
            // them; Today says when the profile chosen is not in use yet.
            SettingsGroup(L("Il piano di oggi", "Today's plan")) {
                SettingRow(L("Profilo di rischio", "Risk profile"), helper: riskHelper(s.riskProfile), wrap: true) {
                    Picker("", selection: binding(\.riskProfile, s.riskProfile)) {
                        Text(L("Decide l'app", "Decided by the app")).tag("auto")
                        Text(L("Prudente", "Prudent")).tag("prudent")
                        Text(L("Equilibrato", "Balanced")).tag("balanced")
                        Text(L("Deciso", "Bold")).tag("bold")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                SettingRow(L("Quanto tempo hai oggi?", "How much time do you have today?"), helper: timeHelper) {
                    Picker("", selection: binding(\.timeChoice, s.timeChoice)) {
                        Text(L("Ho poco tempo", "Little time")).tag("short")
                        Text(L("Il solito", "The usual")).tag("usual")
                        Text(L("Tanto tempo", "Plenty of time")).tag("long")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsGroup(L("Vendita", "Selling")) {
                SettingRow(L("Prezzo di vendita", "Sale price"), helper: saleHelper(s.sellStrategy)) {
                    Picker("", selection: binding(\.sellStrategy, s.sellStrategy)) {
                        Text(L("Prudente", "Conservative")).tag("conservative")
                        Text(L("Sottoquota il minimo", "Undercut the minimum")).tag("undercut_min")
                        Text(L("Valore di mercato", "Market value")).tag("market_value")
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
                SettingRow(L("Durata delle aste", "Listing duration"), helper: L("Il deposito cresce con la durata.", "The deposit grows with the duration.")) {
                    Picker("", selection: binding(\.listingDuration, s.listingDuration)) {
                        Text("2 h").tag("short")
                        Text("8 h").tag("medium")
                        Text("24 h").tag("long")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                // How often the player comes back to the auction house, for
                // the length of each auction (0: not chosen, nothing selected).
                SettingRow(L("Apro la casa d'aste", "I open the auction house"),
                           helper: L("Finché l'addon non ha misurato una settimana di gioco.", "Until the addon has measured a week of play.")) {
                    Picker("", selection: binding(\.sessionsPerDay, s.sessionsPerDay)) {
                        Text(L("una volta al giorno", "once a day")).tag(UInt32(1))
                        Text(L("due", "twice")).tag(UInt32(2))
                        Text(L("tre o più", "three times or more")).tag(UInt32(3))
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help(s.sessionsPerDay == 0 ? L("Non scelto: una volta al giorno", "Not chosen: once a day") : "")
                }
                // Measured from the player's days at the auction house (the
                // region's evening until a week of them): no control.
                SettingRow(L("Ore in cui metti in vendita", "Hours you list at"), helper: listHours?.text, wrap: true) {
                    EmptyView()
                }
                SettingRow(L("Quota del volume", "Volume share"), helper: L("Il piano non vende più di questa quota al giorno.", "The plan never sells more than this share a day.")) {
                    SliderField(value: s.marketShare, range: 0.02...0.5, shown: { Fmt.ratio($0) },
                                onCommit: { v in model.updateSettings { $0.marketShare = v } })
                }
            }
            SettingsGroup(L("Piano di produzione", "Production plan")) {
                SettingRow(L("Riserva di oro", "Gold reserve"), helper: L("Oro che il piano non spende mai.", "Gold the plan never spends.")) {
                    SliderField(value: s.plannerReserve, range: 0...0.8, shown: { Fmt.ratio($0) },
                                onCommit: { v in model.updateSettings { $0.plannerReserve = v } })
                }
                SettingRow(L("Creazioni per ricetta", "Crafts per recipe"), helper: L("Limite per ricetta in un piano.", "Cap per recipe in one plan.")) {
                    NumberField(value: Double(s.plannerMaxCrafts), range: 1...500, step: 1, unit: "max") { v in
                        model.updateSettings { $0.plannerMaxCrafts = UInt32(v.rounded()) }
                    }
                }
            }
            SettingsGroup(L("Occasioni", "Bargains")) {
                SettingRow(L("Sconto minimo", "Minimum discount"), helper: L("Sotto il prezzo normale, per contare come occasione.", "Below the usual price, to count as a bargain.")) {
                    SliderField(value: s.flipMinDiscount, range: 0.05...0.6, shown: { Fmt.ratio($0) },
                                onCommit: { v in model.updateSettings { $0.flipMinDiscount = v } })
                }
            }
            Section {
                Disclosure(L("Avanzate", "Advanced"),
                           summary: L("Punteggio tra mercati, taglio e depositi della casa d'aste", "Cross-market score, auction fees"),
                           isOpen: $advancedOpen)
            }
            if advancedOpen {
                SettingsGroup(L("Punteggio tra mercati", "Cross-market score"),
                              help: L("Pesi relativi: il punteggio li riporta a 100 in tutto, quindi conta quanto pesa una voce rispetto alle altre. Il numero a destra è la quota effettiva di ogni voce.",
                                      "Relative weights: the score scales them to 100 in all, so what counts is how much one weighs against the others. The number on the right is each one's actual share."),
                              trailing: AnyView(Button(L("Ripristina predefiniti", "Restore defaults")) { restoreWeights() }.buttonStyle(GoldLink()))) {
                    let w = Self.defaultWeights
                    weightRow(L("Margine", "Margin"), \.scoreMargin, w.margin, s)
                    weightRow(L("Resa al giorno", "Return a day"), \.scoreDailyReturn, w.daily, s)
                    weightRow(L("Liquidità", "Liquidity"), \.scoreLiquidity, w.liquidity, s)
                    weightRow(L("Affidabilità dei dati", "Data confidence"), \.scoreConfidence, w.confidence, s)
                    weightRow(L("Tempo di vendita", "Time to sell"), \.scoreTime, w.time, s)
                    weightRow(L("Stabilità del prezzo", "Price stability"), \.scoreStability, w.stability, s)
                    weightRow(L("Spazio nel mercato", "Room in the market"), \.scoreRoom, w.room, s)
                }
                SettingsGroup(L("Taglio e depositi della casa d'aste", "Auction fees"), help: L(
                    "Valori dal client di Forever: 5% sulle case di fazione, 15% a Blackwater; deposito 5/20/60% del prezzo del mercante per 2/8/24 ore. Correggili se Blizzard li cambia.",
                    "Values from the Forever client: 5% on faction houses, 15% at Blackwater; deposit 5/20/60% of the vendor price for 2/8/24 hours. Correct them if Blizzard changes them."
                )) {
                    SettingRow(L("Taglio fazione", "Faction cut")) {
                        NumberField(value: Double(s.factionCutBps) / 100, range: 0...50, step: 0.5, decimals: 1, unit: "%") { v in
                            model.updateSettings { $0.factionCutBps = UInt32((v * 100).rounded()) }
                        }
                    }
                    SettingRow(L("Taglio Blackwater", "Blackwater cut")) {
                        NumberField(value: Double(s.neutralCutBps) / 100, range: 0...50, step: 0.5, decimals: 1, unit: "%") { v in
                            model.updateSettings { $0.neutralCutBps = UInt32((v * 100).rounded()) }
                        }
                    }
                }
            }
        }
    }

    /// What the risk profile does today: the app's choice weighs the mean;
    /// a chosen profile is kept, and the plan weighs the mean until the
    /// prudent plan proves itself on the saved prices.
    private func riskHelper(_ profile: String) -> String {
        if profile == "auto" {
            return L("Decide l'app: per ora guarda la media.", "The app decides: for now, the mean.")
        }
        return L("Il piano prudente non ha ancora perso meno nei giorni peggiori sui prezzi salvati: finché non lo fa, il piano guarda la media.",
                 "On the saved prices the prudent plan has not lost less on the worst days yet: until it does, the plan weighs the mean.")
    }

    /// The minutes the time choice gives (`TodayPlanInfo.time_limit`):
    /// measured on the sessions, else the choice's stated minutes, said an
    /// estimate; named by the choice they were worked out for; nothing
    /// while the plan loads.
    private var timeHelper: String? {
        guard todayPlanLoaded else { return nil }
        guard let t = todayPlan, let minutes = t.timeLimit, minutes.isFinite, minutes >= 0, minutes < 100_000 else { return nil }
        let n = Int(minutes.rounded())
        let choice = Self.timeChoiceName(t.timeChoice)
        return t.timeMeasured
            ? Lf("{choice}: circa {n} minuti, misurati.", "{choice}: about {n} minutes, measured.", ["choice": "\(choice)", "n": "\(n)"])
            : Lf("{choice}: circa {n} minuti, una stima finché l'addon non misura le tue sessioni.", "{choice}: about {n} minutes, an estimate until the addon measures your sessions.", ["choice": "\(choice)", "n": "\(n)"])
    }

    static func timeChoiceName(_ choice: String) -> String {
        switch choice {
        case "short": return L("Ho poco tempo", "Little time")
        case "long": return L("Tanto tempo", "Plenty of time")
        default: return L("Il solito", "The usual")
        }
    }

    private func saleHelper(_ strategy: String) -> String {
        switch strategy {
        case "undercut_min": return L("Appena sotto l'asta più bassa.", "Just below the lowest auction.")
        case "market_value": return L("Il valore di mercato dell'oggetto.", "The item's market value.")
        default: return L("Il minore tra sottoquota e valore di mercato.", "The lower of undercut and market value.")
        }
    }

    private static func weightSum(_ s: AppSettings) -> Double {
        s.scoreMargin + s.scoreDailyReturn + s.scoreLiquidity + s.scoreConfidence + s.scoreTime + s.scoreStability + s.scoreRoom
    }

    /// One weight of the score: the number beside it is its actual share of
    /// the whole (the default share when every weight is zero).
    private func weightRow(_ label: String, _ key: WritableKeyPath<AppSettings, Double>, _ fallback: Double, _ s: AppSettings) -> some View {
        let others = Self.weightSum(s) - s[keyPath: key]
        return SettingRow(label) {
            SliderField(value: s[keyPath: key], range: 0...1, shown: { v in
                let total = others + v
                return Fmt.ratio(total > 0 ? v / total : fallback)
            }, onCommit: { v in
                model.updateSettings { $0[keyPath: key] = v }
            })
        }
    }

    private func restoreWeights() {
        let w = Self.defaultWeights
        model.updateSettings { s in
            s.scoreMargin = w.margin
            s.scoreDailyReturn = w.daily
            s.scoreLiquidity = w.liquidity
            s.scoreConfidence = w.confidence
            s.scoreTime = w.time
            s.scoreStability = w.stability
            s.scoreRoom = w.room
        }
    }

    // ------------------------------------------------------------- Dati

    @ViewBuilder
    private var dataTab: some View {
        if let s = model.settings {
            SettingsGroup(L("Prezzi", "Prices")) {
                SettingRow(L("Fonte dei prezzi", "Price source"),
                           help: L(
                               "Umbral Market non richiede chiavi: prezzi orari, volumi di vendita stimati (TradeSkillMaster), variazioni e 90 giorni di storico. Con le credenziali Battle.net l'app collega l'account e scansiona ogni ora anche le aste ufficiali della tua casa: confrontando una scansione con la precedente ricava le vendite reali, che dopo 6 ore si affiancano alle stime TSM e dopo 3 giorni le sostituiscono. Scegliendo Blizzard API anche i prezzi arrivano dalle aste ufficiali.",
                               "Umbral Market needs no key: hourly prices, estimated sales volumes (TradeSkillMaster), changes and 90 days of history. With Battle.net credentials the app links the account and also scans your house's official auctions every hour: comparing each scan with the previous one it derives real sales, which join the TSM estimates after 6 hours and replace them after 3 days. With Blizzard API the prices come from the official auctions too."
                           ),
                           helper: sourceHelper(s.source)) {
                    if s.source == "blizzard" && !model.hasCredentials {
                        StatusChip(tone: .warn, text: L("Servono le chiavi", "Keys needed"))
                        Button("Battle.net") { tab = SettingsTab.battleNet }.buttonStyle(GoldLink())
                    }
                    Picker("", selection: binding(\.source, s.source, refresh: true)) {
                        Text(L("Automatica", "Automatic")).tag("auto")
                        Text("Umbral Market").tag("umbral")
                        Text("Blizzard API").tag("blizzard")
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
                SettingRow(L("Vendite misurate per casa (auctionhouse.tk.gg)", "Sales measured per house (auctionhouse.tk.gg)"),
                           help: L(
                               "auctionhouse.tk.gg è un progetto amatoriale gratuito che legge ogni ora le aste di ogni casa di WoW Forever dall'API di Blizzard e ne deduce le vendite. Con questa opzione l'app scarica ogni ora la panoramica della tua casa (e delle altre due del ruleset, per il confronto tra case): le vendite di ognuna delle ultime 24 ore diventano le vendite al giorno misurate qui, al posto della stima regionale, e i prezzi orari riempiono le ore che mancano allo storico. Per gli oggetti che contano (prodotti e materiali del piano, scorta per il reset, oggetti degli eventi) scarica una volta 30 giorni di storico orario e le candele giornaliere, pochi oggetti per aggiornamento, uno alla volta. Le vendite sono contate per difetto: un'asta che poteva scadere non conta mai come venduta; sugli oggetti che non si impilano (equipaggiamento) sono solo stime. I dati orari si cancellano dopo 30 giorni, le candele giornaliere seguono lo storico conservato. Nessuna chiave nelle richieste: solo la casa e il numero dell'oggetto. Spegnendola l'app dimentica quello che ha portato.",
                               "auctionhouse.tk.gg is a free hobby project that reads every WoW Forever auction house every hour from Blizzard's API and infers its sales. With this on, the app downloads your house's overview every hour (and the other two houses of the ruleset, for the comparison between houses): the units sold in each of the last 24 hours become the sales a day measured here, in place of the regional estimate, and the hourly prices fill the hours missing from the history. For the items that matter (the plan's products and materials, the stock for the reset, the items the events watch) it downloads 30 days of hourly history and the daily candles once, a few items per refresh, one at a time. Sales are counted low: an auction that could have expired never counts as sold; on items that do not stack (gear) they are estimates only. Hourly data is deleted after 30 days; the daily candles follow the history kept. No key in the requests: only the house and the item's number. Turned off, the app forgets what it brought."
                           ),
                           helper: L("Vendite e prezzi orari per casa: auctionhouse.tk.gg (dati derivati dall'API di Blizzard)", "Sales and hourly prices per house: auctionhouse.tk.gg (data derived from Blizzard's API)"),
                           wrap: true,
                           link: (title: "auctionhouse.tk.gg", url: URL(string: "https://auctionhouse.tk.gg")!)) {
                    Toggle("", isOn: binding(\.tkSales, s.tkSales, refresh: true))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingRow(L("Aggiornamento automatico", "Automatic refresh"), helper: nextRefreshText) {
                    NumberField(value: Double(s.refreshIntervalMinutes), range: 15...1_440, step: 15, unit: "min") { v in
                        model.updateSettings { $0.refreshIntervalMinutes = UInt32(v.rounded()) }
                    }
                }
                SettingRow(L("Storico conservato", "History kept"),
                           help: s.historyDays > 30 ? L(
                               "Oltre 30 giorni: i dati di mercato derivano dall'API Blizzard, i cui termini ne limitano la conservazione a 30 giorni. Lascia 30 se distribuisci l'app.",
                               "Beyond 30 days: market data derives from the Blizzard API, whose terms limit retention to 30 days. Keep 30 if you distribute the app."
                           ) : nil,
                           helper: s.historyDays > 30 ? L("Oltre 30 giorni: limite dei termini Blizzard.", "Over 30 days: Blizzard's terms limit.") : nil,
                           caution: true) {
                    NumberField(value: Double(s.historyDays), range: 7...400, step: 1, unit: L("giorni", "days")) { v in
                        model.updateSettings { $0.historyDays = UInt32(v.rounded()) }
                    }
                }
            }
        }
        forecastsGroup
        SettingsGroup(L("Dati locali", "Local data"), help: localDataText) {
            SettingRow("Database") {
                let rows = stats.reduce(Int64(0)) { $0 + $1.rows }
                Text(Lf("{rows} righe", "{rows} rows", ["rows": "\(Fmt.int(rows))"])).monospacedDigit().foregroundStyle(Color.muted)
                Disclosure(L("Tabelle", "Tables"), isOpen: $showTables, link: true)
            }
            if showTables {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], alignment: .leading, spacing: 4) {
                    ForEach(stats, id: \.table) { t in
                        HStack(spacing: 0) {
                            Text(t.table).font(.acCaption.monospaced())
                            if let name = Self.tableName(t.table) {
                                Text(verbatim: " · " + name).font(.acCaption).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Text(Fmt.int(t.rows)).font(.acCaption).monospacedDigit().foregroundStyle(Color.muted)
                        }
                    }
                }
                .padding(10)
                .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
            }
            SettingRow(L("Cartella dei dati", "Data folder")) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([AppModel.databaseURL(demo: model.demoMode)])
                } label: {
                    Label(L("Mostra nel Finder", "Show in Finder"), systemImage: "folder")
                }
            }
            SettingRow(L("Manutenzione", "Maintenance"), helper: L("Toglie i dati oltre lo storico; fatta anche all'avvio.", "Removes data past the history; also done at launch.")) {
                Button(L("Esegui ora", "Run now")) { Task { await runMaintenance() } }
            }
        }
        // The player's results, sent only after a yes (ShareResultsView.swift).
        ShareGroup()
        backupsGroup
        SettingsGroup(L("Diagnostica", "Diagnostics"), help: L(
            "Un file di testo da allegare a una segnalazione: versioni, sistema, impostazioni, conteggi del database, ultimi aggiornamenti ed errori, freschezza dei prezzi, autodiagnosi e prestazioni dell'addon. Niente segreti (chiavi Battle.net, token, indirizzi delle notifiche e del modulo di feedback) e niente di personale: i nomi dei personaggi e la cartella dell'account diventano Personaggio 1, Account 1.",
            "A text file to attach to a report: versions, system, settings, database counts, the last refreshes and errors, the prices' freshness, the addon's self-test and performance. No secrets (Battle.net keys, tokens, the addresses of notifications and of the feedback form) and nothing personal: character names and the account folder become Character 1, Account 1."
        )) {
            SettingRow(L("Esporta la diagnostica", "Export diagnostics"), helper: L("Scegli dove salvarla; l'app dice dove è andata.", "Choose where to save it; the app says where it went.")) {
                Button(L("Esporta…", "Export…")) { Task { await model.exportDiagnostics() } }
            }
        }
    }

    /// The copies of the data kept beside the database (the last seven):
    /// one a day, one before every update of the data, one before a
    /// restore. Restore asks first.
    @ViewBuilder
    private var backupsGroup: some View {
        SettingsGroup(L("Copie dei dati", "Backups"), help: L(
            "L'app copia i suoi dati una volta al giorno e prima di ogni aggiornamento dei dati a una nuova versione, nella cartella backups accanto al database; tiene le ultime sette. Se un aggiornamento dei dati non riesce, l'app rimette la copia fatta subito prima e lo dice. Ripristinare una copia sostituisce i dati di adesso, che restano in una copia a parte.",
            "The app copies its data once a day and before every update of the data to a new version, into the backups folder beside the database; it keeps the last seven. If an update of the data fails, the app puts back the copy taken just before and says so. Restoring a copy replaces the data now, which stays in a copy of its own."
        ), trailing: AnyView(HStack(spacing: 8) {
            Button(L("Copia adesso", "Back up now")) {
                Task {
                    if await model.call({ try $0.backupNow() }) != nil { model.status = L("Copia fatta.", "Copy made.") }
                    backups = await model.quietCall { $0.backups() } ?? []
                }
            }
            .disabled(model.demoMode)
            Button {
                let folder = AppModel.databaseURL(demo: false).deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            } label: {
                Label(L("Cartella", "Folder"), systemImage: "folder")
            }
        }.controlSize(.small))) {
            if backups.isEmpty {
                SettingRow(L("Nessuna copia ancora", "No copy yet"), helper: L("La prima si fa oggi, con la manutenzione.", "The first is made today, with the maintenance.")) { EmptyView() }
            }
            ForEach(backups, id: \.name) { b in
                SettingRow(Fmt.date(b.at), helper: Self.backupKind(b.kind) + " · " + ByteCountFormatter.string(fromByteCount: Int64(b.bytes), countStyle: .file)) {
                    Button(L("Ripristina", "Restore")) { confirming = .restore(b) }
                        .disabled(model.demoMode)
                }
            }
        }
    }

    /// What a copy of the data is, in words.
    private static func backupKind(_ kind: String) -> String {
        switch kind {
        case "daily": return L("del giorno", "daily")
        case "migration": return L("prima dell'aggiornamento dei dati", "before the data was updated")
        case "restore": return L("i dati prima di un ripristino", "the data before a restore")
        default: return L("fatta a mano", "made by hand")
        }
    }

    // ------------------------------------------- forecasts on past prices

    /// How the forecasts did on this house's own saved prices: checked on
    /// demand (it can take seconds, off the main thread), then a small table
    /// per horizon against "the price stays", the 80 % band's hold and the
    /// forecasts counted.
    @ViewBuilder
    private var forecastsGroup: some View {
        let check = model.forecastCheck.flatMap { $0.market == model.market ? $0 : nil }
        let running = check?.running ?? false
        let report = check?.report
        let empty = report.map { r in r.forecasts == 0 || r.horizons.allSatisfy { $0.cells == 0 } } ?? false
        let ranges = model.rangesCheck.flatMap { $0.market == model.market ? $0 : nil }
        let measuring = ranges?.running ?? false
        let lives = model.livesCheck.flatMap { $0.market == model.market ? $0 : nil }
        SettingsGroup(L("Affidabilità delle previsioni", "How reliable the forecasts are"), help: [
            L("L'app rifà le previsioni degli ultimi 30 giorni di questa casa d'aste, giorno per giorno, con i soli prezzi che aveva allora, e le confronta con i prezzi arrivati dopo.",
              "The app makes the forecasts of this auction house's last 30 days again, day by day, with only the prices it had then, and checks them against the prices that came after."),
            L("Il metro è la regola più semplice, \u{201C}il prezzo resta com'è\u{201D}: più preciso vuole dire un errore più piccolo del suo. La banda dell'80% dovrebbe contenere il prezzo vero circa 8 volte su 10.",
              "The yardstick is the simplest rule, \u{201C}the price stays as it is\u{201D}: more accurate means a smaller error than its. The 80% band should hold the real price about 8 times in 10."),
            L("Le fasce: sui prezzi salvati di questa casa l'app prova quante volte la fascia di un prezzo, e quella del profitto dei lotti scelti dal piano, contiene il risultato vero. Una fascia compare nelle pagine solo se la sua prova passa; altrimenti resta la stima, senza fascia.",
              "The ranges: on this house's saved prices the app tests how often the range of a price, and that of the profit of the batches the plan picked, holds the real result. A range shows on the pages only when its test passes; otherwise the estimate stays, with no range."),
        ].joined(separator: "\n\n")) {
            SettingRow(L("Verifica sullo storico", "Check on the history"),
                       helper: forecastCheckHelper(check, empty: empty),
                       caution: !running && check?.error != nil) {
                if running { ProgressView().controlSize(.small) }
                Button(running ? L("Verifica in corso…", "Checking…") : L("Verifica ora", "Check now")) {
                    Task { await model.checkForecasts() }
                }
                .disabled(running)
            }
            if let r = report, !empty {
                checkTable(r)
            }
            // The second part: the ranges the pages show, as last measured
            // (once a day after a refresh), and a measure on demand.
            SettingRow(L("Fasce", "Ranges"),
                       helper: rangesHelper(ranges),
                       caution: !measuring && ranges?.error != nil) {
                if measuring { ProgressView().controlSize(.small) }
                Button(measuring ? L("Misura in corso…", "Measuring…") : L("Misura ora", "Measure now")) {
                    Task { await model.measureRanges() }
                }
                .disabled(measuring)
            }
            if let info = ranges?.info, let at = info.measuredAt {
                rangesReport(info, at: at)
            }
            // The third part: the lives of this house's auctions in the
            // hourly scans, measured once a day after a refresh (no button).
            if let info = lives?.info {
                SettingRow(L("Vite delle aste", "Auction lives"),
                           helpContent: info.horizons.isEmpty ? nil : AnyView(livesHorizons(info.horizons))) {
                    EmptyView()
                }
                livesReport(info)
            } else if let error = lives?.error {
                SettingRow(L("Vite delle aste", "Auction lives"), helper: error, caution: true) {
                    EmptyView()
                }
            }
        }
    }

    /// The engine's lines on the auction lives as they come (state, how the
    /// player's auctions are matched, his early ones that were
    /// cancellations, the hours of sale, lengths that pass but are never
    /// used), then the size of the database.
    private func livesReport(_ info: AuctionLivesInfo) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(info.sentences.filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, sentence in
                Text(sentence).font(.acCallout).fixedSize(horizontal: false, vertical: true)
            }
            Text(Self.livesSize(info)).font(.acCaption).foregroundStyle(Color.muted).monospacedDigit()
        }
        .padding(.vertical, 2)
    }

    /// Behind the "?" of the auction lives: per length, its state, the
    /// auctions held out and scored, the Brier scores of the chances from
    /// real auctions and of the measure of every house.
    private func livesHorizons(_ horizons: [LivesHorizonInfo]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
            ForEach(horizons, id: \.hours) { h in
                GridRow {
                    Text(verbatim: "\(h.hours) h").fontWeight(.medium).monospacedDigit()
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Self.livesStateName(h.state)).foregroundStyle(h.state == "on" ? Color.profit : Color.primary)
                        Text(Self.horizonFigures(h)).font(.acCaption).foregroundStyle(Color.muted).monospacedDigit()
                    }
                }
            }
        }
    }

    /// A length's state by its key.
    private static func livesStateName(_ state: String) -> String {
        switch state {
        case "on": return L("in uso", "in use")
        case "few": return L("pochi casi", "few cases")
        case "worse": return L("non fa meglio", "not better")
        case "reverted": return L("tornata alla misura di tutte le case", "back to the measure of every house")
        case "not_used": return L("misurata, non usata", "measured, not used")
        default: return state
        }
    }

    /// `1.204 casi · Brier 0,198 contro 0,214`: the auctions held out and
    /// scored, then the chances from real auctions against the
    /// measure of every house (lower is better); no scores without cases.
    private static func horizonFigures(_ h: LivesHorizonInfo) -> String {
        let cases = h.cases == 1 ? L("1 caso", "1 case") : Lf("{cases} casi", "{cases} cases", ["cases": "\(Fmt.int(h.cases))"])
        guard h.cases > 0 else { return cases }
        let auctions = Fmt.number(h.brierAuctions, digits: 3), reconstruction = Fmt.number(h.brierReconstruction, digits: 3)
        return cases + " · " + Lf("Brier {brier_auctions} contro {brier_reconstruction}", "Brier {brier_auctions} against {brier_reconstruction}", ["brier_auctions": "\(auctions)", "brier_reconstruction": "\(reconstruction)"])
    }

    /// `Database: 182 MB, di cui 41.230 vite delle aste` (MB of 1,048,576
    /// bytes, one decimal under 10).
    private static func livesSize(_ info: AuctionLivesInfo) -> String {
        let mb = Double(max(0, info.databaseBytes)) / 1_048_576
        let size = Fmt.number(mb, digits: mb < 10 ? 1 : 0)
        let lives = Fmt.int(info.lives)
        return Lf("Database: {megabytes} MB, di cui {lives} vite delle aste", "Database: {megabytes} MB, of which {lives} auction lives", ["megabytes": "\(size)", "lives": "\(lives)"])
    }

    /// The tables kept for the auction lives, in words beside their names;
    /// nil for the others.
    private static func tableName(_ table: String) -> String? {
        switch table {
        case "auction_life": return L("vite delle aste", "auction lives")
        case "life_curve": return L("curve delle aste", "auction curves")
        default: return nil
        }
    }

    private func rangesHelper(_ r: RangesCheck?) -> String? {
        guard let r else { return nil }
        if r.running {
            return L("Misura in corso: può volerci un minuto.", "Measuring: it may take a minute.")
        }
        if let error = r.error { return Lf("Misura non riuscita: {error}", "The measurement failed: {error}", ["error": "\(error)"]) }
        guard let info = r.info else { return nil }
        if info.measuredAt == nil {
            return L("Fasce non ancora misurate: servono due settimane di prezzi salvati.", "Ranges not measured yet: two weeks of saved prices are needed.")
        }
        return nil
    }

    /// The ranges as last measured: how their tests went, whether each is
    /// used, the classes of price that cannot be estimated, whole plans.
    private func rangesReport(_ c: CalibrationInfo, at: Int64) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(rangesSentence(c, at: at)).font(.acCallout).fixedSize(horizontal: false, vertical: true)
            // The prices a week and two weeks ahead: a test of their own
            // each, used only by the stock for the reset; the sentence
            // above does not count them.
            Text(Self.aheadRangeLine(label: L("Prezzi a una settimana (solo scorte per il reset)", "Prices a week ahead (stock for the reset only)"),
                                     cases: c.priceCases7d, cover: c.priceCover7d, dear: c.priceDear7d, state: c.priceState7d)).font(.acCallout)
                .foregroundStyle(c.priceState7d == "failed" ? Color.caution : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(Self.aheadRangeLine(label: L("Prezzi a due settimane (solo scorte per il reset)", "Prices two weeks ahead (stock for the reset only)"),
                                     cases: c.priceCases14d, cover: c.priceCover14d, dear: c.priceDear14d, state: c.priceState14d)).font(.acCallout)
                .foregroundStyle(c.priceState14d == "failed" ? Color.caution : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            if c.priceClassesFailed > 0 {
                Text(c.priceClassesFailed == 1
                     ? L("1 classe di prezzo non stimabile", "1 class of price cannot be estimated")
                     : Lf("{failed} classi di prezzo non stimabili", "{failed} classes of price cannot be estimated", ["failed": "\(c.priceClassesFailed)"]))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
            if c.plansTested > 0 {
                Text(Lf("Piani interi nella fascia: {plans_inside} su {plans_tested}", "Whole plans inside their range: {plans_inside} of {plans_tested}", ["plans_inside": "\(Fmt.int(c.plansInside))", "plans_tested": "\(Fmt.int(c.plansTested))"]))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
        }
        .padding(.vertical, 2)
    }

    /// `Fasce misurate il 10 dic: prezzi 80 % dentro (passa), profitto 84 %
    /// di 1.056 lotti (passa).` Prices: the mean of the one- and three-day
    /// tests; profit: the plan's past batches inside their range.
    private func rangesSentence(_ c: CalibrationInfo, at: Int64) -> String {
        let pass = L("passa", "pass")
        let fail = L("non passa: nessuna fascia", "fails: no range")
        let covers: [Double] = [c.priceCover1d, c.priceCover3d].compactMap { $0 }
        let priceVerdict = c.priceUsed ? pass : fail
        let price: String
        if covers.isEmpty {
            price = Lf("prezzi non provati ({price_verdict})", "prices not tested ({price_verdict})", ["price_verdict": "\(priceVerdict)"])
        } else {
            let cover = Fmt.ratio(covers.reduce(0, +) / Double(covers.count))
            price = Lf("prezzi {cover} dentro ({price_verdict})", "prices {cover} inside ({price_verdict})", ["cover": "\(cover)", "price_verdict": "\(priceVerdict)"])
        }
        let profit: String
        let picksVerdict = c.picksUsed ? pass : fail
        if let picks = c.picksCover {
            let batches = Fmt.int(c.picksTested)
            profit = Lf("profitto {ratio} di {batches} lotti ({picks_verdict})", "profit {ratio} of {batches} batches ({picks_verdict})", ["ratio": "\(Fmt.ratio(picks))", "batches": "\(batches)", "picks_verdict": "\(picksVerdict)"])
        } else {
            profit = Lf("profitto non provato ({picks_verdict})", "profit not tested ({picks_verdict})", ["picks_verdict": "\(picksVerdict)"])
        }
        let text = Fmt.day(at)
        let onDay = Lf(text.hasPrefix("8 ") || text.hasPrefix("11 ") ? "l'" + text : "il " + text, "on {date}", ["date": text])
        return Lf("Fasce misurate {on_day}: {price}, {profit}.", "Ranges measured {on_day}: {price}, {profit}.", ["on_day": onDay, "price": price, "profit": profit])
    }

    /// `Prezzi a una settimana (solo scorte per il reset): 81 % dentro, 79 %
    /// a prezzi alti, 340 casi (passa)`: a price range ahead (a week, two
    /// weeks), how often it held overall and on high prices, its test cases
    /// and state.
    private static func aheadRangeLine(label: String, cases: UInt32, cover: Double?, dear: Double?, state: String) -> String {
        let verdict: String
        switch state {
        case "passed": verdict = L("passa", "passes")
        case "failed": verdict = L("non passa", "does not pass")
        default: verdict = L("non misurata", "not measured")
        }
        var parts: [String] = []
        if let cover { parts.append(Lf("{ratio} dentro", "{ratio} inside", ["ratio": "\(Fmt.ratio(cover))"])) }
        if let dear { parts.append(Lf("{ratio} a prezzi alti", "{ratio} at high prices", ["ratio": "\(Fmt.ratio(dear))"])) }
        if cases > 0 {
            parts.append(cases == 1 ? L("1 caso", "1 case") : Lf("{cases} casi", "{cases} cases", ["cases": "\(Fmt.int(cases))"]))
        }
        if parts.isEmpty { return label + ": " + verdict }
        return label + ": " + parts.joined(separator: ", ") + " (" + verdict + ")"
    }

    private func forecastCheckHelper(_ check: ForecastCheck?, empty: Bool) -> String {
        guard let check else {
            return L("Rifà le previsioni dei 30 giorni passati sui prezzi salvati.", "Makes the past 30 days' forecasts again on the saved prices.")
        }
        if check.running { return L("Verifica in corso: può volerci qualche secondo.", "Checking: it may take a few seconds.") }
        if let error = check.error { return Lf("Verifica non riuscita: {error}", "The check failed: {error}", ["error": "\(error)"]) }
        if empty {
            let n = ForecastCheck.minDays
            return Lf("Servono almeno {check_min_days} giorni di prezzi salvati.", "At least {check_min_days} days of saved prices are needed.", ["check_min_days": "\(n)"])
        }
        guard let r = check.report else {
            return L("Rifà le previsioni dei 30 giorni passati sui prezzi salvati.", "Makes the past 30 days' forecasts again on the saved prices.")
        }
        let age = check.at.map { " · " + Fmt.age(Int64($0.timeIntervalSince1970)) } ?? ""
        return Lf("{items} oggetti, {forecasts} previsioni", "{items} items, {forecasts} forecasts", ["items": "\(Fmt.int(r.items))", "forecasts": "\(Fmt.int(r.forecasts))"]) + age
    }

    /// Per horizon: the forecast against "the price stays" (its 95 %
    /// interval as the tooltip), the 80 % band's hold, the forecasts counted.
    private func checkTable(_ r: BacktestReport) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            ForEach(r.horizons.filter { $0.cells > 0 }, id: \.horizon) { h in
                GridRow {
                    Text(Self.horizonName(h.horizon, stepSecs: r.stepSecs)).fontWeight(.medium)
                    Text(h.forecastVsNaive.map { Self.againstStill($0) } ?? "—")
                        .foregroundStyle(Self.againstColor(h.forecastVsNaive))
                        .help(Self.interval(h) ?? "")
                    Text(Lf("dentro la banda dell'{pct}: {ratio}", "inside the {pct} band: {ratio}", ["pct": Fmt.percent(80, signed: false, digits: 0), "ratio": Fmt.ratio(h.coverage80)]))
                    Text(Lf("{cells} previsioni", "{cells} forecasts", ["cells": "\(Fmt.int(h.cells))"]))
                        .font(.acCaption).foregroundStyle(Color.muted).monospacedDigit()
                        .gridColumnAlignment(.trailing)
                }
            }
        }
        .font(.acCallout)
        .padding(.vertical, 2)
    }

    /// `Tra 3 giorni` (daily check) or `Tra 6 ore` (hourly).
    private static func horizonName(_ n: UInt32, stepSecs: Int64) -> String {
        if stepSecs >= 86_400 {
            return n == 1 ? L("Tra 1 giorno", "In 1 day") : Lf("Tra {steps} giorni", "In {steps} days", ["steps": "\(n)"])
        }
        return n == 1 ? L("Tra 1 ora", "In 1 hour") : Lf("Tra {steps} ore", "In {steps} hours", ["steps": "\(n)"])
    }

    /// The forecast's error against "the price stays", in words: `12 % più
    /// preciso di "il prezzo resta"` (summed errors over those of a price
    /// that stays: under 1 is better).
    private static func againstStill(_ ratio: Double) -> String {
        let pct = (abs(1 - ratio) * 100).rounded()
        guard pct.isFinite else { return "—" }
        if pct == 0 { return L("preciso come \u{201C}il prezzo resta\u{201D}", "as accurate as \u{201C}the price stays\u{201D}") }
        let n = Fmt.percent(pct, signed: false, digits: 0)
        return ratio < 1
            ? Lf("{n} più preciso di \u{201C}il prezzo resta\u{201D}", "{n} more accurate than \u{201C}the price stays\u{201D}", ["n": "\(n)"])
            : Lf("{n} meno preciso di \u{201C}il prezzo resta\u{201D}", "{n} less accurate than \u{201C}the price stays\u{201D}", ["n": "\(n)"])
    }

    private static func againstColor(_ ratio: Double?) -> Color {
        guard let ratio else { return .primary }
        return ratio < 1 ? .profit : (ratio > 1 ? .loss : .primary)
    }

    /// The 95 % interval of the accuracy, resampling the items.
    private static func interval(_ h: HorizonScoreInfo) -> String? {
        guard let low = h.forecastVsNaiveLow, let high = h.forecastVsNaiveHigh else { return nil }
        let from = Fmt.percent((1 - high) * 100, digits: 0), to = Fmt.percent((1 - low) * 100, digits: 0)
        return Lf("Intervallo al 95%, ricampionando gli oggetti: da {low} a {high} di precisione.", "95% interval, resampling the items: {low} to {high} accuracy.", ["low": "\(from)", "high": "\(to)"])
    }

    private func sourceHelper(_ source: String) -> String {
        switch source {
        case "umbral": return L("Nessuna chiave: prezzi orari e 90 giorni di storico.", "No key: hourly prices and 90 days of history.")
        case "blizzard": return L("Aste ufficiali della tua casa, ogni ora.", "Your house's official auctions, every hour.")
        default: return L("Umbral Market, più le vendite reali con Battle.net.", "Umbral Market, plus real sales with Battle.net.")
        }
    }

    /// This app's page in System Settings › Notifications.
    private func openNotificationSettings() {
        let page = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        let own = Bundle.main.bundleIdentifier.map { page + "?id=" + $0 } ?? page
        if let url = URL(string: own) { NSWorkspace.shared.open(url) }
    }

    private var nextRefreshText: String? {
        guard !model.demoMode, let next = model.nextRefreshAt else { return nil }
        return L("Prossimo ", "Next ") + Fmt.until(Int64(max(next, clock).timeIntervalSince1970)) + "."
    }

    /// How long data from Blizzard's API is kept.
    private static var blizzardKept: String {
        L("I dati ottenuti dall'API Blizzard vengono cancellati dopo 30 giorni, come richiesto dai termini di Blizzard.", "Data obtained from the Blizzard API is deleted after 30 days, as Blizzard's terms require.")
    }

    private var localDataText: String {
        L("Prezzi, personaggi e movimenti stanno in un database su questo Mac.", "Prices, characters and ledger entries are in a database on this Mac.") + "\n\n" + Self.blizzardKept
    }

    /// What leaves the computer and what does not.
    private var privacyText: String {
        (ShareResults.lines + [Self.blizzardKept]).joined(separator: "\n\n")
    }

    private func runMaintenance() async {
        guard let removed = await model.call({ try $0.maintenance() }) else { return }
        await model.reload()
        model.status = Lf("{removed} righe tolte.", "{removed} rows removed.", ["removed": "\(Fmt.int(removed))"])
    }

    // -------------------------------------------------------- Battle.net

    private var canLink: Bool { model.hasCredentials && !model.demoMode }

    @ViewBuilder
    private var battleNetTab: some View {
        SettingsGroup(L("Chiavi API", "API keys"), help: L(
            "Le credenziali sono tue e restano solo nel Portachiavi di questo Mac: non vengono mai scritte nel database, nei log o inviate altrove che a oauth.battle.net. Nessuna password Battle.net è richiesta.",
            "The credentials are yours and stay only in this Mac's Keychain: never written to the database or logs, never sent anywhere but oauth.battle.net. No Battle.net password is ever asked."
        )) {
            if model.hasCredentials {
                SettingRow(L("Credenziali", "Credentials")) {
                    StatusChip(tone: .ok, text: L("Salvate", "Saved"))
                    Button(L("Rimuovi…", "Remove…")) { confirming = .removeKeys }
                        .buttonStyle(DangerTextButtonStyle())
                }
            } else {
                SettingRow("Client", helper: L("Crealo una volta su develop.battle.net.", "Create it once at develop.battle.net.")) {
                    Button {
                        if let url = URL(string: "https://develop.battle.net/access/clients") { NSWorkspace.shared.open(url) }
                    } label: {
                        Label(L("Crea un client", "Create a client"), systemImage: "arrow.up.right.square")
                    }
                }
                SettingRow("Client ID") {
                    TextField("", text: $clientId, prompt: Text(verbatim: "Client ID"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 300)
                }
                SettingRow("Client Secret") {
                    SecureField("", text: $clientSecret, prompt: Text(verbatim: "Client Secret"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 300)
                }
                HStack {
                    Label(L("Solo nel Portachiavi di questo Mac.", "Only in this Mac's Keychain."), systemImage: "lock")
                        .font(.acCaption).foregroundStyle(Color.muted)
                    Spacer()
                    Button(L("Salva nel Portachiavi", "Save to Keychain")) { saveKeys() }
                        .buttonStyle(.borderedProminent)
                        .disabled(clientId.trimmingCharacters(in: .whitespaces).isEmpty || clientSecret.isEmpty)
                }
            }
        }
        SettingsGroup("Account", help: L(
            "Collega l'account per vedere subito tutti i tuoi personaggi, con livelli, professioni e ricette conosciute, anche quelli con cui non hai ancora giocato con l'addon. Oro, borse e aste arrivano dall'addon.",
            "Link your account to see all your characters right away, with levels, professions and known recipes, including those you have not played with the addon yet. Gold, bags and auctions come from the addon."
        ) + "\n\n" + L(
            "Il login avviene sul sito di Blizzard: l'app non vede mai la tua password. Riceve un permesso di sola lettura del profilo WoW, usato una volta per l'elenco dei personaggi e poi scartato; i profili si aggiornano in seguito con le tue credenziali API, ogni sei ore. I dati del profilo scadono dopo 30 giorni senza aggiornamento, come richiedono i termini Blizzard.",
            "You log in on Blizzard's site: the app never sees your password. It receives read-only access to your WoW profile, used once for the character list and then discarded; profiles then refresh with your API credentials every six hours. Profile data expires after 30 days without a refresh, as Blizzard's terms require."
        )) {
            SettingRow(L("Account Battle.net", "Battle.net account"), helper: linkReason ?? L("Tutti i personaggi, con livelli e ricette.", "All characters, with levels and recipes.")) {
                if model.linkingBattleNet {
                    ProgressView().controlSize(.small)
                    Text(L("In attesa del login nel browser…", "Waiting for the login in the browser…")).foregroundStyle(Color.muted)
                    Button(L("Annulla", "Cancel")) { model.cancelBattleNetLink() }
                } else {
                    if let at = profilesSyncedAt {
                        StatusChip(tone: .ok, text: Lf("Collegato · {age}", "Linked · {age}", ["age": "\(Fmt.age(at))"]))
                        Button(L("Ricollega", "Link again")) { Task { await model.linkBattleNet() } }
                            .disabled(!canLink)
                    } else {
                        StatusChip(tone: .off, text: L("Non collegato", "Not linked"))
                        if canLink {
                            Button(L("Collega", "Link")) { Task { await model.linkBattleNet() } }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Button(L("Collega", "Link")) {}
                                .disabled(true)
                        }
                    }
                }
            }
            SettingRow(L("Profili", "Profiles"), helper: linkReason ?? L("Si aggiornano da soli ogni 6 ore.", "They refresh by themselves every 6 hours.")) {
                Button(L("Aggiorna ora", "Refresh now")) { Task { await model.syncProfiles() } }
                    .disabled(!canLink || model.linkingBattleNet)
            }
            SettingRow(L("URL di reindirizzamento", "Redirect URL"), helper: L("Da aggiungere una volta ai Redirect URLs del client.", "Add it once to the client's Redirect URLs.")) {
                Text(battlenetRedirectUri()).font(.acSystem(size: 12, weight: .regular, design: .monospaced)).textSelection(.enabled)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(battlenetRedirectUri(), forType: .string)
                    model.status = L("Copiato.", "Copied.")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help(L("Copia", "Copy"))
            }
        }
    }

    /// Why linking is not possible now, in place of the row's helper.
    private var linkReason: String? {
        if !model.hasCredentials { return L("Salva prima le chiavi API.", "Save the API keys first.") }
        if model.demoMode { return demoReason }
        return nil
    }

    private func saveKeys() {
        if model.saveCredentials(id: clientId, secret: clientSecret) {
            clientId = ""
            clientSecret = ""
            model.status = L("Salvato.", "Saved.")
        }
    }

    // ---------------------------------------------------------- Notifiche

    @ViewBuilder
    private var notificationsTab: some View {
        if let s = model.settings {
            SettingsGroup(L("Su questo computer", "On this computer")) {
                // The switch alone would promise notifications macOS does not show.
                let refused = s.notifications && model.notificationsRefused
                SettingRow(L("Notifiche di sistema", "System notifications"),
                           helper: refused
                               ? L("macOS non le mostra: accendile per Azeroth Capital nelle Impostazioni di Sistema.", "macOS does not show them: turn them on for Azeroth Capital in System Settings.")
                               : L("Occasioni e soglie dei tuoi oggetti.", "Bargains and your item thresholds."),
                           caution: refused, wrap: refused) {
                    if refused {
                        Button(L("Impostazioni di Sistema…", "System Settings…")) { openNotificationSettings() }
                    }
                    Toggle("", isOn: binding(\.notifications, s.notifications))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                // Allowed in System Settings with this page open: seen here.
                .task {
                    while !Task.isCancelled {
                        model.lookAtNotifications()
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                    }
                }
            }
        }
        SettingsGroup(L("Telefono e Discord", "Phone and Discord"), help: L(
            "Le aste con qualcuno sotto di te, i tempi di ricarica pronti, le occasioni e le soglie dei tuoi oggetti arrivano anche sul telefono o su Discord, una volta sola per avviso. L'app li invia direttamente, senza server intermedi.",
            "Undercut auctions, ready cooldowns, bargains and your item thresholds also reach your phone or Discord, once per alert. The app sends them directly, with no server in between."
        ) + "\n\n" + L(
            "Gli indirizzi restano nel Portachiavi: chi conosce un webhook può scriverci. Per ntfy scegli un argomento lungo e difficile da indovinare, poi iscriviti dall'app ntfy sul telefono.",
            "The addresses stay in the Keychain: whoever knows a webhook can post to it. For ntfy pick a long, hard-to-guess topic, then subscribe from the ntfy app on your phone."
        )) {
            SettingRow("Discord webhook") {
                channelField($discordURL, prompt: "https://discord.com/api/webhooks/…")
            }
            SettingRow("ntfy", helper: L("Un argomento lungo e segreto.", "A long, secret topic."),
                       link: (title: L("Cos'è ntfy", "What is ntfy"), url: URL(string: "https://ntfy.sh")!)) {
                channelField($ntfyURL, prompt: "https://ntfy.sh/" + L("argomento-segreto", "secret-topic"))
            }
            HStack {
                if savedChannels > 0 {
                    Button(L("Rimuovi i canali…", "Remove channels…")) { confirming = .removeChannels }
                        .buttonStyle(DangerTextButtonStyle())
                }
                Spacer()
                Button(L("Salva nel Portachiavi", "Save to Keychain")) { saveChannels() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func channelField(_ text: Binding<String>, prompt: String) -> some View {
        HStack(spacing: 8) {
            SecureField("", text: text, prompt: Text(verbatim: prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 340)
            Button(L("Prova", "Test")) { Task { await model.testChannel(text.wrappedValue) } }
                .disabled(!notificationChannelValid(url: text.wrappedValue))
        }
    }

    private func saveChannels() {
        if model.saveChannels([discordURL, ntfyURL]) {
            savedChannels = ChannelStore.load().count
            model.status = L("Salvato.", "Saved.")
        }
    }

    // --------------------------------------------------------------- Info

    @ViewBuilder
    private var aboutTab: some View {
        SettingsGroup(L("Versione", "Version")) {
            SettingRow("Azeroth Capital") {
                Text(AppInfo.versionLine).foregroundStyle(Color.muted).textSelection(.enabled)
            }
            SettingRow(L("Aggiornamenti", "Updates"),
                       help: AppInfo.developerSigned ? L(
                           "L'app cerca una versione nuova all'avvio. «Scarica e apri» la scarica da GitHub, ne verifica l'impronta con l'elenco della versione e apre l'immagine disco: trascina l'app su Applicazioni per sostituire questa. L'app è firmata e autenticata da Apple, quindi macOS la apre senza altri passaggi. «Copia il comando» fa tutto dal Terminale. I tuoi dati restano.",
                           "The app looks for a new version at launch. “Download and open” downloads it from GitHub, checks its fingerprint against the release's list and opens the disk image: drag the app onto Applications to replace this one. The app is signed and notarized by Apple, so macOS opens it with no further step. “Copy the command” does it all from Terminal. Your data stays."
                       ) : L(
                           "L'app cerca una versione nuova all'avvio. «Copia il comando»: incollalo nel Terminale e il comando scarica la nuova versione da GitHub, ne verifica l'impronta con l'elenco della versione, sostituisce l'app e la riapre, senza avvisi di macOS. «Scarica e apri» apre invece l'immagine disco: trascina l'app su Applicazioni, ma macOS può rifiutarsi di aprirla perché l'app non è firmata da Apple. I tuoi dati restano.",
                           "The app looks for a new version at launch. “Copy the command”: paste it into Terminal and it downloads the new version from GitHub, checks its fingerprint against the release's list, replaces the app and opens it again, with no macOS warning. “Download and open” opens the disk image instead: drag the app onto Applications, but macOS may refuse to open it since the app is not signed by Apple. Your data stays."
                       ),
                       helper: L("Controllo automatico all'avvio.", "Checked automatically at launch.")) {
                updateControl
            }
            if let r = model.rollback {
                SettingRow(L("Versione precedente", "Previous version"),
                           help: L(
                               "Se una versione nuova non ti convince o non funziona, puoi tornare a quella di prima finché non arriva l'aggiornamento successivo. Se la versione nuova non finisce di avviarsi due volte di fila, l'app te lo propone da sola all'avvio.",
                               "If a new version does not suit you or does not work, you can go back to the one before until the next update. If the new version does not finish starting twice in a row, the app offers it by itself at launch."
                           ),
                           helper: rollbackData(r), wrap: true) {
                    if model.updating { ProgressView().controlSize(.small) }
                    Button(Lf("Torna alla {previous}", "Go back to {previous}", ["previous": r.previous])) { confirming = .goBack(r) }
                        .disabled(r.data == "impossible" || model.updating || model.demoMode)
                }
            }
            Disclosure(L("Build di prova", "Test builds"), isOpen: $showTestBuilds)
            if showTestBuilds {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        Text(AppInfo.testBuildCommand).font(.acCaption.monospaced()).textSelection(.enabled).lineLimit(2)
                        Spacer()
                        Button(L("Copia", "Copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(AppInfo.testBuildCommand, forType: .string)
                            model.status = L("Comando copiato: incollalo nel Terminale.", "Command copied: paste it into Terminal.")
                        }
                    }
                    Text(L(
                        "Per avere subito l'ultima build di prova (prima che diventi una versione), incolla questo comando nel Terminale: scarica l'ultima build verificata, sostituisce l'app, la firma su questo Mac e la riapre. I tuoi dati restano. Serve una volta GitHub CLI (brew install gh, poi gh auth login).",
                        "For the latest test build at once (before it becomes a version), paste this command into Terminal: it downloads the latest verified build, replaces the app, signs it on this Mac and reopens it. Your data stays. It needs GitHub CLI once (brew install gh, then gh auth login)."
                    ))
                    .font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        SettingsGroup(L("Feedback e community", "Feedback and community")) {
            SettingRow(L("Un problema o un'idea?", "A problem or an idea?"),
                       helper: L("La pagina si apre nel browser con la versione dell'app già scritta; il messaggio arriva sul Discord del progetto.",
                                 "The page opens in your browser with the app's version filled in; the message reaches the project's Discord.")) {
                Button(L("Invia feedback…", "Send feedback…")) { NSWorkspace.shared.open(AppInfo.feedbackURL) }
            }
            SettingRow("Discord", helper: L("Le novità di ogni versione, aiuto e idee.", "News of each version, help and ideas.")) {
                Link(L("Entra nel Discord", "Join the Discord"), destination: AppInfo.discordURL)
            }
        }
        SettingsGroup("Privacy") {
            SettingRow(ShareResults.title, help: privacyText) {
                Button(L("Impostazioni › Dati", "Settings › Data")) { tab = SettingsTab.data }.buttonStyle(GoldLink())
            }
        }
        SettingsGroup(L("Note legali e fonti", "Legal and sources")) {
            VStack(alignment: .leading, spacing: 1) {
                Link(destination: URL(string: "https://umbralmarket.com/forever")!) {
                    HStack(spacing: 3) {
                        Text(verbatim: "Data by Umbral Market")
                        Image(systemName: "arrow.up.right").font(.acCaption)
                    }
                }
                Text(L("Volumi di vendita stimati: TradeSkillMaster (tramite Umbral Market).", "Estimated sales volumes: TradeSkillMaster (through Umbral Market)."))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
            VStack(alignment: .leading, spacing: 1) {
                Link(destination: URL(string: "https://auctionhouse.tk.gg")!) {
                    HStack(spacing: 3) {
                        Text(verbatim: "auctionhouse.tk.gg")
                        Image(systemName: "arrow.up.right").font(.acCaption)
                    }
                }
                Text(L("Vendite e prezzi orari per casa: auctionhouse.tk.gg (dati derivati dall'API di Blizzard). Progetto amatoriale, non affiliato a Blizzard.",
                       "Sales and hourly prices per house: auctionhouse.tk.gg (data derived from Blizzard's API). A hobby project, not affiliated with Blizzard."))
                    .font(.acCaption).foregroundStyle(Color.muted)
            }
            WorldSourceRow()
            SettingRow(L("Nessuna automazione", "No automation"),
                       helper: L("Ogni acquisto, vendita o annullamento dell'addon parte da un tuo clic o da un tuo tasto.", "Every purchase, post or cancellation by the addon starts from your click or key press.")) {
                EmptyView()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Blizzard").font(.acSystem(size: 13, weight: .medium))
                Text(L(
                    "Azeroth Capital è un progetto indipendente, non affiliato né approvato da Blizzard Entertainment. World of Warcraft è un marchio di Blizzard Entertainment, Inc.",
                    "Azeroth Capital is an independent project, not affiliated with or endorsed by Blizzard Entertainment. World of Warcraft is a trademark of Blizzard Entertainment, Inc."
                ))
                .font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            // The Mac app draws its icons with the system's symbols: only the
            // typeface needs a licence line.
            SettingRow(L("Licenze", "Licences"), helper: L("Carattere Cinzel: SIL Open Font License.", "Cinzel typeface: SIL Open Font License.")) {
                EmptyView()
            }
        }
    }

    /// The update row by state: not checked, latest, or a newer version.
    @ViewBuilder
    private var updateControl: some View {
        if let u = model.update {
            StatusChip(tone: .gold, text: Lf("Disponibile la {latest}", "Version {latest} available", ["latest": "\(u.latest)"]))
            if let page = URL(string: u.page) { Link(L("Novità", "What's new"), destination: page) }
            if model.updating { ProgressView().controlSize(.small) }
            // Signed and notarized, the disk image opens without a warning:
            // it is the way; otherwise the Terminal command is.
            if AppInfo.developerSigned {
                Button(L("Copia il comando", "Copy the command")) { copyUpdateCommand() }
                Button(L("Scarica e apri", "Download and open")) { Task { await model.installUpdate() } }
                    .disabled(model.updating)
                    .buttonStyle(.borderedProminent)
            } else {
                Button(L("Scarica e apri", "Download and open")) { Task { await model.installUpdate() } }
                    .disabled(model.updating)
                Button(L("Copia il comando", "Copy the command")) { copyUpdateCommand() }
                    .buttonStyle(.borderedProminent)
            }
        } else if latestChecked {
            StatusChip(tone: .ok, text: L("Ultima versione", "Latest version"))
            Button(L("Ricontrolla", "Check again")) { Task { await checkForUpdate() } }
                .buttonStyle(GoldLink())
                .disabled(checkingUpdate)
        } else {
            if checkingUpdate { ProgressView().controlSize(.small) }
            Button(L("Cerca aggiornamenti", "Check for updates")) { Task { await checkForUpdate() } }
                .disabled(checkingUpdate)
        }
    }

    private func copyUpdateCommand() {
        AppInfo.copyUpdateCommand()
        model.status = L("Comando copiato: incollalo nel Terminale.", "Command copied: paste it into Terminal.")
    }

    /// What going back does to the data, in a sentence.
    private func rollbackData(_ r: RollbackInfo) -> String {
        switch r.data {
        case "restore":
            return Lf("I tuoi dati tornano alla copia del {date}, presa prima che questa versione li aggiornasse; quelli di adesso restano in una copia a parte.",
                      "Your data goes back to the copy of {date}, taken before this version updated it; the data now stays in a copy of its own.", ["date": Fmt.date(r.copyAt)])
        case "impossible":
            return Lf("La versione {previous} non sa leggere i tuoi dati come sono ora e non resta una copia che sappia leggere: non si può tornare indietro.",
                      "Version {previous} cannot read your data as it is now and no copy it can read is left: going back is not possible.", ["previous": r.previous])
        default:
            return L("I tuoi dati restano come sono.", "Your data stays as it is.")
        }
    }

    private func checkForUpdate() async {
        checkingUpdate = true
        let found = await model.checkUpdate(quiet: false)
        checkingUpdate = false
        latestChecked = found != nil && model.update == nil
    }

    // ------------------------------------------------------ confirmations

    private var confirmTitle: String {
        if case .some(.removeChannels) = confirming {
            return L("Rimuovere i canali di notifica?", "Remove the notification channels?")
        }
        if case .some(.restore(let b)) = confirming {
            let when = Fmt.date(b.at)
            return Lf("Ripristinare la copia del {date}?", "Restore the copy of {date}?", ["date": when])
        }
        if case .some(.goBack(let r)) = confirming {
            return Lf("Tornare alla versione {previous}?", "Go back to version {previous}?", ["previous": r.previous])
        }
        return L("Rimuovere le chiavi Battle.net?", "Remove the Battle.net keys?")
    }

    private func confirmMessage(_ c: Confirmation) -> String {
        switch c {
        case .removeKeys:
            return L("Prezzi Blizzard, vendite reali e profili smettono di aggiornarsi. Puoi salvarle di nuovo quando vuoi.",
                     "Blizzard prices, real sales and profiles stop refreshing. You can save them again at any time.")
        case .removeChannels:
            return L("Discord e ntfy non riceveranno più avvisi.", "Discord and ntfy will no longer receive alerts.")
        case .restore:
            return L("I dati di adesso vengono sostituiti da quelli della copia e l'app riapre il database. I dati di adesso restano in una copia a parte, da ripristinare se cambi idea.",
                     "The data now is replaced by the copy's and the app opens the database again. The data now stays in a copy of its own, to restore if you change your mind.")
        case .goBack(let r):
            let source = r.kept
                ? L("La sua immagine disco è conservata su questo Mac.", "Its disk image is kept on this Mac.")
                : L("La sua immagine disco viene scaricata da GitHub e verificata con l'elenco della sua versione.", "Its disk image is downloaded from GitHub and checked against its release's list.")
            return L("L'immagine disco della versione precedente si apre e questa versione si chiude: trascina l'app su Applicazioni e scegli Sostituisci.",
                     "The previous version's disk image opens and this version quits: drag the app onto Applications and choose Replace.") + " " + source + " " + rollbackData(r)
        }
    }

    private func perform(_ c: Confirmation) {
        switch c {
        case .removeKeys:
            model.deleteCredentials()
        case .removeChannels:
            if model.saveChannels([]) {
                discordURL = ""
                ntfyURL = ""
                savedChannels = 0
                model.status = L("Canali rimossi.", "Channels removed.")
            }
        case .restore(let b):
            Task {
                await model.restoreBackup(b.name)
                backups = await model.quietCall { $0.backups() } ?? []
            }
        case .goBack:
            Task { await model.goBackToPrevious() }
        }
    }
}
