//! Item metadata (the catalogue), independent of any market.

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::ItemId;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Quality {
    Poor,
    Common,
    Uncommon,
    Rare,
    Epic,
    Legendary,
    Artifact,
}

impl Quality {
    pub fn from_index(i: u8) -> Option<Quality> {
        Some(match i {
            0 => Quality::Poor,
            1 => Quality::Common,
            2 => Quality::Uncommon,
            3 => Quality::Rare,
            4 => Quality::Epic,
            5 => Quality::Legendary,
            6 => Quality::Artifact,
            _ => return None,
        })
    }

    /// Parses the uppercase type names used by the Blizzard API
    /// (`"UNCOMMON"`) as well as lowercase names.
    pub fn parse(s: &str) -> Option<Quality> {
        Some(match s.trim().to_ascii_lowercase().as_str() {
            "poor" => Quality::Poor,
            "common" => Quality::Common,
            "uncommon" => Quality::Uncommon,
            "rare" => Quality::Rare,
            "epic" => Quality::Epic,
            "legendary" => Quality::Legendary,
            "artifact" => Quality::Artifact,
            _ => return None,
        })
    }

    pub fn index(self) -> u8 {
        self as u8
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Binding {
    None,
    OnPickup,
    OnEquip,
    OnUse,
    Quest,
}

impl Binding {
    pub fn parse(s: &str) -> Option<Binding> {
        Some(match s.trim().to_ascii_uppercase().as_str() {
            "NONE" | "" => Binding::None,
            "ON_ACQUIRE" | "ON_PICKUP" | "BIND_ON_PICKUP" => Binding::OnPickup,
            "ON_EQUIP" | "BIND_ON_EQUIP" => Binding::OnEquip,
            "ON_USE" | "BIND_ON_USE" => Binding::OnUse,
            "QUEST" => Binding::Quest,
            _ => return None,
        })
    }

    /// The client's `bindType` (C_Item.GetItemInfo).
    pub fn from_client(bind_type: i64) -> Option<Binding> {
        Some(match bind_type {
            0 => Binding::None,
            1 => Binding::OnPickup,
            2 => Binding::OnEquip,
            3 => Binding::OnUse,
            4 => Binding::Quest,
            _ => return None,
        })
    }

    /// Whether the item can ever be listed on the auction house.
    pub fn tradeable(self) -> bool {
        !matches!(self, Binding::OnPickup | Binding::Quest)
    }
}

/// English names of the game's item classes the engine reads (armor types
/// for the demand forecast), from the client's numeric class and subclass.
/// The client's inventory type number (Umbral's `inv`) as the slot name the
/// client's item functions return (`INVTYPE_HEAD`…).
pub fn inventory_type(n: i64) -> Option<&'static str> {
    Some(match n {
        1 => "INVTYPE_HEAD",
        2 => "INVTYPE_NECK",
        3 => "INVTYPE_SHOULDER",
        4 => "INVTYPE_BODY",
        5 => "INVTYPE_CHEST",
        6 => "INVTYPE_WAIST",
        7 => "INVTYPE_LEGS",
        8 => "INVTYPE_FEET",
        9 => "INVTYPE_WRIST",
        10 => "INVTYPE_HAND",
        11 => "INVTYPE_FINGER",
        12 => "INVTYPE_TRINKET",
        13 => "INVTYPE_WEAPON",
        14 => "INVTYPE_SHIELD",
        15 => "INVTYPE_RANGED",
        16 => "INVTYPE_CLOAK",
        17 => "INVTYPE_2HWEAPON",
        18 => "INVTYPE_BAG",
        19 => "INVTYPE_TABARD",
        20 => "INVTYPE_ROBE",
        21 => "INVTYPE_WEAPONMAINHAND",
        22 => "INVTYPE_WEAPONOFFHAND",
        23 => "INVTYPE_HOLDABLE",
        24 => "INVTYPE_AMMO",
        25 => "INVTYPE_THROWN",
        26 => "INVTYPE_RANGEDRIGHT",
        27 => "INVTYPE_QUIVER",
        28 => "INVTYPE_RELIC",
        _ => return None,
    })
}

/// Weapon subclasses as the client numbers them.
pub fn weapon_subclass(sub: i64) -> Option<&'static str> {
    Some(match sub {
        0 => "Axe (1H)",
        1 => "Axe (2H)",
        2 => "Bow",
        3 => "Gun",
        4 => "Mace (1H)",
        5 => "Mace (2H)",
        6 => "Polearm",
        7 => "Sword (1H)",
        8 => "Sword (2H)",
        10 => "Staff",
        13 => "Fist Weapon",
        15 => "Dagger",
        16 => "Thrown",
        18 => "Crossbow",
        19 => "Wand",
        20 => "Fishing Pole",
        _ => return None,
    })
}

