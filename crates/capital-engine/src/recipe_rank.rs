//! The recipe advisor's ranking: every recipe the account's characters
//! know, and every one still to learn that the engine knows a source for,
//! with the figures the Production page's list sorts and filters by. No new
//! model: each figure is a rule the app already uses, applied to one
//! recipe at a time.
//!
//! * **Crafts a day**: the player's share of the product's sales a day
//!   (`market_share`, a tenth by default) over the yield, one per cooldown
//!   at most, the plan's most crafts of a recipe at most
//!   (`planner_max_crafts`); gear crafted to disenchant counts the items its
//!   results' sales allow ([`capital_core::crafting::evaluate_with`]'s own
//!   rule).
//! * **Daily profit**: one craft's profit (the best outlet, as every page)
//!   times the crafts a day.
//! * **Weekly profit**: whole crafts over the next seven days: the share of
//!   the week's sales less the units the characters already have to sell
//!   (bags, bank, mail, on auction), no more than the week's sales leave
//!   behind the units on sale ahead of a new listing
//!   ([`capital_core::pricing::PriceBook::supply_ahead`]), the crafts a
//!   cooldown allows in seven days, seven times the plan's most crafts of a
//!   recipe; times one craft's profit. Never seven days blindly.
//! * **ROI**: one craft's profit over its materials.
//! * **Payback**: for a recipe to learn, its cheapest gold price back in
//!   whole crafts ([`crate::recipe_offers::crafts_to_pay_back`], the rule
//!   of the recipes to buy) at the crafts a day; for a known one, the days
//!   the materials' gold takes to come back: a day's batch sold behind the
//!   units on sale and the player's own ([`capital_core::planner::queue_days`],
//!   the plan's days to sell).
//! * **Liquidity**: the product's sales a day (as the plan counts them) and
//!   the days a day's batch takes to sell.
//! * **Capital**: the materials of a day's batch (the crafts a day, whole,
//!   one at least) bought at today's prices, walking the order book.
//! * **Near events**: how much the product's price moved over the two weeks
//!   before the last event measured at this house
//!   ([`crate::event_study`]): of the coming event's kind when one is three
//!   weeks away or less and its kind was measured, else of the last raid
//!   opening. The item's own move when it was one of the items that moved
//!   apart from the market; else the group of the items the coming event
//!   watches, when it watches this one; else its kind of item. Otherwise
//!   "not measured", never a guess.
//! * **Rarity**: a recipe a trainer teaches or a merchant sells is not
//!   rare (the addon's sightings, the trainers' windows read in game, the
//!   world catalogue). Otherwise, measured on the house's prices of the
//!   last two weeks: rare when the items that teach it were on sale on
//!   fewer than half of the days with prices (at least five days needed).
//!   Otherwise not measured.
//!
//! Unknown figures carry why, and sort last.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::character::{Character, Location};
use capital_core::crafting::{evaluate_all_with, CraftEvaluation};
use capital_core::market::{House, MarketKey};
use capital_core::planner::queue_days;
use capital_core::pricing::PriceBook;
use capital_core::recipe::Recipe;
use capital_core::velocity::day_room;
use capital_core::{ItemId, Timestamp, DAY};

use crate::analysis::{book_for, coins, known_in_market, makers_in, offered_recipes, origin_words, queue_words, tr, DisenchantOutlet};
use crate::event_study::{EventMovers, EventStudy, EXPECTED_DOWN, EXPECTED_UP};
use crate::events::Expect;
use crate::leveling::profession_slug;
use crate::recipe_offers::{cheapest, crafts_to_pay_back, seen_merchants, trained_facts};
use crate::{Engine, Result, Settings};
use crate::i18n::trf;

/// The days a week's profit counts.
pub const WEEK_DAYS: f64 = 7.0;
/// The days of prices rarity is measured on, and the fewest it needs.
pub const RARITY_DAYS: i64 = 14;
pub const RARITY_MIN_DAYS: usize = 5;
/// A recipe is rare when the items that teach it were on sale on fewer than
/// this share of the days with prices.
pub const RARE_SHARE: f64 = 0.5;
/// A coming event this near (or started a day ago at most) is the one the
/// figure near events is for, when its kind was measured.
const EVENT_AHEAD: Timestamp = 21 * DAY;
/// Products whose days of prices are read to count the days the house had
/// prices, at most (the busiest first: they are on sale every day).
const DAY_PROBES: usize = 12;

/// One recipe of the ranking, with every figure and why each is what it is
/// (or unknown).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RankedRecipe {
    /// One craft valued, as every page values it.
    pub eval: CraftEvaluation,
    /// No character of the view knows it: it has a source to learn it from.
    pub to_learn: bool,
    pub cooldown: bool,
    pub skill_required: Option<u32>,
    /// Crafts a day the market absorbs at the player's share.
    pub crafts_a_day: Option<f64>,
    /// A day's batch: the crafts a day, whole, one at least.
    pub batch_crafts: u32,
    pub daily: Option<i64>,
    pub daily_why: String,
    pub weekly: Option<i64>,
    pub weekly_crafts: Option<u32>,
    pub weekly_why: String,
    pub roi: Option<f64>,
    pub roi_why: String,
    pub payback_days: Option<f64>,
    pub payback_why: String,
    pub sold_per_day: Option<f64>,
    /// Days until a day's batch sells behind the units on sale and the
    /// player's own.
    pub sell_days: Option<f64>,
    pub liquidity_why: String,
    /// The materials of a day's batch.
    pub capital: Option<i64>,
    pub capital_why: String,
    /// What starting takes: the capital, and the recipe's price when it is
    /// still to learn (`None` when either is unknown).
    pub start_cost: Option<i64>,
    /// Percent the product's price moved over the run-up of the event
    /// measured (+22.0 = +22 %).
    pub event_change: Option<f64>,
    pub event_why: String,
    pub rare: Option<bool>,
    pub rarity_why: String,
    /// For a recipe to learn: its cheapest gold price, where it comes from
    /// (`auction`, `merchant`, `trainer`, `favor`, `drop`), and every source
    /// in words.
    pub learn_price: Option<i64>,
    pub learn_source: Option<String>,
    pub learn_sources: Vec<String>,
}

/// The ranking of one house's recipes for a character (or every character
/// trading there).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RecipeRanking {
    pub market: String,
    pub character_name: Option<String>,
    pub professions: Vec<String>,
    /// The gold of the character (or of every character trading here), and
    /// what the plan may spend of it (less the reserve).
    pub gold: Option<i64>,
    pub budget: Option<i64>,
    pub budget_why: String,
    /// The share of a product's sales counted.
    pub share: f64,
    /// Daily profit first.
    pub recipes: Vec<RankedRecipe>,
}

/// What the list can be sorted by.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RankSort {
    Daily,
    Weekly,
    Roi,
    Payback,
    Liquidity,
    Capital,
    Events,
}

impl RankSort {
    pub fn parse(s: &str) -> Option<RankSort> {
        Some(match s {
            "daily" => RankSort::Daily,
            "weekly" => RankSort::Weekly,
            "roi" => RankSort::Roi,
            "payback" => RankSort::Payback,
            "liquidity" => RankSort::Liquidity,
            "capital" => RankSort::Capital,
            "events" => RankSort::Events,
            _ => return None,
        })
    }
}

/// The figure a sort reads, oriented so that the smaller comes first:
/// the most gold, the highest ROI, the most sales, the biggest move near
/// events first; the fastest payback and the least capital first. `None`:
/// unknown, last.
fn key(r: &RankedRecipe, by: RankSort) -> Option<f64> {
    let neg = |v: f64| -v;
    match by {
        RankSort::Daily => r.daily.map(|v| neg(v as f64)),
        RankSort::Weekly => r.weekly.map(|v| neg(v as f64)),
        RankSort::Roi => r.roi.map(neg),
        RankSort::Payback => r.payback_days,
        RankSort::Liquidity => r.sold_per_day.map(neg),
        RankSort::Capital => r.capital.map(|v| v as f64),
        RankSort::Events => r.event_change.map(neg),
    }
    .filter(|v| v.is_finite())
}

