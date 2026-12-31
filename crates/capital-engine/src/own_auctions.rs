//! The player's own auctions: queue position, undercuts, chance of
//! selling before expiry.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use capital_core::character::{Character, Location};
use capital_core::fees::FeeSchedule;
use capital_core::liquidity::{liquidity, queue_status, Liquidity, OwnAuction, QueueState, QueueStatus};
use capital_core::market::{House, MarketKey};
use capital_core::auctions::PriceQuote;
use capital_core::money::Copper;
use capital_core::pricing::PriceBook;
use capital_core::{ItemId, Timestamp};

use crate::addon_data::Notice;
use crate::analysis::{book_for, tr, Alert, AlertKind};
use crate::{Engine, Result};
use capital_core::record::{Outcome, OwnAuctionRecord};
use crate::settings::Settings;
use crate::i18n::trf;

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
    /// Units that are probably sold: the prices are newer than the game's
    /// last look at this auction, it had not expired, and its units are no
    /// longer on sale at its price. An estimate until the invoice arrives.
    #[serde(default)]
    pub sold_units: Option<u64>,
    /// What those units bring after the house's cut.
    #[serde(default)]
    pub sold_net: Option<i64>,
    /// The sale is a fact the addon recorded (the house's list of the
    /// player's auctions, an invoice, the game's message), not an estimate.
    #[serde(default)]
    pub sold_known: bool,
    /// Its letter was read: the gold is taken, or counted at the mailbox
    /// ([`Character::waiting`]), and what it did not sell is still on sale.
    #[serde(default)]
    pub letter_read: bool,
    /// Its gold is still to collect, as far as the mailbox was seen.
    #[serde(default)]
    pub to_collect: bool,
    /// When the hourly scans of the house saw it go with time left after
    /// the game's last look (probably sold): the last scan it was there,
    /// the first it was missing from, and how it was found in them (`id`
    /// or `price`). The scans replace the guess from the prices.
    #[serde(default)]
    pub gone_after: Option<Timestamp>,
    #[serde(default)]
    pub gone_by: Option<Timestamp>,
    #[serde(default)]
    pub gone_match: Option<String>,
    /// What the item usually sells for, while someone sells it low
    /// ([`capital_core::dip`]): not a moment to go down with him.
    #[serde(default)]
    pub dip: Option<i64>,
    /// The units' break-even, while an undercut auction's market is under it
    /// and the item usually sells for more: posted again it would go there,
    /// not under the cheapest ([`capital_core::dip::hold`]).
    #[serde(default)]
    pub cost: Option<i64>,
    /// Why an undercut auction is better left as it is, in words ("someone
    /// is selling low, it usually sells at 12g: better wait"); `None` when
    /// posting it again at `status.suggested_price` pays.
    #[serde(default)]
    pub wait: Option<String>,
}

/// The prices must be this much newer than the game's look at the auctions
/// to say anything about what happened since: hourly price feeds can lag
/// an hour behind the auction house, and an auction posted a moment before
/// the game closed must not read as gone because the feed has not seen it.
const SOLD_MARGIN: Timestamp = 2 * 3_600;

/// How many of `ours` units listed at `price` are no longer on sale in `q`
/// (the item's quote now; `None` when nothing of it is on sale). With the
/// order book, what is missing at our price; without it, everything when
/// the cheapest listing is now dearer than ours, and unknown otherwise.
fn gone_at(q: Option<&PriceQuote>, price: Copper, ours: u64) -> Option<u64> {
    let Some(q) = q else { return Some(ours) };
    if q.quantity == 0 {
        return Some(ours);
    }
    if !q.depth.is_empty() {
        // A price beyond the levels kept (only the cheapest are) says nothing.
        let known: u64 = q.depth.iter().map(|l| l.quantity).sum();
        let deepest = q.depth.iter().map(|l| l.price).max().unwrap_or(0);
        if price > deepest && known < q.quantity {
            return None;
        }
        let left = q.depth.iter().filter(|l| l.price == price).map(|l| l.quantity).sum::<u64>();
        return Some(ours.saturating_sub(left));
    }
    (q.min_buyout > price).then_some(ours)
}

/// "3 ore", "un'ora", "2 giorni".
fn hours_words(settings: &Settings, h: f64) -> String {
    if h >= 48.0 {
        trf(settings, "{n} giorni", "{n} days", &[("n", &format!("{:.0}", h / 24.0))])
    } else if h.round() <= 1.0 {
        tr(settings, "un'ora", "an hour")
    } else {
        trf(settings, "{n} ore", "{n} hours", &[("n", &format!("{h:.0}"))])
    }
}

/// The auctions that expired one after the other, by character, house and
/// item ([`expired_tries`]).
pub(crate) type Tries = HashMap<(String, String, ItemId), u32>;

/// How many auctions of an item a character let run out one after the other
/// at a house lately, none sold since ([`capital_core::dip::tries`]): a
/// price held over a dump follows the market after two.
pub(crate) fn expired_tries(db: &capital_store::Store, now: Timestamp) -> Result<Tries> {
    // (When each expired, and the last sale.)
    type Ended = (Vec<(Timestamp, Timestamp)>, Option<Timestamp>);
    let mut by: HashMap<(String, String, ItemId), Ended> = HashMap::new();
    for r in db.own_auction_records(now - (capital_core::dip::HOLD_DAYS + 2) * capital_core::DAY)? {
        let over = r.posted_at + i64::from(r.duration) * 3_600;
        let e = by.entry((r.character_id, r.market, r.item_id)).or_default();
        if r.sold > 0 || r.outcome == Some(Outcome::Sold) {
            e.1 = e.1.max(Some(r.ended_at.unwrap_or(r.posted_at)));
        } else if r.outcome == Some(Outcome::Expired) {
            e.0.push((r.posted_at, over));
        }
    }
    Ok(by.into_iter().filter(|(_, (spans, _))| !spans.is_empty()).map(|(k, (spans, sold))| (k, capital_core::dip::tries(&spans, sold, now))).collect())
}

/// Listings worth less than this in all are not worth an alert: reposting
/// costs a deposit and a trip for a few coppers.
const ALERT_MIN_VALUE: i64 = 2_000;

/// Why an undercut auction is not worth cancelling and reposting: worth
/// too little in all, someone is selling low ([`capital_core::dip`]),
/// today's price is under what the units cost, or the repost would go below
/// three quarters of the market value (the addon's floor): the addon's
/// `Q.Hold`. `None`: worth reposting.
fn hold_reason(settings: &Settings, a: &OwnAuctionView) -> Option<String> {
    let money = |c: Copper| crate::i18n::money(&settings.language, c);
    let value = a.unit_price.saturating_mul(a.quantity as i64);
    if value < ALERT_MIN_VALUE {
        return Some(trf(settings, "vale {value} in tutto, ripubblicarla costa più di quanto rende", "it is worth {value} in all, reposting costs more than it brings", &[("value", &money(value))]));
    }
    if let Some(usual) = a.dip {
        return Some(trf(settings, "c'è chi svende, di solito si vende a {usual}: meglio aspettare", "someone is selling low, it usually sells at {usual}: better wait", &[("usual", &money(usual))]));
    }
    if let Some(even) = a.cost {
        return Some(trf(
            settings,
            "oggi si vende sotto il tuo costo, rimessa andrebbe a {even}, il tuo pareggio: meglio aspettare",
            "today's price is under your cost, posted again it would go at {even}, your break-even: better wait",
            &[("even", &money(even))],
        ));
    }
    match (a.status.suggested_price, a.market_value) {
        (Some(repost), Some(mv)) if mv > 0 && (repost as f64) < mv as f64 * 0.75 => Some(trf(
            settings,
            "chi è sotto vende a {below} contro un solito di {usual}: meglio aspettare che quei pezzi si vendano",
            "the cheaper ones ask {below} against a usual {usual}: better wait for them to sell",
            &[("below", &money(a.status.market_min.unwrap_or(repost))), ("usual", &money(mv))],
        )),
        _ => None,
    }
}

