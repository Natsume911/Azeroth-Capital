//! Today's plan at two levels of detail
//! ([`Settings::detail_mode`](crate::settings::Settings)), worked out once
//! here so both apps and every surface to come say the same: what a card
//! says in plain words (the advice, [`advice_words`]; how far to trust it,
//! [`reliability`]), the figures an advanced line adds (in
//! [`crate::today`]), the explanation behind every line ([`explain_line`])
//! and how good the data under the plan are ([`DataQuality`]).
//!
//! **How far to trust a line** is one word, from what its figure rests on:
//!
//! * `low` when the line carries a sign of doubt ([`capital_core::doubt`]),
//!   when its kind of prices fails its test at this house or its sales are
//!   not measured (no range can be given), or when its measured range loses
//!   [`WEAK_LOSS_TENTHS`] times in 10 or more;
//! * `high` when its range is measured on this house's prices, on
//!   [`RELIABLE_CASES`] cases or more, it loses [`STRONG_LOSS_TENTHS`] time
//!   in 10 at most and the days until its gold is back are known;
//! * `medium` otherwise: a first estimate (no range yet), a range on few
//!   cases, a loss 2 times in 10, days to sell unknown.
//!
//! Prices over [`FRESH_SECS`] old make it `medium` at most, over
//! [`STALE_SECS`] `low` ([`aged`]).
//!
//! **How good the data are** is one word for the plan, from the age of
//! this house's prices, the days of the last seven its sales were measured
//! on, and the age of the player's own data (the addon's last reading of
//! the character the plan is for):
//!
//! * `poor`: no prices of this house, or prices older than
//!   [`STALE_SECS`] (a day);
//! * `good`: prices at most [`FRESH_SECS`] old (3 hours), sales measured
//!   here on [`GOOD_DAYS`] of the last 7 days or more (a day counts with
//!   [`DAY_HOURS`] hours observed), the character read within
//!   [`OWN_STALE_SECS`] (3 days);
//! * `fair` otherwise.

use serde::{Deserialize, Serialize};

use capital_core::auctions::SourceKind;
use capital_core::character::Character;
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::outcome::{Evidence, OwnLevel, Outcome};
use capital_core::pricing::PriceBook;
use capital_core::{ItemId, Timestamp, DAY};

use crate::analysis::{coins, tr};
use crate::settings::Settings;
use crate::why::MoveView;
use crate::today::{times_in_ten, TodayLine};
use crate::{Engine, Result};
use crate::i18n::trf;

/// Cases a measured range rests on before its line can be called `high`.
pub const RELIABLE_CASES: u32 = 30;
/// A measured range that loses this many times in 10 or more is `low`.
pub const WEAK_LOSS_TENTHS: u8 = 3;
/// A measured range that loses at most this many times in 10 can be `high`.
pub const STRONG_LOSS_TENTHS: u8 = 1;

/// Prices at most this old (seconds) can make the data `good`.
pub const FRESH_SECS: i64 = 3 * 3_600;
/// Prices older than this make them `poor`.
pub const STALE_SECS: i64 = DAY;
/// Days of the last seven with this house's sales measured, for `good`.
pub const GOOD_DAYS: u32 = 5;
/// Hours of a day observed for it to count as a day measured.
pub const DAY_HOURS: i64 = 12;
/// The player's own data older than this keep the data from `good`.
pub const OWN_STALE_SECS: i64 = 3 * DAY;

/// How far a line's figure can be trusted ([module docs](self)).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reliability {
    High,
    Medium,
    Low,
}

impl Reliability {
    pub fn as_str(self) -> &'static str {
        match self {
            Reliability::High => "high",
            Reliability::Medium => "medium",
            Reliability::Low => "low",
        }
    }
}

/// A line's word and why, one code each: `doubt`, `cannot_estimate`,
/// `not_measured`, `loses_often` (low); `first_estimate`, `few_cases`,
/// `loses_sometimes`, `days_unknown` (medium); `measured` (high).
pub fn reliability(o: &Outcome, doubt: &[String], sell_days: Option<f64>) -> (Reliability, Vec<&'static str>) {
    let mut low: Vec<&'static str> = Vec::new();
    let mut medium: Vec<&'static str> = Vec::new();
    if !doubt.is_empty() {
        low.push("doubt");
    }
    match o.evidence {
        Evidence::CannotEstimate => low.push("cannot_estimate"),
        Evidence::NotMeasured => low.push("not_measured"),
        Evidence::FirstEstimate => medium.push("first_estimate"),
        Evidence::Market => {
            match o.loss_tenths() {
                Some(n) if n >= WEAK_LOSS_TENTHS => low.push("loses_often"),
                Some(n) if n > STRONG_LOSS_TENTHS => medium.push("loses_sometimes"),
                _ => {}
            }
            if o.cases < RELIABLE_CASES {
                medium.push("few_cases");
            }
        }
    }
    if !sell_days.is_some_and(f64::is_finite) {
        medium.push("days_unknown");
    }
    if !low.is_empty() {
        (Reliability::Low, low)
    } else if !medium.is_empty() {
        (Reliability::Medium, medium)
    } else {
        (Reliability::High, vec!["measured"])
    }
}

