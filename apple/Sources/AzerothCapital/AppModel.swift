import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import CapitalCore

/// Runs engine calls off the main thread. The engine is thread-safe;
/// every call is synchronous and may touch the network or the disk.
final class EngineClient: @unchecked Sendable {
    let engine: AzerothEngine
    let databaseURL: URL
    /// Work the app starts by itself (its timers: the game every ten
    /// seconds, prices on their interval; the refresh at launch and the
    /// first look at the game) runs at utility priority, so an import after
    /// a logout or a price refresh never competes with the game; work a
    /// click starts stays user-initiated. What fails in the app's own work
    /// is said in the status line, never in a dialog (`AppModel.report`).
    @TaskLocal static var background: Bool = false
    private let queue = DispatchQueue(label: "com.natsume911.AzerothCapital.engine", qos: .utility, attributes: .concurrent)

    init(databaseURL: URL) throws {
        self.databaseURL = databaseURL
        try FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The engine's `auto` speaks the language the app reads from the
        // system (it cannot read the preferred languages itself).
        setSystemLanguage(code: Lang.system)
        Self.tellClock()
        engine = try AzerothEngine.open(databasePath: databaseURL.path)
    }

    /// The computer's time zone, for the hours the engine writes: from two
    /// months back (an auction of last month), with each change of summer
    /// time in the next eight.
    static func tellClock(_ zone: TimeZone = .current, now: Date = Date()) {
        var at = now.addingTimeInterval(-60 * 86_400)
        let end = now.addingTimeInterval(240 * 86_400)
        var stretches = [ClockStretch(at: Int64(at.timeIntervalSince1970), seconds: Int32(zone.secondsFromGMT(for: at)))]
        while let next = zone.nextDaylightSavingTimeTransition(after: at), next > at, next < end, stretches.count < 8 {
            stretches.append(ClockStretch(at: Int64(next.timeIntervalSince1970), seconds: Int32(zone.secondsFromGMT(for: next))))
            at = next
        }
        setClock(stretches: stretches)
    }

    func run<T>(_ work: @escaping (AzerothEngine) throws -> T) async throws -> T {
        let engine = self.engine
        let qos: DispatchQoS = EngineClient.background ? .utility : .userInitiated
        return try await withCheckedThrowingContinuation { continuation in
            queue.async(qos: qos) {
                do {
                    continuation.resume(returning: try work(engine))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    /// The page shown: a section's tab, or Settings (Navigation.swift). A
    /// section chosen in the sidebar starts afresh; a page reached through a
    /// link (`go(to:)`) can go back. Each section remembers its tab.
    @Published var page: Page? = .today {
        didSet {
            if !following, oldValue != page { backStack.removeAll() }
            if oldValue != page {
                PageMemory.now = [:]
                PageScroll.stop()
            }
            if let page { rememberTab(page) }
        }
    }
    /// A page a link was followed from, as it was: Back opens it again so.
    struct Stop {
        let page: Page
        /// Its values (`@Kept`), and how far down each of its lists was.
        let kept: [String: Any]
        let scrolls: [CGFloat]
        /// The Settings tab it showed.
        let settingsTab: String
    }
    /// Pages left through a link, the latest last: the toolbar's Back.
    @Published private(set) var backStack: [Stop] = []
    private var following = false
    /// Bumped when the search opens the page already shown, so it is drawn
    /// again on the tab it asked for (a page reads its tab when it appears).
    @Published private(set) var visit = 0
    /// The search (⌘K, or the field in the sidebar).
    @Published var showSearch = false
    /// The recipes the search looks in, the production data's, kept until
    /// the data or the market change.
    var searchRecipes: (key: String, crafts: [Craft])?
    /// Today's last answers, by what they were asked for and on which data:
    /// the page opened again shows them while the new ones are worked out
    /// (TodayView). Few are ever useful: past the bound they start over.
    private(set) var keptAnswers: [String: Any] = [:]
    /// What a kept answer is good for: the same question on the same data.
    /// After a sync or new prices an old one could still say that the
    /// character is missing with the character just arrived (the dashboard
    /// is in a moment before the revision moves, so its characters count).
    var answersKey: String {
        "\(demoMode)|\(revision)|\(dashboard?.characters.count ?? -1)|\(market.region)/\(market.ruleset)/\(market.house)|\(craftingCharacter ?? "")"
    }
    func keepAnswer(_ key: String, _ value: Any) {
        if keptAnswers.count >= 40 { keptAnswers = [:] }
        keptAnswers[key] = value
    }
    @Published var settings: AppSettings?
    /// Another market starts without figures: those on screen were the old
    /// one's, and would stand under the new one's name.
    @Published var market = MarketId(region: "eu", ruleset: "normal", house: "alliance") {
        didSet {
            guard market != oldValue else { return }
            // A character chosen in a page that cannot trade on this house
            // is let go: its plan would be worked out on prices that are
            // not its own.
            let away = Set(homes.filter { !Start.tradesIn($0.value, market) }.keys)
            if let c = craftingCharacter, away.contains(c) { craftingCharacter = nil }
            if let c = sheetCharacter, away.contains(c) { sheetCharacter = nil }
            dashboard = nil
            dashboardFailed = false
        }
    }
    /// The market in one word: a page is drawn afresh when it changes.
    var marketKey: String { "\(market.region)|\(market.ruleset)|\(market.house)" }
    @Published var dashboard: Dashboard? {
        didSet {
            guard let dashboard else { return }
            homes = Dictionary(dashboard.characters.map { ($0.id, $0.market) }, uniquingKeysWith: { a, _ in a })
        }
    }
    /// Each character's own house, as last read: known also while the page
    /// of a house just chosen is on its way.
    private var homes: [String: String?] = [:]
    /// The dashboard could not be read (the page says so instead of waiting).
    @Published var dashboardFailed = false
    @Published var status: String = ""
    @Published var busy = false
    /// The failure the dialog shows (ErrorSheet): what happened and what to
    /// do in plain words (`plainError`), the technical text behind its
    /// Details. Only what a click started opens it (`report`).
    @Published var shownError: PlainErrorInfo?
    /// A message of the app's own for the dialog (a choice refused, a step
    /// missing): plain words already, nothing behind them.
    var errorMessage: String? {
        get { shownError?.message }
        set { shownError = newValue.map { PlainErrorInfo(message: $0, detail: nil) } }
    }
    @Published var demoMode = false
    @Published var hasCredentials = CredentialStore.hasCredentials
    @Published var wowFolder: URL? = GameFolder.resolve()
    @Published var lastRefresh: RefreshResult?
    @Published var showOnboarding = false
    /// The demo was opened from the first window: it comes back once the
    /// demo is left.
    var onboardingWaits = false
    @Published var linkingBattleNet = false
    /// Bumped after every data change so views reload.
    @Published var revision = 0
    @Published var selectedItem: UInt32?
    /// The search the market page opens with (an item's id, from a link
    /// elsewhere): the table shows that item, not the whole market.
    @Published var marketQuery: String?
    /// The recipe (spell id) Production › Plan opens on, from a link (nil:
    /// none).
    @Published var craftingFocus: UInt32?
    /// The character the Production page shows (nil: every character).
    @Published var craftingCharacter: String?
    /// The profession Path to 300 opens on, from a link, until the page
    /// has taken it (nil: the page's own choice).
    @Published var pathProfession: String?
    /// The character the Character page shows (nil: the one played last).
    @Published var sheetCharacter: String?
    /// The slot open on the character page, kept while visiting other pages.
    @Published var characterSlot: UInt8?
    /// The faction house of the character played last, as the addon saw it.
    @Published var playedMarket: MarketId?

    /// Keeps app and game in step without buttons (see `checkGame`).
    @Published var autoSync: Bool = UserDefaults.standard.object(forKey: "autoSyncGame") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoSync, forKey: "autoSyncGame")
            scheduleGameWatch()
        }
    }
    /// Modification time of the last SavedVariables file imported.
    @Published var lastGameSync: Date? = UserDefaults.standard.object(forKey: "lastGameSync") as? Date {
        didSet { UserDefaults.standard.set(lastGameSync, forKey: "lastGameSync") }
    }
    /// When fresh prices and the plan were written for the addon and the
    /// game has not loaded them yet: Today says that /reload (or logging
    /// in) loads them. Nil once the game saved after them (it has read
    /// them, or reads them at the next login) or the notice was hidden.
    @Published var addonReadyAt: Date?
    /// The installed addon against the bundled one: missing, outdated, current.
    @Published var addonStatus = "unknown"
    /// The addon was updated with files added or removed: the game reads its
    /// file list only when it starts, so it needs a restart, not /reload.
    /// Cleared by the first report from this build's addon with every file.
    @Published var gameRestartNeeded = UserDefaults.standard.bool(forKey: "gameRestartNeeded") {
        didSet {
            UserDefaults.standard.set(gameRestartNeeded, forKey: "gameRestartNeeded")
            // Until the restart no /reload loads what was written.
            if gameRestartNeeded { addonReadyAt = nil }
        }
    }
    var addonInstalled: Bool { wowFolder != nil && ["current", "outdated", "world_missing"].contains(addonStatus) }
    /// The game's folder was chosen and cannot be reached now: its disk is
    /// not connected, it was moved, or macOS refuses it. Looked for again at
    /// every look at the game.
    @Published private(set) var folderAway = false

    private(set) var client: EngineClient?
    /// Looks at the clock once a minute (`tick`).
    private var timer: Timer?
    private var wake: NSObjectProtocol?
    /// When the prices are asked for next.
    @Published private var refreshClock = RefreshClock()
    /// The market whose prices are being downloaded.
    private var refreshing: MarketId?
    /// A refresh asked for while the app was busy, run when it is done: nil
    /// for none, else whether a click asked for it.
    private var refreshAsked: Bool?
    /// What the last refresh that failed said in the dialog.
    private var refreshFailure: PlainErrorInfo?
    /// The daily housekeeping and the look for a new version, when last done.
    private var housekeptAt: Date?
    private var updateLookedAt: Date?
    private var gameWatch: Timer?
    private var syncing = false
    /// The addon in the game's folder is compared with the app's once it can
    /// be: not again before this moment (nil: compared).
    private var addonLookAt: Date? = .distantPast
    private var exportWait: Task<Void, Never>?
    /// The alerts already told, by market: another house and back tells
    /// nothing twice.
    private var notifiedAlerts: [String: Set<String>] = [:]

    // ------------------------------------------------------------ startup

    /// This launch is noted first thing, before any page is drawn or the
    /// data opened: an update that did not finish starting twice in a row
    /// is offered the way back (the alert of RootView) before anything
    /// opens.
    init() {
        guard !UserDefaults.standard.bool(forKey: "AzerothCapitalDemo") else { return }
        launch = try? launchCheck(databasePath: Self.databaseURL(demo: false).path, version: AppInfo.version)
        if let l = launch, l.offer, l.previous != nil {
            launchOffer = l
        }
    }

    func start() {
        // Not while the launch offer waits or going back runs (the window's
        // task runs again when the window is reopened).
        guard client == nil, launchOffer == nil, newerData == nil, damagedData == nil, !updating else { return }
        // Launch options for demos and screenshots (passed as
        // `-AzerothCapitalDemo YES -AzerothCapitalPage market
        // -AzerothCapitalItem 900004`): start straight into the fictional
        // demo market on the given page.
        let defaults = UserDefaults.standard
        let demoLaunch = defaults.bool(forKey: "AzerothCapitalDemo")
        // Data a newer version left (the way back did not set it back): the
        // copy this version reads is offered before it opens.
        if !demoLaunch, let newer = (try? CapitalCore.newerData(databasePath: Self.databaseURL(demo: false).path)) ?? nil {
            newerData = newer
            return
        }
        do {
            client = try EngineClient(databaseURL: Self.databaseURL(demo: false))
        } catch {
            let words = readableError(error).lowercased()
            if errorKind(error) == "storage", words.contains("malformed") || words.contains("not a database") {
                damagedData = DamagedData(copy: copyForDamagedData(databasePath: Self.databaseURL(demo: false).path))
            } else {
                report(error)
            }
            return
        }
        if demoLaunch {
            if let raw = defaults.string(forKey: "AzerothCapitalPage"), let p = Page.named(raw) { page = p }
            let item = defaults.integer(forKey: "AzerothCapitalItem")
            // The item's detail is ready on the market page, whatever page
            // the demo opens on (no navigation, no filter).
            if item > 0, let id = UInt32(exactly: item) { selectedItem = id }
            Task {
                await loadSettings()
                await setDemo(true)
            }
            return
        }
        Task {
            await loadSettings()
            await migrateGoal()
            // The data open, the window on screen: this version started.
            await markStarted()
            // What the app already has shows at once: the download below can
            // take a minute, the housekeeping after it some seconds.
            await reload()
            // The game before the download, which can take minutes: an app
            // just updated puts its addon in before the player opens the
            // game, and the prices that arrive are written for an addon
            // already known.
            scheduleGameWatch()
            if settings?.termsAcknowledged != true { showOnboarding = true }
            // The prices, then the housekeeping and a newer release: now,
            // and again when each is due.
            watchTheClock()
        }
    }

    static func databaseURL(demo: Bool) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AzerothCapital", isDirectory: true)
            .appendingPathComponent(demo ? "demo.sqlite" : "capital.sqlite")
    }

