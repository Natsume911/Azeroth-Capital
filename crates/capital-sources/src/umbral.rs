//! Umbral Market (https://umbralmarket.com/forever): free hourly prices for
//! every WoW Forever auction house, read from Blizzard's API.
//!
//! Terms (summarised from https://umbralmarket.com/forever/developers#terms,
//! the `terms` link in the API's answers): free for hobby and commercial use
//! provided that a visible "Data by Umbral Market" link is shown
//! wherever prices appear, item names link to the item's Umbral page, the
//! client asks at most once per house per hour, sends a User-Agent naming
//! the tool, and never re-sells or re-publishes the data as a feed. The
//! `sold_per_day`, `sale_rate` and `avg_sale` fields are TradeSkillMaster
//! region data passed through: credit TSM as well when showing them.

use serde::Deserialize;
use serde_json::Value;

use capital_core::auctions::{MarketSnapshot, PriceQuote, SourceKind};
use capital_core::item::{ItemInfo, Quality};
use capital_core::market::{House, MarketKey, Region};
use capital_core::leveling::SkillRecipe;
use capital_core::recipe::{known_cooldown, Reagent, Recipe};
use capital_core::{ItemId, Timestamp};

use crate::houses::HouseMap;
use crate::http::{HttpClient, HttpRequest, HttpResponse};
use crate::{check_url, FetchedMarket, FetchedRecipes, MarketFetch, Result, SourceError};

const SERVICE: &str = "Umbral Market";
pub const BASE: &str = "https://umbralmarket.com/api/forever/v1";
pub const HOME: &str = "https://umbralmarket.com/forever";

/// Page of an item on Umbral (attribution requires linking item names).
pub fn item_url(id: ItemId) -> String {
    format!("{HOME}/item/{id}")
}

/// One day of history for one item.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DailyPoint {
    pub item_id: ItemId,
    pub at: Timestamp,
    pub min_buyout: i64,
    pub market_value: i64,
    pub quantity: u64,
}

pub struct Umbral<'a> {
    http: &'a dyn HttpClient,
}

impl<'a> Umbral<'a> {
    pub fn new(http: &'a dyn HttpClient) -> Self {
        Umbral { http }
    }

    fn get(&self, path: &str, query: &[(&str, &str)]) -> Result<HttpResponse> {
        let url = format!("{BASE}{path}");
        check_url(&url)?;
        let resp = self.http.send(&HttpRequest::get(url).query(query).header("Accept-Encoding", "gzip"))?;
        match resp.status {
            200 => Ok(resp),
            429 => Err(SourceError::RateLimited {
                service: SERVICE,
                retry_after_secs: resp.header("retry-after").and_then(|v| v.trim().parse().ok()).unwrap_or(60),
            }),
            s => Err(SourceError::Status { service: SERVICE, status: s, what: path.to_string() }),
        }
    }

    /// Every price of one auction house.
    pub fn fetch_market(&self, market: &MarketKey, houses: &HouseMap) -> Result<MarketFetch> {
        let set = houses
            .get(&market.ruleset)
            .map(|r| r.umbral_set.clone())
            .ok_or_else(|| SourceError::Unsupported(format!("Umbral set unknown for ruleset `{}`", market.ruleset)))?;
        let resp = self.get("/items", &[("region", market.region.as_str()), ("set", &set), ("faction", faction_param(market.house))])?;
        let (snapshot, items, suffixes) = parse_items(&resp.body, market)?;
        Ok(MarketFetch::Fetched(Box::new(FetchedMarket { snapshot, items, raw: None, validators: Vec::new(), suffixes })))
    }

    /// The recipe catalogue of every profession.
    pub fn fetch_recipes(&self) -> Result<FetchedRecipes> {
        let resp = self.get("/recipes", &[])?;
        parse_recipes(&resp.body)
    }

    /// How many listings each auction house of `region` holds (`/houses`):
    /// what sizes a house against the others.
    pub fn fetch_house_sizes(&self, region: Region) -> Result<Vec<HouseSize>> {
        let resp = self.get("/houses", &[("region", region.as_str())])?;
        parse_houses(&resp.body)
    }

    /// Daily history (up to ~90 days) of every item of one house: used to
    /// bootstrap charts and forecasts on first launch.
    pub fn fetch_history(&self, market: &MarketKey, houses: &HouseMap) -> Result<Vec<DailyPoint>> {
        let house = houses
            .get(&market.ruleset)
            .map(|r| r.house_id(market.house))
            .ok_or_else(|| SourceError::Unsupported(format!("no house known for ruleset `{}`", market.ruleset)))?;
        let resp = self.get("/history", &[("region", market.region.as_str()), ("house", &house.to_string())])?;
        parse_history(&resp.body)
    }
}

