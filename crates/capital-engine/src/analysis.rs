//! Analytics exposed to the front-ends: crafting, planning, trading,
//! portfolio, accounting, alerts, routes.
//!
//! Locking rule: read the settings first, then take the database lock once;
//! never call another `Engine` method while holding it (the mutex is not
//! re-entrant).

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::auctions::MarketSnapshot;
use capital_core::character::{Character, Location};
use capital_core::crafting::{evaluate_all, CraftEvaluation};
use capital_core::forecast::{forecast, ForecastSpec};
use capital_core::ledger::{pnl, EntryKind, LedgerEntry, PnlReport};
use capital_core::market::MarketKey;
use capital_core::planner::{plan_with, PlanContext, PlannerParams, ProductionPlan};
use capital_core::portfolio::{value_characters, PortfolioSummary, ValuationParams};
use capital_core::pricing::PriceBook;
use capital_core::recipe::Recipe;
use capital_core::routes::{loop_length, plan_loop, Waypoint};
use capital_core::stats::{median_of_days, PricePoint};
use capital_core::trading::{find_flips, FlipOpportunity, FlipParams, Reference, ReferenceKind};
use capital_core::{ItemId, Timestamp, DAY};
use capital_savedvars::MapPoint;
use capital_store::{Store, WatchEntry};

use crate::settings::Settings;
use crate::{Engine, EngineError, Result};

/// Window used for reference prices ("normal" price of an item).
const REFERENCE_WINDOW: i64 = 14 * DAY;
/// How many crafts of a recipe the plan makes. The liquidity rule (each
/// unit at its chance of selling within the listings made) replaces the
/// share of the sales only once it passes the allocation test on two
/// houses in both readings (`capital backtest --allocation`); see the
/// changelog for the figures.
pub const QUANTITY_RULE: capital_core::planner::QuantityRule = capital_core::planner::QuantityRule::Share;
/// What the units already on sale do to the plan's batches: each says how
/// long it takes to sell behind them and stops where its last unit would
/// wait past [`SUPPLY_WAIT_DAYS`]; the crafts are ranked by return on the
/// copper, as before. Chosen by the supply test on real hourly data of two
/// houses (`capital backtest --source tk --supply`, budgets of 3 g to
/// 300 g): each day from a small budget that stays small, the owner's case,
/// it kept 98 % or more of the plan before's gold and left a sixth to a
/// half as many units unsold on the Roleplay house; with one purse carried
/// from day to day its gold stayed within 1 % of the plan before on the
/// Roleplay house and above it on the Normal one. Ranking by return a day
/// (`SupplyRule::Ranked`) sold faster but cost a fifth to a third of the
/// gold at small budgets on the Roleplay house (a tenth to a fifth on the
/// Normal one); see the changelog for the figures.
/// `SupplyRule::Shown` puts back the plan before it, the days to sell still
/// shown.
pub const SUPPLY_RULE: capital_core::planner::SupplyRule = capital_core::planner::SupplyRule::Bound;
/// The longest a batch's last unit may wait to sell behind the units on
/// sale and the player's own, under [`SUPPLY_RULE`]: three long auctions
/// (`capital_core::planner::SUPPLY_WAIT_DAYS`). One day sold fastest but
/// cost 10 to 13 % of the gold at small budgets on the Roleplay house (5
/// to 8 % on the Normal one).
pub const SUPPLY_WAIT_DAYS: f64 = capital_core::planner::SUPPLY_WAIT_DAYS;

/// "over a day", "over 3 days": past the longest wait a batch may have.
pub(crate) fn wait_words(settings: &Settings) -> String {
    if SUPPLY_WAIT_DAYS <= 1.0 {
        tr(settings, "oltre un giorno", "over a day")
    } else {
        tr(settings, &format!("oltre {SUPPLY_WAIT_DAYS:.0} giorni"), &format!("over {SUPPLY_WAIT_DAYS:.0} days"))
    }
}
/// Whether the prudent and balanced profiles change the plan. They do once
/// the prudent plan is shown, on the decision test, to lose less on the
/// worst fifth of the days than the bold one; until then the choice is
/// kept and the plan weighs the mean (`capital backtest --allocation`).
pub const RISK_PROFILES_IN_USE: bool = false;

/// The risk profile the plan applies: the one chosen when the profiles are
/// in use, else the mean.
pub(crate) fn applied_risk(settings: &Settings) -> capital_core::allocate::Risk {
    if RISK_PROFILES_IN_USE { settings.risk().0 } else { capital_core::allocate::Risk::Bold }
}
/// Days with a price an item needs in that window to have a reference.
const REFERENCE_MIN_DAYS: usize = 5;

/// Builds the price book of a market from its latest snapshot.
pub(crate) fn book_for(db: &Store, settings: &Settings, market: &MarketKey) -> Result<Option<(MarketSnapshot, PriceBook)>> {
    let Some(snapshot) = db.latest_snapshot(market)? else { return Ok(None) };
    let items = db.items()?;
    // What each item sold for this past week here: no sale is expected far
    // above it (a lone auction at ten times the price is no market).
    let usual = db.usual_prices(market, snapshot.taken_at)?;
    // Where the units on sale stand (the house's overview from
    // auctionhouse.tk.gg), for the batches' time to sell.
    let near = if settings.tk_sales { crate::tk::near_ask(db, market, snapshot.taken_at)? } else { HashMap::new() };
    let book = PriceBook::new(&snapshot, &items, settings.fees_for(market.house))
        .with_strategy(settings.sell_strategy)
        .with_usual((*usual).clone())
        .with_near_ask(near);
    Ok(Some((snapshot, book)))
}

