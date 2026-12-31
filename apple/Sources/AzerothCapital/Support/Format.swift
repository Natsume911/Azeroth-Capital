import AppKit
import SwiftUI
import CapitalCore

/// One format per kind of number (UX rule R9): money as coins, never as
/// decimal gold; decimals with the separator of the app's language
/// ("26,3" in Italian); days as "gg" in Italian, never "g" (g is gold);
/// one helper for percentages.
enum Fmt {
    /// The locale of the language chosen in Settings (not the system's).
    static var locale: Locale { Lang.locale }

    /// `12g 04s 56c`, zero-padded as the engine writes it (capital-core
    /// `format_money`, the thousands of gold grouped), with the language's
    /// coin letters: for plain text that leaves the screen (CSV,
    /// clipboard). On screen use `coins`.
    static func money(_ copper: Int64) -> String {
        let sign = copper < 0 ? "-" : ""
        let v = copper.magnitude
        let g = v / 10_000, s = (v / 100) % 100, c = v % 100
        let k = Lang.coinLetters
        let two = { (n: UInt64) -> String in n < 10 ? "0\(n)" : "\(n)" }
        if g > 0 {
            let digits = Array(String(g))
            var grouped = ""
            for (i, ch) in digits.enumerated() {
                if i > 0 && (digits.count - i) % 3 == 0 { grouped += "\u{202F}" }
                grouped.append(ch)
            }
            return sign + grouped + k.gold + " " + two(s) + k.silver + " " + two(c) + k.copper
        }
        if s > 0 { return sign + "\(s)" + k.silver + " " + two(c) + k.copper }
        return sign + "\(c)" + k.copper
    }

    /// An amount as a gold field writes it (`MoneyEntry.exact`).
    static func exactCoins(_ copper: Int64) -> String {
        MoneyEntry.exact(copper, short: { coins($0) }, long: { money($0) }, parse: { parseMoney($0) })
    }

    /// An amount the player typed (`250g`, `12g 50s`, `1,5g`; a number alone
    /// is gold), the language's coin letters too (`12po 50pa` in French, `5k`
    /// in German), as the engine parses it.
    static func parseMoney(_ text: String) -> Int64? {
        let k = Lang.coinLetters
        var t = text.lowercased()
        let letters = [(k.gold.lowercased(), "g"), (k.silver.lowercased(), "s"), (k.copper.lowercased(), "c")]
            .filter { $0.0 != $0.1 && !$0.0.isEmpty }
            .sorted { $0.0.count > $1.0.count }
        for (from, to) in letters {
            t = t.replacingOccurrences(of: "(\\d)\\s*" + NSRegularExpression.escapedPattern(for: from) + "(?![a-z])", with: "$1" + to, options: .regularExpression)
        }
        return CapitalCore.parseMoney(text: t)
    }
    static func money(_ copper: Int64?) -> String { copper.map(money) ?? "—" }

    /// An amount as `Text(coins:)` shows it, without the coin colours, for
    /// sentences and tooltips: `12g 34s`, `34s 5c`, `1.234g`.
    static func coins(_ copper: Int64) -> String {
        let sign = copper < 0 ? "−" : ""
        let v = copper.magnitude
        let g = v / 10_000, s = (v / 100) % 100, c = v % 100
        let k = Lang.coinLetters
        if g >= 1_000 { return sign + int(g) + k.gold }
        if g > 0 { return sign + "\(g)\(k.gold)" + (s > 0 ? " \(s)\(k.silver)" : "") }
        if s > 0 { return sign + "\(s)\(k.silver)" + (c > 0 ? " \(c)\(k.copper)" : "") }
        return sign + "\(c)\(k.copper)"
    }

    static func coins(_ copper: Int64?) -> String {
        guard let copper else { return "—" }
        return coins(copper)
    }

    /// `+12g 34s` for a gain, `−3s` for a loss.
    static func signedCoins(_ copper: Int64) -> String {
        (copper > 0 ? "+" : "") + coins(copper)
    }

    /// An amount as a row shows it, never more than two coins: from 1g gold
    /// and silver (`1g 44s`, the thousands grouped), under 1g silver only
    /// (`61s`), under 1s copper (`45c`). Cut, not rounded, as the coins are;
    /// `signed` writes the `+` of a gain. Full coins stay in tooltips and
    /// detail panes. The Windows app writes the same (`compactCoins`).
    static func compactCoins(_ copper: Int64, signed: Bool = false) -> String {
        let v = copper.magnitude
        let sign = copper < 0 ? "−" : (signed && copper > 0 ? "+" : "")
        let g = v / 10_000, s = (v / 100) % 100
        let k = Lang.coinLetters
        if g > 0 { return sign + int(g) + k.gold + (s > 0 ? " \(s)\(k.silver)" : "") }
        if s > 0 { return sign + "\(s)\(k.silver)" }
        return sign + "\(v)\(k.copper)"
    }

    /// A sum as the end of a list says it: `circa 3 g` / `about 3g` from 1g
    /// (whole gold, as the engine's sentences), under it the compact coins
    /// (`circa 45s`).
    /// `signed`: a gain written with its +, as a loss with its − (a figure
    /// is never told by its colour alone).
    static func aboutAmount(_ copper: Int64, signed: Bool = false) -> String {
        let body: String
        if copper.magnitude >= 10_000 {
            let n = goldNumber(copper, signed: signed)
            body = Lf("{body} g", "{body}g", ["body": "\(n)"])
        } else {
            body = compactCoins(copper, signed: signed)
        }
        return Lf("circa {band}", "about {band}", ["band": "\(body)"])
    }

    // ------------------------------------------------------------ outcomes

    /// Copper to whole gold, halves away from zero: the rounding of the
    /// head figure (outcome.rs `whole_gold`, the addon's `T.Gold`).
    static func wholeGold(_ copper: Int64) -> Int64 {
        let g = Int64(clamping: (copper.magnitude + 5_000) / 10_000)
        return copper < 0 ? -g : g
    }

    /// Whole gold as a number with the language's grouping (`1.234` in
    /// Italian); `signed` writes the `+` of a gain, a loss has its `−`.
    private static func goldNumber(_ copper: Int64, signed: Bool) -> String {
        let n = wholeGold(copper)
        let sign = n < 0 ? "−" : (signed && n > 0 ? "+" : "")
        return sign + int(n.magnitude)
    }

