//! What an action is expected to bring, as a range and not a point: the
//! median with the band that holds eight cases in ten (P10 to P90), the
//! mean, the chance of losing gold, and where the figures come from.
//!
//! Every action of a plan (a batch of crafts, a bargain to resell, a trade
//! carried between houses, a sale from stock, a recipe to buy, the path to
//! 300) is worked out as a sample of outcomes, one per scenario, so that
//! the plan's own range is the sum of its actions scenario by scenario:
//! what the prices of one day have in common moves every line of that day
//! together ([`Draws`]: a common factor per scenario, the rest the item's
//! own), and a plan that rests on one big batch gets a wider range than ten
//! equal small ones.
//!
//! The draws come from tables measured on the house's own stored prices
//! ([`crate::calibration`]): the error of the expected sale price by class,
//! the price the plan's past picks fetched over the price it counted. A
//! table that is missing, has too few cases or failed its coverage test
//! gives no range at all: the outcome says "first estimate" (or "cannot be
//! estimated") and keeps only the point estimate. No number is invented.

use serde::{Deserialize, Serialize};

use crate::money::Copper;

/// Scenarios a sample holds.
pub const SCENARIOS: usize = 400;
/// The seed every page draws its scenarios with, so the same action shows
/// the same range wherever it appears (the bargains page and Today's plan).
pub const SEED: u64 = 0x5EED_0A2E;
/// The share of the worst scenarios the prudent value looks at.
pub const WORST_SHARE: f64 = 0.2;

/// Where the figures of an outcome come from.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Evidence {
    /// No table for it yet, or fewer cases than the table needs: no range
    /// is shown, only "first estimate".
    #[default]
    FirstEstimate,
    /// A range from the house's own stored prices (the market's past, or
    /// the plan's past picks), which passed its coverage test there. Shown
    /// with "first estimate (market prices)" until the player's own results
    /// tune it.
    Market,
    /// The class of the item failed its coverage test on this house: no
    /// range, "cannot be estimated".
    CannotEstimate,
    /// The sales the figure rests on are not measured (the scaled estimate
    /// of a house without its own sales): no range, "not measured".
    NotMeasured,
}

impl Evidence {
    pub fn as_str(self) -> &'static str {
        match self {
            Evidence::FirstEstimate => "first_estimate",
            Evidence::Market => "market",
            Evidence::CannotEstimate => "cannot_estimate",
            Evidence::NotMeasured => "not_measured",
        }
    }

    /// Whether a range may be shown.
    pub fn ranged(self) -> bool {
        self == Evidence::Market
    }
}

/// How far the player's own results bear on a range, on top of
/// [`Evidence`] (which keeps its meaning: a range is shown when it is
/// `market`): not yet, tuned on them ("tuned on 43 of your batches"), or
/// checked against them ("checked: 24 of 30 inside the range").
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OwnLevel {
    #[default]
    None,
    Tuned,
    Checked,
}

impl OwnLevel {
    pub fn as_str(self) -> &'static str {
        match self {
            OwnLevel::None => "",
            OwnLevel::Tuned => "tuned",
            OwnLevel::Checked => "checked",
        }
    }
}

/// The player's own results behind a range ([`OwnLevel`]): the level, the
/// results it rests on (`cases`, of the kind `unit`: `batches`, `sales`,
/// `auctions`) and, when checked, how many fell inside.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct OwnEvidence {
    pub level: OwnLevel,
    pub cases: u32,
    pub inside: u32,
    pub unit: String,
}

