//! A gold goal from nothing: "100 g in a week" for a character that may
//! have 1 copper. For such a player the limit is time and level, not
//! capital, so the plan allocates play time as well as gold, up a capital
//! ladder (docs/GOAL.md says it in plain words).
//!
//! * **The goal** ([`next_round`], [`TARGETS_GOLD`], [`DEADLINE_DAYS`]): a
//!   target from the presets (or the next round amount above the gold), a
//!   deadline from the presets, and the play time a day from the time
//!   chips ([`chip_minutes`]: the stated minutes until a week of play is
//!   measured, then the player's own).
//! * **The activities** ([`Activity`]): what the character can do, each
//!   with its gold an hour (`None`: not measured yet), how long the house
//!   takes it in a day (the demand cap), its rate past that cap, the gold
//!   it ties up an hour, the least gold to start, the days until the gold
//!   is back, the share of its value the market moves, and where each
//!   number comes from ([`Basis`]). The engine and the addon build them
//!   from their own sources; the rules here are the same on both sides
//!   (`fixtures/parity.lua`'s `goal_*` cases).
//! * **A day's plan** ([`plan_day`]): the minutes and the gold spendable
//!   (the gold less the reserve) go where they bring the most, each
//!   activity up to its cap, then past the cap at its lower rate; an
//!   activity that needs gold starts only when its first unit is paid for.
//!   What a purchase brings counts what lots like it really fetched
//!   ([`LOTS`]): one whose margin that takes away is not made. Four orders
//!   are worked out and the best kept: the gold an hour, the return on the
//!   gold for each day it is tied up, and the return left once the time is
//!   paid at two values ([`TIME_VALUES`]). Once the gold and the goods on
//!   sale make the target, nothing more is bought ([`left_for`]).
//!   With 1 copper only the activities that need none fit (rung
//!   [`Rung::Zero`]); as the gold grows, merchant resales and vendor flips,
//!   then crafts, then trading at the auction house come in by themselves.
//! * **The ladder** ([`ladder`]): the mean path day by day (a day played
//!   at the share of days played), the plan worked out again each day from
//!   the gold of that day, so the plan changes when the gold crosses a
//!   rung; when each rung comes in.
//! * **The odds** ([`odds`]): a Monte Carlo over the same days, as
//!   [`crate::goal`]'s: days not played, a day's spread, the market's
//!   regime as a walk whose spread on each day is the one measured
//!   ([`crate::goal::regime_sd`], [`regime_steps`]), the gold of purchases
//!   back only when their goods sell, and what comes back drawn from what
//!   lots really fetched and when ([`LOTS`]: a purchase can lose gold or
//!   sell late). The chance by the deadline
//!   and by every day after, the day by which it is likely ([`LIKELY`]).
//!   The generator ([`Rng31`]) and every rounding are the addon's too, so
//!   the addon alone gives the same odds.
//! * **The levers** ([`levers`]): one change at a time (more time a day,
//!   one more day a week, a gathering profession, the reserve put to
//!   work), on the same draws, with what each does to the odds and the
//!   date.
//! * **The longer deadline** ([`longer`]): when the goal is not likely by
//!   its deadline, the next longer preset that makes it likely, else the
//!   largest smaller amount likely within a month, on the draws it would
//!   have once switched to.
//! * **The next steps** ([`next_steps`]): the day's plan as single trips
//!   (sell what is held, the purchases and crafts while in town, then farm
//!   blocks sized by the time chip, each followed by the trip that sells
//!   its loot), the first [`STEPS`] of them; worked out again after every
//!   action, so they refill as each is done.
//! * **The checkpoint** ([`Checkpoint`], [`realisation`]): each session's
//!   planned and real gold and time; what the player realises of the
//!   plan's figures, shrunk toward the plan with few sessions; the real
//!   gold an hour of play when nothing else is measured.
//!
//! What it cannot see: a large purchase to come, prices that change for
//! good, a pace that changes with the level. The chance is "if you play as
//! you said and make no extraordinary purchase".

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::outcome::{inverse_normal, tenths};

/// The targets offered, in gold.
pub const TARGETS_GOLD: [i64; 4] = [50, 100, 250, 500];
/// The deadlines offered, in days: a week, two weeks, a month.
pub const DEADLINE_DAYS: [u32; 3] = [7, 14, 30];
/// The steps shown at once.
pub const STEPS: usize = 3;
/// Paths simulated (the addon simulates as many).
pub const PATHS: usize = 500;
/// The days followed at most, for the date by which it is likely (as
/// [`crate::goal::MAX_HORIZON`]).
pub const HORIZON: usize = 120;
/// "Likely": the share of the paths that arrive by the date said.
pub const LIKELY: f64 = 0.8;
/// Sessions of the player's own before the plan's figures and the real
/// ones weigh the same: `n / (n + SHRINK)`. Seven is a starting value (as
/// [`crate::goal::ANCHOR_DAYS`]), not an estimate.
pub const SHRINK: f64 = 7.0;
/// A session shorter than this (minutes) is no checkpoint.
pub const MIN_SESSION_MINUTES: f64 = 5.0;
/// Minutes of sessions before their gold an hour is said (as
/// [`crate::session::MIN_PACE_SECS`]).
pub const MIN_PACE_MINUTES: f64 = 10.0;
/// Checkpoints kept per character, and for how long (the player's own
/// observations: 400 days).
pub const KEEP_CHECKPOINTS: usize = 60;
pub const KEEP_DAYS: i64 = 400;
/// Play days measured before the time chips read the player's own minutes
/// (as Today's time choice).
pub const MIN_PLAY_DAYS: usize = 7;
/// The spread of a day's gold until the player's sessions measure it: the
/// plan's value from one day to the next on a real month of a European
/// house ([`crate::goal::regime_sd`] at one day).
pub const DAY_SD: f64 = 0.22;
/// How far a farm's gold an hour may be from what it will be after so many
/// kills, nodes or casts ([`pace_doubt`]): the variance one of them leaves,
/// and the least spread. Measured on simulated sessions of ten minutes to
/// five hours, kills with uneven gaps and lucky drops.
pub const PACE_DOUBT: f64 = 1.5;
pub const PACE_DOUBT_LEAST: f64 = 0.1;
/// The kills a pace measured on other spots counts as, for a spot never
/// farmed.
pub const ELSEWHERE: u64 = 10;
/// The share of the minutes farmed until the sessions say it, and the
/// seconds it weighs ([`active_share`]).
pub const ACTIVE: f64 = 0.92;
pub const ACTIVE_WEIGHT: f64 = 1_800.0;
/// Minutes of farming that measure a pace ([`crate::session::MIN_PACE_SECS`]).
pub const MEASURE_MINUTES: f64 = 10.0;
/// One day in seconds.
const DAY_SECS: i64 = 86_400;

/// What a lot put on sale really fetched, and when.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Lot {
    /// The share of the lots up to and with this row.
    pub upto: f64,
    /// What it fetched over what was expected (after the cut and the
    /// deposits lost; what never sold, at a merchant's price).
    pub fetched: f64,
    /// The share of it back on the day expected and on the day after; the
    /// rest two days after.
    pub first: f64,
    pub second: f64,
}

/// Lots put on sale through the hours that really followed (7,296 lots of
/// two European houses, 19 days of the hourly sales of auctionhouse.tk.gg
/// in November and December 2026): a quarter of a day's sales, at the
/// house's price or one copper under it, never up, three 24-hour listings
/// at most ([`crate::backtest::supply`]'s rules), at a price no more than a
/// quarter over the week's usual one. The worst first.
pub const LOTS: [Lot; 7] = [
    Lot { upto: 0.02, fetched: 0.40, first: 0.16, second: 0.29 },
    Lot { upto: 0.05, fetched: 0.68, first: 0.32, second: 0.48 },
    Lot { upto: 0.10, fetched: 0.81, first: 0.41, second: 0.46 },
    Lot { upto: 0.20, fetched: 0.90, first: 0.62, second: 0.32 },
    Lot { upto: 0.35, fetched: 0.96, first: 0.82, second: 0.16 },
    Lot { upto: 0.50, fetched: 0.99, first: 0.92, second: 0.08 },
    Lot { upto: 1.00, fetched: 1.00, first: 1.00, second: 0.00 },
];

/// What a lot fetches on average ([`LOTS`]).
pub const LOT_MEAN: f64 = 0.9514;

/// The lot at `u` (0 to 1: the share of the lots that did worse).
pub fn lot(u: f64) -> &'static Lot {
    LOTS.iter().find(|l| u < l.upto).unwrap_or(&LOTS[LOTS.len() - 1])
}

/// The values of an hour of play the purchases are ranked at, besides
/// none at all: what farming brings (0), and this share of the way from it
/// to the best gold an hour there is.
pub const TIME_VALUES: [f64; 2] = [0.0, 0.15];

/// The time chips: little time, the usual, plenty.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Chip {
    Short,
    Usual,
    Long,
}

impl Chip {
    pub const ALL: [Chip; 3] = [Chip::Short, Chip::Usual, Chip::Long];

    pub fn as_str(self) -> &'static str {
        match self {
            Chip::Short => "short",
            Chip::Usual => "usual",
            Chip::Long => "long",
        }
    }

    pub fn parse(s: &str) -> Option<Chip> {
        Chip::ALL.into_iter().find(|c| c.as_str() == s)
    }

    /// The minutes a day it gives until the player's days are measured:
    /// Today's stated minutes (20, 45, 90; `today.rs` DECLARED_MINUTES),
    /// one session a day.
    pub fn stated_minutes(self) -> f64 {
        match self {
            Chip::Short => 20.0,
            Chip::Usual => 45.0,
            Chip::Long => 90.0,
        }
    }

    /// The quantile of the player's own minutes a day it reads: the
    /// quarter, the middle, three quarters (as Today's time choice).
    pub fn quantile(self) -> f64 {
        match self {
            Chip::Short => 0.25,
            Chip::Usual => 0.5,
            Chip::Long => 0.75,
        }
    }

    /// The longest farming block of a step (minutes): with little time the
    /// whole of it, the usual Today's farm row (30), plenty of time 45, then
    /// the trip that sells the loot.
    pub fn step_minutes(self) -> f64 {
        match self {
            Chip::Short => 20.0,
            Chip::Usual => 30.0,
            Chip::Long => 45.0,
        }
    }

    /// The next chip up (the lever "more time").
    pub fn up(self) -> Option<Chip> {
        match self {
            Chip::Short => Some(Chip::Usual),
            Chip::Usual => Some(Chip::Long),
            Chip::Long => None,
        }
    }
}

/// The minutes a day a chip gives, and whether they are the player's own:
/// with [`MIN_PLAY_DAYS`] days played (`days`: the minutes of each day
/// played), the chip's quantile of them; else the stated minutes.
pub fn chip_minutes(chip: Chip, days: &[f64]) -> (f64, bool) {
    let mut played: Vec<f64> = days.iter().copied().filter(|m| m.is_finite() && *m > 0.0).collect();
    if played.len() < MIN_PLAY_DAYS {
        return (chip.stated_minutes(), false);
    }
    (crate::calibration::quantile(&mut played, chip.quantile()), true)
}

/// The share of days played, from the days measured since the first
/// (`None`: fewer than [`MIN_PLAY_DAYS`] days known): the player's own
/// statement (a time a day) stands until then.
pub fn play_share(days_known: usize, days_played: usize) -> Option<f64> {
    (days_known >= MIN_PLAY_DAYS).then(|| (days_played.min(days_known) as f64 / days_known as f64).clamp(0.0, 1.0))
}

/// The next round amount strictly above `gold` (copper): 10, 25, 50,
/// 100, 250, 500, 1 000 g and on (1, 2.5, 5 times a power of ten).
pub fn next_round(gold: Copper) -> Copper {
    let mut base: i64 = 10;
    loop {
        for m in [10, 25, 50] {
            let v = base / 10 * m * 10_000;
            if v > gold {
                return v;
            }
        }
        if base > 1_000_000_000 {
            return gold.saturating_add(1);
        }
        base *= 10;
    }
}

/// The rungs of the ladder, in the order the gold opens them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Rung {
    /// No gold needed: farming, gathering, fishing, selling what is held.
    Zero,
    /// A few gold: merchant goods resold at auction, vendor flips.
    Merchant,
    /// Cheap crafts that sell.
    Craft,
    /// Trading at the auction house: bargains, carries, gear to disenchant.
    Trade,
}