/// One auction house and the listings it holds.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, Deserialize)]
pub struct HouseSize {
    pub house_id: u32,
    pub house: House,
    pub listings: u64,
}

/// Parses `/houses`: every set of a region with its three houses' ids and
/// listings. Empty (reserved) sets are left out.
pub fn parse_houses(body: &[u8]) -> Result<Vec<HouseSize>> {
    #[derive(Deserialize)]
    struct Set {
        #[serde(default)]
        empty: bool,
        houses: std::collections::BTreeMap<String, u32>,
        listings: std::collections::BTreeMap<String, u64>,
    }
    #[derive(Deserialize)]
    struct Doc {
        sets: Vec<Set>,
    }
    let doc: Doc = serde_json::from_slice(body).map_err(|e| schema(format!("houses: {e}")))?;
    let mut out = Vec::new();
    for set in doc.sets.iter().filter(|s| !s.empty) {
        for house in House::ALL {
            let name = faction_param(house);
            if let (Some(id), Some(listings)) = (set.houses.get(name), set.listings.get(name)) {
                out.push(HouseSize { house_id: *id, house, listings: *listings });
            }
        }
    }
    Ok(out)
}

/// How large a faction house is against the region's average faction house,
/// by listings: what the region's sales a day of an average house are
/// scaled by for it. `None` for Blackwater (its sales are scaled to its
/// supply item by item), for a house not in the list, or with too few
/// houses to say.
pub fn house_factor(sizes: &[HouseSize], house_id: u32) -> Option<f64> {
    let faction: Vec<f64> = sizes.iter().filter(|s| s.house != House::Neutral && s.listings > 0).map(|s| s.listings as f64).collect();
    let this = sizes.iter().find(|s| s.house_id == house_id && s.house != House::Neutral)?;
    if faction.len() < 2 || this.listings == 0 {
        return None;
    }
    let mean = faction.iter().sum::<f64>() / faction.len() as f64;
    Some((this.listings as f64 / mean).clamp(0.1, 4.0))
}

fn faction_param(house: House) -> &'static str {
    match house {
        House::Alliance => "alliance",
        House::Horde => "horde",
        // The source calls the Blackwater house `neutral`.
        House::Neutral => "neutral",
    }
}

fn schema(detail: impl Into<String>) -> SourceError {
    SourceError::Schema { service: SERVICE, detail: detail.into() }
}

