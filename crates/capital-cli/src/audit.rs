//! A check of the advice on the published market data of every house
//! (`capital market-data audit`): the bargains, the goods to sell to a
//! merchant, the merchant resales and the gear to disenchant, worked out
//! by the engine's own functions as the app does, each line with the signs
//! that it may be wrong in the game. It reads only; nothing is written but
//! its report.
//!
//! The signs:
//! * `bag`: more units than one bag carries ([`trip_units`]);
//! * `fell`: today's price under half the usual one (the median of the
//!   last 7 days); `spike`: over twice the usual one (a few dear listings
//!   left): the sale price counted on may not hold;
//! * `holiday`: a seasonal good, whose price falls when its holiday ends;
//! * `churn`: more units "sold" a day than five times those listed, the
//!   mark of bulk lots bought and posted again rather than used;
//! * `return`: a line that earns more than its own cost in a day;
//! * `crumbs`: under 1s a unit over more than 200 units;
//! * `never`: gear the game never lets be disenchanted.

use std::collections::{BTreeMap, HashMap};

use capital_core::disenchant::disenchant_deals;
use capital_core::merchant::{merchant_resales, vendor_flips, MerchantOffer};
use capital_core::money::{format_money, Copper};
use capital_core::pricing::PriceBook;
use capital_core::trading::{find_flips, FlipParams, Reference, ReferenceKind};
use capital_core::world::WorldCatalogue;
use capital_core::ItemId;
use capital_engine::Settings;

use crate::guides::{price_book, Market};

/// The gold a line may use: a player of the middle levels.
pub const BUDGET: Copper = 2_000_000;

/// One line of advice and its signs.
#[derive(Clone, Debug, PartialEq)]
pub struct Finding {
    pub house: String,
    pub kind: &'static str,
    pub item_id: ItemId,
    pub name: String,
    pub quantity: u64,
    pub cost: Copper,
    pub profit: Copper,
    pub signs: Vec<&'static str>,
}

/// The merchants' offers of the world catalogue for gold, as the engine
/// reads them (each its cheapest standing's price), seen at `now`.
pub fn catalogue_offers(world: &WorldCatalogue, now: i64) -> Vec<MerchantOffer> {
    let merchants: HashMap<u32, &capital_core::world::CatalogueMerchant> = world.merchants.iter().map(|m| (m.npc_id, m)).collect();
    world
        .offers
        .iter()
        .filter_map(|o| {
            let m = merchants.get(&o.npc_id)?;
            let (_, price) = o.price_at(None).filter(|(_, p)| *p > 0)?;
            Some(MerchantOffer {
                npc_id: o.npc_id,
                merchant: m.name.clone(),
                faction: m.side.clone(),
                item_id: o.item_id,
                price: Some(price),
                stack: o.stack.max(1),
                available: o.stock,
                favor: None,
                seen_at: now,
            })
        })
        .collect()
}

/// The signs of one line: the engine's own ([`capital_core::doubt::signs`]).
pub fn signs(book: &PriceBook, kind: &str, item: ItemId, quantity: u64, cost: Copper, profit: Copper) -> Vec<&'static str> {
    capital_core::doubt::signs(book, kind, item, quantity, cost, profit)
}

/// Every line of advice of every house in the market data, with its signs,
/// for an app with a week of history (each item's reference is its usual
/// price, as `references` gives the app).
pub fn audit(settings: &Settings, m: &Market, world: &WorldCatalogue, now: i64) -> Vec<Finding> {
    audit_offers(settings, m, &catalogue_offers(world, now), now)
}

