//! Today's plan: the crafts, the bargains, the trades between houses and
//! the sales from stock in one plan, within the gold and the time the
//! player has ([`capital_core::allocate`]), with the one number shown first:
//! the gold it is expected to bring, as a median and a band ("Today: about
//! 38g (21 to 52)"), and never a band before its tables have their cases
//! ("Today: about 38g (no range)").
//!
//! What a line counts: a batch of crafts, what its units fetch less its
//! materials and the deposits it expects to lose; a bargain or a trade,
//! the same less its purchase; a sale from stock, what it adds over a
//! merchant's price (the goods are already the player's); a profession
//! cooldown that is ready (`cooldown`), its one craft. The range of the
//! plan is the sum of its lines scenario by scenario; it is shown only when
//! every line has one, and the number without it is the mean, said to have
//! no range.
//!
//! Every line, whatever its kind, carries the same figures worked out the
//! same way: the gold it ties up; what it is expected to add, with its
//! band and its chance of a loss when its tables have their cases (else
//! its evidence says why not); its minutes, measured on the player's own
//! days for what it does (else why they are not: the trip to a merchant or
//! to another house, the disenchanting); the days until its gold comes
//! back; and its evidence in words. When time is what the plan runs
//! into, a line whose minutes are not measured is left out, said so: it
//! cannot be weighed in gold a minute.
//!
//! The days to cash are the figure the page that owns the line shows, so
//! the same units take the same days wherever they are shown: a batch of
//! crafts, the production plan's wait behind the units on sale
//! ([`capital_core::planner::SellTime::days_for`], the same function and
//! sentence as Production); what is bought here or from a merchant to sell
//! here (a bargain, a resale, gear to disenchant and its results), the
//! same queue at the price it is sold at
//! ([`capital_core::planner::queue_days`]); a sale from stock, the stock
//! advice's days and a trade the cross-market page's
//! ([`capital_core::liquidity::days_to_sell`], said as theirs).

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::allocate::{allocate, Action, ActionKind, Allocation, Binding, Limits, Step, Stop};
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::outcome::{whole_gold, Draws, Evidence, Outcome, Sample, SCENARIOS};
use capital_core::planner::{QuantityLimit, SellTime};
use capital_core::pricing::PriceBook;
use capital_core::{ItemId, Timestamp, DAY};

use crate::analysis::{coins, tr};
use crate::settings::Settings;
use crate::today_detail::{advice_words, explain_line, reliability, reliability_words, DataQuality, LineExplain, Reliability};
use crate::{Engine, Result};
use crate::i18n::trf;

/// Actions of each type before the minutes of that type are measured.
pub const MIN_TIMED: u32 = 10;
/// Days of play before the sessions say how long the player plays.
const MIN_PLAY_DAYS: usize = 7;
/// Bargains looked at.
const MAX_FLIPS: usize = 20;
const PREVIOUS: &str = "today.prev";
/// When each item was last left out of the plans or allowed again.
const EXCLUDED_AT_KEY: &str = "excluded.at";
/// Such choices kept.
const MAX_DECIDED: usize = 500;

/// A line of today's plan.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TodayLine {
    /// `craft`, `flip`, `carry`, `sell`, `resale` (bought from a merchant,
    /// sold at auction), `disenchant` (bought at auction to disenchant) or
    /// `cooldown` (a profession cooldown ready now: its one craft).
    pub kind: String,
    pub key: String,
    pub item_id: u32,
    pub spell_id: u32,
    pub name: String,
    /// Crafts (a batch) or units.
    pub quantity: u64,
    /// What the line would have had without the plan's limits (the
    /// batch's crafts, the bargain's units).
    pub wanted: u64,
    /// The gold it ties up: the materials to buy, the purchase (none for a
    /// sale from stock).
    pub gold: Copper,
    /// Minutes: the player's measured times for what the line does, else
    /// the addon's own, said an estimate in `minutes_why`; none, and why,
    /// for what is not timed (the trip to a merchant or to another house,
    /// the disenchanting).
    pub minutes: Option<f64>,
    #[serde(default)]
    pub minutes_why: Option<String>,
    /// What the line adds to the day: a batch, a bargain or a trade, its
    /// profit; a sale from stock, what it brings over a merchant's price
    /// (the goods are already the player's).
    pub outcome: Outcome,
    /// Where `outcome` comes from, in words ("first estimate (market
    /// prices, 412 past batches)"), which also says why there is no band
    /// nor chance of a loss when there is none.
    #[serde(default)]
    pub evidence_text: String,
    /// Why it has this quantity: the plan's `stop` (`whole`, `value`,
    /// `cash`, `time`, `item_cap`) and, for a batch, the planner's
    /// `limit` (`share`, `liquidity`, `cash`, `price`, `max`, `cooldown`,
    /// `materials`).
    pub stop: String,
    pub limit: Option<String>,
    pub share_cap: u32,
    pub next_sells: Option<f64>,
    /// The days until the line's gold comes back, as the page that owns
    /// the line says them ([module docs](self)): a batch, its wait behind
    /// the units on sale, the production plan's ("Sells in ~2 days: 319 on
    /// sale, 198 a day (measured here)."); a sale from stock or a trade,
    /// the stock advice's and the cross-market page's ("Cash back in ~2
    /// days, as in «Your stock»: at your share of the sales (10%) or
    /// more."); or why it is not known.
    pub sell_days: Option<f64>,
    pub sell_text: Option<String>,
    /// The chance its units all sell within two days
    /// ([`capital_core::liquidity::sale_chance`]), by which the next move
    /// is chosen ([`move_sale`]); none when nothing tells the sales.
    #[serde(default)]
    pub sale: Option<f64>,
    /// A sale from stock: the length to list it for and how fast it sells
    /// (`within_day`, `two_or_three`, `slow`), for the pages' tags.
    pub duration: Option<u32>,
    pub speed: Option<String>,
    /// A cooldown: what it is worth a day (one craft's profit over its
    /// length), its length and whether that is the table's estimate (not
    /// the game's own reading).
    #[serde(default)]
    pub per_day: Option<Copper>,
    #[serde(default)]
    pub cooldown_secs: Option<u32>,
    #[serde(default)]
    pub cooldown_estimated: bool,
    /// A batch: where its units go (`auction`, `disenchant`, …).
    #[serde(default)]
    pub outlet: Option<String>,
    /// The reason in a sentence, in the app's language.
    pub why: String,
    /// A sale of goods the plan's character does not have: the character
    /// who holds most of them. Said in `why`; the next move only when
    /// nothing else is left to do ([`next_line`]).
    #[serde(default)]
    pub held_by: Option<String>,
    /// Who else holds them, in words ("Bram has them: log in with that
    /// character.", "Bram has 12 of them."): a sale's `why` opens with it,
    /// and a page that shows its length and speed as tags instead says
    /// this one apart.
    #[serde(default)]
    pub held_text: Option<String>,
    /// Why the line's figure is the player's own, when it is, as a
    /// sentence.
    #[serde(default)]
    pub own_text: Option<String>,
    /// What a bargain counts on beyond today's prices, when it does
    /// ([`crate::why::ahead_words`]): said in place of how the others
    /// turned out.
    #[serde(default)]
    pub ahead_text: Option<String>,
    /// Signs that the line may be wrong in the game
    /// ([`capital_core::doubt`]: `bag`, `fell`, `spike`, `holiday`, `churn`,
    /// `return`, `crumbs`, `never`): it stays in the plan, with them in
    /// words (`doubt_text`), but is never the next move.
    #[serde(default)]
    pub doubt: Vec<String>,
    #[serde(default)]
    pub doubt_text: Option<String>,
    /// How the last closed advice of this kind and item went, from the
    /// player's own records ([`crate::advice_log::last_time_words`]).
    #[serde(default)]
    pub last_time: Option<String>,
    /// Essences split or combined in the bags: a batch's bought as the
    /// other essence of their tier, the purchase in words
    /// ([`crate::analysis::essence_words`]); a sale from stock converted
    /// first, how ([`crate::analysis::essence_sale_words`]).
    #[serde(default)]
    pub essence_note: Option<String>,
    /// The action in a few words, for a card ("Craft 10", "Buy 12, at most
    /// 1g 20s each, and resell at auction", "Sell 5";
    /// [`crate::today_detail::advice_words`]), and for a purchase the most
    /// a unit may cost (a bargain's ceiling, a merchant's price).
    #[serde(default)]
    pub advice: String,
    #[serde(default)]
    pub buy_max: Option<Copper>,
    /// When the gold is back, in words ("within the day", "in ~2 days";
    /// "unknown").
    #[serde(default)]
    pub sell_when: String,
    /// The figures an experienced player asks for, each `None` with why
    /// when this house's data do not say it (never a figure made up): the
    /// expected profit (its median, else its mean) over the gold it ties
    /// up; the units of what it sells here sold a day and on sale now; the
    /// chance a 24-hour listing of its units sells them out (the stock
    /// advice's chance, [`crate::liquidity::SellAdvice::p24`]).
    #[serde(default)]
    pub roi: Option<f64>,
    #[serde(default)]
    pub roi_why: Option<String>,
    #[serde(default)]
    pub sold_per_day: Option<f64>,
    #[serde(default)]
    pub sold_per_day_why: Option<String>,
    #[serde(default)]
    pub on_sale: Option<u64>,
    #[serde(default)]
    pub on_sale_why: Option<String>,
    #[serde(default)]
    pub sell_24h: Option<f64>,
    #[serde(default)]
    pub sell_24h_why: Option<String>,
    /// The price a unit it sells here is counted at, and the one under
    /// which the line brings nothing (a sale from stock: no more than a
    /// merchant pays): what would change the advice ([`break_even`]).
    #[serde(default)]
    pub sell_at: Option<Copper>,
    #[serde(default)]
    pub even: Option<Copper>,
    /// How far its figure can be trusted, in a word (`high`, `medium`,
    /// `low`; [`crate::today_detail::reliability`]), and why in words.
    #[serde(default)]
    pub reliability: String,
    #[serde(default)]
    pub reliability_text: String,
    /// Why it is advised, what it can earn, how reliable the estimate is,
    /// how fresh the data are: the panel behind the line's "Why?".
    #[serde(default)]
    pub explain: LineExplain,
}

/// An item the player asked never to be offered.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TodayExcluded {
    pub item_id: u32,
    pub name: String,
}

/// An action left out of the plan, and why.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TodayLeftOut {
    pub kind: String,
    pub item_id: u32,
    pub name: String,
    /// `value`, `cash`, `time`, `item_cap`, `slow` (it does not sell within
    /// the listings made), `behind` (it would wait past the longest wait
    /// behind the units on sale), `untimed` (its minutes are not measured
    /// and time is what the plan runs into), `cooldown` (a cooldown not
    /// ready yet, or sharing its cooldown with a better one).
    pub why_code: String,
    pub why: String,
}

/// Today's plan ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct TodayPlan {
    pub market: String,
    pub character: Option<String>,
    /// The one number: the plan's median and band (none before the tables
    /// have their cases), its mean, the chance it loses.
    pub outcome: Outcome,
    /// The head line, ready to show ("Today: about 38g (21 to 52)").
    pub headline: String,
    /// Where the number comes from, in words ("first estimate (market
    /// prices, 412 past batches)"), or why there is no range yet ("the
    /// range comes after two weeks of saved prices").
    pub evidence_text: String,
    /// Gold an hour of play, when the minutes of every line are measured.
    pub per_hour: Option<Copper>,
    /// The plan's minutes: measured when `minutes_measured`, else the
    /// addon's estimate.
    pub minutes: Option<f64>,
    pub minutes_measured: bool,
    /// Purchases, crafts and auctions the plan takes (shown instead of
    /// minutes until they are measured).
    pub buys: u32,
    pub crafts: u32,
    pub posts: u32,
    pub counts_text: String,
    /// Gold to spend and gold the plan uses.
    pub cash: Copper,
    pub gold: Copper,
    pub lines: Vec<TodayLine>,
    pub left_out: Vec<TodayLeftOut>,
    /// The next step ([`next_line`]): of the lines with no sign of doubt,
    /// the one that brings most gold for each minute of play, counting the
    /// chance its goods sell and how far its figure is measured; the one
    /// every page and the game's guide show first, and what to do, in
    /// words ("Craft 5× Elixir of …").
    #[serde(default)]
    pub next: Option<usize>,
    #[serde(default)]
    pub next_text: Option<String>,
    /// The next move's gold, wait and risk in one line ("Spendi 12g ·
    /// rientra in circa 2 giorni · perde 1 volta su 10").
    #[serde(default)]
    pub next_facts: Option<String>,
    /// Why this line first ([`next_why`]); with no next move in a plan
    /// that has lines, why there is none.
    #[serde(default)]
    pub next_why: Option<String>,
    /// What the player asked never to be offered ("Never this item"), with
    /// its name: out of the plan, listed to allow it again.
    #[serde(default)]
    pub excluded: Vec<TodayExcluded>,
    /// What 100 g more and an hour more would be worth today (copper),
    /// when that limit binds.
    pub gold_worth: Option<Copper>,
    pub hour_worth: Option<Copper>,
    pub shadow_gold: f64,
    pub shadow_minute: f64,
    /// `none`, `gold`, `time`, `both`.
    pub binding: String,
    /// The risk profile the plan applies, the one in Settings (`auto`,
    /// `prudent`, `balanced`, `bold`) and whether it was chosen; why they
    /// differ, when they do. The time choice and the minutes it gives.
    pub risk: String,
    pub risk_setting: String,
    pub risk_chosen: bool,
    pub risk_note: Option<String>,
    pub time_choice: String,
    /// The minutes the plan fits in: the player's measured sessions (the
    /// time choice's quarter, middle or three quarters), else the choice's
    /// stated minutes ([`DECLARED_MINUTES`]: `time_measured` false).
    pub time_limit: Option<f64>,
    #[serde(default)]
    pub time_measured: bool,
    /// "Half of today's gain rests on the price of X", when one line
    /// weighs that much.
    pub concentration: Option<String>,
    pub quantity_rule: String,
    /// The plan shown before was kept: the new one was not worth the
    /// change.
    pub kept_previous: bool,
    /// How good the data under the plan are: a word, the market, the age
    /// of the prices, the days measured, the sources
    /// ([`crate::today_detail::DataQuality`]).
    #[serde(default)]
    pub data: DataQuality,
}

/// Minutes an action takes, measured on the player's own days.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ActionMinutes {
    /// A purchase or an auction at the house, and a craft.
    pub at_house: f64,
    pub craft: f64,
}

/// The minutes of an action until the player's own are measured: the
/// addon's hand-measured ones ([`ACTION_MINUTES`]: a purchase 1.5, a post
/// 1, so 1.25 an action at the house; a craft's cast 0.05).
pub const HAND_MINUTES: ActionMinutes = ActionMinutes { at_house: 1.25, craft: 0.05 };

