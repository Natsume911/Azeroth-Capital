//! Liquidity: how fast an item turns over, and where the player's own
//! auctions stand in the queue of sellers.
//!
//! On the modern auction house buyers take the cheapest units first. An
//! auction is "undercut" when cheaper units are listed after it: they will
//! sell before it. What matters is not only *whether* we are undercut but
//! *how much stock is ahead of us* compared to how much the market buys
//! while our auction is at the front of the queue.
//!
//! On a week of real hourly prices of 60 much-traded items, a listing put
//! one copper under the lowest price was undercut within the hour half of
//! the time, yet stayed at the front (nobody cheaper) for about half of its
//! hours: whoever undercut it sold and was gone. So the units a listing
//! sells are about its hours at the front times the sales of those hours,
//! less the units ahead of it ([`sell_odds`]), with the share of hours at
//! the front read from the item's own hourly history ([`FrontCurve`]) or,
//! without one, from the curve those 60 items share ([`FrontCurve::CLASS`]).

use serde::{Deserialize, Serialize};

use crate::auctions::PriceQuote;
use crate::money::Copper;
use crate::ItemId;

/// Turnover metrics of an item in one market.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Liquidity {
    pub sold_per_day: Option<f64>,
    /// Gold changing hands per day (market value × daily volume), copper.
    pub turnover_per_day: Option<Copper>,
    /// How many days the current supply lasts at the current pace.
    pub days_of_supply: Option<f64>,
    /// Qualitative grade for the UI.
    pub grade: LiquidityGrade,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LiquidityGrade {
    /// Sells many times a day, supply clears within a day or two.
    High,
    Medium,
    /// Rarely sells or supply would take weeks to clear.
    Low,
    Unknown,
}

pub fn liquidity(q: &PriceQuote) -> Liquidity {
    let sold = q.sold_per_day.filter(|s| s.is_finite() && *s >= 0.0);
    let days = sold.filter(|s| *s > 0.0).map(|s| q.quantity as f64 / s);
    let grade = match (sold, days) {
        (Some(s), Some(d)) if s >= 20.0 && d <= 2.0 => LiquidityGrade::High,
        (Some(s), Some(d)) if s >= 2.0 && d <= 10.0 => LiquidityGrade::Medium,
        (Some(_), _) => LiquidityGrade::Low,
        (None, _) => LiquidityGrade::Unknown,
    };
    Liquidity {
        sold_per_day: sold,
        turnover_per_day: sold.map(|s| (s * q.market_value as f64).round() as Copper),
        days_of_supply: days,
        grade,
    }
}

/// Days to sell `quantity` units of an item the market buys `sold_per_day`
/// of, with `listed` units of other sellers already on sale, counting on
/// `share` of the sales. One rule for every page that says it (the stock
/// advice, the trades between houses, the portfolio), so the same units
/// take the same days wherever they are shown: the seller gets the share of
/// the sales the settings give, or more when its units are a larger part of
/// what is on sale (buyers spread over everything listed, and the
/// market clears what is listed now plus these at its own pace). `None`
/// when nobody is seen buying.
pub fn days_to_sell(quantity: u64, sold_per_day: Option<f64>, listed: u64, share: f64) -> Option<f64> {
    let sold = sold_per_day.filter(|s| s.is_finite() && *s > 0.0)?;
    let q = quantity as f64;
    if q <= 0.0 {
        return Some(0.0);
    }
    let own = q / (listed as f64 + q);
    let share = if share.is_finite() { share.clamp(0.0, 1.0) } else { 0.0 };
    Some(q / (sold * share.max(own)))
}

/// One of the player's auctions.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct OwnAuction {
    pub item_id: ItemId,
    pub quantity: u64,
    pub unit_price: Copper,
    /// Hours until it expires, when known.
    pub hours_left: Option<f64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QueueState {
    /// Cheapest seller (alone or tied).
    Leading,
    /// Same price as others: sales are shared.
    Tied,
    /// Cheaper units are listed: they sell first.
    Undercut,
    /// No market data for the item.
    Unknown,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct QueueStatus {
    pub state: QueueState,
    pub market_min: Option<Copper>,
    /// Units listed strictly cheaper than ours (from the order book, or
    /// `None` when only the minimum is known).
    pub units_ahead: Option<u64>,
    /// Other units at exactly our price.
    pub units_tied: Option<u64>,
    /// Days until buyers reach our auction at the current pace.
    pub days_to_reach: Option<f64>,
    /// Probability that our whole auction sells before it expires.
    pub sell_probability: Option<f64>,
    /// Suggested repost unit price (one copper under the cheapest
    /// competitor), when undercut.
    pub suggested_price: Option<Copper>,
}

// ------------------------------------------------------ hours at the front

/// Auction lengths of this client, in hours.
pub const DURATIONS: [u32; 3] = [2, 8, 24];
/// Shares of a listing's hours at the front that [`FrontCurve`] keeps the
/// chance of reaching.
pub const SHARES: [f64; 5] = [0.01, 0.10, 0.25, 0.50, 1.0];
/// Days of an item's own hourly history worth as much as the class curve:
/// the share of hours at the front measured on three days was found again
/// on the next four with a correlation of 0.27, which is `n0 = 3 × 0.73 /
/// 0.27 ≈ 8` days (`capital backtest --liquidity` measures it again).
pub const FRONT_N0_DAYS: f64 = 8.0;

/// How sales spread over the hours of the day (UTC), as a factor of the
/// day's mean: the rhythm of the units on sale on real hourly data, lowest
/// at 07:00 (0.70) and highest at 22:00 (1.27), drawn straight between the
/// two and scaled to a mean of 1. A stand-in until the hours of the sales
/// themselves are measured. The addon holds the same table (`G.RHYTHM`).
pub const RHYTHM: [f64; 24] = [
    1.161, 1.096, 1.032, 0.968, 0.904, 0.839, 0.775, 0.711, 0.749, 0.788, 0.826, 0.865, 0.904, 0.942, 0.981, 1.019, 1.058, 1.096, 1.135, 1.174, 1.212, 1.251, 1.289, 1.225,
];

/// The mean of [`RHYTHM`] over `hours` hours from hour of the day `start`.
pub fn rhythm_over(start: u32, hours: u32) -> f64 {
    rhythm_over_with(&RHYTHM, start, hours)
}

/// The mean of a rhythm of the day (24 factors, UTC) over `hours` hours
/// from hour of the day `start`: [`RHYTHM`], or the hours of sale measured
/// on the house's own auctions ([`crate::lives::sale_rhythm`]).
pub fn rhythm_over_with(rhythm: &[f64; 24], start: u32, hours: u32) -> f64 {
    if hours == 0 {
        return 1.0;
    }
    (0..hours).map(|i| rhythm[((start + i) % 24) as usize]).sum::<f64>() / hours as f64
}

/// The chance that a listing put one copper under the lowest price stays
/// at the front of the queue (nobody cheaper) for at least a share of its
/// hours, by length of the auction.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FrontCurve {
    /// Per duration of [`DURATIONS`]: the chance of being at the front at
    /// least each share of [`SHARES`] of the hours.
    pub at_least: [[f64; 5]; 3],
    /// Days of the item's own hourly history behind it; 0 for the class
    /// curve alone.
    pub days: f64,
}

