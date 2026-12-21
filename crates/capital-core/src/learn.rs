//! Personal rates: what the player's own outcomes say of each kind of
//! advice, shrunk toward the market's estimate, always with a plain reason.
//!
//! **The record** ([`OwnCase`]): one line per thing that ended, written by
//! the addon (Learn.lua, `characters[guid].learn.o`) as
//! `kind:key:at:end:exp:got:mins:emins:adv`: the kind of advice
//! ([`Strategy`]), the item (or the farm source, or the enchant's spell),
//! when it ended, how ([`End`]), the gold the player was told to expect and
//! the gold it brought, the minutes it took (from the post to the end of an
//! auction; the active minutes of a farming session), the minutes it was
//! expected to take, the number of the app's advice it answers. Kept
//! [`KEEP_DAYS`] days (the player's own observations), at most
//! [`KEEP_PER_CHARACTER`] lines a character.
//!
//! **The measures**, each from the newest [`LAST`] cases that bear on it:
//!
//! | measure | cases | model | prior |
//! |---|---|---|---|
//! | sell-through | auctions sold or expired (a cancellation is the player's choice: left out) | Beta-binomial: `p = (N0·p_m + sold) / (N0 + n)`, `N0` = [`SELL_N0`] | the market's chance of selling `p_m` ([`UNKNOWN_SALE`] when it says none) |
//! | price reached | sales and actions done with gold expected and gold brought | normal-normal on `x = got / exp` held to [`RATIO_FLOOR`]..[`RATIO_CAP`]: `m = (N0·1 + Σx) / (N0 + n)`, `N0` = [`PRICE_N0`] | 1: the market's figure is right |
//! | time to sell | auctions sold with an expected time | normal-normal on `z = ln(mins / emins)`: `μ = Σz / (N0 + n)`, factor `e^μ`, `N0` = [`HOURS_N0`] | 0: the market's time is right |
//! | gold an hour | farming and gathering sessions | normal-normal weighted by hours: `g = (H0·g_m + Σgold) / (H0 + Σhours)`, `H0` = [`HOUR_H0`] hours | the market's gold an hour `g_m`; without one, the player's own `Σgold / Σhours` |
//!
//! Every formula is the posterior mean of its model: the prior counts as
//! `N0` cases of the player's (an hour of farming for gold an hour), so
//! with few cases the estimate stays near the market's and with many it
//! moves to the player's own. Under [`MIN_CASES`] cases a measure is not
//! moved at all: the market's estimate holds.
//!
//! **Item, then kind**: for an item the measure rests on the item's own
//! cases once it has [`MIN_CASES`]; otherwise on every case of its kind
//! (all crafts, all bargains); otherwise on none. The reason says which.
//!
//! **Reasons** ([`Reason`]): the measure that moved the expected gold most
//! (sell-through, price, gold an hour; the time to sell only when none of
//! them did), said as the fact behind it: «your last 5 auctions of this
//! item sold within a day», «your last 3 auctions of this item expired»,
//! «your last 4 vendor flips made 12% less than expected». A move under
//! [`MOVED`] is "in line".
//!
//! **Never a loser promoted**: an action the market says loses gold (gold
//! at or under 0) is never adjusted ([`adjust`]), and the tie-break between
//! near-equal rows ([`break_ties`], an upper-confidence rule: the row whose
//! chance of selling is least known goes first among rows within
//! [`NEAR_TIE`] of each other) only reorders rows that earn.
//!
//! The rules are written in both the engine and the addon (Learn.lua) and
//! checked on `fixtures/parity.lua`'s `personal` and `tie_break`. The
//! constants are conventions fixed before looking at results, not
//! estimates.

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::{Timestamp, DAY};

/// Days a case is kept (the player's own observations).
pub const KEEP_DAYS: i64 = 400;
/// Cases kept a character (the newest).
pub const KEEP_PER_CHARACTER: usize = 500;
/// The newest cases a measure looks at.
pub const LAST: usize = 100;
/// Cases a measure needs before it moves.
pub const MIN_CASES: u32 = 3;
/// The market's chance of selling counts as this many of the player's
/// auctions.
pub const SELL_N0: f64 = 6.0;
/// The market's price counts as this many of the player's sales: the
/// weight the tuning gives its prior on the price realised
/// ([`crate::calibration::own::PSI_N0`]).
pub const PRICE_N0: f64 = crate::calibration::own::PSI_N0;
/// The market's time to sell counts as this many of the player's sales.
pub const HOURS_N0: f64 = 5.0;
/// The market's gold an hour counts as this many hours of the player's
/// farming.
pub const HOUR_H0: f64 = 1.0;
/// Gold brought over gold expected is held between these (one odd case
/// cannot move the mean more than that).
pub const RATIO_FLOOR: f64 = -1.0;
pub const RATIO_CAP: f64 = 3.0;
/// The newest cases alike that make a streak worth saying.
pub const STREAK: u32 = 3;
/// "Within a day", in minutes.
pub const DAY_MINUTES: i64 = 1_440;
/// The least move (relative) a reason says as one.
pub const MOVED: f64 = 0.05;
/// Rows whose rate is within this share of the one above are level.
pub const NEAR_TIE: f64 = 0.05;
/// The upper-confidence rule's width, in standard deviations.
pub const UCB_Z: f64 = 1.0;
/// The chance of selling counted when the market says none: not a sure
/// sale (the engine's `today::UNKNOWN_SALE`, the addon's `H.UNKNOWN_SALE`).
pub const UNKNOWN_SALE: f64 = 0.5;

/// A kind of advice.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Strategy {
    /// Goods from the bags (looted, gathered) sold at auction.
    Sell,
    /// Goods crafted to sell at auction.
    Craft,
    /// A bargain bought at auction to sell again there (or at the other
    /// house).
    Deal,
    /// A merchant's goods sold at auction.
    Resale,
    /// A vendor flip: bought at auction under what a merchant pays.
    Vendor,
    /// Farming creatures.
    Farm,
    /// Gathering: herbs, ore, skins, fishing, chests.
    Gather,
    /// An enchanting service.
    Service,
    /// Gear disenchanted.
    Disenchant,
}

