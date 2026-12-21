//! Partial pooling: an item with little data borrows from the items like
//! it.
//!
//! The houses opened on 4 November 2026: most items have a few weeks of
//! prices at most, many a few days, and a figure measured on a few days is
//! mostly noise. Each estimate is drawn toward its group's by how little
//! it rests on, in three levels: the item at its house, its category there
//! (the game's class and subclass, [`category`]), the same category over
//! every house of the same region and ruleset.
//!
//! **Normal estimates** (a log of a spread, a log price): `y` the item's
//! own estimate, `v` its sampling variance (how far it may be off by
//! chance alone, from how much data it rests on), `μ` the group's mean,
//! `τ²` how much the items of the group truly differ:
//!
//! ```text
//! pooled = B · μ + (1 − B) · y        B = v / (v + τ²)
//! ```
//!
//! With much data (`v` small) the item keeps its own; with none (`v`
//! infinite) it takes the group's. `μ` and `τ²` are the group's own
//! (empirical Bayes, the James–Stein estimator's family), worked out by
//! the method of moments of DerSimonian and Laird ([`fit`]):
//!
//! ```text
//! w = 1 / v,  ȳ = Σ w y / Σ w,  Q = Σ w (y − ȳ)²
//! τ² = max(0, (Q − (k − 1)) / (Σ w − Σ w² / Σ w))
//! μ = Σ y / (v + τ²) / Σ 1 / (v + τ²),   its variance 1 / Σ 1 / (v + τ²)
//! ```
//!
//! The category's mean at a house is drawn the same way toward the
//! category's over the region's houses, and a category with fewer than
//! [`MIN_GROUP`] items at a house takes the `τ²` of its items over every
//! house; one with fewer than that anywhere, the house's items all
//! together ([`Hierarchy`]).
//!
//! **Rates** (units sold a day): counts over days observed, drawn toward
//! the group's rate as if the group's rate had been seen for `n0` days
//! (the gamma–Poisson model, [`RatePrior`]):
//!
//! ```text
//! pooled = (units + n0 · m) / (days + n0)
//! m = the group's mean rate,  n0 = m / V,  V = var(rates) − mean(m / days)
//! ```
//!
//! `V` is how much the items' true rates differ, the spread of their
//! observed rates less what chance alone adds to it (method of moments).
//!
//! Where each is used, and the walk-forward check that let it in, is said
//! there: the forecast's spread ([`crate::forecast::Forecast::pooled`],
//! [`crate::backtest::pool`]).

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use crate::ItemId;

/// Items a group needs for its own `τ²`: fewer, and the level above gives
/// it. A convention: with fewer, the spread of a handful of values says
/// little about how much items differ.
pub const MIN_GROUP: usize = 5;

/// The category of an item for the pooling: its class and subclass (`Trade
/// Goods/Herb`), its class alone when no subclass is known, `other` when
/// neither is.
pub fn category(class: Option<&str>, subclass: Option<&str>) -> String {
    match (class.filter(|c| !c.is_empty()), subclass.filter(|s| !s.is_empty())) {
        (Some(c), Some(s)) => format!("{c}/{s}"),
        (Some(c), None) => c.to_string(),
        _ => OTHER.to_string(),
    }
}

/// The category of items whose class is not known.
pub const OTHER: &str = "other";
/// Every item of a house together: the level a category too small falls
/// back to.
pub const ALL: &str = "*";

/// A group's fit: its mean, the variance of that mean, how much its items
/// truly differ (`tau2`) and how many there are.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Group {
    pub mean: f64,
    pub var_of_mean: f64,
    pub tau2: f64,
    pub items: usize,
}

/// The DerSimonian–Laird fit of the estimates `(y, v)` ([module
/// docs](self)). Estimates with a variance that is not positive and
/// finite are left out; `None` with none left.
pub fn fit(est: &[(f64, f64)]) -> Option<Group> {
    let est: Vec<(f64, f64)> = est.iter().copied().filter(|(y, v)| y.is_finite() && v.is_finite() && *v > 0.0).collect();
    let k = est.len();
    if k == 0 {
        return None;
    }
    let sw: f64 = est.iter().map(|(_, v)| 1.0 / v).sum();
    let sw2: f64 = est.iter().map(|(_, v)| 1.0 / (v * v)).sum();
    let ybar = est.iter().map(|(y, v)| y / v).sum::<f64>() / sw;
    let q: f64 = est.iter().map(|(y, v)| (y - ybar).powi(2) / v).sum();
    let denom = sw - sw2 / sw;
    let tau2 = if k > 1 && denom > 0.0 { ((q - (k as f64 - 1.0)) / denom).max(0.0) } else { 0.0 };
    let w: f64 = est.iter().map(|(_, v)| 1.0 / (v + tau2)).sum();
    let mean = est.iter().map(|(y, v)| y / (v + tau2)).sum::<f64>() / w;
    Some(Group { mean, var_of_mean: 1.0 / w, tau2, items: k })
}

