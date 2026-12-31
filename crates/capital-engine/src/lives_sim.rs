//! The offline gate of the lives of the auctions: the whole pipeline of the
//! app (`Engine::replay_scan`: sales, lives, snapshot, liquidity, the daily
//! gate; the player's own auctions reported as the addon would, later
//! confirmed by its record) driven by a simulated house whose truth is
//! known ([`capital_core::lives::sim`]). It checks that the lives are read
//! right from the scans, that the chances recover the simulated chance of
//! going within 2, 8 and 24 hours, that the gate in the product turns them
//! on where they are better and keeps them off where the market is too
//! thin, and reports the Brier scores with their intervals. It proves the
//! pipeline, not the real market.

use std::collections::{BTreeMap, HashMap};
use std::path::Path;
use std::sync::Arc;

use serde::{Deserialize, Serialize};

use capital_core::lives::sim::{run, HouseRun, HouseSpec, TrueEnd, T0};
use capital_core::lives::{LifeEnd, HORIZONS};
use capital_core::market::{House, MarketKey, Region};
use capital_core::record::{Outcome, OwnAuctionRecord};
use capital_core::{ItemId, Timestamp, DAY};
use capital_sources::http::MockClient;

use crate::{Engine, Result};

/// Cells need this many lives before their chance is checked against the
/// truth.
pub const CHECK_MIN_CASES: u64 = 200;
/// How far the chances of being gone early may sit from the simulated
/// chance of being bought within the horizon, on the same auctions, on
/// average over the cells. What separates them is the cancellations the
/// scans cannot see (counted as sales, more where sellers take back
/// listings while the cheapest is being bought) and the sales in a
/// listing's last band (read as expiries). Cells further than
/// [`CELL_TOLERANCE`] are counted and shown, not hidden.
pub const RECOVERY_TOLERANCE: f64 = 0.05;
pub const CELL_TOLERANCE: f64 = 0.10;

/// How the lives read from the scans compare with what really happened.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct LifeCheck {
    pub lives: u64,
    pub gone_early: u64,
    /// Gone early and really bought or cancelled (never an expiry).
    pub early_right: u64,
    pub early_cancelled: u64,
    pub gone_late: u64,
    /// Gone late and really expired; the rest went in their last band.
    pub late_expired: u64,
    /// Withdrawn (a cancellation the scans can see), and really cancelled.
    pub withdrawn: u64,
    pub withdrawn_right: u64,
    pub cut: u64,
    /// Auctions posted in the days checked that no scan saw (bought or
    /// cancelled between two scans).
    pub never_seen: u64,
    pub posted: u64,
}

/// A horizon's chances against the truth, over the cells with
/// [`CHECK_MIN_CASES`] lives or more.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Recovery {
    pub hours: u32,
    pub cells: usize,
    pub cases: u64,
    /// A cell's share gone early against the simulated chance of being
    /// bought within the horizon, on the same auctions: the largest gap
    /// either way, and the mean (above zero: the cancellations the scans
    /// cannot see weigh more than the sales of the last band).
    pub max_gap: f64,
    pub mean_gap: f64,
    /// The mean over the cells of the simulated chance of being bought
    /// or cancelled (any band), beside it.
    pub mean_bought: f64,
    pub mean_gone: f64,
    /// Cells further than [`CELL_TOLERANCE`] from the truth.
    pub cells_over: usize,
    pub passes: bool,
}

/// A horizon's Brier scores on the held-out auctions: the chances from
/// the house's own auctions against the measure of every house, scored
/// on "gone early" (what the product sees) and on "bought" (the truth,
/// which the product cannot see), with the 95 % interval of the
/// difference over resampled items.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BrierRow {
    pub hours: u32,
    pub cases: u64,
    pub curves: f64,
    pub recon: f64,
    pub diff: f64,
    pub diff_low: f64,
    pub diff_high: f64,
    pub curves_bought: f64,
    pub recon_bought: f64,
    pub diff_bought: f64,
    pub diff_bought_low: f64,
    pub diff_bought_high: f64,
}

