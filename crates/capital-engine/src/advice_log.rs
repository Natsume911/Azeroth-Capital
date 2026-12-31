//! The record of the app's advice and of the player's own auctions: every
//! advice carried to the player kept with what it forecast, every auction
//! the addon saw posted kept with how it ended, the two matched by the
//! advice's number, and what they add up to (`Engine::track_record`).
//!
//! The outcome of an auction comes, from the surest: the player's own
//! auctions while the house was open (sold, waiting for the mail), the mail
//! (an invoice, or a letter returning the goods), the game's messages, the
//! addon's own cancel. The estimate from the prices (`own_auctions.rs`,
//! "probably sold") never enters these scores.
//!
//! An advice is closed when all its units sold, when its last auction
//! ended and nothing was posted again for 48 hours, or seven days after
//! its first auction (conventions of closing, not estimates). An advice
//! still open is open: neither a success nor a failure.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::record::{by_duration, normal_band, AdviceOutcome, AdviceRecord, DurationRecord, Outcome, OwnAuctionRecord, RecordLevel};
use capital_core::money::Copper;
use capital_core::{ItemId, Timestamp, DAY};

use crate::{Engine, Result};
use crate::i18n::trf;

/// The window the record is shown over.
pub const TRACK_DAYS: i64 = 30;
/// An advice with no auction left on sale and nothing posted again for
/// this long is closed.
const CLOSE_QUIET: i64 = 48 * 3_600;
/// An advice is closed this long after its first auction, whatever is left.
const CLOSE_AFTER: i64 = 7 * DAY;

/// What the record of the player's own results says.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct TrackRecord {
    pub from: Timestamp,
    /// Auctions posted in the window, those ended, those still on sale.
    pub auctions: u32,
    pub closed: u32,
    pub open: u32,
    /// How much the record may say: `few` (under 10 ended), `counts` (10 to
    /// 29: the counts, no verdict), `sentences` (30 and more).
    pub level: String,
    /// By length: 2, 8 and 24 hours.
    pub by_duration: Vec<DurationRecord>,
    pub deposits_lost: Copper,
    /// Advice given in the window, closed, and followed but not closed yet
    /// (some of it still on sale: not counted). Advice never acted on is in
    /// neither.
    pub advice: u32,
    pub advice_closed: u32,
    pub advice_open: u32,
    /// Lots the app said would sell within the day, and how many did (the
    /// first auction sold the whole lot), with what is normal for that many
    /// if the words were right 8 times in 10.
    pub said_within_day: u32,
    pub came_true: u32,
    pub normal_low: u32,
    pub normal_high: u32,
    /// The median of the price an auction sold at over the price the app
    /// advised asking, over the sales that answered an advice.
    pub price_realised: Option<f64>,
    pub price_cases: u32,
    /// Brier score of the chance of selling out the app gave, over the
    /// lots that ended (0 is perfect).
    pub sell_brier: Option<f64>,
    pub sell_cases: u32,
    /// The same split into reliability (lower is better), resolution
    /// (higher is better) and uncertainty, with the table of five classes.
    #[serde(default)]
    pub sell_reliability: Option<f64>,
    #[serde(default)]
    pub sell_resolution: Option<f64>,
    #[serde(default)]
    pub sell_uncertainty: Option<f64>,
    #[serde(default)]
    pub sell_table: Vec<capital_core::track::ReliabilityRow>,
    /// Closed batches of crafts with the range the app gave, how many
    /// ended inside, below and above it, what is normal for that many, and
    /// the count at or under which the ranges are too narrow.
    #[serde(default)]
    pub batches: u32,
    #[serde(default)]
    pub batches_inside: u32,
    #[serde(default)]
    pub batches_below: u32,
    #[serde(default)]
    pub batches_above: u32,
    #[serde(default)]
    pub batches_normal_low: u32,
    #[serde(default)]
    pub batches_normal_high: u32,
    #[serde(default)]
    pub alarm_at: Option<u32>,
    #[serde(default)]
    pub narrow_alarm: bool,
    /// How much the record may say of the batches (`few`, `counts`,
    /// `sentences`), and batches still on sale (not counted).
    #[serde(default)]
    pub batches_level: String,
    #[serde(default)]
    pub batches_open: u32,
    /// Profit realised over expected over the closed batches, with its 90
    /// % interval; "in line" when the interval holds 1.
    #[serde(default)]
    pub profit_ratio: Option<f64>,
    #[serde(default)]
    pub profit_low: Option<f64>,
    #[serde(default)]
    pub profit_high: Option<f64>,
    #[serde(default)]
    pub profit_cases: u32,
    #[serde(default)]
    pub profit_in_line: Option<bool>,
    /// The tuning on the player's results, step by step.
    #[serde(default)]
    pub tuning: Vec<crate::tuning::TuningLine>,
    /// The record in sentences, by the rules of how much it may say, in the
    /// app's language; the one line for Today; the open lots.
    #[serde(default)]
    pub sentences: Vec<String>,
    #[serde(default)]
    pub today_line: String,
    #[serde(default)]
    pub open_text: Option<String>,
    /// The app's plan against a naive one on paper, when measured.
    #[serde(default)]
    pub paper: Option<crate::paper::PaperRecord>,
}

