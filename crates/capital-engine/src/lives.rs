//! The lives of a house's auctions from the hourly scans of the official
//! feed ([`capital_core::lives`]), and what they give the player:
//!
//! * every scan that replaces the last one (with the player's own
//!   Battle.net keys) starts the lives of the auctions that appeared and
//!   ends those that went (`track_scan`), at most three hours apart, else
//!   the open lives are cut and tracking starts afresh;
//! * the player's own auctions are found in the scans (`track_own`): by
//!   the game's id once five of them carried the same number in the game
//!   and in a scan with the same item, units and price and none carried
//!   another (gate a, checked in the product: it cannot be checked
//!   without a game client), by item, units, price and time until then
//!   ("matched by price"). When one goes, early or late, the record keeps
//!   a provisional outcome ("gone between 13:00 and 14:00 while you were
//!   away: probably sold") that the addon's own record later confirms or
//!   corrects. It never enters the scores of the record;
//! * once a day (`Engine::lives_gate_if_due`) the auctions of a day two
//!   days back, never seen by the fit, are predicted by the chances from
//!   real auctions of the days before and by the reconstruction from the
//!   hourly lowest price, and scored (Brier, "gone early within the
//!   length"). The chances are used for a length only while they score
//!   better over the last 30 days, beyond the noise of the comparison, on
//!   200 auctions or more, and go back to the reconstruction after two
//!   worse weeks (gate b); the hours of the day the auctions went in
//!   replace the hours of the listings under the same test. The numbers
//!   are kept in `calibration`, and Settings › Data says why they are on or
//!   off (`Engine::lives_state`). Seven days of scans come before the first
//!   test (four days to fit on, the day scored, the day its auctions take
//!   to end).
//!
//! A "gone early" is bought or cancelled: but for the cancellations the
//! sales inference already sees (a cheaper auction standing all along, the
//! same units back cheaper: "withdrawn"), the curves count a house's
//! cancellations as sales, which no public data can tell apart (an upper
//! bound by that share); on the player's own auctions the share is seen and
//! shown. An auction bought before the first scan saw it is never seen, and
//! a sale in a listing's last band reads as an expiry (lower bounds by
//! those). Nothing here leaves the computer, and no seller is ever part of
//! it.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::liquidity::sales::OddsInUse;
use capital_core::liquidity::{rhythm_over_with, sell_chance, FrontCurve, RHYTHM};
use capital_core::lives::{
    gate, hour_of, sale_rhythm, step, AuctionLife, Cell, DayScore, IdCheck, IdEvidence, LifeCurves, LifeEnd, LivesGate, BREAK_SECS, FIT_DAYS, GATE_MIN_CASES, GATE_WINDOW_DAYS,
    HORIZONS, ID_MATCHES_NEEDED, RAW_DAYS,
};
use capital_core::market::MarketKey;
use capital_core::record::Outcome;
use capital_core::velocity::RawAuction;
use capital_core::{ItemId, Timestamp, DAY};
use capital_store::{OwnScan, ScanTrace, Store};

use crate::analysis::tr;
use crate::{Engine, Result};

/// Setting: the check of the game's ids against the feed's (gate a).
const IDS_KEY: &str = "lives.ids";
/// Settings: when the gate last ran, the last day scored, and the chances
/// in use with the gate's verdict, by house.
const GATE_STAMP: &str = "lives.gate.at";
const SCORED_KEY: &str = "lives.scored";
const USABLE_KEY: &str = "lives.usable";
/// The gate runs at most this often.
const GATE_EVERY: i64 = 20 * 3_600;
/// Days of scans before the first day can be scored: the fit's days, the
/// day scored and the day it takes its auctions to end.
pub const DAYS_NEEDED: u32 = (FIT_DAYS + 3) as u32;
/// The player's auctions are looked for in the scans this long after they
/// were posted.
const OWN_WINDOW: i64 = 3 * DAY;
/// A provisional outcome is listed this long.
const AWAY_DAYS: i64 = 7;

/// The chances from real auctions as the gate last left them.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
struct Usable {
    at: Timestamp,
    gate: LivesGate,
    /// (horizon, cell, cases, gone), by quarter of the day.
    rows: Vec<(u32, i64, u64, u64)>,
    rhythm: Option<Vec<f64>>,
}

/// What a lot's chance of selling may use of the house's auctions.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct LivesOdds {
    pub gate: LivesGate,
    pub curves: LifeCurves,
    pub rhythm: Option<[f64; 24]>,
}

impl LivesOdds {
    /// The chance of a lot listed for `hours` at hour `at`, given the
    /// reconstruction's `prior`: the curves' where that length is in use.
    /// With the cases of its cell, when the curves gave it.
    pub fn chance(&self, hours: u32, cell: Cell, prior: f64) -> (f64, Option<u64>) {
        match self.gate.horizon(hours).filter(|h| h.in_use) {
            Some(h) => {
                let (p, n) = self.curves.chance(hours, cell, prior, h.quarters);
                (p, Some(n))
            }
            None => (prior, None),
        }
    }
}

/// The state of the lives of a house, for Settings › Data.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct LivesState {
    pub market: String,
    /// A scan of the house was compared with the one before in the last
    /// three hours.
    pub tracking: bool,
    pub last_scan: Option<Timestamp>,
    /// Days with scans compared, and those it takes before the first test.
    pub days: u32,
    pub days_needed: u32,
    /// Raw lives kept (7 days), those still open, rows of the curves (30
    /// days), and the size of the whole database file.
    pub lives: u64,
    pub open: u64,
    pub curve_rows: u64,
    pub database_bytes: i64,
    /// Gate a: `id` or `price`; the own auctions whose ids agreed and those
    /// that did not; how many must agree.
    pub matching: String,
    pub id_matches: u32,
    pub id_contradictions: u32,
    pub id_needed: u32,
    /// Gate b: `no_scans`, `collecting`, `few`, `worse`, `on`, `reverted`.
    pub state: String,
    pub horizons: Vec<capital_core::lives::HorizonGate>,
    /// The hours of sale measured on the house are used.
    pub sale_hours: bool,
    pub measured_at: Option<Timestamp>,
    /// The player's own auctions the scans saw gone early whose end the
    /// addon recorded, and those he had cancelled.
    pub own_gone_early: u32,
    pub own_cancelled: u32,
    /// The lines of Settings › Data, in the app's language.
    pub sentences: Vec<String>,
}

/// One of the player's auctions the scans saw go.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AwayAuction {
    pub character: String,
    pub market: String,
    pub item_id: ItemId,
    pub name: String,
    pub quantity: u64,
    pub unit_price: i64,
    pub posted_at: Timestamp,
    /// `early` (bought or cancelled: probably sold while the player was
    /// away), `withdrawn` (a cheaper one stood, or it came back lower:
    /// probably cancelled) or `late` (most likely expired).
    pub gone: String,
    /// The last scan it was there and the first it was missing from.
    pub gone_after: Timestamp,
    pub gone_by: Timestamp,
    /// `id` or `price`.
    pub matched: String,
    /// No session of the character covered those hours.
    pub away: bool,
    /// `provisional` (the addon has not said yet), `confirmed`,
    /// `corrected`.
    pub state: String,
    /// What the addon recorded: `sold`, `expired`, `cancelled`.
    pub outcome: Option<String>,
    pub text: String,
}

