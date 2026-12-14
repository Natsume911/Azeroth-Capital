//! Vendor flipping: auction listings that cost less than what a merchant
//! pays for the same units. Bought and sold to any merchant they earn the
//! difference at once, with no price history, no sales a day and no
//! forecast: profit = what the merchant pays − what the listing costs, in
//! whole copper, on the units the listing really has.
//!
//! The merchant's price of an item is the game client's (`sellPrice`,
//! read by the addon under a client build); an unknown price is never an
//! opportunity and never zero. A commodity's units are bought one by one,
//! the cheapest first (as the server sells them), so its listings are
//! grouped by unit price; an item's auction is bought whole.
//!
//! The same rules, the same order and the same arithmetic as the addon's
//! `Vendor.lua` (`V.Opportunities`, `V.Optimize`): the cases both sides
//! must answer alike are `fixtures/parity.lua`'s `vendor_flip`. Where the
//! addon compares products of two amounts or a share of one (in Lua's
//! doubles), this does the same in `f64`, so both sides agree even past
//! 2^53.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use crate::{Copper, ItemId, Timestamp};

/// Purchases the capital search weighs one by one.
pub const MAX_LOTS: usize = 400;
/// Steps the exact capital search may take before it settles for the best
/// found.
pub const NODES: u32 = 20_000;

/// One auction listing: `buyout` is what the whole listing costs.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Listing {
    pub item_id: ItemId,
    /// `""` for the plain item, else the variant's key (`b:<bonus ids>`,
    /// `s:<suffix>`), as the addon's `ns.VariantFromLink`.
    pub variant: String,
    pub units: u64,
    pub buyout: Copper,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    /// Bought by the unit, the cheapest first.
    Commodity,
    /// Each auction bought whole.
    Item,
}

/// A commodity's price level, or one auction of an item.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Lot {
    /// What one unit costs (an auction: its buyout over its units, rounded
    /// down, for display).
    pub unit: Copper,
    pub units: u64,
    pub cost: Copper,
    pub profit: Copper,
    pub auctions: u32,
    /// The first listing's place in the input (ties).
    pub order: usize,
}

/// The listings of one item (and variant) under the merchant's price.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Opportunity {
    pub item_id: ItemId,
    pub variant: String,
    pub kind: Kind,
    /// What a merchant pays for one unit.
    pub vendor_unit: Copper,
    /// Cheapest first.
    pub lots: Vec<Lot>,
    pub units: u64,
    pub cost: Copper,
    pub revenue: Copper,
    pub profit: Copper,
    /// Profit over cost, in basis points (10 000 = 100 %), rounded down.
    pub roi_bps: i64,
    /// The cheapest unit price.
    pub cheapest: Copper,
}

/// Return on capital in basis points, rounded down (0 without a cost).
pub fn roi_bps(profit: Copper, cost: Copper) -> i64 {
    if cost <= 0 {
        return 0;
    }
    ((profit as f64) * 10_000.0 / (cost as f64)).floor() as i64
}

fn ceil_div(a: i64, b: i64) -> i64 {
    (a + b - 1).div_euclid(b)
}

