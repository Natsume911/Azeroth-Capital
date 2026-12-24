//! Liquidity at the player's own price and quantity: hours at the front of
//! the queue and undercuts from the house's stored hourly prices, the
//! chance a lot sells, the hours it takes, and the length of auction to
//! post it for ([`capital_core::duration`]).
//!
//! The hourly prices are those the app (or its companion) saves while it
//! runs: an item needs a day of them before its own hours count, and they
//! are drawn toward the curve 60 much-traded items shared on a week of
//! real hours, with the weight of eight days ([`FRONT_N0_DAYS`], measured
//! again by `capital backtest --liquidity` and kept in `calibration`).
//!
//! When the house's sales are measured hour by hour, the items get the
//! curve of the sales that reached the front too
//! ([`capital_core::liquidity::sales`]), and once a day the chance from it
//! is tested on held-out days against the reconstruction and the base
//! rate ([`Engine::sales_odds_gate`]): a lot's chance, and so the length of
//! its auction, come from whichever passed ([`SalesOdds`]).

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::duration::{pick_duration_with, DurationAdvice, DurationReason, LotToSell, FACTION_RATES, NEUTRAL_RATES};
use capital_core::liquidity::sales::{sales_chance, sales_odds_test, tier, trailing_rates, OddsInUse, OddsScore, Recalibration, SalesCurve, SalesOddsTest, TIERS, TRAIL_HOURS};
use capital_core::liquidity::{liquidity_backtest, rhythm_over_with, sell_chance, sell_odds, undercut_rate, FrontCurve, LiquidityBacktest, Speed, DURATIONS, FRONT_N0_DAYS, RHYTHM};
use capital_core::lives::Cell;
use capital_core::market::{House, MarketKey};
use capital_core::money::Copper;
use capital_core::pricing::PriceBook;
use capital_core::{ItemId, Timestamp, DAY};

use crate::i18n::{group, trf};
use crate::{Engine, Result};

/// Hourly prices looked at: the full-resolution window of the store.
const HOURS_WINDOW: i64 = capital_store::FULL_RESOLUTION_SECS;
/// The liquidity of the items is worked out again at most this often.
const FRONT_EVERY: i64 = 6 * 3_600;
/// Items whose liquidity is kept (the most sold first).
const FRONT_ITEMS: usize = 2_000;
const FRONT_STAMP: &str = "front_stats.at";
/// The calibration key of the weight of the class curve, by house.
pub const N0_KEY: &str = "front_n0";
/// Days of play the addon must have measured before the sessions it saw
/// replace the player's choice.
const MEASURED_DAYS: usize = 7;
/// Settings, by house: the chance of selling the daily test put in use
/// (with its scores and recalibration), when it last ran, and the curves
/// of the sales that reached the front by tier of sales a day.
const ODDS_KEY: &str = "sell_odds.usable";
const ODDS_STAMP: &str = "sell_odds.at";
const ODDS_GROUPS: &str = "sell_odds.groups";
/// The test of the chance of selling runs at most this often.
const ODDS_EVERY: i64 = DAY;
/// Days of the house's hours it is run on (the hourly sales kept).
pub const ODDS_DAYS: u32 = 30;

/// What `front_stats.curve` holds: the curve of hours at the front, and,
/// when the house's sales are measured hour by hour, the curve of the
/// sales that reached the front ([`SalesCurve`]). Read as a bare
/// [`FrontCurve`] too (the extra field is ignored).
#[derive(Serialize, Deserialize)]
struct StoredCurves {
    #[serde(flatten)]
    front: FrontCurve,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    sales: Option<SalesCurve>,
}

/// The chance of selling a house uses, as its daily test left it: which
/// one, the scores behind the verdict, and what the chance from the hourly
/// sales needs (its recalibration, the weight of the tier's curve); the
/// base rate of each length.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SalesOdds {
    pub at: Timestamp,
    /// The house had hours of sales enough to run the test.
    pub measured: bool,
    pub in_use: OddsInUse,
    pub enough: bool,
    pub cases: usize,
    pub days_scored: usize,
    pub base: OddsScore,
    pub rule: OddsScore,
    pub sales: OddsScore,
    pub map: Recalibration,
    pub base_rates: [f64; 3],
    pub n0_days: f64,
}

impl SalesOdds {
    fn of(t: &SalesOddsTest, at: Timestamp) -> SalesOdds {
        SalesOdds {
            at,
            measured: true,
            in_use: t.in_use,
            enough: t.enough,
            cases: t.cases,
            days_scored: t.days_scored,
            base: t.base,
            rule: t.rule,
            sales: t.sales,
            map: t.map.clone(),
            base_rates: t.base_rates,
            n0_days: t.n0_days,
        }
    }
}

/// Where a lot's chance comes from (before the house's own auctions).
#[derive(Clone, Copy, PartialEq)]
enum Prior<'a> {
    Rule,
    Sales(&'a SalesCurve, &'a Recalibration),
    Base([f64; 3]),
}

/// Where the number of sessions a day comes from.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SessionsSource {
    /// The addon's days of play (seven or more).
    Measured,
    /// The player's choice in Settings.
    Setting,
    /// Neither: once a day.
    Default,
}

