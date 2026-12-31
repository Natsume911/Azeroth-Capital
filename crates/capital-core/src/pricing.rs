//! The price book: how much it costs to *acquire* an item and how much we
//! can expect to *receive* when selling it, in one market.
//!
//! Buying and selling are priced differently on purpose. A crafter pays the
//! asking prices (walking the order book) but sells into competition,
//! usually slightly below the current minimum. Mixing the two is the most
//! common reason gold-making spreadsheets overestimate profits.

use serde::{Deserialize, Serialize};
use std::borrow::Cow;
use std::collections::{BTreeMap, HashMap, HashSet};

use crate::auctions::{cost_to_buy, MarketSnapshot, PriceQuote};
use crate::fees::FeeSchedule;
use crate::item::ItemInfo;
use crate::money::{times, Copper};
use crate::ItemId;

/// How far above its usual price a sale is still expected: a listing
/// higher than this is one auction nobody has bought yet (a reset, bait
/// or a mistake), not what a new post of the item sells for.
pub const USUAL_CEILING: f64 = 1.5;

/// The most to pay for a unit of a material, from its usual price:
/// [`crate::anomaly::RESET_RATIO`] times it. Units asked above it are a
/// reset, bait or a mistake: they are not counted as on sale, nor are
/// units nobody lists counted above it. The addon's `A.Dearest`
/// (`fixtures/parity.lua` `dearest`).
pub fn dearest(usual: Copper) -> Copper {
    (crate::anomaly::RESET_RATIO * usual as f64 + 1e-6).floor() as Copper
}

/// A sale price held to [`USUAL_CEILING`] times the item's usual price.
/// The addon holds its asks the same way (`G.CeilToUsual`, checked against
/// the same cases in `fixtures/parity.lua`).
pub fn held_to_usual(price: Copper, usual: Copper) -> Copper {
    price.min((usual as f64 * USUAL_CEILING).round() as Copper).max(1)
}

/// Weight of today's price in the price expected `days` ahead; the rest
/// goes to the usual price. A price away from its week comes back: on a
/// month of real daily prices of two houses the gap to the week's median
/// closed by about half in a day and by two thirds in three, and drawing
/// today's price half-way to the usual one beat "the price stays" by 11 to
/// 14 % at every horizon (`capital backtest` measures it again on any
/// house). Half-way is best a day ahead, a third of the way from three days.
pub fn today_weight(days: f64) -> f64 {
    let d = if days.is_finite() { days } else { 1.0 };
    if d <= 1.0 {
        0.5
    } else if d >= 3.0 {
        0.35
    } else {
        0.5 - 0.075 * (d - 1.0)
    }
}

/// Under this many sales a day a price moves too seldom to come back in one.
pub const THIN_SALES: f64 = 5.0;

/// [`today_weight`] for an item with `sold` sales a day (`None`: not
/// known). Under [`THIN_SALES`] nothing pulls the price back in a day: there
/// "the price stays" is nearer the next day's price than half-way to the
/// usual one. So a day ahead it is today's price, from three days on the
/// weight of any item, in a straight line between.
pub fn today_weight_at(days: f64, sold: Option<f64>) -> f64 {
    if !sold.is_some_and(|s| s.is_finite() && s < THIN_SALES) {
        return today_weight(days);
    }
    let d = if days.is_finite() { days } else { 1.0 };
    let far = today_weight(3.0);
    1.0 + (far - 1.0) * ((d - 1.0) / 2.0).clamp(0.0, 1.0)
}

/// Today's price drawn toward the usual one, in log price:
/// `exp(w · ln today + (1 − w) · ln usual)` with `w` = [`today_weight_at`].
pub fn toward_usual(today: Copper, usual: Copper, days: f64, sold: Option<f64>) -> Copper {
    if today <= 0 || usual <= 0 {
        return today.max(1);
    }
    let w = today_weight_at(days, sold);
    ((today as f64).ln() * w + (usual as f64).ln() * (1.0 - w)).exp().round().max(1.0) as Copper
}

/// The days a price that fell at one house alone is given to come back, and
/// the most it is counted on for, against today's ([`PriceBook::comeback_price`]).
pub const COMEBACK_DAYS: f64 = 3.0;
pub const COMEBACK_MOST: f64 = 2.0;
/// From here down (in logarithms: a fifth less) the whole world's price
/// fell: what stands under the usual one is no dump to wait out.
pub const WORLD_FELL: f64 = -0.223;

/// How far under the world's a house's price must be for its fall to be its
/// own.
pub const OWN_FELL: f64 = 0.05;

/// The share of a move only this house made that is still there a day on,
/// and from three days on ([`toward_world`]).
pub const OWN_LEFT: (f64, f64) = (0.59, 0.37);
/// How much of the units on sale against the usual ones (in logarithms, up
/// to [`OFFER_MOST`] either way) comes off the price days ahead.
pub const OFFER_PULL: f64 = 0.09;
const OFFER_MOST: f64 = 1.5;

/// The price expected `days` ahead when what the item did in the whole
/// world is known: `world`, the median over every house of `ln(today's
/// price / its usual one)`; `offer`, the units on sale here over the usual
/// ones.
///
/// A price away from its week comes back, but not whichever way it moved.
/// On 187,000 prices of 36 houses (December 2026, items that sell five a
/// day or more) what the whole world did stayed (it came back by −0.10 in a
/// day and −0.04 in three: not at all), while of the part only the house
/// made 41 % was gone in a day and 63 % in three, on the houses the figures
/// were fitted on as on the others, and for goods that sell five a day as
/// for those that sell thousands. The error of the price a day and three
/// days ahead is 4 % lower than [`toward_usual`]'s. Under [`THIN_SALES`] a
/// day nothing comes back in one day; in three it does as for the others.
pub fn toward_world(today: Copper, usual: Copper, world: f64, offer: Option<f64>, days: f64, sold: Option<f64>) -> Copper {
    if today <= 0 || usual <= 0 {
        return today.max(1);
    }
    let far = ((if days.is_finite() { days } else { 1.0 } - 1.0) / 2.0).clamp(0.0, 1.0);
    let thin = sold.is_some_and(|s| s.is_finite() && s < THIN_SALES);
    let (near, pull) = if thin { (1.0, OFFER_PULL * far) } else { (OWN_LEFT.0, OFFER_PULL) };
    let left = near + (OWN_LEFT.1 - near) * far;
    let own = (today as f64 / usual as f64).ln() - world;
    let more = offer.filter(|o| o.is_finite() && *o > 0.0).map_or(0.0, |o| o.ln().clamp(-OFFER_MOST, OFFER_MOST));
    (today as f64 * (-(1.0 - left) * own - pull * more).exp()).round().max(1.0) as Copper
}

