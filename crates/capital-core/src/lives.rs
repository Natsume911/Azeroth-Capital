//! The lives of a house's auctions, scan after scan of the official feed.
//!
//! The feed lists every auction of a house about once an hour, each with
//! an id, its item, units, price and a band of time left (under 30
//! minutes, up to 2 hours, up to 12, more), and no seller. Two scans close
//! in time tell, for every auction, whether it is new, still there, or
//! gone; and a gone auction's band at the scan before says whether it could
//! have run out:
//!
//! * **gone early**: it vanished while its band guaranteed more time left
//!   than had passed. It was bought or cancelled by its owner, and public
//!   data cannot tell the two apart in general, so a "gone early" counts a
//!   cancellation as if it were a sale: the share of a house's vanishings
//!   that were cancellations is unknown, and the chances below are an upper
//!   bound of the chance of a sale by that much. On the player's own
//!   auctions it can be seen (the addon knows what was cancelled), and the
//!   app shows it;
//! * **withdrawn**: gone with time left where the sales inference already
//!   sees a cancellation ([`crate::velocity::withdrawn_ids`]: a cheaper
//!   auction of the item stood the whole interval, so nothing dearer was
//!   bought; or the same units came back cheaper). Not a sale: what it
//!   showed until then counts, as for a cut life;
//! * **gone late**: it vanished in its last band, where it may have run
//!   out: most likely it expired. A listing bought in its last two hours
//!   reads the same way, so the chances are a lower bound by that much;
//! * **open**: still there; **cut**: the scans broke off (more than
//!   [`BREAK_SECS`] apart, or a partial or reset document) while it was
//!   there, and what came of it is unknown.
//!
//! Only auctions that appeared between two close scans get a life: their
//! posting time is known within the interval. An auction posted and bought
//! between two scans is never seen at all, so the chance of a quick sale is
//! a lower bound too. The length of an auction is read from its band when
//! first seen (more than 12 hours: a 24-hour listing; 2 to 12: an 8-hour
//! one; less: a 2-hour one).
//!
//! What a life adds to (once it has ended) is the chance of being gone
//! early within 2, 8 and 24 hours of being first seen ([`HORIZONS`]), by
//! tier of the item's sales a day, price against the lowest, units ahead
//! (as a share of a day's sales) and the quarter of the day: [`Cell`]. The
//! 24- and 8-hour chances come from listings of that length ("gone early
//! within the length"), the 2-hour one from 8- and 24-hour listings in
//! their first two hours (hourly scans cannot tell a sale from an expiry in
//! a 2-hour listing). Where cases are few, a cell is drawn toward the
//! chance measured on every house's auctions ([`crate::liquidity::sells_out`]) with
//! the weight of [`N0`] auctions.
//!
//! The chances are used only while they beat that measure on Brier,
//! on auctions held out of their fit ([`gate`]); the same test decides
//! whether the hours of the day the auctions go in ([`sale_rhythm`])
//! replace the hours of the listings ([`crate::liquidity::RHYTHM`]).
//!
//! The windows, minimums and bins here are conventions fixed before
//! looking at results, not estimates.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::velocity::{RawAuction, TimeLeft};
use crate::{ItemId, Timestamp, DAY};

/// Two scans further apart than this are not compared: a life is followed
/// only across scans at most three hours apart (a convention: an hourly
/// feed with a missed hour or two), else it is cut and tracking starts
/// afresh.
pub const BREAK_SECS: i64 = 3 * 3_600;
/// Hours within which the chance of being gone early is measured.
pub const HORIZONS: [u32; 3] = [2, 8, 24];
/// The weight of every house's measure a cell is drawn toward, in auctions.
pub const N0: f64 = 20.0;
/// Raw lives are kept this long (the gate scores lives up to three days
/// old); what they add up to, 30 days.
pub const RAW_DAYS: i64 = 4;
/// The lengths whose chances from real auctions may be used. Past the first
/// hours an auction another player cancelled cannot be told from one sold,
/// and on the simulator the curves scored no better than every house's measure
/// against the true sales at 24 hours (while the gate, which sees only
/// "gone early", passed them): measured and shown, never used.
pub const USED_HORIZONS: [u32; 1] = [2];
/// Days of lives the chances are fitted on before a day can be scored.
pub const FIT_DAYS: i64 = 4;
/// Scored auctions a horizon needs before its chances may be used.
pub const GATE_MIN_CASES: u64 = 200;
/// Days of scores the gate looks at.
pub const GATE_WINDOW_DAYS: i64 = 30;
/// Weeks in a row of worse scores that send the chances back to
/// every house's measure.
pub const GUARD_WEEKS: usize = 2;
/// Seconds an hour of the day needs to be watched (two days) before the
/// hours of sale are worked out.
pub const MIN_HOUR_SECS: i64 = 2 * 3_600;
/// Own auctions whose game id must agree with the feed's, without a
/// contradiction, before they are followed by id.
pub const ID_MATCHES_NEEDED: u32 = 5;

/// How a life ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LifeEnd {
    Open,
    GoneEarly,
    GoneLate,
    Cut,
    Withdrawn,
}

impl LifeEnd {
    pub fn code(self) -> i64 {
        match self {
            LifeEnd::Open => 0,
            LifeEnd::GoneEarly => 1,
            LifeEnd::GoneLate => 2,
            LifeEnd::Cut => 3,
            LifeEnd::Withdrawn => 4,
        }
    }