/// What the player's characters have on auction and has not run out, by
/// house and item: price a unit and units.
pub(crate) fn own_listings(characters: &[Character], now: Timestamp) -> HashMap<(String, ItemId), Vec<(Copper, u64)>> {
    let mut own: HashMap<(String, ItemId), Vec<(Copper, u64)>> = HashMap::new();
    for c in characters {
        let Some(home) = c.home_market() else { continue };
        for h in c.holdings.iter().filter(|h| h.location == Location::Auctions && h.variant.is_empty()) {
            let (Some(price), false) = (h.listed_unit_price, h.expires_at.map(|e| e <= now).unwrap_or(false)) else { continue };
            let market: MarketKey = if h.listed_house.as_deref() == Some("neutral") { home.with_house(House::Neutral) } else { home.clone() };
            own.entry((market.id(), h.item_id)).or_default().push((price, h.quantity));
        }
    }
    own
}

/// The auctions listed that the record says sold since the game last listed
/// them, by character and place among its holdings: the record, and the units
/// that went. A sale is one auction's, not every equal one's: its own by the
/// game's id; when either has none, the oldest at its price not given yet, of
/// the same units (of others when no auction listed has them). Several posted
/// at once are one record without an id: as many auctions as it sold units,
/// less those that had gone when the game listed them.
fn recorded_sales<'a>(characters: &'a [Character], recorded: &'a [OwnAuctionRecord], now: Timestamp) -> HashMap<(&'a str, usize), (&'a OwnAuctionRecord, u64)> {
    let mut out = HashMap::new();
    let mut given: HashMap<&str, u64> = HashMap::new();
    for c in characters {
        let (Some(home), Some(seen)) = (c.home_market(), c.observed_at(Location::Auctions.as_str())) else { continue };
        let listed = || c.holdings.iter().enumerate().filter(|(_, h)| h.location == Location::Auctions && h.variant.is_empty() && h.expires_at.map_or(true, |e| e > now));
        for (n, h) in listed() {
            let Some(price) = h.listed_unit_price else { continue };
            let market = if h.listed_house.as_deref() == Some("neutral") { home.with_house(House::Neutral).id() } else { home.id() };
            let sales = || recorded.iter().filter(|r| r.character_id == c.id && r.market == market && r.item_id == h.item_id && r.outcome == Some(Outcome::Sold) && r.ended_at.is_some_and(|e| e >= seen));
            let left: u64 = listed().filter(|(_, o)| o.item_id == h.item_id && o.listed_unit_price == Some(price) && o.listed_house == h.listed_house).map(|(_, o)| o.quantity).sum();
            let since = |r: &OwnAuctionRecord| r.sold.saturating_sub(r.quantity.saturating_sub(left));
            let own = sales().find(|r| r.auction_id.is_some() && r.auction_id == h.auction_id).or_else(|| {
                sales()
                    .filter(|r| (r.auction_id.is_none() || h.auction_id.is_none()) && r.unit_price == price)
                    .filter(|r| match given.get(r.id.as_str()) {
                        Some(n) => r.auction_id.is_none() && *n < since(r),
                        None => r.auction_id.is_some() || since(r) > 0,
                    })
                    .filter(|r| r.auction_id.is_none() || r.quantity == h.quantity || !listed().any(|(_, o)| o.item_id == h.item_id && o.listed_unit_price == Some(price) && o.quantity == r.quantity))
                    .min_by_key(|r| (r.quantity != h.quantity, r.posted_at))
            });
            let Some(r) = own else { continue };
            let before = given.entry(r.id.as_str()).or_default();
            // (Of a stack, the house may have listed less than was posted.)
            let units = if r.auction_id.is_none() { since(r).saturating_sub(*before).min(h.quantity) } else { h.quantity.saturating_sub(r.quantity.saturating_sub(r.sold)).min(r.sold) };
            *before += h.quantity;
            out.insert((c.id.as_str(), n), (r, units));
        }
    }
    out
}

/// Past this many times an item's value, one of the player's auctions
/// counts for nothing in what is on its way ([`Engine::coming_from_auctions`]).
const DEAR: f64 = 1.25;

impl Engine {
    /// What a character's auctions should still bring (copper, the house's
    /// cut taken), at either house of its realm: the units on sale, and the
    /// sales whose gold waits at the mailbox ([`Character::waiting`]). One
    /// on sale priced over [`DEAR`] times the item's value, or with no value
    /// known, counts for nothing (how often such a lot sells was never
    /// measured: capital-core ladder.rs `LOTS`). The addon counts the same
    /// (Auctions.lua `A.Coming`).
    pub(crate) fn coming_from_auctions(&self, c: &capital_core::character::Character, now: Timestamp) -> Result<Copper> {
        let Some(home) = c.home_market() else { return Ok(0) };
        let houses = [home.id(), home.with_house(House::Neutral).id()];
        let mut sum = c.waiting(now).gold;
        // (Told sold, its letter not read: counted there, and what may be
        // left of it is not sure.)
        for a in self.own_auctions(now)?.iter().filter(|a| a.character == c.name && houses.contains(&a.market) && (!a.sold_known || a.letter_read)) {
            if a.market_value.is_some_and(|v| a.unit_price as f64 <= v as f64 * DEAR) {
                let left = if a.sold_known { a.quantity.saturating_sub(a.sold_units.unwrap_or(0)) } else { a.quantity };
                let house = if a.market == houses[1] { House::Neutral } else { home.house };
                sum = sum.saturating_add(FeeSchedule::for_house(house).net_of_cut(a.unit_price.saturating_mul(left as i64)));
            }
        }
        Ok(sum)
    }

