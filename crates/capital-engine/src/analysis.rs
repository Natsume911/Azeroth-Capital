//! Analytics exposed to the front-ends: crafting, planning, trading,
//! portfolio, accounting, alerts, routes.
//!
//! Locking rule: read the settings first, then take the database lock once;
//! never call another `Engine` method while holding it (the mutex is not
//! re-entrant).

use std::sync::Arc;
use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::auctions::MarketSnapshot;
use capital_core::character::{Character, Location};
use capital_core::crafting::{evaluate_all_with, CraftEvaluation, DisenchantOffer, Makers};
use capital_core::disenchant::ObservedBand;
use capital_core::forecast::{forecast, ForecastSpec};
use capital_core::ledger::{pnl, EntryKind, LedgerEntry, PnlReport};
use capital_core::market::MarketKey;
use capital_core::planner::{plan_with, PlanContext, PlannerParams, ProductionPlan};
use capital_core::portfolio::{value_characters, PortfolioSummary, ValuationParams};
use capital_core::pricing::PriceBook;
use capital_core::recipe::Recipe;
use capital_core::routes::{loop_length, plan_loop, Waypoint};
use capital_core::stats::{median_of_days, PricePoint};
use capital_core::trading::{bargain_spots, find_flips, still_there_of_all, BargainSpot, FlipOpportunity, FlipParams, Reference, ReferenceKind};
use capital_core::{ItemId, Timestamp, DAY};
use capital_savedvars::MapPoint;
use capital_store::{Store, WatchEntry};

use crate::settings::Settings;
use crate::{Engine, EngineError, Result};
use crate::i18n::trf;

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
        trf(settings, "oltre {supply_wait_days} giorni", "over {supply_wait_days} days", &[("supply_wait_days", &format!("{SUPPLY_WAIT_DAYS:.0}"))])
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
/// The computer's clock, for the callers that give no `now`.
pub(crate) fn wall_clock() -> Timestamp {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

/// Days with a price an item needs in that window to have a reference.
const REFERENCE_MIN_DAYS: usize = 5;

/// The price book of a market from its latest snapshot, and that snapshot:
/// built once and shared until the database changes ([`Store::kept`]). Of the
/// settings only those named in the key count.
/// "Prices read 2 hours ago: at this age about 6 bargains in 10 are still
/// there.": what the age of the prices (`secs`) says of the bargains found
/// at them ([`still_there_of_all`]).
pub(crate) fn still_words(settings: &Settings, secs: i64) -> String {
    let hours = secs.max(0) as f64 / 3_600.0;
    let n = ((still_there_of_all(hours) * 10.0).round() as i64).clamp(1, 9);
    // (Rounded as every other age: `ago_words`.)
    match hours.round() as i64 {
        _ if hours < 1.0 => trf(settings, "Prezzi letti meno di un'ora fa: a quest'età circa {n} affari su 10 ci sono ancora.", "Prices read less than an hour ago: at this age about {n} bargains in 10 are still there.", &[("n", &n)]),
        1 => trf(settings, "Prezzi letti un'ora fa: a quest'età circa {n} affari su 10 ci sono ancora.", "Prices read an hour ago: at this age about {n} bargains in 10 are still there.", &[("n", &n)]),
        h if hours < 48.0 => trf(settings, "Prezzi letti {h} ore fa: a quest'età circa {n} affari su 10 ci sono ancora.", "Prices read {h} hours ago: at this age about {n} bargains in 10 are still there.", &[("h", &h), ("n", &n)]),
        _ => trf(settings, "Prezzi letti {d} giorni fa: a quest'età circa {n} affari su 10 ci sono ancora.", "Prices read {d} days ago: at this age about {n} bargains in 10 are still there.", &[("d", &(secs / DAY)), ("n", &n)]),
    }
}

pub(crate) fn book_for(db: &Store, settings: &Settings, market: &MarketKey) -> Result<Option<(Arc<MarketSnapshot>, Arc<PriceBook>)>> {
    let key = format!("book:{}:{:?}:{:?}:{}", market.id(), settings.fees_for(market.house), settings.sell_strategy, settings.tk_sales);
    Ok((*db.kept(&key, || new_book(db, settings, market))?).clone())
}

fn new_book(db: &Store, settings: &Settings, market: &MarketKey) -> Result<Option<(Arc<MarketSnapshot>, Arc<PriceBook>)>> {
    let Some(snapshot) = db.latest_snapshot(market)? else { return Ok(None) };
    let items = db.items()?;
    // What each item sold for this past week here: no sale is expected far
    // above it (a lone auction at ten times the price is no market). An
    // item a hotfix moved this week counts only its days since.
    let regimes = crate::hotfix::regimes(&items, market);
    let usual = crate::hotfix::usual_prices(db, market, snapshot.taken_at, &regimes)?;
    // Where the units on sale stand (the house's overview from
    // auctionhouse.tk.gg), for the batches' time to sell.
    let near = if settings.tk_sales { crate::tk::near_ask(db, market, snapshot.taken_at)? } else { HashMap::new() };
    // The player's own auctions among them: nobody can buy those back.
    let (here, mut own) = (market.id(), HashMap::new());
    for ((house, item), listed) in crate::own_auctions::own_listings(&db.characters()?, snapshot.taken_at) {
        if house == here {
            own.insert(item, listed);
        }
    }
    let book = PriceBook::new(&snapshot, &items, settings.fees_for(market.house))
        .with_strategy(settings.sell_strategy)
        .with_usual(usual.prices)
        .with_usual_units(usual.units)
        .with_fresh(usual.fresh)
        .with_unsettled(usual.unsettled)
        .with_world_moves(crate::moves::world_moves(db, snapshot.taken_at)?)
        .with_near_ask(near)
        .with_own(own);
    Ok(Some((Arc::new(snapshot), Arc::new(book))))
}

/// What the resales of a house are worked out from, for any character
/// ([`Engine::resales_for`]).
struct ResalesOf<'a> {
    market: &'a MarketKey,
    settings: &'a Settings,
    book: &'a PriceBook,
    refs: &'a HashMap<ItemId, Reference>,
    offers: &'a crate::world::ResaleOffers,
}

/// Whether an item may be offered to list: not one that never can be (bound
/// when picked up, a quest item: the game client's word over the
/// catalogues'), nor what the player never wants offered.
fn may_list<'a>(settings: &'a Settings, book: &'a PriceBook) -> impl Fn(ItemId) -> bool + 'a {
    |id| !settings.excluded_items.contains(&id) && book.item(id).and_then(|i| i.binding).map_or(true, |b| b.tradeable())
}

/// What the player asks of a bargain, or of a merchant's goods to resell.
fn flip_params(settings: &Settings, budget: i64) -> FlipParams {
    FlipParams {
        budget,
        min_discount: settings.flip_min_discount,
        min_sold_per_day: settings.flip_min_sold_per_day,
        max_share: deal_share(settings),
        ..Default::default()
    }
}

/// The recipes a page may offer: [`merged_recipes`] less those that make or
/// ask for an item the player never wants offered.
pub(crate) fn offered_recipes(db: &Store, settings: &Settings) -> Result<Vec<Recipe>> {
    let mut recipes = merged_recipes(db)?;
    recipes.retain(|r| settings.may_offer(r.product_id, &r.reagents));
    Ok(recipes)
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
    Ok((*db.kept("recipes", || merge_recipes(db))?).clone())
}

fn merge_recipes(db: &Store) -> Result<Vec<Recipe>> {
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
    // A cooldown no source gave: the game's own table, by the spell (a
    // client that is not in English names a transmute its own way).
    Ok(out
        .into_iter()
        .map(|(mut r, _)| {
            r.cooldown_secs = r.cooldown();
            r
        })
        .collect())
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
    crafters_in(characters, market).iter().flat_map(|c| c.known_recipe_set()).collect()
}

fn crafters_in<'a>(characters: &'a [Character], market: &MarketKey) -> Vec<&'a Character> {
    let traders: Vec<&Character> = characters.iter().filter(|c| c.trades_in(market)).collect();
    if traders.is_empty() { characters.iter().collect() } else { traders }
}

/// The reagents a crafter makes for less than it buys them, for `character`
/// or, without one, for each of those [`known_in_market`] counts: every
/// page that shows a craft's profit weighs it with them. (Never one that
/// asks for an item the player never wants offered.)
pub(crate) fn makers_in(recipes: &[Recipe], settings: &Settings, characters: &[Character], character: Option<&Character>, market: &MarketKey) -> Makers {
    let pool = character.map_or_else(|| crafters_in(characters, market), |c| vec![c]);
    let slug = |p: &str| crate::leveling::profession_slug(p).unwrap_or(p).to_string();
    Makers::named(recipes.iter().filter(|r| settings.may_offer(r.product_id, &r.reagents)), pool.into_iter().map(|c| c.known_recipe_set()), slug)
}

/// Reference prices from local history: the median over the last two
/// weeks of each day's median market value, for the items priced on at
/// least [`REFERENCE_MIN_DAYS`] of those days. Days, not points: the
/// history holds one point a day where it was imported and one an hour
/// where the app ran, so counting points left a fresh install with no
/// reference at all (15 daily points never reach 24) and made the "14-day
/// median" of a running app the median of its last two days. An item a
/// hotfix moved counts only its days since its new level started
/// (`crate::hotfix`): none until it has five of them.
pub(crate) fn references(db: &Store, market: &MarketKey, now: Timestamp) -> Result<HashMap<ItemId, Reference>> {
    let since = now - REFERENCE_WINDOW;
    let month = month_of(db, market, now)?;
    let regimes = crate::hotfix::regimes_of(db, market)?;
    Ok(month
        .iter()
        .filter_map(|(item, pts)| {
            let price = median_of_days(from(pts, since), regimes.since(*item, since, now), now + 1, REFERENCE_MIN_DAYS)?;
            Some((*item, Reference { price, kind: ReferenceKind::HistoryMedian }))
        })
        .collect())
}

