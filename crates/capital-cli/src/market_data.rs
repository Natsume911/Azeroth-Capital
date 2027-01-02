//! `capital market-data`: the website's public market data, written as
//! gzip-compressed JSON (`index`, `current`, `history` and the private
//! `state`) for the project's hourly job (`.github/workflows/market.yml`).
//! The format is in `docs/MARKET-DATA.md`.

use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use clap::Subcommand;
use flate2::read::GzDecoder;
use flate2::write::GzEncoder;
use flate2::Compression;
use serde::de::DeserializeOwned;
use serde::Serialize;

use capital_core::market::Region;
use capital_core::Timestamp;
use capital_sources::http::UreqClient;
use capital_sources::marketdata::{collect, synthetic, Clock, CollectOptions, History, Previous, State};

/// Requests name the project and its site; never a player.
const USER_AGENT: &str = concat!("AzerothCapital/", env!("CARGO_PKG_VERSION"), " (market data; +https://azerothcapital.com)");

/// The files, in the order they are written.
pub const FILES: [&str; 4] = ["index.json.gz", "current.json.gz", "history.json.gz", "state.json.gz"];
/// The two that cannot be made again, and their second copies: a file being
/// replaced on the release can be lost (on 1 January 2027 the four went at
/// once, and the next run started the prices again from that day).
const COPIES: [&str; 2] = ["history-copy.json.gz", "state-copy.json.gz"];
/// An older history and state put beside the others by hand: the days the
/// last run lacks are taken from it.
const OLDER: &str = "older-prices.dat";
/// What links the items (`market-data relations`).
pub const RELATIONS: &str = "relations.json.gz";
const RIVALS: &str = "rivals.json.gz";
/// The sales a day known at the end of each day ([`crate::rivals::Known`]),
/// and its second copy: they cannot be worked out again later, and a file
/// being replaced on the release can be lost.
const KNOWN: [&str; 2] = ["known.json.gz", "known-copy.json.gz"];

