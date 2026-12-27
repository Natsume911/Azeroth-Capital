//! Cross-market intelligence: the auction houses of one region and ruleset
//! compared, and the trades between them a character can really make.
//!
//! What the game allows (WoW Forever, client data and Blizzard's texts):
//!
//! * each region and ruleset has three houses: Alliance, Horde and the
//!   neutral Blackwater house (Booty Bay, Gadgetzan, Everlook). Rulesets
//!   and regions are separate economies: nothing here compares them as if
//!   goods could move between them;
//! * a character trades at its own faction's house and at Blackwater, never
//!   at the other faction's. So one character can carry goods between its
//!   house and Blackwater; reaching the other faction's house takes a
//!   second character of that faction and a hand-off through a Blackwater
//!   listing, which costs Blackwater's cut and can be bought by anyone;
//! * a faction house takes 5 % of a sale, Blackwater 15 %; the deposit is
//!   a share of the merchant price (five times as much at Blackwater),
//!   returned on a sale and lost otherwise.
//!
//! Every figure is worked out from the houses' own listings and history:
//!
//! * **buying** `n` units costs what walking up the order book costs when
//!   the book is known; otherwise the price is the market value (the mean
//!   of the cheapest part of the listings), and no more than that cheap
//!   part ([`CHEAP_SHARE`] of the units listed) is taken to be buyable at
//!   it. The lowest price alone is never the price of a quantity;
//! * **selling** nets the listing price less the house's cut; the units a
//!   day the player can expect to sell are a share of the house's sales,
//!   and that sets how many to bring and how long they take;
//! * **sales a day** say where they come from ([`SalesSource`]): measured
//!   at that very house, the region's average for a house, or that average
//!   scaled to a small house's supply. The two scores below never mix:
//!   [`liquidity_score`] says how fast an item turns over, and
//!   [`confidence_score`] how far the data behind it can be trusted.

use std::sync::Arc;
use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use crate::fees::AuctionDuration;
use crate::market::House;
use crate::money::{times, Copper};
use crate::pricing::{PriceBook, PriceSource};
use crate::trading::FlipOpportunity;
use crate::ItemId;

/// Share of the listed units taken to be on sale around the market value
/// when the order book is not known (the market value is the mean of the
/// cheapest part of the listings).
pub const CHEAP_SHARE: f64 = 0.15;
/// Quantities at which the cost of buying is shown.
pub const BUY_SIZES: [u64; 4] = [1, 10, 50, 200];
/// A destination price this many times its own month's median is a spike.
pub const SPIKE: f64 = 2.0;
/// A destination price this many times the region's average price paid is
/// an ask, not the market (on real data 5 to 23 % of the items, by sales a
/// day, stood there; the gap below it is the feed's lag in a rising week).
pub const ABOVE_SALES: f64 = 3.0;
/// Prices older than this are compared, never acted on: a trade that rests
/// on them is speculative and stays out of the plan of your gold, since the
/// book has had hours to move (an hourly feed is at most an hour or two old).
pub const EXECUTABLE_AGE_SECS: i64 = 6 * 3_600;
/// Sales a day under which an item's listings are asking prices, not goods
/// that trade (once a week).
const DORMANT_SOLD_PER_DAY: f64 = 1.0 / 7.0;
/// A price this many times away from the item's other prices (the other
/// houses, its own history) is not taken as the market.
const OUTLIER_FACTOR: f64 = 4.0;

/// Where the sales a day of a house come from.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SalesSource {
    /// Seen selling at this very house (scans of its listings compared).
    Measured,
    /// The region's average for a house, from the price source (sized to
    /// this house by its listings when the sizes of the houses are known).
    Regional,
    /// That average scaled to this house's share of the supply: an estimate.
    Scaled,
    None,
}

/// Whether a character can trade at a house.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Access {
    /// Its own faction's house, or Blackwater's when its level reaches a
    /// goblin town.
    Direct,
    /// The other faction's house: with the player's character of that
    /// faction, and a hand-off through Blackwater.
    WithAlt,
    /// The other faction's house, and no character of that faction, or
    /// Blackwater's for a level that cannot go there.
    None,
}

/// Who trades: the house of the character's faction (none: every house is
/// looked at as reachable), whether the player has a character of the
/// other faction in the same region and ruleset, and the gold to invest.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Trader {
    pub home: Option<House>,
    pub other_faction_character: bool,
    pub capital: Copper,
    /// Whether the character can go to Blackwater's houses, in the goblin
    /// towns ([`crate::world::blackwater_in_reach`]); the hand-off to the
    /// other faction goes through them too.
    #[serde(default = "yes")]
    pub blackwater: bool,
}

fn yes() -> bool {
    true
}

impl Trader {
    pub fn access(&self, house: House) -> Access {
        match (self.home, house) {
            (None, _) => Access::Direct,
            (_, House::Neutral) if self.blackwater => Access::Direct,
            (Some(home), h) if h == home => Access::Direct,
            _ if self.other_faction_character && self.blackwater => Access::WithAlt,
            _ => Access::None,
        }
    }
}

/// One house of the comparison.
pub struct HouseData {
    pub house: House,
    /// Its price book (shared: a book holds the whole catalogue).
    pub book: Arc<PriceBook>,
    /// Seconds since its prices were taken.
    pub age_secs: i64,
    /// Hours of sales observed at this very house in the last week.
    pub observed_hours: f64,
    /// Daily market values by item, oldest first.
    pub history: HashMap<ItemId, Vec<Copper>>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Params {
    /// Share of a house's daily sales the player can expect to take.
    pub share: f64,
    /// Days of the player's share to bring at most.
    pub horizon_days: f64,
    /// Least net margin on the purchase price for a trade to be listed.
    pub min_margin: f64,
    /// Sales a day under which a destination is no market.
    pub min_sold_per_day: f64,
    /// Least net profit for a trade to enter the plan of the gold (a trip
    /// to another house for a few coppers is not a plan).
    pub min_profit: Copper,
    pub weights: Weights,
}

impl Default for Params {
    fn default() -> Self {
        Params { share: 0.10, horizon_days: 3.0, min_margin: 0.10, min_sold_per_day: 0.5, min_profit: 5_000, weights: Weights::default() }
    }
}

/// What the opportunity score is made of; the weights add up to 1.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Weights {
    /// Net profit on the purchase price (full marks at 50 %).
    pub margin: f64,
    /// Return on the capital per day it is tied up (full marks at 10 % a day).
    pub daily_return: f64,
    /// Liquidity score of the item where it is sold.
    pub liquidity: f64,
    /// Data confidence of the two houses (the lower one).
    pub confidence: f64,
    /// How soon the capital comes back (full marks within a day, none at a week).
    pub time: f64,
    /// Price stability where it is sold.
    pub stability: f64,
    /// Room in the destination: days of supply already listed there.
    pub room: f64,
}

impl Default for Weights {
    fn default() -> Self {
        Weights { margin: 0.20, daily_return: 0.20, liquidity: 0.20, confidence: 0.15, time: 0.10, stability: 0.05, room: 0.10 }
    }
}

impl Weights {
    /// The same proportions adding up to 1 (negative or meaningless values
    /// count as 0; all zero: the defaults), so a weight set by hand cannot
    /// push the score over 100.
    pub fn normalised(&self) -> Weights {
        let c = |x: f64| if x.is_finite() && x > 0.0 { x } else { 0.0 };
        let v = [c(self.margin), c(self.daily_return), c(self.liquidity), c(self.confidence), c(self.time), c(self.stability), c(self.room)];
        let sum: f64 = v.iter().sum();
        if sum <= 0.0 {
            return Weights::default();
        }
        Weights { margin: v[0] / sum, daily_return: v[1] / sum, liquidity: v[2] / sum, confidence: v[3] / sum, time: v[4] / sum, stability: v[5] / sum, room: v[6] / sum }
    }
}

/// An item in one house.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct HouseItem {
    pub house: House,
    /// Age of this house's prices.
    #[serde(default)]
    pub age_secs: i64,
    pub min: Copper,
    pub market: Copper,
    pub median: Copper,
    /// Median of its daily market values.
    pub history_median: Option<Copper>,
    pub quantity: u64,
    pub auctions: u32,
    pub sold_per_day: Option<f64>,
    pub sales: SalesSource,
    /// Sales a day over sales plus supply.
    pub sell_through: Option<f64>,
    pub days_of_supply: Option<f64>,
    /// Standard deviation of the daily relative change of its market value.
    pub volatility: Option<f64>,
    pub change_7d: Option<f64>,
    pub change_30d: Option<f64>,
    /// How far the lowest price is under the market value, as a share.
    pub spread: f64,
    /// What a unit sold here nets after the house's cut.
    pub net_unit: Copper,
    /// Days to sell one unit here ([`crate::liquidity::days_to_sell`]).
    pub days_to_sell: Option<f64>,
    /// What buying 1, 10, 50, 200 units costs (missing: not that many).
    pub buy_costs: Vec<(u64, Copper)>,
    /// Whether those costs walk the real order book.
    pub exact_depth: bool,
    pub liquidity: u8,
    pub confidence: u8,
    /// The price stands far from the item's other prices: not the market.
    pub outlier: bool,
    /// Today's market value over the median of the house's own history
    /// (with a week of it at least): 4.0 is a price four times its usual.
    pub against_history: Option<f64>,
    /// Today's market value over the average price paid for the item in
    /// the region lately, when the feed says it: an ask three times what
    /// buyers paid is what one seller hopes, not the market.
    #[serde(default)]
    pub against_sales: Option<f64>,
}