/// The price of a unit under which a line that sells `units` at `price`
/// brings nothing: each copper less takes its part after the cut off the
/// line's mean (the units that may not sell counted as sold, so the real
/// one is this or a little lower). `None` for a line that brings nothing
/// already, or that no price above nothing would stop.
pub(crate) fn break_even(price: Copper, mean: Copper, units: u64, net_of_cut: impl Fn(Copper) -> Copper) -> Option<Copper> {
    if price <= 0 || mean <= 0 || units == 0 {
        return None;
    }
    let kept = net_of_cut(1_000_000) as f64 / 1_000_000.0;
    let even = (price as f64 - mean as f64 / (units as f64 * kept)).ceil() as Copper;
    (kept > 0.0 && even > 0 && even < price).then_some(even)
}

/// The minutes each time choice gives until the player's sessions are
/// measured: little time, the usual, plenty. A stated estimate, said so.
pub const DECLARED_MINUTES: [(&str, f64); 3] = [("short", 20.0), ("usual", 45.0), ("long", 90.0)];

/// How a line's days to cash are read ([`cash_of`]).
#[derive(Clone, Debug, PartialEq)]
enum Cash {
    /// A batch of crafts: the production plan's wait behind the units on
    /// sale, for `per` units a craft.
    Batch { sell: SellTime, per: f64 },
    /// `per` units of `item` for each of the line's units, listed at
    /// `price`: they wait behind the units on sale at or near it, less
    /// the units the line buys off the house when `bought`, and behind the
    /// player's own.
    Units { item: ItemId, per: f64, price: Copper, bought: bool },
    /// Gear to disenchant: the units of each result a piece gives and the
    /// price it is counted at; the last of them to sell says when the
    /// gold is back.
    Results(Vec<(ItemId, f64, Copper)>),
    /// Worked out by the page the line comes from: a sale from stock (the
    /// stock advice's days), a trade (the cross-market page's).
    Days(Option<f64>, Borrowed),
    /// A batch to disenchant: its results, not its units, are sold.
    Disenchanted,
}

/// The page whose days a line shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Borrowed {
    Stock,
    Trade,
}

/// Why a kind of line has no measured minutes, whatever the player's own
/// days: what it asks that the addon does not time.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Untimed {
    /// The trip between two houses.
    Trip,
    /// The trip to a merchant.
    Merchant,
    /// Disenchanting, away from any window the addon times.
    Disenchanting,
}

impl Untimed {
    fn words(self, settings: &Settings) -> String {
        match self {
            Untimed::Trip => tr(settings, "il viaggio tra le case d'aste", "the trip between auction houses"),
            Untimed::Merchant => tr(settings, "il viaggio dal mercante", "the trip to the merchant"),
            Untimed::Disenchanting => tr(settings, "il disincanto", "the disenchanting"),
        }
    }
}

impl Engine {
    /// How long the player takes for an action at the auction house and
    /// for a craft, over the last four weeks of play, when each has ten
    /// actions at least.
    pub fn action_minutes(&self, now: Timestamp) -> Result<Option<ActionMinutes>> {
        let days = self.db().play_days(now.div_euclid(DAY) - 28)?;
        let (mut house_secs, mut house_n, mut craft_secs, mut craft_n) = (0u64, 0u32, 0u64, 0u32);
        for d in &days {
            house_secs += u64::from(d.auction);
            house_n += d.buys + d.posts + d.cancels;
            craft_secs += u64::from(d.craft);
            craft_n += d.crafts;
        }
        if house_n < MIN_TIMED || craft_n < MIN_TIMED {
            return Ok(None);
        }
        Ok(Some(ActionMinutes { at_house: house_secs as f64 / 60.0 / f64::from(house_n), craft: craft_secs as f64 / 60.0 / f64::from(craft_n) }))
    }

    /// "Skip for today" on the next move: the line with `key` is not the
    /// next move again today (UTC day); the one after it takes its place.
    pub fn skip_move(&self, key: &str, now: Timestamp) -> Result<()> {
        let mut s = self.settings()?;
        let today = format!("@{}", now.div_euclid(DAY));
        s.skipped_moves.retain(|k| k.ends_with(&today));
        let entry = format!("{key}{today}");
        if !s.skipped_moves.contains(&entry) {
            s.skipped_moves.push(entry);
        }
        self.save_settings(&s)
    }

    /// "Never this item": the item leaves Today's plan and the addon's
    /// lists; `excluded = false` allows it again.
    pub fn set_item_excluded(&self, item_id: u32, excluded: bool) -> Result<()> {
        self.decide_item(item_id, excluded, crate::analysis::wall_clock())
    }

    /// When each item was last left out or allowed again, in the app or in
    /// game: of the two, the latest choice wins.
    pub fn excluded_at(&self) -> Result<BTreeMap<u32, Timestamp>> {
        Ok(self.db().setting(EXCLUDED_AT_KEY)?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default())
    }

    /// The choices made in game (the addon's `never`) newer than the ones
    /// the app has: how many it took in.
    pub(crate) fn keep_never(&self, never: &[(u32, bool, Timestamp)], now: Timestamp) -> Result<u32> {
        let known = self.excluded_at()?;
        let mut taken = 0;
        for (item, on, at) in never {
            // (A clock ahead of this one must not win for ever.)
            let at = (*at).min(now);
            if at > known.get(item).copied().unwrap_or(0) {
                self.decide_item(*item, *on, at)?;
                taken += 1;
            }
        }
        Ok(taken)
    }

    fn decide_item(&self, item_id: u32, excluded: bool, at: Timestamp) -> Result<()> {
        let mut decided = self.excluded_at()?;
        decided.insert(item_id, at);
        // The latest choices are enough.
        while decided.len() > MAX_DECIDED {
            let Some(oldest) = decided.iter().min_by_key(|(_, at)| **at).map(|(i, _)| *i) else { break };
            decided.remove(&oldest);
        }
        self.db().set_setting(EXCLUDED_AT_KEY, &serde_json::to_string(&decided).unwrap_or_default())?;
        let mut s = self.settings()?;
        s.excluded_items.retain(|i| *i != item_id);
        if excluded && item_id > 0 {
            s.excluded_items.push(item_id);
        }
        self.save_settings(&s)
    }

    /// The minutes of play the time choice gives: the quarter, middle or
    /// three quarters of the player's sessions, over seven days of play at
    /// least. `None`: not measured.
    pub fn time_limit(&self, settings: &Settings, now: Timestamp) -> Result<Option<f64>> {
        let days = self.db().play_days(now.div_euclid(DAY) - 28)?;
        let mut sessions: Vec<f64> = Vec::new();
        let mut played = 0;
        for d in days.iter().filter(|d| d.seconds > 0) {
            played += 1;
            let n = d.sessions().max(1);
            for _ in 0..n {
                sessions.push(f64::from(d.seconds) / 60.0 / f64::from(n));
            }
        }
        if played < MIN_PLAY_DAYS || sessions.is_empty() {
            return Ok(None);
        }
        let q = match settings.time_choice.as_str() {
            "short" => 0.25,
            "long" => 0.75,
            _ => 0.5,
        };
        Ok(Some(capital_core::calibration::quantile(&mut sessions, q)))
    }

