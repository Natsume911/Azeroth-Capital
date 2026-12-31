//! Data the desktop app hands to the addon.
//!
//! WoW only lets an addon read files that ship inside its folder, and only
//! at login or `/reload`; the client also overwrites SavedVariables on
//! logout, so the app must never write those. The app therefore generates
//! `Interface/AddOns/AzerothCapital/Data/AppData.lua`, loaded by the addon
//! at start-up: market prices for tooltips, the shopping list of the
//! current production plan and farming routes (shown with TomTom when it
//! is installed).
//!
//! Every string written is escaped with [`lua_string`]: names come from
//! third parties and must never be able to inject Lua code.

use std::fmt::Write as _;
use std::path::{Path, PathBuf};

use capital_core::planner::ProductionPlan;
use capital_core::market::MarketKey;
use capital_core::Timestamp;

use crate::analysis::{book_for, RoutePlan};
use crate::{Engine, EngineError, Result};
use crate::i18n::trf;

/// Maximum number of items with prices written for tooltips.
pub const MAX_PRICED_ITEMS: usize = 20_000;
pub const FILE_NAME: &str = "AppData.lua";
/// Setting: the newest addon save imported (the `updated` time the addon
/// writes at logout or /reload).
pub const BASIS_KEY: &str = "addon.basis";
/// Setting: the language chosen in game, as the newest save says (empty:
/// none, the addon speaks the app's).
pub const LANGUAGE_KEY: &str = "addon.language";

/// Escapes any text as a double-quoted Lua 5.1 string literal: printable
/// ASCII except `"` and `\` is kept, everything else is written as
/// decimal escapes, byte by byte (so UTF-8 survives untouched).
pub fn lua_string(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for b in s.bytes() {
        match b {
            b'"' => out.push_str("\\\""),
            b'\\' => out.push_str("\\\\"),
            0x20..=0x7e => out.push(b as char),
            _ => {
                let _ = write!(out, "\\{b:03}");
            }
        }
    }
    out.push('"');
    out
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct AppDataSummary {
    pub path: String,
    pub priced_items: u32,
    pub shopping_lines: u32,
    pub routes: u32,
    pub bytes: u64,
}

/// One line of the in-game shopping list.
#[derive(Clone, Debug, PartialEq)]
pub struct ShopLine {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    /// Estimated total cost.
    pub cost: i64,
    /// Highest unit price the addon will offer to buy at.
    pub max_unit: i64,
    pub from_vendor: bool,
    /// The number of the advice this line is (`k`): the addon writes it
    /// beside what it does from the line.
    pub advice: Option<i64>,
    /// The planned crafts the line is for (spell, units bought for it), the
    /// biggest share first: the addon offers a craft's reagents together
    /// and says what each purchase is for.
    pub used_for: Vec<(u32, u64)>,
}

/// One reagent of a planned craft, for one craft.
#[derive(Clone, Debug, PartialEq)]
pub struct CraftReagent {
    pub item_id: u32,
    pub per_craft: u32,
    /// The plan buys it from a merchant (never at the auction house), at
    /// this unit price when known.
    pub vendor: bool,
    pub vendor_price: Option<i64>,
    /// Made by the crafter first: its recipe, the units a craft of it makes
    /// and what that craft takes. The shopping list buys those.
    pub make: Option<CraftMade>,
}

/// How a planned craft's reagent is made ([`CraftReagent::make`]).
#[derive(Clone, Debug, PartialEq)]
pub struct CraftMade {
    pub spell_id: u32,
    pub yields: u32,
    /// Crafts of it the plan makes for this batch (0: those held are enough).
    pub crafts: u32,
    pub reagents: Vec<CraftReagent>,
}

/// A bargain to buy and resell.
#[derive(Clone, Debug, PartialEq)]
pub struct DealLine {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    /// Bargain threshold: buy only at or below this unit price.
    pub max_unit: i64,
    /// Expected resale unit price.
    pub sell_unit: i64,
    /// Resold to a merchant (a sure price, no cut) rather than at auction.
    pub vendor: bool,
    /// Bought to disenchant (`de = true`): `sell_unit` is then what
    /// disenchanting one is expected to give, on average, net of the cut.
    pub de: bool,
    /// What it is expected to earn in all, at the prices it was found at,
    /// and the units that counts (`p`, and `u` when not `n`): the addon
    /// shows it and puts the bargains in its order.
    pub profit: i64,
    pub units: u64,
    /// Much more of it is on sale than usual (`crowd = true`): the addon
    /// says so ([`capital_core::moves::crowded`]).
    pub crowded: bool,
    /// It counts on the days ahead ([`capital_core::trading::FlipOpportunity::ahead`]):
    /// on a price that fell here alone coming back (`back = true`), or on a
    /// rise staying up (`up = true`); the addon says so.
    pub ahead: Option<bool>,
    /// The number of the advice this line is (`k`): the addon writes it
    /// beside what it does from the line.
    pub advice: Option<i64>,
}

/// Goods to buy from a merchant and sell at auction (`resales`): never an
/// auction house purchase.
#[derive(Clone, Debug, PartialEq)]
pub struct ResaleLine {
    pub item_id: u32,
    pub name: String,
    /// Units to buy.
    pub quantity: u64,
    /// A unit's price at the merchant, its resale price at auction and
    /// what it nets there after the cut and the deposits expected to be
    /// lost.
    pub buy_unit: i64,
    pub sell_unit: i64,
    pub net_unit: i64,
    pub npc_id: u32,
    pub merchant: String,
    /// Limited supply when seen (`None`: unlimited).
    pub available: Option<u32>,
    /// What one purchase costs at the merchant, and the units it gives.
    pub lot: i64,
    pub stack: u32,
    /// Where the merchant stands (a map and its percentages), and whether
    /// nobody of the player's has met it (the world catalogue's).
    pub spot: Option<(u32, f64, f64)>,
    pub unmet: bool,
}

/// Resales handed to the addon for a character at most.
const MAX_RESALE_LINES: usize = 20;
/// Deals to disenchant handed to the addon at most.
const MAX_DE_DEALS: usize = 20;

fn resale_lines(resales: &[capital_core::merchant::MerchantResale], faction: &str) -> Vec<ResaleLine> {
    resales
        .iter()
        .filter(|r| r.faction.as_deref().map_or(true, |f| f.is_empty() || faction.is_empty() || f.eq_ignore_ascii_case(faction)))
        .take(MAX_RESALE_LINES)
        .map(|r| ResaleLine {
            item_id: r.item_id,
            name: r.name.clone(),
            quantity: r.quantity,
            buy_unit: r.buy_unit,
            sell_unit: r.sell_unit,
            net_unit: r.net_unit,
            npc_id: r.npc_id,
            merchant: r.merchant.clone(),
            available: r.available,
            lot: r.lot(),
            stack: r.stack,
            spot: r.spot,
            unmet: r.origin == "catalogue",
        })
        .collect()
}

fn render_resales(s: &mut String, indent: &str, lines: &[ResaleLine]) {
    let _ = writeln!(s, "{indent}resales = {{");
    for l in lines.iter().take(MAX_RESALE_LINES) {
        let _ = writeln!(
            s,
            "{indent}\t{{ i = {}, n = {}, buy = {}, sell = {}, net = {}, npc = {},{} lot = {}, per = {},{}{} m = {}, name = {} }},",
            l.item_id,
            l.quantity,
            l.buy_unit,
            l.sell_unit,
            l.net_unit,
            l.npc_id,
            l.available.map(|a| format!(" lim = {a},")).unwrap_or_default(),
            l.lot,
            l.stack.max(1),
            l.spot.map(|(map, x, y)| format!(" map = {map}, x = {x:.1}, y = {y:.1},")).unwrap_or_default(),
            if l.unmet { " cat = true," } else { "" },
            lua_string(&l.merchant),
            lua_string(&l.name)
        );
    }
    let _ = writeln!(s, "{indent}}},");
}

/// Goods to buy at one house and sell at another: a trade between houses
/// the character can make itself and pay with its gold.
#[derive(Clone, Debug, PartialEq)]
pub struct CarryLine {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    /// Buy only at or below this unit price.
    pub max_unit: i64,
    /// Listing price where it is sold.
    pub sell_unit: i64,
    /// The house to buy at and the one to sell at (`alliance`, `horde`,
    /// `neutral`).
    pub buy: String,
    pub sell: String,
    pub profit: i64,
    pub days: f64,
    /// The number of the advice this line is (`k`): the addon writes it
    /// beside what it does from the line.
    pub advice: Option<i64>,
}

/// Trades between houses handed to the addon for one character.
const MAX_CARRY_LINES: usize = 40;
/// Characters that get them (each costs a scan of the three houses).
const MAX_CARRY_CHARACTERS: usize = 4;

/// An item in the bags to post, with the price band of the post queue
/// (TSM-style minimum / normal / maximum).
#[derive(Clone, Debug, PartialEq)]
pub struct PostLine {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    /// Never post below this unit price.
    pub min_unit: i64,
    /// Price when there is no competition.
    pub normal_unit: i64,
    /// Never post above this unit price.
    pub max_unit: i64,
    /// Today's price, when `normal_unit` is one held over it while someone
    /// sells low ([`capital_core::dip`]): what the units are worth.
    pub market_unit: Option<i64>,
    /// The number of the advice this line is (`k`): the addon writes it
    /// beside what it does from the line.
    pub advice: Option<i64>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CraftLine {
    pub spell_id: u32,
    pub name: String,
    pub crafts: u32,
    pub profit: i64,
    /// The number of the advice this line is (`k`): the addon writes it
    /// beside what it does from the line.
    pub advice: Option<i64>,
    /// The batch's band (P10, P90), when the house's tables give one: kept
    /// with the advice, for the record (not written for the addon).
    pub p10: Option<i64>,
    pub p90: Option<i64>,
    /// Also for the record, not written for the addon: the product, the
    /// band's median, the gold the batch spends, the units it makes, and
    /// the band of the house's tables alone when the player's results
    /// tuned the one above.
    pub product_id: u32,
    pub p50: Option<i64>,
    pub cost: i64,
    pub units: f64,
    pub paper: Option<(i64, i64, i64)>,
    /// What one craft takes: the addon checks the whole set is held, on
    /// sale within its ceiling and paid for before offering any of it.
    pub reagents: Vec<CraftReagent>,
    /// How long the batch takes to sell: the days until its last unit
    /// sells, the units on sale ahead of it (the player's own among them)
    /// and the sales a day they are set against (` sells = { d, q, v },`;
    /// the product's tooltip says it in one line).
    pub sells: Option<(f64, u64, f64)>,
    /// Where the batch's units go when it is not the auction house
    /// (`disenchant`: disenchanted, the dust and essences sold), and who
    /// disenchants them when it is another character of the account (its
    /// name: the gear goes to it by mail): ` outlet = "disenchant", by =
    /// "…",`. The addon says it wherever it shows the plan's crafts («Crea
    /// 5 X (da disincantare)»).
    pub outlet: Option<String>,
    pub by: Option<String>,
    /// What the product usually sells for, when the batch pays at today's
    /// price only (` usual = 900,`): the addon says so beside its profit.
    pub usual: Option<i64>,
}

/// An item that teaches a recipe, valued before it is bought: what one
/// craft of the recipe earns (its product halfway to its usual price when
/// that is lower) and how fast the product sells. The addon shows it on the
/// item's tooltip.
#[derive(Clone, Debug, PartialEq)]
pub struct RecipeItemLine {
    /// The item that teaches (recipe, pattern, plans, formula…).
    pub item_id: u32,
    pub product_id: u32,
    /// What it teaches.
    pub name: String,
    /// Profession slug (`alchemy`, `tailoring`…).
    pub profession: String,
    /// Skill needed to learn it.
    pub skill: Option<u32>,
    /// Profit of one craft, after the cut and the expected deposit loss;
    /// `None` when the product or a reagent has no price here.
    pub profit: Option<i64>,
    /// What the product usually sells for, when a craft pays at today's
    /// price only.
    pub usual: Option<i64>,
    /// Units of the product sold a day.
    pub sold_per_day: Option<f64>,
    /// One craft per cooldown period.
    pub cooldown: bool,
    /// The account's characters that already know it.
    pub known_by: Vec<String>,
    /// The cheapest auction of the item itself, when it is on sale here
    /// (the price list sent to the addon holds only the most traded items).
    pub price: Option<i64>,
}

/// Hours of own sales observation from which the sales a day count as
/// measured at this house (as `refresh` blends them in).
pub(crate) const OWN_SALES_HOURS: f64 = 6.0;

/// Recipe items exported at most.
const MAX_RECIPE_ITEMS: usize = 3_000;

/// Every item that teaches a recipe of the catalogue, with the recipe's
/// value on `book`.
fn recipe_item_lines(db: &capital_store::Store, book: &capital_core::pricing::PriceBook, settings: &crate::Settings, market: &MarketKey) -> Result<Vec<RecipeItemLine>> {
    let characters = db.characters()?;
    let known: Vec<(String, std::collections::HashSet<u32>)> = characters.iter().map(|c| (c.name.clone(), c.known_recipe_set())).filter(|(_, k)| !k.is_empty()).collect();
    let mut out = Vec::new();
    let mut seen = std::collections::HashSet::new();
    let recipes = crate::analysis::merged_recipes(db)?;
    let makers = crate::analysis::makers_in(&recipes, settings, &characters, None, market);
    for r in recipes {
        let mut teachers: Vec<u32> = r.recipe_item_id.into_iter().chain(r.taught_by.iter().copied()).collect();
        teachers.sort_unstable();
        teachers.dedup();
        if teachers.is_empty() {
            continue;
        }
        let eval = capital_core::crafting::evaluate_with(book, &r, false, &settings.crafting, Some(&makers), None);
        // A few names, each short: the line is repeated for every item that
        // teaches a recipe.
        let known_by: Vec<String> =
            known.iter().filter(|(_, k)| k.contains(&r.spell_id) || r.aliases.iter().any(|a| k.contains(a))).map(|(n, _)| n.chars().take(48).collect()).take(8).collect();
        for item_id in teachers {
            if out.len() < MAX_RECIPE_ITEMS && seen.insert(item_id) {
                out.push(RecipeItemLine {
                    item_id,
                    product_id: r.product_id,
                    name: r.name.clone(),
                    profession: r.profession.clone(),
                    skill: r.skill_required,
                    profit: eval.as_ref().filter(|e| e.complete).map(|e| e.profit),
                    usual: eval.as_ref().filter(|e| e.only_today).and_then(|e| e.usual_unit),
                    sold_per_day: eval.as_ref().and_then(|e| e.sold_per_day).or_else(|| book.quote(r.product_id).and_then(|q| q.sold_per_day)),
                    cooldown: r.cooldown_secs.is_some(),
                    known_by: known_by.clone(),
                    price: book.quote(item_id).filter(|q| q.quantity > 0 && q.min_buyout > 0).map(|q| q.min_buyout),
                });
            }
        }
    }
    out.sort_by_key(|l| l.item_id);
    Ok(out)
}

/// A message the addon shows at login (e.g. undercut auctions).
#[derive(Clone, Debug, PartialEq)]
pub struct Notice {
    pub kind: String,
    pub item_id: Option<u32>,
    pub text: String,
}

/// The lists of one character: what its plan buys, what its bags can post,
/// what it crafts. The addon picks the lists of the character played.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct CharacterLists {
    pub character_id: String,
    pub shopping: Vec<ShopLine>,
    pub posts: Vec<PostLine>,
    pub crafts: Vec<CraftLine>,
    /// The role gear is weighed for and its points per stat: the addon's
    /// tooltip scores any piece against the worn one with them.
    pub role: Option<String>,
    pub weights: Vec<(String, f64)>,
    /// Items on sale for this character's slots whose stats the addon is to
    /// read (the app has not seen them yet).
    pub want: Vec<u32>,
    /// The plan's expected profit and the gold it spends.
    pub plan_profit: i64,
    pub plan_cash: i64,
    /// The gold the plan was made with, the share of it kept in reserve and
    /// the character it is for: in game the purchases are weighed against
    /// the gold of the moment less that reserve.
    pub plan_gold: i64,
    pub plan_reserve: f64,
    pub plan_for: Option<String>,
    /// Today's plan as one number ([`crate::TodayPlan`]): its median and
    /// band, its mean, the cases behind it, and its lines (none: nothing to
    /// do); `None` for the characters past the first few.
    pub today: Option<(capital_core::outcome::Outcome, usize)>,
    /// The first step of today's plan ([`crate::TodayPlan::next`]): the
    /// guide in game shows it first while the app's data is fresh.
    pub next: Option<NextStep>,
    /// The path to 300 of each profession it has not finished.
    pub leveling: Vec<crate::LevelingView>,
    /// What to buy at one house and sell at another.
    pub carry: Vec<CarryLine>,
    /// What to buy from a merchant of its side and sell at auction.
    pub resales: Vec<ResaleLine>,
    /// Its goal from nothing as the app keeps it (`goal`): the goal set,
    /// or when it was cleared; the addon takes it when it is newer than
    /// its own ([`crate::zero`]).
    pub goal: Option<crate::zero::GoalExport>,
}

/// The first step of today's plan as the app shows it, for the guide in
/// game ([`crate::today::next_line`], [`crate::today::move_words`]).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct NextStep {
    /// The line's kind: `craft`, `cooldown`, `flip`, `resale`,
    /// `disenchant`, `carry` or `sell`.
    pub kind: String,
    pub item_id: u32,
    pub spell_id: u32,
    pub quantity: u64,
    /// The gold it ties up, and what it is expected to add (its median,
    /// else its mean).
    pub gold: i64,
    pub gain: i64,
    /// What to do, in the app's language ("Crea 5× Elixir of …").
    pub text: String,
}