/// Recipes from every source, de-duplicated: when the addon and a
/// catalogue describe the same craft (same product and reagents, or the
/// same spell), the addon's version wins because it is what the client
/// reports.
///
/// The sources number recipes differently: the addon (and the demo) by the
/// game's spell, the catalogues by Web API recipe. The two numberings
/// overlap on different recipes, so a catalogue's recipe is given the
/// game's spell when the catalogue says which it is, and its own number is
/// kept as a tagged alias (`recipe::api_id`): a character who knows spell
/// 10487 (Thick Armor Kit) does not thereby know recipe 10487 (Mooncloth).
pub(crate) fn merged_recipes(db: &Store) -> Result<Vec<Recipe>> {
    use capital_core::recipe::api_id;
    // What the leveling catalogue says of each number: the game's spell of
    // a Web API recipe id, and the recipes it lists by their spell alone.
    // The name settles which recipe a number is (the numbers overlap).
    let mut spell_of: HashMap<(u32, String), u32> = HashMap::new();
    for r in db.skill_recipes(None)? {
        spell_of.insert((r.recipe_id.unwrap_or(r.spell_id), r.name.to_lowercase()), r.spell_id);
    }
    let fold = |kept: &mut Recipe, other: Recipe| {
        for id in std::iter::once(other.spell_id).chain(other.aliases) {
            if id != kept.spell_id && !kept.aliases.contains(&id) {
                kept.aliases.push(id);
            }
        }
        if kept.cooldown_secs.is_none() {
            kept.cooldown_secs = other.cooldown_secs;
        }
        if kept.skill_required.is_none() {
            kept.skill_required = other.skill_required;
        }
        // The addon's version does not say which item teaches it.
        if kept.recipe_item_id.is_none() {
            kept.recipe_item_id = other.recipe_item_id;
        }
        for id in other.taught_by {
            if !kept.taught_by.contains(&id) {
                kept.taught_by.push(id);
            }
        }
    };
    let mut by_signature: BTreeMap<String, (Recipe, bool)> = BTreeMap::new();
    for (mut r, source) in db.recipes_with_source()? {
        let from_addon = source == "addon";
        if !from_addon && source != "demo" {
            let api = r.spell_id;
            r.spell_id = spell_of.get(&(api, r.name.to_lowercase())).copied().unwrap_or_else(|| api_id(api));
            if !r.aliases.contains(&api_id(api)) {
                r.aliases.push(api_id(api));
            }
        }
        let sig = format!(
            "{}|{}",
            r.product_id,
            r.normalized_reagents().iter().map(|g| format!("{}x{}", g.item_id, g.quantity)).collect::<Vec<_>>().join(",")
        );
        match by_signature.get_mut(&sig) {
            // Same craft from another source: remember its id as an alias,
            // so a recipe known under either id counts as known.
            Some((kept, kept_from_addon)) => {
                let mut other = r;
                if from_addon && !*kept_from_addon {
                    std::mem::swap(kept, &mut other);
                    *kept_from_addon = true;
                }
                fold(kept, other);
            }
            None => {
                by_signature.insert(sig, (r, from_addon));
            }
        }
    }
    // The same spell under two lists of materials (the catalogue and the
    // client disagree): one recipe, the client's materials.
    let mut out: Vec<(Recipe, bool)> = Vec::new();
    let mut at: HashMap<u32, usize> = HashMap::new();
    for (r, from_addon) in by_signature.into_values() {
        match at.get(&r.spell_id).copied() {
            Some(i) => {
                let (kept, kept_from_addon) = &mut out[i];
                let mut other = r;
                if from_addon && !*kept_from_addon {
                    std::mem::swap(kept, &mut other);
                    *kept_from_addon = true;
                }
                fold(kept, other);
            }
            None => {
                at.insert(r.spell_id, out.len());
                out.push((r, from_addon));
            }
        }
    }
    Ok(out.into_iter().map(|(r, _)| r).collect())
}

/// The character asked for, or the one a view of `market` is about: of the
/// characters trading there, the one that knows the most recipes (the
/// crafter), then the most recent. Not simply the last one played, which
/// may be a level-8 alt of the other faction.
fn pick_character<'a>(characters: &'a [Character], id: Option<&str>, market: &MarketKey) -> Option<&'a Character> {
    match id {
        Some(id) => characters.iter().find(|c| c.id == id),
        None => characters
            .iter()
            .filter(|c| c.trades_in(market))
            .max_by_key(|c| (c.known_recipe_set().len(), c.updated_at))
            .or_else(|| characters.first()),
    }
}

/// Recipes known by any character trading in `market` (by every character
/// when none does).
pub(crate) fn known_in_market(characters: &[Character], market: &MarketKey) -> HashSet<u32> {
    let traders: Vec<&Character> = characters.iter().filter(|c| c.trades_in(market)).collect();
    let pool: Vec<&Character> = if traders.is_empty() { characters.iter().collect() } else { traders };
    pool.iter().flat_map(|c| c.known_recipe_set()).collect()
}

