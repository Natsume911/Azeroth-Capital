//! # capital-engine
//!
//! The application layer of Azeroth Capital. Front-ends (SwiftUI on macOS,
//! WinUI on Windows, the CLI) talk only to [`Engine`]: it owns the
//! database, calls the data providers, runs the analytics and returns
//! ready-to-display results. Everything is synchronous and thread-safe;
//! front-ends call it from a background thread.
//!
//! Security model:
//! * secrets (Battle.net client credentials) are passed in per call by the
//!   front-end, which keeps them in the OS keychain; the engine keeps only
//!   the short-lived access token, in memory; the user token of the
//!   account link is used once and dropped ([`battlenet`]);
//! * network access is limited to an allowlist of HTTPS hosts
//!   ([`capital_sources::ALLOWED_HOSTS`]);
//! * SavedVariables are parsed, never executed; files written for the addon
//!   contain only escaped literals ([`addon_data`]).

#![allow(clippy::too_many_arguments, clippy::type_complexity)]

pub mod addon_data;
pub mod advice_log;
mod analysis;
mod answers;
pub mod atlas;
mod backtest;
pub mod battlenet;
pub mod calibrate;
pub mod clock;
pub mod craft_results;
pub mod cross_market;
pub mod demand;
mod demo;
pub mod diagnostics;
pub mod event_study;
pub mod events;
pub mod exports;
pub mod fit;
pub mod goal;
pub mod hotfix;
pub mod i18n;
mod import;
pub(crate) mod kept;
pub mod learn;
pub mod leveling;
pub mod liquidity;
pub mod lives;
pub mod lives_sim;
pub mod maps;
pub mod market_reset;
pub mod moves;
pub mod notify;
mod own_auctions;
#[cfg(test)]
mod advice_tests;
pub mod paper;
pub mod proof;
pub mod quests;
pub mod raid_night;
pub mod recipe_offers;
pub mod recipe_rank;
mod refresh;
pub mod reset_stock;
pub mod rollback;
pub mod services;
mod settings;
pub mod share;
pub mod sheet;
pub mod spots;
pub mod stock;
pub mod terminal;
pub mod tk;
pub mod tk_check;
pub mod today;
pub mod today_detail;
pub mod tuning;
pub mod updates;
pub mod vendor_flip;
mod views;
pub mod why;
pub mod world;
pub mod wow;
pub mod zero;

use std::path::Path;
use std::sync::{Arc, Mutex, MutexGuard};

use capital_core::market::{MarketKey, Region};
use capital_sources::blizzard::AccessToken;
use capital_sources::http::HttpClient;
use capital_store::Store;

pub use advice_log::TrackRecord;
pub use analysis::*;
pub use battlenet::ProfileSyncReport;
pub use cross_market::{CategoryView, CrossMarketView, HouseItemView, HouseOverview, ItemComparisonView, LiquidationView, OpportunityView, ReasonView, SaleAtView};
pub use demand::{DemandItem, DemandView, LevelsExport, QuestGoodItem};
pub use notify::PushReport;
pub use import::ImportReport;
pub use liquidity::{ItemLiquidity, SellAdvice, SessionsSource};
pub use market_reset::MarketResetView;
pub use lives::{AwayAuction, LifePrediction, LivesState};
pub use leveling::{LevelingBuy, LevelingReagent, LevelingStep, LevelingView, Place};
pub use own_auctions::OwnAuctionView;
pub use raid_night::{RaidNightLine, RaidNightView, RaidStockUp, RaidTrendPoint};
pub use refresh::{RefreshOutcome, RefreshReport};
pub use reset_stock::{LastTimePath, PathPoint, ResetDay, ResetLine, ResetStock, RhythmInfo};
pub use settings::{Settings, SourcePreference};
/// The simple choices of the settings, as the front-ends offer them.
pub mod settings_choices {
    pub use crate::settings::{DETAIL_MODES, RISK_PROFILES, TIME_CHOICES};
}
pub use sheet::{CharacterSheet, SheetSlot, StatValue, Upgrade};
pub use stock::{CraftAdvice, StockAdvice, StockHolder};
pub use terminal::{CooldownView, GoldToday, MarketTrend, PriceRef, TrendMover};
pub use today::{TodayExcluded, TodayLeftOut, TodayLine, TodayPlan};
pub use today_detail::{DataQuality, LineExplain};
pub use views::*;

