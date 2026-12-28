//! Importing the addon's SavedVariables.

use std::collections::{BTreeMap, HashMap};
use std::path::Path;

use serde::{Deserialize, Serialize};

use capital_core::auctions::{MarketSnapshot, SourceKind};
use capital_core::market::MarketKey;
use capital_core::session::{FarmSession, SessionSource};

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
    /// Lines of profession trainers' windows (what they teach, at which skill).
    #[serde(default)]
    pub trainer_lines: u32,
    /// Zones whose map art the addon noted.
    pub maps: u32,
    pub warnings: Vec<String>,
    pub addon_version: Option<String>,
    pub client_build: Option<String>,
    /// Items priced by a full auction house scan made in game (0 when the
    /// save had none newer than the prices already known).
    pub scanned_items: u32,
    /// Events of the game's own calendar the addon read in game (0 when the
    /// save had none newer than those already known).
    #[serde(default)]
    pub calendar_events: u32,
    /// Bands of the player's own disenchants whose count grew.
    #[serde(default)]
    pub disenchant_bands: u32,
    /// Days of the addon's own price history added where the app had none.
    #[serde(default)]
    pub history_points: u32,
    /// Farming sessions the addon measured, new or grown since the last
    /// import.
    #[serde(default)]
    pub farm_sessions: u32,
    /// Sessions checked against a goal from nothing, new since the last
    /// import.
    #[serde(default)]
    pub goal_sessions: u32,
    /// Sessions of the Yield addon imported for the first time (its
    /// `Yield.lua` beside the addon's save, read and never written).
    #[serde(default)]
    pub yield_sessions: u32,
    /// Enchanting services new to the app (each also in the ledger).
    #[serde(default)]
    pub services: u32,
    /// Lines of the vendor flipping record new to the app (each sale to a
    /// merchant also in the ledger).
    #[serde(default)]
    pub flips: u32,
    /// Raid nights the addon measured, new or grown since the last import.
    #[serde(default)]
    pub raid_nights: u32,
}

/// The in-game scan as a market snapshot of its house. One scan cannot tell
/// sales: each item keeps the sales a day (and 24 h change) the previous
/// snapshot knew. An item the previous snapshot listed and the scan did not
/// find is sold out: kept, at its last market value, with nothing on sale.
/// The versions of a piece of gear ("of the Bear"…) keep their own prices
/// beside the item's, which count them all together
/// ([`capital_core::pricing::PriceBook::versioned`]).
pub(crate) fn scan_snapshot(scan: &capital_savedvars::export::AuctionScan, market: &MarketKey, previous: Option<&MarketSnapshot>) -> MarketSnapshot {
    use capital_core::auctions::{PriceLevel, PriceQuote};
    let before: std::collections::HashMap<u32, &PriceQuote> =
        previous.map(|p| p.quotes.iter().filter(|q| q.variant.is_empty()).map(|q| (q.item_id, q)).collect()).unwrap_or_default();
    // The median of the units seen (levels beyond the kept ones count at the
    // last kept price).
    let median_of = |quantity: u64, market_value: i64, levels: &[(i64, u64)]| {
        let mut seen = 0;
        levels
            .iter()
            .find(|(_, q)| {
                seen += q;
                seen >= quantity.div_ceil(2)
            })
            .map_or(market_value, |(p, _)| *p)
    };
    let mut quotes: Vec<PriceQuote> = scan
        .items
        .iter()
        .map(|i| {
            let old = before.get(&i.item_id);
            PriceQuote {
                item_id: i.item_id,
                variant: String::new(),
                min_buyout: i.min_unit,
                market_value: i.market_value,
                median: median_of(i.quantity, i.market_value, &i.levels),
                quantity: i.quantity,
                auctions: i.auctions,
                sold_per_day: old.and_then(|o| o.sold_per_day),
                change_24h: old.and_then(|o| o.change_24h),
                sale_rate: old.and_then(|o| o.sale_rate),
                avg_sale: old.and_then(|o| o.avg_sale),
                depth: i.levels.iter().map(|(p, q)| PriceLevel { price: *p, quantity: *q }).collect(),
            }
        })
        .collect();
    for (i, v) in scan.items.iter().flat_map(|i| i.variants.iter().map(move |v| (i, v))) {
        quotes.push(PriceQuote {
            item_id: i.item_id,
            variant: v.variant.clone(),
            min_buyout: v.min_unit,
            market_value: v.market_value,
            median: median_of(v.quantity, v.market_value, &v.levels),
            quantity: v.quantity,
            auctions: v.auctions,
            sold_per_day: None,
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: v.levels.iter().map(|(p, q)| PriceLevel { price: *p, quantity: *q }).collect(),
        });
    }
    let found: std::collections::HashSet<u32> = scan.items.iter().map(|i| i.item_id).collect();
    for (id, q) in before {
        if !found.contains(&id) && q.market_value > 0 {
            let mut gone = (*q).clone();
            gone.quantity = 0;
            gone.auctions = 0;
            gone.depth.clear();
            gone.min_buyout = q.market_value;
            quotes.push(gone);
        }
    }
    quotes.sort_by(|a, b| a.item_id.cmp(&b.item_id).then_with(|| a.variant.cmp(&b.variant)));
    MarketSnapshot { market: market.clone(), source: SourceKind::AddonScan, taken_at: scan.at, quotes }
}