    pub fn from_code(c: i64) -> LifeEnd {
        match c {
            1 => LifeEnd::GoneEarly,
            2 => LifeEnd::GoneLate,
            3 => LifeEnd::Cut,
            4 => LifeEnd::Withdrawn,
            _ => LifeEnd::Open,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            LifeEnd::Open => "open",
            LifeEnd::GoneEarly => "gone_early",
            LifeEnd::GoneLate => "gone_late",
            LifeEnd::Cut => "cut",
            LifeEnd::Withdrawn => "withdrawn",
        }
    }
}

/// A band of time left as a small number (0 short … 3 very long).
pub fn band_code(t: TimeLeft) -> i64 {
    match t {
        TimeLeft::Short => 0,
        TimeLeft::Medium => 1,
        TimeLeft::Long => 2,
        TimeLeft::VeryLong => 3,
    }
}

pub fn band_of(code: i64) -> TimeLeft {
    match code {
        3 => TimeLeft::VeryLong,
        2 => TimeLeft::Long,
        1 => TimeLeft::Medium,
        _ => TimeLeft::Short,
    }
}

/// The length of a listing (hours) from its band when first seen.
pub fn length_hours(first: TimeLeft) -> u32 {
    match first {
        TimeLeft::VeryLong => 24,
        TimeLeft::Long => 8,
        _ => 2,
    }
}

/// One auction of a house, from the scan it first appeared in.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct AuctionLife {
    pub auction_id: u64,
    pub item_id: ItemId,
    /// Units when first seen, and when last seen.
    pub quantity: u64,
    pub left: u64,
    pub unit_price: Copper,
    pub first_seen: Timestamp,
    /// The last scan it was there (the house's latest scan while open).
    pub last_seen: Timestamp,
    pub band_first: TimeLeft,
    pub band_last: TimeLeft,
    /// Its price over the lowest of the item when first seen, in
    /// thousandths (1000: it was the lowest).
    pub rel_permille: u32,
    /// Units listed cheaper when first seen, plus half of the others at the
    /// same price.
    pub ahead: u64,
    /// The item's sales a day the app had when it was first seen.
    pub day_sales: Option<f64>,
    pub end: LifeEnd,
    /// The first scan it was missing from.
    pub ended_at: Option<Timestamp>,
}

impl AuctionLife {
    /// The length of the listing, hours.
    pub fn length(&self) -> u32 {
        length_hours(self.band_first)
    }

    /// Whether it was gone early within `horizon` hours of being first
    /// seen; `None` when that horizon is not measured on listings of its
    /// length, or what came of it is not known that far.
    pub fn outcome(&self, horizon: u32) -> Option<bool> {
        let l = self.length();
        let eligible = if horizon == 2 { l >= 8 } else { l == horizon };
        if !eligible {
            return None;
        }
        let t = i64::from(horizon) * 3_600;
        let seen = (self.last_seen - self.first_seen).max(0);
        match self.end {
            LifeEnd::GoneEarly => {
                let by = (self.ended_at? - self.first_seen).max(0);
                if horizon == l || by <= t {
                    Some(true)
                } else if seen >= t {
                    Some(false)
                } else {
                    // Gone between two scans either side of the horizon.
                    Some((seen + by) / 2 <= t)
                }
            }
            LifeEnd::GoneLate => Some(false),
            LifeEnd::Open | LifeEnd::Cut | LifeEnd::Withdrawn => (seen >= t).then_some(false),
        }
    }

    /// The cell it falls in; `None` without the item's sales a day, or with
    /// none of it sold (as the measure on every house's auctions counts:
    /// there is no chance to tell of what nobody buys).
    pub fn cell(&self) -> Option<Cell> {
        let sales = self.day_sales.filter(|s| *s > 0.0)?;
        Some(Cell::of(sales, self.rel_permille, self.ahead as f64 + self.quantity as f64, hour_of(self.first_seen)))
    }
}

/// The hour of the day (UTC) of a moment.
pub fn hour_of(at: Timestamp) -> u32 {
    (at.rem_euclid(DAY) / 3_600) as u32
}

/// Where an auction stood when first seen: the tier of its item's sales a
/// day (under 10, 100, 1,000, more), its price over the lowest (the lowest
/// itself, up to 2 %, 5 %, 10 %, 25 % above, more), the units ahead of it
/// and its own as a share of a day's sales (up to 1 %, 3 %, 10 %, 30 %,
/// 100 %, more) and the quarter of the day (UTC) it was first seen in.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct Cell {
    pub tier: u8,
    pub rel: u8,
    pub ahead: u8,
    pub quarter: u8,
}

const TIERS: [f64; 3] = [10.0, 100.0, 1_000.0];
/// The usual sales a day of the items of each tier (the middle one of the
/// auctions followed at the 36 houses at the end of December 2026).
const PACES: [f64; 4] = [5.0, 30.0, 300.0, 4_000.0];
const RELS: [u32; 5] = [1_000, 1_020, 1_050, 1_100, 1_250];
const AHEADS: [f64; 5] = [0.01, 0.03, 0.10, 0.30, 1.0];

impl Cell {
    /// `units` is the units ahead plus the auction's own.
    pub fn of(day_sales: f64, rel_permille: u32, units: f64, hour: u32) -> Cell {
        let sales = if day_sales.is_finite() { day_sales.max(0.5) } else { 0.5 };
        let tier = TIERS.iter().take_while(|t| sales >= **t).count() as u8;
        let rel = RELS.iter().take_while(|r| rel_permille > **r).count() as u8;
        let x = units.max(0.0) / sales;
        let ahead = AHEADS.iter().take_while(|a| x > **a).count() as u8;
        Cell { tier, rel, ahead, quarter: (hour % 24 / 6) as u8 }
    }