impl Rung {
    pub fn as_str(self) -> &'static str {
        match self {
            Rung::Zero => "zero",
            Rung::Merchant => "merchant",
            Rung::Craft => "craft",
            Rung::Trade => "trade",
        }
    }

    pub fn index(self) -> u8 {
        self as u8
    }

    /// The rung of an activity's kind (`farm`, `gather`, `fish`, `sell`,
    /// `junk`, `service`; `resale`, `vendor`; `craft`, `cooldown`; `flip`,
    /// `carry`, `disenchant`, `deal`).
    pub fn of_kind(kind: &str) -> Rung {
        match kind {
            "resale" | "vendor" | "restock" => Rung::Merchant,
            "craft" | "cooldown" => Rung::Craft,
            "flip" | "carry" | "disenchant" | "deal" => Rung::Trade,
            _ => Rung::Zero,
        }
    }
}

/// How an activity repeats.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Repeat {
    /// As long as there is time (farming), the cap a day.
    Hourly,
    /// Its batch every day (crafts, resales: a day's sales).
    Daily,
    /// Once (a bargain found now, what the bags hold).
    Once,
}

impl Repeat {
    pub fn as_str(self) -> &'static str {
        match self {
            Repeat::Hourly => "hourly",
            Repeat::Daily => "daily",
            Repeat::Once => "once",
        }
    }
}

/// Where an activity's numbers come from.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Basis {
    /// The player's own pace on this spot (10 active minutes at least).
    MeasuredHere,
    /// The player's own pace on other spots of the same kind (creatures,
    /// nodes, fishing), on this spot's worth a kill.
    MeasuredElsewhere,
    /// The player's real gold an hour over the sessions checked.
    Sessions,
    /// The house's prices (a scan, the app) and the addon's minutes of an
    /// action.
    Prices,
    /// Not measured: a block to measure it first.
    Unmeasured,
}

impl Basis {
    pub fn as_str(self) -> &'static str {
        match self {
            Basis::MeasuredHere => "measured_here",
            Basis::MeasuredElsewhere => "measured_elsewhere",
            Basis::Sessions => "sessions",
            Basis::Prices => "prices",
            Basis::Unmeasured => "unmeasured",
        }
    }
}

/// Where a step happens.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Place {
    Farm,
    Merchant,
    Auction,
    Craft,
    Bank,
}

impl Place {
    pub fn as_str(self) -> &'static str {
        match self {
            Place::Farm => "farm",
            Place::Merchant => "merchant",
            Place::Auction => "auction",
            Place::Craft => "craft",
            Place::Bank => "bank",
        }
    }

    pub fn parse(s: &str) -> Option<Place> {
        [Place::Farm, Place::Merchant, Place::Auction, Place::Craft, Place::Bank].into_iter().find(|p| p.as_str() == s)
    }
}

/// Something the character can do toward the goal.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Activity {
    /// Unique among the activities (`farm:c1234`, `resale:2589` …).
    pub key: String,
    pub kind: String,
    pub rung: Rung,
    pub repeat: Repeat,
    pub basis: Basis,
    /// Gold an hour (copper) while the market takes it all; `None`: not
    /// measured (a block to measure it).
    pub per_hour: Option<f64>,
    /// Minutes a day at that rate: the batch of a daily or one-off
    /// activity, the market's cap of a farm spot; `None`: no cap.
    pub cap_minutes: Option<f64>,
    /// Gold an hour past the cap (a farm spot's loot at merchants' prices).
    pub after_hour: f64,
    /// The shortest block worth starting (minutes, the way there in).
    pub min_minutes: f64,
    /// Gold tied up by an hour of it (its purchases), back with the
    /// profit after `cash_days`.
    pub capital_hour: f64,
    /// The least gold to start (one unit).
    pub unit_cost: f64,
    pub cash_days: u32,
    /// The share of its value priced by the auction house (moved by the
    /// market's regime); the rest is a merchant's price or coins.
    pub market: f64,
    /// The places of a block, in order (a resale: merchant, auction).
    pub legs: Vec<Place>,
    /// A profession it needs that the character lacks (the lever); it is
    /// left out of the plan until then.
    pub needs: Option<String>,
    /// Sessions or cases behind the figure.
    pub evidence: u32,
    /// How far the gold an hour may be from what it will be: the spread of
    /// its logarithm ([`pace_doubt`]; 0: taken as said).
    #[serde(default)]
    pub doubt: f64,
}

impl Activity {
    /// A zero-capital activity with a rate (tests, glue).
    pub fn hourly(key: &str, kind: &str, per_hour: Option<f64>) -> Activity {
        Activity {
            key: key.into(),
            kind: kind.into(),
            rung: Rung::of_kind(kind),
            repeat: Repeat::Hourly,
            basis: if per_hour.is_some() { Basis::MeasuredHere } else { Basis::Unmeasured },
            per_hour,
            cap_minutes: None,
            after_hour: 0.0,
            min_minutes: MEASURE_MINUTES,
            capital_hour: 0.0,
            unit_cost: 0.0,
            cash_days: 0,
            market: 1.0,
            legs: vec![Place::Farm, Place::Merchant],
            needs: None,
            evidence: 0,
            doubt: 0.0,
        }
    }

    /// A batch: `gold` of profit in `minutes`, tying up `capital` until
    /// its gold is back (`cash_days`, 1 here), `unit_cost` to start; any
    /// part of it the gold pays for can be done.
    pub fn batch(key: &str, kind: &str, repeat: Repeat, gold: f64, minutes: f64, capital: f64, unit_cost: f64) -> Activity {
        let minutes = minutes.max(1.0);
        let cash_days = u32::from(capital > 0.0);
        // A craft of materials already held: no purchase first.
        let mut legs = legs_of(kind);
        if capital <= 0.0 && matches!(kind, "craft" | "cooldown" | "disenchant") {
            legs.remove(0);
        }
        Activity {
            key: key.into(),
            kind: kind.into(),
            rung: Rung::of_kind(kind),
            repeat,
            basis: Basis::Prices,
            per_hour: Some(gold * 60.0 / minutes),
            cap_minutes: Some(minutes),
            after_hour: 0.0,
            min_minutes: 0.0,
            capital_hour: capital.max(0.0) * 60.0 / minutes,
            unit_cost: unit_cost.max(0.0),
            cash_days,
            market: 1.0,
            legs,
            needs: None,
            evidence: 0,
            doubt: 0.0,
        }
    }

    /// Whether its gold (all or part) waits for a buyer at auction: what
    /// it fetches is a lot's ([`LOTS`]).
    pub fn auctioned(&self) -> bool {
        self.cash_days > 0 && self.market > 0.0
    }

    /// The days its purchases' gold is tied up (1 without any).
    fn days_tied(&self) -> f64 {
        if self.capital_hour > 0.0 { f64::from(self.cash_days.max(1)) } else { 1.0 }
    }

    /// Gold an hour at `rate` once its lots fetch what lots do on average.
    fn worth(&self, rate: f64) -> f64 {
        if !self.auctioned() {
            return rate;
        }
        let m = self.market.clamp(0.0, 1.0);
        (self.capital_hour + rate * m) * LOT_MEAN + rate * (1.0 - m) - self.capital_hour
    }
}

/// How far a farm's gold an hour may be from what it will be (the spread
/// of its logarithm), after `counted` kills, nodes or casts: a dozen of
/// them, ten minutes, say it within a third; a few hundred within a tenth.
/// 0 when nothing says how many (Goal.lua `G.PaceDoubt`).
pub fn pace_doubt(counted: f64) -> f64 {
    if !(counted.is_finite() && counted > 0.0) {
        return 0.0;
    }
    (PACE_DOUBT / counted + PACE_DOUBT_LEAST * PACE_DOUBT_LEAST).sqrt()
}

/// The share of the minutes of play really farmed (a pace is an active
/// hour's): the sessions' active seconds over those from their first event
/// to their last, weighed with half an hour of [`ACTIVE`] (Goal.lua
/// `G.ActiveShare`).
pub fn active_share(active_secs: f64, span_secs: f64) -> f64 {
    let active = active_secs.max(0.0);
    (active + ACTIVE * ACTIVE_WEIGHT) / (span_secs.max(active) + ACTIVE_WEIGHT)
}

/// A farm spot as an activity: `pace` kills (openings, casts) an hour that
/// `counted` of them say (`None`: not measured), a kill worth `per_kill` while the market takes
/// the loot, `cap_kills` a day before it does not ([`crate::world::FarmValue`]),
/// `after_cap` a kill past them. The share the market moves is what the
/// cap takes away (all of it without a cap); loot sold at auction is
/// counted from the next day.
#[allow(clippy::too_many_arguments)]
pub fn farm_activity(key: &str, kind: &str, pace: Option<f64>, per_kill: Copper, cap_kills: Option<u64>, after_cap: Option<Copper>, basis: Basis, counted: u64) -> Activity {
    let mut a = Activity::hourly(key, kind, None);
    a.basis = Basis::Unmeasured;
    let (per_kill, after) = (per_kill.max(0) as f64, after_cap.unwrap_or(0).max(0) as f64);
    a.market = match cap_kills {
        Some(_) if per_kill > 0.0 => ((per_kill - after) / per_kill).clamp(0.0, 1.0),
        _ => 1.0,
    };
    a.cash_days = u32::from(a.market > 0.0);
    if let Some(p) = pace.filter(|p| p.is_finite() && *p > 0.0) {
        a.basis = basis;
        a.doubt = pace_doubt(counted as f64);
        a.per_hour = Some(p * per_kill);
        if let Some(k) = cap_kills {
            a.cap_minutes = Some(k as f64 / p * 60.0);
            a.after_hour = p * after;
        }
    }
    a
}

/// The places of a kind of activity, in order.
pub fn legs_of(kind: &str) -> Vec<Place> {
    match kind {
        "farm" | "gather" | "fish" => vec![Place::Farm, Place::Merchant],
        "junk" | "vendor_sell" => vec![Place::Merchant],
        "sell" => vec![Place::Auction],
        "resale" | "restock" => vec![Place::Merchant, Place::Auction],
        "vendor" => vec![Place::Auction, Place::Merchant],
        "craft" | "cooldown" => vec![Place::Auction, Place::Craft, Place::Auction],
        "carry" => vec![Place::Auction, Place::Auction],
        "disenchant" => vec![Place::Auction, Place::Craft, Place::Auction],
        "bank" => vec![Place::Bank],
        _ => vec![Place::Auction, Place::Auction],
    }
}

/// A piece of a day's plan: an activity's minutes, the gold expected
/// (copper) and the gold it ties up.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Block {
    /// The index of its activity in the list given.
    pub activity: usize,
    pub key: String,
    pub minutes: f64,
    /// `None`: a block that measures (its gold not known yet).
    pub gold: Option<f64>,
    pub capital: f64,
}

/// A rate segment of an activity: its rate, what it is worth once its
/// lots are sold ([`Activity::worth`]) and how long it lasts.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Seg {
    act: usize,
    rate: f64,
    worth: f64,
    minutes: f64,
}

/// The segments of the activities that can be planned (a rate, no
/// profession missing unless `with` names it) and are worth something, in
/// the orders a day is planned in: the best gold an hour first (ties by
/// key, then the first segment first); then the purchases first, by their
/// return a day on the gold they tie up, the rest after by gold an hour:
/// the whole return, and what is left of it once their time is paid at
/// each of [`TIME_VALUES`] (those that do not pay it left out).
#[derive(Clone, Debug, PartialEq)]
struct Orders {
    by_rate: Vec<Seg>,
    by_return: Vec<Vec<Seg>>,
    /// Whether anything has a figure above nothing.
    any_rate: bool,
}

