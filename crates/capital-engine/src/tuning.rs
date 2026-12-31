//! The tuning on the player's own results ([`capital_core::calibration::own`]):
//! after each import of the game's save, the ladder is worked out again on
//! the last 30 days of results (`Engine::recalibrate`) and kept, with the
//! weekly scores of the record (`track_week`). The pages read what was
//! kept (`Engine::tuning`):
//!
//! * `ψ`, what the player is paid over the price advised, moves the
//!   plan's profit bands and the goal's anchor;
//! * `s`, the width of the profit bands, stretches them to what the
//!   player's closed batches need;
//! * the chance of selling is corrected on the player's auctions (the
//!   liquidity card, the length of auctions, the stock advice).
//!
//! Each is used only while it beats the prior on the player's results,
//! scored before they entered its fit; two worse weeks in a row send it
//! back to the prior, and the record says so.
//!
//! Where the player's personal rates ([`crate::learn`]) know an item better
//! (their guards, kept here too: `personal_price`, `personal_sale`), they
//! take the place of `ψ` and of the correction of the chance, never on top.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::calibration::own::{psi_ladder, sell_ladder, week_of, width_ladder, BandCase, Guard, Ladder, PriceCase, SellCase, WINDOW_DAYS};
use capital_core::liquidity::SellCalibration;
use capital_core::record::PRIOR_RULE;
use capital_core::outcome::{OwnEvidence, OwnLevel};
use capital_core::record::Outcome as AuctionOutcome;
use capital_core::{ItemId, Timestamp, DAY};

use crate::analysis::tr;
use crate::{Engine, Result};
use crate::i18n::trf;

const KEY: &str = "tuning.v1";
/// Closed batches before the record may say its ranges were checked.
pub const CHECKED_FROM: u32 = 30;

/// The player's own results the ladder is fitted on.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct OwnCases {
    pub prices: Vec<PriceCase>,
    /// The bands of the paper tables (what the width is fitted on).
    pub bands: Vec<BandCase>,
    /// The bands as they were said (shown), for the record's coverage.
    pub said: Vec<BandCase>,
    /// Expected and realised profit of the closed batches.
    pub profits: Vec<(Timestamp, f64, f64)>,
    pub sells: Vec<SellCase>,
}

/// The ladder as last worked out ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Tuning {
    pub at: Timestamp,
    pub psi: Ladder,
    pub width: Ladder,
    pub sell: Ladder,
    /// The fitted correction of the chance of selling (its shift and the
    /// auctions behind it).
    pub sell_calibration: SellCalibration,
    /// Closed batches with a band over the window, and those inside the
    /// band they were given.
    pub batches: u32,
    pub batches_inside: u32,
    /// Minutes an action at the house and a craft take, once measured.
    pub minutes_house: Option<f64>,
    pub minutes_craft: Option<f64>,
    /// The guards of the personal rates in the plan
    /// ([`crate::learn::plan_guards`]): the price a batch reaches in place
    /// of `ψ`, the chance a listing sells in place of the correction above.
    #[serde(default)]
    pub personal_price: Guard,
    #[serde(default)]
    pub personal_sale: Guard,
    /// The rule of the chance it corrects ([`PRIOR_RULE`]; 0 before 0.29).
    #[serde(default)]
    pub prior_rule: u32,
}

impl Tuning {
    /// What the player realises of the plan's figures (the goal's anchor):
    /// `e^ψ` while `ψ` is used, else 1.
    pub fn plan_realisation(&self) -> f64 {
        if self.psi.in_use { self.psi.value.exp() } else { 1.0 }
    }

    /// `ψ` and `s` as the profit bands use them (0 and 1 when not in use).
    pub fn band_tuning(&self) -> (f64, f64) {
        (if self.psi.in_use { self.psi.value } else { 0.0 }, if self.width.in_use { self.width.value } else { 1.0 })
    }