impl NextStep {
    /// The plan's next step, when it has lines the character can do.
    pub fn of(plan: &crate::TodayPlan) -> Option<NextStep> {
        let l = plan.lines.get(plan.next?).filter(|l| l.held_by.is_none())?;
        Some(NextStep {
            kind: l.kind.clone(),
            item_id: l.item_id,
            spell_id: l.spell_id,
            quantity: l.quantity,
            gold: l.gold,
            gain: l.outcome.p50.unwrap_or(l.outcome.mean),
            text: plan.next_text.clone().unwrap_or_default(),
        })
    }
}

/// What the in-game terminal shows beyond the lists: the market's move, its
/// best sellers, a week of prices for the items the player deals in, and
/// the advice on everything the characters own.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct TerminalData {
    pub rising: u32,
    pub falling: u32,
    pub stable: u32,
    /// Turnover-weighted median change of the market over 24 h, percent.
    pub index_24h: Option<f64>,
    /// (item, name, change over 24 h in percent, market value)
    pub movers: Vec<(u32, String, f64, i64)>,
    /// (item, name, gold traded a day: market value × sold per day)
    pub best_sellers: Vec<(u32, String, i64)>,
    /// A week of market values (oldest first, at most 28 points).
    pub history: Vec<(u32, Vec<i64>)>,
    pub stock: Vec<StockLine>,
}

/// One piece of stock advice for the terminal, its sentence already in the
/// app's language.
#[derive(Clone, Debug, PartialEq)]
pub struct StockLine {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    /// `craft`, `sell`, `vendor` or `keep`.
    pub action: String,
    pub text: String,
    pub value: i64,
}

/// The stock for the next weekly reset, for the terminal's Today
/// ([`crate::ResetStock`]): its sentences already in the app's language.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ResetBlock {
    /// When the reset is, short ("mer 16 dic, 04:00 UTC").
    pub when: String,
    pub head: String,
    /// The stock is not added to today's number.
    pub note: String,
    pub risk: String,
    pub context: Option<String>,
    pub lines: Vec<ResetRow>,
}

/// A product of the stock for the reset.
#[derive(Clone, Debug, PartialEq)]
pub struct ResetRow {
    pub item_id: u32,
    /// The recipe that makes it (0: only to sell).
    pub spell_id: u32,
    pub name: String,
    /// Units to make, units held (on auction too), lots to post.
    pub make: u64,
    pub held: u64,
    pub lots: u64,
    pub why: String,
    pub risk: String,
}

/// Rows of the stock for the reset the addon gets at most.
const MAX_RESET_ROWS: usize = 12;

/// Characters with lists of their own in one export.
const MAX_LIST_CHARACTERS: usize = 12;

/// Everything handed to the addon.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct AddonPayload {
    pub market: String,
    /// Items the player asked never to be offered ("Never this item" in the
    /// app): the addon's lists leave them out too.
    pub excluded: Vec<u32>,
    /// When each item was last left out or allowed again, for the addon to
    /// tell its own later choices from the ones the app already has.
    pub excluded_at: Vec<(u32, Timestamp)>,
    pub attribution: String,
    pub generated: Timestamp,
    /// When the prices were read at the house: how old they are, and what
    /// is newer than them. (The file is written again at each /reload, the
    /// prices may be the same as hours before.)
    pub priced: Option<Timestamp>,
    /// The last download of prices failed.
    pub cut_off: bool,
    /// Each character's last save read, by its GUID: the purchases after it
    /// are not in the lists yet. (Two accounts of the game save apart.)
    pub saves: Vec<(String, Timestamp)>,
    /// The newest addon save imported before this export: the lists already
    /// account for every purchase up to then.
    pub basis: Option<Timestamp>,
    /// The app's language (`it`, `en`): the addon speaks it too, whatever
    /// the client reports.
    pub language: String,
    /// The language the sentences below are in: the one chosen in game, else
    /// the app's.
    pub said: String,
    /// (item, min buyout, market value, sold per day)
    pub prices: Vec<(u32, i64, i64, Option<f64>)>,
    /// What the priced items usually sold for here lately (those with a
    /// known usual price): a sale is not expected far above it.
    pub usual: Vec<(u32, i64)>,
    /// Those of `usual` no dump can be told from: the region's, or of a
    /// week a market reset moved ([`capital_core::pricing::PriceBook::level_price`]).
    pub unsettled: Vec<u32>,
    /// What the units the characters hold were bought for: (item, average
    /// price, units it covers), from the ledger's FIFO lots still open. The
    /// addon's tooltip sets it beside what they net today.
    pub paid: Vec<(u32, i64, u64)>,
    pub shopping: Vec<ShopLine>,
    pub deals: Vec<DealLine>,
    /// What the default character may buy from a merchant and sell at
    /// auction (each character's own are in its lists).
    pub resales: Vec<ResaleLine>,
    pub posts: Vec<PostLine>,
    pub crafts: Vec<CraftLine>,
    pub routes: Vec<RoutePlan>,
    pub notices: Vec<Notice>,
    /// Lists by character (the top-level ones are the default character's,
    /// for older addons).
    pub characters: Vec<CharacterLists>,
    /// The goals of the house's other characters (past the ones with lists,
    /// or all of them without prices): the goal alone, so a goal set or
    /// removed in the app reaches the game for any character.
    pub goals: Vec<(String, crate::zero::GoalExport)>,
    /// Coming game events (raid openings): the addon reminds them at login
    /// and marks the items they move in tooltips.
    pub events: Vec<EventLine>,
    pub terminal: TerminalData,
    /// Items that teach recipes, valued (see [`RecipeItemLine`]).
    pub recipe_items: Vec<RecipeItemLine>,
    /// Where the sales a day come from, observed first
    /// ([`crate::tk::SalesOrigin::basis`]): `observed` when
    /// auctionhouse.tk.gg measured them at this very auction house,
    /// `inferred` when they were inferred from the house's own scans,
    /// `regional` when they are only the source's estimate for the whole
    /// region (before 0.18: `house` for either of the first two). The
    /// addon says which.
    pub sales_from: String,
    /// The prices away from their usual ones, with the units on sale and
    /// their kind's own move ([`crate::why`]).
    pub moves: Vec<crate::why::MoveExport>,
    /// How the bargains like the ones listed turned out ([`crate::proof`]).
    pub proof: Option<crate::proof::ProofLines>,
    /// The items bargains come back on at this house, those to ask for first,
    /// first ([`crate::spots`]).
    pub spots: Vec<capital_core::trading::BargainSpot>,
    /// Where the levels of who buys here are, and where they go.
    pub levels: Option<crate::demand::LevelsExport>,
    /// Hours of sales observed at this house in the last week.
    pub sales_hours: f64,
    /// How to sell what the characters have to sell: the length of
    /// auction, how soon it sells, how often it is undercut.
    pub sell: Vec<SellLine>,
    /// Times a day the player lists (measured, chosen, or once).
    pub sessions: u32,
    /// The hours (UTC) the player lists at: his own once measured, else
    /// his region's evening (and lunch, morning).
    pub hours: Vec<u32>,
    /// The stock for the next weekly reset (none: nothing to prepare).
    pub reset: Option<ResetBlock>,
    /// A newer release of the app its last check found: (the latest
    /// version, the running one). The addon says it at login.
    pub update: Option<(String, String)>,
    /// The newest release the app knows (its own, or a newer one its check
    /// found): an addon installed some other way can tell it is behind.
    pub latest: Option<String>,
    /// The world catalogue the app holds: (the newest game build merged,
    /// the newest day collected), so the addon can say how old its own
    /// pack is beside it.
    pub world: Option<(String, String)>,
}

/// How an item is best sold (`sell` in AppData).
#[derive(Clone, Debug, PartialEq)]
pub struct SellLine {
    pub item_id: u32,
    /// 2, 8 or 24.
    pub hours: u32,
    /// The chance that listing sells the lot, in tenths.
    pub p_tenths: u8,
    /// Hours it takes, and the lot it is for.
    pub hours_p50: Option<f64>,
    pub lot: u64,
    /// The price it is for, when that is above the first real one on sale
    /// (at the first otherwise).
    pub above: Option<i64>,
    /// Hours between two undercuts, when measured.
    pub undercut_hours: Option<f64>,
    /// `within_day`, `two_or_three`, `slow`.
    pub speed: String,
    /// The chance before the player's own auctions corrected it (kept with
    /// the advice, not written for the addon).
    pub p_prior: Option<f64>,
}

/// Items the sell table covers at most.
const MAX_SELL_LINES: usize = 200;

/// A coming event for the addon.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct EventLine {
    pub at: Timestamp,
    /// In the app's language.
    pub title: String,
    /// Items it moves: +1 rising, -1 falling.
    pub items: Vec<(u32, i8)>,
}

/// Items the terminal gets a week of prices for.
const MAX_HISTORY_ITEMS: usize = 250;

/// The usual price of a craft that pays at today's price only (` usual = 900,`).
fn usual_field(usual: Option<i64>) -> String {
    usual.map(|u| format!(" usual = {u},")).unwrap_or_default()
}

/// The market's price beside one held over it (` market = 500,`).
fn market_field(market: Option<i64>) -> String {
    market.map(|m| format!(" market = {m},")).unwrap_or_default()
}

/// ` k = N,` for a line that is an advice, nothing otherwise.
fn advice_field(advice: Option<i64>) -> String {
    advice.filter(|k| *k > 0).map(|k| format!(" k = {k},")).unwrap_or_default()
}

/// ` p = N,` for a bargain's expected profit in all, and ` u = N,` for the
/// units it counts when they are not the line's own.
fn profit_field(d: &DealLine) -> String {
    if d.profit <= 0 || d.units == 0 {
        return String::new();
    }
    let units = if d.units == d.quantity { String::new() } else { format!(" u = {},", d.units) };
    format!(" p = {},{units}", d.profit)
}

/// ` sells = { d = days, q = units on sale ahead, v = sold a day },` for a
/// planned batch whose sales a day are known, nothing otherwise.
fn sells_field(sells: Option<(f64, u64, f64)>) -> String {
    match sells.filter(|(d, _, v)| d.is_finite() && *d >= 0.0 && v.is_finite() && *v > 0.0) {
        Some((d, q, v)) => format!(" sells = {{ d = {:.1}, q = {q}, v = {:.1} }},", (d * 10.0).ceil() / 10.0, v),
        None => String::new(),
    }
}

/// ` outlet = "disenchant", by = "Name",` for a planned batch that is not
/// listed (`by` only when another character disenchants it), nothing
/// otherwise.
fn outlet_field(outlet: Option<&str>, by: Option<&str>) -> String {
    match outlet.filter(|o| !o.is_empty() && *o != "auction") {
        Some(o) => format!(" outlet = {},{}", lua_string(o), by.filter(|b| !b.is_empty()).map(|b| format!(" by = {},", lua_string(b))).unwrap_or_default()),
        None => String::new(),
    }
}

/// ` u = { { s = spell, n = units }, … },` for a shopping line bought for
/// planned crafts, nothing otherwise.
fn uses_field(uses: &[(u32, u64)]) -> String {
    if uses.is_empty() {
        return String::new();
    }
    let parts: Vec<String> = uses.iter().map(|(spell, n)| format!("{{ s = {spell}, n = {n} }}")).collect();
    format!(" u = {{ {} }},", parts.join(", "))
}

/// ` r = { { i = item, n = per craft[, v = true, p = merchant's price][,
/// mk = { s = spell, y = units, n = crafts, r = { … } }] }, … },` for a planned craft
/// whose reagents are known (`mk`: made first, with that recipe).
fn reagents_field(reagents: &[CraftReagent]) -> String {
    if reagents.is_empty() {
        return String::new();
    }
    let parts: Vec<String> = reagents
        .iter()
        .map(|r| {
            let mut t = format!("{{ i = {}, n = {}", r.item_id, r.per_craft);
            if r.vendor {
                t.push_str(", v = true");
                if let Some(p) = r.vendor_price.filter(|p| *p > 0) {
                    let _ = write!(t, ", p = {p}");
                }
            }
            if let Some(m) = r.make.as_ref().filter(|m| !m.reagents.is_empty()) {
                let _ = write!(t, ", mk = {{ s = {}, y = {}, n = {},{} }}", m.spell_id, m.yields, m.crafts, reagents_field(&m.reagents).trim_end_matches(','));
            }
            t.push_str(" }");
            t
        })
        .collect();
    format!(" r = {{ {} }},", parts.join(", "))
}

/// The planner's reserve as the addon reads it: a share between 0 and
/// 0.95 (the default quarter when unknown).
fn reserve_of(r: f64) -> f64 {
    if r.is_finite() { r.clamp(0.0, 0.95) } else { 0.25 }
}

/// A finite number for Lua, or `nil`.
fn lua_number(v: Option<f64>) -> String {
    match v.filter(|x| x.is_finite()) {
        Some(x) => format!("{:.2}", x),
        None => "nil".into(),
    }
}

/// Days of sales a post queue line may hold.
const POST_DAYS: f64 = 1.5;

