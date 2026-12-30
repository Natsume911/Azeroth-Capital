//! The decision test: a price rule judged by the decisions it makes, not by
//! how close its price comes (`capital backtest --decisions`).
//!
//! A price that predicts better is not always a rule that decides better.
//! For every day of a house's stored history, the plan of the crafts (or
//! the trades carried from Blackwater to a faction house) is made again
//! with what was known that day, once under each of two rules for the
//! price a unit will fetch, by the very code the app plans with. Each plan
//! is then scored on the days that followed, in two readings of "what a
//! unit fetched", since the public prices are asked prices and neither
//! reading is the truth:
//!
//! * **market**: sold at the market value of the day after (a craft: one
//!   long auction), or at the mean market value of the days the goods
//!   take to sell (a trade);
//! * **asked**: the same, but never above the price asked on the day of
//!   the decision (a seller who lists at today's price and, unsold,
//!   follows the market down).
//!
//! Today's price is the day's market value, never the feed's daily
//! minimum: that is the lowest of the day's 24 hourly minimums, on real
//! data 15 to 19 % under the minimum of a typical hour, a price nobody
//! sells at. The sales a day are the latest snapshot's for every day (a
//! slight look ahead, the same for both rules).
//!
//! The rules compared are paired day by day: the difference of realised
//! gold, with a 95 % interval from resampling the days. A rule may replace
//! another for a kind of decision when the lower end of that interval is
//! above −3 % of the other rule's realised gold, in both readings, and it
//! loses on no larger share of its actions ([`Verdict::Passes`]). It does
//! not when the whole interval is below zero or it loses more often
//! ([`Verdict::Loses`]); in between, no loss is shown but a month of days
//! is too few to hold it within 3 % ([`Verdict::NoLossShown`]).
//!
//! On the real month of two houses the test was built on, the expected
//! sale price lost gold as the price of the crafts (at 5 000 g a day, 6 to
//! 9 % of the gold, both readings, both houses) and showed no loss as the
//! price of the trades from Blackwater, on a third fewer losing trades and
//! 6 to 8 g more per 100 g spent: the crafts count today's price held to
//! the usual ceiling, the trades the expected sale price.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use crate::auctions::{MarketSnapshot, PriceQuote, SourceKind};
use crate::crafting::{evaluate_all, CraftingParams};
use crate::cross::{HouseData, Markets, Opportunity, Params as CrossParams, Trader};
use crate::fees::FeeSchedule;
use crate::item::ItemInfo;
use crate::market::{House, MarketKey, Region};
use crate::money::Copper;
use crate::planner::{plan, PlannerParams};
use crate::pricing::{PriceBook, SaleRule, SellStrategy};
use crate::recipe::Recipe;
use crate::{ItemId, Timestamp, DAY};

/// The share of the other rule's realised gold a rule may lose, at the
/// lower end of the interval of the difference, and still replace it.
pub const TOLERANCE: f64 = 0.03;
/// What the rule in use must realise of what it expected, in both
/// readings, for the test to say its level is believable.
pub const LEVEL: (f64, f64) = (0.7, 1.0);

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DecisionKind {
    /// The production plan: batches of crafts within a budget.
    Craft,
    /// Trades carried from Blackwater to a faction house within a budget.
    Carry,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Reading {
    /// At the market value of the day(s) after.
    Market,
    /// The same, never above the price asked on the day of the decision.
    Asked,
}

impl Reading {
    pub const BOTH: [Reading; 2] = [Reading::Market, Reading::Asked];

    pub fn label(self) -> &'static str {
        match self {
            Reading::Market => "market",
            Reading::Asked => "asked",
        }
    }
}

/// One house's prices, a day at a time.
#[derive(Clone, Debug)]
pub struct DailyHouse {
    pub house: House,
    /// UTC day numbers (`timestamp / DAY`), oldest first, complete days
    /// only (the day still going on is no target).
    pub days: Vec<i64>,
    /// Per item, per day (aligned with `days`): the market value and the
    /// units on sale.
    pub prices: HashMap<ItemId, Vec<Option<(Copper, u64)>>>,
    /// Units sold a day (the latest snapshot's).
    pub sold_per_day: HashMap<ItemId, f64>,
    /// Auctions on sale (the latest snapshot's), for the trades' data
    /// confidence.
    pub auctions: HashMap<ItemId, u32>,
    /// The hotfixes that moved prices ([`crate::hotfix`]): each day, an
    /// item they moved knows only its days since its new level started.
    pub regimes: crate::hotfix::Regimes,
}

impl DailyHouse {
    pub fn new(house: House, days: Vec<i64>) -> DailyHouse {
        DailyHouse { house, days, prices: HashMap::new(), sold_per_day: HashMap::new(), auctions: HashMap::new(), regimes: Default::default() }
    }

    /// The first index of an item's days that day `t` counts: its new price
    /// level's first day, when a hotfix moved it (the regime rule).
    fn level_from(&self, item: ItemId, t: usize) -> usize {
        let Some(day) = self.days.get(t) else { return 0 };
        match self.regimes.start(item, day * DAY + DAY - 1) {
            Some(start) => self.days.partition_point(|d| d * DAY < start),
            None => 0,
        }
    }

    pub fn price(&self, item: ItemId, t: usize) -> Option<(Copper, u64)> {
        self.prices.get(&item).and_then(|v| v.get(t).copied().flatten()).filter(|(p, _)| *p > 0)
    }

    /// The usual price at day `t`, as the store works it out after that
    /// day's price: the median over the last seven days (`t` included) of
    /// the items priced on three of them at least; for an item a hotfix
    /// moved, of its days since.
    pub fn usual(&self, t: usize) -> HashMap<ItemId, Copper> {
        let mut out = HashMap::new();
        for (item, v) in &self.prices {
            let to = t.min(v.len().saturating_sub(1));
            let from = t.saturating_sub(6).max(self.level_from(*item, t)).min(to + 1);
            let mut p: Vec<Copper> = v[from..=to].iter().flatten().map(|(p, _)| *p).filter(|p| *p > 0).collect();
            if p.len() >= 3 {
                p.sort_unstable();
                let n = p.len();
                out.insert(*item, if n % 2 == 1 { p[n / 2] } else { (p[n / 2 - 1] + p[n / 2]) / 2 });
            }
        }
        out
    }

    /// The usual units on sale of an item at day `t`: the median of the
    /// days before, a week back at most ([`crate::moves::usual_units`]).
    pub fn usual_units(&self, item: ItemId, t: usize) -> Option<f64> {
        let v = self.prices.get(&item)?;
        let from = t.saturating_sub(crate::moves::DAYS as usize).max(self.level_from(item, t)).min(t);
        let before: Vec<u64> = v[from..t.min(v.len())].iter().flatten().filter(|(p, _)| *p > 0).map(|(_, q)| *q).collect();
        crate::moves::usual_units(&before)
    }