impl Strategy {
    pub const ALL: [Strategy; 9] = [
        Strategy::Sell,
        Strategy::Craft,
        Strategy::Deal,
        Strategy::Resale,
        Strategy::Vendor,
        Strategy::Farm,
        Strategy::Gather,
        Strategy::Service,
        Strategy::Disenchant,
    ];

    pub fn as_str(self) -> &'static str {
        match self {
            Strategy::Sell => "sell",
            Strategy::Craft => "craft",
            Strategy::Deal => "deal",
            Strategy::Resale => "resale",
            Strategy::Vendor => "vendor",
            Strategy::Farm => "farm",
            Strategy::Gather => "gather",
            Strategy::Service => "service",
            Strategy::Disenchant => "disenchant",
        }
    }

    pub fn parse(s: &str) -> Option<Strategy> {
        Strategy::ALL.into_iter().find(|k| k.as_str() == s)
    }

    /// The strategy of a ranked row or a plan line by its kind: the addon's
    /// opportunities (`craft`, `vendor`, `resale`, `restock`, `deal`,
    /// `carry`, `farm`, `service`) and the engine's plan lines (`craft`,
    /// `cooldown`, `flip` — a bargain resold —, `resale`, `disenchant`,
    /// `carry`, `sell`). `None` for what is no way to earn (a stretch of a
    /// profession's path).
    pub fn of_kind(kind: &str) -> Option<Strategy> {
        Some(match kind {
            "sell" => Strategy::Sell,
            "craft" | "cooldown" => Strategy::Craft,
            "deal" | "flip" | "carry" => Strategy::Deal,
            "resale" | "restock" => Strategy::Resale,
            "vendor" => Strategy::Vendor,
            "farm" => Strategy::Farm,
            "gather" => Strategy::Gather,
            "service" => Strategy::Service,
            "disenchant" => Strategy::Disenchant,
            _ => return None,
        })
    }

    /// Ends at the auction house: sold, expired or cancelled.
    pub fn auction(self) -> bool {
        matches!(self, Strategy::Sell | Strategy::Craft | Strategy::Deal | Strategy::Resale)
    }

    /// Time spent in the world, measured as gold an hour.
    pub fn activity(self) -> bool {
        matches!(self, Strategy::Farm | Strategy::Gather)
    }
}

/// How a case ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum End {
    Sold,
    Expired,
    Cancelled,
    /// An action done (a flip sold to a merchant, a session, a service, a
    /// disenchant).
    Done,
    /// The advice skipped ("Skip for today").
    Skipped,
}

impl End {
    pub fn as_str(self) -> &'static str {
        match self {
            End::Sold => "sold",
            End::Expired => "expired",
            End::Cancelled => "cancelled",
            End::Done => "done",
            End::Skipped => "skipped",
        }
    }

    /// The addon's letter for it.
    pub fn letter(self) -> &'static str {
        match self {
            End::Sold => "s",
            End::Expired => "e",
            End::Cancelled => "c",
            End::Done => "d",
            End::Skipped => "k",
        }
    }

    pub fn parse(s: &str) -> Option<End> {
        Some(match s {
            "s" => End::Sold,
            "e" => End::Expired,
            "c" => End::Cancelled,
            "d" => End::Done,
            "k" => End::Skipped,
            _ => return None,
        })
    }
}

/// One case of the player's own record ([module docs](self)).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct OwnCase {
    pub character_id: String,
    pub strategy: Strategy,
    /// The item's id; a farm source's key (`c1234`, `h2447`); an enchant's
    /// spell.
    pub key: String,
    pub at: Timestamp,
    pub end: End,
    /// Gold the player was told to expect, and gold it brought (copper):
    /// for an auction the lot at the price expected and at the price it
    /// sold for.
    pub expected: Option<Copper>,
    pub realised: Option<Copper>,
    /// Minutes from the post to the end of an auction; a session's active
    /// minutes.
    pub minutes: Option<i64>,
    /// Minutes the auction was expected to take to sell.
    pub expected_minutes: Option<i64>,
    /// The number of the app's advice it answers.
    pub advice: Option<i64>,
}

/// The longest key kept.
const KEY_MAX: usize = 24;
/// Gold, and minutes, beyond these are no case.
const GOLD_MAX: i64 = 1_000_000_000_000;
const MINUTES_MAX: i64 = 400 * 1_440;

/// Whether a key is one the record keeps: letters and digits.
pub fn valid_key(key: &str) -> bool {
    !key.is_empty() && key.len() <= KEY_MAX && key.bytes().all(|b| b.is_ascii_alphanumeric())
}

impl OwnCase {
    /// The addon's line: `kind:key:at:end:exp:got:mins:emins:adv`, an
    /// unknown field empty.
    pub fn encode(&self) -> String {
        let opt = |v: Option<i64>| v.map(|v| v.to_string()).unwrap_or_default();
        format!(
            "{}:{}:{}:{}:{}:{}:{}:{}:{}",
            self.strategy.as_str(),
            self.key,
            self.at,
            self.end.letter(),
            opt(self.expected),
            opt(self.realised),
            opt(self.minutes),
            opt(self.expected_minutes),
            opt(self.advice)
        )
    }

    /// A line as the addon writes it; `None` for one that is not (a wrong
    /// field, a number out of bounds).
    pub fn decode(character_id: &str, text: &str) -> Option<OwnCase> {
        let f: Vec<&str> = text.split(':').collect();
        if f.len() != 9 || text.len() > 160 {
            return None;
        }
        let num = |i: usize, lo: i64, hi: i64| -> Option<Option<i64>> {
            if f[i].is_empty() {
                return Some(None);
            }
            let v: i64 = f[i].parse().ok()?;
            (lo..=hi).contains(&v).then_some(Some(v))
        };
        let key = f[1];
        if !valid_key(key) {
            return None;
        }
        Some(OwnCase {
            character_id: character_id.to_string(),
            strategy: Strategy::parse(f[0])?,
            key: key.to_string(),
            at: f[2].parse().ok().filter(|v: &i64| *v > 0)?,
            end: End::parse(f[3])?,
            expected: num(4, -GOLD_MAX, GOLD_MAX)?,
            realised: num(5, -GOLD_MAX, GOLD_MAX)?,
            minutes: num(6, 0, MINUTES_MAX)?,
            expected_minutes: num(7, 0, MINUTES_MAX)?,
            advice: num(8, 1, i64::MAX)?,
        })
    }