pub fn class_names(class: Option<i64>, sub: Option<i64>) -> (Option<&'static str>, Option<&'static str>) {
    match (class, sub) {
        (Some(4), Some(1)) => (Some("Armor"), Some("Cloth")),
        (Some(4), Some(2)) => (Some("Armor"), Some("Leather")),
        (Some(4), Some(3)) => (Some("Armor"), Some("Mail")),
        (Some(4), Some(4)) => (Some("Armor"), Some("Plate")),
        (Some(4), Some(6)) => (Some("Armor"), Some("Shield")),
        (Some(4), _) => (Some("Armor"), None),
        (Some(2), Some(sub)) => (Some("Weapon"), weapon_subclass(sub)),
        (Some(2), _) => (Some("Weapon"), None),
        (Some(0), _) => (Some("Consumable"), None),
        // Arrows and bullets, as the official item API names the class.
        (Some(6), _) => (Some("Projectile"), None),
        // Herbs, for the hotfixes that move every herb (`crate::hotfix`).
        (Some(7), Some(9)) => (Some("Tradeskill"), Some("Herb")),
        (Some(7), _) => (Some("Tradeskill"), None),
        (Some(9), _) => (Some("Recipe"), None),
        _ => (None, None),
    }
}

/// What we know about an item. Every field except `id` and `name` is
/// optional because sources disagree and many Forever items are not yet
/// resolved by the official item API.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ItemInfo {
    pub id: ItemId,
    pub name: String,
    #[serde(default)]
    pub quality: Option<Quality>,
    #[serde(default)]
    pub icon: Option<String>,
    /// Price a vendor pays for one unit (basis of AH deposits).
    #[serde(default)]
    pub vendor_sell: Option<Copper>,
    /// Price a vendor charges, when the item is sold by an NPC.
    #[serde(default)]
    pub vendor_buy: Option<Copper>,
    /// True when some NPC vendor sells the item (vials, threads, flux…).
    #[serde(default)]
    pub sold_by_vendor: bool,
    #[serde(default)]
    pub max_stack: Option<u32>,
    #[serde(default)]
    pub binding: Option<Binding>,
    #[serde(default)]
    pub item_level: Option<u32>,
    #[serde(default)]
    pub required_level: Option<u32>,
    #[serde(default)]
    pub class_name: Option<String>,
    #[serde(default)]
    pub subclass_name: Option<String>,
    /// Where it is worn, as the client names it (`INVTYPE_HEAD`, …).
    #[serde(default)]
    pub equip_slot: Option<String>,
    /// Whether the game lets it be disenchanted, when the game client said
    /// so ([`GameFacts`]): `Some(false)` its tooltip says *Cannot be
    /// disenchanted*, `Some(true)` a later client's says it can be. `None`
    /// when the client said nothing: the engine's own rules decide
    /// ([`crate::disenchant::gear_of`]).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub disenchantable: Option<bool>,
}

/// Longest name kept from a feed.
pub const MAX_NAME: usize = 128;

/// Text from a feed or a game file, safe to show anywhere: control
/// characters (terminal escapes, newlines) dropped, at most `max` characters.
pub fn clean_text(s: &str, max: usize) -> String {
    s.chars().filter(|c| !c.is_control()).take(max).collect()
}

impl ItemInfo {
    pub fn named(id: ItemId, name: impl Into<String>) -> ItemInfo {
        ItemInfo {
            id,
            name: clean_text(&name.into(), MAX_NAME),
            quality: None,
            icon: None,
            vendor_sell: None,
            vendor_buy: None,
            sold_by_vendor: false,
            max_stack: None,
            binding: None,
            item_level: None,
            required_level: None,
            class_name: None,
            subclass_name: None,
            equip_slot: None,
            disenchantable: None,
        }
    }

    /// Merges `other` into `self`, keeping existing values where `other`
    /// has none. Lets several partial sources build one record.
    pub fn merge_from(&mut self, other: &ItemInfo) {
        if !other.name.is_empty() && (self.name.is_empty() || self.name.starts_with("Item #")) {
            self.name = other.name.clone();
        }
        macro_rules! fill {
            ($($f:ident),*) => { $( if other.$f.is_some() { self.$f = other.$f.clone(); } )* };
        }
        fill!(quality, icon, vendor_sell, vendor_buy, max_stack, binding, item_level, required_level, class_name, subclass_name, equip_slot, disenchantable);
        self.sold_by_vendor |= other.sold_by_vendor;
    }

    /// What the game client said of the item put over what the catalogues
    /// say: where the two differ, the game's word wins.
    pub fn apply_game(&mut self, facts: &GameFacts) {
        if facts.binding.is_some() {
            self.binding = facts.binding;
        }
        if let Some(stack) = facts.max_stack.filter(|s| *s > 0) {
            self.max_stack = Some(stack);
        }
        if facts.disenchantable.is_some() {
            self.disenchantable = facts.disenchantable;
        }
    }

    /// The cheapest way to obtain one unit from an NPC, if any.
    pub fn vendor_price(&self) -> Option<Copper> {
        if self.sold_by_vendor {
            self.vendor_buy.filter(|p| *p > 0)
        } else {
            None
        }
    }
}

