//! The world catalogue: where everything is in World of Warcraft: Forever,
//! from Efficient Games' EG Link data set (CC BY 4.0,
//! [`capital_sources::eglink`]).
//!
//! * **Download** ([`Engine::refresh_world`]): the index at most once a day;
//!   then each file of [`eglink::DATASETS`] of every Forever build that is
//!   not kept yet or whose record count or last day collected changed, one
//!   at a time. What is kept of each file is trimmed to what the app uses
//!   (`world_file`).
//! * **Merge** ([`merge`]): the builds newest first. A merchant's place and
//!   each of its offers come from the newest build that has them (an offer
//!   carries its build: [`capital_core::merchant::holds`] drops one of an
//!   older build where a newer one is known, as for the merchants the
//!   player saw). A source of loot is a creature's corpse, a creature
//!   skinned or mined, a node or chest with the spell that opens it, a
//!   fishing spot or a container: its counts are summed across builds and
//!   across its `|quest` and `|group` keys (keys of a Legacy talent that
//!   changes the yields are left out); a quest item is counted over the
//!   windows of the quest keys alone and stays marked. The share of corpses
//!   with loot counts the corpses looked at solo (a group key overcounts
//!   empty ones). Names are the English ones of `creature_details.enUS` and
//!   `object_details.enUS`, the newest build first.
//! * **Views**: [`Engine::where_to_find`] (an item's merchants, drops and
//!   recipes), [`Engine::farm_index`] (where a character's level and
//!   gathering skills make the most a kill at a house's prices, and the
//!   gold an hour its own measured pace makes there, with its sessions), and the
//!   catalogue's merchants joined to the bargains' merchant resales
//!   ([`catalogue_offers`]). Every view carries the credit line.
//!
//! The data is third-party reference data, not Blizzard's: the latest
//! merge is kept and replaced whole at each download.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::Serialize;

use capital_core::character::Character;
use capital_core::item::{clean_text, Binding, MAX_NAME};
use capital_core::market::MarketKey;
use capital_core::merchant::{compare_builds, SeenOffer};
use capital_core::world::{
    drop_chance, farm_value, gathering_of_spell, level_averages, level_band, level_fits, node_skill, order_spots, out_of_the_way, skinning_skill, their_land, zone_floor, zone_in_reach, NEW_GATHERER_SKILL, CatalogueCreature, CatalogueDrop, CatalogueMerchant,
    CatalogueOffer, CatalogueSource, CatalogueTrainer, CatalogueTraining, FarmItem, FarmValue, WorldCatalogue, MIN_FARM_WINDOWS, SURE_HERE, SURE_TYPICAL, SURE_YOURS, TYPICAL_CASTS, TYPICAL_HIGH, TYPICAL_KILLS, TYPICAL_LOW, TYPICAL_OPENINGS,
};
use capital_core::session::{self as session, FarmSession, SourceKey};
use capital_core::{ItemId, Timestamp, DAY};
use capital_sources::eglink::{self, CreatureDetailsFile, CreaturesFile, LootFile, NpcsFile, ObjectDetailsFile, TrainersFile, VendorsFile};
use capital_store::{FetchLog, Store, WorldFile};

use crate::analysis::{book_for, coins, tr};
use crate::i18n::trf;
use crate::{Engine, Result, Settings};

/// The fetch log's names of the download.
const LOG_SOURCE: &str = "eglink";
const LOG_KEY: &str = "world";
/// The newest build merged and the newest day collected (settings).
pub const BUILD_KEY: &str = "world.build";
pub const AT_KEY: &str = "world.at";
/// Places to farm listed.
pub const FARM_TOP: usize = 20;
/// Positions kept of a source.
const MAX_POSITIONS: usize = 300;
/// The most files, and bytes of them, one download brings (the first held
/// 119 files): whoever writes the index does not fill the player's disk.
/// The rest is asked at the next.
const FILES_A_DAY: usize = 1_000;
const BYTES_A_DAY: usize = 512 * 1024 * 1024;

/// The credit line, in the user's language.
pub fn credit(settings: &Settings) -> String {
    // The same text as eglink::CREDIT_IT and CREDIT_EN (the tests check it).
    tr(settings, "Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco", "World data: Efficient Games (CC BY 4.0), selected and merged across game builds")
}

// ---------------------------------------------------------------- merge

/// A loot key as the data set writes it: the source (`npc:30`,
/// `object:1617`, `fishing:1429`, `item:5523`), its spell, and whether it
/// is a quest, group or talent variant.
struct LootKey {
    kind: String,
    id: u32,
    spell: Option<u32>,
    quest: bool,
    group: bool,
    talent: bool,
}

fn loot_key(key: &str) -> Option<LootKey> {
    let mut parts = key.split('|');
    let (kind, id) = parts.next()?.split_once(':')?;
    if !matches!(kind, "npc" | "object" | "fishing" | "item") {
        return None;
    }
    let id: u32 = id.parse().ok().filter(|i| *i > 0)?;
    let mut k = LootKey { kind: kind.to_string(), id, spell: None, quest: false, group: false, talent: false };
    for p in parts {
        match p.split_once(':') {
            Some(("spell", s)) => k.spell = s.parse().ok(),
            Some(_) => k.talent = true,
            None if p == "quest" => k.quest = true,
            None if p == "group" => k.group = true,
            None => k.talent = true,
        }
    }
    Some(k)
}

impl LootKey {
    fn canonical(&self) -> String {
        match self.spell {
            Some(s) => format!("{}:{}|spell:{s}", self.kind, self.id),
            None => format!("{}:{}", self.kind, self.id),
        }
    }
}

#[derive(Default)]
struct SourceAcc {
    source: CatalogueSource,
    quest_windows: u64,
    seen: HashSet<(u32, i64, i64)>,
    items: BTreeMap<ItemId, (u64, u64, bool)>,
}

fn classification_of(words: &[String]) -> Option<u32> {
    words.iter().filter_map(|w| match w.to_ascii_lowercase().as_str() {
        "normal" => Some(0),
        "elite" => Some(1),
        "rareelite" => Some(2),
        "worldboss" => Some(3),
        "rare" => Some(4),
        "trivial" => Some(5),
        "minus" => Some(6),
        _ => None,
    }).max_by_key(|c| match c {
        0 | 5 | 6 => 0,
        _ => 1,
    })
}

fn side_of(side: &Option<String>) -> Option<String> {
    match side.as_deref().map(str::to_ascii_lowercase).as_deref() {
        Some("alliance") => Some("alliance".into()),
        Some("horde") => Some("horde".into()),
        _ => None,
    }
}

fn costs_of(costs: &eglink::Costs) -> Vec<(u8, i64)> {
    let mut out: Vec<(u8, i64)> = costs.iter().filter_map(|(k, v)| Some((k.parse::<u8>().ok().filter(|s| (1..=8).contains(s))?, *v))).filter(|(_, v)| *v > 0).collect();
    out.sort_unstable();
    out
}

/// Merges what was kept of every build's files (`(build, dataset, body)`)
/// into the catalogue, and the newest build among them.
pub fn merge(files: &[(String, String, String)]) -> (WorldCatalogue, Option<String>) {
    let mut builds: Vec<&str> = files.iter().map(|(b, _, _)| b.as_str()).collect();
    builds.sort_by(|a, b| compare_builds(b, a));
    builds.dedup();
    let body = |build: &str, dataset: &str| files.iter().find(|(b, d, _)| b == build && d == dataset).map(|(_, _, t)| t.as_str());
    let read = |build: &str, dataset: &str| body(build, dataset);

    // Names, kinds and sides: the newest build that says.
    let mut creature_names: HashMap<u32, String> = HashMap::new();
    let mut creature_class: HashMap<u32, u32> = HashMap::new();
    let mut object_names: HashMap<u32, String> = HashMap::new();
    let mut sides: HashMap<u32, Option<String>> = HashMap::new();
    let mut levels: HashMap<u32, (u32, u32)> = HashMap::new();
    let mut seen_class: HashMap<u32, u32> = HashMap::new();
    for b in &builds {
        if let Some(f) = read(b, "creature_details.enUS").and_then(eglink::parse_kept::<CreatureDetailsFile>) {
            for (id, d) in f.creatures {
                let Ok(id) = id.parse::<u32>() else { continue };
                if let Some(n) = d.name.map(|n| clean_text(&n, MAX_NAME)).filter(|n| !n.trim().is_empty()) {
                    creature_names.entry(id).or_insert(n);
                }
                if let Some(c) = d.classification {
                    creature_class.entry(id).or_insert(c);
                }
            }
        }
        if let Some(f) = read(b, "object_details.enUS").and_then(eglink::parse_kept::<ObjectDetailsFile>) {
            for (id, d) in f.objects {
                if let (Ok(id), Some(n)) = (id.parse::<u32>(), d.name.map(|n| clean_text(&n, MAX_NAME)).filter(|n| !n.trim().is_empty())) {
                    object_names.entry(id).or_insert(n);
                }
            }
        }
        if let Some(f) = read(b, "npcs").and_then(eglink::parse_kept::<NpcsFile>) {
            for (id, n) in f.npcs {
                if let Ok(id) = id.parse::<u32>() {
                    sides.entry(id).or_insert_with(|| side_of(&n.side));
                }
            }
        }
        if let Some(f) = read(b, "creatures").and_then(eglink::parse_kept::<CreaturesFile>) {
            for (id, c) in f.creatures {
                let Ok(id) = id.parse::<u32>() else { continue };
                for l in c.levels.keys().filter_map(|l| l.parse::<u32>().ok()).filter(|l| (1..=100).contains(l)) {
                    let e = levels.entry(id).or_insert((l, l));
                    e.0 = e.0.min(l);
                    e.1 = e.1.max(l);
                }
                if let Some(c) = classification_of(&c.classifications) {
                    seen_class.entry(id).or_insert(c);
                }
            }
        }
    }
    let name_of = |id: u32| creature_names.get(&id).cloned();

    // Merchants and their offers.
    let mut merchants: BTreeMap<u32, CatalogueMerchant> = BTreeMap::new();
    let mut offers: BTreeMap<(u32, ItemId), CatalogueOffer> = BTreeMap::new();
    for b in &builds {
        let Some(f) = read(b, "vendors").and_then(eglink::parse_kept::<VendorsFile>) else { continue };
        for (id, v) in f.vendors {
            let Ok(npc) = id.parse::<u32>() else { continue };
            let spot = v.positions.iter().find_map(|p| p.spot());
            let m = merchants.entry(npc).or_insert_with(|| CatalogueMerchant {
                npc_id: npc,
                name: name_of(npc).unwrap_or_else(|| format!("NPC {npc}")),
                side: sides.get(&npc).cloned().flatten(),
                repairs: v.repairs,
                build: b.to_string(),
                ..Default::default()
            });
            if m.map_id.is_none() {
                if let Some((map, x, y)) = spot {
                    (m.map_id, m.x, m.y) = (Some(map), Some(x), Some(y));
                }
            }
            for e in v.entries.values() {
                let Some(item) = e.item_id.filter(|i| *i > 0) else { continue };
                let costs = costs_of(&e.costs);
                if costs.is_empty() || offers.contains_key(&(npc, item)) {
                    continue;
                }
                offers.insert((npc, item), CatalogueOffer { npc_id: npc, item_id: item, costs, stack: e.stack.unwrap_or(1).max(1), stock: e.stock_max.filter(|s| *s > 0), build: b.to_string() });
            }
        }
    }

    // Trainers and what they teach.
    let mut trainers: BTreeMap<u32, CatalogueTrainer> = BTreeMap::new();
    let mut trainings: BTreeMap<(u32, u32), CatalogueTraining> = BTreeMap::new();
    for b in &builds {
        let Some(f) = read(b, "trainers").and_then(eglink::parse_kept::<TrainersFile>) else { continue };
        for (id, t) in f.trainers {
            let Ok(npc) = id.parse::<u32>() else { continue };
            let spot = t.positions.iter().find_map(|p| p.spot());
            let tr = trainers.entry(npc).or_insert_with(|| CatalogueTrainer {
                npc_id: npc,
                name: name_of(npc).unwrap_or_else(|| format!("NPC {npc}")),
                side: sides.get(&npc).cloned().flatten(),
                kind: t.trainer_type,
                build: b.to_string(),
                ..Default::default()
            });
            if tr.map_id.is_none() {
                if let Some((map, x, y)) = spot {
                    (tr.map_id, tr.x, tr.y) = (Some(map), Some(x), Some(y));
                }
            }
            for s in t.services.values() {
                let Some(spell) = s.spell_id.filter(|s| *s > 0) else { continue };
                let probe = CatalogueOffer { costs: costs_of(&s.costs), ..Default::default() };
                trainings.entry((npc, spell)).or_insert(CatalogueTraining {
                    npc_id: npc,
                    spell_id: spell,
                    level: s.level.filter(|l| *l > 0),
                    skill: s.skill_rank.filter(|r| *r > 0),
                    cost: probe.price_at(None).map(|(_, c)| c),
                });
            }
        }
    }

    // Sources of loot.
    let mut sources: BTreeMap<String, SourceAcc> = BTreeMap::new();
    for b in &builds {
        let Some(f) = read(b, "loot").and_then(eglink::parse_kept::<LootFile>) else { continue };
        for (key, s) in &f.sources {
            let Some(k) = loot_key(key).filter(|k| !k.talent) else { continue };
            let canonical = k.canonical();
            let acc = sources.entry(canonical.clone()).or_insert_with(|| SourceAcc {
                source: CatalogueSource { key: canonical, kind: k.kind.clone(), id: k.id, spell: k.spell, build: b.to_string(), ..Default::default() },
                ..Default::default()
            });
            acc.source.windows += s.windows;
            if k.quest {
                acc.quest_windows += s.windows;
            }
            acc.source.coins += s.coins;
            acc.source.copper += s.copper;
            acc.source.copper_windows += s.copper_windows;
            for p in &s.positions {
                if acc.source.positions.len() >= MAX_POSITIONS {
                    break;
                }
                if let Some((m, x, y)) = p.spot() {
                    if acc.seen.insert((m, (x * 10.0).round() as i64, (y * 10.0).round() as i64)) {
                        acc.source.positions.push((m, x, y));
                    }
                }
            }
            for (item, it) in &s.items {
                let Ok(item) = item.parse::<ItemId>() else { continue };
                let e = acc.items.entry(item).or_insert((0, 0, false));
                e.0 += it.drops;
                e.1 += it.quantity;
                e.2 |= it.quest;
            }
        }
        for (key, kills) in &f.kills {
            let Some(k) = loot_key(key).filter(|k| !k.talent && k.kind == "npc" && k.spell.is_none()) else { continue };
            let Some(acc) = sources.get_mut(&k.canonical()) else { continue };
            for l in kills.levels.keys().filter_map(|l| l.parse::<u32>().ok()).filter(|l| (1..=100).contains(l)) {
                acc.source.level_min = Some(acc.source.level_min.map_or(l, |m| m.min(l)));
                acc.source.level_max = Some(acc.source.level_max.map_or(l, |m| m.max(l)));
            }
            if !k.group {
                acc.source.looked += kills.deaths.saturating_sub(kills.unknown);
                acc.source.empty += kills.empty;
            }
        }
    }
    let mut out = WorldCatalogue::default();
    let mut npcs: HashSet<u32> = HashSet::new();
    let mut objects: HashSet<u32> = HashSet::new();
    for (key, acc) in sources {
        if acc.source.windows == 0 || acc.items.is_empty() && acc.source.coins == 0 {
            continue;
        }
        match acc.source.kind.as_str() {
            "npc" => {
                npcs.insert(acc.source.id);
            }
            "object" => {
                objects.insert(acc.source.id);
            }
            _ => {}
        }
        for (item, (drops, quantity, quest)) in &acc.items {
            let windows = if *quest && acc.quest_windows > 0 { acc.quest_windows } else { acc.source.windows };
            out.drops.push(CatalogueDrop { source: key.clone(), item_id: *item, drops: *drops, quantity: *quantity, windows, quest: *quest });
        }
        out.sources.push(acc.source);
    }
    for npc in npcs {
        let (lo, hi) = match levels.get(&npc) {
            Some((lo, hi)) => (Some(*lo), Some(*hi)),
            None => out.sources.iter().find(|s| s.kind == "npc" && s.id == npc && s.spell.is_none()).map(|s| (s.level_min, s.level_max)).unwrap_or((None, None)),
        };
        out.creatures.push(CatalogueCreature {
            npc_id: npc,
            name: name_of(npc).unwrap_or_else(|| format!("NPC {npc}")),
            level_min: lo,
            level_max: hi,
            classification: creature_class.get(&npc).or(seen_class.get(&npc)).copied(),
        });
    }
    out.creatures.sort_by_key(|c| c.npc_id);
    let mut objects: Vec<u32> = objects.into_iter().collect();
    objects.sort_unstable();
    out.objects = objects.into_iter().filter_map(|o| Some((o, object_names.get(&o)?.clone()))).collect();
    out.merchants = merchants.into_values().collect();
    out.offers = offers.into_values().collect();
    out.trainers = trainers.into_values().collect();
    out.trainings = trainings.into_values().collect();
    (out, builds.first().map(|b| b.to_string()))
}

