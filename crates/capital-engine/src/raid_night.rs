//! The raid night: what a character's own raid nights cost, measured from
//! what its bags used up.
//!
//! * **The record** ([`RaidNight`], the addon's `raid`): inside a raid
//!   instance the addon counts the consumables in the bags when entering
//!   and at each change, and keeps the units that went without a trade,
//!   the mailbox, the bank, a merchant or a destroy (each night the
//!   consumables an evening used up, the last eight). The app keeps what
//!   each save brings, night by night ([`Engine::keep_raid_nights`]).
//! * **A typical night**: for each item, the median of the units used over
//!   the nights recorded (a night without it counts as none), so a potion
//!   drunk once in five nights is no part of it. Its cost is those units at
//!   today's price at the house: what buying them costs
//!   ([`PriceBook::acquire`]: a merchant's price when cheaper, else the
//!   auction house's), the market value where none is on sale.
//! * **Craft or buy**: for an item a recipe makes that one of the player's
//!   characters knows ([`known_in_market`]), the cost of its materials at
//!   today's prices over the units one craft makes (the cheapest such
//!   recipe), against buying; the cheaper and by how much a unit.
//! * **The trend**: the same night at the house's market value of each day
//!   of the last two weeks, from the stored history (a week of it at least,
//!   else none).
//! * **When to stock up**: one line at most, for the item whose purchase
//!   saves the most gold, when it costs at least the bargains' discount
//!   under its usual price ([`PriceBook::usual`]; no usual price, no line),
//!   no more than crafting it, and the bags, bank and mailbox hold fewer
//!   than the next [`STOCK_NIGHTS`] nights need.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::character::{Character, Location};
use capital_core::crafting::evaluate_with;
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::pricing::{PriceBook, PriceSource};
use capital_core::{ItemId, Timestamp, DAY};
use capital_savedvars::export::{RaidNight, RAID_NIGHTS};

use crate::analysis::{book_for, coins, known_in_market, makers_in, offered_recipes, tr};
use crate::events::value_at;
use crate::{Engine, Result, Settings};
use crate::i18n::trf;

/// Setting: the raid nights kept, by character id (JSON).
pub(crate) const NIGHTS_KEY: &str = "raid.nights";
/// Nights the stock-up line buys for, and whose units are kept from sale.
pub const STOCK_NIGHTS: u32 = 2;
/// Days since a character's last raid night after which nothing is kept
/// for the next: it no longer raids.
const KEEP_DAYS: i64 = 14;
/// Days of prices the trend reads, and the fewest days back it needs.
const TREND_DAYS: i64 = 14;
const TREND_MIN_DAYS: i64 = 7;
/// How old a day's market value may be for the trend's point of that day.
const TREND_TOLERANCE: Timestamp = 2 * DAY;

/// A night's cost on a day of the trend, at that day's market values.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RaidTrendPoint {
    pub at: Timestamp,
    pub total: Copper,
}

/// One consumable of the typical night.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RaidNightLine {
    pub item_id: ItemId,
    pub name: String,
    /// The median units used a night over the nights recorded (a night
    /// without it counts as none: a half when the two middle nights
    /// differ), and in how many of them it was used.
    pub per_night: f64,
    pub nights_used: u32,
    /// What buying a unit costs today, and where: `auction`, `merchant`,
    /// or `value` (none on sale: the market value).
    pub buy_unit: Option<Copper>,
    pub buy_at: Option<String>,
    /// What crafting a unit costs at today's material prices, by the
    /// cheapest recipe one of the player's characters knows; the recipe
    /// and who knows it.
    pub craft_unit: Option<Copper>,
    pub spell_id: Option<u32>,
    pub recipe: Option<String>,
    pub crafter: Option<String>,
    /// The cheaper way (`craft`, `buy`) when both are known, and what it
    /// saves a unit.
    pub cheaper: Option<String>,
    pub saving_unit: Option<Copper>,
    /// A night of it: at the buying price, and the cheaper way.
    pub night_buy: Option<Copper>,
    pub night_best: Option<Copper>,
    /// Units the character holds (bags, bank, mailbox).
    pub held: u64,
    /// What it usually sells for here.
    pub usual: Option<Copper>,
    /// The line in a sentence: «3 a night · craft 1g 20s / buy 1g 45s:
    /// crafting saves 25s each».
    pub text: String,
}

/// The one line that says to stock up now.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RaidStockUp {
    pub item_id: ItemId,
    pub name: String,
    /// How far under its usual price a unit costs now (percent, whole).
    pub under_pct: u32,
    /// Units to buy: the next nights' need less what is held.
    pub units: u64,
    pub need: u64,
    pub held: u64,
    pub unit: Copper,
    pub usual: Copper,
    /// What buying them now saves against the usual price.
    pub saving: Copper,
    pub text: String,
}

