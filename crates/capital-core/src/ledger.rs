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
/// amount, counterparty, hour and copy number): unique per character.
pub fn invoice_id_from_key(character_id: &str, key: &str) -> String {
    format!("inv-{:016x}", fnv1a(format!("{character_id}|{key}").as_bytes()))
}

fn fnv1a(bytes: &[u8]) -> u64 {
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
    /// Revenue minus FIFO cost of the units sold. Sales of units with no
    /// recorded purchase (farmed or crafted) have zero cost basis.
    pub realized: Copper,
    /// Units bought and not yet sold.
    pub open_units: u64,
    pub open_cost: Copper,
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
}

/// Profit and loss between `from` and `to` (inclusive). FIFO lots are built
/// from *all* purchases up to `to`, so sales in the period consume older
/// purchases correctly.
pub fn pnl(entries: &[LedgerEntry], from: Timestamp, to: Timestamp) -> PnlReport {
    let mut sorted: Vec<&LedgerEntry> = entries.iter().filter(|e| e.at <= to).collect();
    sorted.sort_by(|a, b| a.at.cmp(&b.at).then(a.id.cmp(&b.id)));

    let mut report = PnlReport { from, to, ..Default::default() };
    let mut lots: HashMap<String, VecDeque<(u64, f64)>> = HashMap::new(); // (units, unit cost)
    let mut items: BTreeMap<String, ItemPnl> = BTreeMap::new();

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
                lots.entry(key).or_default().push_back((e.quantity, unit));
                if in_period {
                    slot.units_bought += e.quantity;
                    slot.spent += (-e.amount).max(0);
                }
            }
            EntryKind::Sale | EntryKind::VendorSale if e.quantity > 0 => {
                let mut remaining = e.quantity;
                let mut basis = 0.0;
                let queue = lots.entry(key).or_default();
                while remaining > 0 {
                    let Some(front) = queue.front_mut() else { break };
                    let take = remaining.min(front.0);
                    basis += take as f64 * front.1;
                    front.0 -= take;
                    remaining -= take;
                    if front.0 == 0 {
                        queue.pop_front();
                    }
                }
                if in_period {
                    slot.units_sold += e.quantity;
                    slot.revenue += e.amount.max(0);
                    slot.realized += e.amount.max(0) - basis.round() as Copper;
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
        .filter(|i| i.units_bought > 0 || i.units_sold > 0 || i.open_units > 0)
        .collect();
    report.items.sort_by_key(|i| std::cmp::Reverse(i.realized));
    report
}

#[cfg(test)]
mod tests {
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