// -------------------------------------------------------------- download

/// The state of the world catalogue, for Settings and the addon's data.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct WorldStatus {
    /// The newest build merged, and the newest day collected.
    pub build: Option<String>,
    pub at: Option<String>,
    pub files: u32,
    /// Bytes kept of the files (trimmed).
    pub bytes: i64,
    pub merchants: u32,
    pub offers: u32,
    pub sources: u32,
    pub drops: u32,
    pub creatures: u32,
    pub trainers: u32,
    pub last_success: Option<Timestamp>,
    pub last_error: Option<String>,
    pub credit: String,
}

impl Engine {
    /// Downloads the world catalogue: the index at most once a day (unless
    /// `force`), then every file not kept yet or whose count or day
    /// changed, one at a time; merges again when one changed. Returns the
    /// files downloaded. A file that fails stops the download (those before
    /// it are kept; the rest is asked again next time).
    pub fn refresh_world(&self, now: Timestamp, force: bool) -> Result<u32> {
        let log = self.db().fetch_log(LOG_SOURCE, LOG_KEY)?;
        if !force && log.last_success.is_some_and(|t| now - t < DAY && now >= t) {
            return Ok(0);
        }
        let fail = |e: crate::EngineError| -> Result<u32> {
            self.db().put_fetch_log(LOG_SOURCE, LOG_KEY, &FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log.clone() })?;
            Err(e)
        };
        let index = match eglink::fetch_index(self.http.as_ref()) {
            Ok(i) => i,
            Err(e) => return fail(e.into()),
        };
        let kept: HashMap<(String, String), WorldFile> = self.db().world_files()?.into_iter().map(|f| ((f.build.clone(), f.dataset.clone()), f)).collect();
        let mut wanted: Vec<&eglink::IndexFile> = index
            .iter()
            .filter(|f| kept.get(&(f.build.clone(), f.dataset.clone())).map_or(true, |k| k.records != f.records as i64 || k.collected != f.collected))
            .collect();
        wanted.sort_by(|a, b| compare_builds(&b.build, &a.build).then(a.dataset.cmp(&b.dataset)));
        let (mut fetched, mut bytes) = (0u32, 0usize);
        for f in wanted.into_iter().take(FILES_A_DAY) {
            if bytes >= BYTES_A_DAY {
                break;
            }
            let body = eglink::fetch_file(self.http.as_ref(), &f.build, &f.dataset).and_then(|b| eglink::trimmed(&b, &f.dataset));
            let body = match body {
                Ok(b) => b,
                Err(e) => {
                    if fetched > 0 {
                        let _ = self.merge_world();
                    }
                    return fail(e.into());
                }
            };
            let row = WorldFile { build: f.build.clone(), dataset: f.dataset.clone(), records: f.records as i64, collected: f.collected.clone(), fetched_at: now, bytes: body.len() as i64 };
            self.db().put_world_file(&row, &body)?;
            bytes += body.len();
            fetched += 1;
        }
        let empty = self.db().world_counts()?.get("world_source").copied().unwrap_or(0) == 0;
        if fetched > 0 || empty {
            self.merge_world()?;
        }
        self.db().put_fetch_log(LOG_SOURCE, LOG_KEY, &FetchLog { last_attempt: Some(now), last_success: Some(now), ..Default::default() })?;
        Ok(fetched)
    }

    /// Merges the files kept and replaces the catalogue.
    fn merge_world(&self) -> Result<()> {
        let bodies = self.db().world_file_bodies()?;
        let (catalogue, newest) = merge(&bodies);
        let at = self.db().world_files()?.into_iter().filter_map(|f| f.collected).max();
        let mut db = self.db();
        db.replace_world(&catalogue)?;
        if let Some(b) = newest {
            db.set_setting(BUILD_KEY, &b)?;
        }
        if let Some(a) = at {
            db.set_setting(AT_KEY, &a)?;
        }
        Ok(())
    }

    /// What the world catalogue holds and when it was last downloaded.
    pub fn world_status(&self) -> Result<WorldStatus> {
        let settings = self.settings()?;
        let db = self.db();
        let counts = db.world_counts()?;
        let n = |t: &str| counts.get(t).copied().unwrap_or(0).max(0) as u32;
        let log = db.fetch_log(LOG_SOURCE, LOG_KEY)?;
        Ok(WorldStatus {
            build: db.setting(BUILD_KEY)?,
            at: db.setting(AT_KEY)?,
            files: n("world_file"),
            bytes: db.world_files()?.iter().map(|f| f.bytes).sum(),
            merchants: n("world_merchant"),
            offers: n("world_offer"),
            sources: n("world_source"),
            drops: n("world_drop"),
            creatures: n("world_creature"),
            trainers: n("world_trainer"),
            last_success: log.last_success,
            last_error: log.last_error,
            credit: credit(&settings),
        })
    }

    /// The names of the game's maps: the game's own (the player's language,
    /// as the addon noted them), else the Atlas's English ones.
    /// (Key 0, no map of the game, holds the language for the names of
    /// maps not known: [`zone_name`].)
    pub(crate) fn zone_names(&self) -> Result<HashMap<u32, String>> {
        let mut out = crate::atlas::english_names();
        for a in self.db().map_art_all()? {
            if !a.name.trim().is_empty() && a.map_id > 0 {
                out.insert(a.map_id, a.name);
            }
        }
        out.insert(0, self.settings()?.language);
        Ok(out)
    }
}

// ----------------------------------------------------------------- views

/// A place on a map, as the views give it.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct WorldPlace {
    pub map_id: Option<u32>,
    pub zone: Option<String>,
    /// Map percentages (0–100).
    pub x: Option<f64>,
    pub y: Option<f64>,
    /// `/way <zone> <x> <y> <name>` for TomTom, when the spot is known.
    pub waypoint: Option<String>,
}

/// A map's name, else «mappa 2521» / «map 2521» (a map neither the Atlas
/// nor the addon has named yet).
pub(crate) fn zone_name(zones: &HashMap<u32, String>, map: u32) -> String {
    zones.get(&map).cloned().unwrap_or_else(|| {
        let it = zones.get(&0).is_some_and(|l| l == "it");
        if it {
            format!("mappa {map}")
        } else {
            format!("map {map}")
        }
    })
}

fn place(zones: &HashMap<u32, String>, map: Option<u32>, x: Option<f64>, y: Option<f64>, name: &str) -> WorldPlace {
    let zone = map.map(|m| zone_name(zones, m));
    let waypoint = match (map, x, y) {
        (Some(m), Some(x), Some(y)) => Some(match zones.get(&m) {
            Some(z) => format!("/way {z} {x:.1} {y:.1} {name}"),
            None => format!("/way {x:.1} {y:.1} {name}"),
        }),
        _ => None,
    };
    WorldPlace { map_id: map, zone, x, y, waypoint }
}

/// A merchant selling an item, from the catalogue or seen by the player.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct WorldMerchantOffer {
    pub npc_id: u32,
    pub name: String,
    pub side: Option<String>,
    pub place: WorldPlace,
    /// One purchase (`stack` units), and a unit (rounded up).
    pub price: i64,
    pub unit_price: i64,
    pub stack: u32,
    /// The standing the price was seen at, in words («Amichevole»…).
    pub standing: Option<String>,
    /// The most a limited stock holds (`None`: unlimited).
    pub stock: Option<u32>,
    pub build: Option<String>,
    /// Seen under an older build than the newest known: the price may have
    /// changed since.
    pub older_build: bool,
    /// `visited` (seen by the player's characters) or `catalogue`.
    pub origin: String,
}

/// A source dropping an item.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct WorldDropInfo {
    pub key: String,
    /// `creature`, `skinning`, `mining`, `herbalism`, `pickpocket`, `object`
    /// (a chest or another object), `fishing`, `container`.
    pub kind: String,
    pub name: String,
    pub place: WorldPlace,
    pub level_min: Option<u32>,
    pub level_max: Option<u32>,
    /// An elite, a rare or a boss.
    pub elite: bool,
    /// Expected units a kill (or opening).
    pub chance: f64,
    /// «34%» or «visto cadere 2 volte su 5».
    pub chance_text: String,
    pub shown: bool,
    pub drops: u64,
    pub windows: u64,
    pub quest: bool,
}

/// A trainer teaching a recipe.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct WorldTrainerInfo {
    pub npc_id: u32,
    pub name: String,
    pub side: Option<String>,
    pub place: WorldPlace,
    pub cost: Option<i64>,
    pub level: Option<u32>,
    pub skill: Option<u32>,
}

/// A recipe making an item, and where it is learned.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct WorldRecipeInfo {
    pub spell_id: u32,
    pub name: String,
    pub profession: String,
    pub skill: Option<u32>,
    pub recipe_item_id: Option<u32>,
    pub recipe_item_name: Option<String>,
    /// Merchants selling the recipe's item.
    pub sold_by: Vec<WorldMerchantOffer>,
    pub trainers: Vec<WorldTrainerInfo>,
}

/// Where an item is found.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct WhereToFind {
    pub item_id: u32,
    pub name: String,
    pub merchants: Vec<WorldMerchantOffer>,
    pub drops: Vec<WorldDropInfo>,
    pub recipes: Vec<WorldRecipeInfo>,
    /// Whether the catalogue has been downloaded.
    pub has_catalogue: bool,
    /// Why nothing is listed, when nothing is.
    pub empty_note: Option<String>,
    pub credit: String,
    pub build: Option<String>,
    pub at: Option<String>,
}

const MERCHANTS_SHOWN: usize = 12;
const DROPS_SHOWN: usize = 15;

fn standing_word(settings: &Settings, s: u8) -> String {
    match s {
        4 => tr(settings, "Neutrale", "Neutral"),
        5 => tr(settings, "Amichevole", "Friendly"),
        6 => tr(settings, "Onorato", "Honored"),
        7 => tr(settings, "Riverito", "Revered"),
        8 => tr(settings, "Osannato", "Exalted"),
        _ => tr(settings, "Ostile", "Hostile"),
    }
}

fn drop_kind(s: &CatalogueSource) -> &'static str {
    match (s.kind.as_str(), s.spell) {
        ("npc", None) => "creature",
        ("npc", Some(921)) => "pickpocket",
        ("npc", Some(sp)) | ("object", Some(sp)) if gathering_of_spell(sp).is_some() => gathering_of_spell(sp).unwrap_or("object"),
        ("npc", Some(_)) => "creature",
        ("fishing", _) => "fishing",
        ("item", _) => "container",
        _ => "object",
    }
}

fn source_name(s: &CatalogueSource, creatures: &HashMap<u32, CatalogueCreature>, objects: &HashMap<u32, String>, items: &dyn Fn(u32) -> String, zones: &HashMap<u32, String>, settings: &Settings) -> String {
    match s.kind.as_str() {
        // (A few creatures have no name in the catalogue, the night elves'
        // first ones above all: a number says nothing.)
        "npc" => {
            let number = format!("NPC {}", s.id);
            creatures.get(&s.id).map(|c| c.name.clone()).filter(|n| *n != number).unwrap_or_else(|| tr(settings, "Creatura senza nome nei dati", "Creature with no name in the data"))
        }
        "object" => objects.get(&s.id).cloned().unwrap_or_else(|| format!("{} {}", tr(settings, "Oggetto", "Object"), s.id)),
        "fishing" => format!("{}: {}", tr(settings, "Pesca", "Fishing"), zone_name(zones, s.id)),
        _ => items(s.id),
    }
}

/// The catalogue's offers as offers seen ([`SeenOffer`], each with its
/// build, by no character), at the price of a standing the player is known
/// to have else Friendly else Neutral; and the merchants, by id.
pub fn catalogue_offers(db: &Store, item: Option<ItemId>, now: Timestamp) -> Result<(Vec<SeenOffer>, HashMap<u32, CatalogueMerchant>)> {
    let merchants = db.world_merchants()?;
    let offers = db
        .world_offers(item)?
        .into_iter()
        .filter_map(|o| {
            let m = merchants.get(&o.npc_id)?;
            let (_, price) = o.price_at(None)?;
            Some(SeenOffer {
                offer: capital_core::merchant::MerchantOffer {
                    npc_id: o.npc_id,
                    merchant: m.name.clone(),
                    faction: m.side.clone(),
                    item_id: o.item_id,
                    price: Some(price),
                    stack: o.stack.max(1),
                    available: o.stock,
                    favor: None,
                    seen_at: now,
                },
                build: Some(o.build),
                character: None,
            })
        })
        .collect();
    Ok((offers, merchants))
}

/// The lowest level of the creatures (no elite) of each zone the catalogue
/// has places to farm in, for [`capital_core::world::zone_floor`].
fn creature_mins<'a>(sources: impl IntoIterator<Item = &'a CatalogueSource>, creatures: &HashMap<u32, CatalogueCreature>) -> HashMap<u32, Vec<u32>> {
    let mut mins: HashMap<u32, Vec<u32>> = HashMap::new();
    for s in sources {
        if s.windows < MIN_FARM_WINDOWS || drop_kind(s) != "creature" || s.spell.is_some() {
            continue;
        }
        let Some(cr) = creatures.get(&s.id) else { continue };
        if let (Some(lo), Some(m), false) = (cr.level_min.or(s.level_min), main_map(s), cr.tough()) {
            mins.entry(m).or_default().push(lo);
        }
    }
    mins
}

/// The map a source is on most (the one its spot is on).
fn main_map(src: &CatalogueSource) -> Option<u32> {
    let mut by: BTreeMap<u32, usize> = Default::default();
    for (m, _, _) in &src.positions {
        *by.entry(*m).or_default() += 1;
    }
    by.into_iter().max_by(|a, b| a.1.cmp(&b.1).then(b.0.cmp(&a.0))).map(|(m, _)| m)
}

/// The chance as the player reads it, in the app's language: the
/// percentage when the counts allow it, else the counts themselves
/// ([`capital_core::world::chance_text`], which knows two languages).
fn chance_words(settings: &crate::Settings, c: &capital_core::world::DropChance) -> String {
    match c.drops {
        _ if c.shown => capital_core::world::percent_text(c.chance),
        1 => trf(settings, "visto cadere 1 volta su {m}", "seen dropping once in {m}", &[("m", &c.windows)]),
        n => trf(settings, "visto cadere {n} volte su {m}", "seen dropping {n} times in {m}", &[("n", &n), ("m", &c.windows)]),
    }
}

