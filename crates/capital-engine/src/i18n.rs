//! The engine's language (docs/TRANSLATING.md).
//!
//! Messages are written as pairs, `tr(settings, "Mercato", "Market")`:
//! Italian and English inline, the English text the key of every other
//! language. A catalogue is `i18n/engine/<lang>.json`, built in by
//! `i18n_catalogues.rs` (written by scripts/i18n.py, which also extracts
//! the keys). A message with values names them, `trf(settings, "Circa {n}
//! minuti", "About {n} minutes", &[("n", &n)])`, so the text with its
//! placeholders is the key. The same rule holds in the addon and both apps:
//! `it` speaks Italian, `en` English, any other language its catalogue's
//! text or else the English one.

use std::collections::HashMap;
use std::fmt::{Display, Write as _};
use std::sync::{OnceLock, RwLock};

use crate::settings::Settings;

#[path = "i18n_catalogues.rs"]
mod catalogues;

/// The pseudo-locale: every English text accented, ~30% longer and in
/// brackets, so what does not go through a catalogue shows at once. Never
/// in a picker: chosen with the environment variable [`FORCE_VAR`].
pub const PSEUDO: &str = "xx";

/// `AZEROTH_CAPITAL_LANG=xx` (or a catalogue's code): the language every
/// message takes, whatever the settings say, for testing a translation.
/// The apps read the same variable.
pub const FORCE_VAR: &str = "AZEROTH_CAPITAL_LANG";

/// The languages the engine speaks: Italian, English and each catalogue
/// built in, in order. The pickers offer these (and `auto`).
pub fn languages() -> Vec<&'static str> {
    let mut out = vec!["it", "en"];
    let mut more: Vec<&'static str> = catalogues::CATALOGUES.iter().map(|(code, _)| *code).collect();
    more.sort_unstable();
    out.extend(more);
    out
}

/// Whether `code` is a language the engine speaks.
pub fn is_language(code: &str) -> bool {
    code == "it" || code == "en" || catalogues::CATALOGUES.iter().any(|(c, _)| *c == code)
}

fn catalogue(lang: &str) -> Option<&'static HashMap<String, String>> {
    static PARSED: OnceLock<HashMap<&'static str, HashMap<String, String>>> = OnceLock::new();
    PARSED
        .get_or_init(|| {
            catalogues::CATALOGUES
                .iter()
                .map(|(code, json)| {
                    let mut entries: HashMap<String, String> = serde_json::from_str(json).unwrap_or_default();
                    entries.retain(|_, v| !v.is_empty());
                    (*code, entries)
                })
                .collect()
        })
        .get(lang)
}

/// The language forced by [`FORCE_VAR`], if it names one (never in tests).
fn forced() -> Option<&'static str> {
    static FORCED: OnceLock<Option<String>> = OnceLock::new();
    if cfg!(test) {
        return None;
    }
    FORCED
        .get_or_init(|| std::env::var(FORCE_VAR).ok().map(|v| v.trim().to_string()).filter(|v| v == PSEUDO || is_language(v)))
        .as_deref()
}

/// The text in `lang`: Italian and English inline, any other language its
/// catalogue's text, English when the catalogue lacks it.
pub fn text(lang: &str, it: &str, en: &str) -> String {
    match forced().unwrap_or(lang) {
        "it" => it.to_string(),
        "en" => en.to_string(),
        PSEUDO => pseudo(en),
        other => catalogue(other).and_then(|c| c.get(en)).map_or_else(|| en.to_string(), String::clone),
    }
}

/// [`text`] with its `{name}` placeholders filled.
pub fn text_with(lang: &str, it: &str, en: &str, values: &[(&str, &dyn Display)]) -> String {
    fill(&text(lang, it, en), values)
}

/// A message in the settings' language.
pub(crate) fn tr(settings: &Settings, it: &str, en: &str) -> String {
    text(&settings.language, it, en)
}

/// A message with values, in the settings' language: `trf(settings, "Circa
/// {n} minuti", "About {n} minutes", &[("n", &n)])`. A value is written as
/// it is: format it first when it needs a precision.
pub(crate) fn trf(settings: &Settings, it: &str, en: &str, values: &[(&str, &dyn Display)]) -> String {
    text_with(&settings.language, it, en, values)
}