/// A line's word once the age of this house's prices is counted
/// ([`FRESH_SECS`], [`STALE_SECS`]): at most `medium` with prices over 3
/// hours old (`prices_old`), `low` with prices over a day old
/// (`prices_stale`), whatever else speaks for it.
pub fn aged(line: (Reliability, Vec<&'static str>), prices_age: Option<i64>) -> (Reliability, Vec<&'static str>) {
    let (word, mut reasons) = line;
    let (most, why) = match prices_age {
        Some(a) if a > STALE_SECS => (Reliability::Low, "prices_stale"),
        Some(a) if a > FRESH_SECS => (Reliability::Medium, "prices_old"),
        _ => return (word, reasons),
    };
    match (word, most) {
        // (What was said for a better word goes with it.)
        (Reliability::High, _) | (Reliability::Medium, Reliability::Low) => (most, vec![why]),
        (Reliability::Low, Reliability::Medium) => (word, reasons),
        _ => {
            reasons.push(why);
            (word, reasons)
        }
    }
}

/// What old prices ask before anything else, for the next move and for the
/// alert: "Prices read 12 days ago: refresh them before you buy."
pub(crate) fn refresh_words(settings: &Settings, age: i64) -> String {
    trf(settings, "Prezzi letti {ago}: aggiornali prima di comprare.", "Prices read {ago}: refresh them before you buy.", &[("ago", &ago_words(settings, age))])
}

/// The reason for the next move, after the age of the prices it rests on
/// when they are over [`FRESH_SECS`] old. `buys`: the move spends gold.
pub fn aged_why(settings: &Settings, why: Option<String>, prices_age: Option<i64>, buys: bool) -> Option<String> {
    match prices_age {
        Some(a) if a > FRESH_SECS && buys => why.map(|w| format!("{} {w}", refresh_words(settings, a))),
        Some(a) if a > FRESH_SECS => why.map(|w| format!("{} {w}", trf(settings, "Prezzi letti {ago}: prima aggiornali.", "Prices read {ago}: refresh them first.", &[("ago", &ago_words(settings, a))]))),
        _ => why,
    }
}

/// The word itself, as the apps show it.
pub fn reliability_name(settings: &Settings, r: Reliability) -> String {
    match r {
        Reliability::High => tr(settings, "Alta", "High"),
        Reliability::Medium => tr(settings, "Media", "Medium"),
        Reliability::Low => tr(settings, "Bassa", "Low"),
    }
}

/// Why a line has its word, in words: "A first estimate from the latest
/// prices; days to sell unknown". Never a digit the sample cannot carry: a
/// range on few cases is said to be one.
pub fn reliability_words(settings: &Settings, o: &Outcome, doubt_text: Option<&str>, reasons: &[&str]) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    let loses = || {
        let times = times_in_ten(settings, o.loss_tenths().unwrap_or(0));
        trf(settings, "perde {times}", "loses {times}", &[("times", &times)])
    };
    let words: Vec<String> = reasons
        .iter()
        .map(|r| match *r {
            "doubt" => match doubt_text {
                Some(d) => trf(settings, "da controllare: {d}", "to check: {d}", &[("d", &d)]),
                None => t("da controllare", "to check"),
            },
            "cannot_estimate" => t("prezzi di una classe che qui non regge la prova", "its kind of prices fails its test at this house"),
            "not_measured" => t("vendite non misurate in questa casa", "sales not measured at this house"),
            "loses_often" | "loses_sometimes" => loses(),
            "first_estimate" => t("stima iniziale dagli ultimi prezzi", "a first estimate from the latest prices"),
            "few_cases" => t("misurata su pochi casi passati", "measured on few past cases"),
            "days_unknown" => t("giorni per vendere sconosciuti", "days to sell unknown"),
            "prices_old" => t("prezzi di più di 3 ore fa", "prices over 3 hours old"),
            "prices_stale" => t("prezzi di più di un giorno fa", "prices over a day old"),
            "measured" => {
                let n = o.cases;
                let lose = loses();
                trf(settings, "misurata su {n} casi passati, {lose}", "measured on {n} past cases, {lose}", &[("n", &n), ("lose", &lose)])
            }
            other => other.to_string(),
        })
        .collect();
    capitalized(&words.join("; "))
}

/// The first letter in capitals.
pub(crate) fn capitalized(s: &str) -> String {
    let mut c = s.chars();
    match c.next() {
        Some(f) => f.to_uppercase().collect::<String>() + c.as_str(),
        None => String::new(),
    }
}

/// What a line asks, in a few words, for a card: "Craft 10", "Buy 12, at
/// most 1g 20s each, and resell", "Sell 5" (the item's name beside it).
pub fn advice_words(settings: &Settings, kind: &str, quantity: u64, gold: Copper, buy_max: Option<Copper>) -> String {
    let n = quantity;
    let p = buy_max.map(|p| coins(&settings.language, p)).unwrap_or_default();
    let values: [(&str, &dyn std::fmt::Display); 2] = [("n", &n), ("p", &p)];
    match kind {
        "craft" if gold > 0 => trf(settings, "Compra i materiali e crea {n}", "Buy the materials and craft {n}", &[("n", &n)]),
        "craft" => trf(settings, "Crea {n}", "Craft {n}", &[("n", &n)]),
        "cooldown" if gold > 0 => trf(settings, "Compra i materiali e crea {n} (cooldown pronto)", "Buy the materials and craft {n} (cooldown ready)", &[("n", &n)]),
        "cooldown" => trf(settings, "Crea {n} (cooldown pronto)", "Craft {n} (cooldown ready)", &[("n", &n)]),
        "flip" if buy_max.is_some() => trf(settings, "Compra {n}, al massimo {p} l'uno, e rivendi all'asta", "Buy {n}, at most {p} each, and resell at auction", &values),
        "flip" => trf(settings, "Compra {n} e rivendi all'asta", "Buy {n} and resell at auction", &values),
        "resale" => match buy_max {
            Some(p) => {
                let p = coins(&settings.language, p);
                trf(settings, "Compra {n} dal mercante a {p} l'uno e vendi all'asta", "Buy {n} from the merchant at {p} each and sell at auction", &[("n", &n), ("p", &p)])
            }
            None => trf(settings, "Compra {n} dal mercante e vendi all'asta", "Buy {n} from the merchant and sell at auction", &[("n", &n)]),
        },
        "disenchant" if buy_max.is_some() => trf(settings, "Compra {n}, al massimo {p} l'uno, e disincanta", "Buy {n}, at most {p} each, and disenchant", &values),
        "disenchant" => trf(settings, "Compra {n} e disincanta", "Buy {n} and disenchant", &values),
        "carry" if buy_max.is_some() => trf(settings, "Compra {n}, al massimo {p} l'uno, e vendi nell'altra casa d'aste", "Buy {n}, at most {p} each, and sell at the other auction house", &values),
        "carry" => trf(settings, "Compra {n} e vendi nell'altra casa d'aste", "Buy {n} and sell at the other auction house", &values),
        _ => trf(settings, "Vendi {n}", "Sell {n}", &[("n", &n)]),
    }
}

