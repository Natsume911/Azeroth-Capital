//! The tuning on the player's own results: each
//! figure the app shows starts from the house's paper tables (the prior)
//! and moves toward what the player's own results say, one step of the
//! ladder at a time, once there are enough of them:
//!
//! | parameter | model | from |
//! |---|---|---|
//! | `ψ`, the price realised | mean of `ln(paid / advised)`, shrunk toward 0 (normal-normal, [`PSI_N0`] sales) | [`PSI_FROM`] sales |
//! | `s`, the width of the profit bands | the factor that brings the last [`WIDTH_LAST`] closed batches back to 80 % inside, never under [`WIDTH_FLOOR`] of the paper band | [`WIDTH_FROM`] batches |
//! | the chance of selling | one shift on the logit scale, then each item's own record ([`crate::liquidity::SellCalibration`]) | [`SELL_FROM`] auctions |
//! | minutes per action | the player's own times | 10 actions of each kind (the engine's `action_minutes`) |
//!
//! **Short memory**: only the last [`WINDOW_DAYS`] days count, each result
//! weighing half as much every [`HALF_LIFE_DAYS`] days. **Guard**: each
//! result is first predicted by the prior and by the tuning fitted on the
//! results before it (never on itself); a tuning is used only when it
//! scored better than the prior over the window, on [`GUARD_MIN`] results
//! at least, and goes back to the prior when it scored worse two weeks in
//! a row (the record says so).
//!
//! The windows, minimums and the floor are conventions fixed before
//! looking at results, not estimates.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::liquidity::SellCalibration;
use crate::{ItemId, Timestamp, DAY};

/// Days of results a tuning looks at.
pub const WINDOW_DAYS: i64 = 30;
/// A result weighs half as much this many days later.
pub const HALF_LIFE_DAYS: f64 = 14.0;
/// The weight of the prior `ψ = 0`, in sales.
pub const PSI_N0: f64 = 10.0;
/// Sales before `ψ` moves.
pub const PSI_FROM: u32 = 10;
/// Closed batches before the width moves, and the latest it looks at.
pub const WIDTH_FROM: u32 = 30;
pub const WIDTH_LAST: usize = 60;
/// The narrowest a band may become, as a share of the paper band.
pub const WIDTH_FLOOR: f64 = 0.8;
/// Own auctions before the chance of selling moves.
pub const SELL_FROM: u32 = 50;
/// Results scored by both before a tuning may be used.
pub const GUARD_MIN: u32 = 10;
/// Weeks in a row of worse scores that send a tuning back to the prior.
pub const GUARD_WEEKS: usize = 2;
/// The share of a band's cases that should fall inside.
const COVER: f64 = 0.8;
/// `2 / α` of the interval score of an 80 % band.
const MISS: f64 = 10.0;

/// The weight of a result of `at` seen from `now`: halved every
/// [`HALF_LIFE_DAYS`]; nothing past [`WINDOW_DAYS`] (or from the future).
pub fn weight(now: Timestamp, at: Timestamp) -> f64 {
    let age = (now - at) as f64 / DAY as f64;
    if !(0.0..=WINDOW_DAYS as f64).contains(&age) {
        return 0.0;
    }
    0.5f64.powf(age / HALF_LIFE_DAYS)
}

/// The week of a moment (Monday to Sunday, UTC), as a day number of its
/// Monday.
pub fn week_of(at: Timestamp) -> i64 {
    let day = at.div_euclid(DAY);
    // Day 0 (1 January 1970) was a Thursday.
    (day + 3).div_euclid(7) * 7 - 3
}

/// A sale that answered an advice: `ln(paid / advised)`.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct PriceCase {
    pub at: Timestamp,
    pub log_ratio: f64,
}