impl OwnEvidence {
    /// The words beside the figure: "tarato su 43 tuoi lotti" / "tuned on
    /// 43 of your batches"; "verificato: 24 su 30 nella fascia" /
    /// "checked: 24 of 30 inside the range". Empty when the player's
    /// results do not bear on it yet.
    pub fn words(&self, it: bool) -> String {
        let n = self.cases;
        match (self.level, it) {
            (OwnLevel::None, _) => String::new(),
            (OwnLevel::Checked, true) => format!("verificato: {} su {n} nella fascia", self.inside),
            (OwnLevel::Checked, false) => format!("checked: {} of {n} inside the range", self.inside),
            (OwnLevel::Tuned, true) => match self.unit.as_str() {
                "sales" => format!("tarato su {n} tue vendite"),
                "auctions" => format!("tarato su {n} tue aste"),
                _ => format!("tarato su {n} tuoi lotti"),
            },
            (OwnLevel::Tuned, false) => match self.unit.as_str() {
                "sales" => format!("tuned on {n} of your sales"),
                "auctions" => format!("tuned on {n} of your auctions"),
                _ => format!("tuned on {n} of your batches"),
            },
        }
    }
}

/// The outcome of an action, or of a whole plan, in copper.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Outcome {
    /// The band (P10 to P90) and the median; `None` without a calibrated
    /// table ([`Evidence::ranged`]).
    pub p10: Option<Copper>,
    pub p50: Option<Copper>,
    pub p90: Option<Copper>,
    /// The mean; the point estimate when there is no range.
    pub mean: Copper,
    /// The chance of losing gold, with the range.
    pub p_loss: Option<f64>,
    pub evidence: Evidence,
    /// Cases the range rests on (batches picked, prices scored).
    pub cases: u32,
    /// The player's own results behind the range, when they bear on it.
    #[serde(default)]
    pub own: OwnEvidence,
}

impl Outcome {
    /// A point estimate with no range.
    pub fn point(mean: Copper, evidence: Evidence) -> Outcome {
        Outcome { mean, evidence: if evidence == Evidence::Market { Evidence::FirstEstimate } else { evidence }, ..Default::default() }
    }

    /// The chance of a loss in tenths, as shown ("loses 2 times in 10").
    pub fn loss_tenths(&self) -> Option<u8> {
        self.p_loss.map(tenths)
    }

    /// The width of the band (P90 − P10).
    pub fn width(&self) -> Option<Copper> {
        Some(self.p90? - self.p10?)
    }
}

/// A chance in tenths (0 to 10), as every page shows it.
pub fn tenths(p: f64) -> u8 {
    if p.is_finite() { (p * 10.0).round().clamp(0.0, 10.0) as u8 } else { 0 }
}

/// Copper to whole gold, as the head figure shows it: rounded to the
/// nearest gold, halves away from zero. The addon rounds the same way
/// (`T.Gold`, checked against `fixtures/parity.lua`).
pub fn whole_gold(copper: Copper) -> i64 {
    let g = copper as f64 / 10_000.0;
    if g >= 0.0 { (g + 0.5).floor() as i64 } else { -((-g + 0.5).floor() as i64) }
}

// ------------------------------------------------------------------ samples

/// Outcomes of an action, one per scenario (copper, as floats).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Sample(pub Vec<f64>);

impl Sample {
    pub fn zeros(n: usize) -> Sample {
        Sample(vec![0.0; n])
    }

    pub fn constant(n: usize, v: f64) -> Sample {
        Sample(vec![v; n])
    }

