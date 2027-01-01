//! # capital-ffi
//!
//! The engine as a C-ABI library with generated bindings (UniFFI):
//! Swift for the macOS app today, C#/Kotlin/Python possible tomorrow with
//! the same Rust code. Every call is synchronous and thread-safe: the
//! front-end must call it off the main thread. Panics are caught by UniFFI
//! and surface as errors instead of crashing the app.

#![allow(clippy::too_many_arguments, clippy::type_complexity)]

use std::path::Path;
use std::str::FromStr;
use std::sync::Arc;

use capital_core::auctions::SourceKind;
use capital_core::crafting::CraftingParams;
use capital_core::fees::AuctionDuration;
use capital_core::ledger::EntryKind;
use capital_core::market::{House, MarketKey, Region};
use capital_core::pricing::SellStrategy;
use capital_engine::{Engine, EngineError, MarketSort, RefreshOutcome, SourcePreference};
use capital_sources::blizzard::Credentials;

mod dto;
mod plain;
pub use dto::*;
// The engine's language, for the Windows app's own messages (Rust only).
pub use capital_engine::i18n;

uniffi::setup_scaffolding!();

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum CapitalError {
    /// Bad input or state (message is user-facing).
    #[error("{message}")]
    Invalid { message: String },
    /// Battle.net rejected the credentials.
    #[error("{message}")]
    Authentication { message: String },
    /// Network, rate limit or provider failure.
    #[error("{message}")]
    Network { message: String },
    /// Local database or file system failure.
    #[error("{message}")]
    Storage { message: String },
}

impl From<EngineError> for CapitalError {
    fn from(e: EngineError) -> Self {
        use capital_sources::SourceError as S;
        let message = e.to_string();
        match e {
            EngineError::Source(S::Auth(_)) => CapitalError::Authentication { message },
            EngineError::Source(_) => CapitalError::Network { message },
            EngineError::Store(_) | EngineError::Io(_) => CapitalError::Storage { message },
            EngineError::Import(_) | EngineError::Invalid(_) => CapitalError::Invalid { message },
        }
    }
}

type Result<T> = std::result::Result<T, CapitalError>;

fn invalid(message: impl Into<String>) -> CapitalError {
    CapitalError::Invalid { message: message.into() }
}

fn now() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

fn market_key(m: &MarketId) -> Result<MarketKey> {
    let region = Region::from_str(&m.region).map_err(|e| invalid(e.to_string()))?;
    let house = House::from_str(&m.house).map_err(|e| invalid(e.to_string()))?;
    if m.ruleset.trim().is_empty() || m.ruleset.len() > 32 {
        return Err(invalid("invalid ruleset"));
    }
    Ok(MarketKey::new(region, &m.ruleset, house))
}

fn creds(c: BattleNetCredentials) -> Credentials {
    Credentials { client_id: c.client_id.trim().to_string(), client_secret: c.client_secret.trim().to_string() }
}

fn market_id(k: &MarketKey) -> MarketId {
    MarketId { region: k.region.as_str().into(), ruleset: k.ruleset.clone(), house: k.house.as_str().into() }
}

fn source_str(s: &SourceKind) -> String {
    s.as_str().to_string()
}

// ----------------------------------------------------------- free functions

/// `12g 34s 56c`.
#[uniffi::export]
pub fn format_money(copper: i64) -> String {
    capital_core::money::format_money(copper)
}

/// `1 234.56g`.
#[uniffi::export]
pub fn format_gold_compact(copper: i64) -> String {
    capital_core::money::format_gold_compact(copper)
}

/// Parses `12g 34s 56c`, `1.5g`, `1,5g`; a number with no coin is gold.
#[uniffi::export]
pub fn parse_money(text: String) -> Option<i64> {
    capital_core::money::parse_money(&text)
}

/// The system's language as the app reads it (the Mac app: the system's
/// preferred languages), for the settings' `auto`: the engine cannot read
/// it there. A language the engine does not speak is ignored.
#[uniffi::export]
pub fn set_system_language(code: String) {
    capital_engine::i18n::set_system_language(&code);
}

/// The computer's time zone, for the hours the engine writes: stretches of a
/// fixed offset from UTC, each from its moment (`at`, Unix seconds). At start,
/// before the first text, and when the zone changes; without it an hour is
/// written with "UTC".
#[uniffi::export]
pub fn set_clock(stretches: Vec<ClockStretch>) {
    capital_engine::clock::set_clock(stretches.into_iter().map(|s| (s.at, s.seconds)).collect());
}

/// The languages the engine speaks (`it`, `en`, then each catalogue's): the
/// pickers offer these and `auto`.
#[uniffi::export]
pub fn engine_languages() -> Vec<String> {
    capital_engine::i18n::languages().into_iter().map(String::from).collect()
}

#[uniffi::export]
pub fn engine_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

/// Notes this launch of `version` before the database at `database_path`
/// is opened (call it first thing): an update is seen here, the launches
/// that did not finish starting are counted, and whether to offer going
/// back to the previous version now is said. See
/// `capital_engine::rollback`.
#[uniffi::export]
pub fn launch_check(database_path: String, version: String) -> Result<LaunchCheckInfo> {
    Ok(capital_engine::rollback::launch(Path::new(&database_path), &version, now())?.into())
}

/// Going back to the previous version from the launch offer, without the
/// engine open: its installer or disk image `file_name` (kept, or
/// downloaded from its release and checked against the release's
/// SHA256SUMS) and the data set back when that version cannot read it as
/// it is. Returns the file to hand to the system.
#[uniffi::export]
pub fn go_back_without_engine(database_path: String, version: String, file_name: String) -> Result<String> {
    let http = capital_sources::http::UreqClient::new(capital_sources::USER_AGENT);
    Ok(capital_engine::rollback::go_back(Path::new(&database_path), &version, &file_name, &http, now())?.to_string_lossy().into_owned())
}

/// Data newer than this version reads (a newer version left it, and the
/// way back did not set it back): checked before opening it, with the
/// newest copy this version reads to put in place. `None`: the data opens.
#[uniffi::export]
pub fn newer_data(database_path: String) -> Result<Option<NewerDataInfo>> {
    Ok(capital_engine::rollback::newer_data(Path::new(&database_path))?.map(Into::into))
}

/// Puts the copy `name` (from `newer_data`) in place of data this version
/// cannot read; the data as it was stays in a copy of its own (returned).
#[uniffi::export]
pub fn put_back_readable_copy(database_path: String, name: String) -> Result<BackupEntryInfo> {
    Ok(capital_engine::rollback::put_back_readable_copy(Path::new(&database_path), &name, now())?.into())
}

/// The data does not open because its file is damaged: the newest copy
/// that is whole and that this version reads, to put in its place
/// (`replace_damaged_data`). `None`: no such copy is left.
#[uniffi::export]
pub fn copy_for_damaged_data(database_path: String) -> Option<BackupEntryInfo> {
    capital_engine::rollback::copy_for_damaged_data(Path::new(&database_path)).map(Into::into)
}

/// Puts the copy `name` (none: empty data) in place of data that is damaged
/// and does not open; the damaged file stays beside it, in the app's folder.
#[uniffi::export]
pub fn replace_damaged_data(database_path: String, name: Option<String>) -> Result<()> {
    Ok(capital_engine::rollback::replace_damaged_data(Path::new(&database_path), name.as_deref(), now())?)
}

/// A failure in plain words in `language` (`it`, `en`, a catalogue's code;
/// `auto` the system's): what happened and what to do, with the technical
/// text kept apart for the dialog's Details and bug reports (none when the
/// message is the app's own words already). `kind` is the error's
/// (`invalid`, `authentication`, `network`, `storage`; empty when it is
/// not the engine's), `message` its text, `doing` what was being done:
/// `refresh`, `import`, `export`, `install`, `settings`, `update`,
/// `battlenet`, or empty. Both apps say their failures through it.
#[uniffi::export]
pub fn plain_error(kind: String, message: String, doing: String, language: String) -> PlainErrorInfo {
    let language = if language == "auto" { capital_engine::i18n::system_language().to_string() } else { language };
    plain::plain(&kind, &message, &doing, &language)
}

/// The `_forever_` folder at its usual location, if present.
#[uniffi::export]
pub fn detect_wow_install() -> Option<String> {
    capital_engine::wow::detect_install().map(|p| p.display().to_string())
}

#[uniffi::export]
pub fn looks_like_wow_install(path: String) -> bool {
    capital_engine::wow::looks_like_install(Path::new(&path))
}

/// SavedVariables files of the addon, one per game account.
#[uniffi::export]
pub fn find_saved_variables(forever_root: String) -> Vec<String> {
    capital_engine::wow::find_saved_variables(Path::new(&forever_root)).into_iter().map(|p| p.display().to_string()).collect()
}

/// Installs or updates the addon bundled with the app.
#[uniffi::export]
pub fn install_addon(source_dir: String, forever_root: String) -> Result<AddonInstallResult> {
    let r = capital_engine::wow::install_addon(Path::new(&source_dir), Path::new(&forever_root))?;
    Ok(AddonInstallResult { path: r.path, files: r.files, replaced_previous: r.replaced_previous, restart_game: r.restart_game })
}

