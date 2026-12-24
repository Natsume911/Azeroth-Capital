//! Cross-market intelligence for a character: the three auction houses of
//! its region and ruleset side by side, and the trades between them it can
//! make, in words ([`capital_core::cross`] has the sums).
//!
//! The houses compared are always of one region and one ruleset: the
//! others are separate economies, and nothing moves between them.

use std::sync::Arc;
use std::collections::HashMap;

use serde::Serialize;

use capital_core::character::Character;
use capital_core::cross::{rank, Access, Class, HouseData, HouseItem, Liquidation, Markets, Opportunity, Params, SalesSource, Trader};
use capital_core::market::{House, MarketKey};
use capital_core::{ItemId, Timestamp, DAY};

use crate::analysis::{book_for, coins, tr};
use crate::{Engine, Result, Settings};

/// Prices older than this are not compared.
const STALE_SECS: i64 = 2 * DAY;
/// Trades listed in a view.
const MAX_OPPORTUNITIES: usize = 200;
/// Items of the stock listed in a view.
const MAX_STOCK: usize = 150;

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct HouseOverview {
    pub house: String,
    pub name: String,
    /// `direct`, `with_alt` or `none`: whether the character trades there.
    pub access: String,
    pub items: u32,
    pub auctions: u64,
    pub units: u64,
    pub listed_value: i64,
    pub outliers: u32,
    /// Items not seen selling once a week, and their asking prices.
    pub dormant_items: u32,
    pub dormant_value: i64,
    pub units_per_day: Option<f64>,
    pub turnover_per_day: Option<i64>,
    /// `measured`, `regional`, `scaled` or `none`.
    pub sales: String,
    pub days_of_supply: Option<f64>,
    pub median_price: i64,
    pub change_24h: Option<f64>,
    pub change_7d: Option<f64>,
    pub change_30d: Option<f64>,
    pub volatility: Option<f64>,
    pub age_secs: i64,
    pub with_sales: f64,
    pub with_history: f64,
    pub confidence: u8,
    pub cut_percent: f64,
    /// How large this faction house is against the region's average one,
    /// by listings: the factor the feed's sales a day (the region's average
    /// for a house) are sized by here. `None` for Blackwater or before the
    /// sizes of the houses were downloaded.
    #[serde(default)]
    pub house_factor: Option<f64>,
    pub categories: Vec<CategoryView>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct CategoryView {
    pub category: String,
    pub items: u32,
    pub listed_value: i64,
    pub turnover_per_day: Option<i64>,
    pub days_of_supply: Option<f64>,
    pub liquidity: u8,
    pub price_index: Option<f64>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct ReasonView {
    pub factor: String,
    pub value: f64,
    pub points: f64,
}

/// A trade between two houses, with its costs and what it rests on.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct OpportunityView {
    pub item_id: u32,
    pub name: String,
    pub buy: String,
    pub sell: String,
    /// `direct`, `with_alt` or `none`.
    pub access: String,
    /// `immediate_flip`, `high_liquidity`, `low_competition`,
    /// `cross_market_arbitrage`, `speculative`, `saturation_risk`,
    /// `capital_trap`, `inaccessible`.
    pub class: String,
    pub class_name: String,
    pub quantity: u64,
    pub buy_unit: i64,
    pub buy_total: i64,
    pub exact_depth: bool,
    pub sell_unit: i64,
    pub gross: i64,
    pub cut: i64,
    pub transfer: i64,
    pub deposit: i64,
    pub deposit_loss: i64,
    pub net_revenue: i64,
    pub net_profit: i64,
    pub profit_unit: i64,
    pub capital: i64,
    pub roi: f64,
    pub days_to_sell: f64,
    pub daily_return: f64,
    pub liquidity_adjusted: f64,
    pub break_even: i64,
    pub max_buy: i64,
    pub max_quantity: u64,
    pub max_investment: i64,
    pub liquidity: u8,
    pub confidence: u8,
    pub sales: String,
    /// The destination's price today over its own month's median.
    pub spike: Option<f64>,
    pub score: u8,
    pub reasons: Vec<ReasonView>,
    /// The route in words.
    pub route: String,
    /// The sum in sentences, and what to mind.
    pub lines: Vec<String>,
    /// The trade's range, from the destination's price bands; "not
    /// measured" where its sales are a scaled estimate.
    #[serde(default)]
    pub outcome: Option<capital_core::outcome::Outcome>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct CrossMarketView {
    /// Region and ruleset the houses belong to.
    pub region: String,
    pub ruleset: String,
    pub character: String,
    pub character_id: String,
    /// The character's own house (`alliance`, `horde`; empty without one).
    pub home: String,
    pub other_faction_character: bool,
    pub capital: i64,
    pub houses: Vec<HouseOverview>,
    /// Houses with no prices, or prices too old to compare.
    pub missing: Vec<String>,
    /// Every trade that pays, the best first.
    pub opportunities: Vec<OpportunityView>,
    /// The character's gold over the trades it can make itself.
    pub plan: Vec<OpportunityView>,
    /// The answer to "what is the best trade I can make now", in a sentence.
    pub best: String,
    /// Where to sell what the character's side holds (bags, bank, mail):
    /// what gains most by leaving its own house first.
    pub stock: Vec<LiquidationView>,
    /// What the stock gains in all by being sold where the advice says.
    pub stock_gain: i64,
    pub notes: Vec<String>,
}

/// What selling a lot brings at one house.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct SaleAtView {
    pub house: String,
    pub name: String,
    pub access: String,
    pub sell_unit: i64,
    pub net: i64,
    pub cut: i64,
    pub deposit: i64,
    pub deposit_loss: i64,
    pub days_to_sell: Option<f64>,
    pub sales: String,
    pub liquidity: u8,
    pub confidence: u8,
    pub outlier: bool,
}

/// Where to sell units the player holds.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct LiquidationView {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    pub houses: Vec<SaleAtView>,
    pub vendor: Option<i64>,
    /// The house to sell at (`alliance`, `horde`, `neutral`; empty: none).
    pub best: String,
    pub best_name: String,
    pub best_net: i64,
    /// What the character's own house would bring.
    pub home_net: Option<i64>,
    pub gain: i64,
    pub vendor_better: bool,
    pub speculative: bool,
    /// The advice in a sentence.
    pub line: String,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct HouseItemView {
    pub house: String,
    pub name: String,
    pub access: String,
    pub min: i64,
    pub market: i64,
    pub median: i64,
    pub history_median: Option<i64>,
    pub quantity: u64,
    pub auctions: u32,
    pub sold_per_day: Option<f64>,
    pub sales: String,
    pub sell_through: Option<f64>,
    pub days_of_supply: Option<f64>,
    pub volatility: Option<f64>,
    pub change_7d: Option<f64>,
    pub change_30d: Option<f64>,
    pub spread: f64,
    pub net_unit: i64,
    pub days_to_sell: Option<f64>,
    /// (units, what buying them costs)
    pub buy_costs: Vec<(u64, i64)>,
    pub exact_depth: bool,
    pub liquidity: u8,
    pub confidence: u8,
    pub outlier: bool,
    pub against_history: Option<f64>,
    /// Today's market value over the average price buyers paid for the
    /// item in the region lately (over 3: an ask, not the market).
    #[serde(default)]
    pub against_sales: Option<f64>,
    /// Daily market values, oldest first (the spread chart's series).
    pub history: Vec<i64>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct ItemComparisonView {
    pub item_id: u32,
    pub name: String,
    pub houses: Vec<HouseItemView>,
    /// Where to buy and where to sell among the houses the character reaches.
    pub buy_at: String,
    pub sell_at: String,
    /// The trades of this item between the houses.
    pub opportunities: Vec<OpportunityView>,
    pub lines: Vec<String>,
}

pub(crate) fn house_name(settings: &Settings, house: House) -> String {
    match house {
        House::Alliance => tr(settings, "Alleanza", "Alliance"),
        House::Horde => tr(settings, "Orda", "Horde"),
        House::Neutral => "Blackwater".to_string(),
    }
}

fn access_key(a: Access) -> &'static str {
    match a {
        Access::Direct => "direct",
        Access::WithAlt => "with_alt",
        Access::None => "none",
    }
}

fn sales_key(s: SalesSource) -> &'static str {
    match s {
        SalesSource::Measured => "measured",
        SalesSource::Regional => "regional",
        SalesSource::Scaled => "scaled",
        SalesSource::None => "none",
    }
}