    /// The words beside a range of the crafts: checked when 30 batches or
    /// more fell inside as often as honest bands do; tuned when `ψ` or `s`
    /// is in use; nothing else.
    pub fn own_evidence(&self) -> OwnEvidence {
        let (lo, _) = capital_core::track::normal_range(self.batches);
        if self.batches >= CHECKED_FROM && self.batches_inside >= lo {
            return OwnEvidence { level: OwnLevel::Checked, cases: self.batches, inside: self.batches_inside, unit: "batches".into() };
        }
        if self.width.in_use {
            return OwnEvidence { level: OwnLevel::Tuned, cases: self.width.cases, inside: 0, unit: "batches".into() };
        }
        if self.psi.in_use {
            return OwnEvidence { level: OwnLevel::Tuned, cases: self.psi.cases, inside: 0, unit: "sales".into() };
        }
        OwnEvidence::default()
    }
}

/// One step of the ladder as the record shows it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct TuningLine {
    /// `psi`, `width`, `sell`, `minutes`.
    pub param: String,
    /// `in_use`, `few`, `unproven`, `reverted`; `measured` for the minutes.
    pub state: String,
    pub value: f64,
    pub prior: f64,
    pub cases: u32,
    pub from: u32,
    /// Mean losses of the prior and of the tuning over the results scored
    /// by both (lower is better).
    pub prior_score: f64,
    pub tuned_score: f64,
    pub scored: u32,
    pub text: String,
}

impl Engine {
    /// The player's results of the last 30 days the ladder is fitted on.
    pub(crate) fn own_cases(&self, now: Timestamp) -> Result<OwnCases> {
        let db = self.db();
        let since = now - (WINDOW_DAYS + 7) * DAY;
        let advice = db.advice_records(since)?;
        let outcomes: HashMap<i64, capital_core::record::AdviceOutcome> = db.advice_outcomes(since)?.into_iter().map(|o| (o.advice_id, o)).collect();
        let auctions = db.own_auction_records(since)?;
        drop(db);
        let by_id: HashMap<i64, &capital_core::record::AdviceRecord> = advice.iter().map(|a| (a.id, a)).collect();
        let mut out = OwnCases::default();
        for x in auctions.iter().filter(|x| x.closed()) {
            let Some(a) = x.advice_id.and_then(|k| by_id.get(&k)) else { continue };
            let end = x.ended_at.unwrap_or(x.posted_at + i64::from(x.duration) * 3_600);
            if let (Some(price), true) = (a.price.filter(|p| *p > 0), x.sold > 0 && a.kind == "sell") {
                out.prices.push(PriceCase { at: end, log_ratio: (x.unit_price as f64 / price as f64).ln() });
            }
            // (A chance given by another rule says nothing of this one's.)
            if let (Some(p), Some(PRIOR_RULE)) = (a.forecast.p_prior, a.forecast.prior_rule) {
                out.sells.push(SellCase { at: end, item_id: x.item_id, prior: p, sold: x.sold, posted: x.quantity });
            }
        }
        for a in advice.iter().filter(|a| a.kind == "craft" && a.state == "closed") {
            let Some(o) = outcomes.get(&a.id) else { continue };
            let (Some(real), Some(at)) = (o.realised, o.closed_at) else { continue };
            let share = if a.quantity > 0.0 { (o.done / a.quantity).clamp(0.0, 2.0) } else { 0.0 };
            let mid = a.forecast.p50.or(a.forecast.profit);
            if let Some(e) = a.forecast.profit {
                out.profits.push((at, e as f64 * share, real as f64));
            }
            if let (Some(lo), Some(mid), Some(hi)) = (a.forecast.p10, mid, a.forecast.p90) {
                let said = BandCase { at, p10: lo as f64 * share, p50: mid as f64 * share, p90: hi as f64 * share, realised: real as f64 };
                let (plo, pmid, phi) = a.forecast.paper.unwrap_or((lo, mid, hi));
                out.bands.push(BandCase { at, p10: plo as f64 * share, p50: pmid as f64 * share, p90: phi as f64 * share, realised: real as f64 });
                out.said.push(said);
            }
        }
        for v in [&mut out.bands, &mut out.said] {
            v.sort_by_key(|c| c.at);
        }
        out.prices.sort_by_key(|c| c.at);
        out.sells.sort_by_key(|c| c.at);
        Ok(out)
    }