/// The installed addon against the bundled one: `missing`, `outdated`,
/// `world_missing` (the addon is the app's, the world catalogue the app
/// carries beside it is not installed: an update puts it in) or `current`.
#[uniffi::export]
pub fn addon_state(source_dir: String, forever_root: String) -> String {
    capital_engine::wow::addon_state(Path::new(&source_dir), Path::new(&forever_root)).as_str().to_string()
}

/// The redirect URL to register on the Battle.net API client for the
/// account link.
#[uniffi::export]
pub fn battlenet_redirect_uri() -> String {
    capital_engine::battlenet::redirect_uri()
}

/// Whether a URL is a Discord webhook or an ntfy.sh topic the app accepts.
#[uniffi::export]
pub fn notification_channel_valid(url: String) -> bool {
    capital_sources::notify::Channel::parse(&url).is_ok()
}

/// Validates Battle.net credentials locally (format only, no network).
#[uniffi::export]
pub fn credentials_look_valid(credentials: BattleNetCredentials) -> bool {
    Credentials { client_id: credentials.client_id, client_secret: credentials.client_secret }.validate().is_ok()
}

// ------------------------------------------------------------------ engine

/// How long after the last question what is kept for the pages goes, and how
/// often that is looked at.
const REST_AFTER: std::time::Duration = std::time::Duration::from_secs(180);
const REST_EVERY: std::time::Duration = std::time::Duration::from_secs(60);

#[derive(uniffi::Object)]
pub struct AzerothEngine {
    inner: Engine,
}

#[uniffi::export]
impl AzerothEngine {
    /// Opens (or creates) the database file.
    #[uniffi::constructor]
    pub fn open(database_path: String) -> Result<Arc<Self>> {
        let engine = Arc::new(AzerothEngine { inner: Engine::open(Path::new(&database_path))? });
        // (Opening reads no more than the file's first page. Settings that
        // cannot be read leave no page to put a copy back from: said here,
        // where the apps offer it.)
        engine.inner.settings()?;
        // What the pages asked for is freed once nobody has for a while (the
        // thread ends with the engine).
        let weak = Arc::downgrade(&engine);
        let tidy = move || loop {
            std::thread::sleep(REST_EVERY);
            match weak.upgrade() {
                Some(e) => e.inner.rest(REST_AFTER),
                None => return,
            }
        };
        std::thread::Builder::new().name("rest".into()).spawn(tidy).ok();
        Ok(engine)
    }

    // ------------------------------------------------------------ settings

    pub fn settings(&self) -> Result<AppSettings> {
        let s = self.inner.settings()?;
        Ok(AppSettings {
            region: s.region.as_str().into(),
            ruleset: s.ruleset.clone(),
            house: s.house.as_str().into(),
            source: match s.source {
                SourcePreference::Auto => "auto",
                SourcePreference::Blizzard => "blizzard",
                SourcePreference::Umbral => "umbral",
            }
            .into(),
            sell_strategy: match s.sell_strategy {
                SellStrategy::Conservative => "conservative",
                SellStrategy::UndercutMin => "undercut_min",
                SellStrategy::MarketValue => "market_value",
            }
            .into(),
            listing_duration: match s.crafting.duration {
                AuctionDuration::Short => "short",
                AuctionDuration::Medium => "medium",
                AuctionDuration::Long => "long",
            }
            .into(),
            market_share: s.market_share,
            planner_reserve: s.planner_reserve,
            planner_max_crafts: s.planner_max_crafts,
            flip_min_discount: s.flip_min_discount,
            flip_min_sold_per_day: s.flip_min_sold_per_day,
            score_margin: s.cross_weights.margin,
            score_daily_return: s.cross_weights.daily_return,
            score_liquidity: s.cross_weights.liquidity,
            score_confidence: s.cross_weights.confidence,
            score_time: s.cross_weights.time,
            score_stability: s.cross_weights.stability,
            score_room: s.cross_weights.room,
            faction_cut_bps: s.fees_faction.cut_bps,
            neutral_cut_bps: s.fees_neutral.cut_bps,
            faction_deposit_bps: s.fees_faction.deposit_bps.to_vec(),
            neutral_deposit_bps: s.fees_neutral.deposit_bps.to_vec(),
            wow_path: s.wow_path.clone(),
            refresh_interval_minutes: s.refresh_interval_minutes,
            history_days: s.history_days,
            notifications: s.notifications,
            language: s.language_choice().to_string(),
            terms_acknowledged: s.terms_acknowledged,
            sessions_per_day: s.sessions_per_day,
            risk_profile: s.risk_profile.clone(),
            time_choice: s.time_choice.clone(),
            goal_gold: s.goal_gold,
            goal_deadline: s.goal_deadline,
            tk_sales: s.tk_sales,
            detail_mode: s.detail_mode.clone(),
        })
    }

    pub fn save_settings(&self, settings: AppSettings) -> Result<()> {
        let mut s = self.inner.settings()?;
        s.region = Region::from_str(&settings.region).map_err(|e| invalid(e.to_string()))?;
        s.ruleset = settings.ruleset;
        s.house = House::from_str(&settings.house).map_err(|e| invalid(e.to_string()))?;
        s.source = match settings.source.as_str() {
            "auto" => SourcePreference::Auto,
            "blizzard" => SourcePreference::Blizzard,
            "umbral" => SourcePreference::Umbral,
            other => return Err(invalid(format!("unknown source `{other}`"))),
        };
        s.sell_strategy = match settings.sell_strategy.as_str() {
            "conservative" => SellStrategy::Conservative,
            "undercut_min" => SellStrategy::UndercutMin,
            "market_value" => SellStrategy::MarketValue,
            other => return Err(invalid(format!("unknown sell strategy `{other}`"))),
        };
        let duration = match settings.listing_duration.as_str() {
            "short" => AuctionDuration::Short,
            "medium" => AuctionDuration::Medium,
            "long" => AuctionDuration::Long,
            other => return Err(invalid(format!("unknown duration `{other}`"))),
        };
        s.crafting = CraftingParams { duration, market_share: settings.market_share };
        s.market_share = settings.market_share;
        s.planner_reserve = settings.planner_reserve;
        s.planner_max_crafts = settings.planner_max_crafts.clamp(1, 10_000);
        s.flip_min_discount = settings.flip_min_discount;
        s.flip_min_sold_per_day = settings.flip_min_sold_per_day.max(0.0);
        s.cross_weights = capital_core::cross::Weights {
            margin: settings.score_margin,
            daily_return: settings.score_daily_return,
            liquidity: settings.score_liquidity,
            confidence: settings.score_confidence,
            time: settings.score_time,
            stability: settings.score_stability,
            room: settings.score_room,
        };
        s.fees_faction.cut_bps = settings.faction_cut_bps;
        s.fees_neutral.cut_bps = settings.neutral_cut_bps;
        let three = |v: &[u32]| -> Result<[u32; 3]> { v.try_into().map_err(|_| invalid("three deposit rates are required")) };
        s.fees_faction.deposit_bps = three(&settings.faction_deposit_bps)?;
        s.fees_neutral.deposit_bps = three(&settings.neutral_deposit_bps)?;
        s.wow_path = settings.wow_path.filter(|p| !p.trim().is_empty());
        s.refresh_interval_minutes = settings.refresh_interval_minutes;
        s.history_days = settings.history_days;
        s.notifications = settings.notifications;
        // `auto` follows the system's language.
        s.set_language(&settings.language);
        s.terms_acknowledged = settings.terms_acknowledged;
        s.sessions_per_day = settings.sessions_per_day.min(3);
        s.tk_sales = settings.tk_sales;
        // A choice, never a number: an unknown value keeps the one saved.
        if capital_engine::settings_choices::RISK_PROFILES.contains(&settings.risk_profile.as_str()) {
            s.risk_profile = settings.risk_profile;
        }
        if capital_engine::settings_choices::TIME_CHOICES.contains(&settings.time_choice.as_str()) {
            s.time_choice = settings.time_choice;
        }
        if capital_engine::settings_choices::DETAIL_MODES.contains(&settings.detail_mode.as_str()) {
            s.detail_mode = settings.detail_mode;
        }
        // The goal: both or neither.
        match (settings.goal_gold.filter(|g| *g > 0), settings.goal_deadline.filter(|d| *d > 0)) {
            (Some(g), Some(d)) => {
                s.goal_gold = Some(g);
                s.goal_deadline = Some(d);
            }
            _ => {
                s.goal_gold = None;
                s.goal_deadline = None;
            }
        }
        self.inner.save_settings(&s)?;
        Ok(())
    }

    pub fn active_market(&self) -> Result<MarketId> {
        Ok(market_id(&self.inner.active_market()?))
    }

    /// Rulesets known to the house map (`normal`, `pvp`, `rp`, `rp-pvp`).
    pub fn rulesets(&self) -> Result<Vec<String>> {
        Ok(self.inner.settings()?.house_map.rulesets.iter().map(|r| r.ruleset.clone()).collect())
    }