/// Builds the content of `AppData.lua`.
pub fn render(p: &AddonPayload) -> String {
    let mut s = String::with_capacity(256 + p.prices.len() * 32);
    s.push_str("-- Generated by the Azeroth Capital desktop app. Do not edit: it is\n");
    s.push_str("-- overwritten on every export. Loaded at login or /reload.\n");
    s.push_str("AzerothCapitalAppData = {\n");
    // 3: lists by character (`chars`).
    let _ = writeln!(s, "\tversion = 3,\n\tgenerated = {},", p.generated);
    if let Some(t) = p.priced {
        let _ = writeln!(s, "\tpriced = {t},");
    }
    if p.cut_off {
        s.push_str("\tcutOff = true,\n");
    }
    if let Some(b) = p.basis {
        let _ = writeln!(s, "\tbasis = {b},");
    }
    if !p.saves.is_empty() {
        s.push_str("\tsaves = {");
        for (guid, at) in &p.saves {
            let _ = write!(s, " [{}] = {at},", lua_string(guid));
        }
        s.push_str(" },\n");
    }
    // The app's language (with `auto`, the system's): the addon speaks it
    // when it has its catalogue (Locale.lua), else its own choice.
    if crate::i18n::is_language(&p.language) {
        let _ = writeln!(s, "\tlang = \"{}\",", p.language);
    }
    // (The sentences below, when they are in the one chosen in game.)
    if p.said != p.language && crate::i18n::is_language(&p.said) {
        let _ = writeln!(s, "\tsaid = \"{}\",", p.said);
    }
    let _ = writeln!(s, "\tmarket = {},\n\tattribution = {},", lua_string(&p.market), lua_string(&p.attribution));
    // Items the player asked never to be offered: { [itemID] = true }.
    if !p.excluded.is_empty() {
        s.push_str("\texcluded = {");
        for id in &p.excluded {
            let _ = write!(s, " [{id}] = true,");
        }
        s.push_str(" },\n");
    }
    // The choices the app has, by when: { [itemID] = Unix time }.
    if !p.excluded_at.is_empty() {
        s.push_str("\texcludedAt = {");
        for (id, at) in &p.excluded_at {
            let _ = write!(s, " [{id}] = {at},");
        }
        s.push_str(" },\n");
    }
    // Prices: [itemID] = { minBuyout, marketValue, soldPerDay×10 }
    s.push_str("\tprices = {\n");
    for (id, min, mv, sold) in p.prices.iter().take(MAX_PRICED_ITEMS) {
        let sold10 = sold.map(|v| (v * 10.0).round().clamp(0.0, 1e12) as i64).unwrap_or(-1);
        let _ = writeln!(s, "\t\t[{id}] = {{ {min}, {mv}, {sold10} }},");
    }
    // Usual prices: [itemID] = copper (no sale is expected above 1.5 times).
    s.push_str("\t},\n\tusual = {\n");
    for (id, usual) in p.usual.iter().filter(|(_, u)| *u > 0).take(MAX_PRICED_ITEMS) {
        let _ = writeln!(s, "\t\t[{id}] = {usual},");
    }
    // The usual prices above that are no level a dump can be told from.
    s.push_str("\t},\n\tunsettled = {\n");
    for id in p.unsettled.iter().take(MAX_PRICED_ITEMS) {
        let _ = writeln!(s, "\t\t[{id}] = true,");
    }
    // Prices that moved: [itemID] = { s = units on sale, u = usually, k = its kind's change in per cent }.
    s.push_str("\t},\n\tmoves = {\n");
    for m in p.moves.iter().take(MAX_PRICED_ITEMS) {
        let _ = writeln!(s, "\t\t[{}] = {{ s = {}, u = {}{} }},", m.item_id, m.on_sale, m.usually, m.kind.map(|k| format!(", k = {k}")).unwrap_or_default());
    }
    // What the units held were bought for: [itemID] = { c = average price, n = units }.
    s.push_str("\t},\n\tpaid = {\n");
    for (id, cost, units) in p.paid.iter().filter(|(_, c, n)| *c > 0 && *n > 0).take(MAX_PRICED_ITEMS) {
        let _ = writeln!(s, "\t\t[{id}] = {{ c = {cost}, n = {units} }},");
    }
    // How to sell: [itemID] = { d = hours, p = tenths sold out, t = hours, q = lot, u = hours between undercuts, a = the price it is for, when not the first on sale }
    s.push_str("\t},\n\tsell = {\n");
    for l in p.sell.iter().take(MAX_SELL_LINES) {
        let _ = writeln!(
            s,
            "\t\t[{}] = {{ d = {}, p = {}, t = {}, q = {}, u = {}, s = {}{} }},",
            l.item_id,
            l.hours,
            l.p_tenths.min(10),
            lua_number(l.hours_p50.map(|h| (h * 10.0).round() / 10.0)),
            l.lot,
            lua_number(l.undercut_hours.map(|h| (h * 10.0).round() / 10.0)),
            lua_string(&l.speed),
            l.above.map(|a| format!(", a = {a}")).unwrap_or_default()
        );
    }
    let _ = writeln!(s, "\t}},\n\tsessions = {},", p.sessions.clamp(1, 3));
    // A newer app: { v = latest, cur = running } (only while there is one).
    if let Some((latest, current)) = &p.update {
        let _ = writeln!(s, "\tupdate = {{ v = {}, cur = {} }},", lua_string(latest), lua_string(current));
    }
    // The newest release the app knows (Updates.lua compares the addon's).
    if let Some(v) = &p.latest {
        let _ = writeln!(s, "\tlatest = {},", lua_string(v));
    }
    // The world catalogue: { v = newest build merged, at = newest day collected }.
    if let Some((build, at)) = &p.world {
        let _ = writeln!(s, "\tworld = {{ v = {}, at = {} }},", lua_string(build), lua_string(at));
    }
    if !p.hours.is_empty() {
        let hours: Vec<String> = p.hours.iter().map(|h| (h % 24).to_string()).collect();
        let _ = writeln!(s, "\thours = {{ {} }},", hours.join(", "));
    }
    s.push_str("\tshopping = {\n");
    for l in &p.shopping {
        let _ = writeln!(
            s,
            "\t\t{{ i = {}, n = {}, cost = {}, max = {}, vendor = {},{}{} name = {} }},",
            l.item_id,
            l.quantity,
            l.cost,
            l.max_unit,
            l.from_vendor,
            advice_field(l.advice),
            uses_field(&l.used_for),
            lua_string(&l.name)
        );
    }
    s.push_str("\t},\n\tdeals = {\n");
    for d in &p.deals {
        let _ = writeln!(
            s,
            "\t\t{{ i = {}, n = {}, max = {}, sell = {},{}{}{}{}{}{} name = {} }},",
            d.item_id,
            d.quantity,
            d.max_unit,
            d.sell_unit,
            profit_field(d),
            if d.vendor { " vendor = true," } else { "" },
            if d.de { " de = true," } else { "" },
            if d.crowded { " crowd = true," } else { "" },
            match d.ahead {
                Some(true) => " back = true,",
                Some(false) => " up = true,",
                None => "",
            },
            advice_field(d.advice),
            lua_string(&d.name)
        );
    }
    s.push_str("\t},\n");
    // Goods to buy from a merchant and sell at auction: never searched at
    // the auction house.
    render_resales(&mut s, "\t", &p.resales);
    s.push_str("\tposts = {\n");
    for l in &p.posts {
        let _ = writeln!(
            s,
            "\t\t{{ i = {}, n = {}, min = {}, normal = {}, max = {},{}{} name = {} }},",
            l.item_id,
            l.quantity,
            l.min_unit,
            l.normal_unit,
            l.max_unit,
            market_field(l.market_unit),
            advice_field(l.advice),
            lua_string(&l.name)
        );
    }
    s.push_str("\t},\n\tcrafts = {\n");
    for c in &p.crafts {
        let _ = writeln!(
            s,
            "\t\t{{ spell = {}, n = {}, profit = {},{}{}{}{}{} name = {} }},",
            c.spell_id,
            c.crafts,
            c.profit,
            advice_field(c.advice),
            reagents_field(&c.reagents),
            sells_field(c.sells),
            outlet_field(c.outlet.as_deref(), c.by.as_deref()),
            usual_field(c.usual),
            lua_string(&c.name)
        );
    }
    s.push_str("\t},\n\tchars = {\n");
    for c in &p.characters {
        let _ = writeln!(s, "\t\t[{}] = {{", lua_string(&c.character_id));
        s.push_str("\t\t\tshopping = {\n");
        for l in &c.shopping {
            let _ = writeln!(
                s,
                "\t\t\t\t{{ i = {}, n = {}, cost = {}, max = {}, vendor = {},{}{} name = {} }},",
                l.item_id,
                l.quantity,
                l.cost,
                l.max_unit,
                l.from_vendor,
                advice_field(l.advice),
                uses_field(&l.used_for),
                lua_string(&l.name)
            );
        }
        s.push_str("\t\t\t},\n\t\t\tposts = {\n");
        for l in &c.posts {
            let _ = writeln!(
                s,
                "\t\t\t\t{{ i = {}, n = {}, min = {}, normal = {}, max = {},{}{} name = {} }},",
                l.item_id,
                l.quantity,
                l.min_unit,
                l.normal_unit,
                l.max_unit,
                market_field(l.market_unit),
                advice_field(l.advice),
                lua_string(&l.name)
            );
        }
        s.push_str("\t\t\t},\n\t\t\tcrafts = {\n");
        for k in &c.crafts {
            let _ = writeln!(
                s,
                "\t\t\t\t{{ spell = {}, n = {}, profit = {},{}{}{}{}{} name = {} }},",
                k.spell_id,
                k.crafts,
                k.profit,
                advice_field(k.advice),
                reagents_field(&k.reagents),
                sells_field(k.sells),
                outlet_field(k.outlet.as_deref(), k.by.as_deref()),
                usual_field(k.usual),
                lua_string(&k.name)
            );
        }
        s.push_str("\t\t\t},\n");
        if let Some(role) = &c.role {
            let _ = writeln!(s, "\t\t\trole = {},", lua_string(role));
        }
        // Points per stat; keys are the client's upper-case stat names.
        s.push_str("\t\t\tw = {");
        for (k, v) in c.weights.iter().filter(|(k, v)| v.is_finite() && !k.is_empty() && k.bytes().all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_')) {
            let _ = write!(s, " {k} = {v},");
        }
        s.push_str(" },\n\t\t\twant = {");
        for id in c.want.iter().take(200) {
            let _ = write!(s, " {id},");
        }
        // The plan's figures, the gold it was made with, the share of it
        // kept back and the character it is for.
        let _ = write!(s, " }},\n\t\t\tplan = {{ profit = {}, cash = {}, gold = {}, reserve = {:.3}", c.plan_profit, c.plan_cash, c.plan_gold.max(0), reserve_of(c.plan_reserve));
        if let Some(who) = &c.plan_for {
            let _ = write!(s, ", who = {}", lua_string(who));
        }
        s.push_str(" },\n");
        // Today's plan as one number: the band only when it is measured
        // (`ev = "market"`); else the mean alone, said to have no range.
        if let Some((o, n_lines)) = &c.today {
            let _ = write!(s, "\t\t\ttoday = {{ mean = {}, ev = {}, n = {}, lines = {}", o.mean, lua_string(o.evidence.as_str()), o.cases, n_lines);
            if let (Some(lo), Some(mid), Some(hi)) = (o.p10, o.p50, o.p90) {
                let _ = write!(s, ", p10 = {lo}, p50 = {mid}, p90 = {hi}");
            }
            if let Some(n) = o.loss_tenths() {
                let _ = write!(s, ", loss = {n}");
            }
            // Its first step, in the app's words.
            if let Some(f) = &c.next {
                let _ = write!(
                    s,
                    ", first = {{ k = {}, i = {}, s = {}, n = {}, g = {}, v = {}, t = {} }}",
                    lua_string(&f.kind),
                    f.item_id,
                    f.spell_id,
                    f.quantity,
                    f.gold,
                    f.gain,
                    lua_string(&f.text)
                );
            }
            s.push_str(" },\n");
        }
        // Goods to buy at the house `at` and sell at the house `to`.
        s.push_str("\t\t\tcarry = {\n");
        for l in c.carry.iter().take(MAX_CARRY_LINES) {
            let _ = writeln!(
                s,
                "\t\t\t\t{{ i = {}, n = {}, max = {}, sell = {}, at = {}, to = {}, p = {}, d = {},{} name = {} }},",
                l.item_id,
                l.quantity,
                l.max_unit,
                l.sell_unit,
                lua_string(&l.buy),
                lua_string(&l.sell),
                l.profit,
                lua_number(Some(l.days)),
                advice_field(l.advice),
                lua_string(&l.name)
            );
        }
        s.push_str("\t\t\t},\n");
        render_resales(&mut s, "\t\t\t", &c.resales);
        render_leveling(&mut s, &c.leveling);
        render_goal(&mut s, c.goal.as_ref());
        s.push_str("\t\t},\n");
    }
    // A character with a goal and no lists: empty lists (as the addon has
    // for a character the app has none for) and its goal.
    for (id, goal) in &p.goals {
        let _ = writeln!(s, "\t\t[{}] = {{", lua_string(id));
        s.push_str("\t\t\tshopping = {},\n\t\t\tposts = {},\n\t\t\tcrafts = {},\n\t\t\tcarry = {},\n\t\t\tleveling = {},\n");
        render_goal(&mut s, Some(goal));
        s.push_str("\t\t},\n");
    }
    s.push_str("\t},\n\troutes = {\n");
    for r in &p.routes {
        let _ = writeln!(s, "\t\t{{\n\t\t\tzone = {},\n\t\t\tmap = {},", lua_string(&r.zone), r.map_id.map(|m| m.to_string()).unwrap_or_else(|| "nil".into()));
        s.push_str("\t\t\tpoints = {\n");
        for pt in &r.points {
            let _ = writeln!(s, "\t\t\t\t{{ {:.2}, {:.2}, {} }},", pt.x.clamp(0.0, 100.0), pt.y.clamp(0.0, 100.0), lua_string(&pt.name));
        }
        s.push_str("\t\t\t},\n\t\t},\n");
    }
    s.push_str("\t},\n\tevents = {\n");
    for e in p.events.iter().take(10) {
        let _ = write!(s, "\t\t{{ at = {}, title = {}, items = {{", e.at, lua_string(&e.title));
        for (id, dir) in e.items.iter().take(60) {
            let _ = write!(s, " [{id}] = {dir},");
        }
        s.push_str(" } },\n");
    }
    // The in-game terminal.
    let t = &p.terminal;
    let _ = writeln!(s, "\t}},\n\tterminal = {{\n\t\ttrend = {{ up = {}, down = {}, flat = {}, index = {} }},", t.rising, t.falling, t.stable, lua_number(t.index_24h));
    s.push_str("\t\tmovers = {\n");
    for (id, name, change, mv) in t.movers.iter().take(20) {
        let _ = writeln!(s, "\t\t\t{{ i = {id}, name = {}, pct = {}, mv = {mv} }},", lua_string(name), lua_number(Some(*change)));
    }
    s.push_str("\t\t},\n\t\tbest = {\n");
    for (id, name, gold) in t.best_sellers.iter().take(10) {
        let _ = writeln!(s, "\t\t\t{{ i = {id}, name = {}, day = {gold} }},", lua_string(name));
    }
    s.push_str("\t\t},\n\t\thistory = {\n");
    for (id, values) in t.history.iter().take(MAX_HISTORY_ITEMS) {
        let _ = write!(s, "\t\t\t[{id}] = {{");
        for v in values.iter().take(28) {
            let _ = write!(s, " {v},");
        }
        s.push_str(" },\n");
    }
    s.push_str("\t\t},\n\t\tstock = {\n");
    for l in t.stock.iter().take(25) {
        let _ = writeln!(
            s,
            "\t\t\t{{ i = {}, n = {}, action = {}, value = {}, name = {}, text = {} }},",
            l.item_id,
            l.quantity,
            lua_string(&l.action),
            l.value,
            lua_string(&l.name),
            lua_string(&l.text)
        );
    }
    s.push_str("\t\t},\n");
    // Items that teach recipes: [item] = { o = product, n = name, f =
    // profession, k = skill, p = profit of a craft, u = the product's usual
    // price when a craft pays at today's price only, d = sold a day, c = its
    // own cheapest auction, cd = cooldown, w = who knows it }.
    s.push_str("\t},\n\trecipes = {\n");
    for l in p.recipe_items.iter().take(MAX_RECIPE_ITEMS) {
        let _ = write!(s, "\t\t[{}] = {{ o = {}, n = {}, f = {}", l.item_id, l.product_id, lua_string(&l.name), lua_string(&l.profession));
        if let Some(k) = l.skill {
            let _ = write!(s, ", k = {k}");
        }
        if let Some(profit) = l.profit {
            let _ = write!(s, ", p = {profit}");
        }
        if let Some(usual) = l.usual {
            let _ = write!(s, ", u = {usual}");
        }
        if let Some(d) = l.sold_per_day.filter(|d| d.is_finite() && *d >= 0.0) {
            let _ = write!(s, ", d = {d:.2}");
        }
        if let Some(price) = l.price {
            let _ = write!(s, ", c = {price}");
        }
        if l.cooldown {
            s.push_str(", cd = true");
        }
        if !l.known_by.is_empty() {
            let _ = write!(s, ", w = {}", lua_string(&l.known_by.join(", ")));
        }
        s.push_str(" },\n");
    }
    s.push_str("\t},\n");
    // Where the sales a day come from.
    if !p.sales_from.is_empty() {
        let _ = writeln!(s, "\tsales = {{ from = {}, hours = {:.0} }},", lua_string(&p.sales_from), p.sales_hours.max(0.0));
    }
    // The bargains followed for three days: { at = when these numbers are
    // of, since = the record's start (under a week of it), and by sales a
    // day (steady: 5 to 50, fast: 50 or more) { back at their resale price
    // of a hundred, followed, at this house alone } }.
    if let Some(proof) = &p.proof {
        let _ = write!(s, "\tproof = {{ at = {},", proof.at);
        if let Some(since) = proof.steady.or(proof.fast).and_then(|l| l.since) {
            let _ = write!(s, " since = {since},");
        }
        for (name, line) in [("steady", proof.steady), ("fast", proof.fast)] {
            if let Some(l) = line {
                let _ = write!(s, " {name} = {{ {}, {}, {} }},", l.percent(), l.scored, l.house);
            }
        }
        s.push_str(" },\n");
    }
    // Where bargains come back: { i, k = days of the last seven with one, n =
    // the most units worth buying, max = the price to buy it under, sell =
    // to resell it at, net = what is left of a unit then, sold = a day }.
    // The levels of who buys: the shares of the seven ranges now, `days`
    // earlier and in two weeks; the factor of all the sales; the median.
    if let Some(l) = &p.levels {
        let shares = |v: &[f64]| v.iter().map(|x| format!("{x:.4}")).collect::<Vec<_>>().join(", ");
        let _ = write!(s, "\tlevels = {{ now = {{ {} }}, later = {{ {} }}, total = {:.4}", shares(&l.now), shares(&l.later), l.total);
        if let Some(was) = &l.was {
            let _ = write!(s, ", was = {{ {} }}, days = {:.1}", shares(was), l.days);
        }
        for (k, v) in [("median", l.median), ("before", l.before), ("ahead", l.ahead)] {
            if let Some(v) = v {
                let _ = write!(s, ", {k} = {v:.1}");
            }
        }
        s.push_str(" },\n");
    }
    if !p.spots.is_empty() {
        s.push_str("\tspots = {\n");
        for l in &p.spots {
            let _ = writeln!(
                s,
                "\t\t{{ i = {}, k = {}, n = {}, max = {}, sell = {}, net = {}, sold = {:.1}, name = {} }},",
                l.item_id,
                l.days,
                l.quantity,
                l.max_buy,
                l.sell_unit,
                l.net_unit,
                if l.sold_per_day.is_finite() { l.sold_per_day.max(0.0) } else { 0.0 },
                lua_string(&l.name)
            );
        }
        s.push_str("\t},\n");
    }
    // The stock for the reset: { when, head, note, risk, ctx, lines = { {
    // i, spell, n = to make, h = held, lots, name, why, risk } } }.
    if let Some(r) = p.reset.as_ref().filter(|r| !r.lines.is_empty()) {
        let _ = write!(s, "\treset = {{ when = {}, head = {}, note = {}, risk = {}", lua_string(&r.when), lua_string(&r.head), lua_string(&r.note), lua_string(&r.risk));
        if let Some(c) = &r.context {
            let _ = write!(s, ", ctx = {}", lua_string(c));
        }
        s.push_str(",\n\t\tlines = {\n");
        for l in r.lines.iter().take(MAX_RESET_ROWS) {
            let _ = writeln!(
                s,
                "\t\t\t{{ i = {}, spell = {}, n = {}, h = {}, lots = {}, name = {}, why = {}, risk = {} }},",
                l.item_id,
                l.spell_id,
                l.make,
                l.held,
                l.lots,
                lua_string(&l.name),
                lua_string(&l.why),
                lua_string(&l.risk)
            );
        }
        s.push_str("\t\t},\n\t},\n");
    }
    s.push_str("\tnotices = {\n");
    for n in &p.notices {
        let _ = writeln!(
            s,
            "\t\t{{ kind = {}, i = {}, text = {} }},",
            lua_string(&n.kind),
            n.item_id.map(|i| i.to_string()).unwrap_or_else(|| "nil".into()),
            lua_string(&n.text)
        );
    }
    s.push_str("\t},\n}\n");
    s
}

