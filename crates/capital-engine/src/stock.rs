//! "What do I do with what I own?": every material in the bags, banks and
//! mailboxes of all the characters of a market, with its best use.
//!
//! * **craft**: a recipe some character knows turns it into more than the
//!   materials would fetch (owned materials are valued at what selling them
//!   would net, missing ones at their purchase price);
//! * **sell**: on the auction house, net of the cut and of the deposits
//!   expected to be lost on listings that expire, if the market is seen
//!   buying it and absorbs the quantity, after what is already listed, in
//!   reasonable time;
//! * **vendor**: a merchant pays more than the auction house would;
//! * **keep**: no price, or too little demand to sell now.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::character::Location;
use capital_core::crafting::evaluate;
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::{ItemId, Timestamp};

use crate::analysis::{book_for, merged_recipes};
use crate::{Engine, Result};

/// Beyond this many days of sales, selling now is not advised.
const MAX_DAYS_TO_SELL: f64 = 14.0;
/// Smallest craft gain worth advising (50 silver).
const MIN_CRAFT_GAIN: Copper = 5_000;
/// Days of the product's sales a batch may aim at, at the user's share of
/// the market: the planner's rule (one long auction).
const CRAFT_DAYS: f64 = capital_core::planner::SELL_WINDOW_DAYS;
/// The product's price drops linearly to this much lower at the batch's cap
/// (as the planner): a batch sells on average half of it lower.
const IMPACT_AT_CAP: f64 = 0.10;
/// A product with more than this many days of sales already listed is no
/// place for more.
const MAX_LISTED_DAYS: f64 = 7.0;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct StockHolder {
    pub character: String,
    pub location: Location,
    pub quantity: u64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CraftAdvice {
    pub spell_id: u32,
    pub recipe: String,
    pub product_name: String,
    /// The character who knows the recipe.
    pub crafter: String,
    /// The material must be mailed to the crafter first.
    pub ship_to_crafter: bool,
    /// Gain of one craft over selling the materials used.
    pub gain_per_craft: Copper,
    /// Crafts this stock allows.
    pub crafts: u64,
    pub total_gain: Copper,
    /// Some other reagent has to be bought.
    pub needs_buying: bool,
    /// Units of the product the market sells a day.
    pub product_sold_per_day: f64,
    /// Units of the material these crafts use (the rest is advised as the
    /// material alone would be).
    pub material_used: u64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct StockAdvice {
    pub item_id: ItemId,
    pub name: String,
    pub quantity: u64,
    pub holders: Vec<StockHolder>,
    /// `craft`, `sell`, `vendor` or `keep`.
    pub action: String,
    /// What selling the whole quantity on the auction house nets.
    pub sell_net: Option<Copper>,
    pub vendor_value: Option<Copper>,
    pub days_to_sell: Option<f64>,
    pub craft: Option<CraftAdvice>,
    /// Value of the advised use.
    pub value: Copper,
    /// For a sale at auction: the length to list it for (2, 8 or 24
    /// hours), the hours the lot is expected to take, and how soon it
    /// sells in a word (`within_day`, `two_or_three`, `slow`).
    #[serde(default)]
    pub duration: Option<u32>,
    #[serde(default)]
    pub sell_hours: Option<f64>,
    #[serde(default)]
    pub speed: Option<String>,
    /// A sale at auction: what it brings, as a range ("about 3g (2 to
    /// 4)"; a point and "first estimate" without the house's bands), and
    /// the chance that waiting three days would fetch more, in tenths.
    #[serde(default)]
    pub outcome: Option<capital_core::outcome::Outcome>,
    #[serde(default)]
    pub wait_tenths: Option<u8>,
}

impl Engine {
    pub fn stock_advice(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<StockAdvice>> {
        let settings = self.settings()?;
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else { return Ok(Vec::new()) };
        let characters: Vec<_> = db.characters()?.into_iter().filter(|c| c.trades_in(market) && !c.profile_only()).collect();
        let recipes = merged_recipes(&db)?;
        drop(db);

        // Pool: unbound base items in bags, banks and mail.
        let places = [Location::Bags, Location::Bank, Location::Mail];
        let mut pool: BTreeMap<ItemId, u64> = BTreeMap::new();
        let mut holders: HashMap<ItemId, Vec<StockHolder>> = HashMap::new();
        for c in &characters {
            let mut per: BTreeMap<(ItemId, Location), u64> = BTreeMap::new();
            for h in c.holdings.iter().filter(|h| h.variant.is_empty() && !h.bound && places.contains(&h.location)) {
                *per.entry((h.item_id, h.location)).or_insert(0) += h.quantity;
            }
            for ((item, location), quantity) in per {
                *pool.entry(item).or_insert(0) += quantity;
                holders.entry(item).or_default().push(StockHolder { character: c.name.clone(), location, quantity });
            }
        }
        let known: Vec<(String, HashSet<u32>)> = characters.iter().map(|c| (c.name.clone(), c.known_recipe_set())).collect();
        // Units already on auction, per item: with what is in the bags, banks
        // and mail, the product the player already has to sell.
        let mut on_sale: BTreeMap<ItemId, u64> = BTreeMap::new();
        for c in &characters {
            for (item, n) in c.stock(&[Location::Auctions]) {
                *on_sale.entry(item).or_insert(0) += n;
            }
        }

        let mut out = Vec::new();
        let mut sales: Vec<(ItemId, u64, Copper)> = Vec::new();
        for (&item, &quantity) in &pool {
            let quote = book.quote(item);
            let info = book.item(item);
            let sold = quote.and_then(|q| q.sold_per_day).filter(|s| *s > 0.0);
            // After the cut and the deposits expected to be lost on listings
            // that expire and are posted again.
            let sell_net = book.net_sale_value(item, quantity);
            // The rule every page uses: the user's share of the sales, or
            // more when ours are a larger part of what is on sale.
            let listed_now = quote.map(|q| q.quantity).unwrap_or(0);
            let days_to_sell = capital_core::liquidity::days_to_sell(quantity, sold, listed_now, settings.market_share);
            let vendor_value = info.and_then(|i| i.vendor_sell).filter(|v| *v > 0).map(|v| v.saturating_mul(quantity as i64));

            // The best recipe that uses it, among those someone knows.
            let mut best: Option<CraftAdvice> = None;
            for r in recipes.iter().filter(|r| r.reagents.iter().any(|g| g.item_id == item)) {
                let Some(crafter) = known
                    .iter()
                    .filter(|(_, k)| r.is_known_by(k))
                    .max_by_key(|(name, _)| holders.get(&item).map(|hs| hs.iter().filter(|h| &h.character == name).map(|h| h.quantity).sum::<u64>()).unwrap_or(0))
                else {
                    continue;
                };
                let Some(e) = evaluate(&book, r, true, &settings.crafting) else { continue };
                if !e.complete {
                    continue;
                }
                // A product nobody is seen buying is no advice, however good
                // its price looks.
                let Some(product_sold) = e.sold_per_day.filter(|s| *s > 0.0) else { continue };
                // Already more on sale than a week of sales: no room.
                let listed = book.quote(e.product_id).map(|q| q.quantity as f64).unwrap_or(0.0);
                if listed / product_sold > MAX_LISTED_DAYS {
                    continue;
                }
                // How many crafts this material supports, within the user's
                // share of two days of the product's sales (the planner's
                // rule) and what the cooldown allows.
                let per_craft = e.reagents.iter().find(|g| g.item_id == item).map(|g| u64::from(g.quantity.max(1))).unwrap_or(1);
                let share = settings.market_share.clamp(0.01, 1.0);
                // The product the player already has to sell takes its share
                // of the demand first.
                let have = (pool.get(&e.product_id).copied().unwrap_or(0) + on_sale.get(&e.product_id).copied().unwrap_or(0)) as f64;
                let room = product_sold * CRAFT_DAYS * share - have;
                if have > 0.0 && room < e.expected_yield.max(1.0) {
                    continue;
                }
                let cap = (room / e.expected_yield.max(1.0)).floor().max(1.0) as u64;
                let mut crafts = (quantity / per_craft).min(cap);
                if let Some(cd) = r.cooldown_secs.filter(|c| *c > 0) {
                    crafts = crafts.min((7 * 86_400 / u64::from(cd)).max(1));
                }
                if crafts == 0 {
                    continue;
                }
                // Owned materials count at what selling them would net,
                // missing ones at their purchase price.
                let mut cost: Copper = 0;
                let mut needs_buying = false;
                for g in &e.reagents {
                    let need = u64::from(g.quantity.max(1)) * crafts;
                    let owned = pool.get(&g.item_id).copied().unwrap_or(0) >= need;
                    let unit = if owned { book.craft_material_value(g.item_id).or(g.unit_cost) } else { g.unit_cost };
                    cost = cost.saturating_add(unit.unwrap_or(0).saturating_mul(i64::from(g.quantity)));
                    needs_buying |= !owned;
                }
                // The more of it put on sale, the lower it sells: on average
                // half the drop at the cap.
                let impact = IMPACT_AT_CAP * (crafts as f64 / cap as f64) * 0.5;
                let revenue = (e.revenue_net as f64 * (1.0 - impact)).round() as Copper;
                let gain = revenue - cost;
                let total = gain.saturating_mul(crafts as i64);
                // Not worth the effort for crumbs: at least 50 silver and 3 %
                // over selling the material.
                if gain <= 0 || total < MIN_CRAFT_GAIN.max((sell_net.unwrap_or(0) as f64 * 0.03) as i64) {
                    continue;
                }
                let crafter_has: u64 = holders.get(&item).map(|hs| hs.iter().filter(|h| h.character == crafter.0).map(|h| h.quantity).sum()).unwrap_or(0);
                let ship = crafter_has < per_craft * crafts;
                let candidate = CraftAdvice {
                    spell_id: r.spell_id,
                    recipe: r.name.clone(),
                    product_name: e.product_name.clone(),
                    crafter: crafter.0.clone(),
                    ship_to_crafter: ship,
                    gain_per_craft: gain,
                    crafts,
                    total_gain: total,
                    needs_buying,
                    product_sold_per_day: product_sold,
                    material_used: (per_craft * crafts).min(quantity),
                };
                if best.as_ref().map(|b| candidate.total_gain > b.total_gain).unwrap_or(true) {
                    best = Some(candidate);
                }
            }

            // Nobody seen buying it: no sale to advise, whatever its price.
            let sellable = sell_net.filter(|v| *v > 0 && days_to_sell.is_some_and(|d| d <= MAX_DAYS_TO_SELL));
            let (action, value) = if let Some(c) = &best {
                // Crafting adds its gain to what the materials are worth.
                ("craft", c.total_gain.saturating_add(sell_net.unwrap_or(0)))
            } else if let (Some(v), Some(net)) = (vendor_value, sell_net.filter(|_| sold.is_some())) {
                // The vendor wins only against a real auction price: an item
                // nobody lists or buys (a rare recipe, a material sold out)
                // is kept, not given away.
                if v >= net { ("vendor", v) } else if let Some(v) = sellable { ("sell", v) } else { ("keep", sell_net.unwrap_or(v)) }
            } else if let Some(v) = sellable {
                ("sell", v)
            } else {
                ("keep", sell_net.or(vendor_value).unwrap_or(0))
            };
            if value <= 0 && best.is_none() {
                continue;
            }
            // Sold at auction: the length of the auction and how soon it
            // sells, the margin being what the sale brings over a merchant.
            if action == "sell" {
                let net_unit = sell_net.map(|v| v / quantity.max(1) as Copper).unwrap_or(0);
                let vendor = info.and_then(|i| i.vendor_sell).unwrap_or(0);
                sales.push((item, quantity, net_unit - vendor));
            }
            out.push(StockAdvice {
                item_id: item,
                name: book.name(item),
                quantity,
                holders: holders.remove(&item).unwrap_or_default(),
                action: action.into(),
                sell_net,
                vendor_value,
                days_to_sell,
                craft: best,
                value,
                duration: None,
                sell_hours: None,
                speed: None,
                outcome: None,
                wait_tenths: None,
            });
        }
        // What each sale brings, as a range, and whether waiting pays.
        let bands = self.bands(market)?;
        let none = capital_core::calibration::PriceBands::default();
        let price = bands.price_ok().unwrap_or(&none);
        let draws = capital_core::outcome::Draws::new(capital_core::outcome::SCENARIOS, capital_core::outcome::SEED, price.rho);
        for (item, quantity, margin) in sales {
            let (outcome, _) = capital_core::outcome::sale_outcome(&book, price, item, quantity, &draws);
            let wait = capital_core::outcome::wait_odds(&book, price, item, &draws).map(capital_core::outcome::tenths);
            if let Some(line) = out.iter_mut().find(|l| l.item_id == item) {
                line.outcome = Some(outcome);
                line.wait_tenths = wait;
            }
            let Some(a) = self.sell_advice(market, &book, item, quantity, 0.0, margin, now)? else { continue };
            if let Some(line) = out.iter_mut().find(|l| l.item_id == item) {
                line.duration = Some(a.duration_hours);
                line.sell_hours = a.hours_p50;
                line.speed = Some(a.speed.as_str().into());
            }
        }
        out.sort_by_key(|a| std::cmp::Reverse(a.value));
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    use capital_core::character::Holding;
    use capital_sources::http::MockClient;

    #[test]
    fn advises_every_owned_material_across_characters() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();

        // An alt with herbs in the bank and no recipes.
        let mut alt = e.characters().unwrap().remove(0);
        alt.id = "Player-alt".into();
        alt.name = "Herbalist (demo)".into();
        alt.known_recipes.clear();
        alt.holdings = vec![Holding {
            item_id: 900_002,
            variant: String::new(),
            quantity: 200,
            location: Location::Bank,
            bound: false,
            listed_unit_price: None,
            expires_at: None,
            listed_house: None,
        }];
        alt.money_log.clear();
        e.db().upsert_character(&alt).unwrap();
        // The crafter holds none of it herself: whatever she crafts, the
        // herbs must reach her first.
        for mut c in e.characters().unwrap().into_iter().filter(|c| c.id != "Player-alt") {
            c.holdings.retain(|h| h.item_id != 900_002);
            e.db().upsert_character(&c).unwrap();
        }

        let advice = e.stock_advice(&market, now).unwrap();
        assert!(!advice.is_empty());
        // What selling nets is the price every decision expects (drawn
        // toward the usual price when above it), not today's ask, after the
        // cut and the deposits expected to be lost.
        let settings = e.settings().unwrap();
        let (_, book) = crate::analysis::book_for(&e.db(), &settings, &market).unwrap().unwrap();
        for a in &advice {
            assert_eq!(a.sell_net, book.net_sale_value(a.item_id, a.quantity), "{}", a.name);
            if let Some(net) = book.net_sell_price(a.item_id) {
                assert!(a.sell_net.unwrap() <= net * a.quantity as i64, "{}", a.name);
            }
        }
        assert!(advice.windows(2).all(|w| w[0].value >= w[1].value), "most valuable first");
        assert!(advice.iter().all(|a| ["craft", "sell", "vendor", "keep"].contains(&a.action.as_str())));

        let sunthistle = advice.iter().find(|a| a.item_id == 900_002).unwrap();
        assert!(sunthistle.quantity >= 200, "the alt's bank counts");
        assert!(sunthistle.holders.iter().any(|h| h.character == "Herbalist (demo)" && h.location == Location::Bank));
        if let Some(c) = &sunthistle.craft {
            assert_eq!(c.crafter, "Liraen (demo)", "only she knows the recipes");
            assert!(c.gain_per_craft > 0 && c.crafts > 0 && c.total_gain == c.gain_per_craft * c.crafts as i64);
            assert!(c.ship_to_crafter, "it is all in the alt's bank");
        }
        let essence = advice.iter().find(|a| a.item_id == 900_010).unwrap();
        assert_ne!(essence.action, "craft", "a few coppers of gain are not advised");
        // Crafts advised only when they beat selling the materials, and only
        // as many as the user's share of one long auction of the product's
        // sales.
        for a in advice.iter().filter(|a| a.action == "craft") {
            let c = a.craft.as_ref().unwrap();
            assert!(c.gain_per_craft > 0);
            assert!(c.product_sold_per_day > 0.0, "no advice without sales data");
            assert!(c.crafts as f64 <= (c.product_sold_per_day * CRAFT_DAYS * 0.10).max(1.0), "{} crafts for {}/day", c.crafts, c.product_sold_per_day);
        }
        // A sale is advised only where the market is seen buying, within two
        // weeks by the rule every page uses.
        for a in advice.iter().filter(|a| a.action == "sell") {
            assert!(a.days_to_sell.is_some_and(|d| d <= 14.0), "{}: {:?}", a.name, a.days_to_sell);
            let q = book.quote(a.item_id).unwrap();
            assert_eq!(a.days_to_sell, capital_core::liquidity::days_to_sell(a.quantity, q.sold_per_day, q.quantity, settings.market_share));
        }
        for a in advice.iter().filter(|a| a.action == "craft") {
            let c = a.craft.as_ref().unwrap();
            assert!(c.material_used > 0 && c.material_used <= a.quantity);
        }
        // The vendor is advised only against a real auction price.
        for a in advice.iter().filter(|a| a.action == "vendor") {
            assert!(a.sell_net.is_some(), "{}", a.name);
        }
        // A material sold by vendors for more than the auction pays.
        let vial = advice.iter().find(|a| a.item_id == 900_003);
        if let Some(v) = vial {
            assert!(v.action != "sell" || v.vendor_value.unwrap_or(0) < v.sell_net.unwrap_or(0));
        }
    }
}
