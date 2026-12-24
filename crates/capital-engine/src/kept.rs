//! What the characters keep for themselves: the units of what they hold
//! that their own next steps would have them buy again. The stock advice,
//! the posts, the page of the houses and the high price alert all leave
//! them out of what is for sale, so no page sells what another says to
//! keep or to stock up on.
//!
//! - the path to 300 of each profession a character raises
//!   ([`LevelingView::uses`](crate::LevelingView)): units in its bags and
//!   bank;
//! - its next raid nights ([`crate::raid_night::nights_need`]): units in
//!   its bags, bank and mailbox, the bound ones first (they cannot be sold
//!   anyway). In game the same rule is Raid.lua `R.Keep`.

use std::collections::BTreeMap;

use capital_core::character::{Character, Location};
use capital_core::market::MarketKey;
use capital_core::{ItemId, Timestamp};

use crate::{Engine, LevelingView, Result};

/// Units of an item kept, and what for.
#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct Kept {
    pub path: u64,
    /// The professions whose path uses it.
    pub professions: Vec<String>,
    pub raid: u64,
}

impl Kept {
    pub fn units(&self) -> u64 {
        self.path + self.raid
    }
}

/// What a character keeps of what it holds: for its paths (`paths`) first,
/// then for its next raid nights (`nights`: the units they take).
pub(crate) fn kept_of(c: &Character, paths: &[LevelingView], nights: &BTreeMap<ItemId, u64>) -> BTreeMap<ItemId, Kept> {
    let mut out: BTreeMap<ItemId, Kept> = BTreeMap::new();
    // (Two professions may ask for the same units.)
    for v in paths {
        for (item, n) in &v.uses {
            let k = out.entry(*item).or_default();
            k.path += n;
            if !k.professions.contains(&v.profession_name) {
                k.professions.push(v.profession_name.clone());
            }
        }
    }
    let near = c.stock(&[Location::Bags, Location::Bank]);
    for (item, k) in &mut out {
        k.path = k.path.min(near.get(item).copied().unwrap_or(0));
    }
    let all = c.stock(&[Location::Bags, Location::Bank, Location::Mail]);
    for (item, need) in nights {
        let bound: u64 = c.holdings.iter().filter(|h| h.item_id == *item && h.bound && h.location != Location::Auctions).map(|h| h.quantity).sum();
        let left = all.get(item).copied().unwrap_or(0).saturating_sub(out.get(item).map_or(0, |k| k.path));
        let raid = need.saturating_sub(bound).min(left);
        if raid > 0 {
            out.entry(*item).or_default().raid = raid;
        }
    }
    out.retain(|_, k| k.units() > 0);
    out
}

impl Engine {
    /// What each of `characters` keeps, in their order ([module docs](self)).
    pub(crate) fn kept_by_character(&self, market: &MarketKey, characters: &[Character], now: Timestamp) -> Result<Vec<BTreeMap<ItemId, Kept>>> {
        let nights = self.next_nights(now)?;
        let none = BTreeMap::new();
        characters.iter().map(|c| Ok(kept_of(c, &self.leveling_paths(market, Some(&c.id))?, nights.get(&c.id).unwrap_or(&none)))).collect()
    }

    /// What `characters` hold unbound in bags, bank and mail and are free
    /// to sell: less what they keep.
    pub(crate) fn free_units(&self, market: &MarketKey, characters: &[Character], now: Timestamp) -> Result<BTreeMap<ItemId, u64>> {
        let kept = self.kept_units(market, characters, now)?;
        let mut out: BTreeMap<ItemId, u64> = BTreeMap::new();
        for c in characters {
            for (item, n) in c.stock(&[Location::Bags, Location::Bank, Location::Mail]) {
                *out.entry(item).or_insert(0) += n;
            }
        }
        for (item, n) in &mut out {
            *n = n.saturating_sub(kept.get(item).map_or(0, Kept::units));
        }
        Ok(out)
    }

    /// The units of the player's characters of this house that wait to be
    /// sold: free to sell ([`Engine::free_units`]) or on auction here and
    /// not known sold. They take the player's share of the sales before
    /// anything bought to sell does, as the crafts' own supply
    /// ([`capital_core::planner::PlannerParams::own_supply`]).
    pub(crate) fn waiting_units(&self, market: &MarketKey, now: Timestamp) -> Result<BTreeMap<ItemId, u64>> {
        let side: Vec<Character> = self.characters()?.into_iter().filter(|c| !c.profile_only() && c.trades_in(market) && !c.holdings.is_empty()).collect();
        if side.is_empty() {
            return Ok(BTreeMap::new());
        }
        let mut out = self.free_units(market, &side, now)?;
        for a in self.own_auctions(now)?.into_iter().filter(|a| a.market == market.id()) {
            *out.entry(a.item_id).or_insert(0) += a.quantity.saturating_sub(a.sold_units.unwrap_or(0));
        }
        out.retain(|_, n| *n > 0);
        Ok(out)
    }

    /// What `characters` keep together, by item.
    pub(crate) fn kept_units(&self, market: &MarketKey, characters: &[Character], now: Timestamp) -> Result<BTreeMap<ItemId, Kept>> {
        let mut out: BTreeMap<ItemId, Kept> = BTreeMap::new();
        for own in self.kept_by_character(market, characters, now)? {
            for (item, k) in own {
                let e = out.entry(item).or_default();
                e.path += k.path;
                e.raid += k.raid;
                for p in k.professions {
                    if !e.professions.contains(&p) {
                        e.professions.push(p);
                    }
                }
            }
        }
        Ok(out)
    }
}