    /// Whether the case is still kept at `now`.
    pub fn kept(&self, now: Timestamp) -> bool {
        self.at >= now - KEEP_DAYS * DAY
    }
}

/// The newest cases a character keeps: those of the last [`KEEP_DAYS`]
/// days, at most [`KEEP_PER_CHARACTER`] each, oldest first.
pub fn prune(cases: &mut Vec<OwnCase>, now: Timestamp) {
    cases.retain(|c| c.kept(now));
    cases.sort_by(|a, b| a.character_id.cmp(&b.character_id).then(a.at.cmp(&b.at)).then_with(|| a.encode().cmp(&b.encode())));
    cases.dedup();
    let mut out: Vec<OwnCase> = Vec::with_capacity(cases.len());
    let mut i = 0;
    while i < cases.len() {
        let j = cases[i..].iter().position(|c| c.character_id != cases[i].character_id).map_or(cases.len(), |k| i + k);
        let from = j.saturating_sub(KEEP_PER_CHARACTER).max(i);
        out.extend(cases[from..j].iter().cloned());
        i = j;
    }
    *cases = out;
}

// ---------------------------------------------------------------- shrinkage

/// The Beta-binomial posterior mean: a prior chance `prior` worth `n0`
/// trials, then `successes` of `trials`.
pub fn beta_shrink(prior: f64, n0: f64, successes: f64, trials: f64) -> f64 {
    (n0 * prior + successes) / (n0 + trials)
}

/// The normal-normal posterior mean: a prior mean `prior` worth `n0`
/// cases, then cases summing to `sum` over `weight`.
pub fn normal_shrink(prior: f64, n0: f64, sum: f64, weight: f64) -> f64 {
    (n0 * prior + sum) / (n0 + weight)
}

/// Halves away from zero, to a whole number (copper, percent). The addon
/// rounds the same way.
pub fn round_half_away(x: f64) -> i64 {
    if !x.is_finite() {
        return 0;
    }
    if x >= 0.0 { (x + 0.5).floor() as i64 } else { -((-x + 0.5).floor() as i64) }
}

/// What the market says of an action now (each field when it says it).
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Market {
    /// The chance the goods sell in time.
    pub sale: Option<f64>,
    /// The gold the action is expected to bring (net, copper).
    pub gold: Option<Copper>,
    /// The sale the gold rests on (gross, copper), for the auction kinds:
    /// the price reached moves it; the gold itself when not given.
    pub revenue: Option<Copper>,
    /// Hours the goods take to sell.
    pub hours: Option<f64>,
    /// Gold an hour of the activity (copper).
    pub gold_hour: Option<Copper>,
}

/// One measure: the market's figure, the player's, the cases it rests on
/// and whether they are the item's own (else the kind's).
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Measure {
    pub market: Option<f64>,
    pub value: Option<f64>,
    pub cases: u32,
    pub item: bool,
    /// Whether the player's cases moved it ([`MIN_CASES`] of them or more).
    pub used: bool,
}

/// Why a figure is what it is.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Code {
    /// No case of the player's: the market's estimate holds.
    #[default]
    None,
    /// Fewer than [`MIN_CASES`]: the market's estimate holds.
    Few,
    /// The player's cases agree with the market within [`MOVED`].
    InLine,
    SoldWithinDay,
    Sold,
    Expired,
    /// A share of the auctions sold.
    Share,
    PriceLess,
    PriceMore,
    HoursLess,
    HoursMore,
    GoldHour,
    /// Level with the row above, less known: tried first.
    Explore,
    /// The market says the action loses gold: left as it is.
    Loses,
}

impl Code {
    pub fn as_str(self) -> &'static str {
        match self {
            Code::None => "none",
            Code::Few => "few",
            Code::InLine => "in_line",
            Code::SoldWithinDay => "sold_within_day",
            Code::Sold => "sold",
            Code::Expired => "expired",
            Code::Share => "share",
            Code::PriceLess => "price_less",
            Code::PriceMore => "price_more",
            Code::HoursLess => "hours_less",
            Code::HoursMore => "hours_more",
            Code::GoldHour => "gold_hour",
            Code::Explore => "explore",
            Code::Loses => "loses",
        }
    }

    /// Whether a figure was moved by the player's own cases.
    pub fn moved(self) -> bool {
        !matches!(self, Code::None | Code::Few | Code::InLine | Code::Loses | Code::Explore)
    }
}

/// The reason behind a personal figure: the code and its numbers (the
/// words are the engine's and the addon's, in the player's language).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Reason {
    pub code: Code,
    pub strategy: Strategy,
    /// The item's own cases (else the kind's).
    pub item: bool,
    /// Cases said («your last 5»).
    pub n: u32,
    /// The percentage said (sold, less, more).
    pub pct: u32,
    /// Gold an hour said (copper).
    pub gold: Copper,
}

impl Reason {
    fn of(code: Code, strategy: Strategy) -> Reason {
        Reason { code, strategy, item: false, n: 0, pct: 0, gold: 0 }
    }
}

/// What the player's own cases say of a kind of advice (and an item).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Personal {
    pub strategy: Strategy,
    pub key: Option<String>,
    /// Cases of the kind (any item) and of the item, not skipped, kept.
    pub cases: u32,
    pub item_cases: u32,
    /// Times the advice was skipped.
    pub skipped: u32,
    /// The chance of selling (auction kinds).
    pub sale: Option<Measure>,
    /// Gold brought over gold expected (a factor; not for activities).
    pub price: Option<Measure>,
    /// Time to sell over the time expected (a factor; auction kinds).
    pub hours: Option<Measure>,
    /// Gold an hour, copper (activities).
    pub gold_hour: Option<Measure>,
    pub reason: Reason,
}

/// The cases a measure rests on: the item's own when it has
/// [`MIN_CASES`], else the kind's, newest first, at most [`LAST`]; and
/// whether they are the item's. Empty when neither has enough.
fn level<'a>(cases: &[&'a OwnCase], key: Option<&str>, keep: impl Fn(&OwnCase) -> bool) -> (Vec<&'a OwnCase>, bool, u32) {
    let all: Vec<&OwnCase> = cases.iter().copied().filter(|c| keep(c)).collect();
    let total = all.len() as u32;
    if let Some(key) = key {
        let own: Vec<&OwnCase> = all.iter().copied().filter(|c| c.key == key).take(LAST).collect();
        if own.len() as u32 >= MIN_CASES {
            return (own, true, total);
        }
    }
    if total >= MIN_CASES {
        return (all.into_iter().take(LAST).collect(), false, total);
    }
    (Vec::new(), false, total)
}

