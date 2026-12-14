//! Efficient Games' EG Link output data set for World of Warcraft: Forever
//! (https://github.com/JIVESCORP/eg-link-output-wowf): what players' EG
//! Link addon recorded as they played, combined once a day by Efficient
//! Games and published under CC BY 4.0. Read here: merchants and what they
//! sell at each standing, trainers and what they teach, what creatures,
//! nodes, chests, fishing spots and containers drop (with the counts the
//! chances come from), creatures' levels and kinds, and the English names
//! of creatures and objects.
//!
//! Layout: `data/index.json` lists every product, client build and dataset
//! with its record count and the last day collected; each build's files are
//! `data/wowf/<build>/<dataset>.json`. Fair use: the engine asks the index
//! at most once a day and downloads only the files whose count or day
//! changed, one at a time; requests carry a generic User-Agent
//! ([`USER_AGENT`]) and nothing about the player.
//!
//! Licence: the data is CC BY 4.0; the app credits it as [`CREDIT_EN`] /
//! [`CREDIT_IT`] wherever it is shown, and says it was changed (selected
//! and merged across builds). Game content (names) belongs to Blizzard
//! Entertainment. The data set holds no personal data.
//!
//! Every type here reads the files' shapes leniently (unknown fields are
//! ignored, missing ones take their default) and keeps only the fields the
//! app uses: the same types, written back as JSON, are what the store keeps
//! of each build ([`trim`] drops what is not used).

use std::collections::BTreeMap;

use serde::de::DeserializeOwned;
use serde::{Deserialize, Deserializer, Serialize};

use crate::http::{HttpClient, HttpRequest};
use crate::{check_url, Result, SourceError};

const SERVICE: &str = "Efficient Games";
/// Where the files are read from.
pub const BASE: &str = "https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data";
/// The product code of World of Warcraft: Forever in the data set.
pub const PRODUCT: &str = "wowf";
/// The page the credit links to.
pub const HOME: &str = "https://efficient.games";
/// The data set's repository (its licence and documentation).
pub const REPOSITORY: &str = "https://github.com/JIVESCORP/eg-link-output-wowf";
/// The credit shown wherever the data is (the licence asks for it and for
/// saying the data was changed).
pub const CREDIT_IT: &str = "Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco";
pub const CREDIT_EN: &str = "World data: Efficient Games (CC BY 4.0), selected and merged across game builds";
/// A generic User-Agent: no project, player or character name.
pub const USER_AGENT: &str = "Mozilla/5.0 (compatible)";
/// The datasets read, as the index names them.
pub const DATASETS: [&str; 7] = ["vendors", "trainers", "loot", "creatures", "npcs", "creature_details.enUS", "object_details.enUS"];
/// The dungeon and raid bosses (the instance each was killed in): read
/// only by the website's guides (`capital market-data guides`), not by
/// the app.
pub const ENCOUNTERS: &str = "encounters";
/// The largest index accepted.
const INDEX_MAX_BODY: usize = 4 * 1024 * 1024;
/// The largest dataset file accepted (the biggest is a few MB).
const FILE_MAX_BODY: usize = 48 * 1024 * 1024;
/// The files' shape this version reads.
const SCHEMA: u64 = 1;

/// One file of the index.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct IndexFile {
    pub build: String,
    pub dataset: String,
    pub records: u64,
    /// The newest day of the contributions it holds (`YYYY-MM-DD`).
    pub collected: Option<String>,
}

/// Whether a text is a client build as the data set names its folders
/// (`1.60.1.71346`): numbers and dots, nothing else.
pub fn is_build(build: &str) -> bool {
    !build.is_empty() && build.len() <= 24 && build.split('.').all(|p| !p.is_empty() && p.len() <= 9 && p.bytes().all(|b| b.is_ascii_digit()))
}

