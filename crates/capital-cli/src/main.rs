//! `capital` — the Azeroth Capital engine from the terminal.
//!
//! Battle.net credentials are read from the environment variables
//! `BLIZZARD_CLIENT_ID` and `BLIZZARD_CLIENT_SECRET` (the desktop app keeps
//! them in the keychain instead). They are never printed or stored.

use std::path::PathBuf;
use std::process::ExitCode;

mod audit;
mod guides;
mod market_data;
mod reliability;
mod relations;
mod replay;
mod rivals;

use capital_core::market::MarketKey;
use capital_core::money::{format_money, parse_money};
use capital_engine::{Engine, MarketSort, RefreshOutcome};
use capital_sources::blizzard::Credentials;
use clap::{Parser, Subcommand};

#[derive(Parser)]
#[command(name = "capital", version, about = "Azeroth Capital — WoW Forever market terminal (CLI)")]
struct Cli {
    /// Database file (default: the desktop app's database).
    #[arg(long, global = true)]
    db: Option<PathBuf>,
    /// Market as region/ruleset/house, e.g. eu/normal/alliance (default:
    /// the one in the settings).
    #[arg(long, short, global = true)]
    market: Option<String>,
    #[command(subcommand)]
    command: Command,
}

// Parsed once per run: the size of the backtest's options does not matter.
#[allow(clippy::large_enum_variant)]
#[derive(Subcommand)]
enum Command {
    /// Fill the database with fictional demo data.
    Demo,
    /// Import an AzerothCapital.lua SavedVariables file, or every one found
    /// under a _forever_ folder.
    Import { path: PathBuf },
    /// Download the latest prices (Umbral Market; the Blizzard API when the
    /// settings choose it and credentials are set in the environment).
    Refresh {
        #[arg(long)]
        force: bool,
        /// Also download recipes and daily history (Umbral Market).
        #[arg(long)]
        catalogue: bool,
    },
    /// Market table, optionally filtered.
    Market {
        query: Option<String>,
        #[arg(long, default_value = "turnover")]
        sort: String,
        #[arg(long, default_value_t = 25)]
        limit: u32,
    },
    /// Price history statistics and forecasts of one item.
    Item { id: u32 },
    /// Most profitable crafts.
    Crafting {
        #[arg(long, default_value_t = 20)]
        limit: usize,
    },
    /// Production plan for a budget (e.g. "250g"); defaults to the
    /// character's gold.
    Plan {
        #[arg(long)]
        budget: Option<String>,
        #[arg(long)]
        bank: bool,
    },
    /// The cheapest path of a profession to 300 at today's prices, for your
    /// character (or, with --from, for anyone starting at that skill).
    Leveling {
        /// alchemy, blacksmithing, cooking, enchanting, engineering,
        /// first-aid, leatherworking, mining, tailoring.
        profession: String,
        /// Start at this skill with no recipe known (0: not learned yet).
        #[arg(long)]
        from: Option<u32>,
        /// Print every step's sentences.
        #[arg(long)]
        detail: bool,
    },
    /// The three houses of your region and ruleset compared, and the
    /// trades between them your character can make, after every cost.
    Markets {
        /// How many trades to list.
        #[arg(long, default_value_t = 15)]
        limit: usize,
        /// Print every trade's sum and the reasons of its score.
        #[arg(long)]
        detail: bool,
        /// Look at the markets as a character of this faction (alliance,
        /// horde) with --gold to invest, instead of your imported character.
        #[arg(long = "as")]
        faction: Option<String>,
        #[arg(long)]
        gold: Option<String>,
    },
    /// One item in every house of your region and ruleset.
    Compare { id: u32 },
    /// Bargains in your house: what to buy and list again, or sell to a merchant.
    Trading {
        #[arg(long)]
        budget: Option<String>,
    },
    /// Net worth of all imported characters.
    Portfolio,
    /// Realised profit and loss over the last N days.
    Pnl {
        #[arg(long, default_value_t = 30)]
        days: i64,
    },
    /// Write Data/AppData.lua for the addon into a _forever_ folder.
    ExportAddon { forever_root: PathBuf },
    /// Install the addon from a source folder into a _forever_ folder.
    InstallAddon { source: PathBuf, forever_root: PathBuf },
    /// Retention policy, history thinning and database statistics.
    Maintenance,
    /// How the price forecasts and the sale price the trades and bargains
    /// count on would have done on this market's own history: each forecast
    /// knows only the prices before it, and is scored against the price that
    /// stays where it is, the week's median and half-way between the two.
    /// With --decisions, the plans themselves made again day by day under
    /// two price rules; with --liquidity, the hours at the front and the
    /// length of auctions on the stored hourly prices. Reads only (the
    /// liquidity test keeps the weight it measures in `calibration`).
    Backtest {
        /// The 24-hour forecast on hourly prices (1, 6, 12 and 24 hours
        /// ahead) instead of the 7-day one on daily prices (1, 3, 7 days).
        #[arg(long)]
        hourly: bool,
        /// Days of history to use, up to now (or --until).
        #[arg(long, default_value_t = 400)]
        days: u32,
        /// Score only the days from this one on (YYYY-MM-DD, UTC): a
        /// holdout the forecasts were never tuned on.
        #[arg(long)]
        from: Option<String>,
        /// Use only the history before this day (YYYY-MM-DD, UTC).
        #[arg(long)]
        until: Option<String>,
        /// Periods of history an item needs before its first forecast
        /// (default 14 days, or 72 hours).
        #[arg(long)]
        min_history: Option<usize>,
        /// Horizons to score, in periods (e.g. 1,2,3,4,5,6,7): what the
        /// widths the bands need are measured at.
        #[arg(long, value_delimiter = ',')]
        horizons: Option<Vec<usize>>,
        /// The decision test instead: the plan of the crafts (`craft`) or
        /// the trades from Blackwater (`carry`) made again day by day,
        /// counting products at today's price held to 1.5x usual and at the
        /// expected sale price, scored on the days after. Both when no kind
        /// is given.
        #[arg(long, num_args = 0..=1, default_missing_value = "both", value_name = "craft|carry")]
        decisions: Option<String>,
        /// What a unit fetched in the decision test: `market` (the market
        /// value of the day(s) after) or `asked` (the same, never above the
        /// price asked that day). Both when omitted.
        #[arg(long, value_name = "market|asked")]
        reading: Option<String>,
        /// Gold available a day in the decision test (default 300,5000).
        #[arg(long, value_delimiter = ',')]
        budget: Option<Vec<String>>,
        /// The liquidity test instead: hours at the front of the queue and
        /// undercuts from the stored hourly prices, how steady they are
        /// between two halves of the period, and what the duration rule
        /// would have lost against the best fixed duration; with the
        /// house's sales measured hour by hour, the same on replays that
        /// sell what each hour sold, and the app's daily test of the chance
        /// from the hourly sales on held-out days (the last 30 days).
        #[arg(long)]
        liquidity: bool,
        /// The allocation test instead: the plan of the crafts made again
        /// day by day by the rule in use (the share of the sales) and by
        /// the liquidity rule (each unit at its chance of selling), bold
        /// and prudent, with each day's profit bands fitted on the picks
        /// before; scored on the day after in both readings.
        #[arg(long)]
        allocation: bool,
        /// With --allocation: only the rule in use against the liquidity
        /// rule counted at today's price (no bands), to see the quantity
        /// rule on its own.
        #[arg(long)]
        quantity_only: bool,
        /// The app's plan of the crafts against a naive plan fixed in
        /// advance (every recipe that pays at today's price, richest first,
        /// no share, no ceiling, no liquidity), same gold, same days, scored
        /// on the day after in three readings (market, asked, asked within a
        /// day's sales). Budgets as --budget (default 300,5000).
        #[arg(long)]
        paper: bool,
        /// The gate of the gold goal's odds on simulated players whose
        /// truth is known (a regime that drifts, days off, big purchases):
        /// the odds against the pace, by class and Brier score. Needs no
        /// market data.
        #[arg(long)]
        goal: bool,
        /// The gate of the tuning on the player's own results on simulated
        /// players: the tuning against the starting estimate after 80 own
        /// auctions, and the guard. Needs no market data.
        #[arg(long)]
        tuning: bool,
        /// The gate of the personal rates in the plan on simulated players:
        /// the personal rate in place of the tuning (the rule the app uses,
        /// and the others tried) against the tuning alone, on the price
        /// reached and the chance of selling. Needs no market data.
        #[arg(long)]
        personal: bool,
        /// The offline gate of the lives of the auctions: simulated houses
        /// scanned every hour (a market with plenty of trade and a thin
        /// one) through the whole pipeline of the app, in a database of
        /// their own: the lives read against the truth, the chances against
        /// the simulated chance of being bought, the gate in the product,
        /// Brier scores with their intervals. A simulation: it proves the
        /// pipeline, not the real market. Needs no market data.
        #[arg(long)]
        lives: bool,
        /// With --lives: a big house (tens of thousands of listings) in a
        /// temporary database file, to measure how much the database grows.
        #[arg(long)]
        big: bool,
        /// With --lives: seeds of each house (default 1).
        #[arg(long)]
        seeds: Option<u64>,
        /// Simulated players for --goal and --tuning.
        #[arg(long)]
        players: Option<usize>,
        /// Paths a player's odds are simulated on (--goal; default 2000).
        #[arg(long)]
        paths: Option<usize>,
        /// A steady fall of the market a day, in logs (--goal; e.g. -0.1:
        /// halving in a week), on top of the regime that drifts.
        #[arg(long, allow_hyphen_values = true)]
        decay: Option<f64>,
        /// `tk`: the check of the sales measured per house on real data.
        /// The --items most traded items of the house (copper over 24
        /// hours) are read from auctionhouse.tk.gg, 720 hours and the daily
        /// candles each, one at a time and spaced (about 3 s an item), into
        /// a database of their own in memory (never the app's); the
        /// forecasts, the price bands, the weekly rhythm and the liquidity
        /// are tested on them, and the sales a day measured at the house
        /// are set against the region's estimate (two requests to Umbral
        /// Market). With --cache, what was downloaded is kept there and
        /// read again on the next run.
        #[arg(long, value_name = "tk")]
        source: Option<String>,
        /// With --source tk: items of the sample (default 300).
        #[arg(long, default_value_t = 300)]
        items: usize,
        /// With --source tk: the supply test instead. The sample adds the
        /// products of the database's recipes that sold 10 or more in the
        /// house's last 24 hours and their materials; the plan of the
        /// crafts is made again at the end of each day by the rule before
        /// (the share of the sales only) and by the rules that weigh the
        /// units already on sale (bound and ranked with a longest wait of
        /// 1, 2 and 3 days, bound alone with 1 and 3), and each batch is
        /// sold through the hours that followed (the hour's sales taken
        /// from the cheapest units first): gold realised, gold tied up,
        /// units unsold, listings expired, each day from the same gold and
        /// with one purse carried from day to day. Budgets as --budget
        /// (default 300,5000).
        #[arg(long)]
        supply: bool,
        /// With --source tk: a folder for the downloaded data.
        #[arg(long)]
        cache: Option<PathBuf>,
        /// The fit of the forecast's bands instead: the widths that held
        /// 80 % and 95 % of the prices on the samples kept in --caches
        /// (folders `…/<house key>` of `backtest --source tk --cache`; the
        /// folders of one house merged), fitted on the forecasts whose
        /// prices all came before --from (default: half-way through the
        /// origins) and checked on those made from then on, beside the
        /// widths in use. Daily, or with --hourly the 24-hour forecast. No
        /// request is made.
        #[arg(long)]
        bands: bool,
        /// With --bands: the cache folders of the samples.
        #[arg(long, value_delimiter = ',')]
        caches: Vec<PathBuf>,
        /// With --source tk: the check of the partial pooling instead (the
        /// 7-day forecast's spread drawn toward its category's, and the
        /// sales a day of items seen briefly), on the sample's real prices
        /// and hourly sales. Only auctionhouse.tk.gg is asked.
        #[arg(long)]
        pooling: bool,
    },
    /// Your gold goal with the odds of reaching it: set it with --gold and
    /// --by, remove it with --clear. "7 in 10. You reach 1,000g by 24
    /// December in about 7 cases in 10, if you make no extraordinary
    /// purchase." With --log, what the app said of your goals day by day.
    Goal {
        /// The goal, e.g. 1000g.
        #[arg(long)]
        gold: Option<String>,
        /// The deadline (YYYY-MM-DD, the end of that day, UTC).
        #[arg(long)]
        by: Option<String>,
        #[arg(long)]
        clear: bool,
        #[arg(long)]
        log: bool,
    },
    /// Measure the tables the ranges are drawn from on this market's last
    /// 30 days (price bands, profit bands of the plan's own picks, how long
    /// margins last), test each on the days it was not fitted on, and keep
    /// them: a table that fails its test gives no range ("first estimate").
    Calibrate,
    /// Today's plan for your character: crafts, bargains, trades between
    /// houses and sales from stock in one plan, with its range, and why
    /// each line has the quantity it has.
    Today {
        /// The character (default: the market's crafter).
        #[arg(long)]
        character: Option<String>,
    },
    /// The stock for the next weekly reset (the raid week): what to have
    /// ready, how many, how to post it, what it should bring and what is at
    /// risk if prices fall back to before the raids' run-up; with the
    /// figures of the weekly rhythm's gate. Not added to today's number.
    ResetStock,
    /// The lives of this house's auctions from the hourly Battle.net
    /// scans: what is kept and how much room it takes, whether your own
    /// auctions are found in the scans by id or by price, and whether the
    /// chances from real auctions passed their test (and why not).
    Lives,
    /// The record of your own results: your auctions by length (sold,
    /// expired, cancelled, deposits lost), what the app said would sell
    /// within the day and how often it did, the price you were paid against
    /// the price advised. Over the last 30 days; this command sends
    /// nothing.
    Track,
    /// Set your market and game folder once, e.g.
    /// `capital setup --market eu/rp/alliance --language en`.
    Setup {
        /// The `_forever_` folder (found automatically when omitted).
        #[arg(long)]
        game: Option<PathBuf>,
        /// Language of the addon's texts: `en` or `it`.
        #[arg(long)]
        language: Option<String>,
    },
    /// The website's public market data, for the project's hourly job:
    /// every Forever house read with the project's own API client.
    #[command(name = "market-data", subcommand)]
    MarketData(market_data::MarketData),
    /// Keep the game in sync, in the background: install or update the addon,
    /// download prices every hour, and each time the game saves (/reload,
    /// logout) import its data and write the addon's prices and lists.
    /// Stop it with Ctrl-C.
    Sync {
        /// The `_forever_` folder (default: the one set up, else found).
        #[arg(long)]
        game: Option<PathBuf>,
        /// One round, then exit (for a scheduled task).
        #[arg(long)]
        once: bool,
    },
}

/// The addon bundled beside the program (`Addon/AzerothCapital`), if any.
fn bundled_addon() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?;
    let dir = exe.parent()?;
    [dir.join("Addon").join("AzerothCapital"), dir.join("AzerothCapital")].into_iter().find(|p| p.join("AzerothCapital.toc").is_file())
}

