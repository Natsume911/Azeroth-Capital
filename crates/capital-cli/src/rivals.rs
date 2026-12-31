//! The app's bargains against the classical ways of finding them, on the
//! same evenings of the same houses with the same gold
//! (`capital market-data rivals`; the website's comparison page shows the
//! file it writes, rivals.json.gz, made once a day).
//!
//! A buyer stands at each auction house every evening with a purse and
//! reads the lowest price of each item. A method says what an item is worth;
//! an item on sale far enough under that is bought, one unit, until the
//! purse or the evening's purchases run out. Everything bought is resold at
//! the average market value of the three days after, the house's cut taken.
//! Nobody knows more than that evening did, but for one thing, the same for
//! all: how many of an item sell a day is what is known now.
//!
//! The evenings up to [`SET`] are those the app's rule was measured on: it
//! has an advantage there, so the later ones are counted apart.
//!
//! The methods:
//!
//! * the app's rule, with the world's prices and without them
//!   ([`capital_core::trading::find_flips`]);
//! * a weighted average of two weeks: the day's market value (the cheapest
//!   15 to 30 % of the units, outliers out) averaged over 14 days and today,
//!   the weight of a day halving every 2.2 days. It is how TradeSkillMaster
//!   describes its market value on its support pages, worked out here on
//!   this data: not its own numbers, which are not used;
//! * the plain average of two weeks, the median of one, and today's price.
//!
//! They buy under a share of what an item is worth ([`Rival::under`]); the
//! usual advice for such averages is 60 to 70 %. All go through the same
//! list in the same order ([`place`]) and need the same sales a day, so that
//! only the price they believe in differs.

use std::collections::{BTreeMap, HashMap};
use std::ops::Range;

use serde::Serialize;

use capital_core::fees::FeeSchedule;
use capital_core::hotfix::day_start;
use capital_core::trading::{ahead_more, find_flips, FlipOpportunity, FlipParams, Reference, ReferenceKind, AHEAD_MORE};
use capital_core::pricing::PriceBook;
use capital_core::{ItemId, DAY};
use capital_engine::Settings;
use capital_sources::marketdata::{Current, History, Row};

use crate::guides::{market_key, price_book, Market};
use crate::replay::{world_moves, WARMUP};

/// The first evening the app's rule knew nothing of when it was set.
pub const SET: &str = "2026-12-27";
/// The days after an evening its purchases are resold in.
pub const RESALE_DAYS: usize = 3;
/// The purchases an evening has room for, and the purses tried (copper).
pub const PURCHASES: usize = 30;
pub const PURSES: [i64; 3] = [100_000, 1_000_000, 10_000_000];
/// Half the weight every this many days, over this many days and today.
const HALF_LIFE: f64 = 2.2;
const AVERAGE_DAYS: usize = 14;
/// The change on trial: with gold to spare every bargain asked to earn this
/// much less (15 % instead of 20 % from 1,000g, as [`ahead_more`] goes). On
/// the whole books of 23 December 2026 it earned 96g an evening against 82g
/// at 1,000g, losing 12g against 8g on the bad ones; with 100g, 20 % did
/// best.
const LESS_ASKED: f64 = 0.05;
/// The least a purchase must be expected to earn, as the app's own.
const LEAST_GAIN: i64 = 100;

/// A way of saying what an item is worth.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Method {
    App,
    AppAlone,
    /// The app's with a change on trial ([`LESS_ASKED`]), to be judged on
    /// the evenings since [`SET`]: in the file, not on the website.
    AppTrial,
    /// The app's in the order it has now ([`capital_core::trading::purse_worth`],
    /// changed on 31 December 2026 after looking at the evening of the
    /// 27th): to be judged on the evenings since then, in the file and not
    /// on the website.
    AppNext,
    WeightedAverage,
    PlainAverage,
    WeekMedian,
    Today,
}

/// A method and how far under its price it buys.
#[derive(Clone, Copy, Debug)]
struct Rival {
    method: Method,
    under: f64,
}