/// Dates in a save are the game's clock, and any other addon can write
/// into the table the save is made from: a date far in the future would
/// freeze what depends on "the latest" (the export's basis, a character's
/// record, a scan's prices) for good. Dates of things that happened are
/// brought back to now; a scan from the future is left out. (A cooldown's
/// ready time and an auction's expiry are in the future by nature.)
fn within_clock(export: &mut capital_savedvars::export::AddonExport, now: i64) {
    let ahead = now.saturating_add(capital_store::MAX_CLOCK_AHEAD);
    let clamp = |t: &mut i64| {
        if *t > ahead {
            *t = now;
        }
    };
    for c in &mut export.characters {
        clamp(&mut c.updated_at);
        c.observed.values_mut().for_each(clamp);
        c.purchases.iter_mut().for_each(|p| clamp(&mut p.at));
        c.money_log.retain(|(at, _)| *at <= ahead);
    }
    export.ledger.iter_mut().for_each(|l| clamp(&mut l.at));
    if export.scan.as_ref().is_some_and(|s| s.at > ahead) || export.other_scans.iter().any(|s| s.at > ahead) {
        export.warnings.push("the in-game scan is dated in the future (is the computer's clock right?): it was not used".into());
    }
    if export.scan.as_ref().is_some_and(|s| s.at > ahead) {
        export.scan = None;
    }
    export.other_scans.retain(|s| s.at <= ahead);
    // A farming session from the future would never leave the list.
    export.farm_sessions.retain(|s| s.started_at <= ahead);
    export.farm_totals.iter_mut().for_each(|t| clamp(&mut t.seen_at));
    // Nor would a raid night.
    export.raid_nights.retain(|n| n.started_at <= ahead);
    export.raid_nights.iter_mut().for_each(|n| clamp(&mut n.ended_at));
    // Nor would a service or an hour of listening from the future.
    export.services.retain(|s| s.at <= ahead);
    export.demand.retain(|b| b.start <= ahead);
    export.services.iter_mut().filter_map(|s| s.updated.as_mut()).for_each(clamp);
    // What a merchant or a trainer asked: the latest visit is believed.
    export.merchant_offers.iter_mut().for_each(|o| clamp(&mut o.offer.seen_at));
    // (Nor was one seen under a build newer than the client's own.)
    if let Some(client) = export.client.build.as_deref() {
        for o in &mut export.merchant_offers {
            o.build = o.build.take().filter(|b| capital_core::merchant::compare_builds(b, client) != std::cmp::Ordering::Greater);
        }
    }
    export.trainer_lines.iter_mut().for_each(|l| clamp(&mut l.seen_at));
    export.points.iter_mut().for_each(|p| clamp(&mut p.at));
    export.ends.iter_mut().for_each(|e| clamp(&mut e.at));
    export.owned.iter_mut().for_each(|o| clamp(&mut o.seen_at));
    // A day of play to come would count in every "last four weeks".
    export.play.retain(|d| d.day <= ahead.div_euclid(capital_core::DAY));
    // A goal set or cleared in the future would refuse every later one.
    for g in &mut export.goals {
        g.set_at = g.set_at.filter(|t| *t <= ahead);
        g.cleared_at = g.cleared_at.filter(|t| *t <= ahead);
    }
    // A reading of the game's calendar from the future would hide every
    // later one.
    if export.calendar.as_ref().is_some_and(|c| c.read_at > ahead) {
        export.calendar = None;
    }
}