    /// Today's plan for a character of `market` (the one asked for, or the
    /// market's crafter).
    pub fn today(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<TodayPlan> {
        self.today_with(&self.settings()?, market, character_id, now, true)
    }

    /// Today's plan under `settings` (a what-if: another time choice);
    /// `shown`: the plan is the one shown, kept for the rest of the day.
    pub(crate) fn today_with(&self, settings: &Settings, market: &MarketKey, character_id: Option<&str>, now: Timestamp, shown: bool) -> Result<TodayPlan> {
        self.today_at(settings, market, character_id, now, shown, None)
    }

    /// [`Engine::today_with`] as if the character had `wealth` (the goal's
    /// ladder: what each rung holds with the gold of a later day).
    pub(crate) fn today_at(&self, settings: &Settings, market: &MarketKey, character_id: Option<&str>, now: Timestamp, shown: bool, wealth: Option<Copper>) -> Result<TodayPlan> {
        let who = self.planning_character(market, character_id)?.map(|c| c.id);
        // The plan on the player's own settings and gold is one, whoever
        // asks for it (the page, the raid week's stock, the goal): worked
        // out whole, once.
        let whole = shown || (wealth.is_none() && *settings == self.settings()?);
        let key = format!("today:{}:{who:?}:{whole}:{wealth:?}:{}", market.id(), serde_json::to_string(settings).unwrap_or_default());
        let made = self.shared(&key, now, || self.plan_today(settings, market, character_id, now, whole, wealth))?;
        if shown {
            if let Ok(j) = serde_json::to_string(&(now.div_euclid(DAY), &made.steps)) {
                self.db().set_setting_aside(&previous_key(market, who.as_deref()), &j)?;
            }
        }
        Ok(made.plan.clone())
    }

    /// [`Engine::today_at`]'s work; `whole`: with the figures only a page
    /// shows (the chance to sell within the day of every line).
    fn plan_today(&self, settings: &Settings, market: &MarketKey, character_id: Option<&str>, now: Timestamp, whole: bool, wealth: Option<Copper>) -> Result<Planned> {
        let settings = settings.clone();
        let t = |it: &str, en: &str| tr(&settings, it, en);
        let character = self.planning_character(market, character_id)?;
        let wealth = wealth.unwrap_or_else(|| character.as_ref().map(|c| c.money.max(0)).unwrap_or(0));
        let reserve = if settings.planner_reserve.is_finite() { settings.planner_reserve.clamp(0.0, 0.95) } else { 0.25 };
        let cash = (wealth as f64 * (1.0 - reserve)).floor() as Copper;
        let (chosen, risk_chosen) = settings.risk();
        let risk = crate::analysis::applied_risk(&settings);
        let risk_note = (risk != chosen).then(|| {
            t(
                "Il profilo scelto non è ancora in uso: sui prezzi salvati il piano prudente non perdeva meno nei giorni peggiori. Il piano guarda la media.",
                "The profile you chose is not in use yet: on the saved prices the prudent plan did not lose less on the worst days. The plan weighs the mean.",
            )
        });
        let bands = self.bands(market)?;
        // The player's own minutes when measured; until then the addon's
        // hand-measured ones, and the time choice's stated minutes, so the
        // plan fits the time from the first day (and says it is an
        // estimate).
        let measured = self.action_minutes(now)?;
        let measured_limit = if measured.is_some() { self.time_limit(&settings, now)? } else { None };
        let time_measured = measured_limit.is_some();
        let minutes = Some(measured.unwrap_or(HAND_MINUTES));
        let time_limit = measured_limit.or_else(|| DECLARED_MINUTES.iter().find(|(c, _)| *c == settings.time_choice).or(Some(&DECLARED_MINUTES[1])).map(|(_, m)| *m));
        let price = bands.price_ok().cloned().unwrap_or_default();
        let draws = Draws::new(SCENARIOS, capital_core::outcome::SEED, price.rho);
        let point = |v: f64| Sample::constant(SCENARIOS, v);
        // The house's prices, sales a day and units on sale: what every
        // line's days to cash are read from.
        let book = {
            let db = self.db();
            crate::analysis::book_for(&db, &settings, market)?.map(|(_, b)| b)
        };
        // The recipes, and how long their cooldowns last as the game said.
        let (recipes, read) = {
            let db = self.db();
            let recipes: HashMap<u32, capital_core::recipe::Recipe> = crate::analysis::merged_recipes(&db)?.into_iter().map(|r| (r.spell_id, r)).collect();
            (recipes, crate::terminal::cooldown_lengths(&db)?)
        };

        let mut actions: Vec<Action> = Vec::new();
        // What each action is beyond its steps.
        struct Extra {
            wanted: u64,
            limit: Option<QuantityLimit>,
            share_cap: u32,
            next_sells: Option<f64>,
            spell_id: u32,
            posts: u32,
            buys: u32,
            speed: Option<String>,
            duration: Option<u32>,
            /// A batch: how long it takes to sell, and the units a craft
            /// makes.
            sell: Option<(SellTime, f64)>,
            /// The line's kind when it is not the allocation's own: a
            /// purchase from a merchant to sell at auction (`resale`) or
            /// at auction to disenchant (`disenchant`), allotted as a
            /// bargain is; a cooldown's craft (`cooldown`), as a batch.
            label: Option<&'static str>,
            /// Why its minutes are not measured, whatever the player's.
            untimed: Option<Untimed>,
            /// How its days to cash are read.
            cash: Cash,
            /// A cooldown: its length and whether that is the table's.
            cooldown: Option<Option<(u32, bool)>>,
            outlet: Option<String>,
            /// A purchase: the most a unit may cost (the bargain's ceiling,
            /// the merchant's price), for the advice in words.
            buy_max: Option<Copper>,
            /// Units the line sells for each of its units (a craft's
            /// units a craft; 1 otherwise).
            per: f64,
            /// Why its figure is the player's own, in place of the
            /// account's tuning ([`crate::learn`]), when it is.
            personal: Option<String>,
            /// A bargain at auction: the hours since the prices it was
            /// found at, and the chance it is still there.
            still: Option<(f64, f64)>,
        }
        let mut extra: Vec<Extra> = Vec::new();
        // Minutes of `n` actions at the auction house (0 until measured).
        let at = |n: f64| minutes.map_or(0.0, |m| n * m.at_house);
        // Where the sales a day come from, as the batches say it.
        let origin = self.sales_origin(market, now)?;
        let source = crate::analysis::origin_words(&settings, &origin);
        // How old the prices behind every figure are.
        let prices_age = self.db().latest_snapshot_info(market)?.map(|i| (now - i.taken_at).max(0));
        // The player's own units to sell (bags, bank, mail, on auction): a
        // listing waits behind them too, as a batch does in the plan.
        let own: BTreeMap<ItemId, u64> = character
            .as_ref()
            .map(|c| {
                use capital_core::character::Location;
                c.stock(&[Location::Bags, Location::Bank, Location::Mail, Location::Auctions])
            })
            .unwrap_or_default();
        let mut left_out_extra: Vec<TodayLeftOut> = Vec::new();

        // The planning character's profession cooldowns.
        let cooldowns: Vec<crate::terminal::CooldownView> = match &character {
            Some(c) => self.cooldowns(market, now)?.into_iter().filter(|v| v.character_id == c.id).collect(),
            None => Vec::new(),
        };

        // 1. The crafts: the production plan, with everything the
        // character owns or has on its way. A recipe on a cooldown that is
        // ready is a `cooldown` line of its own (one craft, the plan's);
        // of the ones that share it the plan makes the best, the others wait.
        let plan = self.addon_plan_at(market, character.as_ref().map(|c| c.id.as_str()), now).ok();
        let mut makes: HashMap<u32, (u32, Vec<capital_core::planner::MakeFirst>)> = HashMap::new();
        let mut slow = Vec::new();
        let mut behind = Vec::new();
        // Essences bought as the other one of their tier, in words, by
        // craft; and what each batch has made first.
        let mut essence_notes: HashMap<u32, String> = HashMap::new();
        if let Some(p) = &plan {
            makes = p.crafts.iter().filter(|c| !c.makes.is_empty()).map(|c| (c.spell_id, (c.crafts, c.makes.clone()))).collect();
            for (s, words) in p.shopping.iter().zip(self.plan_buy_words(p)?) {
                let Some(words) = words else { continue };
                for (spell, _) in &s.for_crafts {
                    essence_notes.entry(*spell).and_modify(|n| n.push_str(&format!("; {words}"))).or_insert_with(|| words.clone());
                }
            }
        }
        // The player's own price of a batch's product, where it took ψ's
        // place in the plan (its reason beside the line's).
        let tuning = self.tuning(now)?;
        let own_cases = match &plan {
            Some(p) if tuning.personal_price.beats && !tuning.personal_price.reverted => self.learned_cases(p.character_id.as_deref(), now)?,
            _ => Vec::new(),
        };
        if let Some(p) = &plan {
            slow = p.slow.clone();
            behind = p.behind.clone();
            let ranged = p.outcome.as_ref().is_some_and(|o| o.evidence.ranged());
            let cases = p.outcome.as_ref().map_or(0, |o| o.cases);
            let cooldown_of = |spell: u32| recipes.get(&spell).filter(|r| r.has_cooldown()).map(|r| {
                (r, crate::terminal::cooldown_length(r, &read))
            });
            for s in &p.shared {
                left_out_extra.push(TodayLeftOut {
                    kind: "cooldown".into(),
                    item_id: s.product_id,
                    name: s.product_name.clone(),
                    why_code: "cooldown".into(),
                    why: trf(&settings, "Condivide il cooldown con {name}: uno al giorno.", "It shares its cooldown with {name}: one a day.", &[("name", &s.with)]),
                });
            }
            for c in &p.crafts {
                let cd = cooldown_of(c.spell_id);
                let n = c.crafts.max(1) as usize;
                let sample = if c.sample.len() == SCENARIOS { Sample(c.sample.clone()) } else { point(c.expected_profit as f64) };
                let reagents = p.shopping.iter().filter(|s| s.used_for.first() == Some(&c.name)).count() as f64;
                let lot_minutes = minutes.map_or(0.0, |m| m.craft * c.crafts as f64) + at(reagents + 1.0);
                let step = Step { gold: c.cash / n as Copper, minutes: lot_minutes / n as f64, value: Sample(sample.0.iter().map(|v| v / n as f64).collect()) };
                actions.push(Action {
                    kind: ActionKind::Craft,
                    item_id: c.product_id,
                    key: format!("{}:{}", if cd.is_some() { "cooldown" } else { "craft" }, c.spell_id),
                    name: c.product_name.clone(),
                    steps: vec![step; n],
                    evidence: if ranged { Evidence::Market } else { Evidence::FirstEstimate },
                    cases,
                });
                let per_craft = c.units / f64::from(c.crafts.max(1));
                // The production plan's days, by the same function.
                let cash = match (c.outlet, c.sell_time) {
                    (capital_core::crafting::Outlet::Disenchant, _) => Cash::Disenchanted,
                    (_, Some(sell)) => Cash::Batch { sell, per: per_craft },
                    // (Every listed batch has one: unknown otherwise.)
                    (_, None) => Cash::Days(None, Borrowed::Stock),
                };
                extra.push(Extra {
                    wanted: u64::from(c.crafts),
                    limit: c.limit,
                    share_cap: c.share_cap,
                    next_sells: c.next_sells,
                    spell_id: c.spell_id,
                    posts: 1,
                    buys: reagents as u32,
                    speed: None,
                    duration: None,
                    sell: c.sell_time.map(|t| (t, per_craft)),
                    label: cd.is_some().then_some("cooldown"),
                    untimed: None,
                    cash,
                    cooldown: cd.map(|(_, length)| length),
                    outlet: Some(c.outlet.as_str().to_string()),
                    buy_max: None,
                    per: per_craft,
                    personal: crate::learn::plan_price_rate(
                        &tuning.personal_price,
                        &own_cases,
                        c.product_id,
                        c.expected_profit,
                        (c.units * book.as_ref().and_then(|b| b.sell_price(c.product_id)).unwrap_or(0) as f64).round() as Copper,
                        now,
                        &settings.language,
                    )
                    .filter(|_| c.paper.is_some())
                    .map(|r| r.text),
                    still: None,
                });
            }
        }
        // The cooldowns not ready yet that a craft would pay: when.
        for v in cooldowns.iter().filter(|v| !v.ready && v.profit.is_some_and(|p| p > 0)) {
            let Some(at) = v.ready_at.filter(|a| *a > now) else { continue };
            left_out_extra.push(TodayLeftOut {
                kind: "cooldown".into(),
                item_id: recipes.get(&v.spell_id).map_or(0, |r| r.product_id),
                name: v.name.clone(),
                why_code: "cooldown".into(),
                why: ready_in(&settings, at - now),
            });
        }
        // 2. The bargains of the house, unit by unit. (Those that count on
        // the days ahead: whether on a price coming back.)
        let mut ahead_of: HashMap<String, bool> = HashMap::new();
        if let Ok(tv) = self.trading_for(market, Some(wealth.max(1)), character.as_ref(), now) {
            // Bargains go: one found at prices of some hours ago counts for
            // the chance it is still there.
            let hours = tv.priced_at.map_or(0.0, |t| (now - t).max(0) as f64 / 3_600.0);
            let often: HashMap<ItemId, u8> = tv.spots.iter().map(|s| (s.item_id, s.days)).collect();
            let still = |id: ItemId| capital_core::trading::still_there(hours, often.get(&id).copied().unwrap_or(0));
            if let Some(book) = &book {
                for f in tv.flips.iter().filter(|f| f.quantity > 0).take(MAX_FLIPS) {
                    if f.ahead {
                        ahead_of.insert(format!("flip:{}", f.item_id), f.comeback);
                    }
                    let (o, s) = capital_core::outcome::flip_outcome(book, &price, f, &draws);
                    let q = f.quantity as usize;
                    let sample = s.unwrap_or_else(|| point(f.total_profit as f64));
                    let there = still(f.item_id);
                    let step = Step { gold: f.total_cost / q as Copper, minutes: at(2.0) / q as f64, value: Sample(sample.0.iter().map(|v| v * there / q as f64).collect()) };
                    actions.push(Action { kind: ActionKind::Flip, item_id: f.item_id, key: format!("flip:{}", f.item_id), name: f.name.clone(), steps: vec![step; q], evidence: o.evidence, cases: o.cases });
                    let cash = Cash::Units { item: f.item_id, per: 1.0, price: f.sell_unit, bought: true };
                    let buy_max = Some(if f.max_buy > 0 { f.max_buy } else { f.buy_unit });
                    extra.push(Extra { wanted: f.quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts: 1, buys: 1, speed: None, duration: None, sell: None, label: None, untimed: None, cash, cooldown: None, outlet: None, buy_max, per: 1.0, personal: None, still: Some((hours, there)) });
                }
                // Goods from a merchant of the character's side, sold at
                // auction: unit by unit as a bargain, the sale drawn the
                // same way, at the price the character saw itself when it
                // saw that merchant.
                let side = character.as_ref().map(|c| c.faction.clone());
                let of_side = |r: &&capital_core::merchant::MerchantResale| match (&side, r.faction.as_deref()) {
                    (Some(want), Some(seen)) if !seen.is_empty() => seen.eq_ignore_ascii_case(want),
                    _ => true,
                };
                let own = match &character {
                    Some(c) => self.db().merchant_offers_of(&c.id)?,
                    None => Vec::new(),
                };
                let least = capital_core::trading::FlipParams::default().min_profit_per_unit;
                let resales: Vec<capital_core::merchant::MerchantResale> = tv
                    .merchant_resales
                    .iter()
                    .filter(of_side)
                    .filter_map(|r| match own.iter().find(|o| o.npc_id == r.npc_id && o.item_id == r.item_id) {
                        Some(o) => capital_core::merchant::priced_for(r, o, wealth.max(1), least),
                        None => Some(r.clone()),
                    })
                    .filter(|r| r.quantity > 0)
                    .take(MAX_FLIPS)
                    .collect();
                for r in &resales {
                    let (o, s) = capital_core::outcome::flip_outcome(book, &price, &resale_as_flip(r), &draws);
                    let q = r.quantity as usize;
                    let sample = s.unwrap_or_else(|| point(r.profit as f64));
                    let step = Step { gold: r.cost / q as Copper, minutes: at(2.0) / q as f64, value: Sample(sample.0.iter().map(|v| v / q as f64).collect()) };
                    actions.push(Action { kind: ActionKind::Flip, item_id: r.item_id, key: format!("resale:{}:{}", r.item_id, r.npc_id), name: r.name.clone(), steps: vec![step; q], evidence: o.evidence, cases: o.cases });
                    let cash = Cash::Units { item: r.item_id, per: 1.0, price: r.sell_unit, bought: false };
                    extra.push(Extra { wanted: r.quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts: 1, buys: 1, speed: None, duration: None, sell: None, label: Some("resale"), untimed: Some(Untimed::Merchant), cash, cooldown: None, outlet: None, buy_max: Some(r.buy_unit), per: 1.0, personal: None, still: None });
                }
                // Gear to disenchant, for a character whose Enchanting can.
                let skill = character.as_ref().and_then(crate::analysis::enchanting_skill);
                // The plan's crafts to disenchant make dust and essences
                // too: the deals share what is left of their sales.
                let crafted: Vec<(ItemId, f64)> = plan
                    .as_ref()
                    .map(|p| p.crafts.iter().filter(|c| c.outlet == capital_core::crafting::Outlet::Disenchant).map(|c| (c.product_id, c.units)).collect())
                    .unwrap_or_default();
                let used = capital_core::disenchant::planned_results(book, crafted);
                let deals: Vec<capital_core::disenchant::DisenchantDeal> = tv.disenchant_deals.iter().filter(|d| d.quantity > 0 && skill.is_some_and(|s| s >= d.skill)).take(MAX_FLIPS).cloned().collect();
                let deals = capital_core::disenchant::share_results(deals, &used, |id| book.sold_per_day(id), crate::analysis::deal_share(&settings));
                for d in deals.iter() {
                    let (o, s) = disenchant_outcome(book, &price, d, &draws);
                    let q = d.quantity as usize;
                    let sample = s.unwrap_or_else(|| point(d.profit as f64));
                    let there = capital_core::trading::still_there_of_all(hours);
                    let posts = d.results.len().max(1) as u32;
                    let step = Step { gold: d.cost / q as Copper, minutes: at(1.0 + f64::from(posts)) / q as f64, value: Sample(sample.0.iter().map(|v| v * there / q as f64).collect()) };
                    actions.push(Action { kind: ActionKind::Flip, item_id: d.item_id, key: format!("disenchant:{}", d.item_id), name: d.name.clone(), steps: vec![step; q], evidence: o.evidence, cases: o.cases });
                    let cash = Cash::Results(d.results.iter().map(|r| (r.item_id, r.units, r.unit)).collect());
                    extra.push(Extra { wanted: d.quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts, buys: 1, speed: None, duration: None, sell: None, label: Some("disenchant"), untimed: Some(Untimed::Disenchanting), cash, cooldown: None, outlet: None, buy_max: Some(d.max_unit), per: 1.0, personal: None, still: Some((hours, there)) });
                }
            }
        }
        // 3. The trades between houses, as the cross-market page sizes them.
        for (o, outcome, sample) in self.carries_for(market, character.as_ref().map(|c| c.id.as_str()), now).unwrap_or_default() {
            if outcome.evidence == Evidence::NotMeasured {
                // A destination whose sales are a scaled estimate stays on
                // its page: it is no part of the day's number.
                continue;
            }
            let step = Step { gold: o.capital, minutes: at(2.0), value: sample.unwrap_or_else(|| point(o.net_profit as f64)) };
            actions.push(Action { kind: ActionKind::Carry, item_id: o.item_id, key: format!("carry:{}:{}:{}", o.item_id, o.buy.as_str(), o.sell.as_str()), name: o.name.clone(), steps: vec![step], evidence: outcome.evidence, cases: outcome.cases });
            // The cross-market page's days, at the house it is sold at.
            let cash = Cash::Days(Some(o.days_to_sell), Borrowed::Trade);
            let buy_max = Some(if o.max_buy > 0 { o.max_buy } else { o.buy_unit });
            extra.push(Extra { wanted: o.quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts: 1, buys: 1, speed: None, duration: None, sell: None, label: None, untimed: Some(Untimed::Trip), cash, cooldown: None, outlet: None, buy_max, per: 1.0, personal: None, still: None });
        }
        // 4. The sales from stock: what each adds over a merchant's price.
        // The units the plan's crafts take from stock are the crafts': they
        // are not sold as well.
        let stock = self.stock_advice_except(market, now, &crate::stock::PlanUse::of(plan.as_ref())).unwrap_or_default();
        // (Essences sold converted first: how, by item.)
        let sell_notes: HashMap<u32, String> = stock.iter().filter(|a| a.action == "sell").filter_map(|a| a.convert_text.clone().map(|t| (a.item_id, t))).collect();
        // (And who else holds them, when a character is chosen.)
        let held_else: HashMap<u32, HeldBy> = character.iter().flat_map(|c| stock.iter().filter(|a| a.action == "sell").filter_map(|a| Some((a.item_id, held_by(&a.holders, &c.name)?)))).collect();
        if let Some(book) = &book {
            for a in stock.iter().filter(|a| a.action == "sell") {
                // (The units the crafts take are left out of the advice.)
                let quantity = a.quantity;
                if quantity == 0 {
                    continue;
                }
                let share = quantity as f64 / a.quantity.max(1) as f64;
                let vendor = a.vendor_value.unwrap_or(0) as f64 * share;
                let (o, s) = capital_core::outcome::sale_outcome(book, &price, a.item_id, quantity, &draws);
                let sample = s.unwrap_or_else(|| point(a.sell_net.unwrap_or(0) as f64 * share));
                let step = Step { gold: 0, minutes: at(1.0), value: Sample(sample.0.iter().map(|v| v - vendor).collect()) };
                actions.push(Action { kind: ActionKind::Sell, item_id: a.item_id, key: format!("sell:{}", a.item_id), name: a.name.clone(), steps: vec![step], evidence: o.evidence, cases: o.cases });
                // The stock advice's own days.
                let cash = Cash::Days(a.days_to_sell, Borrowed::Stock);
                extra.push(Extra { wanted: quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts: 1, buys: 0, speed: a.speed.clone(), duration: a.duration, sell: None, label: None, untimed: None, cash, cooldown: None, outlet: None, buy_max: None, per: 1.0, personal: a.personal.clone(), still: None });
            }
        }

        // The plan shown before today, kept unless the new one is worth
        // the change.
        let prev_key = previous_key(market, character.as_ref().map(|c| c.id.as_str()));
        let day = now.div_euclid(DAY);
        let previous: Option<Vec<(String, usize)>> = self
            .db()
            .setting(&prev_key)?
            .and_then(|j| serde_json::from_str::<(i64, Vec<(String, usize)>)>(&j).ok())
            .filter(|(d, _)| *d == day)
            .map(|(_, l)| l);
        // What the player asked never to be offered leaves the plan.
        let excluded: Vec<TodayExcluded> = settings
            .excluded_items
            .iter()
            .map(|id| TodayExcluded { item_id: *id, name: book.as_ref().map(|b| b.name(*id)).unwrap_or_else(|| format!("#{id}")) })
            .collect();
        if !settings.excluded_items.is_empty() {
            let (kept_actions, kept_extra): (Vec<Action>, Vec<Extra>) =
                actions.into_iter().zip(extra).filter(|(act, _)| !settings.excluded_items.contains(&act.item_id)).unzip();
            actions = kept_actions;
            extra = kept_extra;
        }
        let limits = Limits { cash, minutes: time_limit, wealth };
        let mut a = allocate(&actions, &limits, risk, previous.as_deref());
        // Time is what the plan runs into: a line whose minutes are not
        // measured cannot be weighed in gold a minute, it is left out. Not
        // while the time itself is only the choice's estimate: such lines
        // stay, as they did before any time was counted.
        let mut untimed_out: Vec<usize> = Vec::new();
        if time_measured && matches!(a.binding, Binding::Time | Binding::Both) && extra.iter().any(|x| x.untimed.is_some()) {
            let keep: Vec<usize> = (0..actions.len()).filter(|i| extra[*i].untimed.is_none()).collect();
            let sub: Vec<Action> = keep.iter().map(|i| actions[*i].clone()).collect();
            a = remap(allocate(&sub, &limits, risk, previous.as_deref()), &keep);
            untimed_out = (0..actions.len()).filter(|i| extra[*i].untimed.is_some()).collect();
        }
        let steps: Vec<(String, usize)> = a.lines.iter().map(|l| (actions[l.action].key.clone(), l.steps)).collect();

        let mut outcome = a.outcome(&actions);
        // The player's own results behind the range of the crafts.
        if outcome.evidence.ranged() && a.lines.iter().any(|l| actions[l.action].kind == ActionKind::Craft) {
            outcome.own = self.tuning(now)?.own_evidence();
        }
        let only_today: HashSet<u32> = plan.iter().flat_map(|p| &p.crafts).filter(|c| c.only_today).map(|c| c.spell_id).collect();
        let total_mean = outcome.mean as f64;
        // How the last advice of each kind and item went.
        let last_times = self.last_times(&market.id(), &settings.language, now)?;
        let tries = crate::own_auctions::expired_tries(&self.db(), now)?;
        let mut lines = Vec::new();
        // Each line's word of trust, for its explanation once the next
        // move is known.
        let mut trusts: Vec<Reliability> = Vec::new();
        let (mut buys, mut crafts, mut posts) = (0u32, 0u32, 0u32);
        // The minutes of the lines that have them, and whether all do.
        let (mut timed_minutes, mut all_timed) = (0.0f64, true);
        for l in &a.lines {
            let act = &actions[l.action];
            let x = &extra[l.action];
            let quantity = match act.kind {
                ActionKind::Craft | ActionKind::Flip => l.steps as u64,
                _ => x.wanted,
            };
            let line_outcome = l.sample.outcome(act.evidence, act.cases);
            if act.kind == ActionKind::Craft {
                crafts += quantity as u32;
            }
            buys += x.buys;
            posts += x.posts;
            let stop = if l.steps < act.steps.len() { l.stop } else { Stop::Whole };
            // A cooldown's craft: what the line adds (its median, else its
            // mean) over the cooldown's length.
            let per_craft = line_outcome.p50.unwrap_or(line_outcome.mean) / quantity.max(1) as Copper;
            let per_day = x.cooldown.and_then(|length| length.map(|(secs, _)| crate::terminal::per_day(per_craft, secs)));
            let mut why_text = match (x.label, stop) {
                (Some("cooldown"), _) => cooldown_why(&settings, x.cooldown.flatten(), per_day),
                (Some(label), Stop::Whole) => deal_why(&settings, label, &line_outcome),
                _ => why(&settings, act.kind, stop, x.limit, quantity, x.wanted, x.share_cap, x.next_sells, x.sell.as_ref().map(|s| &s.0), &line_outcome, x.speed.as_deref(), x.duration),
            };
            // The player's own figure in place of the tuning: its reason.
            let own_text = x.personal.as_deref().filter(|r| !r.is_empty()).map(|r| own_reason("", r));
            if let Some(reason) = x.personal.as_deref().filter(|r| !r.is_empty()) {
                why_text = own_reason(&why_text, reason);
            }
            let held_text = held_else.get(&act.item_id).filter(|_| act.kind == ActionKind::Sell).map(|h| {
                if h.all {
                    trf(&settings, "Ce li ha {who}: entra con quel personaggio.", "{who} has them: log in with that character.", &[("who", &h.who)])
                } else {
                    trf(&settings, "{n} li ha {who}.", "{who} has {n} of them.", &[("n", &h.units), ("who", &h.who)])
                }
            });
            if let Some(whose) = &held_text {
                why_text = format!("{whose} {why_text}");
            }
            // A bargain of some hours ago: how often one is still there.
            if let Some((hours, there)) = x.still.filter(|(h, _)| *h >= 1.0) {
                why_text = format!("{why_text} {}", still_why(&settings, hours, there)).trim().to_string();
            }
            // The player's measured minutes; until then the addon's own,
            // said an estimate (`minutes_why` beside them).
            let (line_minutes, minutes_why) = match (minutes, x.untimed) {
                (Some(_), None) if measured.is_some() => (Some(l.minutes), None),
                (Some(_), None) => (Some(l.minutes), Some(trf(&settings, "stima: i minuti dell'addon finché non misura i tuoi ({min_timed} azioni di ogni tipo)", "estimate: the addon's minutes until yours are measured ({min_timed} actions of each kind)", &[("min_timed", &MIN_TIMED)]))),
                (_, Some(u)) => (None, Some(trf(&settings, "non misurato: {u}", "not measured: {u}", &[("u", &u.words(&settings))]))),
                (None, None) => (None, Some(trf(&settings, "non misurato: servono {min_timed} azioni di ogni tipo", "not measured: {min_timed} actions of each kind first", &[("min_timed", &MIN_TIMED)]))),
            };
            match line_minutes {
                Some(m) => timed_minutes += m,
                None => all_timed = false,
            }
            let (sell_days, sell_text) = match cash_of(&settings, book.as_deref(), &own, &source, &x.cash, quantity) {
                // (Sold once the price is back, however fast the item sells.)
                (Some(d), _) if ahead_of.get(&act.key) == Some(&true) && d < capital_core::pricing::COMEBACK_DAYS => {
                    (Some(capital_core::pricing::COMEBACK_DAYS), t("Incasso in ~3 giorni: il tempo che il prezzo risalga.", "Cash back in ~3 days: the time the price takes to come back."))
                }
                cash => cash,
            };
            let kind_label: &str = x.label.unwrap_or(act.kind.as_str());
            // (Goods to sell are posted at the price held, while it is.)
            let expired = character.as_ref().and_then(|c| tries.get(&(c.id.clone(), market.id(), act.item_id))).copied().unwrap_or(0);
            let held = book.as_ref().filter(|_| kind_label == "sell").and_then(|b| b.held_price(act.item_id, expired));
            let sale = sale_of(book.as_deref(), &x.cash, act.item_id, quantity, held);
            let doubt: Vec<String> = book
                .as_ref()
                .map(|b| capital_core::doubt::signs(b, kind_label, act.item_id, quantity, l.gold, line_outcome.mean))
                .unwrap_or_default()
                .into_iter()
                // Selling what one has while its price stands high is no doubt.
                .filter(|sign| !(kind_label == "sell" && *sign == capital_core::doubt::SPIKE))
                .chain((act.kind == ActionKind::Craft && only_today.contains(&x.spell_id)).then_some(capital_core::doubt::ONLY_TODAY))
                .map(String::from)
                .collect();
            let doubt_text = doubt_words(&settings, &doubt);
            let sell_days = sell_days.filter(|d| d.is_finite());
            // What the line sells at this house, and how many: a craft its
            // units, anything else its own; or why it is not sold here.
            let sold_here: std::result::Result<(ItemId, u64), String> = if kind_label == "carry" {
                Err(t("si vende nell'altra casa d'aste: vedi Mercato › Tra mercati", "sold at the other auction house: see Market › Cross-market"))
            } else if kind_label == "disenchant" || x.outlet.as_deref() == Some("disenchant") {
                Err(t("si vendono polveri ed essenze, non l'oggetto", "the dust and essences are sold, not the item"))
            } else {
                Ok((act.item_id, (quantity as f64 * x.per).ceil().max(1.0) as u64))
            };
            let no_book = || t("mancano i prezzi di questa casa", "this house's prices are missing");
            let (sold_per_day, sold_per_day_why) = match (&sold_here, book.as_ref()) {
                (Err(why), _) => (None, Some(why.clone())),
                (Ok(_), None) => (None, Some(no_book())),
                (Ok((item, _)), Some(b)) => match b.sold_per_day(*item) {
                    Some(v) => (Some(v), None),
                    None => (None, Some(t("nessuna fonte dice le sue vendite al giorno in questa casa", "no source tells its sales a day at this house"))),
                },
            };
            let (on_sale, on_sale_why) = match (&sold_here, book.as_ref()) {
                (Err(why), _) => (None, Some(why.clone())),
                (Ok(_), None) => (None, Some(no_book())),
                // Not in the latest prices: nobody lists it now.
                (Ok((item, _)), Some(b)) => (Some(b.quote(*item).map_or(0, |q| q.quantity)), None),
            };
            // The chance a day's listing sells the units out: the stock
            // advice's, worked out for the whole plan only (it reads the
            // house's auctions and the player's own).
            let (sell_24h, sell_24h_why) = match (&sold_here, book.as_ref()) {
                (Err(why), _) => (None, Some(why.clone())),
                (Ok(_), None) => (None, Some(no_book())),
                (Ok(_), Some(_)) if !whole => (None, Some(t("non calcolata", "not worked out"))),
                (Ok((item, units)), Some(b)) => {
                    let price = held.or_else(|| b.sell_price(*item)).or_else(|| b.quote(*item).map(|q| q.market_value)).unwrap_or(0);
                    let vendor = b.item(*item).and_then(|i| i.vendor_sell).unwrap_or(0);
                    match self.sell_advice(market, b, *item, *units, held, b.fees.net_of_cut(price) - vendor, now) {
                        Ok(Some(a)) if a.p24.is_finite() => (Some(a.p24.clamp(0.0, 1.0)), None),
                        Ok(_) => (None, Some(t("nessuno visto comprarlo in questa casa", "nobody seen buying it at this house"))),
                        Err(_) => (None, Some(t("non calcolabile adesso", "cannot be worked out now"))),
                    }
                }
            };
            // The price its units are counted at, and where it stops paying.
            let sell_at = match (&x.cash, &sold_here, book.as_ref()) {
                (Cash::Units { price, .. }, Ok(_), _) => Some(*price),
                (Cash::Batch { .. }, Ok((item, _)), Some(b)) => b.craft_sale_price(*item),
                (_, Ok((item, _)), Some(b)) if kind_label == "sell" => held.or_else(|| b.sell_price(*item)),
                _ => None,
            };
            let even = match (&sold_here, sell_at) {
                (Ok((_, units)), Some(price)) => break_even(price, line_outcome.mean, *units, |c| settings.fees_for(market.house).net_of_cut(c)),
                _ => None,
            };
            let value = line_outcome.p50.unwrap_or(line_outcome.mean);
            let (roi, roi_why) = if l.gold > 0 {
                (Some(value as f64 / l.gold as f64), None)
            } else if kind_label == "sell" {
                (None, Some(t("merce già tua: nessun oro impegnato", "goods already yours: no gold tied up")))
            } else {
                (None, Some(t("nessun oro impegnato: i materiali li hai già", "no gold tied up: you already have the materials")))
            };
            let (trust, reasons) = crate::today_detail::aged(reliability(&line_outcome, &doubt, sell_days), prices_age);
            let reliability_text = reliability_words(&settings, &line_outcome, doubt_text.as_deref(), &reasons);
            trusts.push(trust);
            lines.push(TodayLine {
                kind: x.label.unwrap_or(act.kind.as_str()).into(),
                key: act.key.clone(),
                item_id: act.item_id,
                spell_id: x.spell_id,
                name: act.name.clone(),
                quantity,
                wanted: x.wanted,
                gold: l.gold,
                minutes: line_minutes,
                minutes_why,
                why: why_text,
                evidence_text: evidence_text(&settings, &line_outcome, bands.at.is_some()),
                outcome: line_outcome,
                stop: stop.as_str().into(),
                limit: x.limit.map(|q| q.as_str().into()),
                share_cap: x.share_cap,
                next_sells: x.next_sells,
                sell_when: match sell_days {
                    Some(d) => crate::analysis::sell_when(&settings, d),
                    None => t("sconosciuto", "unknown"),
                },
                sell_days,
                sell_text: Some(sell_text),
                sale,
                duration: x.duration,
                speed: x.speed.clone(),
                per_day,
                cooldown_secs: x.cooldown.flatten().map(|l| l.0),
                cooldown_estimated: x.cooldown.flatten().is_some_and(|l| l.1),
                outlet: x.outlet.clone(),
                held_by: held_else.get(&act.item_id).filter(|h| act.kind == ActionKind::Sell && h.all).map(|h| h.who.clone()),
                held_text,
                own_text,
                ahead_text: ahead_of.get(&act.key).map(|back| crate::why::ahead_words(&settings, *back)),
                doubt,
                doubt_text,
                last_time: last_times.get(&(advice_kind(kind_label).to_string(), act.item_id)).cloned(),
                essence_note: if act.kind == ActionKind::Sell {
                    sell_notes.get(&act.item_id).cloned()
                } else {
                    // What to make first, then what to buy another way.
                    let first = makes.get(&x.spell_id).and_then(|(whole, m)| crate::analysis::make_words(&settings, m.iter().map(|m| (m.for_part(quantity, *whole), m.item_name.clone()))));
                    let words: Vec<String> = first.into_iter().chain(essence_notes.get(&x.spell_id).filter(|_| x.spell_id != 0).cloned()).collect();
                    (!words.is_empty()).then(|| words.join("; "))
                },
                advice: advice_words(&settings, kind_label, quantity, l.gold, x.buy_max),
                buy_max: x.buy_max,
                roi,
                roi_why,
                sold_per_day,
                sold_per_day_why,
                on_sale,
                on_sale_why,
                sell_24h,
                sell_24h_why,
                sell_at,
                even,
                reliability: trust.as_str().into(),
                reliability_text,
                explain: LineExplain::default(),
            });
        }
        let mut left_out: Vec<TodayLeftOut> = a
            .left_out
            .iter()
            .map(|(i, stop)| {
                let act = &actions[*i];
                let share = act.steps.first().map_or(0.0, |s| s.gold as f64 / wealth.max(1) as f64);
                TodayLeftOut { kind: extra[*i].label.unwrap_or(act.kind.as_str()).into(), item_id: act.item_id, name: act.name.clone(), why_code: stop.as_str().into(), why: left_out_why(&settings, *stop, share) }
            })
            .collect();
        for i in untimed_out {
            let (act, u) = (&actions[i], extra[i].untimed.unwrap_or(Untimed::Trip));
            left_out.push(TodayLeftOut {
                kind: extra[i].label.unwrap_or(act.kind.as_str()).into(),
                item_id: act.item_id,
                name: act.name.clone(),
                why_code: "untimed".into(),
                why: trf(&settings, "Minuti non misurati ({u}): con il tempo che stringe non si confronta in oro all'ora.", "Minutes not measured ({u}): with time short it cannot be weighed in gold an hour.", &[("u", &u.words(&settings))]),
            });
        }
        left_out.extend(left_out_extra);
        for name in behind {
            left_out.push(TodayLeftOut {
                kind: "craft".into(),
                item_id: 0,
                name,
                why_code: "behind".into(),
                why: {
                    let wait = crate::analysis::wait_words(&settings);
                    trf(&settings, "Aspetterebbe {wait} dietro quelli già in vendita.", "It would wait {wait} behind the units already on sale.", &[("wait", &wait)])
                },
            });
        }
        for name in slow {
            left_out.push(TodayLeftOut {
                kind: "craft".into(),
                item_id: 0,
                name,
                why_code: "slow".into(),
                why: t("Non si vende nelle aste che fai: resterebbe in banca.", "It does not sell within the listings you make: it would stay in the bank."),
            });
        }
        // One line weighing half the day's gain or more.
        let concentration = lines
            .iter()
            .filter(|l| total_mean > 0.0 && l.outcome.mean as f64 >= 0.5 * total_mean)
            .max_by_key(|l| l.outcome.mean)
            .map(|l| trf(&settings, "Metà del guadagno di oggi dipende dal prezzo di {name}.", "Half of today's gain rests on the price of {name}.", &[("name", &l.name)]));
        // The plan's minutes are its lines'; gold an hour only when every
        // line's minutes are measured.
        let plan_minutes = minutes.map(|_| timed_minutes);
        let per_hour = match (plan_minutes, outcome.p50) {
            (Some(m), Some(mid)) if m > 0.0 && all_timed && measured.is_some() => Some((mid as f64 * 60.0 / m).round() as Copper),
            _ => None,
        };
        let skipped: Vec<String> = {
            let today = format!("@{}", now.div_euclid(DAY));
            settings.skipped_moves.iter().filter_map(|k| k.strip_suffix(&today).map(str::to_string)).collect()
        };
        let next = next_line_skipping(&lines, &skipped);
        let next_text = next.map(|i| move_words(&settings, &lines[i]));
        let next_facts = next.map(|i| move_facts(&settings, &lines[i]));
        let next_why = next_why(&settings, &lines, next, &skipped);
        let next_why = match next {
            Some(i) => crate::today_detail::aged_why(&settings, next_why, prices_age, lines[i].gold > 0),
            None => next_why,
        };
        // How good the data are, and the panel behind every line.
        let sold_items: Vec<ItemId> = lines.iter().filter(|l| l.sold_per_day.is_some()).map(|l| l.item_id).collect();
        let data = self.data_quality(&settings, market, character.as_ref(), &origin, book.as_deref(), &sold_items, now)?;
        // (A bargain says how the ones like it turned out.)
        let scorecard = if lines.iter().any(|l| l.kind == "flip") { self.scorecard()? } else { None };
        // (Where the prices of what it sells here stand, and what moved.)
        let mut moves: HashMap<ItemId, crate::why::MoveView> = HashMap::new();
        if let Some(b) = &book {
            let db = self.db();
            if let Some(at) = db.latest_snapshot_info(market)?.map(|i| i.taken_at) {
                let kinds = crate::why::kinds(b);
                for l in lines.iter().filter(|l| l.sell_at.is_some()) {
                    if let Some(m) = crate::why::move_of(&db, market, b, at, l.item_id)? {
                        moves.insert(l.item_id, crate::why::view(&settings, b, &m, l.item_id, &kinds));
                    }
                }
            }
        }
        for (i, l) in lines.iter_mut().enumerate() {
            let proof = scorecard.as_ref().filter(|_| l.kind == "flip" && l.ahead_text.is_none()).and_then(|c| c.like(market, l.sold_per_day, now)).map(|s| crate::proof::words(&settings, &s, true));
            let moved = moves.get(&l.item_id).filter(|_| l.sell_at.is_some());
            // (Who takes what it makes or buys to sell here.)
            let quest = matches!(l.kind.as_str(), "craft" | "cooldown" | "flip").then(|| crate::quests::words(&settings, l.item_id, market.house)).flatten().filter(|_| l.sell_at.is_some());
            l.explain = explain_line(&settings, l, next == Some(i), trusts[i], &data, proof.as_deref(), moved, quest.as_deref());
        }
        let headline = headline(&settings, &outcome, lines.len());
        let evidence_text = if lines.is_empty() {
            let prices = self.db().latest_snapshot_info(market)?.is_some_and(|i| i.quote_count > 0);
            empty_text(&settings, prices, character.is_some(), !excluded.is_empty())
        } else {
            evidence_text(&settings, &outcome, bands.at.is_some())
        };
        let counts_text = counts_text(&settings, buys, crafts, posts);
        let gold_worth = matches!(a.binding, Binding::Gold | Binding::Both).then(|| (a.shadow_gold * 1_000_000.0).round() as Copper);
        let hour_worth = matches!(a.binding, Binding::Time | Binding::Both).then(|| (a.shadow_minute * 60.0).round() as Copper);
        let plan = TodayPlan {
            market: market.id(),
            character: character.as_ref().map(|c| c.name.clone()),
            headline,
            evidence_text,
            per_hour,
            minutes: plan_minutes,
            minutes_measured: measured.is_some(),
            time_measured,
            buys,
            crafts,
            posts,
            counts_text,
            cash,
            gold: a.gold,
            lines,
            left_out,
            next,
            next_text,
            next_facts,
            next_why,
            excluded,
            gold_worth,
            hour_worth,
            shadow_gold: a.shadow_gold,
            shadow_minute: a.shadow_minute,
            binding: match a.binding {
                Binding::None => "none",
                Binding::Gold => "gold",
                Binding::Time => "time",
                Binding::Both => "both",
            }
            .into(),
            risk: risk.as_str().into(),
            risk_setting: settings.risk_profile.clone(),
            risk_chosen,
            risk_note,
            time_choice: settings.time_choice.clone(),
            time_limit,
            concentration,
            quantity_rule: crate::analysis::QUANTITY_RULE.as_str().into(),
            kept_previous: a.kept_previous,
            outcome,
            data,
        };
        Ok(Planned { plan, steps })
    }
}

/// A plan and its lines as they are noted for the next one of the day (the
/// key of each and its steps).
struct Planned {
    plan: TodayPlan,
    steps: Vec<(String, usize)>,
}

/// The setting that remembers the plan shown to a character (`None`: to
/// nobody in particular).
fn previous_key(market: &MarketKey, character: Option<&str>) -> String {
    format!("{PREVIOUS}:{}:{}", market.id(), character.unwrap_or(""))
}

/// An allocation of some of the actions (`keep[i]` is the action its
/// `i` stands for), told in the indices of all of them.
fn remap(mut a: Allocation, keep: &[usize]) -> Allocation {
    for l in a.lines.iter_mut() {
        l.action = keep[l.action];
    }
    for (i, _) in a.left_out.iter_mut() {
        *i = keep[*i];
    }
    a
}

/// The trust given to a line whose figure is a first estimate (no measured
/// range) when the next move is chosen: half. A convention: what is not
/// measured gets no premium over what is.
pub const FIRST_ESTIMATE_TRUST: f64 = 0.5;
/// The chance of selling counted for a line whose sales are not known: not
/// a sure sale (the addon's `H.UNKNOWN_SALE`).
pub const UNKNOWN_SALE: f64 = 0.5;
/// Minutes an action takes once there, and the way to a place, measured by
/// hand in game: the addon's `H.ACTION` and `H.TRAVEL`, the same figures
/// (`fixtures/parity.lua`'s `action_minutes`). The next move counts them
/// for a line whose minutes are not measured on the player.
pub const ACTION_MINUTES: [(&str, f64); 10] = [
    ("buy", 1.5),
    ("buyEach", 0.25),
    ("post", 1.0),
    ("merchantBuy", 1.0),
    ("merchantSell", 0.5),
    ("craft", 0.5),
    ("craftEach", 0.05),
    ("disenchantEach", 0.05),
    ("far", 6.0),
    ("house", 8.0),
];

fn action(key: &str) -> f64 {
    ACTION_MINUTES.iter().find(|(k, _)| *k == key).map_or(0.0, |(_, m)| *m)
}

/// A line's minutes: the player's own when measured, else the hand-measured
/// time of what it asks (a purchase, the crafts, a post, the way to a
/// merchant or to the other house); never under one minute.
pub fn move_minutes(l: &TodayLine) -> f64 {
    if let Some(m) = l.minutes.filter(|m| m.is_finite() && *m > 0.0) {
        return m.max(1.0);
    }
    let n = l.quantity as f64;
    let buy = if l.gold > 0 { action("buy") } else { 0.0 };
    let m = match l.kind.as_str() {
        "craft" | "cooldown" => buy + action("craft") + action("craftEach") * n + action("post"),
        "flip" => action("buy") + action("post"),
        "resale" => action("merchantBuy") + action("far") + action("post"),
        "disenchant" => action("buy") + action("disenchantEach") * n + action("post"),
        "carry" => action("house") + action("buy") + action("post"),
        _ => action("post"),
    };
    m.max(1.0)
}

/// The chance a line's goods sell within two days (its `sale`);
/// [`UNKNOWN_SALE`] when nothing tells.
pub fn move_sale(l: &TodayLine) -> f64 {
    l.sale.filter(|p| p.is_finite()).unwrap_or(UNKNOWN_SALE)
}

/// [`TodayLine::sale`] of `n` of a line's crafts or units: at the first
/// real price of the house (`held`: at one held over a dump of it), behind
/// the units a buyer takes first, less those the line itself buys; a trade,
/// from its days at the player's share of the other house's sales.
fn sale_of(book: Option<&PriceBook>, cash: &Cash, item: ItemId, n: u64, held: Option<Copper>) -> Option<f64> {
    use capital_core::liquidity::{enough, sale_chance, SALE_BARGAIN, SALE_HORIZON_DAYS, SALE_SPREAD};
    let of = |item: ItemId, units: f64, price: Option<Copper>, bought: u64| {
        let b = book?;
        let sold = b.sold_per_day(item).filter(|s| s.is_finite())?;
        let ahead = price.or_else(|| b.first_price(item).map(|p| p - 1)).map_or(0.0, |p| b.front(item, p)) - bought as f64;
        Some(sale_chance(sold, units, ahead, held.is_some(), None))
    };
    match cash {
        Cash::Batch { per, .. } => of(item, n as f64 * per, None, 0),
        Cash::Units { item, per, price, bought: true } => of(*item, n as f64 * per, Some(*price), n).map(|p| p.min(SALE_BARGAIN)),
        Cash::Units { item, per, price, bought: false } => of(*item, n as f64 * per, Some(*price), 0),
        // (The last of them to sell says when the gold is back.)
        Cash::Results(results) => results.iter().map(|(i, units, _)| of(*i, units * n as f64, None, 0)).try_fold(1.0_f64, |least, p| Some(least.min(p?))),
        Cash::Days(Some(_), Borrowed::Stock) => of(item, n as f64, held, 0),
        Cash::Days(Some(d), Borrowed::Trade) => Some(enough(SALE_HORIZON_DAYS / d.max(0.01), SALE_SPREAD)),
        Cash::Days(None, _) | Cash::Disenchanted => None,
    }
}

/// Copper an hour of play a line is expected to bring, as the addon ranks
/// its opportunities (`H.Rate`): its median (else its mean) × the chance it
/// sells × how far it is measured × 60 / its minutes. `None` for a line
/// that brings nothing.
pub fn move_rate(l: &TodayLine) -> Option<f64> {
    let gold = l.outcome.p50.unwrap_or(l.outcome.mean) as f64;
    if gold <= 0.0 {
        return None;
    }
    let trust = if l.outcome.p50.is_some() { 1.0 } else { FIRST_ESTIMATE_TRUST };
    Some(gold * move_sale(l) * trust * 60.0 / move_minutes(l))
}

/// Who else holds the goods of a sale from stock: the characters of a house
/// mail each other, so the stock advice counts them together.
struct HeldBy {
    /// The other character with most units, and how many they have.
    who: String,
    units: u64,
    /// The plan's character has none.
    all: bool,
}

/// The other characters among `holders`, `None` when `me` holds everything.
fn held_by(holders: &[crate::stock::StockHolder], me: &str) -> Option<HeldBy> {
    let mut others: BTreeMap<&str, u64> = BTreeMap::new();
    for h in holders.iter().filter(|h| h.character != me) {
        *others.entry(&h.character).or_default() += h.quantity;
    }
    let (who, units) = others.into_iter().max_by(|a, b| a.1.cmp(&b.1).then(b.0.cmp(a.0)))?;
    Some(HeldBy { who: who.to_string(), units, all: holders.iter().all(|h| h.character != me) })
}

/// The next step every page and the game's guide show: of the lines with no
/// sign of doubt ([`capital_core::doubt`]), the one that brings most gold
/// for each minute ([`move_rate`]); the first of equals. What another
/// character holds comes after everything the plan's own can do. `None`
/// when no line qualifies.
pub fn next_line(lines: &[TodayLine]) -> Option<usize> {
    next_line_skipping(lines, &[])
}

/// [`next_line`], passing over the lines the player skipped for today
/// (their keys).
pub fn next_line_skipping(lines: &[TodayLine], skipped: &[String]) -> Option<usize> {
    let mut best: Option<(usize, (bool, f64))> = None;
    for (i, l) in lines.iter().enumerate() {
        if !l.doubt.is_empty() || skipped.contains(&l.key) {
            continue;
        }
        let Some(v) = move_rate(l).map(|v| (l.held_by.is_none(), v)) else { continue };
        if best.map_or(true, |(_, b)| v > b) {
            best = Some((i, v));
        }
    }
    best.map(|(i, _)| i)
}

/// Why the next move is `next`, in a sentence; or why a plan with lines
/// has none: they all have a sign to check, or the player skipped the ones
/// that had none (`skipped`, their keys), or those bring nothing as a rule.
pub fn next_why(settings: &Settings, lines: &[TodayLine], next: Option<usize>, skipped: &[String]) -> Option<String> {
    if lines.is_empty() {
        return None;
    }
    let t = |it: &str, en: &str| tr(settings, it, en);
    let passed = lines.iter().any(|l| l.doubt.is_empty() && skipped.contains(&l.key));
    Some(match next {
        Some(_) if lines.len() == 1 => t("È l'unica riga del piano di oggi.", "It is the only line of today's plan."),
        // (Lines another character does come after everything this one can do.)
        Some(i) if lines[i].held_by.is_some() => t("Con questo personaggio non resta altro da fare: questa merce ce l'ha un altro tuo personaggio.", "Nothing else is left for this character: another character of yours holds these goods."),
        Some(_) if passed => t("Fra le righe senza dubbi che non hai saltato, è quella che rende di più per minuto di gioco.", "Of the lines with no doubts that you did not skip, it brings the most gold for each minute of play."),
        Some(_) => t("Fra le righe senza dubbi, è quella che rende di più per minuto di gioco.", "Of the lines with no doubts, it brings the most gold for each minute of play."),
        None if lines.iter().all(|l| !l.doubt.is_empty()) => t(
            "Ogni riga del piano ha un segnale da controllare (scritto sulla riga): guardale qui sotto prima di comprare.",
            "Every line of the plan has a sign to check (written on the line): look at them below before you buy.",
        ),
        None if passed => t("Quelle senza dubbi le hai saltate per oggi: tornano domani.", "You skipped the ones with no doubts for today: they are back tomorrow."),
        None => t("Le righe senza dubbi di solito non rendono: i numeri sono qui sotto.", "The lines with no doubts bring nothing as a rule: the figures are below."),
    })
}

/// The advice log's kind for a plan line's kind: a cooldown's craft is a
/// craft; the others are logged under their own.
fn advice_kind(line_kind: &str) -> &str {
    if line_kind == "cooldown" { "craft" } else { line_kind }
}

/// The words of a line's signs of doubt, one clause each.
pub fn doubt_words(settings: &Settings, found: &[String]) -> Option<String> {
    use capital_core::doubt::{BAG, CHURN, CRUMBS, FELL, HOLIDAY, NEVER, ONLY_TODAY, RETURN, SPIKE};
    let t = |it: &str, en: &str| tr(settings, it, en);
    let words: Vec<String> = found
        .iter()
        .map(|s| match s.as_str() {
            BAG => t("più di quanto sta in una borsa", "more than one bag holds"),
            FELL => t("prezzo crollato rispetto al solito", "price far below its usual today"),
            SPIKE => t("prezzo insolitamente alto oggi", "price unusually high today"),
            HOLIDAY => t("merce di una festa: il prezzo cala quando finisce", "a holiday good: its price falls when the holiday ends"),
            CHURN => t("vendite gonfiate da lotti rivenduti", "sales swollen by lots bought and posted again"),
            RETURN => t("rendimento da controllare", "a return to check"),
            CRUMBS => t("molte unità per pochi spiccioli", "many units for crumbs"),
            NEVER => t("il gioco non lo disincanta", "the game cannot disenchant it"),
            ONLY_TODAY => t("rende solo al prezzo di oggi", "it pays only at today's price"),
            other => other.to_string(),
        })
        .collect();
    (!words.is_empty()).then(|| words.join("; "))
}

/// The next move's gold, wait and risk in one line: what it costs, when
/// the gold is back and how often it loses ("Spendi 12g · rientra in circa
/// 2 giorni · perde 1 volta su 10"), or that its figure is a first
/// estimate.
pub fn move_facts(settings: &Settings, l: &TodayLine) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    let mut parts: Vec<String> = Vec::new();
    if l.gold > 0 {
        let g = crate::i18n::money(&settings.language, l.gold);
        parts.push(trf(settings, "Spendi {g}", "You spend {g}", &[("g", &g)]));
    }
    if let Some(d) = l.sell_days.filter(|d| d.is_finite() && *d >= 0.0) {
        let days = d.ceil().max(1.0) as u32;
        parts.push(if days == 1 {
            t("rientra entro un giorno", "back within a day")
        } else {
            trf(settings, "rientra in circa {days} giorni", "back in about {days} days", &[("days", &days)])
        });
    }
    match l.outcome.loss_tenths() {
        Some(n) => {
            let times = times_in_ten(settings, n);
            parts.push(trf(settings, "perde {times}", "loses {times}", &[("times", &times)]));
        }
        None => parts.push(t("prima stima, senza fascia", "a first estimate, no range")),
    }
    let mut out = parts.join(" · ");
    if let Some(first) = out.get(..1) {
        out = first.to_uppercase() + &out[1..];
    }
    out
}