impl FrontCurve {
    /// What 60 much-traded items shared on a week of real hourly prices
    /// (EU, 3 to 9 December 2026): at least 1 %, 10 %, 25 %, 50 % of the
    /// hours at the front 0.60 / 0.60 / 0.60 / 0.60 of the time over 2 h,
    /// 0.76 / 0.76 / 0.65 / 0.50 over 8 h, 0.90 / 0.78 / 0.69 / 0.51 over 24
    /// h; the chance of every hour is set so that the mean share is the one
    /// measured (0.48, 0.46, 0.49). The "first estimate" of an item with no
    /// hours of its own.
    pub const CLASS: FrontCurve = FrontCurve {
        at_least: [[0.60, 0.60, 0.60, 0.60, 0.12], [0.76, 0.76, 0.65, 0.50, 0.04], [0.90, 0.78, 0.69, 0.51, 0.07]],
        days: 0.0,
    };

    /// The curve of an item from its hourly lowest prices (`minimums`, one
    /// per hour, `None` where not seen): every hour that starts a full day
    /// of history is a listing put one copper under that hour's lowest
    /// price. `None` with fewer than a day of such starts.
    pub fn from_history(minimums: &[Option<Copper>]) -> Option<FrontCurve> {
        let mut shares: [Vec<f64>; 3] = [Vec::new(), Vec::new(), Vec::new()];
        for start in 0..minimums.len().saturating_sub(24) {
            for (k, d) in DURATIONS.iter().enumerate() {
                if let Some(s) = front_share(minimums, start, *d as usize) {
                    shares[k].push(s);
                }
            }
        }
        let hours = minimums.iter().filter(|m| m.is_some()).count();
        FrontCurve::from_shares(&shares, hours)
    }

    /// The curve of the shares of hours at the front of the listings of
    /// each length ([`front_share`]), with `hours_seen` hours of prices
    /// behind them. `None` with fewer than a day of 24-hour listings.
    pub fn from_shares(shares: &[Vec<f64>; 3], hours_seen: usize) -> Option<FrontCurve> {
        if shares[2].len() < 24 {
            return None;
        }
        let mut at_least = [[0.0; 5]; 3];
        for (k, v) in shares.iter().enumerate() {
            for (j, x) in SHARES.iter().enumerate() {
                at_least[k][j] = v.iter().filter(|s| **s >= *x - 1e-9).count() as f64 / v.len().max(1) as f64;
            }
        }
        Some(FrontCurve { at_least, days: hours_seen as f64 / 24.0 })
    }

    /// An item's curve drawn toward the class's: its own days weigh
    /// `days / (days + n0)` (the item's hours are noisy).
    pub fn shrunk(&self, n0: f64) -> FrontCurve {
        self.shrunk_toward(&Self::CLASS, n0)
    }

    /// The same toward another curve: the house's, pooled over its items
    /// ([`FrontCurve::pooled`]), when the house has hours of its own.
    pub fn shrunk_toward(&self, target: &FrontCurve, n0: f64) -> FrontCurve {
        let w = if self.days > 0.0 { self.days / (self.days + n0.max(0.0)) } else { 0.0 };
        let mut at_least = [[0.0; 5]; 3];
        for (k, row) in at_least.iter_mut().enumerate() {
            for (j, v) in row.iter_mut().enumerate() {
                *v = w * self.at_least[k][j] + (1.0 - w) * target.at_least[k][j];
            }
        }
        FrontCurve { at_least, days: self.days }
    }

    /// The curve of a house: its items' curves together, each weighing
    /// its days. `None` without any.
    pub fn pooled<'a>(curves: impl IntoIterator<Item = &'a FrontCurve>) -> Option<FrontCurve> {
        let mut at_least = [[0.0; 5]; 3];
        let mut days = 0.0;
        for c in curves {
            for (row, from) in at_least.iter_mut().zip(&c.at_least) {
                for (v, x) in row.iter_mut().zip(from) {
                    *v += x * c.days;
                }
            }
            days += c.days;
        }
        if days <= 0.0 {
            return None;
        }
        for row in at_least.iter_mut() {
            for v in row.iter_mut() {
                *v /= days;
            }
        }
        Some(FrontCurve { at_least, days })
    }

    fn row(&self, duration_hours: f64) -> [f64; 5] {
        let d = if duration_hours.is_finite() { duration_hours } else { 24.0 };
        let lerp = |a: &[f64; 5], b: &[f64; 5], w: f64| {
            let mut out = [0.0; 5];
            for j in 0..5 {
                out[j] = a[j] + (b[j] - a[j]) * w;
            }
            out
        };
        if d <= 2.0 {
            self.at_least[0]
        } else if d <= 8.0 {
            lerp(&self.at_least[0], &self.at_least[1], (d - 2.0) / 6.0)
        } else if d < 24.0 {
            lerp(&self.at_least[1], &self.at_least[2], (d - 8.0) / 16.0)
        } else {
            self.at_least[2]
        }
    }

    /// The chance of being at the front at least `share` of the hours of a
    /// listing `duration_hours` long (straight between the points kept).
    pub fn survival(&self, duration_hours: f64, share: f64) -> f64 {
        if !share.is_finite() || share <= 0.0 {
            return 1.0;
        }
        if share > 1.0 + 1e-9 {
            return 0.0;
        }
        let row = self.row(duration_hours);
        if share <= SHARES[0] {
            return row[0];
        }
        for j in 1..SHARES.len() {
            if share <= SHARES[j] {
                let w = (share - SHARES[j - 1]) / (SHARES[j] - SHARES[j - 1]);
                return (row[j - 1] + (row[j] - row[j - 1]) * w).clamp(0.0, 1.0);
            }
        }
        row[4]
    }

    /// The mean share of the hours at the front over a listing.
    pub fn mean_share(&self, duration_hours: f64) -> f64 {
        let row = self.row(duration_hours);
        let mut area = row[0] * SHARES[0];
        for j in 1..SHARES.len() {
            area += (row[j - 1] + row[j]) / 2.0 * (SHARES[j] - SHARES[j - 1]);
        }
        area.clamp(0.0, 1.0)
    }
}

/// The share of the `hours` hours after `start` in which a listing put one
/// copper under the lowest price of hour `start` was at the front: nobody
/// was cheaper at that hour's reading. Hours not seen do not count; `None`
/// when the window leaves the history, the start hour has no price or a
/// quarter of the window is missing.
pub fn front_share(minimums: &[Option<Copper>], start: usize, hours: usize) -> Option<f64> {
    let lowest = (*minimums.get(start)?)?;
    if hours == 0 || start + hours >= minimums.len() {
        return None;
    }
    let ask = lowest - 1;
    let (mut seen, mut front) = (0usize, 0usize);
    for m in minimums[start + 1..=start + hours].iter().flatten() {
        seen += 1;
        front += usize::from(*m >= ask);
    }
    (seen * 4 >= hours * 3 && seen > 0).then_some(front as f64 / seen as f64)
}

/// How often the lowest price falls from one hour to the next: the share
/// of the pairs of consecutive hours seen in which it did, and the number
/// of pairs. `None` without a pair.
pub fn undercut_rate(minimums: &[Option<Copper>]) -> Option<(f64, usize)> {
    let (mut pairs, mut falls) = (0usize, 0usize);
    for w in minimums.windows(2) {
        if let (Some(a), Some(b)) = (w[0], w[1]) {
            pairs += 1;
            falls += usize::from(b < a);
        }
    }
    (pairs > 0).then_some((falls as f64 / pairs as f64, pairs))
}

// ------------------------------------------------------------- sell odds