/// Path of the data file inside a `_forever_` installation.
/// Steps of a path handed to the addon.
const MAX_LEVELING_STEPS: usize = 90;

/// The paths to 300 of one character, by profession slug. A craft step:
/// `k = "c"`, the recipe's spell `id` and name `n`, from `a` to `b`, its
/// thresholds `y` and `g`, the crafts `x`, what the materials cost `c`, the
/// recipe `r`, what comes back `v`, how the recipe is learned `l` (with the
/// skill `ls` or the item `li`), the product `p` with the units made, kept,
/// sold at the house and to a merchant, the materials `m` (item, quantity,
/// have, buy, missing on sale, cost, source, the reagent it is for, name)
/// and the sentences `t`. A rank step: `k = "r"`, the rank, its name `n`,
/// the skill it is needed at `a`, its cap `b`, the level `lv` and skill
/// `fs` it asks, how it is learned, what that rests on, the places (faction,
/// who, zone, area) and the sentences.
/// A character's goal from nothing (Goal.lua reads it): `goal = { t =
/// target, d = days, chip = "usual", at = set, i = item }`, or `goal = { off =
/// cleared }`; nothing without either. Only the presets are written.
fn render_goal(s: &mut String, goal: Option<&crate::zero::GoalExport>) {
    match goal {
        Some(crate::zero::GoalExport::Set(g)) if g.target > 0 && capital_core::ladder::DEADLINE_DAYS.contains(&g.days) && capital_core::ladder::Chip::parse(&g.chip).is_some() => {
            let item = g.item_id.map(|i| format!(", i = {i}")).unwrap_or_default();
            let _ = writeln!(s, "\t\t\tgoal = {{ t = {}, d = {}, chip = {}, at = {}{item} }},", g.target, g.days, lua_string(&g.chip), g.set_at);
        }
        Some(crate::zero::GoalExport::Cleared(at)) if *at > 0 => {
            let _ = writeln!(s, "\t\t\tgoal = {{ off = {at} }},");
        }
        _ => {}
    }
}

pub(crate) fn render_leveling(s: &mut String, paths: &[crate::LevelingView]) {
    s.push_str("\t\t\tleveling = {\n");
    for v in paths {
        let _ = writeln!(
            s,
            "\t\t\t\t[{}] = {{ name = {}, from = {}, to = {}, target = {}, crafts = {}, cost = {}, recipes = {}, back = {}, net = {}, at = {}, stop = {},",
            lua_string(&v.profession),
            lua_string(&v.profession_name),
            v.skill,
            v.to,
            v.target,
            v.crafts,
            v.cost_materials,
            v.cost_recipes,
            v.recovered,
            v.net,
            v.priced_at,
            lua_string(&v.stop)
        );
        s.push_str("\t\t\t\t\tnotes = {");
        for n in v.notes.iter().take(6) {
            let _ = write!(s, " {},", lua_string(n));
        }
        s.push_str(" },\n\t\t\t\t\tsteps = {\n");
        for step in v.steps.iter().take(MAX_LEVELING_STEPS) {
            let lines = step.lines.iter().take(8).map(|l| lua_string(l)).collect::<Vec<_>>().join(", ");
            if step.kind == "rank" {
                let places = step
                    .places
                    .iter()
                    .take(6)
                    .map(|p| format!("{{ {}, {}, {}, {} }}", lua_string(&p.faction), lua_string(&p.npc), lua_string(&p.zone), lua_string(p.area.as_deref().unwrap_or(""))))
                    .collect::<Vec<_>>()
                    .join(", ");
                let _ = writeln!(
                    s,
                    "\t\t\t\t\t\t{{ k = \"r\", rank = {}, n = {}, a = {}, b = {}, lv = {}, fs = {}, how = {}, basis = {}, places = {{ {} }}, t = {{ {} }} }},",
                    lua_string(&step.rank),
                    lua_string(&step.title),
                    step.from,
                    step.to,
                    step.level,
                    step.from_skill,
                    lua_string(&step.how),
                    lua_string(&step.basis),
                    places,
                    lines
                );
                continue;
            }
            // (To buy: what an essence held would give converted too, for
            // the addon takes that off itself, from the bags as they are.)
            let materials = step
                .reagents
                .iter()
                .take(16)
                .map(|r| format!("{{ {}, {}, {}, {}, {}, {}, {}, {}, {} }}", r.item_id, r.quantity, r.have, r.buy + r.converted, r.short, r.cost, lua_string(&r.source), r.via, lua_string(&r.name)))
                .collect::<Vec<_>>()
                .join(", ");
            let _ = writeln!(
                s,
                "\t\t\t\t\t\t{{ k = \"c\", id = {}, n = {}, a = {}, b = {}, y = {}, g = {}, x = {}, c = {}, r = {}, v = {}, l = {}, ls = {}, li = {}, p = {}, made = {}, kept = {}, ah = {}, ve = {}, m = {{ {} }}, t = {{ {} }} }},",
                step.spell_id,
                lua_string(&step.title),
                step.from,
                step.to,
                step.yellow,
                step.grey,
                step.crafts,
                step.cost,
                step.recipe_cost,
                step.recovered,
                lua_string(&step.learn),
                step.learn_skill,
                step.learn_item,
                step.product_id,
                step.made,
                step.kept,
                step.to_auction,
                step.to_vendor,
                materials,
                lines
            );
        }
        s.push_str("\t\t\t\t\t},\n\t\t\t\t\tbuy = {");
        for b in v.shopping.iter().take(80) {
            let _ = write!(s, " {{ {}, {}, {}, {}, {}, {} }},", b.item_id, b.quantity, b.short, b.total, b.vendor, lua_string(&b.name));
        }
        s.push_str(" },\n\t\t\t\t},\n");
    }
    s.push_str("\t\t\t},\n");
}

pub fn data_file(forever_root: &Path) -> PathBuf {
    crate::wow::addon_dir(forever_root).join("Data").join(FILE_NAME)
}

/// Writes `content` atomically (temporary file + rename) so the game never
/// reads a half-written file.
pub fn write_atomic(path: &Path, content: &str) -> Result<u64> {
    let dir = path.parent().ok_or_else(|| EngineError::Io("invalid path".into()))?;
    std::fs::create_dir_all(dir).map_err(|e| EngineError::Io(format!("{}: {e}", dir.display())))?;
    // The folder itself must be a real one: a symbolic link planted in its
    // place would carry the write somewhere else.
    if std::fs::symlink_metadata(dir).map(|m| m.file_type().is_symlink()).unwrap_or(true) {
        return Err(EngineError::Io(format!("{} is not a plain folder", dir.display())));
    }
    // A fresh, randomly named file created exclusively (O_EXCL): a symlink
    // planted in the folder can never redirect the write.
    let mut tmp = tempfile::Builder::new()
        .prefix(".AppData.")
        .suffix(".tmp")
        .tempfile_in(dir)
        .map_err(|e| EngineError::Io(format!("{}: {e}", dir.display())))?;
    std::io::Write::write_all(&mut tmp, content.as_bytes()).map_err(|e| EngineError::Io(e.to_string()))?;
    tmp.persist(path).map_err(|e| EngineError::Io(format!("{}: {e}", path.display())))?;
    Ok(content.len() as u64)
}

impl Engine {
    /// Generates `AppData.lua` for the addon in the given installation.
    /// Requires the addon to be installed there.
    pub fn export_addon_data(&self, forever_root: &Path, market: &MarketKey, character_id: Option<&str>, zones: &[String], now: Timestamp) -> Result<AppDataSummary> {
        let addon = crate::wow::addon_dir(forever_root);
        if !addon.join("AzerothCapital.toc").is_file() {
            return Err(EngineError::Invalid(format!("the addon is not installed in {}", addon.display())));
        }
        let payload = self.addon_payload(market, character_id, zones, now)?;
        let content = render(&payload);
        let path = data_file(forever_root);
        let bytes = write_atomic(&path, &content)?;
        Ok(AppDataSummary {
            path: path.display().to_string(),
            priced_items: payload.prices.len() as u32,
            shopping_lines: payload.shopping.len() as u32,
            routes: payload.routes.len() as u32,
            bytes,
        })
    }

    /// Assembles what the addon receives: prices for tooltips, the shopping
    /// list with price ceilings, bargains with thresholds, a post queue for
    /// the character's bags, the craft queue, routes and notices.
    pub fn addon_payload(&self, market: &MarketKey, character_id: Option<&str>, zones: &[String], now: Timestamp) -> Result<AddonPayload> {
        // Its sentences in the language chosen in game, else the app's.
        let app_language = self.settings()?.language;
        let chosen = self.db().setting(LANGUAGE_KEY)?.filter(|l| crate::i18n::is_language(l));
        let _speaks = crate::i18n::speaking(chosen);
        let settings = self.settings()?;
        let plan = self.addon_plan_at(market, character_id, now).ok();
        // Every character the addon has seen that trades here gets its own
        // plan (each locks the database on its own: computed before).
        let traders: Vec<capital_core::character::Character> = self.db().characters()?.into_iter().filter(|c| !c.profile_only() && c.trades_in(market)).collect();
        let players: Vec<capital_core::character::Character> = traders.iter().take(MAX_LIST_CHARACTERS).cloned().collect();
        let plans: Vec<Option<ProductionPlan>> = players.iter().map(|c| self.addon_plan_at(market, Some(&c.id), now).ok()).collect();
        let sheets: Vec<Option<crate::sheet::CharacterSheet>> = players.iter().map(|c| self.character_sheet(market, Some(&c.id), None, None, now).ok().flatten()).collect();
        let mut paths: Vec<Vec<crate::LevelingView>> = players.iter().map(|c| self.leveling_paths(market, Some(&c.id)).unwrap_or_default()).collect();
        // What each keeps for its paths and its raid nights: never posted.
        let nights = self.next_nights(now)?;
        let no_night = Default::default();
        let kept: std::collections::HashMap<String, std::collections::BTreeMap<u32, crate::kept::Kept>> =
            players.iter().zip(&paths).map(|(c, p)| (c.id.clone(), crate::kept::kept_of(c, p, nights.get(&c.id).unwrap_or(&no_night)))).collect();
        let none_kept = Default::default();
        let mut goals: Vec<Option<crate::zero::GoalExport>> = players.iter().map(|c| self.goal_export(&c.id).ok().flatten()).collect();
        // The other characters of the house: their goal alone.
        let goal_only: Vec<(String, crate::zero::GoalExport)> = traders.iter().skip(MAX_LIST_CHARACTERS).filter_map(|c| Some((c.id.clone(), self.goal_export(&c.id).ok().flatten()?))).collect();
        // Trades between houses, for the characters played last.
        let carried = &players[..players.len().min(MAX_CARRY_CHARACTERS)];
        let mut carries: Vec<Vec<CarryLine>> = self
            .cross_plans(market, carried, now)
            .unwrap_or_default()
            .into_iter()
            .map(|plan| {
                plan.into_iter()
                    .filter(|o| o.buy != o.sell && o.max_buy > 0)
                    .map(|o| CarryLine {
                        advice: None,
                        item_id: o.item_id,
                        name: o.name,
                        quantity: o.quantity,
                        // The price paid on the plan, never over what still
                        // leaves the least margin.
                        max_unit: o.max_buy,
                        sell_unit: o.sell_unit,
                        buy: o.buy,
                        sell: o.sell,
                        profit: o.net_profit,
                        days: o.days_to_sell,
                    })
                    .collect()
            })
            .collect();
        carries.resize(players.len(), Vec::new());
        // Today's plan as one number, for the characters played last.
        // and its first step.
        let mut nexts: Vec<Option<NextStep>> = Vec::new();
        let mut todays: Vec<Option<(capital_core::outcome::Outcome, usize)>> = carried
            .iter()
            .map(|c| {
                let t = self.today(market, Some(&c.id), now).ok();
                nexts.push(t.as_ref().and_then(NextStep::of));
                t.map(|t| (t.outcome, t.lines.len()))
            })
            .collect();
        todays.resize(players.len(), None);
        let mut nexts = nexts.into_iter();
        let events: Vec<EventLine> = self
            .upcoming_events(market, now)
            .unwrap_or_default()
            .into_iter()
            .filter(|e| e.kind != "reset" && e.ends_at.unwrap_or(e.starts_at) > now - 2 * 86_400)
            .map(|e| EventLine {
                at: e.starts_at,
                // A date Blizzard did not announce is said to be one.
                title: if e.announced { e.title } else { format!("{} ({})", e.title, crate::analysis::tr(&settings, "non annunciato da Blizzard", "not announced by Blizzard")) },
                items: e
                    .items
                    .iter()
                    .filter(|i| i.sure)
                    .filter_map(|i| Some((i.item_id?, if i.expect == crate::events::Expect::Up { 1 } else { -1 })))
                    .collect(),
            })
            .collect();
        let basis = self.db().setting(BASIS_KEY)?.and_then(|v| v.parse::<Timestamp>().ok());
        let saves: Vec<(String, Timestamp)> = players.iter().filter(|c| !c.profile_only() && c.updated_at > 0).map(|c| (c.id.clone(), c.updated_at)).collect();
        let cut_off = self.prices_cut_off(market)?;
        // What the units held were bought for (before the database guard
        // below: it takes it on its own).
        let paid: Vec<(u32, i64, u64)> = self.held_costs().unwrap_or_default().into_iter().map(|(i, h)| (i, h.unit_cost, h.units)).collect();
        let excluded_at: Vec<(u32, Timestamp)> = self.excluded_at()?.into_iter().collect();
        let trading = self.trading(market, None, now).ok();
        let spots = trading.as_ref().map(|t| t.spots.clone()).unwrap_or_default();
        // How the bargains like the ones listed turned out.
        let proof = self.proof_lines(market, now).ok().flatten();
        // (Each character's own: its merchants, not another's.)
        let own_resales = self.resales_by_character(market, &players.iter().collect::<Vec<_>>(), now).unwrap_or_default();
        let routes: Vec<RoutePlan> = self.routes(zones).unwrap_or_default();
        // What probably sold while the game was closed first, then the
        // undercut auctions.
        let mut notices: Vec<Notice> = self.sold_notice(market, now).ok().flatten().into_iter().collect();
        notices.extend(self.undercut_notices(market, now).unwrap_or_default());
        // The terminal's data, before the database guard below (each call
        // takes it on its own).
        let terminal = self.terminal_data(market, plan.as_ref(), trading.as_ref(), &players, now).unwrap_or_default();
        let levels = self.levels_export(market, now).ok().flatten();
        // The stock for the next weekly reset, when there is one.
        let reset = self.reset_stock(market, now).ok().filter(|r| !r.lines.is_empty()).map(|r| ResetBlock {
            when: r.when_short,
            head: r.headline,
            note: r.not_added,
            risk: r.risk_text,
            context: r.context,
            lines: r
                .lines
                .into_iter()
                .map(|l| ResetRow { item_id: l.item_id, spell_id: l.spell_id, name: l.name, make: l.to_make, held: l.held + l.listed, lots: l.lots, why: l.why, risk: l.risk_text })
                .collect(),
        });
        // A newer app the last check found: the game says so at login.
        let update = self.known_update().ok().flatten().map(|u| (u.latest, u.current));
        let latest = Some(update.as_ref().map_or_else(|| env!("CARGO_PKG_VERSION").to_string(), |(l, _)| l.clone()));
        let db = self.db();
        // The world catalogue's age, beside the addon's own pack.
        let world = match (db.setting(crate::world::BUILD_KEY)?, db.setting(crate::world::AT_KEY)?) {
            (Some(b), Some(a)) => Some((b, a)),
            _ => None,
        };
        let Some((snapshot, book)) = book_for(&db, &settings, market)? else {
            // No lists without prices: every character's goal alone.
            let listed = players.iter().zip(goals).filter_map(|(c, g)| Some((c.id.clone(), g?)));
            let goals = listed.chain(goal_only).collect();
            return Ok(AddonPayload { market: market.id(), excluded: settings.excluded_items.clone(), excluded_at, generated: now, cut_off, saves, basis, language: app_language, said: settings.language.clone(), routes, notices, events, terminal, paid, update, latest, world, goals, ..Default::default() });
        };
        let recipe_items = recipe_item_lines(&db, &book, &settings, market).unwrap_or_default();
        // Sales seen at this house in the last week (own hourly scans of
        // the official feed): below a few hours the figures are the
        // source's regional estimate alone.
        let sales_hours = db.sales_observation(market, now - 7 * 86_400).map(|(seconds, _)| seconds as f64 / 3_600.0).unwrap_or(0.0);
        // Observed first: what the figures rest on, for the addon's words.
        let sales_basis = match db.sales_source(market, now - 7 * 86_400).ok().flatten() {
            Some((source, _)) if sales_hours >= OWN_SALES_HOURS => crate::tk::SalesOrigin { source, hours: sales_hours, ..Default::default() }.basis(),
            _ => "regional",
        };
        let mut prices: Vec<(u32, i64, i64, Option<f64>)> =
            book.quotes().filter(|q| q.quantity > 0).map(|q| (q.item_id, q.min_buyout, q.market_value, q.sold_per_day)).collect();
        prices.sort_by(|a, b| b.3.unwrap_or(0.0).total_cmp(&a.3.unwrap_or(0.0)));
        prices.truncate(MAX_PRICED_ITEMS);
        prices.sort_by_key(|x| x.0);
        let usual: Vec<(u32, i64)> = prices.iter().filter_map(|p| Some((p.0, book.usual(p.0)?))).collect();
        let unsettled: Vec<u32> = usual.iter().map(|u| u.0).filter(|id| book.level_price(*id).is_none()).collect();
        let moves = crate::why::for_addon(&db, market, &book, snapshot.taken_at)?;
        // The player's auctions that expired one after the other: a price
        // is held over a dump for the first two.
        let tries = crate::own_auctions::expired_tries(&db, now)?;

        let shopping = plan.as_ref().map(shop_lines).unwrap_or_default();

        let deals: Vec<DealLine> = trading
            .as_ref()
            .map(|t| {
                // Vendor resale first (certain profit), then bargains.
                let vendor = t.vendor_flips.iter().take(20).map(|f| DealLine {
                    advice: None,
                    item_id: f.item_id,
                    name: f.name.clone(),
                    quantity: f.quantity,
                    max_unit: f.max_unit,
                    sell_unit: f.vendor_sell,
                    vendor: true,
                    de: false,
                    profit: f.profit,
                    units: f.quantity,
                    crowded: false,
                    ahead: None,
                });
                // In game the ceiling decides on the live listings: up to
                // what the player's share of the sales can resell.
                let flips = t.flips.iter().take(40).map(|f| DealLine {
                    advice: None,
                    item_id: f.item_id,
                    name: f.name.clone(),
                    quantity: f.max_quantity.max(f.quantity),
                    max_unit: f.max_buy,
                    sell_unit: f.sell_unit,
                    vendor: false,
                    de: false,
                    profit: f.total_profit,
                    units: f.quantity,
                    crowded: f.crowded.is_some(),
                    ahead: f.ahead.then_some(f.comeback),
                });
                let mut seen = std::collections::HashSet::new();
                vendor.chain(flips).filter(|d| d.max_unit > 0 && seen.insert(d.item_id)).collect()
            })
            .unwrap_or_default();

        let characters = db.characters()?;
        let character = match character_id {
            Some(id) => characters.iter().find(|c| c.id == id),
            None => characters.iter().find(|c| c.trades_in(market)),
        };
        // Gear to disenchant, when the character's Enchanting can: in the
        // auction house's lists, its expected value (an average) as the
        // price it is worth.
        let mut deals = deals;
        if let (Some(t), Some(skill)) = (trading.as_ref(), character.and_then(crate::analysis::enchanting_skill)) {
            let mut seen: std::collections::HashSet<u32> = deals.iter().map(|d| d.item_id).collect();
            deals.extend(t.disenchant_deals.iter().filter(|d| d.skill <= skill && d.max_unit > 0 && seen.insert(d.item_id)).take(MAX_DE_DEALS).map(|d| DealLine {
                advice: None,
                item_id: d.item_id,
                name: d.name.clone(),
                quantity: d.quantity,
                max_unit: d.max_unit,
                sell_unit: d.expected,
                vendor: false,
                de: true,
                profit: d.profit,
                units: d.quantity,
                crowded: false,
                ahead: None,
            }));
        }
        let resales = match character.and_then(|c| own_resales.get(&c.id).map(|r| resale_lines(r, &c.faction))) {
            Some(own) => own,
            None => trading.as_ref().map(|t| resale_lines(&t.merchant_resales, "")).unwrap_or_default(),
        };
        let kept_by = |c: &capital_core::character::Character| kept.get(&c.id).unwrap_or(&none_kept);
        let posts = character.map(|c| post_lines(c, &book, plan.as_ref(), kept_by(c), &tries, market)).unwrap_or_default();
        // What each planned craft takes, for the addon's complete sets.
        let recipes = crate::analysis::merged_recipes(&db).unwrap_or_default();
        let by_spell: std::collections::HashMap<u32, &capital_core::recipe::Recipe> = recipes.iter().map(|r| (r.spell_id, r)).collect();
        // Who the plan is for, so a batch says who disenchants it only when
        // that is another character.
        let crafter_of = |p: &ProductionPlan| p.character_id.as_ref().and_then(|id| characters.iter().find(|c| &c.id == id)).map(|c| c.name.clone());
        let crafts = plan.as_ref().map(|p| craft_lines(p, &by_spell, &book, crafter_of(p).as_deref())).unwrap_or_default();
        let mut lists: Vec<CharacterLists> = Vec::with_capacity(players.len());
        for ((((((c, p), sheet), leveling), carry), today), goal) in players.iter().zip(&plans).zip(sheets).zip(paths.drain(..)).zip(carries.drain(..)).zip(todays.drain(..)).zip(goals.drain(..)) {
            lists.push(CharacterLists {
                character_id: c.id.clone(),
                shopping: p.as_ref().map(shop_lines).unwrap_or_default(),
                posts: post_lines(c, &book, p.as_ref(), kept_by(c), &tries, market),
                crafts: p.as_ref().map(|p| craft_lines(p, &by_spell, &book, Some(c.name.as_str()))).unwrap_or_default(),
                role: sheet.as_ref().and_then(|s| s.role.clone()),
                weights: sheet.as_ref().map(|s| s.weights.iter().map(|w| (w.key.clone(), w.value)).collect()).unwrap_or_default(),
                want: sheet.map(|s| s.wanted).unwrap_or_default(),
                plan_profit: p.as_ref().map(|p| p.expected_profit).unwrap_or(0),
                plan_cash: p.as_ref().map(|p| p.cash_needed).unwrap_or(0),
                plan_gold: p.as_ref().map(|p| p.budget).unwrap_or(0),
                plan_reserve: p.as_ref().map(|p| p.reserve).unwrap_or(0.25),
                plan_for: p.as_ref().and_then(|p| p.character_id.clone()),
                today,
                next: nexts.next().flatten(),
                leveling,
                carry,
                resales: own_resales.get(&c.id).map(|r| resale_lines(r, &c.faction)).unwrap_or_default(),
                goal,
            });
        }

        let mut payload = AddonPayload {
            market: market.id(),
            excluded: settings.excluded_items.clone(),
            excluded_at,
            // The sources' credits stay as they ask; our own lines are in
            // the user's language.
            attribution: match snapshot.source.clone() {
                capital_core::auctions::SourceKind::AddonScan => crate::analysis::tr(&settings, "Dati: la tua scansione in gioco", "Data: your in-game scan"),
                capital_core::auctions::SourceKind::Import => crate::analysis::tr(&settings, "Dati: file importato", "Data: imported file"),
                other => other.attribution().to_string(),
            },
            generated: now,
            priced: Some(snapshot.taken_at),
            cut_off,
            saves,
            basis,
            language: app_language, said: settings.language.clone(),
            prices,
            usual,
            unsettled,
            moves,
            paid,
            shopping,
            deals,
            resales,
            posts,
            crafts,
            routes,
            notices,
            characters: lists,
            goals: goal_only,
            events,
            terminal,
            recipe_items,
            sales_from: sales_basis.to_string(),
            proof,
            spots,
            levels,
            sales_hours,
            sell: Vec::new(),
            sessions: 1,
            hours: Vec::new(),
            reset,
            update,
            latest,
            world,
        };
        drop(db);
        let default_character = character.map(|c| c.id.clone());
        self.add_sell_lines(&mut payload, market, &book, now)?;
        self.number_advice(&mut payload, market, default_character.as_deref(), &plans, &players, now)?;
        Ok(payload)
    }

