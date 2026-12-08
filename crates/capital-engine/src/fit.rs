//! What a piece of gear is worth to a character: points per stat for the
//! character's role (leveling scales in the spirit of the community ones),
//! the role itself (chosen, from the specialization, or read from the worn
//! gear), and estimates for random suffixes the game has not shown yet.
//!
//! What the points rest on, and how far each part is known:
//! - from the game's own tables (as the open WoWSims Forever simulator
//!   generates them): the rating conversions, the same at every level; 14
//!   attack power to one point of weapon damage per second; two attack
//!   power per Strength for warriors, paladins, shamans and druids, one for
//!   the others;
//! - from Blizzard's class notes: a druid's form deals the equipped
//!   weapon's damage;
//! - estimates: how much a percent of crit, hit or haste is worth against
//!   attack power for each role (no rotation is simulated), and what
//!   Stamina or Armor is worth to a damage dealer;
//! - not valued: procs and use effects (the addon says when a piece has
//!   one), set bonuses, enchantments.
//!
//! Stats are keyed as the client names them (`AGILITY`, `ARMOR`,
//! `DAMAGE_PER_SECOND`…): the addon strips `ITEM_MOD_` and `_SHORT`.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

pub type Stats = BTreeMap<String, f64>;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Role {
    /// Strength melee: warrior, retribution, enhancement.
    Strength,
    /// Agility melee: rogue, feral.
    Agility,
    Ranged,
    Tank,
    Caster,
    Healer,
}

impl Role {
    pub const ALL: [Role; 6] = [Role::Strength, Role::Agility, Role::Ranged, Role::Tank, Role::Caster, Role::Healer];

    pub fn as_str(self) -> &'static str {
        match self {
            Role::Strength => "strength",
            Role::Agility => "agility",
            Role::Ranged => "ranged",
            Role::Tank => "tank",
            Role::Caster => "caster",
            Role::Healer => "healer",
        }
    }

    pub fn parse(s: &str) -> Option<Role> {
        Role::ALL.into_iter().find(|r| r.as_str() == s)
    }
}

/// Where the role came from, for the page to say.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RoleSource {
    Chosen,
    /// The talents taken (the tree with the most points).
    Talents,
    Spec,
    Gear,
    Class,
}

impl RoleSource {
    pub fn as_str(self) -> &'static str {
        match self {
            RoleSource::Chosen => "chosen",
            RoleSource::Talents => "talents",
            RoleSource::Spec => "spec",
            RoleSource::Gear => "gear",
            RoleSource::Class => "class",
        }
    }
}

/// Combat ratings to the percent (Forever's hit, crit, haste and expertise
/// are ratings; hit is one stat for melee, ranged and spells). These are the
/// rows of the game's own CombatRatings table, and on Forever every row is
/// the same: 14 crit rating is 1 % at level 20 as at level 60. (In the
/// later expansions that introduced ratings they were worth more at low
/// levels; scaling them that way here made low-level gear with a rating on
/// it look about twice as good as it is.)
fn rating_per_percent(key: &str) -> Option<f64> {
    Some(match key {
        "HIT_RATING" | "HIT_SPELL_RATING" => 10.0,
        "CRIT_RATING" | "CRIT_SPELL_RATING" => 14.0,
        "HASTE_RATING" | "HASTE_SPELL_RATING" => 10.0,
        "EXPERTISE_RATING" => 10.0,
        "DODGE_RATING" => 12.0,
        "PARRY_RATING" => 15.0,
        "BLOCK_RATING" => 5.0,
        _ => return None,
    })
}