/// The lowest level of each of `maps` ([`capital_core::world::zone_floor`]):
/// the game's, as the addon noted it, else its creatures' in the catalogue.
pub(crate) fn zone_floors(db: &Store, maps: impl IntoIterator<Item = u32>) -> Result<HashMap<u32, Option<u32>>> {
    let mut mins: Option<HashMap<u32, Vec<u32>>> = None;
    let mut out = HashMap::new();
    for m in maps {
        if out.contains_key(&m) {
            continue;
        }
        let game = db.map_art(m)?.and_then(|a| a.levels).filter(|(lo, _)| *lo > 0);
        if game.is_none() && mins.is_none() {
            let sources = db.world_sources(None)?;
            mins = Some(creature_mins(sources.iter().map(|(s, _)| s), &db.world_creatures()?));
        }
        out.insert(m, zone_floor(game, mins.as_ref().and_then(|by| by.get(&m)).map_or(&[][..], |v| v.as_slice())));
    }
    Ok(out)
}

/// Whether a character is sent to zone `map`, whose lowest level is `floor`:
/// not in the other faction's own land, nor in one joined to no other that
/// is not its own, nor where the creatures are red to it (a level not known
/// goes anywhere). The one rule of the places to farm, the merchants to buy
/// from and the other auction house.
pub(crate) fn sent_to(c: &capital_core::character::Character, map: u32, floor: Option<u32>) -> bool {
    !their_land(map, &c.faction) && !out_of_the_way(c.race.as_deref(), map) && (c.level == 0 || zone_in_reach(c.level, floor))
}

/// The offers the bargains' merchant resales read ([`resale_offers`]).
pub(crate) struct ResaleOffers {
    pub offers: Vec<capital_core::merchant::MerchantOffer>,
    /// The (merchant, item) pairs the player's characters saw.
    pub visited: HashSet<(u32, ItemId)>,
    /// The catalogue's merchants, by id.
    pub merchants: HashMap<u32, CatalogueMerchant>,
    /// The merchants each character has met.
    met: HashMap<String, HashSet<u32>>,
    floors: HashMap<u32, Option<u32>>,
}

impl ResaleOffers {
    /// Whether a character can be sent to the merchant: one it has met, one
    /// whose place is not known, or one in a zone it is sent to.
    pub fn reached_by(&self, c: &capital_core::character::Character, npc: u32) -> bool {
        self.met.get(&c.id).is_some_and(|m| m.contains(&npc))
            || self.merchants.get(&npc).and_then(|m| m.map_id).map_or(true, |map| sent_to(c, map, self.floors.get(&map).copied().flatten()))
    }
}

/// The offers the bargains' merchant resales read: those the player's
/// characters saw and the catalogue's, each held by the newest build known
/// (the offers' own, the catalogue's and the client's:
/// [`capital_core::merchant::current_offers`]); where the player saw the
/// merchant's item, the player's price wins.
/// Kept while the database stays as it is, for the minute asked.
pub(crate) fn resale_offers(db: &Store, now: Timestamp) -> Result<std::sync::Arc<ResaleOffers>> {
    db.kept(&format!("resales:{}", now.div_euclid(60)), || new_resale_offers(db, now))
}

fn new_resale_offers(db: &Store, now: Timestamp) -> Result<ResaleOffers> {
    use capital_core::merchant::{current_offers, newest_build};
    let seen = db.seen_merchant_offers()?;
    let mut met: HashMap<String, HashSet<u32>> = HashMap::new();
    for o in &seen {
        if let Some(c) = &o.character {
            met.entry(c.clone()).or_default().insert(o.offer.npc_id);
        }
    }
    let (catalogue, merchants) = catalogue_offers(db, None, now)?;
    let client = db.setting(capital_store::CLIENT_BUILD)?;
    let newest = newest_build(seen.iter().chain(catalogue.iter()).map(|o| o.build.as_deref()).chain(std::iter::once(client.as_deref()))).map(str::to_string);
    let mut offers = current_offers(&seen, newest.as_deref(), None);
    let visited: HashSet<(u32, ItemId)> = offers.iter().map(|o| (o.npc_id, o.item_id)).collect();
    offers.extend(current_offers(&catalogue, newest.as_deref(), None).into_iter().filter(|o| !visited.contains(&(o.npc_id, o.item_id))));
    let floors = zone_floors(db, merchants.values().filter_map(|m| m.map_id))?;
    Ok(ResaleOffers { offers, visited, merchants, met, floors })
}

/// The place of a catalogue merchant in words: «Duskwood 73.7, 48.8».
pub(crate) fn merchant_place(zones: &HashMap<u32, String>, m: &CatalogueMerchant) -> String {
    match (m.map_id, m.x, m.y) {
        (Some(map), Some(x), Some(y)) => format!("{} {x:.1}, {y:.1}", zone_name(zones, map)),
        _ => String::new(),
    }
}

impl Engine {
    /// Where an item is found: the merchants selling it (the catalogue's
    /// and those the player's characters saw, the player's price winning),
    /// cheapest first; what drops it, the likeliest first (quest items
    /// last); the recipes making it, with the merchants selling their
    /// recipe and the trainers teaching them.
    pub fn where_to_find(&self, market: &MarketKey, item: ItemId, _now: Timestamp) -> Result<WhereToFind> {
        let settings = self.settings()?;
        let zones = self.zone_names()?;
        let db = self.db();
        let item_name = |id: u32| db.item(id).ok().flatten().map(|i| i.name).filter(|n| !n.is_empty()).unwrap_or_else(|| format!("#{id}"));
        let has_catalogue = db.world_counts()?.get("world_source").copied().unwrap_or(0) > 0;
        let newest = db.setting(BUILD_KEY)?;
        let client = db.setting(capital_store::CLIENT_BUILD)?;
        let newest_known = capital_core::merchant::newest_build([newest.as_deref(), client.as_deref()]).map(str::to_string);

        let merchants_of = |id: ItemId| -> Result<Vec<WorldMerchantOffer>> {
            let mut out: Vec<WorldMerchantOffer> = Vec::new();
            let mut seen: HashSet<u32> = HashSet::new();
            for o in db.merchant_offers()?.into_iter().filter(|o| o.item_id == id && o.favor.is_none()) {
                let Some(price) = o.price.filter(|p| *p > 0) else { continue };
                seen.insert(o.npc_id);
                let stack = o.stack.max(1);
                out.push(WorldMerchantOffer {
                    npc_id: o.npc_id,
                    name: o.merchant.clone(),
                    side: o.faction.clone(),
                    price,
                    unit_price: (price + i64::from(stack) - 1) / i64::from(stack),
                    stack,
                    stock: o.available,
                    origin: "visited".into(),
                    ..Default::default()
                });
            }
            let world = db.world_merchants()?;
            for o in db.world_offers(Some(id))? {
                let Some(m) = world.get(&o.npc_id) else { continue };
                let Some((standing, price)) = o.price_at(None) else { continue };
                if let Some(v) = out.iter_mut().find(|v| v.npc_id == o.npc_id) {
                    // The player's own price wins; the catalogue says where.
                    v.place = place(&zones, m.map_id, m.x, m.y, &m.name);
                    v.name = m.name.clone();
                    v.side = v.side.clone().or(m.side.clone());
                    continue;
                }
                if !seen.insert(o.npc_id) {
                    continue;
                }
                let stack = o.stack.max(1);
                out.push(WorldMerchantOffer {
                    npc_id: o.npc_id,
                    name: m.name.clone(),
                    side: m.side.clone(),
                    place: place(&zones, m.map_id, m.x, m.y, &m.name),
                    price,
                    unit_price: (price + i64::from(stack) - 1) / i64::from(stack),
                    stack,
                    standing: Some(standing_word(&settings, standing)),
                    stock: o.stock,
                    older_build: newest_known.as_deref().is_some_and(|n| capital_core::merchant::compare_builds(&o.build, n) == std::cmp::Ordering::Less),
                    build: Some(o.build),
                    origin: "catalogue".into(),
                });
            }
            // This house's side first, then the cheapest.
            let side = (market.house != capital_core::market::House::Neutral).then(|| market.house.as_str());
            out.sort_by_key(|m| (side.is_some() && m.side.is_some() && m.side.as_deref() != side, m.older_build, m.unit_price, m.npc_id));
            out.truncate(MERCHANTS_SHOWN);
            Ok(out)
        };
        let merchants = merchants_of(item)?;

        let creatures = db.world_creatures()?;
        let objects = db.world_objects()?;
        let mut drops: Vec<WorldDropInfo> = db
            .world_sources(Some(item))?
            .into_iter()
            .filter_map(|(s, d)| {
                let d = d?;
                let c = drop_chance(d.drops, d.windows, s.looked, s.empty);
                let name = source_name(&s, &creatures, &objects, &item_name, &zones, &settings);
                let spot = s.spot();
                let creature = (s.kind == "npc").then(|| creatures.get(&s.id)).flatten();
                Some(WorldDropInfo {
                    key: s.key.clone(),
                    kind: drop_kind(&s).to_string(),
                    place: place(&zones, spot.map(|p| p.0), spot.map(|p| p.1), spot.map(|p| p.2), &name),
                    name,
                    level_min: creature.and_then(|c| c.level_min).or(s.level_min),
                    level_max: creature.and_then(|c| c.level_max).or(s.level_max),
                    elite: creature.is_some_and(|c| c.tough()),
                    chance: c.chance,
                    chance_text: chance_words(&settings, &c),
                    shown: c.shown,
                    drops: d.drops,
                    windows: d.windows,
                    quest: d.quest,
                })
            })
            .collect();
        drops.sort_by(|a, b| a.quest.cmp(&b.quest).then(b.shown.cmp(&a.shown)).then(b.chance.total_cmp(&a.chance)).then(b.windows.cmp(&a.windows)).then(a.key.cmp(&b.key)));
        drops.truncate(DROPS_SHOWN);
        drop(db);

        let mut recipes = Vec::new();
        let all_recipes = crate::analysis::merged_recipes(&self.db())?;
        let sellers = recipe_sellers(self, market, &zones, &settings, newest_known.as_deref());
        for r in all_recipes.iter().filter(|r| r.product_id == item) {
            let sold_by = match r.recipe_item_id {
                Some(scroll) => sellers(scroll)?,
                None => vec![],
            };
            let trainers = self
                .db()
                .world_trainers_teaching(&[r.spell_id])?
                .into_iter()
                .map(|(t, s)| WorldTrainerInfo { npc_id: t.npc_id, place: place(&zones, t.map_id, t.x, t.y, &t.name), name: t.name, side: t.side, cost: s.cost, level: s.level, skill: s.skill })
                .collect();
            recipes.push(WorldRecipeInfo {
                spell_id: r.spell_id,
                name: r.name.clone(),
                profession: crate::leveling::profession_name(&settings, &r.profession),
                skill: r.skill_required,
                recipe_item_id: r.recipe_item_id,
                recipe_item_name: r.recipe_item_id.map(|i| self.db().item(i).ok().flatten().map(|x| x.name).unwrap_or_else(|| format!("#{i}"))),
                sold_by,
                trainers,
            });
        }
        recipes.sort_by(|a, b| a.skill.unwrap_or(0).cmp(&b.skill.unwrap_or(0)).then(a.name.cmp(&b.name)));
        recipes.truncate(8);

        let name = self.db().item(item)?.map(|i| i.name).filter(|n| !n.is_empty()).unwrap_or_else(|| format!("#{item}"));
        let empty_note = (merchants.is_empty() && drops.is_empty() && recipes.is_empty()).then(|| {
            if has_catalogue {
                tr(
                    &settings,
                    "Il catalogo del mondo non conosce mercanti né bottini con questo oggetto: nessun giocatore l'ha ancora visto in vendita o cadere.",
                    "The world catalogue knows no merchant or loot with this item: no player has seen it sold or dropping yet.",
                )
            } else {
                tr(
                    &settings,
                    "Il catalogo del mondo non è ancora stato scaricato: arriva con il prossimo aggiornamento dei prezzi (serve la connessione).",
                    "The world catalogue has not been downloaded yet: it comes with the next price refresh (it needs the connection).",
                )
            }
        });
        let db = self.db();
        Ok(WhereToFind {
            item_id: item,
            name,
            merchants,
            drops,
            recipes,
            has_catalogue,
            empty_note,
            credit: credit(&settings),
            build: db.setting(BUILD_KEY)?,
            at: db.setting(AT_KEY)?,
        })
    }
}

/// The catalogue's merchants selling a recipe's item, this house's side
/// first, the cheapest first (four at most).
fn recipe_sellers<'a>(e: &'a Engine, market: &'a MarketKey, zones: &'a HashMap<u32, String>, settings: &'a Settings, newest: Option<&'a str>) -> impl Fn(ItemId) -> Result<Vec<WorldMerchantOffer>> + 'a {
    move |id: ItemId| {
        let db = e.db();
        let world = db.world_merchants()?;
        let mut out: Vec<WorldMerchantOffer> = Vec::new();
        for o in db.world_offers(Some(id))? {
            let Some(m) = world.get(&o.npc_id) else { continue };
            let Some((standing, price)) = o.price_at(None) else { continue };
            let stack = o.stack.max(1);
            out.push(WorldMerchantOffer {
                npc_id: o.npc_id,
                name: m.name.clone(),
                side: m.side.clone(),
                place: place(zones, m.map_id, m.x, m.y, &m.name),
                price,
                unit_price: (price + i64::from(stack) - 1) / i64::from(stack),
                stack,
                standing: Some(standing_word(settings, standing)),
                stock: o.stock,
                older_build: newest.is_some_and(|n| capital_core::merchant::compare_builds(&o.build, n) == std::cmp::Ordering::Less),
                build: Some(o.build),
                origin: "catalogue".into(),
            });
        }
        let side = (market.house != capital_core::market::House::Neutral).then(|| market.house.as_str());
        out.sort_by_key(|m| (side.is_some() && m.side.is_some() && m.side.as_deref() != side, m.older_build, m.unit_price, m.npc_id));
        out.truncate(4);
        Ok(out)
    }
}

// ------------------------------------------------------------- farming

/// One item a place to farm gives, as the list shows it.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct FarmLoot {
    pub item_id: u32,
    pub name: String,
    /// Expected units a kill (or opening).
    pub units: f64,
    /// What a unit is worth here (`None`: no price).
    pub unit_value: Option<i64>,
}