    /// The book of day `t`: each item at its market value (the price of a
    /// typical hour), the units on sale, the sales a day; the usual price
    /// of the week before.
    pub fn book(&self, t: usize, items: &[ItemInfo]) -> PriceBook {
        let quotes = self
            .prices
            .keys()
            .filter_map(|item| {
                let (mv, qty) = self.price(*item, t)?;
                Some(PriceQuote {
                    item_id: *item,
                    variant: String::new(),
                    min_buyout: mv,
                    market_value: mv,
                    median: mv,
                    quantity: qty,
                    auctions: self.auctions.get(item).copied().unwrap_or(5),
                    sold_per_day: self.sold_per_day.get(item).copied(),
                    change_24h: None,
                    sale_rate: None,
                    avg_sale: None,
                    depth: Vec::new(),
                })
            })
            .collect();
        let snapshot = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", self.house),
            source: SourceKind::Demo,
            taken_at: self.days.get(t).copied().unwrap_or(0) * DAY,
            quotes,
        };
        PriceBook::new(&snapshot, items, FeeSchedule::for_house(self.house)).with_usual(self.usual(t)).with_usual_units(self.prices.keys().filter_map(|i| Some((*i, self.usual_units(*i, t)?))).collect()).with_strategy(SellStrategy::MarketValue)
    }

    /// Market values of days `t-n+1..=t`, oldest first; for an item a
    /// hotfix moved, from its new level's first day.
    fn history(&self, t: usize) -> HashMap<ItemId, Vec<Copper>> {
        self.prices
            .iter()
            .map(|(item, v)| {
                let to = t.min(v.len().saturating_sub(1));
                let from = self.level_from(*item, t).min(to + 1);
                (*item, v[from..=to].iter().flatten().map(|(p, _)| *p).filter(|p| *p > 0).collect())
            })
            .collect()
    }
}

/// What is tested.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DecisionSpec {
    /// The rule each kind of decision used before (`TodayHeld`) and the
    /// one tried against it.
    pub baseline: SaleRule,
    pub candidate: SaleRule,
    /// Gold available a day, one plan for each.
    pub budgets: Vec<Copper>,
    pub readings: Vec<Reading>,
    /// Days of prices before the first decision: the usual price needs a
    /// week.
    pub warmup_days: usize,
    /// Days a carried trade's goods take to sell (the trades' horizon).
    pub carry_days: usize,
    /// Resamples of the days for the intervals.
    pub resamples: usize,
}

impl Default for DecisionSpec {
    fn default() -> Self {
        DecisionSpec {
            baseline: SaleRule::TodayHeld,
            candidate: SaleRule::ExpectedSale,
            budgets: vec![300 * 10_000, 5_000 * 10_000],
            readings: Reading::BOTH.to_vec(),
            warmup_days: 6,
            carry_days: 3,
            resamples: 2_000,
        }
    }
}

/// One rule's plans over the days, in one reading.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct RuleResult {
    pub rule: SaleRule,
    /// Batches (or trades) planned and scored.
    pub actions: usize,
    /// Those that lost on paper.
    pub losses: usize,
    pub expected: Copper,
    pub realised: Copper,
    /// Gold the plans spent.
    pub spent: Copper,
}

impl RuleResult {
    /// Realised over expected.
    pub fn ratio(&self) -> Option<f64> {
        (self.expected > 0).then_some(self.realised as f64 / self.expected as f64)
    }

    pub fn loss_share(&self) -> f64 {
        if self.actions == 0 { 0.0 } else { self.losses as f64 / self.actions as f64 }
    }
}

/// Two rules on the same days, one budget, one reading.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Comparison {
    /// What is compared: the budget, and for trades the two houses.
    pub label: String,
    pub budget: Copper,
    pub reading: Reading,
    pub days: usize,
    pub baseline: RuleResult,
    pub candidate: RuleResult,
    /// Candidate minus baseline, realised gold a day, and its 95 % interval
    /// over resampled days.
    pub diff_per_day: f64,
    pub diff_ci: (f64, f64),
    /// Days the candidate realised more.
    pub better_days: usize,
}

/// What the decision test says of the candidate rule.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Verdict {
    /// Within [`TOLERANCE`] of the baseline's gold at the lower end of the
    /// interval, on no larger share of losing actions: it may replace it.
    Passes,
    /// Not shown to lose (the interval holds zero) and losing no more
    /// often, but the days are too few to hold it within [`TOLERANCE`].
    NoLossShown,
    /// It realised less (the whole interval below zero, or less on some
    /// days and more on none), or lost on a larger share of its actions.
    Loses,
}

impl Verdict {
    pub fn label(self) -> &'static str {
        match self {
            Verdict::Passes => "passes",
            Verdict::NoLossShown => "no loss shown",
            Verdict::Loses => "does not pass",
        }
    }
}

impl Comparison {
    /// Where the candidate stands on this comparison.
    pub fn verdict(&self) -> Verdict {
        if self.passes() {
            Verdict::Passes
        } else if self.diff_ci.1 < 0.0 || (self.better_days == 0 && self.diff_per_day < 0.0) || self.candidate.loss_share() > self.baseline.loss_share() + 1e-9 {
            Verdict::Loses
        } else {
            Verdict::NoLossShown
        }
    }

    pub fn baseline_per_day(&self) -> f64 {
        self.baseline.realised as f64 / self.days.max(1) as f64
    }

    /// The lower end of the interval as a share of the baseline's realised
    /// gold.
    pub fn lower_share(&self) -> Option<f64> {
        let base = self.baseline_per_day();
        (base > 0.0).then_some(self.diff_ci.0 / base)
    }