/// The player's own auctions in the scans.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct OwnCheck {
    pub posted: u64,
    pub matched: u64,
    pub by_id: u64,
    pub gone_early: u64,
    /// Gone early and really bought, or cancelled.
    pub early_bought: u64,
    pub early_cancelled: u64,
    pub gone_late: u64,
    pub late_expired: u64,
    /// The addon's record later confirmed or corrected the provisional
    /// outcome.
    pub confirmed: u64,
    pub corrected: u64,
    /// Gate a at the end.
    pub matching: String,
    pub id_matches: u32,
    pub id_contradictions: u32,
}

/// The database of the simulated house.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DbGrowth {
    /// The file after each simulated day (after the day's housekeeping).
    pub bytes_by_day: Vec<i64>,
    pub bytes: i64,
    /// What the lives' tables take of it (the file less the same file
    /// without them), their rows, and bytes a raw life.
    pub lives_bytes: i64,
    pub lives: u64,
    pub curve_rows: u64,
    pub bytes_per_life: f64,
    /// The scan kept for the next comparison (`last_scan`) and the rest.
    pub last_scan_rows: u64,
}

/// The offline gate on one simulated house.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct LivesSimReport {
    pub spec: HouseSpec,
    pub scans: u32,
    pub listed: f64,
    pub new_per_hour: f64,
    pub check: LifeCheck,
    pub recovery: Vec<Recovery>,
    pub brier: Vec<BrierRow>,
    /// The product's gate at the end (`Engine::lives_state`).
    pub state: String,
    pub in_use: Vec<u32>,
    /// The lengths whose chances are kept apart by quarter of the day (it
    /// scored better than the whole day).
    pub quarters: Vec<u32>,
    pub sale_hours: bool,
    pub sentences: Vec<String>,
    pub own: OwnCheck,
    pub db: Option<DbGrowth>,
    /// What this house is expected to show, and whether it does.
    pub expect: String,
    pub passes: bool,
    pub verdict: String,
}

/// The market the simulated house is.
pub fn sim_market() -> MarketKey {
    MarketKey::new(Region::Eu, "normal", House::Alliance)
}

/// The own auctions the addon reports: each post an hour after it was
/// made, its end twelve hours after it ended (the next session's mail).
fn own_events(run: &HouseRun, market: &str) -> Vec<(Timestamp, OwnAuctionRecord)> {
    let mut out = Vec::new();
    for p in &run.player {
        let Some(t) = run.truth(p.feed_id) else { continue };
        let rec = OwnAuctionRecord {
            id: format!("Liraen:{}", p.game_id),
            character_id: "Liraen".into(),
            market: market.to_string(),
            auction_id: Some(p.game_id as i64),
            item_id: t.item_id,
            quantity: t.quantity,
            unit_price: t.unit_price,
            duration: t.hours,
            deposit: 0,
            ahead: Some(0),
            lowest: None,
            posted_at: t.posted_at,
            outcome: None,
            ended_at: None,
            sold: 0,
            source: None,
            advice_id: None,
            previous: None,
        };
        out.push((t.posted_at + 3_600, rec.clone()));
        let outcome = match t.end {
            TrueEnd::Bought => Some(Outcome::Sold),
            TrueEnd::Cancelled if t.bought > 0 => Some(Outcome::Sold),
            TrueEnd::Cancelled => Some(Outcome::Cancelled),
            TrueEnd::Expired if t.bought > 0 => Some(Outcome::Sold),
            TrueEnd::Expired => Some(Outcome::Expired),
            TrueEnd::Open => None,
        };
        if let Some(o) = outcome {
            out.push((t.ended_at + 12 * 3_600, OwnAuctionRecord { outcome: Some(o), ended_at: Some(t.ended_at), sold: t.bought, source: Some("mail".into()), ..rec }));
        }
    }
    out.sort_by_key(|e| e.0);
    out
}