fn segments(acts: &[Activity], with: Option<&str>) -> Orders {
    let mut out: Vec<(Seg, u8)> = Vec::new();
    let mut any_rate = false;
    for (i, a) in acts.iter().enumerate() {
        if let Some(need) = &a.needs {
            if with != Some(need.as_str()) {
                continue;
            }
        }
        let Some(rate) = a.per_hour.filter(|r| r.is_finite()) else { continue };
        any_rate |= rate > 0.0;
        let cap = a.cap_minutes.filter(|m| m.is_finite() && *m >= 0.0);
        let worth = a.worth(rate);
        if rate > 0.0 && worth > 0.0 {
            out.push((Seg { act: i, rate, worth, minutes: cap.unwrap_or(f64::INFINITY) }, 0));
        }
        if let (Some(_), Repeat::Hourly) = (cap, a.repeat) {
            // Past the cap the loot goes to a merchant.
            if a.after_hour > 0.0 && a.after_hour.is_finite() {
                any_rate = true;
                out.push((Seg { act: i, rate: a.after_hour, worth: a.after_hour, minutes: f64::INFINITY }, 1));
            }
        }
    }
    let key = |x: &(Seg, u8)| (acts[x.0.act].key.clone(), x.1);
    out.sort_by(|a, b| b.0.worth.total_cmp(&a.0.worth).then_with(|| key(a).cmp(&key(b))));
    let by_rate: Vec<Seg> = out.iter().map(|(s, _)| *s).collect();
    let tied = |s: &Seg| acts[s.act].capital_hour > 0.0;
    let mut by_return = Vec::new();
    if by_rate.iter().any(tied) {
        let farm = by_rate.iter().filter(|s| !tied(s) && s.minutes.is_infinite()).map(|s| s.worth).fold(0.0, f64::max);
        let top = by_rate[0].worth;
        let hours = std::iter::once(0.0).chain(TIME_VALUES.iter().map(|t| farm + (top - farm) * t));
        for hour in hours {
            let ret = |x: &(Seg, u8)| (x.0.worth - hour) / acts[x.0.act].capital_hour / acts[x.0.act].days_tied();
            let mut buys: Vec<&(Seg, u8)> = out.iter().filter(|(s, _)| tied(s) && s.worth > hour).collect();
            buys.sort_by(|a, b| ret(b).total_cmp(&ret(a)).then_with(|| key(a).cmp(&key(b))));
            by_return.push(buys.into_iter().map(|(s, _)| *s).chain(by_rate.iter().filter(|s| !tied(s)).copied()).collect());
        }
    }
    Orders { by_rate, by_return, any_rate }
}

/// Copper rounded as both sides round it: half up.
pub fn round_copper(x: f64) -> f64 {
    (x + 0.5).floor()
}

/// The gold a plan may spend: the gold less the reserve, whole copper.
pub fn spendable(cash: f64, reserve: f64) -> f64 {
    (cash.max(0.0) * (1.0 - reserve.clamp(0.0, 0.95))).floor()
}

/// A day in one order: its blocks, what they are worth (a purchase's for
/// each day its gold is tied up: what is back sooner is put to work again)
/// and whether the gold ran out before the purchases did.
struct Day {
    blocks: Vec<Block>,
    worth: f64,
    short: bool,
}

/// The day's blocks in each order; those worth the most (the first on a
/// tie). With little gold the return on it decides, with little time the
/// gold an hour; with gold for everything, the gold an hour alone.
fn plan_segs(segs: &Orders, acts: &[Activity], cash: f64, reserve: f64, minutes: f64, first: bool, days_left: Option<u32>) -> Vec<Block> {
    let mut best = plan_order(&segs.by_rate, acts, cash, reserve, minutes, first, days_left);
    if best.short {
        for order in &segs.by_return {
            let day = plan_order(order, acts, cash, reserve, minutes, first, days_left);
            if day.worth > best.worth {
                best = day;
            }
        }
    }
    best.blocks
}

fn plan_order(segs: &[Seg], acts: &[Activity], cash: f64, reserve: f64, minutes: f64, first: bool, days_left: Option<u32>) -> Day {
    let mut spend = spendable(cash, reserve);
    let mut left = minutes.max(0.0);
    let mut day = Day { blocks: Vec::new(), worth: 0.0, short: false };
    let blocks = &mut day.blocks;
    for s in segs {
        if left <= 1e-9 {
            break;
        }
        let a = &acts[s.act];
        if a.repeat == Repeat::Once && !first {
            continue;
        }
        // Gold that would not be back by the deadline is not tied up.
        if a.cash_days > 0 && a.capital_hour > 0.0 && days_left.is_some_and(|d| a.cash_days >= d) {
            continue;
        }
        let at = blocks.iter().position(|b| b.activity == s.act);
        if at.is_none() && a.unit_cost > 0.0 && a.unit_cost > spend {
            day.short = true;
            continue;
        }
        let mut m = s.minutes.min(left);
        if a.capital_hour > 0.0 && spend / a.capital_hour * 60.0 < m {
            m = spend / a.capital_hour * 60.0;
            day.short = true;
        }
        if m <= 1e-9 {
            continue;
        }
        if at.is_none() && m < a.min_minutes && m < s.minutes {
            continue;
        }
        let gold = s.rate * m / 60.0;
        let capital = a.capital_hour * m / 60.0;
        spend = (spend - capital).max(0.0);
        left -= m;
        day.worth += s.worth * m / 60.0 / a.days_tied();
        match at {
            Some(i) => {
                let b = &mut blocks[i];
                b.minutes += m;
                b.gold = Some(b.gold.unwrap_or(0.0) + gold);
                b.capital += capital;
            }
            None => blocks.push(Block { activity: s.act, key: a.key.clone(), minutes: m, gold: Some(gold), capital }),
        }
    }
    day
}

/// A day's plan ([module docs](self)): `minutes` of play and the gold
/// `cash` less the `reserve` (a share), where they bring the most.
/// `first`: the first day played (the one-off activities are in it).
/// `with`: a missing profession taken up (the lever). `days_left`: the
/// days to the deadline, today counted (a purchase whose gold would not
/// be back by then is not made); `None` past it.
pub fn plan_day(acts: &[Activity], cash: f64, reserve: f64, minutes: f64, first: bool, with: Option<&str>, days_left: Option<u32>) -> Vec<Block> {
    plan_segs(&segments(acts, with), acts, cash, reserve, minutes, first, days_left)
}

/// The days to the deadline on day `day` (0: today), today counted;
/// `None` past it.
fn left_on(deadline: u32, day: usize) -> Option<u32> {
    (day < deadline as usize).then(|| deadline - day as u32)
}

/// The days ahead whose sales count as gold on its way ([`left_for`]).
pub const SOON_DAYS: usize = 3;

/// The gold back in the [`SOON_DAYS`] days after `day`.
fn soon(pending: &[f64], day: usize) -> f64 {
    (1..=SOON_DAYS).map(|d| pending[(day + d) % pending.len()]).sum()
}

/// The days left as a plan counts them: once the gold and what the goods
/// on sale bring soon make the target, nothing more is bought (as on the
/// last day): they sell and the target is there, where one more purchase
/// would put it off.
fn left_for(cash: f64, soon: f64, target: f64, left: Option<u32>) -> Option<u32> {
    if cash + soon >= target {
        Some(1)
    } else {
        left
    }
}

/// Whether what goes on as long as there is time has a figure: a spot
/// farmed, or the player's sessions. Without one there are no odds: a plan
/// of what can be done once says nothing of the days ahead (Goal.lua
/// `G.Measured`).
pub fn measured(acts: &[Activity]) -> bool {
    acts.iter().any(|a| a.repeat == Repeat::Hourly && a.per_hour.is_some() && a.needs.is_none())
}

/// The best activity not measured yet that needs no gold (a farm spot),
/// for a block that measures it: the plan has nothing measured to farm.
pub fn to_measure(acts: &[Activity]) -> Option<usize> {
    if measured(acts) {
        return None;
    }
    acts.iter().position(|a| a.repeat == Repeat::Hourly && a.per_hour.is_none() && a.needs.is_none())
}

/// What the plans of the days ahead rest on.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LadderInput {
    pub activities: Vec<Activity>,
    /// The character's gold now (copper).
    pub cash: f64,
    /// What the goods on sale now are expected to bring (copper): back
    /// from tomorrow on.
    #[serde(default)]
    pub on_sale: f64,
    /// The target: the gold to have (copper).
    pub target: f64,
    /// Days to the deadline.
    pub days: u32,
    /// Minutes of play a day (the chip's).
    pub minutes: f64,
    /// Minutes already played today: today has only the rest of
    /// `minutes` (the gold they made is in `cash` already).
    #[serde(default)]
    pub played_today: f64,
    /// The share of days played (1: every day).
    pub play_share: f64,
    /// The share of the gold kept aside.
    pub reserve: f64,
    /// What the player realises of the plan's figures (1 until measured;
    /// [`realisation`]); not applied to [`Basis::Sessions`].
    pub realised: f64,
    /// The share of the minutes really farmed ([`active_share`]), applied
    /// to the farm spots' figures.
    #[serde(default = "whole")]
    pub active: f64,
    /// The spread of a day's gold ([`DAY_SD`] until measured).
    pub day_sd: f64,
    /// A missing profession taken up (a lever).
    pub with: Option<String>,
    pub paths: usize,
    pub seed: u64,
}

fn whole() -> f64 {
    1.0
}

impl LadderInput {
    pub fn new(activities: Vec<Activity>, cash: f64, target: f64, days: u32, minutes: f64) -> LadderInput {
        LadderInput {
            activities,
            cash,
            on_sale: 0.0,
            target,
            days,
            minutes,
            played_today: 0.0,
            play_share: 1.0,
            reserve: 0.0,
            realised: 1.0,
            active: 1.0,
            day_sd: DAY_SD,
            with: None,
            paths: PATHS,
            seed: seed_of(target, days, 0),
        }
    }

    /// The minutes of play on day `day` (0: today, the rest of it).
    pub fn minutes_on(&self, day: usize) -> f64 {
        if day == 0 {
            (self.minutes - self.played_today.max(0.0)).max(0.0)
        } else {
            self.minutes
        }
    }

    /// The activities with the realisation applied (to every figure but
    /// the sessions' own), and to the farm spots the share of the minutes
    /// really farmed.
    pub fn realised_acts(&self) -> Vec<Activity> {
        let f = if self.realised.is_finite() { self.realised.clamp(0.0, 3.0) } else { 1.0 };
        let share = if self.active.is_finite() { self.active.clamp(0.1, 1.0) } else { 1.0 };
        self.activities
            .iter()
            .map(|a| {
                let mut a = a.clone();
                if a.basis != Basis::Sessions {
                    a.per_hour = a.per_hour.map(|r| r * f);
                    a.after_hour *= f;
                    if a.repeat == Repeat::Hourly {
                        a.per_hour = a.per_hour.map(|r| r * share);
                        a.after_hour *= share;
                        a.cap_minutes = a.cap_minutes.map(|c| c / share);
                    }
                }
                a
            })
            .collect()
    }
}

/// The seed of a goal's draws: the same goal, the same odds, on both sides.
pub fn seed_of(target: f64, days: u32, salt: u64) -> u64 {
    let t = (target.max(0.0) / 100.0).floor() as u64 % 1_000_000_000;
    (12_345 + t * 31 + u64::from(days) * 7 + salt) % 2_147_483_646 + 1
}

/// The seed of the lots' draws: draws of their own, so that whether a day
/// is played and what it brings stay the same whatever is bought.
pub fn lots_seed(seed: u64) -> u64 {
    (seed % Rng31::M * 16_807 + 1) % Rng31::M
}

/// The seed of the draws of how far a pace is from what was measured.
pub fn pace_seed(seed: u64) -> u64 {
    (seed % Rng31::M * 16_807 + 2) % Rng31::M
}

/// When a rung first comes into the plan on the mean path.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Stage {
    pub rung: Rung,
    /// Days from today (0: today).
    pub day: u32,
    /// The gold that day (copper, the start of the day).
    pub cash: f64,
    /// Its best activity that day, and its gold an hour.
    pub key: String,
    pub per_hour: f64,
}

/// The mean path and today's plan.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Ladder {
    /// Today's blocks (a block that measures first, when nothing is).
    pub today: Vec<Block>,
    /// The gold expected today, and its minutes.
    pub today_gold: f64,
    pub today_minutes: f64,
    /// Each rung as it comes in.
    pub stages: Vec<Stage>,
    /// The gold at the end of each day on the mean path (day 1 first),
    /// up to the deadline or the target, whichever is later (at most
    /// [`HORIZON`]).
    pub projection: Vec<f64>,
    /// The day the mean path reaches the target (`None`: not within the
    /// days followed).
    pub mean_day: Option<u32>,
    /// The activity a block measures, when nothing to farm is measured.
    pub measure: Option<usize>,
}

/// The days until an activity's gold is back, as the days followed
/// (`days`) count them: past them it never comes back within them, the
/// same as at their end, so nothing is kept for each day in between (the
/// app's days to sell of a slow item can be thousands).
fn back_after(a: &Activity, days: usize) -> usize {
    (a.cash_days as usize).min(days)
}