    pub fn len(&self) -> usize {
        self.0.len()
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn mean(&self) -> f64 {
        if self.0.is_empty() {
            0.0
        } else {
            self.0.iter().sum::<f64>() / self.0.len() as f64
        }
    }

    /// Adds another sample scenario by scenario (same length).
    pub fn add(&mut self, other: &Sample) {
        if self.0.is_empty() {
            self.0 = other.0.clone();
            return;
        }
        for (a, b) in self.0.iter_mut().zip(&other.0) {
            *a += b;
        }
    }

    /// The `q` quantile (linear between order statistics).
    pub fn quantile(&self, q: f64) -> f64 {
        let mut v = self.0.clone();
        quantile_sorted(sort(&mut v), q)
    }

    /// The mean of the worst `share` of the scenarios.
    pub fn worst_mean(&self, share: f64) -> f64 {
        let mut v = self.0.clone();
        let v = sort(&mut v);
        if v.is_empty() {
            return 0.0;
        }
        let k = ((v.len() as f64 * share).ceil() as usize).clamp(1, v.len());
        v[..k].iter().sum::<f64>() / k as f64
    }

    /// The indices of the worst `share` of the scenarios.
    pub fn worst_indices(&self, share: f64) -> Vec<usize> {
        let mut idx: Vec<usize> = (0..self.0.len()).collect();
        idx.sort_by(|a, b| self.0[*a].total_cmp(&self.0[*b]).then(a.cmp(b)));
        let k = ((self.0.len() as f64 * share).ceil() as usize).clamp(usize::from(!self.0.is_empty()), self.0.len());
        idx.truncate(k);
        idx
    }

    /// The prudent value of the sample: `(1 − ρ) · mean + ρ · mean of the
    /// worst fifth` ([`crate::allocate::Risk`]).
    pub fn prudent(&self, rho: f64) -> f64 {
        let rho = rho.clamp(0.0, 1.0);
        if rho == 0.0 {
            return self.mean();
        }
        (1.0 - rho) * self.mean() + rho * self.worst_mean(WORST_SHARE)
    }

    /// The outcome the sample describes, with its evidence. A sample under
    /// a table that may not show a range keeps only its mean.
    pub fn outcome(&self, evidence: Evidence, cases: u32) -> Outcome {
        let mean = self.mean().round() as Copper;
        if !evidence.ranged() || self.0.is_empty() {
            return Outcome::point(mean, evidence);
        }
        let mut v = self.0.clone();
        let v = sort(&mut v);
        let q = |p: f64| quantile_sorted(v, p).round() as Copper;
        Outcome {
            p10: Some(q(0.10)),
            p50: Some(q(0.50)),
            p90: Some(q(0.90)),
            mean,
            p_loss: Some(v.iter().filter(|x| **x < 0.0).count() as f64 / v.len() as f64),
            evidence,
            cases,
            own: OwnEvidence::default(),
        }
    }
}

fn sort(v: &mut [f64]) -> &[f64] {
    v.sort_by(|a, b| a.total_cmp(b));
    v
}

fn quantile_sorted(v: &[f64], q: f64) -> f64 {
    match v.len() {
        0 => 0.0,
        1 => v[0],
        n => {
            let x = q.clamp(0.0, 1.0) * (n - 1) as f64;
            let i = x.floor() as usize;
            let j = (i + 1).min(n - 1);
            v[i] + (v[j] - v[i]) * (x - i as f64)
        }
    }
}

// -------------------------------------------------------------------- draws

/// A distribution known by three quantiles (P10, P50, P90), drawn as a
/// split normal through them: each half its own spread, so a long upper
/// tail stays long. Values are in whatever space the table keeps (log
/// price errors, log ratios).
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Quantiles3 {
    pub p10: f64,
    pub p50: f64,
    pub p90: f64,
}

/// `Φ⁻¹(0.9)`.
pub const Z90: f64 = 1.281_551_565_545;

/// How heavy the falls are ([`Quantiles3::drawn`]; Tukey's *h*): 0 is a
/// normal's.
pub const TAIL: f64 = 0.37;

impl Quantiles3 {
    pub fn new(p10: f64, p50: f64, p90: f64) -> Quantiles3 {
        let mid = p50;
        Quantiles3 { p10: p10.min(mid), p50: mid, p90: p90.max(mid) }
    }

    /// The value at standard normal `z`.
    pub fn at_z(&self, z: f64) -> f64 {
        if z < 0.0 {
            self.p50 + (self.p50 - self.p10) / Z90 * z
        } else {
            self.p50 + (self.p90 - self.p50) / Z90 * z
        }
    }