/// What merchants sell for gold, from `offers`: per item, the cheapest
/// unit price of an unlimited offer of `side` (`alliance`, `horde`; a
/// merchant of the other side left out; `""`: either), as
/// [`crate::guides::merchant_prices`] gives it from the world catalogue.
pub fn offer_prices(offers: &[MerchantOffer], side: &str) -> HashMap<ItemId, capital_engine::leveling::RecipeMerchant> {
    let mut out: HashMap<ItemId, capital_engine::leveling::RecipeMerchant> = HashMap::new();
    for o in offers.iter().filter(|o| o.available.is_none()) {
        if !side.is_empty() && o.faction.as_deref().is_some_and(|f| !f.is_empty() && !f.eq_ignore_ascii_case(side)) {
            continue;
        }
        let Some(price) = o.price.filter(|p| *p > 0) else { continue };
        let unit = (price + i64::from(o.stack.max(1)) - 1) / i64::from(o.stack.max(1));
        if out.get(&o.item_id).is_some_and(|e| e.price <= unit) {
            continue;
        }
        out.insert(o.item_id, capital_engine::leveling::RecipeMerchant { price: unit, name: o.merchant.clone(), zone: None });
    }
    out
}

/// [`audit`] on a list of merchant offers rather than the world catalogue
/// (the frozen houses of the advice check, `fixtures/advice`).
pub fn audit_offers(settings: &Settings, m: &Market, offers: &[MerchantOffer], now: i64) -> Vec<Finding> {
    let mut out = Vec::new();
    for key in m.current.houses.keys() {
        let Some(market) = crate::guides::market_key(key) else { continue };
        let side = match market.house {
            capital_core::market::House::Neutral => None,
            h => Some(h.as_str()),
        };
        let vendors = offer_prices(offers, side.unwrap_or(""));
        let Some(book) = price_book(settings, m, key, &vendors, now) else { continue };
        let params = FlipParams { budget: BUDGET, min_discount: settings.flip_min_discount, min_sold_per_day: settings.flip_min_sold_per_day, ..Default::default() };
        let refs: HashMap<ItemId, Reference> = book.quotes().filter_map(|q| Some((q.item_id, Reference { price: book.usual(q.item_id)?, kind: ReferenceKind::HistoryMedian }))).collect();
        let mut push = |kind: &'static str, item: ItemId, quantity: u64, cost: Copper, profit: Copper| {
            out.push(Finding { house: key.clone(), kind, item_id: item, name: book.name(item), quantity, cost, profit, signs: signs(&book, kind, item, quantity, cost, profit) });
        };
        for f in find_flips(&book, &refs, &params) {
            push("bargain", f.item_id, f.quantity, f.total_cost, f.total_profit);
        }
        for f in vendor_flips(&book, |id| book.item(id).and_then(|i| i.vendor_sell), 100) {
            push("to merchant", f.item_id, f.quantity, f.cost, f.profit);
        }
        for r in merchant_resales(&book, &refs, offers, &params, side, |_| true, 0) {
            push("resale", r.item_id, r.quantity, r.cost, r.profit);
        }
        for d in disenchant_deals(&book, &params, now, i64::MAX) {
            push("disenchant", d.item_id, d.quantity, d.cost, d.profit);
        }
    }
    out
}

/// The merchants' offers file of the frozen houses.
pub const OFFERS: &str = "offers.json.gz";

/// Houses of the market data frozen for the advice check: their prices
/// and history, the items they list, the merchants' offers of those items.
pub struct Frozen {
    pub index: capital_sources::marketdata::Index,
    pub current: capital_sources::marketdata::Current,
    pub history: capital_sources::marketdata::History,
    pub offers: Vec<MerchantOffer>,
}