    /// How to sell what the characters have to sell: every item of their
    /// post lists, the length of auction and how soon a lot sells.
    fn add_sell_lines(&self, payload: &mut AddonPayload, market: &MarketKey, book: &capital_core::pricing::PriceBook, now: Timestamp) -> Result<()> {
        payload.sessions = self.sessions_per_day(now)?.0;
        payload.hours = self.list_hours(now)?.0;
        // (The price each is posted at, where it stands above the first real
        // one: held while someone sells low, or the lowest that pays.)
        let mut lots: std::collections::BTreeMap<u32, (u64, Option<i64>)> = std::collections::BTreeMap::new();
        for l in payload.posts.iter().chain(payload.characters.iter().flat_map(|c| c.posts.iter())) {
            let at = if l.market_unit.is_some() { l.normal_unit } else { l.min_unit };
            let above = Some(at).filter(|p| book.first_price(l.item_id).is_some_and(|first| *p > first));
            lots.entry(l.item_id).and_modify(|e| *e = (e.0.max(l.quantity), e.1.min(above))).or_insert((l.quantity, above));
        }
        for (item, (lot, above)) in lots.into_iter().take(MAX_SELL_LINES) {
            let net = book.fees.net_of_cut(above.or_else(|| book.sell_price(item)).unwrap_or(0));
            let vendor = book.item(item).and_then(|i| i.vendor_sell).unwrap_or(0);
            let Some(a) = self.sell_advice(market, book, item, lot, above, net - vendor, now)? else { continue };
            let undercut = self.db().front_stats(market, item)?.and_then(|s| match s {
                (_, _, _, Some(u), _, _) if u > 0.0 => Some(1.0 / u),
                (_, _, _, _, Some(pairs), Some(falls)) if pairs >= 6 && falls > 0 => Some(pairs as f64 / falls as f64),
                _ => None,
            });
            payload.sell.push(SellLine {
                item_id: item,
                hours: a.duration_hours,
                p_tenths: (a.p_first * 10.0).round().clamp(0.0, 10.0) as u8,
                hours_p50: a.hours_p50,
                lot,
                above,
                undercut_hours: undercut,
                speed: a.speed.as_str().into(),
                p_prior: Some(a.p_prior),
            });
        }
        Ok(())
    }

    /// Gives each line of the lists its advice number (`k`), recording the
    /// advice with what it forecast, and keeps the value of each
    /// character's plan of the day.
    fn number_advice(
        &self,
        payload: &mut AddonPayload,
        market: &MarketKey,
        default_character: Option<&str>,
        plans: &[Option<ProductionPlan>],
        players: &[capital_core::character::Character],
        now: Timestamp,
    ) -> Result<()> {
        use capital_core::record::{AdviceForecast, AdviceRecord};
        let day = now.div_euclid(86_400);
        for (c, p) in players.iter().zip(plans) {
            if let Some(p) = p.as_ref().filter(|p| !p.crafts.is_empty()) {
                // The median and the band of the plan's crafts, when known.
                let (mid, lo, hi) = p.outcome.as_ref().map_or((p.expected_profit, None, None), crate::today::plan_value_of);
                self.db().put_plan_value(day, &c.id, &market.id(), mid, lo, hi, p.cash_needed, None)?;
            }
        }
        let sell: std::collections::HashMap<u32, SellLine> = payload.sell.iter().map(|l| (l.item_id, l.clone())).collect();
        let advice = |character: &str, kind: &str, item: u32, spell: u32, quantity: f64, price: Option<i64>, gold: Option<i64>, forecast: AdviceForecast, duration: Option<u32>| AdviceRecord {
            id: 0,
            made_at: now,
            market: market.id(),
            character_id: character.to_string(),
            kind: kind.into(),
            item_id: item,
            spell_id: spell,
            quantity,
            price,
            duration,
            gold,
            forecast,
            state: "open".into(),
        };
        let sell_forecast = |item: u32| {
            sell.get(&item)
                .map(|l| AdviceForecast { p_first: Some(f64::from(l.p_tenths) / 10.0), hours_p50: l.hours_p50, speed: Some(l.speed.clone()), p_prior: l.p_prior, prior_rule: l.p_prior.map(|_| capital_core::record::PRIOR_RULE), ..Default::default() })
                .unwrap_or_default()
        };
        let mut lists: Vec<(String, &mut Vec<ShopLine>, &mut Vec<PostLine>, &mut Vec<CraftLine>, Option<&mut Vec<CarryLine>>)> = Vec::new();
        if let Some(id) = default_character {
            lists.push((id.to_string(), &mut payload.shopping, &mut payload.posts, &mut payload.crafts, None));
        }
        for c in payload.characters.iter_mut() {
            lists.push((c.character_id.clone(), &mut c.shopping, &mut c.posts, &mut c.crafts, Some(&mut c.carry)));
        }
        for (character, shopping, posts, crafts, carry) in lists {
            for l in shopping.iter_mut() {
                let a = advice(&character, "buy", l.item_id, 0, l.quantity as f64, Some(l.max_unit), Some(l.cost), AdviceForecast::default(), None);
                l.advice = Some(self.log_advice(a, None)?);
            }
            for l in posts.iter_mut() {
                let a = advice(&character, "sell", l.item_id, 0, l.quantity as f64, Some(l.normal_unit), None, sell_forecast(l.item_id), sell.get(&l.item_id).map(|s| s.hours));
                l.advice = Some(self.log_advice(a, None)?);
            }
            for l in crafts.iter_mut() {
                let f = AdviceForecast { profit: Some(l.profit), p10: l.p10, p50: l.p50, p90: l.p90, cost: Some(l.cost), units: Some(l.units), paper: l.paper, ..Default::default() };
                let a = advice(&character, "craft", l.product_id, l.spell_id, f64::from(l.crafts), None, Some(l.cost), f, None);
                l.advice = Some(self.log_advice(a, None)?);
            }
            for l in carry.into_iter().flatten() {
                let f = AdviceForecast { profit: Some(l.profit), ..Default::default() };
                let a = advice(&character, "carry", l.item_id, 0, l.quantity as f64, Some(l.sell_unit), Some(l.max_unit.saturating_mul(l.quantity as i64)), f, None);
                l.advice = Some(self.log_advice(a, None)?);
            }
        }
        if let Some(character) = default_character {
            for d in payload.deals.iter_mut() {
                let a = advice(character, if d.de { "disenchant" } else { "flip" }, d.item_id, 0, d.quantity as f64, Some(d.sell_unit), Some(d.max_unit.saturating_mul(d.quantity as i64)), AdviceForecast::default(), None);
                d.advice = Some(self.log_advice(a, None)?);
            }
        }
        Ok(())
    }

    /// The in-game terminal's data: the market's move and best sellers, a
    /// week of prices for the items the player deals in, and the stock
    /// advice in the app's language.
    fn terminal_data(
        &self,
        market: &MarketKey,
        plan: Option<&ProductionPlan>,
        trading: Option<&crate::analysis::TradingView>,
        players: &[capital_core::character::Character],
        now: Timestamp,
    ) -> Result<TerminalData> {
        let settings = self.settings()?;
        let mut t = TerminalData::default();
        if let Ok(trend) = self.market_trend(market, now) {
            t.rising = trend.rising;
            t.falling = trend.falling;
            t.stable = trend.stable;
            t.index_24h = trend.index_change_24h;
            t.movers = trend.gainers.iter().chain(trend.losers.iter()).map(|m| (m.item_id, m.name.clone(), m.change_24h, m.market_value)).collect();
        }
        let table = self.market_table_filtered(market, "", &crate::views::MarketFilter::default(), crate::views::MarketSort::Turnover, 60, now)?;
        t.best_sellers = table
            .rows
            .iter()
            .take(10)
            .map(|r| (r.item_id, r.name.clone(), (r.market_value as f64 * r.sold_per_day.unwrap_or(0.0)).round() as i64))
            .collect();
        let stock = self.stock_advice(market, now).unwrap_or_default();
        t.stock = stock.iter().filter(|a| a.action != "keep").take(25).map(|a| StockLine {
            item_id: a.item_id,
            name: a.name.clone(),
            quantity: a.quantity,
            action: a.action.clone(),
            text: stock_text(&settings, a),
            value: a.value,
        }).collect();

        // A week of prices: the best sellers' from the table, then every
        // item the player deals in (plan, bargains, stock, bags, movers).
        let mut seen = std::collections::HashSet::new();
        for r in &table.rows {
            if r.sparkline.len() >= 2 && seen.insert(r.item_id) {
                t.history.push((r.item_id, r.sparkline.clone()));
            }
        }
        let mut wanted: Vec<u32> = Vec::new();
        if let Some(p) = plan {
            wanted.extend(p.shopping.iter().map(|l| l.item_id));
            wanted.extend(p.crafts.iter().map(|c| c.product_id));
        }
        if let Some(tr) = trading {
            wanted.extend(tr.flips.iter().map(|f| f.item_id));
            wanted.extend(tr.vendor_flips.iter().map(|f| f.item_id));
        }
        wanted.extend(stock.iter().map(|a| a.item_id));
        wanted.extend(t.movers.iter().map(|m| m.0));
        for c in players {
            wanted.extend(c.stock(&[capital_core::character::Location::Bags, capital_core::character::Location::Auctions]).into_keys());
        }
        for id in wanted {
            if t.history.len() >= MAX_HISTORY_ITEMS {
                break;
            }
            if !seen.insert(id) {
                continue;
            }
            let rows = self.db().history(market, id, now - 7 * 86_400)?;
            let week = week_of(&rows, now);
            if week.len() >= 2 {
                t.history.push((id, week));
            }
        }
        Ok(t)
    }
}

/// A week of market values in 28 six-hour steps (the last value of each
/// step; steps without a value are skipped).
fn week_of(rows: &[capital_store::HistoryRow], now: Timestamp) -> Vec<i64> {
    let start = now - 7 * 86_400;
    let mut steps: Vec<Option<i64>> = vec![None; 28];
    for r in rows.iter().filter(|r| r.at >= start && r.market_value > 0) {
        let i = (((r.at - start) / (6 * 3_600)) as usize).min(27);
        steps[i] = Some(r.market_value);
    }
    steps.into_iter().flatten().collect()
}

