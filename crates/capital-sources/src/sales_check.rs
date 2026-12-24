//! The outside check of the sales the collector infers (`capital
//! market-data sales-check`, run once a day by
//! `.github/workflows/market.yml`): the hours of sales kept in the
//! collector's state (each comparable pair of hourly scans, by item)
//! against auctionhouse.tk.gg's count of the same hours, which reads the
//! same Blizzard snapshots (identical to the second) with an inference of
//! its own. Per house and kind of goods, our units over theirs; a kind
//! outside the thresholds is reported, for an alert.
//!
//! What is compared: an hour of ours (two scans 50 to 70 minutes apart)
//! whose closing scan falls in an hour the site compared too, and the one
//! before it as well (so both counts start from the same snapshot); in
//! that hour, every item the site lists with a figure for it (an item it
//! does not list, or lists without a figure, is left out on both sides).
//! The kinds: goods sold in stacks (the site's commodities), gear (weapons
//! and armour sold one by one) and the other single goods. On 18 December
//! 2026 (four houses of Europe, one hour) our units were 0.83 to 0.97 of
//! the site's for goods in stacks, 0.88 to 0.95 for gear and 1.02 to 1.11
//! for the other single goods.
//!
//! One overview per house a day, with the versioned address, as the site
//! asks (at most one an hour): see [`crate::tk`].

use std::collections::BTreeMap;

use serde::Serialize;

use capital_core::{ItemId, Timestamp};

use crate::marketdata::{HouseState, Index};
use crate::tk::{hour_of, Overview, OVERVIEW_HOURS};

/// An hour of ours is compared when its scans are this close to an hour
/// apart (seconds).
pub const HOUR_SLACK: i64 = 600;

/// The kinds of goods compared.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize)]
pub enum Kind {
    /// Sold in stacks (the site's commodities).
    Stacks,
    /// Weapons and armour, sold one by one.
    Gear,
    /// Other goods sold one by one (recipes, bags, pets…).
    Single,
}

impl Kind {
    pub const ALL: [Kind; 3] = [Kind::Stacks, Kind::Gear, Kind::Single];

    pub fn name(self) -> &'static str {
        match self {
            Kind::Stacks => "goods in stacks",
            Kind::Gear => "gear",
            Kind::Single => "other single goods",
        }
    }
}

/// Our units and the site's, of one kind.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize)]
pub struct Tally {
    pub ours: u64,
    pub theirs: u64,
    /// Items with units on either side.
    pub items: usize,
}

impl Tally {
    /// Our units over theirs; `None` without theirs.
    pub fn ratio(&self) -> Option<f64> {
        (self.theirs > 0).then_some(self.ours as f64 / self.theirs as f64)
    }

    fn add(&mut self, other: &Tally) {
        self.ours += other.ours;
        self.theirs += other.theirs;
        self.items += other.items;
    }
}

/// One house compared.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct HouseCheck {
    /// Our key (`eu-normal-alliance`) and the site's (`eu-2-111`).
    pub house: String,
    pub key: String,
    /// The hours compared (each by its start, UTC).
    pub hours: Vec<Timestamp>,
    pub kinds: BTreeMap<Kind, Tally>,
}

/// What counts as out of line.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Thresholds {
    /// Our units over theirs must stay within these.
    pub low: f64,
    pub high: f64,
    /// A kind is judged only with at least this many of their units.
    pub min_units: u64,
}

impl Default for Thresholds {
    fn default() -> Self {
        Thresholds { low: 0.75, high: 1.25, min_units: 100 }
    }
}

/// The kind of an item: the site's flag for goods not sold in stacks, our
/// index's class for gear (the site's when ours has none).
fn kind_of(id: ItemId, single: bool, class: Option<&str>, index: &Index) -> Kind {
    if !single {
        return Kind::Stacks;
    }
    let class = index.items.get(&id).and_then(|m| m.class.as_deref()).or(class);
    match class {
        Some("Weapon") | Some("Armor") => Kind::Gear,
        _ => Kind::Single,
    }
}

