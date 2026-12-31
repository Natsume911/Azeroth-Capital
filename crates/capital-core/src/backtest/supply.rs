//! The supply test (`capital backtest --source tk --supply`): does weighing
//! the units already on sale make plans that sell, and tie up less gold for
//! what they earn?
//!
//! For every day of a house's hourly history (auctionhouse.tk.gg: each
//! hour's cheapest ask, units listed, units within 5 % of the ask, units
//! sold), the plan of the crafts is made again at the end of the day, from
//! what was known then (the day's prices, the units on sale at its last
//! hour, the sales a day measured over the 7 days before), once per
//! variant. Each batch is then put on sale at the next hour and sold
//! through the hours that really followed:
//!
//! * a listing goes up at the plan's price, or one copper under the
//!   cheapest ask if that is lower (a seller follows the market down,
//!   never up), for 24 hours (a long auction); unsold, it expires (its
//!   deposit lost) and goes up again the same way, three listings at most
//!   ([`crate::fees::MAX_LISTINGS`]); what is left then goes to a merchant;
//! * each hour the house's buyers take the hour's measured sales from the
//!   cheapest units: more than 5 % under the cheapest ask, the batch's
//!   units go first; within 5 % of it, they share the hour's sales with
//!   the units in that band, unit for unit (the next undercut puts the
//!   others under them as often as not); higher, they share what the hour
//!   sold beyond that band with the units above it. The house's own
//!   listings do not react to the batch: a replay cannot know how.
//!
//! Each variant's plans are scored on the gold they realised (sales net of
//! the cut, plus what merchants paid, less the materials and the deposits
//! lost), the gold they tied up (each unit's materials times the days until
//! it sold, three days for what never did), the units left unsold and the
//! listings that expired. Plans of a day are independent: each starts from
//! the same gold, so a rule whose goods sell slowly is not charged here for
//! the plans it could not make the next day; the gold tied up is that
//! charge.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use super::decisions::{resampled_mean, DailyHouse};
use crate::crafting::{evaluate_all, CraftingParams};
use crate::fees::{AuctionDuration, FeeSchedule, MAX_LISTINGS};
use crate::item::ItemInfo;
use crate::market::House;
use crate::money::Copper;
use crate::planner::{plan_with, PlanContext, PlannerParams, QuantityRule, SupplyRule};
use crate::pricing::{NearAsk, SaleRule, NEAR_PRICE};
use crate::recipe::Recipe;
use crate::{ItemId, Timestamp, DAY};

const HOUR: Timestamp = 3_600;
/// Hours a listing stays up (a long auction).
const LISTING_HOURS: usize = 24;

/// One hour of an item at a house.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Hour {
    /// The cheapest unit price listed.
    pub ask: Copper,
    pub listed: u64,
    /// Units within 5 % of the ask.
    pub near: u64,
    /// Units bought since the hour before (`None`: not measured), and the
    /// part confirmed.
    pub sold: Option<u64>,
    pub sure: Option<u64>,
}

/// A house's items hour by hour.
#[derive(Clone, Debug, Default)]
pub struct HourlyHouse {
    pub house: Option<House>,
    /// The first hour (its start, UTC); every series has one cell an hour
    /// from it.
    pub start: Timestamp,
    pub hours: usize,
    pub items: HashMap<ItemId, Vec<Option<Hour>>>,
    /// Sales are counted from this hour on (the source's current rules).
    pub sales_since: Timestamp,
    /// The hours a sale figure is known in, once worked out.
    seen: std::sync::OnceLock<Vec<bool>>,
}

impl HourlyHouse {
    pub fn new(house: House, start: Timestamp, hours: usize, sales_since: Timestamp) -> HourlyHouse {
        HourlyHouse { house: Some(house), start: start.div_euclid(HOUR) * HOUR, hours, items: HashMap::new(), sales_since, seen: std::sync::OnceLock::new() }
    }

    /// Puts an item's hour in its cell (hours outside the span are left).
    pub fn put(&mut self, item: ItemId, at: Timestamp, hour: Hour) {
        let Some(i) = self.index(at) else { return };
        let n = self.hours;
        self.items.entry(item).or_insert_with(|| vec![None; n])[i] = Some(hour);
        self.seen = std::sync::OnceLock::new();
    }

    fn index(&self, at: Timestamp) -> Option<usize> {
        let i = (at.div_euclid(HOUR) * HOUR - self.start).div_euclid(HOUR);
        (0..self.hours as i64).contains(&i).then_some(i as usize)
    }

    fn hour(&self, item: ItemId, i: usize) -> Option<Hour> {
        self.items.get(&item).and_then(|v| v.get(i).copied().flatten())
    }

    /// The hours a sale figure is known in (any item has one), from the
    /// source's current rules on.
    fn observed(&self) -> &[bool] {
        self.seen.get_or_init(|| self.work_out_observed())
    }

    fn work_out_observed(&self) -> Vec<bool> {
        let mut seen = vec![false; self.hours];
        for v in self.items.values() {
            for (i, h) in v.iter().enumerate() {
                if h.is_some_and(|h| h.sold.is_some()) {
                    seen[i] = true;
                }
            }
        }
        for (i, s) in seen.iter_mut().enumerate() {
            if self.start + i as i64 * HOUR < self.sales_since {
                *s = false;
            }
        }
        seen
    }

