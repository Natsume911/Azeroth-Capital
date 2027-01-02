//! # capital-store
//!
//! The local, offline database of Azeroth Capital (SQLite, WAL mode).
//! Everything the app knows is here: item catalogue, recipes, market
//! snapshots, long-term price history, characters, ledger, map points,
//! watchlist and settings. No credentials are ever stored in it: secrets
//! live in the operating system keychain, managed by the front-end.

#![allow(clippy::too_many_arguments, clippy::type_complexity)]

mod backup;
mod kept;
mod schema;

pub use backup::{backup_dir, is_damage, list as backups_of, newest_whole, peek_schema, put_back_over_damaged, peek_setting, restore_file, BackupInfo, BackupKind, BACKUPS_KEPT, BACKUP_DIR};

/// The schema version this build writes: an older app reads only up to its
/// own.
pub fn schema_supported() -> i64 {
    schema::MIGRATIONS.len() as i64
}

use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};

use capital_core::auctions::{MarketSnapshot, PriceLevel, PriceQuote, SourceKind};
use capital_core::character::Character;
use capital_core::item::{Binding, GameFacts, ItemInfo, Quality};
use capital_core::ledger::{EntryKind, LedgerEntry};
use capital_core::market::MarketKey;
use capital_core::recipe::{Reagent, Recipe};
use capital_core::stats::PricePoint;
use capital_core::leveling::SkillRecipe;
use capital_core::velocity::{RawAuction, SalesEstimate, TimeLeft};
use capital_core::{ItemId, Timestamp, DAY};
use capital_savedvars::MapPoint;
use rusqlite::{params, Connection, OptionalExtension, Row};

pub use rusqlite;

#[derive(Debug, thiserror::Error)]
pub enum StoreError {
    #[error("database error: {0}")]
    Sql(#[from] rusqlite::Error),
    #[error("serialisation error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("database schema version {found} is newer than this app ({supported}); update Azeroth Capital")]
    TooNew { found: i64, supported: i64 },
    /// A migration of the schema failed. With `restored`, the data is back
    /// as it was before the migrations began (the copy taken just before);
    /// the app cannot use it in this version and says so instead of
    /// starting on a half-migrated database.
    #[error("{}", migration_failed_text(*.from, *.to, .reason, .restored.as_deref()))]
    MigrationFailed { from: i64, to: i64, reason: String, restored: Option<String> },
    #[error("invalid stored value: {0}")]
    Invalid(String),
}

pub type Result<T> = std::result::Result<T, StoreError>;

fn migration_failed_text(from: i64, to: i64, reason: &str, restored: Option<&str>) -> String {
    match restored {
        Some(copy) => format!(
            "Your data could not be updated for this version of Azeroth Capital (schema {from} to {to}: {reason}). It was restored from the copy taken just before ({copy}, in the backups folder beside the database) and is as it was. Keep using the previous version and report this."
        ),
        None => format!("Your data could not be updated for this version of Azeroth Capital (schema {from} to {to}: {reason}). Keep using the previous version and report this."),
    }
}

/// How far ahead of the app's clock a snapshot may be dated.
pub const MAX_CLOCK_AHEAD: Timestamp = 3_600;
/// Settings: the day up to which the price history is thinned, and when
/// all of it was last gone through ([`Store::compact_history`]).
const THINNED_TO_KEY: &str = "history.thinned";
const THINNED_WHOLE_KEY: &str = "history.thinned.whole";

/// Detailed snapshots kept per market (older ones survive only as compact
/// history).
pub const DETAILED_SNAPSHOTS_KEPT: i64 = 3;
/// History is kept at full resolution for this long, then thinned to one
/// point per day.
pub const FULL_RESOLUTION_SECS: i64 = 14 * DAY;
/// The days an item's usual price is worked out over.
pub const USUAL_WINDOW_SECS: i64 = 7 * DAY;
/// Days with a price an item needs in that window to have a usual price.
pub const USUAL_MIN_DAYS: usize = 3;
/// Maximum retention of anything obtained from the Blizzard API.
pub const BLIZZARD_TTL_SECS: i64 = 30 * DAY;
/// The source of the sales the house's own scans of the official feed
/// infer.
pub const SCAN_SALES: &str = "blizzard";
/// The source of the sales and hourly prices auctionhouse.tk.gg measures
/// per house (derived from Blizzard's data: 30 days, like the scans).
pub const TK_SOURCE: &str = "tk";
/// Seconds of hours measured by auctionhouse.tk.gg (sales observed, not
/// inferred from two scans) from which they are the house's sales whatever
/// the house's own scans observed: 20 hours (an overview brings 23 or 24),
/// the engine's `tk::MEASURED_MIN_HOURS`.
pub const OBSERVED_MIN_SECONDS: i64 = 20 * 3_600;
/// That source's daily candles, as history points (kept as long as the
/// user's history setting says, like the other daily histories).
pub const TK_DAILY_SOURCE: &str = "tk_daily";
/// The addon's own price history of a house (`history` in its save: a
/// point a day of its scans), added only where the app has no point of
/// that item and day. Market prices: 30 days, like the scans.
pub const ADDON_HISTORY_SOURCE: &str = "addon_history";
/// Longest history the user may choose to keep (other sources).
pub const MAX_HISTORY_SECS: i64 = 400 * DAY;
/// The setting that keeps the newest game client build seen
/// ([`Store::note_client_build`]).
pub const CLIENT_BUILD: &str = "client.build";
/// The odds said of a gold goal are kept this long after its deadline.
pub const GOAL_LOG_AFTER_SECS: i64 = 30 * DAY;

/// One day of a gold goal: the odds said, and at the deadline what came of
/// it.
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct GoalLogRow {
    pub day: i64,
    pub goal: i64,
    pub deadline: i64,
    pub gold: i64,
    pub tenths: Option<u8>,
    pub needed: Option<i64>,
    pub plan: Option<i64>,
    pub reached: Option<bool>,
    pub final_gold: Option<i64>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct SnapshotInfo {
    pub id: i64,
    pub market: String,
    pub source: SourceKind,
    pub taken_at: Timestamp,
    pub fetched_at: Timestamp,
    pub quote_count: i64,
}

#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct WatchEntry {
    pub market: String,
    pub item_id: ItemId,
    pub alert_below: Option<i64>,
    pub alert_above: Option<i64>,
    pub note: Option<String>,
    pub created_at: Timestamp,
}

#[derive(Clone, Debug, PartialEq, Default)]
pub struct FetchLog {
    pub last_attempt: Option<Timestamp>,
    pub last_success: Option<Timestamp>,
    pub last_modified: Option<String>,
    pub etag: Option<String>,
    pub last_error: Option<String>,
}

/// One file of the world data set kept ([`Store::world_files`]).
#[derive(Clone, Debug, PartialEq, Default)]
pub struct WorldFile {
    pub build: String,
    pub dataset: String,
    /// Records the index said it holds, and its last day collected: the
    /// file is downloaded again when either changes.
    pub records: i64,
    pub collected: Option<String>,
    pub fetched_at: Timestamp,
    /// Bytes kept (trimmed JSON).
    pub bytes: i64,
}

/// What the sales of a house rest on since a moment: the source chosen
/// (observed first: auctionhouse.tk.gg's measured hours once they reach
/// [`OBSERVED_MIN_SECONDS`]; else the one that observed it longest, the
/// house's own scans on a tie), its seconds observed, and each item's
/// units sold per day in them.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SalesObservation {
    pub source: String,
    pub seconds: i64,
    pub rates: HashMap<ItemId, f64>,
}

/// What was downloaded of an item from auctionhouse.tk.gg: when its hourly
/// history, when its daily candles, and whether its candles are due again
/// (the hourly overviews missed a day).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct TkItemState {
    pub history_at: Option<Timestamp>,
    pub daily_at: Option<Timestamp>,
    pub daily_due: bool,
}

/// What an item's last week at a house says, for every item of it.
struct UsualWeek {
    market: String,
    until: Timestamp,
    prices: std::sync::Arc<HashMap<ItemId, i64>>,
    unsettled: std::sync::Arc<std::collections::HashSet<ItemId>>,
    units: std::sync::Arc<HashMap<ItemId, f64>>,
}

pub struct Store {
    conn: Connection,
    /// The database file (None in memory): its backups live beside it.
    path: Option<PathBuf>,
    /// The last usual week worked out ([`Store::usual_prices`]). Dropped
    /// whenever the history changes.
    usual: std::cell::RefCell<Option<UsualWeek>>,
    /// What was worked out from the database as it stands ([`Store::kept`]).
    kept: std::cell::RefCell<kept::Kept>,
    /// The rows [`Store::set_setting_aside`] wrote.
    aside: std::cell::Cell<u64>,
}

impl Store {
    /// Opens (or creates) the database file and brings its schema up to
    /// date. Before any migration of existing data, the database is copied
    /// to the backups folder beside it; if a migration fails, that copy is
    /// put back and [`StoreError::MigrationFailed`] says so.
    pub fn open(path: &Path) -> Result<Store> {
        Self::open_with(path, schema::MIGRATIONS)
    }