/// How a lot is best sold: the length of the auction, how soon it sells,
/// and what each length nets.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SellAdvice {
    /// 2, 8 or 24.
    pub duration_hours: u32,
    /// The chance a listing of that length sells the lot.
    pub p_first: f64,
    /// Hours it is expected to take.
    pub hours_p50: Option<f64>,
    /// Net per unit at 2, 8 and 24 hours (copper; deposits lost counted).
    pub net_per_unit: [Copper; 3],
    /// From the chance a 24-hour listing sells it out.
    pub speed: Speed,
    /// That chance itself (corrected on the player's own auctions as
    /// `p_first` is): Today's "sells within 24 h" figure.
    #[serde(default)]
    pub p24: f64,
    pub reason: DurationReason,
    /// Days of the item's own hourly prices behind the curve (0: the
    /// class's, a first estimate).
    pub curve_days: f64,
    pub sessions: u32,
    pub sessions_source: SessionsSource,
    /// Own auctions the chance was corrected on (0: the market's figures
    /// alone; shown as a number from 50).
    #[serde(default)]
    pub tuned_on: u32,
    /// The chance before the player's own auctions corrected it (what the
    /// correction is scored against).
    #[serde(default)]
    pub p_prior: f64,
    /// Where the chance comes from: `auctions` (the house's own auctions
    /// followed hour by hour, the length's test passed), `sales` (the
    /// house's sales measured hour by hour, its daily test passed), `hours`
    /// (the reconstruction from the item's hourly lowest price), `first`
    /// (the curve of much-traded items), `base` (the house's average by
    /// length, the reconstruction having lost to it); the auctions of its cell when from
    /// auctions; whether the hours of sale were measured on the house; the
    /// segment of the liquidity card's source line (joined to the others
    /// with " · "), in the app's language.
    #[serde(default)]
    pub odds_source: String,
    #[serde(default)]
    pub odds_cases: u32,
    #[serde(default)]
    pub sale_hours: bool,
    #[serde(default)]
    pub odds_text: String,
    /// The player's own auctions in place of the correction above, and why
    /// ([`crate::learn::plan_sale_rate`]): the reason in the app's language.
    #[serde(default)]
    pub personal: Option<String>,
}

/// Own auctions with an outcome before the chance of selling is corrected
/// on them and shown as a number.
pub const TUNED_FROM: usize = 50;

/// The liquidity of an item at a house, for its page.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ItemLiquidity {
    pub item_id: ItemId,
    /// Units sold a day and an hour, and where the figure comes from
    /// (`house`: seen selling here; `regional`: the feed's region figure
    /// sized to this house).
    pub sold_per_day: Option<f64>,
    pub per_hour: Option<f64>,
    pub sales_source: String,
    /// Where the figure comes from, in words: seen at this house (its own
    /// scans), measured here by auctionhouse.tk.gg (an estimate for gear
    /// and other non-commodities), or the region's estimate.
    #[serde(default)]
    pub sales_text: String,
    /// Hours between two undercuts (someone listing under the lowest
    /// price), from the stored hours or the addon's scans; `None`: not
    /// measured.
    pub undercut_every_hours: Option<f64>,
    /// `hours` (the app's hourly prices) or `scans` (the addon's).
    pub undercut_source: Option<String>,
    /// Mean share of a 24-hour listing's hours at the front.
    pub front_share: f64,
    /// Hours of the item's own prices behind it (0: first estimate).
    pub front_hours: u32,
    /// The lot the figures are for (a tenth of a day's sales, or the units
    /// owned) and the hours it takes.
    pub lot: u64,
    pub lot_hours: Option<f64>,
    pub advice: Option<SellAdvice>,
}

impl Engine {
    /// How many times a day the player lists: what the addon measured over
    /// seven days of play or more, else the choice in Settings, else once.
    pub fn sessions_per_day(&self, now: Timestamp) -> Result<(u32, SessionsSource)> {
        let days = self.db().play_days(now.div_euclid(DAY) - 28)?;
        let mut per_day: BTreeMap<i64, u32> = BTreeMap::new();
        for d in days.iter().filter(|d| d.auction > 0 || d.posts > 0) {
            let e = per_day.entry(d.day).or_default();
            *e = (*e).max(d.sessions().max(1));
        }
        if per_day.len() >= MEASURED_DAYS {
            let mut v: Vec<u32> = per_day.values().copied().collect();
            v.sort_unstable();
            return Ok((v[v.len() / 2].clamp(1, 3), SessionsSource::Measured));
        }
        let chosen = self.settings()?.sessions_per_day;
        Ok(if chosen > 0 { (chosen.min(3), SessionsSource::Setting) } else { (1, SessionsSource::Default) })
    }

    /// The hours (UTC) the player lists at: from the hours of his days at
    /// the auction house once a week of them is measured, else his
    /// region's local evening (and lunch and morning when he comes more
    /// often): conventions, not measures. With whether they were measured.
    pub fn list_hours(&self, now: Timestamp) -> Result<(Vec<u32>, bool)> {
        let (n, _) = self.sessions_per_day(now)?;
        let days = self.db().play_days(now.div_euclid(DAY) - 28)?;
        let mut masks: BTreeMap<i64, u32> = BTreeMap::new();
        for d in days.iter().filter(|d| d.auction > 0 || d.posts > 0) {
            *masks.entry(d.day).or_default() |= d.hours;
        }
        let masks: Vec<u32> = masks.into_values().collect();
        if let Some(h) = capital_core::duration::measured_session_hours(&masks, n) {
            return Ok((h, true));
        }
        Ok((capital_core::duration::regional_session_hours(self.settings()?.region.as_str(), n), false))
    }

    /// [`Engine::list_hours`] in a sentence, in the app's language.
    pub fn list_hours_text(&self, now: Timestamp) -> Result<(Vec<u32>, bool, String)> {
        let (hours, measured) = self.list_hours(now)?;
        let settings = self.settings()?;
        let at = {
            // In the player's own time zone, from the first of his day.
            let (clock, today) = (crate::clock::clock(), now.div_euclid(DAY) * DAY);
            let mut v: Vec<String> = hours.iter().map(|h| clock.hour(today + i64::from(*h) * 3_600)).collect();
            v.sort_unstable();
            match v.len() {
                0 => String::new(),
                1 => v[0].clone(),
                n => trf(&settings, "{hours} e {last}", "{hours} and {last}", &[("hours", &v[..n - 1].join(", ")), ("last", &v[n - 1])]),
            }
        };
        let text = if measured {
            trf(&settings, "Metti in vendita alle {at}, misurate sulle tue giornate alla casa d'aste.", "You list at {at}, measured on your days at the auction house.", &[("at", &at)])
        } else {
            trf(
                &settings,
                "Metti in vendita alle {at}: la sera della tua regione, finché l'addon non misura una settimana delle tue giornate.",
                "You list at {at}: your region's evening, until the addon has measured a week of your days.",
                &[("at", &at)],
            )
        };
        Ok((hours, measured, text))
    }