    /// Every own auction still running, compared with the latest snapshot
    /// of the house it was listed in.
    pub fn own_auctions(&self, now: Timestamp) -> Result<Vec<OwnAuctionView>> {
        let settings = self.settings()?;
        let db = self.db();
        let characters = db.characters()?;
        // Outcomes the addon recorded: a sale it saw is a fact, and replaces
        // the estimate from the prices.
        let recorded = db.own_auction_records(now - 3 * capital_core::DAY)?;
        let facts = recorded_sales(&characters, &recorded, now);
        let tries = expired_tries(&db, now)?;
        // What the hourly scans saw of the auctions not ended yet: surer
        // than the prices, short of the addon's own record.
        let scans: Vec<capital_store::OwnScan> = db.own_scans(None, now - 3 * capital_core::DAY)?.into_iter().filter(|r| r.outcome.is_none() && (r.trace.gone.is_some() || r.trace.seen.is_some())).collect();
        let mut used_scans: std::collections::HashSet<String> = std::collections::HashSet::new();
        let mut books: HashMap<String, Option<(Timestamp, std::sync::Arc<PriceBook>)>> = HashMap::new();
        // What the units held cost, from the ledger: read once, and only
        // when an undercut auction asks.
        let mut costs = None;
        let mut out = Vec::new();
        // Units already counted as sold per house, item and price: several
        // auctions at one price share what is missing there.
        let mut counted: HashMap<(String, ItemId, Copper), u64> = HashMap::new();
        // Every own listing (all characters), per house and item: one of
        // them cheaper than another is no competitor.
        let own = own_listings(&characters, now);
        for c in &characters {
            let Some(home) = c.home_market() else { continue };
            for (n, h) in c.holdings.iter().enumerate().filter(|(_, h)| h.location == Location::Auctions && h.variant.is_empty()) {
                let Some(unit_price) = h.listed_unit_price else { continue };
                let fact = facts.get(&(c.id.as_str(), n)).copied();
                if h.expires_at.map(|e| e <= now).unwrap_or(false) {
                    continue; // expired since the capture
                }
                let market: MarketKey = if h.listed_house.as_deref() == Some("neutral") { home.with_house(House::Neutral) } else { home.clone() };
                let key = market.id();
                if !books.contains_key(&key) {
                    let book = book_for(&db, &settings, &market)?.map(|(s, b)| (s.taken_at, b));
                    books.insert(key.clone(), book);
                }
                let priced_at = books.get(&key).and_then(|b| b.as_ref()).map(|(at, _)| *at);
                let book = books.get(&key).and_then(|b| b.as_ref()).map(|(_, b)| b);
                // Probably sold: prices newer than the game's look at these
                // auctions, taken while this one was still running, in which
                // its units are no longer on sale.
                let seen = c.observed_at(Location::Auctions.as_str());
                let after = priced_at.zip(seen).filter(|(at, seen)| *at > *seen + SOLD_MARGIN && h.expires_at.map(|e| e > *at).unwrap_or(true));
                let sold_units = match (after, book) {
                    (Some((at, _)), Some(b)) if fact.is_none() && b.quotes().next().is_some() => {
                        // (Not those whose sale is recorded: told, at the
                        // latest, by a letter that comes within the hour.)
                        let told: u64 = facts.values().filter(|(r, _)| r.market == key && r.item_id == h.item_id && r.unit_price == unit_price && r.ended_at.is_some_and(|e| e <= at + 3_600)).map(|(_, n)| n).sum();
                        let ours: u64 = own.get(&(key.clone(), h.item_id)).map(|v| v.iter().filter(|(p, _)| *p == unit_price).map(|(_, n)| *n).sum()).unwrap_or(h.quantity);
                        gone_at(b.quote(h.item_id), unit_price, ours).map(|gone| {
                            let used = counted.entry((key.clone(), h.item_id, unit_price)).or_insert(0);
                            let mine = gone.saturating_sub(told + *used).min(h.quantity);
                            *used += mine;
                            mine
                        })
                    }
                    _ => None,
                };
                // The scans: gone with time left after the game's look
                // (probably sold), gone in its last hours (not sold), or
                // still on sale in a scan after it, with what went of it.
                let scan = scans.iter().filter(|_| fact.is_none()).find(|r| {
                    !used_scans.contains(&r.id)
                        && r.character_id == c.id
                        && r.market == key
                        && r.item_id == h.item_id
                        && (r.unit_price - unit_price).abs() <= 1
                        && r.quantity >= h.quantity
                        && (r.auction_id == h.auction_id || r.auction_id.is_none() || h.auction_id.is_none())
                });
                let mut gone = (None, None, None);
                let sold_units = match scan {
                    Some(r) if r.trace.gone.as_deref() == Some("early") && r.trace.gone_at.is_some_and(|g| seen.map_or(true, |s| g > s)) => {
                        used_scans.insert(r.id.clone());
                        gone = (r.trace.after, r.trace.gone_at, r.trace.matched.clone());
                        Some(h.quantity)
                    }
                    Some(r) if matches!(r.trace.gone.as_deref(), Some("late") | Some("withdrawn")) => {
                        used_scans.insert(r.id.clone());
                        Some(0)
                    }
                    Some(r) if r.trace.gone.is_none() && r.trace.seen.zip(seen).is_some_and(|(sc, s)| sc > s) => {
                        used_scans.insert(r.id.clone());
                        Some(h.quantity.saturating_sub(r.trace.left.unwrap_or(h.quantity)))
                    }
                    _ => sold_units,
                };
                let sold_known = fact.is_some();
                let sold_units = fact.map_or(sold_units, |(_, units)| Some(units));
                let fact = fact.map(|(r, _)| r);
                let letter_read = fact.is_some_and(|r| r.source.as_deref() == Some("mail"));
                // (The letter comes within the hour: a mailbox read after
                // that has shown it.)
                let mailbox = c.observed_at(Location::Mail.as_str());
                let to_collect = !letter_read && fact.is_some_and(|r| r.ended_at.map_or(true, |e| mailbox.map_or(true, |m| e + 3_600 > m)));
                let sold_net = sold_units.filter(|n| *n > 0).and_then(|n| book.map(|b| b.fees.net_of_cut(unit_price.saturating_mul(n as i64))));
                let hours_left = h.expires_at.map(|e| (e - now).max(0) as f64 / 3_600.0);
                let auction = OwnAuction { item_id: h.item_id, quantity: h.quantity, unit_price, hours_left };
                // The market as the competition sees it: without our other
                // listings of the item (this one stays, so ties still count).
                let quote = book.and_then(|b| b.quote(h.item_id)).map(|q| {
                    let mut others = own.get(&(key.clone(), h.item_id)).cloned().unwrap_or_default();
                    if let Some(i) = others.iter().position(|(p, n)| *p == unit_price && *n == h.quantity) {
                        others.remove(i);
                    }
                    q.without_own(&others, unit_price)
                });
                let quote = quote.as_ref();
                let status = queue_status(&auction, quote);
                // Someone selling low, or today's price under what the units
                // cost, until two auctions of it expired.
                let (mut dip, mut cost) = (None, None);
                if let (Some(q), Some(b), Some(usual)) = (quote, book, book.and_then(|b| b.level_price(h.item_id))) {
                    let first = capital_core::pricing::first_price(q);
                    let mut even = None;
                    if status.state == QueueState::Undercut && first < usual {
                        if costs.is_none() {
                            costs = Some(crate::stock::held_costs(&db)?);
                        }
                        let paid = costs.as_ref().and_then(|c| c.get(&h.item_id));
                        even = paid.map(|p| capital_core::dip::break_even(p.unit_cost, f64::from(b.fees.cut_bps) / 10_000.0));
                    }
                    let expired = tries.get(&(c.id.clone(), key.clone(), h.item_id)).copied().unwrap_or(0);
                    match capital_core::dip::hold(first, usual, even, expired) {
                        Some((_, capital_core::dip::HeldBy::Dip)) => dip = Some(usual),
                        Some((price, capital_core::dip::HeldBy::Cost)) => cost = Some(price),
                        None => {}
                    }
                }
                // The name and icon from the catalogue, even without prices.
                let info = db.item(h.item_id)?;
                let mut view = OwnAuctionView {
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
                    status,
                    liquidity: quote.map(liquidity),
                    market_value: quote.map(|q| q.market_value).filter(|v| *v > 0),
                    sold_units,
                    sold_net,
                    sold_known,
                    letter_read,
                    to_collect,
                    gone_after: gone.0.filter(|_| !sold_known),
                    gone_by: gone.1.filter(|_| !sold_known),
                    gone_match: gone.2.filter(|_| !sold_known),
                    dip,
                    cost,
                    wait: None,
                };
                if view.status.state == QueueState::Undercut {
                    view.wait = hold_reason(&settings, &view);
                }
                out.push(view);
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
            .filter(|a| a.market == market.id() && a.status.state == QueueState::Undercut && a.sold_units != Some(a.quantity))
            .map(|a| {
                // Undercut, but not worth chasing: said too, with the
                // reason, so the count matches what the auction house
                // shows; never pushed (severity 1).
                let money = |c: Copper| crate::i18n::money(&settings.language, c);
                if let Some(why) = a.wait.clone() {
                    let price = money(a.unit_price);
                    return Alert {
                        kind: AlertKind::Undercut,
                        item_id: Some(a.item_id),
                        title: trf(&settings, "Sotto di te, ma lasciala: {name}", "Undercut, but leave it: {name}", &[("name", &a.name)]),
                        detail: trf(&settings, "{character} a {price}: {why}.", "{character} at {price}: {why}.", &[("character", &a.character), ("price", &price), ("why", &why)]),
                        price: Some(a.unit_price),
                        reference: a.status.market_min,
                        severity: 1,
                    };
                }
                // Only what is known: without the order book the units ahead
                // and the chance to sell are left out, not shown as "?".
                let mut facts = Vec::new();
                // In words and hours, never a percentage: how many units
                // are ahead and how long they take, and how often it sells
                // before it expires, in tenths.
                if let Some(u) = a.status.units_ahead {
                    match a.status.days_to_reach.map(|d| d * 24.0).filter(|h| h.is_finite()) {
                        Some(h) if h >= 0.5 => facts.push(trf(&settings, "{u} unità più economiche davanti, circa {time} prima che tocchi a lei", "{u} cheaper units ahead, about {time} before its turn", &[("u", &u), ("time", &hours_words(&settings, h))])),
                        _ => facts.push(trf(&settings, "{u} unità più economiche davanti", "{u} cheaper units ahead", &[("u", &u)])),
                    }
                }
                if let Some(p) = a.status.sell_probability {
                    let tenths = (p * 10.0).round() as u32;
                    if tenths == 0 {
                        facts.push(tr(&settings, "prima che scada non vende quasi mai", "it hardly ever sells before it expires"));
                    } else {
                        facts.push(trf(&settings, "vende prima che scada {tenths} volte su 10", "it sells before it expires {tenths} times in 10", &[("tenths", &tenths)]));
                    }
                }
                let repost = a.status.suggested_price.map(money).unwrap_or_default();
                let head = trf(&settings, "{character} a {price}", "{character} at {price}", &[("character", &a.character), ("price", &money(a.unit_price))]);
                let tail = trf(&settings, "Ripubblica a {price}.", "Repost at {price}.", &[("price", &repost)]);
                Alert {
                    kind: AlertKind::Undercut,
                    item_id: Some(a.item_id),
                    title: trf(&settings, "Asta superata: {name}", "Auction undercut: {name}", &[("name", &a.name)]),
                    detail: if facts.is_empty() { format!("{head}. {tail}") } else { format!("{head}: {}. {tail}", facts.join(", ")) },
                    price: Some(a.unit_price),
                    reference: a.status.market_min,
                    severity: 2,
                }
            })
            .collect())
    }

    /// Auctions listed in `market` that sold, or probably did, and whose
    /// gold is still to collect: one alert each, the largest sale first.
    pub(crate) fn sold_alerts(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<Alert>> {
        let settings = self.settings()?;
        let mut sold: Vec<OwnAuctionView> = self.own_auctions(now)?.into_iter().filter(|a| a.market == market.id() && a.sold_units.unwrap_or(0) > 0 && (!a.sold_known || a.to_collect)).collect();
        sold.sort_by_key(|a| std::cmp::Reverse(a.sold_net.unwrap_or(0)));
        Ok(sold
            .into_iter()
            .map(|a| {
                let money = |c: Copper| crate::i18n::money(&settings.language, c);
                let (n, net) = (a.sold_units.unwrap_or(0), money(a.sold_net.unwrap_or(0)));
                let price = money(a.unit_price);
                let (title, detail) = if a.sold_known {
                    (
                        trf(&settings, "Venduta: {name}", "Sold: {name}", &[("name", &a.name)]),
                        trf(&settings, "{character}: {n} a {price} venduti. {net} netti alla posta.", "{character}: {n} at {price} sold. {net} net in the mail.", &[("character", &a.character), ("n", &n), ("price", &price), ("net", &net)]),
                    )
                } else if let (Some(after), Some(by)) = (a.gone_after, a.gone_by) {
                    let clock = crate::clock::clock();
                    let how = if a.gone_match.as_deref() == Some("id") { tr(&settings, "abbinata per identificativo", "matched by id") } else { tr(&settings, "abbinata per prezzo", "matched by price") };
                    (
                        trf(&settings, "Probabilmente venduta: {name}", "Probably sold: {name}", &[("name", &a.name)]),
                        trf(
                            &settings,
                            "{character}: {n} a {price} spariti dalla casa d'aste tra le {after} e le {by} (scansioni orarie, {how}). Circa {net} netti alla posta, finché non arriva la fattura.",
                            "{character}: {n} at {price} gone from the auction house between {after} and {by} (hourly scans, {how}). About {net} net in the mail, until the invoice arrives.",
                            &[("character", &a.character), ("n", &n), ("price", &price), ("after", &clock.hour(after)), ("by", &clock.hour(by)), ("how", &how), ("net", &net)],
                        ),
                    )
                } else {
                    (
                        trf(&settings, "Probabilmente venduta: {name}", "Probably sold: {name}", &[("name", &a.name)]),
                        trf(&settings, "{character}: {n} a {price} non sono più in vendita. Circa {net} netti alla posta (stima, finché non arriva la fattura).", "{character}: {n} at {price} are no longer on sale. About {net} net in the mail (an estimate, until the invoice arrives).", &[("character", &a.character), ("n", &n), ("price", &price), ("net", &net)]),
                    )
                };
                Alert {
                    kind: AlertKind::Sold,
                    item_id: Some(a.item_id),
                    title,
                    detail,
                    price: Some(a.unit_price),
                    reference: a.sold_net,
                    severity: 2,
                }
            })
            .collect())
    }

    /// The same in one sentence, for the addon's login notices: the sales
    /// the game told of whose gold waits at the mailbox, then how many
    /// auctions and how much gold are probably there too.
    pub(crate) fn sold_notice(&self, market: &MarketKey, now: Timestamp) -> Result<Option<Notice>> {
        let settings = self.settings()?;
        let money = |c: Copper| crate::i18n::money(&settings.language, c);
        let mut said = Vec::new();
        // (Whose mailbox, when more than one of the player's trades here.)
        let characters = self.characters()?;
        let here: Vec<_> = characters.iter().filter(|c| c.trades_in(market)).map(|c| (c.name.as_str(), c.waiting(now))).collect();
        let (sales, gold, up_to) = here.iter().fold((0, 0, 0), |a: (u64, Copper, Copper), (_, w)| (a.0 + w.sales, a.1.saturating_add(w.gold), a.2.saturating_add(w.up_to)));
        let whose: Vec<&str> = here.iter().filter(|(_, w)| w.sales > 0 && here.len() > 1).map(|(name, _)| *name).collect();
        let sales = if whose.is_empty() { sales.to_string() } else { format!("{sales} ({})", whose.join(", ")) };
        if up_to > gold {
            said.push(trf(&settings, "Aste vendute: {n}. Da ritirare alla posta: fino a {net} netti.", "Auctions sold: {n}. To collect from the mail: up to {net} net.", &[("n", &sales), ("net", &money(up_to))]));
        } else if gold > 0 {
            said.push(trf(&settings, "Aste vendute: {n}. Da ritirare alla posta: {net} netti.", "Auctions sold: {n}. To collect from the mail: {net} net.", &[("n", &sales), ("net", &money(gold))]));
        }
        let sold: Vec<OwnAuctionView> = self.own_auctions(now)?.into_iter().filter(|a| a.market == market.id() && a.sold_units.unwrap_or(0) > 0 && !a.sold_known).collect();
        let first = sold.iter().max_by_key(|a| a.sold_net.unwrap_or(0)).map(|a| a.item_id);
        if !sold.is_empty() {
            let net = money(sold.iter().map(|a| a.sold_net.unwrap_or(0)).sum());
            let n = sold.len();
            let scanned = sold.iter().filter(|a| a.gone_by.is_some()).count();
            let from = if scanned == n {
                tr(&settings, "dalle scansioni orarie della casa", "from the hourly scans of the house")
            } else if scanned > 0 {
                tr(&settings, "dalle scansioni orarie e dai prezzi dell'ultima ora", "from the hourly scans and the latest prices")
            } else {
                tr(&settings, "stima dai prezzi dell'ultima ora", "an estimate from the latest prices")
            };
            said.push(trf(
                &settings,
                "Mentre eri via: {n} aste probabilmente vendute, circa {net} netti da ritirare alla posta ({from}).",
                "While you were away: {n} auctions probably sold, about {net} net to collect from the mail ({from}).",
                &[("n", &n), ("net", &net), ("from", &from)],
            ));
        }
        Ok((!said.is_empty()).then(|| Notice { kind: "sold".into(), item_id: first, text: said.join(" ") }))
    }

    /// The same, as messages the addon shows at login.
    pub(crate) fn undercut_notices(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<Notice>> {
        Ok(self
            .undercut_alerts(market, now)?
            .into_iter()
            .map(|a| Notice { kind: if a.severity >= 2 { "undercut" } else { "undercut_hold" }.into(), item_id: a.item_id, text: format!("{} — {}", a.title, a.detail) })
            .collect())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::character::Holding;
    use capital_sources::http::MockClient;

    use super::*;

    /// What the goal counts of the goods on sale: net of the house's cut,
    /// both houses, nothing for a price out of the market; and the plan's
    /// odds rise with it.
    #[test]
    fn the_goods_on_sale_count_for_the_goal() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let mut c = e.characters().unwrap().remove(0);
        let settings = e.settings().unwrap();
        let value = book_for(&e.db(), &settings, &market).unwrap().unwrap().1.quote(900_004).unwrap().market_value;
        let post = |price: Copper, house: Option<&str>| Holding {
            item_id: 900_004,
            variant: String::new(),
            quantity: 3,
            location: Location::Auctions,
            bound: false,
            listed_unit_price: Some(price),
            expires_at: Some(now + 36_000),
            listed_house: house.map(str::to_string),
            auction_id: None,
        };
        c.holdings.retain(|h| h.location != Location::Auctions);
        let coming = |holdings: Vec<Holding>| {
            let mut c = c.clone();
            c.holdings.extend(holdings);
            e.db().upsert_character(&c).unwrap();
            e.coming_from_auctions(&c, now).unwrap()
        };
        assert_eq!(coming(vec![]), 0);
        assert_eq!(coming(vec![post(value, None)]), FeeSchedule::for_house(market.house).net_of_cut(value * 3));
        assert_eq!(coming(vec![post(value * 2, None)]), 0, "a price out of the market");
        assert_eq!(coming(vec![post(value, Some("neutral"))]), FeeSchedule::for_house(House::Neutral).net_of_cut(value * 3), "Blackwater, with its own cut");
        assert_eq!(coming(vec![post(value, None), post(value, None)]), 2 * FeeSchedule::for_house(market.house).net_of_cut(value * 3));
    }

    const NOW: Timestamp = 1_796_400_000;

    /// The demo with a character read from a save: `lots` on sale at 11s 50c
    /// (`(id, units)`; no id: as saves without it), posted 14 hours ago and
    /// seen at the house an hour ago; how some ended; when the mailbox was
    /// read and what waits there.
    fn with_save(posts: &[(i64, u64)], lots: &[(i64, u64)], ends: &[&str], mail: Timestamp, waiting: &str) -> (Engine, MarketKey, Character) {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        e.db().delete_character("demo-liraen").unwrap();
        let posts: Vec<String> = posts.iter().map(|(id, n)| format!("\"{id}:900004:{n}:1150:{}:24:600::::f\"", NOW - 14 * 3_600)).collect();
        let lots: Vec<String> = lots.iter().map(|(id, n)| format!("{{ i = 900004, n = {n}, p = 1150, t = 36000{} }}", if *id > 0 { format!(", a = {id}") } else { String::new() })).collect();
        let ends: Vec<String> = ends.iter().map(|x| format!("\"{x}\"")).collect();
        let text = format!(
            r#"AzerothCapitalDB = {{ schema = 2, client = {{ region = "eu" }}, characters = {{ ["Player-1-0A"] = {{ guid = "Player-1-0A", name = "Testa", region = "eu", ruleset = "normal",
                faction = "Alliance", updated = {NOW}, money = 5000, seen = {{ auctions = {}, mail = {mail} }}, posts = {{ {} }}, auctions = {{ {} }}, ends = {{ {} }}, {waiting} }} }} }}"#,
            NOW - 3_600,
            posts.join(", "),
            lots.join(", "),
            ends.join(", ")
        );
        e.import_saved_variables(&text, NOW).unwrap();
        let market = e.active_market().unwrap();
        let c = e.characters().unwrap().into_iter().find(|c| c.id == "Player-1-0A").unwrap();
        assert_eq!(c.home_market(), Some(market.clone()));
        (e, market, c)
    }

    /// The units of each auction the record says sold.
    fn known(e: &Engine) -> Vec<u64> {
        let mut v: Vec<u64> = e.own_auctions(NOW).unwrap().iter().filter(|a| a.sold_known).map(|a| a.quantity).collect();
        v.sort_unstable();
        v
    }

    #[test]
    fn one_recorded_sale_is_one_auction() {
        let sold = format!("100:900004:4:s:{}:y", NOW - 1_800);
        let posts = [(101, 10), (100, 4), (102, 10), (103, 4)];
        // By the game's id: of the two of four units, one.
        let (e, _, _) = with_save(&posts, &posts, &[&sold], 0, "");
        assert_eq!(known(&e), [4]);
        // Saves without the ids: one all the same, of its size.
        let (e, _, _) = with_save(&posts, &[(0, 10), (0, 4), (0, 10), (0, 4)], &[&sold], 0, "");
        assert_eq!(known(&e), [4]);
        // An auction no longer in the list says nothing of the others.
        let (e, _, _) = with_save(&posts, &[(101, 10), (102, 10), (103, 4)], &[&sold], 0, "");
        assert_eq!(known(&e), [0; 0]);
        // Five posted at once are one record: as many as it sold.
        let two = [format!("0:900004:1:s:{}:y", NOW - 1_800), format!("0:900004:1:s:{}:y", NOW - 1_200)];
        let (e, _, _) = with_save(&[(0, 5)], &[(201, 1), (202, 1), (203, 1), (204, 1), (205, 1)], &[&two[0], &two[1]], 0, "");
        assert_eq!(known(&e), [1, 1]);
        // One gone before the game listed them, one after: of the four
        // listed, one.
        let two = [format!("0:900004:1:s:{}:y", NOW - 7_200), format!("0:900004:1:s:{}:y", NOW - 1_800)];
        let (e, _, _) = with_save(&[(0, 5)], &[(201, 1), (202, 1), (203, 1), (204, 1)], &[&two[0], &two[1]], 0, "");
        assert_eq!(known(&e), [1]);
    }

    /// What the prices or the hourly scans saw go is not a second sale
    /// beside the one the record knows.
    #[test]
    fn a_recorded_sale_is_not_guessed_again_on_an_equal_auction() {
        let posts = [(100, 10), (101, 10), (102, 10)];
        // (The last one listed is the one that sold.)
        let sold = format!("102:900004:10:s:{}:y", NOW - 1_800);
        let (e, market, mut c) = with_save(&posts, &posts, &[&sold], 0, "");
        c.observed.insert(Location::Auctions.as_str().into(), NOW - 5 * 3_600);
        e.db().upsert_character(&c).unwrap();
        // Prices taken now: 20 of the 30 are still there.
        let mut snap = e.db().latest_snapshot(&market).unwrap().unwrap();
        snap.taken_at += 1;
        let q = snap.quotes.iter_mut().find(|q| q.item_id == 900_004).unwrap();
        q.depth = vec![capital_core::auctions::PriceLevel { price: 1_150, quantity: 20 }];
        (q.quantity, q.min_buyout) = (20, 1_150);
        e.db().insert_snapshot(&snap, NOW).unwrap();
        let units = |e: &Engine| {
            let mut v: Vec<(bool, u64)> = e.own_auctions(NOW).unwrap().iter().map(|a| (a.sold_known, a.sold_units.unwrap_or(0))).collect();
            v.sort_unstable();
            v
        };
        assert_eq!(units(&e), [(false, 0), (false, 0), (true, 10)]);
        // The scans saw auction 100 still there and 101 gone early: each its
        // own trace, by the game's id.
        let trace = |id, gone: bool| capital_store::ScanTrace {
            scan_id: Some(id),
            matched: Some("id".into()),
            seen: Some(NOW - 7_200),
            left: Some(10),
            gone: gone.then(|| "early".into()),
            after: gone.then_some(NOW - 7_200),
            gone_at: gone.then_some(NOW - 3_600),
        };
        e.db().set_own_scan("Player-1-0A:100", &trace(100, false)).unwrap();
        e.db().set_own_scan("Player-1-0A:101", &trace(101, true)).unwrap();
        assert_eq!(units(&e), [(false, 0), (false, 10), (true, 10)]);
        let gone: Vec<bool> = e.own_auctions(NOW).unwrap().iter().filter(|a| a.sold_known).map(|a| a.gone_by.is_some()).collect();
        assert_eq!(gone, [false]);
    }

    /// The addon counts the same (Auctions.lua `A.Coming`): a sale is gold
    /// on its way until its letter is emptied, once.
    #[test]
    fn a_sale_whose_letter_was_read_is_no_gold_on_its_way() {
        let lots = [(100, 10), (101, 10), (102, 10)];
        let net = FeeSchedule::for_house(House::Alliance).net_of_cut(11_500);
        let told = format!("100:900004:10:s:{}:y", NOW - 1_800);
        let letter = format!("100:900004:10:s:{}:m", NOW - 1_200);
        let read = |ends: &[&str], mail: Timestamp, waiting: &str| {
            let (e, market, c) = with_save(&lots, &lots, ends, mail, waiting);
            let alerts = e.sold_alerts(&market, NOW).unwrap().len();
            (e.coming_from_auctions(&c, NOW).unwrap(), alerts, e.sold_notice(&market, NOW).unwrap().map(|n| n.text))
        };
        let say = |n: u64| Some(format!("Auctions sold: {n}. To collect from the mail: {} net.", crate::i18n::money("en", net * n as i64)));
        // Told by the game, its letter not read.
        assert_eq!(read(&[&told], NOW - 7_200, ""), (3 * net, 1, say(1)));
        // Its letter read, the gold still in it.
        let left = format!("mailSales = {{ n = 1, gold = {net} }}");
        assert_eq!(read(&[&told, &letter], NOW - 600, &left), (3 * net, 0, say(1)));
        // Taken: in the purse, no more on its way, nothing to collect.
        assert_eq!(read(&[&told, &letter], NOW - 600, ""), (2 * net, 0, None));
        // Sold in part, the letter read: what is left is still on sale.
        let part = format!("100:900004:4:s:{}:m", NOW - 1_200);
        assert_eq!(read(&[&part], NOW - 600, "").0, 2 * net + FeeSchedule::for_house(House::Alliance).net_of_cut(6 * 1_150));
        // How much of a stack sold is not said: one unit is sure, the
        // notice says up to all of it.
        let some = format!("100:900004:0:s:{}:y", NOW - 1_800);
        let (coming, alerts, notice) = read(&[&some], NOW - 7_200, "");
        assert_eq!((coming, alerts), (2 * net + FeeSchedule::for_house(House::Alliance).net_of_cut(1_150), 0));
        assert_eq!(notice, Some(format!("Auctions sold: 1. To collect from the mail: up to {} net.", crate::i18n::money("en", net))));
        // The mailbox is the character's, not a house's: said at Blackwater too.
        let (e, market, _) = with_save(&lots, &lots, &[&told], NOW - 7_200, "");
        assert_eq!(e.sold_notice(&market.with_house(House::Neutral), NOW).unwrap().map(|n| n.text), say(1));
        // Two characters here: the one whose mailbox it is, by name.
        let mut other = e.characters().unwrap().remove(0);
        (other.id, other.name) = ("Player-1-0B".into(), "Altra".into());
        other.sold_waiting.clear();
        e.db().upsert_character(&other).unwrap();
        assert_eq!(e.sold_notice(&market, NOW).unwrap().map(|n| n.text), say(1).map(|t| t.replace("sold: 1.", "sold: 1 (Testa).")));
    }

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
            auction_id: None,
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
            auction_id: None,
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

        // Undercut but not worth chasing: listed with the reason, never pushed.
        let mut small = views[0].clone();
        small.unit_price = 15;
        small.quantity = 14;
        let (it_s, en_s) = (Settings { language: "it".into(), ..Default::default() }, Settings { language: "en".into(), ..Default::default() });
        let (it, en) = (hold_reason(&it_s, &small).expect("worth too little"), hold_reason(&en_s, &small).expect("worth too little"));
        assert!(it.contains("vale 2s 10c in tutto") && en.contains("worth 2s 10c in all"), "{it} / {en}");
        let mut dumped = views[0].clone();
        dumped.status.suggested_price = Some(699);
        dumped.status.market_min = Some(700);
        dumped.market_value = Some(1_000);
        let it = hold_reason(&it_s, &dumped).expect("below three quarters of the usual");
        assert!(it.contains("7s") && it.contains("10s") && it.contains("aspettare"), "{it}");
        dumped.status.suggested_price = Some(800);
        assert!(hold_reason(&it_s, &dumped).is_none(), "worth reposting");
        dumped.dip = Some(1_000);
        let (it, en) = (hold_reason(&it_s, &dumped).unwrap(), hold_reason(&en_s, &dumped).unwrap());
        assert!(it.contains("c'è chi svende, di solito si vende a 10s 00c: meglio aspettare") && en.contains("someone is selling low, it usually sells at 10s 00c: better wait"), "{it} / {en}");
        let mut c = e.characters().unwrap().remove(0);
        c.holdings.push(Holding {
            item_id: 900_004,
            variant: String::new(),
            quantity: 1,
            location: Location::Auctions,
            bound: false,
            listed_unit_price: Some(1_900),
            expires_at: Some(now + 3_600),
            listed_house: None,
            auction_id: None,
        });
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();
        let view = e.own_auctions(now).unwrap().into_iter().find(|v| v.unit_price == 1_900).unwrap();
        if view.status.state == QueueState::Undercut {
            let alerts = e.undercut_alerts(&market, now).unwrap();
            let hold = alerts.iter().find(|a| a.price == Some(1_900)).expect("listed");
            assert_eq!(hold.severity, 1);
            assert!(hold.title.starts_with("Undercut, but leave it") || hold.title.starts_with("Sotto di te, ma lasciala"), "{}", hold.title);
            assert!(!crate::notify::worth_pushing(hold), "not pushed");
            let notices = e.undercut_notices(&market, now).unwrap();
            assert!(notices.iter().any(|n| n.kind == "undercut_hold") && notices.iter().any(|n| n.kind == "undercut"));
        }
    }
}

