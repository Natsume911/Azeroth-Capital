//! Planned against realised, recipe by recipe: what the app expected of
//! each batch of crafts when the addon reported it, beside what its units
//! brought once sold (FIFO, net of the cut) and what its reagents cost.

use std::collections::BTreeMap;

use capital_core::ledger::pnl;
use capital_core::money::Copper;
use capital_core::Timestamp;
use serde::{Deserialize, Serialize};

use crate::import::CraftExpectation;
use crate::{Engine, Result};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CraftResult {
    pub spell_id: u32,
    pub recipe: String,
    pub product_id: Option<u32>,
    pub product_name: String,
    pub batches: u32,
    pub crafts: u32,
    pub units_made: u64,
    pub units_sold: u64,
    /// Reagents bought for these crafts (their FIFO cost).
    pub cost: Copper,
    /// Reagent units no purchase accounts for (gathered by you).
    pub own_reagent_units: u64,
    /// Net received for the units sold.
    pub revenue: Copper,
    pub cost_of_sold: Copper,
    /// `revenue - cost_of_sold`.
    pub realized: Copper,
    /// What a unit was expected to bring, net, when the batches were made
    /// (weighted by their crafts); `None` without an expectation.
    pub expected_net_per_unit: Option<Copper>,
    /// What a unit sold brought, net.
    pub realized_net_per_unit: Option<Copper>,
    /// The expected profit of the units sold (expected profit per unit at
    /// the time of the craft × units sold).
    pub expected_profit_of_sold: Option<Copper>,
    /// The reagents of these crafts at the prices of the moment they were made.
    pub expected_cost: Option<Copper>,
}

impl Engine {
    /// Every recipe crafted from `from` to `to`, with its batches' fate.
    pub fn craft_results(&self, from: Timestamp, to: Timestamp) -> Result<Vec<CraftResult>> {
        let entries = self.db().ledger(i64::MIN / 2, to)?;
        let report = pnl(&entries, from, to);
        let expectations: BTreeMap<String, (u32, u32, CraftExpectation)> = self
            .db()
            .craft_expectations(from.saturating_sub(7 * 86_400))?
            .into_iter()
            .filter_map(|(batch, spell, crafts, data)| Some((batch, (spell, crafts, serde_json::from_str(&data).ok()?))))
            .collect();
        let mut out: BTreeMap<u32, CraftResult> = BTreeMap::new();
        // Weighted sums for the expectations: (net per unit × units, units,
        // profit per unit × units sold, cost of the crafts).
        let mut sums: BTreeMap<u32, (f64, f64, f64, Copper, bool)> = BTreeMap::new();
        for b in &report.batches {
            let Some((spell, crafts, exp)) = expectations.get(&b.batch) else { continue };
            let r = out.entry(*spell).or_insert_with(|| CraftResult {
                spell_id: *spell,
                recipe: exp.recipe.clone(),
                product_id: b.item_id,
                product_name: b.item_name.clone(),
                batches: 0,
                crafts: 0,
                units_made: 0,
                units_sold: 0,
                cost: 0,
                own_reagent_units: 0,
                revenue: 0,
                cost_of_sold: 0,
                realized: 0,
                expected_net_per_unit: None,
                realized_net_per_unit: None,
                expected_profit_of_sold: None,
                expected_cost: None,
            });
            r.batches += 1;
            r.crafts += crafts;
            r.units_made += b.units_made;
            r.units_sold += b.units_sold;
            r.cost += b.cost;
            r.own_reagent_units += b.own_reagent_units;
            r.revenue += b.revenue;
            r.cost_of_sold += b.cost_of_sold;
            let s = sums.entry(*spell).or_insert((0.0, 0.0, 0.0, 0, true));
            let yield_ = exp.expected_yield.max(1e-9);
            let units = b.units_made as f64;
            s.0 += exp.revenue_net as f64 / yield_ * units;
            s.1 += units;
            s.2 += exp.profit as f64 / yield_ * b.units_sold as f64;
            s.3 += exp.cost * i64::from(*crafts);
            s.4 &= exp.complete;
        }
        for (spell, r) in out.iter_mut() {
            r.realized = r.revenue - r.cost_of_sold;
            r.realized_net_per_unit = (r.units_sold > 0).then(|| (r.revenue as f64 / r.units_sold as f64).round() as Copper);
            if let Some((net, units, profit, cost, complete)) = sums.get(spell) {
                if *complete && *units > 0.0 {
                    r.expected_net_per_unit = Some((net / units).round() as Copper);
                    r.expected_profit_of_sold = Some(profit.round() as Copper);
                    r.expected_cost = Some(*cost);
                }
            }
        }
        let mut rows: Vec<CraftResult> = out.into_values().collect();
        rows.sort_by_key(|r| std::cmp::Reverse(r.realized.abs().max(r.expected_profit_of_sold.unwrap_or(0).abs())));
        Ok(rows)
    }
}