    /// The front curve of an item at a house: its own hours (kept by
    /// [`Engine::update_front_stats`]) drawn toward the class's, or the
    /// class's alone.
    pub(crate) fn front_curve(&self, market: &MarketKey, item: ItemId) -> Result<FrontCurve> {
        let db = self.db();
        let n0 = db.calibration(&format!("{N0_KEY}:{}", market.id()))?.map(|c| c.1).unwrap_or(FRONT_N0_DAYS);
        let own = db.front_stats(market, item)?.and_then(|s| s.2).and_then(|c| serde_json::from_str::<FrontCurve>(&c).ok());
        Ok(own.map(|c| c.shrunk(n0)).unwrap_or(FrontCurve::CLASS))
    }

    /// The advice for selling `quantity` units of an item at a house, with
    /// `ahead` units listed before them: the length of auction and how soon
    /// it sells. `margin` is what a sale adds per unit (copper, after the
    /// cut); `None` without sales a day.
    pub(crate) fn sell_advice(&self, market: &MarketKey, book: &PriceBook, item: ItemId, quantity: u64, ahead: f64, margin: Copper, now: Timestamp) -> Result<Option<SellAdvice>> {
        let Some(sold) = book.sold_per_day(item).filter(|s| *s > 0.0) else { return Ok(None) };
        let curve = self.front_curve(market, item)?;
        let (sessions, source) = self.sessions_per_day(now)?;
        let (hours, _) = self.list_hours(now)?;
        let vendor = book.item(item).and_then(|i| i.vendor_sell).unwrap_or(0).max(0) as f64;
        let mut rates = deposit_rates(&book.fees, market.house);
        // What the game asked in this kind of house, as the addon saw it
        // (it confirms or corrects Blackwater's five times).
        let kind = if market.house == House::Neutral { "neutral" } else { "faction" };
        for (k, hours) in [2, 8, 24].iter().enumerate() {
            if let Some((_, rate, _)) = self.db().calibration(&format!("deposit_rate:{kind}:{hours}"))? {
                rates[k] = rate;
            }
        }
        let lot = LotToSell {
            margin: margin.max(0) as f64,
            vendor,
            rates,
            quantity: quantity.max(1),
            ahead,
            sold_per_day: sold,
            curve: &curve,
            sessions: &hours,
            now_hour: (now.rem_euclid(DAY) / 3_600) as u32,
            correction: 1.0,
        };
        // The chance of a listing: the one the house's daily test put in use
        // (from the hourly sales, recalibrated; the reconstruction from the
        // hourly lowest price, its hours of sale measured on the house's
        // auctions when they passed their test; or the house's base rate),
        // or the chances of the house's own auctions for the lengths whose
        // test they passed.
        let lives = self.lives_odds(market)?;
        let rhythm = lives.as_ref().and_then(|l| l.rhythm).unwrap_or(RHYTHM);
        let odds = self.sales_odds(market)?;
        let in_use = odds.as_ref().map_or(OddsInUse::Rule, |o| o.in_use);
        let own_sales = match (&odds, in_use) {
            (Some(o), OddsInUse::Sales) => self.sales_curve(market, item, sold, o.n0_days)?,
            _ => None,
        };
        let prior_of = match (&odds, in_use, &own_sales) {
            (Some(o), OddsInUse::Sales, Some(c)) => Prior::Sales(c, &o.map),
            (Some(o), OddsInUse::Base, _) => Prior::Base(o.base_rates),
            _ => Prior::Rule,
        };
        let q = quantity.max(1);
        let chance = |d: u32, at: u32| -> (f64, Option<u64>) {
            let prior = match prior_of {
                // The curves were measured on the app's rhythm of the day.
                Prior::Sales(c, map) => map.apply(sales_chance(q, ahead, sold / 24.0 * capital_core::liquidity::rhythm_over(at, d), c, f64::from(d))),
                Prior::Base(rates) => DURATIONS.iter().position(|x| *x == d).map_or(rates[2], |k| rates[k]),
                Prior::Rule => sell_chance(q, ahead, sold / 24.0 * rhythm_over_with(&rhythm, at, d), &curve, f64::from(d)),
            };
            match &lives {
                Some(l) => l.chance(d, Cell::of(sold, 1_000, ahead + q as f64, at), prior),
                None => (prior, None),
            }
        };
        let a: DurationAdvice = pick_duration_with(&lot, &|d, at| chance(d, at).0);
        let chosen = a.outcome(a.best).copied().unwrap_or(a.per_duration[2]);
        // Corrected on the player's own auctions once the ladder uses it
        // (enough auctions, and better than the prior on them); in its
        // place, the player's own auctions of this kind of goods where they
        // moved the market's figure and their guard lets them
        // (crate::learn::plan_sale_rate), never both.
        let settings = self.settings()?;
        let guard = self.tuning(now)?.personal_sale;
        let cases = if guard.beats && !guard.reverted { self.learned_cases(None, now)? } else { Vec::new() };
        let own_rate = |prior: f64| crate::learn::plan_sale_rate(&guard, &cases, item, prior, now, &settings.language);
        let own = own_rate(chosen.p_first);
        let tuning = self.sell_tuning(item, now)?.filter(|(cal, _)| cal.cases >= TUNED_FROM && own.is_none());
        let tuned = tuning.is_some();
        let (cal, item_record) = tuning.unwrap_or_default();
        let p_first = match &own {
            Some(r) => r.adjusted.sale.unwrap_or(chosen.p_first),
            None if tuned => cal.apply(chosen.p_first, item_record.0, item_record.1),
            None => chosen.p_first,
        };
        // The speed says in words what the chance says in tenths: for a
        // 24-hour listing it is that chance, else the chance of selling
        // within a day, corrected the same way; both rounded to tenths as
        // shown, so "8 times in 10" never sits beside "in two or three".
        let p24 = if a.best == 24 {
            p_first
        } else {
            let raw = chance(24, lot.now_hour).0;
            match own.as_ref().and_then(|_| own_rate(raw)) {
                Some(r) => r.adjusted.sale.unwrap_or(raw),
                None if tuned => cal.apply(raw, item_record.0, item_record.1),
                None => raw,
            }
        };
        let odds = sell_odds(quantity.max(1), ahead, sold / 24.0, &curve, f64::from(a.best), 1.0);
        // Where the chance comes from, in a line for the liquidity card.
        let from_lives = chance(a.best, lot.now_hour).1;
        let sale_hours = lives.as_ref().is_some_and(|l| l.rhythm.is_some());
        let odds_source = match (from_lives, prior_of) {
            (Some(_), _) => "auctions",
            (None, Prior::Sales(..)) => "sales",
            (None, Prior::Base(_)) => "base",
            (None, Prior::Rule) if curve.days > 0.0 => "hours",
            (None, Prior::Rule) => "first",
        };
        let mut odds_text = match (from_lives, prior_of) {
            (Some(n), _) => trf(
                &settings,
                "probabilità: da {n} aste di questa casa seguite ora per ora (un'annullata conta come sparita)",
                "chance: from {n} auctions of this house followed hour by hour (a cancelled one counts as gone)",
                &[("n", &group(&settings.language, n))],
            ),
            (None, Prior::Sales(..)) => crate::analysis::tr(&settings, "probabilità: dalle vendite orarie di questa casa", "chance: from this house's hourly sales"),
            (None, Prior::Base(_)) => crate::analysis::tr(&settings, "probabilità: la media di questa casa per durata", "chance: this house's average by length"),
            (None, Prior::Rule) if curve.days > 0.0 => crate::analysis::tr(&settings, "probabilità: dal prezzo minimo ora per ora", "chance: from the hourly lowest price"),
            (None, Prior::Rule) => crate::analysis::tr(&settings, "probabilità: stima iniziale", "chance: first estimate"),
        };
        if sale_hours {
            odds_text.push_str(&crate::analysis::tr(&settings, " · ore di vendita: misurate su questa casa", " · hours of sale: measured on this house"));
        }
        Ok(Some(SellAdvice {
            duration_hours: a.best,
            p_first,
            hours_p50: odds.hours_p50,
            net_per_unit: [a.per_duration[0].net_per_unit.round() as Copper, a.per_duration[1].net_per_unit.round() as Copper, a.per_duration[2].net_per_unit.round() as Copper],
            speed: Speed::of((p24 * 10.0).round() / 10.0),
            p24,
            reason: a.reason,
            curve_days: curve.days,
            sessions,
            sessions_source: source,
            tuned_on: if tuned { cal.cases as u32 } else { 0 },
            p_prior: chosen.p_first,
            odds_source: odds_source.into(),
            odds_cases: from_lives.unwrap_or(0).min(u64::from(u32::MAX)) as u32,
            sale_hours,
            odds_text,
            personal: own.map(|r| r.text),
        }))
    }

