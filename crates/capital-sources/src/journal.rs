//! The game's Adventure Guide (Encounter Journal), from Blizzard's Game Data
//! API: every dungeon and raid of the game with Blizzard's own description
//! and its official picture, for the Atlas.
//!
//! Endpoints (static namespace):
//! * `GET /data/wow/journal-expansion/index` — the tiers (`Classic`, …);
//! * `GET /data/wow/journal-expansion/{id}` — a tier's dungeons and raids;
//! * `GET /data/wow/journal-instance/{id}` — name, description, location,
//!   minimum level, category;
//! * `GET /data/wow/media/journal-instance/{id}` — its `tile` picture on
//!   Blizzard's image service.
//!
//! WoW Forever's own namespace (`static-forever-{region}`) is asked first:
//! its guide, if it has one, is Forever's own. Otherwise the main game's
//! (`static-{region}`), its Classic tier only: the dungeons and raids of
//! the world Forever is built on. Pictures are kept only when they are
//! Blizzard's own image service's (the app shows them from there).

use serde::Deserialize;

use crate::blizzard::{schema, AccessToken, Blizzard};
use crate::Result;

/// The most instances read from one tier.
const MAX_INSTANCES: usize = 80;
/// The longest description kept.
const MAX_TEXT: usize = 1_200;

/// A dungeon or raid of the Adventure Guide.
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct JournalInstance {
    pub id: u32,
    /// In the language asked for.
    pub name: String,
    pub description: String,
    /// Where it is (a zone's name), in the language asked for and in English.
    pub location: Option<String>,
    pub location_en: Option<String>,
    pub raid: bool,
    pub min_level: Option<u32>,
    /// Its picture on Blizzard's image service.
    pub tile: Option<String>,
    /// The game's map of the instance (the world catalogue's dungeon map).
    #[serde(default)]
    pub map: Option<u32>,
    /// The namespace it came from: Forever's own guide, or the main game's.
    pub namespace: String,
}

#[derive(Deserialize)]
struct Named {
    id: u32,
    #[serde(default)]
    name: Option<String>,
}

#[derive(Deserialize)]
struct Index {
    #[serde(default)]
    tiers: Vec<Named>,
}

#[derive(Deserialize)]
struct Tier {
    #[serde(default)]
    dungeons: Vec<Named>,
    #[serde(default)]
    raids: Vec<Named>,
}

#[derive(Deserialize)]
struct Category {
    #[serde(rename = "type")]
    kind: String,
}

#[derive(Deserialize)]
struct Instance {
    id: u32,
    name: String,
    #[serde(default)]
    description: Option<String>,
    #[serde(default)]
    location: Option<Named>,
    #[serde(default)]
    minimum_level: Option<u32>,
    #[serde(default)]
    category: Option<Category>,
    #[serde(default)]
    map: Option<Named>,
}

#[derive(Deserialize)]
struct Asset {
    key: String,
    value: String,
}

#[derive(Deserialize)]
struct Media {
    #[serde(default)]
    assets: Vec<Asset>,
}

/// Plain text: no control characters, no markup, bounded.
fn plain(s: &str, max: usize) -> String {
    let s = s.replace("\r\n", " ").replace('\n', " ");
    capital_core::item::clean_text(&s, max).replace('|', "").trim().to_string()
}

/// Only pictures of Blizzard's own image service, over HTTPS, with a plain
/// path.
pub fn blizzard_picture(url: &str) -> Option<String> {
    let rest = url.strip_prefix("https://render.worldofwarcraft.com/")?;
    let ok = !rest.is_empty()
        && rest.len() < 200
        && rest.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '/' | '-' | '_' | '.'))
        && !rest.contains("..")
        && (rest.ends_with(".jpg") || rest.ends_with(".png"));
    ok.then(|| url.to_string())
}

pub fn parse_index(body: &[u8]) -> Result<Vec<(u32, String)>> {
    let i: Index = serde_json::from_slice(body).map_err(|e| schema(format!("journal tiers: {e}")))?;
    Ok(i.tiers.into_iter().map(|t| (t.id, plain(&t.name.unwrap_or_default(), 60))).collect())
}

pub fn parse_tier(body: &[u8]) -> Result<Vec<(u32, bool)>> {
    let t: Tier = serde_json::from_slice(body).map_err(|e| schema(format!("journal tier: {e}")))?;
    Ok(t.dungeons.iter().map(|d| (d.id, false)).chain(t.raids.iter().map(|r| (r.id, true))).take(MAX_INSTANCES).collect())
}

pub fn parse_instance(body: &[u8]) -> Result<JournalInstance> {
    let i: Instance = serde_json::from_slice(body).map_err(|e| schema(format!("journal instance: {e}")))?;
    Ok(JournalInstance {
        id: i.id,
        name: plain(&i.name, 80),
        description: plain(i.description.as_deref().unwrap_or(""), MAX_TEXT),
        location: i.location.and_then(|l| l.name).map(|n| plain(&n, 80)).filter(|n| !n.is_empty()),
        location_en: None,
        raid: i.category.is_some_and(|c| c.kind == "RAID"),
        min_level: i.minimum_level.filter(|l| (1..=100).contains(l)),
        tile: None,
        map: i.map.map(|m| m.id).filter(|id| *id > 0),
        namespace: String::new(),
    })
}