/// The mean of the differences `(item, d)` and its 95 % interval over the
/// items resampled with replacement (the auctions of one item move
/// together).
fn bootstrap(rows: &[(ItemId, f64)], reps: usize, seed: u64) -> (f64, f64, f64) {
    let mut by: BTreeMap<ItemId, (f64, u64)> = BTreeMap::new();
    for (i, d) in rows {
        let e = by.entry(*i).or_default();
        e.0 += d;
        e.1 += 1;
    }
    let groups: Vec<(f64, u64)> = by.into_values().collect();
    let n: u64 = groups.iter().map(|g| g.1).sum();
    if n == 0 {
        return (0.0, 0.0, 0.0);
    }
    let mean = groups.iter().map(|g| g.0).sum::<f64>() / n as f64;
    let mut rng = capital_core::lives::sim::Rng(seed);
    let mut means = Vec::with_capacity(reps);
    for _ in 0..reps {
        let (mut s, mut c) = (0.0, 0u64);
        for _ in 0..groups.len() {
            let g = groups[(rng.unit() * groups.len() as f64) as usize % groups.len()];
            s += g.0;
            c += g.1;
        }
        means.push(if c == 0 { 0.0 } else { s / c as f64 });
    }
    means.sort_by(|a, b| a.total_cmp(b));
    (mean, means[(reps as f64 * 0.025) as usize], means[((reps as f64 * 0.975) as usize).min(reps - 1)])
}

/// What the days checked add up to.
#[derive(Default)]
struct Acc {
    /// (horizon, cell) → (cases, gone early, bought or cancelled, bought).
    cells: BTreeMap<(u32, i64), (u64, u64, u64, u64)>,
    /// By horizon, each held-out prediction: item, curves, every house's measure,
    /// gone early, bought.
    preds: BTreeMap<u32, Vec<(ItemId, f64, f64, bool, bool)>>,
    check: LifeCheck,
    checked: std::collections::BTreeSet<i64>,
    seen_ids: std::collections::HashSet<u64>,
}

impl Acc {
    /// At the turn of a day: the lives of two days back have all ended,
    /// against the truth; the held-out day as the gate scores it.
    fn day_done(&mut self, engine: &Engine, market: &MarketKey, truth: &HouseRun, today: i64) -> Result<()> {
        let day = today - 2;
        if day * DAY < T0 || !self.checked.insert(day) {
            return Ok(());
        }
        let lives = engine.db().lives_first_seen(&market.id(), day * DAY, (day + 1) * DAY)?;
        for l in &lives {
            let Some(t) = truth.truth(l.auction_id) else { continue };
            let check = &mut self.check;
            check.lives += 1;
            match l.end {
                LifeEnd::GoneEarly => {
                    check.gone_early += 1;
                    check.early_right += u64::from(matches!(t.end, TrueEnd::Bought | TrueEnd::Cancelled));
                    check.early_cancelled += u64::from(t.end == TrueEnd::Cancelled);
                }
                LifeEnd::GoneLate => {
                    check.gone_late += 1;
                    check.late_expired += u64::from(t.end == TrueEnd::Expired);
                }
                LifeEnd::Withdrawn => {
                    check.withdrawn += 1;
                    check.withdrawn_right += u64::from(t.end == TrueEnd::Cancelled);
                }
                LifeEnd::Cut => check.cut += 1,
                LifeEnd::Open => {}
            }
            let Some(cell) = l.cell() else { continue };
            for h in HORIZONS {
                let Some(y) = l.outcome(h) else { continue };
                let within = |end: &[TrueEnd]| end.contains(&t.end) && t.ended_at - l.first_seen <= i64::from(h) * 3_600;
                let e = self.cells.entry((h, cell.day().code())).or_default();
                e.0 += 1;
                e.1 += u64::from(y);
                e.2 += u64::from(within(&[TrueEnd::Bought, TrueEnd::Cancelled]));
                e.3 += u64::from(within(&[TrueEnd::Bought]));
            }
        }
        // Auctions posted that day no scan saw.
        for t in truth.truth.iter().filter(|t| t.posted_at.div_euclid(DAY) == day) {
            self.check.posted += 1;
            self.check.never_seen += u64::from(!self.seen_ids.contains(&t.id));
        }
        let first: HashMap<u64, Timestamp> = lives.iter().map(|l| (l.auction_id, l.first_seen)).collect();
        for p in engine.life_predictions(market, day)? {
            let (Some(t), Some(seen)) = (truth.truth(p.auction_id), first.get(&p.auction_id)) else { continue };
            let bought = t.end == TrueEnd::Bought && t.ended_at - seen <= i64::from(p.horizon) * 3_600;
            self.preds.entry(p.horizon).or_default().push((p.item_id, p.curves, p.recon, p.gone, bought));
        }
        Ok(())
    }
}