    /// An amount of a range: from 1g up whole gold, with no silver or
    /// copper (`12g`), below it the coins (`40s`); `signed` writes the `+`
    /// of a gain.
    static func rangeCoins(_ copper: Int64, signed: Bool = false) -> String {
        if copper.magnitude >= 10_000 { return goldNumber(copper, signed: signed) + Lang.coinLetters.gold }
        let sign = copper < 0 ? "−" : (signed && copper > 0 ? "+" : "")
        return sign + coins(Int64(clamping: copper.magnitude))
    }

    /// Whether an outcome has its band: measured on the house's own prices
    /// (`market`), with its three figures.
    static func hasBand(_ o: OutcomeInfo?) -> Bool {
        guard let o else { return false }
        return o.evidence == "market" && o.p10 != nil && o.p50 != nil && o.p90 != nil
    }

    /// The median and the band that holds eight cases in ten, in compact
    /// money, in two parts for a big figure that puts the band under the
    /// median: `+4 g` and `(tra 1 e 6)` / `+4g` and `(1 to 6)` when the three
    /// are whole gold, else `+61s` and `(tra 13s e 1g 2s)`. The bounds carry
    /// their sign when the band reaches below zero (`(tra −40s e +3g 5s)`);
    /// `signed` writes the median's `+`. Nil without a band. The Windows app
    /// writes the same (`bandParts`).
    static func bandParts(_ o: OutcomeInfo?, signed: Bool = true) -> (median: String, range: String)? {
        guard let o, o.evidence == "market", let lo = o.p10, let mid = o.p50, let hi = o.p90 else { return nil }
        let crosses = lo < 0
        if [lo, mid, hi].allSatisfy({ $0.magnitude >= 10_000 }) {
            let m = goldNumber(mid, signed: signed)
            let l = goldNumber(lo, signed: crosses)
            let h = goldNumber(hi, signed: crosses)
            return (median: Lf("{body} g", "{body}g", ["body": "\(m)"]), range: Lf("(tra {lo} e {hi})", "({lo} to {hi})", ["lo": "\(l)", "hi": "\(h)"]))
        }
        let l = compactCoins(lo, signed: crosses)
        let h = compactCoins(hi, signed: crosses)
        return (median: compactCoins(mid, signed: signed), range: Lf("(tra {lo} e {hi})", "({lo} to {hi})", ["lo": "\(l)", "hi": "\(h)"]))
    }

    /// The band in words with its full coins, for a tooltip or a detail
    /// pane: `+61s 94c (tra 13s 70c e 1g 2s)`, the bounds signed when the
    /// band reaches below zero. Nil without a band.
    static func bandWords(_ o: OutcomeInfo?, signed: Bool = true) -> String? {
        guard let o, hasBand(o), let lo = o.p10, let mid = o.p50, let hi = o.p90 else { return nil }
        let crosses = lo < 0
        let l = crosses ? signedCoins(lo) : coins(lo)
        let h = crosses ? signedCoins(hi) : coins(hi)
        let m = signed ? signedCoins(mid) : coins(mid)
        return Lf("{mid} (tra {lo} e {hi})", "{mid} ({lo} to {hi})", ["mid": "\(m)", "lo": "\(l)", "hi": "\(h)"])
    }

    /// The figure a row shows: the median with a band, else the mean, else
    /// `fallback` (no outcome at all).
    static func median(_ o: OutcomeInfo?, fallback: Int64) -> Int64 {
        if let o, hasBand(o), let mid = o.p50 { return mid }
        return o?.mean ?? fallback
    }

    /// The loss odds that matter, from 2 in 10, as a row's small amber chip:
    /// `perde 2 su 10` (`loses 2 in 10`). Nil under 2 in 10 or without a
    /// band.
    static func lossChip(_ o: OutcomeInfo?) -> String? {
        guard let o, hasBand(o), let n = o.lossTenths, n >= 2 else { return nil }
        if n >= 10 { return L("perde quasi sempre", "almost always loses") }
        return Lf("perde {loss_tenths} su 10", "loses {loss_tenths} in 10", ["loss_tenths": "\(n)"])
    }

    /// `lossOdds` only when it matters (from 2 in 10), for the line under a
    /// big figure.
    static func lossLine(_ o: OutcomeInfo?) -> String? {
        guard let o, hasBand(o), let n = o.lossTenths, n >= 2 else { return nil }
        return lossOdds(o)
    }

    /// What a row's tooltip says of its outcome, line by line: the band with
    /// its full coins, how often it loses (with `loss`), the player's own
    /// results behind it; or the mean with why there is no band; `fallback`
    /// with no outcome at all.
    static func outcomeTip(_ o: OutcomeInfo?, fallback: Int64, signed: Bool = true, loss: Bool = true) -> [String] {
        if let words = bandWords(o, signed: signed) {
            let odds: String? = loss ? lossOdds(o) : nil
            let lines: [String?] = [words, odds, ownTag(o)]
            return lines.compactMap { $0 }
        }
        let value = o?.mean ?? fallback
        let text = signed ? signedCoins(value) : coins(value)
        if let tag = evidenceTag(o) { return [text + " · " + tag] }
        return [text]
    }

    /// Why an outcome has no band, as its small tag (nil with a band, or
    /// with no outcome at all).
    static func evidenceTag(_ o: OutcomeInfo?) -> String? {
        guard let o, !hasBand(o) else { return nil }
        switch o.evidence {
        case "cannot_estimate": return L("non stimabile", "cannot be estimated")
        case "not_measured": return L("non misurato", "not measured")
        default: return L("stima iniziale", "first estimate")
        }
    }

    /// How often an action with a band loses gold: `perde 2 volte su 10`
    /// (nil without a band: never a percentage, never "sure").
    static func lossOdds(_ o: OutcomeInfo?) -> String? {
        guard let o, hasBand(o), let n = o.lossTenths else { return nil }
        return timesInTen(n, verb: L("perde", "loses"))
    }