impl Engine {
    /// Records an advice carried to the player and returns its number (the
    /// first of the day for that character, kind and item or recipe).
    pub fn log_advice(&self, mut a: AdviceRecord, basis: Option<&str>) -> Result<i64> {
        a.state = "open".into();
        Ok(self.db().log_advice(&a, basis)?)
    }

    /// The auctions the addon recorded, with how each ended, matched to
    /// the advice they answer; then what came of each advice.
    pub(crate) fn record_own_results(&self, export: &capital_savedvars::export::AddonExport, now: Timestamp) -> Result<()> {
        let mut db = self.db();
        // Days of play, undercuts counted between scans, deposit rates.
        if !export.play.is_empty() {
            db.upsert_play_time(&export.play)?;
        }
        let mut by_market: BTreeMap<&str, Vec<(ItemId, i64, i64)>> = BTreeMap::new();
        for (m, item, pairs, falls) in &export.undercuts {
            by_market.entry(m.as_str()).or_default().push((*item, *pairs, *falls));
        }
        for (m, rows) in by_market {
            db.put_scan_undercuts(m, &rows, now)?;
        }
        for (kind, rates) in &export.deposit_rates {
            for (hours, rate) in [2, 8, 24].iter().zip(rates) {
                if let Some(r) = rate {
                    db.put_calibration(&format!("deposit_rate:{kind}:{hours}"), now.div_euclid(DAY) * DAY, *r, 1, Some("share of the merchant's price the game asked as deposit"))?;
                }
            }
        }
        let rows = merge_auctions(export, now);
        if !rows.is_empty() {
            db.upsert_own_auctions(&rows)?;
            // The auctions just learned, looked for in the scans already
            // taken of their houses.
            let markets: std::collections::BTreeSet<&str> = rows.iter().map(|r| r.market.as_str()).collect();
            for m in markets {
                let at = db.setting(&crate::refresh::scan_key_of(m))?.and_then(|v| v.parse::<Timestamp>().ok());
                if let Some(at) = at {
                    crate::lives::track_own(&db, m, at)?;
                }
            }
        }
        drop(db);
        self.match_outcomes(export, now)
    }

