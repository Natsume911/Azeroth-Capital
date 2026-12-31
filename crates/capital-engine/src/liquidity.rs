//! Liquidity at the player's own price and quantity: hours at the front of
//! the queue and undercuts from the house's stored hourly prices, the
//! chance a lot sells, the hours it takes, and the length of auction to
//! post it for ([`capital_core::duration`]).
//!
//! The chance is the one real auctions had: those put at the lowest price at
//! the game's 36 houses, followed to their end
//! ([`capital_core::liquidity::sells_out`]). Where the auctions of the
//! player's own house, followed by his own keys, passed their daily test
//! ([`crate::lives`]), theirs take its place; the player's own results
//! correct it ([`crate::tuning`]).
//!
//! The hourly prices are those the app (or its companion) saves while it
//! runs: an item needs a day of them before its own hours at the front are
//! shown, drawn toward the usual share ([`front_of_item`]).

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use capital_core::duration::{pick_duration_with, DurationAdvice, DurationReason, LotToSell, FACTION_RATES, NEUTRAL_RATES};
use capital_core::liquidity::{front_of_item, hours_to_sell, rhythm_over_with, sell_chance, undercut_rate, Speed, RHYTHM, USUAL_FRONT};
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
/// Days of play the addon must have measured before the sessions it saw
/// replace the player's choice.
const MEASURED_DAYS: usize = 7;
/// What `front_stats.curve` holds: the item's share of a day's hours at the
/// front ([`front_of_item`]). (Before 0.29 it held the curve the chance of
/// selling came from: such a row reads as none until worked out again.)
#[derive(Serialize, Deserialize)]
struct StoredFront {
    front: f64,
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
    /// Where the chance comes from: `auctions` (this house's own auctions
    /// followed hour by hour, the length's test passed) or `houses` (real
    /// auctions followed at every house, [`sell_chance`]); the auctions of
    /// its cell when from this house's; whether the hours of sale were
    /// measured on the house; the segment of the liquidity card's source
    /// line (joined to the others with " · "), in the app's language.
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