/// Sorts the recipes by `by`, the unknown last; ties by daily profit, then
/// by name. The apps sort the same way on their side.
pub fn rank(recipes: &mut [RankedRecipe], by: RankSort) {
    let cmp = |a: Option<f64>, b: Option<f64>| match (a, b) {
        (Some(x), Some(y)) => x.total_cmp(&y),
        (Some(_), None) => std::cmp::Ordering::Less,
        (None, Some(_)) => std::cmp::Ordering::Greater,
        (None, None) => std::cmp::Ordering::Equal,
    };
    recipes.sort_by(|a, b| {
        cmp(key(a, by), key(b, by))
            .then_with(|| cmp(key(a, RankSort::Daily), key(b, RankSort::Daily)))
            .then_with(|| a.eval.name.cmp(&b.eval.name))
            .then_with(|| a.eval.spell_id.cmp(&b.eval.spell_id))
    });
}

/// `6s 41c`, `−19s 65c`: an amount that may be negative.
fn money(lang: &str, v: i64) -> String {
    if v < 0 {
        format!("−{}", coins(lang, -v))
    } else {
        coins(lang, v)
    }
}

/// "2 sources in the world catalogue, at best 7%".
fn drop_words(settings: &Settings, sources: usize, best: f64) -> String {
    let pct = capital_core::world::percent_text(best);
    match sources {
        1 => trf(settings, "1 fonte nel catalogo del mondo, {pct}", "1 source in the world catalogue, {pct}", &[("pct", &pct)]),
        n => trf(settings, "{n} fonti nel catalogo del mondo, al meglio {pct}", "{n} sources in the world catalogue, at best {pct}", &[("n", &n), ("pct", &pct)]),
    }
}

/// Why a recipe never pays back: "Never: every craft loses 16s 1c."
/// Why a craft that pays at today's price only has no figure to count on.
pub(crate) fn only_today_words(settings: &Settings, usual: Option<i64>) -> String {
    trf(settings, "Rende solo al prezzo di oggi: di solito si vende a {usual}.", "It pays only at today's price: it usually sells at {usual}.", &[("usual", &coins(&settings.language, usual.unwrap_or(0)))])
}

fn never(settings: &Settings, profit: i64) -> String {
    if profit < 0 {
        trf(settings, "Mai: ogni creazione perde {profit}.", "Never: every craft loses {profit}.", &[("profit", &coins(&settings.language, -profit))])
    } else {
        tr(settings, "Mai: una creazione non guadagna nulla.", "Never: a craft earns nothing.")
    }
}

/// "+22 %", "−6 %".
fn signed_pct(v: f64) -> String {
    format!("{}{:.0} %", if v >= 0.0 { "+" } else { "−" }, v.abs())
}

/// "2.2", "14": crafts or units with the precision they have.
fn amount(v: f64) -> String {
    if v >= 10.0 || (v - v.round()).abs() < 0.05 {
        format!("{:.0}", v.round())
    } else {
        format!("{v:.1}")
    }
}

/// "about 5 days", "within the day".
fn days_words(settings: &Settings, days: f64) -> String {
    if days <= 1.0 {
        tr(settings, "in giornata", "within the day")
    } else {
        let n = days.ceil();
        trf(settings, "circa {n} giorni", "about {n} days", &[("n", &format!("{n:.0}"))])
    }
}

/// The measure the figure near events reads: the study of the event, the
/// coming event it stands for (when one does), what moved apart from the
/// market around it.
struct EventMeasure {
    study: EventStudy,
    coming: Option<crate::events::DatedEvent>,
    movers: Option<EventMovers>,
}

impl EventMeasure {
    /// The product's move over the event's run-up, and why.
    fn figure(&self, settings: &Settings, item: ItemId, name: &str, class: Option<&str>) -> (Option<f64>, String) {
        let s = &self.study;
        let title = tr(settings, &s.title_it, &s.title_en);
        let market = s.index_on(0).map(|m| trf(settings, "; tutto il mercato {m}", "; the whole market {m}", &[("m", &signed_pct(m))])).unwrap_or_default();
        let say = |v: f64, what: String| {
            let pct = signed_pct(v);
            (
                Some(v),
                trf(settings, "{pct} nelle due settimane prima di «{title}» ({what}, misurato su questa casa d'aste{market}).", "{pct} over the two weeks before «{title}» ({what}, measured on this auction house{market}).", &[("pct", &pct), ("title", &title), ("what", &what), ("market", &market)]),
            )
        };
        if let Some(m) = self.movers.as_ref().and_then(|m| m.items.iter().find(|i| i.item_id == item)) {
            return say(m.change, tr(settings, "questo oggetto", "this item"));
        }
        if let Some(expect) = self.coming.as_ref().and_then(|e| e.expects(name)) {
            let key = if expect == Expect::Up { EXPECTED_UP } else { EXPECTED_DOWN };
            if let Some(v) = s.change(key, 0) {
                let what = if expect == Expect::Up { tr(settings, "gli oggetti che l'evento fa salire", "the items the event raises") } else { tr(settings, "gli oggetti che l'evento fa scendere", "the items the event lowers") };
                return say(v, what);
            }
        }
        if let Some(class) = class {
            if let Some(v) = s.change(class, 0) {
                return say(v, class_words(settings, class));
            }
            return (
                None,
                trf(settings, "Non misurato: lo studio di «{title}» non ha abbastanza oggetti come questo ({class}).", "Not measured: the study of «{title}» has too few items like this one ({class}).", &[("title", &title), ("class", &class_words(settings, class))]),
            );
        }
        (None, tr(settings, "Non misurato: non si sa che tipo di oggetto sia.", "Not measured: what kind of item it is is not known."))
    }
}

/// A kind of item as the studies group them, in words.
fn class_words(settings: &Settings, class: &str) -> String {
    match class {
        "consumable" => tr(settings, "i consumabili", "consumables"),
        "tradeskill" => tr(settings, "i materiali", "trade goods"),
        "armor" => tr(settings, "le armature", "armor"),
        "weapon" => tr(settings, "le armi", "weapons"),
        "recipe" => tr(settings, "le ricette", "recipes"),
        other => other.to_string(),
    }
}

/// Where a recipe still to learn comes from: its cheapest gold price and
/// the source, every source in words, and whether a trainer or a merchant
/// teaches it (not rare).
#[derive(Default)]
struct Sources {
    price: Option<i64>,
    source: Option<&'static str>,
    words: Vec<String>,
    trainer: Option<String>,
    merchant: Option<String>,
    /// Loot sources in the world catalogue, and the best chance of one.
    drops: Option<(usize, f64)>,
    /// The items that teach the recipe.
    items: Vec<ItemId>,
}