    // ---------------------------------------------------------------- data

    pub fn refresh_market(&self, market: MarketId, credentials: Option<BattleNetCredentials>, force: bool) -> Result<RefreshResult> {
        let key = market_key(&market)?;
        let creds = credentials.map(creds);
        let r = self.inner.refresh_market(&key, creds.as_ref(), now(), force)?;
        let (outcome, next) = match r.outcome {
            RefreshOutcome::Updated => ("updated", None),
            RefreshOutcome::NotModified => ("not_modified", None),
            RefreshOutcome::Throttled { next_allowed_at } => ("throttled", Some(next_allowed_at)),
        };
        Ok(RefreshResult {
            market: r.market,
            source: source_str(&r.source),
            outcome: outcome.into(),
            next_allowed_at: next,
            taken_at: r.taken_at,
            quotes: r.quotes,
            items_learned: r.items_learned,
            sales_items: r.sales_items,
        })
    }

    /// Downloads the other houses of the market's region and ruleset (each
    /// at most as often as its own house; their daily history once a day):
    /// what the comparison between houses needs. Returns the houses updated;
    /// one that fails leaves the others.
    pub fn refresh_other_houses(&self, market: MarketId) -> Result<u32> {
        Ok(self.inner.refresh_other_houses(&market_key(&market)?, now()))
    }

    /// The houses of the market's region and ruleset compared for a
    /// character (the one asked for, or the market's own): each at a
    /// glance, the trades that pay with every cost, the character's gold
    /// over those it can make, and where to sell what it holds.
    pub fn cross_market(&self, market: MarketId, character_id: Option<String>) -> Result<CrossMarket> {
        Ok(self.inner.cross_market(&market_key(&market)?, character_id.as_deref(), now())?.into())
    }

    /// One item in every house of the market's region and ruleset.
    pub fn cross_item(&self, market: MarketId, item_id: u32, character_id: Option<String>) -> Result<Option<CrossItem>> {
        Ok(self.inner.cross_item(&market_key(&market)?, item_id, character_id.as_deref(), now())?.map(CrossItem::from))
    }

    /// Community recipe catalogue, the event calendar and the world
    /// catalogue (each daily).
    pub fn refresh_recipes(&self, force: bool) -> Result<u32> {
        // A calendar that cannot be fetched leaves the one in use.
        let _ = self.inner.refresh_calendar(now(), force);
        // Likewise the world catalogue (its index once a day, then only the
        // files that changed).
        let _ = self.inner.refresh_world(now(), force);
        Ok(self.inner.refresh_recipes(now(), force)?)
    }

    /// Downloads the world catalogue now when due (or `force`): returns the
    /// files downloaded.
    pub fn refresh_world(&self, force: bool) -> Result<u32> {
        Ok(self.inner.refresh_world(now(), force)?)
    }

    /// What the world catalogue holds, its age and its credit line.
    pub fn world_status(&self) -> Result<WorldStatusDto> {
        Ok(self.inner.world_status()?.into())
    }

    /// Where an item is found: merchants (the catalogue's and those the
    /// characters saw), what drops it with its chance, recipes making it.
    pub fn where_to_find(&self, market: MarketId, item_id: u32) -> Result<WhereToFindDto> {
        Ok(self.inner.where_to_find(&market_key(&market)?, item_id, now())?.into())
    }

    /// Where a character (the one asked for, else the one played last)
    /// makes the most a kill at the market's prices.
    pub fn farm_index(&self, market: MarketId, character_id: Option<String>) -> Result<FarmIndexDto> {
        Ok(self.inner.farm_index(&market_key(&market)?, character_id.as_deref(), now())?.into())
    }

    /// The Vendor Flipping page: the last in-game scan's listings under
    /// the merchant's price (worked out again with the addon's rules), the
    /// plan with the character's gold, the record and its numbers.
    pub fn vendor_flip_view(&self) -> Result<VendorFlipDto> {
        Ok(self.inner.vendor_flip_view(now())?.into())
    }

    /// The Services page: the enchanting services of a character (every
    /// character's with none) and the requests the addon heard in chat,
    /// with each formula's price at the market's house.
    pub fn services_view(&self, market: MarketId, character_id: Option<String>) -> Result<ServicesDto> {
        Ok(self.inner.services_view(&market_key(&market)?, character_id.as_deref(), now())?.into())
    }

    /// Daily price history backfill for charts and forecasts (daily).
    pub fn backfill_history(&self, market: MarketId, force: bool) -> Result<u32> {
        Ok(self.inner.backfill_history(&market_key(&market)?, now(), force)?)
    }

    pub fn import_saved_variables_file(&self, path: String) -> Result<ImportResult> {
        Ok(import_result(self.inner.import_saved_variables_file(Path::new(&path), now())?))
    }

    pub fn import_from_game_folder(&self, forever_root: String) -> Result<ImportResult> {
        Ok(import_result(self.inner.import_from_game_folder(Path::new(&forever_root), now())?))
    }

    /// Writes `Data/AppData.lua` for the addon (prices for tooltips,
    /// shopping list, routes for TomTom).
    pub fn export_addon_data(&self, forever_root: String, market: MarketId, character_id: Option<String>, zones: Vec<String>) -> Result<AddonExportResult> {
        let r = self.inner.export_addon_data(Path::new(&forever_root), &market_key(&market)?, character_id.as_deref(), &zones, now())?;
        Ok(AddonExportResult { path: r.path, priced_items: r.priced_items, shopping_lines: r.shopping_lines, routes: r.routes, bytes: r.bytes })
    }

    /// Fills an empty database with fictional demo data.
    pub fn seed_demo(&self) -> Result<()> {
        Ok(self.inner.seed_demo(now())?)
    }

    pub fn maintenance(&self) -> Result<u64> {
        Ok(self.inner.maintenance(now())? as u64)
    }

    pub fn database_stats(&self) -> Result<Vec<TableCount>> {
        Ok(self.inner.database_stats()?.into_iter().map(|(table, rows)| TableCount { table, rows }).collect())
    }

    /// Drops the cached Battle.net token (after credentials change).
    pub fn clear_session(&self) {
        self.inner.clear_session();
    }

    // ------------------------------------------------------------ terminal

    /// Profession cooldowns of every character, ready ones first.
    pub fn cooldowns(&self, market: MarketId) -> Result<Vec<CooldownInfo>> {
        Ok(self.inner.cooldowns(&market_key(&market)?, now())?.into_iter().map(Into::into).collect())
    }

    /// Gold earned since `day_start` (local midnight, Unix seconds).
    pub fn gold_today(&self, day_start: i64) -> Result<GoldTodayInfo> {
        let n = now();
        Ok(self.inner.gold_today(day_start.clamp(n - 2 * 86_400, n), n)?.into())
    }

    /// The best use of every material owned by the characters of the
    /// market (bags, banks, mail): craft, sell, vendor or keep.
    pub fn stock_advice(&self, market: MarketId) -> Result<Vec<StockAdviceInfo>> {
        Ok(self.inner.stock_advice(&market_key(&market)?, now())?.into_iter().map(Into::into).collect())
    }

    /// The faction house of the character played last, if the addon saw one.
    pub fn last_played_market(&self) -> Result<Option<MarketId>> {
        Ok(self.inner.last_played_market()?.map(|k| market_id(&k)))
    }

    /// The market follows the character played: asked after a save of the
    /// game is read, it moves the settings to the character's own house when
    /// they play one of another house, and says which. A market the player
    /// chooses stays until then.
    pub fn follow_played_market(&self) -> Result<Option<MarketId>> {
        Ok(self.inner.follow_played_market()?.map(|k| market_id(&k)))
    }

    /// The addon's self-test (`/ac selftest`) and the errors it caught, as of
    /// the last import.
    pub fn addon_diagnostics(&self) -> Result<Option<AddonDiagnosticsInfo>> {
        Ok(self.inner.addon_diagnostics()?.map(|d| AddonDiagnosticsInfo {
            errors: d
                .errors
                .iter()
                .map(|e| AddonErrorInfo { at: e.at, message: e.message.clone(), count: e.count, version: e.version.clone(), older: d.older(e) })
                .collect(),
            selftest_at: d.selftest_at,
            addon_build: d.addon_build,
            passed: d.passed,
            total: d.total,
            checks: d.checks.into_iter().map(|(name, ok, detail)| AddonCheckInfo { name, ok, detail }).collect(),
            notes: d.notes,
            perf_at: d.perf.as_ref().and_then(|p| p.at),
            perf_lines: d.perf.as_ref().map(capital_engine::diagnostics::perf_lines).unwrap_or_default(),
            coexist: d.coexist,
        }))
    }

    /// Logs an error the app met, for the diagnostics (the last 30 kept).
    pub fn log_error(&self, message: String) -> Result<()> {
        Ok(self.inner.log_error(&message, now())?)
    }