    /// What came of each advice of the last weeks: units bought or crafted
    /// from its line, its auctions and how they ended.
    pub fn match_outcomes(&self, export: &capital_savedvars::export::AddonExport, now: Timestamp) -> Result<()> {
        let db = self.db();
        let since = now - 2 * TRACK_DAYS * DAY;
        let advice = db.advice_records(since)?;
        if advice.is_empty() {
            return Ok(());
        }
        let known: HashMap<i64, AdviceOutcome> = db.advice_outcomes(since)?.into_iter().map(|o| (o.advice_id, o)).collect();
        let auctions = db.own_auction_records(since)?;
        let mut done: HashMap<i64, f64> = HashMap::new();
        for p in &export.produced {
            if let Some(k) = p.advice {
                *done.entry(k).or_default() += f64::from(p.crafts);
            }
        }
        let bought: HashMap<i64, f64> = export
            .purchase_advice
            .iter()
            .filter_map(|(c, at, item, k)| {
                let units = export.characters.iter().find(|x| &x.id == c)?.purchases.iter().filter(|p| p.at == *at && p.item_id == *item).map(|p| p.quantity as f64).sum::<f64>();
                Some((*k, units))
            })
            .fold(HashMap::new(), |mut m, (k, u)| {
                *m.entry(k).or_default() += u;
                m
            });
        for (k, u) in bought {
            *done.entry(k).or_default() += u;
        }
        let mut by_advice: HashMap<i64, Vec<&OwnAuctionRecord>> = HashMap::new();
        for a in &auctions {
            if let Some(k) = a.advice_id {
                by_advice.entry(k).or_default().push(a);
            }
        }
        // What the merchant pays for what is left, by item.
        let mut vendor: HashMap<ItemId, Copper> = HashMap::new();
        for a in advice.iter().filter(|a| a.item_id > 0) {
            if let std::collections::hash_map::Entry::Vacant(e) = vendor.entry(a.item_id) {
                e.insert(db.item(a.item_id)?.and_then(|i| i.vendor_sell).unwrap_or(0).max(0));
            }
        }
        // The auctions of a batch of crafts: the product's, posted by the
        // same character from the craft on, first come first claimed.
        let mut claimed: std::collections::HashSet<&str> = std::collections::HashSet::new();
        for a in &advice {
            let mut o = AdviceOutcome { advice_id: a.id, ..Default::default() };
            o.done = done.get(&a.id).copied().unwrap_or(0.0).max(known.get(&a.id).map_or(0.0, |k| k.done));
            let batch = a.kind == "craft" && a.item_id > 0;
            // Units the advice is about: a batch's units for the crafts done.
            let share = if a.quantity > 0.0 { (o.done / a.quantity).clamp(0.0, 2.0) } else { 0.0 };
            let units_due = if batch { (a.forecast.units.unwrap_or(a.quantity) * share).round() as u64 } else { a.quantity.round().max(0.0) as u64 };
            let list: Vec<&OwnAuctionRecord> = if batch {
                let mut mine = Vec::new();
                let mut covered = 0u64;
                if o.done > 0.0 {
                    for x in auctions.iter().filter(|x| x.character_id == a.character_id && x.item_id == a.item_id && x.posted_at >= a.made_at && x.posted_at - a.made_at <= CLOSE_AFTER) {
                        if covered >= units_due.max(1) {
                            break;
                        }
                        if claimed.insert(x.id.as_str()) {
                            covered += x.quantity;
                            mine.push(x);
                        }
                    }
                }
                mine
            } else {
                by_advice.remove(&a.id).unwrap_or_default()
            };
            for x in &list {
                o.posted += x.quantity;
                o.sold += x.sold;
                match x.outcome {
                    Some(Outcome::Expired) => o.expired += x.quantity.saturating_sub(x.sold),
                    Some(Outcome::Cancelled) => o.cancelled += x.quantity.saturating_sub(x.sold),
                    Some(Outcome::Sold) if x.sold < x.quantity => o.expired += x.quantity - x.sold,
                    _ => {}
                }
                o.proceeds += x.unit_price.saturating_mul(x.sold as i64);
                o.deposits_lost += x.deposit_lost();
            }
            if a.kind == "sell" {
                o.done = o.done.max(o.posted as f64);
            }
            let first = list.iter().min_by_key(|x| x.posted_at);
            o.first_sold_out = first.filter(|x| x.closed()).map(|x| x.outcome == Some(Outcome::Sold) && x.sold >= x.quantity);
            let mut hours: Vec<f64> = list.iter().filter(|x| x.outcome == Some(Outcome::Sold)).filter_map(|x| x.hours_open()).collect();
            hours.sort_by(|a, b| a.total_cmp(b));
            o.hours_to_sell = hours.get(hours.len() / 2).copied();
            let last_end = list.iter().filter_map(|x| x.ended_at).max();
            let open_left = list.iter().any(|x| !x.closed());
            let last_post = list.iter().map(|x| x.posted_at).max();
            let target = if batch { units_due.max(1) } else { a.quantity.round().max(1.0) as u64 };
            let all_sold = o.posted > 0 && o.sold >= target;
            let quiet = !open_left && last_end.is_some_and(|e| now - e >= CLOSE_QUIET) && last_post.is_some_and(|p| now - p >= CLOSE_QUIET);
            let aged = first.is_some_and(|f| now - f.posted_at >= CLOSE_AFTER);
            let state = if !list.is_empty() && (all_sold || quiet || aged) {
                o.closed_at = Some(last_end.unwrap_or(now));
                // What is left counts at the merchant's price, the only
                // certain one; the profit when the advice said its cost.
                let units = if batch { units_due } else { target };
                o.left_units = units.saturating_sub(o.sold);
                o.left_value = vendor.get(&a.item_id).copied().unwrap_or(0).saturating_mul(o.left_units as i64);
                if let Some(cost) = a.forecast.cost {
                    let cut = a.market.parse::<capital_core::market::MarketKey>().map(|m| capital_core::fees::FeeSchedule::for_house(m.house)).unwrap_or_else(|_| capital_core::fees::FeeSchedule::FACTION);
                    let net: Copper = list.iter().map(|x| cut.net_of_cut(x.unit_price.saturating_mul(x.sold as i64))).sum();
                    o.realised = Some(net - o.deposits_lost + o.left_value - (cost as f64 * share).round() as Copper);
                }
                "closed"
            } else if !list.is_empty() || o.done > 0.0 {
                "followed"
            } else if now - a.made_at >= CLOSE_AFTER {
                "not_followed"
            } else {
                "open"
            };
            if known.get(&a.id) != Some(&o) || a.state != state {
                db.set_advice_outcome(&o, state, now)?;
            }
        }
        Ok(())
    }