/// A place to farm for a character.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct FarmSpot {
    pub key: String,
    /// `creature`, `herbalism`, `mining`, `fishing`.
    pub kind: String,
    pub name: String,
    pub place: WorldPlace,
    /// Positions around the thickest spot, of all the source's.
    pub density: u32,
    pub positions: u32,
    pub level_min: Option<u32>,
    pub level_max: Option<u32>,
    /// A kill's (an opening's) worth while the market takes every unit,
    /// coins included, a creature's own counts weighed with its level's
    /// average ([`capital_core::world::shrunk_worth`]).
    pub per_kill: i64,
    pub coins: i64,
    /// Kills a day before the first item valued at auction is past the
    /// player's share of its sales, and a kill's worth beyond.
    pub cap_kills: Option<u64>,
    pub after_cap: Option<i64>,
    /// Much of the worth rests on items seen only a few times.
    pub rough: bool,
    /// Loot windows the counts come from.
    pub windows: u64,
    pub unpriced: u32,
    /// The corpse is skinned too (its skins counted).
    pub skinning: bool,
    /// «Abilità richiesta non nota» when the skill a node needs is not
    /// known.
    pub skill_note: Option<String>,
    pub top: Vec<FarmLoot>,
    /// The line the list shows: «circa 12s a uccisione (su 140 uccisioni)».
    pub words: String,
    /// The character's own pace here (kills, nodes or catches an active
    /// hour) and the sessions it comes from, once 10 active minutes back
    /// it ([`capital_core::session::pace`]).
    pub pace: Option<f64>,
    pub pace_sessions: u32,
    /// Gold an hour the character measured here: all the loot of its
    /// sessions on this spot over their minutes, at this house's prices
    /// with the market's cap; never without a pace.
    pub per_hour: Option<i64>,
    /// Gold an hour of the spot and where it comes from (`basis`): `here`
    /// (measured on it), `yours` (the character's pace on other spots) or
    /// `typical` (nobody's measure: arithmetic at a kill a minute, from
    /// `low` to `high`; elsewhere both are `hour`).
    pub hour: i64,
    pub low: i64,
    pub high: i64,
    pub basis: String,
    /// The line that says it: «il tuo ritmo: 46 uccisioni l'ora, su 2
    /// sessioni: circa 6g l'ora», «al tuo ritmo in altri posti (…)», «a 60
    /// uccisioni l'ora: circa 1g 20s (da 80s a 1g 80s)».
    pub pace_words: String,
    /// What the loot of the character's sessions here made against what
    /// the catalogue expected of the same kills, at the same prices (with
    /// 3 sessions or more).
    pub ratio: Option<f64>,
    /// A gathering profession the character lacks for it (the goal's
    /// lever; [`Engine::farm_index`] lists none such).
    pub needs: Option<String>,
}

/// A spot the character farmed, wherever it is: its sessions there, all
/// their loot over all their minutes (World.lua `W.Farmed`).
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct FarmedSpot {
    /// The catalogue's key where it knows the source, else the addon's.
    pub key: String,
    /// `creature`, `herbalism`, `mining`, `fishing`, `skinning`.
    pub kind: String,
    pub name: String,
    pub place: WorldPlace,
    pub count: u64,
    pub active_secs: i64,
    pub sessions: u32,
    /// Once ten active minutes back it.
    pub pace: Option<f64>,
    /// What a loot window of its sessions made, weighed with what the
    /// catalogue says of the same kills, and the market's cap on it.
    pub per_kill: i64,
    pub cap_kills: Option<u64>,
    pub after_cap: Option<i64>,
    pub per_hour: Option<i64>,
}

/// One of the character's farming sessions, as «Le tue sessioni» lists it.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct FarmSessionRow {
    pub started_at: i64,
    pub zone: String,
    pub map_id: u32,
    pub minutes: u32,
    pub kills: u64,
    /// Nodes opened and creatures skinned.
    pub gatherings: u64,
    /// Fishing casts.
    pub casts: u64,
    pub coins: i64,
    /// The loot (items and coins) at this house's prices of its day
    /// (today's where that day's are not known), the units past the
    /// market's share a day at the merchant's price.
    pub loot_value: i64,
    /// The repair paid during it or at the next merchant.
    pub repairs: Option<i64>,
    /// The loot less the repair, an active hour.
    pub per_hour: Option<i64>,
    pub xp: i64,
    /// What the loot made against what the catalogue expected of the same
    /// kills and openings, at the same prices (with 3 sessions or more).
    pub ratio: Option<f64>,
    /// `addon`, or `yield` for a session imported from the Yield addon.
    pub origin: String,
    /// Valued at its own day's prices (else today's).
    pub day_prices: bool,
}

/// Where a character makes the most a kill at a house's prices.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct FarmIndex {
    pub character_id: Option<String>,
    pub character: Option<String>,
    pub level: Option<u32>,
    pub spots: Vec<FarmSpot>,
    /// Every spot the character farmed, listed above or not: what the
    /// goal's odds rest on ([`crate::zero`]).
    pub farmed: Vec<FarmedSpot>,
    /// Why the list is empty, when it is.
    pub empty_note: Option<String>,
    /// What the list leaves out and why.
    pub rules: String,
    /// «Ritmo non misurato»: no gold an hour is said without the player's
    /// own pace.
    pub pace: String,
    pub credit: String,
    pub has_catalogue: bool,
    /// Whether the house's prices are known (without them only merchants'
    /// prices count).
    pub priced: bool,
    /// The character's last farming sessions, newest first
    /// ([`FARM_SESSIONS_SHOWN`]), and how many it has.
    pub sessions: Vec<FarmSessionRow>,
    pub session_count: u32,
    /// Places with a measured pace.
    pub measured: u32,
    /// With 3 sessions or more: what their loot made against what the
    /// catalogue expected of the same kills, at the same prices.
    pub evidence: Option<String>,
}

/// Sessions «Le tue sessioni» lists.
pub const FARM_SESSIONS_SHOWN: usize = 10;
/// Sessions of a character the farm index reads (the newest).
const FARM_SESSIONS_READ: usize = 200;

/// The addon's keys of a catalogue source (Sessions.lua): a creature's
/// corpse `c<npc>`, its skinning `s<npc>`, a node `o<object>` (then the
/// herb or vein by the item it gives most of, `h<item>` / `m<item>`, where
/// the client did not name the node), a fishing spot `f<map>`.
fn own_keys(s: &CatalogueSource, main_item: Option<ItemId>) -> Vec<String> {
    match (s.kind.as_str(), s.spell.and_then(gathering_of_spell)) {
        ("npc", None) => vec![format!("c{}", s.id)],
        ("npc", Some("skinning")) => vec![format!("s{}", s.id)],
        ("object", Some(g @ ("herbalism" | "mining"))) => {
            let mut keys = vec![format!("o{}", s.id)];
            if let Some(item) = main_item {
                keys.push(format!("{}{item}", if g == "herbalism" { "h" } else { "m" }));
            }
            keys
        }
        ("fishing", _) => vec![format!("f{}", s.id)],
        _ => Vec::new(),
    }
}

/// The item a source gives most units of.
fn main_item(drops: Option<&Vec<CatalogueDrop>>) -> Option<ItemId> {
    drops?.iter().filter(|d| !d.quest).max_by(|a, b| a.quantity.cmp(&b.quantity).then(b.item_id.cmp(&a.item_id))).map(|d| d.item_id)
}

/// A Yield session that overlaps one of the addon's own of the same
/// character is the same farming: the addon's counts.
fn drop_overlaps(sessions: Vec<(FarmSession, String)>) -> Vec<(FarmSession, String)> {
    let own: Vec<(i64, i64)> = sessions.iter().filter(|(_, o)| o == "addon").map(|(s, _)| (s.started_at, s.ended_at.max(s.started_at))).collect();
    sessions.into_iter().filter(|(s, o)| o == "addon" || !own.iter().any(|(a, b)| s.started_at <= *b && s.ended_at.max(s.started_at) >= *a)).collect()
}

/// The newest [`FARM_SESSIONS_READ`] of a character's farming sessions
/// (oldest first), the addon's and those that do not overlap them.
pub(crate) fn kept_sessions(sessions: Vec<(FarmSession, String)>) -> Vec<(FarmSession, String)> {
    let mut out = drop_overlaps(sessions);
    let excess = out.len().saturating_sub(FARM_SESSIONS_READ);
    out.drain(..excess);
    out
}

/// A character's rank in a gathering profession (`herbalism`, `mining`,
/// `skinning`, `fishing`), by the profession's name in either language.
pub(crate) fn gathering_rank(c: &Character, slug: &str) -> Option<u32> {
    let names: &[&str] = match slug {
        "herbalism" => &["herbalism", "erbalismo"],
        "mining" => &["mining", "estrazione", "estrazione mineraria"],
        "skinning" => &["skinning", "scuoiatura"],
        "fishing" => &["fishing", "pesca"],
        _ => return None,
    };
    c.professions.iter().find(|p| names.contains(&p.name.trim().to_lowercase().as_str())).map(|p| p.rank)
}

fn unit_words(settings: &Settings, kind: &str) -> (String, String) {
    match kind {
        "herbalism" | "mining" => (tr(settings, "a nodo", "a node"), tr(settings, "nodi", "nodes")),
        "fishing" => (tr(settings, "a pescata", "a catch"), tr(settings, "pescate", "catches")),
        _ => (tr(settings, "a uccisione", "a kill"), tr(settings, "uccisioni", "kills")),
    }
}

fn spot_words(settings: &Settings, s: &FarmSpot) -> String {
    let (each, many) = unit_words(settings, &s.kind);
    let mut w = trf(settings, "circa {gold} {each} (su {n} {many})", "about {gold} {each} (from {n} {many})", &[("gold", &coins(&settings.language, s.per_kill)), ("each", &each), ("n", &s.windows), ("many", &many)]);
    if let (Some(k), Some(after)) = (s.cap_kills, s.after_cap) {
        w += &trf(
            settings,
            "; la casa d'aste assorbe il bottino di circa {k} {many} al giorno, oltre vale {gold} {each}",
            "; the auction house takes the loot of about {k} {many} a day, beyond that {gold} {each}",
            &[("k", &k), ("many", &many), ("gold", &coins(&settings.language, after)), ("each", &each)],
        );
    }
    if s.rough {
        w += &tr(settings, "; stima grezza: conta molto su oggetti visti poche volte", "; rough: much of it from items seen only a few times");
    }
    if s.unpriced > 0 {
        w += &trf(settings, "; {n} oggetti senza prezzo non contati", "; {n} items without a price not counted", &[("n", &s.unpriced)]);
    }
    w
}

impl Engine {
    /// Where a character (`character_id`, else the one played last) makes
    /// the most a kill (or a node, or a catch) at `market`'s prices:
    /// creatures of its level (up to [`capital_core::world::LEVELS_ABOVE`]
    /// above, [`capital_core::world::LEVELS_BELOW`] below), elites and rares
    /// left out (the character's own data does not say yet whether it
    /// handles them), their skins counted when it skins at their level;
    /// herbs and veins of the gathering skills it has, at the node's level
    /// when the game's rules say it; fishing spots when it fishes. Each
    /// valued by [`capital_core::world::farm_value`] (the house's one
    /// valuation, the market's cap), with at least
    /// [`capital_core::world::MIN_FARM_WINDOWS`] windows, a creature's worth
    /// weighed with its level's average
    /// ([`capital_core::world::shrunk_worth`]); the most an hour first,
    /// [`FARM_TOP`] of them, and every place the character's own pace
    /// measured. Gold an hour is what the character's sessions there made
    /// (the addon's and the Yield addon's, [`capital_core::session`]), else
    /// its pace elsewhere, else arithmetic said as such with its range
    /// (`basis`); the character's sessions valued at their day's prices,
    /// and against the catalogue with three of them or more.
    pub fn farm_index(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<FarmIndex> {
        self.farm_index_with(market, character_id, now, false)
    }

    /// The pace of each kind (`kill`, `gathering`, `fishing`; an active
    /// hour) over the account's farming sessions, for the spots never
    /// farmed: the recent ones ([`session::recency`]) and, for the kills,
    /// those near the character's `level` first ([`session::nearness`]);
    /// kills the character's own, gatherings and fishing every character's
    /// (Goal.lua `G.Pooled`).
    pub(crate) fn pooled_paces(&self, character_id: &str, level: u32, now: Timestamp) -> Result<HashMap<&'static str, f64>> {
        let sessions = self.db().farm_sessions(None, 0)?;
        // The weighed count and time, and the real time (measured or not is
        // what the real minutes say).
        let mut sums: HashMap<&'static str, (f64, f64, i64)> = HashMap::new();
        for (s, _) in &sessions {
            for kind in ["kill", "gathering", "fishing"] {
                let n = s.count_of(kind);
                if n > 0 && (kind != "kill" || s.character_id == character_id) {
                    let e = sums.entry(kind).or_default();
                    let w = session::recency(s.ended_at, now) * if kind == "kill" { session::nearness(s.level, level) } else { 1.0 };
                    e.0 += n as f64 * w;
                    e.1 += s.active_secs as f64 * w;
                    e.2 += s.active_secs;
                }
            }
        }
        Ok(sums.into_iter().filter(|(_, (_, t, real))| *t > 0.0 && session::pace(1, *real).is_some()).map(|(k, (n, t, _))| (k, n * 3_600.0 / t)).collect())
    }

