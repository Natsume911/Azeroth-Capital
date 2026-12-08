//! Demonstration data: a self-contained, clearly fictional market so the
//! app can be explored without a game account or network. Item ids start at
//! 900 001 and names are invented, so demo data can never be mistaken for
//! real prices.

use std::collections::BTreeMap;

use capital_core::auctions::{aggregate, Listing, MarketSnapshot, SourceKind};
use capital_core::character::{Character, CurrencyAmount, Holding, Location, ProfessionSkill};
use capital_core::item::{ItemInfo, Quality};
use capital_core::ledger::{EntryKind, LedgerEntry};
use capital_core::market::{House, MarketKey};
use capital_core::recipe::{Reagent, Recipe};
use capital_core::{Timestamp, DAY};
use capital_savedvars::MapPoint;

use crate::{Engine, Result};

struct Rng(u64);
impl Rng {
    fn f(&mut self) -> f64 {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((self.0 >> 11) as f64) / ((1u64 << 53) as f64)
    }
    fn normal(&mut self) -> f64 {
        let (u1, u2) = (self.f().max(1e-12), self.f());
        (-2.0 * u1.ln()).sqrt() * (2.0 * std::f64::consts::PI * u2).cos()
    }
}

/// (id, name, quality, base price, daily volume, vendor sell)
const ITEMS: &[(u32, &str, Quality, f64, f64, i64)] = &[
    (900_001, "Moonpetal (demo)", Quality::Common, 180.0, 400.0, 10),
    (900_002, "Sunthistle (demo)", Quality::Common, 95.0, 650.0, 5),
    (900_003, "Glass Vial (demo)", Quality::Common, 22.0, 900.0, 1),
    (900_004, "Elixir of Fortitude (demo)", Quality::Common, 1_150.0, 220.0, 100),
    (900_005, "Draught of Clarity (demo)", Quality::Uncommon, 2_600.0, 60.0, 250),
    (900_006, "Ironstone Ore (demo)", Quality::Common, 320.0, 500.0, 25),
    (900_007, "Ironstone Bar (demo)", Quality::Common, 700.0, 380.0, 60),
    (900_008, "Starsilk Cloth (demo)", Quality::Common, 410.0, 300.0, 30),
    (900_009, "Bolt of Starsilk (demo)", Quality::Common, 1_900.0, 140.0, 150),
    (900_010, "Ember Essence (demo)", Quality::Uncommon, 9_800.0, 25.0, 800),
    (900_011, "Transmuted Emberstone (demo)", Quality::Rare, 41_000.0, 8.0, 2_000),
];

/// The demo recipes as the leveling path sees them: thresholds, and a
/// philter the trainer teaches later.
fn skill_recipes() -> Vec<capital_core::leveling::SkillRecipe> {
    let thresholds = [(990_001, 215, 245), (990_002, 245, 290), (990_003, 100, 150), (990_004, 150, 190), (990_005, 275, 285)];
    let mut out: Vec<capital_core::leveling::SkillRecipe> = recipes()
        .into_iter()
        .filter_map(|r| {
            let (_, yellow, grey) = thresholds.iter().find(|t| t.0 == r.spell_id)?;
            Some(capital_core::leveling::SkillRecipe {
                spell_id: r.spell_id,
                recipe_id: None,
                name: r.name,
                profession: r.profession,
                product_id: r.product_id,
                yield_min: r.yield_min,
                yield_max: r.yield_max,
                reagents: r.reagents,
                taught_by: Vec::new(),
                learn: None,
                yellow: *yellow,
                grey: *grey,
                cooldown_secs: r.cooldown_secs,
            })
        })
        .collect();
    out.push(capital_core::leveling::SkillRecipe {
        spell_id: 990_006,
        recipe_id: None,
        name: "Philter of Dawn (demo)".into(),
        profession: "alchemy".into(),
        // An elixir worth a few times its herbs: an ordinary margin for a
        // recipe a trainer teaches.
        product_id: 900_004,
        yield_min: 1,
        yield_max: 1,
        reagents: vec![Reagent { item_id: 900_002, quantity: 3 }, Reagent { item_id: 900_003, quantity: 1 }],
        taught_by: Vec::new(),
        learn: None,
        yellow: 285,
        grey: 320,
        cooldown_secs: None,
    });
    out
}