/// A house's market values by item, oldest first.
pub(crate) type Series = BTreeMap<ItemId, Vec<PricePoint>>;

/// Days [`month_of`] goes back: the longest window a page looks at.
pub(crate) const MONTH_DAYS: i64 = 31;

/// The market values of a house over the last month, read once for every
/// page until new prices come: [`from`] gives an item's points of a
/// shorter window.
pub(crate) fn month_of(db: &Store, market: &MarketKey, now: Timestamp) -> Result<Arc<Series>> {
    let since = (now.div_euclid(DAY) - MONTH_DAYS) * DAY;
    db.kept(&format!("month:{}:{since}", market.id()), || Ok(db.market_value_series(market, since)?))
}

/// The points at or after `since` of an item's points, oldest first.
pub(crate) fn from(points: &[PricePoint], since: Timestamp) -> &[PricePoint] {
    &points[points.partition_point(|p| p.at < since)..]
}

/// Where a house's history over the references' window comes from, when
/// the addon's own scans ([`capital_store::ADDON_HISTORY_SOURCE`]) filled
/// days the app had none of: "Prezzi abituali: anche dalle tue scansioni
/// in gioco (6 giorni su 14)". `None` when the app's own sources cover it.
pub(crate) fn history_origin_words(db: &Store, settings: &Settings, market: &MarketKey, now: Timestamp) -> Result<Option<String>> {
    let window = REFERENCE_WINDOW / DAY;
    let (days, _) = db.history_days_of(market, capital_store::ADDON_HISTORY_SOURCE, now - REFERENCE_WINDOW)?;
    Ok((days > 0).then(|| {
        trf(settings, "Prezzi abituali: anche dalle tue scansioni in gioco ({days} giorni su {window}).", "Usual prices: also from your in-game scans ({days} days of {window}).", &[("days", &days), ("window", &window)])
    }))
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
    /// The items bargains come back on here, each with the price to buy it
    /// under ([`crate::spots`]); none before the website's list was read.
    #[serde(default)]
    pub spots: Vec<BargainSpot>,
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
    /// Where the history behind the references comes from, when the
    /// addon's own scans filled days the app had none of ("Usual prices:
    /// also from your in-game scans, 6 days of 14").
    #[serde(default)]
    pub history_origin: Option<String>,
    /// How the bargains found at this house lately turned out, in a
    /// sentence ([`crate::proof`]); none without enough results.
    #[serde(default)]
    pub proof: Option<String>,
    /// When the prices the bargains were found at were read.
    pub priced_at: Option<Timestamp>,
    /// How many of the bargains are still there at that age, in words.
    pub still: Option<String>,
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

/// The player's share of a result's sales a day that gear disenchanted may
/// count on: the bargains' share (`FlipParams::max_share`), for the gear
/// bought to disenchant and the gear crafted to disenchant alike.
pub(crate) fn deal_share(settings: &Settings) -> f64 {
    settings.market_share.max(0.05) * 2.5
}

/// Disenchanting as the third outlet of what the recipes make
/// ([`capital_core::crafting::craft_value_with`]): who of the account can
/// disenchant a product, at what value, and what is never disenchanted.
///
/// * Who: a character trading at the house whose Enchanting reaches the
///   item ([`capital_core::disenchant::required_skill`]): the crafter
///   first, else the highest skill (the gear goes to it by mail). A product
///   bound when made stays with whoever makes it: only the crafter (or,
///   when no crafter is given, an enchanter who knows the recipe).
/// * The value: what one gives on average at the house's prices after the
///   cut, from the game's rules and the player's own disenchants of its
///   band ([`capital_core::disenchant::offer`]); none
///   when a result has no price or no known sales (the results' cap at the
///   bargains' share, [`deal_share`]).
/// * Never: the profession tools ([`capital_core::crafting::TOOLS`]), what
///   a character wears, anything a recipe uses as a material (the path to
///   300 and the plan may need it).
pub(crate) struct DisenchantOutlet {
    /// (id, name, Enchanting skill, recipes known) of each enchanter.
    enchanters: Vec<(String, String, u32, HashSet<u32>)>,
    crafter: Option<String>,
    kept: HashSet<ItemId>,
    observed: HashMap<String, ObservedBand>,
    share: f64,
}

impl DisenchantOutlet {
    pub(crate) fn new(db: &Store, settings: &Settings, characters: &[Character], market: &MarketKey, recipes: &[Recipe], crafter: Option<&Character>) -> Result<Self> {
        let enchanters: Vec<(String, String, u32, HashSet<u32>)> =
            characters.iter().filter(|c| c.trades_in(market)).filter_map(|c| Some((c.id.clone(), c.name.clone(), enchanting_skill(c)?, c.known_recipe_set()))).collect();
        let mut kept: HashSet<ItemId> = capital_core::crafting::TOOLS.into_iter().collect();
        kept.extend(characters.iter().flat_map(|c| c.holdings.iter().filter(|h| h.location == Location::Equipped).map(|h| h.item_id)));
        kept.extend(recipes.iter().flat_map(|r| r.reagents.iter().map(|g| g.item_id)));
        let observed = if enchanters.is_empty() { HashMap::new() } else { db.disenchant_bands()? };
        Ok(DisenchantOutlet { enchanters, crafter: crafter.map(|c| c.id.clone()), kept, observed, share: deal_share(settings) })
    }

    /// The offer for what `recipe` makes, and who disenchants it.
    pub(crate) fn offer(&self, book: &PriceBook, recipe: &Recipe) -> Option<DisenchantOffer> {
        if self.enchanters.is_empty() || self.kept.contains(&recipe.product_id) {
            return None;
        }
        let info = book.item(recipe.product_id)?;
        let mut offer = capital_core::disenchant::offer(book, info, &self.observed, self.share)?;
        let tradeable = info.binding.map_or(true, |b| b.tradeable());
        let who = self
            .enchanters
            .iter()
            .filter(|(id, _, skill, known)| {
                *skill >= offer.skill
                    && (tradeable
                        || match &self.crafter {
                            Some(c) => c == id,
                            None => recipe.is_known_by(known),
                        })
            })
            .max_by(|a, b| {
                let mine = |e: &(String, String, u32, HashSet<u32>)| self.crafter.as_ref() == Some(&e.0);
                mine(a).cmp(&mine(b)).then(a.2.cmp(&b.2)).then(b.1.cmp(&a.1))
            })?;
        offer.by = Some(who.1.clone());
        Some(offer)
    }
}

/// Where the sales a day come from, as the batches say it, observed first:
/// " (measured here by auctionhouse.tk.gg, at least)", " (inferred here
/// from consecutive scans)", " (the region's estimate)".
pub(crate) fn origin_words(settings: &Settings, origin: &crate::tk::SalesOrigin) -> String {
    if origin.by_tk() {
        tr(settings, " (misurate qui da auctionhouse.tk.gg, almeno)", " (measured here by auctionhouse.tk.gg, at least)")
    } else if origin.measured() {
        tr(settings, " (dedotte qui da due scansioni successive)", " (inferred here from consecutive scans)")
    } else {
        tr(settings, " (stima della regione)", " (the region's estimate)")
    }
}

/// [`origin_words`] for one item: "at least your own sales" when its
/// figure is the player's own sales of the week here (observed first).
pub(crate) fn item_origin_words(settings: &Settings, origin: &crate::tk::SalesOrigin, item: ItemId) -> String {
    match origin.own.get(&item) {
        Some(n) => trf(settings, " (almeno le tue vendite qui: {n} in 7 giorni)", " (at least your own sales here: {n} in 7 days)", &[("n", n)]),
        None => origin_words(settings, origin),
    }
}

/// What a line's units are sized on, for one item: "Sales: 8.0 a day
/// (measured here …)", its words observed first ([`item_origin_words`]).
pub(crate) fn sales_evidence(settings: &Settings, item: ItemId, sold: f64, of: Option<&str>, origin: &crate::tk::SalesOrigin) -> String {
    let (n, src) = (sold_words(sold), item_origin_words(settings, origin, item));
    match of {
        Some(name) => trf(settings, "Vendite di {name}: {n} al giorno{src}", "{name} sales: {n} a day{src}", &[("name", &name), ("n", &n), ("src", &src)]),
        None => trf(settings, "Vendite: {n} al giorno{src}", "Sales: {n} a day{src}", &[("n", &n), ("src", &src)]),
    }
}

/// What a disenchant's value rests on, after the sales' words: "; your
/// disenchants of this band counted: 34" when the player's own are in it,
/// nothing for the estimate from the game's rules alone.
pub(crate) fn observed_words(settings: &Settings, observed: Option<u32>) -> String {
    match observed {
        Some(n) => trf(settings, "; contati i tuoi disincanti di questa fascia: {n}", "; your disenchants of this band counted: {n}", &[("n", &n)]),
        None => String::new(),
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
    /// The day's copy of the data could not be made.
    NoBackup,
}

/// A held item's price (the lowest asked) this far above its 14-day median is a spike.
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

// The pair of a message in the settings' language (crate::i18n).
pub(crate) use crate::i18n::tr;

/// The planner's exclusions in the user's language, one line per reason
/// instead of one per recipe.
/// `50s`, `1g 20s`, `35c`: as the game writes amounts, with the
/// language's letters (`coin.gold`… in its catalogue).
pub(crate) fn coins(lang: &str, copper: i64) -> String {
    crate::i18n::coins(lang, copper)
}

/// When a batch sells, in words: within the hour, within the day, a little
/// over a day, about N days.
pub(crate) fn sell_when(settings: &Settings, days: f64) -> String {
    if days <= 1.0 / 24.0 {
        tr(settings, "entro un'ora", "within the hour")
    } else if days <= 1.0 {
        tr(settings, "in giornata", "within the day")
    } else if days < 1.5 {
        tr(settings, "in poco più di un giorno", "in a little over a day")
    } else {
        let n = days.round();
        trf(settings, "in ~{n} giorni", "in ~{n} days", &[("n", &format!("{n:.0}"))])
    }
}

/// What to make before a batch, for less than buying it: "Craft 12 Bolt of
/// Mageweave first: it costs you less than buying it"; `None` when nothing.
/// The addon says the same in game (Crafting.lua `C.FirstText`).
pub fn make_words(settings: &Settings, makes: impl IntoIterator<Item = (u32, String)>) -> Option<String> {
    let list: Vec<String> = makes.into_iter().filter(|(n, _)| *n > 0).map(|(n, name)| format!("{n} {name}")).collect();
    (!list.is_empty()).then(|| trf(settings, "Crea prima {list}: ti costa meno che comprarli", "Craft {list} first: it costs you less than buying them", &[("list", &list.join(", "))]))
}

/// What to do to buy essences by way of the other essence of their tier
/// (`name`: the one bought, `wanted`: the one needed), in a sentence: "Buy
/// 2 Greater Eternal Essence to split (right-click): 6 Lesser Eternal
/// Essence at 1g 20s each instead of 1g 50s"; without "instead of" when
/// fewer are on sale as they are. The addon says the same in game
/// (Disenchant.lua `D.BuyText`).
pub fn essence_words(settings: &Settings, name: &str, wanted: &str, b: &capital_core::disenchant::EssenceBuy) -> String {
    use capital_core::disenchant::{essence_each, Conversion};
    let lang = settings.language.as_str();
    let (each, direct) = essence_each(b);
    let made = match b.way {
        Conversion::Split => b.units * 3,
        Conversion::Join => b.units / 3,
    };
    let (n, each) = (b.units.to_string(), crate::i18n::coins(lang, each));
    let made = made.to_string();
    let base: [(&str, &dyn std::fmt::Display); 5] = [("n", &n), ("name", &name), ("made", &made), ("wanted", &wanted), ("each", &each)];
    match (b.way, direct) {
        (Conversion::Split, Some(d)) => {
            let d = crate::i18n::coins(lang, d);
            trf(settings, "Compra {n} {name} da dividere (clic destro): {made} {wanted} a {each} l'una invece di {direct}", "Buy {n} {name} to split (right-click): {made} {wanted} at {each} each instead of {direct}", &[base[0], base[1], base[2], base[3], base[4], ("direct", &d)])
        }
        (Conversion::Split, None) => trf(settings, "Compra {n} {name} da dividere (clic destro): {made} {wanted} a {each} l'una", "Buy {n} {name} to split (right-click): {made} {wanted} at {each} each", &base),
        (Conversion::Join, Some(d)) => {
            let d = crate::i18n::coins(lang, d);
            trf(settings, "Compra {n} {name} da unire (clic destro): {made} {wanted} a {each} l'una invece di {direct}", "Buy {n} {name} to combine (right-click): {made} {wanted} at {each} each instead of {direct}", &[base[0], base[1], base[2], base[3], base[4], ("direct", &d)])
        }
        (Conversion::Join, None) => trf(settings, "Compra {n} {name} da unire (clic destro): {made} {wanted} a {each} l'una", "Buy {n} {name} to combine (right-click): {made} {wanted} at {each} each", &base),
    }
}

/// Essences held sold converted first, in a sentence (`name`: the essence
/// made): "Combine them before selling (right-click): 2 Greater Eternal
/// Essence fetch 1g more".
pub fn essence_sale_words(settings: &Settings, name: &str, s: &capital_core::disenchant::EssenceSale) -> String {
    let (made, gain) = (s.made.to_string(), crate::i18n::coins(&settings.language, s.gain));
    let values: [(&str, &dyn std::fmt::Display); 3] = [("made", &made), ("name", &name), ("gain", &gain)];
    match s.way {
        capital_core::disenchant::Conversion::Join => {
            trf(settings, "Uniscile prima di vendere (clic destro): {made} {name} rendono {gain} in più", "Combine them before selling (right-click): {made} {name} fetch {gain} more", &values)
        }
        capital_core::disenchant::Conversion::Split => {
            trf(settings, "Dividile prima di vendere (clic destro): {made} {name} rendono {gain} in più", "Split them before selling (right-click): {made} {name} fetch {gain} more", &values)
        }
    }
}

/// How long a batch of `units` takes to sell behind the units on sale (the
/// player's own among them) at the sales a day the plan counts, and the
/// sentence that says it with where the sales come from: "Sells in ~2
/// days: 319 on sale, 198 a day (measured here by auctionhouse.tk.gg, at
/// least)."
///
/// The one figure of a batch's days to cash
/// ([`capital_core::planner::SellTime::days_for`]): Production shows it,
/// today's plan shows it for the same batch, the game's tooltip too.
pub(crate) fn sell_time_words(settings: &Settings, t: &capital_core::planner::SellTime, units: f64, origin: &crate::tk::SalesOrigin) -> (f64, String) {
    let days = t.days_for(units).unwrap_or(f64::INFINITY);
    (days, queue_words(settings, days, t.ahead + t.held, t.sold_per_day, &origin_words(settings, origin)))
}

/// "Si vende in ~2 giorni: 319 in vendita, 198 al giorno (stima della
/// regione)." — the sentence of the days in the queue
/// ([`capital_core::planner::queue_days`]): when, the units on sale ahead
/// (the player's own among them), the sales a day and where they come from
/// (`source`, [`origin_words`]).
pub(crate) fn queue_words(settings: &Settings, days: f64, on_sale: u64, sold_per_day: f64, source: &str) -> String {
    let sold = sold_words(sold_per_day);
    let when = if days.is_finite() { sell_when(settings, days) } else { tr(settings, "chissà quando", "who knows when") };
    trf(settings, "Si vende {when}: {on_sale} in vendita, {sold} al giorno{source}.", "Sells {when}: {on_sale} on sale, {sold} a day{source}.", &[("when", &when), ("on_sale", &on_sale), ("sold", &sold), ("source", &source)])
}

pub(crate) fn plan_notes(settings: &Settings, p: &ProductionPlan) -> Vec<String> {
    let list = |names: &[String]| {
        let shown = names.iter().take(4).map(String::as_str).collect::<Vec<_>>().join(", ");
        match names.len().saturating_sub(4) {
            0 => shown,
            more => format!("{shown} {}", trf(settings, "e altre {more}", "and {more} more", &[("more", &more)])),
        }
    };
    let mut notes = Vec::new();
    if !p.no_volume.is_empty() {
        let n = p.no_volume.len();
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => tr(settings, "1 ricetta esclusa perché il prodotto non ha dati sui volumi di vendita", "1 recipe left out: no sales volume data for the product"),
                _ => trf(settings, "{n} ricette escluse perché il prodotto non ha dati sui volumi di vendita", "{n} recipes left out: no sales volume data for the product", &[("n", &n)]),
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
                _ => trf(settings, "{n} ricette escluse perché la domanda non basta per una sola creazione con la quota di mercato scelta", "{n} recipes left out: demand too low for one craft at the chosen market share", &[("n", &n)]),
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
                _ => trf(settings, "{n} ricette escluse perché all'asta c'è già più di una settimana di vendite del prodotto", "{n} recipes left out: more than a week of the product's sales is already listed", &[("n", &n)]),
            },
            list(&p.saturated)
        ));
    }
    if let Some(first) = p.shared.first() {
        let n = p.shared.len();
        let names: Vec<String> = p.shared.iter().map(|s| s.name.clone()).collect();
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => trf(settings, "1 ricetta esclusa perché condivide il cooldown con {name}: se ne fa una alla volta", "1 recipe left out: it shares its cooldown with {name}, one of them at a time", &[("name", &first.with)]),
                _ => trf(settings, "{n} ricette escluse perché condividono il cooldown con {name}: se ne fa una alla volta", "{n} recipes left out: they share their cooldown with {name}, one of them at a time", &[("n", &n), ("name", &first.with)]),
            },
            list(&names)
        ));
    }
    if !p.owned.is_empty() {
        let n = p.owned.len();
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => tr(settings, "1 ricetta esclusa perché hai già abbastanza prodotto da vendere (borse, banca, posta o all'asta)", "1 recipe left out: you already have enough of the product to sell (bags, bank, mail or on auction)"),
                _ => trf(settings, "{n} ricette escluse perché hai già abbastanza prodotto da vendere (borse, banca, posta o all'asta)", "{n} recipes left out: you already have enough of the product to sell (bags, bank, mail or on auction)", &[("n", &n)]),
            },
            list(&p.owned)
        ));
    }
    if !p.crumbs.is_empty() {
        let n = p.crumbs.len();
        let below = coins(&settings.language, p.crumbs_below);
        notes.push(format!(
            "{}: {}.",
            match n {
                1 => trf(settings, "1 ricetta esclusa perché il suo lotto renderebbe meno di {below} (non vale il tempo all'asta)", "1 recipe left out: its batch would earn less than {below} (not worth the time at the auction house)", &[("below", &below)]),
                _ => trf(settings, "{n} ricette escluse perché il loro lotto renderebbe meno di {below} (non vale il tempo all'asta)", "{n} recipes left out: their batch would earn less than {below} (not worth the time at the auction house)", &[("n", &n), ("below", &below)]),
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
                1 => trf(settings, "1 ricetta esclusa perché aspetterebbe {wait} dietro quelli già in vendita", "1 recipe left out: it would wait {wait} behind the units already on sale", &[("wait", &wait)]),
                _ => trf(settings, "{n} ricette escluse perché aspetterebbero {wait} dietro quelli già in vendita", "{n} recipes left out: they would wait {wait} behind the units already on sale", &[("n", &n), ("wait", &wait)]),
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
                _ => trf(settings, "{n} ricette escluse perché non si vendono nelle aste che metti: resterebbero in banca", "{n} recipes left out: they do not sell within the listings you make, they would stay in the bank", &[("n", &n)]),
            },
            list(&p.slow)
        ));
    }
    let only: Vec<String> = p.crafts.iter().filter(|c| c.only_today).map(|c| c.name.clone()).collect();
    if !only.is_empty() {
        notes.push(format!(
            "{}: {}.",
            match only.len() {
                1 => tr(settings, "1 ricetta del piano rende solo al prezzo di oggi, più alto del solito", "1 recipe of the plan pays only at today's price, higher than usual"),
                n => trf(settings, "{n} ricette del piano rendono solo al prezzo di oggi, più alto del solito", "{n} recipes of the plan pay only at today's price, higher than usual", &[("n", &n)]),
            },
            list(&only)
        ));
    }
    if p.crafts.is_empty() && notes.is_empty() {
        notes.push(tr(settings, "Nessuna ricetta nota e redditizia rientra nel budget con i prezzi attuali.", "No profitable, known recipe fits the budget with the current prices."));
    }
    notes
}

