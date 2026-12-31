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
//!
//! Beside the advice, what the units held were bought for (the ledger's
//! FIFO lots still open) against what a unit nets today: it only informs,
//! what was paid is sunk and the advice weighs today's options alone.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::character::Location;
use capital_core::crafting::evaluate;
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::{ItemId, Timestamp};

use crate::analysis::{book_for, offered_recipes};
use crate::i18n::trf;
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
    /// Some source tells its sales a day at this house, be it none: without
    /// one, that nobody buys it is not known.
    #[serde(default)]
    pub sales_known: bool,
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
    /// What the units held were bought for: their average price and the
    /// units a purchase accounts for (the ledger's FIFO lots still open,
    /// the newest first); what a unit nets today (at auction after the cut
    /// and the deposits, or a merchant's price when that is more); and the
    /// difference over those units. None when no purchase is known.
    #[serde(default)]
    pub paid_unit: Option<Copper>,
    #[serde(default)]
    pub paid_units: u64,
    #[serde(default)]
    pub net_unit: Option<Copper>,
    #[serde(default)]
    pub paid_diff: Option<Copper>,
    /// Essences sold converted first, when that nets more (lesser combined
    /// three by three, or a greater split: [`capital_core::disenchant::essence_sale`]):
    /// the sale's `value` counts it, `sell_net` stays what selling them as
    /// they are nets; how, in words.
    #[serde(default)]
    pub convert_text: Option<String>,
    /// Why its chance of selling is the player's own (the sell advice's
    /// `personal`), when it is.
    #[serde(default)]
    pub personal: Option<String>,
    /// The units held that a path to 300 or the next raid nights take, in
    /// words: they are out of `quantity`, never advised for sale (sold,
    /// the app would have them bought again: `crate::kept`). When they
    /// take them all the advice is to keep them.
    #[serde(default)]
    pub path_text: Option<String>,
    /// A craft of a product that today's plan already makes as many of as
    /// a day sells: the units the plan makes. The craft is for tomorrow,
    /// and `path_text` says so.
    #[serde(default)]
    pub after_plan: Option<u64>,
}

/// What the plan of the day does with the stock: the units its crafts take
/// from it, and the units of each product they make.
#[derive(Clone, Debug, Default)]
pub struct PlanUse {
    pub taken: HashMap<ItemId, u64>,
    pub made: HashMap<ItemId, f64>,
}

impl PlanUse {
    pub fn of(plan: Option<&capital_core::planner::ProductionPlan>) -> Self {
        let mut out = Self::default();
        if let Some(p) = plan {
            out.taken = p.from_stock.iter().copied().collect();
            for c in &p.crafts {
                *out.made.entry(c.product_id).or_insert(0.0) += c.units;
            }
        }
        out
    }
}

/// [`Engine::held_costs`] on a store in hand.
pub(crate) fn held_costs(db: &capital_store::Store) -> Result<BTreeMap<ItemId, capital_core::ledger::HeldCost>> {
    let entries = db.ledger(i64::MIN / 2, i64::MAX / 2)?;
    let mut held: BTreeMap<ItemId, u64> = BTreeMap::new();
    for c in db.characters()?.iter().filter(|c| !c.profile_only()) {
        for (item, n) in c.stock(&[Location::Bags, Location::Bank, Location::Mail, Location::Auctions]) {
            *held.entry(item).or_insert(0) += n;
        }
    }
    Ok(capital_core::ledger::held_cost(&entries, &held))
}

impl Engine {
    /// What the units the characters hold (bags, bank, mail, on auction)
    /// were bought for, by item: the ledger's FIFO lots still open
    /// ([`capital_core::ledger::held_cost`]).
    pub fn held_costs(&self) -> Result<BTreeMap<ItemId, capital_core::ledger::HeldCost>> {
        held_costs(&self.db())
    }