    /// The house a day at a time, as the app keeps it: each day's median
    /// ask and its last count of units on sale, complete days only.
    pub fn daily(&self) -> DailyHouse {
        let first = (self.start + DAY - 1).div_euclid(DAY);
        let last = (self.start + self.hours as i64 * HOUR).div_euclid(DAY);
        let days: Vec<i64> = (first..last).collect();
        let mut house = DailyHouse::new(self.house.unwrap_or(House::Alliance), days.clone());
        for (item, v) in &self.items {
            let per_day: Vec<Option<(Copper, u64)>> = days
                .iter()
                .map(|d| {
                    let mut asks = Vec::new();
                    let mut listed = 0;
                    for h in 0..24 {
                        if let Some(x) = self.index(d * DAY + h * HOUR).and_then(|i| v[i]).filter(|x| x.ask > 0) {
                            asks.push(x.ask);
                            listed = x.listed;
                        }
                    }
                    (!asks.is_empty()).then(|| {
                        asks.sort_unstable();
                        (asks[asks.len() / 2], listed)
                    })
                })
                .collect();
            if per_day.iter().any(Option::is_some) {
                house.prices.insert(*item, per_day);
            }
        }
        house
    }

    /// Units sold a day over the `days` days before hour `end`, measured
    /// as the app does: the units over the hours observed (20 at least),
    /// confirmed units only when `sure`.
    pub fn sold_per_day(&self, end: usize, days: usize, sure: bool) -> HashMap<ItemId, f64> {
        let seen = self.observed();
        let from = end.saturating_sub(days * 24);
        let hours = seen[from..end.min(self.hours)].iter().filter(|s| **s).count();
        if hours < 20 {
            return HashMap::new();
        }
        self.items
            .iter()
            .map(|(item, v)| {
                let units: u64 = (from..end.min(self.hours)).filter(|i| seen[*i]).filter_map(|i| v[i].and_then(|h| if sure { h.sure.or(h.sold) } else { h.sold })).sum();
                (*item, units as f64 * 24.0 / hours as f64)
            })
            .collect()
    }

    /// Where the units on sale stood at the last hour before `end` that
    /// has the item.
    pub fn near_ask(&self, end: usize) -> HashMap<ItemId, NearAsk> {
        self.items
            .iter()
            .filter_map(|(item, v)| {
                let h = v[..end.min(self.hours)].iter().rev().take(6).flatten().next()?;
                (h.ask > 0).then_some((*item, NearAsk { ask: h.ask, near: h.near, listed: h.listed }))
            })
            .collect()
    }
}

/// Which sales a day the plan counts, for the whole plan.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Sales {
    /// The week's measured sales a day (what the app counts).
    #[default]
    Week,
    /// The confirmed part of them only.
    Confirmed,
    /// The lower of the week's and the last day's.
    LowerOfDay,
}

/// How a variant makes the plan.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SupplyVariant {
    pub name: String,
    pub supply: SupplyRule,
    /// The units on sale read from the overview's band of the ask (the
    /// `depth5` the source gives); else every unit listed.
    pub near: bool,
    pub sales: Sales,
    /// The longest a batch's last unit may wait to sell (the bound).
    pub wait_days: f64,
    /// Each unit counted at its chance of selling within the listings made
    /// for it, and at a merchant's price else ([`QuantityRule::Liquidity`],
    /// within the share of the sales); not: the whole batch as sold.
    #[serde(default)]
    pub chances: bool,
}

impl SupplyVariant {
    pub fn new(name: &str, supply: SupplyRule, near: bool, sales: Sales) -> SupplyVariant {
        SupplyVariant { name: name.into(), supply, near, sales, wait_days: crate::planner::SELL_WINDOW_DAYS, chances: false }
    }

    /// The same, its batches waiting at most `days` to sell.
    pub fn waiting(mut self, days: f64) -> SupplyVariant {
        self.wait_days = days;
        self
    }

    /// The same, its units counted at their chances of selling.
    pub fn by_chances(mut self) -> SupplyVariant {
        self.chances = true;
        self
    }

    fn quantity(&self) -> QuantityRule {
        if self.chances { QuantityRule::Liquidity } else { QuantityRule::Share }
    }

    /// The rule in use before: the share of the sales, ranked by return on
    /// the copper spent.
    pub fn in_use() -> SupplyVariant {
        SupplyVariant::new("share of the sales (before)", SupplyRule::Shown, false, Sales::Week)
    }
}

/// The sales a day at hour `end` by each figure ([`Sales`]).
fn sales_by_figure(hourly: &HourlyHouse, end: usize) -> [HashMap<ItemId, f64>; 3] {
    let week = hourly.sold_per_day(end, 7, false);
    let day = hourly.sold_per_day(end, 1, false);
    let lower = week.iter().map(|(i, w)| (*i, day.get(i).map_or(*w, |d| d.min(*w)))).collect();
    [week, hourly.sold_per_day(end, 7, true), lower]
}