/// `ψ` from the sales before `now`, shrunk toward 0; with the sales it
/// rests on.
pub fn fit_psi(cases: &[PriceCase], now: Timestamp) -> (f64, u32) {
    let (mut sw, mut swx, mut n) = (0.0, 0.0, 0u32);
    for c in cases.iter().filter(|c| c.at < now) {
        let w = weight(now, c.at);
        if w > 0.0 {
            sw += w;
            swx += w * c.log_ratio.clamp(-2.0, 2.0);
            n += 1;
        }
    }
    (if sw > 0.0 { swx / (sw + PSI_N0) } else { 0.0 }, n)
}

/// A closed batch, with the band the paper tables gave it and what it
/// realised (copper).
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct BandCase {
    pub at: Timestamp,
    pub p10: f64,
    pub p50: f64,
    pub p90: f64,
    pub realised: f64,
}

impl BandCase {
    /// How far out the result fell, in half-widths of the band on its
    /// side: inside the band stretched `s` times when `stretch ≤ s`.
    pub fn stretch(&self) -> f64 {
        let (lo, hi) = (self.p50 - self.p10, self.p90 - self.p50);
        let d = self.realised - self.p50;
        let half = if d >= 0.0 { hi } else { lo };
        if half > 0.0 {
            d.abs() / half
        } else if d.abs() < 0.5 {
            0.0
        } else {
            10.0
        }
    }

    /// The band stretched `s` times around its median.
    pub fn band(&self, s: f64) -> (f64, f64) {
        (self.p50 - s * (self.p50 - self.p10), self.p50 + s * (self.p90 - self.p50))
    }

    /// The interval score of the band stretched `s` times (width, and ten
    /// times what falls out), over the paper band's width: lower is better.
    pub fn score(&self, s: f64) -> f64 {
        let (l, u) = self.band(s);
        let width = (self.p90 - self.p10).abs().max(1.0);
        ((u - l) + MISS * (l - self.realised).max(0.0) + MISS * (self.realised - u).max(0.0)) / width
    }
}

/// `s` from the batches closed before `now`: the weighted 80th percentile
/// of their stretch over the latest [`WIDTH_LAST`], never under
/// [`WIDTH_FLOOR`]; `None` under [`WIDTH_FROM`] batches.
pub fn fit_width(cases: &[BandCase], now: Timestamp) -> Option<(f64, u32)> {
    let mut recent: Vec<&BandCase> = cases.iter().filter(|c| c.at < now && weight(now, c.at) > 0.0).collect();
    recent.sort_by_key(|c| std::cmp::Reverse(c.at));
    recent.truncate(WIDTH_LAST);
    if (recent.len() as u32) < WIDTH_FROM {
        return None;
    }
    let mut v: Vec<(f64, f64)> = recent.iter().map(|c| (c.stretch(), weight(now, c.at))).collect();
    v.sort_by(|a, b| a.0.total_cmp(&b.0));
    let total: f64 = v.iter().map(|x| x.1).sum();
    let mut acc = 0.0;
    let mut s = v.last().map_or(1.0, |x| x.0);
    for (d, w) in &v {
        acc += w;
        if acc >= COVER * total {
            s = *d;
            break;
        }
    }
    Some((s.max(WIDTH_FLOOR), recent.len() as u32))
}

/// An auction of the player that answered an advice with a chance of
/// selling: the chance the prior gave, units sold and posted.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct SellCase {
    pub at: Timestamp,
    pub item_id: ItemId,
    pub prior: f64,
    pub sold: u64,
    pub posted: u64,
}

/// The chance of selling learnt from the auctions closed before `now`,
/// each weighing by its age; with the item's own units sold and posted.
pub fn fit_sell(cases: &[SellCase], now: Timestamp) -> SellCalibration {
    let rows: Vec<(f64, u64, u64, f64)> = cases.iter().filter(|c| c.at < now).map(|c| (c.prior, c.sold, c.posted, weight(now, c.at))).filter(|r| r.3 > 0.0).collect();
    SellCalibration::fit_weighted(&rows)
}

fn item_record(cases: &[SellCase], item: ItemId, now: Timestamp) -> (u64, u64) {
    cases.iter().filter(|c| c.at < now && c.item_id == item && weight(now, c.at) > 0.0).fold((0, 0), |(s, p), c| (s + c.sold, p + c.posted))
}

