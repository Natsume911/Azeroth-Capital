//! Accounting: a ledger of auction house transactions (captured from the
//! auction invoices in the mailbox, or entered manually) and realised
//! profit with FIFO cost basis.

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap, VecDeque};

use crate::money::Copper;
use crate::{ItemId, Timestamp};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EntryKind {
    /// Our auction sold. `amount` is the net received (after the cut).
    Sale,
    /// We won/bought an auction. `amount` is negative (money spent).
    Purchase,
    /// Deposit lost on an expired or cancelled auction (negative).
    DepositLost,
    /// Gold spent at an NPC vendor (negative).
    VendorPurchase,
    /// Gold received from an NPC vendor.
    VendorSale,
    /// Anything else the player records.
    Manual,
    /// Units made by a craft (no money moves). `note` names the batch the
    /// reagents of the same craft carry: their cost becomes this lot's.
    Crafted,
    /// Reagents a craft used up (no money moves), with the same `note` as
    /// the batch's `Crafted` entry.
    Consumed,
    /// Money received for an enchanting service (the addon's `services`):
    /// income, with no item and no other player's name.
    Service,
}

impl EntryKind {
    pub fn as_str(self) -> &'static str {
        match self {
            EntryKind::Sale => "sale",
            EntryKind::Purchase => "purchase",
            EntryKind::DepositLost => "deposit_lost",
            EntryKind::VendorPurchase => "vendor_purchase",
            EntryKind::VendorSale => "vendor_sale",
            EntryKind::Manual => "manual",
            EntryKind::Crafted => "crafted",
            EntryKind::Consumed => "consumed",
            EntryKind::Service => "service",
        }
    }

    pub fn parse(s: &str) -> Option<EntryKind> {
        Some(match s {
            "sale" => EntryKind::Sale,
            "purchase" => EntryKind::Purchase,
            "deposit_lost" => EntryKind::DepositLost,
            "vendor_purchase" => EntryKind::VendorPurchase,
            "vendor_sale" => EntryKind::VendorSale,
            "manual" => EntryKind::Manual,
            "crafted" => EntryKind::Crafted,
            "consumed" => EntryKind::Consumed,
            "service" => EntryKind::Service,
            _ => return None,
        })
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LedgerEntry {
    /// Stable id used to de-duplicate repeated captures of the same mail.
    pub id: String,
    pub at: Timestamp,
    pub character_id: String,
    pub kind: EntryKind,
    #[serde(default)]
    pub item_id: Option<ItemId>,
    pub item_name: String,
    pub quantity: u64,
    /// Signed cash flow in copper (+ received, − spent).
    pub amount: Copper,
    /// Auction house cut paid (sales), for reporting.
    #[serde(default)]
    pub fee: Copper,
    #[serde(default)]
    pub counterparty: Option<String>,
    #[serde(default)]
    pub note: Option<String>,
}

/// Builds a stable id for an auction invoice so that the same mail captured
/// twice (the mailbox is re-read every time it is opened) is stored once.
/// The received time is bucketed to the hour because the client only
/// exposes "days left", from which we derive an approximate time.
pub fn invoice_id(character_id: &str, kind: EntryKind, item_name: &str, amount: Copper, approx_at: Timestamp) -> String {
    let hour = approx_at.div_euclid(3_600);
    let raw = format!("{character_id}|{}|{item_name}|{amount}|{hour}", kind.as_str());
    format!("inv-{:016x}", fnv1a(raw.as_bytes()))
}

/// Ledger id of an invoice the addon already keyed (kind, item, quantity,
/// amount, an empty slot, hour and copy number): unique per character.
/// The empty slot held the other player's name until the addon stopped
/// keeping it; a key that still has one is read without it
/// ([`invoice_key_without_name`]), so the same letter keeps the same id.
pub fn invoice_id_from_key(character_id: &str, key: &str) -> String {
    let key = invoice_key_without_name(key);
    format!("inv-{:016x}", fnv1a(format!("{character_id}|{key}").as_bytes()))
}

/// An addon invoice key (`kind|item|n|amount|name|hour#copy`) with the
/// name slot emptied: the base (without the copy number) and the copy
/// number. Read from the right, so an item name with a `|` stays whole.
/// Keys of another form come back as they are, with no copy number.
pub fn invoice_key_without_name(key: &str) -> String {
    match split_invoice_key(key) {
        Some((base, copy)) => format!("{base}#{copy}"),
        None => key.to_string(),
    }
}

/// `(base without the name, copy number)` of an addon invoice key.
pub fn split_invoice_key(key: &str) -> Option<(String, u32)> {
    let (body, copy) = key.rsplit_once('#')?;
    let copy: u32 = copy.parse().ok()?;
    let mut parts = body.rsplitn(3, '|');
    let hour = parts.next()?;
    let _name = parts.next()?;
    let rest = parts.next()?;
    // kind|item|n|amount: three bars at least before the name.
    if rest.matches('|').count() < 3 || hour.parse::<i64>().is_err() {
        return None;
    }
    Some((format!("{rest}||{hour}"), copy))
}

/// The name of a batch of crafts of `spell` begun at `started_at`.
pub fn craft_batch(character_id: &str, spell: u32, started_at: Timestamp) -> String {
    format!("craft-{:016x}", fnv1a(format!("{character_id}|{spell}|{started_at}").as_bytes()))
}

/// The ledger entries of a batch of crafts: each reagent used up
/// (`Consumed`) and the units made (`Crafted`, the average yield), under one
/// batch name so the product takes the reagents' cost. Ids depend on the
/// character, the recipe and when the batch began: a batch that grows
/// replaces its own entries.
pub fn craft_entries(
    character_id: &str,
    started_at: Timestamp,
    at: Timestamp,
    recipe: &crate::recipe::Recipe,
    crafts: u32,
    name_of: impl Fn(ItemId) -> String,
) -> Vec<LedgerEntry> {
    let batch = craft_batch(character_id, recipe.spell_id, started_at);
    let crafts = u64::from(crafts);
    let entry = |suffix: String, kind: EntryKind, item: ItemId, quantity: u64| LedgerEntry {
        id: format!("{batch}-{suffix}"),
        at,
        character_id: character_id.to_string(),
        kind,
        item_id: Some(item),
        item_name: name_of(item),
        quantity,
        amount: 0,
        fee: 0,
        counterparty: None,
        note: Some(format!("batch:{batch}")),
    };
    let mut out: Vec<LedgerEntry> = recipe
        .reagents
        .iter()
        .enumerate()
        .map(|(i, r)| entry(format!("a{i:02}"), EntryKind::Consumed, r.item_id, crafts * u64::from(r.quantity)))
        .collect();
    let made = ((f64::from(recipe.yield_min) + f64::from(recipe.yield_max.max(recipe.yield_min))) / 2.0 * crafts as f64).round() as u64;
    out.push(entry("z".into(), EntryKind::Crafted, recipe.product_id, made.max(crafts * u64::from(recipe.yield_min.max(1)))));
    out
}

/// The 64-bit FNV-1a hash the ledger's ids are made of.
pub fn fnv1a(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in bytes {
        h ^= *b as u64;
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    h
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, Default)]
pub struct ItemPnl {
    pub item_id: Option<ItemId>,
    pub item_name: String,
    pub units_bought: u64,
    pub units_sold: u64,
    pub spent: Copper,
    pub revenue: Copper,
    /// Revenue minus FIFO cost of the units sold. A crafted unit costs what
    /// its craft's reagents cost (their own FIFO lots); units with no
    /// recorded purchase or craft (farmed, looted, made before the addon
    /// counted crafts) have zero cost basis and are counted in
    /// `units_without_cost`.
    pub realized: Copper,
    /// Units made by crafts in the period.
    #[serde(default)]
    pub units_crafted: u64,
    /// Units sold in the period that no purchase or craft accounts for:
    /// their profit is the whole revenue.
    #[serde(default)]
    pub units_without_cost: u64,
    /// Units bought and not yet sold.
    pub open_units: u64,
    pub open_cost: Copper,
}

/// What became of one batch of crafts: its units, what its reagents cost,
/// and the sales of its units so far (FIFO).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, Default)]
pub struct BatchPnl {
    /// The batch's name (`craft-…`, as `craft_entries` gives it).
    pub batch: String,
    pub character_id: String,
    pub at: Timestamp,
    pub item_id: Option<ItemId>,
    pub item_name: String,
    pub units_made: u64,
    /// What the reagents bought for it cost (their FIFO lots).
    pub cost: Copper,
    /// Reagent units it used that no purchase accounts for (your own).
    pub own_reagent_units: u64,
    pub units_sold: u64,
    /// Net received for the units sold.
    pub revenue: Copper,
    /// The cost of the units sold.
    pub cost_of_sold: Copper,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, Default)]
