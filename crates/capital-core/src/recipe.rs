//! Profession recipes.

use serde::{Deserialize, Serialize};

use crate::ItemId;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Reagent {
    pub item_id: ItemId,
    pub quantity: u32,
}

/// A craftable recipe. Identified by the spell that performs the craft;
/// the *recipe item* (the scroll you learn it from) is a different id.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Recipe {
    pub spell_id: u32,
    pub name: String,
    /// Lowercase profession slug: `alchemy`, `blacksmithing`, …
    pub profession: String,
    pub product_id: ItemId,
    /// Minimum and maximum units produced per craft (some recipes have a
    /// random yield). The engine uses the average.
    pub yield_min: u32,
    pub yield_max: u32,
    pub reagents: Vec<Reagent>,
    /// Item that teaches the recipe, when it is learned from a scroll.
    #[serde(default)]
    pub recipe_item_id: Option<ItemId>,
    /// Other items/NPCs that teach it, as reported by the source.
    #[serde(default)]
    pub taught_by: Vec<u32>,
    /// Skill level required to learn it.
    #[serde(default)]
    pub skill_required: Option<u32>,
    /// Cooldown between crafts in seconds (transmutes, cloth cooldowns).
    #[serde(default)]
    pub cooldown_secs: Option<u32>,
    /// Other ids of the same craft. Recipes are numbered twice: the game
    /// client by spell, the Battle.net profile and the catalogues by Web
    /// API recipe. The two numberings overlap on different recipes (spell
    /// 10487 is Thick Armor Kit, recipe 10487 is Mooncloth), so an id of
    /// the second kind is kept tagged ([`api_id`]) and never equals a
    /// spell.
    #[serde(default)]
    pub aliases: Vec<u32>,
}

/// The tag of a Web API recipe id among spell ids (the game's spell ids
/// stay far below it).
pub const API_ID: u32 = 0x8000_0000;

/// A Web API recipe id, told apart from every spell id.
pub fn api_id(id: u32) -> u32 {
    id | API_ID
}

impl Recipe {
    pub fn expected_yield(&self) -> f64 {
        let lo = self.yield_min.max(1) as f64;
        let hi = self.yield_max.max(self.yield_min).max(1) as f64;
        (lo + hi) / 2.0
    }

    /// Reagents with duplicates merged and zero quantities removed.
    pub fn normalized_reagents(&self) -> Vec<Reagent> {
        let mut merged: std::collections::BTreeMap<ItemId, u32> = Default::default();
        for r in &self.reagents {
            if r.quantity > 0 && r.item_id > 0 {
                *merged.entry(r.item_id).or_default() += r.quantity;
            }
        }
        merged.into_iter().map(|(item_id, quantity)| Reagent { item_id, quantity }).collect()
    }

    /// The numbers it goes by: the game's spell, and its aliases (a Web
    /// API id among them is tagged, [`api_id`], and never a spell's).
    fn ids(&self) -> impl Iterator<Item = u32> + '_ {
        std::iter::once(self.spell_id).chain(self.aliases.iter().copied())
    }

    /// How many seconds its cooldown lasts: as a source gave it, else by
    /// the game's spell (the client names a recipe in its own language),
    /// else by its English name. `None`: no cooldown known.
    pub fn cooldown(&self) -> Option<u32> {
        self.cooldown_secs.filter(|c| *c > 0).or_else(|| self.ids().find_map(spell_cooldown)).or_else(|| known_cooldown(&self.name))
    }

    /// Whether a crafting cooldown limits this recipe: a length is known
    /// ([`Self::cooldown`]), or it is a transmute by its name.
    pub fn has_cooldown(&self) -> bool {
        self.cooldown().is_some() || self.name.to_ascii_lowercase().starts_with("transmute")
    }

    /// The cooldown this recipe shares with others: an alchemist's
    /// transmutes of a day or more (Arcanite, Legionite, the elemental
    /// ones) run on one, as the times the game gives show (made one, all of
    /// them come back together). By the game's spell, else by its English
    /// name. `None`: one of its own (Iron to Gold, Mooncloth), or none.
    pub fn shared_cooldown(&self) -> Option<&'static str> {
        let spell = |id: u32| matches!(id, 17_187 | 17_559..=17_566 | 1_317_279);
        let named = || self.name.to_ascii_lowercase().starts_with("transmute") && self.cooldown().is_some_and(|secs| i64::from(secs) >= crate::DAY / 2);
        (self.ids().any(spell) || named()).then_some("transmute")
    }

    /// True if the character knows this recipe: `known` holds the spell
    /// ids the game reported and the profile's recipe ids tagged with
    /// [`api_id`] (see `Character::known_recipe_set`). An id is only ever
    /// compared with ids of its own numbering.
    pub fn is_known_by(&self, known: &std::collections::HashSet<u32>) -> bool {
        known.contains(&self.spell_id) || self.aliases.iter().any(|a| known.contains(a))
    }
}

