//! Ready-to-display views: market table, item detail, dashboard.

use std::collections::{HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::auctions::{PriceQuote, SourceKind};
use capital_core::character::Location;
use capital_core::crafting::{evaluate_with, CraftEvaluation};
use capital_core::forecast::{forecast, mean_reversion_half_life, Forecast, ForecastSpec};
use capital_core::item::ItemInfo;
use capital_core::market::MarketKey;
use capital_core::stats::{analyze, downsample, PricePoint, SeriesStats};
use capital_core::trading::FlipOpportunity;
use capital_core::{ItemId, Timestamp, DAY};
use capital_store::WatchEntry;

use crate::analysis::{book_for, makers_in, merged_recipes, Alert};
use crate::{Engine, Result};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum MarketSort {
    /// Units listed (default: what is actively traded).
    #[default]
    Quantity,
    /// Estimated units sold per day.
    Velocity,
    /// Market value × daily volume (gold turnover).
    Turnover,
    /// 24 h change, largest moves first.
    Change,
    Name,
    Price,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MarketRow {
    pub item_id: ItemId,
    pub name: String,
    pub quality: Option<u8>,
    pub icon: Option<String>,
    pub min_buyout: i64,
    pub market_value: i64,
    pub median: i64,
    pub quantity: u64,
    pub auctions: u32,
    pub sold_per_day: Option<f64>,
    pub change_24h: Option<f64>,
    /// Market value over the last 7 days, oldest first (≤ 28 points).
    pub sparkline: Vec<i64>,
    pub watched: bool,
    pub liquidity: capital_core::liquidity::Liquidity,
    /// Item class (`Trade Goods`, `Armor`, …), when the catalogue knows it.
    pub category: Option<String>,
}

/// Narrows the market table beyond the search text.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct MarketFilter {
    /// An item class as listed in `MarketTable::categories`; empty: all.
    pub category: String,
    /// Only items that sell at least once a day.
    pub liquid_only: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MarketTable {
    pub market: String,
    pub source: Option<SourceKind>,
    pub attribution: String,
    pub taken_at: Option<Timestamp>,
    pub total_items: u32,
    pub rows: Vec<MarketRow>,
    /// Every item class of the market, for the filter.
    #[serde(default)]
    pub categories: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct HistoryPoint {
    pub at: Timestamp,
    pub min_buyout: i64,
    pub market_value: i64,
    pub quantity: u64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct HoldingLine {
    pub character: String,
    pub location: Location,
    pub quantity: u64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ItemDetail {
    pub item: ItemInfo,
    pub market: String,
    pub quote: Option<PriceQuote>,
    pub liquidity: Option<capital_core::liquidity::Liquidity>,
    pub history: Vec<HistoryPoint>,
    pub stats_14d: Option<SeriesStats>,
    /// Next 24 hours from hourly data.
    pub forecast_24h: Option<Forecast>,
    /// Next 7 days from daily closes.
    pub forecast_7d: Option<Forecast>,
    /// Half-life of price deviations, hours (mean reversion).
    pub half_life_hours: Option<f64>,
    /// Recipes producing this item, evaluated in this market.
    pub crafted_by: Vec<CraftEvaluation>,
    /// Names of recipes that use it as a reagent.
    pub used_in: Vec<String>,
    pub holdings: Vec<HoldingLine>,
    pub watch: Option<WatchEntry>,
    /// Page of the item on the market data provider (attribution link).
    pub source_url: Option<String>,
    /// What its market value is expected to be in a day and in three
    /// (drawn toward the usual price both ways): "is it worth waiting?".
    #[serde(default)]
    pub expected_price_1d: Option<i64>,
    #[serde(default)]
    pub expected_price_3d: Option<i64>,
    /// For an item that can be disenchanted: disenchant it, sell it to a
    /// merchant or at auction (an estimate from the game's rules).
    #[serde(default)]
    pub disenchant: Option<DisenchantView>,
    /// When a hotfix moved its price level within the two weeks its figures
    /// look back at, in the app's language: "New price level since 17 Dec
    /// (game update: twice the herbs per node)". Its usual price, its figures and
    /// its forecasts count only the days since (`crate::hotfix`).
    #[serde(default)]
    pub price_level: Option<String>,
    /// Its sales a day over the last seven days of 24 hours measured at the
    /// house (its own scans or auctionhouse.tk.gg; days observed for half
    /// their hours or more): the median day and the range of the usual
    /// ones, as the website says them. `None` without measured days.
    #[serde(default)]
    pub sales_week: Option<capital_core::velocity::DailySales>,
    /// Its whole offer at the house was bought out and listed again far
    /// above its usual price lately ([`capital_core::anomaly`]): the new
    /// level, whether anyone was seen buying at it, in the app's language.
    #[serde(default)]
    pub market_reset: Option<crate::MarketResetView>,
    /// Its price against its usual one: how far, what the market shows
    /// beside it and how often such a price comes back ([`crate::why`]);
    /// `None` without a usual price and in a market reset, which says why.
    #[serde(default)]
    pub moved: Option<crate::why::MoveView>,
    /// The quest that asks players to bring it, and from which level
    /// ([`crate::quests`]).
    #[serde(default)]
    pub quest: Option<String>,
}

/// An item's three options and the best ([`capital_core::disenchant`]),
/// the Enchanting skill it needs and its results' names, in the order of
/// `value.yields`.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DisenchantView {
    pub value: capital_core::disenchant::DisenchantValue,
    pub skill: u32,
    pub names: Vec<String>,
    /// The player's own disenchants of its band: their average at today's
    /// prices and how many (`None` until the addon recorded one).
    #[serde(default)]
    pub observed: Option<(i64, u32)>,
    /// The value that counts, here, in the deals and in the craft's outlet:
    /// the estimate and the player's own together
    /// ([`capital_core::disenchant::expected_with_observed`]).
    #[serde(default)]
    pub counted: Option<i64>,
    /// The player's own contradict the rules
    /// ([`capital_core::disenchant::contradicted`]).
    #[serde(default)]
    pub rules_dropped: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CharacterSummary {
    pub id: String,
    pub name: String,
    pub level: u32,
    pub class: Option<String>,
    pub faction: String,
    pub market: Option<String>,
    pub money: i64,
    pub updated_at: Timestamp,
    pub professions: Vec<String>,
    /// Linked to a Battle.net character profile.
    pub linked: bool,
    /// Known only from Battle.net: gold, bags and auctions need the addon.
    pub profile_only: bool,
    pub known_recipes: u32,
    /// Last Battle.net profile refresh.
    pub profile_synced_at: Option<Timestamp>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Dashboard {
    pub market: String,
    pub source: Option<SourceKind>,
    pub attribution: String,
    pub snapshot_at: Option<Timestamp>,
    pub quote_count: u32,
    pub gold: i64,
    pub goods_market_value: i64,
    pub goods_liquidation_value: i64,
    /// Net auction/vendor cash flow recorded in the ledger (income −
    /// expenses) over 7 and 30 days.
    pub net_flow_7d: i64,
    pub net_flow_30d: i64,
    pub top_crafts: Vec<CraftEvaluation>,
    pub top_flips: Vec<FlipOpportunity>,
    pub alerts: Vec<Alert>,
    pub characters: Vec<CharacterSummary>,
    pub recipe_count: u32,
    pub history_days: f64,
}

/// An item found by its name, for a form to pick from as one types.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ItemPick {
    pub item_id: ItemId,
    /// In the app's language, where the store has it.
    pub name: String,
    pub quality: Option<u8>,
    pub icon: Option<String>,
    /// What was typed is its whole name.
    pub exact: bool,
}

impl Engine {
    /// The items whose name holds `query`, in the app's language or in
    /// English (a number is an id): the whole name first, then those that
    /// begin with it, the shortest first. Every item known, also one that
    /// nobody sells today.
    pub fn find_items(&self, query: &str, limit: usize) -> Result<Vec<ItemPick>> {
        let q = fold(query.trim());
        if q.is_empty() {
            return Ok(Vec::new());
        }
        let settings = self.settings()?;
        let db = self.db();
        let local: HashMap<ItemId, String> = db.item_names(&settings.language)?;
        let rank = |name: &str| {
            let name = fold(name);
            (name != q, !name.starts_with(&q), name.len())
        };
        let mut found: HashMap<ItemId, (bool, bool, usize)> = HashMap::new();
        let names = db.search_items(query, 200)?.into_iter().map(|i| (i.id, i.name)).chain(local.iter().filter(|(_, n)| fold(n).contains(&q)).map(|(id, n)| (*id, n.clone())));
        for (id, name) in names {
            let r = if q == id.to_string() { (false, false, 0) } else { rank(&name) };
            found.entry(id).and_modify(|best| *best = r.min(*best)).or_insert(r);
        }
        let mut found: Vec<_> = found.into_iter().map(|(id, r)| (r, id)).collect();
        found.sort_unstable();
        let mut out = Vec::new();
        for ((other, _, _), id) in found.into_iter().take(limit) {
            let Some(i) = db.item(id)? else { continue };
            out.push(ItemPick { item_id: id, name: local.get(&id).cloned().unwrap_or(i.name), quality: i.quality.map(|q| q.index()), icon: i.icon, exact: !other });
        }
        Ok(out)
    }

    /// The market table, filtered by `query` (name or id) and sorted.
    pub fn market_table(&self, market: &MarketKey, query: &str, sort: MarketSort, limit: u32, now: Timestamp) -> Result<MarketTable> {
        self.market_table_filtered(market, query, &MarketFilter::default(), sort, limit, now)
    }

    pub fn market_table_filtered(&self, market: &MarketKey, query: &str, filter: &MarketFilter, sort: MarketSort, limit: u32, now: Timestamp) -> Result<MarketTable> {
        let settings = self.settings()?;
        let db = self.db();
        let watched: HashSet<ItemId> = db.watchlist()?.into_iter().filter(|w| w.market == market.id()).map(|w| w.item_id).collect();
        let Some((snapshot, book)) = book_for(&db, &settings, market)? else {
            return Ok(MarketTable { market: market.id(), source: None, attribution: String::new(), taken_at: None, total_items: 0, rows: vec![], categories: vec![] });
        };
        let q = fold(query.trim());
        let id_query: Option<ItemId> = q.parse().ok();
        // The items' names in the app's language, where the store has them
        // (`Engine::refresh_item_names`; none in English): shown instead of
        // the English one, and searched beside it, whatever the language.
        let local: HashMap<ItemId, String> = db.item_names(&settings.language)?;
        let name_of = |id: ItemId| local.get(&id).cloned().unwrap_or_else(|| book.name(id));
        let class_of = |id: ItemId| book.item(id).and_then(|i| i.class_name.clone());
        let mut categories: Vec<String> = book.quotes().filter_map(|quote| class_of(quote.item_id)).collect();
        categories.sort();
        categories.dedup();
        let category = filter.category.trim();
        let mut rows: Vec<MarketRow> = book
            .quotes()
            .filter(|quote| {
                q.is_empty()
                    || id_query == Some(quote.item_id)
                    || fold(&book.name(quote.item_id)).contains(&q)
                    || local.get(&quote.item_id).is_some_and(|n| fold(n).contains(&q))
            })
            .filter(|quote| category.is_empty() || class_of(quote.item_id).is_some_and(|c| c.eq_ignore_ascii_case(category)))
            .filter(|quote| !filter.liquid_only || quote.sold_per_day.is_some_and(|s| s >= 1.0))
            .map(|quote| {
                let info = book.item(quote.item_id);
                MarketRow {
                    item_id: quote.item_id,
                    name: name_of(quote.item_id),
                    quality: info.and_then(|i| i.quality).map(|q| q.index()),
                    icon: info.and_then(|i| i.icon.clone()),
                    min_buyout: quote.min_buyout,
                    market_value: quote.market_value,
                    median: quote.median,
                    quantity: quote.quantity,
                    auctions: quote.auctions,
                    sold_per_day: quote.sold_per_day,
                    change_24h: quote.change_24h,
                    sparkline: Vec::new(),
                    watched: watched.contains(&quote.item_id),
                    liquidity: capital_core::liquidity::liquidity(quote),
                    category: info.and_then(|i| i.class_name.clone()),
                }
            })
            .collect();
        let total_items = rows.len() as u32;
        let turnover = |r: &MarketRow| r.market_value as f64 * r.sold_per_day.unwrap_or(0.0);
        match sort {
            MarketSort::Quantity => rows.sort_by_key(|r| std::cmp::Reverse(r.quantity)),
            MarketSort::Velocity => rows.sort_by(|a, b| b.sold_per_day.unwrap_or(-1.0).total_cmp(&a.sold_per_day.unwrap_or(-1.0))),
            MarketSort::Turnover => rows.sort_by(|a, b| turnover(b).total_cmp(&turnover(a))),
            MarketSort::Change => rows.sort_by(|a, b| b.change_24h.unwrap_or(0.0).abs().total_cmp(&a.change_24h.unwrap_or(0.0).abs())),
            MarketSort::Name => rows.sort_by_key(|a| a.name.to_lowercase()),
            MarketSort::Price => rows.sort_by_key(|r| std::cmp::Reverse(r.market_value)),
        }
        // Watched items first.
        rows.sort_by_key(|r| !r.watched);
        rows.truncate(limit.clamp(1, 5_000) as usize);
        for r in rows.iter_mut().take(300) {
            let pts: Vec<PricePoint> = db
                .history(market, r.item_id, now - 7 * DAY)?
                .iter()
                .map(|h| PricePoint { at: h.at, price: h.market_value })
                .collect();
            if r.change_24h.is_none() {
                // Derive the 24 h change from local history when the source
                // does not provide it.
                if let (Some(base), Some(last)) = (pts.iter().rev().find(|p| p.at <= now - DAY), pts.last()) {
                    if base.price > 0 && last.at > now - DAY {
                        r.change_24h = Some((last.price as f64 / base.price as f64 - 1.0) * 100.0);
                    }
                }
            }
            r.sparkline = downsample(&pts, 28).into_iter().map(|p| p.price).collect();
        }
        Ok(MarketTable {
            market: market.id(),
            source: Some(snapshot.source.clone()),
            attribution: snapshot.source.attribution().to_string(),
            taken_at: Some(snapshot.taken_at),
            total_items,
            rows,
            categories,
        })
    }

    /// Everything about one item in one market, with forecasts.
    pub fn item_detail(&self, market: &MarketKey, item_id: ItemId, now: Timestamp) -> Result<ItemDetail> {
        let settings = self.settings()?;
        let db = self.db();
        let item = db.item(item_id)?.unwrap_or_else(|| ItemInfo::named(item_id, format!("Item #{item_id}")));
        let rows = db.history(market, item_id, now - 30 * DAY)?;
        let history: Vec<HistoryPoint> = rows
            .iter()
            .map(|h| HistoryPoint { at: h.at, min_buyout: h.min_buyout, market_value: h.market_value, quantity: h.quantity })
            .collect();
        // The chart shows every day; the figures and the forecasts count
        // only the days of the item's price level, when a hotfix moved it.
        let regimes = capital_core::hotfix::Regimes::resolve(crate::hotfix::calendar(), Some(market.region.as_str()), std::iter::once(&item));
        let all: Vec<PricePoint> = rows.iter().map(|h| PricePoint { at: h.at, price: h.market_value }).collect();
        let mv = crate::hotfix::since_level(&regimes, item_id, now, &all);
        let price_level = regimes
            .recent(item_id, now, 14 * DAY)
            .map(|c| hotfix_note(&settings, c));
        let book = book_for(&db, &settings, market)?;
        let quote = book.as_ref().and_then(|(_, b)| b.quote(item_id).cloned());
        let recipes = merged_recipes(&db)?;
        let characters = db.characters()?;
        let known: std::collections::HashSet<u32> = characters.iter().flat_map(|c| c.known_recipes.iter().copied()).collect();
        let makers = makers_in(&recipes, &settings, &characters, None, market);
        let crafted_by = match &book {
            Some((_, b)) => recipes
                .iter()
                .filter(|r| r.product_id == item_id)
                .filter_map(|r| evaluate_with(b, r, r.is_known_by(&known), &settings.crafting, Some(&makers), None))
                .collect(),
            None => Vec::new(),
        };
        let mut used_in: Vec<String> = recipes
            .iter()
            .filter(|r| r.reagents.iter().any(|g| g.item_id == item_id))
            .map(|r| r.name.clone())
            .collect();
        used_in.sort();
        used_in.dedup();
        let holdings = characters
            .iter()
            .flat_map(|c| {
                c.holdings
                    .iter()
                    .filter(|h| h.item_id == item_id)
                    .map(|h| HoldingLine { character: c.name.clone(), location: h.location, quantity: h.quantity })
            })
            .collect();
        let watch = db.watchlist()?.into_iter().find(|w| w.market == market.id() && w.item_id == item_id);
        let source_url = match book.as_ref().map(|(s, _)| s.source.clone()) {
            Some(SourceKind::Umbral) | None => Some(capital_sources::umbral::item_url(item_id)),
            _ => None,
        };
        let expected = |days: f64| book.as_ref().and_then(|(_, b)| b.expected_price(item_id, days));
        let (expected_price_1d, expected_price_3d) = (expected(1.0), expected(3.0));
        // Gear: disenchanted at the house's prices of its results.
        let observed = db.disenchant_bands()?;
        let disenchant = book.as_ref().and_then(|(_, b)| {
            let c = capital_core::disenchant::counted_in(b, &item, &observed)?;
            let names = c.value.yields.iter().map(|y| b.name(y.item_id)).collect();
            // The player's own, whatever their number (the page says it).
            let (quality, gear, level) = capital_core::disenchant::gear_of(&item)?;
            let own = capital_core::disenchant::band(quality, gear, level)
                .and_then(|k| observed.get(&k))
                .and_then(|band| Some((capital_core::disenchant::observed_value(band, |id| capital_core::disenchant::unit_here(b, id))?, band.n)));
            Some(DisenchantView { value: c.value, skill: c.skill, names, observed: own, counted: c.expected, rules_dropped: c.dropped })
        });
        let sales_week = item_sales_week(&db, market, item_id, now)?;
        let moved = match &book {
            Some((s, b)) => crate::why::move_of(&db, market, b, s.taken_at, item_id)?.map(|m| crate::why::view(&settings, b, &m, item_id, &crate::why::kinds(b))),
            None => None,
        };
        // The house's check of the pull back toward the week, for the group
        // of its items by copper traded a day this one is in: where the pull
        // was significantly worse than the price staying on the last days
        // (or that choice is kept for lack of evidence), the price stays.
        drop(db);
        let held = match self.pull_gate(market)? {
            Some(gate) if gate.groups.iter().any(|g| g.stays) => book.as_ref().is_some_and(|(s, _)| {
                let busy = capital_core::backtest::busy_groups(s.quotes.iter().filter(|q| q.is_base()).map(|q| (q.item_id, q.sold_per_day.unwrap_or(0.0) * q.market_value as f64)));
                gate.stays(busy.get(&item_id).copied().unwrap_or("rest"))
            }),
            _ => false,
        };
        // The spread drawn toward its category's ([`capital_core::pool`]),
        // as the house's last measure has it.
        let prior = self.spread_prior(market, &item)?;
        let forecast_7d = forecast(&mv, ForecastSpec::DAILY).map(|f| match &prior {
            Some(p) => f.pooled(p),
            None => f,
        });
        let forecast_7d = forecast_7d.map(|f| if held { f.held() } else { f });
        let market_reset = self.market_reset(&settings, market, &item)?;
        Ok(ItemDetail {
            item,
            market: market.id(),
            expected_price_1d,
            expected_price_3d,
            liquidity: quote.as_ref().map(capital_core::liquidity::liquidity),
            quote,
            history,
            stats_14d: analyze(&mv, 14 * DAY),
            forecast_24h: forecast(&mv, ForecastSpec::HOURLY),
            forecast_7d,
            half_life_hours: mean_reversion_half_life(&mv, ForecastSpec::HOURLY),
            crafted_by,
            used_in,
            holdings,
            watch,
            source_url,
            disenchant,
            price_level,
            sales_week,
            moved: moved.filter(|_| market_reset.is_none()),
            market_reset,
            quest: crate::quests::words(&settings, item_id, market.house),
        })
    }

    pub fn character_summaries(&self) -> Result<Vec<CharacterSummary>> {
        let settings = self.settings()?;
        Ok(self
            .db()
            .characters()?
            .into_iter()
            .map(|c| CharacterSummary {
                linked: c.battlenet_id.is_some(),
                profile_only: c.profile_only(),
                known_recipes: c.known_recipe_set().len() as u32,
                profile_synced_at: c.observed.get("battlenet").copied(),
                market: c.home_market().map(|m| m.id()),
                // In the app's language: Battle.net names them in English,
                // the addon as the game's client does.
                professions: c.professions.iter().map(|p| format!("{} {}/{}", crate::leveling::profession_in_words(&settings, &p.name), p.rank, p.max_rank)).collect(),
                id: c.id,
                name: c.name,
                level: c.level,
                class: c.class,
                faction: c.faction,
                money: c.money,
                updated_at: c.updated_at,
            })
            .collect())
    }

    /// The home screen.
    pub fn dashboard(&self, market: &MarketKey, now: Timestamp) -> Result<Dashboard> {
        let portfolio = self.portfolio(now)?;
        let crafting = self.crafting(market, None)?;
        let trading = self.trading(market, None, now)?;
        let alerts = self.alerts(market, now)?;
        let pnl7 = self.profit_and_loss(now - 7 * DAY, now)?;
        let pnl30 = self.profit_and_loss(now - 30 * DAY, now)?;
        let characters = self.character_summaries()?;
        let db = self.db();
        let info = db.latest_snapshot_info(market)?;
        let span = db.history_span(market)?;
        let recipe_count = db.recipe_count()? as u32;
        drop(db);
        Ok(Dashboard {
            market: market.id(),
            source: info.as_ref().map(|i| i.source.clone()),
            attribution: info.as_ref().map(|i| i.source.attribution().to_string()).unwrap_or_default(),
            snapshot_at: info.as_ref().map(|i| i.taken_at),
            quote_count: info.as_ref().map(|i| i.quote_count as u32).unwrap_or(0),
            gold: portfolio.gold,
            goods_market_value: portfolio.goods_market_value,
            goods_liquidation_value: portfolio.goods_liquidation_value,
            // Cash flow, not FIFO "realised" profit: crafted goods sold
            // have no recorded purchase, so per-item FIFO would overstate.
            net_flow_7d: pnl7.net_cash_flow,
            net_flow_30d: pnl30.net_cash_flow,
            top_crafts: {
                let no_characters = characters.is_empty();
                // A day of it as Professions counts it: no more crafts a day
                // than the plan makes (Engine::recipe_ranking).
                let most = i64::from(self.settings()?.planner_max_crafts.max(1));
                let mut top: Vec<_> = crafting.evaluations.into_iter().filter(|e| e.complete && e.profit > 0 && (e.known || no_characters)).collect();
                for e in &mut top {
                    e.daily_potential = e.daily_potential.map(|d| d.min(e.profit.saturating_mul(most)));
                }
                top.sort_by_key(|e| std::cmp::Reverse((e.daily_potential.unwrap_or(i64::MIN), e.profit)));
                top.truncate(5);
                top
            },
            top_flips: trading.flips.into_iter().take(5).collect(),
            alerts,
            characters,
            recipe_count,
            history_days: span.map(|(a, b, _)| (b - a) as f64 / DAY as f64).unwrap_or(0.0),
        })
    }
}

/// An item's sales a day over the last seven days of 24 hours measured at
/// the house ([`capital_core::velocity::daily_sales`]: the median day, the
/// range of the usual ones); each day's share is its hours observed (a
/// window of 24 hours holds every hour of the day once, so the hours'
/// rhythm weighs a whole one as 1). The auctions sold are not kept by the
/// app: 0.
/// A name or a query as the search compares them: lower case, the accents
/// of Italian, German, French and Spanish off («Étoffe» matches «etoffe»,
/// «Königsblut» «konigsblut»), `ß` as `ss`, `œ` and `æ` as two letters.
pub(crate) fn fold(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars().flat_map(char::to_lowercase) {
        match c {
            'à' | 'á' | 'â' | 'ã' | 'ä' | 'å' => out.push('a'),
            'ç' => out.push('c'),
            'è' | 'é' | 'ê' | 'ë' => out.push('e'),
            'ì' | 'í' | 'î' | 'ï' => out.push('i'),
            'ñ' => out.push('n'),
            'ò' | 'ó' | 'ô' | 'õ' | 'ö' => out.push('o'),
            'ù' | 'ú' | 'û' | 'ü' => out.push('u'),
            'ý' | 'ÿ' => out.push('y'),
            'ß' => out.push_str("ss"),
            'œ' => out.push_str("oe"),
            'æ' => out.push_str("ae"),
            c => out.push(c),
        }
    }
    out
}

fn item_sales_week(db: &capital_store::Store, market: &MarketKey, item_id: u32, now: Timestamp) -> Result<Option<capital_core::velocity::DailySales>> {
    let since = now - 7 * DAY;
    let scanned = db.scanned_by_day(market, since)?;
    if scanned.is_empty() {
        return Ok(None);
    }
    let units = db.item_sales_by_day(market, item_id, since)?;
    let days: Vec<(f64, u64, u32)> = scanned.iter().map(|(d, secs)| (*secs as f64 / DAY as f64, units.get(d).copied().unwrap_or(0), 0)).collect();
    // Observed first: a week inferred from the house's own scans, not
    // observed by auctionhouse.tk.gg, has the wider range of the check
    // between the two.
    let inferred = db.sales_source(market, since)?.is_some_and(|(source, _)| source != capital_store::TK_SOURCE);
    Ok(capital_core::velocity::daily_sales(&days).map(|d| if inferred { capital_core::velocity::widen_inferred(d) } else { d }))
}

/// What the player reads beside the item's usual price: "New price level
/// since 17 Dec (game update: twice the herbs per node)". Italian is the core's
/// own sentence (`dall'8`: the article elides); another language reads the
/// note's English unless its catalogue has it.
fn hotfix_note(settings: &crate::Settings, c: &capital_core::hotfix::Change) -> String {
    let lang = settings.language.as_str();
    let (m, d) = crate::reset_stock::month_day(c.day);
    let date = crate::i18n::text_with(lang, "{day} {month}", "{day} {month}", &[("day", &d), ("month", &crate::reset_stock::month_short(m, lang))]);
    crate::i18n::trf(
        settings,
        &capital_core::hotfix::note_text("it", c),
        "New price level since {date} (game update: {note})",
        &[("date", &date), ("note", &crate::analysis::tr(settings, &c.note.it, &c.note.en))],
    )
}
