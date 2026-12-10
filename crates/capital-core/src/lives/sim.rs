//! A house whose truth is known, scanned every hour, to test the lives of
//! the auctions against: one order book per item, in steps of ten minutes.
//! Sellers post 2-, 8- and 24-hour listings (most one copper under the
//! cheapest, some well above it), bots cancel and post again cheaper when
//! undercut, other sellers sometimes cancel an undercut listing and keep
//! the goods, buyers come at the hour's rhythm and take the cheapest units
//! they will pay for (in part from a stack of goods, whole auctions of the
//! rest), and what is not bought expires. The player posts a few lots a
//! day one copper under the cheapest and cancels some of them.
//!
//! Every hour the house is listed as the official feed lists it: ids,
//! items, units, unit prices and the band of time left, no seller. The
//! truth of every auction (posted when, for how long, bought, cancelled or
//! expired, when) is kept beside it. It proves the pipeline (lives read
//! right from the scans, chances recovered, the gate), not the real market.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::velocity::{RawAuction, TimeLeft};
use crate::{ItemId, Timestamp, DAY};

/// Midnight UTC of the first simulated day (8 December 2026).
pub const T0: Timestamp = 1_796_688_000;
/// The simulator's step, seconds.
const STEP: i64 = 600;
const STEPS_PER_HOUR: u32 = 6;
/// The first item id of the simulated house.
pub const FIRST_ITEM: ItemId = 500_000;
/// What the game's ids are when they are not the feed's.
pub const OTHER_IDS: u64 = 7_000_000_000;

/// The simulator's generator (deterministic).
pub struct Rng(pub u64);

impl Rng {
    pub fn unit(&mut self) -> f64 {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((self.0 >> 11) as f64) / ((1u64 << 53) as f64)
    }
    pub fn normal(&mut self) -> f64 {
        let (u1, u2) = (self.unit().max(1e-12), self.unit());
        (-2.0 * u1.ln()).sqrt() * (2.0 * std::f64::consts::PI * u2).cos()
    }
    pub fn poisson(&mut self, lambda: f64) -> u64 {
        if lambda <= 0.0 {
            return 0;
        }
        if lambda > 30.0 {
            return (lambda + lambda.sqrt() * self.normal()).round().max(0.0) as u64;
        }
        let l = (-lambda).exp();
        let (mut k, mut p) = (0u64, 1.0);
        loop {
            p *= self.unit();
            if p <= l {
                return k;
            }
            k += 1;
        }
    }
    fn geometric(&mut self, p: f64) -> u64 {
        ((1.0 - self.unit()).ln() / (1.0 - p).max(1e-9).ln()).floor().max(0.0) as u64 + 1
    }
    pub fn uniform(&mut self, a: f64, b: f64) -> f64 {
        a + (b - a) * self.unit()
    }
}

/// The hour's share of buyers (mean 1).
const PROFILE: [f64; 24] = [0.5, 0.4, 0.35, 0.3, 0.3, 0.35, 0.45, 0.6, 0.75, 0.85, 0.95, 1.0, 1.05, 1.1, 1.15, 1.2, 1.3, 1.45, 1.6, 1.75, 1.8, 1.7, 1.3, 0.8];

/// What is simulated.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct HouseSpec {
    pub name: String,
    pub items: usize,
    pub days: u32,
    pub seed: u64,
    /// Multiplies every item's sales a day (a thin market: well under 1).
    pub demand: f64,
    /// The chance an hour that a seller (not a bot) cancels a listing that
    /// was undercut and keeps the goods.
    pub cancel: f64,
    /// Lots the player posts a day, and the share he cancels.
    pub player_posts: u32,
    pub player_cancels: f64,
    /// Whether the game's ids of the player's auctions are the feed's.
    pub same_ids: bool,
}

impl HouseSpec {
    /// A house with plenty of trade.
    pub fn rich(seed: u64) -> HouseSpec {
        HouseSpec { name: "rich".into(), items: 120, days: 14, seed, demand: 1.0, cancel: 0.05, player_posts: 6, player_cancels: 0.15, same_ids: true }
    }

    /// A house where little sells.
    pub fn thin(seed: u64) -> HouseSpec {
        HouseSpec { name: "thin".into(), items: 8, days: 14, seed, demand: 0.03, cancel: 0.05, player_posts: 2, player_cancels: 0.15, same_ids: false }
    }