#[derive(Subcommand)]
pub enum MarketData {
    /// Read every WoW Forever auction house of the regions with the API
    /// client in BLIZZARD_CLIENT_ID / BLIZZARD_CLIENT_SECRET (the project's
    /// own, never a player's) and write index, current, history and state
    /// (.json.gz) into --out.
    Collect {
        /// Folder the four files are written to (created if missing).
        #[arg(long)]
        out: PathBuf,
        /// Regions to read; those that do not serve Forever are skipped.
        #[arg(long, value_delimiter = ',', default_value = "us,eu,kr,tw")]
        regions: Vec<String>,
        /// The last run's folder: history, sales and names continue from it.
        /// An empty one starts afresh; one that holds some of the files but
        /// neither the history nor the state stops the run.
        #[arg(long)]
        previous: Option<PathBuf>,
        /// New item names asked at most per run.
        #[arg(long, default_value_t = 3_000)]
        max_lookups: usize,
        /// New item icons asked at most per run.
        #[arg(long, default_value_t = 3_000)]
        max_icons: usize,
        /// Seconds after which no more item names are asked this run.
        #[arg(long, default_value_t = 2_700)]
        time_budget: u64,
    },
    /// What links the website's items (relations.json.gz in --out): the
    /// recipes from Blizzard's API (with the client in BLIZZARD_CLIENT_ID /
    /// BLIZZARD_CLIENT_SECRET; without it the last run's recipes are kept)
    /// and the world catalogue of Efficient Games' EG Link data (merchants,
    /// drops, farming zones; CC BY 4.0), its files kept in --cache.
    Relations {
        /// Folder relations.json.gz is written to.
        #[arg(long)]
        out: PathBuf,
        /// The market data folder (index.json.gz): only what touches its
        /// items is kept.
        #[arg(long = "items-from")]
        items_from: Option<PathBuf>,
        /// Folder the world data's files are kept in between runs.
        #[arg(long)]
        cache: PathBuf,
        /// The last run's folder: its relations.json.gz's recipes are not
        /// asked again.
        #[arg(long)]
        previous: Option<PathBuf>,
        /// Region whose catalogue gives the recipes (they are the same in
        /// every region).
        #[arg(long, default_value = "eu")]
        region: String,
    },
    /// The website's living guides (leveling, dungeons, farming .json.gz in
    /// --out) for the main houses at the prices in --items-from: each
    /// profession's cheapest path to 300 (the engine's planner on Umbral
    /// Market's recipe catalogue), each dungeon's bosses' loot a clear, and
    /// the places worth the most a kill or a node (Efficient Games' world
    /// data, CC BY 4.0, its files kept in --cache).
    Guides {
        #[arg(long)]
        out: PathBuf,
        /// The market data folder (index, current and history .json.gz).
        #[arg(long = "items-from")]
        items_from: PathBuf,
        /// Folder the world data's files are kept in between runs (the
        /// relations' own).
        #[arg(long)]
        cache: PathBuf,
        /// Umbral Market's recipe catalogue as a file (its /recipes
        /// document); without it the catalogue is downloaded.
        #[arg(long)]
        recipes: Option<PathBuf>,
        /// Houses to work the guides out for (default: Normal and PvP of
        /// Europe and the US, both sides).
        #[arg(long, value_delimiter = ',')]
        houses: Vec<String>,
    },
    /// Check the advice on the market data in --items-from: the bargains,
    /// the goods to sell to a merchant, the merchant resales and the gear
    /// to disenchant of every house, as the app works them out, each with
    /// the signs that it may be wrong in the game (more than a bag, a price
    /// that fell, a holiday good, bulk churn, a return too good, crumbs).
    /// Reads only; prints its report.
    Audit {
        /// The market data folder (index, current and history .json.gz).
        #[arg(long = "items-from")]
        items_from: PathBuf,
        /// Folder the world data's files are kept in between runs (the
        /// relations' own).
        #[arg(long)]
        cache: PathBuf,
        /// Lines listed under each sign, those that earn most first.
        #[arg(long, default_value_t = 15)]
        top: usize,
        /// Every line instead, tab-separated (house, kind, item, name,
        /// units, cost, profit, signs).
        #[arg(long)]
        tsv: bool,
        /// Write the houses in --houses (with the items they list and the
        /// merchants' offers of those items) into this folder as the frozen
        /// houses of the advice check (fixtures/advice), instead of the
        /// report.
        #[arg(long)]
        freeze: Option<PathBuf>,
        /// The houses to keep with --freeze (e.g. eu-normal-alliance).
        #[arg(long, value_delimiter = ',')]
        houses: Vec<String>,
    },
    /// The engine's own word on the past days of every house (what waiting
    /// is said to bring, how often a bargain is said to lose), worked out
    /// again from what was known then and set against the prices that came.
    /// Reads only; prints its report.
    Replay {
        /// The market data folder (index, current and history .json.gz).
        #[arg(long = "items-from")]
        items_from: PathBuf,
    },
    /// The app's bargains against the classical ways of finding them (the
    /// weighted two-week average TradeSkillMaster describes, a plain one,
    /// the week's median, today's price): the same evenings of every house,
    /// the same purses, what each would have bought and what it fetched.
    /// Prints its tables; with --out, writes rivals.json.gz there, and
    /// known.json.gz (the sales a day known at the end of each day, one
    /// added a day) with a second copy, known-copy.json.gz.
    Rivals {
        /// The market data folder (index, current, history and state
        /// .json.gz).
        #[arg(long = "items-from")]
        items_from: PathBuf,
        /// The folder with the last known.json.gz (or its copy).
        #[arg(long)]
        previous: Option<PathBuf>,
        /// Where to write rivals.json.gz (the website's comparison page)
        /// and known.json.gz.
        #[arg(long)]
        out: Option<PathBuf>,
    },
    /// Check the sales a day against an outside count: the hours of sales
    /// kept in the collection's state (state.json.gz in --from) against
    /// auctionhouse.tk.gg's count of the same hours, house by house and by
    /// kind of goods (in stacks, gear, other single goods). Prints the
    /// comparison; with --alert, writes there one line per kind outside
    /// the thresholds (nothing when all is well). One overview per house,
    /// as the site asks.
    SalesCheck {
        /// The collection's folder (state and index .json.gz).
        #[arg(long)]
        from: PathBuf,
        /// Houses compared (those of the first check, 18 December 2026).
        #[arg(long, value_delimiter = ',', default_value = "eu-normal-alliance,eu-normal-horde,eu-normal-blackwater,eu-pvp-alliance")]
        houses: Vec<String>,
        /// Our units over the site's must stay within --low and --high.
        #[arg(long, default_value_t = 0.75)]
        low: f64,
        #[arg(long, default_value_t = 1.25)]
        high: f64,
        /// A kind is judged only with at least this many of the site's
        /// units.
        #[arg(long, default_value_t = 100)]
        min_units: u64,
        /// File the problems are written to, one a line (created only
        /// when there is one).
        #[arg(long)]
        alert: Option<PathBuf>,
        /// The site's overviews saved in this folder (`<key>.json`, e.g.
        /// eu-2-111.json) instead of downloaded: a check on saved data.
        #[arg(long)]
        overviews: Option<PathBuf>,
    },
    /// The reliability tables of the website's scorecard page (when the
    /// app says 80 %, how often it happens), worked out on the collection
    /// in --from by the engine's own tests: the 7-day forecast's bands on
    /// the history (walk-forward), the usual day of sales on the state's
    /// days, the gold goal's odds on simulated players; written to --out as
    /// reliability.json.gz. Also prints the check of the sales a day of
    /// items seen for a few hours drawn toward their category's, on the
    /// state's last hours of every house.
    Reliability {
        #[arg(long)]
        from: PathBuf,
        #[arg(long)]
        out: PathBuf,
        /// Simulated players of the goal's odds (0: none).
        #[arg(long, default_value_t = 3_000)]
        goal_players: usize,
    },
    /// Fictional data in the same files, to build the website without the
    /// API: invented items over six houses in two regions.
    #[command(hide = true)]
    Synthetic {
        #[arg(long)]
        out: PathBuf,
        #[arg(long, default_value_t = 300)]
        items: usize,
        #[arg(long, default_value_t = 30)]
        days: usize,
    },
}