/// A result predicted twice before it was known: the loss of the prior's
/// prediction and of the tuning's (lower is better).
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Scored {
    pub at: Timestamp,
    pub prior: f64,
    pub tuned: f64,
}

/// A week of the guard.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct GuardWeek {
    /// Day number of its Monday.
    pub week: i64,
    pub cases: u32,
    pub prior: f64,
    pub tuned: f64,
}

/// The guard of a tuning ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Guard {
    /// Results scored by both, and their mean losses over the window.
    pub cases: u32,
    pub prior: f64,
    pub tuned: f64,
    pub weeks: Vec<GuardWeek>,
    /// The tuning scored better than the prior over the window.
    pub beats: bool,
    /// It scored worse the last two weeks with results: back to the prior.
    pub reverted: bool,
}

/// The guard over the results scored before `now`.
pub fn guard(scored: &[Scored], now: Timestamp) -> Guard {
    let inside: Vec<&Scored> = scored.iter().filter(|s| s.at <= now && now - s.at <= WINDOW_DAYS * DAY).collect();
    let n = inside.len() as u32;
    let mut weeks: BTreeMap<i64, GuardWeek> = BTreeMap::new();
    for s in &inside {
        let w = weeks.entry(week_of(s.at)).or_insert(GuardWeek { week: week_of(s.at), ..Default::default() });
        w.cases += 1;
        w.prior += s.prior;
        w.tuned += s.tuned;
    }
    let weeks: Vec<GuardWeek> = weeks.into_values().map(|w| GuardWeek { prior: w.prior / f64::from(w.cases), tuned: w.tuned / f64::from(w.cases), ..w }).collect();
    let (prior, tuned) = if n == 0 { (0.0, 0.0) } else { (inside.iter().map(|s| s.prior).sum::<f64>() / f64::from(n), inside.iter().map(|s| s.tuned).sum::<f64>() / f64::from(n)) };
    let last: Vec<&GuardWeek> = weeks.iter().rev().take(GUARD_WEEKS).collect();
    let reverted = last.len() == GUARD_WEEKS && last.iter().all(|w| w.tuned > w.prior + 1e-12);
    Guard { cases: n, prior, tuned, weeks, beats: n >= GUARD_MIN && tuned < prior, reverted }
}

/// One step of the ladder: its value now, the prior's, the results it
/// rests on and the minimum it needs, its guard, and whether it is used.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Ladder {
    /// `psi`, `width`, `sell`.
    pub param: String,
    pub value: f64,
    pub prior: f64,
    pub cases: u32,
    pub from: u32,
    pub guard: Guard,
    pub in_use: bool,
}

impl Ladder {
    /// Why it is (not) used: `few` (under its minimum), `unproven` (not
    /// enough results scored by both, or not better than the prior),
    /// `reverted` (worse two weeks in a row: back to the prior), `in_use`.
    pub fn state(&self) -> &'static str {
        if self.in_use {
            "in_use"
        } else if self.cases < self.from {
            "few"
        } else if self.guard.reverted {
            "reverted"
        } else {
            "unproven"
        }
    }

    /// The value the app uses: the tuning's when in use, else the prior's.
    pub fn used(&self) -> f64 {
        if self.in_use { self.value } else { self.prior }
    }
}

/// The days (UTC) of the results, oldest first: a fit is made once a day
/// on what was known before it.
fn days_of(ats: impl Iterator<Item = Timestamp>) -> Vec<i64> {
    let mut d: Vec<i64> = ats.map(|t| t.div_euclid(DAY)).collect();
    d.sort_unstable();
    d.dedup();
    d
}