    /// The advice on what is held beyond what the production plan takes
    /// from stock: the units the plan's crafts use are the plan's, never
    /// advised for sale as well.
    pub fn stock_advice(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<StockAdvice>> {
        self.stock_advice_except(market, now, &PlanUse::of(self.addon_plan(market, None).ok().as_ref()))
    }

    /// The advice on what is held less what `plan` takes. A craft of what
    /// the plan already makes for the day is said to be for tomorrow: the
    /// day's sales are the plan's.
    pub fn stock_advice_except(&self, market: &MarketKey, now: Timestamp, plan: &PlanUse) -> Result<Vec<StockAdvice>> {
        let settings = self.settings()?;
        let paid = self.held_costs().unwrap_or_default();
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else { return Ok(Vec::new()) };
        let characters: Vec<_> = db.characters()?.into_iter().filter(|c| c.trades_in(market) && !c.profile_only()).collect();
        let recipes = offered_recipes(&db, &settings)?;
        let paces = crate::refresh::own_paces(&db, market, now)?;
        let tries = crate::own_auctions::expired_tries(&db, now)?;
        drop(db);
        // The price held while someone sells an item low, for the holder who
        // tried it least (the price its post is written at).
        let house = market.id();
        let held_price = |item: ItemId| {
            let holds = |c: &&capital_core::character::Character| c.holdings.iter().any(|h| h.item_id == item && !h.bound && h.location != Location::Auctions);
            let least = characters.iter().filter(holds).map(|c| tries.get(&(c.id.clone(), house.clone(), item)).copied().unwrap_or(0)).min().unwrap_or(0);
            book.held_price(item, least)
        };
        let kept = self.kept_units(market, &characters, now)?;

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
        for (item, n) in &plan.taken {
            if let Some(q) = pool.get_mut(item) {
                *q = q.saturating_sub(*n);
            }
        }
        pool.retain(|_, q| *q > 0);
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
        let mut sales: Vec<(ItemId, u64, Option<Copper>, Copper)> = Vec::new();
        for (&item, &quantity) in &pool {
            // (Nor is an item the player never wants offered.)
            if settings.excluded_items.contains(&item) {
                continue;
            }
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
            let mut after_plan = None;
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
                // How many crafts this material supports, within two days of
                // the product's sales the user can count on (the planner's
                // rule: its share, or its own pace when it sells more) and
                // what the cooldown allows.
                let per_craft = e.reagents.iter().find(|g| g.item_id == item).map(|g| u64::from(g.quantity.max(1))).unwrap_or(1);
                let share = settings.market_share.clamp(0.01, 1.0);
                // The product the player already has to sell takes its share
                // of the demand first.
                let have = (pool.get(&e.product_id).copied().unwrap_or(0) + on_sale.get(&e.product_id).copied().unwrap_or(0)) as f64;
                let room = capital_core::velocity::day_room(product_sold, share, paces.get(&e.product_id).copied()) * CRAFT_DAYS - have;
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
                // What is held counts toward the crafts' reagents first, at
                // what selling it would net; only the rest is bought, at its
                // purchase price.
                let mut cost: Copper = 0;
                let mut needs_buying = false;
                for g in &e.reagents {
                    let need = u64::from(g.quantity.max(1)) * crafts;
                    let held = pool.get(&g.item_id).copied().unwrap_or(0).min(need);
                    let own = book.craft_material_value(g.item_id).or(g.unit_cost).unwrap_or(0);
                    let bought = g.unit_cost.unwrap_or(0);
                    let total = own.saturating_mul(held as Copper).saturating_add(bought.saturating_mul((need - held) as Copper));
                    cost = cost.saturating_add((total as f64 / crafts as f64).round() as Copper);
                    needs_buying |= held < need;
                }
                // The more of it put on sale, the lower it sells: on average
                // half the drop at the cap.
                let impact = IMPACT_AT_CAP * (crafts as f64 / cap as f64) * 0.5;
                // (The product halfway to its usual price when that is lower:
                // a craft that pays at today's only is the plan's to say.)
                if e.only_today {
                    continue;
                }
                let revenue = (e.shown_takings() as f64 * (1.0 - impact)).round() as Copper;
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
                    let made = plan.made.get(&e.product_id).copied().unwrap_or(0.0);
                    after_plan = (made > 0.0 && room - made < crafts as f64 * e.expected_yield).then_some(made.round() as u64);
                }
            }

            // What a path to 300 or the next raid nights take is not sold:
            // the app would have it bought again. (The best craft keeps
            // what it uses.)
            let mut path_text = None;
            let mut all_kept = false;
            let (quantity, sell_net, days_to_sell, vendor_value) = match kept.get(&item) {
                Some(k) => {
                    let left = quantity.saturating_sub(k.units()).max(best.as_ref().map_or(0, |b| b.material_used)).min(quantity);
                    all_kept = left == 0;
                    let on_path = k.path.min(quantity - left);
                    let raid = quantity - left - on_path;
                    path_text = kept_words(&settings, on_path, &k.professions, raid, all_kept);
                    if all_kept {
                        (quantity, sell_net, days_to_sell, vendor_value)
                    } else {
                        (left, book.net_sale_value(item, left), capital_core::liquidity::days_to_sell(left, sold, listed_now, settings.market_share), vendor_value.map(|v| v / quantity as Copper * left as Copper))
                    }
                }
                None => (quantity, sell_net, days_to_sell, vendor_value),
            };

            if let Some(n) = after_plan.filter(|_| !all_kept) {
                let tomorrow = trf(&settings, "Il piano di oggi ne crea già {n}: queste sono per domani.", "Today's plan already makes {n}: these are for tomorrow.", &[("n", &n)]);
                path_text = Some(path_text.map_or(tomorrow.clone(), |p| format!("{tomorrow} {p}")));
            }

            // Nobody seen buying it: no sale to advise, whatever its price.
            let sellable = sell_net.filter(|v| *v > 0 && days_to_sell.is_some_and(|d| d <= MAX_DAYS_TO_SELL));
            let (action, value) = if all_kept {
                ("keep", sell_net.or(vendor_value).unwrap_or(0))
            } else if let Some(c) = &best {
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
            // Essences sold converted first, when that nets more: the
            // sale is worth that, and says how; more than a merchant pays
            // too, though as they are they net less (sold converted, then).
            let mut action = action;
            let mut value = value;
            let mut convert_text = None;
            let mut converted_unit = None;
            if action == "sell" || action == "vendor" {
                if let Some(es) = capital_core::disenchant::essence_sale(item, quantity, |id, n| book.net_sale_value(id, n)).filter(|es| action == "sell" || es.net > value) {
                    if action == "vendor" {
                        action = "sell";
                        converted_unit = Some(es.net / quantity.max(1) as Copper);
                    }
                    value = value.max(es.net);
                    convert_text = Some(crate::analysis::essence_sale_words(&settings, &book.name(es.item_id), &es));
                }
            }
            // Sold at auction: the length of the auction and how soon it
            // sells, the margin being what the sale brings over a merchant.
            if action == "sell" {
                let held = held_price(item);
                let net_unit = held.map(|p| book.fees.net_of_cut(p)).or(converted_unit).or_else(|| book.net_sell_price(item)).unwrap_or(0);
                let vendor = info.and_then(|i| i.vendor_sell).unwrap_or(0);
                sales.push((item, quantity, held, net_unit - vendor));
            }
            // What the units held were bought for, against what one nets
            // today: it informs, the advice above does not weigh it.
            let auction_unit = sell_net.filter(|v| *v > 0).map(|v| v / quantity.max(1) as Copper);
            let vendor_unit = info.and_then(|i| i.vendor_sell).filter(|v| *v > 0);
            let net_unit = match (auction_unit, vendor_unit) {
                (Some(a), Some(v)) => Some(a.max(v)),
                (a, v) => a.or(v),
            };
            let (paid_unit, paid_units) = paid.get(&item).map_or((None, 0), |h| (Some(h.unit_cost), h.units.min(quantity)));
            let paid_diff = match (paid_unit, net_unit) {
                (Some(p), Some(n)) if paid_units > 0 => Some((n - p).saturating_mul(paid_units as Copper)),
                _ => None,
            };
            out.push(StockAdvice {
                item_id: item,
                name: book.name(item),
                quantity,
                holders: holders.remove(&item).unwrap_or_default(),
                action: action.into(),
                sell_net,
                vendor_value,
                days_to_sell,
                sales_known: quote.is_some_and(|q| q.sold_per_day.is_some()),
                craft: best,
                value,
                duration: None,
                sell_hours: None,
                speed: None,
                outcome: None,
                wait_tenths: None,
                paid_unit: paid_unit.filter(|_| paid_units > 0),
                paid_units,
                net_unit,
                paid_diff,
                convert_text,
                personal: None,
                path_text,
                after_plan: after_plan.filter(|_| action == "craft"),
            });
        }
        // What each sale brings, as a range, and whether waiting pays.
        let bands = self.bands(market)?;
        let none = capital_core::calibration::PriceBands::default();
        let price = bands.price_ok().unwrap_or(&none);
        let draws = capital_core::outcome::Draws::new(capital_core::outcome::SCENARIOS, capital_core::outcome::SEED, price.rho);
        for (item, quantity, held, margin) in sales {
            let (outcome, _) = capital_core::outcome::sale_outcome(&book, price, item, quantity, &draws);
            let wait = capital_core::outcome::wait_odds(&book, price, item, &draws).map(capital_core::outcome::tenths);
            if let Some(line) = out.iter_mut().find(|l| l.item_id == item) {
                line.outcome = Some(outcome);
                line.wait_tenths = wait;
            }
            let Some(a) = self.sell_advice(market, &book, item, quantity, held, margin, now)? else { continue };
            if let Some(line) = out.iter_mut().find(|l| l.item_id == item) {
                line.duration = Some(a.duration_hours);
                line.sell_hours = a.hours_p50;
                line.speed = Some(a.speed.as_str().into());
                line.personal = a.personal;
            }
        }
        out.sort_by_key(|a| std::cmp::Reverse(a.value));
        Ok(out)
    }
}