/// `{name}` replaced by its value, once, left to right; a name without a
/// value stays as written.
pub fn fill(text: &str, values: &[(&str, &dyn Display)]) -> String {
    let mut out = String::with_capacity(text.len() + 16);
    let mut rest = text;
    while let Some(open) = rest.find('{') {
        out.push_str(&rest[..open]);
        let after = &rest[open + 1..];
        let name_len = placeholder(after);
        match name_len.and_then(|n| values.iter().find(|(name, _)| *name == &after[..n]).map(|(_, v)| (n, v))) {
            Some((n, v)) => {
                let _ = write!(out, "{v}");
                rest = &after[n + 1..];
            }
            None => {
                out.push('{');
                rest = after;
            }
        }
    }
    out.push_str(rest);
    out
}

/// The length of `name` when `s` starts with `name}`.
fn placeholder(s: &str) -> Option<usize> {
    let b = s.as_bytes();
    if !b.first().is_some_and(|c| c.is_ascii_alphabetic() || *c == b'_') {
        return None;
    }
    let n = b.iter().position(|c| !(c.is_ascii_alphanumeric() || *c == b'_'))?;
    (b[n] == b'}').then_some(n)
}

/// The pseudo-locale's text: the letters accented, placeholders, formats
/// and the game's escape sequences kept, then ` ~~` for ~30% more length,
/// in brackets (`Today` → `[Tôðàý ~~]`). scripts/i18n.py holds the same
/// rule; i18n/pseudo.tsv has the cases every surface checks.
pub fn pseudo(text: &str) -> String {
    if text.is_empty() {
        return String::new();
    }
    let mut out = String::with_capacity(text.len() * 2 + 8);
    out.push('[');
    let (mut count, mut i) = (0usize, 0usize);
    while i < text.len() {
        if let Some(n) = kept(&text[i..]) {
            out.push_str(&text[i..i + n]);
            i += n;
            continue;
        }
        let ch = text[i..].chars().next().unwrap_or(' ');
        out.push(accent(ch));
        count += 1;
        i += ch.len_utf8();
    }
    out.push(' ');
    out.push_str(&"~".repeat((count * 3).div_ceil(10).max(1)));
    out.push(']');
    out
}

fn accent(ch: char) -> char {
    const FROM: &str = "AEIOUYCNDaeiouycnd";
    const TO: &str = "ÅÉÎÖÜÝÇÑÐàéîôüýçñð";
    FROM.chars().position(|c| c == ch).and_then(|p| TO.chars().nth(p)).unwrap_or(ch)
}

/// The byte length of what the pseudo-locale keeps at the start of `s`:
/// `{name}`, `%%`, a Lua format (`%5.1f`), `|cAARRGGBB`, `|r`, `|n`, `||`,
/// `|T…|t`, `|H…|h`, `|A…|a`.
fn kept(s: &str) -> Option<usize> {
    let b = s.as_bytes();
    match (b.first()?, b.get(1)) {
        (b'{', _) => placeholder(&s[1..]).map(|n| n + 2),
        (b'%', Some(b'%')) => Some(2),
        (b'%', _) => {
            let mut j = 1;
            while j < b.len() && b"-+ #0".contains(&b[j]) {
                j += 1;
            }
            while j < b.len() && b[j].is_ascii_digit() {
                j += 1;
            }
            if j < b.len() && b[j] == b'.' {
                let k = j;
                j += 1;
                while j < b.len() && b[j].is_ascii_digit() {
                    j += 1;
                }
                if !(j < b.len() && b[j].is_ascii_alphabetic()) {
                    j = k;
                }
            }
            (j < b.len() && b[j].is_ascii_alphabetic()).then_some(j + 1)
        }
        (b'|', Some(b'c')) => (b.len() >= 10 && b[2..10].iter().all(u8::is_ascii_hexdigit)).then_some(10),
        (b'|', Some(b'r' | b'n' | b'|')) => Some(2),
        (b'|', Some(&open @ (b'T' | b'H' | b'A'))) => {
            let close = open.to_ascii_lowercase();
            let bar = b[2..].iter().position(|c| *c == b'|')? + 2;
            (b.get(bar + 1) == Some(&close)).then_some(bar + 2)
        }
        _ => None,
    }
}