/// What a line asks to do, in one sentence ("Compra i materiali e crea 5×
/// Elixir of …"), as the apps' next move says it.
pub fn move_words(settings: &Settings, l: &TodayLine) -> String {
    let n = format!("{}× {}", l.quantity, l.name);
    match l.kind.as_str() {
        "craft" if l.gold > 0 => trf(settings, "Compra i materiali e crea {n}", "Buy the materials and craft {n}", &[("n", &n)]),
        "craft" => trf(settings, "Crea {n}", "Craft {n}", &[("n", &n)]),
        "cooldown" if l.gold > 0 => trf(settings, "Compra i materiali e crea {n} (cooldown pronto)", "Buy the materials and craft {n} (cooldown ready)", &[("n", &n)]),
        "cooldown" => trf(settings, "Crea {n} (cooldown pronto)", "Craft {n} (cooldown ready)", &[("n", &n)]),
        "flip" => trf(settings, "Compra {n} e rimettili all'asta", "Buy {n} and post them again", &[("n", &n)]),
        "resale" => trf(settings, "Compra {n} dal mercante e rivendili all'asta", "Buy {n} from the merchant and sell them at auction", &[("n", &n)]),
        "disenchant" => trf(settings, "Compra {n} all'asta e disincantali", "Buy {n} at auction and disenchant them", &[("n", &n)]),
        "carry" => trf(settings, "Compra {n} e rivendili nell'altra casa d'aste", "Buy {n} and sell them at the other auction house", &[("n", &n)]),
        _ if l.held_by.is_some() => trf(settings, "Entra con {who} e vendi {n}", "Log in as {who} and sell {n}", &[("who", &l.held_by.as_deref().unwrap_or_default()), ("n", &n)]),
        _ => trf(settings, "Vendi {n}", "Sell {n}", &[("n", &n)]),
    }
}