    /// The correction of the chance of selling learnt on the player's own
    /// auctions that answered a sale advice of the last 30 days (the chance
    /// the advice gave, the units sold of those posted), and the item's own
    /// units sold and posted.
    pub(crate) fn sell_calibration(&self, item: ItemId, now: Timestamp) -> Result<(capital_core::liquidity::SellCalibration, (u64, u64))> {
        let db = self.db();
        let since = now - crate::advice_log::TRACK_DAYS * DAY;
        let forecast: HashMap<i64, f64> = db.advice_records(since)?.into_iter().filter_map(|a| Some((a.id, a.forecast.p_first?))).collect();
        let mut records = Vec::new();
        let mut own = (0u64, 0u64);
        for r in db.own_auction_records(since)?.into_iter().filter(|r| r.closed()) {
            if r.item_id == item {
                own.0 += r.sold;
                own.1 += r.quantity;
            }
            if let Some(p) = r.advice_id.and_then(|k| forecast.get(&k)) {
                records.push((*p, r.sold, r.quantity));
            }
        }
        Ok((capital_core::liquidity::SellCalibration::fit(&records), own))
    }

    /// The liquidity of an item at a house (`quantity`: the lot to sell;
    /// a tenth of a day's sales when none).
    pub fn item_liquidity(&self, market: &MarketKey, item: ItemId, quantity: Option<u64>, now: Timestamp) -> Result<Option<ItemLiquidity>> {
        let settings = self.settings()?;
        let Some((_, book)) = crate::analysis::book_for(&self.db(), &settings, market)? else { return Ok(None) };
        let Some(q) = book.quote(item).cloned() else { return Ok(None) };
        let sold = book.sold_per_day(item).filter(|s| *s > 0.0);
        let lot = quantity.filter(|n| *n > 0).unwrap_or_else(|| sold.map(|s| (s * settings.market_share).round().max(1.0) as u64).unwrap_or(1));
        let stats = self.db().front_stats(market, item)?;
        let curve = self.front_curve(market, item)?;
        let front_hours = stats.as_ref().map(|s| s.1.max(0) as u32).filter(|_| curve.days > 0.0).unwrap_or(0);
        let (undercut_every_hours, undercut_source) = match &stats {
            Some((_, _, _, Some(u), _, _)) if *u > 0.0 => (Some(1.0 / u), Some("hours".to_string())),
            Some((_, _, _, _, Some(pairs), Some(falls))) if *pairs >= 6 && *falls > 0 => (Some(*pairs as f64 / *falls as f64), Some("scans".to_string())),
            _ => (None, None),
        };
        let net = book.fees.net_of_cut(book.sell_price(item).unwrap_or(q.market_value));
        let vendor = book.item(item).and_then(|i| i.vendor_sell).unwrap_or(0);
        let advice = self.sell_advice(market, &book, item, lot, 0.0, net - vendor, now)?;
        let origin = self.sales_origin(market, now)?;
        // Observed first: the player's own sales here, when they are the
        // figure; then what the house's figure rests on.
        let sales_text = if let Some(n) = origin.own.get(&item) {
            crate::i18n::trf(&settings, "vendite: almeno le tue vendite qui, {n} in 7 giorni", "sales: at least your own sales here, {n} in 7 days", &[("n", n)])
        } else if origin.by_tk() {
            crate::tk::tk_words(&settings, origin.hours, self.tk_estimate_only(item)?)
        } else if origin.measured() {
            crate::analysis::tr(&settings, "vendite: dedotte in questa casa da due scansioni successive", "sales: inferred at this house from consecutive scans")
        } else {
            crate::analysis::tr(&settings, "vendite: stima regionale adattata alla casa", "sales: regional estimate sized to the house")
        };
        Ok(Some(ItemLiquidity {
            item_id: item,
            sold_per_day: sold,
            per_hour: sold.map(|s| s / 24.0),
            sales_source: if origin.measured() { "house" } else { "regional" }.into(),
            sales_text,
            undercut_every_hours,
            undercut_source,
            front_share: curve.mean_share(24.0),
            front_hours,
            lot,
            lot_hours: advice.as_ref().and_then(|a| a.hours_p50),
            advice,
        }))
    }