    func loadSettings() async {
        guard let client else { return }
        do {
            let s = try await client.run { try $0.settings() }
            settings = s
            Lang.current = Lang.of(s)
            market = MarketId(region: s.region, ruleset: s.ruleset, house: s.house)
        } catch {
            report(error)
        }
    }

    func save(_ new: AppSettings) async {
        guard let client else { return }
        do {
            try await client.run { try $0.saveSettings(settings: new) }
            await loadSettings()
            await settingsWritten()
        } catch {
            report(error, doing: "settings")
        }
    }

    /// The level of detail every page reads: simple (the default, for new
    /// and existing installs: Today as plain cards, no ranges in the lists)
    /// or advanced (every figure). Set in Settings or at the top of Today.
    var simpleMode: Bool {
        settings?.detailMode != "advanced"
    }

    /// `simple` or `advanced`, written as any other setting.
    func setDetailMode(_ mode: String) {
        guard mode == "simple" || mode == "advanced" else { return }
        updateSettings { $0.detailMode = mode }
    }

    /// Writes queued one after the other: an earlier write never lands
    /// after a later one.
    private var settingsWrite: Task<Void, Never>?
    /// A market field changed (region, ruleset, house, source): the prices
    /// follow once the settings are written.
    private var settingsRefreshPending = false

    /// Changes one or more settings now and writes them. The change is made
    /// on the settings the app holds at this moment, never on a copy taken
    /// earlier (a page opened before the house was changed in the toolbar
    /// cannot write the old house back), and what is written is always the
    /// latest state. `refresh`: the market fields, which reload prices.
    func updateSettings(refresh: Bool = false, _ change: (inout AppSettings) -> Void) {
        guard var s = settings else { return }
        change(&s)
        guard s != settings else { return }
        settings = s
        if Lang.current != Lang.of(s) {
            Lang.current = Lang.of(s)
            // (What it said is in the language before.)
            status = busy ? L("Aggiornamento del mercato…", "Refreshing the market…") : ""
        }
        market = MarketId(region: s.region, ruleset: s.ruleset, house: s.house)
        if refresh { settingsRefreshPending = true }
        let previous = settingsWrite
        settingsWrite = Task {
            await previous?.value
            await self.writeSettings()
        }
    }

    /// Writes the settings as they are now. A change made while writing
    /// stays on screen: its own write follows this one.
    private func writeSettings() async {
        guard let client, let s = settings else { return }
        do {
            try await client.run { try $0.saveSettings(settings: s) }
        } catch {
            report(error, doing: "settings")
            await loadSettings()
            if dashboard == nil { await reload() }
            return
        }
        guard settings == s else { return }
        await settingsWritten()
        if settingsRefreshPending {
            settingsRefreshPending = false
            // (On its own: what is written next does not wait for a download.)
            Task { await refresh(force: false) }
        }
    }

    /// The settings are in the engine: the pages read again (another market:
    /// what the app already has of it, before its download), and the next
    /// refresh follows a shorter interval.
    private func settingsWritten() async {
        refreshClock.shorten(to: refreshInterval, now: Date())
        if dashboard == nil {
            await reload()
        } else {
            revision += 1
        }
    }

    /// Looks at the house of the character played, when it is another one
    /// (the engine decides). Queued with the settings writes: one made before
    /// or after never puts the old house back.
    private func followPlayed() async -> Bool {
        let previous = settingsWrite
        let write: Task<Bool, Never> = Task {
            await previous?.value
            return await self.writeFollowed()
        }
        settingsWrite = Task { _ = await write.value }
        return await write.value
    }

    private func writeFollowed() async -> Bool {
        guard !demoMode, let client else { return false }
        let looked = market
        guard let m = (try? await client.run { try $0.followPlayedMarket() }) ?? nil else { return false }
        // (A house chosen by hand in that moment stays: its write follows.)
        guard self.client === client, market == looked, var s = settings else { return false }
        s.region = m.region
        s.ruleset = m.ruleset
        s.house = m.house
        settings = s
        market = m
        return true
    }

    /// What the status line still has to say of a house followed: the
    /// refresh that comes with it writes its own words.
    private var followedNote: String?

    // ----------------------------------------------------------------- goal

