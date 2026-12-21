//! The player's own cases ([`capital_core::learn`]) as the app keeps them,
//! and the personal rates the pages and the goal planner read, each with
//! its reason in the player's language.
//!
//! The cases come from the game's save (Learn.lua's `learn.o`, read at
//! each import) and from the app itself ("Skip for today" on the next
//! move: a case of its kind, skipped). They are kept in the settings'
//! store (`learn.v1`), merged without twins, [`learn::KEEP_DAYS`] days and
//! the newest [`learn::KEEP_PER_CHARACTER`] a character, as the addon
//! keeps them.
//!
//! **In the plan** the personal rates take the place of the account's
//! tuning ([`crate::tuning`]), never on top of it: the price a batch of
//! crafts reaches in place of `ψ` ([`plan_price_rate`]), the chance a
//! listing from stock sells in place of the correction learnt on the
//! player's auctions ([`plan_sale_rate`]); each only where the player's
//! own results moved the market's figure ([`learn::MOVED`] or more), and
//! only while its guard ([`plan_guards`]) says it predicted the player's
//! results better than the tuning in use, each scored before it entered
//! either fit, as the tuning's own guard does. Wherever a personal rate
//! exists, without the guard, it lost to the tuning on simulated players
//! whose effect is the same on every item (`capital backtest --personal`,
//! [`capital_core::learn::sim`]). The reason is the row's: the measure
//! moved, said as its fact.

use serde::{Deserialize, Serialize};

use std::collections::HashMap;

use capital_core::calibration::own::{guard, psi_ladder, sell_item_record, sell_ladder, Guard, PriceCase, Scored, SellCase, WINDOW_DAYS};
use capital_core::learn::{self, Adjusted, Code, End, Market, OwnCase, Personal, Reason, Strategy};
use capital_core::money::Copper;
use capital_core::{ItemId, Timestamp, DAY};

use crate::i18n::{coins, text, text_with};
use crate::{Engine, Result};

const KEY: &str = "learn.v1";

/// What is kept.
#[derive(Debug, Default, Serialize, Deserialize)]
struct Kept {
    cases: Vec<OwnCase>,
}

/// A personal rate: the player's own figures against the market's, the
/// market's figures moved by them, and why.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PersonalRate {
    pub personal: Personal,
    pub adjusted: Adjusted,
    pub reason: Reason,
    /// The reason in the player's language (empty for an action the
    /// market says loses gold: nothing was moved).
    pub text: String,
}

impl Engine {
    fn kept_cases(&self) -> Result<Kept> {
        Ok(self.db().setting(KEY)?.and_then(|j| serde_json::from_str(&j).ok()).unwrap_or_default())
    }

    fn put_cases(&self, kept: &Kept) -> Result<()> {
        let json = serde_json::to_string(kept).map_err(|e| crate::EngineError::Invalid(e.to_string()))?;
        Ok(self.db().set_setting(KEY, &json)?)
    }

    /// Keeps the cases a save brought (those from the future left out),
    /// with those already kept; returns how many are new.
    pub(crate) fn keep_outcomes(&self, cases: &[OwnCase], now: Timestamp) -> Result<u32> {
        let mut kept = self.kept_cases()?;
        let before = kept.cases.len();
        let had: std::collections::HashSet<(String, String)> = kept.cases.iter().map(|c| (c.character_id.clone(), c.encode())).collect();
        let fresh: Vec<OwnCase> = cases.iter().filter(|c| c.at <= now + DAY && c.kept(now) && !had.contains(&(c.character_id.clone(), c.encode()))).cloned().collect();
        let new = fresh.len() as u32;
        if new == 0 && kept.cases.iter().all(|c| c.kept(now)) {
            return Ok(0);
        }
        kept.cases.extend(fresh);
        learn::prune(&mut kept.cases, now);
        if kept.cases.len() != before || new > 0 {
            self.put_cases(&kept)?;
        }
        Ok(new)
    }

    /// The cases kept: a character's (and the account's own, the skips),
    /// or every character's; oldest first.
    pub fn learned_cases(&self, character_id: Option<&str>, now: Timestamp) -> Result<Vec<OwnCase>> {
        let mut cases: Vec<OwnCase> = self.kept_cases()?.cases.into_iter().filter(|c| c.kept(now) && character_id.map_or(true, |id| c.character_id == id || c.character_id.is_empty())).collect();
        cases.sort_by(|a, b| a.at.cmp(&b.at).then_with(|| a.encode().cmp(&b.encode())));
        Ok(cases)
    }