    /// The value at standard normal `z` as prices really spread around their
    /// middle: closer to it than a normal's between the 10th and the 90th
    /// percentile (which stay where they were measured), and much further
    /// down past the 10th. Of 1.36 million prices one and three days later
    /// (36 houses, 14 to 27 December 2026, each against the range its house
    /// knew that evening), 3 in 100 fell under the point a normal passes one
    /// time in a hundred, and a price in twenty more than usual stayed in
    /// the middle. One shape fits every class and both horizons
    /// ([`TAIL`]); `capital market-data replay` measures it again. Past the
    /// 90th percentile it stays a normal's: a price that jumps to several
    /// times itself is not counted on.
    pub fn drawn(&self, z: f64) -> f64 {
        if z > Z90 {
            return self.at_z(z);
        }
        self.at_z(z * (TAIL / 2.0 * (z * z - Z90 * Z90)).exp())
    }

    /// The value at probability `u`.
    pub fn at(&self, u: f64) -> f64 {
        self.at_z(inverse_normal(u))
    }

    /// The mean of the split normal.
    pub fn mean(&self) -> f64 {
        // E[z | z < 0] = −√(2/π), weights one half each.
        let k = (2.0 / std::f64::consts::PI).sqrt() / Z90 / 2.0;
        self.p50 + k * ((self.p90 - self.p50) - (self.p50 - self.p10))
    }
}

/// Correlated draws for a plan: in each scenario a factor common to every
/// item (the day's move), and each item's own part. Item `key` in scenario
/// `s` draws `z = √ρ · Z_s + √(1 − ρ) · ε(s, key)`, deterministically: the
/// same plan gives the same range, and the same item the same draws in
/// every line that holds it.
#[derive(Clone, Debug, PartialEq)]
pub struct Draws {
    pub scenarios: usize,
    pub seed: u64,
    /// The share of the variance common to the scenario's items.
    pub rho: f64,
    common: Vec<f64>,
}

impl Draws {
    pub fn new(scenarios: usize, seed: u64, rho: f64) -> Draws {
        let common = (0..scenarios).map(|s| inverse_normal(unit(mix(seed ^ 0xC0FF_EE00_D15E_A5E5, s as u64, 0)))).collect();
        Draws { scenarios, seed, rho: if rho.is_finite() { rho.clamp(0.0, 0.95) } else { 0.0 }, common }
    }

    /// The standard normal draw of item `key` in scenario `s`.
    pub fn z(&self, s: usize, key: u64) -> f64 {
        let own = inverse_normal(unit(mix(self.seed, s as u64, key)));
        self.rho.sqrt() * self.common.get(s).copied().unwrap_or(0.0) + (1.0 - self.rho).sqrt() * own
    }

    /// The uniform draw of item `key` in scenario `s`.
    pub fn u(&self, s: usize, key: u64) -> f64 {
        crate::liquidity::normal_cdf(self.z(s, key)).clamp(1e-9, 1.0 - 1e-9)
    }

    /// One of `n` blocks (past days) for scenario `s`, the same for every
    /// item of the scenario.
    pub fn pick(&self, s: usize, n: usize) -> usize {
        if n == 0 {
            return 0;
        }
        (mix(self.seed ^ 0xDA75_B10C_0000_0001, s as u64, 0) % n as u64) as usize
    }