/// One sentence of stock advice in the app's language.
fn stock_text(settings: &crate::Settings, a: &crate::stock::StockAdvice) -> String {
    use crate::analysis::tr;
    match a.action.as_str() {
        "craft" => match &a.craft {
            Some(c) if a.after_plan.is_some() => trf(settings, "Per domani, dopo il piano di oggi: crea {crafts}× {recipe} con {crafter}.", "For tomorrow, after today's plan: craft {crafts}× {recipe} with {crafter}.", &[("crafts", &c.crafts), ("recipe", &c.recipe), ("crafter", &c.crafter)]),
            Some(c) => trf(settings, "Crea {crafts}× {recipe} con {crafter}: +{total_gain} rispetto a vendere.", "Craft {crafts}× {recipe} with {crafter}: +{total_gain} over selling.", &[("crafts", &c.crafts), ("recipe", &c.recipe), ("crafter", &c.crafter), ("total_gain", &crate::i18n::money(&settings.language, c.total_gain))]),
            None => tr(settings, "Creala.", "Craft it."),
        },
        "sell" => {
            let days = a.days_to_sell.map(|d| if d < 1.0 { tr(settings, "meno di un giorno", "under a day") } else { trf(settings, "{d} giorni", "{d} days", &[("d", &format!("{d:.0}"))]) }).unwrap_or_default();
            let sell = trf(settings, "Vendila all'asta: se ne va in {days}.", "Sell it at auction: it goes in {days}.", &[("days", &days)]);
            // (Essences converted first: how.)
            match &a.convert_text {
                Some(c) => format!("{c}. {sell}"),
                None => sell,
            }
        }
        "vendor" => trf(settings, "Il mercante paga di più: {value}.", "A vendor pays more: {value}.", &[("value", &crate::i18n::money(&settings.language, a.value))]),
        _ => tr(settings, "Tienila.", "Keep it."),
    }
}

/// Shopping list of a plan. The ceiling allows paying a little more than
/// the planned unit cost (prices move between the export and the purchase),
/// at most 10 %, and never more than half of what the thinnest craft the
/// line is for earns over its cost: paying every reagent at the ceiling
/// still leaves a profit.
fn shop_lines(p: &ProductionPlan) -> Vec<ShopLine> {
    let margin_of = |name: &String| {
        p.crafts.iter().find(|c| &c.name == name).filter(|c| c.cash > 0).map(|c| c.expected_profit.max(0) as f64 / c.cash as f64)
    };
    p.shopping
        .iter()
        .map(|l| {
            let unit = (l.cost as f64 / l.quantity.max(1) as f64).ceil() as i64;
            let thinnest = l.used_for.iter().filter_map(margin_of).fold(f64::INFINITY, f64::min);
            let headroom = if thinnest.is_finite() { (thinnest * 0.5).min(0.10) } else { 0.10 };
            ShopLine {
                advice: None,
                item_id: l.item_id,
                name: l.name.clone(),
                quantity: l.quantity,
                cost: l.cost,
                // (A hair under, so 10 % of 100 is 110, not 111 from rounding.)
                max_unit: ((unit as f64) * (1.0 + headroom) - 1e-6).ceil() as i64 + 1,
                from_vendor: l.from_vendor,
                used_for: l.for_crafts.clone(),
            }
        })
        .collect()
}

/// The plan's crafts, each with what one craft takes: a reagent the plan
/// buys from a merchant (or that a merchant sells for less than the auction
/// house asks) is marked, with the merchant's price; one the plan makes says
/// with what recipe, and what that takes; a batch to disenchant says so, and who disenchants it when it is not `crafter`.
fn craft_lines(p: &ProductionPlan, recipes: &std::collections::HashMap<u32, &capital_core::recipe::Recipe>, book: &capital_core::pricing::PriceBook, crafter: Option<&str>) -> Vec<CraftLine> {
    let taken = |g: capital_core::recipe::Reagent, crafts: u32| -> CraftReagent {
        let line = p.shopping.iter().find(|l| l.item_id == g.item_id);
        let vendor = match line {
            Some(l) => l.from_vendor,
            None => book.acquire(g.item_id, u64::from(g.quantity) * u64::from(crafts.max(1))).is_some_and(|a| a.source == capital_core::pricing::PriceSource::Vendor),
        };
        let vendor_price = vendor
            .then(|| book.item(g.item_id).and_then(|i| i.vendor_price()).or_else(|| line.filter(|l| l.quantity > 0).map(|l| (l.cost as f64 / l.quantity as f64).ceil() as i64)))
            .flatten();
        CraftReagent { item_id: g.item_id, per_craft: g.quantity, vendor, vendor_price, make: None }
    };
    let reagents = |c: &capital_core::planner::PlannedCraft| -> Vec<CraftReagent> {
        let Some(r) = recipes.get(&c.spell_id) else { return Vec::new() };
        r.normalized_reagents()
            .into_iter()
            .map(|g| {
                // (A batch the units held are enough for: made as for the
                // others, should those go to them first.)
                let own = c.makes.iter().find(|m| m.item_id == g.item_id);
                let others = || p.crafts.iter().flat_map(|o| &o.makes).find(|m| m.item_id == g.item_id && m.spell_id != c.spell_id);
                let make = own.or_else(others).and_then(|m| {
                    let maker = recipes.get(&m.spell_id)?;
                    if maker.reagents.iter().any(|x| x.item_id == c.product_id) {
                        return None;
                    }
                    Some(CraftMade { spell_id: m.spell_id, yields: maker.yield_min.max(1), crafts: own.map_or(0, |m| m.crafts), reagents: maker.normalized_reagents().into_iter().map(|x| taken(x, m.crafts)).collect() })
                });
                CraftReagent { make, ..taken(g, c.crafts) }
            })
            .collect()
    };
    p.crafts
        .iter()
        .map(|c| CraftLine {
            reagents: reagents(c),
            spell_id: c.spell_id,
            name: c.name.clone(),
            crafts: c.crafts,
            profit: c.expected_profit,
            advice: None,
            p10: c.outcome.as_ref().and_then(|o| o.p10),
            p90: c.outcome.as_ref().and_then(|o| o.p90),
            product_id: c.product_id,
            p50: c.outcome.as_ref().and_then(|o| o.p50),
            cost: c.cash,
            units: c.units,
            paper: c.paper.as_ref().and_then(|o| Some((o.p10?, o.p50?, o.p90?))),
            // The days Production and today's plan say for the batch.
            sells: c.sell_time.and_then(|t| Some((t.days_for(c.units)?, t.ahead + t.held, t.sold_per_day))),
            outlet: (c.outlet != capital_core::crafting::Outlet::Auction).then(|| c.outlet.as_str().to_string()),
            usual: c.usual_unit.filter(|_| c.only_today),
            by: c.disenchanter.clone().filter(|who| c.outlet == capital_core::crafting::Outlet::Disenchant && Some(who.as_str()) != crafter),
        })
        .collect()
}