/// The days until a line's gold is back for `n` of its crafts or units, and
/// the sentence that says it, or why it is not known ([module docs](self)).
fn cash_of(settings: &Settings, book: Option<&PriceBook>, own: &BTreeMap<ItemId, u64>, source: &str, cash: &Cash, n: u64) -> (Option<f64>, String) {
    let unknown = || tr(settings, "Incasso: vendite al giorno sconosciute.", "Cash back: sales a day unknown.");
    match cash {
        Cash::Batch { sell, per } => match sell.days_for(n as f64 * per) {
            Some(d) => (Some(d), crate::analysis::queue_words(settings, d, sell.ahead + sell.held, sell.sold_per_day, source)),
            None => (None, unknown()),
        },
        Cash::Units { item, per, price, bought } => queue_of(settings, book, own, *item, n as f64 * per, *price, if *bought { n } else { 0 }, source),
        Cash::Results(results) => {
            let mut last: Option<(f64, String)> = None;
            for (item, units, price) in results {
                match queue_of(settings, book, own, *item, units * n as f64, *price, 0, source) {
                    (Some(d), text) if last.as_ref().map_or(true, |l| d > l.0) => last = Some((d, text)),
                    (Some(_), _) => {}
                    (None, _) => return (None, unknown()),
                }
            }
            match last {
                Some((d, text)) => (Some(d), text),
                None => (None, unknown()),
            }
        }
        Cash::Days(Some(d), from) if d.is_finite() => (Some(*d), borrowed_words(settings, *d, *from)),
        Cash::Days(..) => (None, unknown()),
        Cash::Disenchanted => (None, tr(settings, "Incasso: da disincantare, i giorni dipendono da polveri ed essenze.", "Cash back: to disenchant, the days depend on the dust and essences.")),
    }
}