impl Engine {
    /// The recipes of `market` for a character (every character trading
    /// there when `None`), with the figures the Production page's list
    /// sorts and filters by (module docs), daily profit first.
    pub fn recipe_ranking(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<RecipeRanking> {
        let settings = self.settings()?;
        let origin = self.sales_origin(market, now)?;
        let measure = self.event_measure(market, now)?;
        let db = self.db();
        let characters = db.characters()?;
        let character = character_id.and_then(|id| characters.iter().find(|c| c.id == id));
        let traders: Vec<&Character> = characters.iter().filter(|c| c.trades_in(market)).collect();
        let pool: Vec<&Character> = match character {
            Some(c) => vec![c],
            None if traders.is_empty() => characters.iter().collect(),
            None => traders,
        };
        let share = settings.crafting.market_share.clamp(0.0, 1.0);
        // The gold the plan may spend: the character's, or every one's here
        // (gold goes by mail between them), less the reserve.
        let gold: Option<i64> = pool.iter().filter(|c| !c.profile_only()).map(|c| c.money).reduce(|a, b| a + b);
        let reserve = if settings.planner_reserve.is_finite() { settings.planner_reserve.clamp(0.0, 0.95) } else { 0.25 };
        let budget = gold.map(|g| ((g.max(0) as f64) * (1.0 - reserve)).floor() as i64);
        let budget_why = match (gold, budget) {
            (Some(g), Some(b)) => trf(&settings, "Il tuo oro, {g}, meno la riserva del {reserve} %: {b}, come nel piano.", "Your gold, {g}, less the {reserve} % reserve: {b}, as in the plan.", &[("g", &coins(&settings.language, g)), ("reserve", &format!("{:.0}", reserve * 100.0)), ("b", &coins(&settings.language, b))]),
            _ => tr(&settings, "Il tuo oro non è noto: importa i personaggi dal gioco.", "Your gold is not known: import your characters from the game."),
        };
        let empty = |professions: Vec<String>| RecipeRanking {
            market: market.id(),
            character_name: character.map(|c| c.name.clone()),
            professions,
            gold,
            budget,
            budget_why: budget_why.clone(),
            share,
            recipes: Vec::new(),
        };
        let Some((_, book)) = book_for(&db, &settings, market)? else { return Ok(empty(Vec::new())) };
        let known: HashSet<u32> = match character {
            Some(c) => c.known_recipe_set(),
            None => known_in_market(&characters, market),
        };
        let crafts_of: HashSet<String> = pool.iter().flat_map(|c| c.professions.iter().filter_map(|p| profession_slug(&p.name).map(str::to_string))).collect();
        let recipes = offered_recipes(&db, &settings)?;
        let by_spell: HashMap<u32, &Recipe> = recipes.iter().map(|r| (r.spell_id, r)).collect();
        let outlet = DisenchantOutlet::new(&db, &settings, &characters, market, &recipes, character)?;
        let makers = makers_in(&recipes, &settings, &characters, character, market);
        let evaluations = evaluate_all_with(&book, &recipes, &known, &settings.crafting, Some(&makers), |r| outlet.offer(&book, r));
        // What the characters already have to sell, wherever it is.
        let mut held: BTreeMap<ItemId, u64> = BTreeMap::new();
        for c in &pool {
            for (id, n) in c.stock(&[Location::Bags, Location::Bank, Location::Mail, Location::Auctions]) {
                *held.entry(id).or_insert(0) += n;
            }
        }
        let own_pace = crate::refresh::own_paces(&db, market, now)?;
        // Where recipes come from.
        let (seen_gold, seen_favor) = seen_merchants(&db, market)?;
        let trained = trained_facts(&db, &recipes)?;
        let catalogue = db.skill_recipes(None)?;
        let untaught = capital_core::leveling::untaught(&catalogue, &db.world_lessons()?);
        let taught: HashSet<u32> = catalogue.iter().filter(|s| s.taught_by.is_empty() && s.learn.is_none() && !untaught.contains(&s.spell_id)).flat_map(|s| std::iter::once(s.spell_id).chain(s.recipe_id.map(capital_core::recipe::api_id))).collect();
        let world_merchants = db.world_merchants()?;
        let has_catalogue = !world_merchants.is_empty();
        let side = match market.house {
            House::Alliance => Some("alliance"),
            House::Horde => Some("horde"),
            House::Neutral => None,
        };
        let ours = |s: Option<&str>| side.is_none() || s.map_or(true, |s| s.is_empty() || Some(s.to_ascii_lowercase().as_str()) == side);
        // The days the house had prices over the rarity window: those of
        // its busiest products (on sale every day the prices were read).
        let since = now - RARITY_DAYS * DAY;
        let mut priced_days: HashSet<i64> = HashSet::new();
        let mut busiest: Vec<&CraftEvaluation> = evaluations.iter().filter(|e| e.sold_per_day.is_some()).collect();
        busiest.sort_by(|a, b| b.sold_per_day.unwrap_or(0.0).total_cmp(&a.sold_per_day.unwrap_or(0.0)));
        let mut probed: HashSet<ItemId> = HashSet::new();
        for e in busiest {
            if probed.len() >= DAY_PROBES || priced_days.len() as i64 > RARITY_DAYS {
                break;
            }
            if probed.insert(e.product_id) {
                priced_days.extend(db.history(market, e.product_id, since)?.iter().filter(|h| h.at <= now).map(|h| h.at.div_euclid(DAY)));
            }
        }

        let mut out = Vec::new();
        for e in evaluations {
            let Some(recipe) = by_spell.get(&e.spell_id).copied() else { continue };
            let to_learn = !e.known;
            if to_learn && !crafts_of.contains(&recipe.profession) {
                continue; // nobody here has the profession
            }
            let ids: Vec<u32> = std::iter::once(recipe.spell_id).chain(recipe.aliases.iter().copied()).collect();
            let mut items: Vec<ItemId> = recipe.recipe_item_id.into_iter().chain(recipe.taught_by.iter().copied()).collect();
            items.sort_unstable();
            items.dedup();
            // ------------------------------------------------ the sources
            let mut src = Sources::default();
            let auction = items.iter().filter_map(|i| book.quote(*i).filter(|q| q.quantity > 0 && q.min_buyout > 0).map(|q| (q.min_buyout, q.auctions))).min_by_key(|(p, _)| *p);
            let mut merchant: Option<(i64, String)> = items.iter().filter_map(|i| seen_gold.get(i)).filter_map(|s| Some((s.price?, s.who.clone()))).min_by_key(|(p, _)| *p);
            for i in &items {
                for o in db.world_offers(Some(*i))? {
                    let Some(m) = world_merchants.get(&o.npc_id).filter(|m| ours(m.side.as_deref())) else { continue };
                    let Some((_, price)) = o.price_at(None) else { continue };
                    let unit = price / i64::from(o.stack.max(1));
                    if merchant.as_ref().map_or(true, |(p, _)| unit < *p) {
                        merchant = Some((unit, m.name.clone()));
                    }
                }
            }
            let favor = items.iter().filter_map(|i| seen_favor.get(i)).min_by_key(|s| s.favor.unwrap_or(u32::MAX));
            let read = trained.get(&recipe.profession).and_then(|t| ids.iter().find_map(|id| t.get(id))).copied();
            let mut trainer_cost: Option<i64> = read.and_then(|t| t.cost);
            let mut trainer_name: Option<String> = None;
            for (t, s) in db.world_trainers_teaching(&ids)? {
                if !ours(t.side.as_deref()) {
                    continue;
                }
                trainer_name.get_or_insert(t.name.clone());
                if let Some(c) = s.cost.filter(|c| *c > 0) {
                    trainer_cost = Some(trainer_cost.map_or(c, |k| k.min(c)));
                }
            }
            let by_trainer = read.is_some() || trainer_name.is_some() || ids.iter().any(|id| taught.contains(id));
            let mut drops: Vec<f64> = Vec::new();
            for i in &items {
                for (s, d) in db.world_sources(Some(*i))? {
                    if let Some(d) = d.filter(|d| !d.quest) {
                        drops.push(capital_core::world::drop_chance(d.drops, d.windows, s.looked, s.empty).chance);
                    }
                }
            }
            if let Some((p, n)) = auction {
                src.words.push(trf(&settings, "All'asta: {p} ({n} in vendita)", "At auction: {p} ({n} on sale)", &[("p", &coins(&settings.language, p)), ("n", &n)]));
            }
            if let Some((p, who)) = &merchant {
                src.words.push(trf(&settings, "Dal mercante: {who}, {p}", "From a merchant: {who}, {p}", &[("who", &who), ("p", &coins(&settings.language, *p))]));
                src.merchant = Some(who.clone());
            }
            if let Some(f) = favor {
                src.words.push(trf(&settings, "A Favor: {favor} ({who})", "For Favor: {favor} ({who})", &[("favor", &f.favor.unwrap_or(0)), ("who", &f.who)]));
                src.merchant.get_or_insert(f.who.clone());
            }
            if by_trainer {
                let who = trainer_name.clone().unwrap_or_else(|| tr(&settings, "l'istruttore", "the trainer"));
                let cost = trainer_cost.map(|c| format!(", {}", coins(&settings.language, c))).unwrap_or_else(|| tr(&settings, ", prezzo non letto", ", price not read"));
                src.words.push(trf(&settings, "Dall'istruttore: {who}{cost}", "From the trainer: {who}{cost}", &[("who", &who), ("cost", &cost)]));
                src.trainer = Some(who);
            }
            if !drops.is_empty() {
                let best = drops.iter().copied().fold(0.0, f64::max);
                src.words.push(format!("{} {}", tr(&settings, "Cade nel mondo:", "Drops in the world:"), drop_words(&settings, drops.len(), best)));
                src.drops = Some((drops.len(), best));
            }
            if let Some((source, price)) = cheapest(auction.map(|a| a.0), merchant.as_ref().map(|m| m.0), trainer_cost) {
                src.price = Some(price);
                src.source = Some(source);
            } else if favor.is_some() {
                src.source = Some("favor");
            } else if by_trainer {
                src.source = Some("trainer");
            } else if !drops.is_empty() {
                src.source = Some("drop");
            }
            if to_learn && src.source.is_none() {
                continue; // no source known: nothing to rank
            }
            src.items = items;
            out.push(self.rank_one(&settings, &book, recipe, e, to_learn, src, &RankInputs { market, share, held: &held, own_pace: &own_pace, origin: &origin, measure: measure.as_ref(), priced_days: &priced_days, since, now, has_catalogue }, &db)?);
        }
        let mut professions: Vec<String> = out.iter().map(|r| r.eval.profession.clone()).collect();
        professions.sort();
        professions.dedup();
        rank(&mut out, RankSort::Daily);
        Ok(RecipeRanking { recipes: out, ..empty(professions) })
    }

    /// The study the figure near events reads (module docs), with the
    /// coming event it stands for and what moved around it.
    fn event_measure(&self, market: &MarketKey, now: Timestamp) -> Result<Option<EventMeasure>> {
        // The latest complete study of a kind before `before`.
        let complete = |kind: &str, before: Timestamp| -> Result<Option<EventStudy>> {
            let mut before = before;
            for _ in 0..6 {
                let Some(s) = self.previous_study(market, kind, before)? else { return Ok(None) };
                if s.complete() {
                    return Ok(Some(s));
                }
                before = s.event_at;
            }
            Ok(None)
        };
        let mut coming: Vec<crate::events::DatedEvent> = self.calendar().dated(market.region).into_iter().filter(|e| e.kind != "reset" && e.at >= now - DAY && e.at <= now + EVENT_AHEAD).collect();
        coming.sort_by_key(|e| e.at);
        let mut found: Option<(EventStudy, Option<crate::events::DatedEvent>)> = None;
        for e in coming {
            if let Some(s) = complete(&e.kind, e.at)? {
                found = Some((s, Some(e)));
                break;
            }
        }
        if found.is_none() {
            found = complete("raid", now + 1)?.map(|s| (s, None));
        }
        let Some((study, coming)) = found else { return Ok(None) };
        let movers = self.event_movers(market, &study.event_id)?;
        Ok(Some(EventMeasure { study, coming, movers }))
    }

    fn rank_one(&self, settings: &Settings, book: &PriceBook, recipe: &Recipe, e: CraftEvaluation, to_learn: bool, src: Sources, inp: &RankInputs, db: &capital_store::Store) -> Result<RankedRecipe> {
        let s = settings;
        let y = e.expected_yield.max(1e-9);
        let cooldown = recipe.has_cooldown();
        let per_cooldown = recipe.cooldown_secs.filter(|c| *c > 0).map(|c| DAY as f64 / f64::from(c)).unwrap_or(1.0);
        let max_crafts = f64::from(s.planner_max_crafts.max(1));
        let de = e.to_disenchant().then(|| e.disenchant.as_ref().map_or(0, |o| o.cap));
        let sold = e.sold_per_day;
        let have = inp.held.get(&e.product_id).copied().unwrap_or(0) as f64;
        // What the player usually sells in a day, when more than its share.
        let pace = inp.own_pace.get(&e.product_id).copied();
        let own = sold.map(|v| (v, day_room(v, inp.share, pace))).filter(|(v, room)| *room > v * inp.share);
        let own_words = |v: f64, room: f64| trf(s, "Quante ne vendi di solito in un giorno ({n} su {v} vendite)", "As many as you usually sell in a day ({n} of {v} sales)", &[("n", &amount(room)), ("v", &amount(v))]);
        let unpriced = tr(s, "Sconosciuto: un materiale non ha prezzo qui.", "Unknown: a material has no price here.");
        let no_sales = tr(s, "Sconosciuto: non si sa quanto si vende il prodotto.", "Unknown: the product's sales are not known.");

        // ----------------------------------------------- crafts a day
        let demand = match de {
            Some(cap) => Some(cap as f64 / y),
            None => sold.map(|v| day_room(v, inp.share, pace) / y),
        };
        let crafts_a_day = demand.map(|d| if cooldown { d.min(per_cooldown) } else { d }.min(max_crafts));
        let share_words = trf(s, "Il tuo {share} %", "Your {share} %", &[("share", &format!("{:.0}", inp.share * 100.0))]);
        let rate_words = |c: f64| -> String {
            let base = match (de, sold) {
                (Some(cap), _) => trf(s, "Da disincantare: le vendite dei risultati ne reggono {cap} al giorno", "To disenchant: the results' sales take {cap} a day", &[("cap", &cap)]),
                (None, Some(_)) if own.is_some() => own.map(|(v, room)| own_words(v, room)).unwrap_or_default(),
                (None, Some(v)) => trf(s, "{share_words} di {v} vendite al giorno", "{share_words} of {v} sales a day", &[("share_words", &share_words), ("v", &amount(v))]),
                (None, None) => String::new(),
            };
            let cd = if cooldown && demand.is_some_and(|d| d > per_cooldown) { tr(s, ", una per tempo di ricarica", ", one per cooldown") } else { String::new() };
            let cap = if demand.is_some_and(|d| d > max_crafts) { trf(s, ", al più {max_crafts} come nel piano", ", {max_crafts} at most as in the plan", &[("max_crafts", &format!("{max_crafts:.0}"))]) } else { String::new() };
            trf(s, "{base}{cd}{cap}: {c} creazioni al giorno", "{base}{cd}{cap}: {c} crafts a day", &[("base", &base), ("cd", &cd), ("cap", &cap), ("c", &amount(c))])
        };

        // -------------------------------------------------- daily
        let (daily, daily_why) = match (e.complete, crafts_a_day) {
            (false, _) => (None, unpriced.clone()),
            (true, None) => (None, no_sales.clone()),
            (true, Some(_)) if e.only_today => (Some(0), only_today_words(s, e.usual_unit)),
            (true, Some(c)) => (Some((e.profit as f64 * c).round() as i64), format!("{} × {} {}.", rate_words(c), money(&s.language, e.profit), tr(s, "a creazione", "a craft"))),
        };

        // ----------------------------------------------- the queue
        let counted = book.craft_sale_price(e.product_id).unwrap_or(e.sale_unit);
        let listed = book.quote(e.product_id).map_or(0, |q| q.quantity);
        let ahead = book.supply_ahead(e.product_id, counted).map_or(listed, |(n, _)| n) as f64;

        // -------------------------------------------------- weekly
        let week_cooldown = recipe.cooldown_secs.filter(|c| *c > 0).map(|c| ((7 * DAY - 1) / i64::from(c) + 1) as f64);
        let (weekly_crafts, weekly_why) = match (e.complete, de, sold) {
            (false, _, _) => (None, unpriced.clone()),
            (true, Some(cap), _) => {
                let mut n = (cap as f64 * WEEK_DAYS / y + 1e-9).floor();
                let mut why = trf(s, "Da disincantare: {items} oggetti in 7 giorni dalle vendite dei risultati", "To disenchant: {items} items in 7 days from the results' sales", &[("items", &(cap * 7))]);
                if let Some(w) = week_cooldown.filter(|w| *w < n) {
                    n = w;
                    why.push_str(&trf(s, ", {w} col tempo di ricarica", ", {w} with the cooldown", &[("w", &format!("{w:.0}"))]));
                }
                (Some(n.min(max_crafts * WEEK_DAYS) as u32), why)
            }
            (true, None, None) => (None, no_sales.clone()),
            (true, None, Some(v)) => {
                // (Never under what is made in one of its days.)
                let day = own.filter(|(_, room)| *room > v * inp.share * WEEK_DAYS);
                let share_room = day.map_or(v * inp.share * WEEK_DAYS, |(_, room)| room) - have;
                let queue_room = v * WEEK_DAYS - ahead - have;
                let room = share_room.min(queue_room).max(0.0);
                let mut n = (room / y + 1e-9).floor();
                let mut why = match day {
                    Some((v, room)) => own_words(v, room),
                    None => trf(s, "{share_words} delle vendite di 7 giorni ({v})", "{share_words} of 7 days' sales ({v})", &[("share_words", &share_words), ("v", &amount(v * inp.share * WEEK_DAYS))]),
                };
                if have > 0.0 {
                    why.push_str(&trf(s, ", meno i {have} che hai già da vendere", ", less the {have} you already have to sell", &[("have", &format!("{have:.0}"))]));
                }
                if queue_room < share_room {
                    why.push_str(&trf(s, ", dietro i {ahead} in vendita prima dei tuoi", ", behind the {ahead} on sale before yours", &[("ahead", &format!("{ahead:.0}"))]));
                }
                if let Some(w) = week_cooldown.filter(|w| *w < n) {
                    n = w;
                    why.push_str(&trf(s, ", {w} col tempo di ricarica", ", {w} with the cooldown", &[("w", &format!("{w:.0}"))]));
                }
                if n > max_crafts * WEEK_DAYS {
                    n = max_crafts * WEEK_DAYS;
                    why.push_str(&trf(s, ", al più {n} come nel piano", ", {n} at most as in the plan", &[("n", &format!("{n:.0}"))]));
                }
                (Some(n as u32), why)
            }
        };
        let weekly = weekly_crafts.map(|n| if e.only_today { 0 } else { e.profit.saturating_mul(i64::from(n)) });
        let weekly_why = match weekly_crafts {
            Some(_) if e.only_today => only_today_words(s, e.usual_unit),
            Some(n) => trf(s, "{weekly_why}: {n} creazioni intere × {profit} a creazione.", "{weekly_why}: {n} whole crafts × {profit} a craft.", &[("weekly_why", &weekly_why), ("n", &n), ("profit", &money(&s.language, e.profit))]),
            None => weekly_why,
        };

        // ----------------------------------------------------- ROI
        let (roi, roi_why) = match (e.complete, e.cost) {
            (false, _) => (None, unpriced.clone()),
            (true, c) if c <= 0 => (None, tr(s, "Sconosciuto: i materiali non costano nulla.", "Unknown: the materials cost nothing.")),
            (true, c) => (Some(e.profit as f64 / c as f64), trf(s, "{profit} di profitto su {c} di materiali a creazione.", "{profit} profit on {c} of materials a craft.", &[("profit", &money(&s.language, e.profit)), ("c", &coins(&settings.language, c))])),
        };

        // ------------------------------------------- a day's batch
        let batch_crafts: u32 = if cooldown { 1 } else { crafts_a_day.map_or(1.0, |c| (c + 1e-9).floor().max(1.0)) as u32 };
        let batch_units = f64::from(batch_crafts) * y;
        let batch_words = match crafts_a_day {
            _ if cooldown => tr(s, "una creazione (tempo di ricarica)", "one craft (a cooldown)"),
            Some(c) if c >= 1.0 => trf(s, "{batch_crafts} creazioni (la tua parte di un giorno)", "{batch_crafts} crafts (your share of a day)", &[("batch_crafts", &batch_crafts)]),
            Some(_) => tr(s, "una creazione (la tua parte è meno di una al giorno)", "one craft (your share is under one a day)"),
            None => tr(s, "una creazione (le vendite non sono note)", "one craft (the sales are not known)"),
        };

        // ------------------------------------------------ liquidity
        let sell_days = match de {
            Some(_) => None,
            None => sold.and_then(|v| queue_days(ahead + have, batch_units, v)),
        };
        let liquidity_why = match (de, sold, sell_days) {
            (Some(_), _, _) => tr(s, "Da disincantare: non si mette all'asta, si vendono i risultati.", "To disenchant: it is not listed, its results are sold."),
            (None, None, _) => no_sales.clone(),
            (None, Some(v), Some(d)) => queue_words(s, d, (ahead + have) as u64, v, &origin_words(s, inp.origin)),
            (None, Some(v), None) => trf(s, "{v} venduti al giorno: nessuno compra.", "{v} sold a day: nobody buys.", &[("v", &amount(v))]),
        };

        // ------------------------------------------------- payback
        let (payback_days, payback_why) = if to_learn {
            let profit = e.complete.then_some(e.profit);
            match (src.price, profit, crafts_a_day.filter(|c| *c > 0.0)) {
                (_, None, _) => (None, unpriced.clone()),
                (_, Some(p), _) if p <= 0 => (None, never(s, p)),
                (_, Some(_), _) if e.only_today => (None, only_today_words(s, e.usual_unit)),
                (None, _, _) => (
                    None,
                    match src.source {
                        Some("favor") => tr(s, "Sconosciuto: si compra solo a Favor, nessun prezzo in oro.", "Unknown: bought for Favor only, no gold price."),
                        Some("trainer") => tr(s, "Sconosciuto: il prezzo dell'istruttore non è stato letto (apri la sua finestra in gioco).", "Unknown: the trainer's price was not read (open the trainer's window in game)."),
                        _ => tr(s, "Sconosciuto: nessun prezzo in oro (non è in vendita qui).", "Unknown: no gold price (none on sale here)."),
                    },
                ),
                (Some(_), Some(_), None) => (None, no_sales.clone()),
                (Some(price), Some(p), Some(c)) => {
                    let crafts = crafts_to_pay_back(Some(price), Some(p)).unwrap_or(0);
                    let days = f64::from(crafts) / c;
                    (
                        Some(days),
                        trf(s, "La ricetta, {price}, si ripaga in {crafts} creazioni: {days} a {c} creazioni al giorno.", "The recipe, {price}, pays for itself in {crafts} crafts: {days} at {c} crafts a day.", &[("price", &coins(&settings.language, price)), ("crafts", &crafts), ("days", &days_words(s, days)), ("c", &amount(c))]),
                    )
                }
            }
        } else {
            match (e.complete, sell_days) {
                (false, _) => (None, unpriced.clone()),
                // At a loss the materials' gold never all comes back.
                (true, _) if e.profit < 0 => (None, never(s, e.profit)),
                (true, Some(d)) => (Some(d), trf(s, "L'oro dei materiali torna quando il lotto di un giorno si vende. {liquidity_why}", "The materials' gold comes back as a day's batch sells. {liquidity_why}", &[("liquidity_why", &liquidity_why)])),
                (true, None) => (None, liquidity_why.clone()),
            }
        };

        // -------------------------------------------------- capital
        let capital = if e.complete { batch_cost(book, recipe, &e, batch_crafts) } else { None };
        let capital_why = match capital {
            Some(_) => trf(s, "I materiali del lotto di un giorno ai prezzi di oggi: {batch_words}.", "The materials of a day's batch at today's prices: {batch_words}.", &[("batch_words", &batch_words)]),
            None => unpriced.clone(),
        };
        let start_cost = match (capital, to_learn) {
            (Some(c), false) => Some(c),
            (Some(c), true) => src.price.map(|p| c + p).or(if src.source == Some("favor") { Some(c) } else { None }),
            (None, _) => None,
        };

        // ---------------------------------------------- near events
        let class = book.item(e.product_id).and_then(|i| i.class_name.as_deref()).map(str::to_ascii_lowercase);
        let (event_change, event_why) = match inp.measure {
            Some(m) => m.figure(s, e.product_id, &e.product_name, class.as_deref()),
            None => (None, tr(s, "Non misurato: nessun evento è ancora stato misurato su questa casa d'aste (servono le due settimane prima e dopo).", "Not measured: no event has been measured at this auction house yet (it takes the two weeks before and after one).")),
        };

        // --------------------------------------------------- rarity
        let (rare, rarity_why) = if let Some(t) = &src.trainer {
            (Some(false), trf(s, "Non rara: la insegna {trainer}.", "Not rare: {trainer} teaches it.", &[("trainer", &t)]))
        } else if let Some(m) = &src.merchant {
            (Some(false), trf(s, "Non rara: la vende {m}.", "Not rare: {m} sells it.", &[("m", &m)]))
        } else if src.items.is_empty() {
            (None, tr(s, "Non misurata: nessun oggetto la insegna e non si conosce istruttore o mercante.", "Not measured: no item teaches it and no trainer or merchant is known to."))
        } else if inp.priced_days.len() < RARITY_MIN_DAYS {
            (None, trf(s, "Non misurata: meno di {rarity_min_days} giorni di prezzi qui.", "Not measured: under {rarity_min_days} days of prices here.", &[("rarity_min_days", &RARITY_MIN_DAYS)]))
        } else {
            let mut on_sale: HashSet<i64> = HashSet::new();
            let mut most = 0u64;
            for i in &src.items {
                for h in db.history(inp.market, *i, inp.since)?.iter().filter(|h| h.quantity > 0 && h.at <= inp.now) {
                    on_sale.insert(h.at.div_euclid(DAY));
                    most = most.max(h.quantity);
                }
            }
            let days = inp.priced_days.len();
            let seen = on_sale.intersection(inp.priced_days).count();
            let rare = (seen as f64) < RARE_SHARE * days as f64;
            let head = if rare { tr(s, "Rara", "Rare") } else { tr(s, "Non rara", "Not rare") };
            let at_most = if most > 0 { trf(s, ", al più {most} alla volta", ", at most {most} at a time", &[("most", &most)]) } else { String::new() };
            let none = if inp.has_catalogue {
                tr(s, "; nessun istruttore o mercante noto la insegna o la vende", "; no trainer or merchant is known to teach or sell it")
            } else {
                tr(s, "; nessun istruttore o mercante noto (il catalogo del mondo non è ancora scaricato)", "; no trainer or merchant known (the world catalogue is not downloaded yet)")
            };
            let drops = src.drops.map(|(n, best)| format!("; {} {}", tr(s, "cade nel mondo:", "it drops in the world:"), drop_words(s, n, best))).unwrap_or_default();
            (Some(rare), trf(s, "{head}: in vendita {seen} giorni su {days} con prezzi qui{at_most}{none}{drops}.", "{head}: on sale on {seen} of {days} days with prices here{at_most}{none}{drops}.", &[("head", &head), ("seen", &seen), ("days", &days), ("at_most", &at_most), ("none", &none), ("drops", &drops)]))
        };

        Ok(RankedRecipe {
            to_learn,
            cooldown,
            skill_required: recipe.skill_required,
            crafts_a_day,
            batch_crafts,
            daily,
            daily_why,
            weekly,
            weekly_crafts,
            weekly_why,
            roi,
            roi_why,
            payback_days,
            payback_why,
            sold_per_day: sold,
            sell_days,
            liquidity_why,
            capital,
            capital_why,
            start_cost,
            event_change,
            event_why,
            rare,
            rarity_why,
            learn_price: src.price.filter(|_| to_learn),
            learn_source: src.source.filter(|_| to_learn).map(str::to_string),
            learn_sources: if to_learn { src.words } else { Vec::new() },
            eval: e,
        })
    }
}

/// What every recipe's figures share.
struct RankInputs<'a> {
    market: &'a MarketKey,
    share: f64,
    held: &'a BTreeMap<ItemId, u64>,
    /// What the player sells of an item on a day it sells any.
    own_pace: &'a BTreeMap<ItemId, f64>,
    origin: &'a crate::tk::SalesOrigin,
    measure: Option<&'a EventMeasure>,
    priced_days: &'a HashSet<i64>,
    since: Timestamp,
    now: Timestamp,
    has_catalogue: bool,
}