/// Reference prices from local history: the median over the last two
/// weeks of each day's median market value, for the items priced on at
/// least [`REFERENCE_MIN_DAYS`] of those days. Days, not points: the
/// history holds one point a day where it was imported and one an hour
/// where the app ran, so counting points left a fresh install with no
/// reference at all (15 daily points never reach 24) and made the "14-day
/// median" of a running app the median of its last two days.
pub(crate) fn references(db: &Store, market: &MarketKey, now: Timestamp) -> Result<HashMap<ItemId, Reference>> {
    let since = now - REFERENCE_WINDOW;
    let series = db.market_value_series(market, since)?;
    Ok(series
        .into_iter()
        .filter_map(|(item, pts)| {
            let price = median_of_days(&pts, since, now + 1, REFERENCE_MIN_DAYS)?;
            Some((item, Reference { price, kind: ReferenceKind::HistoryMedian }))
        })
        .collect())
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CraftingView {
    pub market: String,
    pub character_name: Option<String>,
    pub evaluations: Vec<CraftEvaluation>,
    pub professions: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TradingView {
    pub market: String,
    pub flips: Vec<FlipOpportunity>,
    /// Listings cheaper than what a vendor pays for them.
    #[serde(default)]
    pub vendor_flips: Vec<capital_core::merchant::VendorFlip>,
    /// Gold per Merchant's Favor point, through each sellable reward.
    #[serde(default)]
    pub favor_values: Vec<capital_core::merchant::FavorValue>,
    /// Goods merchants sell for less than they net at auction here:
    /// bought from the merchant, sold at auction.
    #[serde(default)]
    pub merchant_resales: Vec<capital_core::merchant::MerchantResale>,
    /// Gear on sale here below what disenchanting it gives, on average
    /// (every one, whatever the characters' Enchanting: each says the
    /// skill it needs).
    #[serde(default)]
    pub disenchant_deals: Vec<capital_core::disenchant::DisenchantDeal>,
    /// Merchants the addon has seen selling for gold (none yet: the page
    /// says to open one in game).
    #[serde(default)]
    pub merchants_seen: u32,
    /// The highest Enchanting skill of the characters trading here (`None`:
    /// none has Enchanting): the deals to disenchant it reaches.
    #[serde(default)]
    pub enchanting: Option<u32>,
    /// True when references come from local history (otherwise from the
    /// current order book only, which is much less reliable).
    pub history_backed: bool,
}

/// Prices older than this make no deal to disenchant: the age past which
/// the trades between houses stop comparing a house's prices
/// (`cross_market`'s `STALE_SECS`), the bargains having no rule of their
/// own (they use the house's latest prices whatever their age).
pub const DISENCHANT_PRICES_SECS: i64 = 2 * DAY;

/// The Enchanting skill of a character (`None`: it has no Enchanting).
pub(crate) fn enchanting_skill(c: &Character) -> Option<u32> {
    c.professions.iter().find(|p| crate::leveling::profession_slug(&p.name) == Some("enchanting")).map(|p| p.rank)
}

/// Where the sales a day come from, as the batches say it: " (measured
/// here by auctionhouse.tk.gg, at least)", " (measured here)", " (the
/// region's estimate)".
pub(crate) fn origin_words(settings: &Settings, origin: &crate::tk::SalesOrigin) -> String {
    if origin.by_tk() {
        tr(settings, " (misurate qui da auctionhouse.tk.gg, almeno)", " (measured here by auctionhouse.tk.gg, at least)")
    } else if origin.measured() {
        tr(settings, " (misurate qui)", " (measured here)")
    } else {
        tr(settings, " (stima della regione)", " (the region's estimate)")
    }
}

/// Units sold a day as the pages write them: whole from 10, else one
/// decimal.
fn sold_words(sold: f64) -> String {
    if sold >= 10.0 {
        format!("{sold:.0}")
    } else {
        format!("{sold:.1}")
    }
}

/// What a trade's units are sized on: "Sales: 8.0 a day (measured
/// here)", or for a deal to disenchant the result that decides, "Soul
/// Dust sales: 120 a day (the region's estimate)".
pub(crate) fn sales_evidence(settings: &Settings, sold: f64, of: Option<&str>, origin: &crate::tk::SalesOrigin) -> String {
    let (n, src) = (sold_words(sold), origin_words(settings, origin));
    match of {
        Some(name) => tr(settings, &format!("Vendite di {name}: {n} al giorno{src}"), &format!("{name} sales: {n} a day{src}")),
        None => tr(settings, &format!("Vendite: {n} al giorno{src}"), &format!("Sales: {n} a day{src}")),
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AlertKind {
    /// One of the player's auctions has cheaper competition.
    Undercut,
    BelowTarget,
    AboveTarget,
    Bargain,
    StaleMarket,
    StaleCharacter,
    ForecastMove,
    /// A profession cooldown is ready again.
    CooldownReady,
    /// One of the player's auctions is probably sold (its units are no
    /// longer on sale in prices newer than the game's last look).
    Sold,
    /// Something the player holds is worth far more than its usual price:
    /// a moment to sell.
    PriceSpike,
    /// Something the player holds or watches has far fewer units on sale
    /// than usual, while it sells at least once a day and its price is not
    /// sliding: whoever sells now sets the price.
    SupplyDrop,
}

/// A held item's value this far above its 14-day median is a spike.
pub const SPIKE_RATIO: f64 = 1.5;
/// Units on sale below this share of the week's usual count: supply fell.
pub const SUPPLY_DROP_RATIO: f64 = 0.3;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Alert {
    pub kind: AlertKind,
    pub item_id: Option<ItemId>,
    pub title: String,
    pub detail: String,
    pub price: Option<i64>,
    pub reference: Option<i64>,
    /// 1 = info, 2 = opportunity, 3 = needs attention.
    pub severity: u8,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RoutePlan {
    pub zone: String,
    pub map_id: Option<u32>,
    pub points: Vec<MapPoint>,
    /// Loop length in map-percent units.
    pub length: f64,
    /// `/way` commands (TomTom syntax), one per point, in visiting order.
    pub way_commands: Vec<String>,
}

pub(crate) fn tr(settings: &Settings, it: &str, en: &str) -> String {
    if settings.language == "en" { en.to_string() } else { it.to_string() }
}

/// The planner's exclusions in the user's language, one line per reason
/// instead of one per recipe.
/// `50s`, `1g 20s`, `35c`: as the game writes amounts.
pub(crate) fn coins(copper: i64) -> String {
    let (g, s, c) = (copper / 10_000, (copper / 100) % 100, copper % 100);
    match (g, s, c) {
        (0, 0, c) => format!("{c}c"),
        (0, s, 0) => format!("{s}s"),
        (0, s, c) => format!("{s}s {c}c"),
        (g, 0, _) => format!("{g}g"),
        (g, s, _) => format!("{g}g {s}s"),
    }
}

/// When a batch sells, in words: within the hour, within the day, a little
/// over a day, about N days.
fn sell_when(settings: &Settings, days: f64) -> String {
    if days <= 1.0 / 24.0 {
        tr(settings, "entro un'ora", "within the hour")
    } else if days <= 1.0 {
        tr(settings, "in giornata", "within the day")
    } else if days < 1.5 {
        tr(settings, "in poco più di un giorno", "in a little over a day")
    } else {
        let n = days.round();
        tr(settings, &format!("in ~{n:.0} giorni"), &format!("in ~{n:.0} days"))
    }
}

/// How long a batch of `units` takes to sell behind the units on sale (the
/// player's own among them) at the sales a day the plan counts, and the
/// sentence that says it with where the sales come from: "Sells in ~2
/// days: 319 on sale, 198 a day (measured here by auctionhouse.tk.gg, at
/// least)."
pub(crate) fn sell_time_words(settings: &Settings, t: &capital_core::planner::SellTime, units: f64, origin: &crate::tk::SalesOrigin) -> (f64, String) {
    let on_sale = t.ahead + t.held;
    let days = if t.sold_per_day > 0.0 { (on_sale as f64 + units) / t.sold_per_day } else { f64::INFINITY };
    let sold = sold_words(t.sold_per_day);
    let source = origin_words(settings, origin);
    let when = sell_when(settings, days);
    (days, tr(settings, &format!("Si vende {when}: {on_sale} in vendita, {sold} al giorno{source}."), &format!("Sells {when}: {on_sale} on sale, {sold} a day{source}.")))
}

pub(crate) fn plan_notes(settings: &Settings, p: &ProductionPlan) -> Vec<String> {
    let list = |names: &[String]| {
        let shown = names.iter().take(4).map(String::as_str).collect::<Vec<_>>().join(", ");
        match names.len().saturating_sub(4) {
            0 => shown,
            more => format!("{shown} {}", tr(settings, &format!("e altre {more}"), &format!("and {more} more"))),
        }
    };
    let mut notes = Vec::new();
    if !p.no_volume.is_empty() {
        let n = p.no_volume.len();
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => tr(settings, "1 ricetta esclusa perché il prodotto non ha dati sui volumi di vendita", "1 recipe left out: no sales volume data for the product"),
                _ => tr(settings, &format!("{n} ricette escluse perché il prodotto non ha dati sui volumi di vendita"), &format!("{n} recipes left out: no sales volume data for the product")),
            },
            list(&p.no_volume)
        ));
    }
    if !p.low_demand.is_empty() {
        let n = p.low_demand.len();
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => tr(settings, "1 ricetta esclusa perché la domanda non basta per una sola creazione con la quota di mercato scelta", "1 recipe left out: demand too low for one craft at the chosen market share"),
                _ => tr(settings, &format!("{n} ricette escluse perché la domanda non basta per una sola creazione con la quota di mercato scelta"), &format!("{n} recipes left out: demand too low for one craft at the chosen market share")),
            },
            list(&p.low_demand)
        ));
    }
    if !p.saturated.is_empty() {
        let n = p.saturated.len();
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => tr(settings, "1 ricetta esclusa perché all'asta c'è già più di una settimana di vendite del prodotto", "1 recipe left out: more than a week of the product's sales is already listed"),
                _ => tr(settings, &format!("{n} ricette escluse perché all'asta c'è già più di una settimana di vendite del prodotto"), &format!("{n} recipes left out: more than a week of the product's sales is already listed")),
            },
            list(&p.saturated)
        ));
    }
    if !p.owned.is_empty() {
        let n = p.owned.len();
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => tr(settings, "1 ricetta esclusa perché hai già abbastanza prodotto da vendere (borse, banca, posta o all'asta)", "1 recipe left out: you already have enough of the product to sell (bags, bank, mail or on auction)"),
                _ => tr(settings, &format!("{n} ricette escluse perché hai già abbastanza prodotto da vendere (borse, banca, posta o all'asta)"), &format!("{n} recipes left out: you already have enough of the product to sell (bags, bank, mail or on auction)")),
            },
            list(&p.owned)
        ));
    }
    if !p.crumbs.is_empty() {
        let n = p.crumbs.len();
        let below = coins(p.crumbs_below);
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => tr(settings, &format!("1 ricetta esclusa perché il suo lotto renderebbe meno di {below} (non vale il tempo all'asta)"), &format!("1 recipe left out: its batch would earn less than {below} (not worth the time at the auction house)")),
                _ => tr(settings, &format!("{n} ricette escluse perché il loro lotto renderebbe meno di {below} (non vale il tempo all'asta)"), &format!("{n} recipes left out: their batch would earn less than {below} (not worth the time at the auction house)")),
            },
            list(&p.crumbs)
        ));
    }
    if !p.behind.is_empty() {
        let n = p.behind.len();
        let wait = wait_words(settings);
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => tr(settings, &format!("1 ricetta esclusa perché aspetterebbe {wait} dietro quelli già in vendita"), &format!("1 recipe left out: it would wait {wait} behind the units already on sale")),
                _ => tr(settings, &format!("{n} ricette escluse perché aspetterebbero {wait} dietro quelli già in vendita"), &format!("{n} recipes left out: they would wait {wait} behind the units already on sale")),
            },
            list(&p.behind)
        ));
    }
    if !p.slow.is_empty() {
        let n = p.slow.len();
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => tr(settings, "1 ricetta esclusa perché non si vende nelle aste che metti: resterebbe in banca", "1 recipe left out: it does not sell within the listings you make, it would stay in the bank"),
                _ => tr(settings, &format!("{n} ricette escluse perché non si vendono nelle aste che metti: resterebbero in banca"), &format!("{n} recipes left out: they do not sell within the listings you make, they would stay in the bank")),
            },
            list(&p.slow)
        ));
    }
    if p.crafts.is_empty() && notes.is_empty() {
        notes.push(tr(settings, "Nessuna ricetta nota e redditizia rientra nel budget con i prezzi attuali.", "No profitable, known recipe fits the budget with the current prices."));
    }
    notes
}