/// An item across the houses.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ItemComparison {
    pub item_id: ItemId,
    pub name: String,
    pub houses: Vec<HouseItem>,
    /// Where a unit costs least and where it nets most, among the houses
    /// the trader reaches directly.
    pub buy_at: Option<House>,
    pub sell_at: Option<House>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Class {
    /// Bought and listed again in the same house: under its usual price
    /// today, no trip.
    ImmediateFlip,
    /// Sells fast where it goes, and the data is good.
    HighLiquidity,
    /// Few sellers where it goes.
    LowCompetition,
    /// A spread that pays after every cost.
    CrossMarketArbitrage,
    /// The data behind it is thin: a guess.
    Speculative,
    /// The destination already holds many days of supply.
    SaturationRisk,
    /// The capital would stay tied up for weeks.
    CapitalTrap,
    /// The character cannot reach one of the two houses.
    Inaccessible,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Reason {
    pub factor: String,
    /// The measure, from 0 to 1.
    pub value: f64,
    /// Points it adds to the score (its weight times the measure, of 100).
    pub points: f64,
}

/// A trade between two houses, with every cost.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Opportunity {
    pub item_id: ItemId,
    pub name: String,
    pub buy: House,
    pub sell: House,
    pub access: Access,
    pub class: Class,
    /// Units to buy: no more than what is on sale cheap, what the
    /// destination takes in the horizon, and what the capital allows.
    pub quantity: u64,
    pub buy_total: Copper,
    pub buy_unit: Copper,
    /// Whether the purchase walks the real order book.
    pub exact_depth: bool,
    /// Listing price of a unit at the destination.
    pub sell_unit: Copper,
    pub gross: Copper,
    pub cut: Copper,
    /// Cost of the hand-off between the player's two characters (Blackwater's
    /// cut on a listing at the purchase price); 0 when one character does it.
    pub transfer: Copper,
    /// Deposit paid to list for a day, and the part expected to be lost.
    pub deposit: Copper,
    pub deposit_loss: Copper,
    pub net_revenue: Copper,
    pub net_profit: Copper,
    pub profit_unit: Copper,
    /// Gold tied up: the purchase and the deposit.
    pub capital: Copper,
    /// Net profit over the capital.
    pub roi: f64,
    pub days_to_sell: f64,
    /// `roi` per day the capital is tied up.
    pub daily_return: f64,
    /// `roi` times the share expected to sell within a day's listing.
    pub liquidity_adjusted: f64,
    /// Listing price at which the trade neither gains nor loses.
    pub break_even: Copper,
    /// The most a unit can cost and still leave the least margin.
    pub max_buy: Copper,
    /// Units on sale under that price, and what the destination takes.
    pub max_quantity: u64,
    pub max_investment: Copper,
    pub liquidity: u8,
    pub confidence: u8,
    pub sales: SalesSource,
    /// The destination's price today over its own month's median.
    pub spike: Option<f64>,
    /// One of its two houses has prices older than `EXECUTABLE_AGE_SECS`.
    #[serde(default)]
    pub stale: bool,
    pub score: u8,
    pub reasons: Vec<Reason>,
}

/// A house at a glance.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MarketOverview {
    pub house: House,
    pub items: u32,
    pub auctions: u64,
    pub units: u64,
    /// Units times market value of the items seen selling at least once a
    /// week; an item priced far from its other prices counts at those
    /// instead (see `outliers`).
    pub listed_value: Copper,
    pub outliers: u32,
    /// Asking prices of what is not seen selling (one listing at ten
    /// million gold is not ten million gold of goods): kept apart.
    pub dormant_items: u32,
    pub dormant_value: Copper,
    pub units_per_day: Option<f64>,
    pub turnover_per_day: Option<Copper>,
    pub sales: SalesSource,
    /// Days the listed value lasts at that turnover.
    pub days_of_supply: Option<f64>,
    /// Median price of an item, and the turnover-weighted median change of
    /// prices over a day, a week, a month.
    pub median_price: Copper,
    pub change_24h: Option<f64>,
    pub change_7d: Option<f64>,
    pub change_30d: Option<f64>,
    /// Median volatility of the items that sell.
    pub volatility: Option<f64>,
    pub age_secs: i64,
    /// Share of the items with sales a day, and with a week of history.
    pub with_sales: f64,
    pub with_history: f64,
    pub confidence: u8,
    pub categories: Vec<CategoryLine>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CategoryLine {
    pub category: String,
    pub items: u32,
    pub listed_value: Copper,
    pub turnover_per_day: Option<Copper>,
    pub days_of_supply: Option<f64>,
    /// Median liquidity score of its items.
    pub liquidity: u8,
    /// Median of its items' prices here over their cheapest house: 1.00 is
    /// the cheapest house for the category.
    pub price_index: Option<f64>,
}

/// What selling a lot the player holds brings at one house.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SaleAt {
    pub house: House,
    pub access: Access,
    /// Listing price of a unit: just under the cheapest, never over the
    /// market value (the item's own history when today's price is far off).
    pub sell_unit: Copper,
    /// For the whole lot: after the cut and the deposit expected to be lost.
    pub net: Copper,
    pub cut: Copper,
    pub deposit: Copper,
    pub deposit_loss: Copper,
    /// Days to sell the lot here ([`crate::liquidity::days_to_sell`]).
    pub days_to_sell: Option<f64>,
    pub sales: SalesSource,
    pub liquidity: u8,
    pub confidence: u8,
    pub outlier: bool,
}

/// Where to sell units the player already holds.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Liquidation {
    pub item_id: ItemId,
    pub name: String,
    pub quantity: u64,
    /// Every house that lists the item, the trader's own first.
    pub houses: Vec<SaleAt>,
    /// What a merchant pays for the lot.
    pub vendor: Option<Copper>,
    /// The house to sell at, among those the trader reaches directly and
    /// where the item is seen selling. `None`: none of them.
    pub best: Option<House>,
    /// What `best` brings over the trader's own house (0 when it is that
    /// house, or when there is no own house to compare with).
    pub gain: Copper,
    /// A merchant pays more than any house would bring.
    pub vendor_better: bool,
    /// The house to sell at rests on an estimate of its sales, a spike or
    /// thin data: its price is what sellers ask there.
    pub speculative: bool,
}

fn median_f(mut v: Vec<f64>) -> Option<f64> {
    v.retain(|x| x.is_finite());
    if v.is_empty() {
        return None;
    }
    v.sort_by(|a, b| a.total_cmp(b));
    let n = v.len();
    Some(if n % 2 == 1 { v[n / 2] } else { (v[n / 2 - 1] + v[n / 2]) / 2.0 })
}

fn median_c(v: &[Copper]) -> Option<Copper> {
    median_f(v.iter().map(|x| *x as f64).collect()).map(|m| m.round() as Copper)
}

fn clamp01(x: f64) -> f64 {
    if x.is_finite() { x.clamp(0.0, 1.0) } else { 0.0 }
}

/// Standard deviation of the day-to-day relative change of a series.
pub fn volatility(series: &[Copper]) -> Option<f64> {
    let changes: Vec<f64> = series.windows(2).filter(|w| w[0] > 0 && w[1] > 0).map(|w| (w[1] as f64 / w[0] as f64).ln()).collect();
    if changes.len() < 5 {
        return None;
    }
    let mean = changes.iter().sum::<f64>() / changes.len() as f64;
    Some((changes.iter().map(|c| (c - mean).powi(2)).sum::<f64>() / (changes.len() - 1) as f64).sqrt())
}

/// Relative change of a series over its last `days` points.
fn change(series: &[Copper], days: usize) -> Option<f64> {
    let last = *series.last()?;
    let before = *series.get(series.len().checked_sub(days + 1)?)?;
    (before > 0).then_some(last as f64 / before as f64 - 1.0)
}

/// Liquidity of an item in a house, 0 to 100:
///
/// ```text
/// velocity   30 %  sales a day on a log scale (0.1 a day: 0; 100 a day: 1),
///                  averaged with its rank among the items of its category
/// turnover   20 %  sales a day / (sales a day + units listed)
/// cover      15 %  days of supply on a log scale (a day or less: 1; a month: 0)
/// stability  15 %  1 − volatility / 25 % (unknown: half)
/// continuity 10 %  days with a price among the last 14
/// depth      10 %  auctions on a log scale (100 auctions: 1)
/// ```
///
/// Without sales a day the score is 0: an item nobody is seen buying has
/// no liquidity to speak of, whatever is listed.
pub fn liquidity_score(sold_per_day: Option<f64>, category_rank: Option<f64>, quantity: u64, auctions: u32, volatility: Option<f64>, history_days: usize) -> u8 {
    let Some(sold) = sold_per_day.filter(|s| s.is_finite() && *s > 0.0) else { return 0 };
    let absolute = clamp01((sold / 0.1).log10() / 3.0);
    let velocity = category_rank.map(|r| (absolute + clamp01(r)) / 2.0).unwrap_or(absolute);
    let turnover = sold / (sold + quantity as f64);
    let days = quantity as f64 / sold;
    let cover = 1.0 - clamp01(days.max(1.0).log10() / 30f64.log10());
    let stability = volatility.map(|v| 1.0 - clamp01(v / 0.25)).unwrap_or(0.5);
    let continuity = clamp01(history_days.min(14) as f64 / 14.0);
    let depth = clamp01((auctions.max(1) as f64).log10() / 2.0);
    (100.0 * (0.30 * velocity + 0.20 * turnover + 0.15 * cover + 0.15 * stability + 0.10 * continuity + 0.10 * depth)).round() as u8
}

/// How far the data behind an item in a house can be trusted, 0 to 100:
///
/// ```text
/// freshness 25 %  prices up to 2 hours old: 1; two days old: 0
/// sales     25 %  measured at this house: hours observed / 24 (at most 1);
///                 the region's average: 0.5; scaled to a small house: 0.25; none: 0
/// history   15 %  days with a price among the last 14
/// sample    15 %  auctions / 5 (one listing is not a market)
/// price     10 %  0 when the price stands far from the item's other prices
/// depth     10 %  1 when the order book is known, 0.5 when only its summary
/// ```
pub fn confidence_score(age_secs: i64, sales: SalesSource, observed_hours: f64, history_days: usize, auctions: u32, outlier: bool, exact_depth: bool) -> u8 {
    let freshness = 1.0 - clamp01((age_secs as f64 - 7_200.0) / (46.0 * 3_600.0));
    let sold = match sales {
        SalesSource::Measured => clamp01(observed_hours / 24.0).max(0.5),
        SalesSource::Regional => 0.5,
        SalesSource::Scaled => 0.25,
        SalesSource::None => 0.0,
    };
    let history = clamp01(history_days.min(14) as f64 / 14.0);
    let sample = clamp01(auctions as f64 / 5.0);
    let price = if outlier { 0.0 } else { 1.0 };
    let depth = if exact_depth { 1.0 } else { 0.5 };
    (100.0 * (0.25 * freshness + 0.25 * sold + 0.15 * history + 0.15 * sample + 0.10 * price + 0.10 * depth)).round() as u8
}

