//! The goods the game's quests ask players to bring, among those sold at
//! auction (`data/quest-goods.json`, built into the app; the addon's
//! QuestData.lua is made from the same list by scripts/gen-quest-goods.py):
//! who buys a thing and from which level. A quest says it asks, not how
//! many players do it: no figure of gold rests on this list.

use std::collections::HashMap;
use std::sync::OnceLock;

use serde::Deserialize;

use capital_core::market::House;
use capital_core::ItemId;

use crate::i18n::trf;
use crate::Settings;

const BUILT_IN: &str = include_str!("../../../data/quest-goods.json");

/// A quest, or several alike.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Quest {
    pub quests: Vec<u32>,
    pub title: String,
    pub level: u32,
    /// `A`, `H` or `-` (either).
    pub side: String,
    /// The class or the profession it is for, `season`, `darkmoon`, or `-`.
    #[serde(rename = "for")]
    pub who: String,
    /// The chain it belongs to (`tier05`, `mount`, `city`, `enchant`), or `-`.
    pub aim: String,
    pub goods: Vec<(ItemId, u32)>,
}

#[derive(Deserialize)]
struct File {
    quests: Vec<Quest>,
}

/// Every quest of the list (none if it did not read: a test keeps it
/// reading).
pub fn all() -> &'static [Quest] {
    static ALL: OnceLock<Vec<Quest>> = OnceLock::new();
    ALL.get_or_init(|| serde_json::from_str::<File>(BUILT_IN).map(|f| f.quests).unwrap_or_default())
}

fn by_item() -> &'static HashMap<ItemId, Vec<usize>> {
    static BY: OnceLock<HashMap<ItemId, Vec<usize>>> = OnceLock::new();
    BY.get_or_init(|| {
        let mut by: HashMap<ItemId, Vec<usize>> = HashMap::new();
        for (i, q) in all().iter().enumerate() {
            for (item, _) in &q.goods {
                by.entry(*item).or_default().push(i);
            }
        }
        by
    })
}

/// Whether the players who buy at this house can do it (both sides buy at
/// the neutral one).
fn done_at(q: &Quest, house: House) -> bool {
    match house {
        House::Alliance => q.side != "H",
        House::Horde => q.side != "A",
        House::Neutral => true,
    }
}

/// The quests that ask for an item, of those who buy at a house.
pub fn of(item: ItemId, house: House) -> Vec<&'static Quest> {
    by_item().get(&item).into_iter().flatten().map(|i| &all()[*i]).filter(|q| done_at(q, house)).collect()
}

/// An item as quests ask for it: the quest to name (one of a known chain
/// first, then the highest level, then the most units), the units it takes,
/// how many quests ask. The addon's `G.Of` (Quests.lua) chooses alike.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Asked {
    pub quest: &'static Quest,
    pub units: u32,
    pub count: u32,
}

pub fn asked(item: ItemId, house: House) -> Option<Asked> {
    let list = of(item, house);
    let units = |q: &Quest| q.goods.iter().find(|g| g.0 == item).map_or(0, |g| g.1);
    let mut best = *list.first()?;
    for q in list.iter().skip(1) {
        if (q.aim != "-", q.level, units(q)) > (best.aim != "-", best.level, units(best)) {
            best = q;
        }
    }
    Some(Asked { quest: best, units: units(best), count: list.len() as u32 })
}

/// Every item quests ask for at a house, by item.
pub fn goods(house: House) -> Vec<(ItemId, Asked)> {
    let mut out: Vec<(ItemId, Asked)> = by_item().keys().filter_map(|i| Some((*i, asked(*i, house)?))).collect();
    out.sort_by_key(|(i, _)| *i);
    out
}

/// Who asks for an item, in a sentence: "The quest "Anthion's Strange
/// Request" takes 20 of it, from level 58."
pub fn words(settings: &Settings, item: ItemId, house: House) -> Option<String> {
    let a = asked(item, house)?;
    let (n, title, units, level) = (a.count.to_string(), &a.quest.title, a.units.to_string(), a.quest.level.to_string());
    Some(if a.count == 1 {
        trf(settings, "Serve alla missione «{title}»: {units}, dal livello {level}.", "The quest \"{title}\" takes {units} of it, from level {level}.", &[("title", title), ("units", &units), ("level", &level)])
    } else {
        trf(settings, "Serve a {n} missioni, come «{title}»: {units}, dal livello {level}.", "{n} quests take it, like \"{title}\": {units} of it, from level {level}.", &[("n", &n), ("title", title), ("units", &units), ("level", &level)])
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_list_reads_and_names_the_quest_players_know() {
        assert!(all().len() > 300, "{} quests", all().len());
        // Enchanted Leather: Anthion's Strange Request, of either side.
        let a = asked(12_810, House::Alliance).unwrap();
        assert_eq!((a.quest.title.as_str(), a.units, a.quest.level, a.quest.aim.as_str()), ("Anthion's Strange Request", 20, 58, "tier05"));
        let en = Settings { language: "en".into(), ..Default::default() };
        assert_eq!(words(&en, 12_810, House::Alliance).unwrap(), "The quest \"Anthion's Strange Request\" takes 20 of it, from level 58.");
        let it = Settings { language: "it".into(), ..Default::default() };
        assert!(words(&it, 14_047, House::Horde).unwrap().starts_with("Serve a "), "runecloth: several quests");
        assert_eq!(words(&en, 1, House::Alliance), None);
        // A quest of the other side is not named at a side's own house.
        let one = all().iter().find(|q| q.side == "H").unwrap();
        for (item, _) in &one.goods {
            assert!(of(*item, House::Alliance).iter().all(|q| q.side != "H"));
            assert!(of(*item, House::Neutral).iter().any(|q| q.side == "H"));
        }
        assert!(goods(House::Neutral).len() >= goods(House::Horde).len());
    }
}
