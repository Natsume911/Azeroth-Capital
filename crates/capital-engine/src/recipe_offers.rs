//! Recipes as investments: every item on sale here that teaches a recipe
//! one of your characters could learn, with what it costs, what one craft
//! earns at today's prices, and in how many crafts and days it pays for
//! itself selling your share of the product's sales. The same rule as the
//! addon's tooltip on a recipe item (`RecipeItems.lua`).

use capital_core::market::MarketKey;
use serde::{Deserialize, Serialize};

use crate::analysis::book_for;
use crate::leveling::profession_slug;
use crate::settings::Settings;
use crate::{Engine, Result};

/// The part of a product's sales one seller can count on, when not set: the
/// addon's tooltip on a recipe item uses it (`RecipeItems.lua`); the app's
/// page uses the market share of the settings, as the plan does.
pub const SHARE: f64 = 0.10;
/// Sold a day below which a product hardly sells.
pub const THIN: f64 = 0.2;

/// A recipe bought at `price`: in how many crafts and days (selling a tenth
/// of the product's sales) it pays for itself, and the verdict (`good`,
/// `slow`, `bad`, `unknown`). The addon's tooltip on a recipe item uses the
/// same rule (`R.Payback`, checked against `fixtures/parity.lua`).
pub fn payback(price: Option<i64>, profit: Option<i64>, sold: Option<f64>, cooldown: bool) -> (Option<u32>, Option<f64>, &'static str) {
    payback_at(SHARE, price, profit, sold, cooldown)
}