/// Days until `units` of `item` listed at `price` are sold and their gold
/// is back: behind the units on sale at or near that price
/// ([`PriceBook::supply_ahead`], less `bought`, the units the line takes
/// off the house) and the player's own, at the house's sales a day
/// ([`capital_core::planner::queue_days`], a batch's rule). With the
/// sentence that says it, or why it is not known.
#[allow(clippy::too_many_arguments)]
fn queue_of(settings: &Settings, book: Option<&PriceBook>, own: &BTreeMap<ItemId, u64>, item: ItemId, units: f64, price: Copper, bought: u64, source: &str) -> (Option<f64>, String) {
    let sold = book.and_then(|b| b.sold_per_day(item)).filter(|s| s.is_finite() && *s > 0.0);
    let ahead = book.and_then(|b| b.supply_ahead(item, price)).map_or(0, |(n, _)| n).saturating_sub(bought) + own.get(&item).copied().unwrap_or(0);
    let units = if units.is_finite() { units.ceil().max(1.0) } else { 1.0 };
    match sold.and_then(|s| capital_core::planner::queue_days(ahead as f64, units, s).map(|d| (d, s))) {
        Some((d, s)) => (Some(d), crate::analysis::queue_words(settings, d, ahead, s, source)),
        None => (None, tr(settings, "Incasso: vendite al giorno sconosciute.", "Cash back: sales a day unknown.")),
    }
}

/// "Incassi in ~2 giorni, come in «Le tue scorte»: alla tua quota delle
/// vendite (10%) o più." — the days of a line another page works out
/// ([`capital_core::liquidity::days_to_sell`]), said as that page's.
/// A line's reason with the player's own beside it: `because your last 5
/// auctions of this item sold within a day` as a sentence of its own.
pub(crate) fn own_reason(why: &str, reason: &str) -> String {
    let mut c = reason.chars();
    let first = c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default();
    let why = why.trim_end();
    if why.is_empty() {
        return format!("{first}.");
    }
    let sep = if why.ends_with(['.', '!', '?']) { " " } else { ". " };
    format!("{why}{sep}{first}.")
}

fn borrowed_words(settings: &Settings, days: f64, from: Borrowed) -> String {
    let when = crate::analysis::sell_when(settings, days);
    let share = (settings.market_share * 100.0).round();
    match from {
        Borrowed::Stock => trf(settings, "Incassi {when}, come in «Le tue scorte»: alla tua quota delle vendite ({share}%) o più.", "Cash back {when}, as in «Your stock»: at your share of the sales ({share}%) or more.", &[("when", &when), ("share", &share)]),
        Borrowed::Trade => trf(settings, "Incassi {when}, come in «Tra mercati»: alla tua quota delle vendite ({share}%) o più.", "Cash back {when}, as in «Cross-market»: at your share of the sales ({share}%) or more.", &[("when", &when), ("share", &share)]),
    }
}

/// "Pronto tra 14 ore", "Pronto tra 3 giorni".
fn ready_in(settings: &Settings, secs: i64) -> String {
    let hours = (secs as f64 / 3_600.0).ceil().max(1.0) as i64;
    if hours >= 48 {
        let days = (secs as f64 / DAY as f64).round().max(2.0) as i64;
        trf(settings, "Cooldown pronto tra {days} giorni.", "Cooldown ready in {days} days.", &[("days", &days)])
    } else if hours == 1 {
        tr(settings, "Cooldown pronto tra un'ora.", "Cooldown ready in an hour.")
    } else {
        trf(settings, "Cooldown pronto tra {hours} ore.", "Cooldown ready in {hours} hours.", &[("hours", &hours)])
    }
}

/// A cooldown's line: "Cooldown pronto: una creazione ogni 95 h (durata
/// stimata), circa 10g 80s al giorno."
fn cooldown_why(settings: &Settings, length: Option<(u32, bool)>, per_day: Option<Copper>) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    let Some((secs, estimated)) = length else { return t("Cooldown pronto.", "Cooldown ready.") };
    let every = if secs < 3_600 { format!("{} min", (f64::from(secs) / 60.0).round()) } else { format!("{} h", (f64::from(secs) / 3_600.0).round()) };
    let how = if estimated { t("durata stimata", "estimated length") } else { t("durata letta dal gioco", "length read from the game") };
    match per_day {
        Some(d) => trf(settings, "Cooldown pronto: una creazione ogni {every} ({how}), circa {d} al giorno.", "Cooldown ready: one craft every {every} ({how}), about {d} a day.", &[("every", &every), ("how", &how), ("d", &coins(&settings.language, d))]),
        None => trf(settings, "Cooldown pronto: una creazione ogni {every} ({how}).", "Cooldown ready: one craft every {every} ({how}).", &[("every", &every), ("how", &how)]),
    }
}

/// The head line: the median and the band in whole gold; without a band
/// (its tables lack their cases, or failed their test here) the mean,
/// said to have no range, never an invented one; "nothing to do" when the
/// plan has no line. The addon writes the same line (`T.Headline`, checked
/// against `fixtures/parity.lua`).
pub fn headline(settings: &Settings, o: &Outcome, lines: usize) -> String {
    headline_in(&settings.language, o, lines)
}

/// [`headline`] in a language.
pub fn headline_in(language: &str, o: &Outcome, lines: usize) -> String {
    use crate::i18n::{text, text_with};
    if lines == 0 {
        return text(language, "Oggi: niente da fare", "Today: nothing to do");
    }
    match (o.p10, o.p50, o.p90) {
        (Some(lo), Some(mid), Some(hi)) => {
            let (lo, mid, hi) = (whole_gold(lo), whole_gold(mid), whole_gold(hi));
            text_with(language, "Oggi circa {mid} g (tra {lo} e {hi})", "Today: about {mid}g ({lo} to {hi})", &[("mid", &mid), ("lo", &lo), ("hi", &hi)])
        }
        _ => {
            let mean = whole_gold(o.mean);
            text_with(language, "Oggi circa {mean} g (senza fascia)", "Today: about {mean}g (no range)", &[("mean", &mean)])
        }
    }
}

/// Why a plan has no line, under its head line: what is missing (the
/// prices of this house, the character), else that nothing earns enough
/// with the gold and time there are. Never "nothing to do" while data is
/// missing: the page points to the first steps; nor that nothing earns
/// when what the player never wants offered was not looked at.
pub fn empty_text(settings: &Settings, prices: bool, character: bool, excluded: bool) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    match (prices, character) {
        (false, false) => t("mancano i prezzi e il tuo personaggio", "the prices and your character are missing"),
        (false, true) => t("mancano i prezzi di questa casa d'aste", "this auction house's prices are missing"),
        (true, false) => t("manca il tuo personaggio: entra in gioco con l'addon e scrivi /reload", "your character is missing: log in with the addon and type /reload"),
        (true, true) if excluded => t("senza gli oggetti che hai escluso, oggi niente rende abbastanza", "without the items you excluded, nothing earns enough today"),
        (true, true) => t("con l'oro e il tempo che hai, oggi niente rende abbastanza", "with the gold and time you have, nothing earns enough today"),
    }
}

/// What the plan takes, until the player's minutes are measured: `6
/// acquisti, 1 creazione, 6 aste` (`6 purchases, 1 craft, 6 auctions`).
pub fn counts_text(settings: &Settings, buys: u32, crafts: u32, posts: u32) -> String {
    let one = |k: u32| crate::i18n::is_one(&settings.language, i64::from(k));
    let buys = if one(buys) { trf(settings, "{n} acquisto", "{n} purchase", &[("n", &buys)]) } else { trf(settings, "{n} acquisti", "{n} purchases", &[("n", &buys)]) };
    let crafts = if one(crafts) { trf(settings, "{n} creazione", "{n} craft", &[("n", &crafts)]) } else { trf(settings, "{n} creazioni", "{n} crafts", &[("n", &crafts)]) };
    let posts = if one(posts) { trf(settings, "{n} asta", "{n} auction", &[("n", &posts)]) } else { trf(settings, "{n} aste", "{n} auctions", &[("n", &posts)]) };
    [buys, crafts, posts].join(", ")
}