    /// The items whose liquidity is kept at a house: the most sold (one a
    /// day at least) of its latest snapshot, with their sales a day.
    fn front_items(&self, market: &MarketKey) -> Result<Vec<(ItemId, f64)>> {
        let Some(snapshot) = self.db().latest_snapshot(market)? else { return Ok(Vec::new()) };
        let mut items: Vec<(ItemId, f64)> = snapshot.quotes.iter().filter(|q| q.is_base()).filter_map(|q| Some((q.item_id, q.sold_per_day.filter(|s| *s >= 1.0)?))).collect();
        items.sort_by(|a, b| b.1.total_cmp(&a.1));
        items.truncate(FRONT_ITEMS);
        Ok(items)
    }

    /// Works out again, at most every six hours, the hours at the front and
    /// the undercuts of the most sold items of a house from its stored
    /// hourly prices (after each new snapshot); with the house's sales
    /// measured hour by hour, the curves of the sales that reached the
    /// front too, the item's own and its tier's.
    pub fn update_front_stats(&self, market: &MarketKey, now: Timestamp) -> Result<usize> {
        let key = format!("{FRONT_STAMP}:{}", market.id());
        if self.db().setting(&key)?.and_then(|v| v.parse::<i64>().ok()).is_some_and(|at| now - at < FRONT_EVERY && at <= now) {
            return Ok(0);
        }
        let items = self.front_items(market)?;
        if items.is_empty() {
            return Ok(0);
        }
        let db = self.db();
        // Item by item (the store's index): the most sold only.
        let mut series: BTreeMap<ItemId, (i64, Vec<Option<Copper>>)> = BTreeMap::new();
        for (item, _) in &items {
            let rows = db.history(market, *item, now - HOURS_WINDOW)?;
            let (Some(first), Some(last)) = (rows.first().map(|r| r.at.div_euclid(3_600)), rows.last().map(|r| r.at.div_euclid(3_600))) else { continue };
            let mut v: Vec<Option<Copper>> = vec![None; (last - first + 1) as usize];
            for r in rows.iter().filter(|r| r.min_buyout > 0) {
                let i = (r.at.div_euclid(3_600) - first) as usize;
                v[i] = Some(v[i].map_or(r.min_buyout, |m: Copper| m.min(r.min_buyout)));
            }
            series.insert(*item, (first, v));
        }
        // The house's sales hour by hour, when measured (the week before the
        // window too: the sales a day known at each hour).
        let sales_since = now - HOURS_WINDOW - TRAIL_HOURS as i64 * 3_600;
        // (tk.gg's hours once they are 72, else the house's own longer ones.)
        let measured = match db.sales_source_from(market, sales_since, 72 * 3_600)? {
            Some((source, seconds)) if seconds >= 72 * 3_600 => Some(db.hourly_sales(market, &source, sales_since)?),
            _ => None,
        };
        drop(db);
        let observed: std::collections::HashSet<i64> = measured.as_ref().map(|(h, _)| h.iter().map(|at| at.div_euclid(3_600)).collect()).unwrap_or_default();
        let mut rows = Vec::new();
        let mut by_tier: Vec<Vec<SalesCurve>> = vec![Vec::new(); TIERS];
        for (item, sold) in items {
            let Some((first, v)) = series.get(&item) else { continue };
            let seen = v.iter().filter(|m| m.is_some()).count() as i64;
            if seen < 24 {
                continue;
            }
            let curve = FrontCurve::from_history(v);
            let undercut = undercut_rate(v).map(|(r, _)| r);
            if curve.is_none() && undercut.is_none() {
                continue;
            }
            let sales = measured.as_ref().and_then(|(_, units)| {
                // One slot per hour from a week before the item's first.
                let from = first - TRAIL_HOURS as i64;
                let mut s: Vec<Option<f64>> = (0..(v.len() + TRAIL_HOURS) as i64).map(|i| observed.contains(&(from + i)).then_some(0.0)).collect();
                for (at, n) in units.get(&item).into_iter().flatten() {
                    if let Some(slot) = usize::try_from(at.div_euclid(3_600) - from).ok().and_then(|i| s.get_mut(i)).filter(|x| x.is_some()) {
                        *slot = Some(*n as f64);
                    }
                }
                let rates = trailing_rates(&s);
                SalesCurve::from_history(v, &s[TRAIL_HOURS..], &rates[TRAIL_HOURS..], first.rem_euclid(24) as u32)
            });
            if let Some(c) = &sales {
                by_tier[tier(sold)].push(c.clone());
            }
            let json = curve.map(|front| serde_json::to_string(&StoredCurves { front, sales: sales.map(|c| c.rounded()) }).unwrap_or_default()).unwrap_or_default();
            rows.push((item, seen, json, undercut));
        }
        let groups: Vec<Option<SalesCurve>> = by_tier.iter().map(|v| SalesCurve::pooled(v).map(|c| c.rounded())).collect();
        let mut db = self.db();
        let rows: Vec<(ItemId, i64, String, Option<f64>)> = rows;
        let n = db.put_front_stats(market, &rows, now)?;
        db.set_setting(&format!("{ODDS_GROUPS}:{}", market.id()), &serde_json::to_string(&groups).unwrap_or_default())?;
        db.set_setting(&key, &now.to_string())?;
        Ok(n)
    }