    /// The player's own results behind a band, as its small tag beside it:
    /// `tarato su 43 tuoi lotti` / `tue vendite` / `tue aste` (`tuned on 43
    /// of your batches` / `sales` / `auctions`), `verificato: 24 su 30 nella
    /// fascia` (`checked: 24 of 30 inside the range`). Nil without a band,
    /// or while the player's results do not bear on it yet. The Windows app
    /// writes the same (`format.ts`).
    static func ownTag(_ o: OutcomeInfo?) -> String? {
        guard let o, hasBand(o), o.ownCases > 0 else { return nil }
        let n = int(o.ownCases)
        switch o.ownLevel {
        case "tuned":
            switch o.ownUnit {
            case "sales": return Lf("tarato su {n} tue vendite", "tuned on {n} of your sales", ["n": "\(n)"])
            case "auctions": return Lf("tarato su {tuned_on} tue aste", "tuned on {tuned_on} of your auctions", ["tuned_on": "\(n)"])
            default: return Lf("tarato su {n} tuoi lotti", "tuned on {n} of your batches", ["n": "\(n)"])
            }
        case "checked":
            let inside = int(o.ownInside)
            return Lf("verificato: {inside} su {n} nella fascia", "checked: {inside} of {n} inside the range", ["inside": "\(inside)", "n": "\(n)"])
        default:
            return nil
        }
    }

    /// A chance in tenths, as every page says it: `perde 2 volte su 10`,
    /// `perde 1 volta su 10` (`loses 1 time in 10`).
    static func timesInTen(_ n: UInt8, verb: String) -> String {
        if n == 0 { return Lf("{verb} meno di una volta su 10", "{verb} less than once in 10", ["verb": "\(verb)"]) }
        if n >= 10 { return Lf("{verb} più di 9 volte su 10", "{verb} more than 9 times in 10", ["verb": "\(verb)"]) }
        return n == 1 ? Lf("{verb} 1 volta su 10", "{verb} 1 time in 10", ["verb": "\(verb)"]) : Lf("{verb} {n} volte su 10", "{verb} {n} times in 10", ["verb": "\(verb)", "n": "\(n)"])
    }

    /// `12,5 %` in Italian, `12.5%` in English; a sign before a rise when
    /// `signed`.
    static func percent(_ value: Double?, signed: Bool = true, digits asked: Int? = nil) -> String {
        guard let v = value, v.isFinite else { return "—" }
        // From 100 on, no decimals unless asked for.
        let digits = asked ?? (abs(v) >= 100 ? 0 : 1)
        // The sign follows the value as shown: -0.04 at no decimals is "0 %".
        let scale = pow(10.0, Double(max(0, digits)))
        let shown = (v * scale).rounded() / scale
        let body = number(abs(v), digits: digits) + Lang.percentGap + "%"
        if shown < 0 { return "−" + body }
        return signed && shown > 0 ? "+" + body : body
    }

    /// A fraction as a percentage: 0.2 → `20 %`.
    static func ratio(_ value: Double) -> String {
        percent(value * 100, signed: false, digits: 0)
    }

    /// `26,3` in Italian, `26.3` in English, with the language's grouping.
    static func number(_ value: Double?, digits: Int = 1) -> String {
        guard let v = value, v.isFinite else { return "—" }
        return v.formatted(.number.precision(.fractionLength(max(0, digits))).locale(locale))
    }

    /// A count of two significant digits: 7, 43, 440, 1.200 (the website's
    /// `nice`, the Windows app's `twoDigits`).
    private static func twoDigits(_ v: Double) -> String {
        if v < 1 { return v < 0.5 ? "0" : "1" }
        var n = v.rounded()
        if n >= 100 {
            let scale = pow(10.0, Double(String(Int64(n)).count - 2))
            n = (n / scale).rounded() * scale
        }
        return int(Int64(n))
    }

    /// Sales a day said with the precision they have, never with a decimal
    /// (the website's `sales_words`, the Windows app's `Fmt.sales`): a
    /// table's cell under "Sold/day". Under ten sales a week, a word: "a
    /// few" from one a day, "rarely" below, "none" at zero.
    static func sales(_ value: Double?) -> String {
        guard let v = value, v.isFinite, v >= 0 else { return "—" }
        if v == 0 { return L("nessuno", "none") }
        if v * 7 < 10 { return v >= 1 ? L("pochi", "a few") : L("di rado", "rarely") }
        return twoDigits(v)
    }

    /// The same in a sentence: `about 40 a day (25–60)`, with the range of
    /// the usual days of the last week when the house's sales are measured
    /// (`ItemDetail.salesWeek`).
    static func salesLine(_ value: Double?, low: Double? = nil, high: Double? = nil) -> String {
        guard let v = value, v.isFinite, v >= 0 else { return "—" }
        if v == 0 { return L("nessuno visto", "none seen") }
        if v * 7 < 10 { return v >= 1 ? L("pochi al giorno", "a few a day") : L("di rado", "rarely") }
        var range = ""
        if let lo = low, let hi = high, twoDigits(lo) != twoDigits(hi) { range = " (\(twoDigits(lo))–\(twoDigits(hi)))" }
        return Lf("circa {rate} al giorno{range}", "about {rate} a day{range}", ["rate": "\(twoDigits(v))", "range": "\(range)"])
    }