// ------------------------------------------------------------- the system

static SYSTEM: RwLock<Option<&'static str>> = RwLock::new(None);

/// The app's word on the system's language (the Mac app reads it from the
/// system's preferred languages; the engine cannot): the language of a
/// settings' `auto`. Ignored when the engine does not speak it.
pub fn set_system_language(code: &str) {
    let known = languages().into_iter().find(|l| *l == code);
    if let Ok(mut s) = SYSTEM.write() {
        *s = known;
    }
}

/// The system's language, as `auto` speaks it (`Settings::set_language`).
pub fn system_language() -> &'static str {
    crate::settings::system_language()
}

/// What [`set_system_language`] set, if anything.
pub(crate) fn system_language_set() -> Option<&'static str> {
    SYSTEM.read().ok().and_then(|s| *s)
}

/// A language code from a system's (`de_DE.UTF-8`, `pt-BR`, `zh_TW`, `zh-Hant`):
/// the language when the engine speaks it, else `en`.
pub fn language_of_locale(name: &str) -> &'static str {
    let lower = name.trim().to_ascii_lowercase().replace('_', "-");
    let code = lower.split(|c: char| !c.is_ascii_alphabetic()).next().unwrap_or("");
    let wanted = match code {
        "zh" if lower.contains("tw") || lower.contains("hk") || lower.contains("mo") || lower.contains("hant") => "zh-TW",
        "zh" => "zh-CN",
        other => other,
    };
    languages().into_iter().find(|l| *l == wanted).unwrap_or("en")
}

// ------------------------------------------------------------- formats

/// The locale of a language as Blizzard's API and the systems write it
/// (`it_IT`, `de_DE`, `zh_TW`): the one place the engine maps a language
/// to a locale.
pub fn locale(lang: &str) -> &'static str {
    match lang {
        "it" => "it_IT",
        "de" => "de_DE",
        "fr" => "fr_FR",
        "es" => "es_ES",
        "pt" => "pt_BR",
        "ru" => "ru_RU",
        "ko" => "ko_KR",
        "zh-TW" => "zh_TW",
        "zh-CN" => "zh_CN",
        _ => "en_US",
    }
}

/// The thousands' separator and the decimal one of each language: the one
/// place the engine maps a language to how numbers are written.
pub fn separators(lang: &str) -> (&'static str, &'static str) {
    match lang {
        "it" | "de" | "es" | "pt" => (".", ","),
        "fr" | "ru" => ("\u{202f}", ","),
        _ => (",", "."),
    }
}

/// A number already formatted with a point (`0.173`), with the language's
/// decimal separator (`0,173`).
pub fn decimal(lang: &str, formatted: &str) -> String {
    match separators(lang).1 {
        "." => formatted.to_string(),
        sep => formatted.replace('.', sep),
    }
}

/// A count with its thousands grouped as the language writes them (`3.150`,
/// `3,150`).
pub fn group(lang: &str, n: u64) -> String {
    let sep = separators(lang).0;
    let digits = n.to_string();
    let mut out = String::with_capacity(digits.len() + 4);
    for (i, ch) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i) % 3 == 0 {
            out.push_str(sep);
        }
        out.push(ch);
    }
    out
}

/// A symbol a translator may set (`coin.gold`, `coin.silver`,
/// `coin.copper`): Italian and English write `g`, `s` and `c`, another
/// language its catalogue's, else the English one.
pub fn symbol(lang: &str, key: &str) -> String {
    let default = match key {
        "coin.gold" => "g",
        "coin.silver" => "s",
        "coin.copper" => "c",
        other => other,
    };
    match forced().unwrap_or(lang) {
        "it" | "en" | PSEUDO => default.to_string(),
        other => catalogue(other).and_then(|c| c.get(key)).map_or_else(|| default.to_string(), String::clone),
    }
}