fn class_key(c: Class) -> &'static str {
    match c {
        Class::ImmediateFlip => "immediate_flip",
        Class::HighLiquidity => "high_liquidity",
        Class::LowCompetition => "low_competition",
        Class::CrossMarketArbitrage => "cross_market_arbitrage",
        Class::Speculative => "speculative",
        Class::SaturationRisk => "saturation_risk",
        Class::CapitalTrap => "capital_trap",
        Class::Inaccessible => "inaccessible",
    }
}

fn class_name(settings: &Settings, c: Class) -> String {
    match c {
        Class::ImmediateFlip => tr(settings, "Flip immediato", "Immediate flip"),
        Class::HighLiquidity => tr(settings, "Alta liquidità", "High liquidity"),
        Class::LowCompetition => tr(settings, "Poca concorrenza", "Low competition"),
        Class::CrossMarketArbitrage => tr(settings, "Arbitraggio tra mercati", "Cross-market arbitrage"),
        Class::Speculative => tr(settings, "Speculativa", "Speculative"),
        Class::SaturationRisk => tr(settings, "Mercato saturo", "Saturation risk"),
        Class::CapitalTrap => tr(settings, "Capitale fermo", "Capital trap"),
        Class::Inaccessible => tr(settings, "Mercato non raggiungibile", "Inaccessible market"),
    }
}

fn sales_text(settings: &Settings, s: SalesSource) -> String {
    match s {
        SalesSource::Measured => tr(settings, "vendite misurate su questa casa", "sales measured at this house"),
        SalesSource::Regional => tr(
            settings,
            "vendite: media regionale per casa, riportata alle dimensioni di questa casa quando note (stima della fonte)",
            "sales: the region's average for a house, sized to this house when its size is known (the source's estimate)",
        ),
        SalesSource::Scaled => tr(settings, "vendite: media regionale ridotta alla quota di offerta di questa casa (nostra stima)", "sales: the region's average scaled to this house's share of the supply (our estimate)"),
        SalesSource::None => tr(settings, "vendite non note", "sales not known"),
    }
}

/// The houses of a region and ruleset whose sales a day are measured by
/// auctionhouse.tk.gg (and over how many hours), and the items it counts
/// as estimates only: the words of a measured figure name it.
struct TkLabels {
    hours: std::collections::HashMap<String, f64>,
    estimates: std::collections::HashSet<ItemId>,
}

impl TkLabels {
    fn of(engine: &Engine, market: &MarketKey, now: Timestamp) -> Result<TkLabels> {
        let mut hours = std::collections::HashMap::new();
        for h in House::ALL {
            let o = engine.sales_origin(&market.with_house(h), now)?;
            if o.by_tk() {
                hours.insert(h.as_str().to_string(), o.hours);
            }
        }
        let mut estimates = std::collections::HashSet::new();
        if !hours.is_empty() {
            for id in engine.tk_estimate_items()? {
                estimates.insert(id);
            }
        }
        Ok(TkLabels { hours, estimates })
    }

    /// Says where a measured figure comes from, in the trades sold at a
    /// house whose sales the site measures.
    fn apply(&self, settings: &Settings, views: &mut [OpportunityView]) {
        if self.hours.is_empty() {
            return;
        }
        let generic = sales_text(settings, SalesSource::Measured);
        for v in views.iter_mut().filter(|v| v.sales == "measured") {
            let Some(h) = self.hours.get(&v.sell) else { continue };
            let words = crate::tk::tk_words(settings, *h, self.estimates.contains(&v.item_id));
            for line in v.lines.iter_mut() {
                if line.contains(&generic) {
                    *line = line.replace(&generic, &words);
                }
            }
        }
    }
}