/// The mean path ([module docs](self)): a day is worth its plan times the
/// share of days played (today only the minutes still to play:
/// [`LadderInput::minutes_on`]); purchases are back with their profit
/// after their days, as much of it as lots fetch on average ([`LOT_MEAN`]).
pub fn ladder(input: &LadderInput) -> Ladder {
    let acts = input.realised_acts();
    let segs = segments(&acts, input.with.as_deref());
    let deadline = input.days.max(1);
    let on_sale = round_copper(input.on_sale.max(0.0));
    let left = left_for(input.cash, on_sale, input.target, left_on(deadline, 0));
    let mut today = plan_segs(&segs, &acts, input.cash, input.reserve, input.minutes, true, left);
    let measure = to_measure(&acts);
    if let Some(i) = measure {
        // A block that measures comes first and takes its minutes.
        let rest = plan_segs(&segs, &acts, input.cash, input.reserve, (input.minutes - MEASURE_MINUTES).max(0.0), true, left);
        today = std::iter::once(Block { activity: i, key: acts[i].key.clone(), minutes: MEASURE_MINUTES.min(input.minutes.max(0.0)), gold: None, capital: 0.0 }).chain(rest).collect();
    }
    let today_gold = today.iter().filter_map(|b| b.gold).sum();
    let today_minutes = today.iter().map(|b| b.minutes).sum();
    let share = input.play_share.clamp(0.0, 1.0);
    let mut cash = input.cash.max(0.0);
    let ring = acts.iter().map(|a| back_after(a, HORIZON)).max().unwrap_or(0).max(SOON_DAYS) + 1;
    let mut pending = vec![0.0f64; ring];
    // What is on sale comes back tomorrow.
    pending[1] = on_sale;
    let mut stages: Vec<Stage> = Vec::new();
    let mut projection = Vec::new();
    let mut mean_day = (cash >= input.target).then_some(0);
    let follow = (input.days as usize).max(1);
    // The one-offs on the first day with minutes to play.
    let mut first = true;
    for day in 0..HORIZON {
        let slot = day % ring;
        cash += pending[slot];
        pending[slot] = 0.0;
        let minutes = input.minutes_on(day);
        let blocks = plan_segs(&segs, &acts, cash, input.reserve, minutes, first, left_for(cash, soon(&pending, day), input.target, left_on(deadline, day)));
        first = first && minutes <= 0.0;
        for b in &blocks {
            let a = &acts[b.activity];
            if !stages.iter().any(|s| s.rung == a.rung) {
                stages.push(Stage { rung: a.rung, day: day as u32, cash, key: a.key.clone(), per_hour: a.per_hour.unwrap_or(0.0) });
            }
            let value = round_copper(b.gold.unwrap_or(0.0) * share);
            let capital = round_copper(b.capital * share);
            if a.cash_days == 0 {
                cash += value;
            } else {
                cash -= capital;
                let m = a.market.clamp(0.0, 1.0);
                let back = if a.auctioned() { round_copper((capital + value * m) * LOT_MEAN + value * (1.0 - m)) } else { capital + value };
                pending[(day + back_after(a, HORIZON)) % ring] += back;
            }
        }
        projection.push(cash);
        if mean_day.is_none() && cash >= input.target {
            mean_day = Some(day as u32 + 1);
        }
        if day + 1 >= follow && (mean_day.is_some() || blocks.is_empty() && pending.iter().all(|p| *p == 0.0)) {
            break;
        }
    }
    stages.sort_by_key(|s| (s.rung, s.day));
    Ladder { today, today_gold, today_minutes, stages, projection, mean_day, measure }
}

/// A small generator both sides draw alike: the minimal standard
/// (multiplier 48 271, modulus 2³¹ − 1), exact in Lua's numbers.
#[derive(Clone, Copy, Debug)]
pub struct Rng31(u64);

impl Rng31 {
    pub const M: u64 = 2_147_483_647;

    pub fn new(seed: u64) -> Rng31 {
        let s = seed % Rng31::M;
        Rng31(if s == 0 { 1 } else { s })
    }

    pub fn draw(&mut self) -> u64 {
        self.0 = self.0 * 48_271 % Rng31::M;
        self.0
    }

    /// In (0, 1).
    pub fn unit(&mut self) -> f64 {
        self.draw() as f64 / Rng31::M as f64
    }

    pub fn normal(&mut self) -> f64 {
        inverse_normal(self.unit())
    }
}

/// The chance by the deadline and by every day after.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct LadderOdds {
    /// The chance of having the target by the end of the deadline's day.
    pub p: f64,
    pub tenths: u8,
    /// The chance of having it by the end of each day (day 1 first), as
    /// far as the paths were followed.
    pub by_day: Vec<f64>,
    /// The day by which it is likely ([`LIKELY`] of the paths), and the
    /// median day (`None`: not within [`HORIZON`] days).
    pub likely_day: Option<u32>,
    pub median_day: Option<u32>,
    pub paths: usize,
    /// Whether anything with a figure earns: no odds without.
    pub measurable: bool,
}

impl LadderOdds {
    /// The chance by day `d` (1: the end of today), the last known past
    /// the days followed.
    pub fn at(&self, d: u32) -> f64 {
        if d == 0 || self.by_day.is_empty() {
            return 0.0;
        }
        self.by_day.get(d as usize - 1).or(self.by_day.last()).copied().unwrap_or(0.0)
    }
}

/// The market's regime as a walk: the spread of its logarithm on day `d`
/// (0: today, known) is [`crate::goal::regime_sd`]`(d)`, each day adding
/// what the spread grows by. The steps' sizes, day 1 first.
pub fn regime_steps(days: usize) -> Vec<f64> {
    (1..=days).map(|d| (crate::goal::regime_sd(d as f64).powi(2) - crate::goal::regime_sd(d as f64 - 1.0).powi(2)).max(0.0).sqrt()).collect()
}

/// The Monte Carlo ([module docs](self)). All paths walk the days together;
/// a path that has arrived draws no more. Each day, in path order, a path
/// draws whether it is played, the day's spread and its regime's step
/// (the regime of day 0 is today's prices); today has only the minutes
/// still to play. Each block sold at auction draws its lot ([`LOTS`]) from
/// draws of their own ([`lots_seed`]). What a farm really makes an hour is
/// not known either after few minutes ([`pace_doubt`]): each path draws once
/// how far it is from the figure, for all its days, from draws of their own
/// too ([`pace_seed`]).
pub fn odds(input: &LadderInput) -> LadderOdds {
    let acts = input.realised_acts();
    let segs = segments(&acts, input.with.as_deref());
    let paths = input.paths.max(1);
    let cash0 = input.cash.max(0.0).floor();
    // Nothing with a figure, or nothing to farm measured: no odds (a
    // block that measures comes first).
    if !segs.any_rate || !measured(&acts) {
        return LadderOdds { paths, measurable: false, ..Default::default() };
    }
    let deadline = input.days.max(1) as usize;
    let horizon = HORIZON.max(deadline);
    if cash0 >= input.target {
        return LadderOdds { p: 1.0, tenths: 10, by_day: vec![1.0], likely_day: Some(0), median_day: Some(0), paths, measurable: true };
    }
    let sd_d = if input.day_sd.is_finite() { input.day_sd.clamp(0.0, 2.0) } else { DAY_SD };
    let steps = regime_steps(horizon);
    let share = input.play_share.clamp(0.0, 1.0);
    let ring = acts.iter().map(|a| back_after(a, horizon)).max().unwrap_or(0).max(1) + SOON_DAYS;
    let mut count = 0usize;
    let mut by_day = Vec::new();
    let need = (LIKELY * paths as f64).ceil() as usize;
    // Nothing earns with the gold of today: out of reach.
    let on_sale = round_copper(input.on_sale.max(0.0));
    if on_sale <= 0.0 && plan_segs(&segs, &acts, cash0, input.reserve, input.minutes, true, left_on(input.days.max(1), 0)).is_empty() {
        return LadderOdds { by_day: vec![0.0; deadline], paths, measurable: true, ..Default::default() };
    }
    let mut rng = Rng31::new(input.seed);
    let mut lots = Rng31::new(lots_seed(input.seed));
    let mut paces = Rng31::new(pace_seed(input.seed));
    let off: Vec<f64> = (0..paths).map(|_| paces.normal()).collect();
    let mut cash = vec![cash0; paths];
    let mut regime = vec![0.0f64; paths];
    let mut pending = vec![vec![0.0f64; ring]; paths];
    if on_sale > 0.0 {
        for p in pending.iter_mut() {
            let l = lot(lots.unit());
            let paid = round_copper(on_sale * l.fetched);
            let one = round_copper(paid * l.first);
            let two = round_copper(paid * l.second).min(paid - one);
            p[1] = one;
            p[2] = two;
            p[3] = paid - one - two;
        }
    }
    let mut first = vec![true; paths];
    let mut arrived = vec![false; paths];
    for day in 0..horizon {
        for k in 0..paths {
            if arrived[k] {
                continue;
            }
            let slot = day % ring;
            cash[k] += pending[k][slot];
            pending[k][slot] = 0.0;
            let played = rng.unit() < share;
            let z = rng.normal();
            let zr = rng.normal();
            if day > 0 {
                regime[k] += steps[day - 1] * zr;
            }
            let minutes = input.minutes_on(day);
            if played {
                let f = (sd_d * z - sd_d * sd_d / 2.0).exp();
                let r = regime[k].exp();
                for b in plan_segs(&segs, &acts, cash[k], input.reserve, minutes, first[k], left_for(cash[k], soon(&pending[k], day), input.target, left_on(deadline as u32, day))) {
                    let a = &acts[b.activity];
                    let m = a.market.clamp(0.0, 1.0);
                    let mut gold = b.gold.unwrap_or(0.0) * f;
                    if a.doubt > 0.0 {
                        gold *= (a.doubt * off[k]).exp();
                    }
                    let capital = round_copper(b.capital);
                    if !a.auctioned() {
                        let value = round_copper(gold * (1.0 - m + m * r));
                        if a.cash_days == 0 {
                            cash[k] += value;
                        } else {
                            cash[k] -= capital;
                            pending[k][(day + back_after(a, horizon)) % ring] += capital + value;
                        }
                        continue;
                    }
                    cash[k] -= capital;
                    let l = lot(lots.unit());
                    let paid = round_copper((capital + gold * m * r) * l.fetched);
                    let one = round_copper(paid * l.first);
                    let two = round_copper(paid * l.second).min(paid - one);
                    let back = day + back_after(a, horizon);
                    pending[k][back % ring] += round_copper(gold * (1.0 - m)) + one;
                    pending[k][(back + 1) % ring] += two;
                    pending[k][(back + 2) % ring] += paid - one - two;
                }
                first[k] = first[k] && minutes <= 0.0;
            }
            if cash[k] >= input.target {
                arrived[k] = true;
                count += 1;
            }
        }
        by_day.push(count as f64 / paths as f64);
        if day + 1 >= deadline && count >= need {
            break;
        }
    }
    let p = by_day.get(deadline - 1).copied().unwrap_or(0.0);
    let first_at = |q: f64| by_day.iter().position(|x| *x >= q).map(|i| i as u32 + 1);
    LadderOdds { p, tenths: tenths(p), likely_day: first_at(LIKELY), median_day: first_at(0.5), by_day, paths, measurable: true }
}

/// One change at a time, and what it does.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LeverEffect {
    /// `more_time` (the next chip up), `one_more_day` (a week),
    /// `profession` (a gathering profession taken up: `profession` names
    /// it), `no_reserve`.
    pub lever: String,
    pub profession: Option<String>,
    /// More time: the chip and its minutes a day.
    pub chip: Option<Chip>,
    pub minutes: Option<f64>,
    pub odds: LadderOdds,
}

