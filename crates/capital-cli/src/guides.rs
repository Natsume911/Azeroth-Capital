//! `capital market-data guides`: the website's living guides, worked out
//! from the hour's prices of the main houses (format in
//! `docs/MARKET-DATA.md`):
//!
//! * `leveling.json.gz`: each profession from 1 to 300 for the least gold,
//!   the engine's own path ([`capital_engine::leveling::path_for_anyone`],
//!   the planner behind `capital leveling` and the addon's path tab) for a
//!   new character, on the recipe catalogue of Umbral Market (the skill
//!   each recipe turns yellow and grey at, which Blizzard's API does not
//!   give) and the merchants and trainers of Efficient Games' world data;
//! * `dungeons.json.gz`: what the bosses of each dungeon and raid drop, a
//!   clear, at the house's prices: the bosses are those the world data's
//!   `encounters` place in the instance, each valued like a place to farm
//!   ([`capital_core::world::farm_value`]) when seen in at least
//!   [`crate::relations::MIN_WINDOWS`] loot windows;
//! * `farming.json.gz`: the creatures worth the most a kill, by level band,
//!   and the herbs and veins worth the most a node, by the skill they need:
//!   the farming index's own valuation and rules (sources with at least
//!   [`capital_core::world::MIN_FARM_WINDOWS`] windows; elites, rares and
//!   bosses left out).

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::auctions::{MarketSnapshot, PriceQuote, SourceKind};
use capital_core::item::{ItemInfo, Quality};
use capital_core::leveling::SkillRecipe;
use capital_core::market::{House, MarketKey, Region};
use capital_core::pricing::PriceBook;
use capital_core::world::{farm_value, gathering_of_spell, level_averages, level_band, node_skill, CatalogueDrop, CatalogueSource, FarmItem, FarmValue, WorldCatalogue, MIN_FARM_WINDOWS};
use capital_core::ItemId;
use capital_engine::leveling::{path_for_anyone, RecipeMerchant, PROFESSIONS};
use capital_engine::Settings;
use capital_sources::eglink::{self, EncountersFile};
use capital_sources::marketdata::{Current, History, Index};

/// Guides format version.
pub const VERSION: u32 = 1;
pub const LEVELING: &str = "leveling.json.gz";
pub const DUNGEONS: &str = "dungeons.json.gz";
pub const FARMING: &str = "farming.json.gz";
/// The houses the guides are worked out for: Normal and PvP, Europe and the
/// US, Alliance and Horde.
pub const MAIN_HOUSES: [&str; 8] = [
    "eu-normal-alliance",
    "eu-normal-horde",
    "eu-pvp-alliance",
    "eu-pvp-horde",
    "us-normal-alliance",
    "us-normal-horde",
    "us-pvp-alliance",
    "us-pvp-horde",
];
/// Items listed under a dungeon, and places under a band.
pub const TOP_ITEMS: usize = 10;
pub const TOP_PLACES: usize = 10;
/// Creatures' level bands: the highest level a creature has.
pub const LEVEL_BANDS: [(u32, u32); 5] = [(1, 20), (21, 30), (31, 40), (41, 50), (51, 60)];
/// Herbs' and veins' skill bands: the skill a node needs.
pub const SKILL_BANDS: [(u32, u32); 4] = [(1, 75), (76, 150), (151, 225), (226, 300)];
/// The credit Umbral Market asks for wherever its data is shown.
pub const UMBRAL_CREDIT: &str = "Data by Umbral Market";

/// The game's dungeons and raids by the map the encounters name (the
/// game's instance map ids): name and whether it is a raid.
pub const INSTANCES: [(u32, &str, bool); 26] = [
    (33, "Shadowfang Keep", false),
    (34, "The Stockade", false),
    (36, "The Deadmines", false),
    (43, "Wailing Caverns", false),
    (47, "Razorfen Kraul", false),
    (48, "Blackfathom Deeps", false),
    (70, "Uldaman", false),
    (90, "Gnomeregan", false),
    (109, "Sunken Temple", false),
    (129, "Razorfen Downs", false),
    (189, "Scarlet Monastery", false),
    (209, "Zul'Farrak", false),
    (229, "Blackrock Spire", false),
    (230, "Blackrock Depths", false),
    (249, "Onyxia's Lair", true),
    (289, "Scholomance", false),
    (309, "Zul'Gurub", true),
    (329, "Stratholme", false),
    (349, "Maraudon", false),
    (389, "Ragefire Chasm", false),
    (409, "Molten Core", true),
    (429, "Dire Maul", false),
    (469, "Blackwing Lair", true),
    (509, "Ruins of Ahn'Qiraj", true),
    (531, "Temple of Ahn'Qiraj", true),
    (533, "Naxxramas", true),
];

// ------------------------------------------------------------ the files

/// `leveling.json.gz`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Leveling {
    pub version: u32,
    pub updated: String,
    /// The recipe catalogue's credit and the world data's.
    pub credit: String,
    pub world_credit: String,
    pub houses: Vec<String>,
    /// Per profession slug: its name and its path at each house.
    pub professions: BTreeMap<String, Profession>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Profession {
    pub name: String,
    pub houses: BTreeMap<String, Path>,
}

/// One path at one house, copper.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Path {
    /// The skill it reaches (300 unless it stops, `stop` says why).
    pub to: u32,
    /// Everything the path asks less what its products sell for back: a
    /// negative figure is a gain.
    pub total: i64,
    pub materials: i64,
    pub recipes: i64,
    /// What the products sell back for (at auction after the cut, or to a
    /// merchant).
    pub recovered: i64,
    /// Ranks' books and quests' items at the house's prices.
    pub ranks: i64,
    /// The gold to have before anything is sold back, safe 19 times in 20.
    pub keep_aside: i64,
    pub crafts: u64,
    pub stop: String,
    pub steps: Vec<PathStep>,
    /// What to buy: [item, units, total, from a merchant (1) or the auction
    /// house (0), units not on sale now].
    pub shopping: Vec<(ItemId, u64, i64, u8, u64)>,
    pub notes: Vec<String>,
}

