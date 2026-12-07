//! Importing the addon's SavedVariables.

use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::{Engine, EngineError, Result};

/// Largest SavedVariables file accepted (the addon writes a few hundred KB).
pub const MAX_FILE: u64 = 32 * 1024 * 1024;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ImportReport {
    pub characters_updated: u32,
    pub characters_skipped_older: u32,
    pub ledger_new: u32,
    pub points: u32,
    pub recipes: u32,
    /// Item facts and vendor items learned from the client.
    pub items: u32,
    pub merchant_offers: u32,
    pub warnings: Vec<String>,
    pub addon_version: Option<String>,
    pub client_build: Option<String>,
}

/// Setting: the addon's self-test and caught errors from the last import.
pub(crate) const DIAGNOSTICS_KEY: &str = "addon.diagnostics";
/// Setting: item stats the game computed, by `"<id>"` or `"<id>|<suffix>"`.
pub(crate) const ITEM_STATS_KEY: &str = "item.stats";
/// Kept at most (the addon keeps fewer; old entries leave first there).
const ITEM_STATS_MAX: usize = 8_000;

pub(crate) type StatsCache = std::collections::BTreeMap<String, std::collections::BTreeMap<String, f64>>;

pub(crate) fn item_stats(db: &capital_store::Store) -> Result<StatsCache> {
    Ok(db.setting(ITEM_STATS_KEY)?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default())
}

impl Engine {
    /// What the addon's self-test found and the errors it caught, as of the
    /// last import.
    pub fn addon_diagnostics(&self) -> Result<Option<capital_savedvars::export::AddonDiagnostics>> {
        Ok(self.db().setting(DIAGNOSTICS_KEY)?.and_then(|v| serde_json::from_str(&v).ok()))
    }

    /// Imports the text of an `AzerothCapital.lua` SavedVariables file.
    pub fn import_saved_variables(&self, text: &str, now: i64) -> Result<ImportReport> {
        let export = capital_savedvars::decode_file(text)?;
        let mut report = ImportReport {
            warnings: export.warnings.clone(),
            addon_version: export.client.addon_version.clone(),
            client_build: export.client.build.clone(),
            ..Default::default()
        };
        let mut db = self.db();
        let existing = db.characters()?;
        for c in &export.characters {
            // Keep what Battle.net knows about the character, and absorb a
            // record created from the Battle.net account before the addon
            // ever saw it.
            let mut c = c.clone();
            if let Some(old) = existing.iter().find(|o| o.id == c.id) {
                crate::battlenet::carry_profile(old, &mut c);
                // The addon keeps only its latest points: keep the older ones.
                let mut log: Vec<(i64, i64)> = old.money_log.iter().filter(|(at, _)| c.money_log.first().map(|(f, _)| at < f).unwrap_or(true)).copied().collect();
                log.extend(c.money_log.iter().copied());
                let excess = log.len().saturating_sub(2_000);
                log.drain(..excess);
                c.money_log = log;
            }
            let twin = existing.iter().find(|o| o.profile_only() && o.region == c.region && o.name.eq_ignore_ascii_case(&c.name));
            if let Some(t) = twin {
                crate::battlenet::carry_profile(t, &mut c);
            }
            if db.upsert_character(&c)? {
                report.characters_updated += 1;
                if let Some(t) = twin {
                    db.delete_character(&t.id)?;
                }
            } else {
                report.characters_skipped_older += 1;
            }
        }
        // The newest save in the file: exports from now on tell the addon
        // that every purchase up to then is already in their lists.
        if let Some(saved) = export.characters.iter().map(|c| c.updated_at).max().filter(|t| *t > 0) {
            let known = db.setting(crate::addon_data::BASIS_KEY)?.and_then(|v| v.parse::<i64>().ok()).unwrap_or(0);
            if saved > known {
                db.set_setting(crate::addon_data::BASIS_KEY, &saved.to_string())?;
            }
        }
        // The addon's health, shown in Settings.
        db.set_setting(DIAGNOSTICS_KEY, &serde_json::to_string(&export.diagnostics).unwrap_or_default())?;
        if !export.item_stats.is_empty() {
            let mut cache = item_stats(&db)?;
            for (key, stats) in export.item_stats.iter().cloned() {
                if cache.len() < ITEM_STATS_MAX || cache.contains_key(&key) {
                    cache.insert(key, stats);
                }
            }
            db.set_setting(ITEM_STATS_KEY, &serde_json::to_string(&cache).unwrap_or_default())?;
        }
        report.ledger_new = db.insert_ledger(&export.ledger)? as u32;
        // Item facts from the client, and what merchants sell: an item a
        // merchant always has (unlimited supply, for gold) is a vendor item.
        let mut items = export.items.clone();
        for o in export.merchant_offers.iter().filter(|o| o.available.is_none() && o.favor.is_none()) {
            if let Some(price) = o.price {
                let mut i = capital_core::item::ItemInfo::named(o.item_id, "");
                i.sold_by_vendor = true;
                i.vendor_buy = Some((price as f64 / f64::from(o.stack.max(1))).ceil() as i64);
                items.push(i);
            }
        }
        if !items.is_empty() {
            report.items = db.upsert_items(&items, now)? as u32;
        }
        if !export.merchant_offers.is_empty() {
            report.merchant_offers = db.upsert_merchant_offers(&export.merchant_offers)? as u32;
        }
        report.points = db.upsert_points(&export.points, "addon")? as u32;
        if !export.recipes.is_empty() {
            report.recipes = db.upsert_recipes("addon", &export.recipes, now)? as u32;
        }
        Ok(report)
    }

