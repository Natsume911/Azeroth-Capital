//! The character sheet: gear, talents and stats as the addon saw them, and
//! what the auction house sells right now that improves each slot within
//! the character's gold.
//!
//! "Better" is measured in points for the character's role (`fit`): each
//! stat of the piece on sale against the piece worn in that slot, as the
//! game computes them (the addon reads them), or estimated for a random
//! suffix the game has not shown yet. Without stats on either side, item
//! level is the measure, and the page says so.

use std::borrow::Cow;
use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::character::{Character, TalentTree};
use capital_core::item::ItemInfo;
use capital_core::market::MarketKey;
use capital_core::{Copper, ItemId, Timestamp};

use crate::analysis::book_for;
use crate::fit::{self, Role, RoleSource, Stats};
use crate::{Engine, Result};

/// Slots an enchanter can enchant in this era: chest, legs (armor kits),
/// feet, wrists, hands, back, main hand (and a shield in the off hand).
const ENCHANTABLE: [u8; 7] = [5, 7, 8, 9, 10, 15, 16];
/// Slots where the armor type matters (the cloak is cloth for everyone).
const ARMOR_SLOTS: [u8; 8] = [1, 3, 5, 6, 7, 8, 9, 10];
/// Upgrades listed per slot within the budget…
const PER_SLOT: usize = 3;
/// … and above it.
const ABOVE_BUDGET: usize = 2;
/// Best buys across slots on the page.
const PICKS: usize = 5;
/// Fewer points than this is no upgrade worth gold.
const MIN_GAIN: f64 = 0.5;
/// Pieces this many item levels below the worn one are still compared,
/// when their stats are known (the right stats beat a higher level).
const BELOW_WORN: u32 = 5;
/// Items whose stats the addon is asked to read, at most.
const WANTED: usize = 150;