pub struct PnlReport {
    pub from: Timestamp,
    pub to: Timestamp,
    pub income: Copper,
    pub expenses: Copper,
    pub net_cash_flow: Copper,
    pub fees_paid: Copper,
    pub deposits_lost: Copper,
    pub realized_profit: Copper,
    pub items: Vec<ItemPnl>,
    /// Every craft batch made in the period, with its sales up to `to`.
    #[serde(default)]
    pub batches: Vec<BatchPnl>,
}

/// The lots each item still has open, oldest first, by `#id` (or the name
/// in lower case): (units, unit cost, the craft batch they come from; none
/// for a purchase).
type Lots = HashMap<String, VecDeque<(u64, f64, Option<usize>)>>;

/// Profit and loss between `from` and `to` (inclusive). FIFO lots are built
/// from *all* purchases up to `to`, so sales in the period consume older
/// purchases correctly.
pub fn pnl(entries: &[LedgerEntry], from: Timestamp, to: Timestamp) -> PnlReport {
    fifo(entries, from, to).0
}

/// What the units still held of an item were bought for.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct HeldCost {
    /// The units held that a purchase accounts for.
    pub units: u64,
    /// Their average price, and all of it.
    pub unit_cost: Copper,
    pub total: Copper,
}

/// What the units still held of each item were bought for, with `pnl`'s
/// FIFO: sales and crafts take the oldest lots first, so the units still
/// held are the newest of the lots left open; of `held` units (all the
/// characters', wherever they are), those a purchase accounts for and what
/// they cost. Units made by a craft, or that no purchase accounts for
/// (gathered, looted), have no price paid. Items with none are left out.
pub fn held_cost(entries: &[LedgerEntry], held: &BTreeMap<ItemId, u64>) -> BTreeMap<ItemId, HeldCost> {
    let (_, lots) = fifo(entries, Timestamp::MIN, Timestamp::MAX);
    let mut out = BTreeMap::new();
    for (&item, &n) in held {
        let Some(queue) = lots.get(&format!("#{item}")) else { continue };
        let (mut left, mut units, mut cost) = (n, 0u64, 0.0f64);
        for (lot, unit, origin) in queue.iter().rev() {
            if left == 0 {
                break;
            }
            let take = left.min(*lot);
            left -= take;
            if origin.is_none() {
                units += take;
                cost += take as f64 * unit;
            }
        }
        if units > 0 {
            out.insert(item, HeldCost { units, unit_cost: (cost / units as f64).round() as Copper, total: cost.round() as Copper });
        }
    }
    out
}