impl Engine {
    /// Profit of one craft of every recipe, ranked by daily potential; those
    /// that make or ask for an item the player never wants offered left out.
    pub fn crafting(&self, market: &MarketKey, character_id: Option<&str>) -> Result<CraftingView> {
        self.crafting_of(market, character_id, offered_recipes)
    }

    /// [`Engine::crafting`] of every recipe, offered or not: what a craft
    /// already made was worth.
    pub(crate) fn crafting_all(&self, market: &MarketKey, character_id: Option<&str>) -> Result<CraftingView> {
        self.crafting_of(market, character_id, |db, _| merged_recipes(db))
    }

    fn crafting_of(&self, market: &MarketKey, character_id: Option<&str>, recipes: impl Fn(&Store, &Settings) -> Result<Vec<Recipe>>) -> Result<CraftingView> {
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
        let recipes = recipes(&db, &settings)?;
        let outlet = DisenchantOutlet::new(&db, &settings, &characters, market, &recipes, character)?;
        let makers = makers_in(&recipes, &settings, &characters, character, market);
        let evaluations = evaluate_all_with(&book, &recipes, &known, &settings.crafting, Some(&makers), |r| outlet.offer(&book, r));
        let mut professions: Vec<String> = evaluations.iter().map(|e| e.profession.clone()).collect();
        professions.sort();
        professions.dedup();
        Ok(CraftingView { market: market.id(), character_name: character.map(|c| c.name.clone()), evaluations, professions })
    }