/// Points per unit of each stat for `role`; `class` is the client's token
/// (`DRUID`), for the class's own quirks. Ratings are given per rating
/// point (the table holds them per percent). Stats not listed are worth 0.
/// `level` changes nothing yet: ratings convert the same at every level on
/// Forever (what does change with level, such as the Agility a percent of
/// crit takes, is not modelled).
pub fn weights(role: Role, class: &str, level: u32) -> Vec<(&'static str, f64)> {
    let _ = level;
    // A weapon's damage per second against attack power: attack power adds
    // a fourteenth of itself to the weapon's damage per second, so one
    // point of weapon DPS does what 14 attack power does.
    const DPS_IN_ATTACK_POWER: f64 = 14.0;
    let mut w: Vec<(&'static str, f64)> = match role {
        Role::Strength => vec![
            ("STRENGTH", 1.0),
            ("AGILITY", 0.7),
            ("STAMINA", 0.75),
            ("ATTACK_POWER", 0.5),
            ("CRIT_RATING", 12.0),
            ("HIT_RATING", 12.0),
            ("HASTE_RATING", 10.0),
            ("EXPERTISE_RATING", 8.0),
            ("DAMAGE_PER_SECOND", 0.5 * DPS_IN_ATTACK_POWER),
            ("ARMOR", 0.02),
            ("SPIRIT", 0.1),
            ("HEALTH_REGEN", 0.5),
        ],
        Role::Agility => vec![
            ("AGILITY", 1.0),
            ("STRENGTH", 0.6),
            ("STAMINA", 0.75),
            ("ATTACK_POWER", 0.5),
            ("CRIT_RATING", 12.0),
            ("HIT_RATING", 12.0),
            ("HASTE_RATING", 10.0),
            ("EXPERTISE_RATING", 8.0),
            ("DAMAGE_PER_SECOND", 0.5 * DPS_IN_ATTACK_POWER),
            ("ARMOR", 0.03),
            ("SPIRIT", 0.1),
            ("HEALTH_REGEN", 0.5),
        ],
        Role::Ranged => vec![
            ("AGILITY", 1.0),
            ("STAMINA", 0.65),
            ("INTELLECT", 0.3),
            ("RANGED_ATTACK_POWER", 0.5),
            ("ATTACK_POWER", 0.25),
            ("CRIT_RATING", 12.0),
            ("HIT_RATING", 12.0),
            ("HASTE_RATING", 10.0),
            ("DAMAGE_PER_SECOND", 2.0),
            ("SPIRIT", 0.15),
            ("MANA_REGENERATION", 1.0),
            ("STRENGTH", 0.1),
            ("ARMOR", 0.02),
        ],
        Role::Tank => vec![
            ("STAMINA", 1.2),
            ("ARMOR", 0.1),
            ("DEFENSE_SKILL_RATING", 1.5),
            ("DODGE_RATING", 15.0),
            ("PARRY_RATING", 15.0),
            ("BLOCK_RATING", 8.0),
            ("BLOCK_VALUE", 0.4),
            ("AGILITY", 0.7),
            ("STRENGTH", 0.6),
            ("HIT_RATING", 8.0),
            ("EXPERTISE_RATING", 8.0),
            ("DAMAGE_PER_SECOND", 0.2 * DPS_IN_ATTACK_POWER),
            ("ATTACK_POWER", 0.2),
        ],
        Role::Caster => vec![
            ("INTELLECT", 1.0),
            ("SPELL_POWER", 0.9),
            ("SPELL_DAMAGE_DONE", 0.9),
            ("STAMINA", 0.6),
            ("SPIRIT", 0.5),
            ("HIT_RATING", 10.0),
            ("CRIT_RATING", 10.0),
            ("HASTE_RATING", 9.0),
            ("CRIT_SPELL_RATING", 10.0),
            ("HIT_SPELL_RATING", 10.0),
            ("MANA_REGENERATION", 1.5),
            ("SPELL_HEALING_DONE", 0.1),
            ("ARMOR", 0.01),
        ],
        Role::Healer => vec![
            ("INTELLECT", 1.0),
            ("SPIRIT", 0.7),
            ("SPELL_HEALING_DONE", 0.6),
            ("SPELL_POWER", 0.6),
            ("MANA_REGENERATION", 2.0),
            ("STAMINA", 0.5),
            ("CRIT_RATING", 8.0),
            ("HASTE_RATING", 8.0),
            ("CRIT_SPELL_RATING", 8.0),
            ("ARMOR", 0.01),
        ],
    };
    // Druids in cat and bear form. On Forever the form's damage per second
    // is the equipped weapon's (only the attack speed is the form's), and
    // weapon enchantments and procs work while shapeshifted: the weapon
    // counts as for any other melee class (Blizzard, "Class Deep Dives —
    // Hunter and Druid", 30 September 2026). It did not in the original
    // game, where a feral druid's weapon was only its stats. Strength gives
    // two attack power.
    if class == "DRUID" && matches!(role, Role::Agility | Role::Tank) {
        let attack_power = w.iter().find(|e| e.0 == "ATTACK_POWER").map(|e| e.1).unwrap_or(0.5);
        for e in &mut w {
            if e.0 == "STRENGTH" {
                e.1 = e.1.max(2.0 * attack_power);
            }
        }
        w.push(("FERAL_ATTACK_POWER", attack_power));
    }
    // Ratings: from points per percent to points per rating point.
    for e in &mut w {
        if let Some(per) = rating_per_percent(e.0) {
            e.1 /= per;
        }
    }
    w.retain(|e| e.1 > 0.0);
    w
}