/// The address of one file.
pub fn file_url(build: &str, dataset: &str) -> Option<String> {
    (is_build(build) && (DATASETS.contains(&dataset) || dataset == ENCOUNTERS)).then(|| format!("{BASE}/{PRODUCT}/{build}/{dataset}.json"))
}

fn get(http: &dyn HttpClient, url: &str, max_body: usize, what: &str) -> Result<Vec<u8>> {
    check_url(url)?;
    let resp = http.send(&HttpRequest::get(url).max_body(max_body).header("User-Agent", USER_AGENT).header("Accept-Encoding", "gzip"))?;
    if resp.status != 200 {
        return Err(SourceError::Status { service: SERVICE, status: resp.status, what: what.to_string() });
    }
    Ok(resp.body)
}

fn schema(detail: impl Into<String>) -> SourceError {
    SourceError::Schema { service: SERVICE, detail: detail.into() }
}

/// Reads `data/index.json`: the files of [`PRODUCT`] this app reads.
pub fn parse_index(body: &[u8]) -> Result<Vec<IndexFile>> {
    parse_index_of(body, &DATASETS)
}

/// Reads `data/index.json`: the files of [`PRODUCT`] of `datasets`.
pub fn parse_index_of(body: &[u8], datasets: &[&str]) -> Result<Vec<IndexFile>> {
    #[derive(Deserialize)]
    struct Entry {
        #[serde(default)]
        records: u64,
        #[serde(default, rename = "lastCollectedOn")]
        last: Option<String>,
    }
    #[derive(Deserialize)]
    struct Index {
        #[serde(default, rename = "schemaVersion")]
        schema: Option<u64>,
        #[serde(default)]
        products: BTreeMap<String, BTreeMap<String, BTreeMap<String, serde_json::Value>>>,
    }
    let index: Index = serde_json::from_slice(body).map_err(|e| schema(format!("index: {e}")))?;
    if index.schema.is_some_and(|s| s != SCHEMA) {
        return Err(schema("index: a schema this version cannot read"));
    }
    let mut out = Vec::new();
    for (build, files) in index.products.get(PRODUCT).into_iter().flatten() {
        if !is_build(build) {
            continue;
        }
        for dataset in datasets {
            let Some(e) = files.get(*dataset).and_then(|v| serde_json::from_value::<Entry>(v.clone()).ok()) else { continue };
            out.push(IndexFile { build: build.clone(), dataset: dataset.to_string(), records: e.records, collected: e.last.filter(|d| d.len() == 10) });
        }
    }
    Ok(out)
}

/// Downloads the index.
pub fn fetch_index(http: &dyn HttpClient) -> Result<Vec<IndexFile>> {
    parse_index(&get(http, &format!("{BASE}/index.json"), INDEX_MAX_BODY, "index.json")?)
}

/// Downloads the index: the files of `datasets` ([`DATASETS`] and
/// [`ENCOUNTERS`] at most).
pub fn fetch_index_of(http: &dyn HttpClient, datasets: &[&str]) -> Result<Vec<IndexFile>> {
    parse_index_of(&get(http, &format!("{BASE}/index.json"), INDEX_MAX_BODY, "index.json")?, datasets)
}

/// Downloads one file of one build (its JSON as it is).
pub fn fetch_file(http: &dyn HttpClient, build: &str, dataset: &str) -> Result<Vec<u8>> {
    let url = file_url(build, dataset).ok_or_else(|| schema(format!("not a file this app reads: {build}/{dataset}")))?;
    get(http, &url, FILE_MAX_BODY, &format!("{build}/{dataset}"))
}

// ------------------------------------------------------------------ shapes

/// Where a player stood: `map` the game's map (`uiMap`), `x`/`y` 0–1
/// across it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Position {
    #[serde(rename = "uiMap")]
    pub map: Option<u32>,
    #[serde(rename = "mapX")]
    pub x: Option<f64>,
    #[serde(rename = "mapY")]
    pub y: Option<f64>,
}