/// A held-out auction predicted at one horizon.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct LifePrediction {
    pub auction_id: u64,
    pub item_id: ItemId,
    pub horizon: u32,
    pub gone: bool,
    pub curves: f64,
    pub curves_quarter: f64,
    pub recon: f64,
    pub recon_hours: f64,
}

fn ids_check(db: &Store) -> Result<IdCheck> {
    Ok(db.setting(IDS_KEY)?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default())
}

/// Follows the lives of a house's auctions from the scan taken at `at`
/// against the one before (`prev`, taken at `prev_at`), when the two can be
/// compared (`comparable`: not partial, not a reset); cuts the open lives
/// otherwise. `day_sales`: the items' sales a day the app has now. The
/// caller keeps the scan as the last one, then looks for the player's
/// auctions ([`track_own`]).
pub(crate) fn track_scan(db: &mut Store, market: &MarketKey, prev: &[RawAuction], prev_at: Option<Timestamp>, raw: &[RawAuction], at: Timestamp, comparable: bool, day_sales: &HashMap<ItemId, f64>) -> Result<()> {
    let m = market.id();
    if prev_at == Some(at) {
        return Ok(());
    }
    match prev_at {
        Some(p) if comparable && at > p && at - p <= BREAK_SECS && !prev.is_empty() => {
            db.record_life_step(&m, &step(prev, p, raw, at, day_sales), p, at)?;
        }
        Some(p) => {
            db.cut_lives(&m, p)?;
        }
        None => {}
    }
    Ok(())
}

/// Finds the player's auctions of a house in its lives ([module
/// docs](self)): checks the game's ids against the feed's, matches by id
/// or by price, and keeps what the scans saw of each. `at`: the house's
/// latest scan.
pub(crate) fn track_own(db: &Store, market: &str, at: Timestamp) -> Result<()> {
    let rows = db.own_scans(Some(market), at - OWN_WINDOW)?;
    if rows.is_empty() {
        return Ok(());
    }
    // Gate a: an own auction found under its game id with the same item,
    // units and price; each auction counted once.
    let mut check = ids_check(db)?;
    let before = check;
    for r in rows.iter().filter(|r| r.id_check.is_none() && r.posted_at <= at + 600) {
        let Some(aid) = r.auction_id.filter(|a| *a > 0).map(|a| a as u64) else { continue };
        let feed = match db.life(market, aid)? {
            Some(l) if l.first_seen + 600 >= r.posted_at => Some((l.item_id, l.quantity, l.unit_price)),
            _ => db.last_scan_entry(market, aid)?.filter(|_| at + 600 >= r.posted_at).map(|a| (a.item_id, a.quantity, a.unit_price)),
        };
        let Some(feed) = feed else { continue };
        let e = capital_core::lives::id_evidence(r.item_id, r.quantity, r.unit_price, feed);
        if e != IdEvidence::Unsure {
            db.set_own_id_check(&r.id, if e == IdEvidence::Match { 1 } else { -1 })?;
            check.add(e);
        }
    }
    if check != before {
        db.set_setting(IDS_KEY, &serde_json::to_string(&check).unwrap_or_default())?;
    }
    let by_id = check.by_id();
    let open: Vec<&OwnScan> = rows.iter().filter(|r| r.outcome.is_none() && r.trace.gone.is_none() && r.posted_at <= at + 600).collect();
    // Matched by price: the first life after the post with the same item,
    // units and price that no other of the player's auctions took.
    let mut claimed: HashSet<u64> = rows.iter().filter_map(|r| r.trace.scan_id).collect();
    let need: Vec<&&OwnScan> = open.iter().filter(|r| r.trace.scan_id.is_none() && !(by_id && r.auction_id.is_some_and(|a| a > 0)) && at - r.posted_at <= DAY + BREAK_SECS).collect();
    let mut found: HashMap<String, u64> = HashMap::new();
    if !need.is_empty() {
        let items: Vec<ItemId> = need.iter().map(|r| r.item_id).collect();
        let since = need.iter().map(|r| r.posted_at).min().unwrap_or(at) - 600;
        let lives = db.lives_of_items(market, &items, since)?;
        for r in need {
            if let Some(l) = capital_core::lives::match_by_price(&lives, r.item_id, r.quantity, r.unit_price, r.posted_at, &claimed) {
                claimed.insert(l.auction_id);
                found.insert(r.id.clone(), l.auction_id);
            }
        }
    }
    for r in open {
        let (sid, how) = match (by_id, r.auction_id.filter(|a| *a > 0), r.trace.scan_id, found.get(&r.id)) {
            (true, Some(a), _, _) => (a as u64, "id"),
            (_, _, Some(s), _) => (s, r.trace.matched.as_deref().unwrap_or("price")),
            (_, _, None, Some(s)) => (*s, "price"),
            _ => continue,
        };
        let mut t = ScanTrace { scan_id: Some(sid), matched: Some(how.to_string()), ..r.trace.clone() };
        match db.life(market, sid)? {
            Some(l) if matches!(l.end, LifeEnd::GoneEarly | LifeEnd::GoneLate | LifeEnd::Withdrawn) => {
                t.gone = Some(
                    match l.end {
                        LifeEnd::GoneEarly => "early",
                        LifeEnd::Withdrawn => "withdrawn",
                        _ => "late",
                    }
                    .into(),
                );
                t.after = Some(l.last_seen);
                t.gone_at = l.ended_at;
                t.left = Some(l.left);
                t.seen = Some(t.seen.unwrap_or(l.last_seen).max(l.last_seen));
            }
            Some(l) if l.end == LifeEnd::Open => {
                t.seen = Some(at);
                t.left = db.last_scan_entry(market, sid)?.map(|a| a.quantity).or(Some(l.left));
            }
            Some(_) => {}
            None => {
                if let Some(a) = db.last_scan_entry(market, sid)? {
                    t.seen = Some(at);
                    t.left = Some(a.quantity);
                }
            }
        }
        if t != r.trace {
            db.set_own_scan(&r.id, &t)?;
        }
    }
    Ok(())
}

/// `0,173` or `0.173`.
fn score(v: f64, it: bool) -> String {
    let s = format!("{v:.3}");
    if it { s.replace('.', ",") } else { s }
}

/// A count with its thousands grouped as each language writes them.
fn count(n: u64, it: bool) -> String {
    let digits = n.to_string();
    let mut out = String::new();
    for (i, ch) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i) % 3 == 0 {
            out.push(if it { '.' } else { ',' });
        }
        out.push(ch);
    }
    out
}