    /// The draws of item `key` through a table, one per scenario.
    pub fn of(&self, key: u64, q: &Quantiles3) -> Vec<f64> {
        (0..self.scenarios).map(|s| q.at_z(self.z(s, key))).collect()
    }
}

/// splitmix64 of the three numbers.
fn mix(seed: u64, a: u64, b: u64) -> u64 {
    let mut x = seed ^ a.wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ b.wrapping_mul(0xBF58_476D_1CE4_E5B9).rotate_left(17);
    x = (x ^ (x >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    x = (x ^ (x >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    x ^ (x >> 31)
}

/// A uniform in (0, 1) from 53 bits.
fn unit(x: u64) -> f64 {
    ((x >> 11) as f64 + 0.5) / (1u64 << 53) as f64
}

/// The standard normal quantile (Acklam's rational approximation,
/// relative error under 1.2e-9).
pub fn inverse_normal(p: f64) -> f64 {
    let p = if p.is_finite() { p.clamp(1e-12, 1.0 - 1e-12) } else { 0.5 };
    const A: [f64; 6] = [-3.969_683_028_665_376e1, 2.209_460_984_245_205e2, -2.759_285_104_469_687e2, 1.383_577_518_672_69e2, -3.066_479_806_614_716e1, 2.506_628_277_459_239];
    const B: [f64; 5] = [-5.447_609_879_822_406e1, 1.615_858_368_580_409e2, -1.556_989_798_598_866e2, 6.680_131_188_771_972e1, -1.328_068_155_288_572e1];
    const C: [f64; 6] = [-7.784_894_002_430_293e-3, -3.223_964_580_411_365e-1, -2.400_758_277_161_838, -2.549_732_539_343_734, 4.374_664_141_464_968, 2.938_163_982_698_783];
    const D: [f64; 4] = [7.784_695_709_041_462e-3, 3.224_671_290_700_398e-1, 2.445_134_137_142_996, 3.754_408_661_907_416];
    let low = 0.02425;
    if p < low {
        let q = (-2.0 * p.ln()).sqrt();
        (((((C[0] * q + C[1]) * q + C[2]) * q + C[3]) * q + C[4]) * q + C[5]) / ((((D[0] * q + D[1]) * q + D[2]) * q + D[3]) * q + 1.0)
    } else if p <= 1.0 - low {
        let q = p - 0.5;
        let r = q * q;
        (((((A[0] * r + A[1]) * r + A[2]) * r + A[3]) * r + A[4]) * r + A[5]) * q / (((((B[0] * r + B[1]) * r + B[2]) * r + B[3]) * r + B[4]) * r + 1.0)
    } else {
        let q = (-2.0 * (1.0 - p).ln()).sqrt();
        -(((((C[0] * q + C[1]) * q + C[2]) * q + C[3]) * q + C[4]) * q + C[5]) / ((((D[0] * q + D[1]) * q + D[2]) * q + D[3]) * q + 1.0)
    }
}

/// A stable key for an item and a kind of draw (so a product's price and a
/// reagent's are not the same draw).
pub fn key(item: u32, salt: u32) -> u64 {
    (u64::from(salt) << 32) | u64::from(item)
}

// ------------------------------------------------------------- the actions

/// The class an item's sale price is drawn in: the tier of its sales a
/// day, where today's market value stands from its usual price, and its
/// units on sale against the usual ones.
pub fn item_class(book: &crate::pricing::PriceBook, item: crate::ItemId) -> crate::calibration::Class {
    use crate::calibration::{offer_class, rel_class, tier, Class};
    let today = book.quote(item).map_or(0, |q| q.market_value);
    Class { tier: tier(book.sold_per_day(item)), rel: rel_class(today, book.usual(item)), offer: offer_class(book.offer(item)) }
}

/// A lot of `units` sold `days` from now at `center` a unit (gross),
/// drawn through the house's price bands, after the cut (`cut_bps`), less
/// `fixed` (what it cost, the deposits it expects to lose). `Err`: why
/// there is no range.
pub fn lot_sample(bands: &crate::calibration::PriceBands, class: crate::calibration::Class, center: f64, days: f64, units: f64, fixed: f64, cut_bps: u32, draws: &Draws, key: u64) -> Result<(Sample, u32), Evidence> {
    let (q, cases) = bands.band(days, class)?;
    Ok((lot_sample_through(&q, center, units, fixed, cut_bps, draws, key), cases))
}

/// [`lot_sample`] through a band already chosen (the week's:
/// [`crate::calibration::PriceBands::week_band`]).
pub fn lot_sample_through(q: &Quantiles3, center: f64, units: f64, fixed: f64, cut_bps: u32, draws: &Draws, key: u64) -> Sample {
    let keep = 1.0 - f64::from(cut_bps) / 10_000.0;
    Sample((0..draws.scenarios).map(|s| units * center * q.drawn(draws.z(s, key)).exp() * keep - fixed).collect())
}

/// A bargain bought to resell within a day ([`crate::trading::FlipOpportunity`]):
/// its cost is known; the resale price is drawn from the item's class (a
/// price under the usual one has a long upper tail), the deposits it
/// expects to lose come off. One that counts on the price
/// of the days ahead ([`crate::trading::FlipOpportunity::ahead`]) has what
/// is to come in its price already: it is drawn around that price, from the
/// class's spread three days ahead.
pub fn flip_outcome(book: &crate::pricing::PriceBook, bands: &crate::calibration::PriceBands, f: &crate::trading::FlipOpportunity, draws: &Draws) -> (Outcome, Option<Sample>) {
    let point = Outcome::point(f.total_profit, Evidence::FirstEstimate);
    let deposit = (book.fees.net_of_cut(f.sell_unit) - f.buy_unit - f.net_per_unit).max(0) as f64;
    let fixed = f.total_cost as f64 + deposit * f.quantity as f64;
    let class = item_class(book, f.item_id);
    let drawn = if f.ahead {
        bands.band(crate::pricing::COMEBACK_DAYS, class).map(|(q, cases)| {
            // (The class's upper side holds the coming back itself: here as
            // far up as down.)
            let down = q.p50 - q.p10;
            let around = Quantiles3::new(-down, 0.0, down.min(q.p90 - q.p50));
            (lot_sample_through(&around, f.sell_unit as f64, f.quantity as f64, fixed, book.fees.cut_bps, draws, key(f.item_id, 2)), cases)
        })
    } else {
        lot_sample(bands, class, f.sell_unit as f64, 1.0, f.quantity as f64, fixed, book.fees.cut_bps, draws, key(f.item_id, 2))
    };
    match drawn {
        Ok((s, cases)) => (s.outcome(Evidence::Market, cases), Some(s)),
        Err(e) => (Outcome { evidence: e, ..point }, None),
    }
}

/// A trade carried between houses ([`crate::cross::Opportunity`]): bought
/// at a known price, sold at the destination over the days the goods take
/// to sell, drawn from the destination's bands. A destination whose sales
/// are only the region's scaled estimate is "not measured": no range.
pub fn carry_outcome(dest: &crate::pricing::PriceBook, bands: &crate::calibration::PriceBands, o: &crate::cross::Opportunity, draws: &Draws) -> (Outcome, Option<Sample>) {
    let point = Outcome::point(o.net_profit, Evidence::FirstEstimate);
    if matches!(o.sales, crate::cross::SalesSource::Scaled | crate::cross::SalesSource::None) {
        return (Outcome { evidence: Evidence::NotMeasured, ..point }, None);
    }
    let fixed = (o.buy_total + o.transfer + o.deposit_loss) as f64;
    match lot_sample(bands, item_class(dest, o.item_id), o.sell_unit as f64, o.days_to_sell.max(1.0), o.quantity as f64, fixed, dest.fees.cut_bps, draws, key(o.item_id, 3)) {
        Ok((s, cases)) => (s.outcome(Evidence::Market, cases), Some(s)),
        Err(e) => (Outcome { evidence: e, ..point }, None),
    }
}

/// `quantity` units of stock sold now ([`crate::pricing::PriceBook::net_sale_value`]):
/// the expected sale price drawn a day ahead, less the deposits expected
/// to be lost. The materials are already owned: nothing else comes off.
pub fn sale_outcome(book: &crate::pricing::PriceBook, bands: &crate::calibration::PriceBands, item: crate::ItemId, quantity: u64, draws: &Draws) -> (Outcome, Option<Sample>) {
    let point = Outcome::point(book.net_sale_value(item, quantity).unwrap_or(0), Evidence::FirstEstimate);
    let Some(center) = book.sell_price(item) else { return (point, None) };
    let fixed = book.expected_deposit_loss(item, quantity) as f64;
    match lot_sample(bands, item_class(book, item), center as f64, 1.0, quantity as f64, fixed, book.fees.cut_bps, draws, key(item, 4)) {
        Ok((s, cases)) => (s.outcome(Evidence::Market, cases), Some(s)),
        Err(e) => (Outcome { evidence: e, ..point }, None),
    }
}

/// Whether waiting three days pays: the chance the item's price then
/// (drawn from its class three days ahead, the units on sale in it) beats
/// what selling now is expected to fetch. `None` without a range.
pub fn wait_odds(book: &crate::pricing::PriceBook, bands: &crate::calibration::PriceBands, item: crate::ItemId, draws: &Draws) -> Option<f64> {
    let now = book.sell_price(item)? as f64;
    // The expected sale three days on; the band of its class three days
    // ahead says where the price lands around it (below the usual price,
    // its median is above: prices come back). Drawn on the normal line, not
    // as [`Quantiles3::drawn`]: what a unit is put on sale at three days
    // later follows the cheapest listing, which moves more than the market
    // value the ranges are measured on, and said against what came the
    // plain line is the nearer one.
    let center = book.sell_price_within(item, 3.0)? as f64;
    let (q, _) = bands.band(3.0, item_class(book, item)).ok()?;
    let k = key(item, 5);
    Some((0..draws.scenarios).filter(|s| center * q.at_z(draws.z(*s, k)).exp() > now).count() as f64 / draws.scenarios.max(1) as f64)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_inverse_normal_is_the_normal_quantile() {
        for (p, z) in [(0.5, 0.0), (0.9, 1.281_551_565_5), (0.975, 1.959_963_985), (0.01, -2.326_347_874)] {
            assert!((inverse_normal(p) - z).abs() < 1e-6, "{p}");
        }
        for p in [0.001, 0.1, 0.3, 0.7, 0.999] {
            assert!((crate::liquidity::normal_cdf(inverse_normal(p)) - p).abs() < 1e-6, "{p}");
        }
    }

    #[test]
    fn a_split_normal_keeps_its_three_quantiles() {
        let q = Quantiles3::new(-0.29, 0.0, 0.55);
        assert!((q.at(0.1) + 0.29).abs() < 1e-6 && q.at(0.5).abs() < 1e-9 && (q.at(0.9) - 0.55).abs() < 1e-6);
        // Drawn many times, eight in ten fall between P10 and P90.
        let d = Draws::new(20_000, 7, 0.0);
        let v = d.of(42, &q);
        let inside = v.iter().filter(|x| **x >= -0.29 && **x <= 0.55).count() as f64 / v.len() as f64;
        assert!((inside - 0.8).abs() < 0.015, "{inside}");
        let mean = v.iter().sum::<f64>() / v.len() as f64;
        assert!((mean - q.mean()).abs() < 0.01, "{mean} {}", q.mean());
        assert!(q.mean() > 0.0, "a longer upper tail lifts the mean");
    }

    #[test]
    fn draws_are_the_same_for_the_same_item_and_common_within_a_scenario() {
        let a = Draws::new(500, 3, 0.5);
        let b = Draws::new(500, 3, 0.5);
        assert_eq!(a.of(9, &Quantiles3::new(-1.0, 0.0, 1.0)), b.of(9, &Quantiles3::new(-1.0, 0.0, 1.0)));
        // Two items share the common factor: their draws correlate at ρ.
        let x: Vec<f64> = (0..500).map(|s| a.z(s, 1)).collect();
        let y: Vec<f64> = (0..500).map(|s| a.z(s, 2)).collect();
        let c = corr(&x, &y);
        assert!((c - 0.5).abs() < 0.12, "{c}");
        let none = Draws::new(500, 3, 0.0);
        let x: Vec<f64> = (0..500).map(|s| none.z(s, 1)).collect();
        let y: Vec<f64> = (0..500).map(|s| none.z(s, 2)).collect();
        assert!(corr(&x, &y).abs() < 0.12);
    }

    fn corr(a: &[f64], b: &[f64]) -> f64 {
        let n = a.len() as f64;
        let (ma, mb) = (a.iter().sum::<f64>() / n, b.iter().sum::<f64>() / n);
        let cov: f64 = a.iter().zip(b).map(|(x, y)| (x - ma) * (y - mb)).sum();
        let va: f64 = a.iter().map(|x| (x - ma).powi(2)).sum();
        let vb: f64 = b.iter().map(|y| (y - mb).powi(2)).sum();
        cov / (va * vb).sqrt()
    }

    #[test]
    fn a_sample_gives_its_band_and_the_chance_of_a_loss() {
        let s = Sample((0..100).map(|i| i as f64 - 9.5).collect());
        let o = s.outcome(Evidence::Market, 250);
        assert_eq!((o.p10, o.p50, o.p90), (Some(0), Some(40), Some(80)));
        assert_eq!(o.p_loss, Some(0.1));
        assert_eq!(o.loss_tenths(), Some(1));
        assert_eq!(o.cases, 250);
        assert!((s.worst_mean(0.2) - (-0.0)).abs() < 1e-9, "the worst twenty: -9.5..=9.5");
        assert_eq!(s.worst_indices(0.2).len(), 20);
        assert!(s.prudent(0.5) < s.mean());
        assert_eq!(s.prudent(0.0), s.mean());
    }

    #[test]
    fn no_table_gives_no_range_never_an_invented_number() {
        let s = Sample((0..100).map(f64::from).collect());
        for e in [Evidence::FirstEstimate, Evidence::CannotEstimate, Evidence::NotMeasured] {
            let o = s.outcome(e, 0);
            assert_eq!((o.p10, o.p50, o.p90, o.p_loss), (None, None, None, None), "{e:?}");
            assert_eq!(o.mean, 50);
            assert_eq!(o.evidence, e);
        }
        assert_eq!(Outcome::point(7, Evidence::Market).evidence, Evidence::FirstEstimate, "a point is never shown as a measured range");
    }

    #[test]
    fn gold_is_rounded_to_whole_gold() {
        assert_eq!(whole_gold(375_000), 38);
        assert_eq!(whole_gold(374_999), 37);
        assert_eq!(whole_gold(-25_000), -3);
        assert_eq!(whole_gold(4_999), 0);
        assert_eq!(tenths(0.66), 7);
        assert_eq!(tenths(f64::NAN), 0);
    }

    #[test]
    fn a_price_is_drawn_with_the_falls_that_really_come() {
        let q = Quantiles3::new(-0.2, 0.0, 0.3);
        // The measured points stay where they are.
        for (z, v) in [(-Z90, -0.2), (0.0, 0.0), (Z90, 0.3), (2.0, q.at_z(2.0))] {
            assert!((q.drawn(z) - v).abs() < 1e-9, "{z}");
        }
        // Closer to the middle inside them, twice as far down past them.
        assert!(q.drawn(-0.5) > q.at_z(-0.5) && q.drawn(0.5) < q.at_z(0.5));
        assert!((1.9..2.2).contains(&(q.drawn(-2.326) / q.at_z(-2.326))));
        let line: Vec<f64> = (-40..=40).map(|i| q.drawn(f64::from(i) / 10.0)).collect();
        assert!(line.windows(2).all(|w| w[0] < w[1]), "{line:?}");
    }
}
