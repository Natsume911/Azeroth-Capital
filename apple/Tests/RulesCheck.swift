import Foundation

// The checks of Rules.swift and DataFiles.swift (Sources/AzerothCapital/
// Support), compiled with those two alone by scripts/test_app_rules.py.

@main
struct RulesCheck {
    static var failed = 0

    static func check(_ ok: Bool, _ what: String, line: Int = #line) {
        guard !ok else { return }
        failed += 1
        print("  FAILED (line \(line)): \(what)")
    }

    static func main() {
        refreshes()
        moments()
        money()
        lists()
        notices()
        folders()
        dataFiles()
        if failed > 0 {
            print("\(failed) checks failed")
            exit(1)
        }
        print("The Mac app's rules: ok")
    }

    static let hour: TimeInterval = 3_600
    static let now = Date(timeIntervalSince1970: 1_790_000_000)

    static func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

    static func refreshes() {
        var c = RefreshClock()
        check(c.isDue(now: now, interval: hour), "never asked: due")
        // A failure: 5 minutes, then 10, 20, 40, then the interval.
        for minutes in [5.0, 10, 20, 40, 60, 60] {
            c.note(.failed, now: now, interval: hour)
            check(c.next == at(minutes), "retry after \(minutes) minutes")
        }
        check(!c.isDue(now: at(59), interval: hour), "not before the moment")
        check(c.isDue(now: at(60), interval: hour), "at the moment")
        c.note(.answered, now: now, interval: hour)
        check(c.next == at(60) && c.failures == 0, "back to the interval after an answer")
        c.note(.failed, now: now, interval: hour)
        check(c.next == at(5), "the retries start over")
        // A short interval is never passed.
        var short = RefreshClock()
        for _ in 0..<4 { short.note(.failed, now: now, interval: 15 * 60) }
        check(short.next == at(15), "never more than the interval")
        // A click after a failure, answered "too soon", leaves the count.
        c.note(.tooSoon(at(4)), now: now, interval: hour)
        check(c.next == at(4) && c.failures == 1, "the engine's own moment")
        c.note(.failed, now: now, interval: hour)
        check(c.next == at(10), "the second failure waits ten minutes")
        // A refresh by hand at 11:45, the interval's at 12:15: 12:45, not 13:15.
        c.note(.answered, now: now, interval: hour)
        c.note(.tooSoon(at(30)), now: now, interval: hour)
        check(c.next == at(30), "too soon: from the last download, not from now")
        // The clock was days ahead when the engine noted its last try.
        c.note(.tooSoon(at(3 * 24 * 60)), now: now, interval: hour)
        check(c.next == at(60), "never further than the interval")
        c.note(.tooSoon(at(-5)), now: now, interval: hour)
        check(c.next == at(1), "never in the past")
        // The clock put back after the answer.
        c.note(.answered, now: at(3 * 24 * 60), interval: hour)
        check(c.isDue(now: now, interval: hour), "a moment further than any wait is due")
        // After a night asleep the moment is simply past.
        c.note(.answered, now: now, interval: hour)
        check(c.isDue(now: at(20 * 60), interval: hour), "due at wake")
        c.shorten(to: 15 * 60, now: now)
        check(c.next == at(15), "a shorter interval counts at once")
        c.shorten(to: hour, now: now)
        check(c.next == at(15), "a longer one from the next answer")
        check(RefreshClock.interval(minutes: 5) == 15 * 60 && RefreshClock.interval(minutes: 60) == hour, "minutes")
    }

    static func moments() {
        let day = 24 * hour
        check(Moments.isDue(last: nil, every: day, now: now), "never done")
        check(!Moments.isDue(last: at(-23 * 60), every: day, now: now), "done today")
        check(Moments.isDue(last: at(-24 * 60), every: day, now: now), "done yesterday")
        check(Moments.isDue(last: at(10), every: day, now: now), "done by a clock that was ahead")

        check(Moments.isNewSave(at(-1), last: nil, now: now), "the first save")
        check(Moments.isNewSave(at(-1), last: at(-60), now: now), "a newer save")
        check(!Moments.isNewSave(at(-1), last: at(-1), now: now), "the save already read")
        check(!Moments.isNewSave(now.addingTimeInterval(-2), last: at(-60), now: now), "still being written")
        check(Moments.isNewSave(at(-1), last: at(3 * 24 * 60), now: now), "a last sync in the future is none")
        check(!Moments.isNewSave(at(3 * 24 * 60), last: at(3 * 24 * 60), now: now), "a save from the future is not read over and over")
    }

    static func money() {
        // As the app writes it: no copper from one gold up.
        func shown(_ c: Int64) -> String { c >= 10_000 ? "\(c / 10_000)g" : "\(c)c" }
        func parse(_ t: String) -> Int64? {
            guard let n = Int64(t.dropLast()) else { return nil }
            return t.hasSuffix("g") ? n * 10_000 : (t.hasSuffix("c") ? n : nil)
        }
        func read(_ t: String, _ held: Int64? = nil) -> MoneyEntry { MoneyEntry.read(t, held: held, shown: shown, parse: parse) }
        check(read("") == .empty && read("  ") == .empty, "nothing typed")
        check(read("5g") == .amount(50_000) && read(" 5g ") == .amount(50_000), "an amount")
        check(read("5 gold coins") == .unreadable && read("-5g") == .unreadable, "not an amount")
        check(read("12g", 123_456) == .amount(123_456), "left as it was: exact")
        check(read("13g", 123_456) == .amount(130_000), "changed: what is written")
    }