/// How a lot is expected to sell from one listing.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct SellOdds {
    /// The chance the whole lot sells before the listing expires.
    pub p_first: f64,
    /// The share of the lot expected to sell before it expires.
    pub frac_sold: f64,
    /// Hours the lot is expected to take, at the median share of hours at
    /// the front: `(ahead + quantity) / (share × sales an hour)`. `None`
    /// when nobody is seen buying.
    pub hours_p50: Option<f64>,
    /// Listings expected, up to [`crate::fees::MAX_LISTINGS`]: the first,
    /// and one more each time one expires unsold.
    pub listings: f64,
}

/// How `quantity` units listed after `ahead` cheaper units (plus half of
/// those at the same price) sell from one listing of `duration_hours`, at
/// `per_hour` units sold an hour while at the front, and the curve of
/// hours at the front. `correction` multiplies the sales (the player's own
/// record against what was predicted; 1 without one).
///
/// The lot sells out when the hours at the front times the sales of those
/// hours cover the units ahead and the lot: `p = P(share ≥ (ahead + q) /
/// (sales an hour × hours))`, read off the curve. On a simulated market
/// whose truth is known, the rule in use before (a Poisson count of the
/// day's sales, the queue standing still) said 0.97 where 0.69 of the units
/// sold.
/// The chance alone that `quantity` units after `ahead` sell out from one
/// listing of `duration_hours` at `per_hour` sold an hour while at the
/// front ([`sell_odds`]'s `p_first`, without the share sold).
pub fn sell_chance(quantity: u64, ahead: f64, per_hour: f64, curve: &FrontCurve, duration_hours: f64) -> f64 {
    let q = quantity as f64;
    if q <= 0.0 {
        return 1.0;
    }
    let ahead = if ahead.is_finite() { ahead.max(0.0) } else { 0.0 };
    let rate = if per_hour.is_finite() { per_hour.max(0.0) } else { 0.0 };
    let hours = if duration_hours.is_finite() { duration_hours.max(0.0) } else { 0.0 };
    let capacity = rate * hours;
    if capacity <= 0.0 {
        return 0.0;
    }
    curve.survival(hours, (ahead + q) / capacity)
}

pub fn sell_odds(quantity: u64, ahead: f64, per_hour: f64, curve: &FrontCurve, duration_hours: f64, correction: f64) -> SellOdds {
    let q = quantity as f64;
    let ahead = if ahead.is_finite() { ahead.max(0.0) } else { 0.0 };
    let m = if correction.is_finite() && correction > 0.0 { correction } else { 1.0 };
    let rate = if per_hour.is_finite() { per_hour.max(0.0) * m } else { 0.0 };
    let hours = if duration_hours.is_finite() { duration_hours.max(0.0) } else { 0.0 };
    let capacity = rate * hours;
    if q <= 0.0 {
        return SellOdds { p_first: 1.0, frac_sold: 1.0, hours_p50: Some(0.0), listings: 1.0 };
    }
    let (p_first, frac_sold) = if capacity <= 0.0 {
        (0.0, 0.0)
    } else {
        let p = curve.survival(hours, (ahead + q) / capacity);
        // E[min(q, max(0, capacity · share − ahead))] / q, by the curve:
        // the integral over y of P(capacity · share − ahead ≥ y).
        let steps = 40;
        let sum: f64 = (0..steps).map(|i| curve.survival(hours, (ahead + q * (i as f64 + 0.5) / steps as f64) / capacity)).sum();
        (p, (sum / steps as f64).clamp(0.0, 1.0))
    };
    let share = curve.mean_share(24.0).max(0.05);
    let miss = 1.0 - p_first;
    SellOdds {
        p_first,
        frac_sold,
        hours_p50: (rate > 0.0).then_some((ahead + q) / (share * rate)),
        listings: (0..crate::fees::MAX_LISTINGS).map(|k| miss.powi(k)).sum(),
    }
}

/// How soon a lot sells, in a word: within the day (a 24-hour listing
/// sells out 8 times in 10 or more), in two or three listings (5 to 8 in
/// 10) or slow. Labels for the player, not decisions.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Speed {
    WithinDay,
    TwoOrThree,
    Slow,
}

impl Speed {
    pub fn of(p24: f64) -> Speed {
        if p24 >= 0.8 {
            Speed::WithinDay
        } else if p24 >= 0.5 {
            Speed::TwoOrThree
        } else {
            Speed::Slow
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Speed::WithinDay => "within_day",
            Speed::TwoOrThree => "two_or_three",
            Speed::Slow => "slow",
        }
    }
}

// ---------------------------------------------------------------- replay

/// What a lot did, replayed on the hourly lowest prices: listed one copper
/// under the lowest price at `start`, it sells in the hours it is at the
/// front, at the sales of that hour; what expires comes back and is listed
/// again at the next session, up to [`crate::fees::MAX_LISTINGS`] times.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Replay {
    /// Units sold, of the lot.
    pub sold: f64,
    /// Whether the first listing sold the whole lot.
    pub first_sold_out: bool,
    /// Units still on sale when each listing expired, added up: the
    /// deposits lost, in units of one unit's deposit.
    pub expired_units: f64,
    pub listings: u32,
}

/// Replays a lot of `quantity` units of an item whose lowest price was
/// `minimums` hour by hour (index 0 at hour of the day `hour0`, UTC),
/// listed at `start` for `duration` hours, `per_hour` sold an hour while at
/// the front (times [`RHYTHM`]), listed again at the next of `sessions`
/// (hours of the day) after each expiry. `None` when a listing would run
/// past the history.
pub fn replay(minimums: &[Option<Copper>], hour0: u32, start: usize, quantity: f64, per_hour: f64, duration: u32, sessions: &[u32]) -> Option<Replay> {
    replay_measured(minimums, None, hour0, start, quantity, per_hour, duration, sessions)
}

/// [`replay`] on the units sold hour by hour where they were measured
/// (`sales`, aligned with `minimums`): a lot at the front sells what the
/// house sold that hour; an hour not measured falls back to `per_hour`
/// times [`RHYTHM`].
#[allow(clippy::too_many_arguments)]
pub fn replay_measured(minimums: &[Option<Copper>], sales: Option<&[Option<f64>]>, hour0: u32, start: usize, quantity: f64, per_hour: f64, duration: u32, sessions: &[u32]) -> Option<Replay> {
    match replay_partly(minimums, sales, hour0, start, quantity, per_hour, duration, sessions)? {
        (r, None) => Some(r),
        (_, Some(_)) => None,
    }
}

