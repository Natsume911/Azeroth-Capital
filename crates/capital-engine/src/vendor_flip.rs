//! The Vendor Flipping page: auction listings that cost less than what a
//! merchant pays, as the addon found them at its last full scan, worked out
//! again here with the same rules ([`capital_core::vendor_flip`], checked
//! against the addon on `fixtures/parity.lua`), and the record of what was
//! found, withdrawn, bought and sold to a merchant.
//!
//! Every price of a merchant is the game client's, as the addon read it
//! under a client build: nothing here prices an item from elsewhere. The
//! profit of a purchase is theoretical until a merchant pays it; what the
//! merchant paid is realised, and enters the ledger once, as money from a
//! merchant (the auction purchase is already there, from its mail).

use std::collections::{BTreeMap, HashSet};

use capital_core::ledger::{EntryKind, LedgerEntry};
use capital_core::vendor_flip::{self as core, EventKind, FlipEvent, FlipStats, Kind};
use capital_core::Timestamp;
use capital_savedvars::export::{AddonExport, FlipDiag, FlipSnapshot};
use serde::{Deserialize, Serialize};

use crate::{Engine, Result};

/// Where the last scan's listings are kept.
pub(crate) const SNAPSHOT_KEY: &str = "flip_snapshot";
/// The record is the player's own: kept as long as the rest of it.
pub const RECORD_DAYS: i64 = 400;
/// Lines of the record listed one by one, the newest first.
pub const HISTORY_SHOWN: usize = 200;
/// Older than this, an opportunity wants a new scan before anyone counts
/// on it.
pub const FRESH_SECS: i64 = 30 * 60;

/// One opportunity of the last scan.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FlipLine {
    pub item_id: u32,
    pub name: String,
    /// `""` plain, else the variant's key.
    pub variant: String,
    /// `commodity` (bought by the unit) or `item` (each auction whole).
    pub kind: String,
    /// The cheapest unit price on sale under the merchant's.
    pub buy_unit: i64,
    /// What a merchant pays for one unit (the client's price).
    pub vendor_unit: i64,
    pub units: u64,
    pub cost: i64,
    pub revenue: i64,
    pub profit: i64,
    pub roi_bps: i64,
    /// `live` (read from the client during the scan's session), `cache`
    /// (read under the same client build before), `checked` (searched again
    /// at the auction house).
    pub price_state: String,
    /// Units of it the plan with the character's gold buys (0: none).
    pub planned_units: u64,
    pub planned_cost: i64,
    pub planned_profit: i64,
    /// The price levels (a commodity) or auctions (an item): unit, units.
    pub levels: Vec<(i64, u64)>,
}

/// A line of the record.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FlipHistoryLine {
    pub at: Timestamp,
    /// `found`, `withdrawn`, `bought`, `sold`.
    pub kind: String,
    pub item_id: u32,
    pub name: String,
    pub units: u64,
    pub cost: i64,
    /// Theoretical (found, withdrawn, bought) or realised (sold).
    pub profit: i64,
    pub revenue: Option<i64>,
    /// `gone`, `changed`, `none` for a withdrawal.
    pub why: Option<String>,
    /// From finding to buying (a purchase).
    pub secs_to_buy: Option<i64>,
}

/// The scan's numbers: how much of the house the merchant's prices covered.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FlipCoverage {
    pub listings: i64,
    pub items: i64,
    pub priced: i64,
    pub unsellable: i64,
    pub missing: i64,
    pub pending: i64,
    pub errors: i64,
    /// Merchant prices Blizzard changed since they were read.
    pub changed: i64,
    pub found: i64,
    pub withdrawn: i64,
    pub seconds: i64,
    /// Items whose merchant price is known (or known to be none), of those
    /// on sale, basis points.
    pub coverage_bps: i64,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct VendorFlipView {
    /// Anything to show: a scan's listings, or a record.
    pub has_data: bool,
    pub scanned_at: Option<Timestamp>,
    pub age_secs: Option<i64>,
    /// Older than [`FRESH_SECS`]: listings may have sold since.
    pub stale: bool,
    pub market: Option<String>,
    /// The client build the merchant prices were read under.
    pub build: Option<i64>,
    pub gold: i64,
    pub reserve: i64,
    pub reserve_pct: u32,
    pub budget: i64,
    pub opportunities: Vec<FlipLine>,
    pub capital: i64,
    pub potential_profit: i64,
    pub best_item: Option<u32>,
    pub best_name: Option<String>,
    pub best_profit: i64,
    pub plan_units: u64,
    pub plan_cost: i64,
    pub plan_profit: i64,
    /// The plan is the most the gold can earn.
    pub plan_optimal: bool,
    /// The gold pays for every opportunity.
    pub plan_all: bool,
    pub coverage: FlipCoverage,
    pub history: Vec<FlipHistoryLine>,
    pub stats: FlipStats,
    /// Bought for a merchant and not sold yet, by item: units and their cost.
    pub held: Vec<(u32, String, u64, i64)>,
}