/// Points per unit of `key` (`_value` is kept for callers comparing
/// amounts; every stat is linear now that combat stats are ratings).
pub fn weight_of(weights: &[(&'static str, f64)], key: &str, _value: f64) -> f64 {
    weights.iter().find(|e| e.0 == key).map_or(0.0, |e| e.1)
}

pub fn score(stats: &Stats, weights: &[(&'static str, f64)]) -> f64 {
    stats.iter().map(|(k, v)| weight_of(weights, k, *v) * v).sum()
}

/// What changes from `worn` to `new`, the changes that count most first
/// (stats worth nothing to the role are left out).
pub fn deltas(new: &Stats, worn: &Stats, weights: &[(&'static str, f64)], max: usize) -> Vec<(String, f64)> {
    let mut keys: Vec<&String> = new.keys().chain(worn.keys()).collect();
    keys.sort();
    keys.dedup();
    let mut out: Vec<(String, f64, f64)> = keys
        .into_iter()
        .filter_map(|k| {
            let d = new.get(k).copied().unwrap_or(0.0) - worn.get(k).copied().unwrap_or(0.0);
            let points = weight_of(weights, k, d) * d;
            (d.abs() > 1e-9 && points.abs() > 1e-9).then(|| (k.clone(), d, points))
        })
        .collect();
    out.sort_by(|a, b| b.2.abs().total_cmp(&a.2.abs()));
    out.into_iter().take(max).map(|(k, d, _)| (k, d)).collect()
}

/// The role the specialization (talent tree) name says.
pub fn role_for_spec(spec: &str) -> Option<Role> {
    let s = spec.to_lowercase();
    let any = |words: &[&str]| words.iter().any(|w| s.contains(w));
    Some(if any(&["protection", "guardian"]) {
        Role::Tank
    } else if any(&["holy", "discipline", "restoration"]) {
        Role::Healer
    } else if any(&["shadow", "balance", "elemental", "arcane", "fire", "frost", "affliction", "demonology", "destruction"]) {
        Role::Caster
    } else if any(&["feral", "assassination", "combat", "subtlety"]) {
        Role::Agility
    } else if any(&["beast", "marksman", "survival"]) {
        Role::Ranged
    } else if any(&["arms", "fury", "retribution", "enhancement"]) {
        Role::Strength
    } else {
        return None;
    })
}

/// The usual leveling role of a class with a single obvious one.
pub fn class_role(class: &str) -> Option<Role> {
    Some(match class {
        "WARRIOR" | "PALADIN" | "SHAMAN" => Role::Strength,
        "HUNTER" => Role::Ranged,
        "ROGUE" => Role::Agility,
        "PRIEST" | "MAGE" | "WARLOCK" => Role::Caster,
        _ => return None,
    })
}

/// The role the worn gear leans to (physical or magical, then which).
pub fn role_from_gear<'a>(worn: impl IntoIterator<Item = &'a Stats>, class: &str) -> Option<Role> {
    let mut sum = Stats::new();
    for s in worn {
        for (k, v) in s {
            *sum.entry(k.clone()).or_insert(0.0) += v;
        }
    }
    let get = |k: &str| sum.get(k).copied().unwrap_or(0.0);
    let physical = get("STRENGTH") + get("AGILITY") + get("ATTACK_POWER") / 2.0;
    let healing = get("SPELL_HEALING_DONE");
    let magic = get("INTELLECT") + get("SPIRIT") * 0.6 + get("SPELL_POWER") + get("SPELL_DAMAGE_DONE") + healing;
    if physical + magic < 4.0 {
        return None;
    }
    Some(if magic > physical {
        if healing > get("SPELL_DAMAGE_DONE") + get("SPELL_POWER") || get("SPIRIT") > get("INTELLECT") * 1.2 {
            Role::Healer
        } else {
            Role::Caster
        }
    } else if class == "HUNTER" {
        Role::Ranged
    } else if get("AGILITY") >= get("STRENGTH") {
        Role::Agility
    } else {
        Role::Strength
    })
}

/// The talents of each class by tree (the classic trees), to tell the build
/// from the talents taken when the client does not group them by tree (on
/// Forever's trait system they arrive as one list).
const TALENT_TREES: &[(&str, &str, &[&str])] = &[
    ("DRUID", "Balance", &["Improved Wrath", "Nature's Grasp", "Improved Nature's Grasp", "Improved Entangling Roots", "Improved Moonfire", "Natural Weapons", "Natural Shapeshifter", "Improved Thorns", "Omen of Clarity", "Nature's Reach", "Vengeance", "Improved Starfire", "Nature's Grace", "Moonglow", "Moonfury", "Hurricane", "Moonkin Form"]),
    ("DRUID", "Feral Combat", &["Ferocity", "Feral Aggression", "Feral Instinct", "Brutal Impact", "Thick Hide", "Feline Swiftness", "Feral Charge", "Sharpened Claws", "Improved Shred", "Predatory Strikes", "Blood Frenzy", "Primal Fury", "Savage Fury", "Faerie Fire (Feral)", "Heart of the Wild", "Leader of the Pack"]),
    ("DRUID", "Restoration", &["Improved Mark of the Wild", "Furor", "Improved Healing Touch", "Nature's Focus", "Improved Enrage", "Reflection", "Insect Swarm", "Subtlety", "Tranquil Spirit", "Improved Rejuvenation", "Nature's Swiftness", "Gift of Nature", "Improved Tranquility", "Improved Regrowth", "Swiftmend"]),
    ("WARRIOR", "Arms", &["Improved Heroic Strike", "Deflection", "Improved Rend", "Improved Charge", "Tactical Mastery", "Improved Thunder Clap", "Improved Overpower", "Anger Management", "Deep Wounds", "Two-Handed Weapon Specialization", "Impale", "Axe Specialization", "Sweeping Strikes", "Mace Specialization", "Sword Specialization", "Polearm Specialization", "Improved Hamstring", "Mortal Strike"]),
    ("WARRIOR", "Fury", &["Booming Voice", "Cruelty", "Improved Demoralizing Shout", "Unbridled Wrath", "Improved Cleave", "Piercing Howl", "Blood Craze", "Improved Battle Shout", "Dual Wield Specialization", "Improved Execute", "Enrage", "Improved Slam", "Death Wish", "Improved Intercept", "Improved Berserker Rage", "Flurry", "Bloodthirst"]),
    ("WARRIOR", "Protection", &["Shield Specialization", "Anticipation", "Improved Bloodrage", "Toughness", "Iron Will", "Last Stand", "Improved Shield Block", "Improved Revenge", "Defiance", "Improved Sunder Armor", "Improved Disarm", "Improved Taunt", "Improved Shield Wall", "Concussion Blow", "Improved Shield Bash", "One-Handed Weapon Specialization", "Shield Slam"]),
    ("PALADIN", "Holy", &["Divine Strength", "Divine Intellect", "Spiritual Focus", "Improved Seal of Righteousness", "Healing Light", "Consecration", "Improved Lay on Hands", "Unyielding Faith", "Illumination", "Improved Blessing of Wisdom", "Divine Favor", "Lasting Judgement", "Holy Power", "Holy Shock"]),
    ("PALADIN", "Protection", &["Improved Devotion Aura", "Redoubt", "Precision", "Guardian's Favor", "Toughness", "Blessing of Kings", "Improved Righteous Fury", "Shield Specialization", "Anticipation", "Improved Hammer of Justice", "Improved Concentration Aura", "Blessing of Sanctuary", "Reckoning", "One-Handed Weapon Specialization", "Holy Shield"]),
    ("PALADIN", "Retribution", &["Improved Blessing of Might", "Benediction", "Improved Judgement", "Improved Seal of the Crusader", "Deflection", "Vindication", "Conviction", "Seal of Command", "Pursuit of Justice", "Eye for an Eye", "Improved Retribution Aura", "Two-Handed Weapon Specialization", "Sanctity Aura", "Vengeance", "Repentance"]),
    ("PRIEST", "Discipline", &["Unbreakable Will", "Wand Specialization", "Silent Resolve", "Improved Power Word: Fortitude", "Improved Power Word: Shield", "Martyrdom", "Inner Focus", "Meditation", "Improved Inner Fire", "Mental Agility", "Improved Mana Burn", "Mental Strength", "Divine Spirit", "Force of Will", "Power Infusion"]),
    ("PRIEST", "Holy", &["Healing Focus", "Improved Renew", "Holy Specialization", "Spell Warding", "Divine Fury", "Holy Nova", "Blessed Recovery", "Inspiration", "Holy Reach", "Improved Healing", "Searing Light", "Improved Prayer of Healing", "Spirit of Redemption", "Spiritual Guidance", "Spiritual Healing", "Lightwell"]),
    ("PRIEST", "Shadow", &["Spirit Tap", "Blackout", "Shadow Affinity", "Improved Shadow Word: Pain", "Shadow Focus", "Improved Psychic Scream", "Improved Mind Blast", "Mind Flay", "Improved Fade", "Shadow Reach", "Shadow Weaving", "Silence", "Vampiric Embrace", "Improved Vampiric Embrace", "Darkness", "Shadowform"]),
    ("SHAMAN", "Elemental", &["Convection", "Concussion", "Earth's Grasp", "Elemental Warding", "Call of Flame", "Elemental Focus", "Reverberation", "Call of Thunder", "Improved Fire Totems", "Eye of the Storm", "Elemental Devastation", "Storm Reach", "Elemental Fury", "Lightning Mastery", "Elemental Mastery"]),
    ("SHAMAN", "Enhancement", &["Ancestral Knowledge", "Shield Specialization", "Guardian Totems", "Thundering Strikes", "Improved Ghost Wolf", "Improved Lightning Shield", "Enhancing Totems", "Two-Handed Axes and Maces", "Anticipation", "Flurry", "Toughness", "Improved Weapon Totems", "Elemental Weapons", "Parry", "Weapon Mastery", "Stormstrike"]),
    ("HUNTER", "Beast Mastery", &["Improved Aspect of the Hawk", "Endurance Training", "Improved Eyes of the Beast", "Improved Aspect of the Monkey", "Thick Hide", "Improved Revive Pet", "Pathfinding", "Bestial Swiftness", "Unleashed Fury", "Improved Mend Pet", "Ferocity", "Spirit Bond", "Intimidation", "Bestial Discipline", "Frenzy", "Bestial Wrath"]),
    ("HUNTER", "Marksmanship", &["Improved Concussive Shot", "Efficiency", "Improved Hunter's Mark", "Lethal Shots", "Aimed Shot", "Improved Arcane Shot", "Hawk Eye", "Improved Serpent Sting", "Mortal Shots", "Scatter Shot", "Barrage", "Improved Scorpid Sting", "Ranged Weapon Specialization", "Trueshot Aura"]),
    ("HUNTER", "Survival", &["Monster Slaying", "Humanoid Slaying", "Deflection", "Entrapment", "Savage Strikes", "Improved Wing Clip", "Clever Traps", "Survivalist", "Deterrence", "Trap Mastery", "Surefooted", "Improved Feign Death", "Killer Instinct", "Counterattack", "Lightning Reflexes", "Wyvern Sting"]),
    ("ROGUE", "Assassination", &["Improved Eviscerate", "Remorseless Attacks", "Malice", "Ruthlessness", "Murder", "Improved Slice and Dice", "Relentless Strikes", "Improved Expose Armor", "Lethality", "Vile Poisons", "Improved Poisons", "Cold Blood", "Improved Kidney Shot", "Seal Fate", "Vigor"]),
    ("ROGUE", "Combat", &["Improved Gouge", "Improved Sinister Strike", "Lightning Reflexes", "Improved Backstab", "Deflection", "Precision", "Endurance", "Riposte", "Improved Sprint", "Improved Kick", "Dagger Specialization", "Dual Wield Specialization", "Mace Specialization", "Blade Flurry", "Sword Specialization", "Fist Weapon Specialization", "Weapon Expertise", "Aggression", "Adrenaline Rush"]),
    ("ROGUE", "Subtlety", &["Master of Deception", "Opportunity", "Sleight of Hand", "Elusiveness", "Camouflage", "Initiative", "Ghostly Strike", "Improved Ambush", "Setup", "Improved Sap", "Serrated Blades", "Heightened Senses", "Preparation", "Dirty Deeds", "Hemorrhage", "Deadliness", "Premeditation"]),
    ("MAGE", "Arcane", &["Arcane Subtlety", "Arcane Focus", "Improved Arcane Missiles", "Wand Specialization", "Magic Absorption", "Arcane Concentration", "Magic Attunement", "Improved Arcane Explosion", "Arcane Resilience", "Improved Mana Shield", "Improved Counterspell", "Arcane Meditation", "Presence of Mind", "Arcane Mind", "Arcane Instability", "Arcane Power"]),
    ("MAGE", "Fire", &["Improved Fireball", "Impact", "Ignite", "Flame Throwing", "Improved Fire Blast", "Incinerate", "Improved Flamestrike", "Pyroblast", "Burning Soul", "Improved Scorch", "Improved Fire Ward", "Master of Elements", "Critical Mass", "Blast Wave", "Fire Power", "Combustion"]),
    ("MAGE", "Frost", &["Frost Warding", "Improved Frostbolt", "Elemental Precision", "Ice Shards", "Frostbite", "Improved Frost Nova", "Permafrost", "Piercing Ice", "Cold Snap", "Improved Blizzard", "Arctic Reach", "Frost Channeling", "Shatter", "Ice Block", "Improved Cone of Cold", "Winter's Chill", "Ice Barrier"]),
    ("WARLOCK", "Affliction", &["Suppression", "Improved Corruption", "Improved Curse of Weakness", "Improved Drain Soul", "Improved Life Tap", "Improved Drain Life", "Improved Curse of Agony", "Fel Concentration", "Amplify Curse", "Grim Reach", "Nightfall", "Improved Drain Mana", "Siphon Life", "Curse of Exhaustion", "Improved Curse of Exhaustion", "Shadow Mastery", "Dark Pact"]),
    ("WARLOCK", "Demonology", &["Improved Healthstone", "Improved Imp", "Demonic Embrace", "Improved Health Funnel", "Improved Voidwalker", "Fel Intellect", "Improved Succubus", "Fel Domination", "Fel Stamina", "Master Summoner", "Unholy Power", "Improved Enslave Demon", "Demonic Sacrifice", "Improved Firestone", "Master Demonologist", "Soul Link", "Improved Spellstone"]),
    ("WARLOCK", "Destruction", &["Improved Shadow Bolt", "Cataclysm", "Bane", "Aftermath", "Improved Firebolt", "Improved Lash of Pain", "Devastation", "Shadowburn", "Intensity", "Destructive Reach", "Improved Searing Pain", "Pyroclasm", "Improved Immolate", "Ruin", "Emberstorm", "Conflagrate"]),
    ("SHAMAN", "Restoration", &["Improved Healing Wave", "Tidal Focus", "Improved Reincarnation", "Ancestral Healing", "Totemic Focus", "Nature's Guidance", "Healing Focus", "Totemic Mastery", "Healing Grace", "Restorative Totems", "Tidal Mastery", "Healing Way", "Nature's Swiftness", "Purification", "Mana Tide Totem"]),
];

/// Weapon talents: a weapon of the type a talent improves is worth more
/// (the talent, the weapon types it covers by the catalogue's subclass).
const WEAPON_TALENTS: &[(&str, &[&str])] = &[
    ("Axe Specialization", &["Axe (1H)", "Axe (2H)"]),
    ("Mace Specialization", &["Mace (1H)", "Mace (2H)"]),
    ("Sword Specialization", &["Sword (1H)", "Sword (2H)"]),
    ("Polearm Specialization", &["Polearm"]),
    ("Dagger Specialization", &["Dagger"]),
    ("Fist Weapon Specialization", &["Fist Weapon"]),
    ("Two-Handed Weapon Specialization", &["Axe (2H)", "Mace (2H)", "Sword (2H)", "Polearm", "Staff"]),
    ("Two-Handed Axes and Maces", &["Axe (2H)", "Mace (2H)"]),
    ("One-Handed Weapon Specialization", &["Axe (1H)", "Mace (1H)", "Sword (1H)", "Dagger", "Fist Weapon"]),
];
/// How much more such a weapon is worth.
pub const WEAPON_TALENT_BONUS: f64 = 0.10;

/// Feral talents that only a cat, or only a bear, takes./// Feral talents that only a cat, or only a bear, takes.
const CAT_TALENTS: &[&str] = &["Improved Shred", "Blood Frenzy", "Feline Swiftness"];
const BEAR_TALENTS: &[&str] = &["Thick Hide", "Feral Instinct"];

/// The build the talents taken say: the tree with the most points (named as
/// the client names it, or read from the talents' names), its role, and for
/// a feral druid whether cat or bear.
#[derive(Clone, Debug, PartialEq)]
pub struct Build {
    pub tree: String,
    pub role: Role,
    /// `cat` or `bear` for a feral druid.
    pub variant: Option<&'static str>,
    /// Weapon types the talents taken improve (`Sword (1H)`…).
    pub weapons: Vec<&'static str>,
}

impl Build {
    /// Whether a weapon of `subclass` gets a talent's bonus.
    pub fn favours(&self, subclass: Option<&str>) -> bool {
        subclass.is_some_and(|s| self.weapons.contains(&s))
    }
}

/// Points per tree from the talents' names (`talents`: name and rank).
fn points_by_tree(class: &str, talents: &[(String, u32)]) -> Vec<(&'static str, u32)> {
    let mut out: Vec<(&'static str, u32)> = Vec::new();
    for (c, tree, names) in TALENT_TREES {
        if *c != class {
            continue;
        }
        let p: u32 = talents.iter().filter(|(n, _)| names.iter().any(|x| x.eq_ignore_ascii_case(n.trim()))).map(|(_, r)| *r).sum();
        out.push((tree, p));
    }
    out
}

/// What the talents say. `trees`: (tree name, points, talents taken); the
/// client's names win when there are several trees, else the talents' names
/// tell the tree. Needs 5 points to say anything.
pub fn build_from_talents(class: &str, trees: &[(String, u32, Vec<(String, u32)>)]) -> Option<Build> {
    let all: Vec<(String, u32)> = trees.iter().flat_map(|t| t.2.iter().cloned()).collect();
    // Trees the client named (Forever names its talent groups, even when the
    // points are all in one of them), else the talents' own names.
    let named = trees.iter().filter(|t| t.1 >= 5 && role_for_spec(&t.0).is_some()).max_by_key(|t| t.1);
    let tree: String = match named {
        Some(best) => best.0.clone(),
        None => {
            let by_name = points_by_tree(class, &all);
            let best = by_name.into_iter().filter(|t| t.1 >= 5).max_by_key(|t| t.1)?;
            best.0.to_string()
        }
    };
    let mut role = role_for_spec(&tree)?;
    let mut variant = None;
    if class == "DRUID" && tree.to_lowercase().contains("feral") {
        let count = |names: &[&str]| -> u32 { all.iter().filter(|(n, _)| names.iter().any(|x| x.eq_ignore_ascii_case(n.trim()))).map(|(_, r)| *r).sum() };
        let (cat, bear) = (count(CAT_TALENTS), count(BEAR_TALENTS));
        if bear > cat && cat == 0 {
            role = Role::Tank;
            variant = Some("bear");
        } else {
            role = Role::Agility;
            variant = Some("cat");
        }
    }
    let mut weapons: Vec<&'static str> = Vec::new();
    for (talent, kinds) in WEAPON_TALENTS {
        if all.iter().any(|(n, r)| *r > 0 && n.trim().eq_ignore_ascii_case(talent)) {
            for k in kinds.iter() {
                if !weapons.contains(k) {
                    weapons.push(k);
                }
            }
        }
    }
    Some(Build { tree, role, variant, weapons })
}

/// The stats a random suffix gives: the stats it names, sized from the
/// item's level, slot and quality. An estimate: the exact values come once
/// the game has shown the item (tooltip, auction, bags).
pub fn suffix_estimate(suffix: &str, item_level: u32, equip: &str, quality: Option<u8>) -> Option<Stats> {
    let name = suffix.trim().to_lowercase();
    let name = name.strip_prefix("of the ").or_else(|| name.strip_prefix("of ")).unwrap_or(&name).to_string();
    let parts: &[&str] = match name.as_str() {
        "strength" => &["STRENGTH"],
        "agility" => &["AGILITY"],
        "stamina" => &["STAMINA"],
        "intellect" => &["INTELLECT"],
        "spirit" => &["SPIRIT"],
        "bear" => &["STRENGTH", "STAMINA"],
        "monkey" => &["AGILITY", "STAMINA"],
        "eagle" => &["INTELLECT", "STAMINA"],
        "owl" => &["INTELLECT", "SPIRIT"],
        "whale" => &["STAMINA", "SPIRIT"],
        "gorilla" => &["STRENGTH", "INTELLECT"],
        "falcon" => &["AGILITY", "INTELLECT"],
        "boar" => &["STRENGTH", "SPIRIT"],
        "wolf" => &["AGILITY", "SPIRIT"],
        "tiger" => &["STRENGTH", "AGILITY"],
        _ => return None,
    };
    let slot = match equip {
        "INVTYPE_HEAD" | "INVTYPE_CHEST" | "INVTYPE_ROBE" | "INVTYPE_LEGS" | "INVTYPE_2HWEAPON" => 1.0,
        "INVTYPE_SHOULDER" | "INVTYPE_HAND" | "INVTYPE_WAIST" | "INVTYPE_FEET" => 0.75,
        "INVTYPE_WRIST" | "INVTYPE_NECK" | "INVTYPE_CLOAK" | "INVTYPE_FINGER" | "INVTYPE_SHIELD" | "INVTYPE_HOLDABLE" | "INVTYPE_WEAPONOFFHAND" => 0.55,
        "INVTYPE_WEAPON" | "INVTYPE_WEAPONMAINHAND" => 0.45,
        "INVTYPE_TRINKET" => 0.5,
        "INVTYPE_RANGED" | "INVTYPE_RANGEDRIGHT" | "INVTYPE_THROWN" => 0.35,
        _ => return None,
    };
    let quality = match quality {
        Some(3) => 0.52,
        Some(4) => 0.65,
        _ => 0.42,
    };
    let budget = f64::from(item_level) * quality * slot;
    let each = if parts.len() == 1 { budget * 0.75 } else { budget / parts.len() as f64 };
    let value = each.round().max(1.0);
    Some(parts.iter().map(|k| (k.to_string(), value)).collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn stats(pairs: &[(&str, f64)]) -> Stats {
        pairs.iter().map(|(k, v)| (k.to_string(), *v)).collect()
    }

    #[test]
    fn scores_follow_the_role() {
        let monkey = stats(&[("AGILITY", 7.0), ("STAMINA", 7.0), ("ARMOR", 90.0)]);
        let owl = stats(&[("INTELLECT", 7.0), ("SPIRIT", 7.0), ("ARMOR", 90.0)]);
        let feral = weights(Role::Agility, "DRUID", 60);
        let balance = weights(Role::Caster, "DRUID", 60);
        assert!(score(&monkey, &feral) > score(&owl, &feral));
        assert!(score(&owl, &balance) > score(&monkey, &balance));
        // On Forever a form's damage is the weapon's: it weighs for a feral
        // druid as for a rogue, fourteen attack power to the point.
        let rogue = weights(Role::Agility, "ROGUE", 60);
        assert_eq!(weight_of(&feral, "DAMAGE_PER_SECOND", 10.0), weight_of(&rogue, "DAMAGE_PER_SECOND", 10.0));
        assert_eq!(weight_of(&feral, "DAMAGE_PER_SECOND", 10.0), 14.0 * weight_of(&feral, "ATTACK_POWER", 10.0));
        assert_eq!(weight_of(&feral, "STRENGTH", 10.0), 2.0 * weight_of(&feral, "ATTACK_POWER", 10.0), "two attack power a point");
    }

    /// Seen in game on 2026-12-08: a level-35 feral druid holding a polearm
    /// of 35.6 DPS was told a mace of 30.2 DPS with +34 attack power, +3
    /// Strength and +6 Stamina was 24 points better, because the weapon's
    /// damage was left out as in the original game. Another addon rated the
    /// mace 7 % worse for a cat and 2 % better for a bear.
    #[test]
    fn a_weapon_with_less_damage_is_no_upgrade_for_a_cat() {
        let mace = stats(&[("DAMAGE_PER_SECOND", 30.2), ("ATTACK_POWER", 34.0), ("STRENGTH", 3.0), ("STAMINA", 6.0)]);
        let polearm = stats(&[("DAMAGE_PER_SECOND", 35.6)]);
        let cat = weights(Role::Agility, "DRUID", 35);
        assert!(score(&mace, &cat) < score(&polearm, &cat), "5.4 DPS outweigh 34 attack power: {} vs {}", score(&mace, &cat), score(&polearm, &cat));
        // In attack power alone (no Stamina): 30.2 × 14 + 34 + 3 × 2 against 35.6 × 14, about 7 % less.
        let offence = |s: &Stats| s.iter().filter(|(k, _)| k.as_str() != "STAMINA").map(|(k, v)| v * weight_of(&cat, k, *v)).sum::<f64>();
        let ratio = offence(&mace) / offence(&polearm);
        assert!((ratio - 0.929).abs() < 0.005, "about 7 % worse for a cat: {ratio}");
        // For a bear the Stamina tips it the other way, by little.
        let bear = weights(Role::Tank, "DRUID", 35);
        let gain = score(&mace, &bear) / score(&polearm, &bear) - 1.0;
        assert!(gain > 0.0 && gain < 0.04, "a little better for a bear: {gain}");
        // The same holds for a warrior or a rogue: the weapon's damage leads.
        assert!(score(&mace, &weights(Role::Strength, "WARRIOR", 35)) < score(&polearm, &weights(Role::Strength, "WARRIOR", 35)));
    }

    #[test]
    fn ratings_by_level() {
        let at60 = weights(Role::Strength, "WARRIOR", 60);
        assert!((weight_of(&at60, "CRIT_RATING", 14.0) - 12.0 / 14.0).abs() < 1e-9, "14 crit rating is 1% at 60");
        assert!((weight_of(&at60, "HIT_RATING", 10.0) - 12.0 / 10.0).abs() < 1e-9);
        // The game's rating table has the same row at every level: a rating
        // point is worth at 35 what it is worth at 60. (Seen in game on
        // 2026-12-08: gloves with 14 crit rating were rated about twice
        // their worth for a level-35 character.)
        for level in [10, 20, 35, 38, 59] {
            let w = weights(Role::Strength, "WARRIOR", level);
            for key in ["CRIT_RATING", "HIT_RATING", "HASTE_RATING", "EXPERTISE_RATING"] {
                assert_eq!(weight_of(&w, key, 1.0), weight_of(&at60, key, 1.0), "{key} at {level}");
            }
            assert_eq!(weight_of(&w, "STRENGTH", 1.0), 1.0, "primary stats do not scale either");
        }
        let at35 = weights(Role::Agility, "DRUID", 35);
        assert!((14.0 * weight_of(&at35, "CRIT_RATING", 14.0) - 12.0).abs() < 1e-9, "14 crit rating is one percent of crit, at any level");
        // Ten expertise rating to the percent, as hit.
        assert!((weight_of(&at60, "EXPERTISE_RATING", 1.0) - 8.0 / 10.0).abs() < 1e-9);
        let tank = weights(Role::Tank, "WARRIOR", 30);
        assert!((weight_of(&tank, "DODGE_RATING", 1.0) - 15.0 / 12.0).abs() < 1e-9 && (weight_of(&tank, "PARRY_RATING", 1.0) - 1.0).abs() < 1e-9 && (weight_of(&tank, "BLOCK_RATING", 1.0) - 8.0 / 5.0).abs() < 1e-9);
        // Hit is one stat for spells too.
        assert!(weight_of(&weights(Role::Caster, "MAGE", 60), "HIT_RATING", 1.0) > 0.0);
    }

    #[test]
    fn deltas_put_what_counts_first() {
        let w = weights(Role::Agility, "ROGUE", 60);
        let worn = stats(&[("AGILITY", 3.0), ("INTELLECT", 5.0), ("ARMOR", 80.0)]);
        let new = stats(&[("AGILITY", 9.0), ("STAMINA", 4.0), ("ARMOR", 85.0)]);
        let d = deltas(&new, &worn, &w, 4);
        assert_eq!(d[0], ("AGILITY".to_string(), 6.0));
        assert_eq!(d[1], ("STAMINA".to_string(), 4.0));
        assert!(d.iter().all(|(k, _)| k != "INTELLECT"), "intellect is worth nothing to a rogue: {d:?}");
    }

    #[test]
    fn roles() {
        assert_eq!(role_for_spec("Feral Combat"), Some(Role::Agility));
        assert_eq!(role_for_spec("Protection"), Some(Role::Tank));
        assert_eq!(role_for_spec("Restoration"), Some(Role::Healer));
        assert_eq!(role_for_spec("Beast Mastery"), Some(Role::Ranged));
        assert_eq!(role_for_spec("Something new"), None);
        assert_eq!(class_role("DRUID"), None, "a druid can be anything");
        let worn = [stats(&[("AGILITY", 12.0), ("STAMINA", 9.0)]), stats(&[("STRENGTH", 3.0)])];
        assert_eq!(role_from_gear(worn.iter(), "DRUID"), Some(Role::Agility));
        let worn = [stats(&[("INTELLECT", 10.0), ("SPIRIT", 15.0)])];
        assert_eq!(role_from_gear(worn.iter(), "DRUID"), Some(Role::Healer));
        let worn = [stats(&[("STAMINA", 2.0)])];
        assert_eq!(role_from_gear(worn.iter(), "DRUID"), None, "too little to tell");
    }

    #[test]
    fn builds_from_talent_names() {
        let t = |pairs: &[(&str, u32)]| pairs.iter().map(|(n, r)| (n.to_string(), *r)).collect::<Vec<_>>();
        // Forever: one list of talents, no tree names.
        let cat = vec![("Talents".to_string(), 21, t(&[("Ferocity", 5), ("Feral Aggression", 2), ("Sharpened Claws", 3), ("Improved Shred", 2), ("Predatory Strikes", 3), ("Blood Frenzy", 2), ("Furor", 4)]))];
        let b = build_from_talents("DRUID", &cat).unwrap();
        assert_eq!((b.tree.as_str(), b.role, b.variant), ("Feral Combat", Role::Agility, Some("cat")));
        let bear = vec![("Talents".to_string(), 16, t(&[("Ferocity", 5), ("Thick Hide", 5), ("Feral Instinct", 3), ("Sharpened Claws", 3)]))];
        let b = build_from_talents("DRUID", &bear).unwrap();
        assert_eq!((b.role, b.variant), (Role::Tank, Some("bear")));
        let moonkin = vec![("Talents".to_string(), 12, t(&[("Improved Wrath", 5), ("Nature's Grasp", 1), ("Improved Moonfire", 5), ("Omen of Clarity", 1)]))];
        assert_eq!(build_from_talents("DRUID", &moonkin).unwrap().role, Role::Caster);
        let prot = vec![("Talents".to_string(), 10, t(&[("Shield Specialization", 5), ("Toughness", 5)]))];
        assert_eq!(build_from_talents("PALADIN", &prot).unwrap().role, Role::Tank, "the class's own tree, not the warrior's");
        // The client's tree names, when it gives several trees.
        let named = vec![("Discipline".to_string(), 5, t(&[])), ("Holy".to_string(), 21, t(&[])), ("Shadow".to_string(), 0, t(&[]))];
        assert_eq!(build_from_talents("PRIEST", &named).unwrap().role, Role::Healer);
        // Forever: the named group even when it is the only one with points.
        let only = vec![("Feral Combat".to_string(), 12, t(&[("Some New Talent", 5), ("Another", 7)]))];
        let b = build_from_talents("DRUID", &only).unwrap();
        assert_eq!((b.tree.as_str(), b.role, b.variant), ("Feral Combat", Role::Agility, Some("cat")));
        assert!(build_from_talents("DRUID", &[("Talents".to_string(), 3, t(&[("Ferocity", 3)]))]).is_none(), "too few points");
        // Every class: a combat rogue with swords.
        let rogue = vec![("Talents".to_string(), 20, t(&[("Improved Sinister Strike", 2), ("Precision", 5), ("Dual Wield Specialization", 5), ("Sword Specialization", 5), ("Malice", 3)]))];
        let b = build_from_talents("ROGUE", &rogue).unwrap();
        assert_eq!((b.tree.as_str(), b.role), ("Combat", Role::Agility));
        assert!(b.favours(Some("Sword (1H)")) && !b.favours(Some("Dagger")));
        let lock = vec![("Talents".to_string(), 15, t(&[("Improved Shadow Bolt", 5), ("Cataclysm", 5), ("Bane", 5)]))];
        assert_eq!(build_from_talents("WARLOCK", &lock).unwrap().tree, "Destruction");
        let arms = vec![("Talents".to_string(), 13, t(&[("Deflection", 5), ("Tactical Mastery", 5), ("Two-Handed Weapon Specialization", 3)]))];
        let b = build_from_talents("WARRIOR", &arms).unwrap();
        assert!(b.favours(Some("Polearm")) && !b.favours(Some("Sword (1H)")));
    }

    #[test]
    fn suffix_estimates() {
        let s = suffix_estimate("of the Monkey", 42, "INVTYPE_SHOULDER", Some(2)).unwrap();
        assert_eq!(s.len(), 2);
        assert_eq!(s["AGILITY"], s["STAMINA"]);
        assert!((5.0..=9.0).contains(&s["AGILITY"]), "{s:?}");
        let single = suffix_estimate("of Agility", 42, "INVTYPE_SHOULDER", Some(2)).unwrap();
        assert!(single["AGILITY"] > s["AGILITY"]);
        assert!(suffix_estimate("of the Sorcerer", 42, "INVTYPE_SHOULDER", Some(2)).is_none(), "unknown mixes are not guessed");
    }
}