/// The order cases are read in: the newest first, then by their line.
fn newest_first(cases: &mut [&OwnCase]) {
    cases.sort_by(|a, b| b.at.cmp(&a.at).then_with(|| a.encode().cmp(&b.encode())));
}

/// How far a figure moved from the market's, relative.
fn moved_by(value: f64, market: Option<f64>) -> f64 {
    match market {
        Some(m) if m > 0.0 => (value / m - 1.0).abs(),
        Some(_) if value > 0.0 => f64::INFINITY,
        Some(_) => 0.0,
        None => f64::INFINITY,
    }
}

/// The player's own figures for `strategy` (and the item `key`) against
/// the market's ([module docs](self)), from `cases` (any character, any
/// kind: the ones that bear on it are picked), at `now`.
pub fn personal(cases: &[OwnCase], strategy: Strategy, key: Option<&str>, market: &Market, now: Timestamp) -> Personal {
    let mut mine: Vec<&OwnCase> = cases.iter().filter(|c| c.strategy == strategy && c.kept(now) && c.at <= now + DAY).collect();
    newest_first(&mut mine);
    let skipped = mine.iter().filter(|c| c.end == End::Skipped).count() as u32;
    mine.retain(|c| c.end != End::Skipped);
    let item_cases = key.map_or(0, |k| mine.iter().filter(|c| c.key == k).count() as u32);
    let mut out = Personal {
        strategy,
        key: key.map(str::to_string),
        cases: mine.len() as u32,
        item_cases,
        skipped,
        sale: None,
        price: None,
        hours: None,
        gold_hour: None,
        reason: Reason::of(Code::None, strategy),
    };
    // (measure, magnitude, reason) of each measure that moved.
    let mut moves: Vec<(u8, f64, Reason)> = Vec::new();
    let mut most_cases = 0u32;
    let mut any_used = false;
    let mut used_cases = 0u32;

    if strategy.auction() {
        // Sell-through.
        let p_m = market.sale.filter(|p| p.is_finite()).map_or(UNKNOWN_SALE, |p| p.clamp(0.0, 1.0));
        let (set, item, total) = level(&mine, key, |c| matches!(c.end, End::Sold | End::Expired));
        most_cases = most_cases.max(total);
        let mut m = Measure { market: Some(p_m), value: Some(p_m), cases: set.len() as u32, item, used: !set.is_empty() };
        if m.used {
            let n = set.len() as f64;
            let sold = set.iter().filter(|c| c.end == End::Sold).count() as f64;
            let p = beta_shrink(p_m, SELL_N0, sold, n);
            m.value = Some(p);
            any_used = true;
            used_cases = used_cases.max(m.cases);
            let size = moved_by(p, Some(p_m));
            if size >= MOVED {
                let run = |f: &dyn Fn(&OwnCase) -> bool| set.iter().take_while(|c| f(c)).count() as u32;
                let within_day = run(&|c| c.end == End::Sold && c.minutes.is_some_and(|x| x <= DAY_MINUTES));
                let sold_run = run(&|c| c.end == End::Sold);
                let expired_run = run(&|c| c.end == End::Expired);
                let up = p >= p_m;
                let mut r = Reason { code: Code::Share, strategy, item, n: m.cases, pct: round_half_away(sold / n * 100.0) as u32, gold: 0 };
                if up && within_day >= STREAK {
                    r = Reason { code: Code::SoldWithinDay, n: within_day, pct: 0, ..r };
                } else if up && sold_run >= STREAK {
                    r = Reason { code: Code::Sold, n: sold_run, pct: 0, ..r };
                } else if !up && expired_run >= STREAK {
                    r = Reason { code: Code::Expired, n: expired_run, pct: 0, ..r };
                }
                moves.push((0, size, r));
            }
        }
        out.sale = Some(m);
    }

    if !strategy.activity() {
        // Price reached over expected.
        let (set, item, total) = level(&mine, key, |c| matches!(c.end, End::Sold | End::Done) && c.expected.is_some_and(|e| e > 0) && c.realised.is_some());
        most_cases = most_cases.max(total);
        let mut m = Measure { market: Some(1.0), value: Some(1.0), cases: set.len() as u32, item, used: !set.is_empty() };
        if m.used {
            let n = set.len() as f64;
            let sum: f64 = set.iter().map(|c| (c.realised.unwrap_or(0) as f64 / c.expected.unwrap_or(1) as f64).clamp(RATIO_FLOOR, RATIO_CAP)).sum();
            let v = normal_shrink(1.0, PRICE_N0, sum, n);
            m.value = Some(v);
            any_used = true;
            used_cases = used_cases.max(m.cases);
            let size = (v - 1.0).abs();
            if size >= MOVED {
                let pct = round_half_away((sum / n - 1.0).abs() * 100.0) as u32;
                moves.push((1, size, Reason { code: if v < 1.0 { Code::PriceLess } else { Code::PriceMore }, strategy, item, n: m.cases, pct, gold: 0 }));
            }
        }
        out.price = Some(m);
    }

    if strategy.activity() {
        // Gold an hour.
        let g_m = market.gold_hour.map(|g| g as f64);
        let (set, item, total) = level(&mine, key, |c| c.end == End::Done && c.minutes.is_some_and(|m| m > 0) && c.realised.is_some());
        most_cases = most_cases.max(total);
        let mut m = Measure { market: g_m, value: g_m, cases: set.len() as u32, item, used: !set.is_empty() };
        if m.used {
            let gold: f64 = set.iter().map(|c| c.realised.unwrap_or(0) as f64).sum();
            let hours: f64 = set.iter().map(|c| c.minutes.unwrap_or(0) as f64 / 60.0).sum();
            let v = match g_m {
                Some(g) => normal_shrink(g, HOUR_H0, gold, hours),
                None => gold / hours,
            };
            m.value = Some(v);
            any_used = true;
            used_cases = used_cases.max(m.cases);
            let size = moved_by(v, g_m);
            if size >= MOVED {
                moves.push((2, size, Reason { code: Code::GoldHour, strategy, item, n: m.cases, pct: 0, gold: round_half_away(gold / hours).max(0) }));
            }
        }
        out.gold_hour = Some(m);
    }

    let mut hours_move: Option<(f64, Reason)> = None;
    if strategy.auction() {
        // Time to sell over the time expected.
        let (set, item, total) = level(&mine, key, |c| c.end == End::Sold && c.minutes.is_some_and(|m| m > 0) && c.expected_minutes.is_some_and(|m| m > 0));
        most_cases = most_cases.max(total);
        let mut m = Measure { market: Some(1.0), value: Some(1.0), cases: set.len() as u32, item, used: !set.is_empty() };
        if m.used {
            let n = set.len() as f64;
            let sum: f64 = set.iter().map(|c| (c.minutes.unwrap_or(1) as f64 / c.expected_minutes.unwrap_or(1) as f64).ln()).sum();
            let v = normal_shrink(0.0, HOURS_N0, sum, n).exp();
            m.value = Some(v);
            any_used = true;
            used_cases = used_cases.max(m.cases);
            let size = (v - 1.0).abs();
            if size >= MOVED {
                let pct = round_half_away(((sum / n).exp() - 1.0).abs() * 100.0) as u32;
                hours_move = Some((size, Reason { code: if v < 1.0 { Code::HoursLess } else { Code::HoursMore }, strategy, item, n: m.cases, pct, gold: 0 }));
            }
        }
        out.hours = Some(m);
    }

    // The biggest move says the reason (sell-through, price, gold an hour
    // first on a tie); the time to sell only when none of them moved.
    let mut best: Option<(u8, f64, Reason)> = None;
    for mv in moves {
        if best.as_ref().map_or(true, |b| mv.1 > b.1) {
            best = Some(mv);
        }
    }
    out.reason = match (best, hours_move) {
        (Some((_, _, r)), _) => r,
        (None, Some((_, r))) => r,
        (None, None) if any_used => Reason { n: used_cases, ..Reason::of(Code::InLine, strategy) },
        (None, None) if most_cases > 0 => Reason { n: most_cases, ..Reason::of(Code::Few, strategy) },
        _ => Reason::of(Code::None, strategy),
    };
    out
}