    /// "Skip for today" on the next move with `line_key` (`craft:<spell>`,
    /// `flip:<item>`, `resale:<item>:<npc>`, `disenchant:<item>`,
    /// `carry:<item>:…`, `sell:<item>`): a case of its kind skipped, once a
    /// day. A key of no known kind is left.
    pub fn note_skip(&self, line_key: &str, now: Timestamp) -> Result<()> {
        let mut parts = line_key.split(':');
        let (Some(strategy), Some(key)) = (parts.next().and_then(Strategy::of_kind), parts.next().filter(|k| learn::valid_key(k))) else { return Ok(()) };
        let mut kept = self.kept_cases()?;
        let day = now.div_euclid(DAY);
        if kept.cases.iter().any(|c| c.end == End::Skipped && c.strategy == strategy && c.key == key && c.at.div_euclid(DAY) == day) {
            return Ok(());
        }
        kept.cases.push(OwnCase { character_id: String::new(), strategy, key: key.to_string(), at: now, end: End::Skipped, expected: None, realised: None, minutes: None, expected_minutes: None, advice: None });
        learn::prune(&mut kept.cases, now);
        self.put_cases(&kept)
    }

    /// The personal rate of a kind of advice (and an item: its id; a farm
    /// source's key; an enchant's spell) for a character (every character
    /// when `None`), against what the market says of it now.
    pub fn personal_rate(&self, character_id: Option<&str>, strategy: Strategy, key: Option<&str>, market: &Market, now: Timestamp) -> Result<PersonalRate> {
        let cases = self.learned_cases(character_id, now)?;
        let lang = self.settings()?.language;
        Ok(rate(&cases, strategy, key, market, now, &lang))
    }

    /// The personal rate of each kind of advice the player has cases of
    /// (none of an item, the market's figures unknown: its own against the
    /// usual priors), in [`Strategy::ALL`]'s order.
    pub fn personal_rates(&self, character_id: Option<&str>, now: Timestamp) -> Result<Vec<PersonalRate>> {
        let cases = self.learned_cases(character_id, now)?;
        let lang = self.settings()?.language;
        Ok(Strategy::ALL
            .into_iter()
            .map(|s| rate(&cases, s, None, &Market::default(), now, &lang))
            .filter(|r| r.personal.cases > 0 || r.personal.skipped > 0)
            .collect())
    }
}

/// [`learn::personal`] and [`learn::adjust`] with the reason's words.
pub fn rate(cases: &[OwnCase], strategy: Strategy, key: Option<&str>, market: &Market, now: Timestamp, lang: &str) -> PersonalRate {
    let personal = learn::personal(cases, strategy, key, market, now);
    let (adjusted, reason) = learn::adjust(&personal, market);
    PersonalRate { text: reason_text(lang, &reason), personal, adjusted, reason }
}

// ------------------------------------------------------------ in the plan

/// The results the price reached rests on, alone (their times left out):
/// [`learn::personal`] on them moves the price only, so its reason is the
/// price's.
fn price_cases(cases: &[OwnCase]) -> Vec<OwnCase> {
    cases.iter().filter(|c| matches!(c.end, End::Sold | End::Done) && c.expected.is_some_and(|e| e > 0) && c.realised.is_some()).map(|c| OwnCase { minutes: None, expected_minutes: None, ..c.clone() }).collect()
}

/// The auctions the chance of selling rests on, alone (their gold and
/// expected times left out): the chance's reason only.
fn sale_cases(cases: &[OwnCase]) -> Vec<OwnCase> {
    cases.iter().filter(|c| matches!(c.end, End::Sold | End::Expired)).map(|c| OwnCase { expected: None, realised: None, expected_minutes: None, ..c.clone() }).collect()
}

/// Whether a figure moved the market's by [`learn::MOVED`] or more.
fn moved(value: f64, market: f64) -> bool {
    market > 0.0 && value.is_finite() && (value / market - 1.0).abs() >= learn::MOVED
}

fn open(g: &Guard) -> bool {
    g.beats && !g.reverted
}

/// The price `cases` (crafts, the newest first as learn.rs reads them)
/// say a batch of `product` reaches, when it takes `ψ`'s place in the plan:
/// the guard lets it and it moved the market's figure. `gold` the batch's
/// expected profit, `revenue` what its units fetch at the price expected.
pub fn plan_price_rate(g: &Guard, cases: &[OwnCase], product: ItemId, gold: Copper, revenue: Copper, now: Timestamp, lang: &str) -> Option<PersonalRate> {
    if !open(g) || revenue <= 0 {
        return None;
    }
    let key = product.to_string();
    let r = rate(&price_cases(cases), Strategy::Craft, Some(&key), &Market { sale: Some(1.0), gold: Some(gold), revenue: Some(revenue), ..Default::default() }, now, lang);
    let v = r.personal.price.filter(|m| m.used).and_then(|m| m.value)?;
    (moved(v, 1.0) && r.adjusted.moved && v > 0.0).then_some(r)
}

