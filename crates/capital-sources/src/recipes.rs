//! Forever's recipes from Blizzard's official API, for the website's item
//! pages (how an item is made, what it is used in).
//!
//! Endpoints (namespace `static-forever-{region}`, English texts):
//! * `GET /data/wow/profession/index` — the professions;
//! * `GET /data/wow/profession/{id}` — a profession's skill tiers;
//! * `GET /data/wow/profession/{id}/skill-tier/{tierId}` — its recipes, by
//!   category;
//! * `GET /data/wow/recipe/{id}` — a recipe: the item it makes, how many,
//!   and its reagents.
//!
//! Recipes do not change between runs: a recipe already known is not asked
//! again ([`fetch`]'s `known`). An enchant (no item made) is kept with no
//! product. Every document is read leniently: an unknown field is ignored,
//! a recipe whose document cannot be read is left out and reported.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use capital_core::item::{clean_text, MAX_NAME};
use capital_core::market::Region;
use capital_core::ItemId;

use crate::blizzard::{Blizzard, Credentials};
use crate::http::HttpClient;
use crate::marketdata::{parallel, retry, Clock, CollectOptions};
use crate::{Result, SourceError};

/// A recipe as the website shows it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Recipe {
    /// Its English name.
    pub name: String,
    /// The profession's English name (`Alchemy`).
    pub profession: String,
    /// The category of the skill tier it is listed in (`Potions`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub category: Option<String>,
    /// The item it makes (`None`: an enchant, or a recipe that makes none).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub item: Option<ItemId>,
    /// Units made by one craft: (least, most).
    pub made: (u32, u32),
    /// (item, units) used by one craft.
    pub reagents: Vec<(ItemId, u32)>,
    /// English names of the item made and the reagents, as the recipe
    /// document gives them (a vial no auction lists has no other name).
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub names: BTreeMap<ItemId, String>,
}

/// What [`fetch`] read, and what happened.
#[derive(Clone, Debug, Default)]
pub struct Fetched {
    pub recipes: BTreeMap<u32, Recipe>,
    pub report: Vec<String>,
}

/// A recipe listed by a skill tier, before its own document is read.
#[derive(Clone, Debug)]
struct Listed {
    id: u32,
    name: String,
    profession: String,
    category: Option<String>,
}