    /// The diagnostics to attach to a report, as text: versions, system,
    /// settings, the store's counts, the last downloads and errors, the
    /// market data's freshness, the addon's self-test and `/ac perf`. No
    /// secret and nothing personal: `context.secrets` are taken out, never
    /// written; names and folders become placeholders.
    pub fn diagnostics_report(&self, context: DiagnosticsContextInfo) -> Result<String> {
        let ctx = capital_engine::diagnostics::DiagnosticsContext {
            app_version: context.app_version,
            app_build: context.app_build,
            platform: context.platform,
            addon_state: context.addon_state,
            last_game_sync: context.last_game_sync,
            secrets: context.secrets,
        };
        Ok(self.inner.diagnostics_report(&ctx, now())?)
    }

    /// The copies of the database kept beside it (`backups/`, the last
    /// seven), newest first.
    pub fn backups(&self) -> Vec<BackupEntryInfo> {
        self.inner.backups().into_iter().map(Into::into).collect()
    }

    /// Copies the database now.
    pub fn backup_now(&self) -> Result<Option<BackupEntryInfo>> {
        Ok(self.inner.backup_now(now())?.map(Into::into))
    }

    /// Puts the copy `name` back in place of the data and opens the
    /// database again on it; the data as it was is copied first (returned:
    /// the way back).
    pub fn restore_backup(&self, name: String) -> Result<Option<BackupEntryInfo>> {
        Ok(self.inner.restore_backup(&name, now())?.map(Into::into))
    }

    /// A character's gear, talents, stats and the auction house upgrades
    /// within `budget` (default: the character's gold). Without
    /// `character_id`, the character played last.
    pub fn character_sheet(&self, market: MarketId, character_id: Option<String>, budget: Option<i64>) -> Result<Option<CharacterSheetInfo>> {
        Ok(self.inner.character_sheet(&market_key(&market)?, character_id.as_deref(), budget, None, now())?.map(Into::into))
    }

    /// The role a character's gear is weighed for (`strength`, `agility`,
    /// `ranged`, `tank`, `caster`, `healer`); `None` reads it from the
    /// specialization and the worn gear again. The addon's tooltip follows
    /// at the next export.
    pub fn set_character_role(&self, character_id: String, role: Option<String>) -> Result<()> {
        Ok(self.inner.set_character_role(&character_id, role.as_deref())?)
    }

    /// Gold of all characters over the last `days` days.
    pub fn gold_history(&self, days: u32) -> Result<Vec<MoneyPoint>> {
        let n = now();
        Ok(self
            .inner
            .gold_history(n - i64::from(days.clamp(1, 400)) * 86_400, n, 240)?
            .into_iter()
            .map(|(at, copper)| MoneyPoint { at, copper })
            .collect())
    }

    pub fn market_trend(&self, market: MarketId) -> Result<MarketTrendInfo> {
        Ok(self.inner.market_trend(&market_key(&market)?, now())?.into())
    }

    /// Every reference price of an item (live book, medians, other houses,
    /// vendor).
    pub fn price_references(&self, market: MarketId, item_id: u32) -> Result<Vec<PriceRefInfo>> {
        Ok(self
            .inner
            .price_references(&market_key(&market)?, item_id, now())?
            .into_iter()
            .map(|r| PriceRefInfo { kind: r.kind, value: r.value })
            .collect())
    }

    /// Demand by player level, inferred from what the market buys, and the
    /// materials it moves.
    pub fn demand(&self, market: MarketId) -> Result<DemandInfo> {
        Ok(self.inner.demand_view(&market_key(&market)?, now())?.into())
    }

    // -------------------------------------------------------- notifications

    /// Sends new alerts of the market to the player's channels (Discord
    /// webhook, ntfy.sh topic), each alert at most every 12 hours.
    pub fn push_alerts(&self, market: MarketId, channel_urls: Vec<String>) -> Result<PushResult> {
        let r = self.inner.push_alerts(&market_key(&market)?, &channel_urls, now())?;
        Ok(PushResult { sent: r.sent, skipped: r.skipped, channels: r.channels, errors: r.errors })
    }

    /// Sends a test message to one channel.
    pub fn test_notification_channel(&self, url: String) -> Result<()> {
        Ok(self.inner.test_channel(&url)?)
    }

    // ------------------------------------------------------ Battle.net link

    /// Starts the Battle.net account link: returns the login URL to open in
    /// the browser. Then call `complete_battlenet_link`.
    pub fn begin_battlenet_link(&self, region: String, credentials: BattleNetCredentials) -> Result<String> {
        let region = Region::from_str(&region).map_err(|e| invalid(e.to_string()))?;
        Ok(self.inner.begin_battlenet_link(region, &creds(credentials))?)
    }

    /// Waits for the browser to return from Battle.net (blocking, up to
    /// `timeout_secs`), then imports every character of the account.
    pub fn complete_battlenet_link(&self, timeout_secs: u32) -> Result<ProfileSync> {
        let timeout = std::time::Duration::from_secs(u64::from(timeout_secs.clamp(10, 900)));
        Ok(self.inner.complete_battlenet_link(timeout, now())?.into())
    }

    pub fn cancel_battlenet_link(&self) {
        self.inner.cancel_battlenet_link();
    }

    /// Refreshes the Battle.net profiles of the known characters (no
    /// login). Without `force`, at most every six hours; `None` if skipped.
    pub fn sync_profiles(&self, region: String, credentials: BattleNetCredentials, force: bool) -> Result<Option<ProfileSync>> {
        let region = Region::from_str(&region).map_err(|e| invalid(e.to_string()))?;
        let c = creds(credentials);
        if force {
            Ok(Some(self.inner.sync_profiles(region, &c, now())?.into()))
        } else {
            Ok(self.inner.sync_profiles_if_due(region, &c, now())?.map(Into::into))
        }
    }

    // --------------------------------------------------------------- views

    pub fn dashboard(&self, market: MarketId) -> Result<Dashboard> {
        let d = self.inner.dashboard(&market_key(&market)?, now())?;
        Ok(Dashboard {
            market: d.market,
            source: d.source.as_ref().map(source_str),
            attribution: d.attribution,
            snapshot_at: d.snapshot_at,
            quote_count: d.quote_count,
            gold: d.gold,
            goods_market_value: d.goods_market_value,
            goods_liquidation_value: d.goods_liquidation_value,
            net_flow_7d: d.net_flow_7d,
            net_flow_30d: d.net_flow_30d,
            top_crafts: d.top_crafts.iter().map(Craft::from).collect(),
            top_flips: d.top_flips.iter().map(Flip::from).collect(),
            alerts: d.alerts.iter().map(AlertItem::from).collect(),
            characters: d.characters.iter().map(CharacterSummary::from).collect(),
            recipe_count: d.recipe_count,
            history_days: d.history_days,
        })
    }

    /// `sort`: `quantity`, `velocity`, `turnover`, `change`, `name`, `price`.
    /// `category`: one of the table's `categories`, or empty for all;
    /// `liquid_only`: items selling at least once a day.
    pub fn market_table(&self, market: MarketId, query: String, sort: String, limit: u32, category: String, liquid_only: bool) -> Result<MarketTable> {
        let sort = match sort.as_str() {
            "velocity" => MarketSort::Velocity,
            "turnover" => MarketSort::Turnover,
            "change" => MarketSort::Change,
            "name" => MarketSort::Name,
            "price" => MarketSort::Price,
            _ => MarketSort::Quantity,
        };
        if query.len() > 100 {
            return Err(invalid("search text too long"));
        }
        if category.len() > 100 {
            return Err(invalid("category too long"));
        }
        let filter = capital_engine::MarketFilter { category, liquid_only };
        let t = self.inner.market_table_filtered(&market_key(&market)?, &query, &filter, sort, limit, now())?;
        Ok(MarketTable {
            market: t.market,
            source: t.source.as_ref().map(source_str),
            attribution: t.attribution,
            taken_at: t.taken_at,
            total_items: t.total_items,
            rows: t
                .rows
                .into_iter()
                .map(|r| MarketRow {
                    item_id: r.item_id,
                    name: r.name,
                    quality: r.quality,
                    icon: r.icon,
                    min_buyout: r.min_buyout,
                    market_value: r.market_value,
                    median: r.median,
                    quantity: r.quantity,
                    auctions: r.auctions,
                    sold_per_day: r.sold_per_day,
                    change_24h: r.change_24h,
                    sparkline: r.sparkline,
                    watched: r.watched,
                    liquidity: LiquidityInfo::from(&r.liquidity),
                    category: r.category,
                })
                .collect(),
            categories: t.categories,
        })
    }