/// The shares of the price the classical methods are tried at.
const SHARES: [f64; 3] = [0.6, 0.7, 0.8];

/// The place of a purchase in an evening's list, the first the highest: its
/// gain on what it costs and a thirtieth of the purse, the app's
/// order when its rule was set on [`SET`]. It stays for as long as those
/// evenings are what the website shows, whatever the app does since: once
/// the version with the new order is out, that one takes its place and
/// [`SET`] moves to the first evening it knew nothing of.
fn place(gain: i64, cost: i64, purse: i64) -> f64 {
    gain as f64 / (cost.max(0) as f64 + purse.max(0) as f64 / PURCHASES as f64).max(1.0)
}

/// The gain [`place`] counts for one of the app's bargains: at the price of
/// three days from now where the world's tells it (as much as a bargain may
/// count on), else what the bargain says.
fn counted(book: &PriceBook, f: &FlipOpportunity) -> i64 {
    let days = capital_core::pricing::COMEBACK_DAYS;
    let coming = book.world_move(f.item_id).filter(|_| !f.ahead).and_then(|_| book.expected_price(f.item_id, days)).and_then(|p| match book.quote(f.item_id) {
        Some(q) if p > q.market_value => book.comeback_price(f.item_id),
        _ => Some(p),
    });
    let more = coming.map_or(0, |p| book.fees.net_of_cut((p as f64 * 0.98).floor() as i64) - book.fees.net_of_cut(f.sell_unit));
    f.total_profit + more.max(0) * f.quantity as i64
}

/// What a method did over all the evenings with one purse.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Tally {
    pub evenings: u32,
    pub bought: u32,
    /// Bought that earned.
    pub paid: u32,
    /// Copper spent, expected to be earned, earned, and lost on the bad ones.
    pub spent: i64,
    pub said: i64,
    pub earned: i64,
    pub lost: i64,
}

impl Tally {
    fn add(&mut self, o: &Tally) {
        self.evenings += o.evenings;
        self.bought += o.bought;
        self.paid += o.paid;
        self.spent += o.spent;
        self.said += o.said;
        self.earned += o.earned;
        self.lost += o.lost;
    }
}

/// A line of the comparison: a method (`under`: the share of its price it
/// buys under; none for the app's rule, which has its own) with a purse.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Line {
    pub method: Method,
    pub under: Option<f64>,
    pub purse: i64,
    #[serde(flatten)]
    pub tally: Tally,
}

/// How far a method's price was from the market value `days` later: the
/// average of `|ln(price / market value)|`, each held to 2.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Miss {
    pub method: Method,
    pub days: usize,
    pub cases: u32,
    pub error: f64,
}

/// The app's bargains of a kind ([`KINDS`]) with the middle purse, bought or
/// not: how many, and how many paid.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Kind {
    pub kind: &'static str,
    pub found: u32,
    pub paid: u32,
}

/// Cheap for today's price; for the price of the days ahead, down at this
/// house alone, or up everywhere.
const KINDS: [&str; 3] = ["sure", "comeback", "risen"];

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Comparison {
    pub first: String,
    pub last: String,
    pub houses: usize,
    pub evenings: usize,
    pub lines: Vec<Line>,
    pub misses: Vec<Miss>,
    pub kinds: Vec<Kind>,
}

/// The website's file.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Report {
    pub version: u32,
    pub updated: String,
    pub set: &'static str,
    pub resale_days: usize,
    pub purchases: usize,
    /// The evenings before [`SET`], and those from it on.
    pub before: Option<Comparison>,
    pub since: Option<Comparison>,
}

/// One thing a method would buy.
struct Offer {
    worth: f64,
    cost: i64,
    said: i64,
    came: i64,
}