    /// The curve of the sales that reached the front of an item that sells
    /// `sold_per_day` a day: its own, drawn toward its tier's by its days
    /// (`n0`), or its tier's alone. `None` without either.
    pub(crate) fn sales_curve(&self, market: &MarketKey, item: ItemId, sold_per_day: f64, n0: f64) -> Result<Option<SalesCurve>> {
        let db = self.db();
        let own = db.front_stats(market, item)?.and_then(|s| s.2).and_then(|c| serde_json::from_str::<StoredCurves>(&c).ok()).and_then(|s| s.sales);
        let groups: Vec<Option<SalesCurve>> = db.setting(&format!("{ODDS_GROUPS}:{}", market.id()))?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default();
        let group = groups.get(tier(sold_per_day)).cloned().flatten();
        Ok(match (own, group) {
            (Some(o), Some(g)) => Some(o.shrunk_toward(&g, n0)),
            (Some(o), None) => Some(o),
            (None, g) => g,
        })
    }

    /// The chance of selling the house's daily test put in use; `None`
    /// before the first test.
    pub fn sales_odds(&self, market: &MarketKey) -> Result<Option<SalesOdds>> {
        Ok(self.db().setting(&format!("{ODDS_KEY}:{}", market.id()))?.and_then(|v| serde_json::from_str(&v).ok()))
    }

    /// The test of the chance of selling on the house's hours
    /// ([`sales_odds_test`]): the items whose liquidity is kept, the last
    /// `days` days before `until`, the units sold hour by hour as measured;
    /// with `regret`, the duration rule's table with each chance. `None`
    /// with fewer than 72 hours of sales measured. Reads only.
    pub fn sales_odds_check(&self, market: &MarketKey, days: u32, until: Timestamp, regret: bool) -> Result<Option<SalesOddsTest>> {
        let since = until - i64::from(days.max(1)) * DAY;
        let items: Vec<ItemId> = self.front_items(market)?.into_iter().map(|(i, _)| i).collect();
        let Some((series, hour0, first_at, measured)) = self.measured_hours(market, since, until, Some(&items))? else { return Ok(None) };
        let share = self.settings()?.market_share;
        Ok(Some(sales_odds_test(&series, hour0, first_at, &measured, share, regret)))
    }

    /// The test of the chance of selling again when the last is a day old
    /// (after a new snapshot). Returns whether it ran.
    pub fn sales_odds_gate_if_due(&self, market: &MarketKey, now: Timestamp) -> Result<bool> {
        let stamp = format!("{ODDS_STAMP}:{}", market.id());
        if self.db().setting(&stamp)?.and_then(|v| v.parse::<i64>().ok()).is_some_and(|at| now - at < ODDS_EVERY && at <= now) {
            return Ok(false);
        }
        self.sales_odds_gate(market, now)?;
        self.db().set_setting(&stamp, &now.to_string())?;
        Ok(true)
    }

    /// The test now: which chance of selling the house uses from here on
    /// ([`SalesOddsTest::verdict`]), kept with its scores (the numbers in
    /// `calibration` too).
    pub fn sales_odds_gate(&self, market: &MarketKey, now: Timestamp) -> Result<SalesOdds> {
        let test = self.sales_odds_check(market, ODDS_DAYS, now, false)?;
        let odds = test.as_ref().map_or(SalesOdds { at: now, ..Default::default() }, |t| SalesOdds::of(t, now));
        let m = market.id();
        let mut db = self.db();
        db.set_setting(&format!("{ODDS_KEY}:{m}"), &serde_json::to_string(&odds).unwrap_or_default())?;
        if let Some(t) = &test {
            let cases = t.cases as i64;
            let in_use = match t.in_use {
                OddsInUse::Rule => 0.0,
                OddsInUse::Sales => 1.0,
                OddsInUse::Base => 2.0,
            };
            let rows: Vec<(String, f64, i64)> = vec![
                (format!("sell_odds:{m}:brier_sales"), t.sales.brier, cases),
                (format!("sell_odds:{m}:brier_rule"), t.rule.brier, cases),
                (format!("sell_odds:{m}:brier_base"), t.base.brier, cases),
                (format!("sell_odds:{m}:gap_sales"), t.sales.gap.unwrap_or(f64::NAN), cases),
                (format!("sell_odds:{m}:gap_rule"), t.rule.gap.unwrap_or(f64::NAN), cases),
                (format!("sell_odds:{m}:in_use"), in_use, cases),
            ];
            db.put_calibrations(&rows, now, Some("chance of selling out from the hourly sales against the rule from the lowest price and the base rate, Brier on held-out days of replays that sell what each hour sold; in use: 0 rule, 1 sales, 2 base"))?;
        }
        Ok(odds)
    }