/// The opportunities among `listings` (in the order read). `price(item,
/// variant)`: what a merchant pays for one unit, `None` when unknown (or
/// when no merchant buys it). `commodity(item, variant)`: whether its units
/// are bought one by one. The most profitable first (then by item, then by
/// variant).
pub fn opportunities(listings: &[Listing], price: impl Fn(ItemId, &str) -> Option<Copper>, commodity: impl Fn(ItemId, &str) -> bool) -> Vec<Opportunity> {
    let mut groups: Vec<Opportunity> = Vec::new();
    let mut by_key: HashMap<(ItemId, String), usize> = HashMap::new();
    let mut levels: Vec<HashMap<Copper, usize>> = Vec::new();
    for (o, l) in listings.iter().enumerate() {
        if l.units == 0 || l.buyout <= 0 {
            continue;
        }
        let Some(vs) = price(l.item_id, &l.variant).filter(|v| *v > 0) else { continue };
        let n = l.units as i64;
        if (vs as f64) * (n as f64) <= l.buyout as f64 {
            continue;
        }
        let gi = *by_key.entry((l.item_id, l.variant.clone())).or_insert_with(|| {
            groups.push(Opportunity {
                item_id: l.item_id,
                variant: l.variant.clone(),
                kind: if commodity(l.item_id, &l.variant) { Kind::Commodity } else { Kind::Item },
                vendor_unit: vs,
                lots: Vec::new(),
                units: 0,
                cost: 0,
                revenue: 0,
                profit: 0,
                roi_bps: 0,
                cheapest: 0,
            });
            levels.push(HashMap::new());
            groups.len() - 1
        });
        let g = &mut groups[gi];
        match g.kind {
            Kind::Commodity => {
                let unit = ceil_div(l.buyout, n);
                if unit < vs {
                    let li = *levels[gi].entry(unit).or_insert_with(|| {
                        g.lots.push(Lot { unit, units: 0, cost: 0, profit: 0, auctions: 0, order: o });
                        g.lots.len() - 1
                    });
                    let lot = &mut g.lots[li];
                    lot.units += l.units;
                    lot.auctions += 1;
                    lot.cost = lot.units as i64 * unit;
                    lot.profit = lot.units as i64 * (vs - unit);
                }
            }
            Kind::Item => g.lots.push(Lot { unit: l.buyout.div_euclid(n), units: l.units, cost: l.buyout, profit: vs * n - l.buyout, auctions: 1, order: o }),
        }
    }
    let mut out: Vec<Opportunity> = groups
        .into_iter()
        .filter(|g| !g.lots.is_empty())
        .map(|mut g| {
            g.lots.sort_by(|x, y| x.unit.cmp(&y.unit).then(x.cost.cmp(&y.cost)).then(x.order.cmp(&y.order)));
            g.units = g.lots.iter().map(|l| l.units).sum();
            g.cost = g.lots.iter().map(|l| l.cost).sum();
            g.profit = g.lots.iter().map(|l| l.profit).sum();
            g.revenue = g.cost + g.profit;
            g.roi_bps = roi_bps(g.profit, g.cost);
            g.cheapest = g.lots[0].unit;
            g
        })
        .collect();
    out.sort_by(|x, y| y.profit.cmp(&x.profit).then(x.item_id.cmp(&y.item_id)).then(x.variant.as_bytes().cmp(y.variant.as_bytes())));
    out
}

/// What the plan buys of one opportunity.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Pick {
    pub units: u64,
    pub cost: Copper,
    pub profit: Copper,
    /// Units of each lot (its index in the opportunity's `lots`).
    pub lot_units: BTreeMap<usize, u64>,
}

/// The purchases the gold pays for.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Plan {
    /// By the opportunity's index.
    pub picks: BTreeMap<usize, Pick>,
    pub units: u64,
    pub cost: Copper,
    pub profit: Copper,
    /// The most the gold can earn (the search finished, nothing set
    /// aside for the bags).
    pub optimal: bool,
    /// Everything fits.
    pub all: bool,
    pub budget: Copper,
    pub slots: Option<u64>,
}

#[derive(Clone, Copy, Debug)]
struct SearchLot {
    group: usize,
    lot: usize,
    units: u64,
    cost: i64,
    profit: i64,
    x: usize,
}

/// Whether `a` earns more per copper than `b` (compared in `f64`, as the
/// addon does), then the cheaper, then the first.
fn denser(a: &SearchLot, b: &SearchLot) -> std::cmp::Ordering {
    let l = (a.profit as f64) * (b.cost as f64);
    let r = (b.profit as f64) * (a.cost as f64);
    if l != r {
        return if l > r { std::cmp::Ordering::Less } else { std::cmp::Ordering::Greater };
    }
    a.cost.cmp(&b.cost).then(a.x.cmp(&b.x))
}

fn by_profit(a: &SearchLot, b: &SearchLot) -> std::cmp::Ordering {
    b.profit.cmp(&a.profit).then(a.cost.cmp(&b.cost)).then(a.x.cmp(&b.x))
}