/// What the units kept are for, in a sentence or two: `path` units for
/// the paths of `professions`, `raid` for the next raid nights; `all`: no
/// other is held. `None` when none is kept.
fn kept_words(settings: &crate::Settings, path: u64, professions: &[String], raid: u64, all: bool) -> Option<String> {
    let professions = professions.join(", ");
    let nights = crate::raid_night::STOCK_NIGHTS;
    let more = |n: u64| trf(settings, "Altre {n} servono alle prossime {nights} serate di raid.", "{n} more are for your next {nights} raid nights.", &[("n", &n), ("nights", &nights)]);
    let first = match (path > 0, all) {
        (true, true) => trf(settings, "Tienila: serve al percorso a 300 ({professions}).", "Keep it: the path to 300 uses it ({professions}).", &[("professions", &professions)]),
        (true, false) => trf(settings, "Altre {n} servono al percorso a 300 ({professions}).", "{n} more are for the path to 300 ({professions}).", &[("n", &path), ("professions", &professions)]),
        (false, true) if raid > 0 => return Some(trf(settings, "Tienila: serve alle prossime {nights} serate di raid.", "Keep it: your next {nights} raid nights use it.", &[("nights", &nights)])),
        _ => return (raid > 0).then(|| more(raid)),
    };
    Some(if raid > 0 { format!("{first} {}", more(raid)) } else { first })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    use capital_core::character::Holding;
    use capital_sources::http::MockClient;

    /// The path to 300 has the player buy its materials: the ones held are
    /// never advised for sale, and the page says what they are for.
    #[test]
    fn what_a_path_to_300_takes_is_not_advised_for_sale() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let characters: Vec<_> = e.db().characters().unwrap().into_iter().filter(|c| c.trades_in(&market) && !c.profile_only()).collect();
        // Every material the paths would buy, 5 units in the first one's
        // bags; of every product so many are on auction already that no
        // craft is advised.
        let mut c = characters[0].clone();
        let in_bags = c.holdings.iter().find(|h| h.location == Location::Bags && h.variant.is_empty() && !h.bound).unwrap().clone();
        let wanted: Vec<u32> = e.leveling_paths(&market, Some(&c.id)).unwrap().iter().flat_map(|v| v.shopping.iter().map(|s| s.item_id)).collect();
        assert!(!wanted.is_empty(), "the demo character has a path with something to buy");
        c.holdings.extend(wanted.iter().map(|item| Holding { item_id: *item, quantity: 5, ..in_bags.clone() }));
        let products: Vec<u32> = crate::analysis::merged_recipes(&e.db()).unwrap().iter().map(|r| r.product_id).collect();
        c.holdings.extend(products.iter().map(|item| Holding { item_id: *item, quantity: 1_000_000, location: Location::Auctions, ..in_bags.clone() }));
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();
        let characters = e.db().characters().unwrap();
        let uses = e.kept_units(&market, &characters, now).unwrap();
        assert!(wanted.iter().any(|i| uses.contains_key(i)));
        let mut said = 0;
        let advice = e.stock_advice_except(&market, now, &PlanUse::default()).unwrap();
        for a in &advice {
            let Some(crate::kept::Kept { path: n, professions, .. }) = uses.get(&a.item_id).filter(|k| k.path > 0) else { continue };
            let held: u64 = characters.iter().map(|c| c.stock(&[Location::Bags, Location::Bank, Location::Mail]).get(&a.item_id).copied().unwrap_or(0)).sum();
            if a.action == "sell" || a.action == "vendor" {
                assert!(a.quantity + n <= held, "{}: {} of {held} for sale, {n} on the path", a.name, a.quantity);
            }
            if a.action == "keep" {
                assert!(a.path_text.as_deref().is_some_and(|t| t.contains(&professions[0])), "{}: {:?}", a.name, a.path_text);
                said += 1;
            }
        }
        assert!(said > 0, "{:?}", advice.iter().map(|a| (&a.name, a.quantity, &a.action)).collect::<Vec<_>>());
    }

    /// The day's sales of a product are the plan's: a craft of the same from
    /// what is left is for tomorrow, and the page and the game say so.
    #[test]
    fn a_craft_the_plan_already_makes_is_said_to_be_for_tomorrow() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let mut s = e.settings().unwrap();
        s.language = "en".into();
        e.save_settings(&s).unwrap();
        let market = e.active_market().unwrap();
        let alone = e.stock_advice_except(&market, now, &PlanUse::default()).unwrap();
        let first = alone.iter().find(|a| a.action == "craft").expect("a craft from what is held");
        let craft = first.craft.clone().unwrap();
        assert_eq!(first.after_plan, None, "no plan: it is for now");
        let product = e.db().recipes().unwrap().into_iter().find(|r| r.spell_id == craft.spell_id).unwrap().product_id;
        // The plan makes a day's worth of it, from other stock.
        let plan = PlanUse { taken: HashMap::new(), made: HashMap::from([(product, craft.crafts as f64)]) };
        let after = e.stock_advice_except(&market, now, &plan).unwrap();
        let a = after.iter().find(|a| a.item_id == first.item_id).unwrap();
        assert_eq!((a.action.as_str(), a.after_plan), ("craft", Some(craft.crafts)), "still kept for it: sold, it would be bought again");
        let words = format!("Today's plan already makes {}: these are for tomorrow.", craft.crafts);
        assert!(a.path_text.as_deref().is_some_and(|t| t.starts_with(&words)), "{:?}", a.path_text);
        // A plan that makes something else changes nothing.
        let other = PlanUse { taken: HashMap::new(), made: HashMap::from([(1, 50.0)]) };
        assert!(e.stock_advice_except(&market, now, &other).unwrap().iter().all(|a| a.after_plan.is_none()));
    }

    /// "Nobody is buying it" is of a house whose sales are known: with no
    /// source for them, that they are none is not said.
    #[test]
    fn sales_that_no_source_tells_are_not_said_to_be_none() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let known = |now| e.stock_advice(&market, now).unwrap().iter().find(|a| a.item_id == 900_010).unwrap().sales_known;
        assert!(known(now));
        for (sold, said) in [(None, false), (Some(0.0), true)] {
            let mut snap = e.db().latest_snapshot(&market).unwrap().unwrap();
            snap.taken_at += 60;
            for q in snap.quotes.iter_mut().filter(|q| q.item_id == 900_010) {
                q.sold_per_day = sold;
            }
            let at = snap.taken_at;
            e.db().insert_snapshot(&snap, at).unwrap();
            assert_eq!(known(at), said, "{sold:?} a day");
        }
    }

    #[test]
    fn what_the_units_held_cost_sits_beside_what_they_net_today() {
        use capital_core::ledger::EntryKind;
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let before = e.stock_advice(&market, now).unwrap();
        let essence = before.iter().find(|a| a.item_id == 900_010).unwrap().clone();
        assert_eq!((essence.paid_unit, essence.paid_units, essence.paid_diff), (None, 0, None), "nothing bought: nothing said");
        // Bought at 14s, then more at 10s, some of the first sold: what is
        // held is the newest units still open.
        let who = e.characters().unwrap()[0].id.clone();
        e.add_ledger_entry(&who, EntryKind::Purchase, "Ember Essence (demo)", Some(900_010), 4, -5_600, now - 3 * 86_400, None).unwrap();
        e.add_ledger_entry(&who, EntryKind::Purchase, "Ember Essence (demo)", Some(900_010), 20, -20_000, now - 2 * 86_400, None).unwrap();
        e.add_ledger_entry(&who, EntryKind::Sale, "Ember Essence (demo)", Some(900_010), 4, 6_000, now - 86_400, None).unwrap();
        let after = e.stock_advice(&market, now).unwrap();
        let a = after.iter().find(|a| a.item_id == 900_010).unwrap();
        assert_eq!(a.action, essence.action, "what was paid does not change the advice");
        assert_eq!(a.value, essence.value);
        assert_eq!((a.paid_unit, a.paid_units), (Some(1_000), a.quantity.min(20)), "the units held came from the 10s lot");
        // What a unit nets today: at auction, or a merchant's when more.
        let net = a.net_unit.unwrap();
        let auction = a.sell_net.filter(|v| *v > 0).map(|v| v / a.quantity as i64);
        let vendor = a.vendor_value.map(|v| v / a.quantity as i64);
        assert_eq!(Some(net), auction.max(vendor));
        assert_eq!(a.paid_diff, Some((net - 1_000) * a.paid_units as i64));
        // The addon gets the same price paid, for its tooltip.
        let payload = e.addon_payload(&market, None, &[], now).unwrap();
        let (_, cost, units) = payload.paid.iter().find(|(i, _, _)| *i == 900_010).copied().unwrap();
        assert_eq!(cost, 1_000);
        assert!(units >= a.paid_units && units <= 20);
    }

    #[test]
    fn essences_held_are_sold_combined_when_that_nets_more() {
        use capital_core::auctions::{PriceQuote, SourceKind};
        use capital_core::disenchant::{GREATER_ETERNAL, LESSER_ETERNAL};
        use capital_core::item::ItemInfo;
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let quote = |item: u32, price: i64| PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: price,
            market_value: price,
            median: price,
            quantity: 20,
            auctions: 5,
            sold_per_day: Some(40.0),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: vec![],
        };
        {
            let mut db = e.db();
            db.upsert_items(&[ItemInfo::named(LESSER_ETERNAL, "Lesser Eternal Essence"), ItemInfo::named(GREATER_ETERNAL, "Greater Eternal Essence")], now).unwrap();
            let mut snapshot = db.latest_snapshot(&market).unwrap().unwrap();
            // A Lesser at 1g, a Greater at 4g: three combined fetch more.
            snapshot.quotes.extend([quote(LESSER_ETERNAL, 10_000), quote(GREATER_ETERNAL, 40_000)]);
            snapshot.taken_at = now + 60;
            snapshot.source = SourceKind::Demo;
            db.insert_snapshot(&snapshot, now + 60).unwrap();
            let mut c = db.characters().unwrap().remove(0);
            c.holdings.push(Holding { item_id: LESSER_ETERNAL, variant: String::new(), quantity: 7, location: Location::Bank, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None });
            db.upsert_character(&c).unwrap();
        }
        let advice = e.stock_advice(&market, now + 120).unwrap();
        let a = advice.iter().find(|a| a.item_id == LESSER_ETERNAL).expect("the Lesser held");
        assert_eq!(a.action, "sell");
        let settings = e.settings().unwrap();
        let (_, book) = crate::analysis::book_for(&e.db(), &settings, &market).unwrap().unwrap();
        let combined = book.net_sale_value(GREATER_ETERNAL, 2).unwrap() + book.net_sale_value(LESSER_ETERNAL, 1).unwrap();
        assert!(combined > a.sell_net.unwrap());
        assert_eq!(a.value, combined, "two Greater and one Lesser");
        let text = a.convert_text.as_deref().expect("said");
        assert!(text.starts_with("Combine them before selling (right-click): 2 Greater Eternal Essence fetch "), "{text}");
    }

    #[test]
    fn essences_a_merchant_pays_more_for_are_sold_combined_when_that_nets_more_still() {
        use capital_core::auctions::{PriceQuote, SourceKind};
        use capital_core::disenchant::{GREATER_ETERNAL, LESSER_ETERNAL};
        use capital_core::item::ItemInfo;
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let quote = |item: u32, price: i64| PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: price,
            market_value: price,
            median: price,
            quantity: 20,
            auctions: 5,
            sold_per_day: Some(40.0),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: vec![],
        };
        {
            let mut db = e.db();
            // A Lesser nets less at auction (1g less the cut) than a merchant
            // pays (99s); three combined into a Greater (4g) net far more.
            let mut lesser = ItemInfo::named(LESSER_ETERNAL, "Lesser Eternal Essence");
            lesser.vendor_sell = Some(9_900);
            db.upsert_items(&[lesser, ItemInfo::named(GREATER_ETERNAL, "Greater Eternal Essence")], now).unwrap();
            let mut snapshot = db.latest_snapshot(&market).unwrap().unwrap();
            snapshot.quotes.extend([quote(LESSER_ETERNAL, 10_000), quote(GREATER_ETERNAL, 40_000)]);
            snapshot.taken_at = now + 60;
            snapshot.source = SourceKind::Demo;
            db.insert_snapshot(&snapshot, now + 60).unwrap();
            let mut c = db.characters().unwrap().remove(0);
            c.holdings.push(Holding { item_id: LESSER_ETERNAL, variant: String::new(), quantity: 7, location: Location::Bank, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None });
            db.upsert_character(&c).unwrap();
        }
        let advice = e.stock_advice(&market, now + 120).unwrap();
        let a = advice.iter().find(|a| a.item_id == LESSER_ETERNAL).expect("the Lesser held");
        assert!(a.sell_net.unwrap() < a.vendor_value.unwrap(), "as they are, the merchant pays more");
        let settings = e.settings().unwrap();
        let (_, book) = crate::analysis::book_for(&e.db(), &settings, &market).unwrap().unwrap();
        let combined = book.net_sale_value(GREATER_ETERNAL, 2).unwrap() + book.net_sale_value(LESSER_ETERNAL, 1).unwrap();
        assert!(combined > a.vendor_value.unwrap());
        assert_eq!((a.action.as_str(), a.value), ("sell", combined), "combined and sold, not given to a merchant");
        assert!(a.convert_text.as_deref().is_some_and(|t| t.starts_with("Combine them before selling (right-click): 2 Greater Eternal Essence fetch ")), "{:?}", a.convert_text);
    }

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
            auction_id: None,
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