fn percent(x: f64) -> String {
    format!("{:.0}%", x * 100.0)
}

fn days(settings: &Settings, d: f64) -> String {
    if d < 1.0 {
        tr(settings, "meno di un giorno", "under a day")
    } else if d < 1.5 {
        tr(settings, "circa un giorno", "about a day")
    } else {
        format!("{} {:.0} {}", tr(settings, "circa", "about"), d, tr(settings, "giorni", "days"))
    }
}

fn opportunity_view(settings: &Settings, o: &Opportunity) -> OpportunityView {
    let t = |it: &str, en: &str| tr(settings, it, en);
    let (from, to) = (house_name(settings, o.buy), house_name(settings, o.sell));
    let route = match o.access {
        Access::Direct if o.buy == o.sell => format!(
            "{} {from} {}",
            t("Compra alla casa", "Buy at the"),
            t("e rimetti in vendita lì: oggi costa meno del suo prezzo solito.", "and list it again there: today it costs less than its usual price.")
        ),
        Access::Direct if o.sell == House::Neutral => format!("{} {from}, {} Blackwater (Booty Bay, Gadgetzan, Everlook).", t("Compra alla casa", "Buy at the"), t("porta e vendi a", "carry to and sell at")),
        Access::Direct if o.buy == House::Neutral => format!("{} Blackwater (Booty Bay, Gadgetzan, Everlook), {} {to}.", t("Compra a", "Buy at"), t("vendi alla casa", "sell at the")),
        Access::Direct => format!("{} {from}, {} {to}.", t("Compra alla casa", "Buy at the"), t("vendi alla casa", "sell at the")),
        Access::WithAlt => format!(
            "{} {from}; {} {to}.",
            t("Compra alla casa", "Buy at the"),
            t("passa la merce al tuo personaggio dell'altra fazione con un'asta a Blackwater, che la vende alla casa", "hand the goods to your character of the other faction through a Blackwater auction, who sells them at the")
        ),
        Access::None => format!("{} {from} → {to}: {}", t("Casa", "House"), t("non hai un personaggio dell'altra fazione in questo ruleset.", "you have no character of the other faction in this ruleset.")),
    };
    let mut lines = vec![
        format!(
            "{} {} × {} {} {} ({} {}){}.",
            t("Compra", "Buy"),
            o.quantity,
            o.name,
            t("a", "at"),
            coins(&settings.language, o.buy_total),
            coins(&settings.language, o.buy_unit),
            t("l'uno", "each"),
            if o.exact_depth { t(", risalendo le inserzioni", ", walking up the listings") } else { t(", al valore di mercato della parte più economica", ", at the market value of the cheapest part") }
        ),
        format!(
            "{} {} {}: {} {}, {} {} ({}).",
            t("Vendi a", "Sell at"),
            coins(&settings.language, o.sell_unit),
            t("l'uno", "each"),
            t("lordo", "gross"),
            coins(&settings.language, o.gross),
            t("la casa trattiene", "the house keeps"),
            coins(&settings.language, o.cut),
            percent(o.cut as f64 / o.gross.max(1) as f64)
        ),
    ];
    if o.transfer > 0 {
        lines.push(format!(
            "{} {}: {}",
            t("Passaggio tra i tuoi personaggi:", "Hand-off between your characters:"),
            coins(&settings.language, o.transfer),
            t("il taglio di Blackwater su un'asta al prezzo d'acquisto. Chiunque può comprarla prima del tuo altro personaggio: a quel prezzo perdi solo il taglio.", "Blackwater's cut on an auction at the purchase price. Anyone can buy it before your other character does: at that price you lose only the cut.")
        ));
    }
    if o.deposit > 0 {
        lines.push(format!("{} {}, {} {} ({}).", t("Deposito per un giorno:", "Deposit for a day:"), coins(&settings.language, o.deposit), t("di cui atteso perso", "of which expected lost"), coins(&settings.language, o.deposit_loss), t("torna a ogni vendita", "it comes back on every sale")));
    }
    lines.push(format!(
        "{} {} = {} − {} − {} − {}. {} {} ({} {}), {} {}.",
        t("Profitto netto", "Net profit"),
        coins(&settings.language, o.net_profit),
        coins(&settings.language, o.net_revenue),
        coins(&settings.language, o.buy_total),
        coins(&settings.language, o.transfer),
        coins(&settings.language, o.deposit_loss),
        t("Rendimento", "Return"),
        percent(o.roi),
        t("capitale", "capital"),
        coins(&settings.language, o.capital),
        percent(o.daily_return),
        t("al giorno", "a day")
    ));
    lines.push(format!(
        "{} {}: {} ({}).",
        t("Tempo per vendere tutto", "Time to sell it all"),
        days(settings, o.days_to_sell),
        t("la tua quota delle vendite della casa, o di più se i tuoi sono buona parte di ciò che è in vendita", "your share of the house's sales, or more where yours are much of what is on sale"),
        sales_text(settings, o.sales)
    ));
    lines.push(format!(
        "{} {}; {} {}; {} {} ({}).",
        t("Pareggio vendendo a", "Break-even selling at"),
        coins(&settings.language, o.break_even),
        t("non pagare più di", "pay no more than"),
        coins(&settings.language, o.max_buy),
        t("al massimo", "at most"),
        o.max_quantity,
        coins(&settings.language, o.max_investment)
    ));
    match o.class {
        Class::Speculative if o.stale => lines.push(t(
            "Speculativa: i prezzi di una delle due case hanno più di 6 ore. Il confronto resta, ma non è un'operazione da fare finché non si aggiornano.",
            "Speculative: one of the two houses has prices over 6 hours old. The comparison stays, but it is no trade to make until they are refreshed.",
        )),
        Class::Speculative if o.sales == SalesSource::Scaled => lines.push(t(
            "Speculativa: a Blackwater nessuno è stato visto comprare (le vendite lì sono una nostra stima dalla media regionale). Il prezzo in vendita è quello che chiedono i venditori, non quello che pagano i compratori.",
            "Speculative: nobody has been seen buying at Blackwater (sales there are our estimate from the region's average). The price listed is what sellers ask, not what buyers pay.",
        )),
        Class::Speculative if o.spike.is_some_and(|r| r > capital_core::cross::SPIKE) => lines.push(format!(
            "{} {:.1} {}",
            t("Speculativa: dove vendi il prezzo di oggi è", "Speculative: where you sell today's price is"),
            o.spike.unwrap_or(0.0),
            t("volte la mediana del suo mese. Un picco così può rientrare prima che tu abbia venduto.", "times its month's median. A spike like that can be gone before you have sold.")
        )),
        Class::Speculative => lines.push(t("Speculativa: i dati dietro questa cifra sono pochi o lontani dal resto (affidabilità bassa).", "Speculative: the data behind this figure is thin or far from the rest (low confidence).")),
        Class::CapitalTrap => lines.push(t("Capitale fermo: a questo ritmo di vendite l'oro resta bloccato per settimane.", "Capital trap: at this pace of sales the gold stays tied up for weeks.")),
        Class::SaturationRisk => lines.push(t("Mercato saturo: dove vendi ci sono già molti giorni di offerta.", "Saturation risk: where you sell there are already many days of supply.")),
        Class::Inaccessible => lines.push(t("Non eseguibile da questo personaggio: una casa è dell'altra fazione.", "Not executable by this character: one house is the other faction's.")),
        _ => {}
    }
    OpportunityView {
        item_id: o.item_id,
        name: o.name.clone(),
        buy: o.buy.as_str().to_string(),
        sell: o.sell.as_str().to_string(),
        access: access_key(o.access).to_string(),
        class: class_key(o.class).to_string(),
        class_name: class_name(settings, o.class),
        quantity: o.quantity,
        buy_unit: o.buy_unit,
        buy_total: o.buy_total,
        exact_depth: o.exact_depth,
        sell_unit: o.sell_unit,
        gross: o.gross,
        cut: o.cut,
        transfer: o.transfer,
        deposit: o.deposit,
        deposit_loss: o.deposit_loss,
        net_revenue: o.net_revenue,
        net_profit: o.net_profit,
        profit_unit: o.profit_unit,
        capital: o.capital,
        roi: o.roi,
        days_to_sell: o.days_to_sell,
        daily_return: o.daily_return,
        liquidity_adjusted: o.liquidity_adjusted,
        break_even: o.break_even,
        max_buy: o.max_buy,
        max_quantity: o.max_quantity,
        max_investment: o.max_investment,
        liquidity: o.liquidity,
        confidence: o.confidence,
        sales: sales_key(o.sales).to_string(),
        spike: o.spike,
        score: o.score,
        reasons: o.reasons.iter().map(|r| ReasonView { factor: r.factor.clone(), value: r.value, points: r.points }).collect(),
        route,
        lines,
        outcome: None,
    }
}