    /// The cell as one number (tier, price, ahead, quarter as digits).
    pub fn code(self) -> i64 {
        i64::from(self.tier) * 1_000 + i64::from(self.rel) * 100 + i64::from(self.ahead) * 10 + i64::from(self.quarter)
    }

    pub fn from_code(c: i64) -> Cell {
        Cell { tier: (c / 1_000 % 10) as u8, rel: (c / 100 % 10) as u8, ahead: (c / 10 % 10) as u8, quarter: (c % 10) as u8 }
    }

    /// The usual sales a day of its tier, for a chance worked out from the
    /// cell alone.
    pub fn pace(self) -> f64 {
        PACES[usize::from(self.tier).min(PACES.len() - 1)]
    }

    /// The same cell over the whole day.
    pub fn day(self) -> Cell {
        Cell { quarter: 0, ..self }
    }
}

// ------------------------------------------------------------ scan steps

/// A vanished auction: how it went, the units it had and its band at the
/// scan before.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Gone {
    pub auction_id: u64,
    pub end: LifeEnd,
    pub left: u64,
    pub band_last: TimeLeft,
}

/// What one scan says against the one before.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Step {
    /// Auctions that appeared since the scan before: their lives start.
    pub new: Vec<AuctionLife>,
    /// Auctions of the scan before that are gone.
    pub gone: Vec<Gone>,
    /// The hour of the day the interval falls in (its middle), its seconds,
    /// and the units gone early or bought from a stack in it.
    pub hour: u32,
    pub seconds: i64,
    pub units: u64,
}

fn counts(a: &RawAuction) -> bool {
    a.variant.is_empty() && a.unit_price > 0
}

/// Compares a scan taken at `at` with the one before, taken at `prev_at`
/// (at most [`BREAK_SECS`] earlier: the caller cuts the lives otherwise).
/// `day_sales` holds the sales a day the app has for the items.
pub fn step(previous: &[RawAuction], prev_at: Timestamp, current: &[RawAuction], at: Timestamp, day_sales: &HashMap<ItemId, f64>) -> Step {
    let elapsed = (at - prev_at).max(1);
    let before: HashMap<u64, &RawAuction> = previous.iter().filter(|a| counts(a)).map(|a| (a.id, a)).collect();
    let now: HashMap<u64, &RawAuction> = current.iter().filter(|a| counts(a)).map(|a| (a.id, a)).collect();
    // Each item's book now, by price.
    let mut books: HashMap<ItemId, Vec<(Copper, u64)>> = HashMap::new();
    for a in now.values() {
        books.entry(a.item_id).or_default().push((a.unit_price, a.quantity));
    }
    for b in books.values_mut() {
        b.sort_unstable();
    }
    let mut out = Step { hour: hour_of(prev_at + elapsed / 2), seconds: elapsed, ..Default::default() };
    let mut fresh: Vec<&RawAuction> = now.values().filter(|a| !before.contains_key(&a.id)).copied().collect();
    fresh.sort_by_key(|a| a.id);
    for a in fresh {
        let book = &books[&a.item_id];
        let lowest = book.first().map_or(a.unit_price, |l| l.0).max(1);
        let cheaper: u64 = book.iter().take_while(|l| l.0 < a.unit_price).map(|l| l.1).sum();
        let same: u64 = book.iter().filter(|l| l.0 == a.unit_price).map(|l| l.1).sum::<u64>().saturating_sub(a.quantity);
        let rel = (a.unit_price as f64 / lowest as f64 * 1_000.0).round().clamp(1_000.0, 60_000.0) as u32;
        out.new.push(AuctionLife {
            auction_id: a.id,
            item_id: a.item_id,
            quantity: a.quantity,
            left: a.quantity,
            unit_price: a.unit_price,
            first_seen: at,
            last_seen: at,
            band_first: a.time_left,
            band_last: a.time_left,
            rel_permille: rel,
            ahead: cheaper + same / 2,
            day_sales: day_sales.get(&a.item_id).copied().filter(|s| s.is_finite() && *s >= 0.0),
            end: LifeEnd::Open,
            ended_at: None,
        });
    }
    let mut gone: Vec<&RawAuction> = before.values().filter(|a| !now.contains_key(&a.id)).copied().collect();
    gone.sort_by_key(|a| a.id);
    let withdrawn = crate::velocity::withdrawn_ids(previous, current, elapsed);
    for a in gone {
        let end = if a.time_left.min_remaining_secs() <= elapsed {
            LifeEnd::GoneLate
        } else if withdrawn.contains(&a.id) {
            LifeEnd::Withdrawn
        } else {
            LifeEnd::GoneEarly
        };
        if end == LifeEnd::GoneEarly {
            out.units += a.quantity;
        }
        out.gone.push(Gone { auction_id: a.id, end, left: a.quantity, band_last: a.time_left });
    }
    // Stacks bought in part.
    for (id, a) in &before {
        if let Some(c) = now.get(id) {
            out.units += a.quantity.saturating_sub(c.quantity);
        }
    }
    out
}

/// What an ended life adds to its day's curves: per horizon it is known
/// for, its cell and whether it was gone early.
pub fn contributions(life: &AuctionLife) -> Vec<(u32, Cell, bool)> {
    let Some(cell) = life.cell() else { return Vec::new() };
    HORIZONS.iter().filter_map(|h| life.outcome(*h).map(|y| (*h, cell, y))).collect()
}