/// The raid night of a character ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct RaidNightView {
    pub market: String,
    pub character_id: Option<String>,
    pub character: Option<String>,
    /// Nights recorded (each used something), the first and the last.
    pub nights: u32,
    pub first_at: Option<Timestamp>,
    pub last_at: Option<Timestamp>,
    /// The raids those nights went to, the most frequent first.
    pub raids: Vec<String>,
    /// A typical night at today's prices, every item bought; and with the
    /// cheaper way for each. `None` without any price.
    pub total: Option<Copper>,
    pub total_best: Option<Copper>,
    /// Items of the night with no price today (out of the totals).
    pub unpriced: u32,
    /// The items, the costliest night first.
    pub lines: Vec<RaidNightLine>,
    /// The night at each day's market values over the last two weeks (a
    /// point a day where every item had one), and its change from the
    /// first point to the last, percent, with a sentence.
    pub trend: Vec<RaidTrendPoint>,
    pub trend_pct: Option<f64>,
    pub trend_text: Option<String>,
    pub stock_up: Option<RaidStockUp>,
    /// Ready to show: the head line («About 12g 40s a night»; before any
    /// night, the one sentence that says when it fills in), what it rests
    /// on, how it is measured.
    pub headline: String,
    pub detail: String,
    pub note: String,
}

/// The median units of each item over the nights (a night without it
/// counts as none); the items whose median is above none.
pub fn per_night(nights: &[RaidNight]) -> BTreeMap<ItemId, f64> {
    let n = nights.len();
    if n == 0 {
        return BTreeMap::new();
    }
    let mut by_item: BTreeMap<ItemId, Vec<u64>> = BTreeMap::new();
    for (k, night) in nights.iter().enumerate() {
        for (item, units) in &night.used {
            by_item.entry(*item).or_insert_with(|| vec![0; n])[k] += units;
        }
    }
    by_item
        .into_iter()
        .filter_map(|(item, mut v)| {
            v.sort_unstable();
            let m = if n % 2 == 1 { v[n / 2] as f64 } else { (v[n / 2 - 1] + v[n / 2]) as f64 / 2.0 };
            (m > 0.0).then_some((item, m))
        })
        .collect()
}

/// What the next [`STOCK_NIGHTS`] nights take of an item used `per_night`
/// (Raid.lua `R.NightsNeed`; the shared cases are fixtures/parity.lua's
/// `raid_nights`).
pub fn nights_need(per_night: f64) -> u64 {
    (f64::from(STOCK_NIGHTS) * per_night - 1e-9).ceil().max(0.0) as u64
}

/// Units as a sentence writes them: «3», «1,5» / «1.5».
fn units_words(settings: &Settings, u: f64) -> String {
    if (u - u.round()).abs() < 1e-9 {
        format!("{}", u.round() as i64)
    } else {
        crate::i18n::decimal(&settings.language, &format!("{u:.1}"))
    }
}

fn round(x: f64) -> Copper {
    x.round() as Copper
}

/// Units a character holds of an item: bags, bank and mailbox, bound or
/// not (a raid's consumables are used, not sold).
fn held_of(c: Option<&Character>, item: ItemId) -> u64 {
    c.map_or(0, |c| {
        c.holdings
            .iter()
            .filter(|h| h.item_id == item && h.variant.is_empty() && matches!(h.location, Location::Bags | Location::Bank | Location::Mail))
            .map(|h| h.quantity)
            .sum()
    })
}

/// What buying `units` of an item costs a unit today, and where; the
/// market value when none is on sale.
fn buy_price(book: &PriceBook, item: ItemId, units: u64) -> Option<(Copper, &'static str)> {
    if let Some(a) = book.acquire(item, units.max(1)) {
        let at = if a.source == PriceSource::Vendor { "merchant" } else { "auction" };
        return Some((a.unit, at));
    }
    let q = book.quote(item)?;
    let v = q.market_value.max(q.min_buyout);
    (v > 0).then_some((v, "value"))
}

impl Engine {
    /// Every character's raid nights the app keeps.
    fn stored_raid_nights(&self) -> Result<BTreeMap<String, Vec<RaidNight>>> {
        Ok(self.db().setting(NIGHTS_KEY)?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default())
    }

    /// A character's raid nights, oldest first.
    pub fn raid_nights(&self, character_id: &str) -> Result<Vec<RaidNight>> {
        Ok(self.stored_raid_nights()?.remove(character_id).unwrap_or_default())
    }

    /// The units the next nights of each character that raids take, by
    /// character and item: what it stocks up on is never sold.
    pub(crate) fn next_nights(&self, now: Timestamp) -> Result<BTreeMap<String, BTreeMap<ItemId, u64>>> {
        Ok(self
            .stored_raid_nights()?
            .into_iter()
            .filter(|(_, l)| l.iter().any(|n| n.ended_at >= now - KEEP_DAYS * DAY))
            .map(|(id, l)| (id, per_night(&l).into_iter().map(|(item, per)| (item, nights_need(per))).collect()))
            .collect())
    }