struct RealClock {
    started: Instant,
    budget: Duration,
}

impl Clock for RealClock {
    fn now(&self) -> Timestamp {
        super::now()
    }
    fn sleep_ms(&self, ms: u64) {
        std::thread::sleep(Duration::from_millis(ms));
    }
    fn out_of_time(&self) -> bool {
        self.started.elapsed() >= self.budget
    }
}

pub fn run(cmd: &MarketData) -> Result<(), String> {
    match cmd {
        MarketData::Collect { out, regions, previous, max_lookups, max_icons, time_budget } => {
            let creds = super::credentials().ok_or("set BLIZZARD_CLIENT_ID and BLIZZARD_CLIENT_SECRET (the project's own Battle.net API client)")?;
            let regions = regions.iter().map(|r| r.parse::<Region>().map_err(|e| e.to_string())).collect::<Result<Vec<_>, _>>()?;
            let before = match previous {
                Some(dir) => read_previous(dir)?,
                None => Previous::default(),
            };
            let opts = CollectOptions { regions, max_lookups: *max_lookups, max_icons: *max_icons, ..CollectOptions::default() };
            let clock = RealClock { started: Instant::now(), budget: Duration::from_secs(*time_budget) };
            let http = UreqClient::new(USER_AGENT);
            let output = collect(&http, &creds, before, &opts, &clock).map_err(|e| e.to_string())?;
            for line in &output.report {
                println!("{line}");
            }
            if output.current.houses.is_empty() {
                return Err("no auction house could be read, and none was kept from an earlier run".into());
            }
            std::fs::create_dir_all(out).map_err(|e| format!("{}: {e}", out.display()))?;
            let sizes = [
                write_gz(&out.join(FILES[0]), &output.index)?,
                write_gz(&out.join(FILES[1]), &output.current)?,
                write_gz(&out.join(FILES[2]), &output.history)?,
                write_gz(&out.join(FILES[3]), &output.state)?,
            ];
            for (file, copy) in FILES[2..].iter().zip(COPIES) {
                std::fs::copy(out.join(file), out.join(copy)).map_err(|e| format!("{copy}: {e}"))?;
            }
            for (name, size) in FILES.iter().zip(sizes) {
                println!("{name}: {}", kib(size));
            }
            println!("{} houses, {} items named of {}", output.index.houses.len(), output.index.items.values().filter(|m| m.name.is_some()).count(), output.index.items.len());
        }
        MarketData::Relations { out, items_from, cache, previous, region } => {
            let region = region.parse::<Region>().map_err(|e| e.to_string())?;
            let http = UreqClient::new(USER_AGENT);
            let before: Option<crate::relations::Relations> = previous.as_ref().and_then(|d| read_gz(&d.join(RELATIONS)));
            let known = before.as_ref().map(|r| r.known_recipes()).unwrap_or_default();
            let recipes = match super::credentials() {
                Some(creds) => {
                    let clock = RealClock { started: Instant::now(), budget: Duration::from_secs(3_600) };
                    match capital_sources::recipes::fetch(&http, &creds, region, &known, &CollectOptions::default(), &clock) {
                        Ok(f) => {
                            for line in &f.report {
                                println!("{line}");
                            }
                            f.recipes
                        }
                        Err(e) => {
                            println!("recipes could not be read ({e}); the {} kept from the last run are used", known.len());
                            known
                        }
                    }
                }
                None => {
                    println!("no API client: the {} recipes kept from the last run are used", known.len());
                    known
                }
            };
            let world_http = UreqClient::new(capital_sources::eglink::USER_AGENT);
            let (files, fetched) = crate::relations::world_files(&world_http, cache)?;
            println!("world data: {} files, {fetched} downloaded now", files.len());
            let (world, build) = capital_engine::world::merge(&files);
            let items = match items_from {
                Some(dir) => Some(read_gz::<capital_sources::marketdata::Index>(&dir.join(FILES[0])).ok_or_else(|| format!("{}: no readable {}", dir.display(), FILES[0]))?.items.keys().copied().collect()),
                None => None,
            };
            let zones = capital_engine::atlas::english_names();
            let rel = crate::relations::build(&world, build, &recipes, &zones, items.as_ref(), capital_sources::marketdata::rfc3339(super::now()));
            std::fs::create_dir_all(out).map_err(|e| format!("{}: {e}", out.display()))?;
            let size = write_gz(&out.join(RELATIONS), &rel)?;
            println!(
                "{RELATIONS}: {} ({} recipes, {} items sold by merchants, {} with drops, {} with farming zones)",
                kib(size),
                rel.recipes.len(),
                rel.sold.len(),
                rel.drops.len(),
                rel.farm.len()
            );
        }
        MarketData::Guides { out, items_from, cache, recipes, houses } => {
            let index: capital_sources::marketdata::Index = read_gz(&items_from.join(FILES[0])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[0]))?;
            let current: capital_sources::marketdata::Current = read_gz(&items_from.join(FILES[1])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[1]))?;
            let history: Option<capital_sources::marketdata::History> = read_gz(&items_from.join(FILES[2]));
            let m = crate::guides::Market { index: &index, current: &current, history: history.as_ref() };
            let houses: Vec<&str> = if houses.is_empty() { crate::guides::MAIN_HOUSES.to_vec() } else { houses.iter().map(String::as_str).collect() };
            let world_http = UreqClient::new(capital_sources::eglink::USER_AGENT);
            let datasets: Vec<&str> = capital_sources::eglink::DATASETS.iter().copied().chain([capital_sources::eglink::ENCOUNTERS]).collect();
            let (files, fetched) = crate::relations::world_files_of(&world_http, cache, &datasets)?;
            println!("world data: {} files, {fetched} downloaded now", files.len());
            let (world, _) = capital_engine::world::merge(&files);
            let zones = capital_engine::atlas::english_names();
            let settings = capital_engine::Settings::default();
            let now = super::now();
            let updated = capital_sources::marketdata::rfc3339(now);
            std::fs::create_dir_all(out).map_err(|e| format!("{}: {e}", out.display()))?;
            // The recipe catalogue: a file, or Umbral Market's own only when
            // LEVELING_SOURCE=umbral says the site may publish paths worked
            // out on it; without it there is no path to work out (the last
            // file is kept).
            let catalogue = match recipes {
                Some(path) => std::fs::read(path).map_err(|e| format!("{}: {e}", path.display())).and_then(|b| capital_sources::umbral::parse_recipes(&b).map_err(|e| e.to_string())),
                None if std::env::var("LEVELING_SOURCE").as_deref() == Ok("umbral") => {
                    capital_sources::umbral::Umbral::new(&UreqClient::new(USER_AGENT)).fetch_recipes().map_err(|e| e.to_string())
                }
                None => Err("no recipe catalogue allowed for the site (set LEVELING_SOURCE=umbral to use Umbral Market's)".to_string()),
            };
            match catalogue {
                Ok(c) => {
                    let lv = crate::guides::leveling(&settings, &m, &houses, &c.skills, &world, &zones, updated.clone(), now);
                    let size = write_gz(&out.join(crate::guides::LEVELING), &lv)?;
                    println!("{}: {} ({} professions at {} houses, {} recipes in the catalogue)", crate::guides::LEVELING, kib(size), lv.professions.len(), lv.houses.len(), c.skills.len());
                }
                Err(e) => println!("{}: not written, the recipe catalogue could not be read ({e})", crate::guides::LEVELING),
            }
            let mut d = crate::guides::dungeons(&settings, &m, &houses, &world, &files, &zones, updated.clone(), now);
            // The Adventure Guide's pictures, with the project's API client
            // when there is one (kept a week in the cache).
            let guide = adventure_guide(cache, now);
            let pictured = crate::guides::attach_art(&mut d, &guide);
            let size = write_gz(&out.join(crate::guides::DUNGEONS), &d)?;
            println!(
                "{}: {} ({} dungeons and raids, {} with a boss counted, {} with the guide's picture)",
                crate::guides::DUNGEONS,
                kib(size),
                d.dungeons.len(),
                d.dungeons.iter().filter(|x| !x.bosses.is_empty()).count(),
                pictured
            );
            let f = crate::guides::farming(&settings, &m, &houses, &world, &zones, updated, now);
            let size = write_gz(&out.join(crate::guides::FARMING), &f)?;
            println!("{}: {} ({} houses, {} places)", crate::guides::FARMING, kib(size), f.houses.len(), f.houses_bands.values().map(|b| b.values().map(Vec::len).sum::<usize>()).sum::<usize>());
        }
        MarketData::Audit { items_from, cache, top, tsv, freeze, houses } => {
            let index: capital_sources::marketdata::Index = read_gz(&items_from.join(FILES[0])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[0]))?;
            let current: capital_sources::marketdata::Current = read_gz(&items_from.join(FILES[1])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[1]))?;
            let history: Option<capital_sources::marketdata::History> = read_gz(&items_from.join(FILES[2]));
            let m = crate::guides::Market { index: &index, current: &current, history: history.as_ref() };
            let world_http = UreqClient::new(capital_sources::eglink::USER_AGENT);
            let (files, _) = crate::relations::world_files_of(&world_http, cache, &capital_sources::eglink::DATASETS)?;
            let (world, _) = capital_engine::world::merge(&files);
            if let Some(dir) = freeze {
                let frozen = crate::audit::freeze(&m, &crate::audit::catalogue_offers(&world, super::now()), houses);
                std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
                write_gz(&dir.join(FILES[0]), &frozen.index)?;
                write_gz(&dir.join(FILES[1]), &frozen.current)?;
                write_gz(&dir.join(FILES[2]), &frozen.history)?;
                write_gz(&dir.join(crate::audit::OFFERS), &frozen.offers)?;
                println!("{} houses, {} items, {} offers frozen in {}", frozen.current.houses.len(), frozen.index.items.len(), frozen.offers.len(), dir.display());
                return Ok(());
            }
            let findings = crate::audit::audit(&capital_engine::Settings::default(), &m, &world, super::now());
            if *tsv {
                for f in &findings {
                    println!("{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}", f.house, f.kind, f.item_id, f.name, f.quantity, f.cost, f.profit, f.signs.join(","));
                }
            } else {
                print!("{}", crate::audit::report(&findings, *top));
            }
        }
        MarketData::Replay { items_from } => {
            let index: capital_sources::marketdata::Index = read_gz(&items_from.join(FILES[0])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[0]))?;
            let current: capital_sources::marketdata::Current = read_gz(&items_from.join(FILES[1])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[1]))?;
            let history: capital_sources::marketdata::History = read_gz(&items_from.join(FILES[2])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[2]))?;
            let m = crate::guides::Market { index: &index, current: &current, history: Some(&history) };
            print!("{}", crate::replay::report(&crate::replay::replay(&capital_engine::Settings::default(), &m)));
        }
        MarketData::Rivals { items_from, previous, out } => {
            let index: capital_sources::marketdata::Index = read_gz(&items_from.join(FILES[0])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[0]))?;
            let current: capital_sources::marketdata::Current = read_gz(&items_from.join(FILES[1])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[1]))?;
            let history: capital_sources::marketdata::History = read_gz(&items_from.join(FILES[2])).ok_or_else(|| format!("{}: no readable {}", items_from.display(), FILES[2]))?;
            let m = crate::guides::Market { index: &index, current: &current, history: Some(&history) };
            let settings = capital_engine::Settings::default();
            // The sales a day known then: those kept, and the days over
            // since. Files that are there and cannot be read, both of them,
            // stop here: they cannot be made again.
            let mut known = crate::rivals::Known::default();
            if let Some(dir) = previous.as_deref() {
                let there: Vec<_> = KNOWN.iter().map(|f| dir.join(f)).filter(|f| f.exists()).collect();
                let kept: Vec<crate::rivals::Known> = there.iter().filter_map(|f| read_gz(f)).collect();
                if kept.is_empty() && !there.is_empty() {
                    return Err(format!("{}: {} is not readable", dir.display(), KNOWN[0]));
                }
                if kept.len() < KNOWN.len() {
                    eprintln!("{} of the {} copies of the days kept", kept.len(), KNOWN.len());
                }
                kept.into_iter().for_each(|k| known.fill(k));
            }
            match read_gz::<capital_sources::marketdata::State>(&items_from.join(FILES[3])) {
                Some(state) => known.note(&state, &history.days, settings.flip_min_sold_per_day),
                None => eprintln!("{}: no readable {}, no day added", items_from.display(), FILES[3]),
            }
            if let Some(out) = out {
                for f in KNOWN {
                    println!("{f}: {} days, {} bytes", known.days.len(), write_gz(&out.join(f), &known)?);
                }
            }
            let r = crate::rivals::compare(&settings, &m, &known, capital_sources::marketdata::rfc3339(super::now())).ok_or("too few days of prices")?;
            print!("{}", crate::rivals::report(&r));
            if let Some(out) = out {
                let size = write_gz(&out.join(RIVALS), &r)?;
                println!("{RIVALS}: {size} bytes");
            }
        }
        MarketData::SalesCheck { from, houses, low, high, min_units, alert, overviews } => {
            use capital_sources::sales_check::{compare, report, Thresholds};
            use capital_sources::tk::{self, Tk};
            let state: capital_sources::marketdata::State = read_gz(&from.join(FILES[3])).ok_or_else(|| format!("{}: no readable {}", from.display(), FILES[3]))?;
            let index: capital_sources::marketdata::Index = read_gz(&from.join(FILES[0])).ok_or_else(|| format!("{}: no readable {}", from.display(), FILES[0]))?;
            // The site asks for a generic User-Agent.
            let http = UreqClient::new(tk::USER_AGENT);
            let site = Tk::new(&http);
            let markets = match overviews {
                Some(_) => Vec::new(),
                None => site.fetch_markets().map_err(|e| format!("auctionhouse.tk.gg: {e}"))?,
            };
            let map = capital_sources::houses::HouseMap::default();
            let mut checks = Vec::new();
            let mut problems = Vec::new();
            for house in houses {
                let Some(hs) = state.houses.get(house) else {
                    problems.push(format!("{house}: not in the collection's state"));
                    continue;
                };
                let Some(key) = crate::guides::market_key(house).and_then(|m| tk::market_key(&m, &map)) else {
                    problems.push(format!("{house}: no auctionhouse.tk.gg house"));
                    continue;
                };
                let snapshot = markets.iter().find(|m| m.key == key).and_then(|m| m.snapshot);
                let overview = match overviews {
                    Some(dir) => std::fs::read(dir.join(format!("{key}.json"))).map_err(|e| e.to_string()).and_then(|b| tk::parse_overview(&b, &key).map_err(|e| e.to_string())),
                    None => site.fetch_overview(&key, snapshot).map_err(|e| e.to_string()),
                };
                match overview {
                    Ok(o) => checks.push(compare(house, hs, &index, &o)),
                    Err(e) => problems.push(format!("{house} ({key}): auctionhouse.tk.gg could not be read ({e})")),
                }
            }
            let th = Thresholds { low: *low, high: *high, min_units: *min_units };
            let (lines, found) = report(&checks, &th);
            for line in &lines {
                println!("{line}");
            }
            problems.extend(found);
            if problems.is_empty() {
                println!("all kinds within {low:.2}-{high:.2}");
            } else {
                for p in &problems {
                    println!("problem: {p}");
                }
                if let Some(path) = alert {
                    std::fs::write(path, problems.join("\n") + "\n").map_err(|e| format!("{}: {e}", path.display()))?;
                }
            }
        }
        MarketData::Reliability { from, out, goal_players } => {
            let index: capital_sources::marketdata::Index = read_gz(&from.join(FILES[0])).ok_or_else(|| format!("{}: no readable {}", from.display(), FILES[0]))?;
            let current: Option<capital_sources::marketdata::Current> = read_gz(&from.join(FILES[1]));
            let history: Option<capital_sources::marketdata::History> = read_gz(&from.join(FILES[2]));
            let state: Option<capital_sources::marketdata::State> = read_gz(&from.join(FILES[3]));
            let report = crate::reliability::measure(&index, history.as_ref(), state.as_ref(), *goal_players, capital_sources::marketdata::rfc3339(super::now()));
            for line in crate::reliability::lines(&report) {
                println!("{line}");
            }
            if let (Some(current), Some(state)) = (&current, &state) {
                println!("Sales a day of items seen for a few hours, own against pooled toward the category (the state's last hours):");
                for (house, g) in crate::reliability::sales_pooling(&index, current, state) {
                    for r in &g.rows {
                        let ci = r.ratio_ci.map_or("-".to_string(), |(a, b)| format!("{a:.3}-{b:.3}"));
                        println!(
                            "  {house} {:>2} h: {} items, error own {:.3}, pooled {:.3}, ratio {:.3} ({ci}); no sale seen ({}): own {:.3}, pooled {:.3}",
                            r.hours,
                            r.items,
                            r.mae[0],
                            r.mae[1],
                            r.ratio.unwrap_or(f64::NAN),
                            r.zero_items,
                            r.zero_mae[0],
                            r.zero_mae[1]
                        );
                    }
                }
            }
            std::fs::create_dir_all(out).map_err(|e| format!("{}: {e}", out.display()))?;
            let size = write_gz(&out.join(crate::reliability::FILE), &report)?;
            println!("{}: {}", crate::reliability::FILE, kib(size));
        }
        MarketData::Synthetic { out, items, days } => {
            let (index, current, history) = synthetic(*items, *days, super::now());
            std::fs::create_dir_all(out).map_err(|e| format!("{}: {e}", out.display()))?;
            let sizes = [write_gz(&out.join(FILES[0]), &index)?, write_gz(&out.join(FILES[1]), &current)?, write_gz(&out.join(FILES[2]), &history)?];
            for (name, size) in FILES.iter().zip(sizes) {
                println!("{name}: {}", kib(size));
            }
        }
    }
    Ok(())
}