// --------------------------------------------------------------- curves

/// A day's count of one cell: lives first seen that day whose outcome at
/// `horizon` is known, and those gone early.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct CurveRow {
    pub day: i64,
    pub horizon: u32,
    pub cell: Cell,
    pub cases: u64,
    pub gone: u64,
}

/// The chance of being gone early, from the counts of real auctions.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct LifeCurves {
    /// (horizon, cell code) → (cases, gone): the quarters of the day apart,
    /// and over the whole day (quarter 0 of [`Cell::day`] under a separate
    /// key, `horizon + 100`).
    cells: BTreeMap<(u32, i64), (u64, u64)>,
}

impl LifeCurves {
    pub fn from_rows<'a>(rows: impl IntoIterator<Item = &'a CurveRow>) -> LifeCurves {
        let mut cells: BTreeMap<(u32, i64), (u64, u64)> = BTreeMap::new();
        for r in rows {
            for key in [(r.horizon, r.cell.code()), (r.horizon + 100, r.cell.day().code())] {
                let e = cells.entry(key).or_default();
                e.0 += r.cases;
                e.1 += r.gone;
            }
        }
        LifeCurves { cells }
    }

    /// The counts of a cell: over the whole day, or in its quarter.
    pub fn counts(&self, horizon: u32, cell: Cell, quarter: bool) -> (u64, u64) {
        let key = if quarter { (horizon, cell.code()) } else { (horizon + 100, cell.day().code()) };
        self.cells.get(&key).copied().unwrap_or((0, 0))
    }

    /// The chance of being gone early within `horizon` hours: the cell's
    /// count drawn toward `prior` (every house's measure) with the weight of
    /// [`N0`] auctions; with `quarter`, the quarter of the day's count drawn
    /// toward that. With the cases over the whole day.
    pub fn chance(&self, horizon: u32, cell: Cell, prior: f64, quarter: bool) -> (f64, u64) {
        let prior = if prior.is_finite() { prior.clamp(0.0, 1.0) } else { 0.0 };
        let (n, k) = self.counts(horizon, cell, false);
        let day = (k as f64 + N0 * prior) / (n as f64 + N0);
        if !quarter {
            return (day, n);
        }
        let (nq, kq) = self.counts(horizon, cell, true);
        ((kq as f64 + N0 * day) / (nq as f64 + N0), n)
    }

    pub fn is_empty(&self) -> bool {
        self.cells.is_empty()
    }

    /// The counts by quarter of the day as rows (day 0): what
    /// [`LifeCurves::from_rows`] makes the same curves of again.
    pub fn to_rows(&self) -> Vec<CurveRow> {
        self.cells
            .iter()
            .filter(|((h, _), _)| *h < 100)
            .map(|((h, c), (n, k))| CurveRow { day: 0, horizon: *h, cell: Cell::from_code(*c), cases: *n, gone: *k })
            .collect()
    }

    /// Cases over the whole day, by horizon.
    pub fn cases(&self, horizon: u32) -> u64 {
        self.cells.iter().filter(|((h, _), _)| *h == horizon + 100).map(|(_, v)| v.0).sum()
    }
}

/// A day and hour of watching: seconds of scans close enough to compare,
/// and the units gone early or bought from a stack in them.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct HourRow {
    pub day: i64,
    pub hour: u32,
    pub seconds: i64,
    pub units: u64,
}

/// The hours of the day auctions go in (UTC), as a factor of the day's
/// mean: units gone early or bought an hour, over the hours watched. `None`
/// unless every hour of the day was watched [`MIN_HOUR_SECS`] or more and
/// something went.
pub fn sale_rhythm<'a>(rows: impl IntoIterator<Item = &'a HourRow>) -> Option<[f64; 24]> {
    let mut secs = [0i64; 24];
    let mut units = [0u64; 24];
    for r in rows {
        let h = (r.hour % 24) as usize;
        secs[h] += r.seconds;
        units[h] += r.units;
    }
    if secs.iter().any(|s| *s < MIN_HOUR_SECS) {
        return None;
    }
    let mut rate = [0.0; 24];
    for h in 0..24 {
        rate[h] = units[h] as f64 / secs[h] as f64;
    }
    let mean = rate.iter().sum::<f64>() / 24.0;
    if mean <= 0.0 {
        return None;
    }
    for r in rate.iter_mut() {
        *r = (*r / mean).max(0.05);
    }
    Some(rate)
}

// ------------------------------------------------------------------ gate

/// One day's auctions held out of the fit, scored at one horizon: the sums
/// of the squared errors of the chances from real auctions (over the whole
/// day, and by quarter of the day) and of every house's measure
/// (with the hours of the listings, and with the hours of
/// sale); and the sums of the squares of the auction-by-auction
/// differences (chances less every house's measure; hours of sale less hours of
/// listings), for the noise of the comparison.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DayScore {
    pub day: i64,
    pub horizon: u32,
    pub cases: u64,
    pub curves: f64,
    pub curves_quarter: f64,
    pub recon: f64,
    pub recon_hours: f64,
    #[serde(default)]
    pub diff_sq: f64,
    #[serde(default)]
    pub hours_diff_sq: f64,
}