fn shop(mut offers: Vec<Offer>, purse: i64) -> Tally {
    offers.sort_by(|a, b| b.worth.total_cmp(&a.worth));
    let (mut left, mut t) = (purse, Tally { evenings: 1, ..Default::default() });
    for o in offers {
        if t.bought as usize >= PURCHASES {
            break;
        }
        if o.cost > left {
            continue;
        }
        left -= o.cost;
        let gain = o.came - o.cost;
        t.bought += 1;
        t.paid += u32::from(gain > 0);
        t.spent += o.cost;
        t.said += o.said;
        t.earned += gain;
        t.lost += (-gain).max(0);
    }
    t
}

/// What each classical method makes of an item's days, today's the last
/// (`None` where a day has no price).
fn worths(days: &[Option<i64>]) -> [(Method, Option<f64>); 4] {
    let back = &days[days.len().saturating_sub(AVERAGE_DAYS + 1)..];
    let average = |half: f64| {
        let (mut sum, mut weight) = (0.0, 0.0);
        for (ago, v) in back.iter().rev().enumerate().filter_map(|(i, v)| v.map(|v| (i, v))) {
            let w = 0.5f64.powf(ago as f64 / half);
            sum += v as f64 * w;
            weight += w;
        }
        (weight > 0.0).then_some(sum / weight)
    };
    let mut week: Vec<i64> = days[days.len().saturating_sub(7)..].iter().flatten().copied().collect();
    week.sort_unstable();
    [
        (Method::WeightedAverage, average(HALF_LIFE)),
        (Method::PlainAverage, average(f64::INFINITY)),
        (Method::WeekMedian, (week.len() >= 3).then(|| week[week.len() / 2] as f64)),
        (Method::Today, days.last().copied().flatten().map(|v| v as f64)),
    ]
}

#[derive(Default)]
struct Sums {
    tallies: BTreeMap<(Method, u32, i64), Tally>,
    misses: BTreeMap<(Method, usize), (u32, f64)>,
    kinds: [(u32, u32); 3],
}

