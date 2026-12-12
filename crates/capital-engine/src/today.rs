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
//! merchant's price (the goods are already the player's). The range of the
//! plan is the sum of its lines scenario by scenario; it is shown only when
//! every line has one, and the number without it is the mean, said to have
//! no range.

use serde::{Deserialize, Serialize};

use capital_core::allocate::{allocate, Action, ActionKind, Binding, Limits, Step, Stop};
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::outcome::{whole_gold, Draws, Evidence, Outcome, Sample, SCENARIOS};
use capital_core::planner::{QuantityLimit, SellTime};
use capital_core::{Timestamp, DAY};

use crate::analysis::tr;
use crate::settings::Settings;
use crate::{Engine, Result};

/// Actions of each type before the minutes of that type are measured.
pub const MIN_TIMED: u32 = 10;
/// Days of play before the sessions say how long the player plays.
const MIN_PLAY_DAYS: usize = 7;
/// Bargains looked at.
const MAX_FLIPS: usize = 20;
const PREVIOUS: &str = "today.prev";

/// A line of today's plan.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TodayLine {
    /// `craft`, `flip`, `carry`, `sell`, `resale` (bought from a merchant,
    /// sold at auction) or `disenchant` (bought at auction to disenchant).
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
    pub gold: Copper,
    /// Minutes, when the player's times are measured.
    pub minutes: Option<f64>,
    /// What the line adds to the day: a batch, a bargain or a trade, its
    /// profit; a sale from stock, what it brings over a merchant's price
    /// (the goods are already the player's).
    pub outcome: Outcome,
    /// Why it has this quantity: the plan's `stop` (`whole`, `value`,
    /// `cash`, `time`, `item_cap`) and, for a batch, the planner's
    /// `limit` (`share`, `liquidity`, `cash`, `price`, `max`, `cooldown`,
    /// `materials`).
    pub stop: String,
    pub limit: Option<String>,
    pub share_cap: u32,
    pub next_sells: Option<f64>,
    /// A batch: the days until its last unit sells behind the units on
    /// sale and the player's own, and the sentence that says it ("Sells in
    /// ~2 days: 319 on sale, 198 a day (…)").
    pub sell_days: Option<f64>,
    pub sell_text: Option<String>,
    /// A sale from stock: the length to list it for and how fast it sells
    /// (`within_day`, `two_or_three`, `slow`), for the pages' tags.
    pub duration: Option<u32>,
    pub speed: Option<String>,
    /// The reason in a sentence, in the app's language.
    pub why: String,
}

/// An action left out of the plan, and why.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TodayLeftOut {
    pub kind: String,
    pub item_id: u32,
    pub name: String,
    /// `value`, `cash`, `time`, `item_cap`, `slow` (it does not sell within
    /// the listings made), `behind` (it would wait past the longest wait
    /// behind the units on sale).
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
    /// Gold an hour of play, when the minutes are measured.
    pub per_hour: Option<Copper>,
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
    pub time_limit: Option<f64>,
    /// "Half of today's gain rests on the price of X", when one line
    /// weighs that much.
    pub concentration: Option<String>,
    pub quantity_rule: String,
    /// The plan shown before was kept: the new one was not worth the
    /// change.
    pub kept_previous: bool,
}