/// A step: a stretch on one recipe (`k` `craft`) or a rank (`k` `rank`).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PathStep {
    pub k: String,
    pub from: u32,
    pub to: u32,
    /// The recipe's name, or the rank's.
    pub title: String,
    // ---- craft
    #[serde(default, skip_serializing_if = "is_zero")]
    pub spell: u32,
    #[serde(default, skip_serializing_if = "is_zero")]
    pub product: ItemId,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub crafts: u64,
    /// The crafts that make the stretch sure 19 times in 20.
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub crafts_95: u64,
    #[serde(default, skip_serializing_if = "is_zero_i64")]
    pub cost: i64,
    #[serde(default, skip_serializing_if = "is_zero_i64")]
    pub recipe_cost: i64,
    #[serde(default, skip_serializing_if = "is_zero_i64")]
    pub recovered: i64,
    #[serde(default, skip_serializing_if = "is_zero_i64")]
    pub net: i64,
    /// How the recipe is learned: `trainer`, `trainer_estimated`, `vendor`
    /// (a merchant sells it) or `auction`; its item, and the merchant.
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub learn: String,
    #[serde(default, skip_serializing_if = "is_zero")]
    pub learn_item: ItemId,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub learn_where: String,
    /// Materials of one stretch: [item, units, cost, `auction`/`vendor`/
    /// `craft`, the recipe it is made with].
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub mats: Vec<(ItemId, u64, i64, String, String)>,
    // ---- rank
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub rank: String,
    #[serde(default, skip_serializing_if = "is_zero")]
    pub level: u32,
    /// `trainer`, `book` or `quest`, and the engine's sentences about it.
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub how: String,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub lines: Vec<String>,
}

fn is_zero(v: &u32) -> bool {
    *v == 0
}
fn is_zero_u64(v: &u64) -> bool {
    *v == 0
}
fn is_zero_i64(v: &i64) -> bool {
    *v == 0
}

/// `dungeons.json.gz`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Dungeons {
    pub version: u32,
    pub updated: String,
    pub credit: String,
    pub houses: Vec<String>,
    /// The fewest loot windows a boss needs to be counted.
    pub min_windows: u64,
    pub dungeons: Vec<Dungeon>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Dungeon {
    /// The game's instance map id.
    pub map: u32,
    pub name: String,
    pub raid: bool,
    /// The bosses' levels as the data saw them.
    pub levels: Option<(u32, u32)>,
    /// Bosses counted: [npc, name, loot windows]; and those seen in too few
    /// windows to be counted.
    pub bosses: Vec<(u32, String, u64)>,
    pub too_few: Vec<(u32, String, u64)>,
    /// Per house: the value a clear.
    pub houses: BTreeMap<String, Clear>,
    /// Its picture in the game's Adventure Guide, on Blizzard's image
    /// service (the site shows it from there, never a copy).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub art: Option<String>,
}

/// Each dungeon's Adventure Guide picture: the guide's instance of the same
/// map, else of the same name. Pictures come only from Blizzard's image
/// service (journal.rs keeps no other).
pub fn attach_art(d: &mut Dungeons, guide: &[capital_sources::journal::JournalInstance]) -> usize {
    let mut n = 0;
    for dungeon in &mut d.dungeons {
        // A map can have several of the guide's instances (Stratholme's two
        // gates): the first with a picture.
        let found = guide
            .iter()
            .find(|g| g.map == Some(dungeon.map) && g.tile.is_some())
            .or_else(|| guide.iter().find(|g| g.name.eq_ignore_ascii_case(&dungeon.name) && g.tile.is_some()));
        dungeon.art = found.and_then(|g| g.tile.clone());
        n += usize::from(dungeon.art.is_some());
    }
    n
}

/// Keeps only the pictures Blizzard's image service really serves (`served`
/// fetches one): the API names a few that are not there. For an instance
/// split in parts (`stratholme---main-gate-small.jpg`), the whole place's
/// picture (`stratholme-small.jpg`) is tried in its stead. When not one
/// picture is served, the check itself failed (no network, the service
/// answering otherwise) and the pictures are left as they were. Returns how
/// many were dropped.
pub fn check_pictures(guide: &mut [capital_sources::journal::JournalInstance], mut served: impl FnMut(&str) -> bool) -> usize {
    let mut seen: BTreeMap<String, bool> = BTreeMap::new();
    let mut ok = |url: &str| *seen.entry(url.to_string()).or_insert_with(|| served(url));
    let checked: Vec<Option<String>> = guide
        .iter()
        .map(|g| {
            let tile = g.tile.as_deref()?;
            if ok(tile) {
                return Some(tile.to_string());
            }
            whole_place(tile).filter(|u| ok(u))
        })
        .collect();
    if checked.iter().all(Option::is_none) {
        return 0;
    }
    let mut dropped = 0;
    for (g, tile) in guide.iter_mut().zip(checked) {
        dropped += usize::from(g.tile.is_some() && tile.is_none());
        g.tile = tile;
    }
    dropped
}

/// `…/zones/stratholme---main-gate-small.jpg` → `…/zones/stratholme-small.jpg`.
fn whole_place(url: &str) -> Option<String> {
    let (dir, file) = url.rsplit_once('/')?;
    let (place, _part) = file.split_once("---")?;
    let size = file.rsplit_once('-').map(|(_, s)| s)?;
    capital_sources::journal::blizzard_picture(&format!("{dir}/{place}-{size}"))
}

/// What a clear of the bosses is worth at a house, copper.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Clear {
    pub value: i64,
    pub coins: i64,
    /// Items with no price at all (not counted).
    pub unpriced: u32,
    /// Part of `value` from items seen too few times for a reliable chance.
    pub rough: i64,
    /// The items behind the value: [item, units a clear, unit value, valued
    /// at auction (1) or at a merchant (0)].
    pub top: Vec<(ItemId, f64, i64, u8)>,
}

/// `farming.json.gz`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Farming {
    pub version: u32,
    pub updated: String,
    pub credit: String,
    pub houses: Vec<String>,
    pub min_windows: u64,
    pub level_bands: Vec<(u32, u32)>,
    pub skill_bands: Vec<(u32, u32)>,
    /// Per house: per band (`combat-1-20`, `herbalism-1-75`,
    /// `mining-76-150` …), the best places first.
    pub houses_bands: BTreeMap<String, BTreeMap<String, Vec<Spot>>>,
}