fn house(settings: &Settings, m: &Market, key: &str, world: &[HashMap<ItemId, f64>], evenings: Range<usize>) -> Sums {
    let mut sums = Sums::default();
    let Sums { tallies, misses, kinds } = &mut sums;
    let (Some(history), Some(now), Some(market)) = (m.history, m.current.houses.get(key), market_key(key)) else { return sums };
    let Some(points) = history.houses.get(key) else { return sums };
    // (The last day is still going on.)
    let n = history.days.len().saturating_sub(1);
    let fees: FeeSchedule = settings.fees_for(market.house);
    // Every item's market value and lowest price, day by day.
    let mut value: BTreeMap<ItemId, Vec<Option<i64>>> = BTreeMap::new();
    let mut lowest: HashMap<(ItemId, usize), (i64, u64)> = HashMap::new();
    for (id, pts) in points {
        let v = value.entry(*id).or_insert_with(|| vec![None; n]);
        for p in pts.iter().filter(|p| (p.0 as usize) < n && p.1 > 0) {
            v[p.0 as usize] = Some(p.1);
            lowest.insert((*id, p.0 as usize), (p.2, p.3));
        }
    }
    let sold = |id: ItemId| now.get(&id).and_then(Row::sold_per_day).filter(|s| *s >= settings.flip_min_sold_per_day);
    for t in evenings {
        let Some(day) = history.days.get(t).and_then(|d| day_start(d)) else { continue };
        let after = |id: ItemId, days: usize| -> Option<i64> {
            let v: Vec<i64> = value.get(&id)?[t + 1..=t + days].iter().flatten().copied().collect();
            (!v.is_empty()).then(|| v.iter().sum::<i64>() / v.len() as i64)
        };
        // The app's own book of that evening.
        let rows: BTreeMap<ItemId, Row> = value
            .iter()
            .filter_map(|(id, v)| {
                let (low, units) = *lowest.get(&(*id, t))?;
                let mut r = Row::new(v[t]?, low, units, now.get(id).map_or(1, |r| r.auctions), None);
                r.sales = now.get(id).and_then(|r| r.sales);
                r.sold = now.get(id).and_then(|r| r.sold);
                Some((*id, r))
            })
            .collect();
        let current = Current { updated: String::new(), houses: BTreeMap::from([(key.to_string(), rows)]) };
        let past = points.iter().map(|(id, v)| (*id, v.iter().copied().filter(|p| p.0 as usize <= t).collect())).collect();
        let before = History { days: history.days.clone(), houses: BTreeMap::from([(key.to_string(), past)]) };
        let Some(alone) = price_book(settings, &Market { index: m.index, current: &current, history: Some(&before) }, key, &HashMap::new(), day + DAY - 1) else { continue };
        let book = alone.clone().with_world_moves(world.get(t).cloned().unwrap_or_default());
        for purse in PURSES {
            for (method, book, less) in [(Method::App, &book, 0.0), (Method::AppAlone, &alone, 0.0), (Method::AppTrial, &book, LESS_ASKED), (Method::AppNext, &book, 0.0)] {
                let refs: HashMap<ItemId, Reference> = book.quotes().filter_map(|q| Some((q.item_id, Reference { price: book.usual(q.item_id)?, kind: ReferenceKind::HistoryMedian }))).collect();
                let params = FlipParams { budget: purse, min_discount: settings.flip_min_discount - less * (1.0 - ahead_more(purse) / AHEAD_MORE), min_sold_per_day: settings.flip_min_sold_per_day, ..Default::default() };
                let found = find_flips(book, &refs, &params);
                let places = found.len();
                if method == Method::App && purse == PURSES[1] {
                    for f in &found {
                        let Some(came) = after(f.item_id, RESALE_DAYS) else { continue };
                        let k = &mut kinds[if f.comeback { 1 } else { usize::from(f.ahead) * 2 }];
                        k.0 += 1;
                        k.1 += u32::from(fees.net_of_cut(came) > f.buy_unit);
                    }
                }
                let offers = found
                    .iter()
                    .enumerate()
                    .filter_map(|(i, f)| Some(Offer { worth: if method == Method::AppNext { (places - i) as f64 } else { place(counted(book, f), f.total_cost, purse) }, cost: f.total_cost, said: f.total_profit, came: fees.net_of_cut(after(f.item_id, RESALE_DAYS)?) * f.quantity as i64 }))
                    .collect();
                tallies.entry((method, 0, purse)).or_default().add(&shop(offers, purse));
            }
        }
        // The classical ones, on the same prices.
        let mut believed: Vec<(Method, ItemId, f64)> = Vec::new();
        for (id, v) in value.iter().filter(|(id, v)| v[t].is_some() && sold(**id).is_some()) {
            believed.extend(worths(&v[..=t]).into_iter().filter_map(|(m, w)| Some((m, *id, w?))));
            believed.extend(book.expected_price(*id, 1.0).map(|w| (Method::App, *id, w as f64)));
        }
        for (method, id, worth) in &believed {
            for days in 1..=RESALE_DAYS {
                let expected = match method {
                    Method::App => book.expected_price(*id, days as f64).map(|w| w as f64),
                    _ => Some(*worth),
                };
                let (Some(expected), Some(came)) = (expected, value[id][t + days]) else { continue };
                let miss = misses.entry((*method, days)).or_default();
                miss.0 += 1;
                miss.1 += (expected.max(1.0) / came as f64).ln().abs().min(2.0);
            }
        }
        for rival in [Method::WeightedAverage, Method::PlainAverage, Method::WeekMedian, Method::Today].into_iter().flat_map(|method| SHARES.map(|under| Rival { method, under })) {
            for purse in PURSES {
                let offers = believed
                    .iter()
                    .filter(|b| b.0 == rival.method)
                    .filter_map(|(_, id, worth)| {
                        let cost = lowest.get(&(*id, t))?.0;
                        let gain = fees.net_of_cut((worth * 0.98) as i64) - cost;
                        (cost > 0 && cost as f64 <= worth * rival.under && gain >= LEAST_GAIN).then_some(())?;
                        Some(Offer { worth: place(gain, cost, purse), cost, said: gain, came: fees.net_of_cut(after(*id, RESALE_DAYS)?) })
                    })
                    .collect();
                tallies.entry((rival.method, (rival.under * 100.0).round() as u32, purse)).or_default().add(&shop(offers, purse));
            }
        }
    }
    sums
}

