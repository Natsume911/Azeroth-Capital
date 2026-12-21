//! The tables the ranges are drawn from, measured on each house's own
//! stored prices ([`capital_core::calibration`]) and kept in the store's
//! `calibration` table with their date and cases: once a day after a new
//! snapshot, and on demand (`capital calibrate`).
//!
//! Each table is measured before it is used: the price bands out of
//! sample (the first half of the days against the second; two weeks ahead
//! on a longer history, [`TWO_WEEK_DAYS`], with its own halves), the profit
//! bands day by day on the plan's own picks. A table that fails its test
//! on the house is kept, with its figures, but gives no range: the pages
//! say "first estimate" and show no band. The persistence of the margins
//! (the recipes to buy) needs its cases at every horizon.
//!
//! Beside them, the check of the 7-day forecast's pull back toward the
//! week ([`PullGate`]): the forecast's own walk-forward test on the house's
//! stored prices, scored on the last 7 complete days, group by group of the
//! house's items by copper traded a day. A group switches to "the price
//! stays" only when the pull's error is significantly worse (its whole 95 %
//! interval over 1), and back only when significantly better; otherwise it
//! keeps the last check's choice, kept in the same table.
//!
//! And the levels the 7-day forecast's spread is drawn toward
//! ([`capital_core::pool`], [`Engine::spread_prior`]): each item's spread
//! on the house's last 30 days, by category (class and subclass), over
//! the houses of the same region and ruleset stored here. The walk-forward
//! check that let it in (`capital backtest --source tk --pooling`): on the
//! 300 most traded items of EU Normal Alliance (auctionhouse.tk.gg's
//! hourly asks, to 21 December 2026), the 80 % interval score of the bands
//! 1, 3 and 7 days ahead, out of sample, was 0.981 of the item's own spread
//! (95 % interval 0.976 to 0.987) with all their days, 0.981 with the last
//! 14 days and 0.955 (0.947 to 0.965) with the last 10, the coverage of
//! the bands within a point of the own ones'.

use serde::{Deserialize, Serialize};

use capital_core::backtest::decisions::{craft_picks, price_errors, price_errors_at};
use capital_core::backtest::{BacktestSpec, PullGate, PULL_DAYS, PULL_MIN_DAYS, PULL_MIN_ITEMS};
use capital_core::calibration::{two_weeks_min_days, CalRow, MarginPersistence, PickBands, PriceBands, TWO_WEEK_HORIZON};
use capital_core::market::MarketKey;
use capital_core::{Timestamp, DAY};

use crate::{Engine, Result};

/// Days of a house's history the tables are measured on.
pub const CALIBRATION_DAYS: i64 = 30;
/// Days of history the band two weeks ahead is measured on (as much as
/// the history kept holds): its split needs [`TWO_WEEK_MIN_DAYS`].
pub const TWO_WEEK_DAYS: i64 = 90;
/// Days of prices before the first decision day of the errors (a week for
/// the usual price, less the day itself).
const WARMUP: usize = 6;
/// Days of daily prices the band two weeks ahead needs before it can be
/// measured at all (48): the 30 days kept by default have no decision day
/// whose two weeks end before the second half of the split starts.
pub const TWO_WEEK_MIN_DAYS: usize = two_weeks_min_days(WARMUP);
/// Days of history a house needs before it is measured: a week for the
/// usual price, another for the errors.
pub const MIN_DAYS: usize = 14;
/// The tables are measured again at most this often.
const EVERY: i64 = 20 * 3_600;
const STAMP: &str = "bands.at";
/// Gold a day the plans of the profit bands are made with (their picks
/// pooled).
const BUDGETS: [i64; 2] = [300 * 10_000, 5_000 * 10_000];

/// The tables of a house, as last measured.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Bands {
    pub price: Option<PriceBands>,
    pub picks: Option<PickBands>,
    pub persistence: Option<MarginPersistence>,
    /// The check of the forecast's pull, group by group of items.
    pub pull: Option<PullGate>,
    pub at: Option<Timestamp>,
}