/// The comparison engine over the houses of one region and ruleset.
pub struct Markets<'a> {
    houses: &'a [HouseData],
    params: &'a Params,
    /// Sales a day by house and item, with where they come from.
    sales: HashMap<(House, ItemId), (f64, SalesSource)>,
    /// Rank (0 to 1) of an item's sales among its category in a house.
    ranks: HashMap<(House, ItemId), f64>,
    /// Median market value of an item over the houses and their history.
    typical: HashMap<ItemId, Copper>,
}

impl<'a> Markets<'a> {
    pub fn new(houses: &'a [HouseData], params: &'a Params) -> Markets<'a> {
        // Sales a day per house. The source's figure is the region's average
        // for a house, the same number in every house: right enough for a
        // faction house, far too much for Blackwater, which lists a
        // fraction of the goods. There it is scaled to the house's share of
        // the supply of that item, and marked as an estimate. Sales seen at
        // the house itself are already in its book and keep their figure.
        let faction_supply = |item: ItemId| {
            let v: Vec<f64> = houses.iter().filter(|h| h.house != House::Neutral).filter_map(|h| h.book.quote(item)).map(|q| q.quantity as f64).collect();
            (!v.is_empty()).then(|| v.iter().sum::<f64>() / v.len() as f64)
        };
        let mut sales = HashMap::new();
        for h in houses {
            for q in h.book.quotes() {
                let Some(sold) = h.book.sold_per_day(q.item_id) else { continue };
                let entry = if h.observed_hours >= 6.0 {
                    (sold, SalesSource::Measured)
                } else if h.house == House::Neutral {
                    match faction_supply(q.item_id).filter(|s| *s > 0.0) {
                        Some(supply) => (sold * (q.quantity as f64 / supply).min(1.0), SalesSource::Scaled),
                        None => (sold, SalesSource::Scaled),
                    }
                } else {
                    (sold, SalesSource::Regional)
                };
                sales.insert((h.house, q.item_id), entry);
            }
        }
        // Rank within the category, house by house.
        let mut ranks = HashMap::new();
        for h in houses {
            let mut by_class: BTreeMap<String, Vec<(ItemId, f64)>> = BTreeMap::new();
            for q in h.book.quotes() {
                if let Some((sold, _)) = sales.get(&(h.house, q.item_id)) {
                    by_class.entry(category_of(&h.book, q.item_id)).or_default().push((q.item_id, *sold));
                }
            }
            for items in by_class.values_mut().filter(|v| v.len() >= 20) {
                items.sort_by(|a, b| a.1.total_cmp(&b.1));
                let n = (items.len() - 1) as f64;
                for (i, (item, _)) in items.iter().enumerate() {
                    ranks.insert((h.house, *item), i as f64 / n);
                }
            }
        }
        // The item's typical price: the median of every market value known
        // for it, today's in each house and each day of each history.
        let mut prices: HashMap<ItemId, Vec<Copper>> = HashMap::new();
        for h in houses {
            for q in h.book.quotes().filter(|q| q.market_value > 0) {
                let all = prices.entry(q.item_id).or_default();
                all.push(q.market_value);
                all.extend(h.history.get(&q.item_id).into_iter().flatten().copied().filter(|p| *p > 0));
            }
        }
        let typical = prices.into_iter().filter_map(|(item, v)| median_c(&v).map(|m| (item, m))).collect();
        Markets { houses, params, sales, ranks, typical }
    }

    fn house(&self, house: House) -> Option<&HouseData> {
        self.houses.iter().find(|h| h.house == house)
    }

    /// What buying `n` units costs in a house, and whether that walks the
    /// real order book. `None` when that many cannot be said to be on sale
    /// at a known price.
    pub fn buy_cost(&self, house: House, item: ItemId, n: u64) -> Option<(Copper, bool)> {
        let h = self.house(house)?;
        let q = h.book.to_buy(item)?;
        if n == 0 || q.quantity < n {
            return None;
        }
        if !q.depth.is_empty() {
            let a = h.book.acquire(item, n).filter(|a| a.source == PriceSource::OrderBook)?;
            return Some((a.total, true));
        }
        // Only the summary of the book: the market value holds for its
        // cheap part and no further.
        let cheap = ((q.quantity as f64 * CHEAP_SHARE).floor() as u64).max(1);
        let unit = q.min_buyout.max(q.market_value);
        (n <= cheap && unit > 0).then(|| (times(unit, n), false))
    }

    fn house_item(&self, h: &HouseData, item: ItemId) -> Option<HouseItem> {
        let q = h.book.quote(item)?;
        let history = h.history.get(&item).map(Vec::as_slice).unwrap_or(&[]);
        let (sold, sales) = match self.sales.get(&(h.house, item)) {
            Some((s, src)) => (Some(*s), *src),
            None => (None, SalesSource::None),
        };
        let typical = self.typical.get(&item).copied().unwrap_or(0);
        let far = |p: Copper| typical > 0 && p > 0 && (p as f64 > typical as f64 * OUTLIER_FACTOR || (p as f64) < typical as f64 / OUTLIER_FACTOR);
        let outlier = far(q.market_value);
        let vol = volatility(history);
        let exact_depth = !q.depth.is_empty();
        let net_unit = h.book.net_sell_price(item).unwrap_or(0);
        Some(HouseItem {
            house: h.house,
            age_secs: h.age_secs,
            min: q.min_buyout,
            market: q.market_value,
            median: q.median,
            history_median: median_c(history),
            quantity: q.quantity,
            auctions: q.auctions,
            sold_per_day: sold,
            sales,
            sell_through: sold.map(|s| s / (s + q.quantity as f64).max(1e-9)),
            days_of_supply: sold.filter(|s| *s > 0.0).map(|s| q.quantity as f64 / s),
            volatility: vol,
            change_7d: change(history, 7),
            change_30d: change(history, 30).or_else(|| (history.len() >= 20).then(|| change(history, history.len() - 1)).flatten()),
            spread: if q.market_value > 0 { 1.0 - q.min_buyout as f64 / q.market_value as f64 } else { 0.0 },
            net_unit,
            days_to_sell: crate::liquidity::days_to_sell(1, sold, q.quantity, self.params.share),
            buy_costs: BUY_SIZES.iter().filter_map(|n| self.buy_cost(h.house, item, *n).map(|(c, _)| (*n, c))).collect(),
            exact_depth,
            liquidity: liquidity_score(sold, self.ranks.get(&(h.house, item)).copied(), q.quantity, q.auctions, vol, history.len()),
            confidence: confidence_score(h.age_secs, sales, h.observed_hours, history.len(), q.auctions, outlier, exact_depth),
            outlier,
            against_history: (history.len() >= 7).then(|| median_c(history)).flatten().filter(|m| *m > 0).map(|m| q.market_value as f64 / m as f64),
            against_sales: q.avg_sale.filter(|p| *p > 0).map(|p| q.market_value as f64 / p as f64),
        })
    }

    /// An item in every house that lists it.
    pub fn compare(&self, item: ItemId, trader: &Trader) -> Option<ItemComparison> {
        let houses: Vec<HouseItem> = self.houses.iter().filter_map(|h| self.house_item(h, item)).collect();
        let name = self.houses.iter().find_map(|h| h.book.quote(item).map(|_| h.book.name(item)))?;
        let reachable = |h: &&HouseItem| trader.access(h.house) == Access::Direct && !h.outlier;
        let buy_at = houses.iter().filter(reachable).filter(|h| !h.buy_costs.is_empty()).min_by_key(|h| h.buy_costs[0].1).map(|h| h.house);
        let sell_at = houses
            .iter()
            .filter(reachable)
            .filter(|h| h.sold_per_day.is_some_and(|s| s >= self.params.min_sold_per_day))
            .max_by_key(|h| h.net_unit)
            .map(|h| h.house);
        Some(ItemComparison { item_id: item, name, houses, buy_at, sell_at })
    }

    /// The seven measures of the opportunity score with the points each
    /// adds, and their sum (0 to 100):
    ///
    /// ```text
    /// margin        net profit / purchase, full marks at 50 %
    /// daily_return  return on the capital per day tied up, full marks at 10 % a day
    /// liquidity     liquidity score of the item where it is sold
    /// confidence    data confidence (the lower of the two houses)
    /// time          1 within a day, 0 at a week
    /// stability     1 − volatility / 25 % where it is sold (unknown: half)
    /// room          1 − days of supply already listed there / 10
    /// ```
    fn score(&self, margin: f64, roi: f64, days_to_sell: f64, dest: &HouseItem, confidence: u8) -> (Vec<Reason>, f64) {
        let w = &self.params.weights.normalised();
        let measures = [
            ("margin", w.margin, clamp01(margin / 0.5)),
            ("daily_return", w.daily_return, clamp01(roi / days_to_sell.max(1.0) / 0.10)),
            ("liquidity", w.liquidity, dest.liquidity as f64 / 100.0),
            ("confidence", w.confidence, confidence as f64 / 100.0),
            ("time", w.time, 1.0 - clamp01((days_to_sell - 1.0) / 6.0)),
            ("stability", w.stability, dest.volatility.map(|v| 1.0 - clamp01(v / 0.25)).unwrap_or(0.5)),
            ("room", w.room, 1.0 - clamp01(dest.days_of_supply.unwrap_or(30.0) / 10.0)),
        ];
        let reasons: Vec<Reason> = measures.iter().map(|(factor, weight, value)| Reason { factor: factor.to_string(), value: *value, points: 100.0 * weight * value }).collect();
        let raw = reasons.iter().map(|r| r.points).sum();
        (reasons, raw)
    }

    /// A bargain found in one house ([`crate::trading::find_flips`]: bought
    /// under its usual price and listed again there) as a trade among the
    /// others: the flip's own prices and quantity, with this module's
    /// time to sell, scores and class. `None` when the house does not list
    /// the item or nobody is seen buying it there.
    pub fn flip(&self, house: House, f: &FlipOpportunity) -> Option<Opportunity> {
        let h = self.house(house)?;
        let it = self.house_item(h, f.item_id)?;
        let sold = it.sold_per_day.filter(|s| *s >= self.params.min_sold_per_day)?;
        if f.quantity == 0 || f.total_cost <= 0 || f.total_profit <= 0 {
            return None;
        }
        let fees = &h.book.fees;
        let vendor = h.book.item(f.item_id).and_then(|i| i.vendor_sell);
        let gross = times(f.sell_unit, f.quantity);
        let cut = fees.cut(gross);
        let net_revenue = gross - cut;
        let deposit = fees.deposit(vendor, f.quantity, AuctionDuration::Long);
        // What the flip counted as lost on deposits: the rest of its sum.
        let deposit_loss = (net_revenue - f.total_cost - f.total_profit).max(0);
        let capital = f.total_cost + deposit;
        let roi = f.total_profit as f64 / capital.max(1) as f64;
        let days_to_sell = crate::liquidity::days_to_sell(f.quantity, Some(sold), it.quantity, self.params.share)?;
        let (reasons, raw) = self.score(f.total_profit as f64 / f.total_cost as f64, roi, days_to_sell, &it, it.confidence);
        let stale = it.age_secs > EXECUTABLE_AGE_SECS;
        let class = if stale || f.comeback || it.confidence < 50 || it.outlier || it.sales == SalesSource::Scaled {
            Class::Speculative
        } else if days_to_sell > 14.0 {
            Class::CapitalTrap
        } else {
            Class::ImmediateFlip
        };
        Some(Opportunity {
            item_id: f.item_id,
            name: f.name.clone(),
            buy: house,
            sell: house,
            access: Access::Direct,
            class,
            quantity: f.quantity,
            buy_total: f.total_cost,
            buy_unit: (f.total_cost as f64 / f.quantity as f64).round() as Copper,
            exact_depth: !f.quantity_estimated,
            sell_unit: f.sell_unit,
            gross,
            cut,
            transfer: 0,
            deposit,
            deposit_loss,
            net_revenue,
            net_profit: f.total_profit,
            profit_unit: (f.total_profit as f64 / f.quantity as f64).round() as Copper,
            capital,
            roi,
            days_to_sell,
            daily_return: roi / days_to_sell.max(1.0),
            liquidity_adjusted: roi * (1.0 / days_to_sell).min(1.0),
            break_even: ((f.total_cost + deposit_loss) as f64 / f.quantity as f64 / (1.0 - fees.cut_bps as f64 / 10_000.0)).ceil() as Copper,
            max_buy: f.max_buy,
            max_quantity: f.quantity,
            max_investment: f.total_cost,
            liquidity: it.liquidity,
            confidence: it.confidence,
            sales: it.sales,
            spike: it.against_history,
            stale,
            score: raw.round() as u8,
            reasons,
        })
    }

    /// The trade of one item from one house to another, sized and priced,
    /// when it leaves the least margin. `None` otherwise.
    pub fn opportunity(&self, item: ItemId, buy: House, sell: House, trader: &Trader) -> Option<Opportunity> {
        if buy == sell {
            return None;
        }
        let (from, to) = (self.house(buy)?, self.house(sell)?);
        // Gear whose price counts several versions together: what is bought
        // and what is sold would not be the same piece.
        if from.book.versioned(item) || to.book.versioned(item) {
            return None;
        }
        let source = self.house_item(from, item)?;
        let dest = self.house_item(to, item)?;
        let sold = dest.sold_per_day.filter(|s| *s >= self.params.min_sold_per_day)?;
        let access = match (trader.access(buy), trader.access(sell)) {
            (Access::Direct, Access::Direct) => Access::Direct,
            (Access::None, _) | (_, Access::None) => Access::None,
            _ => Access::WithAlt,
        };
        // The listing price: just under the cheapest, never over the market
        // value, drawn toward the usual price over the days the goods take to
        // sell (a price above its week is the one that falls back, and a
        // trade picked for the dearest destination picks those); and never
        // over the item's own history when today's price stands far from it.
        let mut sell_unit = to.book.sell_price_within(item, self.params.horizon_days)?;
        if dest.outlier {
            sell_unit = sell_unit.min(dest.history_median.or_else(|| self.typical.get(&item).copied()).unwrap_or(sell_unit));
        }
        if sell_unit <= 0 || source.outlier && source.market < self.typical.get(&item).copied().unwrap_or(0) {
            // A source price far under the item's other prices is a stray
            // listing or bait, not a market to buy a quantity from.
            return None;
        }
        let fees = &to.book.fees;
        let vendor = to.book.item(item).and_then(|i| i.vendor_sell);
        let hand_off_rate = if access == Access::WithAlt { crate::fees::FeeSchedule::NEUTRAL.cut_bps as f64 / 10_000.0 } else { 0.0 };
        let mine_per_day = sold * self.params.share;
        let demand = (mine_per_day * self.params.horizon_days).floor().max(1.0) as u64;
        // What a unit may cost and still leave the least margin, counting
        // the cut and the hand-off (the deposit comes back on a sale).
        let net_unit = fees.net_of_cut(sell_unit);
        let max_buy = (net_unit as f64 / (1.0 + self.params.min_margin + hand_off_rate)).floor() as Copper;
        // Units on sale under that price: up the book while the last unit
        // still pays, or the cheap part of the listings.
        let q = from.book.to_buy(item)?;
        let available = if !q.depth.is_empty() {
            q.depth.iter().take_while(|l| l.price <= max_buy).map(|l| l.quantity).sum::<u64>()
        } else if q.min_buyout.max(q.market_value) <= max_buy {
            ((q.quantity as f64 * CHEAP_SHARE).floor() as u64).max(1)
        } else {
            0
        };
        let max_quantity = available.min(demand);
        if max_quantity == 0 {
            return None;
        }
        // The gold a unit ties up: its price and the deposit to list it.
        let unit_guess = q.min_buyout.max(q.market_value).max(1) + fees.deposit(vendor, 1, AuctionDuration::Long);
        let affordable = if trader.capital > 0 { (trader.capital / unit_guess).max(0) as u64 } else { max_quantity };
        let quantity = max_quantity.min(affordable.max(1));
        let (buy_total, exact_depth) = self.buy_cost(buy, item, quantity)?;
        let gross = times(sell_unit, quantity);
        let cut = fees.cut(gross);
        let transfer = (buy_total as f64 * hand_off_rate).round() as Copper;
        let days_to_sell = crate::liquidity::days_to_sell(quantity, Some(sold), dest.quantity, self.params.share)?;
        let sells_in_a_day = (1.0 / days_to_sell).min(1.0);
        let deposit = fees.deposit(vendor, quantity, AuctionDuration::Long);
        let deposit_loss = fees.expected_deposit_loss(vendor, quantity, AuctionDuration::Long, sells_in_a_day);
        let net_revenue = gross - cut;
        let net_profit = net_revenue - buy_total - transfer - deposit_loss;
        let capital = buy_total + deposit;
        if net_profit <= 0 || (net_profit as f64) < buy_total as f64 * self.params.min_margin {
            return None;
        }
        let roi = net_profit as f64 / capital.max(1) as f64;
        let confidence = source.confidence.min(dest.confidence);
        let (reasons, raw) = self.score(net_profit as f64 / buy_total.max(1) as f64, roi, days_to_sell, &dest, confidence);
        // A trade that needs a second character and a hand-off anyone can
        // buy is worth half; one the character cannot make, nothing.
        let score = match access {
            Access::Direct => raw,
            Access::WithAlt => raw * 0.5,
            Access::None => 0.0,
        }
        .round() as u8;
        let stale = dest.age_secs > EXECUTABLE_AGE_SECS || source.age_secs > EXECUTABLE_AGE_SECS;
        let class = if access == Access::None {
            Class::Inaccessible
        } else if stale
            || confidence < 50
            || dest.outlier
            || source.outlier
            || dest.sales == SalesSource::Scaled
            || dest.against_history.is_some_and(|r| r > SPIKE)
            || dest.against_sales.is_some_and(|r| r > ABOVE_SALES)
        {
            // Little or doubtful data: stale prices, a price far from the
            // item's others, or a destination where nobody has been seen
            // buying (its sales are our estimate from the region's): the
            // price listed there is what sellers ask, not what buyers pay),
            // or a destination price far above its own month (a spike that
            // may be gone before the goods are sold) or far above what
            // buyers paid for it in the region lately.
            Class::Speculative
        } else if days_to_sell > 14.0 || dest.sell_through.unwrap_or(0.0) < 0.02 {
            Class::CapitalTrap
        } else if dest.days_of_supply.unwrap_or(0.0) > 10.0 {
            Class::SaturationRisk
        } else if dest.liquidity >= 70 {
            Class::HighLiquidity
        } else if dest.auctions <= 3 {
            Class::LowCompetition
        } else {
            Class::CrossMarketArbitrage
        };
        Some(Opportunity {
            item_id: item,
            name: from.book.name(item),
            buy,
            sell,
            access,
            class,
            quantity,
            buy_total,
            buy_unit: (buy_total as f64 / quantity as f64).round() as Copper,
            exact_depth,
            sell_unit,
            gross,
            cut,
            transfer,
            deposit,
            deposit_loss,
            net_revenue,
            net_profit,
            profit_unit: (net_profit as f64 / quantity as f64).round() as Copper,
            capital,
            roi,
            days_to_sell,
            daily_return: roi / days_to_sell.max(1.0),
            liquidity_adjusted: roi * sells_in_a_day,
            break_even: ((buy_total + transfer + deposit_loss) as f64 / quantity as f64 / (1.0 - fees.cut_bps as f64 / 10_000.0)).ceil() as Copper,
            max_buy,
            max_quantity,
            max_investment: self.buy_cost(buy, item, max_quantity).map(|(c, _)| c).unwrap_or(buy_total),
            liquidity: dest.liquidity,
            confidence,
            sales: dest.sales,
            spike: dest.against_history,
            stale,
            score,
            reasons,
        })
    }

    /// Every trade between two different houses that pays, the best first:
    /// those the character can make before those it cannot, then by score.
    pub fn opportunities(&self, trader: &Trader) -> Vec<Opportunity> {
        let mut out = Vec::new();
        for from in self.houses {
            for to in self.houses.iter().filter(|t| t.house != from.house) {
                for q in from.book.quotes() {
                    if to.book.quote(q.item_id).is_none() {
                        continue;
                    }
                    out.extend(self.opportunity(q.item_id, from.house, to.house, trader));
                }
            }
        }
        rank(&mut out, self.params.min_profit);
        out
    }

    /// The gold of `trader` over the trades it can make itself: one trade
    /// per item, none that is speculative, into a saturated market or a
    /// capital trap, none under the least profit. The gold goes first where
    /// it returns most per day; the plan lists what earns most per day first.
    pub fn allocate(&self, trader: &Trader, opportunities: &[Opportunity]) -> Vec<Opportunity> {
        let mut fit: Vec<&Opportunity> = opportunities
            .iter()
            .filter(|o| o.access == Access::Direct && !matches!(o.class, Class::Speculative | Class::CapitalTrap | Class::SaturationRisk))
            .collect();
        fit.sort_by(|a, b| b.daily_return.total_cmp(&a.daily_return).then(b.score.cmp(&a.score)).then(a.item_id.cmp(&b.item_id)));
        let mut left = trader.capital;
        let mut seen = std::collections::HashSet::new();
        let mut out = Vec::new();
        for o in fit {
            if left <= 0 || seen.contains(&o.item_id) {
                continue;
            }
            // Sized again on the gold that is left when that is less.
            // (A flip within one house comes sized by who found it: it
            // enters whole or not at all.)
            let sized = if o.capital <= left { Some(o.clone()) } else { self.opportunity(o.item_id, o.buy, o.sell, &Trader { capital: left, ..*trader }) };
            if let Some(s) = sized.filter(|s| s.capital <= left && s.net_profit >= self.params.min_profit) {
                left -= s.capital;
                seen.insert(s.item_id);
                out.push(s);
            }
        }
        let per_day = |o: &Opportunity| o.net_profit as f64 / o.days_to_sell.max(1.0);
        out.sort_by(|a, b| per_day(b).total_cmp(&per_day(a)).then(a.item_id.cmp(&b.item_id)));
        out
    }

    /// Where to sell `quantity` units the trader holds. The house that
    /// brings most after the cut and the deposit expected to be lost, among
    /// those the trader reaches directly and where the item is seen
    /// selling; another house than the trader's own only when it brings at
    /// least the least margin more (a trip for a few coppers is no advice).
    pub fn liquidate(&self, item: ItemId, quantity: u64, trader: &Trader) -> Option<Liquidation> {
        if quantity == 0 {
            return None;
        }
        let mut houses = Vec::new();
        let mut name = None;
        let mut vendor = None;
        for h in self.houses {
            let Some(it) = self.house_item(h, item) else { continue };
            name.get_or_insert_with(|| h.book.name(item));
            let vendor_unit = h.book.item(item).and_then(|i| i.vendor_sell).filter(|v| *v > 0);
            vendor = vendor.or(vendor_unit.map(|v| times(v, quantity)));
            let mut sell_unit = h.book.sell_price(item).unwrap_or(0);
            if it.outlier {
                sell_unit = sell_unit.min(it.history_median.or_else(|| self.typical.get(&item).copied()).unwrap_or(sell_unit));
            }
            if sell_unit <= 0 {
                continue;
            }
            let fees = &h.book.fees;
            let gross = times(sell_unit, quantity);
            let cut = fees.cut(gross);
            let days_to_sell = crate::liquidity::days_to_sell(quantity, it.sold_per_day, it.quantity, self.params.share);
            let sells_in_a_day = days_to_sell.map(|d| (1.0 / d).min(1.0)).unwrap_or(0.0);
            let deposit = fees.deposit(vendor_unit, quantity, AuctionDuration::Long);
            let deposit_loss = fees.expected_deposit_loss(vendor_unit, quantity, AuctionDuration::Long, sells_in_a_day);
            houses.push(SaleAt {
                house: h.house,
                access: trader.access(h.house),
                sell_unit,
                net: gross - cut - deposit_loss,
                cut,
                deposit,
                deposit_loss,
                days_to_sell,
                sales: it.sales,
                liquidity: it.liquidity,
                confidence: it.confidence,
                outlier: it.outlier,
            });
        }
        let name = name?;
        // The trader's own house first, then the others as they come.
        houses.sort_by_key(|s| Some(s.house) != trader.home);
        let sells = |s: &&SaleAt| s.access == Access::Direct && s.net > 0 && self.sales.get(&(s.house, item)).is_some_and(|(sold, _)| *sold >= self.params.min_sold_per_day);
        let home = houses.iter().find(|s| Some(s.house) == trader.home).filter(sells);
        let top = houses.iter().filter(sells).max_by(|a, b| a.net.cmp(&b.net).then(b.days_to_sell.unwrap_or(f64::MAX).total_cmp(&a.days_to_sell.unwrap_or(f64::MAX))));
        // Another house only when it brings the least margin more.
        let best = match (home, top) {
            (Some(h), Some(t)) if t.house != h.house && (t.net - h.net) as f64 >= h.net as f64 * self.params.min_margin => Some(t),
            (Some(h), _) => Some(h),
            (None, t) => t,
        };
        let gain = match (home, best) {
            (Some(h), Some(b)) if b.house != h.house => b.net - h.net,
            _ => 0,
        };
        let spike = |house: House| self.house(house).and_then(|h| self.house_item(h, item)).and_then(|it| it.against_history).is_some_and(|r| r > SPIKE);
        let speculative = best.is_some_and(|b| b.sales == SalesSource::Scaled || b.confidence < 50 || b.outlier || spike(b.house));
        let vendor_better = vendor.is_some_and(|v| best.map_or(true, |b| v >= b.net));
        Some(Liquidation { item_id: item, name, quantity, best: best.map(|b| b.house), gain, vendor_better, speculative, vendor, houses })
    }

    /// A house at a glance.
    pub fn overview(&self, house: House) -> Option<MarketOverview> {
        let h = self.house(house)?;
        let cheapest: HashMap<ItemId, Copper> = {
            let mut m: HashMap<ItemId, Copper> = HashMap::new();
            for other in self.houses {
                for q in other.book.quotes().filter(|q| q.market_value > 0) {
                    m.entry(q.item_id).and_modify(|p| *p = (*p).min(q.market_value)).or_insert(q.market_value);
                }
            }
            m
        };
        struct Acc {
            items: u32,
            value: Copper,
            turnover: f64,
            any_sales: bool,
            scores: Vec<f64>,
            index: Vec<f64>,
        }
        let mut cats: BTreeMap<String, Acc> = BTreeMap::new();
        let (mut items, mut auctions, mut units, mut value, mut outliers) = (0u32, 0u64, 0u64, 0 as Copper, 0u32);
        let (mut dormant_items, mut dormant_value) = (0u32, 0 as Copper);
        let (mut units_day, mut turnover, mut with_sales, mut with_history) = (0.0, 0.0, 0u32, 0u32);
        let (mut prices, mut vols, mut confidences) = (Vec::new(), Vec::new(), Vec::new());
        let mut changes: [Vec<(f64, f64)>; 3] = [Vec::new(), Vec::new(), Vec::new()]; // (change, weight)
        let mut source = SalesSource::None;
        for q in h.book.quotes() {
            let Some(it) = self.house_item(h, q.item_id) else { continue };
            items += 1;
            auctions += q.auctions as u64;
            units += q.quantity;
            // An item priced far from its other prices counts at those.
            let unit = if it.outlier {
                outliers += 1;
                self.typical.get(&q.item_id).copied().unwrap_or(q.market_value).min(q.market_value)
            } else {
                q.market_value
            };
            let listed = times(unit, q.quantity);
            prices.push(unit as f64);
            // Not seen selling once a week: an asking price, not goods that trade.
            if it.sold_per_day.map_or(true, |s| s < DORMANT_SOLD_PER_DAY) {
                dormant_items += 1;
                dormant_value = dormant_value.saturating_add(listed);
                confidences.push(it.confidence as f64);
                continue;
            }
            value += listed;
            confidences.push(it.confidence as f64);
            let sold_value = it.sold_per_day.map(|s| s * unit as f64);
            if let Some(s) = it.sold_per_day {
                with_sales += 1;
                units_day += s;
                turnover += s * unit as f64;
                source = match (source, it.sales) {
                    (SalesSource::None, s) => s,
                    (a, _) => a,
                };
                vols.extend(it.volatility);
            }
            let history = h.history.get(&q.item_id).map(Vec::len).unwrap_or(0);
            if history >= 7 {
                with_history += 1;
            }
            let weight = sold_value.unwrap_or(0.0);
            for (slot, c) in [q.change_24h.map(|c| c / 100.0), it.change_7d, it.change_30d].into_iter().enumerate() {
                if let Some(c) = c.filter(|c| c.is_finite() && weight > 0.0) {
                    changes[slot].push((c, weight));
                }
            }
            let acc = cats.entry(category_of(&h.book, q.item_id)).or_insert(Acc { items: 0, value: 0, turnover: 0.0, any_sales: false, scores: Vec::new(), index: Vec::new() });
            acc.items += 1;
            acc.value += listed;
            if let Some(v) = sold_value {
                acc.turnover += v;
                acc.any_sales = true;
            }
            acc.scores.push(it.liquidity as f64);
            if let Some(low) = cheapest.get(&q.item_id).filter(|low| **low > 0 && !it.outlier) {
                acc.index.push(q.market_value as f64 / *low as f64);
            }
        }
        let weighted_median = |v: &mut Vec<(f64, f64)>| -> Option<f64> {
            if v.len() < 20 {
                return None;
            }
            v.sort_by(|a, b| a.0.total_cmp(&b.0));
            let half = v.iter().map(|x| x.1).sum::<f64>() / 2.0;
            let mut run = 0.0;
            v.iter().find(|x| {
                run += x.1;
                run >= half
            })
            .map(|x| x.0)
        };
        let [mut d1, mut d7, mut d30] = changes;
        let categories = cats
            .into_iter()
            .map(|(category, a)| CategoryLine {
                category,
                items: a.items,
                listed_value: a.value,
                turnover_per_day: a.any_sales.then(|| a.turnover.round() as Copper),
                days_of_supply: (a.turnover > 0.0).then_some(a.value as f64 / a.turnover),
                liquidity: median_f(a.scores).unwrap_or(0.0).round() as u8,
                price_index: median_f(a.index),
            })
            .collect();
        Some(MarketOverview {
            house,
            items,
            auctions,
            units,
            listed_value: value,
            outliers,
            dormant_items,
            dormant_value,
            units_per_day: (with_sales > 0).then_some(units_day),
            turnover_per_day: (with_sales > 0).then(|| turnover.round() as Copper),
            sales: source,
            days_of_supply: (turnover > 0.0).then_some(value as f64 / turnover),
            median_price: median_f(prices).unwrap_or(0.0).round() as Copper,
            change_24h: weighted_median(&mut d1),
            change_7d: weighted_median(&mut d7),
            change_30d: weighted_median(&mut d30),
            volatility: median_f(vols),
            age_secs: h.age_secs,
            with_sales: if items > 0 { with_sales as f64 / items as f64 } else { 0.0 },
            with_history: if items > 0 { with_history as f64 / items as f64 } else { 0.0 },
            confidence: median_f(confidences).unwrap_or(0.0).round() as u8,
            categories,
        })
    }
}