struct Search<'a> {
    s: &'a [SearchLot],
    c: Vec<i64>,
    p: Vec<i64>,
    budget: i64,
    limit: u32,
    nodes: u32,
    stopped: bool,
    best_p: i64,
    best: Vec<bool>,
    take: Vec<bool>,
}

impl Search<'_> {
    /// The most lots `j..` (0-based) can add within `cap`: whole lots in
    /// order, then a share of the next.
    fn bound(&self, j: usize, cap: i64) -> f64 {
        let n = self.s.len();
        // Positions in the prefix sums: lots j.. are c[j+1]..; lo counts
        // the lots taken whole, as an index of the prefix.
        let (mut lo, mut hi) = (j, n);
        while lo < hi {
            let mid = (lo + hi).div_ceil(2);
            if self.c[mid] - self.c[j] <= cap {
                lo = mid;
            } else {
                hi = mid - 1;
            }
        }
        let mut b = (self.p[lo] - self.p[j]) as f64;
        if lo < n {
            let left = cap - (self.c[lo] - self.c[j]);
            b += (self.s[lo].profit as f64) * (left as f64) / (self.s[lo].cost as f64);
        }
        b
    }

    fn go(&mut self, j: usize, c: i64, p: i64) {
        self.nodes += 1;
        if self.nodes > self.limit {
            self.stopped = true;
            return;
        }
        if p > self.best_p {
            self.best_p = p;
            self.best = vec![false; self.s.len()];
            self.best[..j].copy_from_slice(&self.take[..j]);
        }
        if j >= self.s.len() {
            return;
        }
        if (p as f64) + self.bound(j, self.budget - c) < (self.best_p as f64) + 0.5 {
            return;
        }
        if c + self.s[j].cost <= self.budget {
            self.take[j] = true;
            self.go(j + 1, c + self.s[j].cost, p + self.s[j].profit);
            self.take[j] = false;
            if self.stopped {
                return;
            }
        }
        self.go(j + 1, c, p);
    }
}