/// The game folder: the argument, else the one set up, else the usual
/// install locations.
fn game_folder(engine: &Engine, arg: Option<PathBuf>) -> Result<PathBuf, String> {
    if let Some(p) = arg {
        return if capital_engine::wow::looks_like_install(&p) { Ok(p) } else { Err(format!("{} is not a WoW Forever folder (_forever_)", p.display())) };
    }
    if let Some(p) = engine.settings().map_err(|e| e.to_string())?.wow_path.map(PathBuf::from).filter(|p| capital_engine::wow::looks_like_install(p)) {
        return Ok(p);
    }
    capital_engine::wow::detect_install().ok_or_else(|| "WoW Forever not found: pass --game \"<path to _forever_>\" or run `capital setup --game …`".to_string())
}

/// Newest modification time of the addon's SavedVariables files.
fn saved_at(game: &std::path::Path) -> Option<std::time::SystemTime> {
    capital_engine::wow::find_saved_variables(game).iter().filter_map(|p| std::fs::metadata(p).ok()?.modified().ok()).max()
}

fn stamp() -> String {
    let t = now();
    format!("{:02}:{:02} UTC", (t % 86_400) / 3_600, (t % 3_600) / 60)
}

/// One round of the sync: what changed since `last_save`. `wait_settle`:
/// leave a save written in the last seconds for the next round (the game
/// may still be writing it); a single round imports it at once.
fn sync_round(engine: &Engine, game: &std::path::Path, market: &MarketKey, last_save: &mut Option<std::time::SystemTime>, last_refresh: &mut i64, wait_settle: bool) -> Result<(), String> {
    let e = |x: capital_engine::EngineError| x.to_string();
    let t = now();
    let mut export = false;
    // The game wrote its save (a few seconds ago, so the file is complete).
    if let Some(saved) = saved_at(game) {
        let settled = !wait_settle || saved.elapsed().map(|d| d.as_secs() >= 3).unwrap_or(true);
        if settled && last_save.map_or(true, |l| saved > l) {
            *last_save = Some(saved);
            let r = engine.import_from_game_folder(game, t).map_err(e)?;
            println!("[{}] game saved: {} characters, {} ledger entries imported", stamp(), r.characters_updated, r.ledger_new);
            export = true;
        }
    }
    // The prices of the house the character plays in (same region and
    // ruleset as set up).
    let target = match engine.last_played_market().map_err(e)? {
        Some(p) if p.region == market.region && p.ruleset == market.ruleset => p,
        _ => market.clone(),
    };
    let interval = i64::from(engine.settings().map_err(e)?.refresh_interval_minutes.max(15)) * 60;
    if t - *last_refresh >= interval {
        *last_refresh = t;
        match engine.refresh_market(&target, credentials().as_ref(), t, false) {
            Ok(r) if r.outcome == RefreshOutcome::Updated => {
                println!("[{}] {}: {} prices", stamp(), r.market, r.quotes);
                export = true;
            }
            Ok(_) => {}
            Err(err) => println!("[{}] prices not updated: {err}", stamp()),
        }
        // The other houses of the same ruleset, for the comparison.
        let others = engine.refresh_other_houses(&target, t);
        if others > 0 {
            println!("[{}] other houses updated: {others}", stamp());
            export = true;
        }
        // The event calendar, once a day; without it the one in use stays.
        if let Ok(n) = engine.refresh_calendar(t, false) {
            if n > 0 {
                println!("[{}] calendar: {n} events", stamp());
                export = true;
            }
        }
    }
    if export {
        let mut zones: Vec<String> = engine.map_points().map_err(e)?.into_iter().map(|p| p.zone).collect();
        zones.sort();
        zones.dedup();
        let r = engine.export_addon_data(game, &target, None, &zones, t).map_err(e)?;
        println!("[{}] addon data written: {} prices, {} shopping lines (/reload in game)", stamp(), r.priced_items, r.shopping_lines);
    }
    Ok(())
}

fn default_db() -> PathBuf {
    let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("."));
    if cfg!(target_os = "macos") {
        // The sandboxed app keeps its database in its container.
        let container = home.join("Library/Containers/com.natsume911.AzerothCapital/Data/Library/Application Support/AzerothCapital/capital.sqlite");
        if container.exists() {
            return container;
        }
        home.join("Library/Application Support/AzerothCapital/capital.sqlite")
    } else if cfg!(target_os = "windows") {
        std::env::var_os("APPDATA").map(PathBuf::from).unwrap_or(home).join("AzerothCapital").join("capital.sqlite")
    } else {
        std::env::var_os("XDG_DATA_HOME").map(PathBuf::from).unwrap_or_else(|| home.join(".local/share")).join("azeroth-capital").join("capital.sqlite")
    }
}

fn now() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

fn credentials() -> Option<Credentials> {
    credentials_from(std::env::var("BLIZZARD_CLIENT_ID").ok(), std::env::var("BLIZZARD_CLIENT_SECRET").ok())
}

/// The client ID and secret without any whitespace (a value pasted with a
/// line break or a space is refused by Battle.net); `None` when either is
/// missing or empty.
fn credentials_from(id: Option<String>, secret: Option<String>) -> Option<Credentials> {
    let clean = |s: String| -> Option<String> {
        let s: String = s.chars().filter(|c| !c.is_whitespace()).collect();
        (!s.is_empty()).then_some(s)
    };
    Some(Credentials { client_id: clean(id?)?, client_secret: clean(secret?)? })
}

/// An amount of gold: a plain number is gold (`300`), else as `money_arg`.
fn gold_arg(s: &str) -> Result<i64, String> {
    match s.trim().parse::<u64>() {
        Ok(g) => Ok(g as i64 * 10_000),
        Err(_) => money_arg(&Some(s.to_string())).map(|v| v.unwrap_or(0)),
    }
}

fn money_arg(s: &Option<String>) -> Result<Option<i64>, String> {
    s.as_ref().map(|v| parse_money(v).ok_or_else(|| format!("invalid amount `{v}` (use e.g. 250g, 12g 50s, 1.5g)"))).transpose()
}

/// `YYYY-MM-DD` (UTC) to the timestamp of its midnight.
fn parse_day(s: &str) -> Result<i64, String> {
    let bad = || format!("invalid day `{s}` (use YYYY-MM-DD)");
    let p: Vec<i64> = s.trim().split('-').map(|x| x.parse().map_err(|_| bad())).collect::<Result<_, _>>()?;
    let [y, m, d] = p[..] else { return Err(bad()) };
    if !(1..=12).contains(&m) || !(1..=31).contains(&d) {
        return Err(bad());
    }
    // Days since 1970-01-01 of a Gregorian date (H. Hinnant's algorithm).
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * ((m + 9) % 12) + 2) / 5 + d - 1;
    Ok((era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468) * 86_400)
}

/// A timestamp as `YYYY-MM-DD` (UTC), with the hour when not midnight.
fn show_day(t: i64) -> String {
    let z = t.div_euclid(86_400) + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    match t.rem_euclid(86_400) {
        0 => format!("{y:04}-{m:02}-{d:02}"),
        s => format!("{y:04}-{m:02}-{d:02} {:02}:00", s / 3_600),
    }
}

/// The tables of `capital backtest`.
fn print_backtest(market: &MarketKey, r: &capital_core::backtest::BacktestReport) {
    use capital_core::backtest::GroupScore;
    let unit = if r.step_secs >= 86_400 { "d" } else { "h" };
    let ratio = |v: Option<f64>| v.map(|x| format!("{x:.3}")).unwrap_or_else(|| "—".into());
    let ci = |v: Option<(f64, f64)>| v.map(|(a, b)| format!("[{a:.3}–{b:.3}]")).unwrap_or_else(|| "".into());
    let share = |n: usize, of: usize| if of > 0 { format!("{:.0}%", n as f64 * 100.0 / of as f64) } else { "—".into() };
    println!(
        "Backtest of {}: {} items, {} forecasts ({} declined: too little history on their grid).",
        market.id(),
        r.items,
        r.forecasts,
        r.declined
    );
    match (r.first_origin, r.last_target) {
        (Some(a), Some(b)) => println!("Forecasts made from {} on, scored on prices up to {}.", show_day(a), show_day(b)),
        _ => println!("Nothing to score: an item needs its history first (see --min-history)."),
    }
    if let Some(p) = r.partial_period {
        println!("{} is still going on: never a target.", show_day(p));
    }
    println!("Error: mean absolute log error (0.10 is about 10 % off). Ratios: summed error over that of \"the price stays\" on the same cells (under 1 is better); [95 % interval, resampling the items].");
    println!();
    println!("{:>5} {:>7} {:>4} {:>6} | {:>6} {:<15} {:>6} {:>6} {:>6} {:<15} | {:>6} {:<15}", "ahead", "cells", "orig", "naive", "fcst", "", "median", "mix", "sale", "", "f/mix", "");
    for h in &r.horizons {
        let e = &h.errors;
        println!(
            "{:>4}{unit} {:>7} {:>4} {:>6} | {:>6} {:<15} {:>6} {:>6} {:>6} {:<15} | {:>6} {:<15}",
            h.horizon,
            e.cells,
            h.origins,
            e.naive_mae().map(|m| format!("{m:.3}")).unwrap_or_else(|| "—".into()),
            ratio(e.forecast_vs_naive()),
            ci(h.forecast_vs_naive_ci),
            ratio(e.median_vs_naive()),
            ratio(e.mix_vs_naive()),
            ratio(e.sale_vs_naive()),
            ci(h.sale_vs_naive_ci),
            ratio(e.forecast_vs_mix()),
            ci(h.forecast_vs_mix_ci)
        );
    }
    println!();
    println!("Bands of the forecast: share of actual prices inside (80 % and 95 % asked), median top/bottom of the 80 % band, and the width that would have held 80 % and 95 % (× the forecast's one-step spread).");
    for h in &r.horizons {
        println!(
            "{:>4}{unit}  80%: {:>5.1}%  95%: {:>5.1}%  width ×{:.2}  needed {:.2} / {:.2}   moves of 10%+ called: {} right {}  (mix: {} right {})",
            h.horizon,
            h.coverage80 * 100.0,
            h.coverage95 * 100.0,
            h.width80,
            h.needed80,
            h.needed95,
            h.moves_called,
            share(h.moves_right, h.moves_called),
            h.mix_moves_called,
            share(h.mix_moves_right, h.mix_moves_called)
        );
    }
    let table = |title: &str, groups: &[GroupScore]| {
        if groups.is_empty() {
            return;
        }
        println!();
        println!("{title}: forecasts, then per horizon the forecast's and the mix's ratio to naive, and the 80 % band's hold.");
        let mut names: Vec<&str> = groups.iter().map(|g| g.group.as_str()).collect();
        names.sort_unstable();
        names.dedup();
        for name in names {
            let rows: Vec<&GroupScore> = groups.iter().filter(|g| g.group == name).collect();
            let calls = rows.iter().map(|g| g.forecasts).max().unwrap_or(0);
            let line: Vec<String> = rows
                .iter()
                .map(|g| format!("{}{unit} {} / {} ({:.0}%, n={})", g.horizon, ratio(g.errors.forecast_vs_naive()), ratio(g.errors.mix_vs_naive()), g.coverage80 * 100.0, g.errors.cells))
                .collect();
            println!("  {:<24} {:>7}  {}", name, calls, line.join("   "));
        }
    };
    table("By the forecast's confidence label", &r.by_confidence);
    table("By the model the forecast chose", &r.by_model);
    table("By sales a day (latest prices)", &r.by_liquidity);
    table("By copper traded a day at the house (its busiest items first: the house's check of the pull is made of these)", &r.by_turnover);
    table("Where the last price stood 25 %+ above the usual one (what choosing the dearest picks); sale price ratio below", &r.dear);
    for g in &r.dear {
        println!("  dear {}{unit}: sale {} / naive, mix {}", g.horizon, ratio(g.errors.sale_vs_naive()), ratio(g.errors.mix_vs_naive()));
    }
}

/// The tables of `capital backtest --decisions`.
fn print_decisions(market: &MarketKey, r: &capital_core::backtest::decisions::DecisionReport) {
    use capital_core::backtest::decisions::{DecisionKind, Reading, LEVEL, TOLERANCE};
    let g = |c: f64| c / 10_000.0;
    let what = match r.kind {
        DecisionKind::Craft => format!("the plan of the crafts at {}", market.id()),
        DecisionKind::Carry => format!("the trades carried from Blackwater to the faction houses of {}/{}", market.region.as_str(), market.ruleset),
    };
    println!("Decision test of {what}: {} days of decisions{}.", r.decision_days, match (r.first_day, r.last_day) {
        (Some(a), Some(b)) => format!(", {} to {}", show_day(a), show_day(b)),
        _ => String::new(),
    });
    if r.decision_days == 0 {
        println!("Nothing to score: a week of daily prices comes before the first decision, and a day after the last.");
        return;
    }
    println!("Today's price is each day's market value (never the feed's daily minimum). Rules: A = {}; B = {}.", r.baseline.label(), r.candidate.label());
    println!("Gold a day; realised on paper in two readings: market (the market value of the day after, or the mean of the days the goods take to sell), asked (the same, never above the price asked that day). A unit is never sold at a price nobody asked; nothing here is a real sale.");
    println!();
    println!("{:<34} {:<6} | {:>8} {:>8} {:>5} {:>5} {:>5} | {:>8} {:>8} {:>5} {:>5} {:>5} | {:>8} {:<18} {:>6}  B", "", "", "A exp", "A real", "ratio", "loss", "n", "B exp", "B real", "ratio", "loss", "n", "B - A", "95 %", "better");
    for c in &r.comparisons {
        let d = c.days.max(1) as f64;
        let ratio = |x: Option<f64>| x.map(|v| format!("{v:.2}")).unwrap_or_else(|| "—".into());
        println!(
            "{:<34} {:<6} | {:>8.1} {:>8.1} {:>5} {:>4.0}% {:>5} | {:>8.1} {:>8.1} {:>5} {:>4.0}% {:>5} | {:>+8.1} [{:>+7.1}, {:>+7.1}] {:>3}/{:<3} {}",
            c.label,
            c.reading.label(),
            g(c.baseline.expected as f64 / d),
            g(c.baseline.realised as f64 / d),
            ratio(c.baseline.ratio()),
            c.baseline.loss_share() * 100.0,
            c.baseline.actions,
            g(c.candidate.expected as f64 / d),
            g(c.candidate.realised as f64 / d),
            ratio(c.candidate.ratio()),
            c.candidate.loss_share() * 100.0,
            c.candidate.actions,
            g(c.diff_per_day),
            g(c.diff_ci.0),
            g(c.diff_ci.1),
            c.better_days,
            c.days,
            c.verdict().label(),
        );
    }
    println!();
    println!("Gold spent a day and realised per 100 g spent:");
    for c in &r.comparisons {
        let d = c.days.max(1) as f64;
        let per = |x: &capital_core::backtest::decisions::RuleResult| if x.spent > 0 { format!("{:+.1}", 100.0 * x.realised as f64 / x.spent as f64) } else { "—".into() };
        println!("  {:<34} {:<6}  A {:>8.1} g, {:>6}   B {:>8.1} g, {:>6}", c.label, c.reading.label(), g(c.baseline.spent as f64 / d), per(&c.baseline), g(c.candidate.spent as f64 / d), per(&c.candidate));
    }
    for reading in Reading::BOTH {
        if let (Some(a), Some(b)) = (r.ratio(r.baseline, reading), r.ratio(r.candidate, reading)) {
            println!("Realised over expected, {} reading: A {a:.2}, B {b:.2}.", reading.label());
        }
    }
    let in_use = match r.kind {
        DecisionKind::Craft => r.baseline,
        DecisionKind::Carry => r.candidate,
    };
    println!(
        "B may replace A when the lower end of the interval of B - A is above -{:.0} % of A's realised gold in every reading, budget and pair of houses, and B loses on no larger share of its actions (passes); B does not pass when the whole interval is below zero or it loses more often anywhere; in between no loss is shown. B: {}.",
        TOLERANCE * 100.0,
        r.verdict().label()
    );
    println!(
        "Rule in use for these decisions: {}. Its level (realised over expected within {:.1} to {:.1} in every reading): {}.",
        in_use.label(),
        LEVEL.0,
        LEVEL.1,
        if r.level_holds(in_use) { "holds" } else { "out of range" }
    );
    println!();
}

