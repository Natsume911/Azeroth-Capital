//! The engine's own word on past days, checked on the days after
//! (`capital market-data replay`): on every house of the market data and
//! every day with a week behind it, the price book, the ranges and the
//! advice are worked out again by the app's functions from what was known
//! that evening, then set against the prices that came.
//!
//! * `waiting`: "in three days it is worth more N times in 10"
//!   ([`capital_core::outcome::wait_odds`]), with the units on sale and
//!   without them;
//! * `bargain`: "loses N times in 10" ([`capital_core::outcome::flip_outcome`])
//!   of every bargain found, resold at the next day's market value;
//! * `comeback`: the same of the bargains that count on the price coming
//!   back ([`capital_core::trading::FlipOpportunity::comeback`]), resold at
//!   the average market value of the three days after; `risen`: of those
//!   that count on a rise staying up;
//! * `range`: the prices one and three days later that fell inside the
//!   range said for eight in ten, and the same with ranges that do not look
//!   at the units on sale (`range, plain`).
//!
//! A later day's price is read as the app prices a sale: by the strategy
//! of the settings, from that day's market value and lowest price, so a
//! price that did not move counts as one that did not rise. It reads only;
//! nothing is written but its report. The sales a day are the latest
//! file's (the past ones are not kept).

use std::collections::{BTreeMap, HashMap};

use capital_core::backtest::decisions::{price_errors, DailyHouse};
use capital_core::calibration::{rel_class, PriceBands, PriceError, ANY};
use capital_core::hotfix::day_start;
use capital_core::moves::Offer;
use capital_core::outcome::{flip_outcome, wait_odds, Draws, SCENARIOS, SEED};
use capital_core::trading::{find_flips, FlipParams, Reference, ReferenceKind};
use capital_core::{ItemId, DAY};
use capital_engine::Settings;
use capital_sources::marketdata::{Current, History, Row};

use crate::guides::{market_key, price_book, Market};

/// The share of the prices a range is said to hold.
const RANGE: f64 = 0.8;
/// Falls the ranges say come five and one time in a hundred.
const FALLS: [(&str, f64, f64); 2] = [("fall of 5 in 100", 0.05, -1.644_854), ("fall of 1 in 100", 0.01, -2.326_348)];
/// Days of prices before the first evening replayed.
pub const WARMUP: usize = 6;
/// Sales a day an item needs: what sells less has no price to come.
const MIN_SOLD: f64 = 1.0;

/// One thing said and what came of it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Said {
    pub kind: &'static str,
    pub item: ItemId,
    /// The day it was said on, as the file counts them.
    pub t: usize,
    /// Where the price stood from its usual one
    /// ([`capital_core::calibration::rel_class`]) and the units on sale.
    pub rel: u8,
    pub offer: Option<Offer>,
    /// The chance said, and said without the units on sale.
    pub p: f64,
    pub plain: f64,
    pub came: bool,
    /// The gold said (its mean) and the gold that came, of a bargain.
    pub gold: [f64; 2],
}

/// What each item did in the whole world on each day of the history
/// ([`capital_core::moves::world_move`]), as it was known that evening.
pub fn world_moves(m: &Market) -> Vec<HashMap<ItemId, f64>> {
    let Some(history) = m.history else { return Vec::new() };
    let mut logs: Vec<HashMap<ItemId, Vec<f64>>> = vec![HashMap::new(); history.days.len()];
    let known = crate::guides::items_of(m.index);
    for (key, items) in &history.houses {
        let Some(market) = market_key(key) else { continue };
        let regimes = capital_core::hotfix::Regimes::resolve(capital_engine::hotfix::calendar(), Some(market.region.as_str()), &known);
        for (id, pts) in items {
            for (i, p) in pts.iter().enumerate().filter(|(_, p)| p.1 > 0) {
                let Some(day) = history.days.get(p.0 as usize).and_then(|d| day_start(d)) else { continue };
                let Some(usual) = crate::guides::usual_of(&history.days, &pts[..=i], regimes.start(*id, day + DAY - 1)) else { continue };
                logs[p.0 as usize].entry(*id).or_default().push((p.1 as f64 / usual as f64).ln());
            }
        }
    }
    logs.into_iter().map(|day| day.into_iter().filter_map(|(id, v)| Some((id, capital_core::moves::world_move(v)?))).collect()).collect()
}