/// The purchases among `groups` ([`opportunities`]) that earn the most
/// within `budget`. Everything, when it fits; otherwise an exact search
/// (branch and bound over the lots, a commodity level split in 1, 2, 4…
/// units) that stops after `limit` steps ([`NODES`] by default):
/// [`Plan::optimal`] says whether it finished. `slots`: the free bag slots
/// the purchases must fit in (`None`: no limit; auction purchases arrive by
/// mail), `stack(item)` an item's stack size.
pub fn optimize(groups: &[Opportunity], budget: Copper, slots: Option<u64>, stack: impl Fn(ItemId) -> u64, limit: Option<u32>) -> Plan {
    let budget = budget.max(0);
    let limit = limit.unwrap_or(NODES);
    let mut lots: Vec<SearchLot> = Vec::new();
    for (gi, g) in groups.iter().enumerate() {
        for (li, lot) in g.lots.iter().enumerate() {
            match g.kind {
                Kind::Commodity => {
                    let (mut left, mut size) = (lot.units, 1u64);
                    while left > 0 {
                        let s = size.min(left);
                        lots.push(SearchLot { group: gi, lot: li, units: s, cost: s as i64 * lot.unit, profit: s as i64 * (g.vendor_unit - lot.unit), x: 0 });
                        left -= s;
                        size *= 2;
                    }
                }
                Kind::Item => lots.push(SearchLot { group: gi, lot: li, units: lot.units, cost: lot.cost, profit: lot.profit, x: 0 }),
            }
        }
    }
    for (x, lot) in lots.iter_mut().enumerate() {
        lot.x = x;
    }
    let total: i64 = lots.iter().map(|l| l.cost).sum();
    let mut chosen = vec![false; lots.len()];
    let (mut optimal, mut all) = (true, false);
    if total <= budget {
        all = true;
        chosen.iter_mut().for_each(|c| *c = true);
    } else if budget > 0 && !lots.is_empty() {
        let (pool, mut rest): (Vec<SearchLot>, Vec<SearchLot>) = if lots.len() > MAX_LOTS {
            optimal = false;
            let mut order = lots.clone();
            order.sort_by(by_profit);
            let keep: std::collections::HashSet<usize> = order.iter().take(MAX_LOTS).map(|l| l.x).collect();
            lots.iter().partition(|l| keep.contains(&l.x))
        } else {
            (lots.clone(), Vec::new())
        };
        let mut s = pool;
        s.sort_by(denser);
        let n = s.len();
        let mut c = vec![0i64; n + 1];
        let mut p = vec![0i64; n + 1];
        for j in 0..n {
            c[j + 1] = c[j] + s[j].cost;
            p[j + 1] = p[j] + s[j].profit;
        }
        // First answer: the densest lots that fit.
        let (mut best_p, mut best, mut cost) = (0i64, vec![false; n], 0i64);
        for j in 0..n {
            if cost + s[j].cost <= budget {
                cost += s[j].cost;
                best_p += s[j].profit;
                best[j] = true;
            }
        }
        let mut search = Search { s: &s, c, p, budget, limit, nodes: 0, stopped: false, best_p, best, take: vec![false; n] };
        search.go(0, 0, 0);
        if search.stopped {
            optimal = false;
        }
        let mut cost = 0i64;
        for (j, lot) in s.iter().enumerate() {
            if search.best[j] {
                chosen[lot.x] = true;
                cost += lot.cost;
            }
        }
        // The lots left out of the search, the most profitable first,
        // where the gold left pays for them.
        rest.sort_by(by_profit);
        for lot in rest {
            if cost + lot.cost <= budget {
                chosen[lot.x] = true;
                cost += lot.cost;
            }
        }
    }
    let mut picks: BTreeMap<usize, Pick> = BTreeMap::new();
    for lot in lots.iter().filter(|l| chosen[l.x]) {
        let pk = picks.entry(lot.group).or_default();
        pk.units += lot.units;
        *pk.lot_units.entry(lot.lot).or_insert(0) += lot.units;
    }
    for (gi, pk) in picks.iter_mut() {
        settle(&groups[*gi], pk);
    }
    // The bags: what does not fit goes, the least profit per slot first.
    if let Some(slots) = slots {
        let slots_of = |gi: usize, units: u64| -> u64 { units.div_ceil(stack(groups[gi].item_id).max(1)) };
        struct Drop {
            group: usize,
            slots: u64,
            profit: i64,
            lot: usize, // 0: the whole commodity; an item's lot index + 1
        }
        let mut used = 0u64;
        let mut drops: Vec<Drop> = Vec::new();
        for (gi, pk) in &picks {
            if groups[*gi].kind == Kind::Commodity {
                let sl = slots_of(*gi, pk.units);
                used += sl;
                drops.push(Drop { group: *gi, slots: sl, profit: pk.profit, lot: 0 });
            } else {
                for li in pk.lot_units.keys() {
                    let lot = &groups[*gi].lots[*li];
                    let sl = slots_of(*gi, lot.units);
                    used += sl;
                    drops.push(Drop { group: *gi, slots: sl, profit: lot.profit, lot: li + 1 });
                }
            }
        }
        if used > slots {
            optimal = false;
            all = false;
            drops.sort_by(|a, b| {
                let l = (a.profit as f64) * (b.slots as f64);
                let r = (b.profit as f64) * (a.slots as f64);
                if l != r {
                    return if l < r { std::cmp::Ordering::Less } else { std::cmp::Ordering::Greater };
                }
                a.group.cmp(&b.group).then(a.lot.cmp(&b.lot))
            });
            for d in drops {
                if used <= slots {
                    break;
                }
                if d.lot == 0 {
                    picks.remove(&d.group);
                } else if let Some(pk) = picks.get_mut(&d.group) {
                    let li = d.lot - 1;
                    pk.lot_units.remove(&li);
                    pk.units -= groups[d.group].lots[li].units;
                    if pk.units == 0 {
                        picks.remove(&d.group);
                    } else {
                        settle(&groups[d.group], pk);
                    }
                }
                used -= d.slots;
            }
        }
    }
    let mut plan = Plan { optimal, all, budget, slots, ..Plan::default() };
    for pk in picks.values() {
        plan.units += pk.units;
        plan.cost += pk.cost;
        plan.profit += pk.profit;
    }
    plan.picks = picks;
    plan
}