/// What each lever does to the odds, the best first (the chance by the
/// deadline, then the earlier likely date). `next`: the next chip up and
/// its minutes a day. Each on the same draws as the base.
pub fn levers(input: &LadderInput, next: Option<(Chip, f64)>) -> Vec<LeverEffect> {
    let mut out = Vec::new();
    if let Some((chip, minutes)) = next.filter(|(_, m)| *m > input.minutes) {
        let mut s = input.clone();
        s.minutes = minutes;
        out.push(LeverEffect { lever: "more_time".into(), profession: None, chip: Some(chip), minutes: Some(minutes), odds: odds(&s) });
    }
    if input.play_share < 1.0 {
        let mut s = input.clone();
        s.play_share = (input.play_share + 1.0 / 7.0).min(1.0);
        out.push(LeverEffect { lever: "one_more_day".into(), profession: None, chip: None, minutes: None, odds: odds(&s) });
    }
    let mut needs: Vec<&str> = input.activities.iter().filter(|a| a.per_hour.is_some()).filter_map(|a| a.needs.as_deref()).collect();
    needs.sort_unstable();
    needs.dedup();
    for p in needs {
        let mut s = input.clone();
        s.with = Some(p.to_string());
        out.push(LeverEffect { lever: "profession".into(), profession: Some(p.to_string()), chip: None, minutes: None, odds: odds(&s) });
    }
    if input.reserve > 0.0 {
        let mut s = input.clone();
        s.reserve = 0.0;
        out.push(LeverEffect { lever: "no_reserve".into(), profession: None, chip: None, minutes: None, odds: odds(&s) });
    }
    out.sort_by(|a, b| {
        b.odds.p.total_cmp(&a.odds.p).then_with(|| a.odds.likely_day.unwrap_or(u32::MAX).cmp(&b.odds.likely_day.unwrap_or(u32::MAX))).then_with(|| a.lever.cmp(&b.lever)).then_with(|| a.profession.cmp(&b.profession))
    });
    out
}

/// The lever that helps most, when it helps: a tenth more by the deadline,
/// or the likely date a day sooner.
pub fn best_lever(base: &LadderOdds, effects: &[LeverEffect]) -> Option<LeverEffect> {
    effects
        .iter()
        .find(|e| e.odds.tenths > base.tenths || matches!((e.odds.likely_day, base.likely_day), (Some(a), Some(b)) if a < b) || (e.odds.likely_day.is_some() && base.likely_day.is_none()))
        .cloned()
}

/// The goal that is likely when the one chosen is not: a longer deadline
/// of the presets, else a smaller amount within the longest.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Longer {
    /// Its deadline (one of [`DEADLINE_DAYS`]) and target (copper).
    pub days: u32,
    pub target: f64,
    /// Its odds, as the goal would show them once switched to (set today).
    pub odds: LadderOdds,
}

/// The amounts a smaller goal is looked for among: the presets
/// ([`TARGETS_GOLD`]) and the round amounts above `cash`
/// ([`next_round`]), over `cash` and under `target`, the largest first.
pub fn smaller_amounts(cash: f64, target: f64) -> Vec<f64> {
    let mut out: Vec<f64> = TARGETS_GOLD.iter().map(|g| (*g * 10_000) as f64).collect();
    let mut r = next_round(cash.max(0.0).floor() as Copper);
    for _ in 0..64 {
        if r as f64 >= target {
            break;
        }
        out.push(r as f64);
        r = next_round(r);
    }
    out.retain(|a| *a > cash && *a < target);
    out.sort_by(|a, b| b.total_cmp(a));
    out.dedup();
    out
}

/// When the goal is not likely by its deadline (its likely day later, or
/// none: the chance by the deadline under [`LIKELY`], as the card's
/// "likely by" date says), the goal that is: the next longer deadline of
/// the presets than `preset_days` that makes it likely, the same amount;
/// else the largest smaller amount ([`smaller_amounts`]) likely within the
/// longest deadline. Each worked out as the goal would be once switched to
/// (set today: its seed with `salt`, today's day). `None`: none is, or the
/// goal is likely already.
pub fn longer(input: &LadderInput, base: &LadderOdds, preset_days: u32, salt: u64) -> Option<Longer> {
    if !base.measurable || base.p >= LIKELY || input.cash >= input.target {
        return None;
    }
    let at = |target: f64, days: u32| {
        let mut s = input.clone();
        s.target = target;
        s.days = days;
        s.seed = seed_of(target, days, salt);
        odds(&s)
    };
    for days in DEADLINE_DAYS.into_iter().filter(|d| *d > preset_days) {
        let o = at(input.target, days);
        if o.p >= LIKELY {
            return Some(Longer { days, target: input.target, odds: o });
        }
    }
    let month = DEADLINE_DAYS[DEADLINE_DAYS.len() - 1];
    for target in smaller_amounts(input.cash, input.target) {
        let o = at(target, month);
        if o.p >= LIKELY {
            return Some(Longer { days: month, target, odds: o });
        }
    }
    None
}

/// A step: one trip (a farm block, a visit to a merchant, an auction house
/// run, the crafts, the bank), what it holds and what it brings.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Step {
    pub place: Place,
    /// The activities it holds (keys), in order.
    pub keys: Vec<String>,
    pub minutes: f64,
    /// The gold it brings (copper); `None` when it measures.
    pub gold: Option<f64>,
    /// The gold it spends (purchases).
    pub capital: f64,
    /// The block that measures a pace.
    pub measure: bool,
}

/// The next steps ([module docs](self)): `blocks` today's plan (from
/// [`ladder`] or [`plan_day`] on the gold now and the minutes left),
/// `progress` the minutes of the first farm block already done. At most
/// `n` steps. `here`: the places at hand where the character stands (none
/// when nobody knows): what it holds and can turn into gold there comes
/// first, before anything is measured.
pub fn next_steps(blocks: &[Block], acts: &[Activity], chip: Chip, progress: f64, n: usize, here: &[Place]) -> Vec<Step> {
    let mut trips: Vec<Step> = Vec::new();
    let push = |trips: &mut Vec<Step>, place: Place, key: &str, minutes: f64, gold: Option<f64>, capital: f64, measure: bool| {
        trips.push(Step { place, keys: vec![key.to_string()], minutes, gold, capital, measure });
    };
    // A block's legs: its gold on the last, its purchases on the first,
    // its minutes shared.
    let legs = |trips: &mut Vec<Step>, b: &Block, a: &Activity, minutes: f64, gold: Option<f64>, capital: f64| {
        let legs: Vec<Place> = if a.legs.is_empty() { vec![Place::Auction] } else { a.legs.clone() };
        let k = legs.len();
        for (i, p) in legs.iter().enumerate() {
            let g = if i + 1 == k { gold } else { Some(0.0) };
            let c = if i == 0 { capital } else { 0.0 };
            push(trips, *p, &b.key, minutes / k as f64, g, c, false);
        }
    };
    // The order: what is held and sells right here; a block that measures;
    // what is held, sold (it frees gold: the one-offs of the first rung
    // that tie up nothing); the purchases and crafts in town, by their first place (merchant, then
    // auction house, then the profession window); farming last.
    let ordered: Vec<&Block> = {
        let mut v: Vec<((i8, u8, usize), &Block)> = blocks
            .iter()
            .enumerate()
            .map(|(i, b)| {
                let a = &acts[b.activity];
                let (phase, place) = if b.gold.is_none() {
                    (0, 0)
                } else if a.repeat == Repeat::Once && a.capital_hour <= 0.0 && a.rung == Rung::Zero {
                    (if here.contains(a.legs.first().unwrap_or(&Place::Auction)) { -1 } else { 1 }, 0)
                } else if a.repeat != Repeat::Hourly {
                    (2, a.legs.first().map_or(Place::Auction as u8, |p| *p as u8))
                } else {
                    (3, 0)
                };
                ((phase, place, i), b)
            })
            .collect();
        v.sort_by_key(|(k, _)| *k);
        v.into_iter().map(|(_, b)| b).collect()
    };
    let chunk = chip.step_minutes();
    for b in ordered {
        let a = &acts[b.activity];
        if b.gold.is_none() {
            push(&mut trips, Place::Farm, &b.key, b.minutes, None, 0.0, true);
            continue;
        }
        if a.repeat != Repeat::Hourly {
            legs(&mut trips, b, a, b.minutes, b.gold, b.capital);
            continue;
        }
        // Farm blocks of the chip's length, the first less what is done,
        // each followed by the trip that sells its loot.
        let mut left = b.minutes;
        let mut first = true;
        let rate = b.gold.unwrap_or(0.0) / b.minutes.max(1e-9);
        while left > 1e-9 {
            let rest = chunk - progress.max(0.0);
            let size = if first && rest > 1e-9 { rest } else { chunk };
            first = false;
            let m = size.min(left);
            left -= m;
            let mut rest: Vec<Place> = a.legs.iter().copied().filter(|p| *p != Place::Farm).collect();
            rest.dedup();
            push(&mut trips, Place::Farm, &b.key, m, Some(rate * m), 0.0, false);
            for p in rest {
                push(&mut trips, p, &b.key, 0.0, Some(0.0), 0.0, false);
            }
            if trips.len() > n * 4 {
                break;
            }
        }
    }
    // One trip for what happens at the same place in a row.
    let mut out: Vec<Step> = Vec::new();
    for t in trips {
        match out.last_mut() {
            Some(last) if last.place == t.place && t.place != Place::Farm && !last.measure && !t.measure => {
                for k in t.keys {
                    if !last.keys.contains(&k) {
                        last.keys.push(k);
                    }
                }
                last.minutes += t.minutes;
                last.gold = match (last.gold, t.gold) {
                    (Some(a), Some(b)) => Some(a + b),
                    _ => None,
                };
                last.capital += t.capital;
            }
            _ => out.push(t),
        }
    }
    out.truncate(n);
    out
}

/// A session checked: its real gold and time against the plan's.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Checkpoint {
    /// When it ended.
    pub at: i64,
    /// Minutes played.
    pub minutes: f64,
    /// The change of the character's gold (copper).
    pub gold: Copper,
    /// What the plan expected of those minutes (`None`: it had no figure).
    pub planned: Option<Copper>,
    /// The minutes a day the plan counted on.
    pub planned_minutes: f64,
}

/// A session's checkpoint: `None` under [`MIN_SESSION_MINUTES`]. `rate`:
/// the plan's gold an hour when it started.
pub fn checkpoint(at: i64, minutes: f64, gold: Copper, rate: Option<f64>, planned_minutes: f64) -> Option<Checkpoint> {
    if !(minutes.is_finite() && minutes >= MIN_SESSION_MINUTES) {
        return None;
    }
    let planned = rate.filter(|r| r.is_finite() && *r > 0.0).map(|r| round_copper(r * minutes / 60.0) as Copper);
    Some(Checkpoint { at, minutes, gold, planned, planned_minutes: planned_minutes.max(0.0) })
}

/// The checkpoints kept: the newest [`KEEP_CHECKPOINTS`], none older than
/// [`KEEP_DAYS`], oldest first.
pub fn keep(cps: &[Checkpoint], now: i64) -> Vec<Checkpoint> {
    let mut v: Vec<Checkpoint> = cps.iter().copied().filter(|c| c.at > now - KEEP_DAYS * DAY_SECS && c.at <= now + DAY_SECS).collect();
    v.sort_by_key(|c| c.at);
    let excess = v.len().saturating_sub(KEEP_CHECKPOINTS);
    v.drain(..excess);
    v
}

/// The goals that ended kept per character, and for how long.
pub const KEEP_PAST: usize = 40;
pub const KEEP_PAST_DAYS: i64 = 400;

/// How a goal ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GoalEnd {
    /// Its gold was there before the deadline.
    Reached,
    /// Its deadline passed.
    Missed,
    /// Changed or cleared before then, after a day at least.
    Dropped,
}

impl GoalEnd {
    pub fn as_str(self) -> &'static str {
        match self {
            GoalEnd::Reached => "reached",
            GoalEnd::Missed => "missed",
            GoalEnd::Dropped => "dropped",
        }
    }
}

/// A goal that ended, with the chance given at its start (the addon's
/// record, Want.lua): what was said against what happened.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PastGoal {
    pub set_at: i64,
    pub ended_at: i64,
    pub how: GoalEnd,
    pub target: Copper,
    /// The gold it started from (`None`: not known).
    pub gold: Option<Copper>,
    pub days: u32,
    /// The chance by the deadline first said, 0 to 1, and its likely day.
    pub p: Option<f64>,
    pub likely_day: Option<u32>,
    /// Minutes played meanwhile.
    pub minutes: Option<f64>,
    /// The item it was for.
    #[serde(default)]
    pub item_id: Option<u32>,
}

