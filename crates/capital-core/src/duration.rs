//! 2, 8 or 24 hours: the length of an auction worked out, not guessed.
//!
//! The deposit per hour on sale is the same at every length (5, 20 and 60 %
//! of the merchant's price for 2, 8 and 24 hours: 2.5 % an hour), and it
//! comes back on a sale. The length changes three things: how much an
//! expiry costs (a 24-hour listing that expires costs three times an
//! 8-hour one, but expires less often), the hours the goods are off the
//! market because the player is not there to list them again, and the cost
//! of cancelling. For each length, per unit:
//!
//! ```text
//! E_d = M · F_d − r_d · V · X_d
//! ```
//!
//! `M` the margin of a sale, `F_d` the chance the lot sells within the
//! listings the player makes (three at most), `X_d` the listings expected
//! to expire, `r_d · V` the deposit of one unit. Each listing is posted at
//! a session of the player (the first now), covers its hours of the day
//! (sales follow the day's rhythm), and sells out by the curve of hours at
//! the front ([`crate::liquidity::sell_odds`]), or by whichever chance the
//! house's daily test put in use ([`pick_duration_with`]: the one from the
//! hourly sales, [`crate::liquidity::sales`]). The longest wins when two
//! come within 2 % of the margin: fewer trips to the mailbox, and on sale
//! through the next day's peak. The 2 % is a tie, not an estimate: it keeps
//! the advice from changing on differences the reconstruction cannot tell.
//!
//! On a week of real hourly prices, a player who comes once a day does
//! best with 24 hours almost always; 8 hours pays for one who comes three
//! times a day when the deposit weighs (a merchant price of half the margin
//! or more). Replayed on the second half of that week (`capital backtest
//! --liquidity`), the rule lost 0 to 1.3 % of the margin against the best
//! fixed length, and 2.3 % for a player who comes once a day with a
//! merchant price twice the margin, where it leans to 8 hours: its
//! closed form counts every listing as likely to sell as the first, which
//! overstates what 24-hour listings lose. A choice replayed on the item's
//! own few days of hours did worse (up to 4.8 %), so the closed form on
//! the item's curve decides. The addon's guard works out the same rule
//! (`G.Duration`, checked against the shared cases of
//! `fixtures/parity.lua`).

use serde::{Deserialize, Serialize};

use crate::liquidity::{rhythm_over, FrontCurve, DURATIONS};
use crate::money::Copper;

/// The margin share within which two lengths tie (the longer wins).
pub const TIE: f64 = 0.02;

/// Deposit rates of the three lengths (share of the merchant's price).
pub const FACTION_RATES: [f64; 3] = [0.05, 0.20, 0.60];
/// Blackwater's: five times the faction's (from the client's tables; not
/// yet confirmed in game).
pub const NEUTRAL_RATES: [f64; 3] = [0.25, 1.00, 3.00];

/// The hours of the day (UTC) a player who comes `n` times a day lists at,
/// until the addon has measured the sessions: once in the evening, twice
/// at lunch and in the evening, three times in the morning too.
pub fn session_hours(n: u32) -> Vec<u32> {
    match n {
        0 | 1 => vec![21],
        2 => vec![13, 21],
        _ => vec![8, 13, 21],
    }
}

/// The hours (UTC) players of a region list at until the addon has
/// measured a week of their own: their local evening, lunch and morning.
/// Conventions, not measures: Europe's evening about 20 UTC, the
/// Americas' about 02 UTC (their east coast's 21:00), Korea's 12 and
/// Taiwan's 13; an unknown region keeps the hours of
/// [`session_hours`]. The addon has the same rule (`G.RegionalHours`,
/// checked against `fixtures/parity.lua`).
pub fn regional_session_hours(region: &str, n: u32) -> Vec<u32> {
    let (evening, lunch, morning) = match region {
        "eu" => (20, 12, 7),
        "us" => (2, 18, 13),
        "kr" => (12, 4, 23),
        "tw" => (13, 5, 0),
        _ => return session_hours(n),
    };
    let mut v = match n {
        0 | 1 => vec![evening],
        2 => vec![lunch, evening],
        _ => vec![morning, lunch, evening],
    };
    v.sort_unstable();
    v
}