impl Engine {
    /// Profit of one craft of every recipe, ranked by daily potential.
    pub fn crafting(&self, market: &MarketKey, character_id: Option<&str>) -> Result<CraftingView> {
        let settings = self.settings()?;
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else {
            return Ok(CraftingView { market: market.id(), character_name: None, evaluations: vec![], professions: vec![] });
        };
        let characters = db.characters()?;
        // One character when asked; otherwise everything the account's
        // characters of this faction can craft.
        let character = character_id.and_then(|id| characters.iter().find(|c| c.id == id));
        let known: HashSet<u32> = match character {
            Some(c) => c.known_recipe_set(),
            None => known_in_market(&characters, market),
        };
        let recipes = merged_recipes(&db)?;
        let evaluations = evaluate_all(&book, &recipes, &known, &settings.crafting);
        let mut professions: Vec<String> = evaluations.iter().map(|e| e.profession.clone()).collect();
        professions.sort();
        professions.dedup();
        Ok(CraftingView { market: market.id(), character_name: character.map(|c| c.name.clone()), evaluations, professions })
    }

    /// Production plan for a character: how to spend `budget` (defaults to
    /// the character's gold).
    pub fn production_plan(&self, market: &MarketKey, character_id: Option<&str>, budget: Option<i64>, include_bank: bool) -> Result<ProductionPlan> {
        // With the bank, the mail too (and purchases on their way): all the
        // character owns, as the export to the game counts it.
        if include_bank {
            self.plan_with_stock(market, character_id, budget, |c| c.stock_with_deliveries())
        } else {
            self.plan_with_stock(market, character_id, budget, |c| c.stock(&[Location::Bags]))
        }
    }

    /// Each planned batch's days to sell and the sentence that says them
    /// ([`sell_time_words`]), in the plan's order.
    pub fn plan_sell_words(&self, market: &MarketKey, plan: &ProductionPlan, now: Timestamp) -> Result<Vec<Option<(f64, String)>>> {
        let settings = self.settings()?;
        let origin = self.sales_origin(market, now)?;
        Ok(plan.crafts.iter().map(|c| c.sell_time.as_ref().map(|t| sell_time_words(&settings, t, c.units, &origin))).collect())
    }

    /// The catalogue's items and the recipes plans are made of: for the
    /// tests that make plans on other data (`capital backtest --source tk
    /// --supply`).
    pub fn planning_inputs(&self) -> Result<(Vec<capital_core::item::ItemInfo>, Vec<capital_core::recipe::Recipe>)> {
        let db = self.db();
        Ok((db.items()?, merged_recipes(&db)?))
    }

    /// The character a plan of `market` is for (asked, or the market's
    /// crafter).
    pub fn planning_character(&self, market: &MarketKey, character_id: Option<&str>) -> Result<Option<Character>> {
        let characters = self.db().characters()?;
        Ok(pick_character(&characters, character_id, market).cloned())
    }