    /// `capital backtest --liquidity`: the liquidity test on the house's
    /// stored hourly prices of the last `days` days before `until`. The
    /// weight of the class curve it measures is kept in `calibration`.
    pub fn backtest_liquidity(&self, market: &MarketKey, days: u32, until: Timestamp) -> Result<LiquidityBacktest> {
        let db = self.db();
        let (series, hour0, first_at) = hourly_series(&db, market, None, until - i64::from(days.max(1)) * DAY, until)?;
        let sold: HashMap<ItemId, f64> = db
            .latest_snapshot(market)?
            .map(|s| s.quotes.iter().filter(|q| q.is_base()).filter_map(|q| Some((q.item_id, q.sold_per_day?))).collect())
            .unwrap_or_default();
        let share = self.settings_with(&db)?.market_share;
        let r = liquidity_backtest(&series, hour0, first_at, &sold, share);
        if r.halves_correlation.is_some_and(|c| c > 0.0) {
            db.put_calibration(&format!("{N0_KEY}:{}", market.id()), until, r.n0_days, r.halves_items as i64, Some("weight of the class curve, days: n (1 - r) / r over two halves of the hours"))?;
        }
        Ok(r)
    }

    /// The liquidity test with the house's sales measured hour by hour
    /// (its own scans, or auctionhouse.tk.gg, whichever observed it
    /// longer): the replays sell what the house sold each hour, and each
    /// item's sales a day are its first half's. `None` with fewer than 72
    /// hours measured in the period. Reads only.
    pub fn backtest_liquidity_measured(&self, market: &MarketKey, days: u32, until: Timestamp) -> Result<Option<LiquidityBacktest>> {
        let since = until - i64::from(days.max(1)) * DAY;
        let Some((series, hour0, first_at, measured)) = self.measured_hours(market, since, until, None)? else { return Ok(None) };
        let share = self.settings()?.market_share;
        Ok(Some(capital_core::liquidity::liquidity_backtest_measured(&series, hour0, first_at, &measured, share)))
    }

    /// The lowest price hour by hour from `since` to `until` of the house's
    /// items (or of `items`), and the units each sold in the hours the
    /// house's sales were observed (auctionhouse.tk.gg's once it has 72
    /// hours, else its own scans or tk.gg, whichever observed it longer;
    /// `None` where not observed), aligned:
    /// the series, the hour of the day of their first slot, its time, the
    /// sales. `None` with fewer than 72 hours observed in the period.
    #[allow(clippy::type_complexity)]
    fn measured_hours(
        &self,
        market: &MarketKey,
        since: Timestamp,
        until: Timestamp,
        items: Option<&[ItemId]>,
    ) -> Result<Option<(BTreeMap<ItemId, Vec<Option<Copper>>>, u32, Timestamp, BTreeMap<ItemId, Vec<Option<f64>>>)>> {
        let db = self.db();
        let (series, hour0, first_at) = hourly_series(&db, market, items, since, until)?;
        let Some((source, _)) = db.sales_source_from(market, since, 72 * 3_600)? else { return Ok(None) };
        let (hours, sold) = db.hourly_sales(market, &source, since)?;
        drop(db);
        let first = first_at.div_euclid(3_600);
        let len = series.values().map(Vec::len).max().unwrap_or(0) as i64;
        let observed: std::collections::HashSet<i64> = hours.iter().map(|h| h.div_euclid(3_600) - first).filter(|i| (0..len).contains(i)).collect();
        if observed.len() < 72 {
            return Ok(None);
        }
        let mut measured: BTreeMap<ItemId, Vec<Option<f64>>> = BTreeMap::new();
        for (item, v) in &series {
            let mut m: Vec<Option<f64>> = (0..v.len() as i64).map(|i| observed.contains(&i).then_some(0.0)).collect();
            for (at, n) in sold.get(item).into_iter().flatten() {
                let i = at.div_euclid(3_600) - first;
                if let Some(slot) = usize::try_from(i).ok().and_then(|i| m.get_mut(i)).filter(|s| s.is_some()) {
                    *slot = Some(*n as f64);
                }
            }
            measured.insert(*item, m);
        }
        Ok(Some((series, hour0, first_at, measured)))
    }

    fn settings_with(&self, db: &capital_store::Store) -> Result<crate::Settings> {
        Ok(db.setting("settings.v1")?.and_then(|j| serde_json::from_str(&j).ok()).unwrap_or_default())
    }
}