/// Days of play a player's own hours need.
pub const MEASURED_HOURS_DAYS: usize = 7;

/// The hours (UTC) a player starts his sessions at, from his days at the
/// auction house (the hours in game of each, one bit an hour): the first
/// hour of each run of hours (a run across midnight starts the evening
/// before), the `n` most frequent starts at least three hours apart (the
/// earlier hour on a tie), in order. `None` under
/// [`MEASURED_HOURS_DAYS`] days. The addon has the same rule
/// (`G.MeasuredHours`, checked against `fixtures/parity.lua`).
pub fn measured_session_hours(days: &[u32], n: u32) -> Option<Vec<u32>> {
    let days: Vec<u32> = days.iter().map(|d| d & 0x00FF_FFFF).filter(|d| *d != 0).collect();
    if days.len() < MEASURED_HOURS_DAYS {
        return None;
    }
    let mut counts = [0u32; 24];
    for d in &days {
        for h in 0..24u32 {
            let on = d & (1 << h) != 0;
            let before = d & (1 << ((h + 23) % 24)) != 0;
            if on && !before {
                counts[h as usize] += 1;
            }
        }
    }
    let mut order: Vec<u32> = (0..24).filter(|h| counts[*h as usize] > 0).collect();
    order.sort_by(|a, b| counts[*b as usize].cmp(&counts[*a as usize]).then(a.cmp(b)));
    let mut picked: Vec<u32> = Vec::new();
    for h in order {
        if picked.len() >= n.clamp(1, 3) as usize {
            break;
        }
        if picked.iter().all(|p| {
            let d = (*p as i32 - h as i32).unsigned_abs();
            d.min(24 - d) >= 3
        }) {
            picked.push(h);
        }
    }
    if picked.is_empty() {
        return None;
    }
    picked.sort_unstable();
    Some(picked)
}

/// What one length is expected to do with a lot.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct DurationOutcome {
    pub hours: u32,
    /// The chance the first listing sells the lot.
    pub p_first: f64,
    /// The chance the lot sells within the listings made (three at most).
    pub sold: f64,
    /// Listings expected to expire, each losing its deposit.
    pub lost_listings: f64,
    /// `E_d` per unit, copper.
    pub net_per_unit: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DurationReason {
    /// The length that nets most.
    Best,
    /// Within 2 % of the margin of the best: the longer one.
    TieLonger,
    /// No length nets anything: a merchant, or waiting, does better.
    NotWorth,
}

