//! The player's own auctions: queue position, undercuts, chance of
//! selling before expiry.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use capital_core::character::Location;
use capital_core::liquidity::{liquidity, queue_status, Liquidity, OwnAuction, QueueState, QueueStatus};
use capital_core::market::{House, MarketKey};
use capital_core::auctions::PriceQuote;
use capital_core::money::{format_money, Copper};
use capital_core::pricing::PriceBook;
use capital_core::{ItemId, Timestamp};

use crate::addon_data::Notice;
use crate::analysis::{book_for, tr, Alert, AlertKind};
use crate::{Engine, Result};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct OwnAuctionView {
    pub character: String,
    pub market: String,
    pub item_id: ItemId,
    pub name: String,
    pub icon: Option<String>,
    /// Whether prices of the auction's house are on this computer (else the
    /// state is unknown until that market is refreshed).
    pub priced: bool,
    pub quantity: u64,
    pub unit_price: i64,
    pub hours_left: Option<f64>,
    pub status: QueueStatus,
    pub liquidity: Option<Liquidity>,
    /// The item's market value in that house, when priced.
    #[serde(default)]
    pub market_value: Option<i64>,
}

/// Listings worth less than this in all are not worth an alert: reposting
/// costs a deposit and a trip for a few coppers.
const ALERT_MIN_VALUE: i64 = 2_000;

/// Whether an undercut auction is worth cancelling and reposting: worth
/// something, and the repost not below three quarters of the market value
/// (the addon's floor).
fn worth_reposting(a: &OwnAuctionView) -> bool {
    if a.unit_price.saturating_mul(a.quantity as i64) < ALERT_MIN_VALUE {
        return false;
    }
    match (a.status.suggested_price, a.market_value) {
        (Some(repost), Some(mv)) if mv > 0 => repost as f64 >= mv as f64 * 0.75,
        _ => true,
    }
}

/// `q` without the units of `others` (our other listings of the item). With
/// the order book's depth they are taken out level by level; without it, a
/// cheapest price that is one of ours is no competitor, so the market's
/// minimum becomes our own price.
fn without_own(q: &PriceQuote, others: &[(Copper, u64)], ours: Copper) -> PriceQuote {
    let mut q = q.clone();
    if others.is_empty() {
        return q;
    }
    if q.depth.is_empty() {
        if others.iter().any(|(p, _)| *p == q.min_buyout) && q.min_buyout < ours {
            q.min_buyout = ours;
        }
        return q;
    }
    for (price, n) in others {
        if let Some(level) = q.depth.iter_mut().find(|l| l.price == *price) {
            level.quantity = level.quantity.saturating_sub(*n);
        }
    }
    q.depth.retain(|l| l.quantity > 0);
    if let Some(first) = q.depth.iter().map(|l| l.price).min() {
        q.min_buyout = first;
    }
    q
}