/// How long ago, in words: "just now", "18 minutes ago", "2 hours ago",
/// "3 days ago".
pub fn ago_words(settings: &Settings, secs: i64) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    let minutes = secs.max(0) / 60;
    if minutes < 1 {
        t("adesso", "just now")
    } else if minutes == 1 {
        t("un minuto fa", "a minute ago")
    } else if minutes < 60 {
        trf(settings, "{minutes} minuti fa", "{minutes} minutes ago", &[("minutes", &minutes)])
    } else if minutes < 48 * 60 {
        let hours = (minutes as f64 / 60.0).round() as i64;
        if hours <= 1 {
            t("un'ora fa", "an hour ago")
        } else {
            trf(settings, "{hours} ore fa", "{hours} hours ago", &[("hours", &hours)])
        }
    } else {
        let days = secs / DAY;
        trf(settings, "{days} giorni fa", "{days} days ago", &[("days", &days)])
    }
}

/// An amount with its sign, as a gain or a loss: "+12g 30s", "-3g".
fn signed(lang: &str, c: Copper) -> String {
    match c {
        c if c > 0 => format!("+{}", coins(lang, c)),
        c if c < 0 => format!("-{}", coins(lang, -c)),
        _ => coins(lang, 0),
    }
}

/// A count said with no more precision than it has: whole from one, "less
/// than one" under it.
fn count_words(settings: &Settings, v: f64) -> String {
    if v >= 1.0 {
        format!("{:.0}", v.round())
    } else {
        tr(settings, "meno di uno", "less than one")
    }
}

/// A return as a percentage: whole when its figure is measured, to the
/// nearest ten and said "about" when it is a first estimate.
pub fn roi_words(settings: &Settings, roi: f64, measured: bool) -> String {
    let pct = roi * 100.0;
    if measured {
        format!("{:.0}%", pct.round())
    } else {
        let p = (pct / 10.0).round() * 10.0;
        trf(settings, "circa {p}%", "about {p}%", &[("p", &format!("{p:.0}"))])
    }
}

/// A sentence after a colon: a small letter, but a German noun keeps its
/// capital.
fn uncapitalized(settings: &Settings, s: &str) -> String {
    let mut rest = s.chars();
    match rest.next() {
        Some(first) if settings.language != "de" => first.to_lowercase().collect::<String>() + rest.as_str(),
        _ => s.to_string(),
    }
}

// ------------------------------------------------------------ explanation

/// Why a line is advised, what it can earn, what would change the advice,
/// how reliable the estimate is and how fresh the data are, in sentences in
/// the app's language: the panel behind a line's "Why?" in both modes.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct LineExplain {
    pub why: Vec<String>,
    pub earn: Vec<String>,
    /// The prices past which it is no longer good advice, and how often a
    /// price that moved like its own comes back ([`change_words`]).
    #[serde(default)]
    pub change: Vec<String>,
    pub reliable: Vec<String>,
    pub fresh: Vec<String>,
}

/// What a kind of line is, in a sentence.
fn kind_sentence(settings: &Settings, l: &TodayLine) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    match l.kind.as_str() {
        "craft" if l.outlet.as_deref() == Some("disenchant") => t(
            "Un lotto di creazioni da disincantare: contano polveri ed essenze, meno i materiali.",
            "A batch of crafts to disenchant: what counts is the dust and essences, less the materials.",
        ),
        "craft" => t(
            "Un lotto di creazioni: quello che rendono i pezzi, meno i materiali e i depositi che può perdere.",
            "A batch of crafts: what its units fetch, less the materials and the deposits it may lose.",
        ),
        "cooldown" => t("Un cooldown di professione pronto adesso: la sua creazione.", "A profession cooldown ready now: its one craft."),
        "flip" => t("Un'occasione: costa meno del solito, si compra e si rimette all'asta.", "A bargain: it costs less than usual, you buy it and post it again."),
        "resale" => t("Si compra da un mercante e si vende all'asta per di più.", "Bought from a merchant and sold at auction for more."),
        "disenchant" => t("Si compra all'asta per disincantarlo: si vendono polveri ed essenze.", "Bought at auction to disenchant: the dust and essences are sold."),
        "carry" => t("Si compra qui e si vende nell'altra casa d'aste, dove vale di più.", "Bought here and sold at the other auction house, where it is worth more."),
        _ => t("Merce che hai già: venderla all'asta rende più che darla al mercante.", "Goods you already hold: selling them at auction brings more than a merchant pays."),
    }
}