    /// [`Engine::farm_index`]; `lacking`: the herbs and veins of a
    /// gathering skill the character does not have that a new gatherer
    /// gathers ([`NEW_GATHERER_SKILL`]) are listed too (as many again),
    /// each with the profession it needs (`needs`), for the goal's lever
    /// ([`crate::zero`]).
    pub(crate) fn farm_index_with(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp, lacking: bool) -> Result<FarmIndex> {
        let settings = self.settings()?;
        let zones = self.zone_names()?;
        let db = self.db();
        let characters = db.characters()?;
        let character = match character_id {
            Some(id) => characters.iter().find(|c| c.id == id),
            None => characters.iter().find(|c| !c.profile_only()),
        };
        let has_catalogue = db.world_counts()?.get("world_source").copied().unwrap_or(0) > 0;
        let mut out = FarmIndex {
            character_id: character.map(|c| c.id.clone()),
            character: character.map(|c| c.name.clone()),
            level: character.map(|c| c.level).filter(|l| *l > 0),
            rules: tr(
                &settings,
                "Creature fino a 2 livelli sopra il personaggio, e più basse quando rendono di più; esclusi élite e rari (i dati del personaggio non dicono ancora se li regge). Erbe e vene secondo l'abilità che ha, pesca se pesca. Nessuna zona che parte da più di 2 livelli sopra il suo, né quelle di casa dell'altra fazione. Solo fonti con almeno 10 bottini registrati: con pochi bottini conta di più la media delle creature di quel livello.",
                "Creatures up to 2 levels above the character, and lower ones when they pay more; elites and rares left out (the character's data does not say yet whether it handles them). Herbs and veins by the skill it has, fishing if it fishes. No zone that starts more than 2 levels above its own, nor the other faction's home zones. Only sources with at least 10 loot windows recorded: with few of them the average of the creatures of that level counts more.",
            ),
            pace: tr(&settings, "ritmo non misurato", "pace not measured"),
            credit: credit(&settings),
            has_catalogue,
            ..Default::default()
        };
        let Some(c) = character else {
            out.empty_note = Some(tr(&settings, "Nessun personaggio ancora: accedi al gioco con l'addon e sincronizza.", "No character yet: log in to the game with the addon and sync."));
            return Ok(out);
        };
        // Without the catalogue there is no place to list; the character's
        // own sessions still are.
        let level = c.level.max(1);
        let book = book_for(&db, &settings, market)?.map(|(_, b)| b);
        out.priced = book.is_some();
        let items: HashMap<ItemId, capital_core::item::ItemInfo> = db.items()?.into_iter().map(|i| (i.id, i)).collect();
        let creatures = db.world_creatures()?;
        let objects = db.world_objects()?;
        let sources = db.world_sources(None)?;
        let drops = db.world_drops()?;
        // The character's farming sessions (the addon's, and the Yield
        // addon's that do not overlap them), the newest.
        let farm_sessions = kept_sessions(db.farm_sessions(Some(&c.id), 0)?);
        drop(db);
        let paces = self.pooled_paces(&c.id, level, now)?;
        let cut = book.as_ref().map(|b| b.fees.cut_bps).unwrap_or_else(|| settings.fees_for(market.house).cut_bps);
        let share = settings.market_share;
        // An item at this house's one valuation, `ask` the price it is
        // valued at (today's, or a session's day's).
        let item_at = |item_id: ItemId, quantity: u64, windows: u64, drops: u64, quest: bool, ask: Option<i64>| -> FarmItem {
            let info = items.get(&item_id);
            FarmItem {
                item_id,
                quantity,
                windows,
                drops,
                ask,
                sold_per_day: book.as_ref().and_then(|b| b.sold_per_day(item_id)),
                merchant: info.and_then(|i| i.vendor_sell).filter(|v| *v > 0),
                deposits_lost: book.as_ref().map(|b| b.expected_deposit_loss(item_id, 1)).unwrap_or(0),
                bound: info.and_then(|i| i.binding) == Some(Binding::OnPickup),
                quest: quest || info.and_then(|i| i.binding) == Some(Binding::Quest),
            }
        };
        let today = |id: ItemId| book.as_ref().and_then(|b| b.craft_sale_price(id));
        // A source's own worth, from its loot alone, and its items.
        let worth = |s: &CatalogueSource| -> Option<(FarmValue, Vec<FarmItem>)> {
            let farm: Vec<FarmItem> = drops.get(&s.key)?.iter().map(|d| item_at(d.item_id, d.quantity, d.windows, d.drops, d.quest, today(d.item_id))).collect();
            Some((farm_value(s.windows, s.looked, s.empty, s.copper_per_window(), &farm, cut, share), farm))
        };
        // The level whose average a source is weighed with: a creature's
        // that is no elite nor rare (a node gives nearly the same each
        // time, and an elite is not of its level's kind).
        let level_of = |s: &CatalogueSource| -> Option<u32> {
            let cr = creatures.get(&s.id).filter(|cr| drop_kind(s) == "creature" && s.spell.is_none() && !cr.tough())?;
            cr.level_max.or(s.level_max).filter(|l| *l > 0)
        };
        let rows: Vec<(u32, i64, u64)> = sources.iter().filter(|(s, _)| s.windows >= MIN_FARM_WINDOWS).filter_map(|(s, _)| Some((level_of(s)?, worth(s)?.0.per_kill, s.windows))).collect();
        let averages = level_averages(&rows);
        // What it is shown as worth: its own weighed with its level's
        // average.
        let shown = |s: &CatalogueSource, v: FarmValue| -> FarmValue { v.weighed(s.windows, level_of(s).and_then(|l| averages.get(&level_band(l)).copied())) };
        let value = |s: &CatalogueSource| -> Option<(FarmValue, Vec<FarmLoot>)> {
            let (v, farm) = worth(s)?;
            let mut top: Vec<FarmLoot> = farm
                .iter()
                .zip(v.units.iter().zip(v.values.iter()))
                .filter(|(f, _)| !f.quest)
                .map(|(f, (u, val))| FarmLoot { item_id: f.item_id, name: items.get(&f.item_id).map(|i| i.name.clone()).unwrap_or_else(|| format!("#{}", f.item_id)), units: *u, unit_value: *val })
                .collect();
            top.sort_by(|a, b| (b.units * b.unit_value.unwrap_or(0) as f64).total_cmp(&(a.units * a.unit_value.unwrap_or(0) as f64)).then(a.item_id.cmp(&b.item_id)));
            top.truncate(3);
            Some((v, top))
        };
        let skins: HashMap<u32, &CatalogueSource> = sources.iter().map(|(s, _)| s).filter(|s| s.kind == "npc" && s.spell.and_then(gathering_of_spell) == Some("skinning")).map(|s| (s.id, s)).collect();
        let skinning = gathering_rank(c, "skinning");
        // The catalogue's source of each key the addon writes: a herb or a
        // vein the client did not name is the node that gives most of it,
        // the one seen most (World.lua `W.Farmed`).
        let mut by_own: HashMap<String, &CatalogueSource> = HashMap::new();
        for (s, _) in &sources {
            for (i, key) in own_keys(s, main_item(drops.get(&s.key))).into_iter().enumerate() {
                if i > 0 && s.windows < MIN_FARM_WINDOWS {
                    continue;
                }
                let e = by_own.entry(key).or_insert(s);
                if (s.windows, std::cmp::Reverse(s.id)) > (e.windows, std::cmp::Reverse(e.id)) {
                    *e = s;
                }
            }
        }
        // A zone's lowest level (zone_floor): the game's levels the addon
        // noted (the Atlas's), else its creatures' in the catalogue.
        let creature_mins = creature_mins(sources.iter().map(|(s, _)| s), &creatures);
        // What the character farmed: a spot is the source its session had
        // most of, its worth all the loot of those sessions (at this
        // house's prices of today), a loot window of it weighed with what
        // the catalogue says of the same kills, so a lucky drop in ten
        // minutes does not make an hour.
        let mut by_spot: BTreeMap<String, Vec<&FarmSession>> = BTreeMap::new();
        for (fs, _) in &farm_sessions {
            if let Some(main) = fs.main_source() {
                by_spot.entry(by_own.get(&main.key).map_or(&main.key, |s| &s.key).clone()).or_default().push(fs);
            }
        }
        let mut farmed: BTreeMap<String, FarmedSpot> = BTreeMap::new();
        for (key, list) in &by_spot {
            let Some(last) = list.iter().max_by_key(|fs| fs.ended_at) else { continue };
            let main = last.main_source().map(|m| m.key.as_str()).unwrap_or_default();
            let source = by_own.get(main).copied();
            let (kind, pace_kind) = match (source.map(drop_kind), SourceKey::parse(main)) {
                (Some(k), Some(p)) => (k, p.kind()),
                (None, Some(p)) => (
                    match p {
                        SourceKey::Creature(_) => "creature",
                        SourceKey::Skinning(_) => "skinning",
                        SourceKey::Ore(_) => "mining",
                        SourceKey::Fishing(_) => "fishing",
                        _ => "herbalism",
                    },
                    p.kind(),
                ),
                _ => continue,
            };
            // The windows of the spot's own source, and all the loot.
            let mine = |fs: &FarmSession| -> u64 { fs.sources.iter().filter(|x| x.count > 0 && (x.key == main || by_own.get(&x.key).is_some_and(|s| &s.key == key))).map(|x| x.count).sum() };
            let count: u64 = list.iter().map(|fs| mine(fs)).sum();
            let active_secs: i64 = list.iter().map(|fs| fs.active_secs).sum();
            let coins_all: i64 = list.iter().map(|fs| fs.coins.max(0)).sum();
            let mut loot: BTreeMap<ItemId, u64> = BTreeMap::new();
            let (mut said, mut seen) = (0.0f64, 0u64);
            for fs in list {
                for (item, units) in fs.items() {
                    *loot.entry(item).or_default() += units;
                }
                for x in &fs.sources {
                    let Some(v) = by_own.get(&x.key).and_then(|s| Some(shown(s, worth(s)?.0))) else { continue };
                    said += x.count as f64 * v.per_kill as f64;
                    if SourceKey::parse(&x.key).is_some_and(|k| k.kind() == pace_kind) {
                        seen += x.count;
                    }
                }
            }
            let mut f = FarmedSpot {
                key: key.clone(),
                kind: kind.to_string(),
                count,
                active_secs,
                sessions: list.len() as u32,
                pace: session::pace(count, active_secs),
                ..Default::default()
            };
            f.name = match (source, SourceKey::parse(main)) {
                (Some(s), _) => source_name(s, &creatures, &objects, &|i| items.get(&i).map(|x| x.name.clone()).unwrap_or_else(|| format!("#{i}")), &zones, &settings),
                (None, Some(SourceKey::Herb(i) | SourceKey::Ore(i))) if items.contains_key(&i) => items[&i].name.clone(),
                _ => zone_name(&zones, last.map_id),
            };
            // Where it is: the spot on the map of the last session there.
            let spot = source.and_then(|s| s.spot()).filter(|p| p.0 == last.map_id);
            f.place = place(&zones, Some(last.map_id), spot.map(|p| p.1), spot.map(|p| p.2), &f.name);
            if let Some(pace) = f.pace {
                let farm: Vec<FarmItem> = loot.iter().map(|(item, units)| item_at(*item, *units, count, 0, false, today(*item))).collect();
                let own = farm_value(count, 0, 0, coins_all as f64 / count as f64, &farm, cut, share);
                let v = own.weighed(count, (seen > 0).then_some(said / seen as f64));
                (f.per_kill, f.cap_kills, f.after_cap) = (v.per_kill, v.cap_kills, v.after_cap);
                f.per_hour = Some((session::hour_worth(pace, f.per_kill, f.cap_kills, f.after_cap) + 0.5).floor() as i64);
            }
            farmed.insert(key.clone(), f);
        }
        let mut floors: HashMap<u32, Option<u32>> = HashMap::new();
        let mut spots: Vec<FarmSpot> = Vec::new();
        for (s, _) in &sources {
            if s.windows < MIN_FARM_WINDOWS {
                continue;
            }
            // Nowhere to send anybody: a source seen on no map (a dungeon's
            // creatures have no coordinates), unless the character farmed it.
            if s.positions.is_empty() && !farmed.contains_key(&s.key) {
                continue;
            }
            // Nothing in a zone out of reach of the character's level, nor in
            // the other faction's own land or a new race's first one, but
            // what it farmed there.
            if let Some(m) = main_map(s) {
                if (their_land(m, &c.faction) || out_of_the_way(c.race.as_deref(), m)) && !farmed.contains_key(&s.key) {
                    continue;
                }
                if let std::collections::hash_map::Entry::Vacant(e) = floors.entry(m) {
                    let game = self.db().map_art(m)?.and_then(|a| a.levels);
                    e.insert(zone_floor(game, creature_mins.get(&m).map_or(&[][..], |v| v.as_slice())));
                }
                if !zone_in_reach(level, floors[&m]) {
                    continue;
                }
            }
            let kind = drop_kind(s);
            let mut skill_note = None;
            let mut needs: Option<String> = None;
            let (name, lo, hi) = match kind {
                "creature" if s.spell.is_none() => {
                    let Some(cr) = creatures.get(&s.id) else { continue };
                    let Some(hi) = cr.level_max.or(s.level_max) else { continue };
                    if cr.tough() || !level_fits(level, hi) {
                        continue;
                    }
                    (cr.name.clone(), cr.level_min.or(s.level_min), Some(hi))
                }
                "herbalism" | "mining" if s.kind == "object" => {
                    let rank = gathering_rank(c, kind);
                    if rank.is_none() && !lacking {
                        continue;
                    }
                    needs = rank.is_none().then(|| kind.to_string());
                    let name = objects.get(&s.id).cloned().unwrap_or_else(|| format!("{} {}", tr(&settings, "Oggetto", "Object"), s.id));
                    match node_skill(&name) {
                        Some(need) if rank.is_some_and(|r| need > r) => continue,
                        // A skill the character lacks (the lever): only
                        // what a new gatherer gathers.
                        Some(need) if rank.is_none() && need > NEW_GATHERER_SKILL => continue,
                        None if rank.is_none() => continue,
                        Some(_) => {}
                        None => skill_note = Some(tr(&settings, "abilità richiesta non nota", "skill needed not known")),
                    }
                    (name, None, None)
                }
                "fishing" => {
                    // (A fishing spot's skill is not known: none for the
                    // lever either.)
                    if gathering_rank(c, "fishing").is_none() {
                        continue;
                    }
                    skill_note = Some(tr(&settings, "abilità richiesta non nota", "skill needed not known"));
                    (source_name(s, &creatures, &objects, &|i| format!("#{i}"), &zones, &settings), None, None)
                }
                _ => continue,
            };
            let Some((own, mut top)) = value(s) else { continue };
            if own.per_kill <= 0 {
                continue;
            }
            let mut v = shown(s, own);
            // A corpse the character skins at its level: the skins too.
            let mut skinned = false;
            if kind == "creature" {
                if let (Some(rank), Some(skin), Some(hi)) = (skinning, skins.get(&s.id), hi) {
                    if rank >= skinning_skill(hi) {
                        if let Some((sv, stop)) = value(skin) {
                            skinned = true;
                            v.cap_kills = match (v.cap_kills, sv.cap_kills) {
                                (Some(a), Some(b)) => Some(a.min(b)),
                                (a, b) => a.or(b),
                            };
                            v.after_cap = match (v.after_cap, sv.after_cap) {
                                (None, None) => None,
                                (a, b) => Some(a.unwrap_or(v.per_kill) + b.unwrap_or(sv.per_kill)),
                            };
                            v.per_kill += sv.per_kill;
                            v.rough += sv.rough;
                            v.unpriced += sv.unpriced;
                            top.extend(stop);
                            top.sort_by(|a, b| (b.units * b.unit_value.unwrap_or(0) as f64).total_cmp(&(a.units * a.unit_value.unwrap_or(0) as f64)));
                            top.truncate(3);
                        }
                    }
                }
            }
            let spot = s.spot();
            let mut f = FarmSpot {
                key: s.key.clone(),
                kind: kind.to_string(),
                place: place(&zones, spot.map(|p| p.0), spot.map(|p| p.1), spot.map(|p| p.2), &name),
                name,
                density: spot.map(|p| p.3 as u32).unwrap_or(0),
                positions: s.positions.len() as u32,
                level_min: lo,
                level_max: hi,
                per_kill: v.per_kill,
                coins: v.coins,
                cap_kills: v.cap_kills,
                after_cap: v.after_cap,
                rough: v.rough * 2 > v.per_kill,
                windows: s.windows,
                unpriced: v.unpriced,
                skinning: skinned,
                skill_note,
                top,
                words: String::new(),
                pace: None,
                pace_sessions: 0,
                per_hour: None,
                hour: 0,
                low: 0,
                high: 0,
                basis: String::new(),
                pace_words: out.pace.clone(),
                ratio: None,
                needs,
            };
            f.words = spot_words(&settings, &f);
            // What the character's sessions made here an hour, else what its
            // pace on other spots would, else arithmetic with its range.
            let (kinds, typical) = match kind {
                "herbalism" | "mining" => ("gathering", TYPICAL_OPENINGS),
                "fishing" => ("fishing", TYPICAL_CASTS),
                _ => ("kill", TYPICAL_KILLS),
            };
            let at = |pace: f64| (session::hour_worth(pace, v.per_kill, v.cap_kills, v.after_cap) + 0.5).floor() as i64;
            let words = |pace: f64| -> String { trf(&settings, "{pace} {many} l'ora", "{pace} {many} an hour", &[("pace", &((pace + 0.5).floor() as i64)), ("many", &unit_words(&settings, kind).1)]) };
            let gold = |v: i64| coins(&settings.language, v);
            match (farmed.get(&s.key).filter(|o| o.per_hour.is_some()), paces.get(kinds)) {
                (Some(own), _) => {
                    let hour = own.per_hour.unwrap_or(0);
                    (f.pace, f.pace_sessions, f.per_hour) = (own.pace, own.sessions, own.per_hour);
                    (f.hour, f.low, f.high, f.basis) = (hour, hour, hour, "here".into());
                    let values: [(&str, &dyn std::fmt::Display); 3] = [("pace", &words(own.pace.unwrap_or(0.0))), ("k", &own.sessions), ("gold", &gold(hour))];
                    f.pace_words = if own.sessions == 1 {
                        trf(&settings, "il tuo ritmo: {pace}, su 1 sessione: circa {gold} l'ora", "your pace: {pace}, from 1 session: about {gold} an hour", &values)
                    } else {
                        trf(&settings, "il tuo ritmo: {pace}, su {k} sessioni: circa {gold} l'ora", "your pace: {pace}, from {k} sessions: about {gold} an hour", &values)
                    };
                }
                (None, Some(pace)) => {
                    let hour = at(*pace);
                    (f.hour, f.low, f.high, f.basis) = (hour, hour, hour, "yours".into());
                    f.pace_words = trf(&settings, "al tuo ritmo in altri posti ({pace}): circa {gold} l'ora", "at your pace on other spots ({pace}): about {gold} an hour", &[("pace", &words(*pace)), ("gold", &gold(hour))]);
                }
                (None, None) => {
                    (f.hour, f.low, f.high, f.basis) = (at(typical), at(typical * TYPICAL_LOW), at(typical * TYPICAL_HIGH), "typical".into());
                    f.pace_words = trf(&settings, "a {pace}: circa {gold} (da {low} a {high})", "at {pace}: about {gold} ({low} to {high})", &[("pace", &words(typical)), ("gold", &gold(f.hour)), ("low", &gold(f.low)), ("high", &gold(f.high))]);
                }
            }
            spots.push(f);
        }
        self.farm_sessions_into(&mut out, &mut spots, &farm_sessions, &FarmPrices { market, now, cut, share, item_at: &item_at, today: &today, sources: &sources, drops: &drops, zones: &zones, settings: &settings })?;
        // The most an hour first, each by how sure it is; of like value the
        // lower level.
        let ranked: Vec<(f64, Option<u32>, &str)> = spots
            .iter()
            .map(|s| {
                let sure = match s.basis.as_str() {
                    "here" => SURE_HERE,
                    "yours" => SURE_YOURS,
                    _ => SURE_TYPICAL,
                };
                (s.hour as f64 * sure, s.level_max, s.key.as_str())
            })
            .collect();
        let order = order_spots(&ranked, level);
        let mut taken: Vec<Option<FarmSpot>> = spots.into_iter().map(Some).collect();
        let mut spots: Vec<FarmSpot> = order.into_iter().filter_map(|i| taken[i].take()).collect();
        // The best FARM_TOP, and every place the character's pace measured
        // (and the best FARM_TOP of a skill it lacks, when asked).
        let (mut rank, mut other) = (0, 0);
        spots.retain(|s| {
            if s.needs.is_some() {
                other += 1;
                return other <= FARM_TOP;
            }
            rank += 1;
            rank <= FARM_TOP || s.per_hour.is_some()
        });
        out.measured = spots.iter().filter(|s| s.per_hour.is_some()).count() as u32;
        if !has_catalogue {
            out.empty_note = Some(tr(
                &settings,
                "Il catalogo del mondo non è ancora stato scaricato: arriva con il prossimo aggiornamento dei prezzi (serve la connessione).",
                "The world catalogue has not been downloaded yet: it comes with the next price refresh (it needs the connection).",
            ));
        } else if spots.is_empty() {
            out.empty_note = Some(trf(
                &settings,
                "Nessuna fonte del catalogo per il livello {level} con abbastanza bottini registrati: il catalogo cresce ogni giorno.",
                "No source of the catalogue for level {level} with enough loot recorded: the catalogue grows every day.",
                &[("level", &level)],
            ));
        }
        out.spots = spots;
        out.farmed = farmed.into_values().collect();
        Ok(out)
    }
}