/// How long the Adventure Guide read from Blizzard's API is kept.
const GUIDE_DAYS: i64 = 7;

/// The game's Adventure Guide (dungeons and raids, with their pictures),
/// from the cache when read within [`GUIDE_DAYS`], else from Blizzard's API
/// with the project's client (BLIZZARD_CLIENT_ID / BLIZZARD_CLIENT_SECRET);
/// empty without one, or when the API does not answer (the last copy is
/// used then).
fn adventure_guide(cache: &Path, now: i64) -> Vec<capital_sources::journal::JournalInstance> {
    let path = cache.join("adventure-guide.json");
    // The guide with its pictures checked (a copy kept before the check had
    // no `checked` and is read again).
    #[derive(serde::Deserialize)]
    struct Kept {
        at: i64,
        checked: bool,
        guide: Vec<capital_sources::journal::JournalInstance>,
    }
    let kept: Option<Kept> = std::fs::read(&path).ok().and_then(|b| serde_json::from_slice(&b).ok()).filter(|k: &Kept| k.checked);
    if let Some(k) = &kept {
        if now - k.at < GUIDE_DAYS * 86_400 && !k.guide.is_empty() {
            return k.guide.clone();
        }
    }
    let http = UreqClient::new(USER_AGENT);
    let fresh = super::credentials().and_then(|creds| {
        let api = capital_sources::blizzard::Blizzard::new(&http, Region::Eu);
        let token = api.request_token(&creds, now).map_err(|e| println!("adventure guide: no token ({e})")).ok()?;
        api.journal(&token, "en_US").map_err(|e| println!("adventure guide: not read ({e})")).ok()
    });
    match fresh {
        Some(mut guide) if !guide.is_empty() => {
            use capital_sources::http::{HttpClient, HttpRequest, SMALL_BODY};
            let dropped = crate::guides::check_pictures(&mut guide, |url| {
                let answer = http.send(&HttpRequest::get(url).max_body(SMALL_BODY));
                answer.is_ok_and(|r| r.status == 200 && r.header("content-type").is_some_and(|c| c.starts_with("image/")))
            });
            println!("adventure guide: {} instances, {dropped} pictures not served by the image service", guide.len());
            if std::fs::create_dir_all(cache).is_ok() {
                if let Ok(json) = serde_json::to_vec(&serde_json::json!({ "at": now, "checked": true, "guide": &guide })) {
                    let _ = std::fs::write(&path, json);
                }
            }
            guide
        }
        _ => kept.map(|k| k.guide).unwrap_or_default(),
    }
}

