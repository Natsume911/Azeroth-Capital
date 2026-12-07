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
    /// Other ids of the same craft: the client reports spell ids, the
    /// Battle.net profile and catalogues use Web API recipe ids.
    #[serde(default)]
    pub aliases: Vec<u32>,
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

    /// Whether a crafting cooldown limits this recipe. Uses the explicit
    /// value when present, otherwise recognises transmutations by name.
    pub fn has_cooldown(&self) -> bool {
        self.cooldown_secs.map(|c| c > 0).unwrap_or(false)
            || self.name.to_ascii_lowercase().starts_with("transmute")
    }

    /// True if the character knows this recipe, given the ids the addon or
    /// the profile API reported (spell ids, and recipe item ids as some
    /// sources use those).
    pub fn is_known_by(&self, known: &std::collections::HashSet<u32>) -> bool {
        known.contains(&self.spell_id)
            || self.aliases.iter().any(|a| known.contains(a))
            || self.recipe_item_id.map(|i| known.contains(&i)).unwrap_or(false)
    }
}

/// Crafting cooldowns of WoW Forever, from the client's spell data
/// (build 1.60.1): used when a source does not report the cooldown.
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
        let known: std::collections::HashSet<u32> = [99].into_iter().collect();
        assert!(r.is_known_by(&known));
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