    /// Whether the candidate may replace the baseline on this comparison:
    /// it loses at most [`TOLERANCE`] of the baseline's gold at the lower
    /// end of the interval, and on no larger share of its actions.
    pub fn passes(&self) -> bool {
        let base = self.baseline_per_day().max(0.0);
        self.diff_ci.0 >= -TOLERANCE * base && self.candidate.loss_share() <= self.baseline.loss_share() + 1e-9
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DecisionReport {
    pub kind: DecisionKind,
    pub baseline: SaleRule,
    pub candidate: SaleRule,
    /// First and last day a decision was made on.
    pub first_day: Option<Timestamp>,
    pub last_day: Option<Timestamp>,
    pub decision_days: usize,
    pub comparisons: Vec<Comparison>,
}

impl DecisionReport {
    /// The candidate passes in every budget, reading and pair of houses.
    pub fn candidate_passes(&self) -> bool {
        !self.comparisons.is_empty() && self.comparisons.iter().all(Comparison::passes)
    }

    /// Over every comparison: it passes if it passes in all; it does not
    /// pass if it loses in any; otherwise no loss is shown.
    pub fn verdict(&self) -> Verdict {
        if self.candidate_passes() {
            Verdict::Passes
        } else if self.comparisons.is_empty() || self.comparisons.iter().any(|c| c.verdict() == Verdict::Loses) {
            Verdict::Loses
        } else {
            Verdict::NoLossShown
        }
    }

    /// Realised over expected of a rule, over every comparison of a reading.
    pub fn ratio(&self, rule: SaleRule, reading: Reading) -> Option<f64> {
        let (mut e, mut r) = (0i64, 0i64);
        for c in self.comparisons.iter().filter(|c| c.reading == reading) {
            let x = if c.baseline.rule == rule { &c.baseline } else if c.candidate.rule == rule { &c.candidate } else { continue };
            e += x.expected;
            r += x.realised;
        }
        (e > 0).then_some(r as f64 / e as f64)
    }

    /// Whether a rule's realised gold is within [`LEVEL`] of what it
    /// expected, in every reading scored.
    pub fn level_holds(&self, rule: SaleRule) -> bool {
        let readings: HashSet<Reading> = self.comparisons.iter().map(|c| c.reading).collect();
        !readings.is_empty() && readings.iter().all(|r| self.ratio(rule, *r).is_some_and(|x| (LEVEL.0..=LEVEL.1).contains(&x)))
    }
}

/// One action scored: what it expected and what it realised in each
/// reading (`None`: no price on the days after, left out of both sums).
struct Scored {
    expected: Copper,
    spent: Copper,
    realised: [Option<Copper>; 2],
}

/// Per rule, budget (and pair), day: the actions of that plan.
type Plans = BTreeMap<(String, Copper, usize, usize), Vec<Scored>>;

fn reading_index(r: Reading) -> usize {
    match r {
        Reading::Market => 0,
        Reading::Asked => 1,
    }
}

/// The crafts: the production plan of every day, under each rule.
pub fn craft(house: &DailyHouse, items: &[ItemInfo], recipes: &[Recipe], spec: &DecisionSpec) -> DecisionReport {
    let rules = [spec.baseline, spec.candidate];
    let mut plans: Plans = BTreeMap::new();
    let mut days_used = Vec::new();
    let n = house.days.len();
    let no_stock = BTreeMap::new();
    // Days a recipe on a cooldown waits after it was crafted (a transmute
    // a day or two, Mooncloth four): the plan of the days between does not
    // have it. By rule and budget, the day it is ready again.
    let cooldown_days = cooldown_days(recipes);
    let mut ready: HashMap<(usize, Copper, u32), usize> = HashMap::new();
    for t in spec.warmup_days..n.saturating_sub(1) {
        let base = house.book(t, items);
        days_used.push(t);
        for (ri, rule) in rules.iter().enumerate() {
            let book = base.clone().with_rules(*rule, SaleRule::ExpectedSale);
            let evals = evaluate_all(&book, recipes, &HashSet::new(), &CraftingParams::default());
            let by_spell: HashMap<u32, &crate::crafting::CraftEvaluation> = evals.iter().map(|e| (e.spell_id, e)).collect();
            for &budget in &spec.budgets {
                let params = PlannerParams { budget, known_only: false, ..PlannerParams::default() };
                let waiting = |spell: u32| ready.get(&(ri, budget, spell)).is_some_and(|d| *d > t);
                let open: Vec<crate::crafting::CraftEvaluation> = evals.iter().filter(|e| !waiting(e.spell_id)).cloned().collect();
                let p = plan(&book, recipes, &open, &no_stock, &params);
                for c in &p.crafts {
                    if let Some(days) = cooldown_days.get(&c.spell_id) {
                        ready.insert((ri, budget, c.spell_id), t + days);
                    }
                }
                let scored = p
                    .crafts
                    .iter()
                    .map(|c| {
                        let next = house.price(c.product_id, t + 1).map(|(p, _)| p);
                        let ask = book.list_price(c.product_id).unwrap_or(0);
                        let deposits = by_spell.get(&c.spell_id).map_or(0, |e| e.expected_deposit_loss) * Copper::from(c.crafts);
                        let realise = |unit: Copper| (c.units * book.fees.net_of_cut(unit) as f64).round() as Copper - c.cash - deposits;
                        Scored { expected: c.today_profit, spent: c.cash, realised: [next.map(realise), next.map(|p| realise(p.min(ask)))] }
                    })
                    .collect();
                plans.insert((String::new(), budget, ri, t), scored);
            }
        }
    }
    report(DecisionKind::Craft, &house.days, spec, &days_used, &plans, &[String::new()])
}

/// The trades carried from Blackwater to each faction house: the plan of
/// the trader's gold of every day, under each rule.
pub fn carry(houses: &[DailyHouse], items: &[ItemInfo], spec: &DecisionSpec) -> DecisionReport {
    let rules = [spec.baseline, spec.candidate];
    let params = CrossParams { horizon_days: spec.carry_days as f64, ..CrossParams::default() };
    let mut plans: Plans = BTreeMap::new();
    let Some(black) = houses.iter().find(|h| h.house == House::Neutral) else {
        return report(DecisionKind::Carry, &[], spec, &[], &plans, &[]);
    };
    let pairs: Vec<House> = houses.iter().map(|h| h.house).filter(|h| *h != House::Neutral).collect();
    let labels: Vec<String> = pairs.iter().map(|h| format!("Blackwater -> {}", h.as_str())).collect();
    // The days every house has, by day number.
    let days: Vec<i64> = black.days.iter().copied().filter(|d| houses.iter().all(|h| h.days.contains(d))).collect();
    let index = |h: &DailyHouse, d: i64| h.days.iter().position(|x| *x == d);
    let mut days_used = Vec::new();
    for (k, &d) in days.iter().enumerate().take(days.len().saturating_sub(1)).skip(spec.warmup_days) {
        days_used.push(k);
        for (ri, rule) in rules.iter().enumerate() {
            let data: Vec<HouseData> = houses
                .iter()
                .filter_map(|h| {
                    let t = index(h, d)?;
                    Some(HouseData { house: h.house, book: std::sync::Arc::new(h.book(t, items).with_rules(SaleRule::TodayHeld, *rule)), age_secs: 0, observed_hours: 0.0, history: h.history(t) })
                })
                .collect();
            let markets = Markets::new(&data, &params);
            for (pi, dest) in pairs.iter().enumerate() {
                let Some(dh) = houses.iter().find(|h| h.house == *dest) else { continue };
                let Some(dt) = index(dh, d) else { continue };
                let dest_book = &data.iter().find(|h| h.house == *dest).expect("destination house").book;
                for &budget in &spec.budgets {
                    let trader = Trader { home: Some(*dest), other_faction_character: false, capital: budget, blackwater: true };
                    let mut found: Vec<Opportunity> = black
                        .prices
                        .keys()
                        .filter(|item| dh.prices.contains_key(item))
                        .filter_map(|item| markets.opportunity(*item, House::Neutral, *dest, &trader))
                        .collect();
                    crate::cross::rank(&mut found, params.min_profit);
                    let chosen = markets.allocate(&trader, &found);
                    let scored = chosen
                        .iter()
                        .map(|o| {
                            // The mean market value over the days the goods take to
                            // sell, two of them at least.
                            let ahead: Vec<Copper> = (dt + 1..=dt + spec.carry_days).filter_map(|j| dh.price(o.item_id, j).map(|(p, _)| p)).collect();
                            let fut = (ahead.len() >= 2.min(spec.carry_days)).then(|| (ahead.iter().sum::<Copper>() as f64 / ahead.len() as f64).round() as Copper);
                            let ask = dest_book.list_price(o.item_id).unwrap_or(0);
                            let fees = &dest_book.fees;
                            let realise = |unit: Copper| {
                                let gross = unit.saturating_mul(o.quantity as Copper);
                                gross - fees.cut(gross) - o.buy_total - o.transfer - o.deposit_loss
                            };
                            Scored { expected: o.net_profit, spent: o.capital, realised: [fut.map(realise), fut.map(|p| realise(p.min(ask)))] }
                        })
                        .collect();
                    plans.insert((labels[pi].clone(), budget, ri, k), scored);
                }
            }
        }
    }
    report(DecisionKind::Carry, &days, spec, &days_used, &plans, &labels)
}

// ------------------------------------------------- the tables of the ranges

/// Every price error of a house's history, for the price bands
/// ([`crate::calibration::PriceBands`]): on each decision day (a week of
/// prices before it), each item with a usual price or not, `ln(market
/// value h days later / expected sale price)` at 1, 3 and 7 days (the
/// week's horizon is tested on its own).
pub fn price_errors(house: &DailyHouse, warmup: usize) -> Vec<crate::calibration::PriceError> {
    price_errors_at(house, warmup, &crate::calibration::MEASURED_HORIZONS)
}

/// [`price_errors`] at the horizons given (two weeks: on a longer history,
/// [`crate::calibration::TWO_WEEK_HORIZON`]).
pub fn price_errors_at(house: &DailyHouse, warmup: usize, horizons: &[u32]) -> Vec<crate::calibration::PriceError> {
    use crate::calibration::{offer_class, rel_class, tier, PriceError, DEAR};
    let n = house.days.len();
    let mut out = Vec::new();
    for t in warmup..n {
        let usual = house.usual(t);
        for item in house.prices.keys() {
            let Some((today, units)) = house.price(*item, t) else { continue };
            let u = usual.get(item).copied();
            let class = (tier(house.sold_per_day.get(item).copied()), rel_class(today, u));
            let offer = offer_class(house.usual_units(*item, t).and_then(|m| crate::moves::offer_against(units, m)));
            for &h in horizons {
                let Some((actual, _)) = house.price(*item, t + h as usize) else { continue };
                let sale = crate::pricing::expected_sale(today, u, f64::from(h), house.sold_per_day.get(item).copied()).max(1);
                out.push(PriceError { t, h, tier: class.0, rel: class.1, offer, dear: u.is_some_and(|u| today as f64 >= u as f64 * DEAR), r: (actual as f64 / sale as f64).ln() });
            }
        }
    }
    out
}

/// The plan of the crafts made again day by day under the rule in use
/// (today's price held to the usual ceiling, the share of the sales):
/// every batch it picked, scored on the day after (the profit bands,
/// [`crate::calibration::PickBands`]); and what each recipe that paid on
/// a day still paid days later (the persistence of the margins).
pub fn craft_picks(house: &DailyHouse, items: &[ItemInfo], recipes: &[Recipe], budgets: &[Copper], warmup: usize) -> (Vec<crate::calibration::Pick>, Vec<crate::calibration::PersistPair>) {
    use crate::calibration::{Pick, PersistPair, PERSIST_DAYS};
    let n = house.days.len();
    let no_stock = BTreeMap::new();
    let cooldown_days = cooldown_days(recipes);
    let mut ready: HashMap<(Copper, u32), usize> = HashMap::new();
    let mut picks = Vec::new();
    let mut profits: Vec<HashMap<u32, Copper>> = Vec::with_capacity(n);
    for t in 0..n {
        if t < warmup {
            profits.push(HashMap::new());
            continue;
        }
        let book = house.book(t, items).with_rules(SaleRule::TodayHeld, SaleRule::ExpectedSale);
        let evals = evaluate_all(&book, recipes, &HashSet::new(), &CraftingParams::default());
        profits.push(evals.iter().filter(|e| e.complete && e.sold_per_day.is_some_and(|s| s > 0.0)).map(|e| (e.spell_id, e.today_profit)).collect());
        if t + 1 >= n {
            continue;
        }
        let by_spell: HashMap<u32, &crate::crafting::CraftEvaluation> = evals.iter().map(|e| (e.spell_id, e)).collect();
        for &budget in budgets {
            let open: Vec<crate::crafting::CraftEvaluation> = evals.iter().filter(|e| !ready.get(&(budget, e.spell_id)).is_some_and(|d| *d > t)).cloned().collect();
            let p = plan(&book, recipes, &open, &no_stock, &PlannerParams { budget, known_only: false, ..PlannerParams::default() });
            for c in &p.crafts {
                if let Some(days) = cooldown_days.get(&c.spell_id) {
                    ready.insert((budget, c.spell_id), t + days);
                }
                picks.push(Pick {
                    day: t,
                    budget,
                    product: c.product_id,
                    counted: book.list_price(c.product_id).unwrap_or(0),
                    units: c.units,
                    cost: c.cash,
                    deposits: by_spell.get(&c.spell_id).map_or(0, |e| e.expected_deposit_loss) * Copper::from(c.crafts),
                    expected: c.today_profit,
                    next: house.price(c.product_id, t + 1).map(|(p, _)| p),
                    cut_bps: book.fees.cut_bps,
                });
            }
        }
    }
    let mut pairs = Vec::new();
    for t in 0..n {
        for (spell, p0) in profits[t].iter().filter(|(_, p)| **p > 0) {
            for h in PERSIST_DAYS {
                if let Some(p1) = profits.get(t + h as usize).and_then(|m| m.get(spell)) {
                    pairs.push(PersistPair { h, ratio: *p1 as f64 / *p0 as f64 });
                }
            }
        }
    }
    (picks, pairs)
}

fn cooldown_days(recipes: &[Recipe]) -> HashMap<u32, usize> {
    recipes.iter().filter_map(|r| Some((r.spell_id, (i64::from(r.cooldown_secs.filter(|c| *c > 0)?) + DAY - 1).div_euclid(DAY).max(1) as usize))).collect()
}

// ------------------------------------------------ the allocation, tested

/// A way of making the plan, for the allocation test.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Variant {
    pub name: String,
    pub quantity: crate::planner::QuantityRule,
    pub within_share: bool,
    pub risk: crate::allocate::Risk,
    /// Use the profit bands of the picks before each day (the rule in
    /// use's), once they have their cases.
    pub bands: bool,
}

impl Variant {
    /// The rule in use: the share of the sales, the price falling 10 % at
    /// its cap, bounded by the supply on sale (the planner's default), no
    /// bands.
    pub fn in_use() -> Variant {
        Variant { name: "in use (share of the sales, supply on sale)".into(), quantity: crate::planner::QuantityRule::Share, within_share: true, risk: crate::allocate::Risk::Bold, bands: false }
    }