/// `24 h`, `8 e 24 h`, `2, 8 and 24 h`.
fn lengths(hours: &[u32], it: bool) -> String {
    let v: Vec<String> = hours.iter().map(|h| h.to_string()).collect();
    let and = if it { "e" } else { "and" };
    match v.len() {
        0 => String::new(),
        1 => format!("{} h", v[0]),
        n => format!("{} {and} {} h", v[..n - 1].join(", "), v[n - 1]),
    }
}

/// `13:17`, UTC.
fn clock(at: Timestamp) -> String {
    format!("{:02}:{:02}", at.rem_euclid(DAY) / 3_600, at.rem_euclid(3_600) / 60)
}

impl Engine {
    /// A scan of the official feed the caller already has: what a refresh
    /// with the Blizzard source does with it (sales, lives, snapshot), then
    /// the house's liquidity and the daily gate of the lives. For the
    /// simulator and tests: the app's own refreshes download it.
    pub fn replay_scan(&self, market: &MarketKey, raw: Vec<RawAuction>, taken_at: Timestamp, now: Timestamp) -> Result<()> {
        let listings: Vec<capital_core::auctions::Listing> = raw
            .iter()
            .filter(|a| a.unit_price > 0)
            .map(|a| capital_core::auctions::Listing { item_id: a.item_id, variant: a.variant.clone(), quantity: a.quantity, unit_buyout: a.unit_price })
            .collect();
        let snapshot = capital_core::auctions::MarketSnapshot { market: market.clone(), source: capital_core::auctions::SourceKind::Blizzard, taken_at, quotes: capital_core::auctions::aggregate(&listings) };
        let fetched = capital_sources::FetchedMarket { snapshot, items: Vec::new(), raw: Some(raw), validators: Vec::new(), suffixes: Vec::new() };
        self.ingest_fetch(market, fetched, now)?;
        self.update_front_stats(market, now)?;
        self.lives_gate_if_due(market, now)?;
        Ok(())
    }

    /// Scores the days not scored yet and works the gate out again, at most
    /// every 20 hours (after a refresh). Returns whether it ran.
    pub fn lives_gate_if_due(&self, market: &MarketKey, now: Timestamp) -> Result<bool> {
        let m = market.id();
        let stamp = format!("{GATE_STAMP}:{m}");
        {
            let db = self.db();
            if db.setting(&stamp)?.and_then(|v| v.parse::<i64>().ok()).is_some_and(|at| now - at < GATE_EVERY && at <= now) {
                return Ok(false);
            }
        }
        self.lives_gate(market, now)?;
        self.db().set_setting(&stamp, &now.to_string())?;
        Ok(true)
    }

    /// The gate now ([module docs](self)): the days that can be scored,
    /// the verdict over the window, the chances in use.
    pub fn lives_gate(&self, market: &MarketKey, now: Timestamp) -> Result<Option<LivesGate>> {
        let m = market.id();
        let today = now.div_euclid(DAY);
        let (counts, scored) = {
            let db = self.db();
            (db.life_counts(&m)?, db.setting(&format!("{SCORED_KEY}:{m}"))?.and_then(|v| v.parse::<i64>().ok()))
        };
        let Some(first) = counts.first_day else { return Ok(None) };
        let from = (first + FIT_DAYS).max(scored.map_or(i64::MIN, |d| d + 1)).max(today - RAW_DAYS + 1);
        for day in from..=today - 2 {
            let preds = self.life_predictions(market, day)?;
            let mut sums: BTreeMap<u32, DayScore> = BTreeMap::new();
            for p in &preds {
                let y = f64::from(u8::from(p.gone));
                let s = sums.entry(p.horizon).or_insert(DayScore { day, horizon: p.horizon, ..Default::default() });
                s.cases += 1;
                s.curves += (p.curves - y).powi(2);
                s.curves_quarter += (p.curves_quarter - y).powi(2);
                s.recon += (p.recon - y).powi(2);
                s.recon_hours += (p.recon_hours - y).powi(2);
                s.diff_sq += ((p.curves - y).powi(2) - (p.recon - y).powi(2)).powi(2);
                s.hours_diff_sq += ((p.recon_hours - y).powi(2) - (p.recon - y).powi(2)).powi(2);
            }
            let mut db = self.db();
            let rows: Vec<DayScore> = sums.into_values().collect();
            db.put_life_scores(&m, &rows)?;
            db.set_setting(&format!("{SCORED_KEY}:{m}"), &day.to_string())?;
        }
        let mut db = self.db();
        let scores = db.life_scores(&m, today - GATE_WINDOW_DAYS)?;
        if scores.is_empty() {
            return Ok(None);
        }
        let g = gate(&scores, today);
        // The chances in use: every day's counts of the window, the days
        // scored included (they were held out of the test, not of the use).
        let curves = LifeCurves::from_rows(&db.life_curve_rows(&m, today - GATE_WINDOW_DAYS, today + 1)?);
        let rhythm = sale_rhythm(&db.life_hour_rows(&m, today - GATE_WINDOW_DAYS, today + 1)?);
        let usable = Usable {
            at: now,
            gate: g.clone(),
            rows: curves.to_rows().into_iter().map(|r| (r.horizon, r.cell.code(), r.cases, r.gone)).collect(),
            rhythm: rhythm.map(|r| r.to_vec()),
        };
        db.set_setting(&format!("{USABLE_KEY}:{m}"), &serde_json::to_string(&usable).unwrap_or_default())?;
        let mut rows: Vec<(String, f64, i64)> = Vec::new();
        for h in &g.horizons {
            let key = format!("lives:{m}:{}", h.hours);
            rows.push((format!("{key}:curves"), h.curves_used(), h.cases as i64));
            rows.push((format!("{key}:recon"), h.recon, h.cases as i64));
            rows.push((format!("{key}:in_use"), f64::from(u8::from(h.in_use)), h.cases as i64));
        }
        rows.push((format!("lives:{m}:sale_hours"), f64::from(u8::from(g.sale_hours)), g.cases() as i64));
        db.put_calibrations(&rows, now, Some("chance of being gone early from real auctions against the reconstruction from the lowest price, Brier on auctions held out of the fit"))?;
        Ok(Some(g))
    }