/// The range of each trade, from the bands of the house it sells at.
struct TradeRanges {
    bands: std::collections::HashMap<House, crate::calibrate::Bands>,
    draws: capital_core::outcome::Draws,
}

impl TradeRanges {
    fn new(engine: &Engine, market: &MarketKey) -> Result<TradeRanges> {
        let mut bands = std::collections::HashMap::new();
        for h in House::ALL {
            bands.insert(h, engine.bands(&market.with_house(h))?);
        }
        let rho = bands.get(&market.house).and_then(|b| b.price_ok()).map_or(0.0, |p| p.rho);
        Ok(TradeRanges { bands, draws: capital_core::outcome::Draws::new(capital_core::outcome::SCENARIOS, capital_core::outcome::SEED, rho) })
    }

    fn of(&self, data: &[HouseData], o: &Opportunity) -> (capital_core::outcome::Outcome, Option<capital_core::outcome::Sample>) {
        let none = capital_core::calibration::PriceBands::default();
        let bands = self.bands.get(&o.sell).and_then(|b| b.price_ok()).unwrap_or(&none);
        match data.iter().find(|d| d.house == o.sell) {
            Some(d) => capital_core::outcome::carry_outcome(&d.book, bands, o, &self.draws),
            None => (capital_core::outcome::Outcome::point(o.net_profit, capital_core::outcome::Evidence::FirstEstimate), None),
        }
    }

    fn view(&self, settings: &Settings, data: &[HouseData], o: &Opportunity) -> OpportunityView {
        let mut v = opportunity_view(settings, o);
        v.outcome = Some(self.of(data, o).0);
        v
    }
}

/// The houses of `market`'s region and ruleset with prices fresh enough to
/// compare, and the ones without. Of the stored settings (`settings`): shared
/// by all who ask ([`Engine::shared`]).
fn load(engine: &Engine, settings: &Settings, market: &MarketKey, now: Timestamp) -> Result<Arc<(Vec<HouseData>, Vec<House>)>> {
    engine.shared(&format!("houses:{}", market.with_house(House::Neutral).id()), now, || read_houses(engine, settings, market, now))
}

/// The trades between those houses open to `trader`, every one, in the
/// order they are found.
fn trades_of(engine: &Engine, markets: &Markets, market: &MarketKey, trader: &Trader, now: Timestamp) -> Result<Arc<Vec<Opportunity>>> {
    engine.shared(&format!("trades:{}:{trader:?}", market.with_house(House::Neutral).id()), now, || Ok(markets.opportunities(trader)))
}