#[cfg(test)]
mod sold_tests {
    use std::sync::Arc;

    use capital_core::auctions::PriceLevel;
    use capital_core::character::Holding;
    use capital_sources::http::MockClient;

    use super::*;

    fn quote(min: Copper, quantity: u64, depth: Vec<PriceLevel>) -> PriceQuote {
        PriceQuote { item_id: 1, variant: String::new(), min_buyout: min, market_value: min, median: min, quantity, auctions: 3, sold_per_day: None, change_24h: None, sale_rate: None, avg_sale: None, depth }
    }

    #[test]
    fn what_is_no_longer_on_sale_at_our_price() {
        let level = |price, quantity| PriceLevel { price, quantity };
        // Nothing of the item on sale any more: all of ours went.
        assert_eq!(gone_at(None, 100, 20), Some(20));
        assert_eq!(gone_at(Some(&quote(0, 0, vec![])), 100, 20), Some(20));
        // With the order book: what is missing at our price.
        assert_eq!(gone_at(Some(&quote(90, 500, vec![level(90, 100), level(100, 5), level(110, 395)])), 100, 20), Some(15));
        assert_eq!(gone_at(Some(&quote(90, 500, vec![level(90, 100), level(110, 400)])), 100, 20), Some(20), "our price level is gone");
        assert_eq!(gone_at(Some(&quote(90, 500, vec![level(100, 60)])), 100, 20), Some(0), "others sell at our price too: all ours may be there");
        assert_eq!(gone_at(Some(&quote(90, 500, vec![level(90, 100), level(95, 50)])), 100, 20), None, "dearer than the levels kept: cannot tell");
        assert_eq!(gone_at(Some(&quote(90, 150, vec![level(90, 100), level(95, 50)])), 100, 20), Some(20), "every unit on sale is known and none is ours");
        // Without it: only when the cheapest is now dearer than ours.
        assert_eq!(gone_at(Some(&quote(120, 500, vec![])), 100, 20), Some(20));
        assert_eq!(gone_at(Some(&quote(100, 500, vec![])), 100, 20), None, "cannot tell");
        assert_eq!(gone_at(Some(&quote(80, 500, vec![])), 100, 20), None);
    }