/// The evenings the comparison can judge (a week of prices before, the
/// resale days after), and which of them are from [`SET`] on.
fn evenings(days: &[String]) -> (Range<usize>, Range<usize>) {
    let end = days.len().saturating_sub(1 + RESALE_DAYS).max(WARMUP);
    let set = days.iter().position(|d| d.as_str() >= SET).unwrap_or(end).clamp(WARMUP, end);
    (WARMUP..set, set..end)
}

/// All the methods on every evening there is, those before [`SET`] apart.
pub fn compare(settings: &Settings, m: &Market, updated: String) -> Option<Report> {
    let (before, since) = evenings(&m.history?.days);
    let world = world_moves(m);
    let of = |e: Range<usize>| (!e.is_empty()).then(|| compare_on(settings, m, &world, e));
    let (before, since) = (of(before), of(since));
    (before.is_some() || since.is_some()).then_some(Report { version: 1, updated, set: SET, resale_days: RESALE_DAYS, purchases: PURCHASES, before, since })
}

fn compare_on(settings: &Settings, m: &Market, world: &[HashMap<ItemId, f64>], evenings: Range<usize>) -> Comparison {
    let days = m.history.map_or(&[][..], |h| &h.days);
    let keys: Vec<&String> = m.current.houses.keys().collect();
    let Sums { mut tallies, mut misses, mut kinds } = Sums::default();
    for some in keys.chunks(4) {
        std::thread::scope(|s| {
            let running: Vec<_> = some.iter().map(|k| s.spawn(|| house(settings, m, k, world, evenings.clone()))).collect();
            for one in running.into_iter().filter_map(|r| r.join().ok()) {
                for (k, v) in one.tallies {
                    tallies.entry(k).or_default().add(&v);
                }
                for (k, (cases, sum)) in one.misses {
                    let to = misses.entry(k).or_default();
                    to.0 += cases;
                    to.1 += sum;
                }
                for (to, k) in kinds.iter_mut().zip(one.kinds) {
                    to.0 += k.0;
                    to.1 += k.1;
                }
            }
        });
    }
    Comparison {
        first: days[evenings.start].clone(),
        last: days[evenings.end - 1].clone(),
        houses: keys.len(),
        evenings: evenings.len(),
        lines: tallies.into_iter().map(|((method, under, purse), tally)| Line { method, under: (under > 0).then_some(f64::from(under) / 100.0), purse, tally }).collect(),
        misses: misses.into_iter().map(|((method, days), (cases, sum))| Miss { method, days, cases, error: (sum / f64::from(cases.max(1)) * 10_000.0).round() / 10_000.0 }).collect(),
        kinds: KINDS.into_iter().zip(kinds).map(|(kind, (found, paid))| Kind { kind, found, paid }).collect(),
    }
}

/// The comparison in tables.
pub fn report(r: &Report) -> String {
    let part = |title: String, c: &Option<Comparison>| c.as_ref().map_or(String::new(), |c| format!("{title}\n{}", table(c)));
    part(format!("before {SET}, the evenings the rule was measured on"), &r.before) + &part(format!("since {SET}"), &r.since)
}