    /// A big house: tens of thousands of listings.
    pub fn big(seed: u64) -> HouseSpec {
        HouseSpec { name: "big".into(), items: 2_400, days: 10, seed, demand: 1.0, cancel: 0.05, player_posts: 6, player_cancels: 0.15, same_ids: true }
    }
}

/// How an auction really ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TrueEnd {
    Bought,
    Cancelled,
    Expired,
    /// Still listed when the simulation ended.
    Open,
}

/// The truth of one auction.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Truth {
    pub id: u64,
    pub item_id: ItemId,
    pub quantity: u64,
    pub unit_price: Copper,
    pub posted_at: Timestamp,
    pub hours: u32,
    pub end: TrueEnd,
    pub ended_at: Timestamp,
    /// Units bought, of the quantity.
    pub bought: u64,
}

/// One of the player's lots: the feed's id and the id the game gave it.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct PlayerPost {
    pub feed_id: u64,
    pub game_id: u64,
}

/// What the simulation did, besides the scans.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct HouseRun {
    /// By id (ids start at 1: index `id - 1`).
    pub truth: Vec<Truth>,
    pub player: Vec<PlayerPost>,
    /// Units really bought a day, by item.
    pub sold_per_day: HashMap<ItemId, f64>,
    pub scans: u32,
    /// Listings per scan, on average; new auctions an hour.
    pub listed: f64,
    pub new_per_hour: f64,
}

impl HouseRun {
    pub fn truth(&self, id: u64) -> Option<&Truth> {
        self.truth.get((id as usize).checked_sub(1)?).filter(|t| t.id == id)
    }
}

struct Auction {
    id: u64,
    price: Copper,
    left: u64,
    expires: Timestamp,
    /// The seller: −1 the player.
    owner: i32,
    /// When the player cancels it.
    cancel_at: Option<Timestamp>,
}

struct Item {
    id: ItemId,
    lambda: f64,
    commodity: bool,
    stack: f64,
    batch: f64,
    supply: f64,
    undercut: f64,
    value: f64,
    value0: f64,
    floors: Vec<f64>,
    bots: Vec<bool>,
    book: Vec<Auction>,
    bought: u64,
}

fn band(remaining: i64) -> TimeLeft {
    if remaining < 30 * 60 {
        TimeLeft::Short
    } else if remaining < 2 * 3_600 {
        TimeLeft::Medium
    } else if remaining < 12 * 3_600 {
        TimeLeft::Long
    } else {
        TimeLeft::VeryLong
    }
}