/// [`payback`] selling `share` of the product's sales (the user's market
/// share, as the plan counts it) instead of a fixed tenth.
pub fn payback_at(share: f64, price: Option<i64>, profit: Option<i64>, sold: Option<f64>, cooldown: bool) -> (Option<u32>, Option<f64>, &'static str) {
    let share = if share.is_finite() && share > 0.0 { share.min(1.0) } else { SHARE };
    let crafts = match (price, profit) {
        (Some(price), Some(p)) if p > 0 => Some(((price as f64) / p as f64).ceil() as u32),
        _ => None,
    };
    let per_day = if cooldown { 0.0 } else { sold.unwrap_or(0.0) * share };
    let days = crafts.filter(|_| per_day > 0.0).map(|c| c as f64 / per_day);
    let level = match profit {
        None => "unknown",
        Some(p) if p <= 0 => "bad",
        _ if sold.map_or(true, |s| s < THIN) => "slow",
        _ if price.is_none() => "good",
        _ if cooldown => "slow",
        _ => match days {
            Some(d) if d <= 7.0 => "good",
            Some(d) if d <= 30.0 => "slow",
            _ => "bad",
        },
    };
    (crafts, days, level)
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RecipeOffer {
    /// The item that teaches (recipe, pattern, plans, formula…).
    pub item_id: u32,
    pub item_name: String,
    pub icon: Option<String>,
    pub quality: Option<u8>,
    /// What it teaches.
    pub recipe: String,
    pub profession: String,
    pub skill: Option<u32>,
    pub product_id: u32,
    pub product_name: String,
    /// The cheapest auction of the recipe item.
    pub price: i64,
    pub auctions: u32,
    /// One craft's profit after the cut and expected deposits; `None`
    /// when a price is missing.
    pub profit: Option<i64>,
    pub sold_per_day: Option<f64>,
    pub cooldown: bool,
    /// Characters who could learn it now (the profession, at the skill).
    pub learners: Vec<String>,
    /// Characters of the profession not at the skill yet.
    pub later: Vec<String>,
    /// Characters who already know it.
    pub known_by: Vec<String>,
    pub crafts_to_pay_back: Option<u32>,
    pub days_to_pay_back: Option<f64>,
    /// `good` (within a week), `slow` (within a month, a cooldown, or a
    /// product that hardly sells), `bad` (loses money or over a month),
    /// `unknown` (a price missing), `known`.
    pub verdict: String,
    pub reason: String,
    /// With the house's persistence of the margins (profits fade): the
    /// chance, in tenths, that it pays for itself within 30 days ("7 times
    /// in 10"), and the median day among the paths that do ("usually in 9
    /// days"). `None`: not enough history ("first estimate").
    #[serde(default)]
    pub payback_tenths: Option<u8>,
    #[serde(default)]
    pub payback_days_p50: Option<f64>,
}

/// The days a recipe's payback is looked at.
pub const PAYBACK_HORIZON: u32 = 30;

fn tr(settings: &Settings, it: &str, en: &str) -> String {
    if settings.language == "it" { it.to_string() } else { en.to_string() }
}

impl Engine {
    /// The recipe items on sale on `market` that a character of the
    /// account could use, the best investments first.
    pub fn recipe_offers(&self, market: &MarketKey) -> Result<Vec<RecipeOffer>> {
        let settings = self.settings()?;
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else { return Ok(Vec::new()) };
        let characters: Vec<_> = db.characters()?.into_iter().filter(|c| c.trades_in(market)).collect();
        let recipes = crate::analysis::merged_recipes(&db)?;
        drop(db);
        let bands = self.bands(market)?;
        let persistence = bands.persistence_ok().cloned();
        let money = |c: i64| capital_core::money::format_money(c);
        let mut out = Vec::new();
        for r in &recipes {
            let mut teachers: Vec<u32> = r.recipe_item_id.into_iter().chain(r.taught_by.iter().copied()).collect();
            teachers.sort_unstable();
            teachers.dedup();
            for item_id in teachers {
                let Some(q) = book.quote(item_id).filter(|q| q.quantity > 0 && q.min_buyout > 0) else { continue };
                let knows = |c: &capital_core::character::Character| {
                    let k = c.known_recipe_set();
                    k.contains(&r.spell_id) || r.aliases.iter().any(|a| k.contains(a))
                };
                let skill_of = |c: &capital_core::character::Character| c.professions.iter().find(|p| profession_slug(&p.name) == Some(r.profession.as_str())).map(|p| p.rank);
                let known_by: Vec<String> = characters.iter().filter(|c| knows(c)).map(|c| c.name.clone()).collect();
                let learners: Vec<String> = characters.iter().filter(|c| !knows(c) && skill_of(c).is_some_and(|s| s >= r.skill_required.unwrap_or(0))).map(|c| c.name.clone()).collect();
                let later: Vec<String> = characters.iter().filter(|c| !knows(c) && skill_of(c).is_some_and(|s| s < r.skill_required.unwrap_or(0))).map(|c| c.name.clone()).collect();
                if learners.is_empty() && later.is_empty() && known_by.is_empty() {
                    continue; // nobody of the account has the profession
                }
                let eval = capital_core::crafting::evaluate(&book, r, false, &settings.crafting);
                let profit = eval.as_ref().filter(|e| e.complete).map(|e| e.profit);
                let sold = eval.as_ref().and_then(|e| e.sold_per_day).or_else(|| book.quote(r.product_id).and_then(|q| q.sold_per_day));
                let cooldown = r.cooldown_secs.is_some();
                let price = q.min_buyout;
                let (crafts, days, level) = payback_at(settings.market_share, Some(price), profit, sold, cooldown);
                let head = format!("{} {} {}", tr(&settings, "Si ripaga in", "It pays for itself in"), crafts.unwrap_or(0), tr(&settings, "creazioni", "crafts"));
                let (verdict, reason) = if learners.is_empty() && !known_by.is_empty() && later.is_empty() {
                    ("known", tr(&settings, "La conoscete già.", "You already know it."))
                } else {
                    let reason = match (level, profit) {
                        ("bad", Some(p)) if p <= 0 => format!("{} {}", tr(&settings, "Non rende: ogni creazione perde", "It does not pay: every craft loses"), money(-p)),
                        ("unknown", _) => tr(&settings, "Non so dire se rende: il prodotto o un reagente non ha un prezzo qui.", "Cannot tell whether it pays: the product or a reagent has no price here."),
                        ("slow", _) if sold.map_or(true, |s| s < THIN) => tr(&settings, "Rende sulla carta, ma il prodotto si vende poco o non si sa quanto.", "It pays on paper, but the product hardly sells, or it is not known how much."),
                        ("slow", _) if cooldown => format!("{head}{}", tr(&settings, ", uno per cooldown.", ", one per cooldown.")),
                        ("good", _) => format!("{head}: {} {} {}", tr(&settings, "circa", "about"), days.unwrap_or(1.0).ceil().max(1.0), tr(&settings, "giorni vendendo la tua parte.", "days selling your share.")),
                        ("slow", _) => format!("{head}: {} {} {}", tr(&settings, "circa", "about"), days.unwrap_or(0.0).ceil(), tr(&settings, "giorni, lenta.", "days, slow.")),
                        _ => format!("{head}: {}", tr(&settings, "più di un mese al ritmo di oggi.", "over a month at today's pace.")),
                    };
                    (level, reason)
                };
                // When it pays for itself, profits fading as they did here.
                let demand = sold.unwrap_or(0.0) * settings.market_share.clamp(0.0, 1.0);
                let per_day = if cooldown { r.cooldown_secs.map_or(0.0, |cd| 86_400.0 / f64::from(cd.max(1))).min(1.0).min(demand) } else { demand };
                let odds = match (&persistence, profit) {
                    (Some(m), Some(p)) => capital_core::calibration::payback_odds(price, p, per_day, PAYBACK_HORIZON, m, 400),
                    _ => None,
                };
                let reason = match (odds, verdict) {
                    (Some((share, days)), "good" | "slow" | "bad") if profit.is_some_and(|p| p > 0) => {
                        let n = capital_core::outcome::tenths(share);
                        let usual = days.map(|d| tr(&settings, &format!(" (di solito in {:.0} giorni)", d.ceil()), &format!(" (usually in {:.0} days)", d.ceil()))).unwrap_or_default();
                        format!("{reason} {}{usual}.", {
                            let odds = crate::today::times_in_ten(&settings, n);
                            tr(&settings, &format!("Si ripaga entro 30 giorni {odds}"), &format!("Pays for itself within 30 days {odds}"))
                        })
                    }
                    _ => reason,
                };
                let item = book.item(item_id);
                out.push(RecipeOffer {
                    item_id,
                    item_name: book.name(item_id),
                    icon: item.and_then(|i| i.icon.clone()),
                    quality: item.and_then(|i| i.quality).map(|q| q.index()),
                    recipe: r.name.clone(),
                    profession: r.profession.clone(),
                    skill: r.skill_required,
                    product_id: r.product_id,
                    product_name: book.name(r.product_id),
                    price,
                    auctions: q.auctions,
                    profit,
                    sold_per_day: sold,
                    cooldown,
                    learners,
                    later,
                    known_by,
                    crafts_to_pay_back: crafts,
                    days_to_pay_back: days,
                    verdict: verdict.to_string(),
                    reason,
                    payback_tenths: odds.map(|o| capital_core::outcome::tenths(o.0)),
                    payback_days_p50: odds.and_then(|o| o.1),
                });
            }
        }
        let rank = |v: &str| match v {
            "good" => 0,
            "slow" => 1,
            "unknown" => 2,
            "bad" => 3,
            _ => 4,
        };
        out.sort_by(|a, b| {
            rank(&a.verdict)
                .cmp(&rank(&b.verdict))
                .then(a.days_to_pay_back.unwrap_or(f64::INFINITY).total_cmp(&b.days_to_pay_back.unwrap_or(f64::INFINITY)))
                .then(b.profit.unwrap_or(i64::MIN).cmp(&a.profit.unwrap_or(i64::MIN)))
                .then(a.item_id.cmp(&b.item_id))
        });
        Ok(out)
    }
}