/// The goals that ended worth keeping: one per start, the newest
/// [`KEEP_PAST`] of the last [`KEEP_PAST_DAYS`] days, oldest first.
pub fn keep_past(goals: &[PastGoal], now: i64) -> Vec<PastGoal> {
    let mut v: Vec<PastGoal> = Vec::new();
    for g in goals.iter().filter(|g| g.ended_at > now - KEEP_PAST_DAYS * DAY_SECS && g.ended_at <= now + DAY_SECS && g.set_at <= g.ended_at) {
        if !v.iter().any(|x| x.set_at == g.set_at) {
            v.push(g.clone());
        }
    }
    v.sort_by_key(|g| (g.ended_at, g.set_at));
    let excess = v.len().saturating_sub(KEEP_PAST);
    v.drain(..excess);
    v
}

/// How the goals went against what was said of them.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct GoalRecord {
    /// Those that went to their end (reached, or their deadline passed).
    pub ended: usize,
    pub reached: usize,
    pub dropped: usize,
    /// The mean chance given at the start, 0 to 1, when every one of those
    /// that ended had one.
    pub said: Option<f64>,
}

pub fn past_record(goals: &[PastGoal]) -> GoalRecord {
    let ended: Vec<&PastGoal> = goals.iter().filter(|g| g.how != GoalEnd::Dropped).collect();
    let said: Vec<f64> = ended.iter().filter_map(|g| g.p).collect();
    GoalRecord {
        ended: ended.len(),
        reached: ended.iter().filter(|g| g.how == GoalEnd::Reached).count(),
        dropped: goals.len() - ended.len(),
        said: (!ended.is_empty() && said.len() == ended.len()).then(|| said.iter().sum::<f64>() / said.len() as f64),
    }
}

/// What the sessions say of the plan.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Realisation {
    /// What the plan's figures are multiplied by: the real over the
    /// planned, shrunk toward 1 with few sessions.
    pub factor: f64,
    /// The real over the planned, unshrunk (`None`: no session with a
    /// plan).
    pub observed: Option<f64>,
    /// Sessions with a plan, and the weight of their own figure.
    pub sessions: u32,
    pub weight: f64,
    /// The real gold an hour of play over every session (from
    /// [`MIN_PACE_MINUTES`]), and those minutes.
    pub pace_hour: Option<f64>,
    pub minutes: f64,
    /// The spread of a session's gold an hour (from three sessions of ten
    /// minutes), shrunk toward [`DAY_SD`].
    pub spread: f64,
    /// The real minutes over the planned (the time the player gives).
    pub time_ratio: Option<f64>,
}

/// What the checkpoints say ([module docs](self)).
pub fn realisation(cps: &[Checkpoint]) -> Realisation {
    let with: Vec<&Checkpoint> = cps.iter().filter(|c| c.minutes >= MIN_SESSION_MINUTES && c.planned.is_some_and(|p| p > 0)).collect();
    let n = with.len() as f64;
    let real: f64 = with.iter().map(|c| c.gold as f64).sum();
    let planned: f64 = with.iter().filter_map(|c| c.planned).map(|p| p as f64).sum();
    let observed = (planned > 0.0).then(|| (real / planned).clamp(0.0, 3.0));
    let weight = n / (n + SHRINK);
    let factor = observed.map_or(1.0, |o| weight * o + (1.0 - weight));
    let all: Vec<&Checkpoint> = cps.iter().filter(|c| c.minutes >= MIN_SESSION_MINUTES).collect();
    let minutes: f64 = all.iter().map(|c| c.minutes).sum();
    let gold: f64 = all.iter().map(|c| c.gold as f64).sum();
    let pace_hour = (minutes >= MIN_PACE_MINUTES).then(|| (gold * 60.0 / minutes).max(0.0));
    let rates: Vec<f64> = all.iter().filter(|c| c.minutes >= MIN_PACE_MINUTES).map(|c| c.gold as f64 * 60.0 / c.minutes).collect();
    let spread = if rates.len() >= 3 {
        let m = rates.iter().sum::<f64>() / rates.len() as f64;
        let sd = (rates.iter().map(|r| (r - m).powi(2)).sum::<f64>() / (rates.len() - 1) as f64).sqrt();
        let cv = if m > 0.0 { (sd / m).min(2.0) } else { DAY_SD };
        let w = rates.len() as f64 / (rates.len() as f64 + SHRINK);
        w * cv + (1.0 - w) * DAY_SD
    } else {
        DAY_SD
    };
    let planned_minutes: f64 = all.iter().map(|c| c.planned_minutes).sum();
    let time_ratio = (planned_minutes > 0.0 && !all.is_empty()).then_some(minutes / planned_minutes);
    Realisation { factor, observed, sessions: with.len() as u32, weight, pace_hour, minutes, spread, time_ratio }
}

/// The activity the sessions make when nothing else has a figure: the
/// player's real gold an hour of play.
pub fn sessions_activity(r: &Realisation, sessions: u32) -> Option<Activity> {
    let rate = r.pace_hour.filter(|p| *p > 0.0)?;
    let mut a = Activity::hourly("sessions", "sessions", Some(rate));
    a.basis = Basis::Sessions;
    a.min_minutes = 0.0;
    a.legs = vec![Place::Farm];
    a.evidence = sessions;
    // (A minute of play says about as much as a kill.)
    a.doubt = pace_doubt(r.minutes);
    Some(a)
}

#[cfg(test)]
mod tests {
    use super::*;

    const G: f64 = 10_000.0;

    fn resale(key: &str, profit_g: f64, minutes: f64, capital_g: f64, unit_g: f64) -> Activity {
        Activity::batch(key, "resale", Repeat::Daily, profit_g * G, minutes, capital_g * G, unit_g * G)
    }

    /// The activities of a character at a level: a farm spot whose gold an
    /// hour grows with the level (a measured pace), a gathering spot that
    /// needs a profession, a merchant resale, a craft and a trade.
    fn at_level(level: u32, professions: bool, measured: bool) -> Vec<Activity> {
        let rate = match level {
            ..=10 => 0.8,
            11..=25 => 2.5,
            26..=45 => 6.0,
            _ => 14.0,
        };
        let mut f = Activity::hourly("farm:c1", "farm", measured.then_some(rate * G));
        f.cap_minutes = Some(90.0);
        f.after_hour = rate * 0.4 * G;
        f.cash_days = 1;
        let mut herb = Activity::hourly("farm:o1", "gather", Some(rate * 0.8 * G));
        herb.needs = (!professions).then(|| "herbalism".to_string());
        let mut out = vec![f, herb, resale("resale:1", 3.0 * rate.min(4.0), 12.0, 10.0, 0.5)];
        let mut craft = Activity::batch("craft:2", "craft", Repeat::Daily, 4.0 * rate * G, 10.0, 60.0 * G, 6.0 * G);
        craft.cash_days = 2;
        craft.needs = (!professions).then(|| "tailoring".to_string());
        out.push(craft);
        let mut flip = Activity::batch("flip:3", "flip", Repeat::Once, 8.0 * G, 5.0, 150.0 * G, 150.0 * G);
        flip.cash_days = 2;
        out.push(flip);
        out
    }

    #[test]
    fn the_chips_give_the_stated_minutes_then_the_players_own() {
        assert_eq!(chip_minutes(Chip::Usual, &[]), (45.0, false));
        assert_eq!(chip_minutes(Chip::Short, &[30.0; 6]), (20.0, false));
        let days = [60.0, 120.0, 90.0, 30.0, 180.0, 0.0, 150.0, 240.0];
        let (short, m) = chip_minutes(Chip::Short, &days);
        let (usual, _) = chip_minutes(Chip::Usual, &days);
        let (long, _) = chip_minutes(Chip::Long, &days);
        assert!(m && short < usual && usual < long, "{short} {usual} {long}");
        assert_eq!(usual, 120.0);
        assert_eq!(play_share(5, 5), None);
        assert_eq!(play_share(10, 7), Some(0.7));
        assert_eq!(Chip::Short.up(), Some(Chip::Usual));
        assert_eq!(Chip::parse("long"), Some(Chip::Long));
    }

    #[test]
    fn the_next_round_amount() {
        assert_eq!(next_round(1), 100_000);
        assert_eq!(next_round(100_000), 250_000);
        assert_eq!(next_round(370_000), 500_000);
        assert_eq!(next_round(1_200_000), 2_500_000);
        assert_eq!(next_round(5_000_000), 10_000_000);
        assert_eq!(next_round(99_999_999), 100_000_000);
    }

    #[test]
    fn with_one_copper_only_what_needs_no_gold_is_planned() {
        for level in [10, 25, 45, 60] {
            for professions in [false, true] {
                let acts = at_level(level, professions, true);
                let day = plan_day(&acts, 1.0, 0.25, 150.0, true, None, None);
                assert!(!day.is_empty(), "level {level}");
                for b in &day {
                    let a = &acts[b.activity];
                    assert_eq!(a.rung, Rung::Zero, "level {level}: {}", a.key);
                    assert!(b.capital <= 0.0);
                    assert!(a.needs.is_none(), "a profession it lacks: {}", a.key);
                }
                let minutes: f64 = day.iter().map(|b| b.minutes).sum();
                assert!(minutes <= 150.0 + 1e-9);
                // With a profession its gathering comes in.
                assert_eq!(day.iter().any(|b| b.key == "farm:o1"), professions, "level {level}");
            }
        }
    }

    #[test]
    fn the_gold_opens_the_rungs_and_the_reserve_and_the_caps_hold() {
        let acts = at_level(45, true, true);
        let poor = plan_day(&acts, 3.0 * G, 0.25, 120.0, true, None, None);
        let rich = plan_day(&acts, 1_000.0 * G, 0.25, 120.0, true, None, None);
        let rungs = |d: &[Block]| d.iter().map(|b| acts[b.activity].rung).collect::<Vec<_>>();
        assert!(!rungs(&poor).contains(&Rung::Craft) && !rungs(&poor).contains(&Rung::Trade), "{:?}", rungs(&poor));
        assert!(rungs(&rich).contains(&Rung::Craft) && rungs(&rich).contains(&Rung::Trade), "{:?}", rungs(&rich));
        for (cash, d) in [(3.0 * G, &poor), (1_000.0 * G, &rich)] {
            let spent: f64 = d.iter().map(|b| b.capital).sum();
            assert!(spent <= spendable(cash, 0.25) + 1e-6, "never more than the gold less the reserve");
            for b in d.iter() {
                let a = &acts[b.activity];
                if a.repeat != Repeat::Hourly {
                    assert!(b.minutes <= a.cap_minutes.unwrap() + 1e-9, "never more than the house buys: {}", a.key);
                }
            }
        }
        // A farm spot past its cap: at the lower rate.
        let f = &acts[0];
        let long = plan_day(&acts[..1], 1.0, 0.0, 180.0, true, None, None);
        let g = long[0].gold.unwrap();
        assert!((g - (f.per_hour.unwrap() * 1.5 + f.after_hour * 1.5)).abs() < 1e-6, "{g}");
        // A one-off only on the first day.
        assert!(!plan_day(&acts, 1_000.0 * G, 0.0, 120.0, false, None, None).iter().any(|b| b.key == "flip:3"));
        // Nothing tied up that would not be back by the deadline.
        assert!(!plan_day(&acts, 1_000.0 * G, 0.0, 120.0, true, None, Some(2)).iter().any(|b| acts[b.activity].cash_days >= 2));
    }

    #[test]
    fn the_ladder_climbs_as_the_gold_grows() {
        let acts = at_level(45, true, true);
        let mut input = LadderInput::new(acts, 1.0, 500.0 * G, 30, 120.0);
        input.reserve = 0.25;
        let l = ladder(&input);
        assert_eq!(l.stages.first().map(|s| (s.rung, s.day)), Some((Rung::Zero, 0)));
        let merchant = l.stages.iter().find(|s| s.rung == Rung::Merchant).expect("the merchant rung");
        let craft = l.stages.iter().find(|s| s.rung == Rung::Craft).expect("the craft rung");
        assert!(merchant.day <= craft.day && craft.day > 0, "{:?}", l.stages);
        assert!(craft.cash >= 6.0 * G, "a craft's first unit is paid for");
        // The projection never falls on the mean path, and arrives.
        assert!(l.mean_day.is_some());
        assert!(l.projection.last().is_some_and(|g| *g >= 500.0 * G));
    }