/// The price a unit put on sale today is expected to fetch within `days`,
/// for an item with `sold` sales a day (`None`: not known):
/// today's price, or less when it stands above the usual one, since the
/// dearest prices of today are the ones that fall back (and a plan or a
/// trade that picks the dearest items picks those). A price under the
/// usual one is not raised: selling now means selling at today's. Never
/// above [`USUAL_CEILING`] times the usual price, as before. The trades,
/// bargains and liquidation values go through it ([`PriceBook::sell_price`]);
/// the production plan does not ([`PriceBook::craft_sale_price`]: the
/// decision test found it decides crafts worse). `capital backtest` scores
/// both.
pub fn expected_sale(today: Copper, usual: Option<Copper>, days: f64, sold: Option<f64>) -> Copper {
    match usual {
        Some(u) if u > 0 => held_to_usual(today.min(toward_usual(today, u, days, sold)).max(1), u),
        _ => today.max(1),
    }
}

/// Which price a decision counts a unit it will sell at. Each kind of
/// decision has its own, chosen by the decision test (`capital backtest
/// --decisions`), which switches them to compare one with the other.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum SaleRule {
    /// Today's price, held to [`USUAL_CEILING`] times the usual price: the
    /// rule of the crafts ([`PriceBook::craft_sale_price`]).
    #[default]
    TodayHeld,
    /// Today's price drawn toward the usual one when above it, held to the
    /// same ceiling ([`expected_sale`]): the rule of the trades, bargains
    /// and liquidation values ([`PriceBook::sell_price_within`]).
    ExpectedSale,
}

impl SaleRule {
    pub fn label(self) -> &'static str {
        match self {
            SaleRule::TodayHeld => "today's price held to 1.5x usual",
            SaleRule::ExpectedSale => "expected sale price (first wave)",
        }
    }

    /// The price of a unit worth `today` (by the sell strategy) sold within
    /// `days`, under this rule; `sold`: the item's sales a day, when known.
    pub fn price(self, today: Copper, usual: Option<Copper>, days: f64, sold: Option<f64>) -> Copper {
        match (self, usual) {
            (SaleRule::ExpectedSale, _) => expected_sale(today, usual, days, sold),
            (SaleRule::TodayHeld, Some(u)) if u > 0 => held_to_usual(today, u),
            (SaleRule::TodayHeld, _) => today.max(1),
        }
    }
}

/// How the expected sale price of an item is derived from its quote. Each
/// is then held to [`USUAL_CEILING`] times the item's usual price, when
/// one is known ([`PriceBook::usual`]).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum SellStrategy {
    /// `min(min_buyout − 1c, market_value)`: assumes we undercut the current
    /// cheapest auction but never price above the robust market value.
    #[default]
    Conservative,
    /// Undercut the current minimum by one copper.
    UndercutMin,
    /// Sell at the market value (patient seller).
    MarketValue,
}

/// [`PriceBook::first_price`] of a quote in hand.
pub fn first_price(q: &PriceQuote) -> Copper {
    if let Some(p) = crate::anomaly::first_seen(&q.depth, q.quantity, None, q.sold_per_day) {
        return p;
    }
    let near = q.min_buyout as f64 >= q.market_value as f64 * (1.0 - crate::anomaly::GAP_COMMODITY);
    if near && q.min_buyout > 0 { q.min_buyout } else { q.market_value.max(1) }
}

/// Where the acquisition price of an item came from.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PriceSource {
    /// Exact walk of the order book.
    OrderBook,
    /// Estimate from aggregated statistics (no depth available).
    Estimate,
    /// NPC vendor.
    Vendor,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Acquisition {
    pub total: Copper,
    pub unit: Copper,
    pub source: PriceSource,
}

/// Units listed within this share above a price stand with it: the next
/// undercut puts them under it, so they sell before a unit listed at that
/// price as often as after. auctionhouse.tk.gg's depth of the ask
/// (`depth5`, units within 5 % of the cheapest) is the same band.
pub const NEAR_PRICE: f64 = 0.05;

/// The units listed at the cheapest price and within [`NEAR_PRICE`] of it,
/// and all the units listed, from a house's latest overview
/// (auctionhouse.tk.gg): where the units on sale stand when the order book
/// itself is not known.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct NearAsk {
    pub ask: Copper,
    pub near: u64,
    pub listed: u64,
}

/// How the units on sale ahead of a new listing were read.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AheadBasis {
    /// The house's order book: the units at or under the price (within
    /// [`NEAR_PRICE`]).
    OrderBook,
    /// The house's overview: the units within [`NEAR_PRICE`] of the
    /// cheapest ask ([`NearAsk`]).
    NearAsk,
    /// Every unit listed: where they stand is not known (an upper bound).
    Listed,
}

impl AheadBasis {
    pub fn as_str(self) -> &'static str {
        match self {
            AheadBasis::OrderBook => "order_book",
            AheadBasis::NearAsk => "near_ask",
            AheadBasis::Listed => "listed",
        }
    }
}

#[derive(Clone, Debug)]
pub struct PriceBook {
    quotes: BTreeMap<ItemId, PriceQuote>,
    items: HashMap<ItemId, ItemInfo>,
    /// Where the units on sale stand, from the house's overview, for the
    /// items whose order book is not known.
    near_ask: HashMap<ItemId, NearAsk>,
    pub fees: FeeSchedule,
    pub sell_strategy: SellStrategy,
    pub taken_at: i64,
    /// What each item usually sold for at this house lately (the engine's
    /// median of the last days), for the items with enough history.
    usual: HashMap<ItemId, Copper>,
    /// The units each item usually has on sale here (the median of the days
    /// before: [`crate::moves::usual_units`]).
    usual_units: HashMap<ItemId, f64>,
    /// The items whose price level a hotfix changed lately, and when the
    /// new level started counting ([`crate::hotfix`]): their usual price is
    /// their own history's since then, or none.
    fresh: HashMap<ItemId, crate::Timestamp>,
    /// The items whose usual price is no level a fall can be told from: a
    /// market reset moved their week ([`crate::dip::settled`]).
    unsettled: HashSet<ItemId>,
    /// What each item's price did in every house of the world together, as
    /// `ln(today / usual)` ([`toward_world`]), for the items it is known of.
    world: HashMap<ItemId, f64>,
    /// The gear whose price counts several versions together
    /// ([`PriceBook::versioned`]).
    versioned: HashSet<ItemId>,
    /// The rule of the crafts ([`PriceBook::craft_sale_price`]) and the rule
    /// of the trades, bargains and liquidation values
    /// ([`PriceBook::sell_price_within`]). Only the decision test changes
    /// them.
    craft_rule: SaleRule,
    trade_rule: SaleRule,
    /// The player's own listings here (price a unit and units, by item):
    /// nobody can buy those back ([`PriceBook::to_buy`]).
    own: HashMap<ItemId, Vec<(Copper, u64)>>,
}