pub fn parse_media(body: &[u8]) -> Result<Option<String>> {
    let m: Media = serde_json::from_slice(body).map_err(|e| schema(format!("journal media: {e}")))?;
    Ok(m.assets.iter().find(|a| a.key == "tile").and_then(|a| blizzard_picture(&a.value)))
}

impl Blizzard<'_> {
    fn journal_get(&self, token: &AccessToken, path: &str, namespace: &str, locale: &str) -> Result<Option<Vec<u8>>> {
        let resp = self.get(token, path, namespace, &[("locale", locale)], None)?;
        Ok((resp.status == 200).then_some(resp.body))
    }

    /// Every dungeon and raid of the Adventure Guide, with names and
    /// descriptions in `locale` (`it_IT`, `en_US`) and where each is in
    /// English too (to place it in the Atlas). Forever's own guide when it
    /// has one, else the main game's Classic tier.
    pub fn journal(&self, token: &AccessToken, locale: &str) -> Result<Vec<JournalInstance>> {
        let forever = self.static_namespace();
        let main = format!("static-{}", self.region);
        for namespace in [forever.as_str(), main.as_str()] {
            let Some(index) = self.journal_get(token, "/data/wow/journal-expansion/index", namespace, "en_US")? else { continue };
            let tiers = parse_index(&index)?;
            // Forever's guide is all its own; in the main game's, the
            // Classic tier only.
            let picked: Vec<u32> = if namespace == forever {
                tiers.iter().map(|t| t.0).collect()
            } else {
                tiers.iter().filter(|t| t.1 == "Classic").map(|t| t.0).take(1).collect()
            };
            let mut ids: Vec<(u32, bool)> = Vec::new();
            for tier in picked {
                if let Some(body) = self.journal_get(token, &format!("/data/wow/journal-expansion/{tier}"), namespace, "en_US")? {
                    ids.extend(parse_tier(&body)?);
                }
            }
            ids.truncate(MAX_INSTANCES);
            if ids.is_empty() {
                continue;
            }
            let mut out = Vec::with_capacity(ids.len());
            for (id, raid) in ids {
                let Some(body) = self.journal_get(token, &format!("/data/wow/journal-instance/{id}"), namespace, locale)? else { continue };
                let mut inst = parse_instance(&body)?;
                inst.raid |= raid;
                inst.location_en = if locale == "en_US" {
                    inst.location.clone()
                } else {
                    match self.journal_get(token, &format!("/data/wow/journal-instance/{id}"), namespace, "en_US")? {
                        Some(en) => parse_instance(&en)?.location,
                        None => None,
                    }
                };
                if let Some(media) = self.journal_get(token, &format!("/data/wow/media/journal-instance/{id}"), namespace, "en_US")? {
                    inst.tile = parse_media(&media)?;
                }
                inst.namespace = namespace.to_string();
                out.push(inst);
            }
            return Ok(out);
        }
        Ok(Vec::new())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_guide_and_keeps_only_blizzards_pictures() {
        let tiers = parse_index(br#"{"tiers":[{"key":{"href":"x"},"name":"Classic","id":68},{"name":"Burning Crusade","id":70}]}"#).unwrap();
        assert_eq!(tiers, vec![(68, "Classic".to_string()), (70, "Burning Crusade".to_string())]);
        let ids = parse_tier(br#"{"id":68,"dungeons":[{"name":"Deadmines","id":63}],"raids":[{"name":"Molten Core","id":741}]}"#).unwrap();
        assert_eq!(ids, vec![(63, false), (741, true)]);
        let i = parse_instance(
            "{\"id\":63,\"name\":\"Miniere della Morte\",\"description\":\"Un tempo\\nminiera |cffff0000d'oro\\u001b[2J\",\"location\":{\"name\":\"Marche Occidentali\",\"id\":40},\"minimum_level\":10,\"category\":{\"type\":\"DUNGEON\"}}".as_bytes(),
        )
        .unwrap();
        assert_eq!((i.id, i.name.as_str(), i.location.as_deref(), i.min_level, i.raid), (63, "Miniere della Morte", Some("Marche Occidentali"), Some(10), false));
        assert!(!i.description.contains('\n') && !i.description.contains('|') && !i.description.chars().any(char::is_control), "{:?}", i.description);
        let raid = parse_instance(br#"{"id":741,"name":"Molten Core","category":{"type":"RAID"},"minimum_level":500,"map":{"name":"Molten Core","id":409}}"#).unwrap();
        assert!(raid.raid && raid.min_level.is_none() && raid.location.is_none());
        assert_eq!(raid.map, Some(409), "the instance's map");
        assert_eq!(parse_media(br#"{"assets":[{"key":"tile","value":"https://render.worldofwarcraft.com/us/zones/deadmines-small.jpg"}],"id":63}"#).unwrap().as_deref(), Some("https://render.worldofwarcraft.com/us/zones/deadmines-small.jpg"));
        for bad in ["http://render.worldofwarcraft.com/us/zones/a.jpg", "https://evil.test/a.jpg", "https://render.worldofwarcraft.com/../x.jpg", "https://render.worldofwarcraft.com/us/a.svg", "https://render.worldofwarcraft.com@evil.test/a.jpg"] {
            assert_eq!(blizzard_picture(bad), None, "{bad}");
        }
    }
}