/// The gate of one horizon over the window.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct HorizonGate {
    pub hours: u32,
    pub cases: u64,
    pub days: u32,
    /// Mean Brier scores over the window (lower is better).
    pub curves: f64,
    pub curves_quarter: f64,
    pub recon: f64,
    pub recon_hours: f64,
    /// The chances' mean Brier less those of every house's measure, and
    /// the upper end of its 95 % interval.
    #[serde(default)]
    pub diff: f64,
    #[serde(default)]
    pub diff_high: f64,
    /// The chances from real auctions scored better than
    /// every house's measure over the window, beyond the noise of the comparison
    /// (the upper end of the interval below zero), on [`GATE_MIN_CASES`]
    /// or more.
    pub beats: bool,
    /// They scored worse the last two weeks with scores: back to
    /// every house's measure.
    pub reverted: bool,
    pub in_use: bool,
    /// The quarters of the day apart scored better than the whole day.
    pub quarters: bool,
}

impl HorizonGate {
    /// `on`, `few` (under the minimum), `reverted`, `not_used` (better,
    /// at a length never used: [`USED_HORIZONS`]), `worse`.
    pub fn state(&self) -> &'static str {
        if self.in_use {
            "on"
        } else if self.cases < GATE_MIN_CASES {
            "few"
        } else if self.reverted {
            "reverted"
        } else if self.beats {
            "not_used"
        } else {
            "worse"
        }
    }

    /// The Brier score of the chances used (the quarters' when better).
    pub fn curves_used(&self) -> f64 {
        if self.quarters { self.curves_quarter } else { self.curves }
    }
}

/// The gates of the three horizons and of the hours of sale.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct LivesGate {
    pub horizons: Vec<HorizonGate>,
    /// The hours of sale scored better than the hours of the listings in
    /// every house's measure, over the horizons with enough cases, and are
    /// used.
    pub sale_hours: bool,
}

impl LivesGate {
    pub fn horizon(&self, hours: u32) -> Option<&HorizonGate> {
        self.horizons.iter().find(|h| h.hours == hours)
    }

    pub fn in_use(&self, hours: u32) -> bool {
        self.horizon(hours).is_some_and(|h| h.in_use)
    }

    pub fn any_in_use(&self) -> bool {
        self.horizons.iter().any(|h| h.in_use)
    }

    pub fn cases(&self) -> u64 {
        self.horizons.iter().map(|h| h.cases).sum()
    }
}

/// The upper end of the 95 % interval of a mean difference: `sum` and
/// `sum_sq` of the auction-by-auction differences over `n` auctions, and
/// the days' own means (with their cases). The larger of the standard error
/// over the auctions and over the days, so that auctions of one day moving
/// together do not pass for independent ones.
fn upper(sum: f64, sum_sq: f64, n: u64, days: &[(f64, u64)]) -> f64 {
    if n < 2 {
        return f64::INFINITY;
    }
    let nf = n as f64;
    let mean = sum / nf;
    let var = ((sum_sq / nf - mean * mean) * nf / (nf - 1.0)).max(0.0);
    let mut se = (var / nf).sqrt();
    let k = days.iter().filter(|d| d.1 > 0).count();
    if k >= 2 {
        let means: Vec<f64> = days.iter().filter(|d| d.1 > 0).map(|d| d.0 / d.1 as f64).collect();
        let m = means.iter().sum::<f64>() / k as f64;
        let v = means.iter().map(|x| (x - m).powi(2)).sum::<f64>() / (k as f64 - 1.0);
        se = se.max((v / k as f64).sqrt());
    }
    mean + 1.96 * se
}

fn worse_weeks(weeks: &BTreeMap<i64, (f64, f64)>) -> bool {
    let last: Vec<&(f64, f64)> = weeks.values().rev().take(GUARD_WEEKS).collect();
    last.len() == GUARD_WEEKS && last.iter().all(|(c, r)| *c > *r + 1e-12)
}

/// The gate over the days scored up to `today` (a day number): each
/// horizon's chances from real auctions are used while they score better
/// than every house's measure over the last [`GATE_WINDOW_DAYS`] days, beyond
/// the noise of the comparison, on [`GATE_MIN_CASES`] auctions or more,
/// and go back to it after two weeks in a row of worse scores (the guard
/// of the tuning on the player's own results). The hours of sale replace
/// the hours of the listings under the same test.
pub fn gate(scores: &[DayScore], today: i64) -> LivesGate {
    let inside: Vec<&DayScore> = scores.iter().filter(|s| s.day <= today && today - s.day < GATE_WINDOW_DAYS && s.cases > 0).collect();
    let mut out = LivesGate::default();
    // The hours of sale, over the horizons with enough cases together (a
    // day's rhythm averages out over 24 hours).
    let (mut hours_sum, mut hours_sq, mut hours_cases) = (0.0, 0.0, 0u64);
    let mut hours_days: Vec<(f64, u64)> = Vec::new();
    for h in HORIZONS {
        let mine: Vec<&&DayScore> = inside.iter().filter(|s| s.horizon == h).collect();
        let cases: u64 = mine.iter().map(|s| s.cases).sum();
        let mean = |f: fn(&DayScore) -> f64| if cases == 0 { 0.0 } else { mine.iter().map(|s| f(s)).sum::<f64>() / cases as f64 };
        let mut weeks: BTreeMap<i64, (f64, f64)> = BTreeMap::new();
        for s in &mine {
            let w = weeks.entry(crate::calibration::own::week_of(s.day * DAY)).or_default();
            w.0 += s.curves;
            w.1 += s.recon;
        }
        let sum: f64 = mine.iter().map(|s| s.curves - s.recon).sum();
        let days: Vec<(f64, u64)> = mine.iter().map(|s| (s.curves - s.recon, s.cases)).collect();
        let high = upper(sum, mine.iter().map(|s| s.diff_sq).sum(), cases, &days);
        let g = HorizonGate {
            hours: h,
            cases,
            days: mine.len() as u32,
            curves: mean(|s| s.curves),
            curves_quarter: mean(|s| s.curves_quarter),
            recon: mean(|s| s.recon),
            recon_hours: mean(|s| s.recon_hours),
            diff: if cases == 0 { 0.0 } else { sum / cases as f64 },
            diff_high: if high.is_finite() { high } else { 0.0 },
            beats: false,
            reverted: worse_weeks(&weeks),
            in_use: false,
            quarters: false,
        };
        let beats = cases >= GATE_MIN_CASES && high < 0.0;
        let quarters = g.curves_quarter < g.curves;
        if cases >= GATE_MIN_CASES {
            hours_sum += mine.iter().map(|s| s.recon_hours - s.recon).sum::<f64>();
            hours_sq += mine.iter().map(|s| s.hours_diff_sq).sum::<f64>();
            hours_cases += cases;
            hours_days.extend(mine.iter().map(|s| (s.recon_hours - s.recon, s.cases)));
        }
        let in_use = beats && !g.reverted && USED_HORIZONS.contains(&g.hours);
        out.horizons.push(HorizonGate { beats, in_use, quarters, ..g });
    }
    out.sale_hours = hours_cases >= GATE_MIN_CASES && upper(hours_sum, hours_sq, hours_cases, &hours_days) < 0.0;
    out
}