    /// The advice for selling `quantity` units of an item at a house: the
    /// length of auction and how soon it sells, at `price` (the units listed
    /// before it, and how far it stands above the first real one; `None`:
    /// under the first). `margin` is what a sale adds per unit (copper, after
    /// the cut); `None` without sales a day.
    pub(crate) fn sell_advice(&self, market: &MarketKey, book: &PriceBook, item: ItemId, quantity: u64, price: Option<Copper>, margin: Copper, now: Timestamp) -> Result<Option<SellAdvice>> {
        let Some(sold) = book.sold_per_day(item).filter(|s| *s > 0.0) else { return Ok(None) };
        let first = book.first_price(item).unwrap_or(1).max(1);
        let price = price.filter(|p| *p > 0).unwrap_or(first - 1);
        let (ahead, above) = (book.front(item, price), (price as f64 / first as f64).max(1.0));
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
            above,
            sold_per_day: sold,
            sessions: &hours,
            now_hour: (now.rem_euclid(DAY) / 3_600) as u32,
            correction: 1.0,
        };
        // The chance of a listing: the one real auctions had at every house
        // (the hours of sale measured on this house's auctions when they
        // passed their test), or that of this house's own auctions for the
        // lengths whose test they passed.
        let lives = self.lives_odds(market)?;
        let rhythm = lives.as_ref().and_then(|l| l.rhythm).unwrap_or(RHYTHM);
        let q = quantity.max(1);
        let chance = |d: u32, at: u32| -> (f64, Option<u64>) {
            let prior = sell_chance(q, ahead, above, sold / 24.0 * rhythm_over_with(&rhythm, at, d), f64::from(d));
            match &lives {
                Some(l) => l.chance(d, Cell::of(sold, (above * 1_000.0).round().min(f64::from(u32::MAX)) as u32, ahead + q as f64, at), prior),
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
        // Where the chance comes from, in a line for the liquidity card.
        let from_lives = chance(a.best, lot.now_hour).1;
        let sale_hours = lives.as_ref().is_some_and(|l| l.rhythm.is_some());
        let mut odds_text = match from_lives {
            Some(n) => trf(
                &settings,
                "probabilità: da {n} aste di questa casa seguite ora per ora (un'annullata conta come sparita)",
                "chance: from {n} auctions of this house followed hour by hour (a cancelled one counts as gone)",
                &[("n", &group(&settings.language, n))],
            ),
            None => crate::analysis::tr(&settings, "probabilità: da aste vere seguite in tutte le case", "chance: from real auctions followed at every house"),
        };
        if sale_hours {
            odds_text.push_str(&crate::analysis::tr(&settings, " · ore di vendita: misurate su questa casa", " · hours of sale: measured on this house"));
        }
        Ok(Some(SellAdvice {
            duration_hours: a.best,
            p_first,
            hours_p50: hours_to_sell(q, ahead, above, sold / 24.0, f64::from(a.best), p_first),
            net_per_unit: [a.per_duration[0].net_per_unit.round() as Copper, a.per_duration[1].net_per_unit.round() as Copper, a.per_duration[2].net_per_unit.round() as Copper],
            speed: Speed::of((p24 * 10.0).round() / 10.0),
            p24,
            reason: a.reason,
            sessions,
            sessions_source: source,
            tuned_on: if tuned { cal.cases as u32 } else { 0 },
            p_prior: chosen.p_first,
            odds_source: if from_lives.is_some() { "auctions" } else { "houses" }.into(),
            odds_cases: from_lives.unwrap_or(0).min(u64::from(u32::MAX)) as u32,
            sale_hours,
            odds_text,
            personal: own.map(|r| r.text),
        }))
    }

    /// The units of an item the player's own auctions of the last 30 days
    /// sold and posted.
    pub(crate) fn own_sales(&self, item: ItemId, now: Timestamp) -> Result<(u64, u64)> {
        // (Every item of a page asks: the record is read once for them all.)
        let by_item = self.shared("own_sales", now, || self.own_sales_by_item(now))?;
        Ok(by_item.get(&item).copied().unwrap_or_default())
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
        let front = stats.as_ref().and_then(|s| s.2.as_ref()).and_then(|c| serde_json::from_str::<StoredFront>(c).ok()).map(|f| f.front).filter(|f| f.is_finite());
        let front_hours = stats.as_ref().map(|s| s.1.max(0) as u32).filter(|_| front.is_some()).unwrap_or(0);
        let (undercut_every_hours, undercut_source) = match &stats {
            Some((_, _, _, Some(u), _, _)) if *u > 0.0 => (Some(1.0 / u), Some("hours".to_string())),
            Some((_, _, _, _, Some(pairs), Some(falls))) if *pairs >= 6 && *falls > 0 => (Some(*pairs as f64 / *falls as f64), Some("scans".to_string())),
            _ => (None, None),
        };
        let net = book.fees.net_of_cut(book.sell_price(item).unwrap_or(q.market_value));
        let vendor = book.item(item).and_then(|i| i.vendor_sell).unwrap_or(0);
        let advice = self.sell_advice(market, &book, item, lot, None, net - vendor, now)?;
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
            front_share: front.unwrap_or(USUAL_FRONT),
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
    /// hourly prices (after each new snapshot).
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
        let mut rows = Vec::new();
        for (item, _) in &items {
            let history = db.history(market, *item, now - HOURS_WINDOW)?;
            let (Some(first), Some(last)) = (history.first().map(|r| r.at.div_euclid(3_600)), history.last().map(|r| r.at.div_euclid(3_600))) else { continue };
            let mut v: Vec<Option<Copper>> = vec![None; (last - first + 1) as usize];
            for r in history.iter().filter(|r| r.min_buyout > 0) {
                let i = (r.at.div_euclid(3_600) - first) as usize;
                v[i] = Some(v[i].map_or(r.min_buyout, |m: Copper| m.min(r.min_buyout)));
            }
            let seen = v.iter().flatten().count() as i64;
            if seen < 24 {
                continue;
            }
            let front = front_of_item(&v);
            let undercut = undercut_rate(&v).map(|(r, _)| r);
            if front.is_none() && undercut.is_none() {
                continue;
            }
            let json = front.and_then(|front| serde_json::to_string(&StoredFront { front }).ok()).unwrap_or_default();
            rows.push((*item, seen, json, undercut));
        }
        drop(db);
        let mut db = self.db();
        let n = db.put_front_stats(market, &rows, now)?;
        db.set_setting(&key, &now.to_string())?;
        Ok(n)
    }
}

/// Where the chance of selling comes from, in one sentence of the app's
/// language (Settings › Data).
pub(crate) fn odds_sentence(settings: &crate::Settings) -> String {
    crate::analysis::tr(
        settings,
        "Probabilità di vendita: misurata su 284.000 aste vere, messe al prezzo più basso nelle 36 case del gioco a fine dicembre 2026 e seguite fino alla fine. Conta le unità davanti alle tue, quante ne metti e quante se ne vendono in quelle ore.",
        "Chance of selling: measured on 284,000 real auctions put at the lowest price at the game's 36 houses at the end of December 2026 and followed to their end. It counts the units ahead of yours, how many you list and how many sell in those hours.",
    )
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