/// The ledger walked in time order: the report for `from`..`to` and the
/// lots left open at `to`.
fn fifo(entries: &[LedgerEntry], from: Timestamp, to: Timestamp) -> (PnlReport, Lots) {
    let mut sorted: Vec<&LedgerEntry> = entries.iter().filter(|e| e.at <= to).collect();
    sorted.sort_by(|a, b| a.at.cmp(&b.at).then(a.id.cmp(&b.id)));

    let mut report = PnlReport { from, to, ..Default::default() };
    let mut lots: Lots = HashMap::new();
    let mut items: BTreeMap<String, ItemPnl> = BTreeMap::new();
    // Each craft batch: its reagents' cost until its product is entered,
    // then its units' fate.
    let mut pending: HashMap<String, (f64, u64)> = HashMap::new();
    let mut batches: Vec<BatchPnl> = Vec::new();
    // Takes `units` from the oldest lots of `key`: the parts taken (units,
    // their cost, their batch), and the units no lot covered.
    fn take(lots: &mut Lots, key: &str, units: u64) -> (Vec<(u64, f64, Option<usize>)>, u64) {
        let mut remaining = units;
        let mut parts = Vec::new();
        if let Some(queue) = lots.get_mut(key) {
            while remaining > 0 {
                let Some(front) = queue.front_mut() else { break };
                let take = remaining.min(front.0);
                parts.push((take, take as f64 * front.1, front.2));
                front.0 -= take;
                remaining -= take;
                if front.0 == 0 {
                    queue.pop_front();
                }
            }
        }
        (parts, remaining)
    }

    for e in sorted {
        let key = e.item_id.map(|i| format!("#{i}")).unwrap_or_else(|| e.item_name.to_lowercase());
        let in_period = e.at >= from;
        if in_period {
            if e.amount >= 0 {
                report.income += e.amount;
            } else {
                report.expenses -= e.amount;
            }
            report.fees_paid += e.fee;
            if e.kind == EntryKind::DepositLost {
                report.deposits_lost -= e.amount;
            }
        }
        let slot = items.entry(key.clone()).or_insert_with(|| ItemPnl {
            item_id: e.item_id,
            item_name: e.item_name.clone(),
            ..Default::default()
        });
        match e.kind {
            EntryKind::Purchase | EntryKind::VendorPurchase if e.quantity > 0 => {
                let unit = (-e.amount).max(0) as f64 / e.quantity as f64;
                lots.entry(key).or_default().push_back((e.quantity, unit, None));
                if in_period {
                    slot.units_bought += e.quantity;
                    slot.spent += (-e.amount).max(0);
                }
            }
            EntryKind::Sale | EntryKind::VendorSale if e.quantity > 0 => {
                let (parts, uncovered) = take(&mut lots, &key, e.quantity);
                let basis: f64 = parts.iter().map(|p| p.1).sum();
                // The sale's money goes to the batches its units came from,
                // in proportion to the units.
                for (units, cost, origin) in &parts {
                    if let Some(b) = origin.and_then(|i| batches.get_mut(i)) {
                        b.units_sold += units;
                        b.revenue += (e.amount.max(0) as f64 * *units as f64 / e.quantity as f64).round() as Copper;
                        b.cost_of_sold += cost.round() as Copper;
                    }
                }
                if in_period {
                    slot.units_sold += e.quantity;
                    slot.units_without_cost += uncovered;
                    slot.revenue += e.amount.max(0);
                    slot.realized += e.amount.max(0) - basis.round() as Copper;
                }
            }
            // A craft's reagents leave their lots; what they cost goes to
            // the batch's product. Reagents of your own (no lot) cost nothing.
            EntryKind::Consumed if e.quantity > 0 => {
                let (parts, own) = take(&mut lots, &key, e.quantity);
                let p = pending.entry(e.note.clone().unwrap_or_default()).or_default();
                p.0 += parts.iter().map(|p| p.1).sum::<f64>();
                p.1 += own;
            }
            EntryKind::Crafted if e.quantity > 0 => {
                let name = e.note.clone().unwrap_or_default();
                let (cost, own) = pending.remove(&name).unwrap_or((0.0, 0));
                batches.push(BatchPnl {
                    batch: name.strip_prefix("batch:").unwrap_or(&name).to_string(),
                    character_id: e.character_id.clone(),
                    at: e.at,
                    item_id: e.item_id,
                    item_name: e.item_name.clone(),
                    units_made: e.quantity,
                    cost: cost.round() as Copper,
                    own_reagent_units: own,
                    ..Default::default()
                });
                lots.entry(key).or_default().push_back((e.quantity, cost / e.quantity as f64, Some(batches.len() - 1)));
                if in_period {
                    slot.units_crafted += e.quantity;
                }
            }
            _ => {}
        }
    }

    for (key, slot) in items.iter_mut() {
        if let Some(q) = lots.get(key) {
            slot.open_units = q.iter().map(|l| l.0).sum();
            slot.open_cost = q.iter().map(|l| l.0 as f64 * l.1).sum::<f64>().round() as Copper;
        }
    }
    report.net_cash_flow = report.income - report.expenses;
    report.realized_profit = items.values().map(|i| i.realized).sum::<Copper>() - report.deposits_lost;
    report.items = items
        .into_values()
        .filter(|i| i.units_bought > 0 || i.units_sold > 0 || i.open_units > 0 || i.units_crafted > 0)
        .collect();
    report.items.sort_by_key(|i| std::cmp::Reverse(i.realized));
    report.batches = batches.into_iter().filter(|b| b.at >= from).collect();
    (report, lots)
}

