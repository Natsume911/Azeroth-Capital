import Foundation

// The checks of Rules.swift (Sources/AzerothCapital/Support), compiled with
// it alone by scripts/test_app_rules.py.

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
        memory()
        entries()
        lists()
        notices()
        folders()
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
        // A number alone is gold, and the field says so beside it.
        func long(_ c: Int64) -> String { "\(c)c" }
        func bare(_ t: String) -> Int64? { Int64(t).map { $0 * 10_000 } ?? parse(t) }
        func said(_ t: String) -> String? { MoneyEntry.understood(t, short: shown, long: long, parse: bare) }
        check(said("250") == "250g", "a number alone")
        check(said("250g") == nil && said("250 G") == nil, "written with its coin: nothing to add")
        check(said("") == nil && said("abc") == nil, "nothing understood")
        check(MoneyEntry.exact(120_000, short: shown, long: long, parse: bare) == "12g", "short where it says it all")
        check(MoneyEntry.exact(123_456, short: shown, long: long, parse: bare) == "123456c", "every coin where the short one leaves some out")
    }

    static func memory() {
        PageMemory.now = [:]
        check(PageMemory.value("a.tab", else: "plan") == "plan", "nothing kept: where the page starts")
        PageMemory.now["a.tab"] = "stock"
        PageMemory.now["a.budget"] = Int64?.none as Any
        check(PageMemory.value("a.tab", else: "plan") == "stock", "the tab left")
        check(PageMemory.value("a.budget", else: Int64?.some(5)) == nil, "kept as none is none")
        PageMemory.now["a.budget"] = Int64?.some(7) as Any
        check(PageMemory.value("a.budget", else: Int64?.none) == 7, "an amount")
        check(PageMemory.value("a.tab", else: 3) == 3, "a value of another kind is not taken")
        // Asked again each hour once the prices are old; never before.
        let now = Date(timeIntervalSince1970: 1_000_000)
        func hours(_ h: Double) -> Int { oldHours(1_000_000 - Int64(h * 3_600), now: now) }
        check(hours(0) == 0 && hours(2.9) == 0 && hours(-5) == 0, "fresh prices")
        check(hours(3) == 3 && hours(3.9) == 3 && hours(30.5) == 30, "old prices, by the hour")
        check(oldHours(nil, now: now) == 0, "no prices")
    }

    static func entries() {
        func of(_ t: String, _ picked: (id: UInt32, name: String)?, _ found: [(id: UInt32, exact: Bool)]?) -> EntryItem {
            EntryItem.of(typed: t, picked: picked, found: found)
        }
        check(of("", nil, []) == .unknown && of("Silk Cloth", nil, nil) == .unknown, "nothing known yet")
        check(of("Silk Cloth", (4306, "Silk Cloth"), nil) == .known(4306), "picked from the list")
        check(of("Silk", (4306, "Silk Cloth"), []) == .nobody, "changed after the pick")
        check(of(" silk cloth ", nil, [(4306, true), (14047, false)]) == .known(4306), "the whole name typed")
        check(of("silk", nil, [(4306, false)]) == .nobody, "a part of a name is no item")
        check(of("Pattern", nil, [(1, true), (2, true)]) == .several, "two with one name")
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
}
