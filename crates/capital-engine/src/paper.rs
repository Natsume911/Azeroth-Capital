//! The app's plan against a naive plan on paper: on the house's stored
//! prices of the last 30 days, the plan of the crafts the app makes and a
//! plan fixed in advance (every recipe that pays at today's price, richest
//! first, with no share of the sales, no ceiling and no liquidity), with
//! the same gold on the same days, scored on the day after
//! ([`capital_core::backtest::decisions::paper`]). What it may say: "On
//! your market's prices of the last 30 days, the app's plan would have made
//! more than the naive plan on 21 days of 26. It is a sum on asked prices,
//! not on sales." Never "you earned X more thanks to the app": a comparison
//! on paper is not a measure of play.
//!
//! The sentence reads the days at the price asked the day after with no
//! more units sold than the item's sales of a day (the rest at the
//! merchant's price): the decision test's readings count every unit as
//! sold and cannot punish units nobody would buy, while the cap is harsh on
//! units that would sell over the next days: the truth lies between. When
//! the two say different things (on two real houses the naive plan made
//! more on 19 to 21 days of 21 counting every unit, the app's on 15 to 21
//! with the cap), the sentence gives both and no verdict. It is measured
//! once a day with the house's tables and kept.

use serde::{Deserialize, Serialize};

use capital_core::backtest::decisions::{paper, PaperReading, PaperReport};
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::{Timestamp, DAY};

use crate::analysis::tr;
use crate::{Engine, Result};

const KEY: &str = "paper.v1";
/// Days of prices the comparison looks at.
pub const PAPER_DAYS: i64 = 30;
/// Gold a day when no character of the market is known.
const DEFAULT_BUDGET: Copper = 300 * 10_000;
/// Days scored before the comparison is said.
pub const PAPER_MIN_DAYS: usize = 10;

/// One reading of the comparison.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PaperLine {
    /// `market`, `asked`, `asked_within_sales`.
    pub reading: String,
    pub days: u32,
    pub app_better: u32,
    /// Mean realised a day on paper, and the app's minus the naive plan's
    /// with its 95 % interval (copper).
    pub app_mean: f64,
    pub naive_mean: f64,
    pub diff: f64,
    pub diff_low: f64,
    pub diff_high: f64,
}

/// The comparison as last measured.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PaperRecord {
    pub at: Timestamp,
    pub market: String,
    pub budget: Copper,
    pub first_day: Option<Timestamp>,
    pub last_day: Option<Timestamp>,
    /// Per reading; the sentence uses `asked_within_sales`.
    pub lines: Vec<PaperLine>,
    /// "On your market's prices of the last 30 days, ..." in the app's
    /// language (empty under [`PAPER_MIN_DAYS`] days).
    #[serde(default)]
    pub text: String,
}

fn reading_key(r: PaperReading) -> &'static str {
    match r {
        PaperReading::Market => "market",
        PaperReading::Asked => "asked",
        PaperReading::AskedWithinSales => "asked_within_sales",
    }
}

impl Engine {
    /// The comparison over the last `days` days before `until`, with
    /// `budget` gold a day. Reads only.
    pub fn backtest_paper(&self, market: &MarketKey, budget: Copper, days: u32, until: Timestamp) -> Result<PaperReport> {
        let since = until - i64::from(days.max(1)) * DAY;
        let db = self.db();
        let items = db.items()?;
        let house = crate::backtest::daily_house(&db, market, since, until)?;
        let recipes = crate::analysis::merged_recipes(&db)?;
        drop(db);
        Ok(paper(&house, &items, &recipes, budget, 6))
    }

    /// Measures the comparison on the market's last 30 days with the gold
    /// of its crafter and keeps it.
    pub fn measure_paper(&self, market: &MarketKey, now: Timestamp) -> Result<PaperRecord> {
        let budget = self.planning_character(market, None)?.map(|c| c.money).filter(|m| *m > 0).unwrap_or(DEFAULT_BUDGET);
        let r = self.backtest_paper(market, budget, PAPER_DAYS as u32, now + 1)?;
        let rec = PaperRecord {
            at: now,
            market: market.id(),
            budget,
            first_day: r.days.first().map(|d| d.day),
            last_day: r.days.last().map(|d| d.day),
            lines: PaperReading::ALL
                .iter()
                .map(|reading| {
                    let s = r.score(*reading);
                    PaperLine {
                        reading: reading_key(*reading).into(),
                        days: s.days as u32,
                        app_better: s.app_better as u32,
                        app_mean: s.app_mean,
                        naive_mean: s.naive_mean,
                        diff: s.diff,
                        diff_low: s.ci.0,
                        diff_high: s.ci.1,
                    }
                })
                .collect(),
            text: String::new(),
        };
        if let Ok(j) = serde_json::to_string(&rec) {
            self.db().set_setting(KEY, &j)?;
        }
        self.paper_text(rec)
    }

    fn paper_text(&self, mut rec: PaperRecord) -> Result<PaperRecord> {
        let settings = self.settings()?;
        let line = |r: &str| rec.lines.iter().find(|l| l.reading == r).filter(|l| l.days as usize >= PAPER_MIN_DAYS).cloned();
        rec.text = match line("asked_within_sales") {
            Some(l) => {
                let all = line("asked");
                // The two ways of counting disagree: neither is said as the
                // verdict, both are, with what decides between them.
                match all.filter(|a| (2 * a.app_better < a.days) != (2 * l.app_better < l.days)) {
                    Some(a) => {
                        let (naive, app) = (a.days - a.app_better, l.app_better);
                        tr(
                            &settings,
                            &format!("Sulla carta, sui prezzi del tuo mercato degli ultimi 30 giorni, il confronto con un piano ingenuo dipende da quante unità il mercato compra davvero: se compra tutto quello che metti in vendita, rende di più il piano ingenuo in {naive} giorni su {}; se compra al massimo un giorno di vendite, rende di più quello dell'app in {app} giorni su {}. Quante ne compra davvero lo dirà il tuo registro. È un conto su prezzi chiesti, non su vendite.", a.days, l.days),
                            &format!("On paper, on your market's prices of the last 30 days, the comparison with a naive plan rests on how many units the market really buys: if it buys all you list, the naive plan makes more on {naive} days of {}; if it buys no more than a day's sales, the app's plan makes more on {app} days of {}. How many it really buys, your record will say. It is a sum on asked prices, not on sales.", a.days, l.days),
                        )
                    }
                    None => tr(
                        &settings,
                        &format!("Sui prezzi del tuo mercato degli ultimi 30 giorni, il piano dell'app avrebbe reso più del piano ingenuo in {} giorni su {}. È un conto su prezzi chiesti, non su vendite.", l.app_better, l.days),
                        &format!("On your market's prices of the last 30 days, the app's plan would have made more than the naive plan on {} days of {}. It is a sum on asked prices, not on sales.", l.app_better, l.days),
                    ),
                }
            }
            None => String::new(),
        };
        Ok(rec)
    }

    /// The comparison as last measured (`None`: never measured).
    pub fn paper_record(&self) -> Result<Option<PaperRecord>> {
        let Some(rec) = self.db().setting(KEY)?.and_then(|j| serde_json::from_str::<PaperRecord>(&j).ok()) else { return Ok(None) };
        Ok(Some(self.paper_text(rec)?))
    }
}
