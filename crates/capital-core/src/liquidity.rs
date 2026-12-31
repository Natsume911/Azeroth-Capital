//! Liquidity: how fast an item turns over, and where the player's own
//! auctions stand in the queue of sellers.
//!
//! On the modern auction house buyers take the cheapest units first. An
//! auction is "undercut" when cheaper units are listed after it: they will
//! sell before it. What matters is not only *whether* we are undercut but
//! *how much stock is ahead of us* compared to how much the market buys
//! while our auction is at the front of the queue.
//!
//! What a lot does at the front was read off real auctions: one in 32 of
//! those put at the lowest price of their item at the 36 houses of the game
//! from 27 to 29 December 2026, followed hour by hour until they went
//! (284,000 of them over two hours, 70,000 over a day). Whether one is gone
//! before its time comes down to two things, one formula for every length
//! and every item: the units to sell over the sales of the listing's hours,
//! and how many the item sells a day ([`sells_out`]).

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
/// The share of a day's hours a listing one copper under the lowest price
/// is at the front (nobody cheaper), over 60 much-traded items on a week of
/// real hourly prices (EU, 3 to 9 December 2026).
pub const USUAL_FRONT: f64 = 0.49;
/// Days of an item's own hourly history worth as much as [`USUAL_FRONT`]:
/// the share measured on three days was found again on the next four with a
/// correlation of 0.27, which is `n0 = 3 × 0.73 / 0.27 ≈ 8` days.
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