/// [`replay`], keeping a lot whose later listings run past the history:
/// what it did so far, and the units still unsold when the history ended
/// (`None` when it ran its course). `None` when even the first listing
/// does not fit.
#[allow(clippy::too_many_arguments)]
fn replay_partly(minimums: &[Option<Copper>], sales: Option<&[Option<f64>]>, hour0: u32, start: usize, quantity: f64, per_hour: f64, duration: u32, sessions: &[u32]) -> Option<(Replay, Option<f64>)> {
    let mut left = quantity.max(0.0);
    let mut at = start;
    let mut out = Replay { sold: 0.0, first_sold_out: false, expired_units: 0.0, listings: 0 };
    for k in 0..crate::fees::MAX_LISTINGS {
        let Some(ask) = minimums.get(at).copied().flatten().map(|m| m - 1) else {
            return if k == 0 { None } else { Some((out, Some(left))) };
        };
        let end = at + duration as usize;
        if end >= minimums.len() {
            return if k == 0 { None } else { Some((out, Some(left))) };
        }
        out.listings += 1;
        for h in at + 1..=end {
            if left <= 0.0 {
                break;
            }
            if minimums[h].is_some_and(|m| m >= ask) {
                let hour = match sales.and_then(|v| v.get(h).copied().flatten()) {
                    Some(units) => units.max(0.0),
                    None => per_hour * RHYTHM[(hour0 as usize + h) % 24],
                };
                let sell = hour.min(left);
                left -= sell;
                out.sold += sell;
            }
        }
        if left <= 1e-9 {
            out.first_sold_out = k == 0;
            return Some((out, None));
        }
        out.expired_units += left;
        if k + 1 == crate::fees::MAX_LISTINGS {
            break;
        }
        // Back by mail; listed again at the next session after it expired,
        // at the hour that has a price.
        let mut next = end;
        let mut guard = 0;
        while !(sessions.is_empty() || sessions.contains(&(((hour0 as usize + next) % 24) as u32))) || minimums.get(next).copied().flatten().is_none() {
            next += 1;
            guard += 1;
            if guard > 48 || next >= minimums.len() {
                return Some((out, Some(left)));
            }
        }
        at = next;
    }
    Some((out, None))
}

/// Where our auction stands. `own_units_in_book` is how many of the units
/// at our price are ours (they are part of the snapshot too).
pub fn queue_status(a: &OwnAuction, q: Option<&PriceQuote>) -> QueueStatus {
    let Some(q) = q else {
        return QueueStatus {
            state: QueueState::Unknown,
            market_min: None,
            units_ahead: None,
            units_tied: None,
            days_to_reach: None,
            sell_probability: None,
            suggested_price: None,
        };
    };
    let (ahead, tied) = if q.depth.is_empty() {
        (None, None)
    } else {
        let ahead: u64 = q.depth.iter().filter(|l| l.price < a.unit_price).map(|l| l.quantity).sum();
        let at_price: u64 = q.depth.iter().filter(|l| l.price == a.unit_price).map(|l| l.quantity).sum();
        (Some(ahead), Some(at_price.saturating_sub(a.quantity)))
    };
    let state = if q.min_buyout < a.unit_price {
        QueueState::Undercut
    } else if q.min_buyout == a.unit_price && tied.unwrap_or(1) > 0 {
        QueueState::Tied
    } else {
        QueueState::Leading
    };
    let sold = q.sold_per_day.filter(|s| s.is_finite() && *s > 0.0);
    // Units that must sell before ours does: everything cheaper, plus on
    // average half of the units tied with us.
    let before = ahead.map(|x| x as f64 + tied.unwrap_or(0) as f64 / 2.0);
    let days_to_reach = match (before, sold) {
        (Some(b), Some(s)) => Some(b / s),
        (None, Some(_)) if state == QueueState::Leading => Some(0.0),
        _ => None,
    };
    // The chance it sells out in the hours it has left: its hours at the
    // front times the sales of those hours against the units before it
    // and its own ([`sell_odds`], the class curve).
    let sell_probability = match (before.or(if state == QueueState::Leading { Some(0.0) } else { None }), sold) {
        (Some(b), Some(s)) => {
            let hours = a.hours_left.unwrap_or(12.0).max(0.0);
            Some(sell_odds(a.quantity, b, s / 24.0, &FrontCurve::CLASS, hours, 1.0).p_first)
        }
        _ => None,
    };
    let suggested_price = (state == QueueState::Undercut).then(|| (q.min_buyout - 1).max(1));
    QueueStatus {
        state,
        market_min: Some(q.min_buyout),
        units_ahead: ahead,
        units_tied: tied,
        days_to_reach,
        sell_probability,
        suggested_price,
    }
}

/// P(X ≥ k) for X ~ Poisson(λ). Exact summation for moderate λ, normal
/// approximation with continuity correction beyond.
pub fn poisson_at_least(lambda: f64, k: u64) -> f64 {
    if k == 0 {
        return 1.0;
    }
    if !lambda.is_finite() || lambda <= 0.0 {
        return 0.0;
    }
    if lambda > 500.0 {
        let z = (k as f64 - 0.5 - lambda) / lambda.sqrt();
        return (1.0 - normal_cdf(z)).clamp(0.0, 1.0);
    }
    // P(X ≤ k-1) by summing terms in log space.
    let mut term = (-lambda).exp();
    let mut cdf = term;
    for i in 1..k {
        term *= lambda / i as f64;
        cdf += term;
        if term < 1e-300 && i as f64 > lambda {
            break;
        }
    }
    (1.0 - cdf).clamp(0.0, 1.0)
}

/// Standard normal CDF (Abramowitz–Stegun 7.1.26, |error| < 1.5e-7).
pub fn normal_cdf(z: f64) -> f64 {
    let t = 1.0 / (1.0 + 0.327_591_1 * z.abs() / std::f64::consts::SQRT_2);
    let y = 1.0 - (((((1.061_405_429 * t - 1.453_152_027) * t) + 1.421_413_741) * t - 0.284_496_736) * t + 0.254_829_592) * t * (-(z * z) / 2.0).exp();
    if z >= 0.0 {
        0.5 * (1.0 + y)
    } else {
        0.5 * (1.0 - y)
    }
}

// ------------------------------------------------ sold within two days

/// Days a sale is looked at when lines are ranked: the goods are expected
/// to sell within them (the addon's `H.HORIZON`).
pub const SALE_HORIZON_DAYS: f64 = 2.0;
/// What of a day's sales reaches the units posted while others undercut
/// them, and those at a price held over a dump ([`crate::dip`]).
pub const SALE_REACH: f64 = 0.4;
pub const SALE_REACH_HELD: f64 = 0.15;
/// How far the sales that come can be from that, in natural logarithms,
/// and how much further when the sales a day are an estimate from two
/// scans and no unit was seen going yet (less with every unit seen).
pub const SALE_SPREAD: f64 = 2.5;
pub const SALE_UNSEEN: f64 = 5.0;
/// The most counted for what is bought at auction to sell again there: a
/// price far enough under the usual one to be a bargain is often one that
/// falls. Of 536 simulated bargains three in four sold whole within the two
/// days, whatever their sales a day said.
pub const SALE_BARGAIN: f64 = 0.75;

/// The chance that the sales expected, `times` what must sell first, are
/// enough: they come out more or fewer by `spread`.
pub fn enough(times: f64, spread: f64) -> f64 {
    if times.is_nan() || times <= 0.0 {
        return 0.0;
    }
    normal_cdf(times.ln() / spread)
}

/// The chance that `units` all sell within [`SALE_HORIZON_DAYS`] at
/// `sold_per_day`, after `ahead` units a buyer takes first
/// ([`crate::pricing::PriceBook::front`]); `held`: at a price held over a
/// dump; `seen`: the units seen going behind an estimate of the sales from
/// two scans, `None` for a house's own figure. The addon's `H.SaleChance`
/// (`fixtures/parity.lua` `sale_chance`), fitted on simulated markets: of
/// the posts said to sell eight times in ten or more, between eight and
/// nine in ten did.
pub fn sale_chance(sold_per_day: f64, units: f64, ahead: f64, held: bool, seen: Option<f64>) -> f64 {
    let first = units.max(1.0) + ahead.max(0.0);
    let reach = if held { SALE_REACH_HELD } else { SALE_REACH };
    let spread = seen.map_or(SALE_SPREAD, |s| (SALE_SPREAD.powi(2) + SALE_UNSEEN.powi(2) / (1.0 + s.max(0.0))).sqrt());
    enough(sold_per_day * SALE_HORIZON_DAYS * reach / first, spread)
}