impl Position {
    /// The map and the spot in map percentages (0–100), when known.
    pub fn spot(&self) -> Option<(u32, f64, f64)> {
        let (m, x, y) = (self.map?, self.x?, self.y?);
        ((1..=1_000_000).contains(&m) && (0.0..=1.0).contains(&x) && (0.0..=1.0).contains(&y)).then_some((m, x * 100.0, y * 100.0))
    }
}

/// Positions within a tenth of a map percentage are one; at most `max`.
fn trim_positions(positions: &mut Vec<Position>, max: usize) {
    let mut seen = std::collections::HashSet::new();
    positions.retain(|p| p.spot().is_some_and(|(m, x, y)| seen.insert((m, (x * 10.0).round() as i64, (y * 10.0).round() as i64))));
    for p in positions.iter_mut() {
        p.x = p.x.map(|v| (v * 10_000.0).round() / 10_000.0);
        p.y = p.y.map(|v| (v * 10_000.0).round() / 10_000.0);
    }
    positions.truncate(max);
}

fn truthy<'de, D: Deserializer<'de>>(d: D) -> std::result::Result<bool, D::Error> {
    Ok(match serde_json::Value::deserialize(d)? {
        serde_json::Value::Bool(b) => b,
        serde_json::Value::Number(n) => n.as_f64().is_some_and(|v| v != 0.0),
        serde_json::Value::String(s) => !s.is_empty(),
        _ => false,
    })
}

fn is_false(b: &bool) -> bool {
    !*b
}