    /// Works the ladder out on the player's results and keeps it, with the
    /// weekly scores of the record. After each import.
    pub fn recalibrate(&self, now: Timestamp) -> Result<Tuning> {
        let cases = self.own_cases(now)?;
        let t = self.tuning_of(&cases, now)?;
        let mut db = self.db();
        if let Ok(j) = serde_json::to_string(&t) {
            db.set_setting(KEY, &j)?;
        }
        let rows: Vec<(String, f64, i64)> = [&t.psi, &t.width, &t.sell]
            .iter()
            .flat_map(|l| [(format!("own:{}", l.param), l.value, i64::from(l.cases)), (format!("own:{}:in_use", l.param), f64::from(u8::from(l.in_use)), i64::from(l.guard.cases))])
            .collect();
        db.put_calibrations(&rows, now, Some("tuned on the player's own results"))?;
        drop(db);
        self.write_track_weeks(&cases, &t, now)?;
        Ok(t)
    }

    fn tuning_of(&self, cases: &OwnCases, now: Timestamp) -> Result<Tuning> {
        let (cal, sell) = sell_ladder(&cases.sells, now);
        let inside = cases.said.iter().filter(|c| now - c.at <= WINDOW_DAYS * DAY && c.stretch() <= 1.0).count() as u32;
        let minutes = self.action_minutes(now)?;
        let (personal_price, personal_sale) = crate::learn::plan_guards(&self.learned_cases(None, now)?, &cases.prices, &cases.sells, now);
        Ok(Tuning {
            at: now,
            psi: psi_ladder(&cases.prices, now),
            width: width_ladder(&cases.bands, now),
            sell,
            sell_calibration: cal,
            batches: cases.said.iter().filter(|c| now - c.at <= WINDOW_DAYS * DAY).count() as u32,
            batches_inside: inside,
            minutes_house: minutes.map(|m| m.at_house),
            minutes_craft: minutes.map(|m| m.craft),
            personal_price,
            personal_sale,
            prior_rule: PRIOR_RULE,
        })
    }

    /// The ladder as last worked out (after the last import); worked out
    /// now when it never was, or for a chance the app no longer gives.
    pub fn tuning(&self, now: Timestamp) -> Result<Tuning> {
        if let Some(t) = self.db().setting(KEY)?.and_then(|j| serde_json::from_str::<Tuning>(&j).ok()).filter(|t| t.prior_rule == PRIOR_RULE) {
            return Ok(t);
        }
        self.recalibrate(now)
    }