fn table(c: &Comparison) -> String {
    let gold = |v: i64, n: u32| v as f64 / 10_000.0 / f64::from(n.max(1));
    let mut out = format!("{} evenings ({} to {}) at {} auction houses, resold within {RESALE_DAYS} days\n", c.evenings, c.first, c.last, c.houses);
    for purse in PURSES {
        out.push_str(&format!("purse {}g, at most {PURCHASES} purchases an evening\n", purse / 10_000));
        for l in c.lines.iter().filter(|l| l.purse == purse) {
            let t = &l.tally;
            let name = match l.under {
                Some(u) => format!("{:?} under {:.0}%", l.method, u * 100.0),
                None => format!("{:?}", l.method),
            };
            out.push_str(&format!(
                "  {name:26} {:5.1} bought, {:5.1}% paid, said {:6.1}g, earned {:6.1}g, lost {:5.1}g, spent {:6.1}g\n",
                f64::from(t.bought) / f64::from(t.evenings.max(1)),
                100.0 * f64::from(t.paid) / f64::from(t.bought.max(1)),
                gold(t.said, t.evenings),
                gold(t.earned, t.evenings),
                gold(t.lost, t.evenings),
                gold(t.spent, t.evenings)
            ));
        }
    }
    for k in &c.kinds {
        out.push_str(&format!("  bargains of the app, {:9} {:6} found, {:5.1}% paid\n", k.kind, k.found, 100.0 * f64::from(k.paid) / f64::from(k.found.max(1))));
    }
    out.push_str("how far each price was from the market value that came\n");
    for m in &c.misses {
        out.push_str(&format!("  {:16} {} day(s): {:.4} ({} cases)\n", format!("{:?}", m.method), m.days, m.error, m.cases));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_averages_weigh_the_days_as_they_say() {
        let days: Vec<Option<i64>> = (0..20).map(|d| Some(if d < 19 { 100 } else { 200 })).collect();
        let of = |m: Method| worths(&days).into_iter().find(|w| w.0 == m).unwrap().1.unwrap();
        assert_eq!(of(Method::Today), 200.0);
        assert_eq!(of(Method::WeekMedian), 100.0);
        assert!((of(Method::PlainAverage) - (14.0 * 100.0 + 200.0) / 15.0).abs() < 1e-9);
        // Today counts as much as the rest of the two weeks put together,
        // less what the days after the 14th would weigh.
        let w: f64 = (0..=14).map(|d| 0.5f64.powf(f64::from(d) / 2.2)).sum();
        assert!((of(Method::WeightedAverage) - (100.0 + 100.0 / w)).abs() < 1e-9);
        assert_eq!(worths(&[None, None, Some(5)])[2].1, None, "a week needs three days");
    }

    #[test]
    fn the_evenings_since_the_rule_was_set_are_counted_apart() {
        let days = |first: u32, n: u32| -> Vec<String> { (0..n).map(|d| if first + d <= 31 { format!("2026-12-{:02}", first + d) } else { format!("2027-01-{:02}", first + d - 31) }).collect() };
        // A month to 27 December, the day going on: nothing since yet.
        let (before, since) = evenings(&days(10, 18));
        assert_eq!((before.start, before.end, since.is_empty()), (WARMUP, 14, true));
        // Four days on, the evening of the 27th has its three days.
        let d = days(10, 22);
        let (before, since) = evenings(&d);
        assert_eq!((before, d[since.start].as_str(), since.len()), (WARMUP..17, "2026-12-27", 1));
        let (before, since) = evenings(&days(28, 30));
        assert_eq!((before.is_empty(), since), (true, WARMUP..26));
        assert!(evenings(&days(1, 5)).0.is_empty() && evenings(&[]).1.is_empty());
    }

    #[test]
    fn an_evening_buys_what_makes_the_most_of_the_purse_until_it_is_empty() {
        let o = |worth, cost, said, came| Offer { worth, cost, said, came };
        let t = shop(vec![o(1.0, 60, 10, 50), o(3.0, 50, 30, 90), o(2.0, 80, 40, 200), o(0.5, 40, 5, 45)], 100);
        assert_eq!(t, Tally { evenings: 1, bought: 2, paid: 2, spent: 90, said: 35, earned: 45, lost: 0 }, "the second dearest does not fit, the last does");
        let t = shop(vec![o(1.0, 60, 10, 50)], 100);
        assert_eq!((t.paid, t.earned, t.lost), (0, -10, 10));
        let many = (0..50).map(|i| o(f64::from(i), 1, 1, 2)).collect();
        assert_eq!(shop(many, 1_000).bought as usize, PURCHASES);
    }
}