/// Runs the house through the app's pipeline ([module docs](self)). With
/// `db`, in that database file (to measure its growth), else in memory.
pub fn simulate_lives(spec: &HouseSpec, db: Option<&Path>) -> Result<LivesSimReport> {
    let engine = match db {
        Some(p) => Engine::open_with_http(p, Arc::new(MockClient::new()))?,
        None => Engine::in_memory(Arc::new(MockClient::new()))?,
    };
    let market = sim_market();
    let m = market.id();
    // The truth first (the same run again feeds the app).
    let truth = run(spec, &mut |_, _| {});
    let events = own_events(&truth, &m);
    let mut next_event = 0usize;
    let mut acc = Acc::default();
    let mut growth = DbGrowth::default();
    let mut failure: Option<crate::EngineError> = None;
    let mut last_day = T0.div_euclid(DAY);
    run(spec, &mut |at, scan| {
        if failure.is_some() {
            return;
        }
        let mut step = || -> Result<()> {
            let today = at.div_euclid(DAY);
            if today != last_day {
                acc.day_done(&engine, &market, &truth, today)?;
                engine.maintenance(at)?;
                growth.bytes_by_day.push(engine.db().database_bytes()?);
                last_day = today;
            }
            // What the addon reports by now.
            let mut rows = Vec::new();
            while next_event < events.len() && events[next_event].0 <= at {
                rows.push(events[next_event].1.clone());
                next_event += 1;
            }
            if !rows.is_empty() {
                let mut db = engine.db();
                db.upsert_own_auctions(&rows)?;
                if let Some(prev) = db.setting(&crate::refresh::scan_key(&market))?.and_then(|v| v.parse::<Timestamp>().ok()) {
                    crate::lives::track_own(&db, &m, prev)?;
                }
            }
            for a in scan {
                acc.seen_ids.insert(a.id);
            }
            engine.replay_scan(&market, scan.to_vec(), at, at + 300)
        };
        if let Err(e) = step() {
            failure = Some(e);
        }
    });
    if let Some(e) = failure {
        return Err(e);
    }
    let Acc { cells, preds, check, .. } = acc;
    let end = T0 + i64::from(spec.days) * DAY;
    let mut report = LivesSimReport { spec: spec.clone(), scans: truth.scans, listed: truth.listed, new_per_hour: truth.new_per_hour, ..Default::default() };

    // The chances against the truth, by horizon.
    for h in HORIZONS {
        let mine: Vec<&(u64, u64, u64, u64)> = cells.iter().filter(|((hh, _), v)| *hh == h && v.0 >= CHECK_MIN_CASES).map(|(_, v)| v).collect();
        let gaps: Vec<f64> = mine.iter().map(|v| (v.1 as f64 - v.3 as f64) / v.0 as f64).collect();
        let mean = |f: &dyn Fn(&(u64, u64, u64, u64)) -> f64| if mine.is_empty() { 0.0 } else { mine.iter().map(|v| f(v)).sum::<f64>() / mine.len() as f64 };
        let r = Recovery {
            hours: h,
            cells: mine.len(),
            cases: mine.iter().map(|v| v.0).sum(),
            max_gap: gaps.iter().map(|g| g.abs()).fold(0.0, f64::max),
            mean_gap: if gaps.is_empty() { 0.0 } else { gaps.iter().sum::<f64>() / gaps.len() as f64 },
            mean_bought: mean(&|v| v.3 as f64 / v.0 as f64),
            mean_gone: mean(&|v| v.1 as f64 / v.0 as f64),
            cells_over: gaps.iter().filter(|g| g.abs() > CELL_TOLERANCE).count(),
            passes: !gaps.is_empty() && (gaps.iter().sum::<f64>() / gaps.len() as f64).abs() <= RECOVERY_TOLERANCE,
        };
        report.recovery.push(r);
    }
    // Brier with intervals over resampled items.
    for h in HORIZONS {
        let Some(rows) = preds.get(&h) else { continue };
        let y = |b: bool| f64::from(u8::from(b));
        let d: Vec<(ItemId, f64)> = rows.iter().map(|r| (r.0, (r.1 - y(r.3)).powi(2) - (r.2 - y(r.3)).powi(2))).collect();
        let db_: Vec<(ItemId, f64)> = rows.iter().map(|r| (r.0, (r.1 - y(r.4)).powi(2) - (r.2 - y(r.4)).powi(2))).collect();
        let n = rows.len() as f64;
        let (diff, lo, hi) = bootstrap(&d, 1_000, 11 + u64::from(h));
        let (diff_b, lo_b, hi_b) = bootstrap(&db_, 1_000, 29 + u64::from(h));
        report.brier.push(BrierRow {
            hours: h,
            cases: rows.len() as u64,
            curves: rows.iter().map(|r| (r.1 - y(r.3)).powi(2)).sum::<f64>() / n,
            recon: rows.iter().map(|r| (r.2 - y(r.3)).powi(2)).sum::<f64>() / n,
            diff,
            diff_low: lo,
            diff_high: hi,
            curves_bought: rows.iter().map(|r| (r.1 - y(r.4)).powi(2)).sum::<f64>() / n,
            recon_bought: rows.iter().map(|r| (r.2 - y(r.4)).powi(2)).sum::<f64>() / n,
            diff_bought: diff_b,
            diff_bought_low: lo_b,
            diff_bought_high: hi_b,
        });
    }
    report.check = check;
    let state = engine.lives_state(&market, end)?;
    report.state = state.state.clone();
    report.in_use = state.horizons.iter().filter(|h| h.in_use).map(|h| h.hours).collect();
    report.quarters = state.horizons.iter().filter(|h| h.in_use && h.quarters).map(|h| h.hours).collect();
    report.sale_hours = state.sale_hours;
    report.sentences = state.sentences.clone();

    // The player's own auctions.
    let own = engine.db().own_scans(Some(&m), 0)?;
    let mut o = OwnCheck { matching: state.matching.clone(), id_matches: state.id_matches, id_contradictions: state.id_contradictions, ..Default::default() };
    let by_game: HashMap<u64, u64> = truth.player.iter().map(|p| (p.game_id, p.feed_id)).collect();
    for r in &own {
        o.posted += 1;
        if r.trace.scan_id.is_none() {
            continue;
        }
        o.matched += 1;
        o.by_id += u64::from(r.trace.matched.as_deref() == Some("id"));
        let Some(t) = r.auction_id.and_then(|g| by_game.get(&(g as u64))).and_then(|f| truth.truth(*f)) else { continue };
        match r.trace.gone.as_deref() {
            Some("early") => {
                o.gone_early += 1;
                o.early_bought += u64::from(t.end == TrueEnd::Bought);
                o.early_cancelled += u64::from(t.end == TrueEnd::Cancelled);
            }
            Some("late") => {
                o.gone_late += 1;
                o.late_expired += u64::from(t.end == TrueEnd::Expired);
            }
            _ => {}
        }
    }
    for a in engine.away_auctions(end)? {
        o.confirmed += u64::from(a.state == "confirmed");
        o.corrected += u64::from(a.state == "corrected");
    }
    report.own = o;

    // The database's size, and what the lives take of it.
    if let Some(path) = db {
        engine.maintenance(end)?;
        engine.db().vacuum()?;
        let counts = engine.db().life_counts(&m)?;
        growth.bytes = engine.db().database_bytes()?;
        growth.lives = counts.lives;
        growth.curve_rows = counts.curve_rows;
        growth.last_scan_rows = engine.db().last_scan(&market)?.len() as u64;
        drop(engine);
        let copy = path.with_extension("without-lives.sqlite");
        let _ = std::fs::remove_file(&copy);
        std::fs::copy(path, &copy).map_err(|e| crate::EngineError::Io(e.to_string()))?;
        {
            let conn = capital_store::rusqlite::Connection::open(&copy).map_err(capital_store::StoreError::from)?;
            conn.execute_batch("DELETE FROM auction_life; DELETE FROM life_curve; DELETE FROM life_hours; DELETE FROM life_score; VACUUM;").map_err(capital_store::StoreError::from)?;
            let pages: i64 = conn.query_row("PRAGMA page_count", [], |r| r.get(0)).map_err(capital_store::StoreError::from)?;
            let size: i64 = conn.query_row("PRAGMA page_size", [], |r| r.get(0)).map_err(capital_store::StoreError::from)?;
            growth.lives_bytes = growth.bytes - pages * size;
        }
        let _ = std::fs::remove_file(&copy);
        growth.bytes_per_life = if growth.lives > 0 { growth.lives_bytes as f64 / growth.lives as f64 } else { 0.0 };
        report.db = Some(growth);
    }

    // The verdict.
    let c = &report.check;
    // Never an expiry read as gone early; cuts only where the scans broke
    // off (a small book trips the rule against reset documents).
    let lives_right = c.gone_early > 0 && c.early_right == c.gone_early;
    let recovered = report.recovery.iter().all(|r| r.passes);
    let on = report.state == "on";
    let (expect, passes) = if spec.name == "thin" {
        ("lives read right; the gate keeps the chances off".to_string(), lives_right && !on && report.in_use.is_empty())
    } else {
        ("lives read right; chances on average within 5 points of the simulated chance of being bought; the gate turns them on".to_string(), lives_right && recovered && on)
    };
    report.verdict = if passes { "passes".into() } else { "fails".into() };
    report.expect = expect;
    report.passes = passes;
    Ok(report)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A market with plenty of trade, scanned 11 days: the lives are read
    /// right, the chances are within 5 points of the simulated chance of
    /// being bought on average, the gate turns them on where they are
    /// better, and the player's auctions are found by id once the ids
    /// agreed. A simulation: it proves the pipeline, not the real market.
    #[test]
    fn the_pipeline_reads_the_lives_and_the_gate_turns_the_chances_on() {
        let r = simulate_lives(&HouseSpec { items: 60, days: 11, ..HouseSpec::rich(2026_1210) }, None).unwrap();
        let c = &r.check;
        assert!(c.gone_early > 1_000 && c.early_right == c.gone_early, "never an expiry read as gone early: {c:?}");
        // Here many sellers post the same single pieces every hour: a piece
        // bought and answered by another's post within the hour reads as
        // withdrawn (velocity.rs, goods sold one by one), about 1 in 6. On
        // real houses that rule brings the single goods' sales in line with
        // an outside count.
        assert!(c.withdrawn_right as f64 >= 0.8 * c.withdrawn as f64, "{c:?}");
        assert!(c.late_expired as f64 >= 0.8 * c.gone_late as f64, "{c:?}");
        assert_eq!(c.cut, 0);
        for x in &r.recovery {
            assert!(x.cells > 0 && x.passes, "{x:?}");
            assert!(x.mean_gap > -RECOVERY_TOLERANCE, "an upper bound of the sales, but for the last band: {x:?}");
        }
        assert_eq!(r.state, "on", "{:?}", r.sentences);
        assert!(r.in_use.contains(&2), "{:?}", r.in_use);
        for b in r.brier.iter().filter(|b| r.in_use.contains(&b.hours)) {
            // (The measure of every house is close behind: over the items the
            // interval may touch zero, never go past it by much.)
            assert!(b.curves < b.recon && b.diff_high < 0.002, "{b:?}");
        }
        let o = &r.own;
        assert_eq!(o.matching, "id");
        assert!(o.matched as f64 >= 0.9 * o.posted as f64 && o.by_id > 0, "{o:?}");
        assert_eq!(o.early_bought + o.early_cancelled, o.gone_early, "{o:?}");
        assert!(o.confirmed > o.corrected, "{o:?}");
        assert!(r.passes, "{}", r.verdict);
    }

    /// A thin market: few auctions to hold out, the gate keeps the chances
    /// off; the game's ids are not the feed's, the matching stays by price.
    #[test]
    fn a_thin_market_keeps_the_chances_off() {
        let r = simulate_lives(&HouseSpec { days: 11, ..HouseSpec::thin(2026_1210) }, None).unwrap();
        assert!(r.in_use.is_empty() && r.state != "on", "{} {:?}", r.state, r.sentences);
        assert_eq!(r.check.early_right, r.check.gone_early);
        assert_eq!((r.own.matching.as_str(), r.own.id_matches), ("price", 0));
        assert!(r.own.matched > 0, "found by price: {:?}", r.own);
        assert!(r.passes, "{}", r.verdict);
    }
}