    /// Someone sells an item at half of what it fetched all week: the
    /// player's own auction is left as it is, with the reason, until two
    /// of its auctions expired; then it is posted again as any other.
    #[test]
    fn a_dump_is_waited_out_not_followed() {
        use capital_core::record::OwnAuctionRecord;
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let mut settings = e.settings().unwrap();
        settings.language = "en".into();
        e.save_settings(&settings).unwrap();
        let market = e.active_market().unwrap();
        let usual = {
            let db = e.db();
            let (s, book) = book_for(&db, &settings, &market).unwrap().unwrap();
            let mut s = (*s).clone();
            let usual = book.level_price(900_004).expect("three weeks of demo history");
            // The whole offer at half the usual price since a moment.
            let q = s.quotes.iter_mut().find(|q| q.item_id == 900_004).unwrap();
            (q.min_buyout, q.market_value, q.median) = (usual / 2, usual / 2, usual / 2);
            q.depth = vec![PriceLevel { price: usual / 2, quantity: q.quantity }];
            s.taken_at += 60;
            drop(db);
            e.db().insert_snapshot(&s, s.taken_at).unwrap();
            let db = e.db();
            let (_, book) = book_for(&db, &settings, &market).unwrap().unwrap();
            assert_eq!(book.held_price(900_004, 0), capital_core::dip::hold_price(usual / 2, book.level_price(900_004).unwrap(), 0));
            book.level_price(900_004).unwrap()
        };
        let mut c = e.characters().unwrap().remove(0);
        c.holdings.retain(|h| h.location != Location::Auctions);
        c.holdings.push(Holding {
            item_id: 900_004,
            variant: String::new(),
            quantity: 20,
            location: Location::Auctions,
            bound: false,
            listed_unit_price: Some(usual),
            expires_at: Some(now + 20 * 3_600),
            listed_house: None,
            auction_id: None,
        });
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();
        let view = || e.own_auctions(now).unwrap().remove(0);
        let v = view();
        assert_eq!((v.status.state, v.dip), (QueueState::Undercut, Some(usual)));
        let why = format!("someone is selling low, it usually sells at {}: better wait", crate::i18n::money("en", usual));
        assert_eq!(v.wait.as_deref(), Some(why.as_str()));
        let alerts = e.undercut_alerts(&market, now).unwrap();
        assert!(alerts[0].severity == 1 && alerts[0].detail.contains(&why) && !alerts[0].detail.contains("Repost"), "{}", alerts[0].detail);

        // Two auctions of it expired, one after the other (the demo's own
        // ran out 22 hours ago).
        let expired = |id: &str, ago: i64, hours: u32| OwnAuctionRecord {
            id: id.into(),
            character_id: c.id.clone(),
            market: market.id(),
            auction_id: None,
            item_id: 900_004,
            quantity: 20,
            unit_price: usual,
            duration: hours,
            deposit: 0,
            ahead: None,
            lowest: None,
            posted_at: now - ago * 3_600,
            outcome: Some(Outcome::Expired),
            ended_at: Some(now - (ago - i64::from(hours)) * 3_600),
            sold: 0,
            source: Some("list".into()),
            advice_id: None,
            previous: None,
        };
        e.db().upsert_own_auctions(&[expired("a", 45, 24)]).unwrap();
        assert_eq!(view().dip, Some(usual), "two up together are one try");
        e.db().upsert_own_auctions(&[expired("b", 20, 8)]).unwrap();
        assert_eq!(view().dip, None, "then the market is followed");
    }