/// Parses `/items`. Rows are positional, described by `fields`, so the
/// parser locates columns by name and tolerates new or missing ones.
/// Also returns the names of random suffixes by variant key.
#[allow(clippy::type_complexity)]
pub fn parse_items(body: &[u8], market: &MarketKey) -> Result<(MarketSnapshot, Vec<ItemInfo>, Vec<(String, String)>)> {
    #[derive(Deserialize)]
    struct Doc {
        region: String,
        faction: String,
        ts: i64,
        fields: Vec<String>,
        rows: Vec<Vec<Value>>,
    }
    let doc: Doc = serde_json::from_slice(body).map_err(|e| schema(format!("items: {e}")))?;
    if !doc.region.eq_ignore_ascii_case(market.region.as_str()) || !doc.faction.eq_ignore_ascii_case(faction_param(market.house)) {
        // The feed's own values, quoted and cut: never printed as they came.
        let shown = |s: &str| format!("{:?}", s.chars().take(24).collect::<String>());
        return Err(schema(format!("asked for {} but received {}/{}", market, shown(&doc.region), shown(&doc.faction))));
    }
    if doc.ts <= 0 {
        return Err(schema("missing timestamp"));
    }
    let col = |name: &str| doc.fields.iter().position(|f| f == name);
    let (Some(c_id), Some(c_min)) = (col("id"), col("minp")) else {
        return Err(schema("required columns id/minp missing"));
    };
    let c = |n: &str| col(n);
    let (c_bkey, c_name, c_q, c_icon, c_ilvl, c_req) = (c("bkey"), c("name"), c("q"), c("icon"), c("ilvl"), c("req"));
    let (c_cls, c_sub, c_inv, c_sfx) = (c("cls"), c("sub"), c("inv"), c("sfx"));
    let mut described = std::collections::HashSet::new();
    let mut suffixes: Vec<(String, String)> = Vec::new();
    let (c_mkt, c_med, c_qty, c_n, c_chg, c_sold) = (c("mkt"), c("med"), c("qty"), c("n"), c("chg24"), c("sold_per_day"));
    let (c_rate, c_avg) = (c("sale_rate"), c("avg_sale"));

    let mut quotes = Vec::with_capacity(doc.rows.len());
    let mut items = Vec::new();
    for row in &doc.rows {
        let get = |i: Option<usize>| i.and_then(|i| row.get(i));
        let int = |i: Option<usize>| get(i).and_then(Value::as_i64);
        let Some(id) = int(Some(c_id)).and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0) else { continue };
        let Some(min) = int(Some(c_min)).filter(|v| *v > 0 && *v < 1_000_000_000_000) else { continue };
        let variant = get(c_bkey).and_then(Value::as_str).filter(|s| !s.is_empty()).map(|s| format!("u:{s}")).unwrap_or_default();
        let market_value = int(c_mkt).filter(|v| *v > 0).unwrap_or(min);
        quotes.push(PriceQuote {
            item_id: id,
            variant: variant.clone(),
            min_buyout: min,
            market_value,
            median: int(c_med).filter(|v| *v > 0).unwrap_or(market_value),
            quantity: int(c_qty).unwrap_or(0).max(0) as u64,
            auctions: int(c_n).unwrap_or(0).clamp(0, u32::MAX as i64) as u32,
            sold_per_day: get(c_sold).and_then(Value::as_f64).filter(|v| v.is_finite() && *v >= 0.0),
            change_24h: get(c_chg).and_then(Value::as_f64).filter(|v| v.is_finite()),
            sale_rate: get(c_rate).and_then(Value::as_f64).filter(|v| v.is_finite() && (0.0..=1.0).contains(v)),
            avg_sale: get(c_avg).and_then(Value::as_f64).filter(|v| v.is_finite() && *v >= 1.0 && *v < 1e12).map(|v| v.round() as i64),
            depth: Vec::new(),
        });
        if let Some(sfx) = get(c_sfx).and_then(Value::as_str).filter(|s| !s.is_empty() && s.len() <= 64) {
            if !variant.is_empty() && suffixes.len() < 5_000 {
                suffixes.push((variant.clone(), sfx.to_string()));
            }
        }
        // The item itself, once: from any of its rows (an item can be on
        // sale only with random suffixes).
        if described.insert(id) {
            if let Some(name) = get(c_name).and_then(Value::as_str).filter(|s| !s.is_empty()) {
                let mut info = ItemInfo::named(id, name);
                info.quality = int(c_q).and_then(|q| u8::try_from(q).ok()).and_then(Quality::from_index);
                info.icon = get(c_icon).and_then(Value::as_str).filter(|s| is_safe_icon(s)).map(str::to_string);
                info.item_level = int(c_ilvl).and_then(|v| u32::try_from(v).ok());
                info.required_level = int(c_req).and_then(|v| u32::try_from(v).ok());
                let (class, sub) = capital_core::item::class_names(int(c_cls), int(c_sub));
                info.class_name = class.map(str::to_string);
                info.subclass_name = sub.map(str::to_string);
                info.equip_slot = int(c_inv).and_then(capital_core::item::inventory_type).map(str::to_string);
                items.push(info);
            }
        }
    }
    if quotes.is_empty() {
        return Err(schema("no usable price rows"));
    }
    suffixes.sort();
    suffixes.dedup();
    Ok((MarketSnapshot { market: market.clone(), source: SourceKind::Umbral, taken_at: doc.ts, quotes }, items, suffixes))
}