fn figure_index(s: Sales) -> usize {
    match s {
        Sales::Week => 0,
        Sales::Confirmed => 1,
        Sales::LowerOfDay => 2,
    }
}

/// What is compared, and on what.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SupplySpec {
    pub budgets: Vec<Copper>,
    /// Days before the first decision (the usual price needs a week, the
    /// sales a day are measured over the week before).
    pub warmup_days: usize,
    pub resamples: usize,
    /// The first is the one the others are compared with.
    pub variants: Vec<SupplyVariant>,
}

impl Default for SupplySpec {
    fn default() -> Self {
        SupplySpec {
            budgets: vec![300 * 10_000, 5_000 * 10_000],
            warmup_days: 7,
            resamples: 2_000,
            variants: vec![
                SupplyVariant::in_use(),
                SupplyVariant::new("bound and ranked, near the ask, 1 day", SupplyRule::Ranked, true, Sales::Week),
                SupplyVariant::new("bound and ranked, near the ask, 2 days", SupplyRule::Ranked, true, Sales::Week).waiting(2.0),
                SupplyVariant::new("bound and ranked, near the ask, 3 days", SupplyRule::Ranked, true, Sales::Week).waiting(3.0),
                SupplyVariant::new("bound, near the ask, 1 day", SupplyRule::Bound, true, Sales::Week),
                SupplyVariant::new("bound, near the ask, 3 days", SupplyRule::Bound, true, Sales::Week).waiting(3.0),
                SupplyVariant::new("bound, near the ask, 3 days, by chances", SupplyRule::Bound, true, Sales::Week).waiting(3.0).by_chances(),
            ],
        }
    }
}

/// One batch sold through the hours that followed.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Sold {
    pub units: f64,
    pub sold: f64,
    /// Units still unsold after the last listing (sold to a merchant).
    pub unsold: f64,
    /// Unit listings that expired, and their deposits.
    pub expired: f64,
    pub deposits: f64,
    /// Sales net of the cut, plus what the merchant paid.
    pub revenue: f64,
    /// Copper of materials times days until each unit sold.
    pub gold_days: f64,
    /// Hours until less than half a unit is left (the batch's last unit
    /// sold, the figures being expected units).
    pub hours: f64,
}

/// What a listing of `ours` units at `price` takes of an hour's sales
/// ([module docs](self)): more than 5 % under the cheapest ask, the
/// hour's sales up to its units; within 5 % of it, a share of them unit
/// for unit with the units in that band; higher, a share of what the hour
/// sold beyond that band with the units above it.
fn take(x: &Hour, ours: f64, price: Copper) -> f64 {
    let Some(sold) = x.sold.map(|s| s as f64).filter(|s| *s > 0.0) else { return 0.0 };
    if ours <= 0.0 {
        return 0.0;
    }
    let (p, ask) = (price as f64, x.ask.max(1) as f64);
    let t = if p * (1.0 + NEAR_PRICE) < ask {
        sold
    } else if p <= ask * (1.0 + NEAR_PRICE) {
        sold * ours / (ours + x.near as f64)
    } else {
        let beyond = (sold - x.near as f64).max(0.0);
        beyond * ours / (ours + x.listed.saturating_sub(x.near) as f64).max(1.0)
    };
    t.min(ours)
}

/// The price a listing goes up at hour `at`: the plan's, or one copper
/// under the cheapest ask (the last seen within six hours) when that is
/// lower.
fn listing_price(house: &HourlyHouse, item: ItemId, at: usize, price: Copper) -> Copper {
    let ask = (0..=at.min(house.hours.saturating_sub(1))).rev().take(6).find_map(|i| house.hour(item, i)).map(|h| h.ask).filter(|a| *a > 0);
    ask.map_or(price, |a| price.min(a - 1)).max(1)
}

/// Sells `units` of `item` from hour `from` on: the price of the plan, or
/// under the market's ask when it is lower ([module docs](self)).
#[allow(clippy::too_many_arguments)]
pub fn sell_through(house: &HourlyHouse, item: ItemId, from: usize, units: f64, price: Copper, cost: f64, vendor: Copper, fees: &FeeSchedule) -> Sold {
    let mut out = Sold { units, ..Default::default() };
    if units <= 0.0 {
        return out;
    }
    let unit_cost = cost / units;
    let deposit = fees.deposit(Some(vendor), 1, AuctionDuration::Long) as f64;
    let mut ours = units;
    let mut done: Option<usize> = None;
    for k in 0..MAX_LISTINGS as usize {
        let start = from + k * LISTING_HOURS;
        // Follow the market down, never up; never under what a merchant
        // pays.
        let p = listing_price(house, item, start, price);
        let net = fees.net_of_cut(p) as f64;
        if net <= vendor as f64 {
            break;
        }
        for h in 0..LISTING_HOURS {
            let i = start + h;
            let Some(x) = (i < house.hours).then(|| house.hour(item, i)).flatten() else { continue };
            let take = take(&x, ours, p);
            ours -= take;
            out.sold += take;
            out.revenue += take * net;
            out.gold_days += take * unit_cost * (k * LISTING_HOURS + h) as f64 / 24.0 + take * unit_cost / 48.0;
            if ours < 0.5 && done.is_none() {
                done = Some(k * LISTING_HOURS + h + 1);
            }
            if ours < 1e-6 {
                out.hours = done.unwrap_or(k * LISTING_HOURS + h + 1) as f64;
                return out;
            }
        }
        out.expired += ours;
        out.deposits += ours * deposit;
    }
    let window = (MAX_LISTINGS as usize * LISTING_HOURS) as f64;
    out.unsold = ours;
    out.revenue += ours * vendor as f64;
    out.gold_days += ours * unit_cost * window / 24.0;
    out.hours = done.map_or(window, |h| h as f64);
    out
}