    /// The market under what the auction's own units cost, while the item
    /// usually sells for more: a cancel and a new post would ask the
    /// break-even again, behind the same units, for one more deposit. The
    /// addon's label says to wait, and so does the app's notice.
    #[test]
    fn under_what_the_units_cost_it_is_left_as_it_is() {
        use capital_core::ledger::{EntryKind, LedgerEntry};
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let mut settings = e.settings().unwrap();
        settings.language = "en".into();
        e.save_settings(&settings).unwrap();
        let market = e.active_market().unwrap();
        // The whole offer a tenth under the usual price: no dump.
        let (usual, today) = {
            let db = e.db();
            let (s, book) = book_for(&db, &settings, &market).unwrap().unwrap();
            let mut s = (*s).clone();
            let today = book.level_price(900_004).unwrap() * 9 / 10;
            let q = s.quotes.iter_mut().find(|q| q.item_id == 900_004).unwrap();
            (q.min_buyout, q.market_value, q.median) = (today, today, today);
            q.depth = vec![PriceLevel { price: today, quantity: q.quantity }];
            s.taken_at += 60;
            drop(db);
            e.db().insert_snapshot(&s, s.taken_at).unwrap();
            let db = e.db();
            let (_, book) = book_for(&db, &settings, &market).unwrap().unwrap();
            (book.level_price(900_004).unwrap(), today)
        };
        assert!(capital_core::dip::hold_price(today, usual, 0).is_none(), "no dump: {today} of {usual}");
        let mut c = e.characters().unwrap().remove(0);
        for h in &mut c.holdings {
            if h.item_id == 900_004 {
                h.item_id = 900_005;
            }
        }
        c.holdings.retain(|h| h.location != Location::Auctions);
        c.holdings.push(Holding {
            item_id: 900_004,
            variant: String::new(),
            quantity: 20,
            location: Location::Auctions,
            bound: false,
            listed_unit_price: Some(usual),
            expires_at: Some(now + 20 * 3_600),
            listed_house: None,
            auction_id: None,
        });
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();
        let view = || e.own_auctions(now).unwrap().remove(0);
        let v = view();
        assert_eq!((v.status.state, v.dip, v.cost, v.wait), (QueueState::Undercut, None, None, None), "no price paid known: posted again as any other");
        // Bought for what leaves a loss at today's price, not at the usual.
        let bought = |unit: Copper| LedgerEntry {
            id: format!("bought-{unit}"),
            at: now - 3_600,
            character_id: c.id.clone(),
            kind: EntryKind::Purchase,
            item_id: Some(900_004),
            item_name: "x".into(),
            quantity: 20,
            amount: -unit * 20,
            fee: 0,
            counterparty: None,
            note: None,
        };
        let unit = usual * 90 / 100;
        let even = capital_core::dip::break_even(unit, 0.05);
        assert!(today < even && even <= usual, "{today} < {even} <= {usual}");
        e.db().insert_ledger(&[bought(unit)]).unwrap();
        let v = view();
        assert_eq!((v.dip, v.cost), (None, Some(even)));
        let why = format!("today's price is under your cost, posted again it would go at {}, your break-even: better wait", crate::i18n::money("en", even));
        assert_eq!(v.wait.as_deref(), Some(why.as_str()));
        let alerts = e.undercut_alerts(&market, now).unwrap();
        assert!(alerts[0].severity == 1 && alerts[0].detail.contains(&why) && !alerts[0].detail.contains("Repost"), "{}", alerts[0].detail);
        // A cost over the usual price will not come back: the market is
        // followed.
        e.db().insert_ledger(&[LedgerEntry { at: now - 60, ..bought(usual * 2) }]).unwrap();
        assert_eq!(view().cost, None);
    }