    /// The liquidity rule within the share's cap without the bands: each
    /// unit at its chance of selling, counted at today's price (what the
    /// quantity rule does on its own).
    pub fn liquidity_plain() -> Variant {
        Variant { name: "liquidity, within the share, no bands".into(), quantity: crate::planner::QuantityRule::Liquidity, within_share: true, risk: crate::allocate::Risk::Bold, bands: false }
    }

    /// The liquidity rule within the share's cap, with the bands.
    pub fn liquidity(risk: crate::allocate::Risk, within_share: bool) -> Variant {
        let bound = if within_share { "within the share" } else { "no share cap" };
        Variant { name: format!("liquidity, {bound}, {}", risk.as_str()), quantity: crate::planner::QuantityRule::Liquidity, within_share, risk, bands: true }
    }
}

/// One variant's plans in one reading, one budget.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct VariantResult {
    pub name: String,
    pub actions: usize,
    pub losses: usize,
    pub expected: Copper,
    pub realised: Copper,
    pub spent: Copper,
    /// Realised gold per day, day by day.
    pub per_day: Vec<f64>,
}

impl VariantResult {
    pub fn loss_share(&self) -> f64 {
        if self.actions == 0 { 0.0 } else { self.losses as f64 / self.actions as f64 }
    }

    pub fn per_day_mean(&self) -> f64 {
        self.per_day.iter().sum::<f64>() / self.per_day.len().max(1) as f64
    }

    /// The mean of the worst fifth of its days.
    pub fn worst_fifth(&self) -> f64 {
        let mut v = self.per_day.clone();
        v.sort_by(|a, b| a.total_cmp(b));
        let k = ((v.len() as f64 * 0.2).ceil() as usize).clamp(1, v.len().max(1));
        v.iter().take(k).sum::<f64>() / k.min(v.len()).max(1) as f64
    }
}

/// A variant against another on the same days.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct VariantComparison {
    pub budget: Copper,
    pub reading: Reading,
    pub days: usize,
    pub a: VariantResult,
    pub b: VariantResult,
    /// B − A, realised gold a day, and its 95 % interval (days resampled).
    pub diff_per_day: f64,
    pub diff_ci: (f64, f64),
    pub better_days: usize,
    /// On A's worst fifth of days: B − A, and its 95 % interval.
    pub worst_days_diff: f64,
    pub worst_days_ci: (f64, f64),
}

impl VariantComparison {
    /// The gate of a new rule: the lower end of the interval above −3 % of
    /// A's gold, on no larger share of losing actions.
    pub fn passes(&self) -> bool {
        let base = self.a.per_day_mean().max(0.0);
        self.diff_ci.0 >= -TOLERANCE * base && self.b.loss_share() <= self.a.loss_share() + 1e-9
    }

    pub fn lower_share(&self) -> Option<f64> {
        let base = self.a.per_day_mean();
        (base > 0.0).then_some(self.diff_ci.0 / base)
    }

