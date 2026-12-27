//! CSV exports of the user's own data (shopping list, ledger).
//!
//! Only the user's plans and records are exported, never bulk market
//! data from the providers (their terms forbid re-publishing feeds).
//!
//! Text fields are protected against spreadsheet formula injection: item
//! names come from third parties, and a name such as `=HYPERLINK(...)`
//! must never become a live formula when the file is opened in Excel or
//! Numbers.

use capital_core::ledger::LedgerEntry;
use capital_core::market::MarketKey;
use capital_core::planner::ProductionPlan;
use capital_core::Timestamp;

use crate::{Engine, Result};

/// One CSV text field: formula-like values are prefixed with `'`, and the
/// field is quoted when it contains separators, quotes or line breaks.
pub fn csv_text(s: &str) -> String {
    let mut v = s.replace(['\r', '\n'], " ");
    // Spreadsheets skip leading blanks before evaluating a formula.
    if v.trim_start().starts_with(['=', '+', '-', '@', '\t', '|', '%']) {
        v.insert(0, '\'');
    }
    if v.contains([',', '"', ';']) || v.starts_with(' ') || v.ends_with(' ') {
        format!("\"{}\"", v.replace('"', "\"\""))
    } else {
        v
    }
}

/// Copper as gold with four decimals (`12.3456`), locale-neutral.
fn gold(copper: i64) -> String {
    let sign = if copper < 0 { "-" } else { "" };
    let a = copper.unsigned_abs();
    format!("{sign}{}.{:04}", a / 10_000, a % 10_000)
}

pub fn plan_csv(plan: &ProductionPlan) -> String {
    let mut out = String::from("item_id,item,quantity,cost_copper,cost_gold,source\n");
    for l in &plan.shopping {
        out.push_str(&format!(
            "{},{},{},{},{},{}\n",
            l.item_id,
            csv_text(&l.name),
            l.quantity,
            l.cost,
            gold(l.cost),
            if l.from_vendor { "vendor" } else { "auction_house" }
        ));
    }
    out
}

pub fn ledger_csv(entries: &[LedgerEntry]) -> String {
    let mut out = String::from("date_utc,character_id,kind,item_id,item,quantity,amount_copper,amount_gold,cut_copper,counterparty,note\n");
    for e in entries {
        out.push_str(&format!(
            "{},{},{},{},{},{},{},{},{},{},{}\n",
            iso_date(e.at),
            csv_text(&e.character_id),
            e.kind.as_str(),
            e.item_id.map(|i| i.to_string()).unwrap_or_default(),
            csv_text(&e.item_name),
            e.quantity,
            e.amount,
            gold(e.amount),
            e.fee,
            csv_text(e.counterparty.as_deref().unwrap_or("")),
            csv_text(e.note.as_deref().unwrap_or(""))
        ));
    }
    out
}

/// `2026-12-07T14:05:00Z` without a date library.
fn iso_date(ts: Timestamp) -> String {
    let days = ts.div_euclid(86_400);
    let secs = ts.rem_euclid(86_400);
    // Civil date from days since 1970-01-01 (H. Hinnant).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + if m <= 2 { 1 } else { 0 };
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z", secs / 3_600, (secs / 60) % 60, secs % 60)
}

impl Engine {
    /// The production plan's shopping list as CSV.
    pub fn production_plan_csv(&self, market: &MarketKey, character_id: Option<&str>, budget: Option<i64>, include_bank: bool) -> Result<String> {
        Ok(plan_csv(&self.production_plan(market, character_id, budget, include_bank)?))
    }

    /// Ledger entries between two dates as CSV.
    pub fn ledger_csv(&self, from: Timestamp, to: Timestamp) -> Result<String> {
        let mut entries = self.ledger_entries(from, to)?;
        entries.sort_by_key(|e| e.at);
        Ok(ledger_csv(&entries))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::ledger::EntryKind;
    use capital_core::planner::ShoppingLine;

    #[test]
    fn neutralises_formulas_and_quotes() {
        assert_eq!(csv_text("Peacebloom"), "Peacebloom");
        assert_eq!(csv_text("=HYPERLINK(\"http://x\")"), "\"'=HYPERLINK(\"\"http://x\"\")\"");
        assert_eq!(csv_text("+1"), "'+1");
        assert_eq!(csv_text(" =1+1"), "' =1+1", "leading blanks do not hide a formula");
        assert_eq!(csv_text("@SUM(A1)"), "'@SUM(A1)");
        assert_eq!(csv_text("Elixir, Greater"), "\"Elixir, Greater\"");
        assert_eq!(csv_text("line\nbreak"), "line break");
    }

    #[test]
    fn renders_plan_and_ledger() {
        let plan = ProductionPlan {
            crafts: vec![],
            shopping: vec![ShoppingLine { item_id: 3371, name: "Empty Vial".into(), quantity: 20, cost: 80, from_vendor: true, used_for: vec![], for_crafts: vec![], convert: None }],
            from_stock: vec![],
            cash_needed: 80,
            cash_available: 100,
            expected_profit: 0,
            notes: vec![],
            no_volume: vec![],
            low_demand: vec![],
            saturated: vec![],
            shared: vec![],
            owned: vec![],
            crumbs: vec![],
            crumbs_below: 0,
            ..Default::default()
        };
        assert_eq!(plan_csv(&plan), "item_id,item,quantity,cost_copper,cost_gold,source\n3371,Empty Vial,20,80,0.0080,vendor\n");
        let e = LedgerEntry {
            id: "x".into(),
            at: 1_765_116_300,
            character_id: "c".into(),
            kind: EntryKind::Sale,
            item_id: Some(2447),
            item_name: "-Peacebloom".into(),
            quantity: 5,
            amount: -123_456,
            fee: 0,
            counterparty: None,
            note: None,
        };
        let csv = ledger_csv(&[e]);
        assert!(csv.contains("2025-12-07T14:05:00Z,c,sale,2447,'-Peacebloom,5,-123456,-12.3456,0,,"), "{csv}");
    }
}