    /// Reads and imports a SavedVariables file from disk.
    pub fn import_saved_variables_file(&self, path: &Path, now: i64) -> Result<ImportReport> {
        let meta = std::fs::metadata(path).map_err(|e| EngineError::Io(format!("{}: {e}", path.display())))?;
        if !meta.is_file() || meta.len() > MAX_FILE {
            return Err(EngineError::Invalid(format!("{} is not a SavedVariables file or is too large", path.display())));
        }
        // Other addons can write into the same file: invalid UTF-8 is
        // replaced rather than rejected.
        let bytes = std::fs::read(path).map_err(|e| EngineError::Io(format!("{}: {e}", path.display())))?;
        self.import_saved_variables(&String::from_utf8_lossy(&bytes), now)
    }

    /// Imports every Azeroth Capital SavedVariables file found under the
    /// game folder (one per WoW account).
    pub fn import_from_game_folder(&self, forever_root: &Path, now: i64) -> Result<ImportReport> {
        let files = crate::wow::find_saved_variables(forever_root);
        if files.is_empty() {
            return Err(EngineError::Invalid(format!(
                "no AzerothCapital.lua found under {}/WTF/Account/*/SavedVariables — log out or /reload once with the addon enabled",
                forever_root.display()
            )));
        }
        let mut total = ImportReport::default();
        let mut failures = Vec::new();
        for f in &files {
            // One unreadable account must not block the others.
            let r = match self.import_saved_variables_file(f, now) {
                Ok(r) => r,
                Err(e) => {
                    failures.push(format!("{}: {e}", f.display()));
                    continue;
                }
            };
            total.characters_updated += r.characters_updated;
            total.characters_skipped_older += r.characters_skipped_older;
            total.ledger_new += r.ledger_new;
            total.points += r.points;
            total.recipes += r.recipes;
            total.items += r.items;
            total.merchant_offers += r.merchant_offers;
            total.warnings.extend(r.warnings);
            total.addon_version = total.addon_version.or(r.addon_version);
            total.client_build = total.client_build.or(r.client_build);
        }
        if failures.len() == files.len() {
            return Err(EngineError::Invalid(failures.join("; ")));
        }
        total.warnings.extend(failures);
        Ok(total)
    }
}