/// The tables of `capital backtest --liquidity`.
fn print_pooling(market: &MarketKey, r: &capital_engine::tk_check::PoolingCheck) {
    let pct = |x: f64| format!("{:.1}%", x * 100.0);
    for (history, g) in &r.spread {
        let given = history.map_or("all their days".to_string(), |d| format!("their last {d} days"));
        println!("\nThe 7-day forecast's spread pooled toward its category ({}), forecasts given {given}:", market.id());
        println!("  h  class  cells items MAE   | cover80 own pooled | cover95 own pooled | score80 own pooled | score95 own pooled || out of sample: cover80 | cover95 | score80 | score95 || needed80 | needed95");
        for row in &g.rows {
            println!(
                "  {:<2} {:<6} {:>5} {:>5} {:.3} | {:>6} {:>6} | {:>6} {:>6} | {:.3} {:.3} | {:.3} {:.3} || {:>6} {:>6} | {:>6} {:>6} | {:.3} {:.3} | {:.3} {:.3} || {:.2} {:.2} | {:.2} {:.2}",
                row.h,
                row.class,
                row.cells,
                row.items,
                row.mae,
                pct(row.cover80[0]),
                pct(row.cover80[1]),
                pct(row.cover95[0]),
                pct(row.cover95[1]),
                row.score80[0],
                row.score80[1],
                row.score95[0],
                row.score95[1],
                pct(row.oos_cover80[0]),
                pct(row.oos_cover80[1]),
                pct(row.oos_cover95[0]),
                pct(row.oos_cover95[1]),
                row.oos_score80[0],
                row.oos_score80[1],
                row.oos_score95[0],
                row.oos_score95[1],
                row.needed80[0],
                row.needed80[1],
                row.needed95[0],
                row.needed95[1],
            );
        }
        match (g.ratio, g.ratio_ci) {
            (Some(x), Some((lo, hi))) => println!("  80 % interval score, 1+3+7 days out of sample, pooled over own: {x:.3} (95 % interval {lo:.3} to {hi:.3}); passes: {}", g.passes),
            (Some(x), None) => println!("  80 % interval score pooled over own: {x:.3} (too few items for an interval); passes: {}", g.passes),
            _ => println!("  too few forecasts to judge"),
        }
    }
    println!("\nSales a day of an item seen for a few hours, pooled toward its category (the week after scored, ln(1 + units a day)):");
    for row in &r.sales.rows {
        let ci = row.ratio_ci.map_or("-".to_string(), |(lo, hi)| format!("{lo:.3} to {hi:.3}"));
        println!(
            "  {:>2} hours: {} items, {} cases; error own {:.3}, pooled {:.3}, ratio {:.3} ({ci}); with no sale seen ({} cases): own {:.3}, pooled {:.3}",
            row.hours,
            row.items,
            row.cases,
            row.mae[0],
            row.mae[1],
            row.ratio.unwrap_or(f64::NAN),
            row.zero_items,
            row.zero_mae[0],
            row.zero_mae[1]
        );
    }
    println!("  passes: {}", r.sales.passes);
}

fn print_liquidity_backtest(market: &MarketKey, r: &capital_core::liquidity::LiquidityBacktest) {
    println!("Liquidity test of {}: {} items with hourly prices, {} hours ({} to {}).", market.id(), r.items, r.hours, r.first.map(show_day).unwrap_or_default(), r.last.map(show_day).unwrap_or_default());
    if r.items == 0 {
        println!("No hourly prices: the app (or the companion) keeps them while it runs; a week of hours is needed.");
        return;
    }
    println!("Undercut: the lowest price fell from one hour to the next in {:.0} % of the hours (median item: every {:.1} h).", r.undercut_share * 100.0, r.median_hours_between_undercuts);
    println!(
        "A listing one copper under the lowest price stays at the front (nobody cheaper) {:.0} % of its first 2 h, {:.0} % of 8 h, {:.0} % of 24 h.",
        r.front[0] * 100.0,
        r.front[1] * 100.0,
        r.front[2] * 100.0
    );
    println!(
        "Hours at the front by item, first half against second half of the period: correlation {} over {} items; weight n0 = {:.1} days (written to calibration).",
        r.halves_correlation.map(|c| format!("{c:.2}")).unwrap_or_else(|| "—".into()),
        r.halves_items,
        r.n0_days
    );
    println!(
        "Chance to sell out within the auction, predicted on the first half, replayed on the second ({} cases): Brier {:.3} (rule in use, Poisson {:.3}; base rate {:.3}); reliability gap {} points.",
        r.sell_cases,
        r.brier,
        r.brier_poisson,
        r.brier_base,
        r.reliability_gap.map(|g| format!("{:.0}", g * 100.0)).unwrap_or_else(|| "—".into())
    );
    if let Some(c) = &r.house_curve {
        let row = |k: usize| c.at_least[k].iter().map(|v| format!("{v:.2}")).collect::<Vec<_>>().join(" / ");
        println!("The house's curve on the first half (chance of at least 1 / 10 / 25 / 50 / 100 % of the hours at the front): 2 h {}; 8 h {}; 24 h {}.", row(0), row(1), row(2));
    }
    println!("Duration rule against the best fixed length, replayed on the second half (10 s margin, a tenth of a day's sales, three listings at most):");
    print_regret(&r.regret, "  ");
    println!();
}

/// The duration rule's table: per sessions a day and merchant price, its
/// net a unit against each fixed length's.
fn print_regret(rows: &[capital_core::liquidity::DurationRegret], indent: &str) {
    for g in rows {
        println!(
            "{indent}{} session(s) a day, merchant price {:>4}: rule {:>6.1} c a unit, fixed 2 h {:>6.1} / 8 h {:>6.1} / 24 h {:>6.1}; best fixed {:>2} h; regret {:+.1} % of the margin (picked 2/8/24 h: {}/{}/{})",
            g.sessions,
            format_money(g.vendor),
            g.rule_net,
            g.fixed_net[0],
            g.fixed_net[1],
            g.fixed_net[2],
            g.best_fixed,
            g.regret * 100.0,
            g.picks[0],
            g.picks[1],
            g.picks[2]
        );
    }
}

/// The test of the chance of selling from the hourly sales (the product's
/// daily gate): the scores on held-out days, the verdict, the duration
/// rule's table under each chance.
fn print_sales_odds(market: &MarketKey, t: &capital_core::liquidity::sales::SalesOddsTest) {
    use capital_core::liquidity::sales::{OddsInUse, OddsScore, CALIBRATION_DAYS, GAP_MAX, GATE_MIN_CASES, GATE_MIN_DAYS, WARM_DAYS};
    let gap = |s: &OddsScore| s.gap.map(|g| format!("{:>2.0}", g * 100.0)).unwrap_or_else(|| " —".into());
    println!(
        "Chance to sell out from the hourly sales at {}: {} items, {} hours; each day predicted from the days before it only (curves fitted again, the sales a day known at each hour), from the {}th day of windows; listings of 2, 8 and 24 h of a tenth of the sales a day, one copper under the lowest price, every hour.",
        market.id(),
        t.items,
        t.hours,
        WARM_DAYS + 1
    );
    if t.cases == 0 {
        println!("Too few days of hourly prices and sales to score any ({} predicted, {} needed before the first scored).", t.days_predicted, CALIBRATION_DAYS);
        println!();
        return;
    }
    println!(
        "Scored: {} days from {} ({} predicted; the first {} only teach the recalibration, then each day's is fitted on the days before it), {} listings, {:.1} % sold out; weight of the tier's curve n0 = {:.1} days.",
        t.days_scored,
        t.first_scored.map(show_day).unwrap_or_default(),
        t.days_predicted,
        CALIBRATION_DAYS,
        t.cases,
        t.sold_out * 100.0,
        t.n0_days
    );
    for (label, s) in [("base rate (by length)", &t.base), ("rule in use (hours at the front x a steady rate)", &t.rule), ("from the hourly sales, raw", &t.raw), ("from the hourly sales, recalibrated", &t.sales)] {
        println!("  {label:<50} Brier {:.4}  reliability gap {} points", s.brier, gap(s));
    }
    for l in &t.lengths {
        println!(
            "  {:>2} h: {:>7} listings, {:>5.1} % sold out; Brier base {:.4} / rule {:.4} / sales {:.4}; reliability gap base {} / rule {} / sales {} points",
            l.hours,
            l.cases,
            l.sold_out * 100.0,
            l.base.brier,
            l.rule.brier,
            l.sales.brier,
            gap(&l.base),
            gap(&l.rule),
            gap(&l.sales)
        );
    }
    let bins = |v: &[capital_core::liquidity::sales::Bin]| v.iter().map(|b| format!("{:.1}-{:.1}: {} at {:.2} sold {:.2}", b.from, b.from + 0.2, b.cases, b.predicted, b.sold_out)).collect::<Vec<_>>().join(" | ");
    println!("  Reliability, fifths of the chance (listings, mean chance, share sold out):");
    println!("    rule:  {}", bins(&t.bins_rule));
    println!("    sales: {}", bins(&t.bins_sales));
    let verdict = match t.in_use {
        _ if !t.enough => format!("not judged: {} listings over {} days scored, {GATE_MIN_CASES} over {GATE_MIN_DAYS} needed; the rule stays", t.cases, t.days_scored),
        OddsInUse::Sales => "passes: the chance from the hourly sales is used".to_string(),
        OddsInUse::Rule => "does not pass: the rule stays".to_string(),
        OddsInUse::Base => "does not pass, and the rule loses to the base rate: the base rate is used".to_string(),
    };
    println!("  Gate (beat the base rate and the rule on Brier, reliability gap under {:.0} points, a convention): {verdict}.", GAP_MAX * 100.0);
    if !t.regret_rule.is_empty() {
        println!("Duration rule against the best fixed length on the days scored (10 s margin, a tenth of the sales a day known then, three listings at most):");
        println!("  with the rule in use (before):");
        print_regret(&t.regret_rule, "    ");
        println!("  with the chance from the hourly sales, recalibrated{}:", if t.in_use == OddsInUse::Sales { " (in use)" } else { "" });
        print_regret(&t.regret_sales, "    ");
        if t.in_use == OddsInUse::Base {
            println!("  with the base rate (in use):");
            print_regret(&t.regret_base, "    ");
        }
    }
    println!();
}

/// `capital backtest --source tk`.
fn print_tk_validation(market: &MarketKey, v: &capital_engine::tk_check::TkValidation) {
    let day = |t: Option<i64>| t.map(show_day).unwrap_or_else(|| "—".into());
    let pct = |x: f64| format!("{:.0}%", x * 100.0);
    let num = |x: Option<f64>| x.map(|v| format!("{v:.2}")).unwrap_or_else(|| "—".into());
    println!();
    println!("=== Sales measured per house (auctionhouse.tk.gg) at {} ({}) ===", market.id(), v.key);
    println!(
        "{} items, {} hourly prices, {} hours of sales observed, from {} to {}; the site's current rules of inference since {} (sales before it not used).",
        v.items,
        v.price_points,
        v.sales_hours,
        day(v.first),
        day(v.last),
        day(v.method_since)
    );
    println!();
    println!("--- Forecasts against \"the price stays\" (daily: 1, 3, 7 days) ---");
    print_backtest(market, &v.daily);
    println!();
    println!("--- The 24-hour forecast (hourly: 1, 6, 12, 24 hours) ---");
    print_backtest(market, &v.hourly);
    println!();
    println!("--- Price bands ---");
    print_calibration(&v.calibration);
    println!();
    println!("--- Weekly rhythm (raids opened {}) ---", day(v.raid_opened));
    for (label, g) in [("as the app measures it (weeks after the raids opened tested)", &v.rhythm), ("every week tested", &v.rhythm_every_week)] {
        println!(
            "  {label}: {} — {} item-weeks over {} weeks tested, {} complete weeks of {} items ({} after the raids opened), mean gain {} (80 % lower bound {}).",
            g.state.as_str(),
            g.cases,
            g.tested_weeks,
            g.weeks_used,
            g.items,
            g.after_raid,
            g.gain_pct().map(|x| format!("{x:+.1}%")).unwrap_or_else(|| "—".into()),
            g.low_pct().map(|x| format!("{x:+.1}%")).unwrap_or_else(|| "—".into())
        );
    }
    let shares = |s: &Option<capital_core::weekly::SalesShares>| {
        s.as_ref().map(|s| format!("{} (over {} weeks)", s.days.iter().map(|d| format!("{:.0}%", d * 100.0)).collect::<Vec<_>>().join(" "), s.weeks)).unwrap_or_else(|| "not measured".into())
    };
    println!("  Group of the rhythm: {} items (the most traded consumables).", v.rhythm_items);
    println!("  Sales by day from the hourly sales: {} complete raid weeks; {} items with shares of their own; the group's shares by day of the raid week: {}.", v.sales_weeks, v.own_shares, shares(&v.group_shares));
    println!("  Sales by day from the daily candles: {} complete raid weeks; {} items with shares of their own; the group's: {}.", v.candle_weeks, v.candle_own_shares, shares(&v.candle_group_shares));
    println!();
    println!("--- Liquidity, with the sales a day measured (7 days) ---");
    print_liquidity_backtest(market, &v.liquidity);
    match &v.liquidity_hourly {
        Some(l) => {
            println!("--- Liquidity, the replays selling what the house sold each hour (sales a day: the first half's) ---");
            print_liquidity_backtest(market, l);
        }
        None => println!("Liquidity with the hours' sales: fewer than 72 hours measured."),
    }
    if let Some(t) = &v.sales_odds {
        println!("--- The chance of selling from the hourly sales, on held-out days (the app's daily test) ---");
        print_sales_odds(market, t);
    }
    if !v.sales_by_hour.is_empty() {
        println!(
            "Sales by hour of the day (UTC, a factor of the mean): {}; correlation with the rhythm the app assumes: {}.",
            v.sales_by_hour.iter().map(|x| format!("{x:.2}")).collect::<Vec<_>>().join(" "),
            num(v.rhythm_correlation)
        );
    }
    let c = &v.comparison;
    println!();
    println!("--- Sales a day: measured here against the region's estimate sized to the house ---");
    println!(
        "{} items listed; {} with sales measured over 24 hours (all of them get \"measured here\" instead of the estimate); {} of them also estimated by the price feed, {} with no estimate there; {} measured 0 where the estimate says they sell. House factor applied to the estimate: {}.",
        c.listed,
        c.measured,
        c.with_estimate,
        c.without_estimate,
        c.measured_zero,
        num(c.house_factor)
    );
    println!(
        "Measured / estimate on {} items with both above zero: quartiles {} / {} / {}; within a factor of 2: {}; estimate higher: {}; units measured over units estimated: {}.",
        c.both,
        num(c.ratio_p25),
        num(c.ratio_median),
        num(c.ratio_p75),
        pct(c.within_two),
        pct(c.estimate_higher),
        num(c.units_ratio)
    );
    println!("Every item with an estimate, measured 0 included: units measured over units estimated {}; confirmed units only over units estimated {}.", num(c.units_ratio_all), num(c.sure_ratio_all));
    println!("The sample's items measured over 7 days / estimate: {} items, median {}, within a factor of 2: {}.", c.sample_both, num(c.sample_ratio_median), pct(c.sample_within_two));
}