/// A place to farm at a house's prices.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Spot {
    /// The creature's or the node's name, and its zone.
    pub name: String,
    pub zone: String,
    pub levels: Option<(u32, u32)>,
    /// The skill a node needs.
    pub skill: Option<u32>,
    /// A kill's (a node's) worth while the market takes every unit, copper.
    pub value: i64,
    pub coins: i64,
    /// Kills a day the auction house takes the loot of, and a kill's worth
    /// beyond.
    pub cap: Option<u64>,
    pub after_cap: Option<i64>,
    pub rough: bool,
    pub windows: u64,
    pub unpriced: u32,
    /// [item, units a kill, unit value].
    pub top: Vec<(ItemId, f64, i64)>,
}

// ------------------------------------------------------------ the inputs

/// The hour's market data.
pub struct Market<'a> {
    pub index: &'a Index,
    pub current: &'a Current,
    pub history: Option<&'a History>,
}

/// `eu-normal-alliance` as a market.
pub fn market_key(key: &str) -> Option<MarketKey> {
    let (region, rest) = key.split_once('-')?;
    let (ruleset, side) = rest.rsplit_once('-')?;
    let house = match side {
        "alliance" => House::Alliance,
        "horde" => House::Horde,
        "blackwater" => House::Neutral,
        _ => return None,
    };
    Some(MarketKey::new(region.parse::<Region>().ok()?, ruleset, house))
}

/// What merchants sell for gold, from the world data: per item, the
/// cheapest unit price and who sells it there, for `side` (`alliance`,
/// `horde`; a merchant of the other side left out). Only offers without a
/// limited stock.
pub fn merchant_prices(world: &WorldCatalogue, zones: &HashMap<u32, String>, side: &str) -> HashMap<ItemId, RecipeMerchant> {
    let merchants: HashMap<u32, &capital_core::world::CatalogueMerchant> = world.merchants.iter().map(|m| (m.npc_id, m)).collect();
    let mut out: HashMap<ItemId, RecipeMerchant> = HashMap::new();
    for o in world.offers.iter().filter(|o| o.stock.is_none()) {
        let Some(m) = merchants.get(&o.npc_id) else { continue };
        if m.side.as_deref().is_some_and(|s| !s.is_empty() && !s.eq_ignore_ascii_case(side)) {
            continue;
        }
        let Some((_, price)) = o.price_at(None).filter(|(_, p)| *p > 0) else { continue };
        let unit = (price + i64::from(o.stack.max(1)) - 1) / i64::from(o.stack.max(1));
        if out.get(&o.item_id).is_some_and(|e| e.price <= unit) {
            continue;
        }
        out.insert(o.item_id, RecipeMerchant { price: unit, name: m.name.clone(), zone: m.map_id.and_then(|z| zones.get(&z).cloned()) });
    }
    out
}

/// The items of the index as the engine knows them.
pub fn items_of(index: &Index) -> Vec<ItemInfo> {
    index
        .items
        .iter()
        .map(|(id, meta)| {
            let mut i = ItemInfo::named(*id, meta.name.clone().unwrap_or_default());
            i.quality = meta.quality.and_then(Quality::from_index);
            i.vendor_sell = meta.vendor.filter(|v| *v > 0);
            i.class_name = meta.class.clone();
            i.subclass_name = meta.subclass.clone();
            i.max_stack = meta.stack;
            i
        })
        .collect()
}

/// The usual price of an item from its days (`pts`: the day's number, its
/// market value, …), today's the last: the median of the last seven, with
/// three of them or more, those before its price level (`first`) left out.
pub fn usual_of(days: &[String], pts: &[(u32, i64, i64, u64)], first: Option<i64>) -> Option<i64> {
    let since = |p: &(u32, i64, i64, u64)| first.map_or(true, |f| days.get(p.0 as usize).and_then(|d| capital_core::hotfix::day_start(d)).is_some_and(|t| t >= f));
    let mut last: Vec<i64> = pts.iter().rev().take(7).filter(|p| since(p)).map(|p| p.1).filter(|v| *v > 0).collect();
    last.sort_unstable();
    (last.len() >= 3).then(|| last[last.len() / 2])
}

/// The house's prices as the engine reads them: each item's market value,
/// lowest price, units and sales a day (the median of the last seven days
/// when measured, else the last 24 hours': [`Row::sold_per_day`]); what
/// merchants sell; each item's usual price (the median of its last 7 days,
/// with 3 of them or more; for an item a hotfix moved, of its days since its
/// new level, `capital_core::hotfix`).
pub fn price_book(settings: &Settings, m: &Market, key: &str, vendors: &HashMap<ItemId, RecipeMerchant>, taken_at: i64) -> Option<PriceBook> {
    let market = market_key(key)?;
    let rows = m.current.houses.get(key)?;
    let quotes: Vec<PriceQuote> = rows
        .iter()
        .filter(|(_, r)| r.market > 0)
        .map(|(id, r)| PriceQuote {
            item_id: *id,
            variant: String::new(),
            min_buyout: r.min,
            market_value: r.market,
            median: r.market,
            quantity: r.quantity,
            auctions: r.auctions,
            sold_per_day: r.sold_per_day(),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: Vec::new(),
        })
        .collect();
    let snapshot = MarketSnapshot { market: market.clone(), source: SourceKind::Blizzard, taken_at, quotes };
    let mut items: HashMap<ItemId, ItemInfo> = items_of(m.index).into_iter().map(|i| (i.id, i)).collect();
    for (id, v) in vendors {
        let i = items.entry(*id).or_insert_with(|| ItemInfo::named(*id, ""));
        i.sold_by_vendor = true;
        i.vendor_buy = Some(v.price);
    }
    let items: Vec<ItemInfo> = items.into_values().collect();
    let regimes = capital_core::hotfix::Regimes::resolve(capital_engine::hotfix::calendar(), Some(market.region.as_str()), &items);
    let mut usual: HashMap<ItemId, i64> = HashMap::new();
    let mut units: HashMap<ItemId, f64> = HashMap::new();
    if let Some(h) = m.history {
        let points = h.houses.get(key).into_iter().flatten();
        let day = |p: &(u32, i64, i64, u64)| h.days.get(p.0 as usize).and_then(|d| capital_core::hotfix::day_start(d));
        for (id, pts) in points {
            let first = regimes.start(*id, taken_at);
            if let Some(u) = usual_of(&h.days, pts, first) {
                usual.insert(*id, u);
            }
            // The units on sale of the days before today's.
            let today = taken_at.div_euclid(capital_core::DAY);
            let before: Vec<u64> = pts
                .iter()
                .filter(|p| day(p).is_some_and(|t| t >= first.unwrap_or(0) && (today - capital_core::moves::DAYS..today).contains(&t.div_euclid(capital_core::DAY))))
                .map(|p| p.3)
                .collect();
            if let Some(u) = capital_core::moves::usual_units(&before) {
                units.insert(*id, u);
            }
        }
    }
    Some(PriceBook::new(&snapshot, &items, settings.fees_for(market.house)).with_strategy(settings.sell_strategy).with_usual(usual).with_usual_units(units))
}