/// Minutes an action takes, measured on the player's own days.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ActionMinutes {
    /// A purchase or an auction at the house, and a craft.
    pub at_house: f64,
    pub craft: f64,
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
        let settings = settings.clone();
        let t = |it: &str, en: &str| tr(&settings, it, en);
        let character = self.planning_character(market, character_id)?;
        let wealth = character.as_ref().map(|c| c.money.max(0)).unwrap_or(0);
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
        let minutes = self.action_minutes(now)?;
        let time_limit = if minutes.is_some() { self.time_limit(&settings, now)? } else { None };
        let price = bands.price_ok().cloned().unwrap_or_default();
        let draws = Draws::new(SCENARIOS, capital_core::outcome::SEED, price.rho);
        let point = |v: f64| Sample::constant(SCENARIOS, v);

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
            /// bargain is.
            label: Option<&'static str>,
        }
        let mut extra: Vec<Extra> = Vec::new();
        // Minutes of `n` actions at the auction house (0 until measured).
        let at = |n: f64| minutes.map_or(0.0, |m| n * m.at_house);

        // 1. The crafts: the production plan, with everything the
        // character owns or has on its way.
        let plan = self.addon_plan(market, character.as_ref().map(|c| c.id.as_str())).ok();
        let mut slow = Vec::new();
        let mut behind = Vec::new();
        // Where the sales a day the batches are set against come from.
        let origin = self.sales_origin(market, now)?;
        if let Some(p) = &plan {
            slow = p.slow.clone();
            behind = p.behind.clone();
            let ranged = p.outcome.as_ref().is_some_and(|o| o.evidence.ranged());
            let cases = p.outcome.as_ref().map_or(0, |o| o.cases);
            for c in &p.crafts {
                let n = c.crafts.max(1) as usize;
                let sample = if c.sample.len() == SCENARIOS { Sample(c.sample.clone()) } else { point(c.expected_profit as f64) };
                let reagents = p.shopping.iter().filter(|s| s.used_for.first() == Some(&c.name)).count() as f64;
                let lot_minutes = minutes.map_or(0.0, |m| m.craft * c.crafts as f64) + at(reagents + 1.0);
                let step = Step { gold: c.cash / n as Copper, minutes: lot_minutes / n as f64, value: Sample(sample.0.iter().map(|v| v / n as f64).collect()) };
                actions.push(Action {
                    kind: ActionKind::Craft,
                    item_id: c.product_id,
                    key: format!("craft:{}", c.spell_id),
                    name: c.product_name.clone(),
                    steps: vec![step; n],
                    evidence: if ranged { Evidence::Market } else { Evidence::FirstEstimate },
                    cases,
                });
                let per_craft = c.units / f64::from(c.crafts.max(1));
                extra.push(Extra { wanted: u64::from(c.crafts), limit: c.limit, share_cap: c.share_cap, next_sells: c.next_sells, spell_id: c.spell_id, posts: 1, buys: reagents as u32, speed: None, duration: None, sell: c.sell_time.map(|t| (t, per_craft)), label: None });
            }
        }
        // 2. The bargains of the house, unit by unit.
        if let Ok(tv) = self.trading(market, Some(wealth.max(1)), now) {
            let db = self.db();
            let book = crate::analysis::book_for(&db, &settings, market)?.map(|(_, b)| b);
            drop(db);
            if let Some(book) = book {
                for f in tv.flips.iter().filter(|f| f.quantity > 0).take(MAX_FLIPS) {
                    let (o, s) = capital_core::outcome::flip_outcome(&book, &price, f, &draws);
                    let q = f.quantity as usize;
                    let sample = s.unwrap_or_else(|| point(f.total_profit as f64));
                    let step = Step { gold: f.total_cost / q as Copper, minutes: at(2.0) / q as f64, value: Sample(sample.0.iter().map(|v| v / q as f64).collect()) };
                    actions.push(Action { kind: ActionKind::Flip, item_id: f.item_id, key: format!("flip:{}", f.item_id), name: f.name.clone(), steps: vec![step; q], evidence: o.evidence, cases: o.cases });
                    extra.push(Extra { wanted: f.quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts: 1, buys: 1, speed: None, duration: None, sell: None, label: None });
                }
                // Goods from a merchant of the character's side, sold at
                // auction: unit by unit as a bargain, the sale drawn the
                // same way.
                let side = character.as_ref().map(|c| c.faction.clone());
                let of_side = |r: &&capital_core::merchant::MerchantResale| match (&side, r.faction.as_deref()) {
                    (Some(want), Some(seen)) if !seen.is_empty() => seen.eq_ignore_ascii_case(want),
                    _ => true,
                };
                for r in tv.merchant_resales.iter().filter(of_side).filter(|r| r.quantity > 0).take(MAX_FLIPS) {
                    let (o, s) = capital_core::outcome::flip_outcome(&book, &price, &resale_as_flip(r), &draws);
                    let q = r.quantity as usize;
                    let sample = s.unwrap_or_else(|| point(r.profit as f64));
                    let step = Step { gold: r.cost / q as Copper, minutes: at(2.0) / q as f64, value: Sample(sample.0.iter().map(|v| v / q as f64).collect()) };
                    actions.push(Action { kind: ActionKind::Flip, item_id: r.item_id, key: format!("resale:{}:{}", r.item_id, r.npc_id), name: r.name.clone(), steps: vec![step; q], evidence: o.evidence, cases: o.cases });
                    extra.push(Extra { wanted: r.quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts: 1, buys: 1, speed: None, duration: None, sell: None, label: Some("resale") });
                }
                // Gear to disenchant, for a character whose Enchanting can.
                let skill = character.as_ref().and_then(crate::analysis::enchanting_skill);
                for d in tv.disenchant_deals.iter().filter(|d| d.quantity > 0 && skill.is_some_and(|s| s >= d.skill)).take(MAX_FLIPS) {
                    let (o, s) = disenchant_outcome(&book, &price, d, &draws);
                    let q = d.quantity as usize;
                    let sample = s.unwrap_or_else(|| point(d.profit as f64));
                    let posts = d.results.len().max(1) as u32;
                    let step = Step { gold: d.cost / q as Copper, minutes: at(1.0 + f64::from(posts)) / q as f64, value: Sample(sample.0.iter().map(|v| v / q as f64).collect()) };
                    actions.push(Action { kind: ActionKind::Flip, item_id: d.item_id, key: format!("disenchant:{}", d.item_id), name: d.name.clone(), steps: vec![step; q], evidence: o.evidence, cases: o.cases });
                    extra.push(Extra { wanted: d.quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts, buys: 1, speed: None, duration: None, sell: None, label: Some("disenchant") });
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
            extra.push(Extra { wanted: o.quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts: 1, buys: 1, speed: None, duration: None, sell: None, label: None });
        }
        // 4. The sales from stock: what each adds over a merchant's price.
        // The units the plan's crafts take from stock are the crafts': they
        // are not sold as well.
        let taken: std::collections::HashMap<u32, u64> = plan.as_ref().map(|p| p.from_stock.iter().copied().collect()).unwrap_or_default();
        let stock = self.stock_advice_except(market, now, &taken).unwrap_or_default();
        {
            let db = self.db();
            let book = crate::analysis::book_for(&db, &settings, market)?.map(|(_, b)| b);
            drop(db);
            if let Some(book) = book {
                for a in stock.iter().filter(|a| a.action == "sell") {
                    // (The units the crafts take are left out of the advice.)
                    let quantity = a.quantity;
                    if quantity == 0 {
                        continue;
                    }
                    let share = quantity as f64 / a.quantity.max(1) as f64;
                    let vendor = a.vendor_value.unwrap_or(0) as f64 * share;
                    let (o, s) = capital_core::outcome::sale_outcome(&book, &price, a.item_id, quantity, &draws);
                    let sample = s.unwrap_or_else(|| point(a.sell_net.unwrap_or(0) as f64 * share));
                    let step = Step { gold: 0, minutes: at(1.0), value: Sample(sample.0.iter().map(|v| v - vendor).collect()) };
                    actions.push(Action { kind: ActionKind::Sell, item_id: a.item_id, key: format!("sell:{}", a.item_id), name: a.name.clone(), steps: vec![step], evidence: o.evidence, cases: o.cases });
                    extra.push(Extra { wanted: quantity, limit: None, share_cap: 0, next_sells: None, spell_id: 0, posts: 1, buys: 0, speed: a.speed.clone(), duration: a.duration, sell: None, label: None });
                }
            }
        }

        // The plan shown before today, kept unless the new one is worth
        // the change.
        let prev_key = format!("{PREVIOUS}:{}:{}", market.id(), character.as_ref().map(|c| c.id.as_str()).unwrap_or(""));
        let day = now.div_euclid(DAY);
        let previous: Option<Vec<(String, usize)>> = self
            .db()
            .setting(&prev_key)?
            .and_then(|j| serde_json::from_str::<(i64, Vec<(String, usize)>)>(&j).ok())
            .filter(|(d, _)| *d == day)
            .map(|(_, l)| l);
        let limits = Limits { cash, minutes: time_limit, wealth };
        let a = allocate(&actions, &limits, risk, previous.as_deref());
        let lines_shown: Vec<(String, usize)> = a.lines.iter().map(|l| (actions[l.action].key.clone(), l.steps)).collect();
        if shown {
            if let Ok(j) = serde_json::to_string(&(day, &lines_shown)) {
                self.db().set_setting(&prev_key, &j)?;
            }
        }

        let mut outcome = a.outcome(&actions);
        // The player's own results behind the range of the crafts.
        if outcome.evidence.ranged() && a.lines.iter().any(|l| actions[l.action].kind == ActionKind::Craft) {
            outcome.own = self.tuning(now)?.own_evidence();
        }
        let total_mean = outcome.mean as f64;
        let mut lines = Vec::new();
        let (mut buys, mut crafts, mut posts) = (0u32, 0u32, 0u32);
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
            // How long the line's own crafts take to sell.
            let sell = x.sell.map(|(t, per_craft)| crate::analysis::sell_time_words(&settings, &t, quantity as f64 * per_craft, &origin));
            let why_text = match (x.label, stop) {
                (Some(label), Stop::Whole) => deal_why(&settings, label, &line_outcome),
                _ => why(&settings, act.kind, stop, x.limit, quantity, x.wanted, x.share_cap, x.next_sells, x.sell.as_ref().map(|s| &s.0), &line_outcome, x.speed.as_deref(), x.duration),
            };
            lines.push(TodayLine {
                kind: x.label.unwrap_or(act.kind.as_str()).into(),
                key: act.key.clone(),
                item_id: act.item_id,
                spell_id: x.spell_id,
                name: act.name.clone(),
                quantity,
                wanted: x.wanted,
                gold: l.gold,
                minutes: minutes.map(|_| l.minutes),
                why: why_text,
                outcome: line_outcome,
                stop: stop.as_str().into(),
                limit: x.limit.map(|q| q.as_str().into()),
                share_cap: x.share_cap,
                next_sells: x.next_sells,
                sell_days: sell.as_ref().map(|s| s.0).filter(|d| d.is_finite()),
                sell_text: sell.map(|s| s.1),
                duration: x.duration,
                speed: x.speed.clone(),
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
        for name in behind {
            left_out.push(TodayLeftOut {
                kind: "craft".into(),
                item_id: 0,
                name,
                why_code: "behind".into(),
                why: {
                    let wait = crate::analysis::wait_words(&settings);
                    t(&format!("Aspetterebbe {wait} dietro quelli già in vendita."), &format!("It would wait {wait} behind the units already on sale."))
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
            .map(|l| t(&format!("Metà del guadagno di oggi dipende dal prezzo di {}.", l.name), &format!("Half of today's gain rests on the price of {}.", l.name)));
        let plan_minutes = minutes.map(|_| a.minutes);
        let per_hour = match (plan_minutes, outcome.p50) {
            (Some(m), Some(mid)) if m > 0.0 => Some((mid as f64 * 60.0 / m).round() as Copper),
            _ => None,
        };
        let headline = headline(&settings, &outcome, lines.len());
        let evidence_text = if lines.is_empty() {
            let prices = self.db().latest_snapshot_info(market)?.is_some_and(|i| i.quote_count > 0);
            empty_text(&settings, prices, character.is_some())
        } else {
            evidence_text(&settings, &outcome, bands.at.is_some())
        };
        let counts_text = counts_text(&settings, buys, crafts, posts);
        let gold_worth = matches!(a.binding, Binding::Gold | Binding::Both).then(|| (a.shadow_gold * 1_000_000.0).round() as Copper);
        let hour_worth = matches!(a.binding, Binding::Time | Binding::Both).then(|| (a.shadow_minute * 60.0).round() as Copper);
        Ok(TodayPlan {
            market: market.id(),
            character: character.as_ref().map(|c| c.name.clone()),
            headline,
            evidence_text,
            per_hour,
            minutes: plan_minutes,
            minutes_measured: minutes.is_some(),
            buys,
            crafts,
            posts,
            counts_text,
            cash,
            gold: a.gold,
            lines,
            left_out,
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
        })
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

/// [`headline`] in a language (`it` or `en`).
pub fn headline_in(language: &str, o: &Outcome, lines: usize) -> String {
    let it = language == "it";
    if lines == 0 {
        return if it { "Oggi: niente da fare".to_string() } else { "Today: nothing to do".to_string() };
    }
    match (o.p10, o.p50, o.p90) {
        (Some(lo), Some(mid), Some(hi)) => {
            let (lo, mid, hi) = (whole_gold(lo), whole_gold(mid), whole_gold(hi));
            if it {
                format!("Oggi circa {mid} g (tra {lo} e {hi})")
            } else {
                format!("Today: about {mid}g ({lo} to {hi})")
            }
        }
        _ => {
            let mean = whole_gold(o.mean);
            if it {
                format!("Oggi circa {mean} g (senza fascia)")
            } else {
                format!("Today: about {mean}g (no range)")
            }
        }
    }
}

/// Why a plan has no line, under its head line: what is missing (the
/// prices of this house, the character), else that nothing earns enough
/// with the gold and time there are. Never "nothing to do" while data is
/// missing: the page points to the first steps.
pub fn empty_text(settings: &Settings, prices: bool, character: bool) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    match (prices, character) {
        (false, false) => t("mancano i prezzi e il tuo personaggio", "the prices and your character are missing"),
        (false, true) => t("mancano i prezzi di questa casa d'aste", "this auction house's prices are missing"),
        (true, false) => t("manca il tuo personaggio: entra in gioco con l'addon e scrivi /reload", "your character is missing: log in with the addon and type /reload"),
        (true, true) => t("con l'oro e il tempo che hai, oggi niente rende abbastanza", "with the gold and time you have, nothing earns enough today"),
    }
}

/// What the plan takes, until the player's minutes are measured: `6
/// acquisti, 1 creazione, 6 aste` (`6 purchases, 1 craft, 6 auctions`).
pub fn counts_text(settings: &Settings, buys: u32, crafts: u32, posts: u32) -> String {
    let n = |k: u32, one_it: &str, many_it: &str, one_en: &str, many_en: &str| {
        let (one, many) = if settings.language == "it" { (one_it, many_it) } else { (one_en, many_en) };
        format!("{k} {}", if k == 1 { one } else { many })
    };
    [n(buys, "acquisto", "acquisti", "purchase", "purchases"), n(crafts, "creazione", "creazioni", "craft", "crafts"), n(posts, "asta", "aste", "auction", "auctions")].join(", ")
}

fn evidence_text(settings: &Settings, o: &Outcome, measured: bool) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    if o.evidence.ranged() && o.own.level != capital_core::outcome::OwnLevel::None {
        return o.own.words(settings.language == "it");
    }
    match o.evidence {
        Evidence::Market => t(&format!("stima iniziale (prezzi del mercato, {} lotti passati)", o.cases), &format!("first estimate (market prices, {} past batches)", o.cases)),
        Evidence::CannotEstimate => t("nessuna fascia: una riga è in una classe di prezzi che qui non regge la prova (non stimabile)", "no range: a line is in a class of prices that fails its test here (cannot be estimated)"),
        Evidence::NotMeasured => t("nessuna fascia: vendite non misurate", "no range: sales not measured"),
        Evidence::FirstEstimate if !measured => t("la fascia arriva dopo due settimane di prezzi salvati", "the range comes after two weeks of saved prices"),
        Evidence::FirstEstimate => t("i prezzi salvati non bastano ancora per una fascia", "the saved prices are not enough for a range yet"),
    }
}

fn left_out_why(settings: &Settings, stop: Stop, share: f64) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    match stop {
        Stop::ItemCap => t(&format!("Sarebbe il {:.0}% del tuo oro su un oggetto solo.", share * 100.0), &format!("It would be {:.0}% of your gold on one item.", share * 100.0)),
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
        (_, Stop::Cash) => t(&format!("{quantity} e non {wanted}: finito l'oro."), &format!("{quantity}, not {wanted}: the gold ran out.")),
        (_, Stop::Time) => t(&format!("{quantity} e non {wanted}: finito il tempo."), &format!("{quantity}, not {wanted}: the time ran out.")),
        (_, Stop::ItemCap) => t(&format!("{quantity} e non {wanted}: troppo oro su un oggetto solo."), &format!("{quantity}, not {wanted}: too much of your gold on one item.")),
        (_, Stop::Value) => t(&format!("{quantity} e non {wanted}: di più non rende per quanto rischia."), &format!("{quantity}, not {wanted}: more does not earn enough for what it risks.")),
        (ActionKind::Craft, Stop::Whole) => match limit {
            Some(QuantityLimit::Liquidity) => {
                let n = next_sells.map(capital_core::outcome::tenths).unwrap_or(0);
                let cap = share_cap.max(quantity as u32);
                t(
                    &format!("{quantity} e non {cap}: il successivo si vende {n} volte su 10 e non copre i materiali."),
                    &format!("{quantity}, not {cap}: the next one sells {n} times in 10 and does not cover its materials."),
                )
            }
            Some(QuantityLimit::Share) => t(&format!("{quantity}: la tua quota ({share}%) di un giorno di vendite."), &format!("{quantity}: your share ({share}%) of a day's sales.")),
            Some(QuantityLimit::Cash) => t(&format!("{quantity}: finito l'oro."), &format!("{quantity}: the gold ran out.")),
            Some(QuantityLimit::Price) => t(&format!("{quantity}: di più renderebbe meno, il prezzo scende con quante ne metti in vendita."), &format!("{quantity}: more would earn less, the price falls with the units you list.")),
            Some(QuantityLimit::Max) => t(&format!("{quantity}: il massimo di creazioni per ricetta."), &format!("{quantity}: the most crafts a recipe may have.")),
            Some(QuantityLimit::Cooldown) => t("1: c'è un tempo di ricarica.", "1: it has a cooldown."),
            Some(QuantityLimit::Materials) => t(&format!("{quantity}: non ci sono altri materiali in vendita."), &format!("{quantity}: no more materials on sale.")),
            Some(QuantityLimit::SupplyAhead) => {
                let wait = crate::analysis::wait_words(settings);
                match sell {
                    Some(s) => {
                        let (on_sale, sold) = (s.ahead + s.held, s.sold_per_day.round());
                        t(
                            &format!("{quantity}: di più aspetterebbe {wait} dietro i {on_sale} già in vendita ({sold:.0} al giorno)."),
                            &format!("{quantity}: more would wait {wait} behind the {on_sale} already on sale ({sold:.0} sold a day)."),
                        )
                    }
                    None => t(&format!("{quantity}: di più aspetterebbe {wait} dietro quelli già in vendita."), &format!("{quantity}: more would wait {wait} behind the units already on sale.")),
                }
            }
            None => String::new(),
        },
        (ActionKind::Flip, Stop::Whole) => match o.loss_tenths() {
            Some(n) => {
                let odds = times_in_ten(settings, n);
                t(&format!("Compra e rivendi: perde {odds}."), &format!("Buy and resell: loses {odds}."))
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
    let t = |it: &str, en: &str| tr(settings, it, en);
    let (it, en) = match label {
        "resale" => ("Compra dal mercante, rivendi all'asta", "Buy from the merchant, sell at auction"),
        _ => ("Compra all'asta e disincanta", "Buy at auction and disenchant"),
    };
    match o.loss_tenths() {
        Some(n) => {
            let odds = times_in_ten(settings, n);
            t(&format!("{it}: perde {odds}."), &format!("{en}: loses {odds}."))
        }
        None if label == "disenchant" => t(&format!("{it}: il valore è una media."), &format!("{en}: the value is an average.")),
        None => t(&format!("{it}."), &format!("{en}.")),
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
pub(crate) fn times_in_ten(settings: &Settings, n: u8) -> String {
    match n {
        0 => tr(settings, "meno di una volta su 10", "less than once in 10"),
        1 => tr(settings, "1 volta su 10", "1 time in 10"),
        10.. => tr(settings, "più di 9 volte su 10", "more than 9 times in 10"),
        n => tr(settings, &format!("{n} volte su 10"), &format!("{n} times in 10")),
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
    fn an_empty_plan_says_what_is_missing_never_nothing_to_do() {
        let it = Settings { language: "it".into(), ..Default::default() };
        let en = Settings::default();
        assert_eq!(empty_text(&it, false, false), "mancano i prezzi e il tuo personaggio");
        assert_eq!(empty_text(&en, false, false), "the prices and your character are missing");
        assert_eq!(empty_text(&it, false, true), "mancano i prezzi di questa casa d'aste");
        assert_eq!(empty_text(&it, true, false), "manca il tuo personaggio: entra in gioco con l'addon e scrivi /reload");
        assert_eq!(empty_text(&en, true, true), "with the gold and time you have, nothing earns enough today");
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