/// What the farm index values sessions with: the house, its cut and the
/// player's share of a day's sales, an item's valuation at a price, today's
/// prices, and the catalogue.
struct FarmPrices<'a> {
    market: &'a MarketKey,
    now: Timestamp,
    cut: u32,
    share: f64,
    item_at: &'a dyn Fn(ItemId, u64, u64, u64, bool, Option<i64>) -> FarmItem,
    today: &'a dyn Fn(ItemId) -> Option<i64>,
    sources: &'a [(CatalogueSource, Option<CatalogueDrop>)],
    drops: &'a HashMap<String, Vec<CatalogueDrop>>,
    zones: &'a HashMap<u32, String>,
    settings: &'a Settings,
}

/// The ratio as the player reads it: «92%».
fn ratio_text(r: f64) -> String {
    format!("{}%", (r * 100.0 + 0.5).floor() as i64)
}

impl Engine {
    /// The character's sessions for «Le tue sessioni» (newest first), each
    /// valued at its day's prices of this house (today's where the day's
    /// are gone or were never known; the market's cap a day, the repair
    /// taken off) and an hour of it; and, with
    /// [`session::MIN_EVIDENCE_SESSIONS`] sessions or more, what their loot
    /// made against what the catalogue expected of the same kills and
    /// openings at the same prices: each session's, each place's and all
    /// together.
    fn farm_sessions_into(&self, out: &mut FarmIndex, spots: &mut [FarmSpot], sessions: &[(FarmSession, String)], p: &FarmPrices<'_>) -> Result<()> {
        out.session_count = sessions.len() as u32;
        if sessions.is_empty() {
            return Ok(());
        }
        let settings = p.settings;
        // The catalogue's source of each key the addon writes.
        let mut by_key: HashMap<&str, &CatalogueSource> = HashMap::new();
        let mut skins: HashMap<u32, &CatalogueSource> = HashMap::new();
        let mut nodes: HashMap<u32, &CatalogueSource> = HashMap::new();
        let mut by_main: HashMap<(char, ItemId), Vec<&CatalogueSource>> = HashMap::new();
        for (s, _) in p.sources {
            by_key.insert(s.key.as_str(), s);
            match (s.kind.as_str(), s.spell.and_then(gathering_of_spell)) {
                ("npc", Some("skinning")) => {
                    skins.insert(s.id, s);
                }
                ("object", Some(g @ ("herbalism" | "mining"))) => {
                    nodes.insert(s.id, s);
                    if let Some(item) = main_item(p.drops.get(&s.key)) {
                        by_main.entry((if g == "herbalism" { 'h' } else { 'm' }, item)).or_default().push(s);
                    }
                }
                _ => {}
            }
        }
        // A herb or vein the client did not name: the node of that item on
        // the session's map, else the one seen most.
        fn pick<'a>(list: Option<&Vec<&'a CatalogueSource>>, map: u32) -> Option<&'a CatalogueSource> {
            let list = list?;
            list.iter().find(|s| s.positions.iter().any(|(m, _, _)| *m == map)).or_else(|| list.iter().max_by_key(|s| (s.windows, std::cmp::Reverse(s.id)))).copied()
        }
        let catalogue_of = |key: &str, map: u32| -> Option<&CatalogueSource> {
            match SourceKey::parse(key)? {
                SourceKey::Creature(npc) if npc > 0 => by_key.get(format!("npc:{npc}").as_str()).copied(),
                SourceKey::Skinning(npc) if npc > 0 => skins.get(&npc).copied(),
                SourceKey::Object(o) => nodes.get(&o).copied(),
                SourceKey::Herb(i) => pick(by_main.get(&('h', i)), map),
                SourceKey::Ore(i) => pick(by_main.get(&('m', i)), map),
                SourceKey::Fishing(m) => by_key.get(format!("fishing:{m}").as_str()).copied(),
                _ => None,
            }
        };
        // The prices of the sessions' days this house's history still has
        // (30 days): the day's last market value, else one up to two days
        // before.
        let day = |t: i64| t.div_euclid(DAY);
        let mut history: HashMap<ItemId, Vec<capital_store::HistoryRow>> = HashMap::new();
        if let Some(since) = sessions.iter().map(|(s, _)| s.started_at).filter(|t| *t >= p.now - capital_store::BLIZZARD_TTL_SECS).min() {
            let mut needed: std::collections::BTreeSet<ItemId> = std::collections::BTreeSet::new();
            for (fs, _) in sessions {
                needed.extend(fs.items().into_keys());
                for src in &fs.sources {
                    if let Some(list) = catalogue_of(&src.key, fs.map_id).and_then(|c| p.drops.get(&c.key)) {
                        needed.extend(list.iter().map(|d| d.item_id));
                    }
                }
            }
            let db = self.db();
            for id in needed {
                history.insert(id, db.history(p.market, id, (day(since) - 2) * DAY)?);
            }
        }
        let price_on = |item: ItemId, d: i64| -> Option<i64> {
            history.get(&item)?.iter().rev().find(|r| r.at < (d + 1) * DAY && r.at >= (d - 2) * DAY && r.market_value > 0).map(|r| r.market_value)
        };
        let evidence = sessions.len() >= session::MIN_EVIDENCE_SESSIONS;
        let (mut real_all, mut expected_all, mut compared) = (0.0f64, 0i64, 0usize);
        let mut by_spot: HashMap<String, (f64, i64, usize)> = HashMap::new();
        let mut rows = Vec::new();
        for (fs, origin) in sessions {
            let d = day(fs.started_at);
            let from_day = std::cell::Cell::new(false);
            let ask_of = |id: ItemId| -> Option<i64> {
                match price_on(id, d) {
                    Some(v) => {
                        from_day.set(true);
                        Some(v)
                    }
                    None => (p.today)(id),
                }
            };
            let loot: Vec<FarmItem> = fs.items().into_iter().map(|(id, units)| (p.item_at)(id, units, 0, 0, false, ask_of(id))).collect();
            let value = session::loot_value(&loot, fs.coins, p.cut, p.share);
            // Against the catalogue: each source's loot (every unit at its
            // value, coins included) and the catalogue's kill of it.
            let (mut real, mut expected) = (0.0f64, 0i64);
            for src in &fs.sources {
                let Some(cat) = catalogue_of(&src.key, fs.map_id) else { continue };
                let Some(list) = p.drops.get(&cat.key) else { continue };
                let farm: Vec<FarmItem> = list.iter().map(|x| (p.item_at)(x.item_id, x.quantity, x.windows, x.drops, x.quest, ask_of(x.item_id))).collect();
                let kill = farm_value(cat.windows, cat.looked, cat.empty, cat.copper_per_window(), &farm, p.cut, p.share).per_kill;
                let r: f64 = src.items.iter().map(|(id, u)| capital_core::world::unit_value(&(p.item_at)(*id, *u, 0, 0, false, ask_of(*id)), p.cut).0.unwrap_or(0) as f64 * *u as f64).sum::<f64>() + src.coins.max(0) as f64;
                let e = kill.saturating_mul(src.count as i64);
                real += r;
                expected += e;
                let spot = by_spot.entry(cat.key.clone()).or_default();
                spot.0 += r;
                spot.1 += e;
                spot.2 += 1;
            }
            if expected > 0 {
                real_all += real;
                expected_all += expected;
                compared += 1;
            }
            rows.push(FarmSessionRow {
                started_at: fs.started_at,
                zone: zone_name(p.zones, fs.map_id),
                map_id: fs.map_id,
                minutes: ((fs.active_secs + 30) / 60).max(0) as u32,
                kills: fs.kills,
                gatherings: fs.count_of("gathering"),
                casts: fs.count_of("fishing"),
                coins: fs.coins,
                loot_value: value.value,
                repairs: fs.repairs,
                per_hour: session::per_hour(value.value - fs.repairs.unwrap_or(0), fs.active_secs),
                xp: fs.xp,
                ratio: if evidence { session::realised_ratio((real + 0.5).floor() as i64, expected) } else { None },
                origin: origin.clone(),
                day_prices: from_day.get(),
            });
        }
        rows.reverse();
        rows.truncate(FARM_SESSIONS_SHOWN);
        out.sessions = rows;
        if compared >= session::MIN_EVIDENCE_SESSIONS {
            if let Some(r) = session::realised_ratio((real_all + 0.5).floor() as i64, expected_all) {
                let pct = ratio_text(r);
                out.evidence = Some(trf(
                    settings,
                    "Nelle tue {compared} sessioni il bottino ha reso il {pct} di quanto il catalogo si aspettava dalle stesse uccisioni e raccolte, agli stessi prezzi.",
                    "In your {compared} sessions the loot made {pct} of what the catalogue expected of the same kills and gatherings, at the same prices.",
                    &[("compared", &compared), ("pct", &pct)],
                ));
            }
        }
        for spot in spots.iter_mut() {
            let Some((r, e, k)) = by_spot.get(&spot.key) else { continue };
            if *k >= session::MIN_EVIDENCE_SESSIONS {
                if let Some(ratio) = session::realised_ratio((r + 0.5).floor() as i64, *e) {
                    spot.ratio = Some(ratio);
                    if spot.per_hour.is_some() {
                        spot.pace_words += &trf(settings, "; bottino reale {ratio} dell'atteso", "; loot {ratio} of the expected", &[("ratio", &ratio_text(ratio))]);
                    }
                }
            }
        }
        Ok(())
    }
}

// ------------------------------------------------------------------ demo