/// The encounters of every build: per boss, the instance's map (the newest
/// build's word), and the kills recorded.
pub fn bosses(files: &[crate::relations::WorldFile]) -> BTreeMap<u32, (u32, u64)> {
    let mut builds: Vec<&str> = files.iter().filter(|(_, d, _)| d == eglink::ENCOUNTERS).map(|(b, _, _)| b.as_str()).collect();
    builds.sort_by(|a, b| capital_core::merchant::compare_builds(b, a));
    let mut out: BTreeMap<u32, (u32, u64)> = BTreeMap::new();
    for b in builds {
        let Some(f) = files.iter().find(|(fb, d, _)| fb == b && d == eglink::ENCOUNTERS).and_then(|(_, _, body)| eglink::parse_kept::<EncountersFile>(body)) else { continue };
        for e in f.encounters.values() {
            let Some(map) = e.map else { continue };
            for boss in &e.bosses {
                let entry = out.entry(*boss).or_insert((map, 0));
                entry.1 += e.kills;
            }
        }
    }
    out
}

// ------------------------------------------------------------ leveling

fn path_of(v: &capital_engine::leveling::LevelingView) -> Path {
    let steps = v
        .steps
        .iter()
        .map(|s| {
            if s.kind == "rank" {
                PathStep { k: "rank".into(), from: s.from, to: s.to, title: s.title.clone(), rank: s.rank.clone(), level: s.level, how: s.how.clone(), lines: s.lines.clone(), ..Default::default() }
            } else {
                PathStep {
                    k: "craft".into(),
                    from: s.from,
                    to: s.to,
                    title: s.title.clone(),
                    spell: s.spell_id,
                    product: s.product_id,
                    crafts: s.crafts,
                    crafts_95: s.crafts_95,
                    cost: s.cost,
                    recipe_cost: s.recipe_cost,
                    recovered: s.recovered,
                    net: s.net,
                    learn: s.learn.clone(),
                    learn_item: s.learn_item,
                    learn_where: s.learn_where.clone(),
                    mats: s.reagents.iter().filter(|r| r.via == 0).map(|r| (r.item_id, r.quantity, r.cost, r.source.clone(), r.made_with.clone())).collect(),
                    ..Default::default()
                }
            }
        })
        .collect();
    Path {
        to: v.to,
        total: v.total,
        materials: v.cost_materials,
        recipes: v.cost_recipes,
        recovered: v.recovered,
        ranks: v.rank_costs,
        keep_aside: v.keep_aside,
        crafts: v.crafts,
        stop: v.stop.clone(),
        steps,
        shopping: v.shopping.iter().map(|b| (b.item_id, b.quantity, b.total, u8::from(b.vendor), b.short)).collect(),
        notes: v.notes.clone(),
    }
}

/// Every profession's path at every house of `houses` that has prices.
#[allow(clippy::too_many_arguments)]
pub fn leveling(settings: &Settings, m: &Market, houses: &[&str], recipes: &[SkillRecipe], world: &WorldCatalogue, zones: &HashMap<u32, String>, updated: String, taken_at: i64) -> Leveling {
    let mut out = Leveling { version: VERSION, updated, credit: UMBRAL_CREDIT.into(), world_credit: eglink::CREDIT_EN.into(), ..Default::default() };
    let lessons = capital_core::world::lessons(&world.trainings);
    for key in houses {
        let Some(market) = market_key(key) else { continue };
        let side = capital_sources::marketdata::faction(market.house);
        let merchants = merchant_prices(world, zones, side);
        let Some(book) = price_book(settings, m, key, &merchants, taken_at) else { continue };
        out.houses.push(key.to_string());
        for (slug, _, name) in PROFESSIONS {
            let Some(v) = path_for_anyone(settings, &book, &market, recipes, slug, side, &merchants, &lessons) else { continue };
            if v.steps.is_empty() {
                continue;
            }
            let p = out.professions.entry(slug.to_string()).or_insert_with(|| Profession { name: name.to_string(), houses: BTreeMap::new() });
            p.houses.insert(key.to_string(), path_of(&v));
        }
    }
    out
}

// ------------------------------------------------------------ world values

/// A source's items at a house's one valuation (the farming index's).
fn farm_items(list: &[CatalogueDrop], book: &PriceBook) -> Vec<FarmItem> {
    list.iter()
        .map(|d| FarmItem {
            item_id: d.item_id,
            quantity: d.quantity,
            windows: d.windows,
            drops: d.drops,
            ask: book.craft_sale_price(d.item_id),
            sold_per_day: book.sold_per_day(d.item_id),
            merchant: book.item(d.item_id).and_then(|i| i.vendor_sell).filter(|v| *v > 0),
            deposits_lost: book.expected_deposit_loss(d.item_id, 1),
            bound: false,
            quest: d.quest,
        })
        .collect()
}