/// The item's own estimate `y` (sampling variance `v`) drawn toward the
/// group's mean `prior` by `B = v / (v + τ²)`. No own data (`v` not
/// finite): the prior. Items that do not differ (`τ²` 0): the prior.
pub fn shrink(y: f64, v: f64, prior: f64, tau2: f64) -> f64 {
    if !y.is_finite() || !v.is_finite() {
        return prior;
    }
    let v = v.max(0.0);
    let tau2 = tau2.max(0.0);
    if v + tau2 <= 0.0 {
        return y;
    }
    let b = v / (v + tau2);
    b * prior + (1.0 - b) * y
}

/// The share of the pooled estimate that is the group's: `v / (v + τ²)`.
pub fn group_weight(v: f64, tau2: f64) -> f64 {
    if !v.is_finite() {
        return 1.0;
    }
    let (v, tau2) = (v.max(0.0), tau2.max(0.0));
    if v + tau2 <= 0.0 {
        0.0
    } else {
        v / (v + tau2)
    }
}

/// One item's estimate for [`Hierarchy::fit`].
#[derive(Clone, Debug, PartialEq)]
pub struct Row {
    pub house: String,
    pub category: String,
    pub item: ItemId,
    pub y: f64,
    pub v: f64,
}

/// What an item's estimate is drawn toward: the mean of its category at its
/// house (itself drawn toward the category's over the region's houses) and
/// how much the category's items differ.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Prior {
    pub mean: f64,
    pub tau2: f64,
    /// Items the category's own fit rests on at the house.
    pub items: usize,
}

/// The three levels of a set of houses of one region and ruleset ([module
/// docs](self)).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Hierarchy {
    /// Per house and category (with [`ALL`] for every item of the house).
    pub priors: BTreeMap<(String, String), Prior>,
}

impl Hierarchy {
    /// Fits the levels on the items' own estimates.
    pub fn fit(rows: &[Row]) -> Hierarchy {
        let mut by_hc: BTreeMap<(String, String), Vec<(f64, f64)>> = BTreeMap::new();
        let mut by_c: BTreeMap<String, Vec<(f64, f64)>> = BTreeMap::new();
        let mut by_h: BTreeMap<String, Vec<(f64, f64)>> = BTreeMap::new();
        for r in rows.iter().filter(|r| r.y.is_finite() && r.v.is_finite() && r.v > 0.0) {
            by_hc.entry((r.house.clone(), r.category.clone())).or_default().push((r.y, r.v));
            by_c.entry(r.category.clone()).or_default().push((r.y, r.v));
            by_h.entry(r.house.clone()).or_default().push((r.y, r.v));
        }
        // Every item of each house, and of every house: the level a
        // category too small falls back to.
        let house_all: BTreeMap<String, Group> = by_h.iter().filter_map(|(h, e)| Some((h.clone(), fit(e)?))).collect();
        // A category over every house (its items all together, for its
        // `τ²` where a house has too few) and its houses' means (for the
        // mean a house's is drawn toward).
        let cat_items: BTreeMap<String, Group> = by_c.iter().filter_map(|(c, e)| Some((c.clone(), fit(e)?))).collect();
        let mut cat_means: BTreeMap<String, Vec<(f64, f64)>> = BTreeMap::new();
        let mut fits: BTreeMap<(String, String), Group> = BTreeMap::new();
        for ((h, c), e) in &by_hc {
            if let Some(g) = fit(e) {
                if g.items >= MIN_GROUP {
                    cat_means.entry(c.clone()).or_default().push((g.mean, g.var_of_mean));
                }
                fits.insert((h.clone(), c.clone()), g);
            }
        }
        let cat_houses: BTreeMap<String, Group> = cat_means.iter().filter_map(|(c, e)| Some((c.clone(), fit(e)?))).collect();
        let mut priors = BTreeMap::new();
        for ((h, c), g) in fits {
            let cat = cat_items.get(&c);
            let prior = match (g.items >= MIN_GROUP, cat) {
                // The house's own category, its mean drawn toward the
                // category's over the houses.
                (true, _) => {
                    let mean = match cat_houses.get(&c) {
                        Some(top) if top.items >= 2 => shrink(g.mean, g.var_of_mean, top.mean, top.tau2),
                        _ => g.mean,
                    };
                    Prior { mean, tau2: g.tau2, items: g.items }
                }
                // Too few here: the category over every house, when it has
                // the items.
                (false, Some(top)) if top.items >= MIN_GROUP => Prior { mean: top.mean, tau2: top.tau2, items: g.items },
                // Too few anywhere: the house's items all together.
                _ => match house_all.get(&h) {
                    Some(all) => Prior { mean: all.mean, tau2: all.tau2, items: g.items },
                    None => Prior { mean: g.mean, tau2: g.tau2, items: g.items },
                },
            };
            priors.insert((h, c), prior);
        }
        for (h, g) in house_all {
            priors.insert((h, ALL.to_string()), Prior { mean: g.mean, tau2: g.tau2, items: g.items });
        }
        Hierarchy { priors }
    }