// ---------------------------------------------------- the player's own ids

/// What one of the player's own auctions, found in a scan under the id the
/// game gave it, says of the game's ids against the feed's.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IdEvidence {
    /// The same item, units and price: the ids agree.
    Match,
    /// Another item or price, or more units than were posted: they do not.
    Contradiction,
    /// Fewer units (a stack bought in part): nothing yet.
    Unsure,
}

/// Compares an own auction (item, units posted, unit price) with the
/// feed's auction of the same id. Prices may differ by a copper a unit
/// (the feed gives a stack's total).
pub fn id_evidence(item: ItemId, quantity: u64, unit_price: Copper, feed: (ItemId, u64, Copper)) -> IdEvidence {
    let (fi, fq, fp) = feed;
    if fi != item || (fp - unit_price).abs() > 1 || fq > quantity {
        IdEvidence::Contradiction
    } else if fq == quantity {
        IdEvidence::Match
    } else {
        IdEvidence::Unsure
    }
}

/// The check of the game's ids against the feed's ([`ID_MATCHES_NEEDED`]
/// agreeing auctions and no contradiction turn the matching by id on).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct IdCheck {
    pub matches: u32,
    pub contradictions: u32,
}

impl IdCheck {
    pub fn by_id(&self) -> bool {
        self.matches >= ID_MATCHES_NEEDED && self.contradictions == 0
    }

    pub fn add(&mut self, e: IdEvidence) {
        match e {
            IdEvidence::Match => self.matches += 1,
            IdEvidence::Contradiction => self.contradictions += 1,
            IdEvidence::Unsure => {}
        }
    }
}

/// The auction of a scan that an own auction posted at `posted_at` is,
/// matched by price: the same item, units and unit price (within a
/// copper), first seen in the first scan after it was posted (within
/// [`BREAK_SECS`]), not claimed by another; the earliest, then the lowest
/// id.
pub fn match_by_price<'a>(lives: &'a [AuctionLife], item: ItemId, quantity: u64, unit_price: Copper, posted_at: Timestamp, claimed: &HashSet<u64>) -> Option<&'a AuctionLife> {
    lives
        .iter()
        .filter(|l| {
            l.item_id == item
                && l.quantity == quantity
                && (l.unit_price - unit_price).abs() <= 1
                && l.first_seen >= posted_at - 600
                && l.first_seen <= posted_at + BREAK_SECS + 600
                && !claimed.contains(&l.auction_id)
        })
        .min_by_key(|l| (l.first_seen, l.auction_id))
}

pub mod sim;

#[cfg(test)]
mod tests {
    use super::*;

    const T0: Timestamp = 1_796_688_000;

    fn a(id: u64, item: ItemId, qty: u64, price: Copper, tl: TimeLeft) -> RawAuction {
        RawAuction { id, item_id: item, variant: String::new(), quantity: qty, unit_price: price, time_left: tl }
    }