#[cfg(test)]
mod tests {
    #[test]
    fn invoice_keys_forget_the_other_players_name() {
        let with = "sale|Elixir of Lion's Strength|5|42750|Somebody|490265#2";
        let without = "sale|Elixir of Lion's Strength|5|42750||490265#2";
        assert_eq!(invoice_key_without_name(with), without);
        assert_eq!(invoice_key_without_name(without), without);
        assert_eq!(invoice_id_from_key("C1", with), invoice_id_from_key("C1", without));
        assert_ne!(invoice_id_from_key("C1", with), invoice_id_from_key("C2", with));
        assert_eq!(split_invoice_key(with), Some(("sale|Elixir of Lion's Strength|5|42750||490265".to_string(), 2)));
        // A name with a bar in an item: read from the right.
        assert_eq!(invoice_key_without_name("sale|A|B|1|100|X|7#1"), "sale|A|B|1|100||7#1");
        // Not an addon key: as it is.
        assert_eq!(invoice_key_without_name("manual-1"), "manual-1");
        assert_eq!(split_invoice_key("sale|x|1#1"), None);
    }

    use super::*;

    fn e(at: Timestamp, kind: EntryKind, qty: u64, amount: Copper) -> LedgerEntry {
        LedgerEntry {
            id: format!("{at}-{}", kind.as_str()),
            at,
            character_id: "c".into(),
            kind,
            item_id: Some(1),
            item_name: "Herb".into(),
            quantity: qty,
            amount,
            fee: if kind == EntryKind::Sale { amount / 19 } else { 0 },
            counterparty: None,
            note: None,
        }
    }