/// `capital track`.
fn print_calibration(r: &capital_engine::calibrate::CalibrationReport) {
    use capital_core::calibration::{rel_name, tier_name, ANY, CLASS_FLOOR, CLASS_FLOOR_CASES, MIN_PICKS, PICK_COVER, PRICE_COVER};
    println!("Tables of the ranges at {}: {} days of history{}.", r.market, r.days, match (r.first_day, r.last_day) {
        (Some(a), Some(b)) => format!(", {} to {}", show_day(a), show_day(b)),
        _ => String::new(),
    });
    if r.days < capital_engine::calibrate::MIN_DAYS {
        println!("Too few days: {} needed. Nothing kept; the pages say \"first estimate\".", capital_engine::calibrate::MIN_DAYS);
        return;
    }
    let pct = |x: f64| format!("{:.1}%", x * 100.0);
    let ci = |c: (f64, f64)| format!("[{:.1}, {:.1}]", c.0 * 100.0, c.1 * 100.0);
    let p = &r.price;
    println!();
    println!("Price bands (P10-P90 of ln(price h days later / expected sale), by horizon x tier of sales x where today's price stands from the usual one).");
    println!("Fitted on the first half of the decision days, scored on the second; 95 % intervals resample the test days. Gate: {:.0} to {:.0} % overall and on the dear rows (today >= 1.25x usual).", PRICE_COVER.0 * 100.0, PRICE_COVER.1 * 100.0);
    for t in &p.test {
        println!(
            "  {} day{}: {:>7} cases, inside {} {}, below P10 {} | dear {:>6} cases, inside {} {}, below {} | width x{:.2}, dear x{:.2}{}",
            t.h,
            if t.h == 1 { " " } else { "s" },
            t.cases,
            pct(t.coverage),
            ci(t.ci),
            pct(t.below),
            t.dear_cases,
            pct(t.dear_coverage),
            ci(t.dear_ci),
            pct(t.dear_below),
            t.width,
            t.dear_width,
            match t.h {
                capital_core::calibration::WEEK_HORIZON => " (a week ahead: its own gate)",
                capital_core::calibration::TWO_WEEK_HORIZON => " (two weeks ahead: its own gate, on its own longer history)",
                _ => "",
            }
        );
    }
    let weak: Vec<_> = p.class_test.iter().filter(|(_, n, _)| *n > CLASS_FLOOR_CASES).take(4).collect();
    for (k, n, c) in &weak {
        let flag = if *c < CLASS_FLOOR { "  -> cannot be estimated" } else { "" };
        println!("  weakest classes with over {CLASS_FLOOR_CASES} cases: {} day(s), {}, {}: {} of {n}{flag}", k.h, if k.tier == ANY { "any tier" } else { tier_name(k.tier) }, rel_name(k.rel), pct(*c));
    }
    let failed = p.class_test.iter().filter(|(_, n, c)| *n > CLASS_FLOOR_CASES && *c < CLASS_FLOOR).count();
    println!("  Classes under {:.0} % with over {CLASS_FLOOR_CASES} cases: {failed} (\"cannot be estimated\"). Share of an error common to a day: {:.1} %.", CLASS_FLOOR * 100.0, p.rho * 100.0);
    println!("  Price bands at 1 and 3 days: {}.", if p.ships { "pass: ranges shown" } else { "do not pass: no range (\"first estimate\")" });
    for (h, label) in [(capital_core::calibration::WEEK_HORIZON, "a week ahead"), (capital_core::calibration::TWO_WEEK_HORIZON, "two weeks ahead")] {
        println!(
            "  Price band {label} (its own gate, the same test; only the stock for the reset uses it): {}.",
            match (p.ahead_state(h), p.test_at(h)) {
                ("passed", _) => "passes: the stock for the reset shows its ranges".to_string(),
                ("failed", _) => "does not pass its coverage test: the stock for the reset has no range where it needs it".to_string(),
                (_, Some(t)) => format!("not measured: {} cases tested, {} needed; the stock for the reset has no range where it needs it", t.cases, capital_core::calibration::MIN_TABLE),
                _ => "not measured: the stock for the reset has no range where it needs it".to_string(),
            }
        );
    }
    if r.two_weeks_days > 0 {
        println!(
            "  (Two weeks ahead measured on {} days of history, its own halves: under {} days its first half has no decision day whose two weeks end before the second half starts.)",
            r.two_weeks_days,
            capital_engine::calibrate::TWO_WEEK_MIN_DAYS
        );
    }
    println!();
    println!("Profit bands of the crafts (ln(price fetched the day after / price counted) of the plan's own picks, rule in use, 300 g and 5 000 g a day).");
    println!("Each day's picks get the bands of the picks before (4 days and 60 picks at least). Gate: {:.0} to {:.0} % inside on {MIN_PICKS} picks or more.", PICK_COVER.0 * 100.0, PICK_COVER.1 * 100.0);
    for b in [&r.picks_market, &r.picks_asked] {
        let t = &b.test;
        println!(
            "  {:<6}: {:>5} picks tested, inside {} {}, below {}, above {} | whole plans {} of {} inside ({} below) | P10 x{:.2} P50 x{:.2} P90 x{:.2} on {} picks, common share {:.1} % -> {}",
            if b.asked { "asked" } else { "market" },
            t.tested,
            pct(t.coverage()),
            ci(t.ci),
            t.below,
            t.above,
            t.plan_inside,
            t.plan_days,
            t.plan_below,
            b.pooled.p10.exp(),
            b.pooled.p50.exp(),
            b.pooled.p90.exp(),
            b.cases,
            b.rho * 100.0,
            if t.passes() { "passes" } else { "does not pass" }
        );
    }
    println!("  Profit bands shipped: {}.", r.picks_reading.as_deref().map(|x| format!("the {x} reading")).unwrap_or_else(|| "none (\"first estimate\")".into()));
    println!();
    println!("How long margins last (profit of a recipe h days later over today's, recipes that paid):");
    for (h, q, n) in &r.persistence.at {
        println!("  {h:>2} days: {n:>6} cases, P10 {:+.2} P50 {:+.2} P90 {:+.2}", q.p10, q.p50, q.p90);
    }
    println!("  Recipes to buy: {}.", if r.persistence.ready() { "\"pays for itself within 30 days N times in 10\"" } else { "too few cases: no odds" });
    println!();
    {
        use capital_core::backtest::{PULL_DAYS, PULL_MIN_DAYS, PULL_MIN_ITEMS};
        println!(
            "The 7-day forecast's pull back toward the week, checked on the last {PULL_DAYS} complete days by groups of items by copper traded a day (error at 1, 3 and 7 days pooled, over that of \"the price stays\", with its 95 % interval resampling items and days, from {PULL_MIN_ITEMS} items over {PULL_MIN_DAYS} days; the price stays from a check whose whole interval is above 1 to one whose whole interval is below 1):"
        );
    }
    for g in &r.pull.groups {
        println!(
            "  {:<8} {:>6} cells, {:>5} items, {} days  pull / stays {} {}  -> {}{}",
            g.group,
            g.cells,
            g.items,
            g.days,
            g.ratio().map(|x| format!("{x:.3}")).unwrap_or_else(|| "—".into()),
            g.ci.map(|(lo, hi)| format!("[{lo:.3}-{hi:.3}]")).unwrap_or_else(|| "[no interval]".into()),
            if g.stays { "the price stays" } else { "drawn back toward the week" },
            match (g.kept, g.ci) {
                (false, _) => "",
                (true, Some(_)) => " (kept: no clear difference)",
                (true, None) => " (kept: too few items or days)",
            }
        );
    }
}

/// `capital backtest --source tk --supply`.
fn print_supply(market: &MarketKey, r: &capital_core::backtest::supply::SupplyReport) {
    let g = |c: f64| c / 10_000.0;
    println!();
    println!(
        "Supply test of the plan of the crafts at {}: {} days of decisions{}; {} products sold hour by hour in the sample, {} recipes priced on some day.",
        market.id(),
        r.decision_days,
        match (r.first_day, r.last_day) {
            (Some(a), Some(b)) => format!(", {} to {}", show_day(a), show_day(b)),
            _ => String::new(),
        },
        r.products,
        r.recipes
    );
    if r.decision_days == 0 {
        println!("Nothing to score: the sample needs a week of hours before a decision and three days after it.");
        return;
    }
    println!("Each plan made at the end of its day, each batch put on sale at the next hour and sold through the hours that followed (three 24-hour listings, then a merchant).");
    println!("Gold-days: copper of materials times the days until each unit sold (three days for what never did). Per gold-day: realised gold over gold-days tied up.");
    for (budget, results) in &r.results {
        println!();
        println!("Budget {}g a day:", budget / 10_000);
        println!("{:<52} | {:>7} {:>5} | {:>9} {:>9} {:>9} | {:>10} {:>8} | {:>8} {:>8} {:>8} {:>8} | {:>9}", "variant", "batches", "loss", "expected", "realised", "spent", "gold-days", "per g-d", "units", "unsold", "expired", "in a day", "deposits");
        for x in results {
            println!(
                "{:<52} | {:>7} {:>4.0}% | {:>8.2}g {:>8.2}g {:>8.2}g | {:>9.1}g {:>8.4} | {:>8.0} {:>8.1} {:>8.1} {:>7.0}% | {:>8.2}g",
                x.name,
                x.batches,
                if x.batches > 0 { x.losses as f64 * 100.0 / x.batches as f64 } else { 0.0 },
                g(x.expected as f64),
                g(x.realised),
                g(x.spent as f64),
                g(x.gold_days),
                x.per_gold_day().unwrap_or(0.0),
                x.units,
                x.unsold,
                x.expired,
                if x.units > 0.0 { x.units_within_day * 100.0 / x.units } else { 0.0 },
                g(x.deposits)
            );
        }
    }
    println!();
    println!("Each variant against the first, the same days (95 % intervals resample the days):");
    print_supply_comparisons(r);
    println!();
    println!("The purse carried from day to day: each day's plan made with the gold of that moment (its reserve kept), the units still on sale counted as yours; the materials paid at once, the gold of each sale back as it is made; after the last plan, its listings run out. Intervals (95 %) resample the purse's days: the first variant's profit, and each other's difference paired day by day.");
    for (start, row) in &r.rolling {
        println!();
        println!("Starting with {}g:", start / 10_000);
        println!("{:<52} | {:>7} | {:>10} {:>10} {:>10} | {:>10} {:>8} | {:>8} {:>8} {:>8} | {:>9}", "variant", "batches", "end", "profit", "spent", "gold-days", "per g-d", "units", "unsold", "expired", "deposits");
        for x in row {
            println!(
                "{:<52} | {:>7} | {:>9.2}g {:>+9.2}g {:>9.2}g | {:>9.1}g {:>8.4} | {:>8.0} {:>8.1} {:>8.1} | {:>8.2}g",
                x.name,
                x.batches,
                g(x.end),
                g(x.profit()),
                g(x.spent),
                g(x.gold_days),
                x.per_gold_day().unwrap_or(0.0),
                x.units,
                x.unsold,
                x.expired,
                g(x.deposits)
            );
        }
    }
    print_rolling_comparisons(r);
}

fn print_rolling_comparisons(r: &capital_core::backtest::supply::SupplyReport) {
    let g = |c: f64| c / 10_000.0;
    println!();
    println!("Each purse against the first's:");
    for (label, c) in &r.rolling_comparisons {
        println!(
            "  {:>5}g  {:<90}  first {:>+9.2}g [{:>+9.2}, {:>+9.2}]  this {:>+9.2}g  difference {:>+9.2}g [{:>+9.2}, {:>+9.2}]  {}",
            c.start / 10_000,
            label,
            g(c.a_profit),
            g(c.a_ci.0),
            g(c.a_ci.1),
            g(c.b_profit),
            g(c.diff),
            g(c.diff_ci.0),
            g(c.diff_ci.1),
            if c.within() { "within the first's interval" } else { "below the first's interval" }
        );
    }
}

fn print_supply_comparisons(r: &capital_core::backtest::supply::SupplyReport) {
    let g = |c: f64| c / 10_000.0;
    for (label, c) in &r.comparisons {
        println!(
            "  {}g  {:<90}  realised a day {:>+8.2}g [{:>+8.2}, {:>+8.2}]  per gold-day {:>+8.4} [{:>+8.4}, {:>+8.4}]  {}",
            c.budget / 10_000,
            label,
            g(c.diff_per_day),
            g(c.diff_ci.0),
            g(c.diff_ci.1),
            c.per_gold_day_diff,
            c.per_gold_day_ci.0,
            c.per_gold_day_ci.1,
            if c.per_gold_day_holds() { "at least as good per gold-day" } else { "worse per gold-day" }
        );
    }
}