/// Every recipe of the region's catalogue: the lists each run, the
/// documents of the recipes not in `known` (those are kept as they are).
/// Fails only when no token can be had or the profession index cannot be
/// read; a profession, tier or recipe that fails is reported and skipped.
pub fn fetch(http: &dyn HttpClient, creds: &Credentials, region: Region, known: &BTreeMap<u32, Recipe>, opts: &CollectOptions, clock: &dyn Clock) -> Result<Fetched> {
    let b = Blizzard::new(http, region);
    let token = retry(opts, clock, || b.request_token(creds, clock.now()))?;
    let ns = b.static_namespace();
    let get = |path: &str| -> Result<Option<serde_json::Value>> {
        let resp = retry(opts, clock, || b.get(&token, path, &ns, &[("locale", "en_US")], None))?;
        if resp.status != 200 {
            return Ok(None);
        }
        serde_json::from_slice(&resp.body).map(Some).map_err(|e| crate::blizzard::schema(format!("{path}: {e}")))
    };
    let mut report = Vec::new();

    let index = get("/data/wow/profession/index")?.ok_or_else(|| SourceError::Unsupported("the profession index is not served".into()))?;
    let professions: Vec<(u32, String)> = index["professions"]
        .as_array()
        .map(|a| a.iter().filter_map(|p| Some((p["id"].as_u64()? as u32, text(&p["name"])?))).collect())
        .unwrap_or_default();

    let mut listed: Vec<Listed> = Vec::new();
    for (pid, pname) in &professions {
        let doc = match get(&format!("/data/wow/profession/{pid}")) {
            Ok(Some(d)) => d,
            Ok(None) => continue,
            Err(e) => {
                report.push(format!("{pname}: {e}"));
                continue;
            }
        };
        let tiers: Vec<u32> = doc["skill_tiers"].as_array().map(|a| a.iter().filter_map(|t| t["id"].as_u64().map(|v| v as u32)).collect()).unwrap_or_default();
        for tier in tiers {
            match get(&format!("/data/wow/profession/{pid}/skill-tier/{tier}")) {
                Ok(Some(t)) => listed.extend(tier_recipes(&t, pname)),
                Ok(None) => {}
                Err(e) => report.push(format!("{pname} tier {tier}: {e}")),
            }
        }
    }
    listed.sort_by_key(|l| l.id);
    listed.dedup_by_key(|l| l.id);

    let mut recipes: BTreeMap<u32, Recipe> = BTreeMap::new();
    let mut ask: Vec<Listed> = Vec::new();
    for l in listed {
        match known.get(&l.id) {
            Some(r) => {
                recipes.insert(l.id, Recipe { profession: l.profession, category: l.category.or_else(|| r.category.clone()), ..r.clone() });
            }
            None => ask.push(l),
        }
    }
    let asked = ask.len();
    let read = parallel(&ask, opts.workers, |l| get(&format!("/data/wow/recipe/{}", l.id)));
    let mut failed = 0;
    for (l, r) in ask.into_iter().zip(read) {
        match r.map(|doc| doc.map(|d| parse_recipe(&d))) {
            Ok(Some(Some(p))) => {
                recipes.insert(l.id, Recipe { name: if p.name.is_empty() { l.name } else { p.name }, profession: l.profession, category: l.category, item: p.item, made: p.made, reagents: p.reagents, names: p.names });
            }
            _ => failed += 1,
        }
    }
    report.push(format!("recipes: {} professions, {} recipes ({} read now, {} not readable)", professions.len(), recipes.len(), asked - failed, failed));
    Ok(Fetched { recipes, report })
}

fn text(v: &serde_json::Value) -> Option<String> {
    let s = match v {
        serde_json::Value::String(s) => Some(s.as_str()),
        serde_json::Value::Object(m) => ["en_US", "en_GB"].iter().find_map(|l| m.get(*l).and_then(|s| s.as_str())),
        _ => None,
    }?;
    let s = clean_text(s, MAX_NAME);
    (!s.is_empty()).then_some(s)
}

/// The recipes of a skill tier document, with their category.
fn tier_recipes(doc: &serde_json::Value, profession: &str) -> Vec<Listed> {
    let mut out = Vec::new();
    for cat in doc["categories"].as_array().into_iter().flatten() {
        let category = text(&cat["name"]);
        for r in cat["recipes"].as_array().into_iter().flatten() {
            if let Some(id) = r["id"].as_u64().filter(|v| *v > 0 && *v <= u32::MAX as u64) {
                out.push(Listed { id: id as u32, name: text(&r["name"]).unwrap_or_default(), profession: profession.to_string(), category: category.clone() });
            }
        }
    }
    out
}

/// A recipe document as read: its name, the item made, units made and
/// reagents.
#[derive(Clone, Debug, PartialEq)]
pub struct Parsed {
    pub name: String,
    pub item: Option<ItemId>,
    pub made: (u32, u32),
    pub reagents: Vec<(ItemId, u32)>,
    pub names: BTreeMap<ItemId, String>,
}