    /// How the last closed advice of each kind and item at `market` went,
    /// in words, keyed by the advice's kind (`craft`, `sell`, `flip`…) and
    /// item: [`last_time_words`]. Advice of the last 60 days, the newest
    /// closed one of each.
    pub fn last_times(&self, market: &str, lang: &str, now: Timestamp) -> Result<HashMap<(String, ItemId), String>> {
        let since = now - 2 * TRACK_DAYS * DAY;
        let db = self.db();
        let advice = db.advice_records(since)?;
        let outcomes: HashMap<i64, AdviceOutcome> = db.advice_outcomes(since)?.into_iter().map(|o| (o.advice_id, o)).collect();
        drop(db);
        let mut out = HashMap::new();
        for a in advice.iter().rev() {
            if a.market != market || a.state != "closed" || a.item_id == 0 {
                continue;
            }
            let key = (a.kind.clone(), a.item_id);
            if out.contains_key(&key) {
                continue;
            }
            if let Some(words) = outcomes.get(&a.id).and_then(|o| last_time_words(a, o, lang)) {
                out.insert(key, words);
            }
        }
        Ok(out)
    }

    /// The record of the player's own results over the last 30 days.
    pub fn track_record(&self, now: Timestamp) -> Result<TrackRecord> {
        let settings = self.settings()?;
        let t = |a: &str, b: &str| crate::analysis::tr(&settings, a, b);
        let from = now - TRACK_DAYS * DAY;
        let db = self.db();
        let auctions = db.own_auction_records(from)?;
        let advice = db.advice_records(from)?;
        let outcomes: HashMap<i64, AdviceOutcome> = db.advice_outcomes(from)?.into_iter().map(|o| (o.advice_id, o)).collect();
        drop(db);
        let closed = auctions.iter().filter(|a| a.closed()).count() as u32;
        let durations = by_duration(&auctions);
        let mut said = 0u32;
        let mut true_ = 0u32;
        let mut sell_cases: Vec<(f64, bool)> = Vec::new();
        let mut ratios: Vec<f64> = Vec::new();
        for a in &advice {
            let Some(o) = outcomes.get(&a.id) else { continue };
            if let Some(first) = o.first_sold_out {
                if a.forecast.speed.as_deref() == Some("within_day") {
                    said += 1;
                    true_ += u32::from(first);
                }
                if let Some(p) = a.forecast.p_first {
                    sell_cases.push((p, first));
                }
            }
            if let (Some(price), true) = (a.price.filter(|p| *p > 0), o.sold > 0) {
                ratios.push(o.proceeds as f64 / o.sold as f64 / price as f64);
            }
        }
        ratios.sort_by(|a, b| a.total_cmp(b));
        let (normal_low, normal_high) = normal_band(said, 0.8);
        let parts = capital_core::track::brier_parts(&sell_cases);
        // The batches of crafts: the range they were given against what
        // they realised.
        let cases = self.own_cases(now)?;
        let batches: Vec<&capital_core::calibration::own::BandCase> = cases.said.iter().filter(|c| c.at >= from).collect();
        let n = batches.len() as u32;
        let inside = batches.iter().filter(|c| c.stretch() <= 1.0).count() as u32;
        let below = batches.iter().filter(|c| c.stretch() > 1.0 && c.realised < c.p50).count() as u32;
        let (b_lo, b_hi) = capital_core::track::normal_range(n);
        let alarm_at = capital_core::track::narrow_alarm_at(n);
        let narrow = n >= 30 && alarm_at.is_some_and(|k| inside <= k);
        let level = RecordLevel::of(n);
        let profits: Vec<(f64, f64)> = cases.profits.iter().filter(|p| p.0 >= from).map(|p| (p.1, p.2)).collect();
        let ratio = capital_core::track::ratio_interval(&profits, 2_000);
        let batches_open = advice.iter().filter(|a| a.kind == "craft" && a.state == "followed").count() as u32;
        let tuning = self.tuning_lines(now)?;
        let width_in_use = tuning.iter().any(|l| l.param == "width" && l.state == "in_use");
        let paper = self.paper_record()?;

        let mut sentences = Vec::new();
        // Under ten results in all, only how many there are.
        let results = closed.max(n);
        if results < 10 {
            sentences.push(trf(&settings, "Ancora pochi risultati: {results}.", "Still few results: {results}.", &[("results", &results)]));
        }
        match level {
            _ if results < 10 => {}
            RecordLevel::Few if n == 0 => {}
            RecordLevel::Few => sentences.push(trf(&settings, "Ancora pochi lotti chiusi: {n}.", "Still few closed batches: {n}.", &[("n", &n)])),
            RecordLevel::Counts => sentences.push(trf(&settings, "Lotti chiusi: {n}; dentro la fascia che ti avevamo dato: {inside}.", "Closed batches: {n}; inside the range we gave: {inside}.", &[("n", &n), ("inside", &inside)])),
            RecordLevel::Sentences => {
                sentences.push(trf(&settings, "Degli ultimi {n} lotti chiusi, {inside} sono finiti dentro la fascia che ti avevamo dato (tra {b_lo} e {b_hi} è normale).", "Of your last {n} closed batches, {inside} ended inside the range we gave ({b_lo} to {b_hi} is normal).", &[("n", &n), ("inside", &inside), ("b_lo", &b_lo), ("b_hi", &b_hi)]));
                if narrow {
                    sentences.push(if width_in_use {
                        trf(&settings, "Le nostre fasce erano strette: solo {inside} su {n} dentro. Le allarghiamo sui tuoi risultati.", "Our ranges were too narrow: only {inside} of {n} inside. We widen them on your results.", &[("inside", &inside), ("n", &n)])
                    } else {
                        trf(&settings, "Le nostre fasce sono strette: solo {inside} su {n} dentro. Si allargano quando la taratura sui tuoi risultati fa meglio di quella di partenza.", "Our ranges are too narrow: only {inside} of {n} inside. They widen once the tuning on your results does better than the starting one.", &[("inside", &inside), ("n", &n)])
                    });
                }
            }
        }
        if results < 10 {
            // Nothing more to say yet.
        } else if ratios.len() >= 30 {
            let m = ratios[ratios.len() / 2] * 100.0;
            sentences.push(trf(&settings, "Hai incassato in mediana il {m}% del prezzo che avevamo previsto.", "You were paid, at the median, {m}% of the price we expected.", &[("m", &format!("{m:.0}"))]));
        } else if ratios.len() >= 10 {
            sentences.push(trf(&settings, "Vendite su un nostro consiglio: {ratios}.", "Sales on our advice: {ratios}.", &[("ratios", &ratios.len())]));
        }
        if let Some(r) = ratio.filter(|r| r.cases >= 30 && results >= 10) {
            let (lo, hi) = (r.low * 100.0, r.high * 100.0);
            sentences.push(if r.in_line() {
                trf(&settings, "Profitto: in linea con l'atteso (tra {lo}% e {hi}%).", "Profit: in line with what we expected ({lo}% to {hi}%).", &[("lo", &format!("{lo:.0}")), ("hi", &format!("{hi:.0}"))])
            } else {
                let m = r.ratio * 100.0;
                trf(&settings, "Profitto: {m}% dell'atteso (tra {lo}% e {hi}%).", "Profit: {m}% of expected ({lo}% to {hi}%).", &[("m", &format!("{m:.0}")), ("lo", &format!("{lo:.0}")), ("hi", &format!("{hi:.0}"))])
            });
        }
        if results < 10 {
        } else if said >= 30 {
            sentences.push(trf(&settings, "Quando ti abbiamo detto \"vende in giornata\" è successo {true} volte su {said} (tra {normal_low} e {normal_high} è normale).", "When we said \"sells within the day\" it did {true} times out of {said} ({normal_low} to {normal_high} is normal).", &[("true", &true_), ("said", &said), ("normal_low", &normal_low), ("normal_high", &normal_high)]));
        } else if said >= 10 {
            sentences.push(trf(&settings, "\"Vende in giornata\": {true} lotti su {said}.", "\"Sells within the day\": {true} of {said} lots.", &[("true", &true_), ("said", &said)]));
        }
        // The lengths, the tuning and the comparison on paper have their own
        // blocks (`by_duration`, `tuning`, `paper`): not repeated here.
        let open_text = (batches_open > 0).then(|| {
            if batches_open == 1 {
                t("1 lotto è ancora in vendita: non è contato.", "1 batch is still on sale: not counted.")
            } else {
                trf(&settings, "{batches_open} lotti sono ancora in vendita: non sono contati.", "{batches_open} batches are still on sale: not counted.", &[("batches_open", &batches_open)])
            }
        });
        let sold: u32 = durations.iter().map(|d| d.sold + d.partly).sum();
        let today_line = if n >= 10 {
            trf(&settings, "Finora {inside} lotti su {n} nella fascia. Apri il registro.", "So far {inside} of {n} batches inside the range. Open the record.", &[("inside", &inside), ("n", &n)])
        } else if closed >= 10 {
            trf(&settings, "Finora {closed} aste chiuse, {sold} vendute. Apri il registro.", "So far {closed} auctions ended, {sold} sold. Open the record.", &[("closed", &closed), ("sold", &sold)])
        } else if results > 0 {
            trf(&settings, "Ancora pochi risultati: {results}. Apri il registro.", "Still few results: {results}. Open the record.", &[("results", &results)])
        } else {
            t("I primi risultati arrivano dopo le prime aste chiuse.", "The first results come after your first auctions end.")
        };
        Ok(TrackRecord {
            from,
            auctions: auctions.len() as u32,
            closed,
            open: auctions.len() as u32 - closed,
            level: RecordLevel::of(closed).as_str().into(),
            deposits_lost: durations.iter().map(|d| d.deposits_lost).sum(),
            by_duration: durations.to_vec(),
            advice: advice.len() as u32,
            advice_closed: advice.iter().filter(|a| a.state == "closed").count() as u32,
            advice_open: advice.iter().filter(|a| a.state == "followed").count() as u32,
            said_within_day: said,
            came_true: true_,
            normal_low,
            normal_high,
            price_realised: (!ratios.is_empty()).then(|| ratios[ratios.len() / 2]),
            price_cases: ratios.len() as u32,
            sell_brier: capital_core::record::brier(&sell_cases),
            sell_cases: sell_cases.len() as u32,
            sell_reliability: parts.as_ref().map(|p| p.reliability),
            sell_resolution: parts.as_ref().map(|p| p.resolution),
            sell_uncertainty: parts.as_ref().map(|p| p.uncertainty),
            sell_table: parts.map(|p| p.table).unwrap_or_default(),
            batches: n,
            batches_inside: inside,
            batches_below: below,
            batches_above: n - inside - below,
            batches_normal_low: b_lo,
            batches_normal_high: b_hi,
            alarm_at,
            narrow_alarm: narrow,
            batches_level: level.as_str().into(),
            batches_open,
            profit_ratio: ratio.map(|r| r.ratio),
            profit_low: ratio.map(|r| r.low),
            profit_high: ratio.map(|r| r.high),
            profit_cases: ratio.map_or(0, |r| r.cases),
            profit_in_line: ratio.map(|r| r.in_line()),
            tuning,
            sentences,
            today_line,
            open_text,
            paper,
        })
    }
}