/// Our hours of `state` against the site's `overview` of the same house.
pub fn compare(house: &str, state: &HouseState, index: &Index, overview: &Overview) -> HouseCheck {
    // The site's slots compared, by the start of their hour.
    let compared: Vec<usize> = overview.compared_slots();
    let slot_of: BTreeMap<Timestamp, usize> = (0..OVERVIEW_HOURS).map(|i| (overview.slot_hour(i), i)).collect();
    let mut out = HouseCheck { house: house.to_string(), key: overview.key.clone(), ..Default::default() };
    let mut by_item: BTreeMap<ItemId, (Kind, u64, u64)> = BTreeMap::new();
    for (end, secs, units) in &state.sales {
        if (secs - 3_600).abs() > HOUR_SLACK {
            continue;
        }
        let Some(&slot) = slot_of.get(&hour_of(*end)) else { continue };
        if slot == 0 || !compared.contains(&slot) || !compared.contains(&(slot - 1)) {
            continue;
        }
        out.hours.push(hour_of(*end));
        for it in &overview.items {
            let Some(theirs) = it.sold.get(slot).copied().flatten() else { continue };
            let ours = units.get(&it.id).copied().unwrap_or(0);
            if ours == 0 && theirs == 0 {
                continue;
            }
            let kind = kind_of(it.id, it.estimate_only, it.info.as_ref().and_then(|i| i.class_name.as_deref()), index);
            let e = by_item.entry(it.id).or_insert((kind, 0, 0));
            e.1 += ours;
            e.2 += theirs;
        }
    }
    out.hours.sort_unstable();
    out.hours.dedup();
    for (kind, ours, theirs) in by_item.into_values() {
        let t = out.kinds.entry(kind).or_default();
        t.ours += ours;
        t.theirs += theirs;
        t.items += 1;
    }
    out
}