/// `ψ` with its guard: each sale predicted by 0 and by the `ψ` of the
/// sales of the days before.
pub fn psi_ladder(cases: &[PriceCase], now: Timestamp) -> Ladder {
    let mut scored = Vec::new();
    for day in days_of(cases.iter().map(|c| c.at)) {
        let start = day * DAY;
        let (psi, n) = fit_psi(cases, start);
        if n < PSI_FROM {
            continue;
        }
        for c in cases.iter().filter(|c| c.at.div_euclid(DAY) == day) {
            let x = c.log_ratio.clamp(-2.0, 2.0);
            scored.push(Scored { at: c.at, prior: x * x, tuned: (x - psi).powi(2) });
        }
    }
    let (value, cases_n) = fit_psi(cases, now + 1);
    let g = guard(&scored, now);
    Ladder { param: "psi".into(), value, prior: 0.0, cases: cases_n, from: PSI_FROM, in_use: cases_n >= PSI_FROM && g.beats && !g.reverted, guard: g }
}

/// `s` with its guard: each batch's band stretched by 1 and by the `s` of
/// the batches closed the days before, scored by the interval score.
pub fn width_ladder(cases: &[BandCase], now: Timestamp) -> Ladder {
    let mut scored = Vec::new();
    for day in days_of(cases.iter().map(|c| c.at)) {
        let Some((s, _)) = fit_width(cases, day * DAY) else { continue };
        for c in cases.iter().filter(|c| c.at.div_euclid(DAY) == day) {
            scored.push(Scored { at: c.at, prior: c.score(1.0), tuned: c.score(s) });
        }
    }
    let fit = fit_width(cases, now + 1);
    let g = guard(&scored, now);
    let n = cases.iter().filter(|c| c.at <= now && weight(now, c.at) > 0.0).count().min(WIDTH_LAST) as u32;
    Ladder { param: "width".into(), value: fit.map_or(1.0, |f| f.0), prior: 1.0, cases: n, from: WIDTH_FROM, in_use: fit.is_some() && g.beats && !g.reverted, guard: g }
}

/// The chance of selling with its guard: each auction's share sold
/// predicted by the prior and by the calibration of the auctions closed
/// the days before (Brier score).
pub fn sell_ladder(cases: &[SellCase], now: Timestamp) -> (SellCalibration, Ladder) {
    let mut scored = Vec::new();
    for day in days_of(cases.iter().map(|c| c.at)) {
        let start = day * DAY;
        let cal = fit_sell(cases, start);
        if (cal.cases as u32) < SELL_FROM {
            continue;
        }
        for c in cases.iter().filter(|c| c.at.div_euclid(DAY) == day && c.posted > 0) {
            let y = c.sold.min(c.posted) as f64 / c.posted as f64;
            let (s, p) = item_record(cases, c.item_id, start);
            scored.push(Scored { at: c.at, prior: (c.prior - y).powi(2), tuned: (cal.apply(c.prior, s, p) - y).powi(2) });
        }
    }
    let cal = fit_sell(cases, now + 1);
    let g = guard(&scored, now);
    let ladder = Ladder { param: "sell".into(), value: cal.shift, prior: 0.0, cases: cal.cases as u32, from: SELL_FROM, in_use: cal.cases as u32 >= SELL_FROM && g.beats && !g.reverted, guard: g };
    (cal, ladder)
}

/// The item's own units sold and posted in the window, as the
/// calibration weighs them against the shifted prior.
pub fn sell_item_record(cases: &[SellCase], item: ItemId, now: Timestamp) -> (u64, u64) {
    item_record(cases, item, now + 1)
}

pub mod sim;

#[cfg(test)]
mod tests {
    use super::*;

    const T0: Timestamp = 1_796_688_000;

    struct Rng(u64);
    impl Rng {
        fn unit(&mut self) -> f64 {
            self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            ((self.0 >> 11) as f64 + 0.5) / (1u64 << 53) as f64
        }
        fn normal(&mut self) -> f64 {
            crate::outcome::inverse_normal(self.unit())
        }
    }