fn recipes() -> Vec<Recipe> {
    let r = |spell: u32, name: &str, prof: &str, product: u32, reagents: &[(u32, u32)], cd: Option<u32>| Recipe {
        spell_id: spell,
        name: name.into(),
        profession: prof.into(),
        product_id: product,
        yield_min: 1,
        yield_max: 1,
        reagents: reagents.iter().map(|(i, q)| Reagent { item_id: *i, quantity: *q }).collect(),
        recipe_item_id: None,
        taught_by: vec![],
        skill_required: None,
        cooldown_secs: cd,
        aliases: Vec::new(),
    };
    vec![
        r(990_001, "Elixir of Fortitude (demo)", "alchemy", 900_004, &[(900_001, 2), (900_002, 1), (900_003, 1)], None),
        r(990_002, "Draught of Clarity (demo)", "alchemy", 900_005, &[(900_001, 3), (900_002, 4), (900_003, 1)], None),
        r(990_003, "Smelt Ironstone (demo)", "mining", 900_007, &[(900_006, 2)], None),
        r(990_004, "Bolt of Starsilk (demo)", "tailoring", 900_009, &[(900_008, 4)], None),
        r(990_005, "Transmute: Emberstone (demo)", "alchemy", 900_011, &[(900_010, 3), (900_007, 2)], Some(82_800)),
    ]
}