    /// Sets the gold goal (copper, by `deadline`: the end of the chosen day)
    /// or, with nil, removes it. The engine keeps it in its settings: the
    /// write is queued with the other settings writes, and the app's copy of
    /// the settings follows it, so a later change of another setting never
    /// writes the old goal back. False when the engine refused it.
    @discardableResult
    func setGoal(_ goal: Int64?, deadline: Int64?) async -> Bool {
        let previous = settingsWrite
        let write: Task<Bool, Never> = Task {
            await previous?.value
            return await self.writeGoal(goal, deadline: deadline)
        }
        settingsWrite = Task { _ = await write.value }
        let ok = await write.value
        if ok { revision += 1 }
        return ok
    }

    private func writeGoal(_ goal: Int64?, deadline: Int64?) async -> Bool {
        guard let client else { return false }
        do {
            try await client.run { try $0.setGoal(goal: goal, deadline: deadline) }
        } catch {
            report(error, doing: "settings")
            return false
        }
        // The engine keeps both or neither.
        let both = (goal ?? 0) > 0 && (deadline ?? 0) > 0
        if var s = settings {
            s.goalGold = both ? goal : nil
            s.goalDeadline = both ? deadline : nil
            settings = s
        }
        return true
    }

    /// The goal this Mac kept before the engine did (`@AppStorage("goldGoal")`
    /// and `("goldGoalDeadline")`): moved once into the engine when it has
    /// none, then forgotten. Never in the demo, whose database is not the
    /// player's.
    func migrateGoal() async {
        guard !demoMode, let client else { return }
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "goldGoal") != nil || defaults.object(forKey: "goldGoalDeadline") != nil else { return }
        let goal = Int64(defaults.integer(forKey: "goldGoal"))
        let deadline = Int64(defaults.integer(forKey: "goldGoalDeadline"))
        let current: GoldGoalInfo?
        do {
            current = try await client.run { try $0.goal() }
        } catch {
            // Tried again at the next launch.
            return
        }
        if current == nil, goal > 0, deadline > 0 {
            guard await setGoal(goal, deadline: deadline) else { return }
        }
        defaults.removeObject(forKey: "goldGoal")
        defaults.removeObject(forKey: "goldGoalDeadline")
    }

    /// When the prices are asked for next (nil while they are, in the demo
    /// and before the first window is answered).
    var nextRefreshAt: Date? {
        guard !demoMode, !busy, settings?.termsAcknowledged == true else { return nil }
        return refreshClock.next
    }

    private var refreshInterval: TimeInterval {
        RefreshClock.interval(minutes: settings?.refreshIntervalMinutes ?? 60)
    }

    /// Does what is due now, then looks again once a minute and when the Mac
    /// wakes: a timer set for an hour counts only the time awake.
    private func watchTheClock() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // The network takes a few seconds to come back.
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                await self?.tick()
            }
        }
        Task { await self.tick() }
    }

    /// The app's own work, when it is due: the prices, once a day the
    /// housekeeping and the look for a newer version, and the game's folder
    /// when it could not be reached. What fails is said in the status line.
    private func tick() async {
        // The ages on screen ("5 min ago") go on while nothing else changes,
        // above all when a download fails.
        objectWillChange.send()
        guard client != nil, !demoMode, !busy else { return }
        await EngineClient.$background.withValue(true) {
            if self.folderAway { await self.checkGame() }
            if self.settings?.termsAcknowledged == true, self.refreshClock.isDue(now: Date(), interval: self.refreshInterval) {
                await self.refresh(force: false)
            }
            await self.daily()
        }
    }

    /// Once a day: old prices thinned out and removed, a copy of the data
    /// (`maintenance`), and a newer version looked for.
    private func daily() async {
        let day: TimeInterval = 86_400
        if Moments.isDue(last: housekeptAt, every: day, now: Date()) {
            housekeptAt = Date()
            _ = await quietCall { try $0.maintenance() }
        }
        if Moments.isDue(last: updateLookedAt, every: day, now: Date()) {
            // No answer (no network): asked again in an hour.
            let answered = await checkUpdate() != nil
            updateLookedAt = answered ? Date() : Date().addingTimeInterval(3_600 - day)
        }
    }

    // --------------------------------------------------------------- data

    /// Downloads prices (respecting each source's polling limits), the
    /// recipe catalogue and history backfill (daily), then reloads views.
    /// Asked for while the app is busy, it runs when that is done.
    func refresh(force: Bool) async {
        guard client != nil else { return }
        if demoMode {
            status = L("Modalità demo: dati fittizi, nessun download.", "Demo mode: fictional data, no downloads.")
            return
        }
        guard !busy else {
            // A click while this market's prices are on their way has its
            // answer coming; a market or a source just chosen has not.
            if !force || refreshing != market { refreshAsked = force || refreshAsked == true }
            return
        }
        await refreshNow(force: force)
        await refreshIfAsked()
    }

    private func refreshIfAsked() async {
        while let force = refreshAsked, !demoMode, !busy {
            refreshAsked = nil
            await refreshNow(force: force)
        }
    }

    private func refreshNow(force: Bool) async {
        guard let client else { return }
        busy = true
        refreshing = market
        defer {
            busy = false
            refreshing = nil
        }
        // The zone may have changed since the last one (a journey).
        EngineClient.tellClock()
        let market = self.market
        let credentials = CredentialStore.load()
        var exportAfterRefresh = false
        status = L("Aggiornamento del mercato…", "Refreshing the market…")
        do {
            let r = try await client.run { try $0.refreshMarket(market: market, credentials: credentials, force: force) }
            lastRefresh = r
            let answer: RefreshClock.Answer = ["updated", "not_modified"].contains(r.outcome)
                ? .answered
                : .tooSoon(r.nextAllowedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) })
            refreshClock.note(answer, now: Date(), interval: refreshInterval)
            switch r.outcome {
            case "updated":
                status = Lf("Aggiornato: {quotes} prezzi da {source}.", "Updated: {quotes} prices from {source}.", ["quotes": "\(r.quotes)", "source": "\(Fmt.source(r.source))"])
                exportAfterRefresh = true
            case "not_modified":
                status = L("Nessun dato più recente.", "No newer data.")
            default:
                // A moment to come, without a full stop after the unit's
                // own ("tra 42 min.").
                status = Lf("Prossimo aggiornamento: {next_allowed_at}", "Next update: {next_allowed_at}", ["next_allowed_at": "\(Fmt.until(r.nextAllowedAt))"])
            }
            // The prices show now: the rest below can take a minute.
            if exportAfterRefresh { await reload() }
            // The other houses of the same ruleset, for the comparison
            // between houses (each as often as its own house at most).
            // (Another market chosen meanwhile is waiting for its prices:
            // what is left of this one comes with its next refresh.)
            if refreshAsked == nil { _ = try? await client.run { try $0.refreshOtherHouses(market: market) } }
            if refreshAsked == nil { _ = try? await client.run { try $0.refreshRecipes(force: false) } }
            if refreshAsked == nil { _ = try? await client.run { try $0.backfillHistory(market: market, force: false) } }
            if let credentials, refreshAsked == nil {
                // Levels, professions and known recipes of the characters,
                // at most every six hours.
                _ = try? await client.run { try $0.syncProfiles(region: market.region, credentials: credentials, force: false) }
                // The Adventure Guide for the Atlas: once a month.
                _ = try? await client.run { try $0.refreshJournal(region: market.region, credentials: credentials, force: false) }
            }
            // The dialog of a refresh that failed before closes, never one
            // about something else the player is reading.
            if let old = refreshFailure, shownError == old { shownError = nil }
            refreshFailure = nil
            await pushAlerts()
        } catch {
            refreshClock.note(.failed, now: Date(), interval: refreshInterval)
            // The player's refresh: the dialog says why. The app's own: the
            // status line does, and the app tries again in a few minutes.
            if !EngineClient.background { status = L("Aggiornamento non riuscito.", "Refresh failed.") }
            report(error, doing: "refresh")
            refreshFailure = EngineClient.background ? nil : shownError
        }
        await reload()
        // Fresh prices reach the addon at its next /reload: Today says so
        // until the game has read them. (Never those of a market chosen
        // meanwhile, which may have none yet.)
        if exportAfterRefresh, self.market == market, autoSync, addonInstalled {
            let before = status
            if await exportAddonData(quiet: true) { status = before + " " + addonDataReady() }
        }
        if let note = followedNote, self.market == market, refreshAsked == nil {
            followedNote = nil
            status = note + " " + status
        }
    }

    /// The addon's data is written: Today says so until the game has read
    /// it. The words for the status line, with what loads it: a /reload, or
    /// the restart the game still needs.
    private func addonDataReady() -> String {
        guard !gameRestartNeeded else {
            return L("Dati per l'addon pronti: chiudi e riapri WoW.", "Data for the addon ready: quit and restart WoW.")
        }
        addonReadyAt = Date()
        return L("Dati per l'addon pronti: /reload in gioco.", "Data for the addon ready: /reload in game.")
    }

    /// Something the addon reads was decided here (an item never to be
    /// listed again, a move set aside): written for it a few seconds after
    /// the last decision, so the next /reload already follows it.
    func exportSoon() {
        guard !demoMode, autoSync, addonInstalled else { return }
        exportWait?.cancel()
        exportWait = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await EngineClient.$background.withValue(true) {
                if await self.exportAddonData(quiet: true) { self.status = self.addonDataReady() }
            }
        }
    }

    func reload() async {
        guard let client else { return }
        let market = self.market
        do {
            let d = try await client.run { try $0.dashboard(market: market) }
            // Another market chosen meanwhile, or the demo: whoever changed
            // it reads its own.
            guard self.market == market, self.client === client else { return }
            dashboard = d
            dashboardFailed = false
            rememberStage()
            notify(d.alerts)
        } catch {
            guard self.market == market, self.client === client else { return }
            dashboardFailed = true
            report(error)
        }
        playedMarket = (try? await client.run { try $0.lastPlayedMarket() }) ?? nil
        revision += 1
    }

    /// Follows a link to another page; Back returns here.
    func go(to target: Page) {
        guard target != page else { return }
        following = true
        if let current = page { backStack.append(Stop(page: current, kept: PageMemory.now, scrolls: PageScroll.now(), settingsTab: settingsTab)) }
        if backStack.count > 20 { backStack.removeFirst() }
        page = target
        following = false
    }

    /// The page a link came from, on the tab, budget, filters and rows it
    /// was left on.
    func goBack() {
        guard let previous = backStack.popLast() else { return }
        if previous.page == .settings { settingsTab = previous.settingsTab }
        if previous.page == page { redraw() }
        following = true
        page = previous.page
        following = false
        PageMemory.now = previous.kept
        PageScroll.putBack(previous.scrolls)
    }

    /// Draws the page shown again, afresh (`visit`).
    func redraw() {
        PageMemory.now = [:]
        visit += 1
    }

    /// A section chosen in the sidebar: on the tab used last, afresh.
    func openSection(_ section: AppSection) {
        page = sectionTab(section)
    }

    /// Another tab of the section shown: Back still returns where a link
    /// came from.
    func showTab(_ tab: Page) {
        guard tab != page else { return }
        following = true
        page = tab
        following = false
    }

    /// The tab a section shows when chosen: the one used last, remembered
    /// between launches, else its first.
    func sectionTab(_ section: AppSection) -> Page {
        let saved = UserDefaults.standard.dictionary(forKey: "sectionTabs") as? [String: String]
        if let raw = saved?[section.rawValue], let page = Page(rawValue: raw), page.section == section { return page }
        return section.tabs.first ?? .today
    }

    private func rememberTab(_ page: Page) {
        var saved = UserDefaults.standard.dictionary(forKey: "sectionTabs") as? [String: String] ?? [:]
        guard saved[page.section.rawValue] != page.rawValue else { return }
        saved[page.section.rawValue] = page.rawValue
        UserDefaults.standard.set(saved, forKey: "sectionTabs")
    }

    /// The Production page on one of its tabs (`path`, `planner`, `stock`,
    /// `lab`, `recipes`).
    func openProduction(_ tab: String) {
        UserDefaults.standard.set(tab, forKey: "AzerothCapitalCraftingTab")
        go(to: .crafting)
    }

    /// Professions › Path to 300, on one character's profession when the
    /// link names it.
    func openPath(characterId: String? = nil, profession: String? = nil) {
        if let characterId { craftingCharacter = characterId }
        pathProfession = profession
        openProduction("path")
    }

    /// The Settings tab shown, remembered between launches (the page reads
    /// it as `@AppStorage("settingsTab")`): `generale`, `gioco`,
    /// `strategia`, `dati`, `battlenet`, `notifiche`, `info`.
    var settingsTab: String {
        get { UserDefaults.standard.string(forKey: "settingsTab") ?? "generale" }
        set { UserDefaults.standard.set(newValue, forKey: "settingsTab") }
    }

    /// Settings on one of its tabs, from a link on another page.
    func openSettings(_ tab: String) {
        settingsTab = tab
        go(to: .settings)
    }

    /// The market page on one item: the table filtered to it, its detail
    /// open. The search box shows the item's name when the link knows it (a
    /// number means nothing to a player), else its id.
    func openItem(_ id: UInt32, name: String? = nil) {
        selectedItem = id
        let n = name?.trimmingCharacters(in: .whitespaces) ?? ""
        marketQuery = n.isEmpty ? String(id) : n
        go(to: .market)
    }

    /// Production › Plan on one recipe (a craft line's own page): the row
    /// shown and marked.
    func openRecipe(_ spellId: UInt32) {
        craftingFocus = spellId
        openProduction("planner")
    }

    /// The Adventure Guide now (the Atlas's button). False without keys.
    func refreshJournal() async -> Bool {
        guard let credentials = CredentialStore.load() else { return false }
        guard !busy else { return true }
        let region = market.region
        busy = true
        status = L("Scarico dungeon e incursioni da Battle.net…", "Downloading dungeons and raids from Battle.net…")
        let n = await call(doing: "battlenet") { try $0.refreshJournal(region: region, credentials: credentials, force: true) }
        if let n, let count = n {
            status = Lf("{count} dungeon e incursioni ufficiali scaricati.", "{count} official dungeons and raids downloaded.", ["count": "\(count)"])
        }
        await reload()
        busy = false
        await refreshIfAsked()
        return true
    }

    /// An engine call whose failure is said (`report`, with what was being
    /// done); nil when it failed.
    func call<T>(doing: String = "", _ work: @escaping (AzerothEngine) throws -> T) async -> T? {
        guard let client else { return nil }
        do {
            return try await client.run(work)
        } catch {
            report(error, doing: doing)
            return nil
        }
    }

    // ------------------------------------------------------------- failures

    /// A failure in plain words (`plainError`, with what was being done:
    /// `refresh`, `import`, `export`, `install`, `settings`, `update`,
    /// `battlenet`, or empty), kept in the engine's error log with its
    /// technical text, for the diagnostics file. What a click started opens
    /// the dialog (ErrorSheet, with the technical text behind Details); the
    /// app's own work (`EngineClient.background`: the timers, the refresh at
    /// launch, the automatic sync) says it in the status line and never
    /// interrupts. The Windows app's `fail`.
    func report(_ error: Error, doing: String = "") {
        let raw = readableError(error)
        show(plainError(kind: errorKind(error), message: raw, doing: doing, language: Lang.current), log: raw)
    }

    /// Says a failure already in plain words: in the dialog, or in the
    /// status line for the app's own work.
    private func show(_ failure: PlainErrorInfo, log: String) {
        if let client {
            Task { _ = try? await client.run { try $0.logError(message: log) } }
        }
        if EngineClient.background {
            status = failure.message
        } else {
            shownError = failure
        }
    }

    // ------------------------------------------------ diagnostics, backups

    /// The diagnostics file: the engine writes it without the secrets this
    /// Mac's Keychain holds (they are passed to be taken out, never
    /// written) and without names; saved where the user chooses, and the
    /// status says where it went.
    func exportDiagnostics() async {
        var secrets = ChannelStore.load()
        if let c = CredentialStore.load() {
            secrets.append(c.clientId)
            secrets.append(c.clientSecret)
        }
        let context = DiagnosticsContextInfo(
            appVersion: AppInfo.version,
            appBuild: AppInfo.commit.map { "\(AppInfo.build) · \($0)" } ?? AppInfo.build,
            platform: AppInfo.platformLine,
            addonState: addonStatus,
            lastGameSync: lastGameSync.map { Int64($0.timeIntervalSince1970) },
            secrets: secrets
        )
        guard let text = await call({ try $0.diagnosticsReport(context: context) }) else { return }
        let day = Date().formatted(.iso8601.year().month().day().dateSeparator(.omitted))
        guard let url = GameFolder.saveText(text, suggestedName: "AzerothCapital-diagnostics-\(day).txt", type: .plainText) else { return }
        status = Lf("Diagnostica salvata in {path}", "Diagnostics saved to {path}", ["path": url.path])
    }

    /// Puts a copy of the data back (Settings › Data, after a question):
    /// the engine copies the data as it is first, writes the copy into the
    /// database and opens it again; the app reloads everything from it.
    func restoreBackup(_ name: String) async {
        guard !demoMode else { return }
        guard let before = await call({ try $0.restoreBackup(name: name) }) else { return }
        // The game's save may hold more than the copy: read again.
        lastGameSync = nil
        await loadSettings()
        await reload()
        status = before != nil
            ? L("Dati ripristinati dalla copia scelta; quelli di prima sono in una copia a parte.",
                "Data restored from the copy chosen; the data from before is in a copy of its own.")
            : L("Dati ripristinati dalla copia scelta; il file rovinato resta accanto, nella cartella dell'app.",
                "Data restored from the copy chosen; the damaged file stays beside it, in the app's folder.")
    }

    /// As `call`, without an alert: for pages that load in the background
    /// and say in place what is missing (the home page at launch, before
    /// the market has prices).
    func quietCall<T>(_ work: @escaping (AzerothEngine) throws -> T) async -> T? {
        guard let client else { return nil }
        return try? await client.run(work)
    }

    // ------------------------------------------------------------- updates

    /// The latest release, when it is newer than this app (Settings, and a
    /// line on Today).
    @Published var update: UpdateInfo?
    @Published var updating = false

    /// Looks for a newer release on GitHub (quietly: no alert when offline).
    @discardableResult
    func checkUpdate(quiet: Bool = true) async -> UpdateInfo? {
        let version = AppInfo.version
        let found: UpdateInfo?
        if quiet {
            found = await quietCall { try $0.checkUpdate(currentVersion: version) }
        } else {
            found = await call(doing: "update") { try $0.checkUpdate(currentVersion: version) }
        }
        // Offered only when the release has this Mac's disk image (Apple
        // silicon or Intel).
        update = (found?.newer == true && found.flatMap { AppInfo.diskImage(in: $0.files) } != nil) ? found : nil
        return found
    }

    /// Downloads the new version's disk image, checked against the
    /// release's fingerprints, and opens it: drag the app onto Applications
    /// to replace this one (your data stays).
    func installUpdate() async {
        guard let u = update, let dmg = AppInfo.diskImage(in: u.files), !updating else { return }
        updating = true
        defer { updating = false }
        // This version's disk image first, kept for going back to it if
        // the new one fails; the update goes on without it (a release that
        // lacks it), and the error is logged.
        if !demoMode {
            status = L("Conservo questa versione per poterci tornare…", "Keeping this version to be able to go back to it…")
            let version = AppInfo.version
            let own = AppInfo.diskImageName(version: version)
            do {
                _ = try await client?.run { try $0.keepForRollback(version: version, fileName: own) }
            } catch {
                let text = "keeping \(version) for going back: \(readableError(error))"
                _ = await quietCall { try $0.logError(message: text) }
            }
        }
        status = Lf("Scarico la versione {latest} e ne verifico l'impronta…", "Downloading version {latest} and checking its fingerprint…", ["latest": "\(u.latest)"])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AzerothCapitalUpdate", isDirectory: true).path
        guard let path = await call(doing: "update", { try $0.downloadUpdate(fileName: dmg, destDir: dir) }) else {
            status = L("Aggiornamento non riuscito.", "Update failed.")
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
        status = L("Trascina Azeroth Capital su Applicazioni per sostituire questa versione, poi riaprila.", "Drag Azeroth Capital onto Applications to replace this version, then open it again.")
    }

    // ---------------------------------------------------------- going back

    /// What this launch found before the data was opened (the engine's
    /// rollback module).
    private var launch: LaunchCheckInfo?
    /// Asked before the data opens: a newer version left it, and this one
    /// cannot read it.
    @Published var newerData: NewerDataInfo?
    /// Asked before anything opens: two launches in a row of this version
    /// did not finish starting.
    @Published var launchOffer: LaunchCheckInfo?
    /// The version this one was updated from and what going back to it
    /// does (Settings › About); nil when there is none.
    @Published var rollback: RollbackInfo?

    /// This version started fully: its failed launches are forgotten, and
    /// going back is read for Settings.
    private func markStarted() async {
        let version = AppInfo.version
        _ = await quietCall { try $0.launchHealthy(version: version) }
        await loadRollback()
        if launch?.dataPutBack == true, let previous = launch?.previous {
            status = Lf("Il ritorno alla {previous} non è stato completato: i tuoi dati sono di nuovo come li ha lasciati questa versione.",
                        "Going back to {previous} was not completed: your data is again as this version left it.", ["previous": previous])
        }
    }

    func loadRollback() async {
        // The demo's database is not the one going back would set back.
        guard !demoMode else {
            rollback = nil
            return
        }
        let version = AppInfo.version
        let plan = await quietCall { try $0.rollbackPlan(version: version) }
        rollback = plan ?? nil
    }

    /// The launch offer turned down: the app opens as usual.
    func startAnyway() {
        launchOffer = nil
        start()
    }

    /// Puts back the newest copy this version reads in place of data a
    /// newer version left (the data as it is stays in a copy), then opens.
    func putBackReadableCopy() {
        guard let copy = newerData?.copy else { return }
        newerData = nil
        do {
            _ = try CapitalCore.putBackReadableCopy(databasePath: Self.databaseURL(demo: false).path, name: copy.name)
            start()
        } catch {
            report(error)
        }
    }

    /// The data's file is damaged and does not open: the newest copy that is
    /// whole is offered in its place (nil: there is none).
    struct DamagedData {
        let copy: BackupEntryInfo?
    }
    /// Asked before anything opens, as `newerData`: Settings, where copies
    /// are put back, needs the data open.
    @Published var damagedData: DamagedData?

    /// Puts the copy in place of the damaged file, which stays beside it
    /// (without a copy: empty data), then opens.
    func replaceDamagedData(_ damaged: DamagedData) {
        guard client == nil else { return }
        damagedData = nil
        do {
            try CapitalCore.replaceDamagedData(databasePath: Self.databaseURL(demo: false).path, name: damaged.copy?.name)
            // The game's save may hold more than the copy: read again.
            lastGameSync = nil
            start()
        } catch {
            report(error)
        }
    }

    /// Going back from the launch offer, the data not open yet: the
    /// previous version's disk image (kept, or downloaded from its release
    /// and checked against its list), the data set back when that version
    /// cannot read it; then the disk image opens and this version quits.
    func goBackAtLaunch() async {
        guard let previous = launch?.previous, !updating else { return }
        launchOffer = nil
        updating = true
        status = Lf("Preparo la versione {previous}…", "Preparing version {previous}…", ["previous": previous])
        let db = Self.databaseURL(demo: false).path
        let version = AppInfo.version
        let file = AppInfo.diskImageName(version: previous)
        do {
            let path = try await Task.detached { try goBackWithoutEngine(databasePath: db, version: version, fileName: file) }.value
            handOver(diskImage: path, previous: previous)
        } catch {
            updating = false
            let reason = readableError(error)
            start()
            errorMessage = Lf("Ritorno alla versione precedente non riuscito: {error}", "Going back to the previous version failed: {error}", ["error": reason])
        }
    }

    /// Settings › About: goes back to the version this one was updated
    /// from (after a question). The data is set back when that version
    /// cannot read it as it is (the data now stays in a copy).
    func goBackToPrevious() async {
        guard let plan = rollback, plan.data != "impossible", !demoMode, !updating else { return }
        updating = true
        status = Lf("Preparo la versione {previous}…", "Preparing version {previous}…", ["previous": plan.previous])
        let version = AppInfo.version
        let file = AppInfo.diskImageName(version: plan.previous)
        guard let path = await call(doing: "update", { try $0.prepareRollback(version: version, fileName: file) }) else {
            updating = false
            status = L("Ritorno alla versione precedente non riuscito.", "Going back to the previous version failed.")
            return
        }
        handOver(diskImage: path, previous: plan.previous)
    }

    /// The older version's disk image opens in the Finder and this version
    /// quits: the data may now be the older version's, and the sandboxed
    /// app cannot replace itself. If the older one is not installed after
    /// all, this version puts the data back at its next launch.
    private func handOver(diskImage path: String, previous: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
        let alert = NSAlert()
        alert.messageText = Lf("Installa la versione {previous}", "Install version {previous}", ["previous": previous])
        if AppInfo.developerSigned {
            alert.informativeText = L("Nella finestra che si è aperta, trascina Azeroth Capital su Applicazioni e scegli Sostituisci, poi aprila. Questa versione ora si chiude.",
                                      "In the window that opened, drag Azeroth Capital onto Applications and choose Replace, then open it. This version now quits.")
        } else {
            // A version not notarized opens from the disk image only after
            // Open Anyway: the update script installs it without that.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(AppInfo.updateCommand + " --version " + previous, forType: .string)
            alert.informativeText = Lf("Nella finestra che si è aperta, trascina Azeroth Capital su Applicazioni e scegli Sostituisci, poi aprila; oppure incolla nel Terminale il comando appena copiato: installa la {previous} senza l'avviso di macOS. Questa versione ora si chiude.",
                                       "In the window that opened, drag Azeroth Capital onto Applications and choose Replace, then open it; or paste into Terminal the command just copied: it installs {previous} without macOS's warning. This version now quits.",
                                       ["previous": previous])
        }
        alert.addButton(withTitle: "OK")
        alert.runModal()
        NSApp.terminate(nil)
    }

    // ------------------------------------------------------ forecast check

    /// The last check of the forecasts on the saved prices (Settings ›
    /// Data), for the market it was made on: kept while the app runs, so a
    /// check carries on when the page or the tab changes.
    @Published var forecastCheck: ForecastCheck?

    /// Makes the forecasts of the last 30 days again on the saved prices and
    /// scores them (`backtest`). It can take seconds on a long history: it
    /// runs off the main thread and says in place how it went.
    func checkForecasts() async {
        guard let client else { return }
        let market = self.market
        if let c = forecastCheck, c.running, c.market == market { return }
        let before = forecastCheck?.market == market ? forecastCheck : nil
        forecastCheck = ForecastCheck(market: market, running: true, report: before?.report, error: nil, at: before?.at)
        let days = ForecastCheck.days
        do {
            let report = try await client.run { try $0.backtest(market: market, hourly: false, days: days) }
            forecastCheck = ForecastCheck(market: market, running: false, report: report, error: nil, at: Date())
        } catch {
            forecastCheck = ForecastCheck(market: market, running: false, report: nil, error: readableError(error), at: Date())
        }
    }

    // --------------------------------------------------------------- ranges

    /// The tables the ranges of a market are drawn from (Settings › Data),
    /// as last measured or measured again now, for the market they belong
    /// to: kept while the app runs, so a measure carries on when the page
    /// or the tab changes.
    @Published var rangesCheck: RangesCheck?

    /// Reads the tables as last measured (`calibration`): quick, no measure.
    /// Leaves a measure in progress on the same market alone.
    func loadRanges() async {
        guard let client else { return }
        let market = self.market
        if let r = rangesCheck, r.running, r.market == market { return }
        do {
            let info = try await client.run { try $0.calibration(market: market) }
            if let r = rangesCheck, r.running, r.market == market { return }
            rangesCheck = RangesCheck(market: market, running: false, info: info, error: nil)
        } catch {
            if let r = rangesCheck, r.running, r.market == market { return }
            rangesCheck = RangesCheck(market: market, running: false, info: nil, error: readableError(error))
        }
    }

    /// Measures the tables again now on the market's last 30 days
    /// (`calibrate`) and keeps them. It can take a minute on a month of
    /// prices: it runs off the main thread and says in place how it went;
    /// the pages reload with the new ranges.
    func measureRanges() async {
        guard let client else { return }
        let market = self.market
        if let r = rangesCheck, r.running, r.market == market { return }
        let before = rangesCheck?.market == market ? rangesCheck?.info : nil
        rangesCheck = RangesCheck(market: market, running: true, info: before, error: nil)
        do {
            let info = try await client.run { try $0.calibrate(market: market) }
            rangesCheck = RangesCheck(market: market, running: false, info: info, error: nil)
            revision += 1
        } catch {
            rangesCheck = RangesCheck(market: market, running: false, info: before, error: readableError(error))
        }
    }

    // -------------------------------------------------------- auction lives

    /// The lives of a market's auctions from the hourly Battle.net scans
    /// (Settings › Data), for the market they belong to. The engine measures
    /// them once a day after a refresh: the app only reads them.
    @Published var livesCheck: LivesCheck?

    /// Reads the lives as last measured (`auctionLives`): quick, no measure.
    /// An answer for a market no longer chosen is dropped.
    func loadLives() async {
        guard let client else { return }
        let market = self.market
        do {
            let info = try await client.run { try $0.auctionLives(market: market) }
            guard self.market == market else { return }
            livesCheck = LivesCheck(market: market, info: info, error: nil)
        } catch {
            guard self.market == market else { return }
            livesCheck = LivesCheck(market: market, info: nil, error: readableError(error))
        }
    }

    // ---------------------------------------------------------------- maps

    /// The real map of a zone: the image file, or what is missing in words.
    func gameMap(mapId: UInt32) async -> (image: URL?, note: String?) {
        guard let root = GameRoot.resolve() else { return (nil, nil) }
        guard let client else { return (nil, nil) }
        let granted = root.startAccessingSecurityScopedResource()
        defer { if granted { root.stopAccessingSecurityScopedResource() } }
        let cache = GameRoot.cache.path
        do {
            let map = try await client.run { try $0.gameMap(gameRoot: root.path, cacheDir: cache, mapId: mapId) }
            if let path = map.path { return (URL(fileURLWithPath: path), nil) }
            return (nil, L("L'addon non ha ancora annotato la mappa di questa zona: entra in gioco con l'addon aggiornato (la legge da solo all'accesso), poi sincronizza.",
                           "The addon has not noted this zone's map yet: log in with the updated addon (it reads it by itself at login), then sync."))
        } catch {
            return (nil, readableError(error))
        }
    }

    // ---------------------------------------------------------- game folder

    func chooseGameFolder() {
        guard let picked = GameFolder.choose() else { return }
        // World of Warcraft or the _forever_ inside it: only a real one is
        // remembered, while the panel's permission holds.
        let game: URL? = GameFolder.withAccess(picked) { chosen in
            guard let forever = GamePath.forever(from: chosen, isGame: { looksLikeWowInstall(path: $0.path) }) else { return nil }
            GameFolder.remember(forever)
            // The maps are drawn from the folder that holds it: no second
            // question on the Maps page.
            if GameRoot.looksRight(chosen) { GameRoot.remember(chosen) }
            return forever
        }
        guard let game else {
            // The folder chosen before, if any, stays.
            errorMessage = L("Questa non è la cartella di WoW Forever: scegli World of Warcraft, o _forever_ al suo interno. Se il gioco è appena installato, aprilo una volta.", "This is not WoW Forever's folder: choose World of Warcraft, or _forever_ inside it. If the game was just installed, open it once.")
            return
        }
        // Through its own bookmark, whose permission outlives the panel's.
        wowFolder = GameFolder.resolve() ?? game
        addonStatus = "unknown"
        addonLookAt = .distantPast
        lookForFolder()
        lookAtAddon()
        Task { await checkGame() }
    }

    /// The remembered game folder, or asks for it. Nil after saying so when
    /// it was chosen and is not there now.
    func ensureFolder() -> URL? {
        if wowFolder == nil, !GameFolder.chosenBefore { chooseGameFolder() }
        lookForFolder()
        if folderAway { errorMessage = Self.folderAwayText }
        return folderAway ? nil : wowFolder
    }

    static var folderAwayText: String {
        L("La cartella del gioco non si trova: collega il suo disco, o sceglila di nuovo.", "The game's folder is not there: connect its disk, or choose it again.")
    }

    /// The folder chosen, looked for again: its disk may be back, or gone.
    private func lookForFolder() {
        if wowFolder == nil || folderAway { wowFolder = GameFolder.resolve() ?? wowFolder }
        let away = GameFolder.chosenBefore && !(wowFolder.map { GameFolder.canRead($0) } ?? false)
        if away != folderAway { folderAway = away }
    }

    /// The addon in the game's folder against the app's (`addonStatus`), once
    /// the folder can be read.
    private func lookAtAddon() {
        guard let folder = wowFolder, !folderAway, let source = GameFolder.bundledAddon else { return }
        addonStatus = GameFolder.withAccess(folder) { addonState(sourceDir: source.path, foreverRoot: $0.path) }
    }

    /// Imports the addon's SavedVariables. `quiet`: from the automatic sync,
    /// never asks for the folder.
    @discardableResult
    func importFromGame(quiet: Bool = false) async -> Bool {
        guard let folder = quiet ? wowFolder : ensureFolder() else { return false }
        let granted = folder.startAccessingSecurityScopedResource()
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }
        let path = folder.path
        guard let r = await call(doing: "import", { try $0.importFromGameFolder(foreverRoot: path) }) else { return false }
        status = quiet
            ? Lf("Sincronizzato col gioco. Personaggi: {characters}, movimenti: {entries}.", "Synced with the game. Characters: {characters}, ledger entries: {entries}.", ["characters": "\(r.charactersUpdated)", "entries": "\(r.ledgerNew)"])
            : Lf("Importati dal gioco. Personaggi: {characters}, movimenti: {entries}, ricette: {recipes}.", "Imported from the game. Characters: {characters}, ledger entries: {entries}, recipes: {recipes}.", ["characters": "\(r.charactersUpdated)", "entries": "\(r.ledgerNew)", "recipes": "\(r.recipes)"])
        // Farming sessions: the addon's new ones, and the Yield addon's
        // imported the first time; the enchanting services new to the app.
        var farm: [String] = []
        if r.farmSessions > 0 { farm.append(Lf("sessioni di farming: {n}", "farming sessions: {n}", ["n": "\(r.farmSessions)"])) }
        if r.yieldSessions > 0 { farm.append(Lf("sessioni da Yield: {n}", "sessions from Yield: {n}", ["n": "\(r.yieldSessions)"])) }
        if r.services > 0 { farm.append(Lf("servizi di incantamento: {n}", "enchanting services: {n}", ["n": "\(r.services)"])) }
        if r.raidNights > 0 { farm.append(Lf("serate di raid: {n}", "raid nights: {n}", ["n": "\(r.raidNights)"])) }
        if !farm.isEmpty { status = String(status.dropLast()) + ", " + farm.joined(separator: ", ") + "." }
        if !r.warnings.isEmpty {
            let text = r.warnings.joined(separator: "\n")
            show(PlainErrorInfo(message: text, detail: nil), log: text)
        }
        if gameRestartNeeded, let d = await call({ try $0.addonDiagnostics() }) ?? nil,
           d.addonBuild == AppInfo.addonBuild, !d.checks.contains(where: { !$0.ok && ($0.detail ?? "").contains(".lua") }) {
            gameRestartNeeded = false
        }
        // A character of another house is played: the app looks at that one
        // from now on.
        let moved = await followPlayed()
        if moved {
            let note = L("Ora guardi la casa d'aste del personaggio che giochi.", "You now look at the auction house of the character you play.")
            status += " " + note
            followedNote = note
        }
        await reload()
        if moved { Task { await refresh(force: false) } }
        return true
    }

    /// Puts the app's addon in the game's folder.
    func installAddon(quiet: Bool = false) async {
        guard let source = GameFolder.bundledAddon else {
            if !quiet { errorMessage = L("Addon non incluso in questa build.", "Addon not bundled in this build.") }
            return
        }
        let known = addonStatus != "unknown"
        guard let folder = quiet ? wowFolder : ensureFolder() else { return }
        // A folder just chosen may hold a newer addon (an addon manager
        // updates it on its own): never an older one over it.
        if !known {
            lookAtAddon()
            if addonStatus == "current" {
                status = L("L'addon nel gioco è già aggiornato.", "The addon in the game is already up to date.")
                return
            }
        }
        let granted = folder.startAccessingSecurityScopedResource()
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }
        do {
            let r = try CapitalCore.installAddon(sourceDir: source.path, foreverRoot: folder.path)
            addonStatus = "current"
            if r.restartGame { gameRestartNeeded = true }
            status = !r.replacedPrevious
                ? L("Addon installato. Riavvia WoW e abilitalo.", "Addon installed. Restart WoW and enable it.")
                // (A restart still to be done is asked again: /reload is not enough.)
                : gameRestartNeeded
                ? L("Addon aggiornato con file nuovi: chiudi e riapri WoW.", "Addon updated with new files: quit and restart WoW.")
                : L("Addon aggiornato alla versione dell'app. Fai /reload in gioco.", "Addon updated to the app's version. /reload in game.")
            if !quiet { await exportAddonData(quiet: true) }
        } catch {
            report(error, doing: "install")
        }
    }

    /// Writes Data/AppData.lua for the addon. `quiet`: from the automatic
    /// sync, never asks for the folder and keeps the status line short.
    @discardableResult
    func exportAddonData(characterId: String? = nil, quiet: Bool = false) async -> Bool {
        guard !demoMode, let folder = quiet ? wowFolder : ensureFolder() else { return false }
        let granted = folder.startAccessingSecurityScopedResource()
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }
        // The automatic sync serves the character being played: its own
        // faction house, whatever house the app is showing.
        var market = self.market
        if quiet, let played = await call({ try $0.lastPlayedMarket() }) ?? nil,
           played.region == market.region, played.ruleset == market.ruleset {
            market = played
        }
        let path = folder.path
        let zones = await call { try $0.zones() } ?? []
        guard let r = await call(doing: "export", { try $0.exportAddonData(foreverRoot: path, market: market, characterId: characterId, zones: zones) }) else { return false }
        if !quiet {
            let figures = ["priced_items": "\(r.pricedItems)", "shopping_lines": "\(r.shoppingLines)", "routes": "\(r.routes)"]
            status = gameRestartNeeded
                ? Lf("Esportati {priced_items} prezzi, {shopping_lines} righe di spesa, {routes} percorsi. Chiudi e riapri WoW.", "Exported {priced_items} prices, {shopping_lines} shopping lines, {routes} routes. Quit and restart WoW.", figures)
                : Lf("Esportati {priced_items} prezzi, {shopping_lines} righe di spesa, {routes} percorsi. Fai /reload in gioco.", "Exported {priced_items} prices, {shopping_lines} shopping lines, {routes} routes. /reload in game.", figures)
            _ = addonDataReady()
        }
        return true
    }

    // ------------------------------------------------------------ game sync

    /// Watches the game folder: whenever the client writes the addon's
    /// SavedVariables (logout, /reload, quitting) the app imports them and
    /// writes fresh lists for the addon. Prices follow every market refresh.
    private func scheduleGameWatch() {
        gameWatch?.invalidate()
        gameWatch = nil
        guard !demoMode else { return }
        if autoSync {
            gameWatch = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    await EngineClient.$background.withValue(true) { await self?.checkGame() }
                }
            }
        }
        // The first look is the app's own work too: what fails says itself
        // in the status line.
        Task { await EngineClient.$background.withValue(true) { await self.checkGame() } }
    }

    /// Newest modification time of the addon's SavedVariables files.
    private func savedVariablesDate(_ folder: URL) -> Date? {
        GameFolder.withAccess(folder) { url in
            findSavedVariables(foreverRoot: url.path)
                .compactMap { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date }
                .max()
        }
    }

    func checkGame() async {
        guard !demoMode, !syncing, client != nil else { return }
        lookForFolder()
        guard let folder = wowFolder, !folderAway else { return }
        syncing = true
        defer { syncing = false }
        if let due = addonLookAt, Date() >= due, GameFolder.bundledAddon != nil {
            // Once per launch: an addon older than the app is replaced, so an
            // app update brings the addon along.
            addonLookAt = nil
            lookAtAddon()
            // An addon without the world catalogue the app carries is
            // updated too: the update puts the catalogue in.
            if addonStatus == "outdated" || addonStatus == "world_missing" {
                await installAddon(quiet: true)
                if addonStatus == "current" {
                    // (Today says /reload loads it, or the restart it needs:
                    // the status line soon speaks of the download.)
                    if await exportAddonData(quiet: true) { _ = addonDataReady() }
                } else {
                    // Refused just now (the disk, a permission): again later.
                    addonLookAt = Date().addingTimeInterval(10 * 60)
                }
            }
        }
        // The game saved after the addon's data was written: it has loaded
        // it (/reload), or loads it at the next login.
        if let ready = addonReadyAt, let saved = savedVariablesDate(folder), saved > ready {
            addonReadyAt = nil
        }
        guard autoSync, let saved = savedVariablesDate(folder), Moments.isNewSave(saved, last: lastGameSync, now: Date()) else { return }
        // The same file is never retried: a broken one reports its error once.
        lastGameSync = saved
        if await importFromGame(quiet: true), addonInstalled {
            await exportAddonData(quiet: true)
        }
    }

    // ---------------------------------------------------------------- demo

    func setDemo(_ on: Bool) async {
        do {
            let url = Self.databaseURL(demo: on)
            if on {
                // A fresh demo: the database and its journal files, or a new
                // database would read the old one's journal and be malformed.
                for suffix in ["", "-wal", "-shm"] {
                    try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + suffix))
                }
            }
            let newClient = try EngineClient(databaseURL: url)
            if on {
                // The demo database starts from the user's market choice;
                // the player's gold goal stays out of it (the demo has its
                // own, fictional one).
                if let current = settings {
                    var copy = current
                    copy.goalGold = nil
                    copy.goalDeadline = nil
                    let seed = copy
                    try await newClient.run { try $0.saveSettings(settings: seed) }
                }
                try await newClient.run { try $0.seedDemo() }
            }
            client = newClient
            demoMode = on
            // A check of the forecasts, the ranges and the auction lives
            // belong to the other database.
            forecastCheck = nil
            rangesCheck = nil
            livesCheck = nil
            refreshAsked = nil
            exportWait?.cancel()
            scheduleGameWatch()
            // (The app may have started in the demo.)
            if !on { watchTheClock() }
            dashboard = nil
            // The characters are of the other database: the one played, and
            // those chosen on a page.
            playedMarket = nil
            homes = [:]
            craftingCharacter = nil
            sheetCharacter = nil
            followedNote = nil
            await loadSettings()
            // Started straight into the demo: a goal kept on this Mac moves
            // into the engine once the real data is back.
            if !on { await migrateGoal() }
            await reload()
            await loadRollback()
            status = on ? L("Demo: mercato fittizio, oggetti inventati.", "Demo: fictional market, invented items.") : L("Dati reali.", "Real data.")
            if !on, onboardingWaits {
                onboardingWaits = false
                showOnboarding = true
            }
        } catch {
            report(error)
        }
    }

    // ---------------------------------------------------------- credentials

    func saveCredentials(id: String, secret: String) -> Bool {
        let creds = BattleNetCredentials(clientId: id.trimmingCharacters(in: .whitespacesAndNewlines), clientSecret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
        guard credentialsLookValid(credentials: creds) else {
            errorMessage = L("ID o segreto non validi.", "Invalid client ID or secret.")
            return false
        }
        let ok = CredentialStore.save(clientId: creds.clientId, clientSecret: creds.clientSecret)
        if !ok {
            errorMessage = L("Il Portachiavi non ha salvato le credenziali (bloccato, o permesso negato): restano quelle di prima.",
                             "The Keychain did not save the credentials (locked, or permission denied): the previous ones are kept.")
        }
        client?.engine.clearSession()
        hasCredentials = CredentialStore.hasCredentials
        return ok
    }

    func deleteCredentials() {
        CredentialStore.delete()
        client?.engine.clearSession()
        hasCredentials = false
    }

    // -------------------------------------------- notifications elsewhere

    /// Sends new alerts to the Discord / ntfy channels, if any are set up.
    func pushAlerts() async {
        guard let client, !demoMode else { return }
        let urls = ChannelStore.load()
        guard !urls.isEmpty else { return }
        let market = self.market
        if let r = try? await client.run({ try $0.pushAlerts(market: market, channelUrls: urls) }), !r.errors.isEmpty {
            let text = L("Notifiche non inviate: ", "Notifications not sent: ") + r.errors.joined(separator: "; ")
            show(PlainErrorInfo(message: text, detail: nil), log: text)
        }
    }

    func saveChannels(_ urls: [String]) -> Bool {
        let clean = urls.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard clean.allSatisfy({ notificationChannelValid(url: $0) }) else {
            errorMessage = L("Indirizzo non valido: usa un webhook Discord o https://ntfy.sh/argomento.", "Invalid address: use a Discord webhook or https://ntfy.sh/topic.")
            return false
        }
        let ok = ChannelStore.save(clean)
        if !ok {
            errorMessage = L("Il Portachiavi non ha salvato gli indirizzi (bloccato, o permesso negato): restano quelli di prima.",
                             "The Keychain did not save the addresses (locked, or permission denied): the previous ones are kept.")
        }
        return ok
    }

    func testChannel(_ url: String) async {
        guard let client else { return }
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await client.run { try $0.testNotificationChannel(url: u) }
            status = L("Messaggio di prova inviato.", "Test message sent.")
            shownError = nil
        } catch {
            report(error)
        }
    }

    // ---------------------------------------------------- Battle.net link

    /// Opens Battle.net's login in the browser and imports every character
    /// of the account when the browser comes back.
    func linkBattleNet() async {
        guard let client, !linkingBattleNet else { return }
        guard let credentials = CredentialStore.load() else {
            errorMessage = L("Salva prima le chiavi API.", "Save the API keys first.")
            return
        }
        linkingBattleNet = true
        linkStopped = false
        defer { linkingBattleNet = false }
        let region = market.region
        do {
            let url = try await client.run { try $0.beginBattlenetLink(region: region, credentials: credentials) }
            guard let u = URL(string: url), u.scheme == "https", u.host == "oauth.battle.net" else {
                client.engine.cancelBattlenetLink()
                return
            }
            NSWorkspace.shared.open(u)
            status = L("Accedi a Battle.net nel browser…", "Log in to Battle.net in your browser…")
            let r = try await client.run { try $0.completeBattlenetLink(timeoutSecs: 300) }
            NSApp.activate(ignoringOtherApps: true)
            status = Lf("Account collegato: {account_characters} personaggi ({added} nuovi), {known_recipes} ricette note.", "Account linked: {account_characters} characters ({added} new), {known_recipes} known recipes.", ["account_characters": "\(r.accountCharacters)", "added": "\(r.added)", "known_recipes": "\(r.knownRecipes)"])
            shownError = nil
        } catch {
            // Stopped by the player: the status says so, it is no failure.
            if !linkStopped { report(error, doing: "battlenet") }
            status = L("Collegamento non completato.", "Link not completed.")
        }
        await reload()
    }

    /// Switches the app to another market (region, ruleset and house) and
    /// downloads its prices.
    func switchMarket(to m: MarketId) async {
        updateSettings(refresh: true) { s in
            s.region = m.region
            s.ruleset = m.ruleset
            s.house = m.house
        }
        await settingsWrite?.value
    }

    /// Opens the Production page on one character, in its faction's house.
    func openCrafting(characterId: String, faction: String) {
        craftingCharacter = characterId
        go(to: .crafting)
        let house = faction.lowercased()
        if house == "alliance" || house == "horde", market.house != "neutral", market.house != house {
            updateSettings(refresh: true) { $0.house = house }
        }
    }

    private var linkStopped = false

    func cancelBattleNetLink() {
        linkStopped = linkingBattleNet
        client?.engine.cancelBattlenetLink()
    }

    /// Refreshes levels, professions and known recipes from Battle.net now.
    func syncProfiles() async {
        guard let client, let credentials = CredentialStore.load() else { return }
        let region = market.region
        do {
            if let r = try await client.run({ try $0.syncProfiles(region: region, credentials: credentials, force: true) }) {
                status = Lf("Profili aggiornati: {updated} personaggi, {known_recipes} ricette note.", "Profiles refreshed: {updated} characters, {known_recipes} known recipes.", ["updated": "\(r.updated)", "known_recipes": "\(r.knownRecipes)"])
                if r.hidden > 0 {
                    status += " " + Lf("{hidden} senza profilo pubblico (sotto il livello 10 o nascosti).", "{hidden} without a public profile (below level 10 or hidden).", ["hidden": "\(r.hidden)"])
                }
            }
            shownError = nil
        } catch {
            report(error, doing: "battlenet")
        }
        await reload()
    }

    // -------------------------------------------------------- notifications

    private func notify(_ alerts: [AlertItem]) {
        guard settings?.notifications == true, !demoMode, Bundle.main.bundleIdentifier != nil else { return }
        let now = alerts.filter { $0.severity >= 2 }.sorted { $0.severity > $1.severity }
        let news = Notices.news(now.map { Notice(key: $0.noticeKey, title: $0.title, body: $0.detail) }, told: notifiedAlerts[marketKey] ?? [])
        notifiedAlerts[marketKey] = news.told
        var send = news.send
        if news.more > 0 {
            send.append(Notice(key: "more", title: Lf("Altri {n} avvisi", "{n} more alerts", ["n": "\(news.more)"]),
                               body: L("Li trovi nell'app, in Patrimonio › Panoramica.", "They are in the app, under Wealth › Overview.")))
        }
        guard !send.isEmpty else { return }
        let toSend = send
        let at = Int(Date().timeIntervalSince1970)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            for n in toSend {
                let content = UNMutableNotificationContent()
                content.title = n.title
                content.body = n.body
                center.add(UNNotificationRequest(identifier: "ac-\(n.key)-\(at)", content: content, trigger: nil))
            }
        }
    }

    /// Whether macOS refuses the app's notifications (System Settings ›
    /// Notifications): the switch in the app cannot say it by itself.
    @Published private(set) var notificationsRefused = false

    func lookAtNotifications() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let refused = s.authorizationStatus == .denied
            Task { @MainActor in
                if self.notificationsRefused != refused { self.notificationsRefused = refused }
            }
        }
    }
}