/// Every evening of a house, said again and checked; `world`: what every
/// item did in the whole world each day (none known: an empty slice).
pub fn replay_house(settings: &Settings, m: &Market, key: &str, world: &[HashMap<ItemId, f64>]) -> Vec<Said> {
    let mut out = Vec::new();
    let (Some(history), Some(now), Some(market)) = (m.history, m.current.houses.get(key), market_key(key)) else { return out };
    let Some(points) = history.houses.get(key) else { return out };
    // (The last day is still going on: no price to check with.)
    let n = history.days.len().saturating_sub(1);
    let days: Vec<i64> = history.days[..n].iter().filter_map(|d| day_start(d)).map(|t| t / DAY).collect();
    if days.len() != n || n < WARMUP + 2 {
        return out;
    }
    let mut house = DailyHouse::new(market.house, days.clone());
    let mut lowest: HashMap<(ItemId, usize), i64> = HashMap::new();
    for (id, pts) in points {
        let mut v = vec![None; n];
        for p in pts.iter().filter(|p| (p.0 as usize) < n && p.1 > 0) {
            v[p.0 as usize] = Some((p.1, p.3));
            lowest.insert((*id, p.0 as usize), p.2);
        }
        house.prices.insert(*id, v);
        if let Some(s) = now.get(id).and_then(|r| r.sold_per_day()) {
            house.sold_per_day.insert(*id, s);
        }
    }
    let errors: Vec<PriceError> = price_errors(&house, 3);
    let draws = Draws::new(SCENARIOS, SEED, 0.0);
    for (t, &day) in days.iter().enumerate().take(n - 1).skip(WARMUP) {
        // What the ranges knew that evening.
        let known: Vec<PriceError> = errors.iter().copied().filter(|e| e.t + e.h as usize <= t).collect();
        let bands = PriceBands { ships: true, ..PriceBands::fit(&known) };
        let blind: Vec<PriceError> = known.iter().map(|e| PriceError { offer: ANY, ..*e }).collect();
        let plain_bands = PriceBands { ships: true, ..PriceBands::fit(&blind) };
        for e in errors.iter().filter(|e| e.t == t) {
            for (kind, b) in [("range", &bands), ("range, plain", &plain_bands)] {
                let Ok((q, _)) = b.band(f64::from(e.h), e.class()) else { continue };
                let offer = [Offer::Fewer, Offer::Same, Offer::More].into_iter().find(|o| *o as u8 == e.offer);
                out.push(Said { kind, item: 0, t, rel: e.rel, offer, p: RANGE, plain: RANGE, came: (q.p10..=q.p90).contains(&e.r), gold: [0.0; 2] });
                if kind == "range" {
                    for (kind, p, z) in FALLS {
                        out.push(Said { kind, item: 0, t, rel: e.rel, offer, p, plain: p, came: e.r < q.drawn(z), gold: [0.0; 2] });
                    }
                }
            }
        }
        let rows: BTreeMap<ItemId, Row> = house
            .prices
            .keys()
            .filter_map(|id| {
                let (value, units) = house.price(*id, t)?;
                let mut r = Row::new(value, *lowest.get(&(*id, t))?, units, now.get(id).map_or(1, |r| r.auctions), None);
                r.sales = now.get(id).and_then(|r| r.sales);
                r.sold = now.get(id).and_then(|r| r.sold);
                Some((*id, r))
            })
            .collect();
        let current = Current { updated: String::new(), houses: BTreeMap::from([(key.to_string(), rows)]) };
        let past = points.iter().map(|(id, v)| (*id, v.iter().copied().filter(|p| p.0 as usize <= t).collect())).collect();
        let before = History { days: history.days.clone(), houses: BTreeMap::from([(key.to_string(), past)]) };
        let that_day = Market { index: m.index, current: &current, history: Some(&before) };
        let Some(book) = price_book(settings, &that_day, key, &HashMap::new(), day * DAY + DAY - 1) else { continue };
        let book = book.with_world_moves(world.get(t).cloned().unwrap_or_default());
        // What a unit put on sale on a later day is priced at.
        let worth = |id: ItemId, d: usize| -> Option<i64> {
            let (value, _) = house.price(id, d).filter(|_| d < n)?;
            Some(book.priced_at(value, *lowest.get(&(id, d))?))
        };
        for q in book.quotes().filter(|q| q.sold_per_day.is_some_and(|s| s >= MIN_SOLD) && !book.versioned(q.item_id)) {
            let (Some(later), Some(sale)) = (worth(q.item_id, t + 3), book.sell_price(q.item_id)) else { continue };
            let (Some(plain), Some(p)) = (wait_odds(&book, &plain_bands, q.item_id, &draws), wait_odds(&book, &bands, q.item_id, &draws)) else { continue };
            out.push(Said { kind: "waiting", item: q.item_id, t, rel: rel_class(q.market_value, book.usual(q.item_id)), offer: book.offer(q.item_id), p, plain, came: later > sale, gold: [0.0; 2] });
        }
        let refs: HashMap<ItemId, Reference> = book.quotes().filter_map(|q| Some((q.item_id, Reference { price: book.usual(q.item_id)?, kind: ReferenceKind::HistoryMedian }))).collect();
        let params = FlipParams { budget: crate::audit::BUDGET, min_discount: settings.flip_min_discount, min_sold_per_day: settings.flip_min_sold_per_day, ..Default::default() };
        for f in find_flips(&book, &refs, &params) {
            // (At the market value: the day's lowest is the next bargain, not
            // what a listing beside it fetches.)
            let after: Vec<i64> = (t + 1..=t + if f.ahead { 3 } else { 1 }).filter(|d| *d < n).filter_map(|d| house.price(f.item_id, d)).map(|p| p.0).collect();
            let Some(q) = book.quote(f.item_id).filter(|_| !after.is_empty()) else { continue };
            let later = after.iter().sum::<i64>() / after.len() as i64;
            let outcome = flip_outcome(&book, &bands, &f, &draws).0;
            let Some(p) = outcome.p_loss else { continue };
            let Some(plain) = flip_outcome(&book, &plain_bands, &f, &draws).0.p_loss else { continue };
            let gold = (book.fees.net_of_cut(later).saturating_mul(f.quantity as i64) - f.total_cost) as f64;
            out.push(Said { kind: if f.comeback { "comeback" } else if f.ahead { "risen" } else { "bargain" }, item: f.item_id, t, rel: rel_class(q.market_value, book.usual(f.item_id)), offer: book.offer(f.item_id), p, plain, came: gold < 0.0, gold: [outcome.mean as f64, gold] });
        }
    }
    out
}

