import CapitalCore
import Foundation

/// Where a player stands between the first launch and the first plan, worked
/// out in one place (no page guesses it): what the first window proposes,
/// what Today opens with, what the "Connect the game" card asks next, which
/// setup step a page may still name, and when the question about sharing
/// results may be put. The Windows app's desktop/src/start.ts is the same
/// (scripts/desktop-start-check.ts tests those rules).
enum Start {
    /// What is known at a moment (`AppModel.startFacts`).
    struct Facts {
        var demo: Bool
        /// The app is downloading or working.
        var busy: Bool
        /// Nil: the engine has not answered yet.
        var data: Dashboard?
        /// The game's folder is known.
        var folder: Bool
        /// It was chosen once and is not there now (its disk unplugged).
        var folderAway: Bool
        /// `unknown`, `missing`, `outdated`, `world_missing` or `current`.
        var addon: String
        /// The app reads the game's saves by itself.
        var autoSync: Bool
    }

    /// A character the addon read: gold, bags, recipes. One known only from
    /// its Battle.net profile has none of these, so nothing can be planned
    /// for it.
    static func hasCharacter(_ d: Dashboard?) -> Bool {
        d?.characters.contains { !$0.profileOnly } ?? false
    }

    /// What Today opens with: `loading` while the engine has not answered
    /// (then no page says that something is missing), `connect` without a
    /// character, `ready` otherwise.
    enum Stage: String {
        case loading, connect, ready
    }

    static func stage(_ f: Facts) -> Stage {
        if f.demo { return .ready }
        if f.data == nil { return .loading }
        return hasCharacter(f.data) ? .ready : .connect
    }

    /// What the card's button does now: `connect` (the game's folder, the
    /// addon in it), `read` (the addon is there and the player reads the
    /// saves by hand), `wait` (the rest is done in game: nothing to press
    /// here).
    enum ConnectStep {
        case connect, read, wait
    }

    static func connectStep(_ f: Facts) -> ConnectStep {
        if !f.folder || f.folderAway || f.addon != "current" { return .connect }
        return f.autoSync ? .wait : .read
    }

    /// The prices' line on the card: in, on their way, or not there (the
    /// download failed or was never made).
    enum PricesStep {
        case arrived, coming, missing
    }

    static func pricesStep(_ f: Facts) -> PricesStep {
        if (f.data?.quoteCount ?? 0) > 0 { return .arrived }
        return f.busy || f.data == nil ? .coming : .missing
    }

    /// The setup step a page may name as the next move of a player who has a
    /// character: never while the answer is not in, never the prices while
    /// they are being downloaded.
    enum Need {
        case prices, addon
        /// The addon is in the game, older than the app's or without its
        /// world catalogue.
        case update
        /// The game's folder is not there: nothing to install, only to find.
        case folder
    }

    static func setupNeed(_ f: Facts) -> Need? {
        guard stage(f) == .ready, !f.demo, let d = f.data else { return nil }
        if d.quoteCount == 0 { return f.busy ? nil : .prices }
        if f.folderAway { return .folder }
        // `unknown`: not looked at yet, said only once it is known.
        if !f.folder || f.addon == "missing" { return .addon }
        return ["outdated", "world_missing"].contains(f.addon) ? .update : nil
    }

    /// The region proposed the first time, from the computer's time zone: a
    /// wrong region means wrong prices. Oceania plays on the American realms.
    static func regionGuess(_ timeZone: String) -> String {
        if timeZone == "Asia/Seoul" { return "kr" }
        if ["Asia/Taipei", "Asia/Hong_Kong", "Asia/Macau"].contains(timeZone) { return "tw" }
        if ["Pacific/Auckland", "Pacific/Honolulu"].contains(timeZone) { return "us" }
        if ["America/", "US/", "Canada/", "Australia/"].contains(where: { timeZone.hasPrefix($0) }) { return "us" }
        return "eu"
    }

    /// Today's big cards, from the top: the goal chosen from the presets,
    /// the one with an amount, a day or a profession of the player's own,
    /// the day's plan.
    enum TodayCard: Hashable {
        case goal, other, plan
    }

    /// Their order. A goal that is set stays over the plan; the form of one
    /// that is not comes after it, so the page opens on what to do, unless
    /// there is nothing to do today (`lines`: the plan's, nil until it is
    /// in). `goal` nil: not answered yet, its place is kept. The other's
    /// form is right after the first one's, whose link opens it.
    static func todayCards(goal: Bool?, other: Bool, lines: Int?) -> [TodayCard] {
        var over: [TodayCard] = []
        var under: [TodayCard] = []
        if goal == false { under.append(.goal) } else { over.append(.goal) }
        if other || goal != false { over.append(.other) } else { under.append(.other) }
        return lines == 0 ? over + under + [.plan] : over + [.plan] + under
    }