    /// A count with the language's grouping: `17.042` in Italian.
    static func int<T: BinaryInteger>(_ value: T) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = locale
        return f.string(from: NSNumber(value: Int64(clamping: value))) ?? String(value)
    }

    /// The regions a market can be in, in the order of the pickers.
    static let regions = ["eu", "us", "kr", "tw"]

    /// A region by its key, as Settings and the welcome screen list it.
    static func region(_ slug: String) -> String {
        switch slug {
        case "eu": return L("Europa (EU)", "Europe (EU)")
        case "us": return L("Americhe (US)", "Americas (US)")
        case "kr": return L("Corea (KR)", "Korea (KR)")
        case "tw": return "Taiwan (TW)"
        default: return slug.uppercased()
        }
    }

    /// A playable race as the game names it (`Human`, `NightElf`, `Scourge`).
    static func race(_ token: String) -> String {
        let key = token.lowercased().filter { $0.isLetter }
        let names: [String: (String, String)] = [
            "human": ("Umano", "Human"), "dwarf": ("Nano", "Dwarf"), "nightelf": ("Elfo della notte", "Night Elf"),
            "gnome": ("Gnomo", "Gnome"), "orc": ("Orco", "Orc"), "undead": ("Non morto", "Undead"), "scourge": ("Non morto", "Undead"),
            "tauren": ("Tauren", "Tauren"), "troll": ("Troll", "Troll"),
        ]
        guard let n = names[key] else { return token }
        return L(n.0, n.1)
    }

    /// A continent of the Atlas: its data names continents in English, the
    /// one with an Italian name gets it here.
    static func continent(_ name: String) -> String {
        switch name {
        case "Eastern Kingdoms": return L("Regni Orientali", "Eastern Kingdoms")
        default: return name
        }
    }

    /// An auction house by its key.
    static func house(_ slug: String) -> String {
        switch slug.lowercased() {
        case "alliance": return L("Alleanza", "Alliance")
        case "horde": return L("Orda", "Horde")
        case "neutral": return "Blackwater"
        default: return slug.capitalized
        }
    }

    static func date(_ unix: Int64?) -> String {
        guard let u = unix else { return "—" }
        return date(Date(timeIntervalSince1970: TimeInterval(u)))
    }

    /// A day and an hour in the app's language (left alone, macOS writes
    /// them in one of the languages the app declares, which is not always
    /// the one it speaks).
    static func date(_ at: Date, date: Date.FormatStyle.DateStyle = .abbreviated, time: Date.FormatStyle.TimeStyle = .shortened) -> String {
        at.formatted(Date.FormatStyle(date: date, time: time, locale: locale))
    }

    static func age(_ unix: Int64?) -> String {
        guard let u = unix else { return L("mai", "never") }
        let seconds = max(0, Date().timeIntervalSince1970 - TimeInterval(u))
        let f = RelativeDateTimeFormatter()
        f.locale = Lang.locale
        f.unitsStyle = .short
        return f.localizedString(fromTimeInterval: -seconds)
    }

    /// How long until a moment to come: "tra 42 min" ("in 42 min").
    static func until(_ unix: Int64?) -> String {
        guard let u = unix else { return L("presto", "soon") }
        let seconds = max(60, TimeInterval(u) - Date().timeIntervalSince1970)
        let f = RelativeDateTimeFormatter()
        f.locale = Lang.locale
        f.unitsStyle = .short
        return f.localizedString(fromTimeInterval: seconds)
    }

    /// A profession by its key, as the addon names it in game.
    static func profession(_ slug: String) -> String {
        let names: [String: (String, String)] = [
            "alchemy": ("Alchimia", "Alchemy"), "blacksmithing": ("Forgiatura", "Blacksmithing"), "cooking": ("Cucina", "Cooking"),
            "enchanting": ("Incantamento", "Enchanting"), "engineering": ("Ingegneria", "Engineering"), "first-aid": ("Primo soccorso", "First Aid"),
            "leatherworking": ("Conciatura", "Leatherworking"), "tailoring": ("Sartoria", "Tailoring"), "mining": ("Estrazione", "Mining"),
            "fishing": ("Pesca", "Fishing"), "herbalism": ("Erbalismo", "Herbalism"), "skinning": ("Scuoiatura", "Skinning"),
        ]
        guard let n = names[slug] else { return slug.capitalized }
        return L(n.0, n.1)
    }

    /// A profession's rank by its key.
    static func rank(_ key: String) -> String {
        switch key {
        case "apprentice": return L("Apprendista", "Apprentice")
        case "journeyman": return L("Lavorante", "Journeyman")
        case "expert": return L("Esperto", "Expert")
        case "artisan": return L("Artigiano", "Artisan")
        default: return key.capitalized
        }
    }

    static func market(_ id: MarketId) -> String {
        "\(id.region.uppercased()) · \(ruleset(id.ruleset)) · \(house(id.house))"
    }

    /// A realm type, in the game client's own words: `Normale`, `PvP`,
    /// `GdR`, `GdR-PvP`.
    static func ruleset(_ slug: String) -> String {
        switch slug {
        case "normal": return L("Normale", "Normal")
        case "pvp": return "PvP"
        case "rp": return L("GdR", "RP")
        case "rp-pvp": return L("GdR-PvP", "RP-PvP")
        default: return slug.capitalized
        }
    }

    static func location(_ slug: String) -> String {
        switch slug {
        case "bags": return L("Borse", "Bags")
        case "bank": return L("Banca", "Bank")
        case "mail": return L("Posta", "Mail")
        case "auctions": return L("Aste", "Auctions")
        case "equipped": return L("Equipaggiato", "Equipped")
        default: return slug
        }
    }

    static func source(_ slug: String?) -> String {
        switch slug {
        case "blizzard": return "Blizzard API"
        case "umbral": return "Umbral Market"
        case "demo": return "DEMO"
        case "addon_scan": return L("Scansione in gioco", "In-game scan")
        case .some(let s): return s
        case .none: return "—"
        }
    }

    /// Equipment slot 1–19, as the client numbers them.
    static func slot(_ n: UInt8) -> String {
        switch n {
        case 1: return L("Testa", "Head")
        case 2: return L("Collo", "Neck")
        case 3: return L("Spalle", "Shoulders")
        case 4: return L("Camicia", "Shirt")
        case 5: return L("Torso", "Chest")
        case 6: return L("Cintura", "Waist")
        case 7: return L("Gambe", "Legs")
        case 8: return L("Piedi", "Feet")
        case 9: return L("Polsi", "Wrists")
        case 10: return L("Mani", "Hands")
        case 11: return L("Anello 1", "Ring 1")
        case 12: return L("Anello 2", "Ring 2")
        case 13: return L("Monile 1", "Trinket 1")
        case 14: return L("Monile 2", "Trinket 2")
        case 15: return L("Mantello", "Back")
        case 16: return L("Mano primaria", "Main hand")
        case 17: return L("Mano secondaria", "Off hand")
        case 18: return L("A distanza", "Ranged")
        case 19: return L("Tabarro", "Tabard")
        default: return "#\(n)"
        }
    }

    /// A symbol for an equipment slot, while its icon loads or when unknown.
    static func slotSymbol(_ n: UInt8) -> String {
        switch n {
        case 1: return "crown"
        case 2: return "circle.dotted"
        case 11, 12: return "circle.circle"
        case 13, 14: return "sparkle"
        case 15: return "wind"
        case 16, 17: return "bolt"
        case 18: return "scope"
        case 4, 19: return "tshirt"
        default: return "shield"
        }
    }

    /// `PRIEST` → Sacerdote / Priest.
    static func className(_ token: String) -> String {
        let key = token.uppercased().filter { $0.isLetter }
        let names: [String: (String, String)] = [
            "WARRIOR": ("Guerriero", "Warrior"), "PALADIN": ("Paladino", "Paladin"), "HUNTER": ("Cacciatore", "Hunter"),
            "ROGUE": ("Ladro", "Rogue"), "PRIEST": ("Sacerdote", "Priest"), "SHAMAN": ("Sciamano", "Shaman"),
            "MAGE": ("Mago", "Mage"), "WARLOCK": ("Stregone", "Warlock"), "DRUID": ("Druido", "Druid"),
        ]
        guard let n = names[key] else { return token.capitalized }
        return L(n.0, n.1)
    }

    /// A gear stat as the game names it (`AGILITY`, `ARMOR`…).
    static func itemStat(_ key: String) -> String {
        let names: [String: (String, String)] = [
            "STRENGTH": ("Forza", "Strength"), "AGILITY": ("Agilità", "Agility"), "STAMINA": ("Tempra", "Stamina"),
            "INTELLECT": ("Intelletto", "Intellect"), "SPIRIT": ("Spirito", "Spirit"), "ARMOR": ("Armatura", "Armor"),
            "ATTACK_POWER": ("Potenza d'attacco", "Attack power"), "RANGED_ATTACK_POWER": ("Potenza a distanza", "Ranged attack power"),
            "FERAL_ATTACK_POWER": ("Potenza ferina", "Feral attack power"), "DAMAGE_PER_SECOND": ("DPS dell'arma", "Weapon DPS"),
            "CRIT_RATING": ("Critico", "Crit"), "HIT_RATING": ("Colpire", "Hit"), "CRIT_SPELL_RATING": ("Critico magico", "Spell crit"),
            "HIT_SPELL_RATING": ("Colpire magico", "Spell hit"), "SPELL_POWER": ("Potere magico", "Spell power"),
            "SPELL_DAMAGE_DONE": ("Danni magici", "Spell damage"), "SPELL_HEALING_DONE": ("Cure", "Healing"),
            "MANA_REGENERATION": ("Mana ogni 5 s", "Mana per 5 s"), "HEALTH_REGEN": ("Salute ogni 5 s", "Health per 5 s"),
            "DEFENSE_SKILL_RATING": ("Difesa", "Defense"), "DODGE_RATING": ("Schivata", "Dodge"), "PARRY_RATING": ("Parata", "Parry"),
            "BLOCK_RATING": ("Blocco", "Block"), "BLOCK_VALUE": ("Valore di blocco", "Block value"),
        ]
        if key == "WEAPON_TALENT" { return L("talento dell'arma (punti)", "weapon talent (points)") }
        if let n = names[key] { return L(n.0, n.1) }
        return key.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// The build in words: `Feral Combat · gatto (DPS)`.
    static func build(spec: String?, variant: String?) -> String? {
        guard let spec else { return nil }
        switch variant {
        case "cat": return spec + L(" · gatto (DPS)", " · cat (DPS)")
        case "bear": return spec + L(" · orso (tank)", " · bear (tank)")
        default: return spec
        }
    }

    /// `+6 Agilità`, `-2 Spirito`, `+0.5 DPS dell'arma`.
    static func statChange(_ key: String, _ delta: Double) -> String {
        "\(points(delta)) \(itemStat(key))"
    }

    /// `Agilità 7 · Tempra 7 · Armatura 90`: the stats that count for the
    /// role first, then the rest.
    static func statLine(_ stats: [StatInfo], weights: [StatInfo], max: Int = 5) -> String {
        let weight = Dictionary(weights.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
        let sorted = stats.sorted { (weight[$0.key] ?? 0) * abs($0.value) > (weight[$1.key] ?? 0) * abs($1.value) }
        return sorted.prefix(max).map { "\(itemStat($0.key)) \(plain($0.value))" }.joined(separator: " · ")
    }

    /// Points with a sign: `+14`, `+2,5`, `-3`.
    static func points(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(abs(v) >= 10 ? 0...0 : 0...1)).sign(strategy: .always(includingZero: false)).locale(locale))
    }

    private static func plain(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
    }

    /// What a role means, in a few words.
    static func role(_ key: String) -> String {
        switch key {
        case "strength": return L("Fisico · Forza", "Physical · Strength")
        case "agility": return L("Fisico · Agilità", "Physical · Agility")
        case "ranged": return L("A distanza", "Ranged")
        case "tank": return L("Tank", "Tank")
        case "caster": return L("Incantatore", "Caster")
        case "healer": return L("Guaritore", "Healer")
        default: return key
        }
    }

    private static let statKeys = ["health", "mana", "str", "agi", "sta", "int", "spi", "armor", "ap", "crit", "hit", "spellPower", "healing", "spellCrit"]

    static func statOrder(_ key: String) -> Int { statKeys.firstIndex(of: key) ?? statKeys.count }

    static func stat(_ key: String) -> String {
        switch key {
        case "health": return L("Salute", "Health")
        case "mana": return L("Mana", "Mana")
        case "str": return L("Forza", "Strength")
        case "agi": return L("Agilità", "Agility")
        case "sta": return L("Tempra", "Stamina")
        case "int": return L("Intelletto", "Intellect")
        case "spi": return L("Spirito", "Spirit")
        case "armor": return L("Armatura", "Armor")
        case "ap": return L("Potenza d'attacco", "Attack power")
        case "crit": return L("Critico", "Crit")
        case "hit": return L("Colpire", "Hit")
        case "spellPower": return L("Potere magico", "Spell power")
        case "healing": return L("Bonus di cura", "Healing bonus")
        case "spellCrit": return L("Critico magico", "Spell crit")
        default: return key
        }
    }

    static func statValue(_ key: String, _ value: Double) -> String {
        ["crit", "hit", "spellCrit"].contains(key) ? percent(value, signed: false, digits: 2) : number(value, digits: 0)
    }

    /// An item class from the catalogue, in the app's language.
    static func category(_ name: String) -> String {
        switch name.lowercased() {
        case "armor": return L("Armature", "Armor")
        case "weapon": return L("Armi", "Weapon")
        case "consumable": return L("Consumabili", "Consumable")
        case "trade goods": return L("Materiali", "Trade Goods")
        case "tradeskill": return L("Materiali", "Tradeskill")
        case "recipe": return L("Ricette", "Recipe")
        case "container": return L("Contenitori", "Container")
        case "gem": return L("Gemme", "Gem")
        case "reagent": return L("Reagenti", "Reagent")
        case "projectile": return L("Proiettili", "Projectile")
        case "quiver": return L("Faretre", "Quiver")
        case "quest": return L("Missioni", "Quest")
        case "key": return L("Chiavi", "Key")
        case "miscellaneous": return L("Varie", "Miscellaneous")
        case "glyph": return L("Glifi", "Glyph")
        case "item enhancement": return L("Potenziamenti", "Item Enhancement")
        case "cloth", "leather", "mail", "plate": return armor(name.lowercased())
        default: return name
        }
    }

    static func liquidity(_ grade: String) -> String {
        switch grade {
        case "high": return L("alta", "high")
        case "medium": return L("media", "medium")
        case "low": return L("bassa", "low")
        default: return "—"
        }
    }

    static func queueState(_ state: String) -> String {
        switch state {
        case "leading": return L("primo", "leading")
        case "tied": return L("a pari prezzo", "tied")
        case "undercut": return L("qualcuno sotto", "undercut")
        default: return L("sconosciuto", "unknown")
        }
    }

    /// Time left until `unix`: `in 2 d 3 h`.
    static func until(_ unix: Int64) -> String {
        let s = max(0, Int(TimeInterval(unix) - Date().timeIntervalSince1970))
        let d = s / 86_400, h = (s % 86_400) / 3_600, m = (s % 3_600) / 60
        if d > 0 { return Lf("tra {days} gg {hours} h", "in {days} d {hours} h", ["days": "\(d)", "hours": "\(h)"]) }
        if h > 0 { return Lf("tra {hours} h {minutes} min", "in {hours} h {minutes} min", ["hours": "\(h)", "minutes": "\(m)"]) }
        return Lf("tra {minutes} min", "in {minutes} min", ["minutes": "\(m)"])
    }

    /// What to do with a material held, as its chip: `Usa` for a material
    /// that goes into a craft (never `Crea` on a raw material), `Vendi`,
    /// `Mercante`, `Tieni`.
    static func stockAction(_ a: String) -> String {
        switch a {
        case "craft": return L("Usa", "Use")
        case "sell": return L("Vendi", "Sell")
        case "vendor": return L("Mercante", "Vendor")
        default: return L("Tieni", "Keep")
        }
    }

    static func stockColor(_ a: String) -> Color {
        switch a {
        case "craft": return .gold
        case "sell": return .profit
        case "vendor": return .caution
        default: return .muted
        }
    }

    static func quality(_ q: UInt8) -> String {
        switch q {
        case 0: return Lc("quality", "Scadente", "Poor")
        case 1: return Lc("quality", "Comune", "Common")
        case 2: return Lc("quality", "Non comune", "Uncommon")
        case 3: return Lc("quality", "Raro", "Rare")
        case 4: return Lc("quality", "Epico", "Epic")
        case 5: return Lc("quality", "Leggendario", "Legendary")
        default: return ""
        }
    }

    static func armor(_ kind: String) -> String {
        switch kind {
        case "cloth": return L("Stoffa", "Cloth")
        case "leather": return L("Cuoio", "Leather")
        case "mail": return Lc("armor", "Maglia", "Mail")
        case "plate": return L("Piastre", "Plate")
        default: return kind
        }
    }

    /// Label of a reference price kind from the engine.
    static func priceRef(_ kind: String) -> String {
        switch kind {
        case "min": return L("Minimo attuale", "Current minimum")
        case "market": return L("Valore di mercato", "Market value")
        case "median_listed": return L("Mediana in vendita", "Listed median")
        case "median_24h": return L("Mediana 24 h", "24 h median")
        case "median_7d": return L("Mediana 7 giorni", "7-day median")
        case "house_alliance": return L("Casa dell'Alleanza", "Alliance house")
        case "house_horde": return L("Casa dell'Orda", "Horde house")
        case "house_neutral": return L("Casa Blackwater", "Blackwater house")
        case "vendor_sell": return L("Il mercante paga", "Vendor pays")
        case "vendor_buy": return L("Dal mercante", "From vendor")
        default: return kind
        }
    }

    /// A count of crafts: `1 creazione`, `3 creazioni` (`1 craft`, `3 crafts`).
    static func crafts(_ n: Int) -> String {
        Lang.isOne(n) ? Lf("{n} creazione", "{n} craft", ["n": "\(n)"]) : Lf("{n} creazioni", "{n} crafts", ["n": "\(n)"])
    }

    /// A duration in days: `5 h` under a day, else `2,2 gg` (`2.2 d`).
    static func days(_ d: Double?) -> String {
        guard let d, d.isFinite else { return "—" }
        if d < 1 { return number(d * 24, digits: 0) + " h" }
        return number(d, digits: 1) + L(" gg", " d")
    }

    /// A day without the time, in the app's language: `12 dic`, `Dec 12`.
    static func day(_ unix: Int64) -> String {
        Date(timeIntervalSince1970: TimeInterval(unix)).formatted(.dateTime.day().month(.abbreviated).locale(locale))
    }

    /// A day with its Italian article: `il 10 dic`, `l'8 gen`, `l'11 gen`
    /// (`Dec 10` in English, which needs none).
    static func theDay(_ unix: Int64) -> String {
        let text = day(unix)
        let italian = text.hasPrefix("8 ") || text.hasPrefix("11 ") ? "l'" + text : "il " + text
        return Lf(italian, "{date}", ["date": text])
    }

    /// Hours in words, rounded as a person would say them: `circa 40 min`,
    /// `circa 5 ore`, `circa 3 giorni` (`about 40 min`, `about 5 hours`,
    /// `about 3 days`).
    static func aboutHours(_ hours: Double) -> String {
        guard hours.isFinite else { return "—" }
        if hours < 1 {
            let minutes = max(5, Int((hours * 60 / 5).rounded()) * 5)
            return minutes >= 60 ? L("circa un'ora", "about an hour") : Lf("circa {minutes} min", "about {minutes} min", ["minutes": "\(minutes)"])
        }
        if hours < 1.5 { return L("circa un'ora", "about an hour") }
        if hours < 48 {
            let n = Int(hours.rounded())
            return Lf("circa {n} ore", "about {n} hours", ["n": "\(n)"])
        }
        let d = Int((hours / 24).rounded())
        return Lf("circa {d} giorni", "about {d} days", ["d": "\(d)"])
    }

    /// Every so often, from the hours between two: `ogni 2 ore`, `ogni 40
    /// minuti`, `ogni 3 giorni`.
    static func every(_ hours: Double) -> String {
        guard hours.isFinite else { return "—" }
        if hours < 1 {
            let minutes = max(5, Int((hours * 60 / 5).rounded()) * 5)
            return minutes >= 60 ? L("ogni ora", "every hour") : Lf("ogni {minutes} minuti", "every {minutes} minutes", ["minutes": "\(minutes)"])
        }
        if hours < 1.5 { return L("ogni ora", "every hour") }
        if hours < 48 {
            let n = Int(hours.rounded())
            return Lf("ogni {hours} ore", "every {hours} hours", ["hours": "\(n)"])
        }
        let d = Int((hours / 24).rounded())
        return Lf("ogni {hours} giorni", "every {hours} days", ["hours": "\(d)"])
    }

    /// A share of the time in words: 0.5 → `metà del tempo`.
    static func shareOfTime(_ share: Double) -> String {
        switch share {
        case ..<0.15: return L("di rado", "rarely")
        case ..<0.3: return L("un quarto del tempo", "a quarter of the time")
        case ..<0.42: return L("un terzo del tempo", "a third of the time")
        case ..<0.58: return L("metà del tempo", "half the time")
        case ..<0.7: return L("due terzi del tempo", "two thirds of the time")
        case ..<0.85: return L("tre quarti del tempo", "three quarters of the time")
        default: return L("quasi sempre", "almost all the time")
        }
    }

    /// How soon a lot sells, in words (`within_day`, `two_or_three`, `slow`).
    static func speed(_ key: String) -> String {
        switch key {
        case "within_day": return L("in giornata", "within the day")
        case "two_or_three": return L("in due o tre giorni", "in two or three days")
        case "slow": return L("lenta", "slow")
        default: return "—"
        }
    }

    /// How soon a lot sells, as a row's small chip: `in giornata`, `2–3
    /// giorni`, `lenta` (`within the day`, `2–3 days`, `slow`).
    static func speedChip(_ key: String) -> String? {
        switch key {
        case "within_day": return L("in giornata", "within the day")
        case "two_or_three": return L("2–3 giorni", "2–3 days")
        case "slow": return L("lenta", "slow")
        default: return nil
        }
    }

    /// A sale's tags: the length to list it for (`24 h`, neutral) and how
    /// soon it sells, in the speed's colour.
    static func saleTags(hours: UInt32?, speed: String?) -> [RowTag] {
        var tags: [RowTag] = []
        if let hours { tags.append(RowTag(text: "\(hours) h", color: .muted)) }
        if let speed, let word = speedChip(speed) { tags.append(RowTag(text: word, color: Color.speed(speed))) }
        return tags
    }

    /// How long a batch takes to sell behind the units on sale, as its
    /// chip: `in giornata` within a day (neutral), `~2 giorni` beyond
    /// (amber); nil when its sales are not known. The engine's sentence
    /// says why, in the tooltip.
    static func sellDaysTag(_ days: Double?) -> RowTag? {
        guard let days, days.isFinite else { return nil }
        if days <= 1 { return RowTag(text: L("in giornata", "within the day"), color: .muted) }
        let n = max(1, Int(days.rounded()))
        return RowTag(text: n <= 1 ? L("oltre 1 giorno", "over 1 day") : Lf("~{n} giorni", "~{n} days", ["n": "\(n)"]), color: .caution)
    }

    /// What cut a line of the plan short, as its chip: `poco oro`, `poco
    /// tempo`, `massimo per oggetto` in amber, a cooldown (`tempo di ricarica`) and the
    /// units already on sale ahead (`coda di 3 giorni`: one more would wait
    /// longer) in neutral; nil for any other reason (its sentence goes in
    /// the tooltip).
    static func limitTag(stop: String, limit: String?) -> RowTag? {
        if stop == "cash" || limit == "cash" { return RowTag(text: L("poco oro", "low gold"), color: .caution) }
        if stop == "time" { return RowTag(text: L("poco tempo", "little time"), color: .caution) }
        if stop == "item_cap" { return RowTag(text: L("massimo per oggetto", "item cap"), color: .caution) }
        if limit == "cooldown" { return RowTag(text: L("tempo di ricarica", "cooldown"), color: .muted) }
        // The engine's longest wait (SUPPLY_WAIT_DAYS): one more would wait longer.
        if limit == "supply_ahead" { return RowTag(text: L("coda di 3 giorni", "3-day queue"), color: .muted) }
        return nil
    }

    /// What a line is for, as its coloured tag, the same words and hues as
    /// the addon's: `per guadagnare` (the plan's crafts and sales), `per
    /// salire` (the path to 300), `occasione` (a bargain), `tra case` (a
    /// trade between houses), `per il reset` (the stock for the weekly
    /// reset). `kind`: a plan line's kind (`craft`, `flip`, `carry`,
    /// `sell`), or `earn`, `level`, `deal`, `reset`.
    static func purpose(_ kind: String) -> RowTag {
        switch kind {
        case "flip", "deal", "vendor": return RowTag(text: L("occasione", "bargain"), color: .purposeDeal)
        case "carry": return RowTag(text: L("tra case", "between houses"), color: .purposeCarry)
        case "level": return RowTag(text: L("per salire", "to level"), color: .gold)
        case "reset": return RowTag(text: L("per il reset", "for the reset"), color: .purposeReset)
        default: return RowTag(text: L("per guadagnare", "to earn"), color: .profit)
        }
    }

    /// The short words a beginner meets, explained in one sentence each
    /// (the glossary on hover, the same as the Windows app's).
    static func glossary(_ term: String) -> String {
        switch term {
        case "riserva":
            return L("Riserva: la parte dell'oro che il piano non spende mai (un quarto, di base), per gli imprevisti.",
                     "Reserve: the part of your gold the plan never spends (a quarter, by default), for the unexpected.")
        case "prezzo_massimo":
            return L("Prezzo massimo: oltre questo prezzo l'unità non conviene più; in gioco la riga «Da comprare» non compra sopra.",
                     "Price ceiling: above this price a unit no longer pays; in game the «To buy» row buys nothing over it.")
        case "deposito":
            return L("Deposito perso: la casa d'aste trattiene il deposito di un'asta che scade invenduta; il piano conta quelle che probabilmente scadranno.",
                     "Deposit lost: the auction house keeps the deposit of an auction that expires unsold; the plan counts those that probably will.")
        case "fascia":
            return L("Fascia: tra il caso basso e quello alto, otto giorni su dieci il risultato cade qui.",
                     "Range: between the low case and the high one; eight days in ten the result falls here.")
        case "reset":
            return L("Reset: il riavvio settimanale delle incursioni; nei giorni prima, pozioni, cibi e incantamenti si vendono di più.",
                     "Reset: the weekly restart of the raids; in the days before it, potions, food and enchantments sell more.")
        case "lotto":
            return L("Lotto: un gruppo di creazioni fatte insieme e messe all'asta insieme.",
                     "Batch: a group of crafts made together and posted together.")
        case "liquidita":
            return L("Liquidità: quanto in fretta un oggetto si vende all'asta; alta vuol dire in giornata.",
                     "Liquidity: how fast an item sells at auction; high means within the day.")
        case "taglio":
            return L("Taglio della casa d'aste: la parte del prezzo che la casa d'aste trattiene quando l'oggetto si vende (5% in quelle di fazione, 15% a Blackwater).",
                     "Auction house cut: the part of the price the auction house keeps when the item sells (5% at the faction houses, 15% at Blackwater).")
        default:
            return ""
        }
    }

    static func warning(_ code: String) -> String {
        switch code {
        case "no_volume": return L("volume sconosciuto", "unknown volume")
        case "illiquid": return L("poco liquido", "illiquid")
        case "cooldown": return L("tempo di ricarica", "cooldown")
        case "random_yield": return L("resa variabile", "random yield")
        case "estimated_prices": return L("prezzi stimati", "estimated prices")
        default:
            if code.hasPrefix("missing_reagent:") { return L("reagente senza prezzo", "unpriced reagent") }
            return code
        }
    }
}