// ------------------------------------------- learning from own auctions

/// Pseudo-units of the shifted prior an item's own record weighs against
/// (the value that worked on the simulated market).
pub const SELL_N0: f64 = 20.0;

fn logit(p: f64) -> f64 {
    let p = p.clamp(1e-4, 1.0 - 1e-4);
    (p / (1.0 - p)).ln()
}

fn expit(x: f64) -> f64 {
    1.0 / (1.0 + (-x).exp())
}

/// The chance of selling, learnt from the player's own auctions: one shift
/// on the logit scale for all of them (the market's sales a day are the
/// region's, and the player's habits are his own), then each item's own
/// record, units sold over units posted, weighing [`SELL_N0`] units
/// against the shifted prior. On a simulated market whose truth is known
/// (an order book with undercutting sellers, bots and buyers by the hour,
/// the app's sales a day off by a random factor per item) the share of
/// units sold within a day had a Brier score of 0.15 once the player had
/// about 80 auctions of his own, against 0.24 for the Poisson rule used
/// before and 0.22 for the region's sale rate as it is.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SellCalibration {
    pub shift: f64,
    /// Auctions it was learnt on.
    pub cases: usize,
}

impl SellCalibration {
    /// Fits the shift on `(prior, units sold, units posted)` of every own
    /// auction with an outcome (maximum likelihood over a grid of tenths);
    /// none under 20 auctions.
    pub fn fit(records: &[(f64, u64, u64)]) -> SellCalibration {
        if records.len() < 20 {
            return SellCalibration { shift: 0.0, cases: records.len() };
        }
        let mut best = (f64::NEG_INFINITY, 0.0);
        for step in -30..=30 {
            let a = step as f64 / 10.0;
            let ll: f64 = records
                .iter()
                .map(|(p, sold, posted)| {
                    let q = expit(logit(*p) + a).clamp(1e-6, 1.0 - 1e-6);
                    *sold as f64 * q.ln() + posted.saturating_sub(*sold) as f64 * (1.0 - q).ln()
                })
                .sum();
            if ll > best.0 {
                best = (ll, a);
            }
        }
        SellCalibration { shift: best.1, cases: records.len() }
    }

    /// [`SellCalibration::fit`] with a weight per auction (the short
    /// memory of the player's own results: a result weighs half as much two
    /// weeks on); `cases` counts the auctions.
    pub fn fit_weighted(records: &[(f64, u64, u64, f64)]) -> SellCalibration {
        if records.len() < 20 {
            return SellCalibration { shift: 0.0, cases: records.len() };
        }
        let mut best = (f64::NEG_INFINITY, 0.0);
        for step in -30..=30 {
            let a = step as f64 / 10.0;
            let ll: f64 = records
                .iter()
                .map(|(p, sold, posted, w)| {
                    let q = expit(logit(*p) + a).clamp(1e-6, 1.0 - 1e-6);
                    w * (*sold as f64 * q.ln() + posted.saturating_sub(*sold) as f64 * (1.0 - q).ln())
                })
                .sum();
            if ll > best.0 {
                best = (ll, a);
            }
        }
        SellCalibration { shift: best.1, cases: records.len() }
    }

    /// The chance for an item: the prior shifted, drawn toward the item's
    /// own units sold over units posted.
    pub fn apply(&self, prior: f64, item_sold: u64, item_posted: u64) -> f64 {
        let shifted = expit(logit(prior) + self.shift);
        ((SELL_N0 * shifted + item_sold as f64) / (SELL_N0 + item_posted as f64)).clamp(0.0, 1.0)
    }
}

// ------------------------------------------------- the liquidity backtest

/// What the duration rule would have lost, replayed on the second half of
/// the hours, against the best single length for every item.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DurationRegret {
    pub sessions: u32,
    /// The merchant's price (copper), on a 10 s margin.
    pub vendor: Copper,
    /// Mean net per unit of the rule's choices and of each fixed length.
    pub rule_net: f64,
    pub fixed_net: [f64; 3],
    /// The best fixed length (hours) and the rule's loss against it, as a
    /// share of the margin (negative: the rule did better).
    pub best_fixed: u32,
    pub regret: f64,
    /// How often the rule picked 2, 8 and 24 hours.
    pub picks: [usize; 3],
}

/// `capital backtest --liquidity`: hours at the front and undercuts on a
/// house's stored hourly prices, how steady an item's hours at the front
/// are between two halves of the period, the chance of selling out
/// predicted on the first half against what the second half replays, and
/// the duration rule against the best fixed length.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct LiquidityBacktest {
    pub items: usize,
    pub hours: usize,
    pub first: Option<i64>,
    pub last: Option<i64>,
    /// Share of the pairs of hours in which the lowest price fell.
    pub undercut_share: f64,
    /// Hours between two undercuts of the median item.
    pub median_hours_between_undercuts: f64,
    /// Mean share of hours at the front over 2, 8 and 24 hours.
    pub front: [f64; 3],
    /// Correlation over the items of their hours at the front in the two
    /// halves, and how many items had both.
    pub halves_correlation: Option<f64>,
    pub halves_items: usize,
    /// The weight of the class curve, in days of an item's own hours:
    /// `n (1 − r) / r` (the default when the correlation is not positive).
    pub n0_days: f64,
    /// Listings of 8 and 24 hours replayed on the second half: Brier of the
    /// chance of selling out from the first half's curve, of the rule used
    /// before (a Poisson count of the day's sales), and of the first
    /// half's base rate.
    pub sell_cases: usize,
    pub brier: f64,
    pub brier_poisson: f64,
    pub brier_base: f64,
    /// Largest gap between the predicted and the replayed share, over the
    /// fifths of prediction with 200 cases or more ([`reliability_gap`]).
    pub reliability_gap: Option<f64>,
    pub regret: Vec<DurationRegret>,
    /// The house's curve on the first half, pooled over its items.
    pub house_curve: Option<FrontCurve>,
    /// Whether the replays followed the units sold hour by hour as measured
    /// (each item's sales a day then its first half's).
    #[serde(default)]
    pub measured_sales: bool,
}

fn pearson(a: &[f64], b: &[f64]) -> Option<f64> {
    let n = a.len().min(b.len());
    if n < 3 {
        return None;
    }
    let (ma, mb) = (a.iter().sum::<f64>() / n as f64, b.iter().sum::<f64>() / n as f64);
    let (mut sab, mut saa, mut sbb) = (0.0, 0.0, 0.0);
    for i in 0..n {
        sab += (a[i] - ma) * (b[i] - mb);
        saa += (a[i] - ma).powi(2);
        sbb += (b[i] - mb).powi(2);
    }
    (saa > 0.0 && sbb > 0.0).then(|| sab / (saa * sbb).sqrt())
}

/// Mean share of hours at the front of 24-hour listings started in
/// `from..to`.
fn mean_front(minimums: &[Option<Copper>], from: usize, to: usize) -> Option<f64> {
    let v: Vec<f64> = (from..to).filter_map(|s| front_share(minimums, s, 24)).collect();
    (v.len() >= 12).then(|| v.iter().sum::<f64>() / v.len() as f64)
}