fn print_allocation(market: &MarketKey, r: &capital_core::backtest::decisions::AllocationReport) {
    use capital_core::backtest::decisions::TOLERANCE;
    let g = |c: f64| c / 10_000.0;
    println!("Allocation test of the plan of the crafts at {}: {} days of decisions{}; the profit bands (fitted on the rule in use's picks before each day) were there on {} of them.", market.id(), r.decision_days, match (r.first_day, r.last_day) {
        (Some(a), Some(b)) => format!(", {} to {}", show_day(a), show_day(b)),
        _ => String::new(),
    }, r.days_with_bands);
    if r.decision_days == 0 {
        println!("Nothing to score.");
        return;
    }
    println!("Realised on paper in two readings (market: the market value of the day after; asked: never above the price asked). Every unit counts as sold: these readings cannot punish a unit that would not sell.");
    println!();
    println!("{:<70} {:<6} {:<7} | {:>8} {:>5} {:>5} | {:>8} {:>5} {:>5} | {:>8} {:<18} {:>6} | {:>7} {:>7} | {:>8} {:<18}", "B vs A", "budget", "reading", "A real", "loss", "n", "B real", "loss", "n", "B - A", "95 %", "better", "A worst", "B worst", "on A's", "worst days 95 %");
    for (label, c) in &r.comparisons {
        println!(
            "{:<70} {:<6} {:<7} | {:>8.1} {:>4.0}% {:>5} | {:>8.1} {:>4.0}% {:>5} | {:>+8.1} [{:>+7.1}, {:>+7.1}] {:>3}/{:<3}| {:>+7.1} {:>+7.1} | {:>+8.1} [{:>+7.1}, {:>+7.1}]  lower {}  gate {}  {}",
            label,
            format!("{}g", c.budget / 10_000),
            c.reading.label(),
            g(c.a.per_day_mean()),
            c.a.loss_share() * 100.0,
            c.a.actions,
            g(c.b.per_day_mean()),
            c.b.loss_share() * 100.0,
            c.b.actions,
            g(c.diff_per_day),
            g(c.diff_ci.0),
            g(c.diff_ci.1),
            c.better_days,
            c.days,
            g(c.a.worst_fifth()),
            g(c.b.worst_fifth()),
            g(c.worst_days_diff),
            g(c.worst_days_ci.0),
            g(c.worst_days_ci.1),
            c.lower_share().map(|x| format!("{:+.1}%", x * 100.0)).unwrap_or_else(|| "—".into()),
            if c.passes() { "passes" } else { "fails" },
            if !label.contains("prudent vs") {
                ""
            } else if c.prudent_passes() {
                "loses less"
            } else {
                "does not lose less"
            },
        );
    }
    println!();
    println!("A new rule passes when the lower end of the interval of B - A is above -{:.0} % of A's realised gold, in both readings, and it loses on no larger share of its batches. The prudent profile passes when its worst fifth of days is better than the bold one's and it does better on the bold plan's worst days.", TOLERANCE * 100.0);
}

fn print_today(p: &capital_engine::TodayPlan) {
    let gold = |c: i64| format_money(c);
    let o = &p.outcome;
    // Never a band before the tables have their cases.
    match o.p50 {
        Some(_) => println!("{} · {}{}", p.headline, p.evidence_text, o.loss_tenths().map(|n| format!(" · loses {n} times in 10")).unwrap_or_default()),
        None => println!("{} · {}", p.headline, p.evidence_text),
    }
    if let Some(h) = p.per_hour {
        println!("  about {}g an hour of play", capital_core::outcome::whole_gold(h));
    } else {
        println!("  {}", p.counts_text);
    }
    if let Some(c) = &p.concentration {
        println!("  {c}");
    }
    println!("  gold used {} of {}{}", gold(p.gold), gold(p.cash), if p.shadow_gold > 0.0 { format!(" · 100 g more would be worth about {} today", gold((p.shadow_gold * 1_000_000.0).round() as i64)) } else { String::new() });
    for l in &p.lines {
        let band = match (l.outcome.p10, l.outcome.p50, l.outcome.p90) {
            (Some(lo), Some(mid), Some(hi)) => format!("{} ({} to {})", gold(mid), gold(lo), gold(hi)),
            _ => format!("{} ({})", gold(l.outcome.mean), l.outcome.evidence.as_str().replace('_', " ")),
        };
        println!("  {:<6} {:>4}x {:<36} {:<30} {}", l.kind, l.quantity, l.name, band, l.why);
        println!("         {} · reliability {}: {}", l.advice, l.reliability, l.reliability_text);
    }
    for l in &p.left_out {
        println!("  left out: {} — {}", l.name, l.why);
    }
    let d = &p.data;
    println!("  data: {} ({}) · {} · prices {} · sales measured {} of 7 days", d.word, d.reasons.join("; "), d.market, d.age_text, d.days_observed);
    for s in &d.sources {
        println!("    {s}");
    }
}

fn print_reset_stock(s: &capital_engine::ResetStock) {
    let gold = |c: i64| format_money(c);
    let o = &s.outcome;
    let odds = |n: u8| match n {
        0 => "less than once in 10".to_string(),
        1 => "1 time in 10".to_string(),
        10.. => "more than 9 times in 10".to_string(),
        n => format!("{n} times in 10"),
    };
    println!("{} · {}{}", s.headline, s.evidence_text, o.loss_tenths().filter(|_| o.p50.is_some()).map(|n| format!(" · loses {}", odds(n))).unwrap_or_default());
    println!("  {}", s.not_added);
    println!("  price band ahead (the one that decides): {} days, {}", s.band_days, s.week_band.replace('_', " "));
    println!("  the raid week: {}", s.days.iter().map(|d| format!("day {} {} {}", d.day, d.weekday, show_day(d.starts_at))).collect::<Vec<_>>().join(", "));
    println!("  materials {} of {} to spend (today's plan spends {} on its other lines)", gold(s.gold), gold(s.cash), gold(s.today_gold));
    for l in &s.lines {
        let band = match (l.outcome.p10, l.outcome.p50, l.outcome.p90) {
            (Some(lo), Some(mid), Some(hi)) => format!("{} ({} to {})", gold(mid), gold(lo), gold(hi)),
            _ => format!("{} ({})", gold(l.outcome.mean), l.outcome.evidence.as_str().replace('_', " ")),
        };
        println!(
            "  {:<5} {:<34} target {:>4} · held {:>4} (on auction {}) · make {:>4} (in today's plan {}, left {}) · {} lots of {} · {} h · {}",
            l.kind,
            l.name,
            l.target,
            l.held,
            l.listed,
            l.to_make,
            l.in_today,
            l.left,
            l.lots,
            l.lot_size,
            l.duration.map(|h| h.to_string()).unwrap_or_else(|| "-".into()),
            band
        );
        println!("        {}", l.why);
        println!(
            "        sells about {:.1} days from now: {}-day band{}",
            l.sale_days,
            l.band_days,
            l.day_sales_share.map(|x| format!(" · the day picked takes {:.1} % of the week's sales (average 14.3 %)", x * 100.0)).unwrap_or_default()
        );
        let price = |p: Option<i64>| p.map(gold).unwrap_or_else(|| "-".into());
        println!("        expected {} · before the run-up {} · {}", price(l.expected_price), price(l.base_price), if l.risk_text.is_empty() { "no raid run-up yet" } else { l.risk_text.as_str() });
    }
    if !s.risk_text.is_empty() {
        println!("Fall-back risk: {}", s.risk_text);
    }
    if let Some(c) = &s.context {
        println!("Since the raids opened: {c}");
    }
    let r = &s.rhythm;
    let pct = |v: Option<f64>| v.map(|x| format!("{x:+.2} %")).unwrap_or_else(|| "-".into());
    println!(
        "Weekly rhythm gate: {} · {} item-weeks over {} weeks tested, all after the raids opened (needs {} over {}) · mean gain {} (needs +{:.0} %), 80 % lower bound {} (needs above 0, bootstrap by whole weeks) · {} complete weeks of {} items, {} after the raids opened · shrink toward the group: k = {} weeks (a convention){}",
        r.state,
        r.cases,
        r.tested_weeks,
        r.min_cases,
        r.min_weeks,
        pct(r.gain_pct),
        r.min_gain_pct,
        pct(r.low_pct),
        r.weeks_used,
        r.items,
        r.after_raid,
        r.shrink_weeks,
        r.measured_at.map(|t| format!(" · measured {}", show_day(t))).unwrap_or_default()
    );
    println!("  {}", r.text);
}

fn print_track(r: &capital_engine::TrackRecord) {
    println!("Your record since {} (30 days): {} auctions posted, {} ended, {} still on sale.", show_day(r.from - r.from.rem_euclid(86_400)), r.auctions, r.closed, r.open);
    if r.level == "few" {
        println!("Still few results: {} ended. The record speaks from 10, says what is normal from 30.", r.closed);
    }
    for d in &r.by_duration {
        if d.posted > 0 {
            println!(
                "  {:>2} h: {} posted, {} sold, {} sold in part, {} expired, {} cancelled, {} on sale; deposits lost {}.",
                d.hours,
                d.posted,
                d.sold,
                d.partly,
                d.expired,
                d.cancelled,
                d.open,
                format_money(d.deposits_lost)
            );
        }
    }
    println!("Deposits lost in all: {}.", format_money(r.deposits_lost));
    println!("Advice given: {} ({} closed, {} still open: not counted).", r.advice, r.advice_closed, r.advice_open);
    if r.said_within_day > 0 {
        if r.level == "sentences" {
            println!(
                "When the app said \"sells within the day\", it did {} times out of {} ({} to {} is normal).",
                r.came_true, r.said_within_day, r.normal_low, r.normal_high
            );
        } else {
            println!("\"Sells within the day\": {} of {} lots did.", r.came_true, r.said_within_day);
        }
    }
    if let (Some(p), true) = (r.price_realised, r.price_cases >= 10) {
        println!("You were paid, at the median, {:.0} % of the price advised ({} sales).", p * 100.0, r.price_cases);
    }
    if let (Some(b), true) = (r.sell_brier, r.sell_cases >= 50) {
        println!(
            "Chance of selling out the app gave: Brier {b:.3} over {} lots (reliability {:.3}, resolution {:.3}, uncertainty {:.3}).",
            r.sell_cases,
            r.sell_reliability.unwrap_or(0.0),
            r.sell_resolution.unwrap_or(0.0),
            r.sell_uncertainty.unwrap_or(0.0)
        );
        for c in r.sell_table.iter().filter(|c| c.cases > 0) {
            println!("    said {:.1} to {:.1}: {} lots, said {:.2}, came {:.2}", c.low, c.high, c.cases, c.said, c.came);
        }
    }
    if r.batches > 0 {
        println!(
            "Closed batches with a range: {} ({} inside, {} below, {} above; {} to {} is normal{}).",
            r.batches,
            r.batches_inside,
            r.batches_below,
            r.batches_above,
            r.batches_normal_low,
            r.batches_normal_high,
            if r.narrow_alarm { "; the ranges are too narrow" } else { "" }
        );
    }
    if let (Some(x), Some(lo), Some(hi)) = (r.profit_ratio, r.profit_low, r.profit_high) {
        println!("Profit realised over expected: {:.2} (90 % {:.2} to {:.2}) over {} batches.", x, lo, hi, r.profit_cases);
    }
    println!("\nIn the app:");
    for s in &r.sentences {
        println!("  {s}");
    }
    if let Some(o) = &r.open_text {
        println!("  {o}");
    }
    println!("  Today: {}", r.today_line);
    println!("\nTuning on your results:");
    for l in &r.tuning {
        println!("  {} [{}; {} cases, from {}; scored {}: starting {:.4}, tuned {:.4}]", l.text, l.state, l.cases, l.from, l.scored, l.prior_score, l.tuned_score);
    }
    if let Some(p) = &r.paper {
        println!("\nOn paper ({} to {}, {} a day):", p.first_day.map(show_day).unwrap_or_default(), p.last_day.map(show_day).unwrap_or_default(), format_money(p.budget));
        for l in &p.lines {
            println!("  {:<20} the app's plan made more on {} days of {}; app minus naive {} a day ({} to {})", l.reading, l.app_better, l.days, format_money(l.diff.round() as i64), format_money(l.diff_low.round() as i64), format_money(l.diff_high.round() as i64));
        }
    }
}

fn print_goal(g: &capital_engine::terminal::GoldGoal) {
    println!("Goal: {} by {} ({} now, {} left, {:.1} days).", format_money(g.goal), show_day(g.deadline), format_money(g.current), format_money(g.remaining), g.days_left);
    if !g.headline.is_empty() {
        println!("{}.", g.headline);
    }
    for line in [&g.sentence, &g.need_text].into_iter().chain(g.lever_text.iter()) {
        if !line.is_empty() {
            println!("{line}");
        }
    }
    if let (Some(a), Some(b)) = (g.eta_p10, g.eta_p50) {
        let late = g.eta_p90.map(show_day).unwrap_or_else(|| "later".into());
        println!("Arrival: {} to {late}, most likely {}.", show_day(a), show_day(b));
    }
    for n in &g.notes {
        println!("  {n}");
    }
    if let Some(p) = g.pace_per_day {
        println!("Pace of the last {:.0} days (median day): {} a day.", g.pace_days, format_money(p));
    }
    println!("Record: {} days, {} played.", g.history_days, g.played_days);
}

fn print_goal_gate(r: &capital_core::goal::sim::GateReport) {
    use capital_core::goal::sim::{Method, BRIER_MAX, CLASS_GAP, CLASS_MIN, ROBUST};
    let spec = r.spec.unwrap_or_default();
    println!(
        "Gold goal odds on {} simulated players ({} paths each, two weeks of history, goals 7 to 21 days ahead, decay {:+.3} a day): {:.0} % reached their goal; {} made a big purchase in the last two weeks, {} will make one before the deadline.",
        r.players, spec.paths, spec.decay, r.reached * 100.0, r.big_past, r.big_ahead
    );
    for (group, scores) in &r.groups {
        println!("\n== {group}");
        for m in scores {
            println!("  {:<30} {:>5} cases  Brier {:.4} (the group's own rate said to all: {:.4})  largest gap of a class with {CLASS_MIN}+ cases: {:.3}", m.method, m.cases, m.brier, m.base, m.max_gap);
            let row = |rows: &[capital_core::goal::sim::ClassRow]| rows.iter().filter(|c| c.cases > 0).map(|c| format!("{} n={} said {:.2} came {:.2}", c.label, c.cases, c.said, c.came)).collect::<Vec<_>>().join(" | ");
            println!("      by word:  {}", row(&m.words));
            println!("      by tenth: {}", row(&m.tenths));
        }
    }
    println!();
    for m in Method::ALL {
        println!("{}: {}", m.label(), if r.passes(m) { "passes" } else { "does not pass" });
    }
    println!("The gate: Brier {BRIER_MAX} or less and every class (word or tenth) with {CLASS_MIN}+ cases within {:.0} points, on the players with no big purchase ahead; a big purchase in the past moving the score by {ROBUST} at most.", CLASS_GAP * 100.0);
}

fn print_tuning_gate(r: &capital_core::calibration::own::sim::TuningGate) {
    println!("Tuning on the player's own results, simulated ({} players a scenario; scored on each result before it entered the fit).", r.players);
    for s in &r.scenarios {
        println!("\n== {} ({})", s.name, s.param);
        println!(
            "  results after the first {}: {}; mean loss, starting estimate {:.4}, with the ladder (tuning when the guard lets it) {:.4}; difference {:+.4} (95 % {:+.4} to {:+.4}) ",
            s.after, s.cases, s.prior, s.ladder, s.ladder - s.prior, s.diff_low, s.diff_high
        );
        println!("  players whose tuning was in use at the end: {:.0} %; sent back to the starting estimate by the guard at least once: {:.0} %", s.in_use_share * 100.0, s.reverted_share * 100.0);
        if let Some(c) = s.coverage {
            println!("  share inside the band used: {:.1} % (starting band {:.1} %)", c * 100.0, s.prior_coverage.unwrap_or(0.0) * 100.0);
        }
        println!("  {}", s.verdict);
    }
}