impl DurationReason {
    pub fn as_str(self) -> &'static str {
        match self {
            DurationReason::Best => "best",
            DurationReason::TieLonger => "tie_longer",
            DurationReason::NotWorth => "not_worth",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct DurationAdvice {
    /// The hours advised: 2, 8 or 24.
    pub best: u32,
    pub per_duration: [DurationOutcome; 3],
    pub reason: DurationReason,
}

impl DurationAdvice {
    pub fn outcome(&self, hours: u32) -> Option<&DurationOutcome> {
        self.per_duration.iter().find(|o| o.hours == hours)
    }
}

/// What the duration rule is given.
#[derive(Clone, Debug, PartialEq)]
pub struct LotToSell<'a> {
    /// What a sale adds per unit, after the cut (copper).
    pub margin: f64,
    /// What a merchant pays for one (the deposit's base).
    pub vendor: f64,
    /// Deposit rates of 2, 8 and 24 hours at this house.
    pub rates: [f64; 3],
    pub quantity: u64,
    /// Units listed cheaper, plus half of those at the same price.
    pub ahead: f64,
    /// Units the house sells a day.
    pub sold_per_day: f64,
    pub curve: &'a FrontCurve,
    /// Hours of the day (UTC) the player lists at; the first listing is
    /// posted at `now_hour`.
    pub sessions: &'a [u32],
    pub now_hour: u32,
    /// The player's own record against what was predicted (1 without).
    pub correction: f64,
}

/// The next hour of the day at or after `at` (an hour count) that is one
/// of `sessions`, as an hour count.
fn next_session(at: u32, sessions: &[u32]) -> u32 {
    if sessions.is_empty() {
        return at;
    }
    (at..at + 24).find(|h| sessions.contains(&(h % 24))).unwrap_or(at)
}

/// The length to list a lot for ([module docs](self)).
pub fn pick_duration(lot: &LotToSell) -> DurationAdvice {
    let per_hour = lot.sold_per_day.max(0.0) / 24.0;
    pick_duration_with(lot, &|d, at| {
        let rate = per_hour * rhythm_over(at % 24, d);
        crate::liquidity::sell_odds(lot.quantity, lot.ahead, rate, lot.curve, f64::from(d), lot.correction).p_first
    })
}

/// [`pick_duration`] with the chance that a listing of `d` hours posted at
/// hour of the day `at` (UTC) sells the lot given by `chance(d, at)`: the
/// chances of the house's own auctions ([`crate::lives`]) where they are
/// used, the reconstruction from the hourly lowest price elsewhere.
pub fn pick_duration_with(lot: &LotToSell, chance: &dyn Fn(u32, u32) -> f64) -> DurationAdvice {
    let mut per = [DurationOutcome { hours: 0, p_first: 0.0, sold: 0.0, lost_listings: 0.0, net_per_unit: 0.0 }; 3];
    for (k, d) in DURATIONS.iter().enumerate() {
        let mut at = lot.now_hour % 24;
        let (mut unsold, mut sold, mut lost, mut first) = (1.0f64, 0.0f64, 0.0f64, 0.0f64);
        for listing in 0..crate::fees::MAX_LISTINGS {
            let p = chance(*d, at % 24).clamp(0.0, 1.0);
            if listing == 0 {
                first = p;
            }
            sold += unsold * p;
            unsold *= 1.0 - p;
            lost += unsold;
            at = next_session(at + d, lot.sessions);
        }
        let net = lot.margin * sold - lot.rates[k] * lot.vendor.max(0.0) * lost;
        per[k] = DurationOutcome { hours: *d, p_first: first, sold, lost_listings: lost, net_per_unit: net };
    }
    choose(per, lot.margin)
}

/// The length with the best net, the longest within [`TIE`] of it.
fn choose(per: [DurationOutcome; 3], margin: f64) -> DurationAdvice {
    let top = per.iter().map(|o| o.net_per_unit).fold(f64::NEG_INFINITY, f64::max);
    if top <= 0.0 {
        return DurationAdvice { best: 24, per_duration: per, reason: DurationReason::NotWorth };
    }
    let argmax = per.iter().position(|o| o.net_per_unit == top).unwrap_or(2);
    let tie = TIE * margin.max(0.0);
    let chosen = (0..3).rev().find(|k| per[*k].net_per_unit >= top - tie - 1e-9).unwrap_or(argmax);
    DurationAdvice { best: per[chosen].hours, per_duration: per, reason: if chosen == argmax { DurationReason::Best } else { DurationReason::TieLonger } }
}

/// Copper, rounded, for the figures shown.
pub fn copper(v: f64) -> Copper {
    v.round() as Copper
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lot<'a>(curve: &'a FrontCurve, sessions: &'a [u32], vendor: f64) -> LotToSell<'a> {
        LotToSell {
            margin: 1_000.0,
            vendor,
            rates: FACTION_RATES,
            quantity: 40,
            ahead: 0.0,
            sold_per_day: 400.0,
            curve,
            sessions,
            now_hour: 21,
            correction: 1.0,
        }
    }

    #[test]
    fn once_a_day_a_long_auction_wins() {
        // 10 s of margin a potion, a tenth of a day's sales, the class
        // curve, posted at 21:00 by a player who comes once a day: 24 h.
        let curve = FrontCurve::CLASS;
        let sessions = session_hours(1);
        let a = pick_duration(&lot(&curve, &sessions, 100.0));
        assert_eq!(a.best, 24, "{a:?}");
        let (d8, d24) = (a.outcome(8).unwrap(), a.outcome(24).unwrap());
        assert!(d24.p_first > d8.p_first && d24.sold > d8.sold, "{a:?}");
        assert!(d8.lost_listings > d24.lost_listings);
        assert!(a.per_duration[0].p_first < d8.p_first, "two hours at night sell least");
    }

    #[test]
    fn a_heavy_deposit_and_many_sessions_favour_eight_hours() {
        // Three sessions a day and a merchant price of 20 s on a 10 s
        // margin: a 24-hour expiry costs 12 s, an 8-hour one 4 s.
        let curve = FrontCurve::CLASS;
        let sessions = session_hours(3);
        let mut l = lot(&curve, &sessions, 2_000.0);
        l.now_hour = 13;
        l.quantity = 25;
        let a = pick_duration(&l);
        assert_eq!(a.best, 8, "{a:?}");
        assert_eq!(a.reason, DurationReason::Best);
    }

    #[test]
    fn a_tie_goes_to_the_longer_and_nothing_to_sell_says_so() {
        // Sold at once whatever the length (a lot far smaller than the
        // sales, every hour at the front): the same net, 24 h.
        let all_front = FrontCurve { at_least: [[1.0; 5]; 3], days: 7.0 };
        let sessions = session_hours(1);
        let mut l = lot(&all_front, &sessions, 0.0);
        l.quantity = 1;
        let a = pick_duration(&l);
        assert_eq!(a.best, 24);
        assert!(a.per_duration.iter().all(|o| (o.net_per_unit - 1_000.0).abs() < 1e-6), "{a:?}");
        assert_eq!(a.reason, DurationReason::TieLonger, "2 h nets as much: the longest of the tie");
        // Never at the front: nothing sells, every length loses deposits.
        let never = FrontCurve { at_least: [[0.0; 5]; 3], days: 7.0 };
        let a = pick_duration(&lot(&never, &sessions, 100.0));
        assert_eq!(a.reason, DurationReason::NotWorth);
        assert!(a.per_duration.iter().all(|o| o.sold == 0.0 && (o.lost_listings - 3.0).abs() < 1e-9));
    }

    #[test]
    fn sessions_are_the_hours_listings_are_posted_at() {
        assert_eq!(session_hours(1), vec![21]);
        assert_eq!(session_hours(3), vec![8, 13, 21]);
        assert_eq!(regional_session_hours("eu", 1), vec![20]);
        assert_eq!(regional_session_hours("us", 1), vec![2]);
        assert_eq!(regional_session_hours("us", 3), vec![2, 13, 18]);
        assert_eq!(regional_session_hours("xx", 2), vec![13, 21]);
        // A week of evenings from 19 to 23, and one lunch.
        let mut days = vec![0xF8_0000u32 & !(1 << 18) | (1 << 19); 7];
        days[0] |= 1 << 12;
        assert_eq!(measured_session_hours(&days, 1), Some(vec![19]));
        assert_eq!(measured_session_hours(&days, 2), Some(vec![12, 19]));
        assert_eq!(measured_session_hours(&days[..6], 1), None, "under a week");
        // Across midnight: the run starts the evening before.
        let late = vec![(1 << 22) | (1 << 23) | 1 | 2; 7];
        assert_eq!(measured_session_hours(&late, 1), Some(vec![22]));
        assert_eq!(next_session(21 + 8, &[21]), 45);
        assert_eq!(next_session(21 + 8, &[8, 13, 21]), 32);
        assert_eq!(next_session(5, &[]), 5);
    }
}