/// Icon names are file names (`inv_misc_herb_16`): anything else is
/// rejected so the UI never builds a URL from untrusted text.
fn is_safe_icon(s: &str) -> bool {
    !s.is_empty() && s.len() <= 96 && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

pub fn parse_recipes(body: &[u8]) -> Result<FetchedRecipes> {
    let v: Value = serde_json::from_slice(body).map_err(|e| schema(format!("recipes: {e}")))?;
    let rows = v["recipes"].as_array().ok_or_else(|| schema("`recipes` missing"))?;
    let mut recipes = Vec::with_capacity(rows.len());
    let mut skills = Vec::with_capacity(rows.len());
    for r in rows {
        let num = |k: &str| r.get(k).and_then(Value::as_u64).and_then(|v| u32::try_from(v).ok());
        let Some(id) = num("recipe").or_else(|| num("spell")).filter(|v| *v > 0) else { continue };
        let name = capital_core::item::clean_text(r.get("name").and_then(Value::as_str).unwrap_or_default(), capital_core::item::MAX_NAME);
        let reagents: Vec<Reagent> = r
            .get("reagents")
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|x| {
                        let pair = x.as_array()?;
                        Some(Reagent {
                            item_id: u32::try_from(pair.first()?.as_u64()?).ok()?,
                            quantity: u32::try_from(pair.get(1)?.as_u64()?).ok()?,
                        })
                    })
                    .filter(|g| g.item_id > 0 && g.quantity > 0)
                    .collect()
            })
            .unwrap_or_default();
        if reagents.is_empty() {
            continue;
        }
        let product = num("product").unwrap_or(0);
        let qty = num("qty").unwrap_or(1).max(1);
        // The items that teach it (recipe scrolls, patterns, plans…).
        let taught_by: Vec<u32> = r
            .get("taught_by")
            .and_then(Value::as_array)
            .map(|a| a.iter().filter_map(|x| x.as_u64().and_then(|v| u32::try_from(v).ok())).filter(|v| *v > 0).take(8).collect())
            .unwrap_or_default();
        let profession = r
            .get("profession")
            .and_then(Value::as_str)
            .map(|s| capital_core::item::clean_text(&s.to_ascii_lowercase(), 32))
            .unwrap_or_else(|| "unknown".to_string());
        // The leveling path's view: every recipe that has its thresholds,
        // an enchantment (which makes no item) included, under the spell
        // id the client reports.
        if let (Some(yellow), Some(grey)) = (num("yellow"), num("grey")) {
            let spell = num("spell").filter(|v| *v > 0).unwrap_or(id);
            skills.push(SkillRecipe {
                spell_id: spell,
                recipe_id: num("recipe").filter(|v| *v > 0 && *v != spell),
                name: name.clone(),
                profession: profession.clone(),
                product_id: product,
                yield_min: num("qty_min").unwrap_or(qty),
                yield_max: num("qty_max").unwrap_or(qty),
                reagents: reagents.clone(),
                taught_by: taught_by.clone(),
                learn: if taught_by.is_empty() { None } else { num("skill") },
                yellow,
                grey,
                cooldown_secs: known_cooldown(&name),
            });
        }
        if product == 0 {
            continue;
        }
        recipes.push(Recipe {
            spell_id: id,
            cooldown_secs: known_cooldown(&name),
            aliases: Vec::new(),
            name,
            profession,
            product_id: product,
            yield_min: num("qty_min").unwrap_or(qty),
            yield_max: num("qty_max").unwrap_or(qty),
            reagents,
            recipe_item_id: num("recipe_item").or_else(|| taught_by.first().copied()),
            taught_by,
            skill_required: num("skill").or_else(|| num("skill_req")).or_else(|| num("learn")),
        });
    }
    if recipes.is_empty() {
        return Err(schema("no usable recipes"));
    }
    Ok(FetchedRecipes { recipes, items: Vec::new(), skills })
}

/// Upper bound of daily points read from one history document.
const MAX_HISTORY_POINTS: usize = 2_000_000;