/// A pick's cost and profit: an item's chosen auctions; a commodity's
/// units the cheapest first.
fn settle(g: &Opportunity, pk: &mut Pick) {
    pk.cost = 0;
    pk.profit = 0;
    match g.kind {
        Kind::Commodity => {
            let mut left = pk.units;
            let mut units = BTreeMap::new();
            for (li, lot) in g.lots.iter().enumerate() {
                if left == 0 {
                    break;
                }
                let take = left.min(lot.units);
                units.insert(li, take);
                pk.cost += take as i64 * lot.unit;
                pk.profit += take as i64 * (g.vendor_unit - lot.unit);
                left -= take;
            }
            pk.lot_units = units;
        }
        Kind::Item => {
            for li in pk.lot_units.keys() {
                pk.cost += g.lots[*li].cost;
                pk.profit += g.lots[*li].profit;
            }
        }
    }
}

// ----------------------------------------------------------------- record

/// What happened to an opportunity, as the addon records it (`flips.log`).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EventKind {
    /// Found by a scan (`d`).
    Found,
    /// Gone at a later scan, or withdrawn when checked (`x`).
    Withdrawn,
    /// Bought at the auction house to sell to a merchant (`b`).
    Bought,
    /// Sold to a merchant (`s`).
    Sold,
}

impl EventKind {
    pub fn from_code(c: &str) -> Option<Self> {
        match c {
            "d" => Some(Self::Found),
            "x" => Some(Self::Withdrawn),
            "b" => Some(Self::Bought),
            "s" => Some(Self::Sold),
            _ => None,
        }
    }

    pub fn code(self) -> &'static str {
        match self {
            Self::Found => "d",
            Self::Withdrawn => "x",
            Self::Bought => "b",
            Self::Sold => "s",
        }
    }
}

/// One line of the record. `cost` and `profit` are what the line was
/// worth when it happened: for a find, a withdrawal or a purchase the
/// profit a merchant would pay over the cost (theoretical); for a sale the
/// money received (`revenue`) over the units' cost (realised).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FlipEvent {
    pub at: Timestamp,
    pub character_id: Option<String>,
    pub kind: EventKind,
    pub item_id: ItemId,
    pub variant: String,
    pub units: u64,
    pub cost: Copper,
    pub profit: Copper,
    pub revenue: Option<Copper>,
    /// When the opportunity was found (a purchase, a withdrawal).
    pub found_at: Option<Timestamp>,
    pub market: Option<String>,
    /// Why it was withdrawn: `gone` (not there at the next scan),
    /// `changed` (no longer under the price when checked), `none` (no
    /// merchant buys it).
    pub why: Option<String>,
}

/// The record in numbers. Theoretical: what the purchases were to earn
/// when bought. Realised: only what a merchant paid.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FlipStats {
    pub found: u32,
    pub withdrawn: u32,
    /// What the withdrawn ones would have earned (not exploited).
    pub missed_profit: Copper,
    pub bought: u32,
    pub units_bought: u64,
    pub invested: Copper,
    pub expected_profit: Copper,
    pub units_sold: u64,
    pub revenue: Copper,
    /// The sold units' cost.
    pub sold_cost: Copper,
    pub realised_profit: Copper,
    /// Realised profit over the sold units' cost, basis points.
    pub realised_roi_bps: i64,
    /// Bought and not sold yet.
    pub units_held: u64,
    /// Seconds from finding to buying, the median (purchases that say
    /// when their opportunity was found).
    pub median_secs_to_buy: Option<i64>,
}