    /// The auctions of a house first seen on `day`, each predicted at every
    /// horizon it is known for by the chances of the days before it (never
    /// itself) and by the reconstruction from the lowest price. Empty until
    /// [`FIT_DAYS`] days of lives come before it.
    pub fn life_predictions(&self, market: &MarketKey, day: i64) -> Result<Vec<LifePrediction>> {
        let m = market.id();
        let (rows, hours, lives) = {
            let db = self.db();
            let hours = db.life_hour_rows(&m, day - GATE_WINDOW_DAYS, day)?;
            (db.life_curve_rows(&m, day - GATE_WINDOW_DAYS, day)?, hours, db.lives_first_seen(&m, day * DAY, (day + 1) * DAY)?)
        };
        let fit_days: HashSet<i64> = hours.iter().map(|r| r.day).collect();
        if (fit_days.len() as i64) < FIT_DAYS || lives.is_empty() {
            return Ok(Vec::new());
        }
        let curves = LifeCurves::from_rows(&rows);
        let measured = sale_rhythm(&hours);
        let mut fronts: HashMap<ItemId, FrontCurve> = HashMap::new();
        let mut out = Vec::new();
        for l in &lives {
            let Some(cell) = l.cell() else { continue };
            if let std::collections::hash_map::Entry::Vacant(e) = fronts.entry(l.item_id) {
                e.insert(self.front_curve(market, l.item_id)?);
            }
            let front = &fronts[&l.item_id];
            for h in HORIZONS {
                let Some(y) = l.outcome(h) else { continue };
                let recon = recon_chance(l, h, front, &RHYTHM);
                let recon_hours = measured.as_ref().map_or(recon, |r| recon_chance(l, h, front, r));
                out.push(LifePrediction {
                    auction_id: l.auction_id,
                    item_id: l.item_id,
                    horizon: h,
                    gone: y,
                    curves: curves.chance(h, cell, recon, false).0,
                    curves_quarter: curves.chance(h, cell, recon, true).0,
                    recon,
                    recon_hours,
                });
            }
        }
        Ok(out)
    }

    /// The chances of the house's auctions a lot may use: `None` while the
    /// gate keeps every length and the hours of sale off.
    pub(crate) fn lives_odds(&self, market: &MarketKey) -> Result<Option<LivesOdds>> {
        let Some(u) = self.db().setting(&format!("{USABLE_KEY}:{}", market.id()))?.and_then(|v| serde_json::from_str::<Usable>(&v).ok()) else { return Ok(None) };
        if !u.gate.any_in_use() && !u.gate.sale_hours {
            return Ok(None);
        }
        let rows: Vec<capital_core::lives::CurveRow> = u.rows.iter().map(|(h, c, n, k)| capital_core::lives::CurveRow { day: 0, horizon: *h, cell: Cell::from_code(*c), cases: *n, gone: *k }).collect();
        let rhythm = u.rhythm.filter(|_| u.gate.sale_hours).and_then(|v| <[f64; 24]>::try_from(v.as_slice()).ok());
        Ok(Some(LivesOdds { gate: u.gate, curves: LifeCurves::from_rows(&rows), rhythm }))
    }

