//! A sample of the houses' real auctions, followed until they end, to know
//! how often the chance of selling the product gives comes true.
//!
//! The chance is the one auctions like these had at the end of December 2026
//! ([`capital_core::liquidity::sells_out`]): the units ahead and its own
//! against the sales of those hours. Here one in [`ONE_IN`] of the auctions
//! every house's sellers put at the lowest price (what the product advises)
//! is followed scan after scan with the rules of the player's own house
//! ([`step`], [`AuctionLife::outcome`]): gone before it could run out, or
//! not, within 2, 8 and 24 hours, beside what the formula said when it was
//! listed. So it is tested again every day on auctions it never saw.
//! Nobody's name is in it: the feed gives none.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::liquidity::{rhythm_over, sells_out};
use capital_core::lives::{band_code, band_of, hour_of, step, AuctionLife, Cell, LifeEnd, BREAK_SECS, HORIZONS};
use capital_core::velocity::{RawAuction, TimeLeft};
use capital_core::{ItemId, Timestamp, DAY};

/// One new auction at the lowest price in this many is followed (by its id,
/// scattered).
pub const ONE_IN: u64 = 32;
/// Days of counts kept.
pub const DAYS: i64 = 14;
/// The first day (since 1970-01-01) whose auctions are all told the chance of
/// today's formula: 2 January 2027. The counts of the days before hold what
/// the curve it replaced said.
pub const SAID_SINCE: i64 = 20_820;
/// A followed auction still there after this long is let go (none lasts
/// more than a day).
const LONGEST: i64 = 30 * 3_600;

/// A followed auction: its id, when it was first seen, its band then, its
/// [`Cell`] and the units ahead of it and its own over the item's usual day
/// of sales.
pub type Followed = (u64, Timestamp, i64, i64, f64);

/// What the auctions first seen on a day came to: the day (days since
/// 1970-01-01), the hours, the [`Cell`] over the whole day, the auctions,
/// those gone early, the chances said added up, and the squared errors.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Count(pub i64, pub u32, pub i64, pub u32, pub u32, pub f64, pub f64);

/// Whether an auction is one of those followed.
pub fn sampled(id: u64) -> bool {
    (id.wrapping_mul(0x9E37_79B9_7F4A_7C15) >> 32) % ONE_IN == 0
}

/// The chance the product gives an auction of selling within `horizon` hours
/// of `at`, with `load` days of sales ahead of it and its own, of an item
/// that sells `pace` a day.
pub fn said(load: f64, pace: f64, at: Timestamp, horizon: u32) -> f64 {
    sells_out(0.0, load / (f64::from(horizon) / 24.0 * rhythm_over(hour_of(at), horizon)), pace, 1.0)
}

/// By day, hours and class: auctions, those gone early, the chances said
/// added up, the squared errors.
type Sums = BTreeMap<(i64, u32, i64), (u32, u32, f64, f64)>;

/// Four figures of a number.
fn short(x: f64) -> f64 {
    format!("{x:.3e}").parse().unwrap_or(x)
}

fn life(f: &Followed, last_seen: Timestamp, end: LifeEnd, ended_at: Option<Timestamp>) -> AuctionLife {
    AuctionLife {
        auction_id: f.0,
        item_id: 0,
        quantity: 0,
        left: 0,
        unit_price: 0,
        first_seen: f.1,
        last_seen,
        band_first: band_of(f.2),
        band_last: TimeLeft::Short,
        rel_permille: 0,
        ahead: 0,
        day_sales: None,
        end,
        ended_at,
    }
}

/// A house's followed auctions and counts after one more scan: `previous`
/// (taken at `prev_at`) against `current` (taken at `at`), `sales` the
/// usual day of sales of the items. `comparable`: the two scans can be read
/// against each other; if not, or too far apart, what came of the auctions
/// followed is unknown from there on.
#[allow(clippy::too_many_arguments)]
pub fn follow(open: &[Followed], counts: &[Count], previous: &[RawAuction], prev_at: Timestamp, current: &[RawAuction], at: Timestamp, sales: &HashMap<ItemId, f64>, comparable: bool) -> (Vec<Followed>, Vec<Count>) {
    let today = at.div_euclid(DAY);
    let mut sums: Sums = counts.iter().filter(|c| c.0 > today - DAYS).map(|c| ((c.0, c.1, c.2), (c.3, c.4, c.5, c.6))).collect();
    let mut add = |f: &Followed, l: &AuctionLife| {
        for h in HORIZONS {
            let Some(gone) = l.outcome(h) else { continue };
            let p = said(f.4, Cell::from_code(f.3).pace(), f.1, h);
            let s = sums.entry((f.1.div_euclid(DAY), h, Cell::from_code(f.3).day().code())).or_default();
            s.0 += 1;
            s.1 += u32::from(gone);
            s.2 += p;
            s.3 += (f64::from(u8::from(gone)) - p).powi(2);
        }
    };
    let mut still = Vec::new();
    if !comparable || at - prev_at > BREAK_SECS {
        for f in open {
            add(f, &life(f, prev_at, LifeEnd::Cut, None));
        }
    } else {
        let s = step(previous, prev_at, current, at, sales);
        let ended: HashMap<u64, LifeEnd> = s.gone.iter().map(|g| (g.auction_id, g.end)).collect();
        for f in open {
            match ended.get(&f.0) {
                Some(end) => add(f, &life(f, prev_at, *end, Some(at))),
                None if at - f.1 > LONGEST => {}
                None => still.push(*f),
            }
        }
        for l in s.new.iter().filter(|l| sampled(l.auction_id)) {
            let (Some(cell), Some(day)) = (l.cell().filter(|c| c.rel == 0), l.day_sales.filter(|s| *s > 0.0)) else { continue };
            still.push((l.auction_id, at, band_code(l.band_first), cell.code(), short((l.ahead + l.quantity) as f64 / day)));
        }
    }
    let round = |x: f64| (x * 1_000.0).round() / 1_000.0;
    (still, sums.into_iter().map(|((d, h, c), (n, g, p, e))| Count(d, h, c, n, g, round(p), round(e))).collect())
}