    #[test]
    fn short_memory_and_weeks() {
        assert_eq!(weight(T0, T0), 1.0);
        assert!((weight(T0 + 14 * DAY, T0) - 0.5).abs() < 1e-12);
        assert_eq!(weight(T0 + 31 * DAY, T0), 0.0);
        assert_eq!(weight(T0, T0 + DAY), 0.0, "nothing from the future");
        // 8 December 2026 was a Tuesday: its week starts on Monday the 7th.
        assert_eq!(week_of(T0), T0 / DAY - 1);
        assert_eq!(week_of(T0 + 5 * DAY), T0 / DAY - 1);
        assert_eq!(week_of(T0 + 6 * DAY), T0 / DAY + 6);
    }

    #[test]
    fn psi_is_shrunk_and_guarded() {
        // Paid 10 % less than advised, sale after sale.
        let cases: Vec<PriceCase> = (0..40).map(|i| PriceCase { at: T0 + i * DAY / 2, log_ratio: (0.9f64).ln() }).collect();
        let (psi, n) = fit_psi(&cases[..10], T0 + 6 * DAY);
        assert_eq!(n, 10);
        assert!(psi < 0.0 && psi > (0.9f64).ln(), "shrunk toward 0: {psi}");
        let l = psi_ladder(&cases, T0 + 21 * DAY);
        assert!(l.in_use && l.guard.beats && !l.guard.reverted, "{l:?}");
        assert!((l.value - (0.9f64).ln()).abs() < 0.05, "{}", l.value);
        // Under ten sales nothing moves.
        let few = psi_ladder(&cases[..8], T0 + 5 * DAY);
        assert_eq!((few.state(), few.used()), ("few", 0.0));
    }

    #[test]
    fn the_width_brings_the_bands_back_to_eight_in_ten() {
        // Paper bands half as wide as the truth: about 50 % inside.
        let mut rng = Rng(7);
        let z90 = crate::outcome::Z90;
        let cases: Vec<BandCase> = (0..80)
            .map(|i| {
                let real = 1_000.0 + 2.0 * 100.0 / z90 * rng.normal();
                BandCase { at: T0 + i * DAY / 3, p10: 900.0, p50: 1_000.0, p90: 1_100.0, realised: real }
            })
            .collect();
        let inside = cases.iter().filter(|c| c.stretch() <= 1.0).count();
        assert!((30..=55).contains(&inside), "{inside}");
        let (s, n) = fit_width(&cases, T0 + 30 * DAY).unwrap();
        assert_eq!(n, 60);
        assert!((1.6..2.5).contains(&s), "{s}");
        let l = width_ladder(&cases, T0 + 27 * DAY);
        assert!(l.in_use, "{l:?}");
        // Never under 0.8 of the paper band, whatever the batches say.
        let tight: Vec<BandCase> = (0..40).map(|i| BandCase { at: T0 + i * 3_600, p10: 0.0, p50: 1_000.0, p90: 2_000.0, realised: 1_000.0 }).collect();
        assert_eq!(fit_width(&tight, T0 + 3 * DAY).unwrap().0, WIDTH_FLOOR);
        assert!(fit_width(&tight[..29], T0 + 3 * DAY).is_none(), "from 30 batches");
    }

    #[test]
    fn the_guard_goes_back_to_the_prior_after_two_worse_weeks() {
        let good = |at: Timestamp| Scored { at, prior: 1.0, tuned: 0.5 };
        let bad = |at: Timestamp| Scored { at, prior: 0.5, tuned: 0.6 };
        let mut s: Vec<Scored> = (0..20).map(|i| good(T0 + i * DAY / 2)).collect();
        assert!(guard(&s, T0 + 10 * DAY).beats);
        // Two weeks worse (Monday 21 December to Sunday 3 January): back to
        // the prior, though the month is better.
        s.extend((0..14).map(|i| bad(T0 + 13 * DAY + i * DAY)));
        let g = guard(&s, T0 + 27 * DAY);
        assert!(g.beats && g.reverted, "{g:?}");
        // One week worse only: still in use.
        let g = guard(&s[..27], T0 + 20 * DAY);
        assert!(!g.reverted, "{g:?}");
        // Too few results scored: not proven.
        assert!(!guard(&s[..5], T0 + 3 * DAY).beats);
    }
}