    /// Production plan for a character: how to spend `budget` (defaults to
    /// the character's gold), at this moment of the computer's clock.
    pub fn production_plan(&self, market: &MarketKey, character_id: Option<&str>, budget: Option<i64>, include_bank: bool) -> Result<ProductionPlan> {
        self.production_plan_at(market, character_id, budget, include_bank, wall_clock())
    }

    /// [`Engine::production_plan`] at `now`: the cooldowns still running then
    /// are left out, whatever the computer's clock says (the same input
    /// gives the same plan).
    pub fn production_plan_at(&self, market: &MarketKey, character_id: Option<&str>, budget: Option<i64>, include_bank: bool, now: Timestamp) -> Result<ProductionPlan> {
        // With the bank, the mail too (and purchases on their way): all the
        // character owns, as the export to the game counts it.
        if include_bank {
            self.plan_with_stock(market, character_id, budget, now, |c| c.stock_with_deliveries())
        } else {
            self.plan_with_stock(market, character_id, budget, now, |c| c.stock(&[Location::Bags]))
        }
    }

    /// Each planned batch's days to sell and the sentence that says them
    /// ([`sell_time_words`]), in the plan's order.
    pub fn plan_sell_words(&self, market: &MarketKey, plan: &ProductionPlan, now: Timestamp) -> Result<Vec<Option<(f64, String)>>> {
        let settings = self.settings()?;
        let origin = self.sales_origin(market, now)?;
        Ok(plan.crafts.iter().map(|c| c.sell_time.as_ref().map(|t| sell_time_words(&settings, t, c.units, &origin))).collect())
    }

    /// Each shopping line's purchase by way of the other essence of its
    /// tier, in words ([`essence_words`]), in the plan's order.
    pub fn plan_buy_words(&self, plan: &ProductionPlan) -> Result<Vec<Option<String>>> {
        let settings = self.settings()?;
        let ids: Vec<u32> = plan.shopping.iter().filter_map(|s| s.convert.map(|c| c.item_id)).collect();
        let names = self.item_names(&ids)?;
        Ok(plan
            .shopping
            .iter()
            .map(|s| s.convert.as_ref().map(|c| essence_words(&settings, names.get(&c.item_id).map_or("", String::as_str), &s.name, c)))
            .collect())
    }

    /// What each batch has made first, in words ([`make_words`]), in the
    /// plan's order.
    pub fn plan_make_words(&self, plan: &ProductionPlan) -> Result<Vec<Option<String>>> {
        let settings = self.settings()?;
        Ok(plan.crafts.iter().map(|c| make_words(&settings, c.makes.iter().map(|m| (m.crafts, m.item_name.clone())))).collect())
    }

    /// How the crafter makes each reagent it makes, in words, by recipe and
    /// reagent: "You make it yourself, with 25 Mageweave Cloth: 9g 40s
    /// instead of 12g".
    pub fn reagent_make_words(&self, evaluations: &[CraftEvaluation]) -> Result<HashMap<(u32, u32), String>> {
        let settings = self.settings()?;
        let made = || evaluations.iter().flat_map(|e| e.reagents.iter().filter_map(move |r| Some((e, r, r.make.as_ref()?))));
        let ids: Vec<u32> = made().flat_map(|(_, _, m)| m.reagents.iter().map(|g| g.item_id)).collect();
        let names = self.item_names(&ids)?;
        let lang = settings.language.as_str();
        Ok(made()
            .map(|(e, r, m)| {
                let list = m.reagents.iter().map(|g| format!("{} {}", g.quantity, names.get(&g.item_id).map_or("", String::as_str))).collect::<Vec<_>>().join(", ");
                let text = match (r.total_cost, m.buy_cost) {
                    (Some(cost), Some(buy)) => trf(&settings, "Lo crei tu, con {list}: {cost} invece di {buy}", "You make it yourself, with {list}: {cost} instead of {buy}", &[("list", &list), ("cost", &crate::i18n::coins(lang, cost)), ("buy", &crate::i18n::coins(lang, buy))]),
                    _ => trf(&settings, "Lo crei tu, con {list}: nessuno lo vende", "You make it yourself, with {list}: nobody sells it", &[("list", &list)]),
                };
                ((e.spell_id, r.item_id), text)
            })
            .collect())
    }

    /// The recipes that make no item (enchantments) each character knows,
    /// as the addon described them (by character id, then recipe): kept
    /// for the services to come, weighed by nothing yet.
    pub fn known_effects(&self, character_id: Option<&str>) -> Result<Vec<(String, capital_savedvars::export::KnownEffect)>> {
        Ok(self.db().known_effects(character_id)?)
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
        self.addon_plan_at(market, character_id, wall_clock())
    }