/// The chance `cases` (goods sold from the bags) say a listing of `item`
/// sells, against the market's `prior`, when it takes the correction's
/// place: the guard lets it and it moved the market's figure.
pub fn plan_sale_rate(g: &Guard, cases: &[OwnCase], item: ItemId, prior: f64, now: Timestamp, lang: &str) -> Option<PersonalRate> {
    if !open(g) || !(0.0..=1.0).contains(&prior) {
        return None;
    }
    let key = item.to_string();
    let r = rate(&sale_cases(cases), Strategy::Sell, Some(&key), &Market { sale: Some(prior), ..Default::default() }, now, lang);
    let v = r.personal.sale.filter(|m| m.used).and_then(|m| m.value)?;
    (moved(v, prior) && r.adjusted.moved).then_some(r)
}

/// The guards of the personal rates in the plan: each of the player's
/// results of the last [`WINDOW_DAYS`] days predicted, with what was known
/// at the start of its day, by the tuning as the app used it (`ψ` and the
/// correction of the chance while their own guards let them, else the
/// market's figures) and by the personal rate where its measure exists;
/// [`guard`] on those scores. The price: the crafts sold with the gold
/// expected and brought (`ψ` from `prices`, the tuning's sales); the
/// chance: the auctions the tuning knows (`sells`), their share sold.
pub fn plan_guards(cases: &[OwnCase], prices: &[PriceCase], sells: &[SellCase], now: Timestamp) -> (Guard, Guard) {
    let from = now - WINDOW_DAYS * DAY;
    let day_of = |at: Timestamp| at.div_euclid(DAY) * DAY;
    // The price.
    let crafts = price_cases(cases);
    let mut psi_at: HashMap<Timestamp, f64> = HashMap::new();
    let mut scored = Vec::new();
    for c in crafts.iter().filter(|c| c.strategy == Strategy::Craft && c.at >= from && c.at <= now) {
        let (Some(e), Some(got)) = (c.expected, c.realised) else { continue };
        if got <= 0 {
            continue;
        }
        let start = day_of(c.at);
        let psi = *psi_at.entry(start).or_insert_with(|| {
            let before: Vec<PriceCase> = prices.iter().filter(|p| p.at < start).copied().collect();
            let l = psi_ladder(&before, start);
            if l.in_use { l.value } else { 0.0 }
        });
        let known: Vec<OwnCase> = crafts.iter().filter(|x| x.at < start).cloned().collect();
        let p = learn::personal(&known, Strategy::Craft, Some(&c.key), &Market { sale: Some(1.0), gold: Some(e), revenue: Some(e), ..Default::default() }, start);
        if let Some(v) = p.price.filter(|m| m.used).and_then(|m| m.value).filter(|v| *v > 0.0) {
            let x = (got as f64 / e as f64).ln().clamp(-2.0, 2.0);
            scored.push(Scored { at: c.at, prior: (x - psi).powi(2), tuned: (x - v.ln()).powi(2) });
        }
    }
    let price = guard(&scored, now);
    // The chance of selling.
    let sold = sale_cases(cases);
    let mut ladder_at: HashMap<Timestamp, (capital_core::liquidity::SellCalibration, bool, Vec<SellCase>)> = HashMap::new();
    let mut scored = Vec::new();
    for s in sells.iter().filter(|s| s.at >= from && s.at <= now && s.posted > 0) {
        let start = day_of(s.at);
        let (cal, in_use, before) = ladder_at.entry(start).or_insert_with(|| {
            let before: Vec<SellCase> = sells.iter().filter(|x| x.at < start).copied().collect();
            let (cal, l) = sell_ladder(&before, start);
            (cal, l.in_use, before)
        });
        let ladder = if *in_use {
            let rec = sell_item_record(before, s.item_id, start);
            cal.apply(s.prior, rec.0, rec.1)
        } else {
            s.prior
        };
        let known: Vec<OwnCase> = sold.iter().filter(|x| x.at < start).cloned().collect();
        let p = learn::personal(&known, Strategy::Sell, Some(&s.item_id.to_string()), &Market { sale: Some(s.prior), ..Default::default() }, start);
        if let Some(v) = p.sale.filter(|m| m.used).and_then(|m| m.value) {
            let y = s.sold.min(s.posted) as f64 / s.posted as f64;
            scored.push(Scored { at: s.at, prior: (ladder - y).powi(2), tuned: (v - y).powi(2) });
        }
    }
    (price, guard(&scored, now))
}

