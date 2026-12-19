import Foundation
import CapitalCore

/// The app's language (docs/TRANSLATING.md). Strings are written inline as
/// pairs, `L("Mercato", "Market")`, so every screen stays readable in both
/// languages and the same choice drives the engine's messages. The English
/// text is the key of every other language: its catalogue,
/// `i18n/app/<lang>.json` (the Windows app's too), travels in the app's
/// resources (`Contents/Resources/i18n`, copied by scripts/build-macos.sh).
/// A text with values names them, so the text with its placeholders is the
/// key: `Lf("Circa {n} minuti", "About {n} minutes", ["n": "\(n)"])`.
enum Lang {
    /// The pseudo-locale: every English text accented, ~30% longer and in
    /// brackets, so a text that does not go through a catalogue, or that
    /// gets cut, shows at once. Never in a picker.
    static let pseudo = "xx"

    /// Each language's name in its own words, for the pickers.
    static let names: [String: String] = [
        "it": "Italiano", "en": "English", "de": "Deutsch", "fr": "Français", "es": "Español", "pt": "Português",
        "ru": "Русский", "ko": "한국어", "zh-TW": "繁體中文", "zh-CN": "简体中文",
    ]

    /// The catalogues in the app's resources, by language.
    static let catalogues: [String: [String: String]] = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("i18n", isDirectory: true),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [:] }
        var out: [String: [String: String]] = [:]
        for file in files where file.pathExtension == "json" {
            let lang = file.deletingPathExtension().lastPathComponent
            guard !["keys", "it", "en", Lang.pseudo].contains(lang),
                  let data = try? Data(contentsOf: file),
                  let entries = try? JSONDecoder().decode([String: String].self, from: data)
            else { continue }
            out[lang] = entries.filter { !$0.value.isEmpty }
        }
        return out
    }()

    /// The order the pickers list languages in (docs/TRANSLATING.md's
    /// table); a catalogue not listed comes last.
    static let order = ["it", "en", "de", "fr", "es", "pt", "ru", "ko", "zh-TW", "zh-CN"]

    /// Languages whose catalogue no native speaker has reviewed yet: the
    /// pickers say "(beta)" beside them. A language leaves this list once
    /// reviewed (docs/TRANSLATING.md, "Review"); the Windows app keeps the
    /// same list (`BETA` in desktop/src/i18n.ts).
    static let beta: Set<String> = ["de", "fr", "es"]

    /// The languages the app speaks: Italian, English, then each catalogue's.
    static var available: [String] {
        let rank = { (code: String) -> Int in order.firstIndex(of: code) ?? order.count }
        return ["it", "en"] + catalogues.keys.sorted { (rank($0), $0) < (rank($1), $1) }
    }

    /// The pickers' choices: automatic, then each language.
    static var choices: [String] { ["auto"] + available }

    /// A choice's name: each language in its own words, `(beta)` beside one
    /// not reviewed yet (`Deutsch (beta)`).
    static func name(_ code: String) -> String {
        if code == "auto" { return L("Automatica", "Automatic") }
        let name = names[code] ?? code
        return beta.contains(code) ? name + " (beta)" : name
    }

    /// `AZEROTH_CAPITAL_LANG=xx` (or a catalogue's code): the language every
    /// text takes, whatever the settings say, for testing a translation. The
    /// engine reads the same variable.
    static let forced: String? = {
        guard let v = ProcessInfo.processInfo.environment["AZEROTH_CAPITAL_LANG"]?.trimmingCharacters(in: .whitespaces),
              v == Lang.pseudo || Lang.available.contains(v)
        else { return nil }
        return v
    }()

    /// A language code from a system's (`it-IT`, `pt-BR`, `zh-Hant-TW`).
    static func code(ofLocale name: String) -> String {
        let parts = name.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        guard let first = parts.first else { return "en" }
        if first == "zh" {
            let traditional = parts.contains("hant") || parts.contains("tw") || parts.contains("hk") || parts.contains("mo")
            return traditional ? "zh-TW" : "zh-CN"
        }
        return first
    }

    /// The system's language: the first of its preferred languages when the
    /// app speaks it, else English.
    static var system: String {
        let first = Lang.code(ofLocale: Locale.preferredLanguages.first ?? "en")
        return available.contains(first) ? first : "en"
    }

    /// The language spoken: `it`, `en`, a catalogue's code, or `xx`.
    static var current: String = Lang.forced ?? Lang.system {
        didSet { table = Lang.catalogues[current] }
    }

    /// The current language's catalogue (nil for Italian and English).
    fileprivate static var table: [String: String]? = Lang.catalogues[Lang.current]

    /// The language to speak with these settings: the system's until the
    /// welcome screen is done (the stored one is only the engine's default
    /// then), the one chosen after (`auto`: the system's).
    static func of(_ s: AppSettings) -> String {
        if let f = forced { return f }
        return s.termsAcknowledged ? resolve(s.language) : system
    }

    /// A choice as the app speaks it: `auto` the system's, a language the
    /// app does not speak English.
    static func resolve(_ choice: String) -> String {
        if choice == "auto" { return system }
        return available.contains(choice) ? choice : "en"
    }

    /// The English text in the current language, when it is neither
    /// Italian nor English: its catalogue's, else the English.
    static func translate(_ english: String) -> String {
        if current == pseudo { return pseudoText(english) }
        return table?[english] ?? english
    }

    // ------------------------------------------------------------ formats

    /// The locale numbers and dates are written in: the one place the app
    /// maps its language to one.
    static var locale: Locale { Locale(identifier: localeIdentifier) }

    static var localeIdentifier: String {
        switch current {
        case "it": return "it_IT"
        case "de": return "de_DE"
        case "fr": return "fr_FR"
        case "es": return "es_ES"
        case "pt": return "pt_BR"
        case "ru": return "ru_RU"
        case "ko": return "ko_KR"
        case "zh-TW": return "zh_TW"
        case "zh-CN": return "zh_CN"
        default: return "en_US"
        }
    }

    /// The decimal separator of the current language.
    static var decimalSeparator: String { locale.decimalSeparator ?? "." }

    /// What comes between a number and its percent sign: a no-break space
    /// where the language writes one (`12,5 %`), nothing in English.
    static var percentGap: String {
        switch current {
        case "it", "de", "es", "ru": return "\u{00A0}"
        case "fr": return "\u{202F}"
        default: return ""
        }
    }

    /// A symbol a translator may set (`coin.gold`, `coin.silver`,
    /// `coin.copper`): Italian and English write `g`, `s` and `c`, another
    /// language its catalogue's, else the English one.
    static func symbol(_ key: String) -> String {
        let fallback: String
        switch key {
        case "coin.gold": fallback = "g"
        case "coin.silver": fallback = "s"
        case "coin.copper": fallback = "c"
        default: fallback = key
        }
        return table?[key] ?? fallback
    }

    /// The coins' letters of the current language (`12g 34s 56c`).
    static var coinLetters: (gold: String, silver: String, copper: String) {
        (symbol("coin.gold"), symbol("coin.silver"), symbol("coin.copper"))
    }

    // ------------------------------------------------------- placeholders

    /// `{name}` replaced by its value, once, left to right; a name without
    /// a value stays as written.
    static func fill(_ text: String, _ values: [String: String]) -> String {
        var out = ""
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            let after = rest[rest.index(after: open)...]
            if let close = after.firstIndex(of: "}"), isName(after[..<close]), let value = values[String(after[..<close])] {
                out += value
                rest = after[after.index(after: close)...]
            } else {
                out += "{"
                rest = after
            }
        }
        out += rest
        return out
    }

    private static func isName(_ s: Substring) -> Bool {
        let scalars = Array(s.unicodeScalars)
        guard let first = scalars.first, isLetter(first) || first == "_" else { return false }
        return scalars.allSatisfy { isLetter($0) || isDigit($0) || $0 == "_" }
    }

    private static func isLetter(_ c: Unicode.Scalar) -> Bool { ("a"..."z").contains(c) || ("A"..."Z").contains(c) }
    private static func isDigit(_ c: Unicode.Scalar) -> Bool { ("0"..."9").contains(c) }
    private static func isHex(_ c: Unicode.Scalar) -> Bool { isDigit(c) || ("a"..."f").contains(c) || ("A"..."F").contains(c) }

    // ------------------------------------------------------ pseudo-locale

    private static let accents: [Unicode.Scalar: Unicode.Scalar] = {
        let from = Array("AEIOUYCNDaeiouycnd".unicodeScalars)
        let to = Array("ÅÉÎÖÜÝÇÑÐàéîôüýçñð".unicodeScalars)
        var out: [Unicode.Scalar: Unicode.Scalar] = [:]
        for (a, b) in zip(from, to) { out[a] = b }
        return out
    }()

    /// The pseudo-locale's text: the letters accented, placeholders, formats
    /// and the game's escape sequences kept, then ` ~~` for ~30% more
    /// length, in brackets (`Today` → `[Tôðàý ~~]`). scripts/i18n.py holds
    /// the same rule (i18n/pseudo.tsv).
    static func pseudoText(_ text: String) -> String {
        if text.isEmpty { return text }
        let s = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var count = 0
        var i = 0
        while i < s.count {
            if let n = kept(s, i) {
                out.append(contentsOf: s[i..<(i + n)])
                i += n
                continue
            }
            out.append(accents[s[i]] ?? s[i])
            count += 1
            i += 1
        }
        let pad = max(1, (count * 3 + 9) / 10)
        return "[" + String(out) + " " + String(repeating: "~", count: pad) + "]"
    }

    /// How many scalars the pseudo-locale keeps at `i`: `{name}`, `%%`, a
    /// Lua format (`%5.1f`), `|cAARRGGBB`, `|r`, `|n`, `||`, `|T…|t`,
    /// `|H…|h`, `|A…|a`.
    private static func kept(_ s: [Unicode.Scalar], _ i: Int) -> Int? {
        let next: Unicode.Scalar? = i + 1 < s.count ? s[i + 1] : nil
        switch s[i] {
        case "{":
            var j = i + 1
            guard j < s.count, isLetter(s[j]) || s[j] == "_" else { return nil }
            while j < s.count, isLetter(s[j]) || isDigit(s[j]) || s[j] == "_" { j += 1 }
            return j < s.count && s[j] == "}" ? j + 1 - i : nil
        case "%":
            if next == "%" { return 2 }
            var j = i + 1
            while j < s.count, "-+ #0".unicodeScalars.contains(s[j]) { j += 1 }
            while j < s.count, isDigit(s[j]) { j += 1 }
            if j < s.count, s[j] == "." {
                let k = j
                j += 1
                while j < s.count, isDigit(s[j]) { j += 1 }
                if !(j < s.count && isLetter(s[j])) { j = k }
            }
            return j < s.count && isLetter(s[j]) ? j + 1 - i : nil
        case "|":
            guard let n = next else { return nil }
            switch n {
            case "c":
                guard i + 10 <= s.count, s[(i + 2)..<(i + 10)].allSatisfy(isHex) else { return nil }
                return 10
            case "r", "n", "|":
                return 2
            case "T", "H", "A":
                let close = Unicode.Scalar(n.value + 32)!
                guard let bar = s[(i + 2)...].firstIndex(of: "|"), bar + 1 < s.count, s[bar + 1] == close else { return nil }
                return bar + 2 - i
            default:
                return nil
            }
        default:
            return nil
        }
    }
}