/// `50s`, `1g 20s`, `35c`, as the game writes amounts, with the language's
/// letters.
pub fn coins(lang: &str, copper: i64) -> String {
    let (g, s, c) = (copper / 10_000, (copper / 100) % 100, copper % 100);
    let (gs, ss, cs) = (symbol(lang, "coin.gold"), symbol(lang, "coin.silver"), symbol(lang, "coin.copper"));
    match (g, s, c) {
        (0, 0, c) => format!("{c}{cs}"),
        (0, s, 0) => format!("{s}{ss}"),
        (0, s, c) => format!("{s}{ss} {c}{cs}"),
        (g, 0, _) => format!("{g}{gs}"),
        (g, s, _) => format!("{g}{gs} {s}{ss}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn italian_and_english_stay_inline_and_others_fall_back_to_english() {
        assert_eq!(text("it", "Mercato", "Market"), "Mercato");
        assert_eq!(text("en", "Mercato", "Market"), "Market");
        // A language without a catalogue: English.
        assert_eq!(text("tlh", "Mercato", "Market"), "Market");
        assert_eq!(text("", "Mercato", "Market"), "Market");
        assert_eq!(languages()[..2], ["it", "en"]);
        assert!(is_language("it") && is_language("en") && !is_language("xx") && !is_language("auto"));
    }

    #[test]
    fn placeholders_are_filled_once_and_unknown_ones_stay() {
        let n = 12;
        assert_eq!(text_with("en", "Circa {n} minuti", "About {n} minutes", &[("n", &n)]), "About 12 minutes");
        assert_eq!(text_with("it", "Circa {n} minuti", "About {n} minutes", &[("n", &n)]), "Circa 12 minuti");
        assert_eq!(fill("{a} and {b}, {a}", &[("a", &"{b}"), ("b", &2)]), "{b} and 2, {b}");
        assert_eq!(fill("{x} {} {1} { y}", &[("y", &1)]), "{x} {} {1} { y}");
        assert_eq!(fill("50% {n", &[("n", &1)]), "50% {n");
    }

    #[test]
    fn the_pseudo_locale_is_the_scripts() {
        let cases = include_str!("../../../i18n/pseudo.tsv");
        let mut n = 0;
        for line in cases.lines().filter(|l| !l.starts_with('#')) {
            let (input, output) = line.split_once('\t').expect("input<TAB>output");
            assert_eq!(pseudo(input), output, "{input}");
            n += 1;
        }
        assert!(n >= 6, "{n} cases");
        assert_eq!(text(PSEUDO, "Oggi", "Today"), "[Tôðàý ~~]");
    }

    #[test]
    fn locales_numbers_and_coins() {
        // A language the engine speaks, else English.
        let spoken = |code: &'static str| if is_language(code) { code } else { "en" };
        for (name, lang) in [("it_IT.UTF-8", "it"), ("en_US", "en"), ("de_DE", spoken("de")), ("zh_TW", spoken("zh-TW")), ("zh-Hant-HK", spoken("zh-TW")), ("zh_CN", spoken("zh-CN")), ("tlh", "en"), ("C", "en"), ("", "en")] {
            assert_eq!(language_of_locale(name), lang, "{name}");
        }
        assert_eq!((locale("it"), locale("en"), locale("zh-TW"), locale("xx")), ("it_IT", "en_US", "zh_TW", "en_US"));
        assert_eq!(group("it", 3_150), "3.150");
        assert_eq!(group("en", 1_234_567), "1,234,567");
        assert_eq!(group("en", 999), "999");
        assert_eq!(decimal("it", "0.173"), "0,173");
        assert_eq!(decimal("en", "0.173"), "0.173");
        assert_eq!(coins("en", 12_345), "1g 23s");
        assert_eq!(coins("it", 45), "45c");
        assert_eq!(coins("de", 2_000), "20s");
        assert_eq!(symbol("tlh", "coin.gold"), "g");
    }

    #[test]
    fn every_catalogue_built_in_reads_and_is_spoken() {
        for (code, json) in catalogues::CATALOGUES {
            let entries: HashMap<String, String> = serde_json::from_str(json).unwrap_or_else(|e| panic!("i18n/engine/{code}.json: {e}"));
            assert!(is_language(code) && languages().contains(code), "{code}");
            for (en, translated) in entries.iter().filter(|(k, v)| !v.is_empty() && !k.starts_with("coin.")) {
                assert_eq!(&text(code, "", en), translated, "{code}: {en}");
            }
            // A key it lacks: English.
            assert_eq!(text(code, "", "A text no catalogue has"), "A text no catalogue has");
        }
    }
}
