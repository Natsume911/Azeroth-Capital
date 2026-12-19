//! The Atlas: the world, its two continents and their zones.
//!
//! Each map gets what the game says of it, as the addon noted it (its name
//! in the player's language, the levels it is for, its flight points and
//! dungeon entrances, and what its art is made of, so that the app can draw
//! the game's own painting of it from the installation), the places the
//! player's characters used there, the rank trainers the path to 300 sends
//! to, the gathering nodes recorded, and a few sentences of its story,
//! written for this app (`data/atlas.json`). A map the addon has not noted
//! yet is still listed, with its story, from that file.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::routes::{MapArt, MapLabel, NotedPlace, MAP_CONTINENT, MAP_WORLD, MAP_ZONE};

use capital_core::market::Region;
use capital_core::Timestamp;
use capital_sources::blizzard::{Blizzard, Credentials};
use capital_sources::journal::JournalInstance;

use crate::{Engine, Result};

const ATLAS: &str = include_str!("../data/atlas.json");

/// The Adventure Guide as last fetched, when, and in which language.
const JOURNAL_KEY: &str = "atlas.journal";
const JOURNAL_AT: &str = "atlas.journal_at";
const JOURNAL_LANG: &str = "atlas.journal_lang";
/// The guide changes with the game's patches: asked again every month.
const JOURNAL_EVERY: Timestamp = 30 * 86_400;

#[derive(Deserialize)]
struct AtlasDoc {
    maps: BTreeMap<String, AtlasEntry>,
}

#[derive(Clone, Deserialize)]
struct AtlasEntry {
    name: String,
    parent: Option<u32>,
    kind: u8,
    it: String,
    en: String,
}

fn entries() -> HashMap<u32, AtlasEntry> {
    let doc: AtlasDoc = serde_json::from_str(ATLAS).expect("data/atlas.json is checked by a test");
    doc.maps.into_iter().filter_map(|(k, v)| Some((k.parse().ok()?, v))).collect()
}

/// The English names of the Atlas's maps, by id.
pub fn english_names() -> HashMap<u32, String> {
    entries().into_iter().map(|(id, e)| (id, e.name)).collect()
}

/// One map of the Atlas, as listed.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct AtlasMap {
    pub map_id: u32,
    /// The game's own name (the player's language) when the addon noted
    /// it, else the English one.
    pub name: String,
    /// 1 the world, 2 a continent, 3 a zone.
    pub kind: u8,
    pub parent: Option<u32>,
    pub levels: Option<(u32, u32)>,
    pub story: Option<String>,
    /// Whether the app can draw it from the game (the addon noted its art).
    pub has_art: bool,
    pub flights: u32,
    pub entrances: u32,
    pub places: u32,
    pub nodes: u32,
    /// Dungeons and raids of the Adventure Guide that are here.
    pub instances: u32,
}

/// A dungeon or raid of the game's Adventure Guide: Blizzard's own name,
/// description and picture.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct AtlasInstance {
    pub id: u32,
    pub name: String,
    pub description: String,
    pub raid: bool,
    pub min_level: Option<u32>,
    /// Its picture on Blizzard's image service.
    pub tile: Option<String>,
    /// The Atlas zone it is in, when the guide's location names one.
    pub zone: Option<u32>,
    pub zone_name: Option<String>,
    /// From WoW Forever's own guide (else the main game's Classic tier).
    pub forever: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct AtlasContinent {
    pub map: AtlasMap,
    /// Its zones, by the levels they are for, then by name.
    pub zones: Vec<AtlasMap>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct AtlasView {
    pub world: Option<AtlasMap>,
    pub continents: Vec<AtlasContinent>,
    /// Maps of no continent: the battlegrounds, and any the game adds.
    pub others: Vec<AtlasMap>,
    /// How many maps the addon has noted (none: the Atlas shows the stories
    /// alone and says how to get the rest).
    pub noted: u32,
    /// Every dungeon and raid of the Adventure Guide (empty until fetched:
    /// it needs the Battle.net keys).
    pub instances: Vec<AtlasInstance>,
}

/// A rank trainer of the path to 300 standing in a zone.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct AtlasTrainer {
    pub name: String,
    pub profession: String,
    pub rank: String,
    pub faction: String,
    pub x: f64,
    pub y: f64,
}

/// The gathering nodes of one kind recorded in a zone.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct AtlasNodes {
    pub name: String,
    pub kind: String,
    pub count: u32,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct AtlasZone {
    pub map: AtlasMap,
    pub parent_name: Option<String>,
    pub flights: Vec<MapLabel>,
    pub entrances: Vec<MapLabel>,
    pub places: Vec<NotedPlace>,
    pub trainers: Vec<AtlasTrainer>,
    pub nodes: Vec<AtlasNodes>,
    pub instances: Vec<AtlasInstance>,
}

