//! Why a price stands where it stands, and whether it will stay there.
//!
//! An item's market value against its usual one (the median of the last
//! seven days, [`crate::pricing::PriceBook::usual`]), with the two things
//! the market shows beside it: how many units are on sale against the days
//! before, and whether the whole kind of goods moved with it. They are
//! facts, said as such; a cause is never claimed, only a hotfix
//! ([`crate::hotfix`]) or a reset ([`crate::anomaly`]) is one.
//!
//! **What the units on sale tell.** Not why a price rose: on the project's
//! own collection (36 houses, 14 to 26 December 2026, items that sell five
//! a day or more with twenty units usually on sale) a price up 30 % or more
//! stands beside *more* units than usual more often than beside fewer (31 %
//! against 17 %): sellers follow a price up. They tell whether it lasts. Of 123,000
//! prices a tenth or more away from the usual one, how many were at least
//! half way back to it two days later:
//!
//! | the price | fewer on sale | as many | more on sale |
//! |---|---|---|---|
//! | up 30 % or more | 61 % | 72 % | 81 % |
//! | up 10 to 30 % | 50 % | 58 % | 73 % |
//! | down 10 to 30 % | 57 % | 43 % | 27 % |
//! | down 30 % or more | 54 % | 36 % | 21 % |
//!
//! *Fewer* is [`FEWER`] times the usual units or less, *more* [`MORE`] times
//! or more. The share moves the same way at every step in between (from
//! 50 % at a fifth of the usual units to 84 % at six times them, for a price
//! that rose; from 63 % to 18 % for one that fell), in Europe as in America,
//! in the first days as in the last (each cell within eleven points of its
//! figure on every single day), for goods that sell fifty a day as for
//! those that sell five. [`BACK`] holds the table, in tenths; the addon has
//! the same (`Why.lua`, `fixtures/parity.lua`'s `moved`).
//!
//! The price ranges of a house are measured apart by the same three
//! ([`crate::calibration::ClassKey`]), and a bargain bought with much more
//! on sale than usual is said to be one ([`crowded`]).

use serde::{Deserialize, Serialize};

use crate::money::Copper;

/// Under this a price is at its usual one.
pub const MOVED: f64 = 0.10;
/// From this up, and from this down, a move is a big one.
pub const BIG: f64 = 0.30;
/// Fewer units on sale than usual, and more.
pub const FEWER: f64 = 0.6;
pub const MORE: f64 = 1.6;
/// Days before today the usual units on sale rest on, at least and at most.
pub const MIN_DAYS: usize = 3;
pub const DAYS: i64 = 7;
/// Whether it lasts is said of what was measured: items that sell this
/// many a day, with this many units usually on sale, that moved by at least
/// this much copper.
pub const MIN_SOLD: f64 = 5.0;
pub const MIN_OFFER: f64 = 20.0;
pub const MIN_GAP: Copper = 2;
/// A kind of goods moved from this up (its median item), known from this
/// many items on.
pub const KIND_MOVED: f64 = 0.05;
pub const KIND_ITEMS: usize = 8;
/// Of ten prices that moved so, how many were at least half way back to
/// the usual one two days later: by the move (up big, up, down, down big),
/// then the units on sale (fewer, as many, more).
pub const BACK: [[u8; 3]; 4] = [[6, 7, 8], [5, 6, 7], [6, 4, 3], [5, 4, 2]];

/// How many times the usual units are on sale, when it is [`MORE`] or more:
/// a bargain bought then fails more often. Of 3,678 of the app's bargains
/// followed for three days on 36 houses (23 to 26 December 2026), the
/// price they were to be sold at came for 96 in 100 with the usual units on
/// sale or fewer, for 88 in 100 with this many ([`CROWDED_FAIL`]); 90 up to
/// two and a half times, 84 beyond.
pub fn crowded(on_sale: u64, usually: f64) -> Option<f64> {
    (usually > 0.0).then_some(on_sale as f64 / usually).filter(|r| *r >= MORE)
}

/// Of a hundred bargains, those that did not pay: with much more on sale
/// than usual, and the others.
pub const CROWDED_FAIL: [u8; 2] = [12, 4];

/// The units on sale against the days before.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Offer {
    Fewer,
    Same,
    More,
}

impl Offer {
    pub fn as_str(self) -> &'static str {
        match self {
            Offer::Fewer => "fewer",
            Offer::Same => "same",
            Offer::More => "more",
        }
    }
}