/// The last run's files. An empty folder starts afresh. With any file in it
/// the history and the state must be there, or their second copies: without
/// them the run would start every price again from today, so it stops. The
/// names and the last prices are made again when missing.
fn read_previous(dir: &Path) -> Result<Previous, String> {
    fn read<T: DeserializeOwned>(path: PathBuf) -> Option<T> {
        let value = read_gz(&path);
        if value.is_none() {
            eprintln!("warning: {} is missing or could not be read", path.display());
        }
        value
    }
    fn must<T: DeserializeOwned>(dir: &Path, file: &str, copy: &str) -> Result<Option<T>, String> {
        read(dir.join(file)).or_else(|| read(dir.join(copy))).map(Some).ok_or_else(|| {
            format!("{} holds files of an earlier run, but neither {file} nor {copy} can be read: stopped, as the prices would start again from today (an empty folder starts afresh)", dir.display())
        })
    }
    let held = std::fs::read_dir(dir).is_ok_and(|files| files.flatten().any(|f| f.file_name().to_string_lossy().ends_with(".json.gz")));
    if !held {
        return Ok(Previous::default());
    }
    let mut before =
        Previous { index: read(dir.join(FILES[0])), current: read(dir.join(FILES[1])), history: must(dir, FILES[2], COPIES[0])?, state: must(dir, FILES[3], COPIES[1])? };
    if dir.join(OLDER).exists() {
        let older: Older = read_gz(&dir.join(OLDER)).ok_or_else(|| format!("{OLDER} could not be read"))?;
        let (prices, sales) = before.add_older(older.history, older.state);
        println!("{OLDER}: {prices} days of prices and {sales} of sales put back");
    }
    Ok(before)
}

