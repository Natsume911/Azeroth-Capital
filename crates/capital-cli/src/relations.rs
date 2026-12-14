//! `capital market-data relations`: what links the website's items, written
//! as `relations.json.gz` beside the market data (format in
//! `docs/MARKET-DATA.md`):
//!
//! * recipes from Blizzard's official API ([`capital_sources::recipes`]):
//!   what makes an item and what it is used in;
//! * the world catalogue of Efficient Games' EG Link data set (CC BY 4.0),
//!   merged across game builds the way the app merges it
//!   ([`capital_engine::world::merge`]): the merchants that sell an item,
//!   what drops it (creatures, nodes, fishing, containers) with the chance
//!   the counts allow, and the zones where it drops most.
//!
//! The world files are kept in a cache folder between runs: the index is
//! asked each run, a file only when its record count or day changed.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::path::Path;

use serde::{Deserialize, Serialize};

use capital_core::world::{drop_chance, gathering_of_spell, WorldCatalogue};
use capital_core::ItemId;
use capital_sources::eglink;
use capital_sources::http::HttpClient;
use capital_sources::recipes::Recipe;

/// Relations format version.
pub const VERSION: u32 = 1;
/// Most merchants, drop sources and farming zones kept per item.
pub const MAX_SOLD: usize = 5;
pub const MAX_DROPS: usize = 8;
pub const MAX_ZONES: usize = 3;
/// Loot windows below which a source says too little to be listed.
pub const MIN_WINDOWS: u64 = 5;

/// A merchant's offer: (merchant npc, price, units a purchase, map, side).
pub type Sold = (u32, i64, u32, Option<u32>, Option<String>);
/// A drop: (kind, id, map, chance, drops, windows, gathering profession).
pub type Drop = (String, u32, Option<u32>, Option<f64>, u64, u64, Option<String>);

/// A world data file: (build, dataset, body).
pub type WorldFile = (String, String, String);

/// One recipe in the file.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct RecipeOut {
    /// Name, profession, category.
    pub n: String,
    pub p: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub c: Option<String>,
    /// The item made.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub i: Option<ItemId>,
    /// Units made: [least, most].
    pub q: (u32, u32),
    /// Reagents: [[item, units], …].
    pub r: Vec<(ItemId, u32)>,
}

/// The names the entries point to.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Names {
    pub npc: BTreeMap<u32, String>,
    pub object: BTreeMap<u32, String>,
    pub zone: BTreeMap<u32, String>,
    /// Items the recipes name (made or used), as the recipe documents give them.
    #[serde(default)]
    pub item: BTreeMap<u32, String>,
}

/// `relations.json`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Relations {
    pub version: u32,
    pub updated: String,
    /// The world data's credit (its licence asks for it).
    pub credit: String,
    /// The newest game build of the world data.
    #[serde(default)]
    pub build: Option<String>,
    pub recipes: BTreeMap<u32, RecipeOut>,
    pub names: Names,
    /// Per item: [[merchant npc, price, units a purchase, map or null, side or null], …], cheapest first.
    pub sold: BTreeMap<ItemId, Vec<Sold>>,
    /// Per item: [[kind, id, map or null, chance or null, drops, windows, gathering or null], …],
    /// the likeliest first; kind `npc`, `object`, `fishing` (id: the map) or `item` (a container).
    pub drops: BTreeMap<ItemId, Vec<Drop>>,
    /// Per item: the zones (map ids) where it was seen dropping most.
    pub farm: BTreeMap<ItemId, Vec<u32>>,
}

impl Relations {
    /// The recipes kept, as [`capital_sources::recipes`] reads them (a
    /// run's cache for the next).
    pub fn known_recipes(&self) -> BTreeMap<u32, Recipe> {
        self.recipes
            .iter()
            .map(|(id, r)| {
                let names = r.i.into_iter().chain(r.r.iter().map(|(i, _)| *i)).filter_map(|i| self.names.item.get(&i).map(|n| (i, n.clone()))).collect();
                (*id, Recipe { name: r.n.clone(), profession: r.p.clone(), category: r.c.clone(), item: r.i, made: r.q, reagents: r.r.clone(), names })
            })
            .collect()
    }
}