impl Engine {
    /// Every own auction still running, compared with the latest snapshot
    /// of the house it was listed in.
    pub fn own_auctions(&self, now: Timestamp) -> Result<Vec<OwnAuctionView>> {
        let settings = self.settings()?;
        let db = self.db();
        let characters = db.characters()?;
        let mut books: HashMap<String, Option<PriceBook>> = HashMap::new();
        let mut out = Vec::new();
        // Every own listing (all characters), per house and item: one of
        // them cheaper than another is no competitor.
        let mut own: HashMap<(String, ItemId), Vec<(Copper, u64)>> = HashMap::new();
        for c in &characters {
            let Some(home) = c.home_market() else { continue };
            for h in c.holdings.iter().filter(|h| h.location == Location::Auctions && h.variant.is_empty()) {
                let (Some(price), false) = (h.listed_unit_price, h.expires_at.map(|e| e <= now).unwrap_or(false)) else { continue };
                let market: MarketKey = if h.listed_house.as_deref() == Some("neutral") { home.with_house(House::Neutral) } else { home.clone() };
                own.entry((market.id(), h.item_id)).or_default().push((price, h.quantity));
            }
        }
        for c in &characters {
            let Some(home) = c.home_market() else { continue };
            for h in c.holdings.iter().filter(|h| h.location == Location::Auctions && h.variant.is_empty()) {
                let Some(unit_price) = h.listed_unit_price else { continue };
                if h.expires_at.map(|e| e <= now).unwrap_or(false) {
                    continue; // expired since the capture
                }
                let market: MarketKey = if h.listed_house.as_deref() == Some("neutral") { home.with_house(House::Neutral) } else { home.clone() };
                let key = market.id();
                if !books.contains_key(&key) {
                    let book = book_for(&db, &settings, &market)?.map(|(_, b)| b);
                    books.insert(key.clone(), book);
                }
                let book = books.get(&key).and_then(|b| b.as_ref());
                let hours_left = h.expires_at.map(|e| (e - now).max(0) as f64 / 3_600.0);
                let auction = OwnAuction { item_id: h.item_id, quantity: h.quantity, unit_price, hours_left };
                // The market as the competition sees it: without our other
                // listings of the item (this one stays, so ties still count).
                let quote = book.and_then(|b| b.quote(h.item_id)).map(|q| {
                    let mut others = own.get(&(key.clone(), h.item_id)).cloned().unwrap_or_default();
                    if let Some(i) = others.iter().position(|(p, n)| *p == unit_price && *n == h.quantity) {
                        others.remove(i);
                    }
                    without_own(q, &others, unit_price)
                });
                let quote = quote.as_ref();
                // The name and icon from the catalogue, even without prices.
                let info = db.item(h.item_id)?;
                out.push(OwnAuctionView {
                    character: c.name.clone(),
                    market: key,
                    item_id: h.item_id,
                    name: book
                        .map(|b| b.name(h.item_id))
                        .filter(|n| !n.starts_with("Item #"))
                        .or_else(|| info.as_ref().map(|i| i.name.clone()))
                        .unwrap_or_else(|| format!("Item #{}", h.item_id)),
                    icon: info.as_ref().and_then(|i| i.icon.clone()),
                    priced: book.is_some(),
                    quantity: h.quantity,
                    unit_price,
                    hours_left,
                    status: queue_status(&auction, quote),
                    liquidity: quote.map(liquidity),
                    market_value: quote.map(|q| q.market_value).filter(|v| *v > 0),
                });
            }
        }
        // Most urgent first: undercut, then lowest chance of selling.
        out.sort_by(|a, b| {
            let rank = |v: &OwnAuctionView| match v.status.state {
                QueueState::Undercut => 0,
                QueueState::Tied => 1,
                QueueState::Unknown => 2,
                QueueState::Leading => 3,
            };
            rank(a).cmp(&rank(b)).then(a.status.sell_probability.unwrap_or(1.0).total_cmp(&b.status.sell_probability.unwrap_or(1.0)))
        });
        Ok(out)
    }