fn evidence_text(settings: &Settings, o: &Outcome, measured: bool) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    if o.evidence.ranged() && o.own.level != capital_core::outcome::OwnLevel::None {
        return own_words(settings, &o.own);
    }
    match o.evidence {
        Evidence::Market => trf(settings, "stima iniziale (prezzi del mercato, {cases} lotti passati)", "first estimate (market prices, {cases} past batches)", &[("cases", &o.cases)]),
        Evidence::CannotEstimate => t("nessuna fascia: una riga è in una classe di prezzi che qui non regge la prova (non stimabile)", "no range: a line is in a class of prices that fails its test here (cannot be estimated)"),
        Evidence::NotMeasured => t("nessuna fascia: vendite non misurate", "no range: sales not measured"),
        Evidence::FirstEstimate if !measured => t("la fascia arriva dopo due settimane di prezzi salvati", "the range comes after two weeks of saved prices"),
        Evidence::FirstEstimate => t("i prezzi salvati non bastano ancora per una fascia", "the saved prices are not enough for a range yet"),
    }
}

/// "Seen 5 hours ago: still there about 6 times in 10, and counted so."
fn still_why(settings: &Settings, hours: f64, there: f64) -> String {
    let n = ((there * 10.0).round() as i64).clamp(1, 9);
    let h = hours.floor() as i64;
    match h {
        0 | 1 => trf(settings, "Visto un'ora fa: c'è ancora circa {n} volte su 10, e conta così.", "Seen an hour ago: still there about {n} times in 10, and counted so.", &[("n", &n)]),
        2..=47 => trf(settings, "Visto {h} ore fa: c'è ancora circa {n} volte su 10, e conta così.", "Seen {h} hours ago: still there about {n} times in 10, and counted so.", &[("h", &h), ("n", &n)]),
        _ => trf(settings, "Visto {d} giorni fa: c'è ancora circa {n} volte su 10, e conta così.", "Seen {d} days ago: still there about {n} times in 10, and counted so.", &[("d", &(h / 24)), ("n", &n)]),
    }
}

fn left_out_why(settings: &Settings, stop: Stop, share: f64) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    match stop {
        Stop::ItemCap => trf(settings, "Sarebbe il {share}% del tuo oro su un oggetto solo.", "It would be {share}% of your gold on one item.", &[("share", &format!("{:.0}", share * 100.0))]),
        Stop::Cash => t("Non resta oro.", "No gold left."),
        Stop::Time => t("Non resta tempo.", "No time left."),
        Stop::Value | Stop::Whole => t("Non rende abbastanza per quanto rischia.", "It does not earn enough for what it risks."),
    }
}

#[allow(clippy::too_many_arguments)]
fn why(settings: &Settings, kind: ActionKind, stop: Stop, limit: Option<QuantityLimit>, quantity: u64, wanted: u64, share_cap: u32, next_sells: Option<f64>, sell: Option<&SellTime>, o: &Outcome, speed: Option<&str>, duration: Option<u32>) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    let share = (settings.market_share * 100.0).round();
    match (kind, stop) {
        (_, Stop::Cash) => trf(settings, "{quantity} e non {wanted}: finito l'oro.", "{quantity}, not {wanted}: the gold ran out.", &[("quantity", &quantity), ("wanted", &wanted)]),
        (_, Stop::Time) => trf(settings, "{quantity} e non {wanted}: finito il tempo.", "{quantity}, not {wanted}: the time ran out.", &[("quantity", &quantity), ("wanted", &wanted)]),
        (_, Stop::ItemCap) => trf(settings, "{quantity} e non {wanted}: troppo oro su un oggetto solo.", "{quantity}, not {wanted}: too much of your gold on one item.", &[("quantity", &quantity), ("wanted", &wanted)]),
        (_, Stop::Value) => trf(settings, "{quantity} e non {wanted}: di più non rende per quanto rischia.", "{quantity}, not {wanted}: more does not earn enough for what it risks.", &[("quantity", &quantity), ("wanted", &wanted)]),
        (ActionKind::Craft, Stop::Whole) => match limit {
            Some(QuantityLimit::Liquidity) => {
                let n = next_sells.map(capital_core::outcome::tenths).unwrap_or(0);
                let cap = share_cap.max(quantity as u32);
                trf(settings, "{quantity} e non {cap}: il successivo si vende {n} volte su 10 e non copre i materiali.", "{quantity}, not {cap}: the next one sells {n} times in 10 and does not cover its materials.", &[("quantity", &quantity), ("cap", &cap), ("n", &n)])
            }
            Some(QuantityLimit::Share) => trf(settings, "{quantity}: la tua quota ({share}%) di un giorno di vendite.", "{quantity}: your share ({share}%) of a day's sales.", &[("quantity", &quantity), ("share", &share)]),
            Some(QuantityLimit::OwnPace) if sell.is_some_and(|s| s.held > 0) => trf(settings, "{quantity}: con quelle che hai già, quante ne vendi di solito in un giorno, più della tua quota ({share}%).", "{quantity}: with those you already have, as many as you usually sell in a day, more than your share ({share}%).", &[("quantity", &quantity), ("share", &share)]),
            Some(QuantityLimit::OwnPace) => trf(settings, "{quantity}: quante ne vendi di solito in un giorno, più della tua quota ({share}%).", "{quantity}: as many as you usually sell in a day, more than your share ({share}%).", &[("quantity", &quantity), ("share", &share)]),
            Some(QuantityLimit::Cash) => trf(settings, "{quantity}: finito l'oro.", "{quantity}: the gold ran out.", &[("quantity", &quantity)]),
            Some(QuantityLimit::Price) => trf(settings, "{quantity}: di più renderebbe meno, il prezzo scende con quante ne metti in vendita.", "{quantity}: more would earn less, the price falls with the units you list.", &[("quantity", &quantity)]),
            Some(QuantityLimit::Max) => trf(settings, "{quantity}: il massimo di creazioni per ricetta.", "{quantity}: the most crafts a recipe may have.", &[("quantity", &quantity)]),
            Some(QuantityLimit::Cooldown) => t("1: c'è un tempo di ricarica.", "1: it has a cooldown."),
            Some(QuantityLimit::Materials) => trf(settings, "{quantity}: non ci sono altri materiali in vendita.", "{quantity}: no more materials on sale.", &[("quantity", &quantity)]),
            Some(QuantityLimit::SupplyAhead) => {
                let wait = crate::analysis::wait_words(settings);
                match sell {
                    Some(s) => {
                        let (on_sale, sold) = (s.ahead + s.held, s.sold_per_day.round());
                        trf(settings, "{quantity}: di più aspetterebbe {wait} dietro i {on_sale} già in vendita ({sold} al giorno).", "{quantity}: more would wait {wait} behind the {on_sale} already on sale ({sold} sold a day).", &[("quantity", &quantity), ("wait", &wait), ("on_sale", &on_sale), ("sold", &format!("{sold:.0}"))])
                    }
                    None => trf(settings, "{quantity}: di più aspetterebbe {wait} dietro quelli già in vendita.", "{quantity}: more would wait {wait} behind the units already on sale.", &[("quantity", &quantity), ("wait", &wait)]),
                }
            }
            None => String::new(),
        },
        (ActionKind::Flip, Stop::Whole) => match o.loss_tenths() {
            Some(n) => {
                let odds = times_in_ten(settings, n);
                trf(settings, "Compra e rivendi: perde {odds}.", "Buy and resell: loses {odds}.", &[("odds", &odds)])
            }
            None => t("Compra e rivendi.", "Buy and resell."),
        },
        (ActionKind::Carry, Stop::Whole) => t("Viaggio: tempo non ancora misurato.", "Trip: time not measured yet."),
        (ActionKind::Sell, Stop::Whole) => {
            let speed_word = match speed {
                Some("within_day") => t("in giornata", "within the day"),
                Some("two_or_three") => t("in due o tre giorni", "in two or three days"),
                Some("slow") => t("lenta", "slow"),
                _ => String::new(),
            };
            match duration {
                Some(h) if !speed_word.is_empty() => format!("{h} h · {speed_word}"),
                Some(h) => format!("{h} h"),
                None => speed_word,
            }
        }
    }
}

/// A purchase from a merchant to sell at auction, as the bargain it is
/// allotted as: bought at the merchant's price, resold at the bargains'
/// price, its deposits in the difference between the net and the price.
fn resale_as_flip(r: &capital_core::merchant::MerchantResale) -> capital_core::trading::FlipOpportunity {
    use capital_core::trading::{FlipOpportunity, Reference, ReferenceKind};
    FlipOpportunity {
        item_id: r.item_id,
        name: r.name.clone(),
        buy_unit: r.buy_unit,
        quantity: r.quantity,
        quantity_estimated: false,
        max_quantity: r.quantity,
        reference: Reference { price: r.sell_unit, kind: ReferenceKind::SnapshotMedian },
        sell_unit: r.sell_unit,
        max_buy: r.buy_unit,
        net_per_unit: r.profit_unit,
        total_cost: r.cost,
        total_profit: r.profit,
        roi: if r.cost > 0 { r.profit as f64 / r.cost as f64 } else { 0.0 },
        discount: 0.0,
        sold_per_day: r.sold_per_day,
        outcome: None,
        ahead: false,
        comeback: false,
        crowded: None,
        warning: None,
    }
}

/// Gear bought to disenchant: its cost is known; each result's units (the
/// average yield) are sold a day ahead, their price drawn from the
/// result's class as a bargain's is, after the cut; a result a merchant
/// pays more for is at that price. The yield's own spread is not drawn:
/// the range is the results' prices'.
fn disenchant_outcome(book: &capital_core::pricing::PriceBook, bands: &capital_core::calibration::PriceBands, d: &capital_core::disenchant::DisenchantDeal, draws: &Draws) -> (Outcome, Option<Sample>) {
    use capital_core::outcome::{item_class, key, lot_sample};
    let point = Outcome::point(d.profit, Evidence::FirstEstimate);
    let mut total = vec![-(d.cost as f64); SCENARIOS];
    let mut cases = u32::MAX;
    for r in &d.results {
        let ask = book.craft_sale_price(r.item_id).filter(|a| *a > 0);
        match ask {
            Some(a) if r.unit <= book.fees.net_of_cut(a) => match lot_sample(bands, item_class(book, r.item_id), a as f64, 1.0, r.units, 0.0, book.fees.cut_bps, draws, key(r.item_id, 6)) {
                Ok((s, c)) => {
                    for (t, v) in total.iter_mut().zip(s.0) {
                        *t += v;
                    }
                    cases = cases.min(c);
                }
                Err(e) => return (Outcome { evidence: e, ..point }, None),
            },
            _ => {
                for t in total.iter_mut() {
                    *t += r.units * r.unit as f64;
                }
            }
        }
    }
    let sample = Sample(total);
    (sample.outcome(Evidence::Market, if cases == u32::MAX { 0 } else { cases }), Some(sample))
}

/// Why a purchase to sell at auction from a merchant, or to disenchant,
/// is in the plan whole: what it is, and how often it loses when it can.
fn deal_why(settings: &Settings, label: &str, o: &Outcome) -> String {
    let what = match label {
        "resale" => tr(settings, "Compra dal mercante, rivendi all'asta", "Buy from the merchant, sell at auction"),
        _ => tr(settings, "Compra all'asta e disincanta", "Buy at auction and disenchant"),
    };
    match o.loss_tenths() {
        Some(n) => trf(settings, "{what}: perde {odds}.", "{what}: loses {odds}.", &[("what", &what), ("odds", &times_in_ten(settings, n))]),
        None if label == "disenchant" => trf(settings, "{what}: il valore è una media.", "{what}: the value is an average.", &[("what", &what)]),
        None => format!("{what}."),
    }
}

/// [`deal_why`] of a line without a range, for the tests: the resale's
/// and the disenchant's.
#[cfg(test)]
pub(crate) fn deal_why_for_test(settings: &Settings) -> (String, String) {
    let o = Outcome::point(100, Evidence::FirstEstimate);
    (deal_why(settings, "resale", &o), deal_why(settings, "disenchant", &o))
}

/// A chance in tenths as every page says it: "2 times in 10", "1 time in
/// 10", "less than once in 10" (0), "more than 9 times in 10" (10).
/// The player's own results behind a range, in words: "checked: 25 of 32
/// inside the range", "tuned on 40 of your sales" (`OwnEvidence::words`
/// in the settings' language).
pub(crate) fn own_words(settings: &Settings, own: &capital_core::outcome::OwnEvidence) -> String {
    use capital_core::outcome::OwnLevel;
    let n = own.cases;
    match own.level {
        OwnLevel::None => String::new(),
        OwnLevel::Checked => trf(settings, "verificato: {inside} su {n} nella fascia", "checked: {inside} of {n} inside the range", &[("inside", &own.inside), ("n", &n)]),
        OwnLevel::Tuned => match own.unit.as_str() {
            "sales" => trf(settings, "tarato su {n} tue vendite", "tuned on {n} of your sales", &[("n", &n)]),
            "auctions" => trf(settings, "tarato su {n} tue aste", "tuned on {n} of your auctions", &[("n", &n)]),
            _ => trf(settings, "tarato su {n} tuoi lotti", "tuned on {n} of your batches", &[("n", &n)]),
        },
    }
}

pub(crate) fn times_in_ten(settings: &Settings, n: u8) -> String {
    match n {
        0 => tr(settings, "meno di una volta su 10", "less than once in 10"),
        1 => tr(settings, "1 volta su 10", "1 time in 10"),
        10.. => tr(settings, "più di 9 volte su 10", "more than 9 times in 10"),
        n => trf(settings, "{n} volte su 10", "{n} times in 10", &[("n", &n)]),
    }
}

/// The plan's value of a day for a character, with its band, as the
/// record keeps it (`plan_value`): (median or mean, low, high).
pub(crate) fn plan_value_of(o: &Outcome) -> (Copper, Option<Copper>, Option<Copper>) {
    (o.p50.unwrap_or(o.mean), o.p10, o.p90)
}