/// The auctions of the save as records: each post, completed by the ends
/// that name it (or, without the game's id, by the oldest auction of the
/// same item still open when it ended), and by the auctions the house
/// listed as sold.
/// "Last time (12 December): expected +3g 10s, made +2g 40s; sold 18 of 20
/// in about 2 days": what a closed advice forecast against what came of
/// it, from the player's own records (the profit when the advice said what
/// it would spend, scaled to the crafts done; the units sold of those
/// posted, and the median time they took). `None` when nothing was posted
/// and no profit is known.
pub fn last_time_words(a: &AdviceRecord, o: &AdviceOutcome, lang: &str) -> Option<String> {
    use crate::i18n::text_with;
    let coins = |v: Copper| crate::analysis::coins(lang, v);
    let signed = |v: Copper| if v < 0 { format!("−{}", coins(-v)) } else { format!("+{}", coins(v)) };
    let mut parts: Vec<String> = Vec::new();
    if let Some(made) = o.realised {
        let share = if a.quantity > 0.0 { (o.done / a.quantity).clamp(0.0, 2.0) } else { 1.0 };
        let expected = a.forecast.p50.or(a.forecast.profit).map(|e| (e as f64 * share).round() as Copper);
        parts.push(match expected {
            Some(e) => text_with(lang, "previsti {expected}, fatti {made}", "expected {expected}, made {made}", &[("expected", &signed(e)), ("made", &signed(made))]),
            None => text_with(lang, "fatti {made}", "made {made}", &[("made", &signed(made))]),
        });
    }
    if o.posted > 0 {
        let when = o.hours_to_sell.filter(|h| h.is_finite() && *h > 0.0 && o.sold > 0).map(|h| {
            let days = (h / 24.0).round() as i64;
            match (h < 20.0, days) {
                (true, _) => text_with(lang, " in circa {hours} h", " in about {hours} h", &[("hours", &(h.round().max(1.0) as i64))]),
                (false, d) if d <= 1 => crate::i18n::text(lang, " in circa un giorno", " in about a day"),
                (false, d) => text_with(lang, " in circa {days} giorni", " in about {days} days", &[("days", &d)]),
            }
        });
        let when = when.unwrap_or_default();
        parts.push(text_with(lang, "venduti {sold} su {posted}{when}", "sold {sold} of {posted}{when}", &[("sold", &o.sold), ("posted", &o.posted), ("when", &when)]));
    }
    if parts.is_empty() {
        return None;
    }
    let date = crate::reset_stock::date_words(a.made_at, lang);
    Some(text_with(lang, "L'ultima volta ({date}): {parts}", "Last time ({date}): {parts}", &[("date", &date), ("parts", &parts.join("; "))]))
}

