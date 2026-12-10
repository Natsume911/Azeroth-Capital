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
        for a in &advice {
            let list = by_advice.remove(&a.id).unwrap_or_default();
            let mut o = AdviceOutcome { advice_id: a.id, ..Default::default() };
            o.done = done.get(&a.id).copied().unwrap_or(0.0).max(known.get(&a.id).map_or(0.0, |k| k.done));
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
            let all_sold = o.posted > 0 && o.sold >= a.quantity.round().max(1.0) as u64;
            let quiet = !open_left && last_end.is_some_and(|e| now - e >= CLOSE_QUIET) && last_post.is_some_and(|p| now - p >= CLOSE_QUIET);
            let aged = first.is_some_and(|f| now - f.posted_at >= CLOSE_AFTER);
            let state = if !list.is_empty() && (all_sold || quiet || aged) {
                o.closed_at = Some(last_end.unwrap_or(now));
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

    /// The record of the player's own results over the last 30 days.
    pub fn track_record(&self, now: Timestamp) -> Result<TrackRecord> {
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
        })
    }
}

/// The auctions of the save as records: each post, completed by the ends
/// that name it (or, without the game's id, by the oldest auction of the
/// same item still open when it ended), and by the auctions the house
/// listed as sold.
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
    for e in &ends {
        let fits = |r: &OwnAuctionRecord| r.character_id == e.character_id && r.item_id == e.item_id && r.posted_at <= e.at && r.sold < r.quantity && r.outcome.map_or(true, |o| o == Outcome::Sold && r.sold < r.quantity);
        let target = match e.auction_id {
            Some(a) => rows.iter().position(|r| r.character_id == e.character_id && r.auction_id == Some(a)),
            // Without the id: the oldest auction of the item still open
            // (one that expired cannot have ended before its time was up).
            None => rows.iter().position(|r| fits(r) && r.outcome.is_none() && (e.outcome != Outcome::Expired || r.posted_at + i64::from(r.duration) * 3_600 <= e.at + 3_600)),
        };
        let Some(i) = target else { continue };
        let r = &mut rows[i];
        match e.outcome {
            Outcome::Sold => {
                // A sale without a count (the game's message) says when;
                // the invoice says how many.
                let units = if e.quantity == 0 { 0 } else { e.quantity.min(r.quantity - r.sold.min(r.quantity)) };
                r.sold = (r.sold + units).min(r.quantity);
                if e.source == "list" {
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