struct Facts {
    art: HashMap<u32, MapArt>,
    places: HashMap<u32, Vec<NotedPlace>>,
    nodes: HashMap<u32, Vec<(String, String)>>,
    stories: HashMap<u32, AtlasEntry>,
    instances: Vec<AtlasInstance>,
    /// The settings' language: the stories are written in Italian and
    /// English, any other language reads the English.
    lang: String,
}

impl Facts {
    fn map(&self, id: u32) -> Option<AtlasMap> {
        let art = self.art.get(&id);
        let entry = self.stories.get(&id);
        if art.is_none() && entry.is_none() {
            return None;
        }
        Some(AtlasMap {
            map_id: id,
            name: art.map(|a| a.name.clone()).filter(|n| !n.is_empty()).or_else(|| entry.map(|e| e.name.clone())).unwrap_or_else(|| format!("#{id}")),
            kind: art.and_then(|a| a.kind).or(entry.map(|e| e.kind)).unwrap_or(MAP_ZONE),
            parent: art.and_then(|a| a.parent).or(entry.and_then(|e| e.parent)),
            levels: art.and_then(|a| a.levels),
            story: entry.map(|e| crate::i18n::text(&self.lang, &e.it, &e.en)),
            has_art: art.is_some_and(|a| !a.files.is_empty()),
            flights: art.map(|a| a.flights.len() as u32).unwrap_or(0),
            entrances: art.map(|a| a.entrances.len() as u32).unwrap_or(0),
            places: self.places.get(&id).map(|p| p.len() as u32).unwrap_or(0),
            nodes: self.nodes.get(&id).map(|n| n.len() as u32).unwrap_or(0),
            instances: self.instances.iter().filter(|i| i.zone == Some(id)).count() as u32,
        })
    }
}

impl Engine {
    fn atlas_facts(&self) -> Result<Facts> {
        let settings = self.settings()?;
        let db = self.db();
        let art: HashMap<u32, MapArt> = db.map_art_all()?.into_iter().map(|a| (a.map_id, a)).collect();
        let mut places: HashMap<u32, Vec<NotedPlace>> = HashMap::new();
        for p in db.places(None)? {
            places.entry(p.map_id).or_default().push(p);
        }
        drop(db);
        let mut nodes: HashMap<u32, Vec<(String, String)>> = HashMap::new();
        for p in self.map_points()? {
            if let Some(id) = p.map_id {
                nodes.entry(id).or_default().push((p.name, p.kind));
            }
        }
        let stories = entries();
        // The guide's dungeons, placed in the zone its location names (the
        // English name of the Atlas's zone, or the game's own name noted).
        let journal: Vec<JournalInstance> = self.db().setting(JOURNAL_KEY)?.and_then(|j| serde_json::from_str(&j).ok()).unwrap_or_default();
        let zone_of = |inst: &JournalInstance| -> Option<u32> {
            let by = |n: &Option<String>| -> Option<u32> {
                let n = n.as_deref()?.to_lowercase();
                stories
                    .iter()
                    .find(|(_, e)| e.name.to_lowercase() == n)
                    .map(|(id, _)| *id)
                    .or_else(|| art.values().find(|a| a.name.to_lowercase() == n).map(|a| a.map_id))
            };
            by(&inst.location_en).or_else(|| by(&inst.location))
        };
        let mut instances: Vec<AtlasInstance> = journal
            .iter()
            .map(|i| {
                let zone = zone_of(i);
                AtlasInstance {
                    id: i.id,
                    name: i.name.clone(),
                    description: i.description.clone(),
                    raid: i.raid,
                    min_level: i.min_level,
                    tile: i.tile.clone(),
                    zone,
                    zone_name: zone.and_then(|z| art.get(&z).map(|a| a.name.clone()).filter(|n| !n.is_empty()).or_else(|| stories.get(&z).map(|e| e.name.clone()))).or_else(|| i.location.clone()),
                    forever: i.namespace.contains("forever"),
                }
            })
            .collect();
        instances.sort_by(|a, b| a.raid.cmp(&b.raid).then(a.min_level.unwrap_or(0).cmp(&b.min_level.unwrap_or(0))).then_with(|| a.name.cmp(&b.name)));
        Ok(Facts { art, places, nodes, stories, instances, lang: settings.language.clone() })
    }