/// A stat and a number: a change, or a weight.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct StatValue {
    pub key: String,
    pub value: f64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SheetSlot {
    pub slot: u8,
    pub item_id: Option<ItemId>,
    pub name: Option<String>,
    /// Icon file name (`inv_helmet_04`), when the catalogue knows it.
    pub icon: Option<String>,
    pub item_level: Option<u32>,
    pub quality: Option<u8>,
    pub enchanted: bool,
    pub enchantable: bool,
    /// What it would cost to buy the same item on this market now (equipped
    /// gear is usually soulbound: a replacement cost, not a sale value).
    pub value: Option<Copper>,
    /// The piece's stats as the game computed them (empty: not read yet).
    pub stats: BTreeMap<String, f64>,
    /// Its points for the character's role.
    pub score: Option<f64>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Upgrade {
    pub slot: u8,
    pub item_id: ItemId,
    /// Random-suffix variant (`u:12718`), empty for the plain item.
    pub variant: String,
    /// With the suffix (`Raider Shortsword of the Eagle`).
    pub name: String,
    pub item_level: u32,
    /// Item levels above what the slot holds now (the whole level when the
    /// slot is empty).
    pub gain: u32,
    pub required_level: Option<u32>,
    /// Cheapest buyout on the market now.
    pub price: Copper,
    pub quality: Option<u8>,
    /// Armor or weapon type (`Leather`, `Sword (1H)`…).
    pub kind: Option<String>,
    pub icon: Option<String>,
    /// Affordable with the budget; the best few above it are listed too,
    /// flagged, so a slot is never just "nothing".
    pub within_budget: bool,
    /// Points over the piece worn in `slot` for the character's role; `None`
    /// when either side's stats are unknown (then `gain` is the measure).
    pub score_gain: Option<f64>,
    /// `game` (read by the addon), `estimate` (random suffix sized from the
    /// item level) or empty (unknown).
    pub stats_source: String,
    /// The piece's stats, as `stats_source` says.
    pub stats: BTreeMap<String, f64>,
    /// What changes against the worn piece, what counts most first.
    pub deltas: Vec<StatValue>,
    /// Among the best buys across slots (points for the gold).
    pub top_pick: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CharacterSheet {
    pub character_id: String,
    pub name: String,
    pub class: Option<String>,
    pub race: Option<String>,
    pub level: u32,
    pub faction: String,
    /// The talent tree with the most points.
    pub spec: Option<String>,
    pub unspent_talents: Option<u32>,
    pub talents: Vec<TalentTree>,
    pub stats: BTreeMap<String, f64>,
    pub slots: Vec<SheetSlot>,
    pub average_item_level: Option<f64>,
    pub missing_enchants: u32,
    pub upgrades: Vec<Upgrade>,
    /// Gold the upgrades were searched within.
    pub budget: Copper,
    /// When the addon last saw the gear (`None`: never, e.g. a character
    /// known only from Battle.net).
    pub gear_seen_at: Option<Timestamp>,
    /// The role points are counted for (`fit::Role`), `None` when nothing
    /// tells it (then upgrades go by item level).
    pub role: Option<String>,
    /// `chosen`, `spec`, `gear` or `class`.
    pub role_source: Option<String>,
    /// Points per stat for the role, heaviest first.
    pub weights: Vec<StatValue>,
    /// The worn pieces' stats were read by the addon (an older addon did not).
    pub worn_stats_known: bool,
    /// The best buys within the budget across slots: most points for the
    /// gold, worthwhile gains only.
    pub picks: Vec<Upgrade>,
    /// Plain items on sale for these slots whose stats the addon has not
    /// read yet: it reads them at the next login.
    pub wanted: Vec<ItemId>,
    /// `cat` or `bear` for a feral druid, from the talents.
    pub build_variant: Option<String>,
    /// Weapon types the talents improve (`Sword (1H)`…).
    pub build_weapons: Vec<String>,
    /// The best piece on the whole auction house for each slot, whatever it
    /// costs (two for rings, trinkets and dual wielding), for the role.
    pub market_best: Vec<Upgrade>,
}

/// Character slots an item type can go in. None for a shirt or a tabard:
/// they make nobody stronger, whatever their level, so neither is ever an
/// upgrade.
pub fn slots_for(equip: &str, class: &str) -> &'static [u8] {
    match equip {
        "INVTYPE_HEAD" => &[1],
        "INVTYPE_NECK" => &[2],
        "INVTYPE_SHOULDER" => &[3],
        "INVTYPE_CHEST" | "INVTYPE_ROBE" => &[5],
        "INVTYPE_WAIST" => &[6],
        "INVTYPE_LEGS" => &[7],
        "INVTYPE_FEET" => &[8],
        "INVTYPE_WRIST" => &[9],
        "INVTYPE_HAND" => &[10],
        "INVTYPE_FINGER" => &[11, 12],
        "INVTYPE_TRINKET" => &[13, 14],
        "INVTYPE_CLOAK" => &[15],
        "INVTYPE_WEAPON" if dual_wields(class) => &[16, 17],
        "INVTYPE_WEAPON" | "INVTYPE_2HWEAPON" | "INVTYPE_WEAPONMAINHAND" => &[16],
        "INVTYPE_WEAPONOFFHAND" | "INVTYPE_SHIELD" | "INVTYPE_HOLDABLE" => &[17],
        "INVTYPE_RANGED" | "INVTYPE_RANGEDRIGHT" | "INVTYPE_THROWN" | "INVTYPE_RELIC" => &[18],
        _ => &[],
    }
}

fn dual_wields(class: &str) -> bool {
    matches!(class, "WARRIOR" | "ROGUE" | "HUNTER")
}

/// `PRIEST`, `DEATHKNIGHT`…: the client's class token, whatever the source
/// wrote (`Priest`, `Death Knight`).
pub fn class_token(class: Option<&str>) -> String {
    class.unwrap_or_default().chars().filter(|c| c.is_alphanumeric()).collect::<String>().to_uppercase()
}

/// The armor type a class should wear at `level` (the best it can).
pub fn best_armor(class: &str, level: u32) -> Option<&'static str> {
    Some(match class {
        "WARRIOR" | "PALADIN" if level >= 40 => "Plate",
        "WARRIOR" | "PALADIN" => "Mail",
        "HUNTER" | "SHAMAN" if level >= 40 => "Mail",
        "HUNTER" | "SHAMAN" | "ROGUE" | "DRUID" => "Leather",
        "PRIEST" | "MAGE" | "WARLOCK" => "Cloth",
        _ => return None,
    })
}