extension Lang {
    /// Whether a count takes the singular in the current language (CLDR's
    /// `one`): 1 in Italian, English, German and Spanish; 0 and 1 in French
    /// and Brazilian Portuguese. A text with a count has a key per form:
    /// `Lang.isOne(n) ? Lf("{n} creazione", "{n} craft", …) : Lf("{n} creazioni", "{n} crafts", …)`.
    static func isOne(_ n: Int) -> Bool {
        switch current {
        case "fr", "pt": return n == 0 || n == 1
        default: return n == 1
        }
    }
}

/// `L("Mercato", "Market")`: Italian, English, or the English text's
/// translation in the current language's catalogue.
@inline(__always)
func L(_ italian: String, _ english: String) -> String {
    switch Lang.current {
    case "it": return italian
    case "en": return english
    default: return Lang.translate(english)
    }
}

/// `Lc("armor", "Maglia", "Mail")`: a word whose English is the same for
/// two meanings (mail armour, the mailbox). Its key is `Mail [armor]`; the
/// English and Italian are as written.
func Lc(_ context: String, _ italian: String, _ english: String) -> String {
    switch Lang.current {
    case "it": return italian
    case "en": return english
    case Lang.pseudo: return Lang.pseudoText(english)
    default: return Lang.contextual(context, english)
    }
}

extension Lang {
    /// The catalogue's text of a word with a context (`Mail [armor]`), else
    /// the English.
    static func contextual(_ context: String, _ english: String) -> String {
        table?["\(english) [\(context)]"] ?? english
    }
}

/// `Lf("Circa {n} minuti", "About {n} minutes", ["n": "\(n)"])`: a text
/// with values, so the text with its placeholders is the catalogue's key.
func Lf(_ italian: String, _ english: String, _ values: [String: String]) -> String {
    Lang.fill(L(italian, english), values)
}
