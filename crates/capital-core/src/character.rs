//! Characters and what they own, as observed by the addon (or entered by
//! the player). Every section carries its own "observed at" timestamp: the
//! bank, for example, is only visible while the bank window is open, so its
//! data can be days older than the bags.

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};

use crate::market::{House, MarketKey, Region};
use crate::money::Copper;
use crate::{ItemId, Timestamp};

/// Id prefix of characters known only from the Battle.net profile.
pub const PROFILE_ID_PREFIX: &str = "bnet-";

/// Where an item is held.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Location {
    Bags,
    Bank,
    Mail,
    Auctions,
    Equipped,
}

impl Location {
    pub const ALL: [Location; 5] =
        [Location::Bags, Location::Bank, Location::Mail, Location::Auctions, Location::Equipped];

    pub fn as_str(self) -> &'static str {
        match self {
            Location::Bags => "bags",
            Location::Bank => "bank",
            Location::Mail => "mail",
            Location::Auctions => "auctions",
            Location::Equipped => "equipped",
        }
    }

    pub fn parse(s: &str) -> Option<Location> {
        Some(match s {
            "bags" => Location::Bags,
            "bank" => Location::Bank,
            "mail" => Location::Mail,
            "auctions" => Location::Auctions,
            "equipped" => Location::Equipped,
            _ => return None,
        })
    }

    /// Whether items here can be used immediately for crafting/selling
    /// without a trip (bags only).
    pub fn at_hand(self) -> bool {
        matches!(self, Location::Bags)
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Holding {
    pub item_id: ItemId,
    /// Empty for base items; the item link/variant key otherwise.
    #[serde(default)]
    pub variant: String,
    pub quantity: u64,
    pub location: Location,
    /// Soulbound/account-bound copies cannot be sold on the auction house.
    #[serde(default)]
    pub bound: bool,
    /// For own auctions: the listed buyout per unit, when known.
    #[serde(default)]
    pub listed_unit_price: Option<Copper>,
    /// For own auctions: when the auction expires, when known.
    #[serde(default)]
    pub expires_at: Option<Timestamp>,
    /// For own auctions: `neutral` when listed at a Blackwater house.
    #[serde(default)]
    pub listed_house: Option<String>,
    /// For own auctions: the game's id of the auction, when known.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub auction_id: Option<i64>,
}

/// Auctions sold whose gold waits at the mailbox, as far as the game told.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct WaitingSales {
    /// When it was known: the mailbox's last read, or the game's notice.
    pub at: Timestamp,
    pub sales: u64,
    /// The house's cut taken. A stack that sold nobody knows how much of
    /// counts one unit here, all of it in `up_to`.
    pub gold: Copper,
    pub up_to: Copper,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ProfessionSkill {
    pub name: String,
    pub rank: u32,
    pub max_rank: u32,
    /// The player does not raise it ("Not levelling this one", said in
    /// game): no path to 300 is worked out for it by itself.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub not_levelled: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CurrencyAmount {
    pub id: u32,
    pub name: String,
    pub quantity: u64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ReputationStanding {
    pub faction_id: u32,
    pub name: String,
    /// 1 = Hated … 8 = Exalted.
    pub reaction: u8,
    pub value: i64,
    pub max: i64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Character {
    /// Stable identifier: the player GUID reported by the client.
    pub id: String,
    pub name: String,
    pub region: Region,
    pub ruleset: String,
    /// `alliance` / `horde`.
    pub faction: String,
    #[serde(default)]
    pub race: Option<String>,
    #[serde(default)]
    pub class: Option<String>,
    pub level: u32,
    pub money: Copper,
    #[serde(default)]
    pub holdings: Vec<Holding>,
    #[serde(default)]
    pub professions: Vec<ProfessionSkill>,
    /// Known recipe ids (spell ids as reported by the client).
    #[serde(default)]
    pub known_recipes: Vec<u32>,
    /// Known recipe ids from the Battle.net profile (the Web API's recipe
    /// ids, the ones Umbral's catalogue uses). Kept apart from
    /// `known_recipes` so an addon import never erases them.
    #[serde(default)]
    pub profile_recipes: Vec<u32>,
    /// Character id on Battle.net, once linked.
    #[serde(default)]
    pub battlenet_id: Option<u64>,
    /// When each recipe with a cooldown is ready again (recipe id → time),
    /// as last seen in the profession window.
    #[serde(default)]
    pub cooldowns: BTreeMap<u32, Timestamp>,
    /// How far the profession trainers' windows this character opened go,
    /// by profession (`cooking` …): the highest skill asked by a line that
    /// names the item it makes. A window lists what the character does not
    /// know yet, so another character's says nothing about this one.
    #[serde(default)]
    pub trainer_reach: BTreeMap<String, u32>,
    /// Gold over time `(time, copper)`, oldest first, as logged by the addon.
    #[serde(default)]
    pub money_log: Vec<(Timestamp, Copper)>,
    #[serde(default)]
    pub currencies: Vec<CurrencyAmount>,
    #[serde(default)]
    pub reputations: Vec<ReputationStanding>,
    /// Last time each section was observed (`bags`, `bank`, `mail`,
    /// `auctions`, `equipped`, `professions`, `money`…).
    #[serde(default)]
    pub observed: BTreeMap<String, Timestamp>,
    /// Equipped items by slot (1 head … 19 tabard), as the addon saw them.
    #[serde(default)]
    pub gear: Vec<GearPiece>,
    /// Talent trees with the points spent and the talents taken.
    #[serde(default)]
    pub talents: Vec<TalentTree>,
    #[serde(default)]
    pub unspent_talents: Option<u32>,
    /// The specialization's name, when the client has specializations.
    #[serde(default)]
    pub spec: Option<String>,
    /// Character stats from the client (`str`, `agi`, `sta`, `int`, `spi`,
    /// `armor`, `ap`, `crit`, `spellCrit`, `hit`, `spellPower`, `healing`,
    /// `health`, `mana`).
    #[serde(default)]
    pub stats: BTreeMap<String, f64>,
    /// Auction house purchases the addon logged, newest last: they travel
    /// by mail, so until the mailbox is seen again they are in no holding.
    #[serde(default)]
    pub purchases: Vec<Purchase>,
    /// Sales not collected ([`Character::waiting`]): the letters at the
    /// mailbox when it was last read, then each sale told of since.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub sold_waiting: Vec<WaitingSales>,
    /// Last time anything about the character was updated.
    pub updated_at: Timestamp,
}

/// An equipped item.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GearPiece {
    pub slot: u8,
    pub item_id: ItemId,
    /// The name as the client shows it (soulbound pieces are in no price
    /// catalogue).
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub item_level: Option<u32>,
    /// Enchantment id from the item link, when enchanted.
    #[serde(default)]
    pub enchant: Option<u32>,
    #[serde(default)]
    pub gems: Vec<u32>,
    #[serde(default)]
    pub quality: Option<u8>,
    /// The piece's stats as the game computes them (random suffix
    /// included), keyed as the client names them (`AGILITY`, `ARMOR`…).
    #[serde(default)]
    pub stats: std::collections::BTreeMap<String, f64>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TalentTree {
    pub name: String,
    pub points: u32,
    #[serde(default)]
    pub talents: Vec<Talent>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Talent {
    pub name: String,
    pub rank: u32,
    pub max_rank: u32,
    #[serde(default)]
    pub tier: u32,
    #[serde(default)]
    pub column: u32,
}

/// One auction house purchase logged by the addon.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Purchase {
    pub at: Timestamp,
    pub item_id: ItemId,
    pub quantity: u64,
    pub copper: Copper,
    /// Bought from a merchant: straight into the bags, never in the mail.
    #[serde(default)]
    pub vendor: bool,
}

impl Character {
    pub fn house(&self) -> Option<House> {
        House::for_faction(&self.faction)
    }

    /// The faction auction house this character trades in.
    pub fn home_market(&self) -> Option<MarketKey> {
        Some(MarketKey::new(self.region, &self.ruleset, self.house()?))
    }

    /// Whether the character can trade in `market` (its faction house or
    /// the neutral house of the same region and ruleset).
    pub fn trades_in(&self, market: &MarketKey) -> bool {
        market.region == self.region
            && market.ruleset == crate::market::ruleset::normalize(&self.ruleset)
            && (market.house == House::Neutral || Some(market.house) == self.house())
    }

    /// The recipes the character knows: the spell ids the game reported,
    /// and the Battle.net profile's recipe ids tagged as such (the two
    /// numberings overlap on different recipes: see `recipe::api_id`).
    pub fn known_recipe_set(&self) -> HashSet<u32> {
        self.known_recipes.iter().copied().chain(self.profile_recipes.iter().map(|id| crate::recipe::api_id(*id))).collect()
    }

    /// Known only from the Battle.net profile: the addon has never seen it,
    /// so gold, bags and auctions are unknown.
    pub fn profile_only(&self) -> bool {
        self.id.starts_with(PROFILE_ID_PREFIX)
    }

    /// Unbound base-item quantities in the given locations.
    pub fn stock(&self, locations: &[Location]) -> BTreeMap<ItemId, u64> {
        let mut out = BTreeMap::new();
        for h in &self.holdings {
            if h.variant.is_empty() && !h.bound && locations.contains(&h.location) {
                *out.entry(h.item_id).or_insert(0) += h.quantity;
            }
        }
        out
    }

    /// Everything the character owns or has on its way, for planning what to
    /// buy: bags, bank, mail, and purchases made after the mailbox was last
    /// seen (they are in the mail but in no snapshot yet).
    pub fn stock_with_deliveries(&self) -> BTreeMap<ItemId, u64> {
        let mut out = self.stock(&[Location::Bags, Location::Bank, Location::Mail]);
        let mail_seen = self.observed_at(Location::Mail.as_str()).unwrap_or(0);
        for p in self.purchases.iter().filter(|p| p.at > mail_seen && !p.vendor) {
            *out.entry(p.item_id).or_insert(0) += p.quantity;
        }
        out
    }

    pub fn observed_at(&self, section: &str) -> Option<Timestamp> {
        self.observed.get(section).copied()
    }

    /// The sales whose gold waits at the mailbox, together (Auctions.lua
    /// `A.Waiting`): the game keeps a letter 30 days.
    pub fn waiting(&self, now: Timestamp) -> WaitingSales {
        self.sold_waiting.iter().filter(|w| w.at > now - 30 * crate::DAY).fold(WaitingSales { at: now, ..Default::default() }, |a, w| WaitingSales {
            at: now,
            sales: a.sales + w.sales,
            gold: a.gold.saturating_add(w.gold),
            up_to: a.up_to.saturating_add(w.up_to),
        })
    }

    pub fn currency(&self, id: u32) -> Option<u64> {
        self.currencies.iter().find(|c| c.id == id).map(|c| c.quantity)
    }
}

#[cfg(test)]
pub(crate) mod fixtures {
    use super::*;

    pub fn liraen() -> Character {
        Character {
            id: "Player-0000-00000001".into(),
            name: "Liraen".into(),
            region: Region::Eu,
            ruleset: "normal".into(),
            faction: "alliance".into(),
            race: Some("Human".into()),
            class: Some("Priest".into()),
            level: 38,
            money: 30_000,
            holdings: vec![
                Holding { item_id: 1, variant: String::new(), quantity: 12, location: Location::Bags, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None },
                Holding { item_id: 2, variant: String::new(), quantity: 20, location: Location::Bank, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None },
                Holding { item_id: 3, variant: String::new(), quantity: 1, location: Location::Equipped, bound: true, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None },
            ],
            professions: vec![ProfessionSkill { name: "Alchemy".into(), rank: 150, max_rank: 225, not_levelled: false }],
            known_recipes: vec![11],
            profile_recipes: Vec::new(),
            battlenet_id: None,
            cooldowns: BTreeMap::new(),
            trainer_reach: BTreeMap::new(),
            money_log: Vec::new(),
            currencies: vec![],
            reputations: vec![],
            observed: BTreeMap::new(),
            gear: Vec::new(),
            talents: Vec::new(),
            unspent_talents: None,
            spec: None,
            stats: Default::default(),
            purchases: Vec::new(),
            sold_waiting: Vec::new(),
            updated_at: 0,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::fixtures::liraen;
    use super::*;

    #[test]
    fn markets_and_stock() {
        let c = liraen();
        let home = c.home_market().unwrap();
        assert_eq!(home.id(), "eu/normal/alliance");
        assert!(c.trades_in(&home));
        assert!(c.trades_in(&home.with_house(House::Neutral)));
        assert!(!c.trades_in(&home.with_house(House::Horde)));
        assert_eq!(c.stock(&[Location::Bags]).get(&1), Some(&12));
        assert_eq!(c.stock(&[Location::Bags, Location::Bank]).len(), 2);
        assert!(c.stock(&[Location::Equipped]).is_empty(), "bound gear is not stock");
    }
}