/// The houses `keep` of `m`, with only what the advice on them reads.
pub fn freeze(m: &Market, offers: &[MerchantOffer], keep: &[String]) -> Frozen {
    let current = capital_sources::marketdata::Current {
        updated: m.current.updated.clone(),
        houses: m.current.houses.iter().filter(|(k, _)| keep.contains(k)).map(|(k, v)| (k.clone(), v.clone())).collect(),
    };
    let listed: std::collections::BTreeSet<ItemId> = current.houses.values().flat_map(|rows| rows.keys().copied()).collect();
    // The usual price reads the last 7 days: 8 are kept.
    let days = m.history.map(|h| h.days.clone()).unwrap_or_default();
    let first = days.len().saturating_sub(8) as i64;
    let history = capital_sources::marketdata::History {
        days,
        houses: m
            .history
            .map(|h| {
                h.houses
                    .iter()
                    .filter(|(k, _)| keep.contains(k))
                    .map(|(k, v)| (k.clone(), v.iter().map(|(id, pts)| (*id, pts.iter().filter(|p| i64::from(p.0) >= first).cloned().collect())).collect()))
                    .collect()
            })
            .unwrap_or_default(),
    };
    let index = capital_sources::marketdata::Index {
        version: m.index.version,
        updated: m.index.updated.clone(),
        houses: m.index.houses.iter().filter(|h| keep.contains(&h.key)).cloned().collect(),
        items: m.index.items.iter().filter(|(id, _)| listed.contains(id)).map(|(id, v)| (*id, v.clone())).collect(),
    };
    let offers = offers.iter().filter(|o| listed.contains(&o.item_id)).cloned().collect();
    Frozen { index, current, history, offers }
}