    /// The ladder in words, for the record.
    pub fn tuning_lines(&self, now: Timestamp) -> Result<Vec<TuningLine>> {
        let settings = self.settings()?;
        let t = self.tuning(now)?;
        let mut out = Vec::new();
        for l in [&t.psi, &t.width, &t.sell] {
            let what = match l.param.as_str() {
                "psi" => tr(&settings, "il prezzo che incassi", "the price you are paid"),
                "width" => tr(&settings, "la larghezza delle fasce", "the width of the ranges"),
                _ => tr(&settings, "la probabilità di vendere", "the chance of selling"),
            };
            let value = match l.param.as_str() {
                "psi" => trf(&settings, "{pct}% del prezzo consigliato", "{pct}% of the price advised", &[("pct", &format!("{:.0}", l.value.exp() * 100.0))]),
                "width" => trf(&settings, "fasce {value} volte quelle di partenza", "ranges {value} times the starting ones", &[("value", &format!("{:.1}", l.value))]),
                _ => String::new(),
            };
            let text = match l.state() {
                "in_use" if value.is_empty() => trf(&settings, "Tarata sui tuoi risultati: {what} ({cases} casi).", "Tuned on your results: {what} ({cases} cases).", &[("what", &what), ("cases", &l.cases)]),
                "in_use" => trf(&settings, "Tarata sui tuoi risultati: {what}, {value} ({cases} casi).", "Tuned on your results: {what}, {value} ({cases} cases).", &[("what", &what), ("value", &value), ("cases", &l.cases)]),
                "few" => trf(&settings, "{what}: ancora pochi casi ({cases}, ne servono {from}), vale la stima di partenza.", "{what}: still few cases ({cases}; it takes {from}), the starting estimate holds.", &[("what", &what), ("cases", &l.cases), ("from", &l.from)]),
                "reverted" => trf(&settings, "{what}: la taratura sui tuoi risultati ha fatto peggio di quella di partenza per due settimane; torna quella di partenza.", "{what}: the tuning on your results did worse than the starting one for two weeks; back to the starting one.", &[("what", &what)]),
                _ => trf(&settings, "{what}: la taratura sui tuoi risultati non fa ancora meglio di quella di partenza; vale quella di partenza.", "{what}: the tuning on your results does not do better than the starting one yet; the starting one holds.", &[("what", &what)]),
            };
            out.push(TuningLine {
                param: l.param.clone(),
                state: l.state().into(),
                value: l.value,
                prior: l.prior,
                cases: l.cases,
                from: l.from,
                prior_score: l.guard.prior,
                tuned_score: l.guard.tuned,
                scored: l.guard.cases,
                text: {
                    let mut c = text.chars();
                    c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default()
                },
            });
        }
        let measured = t.minutes_house.zip(t.minutes_craft);
        out.push(TuningLine {
            param: "minutes".into(),
            state: if measured.is_some() { "measured" } else { "few" }.into(),
            value: t.minutes_house.unwrap_or(0.0),
            prior: 0.0,
            cases: 0,
            from: crate::today::MIN_TIMED,
            text: match measured {
                Some((h, c)) => trf(&settings, "Minuti per azione, misurati: {h} alla casa d'aste, {c} per una creazione.", "Minutes per action, measured: {h} at the auction house, {c} per craft.", &[("h", &format!("{h:.1}")), ("c", &format!("{c:.1}"))]),
                None => tr(&settings, "Minuti per azione: non ancora misurati (10 azioni per tipo).", "Minutes per action: not measured yet (10 actions of each kind)."),
            },
            ..Default::default()
        });
        Ok(out)
    }

    /// The weekly scores of the record (`track_week`), per kind: batches
    /// (cases, inside, expected and realised), the chance of selling
    /// (Brier), auctions by length, and the guard of each tuning.
    fn write_track_weeks(&self, cases: &OwnCases, t: &Tuning, now: Timestamp) -> Result<()> {
        #[derive(Default, Serialize)]
        struct Batches {
            cases: u32,
            inside: u32,
            expected: f64,
            realised: f64,
        }
        #[derive(Default, Serialize)]
        struct Sells {
            cases: u32,
            brier_sum: f64,
        }
        let mut batches: BTreeMap<i64, Batches> = BTreeMap::new();
        for c in &cases.said {
            let b = batches.entry(week_of(c.at)).or_default();
            b.cases += 1;
            b.inside += u32::from(c.stretch() <= 1.0);
        }
        for (at, e, r) in &cases.profits {
            let b = batches.entry(week_of(*at)).or_default();
            b.expected += e;
            b.realised += r;
        }
        let mut sells: BTreeMap<i64, Sells> = BTreeMap::new();
        for c in cases.sells.iter().filter(|c| c.posted > 0) {
            let s = sells.entry(week_of(c.at)).or_default();
            s.cases += 1;
            s.brier_sum += (c.prior - c.sold.min(c.posted) as f64 / c.posted as f64).powi(2);
        }
        let mut lengths: BTreeMap<i64, Vec<capital_core::record::OwnAuctionRecord>> = BTreeMap::new();
        for a in self.db().own_auction_records(now - (WINDOW_DAYS + 7) * DAY)? {
            lengths.entry(week_of(a.posted_at)).or_default().push(a);
        }
        let db = self.db();
        for (w, b) in &batches {
            db.put_track_week(*w, "craft", &serde_json::to_string(b).unwrap_or_default())?;
        }
        for (w, s) in &sells {
            db.put_track_week(*w, "sell", &serde_json::to_string(s).unwrap_or_default())?;
        }
        for (w, list) in &lengths {
            let d = capital_core::record::by_duration(list);
            let sold = list.iter().filter(|a| a.outcome == Some(AuctionOutcome::Sold)).count();
            let j = serde_json::json!({ "posted": list.len(), "sold": sold, "by_duration": d });
            db.put_track_week(*w, "auctions", &j.to_string())?;
        }
        for l in [&t.psi, &t.width, &t.sell] {
            for g in &l.guard.weeks {
                let j = serde_json::json!({ "cases": g.cases, "prior": g.prior, "tuned": g.tuned, "in_use": l.in_use });
                db.put_track_week(g.week, &format!("guard:{}", l.param), &j.to_string())?;
            }
        }
        Ok(())
    }