/// One variant's plans over the days, one budget.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SupplyResult {
    pub name: String,
    pub batches: usize,
    /// Batches that lost gold.
    pub losses: usize,
    pub expected: Copper,
    pub spent: Copper,
    pub realised: f64,
    pub gold_days: f64,
    pub units: f64,
    pub unsold: f64,
    pub expired: f64,
    pub deposits: f64,
    /// Per day: realised gold and gold-days tied up.
    pub per_day: Vec<f64>,
    pub tied_per_day: Vec<f64>,
    /// Units planned, and in batches whose last unit sold within a day.
    pub units_within_day: f64,
}

impl SupplyResult {
    /// Realised gold per gold-day tied up.
    pub fn per_gold_day(&self) -> Option<f64> {
        (self.gold_days > 0.0).then_some(self.realised / self.gold_days)
    }

    pub fn per_day_mean(&self) -> f64 {
        self.per_day.iter().sum::<f64>() / self.per_day.len().max(1) as f64
    }
}

/// A variant against the first on the same days, one budget.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SupplyComparison {
    pub budget: Copper,
    pub days: usize,
    pub a: SupplyResult,
    pub b: SupplyResult,
    /// B − A, realised gold a day, and its 95 % interval (days resampled).
    pub diff_per_day: f64,
    pub diff_ci: (f64, f64),
    /// B − A, realised gold per gold-day tied up, and its 95 % interval
    /// (days resampled, the sums of each resample).
    pub per_gold_day_diff: f64,
    pub per_gold_day_ci: (f64, f64),
}

impl SupplyComparison {
    /// At least as good on realised gold per gold-day tied up (the gate
    /// of a rule that weighs the supply on sale); the interval says how
    /// sure.
    pub fn per_gold_day_holds(&self) -> bool {
        self.per_gold_day_diff >= 0.0
    }
}

/// One variant's purse carried from day to day, one starting gold.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct RollingResult {
    pub name: String,
    pub start: Copper,
    /// Gold at the end, once the last batch's listings ran out (what was
    /// left went to a merchant).
    pub end: f64,
    pub batches: usize,
    pub spent: f64,
    /// Copper of materials held in unsold goods, times days.
    pub gold_days: f64,
    pub units: f64,
    pub unsold: f64,
    pub expired: f64,
    pub deposits: f64,
    /// What the purse gained each day (gold plus the goods on sale at
    /// what their materials cost; the last day runs to the end of the
    /// last batches' listings): they add up to the profit.
    pub per_day: Vec<f64>,
}

impl RollingResult {
    pub fn profit(&self) -> f64 {
        self.end - self.start as f64
    }

    /// Gold made per gold-day tied up in goods.
    pub fn per_gold_day(&self) -> Option<f64> {
        (self.gold_days > 0.0).then(|| self.profit() / self.gold_days)
    }
}

/// A variant's purse against the first's, one starting gold.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct RollingComparison {
    pub start: Copper,
    pub days: usize,
    /// The first variant's profit and its 95 % interval (its days
    /// resampled).
    pub a_profit: f64,
    pub a_ci: (f64, f64),
    /// B's profit, and B − A with its 95 % interval (the days paired and
    /// resampled).
    pub b_profit: f64,
    pub diff: f64,
    pub diff_ci: (f64, f64),
}

impl RollingComparison {
    /// B's profit is no lower than the lower end of A's interval.
    pub fn within(&self) -> bool {
        self.b_profit >= self.a_ci.0
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SupplyReport {
    pub first_day: Option<Timestamp>,
    pub last_day: Option<Timestamp>,
    pub decision_days: usize,
    /// Products with hourly data, and recipes that could be priced.
    pub products: usize,
    pub recipes: usize,
    pub variants: Vec<SupplyVariant>,
    pub results: Vec<(Copper, Vec<SupplyResult>)>,
    pub comparisons: Vec<(String, SupplyComparison)>,
    /// The purse carried from day to day: each day's plan made with the
    /// gold of that moment, the units still on sale counted as the
    /// player's own; one per starting gold, each variant.
    pub rolling: Vec<(Copper, Vec<RollingResult>)>,
    /// Each variant's purse after the first against the first's.
    pub rolling_comparisons: Vec<(String, RollingComparison)>,
}

/// Resampled interval of `Σ a_num / Σ a_den − Σ b_num / Σ b_den` over days.
fn resampled_ratio_diff(b: (&[f64], &[f64]), a: (&[f64], &[f64]), resamples: usize) -> (f64, f64) {
    let n = a.0.len().min(a.1.len()).min(b.0.len()).min(b.1.len());
    if n == 0 {
        return (0.0, 0.0);
    }
    let mut seed: u64 = 0x2545_f491_4f6c_dd1d;
    let mut next = || {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 33) as usize) % n
    };
    let ratio = |num: f64, den: f64| if den > 0.0 { num / den } else { 0.0 };
    let mut diffs: Vec<f64> = (0..resamples.max(20))
        .map(|_| {
            let (mut bn, mut bd, mut an, mut ad) = (0.0, 0.0, 0.0, 0.0);
            for _ in 0..n {
                let i = next();
                bn += b.0[i];
                bd += b.1[i];
                an += a.0[i];
                ad += a.1[i];
            }
            ratio(bn, bd) - ratio(an, ad)
        })
        .collect();
    diffs.sort_by(|x, y| x.total_cmp(y));
    let at = |q: f64| diffs[((q * diffs.len() as f64) as usize).min(diffs.len() - 1)];
    (at(0.025), at(0.975))
}