/// One check of the forecasts against the market's own saved prices: the
/// market it was made on, whether it is running, its report or its error,
/// and when it ended.
struct ForecastCheck {
    /// Days of history the check looks at.
    static let days: UInt32 = 30
    /// The fewest days of saved prices it needs: two weeks before the first
    /// forecast, and one to check it on.
    static let minDays = 15

    let market: MarketId
    var running: Bool
    var report: BacktestReport?
    var error: String?
    var at: Date?
}

/// The ranges of a market (`CalibrationInfo`): the market they belong to,
/// whether a measure is running, the tables as last measured or the error.
struct RangesCheck {
    let market: MarketId
    var running: Bool
    var info: CalibrationInfo?
    var error: String?
}

/// The lives of a market's auctions (`AuctionLivesInfo`): the market they
/// belong to, what the engine last measured or the error.
struct LivesCheck {
    let market: MarketId
    var info: AuctionLivesInfo?
    var error: String?
}

/// The message of an error as the engine wrote it for the user. Engine
/// errors describe themselves as `CapitalCore.CapitalError.Invalid(message:
/// "…")`: only the message is kept.
func readableError(_ error: Error) -> String {
    let text = error.localizedDescription
    if let start = text.range(of: "(message: \""), text.hasSuffix("\")"), start.upperBound <= text.index(text.endIndex, offsetBy: -2) {
        let inner = String(text[start.upperBound..<text.index(text.endIndex, offsetBy: -2)])
        return inner.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n")
    }
    return text
}

/// The kind of an engine error (`invalid`, `authentication`, `network`,
/// `storage`) from how it describes itself
/// (`CapitalCore.CapitalError.Network(message: "…")`); empty for any other
/// error. `plainError` reads it.
func errorKind(_ error: Error) -> String {
    let text = error.localizedDescription
    guard let start = text.range(of: "CapitalError."),
          let end = text.range(of: "(message:", range: start.upperBound..<text.endIndex)
    else { return "" }
    return String(text[start.upperBound..<end.lowerBound]).lowercased()
}