    /// The lives of a house in Settings › Data: what is kept, the two gates
    /// and why the chances from real auctions are on or off.
    pub fn lives_state(&self, market: &MarketKey, now: Timestamp) -> Result<LivesState> {
        let settings = self.settings()?;
        let t = |a: &str, b: &str| tr(&settings, a, b);
        let m = market.id();
        // Where the chance of selling comes from without the lives (the
        // house's daily test of it).
        let odds = self.sales_odds(market)?;
        let (from_it, from_en, from_short_it, from_short_en) = match odds.as_ref().map(|o| o.in_use) {
            Some(OddsInUse::Sales) => ("dalle vendite orarie di questa casa", "from this house's hourly sales", "dalle vendite orarie di questa casa", "from this house's hourly sales"),
            Some(OddsInUse::Base) => ("dalla media di questa casa per durata", "from this house's average by length", "dalla media di questa casa per durata", "from this house's average by length"),
            _ => ("dal prezzo minimo ora per ora", "from the hourly lowest price", "dal prezzo minimo", "from the lowest price"),
        };
        let db = self.db();
        let counts = db.life_counts(&m)?;
        let last_scan = db.setting(&crate::refresh::scan_key(market))?.and_then(|v| v.parse::<i64>().ok());
        let ids = ids_check(&db)?;
        let usable = db.setting(&format!("{USABLE_KEY}:{m}"))?.and_then(|v| serde_json::from_str::<Usable>(&v).ok());
        let own = db.own_scans(Some(&m), now - GATE_WINDOW_DAYS * DAY)?;
        let bytes = db.database_bytes()?;
        drop(db);
        let early: Vec<&OwnScan> = own.iter().filter(|r| r.trace.gone.as_deref() == Some("early") && r.outcome.is_some()).collect();
        let cancelled = early.iter().filter(|r| r.outcome == Some(Outcome::Cancelled)).count() as u32;
        let gate = usable.as_ref().map(|u| u.gate.clone()).unwrap_or_default();
        let state = if usable.is_none() && counts.days == 0 && counts.lives == 0 {
            "no_scans"
        } else if usable.is_none() {
            "collecting"
        } else if gate.any_in_use() {
            "on"
        } else if gate.horizons.iter().any(|h| h.state() == "reverted") {
            "reverted"
        } else if gate.horizons.iter().any(|h| h.state() == "not_used") && !gate.horizons.iter().any(|h| h.state() == "worse") {
            "not_used"
        } else if gate.horizons.iter().all(|h| h.cases < GATE_MIN_CASES) {
            "few"
        } else {
            "worse"
        };
        let mut sentences = Vec::new();
        let pooled = |hs: &[&capital_core::lives::HorizonGate]| {
            let n: u64 = hs.iter().map(|h| h.cases).sum();
            let w = |f: fn(&capital_core::lives::HorizonGate) -> f64| if n == 0 { 0.0 } else { hs.iter().map(|h| f(h) * h.cases as f64).sum::<f64>() / n as f64 };
            (w(|h| h.curves_used()), w(|h| h.recon), n)
        };
        sentences.push(match state {
            // A scan already came: the lives start with the next one.
            "no_scans" if last_scan.is_some() => t(
                &format!("Vite delle aste: la prima scansione è arrivata alle {} UTC; le vite partono dal confronto con la prossima, di solito entro un'ora.", clock(last_scan.unwrap_or(0))),
                &format!("Auction lives: the first scan came at {} UTC; the lives start from the comparison with the next one, usually within the hour.", clock(last_scan.unwrap_or(0))),
            ),
            "no_scans" => t(
                "Vite delle aste: nessuna scansione oraria ancora. Partono con le tue chiavi Battle.net, al prossimo aggiornamento dei prezzi.",
                "Auction lives: no hourly scan yet. They start with your Battle.net keys, at the next price update.",
            ),
            "collecting" => t(
                &format!("Vite delle aste: {} giorni di scansioni su {DAYS_NEEDED}. Finché non bastano, la probabilità di vendita viene {from_it}.", counts.days.min(DAYS_NEEDED)),
                &format!("Auction lives: {} days of scans of {DAYS_NEEDED}. Until there are enough, the chance of selling comes {from_en}.", counts.days.min(DAYS_NEEDED)),
            ),
            "few" => t(
                &format!("Vite delle aste: ancora poche aste tenute da parte per la prova ({}; ne servono {GATE_MIN_CASES} per durata). La probabilità di vendita resta quella {from_short_it}.", count(gate.cases(), true)),
                &format!("Auction lives: still few auctions held out for the test ({}; it takes {GATE_MIN_CASES} per length). The chance of selling stays the one {from_short_en}.", count(gate.cases(), false)),
            ),
            "reverted" => t(
                "Vite delle aste: per due settimane hanno fatto peggio della ricostruzione dal prezzo minimo; si torna alla ricostruzione.",
                "Auction lives: for two weeks they did worse than the reconstruction from the lowest price; back to the reconstruction.",
            ),
            "not_used" => t(&format!("Vite delle aste: la probabilità di vendita resta quella {from_short_it}."), &format!("Auction lives: the chance of selling stays the one {from_short_en}.")),
            "on" => {
                let on: Vec<&capital_core::lives::HorizonGate> = gate.horizons.iter().filter(|h| h.in_use).collect();
                let hours: Vec<u32> = on.iter().map(|h| h.hours).collect();
                let (c, r, n) = pooled(&on);
                t(
                    &format!(
                        "Vite delle aste: la probabilità di vendita a {} viene dalle aste di questa casa: sulle aste tenute da parte fa meglio della ricostruzione dal prezzo minimo (Brier {} contro {} su {} aste).",
                        lengths(&hours, true),
                        score(c, true),
                        score(r, true),
                        count(n, true)
                    ),
                    &format!(
                        "Auction lives: the chance of selling at {} comes from this house's auctions: on auctions held out it beats the reconstruction from the lowest price (Brier {} against {} on {} auctions).",
                        lengths(&hours, false),
                        score(c, false),
                        score(r, false),
                        count(n, false)
                    ),
                )
            }
            _ => {
                let judged: Vec<&capital_core::lives::HorizonGate> = gate.horizons.iter().filter(|h| h.cases >= GATE_MIN_CASES).collect();
                let (c, r, n) = pooled(&judged);
                t(
                    &format!(
                        "Vite delle aste: sulle aste tenute da parte non fanno meglio della ricostruzione dal prezzo minimo (Brier {} contro {} su {} aste): restano spente.",
                        score(c, true),
                        score(r, true),
                        count(n, true)
                    ),
                    &format!(
                        "Auction lives: on auctions held out they do not beat the reconstruction from the lowest price (Brier {} against {} on {} auctions): they stay off.",
                        score(c, false),
                        score(r, false),
                        count(n, false)
                    ),
                )
            }
        });
        // Lengths that beat the reconstruction but are never used.
        let not_used: Vec<u32> = gate.horizons.iter().filter(|h| h.state() == "not_used").map(|h| h.hours).collect();
        if !not_used.is_empty() {
            sentences.push(t(
                &format!("A {} fanno meglio della ricostruzione sulle aste tenute da parte, ma non si usano: dopo le prime ore un'asta annullata da un altro giocatore non si distingue da una venduta.", lengths(&not_used, true)),
                &format!("At {} they beat the reconstruction on auctions held out, but are not used: after the first hours an auction another player cancelled cannot be told from one sold.", lengths(&not_used, false)),
            ));
        }
        sentences.push(if ids.by_id() {
            t(
                &format!("Le tue aste nelle scansioni: abbinate per identificativo (lo stesso numero nel gioco e nella scansione su {} aste, nessuna contraria).", ids.matches),
                &format!("Your auctions in the scans: matched by id (the same number in the game and in the scan on {} auctions, none against).", ids.matches),
            )
        } else if ids.contradictions > 0 {
            t(
                &format!("Le tue aste nelle scansioni: abbinate per prezzo. {} tue aste avevano nella scansione un numero diverso da quello del gioco: l'abbinamento per identificativo resta spento.", ids.contradictions),
                &format!("Your auctions in the scans: matched by price. {} of your auctions carried another number in the scan than in the game: matching by id stays off.", ids.contradictions),
            )
        } else {
            t(
                &format!("Le tue aste nelle scansioni: abbinate per prezzo (oggetto, quantità, prezzo e ora). L'abbinamento per identificativo parte quando {ID_MATCHES_NEEDED} tue aste avranno lo stesso numero nel gioco e nella scansione: finora {}.", ids.matches),
                &format!("Your auctions in the scans: matched by price (item, quantity, price and time). Matching by id starts once {ID_MATCHES_NEEDED} of your auctions carry the same number in the game and in the scan: {} so far.", ids.matches),
            )
        });
        if !early.is_empty() {
            sentences.push(t(
                &format!("Delle tue aste sparite prima del tempo, {cancelled} su {} le avevi annullate tu: «sparita prima» conta anche gli annulli. Per le aste degli altri non si può sapere.", early.len()),
                &format!("Of your auctions gone before their time, you had cancelled {cancelled} of {}: \"gone early\" counts cancellations too. For other players' auctions it cannot be known.", early.len()),
            ));
        }
        if usable.is_some() && gate.horizons.iter().any(|h| h.cases >= GATE_MIN_CASES) {
            sentences.push(if gate.sale_hours {
                t(
                    "Ore di vendita: misurate sulle aste di questa casa (fanno meglio delle ore delle inserzioni sulle aste tenute da parte).",
                    "Hours of sale: measured on this house's auctions (they beat the hours of the listings on auctions held out).",
                )
            } else {
                t("Ore di vendita: quelle delle inserzioni; le ore misurate sulle aste non fanno meglio.", "Hours of sale: those of the listings; the hours measured on the auctions do not do better.")
            });
        }
        // Where the chance of selling comes from, and why (the house's daily
        // test against the rule and the base rate).
        sentences.push(crate::liquidity::odds_sentence(odds.as_ref(), &settings));
        // The 7-day forecast's own check, beside the forecasts' block.
        sentences.push(crate::calibrate::pull_sentence(self.pull_gate(market)?.as_ref(), &settings));
        Ok(LivesState {
            market: m,
            tracking: last_scan.is_some_and(|s| now - s <= BREAK_SECS) && counts.lives > 0,
            last_scan,
            days: counts.days,
            days_needed: DAYS_NEEDED,
            lives: counts.lives,
            open: counts.open,
            curve_rows: counts.curve_rows,
            database_bytes: bytes,
            matching: if ids.by_id() { "id" } else { "price" }.into(),
            id_matches: ids.matches,
            id_contradictions: ids.contradictions,
            id_needed: ID_MATCHES_NEEDED,
            state: state.into(),
            horizons: gate.horizons.clone(),
            sale_hours: gate.sale_hours,
            measured_at: usable.map(|u| u.at),
            own_gone_early: early.len() as u32,
            own_cancelled: cancelled,
            sentences,
        })
    }