    /// The gate of the prudent profile (B) against the bold one (A): in
    /// the worst fifth of the days it loses less (its worst fifth is
    /// better, and on the bold plan's worst days it does better).
    pub fn prudent_passes(&self) -> bool {
        self.b.worst_fifth() > self.a.worst_fifth() && self.worst_days_diff > 0.0
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AllocationReport {
    pub first_day: Option<Timestamp>,
    pub last_day: Option<Timestamp>,
    pub decision_days: usize,
    /// Days on which the variants with bands had them (200 picks before).
    pub days_with_bands: usize,
    pub variants: Vec<Variant>,
    /// Each variant after the first against the first, per budget and
    /// reading; then the prudent against the bold.
    pub comparisons: Vec<(String, VariantComparison)>,
}

/// What is compared, and on what.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct AllocationSpec {
    pub budgets: Vec<Copper>,
    pub readings: Vec<Reading>,
    pub warmup_days: usize,
    pub resamples: usize,
    /// The variants: the first is the rule in use; pairs to compare by
    /// index (b against a).
    pub variants: Vec<Variant>,
    pub pairs: Vec<(usize, usize)>,
}

impl Default for AllocationSpec {
    fn default() -> Self {
        use crate::allocate::Risk;
        AllocationSpec {
            budgets: vec![300 * 10_000, 5_000 * 10_000],
            readings: Reading::BOTH.to_vec(),
            warmup_days: 6,
            resamples: 2_000,
            variants: vec![Variant::in_use(), Variant::liquidity(Risk::Bold, true), Variant::liquidity(Risk::Prudent, true), Variant::liquidity(Risk::Bold, false)],
            pairs: vec![(0, 1), (0, 3), (1, 2)],
        }
    }
}

/// The allocation test (`capital backtest --allocation`): the plan of the
/// crafts made again day by day in each variant, each day's bands fitted
/// on the rule in use's picks of the days before, scored on the day after
/// in both readings. On public prices every unit counts as sold, whatever
/// the rule: a rule that makes more than the share of the sales cannot be
/// shown to be right here, only one that makes as much or less.
pub fn allocation(house: &DailyHouse, items: &[ItemInfo], recipes: &[Recipe], spec: &AllocationSpec) -> AllocationReport {
    use crate::calibration::{Pick, PickBands, MIN_PICKS};
    use crate::planner::{plan_with, PlanContext};
    let n = house.days.len();
    let no_stock = BTreeMap::new();
    let cooldowns = cooldown_days(recipes);
    let nv = spec.variants.len();
    // Per variant, budget, day: (expected, spent, realised per reading).
    let mut scored: BTreeMap<(usize, Copper, usize), Vec<Scored>> = BTreeMap::new();
    let mut ready: HashMap<(usize, Copper, u32), usize> = HashMap::new();
    let mut picks: Vec<Pick> = Vec::new();
    let mut days_used = Vec::new();
    let mut with_bands = 0;
    for t in spec.warmup_days..n.saturating_sub(1) {
        days_used.push(t);
        let book = house.book(t, items).with_rules(SaleRule::TodayHeld, SaleRule::ExpectedSale);
        let evals = evaluate_all(&book, recipes, &HashSet::new(), &CraftingParams::default());
        let by_spell: HashMap<u32, &crate::crafting::CraftEvaluation> = evals.iter().map(|e| (e.spell_id, e)).collect();
        let past: Vec<&Pick> = picks.iter().filter(|p| p.day < t && p.next.is_some()).collect();
        let mut bands = PickBands::fit(&past, false);
        bands.ships = bands.cases >= MIN_PICKS;
        with_bands += usize::from(bands.ships);
        let mut new_picks = Vec::new();
        for (vi, v) in spec.variants.iter().enumerate() {
            let ctx = PlanContext { quantity: v.quantity, supply: crate::planner::SupplyRule::default(), within_share: v.within_share, curves: HashMap::new(), bands: (v.bands && bands.ships).then_some(&bands), risk: v.risk, seed: t as u64, makers: None };
            for &budget in &spec.budgets {
                let open: Vec<crate::crafting::CraftEvaluation> = evals.iter().filter(|e| !ready.get(&(vi, budget, e.spell_id)).is_some_and(|d| *d > t)).cloned().collect();
                let p = plan_with(&book, recipes, &open, &no_stock, &PlannerParams { budget, known_only: false, ..PlannerParams::default() }, &ctx);
                let mut list = Vec::new();
                for c in &p.crafts {
                    if let Some(days) = cooldowns.get(&c.spell_id) {
                        ready.insert((vi, budget, c.spell_id), t + days);
                    }
                    let next = house.price(c.product_id, t + 1).map(|(p, _)| p);
                    let ask = book.list_price(c.product_id).unwrap_or(0);
                    let deposits = by_spell.get(&c.spell_id).map_or(0, |e| e.expected_deposit_loss) * Copper::from(c.crafts);
                    let realise = |unit: Copper| (c.units * book.fees.net_of_cut(unit) as f64).round() as Copper - c.cash - deposits;
                    list.push(Scored { expected: c.today_profit, spent: c.cash, realised: [next.map(realise), next.map(|p| realise(p.min(ask)))] });
                    if vi == 0 {
                        new_picks.push(Pick { day: t, budget, product: c.product_id, counted: ask, units: c.units, cost: c.cash, deposits, expected: c.today_profit, next, cut_bps: book.fees.cut_bps });
                    }
                }
                scored.insert((vi, budget, t), list);
            }
        }
        picks.extend(new_picks);
    }
    let mut results: BTreeMap<(usize, Copper, Reading), VariantResult> = BTreeMap::new();
    for vi in 0..nv {
        for &budget in &spec.budgets {
            for &reading in &spec.readings {
                let ix = reading_index(reading);
                let mut r = VariantResult { name: spec.variants[vi].name.clone(), ..Default::default() };
                for &t in &days_used {
                    let mut day = 0;
                    for s in scored.get(&(vi, budget, t)).into_iter().flatten() {
                        let Some(x) = s.realised[ix] else { continue };
                        r.actions += 1;
                        r.losses += usize::from(x < 0);
                        r.expected += s.expected;
                        r.realised += x;
                        r.spent += s.spent;
                        day += x;
                    }
                    r.per_day.push(day as f64);
                }
                results.insert((vi, budget, reading), r);
            }
        }
    }
    let mut comparisons = Vec::new();
    for &(a, b) in &spec.pairs {
        for &budget in &spec.budgets {
            for &reading in &spec.readings {
                let (Some(ra), Some(rb)) = (results.get(&(a, budget, reading)), results.get(&(b, budget, reading))) else { continue };
                let diffs: Vec<f64> = rb.per_day.iter().zip(&ra.per_day).map(|(x, y)| x - y).collect();
                // A's worst fifth of days, and B on those days.
                let mut order: Vec<usize> = (0..ra.per_day.len()).collect();
                order.sort_by(|i, j| ra.per_day[*i].total_cmp(&ra.per_day[*j]));
                let k = ((order.len() as f64 * 0.2).ceil() as usize).clamp(usize::from(!order.is_empty()), order.len());
                let worst: Vec<f64> = order[..k].iter().map(|i| diffs[*i]).collect();
                comparisons.push((
                    format!("{} vs {}", spec.variants[b].name, spec.variants[a].name),
                    VariantComparison {
                        budget,
                        reading,
                        days: diffs.len(),
                        diff_per_day: diffs.iter().sum::<f64>() / diffs.len().max(1) as f64,
                        diff_ci: resampled_mean(&diffs, spec.resamples),
                        better_days: diffs.iter().filter(|d| **d > 0.0).count(),
                        worst_days_diff: worst.iter().sum::<f64>() / worst.len().max(1) as f64,
                        worst_days_ci: resampled_mean(&worst, spec.resamples),
                        a: ra.clone(),
                        b: rb.clone(),
                    },
                ));
            }
        }
    }
    let day_at = |t: usize| house.days.get(t).map(|d| d * DAY);
    AllocationReport {
        first_day: days_used.first().and_then(|t| day_at(*t)),
        last_day: days_used.last().and_then(|t| day_at(*t)),
        decision_days: days_used.len(),
        days_with_bands: with_bands,
        variants: spec.variants.clone(),
        comparisons,
    }
}

fn report(kind: DecisionKind, day_numbers: &[i64], spec: &DecisionSpec, days: &[usize], plans: &Plans, labels: &[String]) -> DecisionReport {
    let rules = [spec.baseline, spec.candidate];
    let mut comparisons = Vec::new();
    for label in labels {
        for &budget in &spec.budgets {
            for &reading in &spec.readings {
                let ix = reading_index(reading);
                let mut per_day = [Vec::with_capacity(days.len()), Vec::with_capacity(days.len())];
                let mut results = [RuleResult { rule: rules[0], ..Default::default() }, RuleResult { rule: rules[1], ..Default::default() }];
                for &t in days {
                    for ri in 0..2 {
                        let mut realised_day = 0;
                        for s in plans.get(&(label.clone(), budget, ri, t)).into_iter().flatten() {
                            let Some(r) = s.realised[ix] else { continue };
                            let res = &mut results[ri];
                            res.actions += 1;
                            res.losses += usize::from(r < 0);
                            res.expected += s.expected;
                            res.realised += r;
                            res.spent += s.spent;
                            realised_day += r;
                        }
                        per_day[ri].push(realised_day as f64);
                    }
                }
                let diffs: Vec<f64> = per_day[1].iter().zip(&per_day[0]).map(|(c, b)| c - b).collect();
                let n = diffs.len().max(1) as f64;
                let [baseline, candidate] = results;
                comparisons.push(Comparison {
                    label: if label.is_empty() { gold_label(budget) } else { format!("{label}, {}", gold_label(budget)) },
                    budget,
                    reading,
                    days: diffs.len(),
                    diff_per_day: diffs.iter().sum::<f64>() / n,
                    diff_ci: resampled_mean(&diffs, spec.resamples),
                    better_days: diffs.iter().filter(|d| **d > 0.0).count(),
                    baseline,
                    candidate,
                });
            }
        }
    }
    let day_at = |t: usize| day_numbers.get(t).map(|d| d * DAY);
    DecisionReport {
        kind,
        baseline: spec.baseline,
        candidate: spec.candidate,
        first_day: days.first().and_then(|t| day_at(*t)),
        last_day: days.last().and_then(|t| day_at(*t)),
        decision_days: days.len(),
        comparisons,
    }
}

fn gold_label(copper: Copper) -> String {
    format!("{}g", copper / 10_000)
}

// ------------------------------------------------ the app's plan on paper

/// Crafts of one recipe the naive plan makes at most in a day (the
/// planner's own most, so both plans may make as many).
pub const NAIVE_MAX_CRAFTS: u32 = 50;

/// How a unit sold on paper is read in the comparison with the naive plan:
/// the decision test's two readings, and the second with no more units
/// sold than the item's sales of a day (the rest at the merchant's
/// price), so that a plan is not credited for units nobody would buy.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PaperReading {
    Market,
    Asked,
    AskedWithinSales,
}