/// The supply test ([module docs](self)).
pub fn supply(hourly: &HourlyHouse, items: &[ItemInfo], recipes: &[Recipe], spec: &SupplySpec) -> SupplyReport {
    let mut daily = hourly.daily();
    let n = daily.days.len();
    let fees = FeeSchedule::for_house(daily.house);
    let vendor: HashMap<ItemId, Copper> = items.iter().filter_map(|i| Some((i.id, i.vendor_sell.filter(|v| *v > 0)?))).collect();
    let no_stock = BTreeMap::new();
    let cooldown: HashMap<u32, usize> = recipes.iter().filter_map(|r| Some((r.spell_id, (i64::from(r.cooldown_secs.filter(|c| *c > 0)?) + DAY - 1).div_euclid(DAY).max(1) as usize))).collect();
    let products: HashSet<ItemId> = recipes.iter().map(|r| r.product_id).filter(|p| hourly.items.contains_key(p)).collect();
    let mut report = SupplyReport { variants: spec.variants.clone(), products: products.len(), ..Default::default() };
    let nv = spec.variants.len();
    // Per variant and budget: the result, and the days a cooldown recipe
    // is ready again.
    let mut results: BTreeMap<(usize, Copper), SupplyResult> = BTreeMap::new();
    let mut ready: HashMap<(usize, Copper, u32), usize> = HashMap::new();
    let mut days_used = Vec::new();
    let mut priced: HashSet<u32> = HashSet::new();
    for t in spec.warmup_days..n {
        // The plan at the end of day t, the batch on sale from the next
        // hour, three listings of hourly data after it.
        let end = (daily.days[t] * DAY + DAY - hourly.start).div_euclid(HOUR);
        if end < 0 || end as usize + MAX_LISTINGS as usize * LISTING_HOURS > hourly.hours {
            continue;
        }
        let end = end as usize;
        days_used.push(t);
        let sold = sales_by_figure(hourly, end);
        let near = hourly.near_ask(end);
        for (vi, v) in spec.variants.iter().enumerate() {
            daily.sold_per_day = sold[figure_index(v.sales)].clone();
            let mut book = daily.book(t, items).with_rules(SaleRule::TodayHeld, SaleRule::ExpectedSale);
            if v.near {
                book = book.with_near_ask(near.clone());
            }
            // Only the recipes whose product is sold hour by hour here can
            // be scored.
            let evals: Vec<_> = evaluate_all(&book, recipes, &HashSet::new(), &CraftingParams::default()).into_iter().filter(|e| products.contains(&e.product_id)).collect();
            priced.extend(evals.iter().filter(|e| e.complete).map(|e| e.spell_id));
            let ctx = PlanContext { quantity: v.quantity(), supply: v.supply, within_share: true, ..Default::default() };
            for &budget in &spec.budgets {
                let open: Vec<_> = evals.iter().filter(|e| !ready.get(&(vi, budget, e.spell_id)).is_some_and(|d| *d > t)).cloned().collect();
                let p = plan_with(&book, recipes, &open, &no_stock, &PlannerParams { budget, known_only: false, wait_days: Some(v.wait_days), ..PlannerParams::default() }, &ctx);
                let r = results.entry((vi, budget)).or_insert_with(|| SupplyResult { name: v.name.clone(), ..Default::default() });
                let (mut day, mut tied) = (0.0, 0.0);
                for c in &p.crafts {
                    if let Some(d) = cooldown.get(&c.spell_id) {
                        ready.insert((vi, budget, c.spell_id), t + d);
                    }
                    let price = book.list_price(c.product_id).unwrap_or(0);
                    let s = sell_through(hourly, c.product_id, end, c.units, price, c.cash as f64, vendor.get(&c.product_id).copied().unwrap_or(0), &fees);
                    let realised = s.revenue - s.deposits - c.cash as f64;
                    r.batches += 1;
                    r.losses += usize::from(realised < 0.0);
                    r.expected += c.today_profit;
                    r.spent += c.cash;
                    r.realised += realised;
                    r.gold_days += s.gold_days;
                    r.units += s.units;
                    r.unsold += s.unsold;
                    r.expired += s.expired;
                    r.deposits += s.deposits;
                    if s.hours <= 24.0 {
                        r.units_within_day += s.units;
                    }
                    day += realised;
                    tied += s.gold_days;
                }
                r.per_day.push(day);
                r.tied_per_day.push(tied);
            }
        }
    }
    // The purse carried from day to day.
    for &budget in &spec.budgets {
        let row: Vec<RollingResult> = spec.variants.iter().map(|v| rolling(hourly, &mut daily, items, recipes, &products, &cooldown, &vendor, &fees, &days_used, v, budget)).collect();
        if let Some(a) = row.first() {
            let n = a.per_day.len() as f64;
            let (lo, hi) = resampled_mean(&a.per_day, spec.resamples);
            for b in row.iter().skip(1) {
                let diffs: Vec<f64> = b.per_day.iter().zip(&a.per_day).map(|(x, y)| x - y).collect();
                let (dlo, dhi) = resampled_mean(&diffs, spec.resamples);
                report.rolling_comparisons.push((
                    format!("{} vs {}", b.name, a.name),
                    RollingComparison { start: budget, days: a.per_day.len(), a_profit: a.profit(), a_ci: (lo * n, hi * n), b_profit: b.profit(), diff: b.profit() - a.profit(), diff_ci: (dlo * n, dhi * n) },
                ));
            }
        }
        report.rolling.push((budget, row));
    }
    report.recipes = priced.len();
    report.decision_days = days_used.len();
    let day_at = |t: usize| daily.days.get(t).map(|d| d * DAY);
    report.first_day = days_used.first().and_then(|t| day_at(*t));
    report.last_day = days_used.last().and_then(|t| day_at(*t));
    for &budget in &spec.budgets {
        report.results.push((budget, (0..nv).filter_map(|vi| results.get(&(vi, budget)).cloned()).collect()));
        let Some(a) = results.get(&(0, budget)) else { continue };
        for vi in 1..nv {
            let Some(b) = results.get(&(vi, budget)) else { continue };
            let diffs: Vec<f64> = b.per_day.iter().zip(&a.per_day).map(|(x, y)| x - y).collect();
            report.comparisons.push((
                format!("{} vs {}", b.name, a.name),
                SupplyComparison {
                    budget,
                    days: diffs.len(),
                    diff_per_day: diffs.iter().sum::<f64>() / diffs.len().max(1) as f64,
                    diff_ci: resampled_mean(&diffs, spec.resamples),
                    per_gold_day_diff: b.per_gold_day().unwrap_or(0.0) - a.per_gold_day().unwrap_or(0.0),
                    per_gold_day_ci: resampled_ratio_diff((&b.per_day, &b.tied_per_day), (&a.per_day, &a.tied_per_day), spec.resamples),
                    a: a.clone(),
                    b: b.clone(),
                },
            ));
        }
    }
    report
}