/// Whether a character of `class` at `level` can use `item` (armor and
/// weapon proficiencies of this era). Unknown classes and types pass.
pub fn usable(class: &str, level: u32, item: &ItemInfo) -> bool {
    let sub = item.subclass_name.as_deref().unwrap_or("");
    match item.class_name.as_deref() {
        Some("Armor") => match sub {
            "Cloth" | "" => true,
            "Leather" => !matches!(class, "PRIEST" | "MAGE" | "WARLOCK"),
            "Mail" => matches!(class, "WARRIOR" | "PALADIN") || (matches!(class, "HUNTER" | "SHAMAN") && level >= 40),
            "Plate" => matches!(class, "WARRIOR" | "PALADIN") && level >= 40,
            "Shield" => matches!(class, "WARRIOR" | "PALADIN" | "SHAMAN"),
            _ => true,
        },
        Some("Weapon") => {
            let allowed: &[&str] = match class {
                "WARRIOR" => &["Axe (1H)", "Axe (2H)", "Bow", "Gun", "Mace (1H)", "Mace (2H)", "Polearm", "Sword (1H)", "Sword (2H)", "Staff", "Fist Weapon", "Dagger", "Thrown", "Crossbow"],
                "PALADIN" => &["Axe (1H)", "Axe (2H)", "Mace (1H)", "Mace (2H)", "Polearm", "Sword (1H)", "Sword (2H)"],
                "HUNTER" => &["Axe (1H)", "Axe (2H)", "Bow", "Gun", "Polearm", "Sword (1H)", "Sword (2H)", "Staff", "Fist Weapon", "Dagger", "Thrown", "Crossbow"],
                "ROGUE" => &["Bow", "Gun", "Mace (1H)", "Sword (1H)", "Fist Weapon", "Dagger", "Thrown", "Crossbow"],
                "PRIEST" => &["Mace (1H)", "Staff", "Dagger", "Wand"],
                "SHAMAN" => &["Axe (1H)", "Axe (2H)", "Mace (1H)", "Mace (2H)", "Staff", "Fist Weapon", "Dagger"],
                "MAGE" | "WARLOCK" => &["Sword (1H)", "Staff", "Dagger", "Wand"],
                "DRUID" => &["Mace (1H)", "Mace (2H)", "Staff", "Fist Weapon", "Dagger"],
                _ => return true,
            };
            sub.is_empty() || allowed.contains(&sub)
        }
        _ => true,
    }
}

/// Setting: the role chosen on the character page, by character id.
const ROLES_KEY: &str = "character.roles";

fn chosen_roles(db: &capital_store::Store) -> Result<HashMap<String, String>> {
    Ok(db.setting(ROLES_KEY)?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default())
}

/// The role points are counted for, and where it came from: chosen on the
/// page, the specialization, the worn gear, or the class's usual one.
pub fn resolve_role(chosen: Option<&str>, talents: Option<Role>, spec: Option<&str>, class: &str, worn: &[&Stats]) -> Option<(Role, RoleSource)> {
    if let Some(r) = chosen.and_then(Role::parse) {
        return Some((r, RoleSource::Chosen));
    }
    if let Some(r) = talents {
        return Some((r, RoleSource::Talents));
    }
    if let Some(r) = spec.and_then(fit::role_for_spec) {
        return Some((r, RoleSource::Spec));
    }
    // A class with one usual role, else what the gear leans to.
    if let Some(r) = fit::class_role(class) {
        return Some((r, RoleSource::Class));
    }
    fit::role_from_gear(worn.iter().copied(), class).map(|r| (r, RoleSource::Gear))
}