/// The materials of `crafts` crafts of a recipe at today's prices, walking
/// the order book (an essence as the other one of its tier when that costs
/// less: [`capital_core::planner::buy_cost`], its gold); a material the book
/// cannot supply in that quantity at the unit the evaluation priced it.
fn batch_cost(book: &PriceBook, recipe: &Recipe, e: &CraftEvaluation, crafts: u32) -> Option<i64> {
    let mut total: i64 = 0;
    for r in recipe.normalized_reagents() {
        let need = u64::from(r.quantity) * u64::from(crafts);
        let cost = capital_core::planner::buy_cost(book, r.item_id, need).map(|c| c.0).or_else(|| e.reagents.iter().find(|l| l.item_id == r.item_id).and_then(|l| l.unit_cost).map(|u| u.saturating_mul(need as i64)))?;
        total = total.saturating_add(cost);
    }
    Some(total)
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::auctions::PriceQuote;
    use capital_core::recipe::Reagent;
    use capital_sources::http::MockClient;

    use super::*;

    const NOW: i64 = 1_796_400_000;

    fn demo() -> (Engine, MarketKey) {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let m = e.active_market().unwrap();
        (e, m)
    }

    fn find<'a>(v: &'a RecipeRanking, name: &str) -> &'a RankedRecipe {
        v.recipes.iter().find(|r| r.eval.name == name).unwrap_or_else(|| panic!("{name} not ranked: {:?}", v.recipes.iter().map(|r| &r.eval.name).collect::<Vec<_>>()))
    }

    fn order(v: &RecipeRanking, by: RankSort) -> Vec<String> {
        let mut rows = v.recipes.clone();
        rank(&mut rows, by);
        rows.into_iter().map(|r| r.eval.name).collect()
    }

    /// A recipe of the demo's alchemist, learned from `item`.
    fn recipe(spell_id: u32, name: &str, product_id: u32, reagents: &[(u32, u32)], item: u32, cooldown_secs: Option<u32>) -> Recipe {
        Recipe {
            spell_id,
            name: name.into(),
            profession: "alchemy".into(),
            product_id,
            yield_min: 1,
            yield_max: 1,
            reagents: reagents.iter().map(|(i, q)| Reagent { item_id: *i, quantity: *q }).collect(),
            recipe_item_id: Some(item),
            taught_by: vec![],
            skill_required: Some(200),
            cooldown_secs,
            aliases: vec![],
        }
    }

    #[test]
    fn every_figure_of_the_demos_recipes() {
        let (e, m) = demo();
        let v = e.recipe_ranking(&m, None, NOW).unwrap();
        let settings = e.settings().unwrap();
        let book = book_for(&e.db(), &settings, &m).unwrap().unwrap().1;
        // The demo's alchemist knows three recipes; nobody has Mining or
        // Tailoring, so their recipes are not offered to learn.
        assert_eq!(v.recipes.len(), 3, "{:?}", v.recipes.iter().map(|r| &r.eval.name).collect::<Vec<_>>());
        assert!(v.recipes.iter().all(|r| !r.to_learn && r.learn_price.is_none() && r.learn_sources.is_empty()));
        // The gold the plan may spend: 125g less the 25 % reserve.
        assert_eq!((v.gold, v.budget), (Some(1_250_000), Some(937_500)));
        assert!(v.budget_why.contains("125g") && v.budget_why.contains("93g 75s"), "{}", v.budget_why);

        let elixir = find(&v, "Elixir of Fortitude (demo)");
        let sold = elixir.eval.sold_per_day.unwrap();
        let profit = elixir.eval.profit;
        // Crafts a day: a tenth of the sales; the daily profit, the
        // engine's own figure.
        assert!((elixir.crafts_a_day.unwrap() - sold * 0.10).abs() < 1e-9);
        assert_eq!(elixir.daily, Some((profit as f64 * sold * 0.10).round() as i64));
        assert_eq!(elixir.daily, elixir.eval.daily_potential);
        assert!(elixir.daily_why.starts_with("Your 10 % of 210 sales a day: 21 crafts a day × 6s 68c a craft"), "{}", elixir.daily_why);
        // A week: the share of 7 days' sales less the 15 on auction, whole
        // crafts; not seven days blindly.
        let crafts = (sold * 0.10 * 7.0 - 15.0).floor() as u32;
        assert_eq!(elixir.weekly_crafts, Some(crafts));
        assert_eq!(elixir.weekly, Some(profit * i64::from(crafts)));
        assert!(elixir.weekly.unwrap() < 7 * elixir.daily.unwrap());
        assert!(elixir.weekly_why.contains("less the 15 you already have to sell"), "{}", elixir.weekly_why);
        // ROI: profit over the materials.
        assert_eq!(elixir.roi, Some(profit as f64 / elixir.eval.cost as f64));
        // A day's batch: 20 crafts; its materials walking the book.
        assert_eq!(elixir.batch_crafts, 20);
        let materials: i64 = [(900_001, 2), (900_002, 1), (900_003, 1)].iter().map(|(i, q)| book.acquire(*i, q * 20).unwrap().total).sum();
        assert_eq!(elixir.capital, Some(materials));
        assert_eq!(elixir.start_cost, elixir.capital, "a known recipe costs its materials");
        // Payback of a known recipe: the days its batch takes to sell behind
        // the units on sale and the 15 of the character's own, its
        // liquidity's figure.
        let ahead = book.supply_ahead(900_004, book.craft_sale_price(900_004).unwrap()).unwrap().0 as f64;
        assert!((elixir.payback_days.unwrap() - (ahead + 15.0 + 20.0) / sold).abs() < 1e-9);
        assert_eq!(elixir.sell_days, elixir.payback_days);
        assert_eq!(elixir.sold_per_day, Some(sold));
        assert!(elixir.liquidity_why.starts_with("Sells within the day: "), "{}", elixir.liquidity_why);
        // Near events: the demo's previous raid opening measured
        // consumables at +22 % over its run-up, trade goods at +7 %.
        assert_eq!(elixir.event_change, Some(22.0));
        assert!(elixir.event_why.starts_with("+22 % over the two weeks before «Previous raid opening (demo)» (consumables, measured on this auction house; the whole market +2 %)"), "{}", elixir.event_why);
        let transmute = find(&v, "Transmute: Emberstone (demo)");
        assert_eq!(transmute.event_change, Some(7.0));
        // Rarity: a trainer teaches all three.
        assert!(v.recipes.iter().all(|r| r.rare == Some(false)), "{:?}", v.recipes.iter().map(|r| &r.rarity_why).collect::<Vec<_>>());
        assert_eq!(elixir.rarity_why, "Not rare: Alchemist Rowan (demo) teaches it.");
        // The transmute: one per cooldown, a batch of one, at a loss today.
        assert!(transmute.cooldown && transmute.batch_crafts == 1);
        assert!(transmute.daily.unwrap() < 0 && transmute.roi.unwrap() < 0.0);
        assert!(transmute.daily_why.contains("× −16s 1c a craft"), "{}", transmute.daily_why);
        assert_eq!((transmute.payback_days, transmute.payback_why.as_str()), (None, "Never: every craft loses 16s 1c."), "at a loss the materials' gold never all comes back");

        // The faster payback earns less a day: the Draught's batch sells
        // sooner than the Elixir's, the Elixir earns more each day.
        let draught = find(&v, "Draught of Clarity (demo)");
        assert!(draught.payback_days < elixir.payback_days && draught.daily < elixir.daily);
        assert_eq!(order(&v, RankSort::Daily), ["Elixir of Fortitude (demo)", "Draught of Clarity (demo)", "Transmute: Emberstone (demo)"]);
        assert_eq!(order(&v, RankSort::Payback), ["Draught of Clarity (demo)", "Elixir of Fortitude (demo)", "Transmute: Emberstone (demo)"]);
        // The other sorts.
        assert_eq!(order(&v, RankSort::Roi)[0], "Draught of Clarity (demo)");
        assert_eq!(order(&v, RankSort::Liquidity)[0], "Elixir of Fortitude (demo)");
        assert_eq!(order(&v, RankSort::Capital), ["Draught of Clarity (demo)", "Elixir of Fortitude (demo)", "Transmute: Emberstone (demo)"]);
        assert_eq!(order(&v, RankSort::Events).last().map(String::as_str), Some("Transmute: Emberstone (demo)"));
        // Asked for its character, the same recipes.
        let mine = e.recipe_ranking(&m, Some("demo-liraen"), NOW).unwrap();
        assert_eq!((mine.character_name.as_deref(), mine.recipes.len(), mine.budget), (Some("Liraen (demo)"), 3, Some(937_500)));
    }

    #[test]
    fn recipes_to_learn_say_their_source_payback_and_rarity() {
        let (e, m) = demo();
        e.db()
            .upsert_recipes(
                "addon",
                &[
                    // Cheap to learn (a Glass Vial on sale), little a craft.
                    recipe(555_001, "Alchemical Starsilk (test)", 900_009, &[(900_008, 6)], 900_003, None),
                    // Dear to learn (a Transmuted Emberstone), much a craft.
                    recipe(555_002, "Clear Draught (test)", 900_005, &[(900_002, 2), (900_003, 1)], 900_011, None),
                    // Taught by an item on sale one day of the last two weeks.
                    recipe(555_003, "Rare Philter (test)", 900_004, &[(900_002, 3)], 900_050, None),
                    // Taught by an item on sale nowhere: no source known.
                    recipe(555_004, "Lost Philter (test)", 900_004, &[(900_002, 4)], 900_051, None),
                    // A four-day cooldown.
                    recipe(555_005, "Slow Elixir (test)", 900_004, &[(900_002, 1)], 900_003, Some(4 * 86_400)),
                ],
                NOW,
            )
            .unwrap();
        // One Rare Philter recipe on sale now, never before.
        let mut snap = e.db().latest_snapshot(&m).unwrap().unwrap();
        snap.taken_at = NOW + 60;
        snap.quotes.push(PriceQuote { item_id: 900_050, variant: String::new(), min_buyout: 50_000, market_value: 50_000, median: 50_000, quantity: 1, auctions: 1, sold_per_day: None, change_24h: None, sale_rate: None, avg_sale: None, depth: vec![] });
        e.db().insert_snapshot(&snap, NOW + 60).unwrap();
        let now = NOW + 3_600;
        let v = e.recipe_ranking(&m, None, now).unwrap();
        assert!(v.recipes.iter().all(|r| r.eval.name != "Lost Philter (test)"), "no source: not offered");
        assert!(v.recipes.iter().all(|r| r.eval.profession == "alchemy"), "nobody here mines or tailors");

        let cheap = find(&v, "Alchemical Starsilk (test)");
        let dear = find(&v, "Clear Draught (test)");
        assert!(cheap.to_learn && dear.to_learn);
        // The cheapest gold price: the Glass Vial at auction or the
        // catalogue's merchant (25c).
        let vial = e.db().latest_snapshot(&m).unwrap().unwrap().quotes.iter().find(|q| q.item_id == 900_003).unwrap().min_buyout;
        assert_eq!(cheap.learn_price, Some(vial.min(25)));
        assert!(cheap.learn_sources.iter().any(|s| s == "From a merchant: Quartermaster Brin (demo), 25c"), "{:?}", cheap.learn_sources);
        assert_eq!(dear.learn_source.as_deref(), Some("auction"));
        // Payback: the price back in whole crafts at the crafts a day.
        for r in [cheap, dear] {
            let crafts = (r.learn_price.unwrap() as f64 / r.eval.profit as f64).ceil();
            assert!((r.payback_days.unwrap() - crafts / r.crafts_a_day.unwrap()).abs() < 1e-9, "{}", r.payback_why);
            assert_eq!(r.start_cost, Some(r.capital.unwrap() + r.learn_price.unwrap()));
        }
        assert!(dear.payback_why.starts_with("The recipe, "), "{}", dear.payback_why);
        // The fast payback earns less a day than the slow one: the two
        // orders disagree.
        assert!(cheap.payback_days < dear.payback_days && cheap.daily < dear.daily, "{:?} {:?} {} / {:?} {:?} {}", cheap.payback_days, cheap.daily, cheap.daily_why, dear.payback_days, dear.daily, dear.daily_why);
        let by_payback = order(&v, RankSort::Payback);
        let by_daily = order(&v, RankSort::Daily);
        let at = |o: &[String], n: &str| o.iter().position(|x| x == n).unwrap();
        assert!(at(&by_payback, "Alchemical Starsilk (test)") < at(&by_payback, "Clear Draught (test)"));
        assert!(at(&by_daily, "Clear Draught (test)") < at(&by_daily, "Alchemical Starsilk (test)"));
        assert_ne!(by_payback, by_daily);

        // Rarity: a merchant sells the Vial; the Emberstone is on sale every
        // day; the Rare Philter's item one day of fifteen with prices.
        assert_eq!(cheap.rare, Some(false));
        assert_eq!(dear.rare, Some(false));
        assert!(dear.rarity_why.starts_with("Not rare: on sale on 15 of 15 days with prices here, at most "), "{}", dear.rarity_why);
        assert!(dear.rarity_why.ends_with("; no trainer or merchant is known to teach or sell it; it drops in the world: 1 source in the world catalogue, 7%."), "{}", dear.rarity_why);
        let rare = find(&v, "Rare Philter (test)");
        assert_eq!(rare.rare, Some(true));
        assert!(rare.rarity_why.starts_with("Rare: on sale on 1 of 15 days with prices here, at most 1 at a time"), "{}", rare.rarity_why);
        assert_eq!(rare.learn_price, Some(50_000));

        // A four-day cooldown: a quarter of a craft a day, two in a week.
        let slow = find(&v, "Slow Elixir (test)");
        assert!(slow.cooldown);
        assert_eq!((slow.crafts_a_day, slow.weekly_crafts, slow.batch_crafts), (Some(0.25), Some(2), 1));
        assert_eq!(slow.daily, Some((slow.eval.profit as f64 * 0.25).round() as i64));
        assert_eq!(slow.weekly, Some(2 * slow.eval.profit));
        assert!(slow.weekly_why.contains(", 2 with the cooldown"), "{}", slow.weekly_why);
    }

    #[test]
    fn a_recipe_the_catalogues_trainers_do_not_teach_is_not_offered_to_learn() {
        use capital_core::leveling::SkillRecipe;
        use capital_core::world::{CatalogueTraining, WorldCatalogue};
        let (e, m) = demo();
        // A draught no item teaches, in a catalogue of ten more the trainers
        // of the world do teach.
        let mut draught = recipe(991_100, "Quest Draught (test)", 900_005, &[(900_002, 2), (900_003, 1)], 0, None);
        draught.recipe_item_id = None;
        e.db().upsert_recipes("addon", std::slice::from_ref(&draught), NOW).unwrap();
        let skill = |spell_id: u32, name: String, yellow: u32| SkillRecipe { spell_id, recipe_id: None, name, profession: "alchemy".into(), product_id: 0, yield_min: 1, yield_max: 1, reagents: vec![Reagent { item_id: 900_002, quantity: 1 }], taught_by: vec![], learn: None, yellow, grey: yellow + 20, cooldown_secs: None };
        let mut recipes = vec![skill(991_100, draught.name.clone(), 150)];
        recipes.extend((0..10).map(|i| skill(991_000 + i, format!("Draught {i} (test)"), 20 * (i + 1))));
        e.db().replace_skill_recipes(&recipes, NOW).unwrap();
        let offered = || e.recipe_ranking(&m, None, NOW).unwrap().recipes.into_iter().find(|r| r.eval.name == draught.name).map(|r| r.learn_sources);
        e.db().replace_world(&WorldCatalogue::default()).unwrap();
        assert_eq!(offered(), Some(vec!["From the trainer: the trainer, price not read".to_string()]), "taken for a trainer's without the catalogue");
        let lesson = |spell_id: u32| CatalogueTraining { npc_id: 990_401, spell_id, level: Some(5), skill: Some(10), cost: Some(900) };
        let mut world = WorldCatalogue { trainings: (0..10).map(|i| lesson(991_000 + i)).collect(), ..Default::default() };
        e.db().replace_world(&world).unwrap();
        assert_eq!(offered(), None, "nobody teaches it");
        // Taught by one of them, it is offered.
        world.trainings.push(lesson(991_100));
        world.trainers.push(capital_core::world::CatalogueTrainer { npc_id: 990_401, name: "Alchemist Rowan (demo)".into(), ..Default::default() });
        e.db().replace_world(&world).unwrap();
        assert_eq!(offered(), Some(vec!["From the trainer: Alchemist Rowan (demo), 9s".to_string()]));
    }

    #[test]
    fn unknown_figures_say_why_and_sort_last() {
        let (e, m) = demo();
        // A material priced nowhere.
        e.db().upsert_recipes("addon", &[recipe(555_010, "Odd Tonic (test)", 900_005, &[(900_099, 1)], 900_003, None)], NOW).unwrap();
        let v = e.recipe_ranking(&m, None, NOW).unwrap();
        let odd = find(&v, "Odd Tonic (test)");
        assert!(!odd.eval.complete);
        for (value, why) in [(odd.daily.map(|x| x as f64), &odd.daily_why), (odd.weekly.map(|x| x as f64), &odd.weekly_why), (odd.roi, &odd.roi_why), (odd.payback_days, &odd.payback_why), (odd.capital.map(|x| x as f64), &odd.capital_why)] {
            assert_eq!(value, None);
            assert_eq!(why, "Unknown: a material has no price here.");
        }
        assert_eq!(odd.start_cost, None, "never within a budget it cannot price");
        for by in [RankSort::Daily, RankSort::Weekly, RankSort::Roi, RankSort::Payback, RankSort::Capital] {
            assert_eq!(order(&v, by).last().map(String::as_str), Some("Odd Tonic (test)"), "{by:?}");
        }
        // Near events: a kind of item the study did not measure.
        let measure = e.event_measure(&m, NOW).unwrap().expect("the demo's raid study");
        let en = Settings::default();
        assert_eq!(measure.figure(&en, 1, "Anything", Some("armor")), (None, "Not measured: the study of «Previous raid opening (demo)» has too few items like this one (armor).".to_string()));
        assert_eq!(measure.figure(&en, 1, "Anything", None).0, None);
        // Without any study: not measured, never a guess.
        let bare = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        assert!(bare.event_measure(&m, NOW).unwrap().is_none());
        // Without characters, no gold: no budget.
        assert_eq!(bare.recipe_ranking(&m, None, NOW).unwrap().budget, None);
        assert!(RankSort::parse("payback") == Some(RankSort::Payback) && RankSort::parse("x").is_none());
    }
}