impl Bands {
    /// The price bands when they passed their test.
    pub fn price_ok(&self) -> Option<&PriceBands> {
        self.price.as_ref().filter(|p| p.ships)
    }

    /// The profit bands when they passed theirs.
    pub fn picks_ok(&self) -> Option<&PickBands> {
        self.picks.as_ref().filter(|p| p.ships)
    }

    /// The persistence of the margins, when it has its cases.
    pub fn persistence_ok(&self) -> Option<&MarginPersistence> {
        self.persistence.as_ref().filter(|p| p.ready())
    }
}

/// What a measurement of the tables found.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct CalibrationReport {
    pub market: String,
    pub at: Timestamp,
    /// Days of history measured on, and the first and last; the days the
    /// band two weeks ahead was measured on.
    pub days: usize,
    pub first_day: Option<Timestamp>,
    pub last_day: Option<Timestamp>,
    pub two_weeks_days: usize,
    pub price: PriceBands,
    /// The profit bands in each reading (`market`, `asked`), and which one
    /// ships (none when neither passed).
    pub picks_market: PickBands,
    pub picks_asked: PickBands,
    pub picks_reading: Option<String>,
    pub persistence: MarginPersistence,
    /// The check of the 7-day forecast's pull on the last days, group by
    /// group of the house's items by copper traded a day.
    #[serde(default)]
    pub pull: PullGate,
    /// What the 7-day forecast's spread is drawn toward, by category (with
    /// [`capital_core::pool::ALL`] for every item of the house).
    #[serde(default)]
    pub spread_priors: Vec<(String, capital_core::pool::Prior)>,
}

/// The table of the spread's levels.
const SPREAD: &str = "spread";

fn spread_rows(priors: &[(String, capital_core::pool::Prior)], prefix: &str) -> Vec<CalRow> {
    priors
        .iter()
        .flat_map(|(c, p)| {
            [
                CalRow { key: format!("{prefix}mean:{c}"), value: p.mean, cases: p.items as i64 },
                CalRow { key: format!("{prefix}tau2:{c}"), value: p.tau2, cases: p.items as i64 },
            ]
        })
        .collect()
}

fn spread_priors_from(rows: &[CalRow], prefix: &str) -> std::collections::HashMap<String, capital_core::pool::Prior> {
    let mut out: std::collections::HashMap<String, capital_core::pool::Prior> = std::collections::HashMap::new();
    for r in rows {
        let Some(rest) = r.key.strip_prefix(prefix) else { continue };
        let (field, cat) = match rest.split_once(':') {
            Some(x) => x,
            None => continue,
        };
        let e = out.entry(cat.to_string()).or_insert(capital_core::pool::Prior { mean: f64::NAN, tau2: f64::NAN, items: r.cases.max(0) as usize });
        match field {
            "mean" => e.mean = r.value,
            "tau2" => e.tau2 = r.value,
            _ => {}
        }
    }
    out.retain(|_, p| p.mean.is_finite() && p.tau2.is_finite());
    out
}

pub(crate) fn prefix(market: &MarketKey, table: &str) -> String {
    format!("band:{}:{table}:", market.id())
}

fn as_tuples(rows: Vec<CalRow>) -> Vec<(String, f64, i64)> {
    rows.into_iter().map(|r| (r.key, r.value, r.cases)).collect()
}

fn as_rows(rows: Vec<(String, f64, i64)>) -> Vec<CalRow> {
    rows.into_iter().map(|(key, value, cases)| CalRow { key, value, cases }).collect()
}