    /// The prior of a category at a house: its own, else every item of the
    /// house.
    pub fn prior(&self, house: &str, category: &str) -> Option<Prior> {
        self.priors.get(&(house.to_string(), category.to_string())).or_else(|| self.priors.get(&(house.to_string(), ALL.to_string()))).copied()
    }

    /// An item's estimate drawn toward its category's ([`shrink`]); its own
    /// when there is no prior.
    pub fn pooled(&self, house: &str, category: &str, y: f64, v: f64) -> f64 {
        match self.prior(house, category) {
            Some(p) => shrink(y, v, p.mean, p.tau2),
            None => y,
        }
    }
}

/// The sampling variance of the log of a variance measured on `df`
/// degrees of freedom: `2 / df` (normal errors; the delta method), at most
/// 2 (one degree).
pub fn log_var_variance(df: f64) -> f64 {
    if df.is_finite() && df >= 1.0 {
        2.0 / df
    } else {
        2.0
    }
}

// ------------------------------------------------------------------ rates

/// The group a rate is drawn toward: its mean rate `m` (units a day) and
/// its weight in days of the item's own observation (`n0`).
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct RatePrior {
    pub mean: f64,
    pub n0: f64,
    pub items: usize,
}

/// Items a group of rates needs (the convention of [`MIN_GROUP`]).
pub const MIN_RATES: usize = MIN_GROUP;
/// The most days of an item's own a group's rate may weigh: a group whose
/// rates hardly differ would otherwise outweigh any item's own weeks.
pub const MAX_N0_DAYS: f64 = 30.0;

impl RatePrior {
    /// The gamma–Poisson fit of the rates `(units, days)` of a group by the
    /// method of moments ([module docs](self)): `None` under
    /// [`MIN_RATES`] items, or with no sale at all.
    pub fn fit(rates: &[(f64, f64)]) -> Option<RatePrior> {
        let r: Vec<(f64, f64)> = rates.iter().copied().filter(|(u, d)| u.is_finite() && *u >= 0.0 && d.is_finite() && *d > 0.0).collect();
        let k = r.len();
        if k < MIN_RATES {
            return None;
        }
        // The mean rate, each item by its days (the pooled rate).
        let units: f64 = r.iter().map(|(u, _)| u).sum();
        let days: f64 = r.iter().map(|(_, d)| d).sum();
        let m = units / days;
        if m <= 0.0 {
            return None;
        }
        let raw: Vec<f64> = r.iter().map(|(u, d)| u / d).collect();
        let mean_raw = raw.iter().sum::<f64>() / k as f64;
        let var_raw = raw.iter().map(|x| (x - mean_raw).powi(2)).sum::<f64>() / (k as f64 - 1.0);
        let chance = r.iter().map(|(_, d)| m / d).sum::<f64>() / k as f64;
        let between = var_raw - chance;
        let n0 = if between > 0.0 { (m / between).min(MAX_N0_DAYS) } else { MAX_N0_DAYS };
        Some(RatePrior { mean: m, n0, items: k })
    }