    /// [`Engine::addon_plan`] at `now`.
    pub fn addon_plan_at(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<ProductionPlan> {
        self.plan_with_stock(market, character_id, None, now, |c| c.stock_with_deliveries())
    }

    fn plan_with_stock(
        &self,
        market: &MarketKey,
        character_id: Option<&str>,
        budget: Option<i64>,
        now: Timestamp,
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
        let recipes = offered_recipes(&db, &settings)?;
        // Gear the character (or another of the account) can disenchant
        // may go to that outlet when it gives more.
        let outlet = DisenchantOutlet::new(&db, &settings, &characters, market, &recipes, character)?;
        let makers = Makers::new(&recipes, character.map(|c| c.known_recipe_set()));
        let evaluations = evaluate_all_with(&book, &recipes, &known, &settings.crafting, Some(&makers), |r| outlet.offer(&book, r));
        // A cooldown craft that is not ready yet at `now` is no plan for now.
        let waiting: HashSet<u32> = character.map(|c| c.cooldowns.iter().filter(|(_, ready)| **ready > now).map(|(id, _)| *id).collect()).unwrap_or_default();
        let evaluations: Vec<CraftEvaluation> = evaluations.into_iter().filter(|e| !waiting.contains(&e.spell_id)).collect();
        let stock = character.map(stock_of).unwrap_or_default();
        let own_pace = crate::refresh::own_paces(&db, market, now)?;
        drop(db);
        let bands = self.bands(market)?;
        let risk = applied_risk(&settings);
        // The profit bands tuned on the player's own results, while the
        // ladder uses them: the plan is the same (the share of the sales
        // does not look at the bands), its ranges move.
        let tuning = self.tuning(now)?;
        let (psi, stretch) = tuning.band_tuning();
        let tuned = bands.picks_ok().filter(|_| psi != 0.0 || stretch != 1.0).map(|b| b.tuned(psi, stretch));
        let ctx = PlanContext { quantity: QUANTITY_RULE, supply: SUPPLY_RULE, within_share: true, bands: bands.picks_ok(), risk, seed: book.taken_at as u64, makers: Some(&makers) };
        let params = PlannerParams {
            budget: budget.unwrap_or_else(|| character.map(|c| c.money).unwrap_or(0)).max(0),
            reserve: settings.planner_reserve,
            max_market_share: settings.market_share,
            max_crafts_per_recipe: settings.planner_max_crafts,
            known_only: character.is_some(),
            // Products waiting to be sold, wherever they are.
            own_supply: character.map(|c| c.stock(&[Location::Bags, Location::Bank, Location::Mail, Location::Auctions])).unwrap_or_default(),
            own_pace,
            wait_days: Some(SUPPLY_WAIT_DAYS),
            ..Default::default()
        };
        let mut p = plan_with(&book, &recipes, &evaluations, &stock, &params, &ctx);
        p.character_id = character.map(|c| c.id.clone());
        // The batches' samples from the house's tables alone, before ψ.
        let paper: Vec<Vec<f64>> = p.crafts.iter().map(|c| c.sample.clone()).collect();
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
        // The price the player's own sales of a batch's product reached, in
        // place of ψ where its guard lets it and it moved the market's
        // figure (crate::learn): from the house's tables, never on top.
        self.personal_prices(&mut p, &paper, &book, &tuning, &settings.language, now)?;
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

    /// [`crate::learn::plan_price_rate`] on a plan's batches: each moved
    /// batch's sample is its paper one (`paper`, the house's tables alone)
    /// less what its units fetch at the price expected times one less the
    /// player's own share of it; the plan's range summed again.
    fn personal_prices(&self, p: &mut ProductionPlan, paper: &[Vec<f64>], book: &PriceBook, tuning: &crate::tuning::Tuning, lang: &str, now: Timestamp) -> Result<()> {
        if !(tuning.personal_price.beats && !tuning.personal_price.reverted) || p.crafts.is_empty() {
            return Ok(());
        }
        let cases = self.learned_cases(p.character_id.as_deref(), now)?;
        let mut moved = false;
        for (c, paper) in p.crafts.iter_mut().zip(paper) {
            // At the price its profit counts.
            let unit = c.counted_unit.or_else(|| book.sell_price(c.product_id)).unwrap_or(0);
            let revenue = (c.units * unit as f64).round() as capital_core::money::Copper;
            let Some(r) = crate::learn::plan_price_rate(&tuning.personal_price, &cases, c.product_id, c.expected_profit, revenue, now, lang) else { continue };
            let (Some(f), Some(o)) = (r.personal.price.and_then(|m| m.value), c.outcome.clone()) else { continue };
            if paper.len() != capital_core::outcome::SCENARIOS {
                continue;
            }
            let shift = revenue as f64 * (1.0 - f);
            let sample = capital_core::outcome::Sample(paper.iter().map(|v| v - shift).collect());
            let mut out = sample.outcome(o.evidence, o.cases);
            out.own = o.own.clone();
            // What the tuning is scored against: the house's tables alone.
            if c.paper.is_none() {
                c.paper = Some(o);
            }
            c.outcome = Some(out);
            c.sample = sample.0;
            moved = true;
        }
        if moved && p.crafts.iter().all(|c| c.sample.len() == capital_core::outcome::SCENARIOS) {
            if let Some(o) = p.outcome.clone().filter(|o| o.evidence.ranged()) {
                let mut total = capital_core::outcome::Sample::zeros(capital_core::outcome::SCENARIOS);
                for c in &p.crafts {
                    total.add(&capital_core::outcome::Sample(c.sample.clone()));
                }
                let mut out = total.outcome(o.evidence, o.cases);
                out.own = o.own;
                p.outcome = Some(out);
            }
        }
        Ok(())
    }

    /// Goods a merchant sells for less than they net at `market`, for the
    /// characters of `who` (any of them; nobody: anyone), whose merchants
    /// they can be sent to ([`crate::world::ResaleOffers::reached_by`]):
    /// a merchant out of reach never hides the next one.
    fn resales_for(&self, r: &ResalesOf, params: &FlipParams, who: &[&Character], now: Timestamp) -> Vec<capital_core::merchant::MerchantResale> {
        // Goods a merchant of this side sells (at the neutral house, a
        // merchant of either side's, or of the one character's), seen within
        // the history the app keeps (Settings: 30 days by default).
        let side = match who {
            _ if r.market.house != capital_core::market::House::Neutral => Some(r.market.house.as_str()),
            [c] => Some(c.faction.as_str()).filter(|f| !f.is_empty()),
            _ => None,
        };
        let seen_since = now - i64::from(r.settings.history_days) * DAY;
        let offers = r.offers.offers.iter().filter(|o| who.is_empty() || who.iter().any(|c| r.offers.reached_by(c, o.npc_id)));
        let mut out = capital_core::merchant::merchant_resales(r.book, r.refs, offers, params, side, may_list(r.settings, r.book), seen_since);
        out.truncate(200);
        for m in out.iter_mut() {
            m.origin = if r.offers.visited.contains(&(m.npc_id, m.item_id)) { "visited" } else { "catalogue" }.into();
            m.spot = r.offers.merchants.get(&m.npc_id).and_then(|c| Some((c.map_id?, c.x?, c.y?)));
        }
        out
    }

    /// Each character's own resales from a merchant to `market`'s auction
    /// house, as many units as the house takes: how many its gold pays for
    /// the addon counts in game.
    pub(crate) fn resales_by_character(&self, market: &MarketKey, players: &[&Character], now: Timestamp) -> Result<HashMap<String, Vec<capital_core::merchant::MerchantResale>>> {
        let settings = self.settings()?;
        let waiting = self.waiting_units(market, now)?;
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else { return Ok(HashMap::new()) };
        let refs = references(&db, market, now)?;
        let offers = crate::world::resale_offers(&db, now)?;
        drop(db);
        let params = FlipParams { waiting, ..flip_params(&settings, i64::MAX / 4) };
        let ground = ResalesOf { market, settings: &settings, book: &book, refs: &refs, offers: &offers };
        Ok(players.iter().map(|c| (c.id.clone(), self.resales_for(&ground, &params, &[c], now))).collect())
    }

    /// Bargains to buy and relist in one house, resale to a merchant, goods
    /// a merchant sells for less than they net here and gear to buy and
    /// disenchant (trades between houses: [`Engine::cross_market`]); the
    /// merchants, those any character of the house can be sent to.
    pub fn trading(&self, market: &MarketKey, budget: Option<i64>, now: Timestamp) -> Result<TradingView> {
        self.trading_for(market, budget, None, now)
    }

    /// [`Engine::trading`] for one character: its own merchants.
    pub(crate) fn trading_for(&self, market: &MarketKey, budget: Option<i64>, who: Option<&Character>, now: Timestamp) -> Result<TradingView> {
        let settings = self.settings()?;
        let origin = self.sales_origin(market, now)?;
        // What waits to be sold already takes the share of the sales first.
        let waiting = self.waiting_units(market, now)?;
        let db = self.db();
        let all_offers = db.merchant_offers()?;
        let merchants_seen = all_offers.iter().filter(|o| o.price.is_some()).map(|o| o.npc_id).collect::<HashSet<_>>().len() as u32;
        let enchanting = db.characters()?.iter().filter(|c| c.trades_in(market)).filter_map(enchanting_skill).max();
        let Some((snapshot, book)) = book_for(&db, &settings, market)? else {
            return Ok(TradingView {
                market: market.id(),
                flips: vec![],
                vendor_flips: vec![],
                favor_values: vec![],
                merchant_resales: vec![],
                disenchant_deals: vec![],
                spots: vec![],
                merchants_seen,
                enchanting,
                history_backed: false,
                history_origin: None,
                proof: None,
                priced_at: None,
                still: None,
            });
        };
        let refs = references(&db, market, now)?;
        let history_origin = history_origin_words(&db, &settings, market, now)?;
        let observed = db.disenchant_bands()?;
        let players: Vec<Character> = match who {
            Some(c) => vec![c.clone()],
            None => db.characters()?.into_iter().filter(|c| c.trades_in(market)).collect(),
        };
        let budget = budget.unwrap_or_else(|| players.iter().map(|c| c.money).sum());
        let params = FlipParams { waiting, ..flip_params(&settings, budget.max(0)) };
        // What can never be listed is no bargain, nor a resale, nor a reward
        // to sell.
        let never = |id: ItemId| settings.excluded_items.contains(&id);
        let tradeable = may_list(&settings, &book);
        let mut flips = find_flips(&book, &refs, &params);
        flips.retain(|f| tradeable(f.item_id));
        flips.truncate(200);
        drop(db);
        // Where bargains come back, at the ceilings of the same rule.
        let mut spots = bargain_spots(&book, &refs, &params, &self.spot_items(market, now)?);
        spots.retain(|s| tradeable(s.item_id));
        // Each bargain's range, from the house's price bands.
        let bands = self.bands(market)?;
        let none = capital_core::calibration::PriceBands::default();
        let price = bands.price_ok().unwrap_or(&none);
        let draws = capital_core::outcome::Draws::new(capital_core::outcome::SCENARIOS, capital_core::outcome::SEED, price.rho);
        for f in flips.iter_mut() {
            f.outcome = Some(capital_core::outcome::flip_outcome(&book, price, f, &draws).0);
            f.warning = crate::why::risk_words(&settings, f);
        }

        // Vendor resale: instant profit, no auction cut, no risk.
        let vendor_flips = capital_core::merchant::vendor_flips(&book, |id| book.item(id).and_then(|i| i.vendor_sell).filter(|_| !never(id)), 100);
        // Merchant's Favor rewards of this side's quartermasters.
        let house = market.house.as_str();
        let offers: Vec<_> = all_offers
            .iter()
            .filter(|o| market.house == capital_core::market::House::Neutral || o.faction.as_deref().map(|f| f == house).unwrap_or(true))
            .cloned()
            .collect();
        let favor_values = capital_core::merchant::favor_values(&book, &offers, &tradeable);
        // Goods a merchant sells for less than they net here. The merchants
        // of the world catalogue join those the player saw (whose prices
        // win), under the same rule of builds.
        let resale_offers = crate::world::resale_offers(&self.db(), now)?;
        let ground = ResalesOf { market, settings: &settings, book: &book, refs: &refs, offers: &resale_offers };
        let mut merchant_resales = self.resales_for(&ground, &params, &players.iter().collect::<Vec<_>>(), now);
        // Where the usual prices come from, when the addon's scans filled
        // days of this house's history.
        let history_note = history_origin.as_ref().map(|w| format!(" · {w}")).unwrap_or_default();
        let zones = if resale_offers.merchants.is_empty() { HashMap::new() } else { self.zone_names()? };
        for r in merchant_resales.iter_mut() {
            r.evidence = sales_evidence(&settings, r.item_id, r.sold_per_day, None, &origin) + &history_note;
            if r.origin == "catalogue" {
                r.place = resale_offers.merchants.get(&r.npc_id).map(|m| crate::world::merchant_place(&zones, m)).unwrap_or_default();
            }
        }
        // Gear below what disenchanting it gives, on prices that are current.
        // An item of a band with 20 of the player's own disenchants is
        // valued at their average.
        let mut disenchant_deals = capital_core::disenchant::disenchant_deals_with(&book, &params, now, DISENCHANT_PRICES_SECS, &observed);
        disenchant_deals.retain(|d| !never(d.item_id));
        disenchant_deals.truncate(200);
        for d in disenchant_deals.iter_mut() {
            let sold = d.results.iter().find(|r| r.item_id == d.binding).map_or(0.0, |r| r.sold_per_day);
            d.evidence = sales_evidence(&settings, d.binding, sold, Some(&book.name(d.binding)), &origin) + &observed_words(&settings, d.observed) + &history_note;
        }
        Ok(TradingView {
            market: market.id(),
            flips,
            vendor_flips,
            favor_values,
            merchant_resales,
            disenchant_deals,
            spots,
            merchants_seen,
            enchanting,
            history_backed: !refs.is_empty(),
            history_origin: history_origin.filter(|_| !refs.is_empty()),
            proof: self.bargains_proof(&settings, market, now)?,
            priced_at: Some(snapshot.taken_at),
            still: Some(still_words(&settings, now - snapshot.taken_at)),
        })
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

    /// Records a manual ledger entry. Positive `amount` = income. Without
    /// an `item_id`, the item whose whole name was typed: the entry meets
    /// the item's other purchases and sales only by its id. A name of no
    /// item, or of more than one, stays a name.
    pub fn add_ledger_entry(&self, character_id: &str, kind: EntryKind, item_name: &str, item_id: Option<ItemId>, quantity: u64, amount: i64, at: Timestamp, note: Option<String>) -> Result<String> {
        let settings = self.settings()?;
        let t = |it: &str, en: &str| tr(&settings, it, en);
        if item_name.chars().count() > 120 {
            return Err(EngineError::Invalid(t("Il nome dell'oggetto è troppo lungo: al massimo 120 lettere.", "The item's name is too long: 120 letters at most.")));
        }
        if note.as_ref().is_some_and(|n| n.chars().count() > 500) {
            return Err(EngineError::Invalid(t("La nota è troppo lunga: al massimo 500 lettere.", "The note is too long: 500 letters at most.")));
        }
        if amount.abs() > 10_000_000_000 {
            return Err(EngineError::Invalid(t("L'importo è troppo alto: al massimo un milione d'oro.", "The amount is too high: a million gold at most.")));
        }
        let item_id = match item_id {
            Some(id) => Some(id),
            None => match self.find_items(item_name, 50)?.iter().filter(|i| i.exact).collect::<Vec<_>>()[..] {
                [only] => Some(only.item_id),
                _ => None,
            },
        };
        let mut entry = LedgerEntry {
            id: String::new(),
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
        // (Two alike at the same minute are two entries.)
        for n in 0u32.. {
            entry.id = format!("manual-{at}-{:08x}-{n}", (amount as u64).wrapping_mul(2654435761) ^ quantity);
            if self.db().insert_ledger(std::slice::from_ref(&entry))? > 0 {
                break;
            }
        }
        Ok(entry.id)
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
        out.extend(self.backup_alert()?);
        out.extend(self.undercut_alerts(market, now)?);
        for cd in self.cooldowns(market, now)? {
            if !cd.ready_at.is_some_and(|at| at <= now && now - at <= DAY) {
                continue;
            }
            out.push(Alert {
                kind: AlertKind::CooldownReady,
                item_id: None,
                title: trf(&settings, "{name} pronto", "{name} ready", &[("name", &cd.name)]),
                detail: match cd.profit {
                    Some(p) if p > 0 => trf(&settings, "{character}: tempo di ricarica finito, profitto atteso {profit} a creazione.", "{character}: cooldown over, expected profit {profit} per craft.", &[("character", &cd.character), ("profit", &crate::i18n::money(&settings.language, p))]),
                    _ => trf(&settings, "{character}: cooldown terminato.", "{character}: cooldown over.", &[("character", &cd.character)]),
                },
                price: None,
                reference: cd.profit,
                severity: 2,
            });
        }
        let db = self.db();
        let Some((snapshot, book)) = book_for(&db, &settings, market)? else { return Ok(out) };
        // (Not before the next download the player asked for is late.)
        if snapshot.age(now) > (6 * 3_600).max((settings.refresh_interval_minutes as i64 + 60) * 60) {
            out.push(Alert {
                kind: AlertKind::StaleMarket,
                item_id: None,
                title: tr(&settings, "Prezzi non aggiornati", "Prices are out of date"),
                detail: crate::today_detail::refresh_words(&settings, snapshot.age(now)),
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
                    title: trf(&settings, "{name} sotto la soglia", "{name} below target", &[("name", &name)]),
                    detail: format!("{} ≤ {}", crate::i18n::money(&settings.language, q.min_buyout), crate::i18n::money(&settings.language, t)),
                    price: Some(q.min_buyout),
                    reference: Some(t),
                    severity: 2,
                });
            }
            if let Some(t) = w.alert_above.filter(|t| q.min_buyout >= *t) {
                out.push(Alert {
                    kind: AlertKind::AboveTarget,
                    item_id: Some(w.item_id),
                    title: trf(&settings, "{name} sopra la soglia", "{name} above target", &[("name", &name)]),
                    detail: format!("{} ≥ {}", crate::i18n::money(&settings.language, q.min_buyout), crate::i18n::money(&settings.language, t)),
                    price: Some(q.min_buyout),
                    reference: Some(t),
                    severity: 2,
                });
            }
        }
        let watched: HashSet<ItemId> = db.watchlist()?.iter().filter(|w| w.market == market.id()).map(|w| w.item_id).collect();
        // What the player holds, by item (every character trading here).
        let mut dear: Vec<(ItemId, String, i64, i64)> = Vec::new();
        let mut units: HashMap<ItemId, u64> = HashMap::new();
        for c in db.characters()?.iter().filter(|c| c.trades_in(market)) {
            for h in c.holdings.iter().filter(|h| !h.bound) {
                *units.entry(h.item_id).or_default() += h.quantity;
            }
        }
        let money = |c: i64| crate::i18n::money(&settings.language, c);
        for item in units.keys() {
            let (Some(q), Some(r)) = (book.quote(*item), refs.get(item)) else { continue };
            // What a unit put on sale now can ask: a market value drawn up by
            // a few dear auctions is no moment to sell while the first of
            // them asks the usual price (what "Your stock" counts it at).
            let asks = if q.min_buyout > 0 { q.min_buyout.min(q.market_value) } else { q.market_value };
            if r.price > 0 && asks as f64 >= r.price as f64 * SPIKE_RATIO && q.sold_per_day.unwrap_or(0.0) >= 1.0 {
                dear.push((*item, book.name(*item), asks, r.price));
            }
        }
        // An item a hotfix moved counts only its days since its new level
        // (`crate::hotfix`): twice the herbs a node means more on sale too.
        let regimes = crate::hotfix::regimes_of(&db, market)?;
        for item in units.keys().chain(watched.iter()).copied().collect::<HashSet<_>>() {
            let Some(q) = book.quote(item) else { continue };
            // The week's usual count: the median over its days of each day's
            // median, three days at least (days, not points, as the
            // references).
            let week: Vec<PricePoint> = db.history(market, item, now - 7 * DAY)?.iter().map(|h| PricePoint { at: h.at, price: h.quantity as i64 }).collect();
            let Some(usual) = median_of_days(&week, regimes.since(item, now - 7 * DAY, now), now + 1, 3) else { continue };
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
                    title: trf(&settings, "Pochi in vendita: {name}", "Few on sale: {name}", &[("name", &name)]),
                    detail: trf(&settings, "In vendita {quantity} contro i soliti {usual} della settimana: chi vende ora detta il prezzo.", "{quantity} on sale against the week's usual {usual}: whoever sells now sets the price.", &[("quantity", &q.quantity), ("usual", &usual)]),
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
                    title: trf(&settings, "Occasione: {item}", "Bargain: {item}", &[("item", &book.name(*item))]),
                    detail: trf(&settings, "Minimo {min} contro una mediana a 14 giorni di {median}.", "Minimum {min} against a 14-day median of {median}.", &[("min", &crate::i18n::money(&settings.language, q.min_buyout)), ("median", &crate::i18n::money(&settings.language, r.price))]),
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
            let pts: Vec<PricePoint> = db.history(market, *item, regimes.since(*item, now - 21 * DAY, now))?.iter().map(|h| PricePoint { at: h.at, price: h.market_value }).collect();
            if let Some(f) = forecast(&pts, ForecastSpec::HOURLY) {
                if f.confidence != capital_core::forecast::Confidence::Low && f.expected_change_pct.abs() >= 10.0 {
                    out.push(Alert {
                        kind: AlertKind::ForecastMove,
                        item_id: Some(*item),
                        title: trf(&settings, "Previsione: {item}", "Forecast: {item}", &[("item", &book.name(*item))]),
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
                    title: trf(&settings, "{name}: dati vecchi", "{name}: data is old", &[("name", &c.name)]),
                    detail: tr(&settings, "Entra con il personaggio e fai /reload per aggiornare.", "Log in with the character and /reload to update."),
                    price: None,
                    reference: None,
                    severity: 1,
                });
            }
        }
        // A price up on what there is to sell: neither what is on auction
        // already nor what a path or the next raid nights use.
        if !dear.is_empty() {
            let holders: Vec<Character> = db.characters()?.into_iter().filter(|c| c.trades_in(market) && !c.profile_only()).collect();
            drop(db);
            let free = self.free_units(market, &holders, now)?;
            for (item, name, asks, usual) in dear {
                let Some(n) = free.get(&item).filter(|n| **n > 0) else { continue };
                let pct = (asks as f64 / usual as f64 - 1.0) * 100.0;
                let (value, above, median) = (money(asks), format!("{pct:.0}"), money(usual));
                let said: [(&str, &dyn std::fmt::Display); 4] = [("market_value", &value), ("pct", &above), ("price", &median), ("held_units", n)];
                out.push(Alert {
                    kind: AlertKind::PriceSpike,
                    item_id: Some(item),
                    title: trf(&settings, "Prezzo alto: {name}", "High price: {name}", &[("name", &name)]),
                    detail: if *n == 1 {
                        trf(&settings, "Vale {market_value}, il {pct}% sopra la sua mediana a 14 giorni ({price}): buon momento per vendere quello che hai.", "Worth {market_value}, {pct}% above its 14-day median ({price}): a good moment to sell the one you hold.", &said[..3])
                    } else {
                        trf(&settings, "Vale {market_value}, il {pct}% sopra la sua mediana a 14 giorni ({price}): buon momento per vendere i {held_units} che hai.", "Worth {market_value}, {pct}% above its 14-day median ({price}): a good moment to sell the {held_units} you hold.", &said)
                    },
                    price: Some(asks),
                    reference: Some(usual),
                    severity: 2,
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
        Ok(plan_route(zone, points))
    }

    /// The route of each zone that has points, the points read once.
    pub(crate) fn routes(&self, zones: &[String]) -> Result<Vec<RoutePlan>> {
        let mut by_zone: HashMap<String, Vec<MapPoint>> = HashMap::new();
        for p in self.map_points()? {
            by_zone.entry(p.zone.clone()).or_default().push(p);
        }
        Ok(zones.iter().filter_map(|z| Some(plan_route(z, by_zone.remove(z)?))).collect())
    }
}

/// The most points one route goes through: as many as the addon keeps in
/// all. Planning takes about the square of their number, at every export:
/// 20,000 of them in one zone (a save another addon wrote into, or one
/// written by hand) took 13 s, 2,000 take under a tenth of a second.
const ROUTE_POINTS: usize = 2_000;

/// The loop over `points` (the latest marked when there are more than
/// [`ROUTE_POINTS`]).
fn plan_route(zone: &str, mut points: Vec<MapPoint>) -> RoutePlan {
    if points.len() > ROUTE_POINTS {
        let mut latest: Vec<usize> = (0..points.len()).collect();
        latest.sort_by_key(|i| std::cmp::Reverse(points[*i].at));
        latest.truncate(ROUTE_POINTS);
        latest.sort_unstable();
        points = latest.into_iter().map(|i| points[i].clone()).collect();
    }
    let wps: Vec<Waypoint> = points.iter().map(|p| Waypoint { x: p.x, y: p.y }).collect();
    let order = plan_loop(&wps, 0);
    let length = loop_length(&wps, &order);
    let ordered: Vec<MapPoint> = order.iter().map(|i| points[*i].clone()).collect();
    let way_commands = ordered.iter().map(way_command).collect();
    RoutePlan { zone: zone.to_string(), map_id: ordered.first().and_then(|p| p.map_id), points: ordered, length, way_commands }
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

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::auctions::{PriceQuote, SourceKind};
    use capital_core::character::{Holding, ProfessionSkill};
    use capital_core::crafting::Outlet;
    use capital_core::disenchant::{LESSER_MYSTIC, SMALL_GLOWING, SOUL_DUST};
    use capital_core::item::{Binding, ItemInfo, Quality};
    use capital_core::recipe::{Reagent, Recipe};
    use capital_sources::http::MockClient;

    use super::*;

    const NOW: i64 = 1_796_400_000;
    const HELM: ItemId = 990_501;
    const LEATHER: ItemId = 990_502;
    const PATTERN: u32 = 990_601;

    fn quote(item: ItemId, price: i64, qty: u64, sold: Option<f64>) -> PriceQuote {
        PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: price,
            market_value: price,
            median: price,
            quantity: qty,
            auctions: 1,
            sold_per_day: sold,
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: vec![],
        }
    }

    /// The demo, with a green helm of 33 a leatherworker of the account
    /// knows (four leather at 3s each), its results at the house's prices:
    /// Soul Dust 20s 50c, a Lesser Mystic Essence 1g 10s, the shard 2g.
    /// The helm lists at 90s and a merchant pays 86s for it. `binding`: how
    /// the helm binds; `enchanting`: the crafter's own Enchanting, and the
    /// rest of the account's characters' at this house.
    fn helm_engine(binding: Binding, crafter_enchanting: Option<u32>, others: Option<u32>) -> (Engine, MarketKey, Character) {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let m = e.active_market().unwrap();
        let mut db = e.db();
        let mut helm = ItemInfo::named(HELM, "Demo Scaled Helm");
        helm.quality = Some(Quality::Uncommon);
        helm.class_name = Some("Armor".into());
        helm.item_level = Some(33);
        helm.equip_slot = Some("INVTYPE_HEAD".into());
        helm.vendor_sell = Some(8_600);
        helm.binding = Some(binding);
        db.upsert_items(&[helm, ItemInfo::named(LEATHER, "Demo Leather")], NOW).unwrap();
        let mut snapshot = db.latest_snapshot(&m).unwrap().unwrap();
        snapshot.quotes.retain(|q| ![HELM, LEATHER, SOUL_DUST, LESSER_MYSTIC, SMALL_GLOWING].contains(&q.item_id));
        snapshot.quotes.extend([
            quote(HELM, 9_000, 6, Some(10.0)),
            quote(LEATHER, 300, 500, Some(200.0)),
            quote(SOUL_DUST, 2_160, 400, Some(90.0)),
            quote(LESSER_MYSTIC, 11_580, 100, Some(30.0)),
            quote(SMALL_GLOWING, 21_060, 30, Some(5.0)),
        ]);
        snapshot.taken_at = NOW + 60;
        snapshot.source = SourceKind::Demo;
        db.insert_snapshot(&snapshot, NOW + 60).unwrap();
        let recipe = Recipe {
            spell_id: PATTERN,
            name: "Demo Helm Pattern".into(),
            profession: "leatherworking".into(),
            product_id: HELM,
            yield_min: 1,
            yield_max: 1,
            reagents: vec![Reagent { item_id: LEATHER, quantity: 4 }],
            recipe_item_id: None,
            taught_by: vec![],
            skill_required: None,
            cooldown_secs: None,
            aliases: Vec::new(),
        };
        db.upsert_recipes("addon", &[recipe], NOW).unwrap();
        let mut characters: Vec<Character> = db.characters().unwrap().into_iter().filter(|c| c.trades_in(&m)).collect();
        // A second character of the account at the same house.
        let mut alt = characters[0].clone();
        alt.id = "Player-0000-0DE0A17".into();
        alt.name = "Liraen Ashwood".into();
        alt.known_recipes.clear();
        alt.holdings.clear();
        characters.push(alt);
        for (k, c) in characters.iter_mut().enumerate() {
            c.professions.retain(|p| crate::leveling::profession_slug(&p.name) != Some("enchanting"));
            if let Some(rank) = if k == 0 { crafter_enchanting } else { others } {
                c.professions.push(ProfessionSkill { name: "Enchanting".into(), rank, max_rank: 300, not_levelled: false });
            }
            if k == 0 {
                c.known_recipes.push(PATTERN);
                c.money = 50_000_000;
            }
            db.upsert_character(c).unwrap();
        }
        drop(db);
        (e, m, characters.remove(0))
    }

    #[test]
    fn an_essence_bought_as_the_other_one_of_its_tier_is_said_in_words() {
        use capital_core::disenchant::{Conversion, EssenceBuy, GREATER_ETERNAL, LESSER_ETERNAL};
        let en = Settings::default();
        let it = Settings { language: "it".into(), ..Settings::default() };
        let de = Settings { language: "de".into(), ..Settings::default() };
        let split = EssenceBuy { way: Conversion::Split, item_id: GREATER_ETERNAL, units: 2, wanted: 6, extra: 0, cost: 72_000, worth: 72_000, direct: Some(90_000) };
        assert_eq!(essence_words(&en, "Greater Eternal Essence", "Lesser Eternal Essence", &split), "Buy 2 Greater Eternal Essence to split (right-click): 6 Lesser Eternal Essence at 1g 20s each instead of 1g 50s");
        assert_eq!(essence_words(&it, "Greater Eternal Essence", "Lesser Eternal Essence", &split), "Compra 2 Greater Eternal Essence da dividere (clic destro): 6 Lesser Eternal Essence a 1g 20s l'una invece di 1g 50s");
        assert!(essence_words(&de, "Greater Eternal Essence", "Lesser Eternal Essence", &split).contains("Rechtsklick"), "from the catalogue");
        let join = EssenceBuy { way: Conversion::Join, item_id: LESSER_ETERNAL, units: 9, wanted: 3, extra: 0, cost: 96_000, worth: 96_000, direct: None };
        assert_eq!(essence_words(&en, "Lesser Eternal Essence", "Greater Eternal Essence", &join), "Buy 9 Lesser Eternal Essence to combine (right-click): 3 Greater Eternal Essence at 3g 20s each");
        // A plan: an enchant of three Lesser, the Greater cheaper split.
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let m = e.active_market().unwrap();
        let mut db = e.db();
        const ROD: ItemId = 990_503;
        const ROD_SPELL: u32 = 990_602;
        db.upsert_items(&[ItemInfo::named(LESSER_ETERNAL, "Lesser Eternal Essence"), ItemInfo::named(GREATER_ETERNAL, "Greater Eternal Essence"), ItemInfo::named(ROD, "Demo Rod")], NOW).unwrap();
        let mut snapshot = db.latest_snapshot(&m).unwrap().unwrap();
        snapshot.quotes.retain(|q| ![LESSER_ETERNAL, GREATER_ETERNAL, ROD].contains(&q.item_id));
        snapshot.quotes.extend([quote(LESSER_ETERNAL, 15_000, 40, Some(30.0)), quote(GREATER_ETERNAL, 36_000, 10, Some(10.0)), quote(ROD, 90_000, 2, Some(10.0))]);
        snapshot.taken_at = NOW + 60;
        snapshot.source = SourceKind::Demo;
        db.insert_snapshot(&snapshot, NOW + 60).unwrap();
        let recipe = Recipe {
            spell_id: ROD_SPELL,
            name: "Demo Rod".into(),
            profession: "enchanting".into(),
            product_id: ROD,
            yield_min: 1,
            yield_max: 1,
            reagents: vec![Reagent { item_id: LESSER_ETERNAL, quantity: 3 }],
            recipe_item_id: None,
            taught_by: vec![],
            skill_required: None,
            cooldown_secs: None,
            aliases: Vec::new(),
        };
        db.upsert_recipes("addon", &[recipe], NOW).unwrap();
        let mut crafter = db.characters().unwrap().into_iter().find(|c| c.trades_in(&m)).unwrap();
        crafter.known_recipes.push(ROD_SPELL);
        crafter.money = 50_000_000;
        crafter.holdings.retain(|h| ![LESSER_ETERNAL, GREATER_ETERNAL].contains(&h.item_id));
        db.upsert_character(&crafter).unwrap();
        drop(db);
        let p = e.production_plan_at(&m, Some(&crafter.id), Some(50_000_000), false, NOW + 120).unwrap();
        let k = p.shopping.iter().position(|s| s.item_id == LESSER_ETERNAL).expect("the Lesser are bought");
        let line = &p.shopping[k];
        let c = line.convert.expect("as Greater split");
        assert_eq!((c.item_id, c.units * 3, line.cost), (GREATER_ETERNAL, line.quantity, c.units as i64 * 36_000));
        let words = e.plan_buy_words(&p).unwrap();
        assert_eq!(words[k].as_deref(), Some(format!("Buy {} Greater Eternal Essence to split (right-click): {} Lesser Eternal Essence at 1g 20s each instead of 1g 50s", c.units, line.quantity).as_str()));
        assert!(words.iter().enumerate().all(|(i, w)| i == k || w.is_none()), "only the essence's line");
        // Today's batch says it too.
        let today = e.today(&m, Some(&crafter.id), NOW + 120).unwrap();
        let rod = today.lines.iter().find(|l| l.spell_id == ROD_SPELL).expect("the batch is in today's plan");
        assert_eq!(rod.essence_note.as_deref(), words[k].as_deref());
    }

    fn helm_line(p: &ProductionPlan) -> Option<&capital_core::planner::PlannedCraft> {
        p.crafts.iter().find(|c| c.spell_id == PATTERN)
    }

    #[test]
    fn gear_the_account_can_disenchant_is_crafted_to_disenchant_and_says_who() {
        let (e, m, crafter) = helm_engine(Binding::OnEquip, Some(150), None);
        let p = e.production_plan_at(&m, Some(&crafter.id), Some(50_000_000), false, NOW + 120).unwrap();
        let line = helm_line(&p).expect("the helm is planned");
        assert_eq!((line.outlet, line.disenchanter.as_deref()), (Outlet::Disenchant, Some(crafter.name.as_str())));
        assert!(line.sell_time.is_none());
        // The game is told too, so its plan says «Crea 1 … (da disincantare)»;
        // the crafter disenchants it: no name.
        let helm_row = |e: &Engine, m: &MarketKey, id: &str| {
            let lua = crate::addon_data::render(&e.addon_payload(m, Some(id), &[], NOW + 120).unwrap());
            lua.lines().find(|l| l.contains(&format!("spell = {PATTERN},"))).map(str::to_string).expect("the helm's line in the game's plan")
        };
        let row = helm_row(&e, &m, &crafter.id);
        assert!(row.contains(" outlet = \"disenchant\",") && !row.contains(" by = "), "{row}");
        // The crafting view says the same, with the value one gives.
        let view = e.crafting(&m, Some(&crafter.id)).unwrap();
        let v = view.evaluations.iter().find(|v| v.spell_id == PATTERN).unwrap();
        assert_eq!(v.outlet, Outlet::Disenchant);
        let offer = v.disenchant.as_ref().unwrap();
        assert_eq!((offer.skill, offer.observed, v.disenchant_net), (75, None, Some(offer.unit)));
        assert!(offer.unit > v.revenue_net && Some(offer.unit) > v.merchant_net, "{offer:?} {} {:?}", v.revenue_net, v.merchant_net);
        assert_eq!(v.profit, offer.unit - v.cost);
        // Another character of the account disenchants it: said by name.
        let (e, m, crafter) = helm_engine(Binding::OnEquip, None, Some(150));
        let p = e.production_plan_at(&m, Some(&crafter.id), Some(50_000_000), false, NOW + 120).unwrap();
        let line = helm_line(&p).expect("the helm is planned");
        assert_eq!(line.outlet, Outlet::Disenchant);
        assert!(line.disenchanter.is_some() && line.disenchanter.as_deref() != Some(crafter.name.as_str()));
        let row = helm_row(&e, &m, &crafter.id);
        assert!(row.contains(" outlet = \"disenchant\", by = \"Liraen Ashwood\","), "{row}");
        // Bound when made, it cannot go by mail: sold, never disenchanted by another.
        let (e, m, crafter) = helm_engine(Binding::OnPickup, None, Some(150));
        let p = e.production_plan_at(&m, Some(&crafter.id), Some(50_000_000), false, NOW + 120).unwrap();
        assert!(helm_line(&p).map_or(true, |l| l.outlet == Outlet::Auction));
        // Enchanting too low for it (75 needed): sold.
        let (e, m, crafter) = helm_engine(Binding::OnEquip, Some(70), None);
        let p = e.production_plan_at(&m, Some(&crafter.id), Some(50_000_000), false, NOW + 120).unwrap();
        assert!(helm_line(&p).map_or(true, |l| l.outlet == Outlet::Auction));
    }

    #[test]
    fn what_a_character_wears_or_a_recipe_needs_is_never_disenchanted() {
        let (e, m, mut crafter) = helm_engine(Binding::OnEquip, Some(150), None);
        crafter.holdings.push(Holding { item_id: HELM, variant: String::new(), quantity: 1, location: Location::Equipped, bound: true, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None });
        e.db().upsert_character(&crafter).unwrap();
        let v = e.crafting(&m, Some(&crafter.id)).unwrap();
        let v = v.evaluations.iter().find(|v| v.spell_id == PATTERN).unwrap();
        assert!(v.outlet != Outlet::Disenchant && v.disenchant.is_none(), "worn: never");
        let (e, m, crafter) = helm_engine(Binding::OnEquip, Some(150), None);
        let mut upgrade = e.db().recipes().unwrap().into_iter().find(|r| r.spell_id == PATTERN).unwrap();
        upgrade.spell_id = PATTERN + 1;
        upgrade.name = "Demo Helm Upgrade".into();
        upgrade.product_id = LEATHER;
        upgrade.reagents = vec![Reagent { item_id: HELM, quantity: 1 }];
        e.db().upsert_recipes("addon", &[upgrade], NOW).unwrap();
        let v = e.crafting(&m, Some(&crafter.id)).unwrap();
        assert!(v.evaluations.iter().find(|v| v.spell_id == PATTERN).is_some_and(|v| v.disenchant.is_none()), "a material of another recipe: never");
    }

    #[test]
    fn the_players_own_disenchants_are_in_the_value() {
        let (e, m, crafter) = helm_engine(Binding::OnEquip, Some(150), None);
        let before = e.crafting(&m, Some(&crafter.id)).unwrap();
        let estimate = before.evaluations.iter().find(|v| v.spell_id == PATTERN).and_then(|v| v.disenchant.clone()).unwrap();
        // 20 helms of the band gave 80 Soul Dust and 6 essences: 4 dust each.
        let band = capital_core::disenchant::ObservedBand { n: 20, results: vec![(SOUL_DUST, 80), (LESSER_MYSTIC, 6)] };
        e.db().upsert_disenchant_bands(&[("2:armor:35".into(), band)], NOW).unwrap();
        let after = e.crafting(&m, Some(&crafter.id)).unwrap();
        let observed = after.evaluations.iter().find(|v| v.spell_id == PATTERN).and_then(|v| v.disenchant.clone()).unwrap();
        assert_eq!(observed.observed, Some(20));
        assert_ne!(observed.unit, estimate.unit);
        // The item's page shows both, the counted one beside.
        let d = e.item_detail(&m, HELM, NOW + 120).unwrap().disenchant.unwrap();
        assert_eq!((d.observed.map(|o| o.1), d.counted), (Some(20), Some(observed.unit)));
    }

    /// P2: the plan leaves out a cooldown still running at the `now` it is
    /// given, whatever the computer's clock says: the same input gives the
    /// same plan.
    #[test]
    fn the_plan_reads_the_time_it_is_given_never_the_computers_clock() {
        let (e, m, mut crafter) = helm_engine(Binding::OnEquip, Some(150), None);
        // Ready a day after NOW (long past on the computer's clock).
        crafter.cooldowns.insert(PATTERN, NOW + DAY);
        e.db().upsert_character(&crafter).unwrap();
        let at = |now| e.production_plan_at(&m, Some(&crafter.id), Some(50_000_000), false, now).unwrap();
        let (a, b) = (at(NOW + 120), at(NOW + 120));
        assert!(helm_line(&a).is_none(), "still on its cooldown at that time");
        assert_eq!(a, b, "the same input, the same plan");
        assert!(helm_line(&at(NOW + DAY + 1)).is_some(), "ready a day later");
    }
}