/// What the game client itself says of an item, as the addon read it in
/// game (`AzerothCapitalDB.items`, `noDisenchant`): how it binds, how many
/// make a stack, whether it can be disenchanted. The catalogues (the item
/// API, the community's data) describe the game from outside; the client
/// is the game. Its word wins over theirs where they differ
/// ([`ItemInfo::apply_game`]), and the word of a later client wins over an
/// earlier one's (`build`).
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct GameFacts {
    pub item_id: ItemId,
    /// The client's build number it was read under (`71309` of
    /// `1.60.1.71309`), when known ([`build_number`]).
    #[serde(default)]
    pub build: Option<u32>,
    #[serde(default)]
    pub binding: Option<Binding>,
    #[serde(default)]
    pub max_stack: Option<u32>,
    /// `Some(false)`: the client's tooltip says *Cannot be disenchanted*;
    /// `Some(true)`: a later client's says it can be.
    #[serde(default)]
    pub disenchantable: Option<bool>,
}

impl GameFacts {
    /// Whether the client said anything at all.
    pub fn is_empty(&self) -> bool {
        self.binding.is_none() && self.max_stack.is_none() && self.disenchantable.is_none()
    }
}

/// The build number of a client build as the addon writes it: the last
/// part of `1.60.1.71309` (the client's version and build), or the number
/// alone (`71309`). `None` for a version without its build (`1.60.1`).
pub fn build_number(build: &str) -> Option<u32> {
    let parts: Vec<&str> = build.trim().split('.').collect();
    let last = match parts.len() {
        1 => parts[0],
        n if n >= 4 => parts[n - 1],
        _ => return None,
    };
    last.trim().parse::<u32>().ok().filter(|n| *n > 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_games_word_wins_over_the_catalogue() {
        let mut wand = ItemInfo::named(990_201, "Demo Wand");
        wand.binding = Some(Binding::OnEquip);
        wand.max_stack = Some(20);
        let said = GameFacts { item_id: 990_201, build: Some(71_309), binding: Some(Binding::OnPickup), max_stack: Some(1), disenchantable: Some(false) };
        wand.apply_game(&said);
        assert_eq!((wand.binding, wand.max_stack, wand.disenchantable), (Some(Binding::OnPickup), Some(1), Some(false)));
        // Nothing said: the catalogue's word stays.
        let mut cap = ItemInfo::named(990_202, "Demo Cap");
        cap.binding = Some(Binding::OnEquip);
        cap.apply_game(&GameFacts { item_id: 990_202, max_stack: Some(0), ..Default::default() });
        assert_eq!((cap.binding, cap.max_stack, cap.disenchantable), (Some(Binding::OnEquip), None, None));
        assert!(GameFacts { item_id: 1, build: Some(1), ..Default::default() }.is_empty());
    }

    #[test]
    fn a_builds_number() {
        assert_eq!(build_number("1.60.1.71309"), Some(71_309));
        assert_eq!(build_number("71309"), Some(71_309));
        assert_eq!((build_number("1.60.1"), build_number(""), build_number("x"), build_number("0")), (None, None, None, None));
    }

    #[test]
    fn merge_keeps_known_fields() {
        let mut a = ItemInfo::named(1, "Item #1");
        a.vendor_sell = Some(10);
        let mut b = ItemInfo::named(1, "Peacebloom");
        b.quality = Some(Quality::Common);
        a.merge_from(&b);
        assert_eq!(a.name, "Peacebloom");
        assert_eq!(a.vendor_sell, Some(10));
        assert_eq!(a.quality, Some(Quality::Common));
    }

    #[test]
    fn parses_enums() {
        assert_eq!(Quality::parse("UNCOMMON"), Some(Quality::Uncommon));
        assert_eq!(Quality::from_index(4), Some(Quality::Epic));
        assert_eq!(Binding::parse("ON_ACQUIRE"), Some(Binding::OnPickup));
        assert!(!Binding::OnPickup.tradeable());
        assert!(Binding::OnEquip.tradeable());
    }

    #[test]
    fn item_classes_are_named_as_the_official_api_names_them() {
        assert_eq!(class_names(Some(0), None), (Some("Consumable"), None));
        assert_eq!(class_names(Some(6), Some(2)), (Some("Projectile"), None), "arrows");
        assert_eq!(class_names(Some(4), Some(2)), (Some("Armor"), Some("Leather")));
        assert_eq!(class_names(Some(12), None), (None, None));
        assert_eq!(class_names(Some(7), Some(9)), (Some("Tradeskill"), Some("Herb")));
    }

    #[test]
    fn vendor_price_requires_vendor_flag() {
        let mut i = ItemInfo::named(3371, "Empty Vial");
        i.vendor_buy = Some(4);
        assert_eq!(i.vendor_price(), None);
        i.sold_by_vendor = true;
        assert_eq!(i.vendor_price(), Some(4));
    }
}