/// Orders trades: those the character can make before those it needs a
/// second character for, before those it cannot make; those worth at
/// least `min_profit` before the ones that pay a few coppers; then by score.
pub fn rank(trades: &mut [Opportunity], min_profit: Copper) {
    let reach = |a: Access| match a {
        Access::Direct => 0,
        Access::WithAlt => 1,
        Access::None => 2,
    };
    trades.sort_by(|a, b| {
        reach(a.access)
            .cmp(&reach(b.access))
            .then((a.net_profit < min_profit).cmp(&(b.net_profit < min_profit)))
            .then(b.score.cmp(&a.score))
            .then(b.net_profit.cmp(&a.net_profit))
            .then(a.item_id.cmp(&b.item_id))
    });
}

/// The category an item is compared within.
fn category_of(book: &PriceBook, item: ItemId) -> String {
    book.item(item).and_then(|i| i.class_name.clone()).filter(|c| !c.is_empty()).unwrap_or_else(|| "Other".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auctions::{MarketSnapshot, PriceLevel, PriceQuote, SourceKind};
    use crate::crafting::fixtures::quote;
    use crate::fees::FeeSchedule;
    use crate::item::ItemInfo;
    use crate::market::{MarketKey, Region};

    fn data(house: House, quotes: Vec<PriceQuote>) -> HouseData {
        let s = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", house), source: SourceKind::Demo, taken_at: 0, quotes };
        let mut ore = ItemInfo::named(1, "Ore");
        ore.vendor_sell = Some(100);
        ore.class_name = Some("Trade Goods".into());
        HouseData { house, book: Arc::new(PriceBook::new(&s, &[ore, ItemInfo::named(2, "Gem")], FeeSchedule::for_house(house))), age_secs: 1_800, observed_hours: 0.0, history: HashMap::new() }
    }

    fn alliance() -> Trader {
        Trader { home: Some(House::Alliance), other_faction_character: false, capital: 10_000_000, blackwater: true }
    }

    #[test]
    fn who_reaches_which_house() {
        let t = alliance();
        assert_eq!((t.access(House::Alliance), t.access(House::Neutral), t.access(House::Horde)), (Access::Direct, Access::Direct, Access::None));
        let with_alt = Trader { other_faction_character: true, ..t };
        assert_eq!(with_alt.access(House::Horde), Access::WithAlt);
        let anyone = Trader { home: None, ..t };
        let young = Trader { blackwater: false, ..with_alt };
        assert_eq!([House::Alliance, House::Horde, House::Neutral].map(|h| young.access(h)), [Access::Direct, Access::None, Access::None]);
        assert_eq!(anyone.access(House::Horde), Access::Direct, "with no character every house is looked at");
    }

    #[test]
    fn the_two_scores_measure_different_things() {
        // Fast and stable, but the data is two days old and a guess.
        let fast = liquidity_score(Some(200.0), None, 300, 60, Some(0.02), 14);
        assert!(fast >= 80, "{fast}");
        let stale = confidence_score(48 * 3_600, SalesSource::Scaled, 0.0, 0, 1, true, false);
        assert!(stale <= 20, "{stale}");
        // Fresh, measured data about an item that hardly sells.
        let slow = liquidity_score(Some(0.2), None, 400, 3, Some(0.3), 14);
        assert!(slow <= 25, "{slow}");
        let sure = confidence_score(1_800, SalesSource::Measured, 48.0, 14, 12, false, true);
        assert_eq!(sure, 100);
        // Nobody seen buying: no liquidity, whatever is listed.
        assert_eq!(liquidity_score(None, None, 5_000, 200, Some(0.01), 14), 0);
        assert_eq!(liquidity_score(Some(0.0), None, 5_000, 200, None, 14), 0);
        // Within its category an item that sells little for the category ranks lower.
        assert!(liquidity_score(Some(5.0), Some(0.1), 50, 10, None, 14) < liquidity_score(Some(5.0), Some(0.9), 50, 10, None, 14));
        assert_eq!(volatility(&[100, 100, 100, 100, 100, 100, 100]), Some(0.0));
        assert!(volatility(&[100, 150, 90, 140, 80, 150, 100]).unwrap() > 0.3);
        assert_eq!(volatility(&[100, 120]), None, "too short to say");
    }

    #[test]
    fn a_quantity_is_priced_on_the_book_not_on_the_lowest_price() {
        let mut q = quote(1, 100, 110, 1_000, Some(50.0));
        q.depth = vec![PriceLevel { price: 100, quantity: 5 }, PriceLevel { price: 150, quantity: 100 }, PriceLevel { price: 400, quantity: 895 }];
        let houses = vec![data(House::Alliance, vec![q]), data(House::Neutral, vec![quote(1, 300, 300, 200, Some(50.0))])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        assert_eq!(m.buy_cost(House::Alliance, 1, 1), Some((100, true)));
        assert_eq!(m.buy_cost(House::Alliance, 1, 10), Some((5 * 100 + 5 * 150, true)), "the lowest price buys five, not ten");
        assert_eq!(m.buy_cost(House::Alliance, 1, 2_000), None, "more than is listed");
        // Without the book: the market value, for the cheap part only.
        assert_eq!(m.buy_cost(House::Neutral, 1, 30), Some((30 * 300, false)));
        assert_eq!(m.buy_cost(House::Neutral, 1, 31), None, "the market value is the price of the cheapest 15 %, not of everything");
        let c = m.compare(1, &alliance()).unwrap();
        assert_eq!(c.houses[0].buy_costs, vec![(1, 100), (10, 1_250), (50, 5 * 100 + 45 * 150), (200, 5 * 100 + 100 * 150 + 95 * 400)]);
        assert_eq!(c.houses[1].buy_costs, vec![(1, 300), (10, 3_000)]);
        assert!(c.houses[0].exact_depth && !c.houses[1].exact_depth);
        assert_eq!((c.buy_at, c.sell_at), (Some(House::Alliance), Some(House::Neutral)));
    }

    #[test]
    fn a_trade_between_the_characters_house_and_blackwater() {
        // A gem (no merchant price, so no deposit to speak of): 1s at the
        // Alliance house (plenty), 3s at Blackwater, where the region's 400
        // a day are scaled to its tenth of the supply.
        let mut a = quote(2, 100, 100, 10_000, Some(400.0));
        a.depth = vec![PriceLevel { price: 100, quantity: 600 }, PriceLevel { price: 250, quantity: 9_400 }];
        let n = quote(2, 300, 300, 1_000, Some(400.0));
        let houses = vec![data(House::Alliance, vec![a.clone()]), data(House::Horde, vec![a]), data(House::Neutral, vec![n])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let o = m.opportunity(2, House::Alliance, House::Neutral, &alliance()).expect("a trade");
        assert_eq!((o.access, o.sales), (Access::Direct, SalesSource::Scaled));
        // 40 a day at Blackwater (a tenth of the supply), a tenth of that
        // mine, three days of it: 12 units, all at the first level.
        assert_eq!((o.quantity, o.max_quantity, o.buy_total, o.buy_unit, o.exact_depth), (12, 12, 1_200, 100, true));
        // Listed a copper under 3s; Blackwater keeps 15 %.
        assert_eq!((o.sell_unit, o.gross, o.cut), (299, 12 * 299, FeeSchedule::NEUTRAL.cut(12 * 299)));
        assert_eq!((o.transfer, o.deposit, o.deposit_loss), (0, 0, 0), "one character carries it; nothing to deposit on an item merchants do not buy");
        assert_eq!(o.days_to_sell, 3.0);
        assert_eq!(o.net_revenue, o.gross - o.cut);
        assert_eq!(o.net_profit, o.net_revenue - o.buy_total);
        assert_eq!(o.capital, o.buy_total);
        assert!((o.roi - o.net_profit as f64 / 1_200.0).abs() < 1e-12);
        assert!((o.daily_return - o.roi / 3.0).abs() < 1e-12 && (o.liquidity_adjusted - o.roi / 3.0).abs() < 1e-12);
        // Nobody has been seen buying at Blackwater (its sales are our
        // estimate): the trade is shown, as a guess, and gets no gold.
        assert_eq!(o.class, Class::Speculative);
        assert!(m.allocate(&alliance(), &m.opportunities(&alliance())).is_empty());
        // With 5s to spend the same trade is five units.
        let poor = Trader { capital: 500, ..alliance() };
        assert_eq!(m.opportunity(2, House::Alliance, House::Neutral, &poor).unwrap().quantity, 5);
        // Too poor for one: still shown, one unit, as what it would take.
        let broke = Trader { capital: 10, ..alliance() };
        assert_eq!(m.opportunity(2, House::Alliance, House::Neutral, &broke).unwrap().quantity, 1);
    }

    #[test]
    fn a_destination_above_its_usual_price_is_counted_at_the_price_expected() {
        // The same trade, but Blackwater's 3s is a week's high: the gem
        // usually sold for 2s there. Over the three days the goods take to
        // sell, 3s is expected a third of the way back (e^(0.35 ln 299 +
        // 0.65 ln 200) ≈ 230), and the trade is counted at that.
        let mut a = quote(2, 100, 100, 10_000, Some(400.0));
        a.depth = vec![PriceLevel { price: 100, quantity: 600 }, PriceLevel { price: 250, quantity: 9_400 }];
        let mut houses = vec![data(House::Alliance, vec![a]), data(House::Neutral, vec![quote(2, 300, 300, 1_000, Some(400.0))])];
        houses[1].book = Arc::new((*houses[1].book).clone().with_usual(HashMap::from([(2, 200)])));
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let o = m.opportunity(2, House::Alliance, House::Neutral, &alliance()).expect("a trade");
        assert_eq!(o.sell_unit, 230);
        assert_eq!(o.gross, 12 * 230);
        assert!(o.net_profit < 12 * (299 - 100) - FeeSchedule::NEUTRAL.cut(12 * 299), "{o:?}");
    }

    #[test]
    fn a_deposit_that_eats_the_spread_is_no_trade() {
        // The same spread, but the merchant price makes Blackwater's deposit
        // (three times it for a day) cost more than the trade earns.
        let a = quote(1, 100, 100, 10_000, Some(400.0));
        let n = quote(1, 300, 300, 1_000, Some(400.0));
        let houses = vec![data(House::Alliance, vec![a]), data(House::Neutral, vec![n])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        assert!(m.opportunity(1, House::Alliance, House::Neutral, &alliance()).is_none(), "twelve units earn about 18s and risk 24s of deposits");
        // The other way the house keeps 5 % and the deposit is a fifth: it pays.
        let a = quote(1, 300, 300, 10_000, Some(400.0));
        let n = quote(1, 100, 100, 1_000, Some(400.0));
        let houses = vec![data(House::Alliance, vec![a]), data(House::Neutral, vec![n])];
        let m = Markets::new(&houses, &params);
        let o = m.opportunity(1, House::Neutral, House::Alliance, &alliance()).expect("a trade");
        assert_eq!((o.access, o.sales, o.quantity), (Access::Direct, SalesSource::Regional, 120));
        assert_eq!(o.buy_total, 120 * 100);
        assert_eq!(o.deposit, 120 * 60);
        assert!(o.net_profit > 0 && o.roi > 0.5, "{o:?}");
        assert_eq!(o.max_buy, (FeeSchedule::FACTION.net_of_cut(299) as f64 / 1.10).floor() as i64);
        assert!(o.break_even < o.sell_unit && o.break_even > o.buy_unit);
        assert!((o.reasons.iter().map(|r| r.points).sum::<f64>() - o.score as f64).abs() <= 0.5, "the reasons add up to the score");
        assert_eq!(o.reasons.len(), 7);
    }

    #[test]
    fn the_other_factions_house_needs_another_character_or_is_out_of_reach() {
        let a = quote(2, 1_000, 1_000, 500, Some(60.0));
        let h = quote(2, 3_000, 3_000, 500, Some(60.0));
        let houses = vec![data(House::Alliance, vec![a]), data(House::Horde, vec![h])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        // No Horde character: the spread is there, and not for this player.
        let o = m.opportunity(2, House::Alliance, House::Horde, &alliance()).expect("listed");
        assert_eq!((o.access, o.class, o.score, o.transfer), (Access::None, Class::Inaccessible, 0, 0));
        // With one: a hand-off through Blackwater, which keeps 15 % of it.
        let both = Trader { other_faction_character: true, ..alliance() };
        let o = m.opportunity(2, House::Alliance, House::Horde, &both).expect("listed");
        assert_eq!(o.access, Access::WithAlt);
        assert_eq!(o.transfer, (o.buy_total as f64 * 0.15).round() as i64);
        assert_eq!(o.net_profit, o.net_revenue - o.buy_total - o.transfer - o.deposit_loss);
        let direct = m.opportunity(2, House::Alliance, House::Horde, &Trader { home: None, ..alliance() }).unwrap();
        assert!(o.score <= direct.score / 2 + 1, "a trade through a second character is worth half: {} vs {}", o.score, direct.score);
        let all = m.opportunities(&both);
        assert!(all.iter().all(|o| o.net_profit > 0));
        assert!(m.allocate(&both, &all).is_empty(), "the gold goes only into trades one character makes");
    }

    #[test]
    fn a_stray_price_is_no_market() {
        // One listing at a hundredth of the item's price: bait, or a mistake.
        let mut cheap = quote(2, 30, 30, 1, Some(60.0));
        cheap.auctions = 1;
        let history: Vec<Copper> = vec![3_000; 14];
        let mut neutral = data(House::Neutral, vec![cheap]);
        neutral.history.insert(2, history.clone());
        let mut home = data(House::Alliance, vec![quote(2, 3_000, 3_000, 500, Some(60.0))]);
        home.history.insert(2, history);
        let houses = vec![home, neutral];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let c = m.compare(2, &alliance()).unwrap();
        assert!(c.houses[1].outlier && !c.houses[0].outlier);
        assert!(c.houses[1].confidence < c.houses[0].confidence);
        assert_eq!(c.buy_at, Some(House::Alliance), "the stray listing is not where to buy");
        assert!(m.opportunity(2, House::Neutral, House::Alliance, &alliance()).is_none(), "and no trade is built on it");
        // The house's value counts the item at its usual price.
        let o = m.overview(House::Neutral).unwrap();
        assert_eq!((o.items, o.outliers, o.listed_value, o.dormant_items, o.dormant_value), (1, 1, 0, 1, 30), "and here it is not seen selling at all");
    }

    #[test]
    fn a_price_far_above_its_own_month_is_a_bet() {
        // The essence sells at 1g at home today; all month it was 25s there,
        // as it is everywhere else. Buying at Blackwater to sell into that
        // is a bet that the spike outlasts the sale.
        let mut home = quote(2, 10_000, 10_000, 200, Some(250.0));
        home.auctions = 30;
        let mut away = quote(2, 3_200, 3_200, 220, Some(250.0));
        away.auctions = 18;
        let mut a = data(House::Alliance, vec![home]);
        a.history.insert(2, vec![2_500; 20]);
        let mut n = data(House::Neutral, vec![away]);
        n.history.insert(2, vec![3_300; 20]);
        let houses = vec![a, n];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let c = m.compare(2, &alliance()).unwrap();
        assert_eq!(c.houses[0].against_history, Some(4.0));
        assert!(c.houses[1].against_history.unwrap() < 1.0);
        let o = m.opportunity(2, House::Neutral, House::Alliance, &alliance()).expect("shown");
        assert_eq!(o.class, Class::Speculative);
        assert!(m.allocate(&alliance(), &[o]).is_empty(), "no gold goes into a spike");
    }

    #[test]
    fn the_gold_is_spread_over_the_best_trades_it_can_pay() {
        let mk = |item: ItemId, low: Copper, high: Copper| {
            let (mut n, mut a) = (quote(item, low, low, 4_000, Some(300.0)), quote(item, high, high, 1_500, Some(300.0)));
            (n.auctions, a.auctions) = (20, 20);
            (n, a)
        };
        let (n1, a1) = mk(1, 100, 400);
        let (n2, a2) = mk(2, 1_000, 2_000);
        let houses = vec![data(House::Neutral, vec![n1, n2]), data(House::Alliance, vec![a1, a2])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let rich = alliance();
        let all = m.opportunities(&rich);
        assert_eq!(all.len(), 2);
        let plan = m.allocate(&rich, &all);
        assert_eq!(plan.len(), 2);
        assert_eq!(plan[0].item_id, 2, "what earns most a day comes first");
        // With 5s only the cheap one fits, and in part.
        // With 5s only the cheap one fits, and in part; a plan asking for a
        // profit worth the trip leaves it out, one that does not keeps it.
        let poor = Trader { capital: 500, ..rich };
        assert!(m.allocate(&poor, &m.opportunities(&poor)).is_empty(), "three units earn a few coppers: not worth a plan");
        let any = Params { min_profit: 0, ..Default::default() };
        let m = Markets::new(&houses, &any);
        let plan = m.allocate(&poor, &m.opportunities(&poor));
        assert_eq!(plan.len(), 1);
        assert_eq!(plan[0].item_id, 1);
        assert!(plan[0].capital <= 500 && plan[0].quantity < all.iter().find(|o| o.item_id == 1).unwrap().quantity, "{:?}", (plan[0].capital, plan[0].quantity));
    }

    #[test]
    fn an_ask_far_above_what_buyers_paid_is_a_bet() {
        // A gem (no merchant price, no deposit) is bought at Blackwater for
        // 1s and listed at 4s at home; buyers in the region paid 1s 20c for
        // it lately on average.
        let (mut n, mut a) = (quote(2, 100, 100, 4_000, Some(300.0)), quote(2, 400, 400, 1_500, Some(300.0)));
        (n.auctions, a.auctions) = (20, 20);
        a.avg_sale = Some(120);
        let houses = vec![data(House::Neutral, vec![n.clone()]), data(House::Alliance, vec![a.clone()])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let o = m.opportunity(2, House::Neutral, House::Alliance, &alliance()).expect("shown");
        assert_eq!(o.class, Class::Speculative, "4s is over three times what buyers paid");
        // Paid 3s 50c on average: the 4s ask is the market.
        a.avg_sale = Some(350);
        let houses = vec![data(House::Neutral, vec![n]), data(House::Alliance, vec![a])];
        let m = Markets::new(&houses, &params);
        let o = m.opportunity(2, House::Neutral, House::Alliance, &alliance()).expect("shown");
        assert_ne!(o.class, Class::Speculative);
    }

    #[test]
    fn a_trade_on_old_prices_is_shown_but_not_planned() {
        let (mut n, mut a) = (quote(2, 1_000, 1_000, 4_000, Some(300.0)), quote(2, 2_000, 2_000, 1_500, Some(300.0)));
        (n.auctions, a.auctions) = (20, 20);
        let mut houses = vec![data(House::Neutral, vec![n]), data(House::Alliance, vec![a])];
        let params = Params::default();
        let fresh = Markets::new(&houses, &params);
        let all = fresh.opportunities(&alliance());
        assert!(!all[0].stale && all[0].class != Class::Speculative);
        assert_eq!(fresh.allocate(&alliance(), &all).len(), 1);
        // The same books, Blackwater's 7 hours old.
        houses[0].age_secs = EXECUTABLE_AGE_SECS + 3_600;
        let old = Markets::new(&houses, &params);
        let all = old.opportunities(&alliance());
        assert_eq!(all.len(), 1, "still compared");
        assert!(all[0].stale);
        assert_eq!(all[0].class, Class::Speculative);
        assert!(old.allocate(&alliance(), &all).is_empty(), "never planned");
    }

    #[test]
    fn a_house_at_a_glance() {
        let mut a = quote(1, 100, 110, 1_000, Some(50.0));
        a.auctions = 40;
        a.change_24h = Some(5.0);
        let mut home = data(House::Alliance, vec![a, quote(2, 2_000, 2_000, 10, None)]);
        home.history.insert(1, vec![100, 100, 104, 102, 108, 110, 109, 110]);
        let houses = vec![home, data(House::Neutral, vec![quote(1, 220, 220, 100, Some(50.0))])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let o = m.overview(House::Alliance).unwrap();
        assert_eq!((o.items, o.auctions, o.units, o.outliers), (2, 41, 1_010, 0));
        // The gem nobody is seen buying is an asking price, kept apart.
        assert_eq!((o.listed_value, o.dormant_items, o.dormant_value), (1_000 * 110, 1, 10 * 2_000));
        assert_eq!((o.units_per_day, o.turnover_per_day, o.sales), (Some(50.0), Some(5_500), SalesSource::Regional));
        assert!((o.days_of_supply.unwrap() - 110_000.0 / 5_500.0).abs() < 1e-9);
        assert_eq!((o.with_sales, o.with_history), (0.5, 0.5));
        assert_eq!(o.change_24h, None, "too few items to speak of the market's move");
        let goods = o.categories.iter().find(|c| c.category == "Trade Goods").unwrap();
        assert_eq!((goods.items, goods.listed_value, goods.turnover_per_day, goods.price_index), (1, 110_000, Some(5_500), Some(1.0)));
        let n = m.overview(House::Neutral).unwrap();
        assert_eq!(n.sales, SalesSource::Scaled);
        assert_eq!(n.units_per_day, Some(5.0), "the region's figure scaled to a tenth of the supply");
        assert_eq!(n.categories[0].price_index, Some(2.0), "twice the cheapest house for the category");
        assert!(m.overview(House::Horde).is_none());
    }

    #[test]
    fn where_to_sell_what_is_held() {
        // 20 gems held by an Alliance character. Its own house pays 10s a
        // gem, Blackwater 14s (15 % cut), the Horde 30s (out of reach).
        let gem = |price: Copper, qty: u64| {
            let mut q = quote(2, price, price, qty, Some(100.0));
            q.auctions = 20;
            q
        };
        let houses = vec![data(House::Alliance, vec![gem(1_000, 500)]), data(House::Horde, vec![gem(3_000, 500)]), data(House::Neutral, vec![gem(1_400, 50)])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let l = m.liquidate(2, 20, &alliance()).unwrap();
        assert_eq!(l.houses.iter().map(|s| s.house).collect::<Vec<_>>(), vec![House::Alliance, House::Horde, House::Neutral], "the character's own house first");
        let (home, horde, black) = (&l.houses[0], &l.houses[1], &l.houses[2]);
        assert_eq!((home.sell_unit, home.cut, home.net), (999, 999, 20 * 999 - 999));
        assert_eq!((black.sell_unit, black.cut, black.net), (1_399, 4_197, 20 * 1_399 - 4_197));
        assert_eq!((horde.access, black.access), (Access::None, Access::Direct));
        assert!(horde.net > black.net, "the Horde would pay most, and is no advice for this character");
        assert_eq!(l.best, Some(House::Neutral));
        assert_eq!(l.gain, black.net - home.net);
        assert!(l.speculative, "nobody has been seen buying at Blackwater: its price is an asking price");
        assert!(!l.vendor_better && l.vendor.is_none());
        // 20 gems at a tenth of 100 a day: two days at home. Blackwater's
        // sales are the region's scaled to its tenth of the supply, 10 a
        // day, and the 20 gems would be two sevenths of what is on sale
        // there: the market clears the 70 in 7 days (a tenth of its sales
        // would take 20).
        assert!((home.days_to_sell.unwrap() - 2.0).abs() < 1e-9);
        assert!((black.days_to_sell.unwrap() - 7.0).abs() < 1e-9);
        assert_eq!((home.sales, black.sales), (SalesSource::Regional, SalesSource::Scaled));

        // With no character every house is looked at: the Horde's.
        let anyone = Trader { home: None, ..alliance() };
        let l = m.liquidate(2, 20, &anyone).unwrap();
        assert_eq!((l.best, l.gain), (Some(House::Horde), 0));

        // A few coppers more elsewhere are not worth the trip.
        let houses = vec![data(House::Alliance, vec![gem(1_000, 500)]), data(House::Neutral, vec![gem(1_200, 50)])];
        let m = Markets::new(&houses, &params);
        let l = m.liquidate(2, 20, &alliance()).unwrap();
        assert!(l.houses[1].net > l.houses[0].net);
        assert_eq!((l.best, l.gain, l.speculative), (Some(House::Alliance), 0, false));
        assert!(m.liquidate(2, 0, &alliance()).is_none());
        assert!(m.liquidate(77, 5, &alliance()).is_none(), "an item no house lists");
    }

    #[test]
    fn a_merchant_can_pay_more_than_any_house() {
        // Ore a merchant buys at 1s, listed at 60c: the house nets less.
        let mut q = quote(1, 60, 60, 1_000, Some(200.0));
        q.auctions = 30;
        let houses = vec![data(House::Alliance, vec![q])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let l = m.liquidate(1, 10, &alliance()).unwrap();
        assert_eq!(l.vendor, Some(1_000));
        assert!(l.vendor_better && l.houses[0].net < 1_000);
        // The deposit is counted: 60 % of the merchant's price for a day.
        assert_eq!(l.houses[0].deposit, 600);
    }

    #[test]
    fn a_bargain_in_one_house_stands_among_the_trades() {
        use crate::trading::{find_flips, FlipParams, Reference, ReferenceKind};
        // A gem usually worth 20s, one seller asks 10s: 40 a day sell.
        let mut q = quote(2, 1_000, 2_000, 300, Some(40.0));
        q.auctions = 25;
        let houses = vec![data(House::Alliance, vec![q])];
        let params = Params::default();
        let m = Markets::new(&houses, &params);
        let refs: HashMap<ItemId, Reference> = [(2, Reference { price: 2_000, kind: ReferenceKind::SnapshotMedian })].into_iter().collect();
        let flips = find_flips(&houses[0].book, &refs, &FlipParams { budget: 1_000_000, ..Default::default() });
        assert_eq!(flips.len(), 1);
        let f = &flips[0];
        let o = m.flip(House::Alliance, f).unwrap();
        assert_eq!((o.buy, o.sell, o.access, o.class), (House::Alliance, House::Alliance, Access::Direct, Class::ImmediateFlip));
        assert_eq!((o.quantity, o.buy_total, o.sell_unit, o.net_profit, o.transfer), (f.quantity, f.total_cost, f.sell_unit, f.total_profit, 0));
        assert_eq!(o.net_revenue - o.buy_total - o.deposit_loss, o.net_profit, "the sum adds up");
        // The player's tenth of 40 a day takes the lot in quantity / 4 days.
        assert!((o.days_to_sell - f.quantity as f64 / 4.0).abs() < 1e-9);
        assert!(o.score > 0 && o.score <= 100);
        assert!(m.flip(House::Horde, f).is_none(), "a house without prices");
        // Among the other trades it is ranked like any of them.
        let small = Opportunity { net_profit: 8, score: 99, item_id: 9, ..o.clone() };
        let mut all = vec![Opportunity { access: Access::None, score: 100, ..o.clone() }, small, o.clone()];
        rank(&mut all, 500);
        assert_eq!(all.iter().map(|x| (x.access, x.item_id)).collect::<Vec<_>>(), vec![(Access::Direct, 2), (Access::Direct, 9), (Access::None, 2)], "reachable first, a few coppers after what is worth the trip");
    }

    #[test]
    fn weights_set_by_hand_keep_the_score_within_100() {
        let w = Weights { margin: 3.0, daily_return: 1.0, liquidity: -5.0, confidence: f64::NAN, time: 0.0, stability: 0.0, room: 0.0 }.normalised();
        assert!((w.margin - 0.75).abs() < 1e-12 && (w.daily_return - 0.25).abs() < 1e-12);
        assert_eq!((w.liquidity, w.confidence), (0.0, 0.0));
        let zero = Weights { margin: 0.0, daily_return: 0.0, liquidity: 0.0, confidence: 0.0, time: 0.0, stability: 0.0, room: 0.0 };
        assert_eq!(zero.normalised(), Weights::default());
        let d = Weights::default().normalised();
        assert!((d.margin + d.daily_return + d.liquidity + d.confidence + d.time + d.stability + d.room - 1.0).abs() < 1e-12);
    }
}