/// Whose auctions a reason speaks of: the item's, else the kind's.
fn subject(lang: &str, r: &Reason) -> String {
    if r.item {
        return text(lang, "di questo oggetto", "of this item");
    }
    match r.strategy {
        Strategy::Sell => text(lang, "di oggetti trovati o raccolti", "of goods you looted or gathered"),
        Strategy::Craft => text(lang, "di oggetti creati da te", "of goods you crafted"),
        Strategy::Deal => text(lang, "di occasioni comprate all'asta", "of bargains you bought"),
        Strategy::Resale => text(lang, "di merce del mercante", "of goods bought from a merchant"),
        _ => text(lang, "di questo oggetto", "of this item"),
    }
}

/// A percentage as a sentence says it: «il 12%», «l'80%» (the article
/// elided before uno, otto, undici, ottanta…), "12%".
pub fn percent(lang: &str, p: u32) -> String {
    if p == 1 || p == 11 || (11_000..=11_999).contains(&p) || p.to_string().starts_with('8') {
        text_with(lang, "l'{p}%", "{p}%", &[("p", &p)])
    } else {
        text_with(lang, "il {p}%", "{p}%", &[("p", &p)])
    }
}

/// A reason in words (Learn.lua's `L.Text` says the same, checked on
/// `fixtures/parity.lua`'s `personal`). Empty for [`Code::Loses`].
pub fn reason_text(lang: &str, r: &Reason) -> String {
    let n = r.n;
    let of = || subject(lang, r);
    let pct = || percent(lang, r.pct);
    let less = r.code == Code::PriceLess;
    match r.code {
        Code::None => text(lang, "nessun tuo risultato ancora: vale la stima del mercato", "no results of yours yet: the market's estimate holds"),
        Code::Few => text_with(lang, "ancora pochi tuoi risultati ({n}): vale la stima del mercato", "still few results of yours ({n}): the market's estimate holds", &[("n", &n)]),
        Code::InLine => text_with(lang, "i tuoi ultimi {n} risultati sono in linea con la stima del mercato", "your last {n} results are in line with the market's estimate", &[("n", &n)]),
        Code::SoldWithinDay => text_with(lang, "perché le tue ultime {n} aste {of} sono state vendute entro un giorno", "because your last {n} auctions {of} sold within a day", &[("n", &n), ("of", &of())]),
        Code::Sold => text_with(lang, "perché le tue ultime {n} aste {of} sono state vendute", "because your last {n} auctions {of} sold", &[("n", &n), ("of", &of())]),
        Code::Expired => text_with(lang, "perché le tue ultime {n} aste {of} sono scadute", "because your last {n} auctions {of} expired", &[("n", &n), ("of", &of())]),
        Code::Share => text_with(lang, "perché {pct} delle tue ultime {n} aste {of} è stato venduto", "because {pct} of your last {n} auctions {of} sold", &[("pct", &pct()), ("n", &n), ("of", &of())]),
        Code::PriceLess | Code::PriceMore => match r.strategy {
            s if s.auction() && less => text_with(lang, "perché le tue ultime {n} vendite {of} hanno reso {pct} in meno del previsto", "because your last {n} sales {of} fetched {pct} less than expected", &[("n", &n), ("of", &of()), ("pct", &pct())]),
            s if s.auction() => text_with(lang, "perché le tue ultime {n} vendite {of} hanno reso {pct} in più del previsto", "because your last {n} sales {of} fetched {pct} more than expected", &[("n", &n), ("of", &of()), ("pct", &pct())]),
            Strategy::Vendor if less => text_with(lang, "perché i tuoi ultimi {n} affari col mercante hanno reso {pct} in meno del previsto", "because your last {n} vendor flips made {pct} less than expected", &[("n", &n), ("pct", &pct())]),
            Strategy::Vendor => text_with(lang, "perché i tuoi ultimi {n} affari col mercante hanno reso {pct} in più del previsto", "because your last {n} vendor flips made {pct} more than expected", &[("n", &n), ("pct", &pct())]),
            Strategy::Service if less => text_with(lang, "perché i tuoi ultimi {n} servizi di incantamento hanno reso {pct} in meno del previsto", "because your last {n} enchanting services brought {pct} less than expected", &[("n", &n), ("pct", &pct())]),
            Strategy::Service => text_with(lang, "perché i tuoi ultimi {n} servizi di incantamento hanno reso {pct} in più del previsto", "because your last {n} enchanting services brought {pct} more than expected", &[("n", &n), ("pct", &pct())]),
            Strategy::Disenchant if less => text_with(lang, "perché i tuoi ultimi {n} disincantamenti hanno reso {pct} in meno del previsto", "because your last {n} disenchants gave {pct} less than expected", &[("n", &n), ("pct", &pct())]),
            Strategy::Disenchant => text_with(lang, "perché i tuoi ultimi {n} disincantamenti hanno reso {pct} in più del previsto", "because your last {n} disenchants gave {pct} more than expected", &[("n", &n), ("pct", &pct())]),
            _ if less => text_with(lang, "perché i tuoi ultimi {n} risultati hanno reso {pct} in meno del previsto", "because your last {n} results brought {pct} less than expected", &[("n", &n), ("pct", &pct())]),
            _ => text_with(lang, "perché i tuoi ultimi {n} risultati hanno reso {pct} in più del previsto", "because your last {n} results brought {pct} more than expected", &[("n", &n), ("pct", &pct())]),
        },
        Code::HoursLess => text_with(lang, "perché le tue ultime {n} vendite {of} sono arrivate {pct} prima del previsto", "because your last {n} sales {of} came {pct} sooner than expected", &[("n", &n), ("of", &of()), ("pct", &pct())]),
        Code::HoursMore => text_with(lang, "perché le tue ultime {n} vendite {of} sono arrivate {pct} più tardi del previsto", "because your last {n} sales {of} came {pct} later than expected", &[("n", &n), ("of", &of()), ("pct", &pct())]),
        Code::GoldHour => text_with(lang, "perché nelle tue ultime {n} sessioni hai fatto {gold} l'ora", "because your last {n} sessions made {gold} an hour", &[("n", &n), ("gold", &coins(lang, r.gold.max(0)))]),
        Code::Explore => text(lang, "alla pari con quella sopra: ne hai pochi risultati, vale la pena provarla", "level with the one above: few results of yours, worth trying"),
        Code::Loses => String::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::calibration::own::{Guard, PriceCase};

    const NOW: Timestamp = 1_797_465_600;

    fn engine() -> Engine {
        Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap()
    }

    fn line(text: &str) -> OwnCase {
        OwnCase::decode("Player-1-0000000A", text).unwrap()
    }

    /// `fixtures/parity.lua`'s `personal` and `tie_break`: the addon's
    /// Learn.lua answers the same (addon/tests/test_parity.lua).
    #[test]
    fn personal_rates_answer_as_in_the_addon() {
        use capital_savedvars::lua::LuaTable;
        let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
        let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
        let list = |t: &LuaTable, k: &str| -> Vec<capital_savedvars::lua::LuaValue> { t.get(k).and_then(|v| v.as_table()).map(|l| (1..=l.len() as i64).filter_map(|i| l.get_index(i).cloned()).collect()).unwrap_or_default() };
        let num = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_f64());
        let int = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64());
        let st = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_str()).map(str::to_string);
        let near = |a: Option<f64>, b: Option<f64>, what: &str| match (a, b) {
            (Some(a), Some(b)) => assert!((a - b).abs() < 1e-9, "{what}: {a} not {b}"),
            (a, b) => assert_eq!(a, b, "{what}"),
        };
        let cases: Vec<LuaTable> = list(parity, "personal").iter().filter_map(|v| v.as_table().cloned()).collect();
        assert!(cases.len() >= 20);
        for (i, c) in cases.iter().enumerate() {
            let lines: Vec<OwnCase> = list(c, "cases").iter().filter_map(|v| v.as_str()).map(|l| OwnCase::decode("", l).unwrap_or_else(|| panic!("{i}: {l}"))).collect();
            let strategy = Strategy::parse(&st(c, "strategy").unwrap()).unwrap();
            let key = st(c, "key");
            let market = Market { sale: num(c, "sale"), gold: int(c, "gold"), revenue: int(c, "revenue"), hours: num(c, "hours"), gold_hour: int(c, "gold_hour") };
            let p = learn::personal(&lines, strategy, key.as_deref(), &market, NOW);
            for (name, m) in [("sale", &p.sale), ("price", &p.price), ("hours", &p.hours), ("gold_hour", &p.gold_hour)] {
                near(m.and_then(|m| m.value), num(c, &format!("p_{name}")), &format!("{i} p_{name}"));
                assert_eq!(m.map(|m| m.used), c.get(&format!("u_{name}")).and_then(|v| v.as_bool()), "{i} u_{name}");
            }
            let (a, r) = learn::adjust(&p, &market);
            assert_eq!(r.code.as_str(), st(c, "code").unwrap(), "{i}");
            assert_eq!((i64::from(r.n), i64::from(r.pct), r.gold, r.item), (int(c, "n").unwrap(), int(c, "pct").unwrap(), int(c, "rgold").unwrap(), c.get("item").and_then(|v| v.as_bool()).unwrap()), "{i}");
            assert_eq!((i64::from(p.cases), i64::from(p.skipped)), (int(c, "kind_cases").unwrap(), int(c, "skipped").unwrap()), "{i}");
            assert_eq!(a.gold, int(c, "a_gold"), "{i} a_gold");
            near(a.sale, num(c, "a_sale"), &format!("{i} a_sale"));
            near(a.hours, num(c, "a_hours"), &format!("{i} a_hours"));
            assert_eq!(a.gold_hour, int(c, "a_gold_hour"), "{i} a_gold_hour");
            near(a.expected, num(c, "a_expected"), &format!("{i} a_expected"));
            assert_eq!(a.moved, c.get("moved").and_then(|v| v.as_bool()).unwrap(), "{i} moved");
            for lang in ["it", "en"] {
                assert_eq!(reason_text(lang, &r), st(c, lang).unwrap(), "{i} {lang}");
            }
        }
        for l in list(parity, "learn_lines").iter().filter_map(|v| v.as_table()) {
            let text = st(l, "line").unwrap();
            let read = OwnCase::decode("", &text);
            assert_eq!(read.is_some(), l.get("ok").and_then(|v| v.as_bool()).unwrap(), "{text}");
            if let Some(c) = read {
                assert_eq!(c.encode(), text);
            }
        }
        for k in list(parity, "learn_kinds").iter().filter_map(|v| v.as_table()) {
            assert_eq!(Strategy::of_kind(&st(k, "kind").unwrap()).map(|s| s.as_str().to_string()), st(k, "strategy"), "{k:?}");
        }
        let ties: Vec<LuaTable> = list(parity, "tie_break").iter().filter_map(|v| v.as_table().cloned()).collect();
        assert!(ties.len() >= 5);
        for (i, t) in ties.iter().enumerate() {
            let rows: Vec<learn::TieRow> = list(t, "rows")
                .iter()
                .filter_map(|v| v.as_table())
                .map(|r| learn::TieRow { rate: num(r, "rate").unwrap(), market_gold: num(r, "gold").unwrap(), sale: num(r, "sale"), cases: int(r, "cases").unwrap_or(0) as u32 })
                .collect();
            for (k, u) in list(t, "upper").iter().enumerate() {
                assert!((learn::upper_rate(&rows[k]) - u.as_f64().unwrap()).abs() < 1e-6, "{i} upper {k}");
            }
            let order: Vec<i64> = learn::break_ties(&rows).into_iter().map(|k| k as i64 + 1).collect();
            assert_eq!(order, list(t, "order").iter().filter_map(|v| v.as_i64()).collect::<Vec<_>>(), "{i}");
        }
    }

    #[test]
    fn cases_are_kept_once_and_for_400_days() {
        let e = engine();
        let cases: Vec<OwnCase> = (1..=3).map(|h| line(&format!("sell:2447:{}:e:5000::1440:600:", NOW - h * 3_600))).collect();
        assert_eq!(e.keep_outcomes(&cases, NOW).unwrap(), 3);
        assert_eq!(e.keep_outcomes(&cases, NOW).unwrap(), 0, "nothing twice");
        let future = line(&format!("sell:2447:{}:e:5000::1440:600:", NOW + 2 * DAY));
        let old = line(&format!("sell:2447:{}:e:5000::1440:600:", NOW - 401 * DAY));
        assert_eq!(e.keep_outcomes(&[future, old], NOW).unwrap(), 0);
        assert_eq!(e.learned_cases(Some("Player-1-0000000A"), NOW).unwrap().len(), 3);
        assert!(e.learned_cases(Some("Player-2-0000000B"), NOW).unwrap().is_empty());
        // 400 days on, they are gone.
        assert!(e.learned_cases(None, NOW + 401 * DAY).unwrap().is_empty());
        // The personal rate says why, in the player's language.
        let r = e.personal_rate(Some("Player-1-0000000A"), Strategy::Sell, Some("2447"), &Market { sale: Some(0.8), gold: Some(5_000), ..Default::default() }, NOW).unwrap();
        assert_eq!(r.reason.code, Code::Expired);
        assert!(r.adjusted.moved && r.adjusted.sale.unwrap() < 0.8);
        assert_eq!(reason_text("it", &r.reason), "perché le tue ultime 3 aste di questo oggetto sono scadute");
        assert_eq!(reason_text("en", &r.reason), "because your last 3 auctions of this item expired");
        let all = e.personal_rates(None, NOW).unwrap();
        assert_eq!(all.len(), 1);
        assert_eq!(all[0].personal.strategy, Strategy::Sell);
    }

    #[test]
    fn a_skip_is_a_case_of_its_kind_once_a_day() {
        let e = engine();
        e.note_skip("flip:8846", NOW).unwrap();
        e.note_skip("flip:8846", NOW + 60).unwrap();
        e.note_skip("craft:12360", NOW).unwrap();
        e.note_skip("nothing", NOW).unwrap();
        e.note_skip("path:1", NOW).unwrap();
        let cases = e.learned_cases(Some("Player-1-0000000A"), NOW + 120).unwrap();
        assert_eq!(cases.iter().map(|c| (c.strategy, c.key.as_str(), c.end)).collect::<Vec<_>>(), vec![(Strategy::Craft, "12360", End::Skipped), (Strategy::Deal, "8846", End::Skipped)]);
        e.note_skip("flip:8846", NOW + DAY).unwrap();
        let r = e.personal_rate(None, Strategy::Deal, Some("8846"), &Market::default(), NOW + DAY).unwrap();
        assert_eq!((r.personal.skipped, r.personal.cases), (2, 0));
    }

    fn sold(key: &str, at: Timestamp, expected: i64, got: i64) -> OwnCase {
        OwnCase { character_id: String::new(), strategy: Strategy::Craft, key: key.into(), at, end: End::Sold, expected: Some(expected), realised: Some(got), minutes: Some(600), expected_minutes: Some(720), advice: None }
    }

    #[test]
    fn in_the_plan_a_personal_price_takes_psi_place_only_where_it_moved_and_its_guard_lets_it() {
        let open = Guard { cases: 20, prior: 0.02, tuned: 0.01, beats: true, ..Default::default() };
        // The item's own five sales fetched 30 % less than expected.
        let cases: Vec<OwnCase> = (1..=5).map(|h| sold("7076", NOW - h * 3_600, 10_000, 7_000)).collect();
        let r = plan_price_rate(&open, &cases, 7076, 5_000, 20_000, NOW, "en").expect("moved, its guard open");
        assert_eq!(r.text, "because your last 5 sales of this item fetched 30% less than expected", "the price's reason, not the chance's");
        let f = r.personal.price.unwrap().value.unwrap();
        assert!((f - (10.0 + 5.0 * 0.7) / 15.0).abs() < 1e-12, "{f}");
        // Its guard closed, or reverted: the tuning stays.
        assert!(plan_price_rate(&Guard::default(), &cases, 7076, 5_000, 20_000, NOW, "en").is_none());
        assert!(plan_price_rate(&Guard { reverted: true, ..open.clone() }, &cases, 7076, 5_000, 20_000, NOW, "en").is_none());
        // In line with the market's figure: nothing moved, nothing taken.
        let fine: Vec<OwnCase> = (1..=5).map(|h| sold("7076", NOW - h * 3_600, 10_000, 9_900)).collect();
        assert!(plan_price_rate(&open, &fine, 7076, 5_000, 20_000, NOW, "en").is_none());
        // Never a loser promoted.
        assert!(plan_price_rate(&open, &cases, 7076, -10, 20_000, NOW, "en").is_none());
        // The chance of selling: the item's own auctions, against the market's.
        let sells: Vec<OwnCase> = (1..=6).map(|h| OwnCase { strategy: Strategy::Sell, end: if h <= 5 { End::Expired } else { End::Sold }, ..sold("2447", NOW - h * 3_600, 1_000, 1_000) }).collect();
        let r = plan_sale_rate(&open, &sells, 2447, 0.8, NOW, "en").expect("the chance moved");
        assert!(r.adjusted.sale.unwrap() < 0.8);
        assert_eq!(r.text, "because your last 5 auctions of this item expired");
        assert!(plan_sale_rate(&Guard::default(), &sells, 2447, 0.8, NOW, "en").is_none());
    }

    #[test]
    fn the_guards_open_where_the_items_differ_and_stay_shut_where_the_market_is_right() {
        // Three weeks of crafts sold, two products: one fetches 40 % less,
        // the other 40 % more, so the account's ψ (none) is wrong for both.
        let mut cases = Vec::new();
        let mut prices = Vec::new();
        for d in 0..21i64 {
            for (k, ratio) in [("100", 0.6), ("200", 1.4)] {
                let at = NOW - (21 - d) * DAY + 3_600;
                cases.push(sold(k, at, 10_000, (10_000.0 * ratio) as i64));
                prices.push(PriceCase { at, log_ratio: 0.0 });
            }
        }
        let (price, sale) = plan_guards(&cases, &prices, &[], NOW);
        assert!(price.beats && !price.reverted && price.cases >= 10, "{price:?}");
        assert_eq!(sale.cases, 0, "no auctions known: shut");
        assert!(!sale.beats);
        // Where the market is right, the personal rates add only noise.
        let right: Vec<OwnCase> = cases.iter().enumerate().map(|(i, c)| OwnCase { realised: Some([9_000, 10_000, 11_000][(i / 2) % 3]), ..c.clone() }).collect();
        let (price, _) = plan_guards(&right, &prices, &[], NOW);
        assert!(!price.beats, "{price:?}");
    }

    #[test]
    fn todays_batches_take_the_players_own_price_in_place_of_psi_with_the_reason() {
        let e = engine();
        e.seed_demo(NOW).unwrap();
        let m = e.active_market().unwrap();
        let mut st = e.settings().unwrap();
        st.language = "en".into();
        e.save_settings(&st).unwrap();
        let base = e.today(&m, None, NOW).unwrap();
        let line = base.lines.iter().find(|l| l.kind == "craft" && l.outcome.evidence.ranged()).expect("a batch with a range").clone();
        let key = line.item_id.to_string();
        // The player's own sales of that product fetched 30 % less.
        let who = e.planning_character(&m, None).unwrap().unwrap().id;
        let own: Vec<OwnCase> = (1..=6).map(|h| OwnCase { character_id: who.clone(), ..sold(&key, NOW - h * 3_600, 10_000, 7_000) }).collect();
        e.keep_outcomes(&own, NOW).unwrap();
        let with = |psi: bool, guard: bool| {
            let mut t = e.tuning(NOW).unwrap();
            t.psi.in_use = psi;
            t.psi.value = if psi { 0.2 } else { 0.0 };
            t.personal_price = if guard { Guard { cases: 20, prior: 0.02, tuned: 0.01, beats: true, ..Default::default() } } else { Guard::default() };
            e.db().set_setting("tuning.v1", &serde_json::to_string(&t).unwrap()).unwrap();
            e.db().delete_setting(&format!("today.prev:{}:", m.id())).ok();
            let plan = e.addon_plan_at(&m, None, NOW).unwrap();
            let c = plan.crafts.iter().find(|c| c.product_id == line.item_id).cloned().unwrap();
            let today = e.today(&m, None, NOW).unwrap();
            (c, today.lines.into_iter().find(|l| l.item_id == line.item_id && l.kind == "craft"))
        };
        let (paper, l0) = with(false, false);
        let (own_only, l1) = with(false, true);
        let (own_and_psi, l2) = with(true, true);
        // The batch's figure moves down by its own price, from the house's tables.
        let o0 = paper.outcome.clone().unwrap();
        let o1 = own_only.outcome.clone().unwrap();
        assert!(o1.mean < o0.mean, "{} {}", o1.mean, o0.mean);
        let figures = |o: &capital_core::outcome::Outcome| (o.p10, o.p50, o.p90, o.mean);
        assert_eq!(own_only.paper.as_ref().map(figures), Some(figures(&o0)), "what the tuning is scored against: the tables alone");
        // In place of ψ, never on top: the same figure with ψ in use.
        assert_eq!(own_and_psi.sample, own_only.sample);
        assert_eq!(own_and_psi.outcome, own_only.outcome);
        // The line says why.
        let reason = "Because your last 6 sales of this item fetched 30% less than expected.";
        assert!(l1.as_ref().is_some_and(|l| l.why.ends_with(reason)), "{:?}", l1.map(|l| l.why));
        assert!(l2.as_ref().is_some_and(|l| l.why.ends_with(reason)));
        assert!(l0.is_some_and(|l| !l.why.contains("Because your last")));
    }

    #[test]
    fn a_save_brings_its_cases() {
        let e = engine();
        let save = format!(
            r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0000000A"] = {{ guid = "Player-1-0000000A", name = "Liraen (demo)", class = "MAGE", level = 60, realm = "Demo", faction = "alliance", region = "eu",
                learn = {{ o = {{ "craft:7076:{a}:s:3000:3000:600:720:", "craft:7076:{b}:s:3000:3000:500:720:", "craft:7076:{c}:s:3000:3000:400:720:" }} }} }} }} }}"#,
            a = NOW - 3 * 3_600,
            b = NOW - 2 * 3_600,
            c = NOW - 3_600
        );
        e.import_saved_variables(&save, NOW).unwrap();
        let cases = e.learned_cases(None, NOW).unwrap();
        assert_eq!(cases.len(), 3);
        let r = rate(&cases, Strategy::Craft, Some("7076"), &Market { sale: Some(0.4), gold: Some(1_000), ..Default::default() }, NOW, "en");
        assert_eq!(r.text, "because your last 3 auctions of this item sold within a day");
    }
}