fn value_of(s: &CatalogueSource, drops: &HashMap<&str, Vec<CatalogueDrop>>, book: &PriceBook, settings: &Settings) -> (FarmValue, Vec<FarmItem>) {
    let items = drops.get(s.key.as_str()).map(|l| farm_items(l, book)).unwrap_or_default();
    let v = farm_value(s.windows, s.looked, s.empty, s.copper_per_window(), &items, book.fees.cut_bps, settings.market_share);
    (v, items)
}

fn drops_by_source(world: &WorldCatalogue) -> HashMap<&str, Vec<CatalogueDrop>> {
    let mut out: HashMap<&str, Vec<CatalogueDrop>> = HashMap::new();
    for d in &world.drops {
        out.entry(d.source.as_str()).or_default().push(d.clone());
    }
    out
}

/// The dungeons and raids with a boss the data places there, each with
/// its bosses' loot a clear at every house.
#[allow(clippy::too_many_arguments)]
pub fn dungeons(settings: &Settings, m: &Market, houses: &[&str], world: &WorldCatalogue, files: &[crate::relations::WorldFile], zones: &HashMap<u32, String>, updated: String, taken_at: i64) -> Dungeons {
    let mut out = Dungeons { version: VERSION, updated, credit: eglink::CREDIT_EN.into(), min_windows: crate::relations::MIN_WINDOWS, ..Default::default() };
    let boss_maps = bosses(files);
    let sources: HashMap<&str, &CatalogueSource> = world.sources.iter().map(|s| (s.key.as_str(), s)).collect();
    let creatures: HashMap<u32, &capital_core::world::CatalogueCreature> = world.creatures.iter().map(|c| (c.npc_id, c)).collect();
    let drops = drops_by_source(world);
    let mut books: Vec<(String, PriceBook)> = Vec::new();
    for key in houses {
        let Some(market) = market_key(key) else { continue };
        let merchants = merchant_prices(world, zones, capital_sources::marketdata::faction(market.house));
        if let Some(b) = price_book(settings, m, key, &merchants, taken_at) {
            out.houses.push(key.to_string());
            books.push((key.to_string(), b));
        }
    }
    for (map, name, raid) in INSTANCES {
        let mut d = Dungeon { map, name: name.to_string(), raid, ..Default::default() };
        let mut counted: Vec<&CatalogueSource> = Vec::new();
        let (mut lo, mut hi) = (u32::MAX, 0u32);
        for (npc, (boss_map, _)) in &boss_maps {
            if *boss_map != map {
                continue;
            }
            let boss_name = creatures.get(npc).map(|c| c.name.clone()).filter(|n| !n.is_empty()).unwrap_or_else(|| format!("#{npc}"));
            if let Some(c) = creatures.get(npc) {
                if let (Some(a), Some(b)) = (c.level_min, c.level_max) {
                    lo = lo.min(a);
                    hi = hi.max(b);
                }
            }
            let key = format!("npc:{npc}");
            match sources.get(key.as_str()) {
                Some(s) if s.windows >= crate::relations::MIN_WINDOWS => {
                    d.bosses.push((*npc, boss_name, s.windows));
                    counted.push(s);
                }
                Some(s) => d.too_few.push((*npc, boss_name, s.windows)),
                None => d.too_few.push((*npc, boss_name, 0)),
            }
        }
        if d.bosses.is_empty() && d.too_few.is_empty() {
            continue;
        }
        if hi > 0 {
            d.levels = Some((lo, hi));
        }
        for (key, book) in &books {
            let mut clear = Clear::default();
            let mut by_item: BTreeMap<ItemId, (f64, i64, bool)> = BTreeMap::new();
            for s in &counted {
                let (v, items) = value_of(s, &drops, book, settings);
                clear.value += v.per_kill;
                clear.coins += v.coins;
                clear.unpriced += v.unpriced;
                clear.rough += v.rough;
                for ((it, units), value) in items.iter().zip(v.units.iter()).zip(v.values.iter()) {
                    let Some(value) = value.filter(|v| *v > 0) else { continue };
                    if it.quest {
                        continue;
                    }
                    let auction = capital_core::world::unit_value(it, book.fees.cut_bps).1;
                    let e = by_item.entry(it.item_id).or_insert((0.0, value, auction));
                    e.0 += units;
                }
            }
            let mut top: Vec<(ItemId, f64, i64, u8)> = by_item.into_iter().map(|(id, (u, v, a))| (id, (u * 10_000.0).round() / 10_000.0, v, u8::from(a))).collect();
            top.sort_by(|a, b| (b.1 * b.2 as f64).total_cmp(&(a.1 * a.2 as f64)).then(a.0.cmp(&b.0)));
            top.truncate(TOP_ITEMS);
            clear.top = top;
            d.houses.insert(key.clone(), clear);
        }
        out.dungeons.push(d);
    }
    out
}