/// Where the chance of selling comes from and why, in one sentence of the
/// app's language (Settings › Data): the house's daily test of the chance
/// from the hourly sales against the rule and the base rate.
pub(crate) fn odds_sentence(odds: Option<&SalesOdds>, settings: &crate::Settings) -> String {
    use capital_core::liquidity::sales::{CALIBRATION_DAYS, GAP_MAX, GATE_MIN_CASES, GATE_MIN_DAYS, WARM_DAYS};
    let lang = settings.language.as_str();
    let brier = |v: f64| crate::i18n::decimal(lang, &format!("{v:.3}"));
    let points = |g: Option<f64>| g.map_or_else(|| "—".to_string(), |g| format!("{:.0}", g * 100.0));
    let limit = format!("{:.0}", GAP_MAX * 100.0);
    let Some(o) = odds.filter(|o| o.measured) else {
        let days = WARM_DAYS + CALIBRATION_DAYS + 1;
        return trf(
            settings,
            "Probabilità di vendita: dal prezzo minimo ora per ora; quella dalle vendite orarie si prova ogni giorno quando la casa ha {days} giorni di prezzi e vendite ora per ora.",
            "Chance of selling: from the hourly lowest price; the one from the hourly sales is tested every day once the house has {days} days of prices and sales hour by hour.",
            &[("days", &days)],
        );
    };
    if !o.enough {
        return trf(
            settings,
            "Probabilità di vendita: dal prezzo minimo ora per ora; per provare quella dalle vendite orarie servono {needed} inserzioni su {days} giorni tenuti da parte (finora {cases} su {scored}).",
            "Chance of selling: from the hourly lowest price; testing the one from the hourly sales takes {needed} listings over {days} held-out days ({cases} over {scored} so far).",
            &[("needed", &group(lang, GATE_MIN_CASES as u64)), ("days", &GATE_MIN_DAYS), ("cases", &group(lang, o.cases as u64)), ("scored", &o.days_scored)],
        );
    }
    let (s, r, b, n, g) = (brier(o.sales.brier), brier(o.rule.brier), brier(o.base.brier), group(lang, o.cases as u64), points(o.sales.gap));
    let values: [(&str, &dyn std::fmt::Display); 6] = [("s", &s), ("r", &r), ("b", &b), ("n", &n), ("g", &g), ("limit", &limit)];
    // Why the chance from the hourly sales is not used: the first test it
    // failed.
    let why = |against_base: bool| {
        if against_base && o.sales.brier >= o.base.brier {
            trf(settings, "non fa meglio della media (Brier {s} contro {b} su {n} inserzioni)", "does not beat the average (Brier {s} against {b} on {n} listings)", &values)
        } else if !against_base && o.sales.brier >= o.rule.brier {
            trf(settings, "non fa meglio (Brier {s} contro {r} su {n} inserzioni)", "does not beat it (Brier {s} against {r} on {n} listings)", &values)
        } else {
            trf(
                settings,
                "si scosta fino a {g} punti dalla quota che si è venduta, su {n} inserzioni (il limite è {limit})",
                "strays up to {g} points from the share that sold out, on {n} listings (the limit is {limit})",
                &values,
            )
        }
    };
    match o.in_use {
        OddsInUse::Sales => trf(
            settings,
            "Probabilità di vendita: dalle vendite orarie di questa casa, perché sui giorni tenuti da parte fa meglio della ricostruzione dal prezzo minimo e della media della casa (Brier {s} contro {r} e {b} su {n} inserzioni) e le sue probabilità si scostano al più di {g} punti dalla quota che si è venduta (il limite è {limit}).",
            "Chance of selling: from this house's hourly sales, since on held-out days it beats the reconstruction from the lowest price and the house's average (Brier {s} against {r} and {b} on {n} listings) and its chances stray at most {g} points from the share that sold out (the limit is {limit}).",
            &values,
        ),
        OddsInUse::Rule => trf(
            settings,
            "Probabilità di vendita: dal prezzo minimo ora per ora, perché sui giorni tenuti da parte quella dalle vendite orarie {why}.",
            "Chance of selling: from the hourly lowest price, since on held-out days the one from the hourly sales {why}.",
            &[("why", &why(false))],
        ),
        OddsInUse::Base => trf(
            settings,
            "Probabilità di vendita: la media di questa casa per durata, perché sui giorni tenuti da parte la ricostruzione dal prezzo minimo fa peggio (Brier {r} contro {b}) e quella dalle vendite orarie {why}.",
            "Chance of selling: this house's average by length, since on held-out days the reconstruction from the lowest price does worse (Brier {r} against {b}) and the one from the hourly sales {why}.",
            &[("r", &r), ("b", &b), ("why", &why(true))],
        ),
    }
}

/// The deposit rates of 2, 8 and 24 hours at a house: the settings' fee
/// schedule (the faction's or Blackwater's).
pub(crate) fn deposit_rates(fees: &capital_core::fees::FeeSchedule, house: House) -> [f64; 3] {
    let from = |bps: u32| f64::from(bps) / 10_000.0;
    let r = [from(fees.deposit_bps[0]), from(fees.deposit_bps[1]), from(fees.deposit_bps[2])];
    if r.iter().all(|x| *x > 0.0) {
        r
    } else if house == House::Neutral {
        NEUTRAL_RATES
    } else {
        FACTION_RATES
    }
}

/// The lowest price of each item hour by hour from `since` to `until`
/// (one slot per hour from the first hour seen; `None` where not seen),
/// the hour of the day of the first slot (UTC) and its time: every item of
/// the house, or `items` (read one by one).
fn hourly_series(db: &capital_store::Store, market: &MarketKey, items: Option<&[ItemId]>, since: Timestamp, until: Timestamp) -> Result<(BTreeMap<ItemId, Vec<Option<Copper>>>, u32, Timestamp)> {
    let rows = match items {
        None => db.history_rows(market, since)?,
        Some(items) => {
            let mut rows = BTreeMap::new();
            for item in items {
                let r = db.history(market, *item, since)?;
                if !r.is_empty() {
                    rows.insert(*item, r);
                }
            }
            rows
        }
    };
    let first = rows.values().flatten().filter(|r| r.at < until).map(|r| r.at.div_euclid(3_600)).min();
    let last = rows.values().flatten().filter(|r| r.at < until).map(|r| r.at.div_euclid(3_600)).max();
    let (Some(first), Some(last)) = (first, last) else { return Ok((BTreeMap::new(), 0, 0)) };
    let len = (last - first + 1) as usize;
    let mut out = BTreeMap::new();
    for (item, rows) in rows {
        let mut v: Vec<Option<Copper>> = vec![None; len];
        for r in rows.iter().filter(|r| r.at < until && r.min_buyout > 0) {
            let i = (r.at.div_euclid(3_600) - first) as usize;
            v[i] = Some(v[i].map_or(r.min_buyout, |m: Copper| m.min(r.min_buyout)));
        }
        if v.iter().any(Option::is_some) {
            out.insert(item, v);
        }
    }
    Ok((out, (first.rem_euclid(24)) as u32, first * 3_600))
}