impl PriceBook {
    pub fn new(snapshot: &MarketSnapshot, items: &[ItemInfo], fees: FeeSchedule) -> PriceBook {
        PriceBook {
            quotes: snapshot.base_quotes().into_iter().map(|(k, v)| (k, v.clone())).collect(),
            items: items.iter().map(|i| (i.id, i.clone())).collect(),
            near_ask: HashMap::new(),
            fees,
            sell_strategy: SellStrategy::default(),
            taken_at: snapshot.taken_at,
            usual: HashMap::new(),
            usual_units: HashMap::new(),
            fresh: HashMap::new(),
            unsettled: HashSet::new(),
            world: HashMap::new(),
            versioned: if snapshot.source == crate::auctions::SourceKind::AddonScan {
                snapshot.quotes.iter().filter(|q| !q.is_base()).map(|q| q.item_id).collect()
            } else {
                HashSet::new()
            },
            craft_rule: SaleRule::TodayHeld,
            trade_rule: SaleRule::ExpectedSale,
            own: HashMap::new(),
        }
    }

    /// The same book with another rule for the crafts and for the trades:
    /// for the decision test, which compares them.
    pub fn with_rules(mut self, craft: SaleRule, trade: SaleRule) -> PriceBook {
        self.craft_rule = craft;
        self.trade_rule = trade;
        self
    }

    /// The usual prices of the items, from the house's own history.
    pub fn with_usual(mut self, usual: HashMap<ItemId, Copper>) -> PriceBook {
        self.usual = usual.into_iter().filter(|(_, p)| *p > 0).collect();
        self
    }

    /// The usual units on sale of the items, from the house's own history.
    pub fn with_usual_units(mut self, units: HashMap<ItemId, f64>) -> PriceBook {
        self.usual_units = units;
        self
    }

    /// The units an item usually has on sale here, when known.
    pub fn usual_units(&self, item: ItemId) -> Option<f64> {
        self.usual_units.get(&item).copied()
    }

    /// Its units on sale now against the usual ones, when known.
    pub fn offer(&self, item: ItemId) -> Option<crate::moves::Offer> {
        crate::moves::offer_against(self.quotes.get(&item)?.quantity, self.usual_units(item)?)
    }

    /// The items whose price level a hotfix changed within the usual
    /// price's window, with when the new level started counting
    /// ([`crate::hotfix::Regimes::fresh`]). The usual prices given
    /// ([`PriceBook::with_usual`]) must count only the days since.
    pub fn with_fresh(mut self, fresh: HashMap<ItemId, crate::Timestamp>) -> PriceBook {
        self.fresh = fresh;
        self
    }

    /// The items whose week a market reset moved ([`crate::dip::settled`]).
    pub fn with_unsettled(mut self, unsettled: HashSet<ItemId>) -> PriceBook {
        self.unsettled = unsettled;
        self
    }

    /// What the items' prices did in the whole world, read about when this
    /// house's prices were ([`toward_world`]).
    pub fn with_world_moves(mut self, world: HashMap<ItemId, f64>) -> PriceBook {
        self.world = world;
        self.world.retain(|_, w| w.is_finite());
        self
    }

    /// `ln(today / usual)` of the item in the world's median house, when
    /// known.
    pub fn world_move(&self, item: ItemId) -> Option<f64> {
        self.world.get(&item).copied()
    }

    /// Whether the item is gear on sale in several versions ("of the
    /// Bear"…) whose price here counts them all together: a scan made in
    /// game, which sums an item's listings. The cheapest is then another
    /// version's, so nothing is bought to resell on it. A house's own feed
    /// prices the plain copies alone.
    pub fn versioned(&self, item: ItemId) -> bool {
        self.versioned.contains(&item)
    }

    /// The item's usual price when it is a level a dump can be told from:
    /// this house's own recent history's, with no market reset in it, for
    /// an item that did not fall everywhere ([`WORLD_FELL`]: that does not
    /// come back). Never the region's nor the feed's day-old price
    /// ([`PriceBook::usual`]): a house cheaper than its region is no dump.
    pub fn level_price(&self, item: ItemId) -> Option<Copper> {
        self.settled_usual(item).filter(|_| self.world_move(item).map_or(true, |w| w > WORLD_FELL))
    }

    /// The usual price of this house's own history, with no market reset in
    /// it ([`crate::dip::settled`]).
    fn settled_usual(&self, item: ItemId) -> Option<Copper> {
        self.usual.get(&item).copied().filter(|_| !self.unsettled.contains(&item))
    }

    /// The price an item is expected to be back at within
    /// [`COMEBACK_DAYS`] days when it is cheap at this house alone: more
    /// than today's, never more than [`COMEBACK_MOST`] times it. `None`
    /// where that cannot be told: the world's price not known, no usual
    /// price of the house's own, a reset in its week, few sales, many more
    /// units on sale than usual (four in ten of those did not come back);
    /// and where the fall is not this house's own ([`OWN_FELL`] at least
    /// under where the world's price stands).
    pub fn comeback_price(&self, item: ItemId) -> Option<Copper> {
        let q = self.quotes.get(&item).filter(|q| q.market_value > 0)?;
        let there = self.settled_usual(item)? as f64 * self.world_move(item)?.exp();
        if q.market_value as f64 > there * (1.0 - OWN_FELL) {
            return None;
        }
        self.sold_per_day(item).filter(|s| *s >= THIN_SALES)?;
        self.offer(item).filter(|o| *o != crate::moves::Offer::More)?;
        let back = self.expected_price(item, COMEBACK_DAYS)?;
        (back > q.market_value).then(|| back.min(((q.market_value as f64) * COMEBACK_MOST).floor() as Copper))
    }

    /// The first real price a new listing of the item stands beside: the
    /// order book's, bait skipped ([`crate::anomaly::first_seen`]); without
    /// it the cheapest listing, unless it sits far under the market value
    /// (the addon's `G.Ask`).
    pub fn first_price(&self, item: ItemId) -> Option<Copper> {
        self.quotes.get(&item).map(first_price)
    }

    /// The price to hold to instead of following a dump of the item, once
    /// `expired` of the player's auctions of it ran out
    /// ([`crate::dip::hold_price`]); `None` to follow the market.
    pub fn held_price(&self, item: ItemId, expired: u32) -> Option<Copper> {
        crate::dip::hold_price(self.first_price(item)?, self.level_price(item)?, expired)
    }

    /// When the item's new price level started counting, for an item a
    /// hotfix moved within the usual price's window.
    pub fn fresh_since(&self, item: ItemId) -> Option<crate::Timestamp> {
        self.fresh.get(&item).copied()
    }