/// The report: the lines by kind and sign, then each sign's lines that
/// earn most (at most `top` a sign), in plain text.
pub fn report(findings: &[Finding], top: usize) -> String {
    let mut s = String::new();
    let houses: std::collections::BTreeSet<&str> = findings.iter().map(|f| f.house.as_str()).collect();
    s.push_str(&format!("{} lines of advice over {} houses\n\n", findings.len(), houses.len()));
    let mut by_kind: BTreeMap<&str, (usize, BTreeMap<&str, usize>)> = BTreeMap::new();
    for f in findings {
        let e = by_kind.entry(f.kind).or_default();
        e.0 += 1;
        for sign in &f.signs {
            *e.1.entry(sign).or_default() += 1;
        }
    }
    for (kind, (n, signs)) in &by_kind {
        let list: Vec<String> = signs.iter().map(|(k, v)| format!("{k} {v}")).collect();
        s.push_str(&format!("{kind}: {n} lines; {}\n", if list.is_empty() { "no sign".to_string() } else { list.join(", ") }));
    }
    let mut signs: Vec<&str> = findings.iter().flat_map(|f| f.signs.iter().copied()).collect();
    signs.sort_unstable();
    signs.dedup();
    for sign in signs {
        let mut lines: Vec<&Finding> = findings.iter().filter(|f| f.signs.contains(&sign)).collect();
        lines.sort_by_key(|f| std::cmp::Reverse(f.profit));
        s.push_str(&format!("\n== {sign} ({} lines)\n", lines.len()));
        for f in lines.into_iter().take(top) {
            s.push_str(&format!(
                "{:<22} {:<11} {:>6}× {} (#{}) cost {} profit {} [{}]\n",
                f.house,
                f.kind,
                f.quantity,
                f.name,
                f.item_id,
                format_money(f.cost),
                format_money(f.profit),
                f.signs.join(", ")
            ));
        }
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::auctions::{MarketSnapshot, PriceQuote, SourceKind};
    use capital_core::fees::FeeSchedule;
    use capital_core::item::ItemInfo;
    use capital_core::market::{House, MarketKey, Region};

    fn book(sold: f64, listed: u64, now: Copper, usual: Copper, holiday: bool) -> PriceBook {
        let q = PriceQuote {
            item_id: 1,
            variant: String::new(),
            min_buyout: now,
            market_value: now,
            median: now,
            quantity: listed,
            auctions: 3,
            sold_per_day: Some(sold),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: Vec::new(),
        };
        let snap = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 0, quotes: vec![q] };
        let mut info = ItemInfo::named(1, "Trinket (demo)");
        info.subclass_name = holiday.then(|| "Holiday".to_string());
        PriceBook::new(&snap, &[info], FeeSchedule::FACTION).with_usual(HashMap::from([(1, usual)]))
    }

    #[test]
    fn each_sign_has_its_case() {
        assert!(signs(&book(10.0, 50, 1_000, 1_000, false), "bargain", 1, 10, 10_000, 2_000).is_empty(), "a plain line");
        assert_eq!(signs(&book(10.0, 50, 1_000, 1_000, false), "resale", 1, 321, 10_000, 5_000), vec!["bag", "crumbs"]);
        assert_eq!(signs(&book(10.0, 50, 400, 1_000, true), "bargain", 1, 1, 100, 50), vec!["fell", "holiday"]);
        assert_eq!(signs(&book(10.0, 50, 2_500, 1_000, false), "bargain", 1, 1, 100, 50), vec!["spike"]);
        assert_eq!(signs(&book(1_000.0, 50, 1_000, 1_000, false), "bargain", 1, 1, 100, 500), vec!["churn", "return"]);
        assert_eq!(signs(&book(10.0, 50, 1_000, 1_000, false), "disenchant", 11288, 1, 100, 50), vec!["never"]);
    }

    /// The advice on two real houses frozen in `fixtures/advice` (EU Normal
    /// Alliance and US Normal Blackwater, 19 December 2026), worked out as
    /// the app does: what no line may ever be, then the lines themselves
    /// against the record in `fixtures/advice/expected.txt`. A change of the
    /// engine that moves the advice fails here until the record is written
    /// again (`UPDATE_ADVICE=1 cargo test -p capital-cli frozen`) and the
    /// difference is read: the advice's own release note.
    #[test]
    fn the_advice_on_the_frozen_houses_is_as_recorded() {
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/advice");
        let index: capital_sources::marketdata::Index = crate::market_data::read_gz(&dir.join("index.json.gz")).expect("frozen index");
        let current: capital_sources::marketdata::Current = crate::market_data::read_gz(&dir.join("current.json.gz")).expect("frozen prices");
        let history: capital_sources::marketdata::History = crate::market_data::read_gz(&dir.join("history.json.gz")).expect("frozen history");
        let offers: Vec<MerchantOffer> = crate::market_data::read_gz(&dir.join(OFFERS)).expect("frozen offers");
        let m = Market { index: &index, current: &current, history: Some(&history) };
        let findings = audit_offers(&Settings::default(), &m, &offers, 1_797_700_000);
        assert!(findings.len() > 100, "the frozen houses give advice: {}", findings.len());
        // What no line may ever be.
        for f in &findings {
            assert!(!f.signs.contains(&capital_core::doubt::NEVER), "gear the game cannot disenchant: {f:?}");
            if f.kind == "resale" {
                assert!(!f.signs.contains(&capital_core::doubt::BAG), "a resale beyond one bag: {f:?}");
                let info = index.items.get(&f.item_id);
                let gear = info.and_then(|i| i.class.as_deref()).is_some_and(|c| c == "Armor" || c == "Weapon");
                let plain = info.and_then(|i| i.quality).is_some_and(|q| q <= 1);
                assert!(!(gear && plain), "white or grey gear resold: {f:?}");
            }
        }
        let text = report(&findings, 5);
        let path = dir.join("expected.txt");
        if std::env::var("UPDATE_ADVICE").is_ok() {
            std::fs::write(&path, &text).unwrap();
        }
        // A checkout that writes Windows line endings changes nothing.
        let expected = std::fs::read_to_string(&path).unwrap_or_default().replace("\r\n", "\n");
        assert!(
            text == expected,
            "the advice on the frozen houses moved: read the difference, then write the record again with UPDATE_ADVICE=1 cargo test -p capital-cli frozen\n--- now\n{text}\n--- recorded\n{expected}"
        );
    }

    #[test]
    fn the_report_counts_and_lists_by_sign() {
        let f = |kind, profit, signs| Finding { house: "eu-normal-alliance".into(), kind, item_id: 1, name: "Trinket (demo)".into(), quantity: 3, cost: 100, profit, signs };
        let text = report(&[f("resale", 500, vec!["bag"]), f("resale", 900, vec!["bag", "return"]), f("bargain", 10, vec![])], 1);
        assert!(text.starts_with("3 lines of advice over 1 houses"), "{text}");
        assert!(text.contains("resale: 2 lines; bag 2, return 1"), "{text}");
        assert!(text.contains("bargain: 1 lines; no sign"), "{text}");
        assert!(text.contains("== bag (2 lines)") && text.contains("profit 9s"), "{text}");
    }
}