/// The market's figures moved by the player's own ([`personal`]).
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Adjusted {
    pub gold: Option<Copper>,
    pub sale: Option<f64>,
    pub hours: Option<f64>,
    pub gold_hour: Option<Copper>,
    /// Gold × the chance of selling ([`UNKNOWN_SALE`] when none is known),
    /// as the ranking counts it.
    pub expected: Option<f64>,
    /// Whether anything moved.
    pub moved: bool,
}

/// The market's figures for the action, with the player's own where they
/// moved them: the price reached on the sale the gold rests on (the gold
/// itself for a flip, a service, a disenchant), the chance of selling, the
/// time to sell, gold an hour. An action the market says loses gold is
/// left exactly as the market says (its reason [`Code::Loses`]).
pub fn adjust(p: &Personal, market: &Market) -> (Adjusted, Reason) {
    let plain = Adjusted {
        gold: market.gold,
        sale: market.sale,
        hours: market.hours,
        gold_hour: market.gold_hour,
        expected: market.gold.map(|g| g as f64 * market.sale.unwrap_or(UNKNOWN_SALE)),
        moved: false,
    };
    if market.gold.is_some_and(|g| g <= 0) {
        return (plain, Reason::of(Code::Loses, p.strategy));
    }
    let mut a = plain;
    let value = |m: &Option<Measure>| m.as_ref().filter(|m| m.used).and_then(|m| m.value);
    if let Some(p_hat) = value(&p.sale) {
        a.sale = Some(p_hat);
    }
    if let (Some(f), Some(g)) = (value(&p.price), market.gold) {
        let base = if p.strategy.auction() { market.revenue.filter(|r| *r > 0).unwrap_or(g) } else { g };
        a.gold = Some(round_half_away(g as f64 - base as f64 * (1.0 - f)));
    }
    if let (Some(f), Some(h)) = (value(&p.hours), market.hours) {
        a.hours = Some(h * f);
    }
    if let Some(gh) = value(&p.gold_hour) {
        a.gold_hour = Some(round_half_away(gh));
        if let (Some(g), Some(m)) = (market.gold, market.gold_hour.filter(|m| *m > 0)) {
            a.gold = Some(round_half_away(g as f64 * gh / m as f64));
        }
    }
    let sale = if p.strategy.auction() { a.sale } else { market.sale };
    a.expected = a.gold.map(|g| g as f64 * sale.unwrap_or(UNKNOWN_SALE));
    a.moved = p.reason.code.moved();
    (a, p.reason)
}

pub mod sim;

// ---------------------------------------------------------------- tie-break

/// A ranked row as the tie-break reads it: its rate (copper an hour), the
/// gold the market says it brings, its chance of selling and the player's
/// cases behind that chance.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct TieRow {
    pub rate: f64,
    pub market_gold: f64,
    pub sale: Option<f64>,
    pub cases: u32,
}

/// The rate if the chance of selling were at its upper bound (the
/// posterior mean plus [`UCB_Z`] standard deviations of a Beta with
/// [`SELL_N0`] + `cases` trials), held to 1.
pub fn upper_rate(row: &TieRow) -> f64 {
    match row.sale {
        Some(p) if p > 0.0 && p.is_finite() => {
            let p = p.min(1.0);
            let sd = (p * (1.0 - p) / (SELL_N0 + f64::from(row.cases) + 1.0)).sqrt();
            row.rate * (p + UCB_Z * sd).min(1.0) / p
        }
        _ => row.rate,
    }
}