    /// Keeps the raid nights of a save: a night the app has (by its start)
    /// takes the save's version, a new one is added, and the last
    /// [`RAID_NIGHTS`] of each character stay. Returns the nights new or
    /// changed.
    pub(crate) fn keep_raid_nights(&self, nights: &[RaidNight]) -> Result<u32> {
        if nights.is_empty() {
            return Ok(0);
        }
        let mut all = self.stored_raid_nights()?;
        let mut changed = 0;
        for n in nights {
            let list = all.entry(n.character_id.clone()).or_default();
            match list.iter_mut().find(|o| o.started_at == n.started_at) {
                Some(o) if o == n => {}
                Some(o) => {
                    *o = n.clone();
                    changed += 1;
                }
                None => {
                    list.push(n.clone());
                    changed += 1;
                }
            }
        }
        for list in all.values_mut() {
            list.sort_by_key(|n| n.started_at);
            let excess = list.len().saturating_sub(RAID_NIGHTS);
            list.drain(..excess);
        }
        self.db().set_setting(NIGHTS_KEY, &serde_json::to_string(&all).unwrap_or_default())?;
        Ok(changed)
    }

    /// The raid night of a character at `market` ([module docs](self)):
    /// the character asked for when it has nights (the one picked for
    /// crafting may not raid); else the market's planning character when it
    /// has nights, else the character of this market (then any) with the
    /// latest night.
    pub fn raid_night(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<RaidNightView> {
        let settings = self.settings()?;
        let t = |it: &str, en: &str| tr(&settings, it, en);
        let all = self.stored_raid_nights()?;
        let characters = self.db().characters()?;
        let planner = self.planning_character(market, None)?;
        let latest = |trading: bool| {
            all.iter()
                .filter(|(id, l)| !l.is_empty() && (!trading || characters.iter().any(|c| &c.id == *id && c.trades_in(market))))
                .max_by_key(|(_, l)| l.iter().map(|n| n.ended_at).max().unwrap_or(0))
                .map(|(id, _)| id.clone())
        };
        let has = |id: &String| all.get(id).is_some_and(|l| !l.is_empty());
        let id: Option<String> = character_id
            .map(str::to_string)
            .filter(has)
            .or_else(|| planner.as_ref().map(|c| c.id.clone()).filter(has))
            .or_else(|| latest(true))
            .or_else(|| latest(false))
            .or_else(|| character_id.map(str::to_string))
            .or_else(|| planner.as_ref().map(|c| c.id.clone()));
        let character = id.as_deref().and_then(|id| characters.iter().find(|c| c.id == id));
        let nights: Vec<RaidNight> = id.as_deref().and_then(|id| all.get(id)).cloned().unwrap_or_default();
        let note = t(
            "Dentro un'istanza di raid l'addon conta i consumabili che lasciano le borse (pozioni, fiasche, elisir, cibo, pergamene, bende e ogni oggetto che si consuma usandolo): non quelli scambiati, spediti, messi in banca, venduti o distrutti. Una serata sono i raid di una sera (una nuova comincia dopo sei ore fuori da ogni raid); si tengono le ultime 8. Per ogni oggetto conta la mediana delle serate (una serata senza conta zero), ai prezzi di oggi della tua casa d'aste; creare costa i materiali ai prezzi di oggi, per le ricette che un tuo personaggio conosce.",
            "Inside a raid instance the addon counts the consumables that leave your bags (potions, flasks, elixirs, food, scrolls, bandages and any item used up when used): not those traded, mailed, banked, sold or destroyed. A night is one evening's raids (a new one starts after six hours outside any raid); the last 8 are kept. Each item counts the median of the nights (a night without it counts as none), at today's prices at your auction house; crafting costs its materials at today's prices, for the recipes one of your characters knows.",
        );
        let mut view = RaidNightView {
            market: market.id(),
            character_id: id.clone(),
            character: character.map(|c| c.name.clone()),
            nights: nights.len() as u32,
            first_at: nights.first().map(|n| n.started_at),
            last_at: nights.last().map(|n| n.started_at),
            note,
            ..Default::default()
        };
        if nights.is_empty() {
            view.headline = t("Si compila dopo la tua prima serata di raid.", "It fills in after your first raid night.");
            return Ok(view);
        }
        // The raids, the most frequent first.
        let mut raids: BTreeMap<String, u32> = BTreeMap::new();
        for (_, name) in nights.iter().flat_map(|n| n.raids.iter()).filter(|(_, n)| !n.is_empty()) {
            *raids.entry(name.clone()).or_default() += 1;
        }
        let mut raids: Vec<(String, u32)> = raids.into_iter().collect();
        raids.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        view.raids = raids.into_iter().map(|(n, _)| n).collect();

        let per = per_night(&nights);
        let db = self.db();
        let book = book_for(&db, &settings, market)?.map(|(_, b)| b);
        let recipes = offered_recipes(&db, &settings)?;
        drop(db);
        let known = known_in_market(&characters, market);
        let makers = makers_in(&recipes, &settings, &characters, None, market);
        // Who knows a recipe: the character itself first, then the others
        // of this market, then any.
        let crafter = |r: &capital_core::recipe::Recipe| -> Option<String> {
            let knows = |c: &&Character| r.is_known_by(&c.known_recipe_set());
            character
                .filter(|c| knows(c))
                .or_else(|| characters.iter().filter(|c| c.trades_in(market)).find(knows))
                .or_else(|| characters.iter().find(knows))
                .map(|c| c.name.clone())
        };
        let mut lines = Vec::new();
        for (item, units) in &per {
            let (item, units) = (*item, *units);
            let name = book.as_ref().map(|b| b.name(item)).unwrap_or_else(|| format!("Item #{item}"));
            let nights_used = nights.iter().filter(|n| n.used.iter().any(|(i, _)| *i == item)).count() as u32;
            let buy = book.as_ref().and_then(|b| buy_price(b, item, units.ceil() as u64));
            // The cheapest recipe a character knows, its materials at
            // today's prices over the units one craft makes.
            let craft = book.as_ref().and_then(|b| {
                recipes
                    .iter()
                    .filter(|r| r.product_id == item && r.is_known_by(&known))
                    .filter_map(|r| {
                        let e = evaluate_with(b, r, true, &settings.crafting, Some(&makers), None)?;
                        (e.complete && e.expected_yield > 0.0).then(|| (round(e.cost as f64 / e.expected_yield), r))
                    })
                    .min_by_key(|(unit, r)| (*unit, r.spell_id))
            });
            let (buy_unit, buy_at) = (buy.map(|b| b.0), buy.map(|b| b.1.to_string()));
            let craft_unit = craft.map(|c| c.0);
            let (cheaper, saving_unit) = match (buy_unit, craft_unit) {
                (Some(b), Some(c)) if c < b => (Some("craft".to_string()), Some(b - c)),
                (Some(b), Some(c)) => (Some("buy".to_string()), Some(c - b)),
                _ => (None, None),
            };
            let best_unit = match (buy_unit, craft_unit) {
                (Some(b), Some(c)) => Some(b.min(c)),
                (b, c) => b.or(c),
            };
            let held = held_of(character, item);
            let u = units_words(&settings, units);
            let mut text = trf(&settings, "{u} a serata (usato in {nights_used} serate su {nights})", "{u} a night (used in {nights_used} of {nights} nights)", &[("u", &u), ("nights_used", &nights_used), ("nights", &nights.len())]);
            match (craft_unit, buy_unit) {
                (Some(c), Some(b)) => {
                    text += &trf(&settings, " · creare {c} / comprare {b}", " · craft {c} / buy {b}", &[("c", &coins(&settings.language, c)), ("b", &coins(&settings.language, b))]);
                    match saving_unit.filter(|s| *s > 0) {
                        Some(s) if c < b => text += &trf(&settings, ": creare risparmia {s} l'uno", ": crafting saves {s} each", &[("s", &coins(&settings.language, s))]),
                        Some(s) => text += &trf(&settings, ": comprare risparmia {s} l'uno", ": buying saves {s} each", &[("s", &coins(&settings.language, s))]),
                        None => text += &t(": costano uguale", ": the same either way"),
                    }
                }
                (None, Some(b)) => text += &trf(&settings, " · comprare {b}", " · buy {b}", &[("b", &coins(&settings.language, b))]),
                (Some(c), None) => text += &trf(&settings, " · creare {c} (non in vendita)", " · craft {c} (none on sale)", &[("c", &coins(&settings.language, c))]),
                (None, None) => text += &t(" · nessun prezzo oggi", " · no price today"),
            }
            if let Some(who) = craft.and_then(|(_, r)| crafter(r)) {
                text += &trf(&settings, " (la ricetta la conosce {who})", " ({who} knows the recipe)", &[("who", &who)]);
            }
            lines.push(RaidNightLine {
                item_id: item,
                name,
                per_night: units,
                nights_used,
                buy_unit,
                buy_at,
                craft_unit,
                spell_id: craft.map(|(_, r)| r.spell_id),
                recipe: craft.map(|(_, r)| r.name.clone()),
                crafter: craft.and_then(|(_, r)| crafter(r)),
                cheaper,
                saving_unit,
                night_buy: buy_unit.map(|b| round(b as f64 * units)),
                night_best: best_unit.map(|b| round(b as f64 * units)),
                held,
                usual: book.as_ref().and_then(|b| b.usual(item)),
                text,
            });
        }
        lines.sort_by(|a, b| b.night_best.unwrap_or(-1).cmp(&a.night_best.unwrap_or(-1)).then_with(|| a.name.cmp(&b.name)));
        let priced: Vec<&RaidNightLine> = lines.iter().filter(|l| l.night_best.is_some()).collect();
        view.unpriced = (lines.len() - priced.len()) as u32;
        if !priced.is_empty() {
            view.total = Some(priced.iter().map(|l| l.night_buy.or(l.night_best).unwrap_or(0)).sum());
            view.total_best = Some(priced.iter().map(|l| l.night_best.unwrap_or(0)).sum());
        }
        view.headline = match view.total {
            Some(total) => trf(&settings, "Circa {total} a serata", "About {total} a night", &[("total", &coins(&settings.language, total))]),
            None => t("Nessun prezzo oggi per i consumabili delle tue serate", "No price today for your nights' consumables"),
        };
        let where_ = if view.raids.is_empty() { String::new() } else { format!(" ({})", view.raids.join(", ")) };
        let mut detail = if nights.len() == 1 {
            trf(&settings, "Una serata registrata dall'addon{where}, ai prezzi di oggi", "One night the addon recorded{where}, at today's prices", &[("where", &where_)])
        } else {
            trf(&settings, "La mediana di {nights} serate registrate dall'addon{where}, ai prezzi di oggi", "The median of {nights} nights the addon recorded{where}, at today's prices", &[("nights", &nights.len()), ("where", &where_)])
        };
        if let (Some(total), Some(best)) = (view.total, view.total_best) {
            if best < total {
                detail += &trf(&settings, " · {best} creando ciò che sai fare", " · {best} crafting what you can", &[("best", &coins(&settings.language, best))]);
            }
        }
        if view.unpriced > 0 {
            detail += &trf(&settings, " · {unpriced} senza prezzo", " · {unpriced} without a price", &[("unpriced", &view.unpriced)]);
        }
        view.detail = detail;

        // The trend: the same night at each day's market values.
        if !priced.is_empty() {
            let db = self.db();
            let since = now - (TREND_DAYS + 1) * DAY;
            let mut history = HashMap::new();
            for l in &priced {
                history.insert(l.item_id, db.history(market, l.item_id, since)?);
            }
            drop(db);
            for k in (0..=TREND_DAYS).rev() {
                let at = now - k * DAY;
                let mut total = 0.0;
                let mut whole = true;
                for l in &priced {
                    // A merchant's goods keep their price; the rest are read
                    // from the house's history.
                    let value = value_at(&history[&l.item_id], at, TREND_TOLERANCE).or(if l.buy_at.as_deref() == Some("merchant") { l.buy_unit } else { None });
                    match value {
                        Some(v) => total += v as f64 * l.per_night,
                        None => {
                            whole = false;
                            break;
                        }
                    }
                }
                if whole {
                    view.trend.push(RaidTrendPoint { at, total: round(total) });
                }
            }
            match (view.trend.first(), view.trend.last()) {
                (Some(first), Some(last)) if last.at - first.at >= TREND_MIN_DAYS * DAY && now - last.at <= DAY && first.total > 0 => {
                    let pct = (last.total - first.total) as f64 / first.total as f64 * 100.0;
                    let days = (last.at - first.at + DAY / 2) / DAY;
                    let ago = if days == TREND_DAYS { t("Due settimane fa", "Two weeks ago") } else { trf(&settings, "{days} giorni fa", "{days} days ago", &[("days", &days)]) };
                    view.trend_pct = Some(pct);
                    view.trend_text = Some(trf(&settings, "{ago} la stessa serata costava {then}, oggi {now} ({pct} %), ai valori di mercato di ogni giorno", "{ago} the same night cost {then}, today {now} ({pct} %), at each day's market values", &[("ago", &ago), ("then", &coins(&settings.language, first.total)), ("now", &coins(&settings.language, last.total)), ("pct", &format!("{pct:+.0}"))]));
                }
                _ => view.trend.clear(),
            }
        }

        // When to stock up: the one purchase that saves the most gold.
        if let Some(b) = book.as_ref() {
            view.stock_up = lines
                .iter()
                .filter_map(|l| {
                    let usual = l.usual.filter(|u| *u > 0)?;
                    let need = nights_need(l.per_night).max(1);
                    let units = need.checked_sub(l.held).filter(|u| *u > 0)?;
                    let (unit, at) = buy_price(b, l.item_id, units)?;
                    let under = 1.0 - unit as f64 / usual as f64;
                    if at != "auction" || under + 1e-9 < settings.flip_min_discount || l.craft_unit.is_some_and(|c| c < unit) {
                        return None;
                    }
                    let pct = (under * 100.0).round() as u32;
                    let saving = (usual - unit) * units as Copper;
                    let n = STOCK_NIGHTS;
                    Some(RaidStockUp {
                        item_id: l.item_id,
                        name: l.name.clone(),
                        under_pct: pct,
                        units,
                        need,
                        held: l.held,
                        unit,
                        usual,
                        saving,
                        text: trf(&settings, "{name} costa il {pct} % meno del solito: compra per {n} serate ({units})", "{name} is {pct} % under its usual price: buy for {n} nights ({units})", &[("name", &l.name), ("pct", &pct), ("n", &n), ("units", &units)]),
                    })
                })
                .max_by(|a, b| a.saving.cmp(&b.saving).then_with(|| b.item_id.cmp(&a.item_id)));
        }
        view.lines = lines;
        Ok(view)
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::auctions::{aggregate, Listing, MarketSnapshot, SourceKind};
    use capital_core::item::ItemInfo;
    use capital_sources::http::MockClient;

    use super::*;

    const NOW: Timestamp = 1_796_400_000;
    const GUID: &str = "Player-1-0000000A";
    const FLASK: u32 = 13_512;
    const POTION: u32 = 13_444;

    fn night(at: Timestamp, used: &[(u32, u64)]) -> RaidNight {
        RaidNight { character_id: "c".into(), started_at: at, ended_at: at + 3_600, raids: vec![(409, "Molten Core".into())], used: used.to_vec() }
    }

    fn english(e: &Engine) {
        let mut s = e.settings().unwrap();
        s.language = "en".into();
        e.save_settings(&s).unwrap();
    }

    /// A save of one character who knows the potion's recipe, with its
    /// raid nights (synthetic, written for these tests).
    fn save(nights: &str) -> String {
        format!(
            r#"AzerothCapitalDB = {{ schema = 2, client = {{ region = "eu" }}, settings = {{ ruleset = "normal" }},
                schematics = {{ [17580] = {{ name = "Major Mana Potion", prof = "Alchemy", out = {POTION}, min = 1, max = 1, r = {{ {{ 13463, 3 }}, {{ 13467, 2 }}, {{ 8925, 1 }} }} }} }},
                characters = {{ ["{GUID}"] = {{ guid = "{GUID}", name = "Liraen (demo)", faction = "Alliance", region = "eu", ruleset = "normal", level = 60, updated = {NOW},
                    professions = {{ {{ name = "Alchemy", rank = 300, max = 300 }} }}, recipes = {{ [17580] = true }},
                    bags = {{ {{ i = {POTION}, n = 2 }} }},
                    raid = {{ {nights} }} }} }} }}"#
        )
    }

