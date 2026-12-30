//! The "terminal" read-outs of the home screen: profession cooldowns, gold
//! earned today, the market's trend, and the price references of one item.

use std::collections::{BTreeMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::crafting::{evaluate_with, Makers};
use capital_core::ledger::EntryKind;
use capital_core::market::{House, MarketKey};
use capital_core::money::Copper;
use capital_core::recipe::Recipe;
use capital_core::stats::PricePoint;
use capital_core::{ItemId, Timestamp, DAY};

use crate::analysis::{book_for, offered_recipes};
use crate::{Engine, Result};

/// Items with fewer sales a day are left out of the trend (too noisy).
const TREND_MIN_SOLD: f64 = 3.0;
/// ... and so are items with fewer units listed.
const TREND_MIN_LISTED: u64 = 10;
/// Moves beyond +200 % in a day are thin-market artefacts (the only cheap
/// listing sold, a mis-post), not a trend: left out.
const TREND_MAX_MOVE: f64 = 200.0;
/// ... and so are falls beyond −90 %: a traded item does not lose nine
/// tenths of its value in a day, a single listing at a wrong price does.
const TREND_MAX_FALL: f64 = 90.0;
/// Moves within ±3 % count as stable.
const TREND_BAND: f64 = 3.0;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CooldownView {
    pub character_id: String,
    pub character: String,
    pub spell_id: u32,
    pub name: String,
    pub cooldown_secs: Option<u32>,
    /// When it is ready again; `None` when never seen on cooldown (it is
    /// then assumed ready).
    pub ready_at: Option<Timestamp>,
    pub ready: bool,
    /// Expected profit of one craft in the active market.
    pub profit: Option<Copper>,
    /// `cooldown_secs` is the table of known cooldowns' (an estimate), not
    /// the game's own reading.
    #[serde(default)]
    pub estimated: bool,
    /// What the cooldown is worth a day: one craft's profit over its
    /// length ([`per_day`]).
    #[serde(default)]
    pub per_day: Option<Copper>,
}

/// The setting that keeps how long each profession cooldown lasts, as the
/// game said it (`{ spell: seconds }`, from the addon's `cdlen`).
const COOLDOWN_LENGTHS: &str = "cooldowns.length";

/// Keeps the cooldowns' lengths the game gave (the latest reading of each).
pub(crate) fn keep_cooldown_lengths(db: &capital_store::Store, lengths: &BTreeMap<u32, u32>) -> Result<()> {
    let mut all = cooldown_lengths(db)?;
    all.extend(lengths.iter().map(|(k, v)| (*k, *v)));
    let json = serde_json::to_string(&all).map_err(|e| crate::EngineError::Invalid(e.to_string()))?;
    Ok(db.set_setting(COOLDOWN_LENGTHS, &json)?)
}

/// The cooldowns' lengths the game gave, by spell.
pub(crate) fn cooldown_lengths(db: &capital_store::Store) -> Result<BTreeMap<u32, u32>> {
    Ok(db.setting(COOLDOWN_LENGTHS)?.and_then(|j| serde_json::from_str(&j).ok()).unwrap_or_default())
}

/// How long a recipe's cooldown lasts, and whether that is an estimate:
/// the game's own reading when the addon caught one starting (`read`),
/// else the recipe's, from the table of known cooldowns
/// ([`capital_core::recipe::known_cooldown`]), an estimate. Of recipes that
/// share one, the known length first: the game gives them all that of the
/// one made (an elemental transmute read as Arcanite's two days). `None`: no
/// length known.
pub fn cooldown_length(recipe: &Recipe, read: &BTreeMap<u32, u32>) -> Option<(u32, bool)> {
    if let Some(secs) = recipe.shared_cooldown().and_then(|_| recipe.cooldown()) {
        return Some((secs, true));
    }
    if let Some(secs) = std::iter::once(recipe.spell_id).chain(recipe.aliases.iter().copied()).find_map(|id| read.get(&id)) {
        return Some((*secs, false));
    }
    recipe.cooldown().map(|c| (c, true))
}

/// What a cooldown is worth a day: one craft's profit over the cooldown's
/// length, a day at least (a plan makes one craft of it a day).
pub fn per_day(profit: Copper, secs: u32) -> Copper {
    (profit as f64 * DAY as f64 / f64::from(secs).max(DAY as f64)).round() as Copper
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct GoldToday {
    /// Gold of all characters at the start of the day (as logged).
    pub start: Copper,
    pub now: Copper,
    pub change: Copper,
    /// Auction sales (net of the cut) and purchases recorded today.
    pub sales: Copper,
    pub purchases: Copper,
    /// Characters whose gold was logged today or before.
    pub characters: u32,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TrendMover {
    pub item_id: ItemId,
    pub name: String,
    pub change_24h: f64,
    pub market_value: Copper,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct MarketTrend {
    pub rising: u32,
    pub falling: u32,
    pub stable: u32,
    /// Median 24 h change of the liquid items, weighted by daily turnover,
    /// percent.
    pub index_change_24h: Option<f64>,
    pub gainers: Vec<TrendMover>,
    pub losers: Vec<TrendMover>,
}

/// One reference price of an item: `kind` is a stable key the front-end
/// translates (`min`, `market`, `median_listed`, `median_24h`, `median_7d`,
/// `house_alliance`, `house_horde`, `house_neutral`, `vendor_sell`,
/// `vendor_buy`).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PriceRef {
    pub kind: String,
    pub value: Copper,
}

/// Median of the values; `None` when empty.
fn median(mut v: Vec<i64>) -> Option<i64> {
    if v.is_empty() {
        return None;
    }
    v.sort_unstable();
    let n = v.len();
    Some(if n % 2 == 1 { v[n / 2] } else { (v[n / 2 - 1] + v[n / 2]) / 2 })
}

/// Weighted median of `(value, weight)` pairs.
pub(crate) fn weighted_median(mut v: Vec<(f64, f64)>) -> Option<f64> {
    v.retain(|(x, w)| x.is_finite() && w.is_finite() && *w > 0.0);
    if v.is_empty() {
        return None;
    }
    v.sort_by(|a, b| a.0.total_cmp(&b.0));
    let half = v.iter().map(|(_, w)| w).sum::<f64>() / 2.0;
    let mut acc = 0.0;
    for (x, w) in &v {
        acc += w;
        if acc >= half {
            return Some(*x);
        }
    }
    v.last().map(|(x, _)| *x)
}

/// 24 h change from a price series, percent: the median of the last day
/// against the median of the day before, so one odd snapshot moves nothing.
/// Without points the day before, the last one before it.
pub(crate) fn change_from_series(pts: &[PricePoint], now: Timestamp) -> Option<f64> {
    let last = median(pts.iter().filter(|p| p.at > now - DAY && p.at <= now).map(|p| p.price).collect())?;
    let base = median(pts.iter().filter(|p| p.at > now - 2 * DAY && p.at <= now - DAY).map(|p| p.price).collect())
        .or_else(|| pts.iter().rev().find(|p| p.at <= now - DAY).map(|p| p.price))?;
    (base > 0).then_some((last as f64 / base as f64 - 1.0) * 100.0)
}

/// Gold at `at` from a log `(time, copper)` sorted by time: the last point
/// at or before it, else the first one after.
fn money_at(log: &[(Timestamp, Copper)], at: Timestamp) -> Option<Copper> {
    log.iter().rev().find(|(t, _)| *t <= at).or_else(|| log.first()).map(|(_, m)| *m)
}

impl Engine {
    /// Recipes with a cooldown known by each character: ready ones first.
    pub fn cooldowns(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<CooldownView>> {
        let settings = self.settings()?;
        let db = self.db();
        let recipes = offered_recipes(&db, &settings)?;
        let book = book_for(&db, &settings, market)?;
        let read = cooldown_lengths(&db)?;
        let mut out = Vec::new();
        for c in db.characters()? {
            let known = c.known_recipe_set();
            let makers = Makers::new(&recipes, [known.clone()]);
            let mut seen: HashSet<u32> = HashSet::new();
            for r in recipes.iter().filter(|r| r.has_cooldown() && r.is_known_by(&known)) {
                let ready_at = std::iter::once(r.spell_id).chain(r.aliases.iter().copied()).find_map(|id| c.cooldowns.get(&id).copied());
                seen.extend(std::iter::once(r.spell_id).chain(r.aliases.iter().copied()));
                let length = cooldown_length(r, &read);
                // A craft whose materials all have a price, or no profit.
                let profit = book.as_ref().and_then(|(_, b)| evaluate_with(b, r, true, &settings.crafting, Some(&makers), None)).filter(|e| e.complete).map(|e| e.profit);
                out.push(CooldownView {
                    character_id: c.id.clone(),
                    character: c.name.clone(),
                    spell_id: r.spell_id,
                    name: r.name.clone(),
                    cooldown_secs: length.map(|l| l.0),
                    ready: ready_at.map(|t| t <= now).unwrap_or(true),
                    ready_at,
                    profit,
                    estimated: length.is_some_and(|l| l.1),
                    per_day: profit.zip(length).map(|(p, (secs, _))| per_day(p, secs)),
                });
            }
            // Cooldowns the client reported for recipes missing from the
            // catalogue.
            for (id, at) in c.cooldowns.iter().filter(|(id, _)| !seen.contains(id)) {
                out.push(CooldownView {
                    character_id: c.id.clone(),
                    character: c.name.clone(),
                    spell_id: *id,
                    name: format!("#{id}"),
                    cooldown_secs: None,
                    ready_at: Some(*at),
                    ready: *at <= now,
                    profit: None,
                    estimated: false,
                    per_day: None,
                });
            }
        }
        out.sort_by(|a, b| {
            b.ready
                .cmp(&a.ready)
                .then_with(|| a.ready_at.unwrap_or(0).cmp(&b.ready_at.unwrap_or(0)))
                .then_with(|| b.profit.unwrap_or(i64::MIN).cmp(&a.profit.unwrap_or(i64::MIN)))
        });
        Ok(out)
    }

    /// Gold earned since `day_start` (the front-end's local midnight).
    pub fn gold_today(&self, day_start: Timestamp, now: Timestamp) -> Result<GoldToday> {
        let db = self.db();
        let mut g = GoldToday::default();
        for c in db.characters()?.iter().filter(|c| !c.profile_only()) {
            g.now += c.money;
            let start = money_at(&c.money_log, day_start).unwrap_or(c.money);
            g.start += start;
            if !c.money_log.is_empty() {
                g.characters += 1;
            }
        }
        g.change = g.now - g.start;
        for e in db.ledger(day_start, now)? {
            match e.kind {
                EntryKind::Sale => g.sales += e.amount,
                EntryKind::Purchase => g.purchases += -e.amount,
                _ => {}
            }
        }
        Ok(g)
    }

    /// Gold of all characters over time (from the addon's money log), at
    /// most `max_points` points, oldest first.
    pub fn gold_history(&self, since: Timestamp, now: Timestamp, max_points: usize) -> Result<Vec<(Timestamp, Copper)>> {
        let chars: Vec<_> = self.db().characters()?.into_iter().filter(|c| !c.profile_only()).collect();
        let mut times: Vec<Timestamp> = chars.iter().flat_map(|c| c.money_log.iter().map(|(t, _)| *t)).filter(|t| *t >= since && *t <= now).collect();
        if times.is_empty() {
            return Ok(Vec::new());
        }
        times.push(now);
        times.sort_unstable();
        times.dedup();
        let step = times.len().div_ceil(max_points.max(2));
        let mut picked: Vec<Timestamp> = times.iter().step_by(step.max(1)).copied().collect();
        if picked.last() != times.last() {
            picked.push(*times.last().expect("not empty"));
        }
        Ok(picked
            .into_iter()
            .map(|t| {
                let total = chars
                    .iter()
                    .map(|c| if t >= now { c.money } else { money_at(&c.money_log, t).unwrap_or(c.money) })
                    .sum();
                (t, total)
            })
            .collect())
    }

    /// How the liquid part of the market moved over 24 hours.
    pub fn market_trend(&self, market: &MarketKey, now: Timestamp) -> Result<MarketTrend> {
        let settings = self.settings()?;
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else { return Ok(MarketTrend::default()) };
        let month = crate::analysis::month_of(&db, market, now)?;
        let mut t = MarketTrend::default();
        let mut weighted = Vec::new();
        let mut movers = Vec::new();
        for q in book.quotes().filter(|q| q.is_base()) {
            let sold = q.sold_per_day.unwrap_or(0.0);
            if sold < TREND_MIN_SOLD || q.quantity < TREND_MIN_LISTED || q.market_value <= 0 {
                continue;
            }
            // Our own market-value history first (robust); the source's
            // figure (often the change of the minimum price) only without it.
            let Some(change) = month.get(&q.item_id).and_then(|pts| change_from_series(crate::analysis::from(pts, now - 2 * DAY), now)).or(q.change_24h) else { continue };
            if !change.is_finite() || !(-TREND_MAX_FALL..=TREND_MAX_MOVE).contains(&change) {
                continue;
            }
            match change {
                c if c > TREND_BAND => t.rising += 1,
                c if c < -TREND_BAND => t.falling += 1,
                _ => t.stable += 1,
            }
            weighted.push((change, q.market_value as f64 * sold));
            movers.push(TrendMover { item_id: q.item_id, name: book.name(q.item_id), change_24h: change, market_value: q.market_value });
        }
        t.index_change_24h = weighted_median(weighted);
        movers.sort_by(|a, b| b.change_24h.total_cmp(&a.change_24h));
        t.gainers = movers.iter().filter(|m| m.change_24h > TREND_BAND).take(5).cloned().collect();
        t.losers = movers.iter().rev().filter(|m| m.change_24h < -TREND_BAND).take(5).cloned().collect();
        Ok(t)
    }

    /// Every reference price of an item: the live book, recent medians,
    /// the other auction houses of the same region and ruleset, vendors.
    pub fn price_references(&self, market: &MarketKey, item_id: ItemId, now: Timestamp) -> Result<Vec<PriceRef>> {
        let settings = self.settings()?;
        let db = self.db();
        let mut refs = Vec::new();
        let mut push = |kind: &str, value: Option<Copper>| {
            if let Some(v) = value.filter(|v| *v > 0) {
                refs.push(PriceRef { kind: kind.into(), value: v });
            }
        };
        if let Some((_, book)) = book_for(&db, &settings, market)? {
            if let Some(q) = book.quote(item_id) {
                push("min", Some(q.min_buyout));
                push("market", Some(q.market_value));
                push("median_listed", Some(q.median));
            }
        }
        // The medians count only the days of the item's price level, when a
        // hotfix moved it (`crate::hotfix`).
        let info = db.item(item_id)?;
        let regimes = capital_core::hotfix::Regimes::resolve(crate::hotfix::calendar(), Some(market.region.as_str()), info.iter());
        let history = db.history(market, item_id, regimes.since(item_id, now - 7 * DAY, now))?;
        push("median_24h", median(history.iter().filter(|h| h.at > now - DAY).map(|h| h.market_value).collect()));
        push("median_7d", median(history.iter().map(|h| h.market_value).collect()));
        for house in House::ALL.into_iter().filter(|h| *h != market.house) {
            let other = market.with_house(house);
            let quote = db
                .latest_snapshot(&other)?
                .filter(|s| now - s.taken_at <= 2 * DAY)
                .and_then(|s| s.quotes.into_iter().find(|q| q.item_id == item_id && q.is_base()));
            push(&format!("house_{}", house.as_str()), quote.map(|q| q.market_value));
        }
        if let Some(item) = info {
            push("vendor_sell", item.vendor_sell);
            push("vendor_buy", item.vendor_buy);
        }
        Ok(refs)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    use capital_sources::http::MockClient;

    #[test]
    fn helpers() {
        assert_eq!(median(vec![]), None);
        assert_eq!(median(vec![5, 1, 3]), Some(3));
        assert_eq!(median(vec![4, 1, 3, 2]), Some(2));
        assert_eq!(weighted_median(vec![(1.0, 1.0), (10.0, 5.0), (-4.0, 1.0)]), Some(10.0));
        assert_eq!(weighted_median(vec![(1.0, 0.0)]), None);
        let log = [(100, 10), (200, 20), (300, 30)];
        assert_eq!(money_at(&log, 250), Some(20));
        assert_eq!(money_at(&log, 50), Some(10), "first point when the log starts later");
        assert_eq!(money_at(&[], 50), None);
        let pts = [PricePoint { at: 0, price: 100 }, PricePoint { at: DAY + 10, price: 110 }];
        assert!((change_from_series(&pts, DAY + 20).unwrap() - 10.0).abs() < 1e-9);
        assert_eq!(change_from_series(&pts, 3 * DAY), None, "stale");
        // One odd snapshot on either day moves nothing.
        let spiky = [
            PricePoint { at: 10, price: 100 },
            PricePoint { at: 20, price: 99_000 },
            PricePoint { at: 30, price: 100 },
            PricePoint { at: DAY + 40, price: 110 },
            PricePoint { at: DAY + 50, price: 1 },
            PricePoint { at: DAY + 60, price: 110 },
        ];
        assert!((change_from_series(&spiky, DAY + 70).unwrap() - 10.0).abs() < 1e-9);
    }

    #[test]
    fn a_cooldowns_length_its_worth_a_day_and_the_ones_that_share_it() {
        let recipe = |spell_id: u32, name: &str, cd: Option<u32>| Recipe {
            spell_id,
            name: name.into(),
            profession: "alchemy".into(),
            product_id: 1,
            yield_min: 1,
            yield_max: 1,
            reagents: vec![],
            recipe_item_id: None,
            taught_by: vec![],
            skill_required: None,
            cooldown_secs: cd,
            aliases: vec![],
        };
        let moon = recipe(18_560, "Mooncloth", capital_core::recipe::known_cooldown("Mooncloth"));
        let none = BTreeMap::new();
        assert_eq!(cooldown_length(&moon, &none), Some((342_000, true)), "the table's: an estimate");
        let read: BTreeMap<u32, u32> = [(18_560, 345_600)].into_iter().collect();
        assert_eq!(cooldown_length(&moon, &read), Some((345_600, false)), "the game's own reading");
        assert_eq!(cooldown_length(&recipe(1, "Elixir", None), &none), None);
        // A shared cooldown is read as long as that of the transmute made.
        let read: BTreeMap<u32, u32> = [(17_561, 169_200), (17_187, 169_200)].into_iter().collect();
        assert_eq!(cooldown_length(&recipe(17_561, "Transmute: Earth to Water", None), &read).map(|l| l.0), Some(82_800));
        assert_eq!(cooldown_length(&recipe(17_187, "Transmute: Arcanite", None), &read).map(|l| l.0), Some(169_200));
        // 42g 76s a craft every 95 hours: about 10g 80s a day.
        assert_eq!(per_day(427_600, 342_000), 108_025);
        assert_eq!(per_day(10_000, 3_600), 10_000, "an hour's cooldown: one craft a day in a plan");
        let arcanite = recipe(17_187, "Transmute: Arcanite", Some(169_200));
        let water = recipe(17_562, "Transmute: Earth to Water", Some(82_800));
        let gold = recipe(11_479, "Transmute: Iron to Gold", Some(3_600));
        assert!(arcanite.shared_cooldown().is_some() && arcanite.shared_cooldown() == water.shared_cooldown(), "an alchemist's transmutes of a day: one a day");
        assert!(gold.shared_cooldown().is_none() && moon.shared_cooldown().is_none());
    }

    #[test]
    fn demo_read_outs() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();

        let cds = e.cooldowns(&market, now).unwrap();
        assert!(!cds.is_empty(), "the demo knows a cooldown recipe");
        assert!(cds.windows(2).all(|w| w[0].ready >= w[1].ready), "ready first");

        // Gold: the demo character had less gold this morning.
        let mut c = e.characters().unwrap().remove(0);
        let day_start = now - 10 * 3_600;
        c.money_log = vec![(day_start - 3_600, c.money - 50_000), (now - 60, c.money)];
        e.db().upsert_character(&c).unwrap();
        let g = e.gold_today(day_start, now).unwrap();
        assert_eq!(g.change, 50_000);
        assert_eq!(g.characters, 1);
        let h = e.gold_history(now - 7 * DAY, now, 100).unwrap();
        assert_eq!(h.first().unwrap().1, c.money - 50_000);
        assert_eq!(h.last().unwrap(), &(now, c.money));

        let t = e.market_trend(&market, now).unwrap();
        assert!(t.rising + t.falling + t.stable > 0, "{t:?}");
        assert!(t.gainers.iter().all(|m| m.change_24h > TREND_BAND));
        assert!(t.losers.iter().all(|m| m.change_24h < -TREND_BAND));
        assert!(t.gainers.iter().all(|m| m.change_24h <= TREND_MAX_MOVE));
        assert!(t.losers.iter().all(|m| m.change_24h >= -TREND_MAX_FALL));

        let item = e.market_table(&market, "", crate::MarketSort::Turnover, 1, now).unwrap().rows[0].item_id;
        let refs = e.price_references(&market, item, now).unwrap();
        let kinds: Vec<&str> = refs.iter().map(|r| r.kind.as_str()).collect();
        assert!(kinds.contains(&"min") && kinds.contains(&"market") && kinds.contains(&"median_7d"), "{kinds:?}");
        assert!(kinds.iter().any(|k| k.starts_with("house_")), "the demo has the other faction's house: {kinds:?}");
    }
}

/// A gold goal and how far it is: what is left, what a day it takes, and the
/// pace measured on the account's own gold over the last days.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GoldGoal {
    /// Gold of every character now.
    pub current: Copper,
    pub goal: Copper,
    pub deadline: Timestamp,
    pub remaining: Copper,
    pub days_left: f64,
    /// What a day it takes to get there by the deadline.
    pub needed_per_day: Option<Copper>,
    /// The measured pace: the median of the day-by-day changes of the gold
    /// over `pace_days` (None with less than a day of history). The median,
    /// not the first and last day: one large purchase (a mount, a piece of
    /// gear) is one day among seven, not a week's pace.
    pub pace_per_day: Option<Copper>,
    pub pace_days: f64,
    /// When the goal is reached at that pace (None when gold is not rising).
    pub eta: Option<Timestamp>,
    /// The range of the pace: the lower and upper quartile of the day-by-day
    /// changes (three days of history at least).
    #[serde(default)]
    pub pace_low: Option<Copper>,
    #[serde(default)]
    pub pace_high: Option<Copper>,
    /// When the goal is reached at the upper and at the lower pace: the
    /// date as a range (None where that pace is not rising).
    #[serde(default)]
    pub eta_early: Option<Timestamp>,
    #[serde(default)]
    pub eta_late: Option<Timestamp>,
    /// Gold spent on days that fell far below the usual day (a purchase out
    /// of the ordinary), counted beyond the usual day's change and kept out
    /// of the pace.
    #[serde(default)]
    pub one_off_spending: Copper,
    /// What the goal shows: `odds` (the chance, from the account's own
    /// days), `not_measurable` (fewer than three days of the gold record:
    /// no number), `reached`, `past` (the deadline has passed),
    /// `pace_only` (the odds did not pass their gate: the pace above).
    #[serde(default)]
    pub odds: String,
    /// The chance of reaching the goal by the deadline in tenths, "if you
    /// make no extraordinary purchase", and its word (`almost_sure`,
    /// `likely`, `in_the_balance`, `hard`, `very_hard`).
    #[serde(default)]
    pub reach_tenths: Option<u8>,
    #[serde(default)]
    pub reach_word: Option<String>,
    /// When the goal is reached: P10, median, P90 of the simulated paths
    /// (`None`: later than the days followed).
    #[serde(default)]
    pub eta_p10: Option<Timestamp>,
    #[serde(default)]
    pub eta_p50: Option<Timestamp>,
    #[serde(default)]
    pub eta_p90: Option<Timestamp>,
    /// Today's plan beside what the goal needs a day: its band and mean.
    #[serde(default)]
    pub plan_p10: Option<Copper>,
    #[serde(default)]
    pub plan_p50: Option<Copper>,
    #[serde(default)]
    pub plan_p90: Option<Copper>,
    #[serde(default)]
    pub plan_mean: Option<Copper>,
    /// What moves the odds most (`one_more_day`, `long_time`,
    /// `no_reserve`, `three_more_days`) and the odds it gives; none when
    /// nothing moves them by a tenth.
    #[serde(default)]
    pub lever: Option<String>,
    #[serde(default)]
    pub lever_tenths: Option<u8>,
    /// The texts, in the app's language: "7 in 10 · likely"; "You reach
    /// 1,000g by 24 December in about 7 cases in 10, if you make no
    /// extraordinary purchase."; "You need 31g a day; today's plan is
    /// worth about 38 (21 to 52)."; "What counts most: playing one more
    /// day a week (8 in 10)."; and the notes (no trend yet, few days
    /// played, the one-off spending left out).
    #[serde(default)]
    pub headline: String,
    #[serde(default)]
    pub sentence: String,
    #[serde(default)]
    pub need_text: String,
    #[serde(default)]
    pub lever_text: Option<String>,
    #[serde(default)]
    pub notes: Vec<String>,
    /// Whether the plan's value has ten days saved (its trend measured)
    /// and whether the trend entered the odds.
    #[serde(default)]
    pub trend_measured: bool,
    #[serde(default)]
    pub trend_used: bool,
    /// Days of the gold record the odds rest on, and days played among
    /// them.
    #[serde(default)]
    pub history_days: u32,
    #[serde(default)]
    pub played_days: u32,
    /// The one-off spending the odds left out (an outflow that is no
    /// auction trade, beyond three times the typical day).
    #[serde(default)]
    pub goal_one_off: Copper,
}

/// Days of gold history the pace is measured over.
pub const GOAL_PACE_DAYS: i64 = 7;

/// The pace of a gold history `(time, gold)`, oldest first, up to `now`: the
/// changes over each whole day counted back from `now`, their median, lower
/// and upper quartile, and what the days far below the usual one spent
/// beyond it.
fn gold_pace(points: &[(Timestamp, Copper)], now: Timestamp) -> Option<(Copper, Option<(Copper, Copper)>, Copper)> {
    let first = points.first()?.0;
    let at = |t: Timestamp| points.iter().rev().find(|(p, _)| *p <= t).map(|(_, g)| *g);
    let mut changes: Vec<f64> = Vec::new();
    let mut end = now;
    while end - 86_400 >= first {
        if let (Some(b), Some(a)) = (at(end), at(end - 86_400)) {
            changes.push((b - a) as f64);
        }
        end -= 86_400;
    }
    if changes.is_empty() {
        return None;
    }
    changes.sort_by(|a, b| a.total_cmp(b));
    let q = |p: f64| changes[((p * (changes.len() - 1) as f64).round() as usize).min(changes.len() - 1)];
    let median = if changes.len() % 2 == 1 { changes[changes.len() / 2] } else { (changes[changes.len() / 2 - 1] + changes[changes.len() / 2]) / 2.0 };
    let mut dev: Vec<f64> = changes.iter().map(|c| (c - median).abs()).collect();
    dev.sort_by(|a, b| a.total_cmp(b));
    let mad = 1.4826 * dev[dev.len() / 2];
    let far = (3.0 * mad).max(median.abs());
    let one_off: f64 = changes.iter().filter(|c| **c < 0.0 && **c < median - far).map(|c| median - c).sum();
    let range = (changes.len() >= 3).then(|| (q(0.25).round() as Copper, q(0.75).round() as Copper));
    Some((median.round() as Copper, range, one_off.round() as Copper))
}

impl Engine {
    /// A goal against the pace of the account's gold alone: what is left,
    /// what a day it takes, the median pace of the last week and the dates
    /// it gives.
    pub fn gold_pace_goal(&self, goal: Copper, deadline: Timestamp, now: Timestamp) -> Result<GoldGoal> {
        let points = self.gold_history(now - GOAL_PACE_DAYS * 86_400, now, 200)?;
        let current = points.last().map(|p| p.1).unwrap_or(0);
        let remaining = (goal - current).max(0);
        let days_left = ((deadline - now) as f64 / 86_400.0).max(0.0);
        let needed_per_day = (remaining > 0 && days_left > 0.0).then(|| (remaining as f64 / days_left).ceil() as Copper);
        let pace_days = match (points.first(), points.last()) {
            (Some(a), Some(b)) if b.0 - a.0 >= 86_400 => (b.0 - a.0) as f64 / 86_400.0,
            _ => 0.0,
        };
        let pace = if pace_days >= 1.0 { gold_pace(&points, now) } else { None };
        let eta_at = |p: Option<Copper>| match p {
            _ if remaining == 0 => Some(now),
            Some(p) if p > 0 => Some(now + (remaining as f64 / p as f64 * 86_400.0).ceil() as Timestamp),
            _ => None,
        };
        let pace_per_day = pace.map(|p| p.0);
        let (pace_low, pace_high) = (pace.and_then(|p| p.1).map(|r| r.0), pace.and_then(|p| p.1).map(|r| r.1));
        Ok(GoldGoal {
            current,
            goal,
            deadline,
            remaining,
            days_left,
            needed_per_day,
            pace_per_day,
            pace_days,
            eta: eta_at(pace_per_day),
            pace_low,
            pace_high,
            eta_early: eta_at(pace_high),
            eta_late: eta_at(pace_low),
            one_off_spending: pace.map(|p| p.2).unwrap_or(0),
            odds: String::new(),
            reach_tenths: None,
            reach_word: None,
            eta_p10: None,
            eta_p50: None,
            eta_p90: None,
            plan_p10: None,
            plan_p50: None,
            plan_p90: None,
            plan_mean: None,
            lever: None,
            lever_tenths: None,
            headline: String::new(),
            sentence: String::new(),
            need_text: String::new(),
            lever_text: None,
            notes: Vec::new(),
            trend_measured: false,
            trend_used: false,
            history_days: 0,
            played_days: 0,
            goal_one_off: 0,
        })
    }

    /// [`Engine::gold_pace_goal`] with the odds of reaching it
    /// ([`crate::goal`]). Old app builds keep the goal themselves and call
    /// this; new ones keep it in the settings ([`Engine::goal`]).
    pub fn gold_goal(&self, goal: Copper, deadline: Timestamp, now: Timestamp) -> Result<GoldGoal> {
        let mut g = self.gold_pace_goal(goal, deadline, now)?;
        self.fill_goal_odds(&mut g, now)?;
        Ok(g)
    }
}

#[cfg(test)]
mod pace_tests {
    use super::*;

    #[test]
    fn one_large_purchase_does_not_set_the_pace() {
        // A week earning 100g a day, and a 2 000g mount on the fourth day:
        // first and last day say 1 300g lost in a week; the days say 100g a
        // day, with 2 000g spent beyond a usual day.
        let now = 1_796_400_000;
        let g = 10_000;
        let mut gold = 5_000 * g;
        let mut points = vec![(now - 7 * 86_400, gold)];
        for d in (0..7).rev() {
            gold += 100 * g;
            if d == 3 {
                gold -= 2_000 * g;
            }
            points.push((now - d * 86_400, gold));
        }
        let (pace, range, one_off) = gold_pace(&points, now).unwrap();
        assert_eq!(pace, 100 * g);
        assert_eq!(range, Some((100 * g, 100 * g)));
        assert_eq!(one_off, 2_000 * g);
        // Uneven days give a range around the median.
        let uneven: Vec<(Timestamp, Copper)> = (0..=6).map(|d| (now - (6 - d) * 86_400, [0, 50, 120, 200, 260, 400, 450][d as usize] * g)).collect();
        let (pace, range, one_off) = gold_pace(&uneven, now).unwrap();
        assert_eq!(pace, 65 * g);
        assert_eq!(range, Some((50 * g, 80 * g)));
        assert_eq!(one_off, 0);
        // Less than a day: no pace.
        assert!(gold_pace(&[(now - 3_600, g)], now).is_none());
    }
}