/// A product the purse holds on sale: its units, the materials they cost,
/// the plan's price and the listing's, when the listing went up and how
/// many it has had.
struct Pool {
    units: f64,
    cost: f64,
    plan: Copper,
    price: Copper,
    start: usize,
    listings: usize,
}

/// One purse through the days ([`RollingResult`]): at the end of each day
/// the plan is made with the gold of that moment (its reserve kept) and
/// the units still on sale as the player's own; the materials are paid at
/// once, the batch goes on sale at the next hour beside the units of the
/// product already listed, and the gold of each sale comes back as it is
/// made. A listing that runs out loses its deposit and goes up again
/// under the market, three listings at most, then to a merchant.
#[allow(clippy::too_many_arguments)]
fn rolling(
    hourly: &HourlyHouse,
    daily: &mut DailyHouse,
    items: &[ItemInfo],
    recipes: &[Recipe],
    products: &HashSet<ItemId>,
    cooldown: &HashMap<u32, usize>,
    vendor: &HashMap<ItemId, Copper>,
    fees: &FeeSchedule,
    days: &[usize],
    v: &SupplyVariant,
    budget: Copper,
) -> RollingResult {
    let mut r = RollingResult { name: v.name.clone(), start: budget, ..Default::default() };
    let mut cash = budget as f64;
    let mut pools: BTreeMap<ItemId, Pool> = BTreeMap::new();
    let mut ready: HashMap<u32, usize> = HashMap::new();
    let end_of = |daily: &DailyHouse, t: usize| ((daily.days[t] * DAY + DAY - hourly.start) / HOUR).max(0) as usize;
    let Some(&first) = days.first() else { return r };
    let mut cursor = end_of(daily, first);
    let vendor_of = |item: ItemId| vendor.get(&item).copied().unwrap_or(0);
    // The hours from `from` to `to`: sales, listings that run out.
    let advance = |pools: &mut BTreeMap<ItemId, Pool>, cash: &mut f64, r: &mut RollingResult, from: usize, to: usize| {
        for i in from..to.min(hourly.hours) {
            let mut gone = Vec::new();
            for (item, p) in pools.iter_mut() {
                let merchant = vendor_of(*item) as f64;
                if i >= p.start + LISTING_HOURS {
                    let deposit = fees.deposit(Some(vendor_of(*item)), 1, AuctionDuration::Long) as f64;
                    r.expired += p.units;
                    r.deposits += p.units * deposit;
                    *cash -= p.units * deposit;
                    p.listings += 1;
                    p.start = i;
                    p.price = listing_price(hourly, *item, i, p.plan);
                    if p.listings >= MAX_LISTINGS as usize || fees.net_of_cut(p.price) as f64 <= merchant {
                        *cash += p.units * merchant;
                        r.unsold += p.units;
                        gone.push(*item);
                        continue;
                    }
                }
                if let Some(x) = hourly.hour(*item, i) {
                    let t = take(&x, p.units, p.price);
                    if t > 0.0 {
                        *cash += t * fees.net_of_cut(p.price) as f64;
                        p.cost -= p.cost * t / p.units;
                        p.units -= t;
                    }
                }
                r.gold_days += p.cost / 24.0;
                if p.units < 1e-6 {
                    gone.push(*item);
                }
            }
            for item in gone {
                pools.remove(&item);
            }
        }
    };
    // Gold plus the goods on sale at what their materials cost.
    let worth = |cash: f64, pools: &BTreeMap<ItemId, Pool>| cash + pools.values().map(|p| p.cost).sum::<f64>();
    let mut last = budget as f64;
    for (k, &t) in days.iter().enumerate() {
        let end = end_of(daily, t);
        advance(&mut pools, &mut cash, &mut r, cursor, end);
        cursor = end;
        if k > 0 {
            let now = worth(cash, &pools);
            r.per_day.push(now - last);
            last = now;
        }
        daily.sold_per_day = sales_by_figure(hourly, end)[figure_index(v.sales)].clone();
        let mut book = daily.book(t, items).with_rules(SaleRule::TodayHeld, SaleRule::ExpectedSale);
        if v.near {
            book = book.with_near_ask(hourly.near_ask(end));
        }
        let evals: Vec<_> = evaluate_all(&book, recipes, &HashSet::new(), &CraftingParams::default())
            .into_iter()
            .filter(|e| products.contains(&e.product_id) && !ready.get(&e.spell_id).is_some_and(|d| *d > t))
            .collect();
        let own: BTreeMap<ItemId, u64> = pools.iter().map(|(i, p)| (*i, p.units.round() as u64)).filter(|(_, n)| *n > 0).collect();
        let params = PlannerParams { budget: cash.floor().max(0.0) as Copper, known_only: false, own_supply: own, wait_days: Some(v.wait_days), ..PlannerParams::default() };
        let p = plan_with(&book, recipes, &evals, &BTreeMap::new(), &params, &PlanContext { quantity: v.quantity(), supply: v.supply, within_share: true, ..Default::default() });
        for c in &p.crafts {
            if let Some(d) = cooldown.get(&c.spell_id) {
                ready.insert(c.spell_id, t + d);
            }
            cash -= c.cash as f64;
            r.spent += c.cash as f64;
            r.batches += 1;
            r.units += c.units;
            let plan = book.list_price(c.product_id).unwrap_or(0);
            let price = listing_price(hourly, c.product_id, end, plan);
            let merchant = vendor_of(c.product_id) as f64;
            if fees.net_of_cut(price) as f64 <= merchant {
                cash += c.units * merchant;
                r.unsold += c.units;
                continue;
            }
            let pool = pools.entry(c.product_id).or_insert(Pool { units: 0.0, cost: 0.0, plan, price, start: end, listings: 0 });
            pool.units += c.units;
            pool.cost += c.cash as f64;
            pool.plan = pool.plan.min(plan);
            pool.price = pool.price.min(price);
        }
    }
    // The last batches' three listings (the days kept have them).
    advance(&mut pools, &mut cash, &mut r, cursor, hourly.hours);
    for (item, p) in &pools {
        cash += p.units * vendor_of(*item) as f64;
        r.unsold += p.units;
    }
    r.end = cash;
    if !days.is_empty() {
        r.per_day.push(cash - last);
    }
    r
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::recipe::Reagent;

    fn recipe(spell: u32, product: ItemId, reagents: &[(ItemId, u32)]) -> Recipe {
        Recipe {
            spell_id: spell,
            name: format!("Recipe {spell}"),
            profession: "alchemy".into(),
            product_id: product,
            yield_min: 1,
            yield_max: 1,
            reagents: reagents.iter().map(|(i, q)| Reagent { item_id: *i, quantity: *q }).collect(),
            recipe_item_id: None,
            taught_by: Vec::new(),
            skill_required: None,
            cooldown_secs: None,
            aliases: Vec::new(),
        }
    }

    /// Twenty days of an hourly house: a herb at 3s, plenty of it; a quick
    /// potion (300 listed, 2 000 sold a day) and a slow one (1 000 listed,
    /// 200 sold a day), both made of two herbs and listed at 12s.
    fn house() -> HourlyHouse {
        let start = 20_000 * DAY;
        let hours = 20 * 24;
        let mut h = HourlyHouse::new(House::Alliance, start, hours, start);
        for i in 0..hours as i64 {
            let at = start + i * HOUR;
            h.put(1, at, Hour { ask: 300, listed: 100_000, near: 50_000, sold: Some(2_000), sure: Some(1_000) });
            h.put(2, at, Hour { ask: 1_200, listed: 300, near: 300, sold: Some(2_000 / 24), sure: Some(40) });
            h.put(3, at, Hour { ask: 1_200, listed: 1_000, near: 1_000, sold: Some(200 / 24), sure: Some(4) });
        }
        h
    }

    #[test]
    fn a_batch_behind_a_long_queue_sells_late_and_loses_deposits() {
        let h = house();
        let fees = FeeSchedule::FACTION;
        // 20 fast potions at the ask: within its band, sharing 83 an hour
        // with 300 units: all sold within the first listing.
        let fast = sell_through(&h, 2, 24, 20.0, 1_200, 12_000.0, 100, &fees);
        assert!(fast.unsold < 0.01 && fast.expired < 0.05, "{fast:?}");
        assert!(fast.hours <= 24.0 && fast.deposits < 3.0);
        // The same behind 1 000 units that sell 200 a day: most of them
        // expire, again and again (60 % of the merchant's 1s each time),
        // and half go to a merchant.
        let slow = sell_through(&h, 3, 24, 20.0, 1_200, 12_000.0, 100, &fees);
        assert!(slow.unsold > 5.0 && slow.expired > 30.0, "{slow:?}");
        assert!((slow.deposits - slow.expired * 60.0).abs() < 1e-6);
        assert!(slow.gold_days > fast.gold_days * 5.0);
        assert!(slow.revenue < fast.revenue);
        // More than 5 % under the ask, a batch is bought first.
        let under = sell_through(&h, 3, 24, 5.0, 1_000, 3_000.0, 100, &fees);
        assert!(under.unsold < 1e-6 && under.hours <= 1.0, "{under:?}");
    }

    #[test]
    fn the_test_scores_the_rules_on_the_hours_that_followed() {
        let h = house();
        let recipes = vec![recipe(10, 2, &[(1, 2)]), recipe(11, 3, &[(1, 2)])];
        let spec = SupplySpec {
            budgets: vec![1_000_000],
            variants: vec![
                SupplyVariant::in_use(),
                SupplyVariant::new("bound", SupplyRule::Bound, false, Sales::Week),
                SupplyVariant::new("ranked near", SupplyRule::Ranked, true, Sales::Week),
                SupplyVariant::new("bound, six days", SupplyRule::Bound, false, Sales::Week).waiting(6.0),
            ],
            ..SupplySpec::default()
        };
        let r = supply(&h, &[], &recipes, &spec);
        assert!(r.decision_days >= 8, "{}", r.decision_days);
        assert_eq!((r.products, r.recipes), (2, 2));
        let (_, results) = &r.results[0];
        let (before, bound) = (&results[0], &results[1]);
        // Before, the slow potion takes its share of the sales (20 a day)
        // behind 15 days of supply; bound, it is left out.
        assert!(before.unsold > bound.unsold + 1.0, "{before:?} {bound:?}");
        assert!(before.expired > bound.expired);
        assert!(bound.per_gold_day().unwrap() > before.per_gold_day().unwrap());
        let (_, c) = &r.comparisons[0];
        assert_eq!(c.days, r.decision_days);
        assert!(c.per_gold_day_diff > 0.0 && c.per_gold_day_ci.0 > 0.0, "{c:?}");
        assert!(c.per_gold_day_holds());
        // The purse carried from day to day: the slow potion's gold stays
        // in its listings; bound, the purse grows more.
        let (start, row) = &r.rolling[0];
        assert_eq!((*start, row.len()), (1_000_000, 4));
        let (before, bound) = (&row[0], &row[1]);
        assert!(before.batches > 0 && bound.batches > 0);
        assert!(before.unsold > bound.unsold && before.expired > bound.expired, "{before:?} {bound:?}");
        assert!(bound.per_gold_day().unwrap() > before.per_gold_day().unwrap(), "{before:?} {bound:?}");
        // A wait of six days takes the slow potion (five days of sales on
        // sale) back in: as the plan before.
        let six = &row[3];
        assert!((six.profit() - before.profit()).abs() < 1.0 && (six.unsold - before.unsold).abs() < 1e-6, "{six:?} {before:?}");
        // The purse's days add up to its profit; each variant against the
        // first, with the first's interval and the paired difference's.
        for x in row {
            assert_eq!(x.per_day.len(), r.decision_days);
            assert!((x.per_day.iter().sum::<f64>() - x.profit()).abs() < 1e-3, "{x:?}");
        }
        assert_eq!(r.rolling_comparisons.len(), 3);
        let (_, c) = &r.rolling_comparisons[0];
        assert!(c.a_ci.0 <= c.a_profit && c.a_profit <= c.a_ci.1, "{c:?}");
        assert!(c.diff_ci.0 <= c.diff && c.diff <= c.diff_ci.1, "{c:?}");
        assert_eq!(c.within(), c.b_profit >= c.a_ci.0);
        assert!(r.rolling_comparisons[2].1.within(), "the same plan is within its own interval");
    }
}