/// What would change a line's advice: the price it counts on and the one
/// under which it brings nothing, the most a purchase may cost, how much
/// dearer the materials may be, and how often a price that moved like its
/// own comes back ([`crate::why`]).
fn change_words(settings: &Settings, l: &TodayLine, moved: Option<&MoveView>) -> Vec<String> {
    let c = |v: Copper| coins(&settings.language, v);
    let mut out = Vec::new();
    if let Some(max) = l.buy_max.filter(|m| *m > 0) {
        out.push(match l.kind.as_str() {
            "flip" => trf(settings, "Il prezzo d'acquisto: sopra {max} l'uno non è più un'occasione.", "The purchase price: above {max} each it is no longer a bargain.", &[("max", &c(max))]),
            _ => trf(settings, "Il prezzo d'acquisto: sopra {max} l'uno non conviene più.", "The purchase price: above {max} each it no longer pays.", &[("max", &c(max))]),
        });
    }
    if let (Some(price), Some(even)) = (l.sell_at, l.even) {
        let args: &[(&str, &dyn std::fmt::Display)] = &[("price", &c(price)), ("even", &c(even))];
        out.push(match l.kind.as_str() {
            "sell" => trf(settings, "Il prezzo di vendita: conta su {price} l'uno; sotto circa {even} conviene darli al mercante.", "The sale price: it counts on {price} each; under about {even} a merchant pays as much.", args),
            _ => trf(settings, "Il prezzo di vendita: conta su {price} l'uno; sotto circa {even} ci perdi.", "The sale price: it counts on {price} each; under about {even} you lose.", args),
        });
    }
    if matches!(l.kind.as_str(), "craft" | "cooldown") && l.gold > 0 && l.outcome.mean > 0 {
        out.push(trf(settings, "I materiali: se in tutto costano {more} in più, non rende più nulla.", "The materials: if they cost {more} more in all, it brings nothing.", &[("more", &c(l.outcome.mean))]));
    }
    out.extend(moved.and_then(|m| m.outlook.clone()));
    out
}