    static func lists() {
        check(EmptyReason.of(answered: false, failed: false, prices: false) == .loading, "loading")
        check(EmptyReason.of(answered: false, failed: true, prices: true) == .failed, "failed")
        check(EmptyReason.of(answered: false, failed: true, prices: false) == .failed, "failed, whatever the prices")
        check(EmptyReason.of(answered: true, failed: false, prices: false) == .noPrices, "an empty answer without prices")
        check(EmptyReason.of(answered: true, failed: false, prices: true) == .nothing, "really none")
        check(EmptyReason.of(answered: true, failed: true, prices: true) == .nothing, "the last answer stands after a failure")
        check(EmptyReason.of(answered: true, failed: false, prices: false, needsPrices: false) == .nothing, "a list that needs no prices")
    }

    static func notices() {
        func n(_ key: String) -> Notice { Notice(key: key, title: key, body: "") }
        let first = Notices.news([n("sold-1")], told: [])
        check(first.send.map(\.title) == ["sold-1"] && first.more == 0, "a new one")
        check(Notices.news([n("sold-1")], told: first.told).send.isEmpty, "told once")
        check(Notices.news([n("sold-1"), n("sold-1")], told: first.told).send.count == 1, "a second sale of the same item")
        let gone = Notices.news([], told: first.told)
        check(gone.told.isEmpty && Notices.news([n("sold-1")], told: gone.told).send.count == 1, "gone and back is news")
        let six = Notices.news((1...6).map { n("i\($0)") }, told: [])
        check(six.send.map(\.title) == ["i1", "i2"] && six.more == 4 && six.told.count == 6, "six: two and four more")
        let three = Notices.news((1...3).map { n("i\($0)") }, told: [])
        check(three.send.count == 3 && three.more == 0, "three are three")
    }

    static func folders() {
        let wow = URL(fileURLWithPath: "/Applications/World of Warcraft", isDirectory: true)
        let forever = wow.appendingPathComponent("_forever_", isDirectory: true)
        func isGame(_ url: URL) -> Bool { url.path == forever.path }
        check(GamePath.forever(from: forever, isGame: isGame)?.path == forever.path, "_forever_ itself")
        check(GamePath.forever(from: wow, isGame: isGame)?.path == forever.path, "the folder that holds it")
        check(GamePath.forever(from: URL(fileURLWithPath: "/Applications"), isGame: isGame) == nil, "neither")
    }

    static func dataFiles() {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("rules-\(UUID().uuidString)", isDirectory: true)
        let backups = folder.appendingPathComponent("backups", isDirectory: true)
        let db = folder.appendingPathComponent("capital.sqlite")
        defer { try? fm.removeItem(at: folder) }
        func write(_ text: String, _ url: URL) { try? Data(text.utf8).write(to: url) }
        func read(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
        do {
            try fm.createDirectory(at: backups, withIntermediateDirectories: true)
        } catch {
            check(false, "\(error)")
            return
        }
        check(DataFiles.newestCopy(of: db) == nil, "no copy")
        let good = "SQLite format 3\u{0}"
        write(good + "old", backups.appendingPathComponent("capital-1790000000-daily-v31.sqlite"))
        write(good + "new", backups.appendingPathComponent("capital-1790086400-update-v31.sqlite"))
        // The newest of all is damaged too; another database's is not ours.
        write("nothing", backups.appendingPathComponent("capital-1790172800-daily-v31.sqlite"))
        write(good, backups.appendingPathComponent("demo-1790259200-daily-v31.sqlite"))
        guard let first = DataFiles.newestCopy(of: db) else { return check(false, "a copy") }
        check(first.at == Date(timeIntervalSince1970: 1_790_086_400), "the newest that is a database")
        check(DataFiles.newestCopy(of: db, skipping: [first.url])?.at == Date(timeIntervalSince1970: 1_790_000_000), "then the one before")
        write("damaged", db)
        write("journal", URL(fileURLWithPath: db.path + "-wal"))
        do {
            try DataFiles.replace(db, with: first.url, now: now)
            check(read(db) == good + "new", "the copy in its place")
            let aside = folder.appendingPathComponent("capital-damaged-1790000000.sqlite")
            check(read(aside) == "damaged" && read(URL(fileURLWithPath: aside.path + "-wal")) == "journal", "the damaged file and its journal kept beside it")
            check(!fm.fileExists(atPath: db.path + "-wal"), "no old journal beside the copy")
            try DataFiles.replace(db, with: nil, now: now.addingTimeInterval(60))
            check(!fm.fileExists(atPath: db.path), "without a copy: empty data")
        } catch {
            check(false, "\(error)")
        }
    }
}