impl Engine {
    /// Keeps what the addon recorded of vendor flipping: the last scan's
    /// listings (when newer than the kept ones), the record (new lines
    /// added, lines it says more of replaced), and each sale to a merchant
    /// in the ledger once, as money from a merchant. Returns the lines new
    /// to the record and the ledger lines written.
    pub(crate) fn keep_flips(&self, export: &AddonExport, now: Timestamp) -> Result<(u32, u32)> {
        let mut db = self.db();
        if let Some(snap) = &export.flip_snapshot {
            let kept: Option<FlipSnapshot> = db.setting(SNAPSHOT_KEY)?.and_then(|s| serde_json::from_str(&s).ok());
            if !kept.is_some_and(|k| k.at > snap.at) && snap.at <= now + 3_600 {
                db.set_setting(SNAPSHOT_KEY, &serde_json::to_string(snap).map_err(|e| crate::EngineError::Invalid(e.to_string()))?)?;
            }
        }
        let events: Vec<FlipEvent> = export.flip_events.iter().filter(|e| e.at <= now + 3_600 && e.at >= now - RECORD_DAYS * 86_400).cloned().collect();
        let new = if events.is_empty() { 0 } else { db.upsert_flip_events(&events)? };
        // A sale to a merchant is money the ledger has from nowhere else
        // (the auction purchase is there from its mail): once, by the
        // sale's own id; a later save of the same sale replaces it.
        let sales: Vec<LedgerEntry> = events
            .iter()
            .filter(|e| e.kind == EventKind::Sold && e.units > 0 && e.revenue.unwrap_or(0) > 0)
            .filter_map(|e| {
                let who = e.character_id.clone()?;
                Some(LedgerEntry {
                    id: format!("flip-{who}-{}-{}-{}", e.at, e.item_id, e.variant),
                    at: e.at,
                    character_id: who,
                    kind: EntryKind::VendorSale,
                    item_id: Some(e.item_id),
                    item_name: String::new(),
                    quantity: e.units,
                    amount: e.revenue.unwrap_or(0),
                    fee: 0,
                    counterparty: None,
                    note: Some("vendor flip".to_string()),
                })
            })
            .collect();
        let ledger = if sales.is_empty() { 0 } else { db.upsert_ledger(&sales)? };
        db.prune_flip_events(now - RECORD_DAYS * 86_400)?;
        Ok((new as u32, ledger as u32))
    }

    /// The Vendor Flipping page at `now`.
    pub fn vendor_flip_view(&self, now: Timestamp) -> Result<VendorFlipView> {
        let (snapshot, events) = {
            let db = self.db();
            let snapshot: Option<FlipSnapshot> = db.setting(SNAPSHOT_KEY)?.and_then(|s| serde_json::from_str(&s).ok());
            (snapshot, db.flip_events(now - RECORD_DAYS * 86_400)?)
        };
        let mut view = VendorFlipView { stats: core::stats(&events), ..VendorFlipView::default() };
        let mut ids: HashSet<u32> = events.iter().map(|e| e.item_id).collect();
        let mut held: BTreeMap<u32, (u64, i64)> = BTreeMap::new();
        for e in &events {
            match e.kind {
                EventKind::Bought => {
                    let h = held.entry(e.item_id).or_default();
                    h.0 += e.units;
                    h.1 += e.cost;
                }
                EventKind::Sold => {
                    let h = held.entry(e.item_id).or_default();
                    h.0 = h.0.saturating_sub(e.units);
                    h.1 = (h.1 - e.cost).max(0);
                }
                _ => {}
            }
        }
        if let Some(s) = &snapshot {
            ids.extend(s.listings.iter().map(|l| l.item_id));
            view.scanned_at = Some(s.at);
            view.age_secs = Some((now - s.at).max(0));
            view.stale = now - s.at > FRESH_SECS;
            view.market = Some(s.market.clone());
            view.build = s.build;
            view.gold = s.gold;
            view.reserve = s.reserve;
            view.reserve_pct = s.reserve_pct;
            view.budget = (s.gold - s.reserve).max(0);
            view.coverage = coverage(&s.diag);
        }
        let names = self.item_names(&ids.into_iter().collect::<Vec<_>>())?;
        let name = |id: u32| names.get(&id).cloned().unwrap_or_else(|| format!("Item #{id}"));
        if let Some(s) = &snapshot {
            let groups = core::opportunities(&s.listings, |i, k| s.prices.get(&format!("{i}|{k}")).copied(), |i, k| k.is_empty() && s.commodities.get(&i).copied().unwrap_or(false));
            let plan = core::optimize(&groups, view.budget, s.slots, |i| s.stacks.get(&i).copied().unwrap_or(1), None);
            for (gi, g) in groups.iter().enumerate() {
                let pick = plan.picks.get(&gi);
                view.opportunities.push(FlipLine {
                    item_id: g.item_id,
                    name: name(g.item_id),
                    variant: g.variant.clone(),
                    kind: if g.kind == Kind::Commodity { "commodity" } else { "item" }.to_string(),
                    buy_unit: g.cheapest,
                    vendor_unit: g.vendor_unit,
                    units: g.units,
                    cost: g.cost,
                    revenue: g.revenue,
                    profit: g.profit,
                    roi_bps: g.roi_bps,
                    price_state: s.states.get(&format!("{}|{}", g.item_id, g.variant)).cloned().unwrap_or_else(|| "cache".to_string()),
                    planned_units: pick.map(|p| p.units).unwrap_or(0),
                    planned_cost: pick.map(|p| p.cost).unwrap_or(0),
                    planned_profit: pick.map(|p| p.profit).unwrap_or(0),
                    levels: g.lots.iter().map(|l| (l.unit, l.units)).collect(),
                });
            }
            view.capital = groups.iter().map(|g| g.cost).sum();
            view.potential_profit = groups.iter().map(|g| g.profit).sum();
            if let Some(best) = groups.first() {
                view.best_item = Some(best.item_id);
                view.best_name = Some(name(best.item_id));
                view.best_profit = best.profit;
            }
            view.plan_units = plan.units;
            view.plan_cost = plan.cost;
            view.plan_profit = plan.profit;
            view.plan_optimal = plan.optimal;
            view.plan_all = plan.all;
        }
        view.held = held.into_iter().filter(|(_, (n, _))| *n > 0).map(|(id, (n, c))| (id, name(id), n, c)).collect();
        view.history = events
            .iter()
            .rev()
            .take(HISTORY_SHOWN)
            .map(|e| FlipHistoryLine {
                at: e.at,
                kind: match e.kind {
                    EventKind::Found => "found",
                    EventKind::Withdrawn => "withdrawn",
                    EventKind::Bought => "bought",
                    EventKind::Sold => "sold",
                }
                .to_string(),
                item_id: e.item_id,
                name: name(e.item_id),
                units: e.units,
                cost: e.cost,
                profit: e.profit,
                revenue: e.revenue,
                why: e.why.clone(),
                secs_to_buy: (e.kind == EventKind::Bought).then(|| e.found_at.map(|d| e.at - d)).flatten(),
            })
            .collect();
        view.has_data = snapshot.is_some() || !events.is_empty();
        Ok(view)
    }
}