/// The lines of the report and the problems among them (empty when every
/// kind with enough units stayed within the thresholds and some hour was
/// compared).
pub fn report(checks: &[HouseCheck], th: &Thresholds) -> (Vec<String>, Vec<String>) {
    let mut lines = Vec::new();
    let mut problems = Vec::new();
    let mut all: BTreeMap<Kind, Tally> = BTreeMap::new();
    let judge = |who: &str, kind: Kind, t: &Tally, hours: usize, problems: &mut Vec<String>| -> String {
        let ratio = t.ratio();
        let shown = ratio.map_or("-".to_string(), |r| format!("{r:.2}"));
        let verdict = match ratio {
            _ if t.theirs < th.min_units => "too few to judge",
            Some(r) if r < th.low || r > th.high => {
                problems.push(format!(
                    "{who}, {}: {shown} of auctionhouse.tk.gg's units ({} against {}, {hours} h), outside {:.2}-{:.2}",
                    kind.name(),
                    t.ours,
                    t.theirs,
                    th.low,
                    th.high
                ));
                "OUTSIDE"
            }
            _ => "ok",
        };
        format!("{who:<24} {:<20} ours {:>8} theirs {:>8} ratio {shown:>5} items {:>5}  {verdict}", kind.name(), t.ours, t.theirs, t.items)
    };
    let mut hours = 0;
    for c in checks {
        lines.push(format!("{} ({}): {} hours compared", c.house, c.key, c.hours.len()));
        if c.hours.is_empty() {
            problems.push(format!("{} ({}): no hour could be compared", c.house, c.key));
            continue;
        }
        hours += c.hours.len();
        for kind in Kind::ALL {
            let t = c.kinds.get(&kind).copied().unwrap_or_default();
            all.entry(kind).or_default().add(&t);
            lines.push(judge(&c.house, kind, &t, c.hours.len(), &mut problems));
        }
    }
    if checks.is_empty() {
        problems.push("no house could be compared".into());
    }
    for kind in Kind::ALL {
        if let Some(t) = all.get(&kind) {
            lines.push(judge("all houses", kind, t, hours, &mut problems));
        }
    }
    (lines, problems)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::marketdata::ItemMeta;
    use crate::tk::OverviewItem;

    fn item(id: ItemId, single: bool, sold: &[(usize, u64)]) -> OverviewItem {
        let mut hours = vec![None; OVERVIEW_HOURS];
        for (i, n) in sold {
            hours[*i] = Some(*n);
        }
        OverviewItem {
            id,
            estimate_only: single,
            ask: Some(100),
            listed: 10,
            listings: 2,
            median: Some(100),
            sold_24h: None,
            value_24h: None,
            sure_24h: None,
            flow_hours: None,
            avg_listed: None,
            near: None,
            added_24h: None,
            expired_24h: None,
            asks: vec![None; OVERVIEW_HOURS],
            sold: hours,
            info: None,
        }
    }

    #[test]
    fn the_same_hours_are_compared_by_kind() {
        let t = 1_797_600_000 + 1_234; // the snapshot's time, mid-hour
        let overview = Overview {
            key: "eu-2-111".into(),
            taken_at: t,
            hours: 24,
            items: vec![
                // Linen (stacks): slots 22 and 23 compared.
                item(2589, false, &[(21, 0), (22, 100), (23, 80)]),
                // A sword (gear) and a recipe (single), in slot 23 only.
                item(25, true, &[(22, 0), (23, 4)]),
                item(13_500, true, &[(22, 0), (23, 10)]),
                // Listed without a figure in the hour: left out.
                item(777, false, &[]),
            ],
        };
        let mut index = Index::default();
        index.items.insert(25, ItemMeta { class: Some("Weapon".into()), ..Default::default() });
        index.items.insert(13_500, ItemMeta { class: Some("Recipe".into()), ..Default::default() });
        let hour = |end: Timestamp, units: &[(ItemId, u64)]| (end, 3_600, units.iter().copied().collect::<BTreeMap<_, _>>());
        let state = HouseState {
            sales: vec![
                // The hour of slot 22 and of slot 23 (ending at the same
                // snapshots as the site's), one from two days ago (not in
                // the overview) and one two hours long (not compared).
                hour(t - 3_600, &[(2589, 90), (777, 50)]),
                hour(t, &[(2589, 72), (25, 3), (13_500, 13)]),
                hour(t - 48 * 3_600, &[(2589, 1_000)]),
                (t - 2 * 3_600, 7_200, BTreeMap::from([(2589, 500)])),
            ],
            ..Default::default()
        };
        let c = compare("eu-normal-alliance", &state, &index, &overview);
        assert_eq!(c.hours, vec![hour_of(t - 3_600), hour_of(t)]);
        assert_eq!(c.kinds[&Kind::Stacks], Tally { ours: 162, theirs: 180, items: 1 });
        assert_eq!(c.kinds[&Kind::Gear], Tally { ours: 3, theirs: 4, items: 1 });
        assert_eq!(c.kinds[&Kind::Single], Tally { ours: 13, theirs: 10, items: 1 });

        let th = Thresholds { low: 0.75, high: 1.25, min_units: 5 };
        let (lines, problems) = report(std::slice::from_ref(&c), &th);
        assert!(lines.iter().any(|l| l.contains("goods in stacks") && l.contains("0.90") && l.ends_with("ok")), "{lines:?}");
        assert!(lines.iter().any(|l| l.contains("gear") && l.ends_with("too few to judge")), "{lines:?}");
        assert_eq!(problems, vec!["eu-normal-alliance, other single goods: 1.30 of auctionhouse.tk.gg's units (13 against 10, 2 h), outside 0.75-1.25".to_string(),
            "all houses, other single goods: 1.30 of auctionhouse.tk.gg's units (13 against 10, 2 h), outside 0.75-1.25".to_string()]);

        // Nothing in common: said, never passed over.
        let stale = HouseState { sales: vec![hour(t - 48 * 3_600, &[(2589, 1)])], ..Default::default() };
        let c = compare("eu-normal-alliance", &stale, &index, &overview);
        let (_, problems) = report(&[c], &th);
        assert_eq!(problems, vec!["eu-normal-alliance (eu-2-111): no hour could be compared".to_string()]);
        assert_eq!(report(&[], &th).1, vec!["no house could be compared".to_string()]);
    }
}