#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    #[test]
    fn the_price_a_line_breaks_even_at() {
        let cut = |c: Copper| c - c * 5 / 100;
        // Ten units at 1g that make 1g 90s in all: 20s a unit under it.
        assert_eq!(break_even(10_000, 19_000, 10, cut), Some(8_000));
        assert_eq!(break_even(10_000, 0, 10, cut), None, "it brings nothing already");
        assert_eq!(break_even(10_000, 95_000, 10, cut), None, "materials of no worth: no price stops it");
        assert_eq!(break_even(10_000, 100, 0, cut), None);
        assert_eq!(break_even(3, 1, 100, cut), None, "less than a copper under the price");
    }

    fn line(kind: &str, gold: Copper, p50: Option<Copper>, mean: Copper, sell_days: Option<f64>, minutes: Option<f64>) -> TodayLine {
        TodayLine {
            kind: kind.into(),
            key: format!("{kind}:1"),
            item_id: 1,
            spell_id: 0,
            name: "Demo".into(),
            quantity: 5,
            wanted: 5,
            gold,
            minutes,
            minutes_why: None,
            outcome: Outcome { p10: p50.map(|m| m / 2), p50, p90: p50.map(|m| m * 2), mean, p_loss: p50.map(|_| 0.1), ..Outcome::point(mean, capital_core::outcome::Evidence::Market) },
            why: String::new(),
            evidence_text: String::new(),
            stop: "whole".into(),
            limit: None,
            share_cap: 0,
            next_sells: None,
            sell_days,
            sell_text: None,
            sale: sell_days.map(|d| (2.0 / d).min(1.0)),
            duration: None,
            speed: None,
            per_day: None,
            cooldown_secs: None,
            cooldown_estimated: false,
            outlet: None,
            held_by: None,
            held_text: None,
            own_text: None,
            ahead_text: None,
            doubt: Vec::new(),
            doubt_text: None,
            last_time: None,
            essence_note: None,
            advice: String::new(),
            buy_max: None,
            sell_when: String::new(),
            roi: None,
            roi_why: None,
            sold_per_day: None,
            sold_per_day_why: None,
            on_sale: None,
            on_sale_why: None,
            sell_24h: None,
            sell_24h_why: None,
            sell_at: None,
            even: None,
            reliability: String::new(),
            reliability_text: String::new(),
            explain: LineExplain::default(),
        }
    }

    #[test]
    fn the_next_move_weighs_gold_by_the_minute_the_sale_and_the_measure() {
        // A flip of 10g measured, sold within the day, in 2.5 minutes: 240g
        // an hour.
        let flip = line("flip", 50_000, Some(100_000), 100_000, Some(1.0), None);
        assert!((move_minutes(&flip) - 2.5).abs() < 1e-9);
        assert!((move_rate(&flip).unwrap() - 100_000.0 * 60.0 / 2.5).abs() < 1e-6);
        // The same gold as a first estimate counts half; unknown days to
        // sell, half again; four days to sell, half.
        let first = line("flip", 50_000, None, 100_000, Some(1.0), None);
        assert!((move_rate(&first).unwrap() - move_rate(&flip).unwrap() / 2.0).abs() < 1e-6);
        let unknown = line("flip", 50_000, Some(100_000), 100_000, None, None);
        assert!((move_sale(&unknown) - UNKNOWN_SALE).abs() < 1e-9);
        let slow = line("flip", 50_000, Some(100_000), 100_000, Some(4.0), None);
        assert!((move_sale(&slow) - 0.5).abs() < 1e-9);
        // A resale counts the way to the merchant: 8 minutes.
        assert!((move_minutes(&line("resale", 1_000, Some(10_000), 10_000, Some(1.0), None)) - 8.0).abs() < 1e-9);
        // The player's own minutes win.
        assert!((move_minutes(&line("resale", 1_000, Some(10_000), 10_000, Some(1.0), Some(3.0))) - 3.0).abs() < 1e-9);
        // A line with a sign of doubt is never the next move, whatever it
        // earns; one that earns nothing neither.
        let mut big = line("resale", 50_000, Some(900_000), 900_000, Some(1.0), None);
        big.doubt = vec!["bag".into()];
        let nothing = line("craft", 0, Some(0), 0, Some(1.0), None);
        assert_eq!(next_line(&[big.clone(), flip.clone(), nothing.clone()]), Some(1));
        assert_eq!(next_line(&[big, nothing]), None);
        // Facts: gold, wait, risk.
        let en = Settings::default();
        assert_eq!(move_facts(&en, &flip), "You spend 5g 0s 0c · back within a day · loses 1 time in 10".replace("5g 0s 0c", &capital_core::money::format_money(50_000)));
        assert_eq!(move_facts(&en, &first), format!("You spend {} · back within a day · a first estimate, no range", capital_core::money::format_money(50_000)));
        let it = Settings { language: "it".into(), ..Settings::default() };
        assert!(move_facts(&it, &slow).starts_with("Spendi ") && move_facts(&it, &slow).contains("rientra in circa 4 giorni"), "{}", move_facts(&it, &slow));
        assert_eq!(doubt_words(&en, &["bag".into(), "holiday".into()]).as_deref(), Some("more than one bag holds; a holiday good: its price falls when the holiday ends"));
        assert_eq!(doubt_words(&en, &[]), None);
    }

    #[test]
    fn what_the_crafts_take_from_stock_is_not_sold_as_well() {
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let m = e.active_market().unwrap();
        // A few Moonpetal held: too few for the stock advice to craft with
        // (it says sell them), all of them taken by the plan's batch.
        for mut c in e.characters().unwrap() {
            for h in c.holdings.iter_mut().filter(|h| h.item_id == 900_001) {
                h.quantity = 4;
            }
            e.db().upsert_character(&c).unwrap();
        }
        let plan = e.addon_plan(&m, None).unwrap();
        let taken = plan.from_stock.iter().find(|(i, _)| *i == 900_001).map_or(0, |(_, n)| *n);
        assert_eq!(taken, 4, "the plan crafts with the Moonpetal held");
        assert!(!e.stock_advice(&m, now).unwrap().iter().any(|a| a.item_id == 900_001 && a.action == "sell"), "the stock advice does not sell what the plan's crafts take");
        let t = e.today(&m, None, now).unwrap();
        assert!(t.lines.iter().any(|l| l.kind == "craft"), "the batch is in today's plan");
        assert!(!t.lines.iter().any(|l| l.kind == "sell" && l.item_id == 900_001), "and the Moonpetal it takes are not sold as well: {:?}", t.lines.iter().map(|l| (&l.kind, l.item_id, l.quantity)).collect::<Vec<_>>());
    }

    #[test]
    fn the_days_to_cash_say_whose_figure_they_are_in_both_languages() {
        let it = Settings { language: "it".into(), market_share: 0.10, ..Default::default() };
        let en = Settings { language: "en".into(), market_share: 0.10, ..Default::default() };
        // A batch: the production plan's wait, its sentence word for word.
        let sell = SellTime { ahead: 289, basis: capital_core::pricing::AheadBasis::Listed, held: 30, sold_per_day: 198.0, days: 0.0, cap: 0 };
        let own = BTreeMap::new();
        let (d, text) = cash_of(&it, None, &own, " (misurate qui)", &Cash::Batch { sell, per: 1.0 }, 27);
        assert!((d.unwrap() - 346.0 / 198.0).abs() < 1e-9);
        assert_eq!(text, "Si vende in ~2 giorni: 319 in vendita, 198 al giorno (misurate qui).");
        // A sale from stock and a trade: their pages' days, said as theirs.
        let (_, text) = cash_of(&it, None, &own, "", &Cash::Days(Some(2.2), Borrowed::Stock), 5);
        assert_eq!(text, "Incassi in ~2 giorni, come in «Le tue scorte»: alla tua quota delle vendite (10%) o più.");
        let (_, text) = cash_of(&en, None, &own, "", &Cash::Days(Some(0.5), Borrowed::Trade), 5);
        assert_eq!(text, "Cash back within the day, as in «Cross-market»: at your share of the sales (10%) or more.");
        // Nobody seen buying: said so.
        let none = SellTime { sold_per_day: 0.0, ..sell };
        assert_eq!(cash_of(&en, None, &own, "", &Cash::Batch { sell: none, per: 1.0 }, 3), (None, "Cash back: sales a day unknown.".to_string()));
    }

    #[test]
    fn the_chance_of_a_line_counts_only_what_a_buyer_takes_first() {
        use capital_core::auctions::{MarketSnapshot, PriceLevel, PriceQuote, SourceKind};
        use capital_core::liquidity::{enough, sale_chance, SALE_BARGAIN, SALE_SPREAD};
        let depth: Vec<PriceLevel> = [(500, 8), (900, 40), (1_000, 900)].map(|(price, quantity)| PriceLevel { price, quantity }).to_vec();
        let quote = PriceQuote {
            item_id: 7,
            variant: String::new(),
            min_buyout: 500,
            market_value: 900,
            median: 900,
            quantity: 948,
            auctions: 60,
            sold_per_day: Some(200.0),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth,
        };
        let market = capital_core::market::MarketKey::new(capital_core::market::Region::Eu, "normal", capital_core::market::House::Alliance);
        let book = PriceBook::new(&MarketSnapshot { market, source: SourceKind::Demo, taken_at: 0, quotes: vec![quote] }, &[], capital_core::fees::FeeSchedule::FACTION);
        let chance = |cash: &Cash, n, held| sale_of(Some(&book), cash, 7, n, held).unwrap();
        // A batch of 10 posted under the first real price: the 940 units
        // over it take nothing from it.
        let first = book.first_price(7).unwrap();
        let sell = SellTime { ahead: 948, basis: capital_core::pricing::AheadBasis::OrderBook, held: 0, sold_per_day: 200.0, days: 4.8, cap: 9 };
        let batch = Cash::Batch { sell, per: 1.0 };
        assert_eq!(chance(&batch, 10, None), sale_chance(200.0, 10.0, book.front(7, first - 1), false, None));
        assert!(chance(&batch, 10, None) > 0.8, "ten of two hundred a day, almost none before them");
        // The 8 units of a bargain are no longer before their own resale;
        // three in four at most.
        let flip = Cash::Units { item: 7, per: 1.0, price: 890, bought: true };
        assert_eq!(chance(&flip, 8, None), SALE_BARGAIN);
        assert_eq!(chance(&flip, 40, None), sale_chance(200.0, 40.0, 0.0, false, None));
        // Held over a dump: behind the units cheaper than that price.
        let stock = Cash::Days(Some(0.5), Borrowed::Stock);
        assert_eq!(chance(&stock, 10, Some(1_000)), sale_chance(200.0, 10.0, 498.0, true, None));
        assert!(chance(&stock, 10, Some(1_000)) < 0.5);
        // A trade: its days at the other house; nothing known: nothing said.
        assert_eq!(chance(&Cash::Days(Some(2.0), Borrowed::Trade), 5, None), enough(1.0, SALE_SPREAD));
        assert_eq!(sale_of(Some(&book), &Cash::Disenchanted, 7, 5, None), None);
        assert_eq!(sale_of(None, &batch, 7, 5, None), None);
    }

    #[test]
    fn why_this_move_or_why_none_is_true() {
        let en = Settings::default();
        let line = |key: &str, doubt: bool, p50: Copper| {
            let mut l = line("flip", 50_000, Some(p50), 90_000, Some(1.0), None);
            l.key = key.into();
            if doubt {
                l.doubt = vec!["fell".into()];
            }
            l
        };
        let why = |lines: &[TodayLine], skipped: &[&str]| {
            let skipped: Vec<String> = skipped.iter().map(|s| s.to_string()).collect();
            let next = next_line_skipping(lines, &skipped);
            (next, next_why(&en, lines, next, &skipped).unwrap_or_default())
        };
        let (a, b, c) = (line("a", false, 90_000), line("b", false, 50_000), line("c", true, 99_000));
        assert_eq!(next_why(&en, &[], None, &[]), None);
        assert!(why(&[a.clone(), b.clone(), c.clone()], &[]).1.starts_with("Of the lines with no doubts, it brings"));
        // The best one skipped: the next is not the best of them all.
        let (next, text) = why(&[a.clone(), b.clone(), c.clone()], &["a"]);
        assert!(next == Some(1) && text.contains("that you did not skip"), "{text}");
        // All of them skipped: not every line has a sign to check.
        let (next, text) = why(&[a.clone(), c.clone()], &["a"]);
        assert!(next.is_none() && text.starts_with("You skipped"), "{text}");
        let (next, text) = why(std::slice::from_ref(&c), &["c"]);
        assert!(next.is_none() && text.starts_with("Every line of the plan has a sign"), "{text}");
        // A clean line that brings nothing as a rule.
        let (next, text) = why(&[line("d", false, 0), c], &[]);
        assert!(next.is_none() && text.contains("bring nothing as a rule"), "{text}");
        assert_eq!(why(&[a], &[]).1, "It is the only line of today's plan.");
        let mut theirs = b;
        theirs.held_by = Some("Bram".into());
        assert!(why(&[theirs.clone(), line("c", true, 1)], &[]).1.contains("another character of yours holds"));
    }

    #[test]
    fn an_empty_plan_says_what_is_missing_never_nothing_to_do() {
        let it = Settings { language: "it".into(), ..Default::default() };
        let en = Settings::default();
        assert_eq!(empty_text(&it, false, false, false), "mancano i prezzi e il tuo personaggio");
        assert_eq!(empty_text(&en, false, false, true), "the prices and your character are missing");
        assert_eq!(empty_text(&it, false, true, false), "mancano i prezzi di questa casa d'aste");
        assert_eq!(empty_text(&it, true, false, false), "manca il tuo personaggio: entra in gioco con l'addon e scrivi /reload");
        assert_eq!(empty_text(&en, true, true, false), "with the gold and time you have, nothing earns enough today");
        assert_eq!(empty_text(&en, true, true, true), "without the items you excluded, nothing earns enough today");
        // A fresh engine: no prices, no character.
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let m = e.settings().unwrap().market();
        let t = e.today(&m, None, 1_796_400_000).unwrap();
        assert!(t.lines.is_empty());
        assert_eq!(t.evidence_text, "the prices and your character are missing");
    }

    #[test]
    fn the_counts_say_creazioni_in_italian_and_one_in_the_singular() {
        let it = Settings { language: "it".into(), ..Default::default() };
        assert_eq!(counts_text(&it, 4, 5, 6), "4 acquisti, 5 creazioni, 6 aste");
        assert_eq!(counts_text(&it, 1, 1, 1), "1 acquisto, 1 creazione, 1 asta");
        assert_eq!(counts_text(&Settings::default(), 4, 1, 0), "4 purchases, 1 craft, 0 auctions");
    }

    #[test]
    fn a_batch_cut_by_the_queue_says_the_wait_the_units_ahead_and_the_sales() {
        let sell = SellTime { ahead: 380, basis: capital_core::pricing::AheadBasis::NearAsk, held: 0, sold_per_day: 400.0, days: 3.0, cap: 20 };
        let o = Outcome::point(5_000, Evidence::FirstEstimate);
        let say = |lang: &str, sell: Option<&SellTime>| {
            let s = Settings { language: lang.into(), ..Default::default() };
            why(&s, ActionKind::Craft, Stop::Whole, Some(QuantityLimit::SupplyAhead), 20, 20, 40, None, sell, &o, None, None)
        };
        assert_eq!(say("en", Some(&sell)), "20: more would wait over 3 days behind the 380 already on sale (400 sold a day).");
        assert_eq!(say("it", Some(&sell)), "20: di più aspetterebbe oltre 3 giorni dietro i 380 già in vendita (400 al giorno).");
        assert_eq!(say("en", None), "20: more would wait over 3 days behind the units already on sale.");
    }
}