    pub fn item_detail(&self, market: MarketId, item_id: u32) -> Result<ItemDetail> {
        let key = market_key(&market)?;
        let d = self.inner.item_detail(&key, item_id, now())?;
        // The turnover of the item, with its liquidity at the player's price
        // (sales an hour, undercuts, hours at the front, the length to post).
        let at_price = self.inner.item_liquidity(&key, item_id, None, now())?.map(LiquidityInfo::from);
        let liquidity = match (d.liquidity.as_ref().map(LiquidityInfo::from), at_price) {
            (Some(base), Some(p)) => Some(LiquidityInfo { sold_per_day: base.sold_per_day, turnover_per_day: base.turnover_per_day, days_of_supply: base.days_of_supply, grade: base.grade, ..p }),
            (base, p) => base.or(p),
        };
        Ok(ItemDetail {
            item: ItemInfo::from(&d.item),
            market: d.market,
            quote: d.quote.as_ref().map(Quote::from),
            liquidity,
            history: d
                .history
                .iter()
                .map(|h| HistoryPoint { at: h.at, min_buyout: h.min_buyout, market_value: h.market_value, quantity: h.quantity })
                .collect(),
            stats_14d: d.stats_14d.as_ref().map(SeriesSummary::from),
            forecast_24h: d.forecast_24h.as_ref().map(PriceForecast::from),
            forecast_7d: d.forecast_7d.as_ref().map(PriceForecast::from),
            half_life_hours: d.half_life_hours,
            crafted_by: d.crafted_by.iter().map(Craft::from).collect(),
            used_in: d.used_in,
            holdings: d
                .holdings
                .iter()
                .map(|h| HoldingLine { character: h.character.clone(), location: h.location.as_str().into(), quantity: h.quantity })
                .collect(),
            watched: d.watch.is_some(),
            alert_below: d.watch.as_ref().and_then(|w| w.alert_below),
            alert_above: d.watch.as_ref().and_then(|w| w.alert_above),
            source_url: d.source_url,
            expected_price_1d: d.expected_price_1d,
            expected_price_3d: d.expected_price_3d,
            disenchant: d.disenchant.as_ref().map(DisenchantInfo::from),
            price_level: d.price_level,
            sales_week: d.sales_week.as_ref().map(SalesWeek::from),
            market_reset: d.market_reset.as_ref().map(MarketResetInfo::from),
            moved: d.moved.as_ref().map(MoveInfo::from),
            quest: d.quest,
        })
    }

    /// The liquidity of an item at the player's price and quantity: sales
    /// an hour, undercuts, hours at the front, the hours a lot takes and
    /// the length of auction to post it for. `quantity`: the lot (a tenth
    /// of a day's sales when none).
    pub fn item_liquidity(&self, market: MarketId, item_id: u32, quantity: Option<u64>) -> Result<Option<LiquidityInfo>> {
        Ok(self.inner.item_liquidity(&market_key(&market)?, item_id, quantity, now())?.map(LiquidityInfo::from))
    }

    /// The record of the player's own results over the last 30 days:
    /// auctions by length, the words of the app against what happened.
    pub fn track_record(&self) -> Result<TrackRecordInfo> {
        Ok(self.inner.track_record(now())?.into())
    }

    /// The lives of a house's auctions from the hourly Battle.net scans
    /// (Settings › Data): what is kept, how the player's auctions are found
    /// in the scans, and whether the chances from real auctions passed
    /// their test, with the reason in the app's language.
    pub fn auction_lives(&self, market: MarketId) -> Result<AuctionLivesInfo> {
        Ok(self.inner.lives_state(&market_key(&market)?, now())?.into())
    }

    /// The player's auctions the hourly scans saw go in the last seven
    /// days while the player was not in game (the record's "while you were
    /// away"), newest first. Those that went while the player played are
    /// left out: the game itself told the addon how they ended.
    pub fn away_auctions(&self) -> Result<Vec<AwayAuctionInfo>> {
        Ok(self.inner.away_auctions(now())?.into_iter().filter(|a| a.away).map(AwayAuctionInfo::from).collect())
    }

    /// How the forecasts and the sale price would have done on the
    /// market's own history over the last `days` days (daily, or hourly).
    pub fn backtest(&self, market: MarketId, hourly: bool, days: u32) -> Result<BacktestReport> {
        let spec = if hourly { capital_core::backtest::BacktestSpec::hourly() } else { capital_core::backtest::BacktestSpec::daily() };
        Ok(self.inner.backtest(&market_key(&market)?, &spec, days.clamp(1, 400), now() + 1)?.into())
    }

    pub fn crafting(&self, market: MarketId, character_id: Option<String>) -> Result<CraftingView> {
        let v = self.inner.crafting(&market_key(&market)?, character_id.as_deref())?;
        // How the reagents the crafter makes are made, in words.
        let words = self.inner.reagent_make_words(&v.evaluations)?;
        let mut crafts: Vec<Craft> = v.evaluations.iter().map(Craft::from).collect();
        for c in &mut crafts {
            for r in &mut c.reagents {
                r.make_text = words.get(&(c.spell_id, r.item_id)).cloned();
            }
        }
        Ok(CraftingView {
            market: v.market,
            character_name: v.character_name,
            crafts,
            professions: v.professions,
        })
    }

    /// The Production page's list of recipes: those the characters know and
    /// those still to learn with a known source, with the figures it sorts
    /// and filters by (daily and weekly profit, ROI, payback, liquidity,
    /// capital, near events, rarity), daily profit first.
    pub fn recipe_ranking(&self, market: MarketId, character_id: Option<String>) -> Result<RecipeRankingInfo> {
        Ok(self.inner.recipe_ranking(&market_key(&market)?, character_id.as_deref(), now())?.into())
    }

    pub fn production_plan(&self, market: MarketId, character_id: Option<String>, budget: Option<i64>, include_bank: bool) -> Result<Plan> {
        let key = market_key(&market)?;
        let p = self.inner.production_plan_at(&key, character_id.as_deref(), budget, include_bank, now())?;
        let mut plan = Plan::from(&p);
        // Names of what the plan takes from the stock, and when the addon
        // last saw that stock: a plan is only as fresh as its inventory.
        let ids: Vec<u32> = plan.from_stock.iter().map(|s| s.item_id).collect();
        let names = self.inner.item_names(&ids)?;
        for s in &mut plan.from_stock {
            if let Some(n) = names.get(&s.item_id) {
                s.name = n.clone();
            }
        }
        // What a coming event does to the products and the reagents.
        let notes = self.inner.event_notes(&key, now()).unwrap_or_default();
        for c in &mut plan.crafts {
            c.event_note = notes.get(&c.product_id).cloned();
        }
        // How long each batch takes to sell, in words.
        for (c, words) in plan.crafts.iter_mut().zip(self.inner.plan_sell_words(&key, &p, now())?) {
            if let Some((days, text)) = words {
                c.sell_days = days.is_finite().then_some(days);
                c.sell_text = Some(text);
            }
        }
        // What each batch has made first, in words.
        for (c, words) in plan.crafts.iter_mut().zip(self.inner.plan_make_words(&p)?) {
            c.make_text = words;
        }
        for s in &mut plan.shopping {
            s.event_note = notes.get(&s.item_id).cloned();
        }
        // An essence bought as the other one of its tier, in words.
        for (s, words) in plan.shopping.iter_mut().zip(self.inner.plan_buy_words(&p)?) {
            s.convert_text = words;
        }
        if let Some(c) = self.inner.planning_character(&key, character_id.as_deref())? {
            plan.character_name = Some(c.name.clone());
            let sections: &[&str] = if include_bank { &["bags", "bank", "mail"] } else { &["bags"] };
            plan.stock_seen = sections.iter().map(|s| StockSeen { section: s.to_string(), at: c.observed_at(s) }).collect();
        }
        Ok(plan)
    }

    /// Today's plan for a character (the market's crafter when none is
    /// given): crafts, bargains, trades between houses and sales from stock
    /// in one plan, with its head number and band.
    pub fn today_plan(&self, market: MarketId, character_id: Option<String>) -> Result<TodayPlanInfo> {
        Ok(self.inner.today(&market_key(&market)?, character_id.as_deref(), now())?.into())
    }

    /// The stock for the next weekly reset of the market's region (the
    /// raid week): what to have ready, how many, how to post it, what it
    /// should bring and what is at risk if prices fall back to before the
    /// raids' run-up. Not added to today's plan.
    pub fn reset_stock(&self, market: MarketId) -> Result<ResetStockInfo> {
        Ok(self.inner.reset_stock(&market_key(&market)?, now())?.into())
    }

    /// What a character's raid nights cost (the one asked when it has
    /// nights; else the market's planning character when it has nights,
    /// else the one with the latest night): the consumables its bags used up inside raids, a
    /// typical night at today's prices, craft or buy for each, the trend of
    /// two weeks and the one line that says when to stock up.
    pub fn raid_night(&self, market: MarketId, character_id: Option<String>) -> Result<RaidNightInfo> {
        Ok(self.inner.raid_night(&market_key(&market)?, character_id.as_deref(), now())?.into())
    }

    /// The "like last time" path of an item's price chart: what the
    /// previous event of the same kind did, applied to today's price, while
    /// an event is under way or within two weeks. `None` when any piece is
    /// missing.
    pub fn last_time_path(&self, market: MarketId, item_id: u32) -> Result<Option<LastTimePathInfo>> {
        Ok(self.inner.last_time_path(&market_key(&market)?, item_id, now())?.map(Into::into))
    }