/// The panel behind a line ([`LineExplain`]): `next` when it is the next
/// move, `data` the plan's data, `proof` how the bargains like it turned
/// out ([`crate::proof`]), `moved` where the price of what it sells here
/// stands ([`crate::why`]), `quest` the quest that asks players to bring it
/// ([`crate::quests::words`]).
#[allow(clippy::too_many_arguments)]
pub fn explain_line(settings: &Settings, l: &TodayLine, next: bool, reliability: Reliability, data: &DataQuality, proof: Option<&str>, moved: Option<&MoveView>, quest: Option<&str>) -> LineExplain {
    let t = |it: &str, en: &str| tr(settings, it, en);
    let o = &l.outcome;
    let sentence = |s: &str| {
        let s = capitalized(s.trim());
        if s.is_empty() || s.ends_with('.') {
            s
        } else {
            s + "."
        }
    };

    // Why do you advise it?
    let mut why = vec![kind_sentence(settings, l)];
    if next {
        why.push(t(
            "È la prossima mossa: fra le righe senza dubbi, quella che rende di più per minuto di gioco.",
            "It is the next move: of the lines with no doubts, the one that brings most gold for each minute of play.",
        ));
    }
    if l.kind == "sell" {
        // A sale's reason is its listing: how long, and how soon it sells.
        let pace = match l.speed.as_deref() {
            Some("within_day") => Some(t("un'asta di un giorno di solito le vende tutte", "a day's listing usually sells them all")),
            Some("two_or_three") => Some(t("possono servire due o tre aste", "it may take two or three listings")),
            Some("slow") => Some(t("si vende lentamente", "it sells slowly")),
            _ => None,
        };
        match (l.duration, pace) {
            (Some(h), Some(p)) => why.push(trf(settings, "Mettila all'asta per {h} ore: {p}.", "List it for {h} hours: {p}.", &[("h", &h), ("p", &p)])),
            (Some(h), None) => why.push(trf(settings, "Mettila all'asta per {h} ore.", "List it for {h} hours.", &[("h", &h)])),
            (None, Some(p)) => why.push(sentence(&p)),
            (None, None) => {}
        }
        // Who else holds the goods, and why its figure is the player's own.
        why.extend(l.held_text.iter().chain(&l.own_text).map(|s| sentence(s)));
    } else if !l.why.is_empty() {
        why.push(sentence(&l.why));
    }
    // Where the price stands, and what the market shows beside it.
    if let Some(m) = moved {
        if m.moved.away() {
            why.push(m.headline.clone());
            why.extend(m.facts.iter().cloned());
        } else if l.kind == "flip" {
            why.push(t("Il prezzo di mercato è quello solito: a costare meno sono poche aste, non tutte.", "The market price is the usual one: a few auctions are cheaper, not all of them."));
        }
    }
    why.extend(l.ahead_text.iter().cloned());
    if l.kind == "flip" && moved.is_some_and(|m| m.moved.offer == Some(capital_core::moves::Offer::More)) {
        why.push(crate::why::crowd_words(settings));
    }
    why.extend(quest.map(str::to_string));
    if let Some(d) = &l.doubt_text {
        why.push(trf(settings, "Da controllare in gioco prima di comprare: {d}.", "To check in game before you buy: {d}.", &[("d", &d)]));
    }
    why.push(match &l.last_time {
        Some(last) => sentence(last),
        None => t("Nessun tuo risultato su questa mossa finora.", "No result of yours on this move so far."),
    });

    // How much can I earn?
    let over = if l.kind == "sell" { t(" in più rispetto al mercante", " over a merchant's price") } else { String::new() };
    let mut earn = Vec::new();
    match (o.p10, o.p50, o.p90) {
        (Some(lo), Some(mid), Some(hi)) if o.evidence.ranged() => earn.push(trf(settings, "Più probabile {mid}{over}: 8 casi su 10 tra {lo} e {hi}.", "Most likely {mid}{over}: 8 cases in 10 between {lo} and {hi}.", &[("mid", &signed(&settings.language, mid)), ("over", &over), ("lo", &signed(&settings.language, lo)), ("hi", &signed(&settings.language, hi))])),
        _ => earn.push(trf(settings, "Circa {mean}{over}: una stima iniziale, senza fascia.", "About {mean}{over}: a first estimate, with no range.", &[("mean", &signed(&settings.language, o.mean)), ("over", &over)])),
    }
    earn.push(match (l.gold, l.kind.as_str()) {
        (g, _) if g > 0 => trf(settings, "Impegna {g} finché l'oro non rientra.", "It ties up {g} until the gold is back.", &[("g", &coins(&settings.language, g))]),
        (_, "sell") => t("Non impegna oro: la merce è già tua.", "It ties up no gold: the goods are already yours."),
        _ => t("Non impegna oro: i materiali li hai già.", "It ties up no gold: you already have the materials."),
    });
    if let Some(r) = l.roi {
        let p = roi_words(settings, r, o.evidence.ranged());
        earn.push(trf(settings, "Rende {p} dell'oro impegnato.", "It returns {p} of the gold it ties up.", &[("p", &p)]));
    }
    if let Some(s) = &l.sell_text {
        earn.push(sentence(s));
    }
    if o.evidence.ranged() {
        if let Some(n) = o.loss_tenths() {
            let times = times_in_ten(settings, n);
            earn.push(trf(settings, "Perde {times}.", "It loses {times}.", &[("times", &times)]));
        }
    }

    // How reliable is the estimate?
    let word = reliability_name(settings, reliability).to_lowercase();
    let because = uncapitalized(settings, l.reliability_text.trim_end_matches('.'));
    let mut reliable = vec![trf(settings, "Affidabilità {word}: {because}.", "Reliability {word}: {because}.", &[("word", &word), ("because", &because)])];
    reliable.extend(proof.map(str::to_string));
    match (o.evidence, o.own.level) {
        // Tuned on, or checked against, the player's own results.
        (Evidence::Market, level) if level != OwnLevel::None => reliable.push(sentence(&crate::today::own_words(settings, &o.own))),
        (Evidence::Market, _) if o.cases >= RELIABLE_CASES => reliable.push(trf(settings, "La fascia viene dai prezzi passati di questa casa ({cases} casi), non ancora dai tuoi risultati.", "The range comes from this house's past prices ({cases} cases), not yet from your own results.", &[("cases", &o.cases)])),
        (Evidence::Market, _) => reliable.push(t(
            "La fascia viene da pochi prezzi passati di questa casa: prendila come un'indicazione.",
            "The range comes from few of this house's past prices: take it as a hint.",
        )),
        (Evidence::FirstEstimate, _) => {
            reliable.push(t("Ancora nessuna fascia: il numero è una stima dagli ultimi prezzi, non una misura.", "No range yet: the figure is an estimate from the latest prices, not a measure."));
            if !l.evidence_text.is_empty() {
                reliable.push(sentence(&l.evidence_text));
            }
        }
        _ if !l.evidence_text.is_empty() => reliable.push(sentence(&l.evidence_text)),
        _ => {}
    }
    reliable.push(match &l.doubt_text {
        Some(d) => trf(settings, "Segnali da controllare: {d}.", "Signs to check: {d}.", &[("d", &d)]),
        None => t("Nessun segnale da controllare sui prezzi di oggi.", "No sign to check on today's prices."),
    });

    // How fresh are the data?
    let mut fresh = Vec::new();
    fresh.push(match data.updated_at {
        Some(_) => trf(settings, "Prezzi di questa casa: aggiornati {age_text}.", "This house's prices: updated {age_text}.", &[("age_text", &data.age_text)]),
        None => t("Nessun prezzo di questa casa ancora.", "No prices of this house yet."),
    });
    fresh.push(match data.sales_source.as_str() {
        "demo" => t("Vendite al giorno: dati dimostrativi.", "Sales a day: demo data."),
        "region" => t("Vendite al giorno: la stima della regione, non misurate in questa casa.", "Sales a day: the region's estimate, not measured at this house."),
        _ => {
            let n = data.days_observed;
            trf(settings, "Vendite al giorno: misurate qui in {n} degli ultimi 7 giorni.", "Sales a day: measured here on {n} of the last 7 days.", &[("n", &n)])
        }
    });
    if !data.own_text.is_empty() {
        fresh.push(sentence(&data.own_text));
    }
    LineExplain { why, earn, change: change_words(settings, l, moved), reliable, fresh }
}

// ----------------------------------------------------------- data quality