impl Engine {
    /// Fills the (empty) database with three weeks of fictional hourly
    /// market history for the Alliance, Horde and Blackwater houses of the
    /// active ruleset, a demo character, ledger and farming points.
    pub fn seed_demo(&self, now: Timestamp) -> Result<()> {
        let settings = self.settings()?;
        let alliance = MarketKey::new(settings.region, &settings.ruleset, House::Alliance);
        let horde = alliance.with_house(House::Horde);
        let mut rng = Rng(0x00A2_E207);
        let items: Vec<ItemInfo> = ITEMS
            .iter()
            .map(|(id, name, q, _, _, vs)| {
                let mut i = ItemInfo::named(*id, *name);
                i.quality = Some(*q);
                i.vendor_sell = Some(*vs);
                i.sold_by_vendor = *id == 900_003;
                i.vendor_buy = (*id == 900_003).then_some(15);
                // Leveled consumables, for the demand forecast.
                i.required_level = match id {
                    900_004 => Some(24),
                    900_005 => Some(36),
                    _ => None,
                };
                i.class_name = Some(if matches!(id, 900_004 | 900_005) { "Consumable" } else { "Tradeskill" }.into());
                i
            })
            .collect();
        let mut db = self.db();
        db.upsert_items(&items, now)?;
        db.replace_recipes("demo", &recipes(), now)?;
        db.replace_skill_recipes(&skill_recipes(), now)?;

        let hours = 21 * 24;
        let start = (now - hours * 3_600).div_euclid(3_600) * 3_600;
        // Blackwater: fewer goods, a fifth cheaper (its own random sequence,
        // so the two faction houses stay as they were).
        let neutral = alliance.with_house(House::Neutral);
        let mut rng_neutral = Rng(0x00B1_AC4A);
        for (market, level, supply) in [(&alliance, 1.0, 1.0), (&horde, 1.18, 1.0), (&neutral, 0.80, 0.3)] {
            let rng: &mut Rng = if market.house == House::Neutral { &mut rng_neutral } else { &mut rng };
            let mut drift: BTreeMap<u32, f64> = BTreeMap::new();
            for h in 0..=hours {
                let at = start + h * 3_600;
                let hour_of_day = (at.div_euclid(3_600) % 24) as f64;
                let weekday = at.div_euclid(DAY) % 7;
                let mut listings = Vec::new();
                for (id, _, _, base, volume, _) in ITEMS {
                    let d = drift.entry(*id).or_insert(0.0);
                    *d = 0.97 * *d + 0.02 * rng.normal();
                    // Evening peak and a mid-week raid-night bump.
                    let season = 0.06 * (2.0 * std::f64::consts::PI * (hour_of_day - 20.0) / 24.0).cos() + if weekday == 2 { 0.05 } else { 0.0 };
                    let trend = if *id == 900_010 { 0.0004 * h as f64 } else { 0.0 };
                    let price = base * level * (*d + season + trend).exp();
                    let depth = (volume * 0.8 * supply).max(4.0);
                    for k in 0..12 {
                        let p = (price * (1.0 + 0.025 * k as f64 + 0.01 * rng.f())).round() as i64;
                        let q = ((depth / 12.0) * (0.5 + rng.f())).round().max(1.0) as u64;
                        listings.push(Listing { item_id: *id, variant: String::new(), quantity: q, unit_buyout: p.max(1) });
                    }
                    // An occasional bargain listing.
                    if rng.f() < 0.03 {
                        listings.push(Listing { item_id: *id, variant: String::new(), quantity: 3, unit_buyout: (price * 0.55) as i64 });
                    }
                }
                let mut quotes = aggregate(&listings);
                for q in &mut quotes {
                    if let Some((_, _, _, _, v, _)) = ITEMS.iter().find(|x| x.0 == q.item_id) {
                        q.sold_per_day = Some(v * (0.9 + 0.2 * rng.f()));
                    }
                }
                db.insert_snapshot(&MarketSnapshot { market: market.clone(), source: SourceKind::Demo, taken_at: at, quotes }, at)?;
            }
        }

        let character = Character {
            id: "demo-liraen".into(),
            name: "Liraen (demo)".into(),
            region: alliance.region,
            ruleset: alliance.ruleset.clone(),
            faction: "alliance".into(),
            race: Some("Human".into()),
            class: Some("PRIEST".into()),
            level: 42,
            money: 1_250_000,
            holdings: vec![
                Holding { item_id: 900_001, variant: String::new(), quantity: 64, location: Location::Bags, bound: false, listed_unit_price: None, expires_at: None, listed_house: None },
                Holding { item_id: 900_002, variant: String::new(), quantity: 40, location: Location::Bags, bound: false, listed_unit_price: None, expires_at: None, listed_house: None },
                Holding { item_id: 900_003, variant: String::new(), quantity: 20, location: Location::Bank, bound: false, listed_unit_price: None, expires_at: None, listed_house: None },
                Holding { item_id: 900_010, variant: String::new(), quantity: 6, location: Location::Bank, bound: false, listed_unit_price: None, expires_at: None, listed_house: None },
                Holding { item_id: 900_004, variant: String::new(), quantity: 15, location: Location::Auctions, bound: false, listed_unit_price: Some(1_190), expires_at: None, listed_house: None },
            ],
            professions: vec![
                ProfessionSkill { name: "Alchemy".into(), rank: 210, max_rank: 225 },
                ProfessionSkill { name: "Herbalism".into(), rank: 225, max_rank: 225 },
            ],
            known_recipes: vec![990_001, 990_002, 990_005],
            profile_recipes: Vec::new(),
            battlenet_id: None,
            cooldowns: Default::default(),
            trainer_reach: Default::default(),
            // Three weeks of gold, every six hours: a fictional climb from
            // 60g to 125g with the ups and downs of trading.
            money_log: (0..=84i64)
                .map(|k| {
                    let t = now - (84 - k) * 6 * 3_600;
                    let trend = 600_000.0 + 650_000.0 * (k as f64 / 84.0);
                    let wave = 45_000.0 * ((k as f64) * 0.7).sin() + 20_000.0 * ((k as f64) * 2.3).cos();
                    (t, (trend + wave).round().min(1_250_000.0) as i64)
                })
                .collect(),
            currencies: vec![CurrencyAmount { id: 3402, name: "Merchant's Favor".into(), quantity: 120 }],
            reputations: vec![],
            observed: [("bags".to_string(), now - 3_600), ("bank".to_string(), now - 2 * DAY)].into_iter().collect(),
            gear: Vec::new(),
            talents: Vec::new(),
            unspent_talents: None,
            spec: None,
            stats: Default::default(),
            purchases: Vec::new(),
            updated_at: now - 3_600,
        };
        db.upsert_character(&character)?;

        let mut ledger = Vec::new();
        for d in 0..20 {
            let at = now - d * DAY - 7_200;
            ledger.push(LedgerEntry {
                id: format!("demo-buy-{d}"),
                at: at - 3_600,
                character_id: character.id.clone(),
                kind: EntryKind::Purchase,
                item_id: Some(900_001),
                item_name: "Moonpetal (demo)".into(),
                quantity: 40,
                amount: -(40 * (170 + (d % 4) * 6)),
                fee: 0,
                counterparty: None,
                note: None,
            });
            let gross = 18 * (1_120 + (d % 5) * 15);
            ledger.push(LedgerEntry {
                id: format!("demo-sale-{d}"),
                at,
                character_id: character.id.clone(),
                kind: EntryKind::Sale,
                item_id: Some(900_004),
                item_name: "Elixir of Fortitude (demo)".into(),
                quantity: 18,
                amount: gross - gross / 20,
                fee: gross / 20,
                counterparty: None,
                note: None,
            });
        }
        db.insert_ledger(&ledger)?;

        // Three weeks of demand profiles: a fictional population whose
        // median level climbs from 22 to 31.
        for market in [&alliance, &horde] {
            for d in 0..=20i64 {
                let at = now - (20 - d) * DAY;
                let mean = 22.0 + 0.45 * d as f64;
                let mut p = BTreeMap::new();
                let mut total = 0.0;
                for (i, (lo, hi)) in capital_core::demand::BRACKETS.iter().enumerate() {
                    let cdf = |x: f64| capital_core::liquidity::normal_cdf((x - mean) / 8.0);
                    let units = 5_000.0 * (cdf(*hi as f64 + 0.5) - cdf(*lo as f64 - 0.5));
                    p.insert(format!("lvl:{i}"), units);
                    total += units;
                }
                p.insert("total".into(), total);
                p.insert("median_level".into(), mean);
                for (kind, share) in [("cloth", 0.31), ("leather", 0.27 + 0.002 * d as f64), ("mail", 0.2), ("plate", 0.22)] {
                    p.insert(format!("armor:{kind}"), total * share);
                }
                db.insert_demand_profile(market, at, &p)?;
            }
        }

        let points: Vec<MapPoint> = [(22.5, 31.0), (35.2, 18.7), (48.9, 27.4), (61.3, 40.2), (55.0, 58.8), (38.4, 63.1), (24.6, 52.9)]
            .iter()
            .enumerate()
            .map(|(i, (x, y))| MapPoint {
                id: format!("demo-{i}"),
                zone: "Whisperwind Vale (demo)".into(),
                map_id: None,
                x: *x,
                y: *y,
                name: "Moonpetal (demo)".into(),
                kind: "herb".into(),
                at: now,
                character_id: Some(character.id.clone()),
            })
            .collect();
        db.upsert_points(&points, "demo")?;
        drop(db);

        let mut s = settings;
        s.house = House::Alliance;
        self.save_settings(&s)?;
        self.watch(&alliance, 900_010, Some(9_000), None, now)?;
        Ok(())
    }
}