/// The largest gap between the chance predicted and the share that sold
/// out, over the fifths of prediction (0 to 0.2, …, 0.8 to 1) with 200
/// cases or more: `(predicted, outcome)` pairs, the outcome 0 or 1.
pub fn reliability_gap(cases: &[(f64, f64)]) -> Option<f64> {
    let mut gap: Option<f64> = None;
    for bin in 0..5 {
        let (lo, hi) = (bin as f64 * 0.2, if bin == 4 { 1.01 } else { (bin + 1) as f64 * 0.2 });
        let (mut n, mut p, mut y) = (0usize, 0.0, 0.0);
        for (pi, yi) in cases.iter().filter(|c| c.0 >= lo && c.0 < hi) {
            n += 1;
            p += pi;
            y += yi;
        }
        if n >= 200 {
            let g = ((p - y) / n as f64).abs();
            gap = Some(gap.map_or(g, |x: f64| x.max(g)));
        }
    }
    gap
}

/// How much an item's own hours at the front are its own: the correlation
/// over the items of their mean share in the two halves of `hours`, the
/// items that had both, and the weight of the class (or house) curve in
/// days of an item's own hours, `n (1 − r) / r` (the default when the
/// correlation is not positive).
fn halves_weight<'a>(series: impl IntoIterator<Item = &'a [Option<Copper>]>, hours: usize) -> (Option<f64>, usize, f64) {
    let half = hours / 2;
    let (mut a, mut b) = (Vec::new(), Vec::new());
    for v in series {
        if let (Some(x), Some(y)) = (mean_front(v, 0, half.saturating_sub(24)), mean_front(v, half, hours.saturating_sub(24))) {
            a.push(x);
            b.push(y);
        }
    }
    let c = pearson(&a, &b);
    let n0 = match c.filter(|c| *c > 0.0) {
        Some(c) => (half as f64 / 24.0 * (1.0 - c) / c).clamp(1.0, 60.0),
        None => FRONT_N0_DAYS,
    };
    (c, a.len(), n0)
}

/// Runs the liquidity test on hourly lowest prices: `series` per item, one
/// slot per hour from `first_at` (hour of the day `hour0`, UTC), `None`
/// where not seen. A lot is a tenth (`share`) of the item's sales a day.
pub fn liquidity_backtest(series: &std::collections::BTreeMap<ItemId, Vec<Option<Copper>>>, hour0: u32, first_at: i64, sold_per_day: &std::collections::HashMap<ItemId, f64>, share: f64) -> LiquidityBacktest {
    run_liquidity_backtest(series, hour0, first_at, sold_per_day, share, None)
}

/// [`liquidity_backtest`] on the units sold hour by hour as measured
/// (`sales`, aligned with `series`; `None` where an hour was not observed):
/// every replay sells what the house sold that hour while the lot is at
/// the front, and an item's sales a day are its measured mean over the
/// first half (what was known when the chances were predicted).
pub fn liquidity_backtest_measured(
    series: &std::collections::BTreeMap<ItemId, Vec<Option<Copper>>>,
    hour0: u32,
    first_at: i64,
    sales: &std::collections::BTreeMap<ItemId, Vec<Option<f64>>>,
    share: f64,
) -> LiquidityBacktest {
    let hours = series.values().map(Vec::len).max().unwrap_or(0);
    let half = hours / 2;
    let sold: std::collections::HashMap<ItemId, f64> = sales
        .iter()
        .filter_map(|(item, v)| {
            let seen: Vec<f64> = v.iter().take(half).flatten().copied().collect();
            (seen.len() >= 24).then(|| (*item, seen.iter().sum::<f64>() / seen.len() as f64 * 24.0))
        })
        .collect();
    run_liquidity_backtest(series, hour0, first_at, &sold, share, Some(sales))
}

fn run_liquidity_backtest(
    series: &std::collections::BTreeMap<ItemId, Vec<Option<Copper>>>,
    hour0: u32,
    first_at: i64,
    sold_per_day: &std::collections::HashMap<ItemId, f64>,
    share: f64,
    measured: Option<&std::collections::BTreeMap<ItemId, Vec<Option<f64>>>>,
) -> LiquidityBacktest {
    let hours = series.values().map(Vec::len).max().unwrap_or(0);
    let usable: Vec<(ItemId, &Vec<Option<Copper>>, f64)> = series
        .iter()
        .filter_map(|(item, v)| {
            let sold = sold_per_day.get(item).copied().filter(|s| s.is_finite() && *s > 0.0)?;
            (v.iter().filter(|m| m.is_some()).count() >= 72).then_some((*item, v, sold))
        })
        .collect();
    let sales_of = |item: &ItemId| measured.and_then(|m| m.get(item)).map(Vec::as_slice);
    let mut r = LiquidityBacktest { items: usable.len(), hours, n0_days: FRONT_N0_DAYS, measured_sales: measured.is_some(), ..Default::default() };
    if usable.is_empty() {
        return r;
    }
    r.first = Some(first_at);
    r.last = Some(first_at + (hours as i64 - 1) * 3_600);
    let (mut pairs, mut falls) = (0usize, 0usize);
    let mut between = Vec::new();
    for (_, v, _) in &usable {
        if let Some((rate, n)) = undercut_rate(v) {
            pairs += n;
            falls += (rate * n as f64).round() as usize;
            if rate > 0.0 {
                between.push(1.0 / rate);
            }
        }
    }
    r.undercut_share = falls as f64 / pairs.max(1) as f64;
    between.sort_by(|a, b| a.total_cmp(b));
    r.median_hours_between_undercuts = between.get(between.len() / 2).copied().unwrap_or(0.0);
    for (k, d) in DURATIONS.iter().enumerate() {
        let v: Vec<f64> = usable.iter().flat_map(|(_, m, _)| (0..m.len()).filter_map(|s| front_share(m, s, *d as usize))).collect();
        r.front[k] = v.iter().sum::<f64>() / v.len().max(1) as f64;
    }

    // Two halves: is an item's share of hours at the front its own?
    let half = hours / 2;
    (r.halves_correlation, r.halves_items, r.n0_days) = halves_weight(usable.iter().map(|u| u.1.as_slice()), hours);

    // The chance of selling out: predicted from the first half, replayed
    // on the second.
    let mut cases: Vec<(f64, f64, f64, f64)> = Vec::new(); // (curve, poisson, base, outcome)
    let mut base_n = (0usize, 0usize);
    let mut curves = Vec::new();
    // Each item's first-half curve, drawn toward the house's (pooled over
    // the items), itself the class's when the house has no hours.
    let own: Vec<Option<FrontCurve>> = usable.iter().map(|(_, v, _)| FrontCurve::from_history(&v[..half.min(v.len())])).collect();
    let house = FrontCurve::pooled(own.iter().flatten()).unwrap_or(FrontCurve::CLASS);
    r.house_curve = Some(house.clone());
    for ((item, v, sold), own) in usable.iter().zip(&own) {
        let first: Vec<Option<Copper>> = v[..half.min(v.len())].to_vec();
        let curve = own.as_ref().map(|c| c.shrunk_toward(&house, r.n0_days)).unwrap_or_else(|| house.clone());
        let q = (sold * share).round().max(1.0);
        for s in 0..half.saturating_sub(24) {
            if let Some(rp) = replay_measured(&first, sales_of(item), hour0, s, q, sold / 24.0, 24, &[]) {
                base_n.0 += 1;
                base_n.1 += usize::from(rp.first_sold_out);
            }
        }
        curves.push(curve);
    }
    let base = base_n.1 as f64 / base_n.0.max(1) as f64;
    for ((item, v, sold), curve) in usable.iter().zip(&curves) {
        let q = (sold * share).round().max(1.0);
        for d in [8u32, 24] {
            for s in half..hours.saturating_sub(d as usize) {
                let Some(rp) = replay_measured(v, sales_of(item), hour0, s, q, sold / 24.0, d, &[]) else { continue };
                let at = (hour0 + s as u32) % 24;
                let p = sell_odds(q as u64, 0.0, sold / 24.0 * rhythm_over(at, d), curve, f64::from(d), 1.0).p_first;
                let pois = poisson_at_least(sold * f64::from(d) / 24.0, q as u64);
                cases.push((p, pois, base, if rp.first_sold_out { 1.0 } else { 0.0 }));
            }
        }
    }
    r.sell_cases = cases.len();
    if !cases.is_empty() {
        let n = cases.len() as f64;
        r.brier = cases.iter().map(|c| (c.0 - c.3).powi(2)).sum::<f64>() / n;
        r.brier_poisson = cases.iter().map(|c| (c.1 - c.3).powi(2)).sum::<f64>() / n;
        r.brier_base = cases.iter().map(|c| (c.2 - c.3).powi(2)).sum::<f64>() / n;
        r.reliability_gap = reliability_gap(&cases.iter().map(|c| (c.0, c.3)).collect::<Vec<_>>());
    }

    // The duration rule against the best fixed length, on a 10 s margin.
    let margin = 1_000.0;
    for sessions in [1u32, 3] {
        let hours_of = crate::duration::session_hours(sessions);
        for vendor in [100i64, 500, 2_000] {
            let mut fixed = [0.0f64; 3];
            let mut rule = 0.0f64;
            let mut picks = [0usize; 3];
            let mut counted = 0usize;
            for ((item, v, sold), curve) in usable.iter().zip(&curves) {
                let q = (sold * share).round().max(1.0);
                let (mut item_fixed, mut item_rule, mut n) = ([0.0f64; 3], 0.0f64, 0usize);
                for s in half..hours {
                    let at = (hour0 + s as u32) % 24;
                    if !hours_of.contains(&at) {
                        continue;
                    }
                    let nets: Vec<Option<f64>> = DURATIONS
                        .iter()
                        .enumerate()
                        .map(|(k, d)| {
                            replay_measured(v, sales_of(item), hour0, s, q, sold / 24.0, *d, &hours_of)
                                .map(|rp| (margin * rp.sold - crate::duration::FACTION_RATES[k] * vendor as f64 * rp.expired_units) / q)
                        })
                        .collect();
                    if nets.iter().any(Option::is_none) {
                        continue;
                    }
                    let lot = crate::duration::LotToSell {
                        margin,
                        vendor: vendor as f64,
                        rates: crate::duration::FACTION_RATES,
                        quantity: q as u64,
                        ahead: 0.0,
                        sold_per_day: *sold,
                        curve,
                        sessions: &hours_of,
                        now_hour: at,
                        correction: 1.0,
                    };
                    let best = crate::duration::pick_duration(&lot).best;
                    let k = DURATIONS.iter().position(|d| *d == best).unwrap_or(2);
                    picks[k] += 1;
                    for j in 0..3 {
                        item_fixed[j] += nets[j].unwrap_or(0.0);
                    }
                    item_rule += nets[k].unwrap_or(0.0);
                    n += 1;
                }
                if n > 0 {
                    for j in 0..3 {
                        fixed[j] += item_fixed[j] / n as f64;
                    }
                    rule += item_rule / n as f64;
                    counted += 1;
                }
            }
            if counted == 0 {
                continue;
            }
            let c = counted as f64;
            let fixed_net = [fixed[0] / c, fixed[1] / c, fixed[2] / c];
            let bk = (0..3).max_by(|x, y| fixed_net[*x].total_cmp(&fixed_net[*y])).unwrap_or(2);
            r.regret.push(DurationRegret {
                sessions,
                vendor,
                rule_net: rule / c,
                fixed_net,
                best_fixed: DURATIONS[bk],
                regret: (fixed_net[bk] - rule / c) / margin,
                picks,
            });
        }
    }
    r
}