/// The places to farm at every house: per level band the creatures worth
/// the most a kill, per skill band the herbs and the veins worth the most
/// a node.
pub fn farming(settings: &Settings, m: &Market, houses: &[&str], world: &WorldCatalogue, zones: &HashMap<u32, String>, updated: String, taken_at: i64) -> Farming {
    let mut out = Farming {
        version: VERSION,
        updated,
        credit: eglink::CREDIT_EN.into(),
        min_windows: MIN_FARM_WINDOWS,
        level_bands: LEVEL_BANDS.to_vec(),
        skill_bands: SKILL_BANDS.to_vec(),
        ..Default::default()
    };
    let creatures: HashMap<u32, &capital_core::world::CatalogueCreature> = world.creatures.iter().map(|c| (c.npc_id, c)).collect();
    let objects: HashMap<u32, &str> = world.objects.iter().map(|(id, n)| (*id, n.as_str())).collect();
    let drops = drops_by_source(world);
    // The places, once: (band, name, zone, levels, skill, source).
    type Place<'a> = (String, String, String, Option<(u32, u32)>, Option<u32>, &'a CatalogueSource);
    let mut places: Vec<Place> = Vec::new();
    // Every creature that is no elite nor rare, with its highest level.
    let creature_levels: Vec<(&CatalogueSource, u32)> = world
        .sources
        .iter()
        .filter(|s| s.windows >= MIN_FARM_WINDOWS && s.kind == "npc" && s.spell.is_none())
        .filter_map(|s| {
            let c = creatures.get(&s.id).filter(|c| !c.tough())?;
            Some((s, c.level_max.or(s.level_max).filter(|l| *l > 0)?))
        })
        .collect();
    for s in world.sources.iter().filter(|s| s.windows >= MIN_FARM_WINDOWS) {
        let Some((map, _, _, _)) = s.spot() else { continue };
        let Some(zone) = zones.get(&map) else { continue };
        match (s.kind.as_str(), s.spell.and_then(gathering_of_spell)) {
            ("npc", None) => {
                let Some(c) = creatures.get(&s.id) else { continue };
                let Some(hi) = c.level_max.or(s.level_max) else { continue };
                if c.tough() {
                    continue;
                }
                let Some((a, b)) = LEVEL_BANDS.iter().find(|(a, b)| hi >= *a && hi <= *b) else { continue };
                places.push((format!("combat-{a}-{b}"), c.name.clone(), zone.clone(), Some((c.level_min.or(s.level_min).unwrap_or(hi), hi)), None, s));
            }
            ("object", Some(g @ ("herbalism" | "mining"))) => {
                let Some(name) = objects.get(&s.id) else { continue };
                let Some(skill) = node_skill(name) else { continue };
                let Some((a, b)) = SKILL_BANDS.iter().find(|(a, b)| skill >= *a && skill <= *b) else { continue };
                places.push((format!("{g}-{a}-{b}"), name.to_string(), zone.clone(), None, Some(skill), s));
            }
            _ => {}
        }
    }
    for key in houses {
        let Some(market) = market_key(key) else { continue };
        let merchants = merchant_prices(world, zones, capital_sources::marketdata::faction(market.house));
        let Some(book) = price_book(settings, m, key, &merchants, taken_at) else { continue };
        out.houses.push(key.to_string());
        let mut bands: BTreeMap<String, Vec<Spot>> = BTreeMap::new();
        // A creature's worth is weighed with its level's average, as in the
        // farming index: a lucky drop in ten windows does not come first.
        let rows: Vec<(u32, i64, u64)> = creature_levels.iter().map(|(s, level)| (*level, value_of(s, &drops, &book, settings).0.per_kill, s.windows)).collect();
        let averages = level_averages(&rows);
        for (band, name, zone, levels, skill, s) in &places {
            let (v, items) = value_of(s, &drops, &book, settings);
            if v.per_kill <= 0 {
                continue;
            }
            let v = v.weighed(s.windows, levels.and_then(|(_, hi)| averages.get(&level_band(hi)).copied()));
            let mut top: Vec<(ItemId, f64, i64)> = items
                .iter()
                .zip(v.units.iter().zip(v.values.iter()))
                .filter(|(it, (_, val))| !it.quest && val.is_some_and(|x| x > 0))
                .map(|(it, (u, val))| (it.item_id, (u * 10_000.0).round() / 10_000.0, val.unwrap_or(0)))
                .collect();
            top.sort_by(|a, b| (b.1 * b.2 as f64).total_cmp(&(a.1 * a.2 as f64)).then(a.0.cmp(&b.0)));
            top.truncate(3);
            bands.entry(band.clone()).or_default().push(Spot {
                name: name.clone(),
                zone: zone.clone(),
                levels: *levels,
                skill: *skill,
                value: v.per_kill,
                coins: v.coins,
                cap: v.cap_kills,
                after_cap: v.after_cap,
                rough: v.rough * 2 > v.per_kill,
                windows: s.windows,
                unpriced: v.unpriced,
                top,
            });
        }
        for spots in bands.values_mut() {
            // A creature or a node in the same zone is one place: its best
            // source.
            spots.sort_by(|a, b| b.value.cmp(&a.value).then(a.name.cmp(&b.name)));
            let mut seen = std::collections::HashSet::new();
            spots.retain(|s| seen.insert((s.name.clone(), s.zone.clone())));
            spots.truncate(TOP_PLACES);
        }
        out.houses_bands.insert(key.to_string(), bands);
    }
    out
}

#[cfg(test)]
mod tests {

    /// A dungeon's picture: the guide's instance of the same map, else of
    /// the same name; none when the guide has neither.
    #[test]
    fn dungeons_get_the_adventure_guides_picture() {
        use capital_sources::journal::JournalInstance;
        let mut d = Dungeons {
            dungeons: vec![
                Dungeon { map: 36, name: "The Deadmines".into(), ..Default::default() },
                Dungeon { map: 409, name: "Molten Core".into(), raid: true, ..Default::default() },
                Dungeon { map: 1, name: "Nowhere".into(), ..Default::default() },
            ],
            ..Default::default()
        };
        let guide = vec![
            JournalInstance { id: 63, name: "Deadmines".into(), map: Some(36), tile: Some("https://render.worldofwarcraft.com/eu/zones/deadmines-small.jpg".into()), ..Default::default() },
            JournalInstance { id: 741, name: "molten core".into(), map: None, tile: Some("https://render.worldofwarcraft.com/eu/zones/molten-core-small.jpg".into()), ..Default::default() },
        ];
        assert_eq!(attach_art(&mut d, &guide), 2);
        assert!(d.dungeons[0].art.as_deref().unwrap().ends_with("deadmines-small.jpg"), "by map");
        assert!(d.dungeons[1].art.as_deref().unwrap().ends_with("molten-core-small.jpg"), "by name");
        assert_eq!(d.dungeons[2].art, None);
        let json = serde_json::to_string(&d.dungeons[2]).unwrap();
        assert!(!json.contains("art"), "no picture, no field: {json}");
    }