/// Prices by standing (`"4"` Neutral … `"8"` Exalted), copper.
pub type Costs = BTreeMap<String, i64>;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct VendorsFile {
    pub vendors: BTreeMap<String, Vendor>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Vendor {
    #[serde(skip_serializing)]
    pub name: Option<String>,
    #[serde(skip_serializing_if = "is_false")]
    pub repairs: bool,
    pub last_seen: Option<String>,
    pub positions: Vec<Position>,
    pub entries: BTreeMap<String, VendorEntry>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct VendorEntry {
    pub item_id: Option<u32>,
    pub stack: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub stock_max: Option<u32>,
    pub costs: Costs,
    /// Items or currencies it costs besides money (such offers are not
    /// kept).
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub cost_items: Vec<serde_json::Value>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct TrainersFile {
    pub trainers: BTreeMap<String, Trainer>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Trainer {
    /// 0 a class trainer, 2 a profession trainer (so far).
    pub trainer_type: Option<u32>,
    pub positions: Vec<Position>,
    pub services: BTreeMap<String, Service>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Service {
    pub spell_id: Option<u32>,
    /// The character level it can be learned at.
    pub level: Option<u32>,
    /// The profession skill it needs.
    pub skill_rank: Option<u32>,
    pub costs: Costs,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct LootFile {
    pub sources: BTreeMap<String, LootSource>,
    pub kills: BTreeMap<String, Kills>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct LootSource {
    pub windows: u64,
    pub items: BTreeMap<String, LootItem>,
    /// Windows with money.
    pub coins: u64,
    /// Money from windows with one source (solo), and those windows.
    pub copper: u64,
    pub copper_windows: u64,
    pub positions: Vec<Position>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct LootItem {
    /// Slots it filled.
    pub drops: u64,
    pub quantity: u64,
    /// A quest item (the data gives the quest's id or `true`).
    #[serde(deserialize_with = "truthy", skip_serializing_if = "is_false")]
    pub quest: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Kills {
    pub deaths: u64,
    pub empty: u64,
    pub unknown: u64,
    pub levels: BTreeMap<String, u64>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct CreaturesFile {
    pub creatures: BTreeMap<String, Creature>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Creature {
    pub levels: BTreeMap<String, u64>,
    /// normal, elite, rare, rareelite, worldboss…
    pub classifications: Vec<String>,
    /// What the combat logs saw of it: a creature seen only there (a
    /// dungeon's boss) has its levels there. Read, never kept: its levels
    /// move to `levels` ([`Trim`]).
    #[serde(default, rename = "combatLog", skip_serializing)]
    pub combat_log: Option<CombatLog>,
}

#[derive(Clone, Debug, Default, PartialEq, Deserialize)]
#[serde(default)]
pub struct CombatLog {
    pub levels: BTreeMap<String, u64>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct NpcsFile {
    pub npcs: BTreeMap<String, Npc>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Npc {
    /// `Alliance` or `Horde` (none: either).
    pub side: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct CreatureDetailsFile {
    pub creatures: BTreeMap<String, Detail>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct ObjectDetailsFile {
    pub objects: BTreeMap<String, Detail>,
}

/// `encounters.json`: the bosses of dungeons and raids, by encounter.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct EncountersFile {
    pub encounters: BTreeMap<String, Encounter>,
}

/// One boss encounter: its name, the instance's map (the game's map id,
/// e.g. 36 for The Deadmines), the creatures that are the boss and how
/// many kills were recorded.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Encounter {
    pub name: Option<String>,
    pub map: Option<u32>,
    pub bosses: Vec<u32>,
    pub kills: u64,
}

/// A creature's or an object's description, in English.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Detail {
    pub name: Option<String>,
    /// A creature's: 0 normal, 1 elite, 2 rare elite, 3 world boss, 4 rare,
    /// 5 trivial, 6 minus.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub classification: Option<u32>,
}

/// Drops what the app does not use from a file just read.
pub trait Trim {
    fn trim(&mut self);
}

impl Trim for VendorsFile {
    fn trim(&mut self) {
        for v in self.vendors.values_mut() {
            trim_positions(&mut v.positions, 4);
            v.entries.retain(|k, e| k.starts_with("item:") && e.item_id.is_some() && e.cost_items.is_empty() && e.costs.values().any(|c| *c > 0));
        }
    }
}

impl Trim for TrainersFile {
    fn trim(&mut self) {
        // Profession trainers only: what a class trainer teaches is no
        // recipe.
        self.trainers.retain(|_, t| t.trainer_type == Some(2));
        for t in self.trainers.values_mut() {
            trim_positions(&mut t.positions, 4);
            t.services.retain(|_, s| s.spell_id.is_some());
        }
    }
}

impl Trim for LootFile {
    fn trim(&mut self) {
        for s in self.sources.values_mut() {
            trim_positions(&mut s.positions, 400);
            s.items.retain(|k, i| k.parse::<u32>().is_ok_and(|id| id > 0) && i.drops > 0);
        }
    }
}

impl Trim for CreaturesFile {
    fn trim(&mut self) {
        for c in self.creatures.values_mut() {
            if let Some(log) = c.combat_log.take() {
                if c.levels.is_empty() {
                    c.levels = log.levels;
                }
            }
        }
    }
}

impl Trim for EncountersFile {
    fn trim(&mut self) {
        self.encounters.retain(|_, e| e.map.is_some_and(|m| m > 0) && !e.bosses.is_empty());
        for e in self.encounters.values_mut() {
            e.bosses.retain(|b| *b > 0);
            e.bosses.truncate(8);
        }
    }
}

impl Trim for NpcsFile {
    fn trim(&mut self) {
        self.npcs.retain(|_, n| n.side.is_some());
    }
}

impl Trim for CreatureDetailsFile {
    fn trim(&mut self) {
        self.creatures.retain(|_, d| d.name.as_deref().is_some_and(|n| !n.is_empty()));
    }
}

impl Trim for ObjectDetailsFile {
    fn trim(&mut self) {
        self.objects.retain(|_, d| d.name.as_deref().is_some_and(|n| !n.is_empty()));
    }
}

/// Reads a file as downloaded: its `meta` must name the dataset and a shape
/// this version reads; what is kept is trimmed ([`Trim`]).
pub fn parse<T: DeserializeOwned + Trim>(body: &[u8], dataset: &str) -> Result<T> {
    #[derive(Deserialize)]
    struct Meta {
        #[serde(default)]
        dataset: Option<String>,
        #[serde(default, rename = "schemaVersion")]
        schema: Option<u64>,
    }
    #[derive(Deserialize)]
    struct Head {
        meta: Option<Meta>,
    }
    let head: Head = serde_json::from_slice(body).map_err(|e| schema(format!("{dataset}: {e}")))?;
    if let Some(m) = head.meta {
        let base = dataset.split('.').next().unwrap_or(dataset);
        if m.dataset.as_deref().is_some_and(|d| d != base) {
            return Err(schema(format!("{dataset}: the file is another dataset")));
        }
        if m.schema.is_some_and(|s| s != SCHEMA) {
            return Err(schema(format!("{dataset}: a schema this version cannot read")));
        }
    }
    let mut value: T = serde_json::from_slice(body).map_err(|e| schema(format!("{dataset}: {e}")))?;
    value.trim();
    Ok(value)
}

/// Reads what the store kept of a file (already trimmed).
pub fn parse_kept<T: DeserializeOwned>(body: &str) -> Option<T> {
    serde_json::from_str(body).ok()
}

/// A file read and trimmed, written as the store keeps it.
pub fn trimmed(body: &[u8], dataset: &str) -> Result<String> {
    let text = match dataset {
        "vendors" => serde_json::to_string(&parse::<VendorsFile>(body, dataset)?),
        "trainers" => serde_json::to_string(&parse::<TrainersFile>(body, dataset)?),
        "loot" => serde_json::to_string(&parse::<LootFile>(body, dataset)?),
        "creatures" => serde_json::to_string(&parse::<CreaturesFile>(body, dataset)?),
        "npcs" => serde_json::to_string(&parse::<NpcsFile>(body, dataset)?),
        "creature_details.enUS" => serde_json::to_string(&parse::<CreatureDetailsFile>(body, dataset)?),
        "object_details.enUS" => serde_json::to_string(&parse::<ObjectDetailsFile>(body, dataset)?),
        ENCOUNTERS => serde_json::to_string(&parse::<EncountersFile>(body, dataset)?),
        _ => return Err(schema(format!("not a dataset this app reads: {dataset}"))),
    };
    text.map_err(|e| schema(e.to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::{HttpError, HttpResponse};
    use std::sync::Mutex;

    // Small files in the data set's shapes; the numbers are made up.
    const INDEX: &str = r#"{"attribution":"Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0.","license":"CC BY 4.0","schemaVersion":1,
      "products":{"wow_classic_beta":{"1.60.1.70009":{"loot":{"records":5}}},
        "wowf":{"1.60.1.70205":{"loot":{"lastCollectedOn":"2026-11-04","records":12,"sources":2},"quests.enUS":{"records":9}},
                "1.60.1.71346":{"vendors":{"lastCollectedOn":"2026-12-12","records":3,"sources":2},"creature_details.enUS":{"lastCollectedOn":"2026-12-12","records":40}},
                "../../evil":{"loot":{"records":1}}}}}"#;
    const VENDORS: &str = r#"{"meta":{"dataset":"vendors","schemaVersion":1,"clientBuild":"1.60.1.71346"},"vendors":{
      "225":{"name":"상인","repairs":true,"lastSeen":"2026-12-11","visits":3,"positions":[{"instance":0,"mapX":0.7369,"mapY":0.4876,"uiMap":1431,"worldX":-10594.4,"worldY":-1156.2},{"instance":0,"mapX":0.73691,"mapY":0.48762,"uiMap":1431}],
        "entries":{"item:2024":{"costs":{"5":5471,"6":5200},"itemId":2024,"name":"x","sources":1,"stack":1},
                   "item:4797":{"costs":{"5":3836},"itemId":4797,"limited":true,"stack":1,"stockMax":2},
                   "item:9999":{"costItems":[{"itemId":1,"amount":2}],"costs":{"5":10},"itemId":9999,"stack":1},
                   "currency:1":{"costs":{"5":10},"currencyId":1}}}}}"#;
    const LOOT: &str = r#"{"format":3,"meta":{"dataset":"loot","schemaVersion":1},"kills":{"npc:30":{"deaths":12,"empty":2,"unknown":0,"levels":{"5":7,"6":5}}},
      "sources":{"npc:30":{"coins":6,"copper":120,"copperWindows":5,"windows":10,"items":{"2589":{"chance":0.5,"drops":5,"quantity":7},"884":{"drops":2,"quantity":2,"quest":381},"0":{"drops":1}},
                 "positions":[{"mapX":0.41,"mapY":0.52,"uiMap":1429},{"mapX":2.0,"mapY":0.5,"uiMap":1429}]},
        "object:1617|spell:2366":{"windows":4,"items":{"765":{"drops":4,"quantity":7,"quest":true}}}}}"#;

    struct Recorded(Mutex<Vec<String>>, &'static str);
    impl HttpClient for Recorded {
        fn send(&self, r: &HttpRequest) -> std::result::Result<HttpResponse, HttpError> {
            self.0.lock().unwrap().push(r.url.clone());
            assert!(r.headers.iter().any(|(k, v)| k == "User-Agent" && v == USER_AGENT), "a generic User-Agent");
            Ok(HttpResponse { status: 200, headers: Default::default(), body: self.1.as_bytes().to_vec() })
        }
    }

    #[test]
    fn the_index_lists_the_files_read_of_forever_only() {
        let files = parse_index(INDEX.as_bytes()).unwrap();
        assert_eq!(files.len(), 3, "{files:?}");
        assert!(files.iter().all(|f| f.build.starts_with("1.60.1.") && DATASETS.contains(&f.dataset.as_str())));
        let loot = files.iter().find(|f| f.dataset == "loot").unwrap();
        assert_eq!((loot.build.as_str(), loot.records, loot.collected.as_deref()), ("1.60.1.70205", 12, Some("2026-11-04")));
        assert!(parse_index(br#"{"schemaVersion":2,"products":{}}"#).is_err(), "another schema");
        let http = Recorded(Mutex::new(vec![]), INDEX);
        assert_eq!(fetch_index(&http).unwrap().len(), 3);
        assert_eq!(http.0.lock().unwrap()[0], "https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data/index.json");
    }

    #[test]
    fn encounters_are_read_only_when_asked() {
        let index = r#"{"schemaVersion":1,"products":{"wowf":{"1.60.1.71346":{"loot":{"records":2},"encounters":{"lastCollectedOn":"2026-12-14","records":71}}}}}"#;
        assert!(parse_index(index.as_bytes()).unwrap().iter().all(|f| f.dataset != ENCOUNTERS), "the app does not read them");
        let both: Vec<&str> = DATASETS.iter().copied().chain([ENCOUNTERS]).collect();
        let files = parse_index_of(index.as_bytes(), &both).unwrap();
        assert_eq!(files.iter().map(|f| f.dataset.as_str()).collect::<Vec<_>>(), vec!["loot", "encounters"]);
        assert!(file_url("1.60.1.71346", ENCOUNTERS).is_some());
        let body = r#"{"meta":{"dataset":"encounters","schemaVersion":1},"encounters":{
          "232":{"bosses":[9017],"kills":3,"map":230,"name":"Lord Incendius","positions":[{"map":230,"uiMap":0,"x":893.95,"y":-272.64}]},
          "1":{"bosses":[],"map":36,"name":"Nobody"},"2":{"bosses":[5],"name":"Nowhere"}}}"#;
        let kept: EncountersFile = parse_kept(&trimmed(body.as_bytes(), ENCOUNTERS).unwrap()).unwrap();
        assert_eq!(kept.encounters.len(), 1, "an encounter without a boss or a map is left out");
        let e = &kept.encounters["232"];
        assert_eq!((e.name.as_deref(), e.map, e.bosses.as_slice(), e.kills), (Some("Lord Incendius"), Some(230), &[9017][..], 3));
        // A boss seen only in combat logs has its levels there.
        let creatures = r#"{"meta":{"dataset":"creatures","schemaVersion":1},"creatures":{
          "10363":{"combatLog":{"deaths":6,"levels":{"62":12}}},"30":{"levels":{"5":3},"classifications":["normal"],"combatLog":{"levels":{"9":1}}}}}"#;
        let text = trimmed(creatures.as_bytes(), "creatures").unwrap();
        assert!(!text.contains("combatLog"), "{text}");
        let kept: CreaturesFile = parse_kept(&text).unwrap();
        assert_eq!(kept.creatures["10363"].levels.keys().collect::<Vec<_>>(), vec!["62"]);
        assert_eq!(kept.creatures["30"].levels.keys().collect::<Vec<_>>(), vec!["5"], "its own levels first");
    }

    #[test]
    fn only_files_of_the_data_set_are_asked() {
        assert!(file_url("1.60.1.71346", "loot").is_some());
        assert!(file_url("../x", "loot").is_none() && file_url("1.60.1.71346", "quests.enUS").is_none() && file_url("1.60.1.71346/../../x", "loot").is_none());
        let http = Recorded(Mutex::new(vec![]), VENDORS);
        assert!(fetch_file(&http, "1.60.1.71346", "../../x").is_err());
        fetch_file(&http, "1.60.1.71346", "vendors").unwrap();
        assert!(check_url(&http.0.lock().unwrap()[0]).is_ok());
        assert!(check_url("https://raw.githubusercontent.com/JIVESCORP/other/main/data/x.json").is_err());
    }

    #[test]
    fn a_vendors_file_keeps_gold_offers_of_items() {
        let v: VendorsFile = parse(VENDORS.as_bytes(), "vendors").unwrap();
        let m = &v.vendors["225"];
        assert_eq!(m.positions.len(), 1, "the same spot once");
        assert_eq!(m.positions[0].spot().map(|(map, x, _)| (map, (x * 100.0).round() / 100.0)), Some((1431, 73.69)));
        assert_eq!(m.entries.len(), 2, "no item costs, no currencies: {:?}", m.entries.keys());
        assert_eq!(m.entries["item:4797"].stock_max, Some(2));
        assert_eq!(m.entries["item:2024"].costs["6"], 5200);
        // What the store keeps reads back alike, without the names in the contributor's language.
        let kept = trimmed(VENDORS.as_bytes(), "vendors").unwrap();
        assert!(!kept.contains("상인"));
        let back: VendorsFile = parse_kept(&kept).unwrap();
        assert_eq!(back.vendors["225"].entries, m.entries);
        assert!(parse::<VendorsFile>(LOOT.as_bytes(), "vendors").is_err(), "another dataset");
    }

    #[test]
    fn a_loot_file_keeps_counts_and_quest_items() {
        let l: LootFile = parse(LOOT.as_bytes(), "loot").unwrap();
        let s = &l.sources["npc:30"];
        assert_eq!((s.windows, s.coins, s.copper, s.copper_windows), (10, 6, 120, 5));
        assert_eq!(s.items.len(), 2, "an item id 0 is not an item");
        assert!(s.items["884"].quest && !s.items["2589"].quest);
        assert_eq!(s.positions.len(), 1, "a position off the map is dropped");
        assert!(l.sources["object:1617|spell:2366"].items["765"].quest);
        assert_eq!(l.kills["npc:30"].levels["5"], 7);
        assert!(parse::<LootFile>(br#"{"meta":{"dataset":"loot","schemaVersion":7}}"#, "loot").is_err());
    }
}