    /// The units each item's own auctions of the last 30 days sold and
    /// posted.
    pub(crate) fn own_sales_by_item(&self, now: Timestamp) -> Result<HashMap<ItemId, (u64, u64)>> {
        let mut out: HashMap<ItemId, (u64, u64)> = HashMap::new();
        for r in self.db().own_auction_records(now - crate::advice_log::TRACK_DAYS * DAY)?.iter().filter(|r| r.closed()) {
            let e = out.entry(r.item_id).or_default();
            *e = (e.0 + r.sold, e.1 + r.quantity);
        }
        Ok(out)
    }

    /// The correction of the chance of selling for an item, when the
    /// ladder uses it: the calibration and the item's own units sold and
    /// posted.
    pub(crate) fn sell_tuning(&self, item: ItemId, now: Timestamp) -> Result<Option<(SellCalibration, (u64, u64))>> {
        let t = self.tuning(now)?;
        if !t.sell.in_use {
            return Ok(None);
        }
        let own = self.own_sales(item, now)?;
        Ok(Some((t.sell_calibration, own)))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A correction learnt before 0.29 corrects a chance the app no longer
    /// gives: worked out again, at once.
    #[test]
    fn a_correction_of_another_rule_is_not_applied() {
        let now = 1_796_400_000;
        let e = Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        e.seed_demo(now).unwrap();
        let mut t = e.tuning(now).unwrap();
        t.sell.in_use = true;
        t.sell_calibration = SellCalibration { shift: 1.0, cases: 200 };
        let mut kept = serde_json::to_value(&t).unwrap();
        e.db().set_setting(KEY, &kept.to_string()).unwrap();
        assert_eq!(e.sell_tuning(900_004, now).unwrap().map(|(c, _)| c.shift), Some(1.0), "of this rule: as it was kept");
        kept.as_object_mut().unwrap().remove("prior_rule");
        e.db().set_setting(KEY, &kept.to_string()).unwrap();
        assert_eq!(e.sell_tuning(900_004, now).unwrap(), None);
        assert!(!e.tuning(now).unwrap().sell.in_use);
    }
    /// Read once for a page, and again as soon as a sale is recorded.
    #[test]
    fn the_own_sales_of_an_item_follow_the_record() {
        let now = 1_796_400_000;
        let e = Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let auction = |id: i64, item: ItemId, sold: u64, outcome: Option<AuctionOutcome>, at: Timestamp| capital_core::record::OwnAuctionRecord {
            id: format!("C1:{id}"),
            character_id: "C1".into(),
            market: "eu/normal/alliance".into(),
            auction_id: Some(id),
            item_id: item,
            quantity: 10,
            unit_price: 100,
            duration: 24,
            deposit: 5,
            ahead: None,
            lowest: None,
            posted_at: at,
            outcome,
            ended_at: outcome.map(|_| at + 3_600),
            sold,
            source: None,
            advice_id: None,
            previous: None,
        };
        e.db().upsert_own_auctions(&[auction(1, 7, 4, Some(AuctionOutcome::Sold), now - DAY), auction(2, 7, 0, None, now - DAY), auction(3, 8, 0, Some(AuctionOutcome::Expired), now - DAY), auction(4, 7, 10, Some(AuctionOutcome::Sold), now - 31 * DAY)]).unwrap();
        let sales = |item| e.own_sales(item, now).unwrap();
        assert_eq!((sales(7), sales(8), sales(9)), ((4, 10), (0, 10), (0, 0)));
        e.db().upsert_own_auctions(&[auction(2, 7, 9, Some(AuctionOutcome::Sold), now - DAY)]).unwrap();
        assert_eq!(sales(7), (13, 20));
    }
}