    #[test]
    fn nothing_measured_measures_first_and_has_no_odds() {
        let acts = at_level(25, false, false);
        let input = LadderInput::new(acts.clone(), 1.0, 100.0 * G, 7, 45.0);
        let l = ladder(&input);
        assert_eq!(l.measure, Some(0));
        assert_eq!((l.today[0].gold, l.today[0].minutes), (None, MEASURE_MINUTES));
        assert!(!odds(&input).measurable);
        let steps = next_steps(&l.today, &acts, Chip::Usual, 0.0, STEPS, &[]);
        assert!(steps[0].measure && steps[0].place == Place::Farm);
        // At the auction house with goods to sell: those first, then the
        // measure; anywhere else the measure first.
        let mut held = acts.clone();
        held.push(Activity::batch("sell", "sell", Repeat::Once, 2.0 * G, 5.0, 0.0, 0.0));
        let day = ladder(&LadderInput::new(held.clone(), 1.0, 100.0 * G, 7, 45.0)).today;
        let first = |here: &[Place]| next_steps(&day, &held, Chip::Usual, 0.0, STEPS, here).iter().map(|s| s.place).take(2).collect::<Vec<_>>();
        assert_eq!((first(&[Place::Auction]), first(&[])), (vec![Place::Auction, Place::Farm], vec![Place::Farm, Place::Auction]));
        assert_eq!(first(&[Place::Merchant]), first(&[]), "the auction house is not at hand");
    }

    #[test]
    fn the_odds_rise_with_the_days_and_the_hours_and_say_when_it_is_likely() {
        let acts = at_level(25, true, true);
        let at = |days: u32, minutes: f64| {
            let mut s = LadderInput::new(acts.clone(), 1.0, 100.0 * G, days, minutes);
            s.paths = 300;
            odds(&s)
        };
        let week = at(7, 45.0);
        let month = at(30, 45.0);
        let week_long = at(7, 120.0);
        assert!(month.p >= week.p && week_long.p >= week.p, "{} {} {}", week.p, month.p, week_long.p);
        // The odds by day never fall, and the likely day is where they pass 8 in 10.
        assert!(week.by_day.windows(2).all(|w| w[1] >= w[0]));
        let d = week.likely_day.expect("likely within the days followed");
        assert!(week.at(d) >= LIKELY && (d == 1 || week.at(d - 1) < LIKELY));
        // Monotone in the hours for every deadline.
        for days in [7, 14, 30] {
            let mut prev = -1.0;
            for m in [20.0, 45.0, 90.0, 180.0] {
                let o = at(days, m);
                assert!(o.p >= prev - 0.02, "{days} days, {m} min: {} after {prev}", o.p);
                prev = o.p;
            }
        }
        // The same goal, the same odds.
        assert_eq!(at(7, 45.0), week);
    }

    #[test]
    fn a_goal_out_of_reach_says_so_and_gives_the_date_that_is() {
        // Level 10, 20 minutes a day: 100 g in a week is out of reach.
        let acts = at_level(10, false, true);
        let mut s = LadderInput::new(acts.clone(), 1.0, 100.0 * G, 7, 20.0);
        s.paths = 300;
        let o = odds(&s);
        assert_eq!(o.tenths, 0, "{}", o.p);
        // A smaller goal over a month is feasible, and its date is said.
        let mut small = LadderInput::new(acts, 1.0, 10.0 * G, 30, 90.0);
        small.paths = 300;
        let ok = odds(&small);
        assert!(ok.p >= 0.8, "{}", ok.p);
        assert!(ok.likely_day.unwrap() <= 30);
        // Already there.
        let mut done = s.clone();
        done.cash = 100.0 * G;
        assert_eq!(odds(&done).tenths, 10);
    }

    #[test]
    fn the_levers_say_what_moves_the_odds() {
        let acts = at_level(25, false, true);
        let mut s = LadderInput::new(acts, 1.0, 100.0 * G, 14, 45.0);
        s.paths = 300;
        s.play_share = 5.0 / 7.0;
        s.reserve = 0.25;
        let base = odds(&s);
        let effects = levers(&s, Some((Chip::Long, 90.0)));
        let names: Vec<&str> = effects.iter().map(|e| e.lever.as_str()).collect();
        assert!(names.contains(&"more_time") && names.contains(&"one_more_day") && names.contains(&"profession"), "{names:?}");
        for e in &effects {
            assert!(e.odds.p >= base.p - 0.02, "{}: {} < {}", e.lever, e.odds.p, base.p);
        }
        let best = best_lever(&base, &effects).expect("a lever");
        assert!(best.odds.p >= effects.last().unwrap().odds.p);
        assert!(effects.windows(2).all(|w| w[0].odds.p >= w[1].odds.p));
    }

    #[test]
    fn the_next_steps_are_trips_sized_by_the_chip() {
        let acts = at_level(45, true, true);
        let mut with_bags = acts.clone();
        let mut sell = Activity::batch("junk", "junk", Repeat::Once, 2.0 * G, 3.0, 0.0, 0.0);
        sell.market = 0.0;
        with_bags.push(sell);
        let day = plan_day(&with_bags, 200.0 * G, 0.25, 120.0, true, None, None);
        let steps = next_steps(&day, &with_bags, Chip::Long, 0.0, STEPS, &[]);
        assert_eq!(steps.len(), STEPS);
        // What the bags hold is sold first, with the merchant's purchases
        // on the same trip; farming comes after the town.
        assert_eq!(steps[0].place, Place::Merchant, "{steps:?}");
        assert!(steps[0].keys.contains(&"junk".to_string()) && steps[0].keys.contains(&"resale:1".to_string()), "{:?}", steps[0].keys);
        assert_eq!(steps[1].place, Place::Auction);
        // Little time: short farm blocks; plenty: long ones.
        let farm_only = plan_day(&acts[..1], 1.0, 0.0, 90.0, true, None, None);
        let short = next_steps(&farm_only, &acts, Chip::Short, 0.0, STEPS, &[]);
        let long = next_steps(&farm_only, &acts, Chip::Long, 0.0, STEPS, &[]);
        assert_eq!((short[0].place, short[0].minutes), (Place::Farm, 20.0));
        assert_eq!((long[0].place, long[0].minutes), (Place::Farm, 45.0));
        assert_eq!(long[1].place, Place::Merchant, "the loot sold after each block");
        // Refilled as it is done: ten minutes farmed, the block's rest.
        let after = next_steps(&farm_only, &acts, Chip::Long, 10.0, STEPS, &[]);
        assert_eq!(after[0].minutes, 35.0);
        // Never more than asked.
        assert!(next_steps(&day, &with_bags, Chip::Long, 0.0, 1, &[]).len() == 1);
    }

    #[test]
    fn the_checkpoints_replace_the_assumption_little_by_little() {
        assert_eq!(checkpoint(0, 4.0, 100, Some(1_000.0), 45.0), None, "too short");
        let c = checkpoint(1_000, 60.0, 5_000, Some(10_000.0), 45.0).unwrap();
        assert_eq!(c.planned, Some(10_000));
        // One session at half the plan: barely moves the factor.
        let one = realisation(&[c]);
        assert_eq!(one.observed, Some(0.5));
        assert!((one.factor - (0.125 * 0.5 + 0.875)).abs() < 1e-12, "{}", one.factor);
        // Many: close to what is real.
        let many: Vec<Checkpoint> = (0..40).map(|i| checkpoint(i * 3_600, 60.0, 5_000, Some(10_000.0), 45.0).unwrap()).collect();
        let r = realisation(&many);
        assert!(r.factor < one.factor && (r.factor - 0.5).abs() < 0.1, "{}", r.factor);
        assert_eq!(r.pace_hour, Some(5_000.0));
        assert!((r.time_ratio.unwrap() - 60.0 / 45.0).abs() < 1e-12);
        // Nothing planned: the real pace alone, as an activity.
        let free = realisation(&[checkpoint(0, 30.0, 3_000, None, 45.0).unwrap()]);
        assert_eq!((free.factor, free.observed), (1.0, None));
        let a = sessions_activity(&free, 1).unwrap();
        assert_eq!((a.per_hour, a.basis), (Some(6_000.0), Basis::Sessions));
        // Kept: 60 at most, 400 days.
        let now = 1_000 * DAY_SECS;
        let old: Vec<Checkpoint> = (0..100).map(|i| checkpoint(now - i * 10 * DAY_SECS, 30.0, 1, None, 0.0).unwrap()).collect();
        let kept = keep(&old, now);
        assert_eq!(kept.len(), 40);
        assert!(kept.windows(2).all(|w| w[0].at < w[1].at));
    }

    /// The invariants on random cases: never more gold spent than the gold
    /// less the reserve, never more minutes than given, never more than a
    /// batch (the house's demand) a day, a one-off on the first day only,
    /// never an activity whose profession is missing nor whose first unit
    /// is not paid for.
    #[test]
    fn a_days_plan_keeps_its_invariants_on_random_cases() {
        let mut r = Rng31::new(20_261_221);
        let kinds = ["farm", "gather", "junk", "resale", "vendor", "craft", "flip", "carry"];
        for case in 0..400 {
            let n = 1 + r.draw() as usize % 7;
            let acts: Vec<Activity> = (0..n)
                .map(|i| {
                    let kind = kinds[r.draw() as usize % kinds.len()];
                    let key = format!("{kind}:{i}");
                    let mut a = if matches!(kind, "farm" | "gather") {
                        let mut a = Activity::hourly(&key, kind, (r.unit() < 0.8).then(|| r.unit() * 20.0 * G));
                        if r.unit() < 0.5 {
                            a.cap_minutes = Some(r.unit() * 120.0);
                            a.after_hour = r.unit() * 5.0 * G;
                        }
                        a
                    } else {
                        let repeat = if r.unit() < 0.5 { Repeat::Daily } else { Repeat::Once };
                        let capital = if kind == "junk" { 0.0 } else { r.unit() * 200.0 * G };
                        Activity::batch(&key, kind, repeat, (r.unit() - 0.1) * 30.0 * G, 1.0 + r.unit() * 30.0, capital, capital * r.unit() * 0.3)
                    };
                    if r.unit() < 0.2 {
                        a.needs = Some("herbalism".into());
                    }
                    a.cash_days = r.draw() as u32 % 4 * u32::from(a.capital_hour > 0.0);
                    a
                })
                .collect();
            let cash = (r.unit() * r.unit() * 500.0 * G).floor();
            let reserve = r.unit() * 0.5;
            let minutes = r.unit() * 240.0;
            let first = r.unit() < 0.5;
            let left = (r.unit() < 0.5).then(|| 1 + r.draw() as u32 % 5);
            let day = plan_day(&acts, cash, reserve, minutes, first, None, left);
            let spent: f64 = day.iter().map(|b| b.capital).sum();
            let used: f64 = day.iter().map(|b| b.minutes).sum();
            assert!(spent <= spendable(cash, reserve) + 1e-6, "case {case}: {spent} of {cash}");
            assert!(used <= minutes + 1e-6, "case {case}");
            let mut seen = std::collections::BTreeSet::new();
            for b in &day {
                let a = &acts[b.activity];
                assert!(seen.insert(b.activity), "case {case}: one block an activity");
                assert!(a.needs.is_none() && a.per_hour.is_some_and(|p| p > 0.0), "case {case}: {}", a.key);
                assert!(first || a.repeat != Repeat::Once, "case {case}: a one-off after the first day");
                assert!(a.unit_cost <= spendable(cash, reserve) + 1e-6, "case {case}: its first unit");
                assert!(!(a.capital_hour > 0.0 && a.cash_days > 0 && left.is_some_and(|d| a.cash_days >= d)), "case {case}: gold back after the deadline");
                if a.repeat != Repeat::Hourly {
                    assert!(b.minutes <= a.cap_minutes.unwrap() + 1e-6, "case {case}: more than the house buys");
                }
                assert!(b.gold.unwrap() >= 0.0 && b.minutes > 0.0);
            }
        }
    }