impl PaperReading {
    pub const ALL: [PaperReading; 3] = [PaperReading::Market, PaperReading::Asked, PaperReading::AskedWithinSales];

    pub fn label(self) -> &'static str {
        match self {
            PaperReading::Market => "market",
            PaperReading::Asked => "asked",
            PaperReading::AskedWithinSales => "asked, within a day's sales",
        }
    }
}

/// One day of the comparison: what each plan realised on paper, per
/// reading (`None`: no price the day after).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PaperDay {
    pub day: Timestamp,
    pub app: Vec<Option<f64>>,
    pub naive: Vec<Option<f64>>,
    pub app_batches: usize,
    pub naive_batches: usize,
}

/// The app's plan against a naive plan fixed in advance, on a house's
/// stored prices: every recipe that pays at today's price, richest first,
/// with no share of the sales, no ceiling on the price, no liquidity; the
/// same gold, the same days.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PaperReport {
    pub budget: Copper,
    pub days: Vec<PaperDay>,
}

/// One reading of a [`PaperReport`].
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PaperScore {
    /// Days scored, days the app's plan realised more, and its mean
    /// difference a day with a 95 % interval over resampled days.
    pub days: usize,
    pub app_better: usize,
    pub app_mean: f64,
    pub naive_mean: f64,
    pub diff: f64,
    pub ci: (f64, f64),
}

impl PaperReport {
    pub fn score(&self, reading: PaperReading) -> PaperScore {
        let k = PaperReading::ALL.iter().position(|r| *r == reading).unwrap_or(0);
        let pairs: Vec<(f64, f64)> = self.days.iter().filter_map(|d| Some((d.app.get(k).copied().flatten()?, d.naive.get(k).copied().flatten()?))).collect();
        let n = pairs.len().max(1) as f64;
        let diffs: Vec<f64> = pairs.iter().map(|(a, b)| a - b).collect();
        PaperScore {
            days: pairs.len(),
            app_better: pairs.iter().filter(|(a, b)| a > b).count(),
            app_mean: pairs.iter().map(|p| p.0).sum::<f64>() / n,
            naive_mean: pairs.iter().map(|p| p.1).sum::<f64>() / n,
            diff: diffs.iter().sum::<f64>() / n,
            ci: resampled_mean(&diffs, 2_000),
        }
    }
}

/// A batch on paper: its product, units, gold spent and deposits expected
/// to be lost, and the price asked for it.
struct PaperBatch {
    product: ItemId,
    units: f64,
    spent: Copper,
    deposits: Copper,
    ask: Copper,
}

fn paper_realised(house: &DailyHouse, t: usize, fees: &FeeSchedule, vendor: &HashMap<ItemId, Copper>, batches: &[PaperBatch]) -> Vec<Option<f64>> {
    PaperReading::ALL
        .iter()
        .map(|reading| {
            let mut sum = 0.0;
            for b in batches {
                // No price the day after: left out (as the decision test does).
                let Some(next) = house.price(b.product, t + 1).map(|(p, _)| p) else { continue };
                let unit = match reading {
                    PaperReading::Market => next,
                    _ => next.min(b.ask),
                };
                let net = fees.net_of_cut(unit) as f64;
                let sold = match reading {
                    PaperReading::AskedWithinSales => b.units.min(house.sold_per_day.get(&b.product).copied().unwrap_or(0.0).max(0.0)),
                    _ => b.units,
                };
                let left = (b.units - sold).max(0.0) * vendor.get(&b.product).copied().unwrap_or(0) as f64;
                sum += sold * net + left - b.spent as f64 - b.deposits as f64;
            }
            Some(sum)
        })
        .collect()
}