/// The usual units on sale of the days `before` (one a day): their median;
/// `None` with fewer than [`MIN_DAYS`] of them.
pub fn usual_units(before: &[u64]) -> Option<f64> {
    (before.len() >= MIN_DAYS).then(|| median(before)).filter(|m| *m > 0.0)
}

/// The units `on_sale` against the usual ones.
pub fn offer_against(on_sale: u64, usually: f64) -> Option<Offer> {
    (usually > 0.0).then(|| offer_of(on_sale as f64 / usually))
}

fn offer_of(ratio: f64) -> Offer {
    match ratio {
        r if r <= FEWER => Offer::Fewer,
        r if r >= MORE => Offer::More,
        _ => Offer::Same,
    }
}

/// An item's price against its usual one.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Moved {
    pub now: Copper,
    pub usual: Copper,
    /// How far from the usual price: 0.25, a quarter above it.
    pub change: f64,
    /// Units on sale now, and the usual ones (the median of the days
    /// before) with how the two compare, when known.
    pub on_sale: u64,
    pub usually_on_sale: Option<f64>,
    pub offer: Option<Offer>,
    /// Times in ten such a price is at least half way back to the usual one
    /// two days later ([`BACK`]); `None` for a price at its usual one and
    /// for what was not measured.
    pub back: Option<u8>,
}

impl Moved {
    /// Away from its usual price by [`MOVED`] or more.
    pub fn away(&self) -> bool {
        self.change.abs() >= MOVED && (self.now - self.usual).abs() >= MIN_GAP
    }
}

/// The median of the days before.
fn median(v: &[u64]) -> f64 {
    let mut v = v.to_vec();
    v.sort_unstable();
    let n = v.len();
    if n % 2 == 1 { v[n / 2] as f64 } else { (v[n / 2 - 1] + v[n / 2]) as f64 / 2.0 }
}

/// An item's price at `now` against `usual`, with the units `on_sale`, those
/// of the days `before` (one a day, at most [`DAYS`] back, today's left
/// out) and its sales a day. `None` without a price or a usual one.
pub fn moved(now: Copper, usual: Option<Copper>, on_sale: u64, before: &[u64], sold: Option<f64>) -> Option<Moved> {
    let usual = usual.filter(|u| *u > 0)?;
    if now <= 0 {
        return None;
    }
    let change = now as f64 / usual as f64 - 1.0;
    let usually = usual_units(before);
    let offer = usually.and_then(|m| offer_against(on_sale, m));
    let mut out = Moved { now, usual, change, on_sale, usually_on_sale: usually, offer, back: None };
    if let (true, Some(m), Some(offer)) = (out.away() && sold.is_some_and(|s| s >= MIN_SOLD), usually, offer) {
        if m >= MIN_OFFER {
            let row = match change {
                c if c >= BIG => 0,
                c if c > 0.0 => 1,
                c if c > -BIG => 2,
                _ => 3,
            };
            out.back = Some(BACK[row][offer as usize]);
        }
    }
    Some(out)
}

/// Houses whose price against the usual one must be known for the world's.
pub const WORLD_HOUSES: usize = 4;

/// What an item did in the whole world: the median, over the houses with a
/// price today and a usual one, of `ln(today / usual)`; `None` with fewer
/// than [`WORLD_HOUSES`] of them. A house that moved alone does not move it.
/// The website works it out from every house each hour (`site/moves.py`,
/// the same sum); [`crate::pricing::toward_world`] says what it is for.
pub fn world_move(mut logs: Vec<f64>) -> Option<f64> {
    logs.retain(|x| x.is_finite());
    if logs.len() < WORLD_HOUSES {
        return None;
    }
    logs.sort_by(f64::total_cmp);
    let n = logs.len();
    Some(if n % 2 == 1 { logs[n / 2] } else { (logs[n / 2 - 1] + logs[n / 2]) / 2.0 })
}

/// How far a kind of goods is from its usual prices: the median of its
/// items' `price / usual`, less one; `None` with fewer than [`KIND_ITEMS`].
pub fn kind_change(mut ratios: Vec<f64>) -> Option<f64> {
    ratios.retain(|r| r.is_finite() && *r > 0.0);
    if ratios.len() < KIND_ITEMS {
        return None;
    }
    ratios.sort_by(f64::total_cmp);
    let n = ratios.len();
    Some(if n % 2 == 1 { ratios[n / 2] } else { (ratios[n / 2 - 1] + ratios[n / 2]) / 2.0 } - 1.0)
}

/// What the rest of its kind did beside a price that moved.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Company {
    /// The whole kind moved the same way.
    Together,
    /// The kind stands still.
    Alone,
    /// The kind moved the other way.
    Against,
}