    /// What an item usually sells for here: its recent history's median;
    /// else the average price paid for it in the region lately (the feed's
    /// one price from sales, not asks); else, for an item whose price rose
    /// in the last day, the price it had a day ago (the feed's 24-hour
    /// change says it). `None` when none is known. An item a hotfix moved
    /// lately ([`PriceBook::with_fresh`]) has only its history's since:
    /// the feed's figures reach back before it.
    pub fn usual(&self, item: ItemId) -> Option<Copper> {
        if let Some(p) = self.usual.get(&item) {
            return Some(*p);
        }
        if self.fresh.contains_key(&item) {
            return None;
        }
        let q = self.quotes.get(&item)?;
        if let Some(paid) = q.avg_sale.filter(|p| *p > 0) {
            return Some(paid);
        }
        let change = q.change_24h.filter(|c| c.is_finite() && *c > 0.0)?;
        let before = (q.market_value.max(q.min_buyout) as f64 / (1.0 + change / 100.0)).round() as Copper;
        (before > 0).then_some(before)
    }

    pub fn with_strategy(mut self, s: SellStrategy) -> PriceBook {
        self.sell_strategy = s;
        self
    }

    /// Where the units on sale stand, from the house's latest overview.
    pub fn with_near_ask(mut self, near: HashMap<ItemId, NearAsk>) -> PriceBook {
        self.near_ask = near;
        self
    }

    /// The units on sale that a unit listed now at `price` waits behind:
    /// those at or under it, and those within [`NEAR_PRICE`] above it (the
    /// next undercut puts them under it). From the order book when it is
    /// known (all the units listed when every level kept is still within
    /// the band: the rest may be too); else from the house's overview, the
    /// units within 5 % of the cheapest ask when the price stands among
    /// them, none under them; else every unit listed, an upper bound.
    /// `None` without a quote.
    pub fn supply_ahead(&self, item: ItemId, price: Copper) -> Option<(u64, AheadBasis)> {
        let q = self.quotes.get(&item)?;
        let band = price.max(1) as f64 * (1.0 + NEAR_PRICE);
        if !q.depth.is_empty() {
            let within: u64 = q.depth.iter().filter(|l| l.price as f64 <= band).map(|l| l.quantity).sum();
            let kept: u64 = q.depth.iter().map(|l| l.quantity).sum();
            let all_within = q.depth.last().is_some_and(|l| l.price as f64 <= band);
            return Some((if all_within && kept < q.quantity { q.quantity } else { within }, AheadBasis::OrderBook));
        }
        if let Some(n) = self.near_ask.get(&item).filter(|n| n.ask > 0) {
            let ask = n.ask as f64;
            return Some(if band < ask {
                (0, AheadBasis::NearAsk)
            } else if price as f64 <= ask * (1.0 + NEAR_PRICE) {
                (n.near, AheadBasis::NearAsk)
            } else {
                // Above the band of the ask: how many stand between is not
                // known.
                (n.listed.max(n.near), AheadBasis::Listed)
            });
        }
        Some((q.quantity, AheadBasis::Listed))
    }

    /// The units a buyer takes before ours at `price`: those cheaper, half
    /// of those at the same price, and half of those past the levels known
    /// when the price is over them all. Where only the lowest price is known,
    /// it is one unit's, and the others stand past it. The addon's `G.Front`
    /// (`fixtures/parity.lua` `front`).
    pub fn front(&self, item: ItemId, price: Copper) -> f64 {
        let Some(q) = self.quotes.get(&item) else { return 0.0 };
        if q.depth.is_empty() {
            return match price.cmp(&q.min_buyout) {
                _ if q.min_buyout <= 0 || q.quantity == 0 => 0.0,
                std::cmp::Ordering::Less => 0.0,
                std::cmp::Ordering::Equal => 0.5,
                std::cmp::Ordering::Greater => (q.quantity as f64 + 1.0) / 2.0,
            };
        }
        let known: u64 = q.depth.iter().map(|l| l.quantity).sum();
        let before: f64 = q.depth.iter().map(|l| l.quantity as f64 * if l.price < price { 1.0 } else if l.price == price { 0.5 } else { 0.0 }).sum();
        let past = q.depth.last().is_some_and(|l| l.price < price);
        before + if past { q.quantity.saturating_sub(known) as f64 / 2.0 } else { 0.0 }
    }

    /// The player's own listings in this house (price a unit and units).
    pub fn with_own(mut self, own: HashMap<ItemId, Vec<(Copper, u64)>>) -> PriceBook {
        self.own = own;
        self
    }