fn print_bands(r: &capital_core::backtest::bands::BandsCheck, hourly: bool) {
    let unit = if hourly { "h" } else { "d" };
    let pct = |x: f64| format!("{:.1}%", x * 100.0);
    let day = |origin: i64| show_day(origin * r.step);
    println!("The forecast's bands, fitted on the forecasts whose prices all came before {} and checked on those made from then on:", day(r.split));
    println!("  h   fit cells  held out | widths in use 80/95 | fitted 80/95 | held out: inside 80 % before -> after | inside 95 % before -> after | 80 % score before -> after");
    for row in &r.rows {
        println!(
            "  {:>2}{unit} {:>9} {:>9} | {:>5.2} {:>5.2}        | {:>5.2} {:>5.2}  | {:>6} -> {:>6}                     | {:>6} -> {:>6}            | {:.3} -> {:.3}",
            row.h,
            row.fit_cells,
            row.test_cells,
            row.old80,
            row.old95,
            row.fit80,
            row.fit95,
            pct(row.before80),
            pct(row.after80),
            pct(row.before95),
            pct(row.after95),
            row.score_before,
            row.score_after
        );
        for h in &row.houses {
            println!("        {:<12} {:>6} held out: 80 % {} -> {}, 95 % {} -> {}", h.house, h.cells, pct(h.before80), pct(h.after80), pct(h.before95), pct(h.after95));
        }
    }
    let table: Vec<String> = r.table().iter().map(|(h, a, b)| format!("({h:.1}, {a:.2}, {b:.2})")).collect();
    println!("Fitted table: [{}]", table.join(", "));
}

fn print_personal_gate(r: &capital_core::learn::sim::PersonalGate, rule: capital_core::learn::sim::Rule) {
    use capital_core::learn::sim::Rule;
    let words = match rule {
        Rule::GuardedMoved => "where it moved the market's figure, while its guard says it beat the tuning (the rule in use)",
        Rule::Guarded => "while its guard says it beat the tuning",
        Rule::Used => "wherever it exists (three results or more)",
        Rule::Moved => "where it moved the market's figure",
        Rule::Idle => "where the tuning is not in use",
    };
    println!("\nPersonal rates in place of the tuning {words}, simulated ({} players a scenario; scored on each result before it entered either fit):", r.players);
    for s in &r.scenarios {
        println!(
            "  {:<34} {:>6} results; mean loss, starting estimate {:.5}, tuning {:.5}, personal in its place {:.5}; difference {:+.5} (95 % {:+.5} to {:+.5}); personal used on {:.0} % (the item's own {:.0} %); {}",
            s.name,
            s.cases,
            s.prior,
            s.ladder,
            s.personal,
            s.personal - s.ladder,
            s.diff_low,
            s.diff_high,
            s.personal_share * 100.0,
            s.item_share * 100.0,
            if s.passes { "passes" } else { "does not pass" }
        );
    }
    println!("  {}", if r.passes() { "passes in every scenario" } else { "does not pass in every scenario" });
}

fn print_paper(market: &MarketKey, r: &capital_core::backtest::decisions::PaperReport) {
    use capital_core::backtest::decisions::PaperReading;
    println!(
        "The app's plan against a naive one on paper at {}: {} days, {} a day (the same gold for both, less the plan's reserve).",
        market.id(),
        r.days.len(),
        format_money(r.budget)
    );
    let batches = |f: fn(&capital_core::backtest::decisions::PaperDay) -> usize| r.days.iter().map(f).sum::<usize>() as f64 / r.days.len().max(1) as f64;
    println!("Batches a day: app {:.1}, naive {:.1}.", batches(|d| d.app_batches), batches(|d| d.naive_batches));
    for reading in PaperReading::ALL {
        let s = r.score(reading);
        println!(
            "  {:<28} app {:>8} a day, naive {:>8}; app minus naive {:>8} (95 % {} to {}); the app's plan made more on {} days of {}",
            reading.label(),
            format_money(s.app_mean.round() as i64),
            format_money(s.naive_mean.round() as i64),
            format_money(s.diff.round() as i64),
            format_money(s.ci.0.round() as i64),
            format_money(s.ci.1.round() as i64),
            s.app_better,
            s.days
        );
    }
    println!("Asked prices, not sales: a comparison on paper, never a measure of what the app earned you.");
}

fn mib(bytes: i64) -> String {
    format!("{:.1} MB", bytes as f64 / 1_048_576.0)
}

fn print_lives(s: &capital_engine::LivesState) {
    println!("Auction lives at {} (from the hourly Battle.net scans; never shared).", s.market);
    match s.last_scan {
        Some(at) => println!("Last scan: {} UTC; {}.", show_day(at), if s.tracking { "following the auctions" } else { "not following now (no scan in the last three hours)" }),
        None => println!("No scan of this house yet (they need Battle.net keys)."),
    }
    println!(
        "Kept: {} raw lives (7 days; {} still open), {} rows of curves (30 days), {} days of scans of the {} the first test needs. Database file: {}.",
        s.lives,
        s.open,
        s.curve_rows,
        s.days,
        s.days_needed,
        mib(s.database_bytes)
    );
    println!(
        "Gate a (your auctions in the scans): matched by {}; ids agreed on {} of your auctions, against on {} ({} must agree, none against).",
        s.matching, s.id_matches, s.id_contradictions, s.id_needed
    );
    println!("Gate b (chances from real auctions): {}.", s.state);
    for h in &s.horizons {
        println!(
            "  {:>2} h: {:<8} {:>6} held-out auctions over {} days; Brier, real auctions {:.4}, reconstruction from the lowest price {:.4}; difference {:+.4}, upper end of its 95 % interval {:+.4}{}",
            h.hours,
            h.state(),
            h.cases,
            h.days,
            h.curves_used(),
            h.recon,
            h.diff,
            h.diff_high,
            if h.quarters { " (by quarter of the day)" } else { "" }
        );
    }
    println!("Hours of sale measured on the house: {}.", if s.sale_hours { "used" } else { "not used" });
    if s.own_gone_early > 0 {
        println!("Your auctions gone early with an end recorded: {}, of which you cancelled {}.", s.own_gone_early, s.own_cancelled);
    }
    for line in &s.sentences {
        println!("  · {line}");
    }
}

fn print_lives_sim(reports: &[capital_engine::lives_sim::LivesSimReport]) {
    println!("The lives of the auctions on simulated houses whose truth is known, through the app's whole pipeline. A simulation: it proves the pipeline, not the real market.");
    for r in reports {
        let c = &r.check;
        println!(
            "\n{} house (seed {}): {} items, {} days, {} scans, {:.0} listings a scan, {:.0} new auctions an hour; {} auctions posted in the days checked, {} never seen by a scan ({:.0} %).",
            r.spec.name,
            r.spec.seed,
            r.spec.items,
            r.spec.days,
            r.scans,
            r.listed,
            r.new_per_hour,
            c.posted,
            c.never_seen,
            c.never_seen as f64 * 100.0 / c.posted.max(1) as f64
        );
        println!(
            "  Lives read: {}; gone early {} (bought or cancelled: {}, of which cancelled {}); withdrawn {} (really cancelled {}); gone late {} (really expired {}); cut {}.",
            c.lives, c.gone_early, c.early_right, c.early_cancelled, c.withdrawn, c.withdrawn_right, c.gone_late, c.late_expired, c.cut
        );
        for x in &r.recovery {
            println!(
                "  {:>2} h: {} cells with {}+ lives ({} lives): gone early {:.3} against bought {:.3} on average; gap {:+.3} on average (tolerance {:.2}), largest {:.3}, {} cells over {:.2}: {}",
                x.hours,
                x.cells,
                capital_engine::lives_sim::CHECK_MIN_CASES,
                x.cases,
                x.mean_gone,
                x.mean_bought,
                x.mean_gap,
                capital_engine::lives_sim::RECOVERY_TOLERANCE,
                x.max_gap,
                x.cells_over,
                capital_engine::lives_sim::CELL_TOLERANCE,
                if x.passes { "holds" } else if x.cells == 0 { "no cell to check" } else { "does not hold" }
            );
        }
        for b in &r.brier {
            println!(
                "  {:>2} h held out: {} auctions; Brier on \"gone early\" real auctions {:.4}, reconstruction {:.4}, difference {:+.4} (95 % {:+.4} to {:+.4}); on \"bought\" (the truth, unseen by the app) {:.4} against {:.4}, {:+.4} ({:+.4} to {:+.4})",
                b.hours, b.cases, b.curves, b.recon, b.diff, b.diff_low, b.diff_high, b.curves_bought, b.recon_bought, b.diff_bought, b.diff_bought_low, b.diff_bought_high
            );
        }
        println!(
            "  The gate in the product: {}; lengths in use: {:?} (by quarter of the day: {:?}); hours of sale measured: {}.",
            r.state,
            r.in_use,
            r.quarters,
            if r.sale_hours { "used" } else { "not used" }
        );
        let o = &r.own;
        println!(
            "  Your auctions: {} posted, {} found in the scans ({} by id); gone early {} (bought {}, cancelled {}); gone late {} (expired {}); the record confirmed {}, corrected {}; matching by {} ({} agreed, {} against).",
            o.posted, o.matched, o.by_id, o.gone_early, o.early_bought, o.early_cancelled, o.gone_late, o.late_expired, o.confirmed, o.corrected, o.matching, o.id_matches, o.id_contradictions
        );
        if let Some(d) = &r.db {
            println!(
                "  Database: {} at the end ({} of it the lives: {} raw lives, {:.0} bytes each, {} rows of curves); {} rows of the last scan; by day: {}.",
                mib(d.bytes),
                mib(d.lives_bytes),
                d.lives,
                d.bytes_per_life,
                d.curve_rows,
                d.last_scan_rows,
                d.bytes_by_day.iter().map(|b| format!("{:.0}", *b as f64 / 1_048_576.0)).collect::<Vec<_>>().join(" ")
            );
        }
        println!("  Expected: {}. {}.", r.expect, r.verdict);
    }
}

fn pct(v: Option<f64>) -> String {
    v.map(|x| format!("{x:+.1}%")).unwrap_or_else(|| "—".into())
}