/// How good the data under today's plan are ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DataQuality {
    /// `good`, `fair` or `poor`, and why in words (one clause each).
    pub word: String,
    pub reasons: Vec<String>,
    /// The market in words: "EU · Normal · Alliance".
    pub market: String,
    /// When this house's latest prices were taken, and how long ago in
    /// words ("18 minutes ago"); none without prices.
    pub updated_at: Option<Timestamp>,
    pub age_text: String,
    /// Days of the last seven with this house's sales measured
    /// ([`DAY_HOURS`] hours observed at least), and days of saved prices.
    pub days_observed: u32,
    pub history_days: f64,
    /// Units sold a day of today's items at this house (their median), and
    /// the sentence; none when no line's sales are known.
    pub sales_per_day: Option<f64>,
    pub sales_text: Option<String>,
    /// Where the prices come from (`umbral`, `blizzard`, `addon_scan`,
    /// `import`, `demo`; empty without prices) and the sales a day (`tk`:
    /// auctionhouse.tk.gg, `scans`: the app's own hourly scans of the
    /// official feed, `region`: the region's estimate, `demo`); each
    /// source in words, the player's own data last.
    pub price_source: String,
    pub sales_source: String,
    pub sources: Vec<String>,
    /// When the addon last read the character the plan is for, and that in
    /// a sentence ("Your character: read by the addon 2 hours ago").
    pub own_at: Option<Timestamp>,
    pub own_text: String,
    /// The prices are the demo's.
    pub demo: bool,
}

/// The data's word and why, one code each: `no_prices`, `prices_stale`
/// (poor); `prices_old`, `few_days`, `own_missing`, `own_old` (fair);
/// `fresh` (good). Ages in seconds.
pub fn data_word(prices_age: Option<i64>, days_observed: u32, own_age: Option<i64>) -> (&'static str, Vec<&'static str>) {
    let mut poor = Vec::new();
    let mut fair = Vec::new();
    match prices_age {
        None => poor.push("no_prices"),
        Some(a) if a > STALE_SECS => poor.push("prices_stale"),
        Some(a) if a > FRESH_SECS => fair.push("prices_old"),
        Some(_) => {}
    }
    if days_observed < GOOD_DAYS {
        fair.push("few_days");
    }
    match own_age {
        None => fair.push("own_missing"),
        Some(a) if a > OWN_STALE_SECS => fair.push("own_old"),
        Some(_) => {}
    }
    if !poor.is_empty() {
        poor.extend(fair);
        ("poor", poor)
    } else if !fair.is_empty() {
        ("fair", fair)
    } else {
        ("good", vec!["fresh"])
    }
}

/// The market in words: "EU · Normal · Alliance".
pub fn market_words(settings: &Settings, market: &MarketKey) -> String {
    let ruleset = match market.ruleset.as_str() {
        "normal" => tr(settings, "Normale", "Normal"),
        "pvp" => "PvP".to_string(),
        "rp" => tr(settings, "GdR", "RP"),
        "rp-pvp" => tr(settings, "GdR-PvP", "RP-PvP"),
        other => capitalized(other),
    };
    format!("{} · {ruleset} · {}", market.region.as_str().to_uppercase(), crate::cross_market::house_name(settings, market.house))
}

/// The median of what is known, none without any.
fn median(mut v: Vec<f64>) -> Option<f64> {
    v.retain(|x| x.is_finite());
    if v.is_empty() {
        return None;
    }
    v.sort_by(|a, b| a.total_cmp(b));
    let n = v.len();
    Some(if n % 2 == 1 { v[n / 2] } else { (v[n / 2 - 1] + v[n / 2]) / 2.0 })
}