    /// Fetches the Adventure Guide (Blizzard's dungeons and raids, with
    /// their descriptions and pictures) when it was never fetched, is a
    /// month old, or was fetched in another language. Returns how many
    /// instances it holds, `None` when not due.
    pub fn refresh_journal_if_due(&self, region: Region, creds: &Credentials, now: Timestamp, force: bool) -> Result<Option<u32>> {
        let lang = self.settings()?.language;
        {
            let db = self.db();
            let at: Timestamp = db.setting(JOURNAL_AT)?.and_then(|s| s.parse().ok()).unwrap_or(0);
            let same = db.setting(JOURNAL_LANG)?.as_deref() == Some(lang.as_str());
            if !force && same && now - at < JOURNAL_EVERY {
                return Ok(None);
            }
        }
        let token = self.app_token(region, creds, now)?;
        let locale = crate::i18n::locale(&lang);
        let guide = Blizzard::new(self.http.as_ref(), region).journal(&token, locale)?;
        let db = self.db();
        // An empty answer keeps what was there; it is asked again next time.
        if !guide.is_empty() {
            let json = serde_json::to_string(&guide).map_err(|e| crate::EngineError::Invalid(e.to_string()))?;
            db.set_setting(JOURNAL_KEY, &json)?;
            db.set_setting(JOURNAL_AT, &now.to_string())?;
            db.set_setting(JOURNAL_LANG, &lang)?;
        }
        Ok(Some(guide.len() as u32))
    }

    /// The world, its continents and every zone, with what is known of each.
    pub fn atlas(&self) -> Result<AtlasView> {
        let f = self.atlas_facts()?;
        let mut ids: Vec<u32> = f.art.keys().chain(f.stories.keys()).copied().collect();
        ids.sort_unstable();
        ids.dedup();
        let maps: Vec<AtlasMap> = ids.iter().filter_map(|id| f.map(*id)).collect();
        let world = maps.iter().find(|m| m.kind == MAP_WORLD).cloned();
        let mut continents: Vec<AtlasContinent> = maps
            .iter()
            .filter(|m| m.kind == MAP_CONTINENT)
            .map(|c| AtlasContinent { map: c.clone(), zones: Vec::new() })
            .collect();
        // The game lists some continents twice (one kept for its own use):
        // the one the world map holds is kept.
        let world_id = world.as_ref().map(|w| w.map_id);
        continents.retain(|c| world_id.is_none() || c.map.parent == world_id);
        let mut others = Vec::new();
        for m in maps.into_iter().filter(|m| m.kind != MAP_WORLD && m.kind != MAP_CONTINENT) {
            match continents.iter_mut().find(|c| Some(c.map.map_id) == m.parent) {
                Some(c) => c.zones.push(m),
                None => others.push(m),
            }
        }
        for c in &mut continents {
            c.zones.sort_by(|a, b| {
                let la = a.levels.map(|l| l.0).unwrap_or(u32::MAX);
                let lb = b.levels.map(|l| l.0).unwrap_or(u32::MAX);
                la.cmp(&lb).then_with(|| a.name.cmp(&b.name))
            });
        }
        others.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(AtlasView { world, continents, others, noted: f.art.len() as u32, instances: f.instances.clone() })
    }

    /// One map with everything the Atlas knows of it.
    pub fn atlas_zone(&self, map_id: u32) -> Result<Option<AtlasZone>> {
        let f = self.atlas_facts()?;
        let Some(map) = f.map(map_id) else { return Ok(None) };
        let parent_name = map.parent.and_then(|p| f.map(p)).map(|p| p.name);
        let art = f.art.get(&map_id);
        let trainers = crate::leveling::rank_places()
            .into_iter()
            .filter(|(_, _, p)| p.map == Some(map_id))
            .map(|(profession, rank, p)| AtlasTrainer {
                name: p.npc,
                profession,
                rank,
                faction: p.faction,
                x: p.x.unwrap_or(0.0),
                y: p.y.unwrap_or(0.0),
            })
            .collect();
        let mut counts: BTreeMap<(String, String), u32> = BTreeMap::new();
        for (name, kind) in f.nodes.get(&map_id).cloned().unwrap_or_default() {
            *counts.entry((name, kind)).or_default() += 1;
        }
        let mut nodes: Vec<AtlasNodes> = counts.into_iter().map(|((name, kind), count)| AtlasNodes { name, kind, count }).collect();
        nodes.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.name.cmp(&b.name)));
        Ok(Some(AtlasZone {
            parent_name,
            flights: art.map(|a| a.flights.clone()).unwrap_or_default(),
            entrances: art.map(|a| a.entrances.clone()).unwrap_or_default(),
            places: f.places.get(&map_id).cloned().unwrap_or_default(),
            trainers,
            nodes,
            instances: f.instances.iter().filter(|i| i.zone == Some(map_id)).cloned().collect(),
            map,
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_story_is_a_map_of_the_world_in_both_languages() {
        let e = entries();
        assert!(e.len() >= 50, "{}", e.len());
        assert_eq!(e[&947].kind, MAP_WORLD);
        assert_eq!(e[&1414].parent, Some(947));
        for (id, m) in &e {
            assert!(m.it.len() > 60 && m.en.len() > 60, "{id} has a story in both languages");
            assert!(m.kind == MAP_WORLD || m.parent.is_some_and(|p| e.contains_key(&p)), "{id}'s parent is in the Atlas");
            assert!(!m.it.contains('|') && !m.en.contains('|'), "{id}: plain text");
        }
    }
}