    /// Prices of a house: a day a point for two weeks, then today's.
    fn prices(e: &Engine, m: &MarketKey, flask_before: i64, flask_now: i64) {
        e.db()
            .upsert_items(&[ItemInfo::named(FLASK, "Flask of Supreme Power"), ItemInfo::named(POTION, "Major Mana Potion"), ItemInfo::named(13_463, "Dreamfoil"), ItemInfo::named(13_467, "Icecap"), ItemInfo::named(8_925, "Crystal Vial")], NOW)
            .unwrap();
        for k in (0..=15).rev() {
            let at = NOW - k * DAY;
            let flask = if k == 0 { flask_now } else { flask_before };
            let listings: Vec<Listing> = [(FLASK, flask), (POTION, 5_000), (13_463, 1_000), (13_467, 500), (8_925, 100)]
                .iter()
                .map(|(i, p)| Listing { item_id: *i, variant: String::new(), quantity: 100, unit_buyout: *p })
                .collect();
            e.db().insert_snapshot(&MarketSnapshot { market: m.clone(), source: SourceKind::Demo, taken_at: at, quotes: aggregate(&listings) }, at).unwrap();
        }
    }

    #[test]
    fn a_night_costs_its_median_units_at_todays_prices_crafting_what_a_character_knows() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        english(&e);
        let m = e.active_market().unwrap();
        let nights = format!(
            "{{ at = {}, e = {}, r = {{ [409] = \"Molten Core\" }}, u = {{ [{FLASK}] = 3, [{POTION}] = 5 }} }}, {{ at = {}, e = {}, r = {{ [409] = \"Molten Core\", [249] = \"Onyxia's Lair\" }}, u = {{ [{FLASK}] = 3, [{POTION}] = 4 }} }}, {{ at = {}, e = {}, r = {{ [409] = \"Molten Core\" }}, u = {{ [{FLASK}] = 2, [{POTION}] = 6, [13931] = 1 }} }},",
            NOW - 9 * DAY, NOW - 9 * DAY + 10_800, NOW - 5 * DAY, NOW - 5 * DAY + 10_800, NOW - 2 * DAY, NOW - 2 * DAY + 10_800
        );
        let report = e.import_saved_variables(&save(&nights), NOW).unwrap();
        assert_eq!(report.raid_nights, 3);
        prices(&e, &m, 10_000, 6_500);
        let v = e.raid_night(&m, None, NOW).unwrap();
        assert_eq!((v.nights, v.character.as_deref()), (3, Some("Liraen (demo)")));
        assert_eq!(e.raid_night(&m, Some("Player-1-0000000B"), NOW).unwrap().character_id.as_deref(), Some(GUID), "a character with no night asked for: the one that raids");
        assert_eq!(v.raids, vec!["Molten Core".to_string(), "Onyxia's Lair".to_string()]);
        assert_eq!(v.lines.len(), 2, "the soup of one night is no part of a typical night: {:?}", v.lines);
        let flask = v.lines.iter().find(|l| l.item_id == FLASK).unwrap();
        assert_eq!((flask.per_night, flask.buy_unit, flask.buy_at.as_deref(), flask.craft_unit), (3.0, Some(6_500), Some("auction"), None));
        assert_eq!(flask.night_buy, Some(19_500));
        let potion = v.lines.iter().find(|l| l.item_id == POTION).unwrap();
        assert_eq!((potion.per_night, potion.buy_unit, potion.craft_unit, potion.cheaper.as_deref(), potion.saving_unit), (5.0, Some(5_000), Some(4_100), Some("craft"), Some(900)));
        assert_eq!((potion.crafter.as_deref(), potion.held), (Some("Liraen (demo)"), 2));
        assert_eq!(potion.text, "5 a night (used in 3 of 3 nights) · craft 41s / buy 50s: crafting saves 9s each (Liraen (demo) knows the recipe)");
        assert_eq!((v.total, v.total_best), (Some(44_500), Some(40_000)));
        assert_eq!(v.headline, "About 4g 45s a night");
        assert_eq!(v.detail, "The median of 3 nights the addon recorded (Molten Core, Onyxia's Lair), at today's prices · 4g crafting what you can");
        // Two weeks ago the flasks cost 10_000: 55_000 a night then.
        assert_eq!((v.trend.first().map(|p| p.total), v.trend.last().map(|p| p.total)), (Some(55_000), Some(44_500)));
        assert_eq!(v.trend_text.as_deref(), Some("Two weeks ago the same night cost 5g 50s, today 4g 45s (-19 %), at each day's market values"));
        // The flasks are 35 % under their usual price, none held: two nights' worth.
        let s = v.stock_up.expect("a line to stock up");
        assert_eq!((s.item_id, s.under_pct, s.units, s.need, s.held, s.saving), (FLASK, 35, 6, 6, 0, 6 * 3_500));
        assert_eq!(s.text, "Flask of Supreme Power is 35 % under its usual price: buy for 2 nights (6)");
        // The potion's herb is never to be offered: no craft that asks for it.
        e.set_item_excluded(13_463, true).unwrap();
        let v = e.raid_night(&m, None, NOW).unwrap();
        let potion = v.lines.iter().find(|l| l.item_id == POTION).unwrap();
        assert_eq!((potion.buy_unit, potion.craft_unit, potion.spell_id), (Some(5_000), None, None));
    }

    #[test]
    fn no_usual_price_or_a_price_near_it_says_nothing_about_stocking_up() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        english(&e);
        let m = e.active_market().unwrap();
        let nights = format!("{{ at = {}, e = {}, u = {{ [{FLASK}] = 3 }} }},", NOW - 2 * DAY, NOW - 2 * DAY + 3_600);
        e.import_saved_variables(&save(&nights), NOW).unwrap();
        // 10 % under: no line.
        prices(&e, &m, 10_000, 9_000);
        assert_eq!(e.raid_night(&m, None, NOW).unwrap().stock_up, None);
        // No history: no usual price, no line, and no trend.
        let fresh = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        english(&fresh);
        fresh.import_saved_variables(&save(&nights), NOW).unwrap();
        let listings = vec![Listing { item_id: FLASK, variant: String::new(), quantity: 100, unit_buyout: 3_000 }];
        fresh.db().insert_snapshot(&MarketSnapshot { market: m.clone(), source: SourceKind::Demo, taken_at: NOW, quotes: aggregate(&listings) }, NOW).unwrap();
        let v = fresh.raid_night(&m, None, NOW).unwrap();
        assert_eq!((v.stock_up, v.trend_text, v.total), (None, None, Some(9_000)));
        assert_eq!(v.detail, "One night the addon recorded, at today's prices");
    }

    /// What the card says to stock up on, no page says to sell: the units
    /// of the next two nights stay out of the stock advice, the game's
    /// posts, the page of the houses and the high price alert.
    #[test]
    fn what_the_next_nights_use_is_not_for_sale() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        english(&e);
        let nights = format!("{{ at = {}, e = {}, u = {{ [{FLASK}] = 3, [{POTION}] = 5 }} }},", NOW - 2 * DAY, NOW - 2 * DAY + 3_600);
        let text = save(&nights).replace(&format!("{{ i = {POTION}, n = 2 }}"), &format!("{{ i = {POTION}, n = 14 }}, {{ i = {FLASK}, n = 4 }}"));
        e.import_saved_variables(&text, NOW).unwrap();
        let mut s = e.settings().unwrap();
        s.house = capital_core::market::House::Alliance;
        e.save_settings(&s).unwrap();
        let m = e.active_market().unwrap();
        let market = |at: i64, factor: i64| {
            prices(&e, &m, 10_000, 10_000);
            let listings: Vec<Listing> = [(FLASK, 10_000 * factor), (POTION, 5_000 * factor)].iter().map(|(i, p)| Listing { item_id: *i, variant: String::new(), quantity: 100, unit_buyout: *p }).collect();
            let mut quotes = aggregate(&listings);
            quotes.iter_mut().for_each(|q| q.sold_per_day = Some(40.0));
            e.db().insert_snapshot(&MarketSnapshot { market: m.clone(), source: SourceKind::Demo, taken_at: at, quotes }, at).unwrap();
        };
        market(NOW + 60, 3);
        let at = NOW + 60;
        let of = |at: i64, item: ItemId| {
            let stock = e.stock_advice(&m, at).unwrap();
            let a = stock.iter().find(|a| a.item_id == item).unwrap();
            (a.action.clone(), a.quantity, a.path_text.clone())
        };
        assert_eq!(of(at, FLASK), ("keep".into(), 4, Some("Keep it: your next 2 raid nights use it.".into())));
        assert_eq!(of(at, POTION), ("sell".into(), 4, Some("10 more are for your next 2 raid nights.".into())));
        let posts = |at: i64| e.addon_payload(&m, Some(GUID), &[], at).unwrap().posts.iter().map(|l| (l.item_id, l.quantity)).collect::<BTreeMap<_, _>>();
        assert_eq!(posts(at), [(POTION, 4)].into_iter().collect());
        let houses = e.cross_market(&m, None, at).unwrap().stock;
        assert_eq!(houses.iter().map(|l| (l.item_id, l.quantity)).collect::<Vec<_>>(), [(POTION, 4)]);
        let dear: Vec<_> = e.alerts(&m, at).unwrap().into_iter().filter(|a| a.kind == crate::AlertKind::PriceSpike).collect();
        assert_eq!(dear.iter().map(|a| a.item_id).collect::<Vec<_>>(), [Some(POTION)]);
        assert!(dear[0].detail.ends_with("a good moment to sell the 4 you hold."), "{}", dear[0].detail);
        // Three weeks without a raid: it no longer raids, all of it is free.
        let later = NOW + 20 * DAY;
        market(later, 1);
        assert_eq!((of(later, FLASK).1, of(later, FLASK).2, of(later, POTION).1), (4, None, 14));
        assert_eq!(posts(later), [(FLASK, 4), (POTION, 14)].into_iter().collect());
    }

    #[test]
    fn before_any_night_one_sentence() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        english(&e);
        let m = e.active_market().unwrap();
        e.import_saved_variables(&save(""), NOW).unwrap();
        let v = e.raid_night(&m, None, NOW).unwrap();
        assert_eq!((v.nights, v.headline.as_str(), v.lines.len(), v.total), (0, "It fills in after your first raid night.", 0, None));
        assert!(v.detail.is_empty() && v.stock_up.is_none() && v.trend.is_empty());
    }

    #[test]
    fn each_save_updates_its_nights_and_the_last_eight_stay() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let first = format!("{{ at = {}, e = {}, u = {{ [{FLASK}] = 1 }} }},", NOW - DAY, NOW - DAY + 600);
        assert_eq!(e.import_saved_variables(&save(&first), NOW).unwrap().raid_nights, 1);
        assert_eq!(e.import_saved_variables(&save(&first), NOW).unwrap().raid_nights, 0, "the same night again: nothing");
        let grown = format!("{{ at = {}, e = {}, u = {{ [{FLASK}] = 3 }} }},", NOW - DAY, NOW - DAY + 7_200);
        assert_eq!(e.import_saved_variables(&save(&grown), NOW).unwrap().raid_nights, 1, "the night grew");
        assert_eq!(e.raid_nights(GUID).unwrap()[0].used, vec![(FLASK, 3)]);
        // Ten more nights, from a save that keeps eight: the app keeps eight.
        let many: String = (2..12).map(|k| format!("{{ at = {}, e = {}, u = {{ [{FLASK}] = {k} }} }},", NOW - 20 * DAY + k * DAY, NOW - 20 * DAY + k * DAY + 600)).collect();
        e.import_saved_variables(&save(&many), NOW).unwrap();
        let kept = e.raid_nights(GUID).unwrap();
        assert_eq!(kept.len(), RAID_NIGHTS);
        assert_eq!(kept.last().unwrap().started_at, NOW - DAY, "the latest stays");
        // A night dated in the future is left out.
        let ahead = format!("{{ at = {}, e = {}, u = {{ [{FLASK}] = 1 }} }},", NOW + 400 * DAY, NOW + 400 * DAY + 600);
        assert_eq!(e.import_saved_variables(&save(&ahead), NOW).unwrap().raid_nights, 0);
    }

    #[test]
    fn the_demo_has_raid_nights() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        english(&e);
        let m = e.active_market().unwrap();
        let v = e.raid_night(&m, None, NOW).unwrap();
        assert_eq!((v.nights, v.character.as_deref()), (5, Some("Liraen (demo)")));
        let elixir = v.lines.iter().find(|l| l.item_id == 900_004).expect("the demo's elixir");
        assert_eq!(elixir.per_night, 3.0);
        assert!(elixir.craft_unit.is_some() && elixir.buy_unit.is_some(), "{elixir:?}");
        assert!(v.total.is_some() && v.headline.starts_with("About "), "{}", v.headline);
    }

    #[test]
    fn a_typical_night_is_the_median_of_the_nights() {
        let nights = vec![night(1, &[(1, 3), (2, 1)]), night(2, &[(1, 2)]), night(3, &[(1, 3), (3, 4)])];
        let per = per_night(&nights);
        assert_eq!(per.get(&1), Some(&3.0));
        assert_eq!(per.get(&2), None, "used once in three nights: no part of a typical night");
        assert_eq!(per.get(&3), None);
        let even = vec![night(1, &[(1, 3)]), night(2, &[(1, 2)]), night(3, &[(1, 1), (2, 2)]), night(4, &[(2, 2)])];
        let per = per_night(&even);
        assert_eq!((per.get(&1), per.get(&2)), (Some(&1.5), Some(&1.0)), "the two middle nights, halved");
        assert!(per_night(&[]).is_empty());
    }
}
