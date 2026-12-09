import AppKit
import SwiftUI
import CapitalCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var draft: AppSettings?
    @State private var clientId = ""
    @State private var clientSecret = ""
    @State private var stats: [TableCount] = []
    @State private var discordURL = ""
    @State private var ntfyURL = ""
    @State private var channelsSaved = false
    @State private var diagnostics: AddonDiagnosticsInfo?
    @State private var updateChecked: String?
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        Form {
            if let binding = Binding($draft) {
                marketSection(binding)
                sourceSection(binding)
                accountSection
                gameSection
                notificationsSection
                strategySection(binding)
                scoreSection(binding)
                feesSection(binding)
                appSection(binding)
            }
            dataSection
            updateSection
            legalSection
        }
        .formStyle(.grouped)
        .task(id: model.revision) {
            if draft == nil {
                draft = model.settings
                let urls = ChannelStore.load()
                discordURL = urls.first(where: { $0.contains("discord") }) ?? ""
                ntfyURL = urls.first(where: { $0.contains("ntfy.sh") }) ?? ""
            }
            stats = await model.call { try $0.databaseStats() } ?? []
            diagnostics = await model.call { try $0.addonDiagnostics() } ?? nil
        }
    }

    // ------------------------------------------------------------ sections

    private func marketSection(_ s: Binding<AppSettings>) -> some View {
        Section(L("Mercato", "Market")) {
            Picker(L("Regione", "Region"), selection: s.region) {
                Text("Europa (EU)").tag("eu")
                Text("Americhe (US)").tag("us")
                Text("Korea (KR)").tag("kr")
                Text("Taiwan (TW)").tag("tw")
            }
            Picker("Ruleset", selection: s.ruleset) {
                Text("Normal").tag("normal")
                Text("PvP").tag("pvp")
                Text("RP").tag("rp")
                Text("RP-PvP").tag("rp-pvp")
            }
            Picker(L("Casa d'aste", "Auction house"), selection: s.house) {
                Text(L("Alleanza", "Alliance")).tag("alliance")
                Text(L("Orda", "Horde")).tag("horde")
                Text(L("Blackwater (neutrale)", "Blackwater (neutral)")).tag("neutral")
            }
            saveButton
        }
    }

    private func sourceSection(_ s: Binding<AppSettings>) -> some View {
        Section(L("Fonte dei prezzi", "Price source")) {
            Picker(L("Fonte", "Source"), selection: s.source) {
                Text(L("Automatica (Umbral Market: volumi e storico subito)", "Automatic (Umbral Market: volumes and history at once)")).tag("auto")
                Text("Blizzard API").tag("blizzard")
                Text("Umbral Market").tag("umbral")
            }
            Text(L(
                "Umbral Market non richiede chiavi: prezzi orari, volumi di vendita stimati (TradeSkillMaster), variazioni e 90 giorni di storico. Con le credenziali Battle.net l'app collega l'account e scansiona ogni ora anche le aste ufficiali della tua casa: confrontando una scansione con la precedente ricava le vendite reali, che dopo 6 ore si affiancano alle stime TSM e dopo 3 giorni le sostituiscono. Scegliendo Blizzard API anche i prezzi arrivano dalle aste ufficiali.",
                "Umbral Market needs no key: hourly prices, estimated sales volumes (TradeSkillMaster), changes and 90 days of history. With Battle.net credentials the app links the account and also scans your house's official auctions every hour: comparing each scan with the previous one it derives real sales, which join the TSM estimates after 6 hours and replace them after 3 days. With Blizzard API the prices come from the official auctions too."
            ))
            .font(.caption).foregroundStyle(.secondary)
            if model.hasCredentials {
                HStack {
                    Label(L("Credenziali Battle.net nel Portachiavi", "Battle.net credentials in the Keychain"), systemImage: "key.fill").foregroundStyle(Color.profit)
                    Spacer()
                    Button(L("Rimuovi", "Remove"), role: .destructive) { model.deleteCredentials() }
                }
            } else {
                TextField("Client ID", text: $clientId)
                SecureField("Client Secret", text: $clientSecret)
                HStack {
                    Link(L("Crea un client su develop.battle.net", "Create a client at develop.battle.net"), destination: URL(string: "https://develop.battle.net/access/clients")!)
                    Spacer()
                    Button(L("Salva nel Portachiavi", "Save to Keychain")) {
                        if model.saveCredentials(id: clientId, secret: clientSecret) {
                            clientId = ""
                            clientSecret = ""
                        }
                    }
                    .disabled(clientId.isEmpty || clientSecret.isEmpty)
                }
                Text(L(
                    "Le credenziali sono tue e restano solo nel Portachiavi di questo Mac: non vengono mai scritte nel database, nei log o inviate altrove che a oauth.battle.net. Nessuna password Battle.net è richiesta.",
                    "The credentials are yours and stay only in this Mac's Keychain: never written to the database or logs, never sent anywhere but oauth.battle.net. No Battle.net password is ever asked."
                ))
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var accountSection: some View {
        Section(L("Account Battle.net", "Battle.net account")) {
            Text(L(
                "Collega l'account per vedere subito tutti i tuoi personaggi, con livelli, professioni e ricette conosciute, anche quelli con cui non hai ancora giocato con l'addon. Oro, borse e aste arrivano dall'addon.",
                "Link your account to see all your characters right away, with levels, professions and known recipes, including those you have not played with the addon yet. Gold, bags and auctions come from the addon."
            ))
            .font(.caption).foregroundStyle(.secondary)
            LabeledContent(L("URL di reindirizzamento", "Redirect URL")) {
                HStack {
                    Text(battlenetRedirectUri()).font(.callout.monospaced()).textSelection(.enabled)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(battlenetRedirectUri(), forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless)
                    .help(L("Copia", "Copy"))
                }
            }
            Text(L(
                "Una sola volta: aggiungi questo URL tra i \"Redirect URLs\" del tuo client su develop.battle.net.",
                "Once: add this URL to the \"Redirect URLs\" of your client at develop.battle.net."
            ))
            .font(.caption).foregroundStyle(.secondary)
            HStack {
                if model.linkingBattleNet {
                    ProgressView().controlSize(.small)
                    Text(L("In attesa del login nel browser…", "Waiting for the login in the browser…")).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Annulla", "Cancel")) { model.cancelBattleNetLink() }
                } else {
                    Button(L("Collega account Battle.net", "Link Battle.net account")) { Task { await model.linkBattleNet() } }
                        .disabled(!model.hasCredentials || model.demoMode)
                    Button(L("Aggiorna profili", "Refresh profiles")) { Task { await model.syncProfiles() } }
                        .disabled(!model.hasCredentials || model.demoMode)
                }
            }
            Text(L(
                "Il login avviene sul sito di Blizzard: l'app non vede mai la tua password. Riceve un permesso di sola lettura del profilo WoW, usato una volta per l'elenco dei personaggi e poi scartato; i profili si aggiornano in seguito con le tue credenziali API, ogni sei ore. I dati del profilo scadono dopo 30 giorni senza aggiornamento, come richiedono i termini Blizzard.",
                "You log in on Blizzard's site: the app never sees your password. It receives read-only access to your WoW profile, used once for the character list and then discarded; profiles then refresh with your API credentials every six hours. Profile data expires after 30 days without a refresh, as Blizzard's terms require."
            ))
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var notificationsSection: some View {
        Section(L("Notifiche fuori dall'app", "Notifications outside the app")) {
            Text(L(
                "Le aste superate, i cooldown pronti, le occasioni e le soglie dei tuoi oggetti arrivano anche sul telefono o su Discord, una volta sola per avviso. L'app li invia direttamente, senza server intermedi.",
                "Undercut auctions, ready cooldowns, bargains and your item thresholds also reach your phone or Discord, once per alert. The app sends them directly, with no server in between."
            ))
            .font(.caption).foregroundStyle(.secondary)
            channelField("Discord webhook", text: $discordURL, prompt: "https://discord.com/api/webhooks/…")
            channelField("ntfy", text: $ntfyURL, prompt: "https://ntfy.sh/" + L("argomento-segreto", "secret-topic"))
            HStack {
                Button(L("Salva nel Portachiavi", "Save to Keychain")) {
                    channelsSaved = model.saveChannels([discordURL, ntfyURL])
                }
                if channelsSaved { Label(L("Salvato", "Saved"), systemImage: "checkmark").foregroundStyle(Color.profit) }
                Spacer()
                Link(L("Cos'è ntfy", "What is ntfy"), destination: URL(string: "https://ntfy.sh")!)
            }
            Text(L(
                "Gli indirizzi restano nel Portachiavi: chi conosce un webhook può scriverci. Per ntfy scegli un argomento lungo e difficile da indovinare, poi iscriviti dall'app ntfy sul telefono.",
                "The addresses stay in the Keychain: whoever knows a webhook can post to it. For ntfy pick a long, hard-to-guess topic, then subscribe from the ntfy app on your phone."
            ))
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func channelField(_ title: String, text: Binding<String>, prompt: String) -> some View {
        HStack {
            SecureField(title, text: text, prompt: Text(prompt))
            Button(L("Prova", "Test")) { Task { await model.testChannel(text.wrappedValue) } }
                .disabled(!notificationChannelValid(url: text.wrappedValue))
        }
    }

    private var gameSection: some View {
        Section("World of Warcraft") {
            HStack {
                VStack(alignment: .leading) {
                    Text(L("Cartella _forever_", "_forever_ folder"))
                    Text(model.wowFolder?.path ?? L("non scelta", "not chosen")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Scegli…", "Choose…")) { model.chooseGameFolder() }
            }
            if model.wowFolder != nil {
                LabeledContent(L("Addon", "Addon")) {
                    Text(addonStatusText).foregroundStyle(model.addonStatus == "current" ? Color.profit : Color.caution)
                }
            }
            Toggle(isOn: $model.autoSync) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Sincronizza automaticamente col gioco", "Sync with the game automatically"))
                    Text(syncDetail).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(L("Installa / aggiorna l'addon", "Install / update the addon")) { Task { await model.installAddon() } }
                Button(L("Importa ora", "Import now")) { Task { await model.importFromGame() } }
                Button(L("Esporta ora", "Export now")) { Task { await model.exportAddonData() } }
            }
            addonHealth
            Text(L(
                "L'addon registra i tuoi dati in gioco; il client li scrive su disco al logout o con /reload. Con la sincronizzazione automatica l'app li importa appena il gioco li salva e prepara Data/AppData.lua nella cartella dell'addon (prezzi nei tooltip, lista della spesa, vendite, craft e percorsi), anche dopo ogni aggiornamento del mercato: in gioco basta /reload. L'addon si aggiorna da solo quando aggiorni l'app. L'app non scrive mai i SavedVariables.",
                "The addon records your data in game; the client writes it to disk at logout or /reload. With automatic sync the app imports it as soon as the game saves it and prepares Data/AppData.lua in the addon folder (tooltip prices, shopping list, posts, crafts and routes), also after every market refresh: in game, /reload is enough. The addon updates itself when you update the app. The app never writes SavedVariables."
            ))
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func strategySection(_ s: Binding<AppSettings>) -> some View {
        Section(L("Strategia", "Strategy")) {
            Picker(L("Prezzo di vendita", "Sale price"), selection: s.sellStrategy) {
                Text(L("Prudente (min tra sottoquota e mercato)", "Conservative (min of undercut and market)")).tag("conservative")
                Text(L("Sottoquota il minimo", "Undercut the minimum")).tag("undercut_min")
                Text(L("Valore di mercato", "Market value")).tag("market_value")
            }
            Picker(L("Durata delle aste", "Listing duration"), selection: s.listingDuration) {
                Text("2 h").tag("short")
                Text("8 h").tag("medium")
                Text("24 h").tag("long")
            }
            slider(L("Quota del volume giornaliero", "Share of daily volume"), s.marketShare, 0.02...0.5)
            slider(L("Riserva di oro mai spesa", "Gold reserve never spent"), s.plannerReserve, 0...0.8)
            slider(L("Sconto minimo per un'occasione", "Minimum bargain discount"), s.flipMinDiscount, 0.05...0.6)
            Stepper(L("Craft massimi per ricetta: \(s.wrappedValue.plannerMaxCrafts)", "Max crafts per recipe: \(s.wrappedValue.plannerMaxCrafts)"), value: s.plannerMaxCrafts, in: 1...500)
            saveButton
        }
    }

    /// What the score of a trade between houses is made of.
    private func scoreSection(_ s: Binding<AppSettings>) -> some View {
        Section(L("Punteggio delle operazioni tra mercati", "Score of the trades between markets")) {
            slider(L("Margine", "Margin"), s.scoreMargin, 0...1)
            slider(L("Resa al giorno", "Return a day"), s.scoreDailyReturn, 0...1)
            slider(L("Liquidità", "Liquidity"), s.scoreLiquidity, 0...1)
            slider(L("Affidabilità dei dati", "Data confidence"), s.scoreConfidence, 0...1)
            slider(L("Tempo di vendita", "Time to sell"), s.scoreTime, 0...1)
            slider(L("Stabilità del prezzo", "Price stability"), s.scoreStability, 0...1)
            slider(L("Spazio nel mercato", "Room in the market"), s.scoreRoom, 0...1)
            Text(L(
                "Sono proporzioni: il punteggio le riporta a 100 in tutto, quindi conta quanto pesa una voce rispetto alle altre. Tutte a zero: i valori predefiniti (20, 20, 20, 15, 10, 5, 10).",
                "They are proportions: the score brings them to 100 in all, so what counts is how much one weighs against the others. All at zero: the defaults (20, 20, 20, 15, 10, 5, 10)."
            ))
            .font(.caption).foregroundStyle(.secondary)
            saveButton
        }
    }

    private func feesSection(_ s: Binding<AppSettings>) -> some View {
        Section(L("Commissioni d'asta", "Auction fees")) {
            Stepper(L("Taglio fazione: \(Fmt.percent(Double(s.wrappedValue.factionCutBps) / 100, signed: false))", "Faction cut: \(Fmt.percent(Double(s.wrappedValue.factionCutBps) / 100, signed: false))"),
                    value: s.factionCutBps, in: 0...5_000, step: 50)
            Stepper(L("Taglio Blackwater: \(Fmt.percent(Double(s.wrappedValue.neutralCutBps) / 100, signed: false))", "Blackwater cut: \(Fmt.percent(Double(s.wrappedValue.neutralCutBps) / 100, signed: false))"),
                    value: s.neutralCutBps, in: 0...5_000, step: 50)
            Text(L(
                "Valori dal client di Forever: 5% sulle case di fazione, 15% a Blackwater; deposito 5/20/60% del prezzo del mercante per 2/8/24 ore. Correggili se Blizzard li cambia.",
                "Values from the Forever client: 5% on faction houses, 15% at Blackwater; deposit 5/20/60% of the vendor price for 2/8/24 hours. Correct them if Blizzard changes them."
            ))
            .font(.caption).foregroundStyle(.secondary)
            saveButton
        }
    }

    private func appSection(_ s: Binding<AppSettings>) -> some View {
        Section(L("App", "App")) {
            Picker(L("Lingua", "Language"), selection: s.language) {
                Text("Italiano").tag("it")
                Text("English").tag("en")
            }
            Picker(L("Aspetto", "Appearance"), selection: $appearance) {
                Text(L("Scuro", "Dark")).tag("dark")
                Text(L("Chiaro", "Light")).tag("light")
                Text(L("Sistema", "System")).tag("system")
            }
            Stepper(L("Aggiorna ogni \(s.wrappedValue.refreshIntervalMinutes) minuti", "Refresh every \(s.wrappedValue.refreshIntervalMinutes) minutes"),
                    value: s.refreshIntervalMinutes, in: 15...1_440, step: 15)
            Stepper(L("Conserva \(s.wrappedValue.historyDays) giorni di storico", "Keep \(s.wrappedValue.historyDays) days of history"),
                    value: s.historyDays, in: 7...400, step: 1)
            if s.wrappedValue.historyDays > 30 {
                Text(L(
                    "Oltre 30 giorni: i dati di mercato derivano dall'API Blizzard, i cui termini ne limitano la conservazione a 30 giorni. Lascia 30 se distribuisci l'app.",
                    "Beyond 30 days: market data derives from the Blizzard API, whose terms limit retention to 30 days. Keep 30 if you distribute the app."
                ))
                .font(.caption).foregroundStyle(.orange)
            }
            Toggle(L("Notifiche per occasioni e soglie", "Notifications for bargains and thresholds"), isOn: s.notifications)
            Toggle(L("Modalità demo (dati fittizi)", "Demo mode (fictional data)"), isOn: Binding(get: { model.demoMode }, set: { on in Task { await model.setDemo(on) } }))
            saveButton
        }
    }

    private var dataSection: some View {
        Section(L("Dati locali", "Local data")) {
            ForEach(stats, id: \.table) { t in
                HStack { Text(t.table).font(.callout.monospaced()); Spacer(); Text("\(t.rows)").monospacedDigit().foregroundStyle(.secondary) }
            }
            HStack {
                Button(L("Manutenzione", "Maintenance")) { Task { _ = await model.call { try $0.maintenance() }; await model.reload() } }
                Button(L("Mostra nel Finder", "Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([AppModel.databaseURL(demo: model.demoMode)])
                }
            }
            Text(L(
                "Tutto resta su questo Mac. Nessuna telemetria. I dati ottenuti dall'API Blizzard vengono cancellati dopo 30 giorni, come richiesto dai termini di Blizzard.",
                "Everything stays on this Mac. No telemetry. Data obtained from the Blizzard API is deleted after 30 days, as Blizzard's terms require."
            ))
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// What `/ac selftest` found and the errors the addon caught, with a Copy
    /// button: what to send when something does not work in game.
    @ViewBuilder
    private var addonHealth: some View {
        if let d = diagnostics, d.total > 0 || !d.errors.isEmpty {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Autodiagnosi \(Fmt.age(d.selftestAt)), addon \(d.addonBuild ?? "?").", "Self-test \(Fmt.age(d.selftestAt)), addon \(d.addonBuild ?? "?")."))
                        .font(.caption).foregroundStyle(.secondary)
                    if let built = AppInfo.addonBuild, d.addonBuild != built {
                        Text(L("Rapporto di un addon precedente (questa app porta il \(built)): in gioco /reload, o chiudi e riapri il gioco se l'avviso in alto lo chiede.",
                               "Report from an earlier addon (this app ships \(built)): /reload in game, or restart the game if the banner above says so."))
                            .font(.caption).foregroundStyle(Color.caution)
                    }
                    ForEach(Array(d.checks.enumerated()), id: \.offset) { _, c in
                        Label {
                            Text(c.name + (c.detail.map { " — \($0)" } ?? "")).font(.caption)
                        } icon: {
                            Image(systemName: c.ok ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(c.ok ? Color.profit : Color.loss)
                        }
                    }
                    ForEach(d.notes, id: \.self) { Text("· " + $0).font(.caption.monospaced()).foregroundStyle(.secondary) }
                    ForEach(Array(d.errors.enumerated()), id: \.offset) { _, e in
                        Text(verbatim: "\(Fmt.age(e.at)) ×\(e.count): \(e.message)").font(.caption.monospaced()).foregroundStyle(Color.loss).textSelection(.enabled)
                    }
                    Button(L("Copia il rapporto", "Copy the report")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(diagnosticsReport(d), forType: .string)
                        model.status = L("Rapporto dell'addon copiato.", "Addon report copied.")
                    }
                }
            } label: {
                LabeledContent(L("Stato dell'addon", "Addon health")) {
                    Text(L("\(d.passed) su \(d.total) a posto", "\(d.passed) of \(d.total) fine") + (d.errors.isEmpty ? "" : L(" · \(d.errors.count) errori", " · \(d.errors.count) errors")))
                        .foregroundStyle(d.passed == d.total && d.errors.isEmpty ? Color.profit : Color.caution)
                }
            }
        } else if model.wowFolder != nil {
            Text(L("L'addon fa l'autodiagnosi a ogni login: il rapporto arriva qui al primo /reload o logout.", "The addon runs its self-test at each login: the report arrives here at the first /reload or logout."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func diagnosticsReport(_ d: AddonDiagnosticsInfo) -> String {
        let at = d.selftestAt.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(date: .abbreviated, time: .shortened) } ?? "?"
        var lines = ["Azeroth Capital \(AppInfo.versionLine)", "addon \(d.addonBuild ?? "?") · self-test \(at) · \(d.passed)/\(d.total)"]
        if let built = AppInfo.addonBuild, d.addonBuild != built { lines.append("warning: report from an earlier addon, this app ships \(built)") }
        lines += d.checks.map { "\($0.ok ? "OK" : "KO") \($0.name)\($0.detail.map { " — \($0)" } ?? "")" }
        lines += d.notes.map { "note: \($0)" }
        lines += d.errors.map { "error ×\($0.count): \($0.message)" }
        return lines.joined(separator: "\n")
    }

    private var addonStatusText: String {
        switch model.addonStatus {
        case "current": return L("installato e aggiornato", "installed and up to date")
        case "outdated": return L("da aggiornare", "out of date")
        case "missing": return L("non installato: premi Installa", "not installed: press Install")
        default: return L("da controllare", "not checked yet")
        }
    }

    private var syncDetail: String {
        guard model.wowFolder != nil else { return L("Scegli prima la cartella _forever_.", "Choose the _forever_ folder first.") }
        guard let last = model.lastGameSync else { return L("In attesa del primo salvataggio del gioco (logout o /reload).", "Waiting for the game's first save (logout or /reload).") }
        return L("Ultimo salvataggio del gioco importato: \(last.formatted(date: .abbreviated, time: .shortened)).", "Last game save imported: \(last.formatted(date: .abbreviated, time: .shortened)).")
    }

    private var updateSection: some View {
        Section(L("Versione e aggiornamenti", "Version and updates")) {
            LabeledContent(L("Versione", "Version"), value: AppInfo.versionLine)
            HStack {
                Button(L("Cerca aggiornamenti", "Check for updates")) {
                    Task {
                        let found = await model.checkUpdate(quiet: false)
                        updateChecked = found.map { $0.newer ? nil : L("È l'ultima versione.", "This is the latest version.") } ?? nil
                    }
                }
                if let u = model.update {
                    Text(L("Disponibile la \(u.latest).", "Version \(u.latest) is available.")).foregroundStyle(Color.gold)
                    if let page = URL(string: u.page) { Link(L("Novità", "What's new"), destination: page) }
                    Button(L("Scarica e apri", "Download and open")) { Task { await model.installUpdate() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.updating)
                    if model.updating { ProgressView().controlSize(.small) }
                } else if let note = updateChecked {
                    Text(note).foregroundStyle(Color.profit)
                }
            }
            Text(L(
                "L'app cerca una versione nuova all'avvio. «Scarica e apri» scarica l'immagine disco della nuova versione da GitHub, ne verifica l'impronta con l'elenco della versione e la apre: trascina l'app su Applicazioni per sostituire questa. I tuoi dati restano.",
                "The app looks for a new version at launch. “Download and open” downloads the new version's disk image from GitHub, checks its fingerprint against the release's list and opens it: drag the app onto Applications to replace this one. Your data stays."
            ))
            .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(AppInfo.updateCommand).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2)
                Spacer()
                Button(L("Copia", "Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AppInfo.updateCommand, forType: .string)
                    model.status = L("Comando copiato: incollalo nel Terminale.", "Command copied: paste it into Terminal.")
                }
            }
            Text(L(
                "Per avere subito l'ultima build di prova (prima che diventi una versione), incolla questo comando nel Terminale: scarica l'ultima build verificata, sostituisce l'app, la firma su questo Mac e la riapre. I tuoi dati restano. Serve una volta GitHub CLI (brew install gh, poi gh auth login).",
                "For the latest test build at once (before it becomes a version), paste this command into Terminal: it downloads the latest verified build, replaces the app, signs it on this Mac and reopens it. Your data stays. It needs GitHub CLI once (brew install gh, then gh auth login)."
            ))
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var legalSection: some View {
        Section(L("Note legali e fonti", "Legal and sources")) {
            Text(L(
                "Azeroth Capital è un progetto indipendente, non affiliato né approvato da Blizzard Entertainment. World of Warcraft è un marchio di Blizzard Entertainment, Inc.",
                "Azeroth Capital is an independent project, not affiliated with or endorsed by Blizzard Entertainment. World of Warcraft is a trademark of Blizzard Entertainment, Inc."
            ))
            .font(.caption)
            Link("Data by Umbral Market", destination: URL(string: "https://umbralmarket.com/forever")!).font(.caption)
            Text(L("Volumi di vendita stimati: TradeSkillMaster (tramite Umbral Market).", "Estimated sales volumes: TradeSkillMaster (through Umbral Market)."))
                .font(.caption).foregroundStyle(.secondary)
            Text(L("Nessuna automazione: l'addon prepara acquisti, vendite e annullamenti, ma ognuno parte solo da un tuo clic, un'azione per clic.", "No automation: the addon prepares purchases, posts and cancellations, but each one starts only from your click, one action per click."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // ------------------------------------------------------------- helpers

    private var saveButton: some View {
        HStack {
            Spacer()
            Button(L("Applica", "Apply")) {
                guard let d = draft else { return }
                Task {
                    await model.save(d)
                    draft = model.settings
                    await model.refresh(force: false)
                }
            }
            .disabled(draft == model.settings)
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: range)
            Text(Fmt.ratio(value.wrappedValue)).monospacedDigit().frame(width: 50, alignment: .trailing)
        }
    }
}
