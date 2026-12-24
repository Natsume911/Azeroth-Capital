import Foundation

/// The app's rules that need only what they are given: no engine, no window.
/// When the prices are asked for again, whether a save of the game is new,
/// what a gold field holds, what a list without rows says, which alerts are
/// news, which folder of the game was chosen. In a file of their own because
/// a computer without macOS can run them (scripts/test_app_rules.py).

/// When the prices are asked for next, as a moment on the clock: a timer
/// counts only the time the Mac is awake, and knows nothing of an answer.
struct RefreshClock {
    enum Answer {
        /// The source answered (new prices, or none newer).
        case answered
        /// Asked too soon: the engine says from when.
        case tooSoon(Date?)
        case failed
    }

    /// The first wait after a failed download; each failure doubles it.
    static let firstRetry: TimeInterval = 5 * 60
    /// The shortest interval the settings allow.
    static let shortestInterval: TimeInterval = 15 * 60

    private(set) var next: Date?
    private(set) var failures = 0

    /// The settings' minutes, as the clock counts them.
    static func interval(minutes: UInt32) -> TimeInterval {
        max(shortestInterval, TimeInterval(minutes) * 60)
    }

    /// 5 minutes after the first failure, then 10, 20, 40, never more than
    /// the interval.
    static func retry(failures: Int, interval: TimeInterval) -> TimeInterval {
        let doublings = Double(min(max(failures, 1), 10) - 1)
        return min(firstRetry * pow(2, doublings), interval)
    }

    mutating func note(_ answer: Answer, now: Date, interval: TimeInterval) {
        switch answer {
        case .answered:
            failures = 0
            next = now.addingTimeInterval(interval)
        case .tooSoon(let from):
            // Within the interval whatever the engine holds: a moment noted
            // while the computer's clock was ahead can be days away.
            let latest = now.addingTimeInterval(interval)
            next = min(max(from ?? latest, now.addingTimeInterval(60)), latest)
        case .failed:
            failures += 1
            next = now.addingTimeInterval(Self.retry(failures: failures, interval: interval))
        }
    }

    /// Whether the prices are to be asked for now: the moment has come, or
    /// it is further away than any wait (the clock was put back).
    func isDue(now: Date, interval: TimeInterval) -> Bool {
        guard let next else { return true }
        return now >= next || next.timeIntervalSince(now) > interval + 60
    }

    /// The interval was changed in the settings: a wait longer than the new
    /// one is cut to it.
    mutating func shorten(to interval: TimeInterval, now: Date) {
        if let next, next.timeIntervalSince(now) > interval { self.next = now.addingTimeInterval(interval) }
    }
}

enum Moments {
    /// Whether something done every `every` seconds is due: never done, long
    /// enough ago, or noted by a clock that was ahead.
    static func isDue(last: Date?, every: TimeInterval, now: Date) -> Bool {
        guard let last, last <= now else { return true }
        return now.timeIntervalSince(last) >= every
    }

    /// Whether the game's save written at `saved` is to be read: newer than
    /// the last one read, and three seconds old (the game may still be
    /// writing it). A last one in the future was noted while the computer's
    /// clock was ahead: it counts as none, or no save would be new until
    /// real time caught up.
    static func isNewSave(_ saved: Date, last: Date?, now: Date) -> Bool {
        guard now.timeIntervalSince(saved) > 3 else { return false }
        guard let last, last <= now else { return true }
        return saved > last
    }
}

/// What a gold field holds: nothing, an amount, or a text that is not one
/// (the field turns red and the button beside it goes off).
enum MoneyEntry: Equatable {
    case empty
    case amount(Int64)
    case unreadable

    /// `held`: the amount the field was given, and `shown` how it is
    /// written. A field left as it was keeps it to the copper: what is
    /// written leaves the small coins out of a large amount.
    static func read(_ text: String, held: Int64?, shown: (Int64) -> String, parse: (String) -> Int64?) -> MoneyEntry {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { return .empty }
        if let held, typed == shown(held) { return .amount(held) }
        guard let copper = parse(typed), copper >= 0 else { return .unreadable }
        return .amount(copper)
    }
}

/// Why a list has no rows. "Nothing to do" is said only for the last one:
/// before the answer, after a failure or without prices nobody knows.
enum EmptyReason {
    case loading, failed, noPrices, nothing

    /// `answered`: the engine gave this list, however long. `needsPrices`:
    /// a list the auction house's prices make.
    static func of(answered: Bool, failed: Bool, prices: Bool, needsPrices: Bool = true) -> EmptyReason {
        if needsPrices && answered && !prices { return .noPrices }
        if answered { return .nothing }
        return failed ? .failed : .loading
    }
}

/// An alert as the notifications need it. `key`: what makes it the same
/// alert from one look to the next (never its words, whose hours change).
struct Notice: Equatable {
    let key: String
    let title: String
    let body: String
}

enum Notices {
    /// More than three at once are the first two and how many are left.
    static let most = 3

    /// What is news among the alerts of now (`current`, the most important
    /// first) and what to remember for the next look. `told`: the ones
    /// already notified. One that is gone is forgotten, so it is news again
    /// when it comes back; two of the same item at once are two.
    static func news(_ current: [Notice], told: Set<String>) -> (send: [Notice], more: Int, told: Set<String>) {
        var seen: [String: Int] = [:]
        var fresh: [Notice] = []
        var now = Set<String>()
        for n in current {
            let count = (seen[n.key] ?? 0) + 1
            seen[n.key] = count
            let key = "\(n.key)#\(count)"
            now.insert(key)
            if !told.contains(key) { fresh.append(Notice(key: key, title: n.title, body: n.body)) }
        }
        guard fresh.count > most else { return (fresh, 0, now) }
        return (Array(fresh.prefix(most - 1)), fresh.count - (most - 1), now)
    }
}

enum GamePath {
    /// The game's own folder from the one chosen: `_forever_`, or the
    /// `_forever_` inside World of Warcraft, the folder players know. Nil:
    /// neither.
    static func forever(from chosen: URL, isGame: (URL) -> Bool) -> URL? {
        if isGame(chosen) { return chosen }
        let inside = chosen.appendingPathComponent("_forever_", isDirectory: true)
        return isGame(inside) ? inside : nil
    }
}