/// A recipe document; `None` when it has no reagents (nothing to show).
pub fn parse_recipe(doc: &serde_json::Value) -> Option<Parsed> {
    doc["id"].as_u64()?;
    let mut names: BTreeMap<ItemId, String> = BTreeMap::new();
    let made_by = ["crafted_item", "alliance_crafted_item", "horde_crafted_item"].iter().map(|k| &doc[*k]).find(|v| v["id"].as_u64().is_some());
    let item = made_by.and_then(|v| v["id"].as_u64()).filter(|v| *v > 0 && *v <= u32::MAX as u64).map(|v| v as ItemId);
    if let (Some(id), Some(name)) = (item, made_by.and_then(|v| text(&v["name"]))) {
        names.insert(id, name);
    }
    let q = &doc["crafted_quantity"];
    let units = |v: &serde_json::Value| v.as_f64().filter(|x| *x >= 1.0 && *x <= 1_000.0).map(|x| x.round() as u32);
    let made = match (units(&q["value"]), units(&q["minimum"]), units(&q["maximum"])) {
        (Some(v), _, _) => (v, v),
        (None, Some(lo), Some(hi)) if hi >= lo => (lo, hi),
        (None, Some(lo), _) => (lo, lo),
        _ => (1, 1),
    };
    let mut reagents: Vec<(ItemId, u32)> = Vec::new();
    for r in doc["reagents"].as_array().into_iter().flatten() {
        let id = r["reagent"]["id"].as_u64().filter(|v| *v > 0 && *v <= u32::MAX as u64);
        let n = r["quantity"].as_u64().filter(|v| *v > 0 && *v <= 1_000);
        if let (Some(id), Some(n)) = (id, n) {
            reagents.push((id as ItemId, n as u32));
            if let Some(name) = text(&r["reagent"]["name"]) {
                names.insert(id as ItemId, name);
            }
        }
    }
    if reagents.is_empty() {
        return None;
    }
    Some(Parsed { name: text(&doc["name"]).unwrap_or_default(), item, made, reagents, names })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::MockClient;
    use capital_core::Timestamp;

    struct NoWait;
    impl Clock for NoWait {
        fn now(&self) -> Timestamp {
            1_796_688_000
        }
        fn sleep_ms(&self, _ms: u64) {}
    }

    const EU: &str = "https://eu.api.blizzard.com/data/wow";

    fn mock() -> MockClient {
        let m = MockClient::new();
        m.route("https://oauth.battle.net/token", 200, r#"{"access_token":"t0k","expires_in":86400}"#);
        m.route(&format!("{EU}/profession/index?"), 200, r#"{"professions":[{"id":171,"name":"Alchemy"},{"id":333,"name":"Enchanting"},{"id":999,"name":"Broken"}]}"#);
        m.route(&format!("{EU}/profession/171?"), 200, r#"{"id":171,"skill_tiers":[{"id":2485,"name":"Alchemy"}]}"#);
        m.route(&format!("{EU}/profession/333?"), 200, r#"{"id":333,"skill_tiers":[{"id":2494}]}"#);
        m.route(&format!("{EU}/profession/999?"), 500, "{}");
        m.route(
            &format!("{EU}/profession/171/skill-tier/2485?"),
            200,
            r#"{"categories":[{"name":"Potions","recipes":[{"id":2330,"name":"Minor Healing Potion"},{"id":7179,"name":"Elixir of Water Breathing"}]},{"name":"Flasks","recipes":[{"id":17635,"name":"Flask of the Titans"}]}]}"#,
        );
        m.route(&format!("{EU}/profession/333/skill-tier/2494?"), 200, r#"{"categories":[{"name":"Bracer","recipes":[{"id":7418,"name":"Enchant Bracer - Minor Health"}]}]}"#);
        m.route(
            &format!("{EU}/recipe/2330?"),
            200,
            r#"{"id":2330,"name":"Minor Healing Potion","crafted_item":{"id":118,"name":"Minor Healing Potion"},"crafted_quantity":{"value":1.0},"reagents":[{"reagent":{"id":2447,"name":"Peacebloom"},"quantity":1},{"reagent":{"id":765,"name":{"en_US":"Silverleaf"}},"quantity":1},{"reagent":{"id":3371,"name":"Empty Vial"},"quantity":1}]}"#,
        );
        m.route(&format!("{EU}/recipe/7179?"), 200, r#"{"id":7179,"name":{"en_US":"Elixir of Water Breathing"},"crafted_item":{"id":5996},"crafted_quantity":{"minimum":1,"maximum":2},"reagents":[{"reagent":{"id":3820},"quantity":1}]}"#);
        m.route(&format!("{EU}/recipe/17635?"), 500, "{}");
        m.route(&format!("{EU}/recipe/7418?"), 200, r#"{"id":7418,"name":"Enchant Bracer - Minor Health","reagents":[{"reagent":{"id":10940},"quantity":1}]}"#);
        m
    }

    fn opts() -> CollectOptions {
        CollectOptions { retries: 0, backoff_ms: 0, workers: 2, ..CollectOptions::default() }
    }

    fn creds() -> Credentials {
        Credentials { client_id: "client".into(), client_secret: "secret".into() }
    }

    #[test]
    fn reads_professions_tiers_and_recipes() {
        let m = mock();
        let got = fetch(&m, &creds(), Region::Eu, &BTreeMap::new(), &opts(), &NoWait).unwrap();
        let potion = &got.recipes[&2330];
        assert_eq!((potion.profession.as_str(), potion.category.as_deref(), potion.item, potion.made), ("Alchemy", Some("Potions"), Some(118), (1, 1)));
        assert_eq!(potion.reagents, vec![(2447, 1), (765, 1), (3371, 1)]);
        assert_eq!(potion.names.values().map(String::as_str).collect::<Vec<_>>(), vec!["Minor Healing Potion", "Silverleaf", "Peacebloom", "Empty Vial"], "names of the item made and the reagents");
        let elixir = &got.recipes[&7179];
        assert_eq!((elixir.name.as_str(), elixir.made), ("Elixir of Water Breathing", (1, 2)));
        let enchant = &got.recipes[&7418];
        assert_eq!((enchant.item, enchant.profession.as_str()), (None, "Enchanting"));
        assert!(!got.recipes.contains_key(&17635), "a recipe that could not be read is left out");
        assert!(got.report.iter().any(|l| l.contains("Broken")), "{:?}", got.report);
        assert!(got.report.iter().any(|l| l.contains("1 not readable")), "{:?}", got.report);
        // English texts are asked.
        assert!(m.requests.lock().unwrap().iter().all(|r| r.url.contains("oauth") || r.url.contains("locale=en_US")));
    }

    #[test]
    fn known_recipes_are_not_asked_again() {
        let m = mock();
        let first = fetch(&m, &creds(), Region::Eu, &BTreeMap::new(), &opts(), &NoWait).unwrap();
        let before = m.requests.lock().unwrap().len();
        let second = fetch(&m, &creds(), Region::Eu, &first.recipes, &opts(), &NoWait).unwrap();
        let asked: Vec<String> = m.requests.lock().unwrap()[before..].iter().map(|r| r.url.clone()).filter(|u| u.contains("/recipe/")).collect();
        assert_eq!(asked.len(), 1, "only the recipe not read the first time is asked again: {asked:?}");
        assert_eq!(second.recipes, first.recipes);
    }

    #[test]
    fn a_region_without_the_profession_index_fails() {
        let m = MockClient::new();
        m.route("https://oauth.battle.net/token", 200, r#"{"access_token":"t0k","expires_in":86400}"#);
        m.route(&format!("{EU}/profession/index?"), 404, "{}");
        assert!(fetch(&m, &creds(), Region::Eu, &BTreeMap::new(), &opts(), &NoWait).is_err());
    }

    #[test]
    fn a_recipe_without_reagents_is_nothing_to_show() {
        assert!(parse_recipe(&serde_json::json!({"id": 1, "name": "x", "reagents": []})).is_none());
        assert!(parse_recipe(&serde_json::json!({"name": "no id"})).is_none());
        let p = parse_recipe(&serde_json::json!({"id": 2, "horde_crafted_item": {"id": 7}, "crafted_quantity": {"value": 0}, "reagents": [{"reagent": {"id": 3}, "quantity": 2}]})).unwrap();
        assert_eq!((p.item, p.made), (Some(7), (1, 1)));
    }
}