/// Runs the house, calling `on_scan` with every hourly listing (the first
/// at [`T0`]).
pub fn run(spec: &HouseSpec, on_scan: &mut dyn FnMut(Timestamp, &[RawAuction])) -> HouseRun {
    let mut rng = Rng(spec.seed.wrapping_mul(2_654_435_761).wrapping_add(97));
    let mut items: Vec<Item> = (0..spec.items)
        .map(|i| {
            let lambda = rng.uniform(3f64.ln(), 600f64.ln()).exp() * spec.demand.max(0.0);
            let commodity = rng.unit() < 0.7;
            let stack = if commodity { [1.0, 5.0, 10.0, 20.0][(rng.unit() * 4.0) as usize % 4] } else { 1.0 };
            let sellers = 2 + (rng.unit() * 14.0) as usize;
            let bots_share = rng.uniform(0.0, 0.5);
            let value = rng.uniform(5f64.ln(), 5_000f64.ln()).exp().round() * 10.0;
            Item {
                id: FIRST_ITEM + i as ItemId,
                lambda,
                commodity,
                stack,
                batch: [1.0, 3.0, 8.0][(rng.unit() * 3.0) as usize % 3],
                supply: rng.uniform(0.8, 1.6),
                undercut: rng.uniform(0.5, 0.95),
                value,
                value0: value,
                floors: (0..sellers).map(|_| rng.uniform(0.80, 0.95)).collect(),
                bots: (0..sellers).map(|_| rng.unit() < bots_share).collect(),
                book: Vec::new(),
                bought: 0,
            }
        })
        .collect();
    let mut out = HouseRun::default();
    let mut next_id = 0u64;
    let mut scan: Vec<RawAuction> = Vec::new();
    let mut listed_total = 0u64;
    let steps = spec.days * 24 * STEPS_PER_HOUR;
    // The player's posts of each day, by step.
    let mut player_steps: Vec<u32> = Vec::new();
    let mut new_auction = |out: &mut HouseRun, item: ItemId, qty: u64, price: Copper, at: Timestamp, hours: u32| -> u64 {
        next_id += 1;
        out.truth.push(Truth { id: next_id, item_id: item, quantity: qty, unit_price: price, posted_at: at, hours, end: TrueEnd::Open, ended_at: 0, bought: 0 });
        next_id
    };
    for s in 0..steps {
        let t = T0 + i64::from(s) * STEP;
        let hod = ((t.rem_euclid(DAY)) / 3_600) as usize;
        if s % (24 * STEPS_PER_HOUR) == 0 {
            for it in items.iter_mut() {
                it.value *= (rng.normal() * 0.03 - 0.05 * (it.value / it.value0).ln()).exp();
            }
            player_steps = (0..spec.player_posts).map(|_| s + (rng.unit() * f64::from(24 * STEPS_PER_HOUR)) as u32).collect();
        }
        // Expired, and the player's cancels.
        for it in items.iter_mut() {
            it.book.retain(|a| {
                if a.expires <= t {
                    let tr = &mut out.truth[(a.id - 1) as usize];
                    tr.end = TrueEnd::Expired;
                    tr.ended_at = a.expires;
                    return false;
                }
                if a.cancel_at.is_some_and(|c| c <= t) {
                    let tr = &mut out.truth[(a.id - 1) as usize];
                    tr.end = TrueEnd::Cancelled;
                    tr.ended_at = t;
                    return false;
                }
                true
            });
        }
        // The hourly listing, as the feed gives it.
        if s % STEPS_PER_HOUR == 0 {
            scan.clear();
            for it in &items {
                for a in &it.book {
                    scan.push(RawAuction { id: a.id, item_id: it.id, variant: String::new(), quantity: a.left, unit_price: a.price, time_left: band(a.expires - t) });
                }
            }
            scan.sort_by_key(|a| a.id);
            listed_total += scan.len() as u64;
            out.scans += 1;
            on_scan(t, &scan);
        }
        for it in items.iter_mut() {
            let v = it.value;
            // Bots answer an undercut: cancel, and post again a copper
            // under the cheapest. Other sellers sometimes take theirs back.
            let pmin = it.book.iter().map(|a| a.price).min();
            if let Some(mut pmin) = pmin {
                let mut reposts: Vec<(u64, i32, u32)> = Vec::new();
                let mut i = 0;
                while i < it.book.len() {
                    let a = &it.book[i];
                    if a.owner >= 0 && a.price > pmin {
                        let o = a.owner as usize;
                        let bot = it.bots[o];
                        let floor = it.floors[o] * v;
                        let cancel = if bot { rng.unit() < 0.5 / f64::from(STEPS_PER_HOUR) && (pmin - 1) as f64 >= floor } else { rng.unit() < spec.cancel / f64::from(STEPS_PER_HOUR) };
                        if cancel {
                            let a = it.book.swap_remove(i);
                            let tr = &mut out.truth[(a.id - 1) as usize];
                            tr.end = TrueEnd::Cancelled;
                            tr.ended_at = t;
                            if bot {
                                reposts.push((a.left, a.owner, out.truth[(a.id - 1) as usize].hours));
                            }
                            continue;
                        }
                    }
                    i += 1;
                }
                for (left, owner, hours) in reposts {
                    let price = (pmin - 1).max(1);
                    let id = new_auction(&mut out, it.id, left, price, t, hours);
                    it.book.push(Auction { id, price, left, expires: t + i64::from(hours) * 3_600, owner, cancel_at: None });
                    pmin = price;
                }
            }
            // New listings.
            let posts = rng.poisson(it.lambda * it.supply / it.stack / 24.0 / f64::from(STEPS_PER_HOUR));
            for _ in 0..posts {
                let o = (rng.unit() * it.floors.len() as f64) as usize % it.floors.len();
                let qty = if it.commodity { rng.poisson(it.stack).max(1) } else { 1 };
                let pmin = it.book.iter().map(|a| a.price).min();
                let dear = rng.unit() < 0.12;
                let price = match pmin {
                    _ if dear => (v * rng.uniform(1.1, 1.6)).round() as Copper,
                    Some(m) if rng.unit() < it.undercut && (m - 1) as f64 >= it.floors[o] * v => m - 1,
                    _ => (it.floors[o] * v).max(v * (rng.normal() * 0.08).exp()).round() as Copper,
                }
                .max(1);
                let u = rng.unit();
                let hours = if u < 0.65 { 24 } else if u < 0.90 { 8 } else { 2 };
                let id = new_auction(&mut out, it.id, qty, price, t, hours);
                it.book.push(Auction { id, price, left: qty, expires: t + i64::from(hours) * 3_600, owner: o as i32, cancel_at: None });
            }
            // Buyers.
            let orders = rng.poisson(it.lambda * PROFILE[hod] / 24.0 / f64::from(STEPS_PER_HOUR) / it.batch);
            if orders > 0 {
                it.book.sort_by(|a, b| a.price.cmp(&b.price).then(a.id.cmp(&b.id)));
                for _ in 0..orders {
                    let mut want = rng.geometric(1.0 / it.batch);
                    let wtp = v * (0.05 + 0.15 * rng.normal()).exp();
                    for a in it.book.iter_mut() {
                        if want == 0 || a.price as f64 > wtp {
                            break;
                        }
                        if a.left == 0 {
                            continue;
                        }
                        let take = if it.commodity { want.min(a.left) } else { a.left };
                        a.left -= take;
                        want = want.saturating_sub(take);
                        it.bought += take;
                        let tr = &mut out.truth[(a.id - 1) as usize];
                        tr.bought += take;
                        if a.left == 0 {
                            tr.end = TrueEnd::Bought;
                            tr.ended_at = t + (rng.unit() * STEP as f64) as i64;
                        }
                    }
                }
                it.book.retain(|a| a.left > 0);
            }
        }
        // The player's lots: a tenth of a day's sales one copper under the
        // cheapest, mostly for 24 hours.
        for _ in player_steps.iter().filter(|p| **p == s) {
            let liquid: Vec<usize> = (0..items.len()).filter(|i| items[*i].lambda >= 10.0).collect();
            let pick = if liquid.is_empty() { (rng.unit() * items.len() as f64) as usize % items.len().max(1) } else { liquid[(rng.unit() * liquid.len() as f64) as usize % liquid.len()] };
            let Some(it) = items.get_mut(pick) else { continue };
            let qty = if it.commodity { ((0.1 * it.lambda).round() as u64).max(1) } else { 1 };
            let price = match it.book.iter().map(|a| a.price).min() {
                Some(m) if (m - 1) as f64 >= 0.85 * it.value => m - 1,
                _ => it.value.round() as Copper,
            }
            .max(1);
            let hours = if rng.unit() < 0.7 { 24 } else { 8 };
            let cancel_at = (rng.unit() < spec.player_cancels).then(|| t + (rng.uniform(1.0, 6.0) * 3_600.0) as i64);
            let id = new_auction(&mut out, it.id, qty, price, t, hours);
            it.book.push(Auction { id, price, left: qty, expires: t + i64::from(hours) * 3_600, owner: -1, cancel_at });
            out.player.push(PlayerPost { feed_id: id, game_id: if spec.same_ids { id } else { id + OTHER_IDS } });
        }
    }
    let hours = f64::from(spec.days * 24).max(1.0);
    out.listed = listed_total as f64 / f64::from(out.scans.max(1));
    out.new_per_hour = out.truth.len() as f64 / hours;
    out.sold_per_day = items.iter().map(|it| (it.id, it.bought as f64 / f64::from(spec.days.max(1)))).collect();
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_house_lists_what_it_holds_and_keeps_the_truth() {
        let spec = HouseSpec { days: 2, items: 20, ..HouseSpec::rich(3) };
        let mut scans = 0;
        let mut seen = std::collections::HashSet::new();
        let run = run(&spec, &mut |at, auctions| {
            scans += 1;
            assert_eq!((at - T0) % 3_600, 0);
            for a in auctions {
                seen.insert(a.id);
                assert!(a.quantity > 0 && a.unit_price > 0);
            }
        });
        assert_eq!(scans, 48);
        assert!(run.truth.iter().enumerate().all(|(i, t)| t.id == i as u64 + 1));
        assert!(run.truth.iter().any(|t| t.end == TrueEnd::Bought) && run.truth.iter().any(|t| t.end == TrueEnd::Cancelled) && run.truth.iter().any(|t| t.end == TrueEnd::Expired));
        // Some auctions are bought before any scan sees them.
        assert!(seen.len() < run.truth.len());
        assert_eq!(run.player.len(), 12);
        assert!(run.listed > 0.0 && run.new_per_hour > 0.0);
    }
}