    #[test]
    fn pictures_the_image_service_does_not_serve_are_dropped_or_replaced() {
        use capital_sources::journal::JournalInstance;
        let z = |f: &str| Some(format!("https://render.worldofwarcraft.com/eu/zones/{f}"));
        let mut guide = vec![
            JournalInstance { id: 1, name: "Stratholme - Main Gate".into(), map: Some(329), tile: z("stratholme---main-gate-small.jpg"), ..Default::default() },
            JournalInstance { id: 2, name: "Scholomance".into(), map: Some(289), tile: z("scholomance-small.jpg"), ..Default::default() },
            JournalInstance { id: 3, name: "Dire Maul - Capital Gardens".into(), map: Some(429), tile: z("dire-maul---capital-gardens-small.jpg"), ..Default::default() },
            JournalInstance { id: 4, name: "Dire Maul - Warpwood Quarter".into(), map: Some(429), tile: z("dire-maul---warpwood-quarter-small.jpg"), ..Default::default() },
        ];
        let there = ["stratholme-small.jpg", "scholomance-small.jpg", "dire-maul---warpwood-quarter-small.jpg"];
        let mut asked = Vec::new();
        let dropped = check_pictures(&mut guide, |u| {
            asked.push(u.to_string());
            there.iter().any(|f| u.ends_with(&format!("/{f}")))
        });
        assert_eq!(dropped, 1, "only the gardens have no picture at all");
        assert_eq!(guide[0].tile, z("stratholme-small.jpg"), "the whole place's picture");
        assert_eq!(guide[1].tile, z("scholomance-small.jpg"));
        assert_eq!(guide[2].tile, None);
        assert_eq!(guide[3].tile, z("dire-maul---warpwood-quarter-small.jpg"));
        assert_eq!(asked.iter().filter(|u| u.ends_with("/dire-maul-small.jpg")).count(), 1, "each address asked once");
        // The map's first instance with a picture.
        let mut d = Dungeons { dungeons: vec![Dungeon { map: 429, name: "Dire Maul".into(), ..Default::default() }], ..Default::default() };
        assert_eq!(attach_art(&mut d, &guide), 1);
        assert_eq!(d.dungeons[0].art, z("dire-maul---warpwood-quarter-small.jpg"));
        // Nothing served: the check failed, the pictures stay.
        let before = guide.clone();
        assert_eq!(check_pictures(&mut guide, |_| false), 0);
        assert_eq!(guide, before);
    }

    use super::*;
    use capital_core::world::{CatalogueCreature, CatalogueMerchant, CatalogueOffer};
    use capital_sources::marketdata::ItemMeta;

    fn market_data() -> (Index, Current) {
        let mut index = Index::default();
        let named = |n: &str, vendor: i64| ItemMeta { name: Some(n.into()), vendor: Some(vendor), quality: Some(2), ..Default::default() };
        index.items.insert(2589, named("Linen Cloth", 13));
        index.items.insert(5000, named("Fine Sword", 500));
        index.items.insert(6000, named("Soulbound Ring", 900));
        let mut current = Current::default();
        use capital_sources::marketdata::Row;
        current.houses.insert("eu-pvp-horde".into(), [(2589, Row::new(100, 90, 500, 20, Some(200.0))), (5000, Row::new(20_000, 19_000, 3, 3, None))].into_iter().collect());
        (index, current)
    }

    fn world() -> WorldCatalogue {
        WorldCatalogue {
            merchants: vec![
                CatalogueMerchant { npc_id: 1, name: "Trade Supplies".into(), side: Some("alliance".into()), map_id: Some(1429), ..Default::default() },
                CatalogueMerchant { npc_id: 2, name: "Goods".into(), side: Some("horde".into()), map_id: Some(1411), ..Default::default() },
            ],
            offers: vec![
                CatalogueOffer { npc_id: 1, item_id: 3371, costs: vec![(4, 3)], stack: 1, ..Default::default() },
                CatalogueOffer { npc_id: 2, item_id: 3371, costs: vec![(4, 5)], stack: 1, ..Default::default() },
                CatalogueOffer { npc_id: 2, item_id: 2320, costs: vec![(4, 50)], stack: 5, ..Default::default() },
                CatalogueOffer { npc_id: 2, item_id: 7777, costs: vec![(4, 10)], stack: 1, stock: Some(2), ..Default::default() },
            ],
            sources: vec![
                CatalogueSource { key: "npc:639".into(), kind: "npc".into(), id: 639, windows: 40, coins: 40, copper: 4_000, copper_windows: 40, ..Default::default() },
                CatalogueSource { key: "npc:646".into(), kind: "npc".into(), id: 646, windows: 2, ..Default::default() },
                CatalogueSource { key: "npc:30".into(), kind: "npc".into(), id: 30, windows: 100, looked: 100, empty: 0, positions: vec![(1429, 40.0, 40.0)], ..Default::default() },
                CatalogueSource { key: "npc:31".into(), kind: "npc".into(), id: 31, windows: 100, positions: vec![(1429, 50.0, 40.0)], ..Default::default() },
                CatalogueSource { key: "object:1617|spell:2366".into(), kind: "object".into(), id: 1617, spell: Some(2366), windows: 50, positions: vec![(1429, 41.0, 41.0)], ..Default::default() },
            ],
            drops: vec![
                CatalogueDrop { source: "npc:639".into(), item_id: 5000, drops: 10, quantity: 10, windows: 40, quest: false },
                CatalogueDrop { source: "npc:639".into(), item_id: 6000, drops: 20, quantity: 20, windows: 40, quest: false },
                CatalogueDrop { source: "npc:639".into(), item_id: 9999, drops: 40, quantity: 40, windows: 40, quest: true },
                CatalogueDrop { source: "npc:30".into(), item_id: 2589, drops: 50, quantity: 100, windows: 100, quest: false },
                CatalogueDrop { source: "npc:31".into(), item_id: 2589, drops: 50, quantity: 100, windows: 100, quest: false },
                CatalogueDrop { source: "object:1617|spell:2366".into(), item_id: 2589, drops: 50, quantity: 50, windows: 50, quest: false },
            ],
            creatures: vec![
                CatalogueCreature { npc_id: 639, name: "Edwin VanCleef".into(), level_min: Some(21), level_max: Some(21), classification: Some(1) },
                CatalogueCreature { npc_id: 646, name: "Mr. Smite".into(), level_min: Some(19), level_max: Some(19), classification: Some(1) },
                CatalogueCreature { npc_id: 30, name: "Forest Spider".into(), level_min: Some(5), level_max: Some(6), classification: Some(0) },
                CatalogueCreature { npc_id: 31, name: "Elite Spider".into(), level_min: Some(5), level_max: Some(6), classification: Some(1) },
            ],
            objects: vec![(1617, "Peacebloom".into())],
            ..Default::default()
        }
    }