    /// The quote as this player can buy it: without its own listings, which
    /// the game does not let it buy. Where all that is known on sale is its
    /// own, the units left stand at the market value (no lower price is
    /// known); with none left, nothing is on sale (a price of 0). A listing
    /// the prices do not show (posted since) takes nothing away.
    pub fn to_buy(&self, item: ItemId) -> Option<Cow<'_, PriceQuote>> {
        let q = self.quotes.get(&item)?;
        let Some(own) = self.own.get(&item) else { return Some(Cow::Borrowed(q)) };
        let deepest = q.depth.last().map_or(q.min_buyout, |l| l.price);
        let mut left = q.clone();
        for (price, n) in own {
            // At a price the book shows, or past the depth it keeps.
            let shown = match left.depth.iter_mut().find(|l| l.price == *price) {
                Some(level) => {
                    let n = level.quantity.min(*n);
                    level.quantity -= n;
                    n
                }
                None if *price > deepest || q.depth.is_empty() && *price == deepest => *n,
                None => 0,
            };
            left.quantity = left.quantity.saturating_sub(shown);
        }
        left.depth.retain(|l| l.quantity > 0);
        if left.quantity == 0 {
            left.min_buyout = 0;
        } else if let Some(first) = left.depth.first() {
            left.min_buyout = first.price;
        } else if own.iter().any(|(p, _)| *p == q.min_buyout) {
            left.min_buyout = q.market_value.max(q.min_buyout);
        }
        Some(Cow::Owned(left))
    }

    pub fn quote(&self, item: ItemId) -> Option<&PriceQuote> {
        self.quotes.get(&item)
    }

    pub fn item(&self, item: ItemId) -> Option<&ItemInfo> {
        self.items.get(&item)
    }

    pub fn name(&self, item: ItemId) -> String {
        self.items
            .get(&item)
            .map(|i| i.name.clone())
            .unwrap_or_else(|| format!("Item #{item}"))
    }

    pub fn quotes(&self) -> impl Iterator<Item = &PriceQuote> {
        self.quotes.values()
    }

    /// The most to pay for a unit of the item here ([`dearest`] of its
    /// usual price); `None` when no usual price is known.
    pub fn most_to_pay(&self, item: ItemId) -> Option<Copper> {
        self.usual(item).filter(|u| *u > 0).map(dearest)
    }

    /// The units of a quote on sale at no more than [`PriceBook::most_to_pay`],
    /// and the dearest price known among them (0 when there is none).
    pub fn payable(&self, q: &PriceQuote) -> (u64, Copper) {
        let most = self.most_to_pay(q.item_id).unwrap_or(Copper::MAX);
        if q.depth.is_empty() {
            let price = q.min_buyout.max(q.market_value);
            return if price <= most { (q.quantity, price) } else { (0, 0) };
        }
        let within = q.depth.iter().take_while(|l| l.price <= most);
        let (levels, units, last) = within.fold((0, 0, 0), |(k, n, _), l| (k + 1, n + l.quantity, l.price));
        // (The kept depth is truncated: the rest stands past its last level.)
        (if levels == q.depth.len() { units.max(q.quantity) } else { units }, last)
    }

    /// Cheapest way to obtain `quantity` units: NPC vendor if the item is
    /// sold by one, otherwise the auction house (exact order book walk when
    /// depth is known, else `quantity × max(min, market value)`), units over
    /// [`PriceBook::most_to_pay`] left out.
    /// `None` when the item cannot be bought in that quantity.
    pub fn acquire(&self, item: ItemId, quantity: u64) -> Option<Acquisition> {
        if quantity == 0 {
            return Some(Acquisition { total: 0, unit: 0, source: PriceSource::Estimate });
        }
        let vendor = self.items.get(&item).and_then(|i| i.vendor_price());
        let ah = self.to_buy(item).filter(|q| self.payable(q).0 >= quantity).and_then(|q| {
            if !q.depth.is_empty() {
                let depth_units: u64 = q.depth.iter().map(|l| l.quantity).sum();
                if let Some(total) = cost_to_buy(&q.depth, quantity) {
                    return Some((total, PriceSource::OrderBook));
                }
                // The kept depth is truncated; beyond it fall back to the
                // estimate, but only if the book itself is deep enough.
                if q.quantity >= quantity && depth_units < q.quantity {
                    let known = cost_to_buy(&q.depth, depth_units).unwrap_or(0);
                    let last = q.depth.last().map(|l| l.price).unwrap_or(q.market_value);
                    let rest = times(last.max(q.market_value), quantity - depth_units);
                    return Some((known.saturating_add(rest), PriceSource::Estimate));
                }
                return None;
            }
            if q.quantity < quantity || q.min_buyout <= 0 {
                return None;
            }
            Some((times(q.min_buyout.max(q.market_value), quantity), PriceSource::Estimate))
        });
        let best = match (vendor, ah) {
            (Some(v), Some((a, src))) => {
                let vt = times(v, quantity);
                if vt <= a { (vt, PriceSource::Vendor) } else { (a, src) }
            }
            (Some(v), None) => (times(v, quantity), PriceSource::Vendor),
            (None, Some((a, src))) => (a, src),
            (None, None) => return None,
        };
        Some(Acquisition {
            total: best.0,
            unit: (best.0 as f64 / quantity as f64).round() as Copper,
            source: best.1,
        })
    }

    /// Today's price of a unit put on sale now, by the strategy, before
    /// any rule about the usual price.
    fn todays_price(&self, q: &PriceQuote) -> Copper {
        self.priced_at(q.market_value, q.min_buyout)
    }

    /// What the strategy prices a unit at beside this market value and this
    /// cheapest listing.
    pub fn priced_at(&self, market_value: Copper, min_buyout: Copper) -> Copper {
        let undercut = (min_buyout - 1).max(1);
        match self.sell_strategy {
            SellStrategy::Conservative => undercut.min(market_value.max(1)),
            SellStrategy::UndercutMin => undercut,
            SellStrategy::MarketValue => market_value.max(1),
        }
    }

    /// What the production plan counts a product at: today's price (by the
    /// strategy), held to [`USUAL_CEILING`] times the usual price, and not
    /// the expected sale price of [`PriceBook::sell_price`]. Used by every
    /// craft decision: the craft evaluations (plan, recipe offers, the
    /// stock's craft advice), the owned materials a craft uses up and the
    /// path to 300.
    ///
    /// Why not the expected sale price: replaying the plan day by day on a
    /// month of real prices of two houses (`capital backtest --decisions
    /// craft`), counting products at the expected sale price left out
    /// batches that paid on paper, mostly consumables in the weeks before a
    /// raid opening, and the plan realised 6 to 11 g a day less, with 95 %
    /// intervals that exclude zero, in both readings of what a unit fetched.
    /// A batch with a thin margin and demand it can count on is worth
    /// making, and its materials' price moves with its product's, so
    /// drawing one leg of the margin down undercounts it. The ceiling stays:
    /// a lone auction far above the usual price says what one seller asks,
    /// not what the item sells for (the house's only Elixir of Fire Power
    /// listed at 1g 11s, when it sells for 72c, is no 1g of profit a
    /// craft).
    pub fn craft_sale_price(&self, item: ItemId) -> Option<Copper> {
        let q = self.quotes.get(&item)?;
        Some(self.craft_rule.price(self.todays_price(q), self.usual(item), 1.0, self.sold_per_day(item)))
    }

    /// What `quantity` units of a craft's product bring at auction, by
    /// [`PriceBook::craft_sale_price`]: after the cut and the deposits
    /// expected to be lost on listings that expire.
    pub fn net_craft_value(&self, item: ItemId, quantity: u64) -> Option<Copper> {
        let net = self.fees.net_of_cut(self.craft_sale_price(item)?);
        Some(net.saturating_mul(quantity as Copper) - self.expected_deposit_loss(item, quantity))
    }

    /// Expected gross sale price for one unit put on sale now, before the
    /// auction house cut: [`PriceBook::sell_price_within`] a day.
    pub fn sell_price(&self, item: ItemId) -> Option<Copper> {
        self.sell_price_within(item, 1.0)
    }

    /// Expected gross sale price for one unit sold within `days`, before
    /// the cut: today's price by the strategy, drawn toward the usual price
    /// when above it ([`expected_sale`]), never above [`USUAL_CEILING`]
    /// times the usual price. For the decisions that live on a price
    /// staying up until the goods sell: trades carried between houses,
    /// bargains bought to resell, and what goods are worth sold off (the
    /// portfolio's liquidation value, the stock's sell advice, rewards
    /// worth selling). On real prices it took off most of the trades to the
    /// faction houses that lost on paper (from 21-23 % of them to 12-14 %)
    /// at the same total gold (`capital backtest --decisions carry`). Crafts
    /// count [`PriceBook::craft_sale_price`] instead.
    pub fn sell_price_within(&self, item: ItemId, days: f64) -> Option<Copper> {
        let q = self.quotes.get(&item)?;
        let (today, usual) = (self.todays_price(q), self.usual(item));
        // Once the world moved it, the usual price is no longer the week's:
        // neither drawn back to it nor held under it.
        if let (SaleRule::ExpectedSale, Some(w), Some(u)) = (self.trade_rule, self.world_move(item), usual.filter(|u| *u > 0)) {
            let now = ((u as f64) * w.exp()).round().max(1.0) as Copper;
            return Some(held_to_usual(today.min(self.drawn(q, today, u, days)).max(1), now));
        }
        Some(self.trade_rule.price(today, usual, days, self.sold_per_day(item)))
    }

    /// The price a unit is listed at today: today's price (by the
    /// strategy) held to the usual ceiling, whatever a rule counts on it
    /// fetching. What "never more than asked" holds a sale to.
    pub fn list_price(&self, item: ItemId) -> Option<Copper> {
        let q = self.quotes.get(&item)?;
        Some(SaleRule::TodayHeld.price(self.todays_price(q), self.usual(item), 1.0, None))
    }

    /// What the item's market value is expected to be `days` from now,
    /// drawn both ways toward the usual price ([`toward_usual`]), or, when
    /// the world's move is known, toward where the usual price is once the
    /// world moved it ([`toward_world`]): the answer to "is it worth
    /// waiting?", shown as it is. `None` without a quote; today's value
    /// without a usual price.
    pub fn expected_price(&self, item: ItemId, days: f64) -> Option<Copper> {
        let q = self.quotes.get(&item)?;
        let today = q.market_value.max(1);
        Some(match self.usual(item) {
            Some(u) => self.drawn(q, today, u, days),
            None => today,
        })
    }

    /// `today`, a price of the item of `q`, drawn toward its usual one `u`.
    fn drawn(&self, q: &PriceQuote, today: Copper, u: Copper, days: f64) -> Copper {
        let sold = self.sold_per_day(q.item_id);
        match self.world_move(q.item_id) {
            Some(w) => toward_world(today, u, w, self.usual_units(q.item_id).filter(|n| *n > 0.0).map(|n| q.quantity as f64 / n), days, sold),
            None => toward_usual(today, u, days, sold),
        }
    }

    /// Whether today's sale price of an item stands above what it usually
    /// sells for (and is held down to it).
    pub fn above_usual(&self, item: ItemId) -> bool {
        let Some(q) = self.quotes.get(&item) else { return false };
        let Some(usual) = self.usual(item) else { return false };
        q.min_buyout.min(q.market_value.max(1)) as f64 > usual as f64 * USUAL_CEILING
    }

    /// Net proceeds for one unit after the cut.
    pub fn net_sell_price(&self, item: ItemId) -> Option<Copper> {
        self.sell_price(item).map(|p| self.fees.net_of_cut(p))
    }

    /// Deposits expected to be lost selling `quantity` units at auction: long
    /// auctions, listed again when they expire, up to
    /// [`crate::fees::MAX_LISTINGS`] times, at the lot's chance of selling
    /// ([`PriceBook::sell_through`]).
    pub fn expected_deposit_loss(&self, item: ItemId, quantity: u64) -> Copper {
        let vendor = self.items.get(&item).and_then(|i| i.vendor_sell);
        self.fees.expected_deposit_loss(vendor, quantity, crate::fees::AuctionDuration::Long, self.sell_through(item, quantity))
    }

    /// What selling `quantity` units at auction is expected to bring: the
    /// expected sale price after the cut, less the deposits expected to be
    /// lost on listings that expire. How goods are valued sold off (the
    /// stock's sell advice, the portfolio); crafts count
    /// [`PriceBook::net_craft_value`], and bargains and trades the same
    /// deposits in their own sums.
    pub fn net_sale_value(&self, item: ItemId, quantity: u64) -> Option<Copper> {
        let net = self.net_sell_price(item)?;
        Some(net.saturating_mul(quantity as Copper) - self.expected_deposit_loss(item, quantity))
    }

    /// What one owned unit a craft uses up is worth to it: what selling it
    /// would net at the craft rule's price ([`PriceBook::net_craft_value`]:
    /// both legs of a craft's margin at today's price), or what it would
    /// cost to buy if it cannot be sold. A unit a vendor sells is never
    /// worth more than the vendor's price: it can be bought back there.
    pub fn craft_material_value(&self, item: ItemId) -> Option<Copper> {
        let value = self.net_craft_value(item, 1).or_else(|| self.acquire(item, 1).map(|a| a.unit));
        match (value, self.items.get(&item).and_then(|i| i.vendor_price())) {
            (Some(v), Some(vendor)) => Some(v.min(vendor)),
            (v, vendor) => v.or(vendor),
        }
    }

    /// Estimated units sold per day, if any source provides it.
    pub fn sold_per_day(&self, item: ItemId) -> Option<f64> {
        self.quotes.get(&item).and_then(|q| q.sold_per_day).filter(|v| v.is_finite() && *v >= 0.0)
    }

    /// The chance that a unit of a lot of `quantity` sells within a day's
    /// listing: as often as real auctions did ([`crate::liquidity::lot_sells`]),
    /// from the item's sales a day. Without them, the share of the listings
    /// that sell when the feed says it (`sale_rate`), else an even chance.
    pub fn sell_through(&self, item: ItemId, quantity: u64) -> f64 {
        if let Some(sold) = self.sold_per_day(item) {
            return crate::liquidity::lot_sells(quantity, sold);
        }
        self.quotes.get(&item).and_then(|q| q.sale_rate).filter(|r| r.is_finite() && *r >= 0.0).map_or(0.5, |r| r.clamp(0.05, 0.95))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auctions::{PriceLevel, SourceKind};
    use crate::market::{House, MarketKey, Region};

    fn quote(item: ItemId, min: Copper, mv: Copper, qty: u64) -> PriceQuote {
        PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: min,
            market_value: mv,
            median: mv,
            quantity: qty,
            auctions: 1,
            sold_per_day: Some(100.0),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: vec![],
        }
    }

    fn book(quotes: Vec<PriceQuote>, items: Vec<ItemInfo>) -> PriceBook {
        let s = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 0,
            quotes,
        };
        PriceBook::new(&s, &items, FeeSchedule::FACTION)
    }

    #[test]
    fn acquisition_prefers_vendor_when_cheaper() {
        let mut vial = ItemInfo::named(3371, "Empty Vial");
        vial.sold_by_vendor = true;
        vial.vendor_buy = Some(4);
        let b = book(vec![quote(3371, 10, 12, 100)], vec![vial]);
        let a = b.acquire(3371, 10).unwrap();
        assert_eq!(a.total, 40);
        assert_eq!(a.source, PriceSource::Vendor);
    }

    #[test]
    fn owned_vendor_reagents_are_worth_at_most_the_vendor_price() {
        // Vials sell for 30c at auction but a vendor sells them for 4c: one
        // in the bank is worth 4c to a craft, not 30c.
        let mut vial = ItemInfo::named(3371, "Empty Vial");
        vial.vendor_buy = Some(4);
        vial.sold_by_vendor = true;
        let b = book(vec![quote(3371, 30, 30, 500)], vec![vial]);
        assert_eq!(b.craft_material_value(3371), Some(4));
        let b = book(vec![quote(1, 30, 30, 500)], vec![]);
        assert!(b.craft_material_value(1).unwrap() > 4, "no vendor: what selling nets");
    }

    #[test]
    fn acquisition_walks_depth() {
        let mut q = quote(1, 10, 12, 10);
        q.depth = vec![PriceLevel { price: 10, quantity: 5 }, PriceLevel { price: 20, quantity: 5 }];
        let b = book(vec![q], vec![]);
        assert_eq!(b.acquire(1, 7).unwrap().total, 90);
        assert_eq!(b.acquire(1, 7).unwrap().source, PriceSource::OrderBook);
        assert!(b.acquire(1, 11).is_none());
    }

    #[test]
    fn acquisition_without_depth_is_conservative() {
        let b = book(vec![quote(1, 10, 12, 10)], vec![]);
        assert_eq!(b.acquire(1, 5).unwrap().total, 60);
        assert!(b.acquire(1, 50).is_none());
        assert!(b.acquire(2, 1).is_none());
    }

    #[test]
    fn sell_price_strategies() {
        let b = book(vec![quote(1, 100, 90, 10), quote(2, 100, 150, 10)], vec![]);
        assert_eq!(b.sell_price(1), Some(90));
        assert_eq!(b.sell_price(2), Some(99));
        assert_eq!(b.net_sell_price(2), Some(95));
        let b = b.with_strategy(SellStrategy::MarketValue);
        assert_eq!(b.sell_price(2), Some(150));
    }

    #[test]
    fn a_lone_listing_far_above_the_usual_price_is_not_the_sale_price() {
        // The house's only Elixir of Fire Power: 40 at 1g 10s 99c, when it
        // sold for about 72c all week (seen live on 8 December 2026).
        let mut q = quote(6373, 11_099, 11_099, 40);
        q.change_24h = Some(21_662.7);
        let b = book(vec![q.clone()], vec![]);
        assert_eq!(b.usual(6373), Some(51), "a day ago, from the 24-hour change");
        assert_eq!(b.sell_price(6373), Some(77));
        assert!(b.above_usual(6373));
        let b = b.with_usual(HashMap::from([(6373, 72)]));
        assert_eq!(b.usual(6373), Some(72), "the house's own history first");
        assert_eq!(b.sell_price(6373), Some(108));
        assert_eq!(b.net_sell_price(6373), Some(103));
        // Within half again the usual price, today's price is drawn half-way
        // to it in log price (√(99 × 80) ≈ 89), a third of the way within
        // three days; under the usual price it stands.
        let b = book(vec![quote(1, 100, 100, 10)], vec![]).with_usual(HashMap::from([(1, 80)]));
        assert_eq!(b.sell_price(1), Some(89));
        assert_eq!(b.sell_price_within(1, 3.0), Some(86));
        assert_eq!(b.expected_price(1, 1.0), Some(89));
        assert!(!b.above_usual(1));
        let b = book(vec![quote(1, 100, 100, 10)], vec![]).with_usual(HashMap::from([(1, 150)]));
        assert_eq!(b.sell_price(1), Some(99), "selling now is selling at today's price");
        assert_eq!(b.expected_price(1, 1.0), Some(122), "but waiting is expected to pay");
        // A price that fell, or no history at all, changes nothing.
        let mut q = quote(2, 100, 100, 10);
        q.change_24h = Some(-40.0);
        assert_eq!(book(vec![q], vec![]).sell_price(2), Some(99));
        assert_eq!(book(vec![quote(3, 100, 100, 10)], vec![]).usual(3), None);
    }

    #[test]
    fn the_expected_sale_price_is_drawn_toward_the_usual_one() {
        assert_eq!(today_weight(0.5), 0.5);
        assert!((today_weight(2.0) - 0.425).abs() < 1e-12);
        assert_eq!(today_weight(7.0), 0.35);
        assert_eq!(toward_usual(400, 100, 1.0, None), 200);
        assert_eq!(toward_usual(400, 100, 3.0, None), 162);
        // Half-way, held to half again the usual price above 2.25 times it.
        assert_eq!(expected_sale(400, Some(100), 1.0, None), 150);
        assert_eq!(expected_sale(200, Some(100), 1.0, None), 141);
        assert_eq!(expected_sale(50, Some(100), 1.0, None), 50);
        assert_eq!(expected_sale(50, None, 1.0, None), 50);
        assert_eq!(expected_sale(0, Some(100), 1.0, None), 1);
    }

    #[test]
    fn a_price_that_sells_seldom_stays_a_day() {
        // Under five sales a day nothing pulls it back in one.
        assert_eq!(today_weight_at(1.0, Some(4.9)), 1.0);
        assert_eq!(today_weight_at(1.0, Some(5.0)), 0.5);
        assert_eq!(today_weight_at(1.0, None), 0.5, "sales not known: as any item");
        assert!((today_weight_at(2.0, Some(1.0)) - 0.675).abs() < 1e-12);
        assert_eq!(today_weight_at(3.0, Some(1.0)), today_weight(3.0));
        assert_eq!(today_weight_at(9.0, Some(0.0)), today_weight(9.0));
        assert_eq!(expected_sale(120, Some(100), 1.0, Some(2.0)), 120);
        assert_eq!(expected_sale(400, Some(100), 1.0, Some(2.0)), 150, "never above half again the usual price");
        let mut q = quote(1, 100, 100, 10);
        q.sold_per_day = Some(3.0);
        let b = book(vec![q], vec![]).with_usual(HashMap::from([(1, 80)]));
        assert_eq!(b.expected_price(1, 1.0), Some(100));
        assert_eq!(b.expected_price(1, 3.0), Some(86));
        assert_eq!(b.sell_price(1), Some(99));
    }

    #[test]
    fn what_one_house_did_alone_goes_and_what_the_world_did_stays() {
        // Down to 60 from 100 here alone: 41 % of the fall gone in a day,
        // 63 % in three.
        assert_eq!(toward_world(60, 100, 0.0, None, 1.0, Some(50.0)), 74);
        assert_eq!(toward_world(60, 100, 0.0, None, 3.0, Some(50.0)), 83);
        assert_eq!(toward_world(60, 100, 0.0, None, 9.0, Some(50.0)), 83, "from three days on");
        // Down everywhere: it stays there.
        let fell = (0.6f64).ln();
        assert_eq!(toward_world(60, 100, fell, None, 3.0, Some(50.0)), 60);
        // Up everywhere and no more here: up it stays.
        assert_eq!(toward_world(200, 100, (2.0f64).ln(), None, 3.0, Some(50.0)), 200);
        // Still here while the world went up: it follows.
        assert_eq!(toward_world(100, 100, (1.5f64).ln(), None, 3.0, Some(50.0)), 129);
        // Twice the usual units on sale weigh on it, half of them lift it.
        assert_eq!(toward_world(1_000, 1_000, 0.0, Some(2.0), 1.0, Some(50.0)), 940);
        assert_eq!(toward_world(1_000, 1_000, 0.0, Some(0.5), 1.0, Some(50.0)), 1_064);
        // Of thin goods nothing comes back in one day; in three, as others.
        assert_eq!(toward_world(60, 100, 0.0, Some(0.5), 1.0, Some(2.0)), 60);
        assert_eq!(toward_world(60, 100, 0.0, None, 3.0, Some(2.0)), 83);
        assert_eq!(toward_world(0, 100, 0.0, None, 3.0, None), 1);
    }

    #[test]
    fn a_book_that_knows_the_worlds_prices() {
        let moves = |w: f64| HashMap::from([(1, w)]);
        let at = |today: i64, units: u64| book(vec![PriceQuote { sold_per_day: Some(50.0), ..quote(1, today, today, units) }], vec![]).with_usual(HashMap::from([(1, 1_000)])).with_usual_units(HashMap::from([(1, 100.0)]));
        // A fall here alone comes back; to twice today's price at most.
        let b = at(600, 100).with_world_moves(moves(0.0));
        assert_eq!((b.comeback_price(1), b.expected_price(1, 3.0), b.level_price(1)), (Some(828), Some(828), Some(1_000)));
        assert_eq!(b.sell_price(1), Some(599), "selling now is selling at today's price");
        assert_eq!(at(200, 100).with_world_moves(moves(0.0)).comeback_price(1), Some(400));
        // Not without the world's prices, nor when the world fell too: that
        // is no dump to wait out either.
        assert_eq!((at(600, 100).comeback_price(1), at(600, 100).level_price(1)), (None, Some(1_000)));
        let fell = at(600, 100).with_world_moves(moves(-0.5));
        assert_eq!((fell.comeback_price(1), fell.level_price(1)), (None, None));
        assert_eq!(at(590, 100).with_world_moves(moves(-0.5)).comeback_price(1), None, "two in a hundred under the world's: no fall of its own");
        // Nor after a reset, with many more on sale than usual, or unknown.
        assert_eq!(b.clone().with_unsettled(HashSet::from([1])).comeback_price(1), None);
        assert_eq!(at(600, 200).with_world_moves(moves(0.0)).comeback_price(1), None);
        assert_eq!(b.clone().with_usual_units(HashMap::new()).comeback_price(1), None);
        // Up everywhere: the sale price stands with the world's, no longer
        // drawn back to the week's nor held under half again it.
        let up = at(2_000, 100).with_world_moves(moves((2.0f64).ln()));
        assert_eq!(up.sell_price(1), Some(1_999));
        assert_eq!(at(2_000, 100).sell_price(1), Some(1_414));
        assert!(b.with_world_moves(HashMap::from([(1, f64::NAN)])).world_move(1).is_none());
    }

    #[test]
    fn the_units_a_new_listing_waits_behind() {
        // Every unit listed, without a book: where they stand is not known.
        let b = book(vec![quote(1, 100, 100, 319)], vec![]);
        assert_eq!(b.supply_ahead(1, 99), Some((319, AheadBasis::Listed)));
        assert_eq!(b.supply_ahead(2, 99), None);
        // With the order book: the units at or under the price, and within
        // 5 % above it (105 for 100, so not the 120s).
        let mut q = quote(1, 100, 100, 60);
        q.depth = vec![PriceLevel { price: 100, quantity: 10 }, PriceLevel { price: 104, quantity: 5 }, PriceLevel { price: 120, quantity: 45 }];
        let b = book(vec![q.clone()], vec![]);
        assert_eq!(b.supply_ahead(1, 100), Some((15, AheadBasis::OrderBook)));
        assert_eq!(b.supply_ahead(1, 80), Some((0, AheadBasis::OrderBook)));
        // Every level kept still within the band: the rest may be too.
        q.quantity = 500;
        assert_eq!(book(vec![q], vec![]).supply_ahead(1, 200), Some((500, AheadBasis::OrderBook)));
        // From the house's overview: the units within 5 % of the ask when
        // the price stands among them, none under them, every unit above.
        let b = book(vec![quote(1, 100, 100, 319)], vec![]).with_near_ask(HashMap::from([(1, NearAsk { ask: 100, near: 75, listed: 319 })]));
        assert_eq!(b.supply_ahead(1, 99), Some((75, AheadBasis::NearAsk)));
        assert_eq!(b.supply_ahead(1, 105), Some((75, AheadBasis::NearAsk)));
        assert_eq!(b.supply_ahead(1, 90), Some((0, AheadBasis::NearAsk)));
        assert_eq!(b.supply_ahead(1, 150), Some((319, AheadBasis::Listed)));
    }

    #[test]
    fn a_listing_sells_as_often_as_real_ones_did() {
        // 100 sold a day, ten units: 70 in 100 whatever stands on sale; one
        // unit counts with the usual lot, a tenth of a day's sales.
        let b = book(vec![quote(1, 10, 10, 900), quote(2, 10, 10, 1)], vec![]);
        assert!((b.sell_through(1, 10) - 0.7008).abs() < 1e-3, "{}", b.sell_through(1, 10));
        assert_eq!(b.sell_through(1, 1), b.sell_through(1, 10));
        assert_eq!(b.sell_through(1, 10), b.sell_through(2, 10));
        assert!(b.sell_through(1, 100) < b.sell_through(1, 10));
        assert_eq!(b.sell_through(42, 1), 0.5, "sales not known");
    }

    #[test]
    fn the_feeds_share_of_listings_sold_stands_in_for_sales_not_known() {
        let mut q = quote(1, 100, 100, 900);
        q.sale_rate = Some(0.32);
        assert_eq!(book(vec![q.clone()], vec![]).sell_through(1, 1), crate::liquidity::lot_sells(1, 100.0), "the sales a day come first");
        q.sold_per_day = None;
        assert_eq!(book(vec![q.clone()], vec![]).sell_through(1, 1), 0.32);
        q.sale_rate = Some(0.0);
        assert_eq!(book(vec![q.clone()], vec![]).sell_through(1, 1), 0.05);
        q.sold_per_day = Some(0.0);
        assert_eq!(book(vec![q.clone()], vec![]).sell_through(1, 1), 0.05, "known not to sell");
        // With no history here, the region's average price paid is the
        // usual price: a listing at three times it sells at most at half
        // again it.
        let mut q = quote(2, 300, 300, 10);
        q.avg_sale = Some(100);
        q.change_24h = Some(50.0);
        let b = book(vec![q], vec![]);
        assert_eq!(b.usual(2), Some(100), "a price paid before a price asked a day ago");
        assert_eq!(b.sell_price(2), Some(150));
        assert_eq!(b.clone().with_usual(HashMap::from([(2, 280)])).usual(2), Some(280), "the house's own history first");
        // A hotfix moved it lately: its own days since, or nothing (the
        // feed's figures reach back before the hotfix).
        let moved = b.clone().with_fresh(HashMap::from([(2, 1_797_552_000)]));
        assert_eq!(moved.usual(2), None);
        assert_eq!(moved.fresh_since(2), Some(1_797_552_000));
        assert_eq!(moved.with_usual(HashMap::from([(2, 90)])).usual(2), Some(90));
    }
}