fn read_houses(engine: &Engine, settings: &Settings, market: &MarketKey, now: Timestamp) -> Result<(Vec<HouseData>, Vec<House>)> {
    let db = engine.db();
    let (mut houses, mut missing) = (Vec::new(), Vec::new());
    // An item a hotfix moved counts only its days since its new level
    // (`crate::hotfix`): its week's change, its usual price, its spread.
    let regimes = crate::hotfix::regimes_of(&db, market)?;
    for house in House::ALL {
        let key = market.with_house(house);
        let Some((snapshot, book)) = book_for(&db, settings, &key)? else {
            missing.push(house);
            continue;
        };
        let age_secs = (now - snapshot.taken_at).max(0);
        if age_secs > STALE_SECS {
            missing.push(house);
            continue;
        }
        let observed_hours = db.sales_observation(&key, now - 7 * DAY).map(|(secs, _)| secs as f64 / 3_600.0).unwrap_or(0.0);
        // One market value a day, the day's last, oldest first.
        let mut history: HashMap<ItemId, Vec<i64>> = HashMap::new();
        for (item, points) in crate::analysis::month_of(&db, &key, now)?.iter() {
            let (item, points) = (*item, crate::analysis::from(points, now - 31 * DAY));
            let mut days: Vec<(i64, i64)> = Vec::new();
            for p in crate::hotfix::since_level(&regimes, item, now, points) {
                let day = p.at.div_euclid(DAY);
                match days.last_mut() {
                    Some(last) if last.0 == day => last.1 = p.price,
                    _ => days.push((day, p.price)),
                }
            }
            history.insert(item, days.into_iter().map(|d| d.1).collect());
        }
        houses.push(HouseData { house, book, age_secs, observed_hours, history });
    }
    Ok((houses, missing))
}

fn trader_of(character: Option<&Character>, all: &[Character], market: &MarketKey, floors: &[Option<u32>]) -> Trader {
    let home = character.and_then(|c| House::for_faction(&c.faction));
    let other = home.and_then(|h| h.opposite());
    let other_faction_character = all.iter().any(|c| !c.profile_only() && Some(c.id.as_str()) != character.map(|x| x.id.as_str()) && other.is_some_and(|o| c.trades_in(&market.with_house(o)) && House::for_faction(&c.faction) == Some(o)));
    // (One with auctions at Blackwater's stands there, whatever its level.)
    let blackwater = character.map_or(true, |c| {
        c.level == 0
            || c.holdings.iter().any(|h| h.listed_house.as_deref() == Some(House::Neutral.as_str()))
            || capital_core::world::blackwater_in_reach(c.level, floors)
    });
    Trader { home, other_faction_character, capital: character.map(|c| c.money).unwrap_or(0), blackwater }
}

/// The game's highest level.
const TOP_LEVEL: u32 = 60;

/// The lowest levels of the zones Blackwater's houses stand in
/// ([`crate::world::zone_floors`]): asked when one of `characters` may be
/// too young for them (the zones go up to the highest level).
fn blackwater_floors<'a>(db: &capital_store::Store, characters: impl IntoIterator<Item = &'a Character>) -> Result<Vec<Option<u32>>> {
    if characters.into_iter().all(|c| c.level == 0 || c.level >= TOP_LEVEL) {
        return Ok(Vec::new());
    }
    Ok(crate::world::zone_floors(db, capital_core::world::BLACKWATER_LANDS)?.into_values().collect())
}

fn params_of(settings: &Settings) -> Params {
    Params { share: settings.market_share.clamp(0.01, 1.0), weights: settings.cross_weights.clone(), ..Default::default() }
}

/// What the trader's side holds unbound in bags, bank and mail: every
/// character of the home faction in this region and ruleset (they mail
/// each other), or the character alone when it has no faction house.
/// Less what they keep for their paths and raid nights
/// ([`Engine::free_units`]), as the stock page.
fn holdings(engine: &Engine, character: Option<&Character>, all: &[Character], market: &MarketKey, home: Option<House>, now: Timestamp) -> Result<Vec<(ItemId, u64)>> {
    let market = home.map_or_else(|| market.clone(), |h| market.with_house(h));
    let side: Vec<Character> = match home {
        Some(_) => all.iter().filter(|c| !c.profile_only() && c.trades_in(&market)).cloned().collect(),
        None => character.cloned().into_iter().collect(),
    };
    Ok(engine.free_units(&market, &side, now)?.into_iter().filter(|(_, n)| *n > 0).collect())
}

fn liquidation_view(settings: &Settings, l: &Liquidation, home: Option<House>) -> LiquidationView {
    let t = |it: &str, en: &str| tr(settings, it, en);
    let houses: Vec<SaleAtView> = l
        .houses
        .iter()
        .map(|s| SaleAtView {
            house: s.house.as_str().to_string(),
            name: house_name(settings, s.house),
            access: access_key(s.access).to_string(),
            sell_unit: s.sell_unit,
            net: s.net,
            cut: s.cut,
            deposit: s.deposit,
            deposit_loss: s.deposit_loss,
            days_to_sell: s.days_to_sell,
            sales: sales_key(s.sales).to_string(),
            liquidity: s.liquidity,
            confidence: s.confidence,
            outlier: s.outlier,
        })
        .collect();
    let best = l.best.and_then(|b| l.houses.iter().find(|s| s.house == b));
    let home_net = home.and_then(|h| l.houses.iter().find(|s| s.house == h)).map(|s| s.net);
    let time = |d: Option<f64>| d.map(|d| days(settings, d)).unwrap_or_else(|| t("tempo non noto", "time not known"));
    let line = match (best, l.vendor) {
        (Some(b), Some(v)) if l.vendor_better => format!(
            "{} {}, {} {} ({} {}).",
            t("Vendi a un mercante: paga", "Sell to a merchant: it pays"),
            coins(&settings.language, v),
            t("più dei", "more than the"),
            coins(&settings.language, b.net),
            t("netti alla casa", "net at the"),
            house_name(settings, b.house)
        ),
        (None, Some(v)) => format!("{} {}: {}", t("Vendi a un mercante per", "Sell to a merchant for"), coins(&settings.language, v), t("in nessuna casa che raggiungi si vede vendere.", "it is not seen selling at any house you reach.")),
        (Some(b), _) if l.gain > 0 => format!(
            "{} {}: {} {} {} {} (+{}), {}.{}",
            t("Vendi a", "Sell at"),
            house_name(settings, b.house),
            coins(&settings.language, b.net),
            t("netti contro", "net against"),
            coins(&settings.language, home_net.unwrap_or(0)),
            t("alla tua casa", "at your own house"),
            coins(&settings.language, l.gain),
            time(b.days_to_sell),
            if l.speculative {
                format!(" {}", t("Lì nessuno è stato visto comprare: quel prezzo è quanto chiedono i venditori.", "Nobody has been seen buying there: that price is what sellers ask."))
            } else {
                String::new()
            }
        ),
        (Some(b), _) => format!("{} {}: {} {}, {}.", t("Vendi alla casa", "Sell at the"), house_name(settings, b.house), coins(&settings.language, b.net), t("netti", "net"), time(b.days_to_sell)),
        (None, None) => t("In nessuna casa che raggiungi si vede vendere.", "It is not seen selling at any house you reach."),
    };
    LiquidationView {
        item_id: l.item_id,
        name: l.name.clone(),
        quantity: l.quantity,
        houses,
        vendor: l.vendor,
        best: best.map(|b| b.house.as_str().to_string()).unwrap_or_default(),
        best_name: best.map(|b| house_name(settings, b.house)).unwrap_or_default(),
        best_net: best.map(|b| b.net).unwrap_or(0),
        home_net,
        gain: l.gain,
        vendor_better: l.vendor_better,
        speculative: l.speculative,
        line,
    }
}