    #[test]
    fn a_step_starts_and_ends_lives() {
        let sales: HashMap<ItemId, f64> = [(10, 240.0)].into_iter().collect();
        let prev = vec![
            a(1, 10, 5, 100, TimeLeft::VeryLong), // gone with hours left: gone early
            a(2, 10, 20, 105, TimeLeft::Medium),  // gone in its last band: gone late
            a(3, 10, 10, 110, TimeLeft::Long),    // 10 → 4: six bought
            a(4, 11, 1, 0, TimeLeft::Long),       // bid only: no life
            a(7, 12, 2, 300, TimeLeft::VeryLong), // a cheaper one of its item stood: withdrawn
            a(8, 12, 9, 250, TimeLeft::VeryLong),
        ];
        let curr = vec![
            a(3, 10, 4, 110, TimeLeft::Long),
            a(5, 10, 8, 99, TimeLeft::VeryLong),  // new, the lowest
            a(6, 10, 3, 110, TimeLeft::Long),     // new, 8 cheaper and half of the 4 alike ahead
            a(4, 11, 1, 0, TimeLeft::Long),
            a(8, 12, 9, 250, TimeLeft::VeryLong),
        ];
        let s = step(&prev, T0, &curr, T0 + 3_600, &sales);
        assert_eq!(s.new.len(), 2);
        let (l5, l6) = (&s.new[0], &s.new[1]);
        assert_eq!((l5.auction_id, l5.rel_permille, l5.ahead, l5.length()), (5, 1_000, 0, 24));
        assert_eq!((l6.auction_id, l6.rel_permille, l6.ahead, l6.length()), (6, 1_111, 8 + 2, 8));
        assert_eq!(l6.day_sales, Some(240.0));
        assert_eq!(
            s.gone,
            vec![
                Gone { auction_id: 1, end: LifeEnd::GoneEarly, left: 5, band_last: TimeLeft::VeryLong },
                Gone { auction_id: 2, end: LifeEnd::GoneLate, left: 20, band_last: TimeLeft::Medium },
                Gone { auction_id: 7, end: LifeEnd::Withdrawn, left: 2, band_last: TimeLeft::VeryLong },
            ]
        );
        assert_eq!(s.units, 5 + 6, "gone early and bought from a stack");
        assert_eq!((s.hour, s.seconds), (0, 3_600));
        // The cell: 240 a day (tier 2), the lowest, (0 + 8) / 240 ahead.
        assert_eq!(l5.cell(), Some(Cell { tier: 2, rel: 0, ahead: 2, quarter: 0 }));
        assert_eq!(Cell::from_code(l6.cell().unwrap().code()), l6.cell().unwrap());
    }

    #[test]
    fn outcomes_by_horizon_follow_the_length() {
        let life = |band, end, last: i64, ended: Option<i64>| AuctionLife {
            auction_id: 1,
            item_id: 1,
            quantity: 1,
            left: 1,
            unit_price: 100,
            first_seen: T0,
            last_seen: T0 + last * 3_600,
            band_first: band,
            band_last: band,
            rel_permille: 1_000,
            ahead: 0,
            day_sales: Some(50.0),
            end,
            ended_at: ended.map(|h| T0 + h * 3_600),
        };
        // A 24-hour listing gone early after 5 hours: not within 2, within
        // its length; no 8-hour outcome (that is measured on 8-hour ones).
        let l = life(TimeLeft::VeryLong, LifeEnd::GoneEarly, 4, Some(5));
        assert_eq!(l.outcome(2), Some(false));
        assert_eq!(l.outcome(8), None);
        assert_eq!(l.outcome(24), Some(true));
        assert_eq!(life(TimeLeft::VeryLong, LifeEnd::GoneEarly, 1, Some(2)).outcome(2), Some(true));
        // Expired: never gone early.
        let l = life(TimeLeft::Long, LifeEnd::GoneLate, 7, Some(8));
        assert_eq!((l.outcome(2), l.outcome(8), l.outcome(24)), (Some(false), Some(false), None));
        // Still there after 3 hours: known at 2, not yet at its length.
        let l = life(TimeLeft::VeryLong, LifeEnd::Open, 3, None);
        assert_eq!((l.outcome(2), l.outcome(24)), (Some(false), None));
        // Withdrawn: what it showed until then.
        let l = life(TimeLeft::VeryLong, LifeEnd::Withdrawn, 3, Some(4));
        assert_eq!((l.outcome(2), l.outcome(24)), (Some(false), None));
        // A 2-hour listing tells nothing.
        assert!(HORIZONS.iter().all(|h| life(TimeLeft::Medium, LifeEnd::GoneLate, 1, Some(2)).outcome(*h).is_none()));
        assert_eq!(contributions(&life(TimeLeft::VeryLong, LifeEnd::GoneEarly, 0, Some(1))).len(), 2);
    }

    /// An item with no sale in the week is left out, as in the measure on
    /// every house's auctions the chances are held against.
    #[test]
    fn an_item_nobody_buys_is_in_no_cell() {
        let life = |sales| AuctionLife {
            auction_id: 1,
            item_id: 1,
            quantity: 1,
            left: 1,
            unit_price: 100,
            first_seen: T0,
            last_seen: T0 + 23 * 3_600,
            band_first: TimeLeft::VeryLong,
            band_last: TimeLeft::Short,
            rel_permille: 1_000,
            ahead: 0,
            day_sales: sales,
            end: LifeEnd::GoneLate,
            ended_at: Some(T0 + 24 * 3_600),
        };
        assert_eq!((life(Some(0.0)).cell(), contributions(&life(Some(0.0))).len()), (None, 0));
        assert_eq!(contributions(&life(Some(0.2))).len(), 2, "one sale in five days counts");
        assert_eq!(life(None).cell(), None);
    }

    #[test]
    fn curves_draw_few_cases_toward_every_house_s_measure() {
        let cell = Cell { tier: 1, rel: 0, ahead: 2, quarter: 3 };
        let rows = vec![
            CurveRow { day: 1, horizon: 24, cell, cases: 80, gone: 60 },
            CurveRow { day: 2, horizon: 24, cell: Cell { quarter: 1, ..cell }, cases: 20, gone: 5 },
        ];
        let c = LifeCurves::from_rows(&rows);
        assert_eq!(c.counts(24, cell, false), (100, 65));
        assert_eq!(c.counts(24, cell, true), (80, 60));
        let (p, n) = c.chance(24, cell, 0.5, false);
        assert_eq!(n, 100);
        assert!((p - (65.0 + 20.0 * 0.5) / 120.0).abs() < 1e-12);
        // No case: every house's measure.
        assert_eq!(c.chance(8, cell, 0.3, true).0, 0.3);
        assert_eq!(c.cases(24), 100);
        assert_eq!(LifeCurves::from_rows(&c.to_rows()), c);
    }