/// What the app expected of one craft when a batch was reported.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CraftExpectation {
    pub market: String,
    pub product_id: u32,
    pub recipe: String,
    pub expected_yield: f64,
    /// The reagents of one craft at that moment's prices.
    pub cost: i64,
    /// What one craft's output was expected to bring, net of cut and
    /// expected deposits.
    pub revenue_net: i64,
    pub profit: i64,
    /// Every reagent had a price.
    pub complete: bool,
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
        let mut export = capital_savedvars::decode_file(text)?;
        within_clock(&mut export, now);
        let mut report = ImportReport {
            warnings: export.warnings.clone(),
            addon_version: export.client.addon_version.clone(),
            client_build: export.client.build.clone(),
            ..Default::default()
        };
        let mut db = self.db();
        let mut existing = db.characters()?;
        // A record dated in the future (stored before dates were checked)
        // would refuse every update: it goes, and the save replaces it.
        let ahead = now.saturating_add(capital_store::MAX_CLOCK_AHEAD);
        for old in existing.iter_mut().filter(|o| o.updated_at > ahead) {
            db.delete_character(&old.id)?;
            old.updated_at = now;
        }
        // What each recipe belongs to: the recipes of a profession the
        // character has left are no longer what it knows.
        let catalogue = crate::analysis::merged_recipes(&db)?;
        let by_id: std::collections::HashMap<&str, &capital_core::character::Character> = existing.iter().map(|o| (o.id.as_str(), o)).collect();
        for c in &export.characters {
            // Keep what Battle.net knows about the character, and absorb a
            // record created from the Battle.net account before the addon
            // ever saw it.
            let mut c = c.clone();
            if let Some(old) = by_id.get(c.id.as_str()) {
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
            drop_left_professions(&mut c, &catalogue);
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
        let mut newest_save = false;
        if let Some(saved) = export.characters.iter().map(|c| c.updated_at).max().filter(|t| *t > 0) {
            let known = db.setting(crate::addon_data::BASIS_KEY)?.and_then(|v| v.parse::<i64>().ok()).unwrap_or(0);
            // A basis in the future (stored before dates were checked)
            // would hide every purchase from the addon's count: replaced.
            newest_save = saved >= known || known > ahead;
            if saved > known || known > ahead {
                db.set_setting(crate::addon_data::BASIS_KEY, &saved.to_string())?;
            }
        }
        // A full auction house scan made in game, newer than the prices
        // known for its house: a snapshot of its own. The last scan of each
        // other house the addon keeps (Blackwater beside the faction's) too.
        for scan in export.scan.iter().chain(export.other_scans.iter()) {
            if let Ok(market) = scan.market.parse::<MarketKey>() {
                let newer = db.latest_snapshot_info(&market)?.map(|i| i.taken_at < scan.at).unwrap_or(true);
                if newer && !scan.items.is_empty() {
                    let previous = db.latest_snapshot(&market)?;
                    let snapshot = scan_snapshot(scan, &market, previous.as_ref());
                    db.insert_snapshot(&snapshot, now)?;
                    report.scanned_items += scan.items.len() as u32;
                }
            }
        }
        // The language chosen in game: what is written for the addon speaks
        // it, whatever the app speaks.
        if newest_save {
            db.set_setting(crate::addon_data::LANGUAGE_KEY, export.language.as_deref().unwrap_or_default())?;
        }
        // The addon's health, shown in Settings: the newest save's (each
        // account of the game has its own file, one may be months old).
        if newest_save || db.setting(DIAGNOSTICS_KEY)?.is_none() {
            db.set_setting(DIAGNOSTICS_KEY, &serde_json::to_string(&export.diagnostics).unwrap_or_default())?;
        }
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
        db.drop_nameless_ledger_twins()?;
        db.name_ledger_items(&export.ledger)?;
        // Crafts made in game: reagents used up and units made, so what a
        // product sells for is counted against what its reagents cost.
        if !export.produced.is_empty() {
            let mut by_spell: HashMap<u32, capital_core::recipe::Recipe> = db.recipes()?.into_iter().map(|r| (r.spell_id, r)).collect();
            by_spell.extend(export.recipes.iter().cloned().map(|r| (r.spell_id, r)));
            let mut entries = Vec::new();
            for p in &export.produced {
                let Some(recipe) = by_spell.get(&p.spell_id) else { continue };
                let name_of = |id: u32| db.item(id).ok().flatten().map(|i| i.name).filter(|n| !n.is_empty()).unwrap_or_else(|| format!("#{id}"));
                entries.extend(capital_core::ledger::craft_entries(&p.character_id, p.started_at.min(now), p.at.min(now), recipe, p.crafts, name_of));
            }
            db.upsert_ledger(&entries)?;
        }
        // The newest client build seen (the newest save's, when this is
        // it): an offer of an older one is no longer used.
        if let Some(build) = export.client.build.as_deref() {
            if newest_save {
                db.set_client_build(build)?;
            } else {
                db.note_client_build(build)?;
            }
        }
        // Item facts from the client, and what merchants sell: an item a
        // merchant always has (unlimited supply, for gold) is a vendor item,
        // at the price of the latest visit under the newest build.
        let mut items = export.items.clone();
        let current = capital_core::merchant::current_offers(&export.merchant_offers, export.client.build.as_deref(), None);
        for o in current.iter().filter(|o| o.available.is_none() && o.favor.is_none()) {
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
        // What the game client itself said of items (how they bind, their
        // stack, that one cannot be disenchanted): kept apart, over the
        // catalogues' word, whatever a catalogue writes later.
        if !export.game_facts.is_empty() {
            db.put_game_facts(&export.game_facts, now)?;
        }
        if !export.merchant_offers.is_empty() {
            report.merchant_offers = db.upsert_merchant_offers(&export.merchant_offers)? as u32;
        }
        // How long the profession cooldowns last, as the game said it.
        if !export.cooldown_lengths.is_empty() {
            crate::terminal::keep_cooldown_lengths(&db, &export.cooldown_lengths)?;
        }
        if !export.trainer_lines.is_empty() {
            report.trainer_lines = db.upsert_trainer_lines(&export.trainer_lines)? as u32;
        }
        if !export.places.is_empty() {
            // A date ahead of now would keep a place where it is for good.
            let places: Vec<_> = export.places.iter().cloned().map(|mut p| {
                p.at = p.at.min(now);
                p
            }).collect();
            db.upsert_places(&places)?;
        }
        if !export.map_art.is_empty() {
            report.maps = db.upsert_map_art(&export.map_art, now)? as u32;
        }
        report.points = db.upsert_points(&export.points, "addon")? as u32;
        if !export.recipes.is_empty() {
            report.recipes = db.upsert_recipes("addon", &export.recipes, now)? as u32;
        }
        // The player's own disenchants (quantities, never gold), the recipes
        // that make no item each character knows (kept for later: nothing
        // weighs them yet), and the addon's own price history of each house
        // where the app has no point of that item and day.
        if !export.disenchant_bands.is_empty() {
            report.disenchant_bands = db.upsert_disenchant_bands(&export.disenchant_bands, now)? as u32;
        }
        let log: Vec<_> = export.disenchant_log.iter().filter(|e| e.at <= ahead).cloned().collect();
        if !log.is_empty() {
            db.insert_disenchant_log(&log)?;
        }
        if !export.effects.is_empty() {
            for c in export.characters.iter().filter(|c| !c.known_recipes.is_empty()) {
                let known = c.known_recipe_set();
                let theirs: Vec<_> = export.effects.iter().filter(|e| known.contains(&e.spell_id)).cloned().collect();
                db.put_known_effects(&c.id, &theirs, now)?;
            }
        }
        let mut by_market: std::collections::BTreeMap<&str, Vec<(u32, capital_store::HistoryRow)>> = std::collections::BTreeMap::new();
        let (today, oldest) = (now.div_euclid(capital_core::DAY), (now - capital_store::BLIZZARD_TTL_SECS).div_euclid(capital_core::DAY));
        for h in export.history.iter().filter(|h| h.day <= today && h.day > oldest) {
            let at = (h.day * capital_core::DAY + capital_core::DAY / 2).min(now);
            by_market.entry(h.market.as_str()).or_default().push((h.item_id, capital_store::HistoryRow { at, min_buyout: h.min_buyout, market_value: h.market_value, quantity: h.quantity }));
        }
        for (market, rows) in by_market {
            if let Ok(market) = market.parse::<MarketKey>() {
                report.history_points += db.fill_history(&market, capital_store::ADDON_HISTORY_SOURCE, &rows, capital_core::DAY)? as u32;
            }
        }
        drop(db);
        // The game's own calendar, merged into the app's.
        if let Some(calendar) = &export.calendar {
            report.calendar_events = self.keep_game_calendar(calendar, export.client.region.as_deref(), now)?;
        }
        // The farming sessions the addon measured, and each source's
        // totals (quantities and times).
        if !export.farm_sessions.is_empty() {
            report.farm_sessions = self.db().upsert_farm_sessions(&export.farm_sessions, "addon")? as u32;
        }
        if !export.farm_totals.is_empty() {
            self.db().upsert_farm_totals(&export.farm_totals)?;
        }
        // The goals from nothing set or cleared in game (the newest kept)
        // and the sessions the addon checked against them.
        for g in &export.goals {
            if let Some(at) = g.cleared_at {
                self.keep_addon_clear(&g.character_id, at)?;
            }
            if let (Some(target), Some(days), Some(chip), Some(set_at)) = (g.target, g.days, g.chip.clone(), g.set_at) {
                self.keep_addon_goal(&crate::zero::ZeroGoalSpec { character_id: g.character_id.clone(), target, days, chip, set_at, item_id: g.item_id, first_target: g.first_target, reached_at: g.reached_at })?;
            }
            self.add_past_goals(&g.character_id, &g.past, now)?;
            if !g.checkpoints.is_empty() {
                report.goal_sessions += self.add_goal_checkpoints(&g.character_id, &g.checkpoints, now)?;
            }
        }
        // "Never this item" chosen in game, or taken back there.
        self.keep_never(&export.never, now)?;
        // The raid nights the addon measured: what each character's bags
        // used up inside raids, night by night.
        report.raid_nights = self.keep_raid_nights(&export.raid_nights)?;
        // The enchanting services (each in the ledger as income of its own
        // kind, once, updated when a later save says more of it; those the
        // player took off the log go), and the listening for requests: the
        // hours of the last 30 days, the weeks of the player's record.
        let (services, entries) = self.keep_services(&export.services, &export.services_removed, &export.effects)?;
        report.services = services;
        report.ledger_new += entries;
        // Vendor flipping: the last scan's listings under the merchant's
        // price, the record, each sale to a merchant in the ledger once.
        let (flips, entries) = self.keep_flips(&export, now)?;
        report.flips = flips;
        report.ledger_new += entries;
        let demand: Vec<_> = export
            .demand
            .iter()
            .filter(|b| b.start + b.span() > now - if b.weekly { capital_core::services::RECORD_SECS } else { capital_core::services::RECENT_SECS })
            .cloned()
            .collect();
        if !demand.is_empty() {
            self.db().put_demand(&demand)?;
        }
        self.note_craft_expectations(&export.produced, now)?;
        // Where the game says each recipe comes from (its own text).
        self.keep_recipe_sources(&export.recipe_sources)?;
        // The player's own auctions and how they ended, the time played,
        // and what came of the app's advice.
        self.record_own_results(&export, now)?;
        // What came of each kind of advice, case by case (personal rates).
        self.keep_outcomes(&export.outcomes, now)?;
        // What the weekly card of shared results is made of (kept here; it
        // is sent only after the player's yes).
        self.keep_share(&export.share, now)?;
        // The tuning on the player's results, worked out again on them.
        self.recalibrate(now)?;
        // A scan made in game is an hour of prices: the liquidity of its
        // house is worked out again (at most every six hours).
        for scan in export.scan.iter().chain(export.other_scans.iter()) {
            if let Ok(market) = scan.market.parse::<MarketKey>() {
                self.update_front_stats(&market, now)?;
            }
        }
        Ok(report)
    }

    /// What the app expects of each batch of crafts the addon reported, at
    /// this moment's prices of the crafter's own house: kept beside the
    /// batch, to set against what it made once its units are sold.
    fn note_craft_expectations(&self, produced: &[capital_savedvars::export::Production], now: i64) -> Result<()> {
        if produced.is_empty() {
            return Ok(());
        }
        let characters = self.db().characters()?;
        let mut views: HashMap<String, Vec<capital_core::crafting::CraftEvaluation>> = HashMap::new();
        for p in produced {
            let Some(market) = characters.iter().find(|c| c.id == p.character_id).and_then(|c| c.home_market()) else { continue };
            let key = format!("{}|{}", market.id(), p.character_id);
            if !views.contains_key(&key) {
                let evaluations = self.crafting_all(&market, Some(&p.character_id)).map(|v| v.evaluations).unwrap_or_default();
                views.insert(key.clone(), evaluations);
            }
            let Some(e) = views[&key].iter().find(|e| e.spell_id == p.spell_id) else { continue };
            let expectation = CraftExpectation {
                market: market.id(),
                product_id: e.product_id,
                recipe: e.name.clone(),
                expected_yield: e.expected_yield,
                cost: e.cost,
                revenue_net: e.shown_takings(),
                profit: e.profit,
                complete: e.complete,
            };
            let batch = capital_core::ledger::craft_batch(&p.character_id, p.spell_id, p.started_at.min(now));
            self.db().upsert_craft_expectation(&batch, p.spell_id, &p.character_id, p.started_at.min(now), p.crafts, &serde_json::to_string(&expectation).unwrap_or_default())?;
        }
        Ok(())
    }

    /// Reads and imports a SavedVariables file from disk.
    pub fn import_saved_variables_file(&self, path: &Path, now: i64) -> Result<ImportReport> {
        let meta = std::fs::metadata(path).map_err(|e| EngineError::Io(format!("{}: {e}", path.display())))?;
        if !meta.is_file() || meta.len() > MAX_FILE {
            return Err(EngineError::Invalid(format!("{} is not a SavedVariables file or is too large", path.display())));
        }
        // Other addons can write into the same file: invalid UTF-8 is
        // replaced rather than rejected. The read stops at the size limit
        // whatever the file has grown to since it was measured.
        let mut bytes = Vec::new();
        std::fs::File::open(path)
            .and_then(|f| std::io::Read::read_to_end(&mut std::io::Read::take(f, MAX_FILE + 1), &mut bytes))
            .map_err(|e| EngineError::Io(format!("{}: {e}", path.display())))?;
        if bytes.len() as u64 > MAX_FILE {
            return Err(EngineError::Invalid(format!("{} is too large", path.display())));
        }
        let mut report = self.import_saved_variables(&String::from_utf8_lossy(&bytes), now)?;
        // The Yield addon's sessions, when its save is beside this one.
        if let Some(y) = path.parent().map(|d| d.join(YIELD_FILE)).filter(|p| p.is_file()) {
            match self.import_yield_file(&y, now) {
                Ok(n) => report.yield_sessions = n,
                Err(e) => report.warnings.push(format!("{}: {e}", y.display())),
            }
        }
        Ok(report)
    }

    /// Imports the farming sessions a Yield addon's save holds (`Yield.lua`,
    /// [`yield_sessions`]), each once: a session already kept (the same
    /// character and start) is left as it is. The file is only read.
    /// Returns the sessions new to the app.
    pub fn import_yield_file(&self, path: &Path, now: i64) -> Result<u32> {
        let meta = std::fs::metadata(path).map_err(|e| EngineError::Io(format!("{}: {e}", path.display())))?;
        if !meta.is_file() || meta.len() > MAX_FILE {
            return Err(EngineError::Invalid(format!("{} is not a SavedVariables file or is too large", path.display())));
        }
        let mut bytes = Vec::new();
        std::fs::File::open(path)
            .and_then(|f| std::io::Read::read_to_end(&mut std::io::Read::take(f, MAX_FILE + 1), &mut bytes))
            .map_err(|e| EngineError::Io(format!("{}: {e}", path.display())))?;
        if bytes.len() as u64 > MAX_FILE {
            return Err(EngineError::Invalid(format!("{} is too large", path.display())));
        }
        self.import_yield(&String::from_utf8_lossy(&bytes), now)
    }

    /// [`Engine::import_yield_file`] on the text of the file.
    pub fn import_yield(&self, text: &str, now: i64) -> Result<u32> {
        let ahead = now.saturating_add(capital_store::MAX_CLOCK_AHEAD);
        let sessions: Vec<FarmSession> = yield_sessions(text)?.into_iter().filter(|s| s.started_at <= ahead).collect();
        if sessions.is_empty() {
            return Ok(0);
        }
        Ok(self.db().upsert_farm_sessions(&sessions, YIELD_ORIGIN)? as u32)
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
            total.trainer_lines += r.trainer_lines;
            total.maps += r.maps;
            total.recipes += r.recipes;
            total.calendar_events += r.calendar_events;
            total.items += r.items;
            total.merchant_offers += r.merchant_offers;
            total.farm_sessions += r.farm_sessions;
            total.goal_sessions += r.goal_sessions;
            total.yield_sessions += r.yield_sessions;
            total.services += r.services;
            total.raid_nights += r.raid_nights;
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

// ------------------------------------------- the Yield addon's sessions

/// The Yield addon's save, beside the addon's own in the account's
/// SavedVariables folder.
pub const YIELD_FILE: &str = "Yield.lua";
/// The origin its sessions are kept under («da Yield»).
pub const YIELD_ORIGIN: &str = "yield";

/// `{ [id] = n }` or `"id:n;id:n"`: an item's counts as Yield keeps them.
fn yield_counts(v: Option<&capital_savedvars::lua::LuaValue>, into: &mut BTreeMap<u32, u64>) {
    use capital_savedvars::lua::{LuaKey, LuaValue};
    let mut add = |id: i64, n: i64| {
        if let (Ok(id), Ok(n)) = (u32::try_from(id), u64::try_from(n)) {
            if id > 0 && (1..=1_000_000).contains(&n) && (into.len() < 200 || into.contains_key(&id)) {
                *into.entry(id).or_insert(0) += n;
            }
        }
    };
    match v {
        Some(LuaValue::Table(t)) => {
            for (k, v) in t.entries.iter().take(500) {
                if let (LuaKey::Int(id), Some(n)) = (k, v.as_i64()) {
                    add(*id, n);
                }
            }
        }
        Some(LuaValue::String(text)) => {
            for pair in text.split(';').take(500) {
                if let Some((id, n)) = pair.split_once(':') {
                    if let (Ok(id), Ok(n)) = (id.trim().parse::<i64>(), n.trim().trim_end_matches('!').parse::<i64>()) {
                        add(id, n);
                    }
                }
            }
        }
        _ => {}
    }
}

#[derive(Default)]
struct YieldTally {
    count: u64,
    skins: u64,
    coins: i64,
    items: BTreeMap<u32, u64>,
    skin_items: BTreeMap<u32, u64>,
}

/// A Yield source summed over its places in the open world (positive
/// map ids; an instance is keyed by a negative one) and its solo and group
/// buckets: { kills (gathers for a gathering kind), skins, money, items,
/// skinItems }.
fn yield_tally(src: &capital_savedvars::lua::LuaTable) -> YieldTally {
    use capital_savedvars::lua::{LuaKey, LuaValue};
    let mut t = YieldTally::default();
    let Some(locations) = src.get("locations").and_then(LuaValue::as_table) else { return t };
    for (map, spots) in locations.entries.iter().take(200) {
        let (LuaKey::Int(map), Some(spots)) = (map, spots.as_table()) else { continue };
        if *map <= 0 {
            continue;
        }
        for spot in spots.entries.values().take(200).filter_map(LuaValue::as_table) {
            for mode in ["solo", "group"] {
                let Some(b) = spot.get(mode).and_then(LuaValue::as_table) else { continue };
                let n = |k: &str| b.get(k).and_then(LuaValue::as_i64).filter(|v| (0..1_000_000_000_000).contains(v)).unwrap_or(0);
                t.count += n("kills") as u64;
                t.skins += n("skins") as u64;
                t.coins += n("money");
                yield_counts(b.get("items"), &mut t.items);
                yield_counts(b.get("skinItems"), &mut t.skin_items);
            }
        }
    }
    t
}

/// The farming sessions of a Yield addon's save (`YieldDB`), as the app's
/// own: `characters[guid].sessions`, each stored session (not the legacy
/// «Before sessions» sum) with its start, tracked seconds and XP; its zone
/// the map with the most tracked time (`time[map][subzone]`), a session
/// mostly inside an instance left out; its sources (`sources[key] = { kind,
/// locations[map][subzone].solo|group }`): a creature's (`c:<npc>`) kills,
/// coins and items, and its skins apart; a herb's or a vein's node
/// (`o:<object>`, kind `herbalism` or `mining`) by its gathers; fishing by
/// the session's zone; another object opened and the coin shares of a
/// group as `x0`. Containers, rewards, purchases and crafts are not
/// farming and are left out. At most 1,000 sessions a character.
pub fn yield_sessions(text: &str) -> Result<Vec<FarmSession>> {
    use capital_savedvars::lua::{LuaKey, LuaValue};
    let vars = capital_savedvars::lua::parse_file(text).map_err(|e| EngineError::Invalid(format!("Yield.lua: {e}")))?;
    let Some(db) = vars.get("YieldDB").and_then(LuaValue::as_table) else { return Ok(Vec::new()) };
    let Some(characters) = db.get("characters").and_then(LuaValue::as_table) else { return Ok(Vec::new()) };
    let mut out = Vec::new();
    for (guid, c) in characters.entries.iter().take(200) {
        let (LuaKey::Str(guid), Some(c)) = (guid, c.as_table()) else { continue };
        if guid.is_empty() || guid.len() > 64 || !guid.chars().all(|x| x.is_ascii_alphanumeric() || x == '-') {
            continue;
        }
        let Some(sessions) = c.get("sessions").and_then(LuaValue::as_table) else { continue };
        for ds in sessions.entries.values().take(1_000).filter_map(LuaValue::as_table) {
            if ds.get("legacy").and_then(LuaValue::as_bool).unwrap_or(false) {
                continue;
            }
            let int = |k: &str| ds.get(k).and_then(LuaValue::as_f64).filter(|v| v.is_finite()).map(|v| v.floor() as i64);
            let (Some(started_at), Some(active_secs)) = (int("startTime").filter(|t| *t > 0), int("seconds").filter(|s| (capital_core::session::MIN_ACTIVE_SECS..=7 * 86_400).contains(s))) else { continue };
            // The zone with the most tracked time.
            let mut by_map: BTreeMap<i64, f64> = BTreeMap::new();
            if let Some(time) = ds.get("time").and_then(LuaValue::as_table) {
                for (map, spots) in time.entries.iter().take(200) {
                    let (LuaKey::Int(map), Some(spots)) = (map, spots.as_table()) else { continue };
                    let secs: f64 = spots.entries.values().filter_map(LuaValue::as_f64).filter(|v| v.is_finite() && *v > 0.0).sum();
                    *by_map.entry(*map).or_insert(0.0) += secs;
                }
            }
            let Some((&zone, _)) = by_map.iter().max_by(|a, b| a.1.total_cmp(b.1).then(b.0.cmp(a.0))) else { continue };
            let Ok(map_id) = u32::try_from(zone) else { continue };
            if map_id == 0 {
                continue;
            }
            let mut sources: BTreeMap<String, SessionSource> = BTreeMap::new();
            let mut put = |key: String, count: u64, coins: i64, items: &BTreeMap<u32, u64>| {
                if count == 0 && coins == 0 && items.is_empty() {
                    return;
                }
                let s = sources.entry(key.clone()).or_insert_with(|| SessionSource { key, ..Default::default() });
                s.count += count;
                s.coins += coins;
                let mut merged: BTreeMap<u32, u64> = s.items.iter().copied().collect();
                for (id, n) in items {
                    *merged.entry(*id).or_insert(0) += n;
                }
                s.items = merged.into_iter().collect();
            };
            if let Some(list) = ds.get("sources").and_then(LuaValue::as_table) {
                for (key, src) in list.entries.iter().take(2_000) {
                    let (LuaKey::Str(key), Some(src)) = (key, src.as_table()) else { continue };
                    let kind = src.get("kind").and_then(LuaValue::as_str).unwrap_or("").to_ascii_lowercase();
                    let t = yield_tally(src);
                    let id = key.split_once(':').and_then(|(_, id)| id.parse::<u32>().ok()).filter(|i| *i > 0);
                    match (key.split_once(':').map(|(k, _)| k).unwrap_or(key.as_str()), id) {
                        ("c", Some(npc)) => {
                            put(format!("c{npc}"), t.count, t.coins, &t.items);
                            put(format!("s{npc}"), t.skins, 0, &t.skin_items);
                        }
                        ("o", Some(object)) if kind == "herbalism" || kind == "mining" => put(format!("o{object}"), t.count, t.coins, &t.items),
                        ("o", Some(_)) => put("x0".into(), t.count, t.coins, &t.items),
                        ("fishing", _) => put(format!("f{map_id}"), t.count, t.coins, &t.items),
                        ("party-coin", _) => put("x0".into(), 0, t.coins, &BTreeMap::new()),
                        _ => {}
                    }
                }
            }
            if sources.is_empty() {
                continue;
            }
            let sources: Vec<SessionSource> = sources.into_values().collect();
            let kills = sources.iter().filter(|s| s.key.starts_with('c')).map(|s| s.count).sum();
            let coins = sources.iter().map(|s| s.coins).sum();
            let ended_at = int("endTime").or_else(|| int("lastActive")).filter(|e| *e >= started_at).unwrap_or(started_at + active_secs);
            out.push(FarmSession {
                character_id: guid.clone(),
                started_at,
                ended_at,
                map_id,
                active_secs,
                kills,
                coins,
                xp: int("xp").filter(|x| (0..100_000_000).contains(x)).unwrap_or(0),
                repairs: None,
                sources,
                level: None,
                group: None,
            });
        }
    }
    Ok(out)
}

/// Gathering professions, by their names in the languages the app reads:
/// with the crafting ones (`leveling::PROFESSIONS`), every profession a
/// character can have, so an unknown name means an unknown language.
/// The professions with no recipes, as English, Italian, German, French
/// and Spanish clients name them (Leveling.lua's `CLIENT_NAMES`).
const GATHERING: [&str; 14] = [
    "herbalism", "erbalismo", "kräuterkunde", "herboristerie", "herboristería",
    "skinning", "scuoiatura", "kürschnerei", "dépeçage", "desuello",
    "fishing", "pesca", "angeln", "pêche",
];

/// Takes out of what a character knows the recipes of the professions it no
/// longer has (leatherworking left for herbalism): the game's list of
/// recipes the addon keeps only grows, and the plan would go on listing
/// them. Only when the character's professions are known and every name is
/// one the app can read (a client in a language it does not know changes
/// nothing), and
/// only recipes of a profession the catalogue names.
pub(crate) fn drop_left_professions(c: &mut capital_core::character::Character, recipes: &[capital_core::recipe::Recipe]) {
    if c.professions.is_empty() {
        return;
    }
    let mut held = std::collections::HashSet::new();
    for p in &c.professions {
        match crate::leveling::profession_slug(&p.name) {
            Some(slug) => {
                held.insert(slug);
            }
            None if GATHERING.contains(&p.name.trim().to_lowercase().as_str()) => {}
            None => return,
        }
    }
    let mut gone: std::collections::HashSet<u32> = std::collections::HashSet::new();
    for r in recipes {
        let Some(slug) = crate::leveling::profession_slug(&r.profession) else { continue };
        if !held.contains(slug) {
            gone.insert(r.spell_id);
            gone.extend(r.aliases.iter().copied());
        }
    }
    if gone.is_empty() {
        return;
    }
    c.known_recipes.retain(|id| !gone.contains(id));
    c.profile_recipes.retain(|id| !gone.contains(&capital_core::recipe::api_id(*id)));
    c.cooldowns.retain(|id, _| !gone.contains(id));
}

#[cfg(test)]
mod scan_tests {
    use super::*;
    use std::sync::Arc;

    #[test]
    fn an_in_game_scan_becomes_prices_of_its_house_and_keeps_known_sales() {
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let before = e.db().latest_snapshot(&market).unwrap().unwrap();
        let sold = before.quotes.iter().find(|q| q.item_id == 900_002).and_then(|q| q.sold_per_day);
        let text = format!(
            "AzerothCapitalDB = {{ schema = 2, characters = {{}}, scan = {{ at = {}, market = \"{}\", listings = 3, items = {{ [900002] = {{ 77, 31, 3, 80, {{ 77, 20, 90, 10, 5000, 1 }} }} }} }} }}",
            now + 600,
            market.id()
        );
        let report = e.import_saved_variables(&text, now + 700).unwrap();
        assert_eq!(report.scanned_items, 1);
        let after = e.db().latest_snapshot(&market).unwrap().unwrap();
        assert_eq!((after.source, after.taken_at), (SourceKind::AddonScan, now + 600));
        let q = after.quotes.iter().find(|q| q.item_id == 900_002).unwrap();
        assert_eq!((q.min_buyout, q.market_value, q.quantity, q.auctions, q.median), (77, 80, 31, 3, 77));
        assert_eq!(q.depth.len(), 3);
        assert_eq!(q.sold_per_day, sold, "sales a day kept from the previous prices");
        // An item the scan did not find is sold out, not forgotten.
        let gone = after.quotes.iter().find(|q| q.item_id == 900_001).unwrap();
        assert_eq!((gone.quantity, gone.depth.len()), (0, 0));
        assert_eq!(after.quotes.len(), before.quotes.len());
        // The same save again: nothing new.
        assert_eq!(e.import_saved_variables(&text, now + 800).unwrap().scanned_items, 0);
    }

    #[test]
    fn gear_in_versions_is_no_bargain_from_an_in_game_scan() {
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        // Two versions of 900002, one far under the other: the item's own
        // row counts them together.
        let text = |variants: &str| {
            format!(
                "AzerothCapitalDB = {{ schema = 2, characters = {{}}, scan = {{ at = {}, market = \"{}\", listings = 40, items = {{ [900002] = {{ 1000, 40, 40, 9000, {{ 1000, 2, 9000, 38 }} }} }}{variants} }} }}",
                now + 600,
                market.id()
            )
        };
        let flips = |save: &str| {
            let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
            e.seed_demo(now).unwrap();
            e.import_saved_variables(save, now + 700).unwrap();
            let mut snap = e.db().latest_snapshot(&market).unwrap().unwrap();
            let items = e.db().items().unwrap();
            for q in snap.quotes.iter_mut().filter(|q| q.item_id == 900_002 && q.is_base()) {
                (q.sold_per_day, q.avg_sale, q.change_24h) = (Some(100.0), None, None);
            }
            let book = capital_core::pricing::PriceBook::new(&snap, &items, capital_core::fees::FeeSchedule::FACTION);
            let found = capital_core::trading::find_flips(&book, &Default::default(), &capital_core::trading::FlipParams { budget: 100_000_000, ..Default::default() });
            (book.versioned(900_002), found.iter().any(|f| f.item_id == 900_002), snap)
        };
        let (versioned, offered, _) = flips(&text(""));
        assert_eq!((versioned, offered), (false, true), "a plain item far under its value");
        let (versioned, offered, snap) = flips(&text(", variants = { [900002] = { [\"s:5\"] = \"1000 2 2 1000 1000 2\", [\"b:7,9\"] = \"9000 38 38 9000 9000 38\", [\"x\"] = \"1 1 1 1\", [\"s:6\"] = \"broken\" } }"));
        assert_eq!((versioned, offered), (true, false), "its cheap version is another item");
        let of = |v: &str| snap.quotes.iter().find(|q| q.item_id == 900_002 && q.variant == v).map(|q| (q.min_buyout, q.market_value, q.median, q.quantity, q.auctions));
        assert_eq!(of("s:5"), Some((1_000, 1_000, 1_000, 2, 2)));
        assert_eq!(of("b:7,9"), Some((9_000, 9_000, 9_000, 38, 38)));
        assert_eq!(snap.quotes.iter().filter(|q| q.item_id == 900_002).count(), 3, "a key or a text the addon does not write is left out");
    }

    #[test]
    fn the_recipes_of_a_profession_left_are_no_longer_known() {
        use capital_core::recipe::Recipe;
        let recipe = |id: u32, profession: &str| -> Recipe {
            serde_json::from_value(serde_json::json!({"spell_id": id, "name": format!("r{id}"), "profession": profession, "product_id": id, "yield_min": 1, "yield_max": 1, "reagents": []})).unwrap()
        };
        let catalogue = vec![recipe(1, "alchemy"), recipe(2, "leatherworking"), recipe(3, "Leatherworking"), recipe(4, "fishing-lore")];
        let base = serde_json::json!({
            "id": "Player-0000-00000001", "name": "Liraen", "region": "eu", "ruleset": "normal", "faction": "alliance",
            "level": 40, "money": 0, "known_recipes": [1, 2, 3, 4], "updated_at": 0,
            "professions": [{"name": "Alchemy", "rank": 288, "max_rank": 300}, {"name": "Herbalism", "rank": 120, "max_rank": 150}]
        });
        let mut c: capital_core::character::Character = serde_json::from_value(base.clone()).unwrap();
        drop_left_professions(&mut c, &catalogue);
        assert_eq!(c.known_recipes, vec![1, 4], "leatherworking left for herbalism; a profession the catalogue does not name stays");
        // A French client's name is read too: the same as in English.
        let mut french = base.clone();
        french["professions"] = serde_json::json!([{"name": "Alchimie", "rank": 288, "max_rank": 300}, {"name": "Herboristerie", "rank": 120, "max_rank": 150}]);
        let mut c: capital_core::character::Character = serde_json::from_value(french).unwrap();
        drop_left_professions(&mut c, &catalogue);
        assert_eq!(c.known_recipes, vec![1, 4]);
        // A name the app cannot read (a language it does not know): nothing changes.
        let mut other = base.clone();
        other["professions"] = serde_json::json!([{"name": "연금술", "rank": 288, "max_rank": 300}]);
        let mut c: capital_core::character::Character = serde_json::from_value(other).unwrap();
        drop_left_professions(&mut c, &catalogue);
        assert_eq!(c.known_recipes, vec![1, 2, 3, 4]);
        // No professions known yet: nothing changes either.
        let mut none = base;
        none["professions"] = serde_json::json!([]);
        let mut c: capital_core::character::Character = serde_json::from_value(none).unwrap();
        drop_left_professions(&mut c, &catalogue);
        assert_eq!(c.known_recipes.len(), 4);
    }

    #[test]
    fn the_last_scan_of_every_house_the_addon_keeps_is_imported() {
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let now = 1_796_400_000;
        let row = "{ 77, 31, 3, 80, { 77, 20, 90, 11 } }";
        let text = format!(
            "AzerothCapitalDB = {{ schema = 2, characters = {{}}, \
             scan = {{ at = {a}, market = \"eu/normal/neutral\", listings = 3, items = {{ [900002] = {row} }} }}, \
             scans = {{ [\"eu/normal/alliance\"] = {{ at = {b}, market = \"eu/normal/alliance\", listings = 3, items = {{ [900002] = {row}, [900003] = {row} }} }}, \
                        [\"eu/normal/neutral\"] = {{ at = {b}, market = \"eu/normal/neutral\", listings = 1, items = {{ [900002] = {row} }} }} }} }}",
            a = now - 60,
            b = now - 3600,
        );
        let report = e.import_saved_variables(&text, now).unwrap();
        assert_eq!(report.scanned_items, 3, "the newest scan (Blackwater) and the faction's kept beside it; a stale copy of the newest house is not read twice");
        for (id, items) in [("eu/normal/neutral", 1), ("eu/normal/alliance", 2)] {
            let market: MarketKey = id.parse().unwrap();
            let snap = e.db().latest_snapshot(&market).unwrap().unwrap();
            assert_eq!(snap.source, SourceKind::AddonScan);
            assert_eq!(snap.quotes.iter().filter(|q| q.quantity > 0).count(), items, "{id}");
        }
    }
}

#[cfg(test)]
mod own_observation_tests {
    use super::*;
    use std::sync::Arc;

    /// The player's own disenchants, the recipes that make no item each
    /// character knows, and the addon's own price history of a house the
    /// app has none of: read, kept, and the history said by its source.
    #[test]
    fn the_addons_own_observations_are_kept() {
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let today = now.div_euclid(capital_core::DAY);
        let text = format!(
            r#"AzerothCapitalDB = {{ schema = 2,
              characters = {{ ["Player-1-0DE0A17"] = {{ guid = "Player-1-0DE0A17", name = "Liraen", surname = "Ashwood", faction = "Alliance", region = "eu", ruleset = "normal",
                level = 30, money = 1000, updated = {now}, recipes = {{ [7418] = true, [2330] = true }}, professions = {{ {{ name = "Enchanting", rank = 150, max = 225 }} }} }} }},
              disenchants = {{ bands = {{ ["2:armor:35"] = {{ n = 21, r = {{ [11083] = 74, [11134] = 4 }} }} }}, log = {{ {{ at = {at}, i = 990101, q = 2, l = 33, b = "2:armor:35", r = {{ [11083] = 3 }} }} }} }},
              effects = {{ [7418] = {{ name = "Enchant Bracer - Minor Health", prof = "Enchanting", r = {{ {{ 10940, 1 }} }} }}, [7420] = {{ name = "Enchant Chest - Minor Health", prof = "Enchanting", r = {{ {{ 10940, 1 }} }} }} }},
              history = {{ ["eu/normal/horde"] = {{ day = {today}, items = {{ [2447] = "{d2}:150:140:30:0;{d1}:155:150:28:4;{d0}:160:152:25:0;{future}:9:9:9:0" }} }} }} }}"#,
            at = now - 600,
            d2 = today - 2,
            d1 = today - 1,
            d0 = today,
            future = today + 3,
        );
        let report = e.import_saved_variables(&text, now).unwrap();
        assert_eq!(report.disenchant_bands, 1);
        assert_eq!(e.db().disenchant_bands().unwrap()["2:armor:35"].n, 21);
        assert_eq!(e.db().disenchant_log(0).unwrap().len(), 1);
        // The enchantment the character knows, not the one it does not.
        let effects = e.known_effects(Some("Player-1-0DE0A17")).unwrap();
        assert_eq!(effects.iter().map(|(_, x)| x.spell_id).collect::<Vec<_>>(), vec![7418]);
        // The house the app has no prices of: three days, none in the future.
        assert_eq!(report.history_points, 3);
        let horde: MarketKey = "eu/normal/horde".parse().unwrap();
        let h = e.db().history(&horde, 2447, 0).unwrap();
        assert_eq!(h.iter().map(|r| r.market_value).collect::<Vec<_>>(), vec![150, 155, 160]);
        assert!(h.iter().all(|r| r.at <= now));
        // Said by its source where the references use it.
        let mut settings = e.settings().unwrap();
        settings.language = "en".into();
        let home = e.active_market().unwrap();
        let db = e.db();
        let words = crate::analysis::history_origin_words(&db, &settings, &horde, now).unwrap();
        assert_eq!(words.as_deref(), Some("Usual prices: also from your in-game scans (3 days of 14)."));
        assert_eq!(crate::analysis::history_origin_words(&db, &settings, &home, now).unwrap(), None, "the app's own house: its own sources");
        drop(db);
        // Read again: nothing twice.
        assert_eq!(e.import_saved_variables(&text, now).unwrap().history_points, 0);
    }
}

#[cfg(test)]
mod farm_tests {
    use super::*;
    use std::sync::Arc;

    const NOW: i64 = 1_765_500_000;
    const LIRAEN: &str = "Player-1403-0A1B2C3D";

    /// A Yield save (synthetic, `fixtures/yield_sessions.lua`) read as the
    /// app's own sessions.
    #[test]
    fn yields_sessions_are_read_as_the_apps_own() {
        let sessions = yield_sessions(include_str!("../../../fixtures/yield_sessions.lua")).unwrap();
        assert_eq!(sessions.len(), 2, "the legacy sum, the instance and the half minute left out: {sessions:?}");
        let s = &sessions[0];
        assert_eq!((s.character_id.as_str(), s.started_at, s.ended_at, s.map_id, s.active_secs, s.xp), (LIRAEN, 1_765_100_000, 1_765_101_800, 1429, 1_800, 4_200));
        let keys: Vec<(&str, u64, i64, Vec<(u32, u64)>)> = s.sources.iter().map(|x| (x.key.as_str(), x.count, x.coins, x.items.clone())).collect();
        assert_eq!(
            keys,
            vec![
                ("c990701", 35, 2_700, vec![(990_502, 20)]),
                ("f1429", 6, 0, vec![(765, 6)]),
                ("o990801", 12, 0, vec![(2447, 30)]),
                ("s990701", 10, 0, vec![(990_505, 12)]),
                ("x0", 1, 620, vec![(3371, 1)]),
            ],
            "solo and group added, skins apart, the container and the instance left out"
        );
        assert_eq!((s.kills, s.coins), (35, 3_320));
        let packed = &sessions[1];
        assert_eq!((packed.map_id, packed.ended_at, packed.kills), (1436, 1_765_201_000, 9));
        assert_eq!(packed.sources[0].items, vec![(990_502, 1), (990_506, 2)], "items packed as text");
        assert!(yield_sessions("YieldDB = { characters = { [\"bad guid!\"] = { sessions = { { startTime = 1, seconds = 600 } } } } }").unwrap().is_empty());
        assert!(yield_sessions("SomethingElse = {}").unwrap().is_empty());
    }

    /// The addon's sessions and the Yield addon's beside them: each kept
    /// once, Yield's file only read, a Yield session that overlaps one of
    /// the addon's left out of the pace.
    #[test]
    fn the_addons_and_yields_sessions_are_imported_once() {
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let dir = std::env::temp_dir().join(format!("capital-farm-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let own = dir.join("AzerothCapital.lua");
        let yield_file = dir.join(YIELD_FILE);
        std::fs::write(&own, include_str!("../../../fixtures/farm_sessions.lua")).unwrap();
        std::fs::write(&yield_file, include_str!("../../../fixtures/yield_sessions.lua")).unwrap();
        let before = std::fs::read(&yield_file).unwrap();
        let r = e.import_saved_variables_file(&own, NOW).unwrap();
        assert_eq!((r.farm_sessions, r.yield_sessions), (7, 2), "{r:?}");
        assert_eq!(std::fs::read(&yield_file).unwrap(), before, "Yield's file is never written");
        let again = e.import_saved_variables_file(&own, NOW).unwrap();
        assert_eq!((again.farm_sessions, again.yield_sessions), (0, 0), "nothing twice");
        let kept = e.db().farm_sessions(Some(LIRAEN), 0).unwrap();
        assert_eq!(kept.iter().filter(|(_, o)| o == "yield").count(), 2);
        assert_eq!(e.db().farm_totals(LIRAEN).unwrap().iter().find(|t| t.key == "c990701").map(|t| t.count), Some(62));
        // The farm index: the addon's seven and Yield's two.
        let m = e.active_market().unwrap();
        let f = e.farm_index(&m, Some(LIRAEN), NOW).unwrap();
        assert_eq!(f.session_count, 9);
        assert!(f.sessions.iter().any(|s| s.origin == "yield" && s.zone == "Elwynn Forest" && s.kills == 35 && s.gatherings == 22 && s.casts == 6));
        // One of the addon's own during Yield's first: Yield's is left out.
        let mut overlap = kept[0].0.clone();
        overlap.started_at = 1_765_100_500;
        overlap.ended_at = 1_765_101_000;
        e.db().upsert_farm_sessions(&[overlap], "addon").unwrap();
        let f = e.farm_index(&m, Some(LIRAEN), NOW).unwrap();
        assert_eq!(f.session_count, 9);
        assert_eq!(f.sessions.iter().filter(|s| s.origin == "yield").count(), 1);
        // A file that is no Lua: said, the rest imported.
        std::fs::write(&yield_file, "YieldDB = {").unwrap();
        let r = e.import_saved_variables_file(&own, NOW).unwrap();
        assert!(r.warnings.iter().any(|w| w.contains("Yield.lua")), "{:?}", r.warnings);
        std::fs::remove_dir_all(&dir).ok();
    }
}