/// Builds the file. `items`: the website's items (only what touches them
/// is kept); `None` keeps everything.
pub fn build(world: &WorldCatalogue, build: Option<String>, recipes: &BTreeMap<u32, Recipe>, zones: &HashMap<u32, String>, items: Option<&BTreeSet<ItemId>>, updated: String) -> Relations {
    let wanted = |i: ItemId| items.map_or(true, |s| s.contains(&i));
    let mut out = Relations { version: VERSION, updated, credit: eglink::CREDIT_EN.to_string(), build, ..Default::default() };

    for (id, r) in recipes {
        if r.reagents.is_empty() || !(r.item.is_some_and(wanted) || r.reagents.iter().any(|(i, _)| wanted(*i))) {
            continue;
        }
        out.recipes.insert(*id, RecipeOut { n: r.name.clone(), p: r.profession.clone(), c: r.category.clone(), i: r.item, q: r.made, r: r.reagents.clone() });
        out.names.item.extend(r.names.iter().map(|(i, n)| (*i, n.clone())));
    }

    // Merchants.
    let merchants: HashMap<u32, &capital_core::world::CatalogueMerchant> = world.merchants.iter().map(|m| (m.npc_id, m)).collect();
    let mut sold: BTreeMap<ItemId, Vec<Sold>> = BTreeMap::new();
    for o in &world.offers {
        if !wanted(o.item_id) {
            continue;
        }
        let (Some((_, price)), Some(m)) = (o.price_at(None), merchants.get(&o.npc_id)) else { continue };
        sold.entry(o.item_id).or_default().push((o.npc_id, price, o.stack.max(1), m.map_id, m.side.clone()));
    }
    for list in sold.values_mut() {
        // The cheapest a unit first; one merchant once.
        list.sort_by(|a, b| (a.1 as f64 / a.2 as f64).total_cmp(&(b.1 as f64 / b.2 as f64)).then(a.0.cmp(&b.0)));
        list.dedup_by_key(|e| e.0);
        list.truncate(MAX_SOLD);
        for e in list.iter() {
            if let Some(m) = merchants.get(&e.0) {
                out.names.npc.insert(e.0, m.name.clone());
            }
            if let Some(map) = e.3 {
                note_zone(&mut out.names, zones, map);
            }
        }
    }
    out.sold = sold;

    // Drops.
    let sources: HashMap<&str, &capital_core::world::CatalogueSource> = world.sources.iter().map(|s| (s.key.as_str(), s)).collect();
    let creatures: HashMap<u32, &str> = world.creatures.iter().map(|c| (c.npc_id, c.name.as_str())).collect();
    let objects: HashMap<u32, &str> = world.objects.iter().map(|(id, n)| (*id, n.as_str())).collect();
    let mut drops: BTreeMap<ItemId, Vec<Drop>> = BTreeMap::new();
    let mut by_zone: BTreeMap<ItemId, BTreeMap<u32, u64>> = BTreeMap::new();
    for d in &world.drops {
        if d.quest || d.drops == 0 || d.windows < MIN_WINDOWS || !wanted(d.item_id) {
            continue;
        }
        let Some(s) = sources.get(d.source.as_str()) else { continue };
        // A container is shown only when the site knows its name.
        if s.kind == "item" && !wanted(s.id) {
            continue;
        }
        let map = match s.kind.as_str() {
            "fishing" => Some(s.id),
            "item" => None,
            _ => s.spot().map(|(m, ..)| m),
        };
        let c = drop_chance(d.drops, d.windows, s.looked, s.empty);
        let chance = c.shown.then(|| (c.chance * 10_000.0).round() / 10_000.0);
        let gathering = s.spell.and_then(gathering_of_spell).map(str::to_string);
        drops.entry(d.item_id).or_default().push((s.kind.clone(), s.id, map, chance, d.drops, d.windows, gathering));
        if let Some(m) = map {
            *by_zone.entry(d.item_id).or_default().entry(m).or_default() += d.drops;
        }
    }
    for list in drops.values_mut() {
        // The likeliest first: a shown chance, then the share of windows.
        list.sort_by(|a, b| {
            let pa = a.3.unwrap_or(a.4 as f64 / a.5.max(1) as f64);
            let pb = b.3.unwrap_or(b.4 as f64 / b.5.max(1) as f64);
            pb.total_cmp(&pa).then(b.5.cmp(&a.5)).then(a.1.cmp(&b.1))
        });
        // Several spawns of one node or creature in one zone (ids apart,
        // same name) are one line: the likeliest is kept.
        let mut seen = HashSet::new();
        list.retain(|e| {
            let name = match e.0.as_str() {
                "npc" => creatures.get(&e.1).map(|n| n.to_string()),
                "object" => objects.get(&e.1).map(|n| n.to_string()),
                _ => None,
            };
            seen.insert((e.0.clone(), name.unwrap_or_else(|| e.1.to_string()), e.2))
        });
        list.truncate(MAX_DROPS);
        for e in list.iter() {
            match e.0.as_str() {
                "npc" => {
                    if let Some(n) = creatures.get(&e.1) {
                        out.names.npc.insert(e.1, n.to_string());
                    }
                }
                "object" => {
                    if let Some(n) = objects.get(&e.1) {
                        out.names.object.insert(e.1, n.to_string());
                    }
                }
                _ => {}
            }
            if let Some(m) = e.2 {
                note_zone(&mut out.names, zones, m);
            }
        }
    }
    out.drops = drops;
    for (item, zones_seen) in by_zone {
        let mut z: Vec<(u32, u64)> = zones_seen.into_iter().collect();
        z.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
        let list: Vec<u32> = z.into_iter().take(MAX_ZONES).map(|(m, _)| m).collect();
        for m in &list {
            note_zone(&mut out.names, zones, *m);
        }
        out.farm.insert(item, list);
    }
    out
}