/// The mean share of a day's hours at the front of the listings started at
/// every hour of an item's hourly lowest prices (`None` where not seen),
/// drawn toward [`USUAL_FRONT`] by the days seen: what the item's page says
/// of its queue. `None` with fewer than a day of such starts. The chance of
/// selling does not use it: on 13,000 real auctions of 27 December 2026 the
/// item's own share said nothing the two figures of [`sells_out`] did not
/// (squared error 0.199 with and without it).
pub fn front_of_item(minimums: &[Option<Copper>]) -> Option<f64> {
    let v: Vec<f64> = (0..minimums.len()).filter_map(|s| front_share(minimums, s, 24)).collect();
    if v.len() < 24 {
        return None;
    }
    let days = minimums.iter().flatten().count() as f64 / 24.0;
    let own = v.iter().sum::<f64>() / v.len() as f64;
    Some((days * own + FRONT_N0_DAYS * USUAL_FRONT) / (days + FRONT_N0_DAYS))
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

/// The three figures of [`sells_out`].
pub const ODDS: f64 = 4.0;
pub const ODDS_LOAD: f64 = 0.5;
pub const ODDS_PACE: f64 = 0.155;

/// The chance that a listing at the front of the queue sells whole before
/// its time is up: `ahead` and `own` are the units before it and its own,
/// each over the sales of its hours (their sum is the load), `sold_per_day`
/// how many the item sells a day, `above` its price over the first real one
/// (1 at the front).
/// `1 / (1 + 4 · √load · sold_per_day^−0.155 · (1 + ln(above) · ahead))`.
///
/// An item that sells 300 a day: a hundredth of the sales of the time goes
/// 86 times in 100, a tenth 66, all of them 38, ten times as many 16. The
/// curve is far from "the sales of the hours at the front cover the lot": a
/// good part of the small lots stays there (somebody goes under, the buyers
/// come for something else), and a good part of the large ones goes, bought
/// whole by one buyer.
///
/// Fitted on half of the 36 houses and read on the other half, both ways:
/// by lengths of 2, 8 and 24 hours, sales a day and load, what it says is
/// 2, 3 and 3 points from what came; the curve of hours at the front used
/// before was 15, 13 and 11 points off (it said 0 for a lot larger than the
/// sales of its hours: almost one in five went). On the day after, 30
/// December, it was 4 points off over two hours and 2 over eight, against
/// 18 and 13. An auction withdrawn cannot be told from one bought: those
/// with two days of sales before them went at 0.6 % in the first hour,
/// growing as the root of the time, and that much was taken off before the
/// fit.
///
/// Above the lowest price the units ahead are not all of the queue: others
/// go on listing under it. On 124,000 auctions listed above the lowest price
/// on 27 December (whole books, two hours later; half of the houses to fit,
/// half to check), one 25 to 50 % above with two to ten times the sales of
/// its hours before it went 14 times in 100, where the units alone say 31;
/// at five times the lowest price, 4. With little before it the price
/// changes nothing: the price weighs with the units before it, not with the
/// lot itself (a lot alone behind one unit of bait is at the front). The
/// addon has the same (Guard.lua `G.SellsOut`, checked against
/// `fixtures/parity.lua`).
pub fn sells_out(ahead: f64, own: f64, sold_per_day: f64, above: f64) -> f64 {
    if ahead.is_nan() || own.is_nan() || sold_per_day.is_nan() {
        return 0.0;
    }
    let ahead = ahead.max(0.0);
    let load = ahead + own.max(0.0);
    let queue = over(above).map_or(1.0, |o| 1.0 + o * ahead);
    1.0 / (1.0 + ODDS * load.powf(ODDS_LOAD) * sold_per_day.max(0.5).powf(-ODDS_PACE) * queue)
}

/// How far a price stands above the first one, in natural logarithms;
/// `None` at it or under.
fn over(above: f64) -> Option<f64> {
    (above > 1.0).then(|| above.min(1e9).ln())
}

/// The load that sells out half of the times ([`sells_out`] 0.5), `c` the
/// logarithm of the price over the first one times the part of the load
/// ahead: its root `y` solves `c·y³ + y = m` (Newton, from the right of it).
fn even_load(sold_per_day: f64, c: f64) -> f64 {
    let m = sold_per_day.max(0.5).powf(ODDS_PACE) / ODDS;
    let mut y = m;
    if c > 0.0 {
        for _ in 0..30 {
            y -= (c * y * y * y + y - m) / (3.0 * c * y * y + 1.0);
        }
    }
    y.powf(1.0 / ODDS_LOAD)
}

/// The usual lot, as a share of a day's sales: what a price said without a
/// quantity counts on being sold with.
pub const USUAL_LOT: f64 = 0.10;

/// The chance that a unit of a lot of `quantity` put at the first price for
/// a day sells before the listing expires: the mean over the lot, each unit
/// waiting for those before it and itself ([`sells_out`]). A lot counts as
/// the usual one at least ([`USUAL_LOT`]), so that one unit and a stack are
/// worth the same a unit; held between 0.05 and 0.95.
///
/// On the auctions of 27 December 2026 the goods this sends to the auction
/// house and the guess used before (the sales a day over themselves and the
/// units on sale) sent to a merchant, 6 in 100 of those a merchant buys,
/// sold from the lowest price 33 times in 100 within two hours, where the
/// curve said 27. The addon has the same (Guard.lua `G.SellThrough`,
/// checked against `fixtures/parity.lua`).
pub fn lot_sells(quantity: u64, sold_per_day: f64) -> f64 {
    if !(sold_per_day.is_finite() && sold_per_day > 0.0) {
        return 0.05;
    }
    let q = (quantity as f64).max(sold_per_day * USUAL_LOT).max(1.0);
    let c = ODDS * sold_per_day.max(0.5).powf(-ODDS_PACE);
    // The integral of 1 / (1 + c·√x) from 0 to x.
    let upto = |x: f64| {
        let z = c * x.sqrt();
        2.0 / (c * c) * (z - z.ln_1p())
    };
    let mean = (upto((q + 0.5) / sold_per_day) - upto(0.5 / sold_per_day)) * sold_per_day / q;
    mean.clamp(0.05, 0.95)
}

/// The hours within which a lot is sold half of the times, listed for
/// `duration_hours` at a time, when one listing sells it `p` of the times:
/// those by which the units before and the lot go, or, when one listing is
/// not enough, the listings it takes (each with the same chance, put again
/// at the price of its moment). `None` when it never sells.
pub fn hours_to_sell(quantity: u64, ahead: f64, above: f64, per_hour: f64, duration_hours: f64, p: f64) -> Option<f64> {
    if quantity == 0 {
        return Some(0.0);
    }
    if !(p > 0.0 && per_hour > 0.0 && duration_hours > 0.0) {
        return None;
    }
    if p < 0.5 {
        return Some(duration_hours * 0.5f64.ln() / (-p).ln_1p());
    }
    let ahead = if ahead.is_finite() { ahead.max(0.0) } else { 0.0 };
    let units = ahead + quantity as f64;
    let c = over(above).unwrap_or(0.0) * ahead / units;
    Some((units / (per_hour * even_load(per_hour * 24.0, c))).min(duration_hours))
}

/// How a lot is expected to sell from one listing.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct SellOdds {
    /// The chance the whole lot sells before the listing expires.
    pub p_first: f64,
    /// The share of the lot expected to sell before it expires.
    pub frac_sold: f64,
    /// The hours within which the lot is sold half of the times
    /// ([`hours_to_sell`]). `None` when nobody is seen buying.
    pub hours_p50: Option<f64>,
    /// Listings expected, up to [`crate::fees::MAX_LISTINGS`]: the first,
    /// and one more each time one expires unsold.
    pub listings: f64,
}