#[derive(Debug, thiserror::Error)]
pub enum EngineError {
    #[error(transparent)]
    Store(#[from] capital_store::StoreError),
    #[error(transparent)]
    Source(#[from] capital_sources::SourceError),
    #[error(transparent)]
    Import(#[from] capital_savedvars::ExportError),
    #[error("{0}")]
    Invalid(String),
    #[error("{0}")]
    Io(String),
}

pub type Result<T> = std::result::Result<T, EngineError>;

/// The house of the character played last, at the last save read
/// ([`Engine::follow_played_market`]).
const FOLLOWED_KEY: &str = "followed_market";

pub struct Engine {
    store: Mutex<Store>,
    http: Arc<dyn HttpClient>,
    token: Mutex<Option<CachedToken>>,
    link: Mutex<Option<battlenet::LinkSession>>,
    link_cancel: std::sync::atomic::AtomicBool,
    /// The answers several pages share ([`Engine::shared`]).
    answers: Mutex<answers::Answers>,
}

struct CachedToken {
    region: Region,
    client_id: String,
    /// A fingerprint of the secret it was asked with: a changed secret asks
    /// for a new token (the secret itself is not kept here).
    secret: u64,
    token: AccessToken,
}

fn secret_fingerprint(secret: &str) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    secret.hash(&mut h);
    h.finish()
}

impl Engine {
    /// Opens (or creates) the database at `path` with the production HTTP
    /// client.
    pub fn open(path: &Path) -> Result<Engine> {
        Self::with_http(Store::open(path)?, Arc::new(capital_sources::http::UreqClient::new(capital_sources::USER_AGENT)))
    }

    pub fn open_with_http(path: &Path, http: Arc<dyn HttpClient>) -> Result<Engine> {
        Self::with_http(Store::open(path)?, http)
    }

    pub fn in_memory(http: Arc<dyn HttpClient>) -> Result<Engine> {
        Self::with_http(Store::open_in_memory()?, http)
    }

    fn with_http(store: Store, http: Arc<dyn HttpClient>) -> Result<Engine> {
        Ok(Engine { store: Mutex::new(store), http, token: Mutex::new(None), link: Mutex::new(None), link_cancel: Default::default(), answers: Default::default() })
    }

    fn db(&self) -> MutexGuard<'_, Store> {
        // A panic while holding the lock leaves SQLite consistent (every
        // write is transactional), so a poisoned lock is safe to reuse.
        self.store.lock().unwrap_or_else(|p| p.into_inner())
    }

    /// The market the user is looking at.
    pub fn active_market(&self) -> Result<MarketKey> {
        Ok(self.settings()?.market())
    }

    /// The faction house of the character played last (the newest save of
    /// the addon): where the in-game lists are needed now.
    pub fn last_played_market(&self) -> Result<Option<MarketKey>> {
        Ok(self.db().characters()?.into_iter().find(|c| !c.profile_only()).and_then(|c| c.home_market()))
    }

    /// The market follows the character played: asked after a save of the
    /// game is read. When the character played last is one of another house
    /// than the one of the save before (or the first the addon ever read) and
    /// cannot trade in the market in use, the settings move to its own house,
    /// which is returned. A market the player chooses stays: only playing
    /// a character of another house moves it. Before Start in the first
    /// window nothing is decided: what is chosen there would take the place
    /// of the house followed, and the next save would not put it right.
    pub fn follow_played_market(&self) -> Result<Option<MarketKey>> {
        let mut s = self.settings()?;
        if !s.terms_acknowledged {
            return Ok(None);
        }
        let Some(played) = self.db().characters()?.into_iter().find(|c| !c.profile_only()) else { return Ok(None) };
        let Some(home) = played.home_market() else { return Ok(None) };
        if self.db().setting(FOLLOWED_KEY)?.as_deref() == Some(home.id().as_str()) {
            return Ok(None);
        }
        let moved = !played.trades_in(&s.market());
        if moved {
            s.region = home.region;
            s.ruleset = home.ruleset.clone();
            s.house = home.house;
            self.save_settings(&s)?;
        }
        self.db().set_setting(FOLLOWED_KEY, &home.id())?;
        Ok(moved.then_some(home))
    }

    /// Database statistics for the settings screen.
    pub fn database_stats(&self) -> Result<Vec<(String, i64)>> {
        Ok(self.db().stats()?.into_iter().collect())
    }

    /// Housekeeping: the copy of the day (the backups folder beside the
    /// database, the last seven kept), retention policy (30-day TTL on
    /// Blizzard data), history thinning, vacuum. Call at launch and once a
    /// day.
    pub fn maintenance(&self, now: i64) -> Result<usize> {
        // A copy that cannot be made (a full disk, damaged data) stops
        // nothing: it is logged for the diagnostics, and the player is told
        // while the last good copies are still there (`alerts`).
        match self.daily_backup(now) {
            Ok(_) => {
                let _ = self.db().delete_setting(diagnostics::NO_BACKUP_KEY);
            }
            Err(e) => {
                let _ = self.log_error(&format!("daily backup: {e}"), now);
                let damaged = matches!(&e, EngineError::Store(s) if capital_store::is_damage(s));
                let _ = self.db().set_setting(diagnostics::NO_BACKUP_KEY, if damaged { "damaged" } else { "refused" });
            }
        }
        let keep = self.settings()?.history_days as i64 * capital_core::DAY;
        let mut db = self.db();
        let removed = db.enforce_retention(now, keep)? + db.compact_history(now)?;
        if removed > 10_000 {
            db.vacuum()?;
        }
        let unreadable = db.unreadable_characters()?;
        drop(db);
        for (id, why) in unreadable {
            let _ = self.log_error(&format!("character {id} cannot be read: {why}"), now);
        }
        Ok(removed + self.expire_profile_data(now)?)
    }

    /// Forgets the cached Battle.net access token (e.g. after the user
    /// changes credentials).
    pub fn clear_session(&self) {
        *self.token.lock().unwrap_or_else(|p| p.into_inner()) = None;
    }
}

#[cfg(test)]
mod invariants;
#[cfg(test)]
mod tests;