pub mod sales;
pub mod sim;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn one_rule_for_the_days_to_sell() {
        // 100 sold a day, 300 listed by others, 50 of ours: a tenth of the
        // sales would take 5 days, but ours are a seventh of what is on
        // sale: 3.5 days (the market clears the 350 at 100 a day).
        assert!((days_to_sell(50, Some(100.0), 300, 0.10).unwrap() - 3.5).abs() < 1e-9);
        // A few units among many: the share of the sales decides.
        assert!((days_to_sell(30, Some(100.0), 3_000, 0.10).unwrap() - 3.0).abs() < 1e-9);
        assert_eq!(days_to_sell(0, Some(100.0), 300, 0.10), Some(0.0));
        assert_eq!(days_to_sell(5, None, 300, 0.10), None);
        assert_eq!(days_to_sell(5, Some(0.0), 300, 0.10), None);
        // Nothing else on sale: all of the sales.
        assert!((days_to_sell(20, Some(10.0), 0, 0.10).unwrap() - 2.0).abs() < 1e-9);
    }
    use crate::auctions::PriceLevel;
    use crate::crafting::fixtures::quote;

    #[test]
    fn grades_liquidity() {
        let q = quote(1, 100, 110, 30, Some(60.0));
        let l = liquidity(&q);
        assert_eq!(l.grade, LiquidityGrade::High);
        assert_eq!(l.turnover_per_day, Some(6_600));
        assert!((l.days_of_supply.unwrap() - 0.5).abs() < 1e-9);
        assert_eq!(liquidity(&quote(1, 100, 110, 500, Some(1.0))).grade, LiquidityGrade::Low);
        assert_eq!(liquidity(&quote(1, 100, 110, 5, None)).grade, LiquidityGrade::Unknown);
    }

    #[test]
    fn detects_undercut_and_queue() {
        let mut q = quote(1, 90, 100, 40, Some(24.0));
        q.depth = vec![
            PriceLevel { price: 90, quantity: 10 },
            PriceLevel { price: 95, quantity: 6 },
            PriceLevel { price: 100, quantity: 24 }, // 20 ours + 4 others
        ];
        let a = OwnAuction { item_id: 1, quantity: 20, unit_price: 100, hours_left: Some(12.0) };
        let s = queue_status(&a, Some(&q));
        assert_eq!(s.state, QueueState::Undercut);
        assert_eq!(s.units_ahead, Some(16));
        assert_eq!(s.units_tied, Some(4));
        // 16 + 2 units before ours at 1 per hour → 18 hours.
        assert!((s.days_to_reach.unwrap() - 0.75).abs() < 1e-9);
        // 12 h ≈ 12 expected sales, we need 38: practically impossible.
        assert!(s.sell_probability.unwrap() < 0.001);
        assert_eq!(s.suggested_price, Some(89));
    }

    #[test]
    fn leading_auction_sells_likely() {
        let mut q = quote(1, 80, 85, 10, Some(48.0));
        q.depth = vec![PriceLevel { price: 80, quantity: 5 }, PriceLevel { price: 120, quantity: 5 }];
        let a = OwnAuction { item_id: 1, quantity: 5, unit_price: 80, hours_left: Some(24.0) };
        let s = queue_status(&a, Some(&q));
        assert_eq!(s.state, QueueState::Leading);
        assert_eq!(s.units_ahead, Some(0));
        // 48 a day, 5 of ours at the front: a tenth of a day's sales sells
        // out when the auction is at the front a tenth of its hours, about
        // 8 times in 10 (a Poisson count of the day's sales said 0.99+).
        let p = s.sell_probability.unwrap();
        assert!((0.75..0.85).contains(&p), "{p}");
        assert_eq!(s.suggested_price, None);
        assert_eq!(queue_status(&a, None).state, QueueState::Unknown);
    }

    #[test]
    fn tied_and_without_depth() {
        let q = quote(1, 100, 100, 10, Some(10.0));
        let a = OwnAuction { item_id: 1, quantity: 1, unit_price: 100, hours_left: None };
        assert_eq!(queue_status(&a, Some(&q)).state, QueueState::Tied);
        let a2 = OwnAuction { unit_price: 150, ..a };
        let s = queue_status(&a2, Some(&q));
        assert_eq!(s.state, QueueState::Undercut);
        assert_eq!(s.units_ahead, None, "unknown without depth");
    }

    #[test]
    fn hours_at_the_front_on_built_hourly_series() {
        // Never at the front: someone goes under every hour. Always: the
        // lowest price stands. Half: it falls every other hour and comes
        // back.
        let never: Vec<Option<Copper>> = (0..96).map(|h| Some(10_000 - h * 10)).collect();
        let always: Vec<Option<Copper>> = vec![Some(10_000); 96];
        let half: Vec<Option<Copper>> = (0..96).map(|h| Some(if h % 2 == 1 { 9_000 } else { 10_000 })).collect();
        assert_eq!(front_share(&never, 0, 24), Some(0.0));
        assert_eq!(front_share(&always, 0, 24), Some(1.0));
        assert_eq!(front_share(&half, 0, 24), Some(0.5), "posted at an hour at 1s: under it every other hour");
        assert_eq!(undercut_rate(&never), Some((1.0, 95)));
        assert_eq!(undercut_rate(&always), Some((0.0, 95)));
        // Hours not seen do not count, up to a quarter of the window; past
        // that, no answer.
        let mut gaps = always.clone();
        for h in gaps.iter_mut().take(7).skip(1) {
            *h = None;
        }
        assert_eq!(front_share(&gaps, 0, 24), Some(1.0));
        for h in gaps.iter_mut().take(25).skip(1) {
            *h = None;
        }
        assert_eq!(front_share(&gaps, 0, 24), None);
        // The curves the series give, and the lot replayed on them: 10
        // units at 2 an hour (times the day's rhythm).
        let c = FrontCurve::from_history(&always).unwrap();
        assert!(c.at_least.iter().all(|row| row.iter().all(|v| (*v - 1.0).abs() < 1e-12)));
        assert_eq!(FrontCurve::from_history(&never).unwrap().at_least[2], [0.0; 5]);
        let r = replay(&always, 0, 0, 10.0, 2.0, 24, &[]).unwrap();
        assert!(r.first_sold_out && (r.sold - 10.0).abs() < 1e-9 && r.expired_units == 0.0 && r.listings == 1);
        let r = replay(&never, 0, 0, 10.0, 2.0, 8, &[0]).unwrap();
        assert!(!r.first_sold_out && r.sold == 0.0 && r.listings == 3 && (r.expired_units - 30.0).abs() < 1e-9, "{r:?}");
        let r = replay(&half, 0, 0, 10.0, 2.0, 8, &[0]).unwrap();
        assert!(r.sold > 0.0 && r.sold <= 10.0, "{r:?}");
        // The curve drawn toward the class's by its days.
        let shrunk = c.shrunk(FRONT_N0_DAYS);
        let w = c.days / (c.days + FRONT_N0_DAYS);
        assert!((shrunk.at_least[2][0] - (w + (1.0 - w) * FrontCurve::CLASS.at_least[2][0])).abs() < 1e-12);
        // The class curve's mean share is the one measured.
        assert!((FrontCurve::CLASS.mean_share(24.0) - 0.49).abs() < 0.02 && (FrontCurve::CLASS.mean_share(8.0) - 0.46).abs() < 0.02);
    }

    #[test]
    fn the_chance_of_a_lot_comes_from_its_hours_at_the_front() {
        // A tenth of a day's sales, alone at the front: sells out when it
        // is at the front a tenth of a 24-hour listing (0.78 of the time).
        let o = sell_odds(10, 0.0, 100.0 / 24.0, &FrontCurve::CLASS, 24.0, 1.0);
        assert!((o.p_first - 0.78).abs() < 1e-9 && o.frac_sold > o.p_first);
        assert!((o.hours_p50.unwrap() - 10.0 / (FrontCurve::CLASS.mean_share(24.0) * 100.0 / 24.0)).abs() < 1e-9);
        // More ahead, less chance; nobody buying, none.
        assert!(sell_odds(10, 200.0, 100.0 / 24.0, &FrontCurve::CLASS, 24.0, 1.0).p_first < o.p_first);
        assert_eq!(sell_odds(10, 0.0, 0.0, &FrontCurve::CLASS, 24.0, 1.0).p_first, 0.0);
        assert_eq!(Speed::of(0.8), Speed::WithinDay);
        assert_eq!(Speed::of(0.5), Speed::TwoOrThree);
        assert_eq!(Speed::of(0.49), Speed::Slow);
        // The own record: a market that sells less than the prior says
        // shifts it down.
        let records: Vec<(f64, u64, u64)> = (0..40).map(|_| (0.8, 4, 10)).collect();
        let cal = SellCalibration::fit(&records);
        assert!(cal.shift < 0.0 && cal.cases == 40);
        assert!((cal.apply(0.8, 0, 0) - 0.4).abs() < 0.05, "{}", cal.apply(0.8, 0, 0));
        assert_eq!(SellCalibration::fit(&records[..10]).shift, 0.0, "too few");
    }

    #[test]
    fn poisson_and_normal() {
        assert!((poisson_at_least(2.0, 1) - (1.0 - (-2.0f64).exp())).abs() < 1e-12);
        assert_eq!(poisson_at_least(0.0, 3), 0.0);
        assert_eq!(poisson_at_least(5.0, 0), 1.0);
        assert!((poisson_at_least(1_000.0, 1_000) - 0.5).abs() < 0.02);
        assert!((normal_cdf(0.0) - 0.5).abs() < 1e-7);
        assert!((normal_cdf(1.96) - 0.975).abs() < 1e-3);
    }
}