extension Color {
    // Brand and meaning colours live in Theme.swift.

    /// WoW item quality colours.
    static func quality(_ q: UInt8?) -> Color {
        switch q {
        case 0: return .quality0
        case 2: return .quality2
        case 3: return .quality3
        case 4: return .quality4
        case 5: return .quality5
        default: return .primary
        }
    }

    static func liquidity(_ grade: String) -> Color {
        switch grade {
        case "high": return .profit
        case "medium": return .gold
        case "low": return .loss
        default: return .muted
        }
    }

    /// How soon a lot sells: within the day as a gain, in two or three
    /// listings neutral, slow amber.
    static func speed(_ key: String) -> Color {
        switch key {
        case "within_day": return .profit
        case "slow": return .caution
        default: return .muted
        }
    }

    static func queue(_ state: String) -> Color {
        switch state {
        case "leading": return .profit
        case "tied": return .gold
        case "undercut": return .loss
        default: return .muted
        }
    }

    static func signed(_ v: Int64) -> Color { v > 0 ? .profit : (v < 0 ? .loss : .muted) }
    static func signed(_ v: Double?) -> Color {
        guard let v else { return .muted }
        return v > 0 ? .profit : (v < 0 ? .loss : .muted)
    }
}

extension MarketRow: Identifiable { public var id: UInt32 { itemId } }
extension Craft: Identifiable { public var id: UInt32 { spellId } }
extension Flip: Identifiable { public var id: UInt32 { itemId } }
extension ShoppingLine: Identifiable { public var id: UInt32 { itemId } }
extension PlannedCraft: Identifiable { public var id: UInt32 { spellId } }
extension Position: Identifiable { public var id: UInt32 { itemId } }
extension LedgerLine: Identifiable {}
extension OwnAuctionInfo: Identifiable { public var id: String { "\(character)-\(itemId)-\(unitPrice)-\(quantity)" } }
extension AlertItem: Identifiable {
    /// Two auctions of one item are two alerts: what tells them apart is the
    /// price and the character, named in the words.
    public var id: String { "\(kind)-\(itemId.map(String.init) ?? title)-\(price ?? 0)-\(detail)" }

    /// The same alert from one look to the next, for the notifications: the
    /// player's own auctions by their price, the rest by the item alone (a
    /// bargain's price moves every hour).
    var noticeKey: String {
        let own = kind == "sold" || kind == "undercut"
        return "\(kind)-\(itemId.map(String.init) ?? title)" + (own ? "-\(price ?? 0)" : "")
    }
}
extension CharacterSummary: Identifiable {}
extension MapPointRecord: Identifiable {}
extension ReagentLine: Identifiable { public var id: UInt32 { itemId } }
extension DemandItemInfo: Identifiable { public var id: UInt32 { itemId } }
extension QuestGoodInfo: Identifiable { public var id: UInt32 { itemId } }
extension VendorFlipInfo: Identifiable { public var id: UInt32 { itemId } }
extension FavorValueInfo: Identifiable { public var id: UInt32 { itemId } }
extension StockAdviceInfo: Identifiable { public var id: UInt32 { itemId } }
extension ItemProfit: Identifiable { public var id: String { itemId.map(String.init) ?? itemName } }

extension MarketId {
    /// From the engine's market id, `eu/rp/alliance`.
    init?(path: String) {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 3 else { return nil }
        self.init(region: parts[0], ruleset: parts[1], house: parts[2])
    }
}