    pub(crate) fn open_with(path: &Path, migrations: &[&str]) -> Result<Store> {
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir).map_err(|e| StoreError::Invalid(format!("cannot create {}: {e}", dir.display())))?;
        }
        let conn = Connection::open(path)?;
        conn.pragma_update(None, "journal_mode", "WAL")?;
        Self::init(conn, Some(path.to_path_buf()), migrations)
    }

    /// Opens the database with only its first `n` migrations, as an older
    /// version of the app does (tests of going back to one).
    #[doc(hidden)]
    pub fn open_at_schema(path: &Path, n: usize) -> Result<Store> {
        Self::open_with(path, &schema::MIGRATIONS[..n.min(schema::MIGRATIONS.len())])
    }

    pub fn open_in_memory() -> Result<Store> {
        Self::init(Connection::open_in_memory()?, None, schema::MIGRATIONS)
    }

    fn init(conn: Connection, path: Option<PathBuf>, migrations: &[&str]) -> Result<Store> {
        conn.pragma_update(None, "foreign_keys", "ON")?;
        conn.pragma_update(None, "synchronous", "NORMAL")?;
        conn.busy_timeout(std::time::Duration::from_secs(5))?;
        // 32 MB of pages in memory (SQLite's own 2 MB hold a fiftieth of a
        // month of three houses: each question read the disk again).
        conn.pragma_update(None, "cache_size", -32_768)?;
        let mut store = Store { conn, path, usual: std::cell::RefCell::new(None), kept: Default::default(), aside: Default::default() };
        store.migrate_safely(migrations)?;
        // A transaction asks to write from its start, and waits its turn:
        // one that read first and wrote after failed at once ("database is
        // locked") when the other program of the app had written meanwhile.
        store.conn.set_transaction_behavior(rusqlite::TransactionBehavior::Immediate);
        Ok(store)
    }

    /// The migrations, with a copy taken before them and put back if one
    /// fails.
    fn migrate_safely(&mut self, migrations: &[&str]) -> Result<()> {
        let version = self.schema_version()?;
        let supported = migrations.len() as i64;
        if version > supported {
            return Err(StoreError::TooNew { found: version, supported });
        }
        // A database with data and migrations to apply (a new one has none
        // to lose).
        let copy = if version > 0 && version < supported {
            let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
            // No copy, no migration: the data stays as it is.
            self.backup(BackupKind::Migration, now)
                .map_err(|e| StoreError::Invalid(format!("Your data could not be copied before updating it for this version ({e}); nothing was changed. Free some disk space and open the app again.")))?
        } else {
            None
        };
        match self.migrate(migrations) {
            Ok(()) => Ok(()),
            Err(e) => {
                let restored = copy.and_then(|c| self.conn.restore("main", &c.path, rusqlite::backup::NO_PROGRESS).ok().map(|_| c.name));
                Err(StoreError::MigrationFailed { from: version, to: supported, reason: e.to_string(), restored })
            }
        }
    }

    fn migrate(&mut self, migrations: &[&str]) -> Result<()> {
        let version = self.schema_version()?;
        if version >= schema::SERVICES as i64 {
            let tx = self.conn.transaction()?;
            rebuild_service_table(&tx)?;
            tx.commit()?;
        }
        for (i, sql) in migrations.iter().enumerate().skip(version as usize) {
            let tx = self.conn.transaction()?;
            if i + 1 == schema::NO_NAMES {
                rekey_named_invoices(&tx)?;
            }
            tx.execute_batch(sql)?;
            tx.pragma_update(None, "user_version", (i + 1) as i64)?;
            tx.commit()?;
        }
        Ok(())
    }

    pub fn schema_version(&self) -> Result<i64> {
        Ok(self.conn.pragma_query_value(None, "user_version", |r| r.get(0))?)
    }

    // ---------------------------------------------------------------- settings

    pub fn setting(&self, key: &str) -> Result<Option<String>> {
        Ok(self
            .conn
            .query_row("SELECT value FROM settings WHERE key = ?1", [key], |r| r.get(0))
            .optional()?)
    }

    pub fn set_setting(&self, key: &str, value: &str) -> Result<()> {
        self.conn.execute(
            "INSERT INTO settings(key, value) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value WHERE value IS NOT excluded.value",
            params![key, value],
        )?;
        Ok(())
    }

    pub fn delete_setting(&self, key: &str) -> Result<()> {
        self.conn.execute("DELETE FROM settings WHERE key = ?1", [key])?;
        Ok(())
    }

    // ------------------------------------------------------------------- items

    /// Inserts or merges item records: known fields are never overwritten
    /// with unknown ones.
    pub fn upsert_items(&mut self, items: &[ItemInfo], now: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        {
            let mut get = tx.prepare_cached(&format!("SELECT {ITEM_COLUMNS} FROM items WHERE id = ?1"))?;
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO items(id, name, quality, icon, vendor_sell, vendor_buy, sold_by_vendor,
                    max_stack, binding, item_level, required_level, class_name, subclass_name, updated_at, equip_slot)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15)",
            )?;
            for item in items {
                let mut merged = get.query_row([item.id], item_from_row).optional()?.unwrap_or_else(|| ItemInfo::named(item.id, ""));
                merged.merge_from(item);
                if merged.name.is_empty() {
                    merged.name = format!("Item #{}", item.id);
                }
                put.execute(params![
                    merged.id,
                    merged.name,
                    merged.quality.map(|q| q.index()),
                    merged.icon,
                    merged.vendor_sell,
                    merged.vendor_buy,
                    merged.sold_by_vendor,
                    merged.max_stack,
                    merged.binding.map(binding_str),
                    merged.item_level,
                    merged.required_level,
                    merged.class_name,
                    merged.subclass_name,
                    now,
                    merged.equip_slot
                ])?;
            }
        }
        tx.commit()?;
        Ok(items.len())
    }

    /// An item as the app knows it: the catalogues' record with the game
    /// client's own word put over it ([`Store::game_facts`]).
    pub fn item(&self, id: ItemId) -> Result<Option<ItemInfo>> {
        let item = self
            .conn
            .query_row(&format!("SELECT {ITEM_COLUMNS} FROM items WHERE id = ?1"), [id], item_from_row)
            .optional()?;
        let Some(mut item) = item else { return Ok(None) };
        if let Some(facts) = self.game_facts_of(&[id])?.get(&id) {
            item.apply_game(facts);
        }
        Ok(Some(item))
    }

    /// Every item, as [`Store::item`] gives each.
    pub fn items(&self) -> Result<Vec<ItemInfo>> {
        let mut stmt = self.conn.prepare_cached(&format!("SELECT {ITEM_COLUMNS} FROM items ORDER BY id"))?;
        let rows = stmt.query_map([], item_from_row)?;
        let mut items: Vec<ItemInfo> = rows.collect::<std::result::Result<_, _>>()?;
        let facts = self.game_facts()?;
        if !facts.is_empty() {
            for item in &mut items {
                if let Some(f) = facts.get(&item.id) {
                    item.apply_game(f);
                }
            }
        }
        Ok(items)
    }

    // ------------------------------------------------------------ item names

    /// Keeps the items' names in other languages (`lang` it, de, fr, es):
    /// each replaces the one kept for its item and language; an empty name
    /// is left out. Returns the names kept.
    pub fn put_item_names(&mut self, names: &[(ItemId, &str, String)], now: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut put = tx.prepare_cached(
                "INSERT INTO item_name(item_id, lang, name, updated_at) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(item_id, lang) DO UPDATE SET name = excluded.name, updated_at = excluded.updated_at",
            )?;
            for (id, lang, name) in names {
                let name = name.trim();
                if *id == 0 || name.is_empty() || lang.is_empty() || *lang == "en" {
                    continue;
                }
                put.execute(params![id, lang, name, now])?;
                n += 1;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The items' names in `lang` (it, de, fr, es), by item: empty for
    /// English (the catalogue's own names) or a language with none.
    pub fn item_names(&self, lang: &str) -> Result<HashMap<ItemId, String>> {
        let mut stmt = self.conn.prepare_cached("SELECT item_id, name FROM item_name WHERE lang = ?1")?;
        let rows = stmt.query_map([lang], |r| Ok((r.get::<_, ItemId>(0)?, r.get::<_, String>(1)?)))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Case-insensitive search by name, or exact id when `query` is numeric.
    pub fn search_items(&self, query: &str, limit: u32) -> Result<Vec<ItemInfo>> {
        let q = query.trim();
        if let Ok(id) = q.parse::<ItemId>() {
            return Ok(self.item(id)?.into_iter().collect());
        }
        let pattern = format!("%{}%", q.replace('%', "\\%").replace('_', "\\_"));
        let mut stmt = self.conn.prepare_cached(&format!(
            "SELECT {ITEM_COLUMNS} FROM items WHERE name LIKE ?1 ESCAPE '\\' COLLATE NOCASE ORDER BY length(name), name LIMIT ?2"
        ))?;
        let rows = stmt.query_map(params![pattern, limit], item_from_row)?;
        let mut items: Vec<ItemInfo> = rows.collect::<std::result::Result<_, _>>()?;
        let ids: Vec<ItemId> = items.iter().map(|i| i.id).collect();
        let facts = self.game_facts_of(&ids)?;
        for item in &mut items {
            if let Some(f) = facts.get(&item.id) {
                item.apply_game(f);
            }
        }
        Ok(items)
    }

    // -------------------------------------------------------------- game facts

    /// Keeps what the game client said of items (the addon read it in
    /// game): each fact replaces the one kept unless both builds are known
    /// and it was read under an older one. Returns the facts given.
    pub fn put_game_facts(&mut self, facts: &[GameFacts], now: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut put = tx.prepare_cached(
                "INSERT INTO game_fact(item_id, fact, value, build, seen_at) VALUES (?1, ?2, ?3, ?4, ?5)
                 ON CONFLICT(item_id, fact) DO UPDATE SET value = excluded.value, build = excluded.build, seen_at = excluded.seen_at
                 WHERE game_fact.build IS NULL OR excluded.build IS NULL OR excluded.build >= game_fact.build",
            )?;
            for f in facts.iter().filter(|f| f.item_id > 0 && !f.is_empty()) {
                let said = [
                    ("binding", f.binding.map(binding_index)),
                    ("stack", f.max_stack.filter(|s| *s > 0).map(i64::from)),
                    ("disenchant", f.disenchantable.map(i64::from)),
                ];
                for (fact, value) in said {
                    if let Some(value) = value {
                        put.execute(params![f.item_id, fact, value, f.build, now])?;
                    }
                }
                n += 1;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// What the game client said of each item, by item.
    pub fn game_facts(&self) -> Result<HashMap<ItemId, GameFacts>> {
        let mut stmt = self.conn.prepare_cached("SELECT item_id, fact, value, build FROM game_fact")?;
        let rows = stmt.query_map([], |r| Ok((r.get::<_, ItemId>(0)?, r.get::<_, String>(1)?, r.get::<_, i64>(2)?, r.get::<_, Option<u32>>(3)?)))?;
        let mut out: HashMap<ItemId, GameFacts> = HashMap::new();
        for row in rows {
            let (id, fact, value, build) = row?;
            game_fact_into(out.entry(id).or_insert_with(|| GameFacts { item_id: id, ..Default::default() }), &fact, value, build);
        }
        Ok(out)
    }

    /// [`Store::game_facts`] of the items `ids` only.
    fn game_facts_of(&self, ids: &[ItemId]) -> Result<HashMap<ItemId, GameFacts>> {
        let mut stmt = self.conn.prepare_cached("SELECT fact, value, build FROM game_fact WHERE item_id = ?1")?;
        let mut out: HashMap<ItemId, GameFacts> = HashMap::new();
        for &id in ids {
            let rows = stmt.query_map([id], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?, r.get::<_, Option<u32>>(2)?)))?;
            for row in rows {
                let (fact, value, build) = row?;
                game_fact_into(out.entry(id).or_insert_with(|| GameFacts { item_id: id, ..Default::default() }), &fact, value, build);
            }
        }
        Ok(out)
    }

    pub fn item_count(&self) -> Result<i64> {
        Ok(self.conn.query_row("SELECT COUNT(*) FROM items", [], |r| r.get(0))?)
    }

    // ----------------------------------------------------------------- recipes

    /// Replaces all recipes coming from `source` with `recipes`.
    pub fn replace_recipes(&mut self, source: &str, recipes: &[Recipe], now: Timestamp) -> Result<usize> {
        self.write_recipes(source, recipes, now, true)
    }

    /// Inserts or updates recipes without removing others of the source.
    pub fn upsert_recipes(&mut self, source: &str, recipes: &[Recipe], now: Timestamp) -> Result<usize> {
        self.write_recipes(source, recipes, now, false)
    }

    fn write_recipes(&mut self, source: &str, recipes: &[Recipe], now: Timestamp, replace: bool) -> Result<usize> {
        let tx = self.conn.transaction()?;
        if replace {
            tx.execute("DELETE FROM recipes WHERE source = ?1", [source])?;
        }
        {
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO recipes(key, spell_id, name, profession, product_id, yield_min, yield_max,
                    recipe_item_id, taught_by, skill_required, cooldown_secs, source, updated_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
            )?;
            let mut del = tx.prepare_cached("DELETE FROM recipe_reagents WHERE recipe_key = ?1")?;
            let mut reag = tx.prepare_cached("INSERT INTO recipe_reagents(recipe_key, item_id, quantity) VALUES (?1, ?2, ?3)")?;
            for r in recipes {
                let key = format!("{source}:{}", r.spell_id);
                put.execute(params![
                    key,
                    r.spell_id,
                    r.name,
                    r.profession,
                    r.product_id,
                    r.yield_min,
                    r.yield_max,
                    r.recipe_item_id,
                    serde_json::to_string(&r.taught_by)?,
                    r.skill_required,
                    r.cooldown_secs,
                    source,
                    now
                ])?;
                del.execute([&key])?;
                for g in r.normalized_reagents() {
                    reag.execute(params![key, g.item_id, g.quantity])?;
                }
            }
        }
        tx.commit()?;
        Ok(recipes.len())
    }

    /// All recipes with their source (`addon`, `umbral`…).
    pub fn recipes_with_source(&self) -> Result<Vec<(Recipe, String)>> {
        let mut reagents: HashMap<String, Vec<Reagent>> = HashMap::new();
        {
            let mut stmt = self.conn.prepare_cached("SELECT recipe_key, item_id, quantity FROM recipe_reagents ORDER BY recipe_key, item_id")?;
            let rows = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, Reagent { item_id: r.get(1)?, quantity: r.get(2)? })))?;
            for row in rows {
                let (key, reagent) = row?;
                reagents.entry(key).or_default().push(reagent);
            }
        }
        let mut stmt = self.conn.prepare_cached(
            "SELECT spell_id, name, profession, product_id, yield_min, yield_max, recipe_item_id, taught_by,
                    skill_required, cooldown_secs, key, source
             FROM recipes ORDER BY profession, name",
        )?;
        let rows = stmt.query_map([], |r| {
            let taught: String = r.get(7)?;
            let key: String = r.get(10)?;
            let source: String = r.get(11)?;
            Ok((key, source, Recipe {
                spell_id: r.get(0)?,
                name: r.get(1)?,
                profession: r.get(2)?,
                product_id: r.get(3)?,
                yield_min: r.get(4)?,
                yield_max: r.get(5)?,
                reagents: Vec::new(),
                recipe_item_id: r.get(6)?,
                taught_by: serde_json::from_str(&taught).unwrap_or_default(),
                skill_required: r.get(8)?,
                cooldown_secs: r.get(9)?,
                aliases: Vec::new(),
            }))
        })?;
        let mut out = Vec::new();
        for row in rows {
            let (key, source, mut recipe) = row?;
            recipe.reagents = reagents.remove(&key).unwrap_or_default();
            out.push((recipe, source));
        }
        Ok(out)
    }

    pub fn recipes(&self) -> Result<Vec<Recipe>> {
        Ok(self.recipes_with_source()?.into_iter().map(|(r, _)| r).collect())
    }

    /// Replaces the leveling catalogue.
    pub fn replace_skill_recipes(&mut self, recipes: &[SkillRecipe], now: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        tx.execute("DELETE FROM skill_recipes", [])?;
        {
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO skill_recipes(spell_id, recipe_id, name, profession, product_id, yield_min, yield_max,
                    reagents, taught_by, learn, yellow, grey, cooldown_secs, updated_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)",
            )?;
            for r in recipes {
                let reagents: Vec<(ItemId, u32)> = r.reagents.iter().map(|g| (g.item_id, g.quantity)).collect();
                put.execute(params![
                    r.spell_id,
                    r.recipe_id,
                    r.name,
                    r.profession,
                    r.product_id,
                    r.yield_min,
                    r.yield_max,
                    serde_json::to_string(&reagents)?,
                    serde_json::to_string(&r.taught_by)?,
                    r.learn,
                    r.yellow,
                    r.grey,
                    r.cooldown_secs,
                    now
                ])?;
            }
        }
        tx.commit()?;
        Ok(recipes.len())
    }

    /// Keeps what trainers' windows listed (a line seen again replaces the
    /// older one). Returns the lines written.
    pub fn upsert_trainer_lines(&mut self, lines: &[capital_core::leveling::TrainerLine]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut written = 0;
        {
            let mut put = tx.prepare_cached(
                "INSERT INTO trainer_lines(profession, name, skill, cost, product_id, level, seen_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                 ON CONFLICT(profession, name) DO UPDATE SET skill = excluded.skill, cost = excluded.cost,
                    product_id = excluded.product_id, level = excluded.level, seen_at = excluded.seen_at
                 WHERE excluded.seen_at >= trainer_lines.seen_at",
            )?;
            for l in lines {
                written += put.execute(params![l.profession, l.name, l.skill, l.cost, l.product_id, l.level, l.seen_at])?;
            }
        }
        tx.commit()?;
        Ok(written)
    }

    /// What trainers' windows listed for one profession.
    pub fn trainer_lines(&self, profession: &str) -> Result<Vec<capital_core::leveling::TrainerLine>> {
        let mut stmt = self.conn.prepare_cached("SELECT profession, name, skill, cost, product_id, level, seen_at FROM trainer_lines WHERE profession = ?1 ORDER BY name")?;
        let rows = stmt.query_map([profession], |r| {
            Ok(capital_core::leveling::TrainerLine { profession: r.get(0)?, name: r.get(1)?, skill: r.get(2)?, cost: r.get(3)?, product_id: r.get(4)?, level: r.get(5)?, seen_at: r.get(6)? })
        })?;
        Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
    }

    /// The leveling catalogue of one profession (of all with `None`).
    pub fn skill_recipes(&self, profession: Option<&str>) -> Result<Vec<SkillRecipe>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT spell_id, recipe_id, name, profession, product_id, yield_min, yield_max, reagents, taught_by,
                    learn, yellow, grey, cooldown_secs
             FROM skill_recipes WHERE ?1 IS NULL OR profession = ?1 ORDER BY profession, yellow, name",
        )?;
        let rows = stmt.query_map([profession], |r| {
            let reagents: String = r.get(7)?;
            let taught: String = r.get(8)?;
            let reagents: Vec<(ItemId, u32)> = serde_json::from_str(&reagents).unwrap_or_default();
            Ok(SkillRecipe {
                spell_id: r.get(0)?,
                recipe_id: r.get(1)?,
                name: r.get(2)?,
                profession: r.get(3)?,
                product_id: r.get(4)?,
                yield_min: r.get(5)?,
                yield_max: r.get(6)?,
                reagents: reagents.into_iter().map(|(item_id, quantity)| Reagent { item_id, quantity }).collect(),
                taught_by: serde_json::from_str(&taught).unwrap_or_default(),
                learn: r.get(9)?,
                yellow: r.get(10)?,
                grey: r.get(11)?,
                cooldown_secs: r.get(12)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn recipe_count(&self) -> Result<i64> {
        Ok(self.conn.query_row("SELECT COUNT(*) FROM recipes", [], |r| r.get(0))?)
    }

    // --------------------------------------------------------------- snapshots

    /// Stores a snapshot and its compact history. Returns `None` if the same
    /// snapshot (market, source, taken_at) is already stored.
    pub fn insert_snapshot(&mut self, snapshot: &MarketSnapshot, fetched_at: Timestamp) -> Result<Option<i64>> {
        // A snapshot dated in the future would stay "the latest" for ever:
        // every honest one after it would be older, and pruning keeps the
        // newest. A feed's clock may run a little ahead; no more.
        if snapshot.taken_at > fetched_at.saturating_add(MAX_CLOCK_AHEAD) {
            return Err(StoreError::Invalid(format!("prices dated {} s in the future", snapshot.taken_at - fetched_at)));
        }
        let market = snapshot.market.id();
        self.usual.replace(None);
        let tx = self.conn.transaction()?;
        // One stored before this rule (from a feed or a game save) goes.
        tx.execute("DELETE FROM snapshots WHERE market = ?1 AND taken_at > ?2", params![market, fetched_at.saturating_add(MAX_CLOCK_AHEAD)])?;
        let inserted = tx.execute(
            "INSERT OR IGNORE INTO snapshots(market, source, taken_at, fetched_at, quote_count) VALUES (?1, ?2, ?3, ?4, ?5)",
            params![market, snapshot.source.as_str(), snapshot.taken_at, fetched_at, snapshot.quotes.len() as i64],
        )?;
        if inserted == 0 {
            return Ok(None);
        }
        let id = tx.last_insert_rowid();
        {
            let mut q = tx.prepare_cached(
                "INSERT OR REPLACE INTO quotes(snapshot_id, item_id, variant, min_buyout, market_value, median, quantity,
                    auctions, sold_per_day, change_24h, depth, sale_rate, avg_sale)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
            )?;
            let mut h = tx.prepare_cached(
                "INSERT OR REPLACE INTO price_history(market, item_id, at, min_buyout, market_value, quantity, source)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            )?;
            for quote in &snapshot.quotes {
                let depth = if quote.depth.is_empty() {
                    None
                } else {
                    Some(serde_json::to_string(&quote.depth.iter().map(|l| [l.price, l.quantity as i64]).collect::<Vec<_>>())?)
                };
                q.execute(params![
                    id,
                    quote.item_id,
                    quote.variant,
                    quote.min_buyout,
                    quote.market_value,
                    quote.median,
                    quote.quantity as i64,
                    quote.auctions,
                    quote.sold_per_day,
                    quote.change_24h,
                    depth,
                    quote.sale_rate,
                    quote.avg_sale
                ])?;
                if quote.is_base() {
                    h.execute(params![
                        market,
                        quote.item_id,
                        snapshot.taken_at,
                        quote.min_buyout,
                        quote.market_value,
                        quote.quantity as i64,
                        snapshot.source.as_str()
                    ])?;
                }
            }
        }
        // Keep only the most recent detailed snapshots for this market.
        tx.execute(
            "DELETE FROM snapshots WHERE market = ?1 AND id NOT IN (
                SELECT id FROM snapshots WHERE market = ?1 ORDER BY taken_at DESC, id DESC LIMIT ?2)",
            params![market, DETAILED_SNAPSHOTS_KEPT],
        )?;
        tx.commit()?;
        Ok(Some(id))
    }

    pub fn latest_snapshot_info(&self, market: &MarketKey) -> Result<Option<SnapshotInfo>> {
        Ok(self
            .conn
            .query_row(
                "SELECT id, market, source, taken_at, fetched_at, quote_count FROM snapshots
                 WHERE market = ?1 ORDER BY taken_at DESC, id DESC LIMIT 1",
                [market.id()],
                snapshot_info_from_row,
            )
            .optional()?)
    }

    pub fn snapshot_infos(&self) -> Result<Vec<SnapshotInfo>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT id, market, source, taken_at, fetched_at, quote_count FROM snapshots ORDER BY market, taken_at DESC",
        )?;
        let rows = stmt.query_map([], snapshot_info_from_row)?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn latest_snapshot(&self, market: &MarketKey) -> Result<Option<MarketSnapshot>> {
        let Some(info) = self.latest_snapshot_info(market)? else { return Ok(None) };
        let mut stmt = self.conn.prepare_cached(
            "SELECT item_id, variant, min_buyout, market_value, median, quantity, auctions, sold_per_day, change_24h, depth,
                sale_rate, avg_sale
             FROM quotes WHERE snapshot_id = ?1",
        )?;
        let rows = stmt.query_map([info.id], |r| {
            let depth: Option<String> = r.get(9)?;
            Ok(PriceQuote {
                item_id: r.get(0)?,
                variant: r.get(1)?,
                min_buyout: r.get(2)?,
                market_value: r.get(3)?,
                median: r.get(4)?,
                quantity: r.get::<_, i64>(5)?.max(0) as u64,
                auctions: r.get(6)?,
                sold_per_day: r.get(7)?,
                change_24h: r.get(8)?,
                sale_rate: r.get(10)?,
                avg_sale: r.get(11)?,
                depth: depth
                    .and_then(|d| serde_json::from_str::<Vec<[i64; 2]>>(&d).ok())
                    .map(|v| v.into_iter().map(|[p, q]| PriceLevel { price: p, quantity: q.max(0) as u64 }).collect())
                    .unwrap_or_default(),
            })
        })?;
        Ok(Some(MarketSnapshot {
            market: market.clone(),
            source: info.source,
            taken_at: info.taken_at,
            quotes: rows.collect::<std::result::Result<_, _>>()?,
        }))
    }

    // ----------------------------------------------------------------- history

    /// `(at, min_buyout)` and `(at, market_value)` series for an item.
    pub fn history(&self, market: &MarketKey, item: ItemId, since: Timestamp) -> Result<Vec<HistoryRow>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT at, min_buyout, market_value, quantity FROM price_history
             WHERE market = ?1 AND item_id = ?2 AND at >= ?3 ORDER BY at",
        )?;
        let rows = stmt.query_map(params![market.id(), item, since], |r| {
            Ok(HistoryRow { at: r.get(0)?, min_buyout: r.get(1)?, market_value: r.get(2)?, quantity: r.get::<_, i64>(3)?.max(0) as u64 })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Market-value series for many items at once (for reference prices).
    pub fn market_value_series(&self, market: &MarketKey, since: Timestamp) -> Result<BTreeMap<ItemId, Vec<PricePoint>>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT item_id, at, market_value FROM price_history WHERE market = ?1 AND at >= ?2 ORDER BY item_id, at",
        )?;
        let mut out: BTreeMap<ItemId, Vec<PricePoint>> = BTreeMap::new();
        let rows = stmt.query_map(params![market.id(), since], |r| Ok((r.get::<_, ItemId>(0)?, PricePoint { at: r.get(1)?, price: r.get(2)? })))?;
        for row in rows {
            let (item, point) = row?;
            out.entry(item).or_default().push(point);
        }
        Ok(out)
    }

    /// Every history row of a market from `since`, by item, oldest first
    /// (for the decision test, which needs the units on sale beside the
    /// market value).
    pub fn history_rows(&self, market: &MarketKey, since: Timestamp) -> Result<BTreeMap<ItemId, Vec<HistoryRow>>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT item_id, at, min_buyout, market_value, quantity FROM price_history WHERE market = ?1 AND at >= ?2 ORDER BY item_id, at",
        )?;
        let mut out: BTreeMap<ItemId, Vec<HistoryRow>> = BTreeMap::new();
        let rows = stmt.query_map(params![market.id(), since], |r| {
            Ok((r.get::<_, ItemId>(0)?, HistoryRow { at: r.get(1)?, min_buyout: r.get(2)?, market_value: r.get(3)?, quantity: r.get::<_, i64>(4)?.max(0) as u64 }))
        })?;
        for row in rows {
            let (item, r) = row?;
            out.entry(item).or_default().push(r);
        }
        Ok(out)
    }

    /// What each item of a market usually sold for in the week before
    /// `until`: the median over the days of each day's median market value,
    /// for the items priced on at least [`USUAL_MIN_DAYS`] of them. A price
    /// of the last hours alone (one seller's lone auction) does not move
    /// it. Worked out once for each market and time, until the history
    /// changes.
    pub fn usual_prices(&self, market: &MarketKey, until: Timestamp) -> Result<std::sync::Arc<HashMap<ItemId, i64>>> {
        let id = market.id();
        if let Some(w) = self.usual.borrow().as_ref() {
            if w.market == id && w.until == until {
                return Ok(w.prices.clone());
            }
        }
        let mut stmt = self.conn.prepare_cached(
            "SELECT item_id, at, market_value, quantity FROM price_history
             WHERE market = ?1 AND at >= ?2 AND at < ?3 AND market_value > 0 ORDER BY item_id, at",
        )?;
        let rows = stmt.query_map(params![id, until - USUAL_WINDOW_SECS, until], |r| Ok((r.get::<_, ItemId>(0)?, r.get::<_, i64>(1)?, r.get::<_, i64>(2)?, r.get::<_, i64>(3)?)))?;
        fn median(v: &mut [i64]) -> i64 {
            v.sort_unstable();
            let n = v.len();
            if n % 2 == 1 { v[n / 2] } else { (v[n / 2 - 1] + v[n / 2]) / 2 }
        }
        let mut out: HashMap<ItemId, i64> = HashMap::new();
        let mut unsettled: std::collections::HashSet<ItemId> = std::collections::HashSet::new();
        let last = until.div_euclid(DAY);
        let mut item: Option<ItemId> = None;
        let mut day: Option<i64> = None;
        let mut today: Vec<i64> = Vec::new();
        let mut days: Vec<i64> = Vec::new();
        // (`day`: the day `today` holds the prices of.)
        let mut close = |item: Option<ItemId>, day: Option<i64>, days: &mut Vec<i64>, today: &mut Vec<i64>| {
            if !today.is_empty() {
                days.push(median(today));
                today.clear();
            }
            if let Some(item) = item {
                if days.len() >= USUAL_MIN_DAYS {
                    // The days before today's, for a reset that ended.
                    let mut before = days.clone();
                    if day == Some(last) {
                        before.pop();
                    }
                    let usual = median(days);
                    if !capital_core::dip::settled(&before, usual) {
                        unsettled.insert(item);
                    }
                    out.insert(item, usual);
                }
            }
            days.clear();
        };
        // The units on sale at the close of each day before `until`'s, of the
        // item being read ([`Store::usual_units`]).
        let mut units: HashMap<ItemId, f64> = HashMap::new();
        let mut offered: Vec<(i64, u64)> = Vec::new();
        let mut close_units = |item: Option<ItemId>, offered: &mut Vec<(i64, u64)>| {
            let before: Vec<u64> = offered.drain(..).map(|(_, q)| q).collect();
            if let (Some(item), Some(m)) = (item, capital_core::moves::usual_units(&before)) {
                units.insert(item, m);
            }
        };
        for row in rows {
            let (i, at, price, quantity) = row?;
            if item != Some(i) {
                close(item, day, &mut days, &mut today);
                close_units(item, &mut offered);
                item = Some(i);
                day = None;
            }
            let d = at.div_euclid(DAY);
            if d < last && quantity > 0 {
                match offered.last_mut() {
                    Some(o) if o.0 == d => o.1 = quantity as u64,
                    _ => offered.push((d, quantity as u64)),
                }
            }
            if day != Some(d) {
                if !today.is_empty() {
                    days.push(median(&mut today));
                    today.clear();
                }
                day = Some(d);
            }
            today.push(price);
        }
        close(item, day, &mut days, &mut today);
        close_units(item, &mut offered);
        let prices = std::sync::Arc::new(out);
        self.usual.replace(Some(UsualWeek { market: id, until, prices: prices.clone(), unsettled: std::sync::Arc::new(unsettled), units: std::sync::Arc::new(units) }));
        Ok(prices)
    }

    /// The units each item usually has on sale at a house: the median of
    /// the days before `until`'s ([`capital_core::moves::usual_units`]),
    /// each day at its last count. Read with [`Store::usual_prices`].
    pub fn usual_units(&self, market: &MarketKey, until: Timestamp) -> Result<std::sync::Arc<HashMap<ItemId, f64>>> {
        self.usual_prices(market, until)?;
        Ok(self.usual.borrow().as_ref().map(|w| w.units.clone()).unwrap_or_default())
    }

    /// The items of [`Store::usual_prices`] whose week a market reset moved:
    /// one of its days before `until`'s at a third of the usual price or
    /// less ([`capital_core::dip::settled`]).
    pub fn unsettled_items(&self, market: &MarketKey, until: Timestamp) -> Result<std::sync::Arc<std::collections::HashSet<ItemId>>> {
        self.usual_prices(market, until)?;
        Ok(self.usual.borrow().as_ref().map(|w| w.unsettled.clone()).unwrap_or_default())
    }

    /// The days from `since` on which a house's history has points of
    /// `source` (the addon's own history, say), and the items they cover.
    pub fn history_days_of(&self, market: &MarketKey, source: &str, since: Timestamp) -> Result<(i64, i64)> {
        Ok(self.conn.query_row(
            "SELECT COUNT(DISTINCT at / 86400), COUNT(DISTINCT item_id) FROM price_history WHERE market = ?1 AND source = ?2 AND at >= ?3",
            params![market.id(), source, since],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?)
    }

    /// The first and the last time of a house's history, and how many there
    /// are (it goes through the whole history: kept until that changes).
    pub fn history_span(&self, market: &MarketKey) -> Result<Option<(Timestamp, Timestamp, i64)>> {
        Ok(*self.kept(&format!("span:{}", market.id()), || self.read_span(market))?)
    }

    fn read_span(&self, market: &MarketKey) -> Result<Option<(Timestamp, Timestamp, i64)>> {
        Ok(self.conn.query_row(
            "SELECT MIN(at), MAX(at), COUNT(DISTINCT at) FROM price_history WHERE market = ?1",
            [market.id()],
            |r| Ok(r.get::<_, Option<i64>>(0)?.zip(r.get::<_, Option<i64>>(1)?).map(|(a, b)| (a, b, r.get(2).unwrap_or(0)))),
        )?)
    }

    /// Imports daily history points (e.g. a provider's backfill) without
    /// overwriting points we observed ourselves. The last two days of the
    /// import replace what the same source gave before: a daily feed counts
    /// the day still going on as a partial average (on one real day a
    /// fifth off the day's final value), and the next day's download is the
    /// complete one.
    pub fn import_history(&mut self, market: &MarketKey, source: SourceKind, rows: &[(ItemId, HistoryRow)]) -> Result<usize> {
        self.usual.replace(None);
        let newest = rows.iter().map(|(_, r)| r.at).max().unwrap_or(0);
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut keep = tx.prepare_cached(
                "INSERT OR IGNORE INTO price_history(market, item_id, at, min_buyout, market_value, quantity, source)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            )?;
            let mut renew = tx.prepare_cached(
                "INSERT INTO price_history(market, item_id, at, min_buyout, market_value, quantity, source)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                 ON CONFLICT(market, item_id, at) DO UPDATE SET
                    min_buyout = excluded.min_buyout, market_value = excluded.market_value, quantity = excluded.quantity
                 WHERE price_history.source = excluded.source
                   AND (price_history.min_buyout, price_history.market_value, price_history.quantity)
                       IS NOT (excluded.min_buyout, excluded.market_value, excluded.quantity)",
            )?;
            for (item, r) in rows {
                if r.min_buyout <= 0 && r.market_value <= 0 {
                    continue;
                }
                let stmt = if r.at > newest - 2 * DAY { &mut renew } else { &mut keep };
                n += stmt.execute(params![market.id(), item, r.at, r.min_buyout, r.market_value, r.quantity as i64, source.as_str()])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// Applies the data-retention policy:
    /// * everything derived from the Blizzard API (snapshots, history,
    ///   inferred sales) older than [`BLIZZARD_TTL_SECS`] is deleted, as the
    ///   Blizzard Developer API Terms require;
    /// * other history older than `keep_secs` (the user's setting, capped
    ///   at [`MAX_HISTORY_SECS`]) is deleted;
    /// * the player's own record (auctions, advice, scores, plan values,
    ///   time played) is kept [`MAX_HISTORY_SECS`]; the market prices an
    ///   advice rested on and the liquidity worked out from the hourly
    ///   prices [`BLIZZARD_TTL_SECS`];
    /// * the sales and hourly prices measured per house by
    ///   auctionhouse.tk.gg: [`BLIZZARD_TTL_SECS`] (derived from Blizzard's
    ///   data); its daily candles as long as `keep_secs`;
    /// * the addon's own price history ([`ADDON_HISTORY_SOURCE`], market
    ///   prices): [`BLIZZARD_TTL_SECS`]; the player's own disenchants one
    ///   by one as long as the rest of the record, their counts by band for
    ///   good (quantities, never gold);
    /// * the player's enchanting services: as long as the record; the hours
    ///   of listening for requests like market data ([`BLIZZARD_TTL_SECS`],
    ///   or `keep_secs` when shorter), their weekly totals as long as the
    ///   record;
    /// * the lives of the auctions seen in the scans: raw 7 days
    ///   ([`capital_core::lives::RAW_DAYS`]), their curves, hours and scores
    ///   [`BLIZZARD_TTL_SECS`], what the scans saw of the player's own
    ///   auctions as long.
    pub fn enforce_retention(&mut self, now: Timestamp, keep_secs: i64) -> Result<usize> {
        let ttl = now - BLIZZARD_TTL_SECS;
        let keep = keep_secs.clamp(DAY, MAX_HISTORY_SECS);
        self.usual.replace(None);
        let tx = self.conn.transaction()?;
        // The hourly prices of auctionhouse.tk.gg derive from Blizzard's
        // data like the scans: 30 days. Its daily candles follow the
        // setting, as the other daily histories do.
        let mut n = tx.execute("DELETE FROM price_history WHERE source IN ('blizzard', 'tk', 'addon_history') AND at < ?1", [ttl])?;
        n += tx.execute("DELETE FROM price_history WHERE at < ?1", [now - keep])?;
        n += tx.execute("DELETE FROM tk_daily WHERE day < ?1", [now - keep])?;
        n += tx.execute("DELETE FROM tk_items WHERE COALESCE(history_at, daily_at, 0) < ?1", [ttl])?;
        n += tx.execute("DELETE FROM snapshots WHERE source = 'blizzard' AND taken_at < ?1", [ttl])?;
        n += tx.execute("DELETE FROM sales WHERE at < ?1", [ttl])?;
        n += tx.execute("DELETE FROM sales_intervals WHERE at < ?1", [ttl])?;
        n += tx.execute("DELETE FROM demand_profile WHERE at < ?1", [now - keep])?;
        // The player's own record: 400 days. The market prices an advice
        // rested on go after 30 days (they derive from the price sources);
        // its scores stay. The liquidity worked out from the hourly prices
        // goes with them after 30 days.
        let own = now - MAX_HISTORY_SECS;
        n += tx.execute("DELETE FROM own_auction WHERE posted_at < ?1", [own])?;
        n += tx.execute("DELETE FROM advice WHERE made_at < ?1", [own])?;
        n += tx.execute("UPDATE advice SET basis = NULL WHERE basis IS NOT NULL AND made_at < ?1", [ttl])?;
        n += tx.execute("DELETE FROM track_week WHERE week < ?1", [own.div_euclid(DAY)])?;
        n += tx.execute("DELETE FROM front_stats WHERE at < ?1", [ttl])?;
        n += tx.execute("DELETE FROM plan_value WHERE day < ?1", [own.div_euclid(DAY)])?;
        n += tx.execute("DELETE FROM play_time WHERE day < ?1", [own.div_euclid(DAY)])?;
        n += tx.execute("DELETE FROM goal_log WHERE deadline < ?1", [now - GOAL_LOG_AFTER_SECS])?;
        // The player's own disenchants one by one: as long as the rest of
        // the record (the bands' counts stay: quantities, no gold).
        n += tx.execute("DELETE FROM disenchant_log WHERE at < ?1", [own])?;
        // The player's farming sessions: as long as the rest of the record
        // (each source's totals stay: quantities and times).
        n += tx.execute("DELETE FROM farm_session WHERE started_at < ?1", [own])?;
        // The player's enchanting services: as long as the rest of the
        // record. The listening for requests (counts of public chat): its
        // hours like market data (30 days, or the history setting when
        // shorter), its weekly totals as long as the record.
        n += tx.execute("DELETE FROM service WHERE at < ?1", [own])?;
        n += tx.execute("DELETE FROM demand_bucket WHERE span = 'h' AND start < ?1", [ttl.max(now - keep)])?;
        n += tx.execute("DELETE FROM demand_bucket WHERE span = 'w' AND start < ?1", [own])?;
        // The lives of the auctions (from Blizzard's data): raw 7 days, what
        // they add up to 30; what the scans saw of the player's own
        // auctions is forgotten after 30 days (the record stays).
        n += tx.execute("DELETE FROM auction_life WHERE first_seen < ?1", [now - capital_core::lives::RAW_DAYS * DAY])?;
        n += tx.execute("DELETE FROM life_curve WHERE day < ?1", [ttl.div_euclid(DAY)])?;
        n += tx.execute("DELETE FROM life_hours WHERE day < ?1", [ttl.div_euclid(DAY)])?;
        n += tx.execute("DELETE FROM life_score WHERE day < ?1", [ttl.div_euclid(DAY)])?;
        n += tx.execute(
            "UPDATE own_auction SET scan_id = NULL, scan_match = NULL, scan_seen = NULL, scan_left = NULL, scan_gone = NULL, scan_after = NULL, scan_gone_at = NULL, id_check = NULL
             WHERE posted_at < ?1 AND (scan_id IS NOT NULL OR scan_seen IS NOT NULL OR scan_gone IS NOT NULL OR id_check IS NOT NULL)",
            [ttl],
        )?;
        tx.commit()?;
        Ok(n)
    }

    // ------------------------------------------------------- own record

    /// Stores the player's auctions. One already known keeps what it had
    /// unless the new row says more: an outcome where it had none, the
    /// game's id, units sold, the advice it answers. A stack that sold in
    /// part stays sold when a later save only knows the rest came back.
    pub fn upsert_own_auctions(&mut self, rows: &[capital_core::record::OwnAuctionRecord]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT INTO own_auction(id, character_id, market, auction_id, item_id, quantity, unit_price, duration, deposit, ahead, lowest,
                                         posted_at, outcome, ended_at, sold, source, advice_id, previous)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18)
                 ON CONFLICT(id) DO UPDATE SET
                    auction_id = COALESCE(own_auction.auction_id, excluded.auction_id),
                    deposit = MAX(own_auction.deposit, excluded.deposit),
                    ahead = COALESCE(own_auction.ahead, excluded.ahead),
                    lowest = COALESCE(own_auction.lowest, excluded.lowest),
                    outcome = CASE WHEN own_auction.sold > 0 AND own_auction.sold < own_auction.quantity THEN 'sold' ELSE COALESCE(excluded.outcome, own_auction.outcome) END,
                    ended_at = COALESCE(excluded.ended_at, own_auction.ended_at),
                    sold = MAX(own_auction.sold, excluded.sold),
                    source = COALESCE(excluded.source, own_auction.source),
                    advice_id = COALESCE(own_auction.advice_id, excluded.advice_id),
                    previous = COALESCE(own_auction.previous, excluded.previous)",
            )?;
            for a in rows {
                n += stmt.execute(params![
                    a.id,
                    a.character_id,
                    a.market,
                    a.auction_id,
                    a.item_id,
                    a.quantity as i64,
                    a.unit_price,
                    a.duration,
                    a.deposit,
                    a.ahead.map(|v| v as i64),
                    a.lowest,
                    a.posted_at,
                    a.outcome.map(|o| o.as_str()),
                    a.ended_at,
                    a.sold as i64,
                    a.source,
                    a.advice_id,
                    a.previous
                ])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The player's auctions posted from `since` on, oldest first.
    pub fn own_auction_records(&self, since: Timestamp) -> Result<Vec<capital_core::record::OwnAuctionRecord>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT id, character_id, market, auction_id, item_id, quantity, unit_price, duration, deposit, ahead, lowest, posted_at,
                    outcome, ended_at, sold, source, advice_id, previous
             FROM own_auction WHERE posted_at >= ?1 ORDER BY posted_at, id",
        )?;
        let rows = stmt.query_map([since], |r| {
            Ok(capital_core::record::OwnAuctionRecord {
                id: r.get(0)?,
                character_id: r.get(1)?,
                market: r.get(2)?,
                auction_id: r.get(3)?,
                item_id: r.get(4)?,
                quantity: r.get::<_, i64>(5)?.max(0) as u64,
                unit_price: r.get(6)?,
                duration: r.get(7)?,
                deposit: r.get(8)?,
                ahead: r.get::<_, Option<i64>>(9)?.map(|v| v.max(0) as u64),
                lowest: r.get(10)?,
                posted_at: r.get(11)?,
                outcome: r.get::<_, Option<String>>(12)?.as_deref().and_then(capital_core::record::Outcome::parse),
                ended_at: r.get(13)?,
                sold: r.get::<_, i64>(14)?.max(0) as u64,
                source: r.get(15)?,
                advice_id: r.get(16)?,
                previous: r.get(17)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Records an advice given (one per day, character, kind and item or
    /// recipe: the first of the day stays) and returns its number.
    pub fn log_advice(&self, a: &capital_core::record::AdviceRecord, basis: Option<&str>) -> Result<i64> {
        let day = a.made_at.div_euclid(DAY);
        self.conn.execute(
            "INSERT OR IGNORE INTO advice(made_at, day, market, character_id, kind, item_id, spell_id, quantity, price, duration, gold, forecast, basis, state)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)",
            params![
                a.made_at,
                day,
                a.market,
                a.character_id,
                a.kind,
                a.item_id,
                a.spell_id,
                a.quantity,
                a.price,
                a.duration,
                a.gold,
                serde_json::to_string(&a.forecast)?,
                basis,
                a.state
            ],
        )?;
        Ok(self.conn.query_row(
            "SELECT id FROM advice WHERE day = ?1 AND character_id = ?2 AND kind = ?3 AND item_id = ?4 AND spell_id = ?5",
            params![day, a.character_id, a.kind, a.item_id, a.spell_id],
            |r| r.get(0),
        )?)
    }

    /// The advice given from `since` on, oldest first.
    pub fn advice_records(&self, since: Timestamp) -> Result<Vec<capital_core::record::AdviceRecord>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT id, made_at, market, character_id, kind, item_id, spell_id, quantity, price, duration, gold, forecast, state
             FROM advice WHERE made_at >= ?1 ORDER BY made_at, id",
        )?;
        let rows = stmt.query_map([since], |r| {
            Ok(capital_core::record::AdviceRecord {
                id: r.get(0)?,
                made_at: r.get(1)?,
                market: r.get(2)?,
                character_id: r.get(3)?,
                kind: r.get(4)?,
                item_id: r.get(5)?,
                spell_id: r.get(6)?,
                quantity: r.get(7)?,
                price: r.get(8)?,
                duration: r.get(9)?,
                gold: r.get(10)?,
                forecast: serde_json::from_str(&r.get::<_, String>(11)?).unwrap_or_default(),
                state: r.get(12)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Sets what came of an advice, and its state.
    pub fn set_advice_outcome(&self, o: &capital_core::record::AdviceOutcome, state: &str, now: Timestamp) -> Result<()> {
        self.conn.execute(
            "INSERT INTO advice_outcome(advice_id, done, posted, sold, expired, cancelled, proceeds, deposits_lost, first_sold_out, hours_to_sell, closed_at, updated_at,
                                        realised, left_units, left_value)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15)
             ON CONFLICT(advice_id) DO UPDATE SET done = excluded.done, posted = excluded.posted, sold = excluded.sold, expired = excluded.expired,
                cancelled = excluded.cancelled, proceeds = excluded.proceeds, deposits_lost = excluded.deposits_lost,
                first_sold_out = excluded.first_sold_out, hours_to_sell = excluded.hours_to_sell, closed_at = excluded.closed_at,
                updated_at = excluded.updated_at, realised = excluded.realised, left_units = excluded.left_units, left_value = excluded.left_value",
            params![
                o.advice_id,
                o.done,
                o.posted as i64,
                o.sold as i64,
                o.expired as i64,
                o.cancelled as i64,
                o.proceeds,
                o.deposits_lost,
                o.first_sold_out,
                o.hours_to_sell,
                o.closed_at,
                now,
                o.realised,
                o.left_units as i64,
                o.left_value
            ],
        )?;
        self.conn.execute("UPDATE advice SET state = ?1 WHERE id = ?2", params![state, o.advice_id])?;
        Ok(())
    }

    /// What came of the advice given from `since` on.
    pub fn advice_outcomes(&self, since: Timestamp) -> Result<Vec<capital_core::record::AdviceOutcome>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT o.advice_id, o.done, o.posted, o.sold, o.expired, o.cancelled, o.proceeds, o.deposits_lost, o.first_sold_out, o.hours_to_sell, o.closed_at,
                    o.realised, o.left_units, o.left_value
             FROM advice_outcome o JOIN advice a ON a.id = o.advice_id WHERE a.made_at >= ?1 ORDER BY o.advice_id",
        )?;
        let rows = stmt.query_map([since], |r| {
            Ok(capital_core::record::AdviceOutcome {
                advice_id: r.get(0)?,
                done: r.get(1)?,
                posted: r.get::<_, i64>(2)?.max(0) as u64,
                sold: r.get::<_, i64>(3)?.max(0) as u64,
                expired: r.get::<_, i64>(4)?.max(0) as u64,
                cancelled: r.get::<_, i64>(5)?.max(0) as u64,
                proceeds: r.get(6)?,
                deposits_lost: r.get(7)?,
                first_sold_out: r.get(8)?,
                hours_to_sell: r.get(9)?,
                closed_at: r.get(10)?,
                realised: r.get(11)?,
                left_units: r.get::<_, i64>(12)?.max(0) as u64,
                left_value: r.get(13)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// The weekly scores of a kind of advice (`data`: JSON of the engine's
    /// tally), replacing the week's.
    pub fn put_track_week(&self, week: i64, kind: &str, data: &str) -> Result<()> {
        self.conn.execute("INSERT OR REPLACE INTO track_week(week, kind, data) VALUES (?1, ?2, ?3)", params![week, kind, data])?;
        Ok(())
    }

    pub fn track_weeks(&self, from_week: i64) -> Result<Vec<(i64, String, String)>> {
        let mut stmt = self.conn.prepare_cached("SELECT week, kind, data FROM track_week WHERE week >= ?1 ORDER BY week, kind")?;
        let rows = stmt.query_map([from_week], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// A calibration value with its date and number of cases. The latest
    /// and the eight before it are kept.
    pub fn put_calibration(&self, key: &str, at: Timestamp, value: f64, cases: i64, note: Option<&str>) -> Result<()> {
        self.conn.execute("INSERT OR REPLACE INTO calibration(key, at, value, cases, note) VALUES (?1, ?2, ?3, ?4, ?5)", params![key, at, value, cases, note])?;
        self.conn.execute(
            "DELETE FROM calibration WHERE key = ?1 AND at NOT IN (SELECT at FROM calibration WHERE key = ?1 ORDER BY at DESC LIMIT 9)",
            [key],
        )?;
        Ok(())
    }

    /// The latest calibration value of a key: (at, value, cases).
    pub fn calibration(&self, key: &str) -> Result<Option<(Timestamp, f64, i64)>> {
        Ok(self
            .conn
            .query_row("SELECT at, value, cases FROM calibration WHERE key = ?1 ORDER BY at DESC LIMIT 1", [key], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
            .optional()?)
    }

    /// A whole table of calibration values at once (one run: the same
    /// date for every key), in one transaction; each key keeps its latest
    /// and eight earlier values.
    pub fn put_calibrations(&mut self, rows: &[(String, f64, i64)], at: Timestamp, note: Option<&str>) -> Result<usize> {
        let tx = self.conn.transaction()?;
        {
            let mut put = tx.prepare_cached("INSERT OR REPLACE INTO calibration(key, at, value, cases, note) VALUES (?1, ?2, ?3, ?4, ?5)")?;
            let mut trim = tx.prepare_cached("DELETE FROM calibration WHERE key = ?1 AND at NOT IN (SELECT at FROM calibration WHERE key = ?1 ORDER BY at DESC LIMIT 9)")?;
            for (key, value, cases) in rows {
                if !value.is_finite() {
                    continue;
                }
                put.execute(params![key, at, value, cases, note])?;
                trim.execute([key])?;
            }
        }
        tx.commit()?;
        Ok(rows.len())
    }

    /// The latest run of the calibration values under a key prefix: its
    /// date and its rows (key, value, cases). A key the latest run did not
    /// write is not part of it.
    pub fn calibration_run(&self, prefix: &str) -> Result<Option<(Timestamp, Vec<(String, f64, i64)>)>> {
        let len = prefix.chars().count() as i64;
        let at: Option<i64> = self.conn.query_row("SELECT MAX(at) FROM calibration WHERE substr(key, 1, ?2) = ?1", params![prefix, len], |r| r.get(0))?;
        let Some(at) = at else { return Ok(None) };
        let mut stmt = self.conn.prepare_cached("SELECT key, value, cases FROM calibration WHERE substr(key, 1, ?2) = ?1 AND at = ?3 ORDER BY key")?;
        let rows = stmt.query_map(params![prefix, len, at], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
        Ok(Some((at, rows.collect::<std::result::Result<_, _>>()?)))
    }

    /// The liquidity of an item at a house worked out from its hourly
    /// prices: hours seen, the curve of hours at the front (JSON), the
    /// share of hours its lowest price fell.
    pub fn put_front_stats(&mut self, market: &MarketKey, rows: &[(ItemId, i64, String, Option<f64>)], at: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT INTO front_stats(market, item_id, at, hours, curve, undercut) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                 ON CONFLICT(market, item_id) DO UPDATE SET at = excluded.at, hours = excluded.hours, curve = excluded.curve, undercut = excluded.undercut",
            )?;
            for (item, hours, curve, undercut) in rows {
                n += stmt.execute(params![market.id(), item, at, hours, curve, undercut])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The undercuts the addon counted between its own scans of a house:
    /// pairs of scans and how often the lowest price fell, by item.
    pub fn put_scan_undercuts(&mut self, market: &str, rows: &[(ItemId, i64, i64)], at: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT INTO front_stats(market, item_id, at, pairs, falls) VALUES (?1, ?2, ?3, ?4, ?5)
                 ON CONFLICT(market, item_id) DO UPDATE SET pairs = excluded.pairs, falls = excluded.falls",
            )?;
            for (item, pairs, falls) in rows {
                n += stmt.execute(params![market, item, at, pairs, falls])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// (at, hours, curve, undercut share, scan pairs, scan falls) of an item.
    pub fn front_stats(&self, market: &MarketKey, item: ItemId) -> Result<Option<(Timestamp, i64, Option<String>, Option<f64>, Option<i64>, Option<i64>)>> {
        Ok(self
            .conn
            .query_row(
                "SELECT at, hours, curve, undercut, pairs, falls FROM front_stats WHERE market = ?1 AND item_id = ?2",
                params![market.id(), item],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?)),
            )
            .optional()?)
    }

    /// The value of a day's plan for a character (copper: its median, and
    /// its band when known; minutes when measured), the first of the day
    /// kept.
    pub fn put_plan_value(&self, day: i64, character_id: &str, market: &str, expected: i64, low: Option<i64>, high: Option<i64>, gold: i64, minutes: Option<f64>) -> Result<()> {
        self.conn.execute(
            "INSERT OR IGNORE INTO plan_value(day, character_id, market, expected, low, high, gold, minutes) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            params![day, character_id, market, expected, low, high, gold, minutes],
        )?;
        Ok(())
    }

    /// (day, character, market, expected, gold) of the plans from `from_day`.
    pub fn plan_values(&self, from_day: i64) -> Result<Vec<(i64, String, String, i64, i64)>> {
        let mut stmt = self.conn.prepare_cached("SELECT day, character_id, market, expected, gold FROM plan_value WHERE day >= ?1 ORDER BY day")?;
        let rows = stmt.query_map([from_day], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// The odds said of a gold goal on a day (the first of the day stays).
    pub fn put_goal_day(&self, r: &GoalLogRow) -> Result<()> {
        self.conn.execute(
            "INSERT OR IGNORE INTO goal_log(day, goal, deadline, gold, tenths, needed, plan) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![r.day, r.goal, r.deadline, r.gold, r.tenths, r.needed, r.plan],
        )?;
        Ok(())
    }

    /// The days of a gold goal (`goal`, `deadline`), oldest first; every
    /// goal's when `goal` is `None`.
    pub fn goal_days(&self, goal: Option<(i64, i64)>) -> Result<Vec<GoalLogRow>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT day, goal, deadline, gold, tenths, needed, plan, reached, final_gold FROM goal_log
             WHERE (?1 IS NULL OR (goal = ?1 AND deadline = ?2)) ORDER BY deadline, goal, day",
        )?;
        let rows = stmt.query_map(params![goal.map(|g| g.0), goal.map(|g| g.1)], |r| {
            Ok(GoalLogRow {
                day: r.get(0)?,
                goal: r.get(1)?,
                deadline: r.get(2)?,
                gold: r.get(3)?,
                tenths: r.get(4)?,
                needed: r.get(5)?,
                plan: r.get(6)?,
                reached: r.get(7)?,
                final_gold: r.get(8)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// What came of a goal at its deadline, on every day said of it.
    pub fn set_goal_outcome(&self, goal: i64, deadline: i64, reached: bool, final_gold: i64) -> Result<usize> {
        Ok(self.conn.execute(
            "UPDATE goal_log SET reached = ?3, final_gold = ?4 WHERE goal = ?1 AND deadline = ?2 AND reached IS NULL",
            params![goal, deadline, reached, final_gold],
        )?)
    }

    /// Days of play as the addon measured them (a day seen again takes the
    /// larger figures: the addon only adds to a day).
    pub fn upsert_play_time(&mut self, days: &[capital_core::record::PlayDay]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT INTO play_time(character_id, day, seconds, auction, mail, craft, posts, buys, crafts, cancels, hours)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
                 ON CONFLICT(character_id, day) DO UPDATE SET seconds = MAX(play_time.seconds, excluded.seconds),
                    auction = MAX(play_time.auction, excluded.auction), mail = MAX(play_time.mail, excluded.mail),
                    craft = MAX(play_time.craft, excluded.craft), posts = MAX(play_time.posts, excluded.posts),
                    buys = MAX(play_time.buys, excluded.buys), crafts = MAX(play_time.crafts, excluded.crafts),
                    cancels = MAX(play_time.cancels, excluded.cancels), hours = play_time.hours | excluded.hours",
            )?;
            for d in days {
                n += stmt.execute(params![d.character_id, d.day, d.seconds, d.auction, d.mail, d.craft, d.posts, d.buys, d.crafts, d.cancels, d.hours])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// Days of play from `from_day` on, every character.
    pub fn play_days(&self, from_day: i64) -> Result<Vec<capital_core::record::PlayDay>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT character_id, day, seconds, auction, mail, craft, posts, buys, crafts, cancels, hours FROM play_time WHERE day >= ?1 ORDER BY day, character_id",
        )?;
        let rows = stmt.query_map([from_day], |r| {
            Ok(capital_core::record::PlayDay {
                character_id: r.get(0)?,
                day: r.get(1)?,
                seconds: r.get(2)?,
                auction: r.get(3)?,
                mail: r.get(4)?,
                craft: r.get(5)?,
                posts: r.get(6)?,
                buys: r.get(7)?,
                crafts: r.get(8)?,
                cancels: r.get(9)?,
                hours: r.get(10)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    // ------------------------------------------------------ merchant offers

    /// Replaces the inventory of each merchant present in `offers` when the
    /// observation is at least as recent as the stored one. An offer keeps
    /// the client build it was seen under and the character who saw it
    /// ([`capital_core::merchant::SeenOffer`]; a plain offer knows neither).
    pub fn upsert_merchant_offers<O: Clone + Into<capital_core::merchant::SeenOffer>>(&mut self, offers: &[O]) -> Result<usize> {
        let offers: Vec<capital_core::merchant::SeenOffer> = offers.iter().cloned().map(Into::into).collect();
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut npcs: Vec<(u32, i64)> = offers.iter().map(|o| (o.npc_id, o.seen_at)).collect();
            npcs.sort_unstable();
            npcs.dedup_by_key(|(id, _)| *id);
            let mut newest = tx.prepare_cached("SELECT MAX(seen_at) FROM merchant_offers WHERE npc_id = ?1")?;
            let mut clear = tx.prepare_cached("DELETE FROM merchant_offers WHERE npc_id = ?1")?;
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO merchant_offers(npc_id, item_id, seen_by, merchant, faction, price, stack, available, favor, seen_at, build)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            )?;
            for (npc, _) in npcs {
                let seen = offers.iter().filter(|o| o.npc_id == npc).map(|o| o.seen_at).max().unwrap_or(0);
                let stored: Option<i64> = newest.query_row([npc], |r| r.get(0))?;
                if stored.is_some_and(|s| s > seen) {
                    continue;
                }
                clear.execute([npc])?;
                for o in offers.iter().filter(|o| o.npc_id == npc) {
                    let by = o.character.as_deref().unwrap_or("");
                    n += put.execute(params![o.npc_id, o.item_id, by, o.merchant, o.faction, o.price, o.stack, o.available, o.favor, o.seen_at, o.build])?;
                }
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The offers in use ([`capital_core::merchant::current_offers`]): one
    /// for each merchant and item, seen under the newest client build (the
    /// offers' own and the client's, [`Store::note_client_build`]), the
    /// latest seen.
    pub fn merchant_offers(&self) -> Result<Vec<capital_core::merchant::MerchantOffer>> {
        let client = self.setting(CLIENT_BUILD)?;
        Ok(capital_core::merchant::current_offers(&self.seen_merchant_offers()?, client.as_deref(), None))
    }

    /// [`Store::merchant_offers`] for a character: the price it saw itself
    /// at a merchant it visited, else the latest seen.
    pub fn merchant_offers_of(&self, character_id: &str) -> Result<Vec<capital_core::merchant::MerchantOffer>> {
        let client = self.setting(CLIENT_BUILD)?;
        Ok(capital_core::merchant::current_offers(&self.seen_merchant_offers()?, client.as_deref(), Some(character_id)))
    }

    /// Every offer stored, whoever saw it under whichever build.
    pub fn seen_merchant_offers(&self) -> Result<Vec<capital_core::merchant::SeenOffer>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT npc_id, item_id, merchant, faction, price, stack, available, favor, seen_at, build, seen_by FROM merchant_offers ORDER BY npc_id, item_id, seen_by",
        )?;
        let rows = stmt.query_map([], |r| {
            let by: String = r.get(10)?;
            Ok(capital_core::merchant::SeenOffer {
                offer: capital_core::merchant::MerchantOffer {
                    npc_id: r.get(0)?,
                    item_id: r.get(1)?,
                    merchant: r.get(2)?,
                    faction: r.get(3)?,
                    price: r.get(4)?,
                    stack: r.get(5)?,
                    available: r.get(6)?,
                    favor: r.get(7)?,
                    seen_at: r.get(8)?,
                },
                build: r.get(9)?,
                character: Some(by).filter(|b| !b.is_empty()),
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// The game client's build the last save came from: the newest one
    /// is kept (an offer seen under an older build is no longer used).
    pub fn note_client_build(&self, build: &str) -> Result<()> {
        let build = build.trim();
        if build.is_empty() || build.len() > 40 {
            return Ok(());
        }
        let old = self.setting(CLIENT_BUILD)?;
        if old.as_deref().is_some_and(|o| capital_core::merchant::compare_builds(o, build) != std::cmp::Ordering::Less) {
            return Ok(());
        }
        self.set_setting(CLIENT_BUILD, build)
    }

    /// The build the newest save came from: the client played now, kept
    /// even when it is older than the one known (a build no client has, in
    /// a save another addon wrote into, would otherwise be the newest for
    /// good). An offer seen under a newer one counts as of no known build:
    /// not used until it is seen again.
    pub fn set_client_build(&self, build: &str) -> Result<()> {
        let build = build.trim();
        if build.is_empty() || build.len() > 40 {
            return Ok(());
        }
        let seen: Vec<String> = {
            let mut stmt = self.conn.prepare_cached("SELECT DISTINCT build FROM merchant_offers WHERE build IS NOT NULL")?;
            let rows = stmt.query_map([], |r| r.get(0))?;
            rows.collect::<std::result::Result<_, _>>()?
        };
        for b in seen.iter().filter(|b| capital_core::merchant::compare_builds(b, build) == std::cmp::Ordering::Greater) {
            self.conn.execute("UPDATE merchant_offers SET build = NULL WHERE build = ?1", [b])?;
        }
        self.set_setting(CLIENT_BUILD, build)
    }

    // ------------------------------------------------------- world catalogue

    /// The files of the world data set kept, without their bodies.
    pub fn world_files(&self) -> Result<Vec<WorldFile>> {
        let mut stmt = self.conn.prepare_cached("SELECT build, dataset, records, collected, fetched_at, LENGTH(body) FROM world_file ORDER BY build, dataset")?;
        let rows = stmt.query_map([], |r| Ok(WorldFile { build: r.get(0)?, dataset: r.get(1)?, records: r.get(2)?, collected: r.get(3)?, fetched_at: r.get(4)?, bytes: r.get(5)? }))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// What was kept of every file: (build, dataset, body).
    pub fn world_file_bodies(&self) -> Result<Vec<(String, String, String)>> {
        let mut stmt = self.conn.prepare_cached("SELECT build, dataset, body FROM world_file ORDER BY build, dataset")?;
        let rows = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Keeps a file of the world data set (replacing the build's earlier
    /// copy of it).
    pub fn put_world_file(&self, f: &WorldFile, body: &str) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO world_file(build, dataset, records, collected, fetched_at, body) VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            params![f.build, f.dataset, f.records, f.collected, f.fetched_at, body],
        )?;
        Ok(())
    }

    /// Replaces the merged catalogue with `c`, in one transaction.
    pub fn replace_world(&mut self, c: &capital_core::world::WorldCatalogue) -> Result<()> {
        let tx = self.conn.transaction()?;
        for t in ["world_merchant", "world_offer", "world_source", "world_drop", "world_creature", "world_object", "world_trainer", "world_training"] {
            tx.execute(&format!("DELETE FROM {t}"), [])?;
        }
        {
            let mut put = tx.prepare("INSERT OR REPLACE INTO world_merchant(npc_id, name, side, map_id, x, y, repairs, build) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)")?;
            for m in &c.merchants {
                put.execute(params![m.npc_id, m.name, m.side, m.map_id, m.x, m.y, m.repairs, m.build])?;
            }
            let mut put = tx.prepare("INSERT OR REPLACE INTO world_offer(npc_id, item_id, costs, stack, stock, build) VALUES (?1, ?2, ?3, ?4, ?5, ?6)")?;
            for o in &c.offers {
                put.execute(params![o.npc_id, o.item_id, serde_json::to_string(&o.costs).unwrap_or_else(|_| "[]".into()), o.stack, o.stock, o.build])?;
            }
            let mut put = tx.prepare(
                "INSERT OR REPLACE INTO world_source(key, kind, id, spell, windows, looked, empty, coins, copper, copper_windows, level_min, level_max, positions, build)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)",
            )?;
            for s in &c.sources {
                let positions: Vec<(u32, f64, f64)> = s.positions.iter().map(|(m, x, y)| (*m, (x * 10.0).round() / 10.0, (y * 10.0).round() / 10.0)).collect();
                put.execute(params![
                    s.key,
                    s.kind,
                    s.id,
                    s.spell,
                    s.windows as i64,
                    s.looked as i64,
                    s.empty as i64,
                    s.coins as i64,
                    s.copper as i64,
                    s.copper_windows as i64,
                    s.level_min,
                    s.level_max,
                    serde_json::to_string(&positions).unwrap_or_else(|_| "[]".into()),
                    s.build
                ])?;
            }
            let mut put = tx.prepare("INSERT OR REPLACE INTO world_drop(source, item_id, drops, quantity, windows, quest) VALUES (?1, ?2, ?3, ?4, ?5, ?6)")?;
            for d in &c.drops {
                put.execute(params![d.source, d.item_id, d.drops as i64, d.quantity as i64, d.windows as i64, d.quest])?;
            }
            let mut put = tx.prepare("INSERT OR REPLACE INTO world_creature(npc_id, name, level_min, level_max, classification) VALUES (?1, ?2, ?3, ?4, ?5)")?;
            for cr in &c.creatures {
                put.execute(params![cr.npc_id, cr.name, cr.level_min, cr.level_max, cr.classification])?;
            }
            let mut put = tx.prepare("INSERT OR REPLACE INTO world_object(object_id, name) VALUES (?1, ?2)")?;
            for (id, name) in &c.objects {
                put.execute(params![id, name])?;
            }
            let mut put = tx.prepare("INSERT OR REPLACE INTO world_trainer(npc_id, name, side, map_id, x, y, kind, build) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)")?;
            for t in &c.trainers {
                put.execute(params![t.npc_id, t.name, t.side, t.map_id, t.x, t.y, t.kind, t.build])?;
            }
            let mut put = tx.prepare("INSERT OR REPLACE INTO world_training(npc_id, spell_id, level, skill, cost) VALUES (?1, ?2, ?3, ?4, ?5)")?;
            for t in &c.trainings {
                put.execute(params![t.npc_id, t.spell_id, t.level, t.skill, t.cost])?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// The catalogue's merchants, by id.
    pub fn world_merchants(&self) -> Result<HashMap<u32, capital_core::world::CatalogueMerchant>> {
        let mut stmt = self.conn.prepare_cached("SELECT npc_id, name, side, map_id, x, y, repairs, build FROM world_merchant")?;
        let rows = stmt.query_map([], |r| {
            Ok(capital_core::world::CatalogueMerchant { npc_id: r.get(0)?, name: r.get(1)?, side: r.get(2)?, map_id: r.get(3)?, x: r.get(4)?, y: r.get(5)?, repairs: r.get(6)?, build: r.get(7)? })
        })?;
        let mut out = HashMap::new();
        for m in rows {
            let m = m?;
            out.insert(m.npc_id, m);
        }
        Ok(out)
    }

    /// The catalogue's offers: of one item, or all of them.
    pub fn world_offers(&self, item: Option<ItemId>) -> Result<Vec<capital_core::world::CatalogueOffer>> {
        let sql = "SELECT npc_id, item_id, costs, stack, stock, build FROM world_offer WHERE ?1 IS NULL OR item_id = ?1 ORDER BY item_id, npc_id";
        let mut stmt = self.conn.prepare_cached(sql)?;
        let rows = stmt.query_map(params![item], |r| {
            let costs: String = r.get(2)?;
            Ok(capital_core::world::CatalogueOffer { npc_id: r.get(0)?, item_id: r.get(1)?, costs: serde_json::from_str(&costs).unwrap_or_default(), stack: r.get(3)?, stock: r.get(4)?, build: r.get(5)? })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    fn world_source_row(r: &Row) -> rusqlite::Result<capital_core::world::CatalogueSource> {
        let positions: String = r.get(12)?;
        let n = |i: usize| -> rusqlite::Result<u64> { Ok(r.get::<_, i64>(i)?.max(0) as u64) };
        Ok(capital_core::world::CatalogueSource {
            key: r.get(0)?,
            kind: r.get(1)?,
            id: r.get(2)?,
            spell: r.get(3)?,
            windows: n(4)?,
            looked: n(5)?,
            empty: n(6)?,
            coins: n(7)?,
            copper: n(8)?,
            copper_windows: n(9)?,
            level_min: r.get(10)?,
            level_max: r.get(11)?,
            positions: serde_json::from_str(&positions).unwrap_or_default(),
            build: r.get(13)?,
        })
    }

    /// The catalogue's sources of loot: those dropping `item` (with its
    /// counts), or every source when `item` is `None` (each with no drop).
    pub fn world_sources(&self, item: Option<ItemId>) -> Result<Vec<(capital_core::world::CatalogueSource, Option<capital_core::world::CatalogueDrop>)>> {
        const COLUMNS: &str = "s.key, s.kind, s.id, s.spell, s.windows, s.looked, s.empty, s.coins, s.copper, s.copper_windows, s.level_min, s.level_max, s.positions, s.build";
        match item {
            Some(item) => {
                let mut stmt = self.conn.prepare_cached(&format!("SELECT {COLUMNS}, d.drops, d.quantity, d.windows, d.quest FROM world_drop d JOIN world_source s ON s.key = d.source WHERE d.item_id = ?1"))?;
                let rows = stmt.query_map([item], |r| {
                    let s = Self::world_source_row(r)?;
                    let n = |i: usize| -> rusqlite::Result<u64> { Ok(r.get::<_, i64>(i)?.max(0) as u64) };
                    let d = capital_core::world::CatalogueDrop { source: s.key.clone(), item_id: item, drops: n(14)?, quantity: n(15)?, windows: n(16)?, quest: r.get(17)? };
                    Ok((s, Some(d)))
                })?;
                Ok(rows.collect::<std::result::Result<_, _>>()?)
            }
            None => {
                let mut stmt = self.conn.prepare_cached(&format!("SELECT {COLUMNS} FROM world_source s"))?;
                let rows = stmt.query_map([], |r| Ok((Self::world_source_row(r)?, None)))?;
                Ok(rows.collect::<std::result::Result<_, _>>()?)
            }
        }
    }

    /// Every item of every source, by source key.
    pub fn world_drops(&self) -> Result<HashMap<String, Vec<capital_core::world::CatalogueDrop>>> {
        let mut stmt = self.conn.prepare_cached("SELECT source, item_id, drops, quantity, windows, quest FROM world_drop ORDER BY source, item_id")?;
        let rows = stmt.query_map([], |r| {
            let n = |i: usize| -> rusqlite::Result<u64> { Ok(r.get::<_, i64>(i)?.max(0) as u64) };
            Ok(capital_core::world::CatalogueDrop { source: r.get(0)?, item_id: r.get(1)?, drops: n(2)?, quantity: n(3)?, windows: n(4)?, quest: r.get(5)? })
        })?;
        let mut out: HashMap<String, Vec<capital_core::world::CatalogueDrop>> = HashMap::new();
        for d in rows {
            let d = d?;
            out.entry(d.source.clone()).or_default().push(d);
        }
        Ok(out)
    }

    /// The catalogue's creatures, by id.
    pub fn world_creatures(&self) -> Result<HashMap<u32, capital_core::world::CatalogueCreature>> {
        let mut stmt = self.conn.prepare_cached("SELECT npc_id, name, level_min, level_max, classification FROM world_creature")?;
        let rows = stmt.query_map([], |r| Ok(capital_core::world::CatalogueCreature { npc_id: r.get(0)?, name: r.get(1)?, level_min: r.get(2)?, level_max: r.get(3)?, classification: r.get(4)? }))?;
        let mut out = HashMap::new();
        for c in rows {
            let c = c?;
            out.insert(c.npc_id, c);
        }
        Ok(out)
    }

    /// The English names of the catalogue's objects, by id.
    pub fn world_objects(&self) -> Result<HashMap<u32, String>> {
        let mut stmt = self.conn.prepare_cached("SELECT object_id, name FROM world_object")?;
        let rows = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// The trainers teaching any of `spells`, with what each asks.
    pub fn world_trainers_teaching(&self, spells: &[u32]) -> Result<Vec<(capital_core::world::CatalogueTrainer, capital_core::world::CatalogueTraining)>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT t.npc_id, t.name, t.side, t.map_id, t.x, t.y, t.kind, t.build, s.spell_id, s.level, s.skill, s.cost
             FROM world_training s JOIN world_trainer t ON t.npc_id = s.npc_id WHERE s.spell_id = ?1",
        )?;
        let mut out = Vec::new();
        for spell in spells {
            let rows = stmt.query_map([spell], |r| {
                Ok((
                    capital_core::world::CatalogueTrainer { npc_id: r.get(0)?, name: r.get(1)?, side: r.get(2)?, map_id: r.get(3)?, x: r.get(4)?, y: r.get(5)?, kind: r.get(6)?, build: r.get(7)? },
                    capital_core::world::CatalogueTraining { npc_id: r.get(0)?, spell_id: r.get(8)?, level: r.get(9)?, skill: r.get(10)?, cost: r.get(11)? },
                ))
            })?;
            for row in rows {
                out.push(row?);
            }
        }
        Ok(out)
    }

    /// What the catalogue's trainers teach, by spell: the skill asked and
    /// the regular price (who stands better with a trainer pays less).
    pub fn world_lessons(&self) -> Result<HashMap<u32, capital_core::leveling::TrainerFact>> {
        let mut stmt = self.conn.prepare_cached("SELECT spell_id, MIN(skill), MAX(cost) FROM world_training WHERE skill > 0 GROUP BY spell_id")?;
        let rows = stmt.query_map([], |r| Ok((r.get(0)?, capital_core::leveling::TrainerFact { skill: r.get(1)?, cost: r.get(2)? })))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Rows of each table of the merged catalogue.
    pub fn world_counts(&self) -> Result<BTreeMap<String, i64>> {
        let mut out = BTreeMap::new();
        for table in ["world_file", "world_merchant", "world_offer", "world_source", "world_drop", "world_creature", "world_object", "world_trainer", "world_training"] {
            let n: i64 = self.conn.query_row(&format!("SELECT COUNT(*) FROM {table}"), [], |r| r.get(0))?;
            out.insert(table.to_string(), n);
        }
        Ok(out)
    }

    // ------------------------------------------------------- demand profile

    /// Stores one demand profile (`key` → units sold per day).
    pub fn insert_demand_profile(&mut self, market: &MarketKey, at: Timestamp, entries: &BTreeMap<String, f64>) -> Result<()> {
        let tx = self.conn.transaction()?;
        {
            let mut put = tx.prepare_cached("INSERT OR REPLACE INTO demand_profile(market, at, key, units) VALUES (?1, ?2, ?3, ?4)")?;
            for (k, v) in entries.iter().filter(|(_, v)| v.is_finite() && **v >= 0.0) {
                put.execute(params![market.id(), at, k, v])?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// Demand profiles since `since`, oldest first.
    pub fn demand_profiles(&self, market: &MarketKey, since: Timestamp) -> Result<Vec<(Timestamp, BTreeMap<String, f64>)>> {
        let mut stmt = self.conn.prepare_cached("SELECT at, key, units FROM demand_profile WHERE market = ?1 AND at >= ?2 ORDER BY at, key")?;
        let rows = stmt.query_map(params![market.id(), since], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?, r.get::<_, f64>(2)?)))?;
        let mut out: Vec<(Timestamp, BTreeMap<String, f64>)> = Vec::new();
        for row in rows {
            let (at, k, v) = row?;
            match out.last_mut() {
                Some((t, m)) if *t == at => {
                    m.insert(k, v);
                }
                _ => out.push((at, BTreeMap::from([(k, v)]))),
            }
        }
        Ok(out)
    }

    // ------------------------------------------------------------ raw scans

    pub fn last_scan(&self, market: &MarketKey) -> Result<Vec<RawAuction>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT auction_id, item_id, variant, quantity, unit_price, time_left FROM last_scan WHERE market = ?1",
        )?;
        let rows = stmt.query_map([market.id()], |r| {
            let tl: String = r.get(5)?;
            Ok(RawAuction {
                id: r.get::<_, i64>(0)? as u64,
                item_id: r.get(1)?,
                variant: r.get(2)?,
                quantity: r.get::<_, i64>(3)?.max(0) as u64,
                unit_price: r.get(4)?,
                time_left: TimeLeft::parse(&tl).unwrap_or(TimeLeft::Short),
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn replace_last_scan(&mut self, market: &MarketKey, auctions: &[RawAuction]) -> Result<()> {
        let tx = self.conn.transaction()?;
        tx.execute("DELETE FROM last_scan WHERE market = ?1", [market.id()])?;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT OR IGNORE INTO last_scan(market, auction_id, item_id, variant, quantity, unit_price, time_left)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            )?;
            let m = market.id();
            for a in auctions {
                stmt.execute(params![m, a.id as i64, a.item_id, a.variant, a.quantity as i64, a.unit_price, a.time_left.as_str()])?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// Records the sales the house's own scans inferred over an interval
    /// ending at `at`.
    pub fn record_sales(&mut self, market: &MarketKey, at: Timestamp, seconds: i64, sales: &[SalesEstimate]) -> Result<()> {
        let tx = self.conn.transaction()?;
        tx.execute(
            "INSERT OR REPLACE INTO sales_intervals(market, source, at, seconds) VALUES (?1, ?2, ?3, ?4)",
            params![market.id(), SCAN_SALES, at, seconds],
        )?;
        {
            let mut stmt = tx.prepare_cached("INSERT OR REPLACE INTO sales(market, source, item_id, at, units, value) VALUES (?1, ?2, ?3, ?4, ?5, ?6)")?;
            for s in sales {
                stmt.execute(params![market.id(), SCAN_SALES, s.item_id, at, s.units as i64, s.value])?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// Records hours of sales measured by another source (`source`): the
    /// hours observed (each a full hour, by its start) and the units sold
    /// in them, `(item, hour, units, value)`. An hour given again replaces
    /// what it held. Returns the rows written.
    pub fn record_hourly_sales(&mut self, market: &MarketKey, source: &str, hours: &[Timestamp], rows: &[(ItemId, Timestamp, u64, i64)]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let m = market.id();
        let mut n = 0;
        {
            let mut hour = tx.prepare_cached("INSERT OR REPLACE INTO sales_intervals(market, source, at, seconds) VALUES (?1, ?2, ?3, 3600)")?;
            for at in hours {
                n += hour.execute(params![m, source, at])?;
            }
            let mut row = tx.prepare_cached("INSERT OR REPLACE INTO sales(market, source, item_id, at, units, value) VALUES (?1, ?2, ?3, ?4, ?5, ?6)")?;
            for (item, at, units, value) in rows.iter().filter(|r| r.2 > 0) {
                n += row.execute(params![m, source, item, at, *units as i64, value])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// Forgets the hours of sales of `source` at a house after `at`, the
    /// time of its latest snapshot: none can be true (kept from a snapshot
    /// dated in the future, they would count in every window for ever).
    pub fn forget_sales_after(&mut self, market: &MarketKey, source: &str, at: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = tx.execute("DELETE FROM sales WHERE market = ?1 AND source = ?2 AND at > ?3", params![market.id(), source, at])?;
        n += tx.execute("DELETE FROM sales_intervals WHERE market = ?1 AND source = ?2 AND at > ?3", params![market.id(), source, at])?;
        tx.commit()?;
        Ok(n)
    }

    /// The source of a house's sales since `since`, observed first: the
    /// sales auctionhouse.tk.gg measured, once it observed
    /// [`OBSERVED_MIN_SECONDS`]; else the one that observed it longest (the
    /// house's own scans, sales inferred from two scans, on a tie), with
    /// its seconds.
    pub fn sales_source(&self, market: &MarketKey, since: Timestamp) -> Result<Option<(String, i64)>> {
        self.sales_source_from(market, since, OBSERVED_MIN_SECONDS)
    }

    /// [`Store::sales_source`] for a reader that needs `observed` seconds of
    /// sales hour by hour (the hourly curves ask for 72 hours):
    /// auctionhouse.tk.gg's once it has them, else the source that observed
    /// the house longest.
    pub fn sales_source_from(&self, market: &MarketKey, since: Timestamp, observed: i64) -> Result<Option<(String, i64)>> {
        Ok(self
            .conn
            .query_row(
                "SELECT source, SUM(seconds) AS s FROM sales_intervals WHERE market = ?1 AND at >= ?2 GROUP BY source
                 HAVING s > 0 ORDER BY (source = ?3 AND s >= ?4) DESC, s DESC, source = 'blizzard' DESC LIMIT 1",
                params![market.id(), since, TK_SOURCE, observed],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)),
            )
            .optional()?)
    }

    /// Units sold per day per item, from inferred sales since `since`
    /// (total units over the total observed interval time). Items with no
    /// inferred sale get 0 when at least `min_hours` of intervals exist.
    pub fn sold_per_day(&self, market: &MarketKey, since: Timestamp, min_hours: i64) -> Result<Option<HashMap<ItemId, f64>>> {
        let (observed, rates) = self.sales_observation(market, since)?;
        Ok((observed >= min_hours * 3_600).then_some(rates))
    }

    /// Seconds of market observed since `since`, and the units sold per day
    /// of every item seen selling in them, from the source that observed it
    /// longest ([`Store::sales_observed`]).
    pub fn sales_observation(&self, market: &MarketKey, since: Timestamp) -> Result<(i64, HashMap<ItemId, f64>)> {
        Ok(self.sales_observed(market, since)?.map(|o| (o.seconds, o.rates)).unwrap_or_default())
    }

    /// The sales of a house since `since` from one source: the one that
    /// observed it longest. Only the sales of the hours it observed count
    /// (a source can hold an item's older hours, downloaded on their own).
    pub fn sales_observed(&self, market: &MarketKey, since: Timestamp) -> Result<Option<SalesObservation>> {
        let Some((source, seconds)) = self.sales_source(market, since)? else { return Ok(None) };
        let mut stmt = self.conn.prepare_cached(
            "SELECT item_id, SUM(units) FROM sales WHERE market = ?1 AND source = ?3 AND at >= ?2
               AND at IN (SELECT at FROM sales_intervals WHERE market = ?1 AND source = ?3 AND at >= ?2)
             GROUP BY item_id",
        )?;
        let rows = stmt.query_map(params![market.id(), since, source], |r| Ok((r.get::<_, ItemId>(0)?, r.get::<_, i64>(1)?)))?;
        let mut rates = HashMap::new();
        for row in rows {
            let (item, units) = row?;
            rates.insert(item, units as f64 * DAY as f64 / seconds as f64);
        }
        Ok(Some(SalesObservation { source, seconds, rates }))
    }

    /// Units sold since `since`, per item and per day of 24 hours from
    /// `since` (each day by its start): an interval counts in the day it
    /// ends (the scans are hourly). From the source that observed the
    /// house longest.
    pub fn sales_by_day(&self, market: &MarketKey, since: Timestamp) -> Result<HashMap<ItemId, Vec<(Timestamp, u64)>>> {
        let Some((source, _)) = self.sales_source(market, since)? else { return Ok(HashMap::new()) };
        let mut stmt = self.conn.prepare_cached(
            "SELECT item_id, (at - 1 - ?2) / 86400 AS d, SUM(units) FROM sales WHERE market = ?1 AND source = ?3 AND at > ?2
               AND at IN (SELECT at FROM sales_intervals WHERE market = ?1 AND source = ?3 AND at > ?2)
             GROUP BY item_id, d ORDER BY item_id, d",
        )?;
        let rows = stmt.query_map(params![market.id(), since, source], |r| Ok((r.get::<_, ItemId>(0)?, r.get::<_, i64>(1)?, r.get::<_, i64>(2)?)))?;
        let mut out: HashMap<ItemId, Vec<(Timestamp, u64)>> = HashMap::new();
        for row in rows {
            let (item, d, units) = row?;
            out.entry(item).or_default().push((since + d * DAY, units.max(0) as u64));
        }
        Ok(out)
    }

    /// One item's units sold since `since` per day of 24 hours from `since`
    /// (as [`Store::sales_by_day`] counts them, from the same source).
    pub fn item_sales_by_day(&self, market: &MarketKey, item: ItemId, since: Timestamp) -> Result<HashMap<Timestamp, u64>> {
        let Some((source, _)) = self.sales_source(market, since)? else { return Ok(HashMap::new()) };
        let mut stmt = self.conn.prepare_cached(
            "SELECT (at - 1 - ?2) / 86400 AS d, SUM(units) FROM sales WHERE market = ?1 AND source = ?3 AND item_id = ?4 AND at > ?2
               AND at IN (SELECT at FROM sales_intervals WHERE market = ?1 AND source = ?3 AND at > ?2)
             GROUP BY d",
        )?;
        let rows = stmt.query_map(params![market.id(), since, source, item], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?)))?;
        rows.map(|r| r.map(|(d, units)| (since + d * DAY, units.max(0) as u64)).map_err(Into::into)).collect()
    }

    /// Seconds observed since `since`, per day of 24 hours from `since` (as
    /// [`Store::sales_by_day`] counts them, from the same source).
    pub fn scanned_by_day(&self, market: &MarketKey, since: Timestamp) -> Result<Vec<(Timestamp, i64)>> {
        let Some((source, _)) = self.sales_source(market, since)? else { return Ok(Vec::new()) };
        let mut stmt = self.conn.prepare_cached(
            "SELECT (at - 1 - ?2) / 86400 AS d, SUM(seconds) FROM sales_intervals WHERE market = ?1 AND source = ?3 AND at > ?2 GROUP BY d ORDER BY d",
        )?;
        let rows = stmt.query_map(params![market.id(), since, source], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?)))?;
        rows.map(|r| r.map(|(d, secs)| (since + d * DAY, secs)).map_err(Into::into)).collect()
    }

    /// Each hour's units sold of the items of a house from `source`, from
    /// `since`, with the hours observed: `(hours, item -> [(hour, units)])`
    /// (the hourly sales a replay can follow).
    pub fn hourly_sales(&self, market: &MarketKey, source: &str, since: Timestamp) -> Result<(Vec<Timestamp>, HashMap<ItemId, Vec<(Timestamp, u64)>>)> {
        let mut hours = self.conn.prepare_cached("SELECT at FROM sales_intervals WHERE market = ?1 AND source = ?2 AND at >= ?3 ORDER BY at")?;
        let hours: Vec<Timestamp> = hours.query_map(params![market.id(), source, since], |r| r.get(0))?.collect::<std::result::Result<_, _>>()?;
        let mut stmt = self.conn.prepare_cached("SELECT item_id, at, units FROM sales WHERE market = ?1 AND source = ?2 AND at >= ?3 ORDER BY item_id, at")?;
        let rows = stmt.query_map(params![market.id(), source, since], |r| Ok((r.get::<_, ItemId>(0)?, r.get::<_, i64>(1)?, r.get::<_, i64>(2)?)))?;
        let mut out: HashMap<ItemId, Vec<(Timestamp, u64)>> = HashMap::new();
        for row in rows {
            let (item, at, units) = row?;
            out.entry(item).or_default().push((at, units.max(0) as u64));
        }
        Ok((hours, out))
    }

    /// Adds history points of `source` only where an item has none yet in
    /// the same period of `bucket` seconds (an hour, a day), from any
    /// source: the gaps of a house's history, never over a point it has.
    /// Returns the points added.
    pub fn fill_history(&mut self, market: &MarketKey, source: &str, rows: &[(ItemId, HistoryRow)], bucket: i64) -> Result<usize> {
        self.usual.replace(None);
        let bucket = bucket.max(1);
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut has = tx.prepare_cached("SELECT 1 FROM price_history WHERE market = ?1 AND item_id = ?2 AND at >= ?3 AND at < ?4 LIMIT 1")?;
            let mut add = tx.prepare_cached(
                "INSERT OR IGNORE INTO price_history(market, item_id, at, min_buyout, market_value, quantity, source)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            )?;
            let m = market.id();
            for (item, r) in rows.iter().filter(|(_, r)| r.min_buyout > 0 || r.market_value > 0) {
                let from = r.at.div_euclid(bucket) * bucket;
                if has.exists(params![m, item, from, from + bucket])? {
                    continue;
                }
                n += add.execute(params![m, item, r.at, r.min_buyout, r.market_value, r.quantity as i64, source])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    // ------------------------------------------------ the player's disenchants

    /// Stores the addon's running totals of the player's own disenchants by
    /// band. A band's count only grows: a save that holds fewer of a band
    /// than the store (an older save) leaves it as it is. Quantities only,
    /// never gold. Returns the bands written.
    pub fn upsert_disenchant_bands(&mut self, bands: &[(String, capital_core::disenchant::ObservedBand)], at: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut put = tx.prepare_cached(
                "INSERT INTO disenchant_band(band, n, results, seen_at) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(band) DO UPDATE SET n = excluded.n, results = excluded.results, seen_at = excluded.seen_at
                 WHERE excluded.n >= disenchant_band.n",
            )?;
            for (band, b) in bands.iter().filter(|(_, b)| b.n > 0) {
                n += put.execute(params![band, b.n, serde_json::to_string(&b.results)?, at])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The player's own disenchants by band (the key the addon writes).
    pub fn disenchant_bands(&self) -> Result<HashMap<String, capital_core::disenchant::ObservedBand>> {
        let mut stmt = self.conn.prepare_cached("SELECT band, n, results FROM disenchant_band")?;
        let rows = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?, r.get::<_, String>(2)?)))?;
        let mut out = HashMap::new();
        for row in rows {
            let (band, n, results) = row?;
            let results: Vec<(ItemId, u64)> = serde_json::from_str(&results).unwrap_or_default();
            out.insert(band, capital_core::disenchant::ObservedBand { n: u32::try_from(n.max(0)).unwrap_or(u32::MAX), results });
        }
        Ok(out)
    }

    /// Stores the player's last disenchants one by one (when, the item,
    /// its band, what came out): the same one read again is kept once.
    pub fn insert_disenchant_log(&mut self, log: &[capital_savedvars::export::DisenchantRecord]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut put = tx.prepare_cached(
                "INSERT OR IGNORE INTO disenchant_log(at, item_id, band, quality, level, results) VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            )?;
            for e in log {
                n += put.execute(params![e.at, e.item_id, e.band, e.quality, e.item_level, serde_json::to_string(&e.results)?])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The player's disenchants from `since`, oldest first.
    pub fn disenchant_log(&self, since: Timestamp) -> Result<Vec<capital_savedvars::export::DisenchantRecord>> {
        let mut stmt = self.conn.prepare_cached("SELECT at, item_id, band, quality, level, results FROM disenchant_log WHERE at >= ?1 ORDER BY at, item_id")?;
        let rows = stmt.query_map([since], |r| {
            let results: String = r.get(5)?;
            Ok(capital_savedvars::export::DisenchantRecord {
                at: r.get(0)?,
                item_id: r.get(1)?,
                band: r.get(2)?,
                quality: r.get(3)?,
                item_level: r.get(4)?,
                results: serde_json::from_str(&results).unwrap_or_default(),
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    // ------------------------------------------------ the farming sessions

    /// Stores farming sessions (`origin`: `addon`, or `yield` for the Yield
    /// addon's). The addon's own replace what is kept of the same session
    /// when it changed (a repair noted after it); another origin never
    /// replaces a session already kept. Returns the sessions written (new
    /// or changed).
    pub fn upsert_farm_sessions(&mut self, sessions: &[capital_core::session::FarmSession], origin: &str) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let sql = if origin == "addon" {
                "INSERT INTO farm_session(character_id, started_at, ended_at, map_id, active, kills, coins, xp, repairs, sources, origin, level, in_group)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
                 ON CONFLICT(character_id, started_at) DO UPDATE SET ended_at = excluded.ended_at, map_id = excluded.map_id, active = excluded.active,
                    kills = excluded.kills, coins = excluded.coins, xp = excluded.xp, repairs = excluded.repairs, sources = excluded.sources, origin = excluded.origin,
                    level = excluded.level, in_group = excluded.in_group
                 WHERE farm_session.origin <> excluded.origin OR farm_session.active <> excluded.active OR farm_session.repairs IS NOT excluded.repairs
                    OR farm_session.sources <> excluded.sources OR farm_session.ended_at <> excluded.ended_at
                    OR farm_session.level IS NOT excluded.level OR farm_session.in_group IS NOT excluded.in_group"
            } else {
                "INSERT OR IGNORE INTO farm_session(character_id, started_at, ended_at, map_id, active, kills, coins, xp, repairs, sources, origin, level, in_group)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)"
            };
            let mut put = tx.prepare_cached(sql)?;
            for s in sessions {
                let sources: Vec<(&str, u64, i64, &Vec<(ItemId, u64)>)> = s.sources.iter().map(|x| (x.key.as_str(), x.count, x.coins, &x.items)).collect();
                n += put.execute(params![
                    s.character_id,
                    s.started_at,
                    s.ended_at,
                    s.map_id,
                    s.active_secs,
                    s.kills as i64,
                    s.coins,
                    s.xp,
                    s.repairs,
                    serde_json::to_string(&sources)?,
                    origin,
                    s.level,
                    s.group
                ])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// A character's farming sessions (every character's with `None`) from
    /// `since`, oldest first, each with its origin.
    pub fn farm_sessions(&self, character_id: Option<&str>, since: Timestamp) -> Result<Vec<(capital_core::session::FarmSession, String)>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT character_id, started_at, ended_at, map_id, active, kills, coins, xp, repairs, sources, origin, level, in_group FROM farm_session
             WHERE (?1 IS NULL OR character_id = ?1) AND started_at >= ?2 ORDER BY started_at, character_id",
        )?;
        let rows = stmt.query_map(params![character_id, since], |r| {
            let sources: String = r.get(9)?;
            let sources: Vec<(String, u64, i64, Vec<(ItemId, u64)>)> = serde_json::from_str(&sources).unwrap_or_default();
            Ok((
                capital_core::session::FarmSession {
                    character_id: r.get(0)?,
                    started_at: r.get(1)?,
                    ended_at: r.get(2)?,
                    map_id: r.get(3)?,
                    active_secs: r.get(4)?,
                    kills: r.get::<_, i64>(5)?.max(0) as u64,
                    coins: r.get(6)?,
                    xp: r.get(7)?,
                    repairs: r.get(8)?,
                    sources: sources.into_iter().map(|(key, count, coins, items)| capital_core::session::SessionSource { key, count, coins, items }).collect(),
                    level: r.get(11)?,
                    group: r.get(12)?,
                },
                r.get::<_, String>(10)?,
            ))
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Stores the addon's running totals of each source. A source's count
    /// only grows: an older save leaves it as it is. Returns those written.
    pub fn upsert_farm_totals(&mut self, totals: &[capital_core::session::FarmTotal]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut put = tx.prepare_cached(
                "INSERT INTO farm_source(character_id, key, count, active, sessions, coins, seen_at, items) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
                 ON CONFLICT(character_id, key) DO UPDATE SET count = excluded.count, active = excluded.active, sessions = excluded.sessions,
                    coins = excluded.coins, seen_at = excluded.seen_at, items = excluded.items
                 WHERE excluded.count >= farm_source.count",
            )?;
            for t in totals {
                n += put.execute(params![t.character_id, t.key, t.count as i64, t.active_secs, t.sessions, t.coins, t.seen_at, serde_json::to_string(&t.items)?])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// A character's running totals of each source.
    pub fn farm_totals(&self, character_id: &str) -> Result<Vec<capital_core::session::FarmTotal>> {
        let mut stmt = self.conn.prepare_cached("SELECT key, count, active, sessions, coins, seen_at, items FROM farm_source WHERE character_id = ?1 ORDER BY key")?;
        let rows = stmt.query_map([character_id], |r| {
            let items: String = r.get(6)?;
            Ok(capital_core::session::FarmTotal {
                character_id: character_id.to_string(),
                key: r.get(0)?,
                count: r.get::<_, i64>(1)?.max(0) as u64,
                active_secs: r.get(2)?,
                sessions: r.get(3)?,
                coins: r.get(4)?,
                seen_at: r.get(5)?,
                items: serde_json::from_str(&items).unwrap_or_default(),
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    // ------------------------------------------------ enchanting services

    /// Stores enchanting services by (character, the addon's id), each with
    /// its ledger line (`name`: the line's name for a service). A service
    /// new to the app is added; one kept is updated when a save says
    /// something else of it (the payment after, the materials paid back,
    /// the player's correction) and is not older than what is kept (its
    /// `updated`, else its time): never added twice. Its ledger line, keyed
    /// by the character and the id, gets the money a later save says (a
    /// note written on it stays). Returns the services new and updated,
    /// and the ledger lines new.
    pub fn upsert_services(&mut self, services: &[capital_core::services::ServiceRecord], name: impl Fn(&capital_core::services::ServiceRecord) -> String) -> Result<ServicesWritten> {
        let tx = self.conn.transaction()?;
        let mut out = ServicesWritten::default();
        {
            let mut get = tx.prepare_cached(&format!("SELECT {SERVICE_COLUMNS} FROM service WHERE character_id = ?1 AND id = ?2"))?;
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO service(character_id, id, at, spell_id, money, enchant, received, mats, own_value, own_cost, tip, tip_items, items_value, updated, fixed)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15)",
            )?;
            let mut line = tx.prepare_cached(
                "INSERT INTO ledger(id, at, character_id, kind, item_id, item_name, quantity, amount, fee, counterparty, note)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
                 ON CONFLICT(id) DO UPDATE SET at = excluded.at, item_name = excluded.item_name, amount = excluded.amount
                 WHERE (ledger.at, ledger.item_name, ledger.amount) IS NOT (excluded.at, excluded.item_name, excluded.amount)",
            )?;
            let mut has_line = tx.prepare_cached("SELECT COUNT(*) FROM ledger WHERE id = ?1")?;
            for s in services {
                if s.id.is_empty() {
                    continue;
                }
                let kept = get.query_row(params![s.character_id, s.id], service_from_row).optional()?;
                if let Some(k) = &kept {
                    if s.updated.unwrap_or(s.at) < k.updated.unwrap_or(k.at) {
                        continue;
                    }
                }
                if kept.as_ref() != Some(s) {
                    put.execute(params![
                        s.character_id,
                        s.id,
                        s.at,
                        s.spell_id.unwrap_or(0),
                        s.money,
                        s.enchant,
                        serde_json::to_string(&s.received)?,
                        s.mats,
                        s.own_value,
                        s.own_cost,
                        s.tip,
                        serde_json::to_string(&s.tip_items)?,
                        s.items_value,
                        s.updated,
                        s.fixed
                    ])?;
                    if kept.is_some() {
                        out.updated += 1;
                    } else {
                        out.new += 1;
                    }
                }
                let e = s.ledger_entry(&name(s));
                let had: i64 = has_line.query_row([&e.id], |r| r.get(0))?;
                line.execute(params![e.id, e.at, e.character_id, e.kind.as_str(), e.item_id, e.item_name, e.quantity as i64, e.amount, e.fee, e.counterparty, e.note])?;
                if had == 0 {
                    out.ledger_new += 1;
                }
            }
        }
        tx.commit()?;
        Ok(out)
    }

    /// Takes away the services the player took off the addon's log, and
    /// their ledger lines. Returns the services taken away.
    pub fn remove_services(&mut self, removed: &[capital_core::services::ServiceRemoval]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        for r in removed {
            n += tx.execute("DELETE FROM service WHERE character_id = ?1 AND id = ?2", params![r.character_id, r.id])?;
            tx.execute("DELETE FROM ledger WHERE id = ?1", [capital_core::services::service_ledger_id(&r.character_id, &r.id)])?;
        }
        tx.commit()?;
        Ok(n)
    }

    /// A character's enchanting services (every character's with `None`)
    /// from `since`, oldest first.
    pub fn services(&self, character_id: Option<&str>, since: Timestamp) -> Result<Vec<capital_core::services::ServiceRecord>> {
        let mut stmt = self.conn.prepare_cached(&format!(
            "SELECT {SERVICE_COLUMNS} FROM service WHERE (?1 IS NULL OR character_id = ?1) AND at >= ?2 ORDER BY at, character_id, id"
        ))?;
        let rows = stmt.query_map(params![character_id, since], service_from_row)?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Stores hours and weeks of listening for enchanting requests: a
    /// bucket replaces the one kept of the same character and start,
    /// unless that one listened longer (an older save never lowers it).
    /// Returns those written.
    pub fn put_demand(&mut self, buckets: &[capital_core::services::DemandBucket]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut put = tx.prepare_cached(
                "INSERT INTO demand_bucket(character_id, span, start, listen, generic, unread, known, unknown, prepared, sent, opened, completed)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)
                 ON CONFLICT(character_id, span, start) DO UPDATE SET listen = excluded.listen, generic = excluded.generic, unread = excluded.unread,
                    known = excluded.known, unknown = excluded.unknown, prepared = excluded.prepared, sent = excluded.sent, opened = excluded.opened,
                    completed = excluded.completed
                 WHERE excluded.listen >= demand_bucket.listen
                   AND (demand_bucket.listen, demand_bucket.generic, demand_bucket.unread, demand_bucket.known, demand_bucket.unknown,
                        demand_bucket.prepared, demand_bucket.sent, demand_bucket.opened, demand_bucket.completed)
                       IS NOT (excluded.listen, excluded.generic, excluded.unread, excluded.known, excluded.unknown,
                        excluded.prepared, excluded.sent, excluded.opened, excluded.completed)",
            )?;
            for b in buckets {
                let span = if b.weekly { "w" } else { "h" };
                n += put.execute(params![
                    b.character_id,
                    span,
                    b.start,
                    b.listen_secs,
                    b.generic as i64,
                    b.unread as i64,
                    serde_json::to_string(&b.known)?,
                    serde_json::to_string(&b.unknown)?,
                    b.prepared as i64,
                    b.sent as i64,
                    b.opened as i64,
                    b.completed as i64
                ])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The hours (or, `weekly`, the weeks) of listening of a character
    /// (every character's with `None`) starting from `since`, oldest first.
    pub fn demand(&self, character_id: Option<&str>, weekly: bool, since: Timestamp) -> Result<Vec<capital_core::services::DemandBucket>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT character_id, start, listen, generic, unread, known, unknown, prepared, sent, opened, completed FROM demand_bucket
             WHERE (?1 IS NULL OR character_id = ?1) AND span = ?2 AND start >= ?3 ORDER BY start, character_id",
        )?;
        let span = if weekly { "w" } else { "h" };
        let rows = stmt.query_map(params![character_id, span, since], |r| {
            let (known, unknown): (String, String) = (r.get(5)?, r.get(6)?);
            Ok(capital_core::services::DemandBucket {
                character_id: r.get(0)?,
                weekly,
                start: r.get(1)?,
                listen_secs: r.get(2)?,
                generic: r.get::<_, i64>(3)?.max(0) as u64,
                unread: r.get::<_, i64>(4)?.max(0) as u64,
                known: serde_json::from_str(&known).unwrap_or_default(),
                unknown: serde_json::from_str(&unknown).unwrap_or_default(),
                prepared: r.get::<_, i64>(7)?.max(0) as u64,
                sent: r.get::<_, i64>(8)?.max(0) as u64,
                opened: r.get::<_, i64>(9)?.max(0) as u64,
                completed: r.get::<_, i64>(10)?.max(0) as u64,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Replaces what a character is known to know among the recipes that
    /// make no item (enchantments). Returns the recipes written.
    pub fn put_known_effects(&mut self, character_id: &str, effects: &[capital_savedvars::export::KnownEffect], at: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        tx.execute("DELETE FROM known_effect WHERE character_id = ?1", [character_id])?;
        {
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO known_effect(character_id, spell_id, name, profession, reagents, seen_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            )?;
            for e in effects {
                let reagents: Vec<[u32; 2]> = e.reagents.iter().map(|g| [g.item_id, g.quantity]).collect();
                n += put.execute(params![character_id, e.spell_id, e.name, e.profession, serde_json::to_string(&reagents)?, at])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The recipes that make no item each character knows (all characters'
    /// when `character_id` is `None`), by character then recipe.
    pub fn known_effects(&self, character_id: Option<&str>) -> Result<Vec<(String, capital_savedvars::export::KnownEffect)>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT character_id, spell_id, name, profession, reagents FROM known_effect WHERE ?1 IS NULL OR character_id = ?1 ORDER BY character_id, spell_id",
        )?;
        let rows = stmt.query_map([character_id], |r| {
            let reagents: String = r.get(4)?;
            let pairs: Vec<[u32; 2]> = serde_json::from_str(&reagents).unwrap_or_default();
            Ok((
                r.get::<_, String>(0)?,
                capital_savedvars::export::KnownEffect {
                    spell_id: r.get(1)?,
                    name: r.get(2)?,
                    profession: r.get(3)?,
                    reagents: pairs.into_iter().map(|[item_id, quantity]| Reagent { item_id, quantity }).collect(),
                },
            ))
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Stores the daily candles of an item from auctionhouse.tk.gg (a day
    /// given again replaces the one held: the day still going on grows).
    pub fn put_tk_daily(&mut self, market: &MarketKey, item: ItemId, days: &[capital_core::auctions::DayCandle]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT OR REPLACE INTO tk_daily(market, item_id, day, open, high, low, close, vol, value, listed, hours, sure)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)",
            )?;
            let m = market.id();
            for d in days {
                n += stmt.execute(params![m, item, d.day, d.open, d.high, d.low, d.close, d.vol.map(|v| v as i64), d.value, d.listed.map(|v| v as i64), d.hours, d.sure.map(|v| v as i64)])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The daily candles of an item from `since`, oldest first.
    pub fn tk_daily(&self, market: &MarketKey, item: ItemId, since: Timestamp) -> Result<Vec<capital_core::auctions::DayCandle>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT day, open, high, low, close, vol, value, listed, hours, sure FROM tk_daily WHERE market = ?1 AND item_id = ?2 AND day >= ?3 ORDER BY day",
        )?;
        let rows = stmt.query_map(params![market.id(), item, since], |r| {
            Ok(capital_core::auctions::DayCandle {
                day: r.get(0)?,
                open: r.get(1)?,
                high: r.get(2)?,
                low: r.get(3)?,
                close: r.get(4)?,
                vol: r.get::<_, Option<i64>>(5)?.map(|v| v.max(0) as u64),
                value: r.get(6)?,
                listed: r.get::<_, Option<i64>>(7)?.map(|v| v.max(0) as u64),
                hours: r.get(8)?,
                sure: r.get::<_, Option<i64>>(9)?.map(|v| v.max(0) as u64),
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// The units each item sold per day from the daily candles of a house
    /// since `since`, by the middle of each UTC day; and each day's hours
    /// observed (the most hours any item of the day was listed). Only the
    /// days counted by the source's current rules (with confirmed units).
    pub fn tk_daily_sales(&self, market: &MarketKey, since: Timestamp) -> Result<(Vec<(Timestamp, i64)>, HashMap<ItemId, Vec<(Timestamp, u64)>>)> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT item_id, day, vol, hours FROM tk_daily WHERE market = ?1 AND day >= ?2 AND vol IS NOT NULL AND sure IS NOT NULL ORDER BY item_id, day",
        )?;
        let rows = stmt.query_map(params![market.id(), since], |r| Ok((r.get::<_, ItemId>(0)?, r.get::<_, i64>(1)?, r.get::<_, i64>(2)?, r.get::<_, i64>(3)?)))?;
        let mut sold: HashMap<ItemId, Vec<(Timestamp, u64)>> = HashMap::new();
        let mut hours: BTreeMap<Timestamp, i64> = BTreeMap::new();
        for row in rows {
            let (item, day, vol, h) = row?;
            let noon = day + DAY / 2;
            sold.entry(item).or_default().push((noon, vol.max(0) as u64));
            let e = hours.entry(noon).or_insert(0);
            *e = (*e).max(h.clamp(0, 24));
        }
        Ok((hours.into_iter().map(|(at, h)| (at, h * 3_600)).collect(), sold))
    }

    /// What was downloaded of each item of a house from auctionhouse.tk.gg.
    pub fn tk_items(&self, market: &MarketKey) -> Result<HashMap<ItemId, TkItemState>> {
        let mut stmt = self.conn.prepare_cached("SELECT item_id, history_at, daily_at, daily_due FROM tk_items WHERE market = ?1")?;
        let rows = stmt.query_map([market.id()], |r| {
            Ok((r.get::<_, ItemId>(0)?, TkItemState { history_at: r.get(1)?, daily_at: r.get(2)?, daily_due: r.get::<_, i64>(3)? != 0 }))
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn set_tk_item(&self, market: &MarketKey, item: ItemId, state: &TkItemState) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO tk_items(market, item_id, history_at, daily_at, daily_due) VALUES (?1, ?2, ?3, ?4, ?5)",
            params![market.id(), item, state.history_at, state.daily_at, i64::from(state.daily_due)],
        )?;
        Ok(())
    }

    /// The daily candles of every item downloaded at a house are due again
    /// (the hourly overviews missed hours). Returns the items marked.
    pub fn mark_tk_daily_due(&self, market: &MarketKey) -> Result<usize> {
        Ok(self.conn.execute("UPDATE tk_items SET daily_due = 1 WHERE market = ?1 AND history_at IS NOT NULL", [market.id()])?)
    }

    /// Forgets everything a source of measured sales brought (the user
    /// turned it off): its sales and hours, its history points, its
    /// candles and what was downloaded. Returns the rows removed.
    pub fn forget_tk(&mut self) -> Result<usize> {
        self.usual.replace(None);
        let tx = self.conn.transaction()?;
        let mut n = tx.execute("DELETE FROM sales WHERE source = ?1", [TK_SOURCE])?;
        n += tx.execute("DELETE FROM sales_intervals WHERE source = ?1", [TK_SOURCE])?;
        n += tx.execute("DELETE FROM price_history WHERE source IN (?1, ?2)", [TK_SOURCE, TK_DAILY_SOURCE])?;
        n += tx.execute("DELETE FROM tk_daily", [])?;
        n += tx.execute("DELETE FROM tk_items", [])?;
        // Where the units on sale stood at each house's last overview.
        n += tx.execute("DELETE FROM settings WHERE key LIKE 'tk.near:%'", [])?;
        tx.commit()?;
        Ok(n)
    }

    // ------------------------------------------------------- auction lives

    /// The small number a house goes by in the lives' tables, made the
    /// first time.
    fn life_house(conn: &Connection, market: &str) -> Result<i64> {
        conn.execute("INSERT OR IGNORE INTO life_house(market) VALUES (?1)", [market])?;
        Ok(conn.query_row("SELECT id FROM life_house WHERE market = ?1", [market], |r| r.get(0))?)
    }

    fn life_house_opt(&self, market: &str) -> Result<Option<i64>> {
        Ok(self.conn.query_row("SELECT id FROM life_house WHERE market = ?1", [market], |r| r.get(0)).optional()?)
    }

    /// Records what a scan taken at `at` says against the one before
    /// (`prev_at`): the lives that start, those that end (with their units
    /// and band at the scan before), the hour watched; and adds the lives
    /// that ended to their day's curves. Returns the lives that ended.
    pub fn record_life_step(&mut self, market: &str, step: &capital_core::lives::Step, prev_at: Timestamp, at: Timestamp) -> Result<Vec<capital_core::lives::AuctionLife>> {
        use capital_core::lives::{band_code, LifeEnd};
        let tx = self.conn.transaction()?;
        let house = Self::life_house(&tx, market)?;
        let mut ended = Vec::new();
        {
            let mut put = tx.prepare_cached(
                "INSERT OR IGNORE INTO auction_life(house, auction_id, item_id, quantity, left_units, unit_price, first_seen, last_seen, tl_first, tl_last, rel, ahead, sales10, ended)
                 VALUES (?1, ?2, ?3, ?4, ?4, ?5, ?6, ?6, ?7, ?7, ?8, ?9, ?10, 0)",
            )?;
            for l in &step.new {
                put.execute(params![
                    house,
                    l.auction_id as i64,
                    l.item_id,
                    l.quantity as i64,
                    l.unit_price,
                    l.first_seen,
                    band_code(l.band_first),
                    l.rel_permille,
                    l.ahead as i64,
                    l.day_sales.map(|s| (s * 10.0).round() as i64)
                ])?;
            }
            let mut end = tx.prepare_cached(&format!(
                "UPDATE auction_life SET ended = ?1, ended_at = ?2, last_seen = ?3, left_units = ?4, tl_last = ?5
                 WHERE house = ?6 AND auction_id = ?7 AND ended = 0 RETURNING {LIFE_COLUMNS}"
            ))?;
            for g in &step.gone {
                if let Some(l) = end.query_row(params![g.end.code(), at, prev_at, g.left as i64, band_code(g.band_last), house, g.auction_id as i64], life_from_row).optional()? {
                    debug_assert!(l.end != LifeEnd::Open);
                    ended.push(l);
                }
            }
            let day = (prev_at + step.seconds / 2).div_euclid(DAY);
            tx.execute(
                "INSERT INTO life_hours(house, day, hour, seconds, units) VALUES (?1, ?2, ?3, ?4, ?5)
                 ON CONFLICT(house, day, hour) DO UPDATE SET seconds = seconds + excluded.seconds, units = units + excluded.units",
                params![house, day, step.hour, step.seconds, step.units as i64],
            )?;
            add_to_curves(&tx, house, &ended)?;
        }
        tx.commit()?;
        Ok(ended)
    }

    /// Cuts every open life of a house (the scans broke off after
    /// `last_seen`): what came of them is unknown; what they showed until
    /// then is added to the curves. Returns how many.
    pub fn cut_lives(&mut self, market: &str, last_seen: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let Some(house) = tx.query_row("SELECT id FROM life_house WHERE market = ?1", [market], |r| r.get::<_, i64>(0)).optional()? else {
            return Ok(0);
        };
        let cut: Vec<capital_core::lives::AuctionLife> = {
            let mut stmt = tx.prepare_cached(&format!("UPDATE auction_life SET ended = 3, last_seen = MAX(first_seen, ?1) WHERE house = ?2 AND ended = 0 RETURNING {LIFE_COLUMNS}"))?;
            let rows = stmt.query_map(params![last_seen, house], life_from_row)?;
            rows.collect::<std::result::Result<_, _>>()?
        };
        add_to_curves(&tx, house, &cut)?;
        tx.commit()?;
        Ok(cut.len())
    }

    /// The life of an auction of a house, by the feed's id.
    pub fn life(&self, market: &str, auction_id: u64) -> Result<Option<capital_core::lives::AuctionLife>> {
        let Some(house) = self.life_house_opt(market)? else { return Ok(None) };
        let mut stmt = self.conn.prepare_cached(&format!("SELECT {LIFE_COLUMNS} FROM auction_life WHERE house = ?1 AND auction_id = ?2"))?;
        Ok(stmt.query_row(params![house, auction_id as i64], life_from_row).optional()?)
    }

    /// The lives of a house first seen in `from..to`.
    pub fn lives_first_seen(&self, market: &str, from: Timestamp, to: Timestamp) -> Result<Vec<capital_core::lives::AuctionLife>> {
        let Some(house) = self.life_house_opt(market)? else { return Ok(Vec::new()) };
        let mut stmt = self.conn.prepare_cached(&format!("SELECT {LIFE_COLUMNS} FROM auction_life WHERE house = ?1 AND first_seen >= ?2 AND first_seen < ?3"))?;
        let rows = stmt.query_map(params![house, from, to], life_from_row)?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// The lives of some items of a house first seen from `since` on (to
    /// find the player's auctions by price).
    pub fn lives_of_items(&self, market: &str, items: &[ItemId], since: Timestamp) -> Result<Vec<capital_core::lives::AuctionLife>> {
        let Some(house) = self.life_house_opt(market)? else { return Ok(Vec::new()) };
        if items.is_empty() {
            return Ok(Vec::new());
        }
        let wanted: std::collections::HashSet<ItemId> = items.iter().copied().collect();
        let mut stmt = self.conn.prepare_cached(&format!("SELECT {LIFE_COLUMNS} FROM auction_life WHERE house = ?1 AND first_seen >= ?2"))?;
        let rows = stmt.query_map(params![house, since], life_from_row)?;
        let mut out = Vec::new();
        for r in rows {
            let l = r?;
            if wanted.contains(&l.item_id) {
                out.push(l);
            }
        }
        Ok(out)
    }

    /// The curves' counts of a house for the days `from_day..to_day`.
    pub fn life_curve_rows(&self, market: &str, from_day: i64, to_day: i64) -> Result<Vec<capital_core::lives::CurveRow>> {
        let Some(house) = self.life_house_opt(market)? else { return Ok(Vec::new()) };
        let mut stmt = self.conn.prepare_cached("SELECT day, horizon, cell, cases, gone FROM life_curve WHERE house = ?1 AND day >= ?2 AND day < ?3")?;
        let rows = stmt.query_map(params![house, from_day, to_day], |r| {
            Ok(capital_core::lives::CurveRow {
                day: r.get(0)?,
                horizon: r.get::<_, i64>(1)?.max(0) as u32,
                cell: capital_core::lives::Cell::from_code(r.get(2)?),
                cases: r.get::<_, i64>(3)?.max(0) as u64,
                gone: r.get::<_, i64>(4)?.max(0) as u64,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// The hours watched of a house for the days `from_day..to_day`.
    pub fn life_hour_rows(&self, market: &str, from_day: i64, to_day: i64) -> Result<Vec<capital_core::lives::HourRow>> {
        let Some(house) = self.life_house_opt(market)? else { return Ok(Vec::new()) };
        let mut stmt = self.conn.prepare_cached("SELECT day, hour, seconds, units FROM life_hours WHERE house = ?1 AND day >= ?2 AND day < ?3")?;
        let rows = stmt.query_map(params![house, from_day, to_day], |r| {
            Ok(capital_core::lives::HourRow { day: r.get(0)?, hour: r.get::<_, i64>(1)?.max(0) as u32, seconds: r.get(2)?, units: r.get::<_, i64>(3)?.max(0) as u64 })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Keeps the scores of days of auctions held out of the fit.
    pub fn put_life_scores(&mut self, market: &str, scores: &[capital_core::lives::DayScore]) -> Result<()> {
        let tx = self.conn.transaction()?;
        let house = Self::life_house(&tx, market)?;
        {
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO life_score(house, day, horizon, cases, curves, curves_quarter, recon, recon_hours, diff_sq, hours_diff_sq) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
            )?;
            for s in scores {
                put.execute(params![house, s.day, s.horizon, s.cases as i64, s.curves, s.curves_quarter, s.recon, s.recon_hours, s.diff_sq, s.hours_diff_sq])?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// The scores of a house from `from_day` on.
    pub fn life_scores(&self, market: &str, from_day: i64) -> Result<Vec<capital_core::lives::DayScore>> {
        let Some(house) = self.life_house_opt(market)? else { return Ok(Vec::new()) };
        let mut stmt = self.conn.prepare_cached("SELECT day, horizon, cases, curves, curves_quarter, recon, recon_hours, diff_sq, hours_diff_sq FROM life_score WHERE house = ?1 AND day >= ?2 ORDER BY day, horizon")?;
        let rows = stmt.query_map(params![house, from_day], |r| {
            Ok(capital_core::lives::DayScore {
                day: r.get(0)?,
                horizon: r.get::<_, i64>(1)?.max(0) as u32,
                cases: r.get::<_, i64>(2)?.max(0) as u64,
                curves: r.get(3)?,
                curves_quarter: r.get(4)?,
                recon: r.get(5)?,
                recon_hours: r.get(6)?,
                diff_sq: r.get(7)?,
                hours_diff_sq: r.get(8)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// How much of a house's lives is kept.
    pub fn life_counts(&self, market: &str) -> Result<LifeCounts> {
        let Some(house) = self.life_house_opt(market)? else { return Ok(LifeCounts::default()) };
        let (lives, open, last): (i64, i64, Option<i64>) = self.conn.query_row(
            "SELECT COUNT(*), COALESCE(SUM(ended = 0), 0), MAX(first_seen) FROM auction_life WHERE house = ?1",
            [house],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )?;
        let curve_rows: i64 = self.conn.query_row("SELECT COUNT(*) FROM life_curve WHERE house = ?1", [house], |r| r.get(0))?;
        let (days, first_day): (i64, Option<i64>) = self.conn.query_row("SELECT COUNT(DISTINCT day), MIN(day) FROM life_hours WHERE house = ?1", [house], |r| Ok((r.get(0)?, r.get(1)?)))?;
        Ok(LifeCounts { lives: lives.max(0) as u64, open: open.max(0) as u64, curve_rows: curve_rows.max(0) as u64, days: days.max(0) as u32, first_day, last_first_seen: last })
    }

    /// One auction of the latest scan of a house, by id.
    pub fn last_scan_entry(&self, market: &str, auction_id: u64) -> Result<Option<RawAuction>> {
        let mut stmt = self.conn.prepare_cached("SELECT auction_id, item_id, variant, quantity, unit_price, time_left FROM last_scan WHERE market = ?1 AND auction_id = ?2")?;
        Ok(stmt
            .query_row(params![market, auction_id as i64], |r| {
                let tl: String = r.get(5)?;
                Ok(RawAuction {
                    id: r.get::<_, i64>(0)? as u64,
                    item_id: r.get(1)?,
                    variant: r.get(2)?,
                    quantity: r.get::<_, i64>(3)?.max(0) as u64,
                    unit_price: r.get(4)?,
                    time_left: TimeLeft::parse(&tl).unwrap_or(TimeLeft::Short),
                })
            })
            .optional()?)
    }

    /// The player's auctions with what the scans saw of them: those of a
    /// house (`None`: every house) posted from `since` on, oldest first.
    pub fn own_scans(&self, market: Option<&str>, since: Timestamp) -> Result<Vec<OwnScan>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT id, character_id, market, auction_id, item_id, quantity, unit_price, duration, posted_at, outcome, ended_at, sold, source,
                    scan_id, scan_match, scan_seen, scan_left, scan_gone, scan_after, scan_gone_at, id_check
             FROM own_auction WHERE posted_at >= ?1 AND (?2 IS NULL OR market = ?2) ORDER BY posted_at, id",
        )?;
        let rows = stmt.query_map(params![since, market], |r| {
            Ok(OwnScan {
                id: r.get(0)?,
                character_id: r.get(1)?,
                market: r.get(2)?,
                auction_id: r.get(3)?,
                item_id: r.get(4)?,
                quantity: r.get::<_, i64>(5)?.max(0) as u64,
                unit_price: r.get(6)?,
                duration: r.get::<_, i64>(7)?.max(0) as u32,
                posted_at: r.get(8)?,
                outcome: r.get::<_, Option<String>>(9)?.as_deref().and_then(capital_core::record::Outcome::parse),
                ended_at: r.get(10)?,
                sold: r.get::<_, i64>(11)?.max(0) as u64,
                source: r.get(12)?,
                trace: ScanTrace {
                    scan_id: r.get::<_, Option<i64>>(13)?.map(|v| v as u64),
                    matched: r.get(14)?,
                    seen: r.get(15)?,
                    left: r.get::<_, Option<i64>>(16)?.map(|v| v.max(0) as u64),
                    gone: r.get(17)?,
                    after: r.get(18)?,
                    gone_at: r.get(19)?,
                },
                id_check: r.get(20)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// What the scans saw of one of the player's auctions.
    pub fn set_own_scan(&self, id: &str, t: &ScanTrace) -> Result<()> {
        self.conn.execute(
            "UPDATE own_auction SET scan_id = ?1, scan_match = ?2, scan_seen = ?3, scan_left = ?4, scan_gone = ?5, scan_after = ?6, scan_gone_at = ?7 WHERE id = ?8",
            params![t.scan_id.map(|v| v as i64), t.matched, t.seen, t.left.map(|v| v as i64), t.gone, t.after, t.gone_at, id],
        )?;
        Ok(())
    }

    /// Whether the game's id of one of the player's auctions agreed with
    /// the feed's (1) or not (−1).
    pub fn set_own_id_check(&self, id: &str, check: i64) -> Result<()> {
        self.conn.execute("UPDATE own_auction SET id_check = ?1 WHERE id = ?2 AND id_check IS NULL", params![check, id])?;
        Ok(())
    }

    /// The size of the database file, bytes (pages in use and free).
    pub fn database_bytes(&self) -> Result<i64> {
        let pages: i64 = self.conn.pragma_query_value(None, "page_count", |r| r.get(0))?;
        let size: i64 = self.conn.pragma_query_value(None, "page_size", |r| r.get(0))?;
        Ok(pages * size)
    }

    /// Thins history older than [`FULL_RESOLUTION_SECS`] to the last point
    /// of each UTC day. Returns the number of rows removed. The days thinned
    /// before are not gone through again (every launch waits for this), but
    /// once a week, for the points an import may have added to them.
    pub fn compact_history(&mut self, now: Timestamp) -> Result<usize> {
        let cutoff = now - FULL_RESOLUTION_SECS;
        let read = |key: &str| -> Result<Option<Timestamp>> { Ok(self.setting(key)?.and_then(|v| v.parse::<Timestamp>().ok()).filter(|t| *t <= now)) };
        let whole = !read(THINNED_WHOLE_KEY)?.is_some_and(|t| now - t < 7 * DAY);
        let from = if whole { Timestamp::MIN } else { read(THINNED_TO_KEY)?.unwrap_or(Timestamp::MIN) };
        self.usual.replace(None);
        let removed = self.conn.execute(
            "DELETE FROM price_history WHERE at < ?1 AND at >= ?2 AND EXISTS (
                SELECT 1 FROM price_history AS later
                WHERE later.market = price_history.market
                  AND later.item_id = price_history.item_id
                  AND later.at > price_history.at
                  AND later.at < (price_history.at / 86400 + 1) * 86400)",
            [cutoff, from],
        )?;
        // (The day the cutoff falls in is finished the next time.)
        self.set_setting(THINNED_TO_KEY, &(cutoff.div_euclid(DAY) * DAY).to_string())?;
        if whole {
            self.set_setting(THINNED_WHOLE_KEY, &now.to_string())?;
        }
        Ok(removed)
    }

    // ----------------------------------------------------------------- maps

    /// Stores what zones' maps are made of; the explored areas already
    /// known are kept beside the new ones.
    pub fn upsert_map_art(&mut self, arts: &[capital_core::routes::MapArt], now: Timestamp) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        for art in arts {
            let mut art = art.clone();
            let old: Option<String> = tx.query_row("SELECT art FROM map_art WHERE map_id = ?1", [art.map_id], |r| r.get(0)).optional()?;
            if let Some(old) = old.and_then(|o| serde_json::from_str::<capital_core::routes::MapArt>(&o).ok()) {
                art.merge(&old);
                art.overlays.truncate(300);
            }
            n += tx.execute(
                "INSERT INTO map_art(map_id, art, updated_at) VALUES (?1, ?2, ?3)
                 ON CONFLICT(map_id) DO UPDATE SET art = excluded.art, updated_at = excluded.updated_at",
                params![art.map_id, serde_json::to_string(&art)?, now],
            )?;
        }
        tx.commit()?;
        Ok(n)
    }

    pub fn map_art(&self, map_id: u32) -> Result<Option<capital_core::routes::MapArt>> {
        let art: Option<String> = self.conn.query_row("SELECT art FROM map_art WHERE map_id = ?1", [map_id], |r| r.get(0)).optional()?;
        Ok(art.and_then(|a| serde_json::from_str(&a).ok()))
    }

    pub fn map_art_all(&self) -> Result<Vec<capital_core::routes::MapArt>> {
        let mut stmt = self.conn.prepare_cached("SELECT art FROM map_art ORDER BY map_id")?;
        let rows = stmt.query_map([], |r| r.get::<_, String>(0))?;
        Ok(rows.filter_map(|r| r.ok()).filter_map(|a| serde_json::from_str(&a).ok()).collect())
    }

    /// Stores the places noted in game; a place seen again later moves to
    /// where it was seen last.
    pub fn upsert_places(&mut self, places: &[capital_core::routes::NotedPlace]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        for p in places {
            n += tx.execute(
                "INSERT INTO places(key, map_id, data, at) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(key) DO UPDATE SET map_id = excluded.map_id, data = excluded.data, at = excluded.at
                 WHERE excluded.at >= places.at",
                params![p.key, p.map_id, serde_json::to_string(p)?, p.at],
            )?;
        }
        tx.commit()?;
        Ok(n)
    }

    /// What the app expected of a batch of crafts (`data`: JSON of the
    /// engine's expectation). A batch reported again keeps its first
    /// expectation and takes the new count of crafts.
    pub fn upsert_craft_expectation(&self, batch: &str, spell_id: u32, character_id: &str, at: Timestamp, crafts: u32, data: &str) -> Result<()> {
        self.conn.execute(
            "INSERT INTO craft_expectations(batch, spell_id, character_id, at, crafts, data) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT(batch) DO UPDATE SET crafts = excluded.crafts",
            params![batch, spell_id, character_id, at, crafts, data],
        )?;
        Ok(())
    }

    /// Expectations of the batches begun from `from` on: (batch, spell, crafts, data).
    pub fn craft_expectations(&self, from: Timestamp) -> Result<Vec<(String, u32, u32, String)>> {
        let mut stmt = self.conn.prepare_cached("SELECT batch, spell_id, crafts, data FROM craft_expectations WHERE at >= ?1 ORDER BY at")?;
        let rows = stmt.query_map([from], |r| Ok((r.get::<_, String>(0)?, r.get::<_, u32>(1)?, r.get::<_, u32>(2)?, r.get::<_, String>(3)?)))?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    /// The places noted on one map, or on every map.
    pub fn places(&self, map_id: Option<u32>) -> Result<Vec<capital_core::routes::NotedPlace>> {
        let mut stmt = self.conn.prepare_cached("SELECT data FROM places WHERE ?1 IS NULL OR map_id = ?1 ORDER BY at DESC")?;
        let rows = stmt.query_map([map_id], |r| r.get::<_, String>(0))?;
        Ok(rows.filter_map(|r| r.ok()).filter_map(|d| serde_json::from_str(&d).ok()).collect())
    }

    // -------------------------------------------------------------- characters

    /// Stores a character unless the stored copy is newer.
    pub fn upsert_character(&self, c: &Character) -> Result<bool> {
        let changed = self.conn.execute(
            "INSERT INTO characters(id, data, updated_at) VALUES (?1, ?2, ?3)
             ON CONFLICT(id) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at
             WHERE excluded.updated_at >= characters.updated_at",
            params![c.id, serde_json::to_string(c)?, c.updated_at],
        )?;
        Ok(changed > 0)
    }

    pub fn characters(&self) -> Result<Vec<Character>> {
        let mut stmt = self.conn.prepare_cached("SELECT data FROM characters ORDER BY updated_at DESC")?;
        let rows = stmt.query_map([], |r| r.get::<_, String>(0))?;
        let mut out = Vec::new();
        for row in rows {
            // (One that cannot be read hides itself, not the others.)
            out.extend(serde_json::from_str::<Character>(&row?).ok());
        }
        Ok(out)
    }

    /// The characters whose record cannot be read, and why: their id and the
    /// error ([`Store::characters`] leaves them out).
    pub fn unreadable_characters(&self) -> Result<Vec<(String, String)>> {
        let mut stmt = self.conn.prepare_cached("SELECT id, data FROM characters")?;
        let rows = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?;
        let mut out = Vec::new();
        for row in rows {
            let (id, data) = row?;
            if let Err(e) = serde_json::from_str::<Character>(&data) {
                out.push((id, e.to_string()));
            }
        }
        Ok(out)
    }

    pub fn delete_character(&self, id: &str) -> Result<bool> {
        Ok(self.conn.execute("DELETE FROM characters WHERE id = ?1", [id])? > 0)
    }

    // ------------------------------------------------------------------ ledger

    /// Inserts entries, ignoring ids already present. Returns how many were
    /// new.
    /// Removes ledger rows kept twice by addons before 0.9.1: an invoice read
    /// before the client had the item's name, beside the same invoice read
    /// with it (same character, kind, quantity and amount, within the hour).
    /// Returns the rows removed.
    pub fn drop_nameless_ledger_twins(&self) -> Result<usize> {
        Ok(self.conn.execute(
            "DELETE FROM ledger WHERE item_name = '' AND EXISTS (
                SELECT 1 FROM ledger AS named
                WHERE named.character_id = ledger.character_id AND named.kind = ledger.kind
                  AND named.quantity = ledger.quantity AND named.amount = ledger.amount
                  AND named.item_name <> '' AND abs(named.at - ledger.at) < 3600)",
            [],
        )?)
    }

    /// Puts the item's number on the sales and purchases kept without one:
    /// the game answers by name only for goods it has at hand, so a letter
    /// about goods just sold may say the name alone. First from `entries`
    /// (the same letters read again, with the number the addon has found
    /// since), then by the name, when one item only bears it among the
    /// letters that have a number and the items known. Returns how many.
    pub fn name_ledger_items(&mut self, entries: &[LedgerEntry]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut nameless = tx.prepare("SELECT DISTINCT item_name FROM ledger WHERE item_id IS NULL AND item_name <> '' AND kind IN ('sale', 'purchase')")?;
            if !nameless.exists([])? {
                return Ok(0);
            }
            let mut known = tx.prepare("UPDATE ledger SET item_id = ?2 WHERE id = ?1 AND item_id IS NULL")?;
            for e in entries {
                if let Some(item) = e.item_id {
                    n += known.execute(params![e.id, item])?;
                }
            }
            let names: Vec<String> = nameless.query_map([], |r| r.get(0))?.collect::<std::result::Result<_, _>>()?;
            let mut bears = tx.prepare(
                "SELECT item_id FROM ledger WHERE item_name = ?1 AND item_id IS NOT NULL AND kind IN ('sale', 'purchase')
                 UNION SELECT id FROM items WHERE name = ?1 COLLATE NOCASE AND name = ?1 LIMIT 2",
            )?;
            let mut put = tx.prepare("UPDATE ledger SET item_id = ?2 WHERE item_name = ?1 AND item_id IS NULL AND kind IN ('sale', 'purchase')")?;
            for name in names {
                let ids: Vec<u32> = bears.query_map([&name], |r| r.get(0))?.collect::<std::result::Result<_, _>>()?;
                if let [item] = ids[..] {
                    n += put.execute(params![name, item])?;
                }
            }
        }
        tx.commit()?;
        Ok(n)
    }

    pub fn insert_ledger(&mut self, entries: &[LedgerEntry]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT OR IGNORE INTO ledger(id, at, character_id, kind, item_id, item_name, quantity, amount, fee, counterparty, note)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            )?;
            for e in entries {
                n += stmt.execute(params![
                    e.id,
                    e.at,
                    e.character_id,
                    e.kind.as_str(),
                    e.item_id,
                    e.item_name,
                    e.quantity as i64,
                    e.amount,
                    e.fee,
                    e.counterparty,
                    e.note
                ])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// As `insert_ledger`, replacing entries that exist: for records that
    /// grow (a batch of crafts the addon keeps adding to).
    pub fn upsert_ledger(&mut self, entries: &[LedgerEntry]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut n = 0;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT OR REPLACE INTO ledger(id, at, character_id, kind, item_id, item_name, quantity, amount, fee, counterparty, note)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            )?;
            for e in entries {
                n += stmt.execute(params![
                    e.id,
                    e.at,
                    e.character_id,
                    e.kind.as_str(),
                    e.item_id,
                    e.item_name,
                    e.quantity as i64,
                    e.amount,
                    e.fee,
                    e.counterparty,
                    e.note
                ])?;
            }
        }
        tx.commit()?;
        Ok(n)
    }

    /// The vendor flipping record, new lines added and those the addon
    /// says more of (a sale a buyback shrank) replaced. Returns how many
    /// lines were new.
    pub fn upsert_flip_events(&mut self, events: &[capital_core::vendor_flip::FlipEvent]) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut new = 0;
        {
            let mut exists = tx.prepare_cached("SELECT 1 FROM flip_event WHERE character_id = ?1 AND at = ?2 AND kind = ?3 AND item_id = ?4 AND variant = ?5")?;
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO flip_event(character_id, at, kind, item_id, variant, units, cost, profit, revenue, found_at, market, why)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)",
            )?;
            for e in events {
                let who = e.character_id.clone().unwrap_or_default();
                let key = params![who, e.at, e.kind.code(), e.item_id, e.variant];
                if !exists.exists(key)? {
                    new += 1;
                }
                put.execute(params![who, e.at, e.kind.code(), e.item_id, e.variant, e.units as i64, e.cost, e.profit, e.revenue, e.found_at, e.market, e.why])?;
            }
        }
        tx.commit()?;
        Ok(new)
    }

    /// The vendor flipping record since `since`, oldest first.
    pub fn flip_events(&self, since: Timestamp) -> Result<Vec<capital_core::vendor_flip::FlipEvent>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT character_id, at, kind, item_id, variant, units, cost, profit, revenue, found_at, market, why
             FROM flip_event WHERE at >= ?1 ORDER BY at, kind, item_id, variant",
        )?;
        let rows = stmt.query_map(params![since], |r| {
            let who: String = r.get(0)?;
            let kind: String = r.get(2)?;
            Ok((who, kind, r.get::<_, Timestamp>(1)?, r.get::<_, u32>(3)?, r.get::<_, String>(4)?, r.get::<_, i64>(5)?, r.get::<_, i64>(6)?, r.get::<_, i64>(7)?, r.get::<_, Option<i64>>(8)?, r.get::<_, Option<i64>>(9)?, r.get::<_, Option<String>>(10)?, r.get::<_, Option<String>>(11)?))
        })?;
        let mut out = Vec::new();
        for row in rows {
            let (who, kind, at, item_id, variant, units, cost, profit, revenue, found_at, market, why) = row?;
            let Some(kind) = capital_core::vendor_flip::EventKind::from_code(&kind) else { continue };
            out.push(capital_core::vendor_flip::FlipEvent {
                at,
                character_id: (!who.is_empty()).then_some(who),
                kind,
                item_id,
                variant,
                units: units.max(0) as u64,
                cost,
                profit,
                revenue,
                found_at,
                market,
                why,
            });
        }
        Ok(out)
    }

    /// Drops the vendor flipping record older than `before`.
    pub fn prune_flip_events(&self, before: Timestamp) -> Result<usize> {
        Ok(self.conn.execute("DELETE FROM flip_event WHERE at < ?1", params![before])?)
    }

    pub fn ledger(&self, from: Timestamp, to: Timestamp) -> Result<Vec<LedgerEntry>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT id, at, character_id, kind, item_id, item_name, quantity, amount, fee, counterparty, note
             FROM ledger WHERE at BETWEEN ?1 AND ?2 ORDER BY at DESC",
        )?;
        let rows = stmt.query_map(params![from, to], |r| {
            let kind: String = r.get(3)?;
            Ok(LedgerEntry {
                id: r.get(0)?,
                at: r.get(1)?,
                character_id: r.get(2)?,
                kind: EntryKind::parse(&kind).unwrap_or(EntryKind::Manual),
                item_id: r.get(4)?,
                item_name: r.get(5)?,
                quantity: r.get::<_, i64>(6)?.max(0) as u64,
                amount: r.get(7)?,
                fee: r.get(8)?,
                counterparty: r.get(9)?,
                note: r.get(10)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn delete_ledger_entry(&self, id: &str) -> Result<bool> {
        Ok(self.conn.execute("DELETE FROM ledger WHERE id = ?1", [id])? > 0)
    }

    // ------------------------------------------------------------------ points

    pub fn upsert_points(&mut self, points: &[MapPoint], source: &str) -> Result<usize> {
        let tx = self.conn.transaction()?;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT OR REPLACE INTO points(id, zone, map_id, x, y, name, kind, at, character_id, source)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
            )?;
            for p in points {
                stmt.execute(params![p.id, p.zone, p.map_id, p.x, p.y, p.name, p.kind, p.at, p.character_id, source])?;
            }
        }
        tx.commit()?;
        Ok(points.len())
    }

    pub fn points(&self) -> Result<Vec<(MapPoint, String)>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT id, zone, map_id, x, y, name, kind, at, character_id, source FROM points ORDER BY zone, name",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok((
                MapPoint {
                    id: r.get(0)?,
                    zone: r.get(1)?,
                    map_id: r.get(2)?,
                    x: r.get(3)?,
                    y: r.get(4)?,
                    name: r.get(5)?,
                    kind: r.get(6)?,
                    at: r.get(7)?,
                    character_id: r.get(8)?,
                },
                r.get(9)?,
            ))
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn delete_point(&self, id: &str) -> Result<bool> {
        Ok(self.conn.execute("DELETE FROM points WHERE id = ?1", [id])? > 0)
    }

    // --------------------------------------------------------------- watchlist

    pub fn set_watch(&self, w: &WatchEntry) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO watchlist(market, item_id, alert_below, alert_above, note, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            params![w.market, w.item_id, w.alert_below, w.alert_above, w.note, w.created_at],
        )?;
        Ok(())
    }

    pub fn remove_watch(&self, market: &str, item: ItemId) -> Result<bool> {
        Ok(self.conn.execute("DELETE FROM watchlist WHERE market = ?1 AND item_id = ?2", params![market, item])? > 0)
    }

    pub fn watchlist(&self) -> Result<Vec<WatchEntry>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT market, item_id, alert_below, alert_above, note, created_at FROM watchlist ORDER BY market, item_id",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok(WatchEntry {
                market: r.get(0)?,
                item_id: r.get(1)?,
                alert_below: r.get(2)?,
                alert_above: r.get(3)?,
                note: r.get(4)?,
                created_at: r.get(5)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    // --------------------------------------------------------------- fetch log

    pub fn fetch_log(&self, source: &str, key: &str) -> Result<FetchLog> {
        Ok(self
            .conn
            .query_row(
                "SELECT last_attempt, last_success, last_modified, etag, last_error FROM fetch_log WHERE source = ?1 AND key = ?2",
                params![source, key],
                |r| Ok(FetchLog { last_attempt: r.get(0)?, last_success: r.get(1)?, last_modified: r.get(2)?, etag: r.get(3)?, last_error: r.get(4)? }),
            )
            .optional()?
            .unwrap_or_default())
    }

    pub fn put_fetch_log(&self, source: &str, key: &str, log: &FetchLog) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO fetch_log(source, key, last_attempt, last_success, last_modified, etag, last_error)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![source, key, log.last_attempt, log.last_success, log.last_modified, log.etag, log.last_error],
        )?;
        Ok(())
    }

    /// Every fetch logged, newest attempt first: (source, key, log).
    pub fn fetch_logs(&self) -> Result<Vec<(String, String, FetchLog)>> {
        let mut stmt = self.conn.prepare(
            "SELECT source, key, last_attempt, last_success, last_modified, etag, last_error FROM fetch_log
             ORDER BY COALESCE(last_attempt, last_success, 0) DESC, source, key",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok((r.get(0)?, r.get(1)?, FetchLog { last_attempt: r.get(2)?, last_success: r.get(3)?, last_modified: r.get(4)?, etag: r.get(5)?, last_error: r.get(6)? }))
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// A market's price history: its first and last point and the days
    /// with a point.
    pub fn history_days(&self, market: &MarketKey) -> Result<(Option<Timestamp>, Option<Timestamp>, i64)> {
        Ok(self.conn.query_row(
            "SELECT MIN(at), MAX(at), COUNT(DISTINCT at / 86400) FROM price_history WHERE market = ?1",
            [market.id()],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )?)
    }

    /// The database's size in bytes (its pages; the journal aside).
    pub fn size_bytes(&self) -> Result<i64> {
        let pages: i64 = self.conn.pragma_query_value(None, "page_count", |r| r.get(0))?;
        let size: i64 = self.conn.pragma_query_value(None, "page_size", |r| r.get(0))?;
        Ok(pages * size)
    }

    /// Size statistics for the settings screen.
    pub fn stats(&self) -> Result<BTreeMap<String, i64>> {
        let mut out = BTreeMap::new();
        for table in ["items", "recipes", "snapshots", "quotes", "price_history", "sales", "tk_daily", "characters", "ledger", "points", "watchlist", "auction_life", "life_curve"] {
            let n: i64 = self.conn.query_row(&format!("SELECT COUNT(*) FROM {table}"), [], |r| r.get(0))?;
            out.insert(table.to_string(), n);
        }
        Ok(out)
    }

    /// Reclaims space after large deletions.
    pub fn vacuum(&self) -> Result<()> {
        self.conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE); VACUUM;")?;
        Ok(())
    }
}

/// Before the names of other players are forgotten: the invoices the addon
/// keyed with a buyer's or seller's name (`kind|item|n|amount|name|hour#k`)
/// get the id of the same key without it, the copies of one key numbered
/// again (two sales alike to two buyers become copies 1 and 2), as the
/// addon numbers them when it rewrites its own file and as the reader
/// numbers a file it has not rewritten yet. Invoices with no name, or not
/// keyed by the addon, keep their id.
/// What storing enchanting services did: services new to the app, those
/// updated, ledger lines new.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ServicesWritten {
    pub new: usize,
    pub updated: usize,
    pub ledger_new: usize,
}

const SERVICE_COLUMNS: &str = "character_id, id, at, spell_id, money, enchant, received, mats, own_value, own_cost, tip, tip_items, items_value, updated, fixed";

fn service_from_row(r: &rusqlite::Row) -> rusqlite::Result<capital_core::services::ServiceRecord> {
    let (received, tip_items): (String, String) = (r.get(6)?, r.get(11)?);
    Ok(capital_core::services::ServiceRecord {
        character_id: r.get(0)?,
        id: r.get(1)?,
        at: r.get(2)?,
        spell_id: u32::try_from(r.get::<_, i64>(3)?).ok().filter(|s| *s > 0),
        money: r.get(4)?,
        enchant: r.get(5)?,
        received: serde_json::from_str(&received).unwrap_or_default(),
        mats: r.get(7)?,
        own_value: r.get(8)?,
        own_cost: r.get(9)?,
        tip: r.get(10)?,
        tip_items: serde_json::from_str(&tip_items).unwrap_or_default(),
        items_value: r.get(12)?,
        updated: r.get(13)?,
        fixed: r.get(14)?,
    })
}

/// A `service` table 0.12.0 made (no id: one row a
/// character, time, enchant and money) is made again as migration 19 makes
/// it now: each service kept, with the id the addon gives a service saved
/// before ids (`<at>-<spell or 0>`, `-2`, `-3` when taken), and its ledger
/// line keyed by that id (it was keyed by its money). Nothing happens to a
/// table that has the id.
fn rebuild_service_table(tx: &rusqlite::Transaction) -> Result<()> {
    use capital_core::services::{derived_id, service_ledger_id};
    let exists: i64 = tx.query_row("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'service'", [], |r| r.get(0))?;
    let has_id: i64 = tx.query_row("SELECT COUNT(*) FROM pragma_table_info('service') WHERE name = 'id'", [], |r| r.get(0))?;
    if exists == 0 || has_id > 0 {
        return Ok(());
    }
    type Old = (String, i64, i64, i64, Option<String>, String, String, Option<i64>, Option<i64>, Option<i64>);
    let rows: Vec<Old> = {
        let mut stmt = tx.prepare(
            "SELECT character_id, at, spell_id, money, enchant, received, mats, own_value, own_cost, tip FROM service ORDER BY character_id, at, spell_id, money",
        )?;
        let it = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?, r.get(7)?, r.get(8)?, r.get(9)?)))?;
        it.collect::<std::result::Result<_, _>>()?
    };
    tx.execute_batch("DROP TABLE service;")?;
    tx.execute_batch(schema::service_table_sql())?;
    let mut taken: std::collections::HashSet<(String, String)> = std::collections::HashSet::new();
    for (character, at, spell, money, enchant, received, mats, own_value, own_cost, tip) in rows {
        let base = derived_id(at, u32::try_from(spell).ok().filter(|s| *s > 0));
        let (mut id, mut k) = (base.clone(), 1);
        while taken.contains(&(character.clone(), id.clone())) {
            k += 1;
            id = format!("{base}-{k}");
        }
        taken.insert((character.clone(), id.clone()));
        tx.execute(
            "INSERT INTO service(character_id, id, at, spell_id, money, enchant, received, mats, own_value, own_cost, tip) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            params![character, id, at, spell, money, enchant, received, mats, own_value, own_cost, tip],
        )?;
        let old = format!("svc-{:016x}", capital_core::ledger::fnv1a(format!("{character}|{at}|{spell}|{money}").as_bytes()));
        tx.execute("UPDATE OR IGNORE ledger SET id = ?2 WHERE id = ?1", params![old, service_ledger_id(&character, &id)])?;
        tx.execute("DELETE FROM ledger WHERE id = ?1", [old])?;
    }
    Ok(())
}

fn rekey_named_invoices(tx: &rusqlite::Transaction) -> Result<()> {
    use capital_core::ledger::{invoice_id_from_key, split_invoice_key};
    let rows: Vec<(String, String, String, String, i64, i64, i64, String)> = {
        let mut stmt = tx.prepare(
            "SELECT id, character_id, kind, item_name, quantity, amount, at, counterparty FROM ledger
             WHERE counterparty IS NOT NULL AND counterparty <> '' AND kind IN ('sale', 'purchase') AND id LIKE 'inv-%'",
        )?;
        let it = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?, r.get(7)?)))?;
        it.collect::<std::result::Result<_, _>>()?
    };
    // (character, base without the name) -> [(copy, name, old id)]
    let mut groups: BTreeMap<(String, String), Vec<(u32, String, String)>> = BTreeMap::new();
    for (id, character, kind, item, n, amount, at, who) in rows {
        let hour = at.div_euclid(3_600);
        let found = (1..=64u32).find(|k| invoice_id_from_key_raw(&character, &format!("{kind}|{item}|{n}|{}|{who}|{hour}#{k}", amount.abs())) == id);
        let Some(k) = found else { continue };
        let Some((base, _)) = split_invoice_key(&format!("{kind}|{item}|{n}|{}|{who}|{hour}#{k}", amount.abs())) else { continue };
        groups.entry((character, base)).or_default().push((k, who, id));
    }
    // Unnamed invoices of the same key keep their copy numbers.
    let mut taken: std::collections::HashSet<String> = std::collections::HashSet::new();
    {
        let mut stmt = tx.prepare("SELECT id FROM ledger WHERE id LIKE 'inv-%' AND (counterparty IS NULL OR counterparty = '')")?;
        for id in stmt.query_map([], |r| r.get::<_, String>(0))? {
            taken.insert(id?);
        }
    }
    let mut moves: Vec<(String, String)> = Vec::new();
    for ((character, base), mut list) in groups {
        list.sort();
        let mut k = 0u32;
        for (_, _, old) in list {
            let new = loop {
                k += 1;
                let id = invoice_id_from_key(&character, &format!("{base}#{k}"));
                if !taken.contains(&id) {
                    break id;
                }
            };
            taken.insert(new.clone());
            if new != old {
                moves.push((old, new));
            }
        }
    }
    // Through a temporary name, so one row's new id is never another's old one.
    for (i, (old, _)) in moves.iter().enumerate() {
        tx.execute("UPDATE ledger SET id = ?1 WHERE id = ?2", params![format!("rekey-{i}"), old])?;
    }
    for (i, (_, new)) in moves.iter().enumerate() {
        tx.execute("UPDATE OR IGNORE ledger SET id = ?1 WHERE id = ?2", params![new, format!("rekey-{i}")])?;
        tx.execute("DELETE FROM ledger WHERE id = ?1", [format!("rekey-{i}")])?;
    }
    Ok(())
}

/// The id the addon's key had before names were dropped from it (the key
/// hashed as it is).
fn invoice_id_from_key_raw(character_id: &str, key: &str) -> String {
    format!("inv-{:016x}", capital_core::ledger::fnv1a(format!("{character_id}|{key}").as_bytes()))
}

/// How much of a house's auction lives is kept.
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct LifeCounts {
    /// Raw lives kept (7 days), and those still open.
    pub lives: u64,
    pub open: u64,
    /// Rows of the curves (30 days).
    pub curve_rows: u64,
    /// Days with scans compared, and the first of them.
    pub days: u32,
    pub first_day: Option<i64>,
    /// When the latest life started.
    pub last_first_seen: Option<Timestamp>,
}

/// What the scans saw of one of the player's auctions.
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct ScanTrace {
    /// The auction it is in the feed, and how it was found: `id` (the
    /// game's id is the feed's) or `price` (item, units, price and time).
    pub scan_id: Option<u64>,
    pub matched: Option<String>,
    /// The latest scan it was seen on sale in, and its units then.
    pub seen: Option<Timestamp>,
    pub left: Option<u64>,
    /// `early` or `late`; the last scan it was there and the first it was
    /// missing from.
    pub gone: Option<String>,
    pub after: Option<Timestamp>,
    pub gone_at: Option<Timestamp>,
}

/// One of the player's auctions, with what the scans saw of it.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct OwnScan {
    pub id: String,
    pub character_id: String,
    pub market: String,
    pub auction_id: Option<i64>,
    pub item_id: ItemId,
    pub quantity: u64,
    pub unit_price: i64,
    pub duration: u32,
    pub posted_at: Timestamp,
    /// What the addon recorded, once it did.
    pub outcome: Option<capital_core::record::Outcome>,
    pub ended_at: Option<Timestamp>,
    pub sold: u64,
    pub source: Option<String>,
    pub trace: ScanTrace,
    /// 1: the game's id agreed with the feed's; −1: it did not.
    pub id_check: Option<i64>,
}

const LIFE_COLUMNS: &str = "auction_id, item_id, quantity, left_units, unit_price, first_seen, last_seen, tl_first, tl_last, rel, ahead, sales10, ended, ended_at";

fn life_from_row(r: &Row<'_>) -> rusqlite::Result<capital_core::lives::AuctionLife> {
    use capital_core::lives::{band_of, LifeEnd};
    Ok(capital_core::lives::AuctionLife {
        auction_id: r.get::<_, i64>(0)? as u64,
        item_id: r.get(1)?,
        quantity: r.get::<_, i64>(2)?.max(0) as u64,
        left: r.get::<_, i64>(3)?.max(0) as u64,
        unit_price: r.get(4)?,
        first_seen: r.get(5)?,
        last_seen: r.get(6)?,
        band_first: band_of(r.get(7)?),
        band_last: band_of(r.get(8)?),
        rel_permille: r.get::<_, i64>(9)?.clamp(0, u32::MAX as i64) as u32,
        ahead: r.get::<_, i64>(10)?.max(0) as u64,
        day_sales: r.get::<_, Option<i64>>(11)?.map(|v| v as f64 / 10.0),
        end: LifeEnd::from_code(r.get(12)?),
        ended_at: r.get(13)?,
    })
}

/// Adds lives that ended to their day's curves.
fn add_to_curves(tx: &rusqlite::Transaction, house: i64, lives: &[capital_core::lives::AuctionLife]) -> Result<()> {
    let mut sums: BTreeMap<(i64, u32, i64), (i64, i64)> = BTreeMap::new();
    for l in lives {
        for (h, cell, gone) in capital_core::lives::contributions(l) {
            let e = sums.entry((l.first_seen.div_euclid(DAY), h, cell.code())).or_default();
            e.0 += 1;
            e.1 += i64::from(gone);
        }
    }
    let mut stmt = tx.prepare_cached(
        "INSERT INTO life_curve(house, day, horizon, cell, cases, gone) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
         ON CONFLICT(house, day, horizon, cell) DO UPDATE SET cases = cases + excluded.cases, gone = gone + excluded.gone",
    )?;
    for ((day, h, cell), (cases, gone)) in sums {
        stmt.execute(params![house, day, h, cell, cases, gone])?;
    }
    Ok(())
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct HistoryRow {
    pub at: Timestamp,
    pub min_buyout: i64,
    pub market_value: i64,
    pub quantity: u64,
}

const ITEM_COLUMNS: &str = "id, name, quality, icon, vendor_sell, vendor_buy, sold_by_vendor, max_stack, binding,
    item_level, required_level, class_name, subclass_name, equip_slot";

fn item_from_row(r: &Row<'_>) -> rusqlite::Result<ItemInfo> {
    let binding: Option<String> = r.get(8)?;
    Ok(ItemInfo {
        id: r.get(0)?,
        name: r.get(1)?,
        quality: r.get::<_, Option<u8>>(2)?.and_then(Quality::from_index),
        icon: r.get(3)?,
        vendor_sell: r.get(4)?,
        vendor_buy: r.get(5)?,
        sold_by_vendor: r.get(6)?,
        max_stack: r.get(7)?,
        binding: binding.as_deref().and_then(Binding::parse),
        item_level: r.get(9)?,
        required_level: r.get(10)?,
        class_name: r.get(11)?,
        subclass_name: r.get(12)?,
        equip_slot: r.get(13)?,
        disenchantable: None,
    })
}

/// One row of `game_fact` into the item's facts (the newest build of its
/// facts is theirs).
fn game_fact_into(f: &mut GameFacts, fact: &str, value: i64, build: Option<u32>) {
    match fact {
        "binding" => f.binding = Binding::from_client(value),
        "stack" => f.max_stack = u32::try_from(value).ok().filter(|s| *s > 0),
        "disenchant" => f.disenchantable = Some(value != 0),
        _ => return,
    }
    f.build = f.build.max(build);
}

/// The client's bindType of a binding (`Binding::from_client`'s inverse).
fn binding_index(b: Binding) -> i64 {
    match b {
        Binding::None => 0,
        Binding::OnPickup => 1,
        Binding::OnEquip => 2,
        Binding::OnUse => 3,
        Binding::Quest => 4,
    }
}

fn binding_str(b: Binding) -> &'static str {
    match b {
        Binding::None => "NONE",
        Binding::OnPickup => "ON_PICKUP",
        Binding::OnEquip => "ON_EQUIP",
        Binding::OnUse => "ON_USE",
        Binding::Quest => "QUEST",
    }
}

fn snapshot_info_from_row(r: &Row<'_>) -> rusqlite::Result<SnapshotInfo> {
    let source: String = r.get(2)?;
    Ok(SnapshotInfo {
        id: r.get(0)?,
        market: r.get(1)?,
        source: SourceKind::parse(&source).unwrap_or(SourceKind::Import),
        taken_at: r.get(3)?,
        fetched_at: r.get(4)?,
        quote_count: r.get(5)?,
    })
}

#[cfg(test)]
mod tests;