    #[test]
    fn the_gate_needs_cases_and_goes_back_after_two_worse_weeks() {
        let day0 = T0 / DAY;
        // A hundred auctions a day whose differences spread by 0.05.
        let score = |d: i64, curves: f64, recon: f64| DayScore {
            day: day0 + d,
            horizon: 2,
            cases: 100,
            curves: curves * 100.0,
            curves_quarter: curves * 100.0,
            recon: recon * 100.0,
            recon_hours: recon * 100.0,
            diff_sq: 100.0 * ((curves - recon).powi(2) + 0.05f64.powi(2)),
            hours_diff_sq: 100.0 * 0.05f64.powi(2),
        };
        let good: Vec<DayScore> = (0..3).map(|d| score(d, 0.15, 0.20)).collect();
        let g = gate(&good, day0 + 3);
        let h = g.horizon(2).unwrap();
        assert!(h.in_use && h.cases == 300 && h.state() == "on", "{h:?}");
        assert!(!g.in_use(8) && g.horizon(8).unwrap().state() == "few");
        assert!(gate(&good[..1], day0 + 1).horizon(2).unwrap().state() == "few");
        // Better at 24 hours too, but never used there.
        let long: Vec<DayScore> = good.iter().map(|s| DayScore { horizon: 24, ..*s }).collect();
        let h = gate(&long, day0 + 3).horizon(24).unwrap().clone();
        assert!(h.beats && !h.in_use && h.state() == "not_used", "{h:?}");
        // Two weeks worse after a good start: back, though the month is
        // better on the whole.
        let mut s: Vec<DayScore> = (0..10).map(|d| score(d, 0.10, 0.30)).collect();
        s.extend((13..27).map(|d| score(d, 0.21, 0.20)));
        let h = gate(&s, day0 + 27).horizon(2).unwrap().clone();
        assert!(h.beats && h.reverted && !h.in_use && h.state() == "reverted", "{h:?}");
        let worse: Vec<DayScore> = (0..5).map(|d| score(d, 0.25, 0.20)).collect();
        assert_eq!(gate(&worse, day0 + 5).horizon(2).unwrap().state(), "worse");
        // Better by less than the noise of the comparison: not proven.
        let noisy: Vec<DayScore> = (0..3).map(|d| DayScore { diff_sq: 100.0 * 0.2f64.powi(2), ..score(d, 0.199, 0.20) }).collect();
        let h = gate(&noisy, day0 + 3).horizon(2).unwrap().clone();
        assert!(h.curves < h.recon && h.diff_high > 0.0 && !h.in_use && h.state() == "worse", "{h:?}");
    }

    #[test]
    fn hours_of_sale_need_every_hour_watched() {
        let rows: Vec<HourRow> = (0..24).map(|h| HourRow { day: 1, hour: h, seconds: 7_200, units: if h >= 18 { 40 } else { 20 } }).collect();
        let r = sale_rhythm(&rows).unwrap();
        assert!((r.iter().sum::<f64>() / 24.0 - 1.0).abs() < 1e-9 && r[20] > r[3]);
        assert!(sale_rhythm(&rows[..23]).is_none());
    }

    #[test]
    fn the_games_ids_are_checked_against_the_feeds() {
        assert_eq!(id_evidence(10, 5, 100, (10, 5, 100)), IdEvidence::Match);
        assert_eq!(id_evidence(10, 5, 100, (10, 5, 101)), IdEvidence::Match, "a copper of rounding");
        assert_eq!(id_evidence(10, 5, 100, (10, 3, 100)), IdEvidence::Unsure);
        assert_eq!(id_evidence(10, 5, 100, (11, 5, 100)), IdEvidence::Contradiction);
        assert_eq!(id_evidence(10, 5, 100, (10, 6, 100)), IdEvidence::Contradiction);
        let mut c = IdCheck::default();
        for _ in 0..4 {
            c.add(IdEvidence::Match);
        }
        assert!(!c.by_id());
        c.add(IdEvidence::Match);
        assert!(c.by_id());
        c.add(IdEvidence::Contradiction);
        assert!(!c.by_id(), "one contradiction keeps the matching by price");
        // By price: the first seen after the post, unclaimed.
        let life = |id: u64, first: i64| AuctionLife {
            auction_id: id,
            item_id: 7,
            quantity: 20,
            left: 20,
            unit_price: 500,
            first_seen: first,
            last_seen: first,
            band_first: TimeLeft::VeryLong,
            band_last: TimeLeft::VeryLong,
            rel_permille: 1_000,
            ahead: 0,
            day_sales: None,
            end: LifeEnd::Open,
            ended_at: None,
        };
        let lives = vec![life(9, T0 - 3_600), life(12, T0 + 3_600), life(11, T0 + 3_600)];
        let mut claimed = HashSet::new();
        assert_eq!(match_by_price(&lives, 7, 20, 500, T0 + 60, &claimed).map(|l| l.auction_id), Some(11));
        claimed.insert(11);
        assert_eq!(match_by_price(&lives, 7, 20, 500, T0 + 60, &claimed).map(|l| l.auction_id), Some(12));
        assert!(match_by_price(&lives, 7, 19, 500, T0 + 60, &claimed).is_none());
    }
}