pub(crate) fn merge_auctions(export: &capital_savedvars::export::AddonExport, now: Timestamp) -> Vec<OwnAuctionRecord> {
    let id_of = |character: &str, auction: Option<i64>, at: Timestamp, item: ItemId| match auction {
        Some(a) => format!("{character}:{a}"),
        None => format!("{character}:p{at}:{item}"),
    };
    let mut rows: Vec<OwnAuctionRecord> = export
        .posts
        .iter()
        .filter(|p| p.at <= now + 3_600)
        .map(|p| OwnAuctionRecord {
            id: id_of(&p.character_id, p.auction_id, p.at, p.item_id),
            character_id: p.character_id.clone(),
            market: p.market.clone(),
            auction_id: p.auction_id,
            item_id: p.item_id,
            quantity: p.quantity,
            unit_price: p.unit_price,
            duration: p.hours,
            deposit: p.deposit,
            ahead: p.ahead,
            lowest: p.lowest,
            posted_at: p.at,
            outcome: None,
            ended_at: None,
            sold: 0,
            source: None,
            advice_id: p.advice,
            previous: None,
        })
        .collect();
    rows.sort_by_key(|r| r.posted_at);
    // The house listed it as sold: all its units.
    let mut ends = export.ends.clone();
    for o in export.owned.iter().filter(|o| o.sold) {
        ends.push(capital_savedvars::export::AuctionEnd {
            character_id: o.character_id.clone(),
            auction_id: Some(o.auction_id),
            item_id: o.item_id,
            quantity: o.quantity,
            outcome: Outcome::Sold,
            at: o.seen_at,
            source: "list".into(),
        });
    }
    ends.sort_by_key(|e| e.at);
    // Several posted at once are one record without an id (the game gives
    // one to each auction): `over`, how many of its units ended; `told`, the
    // units each end was already heard of with and where they went, or the
    // game's notice and its letter would be two sales.
    let mut over: HashMap<usize, u64> = HashMap::new();
    let mut told: HashMap<(&str, ItemId, Outcome, Option<i64>), (u64, usize)> = HashMap::new();
    for e in &ends {
        let key = (e.character_id.as_str(), e.item_id, e.outcome, e.auction_id);
        let one = e.quantity.max(1);
        let (heard, there) = told.get(&key).copied().unwrap_or_default();
        let more = if e.auction_id.is_some() || e.source == "mail" { one.saturating_sub(heard) } else { one };
        let named = e.auction_id.and_then(|a| rows.iter().position(|r| r.character_id == e.character_id && r.auction_id == Some(a)));
        let target = match named {
            Some(i) => Some(i),
            None if more == 0 => Some(there),
            // The oldest of the item still open: a lot with units left, or
            // an auction with an id when the end has none (one that expired
            // cannot have ended before its time was up).
            None => rows.iter().enumerate().position(|(i, r)| {
                let open = if r.auction_id.is_none() { over.get(&i).copied().unwrap_or(0) + more <= r.quantity } else { e.auction_id.is_none() && r.outcome.is_none() };
                open && r.character_id == e.character_id && r.item_id == e.item_id && r.posted_at <= e.at && (e.outcome != Outcome::Expired || r.posted_at + i64::from(r.duration) * 3_600 <= e.at + 3_600)
            }),
        };
        let Some(i) = target else { continue };
        let r = &mut rows[i];
        let lot = r.auction_id.is_none();
        if lot {
            *over.entry(i).or_default() += more;
            let heard = match e.auction_id {
                Some(_) => heard.max(one),
                None if e.source == "mail" => heard.saturating_sub(one),
                None => heard + one,
            };
            told.insert(key, (heard, i));
        }
        match e.outcome {
            Outcome::Sold => {
                // A sale without a count (the game's message) says when;
                // the invoice says how many.
                let units = if lot { more } else { e.quantity };
                r.sold = r.sold.saturating_add(units).min(r.quantity);
                if e.source == "list" && !lot {
                    r.sold = r.quantity;
                }
                r.outcome = Some(Outcome::Sold);
                r.ended_at = Some(r.ended_at.map_or(e.at, |t| t.max(e.at)));
            }
            Outcome::Expired | Outcome::Cancelled => {
                // What was left came back: the auction is over, sold in
                // part if some units went.
                if r.sold == 0 {
                    r.outcome = Some(e.outcome);
                } else {
                    r.outcome = Some(Outcome::Sold);
                }
                r.ended_at = Some(e.at);
            }
        }
        r.source = Some(e.source.clone());
    }
    // A lot posted again after an expiry or a cancel: the chain.
    let mut last: HashMap<(String, ItemId), String> = HashMap::new();
    for r in rows.iter_mut() {
        let key = (r.character_id.clone(), r.item_id);
        if let Some(prev) = last.get(&key) {
            r.previous = Some(prev.clone());
        }
        if matches!(r.outcome, Some(Outcome::Expired) | Some(Outcome::Cancelled)) {
            last.insert(key, r.id.clone());
        } else {
            last.remove(&key);
        }
    }
    rows
}