/// The comparison on paper: each day of the house's history, the app's
/// plan (the planner in use) and the naive plan with the same gold, scored
/// on the day after in three readings ([`PaperReading`]).
pub fn paper(house: &DailyHouse, items: &[ItemInfo], recipes: &[Recipe], budget: Copper, warmup_days: usize) -> PaperReport {
    let n = house.days.len();
    let no_stock = BTreeMap::new();
    let vendor: HashMap<ItemId, Copper> = items.iter().filter_map(|i| Some((i.id, i.vendor_sell.filter(|v| *v > 0)?))).collect();
    let cooldown = cooldown_days(recipes);
    let mut ready_app: HashMap<u32, usize> = HashMap::new();
    let mut ready_naive: HashMap<u32, usize> = HashMap::new();
    let mut out = PaperReport { budget, days: Vec::new() };
    for t in warmup_days..n.saturating_sub(1) {
        // The app's plan: the planner in use, today's price held to the
        // usual ceiling.
        let book = house.book(t, items);
        let evals = evaluate_all(&book, recipes, &HashSet::new(), &CraftingParams::default());
        let open: Vec<crate::crafting::CraftEvaluation> = evals.iter().filter(|e| ready_app.get(&e.spell_id).map_or(true, |d| *d <= t)).cloned().collect();
        let by_spell: HashMap<u32, &crate::crafting::CraftEvaluation> = evals.iter().map(|e| (e.spell_id, e)).collect();
        let p = plan(&book, recipes, &open, &no_stock, &PlannerParams { budget, known_only: false, ..PlannerParams::default() });
        let app: Vec<PaperBatch> = p
            .crafts
            .iter()
            .map(|c| {
                if let Some(d) = cooldown.get(&c.spell_id) {
                    ready_app.insert(c.spell_id, t + d);
                }
                PaperBatch {
                    product: c.product_id,
                    units: c.units,
                    spent: c.cash,
                    deposits: by_spell.get(&c.spell_id).map_or(0, |e| e.expected_deposit_loss) * Copper::from(c.crafts),
                    ask: book.list_price(c.product_id).unwrap_or(0),
                }
            })
            .collect();
        // The naive plan: today's price as it is (no usual price, no
        // ceiling), every recipe that pays, richest first, as many crafts
        // as the gold allows up to the planner's own most.
        let naive_book = house.book(t, items).with_usual(HashMap::new());
        let mut naive_evals: Vec<crate::crafting::CraftEvaluation> = evaluate_all(&naive_book, recipes, &HashSet::new(), &CraftingParams::default())
            .into_iter()
            .filter(|e| e.complete && e.today_profit > 0 && e.cost > 0 && ready_naive.get(&e.spell_id).map_or(true, |d| *d <= t))
            .collect();
        naive_evals.sort_by(|a, b| b.today_profit.cmp(&a.today_profit).then(a.spell_id.cmp(&b.spell_id)));
        // The same gold as the app's plan (the budget less its reserve).
        let mut cash = p.cash_available;
        let mut naive = Vec::new();
        for e in &naive_evals {
            let most = if cooldown.contains_key(&e.spell_id) { 1 } else { NAIVE_MAX_CRAFTS };
            let crafts = (cash / e.cost).clamp(0, Copper::from(most));
            if crafts <= 0 {
                continue;
            }
            cash -= crafts * e.cost;
            if let Some(d) = cooldown.get(&e.spell_id) {
                ready_naive.insert(e.spell_id, t + d);
            }
            naive.push(PaperBatch {
                product: e.product_id,
                units: e.expected_yield * crafts as f64,
                spent: crafts * e.cost,
                deposits: e.expected_deposit_loss * crafts,
                ask: naive_book.list_price(e.product_id).unwrap_or(0),
            });
        }
        out.days.push(PaperDay {
            day: house.days[t] * DAY,
            app: paper_realised(house, t, &book.fees, &vendor, &app),
            naive: paper_realised(house, t, &naive_book.fees, &vendor, &naive),
            app_batches: app.len(),
            naive_batches: naive.len(),
        });
    }
    out
}