/// The ranked rows' order once near ties are broken: rows in ranking order
/// whose rate is within [`NEAR_TIE`] of the first of their run are level,
/// and among them the higher [`upper_rate`] goes first (the less known
/// sooner), then the ranking's order. A row the market says loses gold
/// (or with no positive rate) is never part of a run: it keeps its place
/// and nothing that earns moves under it. Returns the indices in the new
/// order.
pub fn break_ties(rows: &[TieRow]) -> Vec<usize> {
    let earns = |r: &TieRow| r.market_gold > 0.0 && r.rate > 0.0 && r.rate.is_finite();
    let mut out = Vec::with_capacity(rows.len());
    let mut i = 0;
    while i < rows.len() {
        if !earns(&rows[i]) {
            out.push(i);
            i += 1;
            continue;
        }
        let floor = rows[i].rate * (1.0 - NEAR_TIE);
        let mut j = i + 1;
        while j < rows.len() && earns(&rows[j]) && rows[j].rate >= floor {
            j += 1;
        }
        let mut run: Vec<usize> = (i..j).collect();
        run.sort_by(|a, b| upper_rate(&rows[*b]).total_cmp(&upper_rate(&rows[*a])).then(a.cmp(b)));
        out.extend(run);
        i = j;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOW: Timestamp = 1_797_465_600;

    fn case(strategy: Strategy, key: &str, ago_hours: i64, end: End) -> OwnCase {
        OwnCase {
            character_id: "Player-1".into(),
            strategy,
            key: key.into(),
            at: NOW - ago_hours * 3_600,
            end,
            expected: None,
            realised: None,
            minutes: None,
            expected_minutes: None,
            advice: None,
        }
    }

    fn sold(strategy: Strategy, key: &str, ago_hours: i64, minutes: i64) -> OwnCase {
        OwnCase { minutes: Some(minutes), ..case(strategy, key, ago_hours, End::Sold) }
    }

    fn market(sale: f64) -> Market {
        Market { sale: Some(sale), gold: Some(10_000), ..Default::default() }
    }

    #[test]
    fn a_line_reads_back_as_written() {
        for text in [
            "craft:12360:1797465600:s:30000:27000:300:720:42",
            "sell:2447:1797465600:e:5000::1440:600:",
            "farm:c1234:1797465600:d::45000:30::",
            "vendor:4306:1797465600:d:1200:1100:::",
            "deal:8846:1797465600:k:::::",
            "service:13890:1797465600:d:5000:-200:::",
        ] {
            let c = OwnCase::decode("Player-1", text).unwrap_or_else(|| panic!("{text}"));
            assert_eq!(c.encode(), text);
            assert_eq!(OwnCase::decode("Player-1", &c.encode()), Some(c));
        }
        for bad in ["nope:1:1797465600:s:::::", "craft:1:1797465600:z:::::", "craft:a:b:1797465600:s::::", "craft::1797465600:s:::::", "craft:1:1797465600:s:x::::", "craft:1:0:s:::::", "craft:1:1797465600:s::::-5:", "craft:1:1797465600:s:::::0"] {
            assert!(OwnCase::decode("Player-1", bad).is_none(), "{bad}");
        }
        assert!(OwnCase::decode("Player-1", "craft:1:1797465600:s:::::").is_some());
    }

    #[test]
    fn the_record_keeps_400_days_and_500_a_character() {
        let mut cases: Vec<OwnCase> = (0..600).map(|i| case(Strategy::Sell, "1", i, End::Sold)).collect();
        cases.push(case(Strategy::Sell, "1", 401 * 24, End::Sold));
        cases.push(OwnCase { character_id: "Player-2".into(), ..case(Strategy::Sell, "1", 1, End::Sold) });
        cases.push(case(Strategy::Sell, "1", 3, End::Sold));
        prune(&mut cases, NOW);
        assert_eq!(cases.iter().filter(|c| c.character_id == "Player-1").count(), 500, "the newest 500, the twin once");
        assert_eq!(cases.iter().filter(|c| c.character_id == "Player-2").count(), 1);
        assert!(cases.iter().all(|c| c.at > NOW - 600 * 3_600));
    }

    #[test]
    fn with_few_cases_the_market_holds() {
        let p = personal(&[], Strategy::Craft, Some("12360"), &market(0.8), NOW);
        assert_eq!((p.reason.code, p.sale.unwrap().value), (Code::None, Some(0.8)));
        let two = vec![case(Strategy::Craft, "12360", 1, End::Expired), case(Strategy::Craft, "12360", 2, End::Expired)];
        let p = personal(&two, Strategy::Craft, Some("12360"), &market(0.8), NOW);
        assert_eq!((p.reason.code, p.reason.n), (Code::Few, 2));
        assert_eq!(p.sale.unwrap().value, Some(0.8));
        assert!(!p.sale.unwrap().used);
        let (a, r) = adjust(&p, &market(0.8));
        assert_eq!((a.sale, a.gold, a.moved, r.code), (Some(0.8), Some(10_000), false, Code::Few));
    }

    #[test]
    fn all_expired_says_so_and_lowers_the_chance() {
        let three: Vec<OwnCase> = (1..=3).map(|h| case(Strategy::Sell, "2447", h, End::Expired)).collect();
        let p = personal(&three, Strategy::Sell, Some("2447"), &market(0.8), NOW);
        let s = p.sale.unwrap();
        assert!(s.used && s.item);
        assert!((s.value.unwrap() - 4.8 / 9.0).abs() < 1e-12);
        assert_eq!((p.reason.code, p.reason.n, p.reason.item), (Code::Expired, 3, true));
        let (a, _) = adjust(&p, &market(0.8));
        assert!(a.moved && a.sale.unwrap() < 0.8);
        assert!((a.expected.unwrap() - 10_000.0 * 4.8 / 9.0).abs() < 1e-6);
    }

    #[test]
    fn all_sold_within_a_day_says_so_and_raises_the_chance() {
        let five: Vec<OwnCase> = (1..=5).map(|h| sold(Strategy::Craft, "7076", h * 5, 600)).collect();
        let p = personal(&five, Strategy::Craft, Some("7076"), &market(0.5), NOW);
        assert!((p.sale.unwrap().value.unwrap() - 8.0 / 11.0).abs() < 1e-12);
        assert_eq!((p.reason.code, p.reason.n), (Code::SoldWithinDay, 5));
        // Slower than a day: sold, not within a day.
        let slow: Vec<OwnCase> = (1..=4).map(|h| sold(Strategy::Craft, "7076", h * 30, 2_000)).collect();
        assert_eq!(personal(&slow, Strategy::Craft, Some("7076"), &market(0.5), NOW).reason.code, Code::Sold);
    }

    #[test]
    fn mixed_cases_say_the_share() {
        let mut list: Vec<OwnCase> = Vec::new();
        for h in 1..=8 {
            list.push(if h % 2 == 0 { sold(Strategy::Deal, "8846", h, 100) } else { case(Strategy::Deal, "8846", h, End::Expired) });
        }
        let p = personal(&list, Strategy::Deal, Some("8846"), &market(0.9), NOW);
        assert_eq!((p.reason.code, p.reason.n, p.reason.pct), (Code::Share, 8, 50));
        assert!((p.sale.unwrap().value.unwrap() - (5.4 + 4.0) / 14.0).abs() < 1e-12);
        // A cancellation is the player's choice: no case of selling.
        list.push(case(Strategy::Deal, "8846", 0, End::Cancelled));
        assert_eq!(personal(&list, Strategy::Deal, Some("8846"), &market(0.9), NOW).sale.unwrap().cases, 8);
    }

    #[test]
    fn an_item_with_few_cases_rests_on_its_kind() {
        let mut list: Vec<OwnCase> = (1..=4).map(|h| sold(Strategy::Craft, "100", h, 60)).collect();
        list.push(case(Strategy::Craft, "200", 1, End::Expired));
        let p = personal(&list, Strategy::Craft, Some("200"), &market(0.5), NOW);
        let s = p.sale.unwrap();
        assert!(s.used && !s.item, "the kind's five cases");
        assert_eq!((s.cases, p.item_cases, p.cases), (5, 1, 5));
        assert_eq!((p.reason.code, p.reason.item), (Code::Share, false));
    }

    #[test]
    fn the_shrinkage_converges_to_the_players_own_rate() {
        // A player whose auctions sell 9 times in 10, the market saying 5.
        let mut last = f64::INFINITY;
        for n in [3usize, 10, 30, 100] {
            let list: Vec<OwnCase> = (0..n).map(|i| if i % 10 == 9 { case(Strategy::Sell, "1", i as i64 + 1, End::Expired) } else { sold(Strategy::Sell, "1", i as i64 + 1, 30) }).collect();
            let p = personal(&list, Strategy::Sell, Some("1"), &market(0.5), NOW).sale.unwrap().value.unwrap();
            let own = list.iter().filter(|c| c.end == End::Sold).count() as f64 / n as f64;
            let gap = (p - own).abs();
            assert!(gap < last, "{n}: {gap}");
            assert!(gap <= SELL_N0 / (SELL_N0 + n as f64) * (own - 0.5).abs() + 1e-12);
            last = gap;
        }
        assert!(last < 0.03, "{last}");
        // The newest LAST cases only.
        let list: Vec<OwnCase> = (0..300).map(|i| if i < 100 { sold(Strategy::Sell, "1", i + 1, 30) } else { case(Strategy::Sell, "1", i + 1, End::Expired) }).collect();
        assert_eq!(personal(&list, Strategy::Sell, Some("1"), &market(0.5), NOW).sale.unwrap().cases, 100);
        // The price reached, with as many cases, too.
        let list: Vec<OwnCase> = (0..100).map(|i| OwnCase { expected: Some(1_000), realised: Some(800), ..case(Strategy::Vendor, "4306", i + 1, End::Done) }).collect();
        let v = personal(&list, Strategy::Vendor, None, &market(1.0), NOW).price.unwrap().value.unwrap();
        assert!((v - (10.0 + 80.0) / 110.0).abs() < 1e-12 && (v - 0.8).abs() < 0.02);
    }

    #[test]
    fn the_price_reached_moves_the_gold_on_the_sale_it_rests_on() {
        let list: Vec<OwnCase> = (1..=10).map(|h| OwnCase { expected: Some(10_000), realised: Some(8_000), ..sold(Strategy::Craft, "1", h, 30) }).collect();
        let p = personal(&list, Strategy::Craft, Some("1"), &market(1.0), NOW);
        let f = p.price.unwrap().value.unwrap();
        assert!((f - 0.9).abs() < 1e-12, "{f}");
        // Ten sold against a sure sale move nothing there: the price is the
        // reason.
        assert_eq!((p.reason.code, p.reason.pct, p.reason.n), (Code::PriceLess, 20, 10));
        // A craft earning 20s on a sale of 1g: 10 % less on the sale takes
        // 10s off.
        let m = Market { sale: Some(1.0), gold: Some(2_000), revenue: Some(10_000), ..Default::default() };
        let (a, _) = adjust(&p, &m);
        assert_eq!(a.gold, Some(1_000));
        // A flip's gold is its own sale.
        let flips: Vec<OwnCase> = (1..=10).map(|h| OwnCase { expected: Some(1_000), realised: Some(1_300), ..case(Strategy::Vendor, "1", h, End::Done) }).collect();
        let p = personal(&flips, Strategy::Vendor, None, &Market::default(), NOW);
        assert_eq!((p.reason.code, p.reason.pct), (Code::PriceMore, 30));
        let (a, _) = adjust(&p, &Market { gold: Some(1_000), sale: Some(1.0), ..Default::default() });
        assert_eq!(a.gold, Some(1_150));
        assert!(p.sale.is_none() && p.hours.is_none());
    }

    #[test]
    fn an_odd_case_is_held() {
        let mut list: Vec<OwnCase> = (1..=4).map(|h| OwnCase { expected: Some(1_000), realised: Some(1_000), ..case(Strategy::Service, "13890", h, End::Done) }).collect();
        list.push(OwnCase { expected: Some(10), realised: Some(100_000), ..case(Strategy::Service, "13890", 5, End::Done) });
        let v = personal(&list, Strategy::Service, Some("13890"), &Market::default(), NOW).price.unwrap().value.unwrap();
        assert!((v - (10.0 + 4.0 + RATIO_CAP) / 15.0).abs() < 1e-12);
    }

    #[test]
    fn gold_an_hour_weighs_hours() {
        // Three sessions of 30 minutes making 6g each: 12g an hour, the
        // market saying 4g.
        let list: Vec<OwnCase> = (1..=3).map(|h| OwnCase { realised: Some(60_000), minutes: Some(30), ..case(Strategy::Farm, "c1234", h, End::Done) }).collect();
        let m = Market { gold: Some(20_000), gold_hour: Some(40_000), sale: Some(1.0), ..Default::default() };
        let p = personal(&list, Strategy::Farm, Some("c1234"), &m, NOW);
        let g = p.gold_hour.unwrap().value.unwrap();
        assert!((g - (40_000.0 + 180_000.0) / 2.5).abs() < 1e-9);
        assert_eq!((p.reason.code, p.reason.gold, p.reason.n), (Code::GoldHour, 120_000, 3));
        let (a, _) = adjust(&p, &m);
        assert_eq!(a.gold_hour, Some(88_000));
        assert_eq!(a.gold, Some(44_000));
        // Without a market figure the player's own is the measure.
        let p = personal(&list, Strategy::Farm, None, &Market::default(), NOW);
        assert_eq!(p.gold_hour.unwrap().value, Some(120_000.0));
        assert!(p.price.is_none() && p.sale.is_none());
    }

    #[test]
    fn the_time_to_sell_is_said_when_nothing_else_moved() {
        // Sold in a quarter of the time expected, the market sure of the sale.
        let list: Vec<OwnCase> = (1..=5).map(|h| OwnCase { expected_minutes: Some(400), ..sold(Strategy::Resale, "1", h * 30, 100) }).collect();
        let p = personal(&list, Strategy::Resale, Some("1"), &market(1.0), NOW);
        let f = p.hours.unwrap().value.unwrap();
        assert!((f - (5.0 * 0.25f64.ln() / 10.0).exp()).abs() < 1e-12);
        assert_eq!((p.reason.code, p.reason.pct), (Code::HoursLess, 75));
        let (a, _) = adjust(&p, &Market { hours: Some(8.0), ..market(1.0) });
        assert!((a.hours.unwrap() - 8.0 * f).abs() < 1e-12);
    }

    #[test]
    fn cases_that_agree_with_the_market_are_in_line() {
        let list: Vec<OwnCase> = (1..=10).map(|h| if h % 2 == 0 { sold(Strategy::Sell, "1", h * 30, 2_000) } else { case(Strategy::Sell, "1", h * 30, End::Expired) }).collect();
        let p = personal(&list, Strategy::Sell, Some("1"), &market(0.5), NOW);
        assert_eq!((p.reason.code, p.reason.n), (Code::InLine, 10));
        assert!(!adjust(&p, &market(0.5)).0.moved);
    }

    #[test]
    fn a_strategy_the_market_says_loses_gold_is_never_promoted() {
        let five: Vec<OwnCase> = (1..=5).map(|h| OwnCase { expected: Some(100), realised: Some(300), ..sold(Strategy::Craft, "9", h, 30) }).collect();
        let p = personal(&five, Strategy::Craft, Some("9"), &market(0.2), NOW);
        let loses = Market { sale: Some(0.2), gold: Some(-500), revenue: Some(1_000), ..Default::default() };
        let (a, r) = adjust(&p, &loses);
        assert_eq!((a.gold, a.sale, a.moved, r.code), (Some(-500), Some(0.2), false, Code::Loses));
        let zero = Market { gold: Some(0), ..loses };
        assert_eq!(adjust(&p, &zero).0.gold, Some(0));
        // In the tie-break a loser keeps its place and nothing earning moves
        // under it; a loser never goes over a row that earns.
        let rows = [
            TieRow { rate: 1_000.0, market_gold: 500.0, sale: Some(0.9), cases: 50 },
            TieRow { rate: 990.0, market_gold: 400.0, sale: Some(0.5), cases: 0 },
            TieRow { rate: 985.0, market_gold: -10.0, sale: Some(0.1), cases: 0 },
            TieRow { rate: 980.0, market_gold: 300.0, sale: Some(0.2), cases: 0 },
        ];
        let order = break_ties(&rows);
        assert_eq!(order, vec![1, 0, 2, 3]);
        let pos = |i: usize| order.iter().position(|x| *x == i).unwrap();
        assert!(pos(2) > pos(0) && pos(2) > pos(1));
    }

    #[test]
    fn near_ties_go_to_the_less_known() {
        let rows = [
            TieRow { rate: 1_000.0, market_gold: 500.0, sale: Some(0.8), cases: 80 },
            TieRow { rate: 960.0, market_gold: 500.0, sale: Some(0.8), cases: 0 },
            TieRow { rate: 900.0, market_gold: 500.0, sale: Some(0.8), cases: 0 },
        ];
        assert_eq!(break_ties(&rows), vec![1, 0, 2], "the third is not level with the first");
        assert!(upper_rate(&rows[1]) > upper_rate(&rows[0]));
        // Equal evidence: the ranking's order stays.
        let same = [rows[1], rows[1]];
        assert_eq!(break_ties(&same), vec![0, 1]);
        // A sure sale has no upper bound to reach.
        assert_eq!(upper_rate(&TieRow { rate: 10.0, market_gold: 1.0, sale: Some(1.0), cases: 0 }), 10.0);
        assert_eq!(upper_rate(&TieRow { rate: 10.0, market_gold: 1.0, sale: None, cases: 0 }), 10.0);
    }

    #[test]
    fn skips_are_counted_apart() {
        let list = vec![case(Strategy::Deal, "1", 1, End::Skipped), case(Strategy::Deal, "1", 2, End::Skipped)];
        let p = personal(&list, Strategy::Deal, Some("1"), &market(0.5), NOW);
        assert_eq!((p.skipped, p.cases, p.reason.code), (2, 0, Code::None));
    }

    #[test]
    fn kinds_of_rows_and_lines() {
        assert_eq!(Strategy::of_kind("flip"), Some(Strategy::Deal));
        assert_eq!(Strategy::of_kind("vendor"), Some(Strategy::Vendor));
        assert_eq!(Strategy::of_kind("restock"), Some(Strategy::Resale));
        assert_eq!(Strategy::of_kind("cooldown"), Some(Strategy::Craft));
        assert_eq!(Strategy::of_kind("path"), None);
        for s in Strategy::ALL {
            assert_eq!(Strategy::parse(s.as_str()), Some(s));
            assert_eq!(Strategy::of_kind(s.as_str()), Some(s));
        }
        assert_eq!(round_half_away(2.5), 3);
        assert_eq!(round_half_away(-2.5), -3);
        assert_eq!(round_half_away(f64::NAN), 0);
    }
}