    /// The tables the ranges of a market are drawn from, as last measured.
    pub fn calibration(&self, market: MarketId) -> Result<CalibrationInfo> {
        let key = market_key(&market)?;
        Ok(CalibrationInfo::from_bands(key.id(), &self.inner.bands(&key)?))
    }

    /// Measures the tables of a market again now on its last 30 days, and
    /// keeps them (they are measured once a day after a refresh anyway).
    pub fn calibrate(&self, market: MarketId) -> Result<CalibrationInfo> {
        let key = market_key(&market)?;
        self.inner.calibrate(&key, now())?;
        Ok(CalibrationInfo::from_bands(key.id(), &self.inner.bands(&key)?))
    }

    /// The plan's shopping list as CSV (formula-safe).
    pub fn production_plan_csv(&self, market: MarketId, character_id: Option<String>, budget: Option<i64>, include_bank: bool) -> Result<String> {
        Ok(self.inner.production_plan_csv(&market_key(&market)?, character_id.as_deref(), budget, include_bank)?)
    }

    /// Ledger entries between two dates as CSV (formula-safe).
    pub fn ledger_csv(&self, from: i64, to: i64) -> Result<String> {
        Ok(self.inner.ledger_csv(from, to)?)
    }

    pub fn trading(&self, market: MarketId, budget: Option<i64>) -> Result<TradingView> {
        let t = self.inner.trading(&market_key(&market)?, budget, now())?;
        Ok(TradingView {
            market: t.market,
            flips: t.flips.iter().map(Flip::from).collect(),
            vendor_flips: t
                .vendor_flips
                .into_iter()
                .map(|f| VendorFlipInfo { item_id: f.item_id, name: f.name, vendor_sell: f.vendor_sell, quantity: f.quantity, cost: f.cost, profit: f.profit, max_unit: f.max_unit })
                .collect(),
            favor_values: t
                .favor_values
                .into_iter()
                .map(|v| FavorValueInfo {
                    item_id: v.item_id,
                    name: v.name,
                    favor: v.favor,
                    stack: v.stack,
                    sale_value: v.sale_value,
                    gold_per_favor: v.gold_per_favor,
                    sold_per_day: v.sold_per_day,
                    merchant: v.merchant,
                })
                .collect(),
            merchant_resales: t
                .merchant_resales
                .into_iter()
                .map(|r| MerchantResaleInfo {
                    item_id: r.item_id,
                    name: r.name,
                    npc_id: r.npc_id,
                    merchant: r.merchant,
                    faction: r.faction,
                    stack: r.stack,
                    buy_unit: r.buy_unit,
                    available: r.available,
                    sell_unit: r.sell_unit,
                    net_unit: r.net_unit,
                    profit_unit: r.profit_unit,
                    quantity: r.quantity,
                    cost: r.cost,
                    profit: r.profit,
                    sold_per_day: r.sold_per_day,
                    evidence: r.evidence,
                    origin: r.origin,
                    place: r.place,
                })
                .collect(),
            disenchant_deals: t
                .disenchant_deals
                .into_iter()
                .map(|d| DisenchantDealInfo {
                    item_id: d.item_id,
                    name: d.name,
                    quality: format!("{:?}", d.quality).to_lowercase(),
                    item_level: d.item_level,
                    skill: d.skill,
                    expected: d.expected,
                    buy_unit: d.buy_unit,
                    max_unit: d.max_unit,
                    quantity: d.quantity,
                    cost: d.cost,
                    profit: d.profit,
                    roi: d.roi,
                    results: d.results.into_iter().map(|r| DealResultInfo { item_id: r.item_id, name: r.name, units: r.units, unit: r.unit }).collect(),
                    binding: d.binding,
                    evidence: d.evidence,
                    observed: d.observed,
                })
                .collect(),
            spots: t
                .spots
                .into_iter()
                .map(|s| SpotInfo {
                    standing: s.standing(),
                    item_id: s.item_id,
                    name: s.name,
                    days: s.days.into(),
                    max_buy: s.max_buy,
                    sell_unit: s.sell_unit,
                    net_unit: s.net_unit,
                    quantity: s.quantity,
                    sold_per_day: s.sold_per_day,
                    lowest: s.lowest,
                })
                .collect(),
            merchants_seen: t.merchants_seen,
            enchanting: t.enchanting,
            history_backed: t.history_backed,
            history_origin: t.history_origin,
            proof: t.proof,
            still: t.still,
        })
    }

    /// The player's auctions with queue position, undercut state and the
    /// chance of selling before expiry.
    pub fn own_auctions(&self) -> Result<Vec<OwnAuctionInfo>> {
        Ok(self.inner.own_auctions(now())?.iter().map(OwnAuctionInfo::from).collect())
    }

    pub fn portfolio(&self) -> Result<Portfolio> {
        Ok(Portfolio::from(&self.inner.portfolio(now())?))
    }

    /// Events from two weeks ago to three weeks ahead (raid openings, the
    /// next weekly reset), with the prices of the items they move and what
    /// they were measured to do.
    pub fn upcoming_events(&self, market: MarketId) -> Result<Vec<GameEventInfo>> {
        Ok(self.inner.upcoming_events(&market_key(&market)?, now())?.into_iter().map(Into::into).collect())
    }

    pub fn alerts(&self, market: MarketId) -> Result<Vec<AlertItem>> {
        Ok(self.inner.alerts(&market_key(&market)?, now())?.iter().map(AlertItem::from).collect())
    }

    // ----------------------------------------------------------- accounting

    pub fn profit_and_loss(&self, from: i64, to: i64) -> Result<ProfitAndLoss> {
        Ok(ProfitAndLoss::from(&self.inner.profit_and_loss(from, to)?))
    }

    /// The path to the target skill of every profession the character has
    /// not finished (the market's crafter when no character is given).
    pub fn leveling_paths(&self, market: MarketId, character_id: Option<String>) -> Result<Vec<LevelingViewInfo>> {
        Ok(self.inner.leveling_paths(&market_key(&market)?, character_id.as_deref())?.into_iter().map(LevelingViewInfo::from).collect())
    }

    /// The path of one profession; `start`: as a new character from that
    /// skill (knowing no recipe).
    pub fn leveling_path(&self, market: MarketId, character_id: Option<String>, profession: String, start: Option<u32>) -> Result<Option<LevelingViewInfo>> {
        Ok(self.inner.leveling(&market_key(&market)?, character_id.as_deref(), &profession, start)?.map(LevelingViewInfo::from))
    }

    /// A gold goal (`goal` copper by `deadline`) against the account's gold
    /// and its pace over the last week, with the odds of reaching it.
    pub fn gold_goal(&self, goal: i64, deadline: i64) -> Result<GoldGoalInfo> {
        Ok(self.inner.gold_goal(goal, deadline, now())?.into())
    }

    /// The goal kept in the settings with its odds (`None`: no goal). The
    /// odds said today are kept for the goal's memory.
    pub fn goal(&self) -> Result<Option<GoldGoalInfo>> {
        Ok(self.inner.goal(now())?.map(GoldGoalInfo::from))
    }

    /// "Skip for today" on the next move: the line with `key` is not the
    /// next move again today; the one after it takes its place.
    pub fn skip_move(&self, key: String) -> Result<()> {
        let t = now();
        self.inner.skip_move(&key, t)?;
        // A case of its kind, skipped (personal rates).
        Ok(self.inner.note_skip(&key, t)?)
    }

    /// "Never this item": out of Today's plan and the addon's lists;
    /// `excluded = false` allows it again.
    pub fn set_item_excluded(&self, item_id: u32, excluded: bool) -> Result<()> {
        Ok(self.inner.set_item_excluded(item_id, excluded)?)
    }

    // ------------------------------------------------------ shared results

    /// Where the sharing of results stands. Nothing is sent before a yes.
    pub fn share_status(&self) -> Result<ShareStatus> {
        Ok(self.inner.share_status()?.into())
    }

    /// The player's answer, asked once; Settings changes it.
    pub fn share_answer(&self, yes: bool) -> Result<()> {
        Ok(self.inner.share_answer(yes)?)
    }

    /// What is sent, as readable JSON.
    pub fn share_preview(&self) -> Result<String> {
        Ok(self.inner.share_preview()?)
    }

    /// Stops sharing and asks the site to delete every card of this install.
    pub fn share_delete(&self) -> Result<()> {
        Ok(self.inner.share_delete()?)
    }

    // ------------------------------------------------------------ the goal

    /// Sets the gold goal (copper) and its deadline (Unix time, the end of
    /// the chosen day); either `None` removes it.
    pub fn set_goal(&self, goal: Option<i64>, deadline: Option<i64>) -> Result<()> {
        Ok(self.inner.set_goal(goal, deadline)?)
    }

    /// The goals the player can pick: the gold goal, and each profession of
    /// a character not at 300 with the gold its path derives.
    pub fn goal_choices(&self) -> Result<Vec<GoalChoiceInfo>> {
        Ok(self.inner.goal_choices()?.into_iter().map(GoalChoiceInfo::from).collect())
    }