fn run(cli: Cli) -> Result<(), String> {
    // Needs no database (it runs on a build machine).
    if let Command::MarketData(cmd) = &cli.command {
        return market_data::run(cmd);
    }
    let db = cli.db.clone().unwrap_or_else(default_db);
    let engine = Engine::open(&db).map_err(|e| e.to_string())?;
    let market: MarketKey = match &cli.market {
        Some(m) => m.parse().map_err(|e: capital_core::market::MarketError| e.to_string())?,
        None => engine.active_market().map_err(|e| e.to_string())?,
    };
    let t = now();
    let e = |x: capital_engine::EngineError| x.to_string();
    match cli.command {
        Command::Demo => {
            engine.seed_demo(t).map_err(e)?;
            println!("Demo data written to {} (fictional items, ids ≥ 900001).", db.display());
        }
        Command::Import { path } => {
            let r = if path.is_dir() { engine.import_from_game_folder(&path, t) } else { engine.import_saved_variables_file(&path, t) }.map_err(e)?;
            println!(
                "{} characters updated ({} older skipped), {} new ledger entries, {} map points, {} recipes, {} farming sessions, {} sessions from Yield.",
                r.characters_updated, r.characters_skipped_older, r.ledger_new, r.points, r.recipes, r.farm_sessions, r.yield_sessions
            );
            for w in r.warnings {
                println!("  ! {w}");
            }
        }
        Command::Refresh { force, catalogue } => {
            let creds = credentials();
            let r = engine.refresh_market(&market, creds.as_ref(), t, force).map_err(e)?;
            match r.outcome {
                RefreshOutcome::Updated => println!("{}: {} prices from {} (snapshot {}).", r.market, r.quotes, r.source.attribution(), r.taken_at.unwrap_or(0)),
                RefreshOutcome::NotModified => println!("{}: no newer data.", r.market),
                RefreshOutcome::Throttled { next_allowed_at } => println!("{}: next download allowed in {} min.", r.market, (next_allowed_at - t).max(0) / 60),
            }
            if r.sales_items > 0 {
                println!("Sales inferred for {} items.", r.sales_items);
            }
            // The other houses of the same ruleset, for the comparison.
            let others = engine.refresh_other_houses(&market, t);
            if others > 0 {
                println!("Other houses of {}/{} updated: {others}.", market.region.as_str(), market.ruleset);
            }
            if catalogue {
                println!("Recipes: {}", engine.refresh_recipes(t, force).map_err(e)?);
                // A calendar that cannot be fetched leaves the one in use.
                match engine.refresh_calendar(t, force) {
                    Ok(0) => {}
                    Ok(n) => println!("Calendar: {n} events."),
                    Err(err) => eprintln!("Calendar not updated: {err}"),
                }
                println!("History points: {}", engine.backfill_history(&market, t, force).map_err(e)?);
            }
        }
        Command::Market { query, sort, limit } => {
            let sort = match sort.as_str() {
                "quantity" => MarketSort::Quantity,
                "velocity" => MarketSort::Velocity,
                "change" => MarketSort::Change,
                "name" => MarketSort::Name,
                "price" => MarketSort::Price,
                _ => MarketSort::Turnover,
            };
            let table = engine.market_table(&market, query.as_deref().unwrap_or(""), sort, limit, t).map_err(e)?;
            println!("{} — {} items — {}", table.market, table.total_items, table.attribution);
            println!("{:>7}  {:<34} {:>14} {:>14} {:>8} {:>9} {:>8}", "id", "item", "min", "market", "qty", "sold/day", "24h");
            for r in table.rows {
                println!(
                    "{:>7}  {:<34} {:>14} {:>14} {:>8} {:>9} {:>8}",
                    r.item_id,
                    r.name.chars().take(34).collect::<String>(),
                    format_money(r.min_buyout),
                    format_money(r.market_value),
                    r.quantity,
                    r.sold_per_day.map(|v| format!("{v:.1}")).unwrap_or_else(|| "—".into()),
                    pct(r.change_24h)
                );
            }
        }
        Command::Item { id } => {
            let d = engine.item_detail(&market, id, t).map_err(e)?;
            println!("{} (#{}) — {}", d.item.name, d.item.id, d.market);
            if let Some(q) = &d.quote {
                println!("  min {}  market {}  median {}  qty {}  sold/day {}", format_money(q.min_buyout), format_money(q.market_value), format_money(q.median), q.quantity, q.sold_per_day.map(|v| format!("{v:.1}")).unwrap_or("—".into()));
            }
            if let Some(s) = &d.stats_14d {
                println!(
                    "  14d: median {}  range {}–{}  volatility {}  trend {}/day  z {:.2}",
                    format_money(s.median),
                    format_money(s.min),
                    format_money(s.max),
                    s.volatility.map(|v| format!("{:.1}%", v * 100.0)).unwrap_or("—".into()),
                    pct(s.trend_pct_per_day),
                    s.z_score.unwrap_or(0.0)
                );
            }
            if let Some(h) = d.half_life_hours {
                println!("  mean reversion half-life: {h:.1} h");
            }
            for (label, f) in [("24h", &d.forecast_24h), ("7d", &d.forecast_7d)] {
                if let Some(f) = f {
                    let last = f.points.last().expect("non-empty");
                    println!(
                        "  forecast {label}: {} → {} (80%: {}–{})  {:+.1}%  model {} MASE {}  confidence {:?}",
                        format_money(f.last_price),
                        format_money(last.mean),
                        format_money(last.lo80),
                        format_money(last.hi80),
                        f.expected_change_pct,
                        f.model.label(),
                        f.mase.map(|m| format!("{m:.2}")).unwrap_or("—".into()),
                        f.confidence
                    );
                }
            }
            for c in &d.crafted_by {
                println!("  crafted by {}: cost {}  profit {}", c.name, format_money(c.cost), format_money(c.profit));
            }
        }
        Command::Crafting { limit } => {
            let v = engine.crafting(&market, None).map_err(e)?;
            println!("{} — {}", v.market, v.character_name.unwrap_or_else(|| "no character imported".into()));
            for c in v.evaluations.iter().filter(|c| c.complete).take(limit) {
                println!(
                    "{} {:<36} cost {:>14} profit {:>14} margin {:>6.1}%  per day {}",
                    if c.known { "✓" } else { " " },
                    c.name.chars().take(36).collect::<String>(),
                    format_money(c.cost),
                    format_money(c.profit),
                    c.margin * 100.0,
                    c.daily_potential.map(format_money).unwrap_or("—".into())
                );
            }
        }
        Command::Plan { budget, bank } => {
            let p = engine.production_plan(&market, None, money_arg(&budget)?, bank).map_err(e)?;
            println!("Cash available {} — needed {} — expected profit {}", format_money(p.cash_available), format_money(p.cash_needed), format_money(p.expected_profit));
            let words = engine.plan_sell_words(&market, &p, t).map_err(e)?;
            for (c, w) in p.crafts.iter().zip(words) {
                println!("  {:>3} × {:<36} cash {:>14} profit {:>14}", c.crafts, c.name, format_money(c.cash), format_money(c.expected_profit));
                if let Some((_, text)) = w {
                    println!("        {text}");
                }
            }
            println!("Shopping list:");
            for s in &p.shopping {
                println!("  {:>5} × {:<34} {:>14}{}", s.quantity, s.name, format_money(s.cost), if s.from_vendor { "  (vendor)" } else { "" });
            }
            for n in &p.notes {
                println!("  · {n}");
            }
        }
        Command::Leveling { profession, from, detail } => {
            let Some(v) = engine.leveling(&market, None, &profession, from).map_err(e)? else {
                println!("No path: unknown profession, no prices for {} yet, or no recipe catalogue (run `capital refresh --catalogue`).", market.id());
                return Ok(());
            };
            let who = if v.character.is_empty() { "a new character".to_string() } else { format!("{} (level {})", v.character, v.level) };
            println!("{} for {}: {} → {} of {}", v.profession_name, who, v.skill.max(1), v.to, v.target);
            for s in &v.steps {
                if s.kind == "rank" {
                    println!("  [{:>3}] ── {} ──", s.from, s.lines.join(" "));
                } else {
                    println!("  {:>3}–{:<3} {:>4} × {:<38} net {:>12}{}", s.from, s.to, s.crafts, s.title.chars().take(38).collect::<String>(), format_money(s.net), match s.learn.as_str() {
                        "known" => "",
                        "trainer" => "  (trainer)",
                        "trainer_estimated" => "  (trainer, estimated skill)",
                        "vendor" => "  (recipe from a merchant)",
                        _ => "  (recipe at the auction house)",
                    });
                    if detail {
                        for l in &s.lines {
                            println!("          {l}");
                        }
                    }
                }
            }
            println!("Materials {} + recipes {} − sold {} = net {}  ({} crafts)", format_money(v.cost_materials), format_money(v.cost_recipes), format_money(v.recovered), format_money(v.net), v.crafts);
            if v.rank_costs > 0 {
                println!("Ranks (book, quest items): {} more.", format_money(v.rank_costs));
            }
            if v.spare_crafts > 0 {
                println!("To be sure 19 times in 20 on every stretch: {} more crafts.", v.spare_crafts);
            }
            if !v.stop.is_empty() {
                println!("{}", v.stop);
            }
            println!("Shopping list:");
            for b in &v.shopping {
                println!("  {:>5} × {:<34} {:>14}{}{}", b.quantity, b.name.chars().take(34).collect::<String>(), format_money(b.total), if b.vendor { "  (merchant)" } else { "" }, if b.short > 0 { format!("  ({} not on sale now)", b.short) } else { String::new() });
            }
            for n in v.held.iter().chain(&v.notes) {
                println!("  · {n}");
            }
        }
        Command::Markets { limit, detail, faction, gold } => {
            let by_hand = match faction.as_deref().and_then(capital_core::market::House::for_faction) {
                Some(home) => Some((home, money_arg(&gold)?.unwrap_or(0))),
                None if faction.is_some() => return Err("--as takes alliance or horde".into()),
                None => None,
            };
            let v = engine.cross_market_as(&market, None, by_hand, t).map_err(e)?;
            let who = if v.character.is_empty() { "no character".to_string() } else { format!("{} ({}, {})", v.character, v.home, format_money(v.capital)) };
            println!("{} / {} — {}{}", v.region, v.ruleset, who, if v.other_faction_character { ", with a character of the other faction" } else { "" });
            for h in &v.houses {
                println!(
                    "  {:<11} {:>6} items {:>8} auctions {:>10} units  listed {:>16} (+{} items not selling)  turnover/day {:>14} ({})  supply {:>6}  24h {:>6} 7d {:>6} 30d {:>6}  confidence {:>3}  age {} min  [{}]",
                    h.name,
                    h.items,
                    h.auctions,
                    h.units,
                    format_money(h.listed_value),
                    h.dormant_items,
                    h.turnover_per_day.map(format_money).unwrap_or("—".into()),
                    h.sales,
                    h.days_of_supply.map(|d| format!("{d:.1}d")).unwrap_or("—".into()),
                    h.change_24h.map(|c| format!("{:+.1}%", c * 100.0)).unwrap_or("—".into()),
                    h.change_7d.map(|c| format!("{:+.1}%", c * 100.0)).unwrap_or("—".into()),
                    h.change_30d.map(|c| format!("{:+.1}%", c * 100.0)).unwrap_or("—".into()),
                    h.confidence,
                    h.age_secs / 60,
                    h.access
                );
                if detail {
                    for c in h.categories.iter().filter(|c| c.items >= 20) {
                        println!(
                            "      {:<16} {:>5} items  listed {:>14}  turnover/day {:>13}  supply {:>7}  liquidity {:>3}  price index {}",
                            c.category,
                            c.items,
                            format_money(c.listed_value),
                            c.turnover_per_day.map(format_money).unwrap_or("—".into()),
                            c.days_of_supply.map(|d| format!("{d:.1}d")).unwrap_or("—".into()),
                            c.liquidity,
                            c.price_index.map(|p| format!("{p:.2}")).unwrap_or("—".into())
                        );
                    }
                }
            }
            if !v.missing.is_empty() {
                println!("  No fresh prices for: {} (run `capital refresh`).", v.missing.join(", "));
            }
            println!("{}", v.best);
            if !v.plan.is_empty() {
                println!("Your gold over the trades you can make:");
                for o in &v.plan {
                    println!("  {:>4} × {:<30} {}→{}  capital {:>12}  profit {:>12}  {:>4.0}%  {:>4.1}d  score {:>3}", o.quantity, o.name.chars().take(30).collect::<String>(), o.buy, o.sell, format_money(o.capital), format_money(o.net_profit), o.roi * 100.0, o.days_to_sell, o.score);
                }
            }
            println!("Trades that pay ({} listed):", v.opportunities.len());
            for o in v.opportunities.iter().take(limit) {
                println!(
                    "  {:>3} {:<22} {:>4} × {:<30} {:>8}→{:<8} profit {:>12} {:>4.0}% {:>5.1}d  liq {:>3} conf {:>3} [{}]",
                    o.score,
                    o.class,
                    o.quantity,
                    o.name.chars().take(30).collect::<String>(),
                    o.buy,
                    o.sell,
                    format_money(o.net_profit),
                    o.roi * 100.0,
                    o.days_to_sell,
                    o.liquidity,
                    o.confidence,
                    o.access
                );
                if detail {
                    println!("        {}", o.route);
                    for l in &o.lines {
                        println!("        {l}");
                    }
                    println!("        score: {}", o.reasons.iter().map(|r| format!("{} {:.0}", r.factor, r.points)).collect::<Vec<_>>().join(" + "));
                }
            }
            if !v.stock.is_empty() {
                println!("Where to sell what you hold ({} items; {} more than at your own house):", v.stock.len(), format_money(v.stock_gain));
                for l in v.stock.iter().take(limit) {
                    println!("  {:>5} × {:<30} {}", l.quantity, l.name.chars().take(30).collect::<String>(), l.line);
                }
            }
            for n in &v.notes {
                println!("  · {n}");
            }
        }
        Command::Compare { id } => {
            let Some(c) = engine.cross_item(&market, id, None, t).map_err(e)? else {
                println!("No house of {}/{} lists item #{id}.", market.region.as_str(), market.ruleset);
                return Ok(());
            };
            println!("{} (#{})", c.name, c.item_id);
            for h in &c.houses {
                println!(
                    "  {:<11} min {:>12}  market {:>12}  median {:>12}  30d {:>12}  qty {:>7} in {:>4} auctions  sold/day {:>8} ({})  sell-through {:>5}  net {:>12}  liq {:>3} conf {:>3}{}  [{}]",
                    h.name,
                    format_money(h.min),
                    format_money(h.market),
                    format_money(h.median),
                    h.history_median.map(format_money).unwrap_or("—".into()),
                    h.quantity,
                    h.auctions,
                    h.sold_per_day.map(|s| format!("{s:.1}")).unwrap_or("—".into()),
                    h.sales,
                    h.sell_through.map(|s| format!("{:.0}%", s * 100.0)).unwrap_or("—".into()),
                    format_money(h.net_unit),
                    h.liquidity,
                    h.confidence,
                    if h.outlier { "  OUTLIER" } else { "" },
                    h.access
                );
                println!("              to buy: {}", h.buy_costs.iter().map(|(n, c)| format!("{n} = {}", format_money(*c))).collect::<Vec<_>>().join(", "));
            }
            for l in &c.lines {
                println!("  {l}");
            }
            for o in &c.opportunities {
                println!("  {:>3} {} {}→{}: {} × profit {} [{}]", o.score, o.class, o.buy, o.sell, o.quantity, format_money(o.net_profit), o.access);
                for l in &o.lines {
                    println!("        {l}");
                }
            }
        }
        Command::Trading { budget } => {
            let v = engine.trading(&market, money_arg(&budget)?, t).map_err(e)?;
            if !v.history_backed {
                println!("(no local history yet: references are the current median, less reliable)");
            }
            println!("Bargains:");
            for f in v.flips.iter().take(20) {
                println!("  {:<34} buy {:>5} × {:>12}  ref {:>12}  profit {:>14}", f.name.chars().take(34).collect::<String>(), f.quantity, format_money(f.buy_unit), format_money(f.reference.price), format_money(f.total_profit));
            }
            if !v.merchant_resales.is_empty() {
                println!("Merchant to auction:");
            }
            for r in v.merchant_resales.iter().take(20) {
                println!("  {:<34} buy {:>5} × {:>12} at {}  net {:>12} each  profit {:>14}", r.name.chars().take(34).collect::<String>(), r.quantity, format_money(r.buy_unit), r.merchant, format_money(r.net_unit), format_money(r.profit));
            }
            if !v.disenchant_deals.is_empty() {
                println!("To disenchant (values are averages):");
            }
            for d in v.disenchant_deals.iter().take(20) {
                println!("  {:<34} buy {:>5} ≤ {:>12}  on average {:>12} each  Enchanting {:>3}  profit {:>14}", d.name.chars().take(34).collect::<String>(), d.quantity, format_money(d.max_unit), format_money(d.expected), d.skill, format_money(d.profit));
            }
            println!("Trades between the houses (Alliance, Horde, Blackwater): `capital markets`.");
        }
        Command::Portfolio => {
            let p = engine.portfolio(t).map_err(e)?;
            println!("Gold {}  goods {} (liquidation {})", format_money(p.gold), format_money(p.goods_market_value), format_money(p.goods_liquidation_value));
            for pos in p.positions.iter().take(25) {
                println!("  {:<34} {:>6}  {:>14}", pos.name.chars().take(34).collect::<String>(), pos.quantity, format_money(pos.market_value));
            }
            for s in &p.stale_sections {
                println!("  ! stale: {s}");
            }
        }
        Command::Pnl { days } => {
            let r = engine.profit_and_loss(t - days * 86_400, t).map_err(e)?;
            println!(
                "Last {days} days: income {}  expenses {}  fees {}  deposits lost {}  realised profit {}",
                format_money(r.income),
                format_money(r.expenses),
                format_money(r.fees_paid),
                format_money(r.deposits_lost),
                format_money(r.realized_profit)
            );
        }
        Command::ExportAddon { forever_root } => {
            let zones: Vec<String> = {
                let mut z: Vec<String> = engine.map_points().map_err(e)?.into_iter().map(|p| p.zone).collect();
                z.sort();
                z.dedup();
                z
            };
            let r = engine.export_addon_data(&forever_root, &market, None, &zones, t).map_err(e)?;
            println!("Wrote {} ({} prices, {} shopping lines, {} routes, {} bytes). /reload in game to load it.", r.path, r.priced_items, r.shopping_lines, r.routes, r.bytes);
        }
        Command::InstallAddon { source, forever_root } => {
            let r = capital_engine::wow::install_addon(&source, &forever_root).map_err(e)?;
            println!("Installed {} files into {}{}", r.files, r.path, if r.replaced_previous { " (updated)" } else { "" });
        }
        Command::Setup { game, language } => {
            let mut s = engine.settings().map_err(e)?;
            if let Some(m) = &cli.market {
                let key: MarketKey = m.parse().map_err(|x: capital_core::market::MarketError| x.to_string())?;
                s.region = key.region;
                s.ruleset = key.ruleset.clone();
                s.house = key.house;
            }
            let folder = game_folder(&engine, game)?;
            s.wow_path = Some(folder.display().to_string());
            if let Some(l) = language {
                s.set_language(&l);
            }
            // Running the command is the user's acknowledgement of the data
            // sources' terms, shown here.
            s.terms_acknowledged = true;
            engine.save_settings(&s).map_err(e)?;
            println!("Market {}, game folder {}, language {}.", s.market().id(), folder.display(), s.language);
            println!("Prices: Data by Umbral Market (https://umbralmarket.com/forever). Now run: capital sync");
        }
        Command::MarketData(_) => unreachable!("handled before the database opens"),
        Command::Sync { game, once } => {
            let game = game_folder(&engine, game)?;
            if let Some(source) = bundled_addon() {
                match capital_engine::wow::addon_state(&source, &game) {
                    capital_engine::wow::AddonState::Current => {}
                    state => {
                        let r = capital_engine::wow::install_addon(&source, &game).map_err(e)?;
                        println!(
                            "[{}] addon {} ({} files){}",
                            stamp(),
                            match state {
                                capital_engine::wow::AddonState::Missing => "installed: enable it in game under AddOns",
                                capital_engine::wow::AddonState::WorldMissing => "updated: the world catalogue was missing",
                                _ => "updated",
                            },
                            r.files,
                            if r.restart_game { ": quit and restart the game, /reload is not enough" } else { "" }
                        );
                    }
                }
            }
            println!("[{}] keeping {} in sync with {} (Ctrl-C to stop)", stamp(), game.display(), market.id());
            let mut last_save = None;
            let mut last_refresh = 0;
            loop {
                if let Err(err) = sync_round(&engine, &game, &market, &mut last_save, &mut last_refresh, !once) {
                    println!("[{}] {err}", stamp());
                }
                if once {
                    break;
                }
                std::thread::sleep(std::time::Duration::from_secs(10));
            }
        }
        Command::Backtest { source: Some(source), items, cache, pooling: true, .. } => {
            if source != "tk" {
                return Err(format!("unknown source `{source}` (expected tk)"));
            }
            // A database of its own, and a client that names no one: only
            // auctionhouse.tk.gg is asked (no price feed).
            let check = Engine::in_memory(std::sync::Arc::new(capital_sources::http::UreqClient::new(capital_sources::tk::USER_AGENT))).map_err(e)?;
            println!("Reading the sample of {} from auctionhouse.tk.gg (one item at a time, about 3 s apart)…", market.id());
            let sample = check.tk_sample(&market, items, cache.as_deref(), &[]).map_err(e)?;
            println!(
                "Sample {}: {} items asked, {} read from the cache, {} downloaded, {} without a history.",
                sample.key, sample.asked, sample.cached, sample.downloaded, sample.missing
            );
            let at = check.import_tk_sample(&sample).map_err(e)?;
            let r = check.pooling_check(&sample, at).map_err(e)?;
            print_pooling(&market, &r);
        }
        Command::Backtest { source: Some(source), items, cache, supply: true, budget, .. } => {
            if source != "tk" {
                return Err(format!("unknown source `{source}` (expected tk)"));
            }
            // The recipes and the catalogue from the app's database; the
            // prices and sales from the sample, in a database of its own.
            let (catalogue, recipes) = engine.planning_inputs().map_err(e)?;
            if recipes.is_empty() {
                return Err("no recipes in the database: run `capital refresh --catalogue` first".into());
            }
            let check = Engine::in_memory(std::sync::Arc::new(capital_sources::http::UreqClient::new(capital_sources::USER_AGENT))).map_err(e)?;
            println!("Reading the sample of {} from auctionhouse.tk.gg (one item at a time, about 3 s apart)…", market.id());
            let sample = check.tk_sample(&market, items, cache.as_deref(), &recipes).map_err(e)?;
            println!(
                "Sample {}: {} items asked, {} read from the cache, {} downloaded, {} without a history.",
                sample.key, sample.asked, sample.cached, sample.downloaded, sample.missing
            );
            let mut spec = capital_core::backtest::supply::SupplySpec::default();
            if let Some(b) = budget.filter(|b| !b.is_empty()) {
                spec.budgets = b.iter().map(|g| gold_arg(g)).collect::<Result<_, _>>()?;
            }
            let r = capital_engine::tk_check::backtest_supply(&sample, &catalogue, &recipes, &spec);
            print_supply(&market, &r);
        }
        Command::Backtest { source: Some(source), items, cache, .. } => {
            if source != "tk" {
                return Err(format!("unknown source `{source}` (expected tk)"));
            }
            // A database of its own: the sample would read as the whole
            // house in the app's.
            let check = Engine::in_memory(std::sync::Arc::new(capital_sources::http::UreqClient::new(capital_sources::USER_AGENT))).map_err(e)?;
            println!("Reading the sample of {} from auctionhouse.tk.gg (one item at a time, about 3 s apart)…", market.id());
            let sample = check.tk_sample(&market, items, cache.as_deref(), &[]).map_err(e)?;
            println!(
                "Sample {}: {} items asked, {} read from the cache, {} downloaded, {} without a history.",
                sample.key, sample.asked, sample.cached, sample.downloaded, sample.missing
            );
            let at = check.import_tk_sample(&sample).map_err(e)?;
            let (regional, factor) = match check.regional_sales(&market) {
                Ok(r) => r,
                Err(err) => {
                    println!("The region's estimate could not be read ({err}): no comparison.");
                    (Default::default(), None)
                }
            };
            let v = check.tk_validation(&sample, at, &regional, factor).map_err(e)?;
            print_tk_validation(&market, &v);
        }
        Command::Backtest { goal: true, players, paths, decay, .. } => {
            let mut spec = capital_core::goal::sim::SimSpec::default();
            if let Some(n) = players {
                spec.players = n.max(100);
            }
            if let Some(n) = paths {
                spec.paths = n.max(50);
            }
            if let Some(d) = decay {
                spec.decay = d;
            }
            print_goal_gate(&capital_core::goal::sim::gate(&spec));
        }
        Command::Backtest { lives: true, big, seeds, .. } => {
            let seeds = seeds.unwrap_or(1).clamp(1, 20);
            let mut reports = Vec::new();
            if big {
                for k in 0..seeds {
                    let path = std::env::temp_dir().join(format!("capital-lives-{}-{k}.sqlite", std::process::id()));
                    for f in [path.clone(), path.with_extension("sqlite-wal"), path.with_extension("sqlite-shm")] {
                        let _ = std::fs::remove_file(f);
                    }
                    let r = capital_engine::lives_sim::simulate_lives(&capital_core::lives::sim::HouseSpec::big(2026_1210 + k), Some(&path));
                    for f in [path.clone(), path.with_extension("sqlite-wal"), path.with_extension("sqlite-shm")] {
                        let _ = std::fs::remove_file(f);
                    }
                    reports.push(r.map_err(e)?);
                }
            } else {
                for k in 0..seeds {
                    reports.push(capital_engine::lives_sim::simulate_lives(&capital_core::lives::sim::HouseSpec::rich(2026_1210 + k), None).map_err(e)?);
                    reports.push(capital_engine::lives_sim::simulate_lives(&capital_core::lives::sim::HouseSpec::thin(2026_1210 + k), None).map_err(e)?);
                }
            }
            print_lives_sim(&reports);
        }
        Command::Backtest { bands: true, caches, hourly, from, .. } => {
            let mut spec = if hourly { capital_core::backtest::BacktestSpec::hourly() } else { capital_core::backtest::BacktestSpec::daily() };
            if !hourly {
                spec.horizons = (1..=7).collect();
            }
            let (cells, houses) = Engine::band_cells(&caches, &spec).map_err(e)?;
            let step = spec.forecast.step_secs.max(1);
            let mut origins: Vec<i64> = cells.iter().map(|c| c.origin).collect();
            origins.sort_unstable();
            origins.dedup();
            let split = match from.as_deref().map(parse_day).transpose()? {
                Some(at) => at.div_euclid(step),
                None => origins.get(origins.len() / 2).copied().ok_or("no forecast on these samples")?,
            };
            let table: &[(f64, f64, f64)] = if hourly { &capital_core::forecast::HOURLY_BANDS } else { &capital_core::forecast::DAILY_BANDS };
            print_bands(&capital_core::backtest::bands::check(&cells, &houses, step, split, table), hourly);
        }
        Command::Backtest { personal: true, players, .. } => {
            use capital_core::learn::sim::{gate_with, Rule};
            for rule in [Rule::GuardedMoved, Rule::Used, Rule::Moved, Rule::Idle, Rule::Guarded] {
                print_personal_gate(&gate_with(players.unwrap_or(200).max(20), 2026_1221, rule), rule);
            }
        }
        Command::Backtest { tuning: true, players, .. } => {
            print_tuning_gate(&capital_core::calibration::own::sim::gate(players.unwrap_or(200).max(20), 2026_1210));
        }
        Command::Backtest { paper: true, days, until, budget, .. } => {
            let until = until.as_deref().map(parse_day).transpose()?.unwrap_or(t + 1);
            let budgets: Vec<i64> = match budget.filter(|b| !b.is_empty()) {
                Some(b) => b.iter().map(|g| gold_arg(g)).collect::<Result<_, _>>()?,
                None => vec![300 * 10_000, 5_000 * 10_000],
            };
            for b in budgets {
                let r = engine.backtest_paper(&market, b, days, until).map_err(e)?;
                print_paper(&market, &r);
            }
        }
        Command::Goal { gold, by, clear, log } => {
            if clear {
                engine.set_goal(None, None).map_err(e)?;
                println!("Goal removed.");
                return Ok(());
            }
            if let (Some(g), Some(d)) = (&gold, &by) {
                let goal = gold_arg(g)?;
                let deadline = parse_day(d)? + 86_400 - 60;
                engine.set_goal(Some(goal), Some(deadline)).map_err(e)?;
            } else if gold.is_some() || by.is_some() {
                return Err("set a goal with both --gold and --by".into());
            }
            match engine.goal(t).map_err(e)? {
                Some(g) => print_goal(&g),
                None => println!("No goal: set one with --gold 1000g --by YYYY-MM-DD."),
            }
            if log {
                for l in engine.goal_log(t).map_err(e)? {
                    let outcome = match l.reached {
                        Some(true) => format!(" Reached ({} at the deadline).", format_money(l.final_gold.unwrap_or(0))),
                        Some(false) => format!(" Not reached ({} at the deadline).", format_money(l.final_gold.unwrap_or(0))),
                        None => String::new(),
                    };
                    println!("  {} goal {} by {}: {}{}", show_day(l.day), format_money(l.goal), show_day(l.deadline), l.text, outcome);
                }
            }
        }
        Command::Backtest { days, until, reading, budget, allocation: true, quantity_only, .. } => {
            use capital_core::backtest::decisions::{AllocationSpec, Reading, Variant};
            let until = until.as_deref().map(parse_day).transpose()?.unwrap_or(t + 1);
            let mut spec = AllocationSpec::default();
            if quantity_only {
                spec.variants = vec![Variant::in_use(), Variant::liquidity_plain()];
                spec.pairs = vec![(0, 1)];
            }
            if let Some(r) = reading {
                spec.readings = vec![match r.as_str() {
                    "market" => Reading::Market,
                    "asked" => Reading::Asked,
                    other => return Err(format!("unknown reading {other:?}: market or asked")),
                }];
            }
            if let Some(b) = budget.filter(|b| !b.is_empty()) {
                spec.budgets = b.iter().map(|g| gold_arg(g)).collect::<Result<_, _>>()?;
            }
            let r = engine.backtest_allocation(&market, &spec, days, until).map_err(e)?;
            print_allocation(&market, &r);
        }
        Command::Backtest { hourly, days, from, until, min_history, horizons, decisions, reading, budget, liquidity, .. } if decisions.is_some() || liquidity => {
            let _ = (hourly, from, min_history, horizons);
            let until = until.as_deref().map(parse_day).transpose()?.unwrap_or(t + 1);
            if liquidity {
                let r = engine.backtest_liquidity(&market, days, until).map_err(e)?;
                print_liquidity_backtest(&market, &r);
                // With the house's sales measured hour by hour: the replays
                // that sell what each hour sold, and the chance from those
                // hours on held-out days.
                if let Some(r) = engine.backtest_liquidity_measured(&market, days, until).map_err(e)? {
                    println!("The replays selling what the house sold each hour (sales a day: the first half's):");
                    print_liquidity_backtest(&market, &r);
                }
                if let Some(t) = engine.sales_odds_check(&market, days.min(capital_engine::liquidity::ODDS_DAYS), until, true).map_err(e)? {
                    print_sales_odds(&market, &t);
                }
            }
            if let Some(kind) = decisions {
                use capital_core::backtest::decisions::{DecisionKind, DecisionSpec, Reading};
                let mut spec = DecisionSpec::default();
                if let Some(r) = reading {
                    spec.readings = vec![match r.as_str() {
                        "market" => Reading::Market,
                        "asked" => Reading::Asked,
                        other => return Err(format!("unknown reading {other:?}: market or asked")),
                    }];
                }
                if let Some(b) = budget.filter(|b| !b.is_empty()) {
                    spec.budgets = b.iter().map(|g| gold_arg(g)).collect::<Result<_, _>>()?;
                }
                let kinds = match kind.as_str() {
                    "both" => vec![DecisionKind::Craft, DecisionKind::Carry],
                    "craft" => vec![DecisionKind::Craft],
                    "carry" => vec![DecisionKind::Carry],
                    other => return Err(format!("unknown decisions {other:?}: craft or carry")),
                };
                for k in kinds {
                    let r = engine.backtest_decisions(&market, k, &spec, days, until).map_err(e)?;
                    print_decisions(&market, &r);
                }
            }
        }
        Command::Backtest { hourly, days, from, until, min_history, horizons, .. } => {
            let mut spec = if hourly { capital_core::backtest::BacktestSpec::hourly() } else { capital_core::backtest::BacktestSpec::daily() };
            if let Some(h) = horizons.filter(|h| !h.is_empty()) {
                spec.horizons = h;
            }
            if let Some(n) = min_history {
                spec.min_history = n.max(2);
            }
            spec.targets_from = from.as_deref().map(parse_day).transpose()?;
            let until = until.as_deref().map(parse_day).transpose()?.unwrap_or(t + 1);
            let r = engine.backtest(&market, &spec, days, until).map_err(e)?;
            print_backtest(&market, &r);
        }
        Command::Track => {
            let r = engine.track_record(t).map_err(e)?;
            print_track(&r);
        }
        Command::Lives => {
            let s = engine.lives_state(&market, t).map_err(e)?;
            print_lives(&s);
            let away = engine.away_auctions(t).map_err(e)?;
            if !away.is_empty() {
                println!("\nYour auctions the scans saw go (last 7 days):");
                for a in away {
                    println!("  {} — {} × {} at {}: {}", a.character, a.quantity, a.name, format_money(a.unit_price), a.text);
                }
            }
        }
        Command::Calibrate => {
            let r = engine.calibrate(&market, t).map_err(e)?;
            print_calibration(&r);
        }
        Command::Today { character } => {
            let p = engine.today(&market, character.as_deref(), t).map_err(e)?;
            print_today(&p);
        }
        Command::ResetStock => {
            let s = engine.reset_stock(&market, t).map_err(e)?;
            print_reset_stock(&s);
        }
        Command::Maintenance => {
            println!("Removed {} rows.", engine.maintenance(t).map_err(e)?);
            for (table, n) in engine.database_stats().map_err(e)? {
                println!("  {table:<14} {n}");
            }
        }
    }
    Ok(())
}

fn main() -> ExitCode {
    match run(Cli::parse()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(msg) => {
            eprintln!("error: {msg}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn credentials_lose_their_whitespace() {
        let c = credentials_from(Some(" abc123 ".into()), Some("s3cret\n".into())).unwrap();
        assert_eq!((c.client_id.as_str(), c.client_secret.as_str()), ("abc123", "s3cret"));
        assert!(credentials_from(Some("abc".into()), Some("\r\n".into())).is_none());
        assert!(credentials_from(None, Some("s".into())).is_none());
    }

    #[test]
    fn days_are_read_and_shown_in_utc() {
        assert_eq!(parse_day("2026-12-08"), Ok(1_796_688_000));
        assert_eq!(show_day(1_796_688_000), "2026-12-08");
        assert_eq!(show_day(1_796_713_200), "2026-12-08 07:00");
        assert_eq!(parse_day("2024-02-29").map(show_day).as_deref(), Ok("2024-02-29"));
        assert!(parse_day("2026-13-01").is_err() && parse_day("8 Dec").is_err());
    }
}