#[cfg(test)]
mod tests {
    use super::*;

    const T: Timestamp = 1_796_400_000;

    /// What the record holds of a save with these posts and ends.
    fn merged(posts: &[String], ends: &[String]) -> Vec<OwnAuctionRecord> {
        let text = format!(
            r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0A"] = {{ guid = "Player-1-0A", name = "Testa", region = "eu", ruleset = "normal", faction = "Alliance",
                posts = {{ {} }}, ends = {{ {} }} }} }} }}"#,
            posts.join(", "),
            ends.join(", ")
        );
        merge_auctions(&capital_savedvars::decode_file(&text).unwrap(), T + 3 * DAY)
    }

    /// Five rings posted at once by the game's own quantity box: one record,
    /// no id (the game gives one to each auction).
    fn lot(at: Timestamp) -> String {
        format!("\"0:11980:5:200000:{at}:24:75::::f\"")
    }

    fn end(id: i64, outcome: char, at: Timestamp, source: char) -> String {
        format!("\"{id}:11980:1:{outcome}:{at}:{source}\"")
    }

    #[test]
    fn several_posted_at_once_each_count() {
        let sold = |ends: &[String]| merged(&[lot(T)], ends).iter().map(|r| (r.sold, r.outcome)).collect::<Vec<_>>();
        let four = vec![(4, Some(Outcome::Sold))];
        let letters: Vec<String> = (1..=4).map(|k| end(0, 's', T + 1_800 * k, 'm')).collect();
        assert_eq!(sold(&letters), four, "from their letters, which name no auction");
        let both: Vec<String> = (1..=4).flat_map(|k| [end(8_000 + k, 's', T + 1_800 * k, 'y'), end(8_000 + k, 's', T + 1_800 * k + 3_600, 'm')]).collect();
        assert_eq!(sold(&both), four, "the game's notice and its letter are one sale");
        let plain: Vec<String> = (1..=4).flat_map(|k| [end(0, 's', T + 1_800 * k, 'y'), end(0, 's', T + 1_800 * k + 3_600, 'm')]).collect();
        assert_eq!(sold(&plain), four, "also when neither names the auction");
    }

    #[test]
    fn a_lot_posted_at_once_ends_with_its_last_auction() {
        // Two lots: what the first one sold is not the second's.
        let ends: Vec<String> = (1..=4).map(|k| end(0, 's', T + 7_200 + 60 * k, 'm')).collect();
        let rows = merged(&[lot(T), lot(T + 3_600)], &ends);
        assert_eq!(rows.iter().map(|r| r.sold).collect::<Vec<_>>(), [4, 0]);
        assert_eq!(rows[1].outcome, None);
        // The fifth comes back: four sold, one returned. A sixth end is the
        // next lot's.
        let mut all = ends.clone();
        all.push(end(0, 'e', T + 24 * 3_600 + 600, 'm'));
        all.push(end(0, 's', T + 24 * 3_600 + 900, 'm'));
        let rows = merged(&[lot(T), lot(T + 3_600)], &all);
        assert_eq!(rows.iter().map(|r| (r.sold, r.outcome)).collect::<Vec<_>>(), [(4, Some(Outcome::Sold)), (1, Some(Outcome::Sold))]);
        assert_eq!(rows[0].deposit_lost(), 15, "a fifth of the deposit");
        // None sold: expired, once, with nothing sold.
        let back: Vec<String> = (0..5).map(|_| end(0, 'e', T + 24 * 3_600 + 600, 'm')).collect();
        let rows = merged(&[lot(T), lot(T + 3_600)], &back);
        assert_eq!(rows.iter().map(|r| (r.sold, r.outcome)).collect::<Vec<_>>(), [(0, Some(Outcome::Expired)), (0, None)]);
    }

    #[test]
    fn an_auction_nobody_recorded_ends_none_of_the_others() {
        // One of 20 posted before the addon was there: not five rings.
        let other = format!("\"9001:11980:20:s:{}:l\"", T + 1_800);
        let rows = merged(&[lot(T)], &[other]);
        assert_eq!((rows[0].sold, rows[0].outcome), (0, None));
        // With an id of its own in the record, a stack is as it was.
        let stack = format!("\"77:11980:20:200000:{T}:24:75::::f\"");
        let part = [format!("\"77:11980:0:s:{}:y\"", T + 60), format!("\"77:11980:7:s:{}:m\"", T + 3_660), format!("\"77:11980:13:e:{}:m\"", T + 90_000)];
        let rows = merged(&[stack], &part);
        assert_eq!((rows[0].sold, rows[0].outcome, rows[0].ended_at), (7, Some(Outcome::Sold), Some(T + 90_000)));
    }
}