    fn item(at: Timestamp, kind: EntryKind, id: u32, name: &str, qty: u64, amount: Copper, batch: Option<&str>) -> LedgerEntry {
        LedgerEntry {
            id: format!("{at}-{}-{id}", kind.as_str()),
            at,
            character_id: "c".into(),
            kind,
            item_id: Some(id),
            item_name: name.into(),
            quantity: qty,
            amount,
            fee: 0,
            counterparty: None,
            note: batch.map(str::to_string),
        }
    }

    #[test]
    fn the_units_still_held_cost_what_their_newest_open_lots_cost() {
        // 100 herbs at 10s, then 100 at 14s; 120 sold: FIFO leaves 80 at 14s.
        let entries = vec![
            item(100, EntryKind::Purchase, 1, "Herb", 100, -100_000, None),
            item(200, EntryKind::Purchase, 1, "Herb", 100, -140_000, None),
            item(300, EntryKind::Sale, 1, "Herb", 120, 150_000, None),
        ];
        let held = |n: u64| BTreeMap::from([(1, n)]);
        assert_eq!(held_cost(&entries, &held(80))[&1], HeldCost { units: 80, unit_cost: 1_400, total: 112_000 });
        // Fewer held than the lots say (some used up unrecorded): the
        // newest are the ones left.
        assert_eq!(held_cost(&entries, &held(30))[&1], HeldCost { units: 30, unit_cost: 1_400, total: 42_000 });
        // More held than bought: the cost covers the bought ones only.
        assert_eq!(held_cost(&entries, &held(500))[&1].units, 80);
        // A sale into the second lot: an average of what is left.
        let mut more = entries.clone();
        more.push(item(250, EntryKind::Purchase, 1, "Herb", 20, -20_000, None));
        let c = held_cost(&more, &held(100))[&1];
        assert_eq!((c.units, c.total), (100, 80 * 1_400 + 20 * 1_000));
        assert_eq!(c.unit_cost, 1_320);
        // Nothing held, or nothing ever bought: nothing said.
        assert!(held_cost(&entries, &held(0)).is_empty());
        assert!(held_cost(&entries, &BTreeMap::from([(9, 10)])).is_empty());
    }

    #[test]
    fn units_made_by_a_craft_have_no_price_paid() {
        let entries = vec![
            item(100, EntryKind::Purchase, 1, "Herb", 10, -10_000, None),
            item(200, EntryKind::Consumed, 1, "Herb", 10, 0, Some("batch:a")),
            item(200, EntryKind::Crafted, 2, "Potion", 5, 0, Some("batch:a")),
            item(300, EntryKind::Purchase, 2, "Potion", 2, -3_000, None),
        ];
        let c = held_cost(&entries, &BTreeMap::from([(1, 3), (2, 7)]));
        assert!(!c.contains_key(&1), "the herbs went into the potions");
        assert_eq!(c[&2], HeldCost { units: 2, unit_cost: 1_500, total: 3_000 }, "only the two potions bought");
    }

    #[test]
    fn a_crafted_product_carries_the_cost_of_its_reagents() {
        // 10 herbs bought for 70 g, crafted into 5 potions sold for 95 g net:
        // 25 g of profit, not 95.
        let entries = vec![
            item(100, EntryKind::Purchase, 1, "Herb", 10, -700_000, None),
            item(200, EntryKind::Consumed, 1, "Herb", 10, 0, Some("batch:a")),
            item(200, EntryKind::Crafted, 2, "Potion", 5, 0, Some("batch:a")),
            item(300, EntryKind::Sale, 2, "Potion", 5, 950_000, None),
        ];
        let r = pnl(&entries, 0, 1_000);
        let potion = r.items.iter().find(|i| i.item_id == Some(2)).unwrap();
        assert_eq!(potion.realized, 250_000);
        assert_eq!(potion.units_crafted, 5);
        assert_eq!(potion.units_without_cost, 0);
        let herb = r.items.iter().find(|i| i.item_id == Some(1)).unwrap();
        assert_eq!((herb.open_units, herb.open_cost), (0, 0), "the herbs went into the potions");
        assert_eq!(r.realized_profit, 250_000);
        // Cash flows are untouched by crafts.
        assert_eq!((r.income, r.expenses), (950_000, 700_000));
    }