    /// Sets the goal to a profession of a character at 300 by `deadline`
    /// (the end of the chosen day); it replaces the gold goal.
    pub fn set_profession_goal(&self, character_id: String, profession: String, deadline: i64) -> Result<()> {
        Ok(self.inner.set_profession_goal(&character_id, &profession, deadline)?)
    }

    /// The goal of a kind other than gold with its phases (`None`: the goal
    /// is gold, or there is none).
    pub fn goal_plan(&self) -> Result<Option<GoalPlanInfo>> {
        Ok(self.inner.goal_plan(now())?.map(GoalPlanInfo::from))
    }

    /// The hours the player lists at (Settings, Strategy).
    pub fn list_hours(&self) -> Result<ListHoursInfo> {
        let (hours, measured, text) = self.inner.list_hours_text(now())?;
        Ok(ListHoursInfo { hours, measured, text })
    }

    /// What the app said of the goals of the last weeks, day by day, with
    /// what came of each at its deadline.
    pub fn goal_log(&self) -> Result<Vec<GoalLogInfo>> {
        Ok(self.inner.goal_log(now())?.into_iter().map(GoalLogInfo::from).collect())
    }

    /// The personal rate of a kind of advice (`sell`, `craft`, `deal`,
    /// `resale`, `vendor`, `farm`, `gather`, `service`, `disenchant`) and
    /// an item (its id; a farm source's key; an enchant's spell) for a
    /// character (every character's when `None`), against what the market
    /// says of it now: the player's own figures, shrunk toward the
    /// market's, and why, in the app's language.
    pub fn personal_rate(&self, strategy: String, key: Option<String>, character_id: Option<String>, market: PersonalMarketInfo) -> Result<PersonalRateInfo> {
        let s = capital_core::learn::Strategy::parse(&strategy).ok_or_else(|| invalid(format!("unknown kind of advice: {strategy}")))?;
        Ok(self.inner.personal_rate(character_id.as_deref(), s, key.as_deref(), &(&market).into(), now())?.into())
    }

    /// The personal rate of each kind of advice the player has results of
    /// (the market's figures unknown).
    pub fn personal_rates(&self, character_id: Option<String>) -> Result<Vec<PersonalRateInfo>> {
        Ok(self.inner.personal_rates(character_id.as_deref(), now())?.into_iter().map(PersonalRateInfo::from).collect())
    }

    /// The player's own record the personal rates rest on, oldest first.
    pub fn learned_cases(&self, character_id: Option<String>) -> Result<Vec<LearnedCaseInfo>> {
        Ok(self.inner.learned_cases(character_id.as_deref(), now())?.iter().map(LearnedCaseInfo::from).collect())
    }

    /// A character's goal from nothing (the one asked for, else the
    /// market's planning character) with its plan in time and gold, its
    /// odds by date, the levers and the next steps; `None` without a goal.
    /// The Monte Carlo runs here: ask it when the page opens, and the steps
    /// alone (`zero_goal_steps`) after each action.
    pub fn zero_goal(&self, market: MarketId, character_id: Option<String>) -> Result<Option<ZeroGoalInfo>> {
        Ok(self.inner.zero_goal(&market_key(&market)?, character_id.as_deref(), now())?.map(ZeroGoalInfo::from))
    }

    /// Sets a character's goal from nothing: `target` copper (a preset or
    /// the next round amount), `days` (7, 14 or 30), `chip` (`short`,
    /// `usual`, `long`).
    pub fn set_zero_goal(&self, character_id: String, target: i64, days: u32, chip: String) -> Result<()> {
        Ok(self.inner.set_zero_goal(&character_id, target, days, &chip, now())?)
    }

    /// Makes an item the character's goal: its lowest price is the target,
    /// the deadline the shortest the plan makes. An error says why not (no
    /// price now, the gold is there already).
    pub fn set_item_goal(&self, market: MarketId, character_id: Option<String>, item_id: u32) -> Result<()> {
        Ok(self.inner.set_item_goal(&market_key(&market)?, character_id.as_deref(), item_id, now())?)
    }

    /// No goal from nothing for the character (its sessions checked stay).
    pub fn clear_zero_goal(&self, character_id: String) -> Result<()> {
        Ok(self.inner.clear_zero_goal(&character_id, now())?)
    }

    /// The next `n` steps of a character's goal now: single trips, worked
    /// out again from the gold and the minutes played each time.
    pub fn zero_goal_steps(&self, market: MarketId, character_id: Option<String>, n: u32) -> Result<Vec<GoalStepInfo>> {
        Ok(self.inner.zero_goal_steps(&market_key(&market)?, character_id.as_deref(), n as usize, now())?.into_iter().map(GoalStepInfo::from).collect())
    }

    /// What a goal from nothing can be set to for a character: the targets,
    /// the next round amount above its gold, the deadlines, the time chips
    /// with their minutes a day.
    pub fn goal_presets(&self, market: MarketId, character_id: Option<String>) -> Result<GoalPresetsInfo> {
        Ok(self.inner.goal_presets(&market_key(&market)?, character_id.as_deref(), now())?.into())
    }

    /// The recipe items on sale that a character of the account could use,
    /// the best investments first.
    pub fn recipe_offers(&self, market: MarketId) -> Result<Vec<RecipeOfferInfo>> {
        Ok(self.inner.recipe_offers(&market_key(&market)?)?.into_iter().map(RecipeOfferInfo::from).collect())
    }

    /// Planned against realised, recipe by recipe, for the crafts made
    /// from `from` to `to`.
    pub fn craft_results(&self, from: i64, to: i64) -> Result<Vec<CraftResultInfo>> {
        Ok(self.inner.craft_results(from, to)?.into_iter().map(CraftResultInfo::from).collect())
    }

    pub fn ledger_entries(&self, from: i64, to: i64) -> Result<Vec<LedgerLine>> {
        // Reagents a craft used up are bookkeeping, not movements: the
        // craft's own line says what was made.
        Ok(self.inner.ledger_entries(from, to)?.iter().filter(|e| e.kind != EntryKind::Consumed).map(LedgerLine::from).collect())
    }

    /// `kind`: `sale`, `purchase`, `deposit_lost`, `vendor_purchase`,
    /// `vendor_sale`, `manual` (also `service`, an enchanting service, as
    /// the addon's import writes it). Positive amount = income. `at`: when
    /// it happened (none, or a moment to come: now).
    pub fn add_ledger_entry(&self, character_id: String, kind: String, item_name: String, item_id: Option<u32>, quantity: u64, amount: i64, at: Option<i64>, note: Option<String>) -> Result<String> {
        let kind = EntryKind::parse(&kind).ok_or_else(|| invalid("unknown entry kind"))?;
        let at = at.unwrap_or(i64::MAX).clamp(0, now());
        Ok(self.inner.add_ledger_entry(&character_id, kind, &item_name, item_id, quantity, amount, at, note)?)
    }

    /// The items whose name holds `query` (in the app's language or in
    /// English), the closest first: what a form offers as one types.
    pub fn find_items(&self, query: String, limit: u32) -> Result<Vec<ItemPick>> {
        Ok(self.inner.find_items(&query, limit.min(50) as usize)?.into_iter().map(ItemPick::from).collect())
    }

    pub fn delete_ledger_entry(&self, id: String) -> Result<bool> {
        Ok(self.inner.delete_ledger_entry(&id)?)
    }

    // ----------------------------------------------------------- characters

    pub fn characters(&self) -> Result<Vec<CharacterSummary>> {
        Ok(self.inner.character_summaries()?.iter().map(CharacterSummary::from).collect())
    }

    pub fn delete_character(&self, id: String) -> Result<bool> {
        Ok(self.inner.delete_character(&id)?)
    }

    // ------------------------------------------------------------ watchlist

    pub fn watch(&self, market: MarketId, item_id: u32, alert_below: Option<i64>, alert_above: Option<i64>) -> Result<()> {
        Ok(self.inner.watch(&market_key(&market)?, item_id, alert_below, alert_above, now())?)
    }

    pub fn unwatch(&self, market: MarketId, item_id: u32) -> Result<bool> {
        Ok(self.inner.unwatch(&market_key(&market)?, item_id)?)
    }

    pub fn watchlist(&self) -> Result<Vec<WatchItem>> {
        Ok(self
            .inner
            .watchlist()?
            .into_iter()
            .map(|w| WatchItem { market: w.market, item_id: w.item_id, alert_below: w.alert_below, alert_above: w.alert_above })
            .collect())
    }

    // ---------------------------------------------------------------- maps

    pub fn map_points(&self) -> Result<Vec<MapPointRecord>> {
        Ok(self.inner.map_points()?.iter().map(MapPointRecord::from).collect())
    }

    pub fn zones(&self) -> Result<Vec<String>> {
        let mut z: Vec<String> = self.inner.map_points()?.into_iter().map(|p| p.zone).collect();
        z.sort();
        z.dedup();
        Ok(z)
    }

    pub fn route(&self, zone: String, kind: Option<String>) -> Result<Route> {
        Ok(Route::from(&self.inner.route(&zone, kind.as_deref())?))
    }

