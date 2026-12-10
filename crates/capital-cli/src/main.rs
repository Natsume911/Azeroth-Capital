//! `capital` — the Azeroth Capital engine from the terminal.
//!
//! Battle.net credentials are read from the environment variables
//! `BLIZZARD_CLIENT_ID` and `BLIZZARD_CLIENT_SECRET` (the desktop app keeps
//! them in the keychain instead). They are never printed or stored.

use std::path::PathBuf;
use std::process::ExitCode;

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
    /// How the price forecasts and the sale price the plan, the stock advice
    /// and the trades count on would have done on this market's own history:
    /// each forecast knows only the prices before it, and is scored against
    /// the price that stays where it is, the week's median and half-way
    /// between the two. Reads only.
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
    },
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
    let id = std::env::var("BLIZZARD_CLIENT_ID").ok()?;
    let secret = std::env::var("BLIZZARD_CLIENT_SECRET").ok()?;
    Some(Credentials { client_id: id, client_secret: secret })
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
    table("Where the last price stood 25 %+ above the usual one (what choosing the dearest picks); sale price ratio below", &r.dear);
    for g in &r.dear {
        println!("  dear {}{unit}: sale {} / naive, mix {}", g.horizon, ratio(g.errors.sale_vs_naive()), ratio(g.errors.mix_vs_naive()));
    }
}

fn pct(v: Option<f64>) -> String {
    v.map(|x| format!("{x:+.1}%")).unwrap_or_else(|| "—".into())
}

fn run(cli: Cli) -> Result<(), String> {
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
                "{} characters updated ({} older skipped), {} new ledger entries, {} map points, {} recipes.",
                r.characters_updated, r.characters_skipped_older, r.ledger_new, r.points, r.recipes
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
            for c in &p.crafts {
                println!("  {:>3} × {:<36} cash {:>14} profit {:>14}", c.crafts, c.name, format_money(c.cash), format_money(c.expected_profit));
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
            for n in &v.notes {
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
                s.language = l;
            }
            // Running the command is the user's acknowledgement of the data
            // sources' terms, shown here.
            s.terms_acknowledged = true;
            engine.save_settings(&s).map_err(e)?;
            println!("Market {}, game folder {}, language {}.", s.market().id(), folder.display(), s.language);
            println!("Prices: Data by Umbral Market (https://umbralmarket.com/forever). Now run: capital sync");
        }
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
                            if state == capital_engine::wow::AddonState::Missing { "installed: enable it in game under AddOns" } else { "updated" },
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
        Command::Backtest { hourly, days, from, until, min_history, horizons } => {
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
    fn days_are_read_and_shown_in_utc() {
        assert_eq!(parse_day("2026-12-08"), Ok(1_796_688_000));
        assert_eq!(show_day(1_796_688_000), "2026-12-08");
        assert_eq!(show_day(1_796_713_200), "2026-12-08 07:00");
        assert_eq!(parse_day("2024-02-29").map(show_day).as_deref(), Ok("2024-02-29"));
        assert!(parse_day("2026-13-01").is_err() && parse_day("8 Dec").is_err());
    }
}