    fn encounters() -> Vec<crate::relations::WorldFile> {
        vec![
            ("1.60.1.70205".into(), "encounters".into(), r#"{"encounters":{"1":{"name":"Edwin VanCleef","map":36,"bosses":[639],"kills":4}}}"#.into()),
            ("1.60.1.71346".into(), "encounters".into(), r#"{"encounters":{"1":{"name":"Edwin VanCleef","map":36,"bosses":[639],"kills":6},"2":{"name":"Mr. Smite","map":36,"bosses":[646],"kills":2}}}"#.into()),
        ]
    }

    fn zones() -> HashMap<u32, String> {
        [(1429, "Elwynn Forest".to_string()), (1411, "Durotar".to_string())].into_iter().collect()
    }

    #[test]
    fn houses_and_merchants() {
        let k = market_key("us-rp-pvp-blackwater").unwrap();
        assert_eq!((k.region, k.ruleset.as_str(), k.house), (Region::Us, "rp-pvp", House::Neutral));
        assert!(market_key("eu-normal").is_none() && market_key("xx-normal-horde").is_none());
        let w = world();
        let horde = merchant_prices(&w, &zones(), "horde");
        assert_eq!(horde[&3371].price, 5, "the Alliance merchant is not the Horde's");
        assert_eq!(horde[&2320].price, 10, "a stack of five for 50: 10 a unit");
        assert_eq!(horde[&2320].zone.as_deref(), Some("Durotar"));
        assert!(!horde.contains_key(&7777), "a limited stock is no merchant price");
        assert_eq!(merchant_prices(&w, &zones(), "alliance")[&3371].price, 3);
    }

    #[test]
    fn a_clear_is_its_bosses_loot_at_the_houses_prices() {
        let (index, current) = market_data();
        let m = Market { index: &index, current: &current, history: None };
        let settings = Settings::default();
        let d = dungeons(&settings, &m, &MAIN_HOUSES, &world(), &encounters(), &zones(), "t".into(), 0);
        assert_eq!(d.houses, vec!["eu-pvp-horde".to_string()], "only houses with prices");
        assert_eq!(d.dungeons.len(), 1);
        let dm = &d.dungeons[0];
        assert_eq!((dm.map, dm.name.as_str(), dm.raid, dm.levels), (36, "The Deadmines", false, Some((19, 21))));
        assert_eq!(dm.bosses, vec![(639, "Edwin VanCleef".to_string(), 40)]);
        assert_eq!(dm.too_few, vec![(646, "Mr. Smite".to_string(), 2)], "two windows say too little");
        let c = &dm.houses["eu-pvp-horde"];
        // A quarter of a sword at auction (20,000 less the 5 % cut and the
        // deposits expected to be lost), half a ring at its merchant price,
        // 100 copper.
        assert_eq!(c.coins, 100);
        let sword = c.top.iter().find(|t| t.0 == 5000).unwrap();
        assert_eq!((sword.1, sword.3), (0.25, 1));
        assert!(sword.2 > 15_000 && sword.2 < 19_000, "{sword:?}");
        let ring = c.top.iter().find(|t| t.0 == 6000).unwrap();
        assert_eq!((ring.1, ring.2, ring.3), (0.5, 900, 0), "not on sale: the merchant's price");
        assert!(!c.top.iter().any(|t| t.0 == 9999), "a quest item is worth nothing");
        assert_eq!(c.value, (0.25 * sword.2 as f64 + 450.0 + 100.0).round() as i64);
        assert_eq!(c.top[0].0, 5000, "the most behind the value first");
    }

    #[test]
    fn places_to_farm_by_level_and_skill() {
        let (index, current) = market_data();
        let m = Market { index: &index, current: &current, history: None };
        let f = farming(&Settings::default(), &m, &["eu-pvp-horde", "eu-pvp-alliance"], &world(), &zones(), "t".into(), 0);
        assert_eq!(f.houses, vec!["eu-pvp-horde".to_string()]);
        let bands = &f.houses_bands["eu-pvp-horde"];
        let combat = &bands["combat-1-20"];
        assert_eq!(combat.len(), 1, "the elite is left out: {combat:?}");
        let spider = &combat[0];
        assert_eq!((spider.name.as_str(), spider.zone.as_str(), spider.levels, spider.windows), ("Forest Spider", "Elwynn Forest", Some((5, 6)), 100));
        assert_eq!(spider.top[0].0, 2589);
        assert!((spider.top[0].1 - 1.0).abs() < 1e-9, "one cloth a kill");
        assert!(spider.value > 50 && spider.value < 95, "after the cut and the deposits: {spider:?}");
        // Ten windows with a sword in one of them do not outrank a hundred:
        // the average of its level counts for more.
        let mut w = world();
        w.sources.push(CatalogueSource { key: "npc:32".into(), kind: "npc".into(), id: 32, windows: 10, positions: vec![(1429, 60.0, 40.0)], ..Default::default() });
        w.drops.push(CatalogueDrop { source: "npc:32".into(), item_id: 5000, drops: 1, quantity: 1, windows: 10, quest: false });
        w.creatures.push(CatalogueCreature { npc_id: 32, name: "Lucky Boar".into(), level_min: Some(6), level_max: Some(7), classification: Some(0) });
        let lucky = farming(&Settings::default(), &m, &["eu-pvp-horde"], &w, &zones(), "t".into(), 0);
        let boar = lucky.houses_bands["eu-pvp-horde"]["combat-1-20"].iter().find(|s| s.name == "Lucky Boar").unwrap().clone();
        let own = boar.top[0].1 * boar.top[0].2 as f64;
        assert!((boar.value as f64) < own / 2.0 + 1.0, "{} of its own {own}", boar.value);
        let herbs = &bands["herbalism-1-75"];
        assert_eq!((herbs[0].name.as_str(), herbs[0].skill), ("Peacebloom", Some(1)));
        assert!(!bands.contains_key("combat-21-30"));
    }
}