pub fn parse_history(body: &[u8]) -> Result<Vec<DailyPoint>> {
    #[derive(Deserialize)]
    struct Doc {
        days: Vec<i64>,
        fields: Vec<String>,
        // A day without listings is `null`.
        items: std::collections::BTreeMap<String, Vec<Value>>,
    }
    let doc: Doc = serde_json::from_slice(body).map_err(|e| schema(format!("history: {e}")))?;
    let col = |n: &str| doc.fields.iter().position(|f| f == n);
    let (Some(c_min), c_mkt, c_qty) = (col("minp"), col("mkt"), col("qty")) else {
        return Err(schema("history without minp"));
    };
    let mut out = Vec::new();
    for (key, rows) in &doc.items {
        if out.len() >= MAX_HISTORY_POINTS {
            break;
        }
        let Ok(item_id) = key.parse::<ItemId>() else { continue };
        for (day, row) in doc.days.iter().zip(rows) {
            let Some(row) = row.as_array() else { continue };
            let int = |i: Option<usize>| i.and_then(|i| row.get(i)).and_then(Value::as_i64).unwrap_or(0);
            let min = int(Some(c_min));
            if min <= 0 {
                continue;
            }
            out.push(DailyPoint {
                item_id,
                at: *day,
                min_buyout: min,
                market_value: Some(int(c_mkt)).filter(|v| *v > 0).unwrap_or(min),
                quantity: int(c_qty).max(0) as u64,
            });
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::MockClient;
    use capital_core::market::Region;

    const ITEMS: &str = include_str!("../../../fixtures/umbral/items.json");
    const HISTORY: &str = include_str!("../../../fixtures/umbral/history.json");
    const RECIPES: &str = include_str!("../../../fixtures/umbral/recipes.json");

    fn market() -> MarketKey {
        MarketKey::new(Region::Us, "pvp", House::Horde)
    }

    #[test]
    fn parses_items() {
        let (s, items, suffixes) = parse_items(ITEMS.as_bytes(), &market()).unwrap();
        assert_eq!(s.taken_at, 1_796_400_000);
        assert_eq!(s.source, SourceKind::Umbral);
        assert_eq!(s.quotes.len(), 4, "broken and zero-id rows skipped");
        let bar = s.quotes.iter().find(|q| q.item_id == 12359).unwrap();
        assert_eq!((bar.min_buyout, bar.market_value, bar.median, bar.quantity, bar.auctions), (1446, 1446, 1499, 4765, 72));
        assert_eq!(bar.sold_per_day, Some(1839.74));
        assert_eq!(bar.change_24h, Some(-3.9));
        // The region's sales passed through: the share of listings that
        // sell and the average price paid.
        assert_eq!((bar.sale_rate, bar.avg_sale), (Some(0.773), Some(1850)));
        let sword = s.quotes.iter().find(|q| q.item_id == 15210).unwrap();
        assert_eq!(sword.variant, "u:x1019");
        assert_eq!(sword.sold_per_day, None);
        assert_eq!((sword.sale_rate, sword.avg_sale), (None, None));
        // An item on sale only with a random suffix still enters the
        // catalogue, once, from its variant row.
        assert_eq!(items.len(), 4);
        assert_eq!(items.iter().filter(|i| i.id == 15210).count(), 1);
        assert!(suffixes.iter().all(|(v, _)| v.starts_with("u:")));
        let crystal = items.iter().find(|i| i.id == 12363).unwrap();
        assert_eq!(crystal.quality, Some(Quality::Uncommon));
        assert_eq!(crystal.icon.as_deref(), Some("inv_misc_gem_topaz_01"));
    }

    #[test]
    fn rejects_wrong_market() {
        let other = MarketKey::new(Region::Eu, "pvp", House::Horde);
        assert!(parse_items(ITEMS.as_bytes(), &other).is_err());
        assert!(parse_items(b"{}", &market()).is_err());
    }

    #[test]
    fn fetches_with_correct_query() {
        let m = MockClient::new();
        m.route(&format!("{BASE}/items"), 200, ITEMS);
        let u = Umbral::new(&m);
        assert!(matches!(u.fetch_market(&market(), &HouseMap::default()).unwrap(), MarketFetch::Fetched(_)));
        let url = m.requests.lock().unwrap()[0].url.clone();
        assert_eq!(url, format!("{BASE}/items?region=us&set=A&faction=horde"));
        // The Blackwater house is `neutral` to the source (any other name
        // is refused, and that house would never be downloaded).
        let neutral = MarketKey::new(Region::Us, "pvp", House::Neutral);
        let _ = u.fetch_market(&neutral, &HouseMap::default());
        let url = m.requests.lock().unwrap()[1].url.clone();
        assert_eq!(url, format!("{BASE}/items?region=us&set=A&faction=neutral"));
        m.route(&format!("{BASE}/items"), 429, "");
    }

    #[test]
    fn parses_recipes_with_cooldowns() {
        let r = parse_recipes(RECIPES.as_bytes()).unwrap().recipes;
        assert_eq!(r.len(), 4);
        let arcanite = r.iter().find(|x| x.product_id == 12360).unwrap();
        assert_eq!(arcanite.cooldown_secs, Some(169_200));
        assert_eq!(arcanite.skill_required, Some(275));
        let moon = r.iter().find(|x| x.name == "Mooncloth").unwrap();
        assert_eq!(moon.cooldown_secs, Some(342_000));
        assert_eq!(moon.reagents, vec![Reagent { item_id: 14256, quantity: 2 }]);
        assert!(r.iter().find(|x| x.spell_id == 3448).unwrap().cooldown_secs.is_none());
        // The items that teach each recipe: the first is its recipe item.
        assert_eq!((arcanite.recipe_item_id, arcanite.taught_by.clone()), (Some(12958), vec![12958]));
        assert_eq!((moon.recipe_item_id, moon.taught_by.clone()), (Some(14526), vec![14526, 99999]), "a zero id is dropped");
        let potion = r.iter().find(|x| x.spell_id == 3448).unwrap();
        assert!(potion.recipe_item_id.is_none() && potion.taught_by.is_empty(), "taught by a trainer");
    }

    #[test]
    fn parses_the_skill_thresholds_of_every_recipe() {
        let all = parse_recipes(RECIPES.as_bytes()).unwrap();
        let s = &all.skills;
        // An enchantment makes no item: no recipe to price, but a way to
        // level. It is taught by a trainer, so no skill to learn it is given.
        let enchant = s.iter().find(|x| x.name.starts_with("Enchant Chest")).unwrap();
        assert_eq!((enchant.spell_id, enchant.recipe_id, enchant.product_id, enchant.yellow, enchant.grey, enchant.learn), (7420, Some(7421), 0, 70, 110, None));
        assert!(!all.recipes.iter().any(|r| r.name.starts_with("Enchant Chest")));
        // The client's spell id is the key; the Web API's recipe id is kept
        // beside it when it differs.
        let guards = s.iter().find(|x| x.product_id == 250584).unwrap();
        assert_eq!((guards.spell_id, guards.recipe_id, guards.learn, guards.yellow, guards.grey), (1252333, Some(54796), Some(225), 250, 275));
        assert_eq!(guards.taught_by, vec![251436]);
        let arcanite = s.iter().find(|x| x.product_id == 12360).unwrap();
        assert_eq!((arcanite.spell_id, arcanite.recipe_id, arcanite.cooldown_secs), (17187, None, Some(169_200)));
        let potion = s.iter().find(|x| x.spell_id == 3448).unwrap();
        assert_eq!((potion.learn, potion.yellow, potion.grey), (None, 185, 225));
        assert_eq!(s.len(), 5, "a recipe without thresholds or reagents is left out");
    }

    #[test]
    fn sizes_a_house_against_the_regions_faction_houses() {
        // Four faction houses (one set reserved and empty): the average
        // holds 100 000 listings; a house of 180 000 sells about 1.8 times
        // the region's average, a small one a fifth of it.
        let body = r#"{"region":"eu","sets":[
            {"set":"A","empty":false,"houses":{"alliance":110,"horde":113,"neutral":116},"listings":{"alliance":180000,"horde":100000,"neutral":30000}},
            {"set":"C","empty":true,"houses":{"alliance":112,"horde":115,"neutral":118},"listings":{"alliance":0,"horde":0,"neutral":0}},
            {"set":"D","empty":false,"houses":{"alliance":119,"horde":120,"neutral":121},"listings":{"alliance":100000,"horde":20000,"neutral":1000}}]}"#;
        let sizes = parse_houses(body.as_bytes()).unwrap();
        assert_eq!(sizes.len(), 6);
        assert_eq!(sizes[0], HouseSize { house_id: 110, house: House::Alliance, listings: 180_000 });
        assert!((house_factor(&sizes, 110).unwrap() - 1.8).abs() < 1e-9);
        assert!((house_factor(&sizes, 120).unwrap() - 0.2).abs() < 1e-9);
        assert_eq!(house_factor(&sizes, 116), None, "Blackwater is scaled item by item");
        assert_eq!(house_factor(&sizes, 999), None);
        assert!(parse_houses(b"{}").is_err());
    }

    #[test]
    fn parses_history() {
        let h = parse_history(HISTORY.as_bytes()).unwrap();
        assert_eq!(h.len(), 6, "empty and null days skipped");
        assert!(h.iter().any(|p| p.item_id == 2589 && p.at == 1_794_355_200 && p.min_buyout == 30));
        let p = h.iter().find(|p| p.item_id == 12359 && p.at == 1_794_441_600).unwrap();
        assert_eq!((p.min_buyout, p.market_value, p.quantity), (1420, 1446, 4765));
    }

    #[test]
    fn icon_names_are_sanitised() {
        assert!(is_safe_icon("inv_misc_herb_16"));
        assert!(!is_safe_icon("../../etc/passwd"));
        assert!(!is_safe_icon("x\" onerror=\"alert(1)"));
    }
}