    #[test]
    fn auctions_gone_from_newer_prices_are_probably_sold() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let listed = |item_id, quantity, price, expires_at| Holding {
            item_id,
            variant: String::new(),
            quantity,
            location: Location::Auctions,
            bound: false,
            listed_unit_price: Some(price),
            expires_at: Some(expires_at),
            listed_house: None,
            auction_id: None,
        };
        // The demo's own auction is cheaper than everything on sale, and so
        // are these: two of one item at one price, one far above the market,
        // one that expired before the prices were taken.
        // A price level of the demo's book: an auction there is still on sale.
        let (level_price, level_quantity) = {
            let settings = e.settings().unwrap();
            let db = e.db();
            let (_, book) = book_for(&db, &settings, &market).unwrap().unwrap();
            let level = &book.quote(900_004).unwrap().depth[1];
            (level.price, level.quantity)
        };
        let mut c = e.characters().unwrap().remove(0);
        c.holdings.retain(|h| h.location != Location::Auctions);
        c.holdings.push(listed(900_006, 10, 1, now + 20 * 3_600));
        c.holdings.push(listed(900_006, 5, 1, now + 20 * 3_600));
        c.holdings.push(listed(900_004, level_quantity.min(3), level_price, now + 20 * 3_600));
        c.holdings.push(listed(900_007, 4, 1, now - 3 * 86_400));
        // The game saw them hours before the latest prices.
        c.observed.insert(Location::Auctions.as_str().to_string(), now - 5 * 3_600);
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();