/// [`OLDER`].
#[derive(serde::Deserialize)]
struct Older {
    history: History,
    state: State,
}

/// Writes `value` as compact gzip-compressed JSON, through a temporary file
/// so a reader never sees half a file. Returns the size written.
pub fn write_gz<T: Serialize>(path: &Path, value: &T) -> Result<u64, String> {
    let json = serde_json::to_vec(value).map_err(|e| e.to_string())?;
    let mut gz = GzEncoder::new(Vec::new(), Compression::best());
    gz.write_all(&json).map_err(|e| e.to_string())?;
    let bytes = gz.finish().map_err(|e| e.to_string())?;
    let tmp = path.with_extension("gz.tmp");
    std::fs::write(&tmp, &bytes).map_err(|e| format!("{}: {e}", tmp.display()))?;
    std::fs::rename(&tmp, path).map_err(|e| format!("{}: {e}", path.display()))?;
    Ok(bytes.len() as u64)
}

/// Reads a file written by [`write_gz`]; `None` when it is missing or not
/// readable.
pub fn read_gz<T: DeserializeOwned>(path: &Path) -> Option<T> {
    let file = std::fs::File::open(path).ok()?;
    let mut json = Vec::new();
    GzDecoder::new(file).read_to_end(&mut json).ok()?;
    serde_json::from_slice(&json).ok()
}