    /// An item's rate from `units` over `days`, drawn toward the group's.
    pub fn pooled(&self, units: f64, days: f64) -> f64 {
        let (u, d) = (units.max(0.0), days.max(0.0));
        (u + self.n0 * self.mean) / (d + self.n0)
    }
}

/// Rate priors by category, with every item together where a category has
/// too few ([`RatePrior::fit`]).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct RatePriors {
    pub by_category: HashMap<String, RatePrior>,
    pub all: Option<RatePrior>,
}

impl RatePriors {
    /// From each item's category, units and days observed.
    pub fn fit(rows: &[(String, f64, f64)]) -> RatePriors {
        let mut by: HashMap<String, Vec<(f64, f64)>> = HashMap::new();
        for (c, u, d) in rows {
            by.entry(c.clone()).or_default().push((*u, *d));
        }
        let all: Vec<(f64, f64)> = rows.iter().map(|(_, u, d)| (*u, *d)).collect();
        RatePriors { by_category: by.into_iter().filter_map(|(c, r)| Some((c, RatePrior::fit(&r)?))).collect(), all: RatePrior::fit(&all) }
    }

    pub fn prior(&self, category: &str) -> Option<RatePrior> {
        self.by_category.get(category).copied().or(self.all)
    }

    /// An item's rate drawn toward its category's; its own (`units / days`)
    /// without a prior, none without days.
    pub fn pooled(&self, category: &str, units: f64, days: f64) -> Option<f64> {
        match self.prior(category) {
            Some(p) => Some(p.pooled(units, days)),
            None => (days > 0.0).then(|| units.max(0.0) / days),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_fit_finds_how_much_items_differ() {
        // Values that differ by chance alone: no difference between items,
        // everything drawn to the mean.
        let same: Vec<(f64, f64)> = [0.1, -0.1, 0.05, -0.05, 0.0, 0.08, -0.08].iter().map(|y| (*y, 1.0)).collect();
        let g = fit(&same).unwrap();
        assert_eq!(g.tau2, 0.0);
        assert!(g.mean.abs() < 1e-12);
        assert_eq!(shrink(0.1, 1.0, g.mean, g.tau2), g.mean);
        // Values far apart against their noise: they keep most of their own.
        let apart: Vec<(f64, f64)> = [-3.0, -1.0, 0.0, 1.0, 3.0].iter().map(|y| (*y, 0.01)).collect();
        let g = fit(&apart).unwrap();
        assert!(g.tau2 > 3.0, "{g:?}");
        let p = shrink(3.0, 0.01, g.mean, g.tau2);
        assert!(p > 2.98 && p < 3.0, "{p}");
        // An item with no data of its own takes the group's.
        assert_eq!(shrink(f64::NAN, f64::INFINITY, 1.5, 0.3), 1.5);
        assert_eq!(group_weight(f64::INFINITY, 0.3), 1.0);
        assert!(fit(&[]).is_none());
        assert_eq!(fit(&[(2.0, 0.5)]).map(|g| (g.mean, g.tau2)), Some((2.0, 0.0)));
    }

    #[test]
    fn the_formula_by_hand() {
        // y = 1, 2, 4 with v = 0.5, 0.5, 1: w = 2, 2, 1; ȳ = (2+4+4)/5 = 2;
        // Q = 2·1 + 2·0 + 1·4 = 6; Σw² = 9, so τ² = (6 − 2) / (5 − 9/5) =
        // 1.25; μ = (1/1.75 + 2/1.75 + 4/2.25) / (2/1.75 + 1/2.25).
        let g = fit(&[(1.0, 0.5), (2.0, 0.5), (4.0, 1.0)]).unwrap();
        assert!((g.tau2 - 1.25).abs() < 1e-12, "{g:?}");
        let mu = (1.0 / 1.75 + 2.0 / 1.75 + 4.0 / 2.25) / (2.0 / 1.75 + 1.0 / 2.25);
        assert!((g.mean - mu).abs() < 1e-12);
        // B = 0.5 / (0.5 + 1.25): the item at 1 moves 2/7 of the way.
        let p = shrink(1.0, 0.5, g.mean, g.tau2);
        assert!((p - (1.0 + (g.mean - 1.0) * 0.5 / 1.75)).abs() < 1e-12);
    }

    fn row(house: &str, category: &str, item: ItemId, y: f64, v: f64) -> Row {
        Row { house: house.into(), category: category.into(), item, y, v }
    }

    #[test]
    fn three_levels_item_category_houses() {
        let mut rows = Vec::new();
        // Herbs at two houses, around −4; cloth around −2 at one house.
        for (i, y) in [-4.2, -3.8, -4.1, -3.9, -4.0, -4.3].iter().enumerate() {
            rows.push(row("a", "Trade Goods/Herb", i as ItemId, *y, 0.2));
            rows.push(row("b", "Trade Goods/Herb", 100 + i as ItemId, y + 0.3, 0.2));
        }
        for (i, y) in [-2.2, -1.8, -2.1, -1.9, -2.0].iter().enumerate() {
            rows.push(row("a", "Trade Goods/Cloth", 200 + i as ItemId, *y, 0.2));
        }
        // A lone potion at house a: too few for its own group.
        rows.push(row("a", "Consumable/Potion", 300, -1.0, 0.2));
        let h = Hierarchy::fit(&rows);
        let herb = h.prior("a", "Trade Goods/Herb").unwrap();
        assert!(herb.mean < -3.5 && herb.mean > -4.5, "{herb:?}");
        let cloth = h.prior("a", "Trade Goods/Cloth").unwrap();
        assert!(cloth.mean > -2.5 && cloth.mean < -1.5, "{cloth:?}");
        // A new herb with one day of data is drawn toward the herbs, a new
        // cloth toward the cloth: the category matters.
        let herb_new = h.pooled("a", "Trade Goods/Herb", -1.0, 2.0);
        let cloth_new = h.pooled("a", "Trade Goods/Cloth", -1.0, 2.0);
        assert!(herb_new < cloth_new, "{herb_new} {cloth_new}");
        // The lone potion falls back to every item of its house.
        let potion = h.prior("a", "Consumable/Potion").unwrap();
        let all = h.prior("a", ALL).unwrap();
        assert_eq!((potion.mean, potion.tau2), (all.mean, all.tau2));
        // An unknown category at a known house: every item of the house.
        assert_eq!(h.prior("a", "Weapon/Sword"), Some(all));
        assert_eq!(h.prior("z", "Weapon/Sword"), None);
        assert_eq!(h.pooled("z", "Weapon/Sword", 1.0, 0.5), 1.0);
        assert_eq!(category(Some("Trade Goods"), Some("Herb")), "Trade Goods/Herb");
        assert_eq!(category(Some("Recipe"), None), "Recipe");
        assert_eq!(category(None, Some("x")), OTHER);
    }

    #[test]
    fn a_rate_with_little_data_leans_on_its_group() {
        // Ten herbs selling 10 to 30 a day over a week; a new one seen one
        // day with nothing sold is not "none sell".
        let rows: Vec<(f64, f64)> = (0..10).map(|i| ((10.0 + 2.0 * i as f64) * 7.0, 7.0)).collect();
        let p = RatePrior::fit(&rows).unwrap();
        assert!((p.mean - 19.0).abs() < 1e-9, "{p:?}");
        assert!(p.n0 > 0.0 && p.n0 <= MAX_N0_DAYS);
        let new = p.pooled(0.0, 1.0);
        assert!(new > 1.0 && new < 19.0, "{new}");
        // A week of its own at 50 a day stays well above the group.
        assert!(p.pooled(350.0, 7.0) > 30.0);
        // Rates that differ by chance alone: the group's weight is the cap.
        let flat: Vec<(f64, f64)> = (0..10).map(|_| (70.0, 7.0)).collect();
        assert_eq!(RatePrior::fit(&flat).unwrap().n0, MAX_N0_DAYS);
        // Too few items, or nothing sold: no prior.
        assert!(RatePrior::fit(&rows[..3]).is_none());
        assert!(RatePrior::fit(&[(0.0, 1.0); 6]).is_none());
        let priors = RatePriors::fit(&rows.iter().map(|(u, d)| ("Trade Goods/Herb".to_string(), *u, *d)).collect::<Vec<_>>());
        assert!(priors.prior("Trade Goods/Herb").is_some());
        assert_eq!(priors.prior("Weapon/Sword"), priors.all);
        assert_eq!(RatePriors::default().pooled("x", 3.0, 2.0), Some(1.5));
        assert_eq!(RatePriors::default().pooled("x", 3.0, 0.0), None);
    }
}