    /// The player's auctions the hourly scans saw go in the last seven
    /// days, newest first: gone early (probably sold, while he was away) or
    /// late (probably expired), provisional until the addon's own record
    /// confirms or corrects it.
    pub fn away_auctions(&self, now: Timestamp) -> Result<Vec<AwayAuction>> {
        let settings = self.settings()?;
        let it = settings.language != "en";
        let db = self.db();
        let rows = db.own_scans(None, now - AWAY_DAYS * DAY - OWN_WINDOW)?;
        let characters = db.characters()?;
        let play = db.play_days(now.div_euclid(DAY) - AWAY_DAYS - 4)?;
        let mut out = Vec::new();
        for r in rows.iter().filter(|r| r.trace.gone.is_some()) {
            let (Some(after), Some(by)) = (r.trace.after, r.trace.gone_at) else { continue };
            if now - by > AWAY_DAYS * DAY {
                continue;
            }
            let early = r.trace.gone.as_deref() == Some("early");
            let withdrawn = r.trace.gone.as_deref() == Some("withdrawn");
            let matched = r.trace.matched.clone().unwrap_or_else(|| "price".into());
            // In game in those hours: the character's days of play.
            let in_game = (after..=by).step_by(3_600).any(|t| play.iter().any(|d| d.character_id == r.character_id && d.day == t.div_euclid(DAY) && d.hours & (1 << hour_of(t)) != 0));
            let away = !in_game;
            let name = db.item(r.item_id)?.map(|i| i.name).filter(|n| !n.is_empty()).unwrap_or_else(|| format!("Item #{}", r.item_id));
            let character = characters.iter().find(|c| c.id == r.character_id).map(|c| c.name.clone()).unwrap_or_else(|| r.character_id.clone());
            let (state, outcome) = match r.outcome {
                None => ("provisional", None),
                Some(o) => {
                    let agrees = if early {
                        o == Outcome::Sold
                    } else if withdrawn {
                        o == Outcome::Cancelled
                    } else {
                        o == Outcome::Expired
                    };
                    (if agrees { "confirmed" } else { "corrected" }, Some(o.as_str().to_string()))
                }
            };
            let how_it = if matched == "id" { "abbinata per identificativo" } else { "abbinata per prezzo" };
            let how_en = if matched == "id" { "matched by id" } else { "matched by price" };
            let (a, b) = (clock(after), clock(by));
            let head = match (early, away, it) {
                _ if withdrawn && it => format!("Sparita tra le {a} e le {b} UTC mentre una più economica restava in vendita, o rimessa più in basso: probabilmente annullata (dalle scansioni orarie, {how_it})."),
                _ if withdrawn => format!("Gone between {a} and {b} UTC while a cheaper one stayed on sale, or posted again lower: probably cancelled (from the hourly scans, {how_en})."),
                (true, true, true) => format!("Sparita tra le {a} e le {b} UTC mentre eri via: probabilmente venduta (dalle scansioni orarie, {how_it})."),
                (true, true, false) => format!("Gone between {a} and {b} UTC while you were away: probably sold (from the hourly scans, {how_en})."),
                (true, false, true) => format!("Sparita tra le {a} e le {b} UTC: comprata o annullata (dalle scansioni orarie, {how_it})."),
                (true, false, false) => format!("Gone between {a} and {b} UTC: bought or cancelled (from the hourly scans, {how_en})."),
                (false, _, true) => format!("Sparita nelle sue ultime ore, tra le {a} e le {b} UTC: probabilmente scaduta (dalle scansioni orarie, {how_it})."),
                (false, _, false) => format!("Gone in its last hours, between {a} and {b} UTC: probably expired (from the hourly scans, {how_en})."),
            };
            let tail = match (state, r.outcome, it) {
                ("confirmed", Some(Outcome::Sold), true) => " Confermata dal tuo registro: venduta.",
                ("confirmed", Some(Outcome::Sold), false) => " Confirmed by your record: sold.",
                ("confirmed", Some(Outcome::Cancelled), true) => " Confermata dal tuo registro: annullata.",
                ("confirmed", Some(Outcome::Cancelled), false) => " Confirmed by your record: cancelled.",
                ("confirmed", _, true) => " Confermata dal tuo registro: scaduta.",
                ("confirmed", _, false) => " Confirmed by your record: expired.",
                ("corrected", Some(Outcome::Cancelled), true) => " Corretta dal tuo registro: l'avevi annullata.",
                ("corrected", Some(Outcome::Cancelled), false) => " Corrected by your record: you had cancelled it.",
                ("corrected", Some(Outcome::Sold), true) => " Corretta dal tuo registro: venduta.",
                ("corrected", Some(Outcome::Sold), false) => " Corrected by your record: sold.",
                ("corrected", _, true) => " Corretta dal tuo registro: scaduta.",
                ("corrected", _, false) => " Corrected by your record: expired.",
                _ => "",
            };
            out.push(AwayAuction {
                character,
                market: r.market.clone(),
                item_id: r.item_id,
                name,
                quantity: r.quantity,
                unit_price: r.unit_price,
                posted_at: r.posted_at,
                gone: r.trace.gone.clone().unwrap_or_default(),
                gone_after: after,
                gone_by: by,
                matched,
                away,
                state: state.into(),
                outcome,
                text: format!("{head}{tail}"),
            });
        }
        out.sort_by(|a, b| b.gone_by.cmp(&a.gone_by).then(a.name.cmp(&b.name)));
        Ok(out)
    }
}