/// 95 % interval of the mean of `v`, resampling it (deterministic: the
/// same data gives the same interval).
pub fn resampled_mean(v: &[f64], resamples: usize) -> (f64, f64) {
    if v.is_empty() {
        return (0.0, 0.0);
    }
    let mut seed: u64 = 0x9e37_79b9_7f4a_7c15;
    let mut next = || {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 33) as usize) % v.len()
    };
    let mut means: Vec<f64> = (0..resamples.max(20)).map(|_| (0..v.len()).map(|_| v[next()]).sum::<f64>() / v.len() as f64).collect();
    means.sort_by(|a, b| a.total_cmp(b));
    let at = |q: f64| means[((q * means.len() as f64) as usize).min(means.len() - 1)];
    (at(0.025), at(0.975))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::recipe::Reagent;

    /// After a hotfix moved an item (on day 20 005, 9 October 2024 here),
    /// its usual price counts only its days from the day after, three at
    /// least, as the store's does under the regime rule.
    #[test]
    fn a_hotfix_starts_the_usual_price_again() {
        let mut h = DailyHouse::new(House::Alliance, (20_000..20_010).collect());
        h.prices.insert(1, (0..10).map(|d| Some((if d >= 6 { 50 } else { 100 }, 10))).collect());
        h.prices.insert(2, (0..10).map(|_| Some((70, 10))).collect());
        assert_eq!(h.usual(7).get(&1), Some(&100), "no calendar: the week as it is");
        let cal: crate::hotfix::HotfixCalendar = serde_json::from_str(
            r#"{"version":1,"hotfixes":[{"id":"x","date":"2024-10-09","regions":["eu"],"title":"t","source":"https://x","affects":[{"note":{"en":"a","it":"b"},"items":[{"id":1}]}]}]}"#,
        )
        .unwrap();
        h.regimes = crate::hotfix::Regimes::resolve(&cal, None, &[]);
        assert_eq!(h.usual(4).get(&1), Some(&100), "before the hotfix");
        assert_eq!(h.usual(5).get(&1), None, "its day: nothing counts yet");
        assert_eq!(h.usual(7).get(&1), None, "two days of the new level");
        assert_eq!(h.usual(8).get(&1), Some(&50));
        assert_eq!(h.usual(8).get(&2), Some(&70), "an item it did not move");
        assert_eq!(h.history(8).get(&1).map(Vec::len), Some(3));
    }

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

    /// Twenty days of a herb at `herb` and a potion made of two of them,
    /// whose market value day by day is `potion`.
    fn house(herb: Copper, potion: &[Copper]) -> DailyHouse {
        let mut h = DailyHouse::new(House::Alliance, (0..potion.len() as i64).map(|d| 20_000 + d).collect());
        h.prices.insert(1, potion.iter().map(|_| Some((herb, 100_000))).collect());
        h.prices.insert(2, potion.iter().map(|p| Some((*p, 50))).collect());
        h.sold_per_day.insert(1, 50_000.0);
        h.sold_per_day.insert(2, 2_000.0);
        h
    }

    #[test]
    fn a_rule_that_drops_batches_that_pay_does_not_pass() {
        // The potion usually sells for 6s, its two herbs cost 6s; from day
        // 8 it sells for 8s 80c and stays there. Today's price makes 50
        // of them on that day (2s 36c a craft); the expected sale counts
        // it half-way back (√(880 × 600) ≈ 727), where the batch earns
        // crumbs and is left out, until the week's usual price has caught
        // up (day 11). The batches it left out paid: it does not pass.
        let potion: Vec<Copper> = (0..20).map(|d| if d >= 8 { 880 } else { 600 }).collect();
        let h = house(300, &potion);
        let spec = DecisionSpec { budgets: vec![1_000_000], ..DecisionSpec::default() };
        let r = craft(&h, &[], &[recipe(10, 2, &[(1, 2)])], &spec);
        assert_eq!(r.decision_days, 13, "days 6 to 18: each has a day after");
        assert_eq!(r.first_day, Some((20_000 + 6) * DAY));
        let c = r.comparisons.iter().find(|c| c.reading == Reading::Market).unwrap();
        assert_eq!(c.days, 13);
        assert!(c.baseline.actions > c.candidate.actions, "{c:?}");
        // 50 potions at 836 net, less 50 × 600 of herbs, on each of the
        // three days only today's price made them.
        assert_eq!(c.baseline.realised - c.candidate.realised, 3 * (50 * 836 - 50 * 600));
        assert_eq!(c.better_days, 0);
        assert!(c.diff_per_day < 0.0 && c.diff_ci.0 < 0.0, "{c:?}");
        assert!(!c.passes() && !r.candidate_passes());
        assert_eq!((c.verdict(), r.verdict()), (Verdict::Loses, Verdict::Loses));
        // The level of the rule in use: all it expected, realised (the
        // price held), and more: it counts the price falling as its own
        // units go on sale (down 10 % at the cap), and here nothing fell.
        let ratio = r.ratio(SaleRule::TodayHeld, Reading::Market).unwrap();
        assert!((1.15..1.3).contains(&ratio), "{ratio}");
        assert!(!r.level_holds(SaleRule::TodayHeld), "over 1.0: not the level of a real market");
        // Never more than asked: the same here (the price did not fall).
        let asked = r.comparisons.iter().find(|c| c.reading == Reading::Asked).unwrap();
        assert_eq!(asked.baseline.realised, c.baseline.realised);
    }

    #[test]
    fn rules_that_make_the_same_batches_tie_and_pass() {
        // A jump within the ceiling that the expected sale still finds
        // worth making: the same batches, less expected by the candidate.
        let potion: Vec<Copper> = (0..20).map(|d| if d % 3 == 0 { 1_000 } else { 900 }).collect();
        let h = house(300, &potion);
        let spec = DecisionSpec { budgets: vec![1_000_000], readings: vec![Reading::Market], ..DecisionSpec::default() };
        let r = craft(&h, &[], &[recipe(10, 2, &[(1, 2)])], &spec);
        let c = &r.comparisons[0];
        assert_eq!(c.baseline.actions, c.candidate.actions);
        assert!(c.candidate.expected < c.baseline.expected, "{c:?}");
        assert_eq!(c.candidate.realised, c.baseline.realised);
        assert_eq!(c.diff_ci, (0.0, 0.0));
        assert!(c.passes() && r.candidate_passes());
        assert_eq!(r.verdict(), Verdict::Passes);
    }

    #[test]
    fn the_tables_come_from_the_history_and_the_rule_in_use_picks() {
        // A potion steady at 6s, then 8s 80c from day 8: every error before
        // the jump is nought; the plan picks it every day it pays (from the
        // jump on: two herbs cost 6s), scored the day after.
        let potion: Vec<Copper> = (0..20).map(|d| if d >= 8 { 880 } else { 600 }).collect();
        let h = house(300, &potion);
        let errors = price_errors(&h, 6);
        assert!(errors.iter().all(|e| e.t >= 6 && [1, 3, 7].contains(&e.h)));
        assert!(errors.iter().any(|e| e.h == 7) && errors.iter().filter(|e| e.h == 7).all(|e| e.t + 7 < 20), "a week ahead, within the history");
        // Two weeks ahead only when asked (a longer history), within it.
        let two = price_errors_at(&h, 0, &[crate::calibration::TWO_WEEK_HORIZON]);
        assert!(!two.is_empty() && two.iter().all(|e| e.h == 14 && e.t + 14 < 20), "{two:?}");
        assert!(errors.iter().filter(|e| e.t + e.h as usize <= 7).all(|e| e.r.abs() < 1e-9), "a flat price is no error");
        assert!(errors.iter().any(|e| e.r > 0.3), "the jump is");
        let (picks, pairs) = craft_picks(&h, &[], &[recipe(10, 2, &[(1, 2)])], &[1_000_000], 6);
        assert_eq!(picks.len(), 11, "days 8 to 18, one batch each");
        assert!(picks.iter().all(|p| p.day >= 8 && p.next == Some(880) && p.counted > 0 && p.units > 0.0 && p.cut_bps == 500));
        assert!(pairs.iter().any(|p| p.h == 1) && pairs.iter().all(|p| p.ratio.is_finite()));
    }

    #[test]
    fn the_allocation_test_compares_the_variants_day_by_day() {
        use crate::allocate::Risk;
        let potion: Vec<Copper> = (0..20).map(|d| if d % 3 == 0 { 1_000 } else { 900 }).collect();
        let h = house(300, &potion);
        let spec = AllocationSpec {
            budgets: vec![1_000_000],
            variants: vec![Variant::in_use(), Variant::liquidity(Risk::Bold, true), Variant::liquidity(Risk::Prudent, true)],
            pairs: vec![(0, 1), (1, 2)],
            ..AllocationSpec::default()
        };
        let r = allocation(&h, &[], &[recipe(10, 2, &[(1, 2)])], &spec);
        assert_eq!(r.decision_days, 13);
        assert_eq!(r.comparisons.len(), 2 * 2, "two pairs, one budget, two readings");
        // With the class's curve a tenth of a day's sales sells: the same
        // batches as the rule in use, which then ties and passes.
        let (_, c) = r.comparisons.iter().find(|(_, c)| c.reading == Reading::Market).unwrap();
        assert_eq!(c.a.actions, c.b.actions);
        assert_eq!(c.a.realised, c.b.realised);
        assert!(c.passes(), "{c:?}");
        assert_eq!(c.a.per_day.len(), 13);
        assert!(c.a.worst_fifth() <= c.a.per_day_mean());
    }

    #[test]
    fn the_interval_of_a_mean_holds_it() {
        let v: Vec<f64> = (0..30).map(|i| (i % 7) as f64 - 2.0).collect();
        let mean = v.iter().sum::<f64>() / 30.0;
        let (lo, hi) = resampled_mean(&v, 2_000);
        assert!(lo < mean && mean < hi, "{lo} {mean} {hi}");
        assert_eq!(resampled_mean(&[], 100), (0.0, 0.0));
        assert_eq!(resampled_mean(&[5.0; 10], 100), (5.0, 5.0));
    }

    #[test]
    fn trades_from_blackwater_are_scored_on_the_days_the_goods_take_to_sell() {
        // A gem at 1s at Blackwater; at the Alliance's house it usually
        // sells for 2s and every fourth day lists at 4s, then falls back.
        // On a 4s day today's price counts 3s (the ceiling), the expected
        // sale about 2s 55c: the same trade, less expected; scored on the
        // mean of the next three days.
        let days = 20;
        let mut black = DailyHouse::new(House::Neutral, (0..days as i64).map(|d| 20_000 + d).collect());
        black.prices.insert(7, (0..days).map(|_| Some((100, 2_000))).collect());
        black.sold_per_day.insert(7, 50.0);
        black.auctions.insert(7, 40);
        let mut ally = DailyHouse::new(House::Alliance, black.days.clone());
        ally.prices.insert(7, (0..days).map(|d| Some((if d % 4 == 0 { 400 } else { 200 }, 1_000))).collect());
        ally.sold_per_day.insert(7, 500.0);
        ally.auctions.insert(7, 40);
        let spec = DecisionSpec { budgets: vec![1_000_000], readings: vec![Reading::Market], ..DecisionSpec::default() };
        let r = carry(&[black, ally], &[], &spec);
        assert_eq!(r.kind, DecisionKind::Carry);
        assert_eq!(r.decision_days, 13);
        let c = &r.comparisons[0];
        assert!(c.label.starts_with("Blackwater -> alliance"), "{}", c.label);
        assert!(c.baseline.actions > 0, "{c:?}");
        assert!(c.candidate.expected < c.baseline.expected, "{c:?}");
        // The goods sold over the next days at 2s, or 2s 67c after a spike
        // day: every trade paid.
        assert_eq!(c.baseline.losses, 0);
        assert!(c.baseline.realised > 0);
    }
}