    /// Undercut alerts for the auctions listed in `market`.
    pub(crate) fn undercut_alerts(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<Alert>> {
        let settings = self.settings()?;
        Ok(self
            .own_auctions(now)?
            .into_iter()
            .filter(|a| a.market == market.id() && a.status.state == QueueState::Undercut && worth_reposting(a))
            .map(|a| {
                // Only what is known: without the order book the units ahead
                // and the chance to sell are left out, not shown as "?".
                let mut facts_it = Vec::new();
                let mut facts_en = Vec::new();
                if let Some(u) = a.status.units_ahead {
                    facts_it.push(format!("{u} unità più economiche davanti"));
                    facts_en.push(format!("{u} cheaper units ahead"));
                }
                if let Some(p) = a.status.sell_probability {
                    facts_it.push(format!("probabilità di vendita {:.0}%", p * 100.0));
                    facts_en.push(format!("chance to sell {:.0}%", p * 100.0));
                }
                let repost = a.status.suggested_price.map(format_money).unwrap_or_default();
                let (head_it, head_en) = (format!("{} a {}", a.character, format_money(a.unit_price)), format!("{} at {}", a.character, format_money(a.unit_price)));
                let join = |head: String, facts: &[String], tail: String| if facts.is_empty() { format!("{head}. {tail}") } else { format!("{head}: {}. {tail}", facts.join(", ")) };
                Alert {
                    kind: AlertKind::Undercut,
                    item_id: Some(a.item_id),
                    title: tr(&settings, &format!("Asta superata: {}", a.name), &format!("Auction undercut: {}", a.name)),
                    detail: tr(
                        &settings,
                        &join(head_it, &facts_it, format!("Ripubblica a {repost}.")),
                        &join(head_en, &facts_en, format!("Repost at {repost}.")),
                    ),
                    price: Some(a.unit_price),
                    reference: a.status.market_min,
                    severity: 2,
                }
            })
            .collect())
    }

    /// The same, as messages the addon shows at login.
    pub(crate) fn undercut_notices(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<Notice>> {
        Ok(self
            .undercut_alerts(market, now)?
            .into_iter()
            .map(|a| Notice { kind: "undercut".into(), item_id: a.item_id, text: format!("{} — {}", a.title, a.detail) })
            .collect())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::character::Holding;
    use capital_sources::http::MockClient;

    use super::*;

    #[test]
    fn demo_auction_is_evaluated_and_undercut_detected() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let views = e.own_auctions(now).unwrap();
        assert_eq!(views.len(), 1);
        assert_ne!(views[0].status.state, QueueState::Unknown);

        // List the same item far above the market: it must be undercut.
        let mut c = e.characters().unwrap().remove(0);
        c.holdings.push(Holding {
            item_id: 900_004,
            variant: String::new(),
            quantity: 3,
            location: Location::Auctions,
            bound: false,
            listed_unit_price: Some(1_000_000),
            expires_at: Some(now + 3_600),
            listed_house: None,
        });
        c.holdings.push(Holding {
            item_id: 900_005,
            variant: String::new(),
            quantity: 1,
            location: Location::Auctions,
            bound: false,
            listed_unit_price: Some(1),
            expires_at: Some(now - 10),
            listed_house: None,
        });
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();
        let views = e.own_auctions(now).unwrap();
        assert_eq!(views.len(), 2, "expired auction skipped");
        assert_eq!(views[0].status.state, QueueState::Undercut, "undercut first");
        assert!(views[0].status.sell_probability.unwrap() < 0.01);
        let alerts = e.alerts(&market, now).unwrap();
        assert!(alerts.iter().any(|a| a.kind == AlertKind::Undercut && a.item_id == Some(900_004)));
        let notices = e.undercut_notices(&market, now).unwrap();
        assert!(!notices.is_empty() && notices[0].text.contains("Repost"));
    }
}

#[cfg(test)]
mod own_tests {
    use super::*;
    use capital_core::auctions::PriceLevel;

    fn quote(min: Copper, depth: Vec<PriceLevel>) -> PriceQuote {
        PriceQuote { item_id: 1, variant: String::new(), min_buyout: min, market_value: 100, median: 100, quantity: 30, auctions: 3, sold_per_day: Some(10.0), change_24h: None, depth }
    }

    #[test]
    fn our_own_cheaper_listing_is_no_competitor() {
        // Ours at 80 (5 units) and at 90 (5 units); someone else at 95.
        let q = quote(80, vec![PriceLevel { price: 80, quantity: 5 }, PriceLevel { price: 90, quantity: 5 }, PriceLevel { price: 95, quantity: 20 }]);
        let seen = without_own(&q, &[(80, 5)], 90);
        assert_eq!(seen.min_buyout, 90, "the 90 listing is leading the others");
        let status = queue_status(&OwnAuction { item_id: 1, quantity: 5, unit_price: 90, hours_left: Some(10.0) }, Some(&seen));
        assert_ne!(status.state, QueueState::Undercut, "{status:?}");
        assert!(status.suggested_price.is_none(), "no repost at 89 against ourselves");
        // Without depth: the cheapest price is one of ours.
        let seen = without_own(&quote(80, vec![]), &[(80, 5)], 90);
        assert_eq!(seen.min_buyout, 90);
        // Someone else really cheaper still undercuts.
        let q = quote(70, vec![PriceLevel { price: 70, quantity: 2 }, PriceLevel { price: 80, quantity: 5 }, PriceLevel { price: 90, quantity: 5 }]);
        assert_eq!(without_own(&q, &[(80, 5)], 90).min_buyout, 70);
    }
}