/// A piece on sale before ranking.
struct Candidate {
    upgrade: Upgrade,
    /// Item levels below the worn piece (0 when above).
    below: u32,
}

impl Engine {
    /// Chooses the role a character's gear is weighed for (`None`: read it
    /// from the specialization and the gear again).
    pub fn set_character_role(&self, character_id: &str, role: Option<&str>) -> Result<()> {
        let db = self.db();
        let mut roles = chosen_roles(&db)?;
        match role.and_then(Role::parse) {
            Some(r) => roles.insert(character_id.to_string(), r.as_str().to_string()),
            None => roles.remove(character_id),
        };
        db.set_setting(ROLES_KEY, &serde_json::to_string(&roles).unwrap_or_default())?;
        Ok(())
    }

    /// The sheet of `character_id`, or of the character played last (with
    /// gear seen by the addon). `budget` defaults to the character's gold;
    /// `role` (`fit::Role`) overrides the one chosen on the page, which
    /// overrides the one read from spec and gear.
    pub fn character_sheet(&self, market: &MarketKey, character_id: Option<&str>, budget: Option<Copper>, role: Option<&str>, _now: Timestamp) -> Result<Option<CharacterSheet>> {
        let settings = self.settings()?;
        let db = self.db();
        let characters = db.characters()?;
        let character: Option<&Character> = match character_id {
            Some(id) => characters.iter().find(|c| c.id == id),
            None => characters.iter().filter(|c| !c.gear.is_empty()).max_by_key(|c| c.updated_at).or_else(|| characters.first()),
        };
        let Some(c) = character else { return Ok(None) };
        let class = class_token(c.class.as_deref());
        let items: HashMap<ItemId, ItemInfo> = db.items()?.into_iter().map(|i| (i.id, i)).collect();
        let book = book_for(&db, &settings, market)?.map(|(_, b)| b);
        let budget = budget.unwrap_or(c.money).max(0);
        let cache = crate::import::item_stats(&db)?;
        let suffixes = crate::refresh::suffix_names(&db)?;

        // The client's specialization, else the tree with the most points
        // (when the trees have names).
        // The build the talents taken say (by the client's tree names, or by
        // the talents' own names on Forever's single list).
        let talent_input: Vec<(String, u32, Vec<(String, u32)>)> =
            c.talents.iter().map(|t| (t.name.clone(), t.points, t.talents.iter().map(|x| (x.name.clone(), x.rank)).collect())).collect();
        let build = fit::build_from_talents(&class, &talent_input);
        let spec = c.spec.clone().or_else(|| build.as_ref().map(|b| b.tree.clone()));
        let worn: Vec<&Stats> = c.gear.iter().filter(|g| g.slot != 4 && g.slot != 19 && !g.stats.is_empty()).map(|g| &g.stats).collect();
        let worn_stats_known = !worn.is_empty();
        let stored = chosen_roles(&db)?.remove(&c.id);
        let resolved = resolve_role(role.or(stored.as_deref()), build.as_ref().map(|b| b.role), c.spec.as_deref(), &class, &worn);
        let weights = resolved.map(|(r, _)| fit::weights(r, &class, c.level)).unwrap_or_default();
        let score_of = |stats: &Stats| (!weights.is_empty() && !stats.is_empty()).then(|| fit::score(stats, &weights));
        // A weapon of a type the talents improve is worth that much more.
        let talent_bonus = |subclass: Option<&str>, points: f64| -> f64 {
            if build.as_ref().is_some_and(|b| b.favours(subclass)) && points > 0.0 {
                points * fit::WEAPON_TALENT_BONUS
            } else {
                0.0
            }
        };
        let subclass_of = |id: ItemId| items.get(&id).and_then(|i| i.subclass_name.as_deref());

        let mut slots = Vec::new();
        for piece in &c.gear {
            let info = items.get(&piece.item_id);
            slots.push(SheetSlot {
                slot: piece.slot,
                item_id: Some(piece.item_id),
                name: piece.name.clone().filter(|n| !n.is_empty()).or_else(|| info.map(|i| i.name.clone()).filter(|n| !n.is_empty() && !n.starts_with("Item #"))),
                icon: info.and_then(|i| i.icon.clone()),
                item_level: piece.item_level.or_else(|| info.and_then(|i| i.item_level)),
                quality: piece.quality.or_else(|| info.and_then(|i| i.quality.map(|q| q.index()))),
                enchanted: piece.enchant.is_some(),
                enchantable: ENCHANTABLE.contains(&piece.slot)
                    || (piece.slot == 17 && info.and_then(|i| i.equip_slot.as_deref()) == Some("INVTYPE_SHIELD")),
                value: book.as_ref().and_then(|b| b.quote(piece.item_id)).map(|q| q.market_value).filter(|v| *v > 0),
                stats: piece.stats.clone(),
                score: score_of(&piece.stats).map(|p| p + talent_bonus(info.and_then(|i| i.subclass_name.as_deref()), p)),
            });
        }
        slots.sort_by_key(|s| s.slot);
        let worn_levels: Vec<u32> = slots.iter().filter(|s| s.slot != 4 && s.slot != 19).filter_map(|s| s.item_level).collect();
        let average_item_level = (!worn_levels.is_empty()).then(|| worn_levels.iter().map(|l| f64::from(*l)).sum::<f64>() / worn_levels.len() as f64);
        let missing_enchants = slots.iter().filter(|s| s.enchantable && !s.enchanted).count() as u32;

        let empty = Stats::new();
        let level_in = |slot: u8| slots.iter().find(|s| s.slot == slot).and_then(|s| s.item_level).unwrap_or(0);
        let slot_of = |slot: u8| slots.iter().find(|s| s.slot == slot);
        // What a slot holds, for the comparison: nothing worn counts as no
        // stats; a piece worn but not read is unknown.
        let worn_stats = |slot: u8| -> Option<&Stats> {
            match slot_of(slot) {
                None => Some(&empty),
                Some(s) if s.stats.is_empty() => None,
                Some(s) => Some(&s.stats),
            }
        };
        let equip_of = |slot: u8| c.gear.iter().find(|g| g.slot == slot).and_then(|g| items.get(&g.item_id)).and_then(|i| i.equip_slot.as_deref());
        // A two-handed weapon fills both hands: only another two-hander
        // replaces it, and the off hand stays empty.
        let two_handed = equip_of(16) == Some("INVTYPE_2HWEAPON");
        let best = best_armor(&class, c.level);
        let mut candidates: Vec<Candidate> = Vec::new();
        let mut wanted: Vec<(u32, ItemId)> = Vec::new();
        // (kind of slot, slots it fits, points, piece)
        let mut market: Vec<(u8, usize, f64, Upgrade)> = Vec::new();
        if let (Some(book), false) = (book.as_ref(), c.gear.is_empty()) {
            for q in book.quotes().filter_map(|q| book.to_buy(q.item_id)).filter(|q| q.quantity > 0 && q.min_buyout > 0) {
                let Some(info) = items.get(&q.item_id) else { continue };
                let (Some(equip), Some(ilvl)) = (info.equip_slot.as_deref(), info.item_level) else { continue };
                if info.required_level.is_some_and(|r| r > c.level) || !usable(&class, c.level, info) {
                    continue;
                }
                let fits = slots_for(equip, &class);
                if fits.is_empty() {
                    continue;
                }
                // Body armor of a lower type than the class wears is no upgrade.
                let armor_type = info.subclass_name.as_deref().filter(|s| matches!(*s, "Cloth" | "Leather" | "Mail" | "Plate"));
                if fits.iter().any(|s| ARMOR_SLOTS.contains(s)) && info.class_name.as_deref() == Some("Armor") {
                    if let (Some(t), Some(b)) = (armor_type, best) {
                        if t != b {
                            continue;
                        }
                    }
                }
                let suffix = suffixes.get(&q.variant);
                // The piece's stats: read by the game, else a suffix estimate
                // over the plain item's (armor), else unknown.
                let (stats, source): (Stats, &str) = match suffix {
                    None if q.variant.is_empty() => match cache.get(&q.item_id.to_string()) {
                        Some(s) => (s.clone(), "game"),
                        None => (Stats::new(), ""),
                    },
                    None => (Stats::new(), ""),
                    Some(sfx) => match cache.get(&format!("{}|{sfx}", q.item_id)) {
                        Some(s) => (s.clone(), "game"),
                        None => match fit::suffix_estimate(sfx, ilvl, equip, info.quality.map(|x| x.index())) {
                            Some(mut est) => {
                                if let Some(base) = cache.get(&q.item_id.to_string()) {
                                    for (k, v) in base {
                                        est.entry(k.clone()).or_insert(*v);
                                    }
                                }
                                (est, "estimate")
                            }
                            None => (Stats::new(), ""),
                        },
                    },
                };
                // Points for the role; a weapon of a type the talents improve
                // counts that much more.
                let candidate_score = score_of(&stats).map(|p| p + talent_bonus(info.subclass_name.as_deref(), p));
                let worn_points = |slot: u8| -> Option<f64> {
                    let s = worn_stats(slot)?;
                    let p = score_of(s).unwrap_or(0.0);
                    let sub = c.gear.iter().find(|g| g.slot == slot).and_then(|g| subclass_of(g.item_id));
                    Some(p + talent_bonus(sub, p))
                };
                // The slot it would replace: of two (rings, trinkets, one-hand
                // weapons), the one with fewer points, else the lower level.
                let pick = fits.iter().copied().filter(|s| !(two_handed && (*s == 17 || (*s == 16 && equip != "INVTYPE_2HWEAPON")))).min_by(|a, b| {
                    let pa = worn_points(*a).unwrap_or(f64::MAX);
                    let pb = worn_points(*b).unwrap_or(f64::MAX);
                    pa.total_cmp(&pb).then(level_in(*a).cmp(&level_in(*b)))
                });
                let Some(slot) = pick else { continue };
                let current = level_in(slot);
                // A two-hander takes the place of both hands.
                let both = equip == "INVTYPE_2HWEAPON" && !two_handed;
                let worn_here = if both {
                    worn_stats(slot).zip(worn_stats(17)).map(|(main, off)| {
                        let mut sum = main.clone();
                        for (k, v) in off {
                            *sum.entry(k.clone()).or_insert(0.0) += v;
                        }
                        Cow::Owned(sum)
                    })
                } else {
                    worn_stats(slot).map(Cow::Borrowed)
                };
                let old_points = if both { worn_points(slot).zip(worn_points(17)).map(|(main, off)| main + off) } else { worn_points(slot) };
                let score_gain = match (candidate_score, old_points) {
                    (Some(new), Some(old)) => Some(new - old),
                    _ => None,
                };
                let base = book.name(q.item_id);
                let name = match suffix {
                    Some(sfx) => format!("{base} {sfx}"),
                    None => base,
                };
                let mut deltas: Vec<StatValue> = match worn_here.as_deref() {
                    Some(old) if !stats.is_empty() && !weights.is_empty() => {
                        fit::deltas(&stats, old, &weights, 4).into_iter().map(|(key, value)| StatValue { key, value }).collect()
                    }
                    _ => Vec::new(),
                };
                // The weapon talent's share, said like a stat.
                if let (Some(_), Some(_)) = (candidate_score, &worn_here) {
                    let share = |slot: u8| -> f64 {
                        let sub = c.gear.iter().find(|g| g.slot == slot).and_then(|g| subclass_of(g.item_id));
                        worn_stats(slot).map_or(0.0, |s| talent_bonus(sub, score_of(s).unwrap_or(0.0)))
                    };
                    let old = share(slot) + if both { share(17) } else { 0.0 };
                    let d = talent_bonus(info.subclass_name.as_deref(), score_of(&stats).unwrap_or(0.0)) - old;
                    if d.abs() >= 0.05 {
                        deltas.insert(0, StatValue { key: "WEAPON_TALENT".into(), value: d });
                        deltas.truncate(5);
                    }
                }
                let upgrade = Upgrade {
                    slot,
                    item_id: q.item_id,
                    variant: q.variant.clone(),
                    name,
                    item_level: ilvl,
                    gain: ilvl.saturating_sub(current),
                    required_level: info.required_level,
                    price: q.min_buyout,
                    quality: info.quality.map(|x| x.index()),
                    kind: info.subclass_name.clone(),
                    icon: info.icon.clone(),
                    within_budget: q.min_buyout <= budget,
                    score_gain,
                    stats_source: source.to_string(),
                    stats,
                    deltas,
                    top_pick: false,
                };
                // The best of the whole market for this kind of slot,
                // whatever it costs or whatever is worn.
                if let Some(points) = candidate_score.filter(|p| *p > 0.0) {
                    market.push((fits[0], fits.len(), points, upgrade.clone()));
                }
                match score_gain {
                    Some(g) if g < MIN_GAIN || ilvl + BELOW_WORN < current => continue,
                    None if ilvl <= current => {
                        // Close enough to matter once its stats are known.
                        if q.variant.is_empty() && source.is_empty() && ilvl + BELOW_WORN >= current {
                            wanted.push((ilvl, q.item_id));
                        }
                        continue;
                    }
                    _ => {}
                }
                if q.variant.is_empty() && source.is_empty() {
                    wanted.push((ilvl, q.item_id));
                }
                candidates.push(Candidate { below: current.saturating_sub(ilvl), upgrade });
            }
        }
        // The market's best: per kind of slot the top pieces by points (two
        // where two can be worn).
        market.sort_by(|a, b| a.0.cmp(&b.0).then(b.2.total_cmp(&a.2)).then(a.3.price.cmp(&b.3.price)));
        let mut market_best: Vec<Upgrade> = Vec::new();
        let mut taken: HashMap<u8, usize> = HashMap::new();
        for (group, fit_count, _, u) in market {
            let n = taken.entry(group).or_insert(0);
            if *n < fit_count.min(2) && !market_best.iter().any(|m| m.item_id == u.item_id && m.variant == u.variant) {
                *n += 1;
                market_best.push(u);
            }
        }
        // Per slot: what the budget buys, most points first (pieces without
        // known stats after, by item level), then the best couple above it.
        candidates.sort_by(|a, b| {
            let (x, y) = (&a.upgrade, &b.upgrade);
            x.slot
                .cmp(&y.slot)
                .then(y.within_budget.cmp(&x.within_budget))
                .then(y.score_gain.is_some().cmp(&x.score_gain.is_some()))
                .then(y.score_gain.unwrap_or(0.0).total_cmp(&x.score_gain.unwrap_or(0.0)))
                .then(a.below.cmp(&b.below))
                .then(y.gain.cmp(&x.gain))
                .then(x.price.cmp(&y.price))
        });
        let mut per_slot: HashMap<(u8, bool), usize> = HashMap::new();
        let mut upgrades: Vec<Upgrade> = candidates
            .into_iter()
            .map(|c| c.upgrade)
            .filter(|u| {
                let n = per_slot.entry((u.slot, u.within_budget)).or_insert(0);
                *n += 1;
                *n <= if u.within_budget { PER_SLOT } else { ABOVE_BUDGET }
            })
            .collect();

        // Best buys: the strongest affordable piece of each slot, ranked by
        // points for the gold (a tiny gain is not a pick however cheap).
        let mut best_per_slot: HashMap<u8, usize> = HashMap::new();
        for (i, u) in upgrades.iter().enumerate() {
            if u.within_budget && u.score_gain.is_some_and(|g| g >= 2.0) {
                best_per_slot.entry(u.slot).or_insert(i);
            }
        }
        let mut ranked: Vec<usize> = best_per_slot.into_values().collect();
        let value = |u: &Upgrade| u.score_gain.unwrap_or(0.0) / (u.price as f64 / 10_000.0 + 1.0).sqrt();
        ranked.sort_by(|a, b| value(&upgrades[*b]).total_cmp(&value(&upgrades[*a])));
        ranked.truncate(PICKS);
        for i in &ranked {
            upgrades[*i].top_pick = true;
        }
        let picks: Vec<Upgrade> = ranked.iter().map(|i| upgrades[*i].clone()).collect();

        wanted.sort_by(|a, b| b.0.cmp(&a.0).then(a.1.cmp(&b.1)));
        wanted.dedup_by_key(|w| w.1);
        let mut weight_list: Vec<StatValue> = weights.iter().map(|(k, v)| StatValue { key: k.to_string(), value: *v }).collect();
        weight_list.sort_by(|a, b| b.value.total_cmp(&a.value));

        Ok(Some(CharacterSheet {
            character_id: c.id.clone(),
            name: c.name.clone(),
            class: c.class.clone(),
            race: c.race.clone(),
            level: c.level,
            faction: c.faction.clone(),
            spec,
            unspent_talents: c.unspent_talents,
            talents: c.talents.clone(),
            stats: c.stats.clone(),
            slots,
            average_item_level,
            missing_enchants,
            upgrades,
            budget,
            gear_seen_at: c.observed_at("gear"),
            role: resolved.map(|(r, _)| r.as_str().to_string()),
            role_source: resolved.map(|(_, s)| s.as_str().to_string()),
            weights: weight_list,
            worn_stats_known,
            picks,
            wanted: wanted.into_iter().map(|w| w.1).take(WANTED).collect(),
            build_variant: build.as_ref().and_then(|b| b.variant).map(str::to_string),
            build_weapons: build.as_ref().map(|b| b.weapons.iter().map(|w| w.to_string()).collect()).unwrap_or_default(),
            market_best,
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(class: &str, sub: Option<&str>) -> ItemInfo {
        let mut i = ItemInfo::named(1, "x");
        i.class_name = Some(class.into());
        i.subclass_name = sub.map(str::to_string);
        i
    }

    #[test]
    fn proficiencies() {
        assert!(usable("PRIEST", 30, &item("Armor", Some("Cloth"))));
        assert!(!usable("PRIEST", 30, &item("Armor", Some("Leather"))));
        assert!(!usable("HUNTER", 39, &item("Armor", Some("Mail"))));
        assert!(usable("HUNTER", 40, &item("Armor", Some("Mail"))));
        assert!(!usable("WARRIOR", 39, &item("Armor", Some("Plate"))));
        assert!(usable("PALADIN", 40, &item("Armor", Some("Plate"))));
        assert!(usable("PRIEST", 10, &item("Weapon", Some("Wand"))));
        assert!(!usable("ROGUE", 10, &item("Weapon", Some("Axe (2H)"))));
        assert!(usable("UNKNOWN", 10, &item("Weapon", Some("Axe (2H)"))));
        assert_eq!(class_token(Some("Death Knight")), "DEATHKNIGHT");
        assert_eq!(slots_for("INVTYPE_WEAPON", "ROGUE"), &[16, 17]);
        assert_eq!(slots_for("INVTYPE_WEAPON", "PRIEST"), &[16]);
        assert_eq!(slots_for("INVTYPE_FINGER", "MAGE"), &[11, 12]);
        assert!(slots_for("INVTYPE_BAG", "MAGE").is_empty());
        assert!(slots_for("INVTYPE_BODY", "MAGE").is_empty() && slots_for("INVTYPE_TABARD", "MAGE").is_empty());
        assert_eq!(best_armor("WARRIOR", 39), Some("Mail"));
        assert_eq!(best_armor("WARRIOR", 40), Some("Plate"));
        assert_eq!(best_armor("HUNTER", 20), Some("Leather"));
        assert_eq!(best_armor("PRIEST", 60), Some("Cloth"));
    }
}