pub fn stats(events: &[FlipEvent]) -> FlipStats {
    let mut s = FlipStats::default();
    let mut waits: Vec<i64> = Vec::new();
    for e in events {
        match e.kind {
            EventKind::Found => s.found += 1,
            EventKind::Withdrawn => {
                s.withdrawn += 1;
                s.missed_profit += e.profit.max(0);
            }
            EventKind::Bought => {
                s.bought += 1;
                s.units_bought += e.units;
                s.invested += e.cost;
                s.expected_profit += e.profit;
                if let Some(d) = e.found_at.filter(|d| *d > 0 && *d <= e.at) {
                    waits.push(e.at - d);
                }
            }
            EventKind::Sold => {
                s.units_sold += e.units;
                s.revenue += e.revenue.unwrap_or(0);
                s.sold_cost += e.cost;
                s.realised_profit += e.profit;
            }
        }
    }
    s.realised_roi_bps = roi_bps(s.realised_profit, s.sold_cost);
    s.units_held = s.units_bought.saturating_sub(s.units_sold);
    waits.sort_unstable();
    if !waits.is_empty() {
        let n = waits.len();
        s.median_secs_to_buy = Some(if n % 2 == 1 { waits[n / 2] } else { (waits[n / 2 - 1] + waits[n / 2]) / 2 });
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;

    fn l(item_id: ItemId, units: u64, buyout: Copper) -> Listing {
        Listing { item_id, variant: String::new(), units, buyout }
    }

    #[test]
    fn under_at_and_over_the_merchant_price() {
        let g = opportunities(&[l(1, 10, 900), l(1, 5, 500), l(1, 3, 330), l(2, 1, 999), l(2, 1, 1000)], |i, _| [None, Some(100), Some(1000)].get(i as usize).copied().flatten(), |i, _| i == 1);
        assert_eq!(g.len(), 2);
        assert_eq!((g[0].item_id, g[0].kind, g[0].units, g[0].profit), (1, Kind::Commodity, 10, 100));
        assert_eq!((g[1].item_id, g[1].kind, g[1].profit, g[1].roi_bps), (2, Kind::Item, 1, 10));
        assert!(opportunities(&[l(3, 1, 1)], |_, _| None, |_, _| false).is_empty(), "an unknown price is no opportunity");
        assert!(opportunities(&[l(3, 1, 1)], |_, _| Some(0), |_, _| false).is_empty(), "no merchant buys it");
    }

    #[test]
    fn the_most_profit_not_the_best_return() {
        let g = opportunities(&[l(10, 1, 60), l(11, 1, 50), l(12, 1, 50)], |i, _| Some(if i == 10 { 90 } else { 74 }), |_, _| false);
        let p = optimize(&g, 100, None, |_| 1, None);
        assert_eq!((p.profit, p.cost, p.optimal), (48, 100, true));
        assert!(!p.picks.contains_key(&0), "the best return alone would earn 30");
    }

    #[test]
    fn a_commodity_the_cheapest_units_first() {
        let g = opportunities(&[l(20, 5, 30), l(20, 10, 80)], |_, _| Some(10), |_, _| true);
        let p = optimize(&g, 50, None, |_| 20, None);
        assert_eq!((p.units, p.cost, p.profit), (7, 46, 24));
        assert_eq!(p.picks[&0].lot_units, BTreeMap::from([(0, 5), (1, 2)]));
    }

    #[test]
    fn the_record_in_numbers() {
        let e = |kind, at, units, cost, profit, revenue: Option<i64>, found_at| FlipEvent {
            at,
            character_id: None,
            kind,
            item_id: 1,
            variant: String::new(),
            units,
            cost,
            profit,
            revenue,
            found_at,
            market: None,
            why: None,
        };
        let s = stats(&[
            e(EventKind::Found, 100, 20, 80, 20, None, None),
            e(EventKind::Bought, 160, 20, 80, 20, None, Some(100)),
            e(EventKind::Bought, 400, 1, 900, 112, None, Some(100)),
            e(EventKind::Withdrawn, 500, 3, 27, 3, None, Some(100)),
            e(EventKind::Sold, 900, 15, 60, 15, Some(75), None),
        ]);
        assert_eq!((s.found, s.bought, s.invested, s.expected_profit), (1, 2, 980, 132));
        assert_eq!((s.units_sold, s.revenue, s.realised_profit, s.realised_roi_bps, s.units_held), (15, 75, 15, 2500, 6));
        assert_eq!((s.withdrawn, s.missed_profit, s.median_secs_to_buy), (1, 3, Some(180)));
    }
}