#[cfg(test)]
mod measured_tests {
    use super::*;

    #[test]
    fn a_replay_sells_what_was_measured_each_hour() {
        let at_front: Vec<Option<Copper>> = vec![Some(100); 30];
        // Measured: nothing for two hours, then 3 an hour; one hour not
        // observed falls back to the rate.
        let mut sales: Vec<Option<f64>> = vec![Some(0.0), Some(0.0), Some(0.0)];
        sales.extend(std::iter::repeat(Some(3.0)).take(27));
        sales[5] = None;
        let r = replay_measured(&at_front, Some(&sales), 0, 0, 7.0, 10.0, 8, &[]).unwrap();
        assert!(r.first_sold_out);
        assert!((r.sold - 7.0).abs() < 1e-9);
        // The same lot on the rate alone sells within the first hour.
        let fast = replay(&at_front, 0, 0, 7.0, 10.0, 8, &[]).unwrap();
        assert!(fast.first_sold_out);
        // Nothing measured: nothing sold, the deposit lost.
        let none: Vec<Option<f64>> = vec![Some(0.0); 30];
        let r = replay_measured(&at_front, Some(&none), 0, 0, 7.0, 10.0, 8, &[]).unwrap();
        assert!(!r.first_sold_out && r.sold == 0.0 && r.expired_units > 0.0);
    }
}