    /// Item names for display (the catalogue's, else `Item #id`).
    pub fn item_names(&self, ids: &[u32]) -> Result<HashMap<u32, String>> {
        let db = self.db();
        let mut out = HashMap::new();
        for id in ids {
            let name = db.item(*id)?.map(|i| i.name).unwrap_or_else(|| format!("Item #{id}"));
            out.insert(*id, name);
        }
        Ok(out)
    }

    /// The plan the addon receives: everything the character owns or has on
    /// its way counts (bags, bank, mail and purchases not yet collected), so
    /// the in-game shopping list never buys twice.
    pub fn addon_plan(&self, market: &MarketKey, character_id: Option<&str>) -> Result<ProductionPlan> {
        self.plan_with_stock(market, character_id, None, |c| c.stock_with_deliveries())
    }

    fn plan_with_stock(
        &self,
        market: &MarketKey,
        character_id: Option<&str>,
        budget: Option<i64>,
        stock_of: impl Fn(&Character) -> BTreeMap<u32, u64>,
    ) -> Result<ProductionPlan> {
        let settings = self.settings()?;
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else {
            return Err(EngineError::Invalid(tr(&settings, "Nessun dato di mercato: aggiorna il mercato.", "No market data: refresh the market first.")));
        };
        let characters = db.characters()?;
        let character = pick_character(&characters, character_id, market);
        let known: HashSet<u32> = character.map(|c| c.known_recipe_set()).unwrap_or_default();
        let recipes = merged_recipes(&db)?;
        let evaluations = evaluate_all(&book, &recipes, &known, &settings.crafting);
        // A cooldown craft that is not ready yet is no plan for now.
        let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
        let waiting: HashSet<u32> = character.map(|c| c.cooldowns.iter().filter(|(_, ready)| **ready > now).map(|(id, _)| *id).collect()).unwrap_or_default();
        let evaluations: Vec<CraftEvaluation> = evaluations.into_iter().filter(|e| !waiting.contains(&e.spell_id)).collect();
        let stock = character.map(stock_of).unwrap_or_default();
        drop(db);
        let bands = self.bands(market)?;
        let risk = applied_risk(&settings);
        // The liquidity cards of the products the plan may make.
        let mut curves = HashMap::new();
        if QUANTITY_RULE == capital_core::planner::QuantityRule::Liquidity {
            for e in evaluations.iter().filter(|e| e.complete && e.profit > 0) {
                curves.entry(e.product_id).or_insert(self.front_curve(market, e.product_id)?);
            }
        }
        // The profit bands tuned on the player's own results, while the
        // ladder uses them: the plan is the same (the share of the sales
        // does not look at the bands), its ranges move.
        let tuning = self.tuning(now)?;
        let (psi, stretch) = tuning.band_tuning();
        let tuned = bands.picks_ok().filter(|_| psi != 0.0 || stretch != 1.0).map(|b| b.tuned(psi, stretch));
        let ctx = PlanContext { quantity: QUANTITY_RULE, supply: SUPPLY_RULE, within_share: true, curves, bands: bands.picks_ok(), risk, seed: book.taken_at as u64 };
        let params = PlannerParams {
            budget: budget.unwrap_or_else(|| character.map(|c| c.money).unwrap_or(0)).max(0),
            reserve: settings.planner_reserve,
            max_market_share: settings.market_share,
            max_crafts_per_recipe: settings.planner_max_crafts,
            known_only: character.is_some(),
            // Products waiting to be sold, wherever they are.
            own_supply: character.map(|c| c.stock(&[Location::Bags, Location::Bank, Location::Mail, Location::Auctions])).unwrap_or_default(),
            wait_days: Some(SUPPLY_WAIT_DAYS),
            ..Default::default()
        };
        let mut p = plan_with(&book, &recipes, &evaluations, &stock, &params, &ctx);
        p.character_id = character.map(|c| c.id.clone());
        if let Some(tb) = tuned.as_ref().filter(|_| QUANTITY_RULE == capital_core::planner::QuantityRule::Share) {
            let t = plan_with(&book, &recipes, &evaluations, &stock, &params, &PlanContext { bands: Some(tb), ..ctx });
            if t.crafts.len() == p.crafts.len() && t.crafts.iter().zip(&p.crafts).all(|(a, b)| a.spell_id == b.spell_id && a.crafts == b.crafts) {
                for (c, tc) in p.crafts.iter_mut().zip(t.crafts) {
                    c.paper = c.outcome.take();
                    c.outcome = tc.outcome;
                    c.sample = tc.sample;
                }
                p.outcome = t.outcome;
            }
        }
        // The player's own results behind the ranges.
        let own = tuning.own_evidence();
        if own.level != capital_core::outcome::OwnLevel::None {
            for o in p.crafts.iter_mut().filter_map(|c| c.outcome.as_mut()).chain(p.outcome.as_mut()).filter(|o| o.evidence.ranged()) {
                o.own = own.clone();
            }
        }
        p.notes = plan_notes(&settings, &p);
        Ok(p)
    }