pub fn company(change: f64, kind: f64) -> Company {
    if kind.abs() < KIND_MOVED {
        Company::Alone
    } else if (kind > 0.0) == (change > 0.0) {
        Company::Together
    } else {
        Company::Against
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_rise_beside_more_units_comes_back_and_a_fall_beside_more_stays() {
        let week = [250, 240, 260, 255, 245];
        let up = moved(1300, Some(1000), 480, &week, Some(12.0)).unwrap();
        assert_eq!((up.offer, up.usually_on_sale, up.back), (Some(Offer::More), Some(250.0), Some(8)));
        assert!((up.change - 0.3).abs() < 1e-9 && up.away());
        assert_eq!(moved(1299, Some(1000), 480, &week, Some(12.0)).unwrap().back, Some(7), "a smaller rise");
        assert_eq!(moved(700, Some(1000), 480, &week, Some(12.0)).unwrap().back, Some(2), "a big fall");
        assert_eq!(moved(701, Some(1000), 480, &week, Some(12.0)).unwrap().back, Some(3));
        assert_eq!(moved(800, Some(1000), 150, &week, Some(12.0)).unwrap().back, Some(6), "0.6 times the usual units: fewer");
        assert_eq!(moved(800, Some(1000), 151, &week, Some(12.0)).unwrap().back, Some(4));
    }

    #[test]
    fn it_says_no_more_than_was_measured() {
        let week = [250, 240, 260];
        let of = |now, usual, units, before: &[u64], sold| moved(now, usual, units, before, sold);
        assert_eq!(of(1090, Some(1000), 400, &week, Some(12.0)).unwrap().back, None, "at its usual price");
        assert_eq!(of(4, Some(3), 400, &week, Some(12.0)).unwrap().back, None, "a copper is no move");
        assert_eq!(of(2000, Some(1000), 400, &week, Some(4.9)).unwrap().back, None, "it hardly sells");
        assert_eq!(of(2000, Some(1000), 400, &week, None).unwrap().back, None);
        assert_eq!(of(2000, Some(1000), 40, &[19, 19, 19], Some(12.0)).unwrap().back, None, "a handful on sale: one seller's price");
        let short = of(2000, Some(1000), 400, &week[..2], Some(12.0)).unwrap();
        assert_eq!((short.offer, short.usually_on_sale, short.back), (None, None, None), "two days before");
        assert_eq!(of(2000, None, 400, &week, Some(12.0)), None);
        assert_eq!(of(0, Some(1000), 400, &week, Some(12.0)), None);
    }

    #[test]
    fn a_kind_is_its_median_item() {
        assert_eq!(kind_change(vec![1.1; 7]), None);
        assert!((kind_change(vec![0.8, 0.9, 0.9, 0.9, 0.9, 0.9, 9.0, 1.0, f64::NAN]).unwrap() + 0.1).abs() < 1e-9);
        assert_eq!(company(0.2, 0.06), Company::Together);
        assert_eq!(company(-0.2, -0.06), Company::Together);
        assert_eq!(company(0.2, 0.049), Company::Alone);
        assert_eq!(company(0.2, -0.06), Company::Against);
    }

    #[test]
    fn a_bargain_among_many_more_units_than_usual_is_a_crowded_one() {
        let usually = usual_units(&[250, 240, 260]).unwrap();
        assert_eq!(usually, 250.0);
        assert_eq!(usual_units(&[250, 240]), None, "two days say nothing");
        assert_eq!(usual_units(&[0, 0, 0]), None);
        assert_eq!((crowded(399, usually), crowded(400, usually), crowded(400, 0.0)), (None, Some(1.6), None));
        assert_eq!((offer_against(150, usually), offer_against(151, usually), offer_against(400, usually)), (Some(Offer::Fewer), Some(Offer::Same), Some(Offer::More)));
        assert_eq!(offer_against(400, 0.0), None);
        // (The classes of the price ranges are kept by these numbers.)
        assert_eq!([Offer::Fewer as u8, Offer::Same as u8, Offer::More as u8], [0, 1, 2]);
    }

    #[test]
    fn the_worlds_move_is_the_median_houses() {
        assert_eq!(world_move(vec![0.1, 0.2, -3.0, 0.3, 0.25]), Some(0.2), "a house that moved alone does not move it");
        assert_eq!(world_move(vec![0.4, 0.1, 0.2, 0.3]), Some(0.25));
        assert_eq!(world_move(vec![0.1, 0.2, 0.3]), None, "three houses are no world");
        assert_eq!(world_move(vec![0.1, 0.2, 0.3, f64::NAN]), None);
    }
}