/// Every house of the market data, four at a time.
pub fn replay(settings: &Settings, m: &Market) -> Vec<Said> {
    let keys: Vec<&String> = m.current.houses.keys().collect();
    let world = world_moves(m);
    let world = &world;
    let mut out = Vec::new();
    for some in keys.chunks(4) {
        std::thread::scope(|s| {
            let running: Vec<_> = some.iter().map(|k| s.spawn(|| replay_house(settings, m, k, world))).collect();
            for r in running {
                out.extend(r.join().unwrap_or_default());
            }
        });
    }
    out
}

fn mean(v: impl Iterator<Item = f64>) -> f64 {
    let (n, s) = v.fold((0u32, 0.0), |(n, s), x| (n + 1, s + x));
    if n == 0 { 0.0 } else { s / f64::from(n) }
}

/// Said against what came, in times out of ten, by where the price stood
/// and what was on sale.
pub fn report(said: &[Said]) -> String {
    let mut out = String::new();
    for (kind, what) in [
        ("waiting", "worth more three days later"),
        ("bargain", "resold at a loss the day after"),
        ("risen", "resold at a loss in the three days after"),
        ("comeback", "resold at a loss in the three days after"),
        ("range", "inside the range"),
        ("range, plain", "inside the range that does not look at the units on sale"),
        (FALLS[0].0, "lower than the range says 5 prices in 100 end"),
        (FALLS[1].0, "lower than the range says 1 price in 100 ends"),
    ] {
        let of: Vec<&Said> = said.iter().filter(|s| s.kind == kind).collect();
        if of.is_empty() {
            continue;
        }
        out.push_str(&format!("{kind}: {} cases, {what}: said {:.2} of 10, came {:.2}\n", of.len(), mean(of.iter().map(|s| s.p)) * 10.0, mean(of.iter().map(|s| f64::from(u8::from(s.came)))) * 10.0));
        if matches!(kind, "waiting" | "bargain" | "risen" | "comeback") {
            let brier = |f: fn(&Said) -> f64| mean(of.iter().map(|s| (f(s) - f64::from(u8::from(s.came))).powi(2)));
            out.push_str(&format!("  mean squared error {:.4}; without the units on sale {:.4}\n", brier(|s| s.p), brier(|s| s.plain)));
        }
        if matches!(kind, "bargain" | "risen" | "comeback") {
            for o in [Some(Offer::Fewer), Some(Offer::Same), Some(Offer::More)] {
                let c: Vec<&&Said> = of.iter().filter(|s| s.offer == o).collect();
                let sum = |k: usize| c.iter().map(|s| s.gold[k]).sum::<f64>() / 10_000.0;
                out.push_str(&format!("  gold, on sale {:6} said {:9.0}g  came {:9.0}g\n", o.map_or("-", Offer::as_str), sum(0), sum(1)));
            }
        }
        for rel in 0..=capital_core::calibration::REL_NONE {
            for o in [Some(Offer::Fewer), Some(Offer::Same), Some(Offer::More), None] {
                let c: Vec<&&Said> = of.iter().filter(|s| s.rel == rel && s.offer == o).collect();
                if c.len() < 30 {
                    continue;
                }
                out.push_str(&format!(
                    "  price {:14} on sale {:6} {:7} cases  said {:4.1}  without {:4.1}  came {:4.1}\n",
                    capital_core::calibration::rel_name(rel),
                    o.map_or("-", Offer::as_str),
                    c.len(),
                    mean(c.iter().map(|s| s.p)) * 10.0,
                    mean(c.iter().map(|s| s.plain)) * 10.0,
                    mean(c.iter().map(|s| f64::from(u8::from(s.came)))) * 10.0
                ));
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_sources::marketdata::Index;

    /// What happens to a price from day [`BREAK`] on: a market whose truth
    /// is known.
    #[derive(Clone, Copy, Debug, PartialEq)]
    enum Case {
        /// Nothing: it moves about its level.
        Calm,
        /// It falls to two fifths for good, with two and a half times the
        /// units on sale (a recipe made worthless by a hotfix).
        Crash,
        /// A tenth less every day, a fifth more on sale every day.
        Slide,
        /// Somebody buys the house out and asks four times the price for
        /// two days; then it is as before.
        Reset,
        /// Five times the units on sale at two thirds of the price for
        /// three days; then it is as before.
        Flood,
        /// A third more every day for four days, less and less on sale.
        Boom,
        /// About one sale a day, at prices all over the place.
        Thin,
        /// One auction at a tenth of the price every day.
        Bait,
    }

    const CASES: [Case; 8] = [Case::Calm, Case::Crash, Case::Slide, Case::Reset, Case::Flood, Case::Boom, Case::Thin, Case::Bait];
    const BREAK: usize = 9;
    const DAYS: usize = 17;
    const EACH: usize = 60;

    /// A house with [`EACH`] items of every case, and its days.
    fn world() -> (Current, History) {
        let d = Draws::new(DAYS, 20_261_227, 0.0);
        let days: Vec<String> = (0..DAYS).map(|t| format!("2026-12-{:02}", t + 10)).collect();
        let (mut rows, mut history) = (BTreeMap::new(), BTreeMap::new());
        for (c, case) in CASES.iter().enumerate() {
            for i in 0..EACH {
                let id = (1_000 * (c + 1) + i) as ItemId;
                let key = u64::from(id) << 8;
                let level = 10f64.powf(3.0 + 2.0 * d.u(0, key + 1));
                let sold = if *case == Case::Thin { 0.6 + d.u(0, key + 2) } else { 6.0 + 60.0 * d.u(0, key + 2) };
                let units = sold * (3.0 + 5.0 * d.u(0, key + 3));
                let mut points = Vec::new();
                for t in 0..DAYS {
                    let since = t as f64 - BREAK as f64;
                    let on = t >= BREAK;
                    let (price, offer): (f64, f64) = match case {
                        Case::Crash if on => (0.4, 2.5),
                        Case::Slide if on => (0.9f64.powf(since + 1.0), 1.2f64.powf(since + 1.0)),
                        Case::Reset if on && since < 2.0 => (4.0, 0.3),
                        Case::Flood if on && since < 3.0 => (0.66, 5.0),
                        Case::Boom if on => (1.33f64.powf((since + 1.0).min(4.0)), 0.75f64.powf((since + 1.0).min(4.0))),
                        _ => (1.0, 1.0),
                    };
                    let noise = if *case == Case::Thin { 0.4 } else { 0.06 };
                    let market = level * price * (noise * d.z(t, key + 4)).exp();
                    // One day in four somebody sells low.
                    let low = match case {
                        Case::Bait => 0.1,
                        _ if d.u(t, key + 5) < 0.25 => 0.45 + 0.25 * d.u(t, key + 6),
                        _ => 0.92 + 0.05 * d.u(t, key + 6),
                    };
                    let on_sale = (units * offer * (0.2 * d.z(t, key + 7)).exp()).max(1.0);
                    points.push((t as u32, market.round() as i64, (market * low).round().max(1.0) as i64, on_sale.round() as u64));
                }
                let last = points[DAYS - 1];
                rows.insert(id, Row { sales: Some((sold, Some(sold * 0.8), Some(sold * 1.2), 40, 7)), ..Row::new(last.1, last.2, last.3, 12, Some(sold)) });
                history.insert(id, points);
            }
        }
        let key = "eu-normal-alliance".to_string();
        (Current { updated: String::new(), houses: BTreeMap::from([(key.clone(), rows)]) }, History { days, houses: BTreeMap::from([(key, history)]) })
    }

    #[test]
    fn bargains_hold_in_markets_that_break() {
        let (current, history) = world();
        let index = Index::default();
        let m = Market { index: &index, current: &current, history: Some(&history) };
        let said = replay_house(&Settings::default(), &m, "eu-normal-alliance", &[]);
        // From the evening it breaks on. (The evening before, nobody knows:
        // what is bought then is lost in the crash, and only then.)
        for (c, case) in CASES.iter().enumerate() {
            let of: Vec<&Said> = said.iter().filter(|s| s.kind == "bargain" && s.item as usize / 1_000 == c + 1 && s.t >= BREAK).collect();
            let sum = |k: usize| of.iter().map(|s| s.gold[k]).sum::<f64>() / 10_000.0;
            let (n, lost, gold, came) = (of.len(), of.iter().filter(|s| s.came).count(), sum(0), sum(1));
            let told = format!("{case:?}: {n} bargains, {lost} lost, gold said {gold:.0} came {came:.0}");
            if *case == Case::Thin {
                assert_eq!(n, 0, "{told}");
                continue;
            }
            // Bought low, they stay worth it, and most of the gold said comes.
            assert!(n >= 15 && lost * 20 <= n && came >= 0.55 * gold && gold > 0.0, "{told}");
            // Nothing is bought against a price somebody has just inflated.
            if *case == Case::Reset {
                assert!(of.iter().all(|s| s.t >= BREAK + 2), "{told}");
            }
        }
        // The units on sale tell the crowded evenings of the flood.
        let crowded = |t: usize| said.iter().filter(|s| s.kind == "waiting" && s.item / 1_000 == 5 && s.t == t && s.offer == Some(Offer::More)).count();
        assert!(crowded(BREAK - 1) <= 3 && crowded(BREAK) >= EACH * 8 / 10, "{} {}", crowded(BREAK - 1), crowded(BREAK));
    }

    #[test]
    fn what_was_said_is_told_beside_what_came() {
        let one = |kind, p, came, gold| Said { kind, item: 1, t: 9, rel: 3, offer: Some(Offer::More), p, plain: 0.1, came, gold };
        let mut said: Vec<Said> = (0..40).map(|i| one("bargain", 0.25, i % 4 == 0, [10_000.0, if i % 4 == 0 { -10_000.0 } else { 20_000.0 }])).collect();
        said.push(one("waiting", 0.5, true, [0.0; 2]));
        let text = report(&said);
        assert!(text.contains("bargain: 40 cases, resold at a loss the day after: said 2.50 of 10, came 2.50"), "{text}");
        assert!(text.contains("mean squared error 0.1875; without the units on sale 0.2100"), "{text}");
        assert!(text.contains("gold, on sale more   said        40g  came        50g"), "{text}");
        assert!(text.contains("on sale more        40 cases  said  2.5  without  1.0  came  2.5"), "{text}");
        assert!(text.contains("waiting: 1 cases, worth more three days later"), "{text}");
    }
}