impl Engine {
    /// Measures the tables of a house on its last 30 days of history (two
    /// weeks ahead: 90) and keeps them. Too little history: nothing is
    /// kept, the report says so (its `days`).
    pub fn calibrate(&self, market: &MarketKey, now: Timestamp) -> Result<CalibrationReport> {
        let since = now - CALIBRATION_DAYS * DAY;
        let db = self.db();
        let house = crate::backtest::daily_house(&db, market, since, now + 1)?;
        // Two weeks ahead on the longer history, when there is one.
        let longer = db.history_span(market)?.is_some_and(|(first, _, _)| first < since);
        let long_house = if longer { Some(crate::backtest::daily_house(&db, market, now - TWO_WEEK_DAYS * DAY, now + 1)?) } else { None };
        let items = db.items()?;
        let recipes = crate::analysis::merged_recipes(&db)?;
        drop(db);
        let mut report = CalibrationReport {
            market: market.id(),
            at: now,
            days: house.days.len(),
            first_day: house.days.first().map(|d| d * DAY),
            last_day: house.days.last().map(|d| d * DAY),
            ..Default::default()
        };
        if house.days.len() < MIN_DAYS {
            return Ok(report);
        }
        let mut errors = price_errors(&house, WARMUP);
        // Their decision days are the longer history's own: the split
        // keeps them apart.
        let long = long_house.as_ref().unwrap_or(&house);
        report.two_weeks_days = long.days.len();
        errors.extend(price_errors_at(long, WARMUP, &[TWO_WEEK_HORIZON]));
        report.price = PriceBands::test_split(&errors);
        let (picks, pairs) = craft_picks(&house, &items, &recipes, &BUDGETS, WARMUP);
        report.picks_market = PickBands::measure(&picks, false);
        report.picks_asked = PickBands::measure(&picks, true);
        report.persistence = MarginPersistence::fit(&pairs);
        // The market reading first (the plan's past picks at the price of
        // the day after); never more than asked when only that one passed.
        let shipped = if report.picks_market.ships {
            report.picks_reading = Some("market".into());
            report.picks_market.clone()
        } else if report.picks_asked.ships {
            report.picks_reading = Some("asked".into());
            report.picks_asked.clone()
        } else {
            report.picks_market.clone()
        };
        // The forecast's pull, checked on the last complete days; a group
        // its interval does not settle keeps the last check's choice (one
        // made over a window ago is not carried: none of its days are left).
        let key = prefix(market, "pull");
        let before = self
            .db()
            .calibration_run(&key)?
            .filter(|(at, _)| (0..=PULL_DAYS * DAY).contains(&(now - at)))
            .and_then(|(_, rows)| PullGate::from_rows(&as_rows(rows), &key));
        let check = BacktestSpec { targets_from: Some((now.div_euclid(DAY) - PULL_DAYS) * DAY), ..BacktestSpec::daily() };
        report.pull = PullGate::measure(&self.backtest(market, &check, CALIBRATION_DAYS as u32, now + 1)?, before.as_ref());
        let mut rows = report.price.to_rows(&prefix(market, "price"));
        rows.extend(shipped.to_rows(&prefix(market, "pick")));
        rows.extend(report.persistence.to_rows(&prefix(market, "persist")));
        rows.extend(report.pull.to_rows(&key));
        report.spread_priors = self.measure_spread_priors(market, now)?;
        rows.extend(spread_rows(&report.spread_priors, &prefix(market, SPREAD)));
        let mut db = self.db();
        db.put_calibrations(&as_tuples(rows), now, Some("ranges measured on the house's stored prices"))?;
        db.set_setting(&format!("{STAMP}:{}", market.id()), &now.to_string())?;
        Ok(report)
    }

    /// Measures the tables again when the last time is a day old (after a
    /// new snapshot). Best effort: false when nothing was measured.
    pub(crate) fn calibrate_if_due(&self, market: &MarketKey, now: Timestamp) -> Result<bool> {
        let key = format!("{STAMP}:{}", market.id());
        let last = self.db().setting(&key)?.and_then(|v| v.parse::<i64>().ok());
        if last.is_some_and(|at| now - at < EVERY && at <= now) {
            return Ok(false);
        }
        // Not enough days yet: look again in a day, without measuring.
        let days = self.db().history_span(market)?.map_or(0, |(first, last, _)| ((last - first) / DAY) as usize + 1);
        if days < MIN_DAYS {
            self.db().set_setting(&key, &now.to_string())?;
            return Ok(false);
        }
        self.calibrate(market, now)?;
        // The app's plan against the naive one on paper, on the same days;
        // the tuning on the player's results, its window moved on a day.
        let _ = self.measure_paper(market, now);
        let _ = self.recalibrate(now);
        Ok(true)
    }