    /// Bargains to buy and relist in one house, resale to a merchant, goods
    /// a merchant sells for less than they net here and gear to buy and
    /// disenchant (trades between houses: [`Engine::cross_market`]).
    pub fn trading(&self, market: &MarketKey, budget: Option<i64>, now: Timestamp) -> Result<TradingView> {
        let settings = self.settings()?;
        let origin = self.sales_origin(market, now)?;
        let db = self.db();
        let all_offers = db.merchant_offers()?;
        let merchants_seen = all_offers.iter().filter(|o| o.price.is_some()).map(|o| o.npc_id).collect::<HashSet<_>>().len() as u32;
        let enchanting = db.characters()?.iter().filter(|c| c.trades_in(market)).filter_map(enchanting_skill).max();
        let Some((_, book)) = book_for(&db, &settings, market)? else {
            return Ok(TradingView {
                market: market.id(),
                flips: vec![],
                vendor_flips: vec![],
                favor_values: vec![],
                merchant_resales: vec![],
                disenchant_deals: vec![],
                merchants_seen,
                enchanting,
                history_backed: false,
            });
        };
        let refs = references(&db, market, now)?;
        let budget = budget.unwrap_or_else(|| {
            db.characters().ok().map(|cs| cs.iter().filter(|c| c.trades_in(market)).map(|c| c.money).sum()).unwrap_or(0)
        });
        let params = FlipParams {
            budget: budget.max(0),
            min_discount: settings.flip_min_discount,
            min_sold_per_day: settings.flip_min_sold_per_day,
            max_share: settings.market_share.max(0.05) * 2.5,
            ..Default::default()
        };
        let mut flips = find_flips(&book, &refs, &params);
        flips.truncate(200);
        // Each bargain's range, from the house's price bands.
        drop(db);
        let bands = self.bands(market)?;
        let none = capital_core::calibration::PriceBands::default();
        let price = bands.price_ok().unwrap_or(&none);
        let draws = capital_core::outcome::Draws::new(capital_core::outcome::SCENARIOS, capital_core::outcome::SEED, price.rho);
        for f in flips.iter_mut() {
            f.outcome = Some(capital_core::outcome::flip_outcome(&book, price, f, &draws).0);
        }

        // Vendor resale: instant profit, no auction cut, no risk.
        let vendor_flips = capital_core::merchant::vendor_flips(&book, |id| book.item(id).and_then(|i| i.vendor_sell), 100);
        // Merchant's Favor rewards of this side's quartermasters.
        let house = market.house.as_str();
        let tradeable = |id: ItemId| book.item(id).and_then(|i| i.binding).map(|b| b.tradeable()).unwrap_or(true);
        let offers: Vec<_> = all_offers
            .iter()
            .filter(|o| market.house == capital_core::market::House::Neutral || o.faction.as_deref().map(|f| f == house).unwrap_or(true))
            .cloned()
            .collect();
        let favor_values = capital_core::merchant::favor_values(&book, &offers, tradeable);
        // Goods a merchant of this side sells for less than they net here
        // (at the neutral house, a merchant of either side's), seen within
        // the history the app keeps (Settings: 30 days by default).
        let side = (market.house != capital_core::market::House::Neutral).then_some(house);
        let seen_since = now - i64::from(settings.history_days) * DAY;
        let mut merchant_resales = capital_core::merchant::merchant_resales(&book, &refs, &all_offers, &params, side, tradeable, seen_since);
        merchant_resales.truncate(200);
        for r in merchant_resales.iter_mut() {
            r.evidence = sales_evidence(&settings, r.sold_per_day, None, &origin);
        }
        // Gear below what disenchanting it gives, on prices that are current.
        let mut disenchant_deals = capital_core::disenchant::disenchant_deals(&book, &params, now, DISENCHANT_PRICES_SECS);
        disenchant_deals.truncate(200);
        for d in disenchant_deals.iter_mut() {
            let sold = d.results.iter().find(|r| r.item_id == d.binding).map_or(0.0, |r| r.sold_per_day);
            d.evidence = sales_evidence(&settings, sold, Some(&book.name(d.binding)), &origin);
        }
        Ok(TradingView { market: market.id(), flips, vendor_flips, favor_values, merchant_resales, disenchant_deals, merchants_seen, enchanting, history_backed: !refs.is_empty() })
    }

    /// Net worth of all characters, each valued in its own faction market.
    pub fn portfolio(&self, now: Timestamp) -> Result<PortfolioSummary> {
        let settings = self.settings()?;
        let db = self.db();
        let characters = db.characters()?;
        let mut groups: BTreeMap<String, (MarketKey, Vec<&Character>)> = BTreeMap::new();
        for c in &characters {
            if let Some(m) = c.home_market() {
                groups.entry(m.id()).or_insert_with(|| (m.clone(), Vec::new())).1.push(c);
            }
        }
        // The user's share of the sales, as every page that says how long
        // goods take to sell.
        let params = ValuationParams { liquidation_days: 7.0, market_share: settings.market_share, now, ..Default::default() };
        let mut total = PortfolioSummary::default();
        for (_, (market, chars)) in groups {
            let part = match book_for(&db, &settings, &market)? {
                Some((_, book)) => value_characters(&book, &chars, &params),
                None => {
                    // No prices for this market: count the gold only.
                    PortfolioSummary {
                        gold: chars.iter().map(|c| c.money.max(0)).sum(),
                        unvalued_units: chars.iter().flat_map(|c| &c.holdings).map(|h| h.quantity).sum(),
                        ..Default::default()
                    }
                }
            };
            total.gold += part.gold;
            total.goods_market_value += part.goods_market_value;
            total.goods_liquidation_value += part.goods_liquidation_value;
            total.unvalued_units += part.unvalued_units;
            for (k, v) in part.by_location {
                *total.by_location.entry(k).or_default() += v;
            }
            total.positions.extend(part.positions);
            total.stale_sections.extend(part.stale_sections);
        }
        total.positions.sort_by_key(|p| std::cmp::Reverse(p.market_value));
        Ok(total)
    }

    // -------------------------------------------------------------- ledger

    pub fn profit_and_loss(&self, from: Timestamp, to: Timestamp) -> Result<PnlReport> {
        let entries = self.db().ledger(i64::MIN / 2, to)?;
        Ok(pnl(&entries, from, to))
    }

    pub fn ledger_entries(&self, from: Timestamp, to: Timestamp) -> Result<Vec<LedgerEntry>> {
        Ok(self.db().ledger(from, to)?)
    }

    /// Records a manual ledger entry. Positive `amount` = income.
    pub fn add_ledger_entry(&self, character_id: &str, kind: EntryKind, item_name: &str, item_id: Option<ItemId>, quantity: u64, amount: i64, at: Timestamp, note: Option<String>) -> Result<String> {
        if item_name.chars().count() > 120 || note.as_ref().map(|n| n.chars().count() > 500).unwrap_or(false) {
            return Err(EngineError::Invalid("text too long".into()));
        }
        if amount.abs() > 10_000_000_000 {
            return Err(EngineError::Invalid("amount out of range".into()));
        }
        let id = format!("manual-{at}-{:08x}", (amount as u64).wrapping_mul(2654435761) ^ quantity);
        let entry = LedgerEntry {
            id: id.clone(),
            at,
            character_id: character_id.to_string(),
            kind,
            item_id,
            item_name: item_name.trim().to_string(),
            quantity,
            amount,
            fee: 0,
            counterparty: None,
            note,
        };
        self.db().insert_ledger(&[entry])?;
        Ok(id)
    }

    pub fn delete_ledger_entry(&self, id: &str) -> Result<bool> {
        Ok(self.db().delete_ledger_entry(id)?)
    }

    // ----------------------------------------------------------- characters

    pub fn characters(&self) -> Result<Vec<Character>> {
        Ok(self.db().characters()?)
    }

    pub fn delete_character(&self, id: &str) -> Result<bool> {
        Ok(self.db().delete_character(id)?)
    }

    // ------------------------------------------------------------ watchlist

    pub fn watch(&self, market: &MarketKey, item: ItemId, below: Option<i64>, above: Option<i64>, now: Timestamp) -> Result<()> {
        self.db().set_watch(&WatchEntry { market: market.id(), item_id: item, alert_below: below, alert_above: above, note: None, created_at: now })?;
        Ok(())
    }

