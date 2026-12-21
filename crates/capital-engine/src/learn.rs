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

use serde::{Deserialize, Serialize};

use capital_core::learn::{self, Adjusted, Code, End, Market, OwnCase, Personal, Reason, Strategy};
use capital_core::{Timestamp, DAY};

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