impl Engine {
    /// How good the data under today's plan are, for `character` at
    /// `market`; `items`, what today's lines sell here.
    pub(crate) fn data_quality(&self, settings: &Settings, market: &MarketKey, character: Option<&Character>, origin: &crate::tk::SalesOrigin, book: Option<&PriceBook>, items: &[ItemId], now: Timestamp) -> Result<DataQuality> {
        let t = |it: &str, en: &str| tr(settings, it, en);
        let (info, scanned, span) = {
            let db = self.db();
            let info = db.latest_snapshot_info(market)?.filter(|i| i.quote_count > 0);
            (info, db.scanned_by_day(market, now - 7 * DAY)?, db.history_span(market)?)
        };
        let demo = info.as_ref().is_some_and(|i| i.source == SourceKind::Demo);
        let updated_at = info.as_ref().map(|i| i.taken_at);
        let age = updated_at.map(|at| (now - at).max(0));
        let days_observed = scanned.iter().filter(|(_, secs)| *secs >= DAY_HOURS * 3_600).count().min(7) as u32;
        let own_at = character.map(|c| c.updated_at).filter(|at| *at > 0);
        let own_age = own_at.map(|at| (now - at).max(0));
        let sales_source = if demo {
            "demo"
        } else if origin.by_tk() {
            "tk"
        } else if origin.measured() {
            "scans"
        } else {
            "region"
        };
        let (word, codes) = data_word(age, days_observed, own_age);
        let reasons = codes
            .iter()
            .map(|c| match *c {
                "no_prices" => t("nessun prezzo di questa casa", "no prices of this house"),
                "prices_stale" => t("prezzi di più di un giorno fa", "prices over a day old"),
                "prices_old" => t("prezzi di più di 3 ore fa", "prices over 3 hours old"),
                "few_days" if sales_source == "demo" => t("vendite dimostrative, non misurate", "demo sales, not measured"),
                "few_days" if days_observed == 0 => t("vendite non misurate in questa casa: la stima della regione", "sales not measured at this house: the region's estimate"),
                "few_days" => trf(settings, "vendite misurate qui solo in {days_observed} degli ultimi 7 giorni", "sales measured here on only {days_observed} of the last 7 days", &[("days_observed", &days_observed)]),
                "own_missing" => t("il tuo personaggio non è ancora stato letto", "your character not read yet"),
                "own_old" => t("il tuo personaggio letto più di 3 giorni fa", "your character read over 3 days ago"),
                _ => trf(settings, "prezzi recenti, vendite misurate qui in {days_observed} degli ultimi 7 giorni", "fresh prices, sales measured here on {days_observed} of the last 7 days", &[("days_observed", &days_observed)]),
            })
            .collect();
        let sales_per_day = book.and_then(|b| median(items.iter().filter_map(|i| b.sold_per_day(*i)).collect()));
        let sales_text = sales_per_day.map(|v| {
            let n = count_words(settings, v);
            trf(settings, "Gli oggetti del piano: {n} venduti al giorno qui (mediana)", "Today's items: {n} sold a day here (median)", &[("n", &n)])
        });
        let mut sources = Vec::new();
        if let Some(i) = &info {
            sources.push(match i.source {
                SourceKind::Umbral => t("Prezzi: Umbral Market", "Prices: Umbral Market"),
                SourceKind::Blizzard => t("Prezzi: il feed ufficiale di Blizzard, letto dall'app", "Prices: Blizzard's official feed, read by the app"),
                SourceKind::AddonScan => t("Prezzi: la tua scansione in gioco", "Prices: your scan in game"),
                SourceKind::Import => t("Prezzi: un file importato", "Prices: an imported file"),
                SourceKind::Demo => t("Prezzi: dati dimostrativi, inventati", "Prices: demo data, invented"),
            });
        }
        sources.push(match sales_source {
            "demo" => t("Vendite al giorno: dati dimostrativi", "Sales a day: demo data"),
            "tk" => t("Vendite al giorno: auctionhouse.tk.gg, misurate in questa casa", "Sales a day: auctionhouse.tk.gg, measured at this house"),
            "scans" => t("Vendite al giorno: le scansioni orarie dell'app di questa casa", "Sales a day: the app's hourly scans of this house"),
            _ => t("Vendite al giorno: la stima della regione, dalla fonte dei prezzi", "Sales a day: the region's estimate, from the price source"),
        });
        let own_text = match (character, own_age) {
            (Some(c), Some(a)) => {
                let ago = ago_words(settings, a);
                trf(settings, "{name}: letto dall'addon {ago}", "{name}: read by the addon {ago}", &[("name", &c.name), ("ago", &ago)])
            }
            _ => t("Il tuo personaggio: non ancora letto dall'addon", "Your character: not read by the addon yet"),
        };
        sources.push(own_text.clone());
        Ok(DataQuality {
            word: word.into(),
            reasons,
            market: market_words(settings, market),
            updated_at,
            age_text: age.map(|a| ago_words(settings, a)).unwrap_or_else(|| t("mai", "never")),
            days_observed,
            history_days: span.map(|(a, b, _)| (b - a) as f64 / DAY as f64).unwrap_or(0.0),
            sales_per_day,
            sales_text,
            price_source: info.as_ref().map(|i| i.source.as_str().to_string()).unwrap_or_default(),
            sales_source: sales_source.into(),
            sources,
            own_at,
            own_text,
            demo,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::outcome::{Evidence, Outcome};

    fn ranged(cases: u32, p_loss: f64) -> Outcome {
        Outcome { p10: Some(-100), p50: Some(1_000), p90: Some(3_000), mean: 1_100, p_loss: Some(p_loss), evidence: Evidence::Market, cases, ..Default::default() }
    }

    #[test]
    fn a_line_is_trusted_by_what_its_figure_rests_on() {
        let none: Vec<String> = Vec::new();
        // A measured range on enough cases that rarely loses, days known: high.
        assert_eq!(reliability(&ranged(412, 0.05), &none, Some(1.0)), (Reliability::High, vec!["measured"]));
        assert_eq!(reliability(&ranged(RELIABLE_CASES, 0.14), &none, Some(3.0)).0, Reliability::High, "1 time in 10 is still high");
        // A first estimate (no range yet): medium at best.
        assert_eq!(reliability(&Outcome::point(5_000, Evidence::FirstEstimate), &none, Some(1.0)), (Reliability::Medium, vec!["first_estimate"]));
        // A range on few cases, a loss 2 times in 10, days unknown: medium.
        assert_eq!(reliability(&ranged(RELIABLE_CASES - 1, 0.05), &none, Some(1.0)), (Reliability::Medium, vec!["few_cases"]));
        assert_eq!(reliability(&ranged(412, 0.2), &none, Some(1.0)), (Reliability::Medium, vec!["loses_sometimes"]));
        assert_eq!(reliability(&ranged(412, 0.05), &none, None), (Reliability::Medium, vec!["days_unknown"]));
        // Low: a sign of doubt whatever the rest, a range that loses 3 times
        // in 10, a figure that cannot be estimated or whose sales are not
        // measured.
        assert_eq!(reliability(&ranged(412, 0.05), &["bag".to_string()], Some(1.0)), (Reliability::Low, vec!["doubt"]));
        assert_eq!(reliability(&ranged(412, 0.25), &none, Some(1.0)).0, Reliability::Low, "0.25 rounds to 3 in 10");
        assert_eq!(reliability(&Outcome::point(5_000, Evidence::CannotEstimate), &none, Some(1.0)), (Reliability::Low, vec!["cannot_estimate"]));
        assert_eq!(reliability(&Outcome::point(5_000, Evidence::NotMeasured), &none, None), (Reliability::Low, vec!["not_measured"]));
        // Prices over 3 hours old: medium at most; over a day: low.
        let high = || reliability(&ranged(412, 0.05), &none, Some(1.0));
        let first = || reliability(&Outcome::point(5_000, Evidence::FirstEstimate), &none, Some(1.0));
        let low = || reliability(&ranged(412, 0.05), &["bag".to_string()], Some(1.0));
        assert_eq!((aged(high(), None), aged(high(), Some(FRESH_SECS))), (high(), high()));
        assert_eq!(aged(high(), Some(FRESH_SECS + 1)), (Reliability::Medium, vec!["prices_old"]));
        assert_eq!(aged(first(), Some(DAY)), (Reliability::Medium, vec!["first_estimate", "prices_old"]));
        assert_eq!(aged(first(), Some(30 * 3_600)), (Reliability::Low, vec!["prices_stale"]));
        assert_eq!(aged(low(), Some(5 * 3_600)), low());
        assert_eq!(aged(low(), Some(30 * 3_600)), (Reliability::Low, vec!["doubt", "prices_stale"]));
        assert_eq!(reliability_words(&Settings::default(), &ranged(412, 0.05), None, &["prices_stale"]), "Prices over a day old");
        // In words, the digits only where the sample carries them.
        let en = Settings::default();
        let it = Settings { language: "it".into(), ..Settings::default() };
        let o = ranged(412, 0.05);
        assert_eq!(reliability_words(&en, &o, None, &["measured"]), "Measured on 412 past cases, loses 1 time in 10");
        assert_eq!(reliability_words(&it, &o, None, &["measured"]), "Misurata su 412 casi passati, perde 1 volta su 10");
        assert_eq!(reliability_words(&en, &ranged(12, 0.05), None, &["few_cases", "days_unknown"]), "Measured on few past cases; days to sell unknown");
        assert_eq!(reliability_words(&en, &Outcome::point(5_000, Evidence::FirstEstimate), None, &["first_estimate"]), "A first estimate from the latest prices", "true of prices three days old as well");
        assert_eq!(reliability_words(&en, &o, Some("more than one bag holds"), &["doubt"]), "To check: more than one bag holds");
        assert_eq!(reliability_name(&it, Reliability::Medium), "Media");
    }

    #[test]
    fn the_data_are_good_fair_or_poor_by_age_days_measured_and_the_players_own() {
        let hour = 3_600;
        assert_eq!(data_word(Some(18 * 60), 7, Some(2 * hour)), ("good", vec!["fresh"]));
        assert_eq!(data_word(Some(FRESH_SECS), GOOD_DAYS, Some(OWN_STALE_SECS)).0, "good", "the limits are inside");
        assert_eq!(data_word(Some(FRESH_SECS + 1), 7, Some(hour)), ("fair", vec!["prices_old"]));
        assert_eq!(data_word(Some(hour), GOOD_DAYS - 1, Some(hour)), ("fair", vec!["few_days"]));
        assert_eq!(data_word(Some(hour), 7, None), ("fair", vec!["own_missing"]));
        assert_eq!(data_word(Some(hour), 7, Some(OWN_STALE_SECS + 1)), ("fair", vec!["own_old"]));
        assert_eq!(data_word(None, 7, Some(hour)), ("poor", vec!["no_prices"]));
        assert_eq!(data_word(Some(STALE_SECS + 1), 0, Some(hour)), ("poor", vec!["prices_stale", "few_days"]));
    }

    #[test]
    fn ages_counts_and_returns_are_said_without_false_precision() {
        let en = Settings::default();
        let it = Settings { language: "it".into(), ..Settings::default() };
        assert_eq!(ago_words(&en, 20), "just now");
        assert_eq!(ago_words(&en, 18 * 60 + 30), "18 minutes ago");
        assert_eq!(ago_words(&it, 18 * 60), "18 minuti fa");
        assert_eq!(ago_words(&en, 90 * 60), "2 hours ago");
        assert_eq!(ago_words(&it, 60 * 60), "un'ora fa");
        assert_eq!(ago_words(&en, 3 * DAY + 5), "3 days ago");
        assert_eq!(count_words(&en, 41.6), "42");
        assert_eq!(count_words(&en, 0.4), "less than one");
        assert_eq!(roi_words(&en, 0.4271, true), "43%");
        assert_eq!(roi_words(&en, 0.4271, false), "about 40%");
        assert_eq!(roi_words(&it, 0.4271, false), "circa 40%");
        assert_eq!(signed("en", 123_456), "+12g 34s");
        assert_eq!(signed("en", -500), "-5s");
    }

    #[test]
    fn the_advice_says_the_action_in_a_few_words() {
        let en = Settings::default();
        let it = Settings { language: "it".into(), ..Settings::default() };
        assert_eq!(advice_words(&en, "craft", 10, 0, None), "Craft 10");
        assert_eq!(advice_words(&en, "craft", 10, 5_000, None), "Buy the materials and craft 10");
        assert_eq!(advice_words(&en, "flip", 12, 9_000, Some(12_000)), "Buy 12, at most 1g 20s each, and resell at auction");
        assert_eq!(advice_words(&it, "flip", 12, 9_000, Some(12_000)), "Compra 12, al massimo 1g 20s l'uno, e rivendi all'asta");
        assert_eq!(advice_words(&en, "resale", 3, 300, Some(100)), "Buy 3 from the merchant at 1s each and sell at auction");
        assert_eq!(advice_words(&en, "cooldown", 1, 5_000, None), "Buy the materials and craft 1 (cooldown ready)");
        assert_eq!(advice_words(&en, "cooldown", 1, 0, None), "Craft 1 (cooldown ready)");
        assert_eq!(advice_words(&en, "sell", 5, 0, None), "Sell 5");
        assert_eq!(advice_words(&it, "sell", 5, 0, None), "Vendi 5");
    }
}