fn note_zone(names: &mut Names, zones: &HashMap<u32, String>, map: u32) {
    if let Some(z) = zones.get(&map).filter(|z| !z.trim().is_empty()) {
        names.zone.insert(map, z.clone());
    }
}

/// What the world cache holds of one file.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
struct Kept {
    records: u64,
    collected: Option<String>,
}

/// The world catalogue's files: the index, then each file not in `cache`
/// (or whose count or day changed), kept there trimmed. Returns every
/// file's (build, dataset, body) and how many were downloaded.
pub fn world_files(http: &dyn HttpClient, cache: &Path) -> Result<(Vec<WorldFile>, usize), String> {
    world_files_of(http, cache, &eglink::DATASETS)
}

/// [`world_files`] of `datasets` (the guides add
/// [`eglink::ENCOUNTERS`]).
pub fn world_files_of(http: &dyn HttpClient, cache: &Path, datasets: &[&str]) -> Result<(Vec<WorldFile>, usize), String> {
    std::fs::create_dir_all(cache).map_err(|e| format!("{}: {e}", cache.display()))?;
    let manifest_path = cache.join("manifest.json");
    let mut manifest: BTreeMap<String, Kept> = std::fs::read(&manifest_path).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default();
    let index = eglink::fetch_index_of(http, datasets).map_err(|e| format!("world data index: {e}"))?;
    let mut files = Vec::new();
    let mut fetched = 0;
    for f in &index {
        if !eglink::is_build(&f.build) || !datasets.contains(&f.dataset.as_str()) {
            continue;
        }
        let key = format!("{}/{}", f.build, f.dataset);
        let path = cache.join(&f.build).join(format!("{}.json", f.dataset));
        let same = manifest.get(&key).is_some_and(|k| k.records == f.records && k.collected == f.collected);
        let body = match (same, std::fs::read_to_string(&path)) {
            (true, Ok(b)) => b,
            _ => {
                let raw = eglink::fetch_file(http, &f.build, &f.dataset).map_err(|e| format!("world data {key}: {e}"))?;
                let body = eglink::trimmed(&raw, &f.dataset).map_err(|e| format!("world data {key}: {e}"))?;
                std::fs::create_dir_all(path.parent().expect("a file in a build folder")).map_err(|e| e.to_string())?;
                std::fs::write(&path, &body).map_err(|e| format!("{}: {e}", path.display()))?;
                manifest.insert(key, Kept { records: f.records, collected: f.collected.clone() });
                fetched += 1;
                body
            }
        };
        files.push((f.build.clone(), f.dataset.clone(), body));
    }
    std::fs::write(&manifest_path, serde_json::to_vec(&manifest).map_err(|e| e.to_string())?).map_err(|e| format!("{}: {e}", manifest_path.display()))?;
    Ok((files, fetched))
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::world::{CatalogueCreature, CatalogueDrop, CatalogueMerchant, CatalogueOffer, CatalogueSource};

    fn world() -> WorldCatalogue {
        WorldCatalogue {
            merchants: vec![
                CatalogueMerchant { npc_id: 1, name: "Alchemy Supplies".into(), side: Some("alliance".into()), map_id: Some(1453), ..Default::default() },
                CatalogueMerchant { npc_id: 2, name: "Trade Goods".into(), map_id: Some(1454), ..Default::default() },
            ],
            offers: vec![
                CatalogueOffer { npc_id: 1, item_id: 3371, costs: vec![(4, 4), (5, 4)], stack: 1, ..Default::default() },
                CatalogueOffer { npc_id: 2, item_id: 3371, costs: vec![(4, 3)], stack: 1, ..Default::default() },
                CatalogueOffer { npc_id: 2, item_id: 9999, costs: vec![(4, 100)], stack: 1, ..Default::default() },
            ],
            sources: vec![
                CatalogueSource { key: "object:1617|spell:2366".into(), kind: "object".into(), id: 1617, spell: Some(2366), windows: 400, positions: vec![(1429, 40.0, 50.0), (1429, 41.0, 50.0)], ..Default::default() },
                CatalogueSource { key: "npc:30".into(), kind: "npc".into(), id: 30, windows: 300, looked: 300, empty: 30, positions: vec![(1429, 10.0, 10.0)], ..Default::default() },
                CatalogueSource { key: "npc:31".into(), kind: "npc".into(), id: 31, windows: 3, positions: vec![(1436, 1.0, 1.0)], ..Default::default() },
                CatalogueSource { key: "object:1618|spell:2366".into(), kind: "object".into(), id: 1618, spell: Some(2366), windows: 50, positions: vec![(1429, 60.0, 50.0)], ..Default::default() },
                CatalogueSource { key: "item:4632".into(), kind: "item".into(), id: 4632, windows: 40, ..Default::default() },
            ],
            drops: vec![
                CatalogueDrop { source: "object:1617|spell:2366".into(), item_id: 2447, drops: 390, quantity: 900, windows: 400, quest: false },
                CatalogueDrop { source: "npc:30".into(), item_id: 2447, drops: 6, quantity: 6, windows: 300, quest: false },
                CatalogueDrop { source: "npc:31".into(), item_id: 2447, drops: 2, quantity: 2, windows: 3, quest: false },
                CatalogueDrop { source: "object:1618|spell:2366".into(), item_id: 2447, drops: 50, quantity: 100, windows: 50, quest: false },
                CatalogueDrop { source: "item:4632".into(), item_id: 2447, drops: 20, quantity: 20, windows: 40, quest: false },
                CatalogueDrop { source: "npc:30".into(), item_id: 5000, drops: 9, quantity: 9, windows: 300, quest: true },
            ],
            creatures: vec![CatalogueCreature { npc_id: 30, name: "Forest Spider".into(), ..Default::default() }],
            objects: vec![(1617, "Peacebloom".into()), (1618, "Peacebloom".into())],
            ..Default::default()
        }
    }

    fn recipes() -> BTreeMap<u32, Recipe> {
        let mut r = BTreeMap::new();
        r.insert(2330, Recipe {
            name: "Minor Healing Potion".into(),
            profession: "Alchemy".into(),
            category: Some("Potions".into()),
            item: Some(118),
            made: (1, 1),
            reagents: vec![(2447, 1), (765, 1), (3371, 1)],
            names: [(118, "Minor Healing Potion".to_string()), (3371, "Empty Vial".to_string())].into_iter().collect(),
        });
        r.insert(9, Recipe { name: "Unrelated".into(), profession: "Tailoring".into(), item: Some(4), made: (1, 1), reagents: vec![(5, 1)], ..Default::default() });
        r
    }

    fn zones() -> HashMap<u32, String> {
        [(1429, "Elwynn Forest".to_string()), (1453, "Stormwind City".to_string())].into_iter().collect()
    }

    #[test]
    fn keeps_what_touches_the_sites_items() {
        let items: BTreeSet<ItemId> = [118, 2447, 3371].into_iter().collect();
        let rel = build(&world(), Some("1.60.1.70399".into()), &recipes(), &zones(), Some(&items), "2026-12-14T15:00:00Z".into());
        assert_eq!(rel.recipes.keys().copied().collect::<Vec<_>>(), vec![2330], "only recipes touching the items");
        assert_eq!(rel.recipes[&2330].r, vec![(2447, 1), (765, 1), (3371, 1)]);
        // Merchants: the cheapest first, names and zones noted.
        let sold = &rel.sold[&3371];
        assert_eq!(sold.iter().map(|s| (s.0, s.1)).collect::<Vec<_>>(), vec![(2, 3), (1, 4)]);
        assert_eq!(rel.names.npc[&1], "Alchemy Supplies");
        assert_eq!(rel.names.zone.get(&1453).map(String::as_str), Some("Stormwind City"));
        assert!(!rel.sold.contains_key(&9999), "an item off the site is left out");
        // Drops: the node first (gathering named; its second spawn in the
        // same zone one line with it), the spider with its chance; the source
        // with 3 windows, the quest drop and a container off the site left out.
        let d = &rel.drops[&2447];
        assert_eq!(d.len(), 2, "{d:?}");
        assert_eq!((d[0].0.as_str(), d[0].2, d[0].6.as_deref()), ("object", Some(1429), Some("herbalism")));
        assert!(d[0].3.is_some_and(|c| c > 0.9));
        assert_eq!((d[1].0.as_str(), d[1].1), ("npc", 30));
        assert_eq!(rel.names.object.values().collect::<Vec<_>>(), vec!["Peacebloom"], "the spawn kept is named, the other left out");
        assert_eq!(rel.names.npc[&30], "Forest Spider");
        assert!(!rel.drops.contains_key(&5000), "a quest drop is no place to farm");
        assert_eq!(rel.farm[&2447], vec![1429]);
        assert_eq!(rel.credit, eglink::CREDIT_EN);
        // The recipes read back as the cache.
        assert_eq!(rel.known_recipes()[&2330], recipes()[&2330], "a run's recipes, names included, are the next run's cache");
        assert_eq!(rel.names.item.get(&3371).map(String::as_str), Some("Empty Vial"));
        assert!(!rel.names.item.contains_key(&4), "names only for the recipes kept");
    }

    #[test]
    fn without_items_everything_is_kept() {
        let rel = build(&world(), None, &recipes(), &zones(), None, String::new());
        assert_eq!(rel.recipes.len(), 2);
        assert!(rel.sold.contains_key(&9999));
    }
}