/// The chance that `quantity` units listed after `ahead` cheaper units (plus
/// half of those at the same price), at `above` times the first real price,
/// sell out from one listing of `duration_hours`, at `per_hour` units the house
/// sells an hour in those hours ([`sells_out`]).
pub fn sell_chance(quantity: u64, ahead: f64, above: f64, per_hour: f64, duration_hours: f64) -> f64 {
    if quantity == 0 {
        return 1.0;
    }
    let ahead = if ahead.is_finite() { ahead.max(0.0) } else { 0.0 };
    let rate = if per_hour.is_finite() { per_hour.max(0.0) } else { 0.0 };
    let hours = if duration_hours.is_finite() { duration_hours.max(0.0) } else { 0.0 };
    if rate * hours <= 0.0 {
        return 0.0;
    }
    sells_out(ahead / (rate * hours), quantity as f64 / (rate * hours), rate * 24.0, above)
}

/// How `quantity` units after `ahead`, at the lowest price, sell from one
/// listing: the chance they
/// all go ([`sell_chance`]), the share of them expected to, and the hours
/// they take. `correction` multiplies the sales (the player's own record
/// against what was predicted; 1 without one).
pub fn sell_odds(quantity: u64, ahead: f64, per_hour: f64, duration_hours: f64, correction: f64) -> SellOdds {
    let q = quantity as f64;
    let ahead = if ahead.is_finite() { ahead.max(0.0) } else { 0.0 };
    let m = if correction.is_finite() && correction > 0.0 { correction } else { 1.0 };
    let rate = if per_hour.is_finite() { per_hour.max(0.0) * m } else { 0.0 };
    let hours = if duration_hours.is_finite() { duration_hours.max(0.0) } else { 0.0 };
    if quantity == 0 {
        return SellOdds { p_first: 1.0, frac_sold: 1.0, hours_p50: Some(0.0), listings: 1.0 };
    }
    let p_first = sell_chance(quantity, ahead, 1.0, rate, hours);
    let frac_sold = if rate * hours <= 0.0 {
        0.0
    } else {
        // Each unit sells when those before it and itself do.
        let steps = 40;
        let sum: f64 = (0..steps).map(|i| sells_out(ahead / (rate * hours), q * (i as f64 + 0.5) / steps as f64 / (rate * hours), rate * 24.0, 1.0)).sum();
        (sum / steps as f64).clamp(0.0, 1.0)
    };
    let miss = 1.0 - p_first;
    SellOdds {
        p_first,
        frac_sold,
        hours_p50: hours_to_sell(quantity, ahead, 1.0, rate, hours, p_first),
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

// ----------------------------------------------------- our own auctions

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
    // The chance it sells out in the hours it has left: the units before it
    // and its own against the sales of those hours, and how far above the
    // first real price it is ([`sell_chance`]; a unit or two of bait under
    // it do not make it dear).
    let sell_probability = match (before.or(if state == QueueState::Leading { Some(0.0) } else { None }), sold) {
        (Some(b), Some(s)) => {
            let hours = a.hours_left.unwrap_or(12.0).max(0.0);
            let above = a.unit_price as f64 / crate::pricing::first_price(q).max(1) as f64;
            Some(sell_chance(a.quantity, b, above, s / 24.0, hours))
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
        // 12 sales expected in the 12 hours left and 38 to come, at a price
        // a ninth above the lowest: about one time in six.
        assert!((s.sell_probability.unwrap() - 0.1657).abs() < 0.001, "{s:?}");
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
        // 48 a day, 5 of ours at the front: a tenth of a day's sales, six
        // times in ten (a Poisson count of the day's sales said 0.99+).
        let p = s.sell_probability.unwrap();
        assert!((0.55..0.65).contains(&p), "{p}");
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
        // An item's share, drawn toward the usual by its days.
        let days = 96.0 / 24.0;
        let toward = |own: f64| (days * own + FRONT_N0_DAYS * USUAL_FRONT) / (days + FRONT_N0_DAYS);
        assert!((front_of_item(&always).unwrap() - toward(1.0)).abs() < 1e-12);
        assert!((front_of_item(&never).unwrap() - toward(0.0)).abs() < 1e-12);
        assert_eq!(front_of_item(&always[..40]), None, "not a day of listings yet");
    }

    #[test]
    fn the_chance_of_a_lot_is_the_one_real_auctions_had() {
        // What came of the auctions followed (36 houses, 27 to 29 December
        // 2026), less those withdrawn, by hours, sales a day and units to
        // sell over the sales of the hours: (…, share gone).
        for (hours, sold, load, came) in [
            (2, 29.0, 0.776, 0.320), (2, 29.0, 2.210, 0.230), (2, 29.0, 6.005, 0.137),
            (2, 311.0, 0.239, 0.551), (2, 311.0, 0.712, 0.422), (2, 311.0, 1.967, 0.305), (2, 311.0, 5.617, 0.213),
            (2, 3_948.0, 0.223, 0.701), (2, 3_948.0, 0.654, 0.553), (2, 3_948.0, 5.671, 0.271),
            (8, 29.0, 0.604, 0.327), (8, 311.0, 0.066, 0.675), (8, 311.0, 0.539, 0.439), (8, 3_948.0, 0.182, 0.687),
            (24, 29.0, 0.190, 0.497), (24, 29.0, 0.528, 0.382), (24, 311.0, 0.020, 0.794), (24, 311.0, 0.168, 0.608), (24, 311.0, 0.484, 0.504), (24, 3_948.0, 0.018, 0.905),
        ] {
            let p = sells_out(0.0, load, sold, 1.0);
            assert!((p - came).abs() < 0.05, "{hours} h, {sold} a day, {load}: {p} against {came}");
        }
        // A tenth of the day's sales of an item that sells 100 a day.
        let o = sell_odds(10, 0.0, 100.0 / 24.0, 24.0, 1.0);
        assert!((o.p_first - 0.617).abs() < 0.001 && o.frac_sold > o.p_first, "{o:?}");
        assert_eq!(o.p_first, sell_chance(10, 0.0, 1.0, 100.0 / 24.0, 24.0));
        // The hours it takes are those it sells within half of the times.
        assert!((sell_chance(10, 0.0, 1.0, 100.0 / 24.0, o.hours_p50.unwrap()) - 0.5).abs() < 1e-9);
        // More ahead or less time, less chance; a faster item, more at the
        // same share of its sales; a lot larger than the sales still has
        // some; nobody buying, none.
        assert!(sell_chance(10, 200.0, 1.0, 100.0 / 24.0, 24.0) < o.p_first && sell_chance(10, 0.0, 1.0, 100.0 / 24.0, 8.0) < o.p_first);
        assert!(sell_chance(100, 0.0, 1.0, 1_000.0 / 24.0, 24.0) > o.p_first);
        assert!((0.2..0.4).contains(&sell_chance(100, 0.0, 1.0, 100.0 / 24.0, 24.0)));
        assert_eq!((sell_chance(10, 0.0, 1.0, 0.0, 24.0), sell_chance(0, 5.0, 1.0, 1.0, 2.0), sells_out(0.0, 0.0, 5.0, 1.0), sells_out(0.0, f64::INFINITY, 5.0, 1.0)), (0.0, 1.0, 1.0, 0.0));
        assert_eq!(sell_odds(10, 0.0, 0.0, 24.0, 1.0).hours_p50, None);
        // Above the lowest price (two hours, 27 December): (how far above,
        // sales a day, load, what came net of withdrawals).
        for (above, sold, load, came) in [(1.16, 4_978.0, 0.30, 0.67), (1.16, 3_430.0, 1.07, 0.45), (1.17, 1_925.0, 3.49, 0.18), (1.36, 4_528.0, 0.29, 0.63), (1.35, 3_665.0, 1.10, 0.41), (1.34, 2_260.0, 3.69, 0.14), (1.71, 3_662.0, 1.05, 0.38), (1.71, 2_266.0, 4.41, 0.10), (2.72, 3_130.0, 4.81, 0.09), (23.7, 2_715.0, 4.64, 0.03)] {
            let p = sells_out(load, 0.0, sold, above);
            assert!((p - came).abs() < 0.05, "{above} {load}: {p} against {came}");
        }
        assert!(sells_out(0.5, 0.0, 40.0, 1_000.0) < 0.13 && sells_out(0.5, 0.0, 40.0, 0.5) == sells_out(0.0, 0.5, 40.0, 1.0) && sells_out(0.0, 0.0, 40.0, f64::INFINITY).is_finite());
        // The price weighs with what stands before the lot, not with the lot.
        assert_eq!(sells_out(0.0, 0.5, 40.0, 1_000.0), sells_out(0.0, 0.5, 40.0, 1.0));
        assert!(sells_out(0.25, 0.25, 40.0, 3.0) > sells_out(0.5, 0.0, 40.0, 3.0));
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
    fn a_lot_that_misses_its_listing_is_listed_again() {
        // A chance of a fifth a day: the listings it takes to sell half of
        // the times (24 h · ln 0.5 / ln 0.8), not the sixteen days one
        // listing would have to last.
        let h = hours_to_sell(20, 100.0, 1.0, 1.0, 24.0, 0.2).unwrap();
        assert!((h - 74.55).abs() < 0.01, "{h}");
        assert_eq!(hours_to_sell(20, 0.0, 1.0, 1.0, 24.0, 0.0), None);
        assert_eq!(hours_to_sell(0, 0.0, 1.0, 1.0, 24.0, 0.2), Some(0.0));
        // Half of the times within the listing: the hours it takes, above
        // the first price too, and never more than the listing.
        for (ahead, above) in [(0.0, 1.0), (30.0, 1.0), (30.0, 2.5)] {
            let p = sell_chance(10, ahead, above, 60.0, 24.0);
            let h = hours_to_sell(10, ahead, above, 60.0, 24.0, p).unwrap();
            assert!(p > 0.5 && h < 24.0 && (sell_chance(10, ahead, above, 60.0, h) - 0.5).abs() < 1e-9, "{ahead} {above}: {p} {h}");
        }
        assert!((hours_to_sell(10, 0.0, 1.0, 0.1, 24.0, 0.5 - 1e-12).unwrap() - 24.0).abs() < 1e-6, "no step at a half");
    }

    #[test]
    fn a_lots_units_sell_as_the_mean_of_each() {
        for (q, sold) in [(10u64, 100.0f64), (100, 100.0), (1, 1.0), (5, 2.0), (20, 8.0)] {
            let each = (1..=q).map(|j| sells_out(0.0, j as f64 / sold, sold, 1.0)).sum::<f64>() / q as f64;
            assert!((lot_sells(q, sold) - each).abs() < 0.006, "{q} of {sold}: {} against {each}", lot_sells(q, sold));
        }
        assert_eq!(lot_sells(1, 1_000.0), lot_sells(100, 1_000.0), "the usual lot at least");
        assert_eq!((lot_sells(5, 0.0), lot_sells(5, f64::NAN), lot_sells(u64::MAX, 0.5)), (0.05, 0.05, 0.05));
        assert!(lot_sells(1, 1e7) <= 0.95);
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