    #[test]
    fn each_batch_knows_what_became_of_its_units() {
        let entries = vec![
            item(100, EntryKind::Purchase, 1, "Herb", 10, -700_000, None),
            item(200, EntryKind::Consumed, 1, "Herb", 10, 0, Some("batch:craft-a")),
            item(200, EntryKind::Crafted, 2, "Potion", 5, 0, Some("batch:craft-a")),
            item(300, EntryKind::Consumed, 1, "Herb", 4, 0, Some("batch:craft-b")),
            item(300, EntryKind::Crafted, 2, "Potion", 2, 0, Some("batch:craft-b")),
            // Six potions sold: the five of the first batch, one of the second.
            item(400, EntryKind::Sale, 2, "Potion", 6, 1_200_000, None),
        ];
        let r = pnl(&entries, 0, 1_000);
        assert_eq!(r.batches.len(), 2);
        let a = &r.batches[0];
        assert_eq!((a.batch.as_str(), a.units_made, a.cost, a.own_reagent_units), ("craft-a", 5, 700_000, 0));
        assert_eq!((a.units_sold, a.revenue, a.cost_of_sold), (5, 1_000_000, 700_000));
        let b = &r.batches[1];
        assert_eq!((b.units_made, b.cost, b.own_reagent_units), (2, 0, 4), "its herbs were gathered");
        assert_eq!((b.units_sold, b.revenue, b.cost_of_sold), (1, 200_000, 0));
    }

    #[test]
    fn reagents_of_your_own_cost_nothing_and_unexplained_sales_are_counted() {
        // 4 herbs bought, 6 gathered: the craft costs only the 4 bought.
        let entries = vec![
            item(100, EntryKind::Purchase, 1, "Herb", 4, -400_000, None),
            item(200, EntryKind::Consumed, 1, "Herb", 10, 0, Some("batch:b")),
            item(200, EntryKind::Crafted, 2, "Potion", 5, 0, Some("batch:b")),
            item(300, EntryKind::Sale, 2, "Potion", 7, 1_400_000, None),
        ];
        let r = pnl(&entries, 0, 1_000);
        let potion = r.items.iter().find(|i| i.item_id == Some(2)).unwrap();
        // 5 potions at 400 000 together; 2 more sold with no known cost.
        assert_eq!(potion.realized, 1_000_000);
        assert_eq!(potion.units_without_cost, 2);
    }

    #[test]
    fn fifo_realized_profit() {
        let entries = vec![
            e(1, EntryKind::Purchase, 10, -1_000), // 100 each
            e(2, EntryKind::Purchase, 10, -2_000), // 200 each
            e(3, EntryKind::Sale, 15, 4_500),      // basis 10×100 + 5×200 = 2 000
            e(4, EntryKind::DepositLost, 0, -50),
        ];
        let r = pnl(&entries, 0, 10);
        assert_eq!(r.income, 4_500);
        assert_eq!(r.expenses, 3_050);
        assert_eq!(r.net_cash_flow, 1_450);
        assert_eq!(r.deposits_lost, 50);
        assert_eq!(r.items[0].realized, 2_500);
        assert_eq!(r.realized_profit, 2_450);
        assert_eq!(r.items[0].open_units, 5);
        assert_eq!(r.items[0].open_cost, 1_000);
    }

    #[test]
    fn period_uses_older_lots() {
        let entries = vec![e(1, EntryKind::Purchase, 10, -1_000), e(100, EntryKind::Sale, 10, 3_000)];
        let r = pnl(&entries, 50, 200);
        assert_eq!(r.expenses, 0, "purchase is before the period");
        assert_eq!(r.items[0].realized, 2_000, "but its cost basis is used");
    }

    #[test]
    fn invoice_ids_are_stable() {
        let a = invoice_id("c", EntryKind::Sale, "Herb", 100, 7_200);
        let b = invoice_id("c", EntryKind::Sale, "Herb", 100, 7_200 + 1_800);
        let c = invoice_id("c", EntryKind::Sale, "Herb", 101, 7_200);
        assert_eq!(a, b);
        assert_ne!(a, c);
    }
}