    pub fn unwatch(&self, market: &MarketKey, item: ItemId) -> Result<bool> {
        Ok(self.db().remove_watch(&market.id(), item)?)
    }

    pub fn watchlist(&self) -> Result<Vec<WatchEntry>> {
        Ok(self.db().watchlist()?)
    }

    /// Alerts for the market: watchlist thresholds, large bargains on
    /// watched or held items, stale data.
    pub fn alerts(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<Alert>> {
        let settings = self.settings()?;
        // Own auctions first, then cooldowns that came back in the last
        // day (each takes the database lock on its own).
        let mut out = self.sold_alerts(market, now)?;
        out.extend(self.undercut_alerts(market, now)?);
        for cd in self.cooldowns(market, now)? {
            if !cd.ready_at.is_some_and(|at| at <= now && now - at <= DAY) {
                continue;
            }
            out.push(Alert {
                kind: AlertKind::CooldownReady,
                item_id: None,
                title: tr(&settings, &format!("{} pronto", cd.name), &format!("{} ready", cd.name)),
                detail: match cd.profit {
                    Some(p) if p > 0 => tr(
                        &settings,
                        &format!("{}: tempo di ricarica finito, profitto atteso {} a creazione.", cd.character, capital_core::money::format_money(p)),
                        &format!("{}: cooldown over, expected profit {} per craft.", cd.character, capital_core::money::format_money(p)),
                    ),
                    _ => tr(&settings, &format!("{}: cooldown terminato.", cd.character), &format!("{}: cooldown over.", cd.character)),
                },
                price: None,
                reference: cd.profit,
                severity: 2,
            });
        }
        let db = self.db();
        let Some((snapshot, book)) = book_for(&db, &settings, market)? else { return Ok(out) };
        if snapshot.age(now) > 6 * 3_600 {
            out.push(Alert {
                kind: AlertKind::StaleMarket,
                item_id: None,
                title: tr(&settings, "Prezzi non aggiornati", "Prices are out of date"),
                detail: tr(
                    &settings,
                    &format!("L'ultimo snapshot ha {} ore.", snapshot.age(now) / 3_600),
                    &format!("The latest snapshot is {} hours old.", snapshot.age(now) / 3_600),
                ),
                price: None,
                reference: None,
                severity: 3,
            });
        }
        let refs = references(&db, market, now)?;
        let held: HashSet<ItemId> = db.characters()?.iter().flat_map(|c| c.holdings.iter().map(|h| h.item_id)).collect();
        for w in db.watchlist()?.iter().filter(|w| w.market == market.id()) {
            let Some(q) = book.quote(w.item_id) else { continue };
            let name = book.name(w.item_id);
            if let Some(t) = w.alert_below.filter(|t| q.min_buyout <= *t) {
                out.push(Alert {
                    kind: AlertKind::BelowTarget,
                    item_id: Some(w.item_id),
                    title: tr(&settings, &format!("{name} sotto la soglia"), &format!("{name} below target")),
                    detail: format!("{} ≤ {}", capital_core::money::format_money(q.min_buyout), capital_core::money::format_money(t)),
                    price: Some(q.min_buyout),
                    reference: Some(t),
                    severity: 2,
                });
            }
            if let Some(t) = w.alert_above.filter(|t| q.min_buyout >= *t) {
                out.push(Alert {
                    kind: AlertKind::AboveTarget,
                    item_id: Some(w.item_id),
                    title: tr(&settings, &format!("{name} sopra la soglia"), &format!("{name} above target")),
                    detail: format!("{} ≥ {}", capital_core::money::format_money(q.min_buyout), capital_core::money::format_money(t)),
                    price: Some(q.min_buyout),
                    reference: Some(t),
                    severity: 2,
                });
            }
        }
        let watched: HashSet<ItemId> = db.watchlist()?.iter().filter(|w| w.market == market.id()).map(|w| w.item_id).collect();
        // What the player holds, by item (every character trading here).
        let mut units: HashMap<ItemId, u64> = HashMap::new();
        for c in db.characters()?.iter().filter(|c| c.trades_in(market)) {
            for h in c.holdings.iter().filter(|h| !h.bound) {
                *units.entry(h.item_id).or_default() += h.quantity;
            }
        }
        let money = |c: i64| capital_core::money::format_money(c);
        for (item, held_units) in &units {
            let (Some(q), Some(r)) = (book.quote(*item), refs.get(item)) else { continue };
            if r.price > 0 && q.market_value as f64 >= r.price as f64 * SPIKE_RATIO && q.sold_per_day.unwrap_or(0.0) >= 1.0 {
                let pct = (q.market_value as f64 / r.price as f64 - 1.0) * 100.0;
                let name = book.name(*item);
                out.push(Alert {
                    kind: AlertKind::PriceSpike,
                    item_id: Some(*item),
                    title: tr(&settings, &format!("Prezzo alto: {name}"), &format!("High price: {name}")),
                    detail: tr(
                        &settings,
                        &format!("Vale {}, il {pct:.0}% sopra la sua mediana a 14 giorni ({}): buon momento per vendere i {held_units} che hai.", money(q.market_value), money(r.price)),
                        &format!("Worth {}, {pct:.0}% above its 14-day median ({}): a good moment to sell the {held_units} you hold.", money(q.market_value), money(r.price)),
                    ),
                    price: Some(q.market_value),
                    reference: Some(r.price),
                    severity: 2,
                });
            }
        }
        for item in units.keys().chain(watched.iter()).copied().collect::<HashSet<_>>() {
            let Some(q) = book.quote(item) else { continue };
            // The week's usual count: the median over its days of each day's
            // median, three days at least (days, not points, as the
            // references).
            let week: Vec<PricePoint> = db.history(market, item, now - 7 * DAY)?.iter().map(|h| PricePoint { at: h.at, price: h.quantity as i64 }).collect();
            let Some(usual) = median_of_days(&week, now - 7 * DAY, now + 1, 3) else { continue };
            // Few on sale sets the price only where buyers are: a sale a day
            // at least, and a price that is not sliding under its usual one
            // (fewer listings of something nobody buys, or that is losing
            // value, is no seller's market).
            let demand = q.sold_per_day.is_some_and(|s| s >= 1.0);
            let sliding = book.usual(item).is_some_and(|u| q.market_value < u);
            if usual >= 20 && (q.quantity as f64) < usual as f64 * SUPPLY_DROP_RATIO && demand && !sliding {
                let name = book.name(item);
                out.push(Alert {
                    kind: AlertKind::SupplyDrop,
                    item_id: Some(item),
                    title: tr(&settings, &format!("Pochi in vendita: {name}"), &format!("Few on sale: {name}")),
                    detail: tr(
                        &settings,
                        &format!("In vendita {} contro i soliti {usual} della settimana: chi vende ora detta il prezzo.", q.quantity),
                        &format!("{} on sale against the week's usual {usual}: whoever sells now sets the price.", q.quantity),
                    ),
                    price: Some(q.min_buyout),
                    reference: None,
                    severity: 2,
                });
            }
        }
        for (item, r) in &refs {
            if !(watched.contains(item) || held.contains(item)) {
                continue;
            }
            let Some(q) = book.quote(*item) else { continue };
            if q.min_buyout > 0 && (q.min_buyout as f64) < r.price as f64 * 0.7 && q.sold_per_day.unwrap_or(0.0) >= 1.0 {
                out.push(Alert {
                    kind: AlertKind::Bargain,
                    item_id: Some(*item),
                    title: tr(&settings, &format!("Occasione: {}", book.name(*item)), &format!("Bargain: {}", book.name(*item))),
                    detail: tr(
                        &settings,
                        &format!("Minimo {} contro una mediana a 14 giorni di {}.", capital_core::money::format_money(q.min_buyout), capital_core::money::format_money(r.price)),
                        &format!("Minimum {} against a 14-day median of {}.", capital_core::money::format_money(q.min_buyout), capital_core::money::format_money(r.price)),
                    ),
                    price: Some(q.min_buyout),
                    reference: Some(r.price),
                    severity: 2,
                });
            }
        }
        // Forecast moves on watched items (hourly model, next 24 h). The
        // review of the old forecast asked to hold this alert until moves of
        // 10 % called this way went the right way 65 % of the times at
        // least (they went it 54 %); the forecast drawn back toward the week
        // went it 75 % (344 calls; a week of 60 busy items, hourly:
        // `capital backtest --hourly`). A thin sample: measure it again.
        for item in &watched {
            let pts: Vec<PricePoint> = db.history(market, *item, now - 21 * DAY)?.iter().map(|h| PricePoint { at: h.at, price: h.market_value }).collect();
            if let Some(f) = forecast(&pts, ForecastSpec::HOURLY) {
                if f.confidence != capital_core::forecast::Confidence::Low && f.expected_change_pct.abs() >= 10.0 {
                    out.push(Alert {
                        kind: AlertKind::ForecastMove,
                        item_id: Some(*item),
                        title: tr(&settings, &format!("Previsione: {}", book.name(*item)), &format!("Forecast: {}", book.name(*item))),
                        detail: format!("{:+.1}% / 24h ({})", f.expected_change_pct, f.model.label()),
                        price: Some(f.last_price),
                        reference: f.points.last().map(|p| p.mean),
                        severity: 1,
                    });
                }
            }
        }
        for c in db.characters()? {
            if now - c.updated_at > 7 * DAY && c.trades_in(market) {
                out.push(Alert {
                    kind: AlertKind::StaleCharacter,
                    item_id: None,
                    title: tr(&settings, &format!("{}: dati vecchi", c.name), &format!("{}: data is old", c.name)),
                    detail: tr(&settings, "Entra con il personaggio e fai /reload per aggiornare.", "Log in with the character and /reload to update."),
                    price: None,
                    reference: None,
                    severity: 1,
                });
            }
        }
        out.sort_by_key(|a| std::cmp::Reverse(a.severity));
        Ok(out)
    }

    // --------------------------------------------------------------- routes

    pub fn map_points(&self) -> Result<Vec<MapPoint>> {
        Ok(self.db().points()?.into_iter().map(|(p, _)| p).collect())
    }

    pub fn delete_map_point(&self, id: &str) -> Result<bool> {
        Ok(self.db().delete_point(id)?)
    }

    /// Imports points from JSON (`[{zone, map_id, x, y, name, kind}]`), e.g.
    /// a route shared by another player.
    pub fn import_map_points_json(&self, json: &str, now: Timestamp) -> Result<u32> {
        #[derive(Deserialize)]
        struct P {
            zone: String,
            #[serde(default)]
            map_id: Option<u32>,
            x: f64,
            y: f64,
            name: String,
            #[serde(default)]
            kind: Option<String>,
        }
        if json.len() > 4 * 1024 * 1024 {
            return Err(EngineError::Invalid("file too large".into()));
        }
        let list: Vec<P> = serde_json::from_str(json).map_err(|e| EngineError::Invalid(format!("invalid points file: {e}")))?;
        let points: Vec<MapPoint> = list
            .into_iter()
            .enumerate()
            .filter(|(_, p)| (0.0..=100.0).contains(&p.x) && (0.0..=100.0).contains(&p.y) && p.zone.chars().count() <= 80 && p.name.chars().count() <= 80)
            .map(|(i, p)| MapPoint {
                id: format!("import-{now}-{i}"),
                zone: p.zone,
                map_id: p.map_id,
                x: p.x,
                y: p.y,
                name: p.name,
                kind: p.kind.unwrap_or_else(|| "manual".into()),
                at: now,
                character_id: None,
            })
            .collect();
        Ok(self.db().upsert_points(&points, "import")? as u32)
    }

    /// A closed farming loop over the points of one zone.
    pub fn route(&self, zone: &str, kind: Option<&str>) -> Result<RoutePlan> {
        let points: Vec<MapPoint> = self
            .map_points()?
            .into_iter()
            .filter(|p| p.zone == zone && kind.map(|k| p.kind == k).unwrap_or(true))
            .collect();
        let wps: Vec<Waypoint> = points.iter().map(|p| Waypoint { x: p.x, y: p.y }).collect();
        let order = plan_loop(&wps, 0);
        let length = loop_length(&wps, &order);
        let ordered: Vec<MapPoint> = order.iter().map(|i| points[*i].clone()).collect();
        let way_commands = ordered.iter().map(way_command).collect();
        Ok(RoutePlan { zone: zone.to_string(), map_id: ordered.first().and_then(|p| p.map_id), points: ordered, length, way_commands })
    }
}

/// `/way` command in TomTom syntax (`/way #mapID x y title` when the map id
/// is known). Titles are reduced to safe characters.
pub fn way_command(p: &MapPoint) -> String {
    let title: String = p.name.chars().filter(|c| c.is_alphanumeric() || " '-".contains(*c)).take(60).collect();
    match p.map_id {
        Some(id) => format!("/way #{id} {:.2} {:.2} {title}", p.x, p.y),
        None => format!("/way {:.2} {:.2} {title}", p.x, p.y),
    }
}