/// Post queue: tradeable items in the character's bags, with a price band
/// around the market value. The floor never goes below what a vendor pays,
/// so posting is never worse than vendoring; the plan's reagents stay, and
/// what the character keeps for its paths and raid nights (`kept`).
/// While someone sells an item low, its price is held near the usual one
/// until two of the character's auctions of it expired (`tries`).
fn post_lines(
    c: &capital_core::character::Character,
    book: &capital_core::pricing::PriceBook,
    plan: Option<&ProductionPlan>,
    kept: &std::collections::BTreeMap<u32, crate::kept::Kept>,
    tries: &crate::own_auctions::Tries,
    market: &MarketKey,
) -> Vec<PostLine> {
    let house = market.id();
    let reserved: std::collections::HashMap<u32, u64> = plan.map(|p| p.from_stock.iter().copied().collect()).unwrap_or_default();
    let elsewhere = c.stock(&[capital_core::character::Location::Bank, capital_core::character::Location::Mail]);
    let mut posts = Vec::new();
    for (item, held) in c.stock(&[capital_core::character::Location::Bags]) {
        let Some(q) = book.quote(item) else { continue };
        if q.market_value <= 0 || q.sold_per_day.map(|s| s < 0.2).unwrap_or(false) {
            continue;
        }
        // (What is kept stays in the bank first: only the rest of it asks
        // for the bags' units.)
        let keep = kept.get(&item).map_or(0, |k| k.units()).saturating_sub(elsewhere.get(&item).copied().unwrap_or(0));
        let free = held.saturating_sub(reserved.get(&item).copied().unwrap_or(0)).saturating_sub(keep);
        let info = book.item(item);
        // Never list more than the market absorbs in about a day and a
        // half: the rest would expire and lose its deposit. Without sales
        // data, one stack tests the market.
        let qty = match q.sold_per_day {
            Some(sold) => free.min(((sold * POST_DAYS).ceil() as u64).max(1)),
            None => free.min(u64::from(info.and_then(|i| i.max_stack).unwrap_or(20).max(1))),
        };
        if qty == 0 {
            continue;
        }
        let vendor = info.and_then(|i| i.vendor_sell).unwrap_or(0);
        // The lowest price worth posting at: what a vendor pays, and what
        // the planned crafts of it cost per unit, once the auction house has
        // taken its cut and the deposit.
        let cut = 1.0 - book.fees.net_of_cut(1_000_000) as f64 / 1_000_000.0;
        let deposit = book.fees.deposit(info.and_then(|i| i.vendor_sell), 1, capital_core::fees::AuctionDuration::Long);
        let cost = plan.and_then(|p| p.crafts.iter().find(|c| c.product_id == item)).filter(|c| c.units > 0.0).map(|c| (c.cash as f64 / c.units).ceil() as i64).unwrap_or(0);
        let breakeven = ((vendor.max(cost) + deposit) as f64 / (1.0 - cut).max(0.01)).ceil() as i64;
        // A vendor (or the cost) is about as much as the market pays: no
        // auction.
        if breakeven as f64 * 1.05 >= q.market_value as f64 && vendor >= cost {
            continue;
        }
        let floor = ((q.market_value as f64) * 0.75).round() as i64;
        let min_unit = floor.max(breakeven).max(1);
        let today = q.market_value.max(min_unit);
        let expired = tries.get(&(c.id.clone(), house.clone(), item)).copied().unwrap_or(0);
        let held = book.held_price(item, expired).filter(|h| *h > today);
        let normal_unit = held.unwrap_or(today);
        posts.push(PostLine {
            advice: None,
            item_id: item,
            name: book.name(item),
            quantity: qty,
            min_unit,
            normal_unit,
            market_unit: held.map(|_| today),
            max_unit: ((normal_unit as f64) * 1.5).round() as i64,
        });
    }
    posts.sort_by_key(|l| std::cmp::Reverse(l.normal_unit.saturating_mul(l.quantity as i64)));
    posts
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::market::{House, Region};

    #[test]
    fn the_items_never_to_offer_reach_the_addon() {
        let p = AddonPayload { market: "eu-normal-alliance".into(), excluded: vec![17202, 11288], excluded_at: vec![(765, 90), (17202, 80)], ..Default::default() };
        let text = render(&p);
        assert!(text.contains("\texcluded = { [17202] = true, [11288] = true, },"), "{text}");
        assert!(text.contains("\texcludedAt = { [765] = 90, [17202] = 80, },"), "{text}");
        let file = capital_savedvars::lua::parse_file(&text).unwrap();
        let data = file.get("AzerothCapitalAppData").and_then(|v| v.as_table()).unwrap();
        let ex = data.get("excluded").and_then(|v| v.as_table()).unwrap();
        assert_eq!(ex.get_index(17202).and_then(|v| v.as_bool()), Some(true));
        assert!(!render(&AddonPayload::default()).contains("excluded"), "none: no table");
    }

    #[test]
    fn escapes_hostile_strings() {
        assert_eq!(lua_string("plain"), "\"plain\"");
        assert_eq!(lua_string("a\"b\\c"), "\"a\\\"b\\\\c\"");
        assert_eq!(lua_string("x\n]]os.exit()--"), "\"x\\010]]os.exit()--\"");
        assert_eq!(lua_string("é"), "\"\\195\\169\"");
        // The escaped form must parse back to the original with our strict
        // Lua parser.
        for s in ["\"); os.execute(\"rm\")--", "tab\there", "\0nul", "Ünïcödé ✓", "\\\\\""] {
            let parsed = capital_savedvars::lua::parse_value(&lua_string(s)).unwrap();
            assert_eq!(parsed.as_str(), Some(s));
        }
    }

    #[test]
    fn renders_parseable_lua() {
        let market = MarketKey::new(Region::Eu, "normal", House::Alliance);
        let route = RoutePlan {
            zone: "Elwynn \"Forest\"".into(),
            map_id: Some(1429),
            points: vec![capital_savedvars::MapPoint {
                id: "a".into(),
                zone: "Elwynn".into(),
                map_id: Some(1429),
                x: 41.256,
                y: 120.0,
                name: "Peace\"bloom".into(),
                kind: "herb".into(),
                at: 0,
                character_id: None,
            }],
            length: 0.0,
            way_commands: vec![],
        };
        let payload = AddonPayload {
            market: market.id(),
            excluded: Vec::new(),
            excluded_at: Vec::new(),
            attribution: "Data by Umbral Market".into(),
            generated: 42,
            priced: Some(30),
            cut_off: true,
            saves: vec![("Player-1-01".into(), 39)],
            basis: Some(40),
            language: "it".into(),
            said: "it".into(),
            prices: vec![(2447, 10, 12, Some(3.25)), (765, 5, 6, None)],
            usual: vec![(2447, 11)],
            unsettled: vec![2447],
            moves: vec![crate::why::MoveExport { item_id: 2447, on_sale: 480, usually: 250, kind: Some(-12) }, crate::why::MoveExport { item_id: 2448, on_sale: 90, usually: 200, kind: None }],
            paid: vec![(2447, 1_400, 60), (765, 0, 3)],
            shopping: vec![ShopLine { item_id: 3371, name: "Vial\"x".into(), quantity: 5, cost: 100, max_unit: 23, from_vendor: false, advice: Some(3), used_for: vec![] }],
            deals: vec![
                DealLine { item_id: 1, name: "D".into(), quantity: 2, max_unit: 50, sell_unit: 90, vendor: true, de: false, profit: 80, units: 2, crowded: false, ahead: None, advice: None },
                DealLine { item_id: 4, name: "Helm \"x\"".into(), quantity: 3, max_unit: 3_040, sell_unit: 3_800, vendor: false, de: true, profit: 900, units: 1, crowded: false, ahead: None, advice: Some(8) },
                DealLine { item_id: 5, name: "Kelp".into(), quantity: 4, max_unit: 70, sell_unit: 110, vendor: false, de: false, profit: 120, units: 4, crowded: true, ahead: Some(true), advice: None },
            ],
            resales: vec![ResaleLine { item_id: 10, name: "Formula: \"x\"".into(), quantity: 2, buy_unit: 4_000, sell_unit: 9_800, net_unit: 9_160, npc_id: 7, merchant: "Merchant \"demo\"".into(), available: Some(1), lot: 4_000, stack: 1, spot: Some((1429, 43.5, 65.9)), unmet: true }],
            posts: vec![PostLine { item_id: 2, name: "P".into(), quantity: 3, min_unit: 10, normal_unit: 20, max_unit: 30, market_unit: Some(15), advice: Some(4) }],
            crafts: vec![],
            routes: vec![route],
            notices: vec![Notice { kind: "undercut".into(), item_id: Some(2), text: "x\n]]".into() }],
            characters: vec![CharacterLists {
                character_id: "Player-1-A\"B".into(),
                shopping: vec![ShopLine { item_id: 1, name: "S".into(), quantity: 2, cost: 10, max_unit: 6, from_vendor: false, advice: Some(5), used_for: vec![(7, 2)] }],
                posts: vec![],
                crafts: vec![CraftLine {
                    spell_id: 7,
                    name: "C".into(),
                    crafts: 1,
                    profit: 5,
                    advice: Some(6),
                    p10: None,
                    p90: None,
                    product_id: 0,
                    p50: None,
                    cost: 0,
                    units: 1.0,
                    paper: None,
                    reagents: vec![
                        CraftReagent { item_id: 1, per_craft: 2, vendor: false, vendor_price: None, make: Some(CraftMade { spell_id: 90, yields: 1, crafts: 4, reagents: vec![CraftReagent { item_id: 7, per_craft: 5, vendor: false, vendor_price: None, make: None }] }) },
                        CraftReagent { item_id: 3371, per_craft: 1, vendor: true, vendor_price: Some(4), make: None },
                    ],
                    sells: Some((1.6123, 319, 198.0)),
                    outlet: Some("disenchant".into()),
                    by: Some("Liraen Ashwood".into()),
                    usual: Some(900),
                }],
                role: Some("agility".into()),
                weights: vec![("AGILITY".into(), 1.0), ("STAMINA".into(), 0.6), ("bad key".into(), 9.0)],
                want: vec![4368, 15210],
                plan_profit: 1234,
                plan_cash: 99,
                plan_gold: 400_000,
                plan_reserve: 0.25,
                plan_for: Some("Player-1-A\"B".into()),
                today: Some((capital_core::outcome::Outcome { p10: Some(205_000), p50: Some(375_000), p90: Some(524_999), mean: 380_000, p_loss: Some(0.04), evidence: capital_core::outcome::Evidence::Market, cases: 412, own: Default::default() }, 3)),
                next: Some(NextStep { kind: "craft".into(), item_id: 13_444, spell_id: 17_580, quantity: 5, gold: 1_200, gain: 42_000, text: "Crea 5× \"Mana\"".into() }),
                leveling: Vec::new(),
                carry: vec![CarryLine { item_id: 9, name: "Carry\"me".into(), quantity: 4, max_unit: 450, sell_unit: 900, buy: "neutral".into(), sell: "alliance".into(), profit: 1_500, days: 1.5, advice: None }],
                resales: vec![ResaleLine { item_id: 11, name: "R".into(), quantity: 5, buy_unit: 10, sell_unit: 30, net_unit: 25, npc_id: 8, merchant: "M".into(), available: None, lot: 50, stack: 5, spot: None, unmet: false }],
                goal: Some(crate::zero::GoalExport::Set(crate::zero::ZeroGoalSpec { character_id: "Player-1-A\"B".into(), target: 1_000_000, days: 7, chip: "usual".into(), set_at: 1_796_400_000, ..Default::default() })),
            }],
            goals: Vec::new(),
            events: vec![EventLine { at: 1_796_857_200, title: "Raids \"open\"".into(), items: vec![(13468, 1), (12360, -1)] }],
            terminal: TerminalData {
                rising: 3,
                falling: 2,
                stable: 9,
                index_24h: Some(-1.5),
                movers: vec![(5, "Up\"x".into(), 12.5, 300)],
                best_sellers: vec![(6, "Best".into(), 50_000)],
                history: vec![(5, vec![100, 110, 120])],
                stock: vec![StockLine { item_id: 7, name: "Herb".into(), quantity: 40, action: "sell".into(), text: "Sell it\n]]".into(), value: 900 }],
            },
            recipe_items: vec![
                RecipeItemLine {
                    item_id: 13517,
                    product_id: 13503,
                    name: "Alchemist's \"Stone\"".into(),
                    profession: "alchemy".into(),
                    skill: Some(275),
                    profit: Some(-1234),
                    usual: Some(77),
                    sold_per_day: Some(2.5),
                    cooldown: true,
                    known_by: vec!["Liraen".into(), "Other".into()],
                    price: Some(120_000),
                },
                RecipeItemLine { item_id: 13518, product_id: 1, name: "Bare".into(), profession: "tailoring".into(), skill: None, profit: None, usual: None, sold_per_day: None, cooldown: false, known_by: vec![], price: None },
            ],
            sales_from: "regional".into(),
            proof: Some(crate::proof::ProofLines {
                at: 1_799_000_000,
                steady: Some(capital_sources::scorecard::Share { worked: 519, scored: 581, house: false, since: Some(1_798_017_981) }),
                fast: Some(capital_sources::scorecard::Share { worked: 111, scored: 120, house: true, since: Some(1_798_017_981) }),
            }),
            levels: Some(crate::demand::LevelsExport { now: vec![0.0, 0.05, 0.05, 0.1, 0.1, 0.4, 0.3], was: Some(vec![0.05, 0.05, 0.1, 0.1, 0.2, 0.4, 0.1]), later: vec![0.0, 0.0, 0.05, 0.05, 0.1, 0.4, 0.4], total: 1.1, median: Some(54.0), before: Some(48.0), ahead: Some(60.0), days: 7.0 }),
            spots: vec![capital_core::trading::BargainSpot {
                item_id: 8831,
                name: "Purple \"Lotus\"".into(),
                days: 6,
                max_buy: 800,
                sell_unit: 980,
                net_unit: 931,
                quantity: 12,
                sold_per_day: 49.96,
                lowest: 1_010,
            }],
            sales_hours: 2.4,
            sell: vec![SellLine { item_id: 2, hours: 24, p_tenths: 8, hours_p50: Some(11.04), lot: 20, above: None, undercut_hours: None, speed: "within_day".into(), p_prior: None }],
            sessions: 3,
            hours: vec![8, 13, 21],
            reset: Some(ResetBlock {
                when: "mer 16 dic, 04:00 UTC".into(),
                head: "Per il reset di mercoledì 16 dicembre (04:00 UTC): circa 120 g (tra 80 e 160)".into(),
                note: "Non si somma al numero di oggi.".into(),
                risk: "Base di prima dei raid non più nello storico.".into(),
                context: None,
                lines: vec![ResetRow { item_id: 900_004, spell_id: 990_001, name: "Elixir \"x\"".into(), make: 40, held: 15, lots: 7, why: "Why\n]]".into(), risk: "R".into() }],
            }),
            update: Some(("0.9.2".into(), "0.9.1".into())),
            latest: Some("0.9.2".into()),
            world: Some(("1.60.1.71346".into(), "2026-12-12".into())),
        };
        let text = render(&payload);
        let vars = capital_savedvars::lua::parse_file(&text).unwrap();
        let t = vars["AzerothCapitalAppData"].as_table().unwrap();
        assert_eq!(t.get("generated").unwrap().as_i64(), Some(42));
        assert_eq!(t.get("priced").unwrap().as_i64(), Some(30), "the prices' own time");
        assert!(text.contains("\tcutOff = true,"), "the last download failed");
        assert_eq!(t.get("saves").and_then(|s| s.as_table()).and_then(|s| s.get("Player-1-01")).unwrap().as_i64(), Some(39));
        assert_eq!(t.get("basis").unwrap().as_i64(), Some(40));
        assert_eq!(t.get("lang").and_then(|v| v.as_str()), Some("it"));
        // Lists by character, keyed by GUID (escaped like every string).
        let chars = t.get("chars").unwrap().as_table().unwrap();
        let mine = chars.get("Player-1-A\"B").unwrap().as_table().unwrap();
        assert_eq!(mine.get("shopping").unwrap().as_table().unwrap().len(), 1);
        assert_eq!(mine.get("crafts").unwrap().as_table().unwrap().len(), 1);
        assert_eq!(mine.get("role").and_then(|v| v.as_str()), Some("agility"));
        // The goal set in the app, for Goal.lua.
        let goal = mine.get("goal").unwrap().as_table().unwrap();
        assert_eq!((goal.get("t").and_then(|v| v.as_i64()), goal.get("d").and_then(|v| v.as_i64()), goal.get("chip").and_then(|v| v.as_str()), goal.get("at").and_then(|v| v.as_i64())), (Some(1_000_000), Some(7), Some("usual"), Some(1_796_400_000)));
        let w = mine.get("w").unwrap().as_table().unwrap();
        assert_eq!(w.get("STAMINA").and_then(|v| v.as_f64()), Some(0.6));
        assert_eq!(w.len(), 2, "only stat names go into the file");
        assert_eq!(mine.get("want").unwrap().as_table().unwrap().len(), 2);
        // Advice numbers on the lines; how to sell, by item.
        let shop = mine.get("shopping").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!(shop.get("k").and_then(|v| v.as_i64()), Some(5));
        let craft = mine.get("crafts").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!(craft.get("k").and_then(|v| v.as_i64()), Some(6));
        let sell = t.get("sell").unwrap().as_table().unwrap().get_index(2).unwrap().as_table().unwrap();
        assert_eq!((sell.get("d").unwrap().as_i64(), sell.get("p").unwrap().as_i64(), sell.get("q").unwrap().as_i64()), (Some(24), Some(8), Some(20)));
        assert_eq!((sell.get("t").unwrap().as_f64(), sell.get("u"), sell.get("s").and_then(|v| v.as_str())), (Some(11.0), None, Some("within_day")));
        assert_eq!(t.get("sessions").unwrap().as_i64(), Some(3));
        // A newer app: the latest version and the running one.
        let update = t.get("update").unwrap().as_table().unwrap();
        assert_eq!((update.get("v").and_then(|v| v.as_str()), update.get("cur").and_then(|v| v.as_str())), (Some("0.9.2"), Some("0.9.1")));
        assert_eq!(t.get("latest").and_then(|v| v.as_str()), Some("0.9.2"), "the newest release the app knows");
        assert!(!render(&AddonPayload { update: None, ..payload.clone() }).contains("update ="), "nothing when the app is the latest");
        // The world catalogue's build and day.
        let world = t.get("world").unwrap().as_table().unwrap();
        assert_eq!((world.get("v").and_then(|v| v.as_str()), world.get("at").and_then(|v| v.as_str())), (Some("1.60.1.71346"), Some("2026-12-12")));
        assert!(!render(&AddonPayload { world: None, ..payload.clone() }).contains("world ="), "nothing before the catalogue is downloaded");
        let hours = t.get("hours").unwrap().as_table().unwrap();
        assert_eq!((hours.len(), hours.get_index(3).and_then(|v| v.as_i64())), (3, Some(21)));
        let plan = mine.get("plan").unwrap().as_table().unwrap();
        assert_eq!((plan.get("profit").unwrap().as_i64(), plan.get("cash").unwrap().as_i64()), (Some(1234), Some(99)));
        // The gold the plan was made with, its reserve and whose it is.
        assert_eq!((plan.get("gold").unwrap().as_i64(), plan.get("reserve").unwrap().as_f64(), plan.get("who").unwrap().as_str()), (Some(400_000), Some(0.25), Some("Player-1-A\"B")));
        // A craft's reagents per craft, a merchant's marked with its price;
        // a shopping line's crafts with the units for each.
        let r = craft.get("r").unwrap().as_table().unwrap();
        let herb = r.get_index(1).unwrap().as_table().unwrap();
        let vial = r.get_index(2).unwrap().as_table().unwrap();
        assert_eq!((herb.get("i").unwrap().as_i64(), herb.get("n").unwrap().as_i64(), herb.get("v")), (Some(1), Some(2), None));
        assert_eq!((vial.get("i").unwrap().as_i64(), vial.get("v").and_then(|v| v.as_bool()), vial.get("p").unwrap().as_i64()), (Some(3371), Some(true), Some(4)));
        // One it makes itself for less than buying it: the recipe, the units
        // a craft of it makes and what it takes.
        let mk = herb.get("mk").unwrap().as_table().unwrap();
        let raw = mk.get("r").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!((mk.get("s").unwrap().as_i64(), mk.get("y").unwrap().as_i64(), raw.get("i").unwrap().as_i64(), raw.get("n").unwrap().as_i64()), (Some(90), Some(1), Some(7), Some(5)));
        assert_eq!(mk.get("n").unwrap().as_i64(), Some(4), "and the crafts of it the plan makes for the batch");
        assert!(vial.get("mk").is_none());
        // How long the batch takes to sell: days (rounded up to a tenth),
        // the units on sale ahead, the sales a day.
        let sells = craft.get("sells").unwrap().as_table().unwrap();
        assert_eq!((sells.get("d").unwrap().as_f64(), sells.get("q").unwrap().as_i64(), sells.get("v").unwrap().as_f64()), (Some(1.7), Some(319), Some(198.0)));
        // Where the batch goes when it is not listed, and who disenchants it.
        assert_eq!((craft.get("outlet").unwrap().as_str(), craft.get("by").unwrap().as_str()), (Some("disenchant"), Some("Liraen Ashwood")));
        let u = shop.get("u").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!((u.get("s").unwrap().as_i64(), u.get("n").unwrap().as_i64()), (Some(7), Some(2)));
        assert!(t.get("shopping").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap().get("u").is_none(), "a line for no craft has no `u`");
        // Goods to buy at one house and sell at another.
        let carry = mine.get("carry").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!((carry.get("i").unwrap().as_i64(), carry.get("n").unwrap().as_i64(), carry.get("max").unwrap().as_i64(), carry.get("sell").unwrap().as_i64()), (Some(9), Some(4), Some(450), Some(900)));
        assert_eq!((carry.get("at").unwrap().as_str(), carry.get("to").unwrap().as_str(), carry.get("name").unwrap().as_str()), (Some("neutral"), Some("alliance"), Some("Carry\"me")));
        assert_eq!((carry.get("p").unwrap().as_i64(), carry.get("d").unwrap().as_f64()), (Some(1_500), Some(1.5)));
        // Deals: a resale to a merchant, and gear to disenchant (`de`), its
        // expected value as the price it is worth.
        let deals = t.get("deals").unwrap().as_table().unwrap();
        let vendor = deals.get_index(1).unwrap().as_table().unwrap();
        assert_eq!((vendor.get("vendor").and_then(|v| v.as_bool()), vendor.get("de")), (Some(true), None));
        // What it earns in all, and the units that counts when fewer.
        assert_eq!((vendor.get("p").unwrap().as_i64(), vendor.get("u")), (Some(80), None));
        let gear = deals.get_index(2).unwrap().as_table().unwrap();
        assert_eq!((gear.get("p").unwrap().as_i64(), gear.get("u").unwrap().as_i64()), (Some(900), Some(1)));
        let de = deals.get_index(2).unwrap().as_table().unwrap();
        assert_eq!((de.get("i").unwrap().as_i64(), de.get("n").unwrap().as_i64(), de.get("max").unwrap().as_i64(), de.get("sell").unwrap().as_i64()), (Some(4), Some(3), Some(3_040), Some(3_800)));
        assert_eq!((de.get("de").and_then(|v| v.as_bool()), de.get("vendor"), de.get("k").unwrap().as_i64(), de.get("name").unwrap().as_str()), (Some(true), None, Some(8), Some("Helm \"x\"")));
        // Goods from a merchant to sell at auction: their own list, at the
        // top (the default character's) and by character; no `lim` when
        // the supply is unlimited.
        let r = t.get("resales").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        let ints = |t: &capital_savedvars::lua::LuaTable, keys: &[&str]| keys.iter().map(|k| t.get(k).and_then(|v| v.as_i64())).collect::<Vec<_>>();
        assert_eq!(ints(r, &["i", "n", "buy", "sell", "net", "npc", "lim"]), vec![Some(10), Some(2), Some(4_000), Some(9_800), Some(9_160), Some(7), Some(1)]);
        assert_eq!((r.get("m").unwrap().as_str(), r.get("name").unwrap().as_str()), (Some("Merchant \"demo\""), Some("Formula: \"x\"")));
        let mine_r = mine.get("resales").unwrap().as_table().unwrap();
        assert_eq!(mine_r.len(), 1);
        let r = mine_r.get_index(1).unwrap().as_table().unwrap();
        assert_eq!((r.get("i").unwrap().as_i64(), r.get("lim")), (Some(11), None));
        // The terminal: trend, movers, best sellers, a week of prices, stock.
        let term = t.get("terminal").unwrap().as_table().unwrap();
        let trend = term.get("trend").unwrap().as_table().unwrap();
        assert_eq!((trend.get("up").unwrap().as_i64(), trend.get("index").unwrap().as_f64()), (Some(3), Some(-1.5)));
        let mover = term.get("movers").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!((mover.get("name").unwrap().as_str(), mover.get("pct").unwrap().as_f64()), (Some("Up\"x"), Some(12.5)));
        assert_eq!(term.get("history").unwrap().as_table().unwrap().get_index(5).unwrap().as_table().unwrap().len(), 3);
        let stock = term.get("stock").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!((stock.get("action").unwrap().as_str(), stock.get("text").unwrap().as_str()), (Some("sell"), Some("Sell it\n]]")));
        let ev = t.get("events").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!((ev.get("at").unwrap().as_i64(), ev.get("title").unwrap().as_str()), (Some(1_796_857_200), Some("Raids \"open\"")));
        let items = ev.get("items").unwrap().as_table().unwrap();
        assert_eq!((items.get_index(13468).unwrap().as_i64(), items.get_index(12360).unwrap().as_i64()), (Some(1), Some(-1)));
        let prices = t.get("prices").unwrap().as_table().unwrap();
        let p = prices.get_index(2447).unwrap().as_table().unwrap();
        assert_eq!(p.get_index(3).unwrap().as_i64(), Some(33));
        assert_eq!(prices.get_index(765).unwrap().as_table().unwrap().get_index(3).unwrap().as_i64(), Some(-1));
        let usual = t.get("usual").unwrap().as_table().unwrap();
        assert_eq!(usual.get_index(2447).unwrap().as_i64(), Some(11));
        // What the units held were bought for; an unknown cost left out.
        let paid = t.get("paid").unwrap().as_table().unwrap();
        let herb = paid.get_index(2447).unwrap().as_table().unwrap();
        assert_eq!((herb.get("c").unwrap().as_i64(), herb.get("n").unwrap().as_i64()), (Some(1_400), Some(60)));
        assert!(paid.get_index(765).is_none());
        assert!(usual.get_index(765).is_none());
        assert_eq!(t.get("unsettled").unwrap().as_table().unwrap().get_index(2447).unwrap().as_bool(), Some(true));
        let moves = t.get("moves").unwrap().as_table().unwrap();
        let of = |id: i64, k: &str| moves.get_index(id).unwrap().as_table().unwrap().get(k).and_then(|v| v.as_i64());
        assert_eq!((of(2447, "s"), of(2447, "u"), of(2447, "k")), (Some(480), Some(250), Some(-12)));
        assert_eq!((of(2448, "s"), of(2448, "u"), of(2448, "k")), (Some(90), Some(200), None));
        let shop = t.get("shopping").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!(shop.get("max").unwrap().as_i64(), Some(23));
        assert_eq!(shop.get("name").unwrap().as_str(), Some("Vial\"x"));
        let post = t.get("posts").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!((post.get("normal").unwrap().as_i64(), post.get("market").unwrap().as_i64()), (Some(20), Some(15)));
        let notice = t.get("notices").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!(notice.get("text").unwrap().as_str(), Some("x\n]]"));
        let proof = t.get("proof").unwrap().as_table().unwrap();
        assert_eq!((proof.get("at").and_then(|v| v.as_i64()), proof.get("since").and_then(|v| v.as_i64())), (Some(1_799_000_000), Some(1_798_017_981)));
        let of = |k: &str| proof.get(k).and_then(|v| v.as_table()).map(|l| (l.get_index(1).and_then(|v| v.as_i64()), l.get_index(2).and_then(|v| v.as_i64()), l.get_index(3).and_then(|v| v.as_bool())));
        assert_eq!(of("steady"), Some((Some(89), Some(581), Some(false))));
        assert_eq!(of("fast"), Some((Some(93), Some(120), Some(true))));
        assert!(!render(&AddonPayload { proof: None, ..payload.clone() }).contains("proof ="));
        let spot = t.get("spots").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        let n = |k: &str| spot.get(k).and_then(|v| v.as_i64());
        assert_eq!((n("i"), n("k"), n("n"), n("max"), n("sell"), n("net")), (Some(8831), Some(6), Some(12), Some(800), Some(980), Some(931)));
        assert_eq!((spot.get("sold").and_then(|v| v.as_f64()), spot.get("name").and_then(|v| v.as_str())), (Some(50.0), Some("Purple \"Lotus\"")));
        assert!(!render(&AddonPayload { spots: vec![], ..payload.clone() }).contains("spots ="));
        let sales = t.get("sales").unwrap().as_table().unwrap();
        assert_eq!((sales.get("from").unwrap().as_str(), sales.get("hours").unwrap().as_i64()), (Some("regional"), Some(2)));
        // Items that teach recipes, by their own id.
        let recipes = t.get("recipes").unwrap().as_table().unwrap();
        let stone = recipes.get_index(13517).unwrap().as_table().unwrap();
        assert_eq!((stone.get("o").unwrap().as_i64(), stone.get("n").unwrap().as_str(), stone.get("f").unwrap().as_str()), (Some(13503), Some("Alchemist's \"Stone\""), Some("alchemy")));
        assert_eq!((stone.get("k").unwrap().as_i64(), stone.get("p").unwrap().as_i64(), stone.get("d").unwrap().as_f64()), (Some(275), Some(-1234), Some(2.5)));
        assert_eq!(stone.get("w").unwrap().as_str(), Some("Liraen, Other"));
        assert_eq!(stone.get("c").unwrap().as_i64(), Some(120_000));
        assert!(stone.get("cd").is_some());
        assert_eq!(stone.get("u").unwrap().as_i64(), Some(77));
        let bare = recipes.get_index(13518).unwrap().as_table().unwrap();
        assert!(bare.get("p").is_none() && bare.get("k").is_none() && bare.get("d").is_none() && bare.get("w").is_none() && bare.get("cd").is_none() && bare.get("c").is_none(), "what is unknown is left out");
        // The stock for the reset: its head line and a row per product.
        let reset = t.get("reset").unwrap().as_table().unwrap();
        assert_eq!(reset.get("when").and_then(|v| v.as_str()), Some("mer 16 dic, 04:00 UTC"));
        assert!(reset.get("head").and_then(|v| v.as_str()).is_some_and(|h| h.starts_with("Per il reset di ")) && reset.get("ctx").is_none());
        let row = reset.get("lines").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!((row.get("i").unwrap().as_i64(), row.get("spell").unwrap().as_i64(), row.get("n").unwrap().as_i64(), row.get("h").unwrap().as_i64(), row.get("lots").unwrap().as_i64()), (Some(900_004), Some(990_001), Some(40), Some(15), Some(7)));
        assert_eq!((row.get("name").unwrap().as_str(), row.get("why").unwrap().as_str()), (Some("Elixir \"x\""), Some("Why\n]]")));
        // Nothing to prepare: no block at all.
        let mut empty = payload.clone();
        empty.reset.as_mut().unwrap().lines.clear();
        assert!(!render(&empty).contains("reset = "));
        let routes = t.get("routes").unwrap().as_table().unwrap();
        let r = routes.get_index(1).unwrap().as_table().unwrap();
        assert_eq!(r.get("zone").unwrap().as_str(), Some("Elwynn \"Forest\""));
        let pt = r.get("points").unwrap().as_table().unwrap().get_index(1).unwrap().as_table().unwrap();
        assert_eq!(pt.get_index(2).unwrap().as_f64(), Some(100.0), "coordinates clamped");
    }

    #[test]
    fn atomic_write() {
        let dir = tempfile::tempdir().unwrap();
        let p = dir.path().join("a/b").join(FILE_NAME);
        write_atomic(&p, "x = 1\n").unwrap();
        write_atomic(&p, "x = 2\n").unwrap();
        assert_eq!(std::fs::read_to_string(&p).unwrap(), "x = 2\n");
        assert_eq!(std::fs::read_dir(p.parent().unwrap()).unwrap().count(), 1, "no temp file left");
    }

    #[test]
    fn the_addon_reads_the_apps_sentences_in_the_language_chosen_in_game() {
        use std::sync::Arc;
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let speaks = |app: &str, game: &str| {
            let mut s = e.settings().unwrap();
            (s.language, s.language_auto) = (app.into(), false);
            e.save_settings(&s).unwrap();
            e.db().set_setting(LANGUAGE_KEY, game).unwrap();
            let p = e.addon_payload(&market, None, &[], now).unwrap();
            assert_eq!(e.settings().unwrap().language, app, "the app's own language stays");
            p
        };
        let english = speaks("en", "");
        let italian = speaks("it", "");
        let mixed = speaks("it", "en");
        assert_eq!((english.language.as_str(), italian.language.as_str(), mixed.language.as_str()), ("en", "it", "it"), "the addon is told the app's language");
        assert!(render(&mixed).contains("\tlang = \"it\",\n\tsaid = \"en\",\n") && !render(&italian).contains("said = "));
        let said = |p: &AddonPayload| render(&AddonPayload { language: String::new(), said: String::new(), ..p.clone() });
        assert_ne!(said(&english), said(&italian));
        assert_eq!(said(&mixed), said(&english), "every sentence in the game's language");
        assert!(said(&italian).contains("Materiali: ") && !said(&mixed).contains("Materiali: "));
        // A language the engine does not speak: the app's.
        assert_eq!(said(&speaks("it", "xx")), said(&italian));
        // The newest save says which it is, and that it is chosen no more.
        let save = |at: i64, lang: &str| format!("AzerothCapitalDB = {{ schema = 2, settings = {{ {lang} }}, characters = {{ [\"Player-1\"] = {{ guid = \"Player-1\", name = \"Liraen\", realm = \"Demo\", region = \"eu\", faction = \"alliance\", updated = {at} }} }} }}");
        let chosen = || e.db().setting(LANGUAGE_KEY).unwrap();
        e.import_saved_variables(&save(now - 20, "lang = \"de\""), now).unwrap();
        assert_eq!(chosen().as_deref(), Some("de"));
        e.import_saved_variables(&save(now - 40, "lang = \"fr\""), now).unwrap();
        assert_eq!(chosen().as_deref(), Some("de"), "an older save changes nothing");
        e.import_saved_variables(&save(now - 10, ""), now).unwrap();
        assert_eq!(chosen().as_deref(), Some(""));
    }

    #[test]
    fn post_queue_keeps_plan_reagents_and_respects_absorption() {
        use std::sync::Arc;
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let plan = e.production_plan(&market, None, None, false).unwrap();
        let payload = e.addon_payload(&market, None, &[], now).unwrap();
        let character = e.characters().unwrap().into_iter().find(|c| c.trades_in(&market)).unwrap();
        let bags: std::collections::HashMap<u32, u64> = character.stock(&[capital_core::character::Location::Bags]).into_iter().collect();
        for line in &payload.posts {
            let reserved = plan.from_stock.iter().find(|(i, _)| *i == line.item_id).map(|(_, q)| *q).unwrap_or(0);
            assert!(line.quantity + reserved <= bags[&line.item_id], "{} posts reserved reagents", line.name);
            assert!(line.min_unit <= line.normal_unit && line.normal_unit <= line.max_unit);
        }
        assert!(payload.shopping.iter().all(|l| l.max_unit >= 1));
    }

    #[test]
    fn every_purchase_names_its_crafts_and_every_craft_its_whole_set() {
        use std::sync::Arc;
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        // Empty bags and a purse: the plan buys its reagents.
        for mut c in e.characters().unwrap() {
            c.holdings.clear();
            c.money = 20_000_000;
            e.db().upsert_character(&c).unwrap();
        }
        let reserve = e.settings().unwrap().planner_reserve;
        let payload = e.addon_payload(&market, None, &[], now).unwrap();
        let characters = e.characters().unwrap();
        let mut planned = 0;
        for c in &payload.characters {
            if c.crafts.is_empty() {
                continue;
            }
            planned += 1;
            // The plan is this character's, made with its gold.
            let me = characters.iter().find(|x| x.id == c.character_id).unwrap();
            assert_eq!(c.plan_for.as_deref(), Some(c.character_id.as_str()));
            assert_eq!((c.plan_gold, c.plan_reserve), (me.money.max(0), reserve));
            for k in &c.crafts {
                assert!(!k.reagents.is_empty() && k.reagents.iter().all(|r| r.per_craft > 0), "{}: what one craft takes", k.name);
            }
            for l in &c.shopping {
                assert!(!l.used_for.is_empty(), "{}: every purchase is for a planned craft", l.name);
                assert_eq!(l.used_for.iter().map(|(_, n)| n).sum::<u64>(), l.quantity, "{}: the crafts' shares add up to the line", l.name);
                for (spell, n) in &l.used_for {
                    let k = c.crafts.iter().find(|k| k.spell_id == *spell).unwrap_or_else(|| panic!("{}: for a craft of the plan", l.name));
                    // (Its own, and those of the reagents it makes first.)
                    let taken: Vec<(&CraftReagent, u64)> = k
                        .reagents
                        .iter()
                        .flat_map(|r| {
                            let made = r.make.iter().flat_map(|m| m.reagents.iter().map(|x| (x, u64::from(x.per_craft) * (u64::from(r.per_craft) * u64::from(k.crafts)).div_ceil(u64::from(m.yields)))));
                            std::iter::once((r, if r.make.is_some() { 0 } else { u64::from(r.per_craft) * u64::from(k.crafts) })).chain(made)
                        })
                        .filter(|(r, _)| r.item_id == l.item_id)
                        .collect();
                    assert!(!taken.is_empty(), "{}: a reagent of {}", l.name, k.name);
                    assert!(*n <= taken.iter().map(|(_, n)| n).sum::<u64>(), "{}: no more than {} takes", l.name, k.name);
                    assert!(taken.iter().all(|(r, _)| r.vendor == l.from_vendor), "{}: bought where the plan buys it", l.name);
                }
            }
        }
        assert!(planned > 0, "the demo plans crafts");
        assert!(payload.characters.iter().any(|c| c.shopping.len() >= 2), "and buys their reagents");
        let text = render(&payload);
        assert!(text.contains(" u = { { s = ") && text.contains(" r = { { i = ") && text.contains("reserve = 0.250"), "written for the addon");
        capital_savedvars::lua::parse_file(&text).unwrap();
    }

    #[test]
    fn ceilings_leave_a_profit_and_floors_cover_the_cost() {
        use capital_core::planner::{PlannedCraft, ShoppingLine};
        let craft = |name: &str, cash, profit| PlannedCraft { spell_id: 1, name: name.into(), product_id: 50, product_name: "P".into(), crafts: 10, cash, expected_profit: profit, units: 10.0, ..Default::default() };
        let line = |used: &str| ShoppingLine { item_id: 9, name: "Herb".into(), quantity: 100, cost: 10_000, from_vendor: false, used_for: vec![used.into()], for_crafts: vec![], convert: None };
        let mut p = ProductionPlan {
            crafts: vec![craft("Thin", 10_000, 400), craft("Fat", 10_000, 5_000)],
            shopping: vec![line("Thin"), line("Fat")],
            from_stock: vec![],
            cash_needed: 0,
            cash_available: 0,
            expected_profit: 0,
            notes: vec![],
            no_volume: vec![],
            low_demand: vec![],
            saturated: vec![],
            shared: vec![],
            owned: vec![],
            crumbs: vec![],
            crumbs_below: 0,
            ..Default::default()
        };
        let lines = shop_lines(&p);
        // 100 copper a unit: a 4 % margin allows 2 % more, a 50 % one 10 %.
        assert_eq!(lines[0].max_unit, 103, "half the thin craft's margin");
        assert_eq!(lines[1].max_unit, 111, "at most 10 %");
        p.shopping[0].used_for = vec!["Thin".into(), "Fat".into()];
        assert_eq!(shop_lines(&p)[0].max_unit, 103, "the thinnest craft the line is for decides");
    }

    #[test]
    fn post_queue_tests_unknown_demand_and_leaves_vendor_items() {
        use capital_core::auctions::{MarketSnapshot, PriceQuote, SourceKind};
        use capital_core::character::{Holding, Location};
        use capital_core::fees::FeeSchedule;
        use std::sync::Arc;
        let quote = |item_id, price, sold_per_day| PriceQuote {
            item_id,
            variant: String::new(),
            min_buyout: price,
            market_value: price,
            median: price,
            quantity: 50,
            auctions: 1,
            sold_per_day,
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: vec![],
        };
        use capital_core::item::ItemInfo;
        use capital_core::market::{House, MarketKey, Region};
        let market = MarketKey::new(Region::Eu, "normal", House::Alliance);
        let snapshot = MarketSnapshot {
            market: market.clone(),
            source: SourceKind::Demo,
            taken_at: 1_000,
            // 1: no sales data; 2: a vendor pays about as much; 3: sells 10 a day.
            quotes: vec![quote(1, 1_000, None), quote(2, 100, Some(50.0)), quote(3, 500, Some(10.0))],
        };
        let mut unknown = ItemInfo::named(1, "Unknown demand");
        unknown.max_stack = Some(20);
        let mut vendored = ItemInfo::named(2, "Vendor pays");
        vendored.vendor_sell = Some(98);
        let book = capital_core::pricing::PriceBook::new(&snapshot, &[unknown, vendored, ItemInfo::named(3, "Sells")], FeeSchedule::FACTION);
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        e.seed_demo(1_796_400_000).unwrap();
        let mut c = e.characters().unwrap().remove(0);
        c.holdings = [1, 2, 3]
            .into_iter()
            .map(|item_id| Holding { item_id, variant: String::new(), quantity: 200, location: Location::Bags, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None })
            .collect();
        let none = Default::default();
        let posts = post_lines(&c, &book, None, &none, &Default::default(), &market);
        let qty = |id| posts.iter().find(|l| l.item_id == id).map(|l| l.quantity);
        assert_eq!(qty(1), Some(20), "one stack where nobody is seen buying yet");
        assert_eq!(qty(2), None, "the vendor pays about as much");
        let three = posts.iter().find(|l| l.item_id == 3).unwrap();
        assert!(three.min_unit >= 375, "never under three quarters of the market");
        assert_eq!(qty(3), Some(15), "a day and a half of sales");
        // What the next raid nights and a path take of it stays, first what
        // the bank holds of it.
        let kept = |raid| [(3, crate::kept::Kept { path: 5, raid, ..Default::default() })].into_iter().collect();
        let three = |c: &capital_core::character::Character, raid| post_lines(c, &book, None, &kept(raid), &Default::default(), &market).iter().find(|l| l.item_id == 3).map(|l| l.quantity);
        assert_eq!((three(&c, 185), three(&c, 195)), (Some(10), None));
        let mut banked = c.clone();
        banked.holdings.push(Holding { quantity: 4, location: Location::Bank, ..c.holdings[2].clone() });
        assert_eq!(three(&banked, 195), Some(4));

        // Someone sells it at 500 where it fetched 1,000 all week: posted at
        // 900 until two auctions of it expired, then at today's price; the
        // market's price is said beside it.
        let book = book.with_usual([(3, 1_000)].into_iter().collect());
        let line = |tries: u32, book: &capital_core::pricing::PriceBook| {
            let tries = [((c.id.clone(), market.id(), 3), tries)].into_iter().collect();
            let l = post_lines(&c, book, None, &none, &tries, &market).into_iter().find(|l| l.item_id == 3).unwrap();
            (l.min_unit, l.normal_unit, l.market_unit)
        };
        assert_eq!(line(0, &book), (375, 900, Some(500)));
        assert_eq!(line(1, &book), (375, 900, Some(500)));
        assert_eq!(line(2, &book), (375, 500, None), "then the market's");
        // The week a market reset moved is no level.
        assert_eq!(line(0, &book.clone().with_unsettled([3].into_iter().collect())), (375, 500, None));
        // Nor the region's price, for a house cheaper than its region.
        let mut paid = quote(3, 500, Some(10.0));
        paid.avg_sale = Some(1_000);
        let regional = capital_core::pricing::PriceBook::new(&MarketSnapshot { quotes: vec![paid], ..snapshot.clone() }, &[ItemInfo::named(3, "Sells")], FeeSchedule::FACTION);
        assert_eq!((regional.usual(3), line(0, &regional)), (Some(1_000), (375, 500, None)));
    }
}