    /// The tables of a house as last measured (none: never measured).
    pub fn bands(&self, market: &MarketKey) -> Result<Bands> {
        let db = self.db();
        let mut out = Bands::default();
        if let Some((at, rows)) = db.calibration_run(&prefix(market, "price"))? {
            out.price = PriceBands::from_rows(&as_rows(rows), &prefix(market, "price"));
            out.at = Some(at);
        }
        if let Some((_, rows)) = db.calibration_run(&prefix(market, "pick"))? {
            out.picks = PickBands::from_rows(&as_rows(rows), &prefix(market, "pick"));
        }
        if let Some((_, rows)) = db.calibration_run(&prefix(market, "persist"))? {
            out.persistence = MarginPersistence::from_rows(&as_rows(rows), &prefix(market, "persist"));
        }
        drop(db);
        out.pull = self.pull_gate(market)?;
        Ok(out)
    }

    /// The levels each item's 7-day spread is drawn toward ([module
    /// docs](self)): every house of `market`'s region and ruleset stored
    /// here, each item's spread from its last 30 days' forecast.
    fn measure_spread_priors(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<(String, capital_core::pool::Prior)>> {
        use capital_core::forecast::{forecast, spread_df, ForecastSpec};
        use capital_core::pool::{category, log_var_variance, Hierarchy, Row};
        let db = self.db();
        let cats: std::collections::HashMap<capital_core::ItemId, String> = db.items()?.into_iter().map(|i| (i.id, category(i.class_name.as_deref(), i.subclass_name.as_deref()))).collect();
        let mut rows = Vec::new();
        for h in capital_core::market::House::ALL {
            let m = market.with_house(h);
            let regimes = crate::hotfix::regimes_of(&db, &m)?;
            for (item, pts) in db.market_value_series(&m, now - CALIBRATION_DAYS * DAY)? {
                let known: Vec<capital_core::stats::PricePoint> = match regimes.start(item, now) {
                    Some(l) => pts.into_iter().filter(|p| p.at >= l).collect(),
                    None => pts,
                };
                let Some(f) = forecast(&known, ForecastSpec::DAILY) else { continue };
                if f.spread.is_finite() && f.spread > 0.0 {
                    let c = cats.get(&item).cloned().unwrap_or_else(|| capital_core::pool::OTHER.to_string());
                    rows.push(Row { house: m.id(), category: c, item, y: (f.spread * f.spread).ln(), v: log_var_variance(spread_df(f.observations)) });
                }
            }
        }
        drop(db);
        let levels = Hierarchy::fit(&rows);
        let house = market.id();
        Ok(levels.priors.into_iter().filter(|((h, _), _)| *h == house).map(|((_, c), p)| (c, p)).collect())
    }

    /// What `item`'s 7-day spread is drawn toward at `market`, as last
    /// measured: its category's, else every item's of the house; none
    /// before the first measure.
    pub fn spread_prior(&self, market: &MarketKey, item: &capital_core::item::ItemInfo) -> Result<Option<capital_core::pool::Prior>> {
        let key = prefix(market, SPREAD);
        let Some((_, rows)) = self.db().calibration_run(&key)? else { return Ok(None) };
        let priors = spread_priors_from(&as_rows(rows), &key);
        let c = capital_core::pool::category(item.class_name.as_deref(), item.subclass_name.as_deref());
        Ok(priors.get(&c).or_else(|| priors.get(capital_core::pool::ALL)).copied())
    }

    /// The check of the forecast's pull as last measured (none: never).
    pub fn pull_gate(&self, market: &MarketKey) -> Result<Option<PullGate>> {
        let key = prefix(market, "pull");
        Ok(self.db().calibration_run(&key)?.and_then(|(_, rows)| PullGate::from_rows(&as_rows(rows), &key)))
    }
}

/// The sentence of Settings › Data on the 7-day forecast: whether each
/// group of the house's items is drawn back toward its week or stays as it
/// is, the pull's error over the price staying's on the last days with its
/// 95 % interval, and whether the choice was kept for lack of evidence.
pub fn pull_sentence(gate: Option<&PullGate>, settings: &crate::settings::Settings) -> String {
    let t = |it: &str, en: &str| crate::analysis::tr(settings, it, en);
    // Three decimals: an interval's end next to 1 must not read as 1.
    let num = |v: f64| crate::i18n::decimal(&settings.language, &format!("{v:.3}"));
    let Some(gate) = gate.filter(|g| !g.groups.is_empty()) else {
        return t(
            "Previsioni a una settimana: ogni prezzo è riportato verso la mediana della sua settimana. Con due settimane di prezzi salvati l'app lo verifica ogni giorno contro “il prezzo resta com'è”, gruppo per gruppo di oggetti, e per un gruppo dove riportarlo fa chiaramente peggio tiene il prezzo com'è.",
            "Forecasts a week ahead: each price is drawn back toward its week's median. Once there are two weeks of saved prices the app checks this every day against “the price stays”, group by group of items, and keeps the price as it is for a group where drawing it back does clearly worse.",
        );
    };
    let parts: Vec<String> = gate
        .groups
        .iter()
        .map(|g| {
            let name = match g.group.as_str() {
                "top 100" => t("i 100 oggetti più scambiati (oro al giorno)", "the 100 busiest items (gold traded a day)"),
                "101-300" => t("i 200 seguenti", "the next 200"),
                _ => t("gli altri", "the rest"),
            };
            let verdict = if g.stays { t("il prezzo resta com'è", "the price stays as it is") } else { t("riportati verso la mediana", "drawn back toward the median") };
            let ratio = g.ratio().map(num);
            let figures = match (ratio, g.ci) {
                (Some(r), Some((lo, hi))) => format!(", {r} ({}–{})", num(lo), num(hi)),
                (Some(r), None) => format!(", {r}"),
                _ => String::new(),
            };
            let kept = if !g.kept {
                String::new()
            } else if g.ci.is_some() {
                t(", scelta tenuta per mancanza di prove", ", kept for lack of evidence")
            } else {
                crate::i18n::trf(
                    settings,
                    ", scelta tenuta per mancanza di prove ({items} oggetti su {days} giorni; la verifica ne vuole {min_items} su {min_days})",
                    ", kept for lack of evidence ({items} items over {days} days; the check needs {min_items} over {min_days})",
                    &[("items", &g.items), ("days", &g.days), ("min_items", &PULL_MIN_ITEMS), ("min_days", &PULL_MIN_DAYS)],
                )
            };
            format!("{name}: {verdict}{figures}{kept}")
        })
        .collect();
    crate::i18n::trf(
        settings,
        "Previsioni a una settimana, verificate ogni giorno sugli ultimi {days} giorni contro “il prezzo resta com'è” (errore del richiamo verso la mediana diviso quello del prezzo che resta, con l'intervallo al 95 % ricampionando oggetti e giorni; la scelta cambia solo quando tutto l'intervallo è sopra 1 o sotto 1): {groups}.",
        "Forecasts a week ahead, checked every day on the last {days} days against “the price stays” (error of the pull toward the median over that of the price staying, with its 95 % interval resampling items and days; the choice changes only when the whole interval is above 1 or below 1): {groups}.",
        &[("days", &PULL_DAYS), ("groups", &parts.join("; "))],
    )
}