    #[test]
    fn a_farm_spot_at_the_players_pace() {
        let a = farm_activity("farm:c1", "farm", Some(120.0), 912, Some(16), Some(815), Basis::MeasuredHere, 0);
        assert_eq!(a.per_hour, Some(120.0 * 912.0));
        assert_eq!(a.cap_minutes, Some(8.0));
        assert_eq!(a.after_hour, 120.0 * 815.0);
        assert!((a.market - 97.0 / 912.0).abs() < 1e-12 && a.cash_days == 1);
        // An hour of it is the session's gold an hour (session.rs).
        let hour = plan_day(std::slice::from_ref(&a), 0.0, 0.0, 60.0, true, None, None);
        assert_eq!(round_copper(hour[0].gold.unwrap()) as i64, crate::session::gold_per_hour(&[crate::session::PacedSource { count: 120, active_secs: 3_600, per_kill: 912, cap_kills: Some(16), after_cap: Some(815) }]).unwrap());
        let free = farm_activity("farm:c2", "farm", None, 500, None, None, Basis::MeasuredHere, 0);
        assert_eq!((free.per_hour, free.basis, free.market), (None, Basis::Unmeasured, 1.0));
        let vendor = farm_activity("farm:c3", "farm", Some(60.0), 300, Some(10), Some(300), Basis::MeasuredElsewhere, 0);
        assert_eq!((vendor.market, vendor.cash_days, vendor.basis), (0.0, 0, Basis::MeasuredElsewhere));
    }

    /// A sale whose gold comes back after the days followed (the app's
    /// days to sell of a slow item, thousands of days; `u32::MAX` once
    /// rounded) is gold that never comes back within them: the same odds
    /// and the same mean path as at the days followed, and nothing kept
    /// for each of the days in between.
    #[test]
    fn gold_back_after_the_days_followed_never_comes_back_and_costs_nothing_to_follow() {
        let acts = at_level(25, true, true);
        let input = |days: u32| {
            let mut slow = Activity::batch("sell:9", "sell", Repeat::Once, 50.0 * G, 5.0, 0.0, 0.0);
            slow.cash_days = days;
            let mut s = LadderInput::new([acts.clone(), vec![slow]].concat(), 1.0, 100.0 * G, 14, 45.0);
            s.paths = 200;
            s
        };
        let at_horizon = input(HORIZON as u32);
        let t = std::time::Instant::now();
        for days in [250_000, u32::MAX] {
            assert_eq!(odds(&input(days)), odds(&at_horizon), "{days} days");
            assert_eq!(ladder(&input(days)), ladder(&at_horizon), "{days} days");
        }
        assert!(t.elapsed() < std::time::Duration::from_secs(20), "{:?}", t.elapsed());
    }

    /// The minutes already played today are not played again: a day played
    /// to its end adds nothing more today, half of it the rest; the
    /// one-offs come in on the next day with minutes.
    #[test]
    fn a_day_played_to_its_end_counts_no_more_today() {
        let acts = at_level(25, true, true);
        let at = |played: f64| {
            let mut s = LadderInput::new(acts.clone(), 1.0, 100.0 * G, 7, 45.0);
            s.paths = 300;
            s.played_today = played;
            (ladder(&s), odds(&s))
        };
        let (fresh, fresh_odds) = at(0.0);
        let (done, done_odds) = at(45.0);
        // (With purchases the days the gold is tied up may make up for it.)
        assert!(done.mean_day >= fresh.mean_day && done.mean_day <= fresh.mean_day.map(|d| d + 1), "{:?} {:?}", done.mean_day, fresh.mean_day);
        assert!(done_odds.p <= fresh_odds.p && done_odds.likely_day.unwrap_or(u32::MAX) >= fresh_odds.likely_day.unwrap_or(u32::MAX), "{} {}", done_odds.p, fresh_odds.p);
        // Today's plan is still the whole day's (the steps and the session's rate).
        assert_eq!(done.today, fresh.today);
        // Farming alone, its loot sold the next day: today's gold at the end
        // of tomorrow.
        let farming = |played: f64| {
            let mut s = LadderInput::new(acts[..1].to_vec(), 1.0, 20.0 * G, 7, 45.0);
            s.played_today = played;
            ladder(&s)
        };
        assert_eq!(farming(45.0).mean_day, farming(0.0).mean_day.map(|d| d + 1), "a day later");
        let farm = |played: f64| farming(played).projection[1];
        let (all, half, none) = (farm(0.0), farm(20.0), farm(45.0));
        assert_eq!(none, 1.0, "nothing more today");
        assert!(((all - 1.0) * 25.0 / 45.0 - (half - 1.0)).abs() < 1.0, "the rest of today, no more: {all} {half}");
        // The bags sold on the next day with minutes, not lost.
        let mut with_bags = acts.clone();
        let mut sell = Activity::batch("junk", "junk", Repeat::Once, 30.0 * G, 3.0, 0.0, 0.0);
        sell.market = 0.0;
        with_bags.push(sell);
        let mut s = LadderInput::new(with_bags, 1.0, 100.0 * G, 7, 45.0);
        s.played_today = 45.0;
        let l = ladder(&s);
        assert!(l.projection[1] >= 30.0 * G && l.projection[0] == 1.0, "{:?}", l.projection);
    }

    /// What the bags hold is sold first; a craft of materials held (a
    /// one-off, nothing to buy) goes with the town's trips, by its place.
    #[test]
    fn a_craft_of_materials_held_is_no_sale_of_the_bags() {
        let mut craft = Activity::batch("craft:9", "craft", Repeat::Once, 5.0 * G, 4.0, 0.0, 0.0);
        craft.cash_days = 1;
        let mut junk = Activity::batch("junk", "junk", Repeat::Once, 1.0 * G, 3.0, 0.0, 0.0);
        junk.market = 0.0;
        let acts = vec![craft, junk];
        let day = plan_day(&acts, 1.0, 0.25, 45.0, true, None, None);
        assert_eq!(day[0].key, "craft:9", "the craft earns more an hour: {day:?}");
        let steps = next_steps(&day, &acts, Chip::Usual, 0.0, STEPS, &[]);
        assert_eq!(steps.iter().map(|s| s.place).collect::<Vec<_>>(), vec![Place::Merchant, Place::Craft, Place::Auction], "{steps:?}");
    }

    /// The lots' table is whole: the shares rise to one, the worst first,
    /// what comes back late no more than all of it, and its mean is the one
    /// the plans use.
    #[test]
    fn the_lots_table_is_whole() {
        let (mut from, mut worst, mut mean) = (0.0, 0.0, 0.0);
        for l in &LOTS {
            assert!(l.upto > from && l.fetched >= worst && l.first + l.second <= 1.0 + 1e-12, "{l:?}");
            mean += (l.upto - from) * l.fetched;
            (from, worst) = (l.upto, l.fetched);
        }
        assert!((from - 1.0).abs() < 1e-12 && (mean - LOT_MEAN).abs() < 1e-9, "{mean}");
        assert_eq!((lot(0.0).fetched, lot(0.3499).fetched, lot(0.35).fetched, lot(1.0).fetched), (0.40, 0.96, 0.99, 1.0));
    }

    /// A purchase can lose: the gold comes back as lots really fetch it.
    /// 100 g, a trade a day of 100 g for 108 g, 105 g wanted by the third
    /// day: one buy, reached by the lots that fetch 97.3 % or more.
    #[test]
    fn a_purchase_can_lose_gold() {
        let mut flip = Activity::batch("flip:1", "flip", Repeat::Once, 8.0 * G, 5.0, 100.0 * G, 100.0 * G);
        flip.cash_days = 1;
        // (A spot farmed that makes next to nothing: the odds need one.)
        let farm = Activity::hourly("farm:c1", "farm", Some(1.0));
        let mut s = LadderInput::new(vec![flip.clone(), farm.clone()], 100.0 * G, 105.0 * G, 4, 45.0);
        s.day_sd = 0.0;
        s.paths = 4_000;
        let o = odds(&s);
        assert!((o.p - 0.65).abs() < 0.07, "{}", o.p);
        // At a merchant's price nothing is left to chance.
        flip.market = 0.0;
        s.activities = vec![flip, farm];
        assert_eq!(odds(&s).p, 1.0);
    }

    /// A purchase whose margin is what lots lose on average is not made.
    #[test]
    fn a_margin_thinner_than_what_lots_lose_is_not_bought() {
        let buy = |margin: f64| resale("resale:1", 10.0 * margin, 5.0, 10.0, 1.0);
        let day = |margin: f64| plan_day(&[buy(margin)], 100.0 * G, 0.0, 45.0, true, None, None).len();
        assert_eq!((day(0.05), day(0.06)), (0, 1));
        // With nothing farmed there are no odds: trades alone say nothing of
        // the days ahead; with a spot farmed that makes next to nothing the
        // goal is said out of reach.
        let mut s = LadderInput::new(vec![buy(0.03)], 100.0 * G, 200.0 * G, 7, 45.0);
        s.paths = 50;
        assert!(!odds(&s).measurable);
        s.activities.push(Activity::hourly("farm:c1", "farm", Some(1.0)));
        let o = odds(&s);
        assert!(o.measurable && o.p == 0.0);
    }

    /// Once the gold and what is on sale make the target, the plan buys
    /// nothing more: the goods sell and the goal is there.
    #[test]
    fn with_the_target_on_sale_nothing_more_is_bought() {
        let acts = at_level(45, true, true);
        let at = |on_sale: f64| {
            let mut s = LadderInput::new(acts.clone(), 60.0 * G, 100.0 * G, 14, 60.0);
            s.on_sale = on_sale * G;
            s.paths = 300;
            (ladder(&s), odds(&s))
        };
        let (none, some, all) = (at(0.0), at(20.0), at(50.0));
        assert!(none.0.today.iter().any(|b| b.capital > 0.0) && some.0.today.iter().any(|b| b.capital > 0.0));
        assert!(all.0.today.iter().all(|b| b.capital == 0.0), "{:?}", all.0.today);
        assert_eq!(all.0.mean_day, Some(2), "back tomorrow");
        assert!(all.1.at(2) > 0.7 && all.1.at(4) > 0.95, "{:?}", all.1.by_day);
        assert!(some.1.p >= none.1.p);
    }

    /// The day's plan against the most its time and its gold can bring (the
    /// two divided at will: more than any real day): within 2 % on average.
    /// The best gold an hour and the best return alone were 4 % away.
    #[test]
    fn a_days_plan_is_close_to_the_best_there_is() {
        let bound = |acts: &[Activity], spend: f64, minutes: f64| {
            let segs: Vec<(f64, f64, f64)> = segments(acts, None).by_rate.iter().map(|s| (s.worth / 60.0, acts[s.act].capital_hour / 60.0, s.minutes)).collect();
            let dual = |price: f64| {
                let mut v: Vec<(f64, f64)> = segs.iter().map(|s| (s.0 - price * s.1, s.2)).filter(|x| x.0 > 0.0).collect();
                v.sort_by(|a, b| b.0.total_cmp(&a.0));
                let (mut left, mut gold) = (minutes, price * spend);
                for (rate, m) in v {
                    gold += rate * m.min(left);
                    left -= m.min(left);
                }
                gold
            };
            let (mut a, mut b) = (0.0f64, 1e3f64);
            for _ in 0..80 {
                let (x, y) = (a + (b - a) / 3.0, b - (b - a) / 3.0);
                if dual(x) < dual(y) { b = y } else { a = x }
            }
            dual(a).min(dual(0.0))
        };
        let mut r = Rng31::new(7);
        let (mut gap, mut n) = (0.0, 0);
        for _ in 0..800 {
            let mut acts = vec![Activity::hourly("farm:1", "farm", Some((0.5 + r.unit() * 6.0) * G))];
            for i in 0..12 {
                let capital = (r.unit() * 6.9 - 2.3).exp() * G;
                let margin = 0.08 + r.unit() * r.unit() * 1.2;
                acts.push(Activity::batch(&format!("x:{i}"), "resale", Repeat::Daily, capital * margin, 3.0 + r.unit() * 12.0, capital, capital * 0.02 * r.unit()));
            }
            let cash = ((r.unit() * 6.0 - 1.0).exp() * G).floor();
            let minutes = [20.0, 45.0, 90.0][r.draw() as usize % 3];
            let day = plan_day(&acts, cash, 0.25, minutes, true, None, None);
            let got: f64 = day.iter().map(|b| acts[b.activity].worth(acts[b.activity].per_hour.unwrap()) * b.minutes / 60.0).sum();
            let best = bound(&acts, spendable(cash, 0.25), minutes);
            assert!(got <= best * (1.0 + 1e-6), "{got} over {best}");
            gap += 1.0 - got / best;
            n += 1;
        }
        assert!(gap / f64::from(n) < 0.02, "{}", gap / f64::from(n));
    }

    #[test]
    fn the_generator_is_the_minimal_standard() {
        let mut r = Rng31::new(1);
        assert_eq!(r.draw(), 48_271);
        assert_eq!(r.draw(), 182_605_794);
        let mut z = Rng31::new(0);
        assert!(z.unit() > 0.0);
    }
}