        let views = e.own_auctions(now).unwrap();
        let ore: Vec<&OwnAuctionView> = views.iter().filter(|v| v.item_id == 900_006).collect();
        assert_eq!(ore.len(), 2);
        assert_eq!(ore.iter().map(|v| v.sold_units.unwrap_or(0)).sum::<u64>(), 15, "nothing is on sale at 1c any more: both went");
        assert!(ore.iter().all(|v| v.sold_net.is_some_and(|n| n >= 0)));
        let dear = views.iter().find(|v| v.item_id == 900_004).unwrap();
        assert_eq!(dear.sold_units, Some(0), "an auction whose units are still on sale at its price is not sold");
        assert!(views.iter().all(|v| v.item_id != 900_007), "expired auctions are not listed");

        // Alerts, the largest sale first, and one sentence for the addon.
        let alerts = e.alerts(&market, now).unwrap();
        let sold: Vec<&Alert> = alerts.iter().filter(|a| a.kind == AlertKind::Sold).collect();
        assert_eq!(sold.len(), 2);
        assert!(sold[0].title.starts_with("Probably sold: ") && sold[0].detail.contains("no longer on sale") && sold[0].detail.contains("an estimate"));
        assert_eq!(alerts[0].kind, AlertKind::Sold, "what sold comes first");
        let notice = e.sold_notice(&market, now).unwrap().expect("a notice");
        assert_eq!(notice.kind, "sold");
        assert!(notice.text.starts_with("While you were away: 2 auctions probably sold, about "), "{}", notice.text);
        assert!(e.undercut_alerts(&market, now).unwrap().iter().all(|a| a.item_id != Some(900_006)), "what is gone is not undercut");

        // Prices not clearly newer than the game's look at the auctions say
        // nothing (the feed may not have seen an auction posted last).
        let mut c = e.characters().unwrap().remove(0);
        c.observed.insert(Location::Auctions.as_str().to_string(), now - 2 * 3_600);
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();
        assert!(e.own_auctions(now).unwrap().iter().all(|v| v.sold_units.is_none()));
        assert!(e.sold_notice(&market, now).unwrap().is_none());
        assert!(e.alerts(&market, now).unwrap().iter().all(|a| a.kind != AlertKind::Sold));
    }
}

#[cfg(test)]
mod own_tests {
    use super::*;
    use capital_core::auctions::PriceLevel;

    fn quote(min: Copper, depth: Vec<PriceLevel>) -> PriceQuote {
        PriceQuote { item_id: 1, variant: String::new(), min_buyout: min, market_value: 100, median: 100, quantity: 30, auctions: 3, sold_per_day: Some(10.0), change_24h: None, sale_rate: None, avg_sale: None, depth }
    }

    #[test]
    fn our_own_cheaper_listing_is_no_competitor() {
        // Ours at 80 (5 units) and at 90 (5 units); someone else at 95.
        let q = quote(80, vec![PriceLevel { price: 80, quantity: 5 }, PriceLevel { price: 90, quantity: 5 }, PriceLevel { price: 95, quantity: 20 }]);
        let seen = q.without_own(&[(80, 5)], 90);
        assert_eq!(seen.min_buyout, 90, "the 90 listing is leading the others");
        let status = queue_status(&OwnAuction { item_id: 1, quantity: 5, unit_price: 90, hours_left: Some(10.0) }, Some(&seen));
        assert_ne!(status.state, QueueState::Undercut, "{status:?}");
        assert!(status.suggested_price.is_none(), "no repost at 89 against ourselves");
        // Without depth: the cheapest price is one of ours.
        let seen = quote(80, vec![]).without_own(&[(80, 5)], 90);
        assert_eq!(seen.min_buyout, 90);
        // Someone else really cheaper still undercuts.
        let q = quote(70, vec![PriceLevel { price: 70, quantity: 2 }, PriceLevel { price: 80, quantity: 5 }, PriceLevel { price: 90, quantity: 5 }]);
        assert_eq!(q.without_own(&[(80, 5)], 90).min_buyout, 70);
    }
}