fn coverage(d: &FlipDiag) -> FlipCoverage {
    FlipCoverage {
        listings: d.listings,
        items: d.items,
        priced: d.priced,
        unsellable: d.unsellable,
        missing: d.missing,
        pending: d.pending,
        errors: d.errors,
        changed: d.changed,
        found: d.found,
        withdrawn: d.withdrawn,
        seconds: d.seconds,
        coverage_bps: if d.items > 0 { (d.priced + d.unsellable) * 10_000 / d.items } else { 0 },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The addon's own save after its vendor test (addon/tests/test_vendor.lua
    /// writes it; scripts/test-all.sh checks the copy is the same): read,
    /// kept, worked out again, sold units in the ledger once.
    #[test]
    fn the_addons_record_and_last_scan_make_the_page() {
        let text = include_str!("../../../fixtures/vendor_harness_output.lua");
        let export = capital_savedvars::export::decode_file(text).unwrap();
        let snap = export.flip_snapshot.as_ref().expect("the last scan's listings");
        assert!(!snap.listings.is_empty() && !snap.prices.is_empty(), "{snap:?}");
        assert!(export.flip_events.iter().any(|e| e.kind == EventKind::Sold), "a sale to a merchant");
        assert!(export.flip_events.iter().all(|e| e.character_id.as_deref() == Some("Player-1403-0A1B2C3D")), "each line says whose");
        assert!(export.flip_hold.iter().any(|(item, units, cost)| (*item, *units, *cost) == (2447, 5, 23)), "the units still to sell: {:?}", export.flip_hold);
        let e = Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let now = snap.at + 60;
        let report = e.import_saved_variables(text, now).unwrap();
        let view = e.vendor_flip_view(now).unwrap();
        assert!(view.has_data && view.scanned_at == Some(snap.at) && !view.stale);
        assert!(!view.opportunities.is_empty());
        // The same listings, the same rules: the addon's numbers.
        let lua_found = snap.diag.found as usize;
        assert_eq!(view.opportunities.len(), lua_found, "as many as the addon found");
        assert!(view.opportunities.windows(2).all(|w| w[0].profit >= w[1].profit), "the most profitable first");
        assert!(view.plan_cost <= view.budget);
        assert!(view.stats.bought >= 2 && view.stats.units_sold == 15 && view.stats.revenue == 75 && view.stats.realised_profit == 8, "{:?}", view.stats);
        assert!(view.coverage.coverage_bps > 0 && view.coverage.items > 0);
        // The sale in the ledger once, as money from a merchant, even if the
        // same save is read twice.
        e.import_saved_variables(text, now).unwrap();
        let ledger = e.db().ledger(0, now + 10).unwrap();
        let sales: Vec<_> = ledger.iter().filter(|l| l.kind == EntryKind::VendorSale).collect();
        assert_eq!(sales.len(), 1, "{sales:?}");
        assert_eq!((sales[0].amount, sales[0].quantity, sales[0].item_id), (75, 15, Some(2447)));
        assert!(report.flips > 0);
        let again = e.import_saved_variables(text, now).unwrap();
        assert_eq!(again.flips, 0, "nothing new the second time");
    }
}