    /// The real map of a zone as a PNG file, drawn from the game installed
    /// at `game_root` (the World of Warcraft folder) into `cache_dir`.
    /// `noted` false: the addon has not noted this zone's map yet.
    pub fn game_map(&self, game_root: String, cache_dir: String, map_id: u32) -> Result<GameMap> {
        Ok(match self.inner.game_map(std::path::Path::new(&game_root), std::path::Path::new(&cache_dir), map_id)? {
            capital_engine::maps::GameMap::Ready(path) => GameMap { path: Some(path.display().to_string()), noted: true },
            capital_engine::maps::GameMap::NotNoted => GameMap { path: None, noted: false },
        })
    }

    /// The Atlas: the world, its continents and zones, with what the game
    /// says of each and a few sentences of its story.
    pub fn atlas(&self) -> Result<AtlasViewDto> {
        Ok(AtlasViewDto::from(&self.inner.atlas()?))
    }

    /// Fetches the game's Adventure Guide (Blizzard's dungeons and raids,
    /// their descriptions and pictures) for the Atlas. Without `force`, at
    /// most once a month or when the language changed; `None` if skipped.
    pub fn refresh_journal(&self, region: String, credentials: BattleNetCredentials, force: bool) -> Result<Option<u32>> {
        let region = Region::from_str(&region).map_err(|e| invalid(e.to_string()))?;
        Ok(self.inner.refresh_journal_if_due(region, &creds(credentials), now(), force)?)
    }

    /// One map of the Atlas in full; `None` for a map it does not know.
    pub fn atlas_zone(&self, map_id: u32) -> Result<Option<AtlasZoneDto>> {
        Ok(self.inner.atlas_zone(map_id)?.as_ref().map(AtlasZoneDto::from))
    }

    pub fn delete_map_point(&self, id: String) -> Result<bool> {
        Ok(self.inner.delete_map_point(&id)?)
    }

    /// Whether this repository has a release newer than `current_version`.
    pub fn check_update(&self, current_version: String) -> Result<UpdateInfo> {
        Ok(self.inner.check_update(&current_version)?.into())
    }

    /// Downloads the latest release's file `file_name` into `dest_dir`,
    /// checked against the release's SHA256SUMS.txt; the path written.
    pub fn download_update(&self, file_name: String, dest_dir: String) -> Result<String> {
        Ok(self.inner.download_update(&file_name, Path::new(&dest_dir))?.to_string_lossy().into_owned())
    }

    /// `version` has started fully (the data open, the first page shown):
    /// its failed launches are forgotten and the data's schema noted.
    pub fn launch_healthy(&self, version: String) -> Result<()> {
        Ok(self.inner.launch_healthy(&version)?)
    }

    /// What going back to the previous version would do; `None` when there
    /// is none to go back to.
    pub fn rollback_plan(&self, version: String) -> Result<Option<RollbackInfo>> {
        Ok(self.inner.rollback_plan(&version)?.map(Into::into))
    }

    /// Before an in-app update replaces `version`: keeps its installer or
    /// disk image `file_name` beside the data (from its release, checked
    /// against the release's SHA256SUMS), for going back to it. The path
    /// kept.
    pub fn keep_for_rollback(&self, version: String, file_name: String) -> Result<String> {
        Ok(self.inner.keep_for_rollback(&version, &file_name)?.to_string_lossy().into_owned())
    }

    /// Prepares going back to the previous version: its installer or disk
    /// image `file_name` (kept, or downloaded and checked), and the data set
    /// back when that version cannot read it. Afterwards the engine no
    /// longer writes to the database: the app quits and hands over to the
    /// file returned.
    pub fn prepare_rollback(&self, version: String, file_name: String) -> Result<String> {
        Ok(self.inner.prepare_rollback(&version, &file_name, now())?.to_string_lossy().into_owned())
    }

    pub fn import_map_points_json(&self, json: String) -> Result<u32> {
        Ok(self.inner.import_map_points_json(&json, now())?)
    }
}

fn import_result(r: capital_engine::ImportReport) -> ImportResult {
    ImportResult {
        characters_updated: r.characters_updated,
        characters_skipped_older: r.characters_skipped_older,
        ledger_new: r.ledger_new,
        points: r.points,
        recipes: r.recipes,
        farm_sessions: r.farm_sessions,
        yield_sessions: r.yield_sessions,
        services: r.services,
        flips: r.flips,
        raid_nights: r.raid_nights,
        warnings: r.warnings,
        addon_version: r.addon_version,
        client_build: r.client_build,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn credentials_never_print_the_secret() {
        let c = BattleNetCredentials { client_id: "client-abc".into(), client_secret: "s3cr3t-value".into() };
        let shown = format!("{c:?} {c:#?}");
        assert!(shown.contains("client-abc") && !shown.contains("s3cr3t-value"), "{shown}");
    }

    #[test]
    fn personal_rates_through_ffi_types() {
        let dir = std::env::temp_dir().join(format!("capital-ffi-learn-{}", std::process::id()));
        let e = AzerothEngine::open(dir.join("learn.sqlite").display().to_string()).unwrap();
        let market = PersonalMarketInfo { sale: Some(0.8), gold: Some(1_000), ..Default::default() };
        let r = e.personal_rate("craft".into(), Some("7076".into()), None, market.clone()).unwrap();
        assert_eq!((r.strategy.as_str(), r.reason_code.as_str(), r.moved, r.gold), ("craft", "none", false, Some(1_000)));
        assert_eq!(r.sale.as_ref().and_then(|m| m.value), Some(0.8));
        assert!(!r.reason.is_empty());
        assert!(matches!(e.personal_rate("bank".into(), None, None, market), Err(CapitalError::Invalid { .. })));
        // "Skip for today" is a skip of that kind of advice.
        e.skip_move("flip:8846".into()).unwrap();
        let cases = e.learned_cases(None).unwrap();
        assert_eq!(cases.len(), 1);
        assert_eq!((cases[0].strategy.as_str(), cases[0].key.as_str(), cases[0].end.as_str()), ("deal", "8846", "skipped"));
        let all = e.personal_rates(None).unwrap();
        assert_eq!((all.len(), all[0].skipped, all[0].cases), (1, 1, 0));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn engine_round_trip_through_ffi_types() {
        let dir = std::env::temp_dir().join(format!("capital-ffi-test-{}", std::process::id()));
        let db = dir.join("demo.sqlite");
        let e = AzerothEngine::open(db.display().to_string()).unwrap();
        e.seed_demo().unwrap();
        let m = e.active_market().unwrap();
        let d = e.dashboard(m.clone()).unwrap();
        assert!(d.quote_count > 0);
        let t = e.market_table(m.clone(), "".into(), "turnover".into(), 20, String::new(), false).unwrap();
        let detail = e.item_detail(m.clone(), t.rows[0].item_id).unwrap();
        assert!(!detail.history.is_empty());
        let mut s = e.settings().unwrap();
        s.language = "en".into();
        e.save_settings(s.clone()).unwrap();
        assert_eq!(e.settings().unwrap().language, "en");
        // `auto` is kept as the choice, the engine speaks the system's.
        s.language = "auto".into();
        e.save_settings(s.clone()).unwrap();
        assert_eq!(e.settings().unwrap().language, "auto");
        assert!(engine_languages().starts_with(&["it".to_string(), "en".to_string()]));
        s.language = "xx".into();
        assert!(matches!(e.save_settings(s.clone()), Err(CapitalError::Invalid { .. })));
        s.language = "en".into();
        s.faction_deposit_bps = vec![1];
        assert!(matches!(e.save_settings(s), Err(CapitalError::Invalid { .. })));
        assert!(matches!(
            e.market_table(MarketId { region: "xx".into(), ruleset: "normal".into(), house: "horde".into() }, "".into(), "name".into(), 5, String::new(), false),
            Err(CapitalError::Invalid { .. })
        ));
        // The stock for the reset, and the "like last time" path of a
        // demo consumable (the demo keeps a previous raid's study).
        let stock = e.reset_stock(m.clone()).unwrap();
        assert!(!stock.lines.is_empty() && !stock.headline.is_empty() && !stock.rhythm.state.is_empty());
        if let Some(path) = e.last_time_path(m.clone(), 900_004).unwrap() {
            assert!(path.points.len() >= 2 && !path.label.is_empty());
        }
        // The demo character's raid nights: a typical night with its items.
        let raid = e.raid_night(m.clone(), None).unwrap();
        assert!(raid.nights > 0 && raid.total.is_some() && !raid.lines.is_empty() && !raid.headline.is_empty());
        // The Services page of the demo: a record, requests and verdicts.
        let services = e.services_view(m.clone(), None).unwrap();
        assert!(services.has_data && services.services > 0 && !services.requests.is_empty() && services.median_tip.is_some());
        assert!(services.requests.iter().any(|r| r.verdict.as_deref() == Some("asked_unknown")));
        assert_eq!(format_money(123_456), "12g 34s 56c");
        assert_eq!(parse_money("1,5g".into()), Some(15_000));
        let _ = std::fs::remove_dir_all(dir);
    }
}