    /// Whether a character whose own house is `home` (`eu/normal/alliance`)
    /// trades in `m`: that house, or the neutral one beside it.
    static func tradesIn(_ home: String?, _ m: MarketId) -> Bool {
        guard let home else { return false }
        let own = "\(m.region)/\(m.ruleset)/"
        return home.hasPrefix(own) && (m.house == "neutral" || home == own + m.house)
    }

    /// Whether the plan's list reaches the game with nothing to press: the
    /// app writes it after each save and each new price, for the character
    /// it picks itself, on the house of the one played last (`played`; none
    /// seen yet: the house in use).
    static func listGoesByItself(_ f: Facts, character: String?, played: MarketId?, market m: MarketId) -> Bool {
        if f.demo || !f.autoSync || !f.folder || f.folderAway || character != nil { return false }
        guard ["current", "outdated", "world_missing"].contains(f.addon) else { return false }
        guard let played else { return true }
        return played.region != m.region || played.ruleset != m.ruleset || played.house == m.house
    }

    /// Whether Today asks to share results: only when sharing is open, never
    /// again after an answer, never in the demo, and not before there is a
    /// result of the player's own to share: `cards`, how many a yes would
    /// send now (a goal just set, or a sale of a month ago, makes none).
    static func asksToShare(_ s: ShareStatus?, demo: Bool, cards: Int?) -> Bool {
        guard let s, let cards, !demo, s.open, !s.asked else { return false }
        return cards > 0
    }

    /// A change under this (percent) is not a move worth a line.
    private static let moveMin = 3.0
    /// Beyond these a price did not move: it was, or is, one listing at a
    /// wrong price (as the engine's market trend).
    private static let riseMax = 200.0
    private static let fallMax = -90.0
    /// With fewer listings one seller makes the price.
    private static let moveListings: UInt32 = 20

    /// The day's big moves: the `n` largest rises, then the `n` largest
    /// falls, of `rows`, the items the most gold changes hands for: among
    /// all the items the largest changes are those of a few copper, where
    /// one listing makes the price.
    static func bigMoves(_ rows: [MarketRow], _ n: Int) -> [MarketRow] {
        let real = rows.filter { r in
            guard let c = r.change24h, c.isFinite else { return false }
            return r.auctions >= moveListings && c <= riseMax && c >= fallMax
        }
        let rises = real.filter { ($0.change24h ?? 0) >= moveMin }.sorted { ($0.change24h ?? 0) > ($1.change24h ?? 0) }
        let falls = real.filter { ($0.change24h ?? 0) <= -moveMin }.sorted { ($0.change24h ?? 0) < ($1.change24h ?? 0) }
        return Array(rises.prefix(n)) + Array(falls.prefix(n))
    }
}

extension AppModel {
    /// What the rules above read, as it stands now.
    var startFacts: Start.Facts {
        Start.Facts(demo: demoMode, busy: busy, data: dashboard, folder: wowFolder != nil, folderAway: folderAway, addon: addonStatus, autoSync: autoSync)
    }

    private static let stageKey = "startStage"

    /// What Today and the Overview open with. While the first answer is on
    /// its way, what the last launch ended with: the page does not change
    /// under the player's eyes a moment later.
    var shownStage: Start.Stage {
        let now = Start.stage(startFacts)
        let last = UserDefaults.standard.string(forKey: Self.stageKey)
        return now == .loading && last == Start.Stage.connect.rawValue ? .connect : now
    }

    /// Kept for the next launch once the engine has answered.
    func rememberStage() {
        let now = Start.stage(startFacts)
        guard !demoMode, now != .loading else { return }
        UserDefaults.standard.set(now.rawValue, forKey: Self.stageKey)
    }

    /// What an empty page offers: before the addon is in the game, "Connect
    /// the game" (on Today); after, the game's latest save read again.
    var gameAction: (title: String, run: () -> Void) {
        if !demoMode, Start.connectStep(startFacts) == .connect {
            return (title: L("Collega il gioco", "Connect the game"), run: { self.go(to: .today) })
        }
        return (title: L("Importa dal gioco", "Import from the game"), run: { Task { await self.importFromGame() } })
    }

    /// The card's one button: the game's folder, asked for when it is not
    /// known (the system lets the app into a folder only when the player
    /// chooses it) or not there, then the addon put in it, unless the game
    /// has it already.
    func connectGame() async {
        if folderAway {
            chooseGameFolder()
            // (Cancelled, or not the game's: said already.)
            if folderAway { return }
        }
        guard ensureFolder() != nil else { return }
        if addonStatus != "current" { await installAddon() }
    }
}