/// The reconstruction's chance that a life is gone within `hours`: its
/// units and those ahead of it against the item's sales of those hours
/// (by `rhythm`) and its hours at the front ([`sell_chance`]).
pub(crate) fn recon_chance(l: &AuctionLife, hours: u32, front: &FrontCurve, rhythm: &[f64; 24]) -> f64 {
    let sales = l.day_sales.unwrap_or(0.0).max(0.0);
    let per_hour = sales / 24.0 * rhythm_over_with(rhythm, hour_of(l.first_seen), hours);
    sell_chance(l.quantity, l.ahead as f64, per_hour, front, f64::from(hours))
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::market::{House, Region};
    use capital_core::record::OwnAuctionRecord;
    use capital_core::velocity::TimeLeft;
    use capital_sources::http::MockClient;

    use super::*;

    const T0: Timestamp = 1_796_688_000;

    fn engine() -> Engine {
        Engine::in_memory(Arc::new(MockClient::new())).unwrap()
    }

    fn raw(id: u64, item: ItemId, qty: u64, price: i64, tl: TimeLeft) -> RawAuction {
        RawAuction { id, item_id: item, variant: String::new(), quantity: qty, unit_price: price, time_left: tl }
    }

    fn own(id: i64, item: ItemId, qty: u64, price: i64, posted: Timestamp) -> OwnAuctionRecord {
        OwnAuctionRecord {
            id: format!("C1:{id}"),
            character_id: "C1".into(),
            market: "eu/normal/alliance".into(),
            auction_id: Some(id),
            item_id: item,
            quantity: qty,
            unit_price: price,
            duration: 24,
            deposit: 0,
            ahead: Some(0),
            lowest: None,
            posted_at: posted,
            outcome: None,
            ended_at: None,
            sold: 0,
            source: None,
            advice_id: None,
            previous: None,
        }
    }

    #[test]
    fn own_auctions_gone_while_away_are_provisional_until_the_record_says() {
        let e = engine();
        let m = MarketKey::new(Region::Eu, "normal", House::Alliance);
        // A book big enough that two auctions gone in an hour are no reset.
        let mut base = vec![raw(1, 900, 5, 100, TimeLeft::VeryLong), raw(2, 901, 3, 50, TimeLeft::VeryLong)];
        base.extend((0..10).map(|k| raw(100 + k, 950, 1, 1_000, TimeLeft::VeryLong)));
        e.replay_scan(&m, base.clone(), T0, T0 + 60).unwrap();
        // The player posts 20 at 90 (the feed's id 42), and 4 at 60 whose
        // game id (77) is not the feed's (43).
        let mut s1 = base.clone();
        s1.push(raw(42, 900, 20, 90, TimeLeft::VeryLong));
        s1.push(raw(43, 901, 4, 60, TimeLeft::VeryLong));
        e.replay_scan(&m, s1.clone(), T0 + 3_600, T0 + 3_660).unwrap();
        // The addon reports them later; their ids are looked for at once.
        e.db().upsert_own_auctions(&[own(42, 900, 20, 90, T0 + 1_800), own(77, 901, 4, 60, T0 + 1_900)]).unwrap();
        track_own(&e.db(), &m.id(), T0 + 3_600).unwrap();
        // An hour later both are gone with hours left: gone early.
        e.replay_scan(&m, base.clone(), T0 + 7_200, T0 + 7_260).unwrap();
        let away = e.away_auctions(T0 + 7_300).unwrap();
        assert_eq!(away.len(), 2, "{away:?}");
        let by = |item: ItemId| away.iter().find(|a| a.item_id == item).unwrap();
        let (a, b) = (by(900), by(901));
        assert_eq!((a.gone.as_str(), a.state.as_str(), a.gone_after, a.gone_by, a.away), ("early", "provisional", T0 + 3_600, T0 + 7_200, true));
        assert_eq!(a.matched, "price", "one agreeing id does not turn the matching by id on");
        assert!(a.text.starts_with("Gone between 01:00 and 02:00 UTC while you were away: probably sold (from the hourly scans, matched by price)."), "{}", a.text);
        assert_eq!(b.matched, "price");
        // 43 went while a cheaper one of its item stood: not bought.
        assert_eq!(b.gone, "withdrawn");
        assert!(b.text.contains("while a cheaper one stayed on sale, or posted again lower: probably cancelled"), "{}", b.text);
        // Gate a: 42 agreed; 77 is no auction of the feed.
        let st = e.lives_state(&m, T0 + 7_300).unwrap();
        assert_eq!((st.matching.as_str(), st.id_matches, st.id_contradictions), ("price", 1, 0));
        assert!(st.sentences[1].contains("1 so far"), "{:?}", st.sentences);
        // The record later: 42 sold, 77 cancelled by the player.
        e.db()
            .upsert_own_auctions(&[
                OwnAuctionRecord { outcome: Some(Outcome::Sold), sold: 20, ended_at: Some(T0 + 5_000), source: Some("mail".into()), ..own(42, 900, 20, 90, T0 + 1_800) },
                OwnAuctionRecord { outcome: Some(Outcome::Cancelled), ended_at: Some(T0 + 5_000), source: Some("cancel".into()), ..own(77, 901, 4, 60, T0 + 1_900) },
            ])
            .unwrap();
        let away = e.away_auctions(T0 + 9_000).unwrap();
        let (a, b) = (away.iter().find(|a| a.item_id == 900).unwrap(), away.iter().find(|a| a.item_id == 901).unwrap());
        assert_eq!((a.state.as_str(), b.state.as_str()), ("confirmed", "confirmed"));
        assert!(a.text.ends_with("Confirmed by your record: sold.") && b.text.ends_with("Confirmed by your record: cancelled."), "{} / {}", a.text, b.text);
        // The share of the player's own early ones he cancelled: none yet;
        // had the record said he cancelled the first, one of one.
        let st = e.lives_state(&m, T0 + 9_000).unwrap();
        assert_eq!((st.own_gone_early, st.own_cancelled), (1, 0));
        e.db().upsert_own_auctions(&[OwnAuctionRecord { outcome: Some(Outcome::Cancelled), ..own(42, 900, 20, 90, T0 + 1_800) }]).unwrap();
        let st = e.lives_state(&m, T0 + 9_000).unwrap();
        assert_eq!((st.own_gone_early, st.own_cancelled), (1, 1));
        assert!(st.sentences.iter().any(|l| l.starts_with("Of your auctions gone before their time, you had cancelled 1 of 1: \"gone early\" counts cancellations too.")), "{:?}", st.sentences);
        let away = e.away_auctions(T0 + 9_000).unwrap();
        assert!(away.iter().any(|a| a.item_id == 900 && a.state == "corrected" && a.text.ends_with("Corrected by your record: you had cancelled it.")));
        // In Italian.
        let mut s = e.settings().unwrap();
        s.language = "it".into();
        e.save_settings(&s).unwrap();
        let away = e.away_auctions(T0 + 9_000).unwrap();
        assert!(away.iter().any(|a| a.text == "Sparita tra le 01:00 e le 02:00 UTC mentre eri via: probabilmente venduta (dalle scansioni orarie, abbinata per prezzo). Corretta dal tuo registro: l'avevi annullata."), "{away:?}");
    }

    #[test]
    fn matching_by_id_needs_five_agreeing_auctions_and_none_against() {
        let e = engine();
        let m = MarketKey::new(Region::Eu, "normal", House::Alliance);
        let base = vec![raw(1, 900, 5, 100, TimeLeft::VeryLong)];
        e.replay_scan(&m, base.clone(), T0, T0 + 60).unwrap();
        let mut s1 = base.clone();
        for k in 0..6u64 {
            s1.push(raw(10 + k, 910 + k as ItemId, 2, 500, TimeLeft::VeryLong));
        }
        e.replay_scan(&m, s1.clone(), T0 + 3_600, T0 + 3_660).unwrap();
        let rows: Vec<OwnAuctionRecord> = (0..5).map(|k| own(10 + k, 910 + k as ItemId, 2, 500, T0 + 1_000)).collect();
        e.db().upsert_own_auctions(&rows).unwrap();
        track_own(&e.db(), &m.id(), T0 + 3_600).unwrap();
        let st = e.lives_state(&m, T0 + 3_700).unwrap();
        assert_eq!((st.matching.as_str(), st.id_matches), ("id", 5));
        assert!(st.sentences[1].starts_with("Your auctions in the scans: matched by id"), "{:?}", st.sentences);
        // One whose id in the feed is another item: matching goes back to
        // price.
        e.db().upsert_own_auctions(&[own(15, 999, 2, 500, T0 + 1_000)]).unwrap();
        track_own(&e.db(), &m.id(), T0 + 3_600).unwrap();
        let st = e.lives_state(&m, T0 + 3_700).unwrap();
        assert_eq!((st.matching.as_str(), st.id_contradictions), ("price", 1));
        assert!(st.sentences[1].contains("carried another number"), "{:?}", st.sentences);
        // No scans of another house: it says what it needs.
        let other = MarketKey::new(Region::Eu, "normal", House::Horde);
        let st = e.lives_state(&other, T0).unwrap();
        assert_eq!(st.state, "no_scans");
        assert!(st.sentences[0].starts_with("Auction lives: no hourly scan yet."), "{}", st.sentences[0]);
    }

    #[test]
    fn a_gap_in_the_scans_cuts_the_lives_and_starts_afresh() {
        let e = engine();
        let m = MarketKey::new(Region::Eu, "normal", House::Alliance);
        e.replay_scan(&m, vec![raw(1, 900, 5, 100, TimeLeft::VeryLong)], T0, T0 + 60).unwrap();
        e.replay_scan(&m, vec![raw(1, 900, 5, 100, TimeLeft::VeryLong), raw(2, 900, 5, 101, TimeLeft::VeryLong)], T0 + 3_600, T0 + 3_660).unwrap();
        assert_eq!(e.db().life(&m.id(), 2).unwrap().unwrap().end, LifeEnd::Open);
        // Four hours later: more than three apart, the open lives are cut
        // and nothing new starts.
        e.replay_scan(&m, vec![raw(1, 900, 5, 100, TimeLeft::Long), raw(3, 900, 5, 99, TimeLeft::VeryLong)], T0 + 5 * 3_600, T0 + 5 * 3_600 + 60).unwrap();
        assert_eq!(e.db().life(&m.id(), 2).unwrap().unwrap().end, LifeEnd::Cut);
        assert!(e.db().life(&m.id(), 3).unwrap().is_none());
        // The next hour is close again: auction 4 starts.
        e.replay_scan(&m, vec![raw(1, 900, 5, 100, TimeLeft::Long), raw(3, 900, 5, 99, TimeLeft::VeryLong), raw(4, 900, 1, 98, TimeLeft::Long)], T0 + 6 * 3_600, T0 + 6 * 3_600 + 60).unwrap();
        assert_eq!(e.db().life(&m.id(), 4).unwrap().unwrap().length(), 8);
        let st = e.lives_state(&m, T0 + 6 * 3_600 + 100).unwrap();
        assert_eq!(st.state, "collecting");
        assert!(st.sentences[0].starts_with("Auction lives: 1 days of scans of 7.") || st.sentences[0].starts_with("Auction lives: 0 days"), "{:?}", st.sentences);
    }

    #[test]
    fn the_scans_replace_the_guess_from_the_prices_in_the_sold_alert() {
        let e = engine();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        // The demo's listing of 15 at 1,190, seen by the scans gone early
        // after the game's last look.
        let mut rec = own(5, 900_004, 15, 1_190, now - 6 * 3_600);
        rec.character_id = "demo-liraen".into();
        rec.id = "demo-liraen:5".into();
        rec.market = market.id();
        e.db().upsert_own_auctions(&[rec]).unwrap();
        e.db()
            .set_own_scan("demo-liraen:5", &ScanTrace { scan_id: Some(5), matched: Some("id".into()), seen: Some(now - 2 * 3_600), left: Some(15), gone: Some("early".into()), after: Some(now - 2 * 3_600), gone_at: Some(now - 3_600) })
            .unwrap();
        let views = e.own_auctions(now).unwrap();
        let v = views.iter().find(|v| v.item_id == 900_004).unwrap();
        assert_eq!((v.sold_units, v.gone_by, v.gone_match.as_deref()), (Some(15), Some(now - 3_600), Some("id")));
        let alerts = e.alerts(&market, now).unwrap();
        let sold = alerts.iter().find(|a| a.kind == crate::analysis::AlertKind::Sold && a.item_id == Some(900_004)).expect("a sold alert");
        assert!(sold.title.starts_with("Probably sold: "));
        assert!(sold.detail.contains("15 at") && sold.detail.contains("gone from the auction house between 14:00 and 15:00 UTC (hourly scans, matched by id)"), "{}", sold.detail);
        let notice = e.sold_notice(&market, now).unwrap().unwrap();
        assert!(notice.text.ends_with("(from the hourly scans of the house)."), "{}", notice.text);
        // Gone in its last band: not sold, whatever the prices say.
        e.db()
            .set_own_scan("demo-liraen:5", &ScanTrace { scan_id: Some(5), matched: Some("id".into()), seen: None, left: None, gone: Some("late".into()), after: Some(now - 2 * 3_600), gone_at: Some(now - 3_600) })
            .unwrap();
        let v = e.own_auctions(now).unwrap().into_iter().find(|v| v.item_id == 900_004).unwrap();
        assert_eq!(v.sold_units, Some(0));
    }

    #[test]
    fn the_liquidity_card_says_where_the_chance_comes_from() {
        let e = engine();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let first = e.item_liquidity(&market, 900_004, None, now).unwrap().unwrap().advice.unwrap();
        assert_ne!(first.odds_source, "auctions");
        assert!(first.odds_text == "chance: first estimate" || first.odds_text == "chance: from the hourly lowest price", "{}", first.odds_text);
        // The gate passed at every length, with real auctions in every cell
        // of the lot (nine in ten gone early): the chance comes from them.
        let sold = e.item_liquidity(&market, 900_004, None, now).unwrap().unwrap().sold_per_day.unwrap();
        let mut rows = Vec::new();
        for h in HORIZONS {
            for q in 0..4u8 {
                for a in 0..6u8 {
                    let cell = Cell::of(sold, 1_000, 1.0, 0);
                    rows.push((h, Cell { ahead: a, quarter: q, ..cell }.code(), 500u64, 450u64));
                }
            }
        }
        let mut gate = capital_core::lives::LivesGate::default();
        for h in HORIZONS {
            gate.horizons.push(capital_core::lives::HorizonGate { hours: h, cases: 900, days: 5, curves: 0.10, curves_quarter: 0.11, recon: 0.2, recon_hours: 0.2, diff: -0.1, diff_high: -0.08, beats: true, reverted: false, in_use: true, quarters: false });
        }
        let u = Usable { at: now, gate, rows, rhythm: None };
        e.db().set_setting(&format!("{USABLE_KEY}:{}", market.id()), &serde_json::to_string(&u).unwrap()).unwrap();
        let l = e.item_liquidity(&market, 900_004, None, now).unwrap().unwrap();
        let a = l.advice.unwrap();
        assert_eq!((a.odds_source.as_str(), a.odds_cases), ("auctions", 2_000));
        assert_eq!(a.odds_text, "chance: from 2,000 auctions of this house followed hour by hour (a cancelled one counts as gone)");
        assert!((a.p_prior - (450.0 * 4.0 + 20.0 * 0.0) / 2_020.0).abs() < 0.05, "drawn toward 0.9 from the reconstruction: {a:?}");
        let st = e.lives_state(&market, now).unwrap();
        assert_eq!(st.state, "on");
        assert!(st.sentences[0].starts_with("Auction lives: the chance of selling at 2, 8 and 24 h comes from this house's auctions"), "{:?}", st.sentences);
    }
}