fn house_item_view(settings: &Settings, trader: &Trader, data: &[HouseData], item: ItemId, h: &HouseItem) -> HouseItemView {
    HouseItemView {
        house: h.house.as_str().to_string(),
        name: house_name(settings, h.house),
        access: access_key(trader.access(h.house)).to_string(),
        min: h.min,
        market: h.market,
        median: h.median,
        history_median: h.history_median,
        quantity: h.quantity,
        auctions: h.auctions,
        sold_per_day: h.sold_per_day,
        sales: sales_key(h.sales).to_string(),
        sell_through: h.sell_through,
        days_of_supply: h.days_of_supply,
        volatility: h.volatility,
        change_7d: h.change_7d,
        change_30d: h.change_30d,
        spread: h.spread,
        net_unit: h.net_unit,
        days_to_sell: h.days_to_sell,
        buy_costs: h.buy_costs.clone(),
        exact_depth: h.exact_depth,
        liquidity: h.liquidity,
        confidence: h.confidence,
        outlier: h.outlier,
        against_history: h.against_history,
        against_sales: h.against_sales,
        history: data.iter().find(|d| d.house == h.house).and_then(|d| d.history.get(&item)).cloned().unwrap_or_default(),
    }
}

impl Engine {
    /// The trades between houses the character's gold would make now (the
    /// plan of the cross-market page, bargains within one house left to
    /// [`Engine::trading`]), each with its range and its sample.
    pub(crate) fn carries_for(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<Vec<(Opportunity, capital_core::outcome::Outcome, Option<capital_core::outcome::Sample>)>> {
        let settings = self.settings()?;
        let character = self.planning_character(market, character_id)?;
        let all = self.db().characters()?;
        let floors = blackwater_floors(&self.db(), &character)?;
        let trader = trader_of(character.as_ref(), &all, market, &floors);
        let loaded = load(self, &settings, market, now)?;
        let data = &loaded.0;
        let params = params_of(&settings);
        let markets = Markets::new(data, &params);
        let mut found = (*trades_of(self, &markets, market, &trader, now)?).clone();
        rank(&mut found, params.min_profit);
        let ranges = TradeRanges::new(self, market)?;
        Ok(markets
            .allocate(&trader, &found)
            .into_iter()
            .filter(|o| o.buy != o.sell)
            .map(|o| {
                let (outcome, sample) = ranges.of(data, &o);
                (o, outcome, sample)
            })
            .collect())
    }

    /// The houses of `market`'s region and ruleset compared for a character
    /// (the one asked for, or the market's own), and the trades between them.
    pub fn cross_market(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<CrossMarketView> {
        self.cross_market_as(market, character_id, None, now)
    }

    /// The same for a trader given by hand: a faction's house and the gold
    /// to invest, when no character is imported or to ask "what if".
    pub fn cross_market_as(&self, market: &MarketKey, character_id: Option<&str>, trader: Option<(House, i64)>, now: Timestamp) -> Result<CrossMarketView> {
        let settings = self.settings()?;
        let character = if trader.is_some() { None } else { self.planning_character(market, character_id)? };
        let all = self.db().characters()?;
        let trader = match trader {
            Some((home, capital)) => Trader { home: Some(home).filter(|h| *h != House::Neutral), other_faction_character: false, capital, blackwater: true },
            None => {
                let floors = blackwater_floors(&self.db(), &character)?;
                trader_of(character.as_ref(), &all, market, &floors)
            }
        };
        let loaded = load(self, &settings, market, now)?;
        let (data, missing) = (&loaded.0, &loaded.1);
        let params = params_of(&settings);
        let markets = Markets::new(data, &params);
        let t = |it: &str, en: &str| tr(&settings, it, en);

        let houses: Vec<HouseOverview> = data
            .iter()
            .filter_map(|d| markets.overview(d.house))
            .map(|o| HouseOverview {
                house: o.house.as_str().to_string(),
                name: house_name(&settings, o.house),
                access: access_key(trader.access(o.house)).to_string(),
                items: o.items,
                auctions: o.auctions,
                units: o.units,
                listed_value: o.listed_value,
                outliers: o.outliers,
                dormant_items: o.dormant_items,
                dormant_value: o.dormant_value,
                units_per_day: o.units_per_day,
                turnover_per_day: o.turnover_per_day,
                sales: sales_key(o.sales).to_string(),
                days_of_supply: o.days_of_supply,
                median_price: o.median_price,
                change_24h: o.change_24h,
                change_7d: o.change_7d,
                change_30d: o.change_30d,
                volatility: o.volatility,
                age_secs: o.age_secs,
                with_sales: o.with_sales,
                with_history: o.with_history,
                confidence: o.confidence,
                cut_percent: data.iter().find(|d| d.house == o.house).map(|d| d.book.fees.cut_bps as f64 / 100.0).unwrap_or(0.0),
                house_factor: crate::refresh::house_factor(&self.db(), &settings, &market.with_house(o.house)).ok().flatten(),
                categories: o
                    .categories
                    .into_iter()
                    .map(|c| CategoryView { category: c.category, items: c.items, listed_value: c.listed_value, turnover_per_day: c.turnover_per_day, days_of_supply: c.days_of_supply, liquidity: c.liquidity, price_index: c.price_index })
                    .collect(),
            })
            .collect();

        let mut found = (*trades_of(self, &markets, market, &trader, now)?).clone();
        // Bargains within the character's own house (the market's own when
        // there is no character) stand among the trades between houses: the
        // same gold can go to either.
        let flip_house = trader.home.unwrap_or(market.house);
        if data.iter().any(|d| d.house == flip_house) {
            let budget = if trader.capital > 0 { trader.capital } else { i64::MAX / 4 };
            let bargains = self.trading(&market.with_house(flip_house), Some(budget), now)?;
            found.extend(bargains.flips.iter().filter_map(|f| markets.flip(flip_house, f)));
            rank(&mut found, params.min_profit);
        }
        // What the player never wants offered is no trade, nor stock to sell.
        found.retain(|o| !settings.excluded_items.contains(&o.item_id));
        let ranges = TradeRanges::new(self, market)?;
        let labels = TkLabels::of(self, market, now)?;
        let mut plan: Vec<OpportunityView> = markets.allocate(&trader, &found).iter().map(|o| ranges.view(&settings, data, o)).collect();
        labels.apply(&settings, &mut plan);
        let executable = found.iter().filter(|o| o.access == Access::Direct).count();
        let mut opportunities: Vec<OpportunityView> = found.iter().take(MAX_OPPORTUNITIES).map(|o| ranges.view(&settings, data, o)).collect();
        labels.apply(&settings, &mut opportunities);

        let best = match plan.first() {
            Some(o) => format!(
                "{} {} × {}: {} {} {} {}, {} {} ({}, {}). {}",
                t("La migliore ora:", "The best now:"),
                o.quantity,
                o.name,
                t("compri a", "buy at"),
                coins(&settings.language, o.buy_total),
                t("alla casa", "at the"),
                house_name(&settings, House::ALL.into_iter().find(|h| h.as_str() == o.buy).unwrap_or(House::Neutral)),
                t("profitto netto atteso", "expected net profit"),
                coins(&settings.language, o.net_profit),
                percent(o.roi),
                days(&settings, o.days_to_sell),
                o.route
            ),
            None if data.is_empty() => t("Non ci sono prezzi abbastanza recenti: aggiorna i prezzi.", "There are no prices recent enough: refresh the prices."),
            None if executable == 0 && data.len() < 2 => t(
                "Nella tua casa oggi niente costa abbastanza meno del suo prezzo solito; per gli scambi tra case servono i prezzi di almeno due case dello stesso ruleset: aggiorna i prezzi.",
                "In your house nothing costs far enough below its usual price today; trades between houses need the prices of at least two houses of the same ruleset: refresh the prices.",
            ),
            None if executable == 0 => t(
                "Ora nessuno scambio, nella tua casa o tra le case che puoi raggiungere, paga dopo taglio, depositi e tempi di vendita.",
                "Right now no trade, in your house or between the houses you can reach, pays after the cut, the deposits and the time to sell.",
            ),
            None => t(
                "Gli scambi che pagano sulla carta sono speculativi, in mercati saturi o legherebbero l'oro per settimane: nessuno è da fare ora.",
                "The trades that pay on paper are speculative, into saturated markets or would tie the gold up for weeks: none is worth making now.",
            ),
        };
        let mut notes = Vec::new();
        notes.push(t(
            "Si confrontano solo le case della stessa regione e dello stesso ruleset: le altre sono economie separate. Un personaggio compra e vende alla casa della sua fazione e a Blackwater; l'altra fazione si raggiunge solo con un secondo personaggio e un'asta a Blackwater.",
            "Only houses of the same region and ruleset are compared: the others are separate economies. A character buys and sells at its faction's house and at Blackwater; the other faction is reached only with a second character and a Blackwater auction.",
        ));
        if data.iter().any(|d| d.observed_hours < 6.0) {
            notes.push(t(
                "Le vendite al giorno sono la media regionale per casa stimata dalla fonte: per una casa di fazione è riportata alle sue inserzioni rispetto alla casa media della regione, quando note; per Blackwater è ridotta alla sua quota di offerta (nostre stime). Con le tue credenziali Battle.net l'app le misura casa per casa.",
                "Sales a day are the source's estimate of the region's average for a house: for a faction house it is sized to its listings against the region's average house, when known; for Blackwater it is scaled to its share of the supply (our estimates). With your Battle.net credentials the app measures them house by house.",
            ));
        }
        if !data.iter().any(|d| d.book.quotes().any(|q| !q.depth.is_empty())) {
            notes.push(t(
                "La fonte non dà il libro delle inserzioni: una quantità costa il valore di mercato della parte più economica, e non se ne conta di più del 15 % delle unità in vendita.",
                "The source does not give the order book: a quantity costs the market value of the cheapest part, and no more than 15% of the units listed is counted on.",
            ));
        }
        let mut stock: Vec<LiquidationView> = holdings(self, character.as_ref(), &all, market, trader.home, now)?
            .into_iter()
            .filter(|(item, _)| !settings.excluded_items.contains(item))
            .filter_map(|(item, n)| markets.liquidate(item, n, &trader))
            .filter(|l| l.best.is_some() || l.vendor.is_some())
            .map(|l| liquidation_view(&settings, &l, trader.home))
            .collect();
        stock.sort_by(|a, b| b.gain.cmp(&a.gain).then(b.best_net.cmp(&a.best_net)).then(a.item_id.cmp(&b.item_id)));
        stock.truncate(MAX_STOCK);
        let stock_gain = stock.iter().map(|l| l.gain).sum();
        Ok(CrossMarketView {
            region: market.region.as_str().to_string(),
            ruleset: market.ruleset.clone(),
            character: character.as_ref().map(|c| c.name.clone()).unwrap_or_default(),
            character_id: character.as_ref().map(|c| c.id.clone()).unwrap_or_default(),
            home: trader.home.map(|h| h.as_str().to_string()).unwrap_or_default(),
            other_faction_character: trader.other_faction_character,
            capital: trader.capital,
            houses,
            missing: missing.iter().map(|h| house_name(&settings, *h)).collect(),
            opportunities,
            plan,
            best,
            stock,
            stock_gain,
            notes,
        })
    }

    /// One item in every house of `market`'s region and ruleset, with where
    /// to buy and sell it and the trades between the houses.
    pub fn cross_item(&self, market: &MarketKey, item: ItemId, character_id: Option<&str>, now: Timestamp) -> Result<Option<ItemComparisonView>> {
        let settings = self.settings()?;
        let character = self.planning_character(market, character_id)?;
        let all = self.db().characters()?;
        let floors = blackwater_floors(&self.db(), &character)?;
        let trader = trader_of(character.as_ref(), &all, market, &floors);
        let loaded = load(self, &settings, market, now)?;
        let data = &loaded.0;
        let params = params_of(&settings);
        let markets = Markets::new(data, &params);
        let Some(c) = markets.compare(item, &trader) else { return Ok(None) };
        let t = |it: &str, en: &str| tr(&settings, it, en);
        let mut opportunities = Vec::new();
        for a in data {
            for b in data.iter().filter(|b| b.house != a.house) {
                opportunities.extend(markets.opportunity(item, a.house, b.house, &trader));
            }
        }
        opportunities.sort_by(|a, b| b.score.cmp(&a.score).then(b.net_profit.cmp(&a.net_profit)));
        let mut lines = Vec::new();
        match (c.buy_at, c.sell_at) {
            (Some(b), Some(s)) if b != s => lines.push(format!("{} {}, {} {}.", t("Per te: compra alla casa", "For you: buy at the"), house_name(&settings, b), t("vendi alla casa", "sell at the"), house_name(&settings, s))),
            (Some(b), Some(_)) => lines.push(format!("{} {}: {}", t("Per te la casa migliore sia per comprare sia per vendere è", "For you the best house both to buy and to sell is"), house_name(&settings, b), t("nessuno scambio tra case.", "no trade between houses."))),
            (Some(b), None) => lines.push(format!("{} {}; {}", t("Costa meno alla casa", "It costs least at the"), house_name(&settings, b), t("in nessuna casa che raggiungi si vede vendere.", "it is not seen selling at any house you reach."))),
            _ => lines.push(t("Nessuna casa che raggiungi lo ha in vendita a un prezzo di mercato.", "No house you reach lists it at a market price.")),
        }
        for h in c.houses.iter().filter(|h| h.outlier) {
            lines.push(format!("{} {}: {}", house_name(&settings, h.house), coins(&settings.language, h.market), t("prezzo lontano dagli altri e dallo storico dell'oggetto, non preso come mercato.", "a price far from the item's others and from its history, not taken as the market.")));
        }
        Ok(Some(ItemComparisonView {
            item_id: c.item_id,
            name: c.name.clone(),
            houses: c.houses.iter().map(|h| house_item_view(&settings, &trader, data, item, h)).collect(),
            buy_at: c.buy_at.map(|h| h.as_str().to_string()).unwrap_or_default(),
            sell_at: c.sell_at.map(|h| h.as_str().to_string()).unwrap_or_default(),
            opportunities: {
                let mut v: Vec<OpportunityView> = opportunities.iter().map(|o| opportunity_view(&settings, o)).collect();
                TkLabels::of(self, market, now)?.apply(&settings, &mut v);
                v
            },
            lines,
        }))
    }

    /// The trades between houses each of `characters` can pay with its gold
    /// (the houses are loaded once): what the addon lists at each auction
    /// house as goods to buy there and sell at another. Bargains within one
    /// house are not here: they are the addon's bargains already.
    pub(crate) fn cross_plans(&self, market: &MarketKey, characters: &[Character], now: Timestamp) -> Result<Vec<Vec<OpportunityView>>> {
        let settings = self.settings()?;
        let all = self.db().characters()?;
        let loaded = load(self, &settings, market, now)?;
        let params = params_of(&settings);
        let markets = Markets::new(&loaded.0, &params);
        let labels = TkLabels::of(self, market, now)?;
        let floors = blackwater_floors(&self.db(), characters)?;
        characters
            .iter()
            .map(|c| {
                let trader = trader_of(Some(c), &all, market, &floors);
                let found = trades_of(self, &markets, market, &trader, now)?;
                let mut v: Vec<OpportunityView> = markets.allocate(&trader, &found).iter().map(|o| opportunity_view(&settings, o)).collect();
                labels.apply(&settings, &mut v);
                Ok(v)
            })
            .collect()
    }

    /// Downloads the prices of the other houses of `market`'s region and
    /// ruleset (each at most as often as its own house), and their daily
    /// history once a day: what the comparison between houses needs.
    /// Returns the houses updated. A house that fails leaves the others.
    pub fn refresh_other_houses(&self, market: &MarketKey, now: Timestamp) -> u32 {
        let mut updated = 0;
        for house in House::ALL.into_iter().filter(|h| *h != market.house) {
            let other = market.with_house(house);
            if matches!(self.refresh_market(&other, None, now, false), Ok(r) if r.outcome == crate::RefreshOutcome::Updated) {
                updated += 1;
            }
            let _ = self.backfill_history(&other, now, false);
        }
        updated
    }
}