fn kib(bytes: u64) -> String {
    format!("{:.1} KiB", bytes as f64 / 1024.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_sources::marketdata::{Current, HouseState, Index};

    #[test]
    fn files_round_trip_compressed() {
        let dir = std::env::temp_dir().join(format!("capital-market-data-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let (index, current, history) = synthetic(20, 5, 1_796_688_000);
        write_gz(&dir.join(FILES[0]), &index).unwrap();
        write_gz(&dir.join(FILES[1]), &current).unwrap();
        let size = write_gz(&dir.join(FILES[2]), &history).unwrap();
        assert!(size > 0);
        // Gzip, not plain JSON.
        assert_eq!(&std::fs::read(dir.join(FILES[1])).unwrap()[..2], &[0x1f, 0x8b]);
        write_gz(&dir.join(FILES[3]), &State::default()).unwrap();
        let back = read_previous(&dir).unwrap();
        assert_eq!(back.index, Some(index));
        assert_eq!(back.current, Some(current));
        assert_eq!(back.history, Some(history));
        assert_eq!(back.state, Some(State::default()));
        assert!(read_gz::<Index>(&dir.join("missing.json.gz")).is_none());
        std::fs::write(dir.join("broken.json.gz"), b"not gzip").unwrap();
        assert!(read_gz::<State>(&dir.join("broken.json.gz")).is_none());
        assert!(read_gz::<Current>(&dir.join(FILES[2])).is_none(), "a history is not a current");
        let _: Option<History> = read_gz(&dir.join(FILES[2]));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// The four files gone from the release at once (1 January 2027): the
    /// next run stops, or goes on from the second copies.
    #[test]
    fn a_lost_history_is_never_started_again_in_silence() {
        let dir = std::env::temp_dir().join(format!("capital-market-lost-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        assert_eq!(read_previous(&dir.join("none")).unwrap().history, None, "no folder: afresh");
        assert_eq!(read_previous(&dir).unwrap().history, None, "an empty folder: afresh");
        std::fs::write(dir.join("economy.json.gz"), b"any").unwrap();
        let why = read_previous(&dir).unwrap_err();
        assert!(why.contains("history.json.gz") && why.contains("stopped"), "{why}");
        let (_, _, history) = synthetic(5, 5, 1_796_688_000);
        write_gz(&dir.join(COPIES[0]), &history).unwrap();
        assert!(read_previous(&dir).unwrap_err().contains("state.json.gz"));
        write_gz(&dir.join(COPIES[1]), &State::default()).unwrap();
        let back = read_previous(&dir).unwrap();
        assert_eq!((back.history, back.state, back.index), (Some(history.clone()), Some(State::default()), None));
        // A file cut short counts as lost: its copy is read.
        std::fs::write(dir.join(FILES[2]), b"\x1f\x8bcut").unwrap();
        assert_eq!(read_previous(&dir).unwrap().history, Some(history));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// An older copy put beside the files gives back the days they lack,
    /// and only those.
    #[test]
    fn days_lost_are_put_back_from_an_older_copy() {
        let dir = std::env::temp_dir().join(format!("capital-market-older-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let days = |d: &[&str]| d.iter().map(|d| d.to_string()).collect::<Vec<_>>();
        let house = |points: Vec<(u32, i64, i64, u64)>, id: u32| std::collections::BTreeMap::from([("eu-normal-alliance".to_string(), std::collections::BTreeMap::from([(id, points)]))]);
        let sold = |day: i64, n: u64| (day, 1.0, std::collections::BTreeMap::from([(7u32, (n, 1u32))]));
        let state = |days: Vec<_>| {
            let mut s = State::default();
            s.houses.insert("eu-normal-alliance".into(), HouseState { days, ..HouseState::default() });
            s
        };
        write_gz(&dir.join(FILES[2]), &History { days: days(&["2027-01-01", "2027-01-02"]), houses: house(vec![(0, 100, 90, 5), (1, 110, 95, 6)], 7) }).unwrap();
        write_gz(&dir.join(FILES[3]), &state(vec![sold(20_819, 40), sold(20_820, 41)])).unwrap();
        #[derive(Serialize)]
        struct Put {
            history: History,
            state: State,
        }
        let mut old = house(vec![(0, 60, 50, 1), (1, 70, 65, 2), (2, 1, 1, 1)], 7);
        old.get_mut("eu-normal-alliance").unwrap().insert(9, vec![(1, 5, 4, 3)]);
        let put = Put { history: History { days: days(&["2026-12-30", "2026-12-31", "2027-01-01"]), houses: old }, state: state(vec![sold(20_817, 30), sold(20_819, 1)]) };
        write_gz(&dir.join(OLDER), &put).unwrap();
        let back = read_previous(&dir).unwrap();
        let history = back.history.unwrap();
        assert_eq!(history.days, days(&["2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02"]));
        let items = &history.houses["eu-normal-alliance"];
        assert_eq!(items[&7], [(0, 60, 50, 1), (1, 70, 65, 2), (2, 100, 90, 5), (3, 110, 95, 6)], "a day already there is left as it is");
        assert_eq!(items[&9], [(1, 5, 4, 3)]);
        assert_eq!(back.state.unwrap().houses["eu-normal-alliance"].days, [sold(20_817, 30), sold(20_819, 40), sold(20_820, 41)]);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