/// [`known_cooldown`] by the game's spell, whatever language names it (the
/// addon's `P.COOLDOWN`, Planner.lua).
pub fn spell_cooldown(spell_id: u32) -> Option<u32> {
    Some(match spell_id {
        18_560 => 342_000,             // Mooncloth
        17_187 | 1_317_279 => 169_200, // Arcanite, Legionite
        17_559..=17_566 => 82_800,     // the elemental ones
        11_479 | 11_480 => 3_600,      // Iron to Gold, Mithril to Truesilver
        25_146 => 600,                 // Elemental Fire
        _ => return None,
    })
}

/// Crafting cooldowns of WoW Forever, from the client's spell data
/// (build 1.60.1), by the English name: used when a source does not report
/// the cooldown.
pub fn known_cooldown(name: &str) -> Option<u32> {
    let n = name.trim().to_ascii_lowercase();
    const ELEMENTS: [&str; 4] = ["air", "earth", "fire", "water"];
    Some(match n.as_str() {
        "mooncloth" => 342_000,
        "transmute: arcanite" | "transmute: legionite" => 169_200,
        "transmute: iron to gold" | "transmute: mithril to truesilver" => 3_600,
        "transmute: elemental fire" => 600,
        _ => {
            // The eight elemental transmutes ("Transmute: Earth to Water",
            // "Transmute: Undeath to Water", "Transmute: Life to Earth"…)
            let rest = n.strip_prefix("transmute: ")?;
            let (from, to) = rest.split_once(" to ")?;
            let elemental = |s: &str| ELEMENTS.contains(&s) || s == "undeath" || s == "life";
            if elemental(from) && elemental(to) {
                82_800
            } else {
                return None;
            }
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn r() -> Recipe {
        Recipe {
            spell_id: 11,
            name: "Transmute: Arcanite".into(),
            profession: "alchemy".into(),
            product_id: 12360,
            yield_min: 1,
            yield_max: 3,
            reagents: vec![
                Reagent { item_id: 1, quantity: 2 },
                Reagent { item_id: 1, quantity: 1 },
                Reagent { item_id: 2, quantity: 0 },
            ],
            recipe_item_id: Some(99),
            taught_by: vec![],
            skill_required: None,
            cooldown_secs: None,
            aliases: Vec::new(),
        }
    }

    #[test]
    fn normalises_and_detects_cooldown() {
        let r = r();
        assert_eq!(r.normalized_reagents(), vec![Reagent { item_id: 1, quantity: 3 }]);
        assert!((r.expected_yield() - 2.0).abs() < 1e-9);
        assert!(r.has_cooldown());
        let of = |name: &str| Recipe { name: name.into(), ..r.clone() }.shared_cooldown();
        assert!(of("Transmute: Arcanite").is_some() && of("Transmute: Arcanite") == of("Transmute: Undeath to Water"));
        assert!(of("Transmute: Iron to Gold").is_none() && of("Mooncloth").is_none() && of("Elixir of Giants").is_none());
        // By the game's spell, in a client of another language: under its
        // own number or as an alias, a Web API id being no spell.
        let spell = |id: u32, alias: u32| Recipe { name: "Transmutieren: Arkanit".into(), spell_id: id, aliases: vec![alias], ..r.clone() };
        assert_eq!((spell(17_187, 0).cooldown(), spell(17_187, 0).shared_cooldown()), (Some(169_200), Some("transmute")));
        assert_eq!((spell(5, 17_560).cooldown(), spell(5, 17_560).shared_cooldown()), (Some(82_800), Some("transmute")));
        assert_eq!((spell(11_479, 0).cooldown(), spell(11_479, 0).shared_cooldown()), (Some(3_600), None));
        assert!(!spell(5, api_id(17_560)).has_cooldown() && spell(18_560, 0).has_cooldown() && spell(18_560, 0).shared_cooldown().is_none());
        assert_eq!(Recipe { cooldown_secs: Some(100), ..spell(17_187, 0) }.cooldown(), Some(100), "as a source gave it");
        // The item that teaches a recipe is no proof of knowing it, and a
        // recipe id of the Web API is not a spell id.
        let item: std::collections::HashSet<u32> = [99].into_iter().collect();
        assert!(!r.is_known_by(&item));
        let mut r = r;
        r.aliases = vec![api_id(77)];
        assert!(!r.is_known_by(&[77].into_iter().collect()), "spell 77 is another recipe");
        assert!(r.is_known_by(&[api_id(77)].into_iter().collect()));
        assert!(r.is_known_by(&[r.spell_id].into_iter().collect()));
    }

    #[test]
    fn cooldown_table() {
        assert_eq!(known_cooldown("Mooncloth"), Some(342_000));
        assert_eq!(known_cooldown("Transmute: Arcanite"), Some(169_200));
        assert_eq!(known_cooldown("Transmute: Earth to Water"), Some(82_800));
        assert_eq!(known_cooldown("Transmute: Undeath to Water"), Some(82_800));
        assert_eq!(known_cooldown("Transmute: Iron to Gold"), Some(3_600));
        assert_eq!(known_cooldown("Elixir of the Mongoose"), None);
        assert_eq!(known_cooldown("Transmute: Something to Else"), None);
    }
}