impl Engine {
    /// A small invented catalogue for the demo (every name ends in
    /// "(demo)", the places are invented; no build, so it never outranks
    /// the demo's own merchants): two merchants, creatures of the demo
    /// character's level, an elite, a herb and a trainer.
    pub(crate) fn seed_demo_world(&self) -> Result<()> {
        let spots = |map: u32, x: f64, y: f64, n: usize| -> Vec<(u32, f64, f64)> { (0..n).map(|i| (map, x + (i % 5) as f64 * 0.8, y + (i / 5) as f64 * 0.7)).collect() };
        let source = |key: &str, kind: &str, id: u32, spell: Option<u32>, windows: u64, looked: u64, empty: u64, copper: (u64, u64, u64), levels: Option<(u32, u32)>, positions: Vec<(u32, f64, f64)>| CatalogueSource {
            key: key.into(),
            kind: kind.into(),
            id,
            spell,
            windows,
            looked,
            empty,
            coins: copper.0,
            copper: copper.1,
            copper_windows: copper.2,
            level_min: levels.map(|l| l.0),
            level_max: levels.map(|l| l.1),
            positions,
            build: String::new(),
        };
        let drop = |source: &str, item_id: u32, drops: u64, quantity: u64, windows: u64| CatalogueDrop { source: source.into(), item_id, drops, quantity, windows, quest: false };
        let c = WorldCatalogue {
            merchants: vec![
                CatalogueMerchant { npc_id: 990_101, name: "Quartermaster Brin (demo)".into(), side: Some("alliance".into()), map_id: Some(1434), x: Some(27.0), y: Some(77.3), repairs: true, build: String::new() },
                CatalogueMerchant { npc_id: 990_102, name: "Herbalist Ama (demo)".into(), side: Some("horde".into()), map_id: Some(1454), x: Some(55.0), y: Some(39.9), repairs: false, build: String::new() },
            ],
            offers: vec![
                CatalogueOffer { npc_id: 990_101, item_id: 900_003, costs: vec![(4, 26), (5, 25)], stack: 1, stock: None, build: String::new() },
                CatalogueOffer { npc_id: 990_102, item_id: 900_003, costs: vec![(5, 30)], stack: 1, stock: None, build: String::new() },
                CatalogueOffer { npc_id: 990_102, item_id: 900_001, costs: vec![(5, 400)], stack: 1, stock: Some(5), build: String::new() },
                // The formula of an enchant the demo's services page asks
                // for (crate::services' demo).
                CatalogueOffer { npc_id: 990_101, item_id: 900_031, costs: vec![(4, 47_500), (5, 45_000)], stack: 1, stock: None, build: String::new() },
            ],
            sources: vec![
                source("npc:990201", "npc", 990_201, None, 64, 70, 6, (40, 4_000, 38), Some((41, 43)), spots(1434, 38.0, 25.0, 14)),
                source("npc:990202", "npc", 990_202, None, 120, 130, 20, (80, 9_000, 75), Some((40, 42)), spots(1434, 45.0, 30.0, 18)),
                source("npc:990203", "npc", 990_203, None, 15, 15, 0, (15, 6_000, 15), Some((42, 42)), spots(1434, 41.0, 22.0, 3)),
                source("object:990301|spell:2368", "object", 990_301, Some(2368), 48, 0, 0, (0, 0, 0), None, spots(1444, 60.0, 50.0, 22)),
            ],
            drops: vec![
                drop("npc:990201", 900_006, 50, 92, 64),
                drop("npc:990201", 900_010, 3, 3, 64),
                drop("npc:990202", 900_008, 70, 105, 120),
                drop("npc:990202", 900_001, 12, 14, 120),
                drop("npc:990203", 900_011, 1, 1, 15),
                drop("object:990301|spell:2368", 900_001, 48, 120, 48),
                drop("object:990301|spell:2368", 900_002, 9, 11, 48),
            ],
            creatures: vec![
                CatalogueCreature { npc_id: 990_201, name: "Ironstone Golem (demo)".into(), level_min: Some(41), level_max: Some(43), classification: Some(0) },
                CatalogueCreature { npc_id: 990_202, name: "Thistle Stalker (demo)".into(), level_min: Some(40), level_max: Some(42), classification: Some(0) },
                CatalogueCreature { npc_id: 990_203, name: "Ironstone Warden (demo)".into(), level_min: Some(42), level_max: Some(42), classification: Some(1) },
            ],
            objects: vec![(990_301, "Moonpetal Bush (demo)".into())],
            trainers: vec![
                CatalogueTrainer { npc_id: 990_401, name: "Alchemist Rowan (demo)".into(), side: Some("alliance".into()), map_id: Some(1453), x: Some(55.4), y: Some(85.6), kind: Some(2), build: String::new() },
                CatalogueTrainer { npc_id: 990_402, name: "Enchanter Maeve (demo)".into(), side: Some("alliance".into()), map_id: Some(1453), x: Some(52.1), y: Some(74.3), kind: Some(2), build: String::new() },
            ],
            trainings: vec![
                CatalogueTraining { npc_id: 990_401, spell_id: 990_001, level: Some(20), skill: Some(215), cost: Some(5_000) },
                CatalogueTraining { npc_id: 990_402, spell_id: 990_903, level: Some(20), skill: Some(170), cost: Some(12_000) },
            ],
        };
        self.db().replace_world(&c)?;
        // The demo character's farming sessions, as the addon would have
        // measured them (invented): three on the Thistle Stalkers, one on
        // the Moonpetal bushes.
        let liraen = self.db().characters()?.into_iter().find(|c| c.id == "demo-liraen");
        if let Some(liraen) = liraen {
            let now = liraen.updated_at + 3_600;
            let session = |days: i64, map_id: u32, active_secs: i64, key: &str, count: u64, coins: i64, items: Vec<(u32, u64)>, repairs: Option<i64>| {
                let started_at = (now.div_euclid(DAY) - days) * DAY + 19 * 3_600;
                FarmSession {
                    character_id: liraen.id.clone(),
                    started_at,
                    ended_at: started_at + active_secs + 240,
                    map_id,
                    active_secs,
                    kills: if key.starts_with('c') { count } else { 0 },
                    coins,
                    xp: if key.starts_with('c') { count as i64 * 410 } else { count as i64 * 90 },
                    repairs,
                    sources: vec![session::SessionSource { key: key.into(), count, coins, items }],
                    level: Some(liraen.level),
                    group: Some(false),
                }
            };
            let sessions = vec![
                session(6, 1434, 3_120, "c990202", 61, 5_430, vec![(900_001, 7), (900_008, 46)], Some(1_850)),
                session(4, 1434, 2_460, "c990202", 47, 4_120, vec![(900_001, 6), (900_008, 38)], None),
                session(3, 1444, 1_500, "o990301", 38, 0, vec![(900_001, 92), (900_002, 8)], None),
                session(1, 1434, 2_100, "c990202", 40, 3_610, vec![(900_001, 4), (900_008, 31)], Some(1_200)),
            ];
            self.db().upsert_farm_sessions(&sessions, "addon")?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_credit_is_the_licences() {
        let it = Settings { language: "it".into(), ..Default::default() };
        let en = Settings { language: "en".into(), ..Default::default() };
        assert_eq!((credit(&it).as_str(), credit(&en).as_str()), (eglink::CREDIT_IT, eglink::CREDIT_EN));
    }

    fn files() -> Vec<(String, String, String)> {
        let f = |b: &str, d: &str, body: &str| (b.to_string(), d.to_string(), body.to_string());
        vec![
            // An old build: the merchant at an older price, the wolf's first kills.
            f("1.60.1.70205", "vendors", r#"{"vendors":{"500":{"positions":[{"uiMap":1429,"mapX":0.4,"mapY":0.6}],"entries":{"item:2589":{"itemId":2589,"stack":1,"costs":{"5":90}},"item:3000":{"itemId":3000,"stack":5,"costs":{"4":50}}}}}}"#),
            f("1.60.1.70205", "loot", r#"{"sources":{"npc:30":{"windows":10,"coins":5,"copper":100,"copperWindows":5,"items":{"2589":{"drops":4,"quantity":6}},"positions":[{"uiMap":1429,"mapX":0.5,"mapY":0.5}]}},"kills":{"npc:30":{"deaths":12,"empty":2,"unknown":0,"levels":{"5":12}}}}"#),
            // The newest: the merchant's new price, more kills in a group and on a quest, a talent key left out.
            f("1.60.1.71346", "vendors", r#"{"vendors":{"500":{"repairs":true,"positions":[{"uiMap":1429,"mapX":0.41,"mapY":0.61}],"entries":{"item:2589":{"itemId":2589,"stack":1,"costs":{"5":80,"6":76},"stockMax":3}}}}}"#),
            f(
                "1.60.1.71346",
                "loot",
                r#"{"sources":{"npc:30|group":{"windows":6,"items":{"2589":{"drops":2,"quantity":3}}},
                    "npc:30|quest":{"windows":4,"items":{"2589":{"drops":1,"quantity":1},"884":{"drops":2,"quantity":2,"quest":true}}},
                    "npc:30|spell:8613":{"windows":5,"items":{"2318":{"drops":5,"quantity":5}}},
                    "object:1617|spell:2366|bountifulHarvest:1":{"windows":3,"items":{"765":{"drops":3,"quantity":9}}},
                    "object:1617|spell:2366":{"windows":12,"items":{"765":{"drops":12,"quantity":20}},"positions":[{"uiMap":1429,"mapX":0.3,"mapY":0.3}]}},
                  "kills":{"npc:30|group":{"deaths":6,"empty":6,"levels":{"6":6}},"npc:30|quest":{"deaths":4,"empty":0,"unknown":1,"levels":{"6":4}}}}"#,
            ),
            f("1.60.1.71346", "creature_details.enUS", r#"{"creatures":{"30":{"name":"Forest Spider","classification":0},"500":{"name":"Merchant (demo)"}}}"#),
            f("1.60.1.70205", "creature_details.enUS", r#"{"creatures":{"30":{"name":"Old Spider"}}}"#),
            f("1.60.1.71346", "object_details.enUS", r#"{"objects":{"1617":{"name":"Silverleaf"}}}"#),
            f("1.60.1.71346", "npcs", r#"{"npcs":{"500":{"side":"Alliance"}}}"#),
            f("1.60.1.71346", "creatures", r#"{"creatures":{"30":{"levels":{"5":3,"6":2},"classifications":["normal"]}}}"#),
            f("1.60.1.71346", "trainers", r#"{"trainers":{"600":{"trainerType":2,"positions":[{"uiMap":1453,"mapX":0.5,"mapY":0.5}],"services":{"2259":{"spellId":2259,"level":5,"skillRank":0,"costs":{"5":100}}}}}}"#),
        ]
    }

    #[test]
    fn builds_merge_newest_first_and_counts_add_up() {
        let (c, newest) = merge(&files());
        assert_eq!(newest.as_deref(), Some("1.60.1.71346"));
        // The merchant: its newest place and price; an offer only an older build has keeps that build.
        let m = &c.merchants[0];
        assert_eq!((m.npc_id, m.name.as_str(), m.side.as_deref(), m.map_id, m.repairs, m.build.as_str()), (500, "Merchant (demo)", Some("alliance"), Some(1429), true, "1.60.1.71346"));
        assert!((m.x.unwrap() - 41.0).abs() < 1e-9);
        let linen = c.offers.iter().find(|o| o.item_id == 2589).unwrap();
        assert_eq!((linen.costs.clone(), linen.stock, linen.build.as_str()), (vec![(5, 80), (6, 76)], Some(3), "1.60.1.71346"));
        assert_eq!(linen.price_at(None), Some((5, 80)));
        assert_eq!(c.offers.iter().find(|o| o.item_id == 3000).unwrap().build, "1.60.1.70205");
        // The spider: its corpse keys summed across builds, the group's empty corpses not counted.
        let s = c.sources.iter().find(|s| s.key == "npc:30").unwrap();
        assert_eq!((s.windows, s.looked, s.empty, s.coins, s.level_min, s.level_max), (20, 15, 2, 5, Some(5), Some(6)));
        let d = c.drops.iter().find(|d| d.source == "npc:30" && d.item_id == 2589).unwrap();
        assert_eq!((d.drops, d.quantity, d.windows, d.quest), (7, 10, 20, false));
        let q = c.drops.iter().find(|d| d.item_id == 884).unwrap();
        assert_eq!((q.windows, q.quest), (4, true), "a quest item over the quest's windows");
        // Skinning is its own source; the talent's key is left out.
        assert!(c.sources.iter().any(|s| s.key == "npc:30|spell:8613"));
        let herb = c.sources.iter().find(|s| s.key == "object:1617|spell:2366").unwrap();
        assert_eq!(herb.windows, 12);
        assert_eq!(c.objects, vec![(1617, "Silverleaf".to_string())]);
        let spider = &c.creatures[0];
        assert_eq!((spider.name.as_str(), spider.level_min, spider.level_max, spider.classification), ("Forest Spider", Some(5), Some(6), Some(0)));
        assert_eq!(c.trainings[0].cost, Some(100));
        assert_eq!(c.trainers[0].map_id, Some(1453));
    }

    /// The catalogue's names reach the lists, the addon's data and the
    /// `/way` line to copy: cleaned like every feed's.
    #[test]
    fn names_of_the_catalogue_are_plain_and_short() {
        let mut f = files();
        for (_, d, body) in f.iter_mut() {
            match d.as_str() {
                "creature_details.enUS" => *body = body.replace("Merchant (demo)", "Merchant\\n/say (demo)").replace("Forest Spider", &"x".repeat(10_000)),
                "object_details.enUS" => *body = body.replace("Silverleaf", "\\u001b[31mSilverleaf"),
                _ => {}
            }
        }
        let (c, _) = merge(&f);
        assert_eq!(c.merchants[0].name, "Merchant/say (demo)");
        assert_eq!(c.creatures[0].name.chars().count(), MAX_NAME);
        assert_eq!(c.objects, vec![(1617, "[31mSilverleaf".to_string())]);
    }

    /// A creature the catalogue has no name for is said to have none: «NPC
    /// 2010» in Where to farm told nobody what to look for.
    #[test]
    fn a_creature_without_a_name_is_said_to_have_none() {
        let mut f = files();
        for (_, d, body) in f.iter_mut() {
            if d == "creature_details.enUS" {
                *body = body.replace("\"30\":", "\"31\":");
            }
        }
        let (c, _) = merge(&f);
        let creatures: HashMap<u32, CatalogueCreature> = c.creatures.iter().map(|x| (x.npc_id, x.clone())).collect();
        let spider = c.sources.iter().find(|s| s.kind == "npc" && s.id == 30).unwrap();
        let en = Settings { language: "en".into(), ..Default::default() };
        assert_eq!(source_name(spider, &creatures, &HashMap::new(), &|i| format!("#{i}"), &HashMap::new(), &en), "Creature with no name in the data");
    }

    /// An index listing builds without end: a day's download has a bound,
    /// the newest builds first, the rest left for the next.
    #[test]
    fn a_days_download_is_bounded() {
        use capital_sources::http::MockClient;
        let builds: Vec<String> = (1..=1_100).map(|i| format!(r#""1.60.1.{i}":{{"npcs":{{"records":1}}}}"#)).collect();
        let mock = std::sync::Arc::new(MockClient::new());
        mock.route(&format!("{}/index.json", eglink::BASE), 200, format!(r#"{{"schemaVersion":1,"products":{{"wowf":{{{}}}}}}}"#, builds.join(",")));
        mock.route(&format!("{}/wowf/", eglink::BASE), 200, r#"{"npcs":{}}"#);
        let e = Engine::in_memory(mock.clone()).unwrap();
        assert_eq!(e.refresh_world(NOW, false).unwrap() as usize, FILES_A_DAY);
        assert!(mock.requests.lock().unwrap()[1].url.contains("/1.60.1.1100/"), "the newest first");
        assert_eq!(e.refresh_world(NOW + DAY, false).unwrap() as usize, 1_100 - FILES_A_DAY, "the rest the day after");
    }

    const NOW: i64 = 1_796_400_000;

    fn demo() -> (Engine, MarketKey) {
        let e = Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let m = e.active_market().unwrap();
        (e, m)
    }

    #[test]
    fn the_download_asks_only_what_changed_once_a_day() {
        use capital_sources::http::MockClient;
        let base = eglink::BASE;
        let index = |records: u64| {
            format!(
                r#"{{"schemaVersion":1,"products":{{"wowf":{{"1.60.1.70205":{{"loot":{{"records":1,"lastCollectedOn":"2026-11-04"}},"vendors":{{"records":1,"lastCollectedOn":"2026-11-04"}}}},
                  "1.60.1.71346":{{"loot":{{"records":{records},"lastCollectedOn":"2026-12-12"}},"vendors":{{"records":1,"lastCollectedOn":"2026-12-12"}},"creature_details.enUS":{{"records":2,"lastCollectedOn":"2026-12-12"}},"quests.enUS":{{"records":5}}}}}}}}}}"#
            )
        };
        let mock = std::sync::Arc::new(MockClient::new());
        mock.route(&format!("{base}/index.json"), 200, index(2));
        for (b, d, body) in files() {
            mock.route(&format!("{base}/wowf/{b}/{d}.json"), 200, body);
        }
        let e = Engine::in_memory(mock.clone()).unwrap();
        assert_eq!(e.refresh_world(NOW, false).unwrap(), 5, "the files of both builds the index lists, not the quests");
        let st = e.world_status().unwrap();
        assert_eq!((st.build.as_deref(), st.at.as_deref(), st.files, st.merchants, st.sources), (Some("1.60.1.71346"), Some("2026-12-12"), 5, 1, 3));
        assert!(st.credit.contains("Efficient Games (CC BY 4.0)"));
        assert_eq!(e.refresh_world(NOW + 3_600, false).unwrap(), 0, "once a day");
        let asked = mock.requests.lock().unwrap().len();
        assert_eq!(asked, 6);
        // A day later the newest build's loot grew: that file alone.
        mock.route(&format!("{base}/index.json"), 200, index(3));
        assert_eq!(e.refresh_world(NOW + DAY, false).unwrap(), 1);
        let urls: Vec<String> = mock.requests.lock().unwrap()[asked..].iter().map(|r| r.url.clone()).collect();
        assert_eq!(urls, vec![format!("{base}/index.json"), format!("{base}/wowf/1.60.1.71346/loot.json")]);
        assert!(mock.requests.lock().unwrap().iter().all(|r| r.headers.iter().any(|(k, v)| k == "User-Agent" && v == eglink::USER_AGENT)), "a generic User-Agent");
        // A server that is down keeps the catalogue and says why.
        let down = Engine::in_memory(std::sync::Arc::new(MockClient::new())).unwrap();
        assert!(down.refresh_world(NOW, false).is_err());
        assert!(down.world_status().unwrap().last_error.is_some());
    }

    #[test]
    fn an_item_is_found_at_merchants_drops_and_recipes() {
        let (e, m) = demo();
        // The vial: this house's side first, the cheapest; the catalogue's place and standing.
        let w = e.where_to_find(&m, 900_003, NOW).unwrap();
        assert!(w.has_catalogue && w.empty_note.is_none());
        let first = &w.merchants[0];
        assert_eq!((first.name.as_str(), first.unit_price, first.origin.as_str(), first.standing.as_deref()), ("Quartermaster Brin (demo)", 25, "catalogue", Some("Friendly")));
        assert_eq!(first.place.zone.as_deref(), Some("Stranglethorn Vale"));
        assert_eq!(first.place.waypoint.as_deref(), Some("/way Stranglethorn Vale 27.0 77.3 Quartermaster Brin (demo)"));
        assert!(w.credit.starts_with("World data: Efficient Games"));
        // Moonpetal: the herb at 100 % from its bushes, the stalker's counts too few for a percentage.
        let w = e.where_to_find(&m, 900_001, NOW).unwrap();
        assert_eq!(w.drops[0].name, "Moonpetal Bush (demo)");
        assert_eq!((w.drops[0].kind.as_str(), w.drops[0].chance_text.as_str()), ("herbalism", "100%"));
        let stalker = w.drops.iter().find(|d| d.name == "Thistle Stalker (demo)").unwrap();
        assert!(!stalker.shown && stalker.chance_text == "seen dropping 12 times in 120", "{stalker:?}");
        assert_eq!((stalker.level_min, stalker.level_max), (Some(40), Some(42)));
        // The emberstone drops only from an elite, marked; and is made by a recipe.
        let w = e.where_to_find(&m, 900_011, NOW).unwrap();
        assert!(w.drops[0].elite);
        assert!(!w.recipes.is_empty(), "{w:?}");
        // The elixir's recipe, taught by a trainer of the catalogue.
        let w = e.where_to_find(&m, 900_004, NOW).unwrap();
        let r = w.recipes.iter().find(|r| r.spell_id == 990_001).expect("the demo recipe");
        assert_eq!(r.trainers.first().map(|t| (t.name.as_str(), t.cost)), Some(("Alchemist Rowan (demo)", Some(5_000))));
        // An item nobody saw: why nothing is listed.
        let w = e.where_to_find(&m, 123_456, NOW).unwrap();
        assert!(w.empty_note.unwrap().contains("no player has seen it"));
    }

    #[test]
    fn the_farm_index_ranks_a_characters_places_by_a_kill() {
        let (e, m) = demo();
        let f = e.farm_index(&m, None, NOW).unwrap();
        assert_eq!(f.level, Some(42));
        assert!(f.priced && f.has_catalogue && f.empty_note.is_none());
        assert_eq!(f.pace, "pace not measured");
        assert!(f.spots.iter().all(|s| s.hour > 0 && s.low <= s.hour && s.hour <= s.high), "gold an hour on every row: {:?}", f.spots.iter().map(|s| (&s.name, s.hour)).collect::<Vec<_>>());
        assert!(f.rules.contains("elites and rares left out"));
        let names: Vec<&str> = f.spots.iter().map(|s| s.name.as_str()).collect();
        assert!(!names.contains(&"Ironstone Warden (demo)"), "no elite: {names:?}");
        assert!(names.contains(&"Moonpetal Bush (demo)"), "the character gathers herbs: {names:?}");
        let bush = f.spots.iter().find(|s| s.kind == "herbalism").unwrap();
        assert_eq!(bush.skill_note.as_deref(), Some("skill needed not known"));
        assert!(bush.words.starts_with("about ") && bush.words.contains(" a node (from 48 nodes)"), "{}", bush.words);
        let golem = f.spots.iter().find(|s| s.name == "Ironstone Golem (demo)").unwrap();
        assert_eq!(golem.place.zone.as_deref(), Some("Stranglethorn Vale"));
        assert!(golem.per_kill > golem.coins && golem.coins > 0, "{golem:?}");
        assert!(golem.top.iter().any(|t| t.item_id == 900_006));
        // A twin that never farmed: arithmetic said as such, with its range,
        // and never a measure.
        let mut twin = e.db().characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
        twin.id = "demo-new".into();
        e.db().upsert_character(&twin).unwrap();
        let t = e.farm_index(&m, Some("demo-new"), NOW).unwrap();
        assert!(t.farmed.is_empty() && t.measured == 0);
        let golem = t.spots.iter().find(|s| s.name == "Ironstone Golem (demo)").unwrap();
        assert_eq!((golem.basis.as_str(), golem.per_hour, golem.pace), ("typical", None, None));
        assert_eq!(golem.hour, capital_core::session::hour_worth(60.0, golem.per_kill, golem.cap_kills, golem.after_cap).round() as i64);
        assert!(golem.low < golem.hour && golem.hour < golem.high, "{golem:?}");
        assert!(golem.pace_words.starts_with("at 60 kills an hour: about "), "{}", golem.pace_words);
        // Without herbalism and at level 10 nothing fits.
        let mut c = e.db().characters().unwrap().into_iter().find(|c| !c.profile_only()).unwrap();
        c.level = 10;
        c.professions.clear();
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();
        let f = e.farm_index(&m, Some(&c.id), NOW).unwrap();
        assert!(f.spots.is_empty() && f.empty_note.unwrap().contains("level 10"));
    }

    /// A creature no map says where to find (a dungeon's) is no place to
    /// farm, unless the character has farmed it.
    #[test]
    fn a_source_seen_on_no_map_is_no_place_to_farm() {
        let (e, m) = demo();
        let mut cat = WorldCatalogue { sources: e.db().world_sources(None).unwrap().into_iter().map(|(s, _)| s).collect(), ..Default::default() };
        cat.drops = e.db().world_drops().unwrap().into_values().flatten().collect();
        cat.creatures = e.db().world_creatures().unwrap().into_values().collect();
        cat.objects = e.db().world_objects().unwrap().into_iter().collect();
        for s in cat.sources.iter_mut().filter(|s| s.kind == "npc") {
            s.positions.clear();
        }
        e.db().replace_world(&cat).unwrap();
        let names = |f: &FarmIndex| f.spots.iter().map(|s| s.name.clone()).collect::<Vec<_>>();
        let f = names(&e.farm_index(&m, None, NOW).unwrap());
        assert!(!f.contains(&"Ironstone Golem (demo)".to_string()), "nowhere to go: {f:?}");
        assert!(f.contains(&"Thistle Stalker (demo)".to_string()), "farmed by the character: {f:?}");
        // Nor are the other side's home zones: an Alliance character is not
        // sent to Durotar; nor a new race's first land, joined to no other.
        for (map, there) in [(1411, false), (2521, false), (1434, true)] {
            for s in cat.sources.iter_mut().filter(|s| s.id == 990_201) {
                s.positions = vec![(map, 58.0, 56.0); 6];
            }
            e.db().replace_world(&cat).unwrap();
            let f = names(&e.farm_index(&m, None, NOW).unwrap());
            assert_eq!(f.contains(&"Ironstone Golem (demo)".to_string()), there, "map {map}: {f:?}");
        }
    }

    #[test]
    fn nobody_is_sent_to_the_other_factions_land_but_where_it_farmed() {
        let (e, m) = demo();
        // The demo's creatures and bushes, moved to the Barrens.
        let mut cat = WorldCatalogue::default();
        for (mut s, _) in e.db().world_sources(None).unwrap() {
            s.positions = vec![(1413, 50.0, 50.0)];
            cat.sources.push(s);
        }
        cat.drops = e.db().world_drops().unwrap().into_values().flatten().collect();
        cat.creatures = e.db().world_creatures().unwrap().into_values().collect();
        cat.objects = e.db().world_objects().unwrap().into_iter().collect();
        e.db().replace_world(&cat).unwrap();
        let names = |id: &str| -> Vec<String> { e.farm_index(&m, Some(id), NOW).unwrap().spots.into_iter().map(|s| s.name).collect() };
        let twin = |id: &str, faction: &str| {
            let mut c = e.db().characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
            c.id = id.into();
            c.faction = faction.into();
            e.db().upsert_character(&c).unwrap();
        };
        twin("demo-horde", "horde");
        twin("demo-alliance", "alliance");
        assert!(names("demo-horde").contains(&"Ironstone Golem (demo)".to_string()), "{:?}", names("demo-horde"));
        assert!(names("demo-alliance").is_empty(), "{:?}", names("demo-alliance"));
        // The demo's own character farmed the stalkers and the bushes there.
        let mut own = names("demo-liraen");
        own.sort();
        assert_eq!(own, ["Moonpetal Bush (demo)", "Thistle Stalker (demo)"]);
    }

    #[test]
    fn the_characters_own_pace_gives_gold_an_hour_and_its_sessions() {
        let (e, m) = demo();
        let f = e.farm_index(&m, None, NOW).unwrap();
        // The demo's sessions: three on the stalkers, one on the bushes.
        assert_eq!((f.session_count, f.sessions.len()), (4, 4));
        let stalker = f.spots.iter().find(|s| s.name == "Thistle Stalker (demo)").unwrap();
        // 148 kills in 7,680 active seconds: 69 an hour.
        let pace = stalker.pace.unwrap();
        assert!((pace - 148.0 * 3_600.0 / 7_680.0).abs() < 1e-9, "{pace}");
        // All the loot of those sessions over their minutes, a kill of it
        // weighed with 30 of the catalogue's.
        let here = f.farmed.iter().find(|s| s.key == stalker.key).unwrap();
        assert_eq!((here.count, here.active_secs, here.sessions, here.pace), (148, 7_680, 3, stalker.pace));
        assert_eq!(here.per_hour, Some((capital_core::session::hour_worth(pace, here.per_kill, here.cap_kills, here.after_cap) + 0.5).floor() as i64));
        assert_eq!(stalker.per_hour, here.per_hour);
        assert_eq!(f.farmed.len(), 2, "the stalkers and the bushes: {:?}", f.farmed);
        assert_eq!(stalker.pace_sessions, 3);
        assert!(stalker.pace_words.starts_with("your pace: 69 kills an hour, from 3 sessions: about "), "{}", stalker.pace_words);
        assert!(stalker.ratio.is_some() && stalker.pace_words.contains("of the expected"), "three sessions: the evidence: {}", stalker.pace_words);
        // The bush: 38 nodes in 25 minutes.
        let bush = f.spots.iter().find(|s| s.kind == "herbalism").unwrap();
        assert!((bush.pace.unwrap() - 38.0 * 3_600.0 / 1_500.0).abs() < 1e-9 && bush.pace_sessions == 1 && bush.ratio.is_none());
        // The golem was never farmed: the pace on other creatures, said as
        // such, never as measured there.
        let golem = f.spots.iter().find(|s| s.name == "Ironstone Golem (demo)").unwrap();
        assert_eq!((golem.pace, golem.per_hour, golem.basis.as_str()), (None, None, "yours"));
        let pooled = e.pooled_paces("demo-liraen", 42, NOW).unwrap()["kill"];
        assert_eq!(golem.hour, (capital_core::session::hour_worth(pooled, golem.per_kill, golem.cap_kills, golem.after_cap) + 0.5).floor() as i64);
        assert!(golem.pace_words.starts_with("at your pace on other spots (69 kills an hour): about "), "{}", golem.pace_words);
        assert_eq!((stalker.basis.as_str(), stalker.hour), ("here", stalker.per_hour.unwrap()));
        assert_eq!(f.measured, 2);
        // «Le tue sessioni»: newest first, an hour of loot less the repair.
        let last = &f.sessions[0];
        assert_eq!((last.zone.as_str(), last.minutes, last.kills, last.origin.as_str()), ("Stranglethorn Vale", 35, 40, "addon"));
        assert_eq!(last.per_hour, capital_core::session::per_hour(last.loot_value - 1_200, 2_100));
        assert!(last.loot_value > last.coins && last.ratio.is_some(), "{last:?}");
        assert!(f.sessions.windows(2).all(|w| w[0].started_at > w[1].started_at));
        let gathering = f.sessions.iter().find(|s| s.gatherings > 0).unwrap();
        assert_eq!((gathering.kills, gathering.gatherings, gathering.zone.as_str()), (0, 38, "Feralas"));
        let evidence = f.evidence.unwrap();
        assert!(evidence.starts_with("In your 4 sessions the loot made ") && evidence.contains("% of what the catalogue expected"), "{evidence}");
        // Fewer than three sessions (a twin of the character with two): no
        // ratio anywhere.
        let mut twin = e.db().characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
        twin.id = "demo-twin".into();
        e.db().upsert_character(&twin).unwrap();
        let two: Vec<_> = e.db().farm_sessions(Some("demo-liraen"), 0).unwrap().into_iter().take(2).map(|(mut s, _)| {
            s.character_id = twin.id.clone();
            s
        }).collect();
        e.db().upsert_farm_sessions(&two, "addon").unwrap();
        let f = e.farm_index(&m, Some("demo-twin"), NOW).unwrap();
        assert_eq!(f.session_count, 2);
        assert!(f.evidence.is_none() && f.sessions.iter().all(|s| s.ratio.is_none()) && f.spots.iter().all(|s| s.ratio.is_none()));
        assert!(f.spots.iter().any(|s| s.per_hour.is_some()), "a pace still");
    }

    #[test]
    fn catalogue_merchants_join_the_resales_where_the_player_saw_none() {
        let (e, m) = demo();
        // The horde house: the catalogue's herbalist sells the vial at 30c, above what it nets.
        let horde = e.trading(&m.with_house(capital_core::market::House::Horde), None, NOW).unwrap();
        assert!(horde.merchant_resales.iter().all(|r| r.npc_id != 990_102));
        // A cheap catalogue offer of a newer build than the player's own: the catalogue's, marked.
        let mut cat = WorldCatalogue::default();
        cat.merchants.push(CatalogueMerchant { npc_id: 77, name: "Cheap Vendor (demo)".into(), side: Some("alliance".into()), map_id: Some(1429), x: Some(40.0), y: Some(60.0), repairs: false, build: "1.60.1.71346".into() });
        cat.offers.push(CatalogueOffer { npc_id: 77, item_id: 900_006, costs: vec![(5, 60)], stack: 1, stock: None, build: "1.60.1.71346".into() });
        e.db().replace_world(&cat).unwrap();
        let t = e.trading(&m, None, NOW).unwrap();
        let r = t.merchant_resales.iter().find(|r| r.npc_id == 77).expect("the catalogue's offer");
        assert_eq!((r.origin.as_str(), r.place.as_str(), r.buy_unit), ("catalogue", "Elwynn Forest 40.0, 60.0", 60));
        // The player saw that merchant sell it for less: the player's price wins.
        let seen = capital_core::merchant::SeenOffer {
            offer: capital_core::merchant::MerchantOffer { npc_id: 77, merchant: "Cheap Vendor (demo)".into(), faction: Some("alliance".into()), item_id: 900_006, price: Some(50), stack: 1, available: None, favor: None, seen_at: NOW - 60 },
            build: Some("1.60.1.71346".into()),
            character: None,
        };
        e.db().upsert_merchant_offers(&[seen]).unwrap();
        let t = e.trading(&m, None, NOW).unwrap();
        let r = t.merchant_resales.iter().find(|r| r.npc_id == 77).unwrap();
        assert_eq!((r.origin.as_str(), r.buy_unit), ("visited", 50));
    }

    #[test]
    fn loot_keys_are_read_as_the_data_set_writes_them() {
        let k = loot_key("npc:1007|quest|group").unwrap();
        assert_eq!((k.kind.as_str(), k.id, k.spell, k.quest, k.group, k.talent), ("npc", 1007, None, true, true, false));
        assert_eq!(loot_key("object:1617|spell:2366").unwrap().canonical(), "object:1617|spell:2366");
        assert!(loot_key("fishing:1429|luremaster:2").unwrap().talent);
        assert!(loot_key("quest:5").is_none() && loot_key("npc:x").is_none());
    }
}
